#!/usr/bin/env bats
# check-push-wait.sh: a Stop hook that blocks (once per turn) a turn that ends
# waiting for the user -- a "?" in the last paragraph, or a turn that ran at
# least notify.pushAfterSeconds -- without a PushNotification call or the
# "PushNotification unavailable" line. Fixtures are synthetic JSONL transcripts.
load helpers

# ts N -- an ISO-8601 UTC timestamp with milliseconds, N seconds ago.
ts() { jq -nr --argjson n "$1" '(now - $n) | strftime("%Y-%m-%dT%H:%M:%S.123Z")'; }

# --- transcript record builders (one JSON line each); $1 = seconds ago ---
r_user()   { jq -nc --arg ts "$(ts "$1")" --arg t "${2:-go}" '{type:"user",timestamp:$ts,message:{role:"user",content:$t}}'; }
r_user_nots() { jq -nc '{type:"user",message:{role:"user",content:"go"}}'; }
r_cmd()    { jq -nc --arg ts "$(ts "$1")" '{type:"user",timestamp:$ts,origin:{kind:"human"},message:{role:"user",content:"<command-message>memokit:handoff</command-message>\n<command-name>/memokit:handoff</command-name>"}}'; }
r_notif()  { jq -nc --arg ts "$(ts "$1")" '{type:"user",timestamp:$ts,origin:{kind:"task-notification"},message:{role:"user",content:"task done"}}'; }
r_result() { jq -nc '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"t1",content:"ok"}]}}'; }
r_text()   { jq -nc --arg t "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; }
r_skill()  { jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"t1",name:"Skill",input:{skill:"memokit:handoff"}}]}}'; }
r_push()   { jq -nc '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"t2",name:"PushNotification",input:{message:"hi",status:"proactive"}}]}}'; }

setup() { mk_project; TR="$BATS_TEST_TMPDIR/t.jsonl"; : > "$TR"; }

add() { "$@" >> "$TR"; }

# run the hook; args: last_assistant_message [background_tasks JSON] [session id]
stop() {
  local p
  p="$(jq -nc --arg tp "${TRP-$TR}" --arg l "${1:-}" --argjson bg "${2:-[]}" --arg sid "${3:-s1}" --arg cwd "$PROJ" \
    '{hook_event_name:"Stop",session_id:$sid,transcript_path:$tp,last_assistant_message:$l,stop_hook_active:false,background_tasks:$bg,cwd:$cwd}')"
  run_hook check-push-wait.sh "$p"
}
blocked() { [ "$status" -eq 0 ]; [ "$(printf '%s' "$output" | jq -r '.decision')" = "block" ]; }
silent()  { [ "$status" -eq 0 ] && [ -z "$output" ]; }

@test "long turn, no question, no push: blocks once, a second stop at the same start passes" {
  add r_user 300; add r_text "working"
  stop "all done."; blocked
  stop "all done."; silent
}

@test "the block names the push and carries the project tag (tr config)" {
  add r_user 300; add r_text "working"
  stop "all done."; blocked
  r="$(printf '%s' "$output" | jq -r '.reason')"
  printf '%s' "$r" | grep -qF 'PushNotification' || { echo "$r"; false; }
  printf '%s' "$r" | grep -qF '[DMO]' || { echo "$r"; false; }
  printf '%s' "$r" | grep -qF 'select:PushNotification' || { echo "$r"; false; }
  printf '%s' "$r" | grep -qF 'PushNotification yok' || { echo "$r"; false; }
}

@test "the en block names the ToolSearch load and the no-tool line" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  add r_user 300; add r_text "working"
  stop "all done."; blocked
  r="$(printf '%s' "$output" | jq -r '.reason')"
  printf '%s' "$r" | grep -qF 'select:PushNotification' || { echo "$r"; false; }
  printf '%s' "$r" | grep -qF '"PushNotification unavailable"' || { echo "$r"; false; }
}

@test "the block message follows the configured language" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  add r_user 300
  stop "all done."; blocked
  printf '%s' "$output" | jq -r '.reason' | grep -qF 'ends waiting for the user'
}

@test "a new turn start blocks again after the marker" {
  add r_user 300
  stop "done"; blocked
  add r_text "ok"; add r_user 300 "next"
  stop "done"; blocked
}

@test "question in the last paragraph, short turn: blocks" {
  add r_user 5; add r_text "hmm"
  stop $'Some text.\n\nShall I go ahead?'; blocked
}

@test "question with trailing newlines still counts" {
  add r_user 5
  stop $'Shall I go ahead?\n\n'; blocked
}

@test "question only in an earlier paragraph: short turn passes" {
  add r_user 5
  stop $'Why did it fail? The disk was full.\n\nI fixed it.'; silent
}

@test "short turn, no question: silent" {
  add r_user 5; add r_text "ok"
  stop "Done."; silent
}

@test "a push after the turn start satisfies a long turn and a question" {
  add r_user 300; add r_text "x"; add r_push; add r_result
  stop "Done."; silent
  stop "Shall I?"; silent
}

@test "a push before the turn start does not satisfy" {
  add r_user 400; add r_push; add r_user 300 "again"
  stop "Done."; blocked
}

@test "the no-push line satisfies it (en and tr, in the reply or in a text block)" {
  add r_user 300
  stop $'PushNotification unavailable\nDone?'; silent
  stop $'PushNotification yok\nDone?'; silent
  add r_text $'PushNotification yok.'
  stop "Done?"; silent
}

@test "the no-push words inside a sentence do not count" {
  add r_user 300
  stop "The PushNotification unavailable case is handled."; blocked
}

@test "handoff turn (skill call): left to the handoff check" {
  add r_user 300; add r_skill; add r_result; add r_text "x"
  stop "Done?"; silent
}

@test "handoff turn (typed command): left to the handoff check" {
  add r_cmd 300; add r_text "x"
  stop "Done?"; silent
}

@test "a handoff earlier in the transcript does not exempt a later human turn" {
  add r_user 900; add r_skill; add r_result; add r_user 300 "next"
  stop "Done."; blocked
}

@test "a running background task: not judged; a finished one is" {
  add r_user 300
  stop "Done?" '[{"id":"b1","type":"shell","status":"running"}]'; silent
  stop "Done?" '[{"id":"b1","type":"shell","status":"completed"},{"id":"b2","type":"subagent","status":"running"}]'; silent
  stop "Done?" '[{"id":"b1","type":"shell","status":"completed"}]'; blocked
}

@test "notify.pushOnWait false: silent even for a turn that would block (long turn, a question)" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"notify":{"pushOnWait":false}}'
  add r_user 300
  # the same turn blocks when the flag is not false (see the first test), so a
  # silent exit here is the flag, not a missing transcript
  stop "Done?"; silent
  mk_project
  stop "Done?"; blocked
}

@test "notify.pushAfterSeconds 0: only the question test" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"notify":{"pushAfterSeconds":0}}'
  add r_user 5000
  stop "Done."; silent
  stop "Done?"; blocked
}

@test "notify.pushAfterSeconds is the limit" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"notify":{"pushAfterSeconds":60}}'
  add r_user 30
  stop "Done."; silent
  add r_user 90 "again"
  stop "Done."; blocked
}

@test "notification turn: short, no question: passes even after a long human turn" {
  add r_user 900; add r_text "started it"; add r_notif 5; add r_text "ok"
  stop "Fine."; silent
}

@test "notification turn: long, no question: blocks" {
  add r_user 900; add r_notif 300; add r_text "ok"
  stop "Fine."; blocked
}

@test "notification turn ending with a question: blocks" {
  add r_user 900; add r_notif 5; add r_text "ok"
  stop "Shall I merge it?"; blocked
}

@test "a push before the notification turn does not satisfy it" {
  add r_user 900; add r_push; add r_result; add r_notif 5; add r_text "ok"
  stop "Shall I merge it?"; blocked
}

@test "a push after the notification turn satisfies it" {
  add r_user 900; add r_notif 5; add r_push; add r_result
  stop "Shall I merge it?"; silent
}

@test "a notification turn after a handoff stays with the handoff check" {
  add r_user 900; add r_skill; add r_result; add r_notif 300; add r_text "ok"
  stop "Done?"; silent
}

@test "meta and tool-result records do not start a turn" {
  add r_user 300; add r_result
  jq -nc --arg ts "$(ts 1)" '{type:"user",isMeta:true,timestamp:$ts,message:{role:"user",content:"skill text"}}' >> "$TR"
  stop "Done."; blocked
}

@test "missing timestamp on the turn start: a long turn cannot be judged (passes)" {
  add r_user_nots; add r_text "x"
  stop "Done."; silent
}

@test "unparsable timestamp: passes" {
  jq -nc '{type:"user",timestamp:"not a time",message:{role:"user",content:"go"}}' >> "$TR"
  stop "Done."; silent
}

@test "garbage lines and a half-written last line are skipped" {
  printf 'not json\n[1,2]\n' >> "$TR"
  add r_user 300
  printf '{"type":"assistant","message":{"role":"assist' >> "$TR"
  stop "Done."; blocked
}

@test "no turn start in the transcript, unreadable or missing transcript: passes" {
  add r_text "orphan"
  stop "Done?"; silent
  TRP="$BATS_TEST_TMPDIR/none.jsonl" stop "Done?"; silent
  TRP="" stop "Done?"; silent
}

@test "empty or odd payload and no config: silent" {
  run_hook check-push-wait.sh ''; silent
  run_hook check-push-wait.sh 'not json'; silent
  mk_project none
  add r_user 300
  stop "Done?"; silent
}

@test "the marker is the hook's own, per session" {
  add r_user 300
  stop "Done." "[]" "sA"; blocked
  stop "Done." "[]" "sB"; blocked
  stop "Done." "[]" "sA"; silent
}

@test "a symlink marker is never followed: fails open" {
  add r_user 300
  stop "Done." "[]" "sL"; blocked
  m="$(ls "$TMPDIR"/memokit-*push-wait-sL* 2>/dev/null | head -1)"
  [ -n "$m" ] || { ls -R "$TMPDIR" >&2; false; }
  rm -f "$m"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$m"
  stop "Done." "[]" "sL"; silent
  [ ! -e "$BATS_TEST_TMPDIR/elsewhere" ]
}
