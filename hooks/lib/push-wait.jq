# Judge the CURRENT turn of a transcript (JSONL) for check-push-wait.sh.
# Run through mk_tr_jq (lib/transcript.sh) with lib/turn.jq (norm, has_any,
# line_any, is_notif, is_start) in front of this program; every field access is
# ?-guarded: an odd record is skipped, never aborts the pass.
# Output: {key, start, handoff, push}
#   key     line number of the turn-start record (null: no turn start)
#   start   that record's timestamp as epoch seconds (null: missing or odd)
#   handoff the turn holds a handoff point (the handoff check owns it)
#   push    a PushNotification call or a no-push line after the turn start
# Args: $last (last_assistant_message), $nopush (no-push lines, any language).
#
# Turn start here: a human turn start (is_start) OR a task-notification
# record. A notification is a new turn for this check: the duration counts
# from it and a push before it does not satisfy it. (The handoff check keeps
# its own rule: a notification does not end a handoff point; so the handoff
# flag below is reset only by a human start, like there.)
# Handoff point: an assistant Skill tool_use of memokit:handoff, or a human
# turn start that is the user-typed /memokit:handoff command.

def epoch:
  ([try (strings | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | floor) catch empty] | .[0]);

reduce mk_tr_records as $r
  ({s: null, ts: null, h: false, p: false};
   input_line_number as $ln
   | if ($r | is_start) then
       {s: $ln, ts: ($r.timestamp? // null),
        h: ((($r.message?.content? // null) | type) == "string"
            and ($r.message.content | contains("<command-name>/memokit:handoff</command-name>"))),
        p: false}
     elif ($r.type? == "user" and ($r | is_notif)) then
       {s: $ln, ts: ($r.timestamp? // null), h: .h, p: false}
     elif $r.type? == "assistant" then
       reduce ($r.message?.content? | arrays | .[] | objects) as $b (.;
         if $b.type? == "tool_use" and $b.name? == "Skill"
            and (($b.input? | objects | .skill?) == "memokit:handoff") then .h = true
         elif $b.type? == "tool_use" and $b.name? == "PushNotification" then .p = true
         elif $b.type? == "text" and (($b.text? // "") | line_any($nopush)) then .p = true
         else . end)
     else . end)
| (if ($last | line_any($nopush)) then .p = true else . end)
| {key: .s, start: (.ts | epoch), handoff: .h, push: .p}
