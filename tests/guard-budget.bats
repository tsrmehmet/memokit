#!/usr/bin/env bats
load helpers

# 0.8.0 final wave (C1, C2): every PreToolUse guard decides before the 5 s
# hook timeout, whatever the command does to its scanner. Each payload below
# took 5 to 40+ s (or never finished) before the fix and was then let
# through by Claude Code. Measured under tr_TR.UTF-8, the locale in which
# bash 3.2's pattern operations are slowest.

BCFG='{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":["src","tests"],
"careful":{"patterns":[{"match":"flyctl deploy","label":"fly"}]}}'

# tr_TR.UTF-8 when the machine has it (macOS, the user's locale); a missing
# locale would make bash and perl print setlocale warnings into the hook
# output (Docker ubuntu, CI runners), so fall back to C.UTF-8 there.
setup() {
  if locale -a 2>/dev/null | grep -qi '^tr_TR\.utf-\{0,1\}8$'; then
    export LANG=tr_TR.UTF-8 LC_ALL=tr_TR.UTF-8
  else
    export LANG=C.UTF-8 LC_ALL=C.UTF-8
  fi
}

rep() { s="$1" awk -v n="$2" 'BEGIN { s = ENVIRON["s"]; for (i = 0; i < n; i++) printf "%s", s }'; }

# hook_file HOOK FILE [AGENT] -- run HOOK on the Bash command in FILE (a
# subagent payload when AGENT is given); sets output/status, ms (wall) and
# cpu: the hook's user+sys CPU time in ms, its children included (the bash
# time keyword, TIMEFORMAT='%U %S'). The 2 s bounds below are on cpu: they
# exist to catch a superlinear pattern blow-up (seconds of CPU), and a busy
# machine stretches wall time without one. 2 s: the heaviest payloads take
# 750-970 ms of CPU on an M4 Max (more under load, more on a Docker
# runner), half the hook's own 4 s CPU budget.
hook_file() {
  local pl="$BATS_TEST_TMPDIR/payload.json" tf="$BATS_TEST_TMPDIR/cpu.txt" t0 t1
  jq -Rs --arg cwd "$PROJ" --arg a "${3:-}" \
    '{tool_name:"Bash",tool_input:{command:.},cwd:$cwd,session_id:"s1"} + (if $a == "" then {} else {agent_id:$a} end)' < "$2" > "$pl"
  rm -f "$tf"
  t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
  run perl -e 'alarm 10; exec @ARGV' "$MK_BASH" -c 'TIMEFORMAT="%U %S"; { time "$0" "$1" < "$2" 2>/dev/null; } 2> "$3"' \
    "$MK_BASH" "$HOOKS/$1" "$pl" "$tf"
  t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
  ms=$((t1 - t0))
  cpu="$(tr ',' '.' < "$tf" 2>/dev/null | LC_ALL=C awk 'NF == 2 { printf "%d", ($1 + $2) * 1000 }')"
  cpu="${cpu:-99999}"
  # A reading at or past the 2 s bound is measured again, up to twice, and
  # the smallest cpu reading counts. A shared CI runner now and
  # then charges one run several times its usual CPU (the same fixture reads
  # 300 ms and 3000 ms in two runs of the same commit); a superlinear
  # blow-up is slow on every run, so the minimum still catches it. The bound
  # itself does not move. output, status and ms stay those of the first run.
  local i c2 m2
  for i in 1 2; do
    [ "$cpu" -ge 2000 ] || break
    rm -f "$tf"
    t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    perl -e 'alarm 10; exec @ARGV' "$MK_BASH" -c 'TIMEFORMAT="%U %S"; { time "$0" "$1" < "$2" > /dev/null 2>&1; } 2> "$3"' \
      "$MK_BASH" "$HOOKS/$1" "$pl" "$tf" || true
    t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    m2=$((t1 - t0))
    c2="$(tr ',' '.' < "$tf" 2>/dev/null | LC_ALL=C awk 'NF == 2 { printf "%d", ($1 + $2) * 1000 }')"
    c2="${c2:-99999}"
    echo "$(basename "$2"): ${cpu} ms cpu at the bound, measured again: ${c2} ms cpu (${m2} ms wall)" >&3
    [ "$c2" -ge "$cpu" ] || cpu="$c2"
  done
}

# check HOOK FILE AGENT -- a deny, printed once, in under 3 s.
check() {
  hook_file "$1" "$2" "$3"
  echo "$(basename "$2") $1: ${ms} ms" >&3
  [ "$status" -eq 0 ] || { echo "$2: status $status"; return 1; }
  [ "$(decision)" = deny ] || { echo "$2: expected deny, got [${output:0:200}]"; return 1; }
  [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision":')" -eq 1 ] || { echo "$2: deny printed more than once"; return 1; }
  [ "$ms" -lt 3000 ] || { echo "$2: ${ms} ms"; return 1; }
}

mk_payloads() {
  local d="$BATS_TEST_TMPDIR" nl='
'
  printf 'echo {a,b,c,d}{a,b,c,d}{a,b,c,d}{a,b,c,d}{a,b,c,d}{a,b,c,d}{a,b,c,d}{a,b,c,d}' > "$d/brace8"
  { rep "<<1$nl" 16000; printf 'git push origin deploy'; } > "$d/heredoc16k"
  rep "ls ../x$nl" 1000 > "$d/dotdot8k"
  rep "ls ../x$nl" 2500 > "$d/dotdot20k"
  rep "echo \$x$nl" 2500 > "$d/dollar20k"
  rep "ls x{a,b}$nl" 2000 > "$d/bracelines20k"
  { printf '$X push '; rep ')' 3900; printf " 'a;b'$nl"; printf '$X push '; rep ')' 3900; printf " 'a;b'"; } > "$d/parens"
  { rep "<<1$nl" 16000; printf 'echo x > src/a.cs'; } > "$d/edit_heredoc16k"
  { rep "<<1$nl" 6000; printf "cp /tmp/x src/y.cs"; } > "$d/edit_heredoc6k"
  rep "echo x > src/a.cs$nl" 3800 > "$d/edit_echo64k"
}

@test "C1: the subagent guard denies the review's slow commands within 3 s" {
  mk_project "$BCFG"
  mk_payloads
  local f bad=0
  check guard-subagent-authority.sh "$BATS_TEST_TMPDIR/heredoc16k" agent-1 || bad=1
  # the other shapes carry no git ban: decided (allowed) in time, never out of time
  for f in brace8 dotdot8k dotdot20k dollar20k bracelines20k parens; do
    hook_file guard-subagent-authority.sh "$BATS_TEST_TMPDIR/$f" agent-1
    echo "$f: ${ms} ms" >&3
    [ "$status" -eq 0 ] && [ "$ms" -lt 3000 ] || { echo "$f: status $status, $ms ms"; bad=1; }
    lacks "$output" 'ran out of time' || bad=1
  done
  [ "$bad" = 0 ]
}

@test "C2: guard-edit decides the review's slow commands within 3 s" {
  mk_project "$BCFG"
  mk_payloads
  local f bad=0
  for f in edit_heredoc16k edit_heredoc6k edit_echo64k; do
    check guard-edit.sh "$BATS_TEST_TMPDIR/$f" || bad=1
  done
  [ "$bad" = 0 ]
  # 3 800 copies of one target are one distinct target: the write deny, not
  # the too-many-targets one
  reason | grep -qF 'Writing under' || { echo "$(reason | cut -c1-160)"; false; }
}

@test "C1 (M4): guard-destructive decides the parenthesis run in time, not as out of time" {
  mk_project "$BCFG"
  mk_payloads
  hook_file guard-destructive.sh "$BATS_TEST_TMPDIR/parens"
  [ "$status" -eq 0 ] || { echo "status $status"; false; }
  [ "$ms" -lt 3000 ] || { echo "${ms} ms"; false; }
  lacks "$output" 'ran out of time'
}

# burn HOOK MODE CMD [AGENT] -- run HOOK with the test-only MEMOKIT_TEST_BURN
# hook (lib/budget.sh); sets output/status and the wall time in s.
burn() {
  local s=$SECONDS
  export MEMOKIT_TEST_BURN="$2"
  run_hook "$1" "$(bash_payload "$3" "${4:-}")"
  unset MEMOKIT_TEST_BURN
  secs=$((SECONDS - s))
}

@test "C1/C2: the subagent guard and guard-edit deny when they run out of time or crash" {
  mk_project "$BCFG"
  local h a m
  for h in guard-subagent-authority.sh guard-edit.sh; do
    a=""; [ "$h" = guard-subagent-authority.sh ] && a=agent-1
    for m in 1 sub cpu; do
      burn "$h" "$m" 'ls -la' "$a"
      # the watchdog (1, sub) answers in about 3.3 s; the CPU limit alone
      # (cpu) after 4 s of CPU time, slower in wall time on a busy runner
      lim=5; [ "$m" = cpu ] && lim=9
      [ "$secs" -le "$lim" ] || { echo "$h $m took $secs s"; false; }
      [ "$(decision)" = deny ] || { echo "$h $m: [$output]"; false; }
      [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision":')" -eq 1 ]
      reason | grep -qF 'ran out of time' || { echo "$h $m: $(reason)"; false; }
    done
    burn "$h" crash 'ls -la' "$a"
    printf '%s' "$output" | grep -qF '"permissionDecision": "deny"' || { echo "$h crash: [$output]"; false; }
    printf '%s' "$output" | grep -qF 'could not finish'
    # a decision made before the watchdog fires is kept: a pass stays
    # silent, a deny is printed once
    burn "$h" late 'ls -la' "$a"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$h late pass: [$output]"; false; }
  done
  burn guard-subagent-authority.sh late2 'git commit -m x' agent-1
  [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision":')" -eq 1 ] || { echo "late2: [$output]"; false; }
  reason | grep -qF 'git commit'
  lacks "$output" 'ran out of time'
  burn guard-edit.sh late2 'echo x > src/a.cs'
  [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision":')" -eq 1 ] || { echo "late2: [$output]"; false; }
  lacks "$output" 'ran out of time'
  # without the test hook the same commands are decided as before
  run_hook guard-subagent-authority.sh "$(bash_payload 'ls -la' agent-1)"
  [ -z "$output" ]
  run_hook guard-edit.sh "$(bash_payload 'ls -la')"
  [ -z "$output" ]
}

@test "C1: a long document and a command past 64 KiB are judged, not refused as too large" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR" nl='
'
  # a long document written with a heredoc passes
  { printf "cat > docs/x.md <<'EOF'\n"; rep "Word is here. Next line, see ../notes and the {draft}.$nl" 400; printf 'EOF\n'; } > "$d/doc"
  hook_file guard-subagent-authority.sh "$d/doc" agent-1
  echo "doc: ${ms} ms" >&3
  [ -z "$output" ] || { echo "$(reason | cut -c1-200)"; false; }
  [ "$ms" -lt 3000 ]
  # more than 64 KiB: no size bound, plain words pass; a ban at the end still denies
  rep "echo hello world$nl" 4000 > "$d/big"
  hook_file guard-subagent-authority.sh "$d/big" agent-1
  [ -z "$output" ] || { echo "$(reason | cut -c1-200)"; false; }
  { rep "echo hello world$nl" 4000; printf 'git push origin x'; } > "$d/big_push"
  hook_file guard-subagent-authority.sh "$d/big_push" agent-1
  [ "$(decision)" = deny ]; reason | grep -qF 'may NOT push'
}

@test "C1: upper-case words are matched without a process per word (3000 quoted lines, 4000 Echo lines)" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR" nl='
' f
  { printf "printf '%%s\\n' '"; rep "Word is here, line.$nl" 3000; printf "' > docs/x.md"; } > "$d/capdoc"
  rep "Echo line $nl" 4000 > "$d/echo4000"
  for f in capdoc echo4000; do
    hook_file guard-subagent-authority.sh "$d/$f" agent-1
    echo "$f: ${ms} ms, ${cpu} ms cpu" >&3
    [ -z "$output" ] || { echo "$f: $(reason | cut -c1-200)"; false; }
    [ "$ms" -lt 3000 ] && [ "$cpu" -lt 2000 ] || { echo "$f: $ms ms, $cpu ms cpu"; false; }
  done
}

@test "C1: 5000 'sh -' words on one line are judged and allowed within the bounds" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR"
  rep 'sh - ' 5000 > "$d/shdash"
  hook_file guard-subagent-authority.sh "$d/shdash" agent-1
  echo "shdash: ${ms} ms, ${cpu} ms cpu" >&3
  [ -z "$output" ] || { echo "shdash: $(reason | cut -c1-200)"; false; }
  [ "$ms" -lt 3000 ] && [ "$cpu" -lt 2000 ] || { echo "shdash: $ms ms, $cpu ms cpu"; false; }
}

@test "C1: 1024 shell -c layers at the end of a 30 KB line are judged and allowed within the bounds" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR"
  { rep 'x ' 15000; rep 'bash -c true; ' 1024; } > "$d/layers"
  hook_file guard-subagent-authority.sh "$d/layers" agent-1
  echo "layers: ${ms} ms, ${cpu} ms cpu" >&3
  [ -z "$output" ] || { echo "layers: $(reason | cut -c1-200)"; false; }
  [ "$ms" -lt 3000 ] && [ "$cpu" -lt 2000 ] || { echo "layers: $ms ms, $cpu ms cpu"; false; }
}

@test "C2: guard-edit: more than 64 distinct write targets deny the main session only" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR"
  awk 'BEGIN { for (i = 0; i < 100; i++) printf "echo x > out/f%d.txt\n", i }' > "$d/many"
  hook_file guard-edit.sh "$d/many"
  [ "$(decision)" = deny ]; reason | grep -qF 'more than 64'
  hook_file guard-edit.sh "$d/many" agent-1
  [ -z "$output" ]
  awk 'BEGIN { for (i = 0; i < 50; i++) printf "echo x > out/f%d.txt\n", i }' > "$d/some"
  hook_file guard-edit.sh "$d/some"
  [ -z "$output" ]
}

@test "C1/C2: heredoc bodies are data (one awk pass), bash -c bodies are commands" {
  mk_project "$BCFG"
  local T='	'
  # subagent: a git command in a heredoc body is text; in bash -c it runs
  run_hook guard-subagent-authority.sh "$(bash_payload "cat > docs/x.md <<'EOF'
git commit -m x
EOF" agent-1)"
  [ -z "$output" ] || { echo "$(reason)"; false; }
  run_hook guard-subagent-authority.sh "$(bash_payload "cat > docs/x.md <<-\"END\"
${T}git commit -m x
${T}${T}END
git status" agent-1)"
  [ -z "$output" ] || { echo "$(reason)"; false; }
  run_hook guard-subagent-authority.sh "$(bash_payload "cat > docs/x.md <<EOF
x
EOF
git commit -m y" agent-1)"
  [ "$(decision)" = deny ]
  local c
  for c in 'bash -c "git commit -m x"' "sh -c 'git stash'" 'zsh -c "echo a; git push origin main"'; do
    run_hook guard-subagent-authority.sh "$(bash_payload "$c" agent-1)"
    [ "$(decision)" = deny ] || { echo "allowed: $c"; false; }
  done
  run_hook guard-subagent-authority.sh "$(bash_payload 'bash -c "echo git commit is a phrase"' agent-1)"
  [ -z "$output" ]
  # guard-edit (main session): a write in a heredoc body is text, the
  # heredoc's own redirect is a write
  run_hook guard-edit.sh "$(bash_payload "cat > docs/x.md <<'EOF'
cp /tmp/x src/y.cs
EOF")"
  [ -z "$output" ] || { echo "$(reason)"; false; }
  run_hook guard-edit.sh "$(bash_payload "cat > src/x.cs <<EOF
x
EOF")"
  [ "$(decision)" = deny ]
  run_hook guard-edit.sh "$(bash_payload "echo a 2>&1 >| src/z.cs")"
  [ "$(decision)" = deny ]
  run_hook guard-edit.sh "$(bash_payload "echo a 2>&1 > docs/z.md")"
  [ -z "$output" ]
}

@test "N1: a jq that stalls before the first decision still gets the budget deny within 4 s (all three guards)" {
  mk_project "$BCFG"
  local stub="$BATS_TEST_TMPDIR/stalljq" h a pl t0 t1 opath="$PATH"
  mkdir -p "$stub"
  printf '#!/bin/sh\nsleep 20\nexec %s "$@"\n' "$(command -v jq)" > "$stub/jq"
  chmod +x "$stub/jq"
  for h in guard-destructive.sh guard-subagent-authority.sh guard-edit.sh; do
    a=""; [ "$h" = guard-subagent-authority.sh ] && a=agent-1
    pl="$(bash_payload 'ls -la' "$a")"
    export PATH="$stub:$opath"
    t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    run_hook "$h" "$pl"
    t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    export PATH="$opath"
    echo "$h: $((t1 - t0)) ms" >&3
    [ "$((t1 - t0))" -lt 4000 ] || { echo "$h took $((t1 - t0)) ms"; false; }
    [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision": "deny"')" -eq 1 ] || { echo "$h: [$output]"; false; }
    printf '%s' "$output" | grep -qF 'ran out of time' || { echo "$h: [$output]"; false; }
  done
}

@test "Residuals 2: a watchdog whose sleep is killed from outside still denies; an early exit leaves no sleep" {
  mk_project "$BCFG"
  local h a d="$BATS_TEST_TMPDIR" hp c wd sl i t0 t1
  for h in guard-destructive.sh guard-subagent-authority.sh guard-edit.sh; do
    a=""; [ "$h" = guard-subagent-authority.sh ] && a=agent-1
    bash_payload "ssh prod.example.com 'systemctl restart x'" "$a" > "$d/pl.json"
    t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    MEMOKIT_TEST_BURN=1 "$MK_BASH" "$HOOKS/$h" < "$d/pl.json" > "$d/out.json" 2>/dev/null &
    hp=$!
    # the watchdog is the hook's child whose child is a sleep
    wd=""; sl=""; i=0
    while [ -z "$sl" ] && [ "$i" -lt 40 ]; do
      for c in $(pgrep -P "$hp"); do
        sl="$(pgrep -x -P "$c" sleep | head -n 1)"
        [ -n "$sl" ] && { wd="$c"; break; }
      done
      [ -n "$sl" ] || sleep 0.05
      i=$((i + 1))
    done
    [ -n "$sl" ] || { kill "$hp" 2>/dev/null; echo "$h: no watchdog sleep found"; false; }
    sleep 0.5
    kill "$sl"
    wait "$hp" || true
    t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
    echo "$h: $((t1 - t0)) ms" >&3
    output="$(cat "$d/out.json")"
    [ "$(decision)" = deny ] || { echo "$h: [$output]"; false; }
    [ "$(printf '%s\n' "$output" | grep -c '"permissionDecision":')" -eq 1 ]
    reason | grep -qF 'ran out of time'
    # the watchdog answered at once, not the CPU limit at 4 s
    [ "$((t1 - t0))" -lt 3000 ] || { echo "$h took $((t1 - t0)) ms"; false; }
  done
  # a hook that decides early stops its watchdog and the watchdog's sleep
  bash_payload 'ls -la' agent-1 > "$d/pl.json"
  "$MK_BASH" "$HOOKS/guard-subagent-authority.sh" < "$d/pl.json" > "$d/out.json" 2>/dev/null &
  hp=$!
  wait "$hp"
  [ ! -s "$d/out.json" ]
  sleep 0.3
  ! pgrep -f '^sleep 3\.3$' >/dev/null || { pgrep -fl '^sleep 3\.3$'; false; }
}

# 0.10.0: the state check on a 64 KiB command (write targets only,
# mk_bash_write_targets), the writing word near the end, decides within 2 s of
# CPU (tr_TR.UTF-8 when listed, setup()); long single lines of write-position
# words that never name a state file do too.
@test "state: guard-destructive decides a 64 KiB command with a state write within 2 s of CPU" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR" nl='
' f n
  { rep "ls src/a.cs$nl" 5400; printf 'cp f /tmp/memokit-1-careful-pending'; } > "$d/st_tail"
  { printf 'cp'; rep ' $x/memokit-a' 5000; printf ' /tmp/memokit-1-careful-grants'; } > "$d/st_cpline"
  { printf 'echo x | tee'; rep ' -a $x/memokit' 4600; printf ' "$T/careful-grants"'; } > "$d/st_teeline"
  { rep "echo x >> \$T/memokit.log$nl" 2500; printf 'dd if=f of=$TMPDIR/memokit-1-careful-active'; } > "$d/st_dd"
  for f in st_tail st_cpline st_teeline st_dd; do
    n="$(wc -c < "$d/$f")"; [ "$n" -gt 60000 ] && [ "$n" -le 65536 ] || { echo "$f: $n bytes"; false; }
    hook_file guard-destructive.sh "$d/$f"
    echo "$f: ${ms} ms wall, ${cpu} ms cpu" >&3
    [ "$(decision)" = deny ] || { echo "$f: expected deny, got [${output:0:200}]"; false; }
    reason | grep -qF 'approval files are blocked' || { echo "$f: $(reason | cut -c1-200)"; false; }
    [ "$cpu" -lt 2000 ] || { echo "$f: ${cpu} ms cpu (${ms} ms wall)"; false; }
  done
  # near misses on one long line: cp sources, tee words without an
  # expansion, > targets without memokit-/careful-
  { printf 'cp'; rep ' $x/memokit-a' 5000; printf ' ./dst'; } > "$d/st_cpsrc"
  { printf 'echo x | tee'; rep ' -a /x/memokit-' 4300; printf ' out'; } > "$d/st_teelit"
  { rep 'echo x > $T/memokit; ' 3100; printf 'ls'; } > "$d/st_gt"
  { printf 'cp /tmp/memokit-$h-y'; rep ' 2>/dev/null' 5400; printf ' ./dst'; } > "$d/st_redirsrc"
  for f in st_cpsrc st_teelit st_gt st_redirsrc; do
    n="$(wc -c < "$d/$f")"; [ "$n" -gt 60000 ] && [ "$n" -le 65536 ] || { echo "$f: $n bytes"; false; }
    hook_file guard-destructive.sh "$d/$f"
    echo "$f: ${ms} ms wall, ${cpu} ms cpu" >&3
    lacks "$(reason)" 'approval files are blocked'
    [ "$cpu" -lt 2000 ] || { echo "$f: ${cpu} ms cpu (${ms} ms wall)"; false; }
  done
}

# careful-config (the session-start snapshot) is a literal state name:
# careful-state within 2 s of CPU at 64 KiB, and past the cap too.
@test "state: a write to careful-config is careful-state within 2 s of CPU, at 64 KiB and past the cap" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR" nl='
' f n
  { rep "ls src/a.cs$nl" 5400; printf 'echo {} > /x/memokit-1-careful-config-s1'; } > "$d/cfg_tail"
  { rep "ls src/a.cs$nl" 6000; printf 'cp a /x/memokit-1-Careful-Config-s1'; } > "$d/cfg_big"
  for f in cfg_tail cfg_big; do
    n="$(wc -c < "$d/$f" | tr -d ' ')"
    hook_file guard-destructive.sh "$d/$f"
    echo "$f ($n bytes): ${ms} ms wall, ${cpu} ms cpu" >&3
    [ "$(decision)" = deny ] || { echo "$f: expected deny, got [${output:0:200}]"; false; }
    reason | grep -qF 'approval files are blocked' || { echo "$f: $(reason | cut -c1-200)"; false; }
    [ "$cpu" -lt 2000 ] || { echo "$f: ${cpu} ms cpu (${ms} ms wall)"; false; }
  done
  [ "$(wc -c < "$d/cfg_tail")" -le 65536 ]
  [ "$(wc -c < "$d/cfg_big")" -gt 65536 ]
}

# Final review (item 3): the guard splits words unquoted (set -- $SEG, the
# cd and config loops); without set -f each */* was globbed against the
# hook's cwd. A project of 20 000 directories with two files each: one
# ls */* and 40 segments of it, and 300 case arms (glob command words:
# follow-up R2, decided once per distinct word), are ordinary, decided
# within 2 s of CPU and never a budget deny.
@test "noglob: the subagent guard does not glob the command against a 20 000-directory project" {
  mk_project
  local d="$BATS_TEST_TMPDIR" f
  (cd "$PROJ" && awk 'BEGIN { for (i = 0; i < 20000; i++) print "d" i }' | xargs mkdir &&
    awk 'BEGIN { for (i = 0; i < 20000; i++) print "d" i "/a\nd" i "/b" }' | xargs touch)
  printf 'ls */*' > "$d/ng_one"
  rep 'ls */* ; ' 40 > "$d/ng_40"
  { printf 'case $x in'; awk 'BEGIN { for (i = 0; i < 150; i++) printf " a%d|*) echo %d ;; g%d*) ;;", i, i, i }'; printf ' esac'; } > "$d/ng_case"
  cd "$PROJ"
  for f in ng_one ng_40 ng_case; do
    hook_file guard-subagent-authority.sh "$d/$f" agent-1
    echo "$f: ${ms} ms wall, ${cpu} ms cpu" >&3
    [ "$status" -eq 0 ] || { echo "$f: status $status"; false; }
    [ -z "$output" ] || [ "$(decision)" = allow ] || { echo "$f: $(reason | cut -c1-200)"; false; }
    [ "$cpu" -lt 2000 ] || { echo "$f: ${cpu} ms cpu (${ms} ms wall)"; false; }
  done
}
# 0.8.4: the label greps run byte-wise after _mk_cf_fold, which maps the long s,
# the Kelvin sign, the sharp s, the ligatures and the Unicode spaces to ASCII
# (one sed per distinct text that holds one; the raw and the folded text are
# both searched). A command dense with those sequences decides within 2 s of
# CPU, at 64 KiB and past the cap (big_fold).
@test "fold: the guard decides a 64 KiB command dense with long s, Kelvin signs, ligatures and Unicode spaces within 2 s of CPU" {
  mk_project "$BCFG"
  local d="$BATS_TEST_TMPDIR" f n ls k u3 fi sz
  ls="$(printf '\xc5\xbf')"; k="$(printf '\xe2\x84\xaa')"; u3="$(printf '\xe3\x80\x80')"
  fi="$(printf '\xef\xac\x81')"; sz="$(printf '\xc3\x9f')"
  { printf 'cp'; rep ' $x/memokit-a' 2500; rep "$fi$sz" 6000; printf ' ./dst'; } > "$d/fold_lig"
  { printf 'cp'; rep ' $x/memokit-a' 2500; rep "$ls" 15000; printf ' ./dst'; } > "$d/fold_ls"
  { printf 'cp'; rep ' $x/memokit-a' 2500; rep "x$u3" 8000; printf ' ./dst'; } > "$d/fold_u3"
  { printf 'echo x | tee'; rep " -a memo${k}it-a" 4200; printf ' out'; } > "$d/fold_k"
  { printf 'psql -c "'; rep "drop${u3}tab${ls}e " 4400; printf 'x"'; } > "$d/fold_sql"
  for f in fold_lig fold_ls fold_u3 fold_k fold_sql; do
    n="$(wc -c < "$d/$f")"; [ "$n" -gt 60000 ] && [ "$n" -le 65536 ] || { echo "$f: $n bytes"; false; }
    hook_file guard-destructive.sh "$d/$f"
    echo "$f: ${ms} ms wall, ${cpu} ms cpu" >&3
    [ "$cpu" -lt 2000 ] || { echo "$f: ${cpu} ms cpu (${ms} ms wall)"; false; }
  done
  { printf 'cp'; rep " $ls$fi$u3" 8000; printf ' ./dst'; } > "$d/big_fold"
  n="$(wc -c < "$d/big_fold")"; [ "$n" -gt 65536 ] && [ "$n" -le 80000 ] || { echo "big_fold: $n bytes"; false; }
  hook_file guard-destructive.sh "$d/big_fold"
  echo "big_fold: ${ms} ms wall, ${cpu} ms cpu" >&3
  [ "$status" -eq 0 ] || { echo "big_fold: status $status"; false; }
  [ "$cpu" -lt 2000 ] || { echo "big_fold: ${cpu} ms cpu (${ms} ms wall)"; false; }
}
