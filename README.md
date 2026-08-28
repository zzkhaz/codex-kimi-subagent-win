<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Kimi Windows 子 Agent Skill">
</p>

<p align="center">
  <strong>让主 Agent 在 Windows 上稳定调用本地 Kimi Code CLI。</strong><br>
  <sub>支持进度捕获、会话续接、上下文文件提示和 Markdown 结果交接。</sub>
</p>

<p align="center">
  <a href="#安装">安装</a> ·
  <a href="#第一次调用">第一次调用</a> ·
  <a href="#参数">参数</a> ·
  <a href="#安全边界">安全边界</a>
</p>

## 项目说明

这是一个供 Agent 使用的 Kimi 子 Agent Skill。它通过本地 [Kimi Code CLI](https://github.com/MoonshotAI/kimi-code) 执行聚焦的编码、界面设计和代码审查任务，并把过程摘要、会话 ID 和最终 Markdown 结果交回调用方。

本项目是 [oil-oil/kimi](https://github.com/oil-oil/kimi) 的 Windows 兼容改造版，保留原项目的 Skill 工作流和 Bash 入口，同时增加原生 PowerShell 包装器以及 Windows 回归测试。

### 与原仓库的关系

- 原始项目：[oil-oil/kimi](https://github.com/oil-oil/kimi)
- 当前项目：[zzkhaz/codex-kimi-subagent-win](https://github.com/zzkhaz/codex-kimi-subagent-win)
- 本项目重点解决 Windows 环境下的启动、参数传递、JSONL 输出解析、进程清理和 PowerShell 5.1/7 兼容问题。
- Bash 版本仍然保留，用于 macOS、Linux 和 Git Bash；Windows 原生环境优先使用 <code>scripts/ask_kimi.ps1</code>。

调用链如下：

~~~text
主 Agent 请求
    ↓
ask_kimi.ps1 / ask_kimi.sh
    ↓
本地 Kimi Code CLI（stream-json）
    ↓
进度摘要 + session_id + Markdown 结果
    ↓
主 Agent 审查并决定后续动作
~~~

## 适用场景

当任务需要更强的界面和视觉判断时，可以把工作交给 Kimi，例如：

- UI/UX 评审、布局和排版调整
- 设计系统、前端组件和页面细节打磨
- 结合代码与图片、视频参考进行实现
- 独立的代码阅读、重构和回归测试补充

调用方只需能加载 <code>SKILL.md</code> 并执行本地命令即可使用本项目。

## 安装

### Windows

要求：

- Windows 10 或 Windows 11
- Windows PowerShell 5.1 或 PowerShell 7+
- 已安装并完成认证的 [Kimi Code CLI](https://github.com/MoonshotAI/kimi-code)
- 能加载 <code>SKILL.md</code> 并执行 PowerShell 命令的 Agent

Windows 入口不依赖 Bash 和 <code>jq</code>。先检查 Kimi CLI：

~~~powershell
kimi --version
kimi doctor
~~~

克隆本项目：

~~~powershell
git clone https://github.com/zzkhaz/codex-kimi-subagent-win.git
cd codex-kimi-subagent-win
~~~

然后把本项目链接或复制到 Agent 使用的 Skill 目录中。不同 Agent 的 Skill 目录位置可能不同，也可以直接加载本项目的 <code>SKILL.md</code>。

### macOS/Linux/Git Bash

要求：

- macOS 或 Linux，以及 Bash 3.2+
- 已安装并完成认证的 [Kimi Code CLI](https://github.com/MoonshotAI/kimi-code)
- <code>jq</code> 已加入 <code>PATH</code>

~~~bash
git clone https://github.com/zzkhaz/codex-kimi-subagent-win.git
cd codex-kimi-subagent-win
export AGENT_SKILLS_DIR="/path/to/your/agent/skills"
mkdir -p "$AGENT_SKILLS_DIR"
ln -s "$PWD" "$AGENT_SKILLS_DIR/kimi"
~~~

如果目标目录中已经存在 <code>kimi</code> Skill，请先确认是否需要更新或移除旧链接。不要在未确认的情况下覆盖其他 Skill。

## 第一次调用

在主 Agent 中调用 Skill：

~~~text
使用 $kimi 检查当前仓库并实现请求的改动。
~~~

也可以直接调用包装器。

### Windows PowerShell

~~~powershell
.\scripts\ask_kimi.ps1 "解释当前请求路径" --workspace "C:\path\to\repository" --file "src\main.ts"
~~~

### Windows cmd.exe

~~~bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\ask_kimi.ps1 "解释当前请求路径" --workspace "C:\path\to\repository" --file "src\main.ts"
~~~

### macOS/Linux/Git Bash

~~~bash
./scripts/ask_kimi.sh \
  "解释当前请求路径" \
  --workspace "/path/to/repository" \
  --file "src/main.ts"
~~~

包装器会输出简短的工具进度，并在 <code>.runtime/</code> 下保存 Markdown 结果。结果中包含 <code>session_id</code>，便于在确实需要延续上下文时继续同一会话。

## 续接会话

~~~powershell
.\scripts\ask_kimi.ps1 "现在为这个问题补充回归测试" --workspace "C:\path\to\repository" --session "session_..."
~~~

~~~bash
./scripts/ask_kimi.sh \
  "现在为这个问题补充回归测试" \
  --workspace "/path/to/repository" \
  --session "session_..."
~~~

只有在之前的上下文确实有价值时才建议续接会话；独立任务使用新的会话更容易控制上下文范围。

## 参数

PowerShell 和 Bash 包装器提供一致的主要参数：

| 参数 | 作用 |
| --- | --- |
| <code>--workspace &lt;path&gt;</code> | 指定 Kimi 的工作目录。 |
| <code>--file &lt;path&gt;</code> | 添加优先查看的代码、图片或视频路径，可重复传入。 |
| <code>--session &lt;id&gt;</code> | 续接已有 Kimi 会话。 |
| <code>--model &lt;alias&gt;</code> | 使用本地配置的 Kimi 模型别名。 |
| <code>--add-dir &lt;path&gt;</code> | 为本次运行增加可访问目录，可重复传入。 |
| <code>--skills-dir &lt;path&gt;</code> | 替换 Kimi 自动发现的 Skill 目录。 |
| <code>--kimi-path &lt;path&gt;</code> | Kimi 不在 <code>PATH</code> 时，指定可执行文件、<code>.cmd</code>、<code>.bat</code> 或 PowerShell 脚本的绝对路径。 |
| <code>--output &lt;path&gt;</code> | 指定 Markdown 结果文件路径。 |

任务文本可以作为第一个位置参数，也可以通过 <code>--task</code> 或标准输入传入。

Windows 示例：

~~~powershell
.\scripts\ask_kimi.ps1 "检查当前请求路径" --kimi-path "C:\Users\me\AppData\Roaming\npm\kimi.cmd" --workspace "C:\path\to\repository" --output ".runtime\kimi-result.md"
~~~

## 工作方式

包装器负责以下工作：

- 以非交互方式启动 Kimi CLI，并传递任务、工作目录和上下文文件
- 读取 Kimi 的 <code>stream-json</code> 输出，显示紧凑的工具进度
- 提取会话 ID，支持后续续接
- 把最终回答和工具摘要写成 Markdown
- 截断过长错误，清理常见的 Token 字样，避免把完整原始 JSONL 直接转交给主 Agent
- 在结束、失败或中断时清理子进程和临时资源

Windows 版本使用 .NET <code>Process</code> 启动 Kimi CLI，并异步读取标准错误输出；<code>.cmd</code>、<code>.bat</code> 和 <code>.ps1</code> 入口也可以通过 <code>--kimi-path</code> 使用。

## 安全边界

### Kimi 可以读取图片，但本 Skill 不生成图片

可以把图片或视频路径作为视觉参考，用于分析、批评或前端实现。图片生成和图片编辑应交给专用图像工具，不要把本 Skill 当作图像生成器。

### Prompt 模式不是只读沙箱

Kimi 的非交互 Prompt 模式可能会根据本地权限策略修改文件或运行命令。它不能与 Kimi 的交互式 <code>--plan</code> 模式组合，因此本项目没有伪装出 <code>--read-only</code> 选项。

请只在已授权的可信工作区中使用，并在主 Agent 侧审查 Kimi 的修改。认证信息由 Kimi CLI 自己管理；本项目不保存凭据，也不增加 API 代理。

PowerShell 包装器会返回 Kimi 的非零退出码：支持目标模式的 Kimi 版本中，退出码 <code>3</code> 表示被阻止，退出码 <code>6</code> 表示暂停。

## Windows 故障排查

如果 <code>kimi</code> 已安装但不在 <code>PATH</code>，传入绝对路径：

~~~powershell
.\scripts\ask_kimi.ps1 "检查当前请求路径" --kimi-path "C:\Users\me\AppData\Roaming\npm\kimi.cmd"
~~~

如果使用的是 PowerShell 7，可以将 <code>pwsh</code> 加入自动化环境；如果需要兼容系统自带环境，直接使用 <code>powershell.exe</code> 运行同一个脚本即可。

## 项目结构

~~~text
.
├── SKILL.md                 # Skill 触发元数据和 Agent 工作流
├── agents/openai.yaml       # OpenAI 宿主可选元数据
├── scripts/ask_kimi.sh      # Bash 包装器
├── scripts/ask_kimi.ps1     # Windows 原生 PowerShell 包装器
├── tests/test_ask_kimi.ps1  # Windows 自包含回归测试
└── assets/readme/hero.svg   # GitHub README 顶部图片
~~~

运行结果和临时文件默认写入 <code>.runtime/</code>；该目录已被 Git 忽略，不会作为项目代码提交。

## 验证

### Windows

~~~powershell
$errors = $null
$tokens = $null
[System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path 'scripts/ask_kimi.ps1'), [ref]$tokens, [ref]$errors) | Out-Null
if ($errors.Count -gt 0) { $errors | ForEach-Object { $_.Message }; exit 1 }

pwsh -NoProfile -File tests/test_ask_kimi.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/test_ask_kimi.ps1
~~~

回归测试使用临时的 Fake Kimi CLI，不会访问真实 Kimi 服务，也不会读取真实凭据。

### macOS/Linux/Git Bash

~~~bash
bash -n scripts/ask_kimi.sh
./scripts/ask_kimi.sh --help
~~~

发布前还应在授权的测试工作区中验证新会话、续接会话和至少一次无副作用的工具调用。

## 贡献

欢迎提交 Issue 和聚焦的 Pull Request。修改包装器时，请同时考虑 Windows PowerShell 5.1、PowerShell 7 和 Bash 3.2 的兼容性，并以当前安装版本的 <code>kimi --help</code> 为准验证 CLI 参数，不要假设其他 Agent CLI 使用相同的选项。

## 许可证与声明

本项目的 Skill 和包装器使用 [MIT License](./LICENSE)。

Kimi 及其 Logo 属于 Moonshot AI 的商标或品牌资产。本项目是非官方项目，与 Moonshot AI 没有隶属、赞助或背书关系；Logo 仅用于说明兼容 Kimi Code。详见 [NOTICE](./NOTICE)，Logo 不在本项目 MIT 许可证授权范围内。
