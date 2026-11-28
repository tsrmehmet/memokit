# Judge the LAST handoff of a transcript (JSONL) for check-handoff-close.sh.
# Run through mk_tr_jq (lib/transcript.sh), so the jq defs of that reader
# (mk_tr_records: line by line, only objects) are prepended and every field
# access here is ?-guarded: an odd record is skipped, never aborts the pass.
# The caller puts lib/turn.jq (norm, has_any, line_any, epoch,
# is_handoff_call, is_handoff_cmd, is_notif, is_start)
# in front of this program.
# Output: {handoff, key, start, close, push}; key = line number of the handoff
# point, start = its record timestamp as epoch seconds (null: missing or odd).
# Args: $last (last_assistant_message), $closes (closing sentences, any
# language), $incs (NOT-complete markers), $nopush (no-push lines).
#
# Turn start: is_start of lib/turn.jq.
# A task-notification record (origin.kind, isMeta or not) does NOT end the
# handoff: the point carries through task-notification turns until the next
# human turn starts, because the handoff waits for background work by ending
# its turn and finishes in the notification turn.
# Handoff point: an assistant Skill tool_use of memokit:handoff (the first of
# the turn), or a turn start that is the user-typed /memokit:handoff command.
# Only what comes after the point counts for the closing and the push.

def block_step($b; $ln; $ts):
  if ($b | is_handoff_call)
  then (if .h == null then .h = $ln | .t = $ts else . end)
  elif .h != null then
    if $b.type? == "text" then
      ($b.text? // "") as $t
      | (if ($t | has_any($closes + $incs)) then .c = true else . end)
      | (if ($t | line_any($nopush)) then .p = true else . end)
    elif $b.type? == "tool_use" and $b.name? == "PushNotification" then
      .p = true
      | (if (($b.input? | objects | .message? // "") | has_any($incs)) then .c = true else . end)
    else . end
  else . end;

reduce mk_tr_records as $r
  ({h: null, t: null, c: false, p: false};
   input_line_number as $ln
   | if ($r | is_start) then
       {h: (if ($r | is_handoff_cmd) then $ln else null end),
        t: (if ($r | is_handoff_cmd) then ($r.timestamp? // null) else null end),
        c: false, p: false}
     elif $r.type? == "assistant" then
       reduce ($r.message?.content? | arrays | .[] | objects) as $b (.; block_step($b; $ln; ($r.timestamp? // null)))
     else . end)
| (if .h != null then
     (if ($last | has_any($closes + $incs)) then .c = true else . end)
     | (if ($last | line_any($nopush)) then .p = true else . end)
   else . end)
| {handoff: (.h != null), key: .h, start: (.t | epoch), close: .c, push: .p}
