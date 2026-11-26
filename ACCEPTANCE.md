# Host Integration Acceptance Plan (`antigravity-hard-gate` Plugin & v1.4.0)

本文档用于规范 `plugins/antigravity-hard-gate` 原生插件在真实 Antigravity 宿主（Desktop App 与 `agy` CLI）中的验收步骤与判据。离线脚本自检（`verify-hook.py`）仅证明脚本本体逻辑正常（`SCRIPT_SELF_TEST_ONLY`），不替代下述宿主端验收。

## 1. 插件清单与结构静态校验（`agy plugin validate --strict`）

- **前置条件**：已安装 `agy` CLI（本基线验证版本 `1.5.15`）。
- **执行命令**：
  ```bash
  agy plugin validate --strict ./plugins/antigravity-hard-gate
  ```
- **通过判据**：退出码为 `0`，无 `error` 且无 `warning`；输出确认识别到 `plugin.json` 与根目录 `hooks.json`。
- **失败排查**：查看输出中的缺失字段、无效 JSON 或未识别文件警告，对照 [Antigravity Build Plugins](https://antigravity.google/docs/build-plugins) 修正。

## 2. 守卫脚本离线回归与字节同步校验（`verify-hook.py`）

- **执行命令**：
  ```bash
  # Windows：分别测 PowerShell 守卫与跨平台 Node 守卫
  python hooks/scripts/verify-hook.py --guard ps
  python hooks/scripts/verify-hook.py --guard node
  ```
- **通过判据**：
  - 双守卫断言 `FAIL 0`；
  - `PLUGIN_DATA` 持久化目录创建、配置读取优先级（环境变量 > `AGY_HOOK_SETTINGS` > `PLUGIN_DATA` > 脚本同目录）及日志落盘全部通过；
  - `read_loop_guard.cjs` 在空 `PLUGIN_DATA` 下自动回退读取插件自带 `read_loop_settings.json`，并将日志与状态写入 `PLUGIN_DATA`；
  - `hooks/scripts/` 与 `plugins/antigravity-hard-gate/scripts/` 共享文件逐字节一致；
  - `pretool_guard.ps1` 纯 ASCII，审计日志 `ERROR-FAILOPEN` 为 `0` 且无明文凭据泄露。

## 3. 隔离沙盒安装器/卸载器实跑（`-HookPlugin` / `--hook-plugin` 与默认模式）

- **Windows（PowerShell 5.1 / `pwsh` 7）**：
  - 在隔离临时 `$TargetHome` 中实跑 `install.ps1 -Force -HookPlugin`、`install.ps1 -Force -HookOnly -HookPlugin` 及 `uninstall.ps1 -Force`；
  - 核验 `plugins/antigravity-hard-gate/` 已部署且含 `.antigravity-rules-managed`，`config.json` 已启用 `antigravity-hard-gate`，且全局 `config/hooks.json` 中原有重复键（`hard-gate`、`read-loop-efficiency`、`read-loop-enforcement`）已被自动剥离（保留用户自定义其他钩子）；
  - 核验卸载后完整还原备份快照并移除受管插件目录与 `config.json` 键。
- **跨平台 Node 安装器（`hooks/unix/hooks-installer.mjs`）**：
  - 在隔离临时 `--target-home` 中实跑 `install --force --hook-plugin` 与 `uninstall --force`；
  - 核验插件内 `hooks.json` 的 `node` 命令已被改写为绝对 Node 路径、全局 `hooks.json` 重复键已去重、卸载可完整回滚。

## 4. Antigravity 桌面端（Desktop App）真机插件级 `PreToolUse` 探针

- **目标**：证明 Antigravity Desktop App 实际加载并执行了插件根目录 `hooks.json`，且插件的 `PreToolUse` `deny` 决策真实生效，并与全局 `~/.gemini/config/hooks.json` 中的旧钩子明确区分。
- **执行步骤**：
  1. 将 `plugins/antigravity-hard-gate/` 放入测试插件目录（工作区 `.agents/plugins/antigravity-hard-gate/` 或全局 `~/.gemini/config/plugins/antigravity-hard-gate/`，并在需要时启用）。
  2. 在 Antigravity Desktop App 会话中，通过 `run_command` 发起一条**仅命中 Node 守卫 `UNIX_RULES`、不命中 Windows `pretool_guard.ps1` 且在 Windows 上无副作用**的受控探针命令，例如：
     ```bash
     networksetup -setwebproxy __antigravity_plugin_hook_probe__ 127.0.0.1 7890
     ```
  3. 同步发起一条常规无害命令（如 `echo hook-plugin-probe-ok`），确认不被误拦。
- **通过判据**：
  - 受控探针命令被宿主立即硬拦截，返回 `HARD GATE: blocked - modify network/proxy settings via networksetup ...`（证明由插件内 `pretool_guard.cjs` 而非全局 `pretool_guard.ps1` 拦截）；
  - 无害命令正常放行执行；
  - 对应审计日志（已安装插件为 `PLUGIN_DATA/hook_log.jsonl`，工作区插件若未注入 `PLUGIN_DATA` 则回退至插件 `scripts/hook_log.jsonl`）出现一条 `DENY-DANGER` 记录且无 `ERROR-FAILOPEN`。
- **失败排查**：
  - 检查 `Customizations > Installed` 中 `antigravity-hard-gate` 是否启用；
  - 检查插件目录根是否存在 `hooks.json` 且为合法 UTF-8 JSON；
  - 检查当前会话是否需要新开会话或重启客户端以刷新插件注册表；
  - 查看 `hook_log.jsonl` 是否存在 `ERROR-FAILOPEN` 或根本未被创建。
- **macOS GUI 专项待补验证（`NOT_PROVEN`）**：
  - 从 macOS Dock 启动 Antigravity Desktop App 时，插件 `hooks.json` 中裸写 `node ./scripts/pretool_guard.cjs` 能否在未经过 `install.sh --hook-plugin` 改写绝对路径的情况下找到 `node`，需在真实 macOS 桌面环境确认（Windows 宿主无法替代验证）。
