<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Kimi — design-aware Agent delegation to a local Kimi Code CLI">
</p>

<p align="center">
  <strong>Delegate focused coding and design tasks from any Agent to your local Kimi Code CLI.</strong><br>
  <sub>让任意 Agent 稳定地调用本地 Kimi Code：捕获进度、续接会话，并返回紧凑的 Markdown 结果。</sub>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#first-task">First task</a> ·
  <a href="#capabilities">Capabilities</a> ·
  <a href="#limits-and-safety">Limits</a>
</p>

## What this is

An unofficial, host-agnostic [Agent Skill](./SKILL.md) that wraps the local [`kimi`](https://github.com/MoonshotAI/kimi-code) command for predictable, non-interactive delegation. Any Agent that can load `SKILL.md` and execute a shell command can use it. Unix hosts use Bash; Windows hosts use the native PowerShell wrapper.

Kimi is especially useful when a task benefits from strong UI/UX judgment, visual direction, design-system thinking, or polished frontend implementation. The wrapper adds the orchestration layer that a calling Agent needs: focused context, JSONL capture, compact progress, resumable sessions, and a Markdown handoff.

```text
Agent request → ask_kimi.sh / ask_kimi.ps1 → Kimi stream-json → result.md + session_id → Agent review
```

## Proof, not ceremony

```console
$ ./scripts/ask_kimi.sh "Review this interface and improve the layout" \
    --workspace ./my-app \
    --file src/App.tsx \
    --file references/current-ui.png

[kimi] tool: Read
[kimi] tool: Edit
session_id=session_…
output_path=…/.runtime/20260718-….md
elapsed=12s
```

The caller reads the result, reviews the workspace changes, and can resume the same Kimi session for a genuine follow-up.

## Install

### macOS/Linux requirements

- macOS or Linux with Bash 3.2+
- [Kimi Code CLI](https://github.com/MoonshotAI/kimi-code) installed and authenticated
- [`jq`](https://jqlang.org/) available on `PATH`
- An Agent that can load `SKILL.md` and run local shell commands

### Windows requirements

- Windows 10 or Windows 11
- Windows PowerShell 5.1 or PowerShell 7+
- [Kimi Code CLI](https://github.com/MoonshotAI/kimi-code) installed and authenticated
- An Agent that can load `SKILL.md` and run a local PowerShell command

The Windows entry point does not require Bash or `jq`. It accepts the same task, context, session, model, directory, and Markdown output options as the Bash wrapper.

Clone the repository, then link it into the Skill directory used by your Agent:

```bash
git clone https://github.com/oil-oil/kimi.git
cd kimi
export AGENT_SKILLS_DIR="/path/to/your/agent/skills"
mkdir -p "$AGENT_SKILLS_DIR"
ln -s "$PWD" "$AGENT_SKILLS_DIR/kimi"
```

If a `kimi` Skill already exists in that directory, update or remove it intentionally before creating the link. Hosts may also load this repository's `SKILL.md` directly without a symlink.

## First task

Invoke the Skill from your Agent:

```text
Use $kimi to inspect this repository and implement the requested change.
```

Or verify the wrapper directly:

```bash
./scripts/ask_kimi.sh \
  "Explain the active request path" \
  --workspace "/path/to/repository" \
  --file "src/main.ts"
```

On Windows PowerShell:

```powershell
.\scripts\ask_kimi.ps1 `
  "Explain the active request path" `
  --workspace "C:\path\to\repository" `
  --file "src\main.ts"
```

From `cmd.exe`:

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\ask_kimi.ps1 "Explain the active request path" --workspace "C:\path\to\repository" --file "src\main.ts"
```

Resume the returned session:

```bash
./scripts/ask_kimi.sh \
  "Now add the missing regression test" \
  --workspace "/path/to/repository" \
  --session "session_..."
```

On Windows:

```powershell
.\scripts\ask_kimi.ps1 `
  "Now add the missing regression test" `
  --workspace "C:\path\to\repository" `
  --session "session_..."
```

## Capabilities

- **Design-aware delegation** — favor Kimi for interface critique, layout, typography, design systems, and frontend polish.
- **Focused context** — pass 1–4 priority code, image, or video paths without pasting their contents into the prompt.
- **Session continuity** — capture Kimi's session ID and resume only when prior context is valuable.
- **Compact handoff** — save the final response and tool summary as Markdown instead of forwarding raw JSONL.
- **Failure diagnostics** — preserve useful errors while truncating output and redacting common token patterns.

### Wrapper options

| Option | Purpose |
| --- | --- |
| `--workspace <path>` | Run Kimi from a chosen working directory. |
| `--file <path>` | Add a priority code or media hint; repeatable. |
| `--session <id>` | Resume a previous Kimi session. |
| `--model <alias>` | Use a locally configured Kimi model alias. |
| `--add-dir <path>` | Add another accessible workspace directory; repeatable. |
| `--skills-dir <path>` | Replace Kimi's auto-discovered Skill directories for this run. |
| `--kimi-path <path>` | Windows executable, batch file, or PowerShell script path when `kimi` is not discoverable on `PATH`. |
| `--output <path>` | Choose the Markdown result path. |

Task text can be the first positional argument, `--task`, or stdin.

## Limits and safety

### Kimi can inspect images, but it cannot generate them

Use image and video paths as visual references for analysis, critique, or frontend implementation. Do **not** delegate image generation or image editing to this Skill; use a dedicated image tool for PNG, JPEG, WebP, or other image deliverables.

### Prompt mode is not a read-only sandbox

Kimi's non-interactive prompt mode may edit files or run commands under its automatic permission policy. It cannot be combined with Kimi's interactive `--plan` mode, so this wrapper deliberately does not pretend to offer `--read-only`. Use it only in trusted workspaces and only when the requested mutations are authorized.

### Windows troubleshooting

Check the local Kimi installation before delegating:

```powershell
kimi --version
kimi doctor
```

If the command is installed but not on `PATH`, provide its absolute path:

```powershell
.\scripts\ask_kimi.ps1 `
  "Inspect the current request path" `
  --kimi-path "C:\Users\me\AppData\Roaming\npm\kimi.cmd"
```

The PowerShell wrapper returns Kimi's non-zero exit code. Exit code `3` means blocked and `6` means paused on Kimi versions that support goal mode. Authentication remains owned by Kimi CLI; this project does not store credentials or add an API proxy.

## Repository layout

```text
.
├── SKILL.md                 # Triggering metadata and agent workflow
├── agents/openai.yaml       # Optional metadata for OpenAI hosts
├── scripts/ask_kimi.sh      # Deterministic Kimi Code wrapper
├── scripts/ask_kimi.ps1     # Native Windows PowerShell wrapper
├── tests/test_ask_kimi.ps1  # Self-contained Windows regression tests
└── assets/readme/hero.svg   # GitHub-safe project hero
```

## Validate changes

```bash
bash -n scripts/ask_kimi.sh
scripts/ask_kimi.sh --help
python3 /path/to/skill-creator/scripts/quick_validate.py .
```

On Windows, run the PowerShell syntax and behavioral checks:

```powershell
$errors = $null
$tokens = $null
[System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path 'scripts/ask_kimi.ps1'), [ref]$tokens, [ref]$errors) | Out-Null
if ($errors.Count -gt 0) { $errors | ForEach-Object { $_.Message }; exit 1 }
pwsh -NoProfile -File tests/test_ask_kimi.ps1
```

The regression test uses a temporary fake Kimi CLI and does not contact Kimi or read real credentials. It can also be run with `powershell.exe` to check Windows PowerShell 5.1 compatibility.

For behavioral changes, test a harmless new session, a resumed session, and one read-only tool call before publishing.

## Contributing

Issues and focused pull requests are welcome. Keep the Skill concise, preserve macOS Bash 3.2 compatibility, and verify behavior against the currently installed `kimi --help` rather than assuming another Agent CLI uses the same flags.

## License

The Skill and wrapper are released under the [MIT License](./LICENSE).

Kimi and the Kimi logo are trademarks or brand assets of Moonshot AI. This project is unofficial, is not affiliated with or endorsed by Moonshot AI, and uses the official mark only to identify Kimi Code compatibility. See [NOTICE](./NOTICE); the logo is not covered by this repository's MIT license.
