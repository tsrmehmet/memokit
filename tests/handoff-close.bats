#!/usr/bin/env bats
# check-handoff-close.sh: a Stop hook that blocks a turn which ran
# /memokit:handoff but did not close it (closing sentence or NOT-complete
# marker, plus a PushNotification call or the "unavailable" line).
# Fixtures are synthetic JSONL transcripts built here.
load helpers

TR_SENT="Handoff güncel, sonraki oturumda 'devam et' demen yeterli."
EN_SENT="Handoff is up to date — just say 'continue' in the next session."

# --- transcript record builders (one JSON line each) ---
r_user()   { jq -nc --arg t "$1" '{type:"user",message:{role:"user",content:$t}}'; }
r_cmd()    { jq -nc '{type:"user",origin:{kind:"human"},message:{role:"user",content:"<command-message>memokit:handoff</command-message>\n<command-name>/memokit:handoff</command-name>"}}'; }
r_meta()   { jq -nc --arg t "$1" '{type:"user",isMeta:true,message:{role:"user",content:[{type:"text",text:$t}]}}'; }
r_peer()   { jq -nc --arg t "$1" '{type:"user",isMeta:true,origin:{kind:"peer"},message:{role:"user",content:$t}}'; }
r_notif()  { jq -nc --arg t "$1" '{type:"user",origin:{kind:"task-notification"},message:{role:"user",content:$t}}'; }
r_result() { jq -nc '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"t1",content:"ok"}]}}'; }
r_text()   { jq -nc --arg t "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; }
r_skill()  { jq -nc --arg s "${1:-memokit:handoff}" '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"t1",name:"Skill",input:{skill:$s}}]}}'; }
r_push()   { jq -nc --arg m "${1:-hi}" '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"t2",name:"PushNotification",input:{message:$m,status:"proactive"}}]}}'; }

setup() { mk_project; TR="$BATS_TEST_TMPDIR/t.jsonl"; : > "$TR"; }

add() { "$@" >> "$TR"; }

r_notif_meta() { jq -nc --arg t "$1" '{type:"user",isMeta:true,origin:{kind:"task-notification"},message:{role:"user",content:$t}}'; }

# run the hook; args: last_assistant_message [stop_hook_active] [background_tasks JSON] [session id]
stop() {
  local p
  p="$(jq -nc --arg tp "${TRP-$TR}" --arg l "${1:-}" --argjson a "${2:-false}" --argjson bg "${3:-[]}" --arg sid "${4:-s1}" --arg cwd "$PROJ" \
    '{hook_event_name:"Stop",session_id:$sid,transcript_path:$tp,last_assistant_message:$l,stop_hook_active:$a,background_tasks:$bg,cwd:$cwd}')"
  run_hook check-handoff-close.sh "$p"
}
blocked() { [ "$status" -eq 0 ]; [ "$(printf '%s' "$output" | jq -r '.decision')" = "block" ]; }
silent()  { [ "$status" -eq 0 ] && [ -z "$output" ]; }
reason_of() { printf '%s' "$output" | jq -r '.reason'; }

@test "no handoff in the turn: silent" {
  add r_user "hello"; add r_text "hi there"
  stop "hi there"; silent
}

@test "skill form, tr sentence in final text, push: silent" {
  add r_user "go"; add r_skill; add r_result; add r_push "x"; add r_result; add r_text "done"
  stop "$TR_SENT"; silent
}

@test "en sentence is accepted whatever the configured language" {
  add r_user "go"; add r_skill; add r_result; add r_push "x"
  stop "$EN_SENT"; silent
}

@test "sentence as an assistant text block after the skill call counts" {
  add r_user "go"; add r_skill; add r_result; add r_text "$TR_SENT"; add r_push "x"
  stop "bye"; silent
}

@test "sentence before the skill call does not count" {
  add r_user "go"; add r_text "$TR_SENT"; add r_skill; add r_result; add r_push "x"
  stop "bye"; blocked
  [[ "$(reason_of)" == *"$TR_SENT"* ]]
}

@test "slash form is checked" {
  add r_cmd; add r_meta "skill text"; add r_text "working"
  stop "no close"; blocked
}

@test "slash form with sentence and push: silent" {
  add r_cmd; add r_meta "skill text"; add r_push "x"; add r_result
  stop "$TR_SENT"; silent
}

@test "NOT-complete in the text plus push: silent" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "Handoff TAMAMLANAMADI: test kırmızı"; silent
  stop "Handoff NOT complete: red test"; silent
}

@test "NOT-complete only in the PushNotification message counts for the closing" {
  add r_user "go"; add r_skill; add r_push "Handoff NOT complete: x"
  stop "plain"; silent
}

@test "missing sentence: block names the sentence" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "all done"; blocked
  r="$(reason_of)"
  [[ "$r" == *"$TR_SENT"* ]] || false
  [[ "$r" != *"PushNotification yok"* ]]
}

@test "missing push: block names the push" {
  add r_user "go"; add r_skill
  stop "$TR_SENT"; blocked
  r="$(reason_of)"
  [[ "$r" == *"PushNotification"* ]] || false
  [[ "$r" == *"PushNotification yok"* ]] || false
  [[ "$r" != *"$TR_SENT"* ]]
}

@test "both missing: one block names both" {
  add r_user "go"; add r_skill
  stop "all done"; blocked
  r="$(reason_of)"
  [[ "$r" == *"$TR_SENT"* ]] || false
  [[ "$r" == *"PushNotification yok"* ]] || false
  [ "$(printf '%s' "$output" | jq -s 'length')" = "1" ]
}

@test "en config quotes the en sentence" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","guardedDirs":["src","tests"]}'
  add r_user "go"; add r_skill
  stop "all done"; blocked
  r="$(reason_of)"
  [[ "$r" == *"$EN_SENT"* ]] || false
  [[ "$r" == *"PushNotification unavailable"* ]]
}

@test "the no-push line satisfies the push check" {
  add r_user "go"; add r_skill
  stop "$(printf 'summary\nPushNotification yok\n%s' "$TR_SENT")"; silent
  stop "$(printf 'PushNotification unavailable\n%s' "$EN_SENT")"; silent
}

@test "push before the skill call does not count" {
  add r_user "go"; add r_push "x"; add r_skill
  stop "$TR_SENT"; blocked
}

@test "stop_hook_active true on a never-blocked handoff point still blocks once" {
  add r_user "go"; add r_skill
  stop "all done" true; blocked
  stop "all done" true; silent
}

@test "block at most once per handoff point; a new point blocks again" {
  add r_user "go"; add r_skill
  stop "all done"; blocked
  stop "all done again"; silent
  add r_user "again"; add r_skill
  stop "all done"; blocked
  stop "all done"; silent
}

@test "the blocked point is remembered per session" {
  add r_user "go"; add r_skill
  stop "x"; blocked
  p="$(jq -nc --arg tp "$TR" --arg cwd "$PROJ" '{hook_event_name:"Stop",session_id:"s2",transcript_path:$tp,last_assistant_message:"x",stop_hook_active:false,cwd:$cwd}')"
  run_hook check-handoff-close.sh "$p"; blocked
}

@test "an unwritable marker location fails open" {
  add r_user "go"; add r_skill
  TMPDIR="$BATS_TEST_TMPDIR/no/such/dir" stop "x"; silent
}

@test "running subagent: silent; idle or finished tasks still block" {
  add r_user "go"; add r_skill
  stop "waiting" false '[{"type":"subagent","status":"running","agent_type":"memokit:coder"}]'; silent
  stop "waiting" false '[{"type":"shell","status":"completed"}]'; blocked
}

SH1='{"id":"btvrf81c6","type":"shell","status":"running","description":"Background sleep 4992 seconds","command":"sleep 4992"}'
SH2='{"id":"b2","type":"shell","status":"running","description":"dev server","command":"npm run dev"}'
SA='{"type":"subagent","status":"running","agent_type":"memokit:coder"}'

@test "running shell only after a handoff point: one HC_SHELLS block, the second stop passes" {
  add r_user "go"; add r_skill
  stop "waiting" false "[$SH1]"; blocked
  r="$(reason_of)"
  [[ "$r" == *"TaskStop"* ]] || false
  [[ "$r" == *"kept running at user's request"* ]] || false
  [[ "$r" == *"1 arka plan"* ]] || false
  stop "waiting" false "[$SH1]"; silent
}

@test "HC_SHELLS has its own marker: a shell block does not suppress the close block, nor the reverse" {
  add r_user "go"; add r_skill
  stop "waiting" false "[$SH1]"; blocked
  stop "all done" false '[]'; blocked
  stop "all done" false '[]'; silent
  add r_user "again"; add r_skill
  stop "all done" false '[]'; blocked
  stop "waiting" false "[$SH1]"; blocked
}

@test "en config: HC_SHELLS quotes the count and the kept-line wording" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","guardedDirs":["src","tests"]}'
  add r_user "go"; add r_skill
  stop "waiting" false "[$SH1,$SH2]"; blocked
  r="$(reason_of)"
  [[ "$r" == *"2 background shell(s)"* ]] || false
  [[ "$r" == *"restart next session"* ]]
}

@test "running subagent plus shell: silent" {
  add r_user "go"; add r_skill
  stop "waiting" false "[$SH1,$SA]"; silent
}

@test "one kept line per running shell in the reply: silent (closing sentence and push present)" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "$(printf "kept running at user's request: sleep 4992\n%s" "$TR_SENT")" false "[$SH1]"; silent
  stop "$(printf "kept running at user's request: sleep 4992\nkept running at user\xe2\x80\x99s request: npm run dev\n%s" "$TR_SENT")" false "[$SH1,$SH2]"; silent
}

@test "an echoed handoff checklist line does not count as a kept line: block" {
  add r_user "go"; add r_skill; add r_push "x"
  local echo_line="live background agents or shells left? NO (only shells the user asked to keep, each with its \`kept running at user's request\` reply line, do not count)"
  stop "$(printf "%s\n%s" "$echo_line" "$TR_SENT")" false "[$SH1]"; blocked
  [[ "$(reason_of)" == *"1 arka plan"* ]] || false
}

@test "every accepted form of the kept line counts" {
  add r_user "go"; add r_skill; add r_push "x"
  local f
  for f in "kept running at user's request: sleep 4992" \
           "  kept running at user's request: sleep 4992" \
           "- kept running at user's request: sleep 4992" \
           "* kept running at user's request: sleep 4992" \
           "  - \`kept running at user's request: sleep 4992\`" \
           "\`kept running at user's request: sleep 4992\`"; do
    stop "$(printf "%s\n%s" "$f" "$TR_SENT")" false "[$SH1]"
    silent || { echo "form not accepted: $f"; false; }
  done
}

@test "the kept phrase mid-sentence does not count" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "$(printf "the shell kept running at user's request: sleep 4992\n%s" "$TR_SENT")" false "[$SH1]"; blocked
}

@test "the kept phrase without the colon does not count" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "$(printf "kept running at user's request sleep 4992\n%s" "$TR_SENT")" false "[$SH1]"; blocked
}

@test "fewer kept lines than running shells: block" {
  add r_user "go"; add r_skill
  stop "kept running at user's request: sleep 4992" false "[$SH1,$SH2]"; blocked
  [[ "$(reason_of)" == *"2 arka plan"* ]]
}

@test "the kept line is read from the reply, not from an earlier assistant text" {
  add r_user "go"; add r_skill; add r_text "kept running at user's request: sleep 4992"
  stop "waiting" false "[$SH1]"; blocked
}

@test "running shell with no handoff point in the turn: silent" {
  add r_user "go"; add r_text "hi"
  stop "waiting" false "[$SH1]"; silent
}

@test "a stop that would trigger both blocks yields exactly one (the shells one); the next stop passes while the shell runs" {
  add r_user "go"; add r_skill; add r_text "waiting"
  stop "waiting" false "[$SH1]"; blocked
  [ "$(printf '%s' "$output" | jq -s 'length')" = "1" ]
  r="$(reason_of)"
  [[ "$r" == *"TaskStop"* ]] || false
  [[ "$r" != *"$TR_SENT"* ]] || false
  [[ "$r" != *"PushNotification yok"* ]] || false
  stop "waiting" false "[$SH1]"; silent
}

@test "HC_SHELLS says a self-ending shell is not stopped: end the turn again, no second block (en and tr)" {
  add r_user "go"; add r_skill
  stop "waiting" false "[$SH1]"; blocked
  [[ "$(reason_of)" == *"bir daha bloklamaz"* ]] || false
  [[ "$(reason_of)" == *"durdurma"* ]] || false
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","guardedDirs":["src","tests"]}'
  add r_user "again"; add r_skill
  stop "waiting" false "[$SH1]"; blocked
  [[ "$(reason_of)" == *"does not block again"* ]] || false
  [[ "$(reason_of)" == *"do not stop"* ]]
}

@test "all running shells user-kept: the close check still runs (no closing sentence, no push: close block)" {
  add r_user "go"; add r_skill
  stop "kept running at user's request: sleep 4992" false "[$SH1]"; blocked
  r="$(reason_of)"
  [[ "$r" == *"$TR_SENT"* ]] || false
  [[ "$r" == *"PushNotification yok"* ]] || false
  stop "kept running at user's request: sleep 4992" false "[$SH1]"; silent
}

@test "all running shells user-kept, closing sentence and push present: silent" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "$(printf "kept running at user's request: sleep 4992\n%s" "$TR_SENT")" false "[$SH1]"; silent
}

@test "a silent running-task stop does not use up the block" {
  add r_user "go"; add r_skill
  stop "waiting" false '[{"type":"subagent","status":"running"}]'; silent
  stop "all done" false '[]'; blocked
}

@test "handoff in an earlier turn does not count" {
  add r_user "go"; add r_skill; add r_text "nothing"; add r_user "next"; add r_text "ok"
  stop "ok"; silent
}

@test "the handoff point carries through task-notification turns: unclosed final stop blocks" {
  add r_user "go"; add r_skill; add r_text "waiting"; add r_notif "<task-notification>done</task-notification>"; add r_text "ok"
  stop "ok"; blocked
}

@test "close and push inside the notification turns count" {
  add r_user "go"; add r_skill; add r_text "waiting"; add r_notif "<task-notification>done</task-notification>"; add r_push "x"
  stop "$TR_SENT"; silent
}

@test "an isMeta task-notification carries the point too" {
  add r_user "go"; add r_skill; add r_notif_meta "<task-notification>done</task-notification>"; add r_text "ok"
  stop "ok"; blocked
}

@test "a human turn after the notification ends the handoff" {
  add r_user "go"; add r_skill; add r_notif "<task-notification>done</task-notification>"; add r_user "next"; add r_text "ok"
  stop "ok"; silent
}

@test "a task-notification without an earlier handoff stays silent" {
  add r_user "go"; add r_text "a"; add r_notif "<task-notification>done</task-notification>"; add r_text "ok"
  stop "ok"; silent
}

@test "odd records before the handoff turn do not disable the check" {
  printf '%s\n' '{"type":"user","message":"odd"}' '{"type":"assistant","message":"odd"}' \
    '{"type":"user","message":{"role":"user","content":["odd"]}}' '{"type":"assistant","message":{"content":"odd"}}' >> "$TR"
  add r_user "go"; add r_skill; add r_push "x"
  stop "all done"; blocked
}

@test "curly apostrophe in the closing sentence is accepted" {
  add r_user "go"; add r_skill; add r_push "x"
  stop "Handoff güncel, sonraki oturumda ’devam et’ demen yeterli."; silent
}

@test "the no-push line wrapped in backticks or as a list item is accepted" {
  add r_user "go"; add r_skill
  stop "$(printf '`PushNotification yok`\n%s' "$TR_SENT")"; silent
  stop "$(printf -- '- PushNotification unavailable\n%s' "$EN_SENT")"; silent
}

@test "the no-push line with trailing punctuation is accepted" {
  add r_user "go"; add r_skill
  for e in '.' '!' ':' '`.' '`:'; do
    stop "$(printf 'PushNotification unavailable%s\n%s' "$e" "$EN_SENT")"; silent
  done
  stop "$(printf '`PushNotification yok`.\n%s' "$TR_SENT")"; silent
}

@test "punctuation inside the backticks is accepted too" {
  add r_user "go"; add r_skill
  stop "$(printf '`PushNotification unavailable.`\n%s' "$EN_SENT")"; silent
  stop "$(printf -- '- `PushNotification yok!`\n%s' "$TR_SENT")"; silent
}

@test "a sentence that only mentions the no-push line does not count as the push" {
  add r_user "go"; add r_skill
  stop "$(printf 'I noted PushNotification yok.\n%s' "$TR_SENT")"; blocked
}

@test "meta, peer and tool_result records do not start a turn" {
  add r_user "go"; add r_skill; add r_result; add r_meta "skill text"; add r_peer "ping"
  stop "all done"; blocked
}

@test "sentence only in last_assistant_message (not in the transcript)" {
  add r_user "go"; add r_skill; add r_push "x"; add r_text "partial"
  stop "$TR_SENT"; silent
}

@test "bare handoff skill name is not matched" {
  add r_user "go"; add r_skill handoff
  stop "all done"; silent
}

@test "missing and unreadable transcript: silent" {
  TRP="$BATS_TEST_TMPDIR/none.jsonl" stop "x"; silent
  add r_user "go"; add r_skill
  [ "$(id -u)" -ne 0 ] || skip "root reads anything"
  chmod 000 "$TR"
  stop "x"
  chmod 644 "$TR"
  silent
  TRP="" stop "x"; silent
}

@test "malformed lines are skipped" {
  add r_user "go"; printf 'not json {\n' >> "$TR"; add r_skill; printf '[1,2\n' >> "$TR"; add r_push "x"
  stop "$TR_SENT"; silent
  stop "all done"; blocked
}

@test "a large transcript without a handoff finishes fast" {
  local i
  { r_user "go"; r_text "- memokit:handoff: hand the session over cleanly (skill listing line)"; for i in 1 2 3 4 5 6 7 8 9 10; do r_text "$(head -c 20000 /dev/zero | tr '\0' x)"; done; } > "$BATS_TEST_TMPDIR/seed.jsonl"
  : > "$TR"
  for i in $(seq 1 100); do cat "$BATS_TEST_TMPDIR/seed.jsonl" >> "$TR"; done
  [ "$(wc -c < "$TR" | tr -d ' ')" -gt 19000000 ]
  start=$SECONDS
  stop "hi"; silent
  [ $((SECONDS - start)) -lt 5 ]
}

@test "a large transcript with a handoff is still judged within the timeout" {
  local i
  { r_user "go"; r_text "- memokit:handoff: hand the session over cleanly (skill listing line)"; for i in 1 2 3 4 5 6 7 8 9 10; do r_text "$(head -c 20000 /dev/zero | tr '\0' x)"; done; } > "$BATS_TEST_TMPDIR/seed.jsonl"
  : > "$TR"
  for i in $(seq 1 100); do cat "$BATS_TEST_TMPDIR/seed.jsonl" >> "$TR"; done
  add r_user "go"; add r_skill
  start=$SECONDS
  stop "all done"; blocked
  [ $((SECONDS - start)) -lt 6 ]
}

@test "not a memokit project: silent" {
  mk_project none
  add r_user "go"; add r_skill
  stop "all done"; silent
}

@test "push made before the notification still counts after it; no push anywhere blocks" {
  add r_user "go"; add r_skill; add r_push "x"; add r_text "waiting"
  add r_notif "<task-notification>done</task-notification>"; add r_text "folded"
  stop "$TR_SENT"; silent
  : > "$TR"
  add r_user "go"; add r_skill; add r_text "waiting"
  add r_notif "<task-notification>done</task-notification>"; add r_text "folded"
  stop "$TR_SENT"; blocked
  [[ "$(reason_of)" == *"PushNotification yok"* ]]
}

@test "close made before the notification still counts after it" {
  add r_user "go"; add r_skill; add r_text "$TR_SENT"
  add r_notif "<task-notification>done</task-notification>"; add r_push "x"; add r_text "folded"
  stop "folded"; silent
}

# --- marker file safety (the temp dir can be shared) ---
marker_path() { ls "$TMPDIR"/*-handoff-close-s1* 2>/dev/null | head -n 1; }
# run the hook under a perl alarm so a hang fails the test instead of the run
stop_alarm() {
  local p
  p="$(jq -nc --arg tp "$TR" --arg l "all done" --arg cwd "$PROJ" \
    '{hook_event_name:"Stop",session_id:"s1",transcript_path:$tp,last_assistant_message:$l,stop_hook_active:false,background_tasks:[],cwd:$cwd}')"
  # Output goes to a file: a child stuck on a FIFO must not hold the run's pipe.
  run "$MK_BASH" -c 'printf "%s" "$1" | perl -e "alarm 10; exec @ARGV" "$0" "$2" > "$3" 2>&1' "$MK_BASH" "$p" "$HOOKS/check-handoff-close.sh" "$BATS_TEST_TMPDIR/alarm.out"
  [ "$status" -eq 0 ] || return 0
  output="$(cat "$BATS_TEST_TMPDIR/alarm.out")"
}

@test "a planted symlink as the marker is not followed and fails open" {
  add r_user "go"; add r_skill
  stop "x"; blocked
  m="$(marker_path)"; [ -n "$m" ]
  rm -f "$m"
  printf 'orig' > "$BATS_TEST_TMPDIR/target"
  ln -s "$BATS_TEST_TMPDIR/target" "$m"
  add r_user "again"; add r_skill
  stop "x"; silent
  [ "$(cat "$BATS_TEST_TMPDIR/target")" = "orig" ]
  [ -L "$m" ]
}

@test "a planted FIFO as the marker does not hang the hook" {
  add r_user "go"; add r_skill
  stop "x"; blocked
  m="$(marker_path)"; [ -n "$m" ]
  rm -f "$m"
  mkfifo "$m"
  add r_user "again"; add r_skill
  stop_alarm; silent
  [ -p "$m" ]
}

@test "a garbage regular marker owned by the user does not suppress a block" {
  add r_user "go"; add r_skill
  stop "x"; blocked
  m="$(marker_path)"; [ -n "$m" ]
  printf 'garbage' > "$m"
  stop "x"; blocked
  [ "$(cat "$m")" != "garbage" ]
}

# --- push-sent marker (mark-push.sh): a push the transcript has not flushed yet ---
# ts N -- an ISO-8601 UTC timestamp with milliseconds, N seconds ago.
ts() { jq -nr --argjson n "$1" '(now - $n) | strftime("%Y-%m-%dT%H:%M:%S.123Z")'; }
r_skill_ts() { jq -nc --arg ts "$(ts "$1")" '{type:"assistant",timestamp:$ts,message:{role:"assistant",content:[{type:"tool_use",id:"t1",name:"Skill",input:{skill:"memokit:handoff"}}]}}'; }
# mark SID -- run mark-push.sh (PostToolUse PushNotification) for a session.
mark() {
  run_hook mark-push.sh "$(jq -nc --arg sid "$1" --arg cwd "$PROJ" '{hook_event_name:"PostToolUse",tool_name:"PushNotification",session_id:$sid,cwd:$cwd}')"
}
sent_marker() { ls "$TMPDIR"/memokit-*push-sent-"$1"_ 2>/dev/null | head -1; }

@test "marker at or after the handoff point, no push in the transcript: silent" {
  add r_user "go"; add r_skill_ts 30; add r_result
  mark hM; silent
  stop "$TR_SENT" false "[]" hM; silent
}

@test "marker older than the handoff point (a previous turn's push): blocks for the push" {
  add r_user "go"; add r_skill_ts 30; add r_result
  mark hO; m="$(sent_marker hO)"; [ -n "$m" ]
  printf '%s' "$(( $(date -u +%s) - 3600 ))" > "$m"
  stop "$TR_SENT" false "[]" hO; blocked
  reason_of | grep -qF 'PushNotification'
}

@test "a symlink marker or a non-digit marker is not counted: blocks" {
  add r_user "go"; add r_skill_ts 30; add r_result
  mark hS; m="$(sent_marker hS)"; [ -n "$m" ]
  cp "$m" "$BATS_TEST_TMPDIR/fresh"
  rm -f "$m"; ln -s "$BATS_TEST_TMPDIR/fresh" "$m"
  stop "$TR_SENT" false "[]" hS; blocked
  mark hJ; m="$(sent_marker hJ)"; [ -n "$m" ]
  printf 'abc' > "$m"
  stop "$TR_SENT" false "[]" hJ; blocked
}

@test "handoff point without a timestamp plus a fresh marker: blocks" {
  add r_user "go"; add r_skill; add r_result
  mark hN; silent
  stop "$TR_SENT" false "[]" hN; blocked
}

@test "marker does not rescue a missing closing sentence" {
  add r_user "go"; add r_skill_ts 30; add r_result
  mark hC; silent
  stop "just text" false "[]" hC; blocked
  reason_of | grep -qF 'Handoff güncel'
  ! reason_of | grep -qF 'PushNotification yok'
}

r_cmd_ts() { jq -nc --arg ts "$(ts "$1")" '{type:"user",timestamp:$ts,origin:{kind:"human"},message:{role:"user",content:"<command-message>memokit:handoff</command-message>\n<command-name>/memokit:handoff</command-name>"}}'; }

@test "typed command with a timestamp, fresh marker, closing sentence: silent" {
  add r_cmd_ts 30; add r_meta "skill text"
  mark hT; silent
  stop "$TR_SENT" false "[]" hT; silent
}

@test "typed command, marker older than the command record: blocks for the push" {
  add r_cmd_ts 30; add r_meta "skill text"
  mark hU; m="$(sent_marker hU)"; [ -n "$m" ]
  printf '%s' "$(( $(date -u +%s) - 3600 ))" > "$m"
  stop "$TR_SENT" false "[]" hU; blocked
  reason_of | grep -qF 'PushNotification yok'
}

@test "skill call with a timestamp, then a notification turn, marker after the call: silent" {
  add r_user "go"; add r_skill_ts 30; add r_result; add r_text "waiting"
  add r_notif "<task-notification>done</task-notification>"
  mark hK; silent
  stop "$TR_SENT" false "[]" hK; silent
}

@test "marker equal to the handoff-point second counts (boundary)" {
  e=$(( $(date -u +%s) - 60 ))
  add r_user "go"
  jq -nc --argjson e "$e" '{type:"assistant",timestamp:($e | strftime("%Y-%m-%dT%H:%M:%S.123Z")),message:{role:"assistant",content:[{type:"tool_use",id:"t1",name:"Skill",input:{skill:"memokit:handoff"}}]}}' >> "$TR"
  add r_result
  mark hB; m="$(sent_marker hB)"; [ -n "$m" ]
  printf '%s' "$e" > "$m"
  stop "$TR_SENT" false "[]" hB; silent
}

@test "mark-push.sh writes an all-digits epoch for the payload's session" {
  before="$(date -u +%s)"
  mark sW; silent
  m="$(sent_marker sW)"; [ -n "$m" ]
  v="$(cat "$m")"
  case "$v" in ''|*[!0-9]*) echo "$v"; false ;; esac
  [ "$v" -ge "$before" ]
  [ "$v" -le "$(( $(date -u +%s) + 1 ))" ]
}

@test "mark-push.sh writes nothing when memokit is not active, and never follows a symlink" {
  mk_project none
  mark sX; silent
  [ -z "$(sent_marker sX)" ]
  mk_project
  mark sY; m="$(sent_marker sY)"; [ -n "$m" ]
  rm -f "$m"; ln -s "$BATS_TEST_TMPDIR/elsewhere" "$m"
  mark sY; silent
  [ ! -e "$BATS_TEST_TMPDIR/elsewhere" ]
}

@test "mark-push.sh ignores a subagent's push (payload with agent_id)" {
  run_hook mark-push.sh "$(jq -nc --arg cwd "$PROJ" '{hook_event_name:"PostToolUse",tool_name:"PushNotification",session_id:"sG",agent_id:"a1",cwd:$cwd}')"
  silent
  [ -z "$(sent_marker sG)" ]
}
