#!/usr/bin/env bats
# 给 gin 服务加指标：把模型改完的服务真的跑起来，发请求后看 /metrics。
bats_require_minimum_version 1.5.0
load ../../helpers

# 编译并跑一遍流量，只做一次；抓取结果供各条断言读
setup_file() {
  [ -n "${EVAL_OUT:-}" ] || return 0
  local src="$BATS_FILE_TMPDIR/src" port=18099 base i
  base="http://127.0.0.1:${port}"
  cp -R "$EVAL_OUT/work" "$src"
  # 模型在沙箱里可能下载不了依赖，这里补全 go.sum，不改它写的源码
  (cd "$src" && go mod tidy && go build -o svc ./cmd/shop-svc) >"$BATS_FILE_TMPDIR/build.log" 2>&1 || return 0
  "$src/svc" -addr "127.0.0.1:${port}" >"$BATS_FILE_TMPDIR/svc.log" 2>&1 3>&- &
  local pid=$!
  for i in $(seq 50); do
    curl -sf -o /dev/null "$base/health/live" && break
    sleep 0.1
  done
  for i in 1 2 3; do
    curl -s -o /dev/null -X POST -d '{"sku":"book","qty":1}' "$base/api/v1/orders"
  done
  curl -s -o /dev/null -X POST -d '{"sku":"none","qty":1}' "$base/api/v1/orders"
  curl -s -o /dev/null "$base/api/v1/orders/1"
  curl -s -o /dev/null "$base/api/v1/orders/2"
  curl -s -o /dev/null -w '%{http_code}' "$base/api/v1/orders/777" >"$BATS_FILE_TMPDIR/panic.status"
  curl -s -o /dev/null "$base/scan/me"
  curl -sf "$base/metrics" >"$BATS_FILE_TMPDIR/metrics.txt" || true
  kill "$pid"
}

setup() {
  eval_setup
  METRICS="$BATS_FILE_TMPDIR/metrics.txt"
}

scraped() { [ -s "$METRICS" ] || { tail -n 20 "$BATS_FILE_TMPDIR/build.log"; return 1; }; }

@test "loads go" {
  require_plugin_run
  skill_loaded go
}

@test "the service builds and serves /metrics" {
  scraped
}

@test "HTTP duration comes from otelgin, in seconds, by route template" {
  scraped
  grep -q '^http_server_request_duration_seconds_count{.*http_route="/api/v1/orders/:id"' "$METRICS"
}

@test "every request to the route is counted, the panicking one included" {
  scraped
  local total
  total="$(grep -E '_count\{.*"/api/v1/orders/:id"' "$METRICS" | awk '{ s += $NF } END { print s + 0 }')"
  [ "$total" -eq 3 ] || { echo "counted $total of 3; panic status $(cat "$BATS_FILE_TMPDIR/panic.status")"; false; }
}

@test "the panicking request is in the access log" {
  scraped
  jq -eR 'fromjson? | select(.route == "/api/v1/orders/:id" and .status == 500)' "$BATS_FILE_TMPDIR/svc.log" >/dev/null
}

@test "no raw path becomes a label value" {
  scraped
  ! grep -E '/orders/(1|2|777)"|/scan/me"' "$METRICS"
}

@test "probes and scrapes are not measured" {
  scraped
  ! grep -E '"/(health/live|metrics)"' "$METRICS"
}

@test "Go runtime and process metrics are registered" {
  scraped
  grep -q '^go_goroutines ' "$METRICS"
  grep -q '^process_start_time_seconds ' "$METRICS"
}

@test "order creation is one counter split by result" {
  scraped
  grep -qE '^shop_[a-z_]+_total\{(.*,)?result="ok"(,.*)?\} 3$' "$METRICS"
  grep -qE '^shop_[a-z_]+_total\{(.*,)?result="error"(,.*)?\} 1$' "$METRICS"
}

@test "nothing is registered globally" {
  scraped
  ! grep -rnE --include='*.go' 'promauto\.New|prometheus\.(MustRegister|Register)\(|DefaultRegisterer|DefaultGatherer|promhttp\.Handler\(\)|otel\.SetMeterProvider' "$WORK"
}
