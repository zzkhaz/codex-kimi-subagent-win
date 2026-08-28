# Windows Kimi Subagent 实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 为 Kimi Skill 增加无需 Bash 或 jq 的 Windows 10/11 PowerShell 入口，并用自包含回归测试验证外部 Kimi CLI 的 JSONL 委派契约。

**架构：** 保留现有 `scripts/ask_kimi.sh` 作为 Unix/macOS 实现；新增 `scripts/ask_kimi.ps1`，使用 `System.Diagnostics.Process` 启动本地 Kimi CLI，异步收集 stderr、逐行解析 stdout JSONL，并生成与 Bash 入口等价的 Markdown handoff。测试使用临时工作区和假的 CLI，不读取真实凭据、不访问网络。

**技术栈：** PowerShell 7+/Windows PowerShell 5.1 兼容语法、.NET `System.Diagnostics.Process`、PowerShell 原生 `ConvertFrom-Json`、PowerShell 原生命令、Git Bash 文本检查。

---

### 任务 1：建立 Windows 包装器的失败回归测试

**文件：**
- 创建：`tests/test_ask_kimi.ps1`
- 不修改生产代码；测试应在 `scripts/ask_kimi.ps1` 尚不存在时因目标脚本缺失而失败

- [x] **步骤 1：创建自包含测试脚本和假的 Kimi CLI**

测试脚本必须：

1. 找到 `pwsh` 或 `powershell` 作为测试宿主；
2. 在系统临时目录创建唯一目录、临时工作区、带空格的源文件和假的本地 Kimi CLI shim；
3. 假 CLI 把收到的参数写入 JSON 文件，并输出包含 `session.resume_hint`、assistant 文本数组和两个工具调用的 JSONL；
4. 运行目标 `scripts/ask_kimi.ps1`，断言退出码为 0、输出包含 `session_id=`、`output_path=`、`elapsed=`，生成 Markdown 包含 `Summary`、文本、工具计数；
5. 断言假的 CLI 收到 `-S`、`-m`、`--skills-dir`、`--add-dir`、`-p`、`--output-format stream-json`，工作目录为指定 workspace，带空格的 `--file` 提示被保留；
6. 通过一个小型测试运行器执行多个命名测试，失败时打印测试名和异常并以非零退出。

- [x] **步骤 2：运行测试确认它因功能缺失而失败**

运行：

```powershell
pwsh -NoProfile -File tests/test_ask_kimi.ps1
```

预期：FAIL，错误明确指出 `scripts/ask_kimi.ps1` 不存在或无法启动；这一步必须在生产脚本创建前完成。

- [x] **步骤 3：Commit**

```powershell
git add tests/test_ask_kimi.ps1
git commit -m "test: add Windows Kimi wrapper regression suite"
```

### 任务 2：实现 PowerShell Kimi 包装器

**文件：**
- 创建：`scripts/ask_kimi.ps1`
- 测试：`tests/test_ask_kimi.ps1`

- [x] **步骤 1：实现参数解析和输入校验**

支持位置任务、`-Task`/`--task`、stdin；支持 `-Workspace`、`-File`（可重复）、`-Session`、`-Model`、`-AddDir`（可重复）、`-SkillsDir`（可重复）、`-KimiPath`、`-Output`、`-Help`。所有路径解析为绝对路径；workspace、add-dir、skills-dir 必须存在且为目录；空任务、未知选项和缺失值返回非零。

- [x] **步骤 2：实现最小进程协议**

用 `System.Diagnostics.ProcessStartInfo` 和 `System.Diagnostics.Process` 启动 Kimi CLI。参数必须通过 `ArgumentList` 或等价的安全参数数组传递，不能拼接为 PowerShell 代码。逐行读取 stdout，尝试用 `System.Text.Json.JsonDocument` 解析 JSON；非 JSON 行只输出 `[kimi] Ignored...` 诊断，不写入 JSONL。stderr 必须使用异步 `ReadToEndAsync()` 收集，避免长输出造成死锁。显式使用 UTF-8。

- [x] **步骤 3：实现 JSONL 提取、进度和 Markdown 输出**

提取最后一个 `role=meta,type=session.resume_hint` 的 `session_id`；提取最后一个 assistant 的字符串 `content` 或文本数组；按工具名聚合 assistant.tool_calls。没有 resume hint 时，续接模式回显传入 session，新会话不伪造 session。没有有效 JSONL 或最终 assistant 文本时失败，不覆盖已有 output。成功 Markdown 固定包含 `## Summary`、可选 `## Tools used`、耗时和工具数量尾注。

- [x] **步骤 4：实现错误和清理语义**

CLI 非零退出时返回原退出码，3/6 分别给出 blocked/paused 语义；stderr 脱敏 Bearer、`sk-`、`api_key`、`access_token`、`refresh_token`、`secret` 常见值；临时文件或临时目录在成功、失败和中断路径清理；`--help` 不要求 Kimi CLI 已安装。

- [x] **步骤 5：运行测试确认通过并提交**

运行：

```powershell
pwsh -NoProfile -File tests/test_ask_kimi.ps1
```

预期：所有成功、续接、路径、退出码、无效 JSONL、缺少最终消息和帮助测试 PASS。

```powershell
git add scripts/ask_kimi.ps1 tests/test_ask_kimi.ps1
git commit -m "feat: add native Windows Kimi wrapper"
```

### 任务 3：同步 Skill、README 和验证说明

**文件：**
- 修改：`SKILL.md`
- 修改：`README.md`
- 修改：`docs/superpowers/specs/2026-08-28-windows-kimi-subagent-design.md`（仅在实现与设计产生必要的命令/兼容性差异时更新）
- 测试：`tests/test_ask_kimi.ps1`（仅在文档示例需要可执行契约断言时扩展）

- [x] **步骤 1：在文档中补充 Windows 安装和调用**

说明 Windows 10/11、PowerShell、Kimi CLI 登录、可选 `--kimi-path`、PowerShell 和 CMD 调用方式；参数表和 Bash 入口保持同一契约；示例使用 Windows 路径并覆盖新任务和 `--session` 续接。

- [x] **步骤 2：明确安全边界和常见故障**

明确非交互 Kimi CLI 可能修改工作区或执行命令，不提供只读保证；说明 `kimi --version`/`kimi doctor` 检查、CLI 缺失、认证失败、无 JSONL 和退出码 3/6 的处理；不得暗示实现了 Codex 原生 provider 或图片生成。

- [x] **步骤 3：运行文档与语法检查并提交**

运行：

```powershell
pwsh -NoProfile -Command "[System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path 'scripts/ask_kimi.ps1'), [ref]`$null, [ref]`$null) | Out-Null"
bash -n scripts/ask_kimi.sh
pwsh -NoProfile -File tests/test_ask_kimi.ps1
```

预期：PowerShell 解析无错误，Bash 语法退出码为 0，Windows 回归测试全部通过。

```powershell
git add SKILL.md README.md docs/superpowers/specs/2026-08-28-windows-kimi-subagent-design.md
git commit -m "docs: document Windows Kimi delegation"
```

### 任务 4：分支级验证和交付核对

**文件：**
- 检查：`scripts/ask_kimi.ps1`
- 检查：`scripts/ask_kimi.sh`
- 检查：`tests/test_ask_kimi.ps1`
- 检查：`SKILL.md`
- 检查：`README.md`

- [x] **步骤 1：运行完整验证**

运行：

```powershell
pwsh -NoProfile -File tests/test_ask_kimi.ps1
pwsh -NoProfile -Command "[System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path 'scripts/ask_kimi.ps1'), [ref]`$null, [ref]`$null) | Out-Null"
bash -n scripts/ask_kimi.sh
git diff --check
```

预期：所有命令退出码为 0，测试报告 0 个失败，`git diff --check` 无空白错误。

- [x] **步骤 2：按设计逐项核对**

确认 Windows 用户无需 Bash/jq；原 Bash 文件未被重写；默认输出在 Skill `.runtime`；输出文件仅在解析成功后覆盖；真实 Kimi 账户 smoke test 不在无授权情况下声称已完成。

- [x] **步骤 3：记录最终状态**

记录变更文件、提交、实际测试命令与退出码、未执行真实 Kimi 账户测试的限制；不要把假的 CLI 回归测试表述为真实 Kimi 连接成功。
