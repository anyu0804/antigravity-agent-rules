# Antigravity Hard Gate (`antigravity-hard-gate`)

`antigravity-agent-rules` 的独立原生 Hook 插件包（支持 Google Antigravity 桌面端 App 与 `agy` CLI，需 Node.js >= 18）。仅包含底层进程级命令安全门禁与重复读取诊断，**不修改**用户的 `GEMINI.md` 或任何规则/Skill，可在桌面端 **Customizations > Installed** 中一键开关或卸载。

## 包含的钩子

1. **`antigravity-hard-gate`（`PreToolUse` / `run_command`）**：跨平台执行 `./scripts/pretool_guard.cjs`，覆盖 Windows 与 macOS / Linux 高危递归删除、磁盘格式化、破坏性 Git 操作及代理/网络配置写操作拦截。
   - **block 档**（格式化磁盘、删除根目录/家目录/系统目录）：恒定返回 `deny`；
   - **confirm 档**（工作区递归删、破坏性 Git、停代理/改网络）：默认 `deny`，可通过配置文件设为 `force_ask`；
   - **未命中命令**：默认返回 `allow`（交回宿主审批策略）。
2. **`antigravity-read-loop-efficiency`（`PostToolUse`）**：运行 `./scripts/read_loop_guard.cjs post` 诊断未变更文件同区间的重复读取（默认仅 `observe` 观察，不拦截）。
3. **`antigravity-read-loop-enforcement`（`PreToolUse`，默认关闭）**：`enforce` 阻断模式尚未在各客户端全量验证（`NOT_PROVEN`），默认 `"enabled": false`。

## 安装方式

### 方式 A：通过 `agy` CLI 安装（推荐）

```bash
agy plugin install https://github.com/anyu0804/antigravity-agent-rules/tree/main/plugins/antigravity-hard-gate
```

### 方式 B：使用仓库一键脚本（自动去重并备份旧全局钩子）

```powershell
# Windows：全量规则 + 插件化 Hook（或追加 -HookOnly 仅装本插件）
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -HookPlugin
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -HookOnly -HookPlugin
```

```bash
# macOS / Linux：自动将插件内 node 路径改写为绝对路径并去重全局 hooks.json
./install.sh --hook-plugin
./install.sh --hook-only --hook-plugin
```

### 方式 C：手动复制

将本目录整体复制到 `~/.gemini/config/plugins/antigravity-hard-gate/`（或单个项目的 `.agents/plugins/antigravity-hard-gate/`），并在 Antigravity 桌面端 **Customizations > Installed** 中启用。

## 持久化配置与日志（`PLUGIN_DATA`）

当作为已安装插件运行时，Antigravity 宿主会注入 `PLUGIN_DATA` 环境变量指向持久化数据目录（插件更新或重装不会清空该目录）：

- 审计日志 `hook_log.jsonl`、诊断日志 `read_loop_log.jsonl` 及状态目录 `state/` 自动写入 `PLUGIN_DATA`（未设置 `PLUGIN_DATA` 时自动回退到 `./scripts/`）。
- 如需自定义拦截策略（例如把 confirm 档改为每次弹窗确认 `force_ask`），在 `PLUGIN_DATA` 目录下新建 `pretool_guard_settings.json`：

```json
{
  "defaultDecision": "allow",
  "confirmDecision": "force_ask",
  "logAll": false
}
```

配置优先级：`AGY_HOOK_*` 环境变量 > `AGY_HOOK_SETTINGS` > `$PLUGIN_DATA/pretool_guard_settings.json` > `./scripts/pretool_guard_settings.json` > 默认值（`allow` / `deny`）。

## 迁移避坑提示

1. **避免双份钩子串行执行**：若你之前通过旧版 `install.ps1` / `install.sh` 在全局 `~/.gemini/config/hooks.json` 中写入了 `hard-gate`、`read-loop-efficiency`、`read-loop-enforcement`，启用本插件后请移除全局 `hooks.json` 中的同名旧键（使用 `install.ps1 -HookPlugin` / `./install.sh --hook-plugin` 会自动备份并清理旧键）。
2. **macOS Dock 启动 PATH 提示**：纯插件安装时 `hooks.json` 使用 `node ./scripts/pretool_guard.cjs`。若在 macOS 下从 Dock 启动桌面端遇到找不到 `node` 的情况，可使用仓库根目录 `./install.sh --hook-only --hook-plugin` 自动改写为绝对 Node 路径。
3. **独立 Antigravity IDE**：官方 Hooks 文档当前仅在 **Antigravity App** 与 **Antigravity CLI** 一栏列出插件级 `hooks.json`；使用独立 Antigravity IDE 的用户请继续使用全局 `~/.gemini/config/hooks.json`（默认 `install.ps1` / `./install.sh`）。
