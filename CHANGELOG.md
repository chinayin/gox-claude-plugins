# Changelog

本仓各插件独立演进版本，按插件分节，新版本在前。第三方引用不钉版本，只记接入与变更。

## 仓库维护（未发布）

- `gox-code-rules` 的 mock-secret 评估改用 betterleaks v2 的命令与报告结构（`fs`、`-o -`、`.findings`）。

- 支持 Antigravity CLI（agy）：`gox-code-rules` 与 `gox-guard` 各加 `.antigravity-plugin/plugin.json` 和插件根的 `hooks.json`，按子目录 URL `agy plugin install` 原生安装，不走 agy 对 Claude 插件的转换（转换后 hook 仍按 Claude 协议读写，guard 会静默放行）。SessionStart 在 `hooks.json` 内把原脚本输出转成 `injectSteps`；guard 的 PreToolUse 由 `secrets-antigravity.sh` 薄包装转换 `toolCall.args.CommandLine` / `Cwd` 与 `{decision, reason}`，适配失败一律拒绝。`token-thrift` 不支持。已在 agy 1.5.18 实测提醒注入和含密钥 push 的拦截；插件版本未变。

- `session-nudge.bats` 在 setup 里关闭标准输入：SubagentStart 会读 stdin，不带输入的用例继承到一个不关闭的 stdin 时会一直等待，`make test` 因此卡住过。
- 新增 `tests/evals/mock-secret/`：两个用例评估会话提醒里的 mock 密钥规则，判分包含用 gox-guard 默认配置做的扫描。首轮结果（Haiku，每组 3 个会话）：带插件 6/6 全部以 `mock-` 开头并通过扫描，基线 0/6。详见该目录 README。

- 中文 README 由 `README.zh-CN.md` 改名为 `README_CN.md`，与 `scaffold` 技能的命名规则一致；`README.md` 和 `docs/` 里的链接同步更新。

- 安装文档面向 main，使用 Cursor CLI 添加 marketplace，再通过 `/plugin` 或 IDE Customize 安装；克隆 / 复制归入本地开发调试，CLI 可用 `--plugin-dir`。移除 PR 引用和评审步骤。DESIGN 补回 `hooks/<闸名>.sh` 约定，说明平台包装和辅助库的命名。delegate 保留原三档、升降档与 3k 阈值，仅增加 Cursor 路由和只读输出约束；未据此宣称委派效果提升。

- Cursor 自定义文件统一 `-cursor` 后缀；token-thrift 用独立 `agents-cursor/` 配置 Composer / Grok 标准速度档及原生只读权限，Claude 代理继续使用原有别名。共用策略区分宿主调用方式，修正只读代理写 scratchpad 的矛盾。
- 双语 README 明确 Claude / Codex / Pi / Cursor 入口和使用方式，补充 Cursor 原生安装、marketplace 刷新、Team marketplace、本地调试、模型替换及验证边界；测试文件不作为模型规则加载。
- 增加从完整安装副本调用共享 guard / Cursor hooks / Pi 扩展的范围解析回归；修复 Pi 测试在 Node 26 替换 process.env 后子进程继承旧环境的问题。

- Cursor 审计修复：移除不支持上下文注入的 `subagentStart` 提醒；guard 启用 `failClosed` 并对正常通过显式输出 `permission: allow`，空输入拒绝；`cheap-reader` 声明 `readonly: true`。同步协议回归测试和支持边界文档，客户端验收仍待完成。

- guard 按实际目录和推送源引用计算扫描范围，覆盖 `git -C`、字面量 `cd ... && git push`、Cursor `working_directory`、指定分支/refspec、tag 与 mirror；读取默认 push 配置。无法确定范围的复杂命令拒绝并提示拆分，避免组合 commit/push 扫到旧提交；纯删除引用免扫描。新增真实 Git 提交图回归用例，插件版本未变。
- Cursor hooks 改用 `session-nudge-cursor.sh` / `secrets-cursor.sh` 薄包装，原脚本固定使用 Claude 协议，避免环境变量影响 pi 拦截。guard 包装保留缺 jq 和转换失败时的拒绝，原因同时传给用户和模型；Cursor 的 `sessionStart` 使用提醒包装，子代理规范由任务 brief 传递。同步测试及文档，插件版本未变。
- 修复 guard 无 jq 兜底匹配漏过 JSON 字符串末尾裸 `git push` 的问题；仍复用原 push 正则。
- 修正 Claude 项目模板的 `enabledPlugins`：由数组改为插件 ID 到布尔值的对象；同步安装示例，并增加格式与启用值校验。
- 将设计文档整理为当前架构，标注历史实验的适用范围；新增 Codex 兼容说明，统一安装发现与运行验证的边界。插件实现及版本未变。
- Cursor 使用并列的 `.cursor-plugin/marketplace.json`，只收三个本地插件。`diagram-design` 仍只在 Claude marketplace。安装界面和 Cursor 内的真实 push 尚未验证，见 `docs/CURSOR.md`。

## pi 包

pi（`@earendil-works/pi-coding-agent`）不读 `.claude-plugin/`。仓库根的 `package.json` 声明 pi 包，pi 专属文件只在
根目录的 `.pi/` 与 `tests/pi/`；`plugins/` 下各插件不含任何 pi 文件，Claude / Codex 安装到的内容与版本不变。

### 0.1.0 — 2026-10-10

- `gox-code-rules`：`pi.skills` 交出插件的 `skills/`，SKILL.md 与 `references/` 原样复用。`.pi/extensions/gox-code-rules.ts`
  在 `before_agent_start` 把提醒写入 system prompt 的 `gox-code-rules` 段（跨轮次与压缩保留，文案不变不重发）。
  文案只属于 pi、写在扩展里：裸技能名（`go` / `shell` / `skill` / `engineering`），加载方式为读 `SKILL.md`；
  测试校验点名的技能在插件中存在。
- `gox-guard`：`.pi/extensions/gox-guard.ts` 把 `tool_call`（bash）以 Claude hook 的 stdin 形状转给插件的
  `hooks/secrets.sh`，deny 翻译为 `{ block, reason }`；`session_start` 缺依赖时 `ui.notify`。脚本不感知 pi；
  脚本调用失败不吞，由 pi 按 handler 出错拦截。
- 测试：`tests/pi/*.test.mjs`（`node --test`），`make test` 在 bats 之后一起运行；`make validate` 校验 `package.json`。
- 未适配：`token-thrift`；`diagram-design` 不在包内。

## 第三方引用

### diagram-design 接入 — 2026-09-13

marketplace 新增 `diagram-design`（cathrynlavery/diagram-design，MIT），引用上游默认分支，不钉版本、不进默认模板。
准入清单与登记见 `docs/THIRD_PARTY.md`。

## gox-guard

### 0.2.1 — 2026-12-25

- 修复漏扫：`git \` 换行后再写 `push` 时，预筛按行匹配认不出，含密钥的提交会直接放行。现在同时检查接行后的文本，并按它解析推送范围。
- 修复缺 jq 时的漏拦：JSON 里的 `\n` 未还原，写在第二行及以后的 `git push` 匹配不到。
- 减少误拦：`git add` / `git commit` / `git log` / `gh pr create`（及 `cd`、`echo`、`cat`、`grep`）的字面量参数里提到 `git push` 不再被拒，支持用 `&&` 相连和 `-m "$(cat <<'EOF' …)"`；同一条命令里真有 push 时仍拒绝。
- 拦截文案、`secret-triage` 与 DESIGN 写明 `GOX_GUARD_SKIP=1` 须设在启动 agent 的环境里，写在命令前缀不生效。

### 0.2.0 — 2026-12-22

需要 betterleaks 2.x（`brew upgrade betterleaks`）。v2 于 2026-12-16 发布稳定版 2.0.3，Homebrew 随之更新；0.1.5 及更早版本仍传 `--log-opts`，在 v2 下解析参数即退出，所有带待推送提交的 push 都被拒绝。

- 扫描改用 v2 接口：待扫提交由 `git rev-list` 列出后经 stdin 传入（`--commit-list-file -`），报告改读 `-o -` 输出的 `{findings, scan}` 结构。拦截文案的行格式不变，`fp=` 改为密钥值的 SHA-256。
- `.betterleaksignore` 由闸门以 `--ignore-file` 显式传入：v2 不再自动加载。条目格式随之变化，一条放行该值在所有规则、文件和提交中的出现；1.x 的位置指纹不再匹配，扫描器的告警会附在拦截文案里。**已有的忽略文件需要按重新出现的发现逐条换成新的 `fp=`。**
- 仓库配置里的 `[[allowlists]]` 等 1.x 字段会让 v2 加载失败，push 被拒并带出扫描器错误；需改写为 `filter`。环境变量 `GITLEAKS_CONFIG` / `GITLEAKS_CONFIG_TOML` 不再识别。
- 版本检查：扫描器版本号为 0.x / 1.x 时，会话开始和 push 前直接提示用户升级，不再让它报一串未知参数。
- 判定不只看退出码：2.0.3 在配置无法加载、扫描中断时同样退出 1，现在报告写明 `scan.state` 为 `complete` 才采信发现数，否则按扫描器失败拒绝。
- 在线验证显式关闭（`--validate=false --analyze=false`）：v2 中 `-v` 是验证而非详细输出，且可由环境变量 `BETTERLEAKS_VALIDATE` 打开。
- 自带 60 秒看门狗：v2 取消了 `--timeout`，而 hook 超时等于放行。
- 附 `--allow-external-objects`：否则 v2 拒绝读取子模块（`.git/modules/…`）和共享对象库，子模块内的 push 无法扫描。
- 技能 `secret-triage` 同步：查看被标记行的命令改为直接粘贴发现行；忽略文件与配置的说明按 v2 重写。
- 在 betterleaks 2.0.3 上验证：`mock-` 放行、仓库配置按值放行、配置加载失败、工作树忽略文件四个真实扫描器回归，以及子模块内的扫描。不再支持 1.x。

### 0.1.5 — 2026-11-26

- SessionStart 在依赖齐全时不再静默，改为给模型一句话：`git push` 单独执行，前面不要接别的命令。push 之前的组合命令必须拒绝（扫描发生在命令执行之前），模型不知道这一点时每次推送都要被拒一次再重试。这一句含前缀共 137 个字符，每个会话都会带上。
- Haiku 评估（推送被拦的场景）：加提示前两轮共 6 个会话有 7 次形式拒绝，加提示后 5 个会话 0 次；`secret-triage` 的加载和处理结果不变。
- Cursor 的 sessionStart 同样带上这一句。pi 的扩展只在缺依赖时通知用户，这一句不转给用户，也暂未注入给模型。

### 0.1.4 — 2026-11-26

- 推送命令后面的输出重定向和后续命令不再导致拒绝：`git push origin main 2>&1`、`git push ... 2>&1; git status`、`git push ... | tail -5` 这类写法只解析开头的 push 一段，照常扫描。此前这些写法一律被形式检查拦下，模型要改成单独的 `git push` 重试一次（Haiku 评估中 3/3 的会话都多了这一个来回）。
- 范围保持收紧：重定向只认 `2>&1` 和指向 `/dev/null` 的；后续命令须由 `;`、`&&`、`|` 引出，且不含 `push`。第二次 push、重定向到文件、后台执行、push 之前的组合命令仍然拒绝。

### 0.1.3 — 2026-11-19

- 新增技能 `secret-triage`：拦截后的裁定流程——取完整清单、查看被标记的行、真密钥与误报各自的处理、`.betterleaksignore` 的格式与读取位置、`.betterleaks.toml` 中 mock 约定的写法（顶层 `filter`，须在 `[extend]` 之前）。一条命令批量查看全部被标记的行；发现较多时把逐条判断交给便宜的子代理，取舍仍由主代理决定。Cursor 清单与 Pi 包同步声明 `skills/`；Pi 包版本未变。
- 仓库根的 `.betterleaks.toml` 现在生效：betterleaks 1.10 起不自动发现它，闸门改为以 `-c` 显式传入；环境变量指定的配置优先。既无规则也无 `[extend]` 的配置会让扫描失效，直接拒绝。此前仅创建该文件不起作用。
- 拦截文案：发现超过十条时附可直接复制的只读重扫命令（同一区间、同一配置、保持脱敏）。误报出口不再列 `.betterleaks.toml`——它是团队策略，由用户决定；改为说明行内注释只对引入该行的提交有效，已提交的行用 fingerprint。
- 修复：配置无法加载时 betterleaks 1.10.1 的退出码同样是 1 且没有报告，此前会被当成"有发现"，文案里数量为空、看不到错误；现在按扫描器失败处理并带出错误输出。
- 默认放行 mock 约定：仓库没有 `.betterleaks.toml`、环境变量也未指定配置时，闸门以 `-c` 传入自带的 `lib/betterleaks.toml`（内置规则，加上值以 `mock-` 开头的发现不上报）。带 `mock-` 前缀的厂商格式 token 仍会上报。仓库自带配置时不合并，约定须由该文件自己写上。除此之外不携带其他白名单，理由见 DESIGN「扫描器配置与误报处理」。
- 新增真实 betterleaks 回归（未安装时跳过）：工作树中的 `.betterleaksignore` 能消除旧提交里的发现；无仓库配置时 `mock-` 值通过、其他值照常上报；仓库配置里的按值放行只消除约定的 mock。技能触发率未做模型评估。
- 未适配 betterleaks v2（当前为 rc），影响见 DESIGN。

### 0.1.2 — 2026-11-09

- 修复直接使用绝对 / 相对 Git 可执行文件路径时漏过扫描的问题；带引号及空格的路径仍按实际目录与源引用扫描，缺 jq 时也保守拒绝命中的 push。
- 搜索、打印参数中的 `git push` 文本不再误触发拦截；仅放行可确认的完整字面量命令及单个引用 `cat` heredoc。执行型选项、命令替换、heredoc 后续命令和其他无法确认的形式仍保守拒绝。
- 补充共享 hook、Cursor 入口和 Pi 安装副本回归；继续复用 Claude / Codex 共用入口，无新增平台专用实现。

### 0.1.1 — 2026-11-03

- 增加 `.cursor-plugin/plugin.json` 与 `hooks/hooks-cursor.json`。Cursor 的 `preToolUse` 匹配 `Shell`；Claude 的 `hooks.json` 仍匹配 `Bash`。
- `secrets.sh` 在 `CURSOR_PLUGIN_ROOT` 已设置时输出 `additional_context` 或 `permission` / `user_message`，否则保持 Claude 的 `hookSpecificOutput`。命令同时接受顶层 `command` 与 `tool_input.command`。退出码仍为 0。

### 0.1.0 — 2026-09-08

新插件：agent 侧不可逆动作的确定性闸门。每道闸一个脚本 `hooks/<闸名>.sh`，在 hooks.json 同一事件下
并列注册，文案前缀 `[gox-guard/<闸名>]`，`GOX_GUARD_SKIP=1` 整体跳过。首个闸门 `secrets`：

- 触发：PreToolUse 匹配 Bash，命令含 `git [全局选项] push` 才动作；`git stash push`、
  `git log | grep push` 不算。只拦 push 不拦 commit。
- 区间：`HEAD --not --remotes`，`--all` / `--mirror` 时扩为 `--branches --not --remotes`。
  没有待推送提交不调扫描器。
- 扫描器：betterleaks。不 pin 版本、不自动安装；缺失时拦下 push 并让模型提醒用户
  `brew install betterleaks`。SessionStart 也检查一次，缺 jq 同样处理。
- 结果：干净静默放行；有发现返回 `permissionDecision: deny`，文案为一行一条的发现列表
  （规则、文件:行、提交、fingerprint，最多 10 条）加两句裁定规则（真密钥删除并轮换 / 误报用
  `betterleaks:allow`、`.betterleaksignore` 或 `.betterleaks.toml` / 绝不加白真值）。扫描器缺失或
  出错同样 deny。
- 硬约束：`--redact` 常开，永不传 `--validation`；不要求也不生成任何配置文件；退出码永远 0。
- 分发：加入 marketplace 与 `templates/project-settings.json`；`tests/template.bats` 改为遍历
  marketplace。

## gox-code-rules

### 0.12.0 — 2026-12-25

- `go` 技能新增 `references/metrics.md`：HTTP 指标由已强制的 `otelgin` 接 OTel 的 Prometheus 导出器产出（`http_server_request_duration_seconds`），业务指标用 `client_golang`，两者共用一个注入的注册表；另含命名、标签取值、类型选择、各类服务的最低指标、告警规则与测试。规则只约束新增指标，不要求改存量名字。
- **中间件顺序调整**（`references/http.md`）：由“恢复 → 请求号 → 链路与访问日志”改为“链路与 HTTP 指标 → 请求号 → 访问日志 → 恢复”。恢复放在最外层时，panic 请求既没有指标也没有访问日志，panic 日志还缺 `trace_id`（otelgin v0.73.0 实测）。按旧顺序写的服务需要自行调整。
- `references/rules.md`：服务要暴露 `/metrics`；`gox` 的包清单改为 v1.1.0 实有的包（原文列了不存在的 `trace`、`metrics`、`middleware` 等）。
- `scaffold` 技能（`references/go.md`）：`.golangci.yml` 启用 `promlinter`；有告警规则的仓库增加 `make alerts-check`，Prometheus 版本钉在 `.prometheus-version`。
- 命令命名（`references/cli.md`，只约束新项目）：对外提供网络服务的程序（HTTP API、gRPC、网页、MCP）统一用 `serve` 启动，只有健康检查或 `/metrics` 端口的不算；其他常驻进程按职责命名（`consume`、`worker`）；名词子命令用单数。`--config` 是全局 flag。
- 目录与配置：一个仓库一个程序 `cmd/<app>/`，单独部署且依赖、权限或镜像不同才拆第二个；配置分组按 server、log、metrics、业务、外部依赖排列；示例里互相矛盾的 `cmd/server/`、`config/server.yaml` 统一为 `cmd/<app>/`、`config/config.yaml`。`scaffold` 的 Dockerfile 模板给有 `serve` 的程序加 `CMD ["serve"]`。
- 新增 `tests/evals/go/`：用例 `metrics` 会启动模型改完的服务、发请求后检查 `/metrics` 和访问日志。首轮结果（Haiku）：带插件最终措辞 3 次均为 10/10，基线 4/9。
- `run-case.sh` 放行读取插件的 `skills/`（不含评测的评分脚本）。此前模型用 Read 读技能的 `references/` 会被拒绝，只能不看规则继续写。

### 0.11.1 — 2026-12-25

- `references/cli.md`：`gox/cli` 改为可选；容器 / K8s 服务用 `startup.Log()` 输出一条结构化启动日志，不再打印横幅，交互式 CLI 仍可用 `Print()`。按格式分支时忽略大小写，与 `log.New` 一致。
- `references/http.md`：`request_id` / `trace_id` 改由 `gox/log` 的 `Options.ContextAttrs` 写入日志，`cli.md` 指向同一处，此前照 `cli.md` 初始化的 HTTP 服务日志没有这两个字段。`ContextHandler` 只留给不依赖 gox 的项目，并补全四个方法：原来的嵌入写法在 `slog.With(...)` 之后会丢字段。

### 0.11.0 — 2026-12-07

- `go` 技能（`SKILL.md`、`references/config.md`、新增 `references/config-remote.md`、`references/time-and-timezone.md`）全面对齐 `gox/config v1.1.0`（`koanf/v2` + `mapstructure/v2`）：
  - 统一 `snake_case` 键名 + `WithEnvPrefix` / `WithEnvDelimiter("__")` + `WithStrictKeys()`，移除旧版 Viper 与 `default` struct tag 规则，引入 `${<scheme>:<target>}` 占位符（支持 list 元素与 DSN 拼接、内置 `env` / `os.Root` 沙箱 `secretfile` 与自动脱敏）；
  - 按需拆分 `references/config-remote.md`（独立可选 `boot.yaml`、Nacos `data_ids`/`allow_snapshot_fallback`、阿里云 KMS 3.0 `ClientKey`/`ScopedResolver`），`references/config.md` 精简 71% 降低日常上下文开销；
  - 统一配置时长字段规范：结构体一律使用 `time.Duration` 且键名不带单位后缀，YAML/环境变量使用带单位的 Go 时长字符串（不支持 `d`，7 天写 `"168h"`），在 `Validate()` 与动态 `map[string]any` 解析中拒绝裸数字防静默变纳秒，底层整数秒/毫秒 API 在调用边界转换，并在 `time-and-timezone.md` 补充边界指引。

### 0.10.3 — 2026-12-02

- `go` 技能（`references/rules.md`、`references/http.md`）统一 HTTP 路由前缀约定：服务自身 API 固定使用 `/api/v1/...`、`/api/v2/...`（不再允许裸 `/v1/...`）；需要对外提供跨应用联动的 OpenAPI 时独立挂在 `/openapi/v1/...`、`/openapi/v2/...`（文档挂 `/openapi/docs`，protobuf `google.api.http` 标注同步带该前缀），两套路由分别挂载各自的 `gin.RouterGroup` 鉴权中间件并在 `docs/ARCHITECTURE.md` 中写明边界。

### 0.10.2 — 2026-11-26

- 会话提醒、子代理提醒和 pi 扩展里 `go` 的路由改为以 Go 代码为前提：配置、环境变量、密钥只在"Go 代码读取它们"时才指向 `go`，并写明没有 Go 改动的配置文件不需要技能。此前这三项与 Go 代码并列，写 compose 或 `.env.example` 也会加载 `go`（Haiku 评估中 3/3）。评估结果见 `tests/evals/mock-secret/README.md`。

### 0.10.1 — 2026-11-26

- 文档规则（`docs/` 目录、`UPPER_SNAKE_CASE.md` 命名、必备内容、工具管理的命名空间例外、常用文件名）从 `go` 技能挪到 `scaffold` 技能的 `SKILL.md`。规则与语言无关，此前只有写 Go 代码的会话能读到；`go` 的 `rules.md`、`service-layout.md`、`SKILL.md` 只留指向。规则内容不变。
- `scaffold` 的 description 加上 `docs/` 下的文件；会话提醒的路由不变。写文档时模型是否加载 `scaffold` 未做评估。

### 0.10.0 — 2026-11-26

- 新增 `scaffold` 技能，承接仓库级文件的规则：`SKILL.md` 放所有仓库共用的部分（按 remote 选一套 CI、版本号单一来源、统一的 `.editorconfig`、`.gitignore` 基础块、Makefile 必备目标、tag 规范、`README_CN.md`），`references/` 按仓库形态拆成 `go.md`、`shell.md`、`github.md`、`gitlab.md`。新增一种项目类型只加一份 reference。
- `go` 技能删除 `references/scaffold.md`，description 与索引不再认领脚手架；`rules.md`、`service-layout.md` 改为指向 `scaffold`。`shell` 技能加一行指路。
- 相对旧 scaffold 的规则变化：
  - `clean` 保留 `KEEP_TOOLS` 里的工具，其余 `bin/` 内容全删。原模板 `build: clean` + `rm -rf bin/` 会连钉住版本的 golangci-lint 一起删。
  - 版本文件不再给默认值，生成时实时查；新增 `.goreleaser-version`，goreleaser 以预编译二进制装到 `./bin`。
  - 新增 `.golangci.yml` 模板（standard + gofmt + 复杂度与嵌套上限）、`.goreleaser.yaml` 模板、运行时 Dockerfile 与白名单式 `.dockerignore`。
  - `.gitignore` 补 CI 写进工作区的 `dist/`、`.cache/`、`.go/`、`.go-build.json`，以及 agent 工具目录和 `/local/`。
  - 新增 GitLab CI 规则：流水线从共享模板的示例复制；CI 镜像预装工具，job 内不安装，项目的版本文件跟随镜像。
  - tag：部署类服务用 `vYY.M.D[-N]`，工具与库用 SemVer。GitHub workflow 加 `permissions`、`concurrency`、`timeout-minutes`，action 大版本更新到当前值。
- `go` 规则补充：`go.mod` 只写小版本（`go 1.26.0`），不写后续补丁版本和 `toolchain` 行；`go 1.26` 虽合法，但依赖声明 `go 1.26.0` 时 `go mod tidy` 会改写它，所以直接写 `.0`。版本变量固定在 `main` 包。
- Makefile 骨架（`.DEFAULT_GOAL`、`help`、`.PHONY` 约定）只在 `scaffold` 的 `SKILL.md` 写一份，`go.md` / `shell.md` 只加各自目标；`go` 技能 `cli.md` 删掉重复的 `LDFLAGS` 片段，`rules.md` 删掉重复的根文件清单，均指向 `scaffold`。
- SessionStart / SubagentStart 提醒及 pi 扩展各加一条 `scaffold` 路由，`go` 那条去掉 "project scaffolding"。
- 模板验证范围：Makefile 的 `build` / `lint` / `release` / `clean` / `check` / `docker`、`.golangci.yml` 的三个阈值、`.goreleaser.yaml` 与 Dockerfile 在临时 Go 项目里跑通（golangci-lint 2.15.0、goreleaser 2.20.3，两个工具均由 `make install-tools` 下载到 `./bin`）。GitLab 规则依赖的共享模板改动尚未提交。
- `tests/evals/` 增加 `scaffold`：两个用例（GitLab 上的 Go 服务补发版文件、GitHub 上的 Go 库加 CI）和一份触发提问表；`run-trigger.sh` 改为跟踪 `go` / `shell` / `bashly` / `scaffold` 四个技能，`go` 与 `shell` 要求只加载自己。首轮结果（Haiku，用例为单次样本）见 `tests/evals/scaffold/README.md`：触发 36/36，用例带插件 14/14、11/11，基线 5/13、9/10。提醒里 `scaffold` 一行按复测结果改过两次措辞，"发布脚本"仍偶尔连带加载 `scaffold`。

### 0.9.1 — 2026-11-19

- SessionStart / SubagentStart 提醒及 pi 扩展的提醒各加一条 mock 密钥规则：假的密码、token、key 一律以 `mock-` 开头；必须保留真实格式时在该行加 `betterleaks:allow`。约定是固定的，写代码时不读扫描器配置；推送前由 gox-guard 0.1.3 的默认配置放行。
- 规则直接写在提醒里，不做成技能，理由见 DESIGN「扫描器配置与误报处理」。模型是否照做未做评估。

### 0.9.0 — 2026-11-18

- 新增 `bashly` 技能：仅在项目含 `bashly.yml` 或用户明确要求时使用，模型不自行选型。内容为 `settings.yml`、生成产物入库、命令文件与 lib 分工、子命令共用 flag、静态检查和 bats 测试；输出、状态前缀等通用约定按章节名引用 `shell` 技能，不复制。规则经 bashly 2.0.0 试点实测，见 `docs/SHELL_BASHLY_PROPOSAL.md`。
- `bashly` 技能按一个真实的双 CLI 项目复盘后调整：框架报错经 `bashly-strings.yml` 统一加 `Error:` 前缀；共用 flag 可用 YAML 锚点或 `import:`；目录结构是默认值，项目可用 `source_dir` 等另行布局；项目固定了 bashly 版本的按项目的版本生成并保留 CI 比对，没固定的用最新版；测试默认不用断言库，项目已在用 bats-assert 的沿用；生产版由 `settings.yml` 的 `env: production` 指定，不再靠命令行参数。
- `shell` 技能加一行指向 `bashly`；`test.sh` 仍是手写脚本的测试方式。
- `shell` 技能五处补充：直接使用当前 bash 特性，不为旧版本做兼容；标准 flag 按需添加，不是清单；需要 `test.sh` 的范围定为"带参数，或会写入、删除东西"；补上前置条件不满足时退出码 2 的写法；写完或改完脚本跑 `shellcheck`。
- SessionStart / SubagentStart 提醒及 pi 扩展的提醒各加一条 bashly 路由。
- 新增 `tests/evals/`：`shell` 与 `bashly` 的手动评估，按技能分目录，每个用例一份提示词和一份 bats 判分；真实模型运行不进 `make test`，两个运行脚本由 `tests/evals.bats` 用桩模型覆盖。首轮结果见各技能目录的 README（Sonnet，单次样本）。

### 0.8.2 — 2026-11-03

- 增加 `.cursor-plugin/plugin.json` 与 `hooks/hooks-cursor.json`（仅 `sessionStart`；子代理规范通过 brief 传递）。技能目录不复制。
- `session-nudge.sh` 在 `CURSOR_PLUGIN_ROOT` 已设置时只输出 `additional_context`；同时存在 `CLAUDE_PLUGIN_ROOT` 时也不打 Claude 形状。`subagent_type` 与 `agent_type` 都能识别 `cheap-reader` 并跳过。

### 0.8.1 — 2026-09-22

- 修复 engineering 与 shell 的 description 中冒号导致的 YAML frontmatter 解析错误，保持描述与规范正文含义不变。
- 移除 marketplace、插件描述和 session/subagent 提醒中指向未交付 Python Skill 的声明；不新增未经团队定义的 Python 规范。
- 技能检查改用 PyYAML 解析，提醒测试验证引用的 Skill 文件确实存在；同步纠正 paths 的声明性元数据说明。
- 测试直接使用已有的 `python3`；`make deps` 安装 PyYAML，不增加插件运行依赖。

### 0.7.0 — 2026-09-09

新增 `skill` 技能：写 agent 技能（SKILL.md）时的几条裁定。编写过程归官方 skill-creator，本技能只补它
没定的事，不复述。

- 命名：一个词是针对一类文件或语言的规则集（`go`、`shell`）；多词一律对象-动作
  （`cluster-deploy`、`token-rotate`），理由是资源多于动词、列表按资源聚类、所包 CLI 本身
  noun-verb；仅无对象的方法论技能动词在前。跟随兄弟技能的形式，不改已有技能名，名字不带版本后缀
  （版本放插件版本或 frontmatter `metadata`）。
- 语言：默认英文；仅当仓库指令或用户要求、或兄弟技能已是中文时用中文，一套技能一种语言。
- 环境事实（主机名、IP、账号与资源 ID、凭据）不进技能，只写从哪读。
- 周边：nudge 两个变体各加一行指向 `gox-code-rules:skill`；`paths.bats` 把 `skill` 纳入需声明
  `paths` 的技能；README / USAGE 表加行。
- 触发实测（技能装进插件缓存、带 nudge、sonnet、14 条提问各一次，明细见
  `gox-code-rules-workspace/skill-trigger/`）：description 补上不含文件名的说法（新建/拆分/改名/
  评审/出版本/"该叫什么名字"）并点明命名与语言以本技能为准之后，正例 4/8 → 6/8，负例始终 0/6
  不误触发。仍漏的两条是"包一下某 CLI 的日常操作"和"把某技能拆开"，模型把它们看成封装与重构任务。

### 0.6.1 — 2026-09-06

shell 技能的脚本输出文案统一改英文（规则本身不变，改的是输出语言约定）：

- 状态前缀 `错误:` / `警告:` 改为 `Error:` / `Warning:`；`die`/`warn` 片段、`未知选项:`、
  test.sh 汇总行 `结果:`、brace 门禁的报错文案同步改英文。理由：脚本由 agent / CI 驱动，
  输出会被 grep、diff、贴进 issue，本地化字符串既不渲染也不好匹配。
- 小节标题改为 "Status output: English plain text, no emoji, no color"，正文补一句输出语言裁定；
  技能顶部的语言约定改为"对话与代码注释用中文，脚本打印的一切用英文"。
- `$VAR` 紧跟非 ASCII 的大括号规则从"本标准强制中文消息 → 必踩"的长论证收成通用短规则
  （任何非 ASCII 字面量/注释都适用），实证细节（bash 3.2.57 / 5.3.9、`LC_ALL=C` 掩盖）保留；
  调用点示例改为英文消息，定位从"这里会踩坑"改为"照样加括号，成本为零"。门禁 grep 一行不变。

### 0.6.0 — 2026-09-04

nudge 收窄触发范围,降低会话与子代理里的重复技能加载(规则正文无变更):

- 背景:回放 95 个会话(主线约 3.1 万次、子代理约 3 万次 API 调用)发现两类浪费——(1) 一句确认可触发 `engineering + go + frontend + TDD` 四连,而实际只改前端文件;(2) 543 个子代理里 37% 在 brief 已含规范要求的情况下,收到 SubagentStart 提示后又重新调一遍 gox 技能并读 `rules.md`,每个子代理多约 2 次往返。
- SessionStart 文案:改为"按所改文件类型调技能,通常只调一个";`engineering` 仅限多文件改动/重构/设计,单文件编辑不调;明确"不为没碰的文件调技能、同一会话不重复调";派子代理时要求把适用规则(或技能名)写进 brief。
- SubagentStart 文案:独立的短版——以 brief 为准,brief 未提及且要写代码时才调 `go`/`shell`;不调 `engineering`。长度约为主会话版的三分之一。
- `frontend` 技能保留且不改(正文即将填充),nudge 仍暂不点名。
- bats:拆分两事件的文案断言;新增"子代理版长度不足主会话版一半"与"兜底行两事件皆有"用例。
- `go/references/rules.md` 拆成"核心 + 按需"(12KB → 约 6.5KB,只搬不改语义):MUST 级裁定留在 `rules.md`;复杂度三个 Pattern 示例、常量放置与包文件示例、Functional Options、Struct/Interface/Generics、陷阱示例移入新 `references/code-style.md`;CLI/DDD 目录树、Protobuf、gRPC Client、文档文件命名清单移入新 `references/service-layout.md`。`SKILL.md` 索引加两行;`http.md` 引用的 "API Design"/"Microservice Governance" 仍在 `rules.md`,无需改指。每个子代理默认加载量减半。

### 0.5.0 — 2026-08-26

- 新增 `go/references/time-and-timezone.md`：时间与时区规范（Go + GORM，不绑 MySQL 版本；
  核心不变量与语义分类引擎通用，SQLite 差异单独注明）——UTC 存储不变量、
  `DATETIME`/epoch/`TIMESTAMP` 选型裁定、三类时间语义、Go 边界规则（`ParseInLocation`、
  禁 `time.Local`）、GORM auto-timestamp 三个盲区与两层防御、DSN 用 `mysql.Config` +
  `FormatDSN()` 程序化生成（转义串只作粘贴用途，防手抄错）、API 契约、新表 checklist。
  行文按"裁定 + 最小理由"收紧控 token；正文无 emoji（对齐 shell 规范同款要求）。
  源自实际项目的时区统一治理经验，已去项目化（事故引用匿名化、项目名改通用表述）。
- `go/SKILL.md` 索引表加对应一行（与 db-migrations 平级，按需加载）。
- `db-migrations.md` 补时间列指针（规则区 + checklist）：类型与时区规则唯一源指向
  time-and-timezone.md，禁 `DEFAULT/ON UPDATE CURRENT_TIMESTAMP`；存量表加时间列用
  NULL/回填满足"新列必须有默认值"规则，堵住"只读迁移规范就写出 CURRENT_TIMESTAMP"的口子。

### 0.4.0 — 2026-08-25

全面 review 后的修正（文档对齐实证 + 例外条款 + hook 微调），无规则语义变更：

- 触发机制文档对齐实测结论（`docs/MVP_FINDINGS.md`）：触发主力是 nudge + description 驱动模型显式调 Skill 工具；`paths` 为声明性字段、实测非触发主力；设计期也能触发。改 `USAGE.md` §2/§4、`README.md` 技能表，`DESIGN.md` §2.2 加实测注记。
- `frontend` 技能 description 注明当前为骨架（core rules TODO），要求向团队确认而非猜测；nudge 暂不点名 frontend（正文填充后恢复）。
- `shell` 技能补两条结构性例外：Claude Code hook 脚本 fail-open（仅 `set -u`，永远 exit 0）；测试 harness 用 `set -uo pipefail` 不带 `-e`。退出码表加注"与 getopts 惯例不同，团队内以本表为准"。
- 清理 `.kiro/steering` 迁移残留措辞：`rules.md` ×3、`config.md` ×1 的 "steering file" 改为 `references/X.md`；dangling-link bats 测试扩展覆盖 references 互引。
- 统一响应体收敛为唯一源：正文只在 `references/http.md` → "Response"（成功 `{code, message, data, metadata}`，错误 `{code, message, errors, request_id}`，可选字段为空省略）；`rules.md` → "API Design" 只留指针。
- `engineering` 技能补上游出处（andrej-karpathy-skills / karpathy-guidelines，MIT）。
- `rules.md` gomock 指明用维护中的 `go.uber.org/mock`（原 golang/mock 已归档）。
- `session-nudge.sh`：SubagentStart 时读 stdin `agent_type`，对 token-thrift 的纯只读 `cheap-reader` 跳过注入（解析失败/无输入照常注入，保持 fail-open）；nudge 末尾加 "If the Skill tool is unavailable, follow your brief instead."；bats 同步补过滤与 fail-open 用例。
- 首次实测 `engineering` 技能内容效果并记入 `docs/MVP_FINDINGS.md`：干净基座对照下，无关格式改动 4/5→0/5、自加未要求语义 3/5→0/5、完全外科手术式改动 0/5→5/5，效果集中在"简单优先/外科手术式改动"两条；未观测到回复变啰嗦。边界：N=5、注入方式强于真实加载，可能高估。

### 0.3.0 — 2026-08-21

- 新增 `go/references/http.md`：HTTP/gin 规范（engine 设置、handler 形态、ctx 传值、slog 接线、request-id/trace、中间件五件套、测试、net/http 迁移路径）。

### 0.2.1 — 2026-08

- shell 规范：中文消息里的变量展开必须加花括号（`"${var}"`），附复现、CI 掩蔽分析与 grep 门禁。

### 0.2.0 — 2026-08

- 规范提醒同时注入子代理（SubagentStart）；优化注入文案。
- go 规范：微服务项目名以 `-svc` 结尾；docs 命名例外排除 superpowers/ 命名空间。

### 0.1.0 — 2026-06

- 初始版本：engineering（Karpathy）+ go（rules/cli/config/db-migrations/scaffold）技能、SessionStart nudge、frontend 骨架、shell 技能、project-scope 启用模板、bats 测试与 MVP 触发率验证（`docs/MVP_FINDINGS.md`）。

## token-thrift

### 0.1.3 — 2026-11-09

- 共享 `delegate` 技能增加 Codex 原生子代理路由：按经济读取 / 可靠写入档位从当前可用模型中选择真实 ID，尊重用户模型选择，传递独立任务说明；无法选择合适低价模型时退回主线程。
- 调度策略仅用于主代理，执行子代理接收简短任务说明、按需加载业务技能；关联输入合并委派，相似任务复用模型选择。压缩运行时技能，将加载成本与用量验收方法留在设计文档。
- 保留 Claude / Cursor 的代理配置，不增加 Codex 清单、代理配置或安装脚本。同步安装入口、兼容边界与人工场景评估；不承诺模型能力等价或固定节省比例。

### 0.1.2 — 2026-11-03

- 增加 `.cursor-plugin/plugin.json`，声明现有 `skills/` 与 `agents/`。技能与 agent 正文共用，`cheap-reader` 增加 Cursor 的 `readonly: true` 元数据。模型别名和实际只读权限尚待客户端验证。

### 0.1.1 — 2026-08-25

- 措辞去除模型代际与价格硬编码（"Opus"/"$1/$5"/"40–60%" → 档位相对表述）；3k token 阈值标注为经验值。行为无变化。

### 0.1.0 — 2026-08

- 初始版本：`cheap-reader`（Haiku，只读侦察）、`careful-writer`（Sonnet，正确性敏感写入）两个 subagent + `delegate` 分流策略技能。
