#!/usr/bin/env bash
# Antigravity hooks of memokit; the payload is read from stdin. bash 3.2-safe.
#   hook.sh open       SessionStart: the opening of a content project
#   hook.sh context    PreInvocation: the context warning
# Prints exactly one JSON object, {} when there is nothing to say. A hook never
# fails a session: any error is silent and the exit is 0.

exec 2>/dev/null
# Bytes of the transcript that are read; it can be hundreds of MB.
TAIL_BYTES=1048576
CODE_LINE='memokit: this project is managed in Claude Code; Antigravity support for code projects comes in a later version.'

mode="${1:-}"
# core/ is found from this script's own path, which is the file Antigravity runs.
self="${BASH_SOURCE[0]}"
case "$self" in */*) ;; *) self="./$self" ;; esac

# say TEXT -- TEXT as a system message.
say() {
  [ -n "$1" ] || return 0
  printf '%s' "$1" | jq -Rsc '{injectSteps: [{systemMessage: {systemMessage: .}}]}'
}

run_open() {
  local text status
  [ "$event" = "SessionStart" ] || return 0
  text="$(bash "$CORE_DIR/bin/memokit-state.sh" open --tool antigravity --dir "$cwd" --session "$session")"
  status=$?
  # 4: the config is invalid and the text is the line that says why.
  # 3: no content project; a code project above a content root does not hide it.
  case "$status" in
    0|4) say "$text" ;;
    3)
      # shellcheck source-path=SCRIPTDIR source=../lib/content.sh
      . "$CORE_DIR/lib/content.sh" || return 0
      if mkc_code_project "$cwd"; then say "$CODE_LINE"; fi
      ;;
  esac
}

# last_usage -- the context size of the last complete model record at the end of
# the transcript; the line being written and a cut first line are skipped.
last_usage() {
  tail -c "$TAIL_BYTES" -- "$transcript" |
    LC_ALL=C grep -aF '"input_tokens"' |
    jq -R -r 'fromjson?
      | select(type == "object" and .source == "MODEL")
      | ((.cache_read_tokens | numbers) // 0) as $cached
      | .input_tokens | numbers
      | . + $cached | floor' |
    tail -n 1
}

run_context() {
  local used
  [ "$event" = "PreInvocation" ] || return 0
  [ "${MEMOKIT_CONTEXT_OFF:-0}" != "1" ] || return 0
  [ -f "$transcript" ] || return 0
  # before the transcript is read: most folders are no content project
  # shellcheck source-path=SCRIPTDIR source=../lib/content.sh
  . "$CORE_DIR/lib/content.sh" || return 0
  mkc_root "$cwd" >/dev/null || return 0
  used="$(last_usage)"
  [ -n "$used" ] || return 0
  say "$(bash "$CORE_DIR/bin/memokit-context.sh" --tool antigravity --dir "$cwd" --session "$session" \
    --used "$used")"
}

run() {
  local fields
  case "$mode" in open|context) ;; *) return 0 ;; esac
  command -v jq >/dev/null || return 0
  CORE_DIR="$(CDPATH='' cd -- "${self%/*}/.." && pwd -P)" || return 0
  # A subagent's conversation is not its root conversation: nothing is said there.
  fields="$(jq -r 'if type != "object" or .conversationId != .rootConversationId then empty else
    "event=\(.hookEventName | strings | @sh)",
    "cwd=\(.cwd | strings | @sh)",
    "session=\(.conversationId | strings | @sh)",
    "transcript=\(.transcriptPath // "" | strings | @sh)"
    end')" || return 0
  event="" cwd="" session="" transcript=""
  eval "$fields"
  [ -n "$session" ] || return 0
  case "$cwd" in /*) ;; *) return 0 ;; esac
  case "$mode" in
    open) run_open ;;
    context) run_context ;;
  esac
}

out="$(run)"
if [ -z "$out" ]; then out='{}'; fi
printf '%s\n' "$out"
exit 0
