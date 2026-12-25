# Configuration Management Standards (gox/config)

Use [github.com/chinayin/gox/config](https://github.com/chinayin/gox) (`v1.1.0+`, built on `koanf/v2` + `mapstructure/v2`) exclusively for structured configuration. Never use `viper` directly or bare `os.Getenv` in business code.

## Loading & Priority

> Closer to the running instance = higher priority.

```text
config/config.yaml (repo defaults)
  < Remote providers (Nacos, optional)
    < config/config.local.yaml (local dev override, gitignored)
      < ENV overrides
```

*(Advanced options: `WithDefaultYAML` sits below the main file for `//go:embed` single-binary CLIs; `WithOverlayFiles` sits between the main file and remote providers.)*

```go
loader := config.NewLoader(
    config.WithBootFile("config/boot.yaml"), // optional; silently skipped if absent
    config.WithEnvPrefix("APP"),
    config.WithEnvDelimiter("__"),
    config.WithStrictKeys(),
)
defer loader.Close()

var cfg AppConfig
if err := loader.LoadContext(ctx, "config/config.yaml", &cfg); err != nil {
    slog.Error("load config failed", "error", err)
    os.Exit(1)
}
```

- `Loader` is stateless and safe for concurrent calls (`LoadContext`, `Render`, `RenderRedacted`).
- Implement `config.Validatable` (`Validate() error`) on `AppConfig` for fail-fast startup checks.
- Load multiple config files in a directory with `config.LoadDirectory[T](ctx, loader, dir)` (skips `*.local.*`).
- Print diagnostic config trees only via `loader.RenderRedacted(ctx, path)` (masks secrets automatically).

## Struct Definition & Naming (MUST)

- **Keys & tags**: Use `snake_case` YAML keys with `mapstructure` tags (aligned with `.golangci.yml` `tagliatelle`). Add `yaml` tags only if the struct is also decoded by a separate YAML parser.
- **Single source of truth (no `default` struct tags)**: `gox/config` v1.1.0+ has no `default:"..."` tag support. Put service defaults in the committed `config/config.yaml` (or `//go:embed` + `WithDefaultYAML` + `WithOptionalFile` for single-binary CLIs). Leave sensitive fields empty and optional toggles `false`.
- **Strict typing**: `ZeroFields: true`, `WeaklyTypedInput: false`, and `WithStrictKeys()` reject unknown keys, `-1` into `uint`, and empty strings silently becoming `0`.
- **Group order (SHOULD)**: `server`, `log`, `metrics`, then the business groups, then external dependencies (database, cache, queues, third-party APIs) — the same in the struct and the YAML. Leave out groups the program does not need. A key lives in the group that uses it, not in a shared `common` or `misc`.

```go
type AppConfig struct {
    Server struct {
        HTTPAddr    string        `mapstructure:"http_addr"`
        GRPCAddr    string        `mapstructure:"grpc_addr"`
        ReadTimeout time.Duration `mapstructure:"read_timeout"`
    } `mapstructure:"server"`
    Log   log.Options `mapstructure:"log"` // gox/log: level, format, output
    Order struct {
        PayTimeout time.Duration `mapstructure:"pay_timeout"`
    } `mapstructure:"order"`
    Database struct {
        DSN          string `mapstructure:"dsn"`
        MaxIdleConns int    `mapstructure:"max_idle_conns"`
    } `mapstructure:"database"`
}
```

## Duration Fields (MUST)

- All timeouts, intervals, TTLs, and retention windows MUST use `time.Duration` with **unitless** `snake_case` keys (`timeout`, `poll_min`, `max_age` — never `timeout_sec` or `poll_ms`).
- Write Go duration strings with units in YAML and ENV (`"200ms"`, `"30s"`, `"168h"`; Go has no `"d"` unit). `gox/config` decodes via `mapstructure/v2`'s `StringToTimeDurationHookFunc`.
- **Guard against bare numbers**: Because `time.Duration` is `int64` nanoseconds, bare YAML `timeout: 30` decodes as `30ns`. In `Validate()`, reject negative values and enforce sensible minimums (e.g. `>= time.Second` or `>= time.Millisecond`) so missing units fail fast.
- **Dynamic `map[string]any` options**: Parse via `time.ParseDuration` on strings only; explicitly error on negative values or bare numeric types (`int`/`float64`).
- **Integer-unit APIs**: Keep `time.Duration` in config and convert at the call boundary (`max(1, int(d/time.Second))`).

## Environment Variables & `${<scheme>:<target>}` References

- **Recommended ENV style**: `WithEnvPrefix("APP")` + `WithEnvDelimiter("__")` preserves `snake_case` keys cleanly (`database.max_idle_conns` → `APP__DATABASE__MAX_IDLE_CONNS`). Without a prefix, ENV overrides only existing leaf keys in the config tree (preventing `PATH`/`HOME` pollution).
- **Unified placeholders (`${<scheme>:<target>}`)**: Supported for full values, inline strings (e.g. DSNs), and **list/slice elements** (no need to duplicate entire lists in `.local.yaml` just to inject a secret):
  - Built-in zero-dep schemes: `${env:VAR}` and `${secretfile:/run/secrets/db_pass}` (sandboxed via Go 1.26 `os.Root`, default roots `["/run/secrets", "/etc/secrets"]`, customizable via `WithFileResolverRoots`).
  - Remote KMS scheme (`${kms:...}`): see `references/config-remote.md`.
  - Security guardrails: single-pass non-recursive expansion; `$$` escapes a literal `${...}`; plain `${VAR}` (no colon) is untouched; `WithAllowEnvRef(false)` by default blocks placeholder injection from ENV overrides; resolved values are auto-redacted in `RenderRedacted` and decode/validation errors.
- **List overrides in `.local.yaml`**: YAML list overrides replace the **entire slice**, not per-element — repeat sibling fields when overriding a list in `.local.yaml`.

## File Structure & CLI (MUST)

```text
config/
├── boot.yaml          # optional infra bootstrap (Nacos / KMS)
├── boot.local.yaml    # optional local bootstrap override (gitignored)
├── config.yaml        # main business config (committed, no plaintext secrets)
└── config.local.yaml  # local override (gitignored)
```

- All CLI entry points MUST support `--config=<path>` (default `config/config.yaml`; a repo with more than one program uses `config/<app>.yaml` for each; see `references/cli.md`).
- In Docker/K8s, mount non-secret YAML via ConfigMap and secrets via Secret files (`${secretfile:...}` or KMS ClientKey) or ENV; never bake `*.local.yaml` into images.

## Common Pitfalls

- **Missing `mapstructure` tag or strict key typo**: `gox/config` reads `mapstructure` (not `yaml`); unknown keys under `WithStrictKeys()` fail with `ErrUnmarshalFailed`.
- **`snake_case` ENV override ignored**: Forgot `WithEnvDelimiter("__")` (default `_` splits `max_idle_conns` into `max.idle.conns`).
- **`ErrProviderNotFound` on `boot.yaml`**: Forgot the driver blank import (e.g. `_ "github.com/chinayin/gox/config/provider/nacos"`).
- **Bare number in YAML becomes nanoseconds**: Always quote Go durations with units (`"30s"`) and enforce lower bounds in `Validate()`.

> For Nacos remote providers and AliCloud KMS 3.0 (`boot.yaml`), read `references/config-remote.md`.
