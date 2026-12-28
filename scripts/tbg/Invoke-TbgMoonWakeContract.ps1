#!/usr/bin/env pwsh
# TBG adapter for upstream MoonWake contracts and skills.
# Reads the MoonWake checkout only; writes adapter state and output under the TBG repo.
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Action = 'list',
    [Parameter(Position = 1)][string]$Name = '',
    [string]$MoonWakeRoot = '',
    [string]$ParentId = '',
    [string]$Receipt = '',
    [string]$State = '',
    [string]$Workspace = '',
    [string]$InputJson = '',
    [string]$OutputPath = '',
    [string]$Context = '',
    [string]$Decision = '',
    [string]$Reason = '',
    [string]$Evidence = '',
    [string]$NextAction = '',
    [string]$Delivery = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:WroteOutput = $false

function Stop-Adapter([string]$Code, [string]$Message, [int]$ExitCode = 2) {
    [Console]::Error.WriteLine("MOONWAKE_ADAPTER_BLOCKED: $Code - $Message")
    exit $ExitCode
}

function Write-AdaptersResult([string]$Text) {
    $trimmed = $Text.TrimEnd("`r", "`n")
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $target = $OutputPath
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $RepoRoot $target }
        $dir = Split-Path -Parent $target
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($target, $trimmed + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    Write-Output $trimmed
    $script:WroteOutput = $true
}

function Resolve-MoonWakeRoot {
    $candidates = [System.Collections.Generic.List[object]]::new()
    if (-not [string]::IsNullOrWhiteSpace($MoonWakeRoot)) { $candidates.Add([pscustomobject]@{ Path = $MoonWakeRoot; Strict = $true }) }
    if (-not [string]::IsNullOrWhiteSpace($env:MOONWAKE_ROOT)) { $candidates.Add([pscustomobject]@{ Path = $env:MOONWAKE_ROOT; Strict = $true }) }
    $candidates.Add([pscustomobject]@{ Path = (Join-Path (Split-Path -Parent $RepoRoot) 'MoonWake'); Strict = $false })
    $candidates.Add([pscustomobject]@{ Path = (Join-Path $RepoRoot '..\..\MoonWake'); Strict = $false })
    $checked = @()
    foreach ($candidate in $candidates) {
        $raw = [string]$candidate.Path
        $checked += $raw
        if (-not (Test-Path -LiteralPath $raw -PathType Container)) {
            if ($candidate.Strict) { Stop-Adapter 'MOONWAKE_ROOT_NOT_FOUND' "Explicit MoonWake root does not exist: $raw" }
            continue
        }
        $full = (Resolve-Path -LiteralPath $raw).Path
        $ok = (Test-Path -LiteralPath (Join-Path $full 'harness\contracts\operator-contracts.v1.json') -PathType Leaf) -and
              (Test-Path -LiteralPath (Join-Path $full 'scripts\operator_contract_foundry.py') -PathType Leaf) -and
              (Test-Path -LiteralPath (Join-Path $full 'scripts\twelfth_gear_entrypoint.cjs') -PathType Leaf) -and
              (Test-Path -LiteralPath (Join-Path $full 'skills') -PathType Container)
        if ($ok) { return $full }
        if ($candidate.Strict) { Stop-Adapter 'MOONWAKE_ROOT_NOT_FOUND' "Directory is not a MoonWake checkout (missing required paths): $full" }
    }
    Stop-Adapter 'MOONWAKE_ROOT_NOT_FOUND' ("No MoonWake checkout found. Set MOONWAKE_ROOT or pass -MoonWakeRoot. Checked: " + ($checked -join '; '))
}

function Get-ToolPath([string]$Tool) {
    $cmd = Get-Command $Tool -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { Stop-Adapter 'TOOL_NOT_FOUND' "Required tool '$Tool' was not found on PATH." }
    return $cmd.Source
}

function Invoke-External {
    param([string]$Exe, [string[]]$Arguments, [string]$Cwd, [string]$StdinText = $null)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Exe
    foreach ($arg in $Arguments) { $psi.ArgumentList.Add([string]$arg) }
    $psi.WorkingDirectory = $Cwd
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    [void]$proc.Start()
    if ($null -ne $StdinText) { $proc.StandardInput.Write($StdinText) }
    $proc.StandardInput.Close()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; StdOut = $stdout; StdErr = $stderr }
}

function Get-SafeSegment([string]$Value) {
    $safe = ($Value -replace '[^A-Za-z0-9._-]', '_').Trim('_')
    if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'run' }
    return $safe
}

function Resolve-RepoPath([string]$PathValue, [string]$Base) {
    if ([IO.Path]::IsPathRooted($PathValue)) { return [IO.Path]::GetFullPath($PathValue) }
    return [IO.Path]::GetFullPath((Join-Path $Base $PathValue))
}

function Get-ClosersStatePath([string]$Explicit) {
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) { return Resolve-RepoPath $Explicit $RepoRoot }
    return Join-Path $RepoRoot 'artifacts/latest/closers/run.json'
}

function Get-ContextText([string]$Inline, [string]$JsonValue) {
    if (-not [string]::IsNullOrWhiteSpace($Inline)) { return $Inline.Trim() }
    if (-not [string]::IsNullOrWhiteSpace($JsonValue)) {
        $value = $JsonValue.Trim()
        if ($value.StartsWith('@')) { $value = $value.Substring(1) }
        if ((Test-Path -LiteralPath $value -PathType Leaf)) { return (Get-Content -LiteralPath $value -Raw -Encoding UTF8).Trim() }
        return $value
    }
    return ''
}

function Get-FoundryPath([string]$Root) {
    $foundry = Join-Path $Root 'scripts\operator_contract_foundry.py'
    if (-not (Test-Path -LiteralPath $foundry -PathType Leaf)) { Stop-Adapter 'FOUNDRY_SCRIPT_MISSING' "Missing $foundry" }
    return $foundry
}

function Get-StatePath([string]$Root, [string]$Contract, [string]$Parent, [string]$Explicit) {
    if ([string]::IsNullOrWhiteSpace($Contract)) { Stop-Adapter 'MISSING_CONTRACT' 'A contract id is required as the second argument.' }
    if ([string]::IsNullOrWhiteSpace($Parent)) { Stop-Adapter 'MISSING_PARENT_ID' '-ParentId is required for start, advance, and status.' }
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) { return Resolve-RepoPath $Explicit $RepoRoot }
    return Join-Path $RepoRoot ("artifacts/latest/moonwake-contracts/{0}/{1}.state.json" -f (Get-SafeSegment $Contract), (Get-SafeSegment $Parent))
}

function Write-ExternalResult($Result) {
    $text = [string]$Result.StdOut
    if ($text.Length -gt 0) { Write-Output $text.TrimEnd("`r", "`n") }
    $err = [string]$Result.StdErr
    if ($err.Length -gt 0) { [Console]::Error.WriteLine($err.TrimEnd("`r", "`n")) }
    exit ([int]$Result.ExitCode)
}

function Get-Usage {
    @(
        'Invoke-MoonWakeContract.cmd - TBG adapter for upstream MoonWake contracts and skills',
        '',
        'Usage:',
        '  Invoke-MoonWakeContract.cmd help',
        '  Invoke-MoonWakeContract.cmd list',
        '  Invoke-MoonWakeContract.cmd skill <name>',
        '  Invoke-MoonWakeContract.cmd resolve <contract>',
        '  Invoke-MoonWakeContract.cmd start <contract> -ParentId <id> [-State <path>]',
        '  Invoke-MoonWakeContract.cmd advance <contract> -ParentId <id> -Receipt <path> [-State <path>] [-Workspace <path>]',
        '  Invoke-MoonWakeContract.cmd status <contract> -ParentId <id> [-State <path>]',
        '  Invoke-MoonWakeContract.cmd gear validate | gear route [-InputJson <json-or-file>]',
        '  Invoke-MoonWakeContract.cmd closers preflight -Context <text> | -InputJson <text-or-file>',
        '  Invoke-MoonWakeContract.cmd closers start -Context <text> [-State <path>] [-Delivery mainline|review-only] [-Workspace <path>]',
        '  Invoke-MoonWakeContract.cmd closers record -Receipt <path> [-State <path>]',
        '  Invoke-MoonWakeContract.cmd closers current [-State <path>]',
        '  Invoke-MoonWakeContract.cmd closers review -Decision iterate|converged|partial -Reason <text> -Evidence <text> [-NextAction <text>] [-State <path>]',
        '  Invoke-MoonWakeContract.cmd closers closeout [-State <path>]',
        '',
        'Options: -MoonWakeRoot <path> (or MOONWAKE_ROOT), -OutputPath <path>, -InputJson <json-or-file>',
        'Exit codes: 0 success, 1 upstream command failed, 2 adapter gate (MOONWAKE_ADAPTER_BLOCKED)'
    ) -join "`n"
}

$actionKey = $Action.Trim().ToLowerInvariant()

if ($actionKey -eq 'help' -or $actionKey -eq '-h' -or $actionKey -eq '--help') {
    Write-AdaptersResult (Get-Usage)
    exit 0
}

$upstream = Resolve-MoonWakeRoot
$mwCommit = ''
$git = Get-Command git -ErrorAction SilentlyContinue
if ($null -ne $git) {
    $gitResult = Invoke-External -Exe $git.Source -Arguments @('-C', $upstream, 'rev-parse', 'HEAD') -Cwd $RepoRoot
    if ($gitResult.ExitCode -eq 0) { $mwCommit = $gitResult.StdOut.Trim() }
}

switch ($actionKey) {
    'list' {
        $registryPath = Join-Path $upstream 'harness\contracts\operator-contracts.v1.json'
        $registry = Get-Content -LiteralPath $registryPath -Raw | ConvertFrom-Json
        $contracts = @($registry.contracts | ForEach-Object {
            [ordered]@{
                id       = [string]$_.id
                owner    = [string]$_.owner
                version  = [string]$_.version
                purpose  = [string]$_.purpose
                stages   = @($_.stages | ForEach-Object { if ($_ -is [string]) { $_ } else { [string]$_.id } })
                upstream = 'MoonWake'
            }
        })
        $skills = @(Get-ChildItem -LiteralPath (Join-Path $upstream 'skills') -Directory | Sort-Object Name | ForEach-Object {
            $skillFile = Join-Path $_.FullName 'SKILL.md'
            if (Test-Path -LiteralPath $skillFile -PathType Leaf) {
                [ordered]@{
                    name   = $_.Name
                    path   = ('skills/{0}/SKILL.md' -f $_.Name)
                    sha256 = (Get-FileHash -LiteralPath $skillFile -Algorithm SHA256).Hash.ToLowerInvariant()
                }
            }
        })
        $payload = [ordered]@{
            schema        = 'tbg.moonwake-adapter.list.v1'
            moonWakeRoot  = $upstream
            moonWakeCommit = $mwCommit
            contracts     = $contracts
            skills        = $skills
            readOnly      = $true
        }
        Write-AdaptersResult ($payload | ConvertTo-Json -Depth 8)
        exit 0
    }
    'skill' {
        $skillName = $Name.Trim()
        if ($skillName -notmatch '^[a-z0-9][a-z0-9-]*$') { Stop-Adapter 'INVALID_SKILL_NAME' "Skill name must be lowercase letters, digits, or hyphen: '$skillName'" }
        $skillFile = Join-Path $upstream ("skills/{0}/SKILL.md" -f $skillName)
        if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) {
            $available = @(Get-ChildItem -LiteralPath (Join-Path $upstream 'skills') -Directory | ForEach-Object { $_.Name }) -join ', '
            Stop-Adapter 'SKILL_NOT_FOUND' ("Skill '$skillName' has no skills/{0}/SKILL.md in MoonWake. Available: {1}" -f $skillName, $available)
        }
        $payload = [ordered]@{
            schema        = 'tbg.moonwake-adapter.skill.v1'
            skill         = $skillName
            path          = ('skills/{0}/SKILL.md' -f $skillName)
            absolutePath  = $skillFile
            sha256        = (Get-FileHash -LiteralPath $skillFile -Algorithm SHA256).Hash.ToLowerInvariant()
            moonWakeRoot  = $upstream
            moonWakeCommit = $mwCommit
            canonical     = $true
            note          = 'Read the canonical file at absolutePath before following the skill; TBG keeps no copied body.'
        }
        Write-AdaptersResult ($payload | ConvertTo-Json -Depth 6)
        exit 0
    }
    'resolve' {
        if ([string]::IsNullOrWhiteSpace($Name)) { Stop-Adapter 'MISSING_CONTRACT' 'A contract id is required: resolve <contract>.' }
        $python = Get-ToolPath 'python'
        $result = Invoke-External -Exe $python -Arguments @((Get-FoundryPath $upstream), 'resolve', '--contract', $Name, '--root', $upstream) -Cwd $RepoRoot
        Write-ExternalResult $result
    }
    'start' {
        $statePath = Get-StatePath $upstream $Name $ParentId $State
        if (Test-Path -LiteralPath $statePath) { Stop-Adapter 'STATE_ALREADY_EXISTS' "State file already exists (start needs a fresh state): $statePath" }
        $stateDir = Split-Path -Parent $statePath
        if ($stateDir -and -not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Force -Path $stateDir | Out-Null }
        $python = Get-ToolPath 'python'
        $result = Invoke-External -Exe $python -Arguments @((Get-FoundryPath $upstream), 'start', '--contract', $Name, '--state', $statePath, '--parent-id', $ParentId, '--root', $upstream) -Cwd $RepoRoot
        Write-ExternalResult $result
    }
    'advance' {
        $statePath = Get-StatePath $upstream $Name $ParentId $State
        if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
        if ([string]::IsNullOrWhiteSpace($Receipt)) { Stop-Adapter 'MISSING_RECEIPT' '-Receipt <path> is required for advance.' }
        $receiptPath = Resolve-RepoPath $Receipt $RepoRoot
        if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) { Stop-Adapter 'RECEIPT_NOT_FOUND' "Receipt file not found: $receiptPath" }
        $workspacePath = if ([string]::IsNullOrWhiteSpace($Workspace)) { $RepoRoot } else { Resolve-RepoPath $Workspace $RepoRoot }
        if (-not (Test-Path -LiteralPath $workspacePath -PathType Container)) { Stop-Adapter 'WORKSPACE_NOT_FOUND' "Workspace directory not found: $workspacePath" }
        $python = Get-ToolPath 'python'
        $result = Invoke-External -Exe $python -Arguments @((Get-FoundryPath $upstream), 'advance', '--contract', $Name, '--state', $statePath, '--receipt', $receiptPath, '--workspace', $workspacePath, '--root', $upstream) -Cwd $RepoRoot
        Write-ExternalResult $result
    }
    'status' {
        $statePath = Get-StatePath $upstream $Name $ParentId $State
        if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
        $python = Get-ToolPath 'python'
        $result = Invoke-External -Exe $python -Arguments @((Get-FoundryPath $upstream), 'status', '--contract', $Name, '--state', $statePath, '--root', $upstream) -Cwd $RepoRoot
        Write-ExternalResult $result
    }
    'gear' {
        $sub = $Name.Trim().ToLowerInvariant()
        if ($sub -notin @('validate', 'route', 'run', 'terminal')) { Stop-Adapter 'INVALID_GEAR_COMMAND' "gear needs one of validate, route, run, terminal; got '$sub'." }
        $entry = Join-Path $upstream 'scripts\twelfth_gear_entrypoint.cjs'
        if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) { Stop-Adapter 'GEAR_ENTRYPOINT_MISSING' "Missing $entry" }
        $node = Get-ToolPath 'node'
        $stdinText = $null
        if ($sub -in @('route', 'run', 'terminal')) {
            if (-not [string]::IsNullOrWhiteSpace($InputJson)) {
                $value = $InputJson.Trim()
                if ($value.StartsWith('@')) { $value = $value.Substring(1) }
                if ($value -notmatch '^\s*[\{\[]') {
                    $candidate = Resolve-RepoPath $value $RepoRoot
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $value = Get-Content -LiteralPath $candidate -Raw } else { Stop-Adapter 'INVALID_INPUT_JSON' "InputJson is neither JSON text nor an existing file: $InputJson" }
                }
                $stdinText = $value
            }
            else {
                $stdinText = [Console]::In.ReadToEnd()
                if ([string]::IsNullOrWhiteSpace($stdinText)) { Stop-Adapter 'MISSING_INPUT_JSON' "gear $sub needs JSON input through -InputJson or stdin." }
            }
        }
        $nodeResult = Invoke-External -Exe $node -Arguments @($entry, $sub) -Cwd $upstream -StdinText $stdinText
        Write-ExternalResult $nodeResult
    }
    'closers' {
        $sub = $Name.Trim().ToLowerInvariant()
        if ($sub -notin @('preflight', 'start', 'record', 'current', 'review', 'closeout')) { Stop-Adapter 'INVALID_CLOSERS_COMMAND' "closers needs one of preflight, start, record, current, review, closeout; got '$sub'." }
        $cli = Join-Path $upstream 'scripts\prompt_group_cli.py'
        $walk = Join-Path $upstream 'scripts\prompt_group_walk.py'
        foreach ($required in @($cli, $walk)) { if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { Stop-Adapter 'CLOSERS_SCRIPT_MISSING' "Missing $required" } }
        $statePath = Get-ClosersStatePath $State
        $python = Get-ToolPath 'python'
        switch ($sub) {
            'preflight' {
                $contextText = Get-ContextText $Context $InputJson
                if ([string]::IsNullOrWhiteSpace($contextText)) { Stop-Adapter 'MISSING_CONTEXT' '-Context or -InputJson text is required for closers preflight.' }
                $result = Invoke-External -Exe $python -Arguments @($cli, 'preflight', $contextText) -Cwd $upstream
                Write-ExternalResult $result
            }
            'start' {
                if (Test-Path -LiteralPath $statePath) { Stop-Adapter 'STATE_ALREADY_EXISTS' "State file already exists (start needs a fresh state): $statePath" }
                $contextText = Get-ContextText $Context $InputJson
                if ([string]::IsNullOrWhiteSpace($contextText)) { Stop-Adapter 'MISSING_CONTEXT' '-Context or -InputJson text is required for closers start.' }
                $walkArgs = @($walk, 'start', '--group', 'the-closers', '--state', $statePath, '--context', $contextText)
                if (-not [string]::IsNullOrWhiteSpace($Delivery)) {
                    if ($Delivery -notin @('mainline', 'review-only')) { Stop-Adapter 'INVALID_DELIVERY' "-Delivery must be mainline or review-only; got '$Delivery'." }
                    $walkArgs += @('--delivery', $Delivery)
                }
                if (-not [string]::IsNullOrWhiteSpace($Workspace)) { $walkArgs += @('--target-repo', (Resolve-RepoPath $Workspace $RepoRoot)) }
                $stateDir = Split-Path -Parent $statePath
                if ($stateDir -and -not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Force -Path $stateDir | Out-Null }
                $result = Invoke-External -Exe $python -Arguments $walkArgs -Cwd $upstream
                Write-ExternalResult $result
            }
            'record' {
                if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
                if ([string]::IsNullOrWhiteSpace($Receipt)) { Stop-Adapter 'MISSING_RECEIPT' '-Receipt <path> is required for closers record.' }
                $receiptPath = Resolve-RepoPath $Receipt $RepoRoot
                if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) { Stop-Adapter 'RECEIPT_NOT_FOUND' "Receipt file not found: $receiptPath" }
                $result = Invoke-External -Exe $python -Arguments @($walk, 'record', '--state', $statePath, '--receipt', $receiptPath) -Cwd $upstream
                Write-ExternalResult $result
            }
            'current' {
                if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
                $result = Invoke-External -Exe $python -Arguments @($walk, 'current', '--state', $statePath) -Cwd $upstream
                Write-ExternalResult $result
            }
            'review' {
                if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
                if ([string]::IsNullOrWhiteSpace($Decision) -or [string]::IsNullOrWhiteSpace($Reason) -or [string]::IsNullOrWhiteSpace($Evidence)) { Stop-Adapter 'MISSING_REVIEW_INPUT' '-Decision, -Reason and -Evidence are required for closers review.' }
                $reviewArgs = @($walk, 'review', '--state', $statePath, '--decision', $Decision, '--reason', $Reason, '--evidence', $Evidence)
                if (-not [string]::IsNullOrWhiteSpace($NextAction)) { $reviewArgs += @('--next-action', $NextAction) }
                $result = Invoke-External -Exe $python -Arguments $reviewArgs -Cwd $upstream
                Write-ExternalResult $result
            }
            'closeout' {
                if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Adapter 'STATE_NOT_FOUND' "State file not found: $statePath" }
                $result = Invoke-External -Exe $python -Arguments @('-m', 'tooling.runtime.closeout_verdict', '--state', $statePath, '--emit-lifecycle-event') -Cwd $upstream
                Write-ExternalResult $result
            }
        }
    }
    default {
        Stop-Adapter 'UNKNOWN_ACTION' "Unknown action '$Action'. Run 'Invoke-MoonWakeContract.cmd help'."
    }
}
