#!/usr/bin/env bash
# SessionStart hook of a content project (.memokit/config.json): the opening of
# core/bin/memokit-state.sh (session key, STATE, working model) as
# additionalContext. The script keeps it within 10000 bytes. Silent everywhere
# else; a code project (.claude/memokit.json) wins and has hooks of its own.
# MUST NEVER BLOCK THE SESSION: any error is silent, the exit is 0.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active && exit 0
command -v jq >/dev/null 2>&1 || exit 0

# Not MK_ROOT: it may be the git top level above a content project.
dir="${CLAUDE_PROJECT_DIR:-}"
[ -n "$dir" ] || dir="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
session="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // empty' 2>/dev/null)"
if [ -z "$dir" ] || [ -z "$session" ]; then exit 0; fi

out="$("$BASH" "$MK_HOOKS_DIR/../core/bin/memokit-state.sh" open --tool claude --dir "$dir" --session "$session" 2>/dev/null)"
# 0: the opening; 4: invalid config, one line that says why
case $? in 0|4) ;; *) exit 0 ;; esac
[ -n "$out" ] || exit 0
jq -n --arg ctx "$out" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $ctx}}' 2>/dev/null
exit 0
