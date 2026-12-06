<!-- zeroshot-brand-header:start -->
<div align="center">
  <a href="https://zeroshot.now">
    <img src="https://zeroshot.now/logo-512.png" alt="Zero Shot" width="88" height="88" />
  </a>
  <h1>scoop-zeroshot</h1>
  <p>
    <a href="https://zeroshot.now"><img src="https://api.zeroshot.now/badge/lenses.svg" alt="Zero Shot 996 Lenses" /></a>
    <a href="https://zeroshot.now/demo"><img src="https://img.shields.io/badge/Try_Live_Demo-zeroshot.now-00e5ff?style=flat&labelColor=0b0f17" alt="Try Live Demo" /></a>
    <a href="https://api.zeroshot.now/mcp"><img src="https://img.shields.io/badge/MCP-Streamable_HTTP-ff2bd6?style=flat&labelColor=0b0f17" alt="Zero Shot MCP" /></a>
  </p>
  <p>
    <a href="https://zeroshot.now"><strong>zeroshot.now</strong></a> ·
    <a href="https://zeroshot.now/demo">Live Demo</a> ·
    <a href="https://zeroshot.now/lenses">996 Lenses</a> ·
    <a href="https://zeroshot.now/setup">Setup</a> ·
    <a href="https://zeroshot.now/tools">Free Tools</a>
  </p>
  <p>
    <a href="https://zeroshot.now">
      <img src="https://zeroshot.now/og-zeroshot.png" alt="Zero Shot — Transform text anywhere with one hotkey (Alt+Shift+Z)" width="760" />
    </a>
  </p>
</div>
<!-- zeroshot-brand-header:end -->

Official **Windows Scoop Bucket** for **[Zero Shot](https://zeroshot.now)** — instant system-wide and terminal AI text rewriting across 996 specialized lenses.

## Install

```powershell
scoop bucket add zeroshot https://github.com/MikeClintonAI/scoop-zeroshot
```

### Zero Shot CLI (`zs`)

```powershell
scoop install zeroshot/zs
zs --version
zs login        # 50 free transforms + synced Voice DNA
```

### Zero Shot Desktop App (Windows x64)

```powershell
scoop install zeroshot/zeroshot-desktop
```

## Windows Terminal Inline Rewriter (`Alt+Z`)

Dot-source `scripts/psreadline-zs.ps1` in your PowerShell `$PROFILE` to rewrite quoted strings (like `git commit -m "rough draft"`) (quoted arguments only) inline with **`Alt+Z`**:

```powershell
# Add to $PROFILE (run `notepad $PROFILE`)
. "$HOME\scoop\buckets\zeroshot\scripts\psreadline-zs.ps1"
```

Customize via environment variables:

```powershell
$env:ZS_LENS  = "diplomat"     # Any of the 996 lenses (default: polish)
$env:ZS_LOCAL = "1"            # Run 100% offline via Ollama ($0)
$env:ZS_MODEL = "llama3.2"     # Optional Ollama model
```

## Verified Manifest Checksums

| Package | Version | Artifact | SHA-256 |
|---|---|---|---|
| `bucket/zs.json` | `2.5.0` | `https://zeroshot.now/download/zs.mjs` | `578a99b01e169511113ee72a9749693d38f8f29c755fbc08a33752da13a87a11` |
| `bucket/zeroshot-desktop.json` | `2.3.21` | `Zero Shot Setup 2.3.21.exe` | `c2c5ba21527e9367aa957874718ba72a530e6e3137c1ac2ab4e0a56a61fe3f72` |

## Update

```powershell
scoop update
scoop update zs zeroshot-desktop
```

## License

MIT — see [LICENSE](./LICENSE).

## Security Guarantees (PowerShell PSReadLine Keybinding)

The `Ctrl+Alt+Z` PSReadLine keybinding parses your command line using PowerShell's real AST (`[Parser]::ParseInput`) and rewrites **only** a single quoted argument (`StringLiteral` or `StringExpandable` with no `NestedTokens`, in `CommandElements[i]` with `i >= 1`, not adjacent to another quote):

1. **Single inert literal:** Rewritten output is escaped with `[CodeGeneration]::EscapeSingleQuotedStringContent()` (handling both ASCII `'` and Unicode curly quotes `‘ ’ ‚ ‛`).
2. **Windows `.cmd`/`.bat` hardening (all modes):** On Windows (and in non-`Standard` modes), outputs containing `%` or `!` are refused (preventing `%CMDCMDLINE:~-1%` breakout and `%VAR%` expansion), `"` is replaced with `'`, trailing `\` is stripped, and unspaced cmd.exe metacharacters (`& | < > ^`) are refused.
3. **Argument position only:** Unquoted whole-buffer rewriting and option smuggling (rewriting non-flag prose into `-...`) are refused.

*Non-goals:* Commands whose purpose is to execute a string argument (`iex` / `Invoke-Expression`, `cmd /c`, `pwsh -c`, `Start-Process`).
