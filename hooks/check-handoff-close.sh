#!/usr/bin/env bash
# Stop hook: block a turn that ran /memokit:handoff but did not close it.
#
# A turn is a handoff turn when, inside the current turn, the model called the
# Skill tool for memokit:handoff or the user typed the /memokit:handoff slash
# command. After that point the turn must hold (a) the closing sentence or a
# NOT-complete marker and (b) a PushNotification call or the "unavailable"
# line. Judging lives in lib/handoff-close.jq. Both languages are accepted
# whatever the configured one; the block message quotes the configured one.
#
# Not a guard: every failure (no jq, no or unreadable transcript, bad JSON)
# ends in a silent exit 0.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_debug_dump "check-handoff-close" "$PAYLOAD"
mk_load_config || exit 0

[ -z "$PAYLOAD" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

# The handoff waits for running agents and shells by ending its turn; while the
# Stop payload lists a running background task that stop is not judged.
# (Measured shapes: {"type":"shell","status":"running",...},
# {"type":"subagent","status":"running","agent_type":...}; [] when idle.)
RUNNING="$(printf '%s' "$PAYLOAD" | jq -r '[.background_tasks? | arrays | .[] | objects | select(.status? == "running")] | length' 2>/dev/null)"
case "$RUNNING" in ''|0) ;; *) exit 0 ;; esac
TRANSCRIPT="$(printf '%s' "$PAYLOAD" | jq -r '.transcript_path // empty' 2>/dev/null)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] || exit 0
# Cheap exit: no handoff Skill call and no typed /memokit:handoff command in
# the transcript (the bare name also sits in every skill listing).
grep -q -F -e '"skill":"memokit:handoff"' -e '<command-name>/memokit:handoff</command-name>' "$TRANSCRIPT" 2>/dev/null || exit 0

# shellcheck source-path=SCRIPTDIR source=lib/transcript.sh
. "$MK_LIB_DIR/transcript.sh"

LAST="$(printf '%s' "$PAYLOAD" | jq -r '.last_assistant_message // "" | if type == "string" then . else "" end' 2>/dev/null)"

# One message value in a given language, read in a subshell so the configured
# language's templates stay loaded.
mk_hc_lang() {
  ( # shellcheck disable=SC1090
    . "$MK_HOOKS_DIR/messages/$1.sh" 2>/dev/null || exit 0
    printf '%s' "${!2:-}" )
}
CLOSES="$(jq -nc --arg a "$(mk_hc_lang en MK_T_HC_CLOSE)" --arg b "$(mk_hc_lang tr MK_T_HC_CLOSE)" '[$a,$b]|map(select(length>0))')"
INCS="$(jq -nc --arg a "$(mk_hc_lang en MK_T_HC_INCOMPLETE)" --arg b "$(mk_hc_lang tr MK_T_HC_INCOMPLETE)" '[$a,$b]|map(select(length>0))')"
NOPUSH="$(jq -nc --arg a "$(mk_hc_lang en MK_T_HC_NOPUSH)" --arg b "$(mk_hc_lang tr MK_T_HC_NOPUSH)" '[$a,$b]|map(select(length>0))')"

PROG="$(cat "$MK_LIB_DIR/handoff-close.jq" 2>/dev/null)" || exit 0
RES="$(mk_tr_jq "$TRANSCRIPT" "$PROG" -c --arg last "$LAST" --argjson closes "$CLOSES" \
  --argjson incs "$INCS" --argjson nopush "$NOPUSH" 2>/dev/null)" || exit 0
[ -n "$RES" ] || exit 0
[ "$(printf '%s' "$RES" | jq -r '.handoff' 2>/dev/null)" = "true" ] || exit 0
NEED_CLOSE=0; NEED_PUSH=0
[ "$(printf '%s' "$RES" | jq -r '.close' 2>/dev/null)" = "true" ] || NEED_CLOSE=1
[ "$(printf '%s' "$RES" | jq -r '.push' 2>/dev/null)" = "true" ] || NEED_PUSH=1

REASON=""
if [ "$NEED_CLOSE" -eq 1 ] && [ "$NEED_PUSH" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_BOTH "$(mk_msg HC_CLOSE)" "$(mk_msg HC_INCOMPLETE)" "$(mk_msg HC_NOPUSH)")"
elif [ "$NEED_CLOSE" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_CLOSE "$(mk_msg HC_CLOSE)" "$(mk_msg HC_INCOMPLETE)")"
elif [ "$NEED_PUSH" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_PUSH "$(mk_msg HC_NOPUSH)")"
fi
[ -n "$REASON" ] || exit 0

# Block at most once per handoff point. Measured (Claude Code 2.1.331): the
# stop after a Stop continuation already has stop_hook_active true, so that
# flag cannot tell "blocked before" from "continued by another Stop hook".
# The blocked point (its transcript line) is kept per session in the temp
# dir; a second stop for the same point passes, a new point blocks again.
# When the marker cannot be written the check fails open.
KEY="$(printf '%s' "$RES" | jq -r '.key // empty' 2>/dev/null)"
case "$KEY" in ''|*[!0-9]*) exit 0 ;; esac
SESSION="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // "unknown"' 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
[ -n "$SESSION" ] || SESSION="unknown"
MARKER="$(mk_tmp "handoff-close-${SESSION}")"
# The temp dir can be shared: a marker that is a symlink, a FIFO or another
# user's file is never read (a FIFO would hang the read) and never written;
# the check fails open.
if [ -L "$MARKER" ] || [ -e "$MARKER" ]; then
  { [ ! -L "$MARKER" ] && [ -f "$MARKER" ] && [ -O "$MARKER" ]; } || exit 0
  [ "$(cat "$MARKER" 2>/dev/null)" = "$KEY" ] && exit 0
fi
printf '%s' "$KEY" | _mk_state_write "$MARKER" 2>/dev/null || exit 0
jq -n --arg r "$REASON" '{decision: "block", reason: $r}'
exit 0
