#!/usr/bin/env bats
#
# gox-guard / secrets：什么时候扫、扫什么区间、拦下时说什么、缺依赖怎么办。
# 扫描器用 PATH 上的 stub 模拟（干净 / 有发现 / 出错 / 未安装）；git 操作只发生在
# $BATS_TEST_TMPDIR 下的临时仓库里。

HOOK="$BATS_TEST_DIRNAME/../hooks/secrets.sh"
CURSOR_HOOK="$BATS_TEST_DIRNAME/../hooks/secrets-cursor.sh"

setup() {
  unset CURSOR_PLUGIN_ROOT
  STUB_DIR="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUB_DIR"
  STUB_LOG="$BATS_TEST_TMPDIR/stub.log"    # stub 每次被调用追加一行参数
  : > "$STUB_LOG"

  # 有远端、已推送一次的临时仓库；需要待推送提交的用例再调 add_ahead_commit
  REMOTE="$BATS_TEST_TMPDIR/remote.git"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q --bare "$REMOTE"
  git init -q -b main "$REPO"
  git -C "$REPO" config user.email t@example.com
  git -C "$REPO" config user.name t
  echo base > "$REPO/README.md"
  git -C "$REPO" add README.md
  git -C "$REPO" commit -qm base
  git -C "$REPO" remote add origin "$REMOTE"
  git -C "$REPO" push -q -u origin main
}

# stub_betterleaks <exit-code> [json-report]：记录参数与 stdin 传入的提交清单，按要求退出，
# 报告打到 stdout（模拟 -o -）。不给报告时输出一份扫描完成、无发现的报告。
stub_betterleaks() {
  local code="$1" report="${2:-$CLEAN}"
  cat > "$STUB_DIR/betterleaks" <<EOF
#!/usr/bin/env bash
[ "\$1" = version ] && { echo "${STUB_VERSION:-2.0.3}"; exit 0; }
echo "\$*" >> "$STUB_LOG"
cat > "$STUB_LOG.commits"
printf '%s\n' '$report'
exit $code
EOF
  chmod +x "$STUB_DIR/betterleaks"
}

add_ahead_commit() {
  echo "x=1" > "$REPO/config.txt"
  git -C "$REPO" add config.txt
  git -C "$REPO" commit -qm ahead
}

# run_pre <command>：以 PreToolUse 的 stdin 形状调用 hook
run_pre() {
  local cmd="$1"
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"$REPO","tool_input":{"command":$(jq -Rn --arg c "$cmd" '$c')}}
EOF
}

# betterleaks v2 的报告：{schema_version, findings, scan}；fingerprint 是密钥值的 SHA-256
FP="$(printf '%064d' 0 | tr 0 a)"
CLEAN='{"schema_version":"1","findings":[],"scan":{"state":"complete"}}'
FINDING='{"schema_version":"1","findings":[{"rule_id":"aws-access-key","match":{"full":"REDACTED","value":"REDACTED","fingerprint":"'"$FP"'"},"attributes":{"git.sha":"0123456789abcdef"},"location":{"path":"config.txt","start_line":3}}],"scan":{"state":"complete"}}'

# many_findings <n>：n 条发现的完整报告
many_findings() {
  jq -nc --argjson n "$1" --arg fp "$FP" '{schema_version:"1",findings:[range(0;$n) | {rule_id:"generic-api-key",match:{fingerprint:$fp},attributes:{"git.sha":"abcdef0123456789"},location:{path:"f\(.).txt",start_line:1}}],scan:{state:"complete"}}'
}

# ---------- PreToolUse: 触发条件 ----------

@test "non-push commands pass through: exit 0, no output, scanner not invoked" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  for cmd in "git status" "git commit -m x" "git add -A && git commit -m x" "git log | grep push" "echo pushing" "npm run push-notify" "git stash push -m wip" "git config remote.origin.push HEAD" "git remote show origin | grep -i push"; do
    run_pre "$cmd"
    [ "$status" -eq 0 ] || { echo "cmd=$cmd status=$status"; false; }
    [ -z "$output" ] || { echo "cmd=$cmd output=$output"; false; }
  done
  [ ! -s "$STUB_LOG" ] || { echo "scanner was invoked:"; cat "$STUB_LOG"; false; }
}

@test "push command variants all trigger the scan" {
  stub_betterleaks 0
  add_ahead_commit
  for cmd in "git push" "git push origin main" "git push -u origin HEAD" "git -C \"$REPO\" push" "git --no-pager push" "git -c push.default=current push" "cd \"$REPO\" && git push --force-with-lease"; do
    : > "$STUB_LOG"
    run_pre "$cmd"
    [ "$status" -eq 0 ] || { echo "cmd=$cmd status=$status"; false; }
    [ -s "$STUB_LOG" ] || { echo "scanner not invoked for: $cmd"; false; }
  done
}

@test "GOX_GUARD_SKIP=1 bypasses everything (exit 0, no output, scanner not invoked)" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run env GOX_GUARD_SKIP=1 PATH="$STUB_DIR:/usr/bin:/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$STUB_LOG" ]
}

@test "cwd outside any git repo denies an unresolved push without invoking the scanner" {
  stub_betterleaks 1 "$FINDING"
  run env PATH="$STUB_DIR:/usr/bin:/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$BATS_TEST_TMPDIR","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  jq -e '.hookSpecificOutput.permissionDecision == "deny"' <<<"$output"
  [ ! -s "$STUB_LOG" ]
}

@test "nothing ahead of the remote: allow without invoking the scanner" {
  stub_betterleaks 1 "$FINDING"
  run_pre "git push"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$STUB_LOG" ]
}

# ---------- PreToolUse: 扫描结果 ----------

@test "clean scan (exit 0) allows the push silently" {
  stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "scanner gets exactly the commits no remote has, on stdin; redaction on, validation off" {
  stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  args="$(cat "$STUB_LOG")"
  [[ "$args" == "git . --commit-list-file - "* ]] || { echo "args=$args"; false; }
  [ "$(cat "$STUB_LOG.commits")" = "$(git -C "$REPO" rev-parse HEAD)" ] || { cat "$STUB_LOG.commits"; false; }
  [[ "$args" == *"--redact"* ]]
  # v2 的 -v 是在线验证，且可由环境变量打开：必须显式关闭
  [[ "$args" == *"--validate=false --analyze=false"* ]]
  [[ " $args " != *" -v "* ]]
  [[ "$args" == *"--no-banner"* ]]
  [[ "$args" == *"-o -"* ]]
}

@test "git push --all widens the range to every local branch" {
  stub_betterleaks 0
  add_ahead_commit
  git -C "$REPO" checkout -qb other
  echo "y=2" > "$REPO/other.txt"
  git -C "$REPO" add other.txt
  git -C "$REPO" commit -qm other
  git -C "$REPO" checkout -q main
  run_pre "git push --all"
  [ "$(sort "$STUB_LOG.commits")" = "$(git -C "$REPO" rev-list --branches --not --remotes | sort)" ] || { cat "$STUB_LOG.commits"; false; }
  [ "$(wc -l < "$STUB_LOG.commits")" -eq 2 ]
}

@test "repo-root .betterleaksignore is passed explicitly; one chosen through the environment is left to the scanner" {
  stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  [[ "$(cat "$STUB_LOG")" != *"--ignore-file"* ]] || { cat "$STUB_LOG"; false; }
  printf '%s\n' "$FP" > "$REPO/.betterleaksignore"
  run_pre "git push"
  [[ "$(tail -n 1 "$STUB_LOG")" == *" --ignore-file .betterleaksignore "* ]] || { cat "$STUB_LOG"; false; }
  : > "$STUB_LOG"
  run env BETTERLEAKS_IGNORE_FILE=/elsewhere PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ -s "$STUB_LOG" ]
  [[ "$(cat "$STUB_LOG")" != *"--ignore-file"* ]] || { cat "$STUB_LOG"; false; }
}

@test "betterleaks 1.x: deny and ask for an upgrade, without running a scan" {
  STUB_VERSION=1.10.1 stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "brew upgrade betterleaks" <<<"$reason"
  grep -qi "do not upgrade it yourself" <<<"$reason"
  grep -q "GOX_GUARD_SKIP=1" <<<"$reason"
  [ ! -s "$STUB_LOG" ]
}

@test "a self-built scanner reports its version as dev and is not turned away" {
  STUB_VERSION=dev stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "output=$output"; false; }
  [ -s "$STUB_LOG" ]
}

@test "exit 0 without a report that says the scan completed is a failure, not a pass" {
  stub_betterleaks 0 '{"schema_version":"1","findings":[],"scan":{"state":"incomplete"}}'
  add_ahead_commit
  run_pre "git push"
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason' | grep -q "the scanner failed (exit 0)"
  stub_betterleaks 0 'not a report'
  run_pre "git push"
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
}

@test "a scan that outlives the timeout is killed and denies the push" {
  cat > "$STUB_DIR/betterleaks" <<'EOF'
#!/usr/bin/env bash
[ "$1" = version ] && { echo 2.0.3; exit 0; }
exec sleep 30
EOF
  chmod +x "$STUB_DIR/betterleaks"
  add_ahead_commit
  SECONDS=0
  run env GOX_GUARD_SCAN_TIMEOUT=1 PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$SECONDS" -lt 10 ] || { echo "took ${SECONDS}s"; false; }
  [ "$status" -eq 0 ]
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "did not finish within 1s" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "GOX_GUARD_SKIP=1" <<<"$reason"
}

@test "scanner warnings are shown with the findings (e.g. ignore entries in the old format)" {
  cat > "$STUB_DIR/betterleaks" <<EOF
#!/usr/bin/env bash
[ "\$1" = version ] && { echo 2.0.3; exit 0; }
echo "warning: .betterleaksignore:1: SHA-256 digest must be exactly 64 hexadecimal characters; entry ignored" >&2
printf '%s\n' '$FINDING'
exit 1
EOF
  chmod +x "$STUB_DIR/betterleaks"
  add_ahead_commit
  run_pre "git push"
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "Push blocked: 1 potential secret" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "entry ignored" <<<"$reason"
}

@test "findings (exit 1) deny the push with one line per finding and the verdict rule" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.hookEventName == "PreToolUse"'
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  # 一行一条：规则 文件:行 @提交 fp=指纹
  grep -qE "^aws-access-key +config.txt:3 +@01234567 +fp=${FP}\$" <<<"$reason"
  # 裁定规则：真密钥删除并轮换 / 误报两个出口 / 绝不加白真值；细则指向随插件发布的技能
  grep -q "rotate" <<<"$reason"
  grep -q "betterleaks:allow" <<<"$reason"
  grep -q ".betterleaksignore" <<<"$reason"
  grep -q "Never allowlist a real secret" <<<"$reason"
  grep -q 'skill `secret-triage`' <<<"$reason"
  [ -f "$BATS_TEST_DIRNAME/../skills/secret-triage/SKILL.md" ]
  # 配置是团队策略，由用户决定，文案不能把它当成直接可用的出口
  ! grep -q ".betterleaks.toml" <<<"$reason"
  # 清单完整时不附重扫命令
  ! grep -q "commit-list-file" <<<"$reason"
  ! grep -q "Scanner warnings" <<<"$reason"
  # 有发现时不提逃生口
  ! grep -q "GOX_GUARD_SKIP" <<<"$reason"
  # 不回显 match 字段
  ! grep -q 'REDACTED' <<<"$reason"
  # 单条发现的文案不超过 600 字符
  [ "${#reason}" -lt 600 ] || { echo "reason too long: ${#reason}"; false; }
}

@test "findings list is capped at 10 with a count of the rest" {
  many="$(many_findings 14)"
  stub_betterleaks 1 "$many"
  add_ahead_commit
  run_pre "git push"
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  [ "$(grep -c '^generic-api-key ' <<<"$reason")" -eq 10 ]
  grep -q "and 4 more" <<<"$reason"
  grep -q "Push blocked: 14 potential secret" <<<"$reason"
  # 截断时给出可直接复制的完整清单命令：同一批提交、保持脱敏、不开在线验证，输出格式与上面一致
  full="$(grep -- '--commit-list-file' <<<"$reason")"
  head="$(git -C "$REPO" rev-parse HEAD)"
  [[ "$full" == *"git rev-list $head --not --remotes | "* ]] || { echo "full=$full"; false; }
  [[ "$full" == *"--redact"* ]]
  [[ "$full" == *"--validate=false --analyze=false"* ]]
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash -c "$full"
  [ "$status" -eq 0 ] || { echo "full=$full output=$output"; false; }
  [ "$(grep -c '^generic-api-key  f[0-9]*\.txt:1  @abcdef01  fp=' <<<"$output")" -eq 14 ] || { echo "output=$output"; false; }
}

# ---------- 仓库内的 .betterleaks.toml ----------

@test "repo .betterleaks.toml is passed to the scanner explicitly, and to the printed full-list command" {
  many="$(many_findings 11)"
  stub_betterleaks 1 "$many"
  add_ahead_commit
  printf '[extend]\nuseDefault = true\n' > "$REPO/.betterleaks.toml"
  run_pre "git push"
  [[ "$(cat "$STUB_LOG")" == *" -c .betterleaks.toml "* ]] || { cat "$STUB_LOG"; false; }
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -- '--commit-list-file' <<<"$reason" | grep -q -- ' -c .betterleaks.toml '
}

@test "no repo config: the plugin's default config is passed; a config chosen through the environment: no -c" {
  stub_betterleaks 0
  add_ahead_commit
  run_pre "git push"
  default_cfg="$(cd "$BATS_TEST_DIRNAME/../lib" && pwd)/betterleaks.toml"
  [ -f "$default_cfg" ]
  [[ "$(cat "$STUB_LOG")" == *" -c $default_cfg "* ]] || { cat "$STUB_LOG"; false; }
  printf '[extend]\nuseDefault = true\n' > "$REPO/.betterleaks.toml"
  : > "$STUB_LOG"
  run env BETTERLEAKS_CONFIG=/elsewhere.toml PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ -s "$STUB_LOG" ]
  [[ "$(cat "$STUB_LOG")" != *" -c "* ]] || { cat "$STUB_LOG"; false; }
}

@test "repo config with neither rules nor [extend] would scan nothing: deny without invoking the scanner" {
  stub_betterleaks 0
  add_ahead_commit
  printf 'title = "nothing to scan with"\n' > "$REPO/.betterleaks.toml"
  run_pre "git push"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason' | grep -q "useDefault = true"
  [ ! -s "$STUB_LOG" ]
}

@test "real scanner: with no repo config, a mock- value passes and any other value is still reported" {
  command -v betterleaks >/dev/null 2>&1 || skip "betterleaks is not installed on this machine"
  # betterleaks:allow 只作用于本文件这两行；生成的 a_test.go 不带注释，仍会被扫到
  printf 'package x\n\nvar a = cfg{Password: "mock-password"}\n' > "$REPO/a_test.go"  # betterleaks:allow
  git -C "$REPO" add a_test.go
  git -C "$REPO" commit -qm mock
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "output=$output"; false; }
  printf 'var b = cfg{Password: "other-fixture-pw"}\n' >> "$REPO/a_test.go"  # betterleaks:allow
  git -C "$REPO" commit -qam other
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "Push blocked: 1 potential secret" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "a_test.go:4 " <<<"$reason"
}

@test "real scanner: a value allowlist in the repo config clears the mock fixture and nothing else" {
  command -v betterleaks >/dev/null 2>&1 || skip "betterleaks is not installed on this machine"
  # betterleaks:allow 只作用于本文件这两行；生成的 a_test.go 不带注释，仍会被扫到
  printf 'package x\n\nvar a = cfg{Password: "mock-fixture-pw"}\n' > "$REPO/a_test.go"  # betterleaks:allow
  printf 'var b = cfg{Password: "other-fixture-pw"}\n' >> "$REPO/a_test.go"  # betterleaks:allow
  # 与 secret-triage 技能给出的写法一致：顶层 filter 必须在 [extend] 之前
  cat > "$REPO/.betterleaks.toml" <<'EOF'
filter = 'matchesAny(finding["secret"], [`^mock-`])'

[extend]
useDefault = true
EOF
  git -C "$REPO" add a_test.go .betterleaks.toml
  git -C "$REPO" commit -qm fixture
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "Push blocked: 1 potential secret" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "a_test.go:4 " <<<"$reason"
}

@test "real scanner: a repo config that cannot load denies with the scanner's error" {
  command -v betterleaks >/dev/null 2>&1 || skip "betterleaks is not installed on this machine"
  add_ahead_commit
  # 2.0.3 加载失败时退出码同样是 1，但没有报告；规则正则写错是其中一种
  printf '[extend]\nuseDefault = true\n\n[[rules]]\nid = "broken"\nregex = "("\n' > "$REPO/.betterleaks.toml"
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "the scanner failed" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "unable to load config" <<<"$reason"
  ! grep -q "potential secret" <<<"$reason"
}

@test "real scanner: a value fingerprint in the working-tree .betterleaksignore clears a finding in an older pending commit" {
  command -v betterleaks >/dev/null 2>&1 || skip "betterleaks is not installed on this machine"
  printf 'package x\n\nvar c = cfg{Password: "fixture-password"}\n' > "$REPO/a_test.go"  # betterleaks:allow
  git -C "$REPO" add a_test.go
  git -C "$REPO" commit -qm fixture
  git -C "$REPO" rm -q a_test.go
  git -C "$REPO" commit -qm "drop fixture"
  # 后续提交删掉该行不会消除发现：扫描读的是每个提交的 diff
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "^generic-password  a_test.go:3  @" <<<"$reason" || { echo "reason=$reason"; false; }
  fp="$(sed -n 's/.* fp=//p' <<<"$reason")"
  # v2 的指纹是密钥值的 SHA-256，与 betterleaks fingerprint 的输出一致
  [ "$fp" = "$(printf 'fixture-password' | betterleaks fingerprint)" ] || { echo "reason=$reason"; false; }  # betterleaks:allow
  # ignore 文件取自工作树（未提交也生效），# 开头为注释
  printf '# verified fixture\n%s\n' "$fp" > "$REPO/.betterleaksignore"
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "output=$output"; false; }
}

@test "real scanner: a push from inside a submodule checkout is scanned (its Git storage lies outside its directory)" {
  command -v betterleaks >/dev/null 2>&1 || skip "betterleaks is not installed on this machine"
  SUPER="$BATS_TEST_TMPDIR/super"
  git init -q -b main "$SUPER"
  git -C "$SUPER" -c protocol.file.allow=always submodule add -q "$REMOTE" sub
  SUB="$SUPER/sub"
  [ -f "$SUB/.git" ]
  git -C "$SUB" config user.email t@example.com
  git -C "$SUB" config user.name t
  printf 'package x\n\nvar c = cfg{Password: "fixture-password"}\n' > "$SUB/a_test.go"  # betterleaks:allow
  git -C "$SUB" add a_test.go
  git -C "$SUB" commit -qm fixture
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin:$(dirname "$(command -v betterleaks)")" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$SUB","tool_input":{"command":"git push"}}
EOF
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "Push blocked: 1 potential secret" <<<"$reason" || { echo "reason=$reason"; false; }
  grep -q "a_test.go:3 " <<<"$reason"
}

@test "scanner failure (unexpected exit code) denies with the error, not a silent allow" {
  cat > "$STUB_DIR/betterleaks" <<'EOF'
#!/usr/bin/env bash
[ "$1" = version ] && { echo 2.0.3; exit 0; }
echo "fatal: something broke" >&2
exit 126
EOF
  chmod +x "$STUB_DIR/betterleaks"
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "something broke" <<<"$reason"
  grep -q "GOX_GUARD_SKIP=1" <<<"$reason"
}

@test "exit 1 without a report is a scanner failure (e.g. config that cannot load), not findings" {
  cat > "$STUB_DIR/betterleaks" <<'EOF'
#!/usr/bin/env bash
[ "$1" = version ] && { echo 2.0.3; exit 0; }
echo "FTL compiling global filter: unknown name" >&2
exit 1
EOF
  chmod +x "$STUB_DIR/betterleaks"
  add_ahead_commit
  run_pre "git push"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "the scanner failed (exit 1)" <<<"$reason"
  grep -q "compiling global filter" <<<"$reason"
  ! grep -q "potential secret" <<<"$reason"
}

# ---------- 缺 betterleaks ----------

@test "betterleaks missing: deny the push, tell the model to ask the user to install (never self-install)" {
  add_ahead_commit
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"tool_name":"Bash","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  command -v betterleaks >/dev/null 2>&1 && skip "betterleaks is installed on this machine"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  reason="$(echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason')"
  grep -q "brew install betterleaks" <<<"$reason"
  grep -qi "do not install it yourself" <<<"$reason"
  grep -q "GOX_GUARD_SKIP=1" <<<"$reason"
}

@test "SessionStart with betterleaks missing: additionalContext names the gate and the install command" {
  run env PATH="/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" SessionStart
  command -v betterleaks >/dev/null 2>&1 && skip "betterleaks is installed on this machine"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"'
  ctx="$(echo "$output" | jq -er '.hookSpecificOutput.additionalContext')"
  grep -q "gox-guard" <<<"$ctx"
  grep -q "git push" <<<"$ctx"
  grep -q "brew install betterleaks" <<<"$ctx"
  grep -qi "do not install it yourself" <<<"$ctx"
  [ "${#ctx}" -lt 300 ] || { echo "context too long: ${#ctx}"; false; }
}

@test "SessionStart with betterleaks present: one short line telling the model to push in a command of its own" {
  stub_betterleaks 0
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" SessionStart
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"'
  ctx="$(echo "$output" | jq -er '.hookSpecificOutput.additionalContext')"
  grep -qF 'Run `git push` as its own command' <<<"$ctx"
  grep -q "nothing chained before it" <<<"$ctx"
  # 每个会话都会付这一句的开销，必须短；也不能和缺依赖的提示混在一起
  [ "${#ctx}" -lt 160 ] || { echo "context too long: ${#ctx}"; false; }
  ! grep -q "not installed" <<<"$ctx"
}

@test "SessionStart with betterleaks 1.x: says pushes are blocked until the user upgrades" {
  STUB_VERSION=v1.10.1 stub_betterleaks 0
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" SessionStart
  [ "$status" -eq 0 ]
  ctx="$(echo "$output" | jq -er '.hookSpecificOutput.additionalContext')"
  grep -q "brew upgrade betterleaks" <<<"$ctx"
  grep -qi "do not upgrade it yourself" <<<"$ctx"
  [ "${#ctx}" -lt 300 ] || { echo "context too long: ${#ctx}"; false; }
}

# ---------- 退出码 ----------

@test "never exits non-zero: unknown event, bad JSON, empty stdin" {
  run bash "$HOOK" BogusEvent
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run bash "$HOOK" PreToolUse <<<'not-json'
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run bash "$HOOK" PreToolUse </dev/null
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

# ---------- 缺 jq ----------
# 系统目录里可能自带 jq（新版 macOS 的 /usr/bin），所以搭一个只软链脚本所需工具、独缺 jq 的 PATH。

nojq_path() {
  local d="$BATS_TEST_TMPDIR/nojq"
  mkdir -p "$d"
  local t
  for t in bash sh git grep cat sed tail mktemp rm dirname env; do
    ln -sf "$(command -v "$t")" "$d/$t"
  done
  printf '%s' "$d"
}

@test "jq missing + push: deny with a fixed JSON naming jq (no silent allow)" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason' | grep -q "brew install jq"
  echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason' | grep -q "GOX_GUARD_SKIP=1"
}

@test "jq missing still denies a bare git push at the end of a JSON string" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_input":{"command":"git push"}}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
}

@test "jq missing still denies an absolute Git executable path" {
  P="$(nojq_path)"
  for input in '{"tool_input":{"command":"/usr/bin/git push origin main"}}' \
    '{"tool_input":{"command":"\"/usr/bin/git\" push origin main"}}' \
    '{"tool_input":{"command":"\"/usr/bin/git\" -C \"/repo with spaces\" push"}}'; do
    run env PATH="$P" bash "$HOOK" PreToolUse <<<"$input"
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  done
}

@test "jq missing still denies a push on a later or continued line" {
  P="$(nojq_path)"
  for input in '{"tool_input":{"command":"git add a\ngit push"}}' \
    '{"tool_input":{"command":"git \\\n  push origin main"}}' \
    '{"tool_input":{"command":"git pu\\\nsh origin main"}}' \
    '{"tool_input":{"command":"# note\\\ngit push"}}'; do
    run env PATH="$P" bash "$HOOK" PreToolUse <<<"$input"
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' || { echo "input=$input"; false; }
  done
}

@test "the bypass hint says a command prefix does nothing" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_input":{"command":"git push"}}'
  echo "$output" | jq -er '.hookSpecificOutput.permissionDecisionReason' | grep -q "prefixing the command does nothing"
}

@test "jq missing + non-push or GOX_GUARD_SKIP: exit 0, no output" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_input":{"command":"git status"}}'
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run env PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_input":{"command":"git stash push -m wip"}}'
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run env GOX_GUARD_SKIP=1 PATH="$P" bash "$HOOK" PreToolUse <<<'{"tool_input":{"command":"git push"}}'
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "jq missing at SessionStart: fixed additionalContext names jq and the install command" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$HOOK" SessionStart </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"'
  echo "$output" | jq -er '.hookSpecificOutput.additionalContext' | grep -q "brew install jq"
}

@test "Cursor adapter denies a top-level command without relying on plugin root variables" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$CURSOR_HOOK" PreToolUse <<EOF
{"tool_name":"Shell","cwd":"$REPO","command":"git push"}
EOF
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.permission == "deny"'
  echo "$output" | jq -e '.user_message == .agent_message'
  echo "$output" | jq -e 'has("hookSpecificOutput") | not'
  reason="$(echo "$output" | jq -er '.user_message')"
  grep -qE '^aws-access-key +config.txt:3 +@01234567 +fp=' <<<"$reason"
}

@test "Cursor adapter denies native preToolUse input even with both plugin root variables" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run env CURSOR_PLUGIN_ROOT=/cursor CLAUDE_PLUGIN_ROOT=/claude PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$CURSOR_HOOK" PreToolUse <<EOF
{"tool_name":"Shell","cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.permission == "deny"'
  echo "$output" | jq -e 'has("hookSpecificOutput") | not'
}

@test "base guard keeps Claude deny even with both plugin root variables" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run env CURSOR_PLUGIN_ROOT=/cursor CLAUDE_PLUGIN_ROOT=/claude PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK" PreToolUse <<EOF
{"cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'
  echo "$output" | jq -e 'has("permission") | not'
}

@test "Cursor adapter without jq preserves push denial and sends the reason to the agent" {
  P="$(nojq_path)"
  for input in '{"command":"git push origin main"}' '{"tool_input":{"command":"git push"}}'; do
    run env PATH="$P" bash "$CURSOR_HOOK" PreToolUse <<<"$input"
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.permission == "deny" and .user_message == .agent_message'
    echo "$output" | jq -er '.user_message' | grep -q "jq"
  done
}

@test "Cursor adapter without jq explicitly allows non-push and explicit bypass" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$CURSOR_HOOK" PreToolUse <<<'{"command":"git status"}'
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  jq -e ' . == {permission: "allow"} ' <<<"$output"
  run env GOX_GUARD_SKIP=1 PATH="$P" bash "$CURSOR_HOOK" PreToolUse <<<'{"command":"git push"}'
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  jq -e ' . == {permission: "allow"} ' <<<"$output"
}

@test "Cursor adapter reports missing jq at session start without blocking the session" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$CURSOR_HOOK" SessionStart </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '(.additional_context | contains("jq")) and (has("permission") | not)'
}

@test "Cursor adapter explicitly allows a clean scan and explicit bypass" {
  stub_betterleaks 0
  add_ahead_commit
  run env GOX_GUARD_BIN="$STUB_DIR/betterleaks" bash "$CURSOR_HOOK" PreToolUse <<EOF
{"cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  jq -e ' . == {permission: "allow"} ' <<<"$output"
  [ -s "$STUB_LOG" ]
  stub_betterleaks 1 "$FINDING"
  : > "$STUB_LOG"
  run env GOX_GUARD_SKIP=1 GOX_GUARD_BIN="$STUB_DIR/betterleaks" bash "$CURSOR_HOOK" PreToolUse <<EOF
{"cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  jq -e ' . == {permission: "allow"} ' <<<"$output"
  [ ! -s "$STUB_LOG" ]
}

@test "Cursor adapter translates scanner absence at session start and before a push" {
  P="$(nojq_path)"
  ln -s "$(command -v jq)" "$P/jq"
  add_ahead_commit
  run env GOX_GUARD_BIN= PATH="$P" bash "$CURSOR_HOOK" SessionStart </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | jq -er '.additional_context' | grep -q "brew install betterleaks"
  run env GOX_GUARD_BIN= PATH="$P" bash "$CURSOR_HOOK" PreToolUse <<EOF
{"cwd":"$REPO","tool_input":{"command":"git push"}}
EOF
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.permission == "deny" and .user_message == .agent_message'
  echo "$output" | jq -er '.agent_message' | grep -q "brew install betterleaks"
}

@test "script never enables validation and always redacts (static check)" {
  grep -q -- '--validate=false --analyze=false --redact' "$HOOK"
  ! grep -qE -- '--(validate|analyze)( |=true|\))' "$HOOK"
}

@test "Cursor adapter explicitly allows non-push, no pending commits and deletions without scanning" {
  stub_betterleaks 1 "$FINDING"
  for command in 'git status' 'git push' 'git push origin :old'; do
    input="$(jq -nc --arg cwd "$REPO" --arg command "$command" '{cwd:$cwd,tool_input:{command:$command}}')"
    run env GOX_GUARD_BIN="$STUB_DIR/betterleaks" bash "$CURSOR_HOOK" PreToolUse <<<"$input"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    jq -e '. == {permission: "allow"}' <<<"$output"
    [ ! -s "$STUB_LOG" ]
  done
}

# ---------- Antigravity 适配 ----------

AGY_HOOK="$BATS_TEST_DIRNAME/../hooks/secrets-antigravity.sh"

# run_agy <command> [Cwd]：以 agy PreToolUse 的 stdin 形状调用适配脚本；.cwd 指向别处，验证 Cwd 优先
run_agy() {
  local input
  input="$(jq -nc --arg c "$1" --arg d "${2:-}" --arg w "$BATS_TEST_TMPDIR" \
    '{hookEventName: "PreToolUse", cwd: $w, lastUserInput: "git push",
      toolCall: {name: "run_command", args: ({CommandLine: $c} + (if $d == "" then {} else {Cwd: $d} end))}}')"
  run env PATH="$STUB_DIR:/usr/bin:/bin:/opt/homebrew/bin" bash "$AGY_HOOK" <<<"$input"
}

@test "Antigravity adapter denies a push with findings in the Cwd repo, in agy format" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run_agy "git push" "$REPO"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.decision == "deny" and (has("hookSpecificOutput") | not)'
  echo "$output" | jq -er '.reason' | grep -qE '^aws-access-key +config.txt:3 +@01234567 +fp='
}

@test "Antigravity adapter stays silent for non-push commands and clean pushes" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run_agy "git status" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$STUB_LOG" ]
  stub_betterleaks 0
  run_agy "git push" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -s "$STUB_LOG" ]
}

@test "Antigravity adapter resolves a relative Cwd against the agent cwd" {
  stub_betterleaks 1 "$FINDING"
  add_ahead_commit
  run_agy "git push" "repo"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.decision == "deny"'
}

@test "Antigravity adapter without jq still denies a push and names jq" {
  P="$(nojq_path)"
  run env PATH="$P" bash "$AGY_HOOK" <<<'{"toolCall":{"name":"run_command","args":{"CommandLine":"git push"}}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision":"deny"'* ]]
  [[ "$output" == *jq* ]]
}
