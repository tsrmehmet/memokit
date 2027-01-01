#!/usr/bin/env bats
load helpers

@test "no init hint by default" {
  mk_project none
  run_hook session-start.sh '{}'; [ -z "$output" ]
}
@test "init hint in git repo without config when opted in" {
  mk_project none
  LANG=tr_TR.UTF-8 MEMOKIT_INIT_HINT=1 run_hook session-start.sh '{}'
  ctx | grep -q '/memokit:init'
}
@test "no hint in legacy project" {
  mk_project none; mkdir -p "$PROJ/.claude/hooks"
  MEMOKIT_INIT_HINT=1 run_hook session-start.sh '{}'; [ -z "$output" ]
}
@test "no hint outside git" {
  d="$(mktemp -d)"; export CLAUDE_PROJECT_DIR="$d"
  MEMOKIT_INIT_HINT=1 run_hook session-start.sh '{}'; [ -z "$output" ]
}
@test "legacy MEMOKIT_NO_INIT_HINT=1 wins over MEMOKIT_INIT_HINT=1" {
  mk_project none
  MEMOKIT_INIT_HINT=1 MEMOKIT_NO_INIT_HINT=1 run_hook session-start.sh '{}'; [ -z "$output" ]
}
@test "injects header, STATE and resume note" {
  mk_project
  run_hook session-start.sh '{}'
  ctx | grep -q '\[Demo — oturum açılışı\]'
  ctx | grep -q 'Sıradaki adım: demo'
  ctx | grep -q '/memokit:resume'
}
@test "health script output included; missing script reported" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"tr","sessionStart":{"healthScript":"scripts/kh.sh"}}'
  run_hook session-start.sh '{}'; ctx | grep -q 'scripts/kh.sh'
  mkdir -p "$PROJ/scripts"; printf '#!/bin/sh\necho HEALTH-OK\n' > "$PROJ/scripts/kh.sh"; chmod +x "$PROJ/scripts/kh.sh"
  run_hook session-start.sh '{}'; ctx | grep -q 'HEALTH-OK'
}
mk_outside_script() {
  out="$(mktemp -d "${MK_FIXTMP}/mkout.XXXXXX")"; out="$(cd "$out" && pwd)"
  printf '#!/bin/sh\ntouch "%s/RAN"\n' "$out" > "$out/kh.sh"; chmod +x "$out/kh.sh"
}
@test "health script outside the project root is not run" {
  mk_outside_script
  mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"language\":\"tr\",\"sessionStart\":{\"healthScript\":\"../$(basename "$out")/kh.sh\"}}"
  # mk_project and the outside dir share MK_FIXTMP, so ../<out> reaches it.
  [ "$(dirname "$PROJ")" = "$(dirname "$out")" ]
  run_hook session-start.sh '{}'
  [ ! -e "$out/RAN" ]
  ctx | grep -q 'proje kökünün dışına'
}
@test "health script under a symlinked dir that leaves the root is not run" {
  mk_outside_script
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"tr","sessionStart":{"healthScript":"scripts/kh.sh"}}'
  ln -s "$out" "$PROJ/scripts"
  run_hook session-start.sh '{}'
  [ ! -e "$out/RAN" ]
  ctx | grep -q 'proje kökünün dışına'
}
@test "symlinked health script file is not run" {
  mk_outside_script
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","sessionStart":{"healthScript":"scripts/kh.sh"}}'
  mkdir -p "$PROJ/scripts"; ln -s "$out/kh.sh" "$PROJ/scripts/kh.sh"
  run_hook session-start.sh '{}'
  [ ! -e "$out/RAN" ]
  ctx | grep -q 'outside the project root'
}
@test "missing docs are reported" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"tr","sessionStart":{"docs":["docs/RULES.md — kurallar"]}}'
  run_hook session-start.sh '{}'
  ctx | grep -q 'docs/RULES.md'
  ctx | grep -qi 'eksik'
}
@test "unknown key warned" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"tr","colour":1}'
  run_hook session-start.sh '{}'; ctx | grep -q 'colour'
}
@test "control characters in STATE still yield valid json" {
  mk_project; printf 'a\033b\001c\n' > "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  printf '%s' "$output" | jq -e . >/dev/null
}
@test "invalid config still injects STATE with warning" {
  mk_project '{"version":1,"project":{"name":"D","tag":"bad"}}'
  run_hook session-start.sh '{}'
  ctx | grep -q 'memokit.json'; ctx | grep -q 'Sıradaki adım'
}
@test "invalid config still runs the risk scan without leaking the secret" {
  mk_project '{"version":1,"project":{"name":"D","tag":"bad"}}'
  printf '%s' '{"permissions":{"allow":["Bash(sshpass -p hunter2pass ssh root@203.0.113.9 uptime)"]}}' > "$PROJ/.claude/settings.local.json"
  run_hook session-start.sh '{}'
  ctx | grep -q 'memokit.json'
  ctx | grep -q 'Sıradaki adım'
  ctx | grep -q 'sshpass-p'
  lacks "$output" 'hunter2pass'
}

# --- 0.5.0: temp leftovers + low disk ---------------------------------------
lo_setup() {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","scratch":{"reportMinMB":1}}'
  mk_temp_tree
  export TMPDIR="$(mktemp -d "${MK_FIXTMP}/mkss.XXXXXX")"
  unset MEMOKIT_SCRATCH_OFF MEMOKIT_DISK_OFF
  export MEMOKIT_DF_KB=$((500*1048576))
  # report-only (0.6.0) behaviour; the auto-clean tests unset it
  export MEMOKIT_AUTOCLEAN_OFF=1
  OLDS="aaaaaaaa-0000-0000-0000-000000000001"
  mk_blob "$TT_PROJ/$OLDS/scratchpad/f" 2048
  : > "$TT_TDIR/$OLDS.jsonl"; touch -t 202001010000 "$TT_TDIR/$OLDS.jsonl"
  touch -t 202001010000 "$TT_TDIR/$TT_SID.jsonl"
}
lo_cleanup() { rm -rf "$TMPDIR" "${TROOT_LOGICAL:-}"; unset MEMOKIT_DF_KB MEMOKIT_AUTOCLEAN_OFF MEMOKIT_AUTOCLEAN_SYNC; }

@test "stale leftovers >= reportMinMB give one line naming /memokit:sweep" {
  lo_setup
  run_hook session-start.sh "$TT_PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$(ctx | grep -c '/memokit:sweep')" -eq 1 ]
  ctx | grep -q '2 MB'
  lo_cleanup
}
@test "leftovers below reportMinMB give no line" {
  lo_setup
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","scratch":{"reportMinMB":50}}'
  run_hook session-start.sh "$TT_PAYLOAD"
  ! ctx | grep -q '/memokit:sweep' || false
  lo_cleanup
}
@test "non-stale sibling is not counted" {
  lo_setup
  touch -t 203001010000 "$TT_TDIR/$OLDS.jsonl"
  run_hook session-start.sh "$TT_PAYLOAD"
  ! ctx | grep -q '/memokit:sweep' || false
  lo_cleanup
}
@test "leftover total is cached for check-disk (same file path)" {
  lo_setup
  run_hook session-start.sh "$TT_PAYLOAD"
  h="$(printf '%s' "$PROJ" | cksum | cut -d' ' -f1)"
  f="$TMPDIR/memokit-$h-temp-leftover-$TT_SID"
  [ -f "$f" ]
  [ "$(cat "$f")" -ge 2048 ]
  # check-disk's Stop path reads it
  pl="$(jq -nc --arg s "$TT_SID" --arg t "$TT_TDIR/$TT_SID.jsonl" --arg cwd "$PROJ" '{hook_event_name:"Stop",session_id:$s,transcript_path:$t,cwd:$cwd}')"
  MEMOKIT_DF_KB=$((20*1048576)) run_hook check-disk.sh "$pl"
  printf '%s' "$output" | jq -r '.systemMessage' | grep -q 'other leftovers: 2 MB'
  lo_cleanup
}
@test "cache write refuses a symlink target" {
  lo_setup
  h="$(printf '%s' "$PROJ" | cksum | cut -d' ' -f1)"
  echo keep > "$TMPDIR/victim"; ln -s "$TMPDIR/victim" "$TMPDIR/memokit-$h-temp-leftover-$TT_SID"
  run_hook session-start.sh "$TT_PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$(cat "$TMPDIR/victim")" = keep ]
  lo_cleanup
}
@test "MEMOKIT_SCRATCH_OFF=1 suppresses line and cache" {
  lo_setup
  MEMOKIT_SCRATCH_OFF=1 run_hook session-start.sh "$TT_PAYLOAD"
  ! ctx | grep -q '/memokit:sweep' || false
  ! ls "$TMPDIR"/memokit-*-temp-leftover-* >/dev/null 2>&1 || false
  lo_cleanup
}
@test "no temp tree leaves output without leftover line" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  export MEMOKIT_DF_KB=$((500*1048576))
  run_hook session-start.sh '{"session_id":"s","transcript_path":"/nonexistent/x/s.jsonl"}'
  [ "$status" -eq 0 ]
  ! ctx | grep -q '/memokit:sweep' || false
  unset MEMOKIT_DF_KB
}
@test "free space below the floor adds the low-disk line; above or off does not" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  MEMOKIT_DF_KB=$((10*1048576)) run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  ctx | grep -q '10.0 GB'; ctx | grep -q '30 GB'
  MEMOKIT_DF_KB=$((100*1048576)) run_hook session-start.sh '{}'
  ! ctx | grep -q 'DMO-DISK' || false
  MEMOKIT_DISK_OFF=1 MEMOKIT_DF_KB=$((10*1048576)) run_hook session-start.sh '{}'
  ! ctx | grep -q 'DMO-DISK'
}
@test "leftover worktrees and mk/ branches give one line naming /memokit:sweep" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  export MEMOKIT_DF_KB=$((500*1048576)) MEMOKIT_AUTOCLEAN_OFF=1
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-r1-a" -b mk/r1/a
  git -C "$PROJ" branch mk/r1/b
  run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  ctx | grep -F 'DMO-WORKTREES'
  [ "$(ctx | grep -c 'DMO-WORKTREES')" -eq 1 ]
  ctx | grep 'DMO-WORKTREES' | grep -qF '2 leftover'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep'
  ctx | grep 'DMO-WORKTREES' | grep -Eq '[0-9] (KB|MB|GB)'
  lacks "$(ctx)" 'DMO-DISK'
  [ -d "$PROJ/.claude/worktrees/mk-r1-a" ]; git -C "$PROJ" rev-parse -q --verify refs/heads/mk/r1/b
  unset MEMOKIT_DF_KB MEMOKIT_AUTOCLEAN_OFF
}
@test "no leftover worktrees or mk/ branches: no worktree line" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  git -C "$PROJ" branch feature/x
  run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  ctx | grep -q 'Sıradaki adım: demo'
  lacks "$(ctx)" 'WORKTREES'
}
@test "worktree line is in Turkish for a tr project" {
  mk_project
  git -C "$PROJ" branch mk/r1/b
  MEMOKIT_AUTOCLEAN_OFF=1 run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep'
  ctx | grep 'DMO-WORKTREES' | grep -qF 'kendin silme'
}
@test "worktree line skips the session's own worktree (payload cwd) and runs no status/rev-list/log" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/agent-me" -b feature/me
  SHIM="$(mktemp -d "${MK_FIXTMP}/mkshim.XXXXXX")"
  real="$(command -v git)"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/log"\nexec "%s" "$@"\n' "$SHIM" "$real" > "$SHIM/git"
  chmod +x "$SHIM/git"
  pl="$(jq -nc --arg c "$PROJ/.claude/worktrees/agent-me" '{cwd:$c}')"
  PATH="$SHIM:$PATH" run_hook session-start.sh "$pl"
  [ "$status" -eq 0 ]
  lacks "$(ctx)" 'WORKTREES'
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-r1-a" -b mk/r1/a
  : > "$SHIM/log"
  PATH="$SHIM:$PATH" run_hook session-start.sh "$pl"
  ctx | grep 'DMO-WORKTREES' | grep -qF '1 leftover'
  cat "$SHIM/log"
  [ "$(grep -cE '(^| )(status|rev-list|log)( |$)' "$SHIM/log")" -eq 0 ]
  rm -rf "$SHIM"
}
@test "lanes of an active run are not leftovers: the line names the run and /memokit:resume (final review I1)" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  mkdir -p "$PROJ/.claude/memokit/runs/20261018-1200"
  printf 'status: active\n' > "$PROJ/.claude/memokit/runs/20261018-1200/ledger.md"
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-20261018-1200-L1" -b mk/20261018-1200/L1
  git -C "$PROJ" branch mk/20261018-1200/L2
  run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  ctx | grep 'DMO-WORKTREES'
  lacks "$(ctx)" 'leftover worktrees'
  ctx | grep 'DMO-WORKTREES' | grep -F '20261018-1200' | grep -F '/memokit:resume' | grep -qF '2 worktrees or mk/ branches'
  # One more, unrelated lane: both lines, the leftover count excludes the run.
  git -C "$PROJ" branch mk/r9/x
  run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '1 leftover'
  [ "$(ctx | grep -c 'DMO-WORKTREES')" -eq 2 ]
  # Stopped: reported as ordinary leftovers again.
  printf 'status: stopped\n' > "$PROJ/.claude/memokit/runs/20261018-1200/ledger.md"
  run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '3 leftover'
  [ "$(ctx | grep -c 'DMO-WORKTREES')" -eq 1 ]
}
@test "active-run line is in Turkish for a tr project" {
  mk_project
  mkdir -p "$PROJ/.claude/memokit/runs/r1"; printf 'status: active\n' > "$PROJ/.claude/memokit/runs/r1/ledger.md"
  git -C "$PROJ" branch mk/r1/b
  run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -F '/memokit:resume' | grep -qF 'etkin'
}
@test "leftovers under 1 MB are shown in KB, and the line names /memokit:sweep worktrees (final review M2, M8)" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-r1-a" -b mk/r1/a
  run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES'
  ctx | grep 'DMO-WORKTREES' | grep -Eq 'hold [0-9]+ KB of disk'
  lacks "$(ctx)" '0 MB'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep worktrees'
  mk_project
  git -C "$PROJ" branch mk/r1/b
  run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep worktrees'
}

# --- 0.6.1: auto-clean at session start --------------------------------------
@test "auto-clean removes a stale temp entry at session start and says so; nothing left to sweep" {
  lo_setup; unset MEMOKIT_AUTOCLEAN_OFF
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$TT_PAYLOAD"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_PROJ/$OLDS" ]
  [ -d "$TT_SESS" ]
  ctx | grep 'DMO-DISK' | grep -qF 'removing 1 stale temp'
  ctx | grep 'DMO-DISK' | grep -qF '2 MB'
  ! ctx | grep -q '/memokit:sweep' || false
  lo_cleanup
}
@test "auto-clean keeps a stale entry holding .memokit-keep and a fresh one; the kept one is reported" {
  lo_setup; unset MEMOKIT_AUTOCLEAN_OFF
  : > "$TT_PROJ/$OLDS/scratchpad/.memokit-keep"
  S2="aaaaaaaa-0000-0000-0000-000000000002"; F3="aaaaaaaa-0000-0000-0000-000000000003"
  mk_blob "$TT_PROJ/$S2/scratchpad/f" 1024
  : > "$TT_TDIR/$S2.jsonl"; touch -t 202001010000 "$TT_TDIR/$S2.jsonl"
  mk_blob "$TT_PROJ/$F3/scratchpad/f" 1024
  : > "$TT_TDIR/$F3.jsonl"; touch -t 203001010000 "$TT_TDIR/$F3.jsonl"
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$TT_PAYLOAD"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_PROJ/$S2" ]
  [ -f "$TT_PROJ/$OLDS/scratchpad/f" ] && [ -f "$TT_PROJ/$F3/scratchpad/f" ]
  ctx | grep -qF 'removing 1 stale temp'
  [ "$(ctx | grep -c '/memokit:sweep')" -eq 1 ]
  ctx | grep '/memokit:sweep' | grep -qF '1 old temp'
  lo_cleanup
}
@test "MEMOKIT_AUTOCLEAN_OFF=1 deletes no temp entry" {
  lo_setup
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$TT_PAYLOAD"
  [ -f "$TT_PROJ/$OLDS/scratchpad/f" ]
  ! ctx | grep -qF 'removing' || false
  lo_cleanup
}
# wt_old WT -- age WT's index past staleAfterHours.
wt_old() { touch -t 202001010000 "$(git -C "$1" rev-parse --path-format=absolute --git-path index)"; }
@test "auto-clean removes old merged-clean worktrees (mk/ branch too) and merged mk/ branches; keeps fresh, dirty and unmerged ones" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  export MEMOKIT_DF_KB=$((500*1048576)) TMPDIR="$(mktemp -d "${MK_FIXTMP}/mkss.XXXXXX")"; unset MEMOKIT_AUTOCLEAN_OFF
  W="$PROJ/.claude/worktrees"
  git -C "$PROJ" worktree add -q "$W/mk-r1-a" -b mk/r1/a; wt_old "$W/mk-r1-a"
  git -C "$PROJ" worktree add -q "$W/agent-x" -b worktree-agent-x; wt_old "$W/agent-x"
  git -C "$PROJ" worktree add -q "$W/mk-r1-fresh" -b mk/r1/fresh
  git -C "$PROJ" worktree add -q "$W/mk-r1-dirty" -b mk/r1/dirty; printf 'wip\n' > "$W/mk-r1-dirty/new.txt"; wt_old "$W/mk-r1-dirty"
  git -C "$PROJ" worktree add -q "$W/mk-r1-un" -b mk/r1/un
  printf 'x\n' > "$W/mk-r1-un/x.txt"; git -C "$W/mk-r1-un" add x.txt
  git -C "$W/mk-r1-un" -c user.email=t@t -c user.name=t commit -qm x; wt_old "$W/mk-r1-un"
  git -C "$PROJ" branch mk/r1/b
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  [ ! -e "$W/mk-r1-a" ]; ! git -C "$PROJ" rev-parse -q --verify refs/heads/mk/r1/a || false
  [ ! -e "$W/agent-x" ]; git -C "$PROJ" rev-parse -q --verify refs/heads/worktree-agent-x
  ! git -C "$PROJ" rev-parse -q --verify refs/heads/mk/r1/b || false
  [ -d "$W/mk-r1-fresh" ] && [ -f "$W/mk-r1-dirty/new.txt" ] && [ -f "$W/mk-r1-un/x.txt" ]
  # this start launched the check: one line, no sweep suggestion yet
  ctx | grep 'DMO-WORKTREES' | grep -qF '6 leftover'
  ctx | grep 'DMO-WORKTREES' | grep -qF 'checking them in the background'
  ! ctx | grep -qF '/memokit:sweep' || false
  # the next start has a fresh result for the 3 left: the usual report line
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '3 leftover'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep worktrees'
  ! ctx | grep -qF 'checking them' || false
  [ -d "$W/mk-r1-fresh" ]
  # a day later (result over an hour old): still the report line; the check reruns quietly
  touch -t 202001010000 "$TMPDIR"/memokit-*-wt-autoclean
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh '{}'
  ctx | grep 'DMO-WORKTREES' | grep -qF '/memokit:sweep worktrees'
  ! ctx | grep -qF 'checking them' || false
  rm -rf "$TMPDIR"; unset MEMOKIT_DF_KB
}
@test "auto-clean keeps an old merged-clean worktree that a process runs in or that has a recent transcript" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  export TMPDIR="$(mktemp -d "${MK_FIXTMP}/mkss.XXXXXX")" CLAUDE_CONFIG_DIR="$(mktemp -d "${MK_FIXTMP}/mkcc.XXXXXX")"; unset MEMOKIT_AUTOCLEAN_OFF
  W="$(cd -P "$PROJ" && pwd -P)/.claude/worktrees"
  git -C "$PROJ" worktree add -q "$W/mk-r1-t" -b mk/r1/t; wt_old "$W/mk-r1-t"
  slug="$(printf '%s' "$W/mk-r1-t" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/$slug"; : > "$CLAUDE_CONFIG_DIR/projects/$slug/s.jsonl"
  pid=""
  if command -v lsof >/dev/null 2>&1; then
    git -C "$PROJ" worktree add -q "$W/mk-r1-p" -b mk/r1/p; wt_old "$W/mk-r1-p"
    (cd "$W/mk-r1-p" && exec sleep 60) & pid=$!
  fi
  MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh '{}'
  [ -n "$pid" ] && kill "$pid" 2>/dev/null
  [ -d "$W/mk-r1-t" ]
  if [ -n "$pid" ]; then [ -d "$W/mk-r1-p" ]; fi
  rm -rf "$TMPDIR" "$CLAUDE_CONFIG_DIR"
}
@test "MEMOKIT_AUTOCLEAN_OFF=1 removes no worktree or branch" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-r1-a" -b mk/r1/a; wt_old "$PROJ/.claude/worktrees/mk-r1-a"
  MEMOKIT_AUTOCLEAN_OFF=1 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh '{}'
  [ -d "$PROJ/.claude/worktrees/mk-r1-a" ]
  ! ctx | grep -qF 'removing'
}

# --- 0.8.1 (spec 4): the session-start config snapshot -----------------------
ss_payload() { jq -nc --arg cwd "$PROJ" --arg s "$1" --arg src "$2" '{cwd:$cwd,session_id:$s,source:$src}'; }
ss_snap() { "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_config_snapshot_file \"\$1\"" _ "{\"session_id\":\"$1\"}"; }

@test "snapshot: startup, resume and clear write the config byte for byte" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en",
  "guardedDirs":["src"]}'
  for src in startup resume clear; do
    run_hook session-start.sh "$(ss_payload "s-$src" "$src")"
    [ "$status" -eq 0 ]
    f="$(ss_snap "s-$src")"
    [ -f "$f" ] || { echo "$src: no snapshot"; false; }
    cmp -s "$f" "$PROJ/.claude/memokit.json" || { echo "$src: differs"; false; }
  done
}
@test "snapshot: compact keeps the session-start content after the live file changed" {
  mk_project
  run_hook session-start.sh "$(ss_payload s1 startup)"
  f="$(ss_snap s1)"
  cmp -s "$f" "$PROJ/.claude/memokit.json"
  printf '%s' '{"version":1,"project":{"name":"Other","tag":"OTH"},"guardedDirs":["docs"]}' > "$PROJ/.claude/memokit.json"
  run_hook session-start.sh "$(ss_payload s1 compact)"
  [ "$status" -eq 0 ]
  [ "$(cat "$f")" = "$DEFAULT_CONFIG" ]
  # compact never creates one either
  run_hook session-start.sh "$(ss_payload s2 compact)"
  [ ! -e "$(ss_snap s2)" ]
  # a later startup/clear adopts the live file
  run_hook session-start.sh "$(ss_payload s1 clear)"
  cmp -s "$f" "$PROJ/.claude/memokit.json"
}
@test "snapshot: a symlink at the snapshot path is not written through, the hook exits 0" {
  mk_project
  f="$(ss_snap s1)"
  printf 'keep' > "$BATS_TEST_TMPDIR/target"
  ln -s "$BATS_TEST_TMPDIR/target" "$f"
  run_hook session-start.sh "$(ss_payload s1 startup)"
  [ "$status" -eq 0 ]
  ctx | grep -q 'demo'
  [ "$(cat "$BATS_TEST_TMPDIR/target")" = keep ]
  # fix round 1 (M4): the refused write unlinks the planted link
  [ ! -L "$f" ] && [ ! -e "$f" ]
}
@test "snapshot: an invalid config at session start writes none and drops an older one" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"bad tag"}}'
  run_hook session-start.sh "$(ss_payload s1 startup)"
  [ "$status" -eq 0 ]
  [ ! -e "$(ss_snap s1)" ]
  # resumed session: the snapshot from its earlier valid start goes
  printf '%s' "$DEFAULT_CONFIG" > "$PROJ/.claude/memokit.json"
  run_hook session-start.sh "$(ss_payload s2 startup)"
  [ -f "$(ss_snap s2)" ]
  printf '{broken' > "$PROJ/.claude/memokit.json"
  run_hook session-start.sh "$(ss_payload s2 resume)"
  [ "$status" -eq 0 ]
  [ ! -e "$(ss_snap s2)" ]
}
@test "snapshot: two session ids give two files" {
  mk_project
  run_hook session-start.sh "$(ss_payload s1 startup)"
  printf '%s' '{"version":1,"project":{"name":"Two","tag":"TWO"}}' > "$PROJ/.claude/memokit.json"
  run_hook session-start.sh "$(ss_payload s2 startup)"
  a="$(ss_snap s1)"; b="$(ss_snap s2)"
  [ "$a" != "$b" ]
  [ "$(cat "$a")" = "$DEFAULT_CONFIG" ]
  cmp -s "$b" "$PROJ/.claude/memokit.json"
}
# Fix round 1 (M4): a snapshot write that fails on a valid config removes the
# session's older snapshot, so hooks fall back to the live file.
@test "snapshot: a failed write drops the older snapshot" {
  mk_project
  run_hook session-start.sh "$(ss_payload s1 startup)"
  f="$(ss_snap s1)"
  [ -f "$f" ]
  printf '%s' '{"version":1,"project":{"name":"Two","tag":"TWO"}}' > "$PROJ/.claude/memokit.json"
  p="$(path_without mktemp)"
  run "$MK_BASH" -c 'printf "%s" "$2" | PATH="$3" "$0" "$1"' "$MK_BASH" "$HOOKS/session-start.sh" "$(ss_payload s1 resume)" "$p"
  [ "$status" -eq 0 ]
  [ ! -e "$f" ]
}
# Fix round 2 (S13): a subagent shell (CLAUDE_CODE_CHILD_SESSION=1) running
# session-start.sh neither rewrites nor deletes the snapshot.
@test "snapshot: session-start.sh in a subagent shell leaves the snapshot alone" {
  mk_project
  run_hook session-start.sh "$(ss_payload s1 startup)"
  f="$(ss_snap s1)"
  [ "$(cat "$f")" = "$DEFAULT_CONFIG" ]
  printf '%s' '{"version":1,"project":{"name":"Two","tag":"TWO"}}' > "$PROJ/.claude/memokit.json"
  CLAUDE_CODE_CHILD_SESSION=1 run_hook session-start.sh "$(ss_payload s1 startup)"
  [ "$status" -eq 0 ]
  [ "$(cat "$f")" = "$DEFAULT_CONFIG" ]
  printf '{broken' > "$PROJ/.claude/memokit.json"
  CLAUDE_CODE_CHILD_SESSION=1 run_hook session-start.sh "$(ss_payload s1 resume)"
  [ "$status" -eq 0 ]
  [ "$(cat "$f")" = "$DEFAULT_CONFIG" ]
  # the main session still adopts / drops as before
  run_hook session-start.sh "$(ss_payload s1 resume)"
  [ ! -e "$f" ]
}

# --- 0.8.1: state-file prune at startup --------------------------------------
sp_old_file() { : > "$1"; touch -t 202001010000 "$1"; }
@test "prune: startup removes old state files; fresh ones of a live session survive" {
  mk_project
  sp_old_file "$TMPDIR/memokit-123-old"
  : > "$TMPDIR/memokit-123-fresh"
  MEMOKIT_AUTOCLEAN_OFF=0 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$(ss_payload s1 startup)"
  [ "$status" -eq 0 ]
  [ ! -e "$TMPDIR/memokit-123-old" ]
  [ -e "$TMPDIR/memokit-123-fresh" ]
  [ -e "$TMPDIR/memokit-prune-stamp" ]
}
# Copilot opens a fresh session with .source = new.
@test "prune: source new (Copilot's fresh opening) removes old state files" {
  mk_project
  sp_old_file "$TMPDIR/memokit-123-old"
  MEMOKIT_AUTOCLEAN_OFF=0 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$(ss_payload s1 new)"
  [ "$status" -eq 0 ]
  [ ! -e "$TMPDIR/memokit-123-old" ]
}
@test "prune: not for resume, clear or compact" {
  mk_project
  for s in resume clear compact; do
    sp_old_file "$TMPDIR/memokit-123-old"
    MEMOKIT_AUTOCLEAN_OFF=0 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$(ss_payload s1 $s)"
    [ -e "$TMPDIR/memokit-123-old" ]
  done
}
@test "prune: not under MEMOKIT_AUTOCLEAN_OFF=1" {
  mk_project
  sp_old_file "$TMPDIR/memokit-123-old"
  MEMOKIT_AUTOCLEAN_OFF=1 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$(ss_payload s1 startup)"
  [ -e "$TMPDIR/memokit-123-old" ]
}
@test "prune: TMPDIR with a trailing slash and with a space" {
  mk_project
  export TMPDIR="$BATS_TEST_TMPDIR/sp dir/"; mkdir -p "$TMPDIR"
  sp_old_file "${TMPDIR}memokit-123-old"
  MEMOKIT_AUTOCLEAN_OFF=0 MEMOKIT_AUTOCLEAN_SYNC=1 run_hook session-start.sh "$(ss_payload s1 startup)"
  [ ! -e "${TMPDIR}memokit-123-old" ]
}

@test "session start says nothing about zsh" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  run_hook session-start.sh "$(jq -nc --arg cwd "$PROJ" '{cwd:$cwd,session_id:"s1",source:"startup"}')"
  [ "$status" -eq 0 ]
  ctx | grep -q 'DMO'
  lacks "$(ctx)" 'zsh not found'
  # /bin/zsh exists on macOS, so the run alone cannot go red there: the warning
  # code and its message must be gone from the tree too.
  run grep -qi zsh "$HOOKS/session-start.sh"
  [ "$status" -eq 1 ]
  run grep -qi zsh "$HOOKS"/messages/en.sh "$HOOKS"/messages/tr.sh
  [ "$status" -eq 1 ]
}
@test "0.8.8: no warning outside a memokit project" {
  mk_project none
  run_hook session-start.sh "$(jq -nc --arg cwd "$PROJ" '{cwd:$cwd,session_id:"s1",source:"startup"}')"
  [ -z "$output" ]
}

mk_review_cfg() {
  mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"language\":\"en\"$1}"
}
@test "review.model sonnet: valid config, one warning" {
  mk_review_cfg ',"review":{"model":"sonnet"}'
  run_hook session-start.sh '{}'
  [ "$(ctx | grep -c 'ignored since 0.9.0')" -eq 1 ]
  ctx | grep -q 'review.model is "sonnet"'
  ctx | grep -qF 'roles.reviewer'
  lacks "$(ctx)" 'every review runs on Opus'
  [ "$(ctx | grep -ci 'invalid')" -eq 0 ]
}
# assert_no_warn PATTERN -- the hook ran (status 0, STATE injected), PATTERN absent.
assert_no_warn() {
  [ "$status" -eq 0 ]
  ctx | grep -q 'Sıradaki adım: demo'
  [ "$(ctx | grep -c "$1")" -eq 0 ]
}
@test "review.model auto set explicitly: warns" {
  mk_review_cfg ',"review":{"model":"auto"}'
  run_hook session-start.sh '{}'
  ctx | grep -q 'review.model is "auto"'
}
@test "review.model opus or absent: no review warning" {
  mk_review_cfg ',"review":{"model":"opus"}'
  run_hook session-start.sh '{}'
  assert_no_warn 'ignored since 0.9.0'
  mk_review_cfg ''
  run_hook session-start.sh '{}'
  assert_no_warn 'ignored since 0.9.0'
}
@test "0.15.0: no warning about the session's model, whatever it is" {
  mk_review_cfg ''
  for p in '{"model":"claude-sonnet-5-5"}' '{"model":{"id":"claude-sonnet-5-5"}}' '{"model":"claude-opus-5-5"}' '{}'; do
    run_hook session-start.sh "$p"
    assert_no_warn 'claude-sonnet-5-5'
    assert_no_warn 'orchestrator on Opus'
    assert_no_warn '/model'
  done
}

# A project from someone else could point docs/STATE.md (or docs/) at a
# private file: a link is not read into the opening.
mk_secret_state() {
  secret="$(mktemp -d "${MK_FIXTMP}/mksecret.XXXXXX")"
  printf 'PRIVATE-MARKER-4711\n' > "$secret/STATE.md"
}
# assert_link_refused TEXT -- the link message is there, no file content, no
# "could not be read".
assert_link_refused() {
  [ "$status" -eq 0 ]
  [ "$(ctx | grep -cF "$1")" -eq 1 ]
  lacks "$(ctx)" 'PRIVATE-MARKER-4711'
  lacks "$(ctx)" 'could not be read'
  lacks "$(ctx)" 'okunamadı'
}
@test "a symlinked docs/STATE.md is not read (tr)" {
  mk_project; mk_secret_state
  ln -sf "$secret/STATE.md" "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  assert_link_refused '[DMO] docs/STATE.md bir bağlantı'
  ctx | grep -q '/memokit:resume'
}
@test "a symlinked docs/STATE.md is not read (en)" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'; mk_secret_state
  ln -sf "$secret/STATE.md" "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  assert_link_refused '[DMO] docs/STATE.md is a link'
}
@test "a symlinked docs/ is not read through" {
  mk_project; mk_secret_state
  mv "$PROJ/docs" "$PROJ/docs.real"; ln -s "$secret" "$PROJ/docs"
  run_hook session-start.sh '{}'
  assert_link_refused 'docs/STATE.md bir bağlantı'
}
@test "a dangling docs/STATE.md link gives the link message" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  ln -sf "$PROJ/no-such-file" "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  assert_link_refused '[DMO] docs/STATE.md is a link'
}
@test "invalid config: a symlinked docs/STATE.md is not read (tr and en)" {
  for pair in 'tr:bir bağlantı' 'en:is a link'; do
    mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"bad\"},\"language\":\"${pair%%:*}\"}"; mk_secret_state
    ln -sf "$secret/STATE.md" "$PROJ/docs/STATE.md"
    run_hook session-start.sh '{}'
    ctx | grep -q 'memokit.json'
    assert_link_refused "docs/STATE.md ${pair#*:}"
  done
}

mk_roles_cfg() {
  mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"language\":\"${2:-en}\"$1}"
}
ROLE_TABLE=',"roles":{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{"model":"opus"}}'
@test "without a role table no rows and no warning, only the no-roles line, both languages" {
  for lang in en tr; do
    mk_roles_cfg '' "$lang"
    run_hook session-start.sh '{}'
    ctx | grep -q 'Sıradaki adım: demo'
    lacks "$(ctx)" '- analyst:'
    lacks "$(ctx)" '- coder:'
    lacks "$(ctx)" '- reviewer:'
    lacks "$(ctx)" 'in memokit.json'
    lacks "$(ctx)" 'memokit.json içindeki'
    lacks "$(ctx)" 'missing:'
  done
}
@test "a partial table prints its roles and a line, no warning, for the missing ones" {
  mk_roles_cfg ',"roles":{"reviewer":{"model":"opus"}}'
  run_hook session-start.sh '{}'
  ctx | grep -qx -- '- reviewer: claude opus'
  lacks "$(ctx)" '- coder:'
  lacks "$(ctx)" 'in memokit.json'
  lacks "$(ctx)" 'missing:'
}
@test "the three role rows are printed, both languages" {
  for pair in 'en:Roles' 'tr:Roller'; do
    mk_roles_cfg "$ROLE_TABLE" "${pair%%:*}"
    run_hook session-start.sh '{}'
    ctx | grep -qF "[DMO] ${pair#*:}"
    ctx | grep -qx -- '- analyst: claude sonnet'
    ctx | grep -qx -- '- coder: claude sonnet'
    ctx | grep -qx -- '- reviewer: claude opus'
    lacks "$(ctx)" 'Unknown field'
    lacks "$(ctx)" 'bilinmeyen alan'
  done
}
@test "a chosen role shows in the rows" {
  mk_roles_cfg ',"roles":{"reviewer":{"tool":"codex","model":"gpt-x","effort":"high","fallback":false}}'
  run_hook session-start.sh '{}'
  ctx | grep -qx -- '- reviewer: codex gpt-x, effort high, no fallback'
  lacks "$(ctx)" 'Unknown field'
}
# run_copy NAME -- session-start.sh of a plugin copy in a folder called NAME.
run_copy() {
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")/$1"
  mkdir -p "$d"
  cp -R "$HOOKS" "$d/hooks"
  cp -R "$MK_REPO/core" "$d/core"
  cp -R "$MK_REPO/skills" "$d/skills"
  run "$MK_BASH" -c 'printf "{}" | "$0" "$1"' "$MK_BASH" "$d/hooks/session-start.sh"
}
@test "an external role adds one line naming external.md by its absolute path (en, tr)" {
  name='plug %s 100% & @TAG@ dir'
  for pair in 'en:codex:A role of another tool runs only as:says:If the file is missing, use the fallback, if the role has one, and say so.' \
              'tr:antigravity:Başka bir aracın rolü yalnız:dosyasının:Dosya yoksa, rolün yedeği varsa yedeğe geç ve bunu söyle.'; do
    IFS=: read -r lang tool head tail missing <<<"$pair"
    mk_roles_cfg ",\"roles\":{\"reviewer\":{\"tool\":\"$tool\",\"model\":\"m-x\"}}" "$lang"
    run_copy "$name"
    [ "$status" -eq 0 ]
    [ "$(ctx | grep -cF 'external.md')" -eq 1 ]
    line="$(ctx | grep -F 'external.md')"
    case "$line" in "$head "*) ;; *) echo "$line"; false ;; esac
    path="${line#"$head "}"; path="${path%%" $tail"*}"
    case "$path" in /*"/$name/core/procedures/code/external.md") ;; *) echo "$path"; false ;; esac
    lacks "$path" '/../'
    [ -f "$path" ]
    case "$line" in *" $missing") ;; *) echo "$line"; false ;; esac
    # the line stands right after the last row
    ctx | grep -B1 -F 'external.md' | head -n 1 | grep -q '^- reviewer: '
  done
}
@test "without an external role no line about external.md" {
  for r in "$ROLE_TABLE" ',"roles":{"reviewer":{"tool":"claude","model":"session"}}'; do
    mk_roles_cfg "$r"
    run_hook session-start.sh '{}'
    ctx | grep -q -- '- reviewer: claude'
    lacks "$(ctx)" 'external.md'
    lacks "$(ctx)" 'another tool'
  done
}
@test "a damaged roles value: no rows and exactly one warning" {
  for pair in 'en:in memokit.json' 'tr:memokit.json içindeki'; do
    for v in '"x"' '{"coder":5}' '{"coder":5,"nobody":{},"reviewer":{"model":"a b"}}'; do
      mk_roles_cfg ",\"roles\":$v" "${pair%%:*}"
      run_hook session-start.sh '{}'
      [ "$status" -eq 0 ]
      [ "$(ctx | grep -cF "${pair#*:}")" -eq 1 ]
      lacks "$(ctx)" '- coder:'
      lacks "$(ctx)" '- reviewer:'
      lacks "$(ctx)" 'missing:'
      ctx | grep -q 'Sıradaki adım: demo'
    done
  done
}
@test "the roles warning is one capped line without control characters" {
  long="$(printf '%0400d' 0)"
  names="$(jq -nc --arg l "$long" --arg e $'\x1b' '[range(10) | {key: "\(.)\($e)\($l)", value: {}}] | from_entries')"
  mk_roles_cfg ",\"roles\":$names"
  run_hook session-start.sh '{}'
  w="$(ctx | grep -F 'in memokit.json')"
  [ "${#w}" -le 450 ]
  [ "$(printf '%s' "$w" | LC_ALL=C tr -d '[:cntrl:]')" = "$w" ]
}
@test "a failing roles script never blocks or empties the session start" {
  mk_roles_cfg "$ROLE_TABLE"
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"
  cp -R "$HOOKS" "$d/hooks"
  cp -R "$MK_REPO/core" "$d/core"
  printf '#!/usr/bin/env bash\nexit 9\n' > "$d/core/bin/memokit-roles.sh"
  run "$MK_BASH" -c 'printf "{}" | "$0" "$1"' "$MK_BASH" "$d/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  ctx | grep -q 'Sıradaki adım: demo'
  lacks "$(ctx)" '- coder:'
  lacks "$(ctx)" 'roles.md'
}

# sm -- the systemMessage of the hook's JSON; "none" without the key.
sm() { printf '%s' "$output" | jq -r 'if has("systemMessage") then .systemMessage else "none" end'; }
EXT=',"roles":{"reviewer":{"tool":"codex","model":"gpt-x"}}'
@test "an external role: systemMessage names role and company (en, tr)" {
  mk_roles_cfg "$EXT"
  run_hook session-start.sh '{}'
  [ "$(sm)" = 'memokit: in this session project content can go to another company: reviewer to OpenAI (codex).' ]
  ctx | grep -qx -- '- reviewer: codex gpt-x'
  mk_roles_cfg "$EXT" tr
  run_hook session-start.sh '{}'
  [ "$(sm)" = 'memokit: bu oturumda proje içeriği başka bir şirkete gidebilir: reviewer → OpenAI (codex).' ]
}
@test "without an external role there is no systemMessage key" {
  for r in "$ROLE_TABLE" ',"roles":{"reviewer":{"model":"opus"}}'; do
    mk_roles_cfg "$r"
    run_hook session-start.sh '{}'
    ctx | grep -q -- '- reviewer: claude'
    [ "$(sm)" = none ]
  done
}
@test "a failing notice changes neither the opening nor the exit code" {
  mk_roles_cfg "$EXT"
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"
  cp -R "$HOOKS" "$d/hooks"
  cp -R "$MK_REPO/core" "$d/core"
  cp -R "$MK_REPO/skills" "$d/skills"
  mv "$d/core/bin/memokit-roles.sh" "$d/core/bin/real-roles.sh"
  printf '#!/usr/bin/env bash\nif [ "$1" = notice ]; then echo junk; echo boom >&2; exit 9; fi\nexec bash "${0%%/*}/real-roles.sh" "$@"\n' > "$d/core/bin/memokit-roles.sh"
  run "$MK_BASH" -c 'printf "{}" | "$0" "$1" 2>&1' "$MK_BASH" "$d/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  [ "$(sm)" = none ]
  ctx | grep -qx -- '- reviewer: codex gpt-x'
  lacks "$output" junk
  lacks "$output" boom
}

# --- 0.16.0: the opening for the tool ----------------------------------------
# ss_pinned [PAYLOAD] -- the opening without the lines that depend on the machine
# (disk floor, temp leftovers; worktrees: the fixture repo has none).
ss_pinned() { MEMOKIT_DISK_OFF=1 MEMOKIT_SCRATCH_OFF=1 run_hook session-start.sh "${1:-{\}}"; }

# Recorded from the 0.15.0 code before anything was changed for 0.16.0.
want_full_table() {
  if [ "$1" = en ]; then
    cat <<'EOF'
[D — session start]

# STATE
Sıradaki adım: demo

[knowledge-health] [DMO] Health script not configured or not found -- skipped.



If the user says 'resume', use /memokit:resume.

[DMO] Roles (name the model of the role in every dispatch):
- analyst: claude sonnet
- coder: claude sonnet
- reviewer: claude opus
EOF
  else
    cat <<'EOF'
[D — oturum açılışı]

# STATE
Sıradaki adım: demo

[knowledge-health] [DMO] Health script yapılandırılmamış ya da bulunamadı — atlandı.



Kullanıcı 'devam et' derse /memokit:resume.

[DMO] Roller (her dağıtımda rolün modelini yaz):
- analyst: claude sonnet
- coder: claude sonnet
- reviewer: claude opus
EOF
  fi
}
@test "claude with a full table: the opening is what 0.15.0 printed" {
  for lang in en tr; do
    mk_roles_cfg "$ROLE_TABLE" "$lang"
    # empty, claude and a value no tool has all count as claude
    for t in "" claude bogus; do
      MK_TOOL="$t" ss_pinned
      [ "$status" -eq 0 ]
      [ "$(ctx)" = "$(want_full_table "$lang")" ] || { diff <(ctx) <(want_full_table "$lang"); false; }
      [ "$(sm)" = none ]
    done
  done
}

# roles_md -- the lines of the opening that name the role step's file.
roles_md() { ctx | grep -F 'core/procedures/roles.md'; }
# assert_path LINE -- LINE names the file by an absolute path that exists.
assert_path() {
  local p="/${1#* /}"
  p="${p%%roles.md*}roles.md"
  [ -f "$p" ] || { echo "no file: $p"; return 1; }
  lacks "$p" '/../'
}
@test "no table: one line says that no roles are chosen for this tool, names the role step and says before the first subagent" {
  for pair in 'en:No roles are chosen for this tool:before the first subagent' 'tr:Bu araç için rol seçilmedi:İlk alt ajandan önce'; do
    IFS=: read -r lang said first <<<"$pair"
    mk_roles_cfg '' "$lang"
    for t in claude copilot cursor; do
      MK_TOOL="$t" run_hook session-start.sh '{}'
      [ "$(roles_md | wc -l | tr -d ' ')" -eq 1 ] || { echo "$lang $t"; ctx; false; }
      line="$(roles_md)"
      case "$line" in *"$said"*) ;; *) echo "$line"; false ;; esac
      case "$line" in *"$first"*) ;; *) echo "$line"; false ;; esac
      assert_path "$line"
      for m in sonnet opus haiku fable; do lacks "$line" "$m"; done
    done
  done
}
@test "one role missing: the two rows and one line for the third" {
  for pair in 'en:No model is chosen for' 'tr:Şu roller için model seçilmedi'; do
    mk_roles_cfg ',"roles":{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"}}' "${pair%%:*}"
    run_hook session-start.sh '{}'
    ctx | grep -qx -- '- analyst: claude sonnet'
    ctx | grep -qx -- '- coder: claude sonnet'
    lacks "$(ctx)" '- reviewer:'
    [ "$(roles_md | wc -l | tr -d ' ')" -eq 1 ]
    line="$(roles_md)"
    case "$line" in *"${pair#*:}: reviewer. "*) ;; *) echo "$line"; false ;; esac
    assert_path "$line"
    lacks "$(ctx)" 'missing:'
  done
}
@test "claude without a full table: one line names the file and section of the proposal; the other tools get none" {
  for lang in en tr; do
    for table in '' ',"roles":{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"}}'; do
      mk_roles_cfg "$table" "$lang"
      for t in claude copilot cursor; do
        MK_TOOL="$t" run_hook session-start.sh '{}'
        line="$(ctx | grep -F 'skills/init/SKILL.md' || true)"
        if [ "$t" != claude ]; then [ -z "$line" ]; continue; fi
        [ "$(printf '%s\n' "$line" | wc -l | tr -d ' ')" -eq 1 ]
        p="/${line#* /}"; p="${p%%SKILL.md*}SKILL.md"
        case "$line" in *'"The role step"'*) ;; *) echo "$line"; false ;; esac
        grep -qx '## The role step' "$p"
        grep -q '^Proposal in Claude Code' "$p"
      done
    done
  done
}
@test "a full table: no line about choosing roles" {
  mk_roles_cfg "$ROLE_TABLE"
  run_hook session-start.sh '{}'
  lacks "$(ctx)" 'roles.md'
}

@test "copilot, cursor: tool block with tool, plugin folder, actions, checks that do not run, temp folders" {
  folder="$(cd "$MK_REPO" && pwd)"
  for lang in en tr; do
    if [ "$lang" = en ]; then checks='handoff check'; temp='session scratchpad'; session='a role or stand-in model called session means: leave the model out of the call.'
    else checks='handoff denetimi'; temp='scratchpad'; session='modeli session olan rol ya da yedek: çağrıda model verme.'; fi
    mk_roles_cfg "$ROLE_TABLE" "$lang"
    for t in copilot cursor; do
      MK_TOOL="$t" run_hook session-start.sh '{}'
      [ "$status" -eq 0 ]
      ctx | grep -qx "Tool: $t"
      ctx | grep -qxF "Plugin folder: $folder"
      for w in --tool 'mktemp -d' 'mk-clean' 'PushNotification unavailable' "$session" "$checks" "$temp"; do
        ctx | grep -qF -- "$w" || { echo "$lang $t: no $w"; false; }
      done
      # before STATE
      [ "$(ctx | grep -n "^Tool: $t" | cut -d: -f1)" -lt "$(ctx | grep -n '^# STATE' | cut -d: -f1)" ]
      if [ "$t" = copilot ]; then
        ctx | grep -qF 'write_agent'
        ctx | grep -qF 'read_agent'
      else
        lacks "$(ctx)" 'write_agent'
      fi
    done
    for t in '' claude; do
      MK_TOOL="$t" run_hook session-start.sh '{}'
      lacks "$(ctx)" 'Tool: '
      lacks "$(ctx)" 'Plugin folder:'
      lacks "$(ctx)" 'mk-clean'
    done
  done
}
@test "invalid config: copilot and cursor get the tool and the plugin folder too" {
  folder="$(cd "$MK_REPO" && pwd)"
  mk_project '{"version":1,"project":{"name":"D","tag":"bad tag"},"language":"en"}'
  for t in copilot cursor; do
    MK_TOOL="$t" run_hook session-start.sh '{}'
    ctx | grep -qF 'is invalid'
    ctx | grep -qx "Tool: $t"
    ctx | grep -qxF "Plugin folder: $folder"
    ctx | grep -q 'Sıradaki adım: demo'
  done
  MK_TOOL=claude run_hook session-start.sh '{}'
  lacks "$(ctx)" 'Plugin folder:'
}
@test "copilot: the role table of copilot is shown, not claude's" {
  mk_roles_cfg ',"roles":{"claude":{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{"model":"opus"}},"copilot":{"analyst":{"model":"gpt-a"},"coder":{"model":"session"},"reviewer":{"model":"gpt-r","effort":"high"}}}'
  MK_TOOL=copilot run_hook session-start.sh '{}'
  ctx | grep -qx -- '- analyst: copilot gpt-a'
  ctx | grep -qx -- '- coder: copilot leave the model out of the call'
  ctx | grep -qx -- '- reviewer: copilot gpt-r, effort high'
  lacks "$(ctx)" '- analyst: claude'
  # its own rows are no external ones
  lacks "$(ctx)" 'external.md'
  [ "$(sm)" = none ]
  lacks "$(ctx)" 'roles.md'
  # cursor has no table of its own here
  MK_TOOL=cursor run_hook session-start.sh '{}'
  lacks "$(ctx)" '- coder:'
  [ "$(roles_md | wc -l | tr -d ' ')" -eq 1 ]
}
@test "a session row: left out in copilot and cursor (tr), unchanged in claude" {
  s='{"analyst":{"model":"session"},"coder":{"model":"session"},"reviewer":{"model":"session"}}'
  mk_roles_cfg ",\"roles\":{\"claude\":$s,\"cursor\":$s}" tr
  MK_TOOL=cursor run_hook session-start.sh '{}'
  ctx | grep -qx -- '- coder: cursor çağrıda model verme'
  run_hook session-start.sh '{}'
  ctx | grep -qx -- '- coder: claude session'
}
@test "copilot with a claude role: the external line and the company notice" {
  mk_roles_cfg ',"roles":{"copilot":{"analyst":{"model":"gpt-a"},"coder":{"model":"gpt-c"},"reviewer":{"tool":"claude","model":"opus","fallback":"gpt-r"}}}'
  MK_TOOL=copilot run_hook session-start.sh '{}'
  ctx | grep -qx -- '- reviewer: claude opus'
  [ "$(ctx | grep -cF 'external.md')" -eq 1 ]
  [ "$(sm)" = 'memokit: in this session project content can go to another company: reviewer to Anthropic (claude).' ]
}
@test "a bad role is said to be asked again, no default is named (en, tr)" {
  for pair in 'en:asked again:defaults apply:(default: opus)' 'tr:yeniden sorulur:varsayılanlar geçerli:(varsayılan: opus)'; do
    IFS=: read -r lang again old1 old2 old3 <<<"$pair"
    [ -z "$old3" ] || old2="$old2:$old3"
    mk_roles_cfg ',"roles":{"reviewer":5},"review":{"model":"sonnet"}' "$lang"
    run_hook session-start.sh '{}'
    ctx | grep -qF "$again"
    ctx | grep -qF 'roles.reviewer'
    lacks "$(ctx)" "$old1"
    lacks "$(ctx)" "$old2"
  done
}

# ---- health script time limit (0.21.3) --------------------------------------
# mk_health BODY: a project (en) whose health script is BODY; STATE is the fixture's.
mk_health() {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","sessionStart":{"healthScript":"scripts/kh.sh"}}'
  mkdir -p "$PROJ/scripts"; printf '#!/bin/sh\n%s\n' "$1" > "$PROJ/scripts/kh.sh"; chmod +x "$PROJ/scripts/kh.sh"
}
# gone PID: not there any more (a moment for init to collect it).
gone() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    kill -0 "$1" 2>/dev/null || return 0
    sleep 0.1
  done
  return 1
}
timed_out_text() {
  ctx | grep -qF 'Health script scripts/kh.sh did not finish in 5 s and was stopped'
  ctx | grep -qF 'bash scripts/kh.sh --full'
}

@test "health limit: a script that sleeps is stopped and the opening is complete" {
  mk_health 'exec sleep 60 3>&-'
  t0=$SECONDS; run_hook session-start.sh '{}'; took=$((SECONDS - t0))
  echo "took ${took}s"
  [ "$status" -eq 0 ]; [ "$took" -lt 12 ]
  ctx | grep -qF '[D — session start]'
  ctx | grep -qF 'Sıradaki adım: demo'
  ctx | grep -qF '/memokit:resume'
  timed_out_text
  # no job message of the shell in the output
  printf '%s' "$output" | jq -e . >/dev/null
  run find "$TMPDIR" -name 'memokit-health.*'; [ -z "$output" ]
}
@test "health limit: output from before the limit is shown" {
  mk_health 'echo PART-ONE; sleep 60 3>&-'
  t0=$SECONDS; run_hook session-start.sh '{}'; [ $((SECONDS - t0)) -lt 12 ]
  ctx | grep -qF '[knowledge-health] PART-ONE'
  timed_out_text
}
@test "health limit: TERM ignored, the script and its child are gone all the same" {
  mk_health 'trap "" TERM; echo $$ > self.pid; sleep 60 3>&- & echo $! > child.pid; wait'
  t0=$SECONDS; run_hook session-start.sh '{}'; took=$((SECONDS - t0))
  echo "took ${took}s"
  [ "$status" -eq 0 ]; [ "$took" -lt 12 ]
  timed_out_text
  gone "$(cat "$PROJ/self.pid")"
  gone "$(cat "$PROJ/child.pid")"
}
@test "health limit: a background child of a finished script is not waited for and not killed" {
  mk_health 'sleep 30 3>&- & echo $! > child.pid; echo HEALTH-OK'
  t0=$SECONDS; run_hook session-start.sh '{}'; took=$((SECONDS - t0))
  echo "took ${took}s"
  [ "$status" -eq 0 ]; [ "$took" -lt 4 ]
  ctx | grep -qF '[knowledge-health] HEALTH-OK'
  lacks "$(ctx)" 'did not finish'
  child="$(cat "$PROJ/child.pid")"
  kill -0 "$child"
  kill "$child"
}
@test "health limit: a child that keeps writing does not hold the opening" {
  # 5 MB at once (more than jq takes as an argument), then a line every 0.1 s
  # for 20 s: bounded, and a read without a byte cap loses the opening.
  mk_health '( yes HEALTH-NOISE | head -c 5000000; i=0; while [ $i -lt 200 ]; do echo HEALTH-NOISE; sleep 0.1; i=$((i+1)); done ) 3>&- & echo $! > child.pid; sleep 1; echo started'
  t0=$SECONDS; run_hook session-start.sh '{}'; took=$((SECONDS - t0))
  child="$(cat "$PROJ/child.pid")"; kill "$child" 2>/dev/null || true
  echo "took ${took}s"
  [ "$status" -eq 0 ]; [ "$took" -lt 12 ]
  ctx | grep -qF 'Sıradaki adım: demo'
  ctx | grep -qF '(output cut at 65536 bytes)'
}
@test "health limit: a fast script reads as before" {
  mk_health 'echo HEALTH-OK'
  run_hook session-start.sh '{}'
  ctx | grep -qx '\[knowledge-health\] HEALTH-OK'
  lacks "$(ctx)" 'did not finish'
  run find "$TMPDIR" -name 'memokit-health.*'; [ -z "$output" ]
}
@test "health limit: control characters before a hang still yield valid json" {
  mk_health 'printf "a\033b\001c\n"; sleep 60 3>&-'
  run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e . >/dev/null
  timed_out_text
}
@test "health limit: no place for a temp file, the opening still comes with the skipped text" {
  mk_health 'echo HEALTH-OK'
  shim="$(mktemp -d "${MK_FIXTMP}/shim.XXXXXX")"
  printf '#!/bin/sh\ncase "$*" in *memokit-health*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v mktemp)" > "$shim/mktemp"
  chmod +x "$shim/mktemp"
  PATH="$shim:$PATH" run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]
  ctx | grep -qF 'Sıradaki adım: demo'
  ctx | grep -qF 'Health script not configured or not found -- skipped.'
}
@test "health limit: cut output is named, whether the script hung or finished" {
  mk_health 'i=0; while [ $i -lt 60 ]; do echo 123456789012345678901234567890123456789; i=$((i+1)); done; exec sleep 60 3>&-'
  run_hook session-start.sh '{}'
  ctx | grep -qF '(output cut at 2000 bytes)'
  timed_out_text
  mk_health 'yes 123456789012345678901234567890123456789 | head -c 73000'
  run_hook session-start.sh '{}'
  ctx | grep -qF '(output cut at 65536 bytes)'
  ctx | grep -qF 'Sıradaki adım: demo'
  lacks "$(ctx)" 'did not finish'
  mk_health 'echo HEALTH-OK'
  run_hook session-start.sh '{}'
  lacks "$(ctx)" 'output cut'
}
@test "health limit: TERM to the hook stops the script and removes the temp file" {
  mk_health 'echo $$ > self.pid; exec sleep 60 3>&-'
  printf '{}' > "$PROJ/payload"
  "$MK_BASH" "$HOOKS/session-start.sh" < "$PROJ/payload" > "$PROJ/hook.out" 2>&1 3>&- &
  hook=$!
  i=0; while [ ! -s "$PROJ/self.pid" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  script="$(cat "$PROJ/self.pid")"
  sleep 1
  kill -TERM "$hook"
  rc=0; wait "$hook" || rc=$?
  alive=0; gone "$script" || alive=1
  kill "$script" 2>/dev/null || true
  echo "hook rc=$rc script alive=$alive"
  [ "$alive" -eq 0 ]
  [ "$rc" -eq 0 ]
  run find "$TMPDIR" -name 'memokit-health.*'; [ -z "$output" ]
}

# ---- STATE ceiling (0.21.3) ---------------------------------------------------
# state_of LINES BYTES: docs/STATE.md with exactly that many lines and bytes.
state_of() {
  { i=1; while [ "$i" -lt "$1" ]; do echo; i=$((i + 1)); done; printf '%*s\n' $(($2 - $1)) '' | tr ' ' x; } > "$PROJ/docs/STATE.md"
  [ "$(wc -l < "$PROJ/docs/STATE.md")" -eq "$1" ]
  [ "$(wc -c < "$PROJ/docs/STATE.md")" -eq "$2" ]
}
en_cfg='{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'

@test "state ceiling: at 5120 bytes and 150 lines there is no size line" {
  mk_project "$en_cfg"; state_of 150 5120
  run_hook session-start.sh '{}'
  lacks "$(ctx)" 'over its ceiling'
}
@test "state ceiling: one byte over, or one line over, is named with both numbers" {
  mk_project "$en_cfg"; state_of 150 5121
  run_hook session-start.sh '{}'
  ctx | grep -qF 'docs/STATE.md is over its ceiling: 150 lines / 5121 bytes (ceiling 150 / 5120); the next handoff moves the older text to docs/HISTORY.md'
  state_of 151 400
  run_hook session-start.sh '{}'
  ctx | grep -qF 'over its ceiling: 151 lines / 400 bytes'
  [ "$(ctx | grep -c 'over its ceiling')" -eq 1 ]
  # lines as the handoff counts them (wc -l): an unterminated last line is not one
  { i=0; while [ "$i" -lt 150 ]; do echo; i=$((i + 1)); done; printf x; } > "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  lacks "$(ctx)" 'over its ceiling'
}
@test "state ceiling: named with a health script, in Turkish and with an invalid config" {
  mk_health 'echo HEALTH-OK'; state_of 151 400
  run_hook session-start.sh '{}'
  ctx | grep -qF 'over its ceiling: 151 lines / 400 bytes'
  mk_project; state_of 151 400
  run_hook session-start.sh '{}'
  ctx | grep -qF 'docs/STATE.md tavanını aşıyor: 151 satır / 400 bayt (tavan 150 / 5120)'
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":[".."]}'; state_of 151 400
  run_hook session-start.sh '{}'
  ctx | grep -qF 'over its ceiling: 151 lines / 400 bytes'
}
@test "state ceiling: a missing or a linked STATE gets no size line" {
  mk_project "$en_cfg"; rm "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  [ "$status" -eq 0 ]; lacks "$(ctx)" 'over its ceiling'
  state_of 151 400; mv "$PROJ/docs/STATE.md" "$PROJ/docs/big.md"; ln -s big.md "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  lacks "$(ctx)" 'over its ceiling'
}
