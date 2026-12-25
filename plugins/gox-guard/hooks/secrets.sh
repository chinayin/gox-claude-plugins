#!/usr/bin/env bash
# gox-guard / secrets：Claude 执行 `git push` 前，用 betterleaks 扫"本地有、任何远端都没有"
# 的那段提交；有发现就拒绝这次 push。不碰 commit，不写用户 repo，不安装任何东西。
#
# 事件名由 hooks.json 以 $1 传入：
#   SessionStart —— 检查依赖（jq、betterleaks 2.x），缺失或版本过旧时提示一句；齐全时只说一句
#                   push 要单独执行，省掉"push 前接了别的命令 → 被拒 → 重试"的那个来回。
#   PreToolUse   —— 从 stdin 的 hook 输入取 Bash 命令与 cwd，命中 push 才扫描。
#
# 退出码永远 0（hook 非零会干扰会话）。拦截写在 stdout，不靠退出码。
# Claude：hookSpecificOutput.permissionDecision=deny。
# 因此只 set -u，不用 -e/pipefail。依赖缺失、扫描器出错都拦（闸门静默放行等于没有），
# 唯一逃生口是环境变量 GOX_GUARD_SKIP=1。给模型的文案只在拦截时出现，并尽量短。
set -u

EVENT="${1:-}"
case "$EVENT" in
  SessionStart|PreToolUse) ;;
  *) exit 0 ;;
esac

MAX_FINDINGS=10
# hook 自身 90 秒超时，而超时等于放行；扫描必须先于它结束并拒绝。环境变量仅供测试缩短等待。
SCAN_TIMEOUT="${GOX_GUARD_SCAN_TIMEOUT:-60}"

# ---------- 文案（反引号是给模型看的 markdown） ----------
# shellcheck disable=SC2016
{
  MSG_NO_JQ='jq is not installed, so gox-guard cannot read hook input. Ask the user to run `brew install jq` (do not install it yourself).'
  MSG_NO_SCANNER='betterleaks is not installed. Ask the user to run `brew install betterleaks` (do not install it yourself).'
  MSG_OLD_SCANNER='gox-guard needs betterleaks 2.0 or later; this one is older. Ask the user to run `brew upgrade betterleaks` (do not upgrade it yourself).'
  MSG_PUSH_ALONE='Run `git push` as its own command, with nothing chained before it: the pending commits are scanned for secrets first.'
  MSG_BYPASS='Bypass only if the user explicitly asks: they set GOX_GUARD_SKIP=1 in the environment that starts the agent; prefixing the command does nothing.'
  MSG_EMPTY_CONFIG='`.betterleaks.toml` has neither `[[rules]]` nor `[extend]`, so the scan would check nothing. It needs `[extend]` with `useDefault = true`; ask the user before changing scanner config.'
  MSG_TRIAGE='Real secret: remove it from the commit(s), then tell the user to rotate it. False positive: a `betterleaks:allow` comment on that line in the commit that adds it, or its fp in `.betterleaksignore` at the repo root when the line is already committed. Never allowlist a real secret. Steps: skill `secret-triage`.'
}

# `git [全局选项...] push`：git 与 push 之间只允许 - 开头的选项及其取值（-C dir、-c k=v），
# 所以 `git stash push`、`git log | grep push` 都不算；段由 ; & | 分隔，链式命令任一段命中即可。
SHELL_PART="(\"[^\"]*\"|'[^']*'|[^[:space:];&|\"'])"
# 同时覆盖直接路径及带引号的程序词；是否可扫描仍由范围解析决定。
GIT_WORD="(git|[^[:space:];&|\"']*/git|\"[^\"]*/git\"|'[^']*/git'|\"git\"|'git')"
PUSH_RE="(^|[^[:alnum:]_./-])${GIT_WORD}([[:space:]]+-${SHELL_PART}*([[:space:]]+${SHELL_PART}+)?)*[[:space:]]+push([[:space:]]|$|[;&|)\"'\`])"

# grep 按行匹配，而行尾反斜杠会把 `git \` 与下一行的 push 接成一条命令，所以还要看接行后的文本。
# 原文也要看：注释和引用 heredoc 里的行尾反斜杠不接行，只看接行结果会漏掉下一行的 push。
mentions_push() {  # $1 原文  $2 接行后的文本
  printf '%s\n%s\n' "$1" "$2" | grep -Eq "$PUSH_RE"
}

# ---------- 输出 ----------
# 固定文案不含双引号与反斜杠，可以不经 jq 直接拼 JSON；含动态内容的 deny 交给 jq 转义。
# 输出固定为 Claude 协议；其他平台由各自入口适配。
emit_context() {  # $1 事件名  $2 文案
  printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"[gox-guard/secrets] %s"}}\n' "$1" "$2"
  exit 0
}
emit_deny_plain() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"[gox-guard/secrets] Push blocked: %s"}}\n' "$1"
  exit 0
}
emit_deny() {
  jq -n --arg reason "[gox-guard/secrets] Push blocked: $1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$reason}}' \
    || exit 0
  exit 0
}

# GOX_GUARD_BIN 可显式指定扫描器路径（测试或非标准安装位置），否则查 PATH
find_scanner() {
  if [ -n "${GOX_GUARD_BIN:-}" ] && [ -x "${GOX_GUARD_BIN}" ]; then
    printf '%s\n' "$GOX_GUARD_BIN"
    return 0
  fi
  command -v betterleaks 2>/dev/null
}

# v2 换了参数、报告结构和 ignore 文件格式。只认明确的 0.x / 1.x：自行编译的版本号是 dev，不能误拦。
scanner_too_old() {  # $1 扫描器路径
  case "$("$1" version 2>/dev/null)" in
    0.*|1.*|v0.*|v1.*) return 0 ;;
  esac
  return 1
}

HAVE_JQ=0
command -v jq >/dev/null 2>&1 && HAVE_JQ=1

# ---------- SessionStart ----------
if [ "$EVENT" = "SessionStart" ]; then
  [ "$HAVE_JQ" -eq 1 ] || emit_context SessionStart "This session blocks \`git push\` until its secret scan can run. $MSG_NO_JQ"
  SCANNER="$(find_scanner || true)"
  [ -n "$SCANNER" ] || emit_context SessionStart "This session scans pending commits for secrets before \`git push\`; pushes are blocked until the scanner is present. $MSG_NO_SCANNER"
  scanner_too_old "$SCANNER" && emit_context SessionStart "This session scans pending commits for secrets before \`git push\`; pushes are blocked until the scanner is upgraded. $MSG_OLD_SCANNER"
  emit_context SessionStart "$MSG_PUSH_ALONE"
fi

# ---------- PreToolUse ----------
[ "${GOX_GUARD_SKIP:-}" = "1" ] && exit 0
[ -t 0 ] && exit 0                       # 没有 stdin 就不是 hook 调用

INPUT="$(cat 2>/dev/null || true)"
[ -n "$INPUT" ] || exit 0

# 没有 jq 解析不了输入：对原始 JSON 跑同一条正则，命中即拦并要求装 jq
if [ "$HAVE_JQ" -eq 0 ]; then
  # 还原 JSON 中的转义双引号，保留路径里的空格；正则也接受字符串结束引号。
  RAW="${INPUT//\\\"/\"}"
  RAW="${RAW//\\t/ }"
  # JSON 里的续行是 \\\n 四个字符，换行是 \n；不还原的话 n 会紧贴下一行的 git，匹配不到。
  NL=$'\n'
  JOINED="${RAW//\\\\\\n/}"
  mentions_push "${RAW//\\n/$NL}" "${JOINED//\\n/$NL}" || exit 0
  emit_deny_plain "pending commits cannot be checked. $MSG_NO_JQ $MSG_BYPASS"
fi

# 按 Claude 协议读取命令；其他平台的字段差异由入口适配。
CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null || true)"
[ -n "$CMD" ] || exit 0
JOINED="$CMD"
case "$CMD" in
  *$'\\\n'*) JOINED="$(printf '%s' "$CMD" | jq -Rrs 'split("\\\n") | join("")')" ;;
esac
mentions_push "$CMD" "$JOINED" || exit 0

CWD="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null || true)"
[ -n "$CWD" ] || CWD="$PWD"
GUARD_LIB_DIR="$(cd "$(dirname "$0")/../lib" 2>/dev/null && pwd)" || emit_deny "push scope helper is missing. Reinstall gox-guard."
# 搜索/打印参数中的 git push 不代表执行；只有完整确认的文本命令可跳过。
# 分词失败或 helper 缺失继续走原来的保守拒绝路径。这里只看原文：接行会改变 heredoc 的结束位置。
if printf '%s' "$CMD" | jq -Rse --arg mode text -f "$GUARD_LIB_DIR/literal-args.jq" >/dev/null 2>&1; then
  exit 0
fi
# shellcheck source=../lib/push-scope.sh
source "$GUARD_LIB_DIR/push-scope.sh" || emit_deny "push scope helper could not be loaded."
resolve_push_scope "$JOINED" "$CWD" || emit_deny "${SCOPE_ERROR:-the push repository or source commits could not be determined safely. Run git push as a separate command with literal paths and explicit source refs; avoid shell expansions and unsupported options.}"
[ "${#RANGE[@]}" -gt 0 ] || exit 0
RANGE+=(--not --remotes)
COMMITS="$(git -C "$REPO" rev-list "${RANGE[@]}" 2>/dev/null)" || emit_deny "pending commits could not be enumerated. Check the repository and push source refs."
[ -n "$COMMITS" ] || exit 0   # 没有待推送提交，不必扫。
AHEAD="$(grep -c . <<<"$COMMITS")"

SCANNER="$(find_scanner || true)"
[ -n "$SCANNER" ] || emit_deny "$AHEAD pending commit(s) cannot be checked. $MSG_NO_SCANNER $MSG_BYPASS"
scanner_too_old "$SCANNER" && emit_deny "$AHEAD pending commit(s) cannot be checked. $MSG_OLD_SCANNER $MSG_BYPASS"

# 配置与 ignore 文件都由调用方显式选择：betterleaks 不自动发现仓库内的任何文件。
# 配置：环境变量已指定时不干预；否则用仓库根的 .betterleaks.toml（取自工作树）；仓库也没有时用
# 插件自带的 lib/betterleaks.toml（内置规则 + 放行 mock- 开头的值）。既无规则也不继承默认规则的
# 仓库配置会让扫描什么都不查，按闸门失效拒绝。
CONFIG=""
if [ -z "${BETTERLEAKS_CONFIG:-}${BETTERLEAKS_CONFIG_TOML:-}" ]; then
  if [ -f "$REPO/.betterleaks.toml" ]; then
    grep -Eq '^[[:space:]]*\[(extend\]|\[rules\]\])' "$REPO/.betterleaks.toml" || emit_deny "$MSG_EMPTY_CONFIG"
    CONFIG=.betterleaks.toml
  else
    CONFIG="$GUARD_LIB_DIR/betterleaks.toml"
  fi
fi
# ignore 文件：同样让环境变量优先，否则取仓库根的 .betterleaksignore（工作树中的，未提交也生效）。
IGNORE=""
[ -z "${BETTERLEAKS_IGNORE_FILE:-}" ] && [ -f "$REPO/.betterleaksignore" ] && IGNORE=.betterleaksignore

# 待扫提交逐个从 stdin 传入（--commit-list-file -），扫描器只看这些提交各自的 diff。
# --allow-external-objects：子模块与共享对象库的 Git 存储在仓库目录之外，这些正是 git 自己推送时读的对象。
# --redact 必须常开（发现会进模型上下文与 transcript）；在线验证显式关闭（会把疑似密钥发往厂商 API，
# 而 v2 可由环境变量打开）。
SCAN_ARGS=(git . --commit-list-file - --allow-external-objects)
[ -n "$CONFIG" ] && SCAN_ARGS+=(-c "$CONFIG")
[ -n "$IGNORE" ] && SCAN_ARGS+=(--ignore-file "$IGNORE")
SCAN_ARGS+=(--validate=false --analyze=false --redact --no-banner --no-color --log-level error -o -)

# 在仓库根运行，使相对的配置与 ignore 路径对应目标仓库。扫描器放后台并配看门狗：v2 没有整体超时参数。
TMP_DIR="$(mktemp -d 2>/dev/null)" || emit_deny "no temporary directory for the scan report. $MSG_BYPASS"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$REPO" 2>/dev/null || emit_deny "the repository directory could not be entered."
"$SCANNER" "${SCAN_ARGS[@]}" <<<"$COMMITS" >"$TMP_DIR/report" 2>"$TMP_DIR/stderr" &
SCAN_PID=$!
( sleep "$SCAN_TIMEOUT"; kill "$SCAN_PID" ) >/dev/null 2>&1 &
WATCHDOG=$!
wait "$SCAN_PID" 2>/dev/null
RC=$?
kill "$WATCHDOG" 2>/dev/null
wait "$WATCHDOG" 2>/dev/null
ERR="$(tail -n 5 "$TMP_DIR/stderr" 2>/dev/null | sed $'s/\x1b\\[[0-9;]*m//g' || true)"
[ "$RC" -eq 143 ] && ERR="the scan did not finish within ${SCAN_TIMEOUT}s."

# 不能只看退出码：2.0.3 在配置无法加载、扫描中断（state 为 incomplete）时同样退出 1。
# 报告写明扫描完成才采信其中的发现数；其余一律按扫描器失败拒绝。
STATE=""
COUNT=""
read -r STATE COUNT < <(jq -r '"\(.scan.state) \(.findings | length)"' "$TMP_DIR/report" 2>/dev/null)
case "$COUNT" in ''|*[!0-9]*) STATE="" ;; esac
[ "$STATE" = complete ] && [ "$RC" -eq 0 ] && [ "$COUNT" -eq 0 ] && exit 0
if [ "$STATE" != complete ] || [ "$COUNT" -eq 0 ]; then
  emit_deny "the scanner failed (exit $RC), so $AHEAD pending commit(s) could not be checked.
$ERR
Fix that (or ask the user to), then retry. $MSG_BYPASS"
fi

# 一行一条：规则 文件:行 @提交 fp=密钥值的 SHA-256（即 .betterleaksignore 的条目）；超过上限报数量，
# 并附同一批提交、同样参数的只读重扫命令。只取定位字段，不回显 match。
# shellcheck disable=SC2016
LINE_FMT='"\(.rule_id)  \(.location.path):\(.location.start_line)  @\(.attributes["git.sha"][0:8])  fp=\(.match.fingerprint)"'
LIST="$(jq -r --argjson n "$MAX_FINDINGS" ".findings[:\$n][] | $LINE_FMT" "$TMP_DIR/report" 2>/dev/null || true)"
MORE=""
[ "$COUNT" -gt "$MAX_FINDINGS" ] && MORE="
... and $((COUNT - MAX_FINDINGS)) more. Full list (read-only):
$(printf 'cd %q && git rev-list %s | %q' "$REPO" "${RANGE[*]}" "$SCANNER")$(printf ' %q' "${SCAN_ARGS[@]}") | jq -r '.findings[] | $LINE_FMT'"
# ignore 文件里的旧格式条目等警告与发现一并给出，否则看不出某条为什么重新出现。
WARN=""
[ -n "$ERR" ] && WARN="
Scanner warnings:
$ERR"

emit_deny "$COUNT potential secret(s) in $AHEAD pending commit(s).
$LIST$MORE$WARN
$MSG_TRIAGE"
