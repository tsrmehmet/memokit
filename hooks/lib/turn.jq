# Shared jq defs for the Stop checks that judge a transcript turn
# (handoff-close.jq, push-wait.jq). The checks cat this file in front of
# their own program and run it through mk_tr_jq (lib/transcript.sh), so every
# access is ?-guarded like the reader's own defs.
#
# Turn start (is_start): a user record that is not isMeta and whose content is
# a string or holds a block that is not tool_result. Meta records (skill text,
# peer messages, hook context) and tool results do not start one. A
# task-notification record (is_notif, isMeta or not) is not a human start;
# each check decides what a notification means for it.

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
