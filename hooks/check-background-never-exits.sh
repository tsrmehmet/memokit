#!/usr/bin/env bash
# PreToolUse (Bash) hook: warns when a command that never exits (a dev server,
# `expo run:ios`, a log tail) is started with run_in_background: true. The
# completion notice of such a task never comes, so waiting for it idles the
# session. Warning only: never exits 2, never a permission decision.
#
# Cost: this runs on every Bash call, so the raw payload is checked with a
# shell `case` first; without `"run_in_background"` followed by `true` it exits
# before any jq call or config load.
#
# A pattern is searched in the command and, one level only, in the local
# scripts the command runs (see the script-reference loop below). Built-in patterns are token-anchored;
# background.neverExits entries are literal substrings. Fail-open and silent.
set -u
export LC_ALL=C
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
case "$PAYLOAD" in *'"run_in_background"'*true*) ;; *) exit 0 ;; esac
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_load_config || exit 0

[ "$(printf '%s' "$PAYLOAD" | jq -r 'if .tool_name == "Bash" and .tool_input.run_in_background == true then "y" else "n" end' 2>/dev/null)" = "y" ] || exit 0
CMD="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null)"
[ -n "$CMD" ] || exit 0
CWD="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
[ -n "$CWD" ] || CWD="$PWD"
PROJECT_PATTERNS="$(printf '%s' "$MK_BG_NEVER_EXITS_JSON" | jq -r '.[]' 2>/dev/null)"

_tokc='[^A-Za-z0-9_-]'

# _tok TEXT PAT -- 0 when PAT occurs in TEXT with a non-token character (or the
# line edge) before and after it. One grep -E per pattern, so the scan is
# linear in the text length. For `vite`, an occurrence followed by blanks and
# build or optimize is first replaced by x (two sed passes: the matches of one
# pass do not overlap, so a chain of them needs the second).
_tok() {
  local text="$1" pat="$2" sx
  if [ "$pat" = "vite" ]; then
    sx="s/(^|$_tokc)vite +(build|optimize)($_tokc|\$)/\\1x\\3/g"
    text="$(printf '%s\n' "$text" | sed -E -e "$sx" -e "$sx")"
  fi
  grep -Eq -e "(^|$_tokc)$pat($_tokc|\$)" <<EOF2
$text
EOF2
}

# _find TEXT -- sets HIT to the first matching pattern; 0 when one matched.
_find() {
  local text="$1" norm p
  # Continuation (backslash-newline) = blank, tabs = blanks, blank runs squeezed.
  norm="$(printf '%s\n' "$text" | awk '{ if (sub(/\\$/, "")) printf "%s ", $0; else print }' | tr '\t' ' ' | tr -s ' ')"
  for p in 'expo run:ios' 'expo start' 'npm run dev' 'npm start' 'vite dev' 'vite serve' 'vite' 'next dev' 'dotnet watch' 'tail -f' 'tail -F'; do
    if _tok "$norm" "$p"; then HIT="$p"; return 0; fi
  done
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$text" in *"$p"*) HIT="$p"; return 0 ;; esac
  done <<EOF
$PROJECT_PATTERNS
EOF
  return 1
}

HIT=""; WHERE=""
if ! _find "$CMD"; then
  # Script references (one level): at most the first 3.
  set -f
  # shellcheck disable=SC2086
  set -- $CMD
  set +f
  n=0; i=0; prev=""
  for t in "$@"; do
    i=$((i + 1))
    ref="$t"
    case "$ref" in
      \"*\") ref="${ref#\"}"; ref="${ref%\"}" ;;
      \'*\') ref="${ref#\'}"; ref="${ref%\'}" ;;
    esac
    isref=0
    case "$ref" in
      *.sh)
        case "$prev" in bash|sh|zsh) isref=1 ;; esac
        if [ "$isref" -eq 0 ]; then
          case "$ref" in
            ./*|/*)
              if [ "$i" -eq 1 ]; then isref=1; fi
              case "$prev" in '&&'|'||'|';'|'|') isref=1 ;; esac ;;
          esac
        fi ;;
    esac
    prev="$t"
    [ "$isref" -eq 1 ] || continue
    n=$((n + 1))
    [ "$n" -le 3 ] || break
    case "$ref" in /*) path="$ref" ;; *) path="$CWD/$ref" ;; esac
    { [ -f "$path" ] && [ -r "$path" ]; } || continue
    body="$(head -c 262144 "$path" 2>/dev/null | grep -v '^[[:space:]]*#')"
    if _find "$body"; then WHERE="$ref"; break; fi
  done
fi
[ -n "$HIT" ] || exit 0

if [ -n "$WHERE" ]; then
  MSG="$(mk_msg BG_NEVER_EXITS_IN "$HIT" "$WHERE")" || exit 0
else
  MSG="$(mk_msg BG_NEVER_EXITS "$HIT")" || exit 0
fi
[ -n "$MSG" ] || exit 0
jq -n --arg m "$MSG" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}' 2>/dev/null
exit 0
