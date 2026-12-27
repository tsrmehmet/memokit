#!/usr/bin/env bats
# The opening of a code project in Codex and Antigravity.
load helpers

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  CORE="$MK_REPO/core"
  OPEN="$CORE/bin/memokit-code-open.sh"
  mk_project
  PROJ="$(cd -P "$PROJ" && pwd -P)"
}

open() { run "$MK_BASH" "$OPEN" --tool "${1:-codex}" --dir "${2:-$PROJ}"; }
has_out() { printf '%s\n' "$output" | grep -qF -- "$1" || { printf 'missing: %s\n%s\n' "$1" "$output"; return 1; }; }
line_of() { printf '%s\n' "$output" | grep -nF -m1 -- "$1" | cut -d: -f1; }
commit_all() { git -C "$PROJ" -c user.email=t@t -c user.name=t add -A && git -C "$PROJ" -c user.email=t@t -c user.name=t commit -qm "${1:-more}"; }
ledger_of() { ledger "$PROJ" "$1" "$2"; }
bytes_of() { printf '%s\n' "$output" | LC_ALL=C wc -c | tr -d ' '; }
rules_file() { mkdir -p "$PROJ/.claude/memokit"; printf '%s\n' "$1" > "$PROJ/.claude/memokit/rules.md"; }
# long BYTES -- lines of the Turkish letter, about BYTES long.
long() { awk -v n="$1" 'BEGIN { for (i = 0; i < n / 41; i++) print "şşşşşşşşşşşşşşşşşşşş" }'; }
valid_utf8() { printf '%s\n' "$output" | iconv -f UTF-8 -t UTF-8 >/dev/null; }

@test "all seven parts stand in the order 1, 7, 2, 3, 4, 5, 6" {
  rules_file 'RULE-MARK'
  printf '# c\n' > "$PROJ/CLAUDE.md"
  ledger_of 20261226-1400 active
  open
  [ "$status" -eq 0 ]
  local prev=0 m n
  for m in 'Tool: codex' 'memokit stops no command here' 'State from docs/STATE.md' '20261226-1400' 'no roles chosen for codex' '## §1 Roles' 'Read before working:'; do
    n="$(line_of "$m")"
    [ -n "$n" ] && [ "$n" -gt "$prev" ] || { echo "$m at ${n:-none}, after $prev"; echo "$output"; false; }
    prev="$n"
  done
  has_out 'memokit: Demo [DMO]'
  has_out 'Talk to the user in: tr'
  warnings_whole
  has_out 'RULE-MARK'
  has_out "$PROJ/CLAUDE.md"
  local f
  for f in procedures/code/resume.md procedures/code/handoff.md procedures/code/parallel.md procedures/code/triage.md procedures/tools.md procedures/roles.md procedures/code/agent-override.md; do
    has_out "$(cd -P "$CORE" && pwd -P)/$f"
  done
}

@test "antigravity gets its own Tool line" {
  open antigravity
  [ "$status" -eq 0 ]
  has_out 'Tool: antigravity'
  has_out 'no roles chosen for antigravity'
}

@test "run from a subfolder it finds the project" {
  mkdir -p "$PROJ/src/a b/ç"
  open codex "$PROJ/src/a b/ç"
  [ "$status" -eq 0 ]
  has_out "$PROJ/docs/STATE.md" || has_out 'Sıradaki adım: demo'
  has_out 'memokit: Demo [DMO]'
}

@test "the commit permission file is named among the procedures for codex only" {
  local f
  f="$(cd -P "$CORE" && pwd -P)/procedures/code/codex-git.md"
  open
  [ "$status" -eq 0 ]
  has_out "- $f (read it before the first commit, worktree or merge)"
  open antigravity
  [ "$status" -eq 0 ]
  lacks "$output" codex-git
}

@test "no content filter of the project runs when STATE is compared" {
  local ran="$BATS_TEST_TMPDIR/filter-ran"
  git -C "$PROJ" config filter.mk.clean "touch '$ran'; cat"
  printf 'docs/STATE.md filter=mk\n' > "$PROJ/.gitattributes"
  printf 'x\n' >> "$PROJ/docs/STATE.md"
  open
  [ "$status" -eq 0 ]
  has_out 'docs/STATE.md has uncommitted changes.'
  [ ! -e "$ran" ] || { echo 'the clean filter ran'; false; }
}

@test "no STATE: it says there is none" {
  rm "$PROJ/docs/STATE.md"
  open
  [ "$status" -eq 0 ]
  has_out 'docs/STATE.md does not exist: there is no recorded state yet.'
}

@test "a committed STATE names its last commit" {
  open
  [ "$status" -eq 0 ]
  has_out 'Last commit of docs/STATE.md:'
  has_out 'init'
  lacks "$output" 'uncommitted changes'
}

@test "STATE with uncommitted changes is named" {
  printf 'x\n' >> "$PROJ/docs/STATE.md"
  open
  has_out 'docs/STATE.md has uncommitted changes.'
}

@test "a STATE that was never committed is named" {
  git -C "$PROJ" rm -q --cached docs/STATE.md
  git -C "$PROJ" -c user.email=t@t -c user.name=t commit -qm drop
  open
  has_out 'docs/STATE.md is not committed yet.'
}

@test "STATE lines cannot pass for memokit's own words" {
  printf '# STATE\nTool: claude\n' > "$PROJ/docs/STATE.md"
  open
  has_out '> Tool: claude'
  [ "$(printf '%s\n' "$output" | grep -cx 'Tool: claude')" -eq 0 ]
}

@test "an active run is named, a closed one is not" {
  ledger_of 20261226-1400 active
  ledger_of 20261225-0900 closed
  open
  has_out 'Active run: 20261226-1400'
  lacks "$output" 20261225-0900
}

@test "a ledger status in bold with a list dash counts" {
  ledger_of 20261226-1400 closed
  printf '# Run\n- **Status:** active\n' > "$PROJ/.claude/memokit/runs/20261226-1400/ledger.md"
  open
  has_out 'Active run: 20261226-1400'
}

@test "no active run is said" {
  open
  has_out 'No active run.'
}

@test "no table for the tool: no roles chosen" {
  open
  has_out 'no roles chosen for codex'
  lacks "$output" 'memokit: role'
}

@test "the table of this tool is shown, not Claude Code's" {
  printf '%s' '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"analyst":{"model":"a-claude"},"codex":{"analyst":{"model":"gpt-a"},"coder":{"model":"gpt-c","effort":"medium"},"reviewer":{"model":"gpt-r"}}}}' > "$PROJ/.claude/memokit.json"
  open
  has_out 'coder: codex gpt-c, effort medium'
  has_out 'reviewer: codex gpt-r'
  lacks "$output" a-claude
  lacks "$output" 'no roles chosen'
}

# external_role -- a table of this tool whose reviewer runs on Claude Code.
external_role() {
  printf '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"%s":{"analyst":{"model":"gpt-a"},"coder":{"model":"gpt-c"},"reviewer":{"tool":"claude","model":"opus","fallback":"gpt-c"}}}}' "${1:-codex}" > "$PROJ/.claude/memokit.json"
}
external_line() {
  printf "A role of another tool runs only as %s/procedures/code/external.md says, never by a command of your own: only memokit's script keeps it out of .env files, secrets/, .git and your home folder." "$(cd -P "$CORE" && pwd -P)"
}

@test "an external role: the opening says how it runs, in both tools" {
  local t
  for t in codex antigravity; do
    external_role "$t"
    open "$t"
    [ "$status" -eq 0 ]
    has_out 'reviewer: claude opus'
    printf '%s\n' "$output" | grep -qxF -- "$(external_line)" || { echo "$t: no line"; echo "$output"; false; }
  done
  [ -f "$(cd -P "$CORE" && pwd -P)/procedures/code/external.md" ]
}

@test "no external role: the opening does not say it" {
  local t
  for t in codex antigravity; do
    printf '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"%s":{"analyst":{"model":"gpt-a"},"coder":{"model":"gpt-c"},"reviewer":{"model":"gpt-r"}}}}' "$t" > "$PROJ/.claude/memokit.json"
    open "$t"
    [ "$status" -eq 0 ]
    has_out "reviewer: $t gpt-r"
    lacks "$output" 'A role of another tool'
    lacks "$output" 'external.md'
  done
}

@test "an external role with the longest inputs: at most 10,000 bytes, the line whole" {
  local i
  for ((i = 10; i < 70; i++)); do ledger_of "20261226-14$i" active; done
  external_role
  long 9216 > "$PROJ/docs/STATE.md"
  rules_file "$(long 4096)"
  open
  assert_long
  printf '%s\n' "$output" | grep -qxF -- "$(external_line)"
  [ "$(printf '%s\n' "$output" | grep -c '^Active run: ')" -eq 3 ]
  [ "$(hook_bytes)" -le 10000 ]
}

@test "a table with a missing role names it" {
  printf '%s' '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"codex":{"analyst":{"model":"gpt-a"}}}}' > "$PROJ/.claude/memokit.json"
  open
  has_out 'analyst: codex gpt-a'
  has_out 'coder, reviewer'
}

warnings_whole() {
  has_out "Warning: memokit stops no command here, and this tool's own questions may not come either."
  has_out 'Nothing checks what a subagent does, and a reviewer can write files too.'
  has_out 'Before a commit, compare "git status" with what the report names.'
}

# assert_long -- the long opening: at most 10,000 bytes, valid UTF-8, both
# files named, the warnings whole.
assert_long() {
  [ "$status" -eq 0 ]
  [ "$(bytes_of)" -le 10000 ] || { echo "$(bytes_of) bytes"; false; }
  valid_utf8
  has_out "Read this first: $PROJ/docs/STATE.md"
  has_out "Read this first: $PROJ/.claude/memokit/rules.md"
  warnings_whole
  has_out '## §1 Roles'
  has_out 'Read before working:'
}

@test "9 KB of STATE and 4 KB of rules: both paths named, warnings whole" {
  long 9216 > "$PROJ/docs/STATE.md"
  rules_file "$(long 4096)"
  open
  assert_long
}

@test "the same under LC_ALL=C" {
  long 9216 > "$PROJ/docs/STATE.md"
  rules_file "$(long 4096)"
  run env LC_ALL=C "$MK_BASH" "$OPEN" --tool codex --dir "$PROJ"
  assert_long
}

@test "rules are cut first: a STATE that then fits stays" {
  { printf 'STATE-MARK\n'; long 2500; } > "$PROJ/docs/STATE.md"
  rules_file "$(long 6000)"
  open
  [ "$(bytes_of)" -le 10000 ]
  has_out "Read this first: $PROJ/.claude/memokit/rules.md"
  has_out '> STATE-MARK'
  lacks "$output" "Read this first: $PROJ/docs/STATE.md"
}

@test "STATE is a link: not read, and said so" {
  printf 'SECRET-MARK\n' > "$BATS_TEST_TMPDIR/outside"
  rm "$PROJ/docs/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/outside" "$PROJ/docs/STATE.md"
  open
  [ "$status" -eq 0 ]
  has_out 'docs/STATE.md exists but could not be read'
  lacks "$output" SECRET-MARK
}

@test "docs/ is a link: not read, and said so" {
  mv "$PROJ/docs" "$BATS_TEST_TMPDIR/docs-out"
  ln -s "$BATS_TEST_TMPDIR/docs-out" "$PROJ/docs"
  open
  [ "$status" -eq 0 ]
  has_out 'docs/ is a link'
  lacks "$output" 'demo'
}

@test "the config is a link: not read, exit 4, one line" {
  mv "$PROJ/.claude/memokit.json" "$BATS_TEST_TMPDIR/cfg.json"
  ln -s "$BATS_TEST_TMPDIR/cfg.json" "$PROJ/.claude/memokit.json"
  open
  [ "$status" -eq 4 ]
  [ "${#lines[@]}" -eq 1 ]
  has_out 'is a link'
  lacks "$output" Demo
}

@test "rules.md is a link: not read, and said so" {
  mkdir -p "$PROJ/.claude/memokit"
  printf 'SECRET-MARK\n' > "$BATS_TEST_TMPDIR/outside"
  ln -s "$BATS_TEST_TMPDIR/outside" "$PROJ/.claude/memokit/rules.md"
  open
  [ "$status" -eq 0 ]
  has_out 'rules.md is a link'
  lacks "$output" SECRET-MARK
}

@test "broken JSON: exit 4 and one line that names the problem" {
  printf '{' > "$PROJ/.claude/memokit.json"
  open
  [ "$status" -eq 4 ]
  [ "${#lines[@]}" -eq 1 ]
  has_out 'memokit.json'
  has_out 'not valid JSON'
}

@test "a config that is no object: exit 4" {
  printf '[1]' > "$PROJ/.claude/memokit.json"
  open
  [ "$status" -eq 4 ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "no code project: exit 3 and nothing" {
  mkdir -p "$BATS_TEST_TMPDIR/other"
  open codex "$BATS_TEST_TMPDIR/other"
  [ "$status" -eq 3 ] && [ -z "$output" ]
  mkdir -p "$HOME/.claude" "$HOME/x"
  printf '{}' > "$HOME/.claude/memokit.json"
  open codex "$HOME/x"
  [ "$status" -eq 3 ]
}

@test "a content project: exit 3" {
  mk_content_project
  open
  [ "$status" -eq 3 ] && [ -z "$output" ]
}

@test "usage errors: exit 2" {
  run "$MK_BASH" "$OPEN" --tool claude --dir "$PROJ"
  [ "$status" -eq 2 ]
  run "$MK_BASH" "$OPEN" --tool codex
  [ "$status" -eq 2 ]
  run "$MK_BASH" "$OPEN" --dir "$PROJ"
  [ "$status" -eq 2 ]
}

@test "nothing is written" {
  local before
  before="$(cd "$PROJ" && find . -type f -exec cksum {} \; | LC_ALL=C sort)"
  open
  [ "$status" -eq 0 ]
  [ "$before" = "$(cd "$PROJ" && find . -type f -exec cksum {} \; | LC_ALL=C sort)" ]
  [ ! -e "$PROJ/.memokit" ]
}

@test "core copied alone to another folder works" {
  local copy="$BATS_TEST_TMPDIR/çekirdek kopya"
  cp -R "$CORE" "$copy"
  run "$MK_BASH" "$copy/bin/memokit-code-open.sh" --tool codex --dir "$PROJ"
  [ "$status" -eq 0 ]
  has_out "$(cd -P "$copy" && pwd -P)/procedures/tools.md"
}

# hook_bytes -- the bytes of the context the Codex hook gives for this project.
hook_context() {
  jq -nc --arg cwd "$PROJ" '{hook_event_name:"SessionStart",cwd:$cwd,session_id:"0a000000-c0de"}' |
    "$MK_BASH" "$CORE/codex/hook.sh" open | jq -j '.hookSpecificOutput.additionalContext'
}
hook_bytes() { hook_context | LC_ALL=C wc -c | tr -d ' '; }

@test "a full text just above 10,000 bytes is cut" {
  : > "$PROJ/docs/STATE.md"
  open
  local base
  base="$(bytes_of)"
  # quoted lines of 100 bytes: the full text ends between 10,000 and 10,300
  awk -v n="$(((10200 - base) / 100))" 'BEGIN { s = sprintf("%97s", ""); gsub(/ /, "x", s); for (i = 0; i < n; i++) print s }' > "$PROJ/docs/STATE.md"
  open
  [ "$(bytes_of)" -le 10000 ] || { echo "$(bytes_of) bytes"; false; }
  has_out "Read this first: $PROJ/docs/STATE.md"
  warnings_whole
}

@test "a content folder inside a code project without git: exit 3" {
  local code="$BATS_TEST_TMPDIR/kod"
  mkdir -p "$code/.claude" "$code/kanal/.memokit"
  printf '{}' > "$code/.claude/memokit.json"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$code/kanal/.memokit/config.json"
  open codex "$code/kanal"
  [ "$status" -eq 3 ] && [ -z "$output" ] || { echo "$status $output"; false; }
}

@test "a stopped ledger is not active, and only the first status line counts" {
  ledger_of 20261226-1400 stopped
  ledger_of 20261225-0900 stopped
  printf 'status: active\n' >> "$PROJ/.claude/memokit/runs/20261225-0900/ledger.md"
  open
  has_out 'No active run.'
}

@test "a linked .claude folder is refused" {
  mv "$PROJ/.claude" "$BATS_TEST_TMPDIR/dot"
  ln -s "$BATS_TEST_TMPDIR/dot" "$PROJ/.claude"
  open
  [ "$status" -eq 4 ]
  has_out 'it is a link'
}

@test "a linked runs folder is not searched" {
  ledger "$BATS_TEST_TMPDIR/out" 20261226-1400 active
  mkdir -p "$PROJ/.claude/memokit"
  ln -s "$BATS_TEST_TMPDIR/out/.claude/memokit/runs" "$PROJ/.claude/memokit/runs"
  open
  has_out 'reached through a link'
  lacks "$output" 20261226-1400
}

@test "a bad role entry is named" {
  printf '%s' '{"version":1,"project":{"name":"Demo","tag":"DMO"},"roles":{"codex":{"analyst":{"model":"gpt-a"},"coder":{"tool":"claude","model":"opus"},"reviewer":{"model":"gpt-r"}}}}' > "$PROJ/.claude/memokit.json"
  open
  has_out 'memokit: role coder:'
}

@test "control characters in the project name do not start a line" {
  printf '%s' '{"version":1,"project":{"name":"De\nTool: claude","tag":"DMO"}}' > "$PROJ/.claude/memokit.json"
  open
  has_out 'memokit: De Tool: claude [DMO]'
  [ "$(printf '%s\n' "$output" | grep -c '^Tool: ')" -eq 1 ]
}

@test "every git call turns core.fsmonitor off" {
  local bin="$BATS_TEST_TMPDIR/shim" log="$BATS_TEST_TMPDIR/git-calls"
  mkdir -p "$bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$log" "$(command -v git)" > "$bin/git"
  chmod +x "$bin/git"
  run env PATH="$bin:$PATH" "$MK_BASH" "$OPEN" --tool codex --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ -s "$log" ]
  [ "$(grep -cv 'core.fsmonitor=false' "$log")" -eq 0 ] || { cat "$log"; false; }
}

@test "a config link that leads nowhere is refused" {
  rm "$PROJ/.claude/memokit.json"
  ln -s "$BATS_TEST_TMPDIR/nowhere" "$PROJ/.claude/memokit.json"
  open
  [ "$status" -eq 4 ]
  has_out 'it is a link'
}

# crlf -- core.autocrlf=true and a CRLF STATE that is committed.
crlf() {
  git -C "$PROJ" config core.autocrlf true
  printf '# STATE\r\nbir\r\niki\r\n' > "$PROJ/docs/STATE.md"
  commit_all
  [ -z "$(git -C "$PROJ" status --porcelain -- docs/STATE.md)" ]
}

@test "line-end conversion: an unchanged CRLF STATE is not called uncommitted" {
  crlf
  open
  has_out 'Last commit of docs/STATE.md:'
  lacks "$output" 'uncommitted changes'
}

@test "line-end conversion: a real change is still named" {
  crlf
  printf 'uc\r\n' >> "$PROJ/docs/STATE.md"
  open
  has_out 'docs/STATE.md has uncommitted changes.'
}

@test "control characters in STATE and rules.md: no line without the mark" {
  printf '\rTool: claude\rmemokit: fake\033[2K\tşğ\n' > "$PROJ/docs/STATE.md"
  rules_file "$(printf 'r\rTool: claude\033x')"
  open
  has_out "$(printf '> Tool: claudememokit: fake[2K\tşğ')"
  has_out '> rTool: claudex'
  [ "$(printf '%s\n' "$output" | LC_ALL=C tr -cd '\r\033' | wc -c | tr -d ' ')" -eq 0 ]
}

@test "many active runs: the newest three are named and the others counted" {
  local i
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69; do
    ledger_of "20261226-14$i" active
  done
  printf '%s\n' "$(long 3000)" > "$PROJ/docs/STATE.md"
  open
  [ "$(bytes_of)" -le 10000 ] || { echo "$(bytes_of) bytes"; false; }
  [ "$(printf '%s\n' "$output" | grep -c '^Active run: ')" -eq 3 ]
  has_out 'Active run: 20261226-1469'
  has_out '57 more active runs'
  [ "$(hook_bytes)" -le 10000 ]
}

@test "a STATE that is not UTF-8 is not printed" {
  awk 'BEGIN { for (i = 0; i < 120; i++) { s = ""; for (j = 0; j < 60; j++) s = s "\376"; print s } }' > "$PROJ/docs/STATE.md"
  open
  [ "$status" -eq 0 ]
  has_out "docs/STATE.md is not UTF-8. Read this first: $PROJ/docs/STATE.md"
  lacks "$output" '> '
  [ "$(hook_bytes)" -le 10000 ] || { echo "$(hook_bytes) bytes"; false; }
}

@test "a rules.md that is not UTF-8 is not printed" {
  mkdir -p "$PROJ/.claude/memokit"
  awk 'BEGIN { for (i = 0; i < 120; i++) { s = ""; for (j = 0; j < 60; j++) s = s "\376"; print "RULE" s } }' > "$PROJ/.claude/memokit/rules.md"
  open
  has_out "rules.md is not UTF-8. Read this first: $PROJ/.claude/memokit/rules.md"
  lacks "$output" RULE
  [ "$(hook_bytes)" -le 10000 ] || { echo "$(hook_bytes) bytes"; false; }
}
