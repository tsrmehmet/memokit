#!/usr/bin/env bash
# PostToolUse (PushNotification) hook: record when a push was sent.
#
# Why it exists: Claude Code writes the session transcript in batches, so a
# Stop hook can run before the last batch (the PushNotification call, its
# result and the final text) is on disk. check-push-wait.sh and
# check-handoff-close.sh then cannot see a push that was the last tool call.
# This hook writes the send time (epoch seconds) to a per-session file in the
# temp dir; check-push-wait.sh counts a push as sent when that time is at or
# after the turn start, check-handoff-close.sh when it is at or after the
# handoff point.
#
# Not a guard: it never blocks and prints nothing; every failure (no memokit,
# no jq, an unsafe marker file, a failed write) ends in a silent exit 0.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
[ -z "$PAYLOAD" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

# A subagent's push (the payload carries an agent_id) is not the turn's push.
AGENT="$(printf '%s' "$PAYLOAD" | jq -r '.agent_id? | strings' 2>/dev/null)"
[ -z "$AGENT" ] || exit 0

SESSION="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // "unknown"' 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
[ -n "$SESSION" ] || SESSION="unknown"
MARKER="$(mk_tmp "push-sent-${SESSION}")"
# A marker that is a symlink, a FIFO or another user's file is never written.
if [ -L "$MARKER" ] || [ -e "$MARKER" ]; then
  { [ ! -L "$MARKER" ] && [ -f "$MARKER" ] && [ -O "$MARKER" ]; } || exit 0
fi
NOW="$(date -u +%s 2>/dev/null)"
case "$NOW" in ''|*[!0-9]*) exit 0 ;; esac
printf '%s' "$NOW" | _mk_state_write "$MARKER" 2>/dev/null
exit 0
