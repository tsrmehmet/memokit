#!/usr/bin/env bash
# Context warning of a content project, for every tool, and of a code project in
# Codex and Antigravity (Claude Code warns there by its own hook). bash 3.2-safe.
#   memokit-context.sh --tool claude|codex|antigravity --dir DIR --session ID --used N [--window W]
# Prints one line when N tokens reach the threshold, then every STEP tokens;
# otherwise nothing. It runs inside hooks: any error is silent, the exit is 0.

exec 2>/dev/null
[ "${MEMOKIT_CONTEXT_OFF:-0}" = "1" ] && exit 0
# byte-wise patterns: the session id is filtered as memokit-state.sh does it
LC_ALL=C
STEP=25000

# plain_number VALUE -- 1 to 9 digits.
plain_number() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  [ "${#1}" -le 9 ]
}

tool="" dir="" session="" used="" window="" has_window=0
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || exit 0
  case "$1" in
    --tool) tool="$2" ;;
    --dir) dir="$2" ;;
    --session) session="$2" ;;
    --used) used="$2" ;;
    --window) window="$2"; has_window=1 ;;
    *) exit 0 ;;
  esac
  shift 2
done
case "$tool" in claude|codex|antigravity) ;; *) exit 0 ;; esac
[ -n "$dir" ] || exit 0
plain_number "$used" || exit 0
if [ "$has_window" -eq 1 ]; then plain_number "$window" || exit 0; fi

# the session key of memokit-state.sh: the last 12 letters and digits
id="${session//[!A-Za-z0-9]/}"
[ -n "$id" ] || exit 0
if [ "${#id}" -gt 12 ]; then id="${id:${#id}-12}"; fi

self="${BASH_SOURCE[0]}"
case "$self" in */*) ;; *) self="./$self" ;; esac
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "${self%/*}/../lib/content.sh" || exit 0

if root="$(mkc_root "$dir")"; then
  kind=content
  mkc_load_config "$root" || exit 0
  lang="$MKC_LANG"
  limit="$MKC_LIMIT_CLAUDE"
  if [ "$tool" = "codex" ]; then limit="$MKC_LIMIT_CODEX"; fi
  if [ "$tool" = "antigravity" ]; then limit="$MKC_LIMIT_ANTIGRAVITY"; fi
else
  # a code project: the built-in limit; contextBudget.limitTokens is Claude Code's
  [ "$tool" != "claude" ] || exit 0
  root="$(mkc_code_root "$dir")" || exit 0
  cfg="$root/.claude/memokit.json"
  if [ -L "$root/.claude" ] || [ -L "$cfg" ] || [ ! -f "$cfg" ] || [ ! -O "$cfg" ]; then exit 0; fi
  lang="$(jq -r -s 'if length == 1 and (.[0] | type) == "object" then (if .[0].language == "tr" then "tr" else "en" end) else empty end' "$cfg")"
  [ -n "$lang" ] || exit 0
  kind=code
  limit=175000
fi
# never above 80 % of the window; 10# because a leading zero means octal
if [ "$has_window" -eq 1 ]; then
  cap=$((10#$window * 80 / 100))
  if [ "$cap" -lt "$limit" ]; then limit="$cap"; fi
fi
[ "$limit" -gt 0 ] || exit 0
used=$((10#$used))

# The last warned band (1 at the limit, 2 one STEP later, ...). A linked path
# is refused: nothing is written through it. A code project keeps it in the temp
# folder: its tree gets no file from a hook.
if [ "$kind" = content ]; then
  memo="$root/.memokit"
  band_dir="$memo/session"
  band_file="$band_dir/$tool-$id.band"
  if [ -L "$memo" ] || [ -L "$band_dir" ] || [ -L "$band_file" ]; then exit 0; fi
else
  band_dir="${TMPDIR:-/tmp}"
  band_file="$band_dir/memokit-context-$tool-$id.band"
  if [ -L "$band_file" ]; then exit 0; fi
  if [ -e "$band_file" ] && [ ! -O "$band_file" ]; then exit 0; fi
fi
if [ -e "$band_file" ]; then
  if [ ! -f "$band_file" ] || [ ! -r "$band_file" ]; then exit 0; fi
fi

if [ "$used" -lt "$limit" ]; then
  if [ -s "$band_file" ]; then { : > "$band_file"; }; fi
  exit 0
fi

last=""
if [ -f "$band_file" ]; then read -r last < "$band_file"; fi
plain_number "$last" || last=0
band=$(( (used - limit) / STEP + 1 ))
[ "$band" -gt "$((10#$last))" ] || exit 0
# Stored before it is said: a band that cannot be kept would warn on every call.
[ -d "$band_dir" ] || mkdir -p "$band_dir" || exit 0
{ printf '%s\n' "$band" > "$band_file"; } || exit 0

if [ "$lang" = "tr" ]; then
  printf 'memokit: bağlam %sk token (sınır %sk). Güvenli bir noktaya gel, sonra handoff prosedürünü çalıştır.\n' \
    "$((used / 1000))" "$((limit / 1000))"
else
  printf 'memokit: context is %sk tokens (limit %sk). Reach a safe point, then run the handoff procedure.\n' \
    "$((used / 1000))" "$((limit / 1000))"
fi
exit 0
