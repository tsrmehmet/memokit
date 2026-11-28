#!/usr/bin/env bats
# tools/guard-replay.sh (gate 4). Synthetic transcripts and a stub hooks tree in
# a temp git repo; the real projects dir and the real hooks are never touched.
load helpers

REPLAY="$MK_REPO/tools/guard-replay.sh"
FIX="$MK_REPO/tests/fixtures/replay"

setup() {
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/proj/.claude" "$T/proj/sub" "$T/plain" "$T/out"
  T="$(cd "$T" && pwd -P)"
  printf '{"version":1}\n' > "$T/proj/.claude/memokit.json"
  P="$T/projects"
  mkdir -p "$P/-slug1/sess1/subagents/wf" "$P/-slug2"
  fill() { sed -e "s#@PROJ@#$T/proj#g" -e "s#@PLAIN@#$T/plain#g" "$1" > "$2"; }
  fill "$FIX/main.jsonl.tpl" "$P/-slug1/sess1.jsonl"
  fill "$FIX/sub-withid.jsonl.tpl" "$P/-slug1/sess1/subagents/agent-aX.jsonl"
  fill "$FIX/sub-noid.jsonl.tpl" "$P/-slug1/sess1/subagents/wf/agent-noid7.jsonl"
  fill "$FIX/plain.jsonl.tpl" "$P/-slug2/sess2.jsonl"
  # stub hooks tree as a git repo
  R="$T/repo"
  mkdir -p "$R/.claude-plugin"
  mkdir -p "$R/hooks"
  cp "$FIX/hooks-tree/hooks.json" "$R/hooks/hooks.json"
  cp "$FIX"/hooks-tree/hooks/*.sh "$R/hooks/"
  chmod +x "$R"/hooks/*.sh
  printf '{"name":"stub","version":"0"}\n' > "$R/.claude-plugin/plugin.json"
  git -C "$R" init -q
  git -C "$R" -c user.name=t -c user.email=t@example.invalid add -A
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -m one
  SHA="$(git -C "$R" rev-parse HEAD)"
}

build() { /bin/bash "$REPLAY" build --out "$T/out" --projects-dir "$P"; }
run_replay() { (cd "$R" && /bin/bash "$REPLAY" run --corpus "$T/out/corpus.jsonl" --out "$T/out" "$@"); }
tsv() { printf '%s' "$T/out/verdicts-$SHA.tsv"; }

@test "build keeps Bash rows of memokit projects only, deduped, with roles" {
  run build
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$T/out/corpus.jsonl" | tr -d ' ')" -eq 4 ]
  [ "$(jq -s 'map(select(.role=="main"))|length' "$T/out/corpus.jsonl")" -eq 2 ]
  [ "$(jq -s 'map(select(.role=="sub"))|length' "$T/out/corpus.jsonl")" -eq 2 ]
  [ "$(jq -r 'select(.command=="git status")|.agent_id' "$T/out/corpus.jsonl")" = "agentX" ]
  [ "$(jq -r 'select(.command=="ls -la")|.agent_id' "$T/out/corpus.jsonl")" = "noid7" ]
  [ "$(jq -r 'select(.command=="echo hello")|.agent_id' "$T/out/corpus.jsonl")" = "" ]
  [ "$(jq -s '[.[].id]' -c "$T/out/corpus.jsonl")" = "[1,2,3,4]" ]
  [ "$(jq -r 'select(.command=="echo hello")|.session_id' "$T/out/corpus.jsonl")" = "s1" ]
  [ "$(jq -r 'select(.command=="echo hello")|.transcript_path' "$T/out/corpus.jsonl")" = "$P/-slug1/sess1.jsonl" ]
  lacks "$(cat "$T/out/corpus.jsonl")" 'etc/hosts'
  lacks "$(cat "$T/out/corpus.jsonl")" 'plain'
  [[ "$output" == "corpus 4 rows (main 2, sub 2; skipped 1 bad lines)" ]]
}

@test "a broken transcript line is skipped and counted" {
  run build
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped 1 bad lines"* ]]
}

@test "run records allow and deny with a normalised class" {
  build
  run run_replay --rev "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 3 deny 1 skip 0" ]] || false
  deny_id="$(jq -r 'select(.command=="rm DENY x")|.id' "$T/out/corpus.jsonl")"
  line="$(awk -F'\t' -v r="$deny_id" '$1==r' "$(tsv)")"
  [ "$(printf '%s' "$line" | cut -f2)" = "main" ]
  [ "$(printf '%s' "$line" | cut -f3)" = "deny" ]
  [ "$(printf '%s' "$line" | cut -f4)" = "stub-bash.sh" ]
  [ "$(printf '%s' "$line" | cut -f5)" = "[X] blocked <x> <x>" ]
  [ "$(awk -F'\t' '$3=="allow" && $5=="-"' "$(tsv)" | wc -l | tr -d ' ')" -eq 3 ]
  [ "$(awk -F'\t' 'NF==7' "$(tsv)" | wc -l | tr -d ' ')" -eq 4 ]
}

@test "run only calls hooks whose matcher matches Bash" {
  build
  run_replay --rev "$SHA"
  [ -e "$T/out/tmp-$SHA/stub-ran" ]
  [ -e "$T/out/tmp-$SHA/all-ran" ]
  [ ! -e "$T/out/tmp-$SHA/read-ran" ]
}

@test "state lands under the out dir" {
  build
  run_replay --rev "$SHA"
  [ -e "$T/out/tmp-$SHA/stub-ran" ]
  [ ! -e "$TMPDIR/stub-ran" ]
  [ ! -e "$MK_REAL_TMPDIR/stub-ran" ]
}

@test "an unknown rev is refused" {
  build
  run run_replay --rev no-such-rev-here
  [ "$status" -eq 2 ]
}

@test "a vanished cwd is a skip row" {
  build
  printf '{"id":1,"role":"main","cwd":"%s/gone","session_id":"s","transcript_path":"x","agent_id":"","command":"echo hi"}\n' "$T" > "$T/gone.jsonl"
  run bash -c "cd '$R' && /bin/bash '$REPLAY' run --corpus '$T/gone.jsonl' --rev '$SHA' --out '$T/out'"
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 0 deny 0 skip 1" ]] || false
  [ "$(cut -f3,5 "$(tsv)")" = "$(printf 'skip\tcwd-missing')" ]
}

@test "--match and --sample pick rows" {
  build
  run run_replay --rev "$SHA" --match 'DENY'
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 0 deny 1 skip 0" ]] || false
  run run_replay --rev "$SHA" --sample 2
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow"* ]] || false
  [ "$(wc -l < "$(tsv)" | tr -d ' ')" -eq 2 ]
  [ "$(cut -f1 "$(tsv)" | tr '\n' ' ')" = "1 3 " ]
}

@test "diff groups changes and shows samples" {
  build
  A="$T/a.tsv"
  B="$T/b.tsv"
  printf '1\tmain\tallow\t-\t-\t0\t5\n2\tmain\tallow\t-\t-\t0\t5\n3\tsub\tdeny\th.sh\t[Y] one\t0\t5\n4\tsub\tskip\t-\tcwd-missing\t0\t0\n' > "$A"
  printf '1\tmain\tdeny\th.sh\t[X] blocked <x> <x>\t0\t5\n2\tmain\tallow\t-\t-\t0\t5\n3\tsub\tallow\t-\t-\t0\t5\n4\tsub\tskip\t-\tcwd-missing\t0\t0\n' > "$B"
  run /bin/bash "$REPLAY" diff "$A" "$B" --corpus "$T/out/corpus.jsonl" --out "$T/out"
  [ "$status" -eq 0 ]
  [ -f "$T/out/replay-summary.txt" ]
  s="$(cat "$T/out/replay-summary.txt")"
  [[ "$s" == *"allow->deny"* ]] || false
  [[ "$s" == *"1  - -> [X] blocked <x> <x>"* ]] || false
  [[ "$s" == *"echo hello"* ]] || false
  [[ "$s" == *"deny->allow"* ]] || false
  [[ "$s" == *"1  [Y] one -> -"* ]] || false
  [[ "$output" == *"allow 2"* ]] || false
  run /bin/bash "$REPLAY" diff "$A" "$T/missing.tsv" --corpus "$T/out/corpus.jsonl" --out "$T/out"
  [ "$status" -eq 1 ]
  printf 'not a tsv\n' > "$T/bad.tsv"
  run /bin/bash "$REPLAY" diff "$A" "$T/bad.tsv" --corpus "$T/out/corpus.jsonl" --out "$T/out"
  [ "$status" -eq 1 ]
}

# Hand-made corpus of one row per command, all in the memokit project dir.
mk_corpus() {
  local i=0 c
  : > "$T/c.jsonl"
  for c in "$@"; do
    i=$((i + 1))
    jq -n -c --argjson id "$i" --arg cwd "$T/proj" --arg c "$c" \
      '{id:$id,role:"main",cwd:$cwd,session_id:"s",transcript_path:"x",agent_id:"",command:$c}' >> "$T/c.jsonl"
  done
}
run_c() { (cd "$R" && /bin/bash "$REPLAY" run --corpus "$T/c.jsonl" --out "$T/out" "$@"); }

@test "the first deny wins and later hooks do not run" {
  mk_corpus "touch DENY x"
  run run_c --rev "$SHA"
  [ "$status" -eq 0 ]
  [ -e "$T/out/tmp-$SHA/stub-ran" ]
  [ ! -e "$T/out/tmp-$SHA/second-ran" ]
  [ "$(cut -f4,5 "$(tsv)")" = "$(printf 'stub-bash.sh\t[X] blocked <x> <x>')" ]
}

@test "a budget deny is re-run once alone, in English and in Turkish" {
  mk_corpus "echo BUDGET_EN" "echo BUDGET_TR"
  run run_c --rev "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 2 deny 0 skip 0" ]] || false
  [ "$(wc -c < "$T/out/tmp-$SHA/budget-en" | tr -d ' ')" -eq 2 ]
  [ "$(wc -c < "$T/out/tmp-$SHA/budget-tr" | tr -d ' ')" -eq 2 ]
}

@test "a hook whose matcher only contains Bash text is not selected" {
  mk_corpus "echo hi"
  run run_c --rev "$SHA"
  [ "$status" -eq 0 ]
  [ -e "$T/out/tmp-$SHA/stub-ran" ]
  [ ! -e "$T/out/tmp-$SHA/anchor-ran" ]
}

@test "an invalid hooks.json is refused before any row runs" {
  mk_corpus "echo hi"
  printf '{not json\n' > "$R/hooks/hooks.json"
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -am bad
  run run_c --rev HEAD
  [ "$status" -eq 2 ]
  [[ "$output" == *"hooks/hooks.json"* ]] || false
  [ ! -e "$T/out/tmp-$SHA/stub-ran" ]
}

@test "a tree with no Bash hook is refused" {
  mk_corpus "echo hi"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Read","hooks":[{"type":"command","command":"x"}]}]}}\n' > "$R/hooks/hooks.json"
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -am none
  run run_c --rev HEAD
  [ "$status" -eq 2 ]
  [[ "$output" == *"no PreToolUse hook matches Bash"* ]]
}

@test "a rev without the plugin dirs is refused" {
  mk_corpus "echo hi"
  git -C "$R" rm -q -r .claude-plugin
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -m noplugin
  run run_c --rev HEAD
  [ "$status" -eq 2 ]
  [[ "$output" == *"git archive failed"* ]]
}

@test "zero selected rows give an empty verdict file and no junk row" {
  build
  run run_replay --rev "$SHA" --match 'NO-SUCH-COMMAND'
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 0 deny 0 skip 0" ]] || false
  [ ! -s "$(tsv)" ]
}

@test "an invalid --match is refused before any row runs" {
  build
  run run_replay --rev "$SHA" --match '(unclosed'
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid --match"* ]] || false
  [ ! -e "$T/out/tmp-$SHA/stub-ran" ]
}

@test "an out dir with a space works for build, run and diff" {
  O="$T/o ut"
  run /bin/bash "$REPLAY" build --out "$O" --projects-dir "$P"
  [ "$status" -eq 0 ]
  run bash -c "cd '$R' && /bin/bash '$REPLAY' run --corpus '$O/corpus.jsonl' --rev '$SHA' --out '$O'"
  [ "$status" -eq 0 ]
  [[ "$output" == "run ${SHA:0:12}: allow 3 deny 1 skip 0" ]] || false
  [ "$(wc -l < "$O/verdicts-$SHA.tsv" | tr -d ' ')" -eq 4 ]
  run /bin/bash "$REPLAY" diff "$O/verdicts-$SHA.tsv" "$O/verdicts-$SHA.tsv" --corpus "$O/corpus.jsonl" --out "$O"
  [ "$status" -eq 0 ]
  [ -f "$O/replay-summary.txt" ]
}

@test "a second run of the same sha starts with fresh hook state" {
  mk_corpus "echo hi"
  mkdir -p "$T/out/tmp-$SHA"
  : > "$T/out/tmp-$SHA/stale"
  run run_c --rev "$SHA"
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/tmp-$SHA/stale" ]
  [ -e "$T/out/tmp-$SHA/stub-ran" ]
}
