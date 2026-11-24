# Judge the LAST handoff of a transcript (JSONL) for check-handoff-close.sh.
# Run through mk_tr_jq (lib/transcript.sh), so the jq defs of that reader
# (mk_tr_records: line by line, only objects) are prepended and every field
# access here is ?-guarded: an odd record is skipped, never aborts the pass.
# Output: {handoff, key, close, push}; key = line number of the handoff point.
# Args: $last (last_assistant_message), $closes (closing sentences, any
# language), $incs (NOT-complete markers), $nopush (no-push lines).
#
# Turn start: a user record that is not isMeta and whose content is a string
# or holds a block that is not tool_result. Meta records (skill text, peer
# messages, hook context) and tool results do not start one.
# A task-notification record (origin.kind, isMeta or not) does NOT end the
# handoff: the point carries through task-notification turns until the next
# human turn starts, because the handoff waits for background work by ending
# its turn and finishes in the notification turn.
# Handoff point: an assistant Skill tool_use of memokit:handoff (the first of
# the turn), or a turn start that is the user-typed /memokit:handoff command.
# Only what comes after the point counts for the closing and the push.

# Text as the model may type it: curly apostrophe read as a straight one.
def norm: if type == "string" then gsub("’"; "'") else "" end;
def has_any($arr): norm as $t | any($arr[]; . as $p | $t | contains($p));
# A whole line, allowing a list dash/star, backticks around it, a trailing . ! or :.
def line_any($arr):
  norm | split("\n")
  | map(gsub("^\\s+|\\s+$"; "") | gsub("^[-*]\\s+"; "") | gsub("[.!:]+$"; "") | gsub("^`|`$"; "") | gsub("[.!:]+$"; ""))
  | any(. as $l | any($arr[]; . == $l));

def is_notif: (((.origin? | objects | .kind?) // "") == "task-notification");
def is_start:
  .type? == "user" and (is_notif | not) and .isMeta? != true
  and ((.message?.content? // null) | (type == "string")
       or (type == "array" and any(.[]; type == "object" and .type? != "tool_result")));

def block_step($b; $ln):
  if $b.type? == "tool_use" and $b.name? == "Skill"
     and (($b.input? | objects | .skill?) == "memokit:handoff")
  then (if .h == null then .h = $ln else . end)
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
  ({h: null, c: false, p: false};
   input_line_number as $ln
   | if ($r | is_start) then
       {h: (if (($r.message?.content? // null) | type) == "string"
               and ($r.message.content | contains("<command-name>/memokit:handoff</command-name>"))
            then $ln else null end),
        c: false, p: false}
     elif $r.type? == "assistant" then
       reduce ($r.message?.content? | arrays | .[] | objects) as $b (.; block_step($b; $ln))
     else . end)
| (if .h != null then
     (if ($last | has_any($closes + $incs)) then .c = true else . end)
     | (if ($last | line_any($nopush)) then .p = true else . end)
   else . end)
| {handoff: (.h != null), key: .h, close: .c, push: .p}
