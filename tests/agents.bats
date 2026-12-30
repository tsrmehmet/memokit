#!/usr/bin/env bats
load helpers
fm() { sed -n '/^---$/,/^---$/p' "$MK_REPO/agents/$1.md"; }
@test "coder frontmatter" { fm coder | grep -q '^name: coder$'; }
@test "reviewer frontmatter" { fm reviewer | grep -q '^name: reviewer$'; }
@test "agents: no model line" {
  # VS Code cannot start an agent whose model it does not know; the caller names it
  for a in coder reviewer analyst; do
    fm "$a" | grep -q '^name:'
    ! fm "$a" | grep -q '^model:' || { echo "$a has a model line"; false; }
  done
}
# Copilot skips a skill whose unquoted value holds ": " (YAML reads a mapping).
@test "no unquoted frontmatter value holds a colon and a space" {
  seen=0
  for f in "$MK_REPO"/skills/*/SKILL.md "$MK_REPO"/agents/*.md; do
    head -n1 "$f" | grep -qx -- '---' || { echo "$f: no frontmatter"; false; }
    bad="$(awk 'NR == 1 { next } /^---$/ { exit } /^[A-Za-z_-]+: / { v = substr($0, index($0, ": ") + 2); if (v !~ /^["\047]/ && v ~ /: /) print }' "$f")"
    [ -z "$bad" ] || { echo "$f: $bad"; false; }
    seen=$((seen + 1))
  done
  [ "$seen" -ge 10 ]
}
@test "all agents read overlays and report it" {
  for a in coder reviewer analyst; do
    grep -q ".claude/memokit/$a.md" "$MK_REPO/agents/$a.md"
    grep -q 'Okunan ek dosya' "$MK_REPO/agents/$a.md"
    grep -q 'WORKING-MODEL.md §3' "$MK_REPO/agents/$a.md"
  done
}
@test "no project-specific rules" {
  run grep -Eqi 'ROADMAP|KVKK|mockup|/api/v1|secret/' "$MK_REPO/agents/coder.md" "$MK_REPO/agents/reviewer.md" "$MK_REPO/agents/analyst.md"
  [ "$status" -ne 0 ]
}
GATE_DESC='Only in projects that have .claude/memokit.json — '
GATE_STEP='If `.claude/memokit.json` does not exist in the project root, stop'
@test "agents are gated on .claude/memokit.json: description prefix and step 0 before the first step" {
  for a in coder reviewer analyst; do
    f="$MK_REPO/agents/$a.md"
    fm "$a" | grep -qF "description: $GATE_DESC" || { echo "$a: description not gated"; false; }
    g="$(grep -nF "$GATE_STEP" "$f" | head -n1 | cut -d: -f1)"
    s="$(grep -n '^## First step' "$f" | head -n1 | cut -d: -f1)"
    [ -n "$g" ] || { echo "$a: no step 0 gate"; false; }
    [ "$g" -lt "$s" ] || { echo "$a: gate after first step"; false; }
  done
}
@test "bugfix slices are red before green" {
  grep -qF 'Red before green' "$MK_REPO/agents/reviewer.md"
  grep -qF 'red output' "$MK_REPO/agents/coder.md"
  grep -qF 'WORKING-MODEL.md §2' "$MK_REPO/agents/coder.md"
}
@test "both agents point to §7" {
  for a in coder reviewer; do grep -qF 'Temp space (WORKING-MODEL.md §7)' "$MK_REPO/agents/$a.md" || { echo "$a"; false; }; done
  grep -qF 'mutation' "$MK_REPO/agents/reviewer.md"
}
@test "analyst frontmatter" { fm analyst | grep -q '^name: analyst$'; }
@test "analyst reads its overlay and CLAUDE.md in the first step" {
  sec="$(sed -n '/^## First step/,/^## /p' "$MK_REPO/agents/analyst.md")"
  printf '%s' "$sec" | grep -qF '.claude/memokit/analyst.md'
  printf '%s' "$sec" | grep -qF 'CLAUDE.md'
}
@test "analyst is read-only" {
  f="$MK_REPO/agents/analyst.md"
  for w in 'Read-only' 'No Edit' 'no Write' 'no git write commands' 'no package installs' 'no test runs' 'Never decide for the user'; do
    grep -qF "$w" "$f" || { echo "missing: $w"; false; }
  done
}
@test "analyst report fields" {
  f="$MK_REPO/agents/analyst.md"
  for w in '`touches:`' '`depends_on:`' '`risk: high|normal`' '`questions:`' 'WORKING-MODEL.md §2' 'gates.md missing'; do
    grep -qF "$w" "$f" || { echo "missing: $w"; false; }
  done
  for w in security authorization 'tenant isolation' 'personal data' migrations concurrency 'shared libraries' 'cross-service contracts' 'guard/hook code'; do
    grep -qF "$w" "$f" || { echo "risk category missing: $w"; false; }
  done
}
@test "coder returns DONE, NEEDS_DECISION or BLOCKED" {
  f="$MK_REPO/agents/coder.md"
  grep -qF 'Status: DONE | NEEDS_DECISION | BLOCKED' "$f"
  grep -F 'NEEDS_DECISION' "$f" | grep -qF 'exactly one question'
  grep -qF 'lane id and task id' "$f"
  grep '^6\. ' "$f" | grep -qF 'NEEDS_DECISION'
}
@test "coder runs Tier 1 only, in the foreground; Tier 2 is the orchestrator's" {
  r3="$(grep '^3\. ' "$MK_REPO/agents/coder.md")"
  for w in 'Tier 1 only' 'WORKING-MODEL.md §9' 'build' 'unit tests of the touched projects' 'FOREGROUND' 'Never return `DONE` with a red Tier 1' 'report the current Tier-1 state as is' 'never run Tier 2' 'never start, build or recreate a container' 'Testcontainers' 'no integration' 'E2E' 'coverage' 'merge gate' 'explicit approval' 'orchestrator'; do
    printf '%s' "$r3" | grep -qF "$w" || { echo "rule 3 missing: $w"; false; }
  done
}
@test "coder's red-first step is not 'returning red'" {
  r9="$(grep '^9\. ' "$MK_REPO/agents/coder.md")"
  printf '%s' "$r9" | grep -qF 'deliberate'
}
@test "coder takes Tier 1 commands from gates.md and never asks the user when it is missing" {
  f="$MK_REPO/agents/coder.md"
  grep -qF '.claude/memokit/gates.md' "$f"
  grep -qF 'gates.md missing' "$f"
  grep -qF 'never ask the user' "$f"
}
@test "coder reports gate-pending, never done" {
  f="$MK_REPO/agents/coder.md"
  grep -qF 'Tier 1 green — gate-pending' "$f"
  grep -qF 'never claim "done"' "$f"
  run grep -niE '(slice|task|work) (is|as) done|counts as done' "$f"
  [ "$status" -ne 0 ]
}
@test "coder works only in the brief's working directory, no untracked files or secrets" {
  f="$MK_REPO/agents/coder.md"
  grep -qF 'working directory named in your brief' "$f"
  grep -qF 'untracked' "$f"
  grep -qF 'secrets' "$f"
}
@test "SOLID + KISS/YAGNI in coder and reviewer (§8)" {
  for a in coder reviewer; do
    l="$(grep -F 'SOLID' "$MK_REPO/agents/$a.md")"
    for w in KISS YAGNI 'WORKING-MODEL.md §8'; do printf '%s' "$l" | grep -qF "$w" || { echo "$a: $w"; false; }; done
  done
  grep -F 'SOLID' "$MK_REPO/agents/reviewer.md" | grep -qF 'over-engineering'
  grep -F 'SOLID' "$MK_REPO/agents/reviewer.md" | grep -qF 'file:line'
}
@test "reviewer: Fable escalation on security topics" {
  f="$MK_REPO/agents/reviewer.md"
  grep -qF 'ESCALATE: fable' "$f"
  for w in authentication authorization 'tenant isolation' 'personal data' payments secrets cryptography; do grep -qF "$w" "$f" || { echo "$w"; false; }; done
  ! grep -qF 'If you run on Sonnet' "$f" || { echo 'sonnet clause back'; false; }
  ! grep -qF 'ESCALATE: opus' "$f" || { echo 'opus escalation back'; false; }
}
@test "init templates include analyst and gates overlay skeletons" {
  t="$MK_REPO/skills/init/templates"
  grep -qF 'memokit:analyst' "$t/analyst.md"
  grep -qF 'cannot loosen it' "$t/analyst.md"
  for w in '## Tier 1' '## Tier 2' 'only after the user'; do grep -qF "$w" "$t/gates.md" || { echo "gates: $w"; false; }; done
}
@test "fix1 I2/I3: no fallback; gates.md missing or without Tier-1 command -> BLOCKED" {
  f="$MK_REPO/agents/coder.md"
  run grep -F 'test commands from `.claude/memokit/coder.md`' "$f"; [ "$status" -ne 0 ]
  grep '^3\. ' "$f" | grep -qF 'no Tier-1 command, return `BLOCKED` with `gates.md missing`'
  grep -qF 'no Tier-1 command' "$MK_REPO/agents/analyst.md"
}
@test "fix1 I4: reviewer runs only Tier-1 commands, never Tier 2" {
  r1="$(grep '^1\. ' "$MK_REPO/agents/reviewer.md")"
  for w in 'only Tier-1 commands from `.claude/memokit/gates.md`' 'never Tier 2' 'Docker' 'Testcontainers' 'E2E' 'merge gate'; do
    printf '%s' "$r1" | grep -qF "$w" || { echo "missing: $w"; false; }
  done
}
@test "0.7.1: container exec counts as Tier 1 only when the container sees the files under test" {
  r3="$(grep '^3\. ' "$MK_REPO/agents/coder.md")"
  for w in 'exec into an already running dev container' 'sees the files under test' '`BLOCKED` with `container does not see the worktree`'; do printf '%s' "$r3" | grep -qF "$w" || { echo "coder: $w"; false; }; done
  grep '^1\. ' "$MK_REPO/agents/reviewer.md" | grep -qF 'exec into an already running dev container' || { echo reviewer; false; }
  grep -qF 'exec into an already running dev container' "$MK_REPO/skills/init/templates/gates.md" || { echo template; false; }
  run grep -F 'no Docker' "$MK_REPO/skills/init/templates/gates.md"; [ "$status" -ne 0 ]
  grep -F 'execs into a container' "$MK_REPO/core/procedures/code/parallel.md" | grep -qF 'sequentially' || { echo parallel; false; }
}
@test "fix1 I5/M3: analyst read-only covers MCP tools; status without locks" {
  f="$MK_REPO/agents/analyst.md"
  for w in 'every tool, MCP included' 'no ticket comments' 'transitions' 'design-tool edits' 'no messages' 'git --no-optional-locks status'; do
    grep -qF "$w" "$f" || { echo "missing: $w"; false; }
  done
}
@test "fix1 I6: overlays may arrive as text in the brief" {
  for a in coder reviewer analyst; do grep -qF "\`.claude/memokit/$a.md\` if it exists, or its text in your brief" "$MK_REPO/agents/$a.md" || { echo "$a"; false; }; done
  for a in coder analyst; do grep -qF '`.claude/memokit/gates.md` (or its text in your brief)' "$MK_REPO/agents/$a.md" || { echo "$a gates"; false; }; done
}
@test "fix1 minors: temp dir, optional lane id, ESCALATE instead of APPROVE, secret-free Tier 1, §5 list" {
  grep -qF 'except your §7 temp dir' "$MK_REPO/agents/coder.md"
  grep -qF 'lane id and task id from your brief (if given; never invent one)' "$MK_REPO/agents/coder.md"
  grep -F 'ESCALATE' "$MK_REPO/agents/reviewer.md" | grep -qF 'instead of `APPROVE`'
  grep -qF 'without secrets' "$MK_REPO/skills/init/templates/gates.md"
  sed -n '/^## §5/,/^## §6/p' "$MK_REPO/WORKING-MODEL.md" | grep -F '`analyst.md`' | grep -qF '`gates.md`'
}
@test "polish: overlay report line offers brief text; coder overlay holds no test commands" {
  for a in coder reviewer analyst; do
    grep -F '`Overlay read:`' "$MK_REPO/agents/$a.md" | grep -F '`brief text`' | grep -qF '`none (not present)`' || { echo "$a"; false; }
  done
  l="$(grep -F 'Read `.claude/memokit/coder.md`' "$MK_REPO/agents/coder.md")"
  run grep -F 'test commands and' <<<"$l"; [ "$status" -ne 0 ]
  grep -qF 'test commands live in `gates.md`' <<<"$l"
}
@test "0.7.1: Tier 1 stays fast and scoped; whole-repo analysis is Tier 2" {
  grep -qF 'scoped to the touched projects; whole-repo static analysis' "$MK_REPO/skills/init/templates/gates.md"
  grep -qF 'whole-repo static analysis such as a full `phpstan` run goes to Tier 2' "$MK_REPO/skills/init/SKILL.md"
}
@test "0.7.1 review: container exec needs a visibility probe; reviewer states the same condition" {
  r3="$(grep '^3\. ' "$MK_REPO/agents/coder.md")"
  printf '%s' "$r3" | grep -qF 'probe file' || { echo coder; false; }
  grep '^1\. ' "$MK_REPO/agents/reviewer.md" | grep -qF 'sees the files under test' || { echo reviewer; false; }
  run grep -F 'integration/Docker/E2E/coverage' "$MK_REPO/core/procedures/code/resume.md"; [ "$status" -eq 1 ]
}
@test "0.8.1 karpathy: coder surgical changes, ambiguity, simpler path, Assumptions line" {
  r2="$(grep '^2\. ' "$MK_REPO/agents/coder.md")"
  for w in 'reformat' 'rename' 're-comment' 'only what your own change made unused' 'pre-existing dead code' 'in the report'; do
    printf '%s' "$r2" | grep -qiF -- "$w" || { echo "$w"; false; }
  done
  r6="$(grep '^6\. ' "$MK_REPO/agents/coder.md")"
  printf '%s' "$r6" | grep -qF 'two readings' || { echo two; false; }
  printf '%s' "$r6" | grep -qF 'NEEDS_DECISION' || { echo nd; false; }
  printf '%s' "$r6" | grep -qF 'simpler way' || { echo simpler; false; }
  printf '%s' "$r6" | grep -qF 'silently' || { echo silent; false; }
  grep -qF -- '- `Assumptions:`' "$MK_REPO/agents/coder.md"
  printf '%s' "$r2" | grep -qF 'makes wrong is part of the slice: update it' || { echo I1; false; }
  printf '%s' "$r6" | grep -qF 'are not readings; make them and list them under `Assumptions:`' || { echo I2; false; }
  grep -F -- '- `Assumptions:`' "$MK_REPO/agents/coder.md" | grep -qF 'choices the brief left to you' || { echo M3; false; }
}
@test "0.8.1 karpathy: reviewer check 2 traces every changed line to the slice" {
  c2="$(grep '^2\. ' "$MK_REPO/agents/reviewer.md")"
  for w in 'every changed line' 'formatting' 'comment' 'unrequested option' 'deleted pre-existing code the slice did not make unused' 'made wrong is in scope' 'REJECT' 'file:line'; do
    printf '%s' "$c2" | grep -qiF -- "$w" || { echo "$w"; false; }
  done
}
@test "0.8.1 verdicts: reviewer verdict model per finding (Part B goals 1-4, 6)" {
  f="$MK_REPO/agents/reviewer.md"
  for w in '"Severity requires impact."' '"Defense-in-depth gaps are `info`, not defects."' '"A claim about a file you did not read is not a finding."' '"Checklist deviations are not defects unless they break something measured."' '`confirmed`' '`needs_validation`' '`rejected`' 'Validate before merge' 'memokit-findings.sh validate' 'lower-trust principal' 'critical / high / medium / low / info' 'fully defeat an explicit control, or only weaken it'; do
    grep -qF -- "$w" "$f" || { echo "$w"; false; }
  done
  grep -F 'Severity' "$f" | grep -qF 'only on `confirmed`' || { echo sev; false; }
  grep -F 'REJECT' "$f" | grep -qF 'only when a `confirmed` finding must be fixed in the slice' || { echo rej; false; }
  grep -F 'needs_validation' "$f" | grep -qF 'never reject on their own' || { echo nv; false; }
  grep -F 'Checklist deviations' "$f" | grep -qiF 'scope creep' || { echo c2; false; }
}
@test "0.8.1 verdicts: ESCALATE omits the JSON block; Validate before merge is a report section" {
  f="$MK_REPO/agents/reviewer.md"
  grep -F 'ESCALATE' "$f" | grep -qF 'omit the JSON block' || { echo esc; false; }
  grep -F 'Validate before merge' "$f" | grep -qF 'section heading' || { echo head; false; }
  grep -F 'Validate before merge' "$f" | grep -qF 'finding id' || { echo id; false; }
}
@test "reviewer: design check against the design file, REJECT on divergence" {
  f="$MK_REPO/agents/reviewer.md"
  l="$(grep -F '9. **Design conformance' "$f")"
  for s in 'docs/design/' 'REJECT' 'file:line' '`improve-animations`' 'when that skill is available' \
    'a divergence the user approved, recorded as a decision of the project, is not a finding'; do
    printf '%s' "$l" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
  n8="$(grep -n '^8\. \*\*Design quality' "$f" | cut -d: -f1)"; n9="$(grep -n '^9\. \*\*Design conformance' "$f" | cut -d: -f1)"
  [ "$n9" -eq $((n8 + 1)) ]
  grep -F 'Overall verdict' "$f" | grep -qF 'design conformance' || { echo verdict; false; }
}
@test "companion skills: both reviewer texts name improve-animations, not the removed skill" {
  local f
  for f in "$MK_REPO/agents/reviewer.md" "$MK_REPO/core/agents/reviewer.md"; do
    holds "$(grep -F '9. **Design conformance' "$f")" '`improve-animations`' 'when that skill is available'
    lacks "$(cat "$f")" 'review-animations'
  done
}
@test "0.9.0: coder follows superpowers TDD when available" {
  grep -F 'superpowers:test-driven-development' "$MK_REPO/agents/coder.md" | grep -qF 'otherwise' || { echo tdd; false; }
}
@test "0.9.0: init adopt rule replaces superpowers dispatch steps, no cancel-adopt exit for them" {
  l="$(grep -F 'subagent-driven-development' "$MK_REPO/skills/init/SKILL.md")"
  printf '%s' "$l" | grep -qF 'replaced by' || { echo replaced; false; }
  printf '%s' "$l" | grep -qiF 'not a conflict' || { echo conflict; false; }
  printf '%s' "$l" | grep -qiF 'no cancel-adopt' || { echo cancel; false; }
}
@test "0.15.0: reviewer names no model of its own; escalation replaces APPROVE whoever reviews" {
  f="$MK_REPO/agents/reviewer.md"
  run grep -F 'You run on' "$f"; [ "$status" -eq 1 ]
  grep -F 'ESCALATE: fable' "$f" | grep -qF 'instead of `APPROVE`'
}

# Codex and Antigravity load nothing outside core/: the same agent texts there.
body() { awk 'NR == 1 && $0 == "---" { head = 1; next } head && $0 == "---" { head = 0; next } !head' "$1"; }
@test "core/agents: the body of each agent is byte-equal to agents/" {
  for a in coder reviewer analyst; do
    body "$MK_REPO/agents/$a.md" > "$BATS_TEST_TMPDIR/a"
    body "$MK_REPO/core/agents/$a.md" > "$BATS_TEST_TMPDIR/b"
    [ -s "$BATS_TEST_TMPDIR/b" ] || { echo "$a: empty"; false; }
    cmp "$BATS_TEST_TMPDIR/a" "$BATS_TEST_TMPDIR/b" || { echo "$a: bodies differ"; false; }
  done
}
@test "core/agents: the Antigravity frontmatter names the agent, its description and its tools" {
  for pair in 'coder:read_file, edit_file, write_file, run_command, manage_task, send_message' \
              'reviewer:read_file, run_command, manage_task, send_message' 'analyst:read_file, send_message'; do
    a="${pair%%:*}"; f="$MK_REPO/core/agents/$a.md"
    h="$(sed -n '/^---$/,/^---$/p' "$f")"
    printf '%s\n' "$h" | grep -qx "name: memokit-$a"
    [ "$(printf '%s\n' "$h" | grep '^description: ')" = "$(fm "$a" | grep '^description: ')" ] || { echo "$a: description"; false; }
    printf '%s\n' "$h" | grep -qxF "tools: [${pair#*:}]" || { echo "$a: tools"; false; }
    [ "$(printf '%s\n' "$h" | wc -l | tr -d ' ')" -eq 5 ]
  done
}

OVERRIDE="$MK_REPO/core/procedures/code/agent-override.md"
@test "agent override: section numbers mean the short model, no hook, temp folders from mktemp" {
  for w in 'WORKING-MODEL-CODE.md' 'same section numbers' 'No hook enforces anything here' '`mktemp -d`' 'name it in your report'; do
    grep -qF -- "$w" "$OVERRIDE" || { echo "missing: $w"; false; }
  done
}
@test "agent override goes into every brief in Codex and Antigravity" {
  l="$(grep -F 'agent-override.md' "$MK_REPO/core/procedures/code/parallel.md")"
  for w in 'Codex and Antigravity' 'coder, reviewer, analyst' 'WORKING-MODEL-CODE.md'; do
    printf '%s' "$l" | grep -qF -- "$w" || { echo "parallel: $w"; false; }
  done
  for f in resume triage; do
    grep -F 'agent-override.md' "$MK_REPO/core/procedures/code/$f.md" | grep -qF 'Codex and Antigravity' || { echo "$f"; false; }
  done
}
@test "resume: the health script is reported as the opening holds it, or as not run" {
  l="$(grep -F '**Health.**' "$MK_REPO/core/procedures/code/resume.md")"
  printf '%s' "$l" | grep -qF 'what the opening holds'
  printf '%s' "$l" | grep -qF 'say that it was not run'
  lacks "$l" 'the hook already ran it'
}
@test "handoff: where the phone row says skip, nothing is written" {
  s11="$(sed -n '/^11\. /,/^## /p' "$MK_REPO/core/procedures/code/handoff.md")"
  printf '%s' "$s11" | grep -qF 'Where the row says `skip`, write nothing for this step.'
}
@test "records: every agent looks a record up with mk-find first, in both copies" {
  local a d rule='Decisions and traps: when `docs/DECISIONS.md` or `docs/PATTERNS.md` is an index, run `mk-find <word> <word> …` first, alone in its call (2 to 4 short words of your task, or a decision number; no such command: search the index), and never print an index whole. Then open only the records that fit, in one call. A record with no line under it ("changed in part by", "replaced by", "gone") is what holds today: do not search on for later changes. Do not grep or list `docs/archive/` or the record folder of an index; a `docs/decisions/` or `docs/patterns/` without an index is the project'\''s own: search it. No fit: once more with rarer words or neighbouring words in quotes (`mk-find "leave request"`), before you say that no decision exists.'
  for a in coder reviewer analyst; do
    for d in agents core/agents; do
      grep -qF -- "$rule" "$MK_REPO/$d/$a.md" || { echo "$d/$a"; false; }
      lacks "$(cat "$MK_REPO/$d/$a.md")" 'When `docs/PATTERNS.md` is an index'
      lacks "$(cat "$MK_REPO/$d/$a.md")" 'Do not grep or list `docs/decisions/`'
      lacks "$(cat "$MK_REPO/$d/$a.md")" 'No fit: once more with other words.'
    done
  done
}
@test "records: the agent override says how to look a record up without mk-find" {
  for w in 'There is no `mk-find`' 'bash "<core>/bin/memokit-find.sh" <word> …' 'An agent without a shell searches the index and opens the files that fit.'; do
    grep -qF -- "$w" "$OVERRIDE" || { echo "missing: $w"; false; }
  done
}
@test "records: a coder reports a new trap and writes no record, in both copies" {
  local d
  for d in agents core/agents; do
    grep -qF 'Name a new trap in your report; do not write its record.' "$MK_REPO/$d/coder.md" || { echo "$d"; false; }
  done
}
