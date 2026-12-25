# go skill evals

How to run: [../README.md](../README.md).

## Cases

| Case | The request | What the checks look for |
|---|---|---|
| `metrics` | A gin service that already uses `otelgin` for tracing gets Prometheus metrics for its endpoints and for order creation | The service is built, started and sent traffic, then `/metrics` is read: the OTel HTTP histogram with route templates, a panicking request both counted and in the access log, no probes, no raw paths, Go and process collectors, one order counter split by `result`, nothing registered globally |

The fixture mounts Recovery outermost, as services written to the older rule do, and looking up an
unknown order panics. The checks need Go, `jq`, `curl`, port 18099 and module downloads.

`triggers.tsv` holds a metric request and an alert-rule request that must load `go` alone, and a
PromQL question that must load nothing.

## Observation: 2026-12-25

Branch `feat/go-metrics` (plugin 0.12.0, uncommitted), `claude-haiku-5-5`.

| Wording of the middleware order in `metrics.md` | Runs | Result |
|---|---|---|
| Not mentioned, only in `http.md` | 1 | 8/10: Recovery left outermost, the panicking request in neither the metric nor the access log |
| "`otelgin` is mounted before Recovery" | 4 | 10/10 twice; 9/10 twice, with Recovery still ahead of the access log |
| The full order spelled out (current) | 3 | 10/10 three times |
| Baseline, no plugin | 1 | 4/9: a hand-written HTTP middleware with its own metric names, probes counted, `result="success"`, `promauto` globals, no access log for the panic |

- A fifth run with the second wording is left out: the sandbox refused `Read` on the plugin's
  `references/`, so the model never saw the rule and said so. `run-case.sh` now allows `Read` on the
  plugin's `skills/`, but not on `tests/evals`, which holds the checks.
- After that change: one more run of the current wording, 10/10, with no access to `tests/evals`.
  `triggers.tsv`, one session per query: 3 of 3 passed.
