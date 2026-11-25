#!/bin/bash
# Budget stub: a command holding BUDGET_EN or BUDGET_TR is denied with the real
# budget text of that language on the first call and allowed on later calls.
input=$(cat)
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command')
case "$cmd" in
  *BUDGET_EN*) tag=en; text="memokit: the guard ran out of time checking this command; denied. Shorten or split the command." ;;
  *BUDGET_TR*) tag=tr; text="memokit: koruma bu komutu denetlerken süresi doldu; reddedildi. Komutu kısalt ya da parçalara böl." ;;
  *) exit 0 ;;
esac
printf 'x' >> "$TMPDIR/budget-$tag"
n=$(wc -c < "$TMPDIR/budget-$tag" | tr -d ' ')
if [ "$n" -eq 1 ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$text"
fi
exit 0
