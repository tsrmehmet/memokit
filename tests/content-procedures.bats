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
  found="$(grep -E "^ *bash \"<core>/bin/[a-z-]+\.sh\" $2 " "$PROCS/$1")" || { echo "no $2 command in $1" >&2; return 1; }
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
    -e 's|<config file>|$P_CONFIG|g' -e 's|<backup folder>|$P_BACKUP|g')"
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

@test "the four procedures exist, stay small and say what <core> is" {
  for f in init handoff resume tools; do
    [ -f "$PROCS/$f.md" ] || { echo "no $f.md"; false; }
    n="$(wc -c < "$PROCS/$f.md" | tr -d ' ')"
    [ "$n" -le 6144 ] || { echo "$f.md is $n bytes"; false; }
    has "$f.md" '`<core>` is the folder that holds this `procedures/` folder'
  done
}

@test "every script call is a whole command line of the tested shape" {
  run grep -h '<core>/bin/' "$PROCS"/*.md
  rc 0
  bad="$(printf '%s\n' "$output" | grep -vE '^ *bash "<core>/bin/memokit-(state|content-init)\.sh" [a-z-]+ ' || true)"
  [ -z "$bad" ] || { echo "$bad"; false; }
  # one test below runs each of these; a new line needs a run of its own
  [ "${#lines[@]}" -eq 8 ] || { echo "${#lines[@]} command lines: $output"; false; }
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
  for a in 'ask the user' 'notify the phone' 'list running jobs' 'run a script' 'dispatch a subagent'; do
    has tools.md "| $a |"
  done
  # the phone step does not exist in Codex
  grep -qE '^\| notify the phone \|.*\| *skip *\|$' "$PROCS/tools.md"
}

@test "tools.md has a filled Antigravity cell in every row" {
  rows="$(grep -E '^\|' "$PROCS/tools.md" | grep -vE '^\|[-|]+\|$')"
  [ "$(printf '%s\n' "$rows" | wc -l | tr -d ' ')" -eq 9 ]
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

@test "resume.md names the antigravity key prefix" {
  has resume.md '`claude-`, `codex-` or `antigravity-`'
}

@test "procedures name no absolute path, tool variable or file outside core/" {
  run grep -nE '(^|[ "`(])/(Users|home|private|tmp|var|usr|opt)/|\$\{?[A-Z_]{3,}|docs/(specs|plans)|hooks/|skills/|\.\./' "$PROCS"/*.md
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
