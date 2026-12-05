#Requires -Version 7
# Claude Code statusline — reads JSON from stdin, writes one line to stdout.
# mac/claude-statusline.sh is the bash port; keep the two in step.
#
#   󰚩 Opus 5.5 │ [██░░░░░░░░ 79k/1M 8%]  42 min │ 󰓅 71%↑ 2d4h │  gui-dotfiles
#     │  master │  rule-fixes │  scratch │  17m
#
# Same phosphor-green palette and Nerd Font glyphs as starship/starship.toml,
# so the pinned statusline and the scrolling prompt read as one system.
# Colour carries the warnings, text never does:
#   context bar   green under 50%, amber to 79%, red past it — Claude starts
#                 dropping detail as the window fills
#   cache         minutes until the prompt cache goes cold and the next message
#                 pays full price to rebuild it; hidden when little is at stake
#   plan          whichever usage window is closest to its limit, time until it
#                 resets, and ↑ when usage is running ahead of the clock
#   worktree      only inside a linked git worktree
#   scratch       only when the session scratchpad has files in it
# Project and scratch are OSC 8 links: ctrl+click opens the folder.
#
# Wired from windows/claude-settings.json, with "refreshInterval" so the cache
# countdown ticks while idle.

# Glyphs and block characters are non-ASCII; without this pwsh hands the host
# whatever the console codepage is and the bar arrives as mojibake.
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$raw = $input | Out-String
if (-not $raw.Trim()) { exit 0 }

try { $d = $raw | ConvertFrom-Json } catch { exit 0 }

$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

# ─── palette (mirrors [palettes.vercel_phosphor] in starship.toml) ───────────
$RESET = "`e[0m"
function Ink([string]$hex, [string]$text) {
    $r = [Convert]::ToInt32($hex.Substring(1, 2), 16)
    $g = [Convert]::ToInt32($hex.Substring(3, 2), 16)
    $b = [Convert]::ToInt32($hex.Substring(5, 2), 16)
    "`e[38;2;$r;$g;${b}m$text$RESET"
}

# OSC 8 file:// hyperlink. Windows paths want forward slashes and a third
# slash before the drive letter.
function Link([string]$path, [string]$text) {
    $url = 'file:///' + ($path -replace '\\', '/').TrimStart('/')
    "`e]8;;$url`e\$text`e]8;;`e\"
}

# ─── Nerd Font glyphs, by codepoint ─────────────────────────────────────────
# Built from codepoints rather than pasted literals: the Private Use Area ones
# do not survive every editor/pipe they pass through, and the number says which
# glyph this is in a way the character never will.
$GLYPH_MODEL     = [char]::ConvertFromUtf32(0xF06A9)  # nf-md-robot
$GLYPH_CLOCK     = [char]::ConvertFromUtf32(0xF017)   # nf-fa-clock_o
$GLYPH_BRANCH    = [char]::ConvertFromUtf32(0xE725)   # nf-dev-git_branch
$GLYPH_FOLDER    = [char]::ConvertFromUtf32(0xF07B)   # nf-fa-folder
$GLYPH_HOURGLASS = [char]::ConvertFromUtf32(0xF252)   # nf-fa-hourglass_half
$GLYPH_GAUGE     = [char]::ConvertFromUtf32(0xF04C5)  # nf-md-speedometer
$GLYPH_LEAF      = [char]::ConvertFromUtf32(0xF06C)   # nf-fa-leaf
$GLYPH_SCRATCH   = [char]::ConvertFromUtf32(0xF07C)   # nf-fa-folder_open

$PHOSPHOR_CORE   = '#00ff41'
$PHOSPHOR_DIM    = '#00cc33'
$CYAN            = '#00e5ff'
$AMBER           = '#ffb800'
$RED             = '#ff0000'
$SALMON          = '#fa8072'
$ORANGE          = '#ff8c00'
$PINK            = '#ff69b4'

# ─── formatters ──────────────────────────────────────────────────────────────
function Format-Tokens([long]$n) {
    if ($n -ge 1000000) { "$([math]::Round($n / 1000000, 1))M" }
    elseif ($n -ge 1000) { "$([math]::Round($n / 1000, 1))k" }
    else { "$n" }
}

function Format-Duration([double]$ms) {
    $s = [int][math]::Floor($ms / 1000)
    if ($s -ge 3600) { "{0}h{1:d2}m" -f [math]::Floor($s / 3600), [math]::Floor(($s % 3600) / 60) }
    elseif ($s -ge 60) { "$([math]::Floor($s / 60))m" }
    else { "${s}s" }
}

# Time until a reset: 48m under an hour, 1:48 under a day, 2d4h beyond.
function Format-Until([long]$s) {
    if ($s -ge 86400) { "{0}d{1}h" -f [math]::Floor($s / 86400), [math]::Floor(($s % 86400) / 3600) }
    elseif ($s -ge 3600) { "{0}:{1:d2}" -f [math]::Floor($s / 3600), [int][math]::Floor(($s % 3600) / 60) }
    else { "$([math]::Ceiling($s / 60))m" }
}

# The shared green/amber/red ramp.
function Level-Ink([int]$pct) {
    if ($pct -ge 80) { $RED } elseif ($pct -ge 50) { $AMBER } else { $PHOSPHOR_CORE }
}

# ─── fields (every one guarded — a missing key shortens the line, never breaks it)
$parts = @()

$model = $d.model.display_name ?? 'claude'
$parts += Ink $SALMON "$GLYPH_MODEL $model"

# Context bar, with the cache countdown riding alongside: both are about what
# the next message costs.
$used  = [long]($d.context_window.total_input_tokens ?? 0)
$total = [long]($d.context_window.context_window_size ?? 200000)
if ($total -gt 0) {
    $pct     = [int]($d.context_window.used_percentage ?? [math]::Floor($used * 100 / $total))
    $barLen  = 10
    $filled  = [math]::Min($barLen, [int][math]::Floor(($pct * 10 + 50) / 100))
    $bar     = ('█' * $filled) + ('░' * ($barLen - $filled))
    $counts  = "$(Format-Tokens $used)/$(Format-Tokens $total) $pct%"
    $ctx     = (Ink $PHOSPHOR_CORE '[') + (Ink (Level-Ink $pct) $bar) + ' ' + (Ink $PHOSPHOR_CORE $counts) + (Ink $PHOSPHOR_CORE ']')

    # Under 20k tokens a cold cache costs next to nothing; don't nag about it.
    $cache = $d.prompt_cache
    if ($cache.warm -eq $true -and $cache.expires_at -and [long]($cache.recache_tokens_if_cold ?? 0) -ge 20000) {
        $left = [long]$cache.expires_at - $now
        if ($left -gt 0) {
            $mins     = [math]::Ceiling($left / 60)
            $cacheInk = if ($mins -le 5) { $RED } else { $AMBER }
            $ctx     += ' ' + (Ink $cacheInk "$GLYPH_HOURGLASS $mins min")
        }
    }
    $parts += $ctx
}

$spans = @{ five_hour = 18000; seven_day = 604800 }
$plan = $d.rate_limits.PSObject.Properties |
    Where-Object { $null -ne $_.Value.used_percentage -and $null -ne $_.Value.resets_at } |
    Sort-Object { [double]$_.Value.used_percentage } -Descending |
    Select-Object -First 1
if ($plan) {
    $planPct = [int]$plan.Value.used_percentage
    $left    = [long]$plan.Value.resets_at - $now
    if ($left -gt 0) {
        $ahead = ''
        $span  = $spans[$plan.Name]
        if ($span) {
            $elapsedPct = [math]::Floor(($span - $left) * 100 / $span)
            if ($planPct -gt $elapsedPct) { $ahead = '↑' }
        }
        $parts += (Ink (Level-Ink $planPct) "$GLYPH_GAUGE $planPct%$ahead") + ' ' + (Ink $PHOSPHOR_DIM (Format-Until $left))
    }
}

$cwd = $d.workspace.current_dir ?? $d.cwd ?? ''
if ($cwd) {
    $parts += Link $cwd (Ink $CYAN "$GLYPH_FOLDER $(Split-Path $cwd -Leaf)")
    $branch = (git -C $cwd branch --show-current 2>$null)
    if ($branch) { $parts += Ink $ORANGE "$GLYPH_BRANCH $branch" }
}

$worktree = $d.worktree.name ?? $d.workspace.git_worktree
if ($worktree) { $parts += Ink $PHOSPHOR_CORE "$GLYPH_LEAF $worktree" }

$scratch = $d.scratchpad_dir
if ($scratch -and (Test-Path -LiteralPath $scratch) -and (Get-ChildItem -LiteralPath $scratch -Force | Select-Object -First 1)) {
    $parts += Link $scratch (Ink $AMBER "$GLYPH_SCRATCH scratch")
}

$durMs = [double]($d.cost.total_duration_ms ?? 0)
if ($durMs -gt 0) { $parts += Ink $PINK "$GLYPH_CLOCK $(Format-Duration $durMs)" }

$sep = Ink $PHOSPHOR_DIM ' │ '
$parts -join $sep
