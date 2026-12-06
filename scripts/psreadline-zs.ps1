<#
.SYNOPSIS
    Zero Shot inline Windows Terminal / PowerShell rewriter (Alt+Z).
.DESCRIPTION
    Binds Alt+Z in PSReadLine to rewrite a single quoted command argument — or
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

# Pure testable line rewriter implementing strict PowerShell AST guarantees:
#   1. Refuse control characters or any parse errors.
#   2. Target ONLY the last StringLiteral or StringExpandable token (excludes Generic barewords like --amend & here-strings).
#   3. Refuse tokens with NestedTokens ($var / $(...)).
#   4. Require the token's extent to equal CommandElements[i] (i >= 1) of a CommandAst (strict argument position only).
#   5. Refuse when immediately adjacent to any single/double quote character (ASCII or Unicode curly).
#   6. Sanitize control chars, block option smuggling, harden Legacy native-command argument passing,
#      and escape via CodeGeneration::EscapeSingleQuotedStringContent(). No unquoted fallback.
function Invoke-ZeroShotRewriteLine {
    param(
        [Parameter(Mandatory)][string]$Line,
        [string]$ActiveLens = 'polish',
        [scriptblock]$TransformFn = $null,
        [string]$NativeArgPassingMode = $null,
        [Nullable[bool]]$IsWindowsPlatform = $null
    )

    if ([string]::IsNullOrWhiteSpace($Line)) {
        return $null
    }
    # Rule 1: refuse any ASCII/Unicode control characters (including newlines/tabs)
    if ($Line -match '[\p{Cc}]') {
        return $null
    }

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Line, [ref]$tokens, [ref]$parseErrors)
    if (($parseErrors -and $parseErrors.Count -gt 0) -or -not $tokens -or -not $ast) {
        return $null
    }

    # Rule 2: strictly StringLiteral or StringExpandable tokens only (excludes Generic barewords & here-strings)
    $stringTokens = @($tokens | Where-Object {
        ($_.Kind -eq [System.Management.Automation.Language.TokenKind]::StringLiteral -or
         $_.Kind -eq [System.Management.Automation.Language.TokenKind]::StringExpandable) -and
        $_.Extent.Text.Length -ge 2
    })
    if ($stringTokens.Count -eq 0) {
        return $null
    }
    $targetToken = $stringTokens[-1]

    # Rule 3: refuse expandable strings with NestedTokens ($var, $(...), etc.)
    if ($targetToken.PSObject.Properties['NestedTokens'] -and
        $null -ne $targetToken.NestedTokens -and
        $targetToken.NestedTokens.Count -gt 0) {
        return $null
    }

    $startOffset = $targetToken.Extent.StartOffset
    $endOffset = $targetToken.Extent.EndOffset

    # Rule 4: token extent must match CommandElements[i] with i >= 1 of some CommandAst
    $isCommandArg = $false
    $cmdAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($cmd in $cmdAsts) {
        for ($i = 1; $i -lt $cmd.CommandElements.Count; $i++) {
            $elem = $cmd.CommandElements[$i]
            if ($elem.Extent.StartOffset -eq $startOffset -and $elem.Extent.EndOffset -eq $endOffset) {
                $isCommandArg = $true
                break
            }
        }
        if ($isCommandArg) { break }
    }
    if (-not $isCommandArg) {
        return $null
    }

    # Rule 5: immediately preceding/following char must NOT be any ASCII or Unicode quote character
    $sqChars = @([char]0x0027, [char]0x0022, [char]0x2018, [char]0x2019, [char]0x201A, [char]0x201B, [char]0x201C, [char]0x201D)
    if ($startOffset -gt 0 -and ($sqChars -contains $Line[$startOffset - 1])) {
        return $null
    }
    if ($endOffset -lt $Line.Length -and ($sqChars -contains $Line[$endOffset])) {
        return $null
    }

    $innerText = $targetToken.Value
    if ([string]::IsNullOrWhiteSpace($innerText)) {
        return $null
    }

    $rewritten = if ($null -ne $TransformFn) {
        & $TransformFn $innerText $ActiveLens
    } else {
        Invoke-ZeroShotText -Text $innerText -ActiveLens $ActiveLens
    }
    if (-not $rewritten) {
        return $null
    }

    # Sanitize control chars and trim
    $out = ([regex]::Replace([string]$rewritten, '[\p{Cc}]', ' ')).Trim()
    if ([string]::IsNullOrWhiteSpace($out)) {
        return $null
    }

    # Option smuggling guard
    if ($out.StartsWith('-') -and -not $innerText.StartsWith('-')) {
        return $null
    }

    # Rule 6: Windows cmd.exe / BatBadBut & Legacy native-command argument passing hardening.
    # On Windows (in EVERY mode — Standard, Windows, and Legacy — because .cmd/.bat shims like
    # npm/npx/pnpm/yarn/lerna invoke cmd.exe which expands %VAR% / !VAR! before quotes and splits on ")
    # OR whenever $PSNativeCommandArgumentPassing -ne 'Standard':
    #   - Refuse any % or ! (blocks %CMDCMDLINE:~-1% quote breakout, %VAR% leaks, and !VAR! delayed expansion)
    #   - Replace " with ' and strip trailing \ (blocks BatBadBut quote breakout)
    #   - Refuse unspaced arguments containing cmd.exe metacharacters (& | < > ^)
    $mode = if ($null -ne $NativeArgPassingMode) {
        $NativeArgPassingMode
    } else {
        [string](Get-Variable -Name PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue)
    }
    $onWindows = if ($null -ne $IsWindowsPlatform) {
        [bool]$IsWindowsPlatform
    } else {
        [bool]($IsWindows -or $PSVersionTable.PSEdition -eq 'Desktop')
    }
    if ($onWindows -or $mode -ne 'Standard') {
        if ($out -match '[%!]') {
            return $null
        }
        $out = ($out.Replace('"', "'") -replace '[\s\\]+$', '').Trim()
        if ([string]::IsNullOrWhiteSpace($out)) {
            return $null
        }
        if ($out -notmatch '\s' -and $out -match '[&|<>^]') {
            return $null
        }
    }

    $escapedContent = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($out)
    $safeLiteral = "'" + $escapedContent + "'"
    return [pscustomobject]@{
        StartOffset = $startOffset
        Length      = $endOffset - $startOffset
        Replacement = $safeLiteral
        NewLine     = $Line.Substring(0, $startOffset) + $safeLiteral + $Line.Substring($endOffset)
    }
}

if (Get-Module -ListAvailable -Name PSReadLine) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    $script:ZeroShotDefaultLens = $Lens

    Set-PSReadLineKeyHandler -Chord $Chord `
        -BriefDescription 'ZeroShotRewrite' `
        -LongDescription 'Rewrite a quoted command argument inline with Zero Shot' `
        -ScriptBlock {
            param($key, $arg)

            $line = $null
            $cursor = $null
            [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
            if ([string]::IsNullOrWhiteSpace($line)) {
                return
            }

            $activeLens = if ($env:ZS_LENS) { $env:ZS_LENS } else { $script:ZeroShotDefaultLens }

            try {
                $res = Invoke-ZeroShotRewriteLine -Line $line -ActiveLens $activeLens
                if ($null -ne $res) {
                    [Microsoft.PowerShell.PSConsoleReadLine]::Replace($res.StartOffset, $res.Length, $res.Replacement)
                }
                else {
                    [Microsoft.PowerShell.PSConsoleReadLine]::Ding()
                }
            }
            catch {
                [Microsoft.PowerShell.PSConsoleReadLine]::Ding()
            }
        }
}
