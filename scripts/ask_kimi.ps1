[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$InputArgs
)

$ErrorActionPreference = 'Stop'
$script:ExitCode = 1
$script:TempDirectory = $null
$script:CapturedStderr = ''

function Show-Usage {
    @'
Usage:
  ask_kimi.ps1 <task> [options]
  ask_kimi.ps1 -Task <task> [options]

Task input:
  <task>                       First positional argument is the task text
  -Task, --task <text>         Alias for positional task
  (stdin)                      Pipe task text via stdin if no arg/flag is given

Context (optional, repeatable):
  -File, --file <path>         Priority file or media path
      --add-dir <path>         Additional directory Kimi may access
      --skills-dir <path>      Replace Kimi's auto-discovered Skill directories

Multi-turn:
      --session <id>           Resume a previous Kimi session

Options:
  -Workspace, --workspace <path>  Workspace directory (default: current directory)
      --model <alias>             Kimi model alias override
      --kimi-path <path>          Kimi executable or .cmd path override
  -Output, --output <path>        Markdown output path
  -Help, --help                   Show this help

Output (on success):
  session_id=<id>              Use with --session for a follow-up
  output_path=<file>           Absolute path to the Markdown result
  elapsed=<seconds>s

Notes:
  Kimi prompt mode is non-interactive and may edit files or run commands.
  This wrapper has no read-only mode because `kimi -p` cannot enforce one.
'@
}

function Stop-Wrapper {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [int]$Code = 1
    )

    $exception = New-Object System.Exception($Message)
    $exception.Data['ExitCode'] = $Code
    throw $exception
}

function Get-NextValue {
    param(
        [string[]]$Arguments,
        [ref]$Index,
        [string]$Option
    )

    if ($Index.Value + 1 -ge $Arguments.Count) {
        Stop-Wrapper "Missing value for $Option"
    }
    $Index.Value++
    $value = $Arguments[$Index.Value]
    if ($null -eq $value -or $value.Length -eq 0) {
        Stop-Wrapper "Missing value for $Option"
    }
    return $value
}

function Get-AbsolutePath {
    param(
        [string]$BasePath,
        [string]$Path
    )

    if ([IO.Path]::IsPathRooted($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return [IO.Path]::GetFullPath((Join-Path -Path $BasePath -ChildPath $Path))
}

function Split-FileHints {
    param([string]$RawHint)

    foreach ($part in $RawHint.Split(',', [StringSplitOptions]::RemoveEmptyEntries)) {
        $trimmed = $part.Trim()
        if ($trimmed) {
            $trimmed
        }
    }
}

function Resolve-FileHint {
    param(
        [string]$Workspace,
        [string]$RawHint
    )

    $cleaned = $RawHint.Trim()
    if (-not $cleaned) {
        return $null
    }
    $cleaned = [regex]::Replace($cleaned, '#L[0-9]+$', '')
    $cleaned = [regex]::Replace($cleaned, ':[0-9]+(?:-[0-9]+)?$', '')
    return Get-AbsolutePath -BasePath $Workspace -Path $cleaned
}

function Quote-ProcessArgument {
    param([AllowEmptyString()][string]$Value)

    if ($null -eq $Value) {
        return '""'
    }

    $builder = New-Object Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes++
            continue
        }
        if ($character -eq '"') {
            for ($index = 0; $index -lt (($backslashes * 2) + 1); $index++) {
                [void]$builder.Append('\')
            }
            [void]$builder.Append('"')
            $backslashes = 0
            continue
        }
        for ($index = 0; $index -lt $backslashes; $index++) {
            [void]$builder.Append('\')
        }
        $backslashes = 0
        [void]$builder.Append($character)
    }
    for ($index = 0; $index -lt ($backslashes * 2); $index++) {
        [void]$builder.Append('\')
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Get-PropertyValue {
    param(
        [object]$Object,
        [string]$Name
    )

    if ($null -eq $Object) {
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) {
        return $property.Value
    }
    return $null
}

function Get-ContentText {
    param([object]$Event)

    $content = Get-PropertyValue $Event 'content'
    if ($content -is [string]) {
        return $content
    }
    if ($null -eq $content) {
        return ''
    }

    $parts = @()
    foreach ($item in @($content)) {
        if ($item -is [string]) {
            $parts += $item
            continue
        }
        if ((Get-PropertyValue $item 'type') -eq 'text') {
            $text = Get-PropertyValue $item 'text'
            if ($null -ne $text) {
                $parts += [string]$text
            }
        }
    }
    return ($parts -join '')
}

function Get-ToolName {
    param([object]$ToolCall)

    $function = Get-PropertyValue $ToolCall 'function'
    $name = Get-PropertyValue $function 'name'
    if (-not $name) {
        $name = Get-PropertyValue $ToolCall 'name'
    }
    if (-not $name) {
        return 'tool'
    }
    return [string]$name
}

function Write-ProgressEvent {
    param([object]$Event)

    if ((Get-PropertyValue $Event 'role') -ne 'assistant') {
        return
    }
    $toolCalls = Get-PropertyValue $Event 'tool_calls'
    if ($null -ne $toolCalls) {
        foreach ($toolCall in @($toolCalls)) {
            [Console]::Error.WriteLine("[kimi] tool: $(Get-ToolName $toolCall)")
        }
        return
    }
    $preview = (Get-ContentText $Event).Trim()
    if ($preview) {
        if ($preview.Length -gt 140) {
            $preview = $preview.Substring(0, 140)
        }
        [Console]::Error.WriteLine("[kimi] $preview")
    }
}

function Redact-Diagnostic {
    param([string]$Text)

    $redacted = $Text
    $redacted = [regex]::Replace($redacted, '(?i)(Bearer\s+)[A-Za-z0-9._~+/=:-]+', '$1[REDACTED]')
    $redacted = [regex]::Replace($redacted, '(?i)(sk-[A-Za-z0-9_-]{6})[A-Za-z0-9_-]+', '$1...[REDACTED]')
    $redacted = [regex]::Replace($redacted, '(?i)((?:api_key|api-key|access_token|refresh_token|secret)\s*[:=]\s*)[^\s]+', '$1[REDACTED]')
    return $redacted
}

function Add-ProcessArguments {
    param(
        [Diagnostics.ProcessStartInfo]$StartInfo,
        [string[]]$Arguments
    )

    $argumentListProperty = $StartInfo.GetType().GetProperty('ArgumentList')
    if ($argumentListProperty) {
        foreach ($argument in $Arguments) {
            [void]$StartInfo.ArgumentList.Add($argument)
        }
        return
    }

    $StartInfo.Arguments = (($Arguments | ForEach-Object { Quote-ProcessArgument $_ }) -join ' ')
}

function Get-CurrentPowerShellExecutable {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        return (Join-Path $PSHOME 'pwsh.exe')
    }
    return (Join-Path $PSHOME 'powershell.exe')
}

function New-KimiProcessStartInfo {
    param(
        [string]$CommandPath,
        [string[]]$Arguments,
        [string]$Workspace
    )

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.WorkingDirectory = $Workspace
    try {
        $startInfo.StandardOutputEncoding = [Text.Encoding]::UTF8
        $startInfo.StandardErrorEncoding = [Text.Encoding]::UTF8
    }
    catch {
        # Windows PowerShell on older .NET versions may not expose encoding setters.
    }

    $extension = [IO.Path]::GetExtension($CommandPath).ToLowerInvariant()
    if ($extension -eq '.cmd' -or $extension -eq '.bat') {
        if (-not $script:BatchLauncherPath -or -not $script:BatchArgumentsPath) {
            Stop-Wrapper 'Internal error: batch launcher was not initialized.'
        }
        $startInfo.FileName = Get-CurrentPowerShellExecutable
        $startInfo.EnvironmentVariables['KIMI_WRAPPER_BATCH'] = $CommandPath
        $startInfo.EnvironmentVariables['KIMI_WRAPPER_ARGS'] = $script:BatchArgumentsPath
        Add-ProcessArguments -StartInfo $startInfo -Arguments @(
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-File',
            $script:BatchLauncherPath
        )
    }
    elseif ($extension -eq '.ps1') {
        $startInfo.FileName = Get-CurrentPowerShellExecutable
        Add-ProcessArguments -StartInfo $startInfo -Arguments (@(
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-File',
            $CommandPath
        ) + $Arguments)
    }
    else {
        $startInfo.FileName = $CommandPath
        Add-ProcessArguments -StartInfo $startInfo -Arguments $Arguments
    }
    return $startInfo
}

function Resolve-KimiCommand {
    param([string]$RequestedPath)

    if ($RequestedPath) {
        $resolved = Get-AbsolutePath -BasePath (Get-Location).Path -Path $RequestedPath
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            Stop-Wrapper "Kimi CLI does not exist: $resolved"
        }
        return $resolved
    }

    $command = Get-Command 'kimi' -ErrorAction SilentlyContinue
    if (-not $command) {
        Stop-Wrapper 'Missing required command: kimi. Install Kimi Code CLI or pass --kimi-path.'
    }
    if ($command.Path) {
        return $command.Path
    }
    return $command.Source
}

$taskText = $null
$workspaceInput = (Get-Location).Path
$model = $null
$sessionId = $null
$outputInput = $null
$kimiPathInput = $null
$fileHints = @()
$addDirInputs = @()
$skillsDirInputs = @()
$helpRequested = $false

try {
    for ($index = 0; $index -lt @($InputArgs).Count; $index++) {
        $argument = [string]$InputArgs[$index]
        switch ($argument.ToLowerInvariant()) {
            '-h' { $helpRequested = $true; continue }
            '--help' { $helpRequested = $true; continue }
            '-help' { $helpRequested = $true; continue }
            '-w' { $workspaceInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--workspace' { $workspaceInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-workspace' { $workspaceInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-t' { $taskText = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--task' { $taskText = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-task' { $taskText = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-f' { $fileHints += @(Split-FileHints (Get-NextValue $InputArgs ([ref]$index) $argument)); continue }
            '--file' { $fileHints += @(Split-FileHints (Get-NextValue $InputArgs ([ref]$index) $argument)); continue }
            '--focus' { $fileHints += @(Split-FileHints (Get-NextValue $InputArgs ([ref]$index) $argument)); continue }
            '-file' { $fileHints += @(Split-FileHints (Get-NextValue $InputArgs ([ref]$index) $argument)); continue }
            '--add-dir' { $addDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-add-dir' { $addDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-adddir' { $addDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--skills-dir' { $skillsDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-skills-dir' { $skillsDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-skillsdir' { $skillsDirInputs += Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--session' { $sessionId = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-session' { $sessionId = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--model' { $model = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-model' { $model = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--kimi-path' { $kimiPathInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-kimi-path' { $kimiPathInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-kimipath' { $kimiPathInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-o' { $outputInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '--output' { $outputInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            '-output' { $outputInput = Get-NextValue $InputArgs ([ref]$index) $argument; continue }
            default {
                if ($argument.StartsWith('-')) {
                    Stop-Wrapper "Unknown option: $argument"
                }
                if ($taskText) {
                    Stop-Wrapper "Unexpected argument: $argument"
                }
                $taskText = $argument
            }
        }
    }

    if ($helpRequested) {
        Show-Usage
        $script:ExitCode = 0
        return
    }

    $workspace = Get-AbsolutePath -BasePath (Get-Location).Path -Path $workspaceInput
    if (-not (Test-Path -LiteralPath $workspace -PathType Container)) {
        Stop-Wrapper "Workspace does not exist: $workspace"
    }

    if ([string]::IsNullOrWhiteSpace($taskText) -and [Console]::IsInputRedirected) {
        $taskText = [Console]::In.ReadToEnd()
    }
    if ([string]::IsNullOrWhiteSpace($taskText)) {
        Stop-Wrapper 'Request text is empty. Pass a positional task, --task, or stdin.'
    }
    $taskText = $taskText.Trim()

    $resolvedAddDirs = @()
    foreach ($rawDirectory in @($addDirInputs)) {
        $resolvedDirectory = Get-AbsolutePath -BasePath $workspace -Path $rawDirectory
        if (-not (Test-Path -LiteralPath $resolvedDirectory -PathType Container)) {
            Stop-Wrapper "Additional directory does not exist: $resolvedDirectory"
        }
        $resolvedAddDirs += $resolvedDirectory
    }

    $resolvedSkillsDirs = @()
    foreach ($rawDirectory in @($skillsDirInputs)) {
        $resolvedDirectory = Get-AbsolutePath -BasePath $workspace -Path $rawDirectory
        if (-not (Test-Path -LiteralPath $resolvedDirectory -PathType Container)) {
            Stop-Wrapper "Skills directory does not exist: $resolvedDirectory"
        }
        $resolvedSkillsDirs += $resolvedDirectory
    }

    $fileBlock = ''
    if (@($fileHints).Count -gt 0) {
        $fileBlock = [Environment]::NewLine + 'Priority files or media (inspect these first):'
        foreach ($rawHint in @($fileHints)) {
            $resolvedHint = Resolve-FileHint -Workspace $workspace -RawHint $rawHint
            if ($resolvedHint) {
                $existence = 'missing'
                if (Test-Path -LiteralPath $resolvedHint) {
                    $existence = 'exists'
                }
                $fileBlock += [Environment]::NewLine + "- $resolvedHint ($existence)"
            }
        }
    }
    $prompt = $taskText + $fileBlock

    if ($outputInput) {
        $outputPath = Get-AbsolutePath -BasePath $workspace -Path $outputInput
    }
    else {
        $skillDirectory = Get-AbsolutePath -BasePath $PSScriptRoot -Path '..'
        $runtimeDirectory = Join-Path $skillDirectory '.runtime'
        $outputPath = Join-Path $runtimeDirectory ((Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + '-' + $PID + '.md')
        $outputPath = [IO.Path]::GetFullPath($outputPath)
    }
    $outputParent = Split-Path -Parent $outputPath
    if (-not (Test-Path -LiteralPath $outputParent -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $outputParent -Force)
    }

    $commandPath = Resolve-KimiCommand -RequestedPath $kimiPathInput
    $kimiArguments = @()
    if ($sessionId) { $kimiArguments += @('-S', $sessionId) }
    if ($model) { $kimiArguments += @('-m', $model) }
    foreach ($directory in @($resolvedSkillsDirs)) { $kimiArguments += @('--skills-dir', $directory) }
    foreach ($directory in @($resolvedAddDirs)) { $kimiArguments += @('--add-dir', $directory) }
    $kimiArguments += @('-p', $prompt, '--output-format', 'stream-json')

    $script:TempDirectory = Join-Path ([IO.Path]::GetTempPath()) ('kimi-wrapper-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $script:TempDirectory -Force)
    $jsonPath = Join-Path $script:TempDirectory 'stdout.jsonl'
    $stderrPath = Join-Path $script:TempDirectory 'stderr.txt'
    $script:BatchLauncherPath = Join-Path $script:TempDirectory 'invoke-batch.ps1'
    $script:BatchArgumentsPath = Join-Path $script:TempDirectory 'batch-arguments.json'
    $commandExtension = [IO.Path]::GetExtension($commandPath).ToLowerInvariant()
    if ($commandExtension -eq '.cmd' -or $commandExtension -eq '.bat') {
        $batchLauncher = @'
$arguments = @(Get-Content -Raw -LiteralPath $env:KIMI_WRAPPER_ARGS | ConvertFrom-Json | ForEach-Object { [string]$_ })
& $env:KIMI_WRAPPER_BATCH @arguments
exit $LASTEXITCODE
'@
        [IO.File]::WriteAllText($script:BatchArgumentsPath, ($kimiArguments | ConvertTo-Json -Compress), [Text.Encoding]::UTF8)
        [IO.File]::WriteAllText($script:BatchLauncherPath, $batchLauncher, [Text.Encoding]::UTF8)
    }
    $events = @()
    $startInfo = New-KimiProcessStartInfo -CommandPath $commandPath -Arguments $kimiArguments -Workspace $workspace
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    $startedAt = Get-Date
    try {
        if (-not $process.Start()) {
            Stop-Wrapper "Unable to start Kimi CLI: $commandPath"
        }
        $stderrTask = $process.StandardError.ReadToEndAsync()
        while ($null -ne ($line = $process.StandardOutput.ReadLine())) {
            $line = $line.TrimEnd("`r", "`n")
            if (-not $line) {
                continue
            }
            try {
                $event = $line | ConvertFrom-Json
            }
            catch {
                [Console]::Error.WriteLine('[kimi] Ignored non-JSON output from stream-json mode')
                continue
            }
            [IO.File]::AppendAllText($jsonPath, $line + [Environment]::NewLine, [Text.Encoding]::UTF8)
            $events += $event
            Write-ProgressEvent $event
        }
        $process.WaitForExit()
        $kimiStatus = $process.ExitCode
        $script:CapturedStderr = $stderrTask.GetAwaiter().GetResult()
        [IO.File]::WriteAllText($stderrPath, $script:CapturedStderr, [Text.Encoding]::UTF8)
    }
    finally {
        $process.Dispose()
    }
    $elapsed = [math]::Max(0, [int]((Get-Date) - $startedAt).TotalSeconds)
    if ($kimiStatus -ne 0) {
        switch ($kimiStatus) {
            3 { $failureReason = 'Kimi goal blocked' }
            6 { $failureReason = 'Kimi goal paused' }
            default { $failureReason = 'Kimi command failed' }
        }
        Stop-Wrapper "$failureReason (exit $kimiStatus)" $kimiStatus
    }

    if ($events.Count -eq 0 -or -not (Test-Path -LiteralPath $jsonPath)) {
        Stop-Wrapper 'Kimi returned no JSONL messages. Check kimi doctor and local configuration.'
    }

    $capturedSessionId = ''
    foreach ($event in $events) {
        if ((Get-PropertyValue $event 'role') -eq 'meta' -and (Get-PropertyValue $event 'type') -eq 'session.resume_hint') {
            $candidate = Get-PropertyValue $event 'session_id'
            if ($candidate) { $capturedSessionId = [string]$candidate }
        }
    }
    if (-not $capturedSessionId -and $sessionId) {
        $capturedSessionId = $sessionId
    }

    $summaryText = ''
    foreach ($event in $events) {
        if ((Get-PropertyValue $event 'role') -eq 'assistant') {
            $candidateText = Get-ContentText $event
            if ($candidateText) {
                $summaryText = $candidateText
            }
        }
    }
    if (-not $summaryText) {
        Stop-Wrapper 'Kimi returned no final assistant message.'
    }

    $toolNames = @()
    foreach ($event in $events) {
        if ((Get-PropertyValue $event 'role') -ne 'assistant') { continue }
        $toolCalls = Get-PropertyValue $event 'tool_calls'
        foreach ($toolCall in @($toolCalls)) {
            if ($null -ne $toolCall) {
                $toolNames += Get-ToolName $toolCall
            }
        }
    }
    $toolCount = @($toolNames).Count
    $markdown = "## Summary$([Environment]::NewLine)$([Environment]::NewLine)$summaryText$([Environment]::NewLine)$([Environment]::NewLine)"
    if ($toolCount -gt 0) {
        $markdown += "## Tools used$([Environment]::NewLine)$([Environment]::NewLine)"
        foreach ($group in ($toolNames | Group-Object)) {
            $markdown += "- ``$($group.Name)`` ×$($group.Count)$([Environment]::NewLine)"
        }
        $markdown += [Environment]::NewLine
    }
    $markdown += "---$([Environment]::NewLine)elapsed ${elapsed}s · $toolCount tools$([Environment]::NewLine)"
    [IO.File]::WriteAllText($outputPath, $markdown, [Text.Encoding]::UTF8)

    if ($capturedSessionId) { Write-Output "session_id=$capturedSessionId" }
    Write-Output "output_path=$outputPath"
    Write-Output "elapsed=${elapsed}s"
    $script:ExitCode = 0
}
catch {
    $code = 1
    if ($_.Exception.Data.Contains('ExitCode')) {
        $code = [int]$_.Exception.Data['ExitCode']
    }
    $message = Redact-Diagnostic $_.Exception.Message
    [Console]::Error.WriteLine("[ERROR] $message")
    if ($script:CapturedStderr) {
        $diagnostic = Redact-Diagnostic $script:CapturedStderr
        $diagnosticLines = $diagnostic -split "`r?`n"
        foreach ($line in @($diagnosticLines | Select-Object -Last 40)) {
            if ($line) { [Console]::Error.WriteLine($line) }
        }
    }
    $script:ExitCode = $code
}
finally {
    if ($script:TempDirectory -and (Test-Path -LiteralPath $script:TempDirectory)) {
        Remove-Item -LiteralPath $script:TempDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
}

exit $script:ExitCode
