# Remote Config & Secret Providers (gox/config)

Companion to `references/config.md`. Read only when integrating Nacos, AliCloud KMS, or `config/boot.yaml`.

Core `github.com/chinayin/gox/config` has zero cloud/RPC dependencies. Remote providers and secret resolvers live in independent sub-modules — import only what the service uses:

- `github.com/chinayin/gox/config/provider/nacos` (wraps `nacos-sdk-go/v2`)
- `github.com/chinayin/gox/config/resolver/alikms` (wraps `alibabacloud-secretsmanager-client-go-v2`)

## Bootstrapping with `config/boot.yaml`

Keep infra connection settings in an optional `config/boot.yaml` so `config/server.yaml` stays pure business config (zero conflict with `WithStrictKeys()`).

```go
import (
    "github.com/chinayin/gox/config"
    _ "github.com/chinayin/gox/config/provider/nacos"
    _ "github.com/chinayin/gox/config/resolver/alikms"
)

loader := config.NewLoader(
    config.WithBootFile("config/boot.yaml"), // skipped silently if file does not exist
    config.WithEnvPrefix("APP"),
    config.WithEnvDelimiter("__"),
    config.WithStrictKeys(),
)
defer loader.Close() // closes Nacos clients and cleans up temporary KMS password files
```

- Supports `config/boot.local.yaml` override, `${env:...}` / `${secretfile:...}` for bootstrap credentials, and `enabled: false` per section (handy in `boot.local.yaml` for offline local dev).
- Alternatively, construct `nacos.NewProvider`/`NewProviders` and `alikms.NewResolver` explicitly in Go and pass via `config.WithProvider` / `config.WithResolver`.

```yaml
# config/boot.yaml (all endpoints/paths below are placeholders)
nacos:
  addrs: ["<nacos-host>:8848"]
  namespace: "go-dev"
  group: "DEFAULT_GROUP"
  data_ids: ["common.yaml", "order-svc.yaml"]
  # Self-hosted auth: username / password (use "${env:...}")
  # AliCloud MSE auth: endpoint / region_id / access_key / secret_key / ram_role_name
  # allow_snapshot_fallback: false

kms:
  region_id: "cn-beijing"
  endpoint: "<instance-id>.cryptoservice.kms.aliyuncs.com"
  prefix: "dev" # optional: dev / uat / prod / aws-us-dev / aws-sg-prod; empty = exact name
  client_key_file: "/var/run/secrets/kms/clientKey.json"
  client_key_password_file: "/var/run/secrets/kms/pass.txt"
```

## Nacos Provider (`config/provider/nacos`)

- **In-memory merge only**: Fetches YAML/JSON bytes and deep-merges into `koanf` in memory (`server.yaml < Nacos < server.local.yaml < ENV`); never overwrites local disk files.
- **Multiple `data_ids`**: Merged in declared order while sharing a single underlying Nacos client (reference-counted `Close()`); `.json` suffix auto-selects JSON parsing.
- **Snapshot fallback (`allow_snapshot_fallback`)**: Running services keep config in memory and are unaffected if Nacos goes down. At startup fetch time, `allow_snapshot_fallback: false` (default, recommended for K8s) fails fast instead of serving stale disk snapshots; set `true` (with optional `cache_dir`/`log_dir`) only when ECS offline resilience is explicitly desired.
- **External pull alternative**: Services that pull config to local disk via CI/InitContainer (e.g. polyglot stacks) do not need this sub-module — read the local file directly with core `gox/config`.

## AliCloud KMS Resolver (`config/resolver/alikms`)

- **Auth**: AAP `ClientKey` (`client_key_file` + `client_key_password_file` or inline `client_key_password` written to a `0600` temp file cleaned on `Close()`). Omit `ca_file` only when `region_id` is set (for SDK built-in CA lookup).
- **Placeholder syntax (RFC 3986 order)**: `${kms:<secret-name>[?version=<stage>][#<json-key>]}`
  - Relative name (`db/order_rw#AccountPassword`) prepends `prefix/` when `prefix` is non-empty; leading `/` (`/shared/ai/ocr#api_key`) skips `prefix`; `..` segments are rejected.
  - JSON extraction uses `json.Decoder.UseNumber()` to preserve 64-bit integer precision.
- **Scoped dedup & security**: Implements `config.ScopedResolver` + `singleflight` — multiple fields referencing the same secret in one `LoadContext` (e.g. `#AccountName` + `#AccountPassword` in one DSN) make only **1** KMS RPC, and the scope is discarded afterward. SDK errors strip raw response bodies so plaintext never leaks into logs or errors.
