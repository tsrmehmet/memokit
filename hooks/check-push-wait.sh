#!/usr/bin/env bash
# Stop hook: block a turn that ends waiting for the user without a phone push.
#
# WORKING-MODEL §2 "Push on wait": a turn that ends waiting for the user sends
# one PushNotification before its final text. This check enforces it once per
# turn. A turn starts at a human turn start or at a task-notification record.
# It is judged when it holds no PushNotification call and no no-push line
# ("PushNotification unavailable" / "PushNotification yok") and either the
# last paragraph of last_assistant_message contains a "?" or the turn ran at
# least notify.pushAfterSeconds (0 = only the question test). Left alone: a
# turn with a handoff point (check-handoff-close.sh owns it), a stop while a
# background task runs (the turn is waiting for it), notify.pushOnWait false.
# Judging lives in lib/push-wait.jq (+ lib/turn.jq). The transcript can lag at
# Stop, so a push is also seen through the send time that mark-push.sh (a
# PostToolUse hook) records: a time at or after the turn start counts.
#
# Not a guard: every failure (no jq, no or unreadable transcript, bad JSON, an
# unparsable timestamp) ends in a silent exit 0.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_debug_dump "check-push-wait" "$PAYLOAD"
mk_load_config || exit 0
[ "${MK_NOTIFY_PUSH_ON_WAIT:-1}" = "1" ] || exit 0

[ -z "$PAYLOAD" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

# A stop while a background task runs is the turn waiting for it (same
# expression as check-handoff-close.sh).
RUNNING="$(printf '%s' "$PAYLOAD" | jq -r '[.background_tasks? | arrays | .[] | objects | select(.status? == "running")] | length' 2>/dev/null)"
case "$RUNNING" in ''|0) ;; *) exit 0 ;; esac
TRANSCRIPT="$(printf '%s' "$PAYLOAD" | jq -r '.transcript_path // empty' 2>/dev/null)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] || exit 0

LAST="$(printf '%s' "$PAYLOAD" | jq -r '.last_assistant_message // "" | if type == "string" then . else "" end' 2>/dev/null)"
# Question: a "?" in the last paragraph (the text after the last blank line).
QUESTION="$(printf '%s' "$PAYLOAD" | jq -r '(.last_assistant_message? // "") | if type == "string" then sub("\\s+$"; "") else "" end
  | [splits("\n[ \t]*\n")] | (.[-1] // "") | if contains("?") then "1" else "0" end' 2>/dev/null)"
AFTER="${MK_NOTIFY_PUSH_AFTER:-120}"
case "$AFTER" in ''|*[!0-9]*) exit 0 ;; esac
# Nothing to judge without a question or a duration limit: skip the transcript.
[ "$QUESTION" = "1" ] || [ "$AFTER" -gt 0 ] || exit 0

# shellcheck source-path=SCRIPTDIR source=lib/transcript.sh
. "$MK_LIB_DIR/transcript.sh"

# One message value in a given language, read in a subshell so the configured
# language's templates stay loaded.
mk_pw_lang() {
  ( # shellcheck disable=SC1090
    . "$MK_HOOKS_DIR/messages/$1.sh" 2>/dev/null || exit 0
    printf '%s' "${!2:-}" )
}
NOPUSH="$(jq -nc --arg a "$(mk_pw_lang en MK_T_HC_NOPUSH)" --arg b "$(mk_pw_lang tr MK_T_HC_NOPUSH)" '[$a,$b]|map(select(length>0))')"

PROG="$(cat "$MK_LIB_DIR/turn.jq" "$MK_LIB_DIR/push-wait.jq" 2>/dev/null)" || exit 0
RES="$(mk_tr_jq "$TRANSCRIPT" "$PROG" -c --arg last "$LAST" --argjson nopush "$NOPUSH" 2>/dev/null)" || exit 0
[ -n "$RES" ] || exit 0
[ "$(printf '%s' "$RES" | jq -r '.handoff' 2>/dev/null)" = "false" ] || exit 0
[ "$(printf '%s' "$RES" | jq -r '.push' 2>/dev/null)" = "false" ] || exit 0
SESSION="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // "unknown"' 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
[ -n "$SESSION" ] || SESSION="unknown"
START="$(printf '%s' "$RES" | jq -r '.start // empty' 2>/dev/null)"

# The transcript is written in batches and may lag at Stop, so a push that was
# the turn's last tool call can be missing from it. mark-push.sh records the
# send time per session; a push sent at or after the turn start counts. No
# turn start, or a marker that is missing, unsafe (symlink, FIFO, another
# user's file) or not all digits: not counted. The compare is in whole seconds
# (macOS date has no sub-second format), so a push in the same second as a
# following task-notification counts for the new turn (fail-open).
PUSHED="$(mk_tmp "push-sent-${SESSION}")"
if [ ! -L "$PUSHED" ] && [ -f "$PUSHED" ] && [ -O "$PUSHED" ]; then
  SENT="$(cat "$PUSHED" 2>/dev/null)"
  case "$START" in ''|*[!0-9]*) ;; *)
    case "$SENT" in ''|*[!0-9]*) ;; *)
      [ "$SENT" -ge "$START" ] && exit 0 ;;
    esac ;;
  esac
fi
KEY="$(printf '%s' "$RES" | jq -r '.key // empty' 2>/dev/null)"
case "$KEY" in ''|*[!0-9]*) exit 0 ;; esac

if [ "$QUESTION" != "1" ]; then
  # Long turn: stop time minus the turn-start record's timestamp. No usable
  # timestamp: not judged.
  case "$START" in ''|*[!0-9]*) exit 0 ;; esac
  NOW="$(date -u +%s 2>/dev/null)"
  case "$NOW" in ''|*[!0-9]*) exit 0 ;; esac
  [ $((NOW - START)) -ge "$AFTER" ] || exit 0
fi

# Block at most once per turn start: the blocked start (its transcript line)
# is kept per session in the temp dir, in a file of its own (never the
# handoff check's); a second stop for the same start passes, a new turn start
# blocks again. stop_hook_active cannot tell "blocked before" from "continued
# by another Stop hook" (see check-handoff-close.sh). When the marker cannot
# be written the check fails open.
MARKER="$(mk_tmp "push-wait-${SESSION}")"
# A marker that is a symlink, a FIFO or another user's file is never read and
# never written; the check fails open.
if [ -L "$MARKER" ] || [ -e "$MARKER" ]; then
  { [ ! -L "$MARKER" ] && [ -f "$MARKER" ] && [ -O "$MARKER" ]; } || exit 0
  [ "$(cat "$MARKER" 2>/dev/null)" = "$KEY" ] && exit 0
fi
printf '%s' "$KEY" | _mk_state_write "$MARKER" 2>/dev/null || exit 0
jq -n --arg r "$(mk_msg PW_BLOCK "$(mk_msg HC_NOPUSH)")" '{decision: "block", reason: $r}'
exit 0
