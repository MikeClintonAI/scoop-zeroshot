<#
.SYNOPSIS
    Zero Shot inline Windows Terminal / PowerShell rewriter (Alt+Z).
.DESCRIPTION
    Binds Alt+Z in PSReadLine to rewrite the current command line buffer — or
    just the quoted message inside commands like `git commit -m "..."` or
    `gh pr create --body "..."` — using Zero Shot (`zs.mjs`).

    Supports cloud Zero Shot (50 free transforms via `zs login`) and $0 local
    Ollama mode (`$env:ZS_LOCAL = '1'`).
.EXAMPLE
    # Add to your PowerShell $PROFILE:
    . "$HOME\scoop\buckets\zeroshot\scripts\psreadline-zs.ps1"
#>

[CmdletBinding()]
param(
    [string]$Chord = 'Alt+z',
    [string]$Lens = $(if ($env:ZS_LENS) { $env:ZS_LENS } else { 'polish' })
)

function Resolve-ZeroShotCommand {
    $zsCmd = Get-Command zs -ErrorAction SilentlyContinue
    if ($zsCmd) {
        return @{ File = $zsCmd.Source; PrefixArgs = @() }
    }

    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) {
        throw "Node.js (>=18) is required. Install with: scoop install nodejs-lts"
    }

    $cacheDir = Join-Path $env:LOCALAPPDATA 'ZeroShot'
    $scriptPath = Join-Path $cacheDir 'zs.mjs'
    if (-not (Test-Path $scriptPath)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
        $tmpPath = "$scriptPath.tmp"
        Invoke-WebRequest -UseBasicParsing -Uri 'https://zeroshot.now/download/zs.mjs' -OutFile $tmpPath
        Move-Item -Path $tmpPath -Destination $scriptPath -Force
    }

    return @{ File = $nodeCmd.Source; PrefixArgs = @($scriptPath) }
}

function Invoke-ZeroShotText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,
        [string]$ActiveLens = 'polish'
    )

    $resolved = Resolve-ZeroShotCommand
    $argsList = @()
    $argsList += $resolved.PrefixArgs
    $argsList += @('-l', $ActiveLens, '--app', 'powershell')

    if ($env:ZS_LOCAL -eq '1' -or $env:ZS_LOCAL -eq 'true') {
        $argsList += '--local'
        if ($env:ZS_MODEL) {
            $argsList += @('--model', $env:ZS_MODEL)
        }
    }
    if ($env:ZS_VOICE) {
        $argsList += @('--voice', $env:ZS_VOICE)
    }

    $output = $Text | & $resolved.File @argsList 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $output) {
        return $null
    }
    return (($output -join "`n").Trim())
}

if (Get-Module -ListAvailable -Name PSReadLine) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    $script:ZeroShotDefaultLens = $Lens

    Set-PSReadLineKeyHandler -Chord $Chord `
        -BriefDescription 'ZeroShotRewrite' `
        -LongDescription 'Rewrite the current PowerShell buffer or quoted string inline with Zero Shot' `
        -ScriptBlock {
            param($key, $arg)

            $line = $null
            $cursor = $null
            [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
            if ([string]::IsNullOrWhiteSpace($line)) {
                return
            }

            $activeLens = if ($env:ZS_LENS) { $env:ZS_LENS } else { $script:ZeroShotDefaultLens }

            # If the command contains a quoted string (e.g. git commit -m "fix bug"), rewrite only the inner text.
            # Double-quoted segments are converted to PowerShell single-quoted literals ('...' with '' doubling)
            # so AI output with $(...), ` backticks, or $500 dollar amounts never executes or expands.
            $dqMatch = [regex]::Match($line, '^(?<pre>.*?)"(?<inner>[^"]+)"(?<post>.*)$')
            $sqMatch = [regex]::Match($line, "^(?<pre>.*?')(?<inner>[^']+)(?<post>'.*)$")

            try {
                if ($dqMatch.Success) {
                    $rewritten = Invoke-ZeroShotText -Text $dqMatch.Groups['inner'].Value -ActiveLens $activeLens
                    if ($rewritten) {
                        $safe = "'" + $rewritten.Replace("'", "''") + "'"
                        $newLine = $dqMatch.Groups['pre'].Value + $safe + $dqMatch.Groups['post'].Value
                        [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, $newLine)
                    }
                }
                elseif ($sqMatch.Success) {
                    $rewritten = Invoke-ZeroShotText -Text $sqMatch.Groups['inner'].Value -ActiveLens $activeLens
                    if ($rewritten) {
                        $safe = $rewritten.Replace("'", "''")
                        $newLine = $sqMatch.Groups['pre'].Value + $safe + $sqMatch.Groups['post'].Value
                        [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, $newLine)
                    }
                }
                else {
                    $rewritten = Invoke-ZeroShotText -Text $line -ActiveLens $activeLens
                    if ($rewritten) {
                        [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, $rewritten)
                    }
                }
            }
            catch {
                [Microsoft.PowerShell.PSConsoleReadLine]::Ding()
            }
        }
}
