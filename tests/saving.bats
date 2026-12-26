#!/usr/bin/env bats
load helpers

# The saving line, on made-up transcripts in a temporary HOME. No real session
# file is read.

SID=0a000000-0000-7000-8000-00000000c0de
C1=0b000000-0000-7000-8000-000000000001
C2=0b000000-0000-7000-8000-000000000002
# the names Claude Code gives its subagent files
A=agent-a000000000000000a.jsonl
B=agent-a000000000000000b.jsonl
C=agent-a000000000000000c.jsonl
F=agent-a000000000000000f.jsonl

setup() {
  export HOME="$BATS_TEST_TMPDIR/ev ş"
  mkdir -p "$HOME"
  unset CLAUDE_CONFIG_DIR CODEX_HOME CLAUDE_CODE_SESSION_ID
  SAVING="$MK_REPO/core/bin/memokit-saving.sh"
  CL="$HOME/.claude/projects/-p"
  CX="$HOME/.codex/sessions/2026/01/02"
  AG="$HOME/.gemini/antigravity-cli/brain"
}

# sv TOOL [ARGS...] -- run merges stderr, so an exact output covers it too.
sv() {
  local tool="$1"
  shift
  run "$MK_BASH" "$SAVING" --tool "$tool" --session "$SID" --lang en "$@"
}
is() {
  [ "$status" -eq 0 ] && [ "$output" = "$1" ] || { echo "status $status"; echo "got:  $output"; echo "want: $1"; return 1; }
}
silent() {
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "want silence: $status $output"; return 1; }
}
# line N KEPT SESSION -- the English line.
line() {
  local s=subagents
  [ "$1" != 1 ] || s=subagent
  printf '%s %s · about %s tokens of context kept out of this session · this session: %s' "$1" "$s" "$2" "$3"
}

# cl ID INPUT [CACHE_READ [CACHE_NEW]] -- one assistant record of Claude Code.
cl() {
  printf '{"type":"assistant","message":{"id":"%s","content":[{"type":"text","text":"SECRET-TEXT"}],"usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"output_tokens":99999}}}\n' "$1" "$2" "${3:-0}" "${4:-0}"
}
user() { printf '{"type":"user","message":{"content":"SECRET-TEXT usage input_tokens"}}\n'; }
# claude_session [LAST] -- the main file and two subagents that grew by 30000
# and 180000.
claude_session() {
  mkdir -p "$CL/$SID/subagents/workflows/w1"
  { user; cl m1 1000; cl m2 10 "${1:-200000}" 9990; } > "$CL/$SID.jsonl"
  { user; cl a1 5 10000 4995; cl a1 5 10000 4995; cl a2 20000 25000; } > "$CL/$SID/subagents/$A"
  { cl b1 20000; cl b2 200000; cl b3 150000; } > "$CL/$SID/subagents/workflows/w1/$B"
  printf 'not a transcript\n' > "$CL/$SID/subagents/workflows/w1/journal.jsonl"
}

# cx_file ID [PARENT] -- a rollout with its first record; prints its path.
cx_file() {
  local f="$CX/rollout-2026-01-02T03-04-05-$1.jsonl" more=""
  mkdir -p "$CX"
  if [ -n "${2:-}" ]; then
    more="$(printf ',"parent_thread_id":"%s","session_id":"%s","source":{"subagent":{"thread_spawn":{"parent_thread_id":"%s","depth":1}}}' "$2" "$2" "$2")"
  fi
  printf '{"type":"session_meta","payload":{"id":"%s"%s,"base_instructions":"SECRET-TEXT token_count"}}\n' "$1" "$more" > "$f"
  [ -z "${2:-}" ] || printf '{"type":"session_meta","payload":{"id":"%s","forked_from_id":"x"}}\n' "$2" >> "$f"
  printf '{"type":"event_msg","payload":{"type":"token_count","info":null}}\n' >> "$f"
  printf '%s\n' "$f"
}
# cx INPUT [TOTAL] -- a token count of Codex; the cached part is inside INPUT.
cx() {
  printf '{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":%s},"last_token_usage":{"input_tokens":%s,"cached_input_tokens":9000}}}}\n' "${2:-$1}" "$1"
}
codex_session() {
  local p a b o
  p="$(cx_file "$SID")"; { cx 20000 1; cx 210000 2; } >> "$p"
  a="$(cx_file "$C1" "$SID")"; { cx 15000 3; cx 45000 4; cx 40000 5; } >> "$a"
  b="$(cx_file "$C2" "$SID")"; { cx 26000 6; cx 206000 7; } >> "$b"
  # another session and its child
  o="$(cx_file 0c000000-0000-7000-8000-000000000009)"; cx 5 8 >> "$o"
  o="$(cx_file 0c000000-0000-7000-8000-000000000008 0c000000-0000-7000-8000-000000000009)"
  { cx 1000 9; cx 900000 10; } >> "$o"
}

# ag ID -- the transcript of a conversation; records on stdin.
ag_log() { mkdir -p "$AG/$1/.system_generated/logs"; cat > "$AG/$1/.system_generated/logs/transcript.jsonl"; }
ag() {
  printf '{"source":"MODEL","content":"SECRET-TEXT","input_tokens":%s,"cache_read_tokens":%s,"output_tokens":99999}\n' "$1" "${2:-0}"
}
ag_child() {
  mkdir -p "$AG/$1/.system_generated/subagents"
  printf '{"conversationId":"%s","subagentDescriptor":{"typeName":"self","role":"r"},"state":"DONE"}\n' "$2" \
    > "$AG/$1/.system_generated/subagents/$2.json"
}
antigravity_session() {
  { ag 11000; ag 10000 200000; printf '{"source":"USER_EXPLICIT","content":"SECRET-TEXT"}\n'; } | ag_log "$SID"
  { ag 11937; ag 12000 30000; ag 603 12000; } | ag_log "$C1"
  { ag 10000; ag 100000 90000; } | ag_log "$C2"
  ag_child "$SID" "$C1"
  ag_child "$SID" "$C2"
}

@test "claude: two subagents, nested files, a repeated message id, the last context of the session" {
  claude_session
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "claude: CLAUDE_CONFIG_DIR is followed" {
  claude_session
  mv "$HOME/.claude" "$HOME/elsewhere"
  sv claude
  silent
  export CLAUDE_CONFIG_DIR="$HOME/elsewhere"
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "claude: a side record of the session file and a zero record are no call" {
  claude_session
  { printf '{"type":"assistant","isSidechain":true,"message":{"id":"s1","usage":{"input_tokens":5}}}\n'
    cl z1 0; } >> "$CL/$SID.jsonl"
  { cl z2 0; } >> "$CL/$SID/subagents/$A"
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "claude: records copied from the session into a subagent are not its calls" {
  claude_session
  { cl m1 1000; cl m2 10 200000 9990; cl f1 215000; cl f2 225000; } > "$CL/$SID/subagents/$F"
  sv claude
  is "$(line 3 0.2M 210k)"
  { cl m1 1000; } > "$CL/$SID/subagents/$F"
  sv claude
  silent
}

@test "claude: only agent-a, 16 hex digits and .jsonl names a subagent" {
  claude_session
  local n
  for n in agent-acompact-1 agent-acompact-000000000000000a agent-aprompt_suggestion-0a1b2c agent-x \
    agent-a000000000000000 agent-a000000000000000aa agent-a000000000000000g; do
    { cl "$n-1" 100000; cl "$n-2" 900000; } > "$CL/$SID/subagents/$n.jsonl"
  done
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "codex: the children by their first record; cached input is not added twice" {
  codex_session
  sv codex
  is "$(line 2 0.2M 210k)"
  mv "$HOME/.codex" "$HOME/cx home"
  sv codex
  silent
  export CODEX_HOME="$HOME/cx home"
  sv codex
  is "$(line 2 0.2M 210k)"
}

@test "codex: a child of a child counts; records copied from the session do not" {
  codex_session
  local g
  g="$(cx_file 0d000000-0000-7000-8000-000000000003 "$C1")"
  { cx 20000 1; cx 210000 2; cx 30000 11; cx 130000 12; } >> "$g"
  sv codex
  is "$(line 3 0.3M 210k)"
}

@test "antigravity: input and cache read, the subagents by their records" {
  antigravity_session
  sv antigravity
  is "$(line 2 0.2M 210k)"
}

@test "antigravity: a child of a child counts" {
  antigravity_session
  { ag 1000; ag 101000; } | ag_log 0d000000-0000-7000-8000-000000000003
  ag_child "$C1" 0d000000-0000-7000-8000-000000000003
  sv antigravity
  is "$(line 3 0.3M 210k)"
}

@test "the Turkish line has a comma; --external adds the number only" {
  claude_session
  run "$MK_BASH" "$SAVING" --tool claude --session "$SID" --lang tr --external 2
  is "2 alt ajan · bu oturuma girmeyen yaklaşık 0,2M token · bu oturum: 210k · 2 dış model çalıştırması"
  sv claude --external 0
  is "$(line 2 0.2M 210k)"
  sv claude --external 1
  is "$(line 2 0.2M 210k) · 1 external run"
  sv claude --external 12
  is "$(line 2 0.2M 210k) · 12 external runs"
  rm "$CL/$SID/subagents/workflows/w1/$B"
  sv claude
  is "$(line 1 30k 210k)"
  run "$MK_BASH" "$SAVING" --tool claude --session "$SID" --lang tr
  is "1 alt ajan · bu oturuma girmeyen yaklaşık 30k token · bu oturum: 210k"
}

# one_child GROWTH SESSION
one_child() {
  rm -rf "$CL"
  mkdir -p "$CL/$SID/subagents"
  cl m1 "$2" > "$CL/$SID.jsonl"
  { cl a1 1000; cl a2 $(($1 + 1000)); } > "$CL/$SID/subagents/$A"
}

@test "numbers: the borders of k and M" {
  local c
  for c in "0 500 0k 0k" "999 1000 0k 1k" "99999 999999 99k 999k" "100000 1000000 0.1M 1.0M" \
    "900000 1099999 0.9M 1.0M" "999999 1100000 0.9M 1.1M" "1000000 2050000 1.0M 2.0M" "12340000 10 12.3M 0k"; do
    set -- $c
    one_child "$1" "$2"
    sv claude
    is "$(line 1 "$3" "$4")" || { echo "case: $c"; return 1; }
  done
}

@test "the line is the same under other locales" {
  claude_session
  local l
  local c=0 u=0
  # only installed locales: bash itself warns about another one
  for l in $(locale -a | grep -iE '^(C|C\.utf-?8|en_US\.utf-?8|tr_TR\.utf-?8|de_DE\.utf-?8)$'); do
    case "$l" in C) c=1 ;; *) u=$((u + 1)) ;; esac
    run env LC_ALL="$l" LANG="$l" "$MK_BASH" "$SAVING" --tool claude --session "$SID" --lang tr
    [ "$output" = "2 alt ajan · bu oturuma girmeyen yaklaşık 0,2M token · bu oturum: 210k" ] || { echo "$l: $output"; return 1; }
  done
  [ "$c" -eq 1 ] && [ "$u" -ge 1 ] || { echo "locales tried: C $c, UTF-8 $u"; return 1; }
}

@test "the id: whole, its last 12, no other" {
  claude_session
  run "$MK_BASH" "$SAVING" --tool claude --session 00000000c0de --lang en
  is "$(line 2 0.2M 210k)"
  local id
  for id in 202601020304 c0de 0a000000-0000-7000-8000-00000000c0df claude-00000000c0de; do
    run "$MK_BASH" "$SAVING" --tool claude --session "$id" --lang en
    silent || { echo "id: $id"; return 1; }
  done
  codex_session
  run "$MK_BASH" "$SAVING" --tool codex --session 00000000c0de --lang en
  is "$(line 2 0.2M 210k)"
  antigravity_session
  run "$MK_BASH" "$SAVING" --tool antigravity --session 00000000c0de --lang en
  is "$(line 2 0.2M 210k)"
}

@test "two sessions that match the id: nothing; the whole id still tells them apart" {
  claude_session
  codex_session
  antigravity_session
  local other=0e000000-0000-7000-8000-00000000c0de t
  mkdir -p "$HOME/.claude/projects/-q"
  cl m1 5 > "$HOME/.claude/projects/-q/$other.jsonl"
  cx_file "$other" >/dev/null
  cx 5 | ag_log "$other"
  for t in claude codex antigravity; do
    run "$MK_BASH" "$SAVING" --tool "$t" --session 00000000c0de --lang en
    silent || { echo "$t"; return 1; }
    sv "$t"
    is "$(line 2 0.2M 210k)" || { echo "$t whole"; return 1; }
  done
  cp "$CL/$SID.jsonl" "$HOME/.claude/projects/-q/"
  sv claude
  silent
}

@test "no session, no subagent: nothing" {
  local t
  for t in claude codex antigravity; do
    sv "$t" --external 3
    silent || { echo "$t without a folder"; return 1; }
  done
  mkdir -p "$CL" "$CX"
  cl m1 5 > "$CL/$SID.jsonl"
  cx 5 >> "$(cx_file "$SID")"
  ag 5 | ag_log "$SID"
  for t in claude codex antigravity; do
    sv "$t" --external 3
    silent || { echo "$t without a subagent"; return 1; }
  done
  mkdir -p "$CL/$SID/subagents" "$AG/$SID/.system_generated/subagents"
  sv claude
  silent
  sv antigravity
  silent
}

@test "a cut last line: the whole lines before it count" {
  claude_session
  printf '{"type":"assistant","message":{"id":"m9","usage":{"input_tokens":9' >> "$CL/$SID.jsonl"
  printf '{"type":"assistant","mess' >> "$CL/$SID/subagents/$A"
  sv claude
  is "$(line 2 0.2M 210k)"
  # a broken last line that has its line end
  printf '\n' >> "$CL/$SID/subagents/$A"
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "a broken line in the middle of a subagent: nothing" {
  claude_session
  { printf '{"type":"assistant","mess\n'; user; } >> "$CL/$SID/subagents/$A"
  sv claude
  silent
}

@test "a broken line in the middle of the session file: nothing" {
  claude_session
  printf '{"type":"assistant","mess\n' >> "$CL/$SID.jsonl"
  user >> "$CL/$SID.jsonl"
  sv claude
  silent
  # it may have held the id of a copied record, a later call does not mend that
  cl m3 250000 >> "$CL/$SID.jsonl"
  sv claude
  silent
  # two broken ends: the first one is in the middle
  claude_session
  printf '{"x\n{"y' >> "$CL/$SID.jsonl"
  sv claude
  silent
}

@test "one child that cannot be read: nothing" {
  claude_session
  local f="$CL/$SID/subagents/$C"
  : > "$f"
  sv claude
  silent
  user > "$f"
  sv claude
  silent
  printf '{"type":"assistant","message":{"id":"c","usage":{"input_tokens":"SECRET-TEXT"}}}\n' > "$f"
  sv claude
  silent
  if [ "$(id -u)" != 0 ]; then
    cl c1 5 > "$f"
    chmod 000 "$f"
    sv claude
    silent
  fi
}

@test "one child that cannot be read: nothing (codex, antigravity)" {
  codex_session
  cx_file 0d000000-0000-7000-8000-000000000004 "$SID" >/dev/null
  sv codex
  silent
  antigravity_session
  ag_child "$SID" 0d000000-0000-7000-8000-000000000004
  sv antigravity
  silent
  rm "$AG/$SID/.system_generated/subagents/0d000000-0000-7000-8000-000000000004.json"
  sv antigravity
  is "$(line 2 0.2M 210k)"
  printf 'SECRET-TEXT {' > "$AG/$SID/.system_generated/subagents/x.json"
  sv antigravity
  silent
  printf '{"conversationId":"../../x"}' > "$AG/$SID/.system_generated/subagents/x.json"
  sv antigravity
  silent
}

@test "claude: a call that another subagent had first: nothing" {
  claude_session
  { cl a1 5 10000 4995; cl a2 20000 25000; cl c1 41000; cl c2 45000; } > "$CL/$SID/subagents/$C"
  sv claude
  silent
}

@test "codex: a call that another subagent had first: nothing" {
  codex_session
  local g
  g="$(cx_file 0d000000-0000-7000-8000-000000000003 "$C1")"
  { cx 15000 3; cx 45000 4; cx 66000 11; cx 70000 12; } >> "$g"
  sv codex
  silent
}

@test "a context that is no count of tokens: nothing" {
  local v f
  for v in -5 1.5 2000000000000 12345678901234567890; do
    for f in "$SID.jsonl" "$SID/subagents/$A"; do
      rm -rf "$CL"
      claude_session
      cl n1 "$v" >> "$CL/$f"
      cl n2 30000 >> "$CL/$f"
      sv claude
      silent || { echo "claude $v in $f"; return 1; }
    done
  done
  codex_session
  cx -5 77 >> "$CX/rollout-2026-01-02T03-04-05-$C1.jsonl"
  sv codex
  silent
  antigravity_session
  ag 12345678901234567890 >> "$AG/$C1/.system_generated/logs/transcript.jsonl"
  sv antigravity
  silent
}

# sorted_find -- a find that hands the rollouts to awk in name order, so that a
# test says what jq reads between what.
sorted_find() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/find" <<'EOF'
#!/bin/bash
case " $* " in
  *" -exec awk "*) "$REAL_FIND" "$1" -type f -name "$5" | LC_ALL=C sort | tr '\n' '\0' | xargs -0 awk "$8" ;;
  *) exec "$REAL_FIND" "$@" ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/find"
  REAL_FIND="$(command -v find)"
  export REAL_FIND PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "codex: a record that names no parent takes no child away" {
  codex_session
  sorted_find
  # read between the first child and the second one
  local n="$C1-z"
  printf '{"type":"session_meta","payload":{"id":"%s","parent_thread_id":null,"source":{"subagent":{"thread_spawn":{"depth":1}}}}}\n' "$n" \
    > "$CX/rollout-2026-01-02T03-04-05-${C1}z.jsonl"
  sv codex
  is "$(line 2 0.2M 210k)"
}

@test "codex: a child is a spawned thread that names its parent" {
  codex_session
  local g="$CX/rollout-2026-01-02T03-04-05-0d000000-0000-7000-8000-000000000006.jsonl"
  # a parent but no thread_spawn record is no subagent
  printf '{"type":"session_meta","payload":{"id":"f1","parent_thread_id":"%s","source":"cli"}}\n' "$SID" > "$g"
  { cx 1000 21; cx 900000 22; } >> "$g"
  sv codex
  is "$(line 2 0.2M 210k)"
  # nor is another kind of internal thread
  printf '{"type":"session_meta","payload":{"id":"f1","parent_thread_id":"%s","source":{"subagent":"review"}}}\n' "$SID" > "$g"
  { cx 1000 21; cx 900000 22; } >> "$g"
  sv codex
  is "$(line 2 0.2M 210k)"
}

@test "a folder or a rollout that cannot be listed or read: nothing" {
  [ "$(id -u)" != 0 ] || skip "root reads everything"
  local f t g=0b000000-0000-7000-8000-000000000003
  claude_session
  codex_session
  antigravity_session
  { ag 1000; ag 500000; } | ag_log "$g"
  ag_child "$C1" "$g"
  mkdir -p "$HOME/.codex/sessions/2025"
  for t in "claude $CL/$SID/subagents" "claude $CL/$SID/subagents/workflows" "codex $HOME/.codex/sessions/2025" \
    "codex $CX/rollout-2026-01-02T03-04-05-0c000000-0000-7000-8000-000000000009.jsonl" \
    "codex $CX/rollout-2026-01-02T03-04-05-$C1.jsonl" "codex $CX/rollout-2026-01-02T03-04-05-$C2.jsonl" \
    "antigravity $AG/$SID/.system_generated/subagents" "antigravity $AG/$C1/.system_generated/subagents"; do
    f="${t#* }"
    chmod 000 "$f"
    sv "${t%% *}"
    chmod 700 "$f"
    silent || { echo "$t"; return 1; }
  done
}

@test "--external: a leading zero is no octal; seven digits are a wrong call" {
  claude_session
  sv claude --external 08
  is "$(line 2 0.2M 210k) · 8 external runs"
  sv claude --external 1234567
  [ "$status" -eq 2 ] || { echo "$status $output"; return 1; }
}

@test "codex: a first record of a child that is cut: nothing" {
  codex_session
  printf '{"type":"session_meta","payload":{"id":"x","parent_thread_id":"%s' "$SID" \
    > "$CX/rollout-2026-01-02T03-04-05-0d000000-0000-7000-8000-000000000005.jsonl"
  sv codex
  silent
  # a child of a child: its parent is not the session
  printf '{"type":"session_meta","payload":{"id":"x","parent_thread_id":"%s' "$C1" \
    > "$CX/rollout-2026-01-02T03-04-05-0d000000-0000-7000-8000-000000000005.jsonl"
  sv codex
  silent
}

# linked PATH -- moves PATH out of the session folder and leaves a link.
linked() {
  rm -rf "$HOME/out"
  mv "$1" "$HOME/out"
  ln -s "$HOME/out" "$1"
}

@test "links: nothing is followed out of the session folder" {
  local p
  for p in "$CL" "$CL/$SID.jsonl" "$CL/$SID" "$CL/$SID/subagents" "$CL/$SID/subagents/workflows" \
    "$CL/$SID/subagents/$A"; do
    rm -rf "$HOME/.claude"
    claude_session
    linked "$p"
    sv claude
    silent || { echo "$p"; return 1; }
  done
  for p in "$CX" "$CX/rollout-2026-01-02T03-04-05-$C1.jsonl"; do
    rm -rf "$HOME/.codex"
    codex_session
    linked "$p"
    sv codex
    silent || { echo "$p"; return 1; }
  done
  for p in "$AG/$SID" "$AG/$SID/.system_generated" "$AG/$C1" "$AG/$C1/.system_generated/logs" \
    "$AG/$C1/.system_generated/logs/transcript.jsonl" "$AG/$SID/.system_generated/subagents"; do
    rm -rf "$HOME/.gemini"
    antigravity_session
    linked "$p"
    sv antigravity
    silent || { echo "$p"; return 1; }
  done
}

@test "links: a session folder that is itself a link is read" {
  claude_session
  linked "$HOME/.claude"
  sv claude
  is "$(line 2 0.2M 210k)"
}

@test "a wrong call: exit 2 and a usage line, without the argument" {
  local bad
  for bad in "" "--tool claude --lang en" "--tool claude --session $SID" "--tool x --session $SID --lang en" \
    "--tool claude --session $SID --lang de" "--tool claude --session a*b --lang en" \
    "--tool claude --session ../x --lang en" "--tool claude --session a_b --lang en" \
    "--tool claude --session $SID --lang en --external x" "--tool claude --session $SID --lang en --external -1" \
    "--tool claude --session $SID --lang en --external" "--tool claude --session $SID --lang en SECRET-TEXT"; do
    run bash -c 'set -f; "$1" "$2" $3' _ "$MK_BASH" "$SAVING" "$bad"
    [ "$status" -eq 2 ] && [ "${lines[0]}" = "usage: memokit-saving.sh --tool claude|codex|antigravity --session ID --lang tr|en [--external N]" ] \
      && [ "${#lines[@]}" -eq 1 ] || { echo "$bad: $status $output"; return 1; }
  done
  run "$MK_BASH" "$SAVING" --tool claude --session "" --lang en
  [ "$status" -eq 2 ]
}

@test "the code handoff's command runs with the session id of the shell" {
  claude_session
  local l
  l="$(grep -F 'memokit-saving.sh"' "$MK_REPO/core/procedures/code/handoff.md")"
  l="$(printf '%s' "$l" | sed "s/^ *//; s/<lang>/en/; s/<n>/1/; s|<core>|$MK_REPO/core|")"
  run env CLAUDE_CODE_SESSION_ID="$SID" "$MK_BASH" -c "$l"
  is "$(line 2 0.2M 210k) · 1 external run"
}

@test "both handoffs: before the closing sentence, silent when empty, never tokens saved" {
  local f a b
  for f in core/procedures/handoff.md core/procedures/code/handoff.md; do
    a="$(grep -nF -m1 'memokit-saving.sh' "$MK_REPO/$f" | cut -d: -f1)"
    b="$(grep -nF -m1 "Handoff is up to date — just say 'continue'" "$MK_REPO/$f" | cut -d: -f1)"
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || { echo "$f: $a $b"; return 1; }
    grep -qF 'When it prints nothing, say nothing about it' "$MK_REPO/$f" || { echo "$f silence"; return 1; }
    grep -qF 'context kept out of the session, never tokens saved' "$MK_REPO/$f" || { echo "$f name"; return 1; }
    grep -qF 'before the closing sentence' "$MK_REPO/$f" || { echo "$f place"; return 1; }
  done
}
