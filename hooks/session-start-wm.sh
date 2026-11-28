#!/usr/bin/env bash
# SessionStart hook: inject WORKING-MODEL.md in two parts, each its own
# additionalContext. Usage: session-start-wm.sh 1|2. Part 1 is everything
# before the "## §7" heading line (title, §1-§6), part 2 is that heading line
# and everything after it (§7 onward). The heading is found by text, so edits
# to WORKING-MODEL.md keep working.
#
# Why a separate hook: above 10,000 characters Claude Code saves a hook's
# additionalContext to a file and shows the model only a ~2 KB preview. The limit is
# per hook output, so session-start.sh keeps STATE and the notices, and the
# working model goes out in two outputs of its own, both under the limit.
#
# Active exactly where session-start.sh injects: the mk_active gate (no
# .claude/memokit.json -> silent exit 0, no init hint, that is session-start.sh's
# job); the matcher in hooks.json is shared, so compact is covered too. A
# missing WORKING-MODEL.md, an unknown part or a jq failure prints nothing
# (as session-start.sh did for a missing file). MUST NEVER BLOCK THE SESSION.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active || exit 0

part="${1:-}"
case "$part" in 1|2) ;; *) exit 0 ;; esac
wm="$MK_HOOKS_DIR/../WORKING-MODEL.md"
[ -f "$wm" ] || exit 0

nl=$'\n'
if [ "$part" = 1 ]; then
  body="$(awk '/^## §7( |$)/ { exit } { print }' "$wm")"
else
  body="$(awk '/^## §7( |$)/ { p = 1 } p { print }' "$wm")"
fi
[ -n "$body" ] || exit 0

jq -n --arg ctx "[memokit WORKING-MODEL ${part}/2]${nl}${nl}${body}" \
  '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $ctx}}' 2>/dev/null
exit 0
