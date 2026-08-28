$ErrorActionPreference = 'Stop'

$script:Passed = 0
$script:Failed = 0
$script:PowerShellExe = $null
$script:TestRoot = $null
$script:WrapperTempBefore = @()
$script:WrapperPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/ask_kimi.ps1'

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Contains {
    param(
        [string]$Text,
        [string]$Expected,
        [string]$Message = ''
    )

    $failureMessage = $Message
    if (-not $failureMessage) {
        $failureMessage = "Expected text to contain '$Expected'. Actual: $Text"
    }
    Assert-True ($Text.IndexOf($Expected, [StringComparison]::Ordinal) -ge 0) $failureMessage
}

function Assert-NotContains {
    param(
        [string]$Text,
        [string]$Unexpected,
        [string]$Message = ''
    )

    $failureMessage = $Message
    if (-not $failureMessage) {
        $failureMessage = "Expected text not to contain '$Unexpected'. Actual: $Text"
    }
    Assert-True ($Text.IndexOf($Unexpected, [StringComparison]::Ordinal) -lt 0) $failureMessage
}

function Find-PowerShell {
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        return (Join-Path $PSHOME 'powershell.exe')
    }
    $pwsh = Get-Command 'pwsh' -ErrorAction SilentlyContinue
    if ($pwsh) {
        return $pwsh.Source
    }

    $powershell = Get-Command 'powershell' -ErrorAction SilentlyContinue
    if ($powershell) {
        return $powershell.Source
    }

    throw 'Neither pwsh nor powershell is available.'
}

function Write-TestFile {
    param(
        [string]$Path,
        [string]$Content
    )

    $parent = Split-Path -Parent $Path
    if ($parent) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Set-Content -LiteralPath $Path -Value $Content -Encoding UTF8
}

function Initialize-FakeKimi {
    $fakeDirectory = Join-Path $script:TestRoot 'fake kimi cli'
    New-Item -ItemType Directory -Path $fakeDirectory -Force | Out-Null

    $fakeCliPath = Join-Path $fakeDirectory 'fake kimi.ps1'
    $batchCliPath = Join-Path $fakeDirectory 'fake kimi.cmd'
    $capturePath = Join-Path $script:TestRoot 'captured-cli.json'

    $fakeCli = @'
param(
    [string]$S,
    [string]$m,
    [string]$p,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CliArgs
)

$capturedArgs = @()
if ($S) { $capturedArgs += @('-S', $S) }
if ($m) { $capturedArgs += @('-m', $m) }
if ($p) { $capturedArgs += @('-p', $p) }
$capturedArgs += @($CliArgs)
$capture = [ordered]@{
    cwd = (Get-Location).Path
    raw_args = @($capturedArgs)
}
$capture | ConvertTo-Json -Compress | Set-Content -LiteralPath $env:FAKE_CLI_CAPTURE -Encoding UTF8

switch ($env:FAKE_CLI_MODE) {
    'no-json' {
        'not-json-output'
    }
    'no-assistant' {
        @{ role = 'meta'; type = 'session.resume_hint'; session_id = 'session-without-assistant' } | ConvertTo-Json -Compress
    }
    'success-no-resume' {
        @{ role = 'assistant'; content = 'Follow-up completed.'; tool_calls = @() } | ConvertTo-Json -Compress
    }
    default {
        'progress-not-json'
        @{ role = 'meta'; type = 'session.resume_hint'; session_id = 'session-test-123' } | ConvertTo-Json -Compress
        @{ role = 'assistant'; content = @(@{ type = 'text'; text = 'Implemented the requested Windows behavior.' }); tool_calls = @(@{ function = @{ name = 'Read' } }, @{ name = 'Edit' }, @{ function = @{ name = 'Read' } }) } | ConvertTo-Json -Compress -Depth 8
    }
}

if ($env:FAKE_CLI_EXIT -and $env:FAKE_CLI_EXIT -ne '0') {
    'Bearer secret-token sk-abcdefghijklmnopqrstuvwxyz api_key=super-secret access_token=another-secret secret=last-secret' | Out-Host
    [Console]::Error.WriteLine('Bearer secret-token sk-abcdefghijklmnopqrstuvwxyz api_key=super-secret access_token=another-secret secret=last-secret')
    exit ([int]$env:FAKE_CLI_EXIT)
}
'@
    Write-TestFile -Path $fakeCliPath -Content $fakeCli
    $batchCli = @"
@echo off
"$script:PowerShellExe" -NoProfile -ExecutionPolicy Bypass -File "$fakeCliPath"
exit /b %ERRORLEVEL%
"@
    Write-TestFile -Path $batchCliPath -Content $batchCli
    $env:FAKE_CLI_CAPTURE = $capturePath

    return [pscustomobject]@{
        Path = $fakeCliPath
        BatchPath = $batchCliPath
        CapturePath = $capturePath
    }
}

function Invoke-Wrapper {
    param(
        [string[]]$Arguments,
        [string]$Mode = 'success',
        [int]$FakeExit = 0
    )

    $oldMode = $env:FAKE_CLI_MODE
    $oldExit = $env:FAKE_CLI_EXIT
    $oldErrorAction = $ErrorActionPreference
    try {
        $env:FAKE_CLI_MODE = $Mode
        $env:FAKE_CLI_EXIT = [string]$FakeExit
        $ErrorActionPreference = 'Continue'
        $output = @(& $script:PowerShellExe -NoProfile -ExecutionPolicy Bypass -File $script:WrapperPath @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
        return [pscustomobject]@{
            ExitCode = $exitCode
            Output = (($output | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine)
        }
    }
    finally {
        $ErrorActionPreference = $oldErrorAction
        if ($null -eq $oldMode) { Remove-Item Env:FAKE_CLI_MODE -ErrorAction SilentlyContinue } else { $env:FAKE_CLI_MODE = $oldMode }
        if ($null -eq $oldExit) { Remove-Item Env:FAKE_CLI_EXIT -ErrorAction SilentlyContinue } else { $env:FAKE_CLI_EXIT = $oldExit }
    }
}

function Read-OutputPath {
    param([string]$Text)

    $match = [regex]::Match($Text, '(?m)^output_path=(.+)$')
    Assert-True $match.Success "Wrapper did not print output_path. Actual: $Text"
    return $match.Groups[1].Value.Trim()
}

function Test-HelpDoesNotRequireKimi {
    $result = Invoke-Wrapper -Arguments @('-Help', '-KimiPath', (Join-Path $script:TestRoot 'does-not-exist.exe'))
    Assert-True ($result.ExitCode -eq 0) "--help should succeed without Kimi CLI. Exit: $($result.ExitCode), output: $($result.Output)"
    Assert-Contains $result.Output 'Usage:'
}

function Test-SuccessCapturesProtocolAndPaths {
    $fake = Initialize-FakeKimi
    $workspace = Join-Path $script:TestRoot 'workspace with spaces'
    $source = Join-Path $workspace 'src with spaces/entry.ts'
    $skills = Join-Path $script:TestRoot 'skills directory'
    $additional = Join-Path $script:TestRoot 'additional directory'
    $output = Join-Path $workspace 'handoff.md'
    New-Item -ItemType Directory -Path (Split-Path -Parent $source), $skills, $additional -Force | Out-Null
    Write-TestFile -Path $source -Content 'export const value = 1;'

    $result = Invoke-Wrapper -Arguments @(
        '-Task', 'Implement the requested Windows behavior',
        '-Workspace', $workspace,
        '-File', "$source`:42",
        '-Session', 'resume-123',
        '-Model', 'kimi-code/test',
        '-SkillsDir', $skills,
        '-AddDir', $additional,
        '-KimiPath', $fake.Path,
        '-Output', $output
    )
    Assert-True ($result.ExitCode -eq 0) "Successful fake Kimi run failed. Exit: $($result.ExitCode), output: $($result.Output)"
    Assert-Contains $result.Output 'session_id=session-test-123'
    Assert-Contains $result.Output 'elapsed='
    $actualOutput = Read-OutputPath $result.Output
    Assert-True (([IO.Path]::GetFullPath($actualOutput)) -eq ([IO.Path]::GetFullPath($output))) "Unexpected output path: $actualOutput"
    Assert-True (Test-Path -LiteralPath $actualOutput) 'Expected Markdown handoff was not created.'
    $markdown = Get-Content -Raw -LiteralPath $actualOutput
    Assert-Contains $markdown '## Summary'
    Assert-Contains $markdown 'Implemented the requested Windows behavior.'
    Assert-Contains $markdown '## Tools used'
    Assert-Contains $markdown '- `Edit` ×1'
    Assert-Contains $markdown '- `Read` ×2'
    Assert-Contains $markdown 'tools'
    Assert-Contains $result.Output '[kimi] tool: Read'

    $capture = Get-Content -Raw -LiteralPath $fake.CapturePath | ConvertFrom-Json
    Assert-True ($capture.cwd -eq ([IO.Path]::GetFullPath($workspace))) "CLI cwd was not workspace: $($capture.cwd)"
    $rawArgs = (@($capture.raw_args) -join ' | ')
    Assert-Contains $rawArgs '-S | resume-123'
    Assert-Contains $rawArgs '-m | kimi-code/test'
    Assert-Contains $rawArgs '--skills-dir'
    Assert-Contains $rawArgs $skills
    Assert-Contains $rawArgs '--add-dir'
    Assert-Contains $rawArgs $additional
    Assert-Contains $rawArgs '--output-format | stream-json'
    Assert-Contains $rawArgs '-p'
    Assert-Contains $rawArgs ([IO.Path]::GetFullPath($source)) 'Resolved file hint was not included in the prompt.'
    Assert-Contains $rawArgs '(exists)' 'File existence marker was not included in the prompt.'
}

function Test-ResumeFallbackUsesInputSession {
    $fake = Initialize-FakeKimi
    $result = Invoke-Wrapper -Mode 'success-no-resume' -Arguments @('-Task', 'Continue the task', '-Session', 'resume-fallback', '-KimiPath', $fake.Path)
    Assert-True ($result.ExitCode -eq 0) "Resume fallback failed. Exit: $($result.ExitCode), output: $($result.Output)"
    Assert-Contains $result.Output 'session_id=resume-fallback'
}

function Test-BatchCliPathUsesWindowsLauncher {
    $fake = Initialize-FakeKimi
    $result = Invoke-Wrapper -Arguments @('-Task', 'Run through a batch CLI', '-KimiPath', $fake.BatchPath)
    Assert-True ($result.ExitCode -eq 0) "Batch CLI invocation failed. Exit: $($result.ExitCode), output: $($result.Output)"
    Assert-Contains $result.Output 'session_id=session-test-123'
}

function Test-NonZeroExitPreservesExitCodeAndRedacts {
    foreach ($exitCode in @(3, 6, 9)) {
        $fake = Initialize-FakeKimi
        $result = Invoke-Wrapper -Mode 'no-json' -FakeExit $exitCode -Arguments @('-Task', 'Run failure case', '-KimiPath', $fake.Path)
        Assert-True ($result.ExitCode -eq $exitCode) "Expected exit $exitCode, got $($result.ExitCode). Output: $($result.Output)"
        if ($exitCode -eq 3) { Assert-Contains $result.Output 'blocked' }
        if ($exitCode -eq 6) { Assert-Contains $result.Output 'paused' }
        Assert-Contains $result.Output '[REDACTED]'
        Assert-NotContains $result.Output 'secret-token'
        Assert-NotContains $result.Output 'super-secret'
    }
}

function Test-InvalidInputsFailClearly {
    $fake = Initialize-FakeKimi
    $empty = Invoke-Wrapper -Arguments @('-Task', '   ', '-KimiPath', $fake.Path)
    Assert-True ($empty.ExitCode -ne 0) 'An empty task must fail.'
    Assert-Contains $empty.Output 'Request text is empty'

    $missingWorkspace = Invoke-Wrapper -Arguments @('-Task', 'Run task', '-Workspace', (Join-Path $script:TestRoot 'missing workspace'), '-KimiPath', $fake.Path)
    Assert-True ($missingWorkspace.ExitCode -ne 0) 'A missing workspace must fail.'
    Assert-Contains $missingWorkspace.Output 'Workspace does not exist'

    $missingAdditional = Invoke-Wrapper -Arguments @('-Task', 'Run task', '-AddDir', (Join-Path $script:TestRoot 'missing additional'), '-KimiPath', $fake.Path)
    Assert-True ($missingAdditional.ExitCode -ne 0) 'A missing additional directory must fail.'
    Assert-Contains $missingAdditional.Output 'Additional directory does not exist'
}

function Test-InvalidProtocolFailsWithoutOverwritingOutput {
    $fake = Initialize-FakeKimi
    $workspace = Join-Path $script:TestRoot 'invalid protocol workspace'
    New-Item -ItemType Directory -Path $workspace -Force | Out-Null
    $output = Join-Path $workspace 'existing.md'
    Write-TestFile -Path $output -Content 'keep this output'

    $noJson = Invoke-Wrapper -Mode 'no-json' -Arguments @('-Task', 'Run invalid JSON case', '-Workspace', $workspace, '-KimiPath', $fake.Path, '-Output', $output)
    Assert-True ($noJson.ExitCode -ne 0) 'A stream without JSONL must fail.'
    Assert-Contains $noJson.Output 'no JSONL'
    Assert-True ((Get-Content -Raw -LiteralPath $output).Trim() -eq 'keep this output') 'Invalid JSONL overwrote the existing output.'

    $noAssistant = Invoke-Wrapper -Mode 'no-assistant' -Arguments @('-Task', 'Run missing assistant case', '-Workspace', $workspace, '-KimiPath', $fake.Path, '-Output', $output)
    Assert-True ($noAssistant.ExitCode -ne 0) 'A stream without final assistant content must fail.'
    Assert-Contains $noAssistant.Output 'final assistant'
    Assert-True ((Get-Content -Raw -LiteralPath $output).Trim() -eq 'keep this output') 'Missing assistant content overwrote the existing output.'
}

function Test-WrapperTempFilesAreCleaned {
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $after = @(Get-ChildItem -LiteralPath $tempRoot -Directory -Filter 'kimi-wrapper-*' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $script:TestRoot -and -not $_.Name.StartsWith('kimi-wrapper-tests-') } |
        Select-Object -ExpandProperty FullName)
    $newDirectories = @($after | Where-Object { -not $script:WrapperTempBefore.Contains($_) })
    Assert-True ($newDirectories.Count -eq 0) "Wrapper left new temporary directories: $($newDirectories -join ', ')"
}

function Invoke-Test {
    param(
        [string]$Name,
        [scriptblock]$Body
    )

    try {
        & $Body
        $script:Passed++
        Write-Host "PASS $Name"
    }
    catch {
        $script:Failed++
        Write-Host "FAIL $Name`n$($_.Exception.Message)"
    }
}

try {
    $script:PowerShellExe = Find-PowerShell
    $script:TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('kimi-wrapper-tests-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:TestRoot -Force | Out-Null
    $script:WrapperTempBefore = @(Get-ChildItem -LiteralPath ([IO.Path]::GetFullPath([IO.Path]::GetTempPath())) -Directory -Filter 'kimi-wrapper-*' -ErrorAction SilentlyContinue |
        Where-Object { -not $_.Name.StartsWith('kimi-wrapper-tests-') } |
        Select-Object -ExpandProperty FullName)

    Invoke-Test 'help does not require kimi' ${function:Test-HelpDoesNotRequireKimi}
    Invoke-Test 'success captures protocol and paths' ${function:Test-SuccessCapturesProtocolAndPaths}
    Invoke-Test 'resume fallback uses input session' ${function:Test-ResumeFallbackUsesInputSession}
    Invoke-Test 'batch CLI path uses Windows launcher' ${function:Test-BatchCliPathUsesWindowsLauncher}
    Invoke-Test 'non-zero exit preserves code and redacts secrets' ${function:Test-NonZeroExitPreservesExitCodeAndRedacts}
    Invoke-Test 'invalid inputs fail clearly' ${function:Test-InvalidInputsFailClearly}
    Invoke-Test 'invalid protocol does not overwrite output' ${function:Test-InvalidProtocolFailsWithoutOverwritingOutput}
    Invoke-Test 'temporary directories are cleaned' ${function:Test-WrapperTempFilesAreCleaned}
}
finally {
    if ($script:TestRoot -and (Test-Path -LiteralPath $script:TestRoot)) {
        Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Tests: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) {
    exit 1
}
