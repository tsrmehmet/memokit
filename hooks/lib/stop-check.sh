#!/usr/bin/env bash
# Helpers shared by the Stop checks that judge a transcript turn
# (check-handoff-close.sh, check-push-wait.sh). Sourced after common.sh, never
# executed. bash 3.2 and jq only. Every function fails open: on any trouble it
# prints nothing, so the caller's check passes.

# mk_sc_lang LANG VAR -- one message value (e.g. MK_T_HC_NOPUSH) in a given
# language, read in a subshell so the configured language's templates stay
# loaded.
mk_sc_lang() {
  ( # shellcheck disable=SC1090
    . "$MK_HOOKS_DIR/messages/$1.sh" 2>/dev/null || exit 0
    printf '%s' "${!2:-}" )
}

# mk_sc_running PAYLOAD [TYPE] -- number of running background tasks in a Stop
# payload; with TYPE (e.g. shell) only those of that type. Prints an empty
# string when jq fails. (Measured shapes: {"type":"shell","status":"running",
# ...}, {"type":"subagent","status":"running","agent_type":...}; [] when idle;
# a shell stopped with TaskStop is absent from the list.)
mk_sc_running() {
  printf '%s' "$1" | jq -r --arg t "${2:-}" \
    '[.background_tasks? | arrays | .[] | objects | select(.status? == "running" and ($t == "" or .type? == $t))] | length' 2>/dev/null
}

# mk_sc_session PAYLOAD -- the session id made safe for a file name.
mk_sc_session() {
  local s
  s="$(printf '%s' "$1" | jq -r '.session_id // "unknown"' 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
  [ -n "$s" ] || s="unknown"
  printf '%s' "$s"
}

# mk_sc_block_once PREFIX SESSION KEY REASON -- block at most once per KEY: the
# blocked key (a transcript line number) is kept per session in the temp dir
# under PREFIX-SESSION; a second stop for the same key passes, a new key
# blocks again. stop_hook_active cannot tell "blocked before" from "continued
# by another Stop hook" (measured, Claude Code 2.1.331). A marker that is a
# symlink, a FIFO or another user's file is never read (a FIFO would hang the
# read) and never written. A key that is not all digits, or a marker that
# cannot be written: fail open. Prints the block JSON, or nothing.
mk_sc_block_once() {
  local marker
  case "$3" in ''|*[!0-9]*) return 0 ;; esac
  marker="$(mk_tmp "$1-$2")"
  if [ -L "$marker" ] || [ -e "$marker" ]; then
    { [ ! -L "$marker" ] && [ -f "$marker" ] && [ -O "$marker" ]; } || return 0
    [ "$(cat "$marker" 2>/dev/null)" = "$3" ] && return 0
  fi
  printf '%s' "$3" | _mk_state_write "$marker" 2>/dev/null || return 0
  jq -n --arg r "$4" '{decision: "block", reason: $r}'
}

# mk_sc_push_sent SESSION -- the epoch seconds mark-push.sh recorded for the
# session's last push. The transcript is written in batches and may lag at
# Stop, so a push that was the last tool call can be missing from it. Prints
# nothing when the marker is missing, unsafe (symlink, FIFO, another user's
# file) or not all digits. Callers compare it in whole seconds (macOS date has
# no sub-second format).
mk_sc_push_sent() {
  local f v
  f="$(mk_tmp "push-sent-$1")"
  if [ ! -L "$f" ] && [ -f "$f" ] && [ -O "$f" ]; then
    v="$(cat "$f" 2>/dev/null)"
    case "$v" in ''|*[!0-9]*) ;; *) printf '%s' "$v" ;; esac
  fi
  return 0
}
