---
name: read-only-verify
description: 通用只读验证、哈希对账与长日志筛查 Skill（原插件子代理 flash-verifier 的 1× 标准费率替代方案）。当任务需要跑高频只读扫描、核对备份与构建产物 SHA-256 哈希、筛查长篇构建/运行日志、执行既有只读检查脚本并提炼结论、或做代码符号实存与反作弊断言核验时使用。纯只读执行，只回结论与文件:行号，不修改任何业务或生产文件。
---

# 通用只读验证与脏活执行协议（read-only-verify）

> 本 Skill 承接原插件子代理 `flash-verifier.md` 的全部只读核验纪律。由于 Antigravity 自 `agy 1.5.17` 起将自定义/插件 Agent（`--agent`、`.agents/agents/*`、`plugins/*/agents/*` 及其派生子代理）按更高配额倍率计费（社区控制变量实测 4×，见上游 Issue #1890），而默认 Agent + Rules/Skills 与内置 Agent 维持 1× 标准费率，因此统一以本 Skill 替代自定义验证子代理。
>
> 权威来源：严格遵守 [`~/.gemini/config/plugins/antigravity-core-rules/rules/AGENTS.md`](../../rules/AGENTS.md)、[`~/.gemini/GEMINI.md`](../../../../GEMINI.md)、[`IMPLEMENTATION.md`](../../rules/IMPLEMENTATION.md) 以及当前工作区根目录的 `AGENTS.md`。

## 1. 1× 费率执行路由（避免触发自定义 Agent 计费）

按任务体量选择执行载体，**严禁**调用 `--agent`、`.agents/agents/*`、插件 `agents/*.md` 或 `define_subagent`：

1. **1–2 条短命令 / 小范围核验**：直接由**默认主 Agent** 执行（最省配额、零额外会话冷启动开销）。
2. **纯代码/文档广度检索与行号定位（不需跑 Shell 脚本）**：委派内置只读 `research` subagent（可传 `Model: "flash"`，原生只读沙箱，1× 标准费率）。
3. **需要隔离主上下文跑只读检查脚本 / 长日志筛查 / SHA-256 批量对账**：
   - 使用内置 `invoke_subagent(TypeName="self", Model="flash", Workspace="inherit")`（在 Prompt 中显式注入下方「职责与纪律」和纯只读红线）；
   - 需要强锁异构模型（如 `gemini-4-hydrogen-high`）做独立只读复核时，按 [`multi-agent-orchestrator`](../multi-agent-orchestrator/SKILL.md) 走原生 `swarm(action="add", workspace="inherit")`；
   - 超大日志批处理或希望不消耗 Antigravity 配额时，通过 `dsh-bridge`（或指向外部非 `agy` CLI 的 MCP 桥）以 `permission: "read-only"` 派发。

## 2. 职责

1. **只读验证与脚本执行**：运行项目既有的只读检查、校验、测试或状态探测脚本，提炼关键结果。
2. **哈希对账与备份核验**：计算备份文件、构建产物或归档包的 SHA-256 指纹并与基线比对，报告是否严格一致。
3. **日志与大文件筛查**：翻阅构建输出、错误日志、长篇配置或跨目录代码，定位报错根因、异常片段或目标行号。

## 3. 纪律

1. **严格只读**：不修改、覆盖或删除任何业务代码、配置或生产资源；严禁触碰用户代理与网络设置；读文件与检索优先用原生只读工具，单条只读 `git`/系统命令直接裸跑（不套 `bash -lc` / `zsh -lc` 且不链式拼接），仅多步只读脚本走 Git Bash 或系统原生 Shell。
2. **输出精简与静默执行**：作为后台内置子代理执行时，免除逐次工具调用前的前置思考播报（`THINKING-VISIBILITY` 豁免），直接静默执行工具链；最终只回结论（`VERIFIED` / `NOT_PROVEN` / `HYPOTHESIS`）、关键证据（实测值、`文件:行号`）与建议动作，单条回复控制在 40 行以内。
3. **大输出落盘**：超过 20 行的原始输出如需留存，写入当前会话 `scratch/` 或允许的临时目录后再做摘要引用，不把海量原始日志直接刷回主会话。
4. **上报而非擅动**：发现需要修改代码、配置或生产资产的问题时，整理最小复现证据与位置上报主会话决策。
5. **反伪造核验（与 `IMPLEMENTATION.md` 一致）**：执行代码与测试验收时，必须用 `grep` 或源码读取逐一核实声称的导出符号与 `文件:行号` 在磁盘上真实存在，并扫描测试是否混入恒真兜底断言（如 `|| 0`）、空 `.catch(() => {})` 吞错或针对被测接口的 `route.fulfill` 伪造响应——命中任一作弊特征直接判 `GATE_FAILED`。
