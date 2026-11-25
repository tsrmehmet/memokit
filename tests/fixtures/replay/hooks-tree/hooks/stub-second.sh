#!/bin/bash
# Second Bash stub: denies DENY with another reason; its marker proves it ran.
input=$(cat)
: > "$TMPDIR/second-ran"
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command')
case "$cmd" in
  *DENY*)
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"[SECOND] other"}}\n'
    ;;
esac
exit 0
