# Prometheus Metrics and Alert Rules

Applies to every long-running service. Where projects disagree, the Prometheus documentation
([naming](https://prometheus.io/docs/practices/naming/),
[instrumentation](https://prometheus.io/docs/practices/instrumentation/)) decides, not a popular
framework: several export milliseconds or label by raw URL.

## Wiring (MUST)

Two libraries, one registry:

- **HTTP** — `otelgin`, already mounted for tracing (`http.md`), also measures every request once
  it is given a `MeterProvider`. Do not write an HTTP metrics middleware or add a `gin-prometheus`
  style package.
- **Everything else** — `github.com/prometheus/client_golang`. Never write the exposition format
  by hand.

```go
// New builds the process's registry and the MeterProvider that feeds it.
func New() (*prometheus.Registry, *sdkmetric.MeterProvider, error) {
    reg := prometheus.NewRegistry()
    reg.MustRegister(
        collectors.NewGoCollector(),
        collectors.NewProcessCollector(collectors.ProcessCollectorOpts{}),
    )
    // otelprom = go.opentelemetry.io/otel/exporters/prometheus
    exporter, err := otelprom.New(
        otelprom.WithRegisterer(reg),
        otelprom.WithoutScopeInfo(), // otherwise three constant labels on every series
        otelprom.WithoutTargetInfo(),
    )
    if err != nil {
        return nil, nil, fmt.Errorf("metrics: exporter: %w", err)
    }
    mp := sdkmetric.NewMeterProvider(
        sdkmetric.WithReader(exporter),
        // Keep the duration only: body sizes would triple the series of every route.
        sdkmetric.WithView(sdkmetric.NewView(
            sdkmetric.Instrument{Name: "http.server.*.body.size"},
            sdkmetric.Stream{Aggregation: sdkmetric.AggregationDrop{}},
        )),
    )
    return reg, mp, nil
}
```

```go
otelgin.Middleware(serviceName,
    otelgin.WithMeterProvider(mp),
    otelgin.WithFilter(func(r *http.Request) bool { // no spans or metrics for probes and scrapes
        return r.URL.Path != "/metrics" && !strings.HasPrefix(r.URL.Path, "/health/")
    }),
)
engine.GET("/metrics", gin.WrapH(promhttp.HandlerFor(reg, promhttp.HandlerOpts{})))
```

- **Middleware order: `otelgin`, request ID, access log, Recovery** (why: `http.md` →
  "Middleware"). When you add metrics to a service that mounts Recovery earlier, move it below the
  access log as part of that change: until then a panicking request returns 500 but is missing from
  the error ratio, the access log, or both.
- Build it once at the entry point and pass it down. No `promauto` globals, no
  `prometheus.DefaultRegisterer`, no `otel.SetMeterProvider`.
- A component's metrics are a struct built by a constructor that takes a `prometheus.Registerer`.
  Domain code does not import `prometheus`: it calls a small interface it declares itself.
- `/metrics` is on the service port, is skipped by the access log, and is never routed to the
  public. A worker without an HTTP API still serves `/metrics` and the health probes.

## HTTP Metrics

`http_server_request_duration_seconds` is the only HTTP server metric. It is a histogram labelled
with `http_request_method`, `http_response_status_code` and `http_route` (the template,
`/api/v1/users/:id`; absent when no route matched). Its `_count` is the request count, so there is
no separate `requests_total`.

| Need | Query |
|---|---|
| Requests per second | `sum(rate(http_server_request_duration_seconds_count[5m]))` |
| 5xx ratio | the same with `{http_response_status_code=~"5.."}`, divided by the total |
| P95 | `histogram_quantile(0.95, sum by (le) (rate(http_server_request_duration_seconds_bucket[5m])))` |

## Naming (MUST)

`<app>_<subject>_<unit>`, for example `order_payment_duration_seconds`.

- `<app>` is one word owned by this service. A prefix shared by two services (a company, vendor or
  protocol name) makes their metrics indistinguishable.
- Base units: seconds, bytes, ratio 0–1. Never `_ms`, `_mb` or percent.
- Counters end in `_total`. A point in time ends in `_timestamp_seconds`.
- A metric name is a contract with alert rules and dashboards. **Do not rename an existing metric
  to satisfy these rules** unless the task is that migration; they bind new metrics.

## Labels (MUST)

Every combination of label values is one time series, and a histogram multiplies it by its buckets.

- Values come from a set known in advance. Never a user or order id, raw URL, error text, or
  anything copied from a request.
- A value that comes from outside goes through an allowlist; the rest becomes `other`.
- Aim for fewer than 10 combinations per metric. Above 100, the detail belongs in logs.
- Outcome is `result="ok|error"`; why it failed is `reason`. No `status`, `state` or `success`
  variants of the same idea.
- Label names are snake_case and are not repeated in the metric name.
- Initialize the combinations known at startup (`c.WithLabelValues("ok")`). A series that first
  appears at 1 is invisible to `increase()`, so the first failure raises no alert.

## Choosing a Type

| Value | Type |
|---|---|
| Only goes up | Counter |
| Goes up and down | Gauge; `GaugeFunc` when the value can be read at scrape time |
| Duration or size distribution | Histogram, with buckets that cover the real range — `DefBuckets` stops at 10 s |

- No Summary: its quantiles cannot be aggregated across replicas.
- Export **when** something happened, not how long ago: `time() - x_timestamp_seconds` keeps
  growing when the updating code hangs, a stored age freezes.
- A `GaugeFunc` or custom collector runs on every scrape. It reads memory; database or network
  queries run on their own timer and the scrape reads the last result.

## What to Export

| Service | At least |
|---|---|
| Answers requests | The HTTP metric; for each external dependency, call count by `result` and duration |
| Consumes a queue or stream | Items by `result`, processing duration, backlog, last success timestamp |
| Runs on a schedule | Last success timestamp, duration, runs by `result` |

Count attempts as well as failures, or no failure ratio can be computed.

## Alert Rules

- Rules live in `deploy/prometheus/alerts.yml` with unit tests in `alerts_test.yml` beside it;
  the chart includes that file instead of copying it. `make alerts-check` runs both (the
  `scaffold` skill has the target).
- Alert on what a user or the business notices — error ratio, latency, backlog age, a job that has
  not succeeded — not on every possible cause.
- Alert names are CamelCase, and `for` absorbs short blips. Labels carry `severity`; annotations
  carry `summary` and a `description` that says what to check first.
- A last-success alert also covers "never succeeded since start", when the series is absent or 0.

## Testing

- Assert behavior: drive the component, then compare with
  `testutil.GatherAndCompare(reg, strings.NewReader(want), "order_payment_total")`. A test that
  only calls `Inc()` and reads the value back proves nothing.
- One test asserts that `testutil.GatherAndLint(reg)` returns no problems. `promlinter` in
  golangci-lint finds the same naming mistakes statically; neither detects unbounded labels.
