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

            # Locate quoted string arguments via the real PowerShell tokenizer (never regex),
            # so nested quotes (e.g. echo 'say "hi" ok') are parsed accurately.
            # Escape rewritten output using CodeGeneration::EscapeSingleQuotedStringContent(),
            # which escapes BOTH straight apostrophes (') and Unicode curly single quotes
            # (U+2018/2019/201A/201B) that PowerShell also treats as single-quote delimiters.
            try {
                $tokens = $null
                $parseErrors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$tokens, [ref]$parseErrors)

                $targetToken = $null
                if ($tokens) {
                    $stringTokens = @($tokens | Where-Object {
                        $_ -is [System.Management.Automation.Language.StringToken] -and
                        $_.Extent.Text.Length -ge 2
                    })
                    if ($stringTokens.Count -gt 0) {
                        $targetToken = $stringTokens[-1]
                    }
                }

                if ($null -ne $targetToken) {
                    $innerText = $targetToken.Value
                    if ([string]::IsNullOrWhiteSpace($innerText)) {
                        return
                    }
                    $rewritten = Invoke-ZeroShotText -Text $innerText -ActiveLens $activeLens
                    if ($rewritten) {
                        if ($innerText -notmatch "`n") {
                            $rewritten = ($rewritten -replace "`r?`n", ' ')
                        }
                        $escapedContent = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($rewritten)
                        $safeLiteral = "'" + $escapedContent + "'"
                        $startOffset = $targetToken.Extent.StartOffset
                        $length = $targetToken.Extent.EndOffset - $startOffset
                        [Microsoft.PowerShell.PSConsoleReadLine]::Replace($startOffset, $length, $safeLiteral)
                    }
                }
                else {
                    # Unquoted buffer fallback: strict allowlist only; ANY special character
                    # (including (...), $(...), @(...), backticks, quotes, newlines, etc.) is single-quoted.
                    $rewritten = Invoke-ZeroShotText -Text $line -ActiveLens $activeLens
                    if ($rewritten) {
                        if ($rewritten -notmatch '^[A-Za-z0-9 .,!?:;_/@+-]+$') {
                            $escapedContent = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent(($rewritten -replace "`r?`n", ' '))
                            $rewritten = "'" + $escapedContent + "'"
                        }
                        [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, $rewritten)
                    }
                }
            }
            catch {
                [Microsoft.PowerShell.PSConsoleReadLine]::Ding()
            }
        }
}
