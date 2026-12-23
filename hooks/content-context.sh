#!/usr/bin/env bash
# Stop hook of a content project: the context warning of
# core/bin/memokit-context.sh, with the size measured as in
# check-context-budget.sh. Silent in a code project, for a subagent and while a
# stop hook already keeps the session going. MUST NEVER BLOCK THE SESSION.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active && exit 0
[ "${MEMOKIT_CONTEXT_OFF:-0}" = "1" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0
printf '%s' "$PAYLOAD" | jq -e '(.agent_id // "") == "" and .stop_hook_active != true' >/dev/null 2>&1 || exit 0

dir="${CLAUDE_PROJECT_DIR:-}"
[ -n "$dir" ] || dir="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
session="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // empty' 2>/dev/null)"
transcript="$(printf '%s' "$PAYLOAD" | jq -r '.transcript_path // empty' 2>/dev/null)"
if [ -z "$dir" ] || [ -z "$session" ] || [ ! -f "$transcript" ]; then exit 0; fi
# before the transcript is read: most projects are not content projects
(
  # shellcheck source-path=SCRIPTDIR source=../core/lib/content.sh
  . "$MK_HOOKS_DIR/../core/lib/content.sh" && mkc_root "$dir"
) >/dev/null 2>&1 || exit 0

# shellcheck source-path=SCRIPTDIR source=lib/transcript.sh
. "$MK_LIB_DIR/transcript.sh"
used="$(mk_tr_context_used "$transcript" 500)"
# No usable reading: stay silent (0 would also forget the last warned band).
case "$used" in ''|0|*[!0-9]*) exit 0 ;; esac

msg="$("$BASH" "$MK_HOOKS_DIR/../core/bin/memokit-context.sh" --tool claude --dir "$dir" --session "$session" --used "$used" 2>/dev/null)"
[ -n "$msg" ] || exit 0
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "Stop", additionalContext: $m}}' 2>/dev/null
exit 0
