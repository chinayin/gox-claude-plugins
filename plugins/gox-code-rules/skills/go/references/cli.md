
# CLI Standards (cobra + gox/cli)

Use [spf13/cobra](https://github.com/spf13/cobra) for command-line parsing.
Use [gox/cli](https://github.com/chinayin/gox) (optional) for structured startup logging or interactive banners.

## Framework

- CLI framework: `github.com/spf13/cobra`
- Startup summary (optional): `github.com/chinayin/gox/cli` + `gox/cli/cobra` adapter
- Never manually parse `os.Args` (use cobra for all subcommands and flags)

## Command Names (new projects)

Do not rename the commands of an existing project to match.

- A program that serves others over the network — HTTP API, gRPC, web pages, MCP — runs as `serve`,
  even when it is the only command or also runs a scheduler. A port that only exposes health checks
  or `/metrics` does not count.
- Any other long-running process is named after its job (`consume`, `worker`); with a single job it
  may run from the root command. CLI tools have no `serve`.
- Schema migration is `migrate`. It calls `dbmigrate.Run` (`references/db-migrations.md`).
- A noun subcommand is singular (`pipe`, not `pipes`) unless there is a specific reason for the
  plural. Add a verb below it (`pipe create`, `pipe status`) once the resource has more than one
  operation.

## Command Structure

A service. The root command only carries the name, version and global flags:

```go
package main

import (
    "log/slog"
    "os"

    "github.com/spf13/cobra"
    "github.com/chinayin/gox/cli"
    clicobra "github.com/chinayin/gox/cli/cobra"
    "github.com/chinayin/gox/log"
)

var configPath string

var rootCmd = &cobra.Command{
    Use:     "order-svc",
    Short:   "Order service",
    Version: version,
}

var serveCmd = &cobra.Command{
    Use:   "serve",
    Short: "Start the HTTP and gRPC servers",
    Args:  cobra.NoArgs,
    RunE:  runServe,
}

func init() {
    rootCmd.PersistentFlags().StringVarP(&configPath, "config", "c", "config/config.yaml", "config file path")
    rootCmd.AddCommand(serveCmd)
}

func runServe(cmd *cobra.Command, _ []string) error {
    // 1. Load config (references/config.md), then initialize gox/log and slog.SetDefault before startup output.
    //    HTTP services also set ContextAttrs: see references/http.md, "Entry point: wiring gox in"
    cfg, err := loadConfig(cmd.Context(), configPath)
    if err != nil {
        return err
    }
    logger, err := log.New(cfg.Log)
    if err != nil {
        return err
    }
    defer logger.Close()
    slog.SetDefault(logger.Logger)

    // 2. Emit startup summary (optional): use Log() for services/K8s, Print() for interactive CLIs
    cli.NewStartupWithAdapter(clicobra.NewAdapter(cmd)).
        AutoAddFlags("help", "version").
        AddSection(
            cli.NewSection("Configuration").
                Add("Config", configPath),
        ).
        AddEndpoint("HTTP", cfg.Server.HTTPAddr).
        AddEndpoint("gRPC", cfg.Server.GRPCAddr).
        Log()

    // ... start server
    return nil
}

func main() {
    if err := rootCmd.Execute(); err != nil {
        os.Exit(1)
    }
}
```

## Subcommand Pattern

Subcommands use separate files within the same `cmd/<app>/` directory:

```
cmd/<app>/
├── main.go          # rootCmd + main()
├── config.go        # config struct + loadConfig
├── serve.go         # serve subcommand: wiring, routes, shutdown
├── migrate.go       # migrate subcommand
└── ca.go            # ca subcommand (ca init / ca issue)
```

```go
// ca.go
var caCmd = &cobra.Command{
    Use:   "ca",
    Short: "Certificate authority management",
}

var caInitCmd = &cobra.Command{
    Use:   "init",
    Short: "Initialize CA root certificate",
    RunE: func(cmd *cobra.Command, args []string) error {
        return pki.InitCA(caDir)
    },
}

func init() {
    caCmd.AddCommand(caInitCmd, caIssueCmd)
    rootCmd.AddCommand(caCmd)
}
```

## Flag Conventions

| Rule | Example |
|------|---------|
| Global flags use PersistentFlags | `rootCmd.PersistentFlags().StringVarP(&configPath, "config", "c", ...)` |
| Subcommand flags use Flags | `caIssueCmd.Flags().StringVar(&name, "name", ...)` |
| Flag names use kebab-case | `--ca-dir`, `--node-id` |
| Short flags only for high-frequency flags | `-c` for `--config` |
| Bool flags without value | `--force` (not `--force=true`) |

## Startup Output

Using `gox/cli` is optional. Choose the output form based on how logs are collected:

- **Containerized / K8s microservices (`log.format=json`)**:
  - **Never** print a multi-line plain-text banner to `stdout` or `stderr` — container log collectors ingest both streams and plain text breaks JSON parsing.
  - Initialize `gox/log` and call `slog.SetDefault` **before** emitting startup info.
  - Use `startup.Log()` (or `startup.LogWith(logger)`) to emit a single structured `INFO` record that follows the configured `slog` handler and reuses masked CLI flags, or simply log with `slog.Info("server started", ...)` when `gox/cli` is not needed.
- **Interactive CLI tools / local console**:
  - Use `startup.Print()` when a human-readable terminal banner is helpful.
  - If a service wants both locally and in K8s, branch explicitly on `cfg.Log.Format`:

```go
if strings.EqualFold(cfg.Log.Format, log.FormatJSON) { // log.New ignores case too
    startup.Log()
} else {
    startup.Print()
}
```

- When using `gox/cli`:
  - Prefer `cli.NewStartupWithAdapter(clicobra.NewAdapter(cmd))` to auto-extract app name, version, and flags.
  - Call `AutoAddFlags("help", "version")` to exclude boilerplate flags; only non-default (changed) flags are emitted and sensitive values are masked.

## Version Info

Inject version information via ldflags:

```go
// version.go
package main

var (
    version = "dev"
    commit  = "unknown"
    date    = "unknown"
)
```

The three variables live in package `main`, under exactly these names — the `Makefile` and
`.goreleaser.yaml` templates (the `scaffold` skill) inject them. Move them into another package
only when code outside `main` has to read the version, and then pass the values down from `main`
where that is enough.

## Error Handling

- Use `RunE` (not `Run`) — return error for cobra to handle uniformly
- Never call `os.Exit` inside RunE, let main handle exit codes
- cobra automatically prints Usage when user inputs invalid commands

## Local Config Repository (conditional, CLI projects managing local state)

When a CLI project needs to manage a local config repository, declare in core package `const.go`:

```go
const (
    AppName              = "<app-name>"
    DefaultConfigRepoURL = "ssh://git@git.example.com/op/config/<app-name>-config.git"
    ConfigDirName        = ".<app-name>"
)
```

- Do not hardcode project identifiers in business code
- Manage config repository addresses through centralized constants
