#!/usr/bin/env bash
# Codex hooks of memokit; the payload is read from stdin. bash 3.2-safe.
#   hook.sh open       SessionStart: the opening of a content or code project
#   hook.sh context    UserPromptSubmit, PostToolUse: the context warning
# Prints one JSON object or nothing. A hook never fails a session: any error is
# silent and the exit is 0.

exec 2>/dev/null
# Bytes of the transcript that are read; it can be hundreds of MB.
TAIL_BYTES=1048576

mode="${1:-}"
case "$mode" in open|context) ;; *) exit 0 ;; esac
command -v jq >/dev/null || exit 0

# core/ is found from this script's own path, which is the file Codex runs.
# PLUGIN_ROOT and CLAUDE_PLUGIN_ROOT are not read: both can be inherited from
# another process and name another copy.
self="${BASH_SOURCE[0]}"
case "$self" in */*) ;; *) self="./$self" ;; esac
CORE_DIR="$(CDPATH='' cd -- "${self%/*}/.." && pwd -P)" || exit 0

# A subagent's payload carries agent_id: nothing is said there.
fields="$(jq -r 'if type != "object" or .agent_id != null then empty else
  "event=\(.hook_event_name | strings | @sh)",
  "cwd=\(.cwd | strings | @sh)",
  "session=\(.session_id | strings | @sh)",
  "transcript=\(.transcript_path // "" | strings | @sh)"
  end')" || exit 0
event="" cwd="" session="" transcript=""
eval "$fields"
[ -n "$session" ] || exit 0
case "$cwd" in /*) ;; *) exit 0 ;; esac

# say TEXT [MESSAGE] -- TEXT as the additional context of this event; MESSAGE,
# when not empty, is shown to the user as systemMessage.
say() {
  [ -n "$1" ] || return 0
  printf '%s' "$1" | jq -Rsc --arg event "$event" --arg msg "${2:-}" \
    '{hookSpecificOutput: {hookEventName: $event, additionalContext: .}}
    + if $msg == "" then {} else {systemMessage: $msg} end'
}

run_open() {
  local text status notice=""
  [ "$event" = "SessionStart" ] || return 0
  text="$(bash "$CORE_DIR/bin/memokit-state.sh" open --tool codex --dir "$cwd" --session "$session")"
  status=$?
  # 4: the config is invalid and the text is the line that says why.
  # 3: no content project; a code project above a content root does not hide it.
  case "$status" in
    0|4)
      if [ "$status" -eq 0 ]; then
        notice="$(bash "$CORE_DIR/bin/memokit-roles.sh" notice --dir "$cwd" --tool codex)" || notice=""
      fi
      say "$text" "$notice"
      ;;
    3)
      text="$(bash "$CORE_DIR/bin/memokit-code-open.sh" --tool codex --dir "$cwd")"
      case $? in
        0)
          notice="$(bash "$CORE_DIR/bin/memokit-roles.sh" notice --dir "$cwd" --tool codex)" || notice=""
          say "$text" "$notice"
          ;;
        4) say "$text" ;;
      esac
      ;;
  esac
}

# last_usage -- "TOKENS WINDOW" of the last complete token_count record at the
# end of the transcript; the line being written and a cut first line are skipped.
last_usage() {
  tail -c "$TAIL_BYTES" -- "$transcript" |
    LC_ALL=C grep -aF '"token_count"' |
    jq -R -r 'fromjson?
      | select(type == "object" and .type == "event_msg")
      | .payload | objects | select(.type == "token_count")
      | .info | objects
      | ((.model_context_window | numbers | floor | tostring) // "") as $window
      | .last_token_usage | objects | .input_tokens | numbers
      | "\(floor) \($window)"' |
    tail -n 1
}

run_context() {
  local usage used window
  case "$event" in UserPromptSubmit|PostToolUse) ;; *) return 0 ;; esac
  [ "${MEMOKIT_CONTEXT_OFF:-0}" != "1" ] || return 0
  [ -f "$transcript" ] || return 0
  # before the transcript is read: most folders are no memokit project
  # shellcheck source-path=SCRIPTDIR source=../lib/content.sh
  . "$CORE_DIR/lib/content.sh" || return 0
  mkc_root "$cwd" >/dev/null || mkc_code_project "$cwd" || return 0
  usage="$(last_usage)"
  [ -n "$usage" ] || return 0
  used="${usage%% *}"
  window="${usage#* }"
  say "$(bash "$CORE_DIR/bin/memokit-context.sh" --tool codex --dir "$cwd" --session "$session" \
    --used "$used" ${window:+--window "$window"})"
}

case "$mode" in
  open) run_open ;;
  context) run_context ;;
esac
exit 0
