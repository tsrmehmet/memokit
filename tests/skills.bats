#!/usr/bin/env bats
load helpers
@test "skill names" {
  grep -q '^name: handoff$' "$MK_REPO/skills/handoff/SKILL.md"
  grep -q '^name: resume$'  "$MK_REPO/skills/resume/SKILL.md"
  grep -q '^name: triage$' "$MK_REPO/skills/triage/SKILL.md"
  grep -q '^name: sweep$' "$MK_REPO/skills/sweep/SKILL.md"
  grep -q '^name: parallel$' "$MK_REPO/skills/parallel/SKILL.md"
  grep -q '^name: learn$' "$MK_REPO/skills/learn/SKILL.md"
}
HAN_ENTRY="$MK_REPO/skills/handoff/SKILL.md"
RES_ENTRY="$MK_REPO/skills/resume/SKILL.md"
TRI_ENTRY="$MK_REPO/skills/triage/SKILL.md"
HAN="$MK_REPO/core/procedures/code/handoff.md"
RESP="$MK_REPO/core/procedures/code/resume.md"
TRI="$MK_REPO/core/procedures/code/triage.md"
@test "handoff verifies by measuring and uses the exact closing phrase" {
  f="$HAN"
  grep -q "Handoff güncel, sonraki oturumda 'devam et' demen yeterli." "$f"
  grep -q 'WORKING-MODEL.md §3' "$f"
  grep -q '.claude/memokit/handoff.md' "$f"
}
@test "resume applies overlay and delegates to memokit agents" {
  f="$RESP"
  grep -q '.claude/memokit/resume.md' "$f"; grep -qF 'Delegate to the coder, review with the reviewer (**dispatch a subagent**)' "$f"
  for a in coder reviewer; do grep -F '| dispatch a subagent |' "$MK_REPO/core/procedures/tools.md" | awk -F'|' '{ print $3 }' | grep -qF "\`memokit:$a\`" || { echo "$a"; false; }; done
}
@test "closing phrase matches the context-budget message" {
  grep -q "Handoff güncel, sonraki oturumda 'devam et' demen yeterli." "$HOOKS/messages/tr.sh"
}
GATE_DESC='Only in projects that have .claude/memokit.json — '
BOTH_DESC='Only in projects that have .claude/memokit.json or .memokit/config.json — '
GATE_STEP='If `.claude/memokit.json` does not exist in the project root, stop'
@test "handoff and resume are gated on .claude/memokit.json: description prefix and step 0 first" {
  for s in handoff resume triage parallel learn discover; do
    f="$MK_REPO/skills/$s/SKILL.md"
    case "$s" in handoff|resume) d="$BOTH_DESC" ;; *) d="$GATE_DESC" ;; esac
    sed -n '/^---$/,/^---$/p' "$f" | grep -qF -e "description: $d" -e "description: \"$d" -e "description: '$d" || { echo "$s: description not gated"; false; }
    g="$(grep -nF "$GATE_STEP" "$f" | head -n1 | cut -d: -f1)"
    n="$(grep -nE '^1\. ' "$f" | head -n1 | cut -d: -f1)"
    [ -n "$g" ] || { echo "$s: no step 0 gate"; false; }
    [ "$g" -lt "$n" ] || { echo "$s: gate after step 1"; false; }
  done
}
@test "init is not gated (it is how a project gets configured)" {
  f="$MK_REPO/skills/init/SKILL.md"
  run grep -F "$GATE_DESC" "$f"; [ "$status" -ne 0 ]
}
@test "triage: evidence-based classes, 3-strike stop, red before green, overlay" {
  f="$TRI"
  for s in 'REGRESSION' 'FLAKY' 'ENV/DATA' 'UNKNOWN' 'No classification without evidence' \
           'superpowers:systematic-debugging' '.claude/memokit/triage.md' 'docs/triage/' \
           'three hypotheses' 'red for the right reason' 'WORKING-MODEL.md §2' 'Fix slice for the coder'; do
    grep -qF "$s" "$f" || { echo "missing: $s"; false; }
  done
}
@test "triage: guidance mode answers a sourceless question from existing evidence only" {
  f="$TRI"
  for s in 'Guidance mode' 'question instead of a source' 'evidence already in the conversation or repo' \
           'runs no tests' 'writes no file' 'Modes A and B need an explicit source'; do
    grep -qF "$s" "$f" || { echo "missing: $s"; false; }
  done
  grep -qiE '^description:.*guidance' "$TRI_ENTRY"
}
@test "triage: a source wins even with a question; nothing at all asks; read-only look-ups count as present" {
  f="$TRI"
  for s in 'A source present (even with a question)' 'Nothing at all' 'ask what to triage' \
           'read-only look-ups' 'no tests, builds or writes'; do
    grep -qF "$s" "$f" || { echo "missing: $s"; false; }
  done
}
handoff_add_line() { grep -E '^[[:space:]]*git add docs/' "$MK_REPO/core/procedures/code/handoff.md" | head -n1 | sed 's/^[[:space:]]*//'; }
@test "handoff step 8 stages docs/ when .council/ is absent" {
  mk_project none
  line="$(handoff_add_line)"; [ -n "$line" ]
  echo change >> "$PROJ/docs/STATE.md"
  run bash -c "cd '$PROJ' && $line"
  [ "$status" -eq 0 ] || { echo "rc=$status: $output"; false; }
  git -C "$PROJ" diff --cached --name-only | grep -qx 'docs/STATE.md'
}
@test "handoff step 8 stages docs/ and .council/ when both exist" {
  mk_project none
  line="$(handoff_add_line)"
  mkdir -p "$PROJ/.council/q1"; echo s > "$PROJ/.council/q1/synthesis.md"; echo change >> "$PROJ/docs/STATE.md"
  run bash -c "cd '$PROJ' && $line"
  [ "$status" -eq 0 ]
  git -C "$PROJ" diff --cached --name-only | grep -qx 'docs/STATE.md'
  git -C "$PROJ" diff --cached --name-only | grep -qx '.council/q1/synthesis.md'
}
@test "init migration: covered hints shown beside the builtin text and their remainder kept (I6)" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qF 'builtin text' "$f" || { echo "no side-by-side instruction"; false; }
  grep -qF 'project-specific remainder' "$f" || { echo "no remainder instruction"; false; }
  grep -qF 'custom hint with the same `match`' "$f" || { echo "no same-match custom hint option"; false; }
}
@test "init migration: restart the session right after the migration commit (M5)" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qiF 'restart the session immediately' "$f"
  grep -qF 'legacy and memokit hooks both run' "$f"
}
line_of() { grep -nF -- "$2" "$1" | head -n1 | cut -d: -f1; }
@test "handoff refreshes the code graph after the commit and a graph failure does not fail the handoff" {
  f="$HAN"
  c="$(line_of "$f" 'git commit -m')"; g="$(line_of "$f" 'the graph command of the entry')"
  [ -n "$c" ] && [ -n "$g" ] && [ "$c" -lt "$g" ] || { echo "commit '$c', graph '$g'"; false; }
  grep -qF 'does not fail the handoff' "$f"
  grep -qF 'bash "${CLAUDE_PLUGIN_ROOT}/skills/handoff/scripts/memokit-graph.sh" refresh; echo "graph-exit=$?"' "$HAN_ENTRY"
  grep -qxF '### The graph command' "$HAN_ENTRY"
}
@test "handoff ends with a push notification, after the verification" {
  f="$HAN"
  v="$(line_of "$f" "Handoff güncel, sonraki oturumda 'devam et' demen yeterli.")"; p="$(line_of "$f" '**notify the phone**')"
  [ -n "$v" ] && [ -n "$p" ] && [ "$v" -lt "$p" ] || { echo "sentence '$v', push '$p'"; false; }
  [[ "$(grep -F '| load a deferred tool |' "$MK_REPO/core/procedures/tools.md" | awk -F'|' '{ print $3 }')" == *'select:ListAgents,PushNotification'* ]] || false
  grep -qF 'status: "proactive"' "$f"
  grep -qF 'Handoff TAMAMLANAMADI' "$f"
  grep -qF 'Handoff NOT complete' "$f"
}
@test "the context-budget message asks for the notification step in both languages" {
  for l in tr en; do grep '^MK_T_CB_AUTONOMOUS=' "$HOOKS/messages/$l.sh" | grep -qF 'PushNotification' || { echo "$l"; false; }; done
}
@test "the context-budget message and §4 carry the skill's close order and failure marker" {
  for l in tr en; do
    m="$(grep '^MK_T_CB_AUTONOMOUS=' "$HOOKS/messages/$l.sh")"
    case "$l" in tr) mark='Handoff TAMAMLANAMADI'; ord='son metinden önce';; en) mark='Handoff NOT complete'; ord='before the final text';; esac
    printf '%s' "$m" | grep -qF "$mark" || { echo "$l marker"; false; }
    printf '%s' "$m" | grep -qF "$ord" || { echo "$l order"; false; }
  done
  sec="$(sed -n '/^## §4/,/^## §5/p' "$MK_REPO/WORKING-MODEL.md")"
  printf '%s' "$sec" | grep -qF 'Handoff NOT complete' || { echo "§4 marker"; false; }
  printf '%s' "$sec" | grep -qF 'before the final text' || { echo "§4 order"; false; }
}
@test "init offers the code graph with a measured recommendation and builds it with the helper" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qF 'graphify' "$f"
  grep -qF 'memokit-graph.sh" refresh' "$f"
  grep -qF '.graphifyignore' "$f"
}

@test "0.8.1: init offers convert.markitdown only when markitdown is on PATH, else names the install command" {
  f="$MK_REPO/skills/init/SKILL.md"
  line="$(grep -F 'convert.markitdown' "$f" | head -1)"
  for w in 'command -v markitdown' "uv tool install 'markitdown[pdf,docx,pptx,xlsx]'" 'the user runs' '"convert": {"markitdown": true}'; do
    printf '%s' "$line" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
  # Adopt mode asks the same questions.
  grep -F 'questions of §1' "$f" | grep -qF 'markitdown'
}

@test "0.8.1: README documents the markitdown conversion" {
  sec="$(awk '/^## PDF and Office files/{p=1;next} /^## /{p=0} p' "$MK_REPO/README.md")"
  [ -n "$sec" ]
  for w in 'convert.markitdown' "uv tool install 'markitdown[pdf,docx,pptx,xlsx]'" 'images' 'scanned' 'pages' 'pasted'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
  grep -qF '`convert.markitdown`' "$MK_REPO/README.md"
  awk '/^## Türkçe/{p=1} p' "$MK_REPO/README.md" | grep -qF 'markitdown'
}

@test "sweep is gated: description prefix and step 0 first" {
  f="$MK_REPO/skills/sweep/SKILL.md"
  sed -n '/^---$/,/^---$/p' "$f" | grep -qF -e "description: $GATE_DESC" -e "description: \"$GATE_DESC" -e "description: '$GATE_DESC"
  g="$(grep -nF "$GATE_STEP" "$f" | head -n1 | cut -d: -f1)"
  n="$(grep -nE '^1\. ' "$f" | head -n1 | cut -d: -f1)"
  [ -n "$g" ] && [ "$g" -lt "$n" ]
}
@test "sweep asks in section 2 format and deletes literal paths only" {
  f="$MK_REPO/skills/sweep/SKILL.md"
  for s in 'AskUserQuestion' 'WORKING-MODEL.md §2' 'rm -rf <literal absolute path' 'one-way door' \
           'all stale' 'pick' 'its OWN Bash call' 'df -h' 'du -sk' \
           'CLAUDE_PLUGIN_ROOT}/skills/sweep/scripts/memokit-temp.sh'; do
    grep -qF -- "$s" "$f" || { echo "missing: $s"; false; }
  done
  grep -qE '^- Delete the current session' "$f"
  grep -qE '^- Delete anything outside this project' "$f"
  grep -qF 'never `&&`, `;`, pipes, loops, variables' "$f"
}
@test "sweep offers only merged-clean worktrees and branches, never forced" {
  f="$MK_REPO/skills/sweep/SKILL.md"
  for s in 'memokit-temp.sh" worktrees' "git worktree remove '<literal absolute path>'" 'git branch -d <branch>' \
           '`merged-ignored`' 'merged-into' 'refuses' 'default branch' 'outside `.claude/worktrees`' \
           'Only `merged-clean` rows are offered' '`dirty`' '`unmerged`' '`orphan-branch`' '`detached`' '`locked`' \
           '`prunable`' '`manual`' 'git --no-optional-locks worktree list' "git branch --list 'mk/*'"; do
    grep -qF -- "$s" "$f" || { echo "missing: $s"; false; }
  done
  # --force/-f and -D only ever appear as prohibitions in the Never section.
  nv="$(grep -n '^## Never' "$f" | cut -d: -f1)"
  [ -n "$nv" ]
  while IFS=: read -r ln _; do
    [ "$ln" -gt "$nv" ] || { echo "forced form before Never, line $ln"; false; }
  done < <(grep -nE -- '--force|branch -D|`-D`' "$f")
  # The offer lines name merged-clean only.
  grep -E '^[[:space:]]*(- )?\*\*Offered' "$f" | grep -qF 'merged-clean'
  [ "$(grep -E '^[[:space:]]*(- )?\*\*Offered' "$f" | grep -cE 'dirty|unmerged|orphan-branch')" -eq 0 ]
  grep -qE '^- Remove a worktree or branch that is not `merged-clean`' "$f"
  # merged-ignored is never part of the all-rows option; it needs a per-row pick naming the files.
  grep -F '`all merged-clean`' "$f" | grep -qF 'never `merged-ignored`'
  grep -qF 'per-row pick' "$f"
}
sweep_run() {
  run env MEMOKIT_SESSION_ID="$TT_SID" MEMOKIT_TRANSCRIPT_PATH="$TT_TDIR/$TT_SID.jsonl" \
    "$MK_BASH" -c 'cd "$1" && shift && "$@"' x "$PROJ" "$MK_REPO/skills/sweep/scripts/memokit-temp.sh" "$@"
}
@test "memokit-temp.sh list classifies stale/active against a fixture tree" {
  mk_project; mk_temp_tree
  OLD=00000001-aaaa-bbbb-cccc-000000000001; NEW=00000002-aaaa-bbbb-cccc-000000000002
  mk_blob "$TT_SESS/scratchpad/mine" 50
  mk_blob "$TT_PROJ/$OLD/scratchpad/big" 300
  mk_blob "$TT_PROJ/$NEW/scratchpad/f" 20
  mkdir -p "$TT_PROJ/empty/sub"; mk_blob "$TT_PROJ/loose/x" 10
  : > "$TT_TDIR/$OLD.jsonl"; touch -t 202001010000 "$TT_TDIR/$OLD.jsonl"
  : > "$TT_TDIR/$NEW.jsonl"
  sweep_run list
  [ "$status" -eq 0 ]
  echo "$output"
  printf '%s\n' "$output" | head -n1 | grep -Eq "^stale	[0-9]+	[0-9]+ KB	(2019-12-31|2020-01-01)T[0-9:]+Z	$TT_PROJ/$OLD$"
  printf '%s\n' "$output" | grep -q "^active	[0-9]*	[0-9]* KB	.*	$TT_PROJ/$NEW$"
  printf '%s\n' "$output" | grep -q "^active	[0-9]*	[0-9]* KB	.*	$TT_PROJ/loose$"
  ! printf '%s\n' "$output" | grep -q "$TT_SID" || false
  ! printf '%s\n' "$output" | grep -q "empty" || false
  rm -rf "$TROOT" "$PROJ"
}
@test "memokit-temp.sh list hides control characters and marks the row manual" {
  mk_project; mk_temp_tree
  mk_blob "$TT_PROJ/$(printf 'a\nb')/f" 5
  sweep_run list
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 1 ]
  printf '%s\n' "$output" | grep -q "^manual	[0-9]*	[0-9]* KB	.*	$TT_PROJ/a?b$"
  rm -rf "$TROOT" "$PROJ"
}
@test "memokit-temp.sh free prints a size and refuses without config" {
  mk_project; mk_temp_tree
  sweep_run free
  [ "$status" -eq 0 ]; printf '%s' "$output" | grep -Eq '^[0-9]+ MB$|^[0-9.]+ GB$'
  rm -f "$PROJ/.claude/memokit.json"
  sweep_run list
  [ "$status" -eq 2 ]
  rm -rf "$TROOT" "$PROJ"
}
@test "memokit-temp.sh marks names the guard would reject as manual, never stale" {
  mk_project; mk_temp_tree
  mk_blob "$TT_PROJ/a b/f" 5; mk_blob "$TT_PROJ/c[1]/f" 5; mk_blob "$TT_PROJ/ok.d/f" 5
  touch -t 202001010000 "$TT_PROJ/a b" "$TT_PROJ/c[1]" "$TT_PROJ/ok.d"
  sweep_run list
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q "^manual	.*	$TT_PROJ/a b$"
  printf '%s\n' "$output" | grep -qF "$TT_PROJ/c[1]"
  ! printf '%s\n' "$output" | grep '^stale' | grep -qE 'a b|c\[' || false
  rm -rf "$TROOT" "$PROJ"
}
@test "memokit-temp.sh falls back to the newest transcript, from a subdirectory too" {
  mk_project; mk_temp_tree
  FH="$(mktemp -d "${MK_FIXTMP}/mkhome.XXXXXX")"
  slug="$(printf '%s' "$PROJ" | LC_ALL=C tr -c 'A-Za-z0-9' '-')"
  mkdir -p "$FH/projects/$slug" "$PROJ/src/deep" "$TROOT/claude-$TT_UID/$slug"
  A=00000001-aaaa-bbbb-cccc-000000000001; B=00000002-aaaa-bbbb-cccc-000000000002
  : > "$FH/projects/$slug/$A.jsonl"; touch -t 202001010000 "$FH/projects/$slug/$A.jsonl"
  : > "$FH/projects/$slug/$B.jsonl"
  mk_blob "$TROOT/claude-$TT_UID/$slug/$A/f" 30; mk_blob "$TROOT/claude-$TT_UID/$slug/$B/f" 30
  run env -u MEMOKIT_SESSION_ID -u MEMOKIT_TRANSCRIPT_PATH CLAUDE_CONFIG_DIR="$FH" \
    "$MK_BASH" -c 'cd "$1" && "$2" list' x "$PROJ/src/deep" "$MK_REPO/skills/sweep/scripts/memokit-temp.sh"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q "^stale	.*	$TROOT/claude-$TT_UID/$slug/$A$"
  ! printf '%s\n' "$output" | grep -qF "$B" || false
  rm -rf "$TROOT" "$PROJ" "$FH"
}
@test "memokit-temp.sh marks non-ASCII names manual under a UTF-8 locale" {
  loc="$(locale -a 2>/dev/null | grep -iE '\.utf-?8$' | head -n1)"
  [ -n "$loc" ] || skip "no UTF-8 locale installed"
  mk_project; mk_temp_tree
  mk_blob "$TT_PROJ/caf$(printf '\303\251')/f" 5; mk_blob "$TT_PROJ/$(printf '\304\260')x/f" 5
  touch -t 202001010000 "$TT_PROJ/caf$(printf '\303\251')" "$TT_PROJ/$(printf '\304\260')x"
  LC_ALL="$loc" sweep_run list
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^manual')" -eq 2 ]
  ! printf '%s\n' "$output" | grep -q '^stale' || false
  rm -rf "$TROOT" "$PROJ"
}

# --- /memokit:parallel -------------------------------------------------------
PAR_ENTRY="$MK_REPO/skills/parallel/SKILL.md"
PAR="$MK_REPO/core/procedures/code/parallel.md"
TOOLS="$MK_REPO/core/procedures/tools.md"
# tool_cell ROW N -- cell N of the tools.md row ROW (3 Claude Code, 4 Codex, 5 Antigravity, 6 Copilot, 7 Grok Build).
tool_cell() { grep -F -- "| $1 |" "$TOOLS" | awk -F'|' -v n="$2" '{ print $n }'; }
has_all() { local f="$1" s; shift; for s in "$@"; do grep -qF -- "$s" "$f" || { echo "missing: $s"; return 1; }; done; }
@test "parallel: description triggers and stays short" {
  d="$(sed -n '/^---$/,/^---$/p' "$PAR_ENTRY" | grep '^description:')"
  for s in '/parallel' 'paralel' 'toplu ticket' 'epic'; do printf '%s' "$d" | grep -qF -- "$s" || { echo "missing: $s"; false; }; done
  [ "$(wc -l < "$PAR" | tr -d ' ')" -le 155 ] || { echo "too long: $(wc -l < "$PAR")"; false; }
}
@test "parallel: traps and decisions are looked up once per task and named in both briefs" {
  pin "$PAR" '**Traps and decisions in the brief.**' 'once per task' '`<core>/procedures/records.md` (Reading)' \
    "The coder's and the reviewer's brief name the records that fit" '`lookup: <words>, none fits`' \
    "the record's text too when the lane's worktree does not hold the file" 'Both briefs also say: open the named records'
  pin "$PAR" '**Reviewer brief**' "the user's decisions, the records the coder's brief names"
}
@test "parallel: never-list" {
  n="$(grep -nE '^## Never' "$PAR" | cut -d: -f1)"; [ -n "$n" ]
  for re in '^- Proceed on an assumption' '^- Run Tier 2 without the user.s explicit approval' \
            '^- Copy or link untracked or ignored files, or secrets, into a lane worktree' \
            '^- Pass `--force`/`-f` to `git worktree remove` or `-D` to `git branch`' \
            '^- Delete unmerged or uncommitted work' \
            '^- Let a lane write `docs/STATE.md`, `docs/HISTORY.md` or `docs/DECISIONS.md`' \
            '^- Edit code yourself'; do
    l="$(grep -nE -- "$re" "$PAR" | head -n1 | cut -d: -f1)"
    [ -n "$l" ] || { echo "missing: $re"; false; }
    [ "$l" -gt "$n" ] || { echo "not under Never: $re"; false; }
  done
}
@test "parallel: never assume; decision sweep before coding; runtime decisions pause one lane" {
  [[ "$(tool_cell 'ask the user' 3)" == *'`AskUserQuestion`'* ]] || false
  has_all "$PAR" '**ask the user**' 'at most 4 questions' 'WORKING-MODEL.md §2' 'does not start' \
    'NEEDS_DECISION' 'only that lane' 'one question at a time' 'other lanes keep running' \
    '**load a deferred tool** for **send a follow-up** and **wait for a background job**' 'project `language`' \
    'process every pending event' 'then ask'
  [[ "$(tool_cell 'load a deferred tool' 3)" == *'select:SendMessage,Monitor'* ]] || false
  lacks "$(cat "$PAR")" 'notify the phone'
  lacks "$(cat "$PAR")" 'send the push'
}
@test "parallel: Tier 2 only after the explicit question; gates.md precondition" {
  has_all "$PAR" 'Tier-2 gates next, or more work first?' '.claude/memokit/gates.md' 'Tier-1 command' \
    'ask the user once' 'never guess' 'gates.md missing' 'Tier 1 green — gate-pending' '/memokit:triage'
  g="$(line_of "$PAR" '.claude/memokit/gates.md')"; c="$(line_of "$PAR" 'Dispatch the coder')"
  [ -n "$g" ] && [ -n "$c" ] && [ "$g" -lt "$c" ] || { echo "gates.md check must come before coder dispatch"; false; }
}
@test "parallel: worktree and branch commands, cleanup verified, no force anywhere but the Never list" {
  has_all "$PAR" 'git worktree add .claude/worktrees/mk-<run>-<lane> -b mk/<run>/<lane> <integration>' \
    'git worktree remove .claude/worktrees/mk-<run>-<lane>' 'git branch -d mk/<run>/<lane>' \
    'git worktree list' "git branch --list 'mk/*'" 'git merge --no-ff --no-edit mk/<run>/<lane>' 'completion order'
  n="$(grep -nE '^## Never' "$PAR" | cut -d: -f1)"
  grep -nE -- '--force|branch -D|remove -f|-d -f|--no-verify|reset --hard|clean -f' "$PAR" | while IFS=: read -r l _; do
    [ "$l" -gt "$n" ] || { echo "forced/destructive form outside Never at line $l"; exit 1; }
  done
}
@test "parallel: no untracked files or secrets in worktrees; overlays go in as text" {
  has_all "$PAR" 'paste their text into the brief' 'no `.env`' 'Tier 1 must run without secrets'
}
@test "parallel: ledger, states, compact reports, resume" {
  has_all "$PAR" '.claude/memokit/runs/<run-id>/ledger.md' \
    '`planned` → `decided` → `running` ⇄ `needs-decision` → `in-review` → `approved` → `merging` → `merged` (gate-pending) → `done`' \
    'git check-ignore -q .claude/memokit/runs/x' 'report file' 'resume' '/memokit:handoff'
}
@test "parallel: reviewer model by risk, ESCALATE, Opus batch review" {
  for a in coder reviewer analyst; do [[ "$(tool_cell 'dispatch a subagent' 3)" == *"\`memokit:$a\`"* ]] || { echo "$a"; false; }; done
  has_all "$PAR" 'Dispatch the analyst' 'touches:' 'depends_on:' 'risk:' 'questions:' 'Dispatch the reviewer' \
    '`model`' 'review.model' 'whole-batch review' 'batch base'
}
@test "parallel: the reviewer role's model for second reviewer, re-run and batch; Fable only after the user approves" {
  has_all "$PAR" "the reviewer role's model" "(the reviewer's row, whoever reviewed" "re-run with the reviewer role's model" 'whoever reviews' \
    'ESCALATE: fable' 'asks the user' 'do not escalate' 'which model shall look again'
  run grep -F '`opus` for every review' "$PAR"; [ "$status" -ne 0 ]
  grep -qF 'with `model: fable` and "do not escalate" in the brief' "$PAR"
  grep -F 'Batch review' "$PAR" | grep -qF 'follows the Fable rule of step 5'
  ! grep -qF '`sonnet` for `normal`' "$PAR" || { echo 'sonnet for normal back'; false; }
  ! grep -qF 'ESCALATE: opus' "$PAR" || { echo 'opus escalation back'; false; }
}
@test "parallel: rolling slots, solo lanes, merge queue, follow-ups, usage report" {
  has_all "$PAR" 'parallel.maxCoders' 'maxReviewers' 'Rolling slots' 'solo' 'CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS' '**subagents at once**' \
    'resolution slice' 'merged areas' 'Follow-up' 'parent' 'wall time' 'token' 'never squash'
}
@test "init: ignores the run dir and lane worktrees idempotently; scaffolds the analyst and gates skeletons" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" '.claude/memokit/runs/' '.claude/worktrees/' '.claude/memokit/analyst.md' '.claude/memokit/gates.md'
  lines="$(grep -E '^[[:space:]]*git check-ignore -q (\.claude/(memokit/runs|worktrees)|\.memokit/runs)/' "$f" | sed 's/^[[:space:]]*//')"
  [ "$(printf '%s\n' "$lines" | grep -c .)" -eq 3 ] || { echo "want 3 ignore lines: $lines"; false; }
  printf '%s\n' "$lines" | while IFS= read -r l; do grep -qF -- "$l" "$PAR" || { echo "parallel lacks: $l"; exit 1; }; done
  mk_project none; printf '/tmp/' > "$PROJ/.gitignore"
  for i in 1 2; do printf '%s\n' "$lines" | while IFS= read -r l; do (cd "$PROJ" && bash -c "$l") || exit 1; done; done
  [ "$(grep -cxF '.claude/memokit/runs/' "$PROJ/.gitignore")" -eq 1 ]
  [ "$(grep -cxF '.claude/worktrees/' "$PROJ/.gitignore")" -eq 1 ]
  [ "$(grep -cxF '.memokit/runs/' "$PROJ/.gitignore")" -eq 1 ]
  grep -qxF '/tmp/' "$PROJ/.gitignore"
  git -C "$PROJ" check-ignore -q .claude/memokit/runs/r1/ledger.md
}
@test "parallel: ignore lines + pathspec commit keep the main checkout clean after a lane worktree is added (1a, 10)" {
  mk_project none
  lines="$(grep -E '^[[:space:]]*git check-ignore -q (\.claude/(memokit/runs|worktrees)|\.memokit/runs)/' "$PAR" | sed 's/^[[:space:]]*//')"
  commit="$(grep -E '^[[:space:]]*git add -- \.gitignore && git commit -m .* -- \.gitignore$' "$PAR" | head -n1 | sed 's/^[[:space:]]*//')"
  [ -n "$lines" ] && [ -n "$commit" ] || { echo "ignore lines or pathspec commit missing"; false; }
  echo dirty > "$PROJ/src/user.txt"
  printf '%s\n' "$lines" | while IFS= read -r l; do (cd "$PROJ" && bash -c "$l") || exit 1; done
  (cd "$PROJ" && git -c user.email=t@t -c user.name=t -c commit.gpgsign=false add -- .gitignore && git -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm x -- .gitignore)
  git -C "$PROJ" show --name-only --format= HEAD | grep -qx '.gitignore'
  lacks "$(git -C "$PROJ" show --name-only --format= HEAD)" 'src/user.txt'
  rm "$PROJ/src/user.txt"
  git -C "$PROJ" worktree add -q "$PROJ/.claude/worktrees/mk-r1-l1" -b mk/r1/l1 HEAD
  [ -z "$(git -C "$PROJ" status --porcelain --untracked-files=all)" ] || { git -C "$PROJ" status --porcelain; false; }
  git -C "$PROJ" worktree remove "$PROJ/.claude/worktrees/mk-r1-l1"; git -C "$PROJ" branch -d mk/r1/l1
}
@test "parallel: dirty start, baseline, pathspec commits (1b, 10)" {
  has_all "$PAR" 'porcelain baseline' 'git status --porcelain --untracked-files=all' 'against the baseline' \
    'never stash, discard or commit the user' 'pathspec' '-- <file>'
}
@test "parallel: reviewer brief and coder brief carry the root, ids, texts and report file (2, 3, 14)" {
  has_all "$PAR" 'Reviewer brief' 'main project root' 'lane id and task id' 'the gates text' \
    '<lane>-<task>-<role>-r<n>.md' 'returned verbatim' "the reviewer's report file" "report's file list"
}
@test "parallel: resolution slices are measured on diff HEAD with conflict-marker checks (4, 11)" {
  has_all "$PAR" 'git -C <wt> diff HEAD' 'git -C <wt> grep --cached' \
    "the lane's own files" 'freeze the merge queue' 'until the resolution slice is merged green'
}
@test "parallel: gates.md precondition and the gates.md missing path (5)" {
  has_all "$PAR" 'a non-empty, non-comment line under `## Tier 1`' 'resend the gates text' \
    'never `git add -f`' 'truly absent'
}
@test "parallel: briefs on disk, resume first, merging step, re-read after compaction (6, 16)" {
  has_all "$PAR" '.memokit/runs/<run-id>/<lane>-<task>-brief.md' 'merge queue' 'merge-start' 'merge-end' \
    're-read this skill and the ledger' 'MERGE_HEAD' 'new lane start'
  r="$(line_of "$PAR" '**Resume first.**')"; t="$(line_of "$PAR" 'Task source:')"
  [ -n "$r" ] && [ -n "$t" ] && [ "$r" -lt "$t" ] || { echo "Resume first must precede the task source"; false; }
}
@test "parallel: Tier 2 mechanics (7, 15)" {
  [[ "$(tool_cell 'wait for a background job' 3)" == *'`Monitor`'* ]] || false
  has_all "$PAR" 'timeout: 600000' '**wait for a background job**' 'never two at once' 'in one pass' \
    'all Tier-2 gates again or only the red ones' '<batch base>..HEAD'
}
@test "parallel: solo lanes drain the running lanes; ready lanes start in plan order (8)" {
  has_all "$PAR" 'next lane in plan order is solo' 'drain to `merged`' 'count as running' 'in plan order'
}
@test "parallel: marker check is a grep over the conflicted files, immune to whitespace rules; fails into a fix round (N1, N4, polish 2)" {
  rec='git -C <wt> diff --name-only --diff-filter=U'
  has_all "$PAR" "$rec" 'with the marker list' 'do not commit' 'before any coder runs'
  cmd="$(grep -oE "git -C <wt> grep --cached -nE '[^']*' -- <conflicted files>" "$PAR" | head -n1)"
  [ -n "$cmd" ] || { echo "no marker grep"; false; }
  run grep -F -- '--cached --name-only --diff-filter=U' "$PAR"; [ "$status" -ne 0 ]
  run grep -E -- 'diff --cached --check`? must pass' "$PAR"; [ "$status" -ne 0 ]
  mk_project none; G="git -c user.email=t@t -c user.name=t"
  printf 'a\nkeep\n' > "$PROJ/f.md"; printf '*.md whitespace=trailing-space\n' > "$PROJ/.gitattributes"
  (cd "$PROJ" && $G add f.md .gitattributes && $G commit -qm a && git checkout -qb lane \
    && printf 'lane side  \nkeep\n' > f.md && $G commit -qam lane && git checkout -q - \
    && printf 'main side  \nkeep\n' > f.md && $G commit -qam main)
  W="$PROJ/.claude/worktrees/fix"; $G -C "$PROJ" worktree add -q "$W" -b fix HEAD
  run $G -C "$W" merge --no-commit --no-ff lane; [ "$status" -ne 0 ]
  r="${rec//<wt>/$W}"; files="$(bash -c "$r")"; [ "$files" = "f.md" ] || { echo "conflicted: $files"; false; }
  c="${cmd//<wt>/$W}"; c="${c//<conflicted files>/$files}"
  git -C "$W" add -A; run bash -c "$c"; [ "$status" -eq 0 ] || { echo "markers not caught"; false; }
  printf 'resolved\n=======\nkeep\n' > "$W/f.md"; git -C "$W" add -A
  run bash -c "$c"; [ "$status" -eq 0 ] || { echo "lone separator not caught"; false; }
  printf 'resolved\n||||||| merged common ancestors\nkeep\n' > "$W/f.md"; git -C "$W" add -A
  run bash -c "$c"; [ "$status" -eq 0 ] || { echo "diff3 base marker not caught"; false; }
  printf 'resolved hard break  \nkeep\n' > "$W/f.md"; git -C "$W" add -A
  run git -C "$W" -c core.whitespace=-trailing-space,-space-before-tab,-blank-at-eof diff --cached --check
  [ "$status" -ne 0 ] || { echo "fixture: .gitattributes whitespace rule not active"; false; }
  run bash -c "$c"; [ "$status" -eq 1 ] || { echo "clean resolution flagged ($status): $output"; false; }
  [ -z "$output" ]
}
@test "parallel: baseline absorbs run artefacts and accepted untracked files (N2, N5, N6)" {
  has_all "$PAR" 'append those entries to the ledger baseline' 'DONE checks then ignore them' \
    'lists nothing beyond the baseline' '.claude/settings.local.json' 'accept them into the baseline' \
    'modified tracked files still block the start' 'Start a gate expected to exceed 10 min in the background (**run a script**)' "analyst's or a coder's \`gates.md missing\`"
  [[ "$(tool_cell 'run a script' 3)" == *'`run_in_background: true`'* ]] || false
}

@test "handoff carries an active parallel run: ledger, lanes, clean stop, no removal, no Tier 2" {
  f="$HAN"
  grep -qF '.claude/memokit/runs/*/ledger.md' "$f"
  grep -qF 'run id' "$f"
  grep -qF 'wait for the agents that are running' "$f"; grep -qF 'run no queued merge' "$f"
  grep -qF 'never remove a worktree or branch' "$f"
  grep -qF 'never run Tier 2' "$f"
  grep -qF 'before the STATE commit' "$f"
}
@test "resume continues an active parallel run from its ledger via /memokit:parallel" {
  f="$RESP"
  grep -qF '.claude/memokit/runs/*/ledger.md' "$f"
  grep -qF '/memokit:parallel' "$f"
  grep -qF 'Resume first' "$f"
}
@test "polish: handoff keeps the ledger local and names the resume step; parallel step 2 routes gates.md missing" {
  f="$HAN"
  grep -qF 'The ledger is git-ignored and local: leave it on disk, never `git add -f` it' "$f"
  grep -qF '"Resume run <id> with /memokit:parallel"' "$f"
  for s in handoff resume; do grep -F 'runs/*/ledger.md' "$MK_REPO/core/procedures/code/$s.md" | grep -qF '`status: active`' || { echo "$s"; false; }; done
  grep -E '^2\. \*\*Analysis\.\*\*' "$PAR" | grep -qF 'follows the `gates.md missing` rule of step 5'
}
@test "polish: sweep lists branch rows merged into default separately, outside the all-merged-clean offer" {
  f="$MK_REPO/skills/sweep/SKILL.md"
  grep -qF '**Delete from the default branch**' "$f"
  grep -F '**Delete from the default branch**' "$f" | grep -qF 'git refuses `git branch -d`'
  grep -E '^[[:space:]]*(- )?\*\*Offered' "$f" | grep -qF 'except branch rows merged into `default`'
  grep -F '`all merged-clean`' "$f" | grep -qF 'nor branch rows merged into `default`'
  grep -qF 'a `merged-clean` branch row merged into `head`: `git branch -d <branch>`' "$f"
  grep -qF '`/memokit:sweep worktrees` runs only this part' "$f"
}

# --- 0.6.0 final review -----------------------------------------------------
@test "final I3: new files enter the DONE check and the review diff through intent-to-add" {
  has_all "$PAR" 'git -C <wt> add -N -- .' 'git -C <wt> status --short --untracked-files=all' 'intent-to-add'
  run grep -F '(new files included)' "$PAR"; [ "$status" -ne 0 ]
  d="$(line_of "$PAR" '`DONE` (`Tier 1 green')"; a="$(line_of "$PAR" 'git -C <wt> add -N -- .')"
  [ -n "$a" ] && [ -n "$d" ] && [ "$a" -le "$d" ] || { echo "add -N must come with the DONE check"; false; }
  grep -F '**Reviewer brief**' "$PAR" | grep -qF 'intent-to-add'
  # Fixture: a new file is missing from diff HEAD --stat until add -N; nothing is committed.
  mk_project none; G="git -c user.email=t@t -c user.name=t"
  printf 'n\n' > "$PROJ/src/new.txt"
  h0="$(git -C "$PROJ" rev-parse HEAD)"
  lacks "$(git -C "$PROJ" diff HEAD --stat)" 'src/new.txt'
  cmd="$(grep -oF 'git -C <wt> add -N -- .' "$PAR" | head -n1)"; cmd="${cmd//<wt>/$PROJ}"
  bash -c "$cmd"
  git -C "$PROJ" diff HEAD --stat | grep -qF 'src/new.txt'
  git -C "$PROJ" status --short --untracked-files=all | grep -qF 'src/new.txt'
  [ "$(git -C "$PROJ" rev-parse HEAD)" = "$h0" ]
  # The approval commit (add -A) carries the file's content.
  git -C "$PROJ" add -A; $G -C "$PROJ" commit -qm lane
  [ "$(git -C "$PROJ" show HEAD:src/new.txt)" = n ]
}
@test "final I4: upgrade note in CHANGELOG 0.6.0 and README; resume proposes moving coder.md test commands" {
  sec="$(awk '/^## 0\.6\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF 'Upgrading from 0.5.x'
  for s in '.claude/memokit/gates.md' '`## Tier 1`' '`## Tier 2`' '`coder.md`' 'BLOCKED' 'scaffold' 'without overwriting' \
           '.claude/memokit/runs/' '.claude/worktrees/'; do
    printf '%s' "$sec" | grep -qF -- "$s" || { echo "CHANGELOG missing: $s"; false; }
  done
  grep -q '^## Upgrading from 0.5.x' "$MK_REPO/README.md"
  up="$(awk '/^## Upgrading from 0\.5\.x/{p=1;next} /^## /{p=0} p' "$MK_REPO/README.md")"
  for s in '.claude/memokit/gates.md' '`## Tier 1`' '`## Tier 2`' '`coder.md`' 'without overwriting' '.claude/memokit/runs/' '.claude/worktrees/'; do
    printf '%s' "$up" | grep -qF -- "$s" || { echo "README missing: $s"; false; }
  done
  f="$RESP"
  grep -F '.claude/memokit/gates.md' "$f" | grep -F '.claude/memokit/coder.md' | grep -qF 'ask the user once'
}
@test "final M1: the coder overlay skeleton sends test commands to gates.md" {
  head -n1 "$MK_REPO/skills/init/templates/coder.md" | grep -qF 'Project stack and project-only rules (test commands: gates.md)'
}
@test "final M3/M4: resume after merge-end; a run ended early is status: stopped and no longer resumed" {
  has_all "$PAR" 'with its merge-end line' 'clean up idempotently' 'status: stopped'
  grep -F 'status: stopped' "$PAR" | grep -qF '/memokit:sweep worktrees'
  for s in handoff resume; do grep -qF '`status: stopped`' "$MK_REPO/core/procedures/code/$s.md" || { echo "$s"; false; }; done
}
@test "final I1: sweep lists active-run lanes, never offers them" {
  f="$MK_REPO/skills/sweep/SKILL.md"
  grep -qF -- '- `active-run`:' "$f"
  grep -F -- '- `active-run`:' "$f" | grep -qF '/memokit:resume'
  grep -F -- '- `active-run`:' "$f" | grep -qF 'Never offered'
  grep -qF 'every other worktree of the repository' "$f"
}
@test "final M10/M11: STATE.md committed when the run closes; merges take --no-edit" {
  grep -E '^10\. \*\*Report\.\*\*' "$PAR" | grep -F 'docs/STATE.md' | grep -qF -- '-- docs/STATE.md'
  has_all "$PAR" 'git merge --no-ff --no-edit mk/<run>/<lane>'
}
@test "final M7: agents keep a named report file and return a short status/verdict" {
  for a in coder reviewer; do
    grep -qF 'If your brief names a report file, write the full report there and return only' "$MK_REPO/agents/$a.md" || { echo "$a"; false; }
  done
  grep -qF 'reviewers their `Overlay read:` line and their verdict line' "$PAR"
}
@test "init adopt: routing on aiSetup, inventory, remove and drop-hook named" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'aiSetup' '$INIT inventory' '$INIT remove "$ROOT"' '--drop-hook' 'Adopt mode'
}
@test "init adopt: AGENTS.md never edited, imported with an override section" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" '@AGENTS.md' 'never edit it (root or nested)' 'override'
}
@test "init adopt: other tools stay byte-identical; copies name their source" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'byte-identical' '(source: '
}
@test "init adopt: no keep option for conflicts; cancel leaves nothing written" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'cancel' 'no keep option'
}
@test "init adopt: one commit with the adopt message, verify kept paths first" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'chore(ai): adopt existing AI setup into memokit' 'git status --porcelain'
}
@test "init adopt: an unreadable source or link is named to the user, never edited" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'is unreadable' 'a broken or unreadable link' 'fix its permissions' 'adopt without it' '"kept in place: unreadable, not adopted"' 'never edited or removed' 'skips memokit'"'"'s CLAUDE.md edit'
}
@test "init adopt: the clean-tree check and an unreadable source name what to fix" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'A tracked file that cannot be read also shows up there, so file permissions may be the cause' \
    'fix its permissions (for a broken link: restore the target or remove the link)'
  holds "$(grep '^- Other-tool sources' "$f")" 'Windsurf, Devin, Cline'
}
@test "init adopt: scoped rules go to .claude/rules with paths" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" '.claude/rules/' 'paths:'
}
@test "init adopt: legacy order - remove-legacy before settings --drop-hook in the write step" {
  f="$MK_REPO/skills/init/SKILL.md"
  a="$(line_of "$f" '`$INIT remove-legacy "$ROOT"` now, before any `settings`')"; d="$(line_of "$f" '`$INIT settings "$ROOT"` with one `--drop-hook')"
  [ -n "$a" ] && [ -n "$d" ] && [ "$a" -lt "$d" ]
}
@test "init adopt: legacy routing keyed on inventory .legacy != null; inventoryError and wrapper note" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'inventoryError:true' 'read the `command` itself'
  has_all "$f" '`unreadableDirs` non-empty' 'would be missed' 'kept in place: not scanned (unreadable directory)' 'closing summary as not scanned' 'could not list or enter'
  l="$(line_of "$MK_REPO/skills/init/SKILL.md" '3. With legacy hooks (`inventory .legacy != null`): `$INIT remove-legacy')"; [ -n "$l" ]
  l="$(line_of "$MK_REPO/skills/init/SKILL.md" '### When memokit legacy hooks are present (`inventory .legacy != null`)')"; [ -n "$l" ]
}
@test "init adopt: final-review wording (legacy edit order, ignored settings, prompt hooks, link mechanics)" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'happen after 7.3' 'stop and report, write nothing more' 'settingsIgnored' 'drop it yourself; not revertable' \
    "pass the hook's full \`command\` as the substring" 'dropped N hook entries' 'command: null' 'remove it by hand' \
    '$INIT remove "$ROOT" CLAUDE.md' 'except the AGENTS.md override line' 'hooks alone can make `aiSetup` true' 'knowledge-health is run, not removed'
  ! grep -qF 'ask whether to remove those copies' "$f"
}
@test "init: plugin registration in shared settings.json is a Team opt-in" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" 'Team — always ask' 'Recommend **no**' 'not pinned to a version' 'Only if the user said yes to Team: `$INIT settings "$ROOT"`' 'The `--drop-*` forms never register the plugin' 'Artifact, Team)'
}
@test "0.7.1: init proposes a docs-site exclusion for docsSite, written only on approval" {
  l="$(grep -F '`docsSite` non-null' "$MK_REPO/skills/init/SKILL.md")"
  for w in 'exclude_docs:' 'srcExclude' 'exclude_patterns' 'docs/_config.yml' 'only if the user approves'; do printf '%s' "$l" | grep -qF "$w" || { echo "$w"; false; }; done
}
@test "0.7.1 review: docs-site exclusion paths are relative to docs/ and verified by a build" {
  l="$(grep -F '`docsSite` non-null' "$MK_REPO/skills/init/SKILL.md")"
  for w in 'relative to `docs/`' 'keep all default patterns' 'build the site'; do printf '%s' "$l" | grep -qF "$w" || { echo "$w"; false; }; done
  grep -F 'lists only personal files' "$MK_REPO/skills/init/SKILL.md" | grep -qF '`unknown`'
}
@test "0.8.1: resume proposes /memokit:parallel for two or more tasks, talk-first first, no analyst" {
  f="$RESP"
  has_all "$f" '/memokit:parallel' 'two or more' '`parallel.auto` is accepted and ignored' 'does not dispatch an analyst' '`parallel.maxCoders`'
  run grep -E 'or one at a time|parallel\.auto: true' "$f"; [ "$status" -ne 0 ]
  s="$(sed -n '/^2\. /,/^3\. /p' "$f")"
  printf '%s' "$s" | grep -qF 'TALK FIRST'
  [ "$(printf '%s\n' "$s" | grep -n 'TALK FIRST' | head -1 | cut -d: -f1)" -lt "$(printf '%s\n' "$s" | grep -n 'two or more' | head -1 | cut -d: -f1)" ]
  grep -F '6. **Confirm' "$f" | grep -qF '/memokit:parallel'
}
@test "0.8.1: parallel records ready/started/merged times, a Measurements block, and the single-lane sentence" {
  has_all "$PAR" '`ready at`' '`started at`' '`merged at`' '`## Measurements`' 'maxCoders recommendation:' 'decision bandwidth' 'weekly quota' 'continue as a single lane'
  grep -F '## Measurements' "$PAR" | grep -qF 'docs/STATE.md'
}
@test "0.8.1 fix: resume proposal follows the active-run paragraph; conditions, auto timing" {
  f="$RESP"
  a="$(grep -n '\*\*Active parallel run' "$f" | head -1 | cut -d: -f1)"; p="$(grep -n '\*\*Parallel start' "$f" | head -1 | cut -d: -f1)"
  [ "$a" -lt "$p" ]
  l="$(grep -F '**Parallel start' "$f")"
  for w in 'no run is active' 'maxCoders' 'talk-first' 'the announcement and the start happen at step 6' 'steps 3–5' 'replaces step 7'; do printf '%s' "$l" | grep -qF -- "$w" || { echo "$w"; false; }; done
}
@test "0.8.1 fix: ledger stamps are defined by event; Measurements has a template" {
  has_all "$PAR" 'the task reached `decided` and every task it depends on is merged' "the lane's first \`running\`" 'the `merged` state' 'ISO-8601 local time to the minute' '`lane | slot wait | wall time`' 'total: <first started → last merged>' 'maxCoders recommendation: keep|raise|lower N' 'replace the block, never append' '30 minutes'
}
@test "handoff pre-check: live background work is listed first; agents waited for, never stopped; long-running shells stopped (0.8.1, 0.11.0)" {
  f="$HAN"
  p="$(grep -n 'Live background work' "$f" | head -n1 | cut -d: -f1)"
  c="$(grep -n 'Collect what changed' "$f" | head -n1 | cut -d: -f1)"
  [ -n "$p" ] && [ -n "$c" ] && [ "$p" -lt "$c" ] || { echo "pre-check not before collect"; false; }
  grep -nE '^1\. \*\*Live background work' "$f"
  grep -qE '^2\. \*\*Collect what changed' "$f"
  grep -qF 'never stopped' "$f"
  grep -qF '**stop a background job**' "$f"
  [[ "$(tool_cell 'load a deferred tool' 3)" == *'select:TaskStop'* ]] || false
  [[ "$(tool_cell 'stop a background job' 3)" == *'`TaskStop`'* ]] || false
  grep -qF "kept running at user's request" "$f"
  grep -qF 'ask the user once' "$f"
  grep -qF "STATE lists it as \`kept running at user's request:" "$f"
  run grep -F 'finish or stop cleanly' "$f"; [ "$status" -ne 0 ]
  grep -qF 'finish or stop cleanly' "$PAR"
  grep -E '^12\. ' "$PAR" | grep -qF 'finish or stop cleanly'
  grep -qF 'folded into STATE' "$f"
  grep -qF 'restart next session' "$f"
  grep -qF '30 minutes' "$f"
  grep -qF 'NEEDS_DECISION' "$f"; grep -qF 'BLOCKED' "$f"
  grep -qF 'TALK FIRST' "$f"
  grep -qF '**list running jobs**' "$f"
  [[ "$(tool_cell 'list running jobs' 3)" == *'task notifications are the primary source'*'`ListAgents` is optional'* ]] || false
  [[ "$(tool_cell 'list running jobs' 3)" == *'`run_in_background`'*'task list'* ]] || false
  grep -qF 'live background agents or shells left?' "$f"
}

# --- 0.8.1 Part B (goals 5-7): findings model in /memokit:parallel -----------
@test "parallel: validating state sits between in-review and approved and counts as running" {
  has_all "$PAR" '`validating`' 'between `in-review` and `approved`' 'counts as running'
}
@test "parallel: the findings validator runs on every review report; invalid is REJECT: malformed review, one re-run" {
  has_all "$PAR" 'bash "<core>/bin/memokit-findings.sh" validate <report file>' \
    'REJECT: malformed review' 'once'
}
@test "parallel: needs_validation items are measured by the orchestrator or an instrumentation slice before the merge queue" {
  has_all "$PAR" 'needs_validation' 'read-only command' 'instrumentation slice' 'every item is measured' \
    'reopens the lane with a fix slice' 'closes it' 'explicitly defers' 'ledger and `docs/STATE.md`'
}
@test "parallel: review.validate dispatches a second reviewer that only tries to refute" {
  has_all "$PAR" 'review.validate' '`high`' '`always`' '`never`' 'second reviewer' 'only the findings JSON and the diff' \
    'try to refute each finding; you did not hunt them' 'verdict per finding id' 'marks `rejected` are dropped' \
    'without a coder round' 'ESCALATE` is unaffected'
  grep -F 'try to refute each finding' "$PAR" | grep -qF 'do not escalate'
}

@test "parallel (fix r1): APPROVE with open needs_validation goes to validating first" {
  has_all "$PAR" '`APPROVE` with open `needs_validation` items → state `validating` first' \
    'only when every item is measured or user-deferred'
}
@test "parallel (fix r1): second reviewer leaves only surviving findings for the fix round" {
  has_all "$PAR" '<lane>-<task>-surviving-r<n>.json' 'surviving findings only' 'original report path as context only' \
    'returns as `needs_validation` goes to that measurement path, not the fix round'
}
@test "parallel (fix r1): malformed-review re-run, round counting, call problems" {
  has_all "$PAR" 'dispatch a new reviewer with the same brief plus the validator'"'"'s error message' \
    'counts as a review round in the ledger' 'the lane stays `in-review`' 'Exit 2, a missing `jq` or an unreadable report file is a call problem'
}
@test "parallel (fix r1): closing rules, instrumentation review, deferral counts as running" {
  has_all "$PAR" '`rejected` closes it (that item)' 'no fix slice is pending, the lane goes to `approved`' \
    'reviewed like any slice' 'waits only on a user deferral counts as running, like `needs-decision`'
}
@test "parallel (fix r1): second reviewer slot, report file, ledger, order" {
  has_all "$PAR" 'uses a `maxReviewers` slot' '<lane>-<task>-reviewer2-r<n>.md' 'Log its dispatch and each id'"'"'s verdict in the ledger' \
    'second-reviewer refutation, then the fix round, then measure the remaining items on the final review'
}
@test "0.9.0: handoff keeps docs/BACKLOG.md: collect, table, verify, created on first need" {
  f="$HAN"
  c="$(sed -n '/^2\. \*\*Collect/,/^3\. /p' "$f")"; t="$(sed -n '/^4\. \*\*PRINT/,/^5\. /p' "$f")"
  v="$(sed -n '/^10\. \*\*VERIFY/,/^11\. /p' "$f")"; d="$(sed -n '/^6\. \*\*Durable/,/^7\. /p' "$f")"
  printf '%s' "$c" | grep -qF 'docs/BACKLOG.md' || { echo collect; false; }
  printf '%s' "$t" | grep -qF 'docs/BACKLOG.md' || { echo table; false; }
  printf '%s' "$t" | grep -qF 'added/closed' || { echo closed; false; }
  printf '%s' "$v" | grep -qF 'Every deferred item has a backlog row' || { echo verify; false; }
  printf '%s' "$d" | grep -F 'docs/BACKLOG.md' | grep -qF 'first need' || { echo create; false; }
  printf '%s' "$v" | grep -qF 'count them, do not recall' || { echo count; false; }
  printf '%s' "$t" | grep -qF 'answered by its trigger, not stamped' || { echo nostamp; false; }
}
@test "0.17.2: handoff step 4 prints a four-column table with every item kind and the stamp" {
  t="$(sed -n '/^4\. \*\*PRINT/,/^5\. /p' "$HAN")"
  for s in '| # | Work item | Next session can start without asking? | Written where |' '|---|---|---|---|' \
    'in the reply, before trimming and committing' 'One row per handed-over item' \
    'unfinished work' 'uncommitted changes' 'pending subagent results' 'pending council syntheses' \
    'unwritten decisions from step 2' 'rows added/closed this session' 'A row is NO when' 'Stamp every NO row' \
    'would have to ask' 'an option is unchosen' 'the user did not approve its cost/time' \
    'TALK FIRST, NO CODE' 'ÖNCE KONUŞ, KOD YAZMA' 'with costs and your recommendation' 'docs/HISTORY.md' \
    'referenced from STATE' 'With nothing to hand over, one row says so'; do
    printf '%s' "$t" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
  run grep -F -e 'Unambiguous?' -e 'Missing decision' -e 'all clear' "$HAN"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
@test "0.17.2: the final text begins with the handoff table; no self-reported table question" {
  l="$(grep -F '**Order of the final turn.**' "$HAN")"
  a='write the final text: it begins with the handoff table of step 4, updated (copied there again)'
  [[ "$l" == *"$a"*'then the summary of the outputs'*'the closing summary'*'the closing sentence below as the very last line of the reply. Nothing follows it.'* ]] || { echo "$l"; false; }
  run grep -F 'Table printed' "$HAN"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  q="$(sed -n '/^10\. \*\*VERIFY/,/^11\. /p' "$HAN" | grep -F 'answer YES/NO for each')"
  [ -n "$q" ]
  # one question per line: none may ask whether the table was printed
  bad="$(printf '%s\n' "$q" | tr '?' '\n' | grep -i 'table' | grep -i 'printed' || true)"
  [ -z "$bad" ] || { echo "self-reported: $bad"; false; }
}
@test "0.9.0: resume routes discovery/design/tech-decision to /memokit:discover and mentions backlog rows" {
  f="$RESP"
  s2="$(sed -n '/^2\. \*\*Pick/,/^3\. /p' "$f")"; s6="$(sed -n '/^6\. \*\*Confirm/,/^7\. /p' "$f")"
  has_all "$f" '`discovery`' '`design`' '`tech-decision`'
  printf '%s' "$s2" | grep -F '`tech-decision`' | grep -qF '/memokit:discover' || { echo route; false; }
  printf '%s' "$s2" | grep -qF 'means "do not code", not "stop"' || { echo stamp; false; }
  printf '%s' "$s2" | grep -qF 'No other STATE gets this routing' || { echo scope; false; }
  printf '%s' "$s6" | grep -qF 'docs/BACKLOG.md' || { echo backlog; false; }
  printf '%s' "$s6" | grep -qF "the rows that touch the next step's area or whose trigger, a date or an event, has come" || { echo trigger; false; }
}
@test "0.9.0 init new-project: asks only name, tag, language and what will be made, then offers discovery" {
  f="$MK_REPO/skills/init/SKILL.md"
  sec="$(awk '/^## 1\. New project/{p=1;next} /^### Questions asked/{p=0} p' "$f")"
  [ -n "$sec" ]
  for s in 'Ask only these four' 'Project name' 'Language:' 'What will be made? (one sentence)' '`/memokit:discover`'; do
    printf '%s' "$sec" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
  for s in 'Guarded dirs' 'Code graph' 'Team —'; do
    ! printf '%s' "$sec" | grep -qF -- "$s" || { echo "must not be asked here: $s"; false; }
  done
}
@test "0.9.0 init: skip rule names its measurement, start/skip recommendation and the STATE note" {
  f="$MK_REPO/skills/init/SKILL.md"
  for s in 'Recommend **start** for an empty or near-empty repo' 'recommend **skip** when the repo already has source files' \
           '`git ls-files --cached --others --exclude-standard`, minus `docs/`' 'discovery skipped (user, <date>)' 'active phase `coding`' \
           '`$INIT scaffold "$ROOT" <lang>` (without `new-project`)'; do
    grep -qF -- "$s" "$f" || { echo "missing: $s"; false; }
  done
  grep -qF 'add them to the same message (answered only if the user skips)' "$f"
  grep -qF 'ask them in the next message' "$f"
  ! grep -qF 'they are asked in this same message as today' "$f" || { echo 'old wording back'; false; }
}
@test "0.9.0 init new-project: new-project scaffold, guardedDirs src/tests revised by discover, Artifact denied by default" {
  f="$MK_REPO/skills/init/SKILL.md"
  for s in '$INIT scaffold "$ROOT" <lang> new-project' '"guardedDirs": ["src","tests"]' 'an empty list is invalid' \
           '`/memokit:discover` revises the guarded dirs' 'Artifact is denied by default' '$INIT deny-tools "$ROOT" Artifact' \
           'ask for a new session before `/memokit:discover`'; do
    grep -qF -- "$s" "$f" || { echo "missing: $s"; false; }
  done
}
@test "0.9.0 init: the moved questions sit under a heading naming /memokit:discover and keep every question" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qF '### Questions asked at the end of the tech decision (by /memokit:discover)' "$f"
  grep -qF '— or here when discovery is skipped' "$f"
  grep -qF 'as in §2 skip path step 3' "$f"
  grep -qF '(§2 skip path step 4)' "$f"
  grep -qF '(§2 skip path step 5)' "$f"
  grep -qF '(§2 skip path step 6)' "$f"
  sec="$(awk '/^### Questions asked/{p=1;next} /^## /{p=0} p' "$f")"
  for s in 'Guarded dirs' 'Docs to show' 'Code graph (graphify)' 'Artifact tool' 'convert.markitdown' 'Team —'; do
    printf '%s' "$sec" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
}
@test "0.9.0 init adopt: superpowers row names the memokit equivalent and drops the source line" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -F '"replaced by memokit equivalent"' "$f" | grep -qF 'the source line is dropped (not carried over'
}
@test "init: a configured code project is offered the role step, an invalid config still stops" {
  f="$MK_REPO/skills/init/SKILL.md"
  l="$(grep -E '^- `configured:true`' "$f")"
  for s in 'offer to change the roles' 'change nothing without the user'"'"'s yes' 'offer to show `.claude/memokit.json`' \
           'report it as invalid' 'do not try to repair it' 'no role step'; do
    printf '%s' "$l" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
  ! printf '%s' "$l" | grep -qF 'stop: already set up' || { echo 'the path only stops'; false; }
  holds "$l" 'and offer the skill proposal of `${CLAUDE_PLUGIN_ROOT}/core/procedures/skills.md` ("Propose", "Install", "Record"' \
    'without graphify, which only the graph question offers' 'no commit unless the user says so' \
    'no role step and no skill proposal'
}
@test "init: git decides the kind, the user can correct it, without git init asks" {
  f="$MK_REPO/skills/init/SKILL.md"
  l="$(grep -F '**Project kind**' "$f")"
  for s in '`git:true` → a code project: say so in one line that the user can correct' \
           '`git:false` → ask the user which kind this is' 'recommend its `recommend` value'; do
    printf '%s' "$l" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
}
@test "init: every write path talks about roles before and writes them after the config" {
  f="$MK_REPO/skills/init/SKILL.md"
  has_all "$f" '${CLAUDE_PLUGIN_ROOT}/core/procedures/roles.md' '`<tool>` as in §0'
  grep -E '^Then the roles' "$f" | grep -qF '"Choose"'
  # start path, skip path, adopt (legacy goes through adopt 7.1)
  [ "$(grep -cF '$INIT write-config "$ROOT" <file>`, then "Write" of the role step' "$f")" -eq 1 ]
  [ "$(grep -cF '`$INIT write-config "$ROOT" <file>`; then "Write" of the role step' "$f")" -eq 2 ]
  grep -E '^2\. Ask once' "$f" | grep -qF '"Choose" of the role step'
}
@test "init takes <tool> from the opening, else claude" {
  f="$MK_REPO/skills/init/SKILL.md"
  pin "$f" '**Tool.**' '`<tool>` is the opening'\''s "Tool:" line, else `claude`' \
    'no opening' '`copilot`' '`cursor`' 'ask the user when unsure' \
    'two levels above the "Base directory for this skill"'
  pin "$f" 'Which model fills analyst' '`<tool>` as in §0'
  ! grep -qF '`<tool>` is `claude`' "$f" || false
}
@test "init in a folder without git from copilot or cursor says that content projects are not supported there" {
  f="$MK_REPO/skills/init/SKILL.md"
  pin "$f" 'content projects are not supported there' 'In `copilot` or `cursor`' '`git:false`' '`git init`' 'stop'
}
@test "init: the role step proposes a table, asks for ids and gives an Auto account session" {
  f="$MK_REPO/skills/init/SKILL.md"
  pin "$f" 'Proposal in Claude Code' '`role-suggestions.md`' '`claude` row' 'the user decides'
  pin "$MK_REPO/core/procedures/role-suggestions.md" '| `claude` |' '| `sonnet`, medium | `sonnet`, medium | `opus`, high |'
  pin "$f" 'an account with only Auto' '"Code projects" list' 'model ids'
  tr '\n' ' ' < "$MK_REPO/core/procedures/tools.md" | tr -s ' ' > "$BATS_TEST_TMPDIR/flat"
  has_all "$BATS_TEST_TMPDIR/flat" 'ask the user for the ids the model picker shows' \
    'offers only Auto refuses every named model: `session` for all three roles, and say why in one line'
  has_all "$f" 'End with the next step in one sentence.'
}
@test "roles.md: stand-in is asked for an external role in a code project" {
  f="$MK_REPO/core/procedures/roles.md"
  tr '\n' ' ' < "$f" | tr -s ' ' > "$BATS_TEST_TMPDIR/flat"
  has_all "$BATS_TEST_TMPDIR/flat" 'For each external role of a code project **ask the user** for its stand-in' \
    'model name in `fallback` (`false`: none)' 'A `fable` stand-in, or `session` in a session on `fable`, is their yes for it.'
}
@test "roles.md: a missing table or role is asked, and the whole code table is written" {
  f="$MK_REPO/core/procedures/roles.md"
  tr '\n' ' ' < "$f" | tr -s ' ' > "$BATS_TEST_TMPDIR/flat"
  has_all "$BATS_TEST_TMPDIR/flat" 'no table for its tool, or a role missing from it: before the first subagent' \
    'for one missing role only that role' 'it needs all three' 'Start from `role-suggestions.md`, next to this file' '`missing:`'
}
@test "roles.md: unchanged entries come from the table of the tool; an old external entry gets its row's stand-in" {
  f="$MK_REPO/core/procedures/roles.md"
  tr '\n' ' ' < "$f" | tr -s ' ' > "$BATS_TEST_TMPDIR/flat"
  has_all "$BATS_TEST_TMPDIR/flat" 'without a list of models see `tools.md`' \
    '`.roles.<tool>` in `.memokit/config.json` (content project) or `.claude/memokit.json` (code project; an old `claude` table is `.roles` itself)' \
    "In a code project an external entry with \`fallback\` true or left out gets its row's stand-in."
}

@test "discover: phases, exit conditions, files" {
  f="$MK_REPO/skills/discover/SKILL.md"
  for s in '`discovery`' '`design`' '`tech-decision`' '`coding`' 'docs/PRODUCT.md' 'docs/DECISION-LIST.md' \
           'docs/BACKLOG.md' 'docs/design/' 'superpowers:brainstorming' 'the design skills that are available' \
           'llm-council' 'superpowers:writing-plans' 'the orchestrator writes the mockups' \
           'never added to `guardedDirs`' 'core/procedures/skill-list.md' \
           'offer `jury` on the served mockup' 'never a gate' 'only on the user'"'"'s word' \
           'server stopped afterwards' '<scratchpad>/jury-<screen>/' 'say in the offer that its first run downloads a headless browser' 'production-only items'; do
    grep -qF "$s" "$f" || { echo "missing: $s"; false; }
  done
}
@test "companion skills: init names the procedure on every path" {
  local f="$MK_REPO/skills/init/SKILL.md" skip line
  holds "$(grep '^- Discovery:' "$f")" 'core/procedures/skills.md` (Propose)' 'graphify is left to the graph question'
  line="$(grep '^Start path with an answer' "$f")"
  holds "$line" 'core/procedures/skills.md` (Propose)' 'before anything is written' 'without graphify' \
    'unless the user answered it in the first message'
  line="$(grep '^4\. The ignore lines' "$f")"
  holds "$line" 'core/procedures/skills.md` (Install, Record)' 'ask for a new session before `/memokit:discover`'
  skip="$(sed -n '/^\*\*Skip path (discovery skipped)/,/^## 3\./p' "$f")"
  holds "$(grep '^5\. ' <<< "$skip")" 'The chosen skills, graphify included when the user said yes to its skill or its missing program in the graph question' \
    'core/procedures/skills.md` (Install, Record)'
  holds "$(grep '^6\. ' <<< "$skip")" 'Code graph'
  line="$(grep '^2\. Ask once' "$f")"
  holds "$line" 'core/procedures/skills.md` (Propose)' 'graphify is left to the graph question' 'the skill choice is a row of the table'
  line="$(grep '^   5\. The ignore lines' "$f")"
  holds "$line" 'then the chosen skills (§2 skip path step 5), then the code graph if the user said yes (§2 skip path step 6)' \
    'core/procedures/skills.md` (Install, Record)'
}
@test "companion skills: the graph question offers the program and the project skill, without a command" {
  local l
  l="$(grep '^- Code graph (graphify)' "$MK_REPO/skills/init/SKILL.md")"
  holds "$l" 'the program on the machine' "graphify's skill" 'core/procedures/skills.md'
  holds "$l" "graphify's skill in the project whenever the project lacks it" \
    'the program on the machine only when it is missing'
  lacks "$l" 'graphify install'
  holds "$(grep '^- Apply the answers:' "$MK_REPO/skills/discover/SKILL.md")" \
    'or the project lacks graphify'"'"'s skill and the user said yes to it'
}
@test "companion skills: discover offers jury and llm-council only when available" {
  local f="$MK_REPO/skills/discover/SKILL.md"
  holds "$(grep -F 'offer `jury`' "$f")" 'offer `jury` on the served mockup, if it is available'
  holds "$(grep -F 'offer `llm-council`' "$f")" 'offer `llm-council`, if it is available'
}
@test "companion skills: adopt may write the plugin entry of an approved installation, nothing else" {
  holds "$(grep '^- Personal files' "$MK_REPO/skills/init/SKILL.md")" \
    'the plugin entry that an installation the user approved writes' 'nothing else in that file'
}
@test "companion skills: discover installs before the graph build, asks for a new session, commits what an installation changed" {
  local f="$MK_REPO/skills/discover/SKILL.md" l
  holds "$(grep '^- Apply the answers:' "$f")" 'graphify is missing and the user said yes' \
    'core/procedures/skills.md` (Install, Record) first' 'as in §2 skip path step 6'
  holds "$(grep '^2\. ' "$f")" 'not listed in this session' 'ask the user for a new session before the phase goes on' 'docs/STATE.md'
  l="$(grep '^- Commit the discovery outputs' "$f")"
  holds "$l" 'if an installation changed them' 'skills-lock.json' '.gitignore' 'what the installed rows say they write'
  holds "$(grep '^- On entering this phase' "$f" | tail -n 1)" 'graphify is left to the graph question'
}
@test "companion skills: README says where things are written, in both languages" {
  local f="$MK_REPO/README.md" en tr
  en="$(awk '/^## Companion skills/{p=1;next} /^## /{p=0} p' "$f")"
  holds "$en" 'switched on in this project only' 'your user plugin folder' 'a yes of its own' \
    'Content projects get the same offer at init' 'offered the installed skills once'
  lacks "$en" 'never at user level'
  holds "$(grep -F 'On a configured project `/memokit:init`' "$f")" 'offers to change the roles and the skill proposal' 'it does not scaffold'
  tr="$(sed -n '/^\*\*Yardımcı skill/,/^\*\*İçerik projeleri/p' "$f")"
  holds "$tr" 'yalnız bu projede etkin' 'kullanıcı eklenti klasörünüzde' 'ayrıca onay' \
    'İçerik projeleri init sırasında aynı öneriyi alır' 'kurulu skill'"'"'ler bir kez önerilir'
  lacks "$(cat "$f")" 'Eşlikçi'
  lacks "$(cat "$f")" 'eşlikçi'
}
@test "companion skills: discover proposes on design and tech-decision only what is new, and names no skill of the list" {
  local f="$MK_REPO/skills/discover/SKILL.md" sec s
  for s in design tech-decision; do
    sec="$(awk -v h="## Phase \`$s\`" '$0==h{p=1;next} /^## /{p=0} p' "$f")"
    holds "$sec" 'core/procedures/skills.md' 'only what the discovery has added since init'
  done
  for s in review-animations animate ui-ux-pro-max impeccable oil-motion choreograph; do lacks "$(cat "$f")" "$s"; done
  holds "$(grep 'superpowers:brainstorming' "$f")" 'if it is available'
  holds "$(grep 'superpowers:writing-plans' "$f")" 'if it is available'
}
@test "discover: config edited directly, init questions read via plugin root, Artifact yes re-enables" {
  f="$MK_REPO/skills/discover/SKILL.md"
  run grep -F 'write-config' "$f"; [ "$status" -ne 0 ]
  for s in 'edit `.claude/memokit.json` directly' '${CLAUDE_PLUGIN_ROOT}/skills/init/SKILL.md' \
           'Aktif faz/dilim' 'Artifact yes: the same re-enable instruction' 'hooks/lib/config.jq' "MK_CONFIG_ERR=''"; do
    grep -qF "$s" "$f" || { echo "missing: $s"; false; }
  done
}
@test "0.11.1 init: the code-graph measure counts tracked and untracked-not-ignored files" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qF 'git ls-files --cached --others --exclude-standard -- <main source dir> | wc -l' "$f"
  ! grep -qF 'git ls-files <main source dir> | wc -l' "$f" || { echo 'tracked-only measure back'; false; }
}
@test "0.11.1 discover: config close-out needs exit 0, copies the validated temp and deletes it" {
  f="$MK_REPO/skills/discover/SKILL.md"
  for s in 'copy the validated temp file (not a re-typed copy) over `.claude/memokit.json`' \
           'only when jq exits 0 and the first line of its output is exactly' \
           'a non-zero exit (a parse error) or any other first line (the value names the bad key)' \
           'show jq'"'"'s output and do not write' \
           'delete the temp file in both cases'; do
    grep -qF -- "$s" "$f" || { echo "missing: $s"; false; }
  done
  ! grep -qF 'malformed JSON prints no' "$f" || { echo 'false claim back'; false; }
  ! grep -qF 'the value names the bad key) and do not write' "$f" || { echo 'old wording back'; false; }
}
@test "0.9.0 batch fix: init skip path promises nothing from resume; stack line lives on the skip path; docsSite list is complete" {
  f="$MK_REPO/skills/init/SKILL.md"
  ! grep -qF 'resume mentions it once' "$f" || { echo 'promise back'; false; }
  grep -qF 'discovery skipped (user, <date>)' "$f"
  n="$(grep -nF 'If the stack is empty/unknown' "$f" | cut -d: -f1)"; [ -n "$n" ]
  p="$(grep -nF '**Skip path (discovery skipped)**' "$f" | cut -d: -f1)"; [ "$n" -gt "$p" ]
  sec="$(awk '/^### Questions asked/{p=1;next} /^## /{p=0} p' "$f")"
  ! printf '%s' "$sec" | grep -qF 'If the stack is empty/unknown' || { echo 'stack line back under the questions'; false; }
  l="$(grep -F '`docsSite` non-null' "$f")"
  for w in 'BACKLOG.md' 'PRODUCT.md' 'DECISION-LIST.md' 'design/' 'Docusaurus, VitePress and Sphinx match globs, so there the directory pattern is `design/**`' 'mkdocs `exclude_docs` and Jekyll `exclude` take `design/`'; do printf '%s' "$l" | grep -qF -- "$w" || { echo "$w"; false; }; done
}
@test "0.9.0 batch fix: discover matches the backticked key, describes only new-project phases, graph yes runs init step 6, commits outputs, guard wording" {
  f="$MK_REPO/skills/discover/SKILL.md"
  d="$(grep '^description:' "$f")"
  printf '%s' "$d" | grep -qF 'STATE phase `discovery`, `design` or `tech-decision`'
  ! printf '%s' "$d" | grep -qF 'other than' || { echo 'other than back'; false; }
  s1="$(grep '^1\. ' "$f")"
  printf '%s' "$s1" | grep -qF 'No phase key (an adopted or pre-0.9.0 project)'
  printf '%s' "$s1" | grep -qF 'backticked key on its own'
  grep -qF 'as in §2 skip path step 6' "$f"
  grep -qF 'graphify-out/' "$f"
  tr="$(sed -n '/^## Transition to/,$p' "$f")"
  printf '%s' "$tr" | grep -qF 'git add -- '
  printf '%s' "$tr" | grep -qF 'docs/design/'
  printf '%s' "$tr" | grep -qF 'lane worktrees'
  printf '%s' "$tr" | grep -qF 'main session at once'
  printf '%s' "$tr" | grep -qF 'subagents from the next session'
  [ "$(wc -l < "$f" | tr -d ' ')" -le 60 ]
}
@test "0.9.0 batch fix: resume matches the backticked phase key; handoff keeps phase key and stamp" {
  s2="$(sed -n '/^2\. \*\*Pick/,/^3\. /p' "$RESP")"
  printf '%s' "$s2" | grep -qF 'backticked key on its own'
  printf '%s' "$s2" | grep -qF 'Aktif faz/dilim'
  h="$(grep '^3\. \*\*Rewrite' "$HAN")"
  printf '%s' "$h" | grep -qF 'while the phase is `discovery`, `design` or `tech-decision`'
  printf '%s' "$h" | grep -qF 'backticked phase key'
  printf '%s' "$h" | grep -qF 'talk-first stamp'
}
@test "0.9.1 init: memory folder and templates in the adopt flow" {
  f="$MK_REPO/skills/init/SKILL.md"
  grep -qF '`$INIT detect "$ROOT" --memory-dir' "$f"
  grep -qF 'auto-memory path' "$f"
  grep -qF '`memoryType`' "$f"
  grep -qF '`(source: memory/<file>)`' "$f"
  grep -qF 'memory content goes into a tracked file' "$f"
  grep -qF 'kept in place: unfilled template' "$f"
  grep -qF 'never edited' "$f"
  grep -qF 'is not a readable directory' "$f"
  grep -qF 'is no memory' "$f"
  grep -qF 'is replaced by the `CLAUDE.md` memokit writes' "$f"
  grep -qF '`null` or any other type' "$f"
  grep -qF 'an unfilled root `CLAUDE.md` template' "$f"
  grep -qF 'root `AGENTS.md`: "kept in place: unfilled template (not imported)"' "$f"
  grep -qF 'if `remove` refuses with exit 4, say so and leave the file' "$f"
}
@test "0.9.2: handoff step 11 names the no-tool line, step 10 ends on the closing sentence, a not-sent push is left alone" {
  f="$HAN"
  s11="$(sed -n '/^11\. \*\*Notify/,/^## Don/p' "$f")"; s10="$(sed -n '/^10\. \*\*VERIFY/,/^11\. /p' "$f")"; s1="$(sed -n '/^1\. \*\*Live/,/^2\. /p' "$f")"
  printf '%s' "$s11" | grep -qF 'Without such a tool: write the line of that row in the project language instead, before the final text' || { echo notool; false; }
  for c in 3 6 7; do [[ "$(tool_cell 'notify the phone' "$c")" == *'write the line `PushNotification unavailable` (tr: `PushNotification yok`)'* ]] || { echo "notool $c"; false; }; done
  printf '%s' "$s11" | grep -qF 'do not mention it to the user' || { echo mention; false; }
  if printf '%s' "$s11" | grep -qF 'skip this step silently'; then echo skip; false; fi
  if printf '%s' "$s11" | grep -qF 'report it as a failure'; then echo failure; false; fi
  printf '%s' "$s10" | grep -qF 'last line of the reply, after the closing summary' || { echo last; false; }
  printf '%s' "$s10" | grep -qF 'do step 11 first (the push, or the no-tool line), then write the final text' || { echo order; false; }
  printf '%s' "$s10" | grep -qF 'Handoff TAMAMLANAMADI: <what failed>' || { echo failtr; false; }
  printf '%s' "$s10" | grep -qF 'Handoff NOT complete: <what failed>' || { echo failen; false; }
  if printf '%s' "$s1" | grep -qF 'WORKING-MODEL.md §2'; then echo s1; false; fi
  if printf '%s' "$s1" | grep -qF 'may be away'; then echo away1; false; fi
  if grep -qF 'send the push' "$PAR"; then echo push5; false; fi
  if grep -qF 'may be away' "$PAR"; then echo away5; false; fi
}

# --- 0.15.0: role models and external analyst/reviewer -----------------------
EXT="$MK_REPO/core/procedures/code/external.md"
OVR="$MK_REPO/core/procedures/code/external-override.md"
@test "external: the override says how to look a record up without mk-find" {
  grep -qF 'There is no `mk-find` and the memokit folder is closed to you: search the index and open only the files that fit.' "$OVR"
}
# ext_line PATTERN -- the one command line of external.md that matches.
ext_line() {
  local l
  l="$(grep -E -- "$1" "$EXT")"
  [ "$(printf '%s\n' "$l" | grep -c .)" -eq 1 ] || { echo "not one line for $1: $l" >&2; return 1; }
  printf '%s' "$l"
}
# run_line LINE PLACEHOLDER VALUE... -- LINE with the placeholders filled, run.
run_line() {
  local l="$1"; shift
  while [ $# -gt 1 ]; do l="${l//"$1"/$2}"; shift 2; done
  run "$MK_BASH" -c "$l"
}
# tracked FILE TEXT -- FILE of the fixture repository R holds TEXT.
tracked() { mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "$2" > "$R/$1"; }

@test "external: the diff line leaves out .env files and secrets/ in every folder, and shows every other change" {
  line="$(ext_line 'git -C "<wt>".* diff ')"
  R="$BATS_TEST_TMPDIR/a repo"
  G="git -c user.email=t@t -c user.name=t -c commit.gpgsign=false"
  git init -q "$R"
  hidden=".env sub/deep/.env .env.local other/.Env cfg/.env.d/x secrets/key sub/Secrets/key"
  shown="app.txt sub/deep/code.sh env.example my.env docs/secrets.md"
  i=0
  for f in $hidden $shown; do i=$((i + 1)); tracked "$f" "old $i"; done
  tracked 'dir with space/b c.txt' 'old b'
  (cd "$R" && git add -f -A && $G commit -qm init)
  W="$BATS_TEST_TMPDIR/a lane"
  git -C "$R" worktree add -q "$W" -b lane HEAD
  R="$W"
  i=0
  for f in $hidden; do i=$((i + 1)); tracked "$f" "HIDDEN-$i"; done
  i=0
  for f in $shown; do i=$((i + 1)); tracked "$f" "SEEN-$i"; done
  tracked 'dir with space/b c.txt' 'SEEN-space'
  tracked 'new file.txt' 'SEEN-new'
  tracked '.env.new' 'HIDDEN-new'
  tracked 'secrets/new' 'HIDDEN-new-secret'
  git -C "$W" add -N -- .
  tracked 'untracked.txt' 'x'
  out="$BATS_TEST_TMPDIR/external brief"
  printf 'the brief\n' > "$out"
  run_line "$line" '<wt>' "$W" '<rev>' HEAD '<external brief>' "$out"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  body="$(cat "$out")"
  [ "$(head -n1 "$out")" = 'the brief' ]
  for m in SEEN-1 SEEN-2 SEEN-3 SEEN-4 SEEN-5 SEEN-space SEEN-new 'untracked.txt'; do
    grep -qF -- "$m" "$out" || { echo "missing: $m"; cat "$out"; false; }
  done
  lacks "$body" 'HIDDEN'
  # no status line and no diff header names one
  for f in $hidden .env.new secrets/new; do
    lacks "$body" " $f"
    lacks "$body" "b/$f"
  done
  # the old text of a hidden file is in no removed line
  i=0
  for f in $hidden; do i=$((i + 1)); ! grep -qxF -- "-old $i" "$out" || { echo "old text of $f"; false; }; done
}

@test "external: the diff line fails outside a repository, so nothing half is sent" {
  line="$(ext_line 'git -C "<wt>".* diff ')"
  run_line "$line" '<wt>' "$BATS_TEST_TMPDIR/none" '<rev>' HEAD '<external brief>' "$BATS_TEST_TMPDIR/b"
  [ "$status" -ne 0 ]
}

@test "external: the brief is the agent text without frontmatter, the override, then the brief file" {
  line="$(ext_line 'agents/<role>\.md')"
  b="$BATS_TEST_TMPDIR/task brief"; out="$BATS_TEST_TMPDIR/external brief"
  printf 'TASK-TEXT\n\n---\n\nlast line\n' > "$b"
  for role in reviewer analyst; do
    run_line "$line" '<core>' "$MK_REPO/core" '<role>' "$role" '<brief>' "$b" '<external brief>' "$out"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    lacks "$(cat "$out")" 'name: '
    lacks "$(cat "$out")" 'model: '
    grep -qF 'Step 0' "$out"
    a="$(line_of "$out" 'Step 0')"; o="$(line_of "$out" "$(head -n2 "$OVR" | grep . | head -n1)")"; t="$(line_of "$out" 'TASK-TEXT')"
    [ "$a" -lt "$o" ] && [ "$o" -lt "$t" ] || { echo "order: $a $o $t"; false; }
    [ "$(tail -n1 "$out")" = 'last line' ]
  done
}

@test "external: the override text covers what does not fit an external model" {
  has_all "$OVR" 'this replaces what the text above says' 'is configured for memokit' 'Write no file' 'Your final answer is the report' \
    '```json' 'Run no tests' 'needs_validation' 'do not work here' 'mk-clean' 'secrets/' '.env*' 'pasted'
  has_all "$OVR" 'Do not open a `secrets/` folder at any depth, `.env*` files or key files.'
}

@test "external: the user is told before the first external run who gets the content" {
  local n r
  has_all "$EXT" '4. First external run of the session: first write the user one line, before the command: `<role> goes to <tool> of <company>` (Anthropic, OpenAI or Google). Then start the run.'
  n="$(line_of "$EXT" 'First external run of the session')"; r="$(line_of "$EXT" 'memokit-worker.sh" run ')"
  [ "$n" -lt "$r" ] || { echo "order: $n $r"; false; }
}

@test "external: the run line reaches the script, which writes the report" {
  line="$(ext_line 'memokit-worker\.sh" run ')"
  lacks "$line" '--job'
  T="$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)"
  mkdir -p "$T/bin" "$T/home" "$T/fake" "$T/a project/.git" "$T/run dir" "$T/tmproot"
  cp "$MK_REPO/tests/fixtures/worker/claude" "$T/bin/claude"
  printf '%s' "$T/fake" > "$T/bin/fake-dir"
  printf 'do it\n' > "$T/run dir/brief"
  export HOME="$T/home" PATH="$T/bin:$PATH" MEMOKIT_TEST_WORKER_DIRS="" MEMOKIT_TEST_TEMP_ROOTS="$T/tmproot"
  run_line "$line" '<core>' "$MK_REPO/core" '<tool>' claude '<model>' m-1 '<wt>' "$T/a project" \
    '<external brief>' "$T/run dir/brief" '<report>' "$T/run dir/l1-t1-reviewer-r1.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(printf '%s\n' "$output" | tail -n1 | jq -r .result)" = ok ]
  grep -q 'answer from claude' "$T/run dir/l1-t1-reviewer-r1.md"
}

@test "external: every exit code of the script has its rule; fallback never starts Fable" {
  for c in 0 3 4 5 6 7; do grep -qE "^\| $c \|" "$EXT" || { echo "exit $c"; false; }; done
  grep -E '^\| 3 \|' "$EXT" | grep -qF 'run once more'
  grep -E '^\| 3 \|' "$EXT" | grep -qF 'as 4'
  for c in 4 5; do grep -E "^\| $c \|" "$EXT" | grep -qF 'fallback'; done
  grep -E '^\| 6 \|' "$EXT" | grep -qF 'one new run with the same model'
  grep -E '^\| 7 \|' "$EXT" | grep -qF 'no fallback; ask'
  has_all "$EXT" 'own subagent on the stand-in' 'not tried again in this session' 'fallback column is 0' \
    'review of something no one looked at' 'never starts Fable' '--effort <effort>' '--web' 'new `--report` name' \
    '**run an external model**' 'memokit-findings.sh" validate' 'You run the tests' 'No `--job`'
  [[ "$(tool_cell 'run an external model' 3)" == *'`run_in_background: true`'* ]] || false
}

@test "external: parallel, resume and triage take role models from the table and point to one procedure" {
  for s in parallel resume triage; do
    f="$MK_REPO/core/procedures/code/$s.md"
    grep -qF 'procedures/code/external.md' "$f" || { echo "$s: external.md"; false; }
    grep -qF 'role' "$f" || { echo "$s: role"; false; }
    grep -qF '`session`' "$f" || { echo "$s: session"; false; }
  done
  has_all "$EXT" '`<core>` is memokit'\''s core folder, as the text that sent you here names it, or the part of this file'\''s path before `/procedures/`'
  has_all "$PAR" 'No default, fallback or escalation starts Fable by itself' 'set to `fable` in the table'
  line="$(grep -E '^ *bash "<core>/bin/memokit-roles\.sh" list ' "$PAR")"
  [ -n "$line" ]
  mk_project
  run_line "$line" '<core>' "$MK_REPO/core" '<main project root>' "$PROJ" '<tool>' claude
  # no table yet: no rows, the one line that names the three roles
  [ "$status" -eq 1 ]
  [ "$output" = 'missing: analyst, coder, reviewer' ]
  printf '%s' '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"analyst":{"model":"a"},"coder":{"model":"c"},"reviewer":{"model":"r"}}}' > "$PROJ/.claude/memokit.json"
  run_line "$line" '<core>' "$MK_REPO/core" '<main project root>' "$PROJ" '<tool>' claude
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c .)" -eq 3 ]
}

# pin FILE ANCHOR TEXT... -- the one line of FILE that holds ANCHOR holds every TEXT.
pin() {
  local f="$1" a="$2" l s; shift 2
  l="$(grep -F -- "$a" "$f")"
  [ "$(printf '%s\n' "$l" | grep -c .)" -eq 1 ] || { echo "not one line for $a: $l"; return 1; }
  for s in "$@"; do printf '%s' "$l" | grep -qF -- "$s" || { echo "missing on '$a': $s"; return 1; }; done
}

@test "external: the diff line shows no file of a submodule, whatever diff.submodule says" {
  line="$(ext_line 'git -C "<wt>".* diff ')"
  G="git -c user.email=t@t -c user.name=t -c commit.gpgsign=false"
  S="$BATS_TEST_TMPDIR/module"; R="$BATS_TEST_TMPDIR/super"
  git init -q "$S"
  printf 'OLD-SUB\n' > "$S/.env"
  (cd "$S" && git add -f .env && $G commit -qm sub)
  git init -q "$R"
  (cd "$R" && git -c protocol.file.allow=always submodule --quiet add "$S" mod && $G commit -qm init)
  git -C "$R" config diff.submodule diff
  printf 'SUBSECRET\n' > "$R/mod/.env"
  out="$BATS_TEST_TMPDIR/b"
  run_line "$line" '<wt>' "$R" '<rev>' HEAD '<external brief>' "$out"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  lacks "$(cat "$out")" 'SUBSECRET'
  lacks "$(cat "$out")" 'OLD-SUB'
  grep -qF 'Subproject commit' "$out"
}

@test "0.15.0: parallel and resume keep each dispatch, approval and stop rule on its line" {
  RES="$RESP"
  pin "$PAR" '**Analysis.**' "with the analyst role's model"
  pin "$PAR" '**Dispatch the coder**' "with the coder role's model"
  pin "$PAR" '**Batch review.**' "on the reviewer's row, always"
  pin "$PAR" '**Reviewer brief**' 'if it runs on Fable, the brief says "do not escalate"'
  pin "$PAR" '**Plan approval.**' 'Nothing starts until the user approves the plan'
  pin "$RES" '**Parallel start.**' 'or a talk-first stamp: no parallel start'
}

@test "0.15.0: the external texts keep their rules on their lines" {
  pin "$EXT" 'Write `<brief>` as for an own subagent' "the coder's latest report as text" '(a bugfix: the red output too)' 'Tier-1 numbers you measured'
  pin "$EXT" 'Reviewer only:' 'add -N -- <new files>'
  pin "$EXT" 'is the folder under review' 'without a run, and always for an analyst, the main project root'
  pin "$EXT" 'Every run takes a new' 'for an analyst `<task>-analyst-r<n>.md`' 'only this job waits for it: go on with other work until its end is reported'
  pin "$EXT" 'from an external reviewer' 'ask the user first'
  pin "$EXT" 'passes the same check' 'An `ESCALATE` has no JSON and is not checked.'
  pin "$OVR" 'is configured for memokit' 'skip step 0'
  pin "$OVR" 'A reviewer ends it with' 'except on `ESCALATE`'
}

@test "0.15.0: §1 and the roles step say what runs on Fable and pass a role's effort" {
  WM="$MK_REPO/WORKING-MODEL.md"
  pin "$WM" 'Every dispatch names' 'and its effort when the row has one' 'name the model the user picked for this session' \
    "A job that fits no role names the coder's model and is no fork (a fork keeps the session"
  pin "$WM" 'may escalate to Fable' 'or to `session` in a session on Fable, is their yes' \
    'A reviewer that runs on Fable gets "do not escalate" in its brief.'
  pin "$PAR" '**Roles.**' 'Read the role table'
  pin "$PAR" 'Every dispatch of' 'and its `effort` when the row has one' 'name the model the user picked for this session' 'an effort it does not take: tell the user and leave it out' \
    'or to `session` in a session on Fable, is their yes'
}

# --- 0.16.0: models from the user's table, tools other than Claude Code -------
@test "WORKING-MODEL and skills name no fixed role model" {
  files=("$MK_REPO/WORKING-MODEL.md" "$MK_REPO"/skills/parallel/*.md "$MK_REPO"/core/procedures/code/*.md "$MK_REPO/core/bin/memokit-findings.sh" "$MK_REPO/skills/resume/SKILL.md" "$MK_REPO/skills/triage/SKILL.md")
  run grep -niE 'sonnet|opus' "${files[@]}"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  # fable stands only where the escalation rule does
  run bash -c 'grep -niH fable "$@" | grep -vE "ESCALATE|escalat|Fable rule|never starts Fable|to .fable. in the table"' _ "${files[@]}"
  [ -z "$output" ] || { echo "$output"; false; }
}
@test "parallel, handoff and external take --tool from the opening" {
  has_all "$PAR" '`<tool>` is the opening'\''s "Tool:" line, else `claude`'
  grep -qF 'memokit-roles.sh" list --dir "<main project root>" --tool <tool>' "$PAR"
  h="$HAN"
  # the saving line runs in Claude Code only: the tool is written out
  grep -qF 'memokit-saving.sh" --tool claude ' "$h"
  has_all "$h" 'Stats and saving line are Claude Code only'
  ! grep -qF '<tool>' "$h" || false
  has_all "$EXT" '`<session tool>` is the opening'\''s "Tool:" line, else `claude`'
  grep -qF 'memokit-roles.sh" list --dir "<main project root>" --tool <session tool>' "$EXT"
  # the old wording for another tool is gone
  run grep -F 'is not `claude`' "$PAR" "$EXT" "$RESP"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
@test "no skill starts a plugin script without bash" {
  seen=0
  for f in "$MK_REPO"/skills/*/SKILL.md "$PAR" "$EXT" "$HAN" "$RESP" "$TRI"; do
    # a quoted script path that a shell starts; hooks/messages/*.sh is a file to read
    all="$(grep -oE '.{0,5}"(\$\{CLAUDE_PLUGIN_ROOT\}|<plugin>|<core>)/[^"]*\.sh"' "$f" || true)"
    bad="$(printf '%s\n' "$all" | grep -v '^$' | grep -v 'bash "' || true)"
    [ -z "$bad" ] || { echo "$f: $bad"; false; }
    seen=$((seen + $(printf '%s\n' "$all" | grep -c 'bash "' || true)))
    run grep -E '`memokit-[a-z-]+\.sh [^`]*`' "$f"
    [ "$status" -eq 1 ] || { echo "$f: $output"; false; }
  done
  [ "$seen" -ge 14 ] || { echo "$seen"; false; }
}
@test "parallel: missing roles are asked, a refused model stops, stand-in, one lane without side-by-side subagents, temp rule in briefs" {
  pin "$PAR" '**Roles.**' 'Read the role table'
  pin "$PAR" 'Every dispatch of' 'Only complete roles are listed' 'missing: ' 'before the first subagent' 'there are no defaults' \
    'outside Claude Code `session`, as a role or a stand-in, means: leave the model out of the call' 'never take a substitute'
  pin "$PAR" '**Scheduling.**' 'one lane at a time' 'a new coder per fix round' "report file's path"
  pin "$PAR" '**Briefs and reports on disk.**' 'Outside Claude Code every brief also carries the temp-folder rule of the opening' 'mk-clean does not work'
  run grep -F "role's default" "$PAR"; [ "$status" -eq 1 ]
}
@test "external: the stand-in comes from the role list, the brief names the full path" {
  pin "$EXT" '**Fallback:**' 'fallback column' 'the opening does not name it' 'leave the model out of the call'
  pin "$EXT" 'Write `<brief>` as for an own subagent' 'Name the full path of `<wt>` in it'
  pin "$EXT" 'from an external reviewer' 'which model shall look again' 'do not escalate'
}
@test "resume and triage: a no to ESCALATE runs the review again on the reviewer's model; session outside Claude Code" {
  for s in resume triage; do
    f="$MK_REPO/core/procedures/code/$s.md"
    pin "$f" 'ESCALATE: fable' "the reviewer role's model" 'do not escalate' 'which model shall look again'
    grep -qF 'leave the model out of the call' "$f" || { echo "$s: session"; false; }
  done
}
@test "learn: Claude Code only, said before the steps" {
  f="$MK_REPO/skills/learn/SKILL.md"
  pin "$f" 'Claude Code only' '"Tool:" line names another tool' 'stop' 'No such line: Claude Code'
  [ "$(line_of "$f" 'Claude Code only')" -lt "$(line_of "$f" '## Steps')" ]
}
@test "handoff: no pointer to learn outside Claude Code" {
  pin "$HAN" '/memokit:learn' 'In Claude Code only'
}
@test "after an ESCALATE the re-run says do not escalate whatever the answer is" {
  for f in "$PAR" "$EXT" "$RESP" "$TRI"; do
    pin "$f" 'which model shall look again' 'hatever the answer, the brief of the re-run says "do not escalate"'
  done
  pin "$PAR" 'which model shall look again' "no answer or a no means the reviewer role's model"
}
@test "resume: without a role table in the context it reads the list, and asks only the missing roles" {
  f="$RESP"
  pin "$f" 'Delegate to the coder' 'Without a role table in the context' '`<tool>` is the opening'\''s "Tool:" line, else `claude`' \
    'only the roles it reports as missing are asked'
  cmd="$(grep -oE 'bash "<core>/bin/memokit-roles\.sh" list --dir "<project root>" --tool <tool>' "$f")"
  mk_project
  run_line "$cmd" '<core>' "$MK_REPO/core" '<project root>' "$PROJ" '<tool>' cursor
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ "$output" = 'missing: analyst, coder, reviewer' ]
}
@test "parallel: an external second reviewer gets no unfiltered diff and keeps the report name" {
  pin "$PAR" '**`REJECT`.**' 'An external one runs as external.md says, with the same report name' \
    'its brief holds the findings JSON, that instruction and the full path of `<wt>`' \
    'status and diff come only from external.md step 3' 'never put a diff of your own into an external brief'
}
@test "parallel: the temp-folder rule is named without the English label of the opening" {
  run grep -F 'Temp folders:' "$PAR"
  [ "$status" -eq 1 ]
}
@test "external: a stand-in the user wrote as fable, or session on Fable, is their yes" {
  pin "$EXT" '**Fallback:**' 'A fallback never starts Fable by itself: only a stand-in that the user wrote as `fable`, or as `session` in a session on Fable, is their yes.'
}
@test "external: the whole-batch review sees the merged changes through the same filter" {
  line="$(ext_line 'git -C "<wt>".* diff ')"
  R="$BATS_TEST_TMPDIR/a repo"
  G="git -c user.email=t@t -c user.name=t -c commit.gpgsign=false"
  git init -q "$R"
  for f in app.txt gone.txt .env.shared secrets/k sub/secrets/k; do tracked "$f" "old $f"; done
  (cd "$R" && git add -f -A && $G commit -qm base)
  base="$(git -C "$R" rev-parse HEAD)"
  for f in .env.shared secrets/k sub/secrets/k .env.new; do tracked "$f" 'HIDDEN'; done
  tracked app.txt 'SEEN-app'; tracked new.txt 'SEEN-new'; rm "$R/gone.txt"
  (cd "$R" && git add -f -A && $G commit -qm lane)
  tracked app.txt 'NOT-IN-THE-BATCH'
  out="$BATS_TEST_TMPDIR/external brief"
  run_line "$line" '<wt>' "$R" '<rev>' "$base..HEAD" '<external brief>' "$out"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  for m in SEEN-app SEEN-new '-old gone.txt'; do grep -qF -- "$m" "$out" || { echo "missing: $m"; false; }; done
  body="$(cat "$out")"
  for m in HIDDEN 'old .env.shared' 'old secrets/k' 'old sub/secrets/k' NOT-IN-THE-BATCH; do lacks "$body" "$m"; done
  # an empty diff exits 0 and has no "diff --git" line: the mark the text goes by
  run_line "$line" '<wt>' "$R" '<rev>' "HEAD..HEAD" '<external brief>' "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  lacks "$(cat "$BATS_TEST_TMPDIR/empty")" 'diff --git'
}
@test "external: the revision of the whole-batch review is named, an empty diff is not sent, parallel points to the filter" {
  pin "$EXT" 'Placeholders: ' 'for the whole-batch review, without a run, and always for an analyst, the main project root' \
    '`<rev>` is what the diff covers: `HEAD`' 'for the whole-batch review `<batch base>..HEAD`'
  pin "$EXT" 'A failed command: build the brief again, do not send it.' 'no `diff --git` line after that heading' 'only left-out files changed'
  pin "$PAR" '**Batch review.**' 'only from external.md step 3, with `<rev>` = `<batch base>..HEAD`' 'never put the output of this command into its brief'
}

# --- 0.17.0: one text of the flow in core/procedures/code/ --------------------
@test "parallel: the entry is gated and points to one text" {
  g="$(line_of "$PAR_ENTRY" "$GATE_STEP")"; p="$(line_of "$PAR_ENTRY" '${CLAUDE_PLUGIN_ROOT}/core/procedures/code/parallel.md')"
  [ -n "$g" ] && [ -n "$p" ] && [ "$g" -lt "$p" ] || { echo "gate $g, pointer $p"; false; }
  has_all "$PAR_ENTRY" 'whole, before anything else, and follow it from step 1 to its end' '`<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`' \
    '<core>/procedures/tools.md' 'after a context compaction'
  # no second copy of the flow, and nothing of it left in the entry
  run grep -E '^## |^[2-9]\. ' "$PAR_ENTRY"; [ "$status" -eq 1 ] || { echo "$output"; false; }
  [ "$(wc -l < "$PAR_ENTRY" | tr -d ' ')" -le 20 ]
  # the plugin folder is filled in only inside a SKILL.md
  run grep -rF 'CLAUDE_PLUGIN_ROOT' "$MK_REPO/core/procedures/code"; [ "$status" -eq 1 ] || { echo "$output"; false; }
  [ ! -e "$MK_REPO/skills/parallel/external.md" ] && [ ! -e "$MK_REPO/skills/parallel/external-override.md" ] && [ -z "$(ls -A "$MK_REPO/skills/parallel/scripts" 2>/dev/null)" ]
}
@test "parallel: a run of another tool gets new agents with the same brief" {
  pin "$PAR" 'A run another tool started' 'cannot be resumed' 'same brief and report files' "the worktree's current changes" 'never discard them'
  has_all "$PAR" 'agent (`<tool>:<agent id>`)'
}
@test "parallel: a missing brief is named and built again from the plan" {
  pin "$PAR" 'A brief or report file that is missing' 'name it to the user' 'build the brief again from the plan, the ledger and the decision log' 'never guess its content'
}
@test "parallel: a brief is looked for in every place before it counts as missing" {
  pin "$PAR" '**Missing file.**' \
    'looked for in `.memokit/runs/<run-id>/`, then beside the ledger in `.claude/memokit/runs/<run-id>/` (where older versions kept them), then at the path the ledger names' \
    'in none of these places'
}
@test "parallel: a resumed run gets the ignore lines before its first new brief" {
  pin "$PAR" '**Resume first.**' 'Before the first new brief is written, run the **Ignore** lines below' \
    'a run of an older version lacks the third one' 'commit `.gitignore` as that step says'
}
@test "tools.md: Codex git writes promise no question to the user" {
  c="$(tool_cell 'git writes' 4)"
  [[ "$c" != *'each one is asked'* ]] || { echo "$c"; false; }
  [[ "$c" == *'needs an approval to leave the sandbox'*'`auto_review`'*'without asking the user'* ]] || { echo "$c"; false; }
}
@test "parallel and external: the reviewer rule outside Claude Code and the two run dirs" {
  pin "$PAR" '**Reviewer brief**' 'Codex and Antigravity: start the reviewer only after the coder has finished; a reviewer can write in the worktree there' \
    'so compare `git -C <wt> status --short --untracked-files=all` and `git -C <wt> diff HEAD` before and after the review, and undo and name to the user a change by the reviewer'
  pin "$PAR" '**Briefs and reports on disk.**' '(the ledger stays in `.claude/memokit/runs/`)'
  pin "$EXT" 'are files in the run dir' 'the run dir `.memokit/runs/<run-id>/` of the main project root'
}
@test "tools.md: follow-up, subagent limit, agent brief, sandbox bypass and model choice per tool" {
  c="$(tool_cell 'send a follow-up' 3)"
  [[ "$c" == *'`SendMessage`'* ]] || { echo "claude follow-up: $c"; false; }
  c="$(tool_cell 'subagents at once' 4)"
  [[ "$c" == ' 3 ('* ]] || { echo "codex at once: $c"; false; }
  c="$(tool_cell 'dispatch a subagent' 4)"
  [[ "$c" == *'read `<core>/agents/<role>.md` and follow it'* ]] || { echo "codex brief: $c"; false; }
  c="$(tool_cell 'dispatch a subagent' 5)"
  [[ "$c" == *'`TypeName` `memokit-<role>`'* ]] || { echo "antigravity type: $c"; false; }
  c="$(tool_cell 'git writes' 5)"
  [[ "$c" == *'`run_command` with `BypassSandbox: true`, for `git add`, `commit`, `worktree`, `merge` and `branch` only'* ]] || { echo "antigravity git: $c"; false; }
  c="$(tool_cell 'dispatch a subagent' 6)"
  [[ "$c" == *'the call says that the user chose them'* ]] || { echo "copilot choice: $c"; false; }
}
@test "parallel: .memokit/runs is ignored and makes no content project" {
  l="$(grep -E '^[[:space:]]*git check-ignore -q \.memokit/runs/' "$PAR" | sed 's/^[[:space:]]*//')"
  [ "$(printf '%s\n' "$l" | grep -c .)" -eq 1 ] || { echo "want 1 ignore line: $l"; false; }
  grep -F '**Clean start.**' "$PAR" | grep -qF '`.memokit/runs/`'
  mk_project; printf '/tmp/' > "$PROJ/.gitignore"
  (cd "$PROJ" && bash -c "$l" && bash -c "$l")
  [ "$(grep -cxF '.memokit/runs/' "$PROJ/.gitignore")" -eq 1 ]
  mkdir -p "$PROJ/.memokit/runs/r1"; : > "$PROJ/.memokit/runs/r1/l1-t1-brief.md"
  git -C "$PROJ" check-ignore -q .memokit/runs/r1/l1-t1-brief.md
  lib="$MK_REPO/core/lib/content.sh"
  run "$MK_BASH" -c '. "$1"; mkc_code_project "$2"' x "$lib" "$PROJ/.memokit/runs/r1"
  [ "$status" -eq 0 ]
  for d in "$PROJ" "$PROJ/.memokit/runs/r1"; do
    run "$MK_BASH" -c '. "$1"; mkc_root "$2"' x "$lib" "$d"
    [ "$status" -eq 1 ] || { echo "content project: $d $output"; false; }
  done
  # a folder with the run dir inside a content project stays part of that project
  c="$(mktemp -d "${MK_FIXTMP}/content.XXXXXX")"; c="$(cd -P "$c" && pwd -P)"
  mkdir -p "$c/.memokit" "$c/sub/.memokit/runs/r1"; printf '{}' > "$c/.memokit/config.json"
  run "$MK_BASH" -c '. "$1"; mkc_root "$2"' x "$lib" "$c/sub/.memokit/runs/r1"
  [ "$status" -eq 0 ] && [ "$output" = "$c" ] || { echo "$status $output"; false; }
}

@test "handoff: pointers the short model lacks are named as Claude Code's" {
  pin "$HAN" 'A background shell that ends by itself' '(`nohup`; Claude Code: WORKING-MODEL.md §7)'
  pin "$HAN" 'An agent still unfinished' 'ask the user and keep waiting'
  lacks "$(cat "$HAN")" 'push-on-wait'
}
@test "tools.md: the Claude Code dispatch names the row's effort" {
  c="$(tool_cell 'dispatch a subagent' 3)"
  [[ "$c" == *'with `model` and, when the role'"'"'s row has one, `effort`;'* ]] || { echo "$c"; false; }
}
@test "parallel: the ledger names the folder of the briefs and reports" {
  grep -F '**Ledger**' "$PAR" | grep -qF 'the folder of the briefs and reports (`.memokit/runs/<run-id>/`)'
}

# --- 0.17.0: handoff, resume and triage, one text ---------------------------
@test "handoff, resume and triage: the entries are gated and point to one text" {
  for s in handoff resume triage; do
    f="$MK_REPO/skills/$s/SKILL.md"
    g="$(line_of "$f" "$GATE_STEP")"; p="$(line_of "$f" "\${CLAUDE_PLUGIN_ROOT}/core/procedures/code/$s.md")"
    [ -n "$g" ] && [ -n "$p" ] && [ "$g" -lt "$p" ] || { echo "$s: gate $g, pointer $p"; false; }
    pin "$f" "procedures/code/$s.md" 'whole, before anything else, and follow it from step 1 to its end' '`<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`' \
      '<core>/procedures/tools.md' 'after a context compaction'
    # no second copy of the flow is left in the entry
    run grep -E '^[2-9]\. |^1[0-9]\. |^## (Steps|Don|Mode|Guidance)' "$f"; [ "$status" -eq 1 ] || { echo "$s: $output"; false; }
    [ "$(wc -l < "$f" | tr -d ' ')" -le 30 ] || { echo "$s: too long"; false; }
    has_all "$MK_REPO/core/procedures/code/$s.md" '`<core>` is the memokit folder that holds `procedures/`' 'is started as **start a skill** says'
  done
  has_all "$HAN_ENTRY" "use the project's own handoff skill/ritual instead"
  has_all "$RES_ENTRY" "use the project's own resume skill/ritual instead"
  # the entry holds the two commands whose scripts are outside core/, under the names step 9 and 10 use
  has_all "$HAN_ENTRY" '### The graph command' '### The stats command' 'bash "${CLAUDE_PLUGIN_ROOT}/skills/handoff/scripts/memokit-stats.sh"; echo "stats-exit=$?"'
  has_all "$HAN" 'the graph command of the entry' 'the stats command of the entry'
}
@test "handoff and resume: the content branch stays in the entry" {
  for s in handoff resume; do
    pin "$MK_REPO/skills/$s/SKILL.md" '**Content project**' "\`<core>/procedures/$s.md\`" '.memokit/config.json' 'follow it instead'
    run grep -F 'Content project' "$MK_REPO/core/procedures/code/$s.md"; [ "$status" -eq 1 ] || { echo "$s: $output"; false; }
  done
}
@test "handoff, resume and triage procedures: no tool name outside tools.md" {
  [ -f "$HAN" ] && [ -f "$RESP" ] && [ -f "$TRI" ]
  run grep -nE 'ListAgents|mk-clean|memokit:(coder|reviewer|analyst)|task notification|Bash|timeout: [0-9]' "$HAN" "$RESP" "$TRI"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
@test "handoff: STATE's last-updated line names the tool" {
  pin "$HAN" '**Rewrite `docs/STATE.md`**' 'its "last updated" line also names the tool that wrote it' \
    'row "tool name in the `Left by:` line of STATE" of `<core>/procedures/tools.md`' 'the opening'\''s "Tool:" line, else `claude`'
}
@test "handoff: the code graph is refreshed in Claude Code, Copilot and Grok Build only, else one line says so" {
  pin "$HAN" '**Refresh the code graph**' 'only if `.claude/memokit.json` has `graph`' 'only in Claude Code, Copilot and Grok Build' \
    'In Codex and Antigravity it is not refreshed: one line of the reply says that the next handoff from Claude Code does it'
}
@test "resume: no table for this tool → the role step first" {
  pin "$RESP" 'Delegate to the coder' 'No role table for this tool: the role step (`<core>/procedures/roles.md`) first, before the first subagent'
}
@test "resume: STATE is read only when the opening does not hold it" {
  pin "$RESP" '1. **STATE.**' 'If the opening already holds `docs/STATE.md`, do **not** read it again; else read it'
}
@test "handoff: an agent is waited for until it reports its end by itself, without polling" {
  pin "$HAN" 'A running agent is waited for, never stopped' "Waiting means waiting until the agent reports its end by itself (Claude Code: the task's notification); do not poll."
}
@test "triage and tools.md: a rerun gets the longest time limit" {
  pin "$TRI" '**Rerun budget.**' 'in the foreground (**run a script**, with its longest time limit)'
  [[ "$(tool_cell 'run a script' 3)" == *'longest wait: `timeout: 600000`'* ]] || false
}
@test "resume: the table is read with the list command before the role step" {
  l="$(grep -F 'Delegate to the coder' "$RESP")"
  a='bin/memokit-roles.sh" list'; b='only the roles it reports as missing are asked'; c='No role table for this tool'
  for w in "$a" "$b" "$c"; do [[ "$l" == *"$w"* ]] || { echo "missing: $w"; false; }; done
  p="${l%%"$a"*}"; q="${l%%"$b"*}"; r="${l%%"$c"*}"
  [ "${#p}" -lt "${#q}" ] && [ "${#q}" -lt "${#r}" ] || { echo "order: list ${#p}, asked ${#q}, role step ${#r}"; false; }
}

# --- upkeep -------------------------------------------------------------------
@test "upkeep entry: resume's frontmatter, gated on either config, one pointer" {
  local f="$MK_REPO/skills/upkeep/SKILL.md" g p
  [ "$(sed -n 1p "$f")" = '---' ]
  [ "$(sed -n 2p "$f")" = 'name: upkeep' ]
  sed -n 3p "$f" | grep -qF "description: $BOTH_DESC"
  sed -n 3p "$f" | grep -qF 'bakım yap'
  [ "$(sed -n 4p "$f")" = '---' ]
  g="$(line_of "$f" 'no `.claude/memokit.json` and no `.memokit/config.json`')"
  p="$(line_of "$f" '${CLAUDE_PLUGIN_ROOT}/core/procedures/upkeep.md')"
  [ -n "$g" ] && [ -n "$p" ] && [ "$g" -lt "$p" ] || { echo "gate $g, pointer $p"; false; }
  [ "$(grep -c 'procedures/upkeep\.md' "$f")" -eq 1 ]
  [ -f "$MK_REPO/core/procedures/upkeep.md" ]
  [ "$(wc -l < "$f" | tr -d ' ')" -le 15 ]
}

# ---- records: one decision, one file (core/procedures/records.md) ------------

@test "records: every flow text that names the decision or pattern file names records.md" {
  local f n=0
  for f in "$MK_REPO/WORKING-MODEL.md" "$MK_REPO"/core/WORKING-MODEL-*.md "$MK_REPO"/core/procedures/*.md \
    "$MK_REPO"/core/procedures/code/*.md "$HOOKS/messages/en.sh" "$HOOKS/messages/tr.sh"; do
    case "${f##*/}" in records.md|roles.md) continue ;; esac
    grep -qE 'docs/(DECISIONS|PATTERNS)\.md' "$f" || continue
    n=$((n + 1))
    grep -qF 'records.md' "$f" || { echo "no records.md: ${f#"$MK_REPO"/}"; false; }
  done
  [ "$n" -ge 9 ] || { echo "only $n files"; false; }
}
@test "records: no flow text writes a row into the decision or pattern file" {
  run grep -rnE 'DECISIONS\.md`? row|[Rr]ow (in|to) `docs/(DECISIONS|PATTERNS)|(DECISIONS|PATTERNS)\.md`? \((date|row)|row for each [a-z ]*decision' \
    "$MK_REPO/WORKING-MODEL.md" "$MK_REPO"/core/WORKING-MODEL-*.md "$MK_REPO/core/procedures" "$MK_REPO/agents" "$MK_REPO/core/agents"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
@test "records: the handoff goes through the committed designs, plans and decisions" {
  local s10
  s10="$(sed -n '/^10\. /,/^11\. /p' "$HAN")"
  holds "$s10" 'Every deferred item has a backlog row' \
    'Go through the designs, plans and decisions committed since the "last updated" date that STATE had at the opening, not only through the conversation.'
}
@test "records: the decision hint names the records text in both languages" {
  for l in en tr; do
    grep '^MK_T_IR_HINT_DECISION=' "$HOOKS/messages/$l.sh" | grep -qF 'core/procedures/records.md' || { echo "$l"; false; }
  done
}
@test "records: handoff step 6 sends decisions and traps to records.md; only LESSONS waits for use" {
  local s6
  s6="$(sed -n '/^6\. /,/^7\. /p' "$HAN")"
  holds "$s6" 'Decisions (`docs/DECISIONS.md`) and new code traps (`docs/PATTERNS.md`) are written as `<core>/procedures/records.md` says.' \
    'Create `docs/LESSONS.md` only if the project already uses it; `docs/BACKLOG.md` is created on first need.'
  lacks "$s6" 'Only create these files'
}
@test "records: triage writes a recurring trap as records.md says, a lesson only where the file is used" {
  grep -qF 'A recurring trap is written as `<core>/procedures/records.md` says (`docs/PATTERNS.md`), or goes to `docs/LESSONS.md` if the project uses it.' "$TRI"
}
@test "records: the handoff names what counts as deferred after the BACKLOG columns" {
  grep -qF '(date | item | why deferred | until when / trigger | source; what counts as deferred: `<core>/procedures/records.md`)' "$HAN"
}
@test "records: the skill record is one decision, written as records.md says" {
  local sec
  sec="$(sed -n '/^## Record/,/^## Search/p' "$MK_REPO/core/procedures/skills.md")"
  holds "$sec" 'One decision, written as `records.md` says'
}
@test "records: parallel keeps every answer, and lanes write no record" {
  local shared sweep never
  shared="$(grep -F 'never count as shared files' "$PAR")"
  holds "$shared" '`docs/DECISIONS.md`' '`docs/decisions/`' '`docs/PATTERNS.md`' '`docs/patterns/`' 'lanes never touch them' \
    'a coder names a new trap in its report and you write the record after the merge'
  sweep="$(grep -F '**Decision sweep.**' "$PAR")"
  holds "$sweep" 'Record each answer in the ledger and in the lane'\''s brief files; one that counts as a decision also goes into the decision log'
  never="$(grep '^- Let a lane write' "$PAR")"
  holds "$never" '`docs/DECISIONS.md`' '`docs/decisions/`' '`docs/PATTERNS.md`' '`docs/patterns/`' \
    'a coder names a new trap in its report and you write the record after the merge'
}

@test "records: discover records a decided row as records.md says and commits docs/decisions/" {
  local f="$MK_REPO/skills/discover/SKILL.md" walk tr_
  walk="$(grep '^- Walk `docs/DECISION-LIST.md`' "$f")"
  holds "$walk" '`${CLAUDE_PLUGIN_ROOT}/core/procedures/records.md`'
  lacks "$walk" 'row in `docs/DECISIONS.md`'
  tr_="$(grep -F 'git add -- ' "$f")"
  holds "$tr_" 'docs/DECISIONS.md docs/decisions/ '
}
@test "records: init sends adopted decisions to records.md and keeps the records out of a docs site" {
  local f="$MK_REPO/skills/init/SKILL.md" mem site
  mem="$(grep '^- Memory sources' "$f")"
  holds "$mem" 'still-current decisions to the decision log, written as `${CLAUDE_PLUGIN_ROOT}/core/procedures/records.md` says'
  site="$(grep -F '`docsSite` non-null' "$f")"
  holds "$site" '`docs/decisions/`' '`docs/patterns/`' '`docs/PATTERNS.md`' \
    '`decisions/`, `patterns/`, `PATTERNS.md`' '`decisions/**`' '`patterns/**`'
  holds "$site" '`docs/archive/`' '`archive/`, `decisions/`' '`archive/**`' \
    '`archive/` likewise, only when the folder does not hold the project'"'"'s own pages.'
  holds "$site" 'mkdocs `exclude_docs` and Jekyll `exclude` take `design/` (likewise `decisions/`, `patterns/` and `archive/`).' \
    'In mkdocs start each pattern with `/` (`/archive/`, `/STATE.md`): without it the pattern also drops pages of that name in deeper folders.'
}
@test "records: the decision list and the AGENTS.md template name the records" {
  local lang
  for lang in en tr; do
    holds "$(grep -F -- '- `decided`' "$MK_REPO/skills/init/templates/DECISION-LIST.$lang.md")" \
      '`docs/decisions/`' '`docs/DECISIONS.md`'
  done
  grep -qxF -- '- `docs/DECISIONS.md`: durable decisions and why; search it, never read it whole.' "$MK_REPO/core/templates/AGENTS.md"
}
@test "records: parallel commits the trap record it writes after a merge, in both places" {
  local l
  for l in "$(grep -F 'never count as shared files' "$PAR")" "$(grep '^- Let a lane write' "$PAR")"; do
    holds "$l" 'you write the record after the merge and commit it with a pathspec'
  done
}
@test "records: the answer to a lane's NEEDS_DECISION is recorded as step 4 says" {
  holds "$(grep -F '`NEEDS_DECISION` → state `needs-decision`' "$PAR")" 'Record the answer (as step 4 says), resume the same coder'
}
@test "records: a docs site keeps the project's own decisions/ and patterns/ pages" {
  holds "$(grep -F '`docsSite` non-null' "$MK_REPO/skills/init/SKILL.md")" \
    'Name and propose `decisions/` and `patterns/` only when the folder does not hold the project'"'"'s own pages.' \
    'Likewise `PATTERNS.md`, only when it is not the project'"'"'s own page.'
}
@test "records: the decision list's exception covers a log in docs/decisions/ too" {
  holds "$(grep -F -- '- `decided`' "$MK_REPO/skills/init/templates/DECISION-LIST.en.md")" \
    '(a project with its own decision log, in `docs/DECISIONS.md` or `docs/decisions/`, goes on with it)'
  holds "$(grep -F -- '- `decided`' "$MK_REPO/skills/init/templates/DECISION-LIST.tr.md")" \
    '(`docs/DECISIONS.md` ya da `docs/decisions/` altında kendi karar kaydı olan projede onunla devam edilir)'
}
