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

# The handoff waits for running agents by ending its turn; while the Stop
# payload lists a running subagent (or any running task that is not a shell)
# that stop is not judged. Running shells are judged: the handoff must stop
# them or name the ones the user asked to keep (see SHELLS below).
# (Measured shapes: {"type":"shell","status":"running",...},
# {"type":"subagent","status":"running","agent_type":...}; [] when idle; a
# shell stopped with TaskStop is absent from the list.)
RUNNING="$(printf '%s' "$PAYLOAD" | jq -r '[.background_tasks? | arrays | .[] | objects | select(.status? == "running")] | length' 2>/dev/null)"
SHELLS="$(printf '%s' "$PAYLOAD" | jq -r '[.background_tasks? | arrays | .[] | objects | select(.status? == "running" and .type? == "shell")] | length' 2>/dev/null)"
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

PROG="$(cat "$MK_LIB_DIR/turn.jq" "$MK_LIB_DIR/handoff-close.jq" 2>/dev/null)" || exit 0
RES="$(mk_tr_jq "$TRANSCRIPT" "$PROG" -c --arg last "$LAST" --argjson closes "$CLOSES" \
  --argjson incs "$INCS" --argjson nopush "$NOPUSH" 2>/dev/null)" || exit 0
[ -n "$RES" ] || exit 0
[ "$(printf '%s' "$RES" | jq -r '.handoff' 2>/dev/null)" = "true" ] || exit 0

# Block at most once per handoff point and marker name. Measured (Claude Code
# 2.1.331): the stop after a Stop continuation already has stop_hook_active
# true, so that flag cannot tell "blocked before" from "continued by another
# Stop hook". The blocked point (its transcript line) is kept per session in
# the temp dir; a second stop for the same point passes, a new point blocks
# again. When the marker cannot be written the check fails open.
# Args: marker prefix, reason. Prints the block JSON, or nothing.
mk_hc_block_once() {
  local key session marker
  key="$(printf '%s' "$RES" | jq -r '.key // empty' 2>/dev/null)"
  case "$key" in ''|*[!0-9]*) return 0 ;; esac
  session="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // "unknown"' 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
  [ -n "$session" ] || session="unknown"
  marker="$(mk_tmp "$1-${session}")"
  # The temp dir can be shared: a marker that is a symlink, a FIFO or another
  # user's file is never read (a FIFO would hang the read) and never written;
  # the check fails open.
  if [ -L "$marker" ] || [ -e "$marker" ]; then
    { [ ! -L "$marker" ] && [ -f "$marker" ] && [ -O "$marker" ]; } || return 0
    [ "$(cat "$marker" 2>/dev/null)" = "$key" ] && return 0
  fi
  printf '%s' "$key" | _mk_state_write "$marker" 2>/dev/null || return 0
  jq -n --arg r "$2" '{decision: "block", reason: $r}'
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
