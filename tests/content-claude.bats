#!/usr/bin/env bats
# Claude Code wiring of content projects: the two content hooks, the init hint,
# the skill routing, and code projects staying as they were in 0.12.0.
load helpers

SID=0a000000-0000-7000-8000-00000000c0de

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset CLAUDE_PROJECT_DIR
}

# start_payload CWD / stop_payload TRANSCRIPT [EXTRA_JSON]
start_payload() {
  jq -nc --arg cwd "$1" --arg s "$SID" '{source:"startup",session_id:$s,cwd:$cwd}'
}
stop_payload() {
  local extra="${2:-}"
  [ -n "$extra" ] || extra='{}'
  jq -nc --arg cwd "$PROJ" --arg s "$SID" --arg t "$1" --argjson x "$extra" \
    '{session_id:$s,cwd:$cwd,transcript_path:$t,stop_hook_active:false} + $x'
}
# transcript TOKENS -- a one-record transcript whose context is TOKENS.
transcript() {
  TR="$BATS_TEST_TMPDIR/transcript.jsonl"
  jq -nc --argjson n "$1" '{type:"assistant",message:{id:"m1",usage:{input_tokens:1,cache_read_input_tokens:($n - 1),output_tokens:9}}}' > "$TR"
}
# silent HOOK PAYLOAD -- exit 0 and nothing on stdout or stderr.
silent() {
  run_hook "$1" "$2"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not silent: $1: $status $output"; return 1; }
}
open_cli() {
  "$MK_BASH" "$MK_REPO/core/bin/memokit-state.sh" open --tool claude --dir "$1" --session "$SID"
}

@test "content project: SessionStart additionalContext equals the output of open" {
  mk_content_project
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .hookSpecificOutput.hookEventName)" = SessionStart ]
  got="$(ctx)"
  want="$(open_cli "$PROJ")"
  [ "$got" = "$want" ] || { printf 'got:\n%s\nwant:\n%s\n' "$got" "$want"; false; }
  printf '%s' "$got" | grep -qF 'Session key: claude-00000000c0de'
  [ -f "$PROJ/.memokit/session/claude-00000000c0de" ]
}

@test "content project: the opening stays within 10000 bytes with a long STATE" {
  mk_content_project
  { printf '# STATE\n'; i=0; while [ "$i" -lt 600 ]; do printf 'satır %s şğüöçı İĞÜ uzun metin\n' "$i"; i=$((i + 1)); done; } > "$PROJ/docs/STATE.md"
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  [ "$(ctx | wc -c)" -le 10000 ]
  ctx | grep -qF '[STATE cut here'
}

@test "content project: a subfolder and CLAUDE_PROJECT_DIR both find it" {
  mk_content_project
  mkdir -p "$PROJ/bölüm 1"
  run_hook content-open.sh "$(start_payload "$PROJ/bölüm 1")"
  ctx | grep -qF 'Next step: demo'
  export CLAUDE_PROJECT_DIR="$PROJ"
  run_hook content-open.sh "$(start_payload "$BATS_TEST_TMPDIR")"
  ctx | grep -qF 'Next step: demo'
}

@test "content project: an invalid config gives one line that says why" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"D","tag":"bad tag"}}'
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  [ "$(ctx)" = 'memokit: .memokit/config.json is invalid (project.tag); memokit is off in this session.' ]
  transcript 400000
  silent content-context.sh "$(stop_payload "$TR")"
}

@test "content hooks: garbage payload, no session id, no jq: silent" {
  mk_content_project
  transcript 400000
  for h in content-open.sh content-context.sh; do
    silent "$h" ''
    silent "$h" 'not json'
    silent "$h" "$(jq -nc --arg cwd "$PROJ" --arg t "$TR" '{cwd:$cwd,transcript_path:$t}')"
  done
  bin="$(path_without jq)"
  for h in content-open.sh content-context.sh; do
    PATH="$bin" silent "$h" "$(stop_payload "$TR")"
  done
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "code project: both content hooks print nothing" {
  mk_project
  transcript 400000
  silent content-open.sh "$(start_payload "$PROJ")"
  silent content-context.sh "$(stop_payload "$TR")"
  # a folder with both configs is a code project
  mkdir -p "$PROJ/.memokit"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$PROJ/.memokit/config.json"
  silent content-open.sh "$(start_payload "$PROJ")"
  silent content-context.sh "$(stop_payload "$TR")"
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "a folder that is no project: both content hooks print nothing" {
  mk_project none
  transcript 400000
  silent content-open.sh "$(start_payload "$PROJ")"
  silent content-context.sh "$(stop_payload "$TR")"
  [ ! -e "$PROJ/.memokit" ]
}

@test "content project: every 0.12.0 hook prints nothing" {
  mk_content_project
  for h in session-start.sh guard-edit.sh guard-subagent-authority.sh guard-destructive.sh inject-rules.sh check-state-stale.sh check-handoff-close.sh check-context-budget.sh check-subagent-background.sh check-subagent-scratch.sh precompact-handoff.sh check-disk.sh check-background-never-exits.sh convert-read.sh mark-push.sh; do
    silent "$h" "$(write_payload "$PROJ/notes.md" a1)"
    silent "$h" "$(start_payload "$PROJ")"
  done
  for part in 1 2; do
    run "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" "$3"' "$MK_BASH" "$HOOKS/session-start-wm.sh" "$(start_payload "$PROJ")" "$part"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "MEMOKIT_INIT_HINT=1 in a content project with git prints nothing" {
  mk_content_project
  git -C "$PROJ" init -q
  export MEMOKIT_INIT_HINT=1
  silent session-start.sh "$(start_payload "$PROJ")"
  mkdir -p "$PROJ/alt klasör"
  silent session-start.sh "$(start_payload "$PROJ/alt klasör")"
  export CLAUDE_PROJECT_DIR="$PROJ/alt klasör"
  silent session-start.sh "$(start_payload "$PROJ/alt klasör")"
  # the same folder without the config still gets the hint
  unset CLAUDE_PROJECT_DIR
  mv "$PROJ/.memokit" "$BATS_TEST_TMPDIR/aside"
  run_hook session-start.sh "$(start_payload "$PROJ")"
  ctx | grep -qF '/memokit:init'
}

@test "content context: warns at the limit as Stop additionalContext, once per band" {
  mk_content_project
  transcript 299999
  silent content-context.sh "$(stop_payload "$TR")"
  transcript 300000
  run_hook content-context.sh "$(stop_payload "$TR")"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .hookSpecificOutput.hookEventName)" = Stop ]
  ctx | grep -qF 'bağlam 300k token (sınır 300k)'
  ctx | grep -qF 'handoff'
  silent content-context.sh "$(stop_payload "$TR")"
}

@test "content project in a subfolder of a git repository: opening and warning" {
  mk_content_project
  # the git top is above the content folder
  git -C "${PROJ%/*}" init -q
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  ctx | grep -qF 'Next step: demo'
  transcript 300000
  run_hook content-context.sh "$(stop_payload "$TR")"
  [ "$status" -eq 0 ]
  ctx | grep -qF 'handoff'
}

@test "content context: a reading of 0 does not reset the warned band" {
  mk_content_project
  transcript 300000
  run_hook content-context.sh "$(stop_payload "$TR")"
  ctx | grep -qF 'handoff'
  jq -nc '{type:"assistant",message:{id:"m0",usage:{input_tokens:0,cache_read_input_tokens:0,output_tokens:0}}}' > "$TR"
  silent content-context.sh "$(stop_payload "$TR")"
  transcript 300000
  silent content-context.sh "$(stop_payload "$TR")"
}

@test "content context: silent for a subagent, a running stop hook, OFF, no transcript, no usage" {
  mk_content_project
  transcript 400000
  silent content-context.sh "$(stop_payload "$TR" '{"agent_id":"a1"}')"
  silent content-context.sh "$(stop_payload "$TR" '{"stop_hook_active":true}')"
  MEMOKIT_CONTEXT_OFF=1 silent content-context.sh "$(stop_payload "$TR")"
  silent content-context.sh "$(stop_payload "$BATS_TEST_TMPDIR/yok.jsonl")"
  printf '{"type":"user"}\n' > "$BATS_TEST_TMPDIR/empty.jsonl"
  silent content-context.sh "$(stop_payload "$BATS_TEST_TMPDIR/empty.jsonl")"
  [ ! -e "$PROJ/.memokit/session" ]
  # the same payload without those does warn
  MEMOKIT_CONTEXT_OFF=0 run_hook content-context.sh "$(stop_payload "$TR")"
  ctx | grep -qF 'handoff'
}

@test "code project: session-start.sh and session-start-wm.sh output is byte-identical to 0.12.0 but for the role section, §1 and the record lines" {
  git -C "$MK_REPO" cat-file -e '79f46fb^{commit}' 2>/dev/null || skip "the 0.12.0 commit is not in this clone"
  old="$BATS_TEST_TMPDIR/v0.12.0"
  mkdir -p "$old"
  git -C "$MK_REPO" archive 79f46fb hooks skills WORKING-MODEL.md | tar -x -C "$old"
  # §1 was rewritten in 0.15.0 (working-model.bats checks it): the old hooks get
  # today's §1, so every other line of the working model must still be the same.
  { sed '/^## §1 /,$d' "$old/WORKING-MODEL.md"
    sed -n '/^## §1 /,/^## §2 /p' "$MK_REPO/WORKING-MODEL.md" | sed '$d'
    sed -n '/^## §2 /,$p' "$old/WORKING-MODEL.md"; } > "$old/wm.new"
  mv "$old/wm.new" "$old/WORKING-MODEL.md"
  # 0.20.0: two lines added to §4 and one changed in §8. 0.21.4: one line
  # changed in §2, the §6 heading and one line added under it. They are written
  # out here: the old hooks get exactly these, so today's file must say the same.
  A='- Decisions and traps are written and read as memokit'\''s `core/procedures/records.md` says; `mk-find <word> …` looks one up.' \
    B='- Work put off in a design, a plan or a decision gets its `docs/BACKLOG.md` row in the same commit.' \
    C='- The project'\''s `docs/PATTERNS.md` wins over all of this; when it is an index, run `mk-find <word> …` and open only the files that fit.' \
    D='**Phone push:** only a handoff sends one (`PushNotification`), as its procedure says; a question, an approval request or a long turn sends none, because the app notifies the user itself.' \
    E='Reports to the user: the result in the first line; then what was not done or could not be verified, if anything; then short detail; last, in a paragraph of its own, a decision the user must make; fixed forms (the handoff'\''s final text with its closing sentence last, the §2 decision question) stay as they are.' \
    LC_ALL=C awk 'index($0, "- The project'\''s `docs/PATTERNS.md` wins") == 1 { print ENVIRON["C"]; next }
      index($0, "**Push on wait:**") == 1 { print ENVIRON["D"]; next }
      $0 == "## §6 Language" { print $0 " and reports"; next }
      index($0, "Talk to the user in the project") == 1 { print; print ENVIRON["E"]; next }
      { print }
      index($0, "- `docs/STATE.md` is the single source") == 1 { print ENVIRON["A"]; print ENVIRON["B"] }' \
    "$old/WORKING-MODEL.md" > "$old/wm.new"
  mv "$old/wm.new" "$old/WORKING-MODEL.md"
  export MEMOKIT_SCRATCH_OFF=1 MEMOKIT_DISK_OFF=1 CLAUDE_CODE_CHILD_SESSION=1

  # The one change since then: the role section of a code config, the rows with
  # a role table (0.15.0) and one line without (0.16.0). With ADDED set, new.out
  # must hold it, and the rest stays byte for byte. With NEWCFG set, the old
  # hooks run on the config without it and today's hooks on NEWCFG.
  none='\n\n[DMO] Bu araç için rol seçilmedi. İlk alt ajandan önce kullanıcıya sor ve tabloyu '"$MK_REPO"'/core/procedures/roles.md dosyasının söylediği gibi yaz.\nBaşlangıç önerisi '"$MK_REPO"'/skills/init/SKILL.md dosyasında, \"The role step\" başlığının altında: yalnız o bölümü oku, init'\''i başlatma.'
  roles='\n\n[DMO] Roller (her dağıtımda rolün modelini yaz):\n- analyst: claude sonnet\n- coder: claude sonnet\n- reviewer: claude opus'
  # same PAYLOAD ARGS... -- old and new give the same bytes, and some.
  same() {
    local payload="$1" script="$2"
    shift 2
    printf '%s' "$payload" | "$MK_BASH" "$old/hooks/$script" "$@" > "$BATS_TEST_TMPDIR/old.out" 2>&1
    if [ -n "${NEWCFG:-}" ]; then
      cp "$PROJ/.claude/memokit.json" "$BATS_TEST_TMPDIR/oldcfg"
      printf '%s' "$NEWCFG" > "$PROJ/.claude/memokit.json"
    fi
    printf '%s' "$payload" | "$MK_BASH" "$HOOKS/$script" "$@" > "$BATS_TEST_TMPDIR/new.out" 2>&1
    if [ -n "${NEWCFG:-}" ]; then cp "$BATS_TEST_TMPDIR/oldcfg" "$PROJ/.claude/memokit.json"; fi
    [ -s "$BATS_TEST_TMPDIR/old.out" ] || { echo "no output: $script $*"; return 1; }
    if [ -n "${ADDED:-}" ]; then
      ADDED="$ADDED" LC_ALL=C awk '{ i = index($0, ENVIRON["ADDED"]); if (i) { $0 = substr($0, 1, i - 1) substr($0, i + length(ENVIRON["ADDED"])); n++ } print }
        END { exit n != 1 }' "$BATS_TEST_TMPDIR/new.out" > "$BATS_TEST_TMPDIR/rest.out" || { echo 'no role section'; cat "$BATS_TEST_TMPDIR/new.out"; return 1; }
      mv -f "$BATS_TEST_TMPDIR/rest.out" "$BATS_TEST_TMPDIR/new.out"
    fi
    cmp "$BATS_TEST_TMPDIR/old.out" "$BATS_TEST_TMPDIR/new.out" || { cat "$BATS_TEST_TMPDIR/new.out"; return 1; }
  }

  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"tr","guardedDirs":["src"],"sessionStart":{"docs":["docs/A.md — not","docs/B.md"]}}'
  : > "$PROJ/docs/HISTORY.md"
  p="$(start_payload "$PROJ")"
  # without a role table: the one line that asks for the roles
  ADDED="$none" same "$p" session-start.sh
  table="$(jq -c '.roles = {analyst: {model: "sonnet"}, coder: {model: "sonnet"}, reviewer: {model: "opus"}}' "$PROJ/.claude/memokit.json")"
  NEWCFG="$table" ADDED="$roles" same "$p" session-start.sh
  same "$p" session-start-wm.sh 1
  same "$p" session-start-wm.sh 2
  # with a content config beside it, and with a broken config
  mkdir -p "$PROJ/.memokit"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$PROJ/.memokit/config.json"
  ADDED="$none" same "$p" session-start.sh
  NEWCFG="$table" ADDED="$roles" same "$p" session-start.sh
  printf '{' > "$PROJ/.claude/memokit.json"
  same "$p" session-start.sh
  # the init hint of a repository without any config
  mk_project none
  export MEMOKIT_INIT_HINT=1
  same "$(start_payload "$PROJ")" session-start.sh
}

@test "handoff and resume route a content project to the core procedure before the gate" {
  for s in handoff resume; do
    f="$MK_REPO/skills/$s/SKILL.md"
    r="$(grep -nF "\`<core>/procedures/$s.md\`" "$f" | head -n1 | cut -d: -f1)"
    g="$(grep -nF '**memokit gate.**' "$f" | head -n1 | cut -d: -f1)"
    [ -n "$r" ] && [ -n "$g" ] && [ "$r" -lt "$g" ] || { echo "$s: route '$r', gate '$g'"; false; }
    line="$(sed -n "${r}p" "$f")"
    printf '%s' "$line" | grep -qF '${CLAUDE_PLUGIN_ROOT}/core' || { echo "$s: no <core>"; false; }
    printf '%s' "$line" | grep -qF '.memokit/config.json' || { echo "$s: no config"; false; }
    printf '%s' "$line" | grep -qvE '^[0-9]+\.' || { echo "$s: numbered"; false; }
    [ -f "$MK_REPO/core/procedures/$s.md" ]
  done
}

@test "init asks the project kind before the git:false stop" {
  f="$MK_REPO/skills/init/SKILL.md"
  k="$(grep -nF '**Project kind**' "$f" | head -n1 | cut -d: -f1)"
  g="$(grep -nF '`git:false` → stop' "$f" | head -n1 | cut -d: -f1)"
  [ -n "$k" ] && [ -n "$g" ] && [ "$k" -lt "$g" ]
  line="$(sed -n "${k}p" "$f")"
  for w in 'core/bin/memokit-content-init.sh" inventory' '${CLAUDE_PLUGIN_ROOT}/core' '<core>/procedures/init.md' 'code path only' 'ask the user'; do
    printf '%s' "$line" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
}

@test "init procedure: missing files count as unfinished; a changed file is backed up first" {
  line="$(sed -n '/`configured` true and work is unfinished/,/`configured` true otherwise/p' "$MK_REPO/core/procedures/init.md" | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$line" | grep -qF 'AGENTS.md` or a `docs/` file of step 6 is missing'
  printf '%s' "$line" | grep -qF 'Without one, run step 4 first when the table changes or removes an existing file'
  printf '%s' "$line" | grep -qF 'otherwise there is no `<backup folder>` and step 9 is skipped'
}

# sm -- the systemMessage of the hook's JSON; "none" without the key.
sm() { printf '%s' "$output" | jq -r 'if has("systemMessage") then .systemMessage else "none" end'; }
EXT='"roles":{"claude":{"watcher":{"tool":"antigravity","model":"gem"}}}'

@test "content project: an external role adds systemMessage, the context is that of open" {
  mk_content_project "{\"version\":1,\"kind\":\"content\",\"project\":{\"name\":\"Demo\",\"tag\":\"DMO\"},\"language\":\"tr\",$EXT}"
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  [ "$(sm)" = 'memokit: bu oturumda proje içeriği başka bir şirkete gidebilir: watcher → Google (antigravity).' ]
  [ "$(ctx)" = "$(open_cli "$PROJ")" ]
}

@test "content project: no external role, no systemMessage key" {
  mk_content_project
  run_hook content-open.sh "$(start_payload "$PROJ")"
  ctx | grep -qF 'Next step: demo'
  [ "$(sm)" = none ]
}

@test "content project: an invalid config with an external role has no systemMessage" {
  mk_content_project "{\"version\":1,\"kind\":\"content\",\"project\":{\"name\":\"D\",\"tag\":\"bad tag\"},$EXT}"
  run_hook content-open.sh "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  ctx | grep -qF 'memokit is off in this session'
  [ "$(sm)" = none ]
}

@test "content project: a failing notice changes neither the opening nor the exit code" {
  mk_content_project "{\"version\":1,\"kind\":\"content\",\"project\":{\"name\":\"Demo\",\"tag\":\"DMO\"},\"language\":\"en\",$EXT}"
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"
  cp -R "$HOOKS" "$d/hooks"
  cp -R "$MK_REPO/core" "$d/core"
  mv "$d/core/bin/memokit-roles.sh" "$d/core/bin/real-roles.sh"
  printf '#!/usr/bin/env bash\nif [ "$1" = notice ]; then echo junk; echo boom >&2; exit 9; fi\nexec bash "${0%%/*}/real-roles.sh" "$@"\n' > "$d/core/bin/memokit-roles.sh"
  run "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" 2>&1' "$MK_BASH" "$d/hooks/content-open.sh" "$(start_payload "$PROJ")"
  [ "$status" -eq 0 ]
  [ "$(sm)" = none ]
  [ "$(ctx)" = "$("$MK_BASH" "$d/core/bin/memokit-state.sh" open --tool claude --dir "$PROJ" --session "$SID")" ]
  lacks "$output" junk
  lacks "$output" boom
}
