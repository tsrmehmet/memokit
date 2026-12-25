#!/usr/bin/env bats
load helpers

# The procedures under core/procedures/ are read by a model. The command lines
# are taken from the Markdown and run here, so a renamed subcommand or flag
# turns a test red.

setup() {
  PROCS="$MK_REPO/core/procedures"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/çekirdek yolu"
  # a core path with a space and a Turkish letter: an unquoted <core> fails
  ln -s "$MK_REPO/core" "$BATS_TEST_TMPDIR/çekirdek yolu/core"
  export P_CORE="$BATS_TEST_TMPDIR/çekirdek yolu/core"
}

rc() { [ "$status" -eq "$1" ] || { echo "status $status, want $1: $output"; return 1; }; }
has() { grep -qF -- "$2" "$PROCS/$1" || { echo "$1 lacks: $2"; return 1; }; }

# command_of FILE SUBCOMMAND -- the one command line of FILE for SUBCOMMAND.
command_of() {
  local found
  found="$(grep -E "^ *bash \"<core>/bin/[a-z-]+\.sh\" $2( |\$)" "$PROCS/$1")" || { echo "no $2 command in $1" >&2; return 1; }
  [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" -eq 1 ] || { echo "more than one $2 command in $1" >&2; return 1; }
  printf '%s\n' "$found"
}

# run_command FILE SUBCOMMAND -- runs that line with the placeholders filled
# from P_*; a placeholder that is not known here is a failure.
run_command() {
  local line
  line="$(command_of "$1" "$2")" || return 1
  line="$(printf '%s\n' "$line" | sed -e 's/^ *bash //' \
    -e 's|<core>|$P_CORE|g' -e 's|<folder>|$P_DIR|g' -e 's|<tool>|$P_TOOL|g' \
    -e 's|<session id>|$P_ID|g' -e 's|<key>|$P_KEY|g' -e 's|<file>|$P_FILE|g' \
    -e 's|<config file>|$P_CONFIG|g' -e 's|<backup folder>|$P_BACKUP|g' -e 's|<external tool>|$P_EXT|g' -e 's|<model>|$P_MODEL|g' \
    -e 's|<root>|$P_DIR|g' -e 's|<brief>|$P_BRIEF|g' -e 's|<report>|$P_REPORT|g' -e 's|<job folder>|$P_JOB|g' -e 's|<lang>|$P_LANG|g' -e 's|<n>|$P_N|g' -e 's|<table file>|$P_TABLE|g')"
  case "$line" in *'<'*|*'>'*) echo "unknown placeholder: $line"; return 1 ;; esac
  run "$MK_BASH" -c "\"\$0\" $line" "$MK_BASH"
}

# new_folder -- a folder with a space and a Turkish letter, not yet set up.
new_folder() {
  P_DIR="$(mktemp -d "${MK_FIXTMP}/mk içerik ş.XXXXXX")"
  P_DIR="$(cd -P "$P_DIR" && pwd -P)"
  export P_DIR
}

# state NEXT -- another session or a person writes docs/STATE.md of P_DIR.
state() { state_text "$1" > "$P_DIR/docs/STATE.md"; }
state_text() { printf '# STATE\nLeft by: Claude Code · 2026-12-23 10:00\nNext step: %s\n' "$1"; }
# draft NEXT -- what a handoff writes: the draft of P_KEY, at the path begin-write printed.
draft() {
  local f="$P_DIR/.memokit/session/$P_KEY.draft.md"
  printf '%s\n' "$output" | grep -qF -- "$f" || { echo "path not printed: $output"; return 1; }
  state_text "$1" > "$f"
}

@test "the six procedures exist, stay small and say what <core> is" {
  for f in delegate init handoff resume roles tools; do
    [ -f "$PROCS/$f.md" ] || { echo "no $f.md"; false; }
    n="$(wc -c < "$PROCS/$f.md" | tr -d ' ')"
    [ "$n" -le 6144 ] || { echo "$f.md is $n bytes"; false; }
    has "$f.md" '`<core>` is the folder that holds this `procedures/` folder'
  done
}

@test "every script call is a whole command line of the tested shape" {
  run grep -h '<core>/bin/' "$PROCS"/*.md
  rc 0
  bad="$(printf '%s\n' "$output" | grep -vE '^ *bash "<core>/bin/memokit-(state|content-init|roles|worker|saving)\.sh" [a-z-]+( |$)' || true)"
  [ -z "$bad" ] || { echo "$bad"; false; }
  # one test below runs each of these; a new line needs a run of its own
  [ "${#lines[@]}" -eq 14 ] || { echo "${#lines[@]} command lines: $output"; false; }
}

@test "every flag named in a procedure is one a script accepts" {
  flags="$(grep -ohE -- '--[a-z]+' "$PROCS"/*.md | sort -u)"
  [ -n "$flags" ]
  for f in $flags; do
    grep -qE -- "^ *$f\)|= \"$f\"" "$MK_REPO"/core/bin/*.sh || { echo "no script takes $f"; false; }
  done
}

@test "resume.md: the open command runs and gives a session key" {
  mk_content_project
  export P_DIR="$PROJ" P_TOOL=claude P_ID=20261223101500
  run_command resume.md open
  rc 0
  printf '%s\n' "$output" | grep -qx 'Session key: claude-261223101500'
}

@test "handoff.md: begin-write and verify run; the printed merge command works" {
  mk_content_project
  export P_DIR="$PROJ" P_KEY=codex-abc123
  state "first"
  run "$MK_BASH" "$P_CORE/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session abc123
  rc 0
  run_command handoff.md begin-write
  rc 0
  draft "second"
  run_command handoff.md verify
  rc 0
  printf '%s\n' "$output" | grep -qF 'STATE verified'
  # another tool writes: the same begin-write line stops and prints what to run
  state "written by another tool"
  run_command handoff.md begin-write
  rc 5
  printed="$(printf '%s\n' "$output" | sed -n 's/^2\. Run: //p')"
  case "$printed" in *' --merged') ;; *) echo "no merge command: $output"; false ;; esac
  run "$MK_BASH" -c "\"\$0\" ${printed#bash }" "$MK_BASH"
  rc 0
  draft "merged"
  run_command handoff.md verify
  rc 0
}

@test "handoff.md: a merge command that fails is told apart from one that works" {
  mk_content_project
  export P_DIR="$PROJ" P_KEY=codex-abc123
  run "$MK_BASH" "$P_CORE/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session abc123
  rc 0
  state "written by another tool"
  # no backup can be written
  : > "$PROJ/.memokit/backup"
  run_command handoff.md begin-write
  rc 5
  printed="$(printf '%s\n' "$output" | sed -n 's/^2\. Run: //p')"
  run "$MK_BASH" -c "\"\$0\" ${printed#bash }" "$MK_BASH"
  rc 6
  printf '%s\n' "$output" | grep -qF 'Nothing is marked'
}

@test "handoff.md: the saving line runs with the key's own part" {
  mk_content_project
  export P_DIR="$PROJ" P_TOOL=claude P_ID=00000000c0de P_LANG=en P_N=1
  local s="$HOME/.claude/projects/-p/0a000000-0000-7000-8000-00000000c0de" r='{"type":"assistant","message":{"id":"%s","usage":{"input_tokens":%s}}}\n'
  mkdir -p "$s/subagents"
  printf "$r" m1 5000 > "$s.jsonl"
  printf "$r" a1 1000 a2 3000 > "$s/subagents/agent-a000000000000000a.jsonl"
  unset CLAUDE_CONFIG_DIR
  run_command handoff.md --tool
  rc 0
  [ "$output" = "1 subagent · about 2k tokens of context kept out of this session · this session: 5k · 1 external run" ] || { echo "$output"; false; }
}

@test "resume.md: opening again with the key's own part keeps the key and reads the new STATE" {
  mk_content_project
  export P_DIR="$PROJ" P_TOOL=claude P_ID=0a000000-0000-7000-8000-00000000c0de
  state "old step"
  run_command resume.md open
  key="$(printf '%s\n' "$output" | sed -n 's/^Session key: //p')"
  [ "$key" = "claude-00000000c0de" ]
  # another tool hands off meanwhile
  run "$MK_BASH" "$P_CORE/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session abc123
  export P_KEY=codex-abc123
  run_command handoff.md begin-write
  rc 0
  draft "new step"
  run_command handoff.md verify
  rc 0
  export P_ID="${key#claude-}"
  run_command resume.md open
  rc 0
  printf '%s\n' "$output" | grep -qx "Session key: $key"
  printf '%s\n' "$output" | grep -qx 'Next step: new step'
  export P_KEY="$key"
  run_command handoff.md begin-write
  rc 0
}

@test "init.md: the five script commands run in order on a folder with old files" {
  new_folder
  printf '# Rules\nkeep this rule\ndrop this rule\n' > "$P_DIR/CLAUDE.md"
  export P_FILE=CLAUDE.md P_CONFIG="$BATS_TEST_TMPDIR/config ş.json"
  local dropped="$P_DIR/.memokit/init-dropped.txt"
  # the commands must not depend on the working directory
  cd "$BATS_TEST_TMPDIR"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$P_CONFIG"
  run_command init.md inventory
  rc 0
  printf '%s' "$output" | jq -e '.configured == false' >/dev/null
  run_command init.md backup
  rc 0
  export P_BACKUP="$output"
  [ -f "$P_BACKUP/CLAUDE.md" ]
  run_command init.md write-config
  rc 0
  run_command init.md scaffold
  rc 0
  printf 'keep this rule\n# Rules\n' >> "$P_DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$P_DIR/CLAUDE.md"
  : > "$dropped"
  run_command init.md check-lines
  rc 6
  printf '%s\n' "$output" | grep -qF 'drop this rule'
  printf 'drop this rule\n' > "$dropped"
  run_command init.md check-lines
  rc 0
}

@test "init.md: the plan table comes before the writes and every placeholder is named" {
  has init.md 'Show a plan table'
  has init.md 'check-lines'
  table="$(grep -nF -m1 'Show a plan table' "$PROCS/init.md" | cut -d: -f1)"
  first="$(grep -nE -m1 '^ *bash "<core>/bin/[a-z-]+\.sh" (backup|write-config|scaffold) ' "$PROCS/init.md" | cut -d: -f1)"
  [ "$table" -lt "$first" ]
  for p in $(grep -ohE '\{\{[A-Z_]+\}\}' "$MK_REPO"/core/templates/* | sort -u); do
    has init.md "$p"
  done
}

@test "handoff.md: the closing sentences are verbatim" {
  has handoff.md "Handoff güncel, sonraki oturumda 'devam et' demen yeterli."
  has handoff.md "Handoff is up to date — just say 'continue' in the next session."
  has handoff.md 'Handoff TAMAMLANAMADI: <reason>'
  has handoff.md 'Handoff NOT complete: <reason>'
}

@test "handoff.md: the script lines it quotes are ones the script prints" {
  for s in 'last verified STATE kept as' "docs/STATE.md changed since this session's begin-write" \
    'docs/STATE.md does not exist any more' 'there is no draft at' \
    "this session's earlier draft is kept as"; do
    has handoff.md "$s"
    grep -qF -- "$s" "$MK_REPO/core/bin/memokit-state.sh" || { echo "the script does not print: $s"; false; }
  done
}

@test "tool names stay in tools.md, which lists every action" {
  run grep -lE 'PushNotification|AskUserQuestion|Claude Code|Codex' "$PROCS"/*.md
  [ "$output" = "$PROCS/tools.md" ] || { echo "$output"; false; }
  has tools.md PushNotification
  has tools.md AskUserQuestion
  for a in 'ask the user' 'notify the phone' 'list running jobs' 'run a script' 'dispatch a subagent' 'run an external model'; do
    has tools.md "| $a |"
  done
  # the phone step does not exist in Codex
  grep -qE '^\| notify the phone \|.*\| *skip *\|$' "$PROCS/tools.md"
}

@test "tools.md has a filled Antigravity cell in every row" {
  rows="$(grep -E '^\|' "$PROCS/tools.md" | grep -vE '^\|[-|]+\|$')"
  [ "$(printf '%s\n' "$rows" | wc -l | tr -d ' ')" -eq 10 ]
  bad="$(printf '%s\n' "$rows" | awk -F'|' 'NF != 6 || $5 !~ /[^ ]/')"
  [ -z "$bad" ] || { echo "$bad"; false; }
  has tools.md '| Action | Claude Code | Codex | Antigravity |'
  has tools.md '| Value | Claude Code | Codex | Antigravity |'
  has tools.md '`run_command`'
  has tools.md '`invoke_subagent`'
  has tools.md '| `claude` | `codex` | `antigravity` |'
  has tools.md '| `Claude Code` | `Codex` | `Antigravity` |'
  grep -qE '^\| notify the phone \|.*\| *skip *\| *skip *\|$' "$PROCS/tools.md"
  run grep -l 'Antigravity' "$PROCS"/*.md
  [ "$output" = "$PROCS/tools.md" ] || { echo "$output"; false; }
}

@test "tools.md: the subagent's model per tool, and the approval Codex needs for another tool" {
  row="$(grep -E '^\| dispatch a subagent \|' "$PROCS/tools.md")"
  claude="$(printf '%s\n' "$row" | awk -F'|' '{ print $3 }')"
  codex="$(printf '%s\n' "$row" | awk -F'|' '{ print $4 }')"
  agy="$(printf '%s\n' "$row" | awk -F'|' '{ print $5 }')"
  case "$claude" in *'`model`'*) ;; *) echo "$claude"; false ;; esac
  case "$codex" in *'`model`'*) ;; *) echo "$codex"; false ;; esac
  case "$agy" in *'`inherit`'*'`flash`'*'`pro`'*script*) ;; *) echo "$agy"; false ;; esac
  run_row="$(grep -E '^\| run an external model \|' "$PROCS/tools.md")"
  codex="$(printf '%s\n' "$run_row" | awk -F'|' '{ print $4 }')"
  case "$codex" in *'approves each start'*) ;; *) echo "$codex"; false ;; esac
}

@test "delegate.md: the external command runs against a fake and writes the report" {
  local t bin fake c p
  t="$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)"
  bin="$t/bin"; fake="$t/fake"
  mkdir -p "$bin" "$fake" "$HOME/Library/Keychains" "$t/tmproot"
  cp "$MK_REPO/tests/fixtures/worker/claude" "$bin/claude"
  printf '%s' "$fake" > "$bin/fake-dir"
  export PATH="$bin:$PATH" MEMOKIT_TEST_WORKER_DIRS="" MEMOKIT_TEST_TEMP_ROOTS="$t/tmproot"
  new_folder
  export P_EXT=claude P_MODEL=m-1 P_JOB="$P_DIR/.memokit/work/2026-01-02-job"
  export P_BRIEF="$P_JOB.brief.md" P_REPORT="$P_JOB.report.md"
  mkdir -p "$P_JOB"
  printf 'Do the job.\n' > "$P_BRIEF"
  run_command delegate.md run
  rc 0
  printf '%s\n' "$output" | tail -n 1 | jq -e '.exit == 0' >/dev/null
  [ -s "$P_REPORT" ]
}

@test "delegate.md names every exit code of the worker" {
  # every end of a run goes through finish; a bare exit is a usage error or inside a subshell
  codes="$(grep -oE '(^|[ ;{])finish [0-9]' "$MK_REPO/core/bin/memokit-worker.sh" | grep -oE '[0-9]$' | sort -u | tr '\n' ' ')"
  [ "$codes" = "0 3 4 5 6 7 " ] || { echo "the script's codes: $codes"; false; }
  for n in $codes; do
    grep -qE "^\| $n \|" "$PROCS/delegate.md" || { echo "no row for exit $n"; false; }
  done
}

@test "delegate.md: job folders, briefs, fallback, consent and checking" {
  has delegate.md '.memokit/work/<date>-<job>/'
  has delegate.md '.memokit/work/<date>-<job>.brief.md'
  has delegate.md '.memokit/work/<date>-<job>.report.md'
  has delegate.md '.memokit/backup/'
  has delegate.md '"fallback": false'
  has delegate.md 'interrupted'
  has delegate.md 'at most three'
  has delegate.md 'fable'
  has delegate.md '--minutes'
  has delegate.md '--effort'
  has delegate.md '--web'
  has delegate.md 'secrets/'
  has delegate.md "Paid generation, publishing, uploading and deleting still need the user's yes; handing the job out is not a yes."
  has delegate.md '**Check, then accept.** A report is a claim: open the file, look at the clip, run the test.'
  has delegate.md "The job goes to a subagent of your own with the session's model. Tell the user in one line, with the reason."
  has delegate.md 'After a refused project (exit 3), exit 4 or exit 5, do not try that tool again in this session.'
  has delegate.md 'A role with `"fallback": false` (its row says `no fallback`) has none: the job stays open and you tell the user.'
  has delegate.md 'Nobody writes a review of something no one looked at.'
  has delegate.md 'Every brief tells the worker: do this job yourself, start no subagents.'
  has delegate.md '**run an external model**'
  has delegate.md '**dispatch a subagent**'
}

@test "delegate.md: what is closed, the notice before an external run, the stand-in row" {
  has delegate.md "It cannot open the temp"
  has delegate.md 'folders, your home folder outside the project, `.git`, the `secrets/` folder at the top of the project or `.env*`'
  has delegate.md 'files (for `antigravity` those in `node_modules` stay open). A deeper `secrets/` or `.git` folder stays readable.'
  has delegate.md 'do not open a `secrets/` folder at any depth, `.env*` or key files'
  local n c
  has delegate.md '2. First external run of the session: first write the user one line, before the command: `<role> goes to <tool> of <company>` (Anthropic, OpenAI or Google). Then **run a script**.'
  n="$(grep -nF 'First external run of the session' "$PROCS/delegate.md" | cut -d: -f1)"
  c="$(grep -nF 'memokit-worker.sh" run ' "$PROCS/delegate.md" | cut -d: -f1)"
  [ "$n" -lt "$c" ] || { echo "order: $n $c"; false; }
  has delegate.md 'When the opening says `bad role table`, a `session` row may be a stand-in and no choice: `opus`.'
}

@test "delegate.md: each exit row, whole" {
  local row
  while IFS= read -r row; do
    grep -qxF -- "$row" "$PROCS/delegate.md" || { echo "delegate.md lacks the row: $row"; false; }
  done <<'ROWS'
| 0 | the report is written | check it (point 7) |
| 3 | the call or the project is refused | a mistake in the call: correct it and run once more. The project or a path is refused: fallback |
| 4 | the tool or the model cannot be used | fallback |
| 5 | usage limit | fallback |
| 6 | no usable answer | one new run with the same model, then fallback |
| 7 | time limit or interrupted | time limit: fallback. The message says interrupted: no fallback; **ask the user** |
ROWS
}

@test "delegate.md: in a Fable session only a listed role runs on Fable" {
  has delegate.md 'In a session that runs on Fable, a job without a role and every fallback go to `opus`.'
  has delegate.md 'Only a role that the table lists as `fable` or `session` runs on Fable: a listed row is the user'"'"'s choice.'
  has delegate.md 'To move any other job to `fable`, **ask the user** every time.'
  has delegate.md 'No default, fallback or escalation starts it by itself.'
  has delegate.md "A role's model \`session\` means: name no model."
  has delegate.md 'except as "Fable" says'
  has delegate.md 'In a Fable session the model is as "Fable" says.'
}

# fake_clis -- PATH is one folder of links and fakes: no real CLI is reached.
fake_clis() {
  local t bin c p
  t="$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)"
  bin="$t/bin"
  mkdir -p "$bin" "$t/fake" "$HOME/Library/Keychains" "$t/tmproot"
  for c in bash sh cat cp ln mv rm rmdir mkdir mktemp env jq git sed grep tr head tail wc sleep pgrep readlink dirname basename chmod ps awk sort ls cmp find uname date; do
    p="$(command -v "$c")" && ln -s "$p" "$bin/$c"
  done
  cp "$MK_REPO/tests/fixtures/worker/claude" "$MK_REPO/tests/fixtures/worker/codex" "$MK_REPO/tests/fixtures/worker/agy" "$bin/"
  printf '%s' "$t/fake" > "$bin/fake-dir"
  export PATH="$bin" MEMOKIT_TEST_WORKER_DIRS="" MEMOKIT_TEST_TEMP_ROOTS="$t/tmproot"
  unset CODEX_HOME CLAUDE_CONFIG_DIR
}

@test "roles.md: detect runs against fakes and reports the three tools" {
  fake_clis
  new_folder
  run_command roles.md detect
  rc 0
  printf '%s' "$output" | jq -e '[.claude, .codex, .antigravity | .installed] == [true, true, true]' >/dev/null
}

@test "roles.md: list, set and scaffold run on a configured content project" {
  mk_content_project
  export P_DIR="$PROJ" P_TOOL=codex P_TABLE="$BATS_TEST_TMPDIR/tablo ş.json"
  run_command roles.md list
  rc 1
  printf '{"writer":{"model":"session","for":"texts"},"reviewer":{"tool":"antigravity","model":"m-1","fallback":false}}' > "$P_TABLE"
  run_command roles.md set
  rc 0
  run_command roles.md list
  rc 0
  printf '%s\n' "$output" | grep -qF "$(printf 'reviewer\tantigravity\tm-1')"
  run_command roles.md scaffold
  rc 0
  grep -qF '<!-- memokit:orchestrator -->' "$P_DIR/AGENTS.md"
  [ -f "$P_DIR/docs/LESSONS.md" ]
}

@test "roles.md: list and set run on a code project; an unchanged default is written" {
  mk_project
  export P_DIR="$PROJ" P_TOOL=claude P_TABLE="$BATS_TEST_TMPDIR/table.json"
  run_command roles.md list
  rc 1
  [ "$output" = 'missing: analyst, coder, reviewer' ]
  printf '{"analyst":{"model":"session"},"coder":{"model":"session"},"reviewer":{"tool":"codex","model":"m-1","fallback":false}}' > "$P_TABLE"
  run_command roles.md set
  rc 0
  jq -e '(.roles | keys == ["claude"]) and (.roles.claude | keys == ["analyst","coder","reviewer"])' "$PROJ/.claude/memokit.json" >/dev/null
}

@test "roles.md: the order is detect, proposal, consent, list, set" {
  local a b c d e
  a="$(grep -n -m1 'memokit-worker.sh" detect' "$PROCS/roles.md" | cut -d: -f1)"
  b="$(grep -nF -m1 'Propose a table' "$PROCS/roles.md" | cut -d: -f1)"
  c="$(grep -nF -m1 '**Ask the user** to confirm or change' "$PROCS/roles.md" | cut -d: -f1)"
  d="$(grep -n -m1 'memokit-roles.sh" list' "$PROCS/roles.md" | cut -d: -f1)"
  e="$(grep -n -m1 'memokit-roles.sh" set' "$PROCS/roles.md" | cut -d: -f1)"
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] && [ "$d" -lt "$e" ]
}

@test "roles.md: consent, privacy, the meaning of the rows and what stays unwritten" {
  local s
  for s in 'Without a yes to an external role, that role stays with the session'"'"'s own tool.' \
    'Name an installed tool that is not logged in, and go on without it.' \
    'which company gets the project'"'"'s content' \
    'it can read the whole project folder except `.git`, `.env*` files and `secrets/` at its top.' \
    'A `secrets/` or `.git` folder deeper down stays readable, for `antigravity` also `.env*` files in `node_modules`.' \
    'say too that content can leave to the web: search terms, and with `claude` and `antigravity` any address it opens.' \
    'project content can then leave to the web too.' 'In a configured project a role without a yes stays as it was.' \
    '`claude` is Anthropic, `codex` is OpenAI, `antigravity` is Google' \
    'no connected services' 'no temp folder' \
    'A role listed as `fable` or `session` is the user'"'"'s yes for it, also in a session that runs on `fable`.' \
    '`"fallback": false`' 'watching, listening' '`web` only where the job needs it' '`effort` is optional' \
    'with that tool'"'"'s own name as `tool`' 'quota' 'one reason per role' \
    'change nothing without the user'"'"'s yes' \
    'keep every listed role that the user did not change' 'Without a confirmed table, do "Choose" first.' \
    'then do "Choose" for the roles the user wants to change.' 'Every other role stays as it is, an external one too.' \
    'Copy an entry that the config has from there, not from its row' \
    'For a bad entry **ask the user** what it shall be; never write its stand-in or leave it out without their yes.' \
    '`set` replaces the whole table' 'an unchanged default is written too' \
    'creates the missing rule and docs files: tell the user which' \
    'outside the sandbox' 'When it prints no JSON' '`external`' '`why`'; do
    has roles.md "$s"
  done
}

@test "roles.md: no model name and no ranking" {
  run grep -inE 'opus|sonnet|haiku|gpt|gemini|neon|astra|best|strongest|ranking|better than' "$PROCS/roles.md"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  run grep -n 'Fable' "$PROCS/roles.md"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "init.md: git rule, the role step and the offer in a configured project" {
  has init.md '`git` true: say in one line that you take a folder with git as a code project and that the user can correct this.'
  has init.md '`git` false: **ask the user** which kind it is, and recommend `recommend`.'
  has init.md 'offer to change the roles (`roles.md`, next to this file); change nothing without the user'"'"'s yes.'
  has init.md 'do "Choose" of `roles.md`'
  has init.md 'do "Write" of `roles.md`'
  choose="$(grep -nF -m1 'do "Choose" of' "$PROCS/init.md" | cut -d: -f1)"
  table="$(grep -nF -m1 'Show a plan table' "$PROCS/init.md" | cut -d: -f1)"
  cfg="$(grep -n -m1 'memokit-content-init.sh" write-config' "$PROCS/init.md" | cut -d: -f1)"
  writes="$(grep -nF -m1 'do "Write" of' "$PROCS/init.md" | cut -d: -f1)"
  [ "$choose" -lt "$table" ] && [ "$cfg" -lt "$writes" ]
}

@test "tools.md says where code projects are set up" {
  has tools.md 'say that code projects are set up in Claude Code, unless the user says that it is a content project'
}

@test "tools.md says under Code projects what Copilot and Grok Build do" {
  local s part
  part="$(sed -n '/^## Code projects/,$p' "$PROCS/tools.md")"
  for s in 'Copilot and Grok Build' 'In Codex and Antigravity' 'ask the user: in plain text' 'PushNotification unavailable' \
    'run a script' 'name the role'"'"'s model' 'leave the model out' '`copilot`' '`cursor`'; do
    printf '%s\n' "$part" | grep -qF -- "$s" || { echo "missing: $s"; false; }
  done
}

@test "every content init skill is reached by the words for a role change" {
  local f
  for f in skills/init core/skills/init core/codex/skills/init; do
    l="$(sed -n 3p "$MK_REPO/$f/SKILL.md")"
    case "$l" in description:*'change the roles'*'rolleri değiştir'*) ;; *) echo "$f: $l"; false ;; esac
  done
}

@test "init.md: the block in AGENTS.md is a table row and no difference; a replaced link gets it" {
  has init.md 'An existing regular `AGENTS.md` without the block gets the orchestrator block (about 700 bytes; they count toward the 24000).'
  has init.md "memokit's own template, still unchanged (the block aside), is no existing file: never back it up."
  has init.md 'Unchanged means equal to the file of the same name in `<core>/templates/`; in doubt back it up.'
  has init.md 'In `AGENTS.md` the block between the `memokit:orchestrator` markers, with the line break and empty line before it, is no difference.'
  has init.md 'differs from its copy by the rule of step 4'
  has init.md 'If step 6 said that `AGENTS.md` is a link and the table made it a real file, run step 6 again.'
}

@test "resume.md and handoff.md: work goes through delegate.md; left job folders are listed" {
  has resume.md 'delegate.md'
  has handoff.md '.memokit/work/'
  has handoff.md 'Remove one only with the user'
  has handoff.md "The brief, report and log files beside a job folder belong to it: list and remove them together, only with the user's yes."
}

@test "resume.md names the antigravity key prefix" {
  has resume.md '`claude-`, `codex-` or `antigravity-`'
}

@test "procedures name no absolute path, tool variable or file outside core/" {
  run grep -nE '(^|[ "`(])/(Users|home|private|tmp|var|usr|opt)/|\$\{?[A-Z_]{3,}|docs/(specs|plans)|hooks/|skills/|\.\./' "$PROCS"/*.md
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
