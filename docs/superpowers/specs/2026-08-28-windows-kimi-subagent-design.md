# Windows Kimi Subagent 设计规格

## 目标

将 `oil-oil/kimi` 改造成可在 Windows 10/11 上使用的 Codex Skill，同时保留原项目的外部 CLI 委派模型：父 Agent 调用本地 Kimi Code CLI，捕获进度和结果，再把紧凑的 Markdown handoff 返回给父 Agent。

## 范围与非目标

### 本次范围

- 增加 Windows 原生 PowerShell 入口，不要求 Bash 或 `jq`。
- 保持现有 `scripts/ask_kimi.sh` 的 macOS/Linux 行为不变。
- Windows 入口与 Bash 入口采用相同的任务、文件提示、工作区、模型、会话、额外目录和 Markdown 输出契约。
- 更新 `SKILL.md` 与 `README.md`，说明 Windows 安装、调用和安全边界。
- 增加不依赖 Pester 的自包含 PowerShell 回归测试，使用假的 Kimi CLI 验证 JSONL 解析和错误处理。

### 不在本次范围

- 不把 Kimi 注册为 Codex 内部的 `spawn_agent` provider。
- 不修改 Kimi Code CLI 本体，也不封装图片生成或图片编辑。
- 不添加 API Key 代理、凭据存储或新的认证层；认证继续由本地 Kimi CLI 管理。
- 不删除或重写现有 Bash 包装器。

## 方案

Windows 端新增 `scripts/ask_kimi.ps1`，作为与 `ask_kimi.sh` 对等的入口。PowerShell 脚本负责参数解析和进程生命周期；它启动 `kimi` 非交互模式，使用 `--output-format stream-json` 逐行消费标准输出，并将标准错误异步收集为诊断信息。实现使用 .NET `System.Diagnostics.Process`、显式 UTF-8 标准输出编码和 `ReadToEndAsync()` 标准错误读取，避免长工具输出造成管道死锁。PowerShell 原生 JSON 解析替代 Windows 端的 `jq` 依赖；当 `--kimi-path` 指向 `.cmd` 或 `.bat` 时，入口先通过临时 PowerShell launcher 以参数数组转发，避免包含换行的 prompt 被 `cmd.exe /c` 截断；本地 `.ps1` shim 也可直接作为测试或开发用 CLI。

两套入口共享同一外部协议，但不强行抽取跨平台运行时：Unix 保持 Bash 兼容性，Windows 使用 PowerShell 原生路径和进程处理。这样不会把 Bash 语义或 Git Bash 路径转换泄漏到 Windows 调用方。

## 文件职责

- `scripts/ask_kimi.sh`：保留现有 Unix/macOS/Linux 包装器。
- `scripts/ask_kimi.ps1`：Windows 10/11 包装器，支持与 Bash 入口相同的参数，并允许通过 `--kimi-path` 指定 `kimi.exe`、`.cmd`、`.bat` 或 `.ps1` 的绝对路径。
- `SKILL.md`：声明平台选择、Windows 调用命令、可写非交互模式和结果读取规则。
- `README.md`：补充 Windows 要求、安装、示例、故障排查和验证命令。
- `tests/test_ask_kimi.ps1`：自包含回归测试，运行假的 Kimi CLI，不读取真实凭据或调用网络。
- `.gitignore`：保持现有规则不变；测试临时目录必须创建在系统临时目录，不写入仓库。

## Windows CLI 契约

Windows 入口支持：

- 任务文本：位置参数、`--task` 或 stdin。
- `--workspace <path>`：工作区，默认当前目录；必须存在且为目录。
- `--file <path>`：可重复，支持路径和可选的 `:line` / `#Lline` 后缀，并把解析后的绝对路径作为提示附加到任务中。
- `--add-dir <path>`、`--skills-dir <path>`：可重复，必须指向存在的目录。
- `--session <id>`：传给 Kimi CLI 以续接会话。
- `--model <alias>`：传给 Kimi CLI 选择模型。
- `--kimi-path <path>`：可选的 Kimi CLI 路径（`.exe`、`.cmd`、`.bat` 或 `.ps1`）；未提供时按 `kimi` 命令搜索。
- `--output <path>`：Markdown 输出路径；相对路径相对于工作区，未提供时写入 Skill 的 `.runtime/`。
- `--help`：只打印帮助，不要求 Kimi CLI 已安装。

成功时打印：

```text
session_id=<id>
output_path=<absolute path>
elapsed=<seconds>s
```

## JSONL 与 Markdown 处理

每一行标准输出先尝试解析为 JSON；非 JSON 行只进入诊断提示，不写入结果。解析器保留以下行为：

- 从 `role=meta`、`type=session.resume_hint` 事件读取最后一个 `session_id`。
- 从最后一个 `role=assistant` 事件读取字符串内容，或拼接文本内容数组中的 `type=text` 项。
- 从 Assistant 的 `tool_calls` 读取工具名称，并按名称聚合次数。
- 没有最终 Assistant 文本时写入明确的诊断信息并返回非零状态，不把空输出误报为成功。
- 没有 resume hint 时，在续接模式下回显传入的 session id；新会话则不伪造 session id。

结果 Markdown 固定包含 `Summary`、可选的 `Tools used` 和耗时/工具数量尾注，保持与 Bash 包装器的 handoff 形状一致。

## 安全与错误处理

- 非交互 `kimi -p` 仍可读写工作区和执行命令；Windows 入口不声明或模拟只读沙箱。
- 任务文本、路径和 session id 作为参数传递，不拼接成 PowerShell 代码执行。
- 标准错误输出中的 Bearer、`sk-`、`api_key`、`access_token`、`refresh_token` 和 `secret` 常见模式必须脱敏。
- 缺少 `kimi`、缺少工作区/目录、空任务、CLI 非零退出、无有效 JSONL 都返回非零状态并提供可诊断信息。
- 保留 Kimi 的特殊退出码语义：3 表示 blocked，6 表示 paused。
- 临时 JSONL/标准错误文件在成功、失败和中断路径都清理；输出 Markdown 在解析完成前不覆盖已有目标。

## 测试设计

`tests/test_ask_kimi.ps1` 使用临时目录中的假的 Kimi 命令和临时工作区，覆盖以下行为：

1. `--help` 在没有 Kimi CLI 时成功返回。
2. 成功 JSONL 流能生成 Markdown、提取 session id、提取工具摘要并显示进度。
3. `--session`、`--model`、`--workspace` 和 `--file` 被正确传递和解析，Windows 路径包含空格时不丢失。
4. CLI 返回 3/6 或其他非零退出码时，包装器返回相同语义并脱敏诊断输出。
5. 空任务、缺失目录、无 JSONL 和缺失最终 Assistant 消息分别得到可识别的失败结果。
6. 现有 Bash 文件通过文本级 diff 检查；Windows 脚本通过 PowerShell 解析和完整回归测试。

## 完成标准

- Windows 10/11 PowerShell 用户无需 Bash 或 `jq` 即可运行一次任务和续接任务。
- Unix 入口行为没有回归。
- README、SKILL 和命令帮助三者的参数与安全描述一致。
- 测试覆盖成功、续接、路径、非零退出和无效输出场景，并在实现前经历失败、实现后通过的 TDD 循环。
- 最终验证报告包含实际命令、退出码和测试统计；不声称已验证真实 Kimi 账户，除非在用户授权的环境中完成真实 smoke test。
