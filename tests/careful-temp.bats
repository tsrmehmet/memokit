#!/usr/bin/env bats
load helpers

# guard-destructive.sh lets a recursive rm through without an approval code
# only inside the current session's scratchpad/ or of a whole stale sibling
# temp entry, and only when the whole command is one simple rm invocation, in
# the main session and in a subagent alike. Tests here that pin the
# single-rm contract for a subagent set TT_AGENT.

# tp CMD -- Bash payload carrying the fixture session's id and transcript
# (and agent_id when TT_AGENT is set).
tp() {
  jq -nc --arg c "$1" --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID.jsonl" --arg s "$TT_SID" --arg a "${TT_AGENT:-}" \
    '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:$s,transcript_path:$t}
     + (if $a == "" then {} else {agent_id:$a} end)'
}
allowed() {
  run_hook guard-destructive.sh "$(tp "$1")"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "expected allow: $1 -> $output"; return 1; }
}
denied() {
  run_hook guard-destructive.sh "$(tp "$1")"
  [ "$(decision)" = "deny" ] || { echo "expected deny: $1 -> [$output]"; return 1; }
  reason | grep -q 'rm-recursive' || { echo "no rm-recursive label: $1 -> $(reason)"; return 1; }
}
uuid() { printf '%08d-aaaa-bbbb-cccc-%012d' "$1" "$1"; }

setup() {
  mk_project
  mk_temp_tree
  mkdir -p "$TT_SP/rv10a/sub" "$TT_SP/mut.1" "$TT_SP/mut.2" "$TT_SP/real/Documents" "$TROOT/outside"
  : > "$TT_SP/rv10a/sub/f"
  STALE="$(uuid 1)"; FRESH="$(uuid 2)"; OTHER="$(uuid 3)"
  mkdir -p "$TT_PROJ/$STALE/scratchpad" "$TT_PROJ/$FRESH/scratchpad" "$TT_ROOT/-other-proj/$OTHER/scratchpad/x"
  : > "$TT_TDIR/$STALE.jsonl"; touch -t 202001010000 "$TT_TDIR/$STALE.jsonl"
  : > "$TT_TDIR/$FRESH.jsonl"; touch -t 203001010000 "$TT_TDIR/$FRESH.jsonl"
}

@test "temp rm: direct scratchpad children, globs in the name, a stale sibling, quoted, continued" {
  allowed "rm -rf $TT_SP/rv10a"
  allowed "rm -rf $TT_SP/mut.*"
  allowed "rm -rf $TT_SP/rv10a $TT_SP/mut.1"
  allowed "rm -rf $TT_SP/rv1?a $TT_SP//rv10a"
  allowed "rm -rf $TT_PROJ/$STALE"
  allowed "rm -rf \"$TT_SP/rv10a\""
  allowed "rm -rf '$TT_SP/rv10a'"
  allowed "/bin/rm -r -f -- $TT_SP/rv10a"
  allowed "rm --recursive --force $TT_SP/rv10a"
  allowed "$(printf 'rm -rf \\\n  %s' "$TT_SP/rv10a")"
  allowed "  rm -rf $TT_SP/rv10a  "
  # the logical spelling of the temp root ($MEMOKIT_TEMP_ROOT, through symlinks)
  allowed "rm -rf $MEMOKIT_TEMP_ROOT/$TT_SLUG/$TT_SID/scratchpad/rv10a"
  # a guard only: nothing was deleted
  [ -f "$TT_SP/rv10a/sub/f" ]; [ -d "$TT_PROJ/$STALE" ]
}

@test "temp rm: the /tmp spelling of a /private/tmp temp root" {
  # A fixture of our own directly under /tmp (never under claude-<uid>).
  MK_FIXTMP=/tmp mk_temp_tree
  mkdir -p "$TT_SP/rv10a"
  case "$TT_SP" in
    /private/tmp/*) t="/tmp/${TT_SP#/private/tmp/}" ;;
    *) t="$TT_SP" ;;
  esac
  ok=0; allowed "rm -rf $t/rv10a" && allowed "rm -rf $TT_SP/rv10a" && ok=1
  rm -rf "$TROOT"
  [ "$ok" -eq 1 ]
}

@test "temp rm: unsafe targets are still denied" {
  touch -t 202001010000 "$TT_TDIR/$TT_SID.jsonl"
  # shellcheck disable=SC2016
  for c in \
    "rm -rf $TT_SP/rv10a $PROJ/src" \
    'rm -rf "$S"/mut.*' \
    "rm -rf \$S/mut.*" \
    "rm -rf $TT_SESS" \
    "rm -rf $TT_SESS/" \
    "rm -rf $TT_SESS/tasks" \
    "rm -rf $TT_SP" \
    "rm -rf $TT_SP/" \
    "rm -rf $TT_PROJ" \
    "rm -rf $TT_ROOT" \
    "rm -rf $TT_PROJ/$FRESH" \
    "rm -rf $TT_PROJ/$STALE/*" \
    "rm -rf $TT_PROJ/$STALE/" \
    "rm -rf $TT_PROJ/*" \
    "rm -rf $TT_SP/../../.." \
    "rm -rf $TT_SP/rv10a/../../tasks" \
    "rm -rf $TT_ROOT/-other-proj/$OTHER/scratchpad/x" \
    "rm -rf $TT_ROOT/-other-proj/$OTHER" \
    "rm -rf ~/x" \
    "rm -rf $TT_SP/~x" \
    "rm -rf scratchpad/x" \
    "rm -rf -- -x $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a -x" \
    "rm -rf $TT_SP/{rv10a,..}" \
    "rm -rf \"$TT_SP/rv10a\"x" \
    "rm -rf \"$TT_SP/rv10a" \
    "rm -rf \"\"" \
    "rm -rf"; do
    denied "$c"
  done
}

@test "temp rm: a subagent's compound commands never get the exemption (S3)" {
  TT_AGENT=a1b2c3
  # The symlink swap: every target passes a check of the current filesystem,
  # yet the last rm would follow the new link out of the scratchpad.
  denied "rm -rf $TT_SP/real && ln -s ~ $TT_SP/real && rm -rf $TT_SP/real/Documents"
  denied "rm -rf $TT_SP/real && ln -s $TROOT/outside $TT_SP/real && rm -rf $TT_SP/real/Documents"
  # the direct child as a lone rm is allowed; the deeper target never is
  # (an earlier background job could swap real/ for a link at any time)
  allowed "rm -rf $TT_SP/real"
  denied "rm -rf $TT_SP/real/Documents"
  # shellcheck disable=SC2016
  for c in \
    "rm -rf $TT_SP/rv10a && echo done" \
    "rm -rf $TT_SP/rv10a; echo done" \
    "echo x; rm -rf $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a || true" \
    "rm -rf $TT_SP/rv10a | cat" \
    "rm -rf $TT_SP/rv10a &" \
    "rm -rf $TT_SP/rv10a&" \
    "$(printf 'rm -rf %s\necho x' "$TT_SP/rv10a")" \
    "$(printf 'rm -rf %s\nrm -rf %s' "$TT_SP/rv10a" "$TT_SP/mut.1")" \
    "$(printf '\nrm -rf %s' "$TT_SP/rv10a")" \
    "(rm -rf $TT_SP/rv10a)" \
    "{ rm -rf $TT_SP/rv10a; }" \
    "echo \$(rm -rf $TT_SP/rv10a)" \
    "echo \`rm -rf $TT_SP/rv10a\`" \
    "rm -rf $TT_SP/rv10a > /dev/null" \
    "rm -rf $TT_SP/rv10a >/dev/null" \
    "rm -rf $TT_SP/rv10a 2>/dev/null" \
    "rm -rf $TT_SP/rv10a < /dev/null" \
    "rm -rf <(true) $TT_SP/rv10a" \
    "xargs rm -rf $TT_SP/rv10a" \
    "find $TT_SP -name rv10a -exec rm -rf $TT_SP/rv10a \\;" \
    "env rm -rf $TT_SP/rv10a" \
    "sudo rm -rf $TT_SP/rv10a" \
    "command rm -rf $TT_SP/rv10a" \
    "builtin rm -rf $TT_SP/rv10a" \
    "exec rm -rf $TT_SP/rv10a" \
    "X=1 rm -rf $TT_SP/rv10a" \
    "\\rm -rf $TT_SP/rv10a" \
    "./rm -rf $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a # note" \
    "! rm -rf $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a \\\\" \
    "$(printf "rm -rf '%s\\\\\nx'" "$TT_SP/rv10a")"; do
    denied "$c"
  done
}

@test "temp rm: without transcript_path, or no temp tree found, behaviour is unchanged" {
  for p in \
    "$(jq -nc --arg c "rm -rf /tmp/x" --arg cwd "$PROJ" '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd}')" \
    "$(jq -nc --arg c "rm -rf $TT_SP/rv10a" --arg cwd "$PROJ" --arg s "$TT_SID" '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:$s}')" \
    "$(jq -nc --arg c "rm -rf $TT_SP/rv10a" --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID.jsonl" '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,transcript_path:$t}')"; do
    run_hook guard-destructive.sh "$p"
    [ "$(decision)" = "deny" ] || { echo "expected deny: $p"; false; }
  done
  # another session's id: that session's scratchpad is not ours
  run_hook guard-destructive.sh "$(jq -nc --arg c "rm -rf $TT_SP/rv10a" --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID.jsonl" --arg s "$FRESH" \
    '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:$s,transcript_path:$t}')"
  [ "$(decision)" = "deny" ]
  # temp root not found
  MEMOKIT_TEMP_ROOT="$TROOT/nowhere" run_hook guard-destructive.sh "$(tp "rm -rf $TT_SP/rv10a")"
  [ "$(decision)" = "deny" ]
  # safelisted build dirs and the approval flow still work as before
  allowed "rm -rf node_modules dist"
  run_hook guard-destructive.sh "$(tp "rm -rf $PROJ/src")"
  [ "$(decision)" = "deny" ]
  code="$(reason | grep -oE "'(onay|approve) [0-9a-f]{6}'" | grep -oE '[0-9a-f]{6}')"
  run_hook inject-rules.sh "$(prompt_payload "onay $code")"
  allowed "rm -rf $PROJ/src"
}

@test "temp rm: other destructive labels in the same command still deny" {
  run_hook guard-destructive.sh "$(tp "rm -rf $TT_SP/careful-grants")"
  [ "$(decision)" = "deny" ]
  mk_project "$(printf '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","careful":{"patterns":[{"match":"rv10a","label":"no-rv"}]}}')"
  run_hook guard-destructive.sh "$(tp "rm -rf $TT_SP/rv10a")"
  [ "$(decision)" = "deny" ]; reason | grep -q 'no-rv'
}

@test "temp rm: the exemption needs the single-rm check, not only an initialised temp tree" {
  # Library level: mk_careful_labels after mk_temp_init still refuses a
  # compound command, and _mk_cf_rm on its own never consults the exemption.
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; . '$HOOKS/lib/temp.sh'
    mk_resolve_root '{}'; mk_load_config >/dev/null; mk_temp_init \"\$1\" || exit 9
    echo \"A[\$(mk_careful_labels \"rm -rf \$2/rv10a\")]\"
    echo \"B[\$(mk_careful_labels \"rm -rf \$2/rv10a; true\")]\"
    _mk_cf_rm \"rm -rf \$2/rv10a\" && echo C" _ "$TT_PAYLOAD" "$TT_SP"
  [ "$status" -eq 0 ]
  [ "$output" = "A[]
B[rm-recursive]
C" ]
}

@test "temp rm (fix 1): only direct scratchpad children; no zsh ^ negation, no [ ] class" {
  mkdir -p "$TT_SP/^x/y" "$TT_PROJ/^stale" "$TT_PROJ/zzz"
  ln -s "$TROOT/outside" "$TT_SP/link"
  touch -t 202001010000 "$TT_PROJ/^stale" "$TT_PROJ/zzz"
  for c in \
    "rm -rf $TT_SP/rv10a/sub" \
    "rm -rf $TT_SP/rv10a/" \
    "rm -rf $TT_SP/rv10a//" \
    "rm -rf $TT_SP/real/Documents" \
    "rm -rf $TT_SP/link/Documents" \
    "rm -rf $TT_SP/*/sub" \
    "rm -rf $TT_SP/^x" \
    "rm -rf $TT_SP/^x/y" \
    "rm -rf $TT_SP/^foo/Documents" \
    "rm -rf $TT_SP/rv^x" \
    "rm -rf $TT_SP/[r]v10a" \
    "rm -rf $TT_SP/**" \
    "rm -rf $TT_SP/***" \
    "rm -rf $TT_SP/rv**" \
    "rm -rf $TT_PROJ/^stale" \
    "rm -rf $TT_PROJ/^zzz" \
    "rm -rf $TT_PROJ/[z]zz"; do
    denied "$c"
  done
  allowed "rm -rf $TT_SP/link"
}

@test "temp rm (fix 3): a NUL in the command is denied" {
  for c in "rm -rf $TT_SESS" "rm -rf $TT_SP/rv10a" "ls"; do
    run_hook guard-destructive.sh "$(jq -nc --arg c "$c" --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID.jsonl" --arg s "$TT_SID" \
      '{tool_name:"Bash",tool_input:{command:($c + "\u0000/scratchpad/a")},cwd:$cwd,session_id:$s,transcript_path:$t}')"
    [ "$(decision)" = "deny" ] || { echo "expected deny for NUL after: $c -> [$output]"; false; }
    reason | grep -q 'NUL' || { echo "reason: $(reason)"; false; }
  done
}

@test "temp rm (fix 2): no '=' (zsh EQUALS / MAGIC_EQUAL_SUBST) and no '!' (history) in targets" {
  mkdir -p "$TT_PROJ/x==y" "$TT_PROJ/a!b"
  touch -t 202001010000 "$TT_PROJ/x==y" "$TT_PROJ/a!b"
  for c in \
    "rm -rf $TT_SP/x==cmd" \
    "rm -rf $TT_SP/=cmd" \
    "rm -rf $TT_SP/a=b" \
    "rm -rf $TT_SP/x=" \
    "rm -rf $TT_PROJ/x==y" \
    "rm -rf $TT_SP/x!!" \
    "rm -rf $TT_SP/!x" \
    "rm -rf $TT_PROJ/a!b"; do
    denied "$c"
  done
  allowed "rm -rf $TT_SP/rv10a $TT_SP/mut.*"
}

@test "temp rm: a subagent-shaped transcript_path keeps the exemption" {
  mkdir -p "$TT_TDIR/$TT_SID/subagents"
  : > "$TT_TDIR/$TT_SID/subagents/agent-a1b2c3.jsonl"
  sp() {
    jq -nc --arg c "$1" --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID/subagents/agent-a1b2c3.jsonl" --arg s "$TT_SID" \
      '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:$s,transcript_path:$t,agent_id:"a1b2c3"}'
  }
  run_hook guard-destructive.sh "$(sp "rm -rf $TT_SP/rv10a")"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "expected allow -> $output"; false; }
  run_hook guard-destructive.sh "$(sp "rm -rf $TT_PROJ/$STALE")"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "expected allow stale -> $output"; false; }
  # still not a blank cheque
  for c in "rm -rf $TT_SP" "rm -rf $TT_PROJ/$FRESH" "rm -rf $TT_SP/rv10a/sub" "rm -rf $TT_TDIR"; do
    run_hook guard-destructive.sh "$(sp "$c")"
    [ "$(decision)" = "deny" ] || { echo "expected deny: $c -> [$output]"; false; }
  done
}

@test "temp rm: a world-writable temp root disables the exemption" {
  allowed "rm -rf $TT_SP/rv10a"
  chmod 777 "$TT_ROOT"
  denied "rm -rf $TT_SP/rv10a"
  chmod 700 "$TT_ROOT"
  allowed "rm -rf $TT_SP/rv10a"
}

@test "temp rm (0.5.2): a subagent's quoted, prefixed or grouped rm never gets the exemption" {
  TT_AGENT=a1b2c3
  # shellcheck disable=SC2016
  for c in \
    "\"rm\" -rf $TT_SP/rv10a" \
    "'rm' -rf $TT_SP/rv10a" \
    "r\"\"m -rf $TT_SP/rv10a" \
    "r''m -rf $TT_SP/rv10a" \
    "\"r\"m -rf $TT_SP/rv10a" \
    "r\\m -rf $TT_SP/rv10a" \
    "\$'rm' -rf $TT_SP/rv10a" \
    "\"/bin/rm\" -rf $TT_SP/rv10a" \
    "=rm -rf $TT_SP/rv10a" \
    "nohup rm -rf $TT_SP/rv10a" \
    "time rm -rf $TT_SP/rv10a" \
    "timeout 5 rm -rf $TT_SP/rv10a" \
    "env X=1 rm -rf $TT_SP/rv10a" \
    "sudo -u root rm -rf $TT_SP/rv10a" \
    "xargs -0 rm -rf $TT_SP/rv10a" \
    "command \"rm\" -rf $TT_SP/rv10a" \
    "\$(echo rm) -rf $TT_SP/rv10a" \
    "rm \"-rf\" $TT_SP/rv10a" \
    "rm \\-rf $TT_SP/rv10a" \
    "rm --rec $TT_SP/rv10a" \
    "{rm,-rf,$TT_SP/rv10a}" \
    "/bin/rm(N) -rf $TT_SP/rv10a" \
    "rm>/dev/null -rf $TT_SP/rv10a" \
    "> /dev/null rm -rf $TT_SP/rv10a" \
    "(rm -rf $TT_SP/rv10a)&" \
    "find $TT_SP -exec rm -rf {} +"; do
    denied "$c"
  done
  # the plain forms keep the exemption
  allowed "rm -rf $TT_SP/rv10a"
  allowed "rm -rf \"$TT_SP/rv10a\""
  allowed "/bin/rm -r -f -- $TT_SP/rv10a"
  allowed "rm -rf $TT_SP/mut.*"
}

@test "temp rm (0.5.2): mk_careful_single_rm rejects wrapped, prefixed, quoted and oversized forms" {
  # shellcheck disable=SC2016
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'
    nl='
'
    long=\"rm -rf x\"; i=0; while [ \$i -lt 600 ]; do long=\"\$long \\\\\$nl x\"; i=\$((i + 1)); done
    for c in '\"rm\" -rf x' \"'rm' -rf x\" 'r\"\"m -rf x' \"r''m -rf x\" '\\rm -rf x' '\$'\"'rm'\"' -rf x' \\
             '\"/bin/rm\" -rf x' '=rm -rf x' 'command rm -rf x' 'builtin rm -rf x' 'exec rm -rf x' \\
             'nohup rm -rf x' 'time rm -rf x' 'env rm -rf x' 'env X=1 rm -rf x' 'sudo rm -rf x' \\
             'timeout 5 rm -rf x' 'xargs rm -rf x' 'X=1 rm -rf x' '\$RM -rf x' '\$(echo rm) -rf x' \\
             '{rm,-rf,x}' '/bin/rm(N) -rf x' 'rm>/dev/null -rf x' 'rm --rec x' \"\$long\"; do
      if mk_careful_single_rm \"\$c\"; then echo \"accepted: \$(printf '%s' \"\$c\" | cut -c1-40)\"; fi
    done
    mk_careful_single_rm 'rm -rf x' && echo plain-ok
    mk_careful_single_rm \"rm -rf \\\\\${nl}x\" && echo continued-ok"
  [ "$status" -eq 0 ]
  [ "$output" = "plain-ok
continued-ok" ] || { echo "$output"; false; }
}

@test "temp rm (0.11.0): a subagent's chained scratchpad rm is denied with the mk-clean hint; other denials get none" {
  TT_AGENT=a1b2c3
  denied "rm -rf $TT_SP/rv10a && echo done"
  reason | grep -qF 'mk-clean <'
  denied "S=$TT_SP/rv10a; rm -rf \$S"
  reason | grep -qF 'mk-clean <'
  # a lone rm that still fails (not a direct child) and a chained rm elsewhere
  denied "rm -rf $TT_SP/real/Documents"
  reason_has_no_hint
  denied "rm -rf $TROOT/outside && echo done"
  reason_has_no_hint
}
# reason_has_no_hint -- the denial reason carries no scratch hint. Explicit
# status check: a `! cmd | grep` pipeline does not fail a bats test.
reason_has_no_hint() {
  local r rc=0
  r="$(reason)"
  printf '%s' "$r" | grep -qF 'mk-clean <' && rc=1
  printf '%s' "$r" | grep -qF 'rm -rf <' && rc=1
  [ "$rc" -eq 0 ] || { echo "unexpected hint in: $r"; return 1; }
}

# --- moved from the removed compound-cleanup tests (0.10.0) --------------------
# The compound main-session exemption and the lane cleanup are gone; what is
# kept is the single plain rm, identical in both sessions.

# rep S N prints S N times; guard_tp_file F runs the guard on the command in
# file F (fixture session payload, main session) under a 5 s CPU limit and
# sets ms to the wall time.
rep() { s="$1" awk -v n="$2" 'BEGIN { s = ENVIRON["s"]; for (i = 0; i < n; i++) printf "%s", s }'; }
guard_tp_file() {
  local pl t0 t1
  pl="$BATS_TEST_TMPDIR/payload.json"
  jq -Rs --arg cwd "$PROJ" --arg t "$TT_TDIR/$TT_SID.jsonl" --arg s "$TT_SID" \
    '{tool_name:"Bash",tool_input:{command:.},cwd:$cwd,session_id:$s,transcript_path:$t}' < "$1" > "$pl"
  t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
  run "$MK_BASH" -c 'ulimit -t 5; "$0" "$1" < "$2" 2>/dev/null' "$MK_BASH" "$HOOKS/guard-destructive.sh" "$pl"
  t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')"
  ms=$((t1 - t0))
}

@test "one plain rm of a scratchpad child passes in both sessions" {
  TT_AGENT=""; allowed "rm -rf $TT_SP/rv10a"
  TT_AGENT=a1b2c3; allowed "rm -rf $TT_SP/rv10a"
  TT_AGENT=""; allowed "rm -rf $TT_PROJ/$STALE"
  TT_AGENT=a1b2c3; allowed "rm -rf $TT_PROJ/$STALE"
  TT_AGENT=""; allowed "rm -rf $TT_SP/mut.*"
  TT_AGENT=a1b2c3; allowed "rm -rf $TT_SP/mut.*"
  # the trailing slash is denied, for both
  TT_AGENT=""; denied "rm -rf $TT_SP/rv10a/"
  TT_AGENT=a1b2c3; denied "rm -rf $TT_SP/rv10a/"
}

# lane_fixture -- a real repo R as project and payload cwd, with a merged-clean
# lane mk-r1-ok and a merged branch mk/r1/gone no worktree checks out.
lane_fixture() {
  wt_repo
  mkdir -p "$R/.claude"; printf '%s' "$DEFAULT_CONFIG" > "$R/.claude/memokit.json"
  printf '.claude/memokit.json\n' >> "$R/.gitignore"; g commit -qam ignore-cfg
  PROJ="$R"; CLAUDE_PROJECT_DIR="$R"; export PROJ CLAUDE_PROJECT_DIR
  wt_add mk-r1-ok mk/r1/ok
  g branch mk/r1/gone main
}
# ldenied CMD LABEL -- main-session payload, denied with an approval code and LABEL.
ldenied() {
  TT_AGENT=""
  run_hook guard-destructive.sh "$(tp "$1")"
  [ "$(decision)" = "deny" ] || { echo "expected deny: $1 -> [$output]"; return 1; }
  reason | grep -qF -- "$2" || { echo "no $2 label: $1 -> $(reason)"; return 1; }
  reason | grep -q 'approve\|onay' || { echo "no approval code: $1 -> $(reason)"; return 1; }
}

@test "main session: forced lane removal needs a code" {
  lane_fixture
  ldenied "git worktree remove --force $W/mk-r1-ok" git-worktree-force
  ldenied "git worktree remove -f '$W/mk-r1-ok'" git-worktree-force
  ldenied "cd $R && git worktree remove --force $W/mk-r1-ok && echo done" git-worktree-force
  ldenied "git branch -D mk/r1/gone" git-branch-delete
  ldenied "rm -rf $W/mk-r1-ok" rm-recursive
}

@test "main session: plain lane cleanup is not blocked" {
  lane_fixture
  TT_AGENT=""
  allowed "git worktree remove $W/mk-r1-ok"
  allowed "git branch -d mk/r1/gone"
}

@test "main session: chained scratch delete needs a code" {
  denied "cd $TT_SP && rm -rf $TT_SP/rv10a"
  denied "cd $PROJ && rm -rf \"$TT_SP/rv10a\""
  denied "rm -rf '$TT_SP/mut.1'; echo done"
  denied "ls && rm -rf $TT_SP/rv10a $TT_PROJ/$STALE"
  TT_AGENT=a1b2c3
  denied "cd $PROJ && rm -rf \"$TT_SP/rv10a\""
  reason | grep -qF 'mk-clean <'
}

@test "main: variable, non-temp and wrapped rm targets still ask" {
  # shellcheck disable=SC2016
  for c in \
    "D=$TT_SP; rm -rf \$D/rv10a" \
    "cd $PROJ && rm -rf \${TT}/rv10a" \
    "echo x && rm -rf \$(echo $TT_SP/rv10a)" \
    "echo x && rm -rf \`echo $TT_SP/rv10a\`" \
    "echo x && rm -rf ~/x" \
    "echo x && rm -rf $TT_SP/~x" \
    "echo x && rm -rf $TT_SP/rv1?a" \
    "echo x && rm -rf scratchpad/rv10a" \
    "cd $TT_SP && rm -rf rv10a" \
    "rm -rf ~/x" \
    "rm -rf $TT_SP/rv10a && rm -rf $PROJ/src" \
    "rm -rf $TT_SP/rv10a $PROJ/src" \
    "echo x; rm -rf $TT_SP/real/Documents" \
    "echo x; rm -rf $TT_PROJ/$FRESH" \
    "echo x; rm -rf $TT_SP" \
    "echo x; rm -rf $TROOT/outside" \
    "mv $TROOT/outside $TT_SP/x && rm -rf $TT_SP/x" \
    "echo \$(mv $TROOT/outside $TT_SP/y) && rm -rf $TT_SP/y" \
    "echo x | xargs mv -t $TT_SP && rm -rf $TT_SP/x" \
    "echo $TROOT/outside | xargs rm -rf $TT_SP/rv10a" \
    "find $TROOT -name outside -exec rm -rf $TT_SP/rv10a {} +" \
    "echo x; sudo rm -rf $TT_SP/rv10a" \
    "echo x; rm -rf -- $TT_SP/rv10a" \
    "echo =(mv $TROOT/outside $TT_SP/z) && rm -rf $TT_SP/z" \
    "ls $TT_SP(e:'mv $TROOT/outside $TT_SP/z':) && rm -rf $TT_SP/z" \
    "echo \"done (ok)\" && rm -rf $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a <->" \
    "echo x; rm -rf $TT_SP/rv10a > relative.log"; do
    denied "$c"
  done
  denied "rm -rf $TT_SP/real && ln -s ~ $TT_SP/real && rm -rf $TT_SP/real/Documents"
  allowed "rm -rf $TT_SP/real"
}

@test "main: the S3 and 0.5.2 shapes are denied, a redirected or backgrounded rm too" {
  # shellcheck disable=SC2016
  for c in \
    "rm -rf $TT_SP/rv10a&" \
    "(rm -rf $TT_SP/rv10a)" \
    "{ rm -rf $TT_SP/rv10a; }" \
    "echo \$(rm -rf $TT_SP/rv10a)" \
    "rm -rf <(true) $TT_SP/rv10a" \
    "xargs rm -rf $TT_SP/rv10a" \
    "env rm -rf $TT_SP/rv10a" \
    "sudo rm -rf $TT_SP/rv10a" \
    "builtin rm -rf $TT_SP/rv10a" \
    "X=1 rm -rf $TT_SP/rv10a" \
    "\\rm -rf $TT_SP/rv10a" \
    "rm -rf $TT_SP/rv10a # note" \
    "! rm -rf $TT_SP/rv10a" \
    "nohup rm -rf $TT_SP/rv10a" \
    "timeout 5 rm -rf $TT_SP/rv10a" \
    "> /dev/null rm -rf $TT_SP/rv10a" \
    "(rm -rf $TT_SP/rv10a)&" \
    "\"rm\" -rf $TT_SP/rv10a" \
    "r''m -rf $TT_SP/rv10a" \
    "{rm,-rf,$TT_SP/rv10a}"; do
    denied "$c"
  done
  # a quoted option, a redirection or a second command is no longer a single
  # plain rm (they only passed through the removed compound exemption)
  denied "rm \"-rf\" $TT_SP/rv10a"
  denied "rm -rf $TT_SP/rv10a > /dev/null"
  denied "rm -rf $TT_SP/rv10a 2>/dev/null"
  denied "rm -rf $TT_SP/rv10a < /dev/null"
  denied "rm -rf $TT_SP/rv10a & echo x"
}

@test "MEMOKIT_CAREFUL_OFF=1 lets a scratch rm and a project rm through" {
  MEMOKIT_CAREFUL_OFF=1 run_hook guard-destructive.sh "$(tp "rm -rf $TT_SP/rv10a $PROJ/src")"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "&>> names a written file, not an rm target: main and subagent agree" {
  TT_AGENT=""; allowed "rm -rf build &>> /etc/x"
  TT_AGENT=a1b2c3; allowed "rm -rf build &>> /etc/x"
}

@test "single rm keeps its own 4096-char bound with 17 targets" {
  t16=""; i=1
  while [ "$i" -le 16 ]; do t16="$t16 $TT_SP/t$i"; i=$((i + 1)); done
  allowed "rm -rf$t16 $TT_SP/t17"
  denied "echo x; rm -rf$t16"
  denied "echo x; rm -rf$t16 $TT_SP/t17"
}

@test "big commands stay fast in a UTF-8 locale (no super-linear pattern ops on the command)" {
  # bash 3.2 runs ${cmd//pat/} and unanchored case globs in super-linear time
  # in a UTF-8 locale; past the 5 s hook timeout the command runs unchecked.
  export LANG=tr_TR.UTF-8
  # macOS runners: slower process start-up and bash 3.2 pattern cost; stays under the 5 s hook timeout (precedent: 0.9.0 e60df3d).
  local bound=3000; [ "$(uname)" = Darwin ] && bound=4500
  d="$BATS_TEST_TMPDIR"
  { rep 'echo hello world; ' 3900; printf 'cp a /tmp/memokit-1-"careful"-grants'; } > "$d/grant70k"
  guard_tp_file "$d/grant70k"
  [ "$(decision)" = "deny" ] || { echo "grant70k: expected deny -> $output"; false; }
  reason | grep -qF "onay dosyalar" || { echo "grant70k: not careful-state -> $(reason)"; false; }
  [ "$ms" -lt "$bound" ] || { echo "grant70k: $ms ms"; false; }
  # 3900 segments: over 64 KiB, so too-large (approvable), not the budget deny
  { rep 'echo hello world; ' 3900; printf 'rm -rf "%s/x"' "$TT_SP"; } > "$d/rm70k"
  guard_tp_file "$d/rm70k"
  [ "$(decision)" = "deny" ] || { echo "rm70k: expected deny -> $output"; false; }
  reason | grep -q 'too-large' || { echo "rm70k: $(reason)"; false; }
  [ "$ms" -lt "$bound" ] || { echo "rm70k: $ms ms"; false; }
  # 3500 segments: under the limit, every check runs; the compound rm asks
  { rep 'echo hello world; ' 3500; printf 'rm -rf "%s/x"' "$TT_SP"; } > "$d/rm63k"
  guard_tp_file "$d/rm63k"
  [ "$(decision)" = "deny" ] || { echo "rm63k: expected deny -> $output"; false; }
  [ "$ms" -lt "$bound" ] || { echo "rm63k: $ms ms"; false; }
  # one huge literal rm target, one huge cd argument, a run of parentheses
  { printf 'echo x; rm -rf "%s/' "$TT_SP"; rep a 60000; printf '"'; } > "$d/word60k"
  guard_tp_file "$d/word60k"
  [ "$ms" -lt "$bound" ] || { echo "word60k: $ms ms -> $output"; false; }
  { printf 'cd /'; rep a 60000; printf ' && rm -rf "%s/x"' "$TT_SP"; } > "$d/cd60k"
  guard_tp_file "$d/cd60k"
  [ "$ms" -lt "$bound" ] || { echo "cd60k: $ms ms"; false; }
  { printf 'echo x; rm -rf '; rep '(' 30000; } > "$d/paren30k"
  guard_tp_file "$d/paren30k"
  [ "$(decision)" = "deny" ] || { echo "paren30k: expected deny -> $output"; false; }
  [ "$ms" -lt "$bound" ] || { echo "paren30k: $ms ms"; false; }
  { printf 'echo x; '; rep '(' 30000; printf 'x && rm -rf "%s/x"' "$TT_SP"; } > "$d/lead30k"
  guard_tp_file "$d/lead30k"
  [ "$(decision)" = "deny" ] || { echo "lead30k: expected deny -> $output"; false; }
  [ "$ms" -lt "$bound" ] || { echo "lead30k: $ms ms"; false; }
}

# --- 0.11.6: the 2.1.337 scratchpad <root>/s/<12 digits>/scratchpad ---

@test "temp rm, 2.1.337 layout: a lone rm of a direct child of the recorded scratchpad is allowed (main and subagent)" {
  mk_new_layout
  mkdir -p "$NSP/rv10a/sub" "$NSP/mut.1"
  allowed "rm -rf $NSP/rv10a"
  allowed "rm -rf $NSP/mut.*"
  allowed "rm -rf \"$NSP/rv10a\""
  allowed "rm -rf $MEMOKIT_TEMP_ROOT/s/307635800244/scratchpad/rv10a"
  TT_AGENT=a1 allowed "rm -rf $NSP/rv10a"
  TT_AGENT=a1 allowed "rm -rf $NSP/mut.1"
  # still a guard only
  [ -d "$NSP/rv10a/sub" ]
  # the rest of the shape rules are unchanged
  denied "rm -rf $NSP"
  denied "rm -rf $NSP/rv10a/sub"
  denied "rm -rf $NSP/rv10a/"
  denied "rm -rf $NSP/../rv10a"
  denied "rm -rf $NSP/**"
  denied "rm -rf $TT_ROOT/s"
  denied "rm -rf $TT_ROOT/s/307635800244"
  denied "cd $NSP && rm -rf rv10a"
  denied "rm -rf $NSP/rv10a && rm -rf $NSP/mut.1"
  TT_AGENT=a1 denied "rm -rf $NSP/rv10a/sub"
  # another s/<id> that no record names is not exempt
  mkdir -p "$TT_ROOT/s/999999999999/scratchpad/y"
  chmod 700 "$TT_ROOT/s/999999999999" "$TT_ROOT/s/999999999999/scratchpad"
  denied "rm -rf $TT_ROOT/s/999999999999/scratchpad/y"
  TT_AGENT=a1 denied "rm -rf $TT_ROOT/s/999999999999/scratchpad/y"
}

@test "temp rm, 2.1.337 layout: a forged or unsafe record does not widen the exemption" {
  mk_new_layout
  mkdir -p "$NSP/x" "$TROOT/outside/s/307635800244/scratchpad/x"
  good="$NSP"
  # a record that names a dir outside the root, with .., or a symlinked chain
  for v in "$TROOT/outside/s/307635800244/scratchpad" "$TT_ROOT/s/307635800244/../307635800244/scratchpad" "/tmp" "$HOME"; do
    mk_sp_record "$v"
    denied "rm -rf $TROOT/outside/s/307635800244/scratchpad/x"
    denied "rm -rf $good/x"
    TT_AGENT=a1 denied "rm -rf $good/x"
    # the old scratchpad of the session keeps today's verdict
    allowed "rm -rf $TT_SP/rv10a"
  done
  mk_sp_record "$TT_ROOT/s/30763580024/scratchpad"
  denied "rm -rf $good/x"
  mk_sp_record "$TT_ROOT/s/3076358002440/scratchpad"
  denied "rm -rf $good/x"
  # unsafe mode on s, then a symlinked scratchpad
  mk_sp_record "$good"
  chmod 770 "$TT_ROOT/s"
  denied "rm -rf $good/x"
  chmod 700 "$TT_ROOT/s"
  mv "$good" "$good.orig"; ln -s "$TROOT/outside/s/307635800244/scratchpad" "$good"
  denied "rm -rf $good/x"
  TT_AGENT=a1 denied "rm -rf $good/x"
  rm "$good"; mv "$good.orig" "$good"
  # control
  allowed "rm -rf $good/x"
}

@test "temp rm, 2.1.337 layout: no record at all keeps the old layout verdicts" {
  allowed "rm -rf $TT_SP/rv10a"
  TT_AGENT=a1 allowed "rm -rf $TT_SP/rv10a"
  mkdir -p "$TT_ROOT/s/307635800244/scratchpad/x"
  chmod 700 "$TT_ROOT/s" "$TT_ROOT/s/307635800244" "$TT_ROOT/s/307635800244/scratchpad"
  denied "rm -rf $TT_ROOT/s/307635800244/scratchpad/x"
}
