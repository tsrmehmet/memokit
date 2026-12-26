#!/usr/bin/env bash
# The adapter in front of every hook (hooks.json): adapter.sh HOOK [ARGS...].
# HOOK is a file name in this folder (a path is cut to its basename), run with
# this bash: a copy of the plugin may have lost the hook's exec bit.
#
# Claude Code: payload, answer, stderr and exit code pass through unchanged.
# For another tool a guard's whole run also has one deadline (arm below).
# Copilot and Grok Build ("cursor") get their payloads translated to Claude
# Code's shape, so the hooks and guards stay as they are. The tool is read from
# the payload only, never from the environment; unknown means Claude Code.
set -u
# one clock for the whole run: hooks.json ends a guard after 5 s
SECONDS=0

dir="${BASH_SOURCE[0]%/*}"
[ "$dir" != "${BASH_SOURCE[0]}" ] || dir="."
hook="${1##*/}"
shift

# A patch is split into at most this many files; after this many seconds from
# the start no further one is judged.
MAX_FILES=20
MAX_SECONDS=3
# Lines holding "***" cost a regex each (about 0.2 ms): over this, deny unread.
MAX_MARKS=2000

# The text tests run under LC_ALL=C: in bash 3.2 one invalid byte otherwise
# hides every match of a regex.
has_sign() {
  local LC_ALL=C re='"cursor_version"|"timestamp"'
  [[ $p =~ $re ]]
}
has_patch() {
  local LC_ALL=C re='\*\*\* Begin Patch'
  [[ $q =~ $re ]]
}

# The "x" keeps trailing newlines. Both this and run_hook copy the payload under
# LC_ALL=C: bash 3.2 is several times slower on a large one in a UTF-8 locale.
read_payload() {
  local LC_ALL=C
  p="$(cat; printf x)"
  p="${p%x}"
}
read_payload

guard=0
case "$hook" in guard-*.sh) guard=1 ;; esac

# switched_off -- the user turned this guard off.
switched_off() {
  case "$hook" in
    guard-destructive.sh) [ "${MEMOKIT_CAREFUL_OFF:-0}" = 1 ] || [ "${MEMOKIT_GUARD_OFF:-0}" = 1 ] ;;
    *) [ "${MEMOKIT_GUARD_OFF:-0}" = 1 ] ;;
  esac
}

# One deadline for a guard's whole run: hooks.json ends it after 5 s and the
# call then goes on unjudged. A child has its own 3.3 s, but the adapter's jq
# steps and several children together can be slower: after MK_AD_WALL s the
# budget library (the guards' own) prints the only deny. Armed for another tool
# and a guard that is on, never for Claude Code; disarm_elsewhere ends it in a
# project without memokit.
MK_AD_WALL=3.6
MK_AD_CPU=5
armed=0

# arm -- starts the deadline. Before the project is known, as the guards do:
# the lookup (git, jq) can stall too.
arm() {
  mk_budget_arm "$MK_AD_WALL" "$MK_AD_CPU" ADAPTER_BUDGET_STATIC ADAPTER_BUDGET_STATIC
  # the library's EXIT trap always exits 0; a child's exit code must stay
  trap '[ -z "$MK_BUDGET_WD" ] || kill "$MK_BUDGET_WD" 2>/dev/null' EXIT
  armed=1
}
# disarm_elsewhere -- ends the deadline when memokit is not active here. The
# payload (translated: a subagent's snapshot goes by the parent's session_id)
# is read only when it can change the answer: a copy of a large one costs time.
disarm_elsewhere() {
  local LC_ALL=C
  local from=""
  if [ "${meta%%:*}" = sub ] || [ -z "${CLAUDE_PROJECT_DIR:-}" ]; then from="$q"; fi
  mk_resolve_root "$from"
  if mk_active; then return 0; fi
  # ignored until the watchdog is gone: one that just fired must not end this run
  trap '' TERM XCPU
  kill "$MK_BUDGET_WD" 2>/dev/null
  wait "$MK_BUDGET_WD" 2>/dev/null
  trap - TERM XCPU EXIT
  armed=0
}
# Before anything is printed, once the text is ready, so the deadline never adds
# a second answer.
decided() { [ "$armed" = 0 ] || mk_budget_decided; }

# unreadable_deny -- the deny for an unreadable payload, where memokit is
# active. No jq here: it is what failed.
unreadable_deny() {
  (
    LC_ALL=C
    # shellcheck source-path=SCRIPTDIR source=lib/common.sh
    . "$dir/lib/common.sh"
    mk_resolve_root "$p"
    re='"cwd"[[:space:]]*:[[:space:]]*"([^"\\]*)"'
    if [ -z "$MK_ROOT" ] && [[ $p =~ $re ]]; then
      # shellcheck disable=SC2030  # for this subshell only
      CLAUDE_PROJECT_DIR="${BASH_REMATCH[1]}"
      mk_resolve_root "$p"
    fi
    mk_active || exit 0
    mk_load_messages "$(mk_lang_guess)"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$(mk_msg ADAPTER_UNREADABLE_STATIC)"
  )
}

# unreadable -- the payload looks like another tool's and jq did not read it: a
# guard cannot judge it, so it denies where memokit is active. Any other hook
# stays out (a subagent's prompt must never reach the approval hook). Ends the
# adapter.
unreadable() {
  local out rc
  [ "$guard" = 1 ] || exit 0
  if switched_off; then exit 0; fi
  out="$(unreadable_deny)"
  rc=$?
  decided
  [ -z "$out" ] || printf '%s\n' "$out"
  exit "$rc"
}

MK_TOOL=claude
if has_sign; then
  # Only a top-level key decides.
  case "$({ LC_ALL=C; printf '%s' "$p" 2>/dev/null; } | jq -r 'if type != "object" then "claude" elif has("cursor_version") then "cursor" elif has("timestamp") and (has("permission_mode") | not) then "copilot" else "claude" end' 2>/dev/null)" in
    claude) ;;
    cursor) MK_TOOL=cursor ;;
    copilot) MK_TOOL=copilot ;;
    *) unreadable ;;
  esac
fi
export MK_TOOL

# Before the adapter's own jq steps on the payload. Uncovered: reading the
# payload and telling the tool apart (the jq above).
if [ "$MK_TOOL" != claude ] && [ "$guard" = 1 ] && ! switched_off; then
  # shellcheck source-path=SCRIPTDIR source=lib/common.sh
  . "$dir/lib/common.sh"
  # shellcheck source-path=SCRIPTDIR source=lib/budget.sh
  . "$dir/lib/budget.sh"
  arm
fi

# run_hook PAYLOAD [ARGS...] -- the locale change stays on the writing side of
# the pipe: the hook keeps the caller's.
run_hook() {
  { LC_ALL=C; printf '%s' "$1" 2>/dev/null; } | "$BASH" "$dir/$hook" "${@:2}"
}

if [ "$MK_TOOL" = claude ]; then
  # run_hook's pipe written out: handing $p to a function costs a copy.
  { LC_ALL=C; printf '%s' "$p" 2>/dev/null; } | "$BASH" "$dir/$hook" "$@"
  exit
fi

# These read Claude Code's transcript or temp tree and cannot run elsewhere.
case "$hook" in
  check-context-budget.sh|check-handoff-close.sh|check-push-wait.sh|check-subagent-background.sh|check-subagent-scratch.sh) exit 0 ;;
esac

# First line: "sub:EVENT" or "main:EVENT"; second: the translated payload. A
# subagent's session_id becomes the main session's, whose config snapshot and
# approval codes apply.
# Copilot's create and edit tools (Write, Edit) name their file in "path": it
# becomes file_path, absolute by cwd. A "+" before the first line: the payload
# had another field a guard reads (file_path, notebook_path, command), so it is
# judged as it came too, and nothing that was denied passes.
out="$({ LC_ALL=C; printf '%s' "$p" 2>/dev/null; } | jq -r --arg tool "$MK_TOOL" --arg guard "$guard" '
  (if $tool == "cursor" then
     (if (.hook_event_name | type) == "string" then
        .hook_event_name |= ({preToolUse:"PreToolUse", postToolUse:"PostToolUse", postToolUseFailure:"PostToolUseFailure", stop:"Stop", subagentStop:"SubagentStop", sessionStart:"SessionStart", preCompact:"PreCompact", beforeSubmitPrompt:"UserPromptSubmit"}[.] // .)
      else . end)
     | (if .tool_name == "Shell" then .tool_name = "Bash"
        # the guards know no Delete; to them it is an Edit of that file
        elif .tool_name == "Delete" and $guard == "1" then .tool_name = "Edit"
        else . end)
   else . end)
  | . as $in
  | (if $tool == "copilot" and (.tool_name as $n | any("Edit", "Write", "MultiEdit", "NotebookEdit"; . == $n))
        and (.tool_input | type) == "object" and (.tool_input.path | type) == "string" and .tool_input.path != "" then
       .tool_input.file_path = (.tool_input.path as $f
         | if ($f | startswith("/")) or (.cwd // "") == "" then $f else .cwd + "/" + $f end)
     else . end)
  | (. != $in and ($in.tool_input | has("file_path") or has("notebook_path") or has("command"))) as $both
  | ((.agent_id // "") != "") as $sub
  | (if $sub and (.parent_agent_id // "") != "" then .session_id = .parent_agent_id else . end)
  | (if $both then "+" else "" end) + (if $sub then "sub:" else "main:" end) + (.hook_event_name // "" | tostring), tojson' 2>/dev/null)" || out=""
[ -n "$out" ] || unreadable
NL='
'
# in a UTF-8 locale bash 3.2 takes seconds to cut a large text
cut_out() {
  local LC_ALL=C
  meta="${out%%"$NL"*}"
  q="${out#*"$NL"}"
}
cut_out
both=0
case "$meta" in +*) both=1 meta="${meta#+}" ;; esac
if [ "$armed" = 1 ]; then disarm_elsewhere; fi

# A subagent's Stop and prompt would let a model answer itself (approve its own
# destructive command); its SessionStart would overwrite the parent's snapshot.
case "$meta" in sub:Stop|sub:UserPromptSubmit|sub:SessionStart) exit 0 ;; esac

# Content projects' hooks know these tools themselves.
case "$hook" in
  content-open.sh|content-context.sh)
    run_hook "$p" "$@"
    exit ;;
esac

# emit TEXT -- the hook's stdout. Copilot reads context from a flat
# additionalContext; the nested form stays beside it.
emit() {
  local flat=""
  if [ -n "$1" ] && [ "$MK_TOOL" = copilot ]; then
    flat="$(printf '%s' "$1" 2>/dev/null | jq -c 'if (.hookSpecificOutput.additionalContext? // null) != null then . + {additionalContext: .hookSpecificOutput.additionalContext} else empty end' 2>/dev/null)" || flat=""
  fi
  decided
  [ -z "$1" ] || printf '%s\n' "${flat:-$1}"
}

# split_deny N -- the split deny on stdout (exit 2: the bare reason, for
# stderr); exit 1 when memokit is not active here.
split_deny() {
  (
    # shellcheck source-path=SCRIPTDIR source=lib/common.sh
    . "$dir/lib/common.sh"
    mk_resolve_root "$q"
    mk_active || exit 1
    mk_load_config || true
    r="$(mk_msg ADAPTER_SPLIT_PATCH "$1")"
    jq -n --arg r "$r" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' && exit 0
    printf '%s\n' "$r"
    exit 2
  )
}
# too_large N -- denies a patch that cannot be judged in the hook's time, when
# memokit is active here. Returns 1 when it is not, or this guard is off.
too_large() {
  local out rc
  if switched_off; then return 1; fi
  out="$(split_deny "$1")"
  rc=$?
  [ "$rc" -ne 1 ] || return 1
  decided
  if [ "$rc" -eq 2 ]; then
    printf '%s\n' "$out" >&2
  else
    [ -z "$out" ] || printf '%s\n' "$out"
  fi
  return "$rc"
}

# The payload as it came (see "+" above), under the parent's session_id like the
# translated one: a deny of it is the answer. jq again, not a second line of the
# first call: cutting a large payload is quadratic in bash 3.2.
if [ "$both" = 1 ] && [ "$guard" = 1 ]; then
  res="$(run_hook "$(printf '%s' "$p" 2>/dev/null | jq -c 'if (.agent_id // "") != "" and (.parent_agent_id // "") != "" then .session_id = .parent_agent_id else . end' 2>/dev/null)" "$@")"
  rc=$?
  if [ "$rc" -ne 0 ] || { [ -n "$res" ] && ! printf '%s' "$res" | jq -e '.hookSpecificOutput.permissionDecision != "deny"' >/dev/null 2>&1; }; then
    emit "$res"
    exit "$rc"
  fi
fi

# A patch (Copilot's edit tool) names its files in its text: each one is judged
# as an Edit of that file. First line: how many; then one payload per file.
# The text is the tool_input itself, or Edit's "input"/"patch" keys; a file path
# or command beside those is judged too (the payload as it came, first). Any
# other tool goes on unchanged. A patch with any header this cannot read is left
# to guard-edit.sh, which denies a text tool_input: the text form goes on as it
# is, and the keys' text goes on as one. U+FEFF counts as a space: a parser may
# trim it.
split=""
if [ "$guard" = 1 ] && [ "$meta" != "${meta%:PreToolUse}" ] && has_patch; then
  split="$({ LC_ALL=C; printf '%s' "$q" 2>/dev/null; } | jq -r --arg bom $'\xef\xbb\xbf' '
    . as $in
    | ("[[:space:]" + $bom + "]") as $sp
    | ("[^[:space:]" + $bom + "]") as $ns
    | .tool_input
    | type as $form
    | (if $form == "string" then .
       elif $form == "object" and $in.tool_name == "Edit" then [.input, .patch] | map(strings) | join("\n")
       else empty end) as $text
    | ($text | split("\n")) as $lines
    | select(any($lines[]; if $form == "string" then . == "*** Begin Patch" else contains("*** Begin Patch") end))
    # only a line with "***" can be a header; the regexes cost seconds over a
    # long patch without this cheap test first
    | [$lines[] | select(contains("***"))] as $marks
    | if ($marks | length) > '"$MAX_MARKS"' then
        # "+" and the number of files, counted without a regex
        "+\([$marks[] | select(startswith("*** Add File: ") or startswith("*** Update File: ") or startswith("*** Delete File: ") or startswith("*** Move to: "))] | length)"
      else
    [$marks[] | select(test("^\\*\\*\\*") or test("^" + $sp + "*\\*\\*\\*" + $sp + "*(add" + $sp + "*file|update" + $sp + "*file|delete" + $sp + "*file|move" + $sp + "*to|begin" + $sp + "*patch|end" + $sp + "*patch|end" + $sp + "*of" + $sp + "*file)"; "i"))] as $heads
    | all($heads[]; test("^\\*\\*\\* (Begin Patch|End Patch|End of File|(Add File|Update File|Delete File|Move to): " + $ns + "(.*" + $ns + ")?)$")) as $clean
    | [$heads[] | capture("^\\*\\*\\* (Add File|Update File|Delete File|Move to): (?<f>.*)$").f] as $files
    | if $clean and ($files | length) > 0 then
        ($files | length),
        (if ($files | length) > '"$MAX_FILES"' then empty else
           ($in | select($form == "object" and (.tool_input | has("file_path") or has("notebook_path") or has("command"))) | tojson),
           ($files[] as $f
           | $in
           | .tool_name = "Edit"
           | .tool_input = {file_path: (if ($f | startswith("/")) or (.cwd // "") == "" then $f else .cwd + "/" + $f end)}
           | tojson)
         end)
      elif $form == "object" then 0, ($in | .tool_input = $text | tojson)
      else empty end
      end' 2>/dev/null)" || split=""
fi

if [ -n "$split" ]; then
  count="${split%%"$NL"*}"
  over=0
  case "$count" in +*) over=1 count="${count#+}" ;; esac
  if [ "$over" = 1 ] || [ "$count" -gt "$MAX_FILES" ]; then
    too_large "$count"
    rc=$?
    [ "$rc" -eq 1 ] || exit "$rc"
  else
    answer=""
    rc=0
    first=1
    while IFS= read -r one; do
      if [ "$first" = 1 ]; then first=0; continue; fi
      if [ "$SECONDS" -ge "$MAX_SECONDS" ]; then
        too_large "$count"
        rc=$?
        [ "$rc" -eq 1 ] || exit "$rc"
        SECONDS=0
      fi
      res="$(run_hook "$one" "$@")"
      rc=$?
      if [ -n "$res" ]; then
        printf '%s' "$res" | jq -e '.hookSpecificOutput.permissionDecision != "deny"' >/dev/null 2>&1 || {
          answer="$res"
          break
        }
        [ -n "$answer" ] || answer="$res"
      fi
      [ "$rc" -eq 0 ] || break
    done <<<"$split"
    emit "$answer"
    exit "$rc"
  fi
fi

res="$(run_hook "$q" "$@")"
rc=$?
emit "$res"
exit "$rc"
