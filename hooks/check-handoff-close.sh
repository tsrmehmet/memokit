#!/usr/bin/env bash
# Stop hook: block a turn that ran /memokit:handoff but did not close it.
#
# A turn is a handoff turn when, inside the current turn, the model called the
# Skill tool for memokit:handoff or the user typed the /memokit:handoff slash
# command. After that point the turn must hold (a) the closing sentence or a
# NOT-complete marker and (b) a PushNotification call or the "unavailable"
# line. Judging lives in lib/handoff-close.jq (+ lib/turn.jq); shared helpers
# in lib/stop-check.sh. The transcript can lag at Stop, so a push is also seen
# through the send time that mark-push.sh (a PostToolUse hook) records: a time
# at or after the handoff point counts as the push. Both languages are accepted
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

# The handoff waits for running agents by ending its turn; while the Stop
# payload lists a running subagent (or any running task that is not a shell)
# that stop is not judged. Running shells are judged: the handoff must stop
# them or name the ones the user asked to keep (see SHELLS below).
# shellcheck source-path=SCRIPTDIR source=lib/stop-check.sh
. "$MK_LIB_DIR/stop-check.sh"
RUNNING="$(mk_sc_running "$PAYLOAD")"
SHELLS="$(mk_sc_running "$PAYLOAD" shell)"
case "$RUNNING" in ''|0) RUNNING=0 ;; esac
case "$SHELLS" in ''|*[!0-9]*) SHELLS=0 ;; esac
[ "$RUNNING" = "$SHELLS" ] || exit 0
TRANSCRIPT="$(printf '%s' "$PAYLOAD" | jq -r '.transcript_path // empty' 2>/dev/null)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] || exit 0
# Cheap exit: no handoff Skill call and no typed /memokit:handoff command in
# the transcript (the bare name also sits in every skill listing).
grep -q -F -e '"skill":"memokit:handoff"' -e '<command-name>/memokit:handoff</command-name>' "$TRANSCRIPT" 2>/dev/null || exit 0

# shellcheck source-path=SCRIPTDIR source=lib/transcript.sh
. "$MK_LIB_DIR/transcript.sh"

LAST="$(printf '%s' "$PAYLOAD" | jq -r '.last_assistant_message // "" | if type == "string" then . else "" end' 2>/dev/null)"

CLOSES="$(jq -nc --arg a "$(mk_sc_lang en MK_T_HC_CLOSE)" --arg b "$(mk_sc_lang tr MK_T_HC_CLOSE)" '[$a,$b]|map(select(length>0))')"
INCS="$(jq -nc --arg a "$(mk_sc_lang en MK_T_HC_INCOMPLETE)" --arg b "$(mk_sc_lang tr MK_T_HC_INCOMPLETE)" '[$a,$b]|map(select(length>0))')"
NOPUSH="$(jq -nc --arg a "$(mk_sc_lang en MK_T_HC_NOPUSH)" --arg b "$(mk_sc_lang tr MK_T_HC_NOPUSH)" '[$a,$b]|map(select(length>0))')"

PROG="$(cat "$MK_LIB_DIR/turn.jq" "$MK_LIB_DIR/handoff-close.jq" 2>/dev/null)" || exit 0
RES="$(mk_tr_jq "$TRANSCRIPT" "$PROG" -c --arg last "$LAST" --argjson closes "$CLOSES" \
  --argjson incs "$INCS" --argjson nopush "$NOPUSH" 2>/dev/null)" || exit 0
[ -n "$RES" ] || exit 0
[ "$(printf '%s' "$RES" | jq -r '.handoff' 2>/dev/null)" = "true" ] || exit 0

# Block at most once per handoff point and marker name (mk_sc_block_once: the
# blocked point is its transcript line). Args: marker prefix, reason.
SESSION="$(mk_sc_session "$PAYLOAD")"
mk_hc_block_once() {
  mk_sc_block_once "$1" "$SESSION" "$(printf '%s' "$RES" | jq -r '.key // empty' 2>/dev/null)" "$2"
}

# Only shells run (no subagent): the handoff stops them or names the ones the
# user asked to keep. The reply holds one line per running shell that starts
# with "kept running at user's request:" (after blanks, a list dash or star and
# a backtick); the phrase elsewhere in a line (an echoed checklist) is no line. Fewer lines: one block per handoff point (own marker,
# so it never suppresses the close check); the stops after it pass, the
# handoff may be waiting for a self-ending shell. Every shell kept: nothing is
# waited for, so the close check below runs as for an idle handoff.
if [ "$SHELLS" -gt 0 ]; then
  KEPT="$(printf '%s' "$LAST" | jq -Rrs 'gsub("\u2019"; "'"'"'") | split("\n") | map(select(test("^\\s*([-*]\\s+)?`?kept running at user'"'"'s request:"))) | length' 2>/dev/null)"
  case "$KEPT" in ''|*[!0-9]*) KEPT=0 ;; esac
  if [ "$KEPT" -lt "$SHELLS" ]; then
    mk_hc_block_once handoff-shells "$(mk_msg HC_SHELLS "$SHELLS")"
    exit 0
  fi
fi

NEED_CLOSE=0; NEED_PUSH=0
[ "$(printf '%s' "$RES" | jq -r '.close' 2>/dev/null)" = "true" ] || NEED_CLOSE=1
[ "$(printf '%s' "$RES" | jq -r '.push' 2>/dev/null)" = "true" ] || NEED_PUSH=1
# The transcript is written in batches and may lag at Stop, so a push that was
# the handoff's last tool call can be missing from it. mark-push.sh records the
# send time per session; a push sent at or after the handoff point counts. No
# usable handoff-point time or marker: not counted.
if [ "$NEED_PUSH" -eq 1 ]; then
  START="$(printf '%s' "$RES" | jq -r '.start // empty' 2>/dev/null)"
  SENT="$(mk_sc_push_sent "$SESSION")"
  case "$START" in ''|*[!0-9]*) ;; *)
    case "$SENT" in '') ;; *) [ "$SENT" -ge "$START" ] && NEED_PUSH=0 ;; esac ;;
  esac
fi

REASON=""
if [ "$NEED_CLOSE" -eq 1 ] && [ "$NEED_PUSH" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_BOTH "$(mk_msg HC_CLOSE)" "$(mk_msg HC_INCOMPLETE)" "$(mk_msg HC_NOPUSH)")"
elif [ "$NEED_CLOSE" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_CLOSE "$(mk_msg HC_CLOSE)" "$(mk_msg HC_INCOMPLETE)")"
elif [ "$NEED_PUSH" -eq 1 ]; then
  REASON="$(mk_msg HC_BLOCK_PUSH "$(mk_msg HC_NOPUSH)")"
fi
[ -n "$REASON" ] || exit 0

mk_hc_block_once handoff-close "$REASON"
exit 0
