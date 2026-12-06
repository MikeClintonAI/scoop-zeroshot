$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/psreadline-zs.ps1'
. $scriptPath

function Assert-Eq($actual, $expected, $label) {
    if ($actual -ne $expected) {
        throw "FAIL [$label]: got [$actual], expected [$expected]"
    }
}

function Assert-Null($actual, $label) {
    if ($null -ne $actual) {
        throw "FAIL [$label]: expected null refusal, got [$($actual.NewLine)]"
    }
}

$echoTransform = { param($t, $l) "POLISHED: $t" }

# 1. Valid commands (including Rule 2: --amend Generic token MUST NOT be targeted!)
$r1 = Invoke-ZeroShotRewriteLine -Line 'git commit -m "fix auth" --amend' -TransformFn $echoTransform -NativeArgPassingMode 'Standard'
Assert-Eq $r1.NewLine "git commit -m 'POLISHED: fix auth' --amend" 'targets quoted string, not --amend'

$r2 = Invoke-ZeroShotRewriteLine -Line "gh pr comment 5 --body 'pls fix'" -TransformFn $echoTransform -NativeArgPassingMode 'Standard'
Assert-Eq $r2.NewLine "gh pr comment 5 --body 'POLISHED: pls fix'" 'single-quoted arg'

# 2. Refusals (Rules 1, 2, 3, 4, 5, no unquoted fallback, option smuggling)
$refuseCases = @(
    'raw unquoted prompt text',
    '& "fix auth"',
    '. "fix auth"',
    '$x = "fix auth"',
    'gh pr edit --body="pls fix"',
    '@{ msg = "fix auth" }',
    '"bare string expression"',
    'echo "hi $env:USER"',
    'echo "hi $(whoami)"',
    "echo 'a'""b""",
    "echo ""a""'b'",
    "echo ""line1`nline2""",
    'echo "unclosed'
)
foreach ($bad in $refuseCases) {
    $res = Invoke-ZeroShotRewriteLine -Line $bad -TransformFn $echoTransform -NativeArgPassingMode 'Standard'
    Assert-Null $res "refuse: $bad"
}

# Option smuggling
$smuggle = Invoke-ZeroShotRewriteLine -Line 'git commit -m "fix auth"' -TransformFn { param($t,$l) '--amend' } -NativeArgPassingMode 'Standard'
Assert-Null $smuggle 'refuse option smuggling'

# 3. Hostile outputs (curly apostrophes, straight apostrophes, $(...), (...), ;) -> 0 executable AST nodes & exact value
$marker = Join-Path ([System.IO.Path]::GetTempPath()) 'zs_ps_pwn_marker'
Remove-Item -Force -ErrorAction SilentlyContinue $marker
$hostileOutputs = @(
    "Don$([char]0x2019)t break `$(New-Item '$marker') ok$([char]0x2019)d",
    "Fix (New-Item '$marker') sentence; New-Item '$marker'",
    "$([char]0x2018)quoted$([char]0x2019) and 'straight' and `$(id)"
)
foreach ($payload in $hostileOutputs) {
    $res = Invoke-ZeroShotRewriteLine -Line 'git commit -m "fix"' -TransformFn { param($t,$l) $payload } -NativeArgPassingMode 'Standard'
    if ($null -eq $res) { throw "FAIL: unexpectedly refused hostile payload" }
    $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($res.NewLine, [ref]$null, [ref]$errs)
    if ($errs.Count -gt 0) { throw "FAIL parse error: $($errs[0].Message)" }
    $badNodes = $ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.SubExpressionAst] -or
        $n -is [System.Management.Automation.Language.ParenExpressionAst]
    }, $true)
    if ($badNodes.Count -gt 0) { throw "FAIL: executable AST node survived: $($res.NewLine)" }
    $cmds = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
    Assert-Eq $cmds.Count 1 'exactly one CommandAst (no semicolon split)'
    Assert-Eq $cmds[0].CommandElements[3].Value $payload 'exact string literal round-trip'
}

# 4. Rule 6: Legacy native command argument passing hardening
$legQuotes = Invoke-ZeroShotRewriteLine -Line 'git commit -m "fix"' -TransformFn { param($t,$l) 'tidy up" --amend --no-verify "x\' } -NativeArgPassingMode 'Legacy'
if ($null -eq $legQuotes -or $legQuotes.NewLine.Contains('"') -or $legQuotes.Replacement.EndsWith("\'")) {
    throw "FAIL: Legacy mode left raw double quote or trailing backslash: $($legQuotes.NewLine)"
}
$legCmd = Invoke-ZeroShotRewriteLine -Line 'git commit -m "fix"' -TransformFn { param($t,$l) 'a&calc' } -NativeArgPassingMode 'Legacy'
Assert-Null $legCmd 'Legacy mode refuses unspaced cmd.exe metachar a&calc'

if (Test-Path $marker) { throw "FAIL: marker created!" }
Write-Output 'PASS: all scoop-zeroshot PowerShell AST & security tests passed!'
