#!/bin/bash
# Bash stub: denies a command that holds DENY, with a path and a hex run in the reason.
input=$(cat)
: > "$TMPDIR/stub-ran"
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command')
case "$cmd" in
  *DENY*)
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"[X] blocked abc123def /tmp/x\\nsecond line"}}\n'
    ;;
esac
exit 0
