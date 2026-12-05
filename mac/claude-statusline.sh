#!/usr/bin/env bash
# Claude Code statusline for macOS — reads JSON from stdin, writes one line.
# Port of powershell/claude-statusline.ps1; keep the two in step.
#
#   󰚩 Opus 5.5 │ [██░░░░░░░░ 79k/1M 8%]  42 min │ 󰓅 71%↑ 2d4h │  gui-dotfiles
#     │  master │  rule-fixes │  scratch │  17m
#
# Same phosphor palette and Nerd Font glyphs as starship/starship.toml. Colour
# carries the warnings, text never does:
#   context bar   green under 50%, amber to 79%, red past it — Claude starts
#                 dropping detail as the window fills
#   cache         minutes until the prompt cache goes cold and the next message
#                 pays full price to rebuild it; hidden when little is at stake
#   plan          whichever usage window is closest to its limit, time until it
#                 resets, and ↑ when usage is running ahead of the clock
#   worktree      only inside a linked git worktree
#   scratch       only when the session scratchpad has files in it
# Project and scratch are OSC 8 links: cmd+click opens the folder.
#
# Wants "refreshInterval" in settings so the cache countdown ticks while idle.
#
# bash 3.2 on purpose (it's what /bin/bash is on macOS) and jq from /usr/bin,
# so this works on a bare machine before brew has installed anything.

raw="$(cat)"
[ -n "${raw//[[:space:]]/}" ] || exit 0

# One jq pass. Unit separator rather than tab: tab is IFS whitespace, so empty
# fields would collapse and shift everything after them.
US=$'\x1f'
fields="$(printf '%s' "$raw" | jq -r --arg us "$US" '
  ((.rate_limits // {}) | to_entries
    | map(select(.value.used_percentage != null and .value.resets_at != null))
    | max_by(.value.used_percentage)) as $plan
  | [
    (.model.display_name // "claude"),
    (.workspace.current_dir // .cwd // ""),
    ((.context_window.total_input_tokens // 0) | tostring),
    ((.context_window.context_window_size // 200000) | tostring),
    ((.context_window.used_percentage // "") | tostring),
    ((.cost.total_duration_ms // 0) | floor | tostring),
    (if .prompt_cache.warm == true then (.prompt_cache.expires_at // "") else "" end | tostring),
    ((.prompt_cache.recache_tokens_if_cold // 0) | tostring),
    ($plan.key // ""),
    (($plan.value.used_percentage // "") | tostring),
    (($plan.value.resets_at // "") | tostring),
    (.worktree.name // .workspace.git_worktree // ""),
    (.scratchpad_dir // "")
  ] | join($us)' 2>/dev/null)" || exit 0
IFS="$US" read -r model cwd used total ctx_pct dur_ms cache_expires cache_stake \
  plan_window plan_pct plan_resets worktree scratch <<< "$fields"

now="$(date +%s)"

# ─── palette (mirrors [palettes.vercel_phosphor] in starship.toml) ───────────
RESET=$'\e[0m'
ink() { # ink '#rrggbb' text
  local hex="${1#\#}"
  printf '\e[38;2;%d;%d;%dm%s%s' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}" "$2" "$RESET"
}
link() { # link /abs/path text — OSC 8 file:// hyperlink
  printf '\e]8;;file://%s\e\\%s\e]8;;\e\\' "$1" "$2"
}
PHOSPHOR_CORE='#00ff41'
PHOSPHOR_DIM='#00cc33'
CYAN='#00e5ff'
AMBER='#ffb800'
RED='#ff0000'
SALMON='#fa8072'
ORANGE='#ff8c00'
PINK='#ff69b4'

# ─── Nerd Font glyphs, as UTF-8 bytes ───────────────────────────────────────
# bash 3.2 has no \U escape, so the codepoints are spelled out as bytes.
GLYPH_MODEL=$'\xf3\xb0\x9a\xa9'   # U+F06A9 nf-md-robot
GLYPH_CLOCK=$'\xef\x80\x97'       # U+F017  nf-fa-clock_o
GLYPH_BRANCH=$'\xee\x9c\xa5'      # U+E725  nf-dev-git_branch
GLYPH_FOLDER=$'\xef\x81\xbb'      # U+F07B  nf-fa-folder
GLYPH_HOURGLASS=$'\xef\x89\x92'   # U+F252  nf-fa-hourglass_half
GLYPH_GAUGE=$'\xf3\xb0\x93\x85'   # U+F04C5 nf-md-speedometer
GLYPH_LEAF=$'\xef\x81\xac'        # U+F06C  nf-fa-leaf
GLYPH_SCRATCH=$'\xef\x81\xbc'     # U+F07C  nf-fa-folder_open

# ─── formatters ──────────────────────────────────────────────────────────────
fmt_tokens() {
  if [ "$1" -ge 1000000 ]; then
    awk -v n="$1" 'BEGIN { s = sprintf("%.1f", n / 1000000); sub(/\.0$/, "", s); print s "M" }'
  elif [ "$1" -ge 1000 ]; then
    awk -v n="$1" 'BEGIN { s = sprintf("%.1f", n / 1000); sub(/\.0$/, "", s); print s "k" }'
  else
    printf '%s' "$1"
  fi
}

fmt_duration() {
  local s=$(( $1 / 1000 ))
  if [ "$s" -ge 3600 ]; then printf '%dh%02dm' $(( s / 3600 )) $(( (s % 3600) / 60 ))
  elif [ "$s" -ge 60 ]; then printf '%dm' $(( s / 60 ))
  else printf '%ds' "$s"
  fi
}

# Time until a reset: 48m under an hour, 1:48 under a day, 2d4h beyond.
fmt_until() {
  local s="$1"
  if [ "$s" -ge 86400 ]; then printf '%dd%dh' $(( s / 86400 )) $(( (s % 86400) / 3600 ))
  elif [ "$s" -ge 3600 ]; then printf '%d:%02d' $(( s / 3600 )) $(( (s % 3600) / 60 ))
  else printf '%dm' $(( (s + 59) / 60 ))
  fi
}

level_ink() { # level_ink pct — the shared green/amber/red ramp
  if [ "$1" -ge 80 ]; then printf '%s' "$RED"
  elif [ "$1" -ge 50 ]; then printf '%s' "$AMBER"
  else printf '%s' "$PHOSPHOR_CORE"
  fi
}

# ─── fields (each guarded — a missing key shortens the line, never breaks it)
parts=()
parts+=("$(ink "$SALMON" "$GLYPH_MODEL $model")")

# Context bar, with the cache countdown riding alongside: both are about what
# the next message costs.
if [ "${total:-0}" -gt 0 ] 2>/dev/null; then
  pct="${ctx_pct:-$(( used * 100 / total ))}"
  filled=$(( (pct * 10 + 50) / 100 ))
  [ "$filled" -gt 10 ] && filled=10
  bar=""
  i=0
  while [ "$i" -lt 10 ]; do
    if [ "$i" -lt "$filled" ]; then bar="${bar}█"; else bar="${bar}░"; fi
    i=$(( i + 1 ))
  done
  counts="$(fmt_tokens "$used")/$(fmt_tokens "$total") ${pct}%"
  ctx="$(ink "$PHOSPHOR_CORE" '[')$(ink "$(level_ink "$pct")" "$bar") $(ink "$PHOSPHOR_CORE" "$counts")$(ink "$PHOSPHOR_CORE" ']')"

  # Under 20k tokens a cold cache costs next to nothing; don't nag about it.
  if [ -n "$cache_expires" ] && [ "${cache_stake:-0}" -ge 20000 ] 2>/dev/null; then
    left=$(( cache_expires - now ))
    if [ "$left" -gt 0 ]; then
      mins=$(( (left + 59) / 60 ))
      if [ "$mins" -le 5 ]; then cache_ink="$RED"; else cache_ink="$AMBER"; fi
      ctx="$ctx $(ink "$cache_ink" "$GLYPH_HOURGLASS $mins min")"
    fi
  fi
  parts+=("$ctx")
fi

if [ -n "$plan_pct" ] && [ -n "$plan_resets" ]; then
  case "$plan_window" in
    five_hour) span=18000 ;;
    seven_day) span=604800 ;;
    *)         span=0 ;;
  esac
  left=$(( plan_resets - now ))
  if [ "$left" -gt 0 ]; then
    ahead=""
    if [ "$span" -gt 0 ]; then
      elapsed_pct=$(( (span - left) * 100 / span ))
      [ "$plan_pct" -gt "$elapsed_pct" ] && ahead="↑"
    fi
    parts+=("$(ink "$(level_ink "$plan_pct")" "$GLYPH_GAUGE ${plan_pct}%${ahead}") $(ink "$PHOSPHOR_DIM" "$(fmt_until "$left")")")
  fi
fi

if [ -n "$cwd" ]; then
  parts+=("$(link "$cwd" "$(ink "$CYAN" "$GLYPH_FOLDER ${cwd##*/}")")")
  branch="$(git -C "$cwd" branch --show-current 2>/dev/null)"
  [ -n "$branch" ] && parts+=("$(ink "$ORANGE" "$GLYPH_BRANCH $branch")")
fi

[ -n "$worktree" ] && parts+=("$(ink "$PHOSPHOR_CORE" "$GLYPH_LEAF $worktree")")

if [ -n "$scratch" ] && [ -n "$(ls -A "$scratch" 2>/dev/null)" ]; then
  parts+=("$(link "$scratch" "$(ink "$AMBER" "$GLYPH_SCRATCH scratch")")")
fi

if [ "${dur_ms:-0}" -gt 0 ] 2>/dev/null; then
  parts+=("$(ink "$PINK" "$GLYPH_CLOCK $(fmt_duration "$dur_ms")")")
fi

sep="$(ink "$PHOSPHOR_DIM" ' │ ')"
out=""
for p in "${parts[@]}"; do
  if [ -z "$out" ]; then out="$p"; else out="$out$sep$p"; fi
done
printf '%s\n' "$out"
