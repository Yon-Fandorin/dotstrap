#!/usr/bin/env bash
# Claude Code statusline — model · effort · context · rate limits · tokens
#
#   opus-5.5 1M ▁▃▅▆█ high │ ctx ━━━━ 12% │ 5h ━━━━ 1% 2h0m │ 7d ━━━━ 78% 2d8h │ ↑48.7k ↓3 $0.36
#
# Colors follow the Catppuccin Mocha palette (256-color approximations, so
# they render the same without truecolor support).

input=$(cat)

# ── Read every field in one jq pass ──────────────────────────────────────
# Tab is IFS whitespace, so empty fields would collapse; emit "-" instead.
IFS=$'\t' read -r model_disp model_id ctx_size effort used_raw \
  in_tok out_tok cost_usd rl5_pct rl5_reset rl7_pct rl7_reset \
  < <(printf '%s' "$input" | jq -r '
    [ .model.display_name,
      .model.id,
      .context_window.context_window_size,
      .effort.level,
      .context_window.used_percentage,
      .context_window.total_input_tokens,
      .context_window.total_output_tokens,
      .cost.total_cost_usd,
      .rate_limits.five_hour.used_percentage,
      .rate_limits.five_hour.resets_at,
      .rate_limits.seven_day.used_percentage,
      .rate_limits.seven_day.resets_at ]
    | map(if . == null or . == "" then "-" else tostring end) | @tsv')

now=$(date +%s)

# ── Palette ──────────────────────────────────────────────────────────────
R=$'\033[0m'
B=$'\033[1m'
TEXT=$'\033[38;5;189m'     # text
SUB=$'\033[38;5;245m'      # overlay2 — labels
DIM=$'\033[38;5;242m'      # overlay0 — secondary info
TRACK=$'\033[38;5;238m'    # surface1 — empty bar / pips / separators
MAUVE=$'\033[38;5;183m'
SKY=$'\033[38;5;117m'
GREEN=$'\033[38;5;151m'
YELLOW=$'\033[38;5;223m'
PEACH=$'\033[38;5;216m'
RED=$'\033[38;5;211m'

SEP=" ${TRACK}│${R} "

# ── Helpers ──────────────────────────────────────────────────────────────
to_int() { printf '%.0f' "$1" 2>/dev/null || echo 0; }

level_color() {
  if   [ "$1" -ge 90 ]; then printf '%s' "$RED"
  elif [ "$1" -ge 70 ]; then printf '%s' "$YELLOW"
  else                       printf '%s' "$GREEN"
  fi
}

# bar <percent> <width>: thin line, filled part in the level color
bar() {
  local pct=$1 width=$2 filled i out col
  filled=$(( (pct * width + 50) / 100 ))
  [ "$filled" -gt "$width" ] && filled=$width
  col=$(level_color "$pct")
  out="$col"
  for (( i = 0; i < filled; i++ ));     do out+="━"; done
  out+="$TRACK"
  for (( i = filled; i < width; i++ )); do out+="━"; done
  printf '%s%s' "$out" "$R"
}

fmt_num() {
  awk -v n="$1" 'BEGIN {
    n += 0
    if (n >= 1000000)   printf "%.1fM", n / 1000000
    else if (n >= 1000) printf "%.1fk", n / 1000
    else                printf "%d", n
  }'
}

# Seconds until reset → compact "4d3h" / "2h13m" / "45m"
fmt_remaining() {
  awk -v t="$1" -v now="$now" 'BEGIN {
    s = t - now; if (s < 0) s = 0
    d = int(s / 86400); h = int((s % 86400) / 3600); m = int((s % 3600) / 60)
    if (d > 0)      printf "%dd%dh", d, h
    else if (h > 0) printf "%dh%dm", h, m
    else            printf "%dm", m
  }'
}

# ── Model ────────────────────────────────────────────────────────────────
# "Claude Opus 4.6 (1M context)" → "opus-4.6"
if [ "$model_disp" != "-" ]; then
  short_model=$(printf '%s' "$model_disp" \
    | sed -e 's/^Claude //' -e 's/ (.*)//' -e 's/ \([0-9]\)/-\1/' \
    | tr '[:upper:]' '[:lower:]')
elif [ "$model_id" != "-" ]; then
  short_model=$(printf '%s' "$model_id" | sed -e 's/^claude-//' -e 's/\[.*//')
else
  short_model="unknown"
fi

seg_model="${B}${MAUVE}${short_model}${R}"
if [ "$(to_int "${ctx_size/-/0}")" -ge 800000 ]; then
  seg_model+=" ${DIM}1M${R}"
fi

# ── Effort ───────────────────────────────────────────────────────────────
# Live session effort; absent when the model does not support effort.
seg_effort=""
if [ "$effort" != "-" ]; then
  case "$effort" in
    low)    pips=1; ecol="$SUB"    ;;
    medium) pips=2; ecol="$TEXT"   ;;
    high)   pips=3; ecol="$YELLOW" ;;
    xhigh)  pips=4; ecol="$PEACH"  ;;
    max)    pips=5; ecol="$RED"    ;;
    *)      pips=0; ecol="$SUB"    ;;
  esac
  # Signal-strength bars: one rising step per level, unreached steps dimmed
  steps=(▁ ▃ ▅ ▆ █)
  dots="$ecol"
  for (( i = 0; i < 5; i++ )); do
    [ "$i" -eq "$pips" ] && dots+="$TRACK"
    dots+="${steps[i]}"
  done
  seg_effort=" ${dots}${R} ${ecol}${effort}${R}"
fi

# ── Context ──────────────────────────────────────────────────────────────
ctx_pct=$(to_int "${used_raw/-/0}")
seg_ctx="${SUB}ctx${R} $(bar "$ctx_pct" 4) $(level_color "$ctx_pct")${ctx_pct}%${R}"

# ── Rate limits ──────────────────────────────────────────────────────────
# Only for claude.ai subscribers, after the first API response; each
# window may be missing independently.
rate_segment() {
  local label=$1 pct=$2 reset=$3 p out
  [ "$pct" = "-" ] && return
  p=$(to_int "$pct")
  out="${SEP}${SUB}${label}${R} $(bar "$p" 4) $(level_color "$p")${p}%${R}"
  [ "$reset" != "-" ] && out+=" ${DIM}$(fmt_remaining "$reset")${R}"
  printf '%s' "$out"
}

seg_rate="$(rate_segment 5h "$rl5_pct" "$rl5_reset")$(rate_segment 7d "$rl7_pct" "$rl7_reset")"

# ── Tokens & cost ────────────────────────────────────────────────────────
# ↑ = input (to model), ↓ = output (from model)
cost_str=$(awk -v c="${cost_usd/-/0}" 'BEGIN { printf "$%.2f", c + 0 }')
seg_tok="${DIM}↑${R}${SKY}$(fmt_num "${in_tok/-/0}")${R} ${DIM}↓${R}${SKY}$(fmt_num "${out_tok/-/0}")${R} ${DIM}${cost_str}${R}"

printf '%s\n' "${seg_model}${seg_effort}${SEP}${seg_ctx}${seg_rate}${SEP}${seg_tok}"
