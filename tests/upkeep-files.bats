#!/usr/bin/env bats
load helpers

T=$'\t'
CODE='{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
CONTENT='{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"}}'
TABLE='{"analyst":{"model":"m-a"},"coder":{"model":"m-c"},"reviewer":{"model":"m-r"}}'

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/fake"
  export HOME="$(cd -P "$BATS_TEST_TMPDIR/home" && pwd -P)"
  unset CLAUDE_CONFIG_DIR CODEX_HOME COPILOT_HOME XDG_CONFIG_HOME
  # no real tool command is reached
  local c
  for c in claude codex agy copilot; do
    printf '#!/bin/sh\necho "[]"\n' > "$BATS_TEST_TMPDIR/fake/$c"
    chmod +x "$BATS_TEST_TMPDIR/fake/$c"
  done
  export PATH="$BATS_TEST_TMPDIR/fake:$PATH"
  UPKEEP="$MK_REPO/core/bin/memokit-upkeep.sh"
  REPO="$(cd -P "$MK_REPO" && pwd -P)"
  export ERR="$BATS_TEST_TMPDIR/err"
}

# up ARGS... -- stdout in $output, stderr in the file $ERR.
up() { run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$UPKEEP" "$@"; }
# nowrite COMMAND... -- macOS: no file can be written, so no heredoc either.
nowrite() { sandbox-exec -p '(version 1)(allow default)(deny file-write*)(allow file-write* (literal "/dev/null"))' "$@"; }
scan() { up scan --tool "${1:-claude}" --dir "${2:-$PROJ}"; [ "$status" -eq 0 ] || { echo "status $status: $output"; cat "$ERR"; return 1; }; }

# put FILE [TEXT] -- TEXT (default: one line that names FILE) as FILE.
put() {
  mkdir -p "$(dirname "$1")"
  if [ $# -gt 1 ]; then printf '%s\n' "$2" > "$1"; else printf 'x %s\n' "$1" > "$1"; fi
}
# proj [CONFIG] -- a code project with git; its path holds spaces and Turkish
# letters.
proj() {
  mkdir -p "$BATS_TEST_TMPDIR/proje ş ığ"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/proje ş ığ" && pwd -P)"
  put "$PROJ/.claude/memokit.json" "${1:-$CODE}"
  git -C "$PROJ" init -q
}
content() {
  mkdir -p "$BATS_TEST_TMPDIR/içerik ş"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/içerik ş" && pwd -P)"
  put "$PROJ/.memokit/config.json" "${1:-$CONTENT}"
}
commit() {
  git -C "$PROJ" -c user.email=t@t -c user.name=t add -A
  git -C "$PROJ" -c user.email=t@t -c user.name=t commit -qm c
}

kind() { printf '%s\n' "$output" | awk -F'\t' -v k="$1" '$1 == k'; }
# short -- paths with P (project), H (home) and M (memokit) for the roots.
short() {
  local line
  while IFS= read -r line; do
    line="${line//"$PROJ"/P}"; line="${line//"$HOME"/H}"; line="${line//"$REPO"/M}"
    printf '%s\n' "$line"
  done
}
# files -- "level record tools path" of every file line, sorted.
files() { kind file | awk -F'\t' '{ print $2 " " $3 " " $4 " " $7 }' | short | LC_ALL=C sort; }
is_files() {
  local want got
  want="$(printf '%s\n' "$@" | LC_ALL=C sort)"; got="$(files)"
  [ "$got" = "$want" ] || { printf 'got:\n%s\nwanted:\n%s\n' "$got" "$want"; return 1; }
}
has_line() { printf '%s\n' "$output" | grep -qxF -- "$1" || { printf 'no line: %s\nin:\n%s\n' "$1" "$output"; return 1; }; }
has_note() { kind note | grep -qF -- "$1" || { echo "no note with '$1':"; kind note; return 1; }; }
dead() { kind dead | awk -F'\t' '{ print $2 " " $3 " " $4 }' | short; }

@test "usage errors exit 2" {
  proj
  local a
  for a in '' 'look' 'scan' 'scan --tool claude' 'scan --dir .' 'scan --tool vim --dir .' \
    'scan --tool claude --dir' 'scan --tool claude --dir . more' 'scan --tool claude --dir . --model m' \
    'due --dir .' 'due --model m' 'snooze' 'snooze --dir . --tool claude'; do
    # shellcheck disable=SC2086
    up $a
    [ "$status" -eq 2 ] || { echo "args: $a -> $status"; return 1; }
    [ -z "$output" ]
  done
}

@test "a plain folder and a missing folder exit 3" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  local d
  for d in "$BATS_TEST_TMPDIR/plain" "$BATS_TEST_TMPDIR/absent"; do
    up scan --tool claude --dir "$d"; [ "$status" -eq 3 ]; [ -z "$output" ]
    up due --model m --dir "$d"; [ "$status" -eq 3 ]
    up snooze --dir "$d"; [ "$status" -eq 3 ]
  done
}

@test "a content project is not scanned for copilot or cursor" {
  content
  local t
  for t in copilot cursor; do
    up scan --tool "$t" --dir "$PROJ"
    [ "$status" -eq 3 ] || { echo "$t: $status"; return 1; }
  done
}

@test "a config that cannot be used exits 4 with one line" {
  proj '{"version":'
  up scan --tool claude --dir "$PROJ"
  [ "$status" -eq 4 ]; [ -z "$output" ]; [ "$(wc -l < "$ERR")" -eq 1 ]
  content '{"version":1'
  up scan --tool claude --dir "$PROJ"
  [ "$status" -eq 4 ]; [ "$(wc -l < "$ERR")" -eq 1 ]
}

@test "without jq exit 4 with one line" {
  proj
  local bin
  bin="$(path_without jq)"
  PATH="$bin" up scan --tool claude --dir "$PROJ"
  [ "$status" -eq 4 ]; [ "$(wc -l < "$ERR")" -eq 1 ]
  grep -qF jq "$ERR"
}

@test "project line: code and content, also from a subfolder" {
  proj
  mkdir -p "$PROJ/alt klasör"
  scan claude "$PROJ/alt klasör"
  [ "${lines[0]}" = "project${T}code${T}$PROJ" ]
  content
  mkdir -p "$PROJ/alt"
  scan claude "$PROJ/alt"
  [ "${lines[0]}" = "project${T}content${T}$PROJ" ]
}

@test "due and snooze run" {
  proj
  up due --model '' --dir "$PROJ"
  [ "$status" -eq 0 ]
  up snooze --dir "$PROJ"
  [ "$status" -eq 0 ]
}

@test "claude: every file of its table" {
  proj '{"version":1,"project":{"name":"D","tag":"D"},"sessionStart":{"docs":["docs/ROADMAP.md — roadmap","docs/none.md"]}}'
  mkdir -p "$PROJ/alt"
  put "$PROJ/CLAUDE.md" 'see @imported.md'
  put "$PROJ/imported.md"
  put "$PROJ/.claude/CLAUDE.md"
  put "$PROJ/CLAUDE.local.md"
  put "$PROJ/.claude/rules/a.md"
  put "$PROJ/.claude/rules/deep er/b.md"
  put "$PROJ/.claude/rules/no.txt"
  put "$PROJ/alt/CLAUDE.md"
  put "$PROJ/AGENTS.md"
  put "$BATS_TEST_TMPDIR/CLAUDE.md"
  put "$HOME/.claude/CLAUDE.md"
  put "$HOME/.claude/rules/u/c.md"
  local slug parent
  slug="$(jq -rn --arg p "$PROJ" '$p | gsub("[^A-Za-z0-9]"; "-")')"
  parent="$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)"
  put "$HOME/.claude/projects/$slug/memory/MEMORY.md"
  put "$HOME/.claude/projects/other/memory/MEMORY.md"
  put "$PROJ/.claude/memokit/rules.md"
  put "$PROJ/.claude/memokit/coder.md"
  put "$PROJ/docs/STATE.md"
  put "$PROJ/docs/ROADMAP.md"
  put "$PROJ/GEMINI.md"
  scan claude "$PROJ/alt"
  is_files 'project outside claude P/CLAUDE.md' 'project outside claude P/imported.md' \
    'project outside claude P/.claude/CLAUDE.md' 'project outside claude P/CLAUDE.local.md' \
    'project outside claude P/.claude/rules/a.md' 'project outside claude P/.claude/rules/deep er/b.md' \
    'project outside claude P/alt/CLAUDE.md' "user outside claude $parent/CLAUDE.md" \
    'user outside claude H/.claude/CLAUDE.md' 'user outside claude H/.claude/rules/u/c.md' \
    "user outside claude H/.claude/projects/$slug/memory/MEMORY.md" \
    'project outside claude P/.claude/memokit/rules.md' 'project outside claude P/.claude/memokit/coder.md' \
    'working outside claude P/docs/STATE.md' 'working outside claude P/docs/ROADMAP.md' \
    'memokit outside claude M/WORKING-MODEL.md'
}

@test "claude: AGENTS.md is read only without a CLAUDE.md" {
  proj
  put "$PROJ/AGENTS.md"
  put "$HOME/.claude/CLAUDE.md"
  scan
  is_files 'project outside claude P/AGENTS.md' 'user outside claude H/.claude/CLAUDE.md' \
    'memokit outside claude M/WORKING-MODEL.md'
  put "$PROJ/CLAUDE.local.md"
  scan
  is_files 'project outside claude P/CLAUDE.local.md' 'user outside claude H/.claude/CLAUDE.md' \
    'memokit outside claude M/WORKING-MODEL.md'
}

@test "claude: CLAUDE_CONFIG_DIR moves the user files" {
  proj
  put "$BATS_TEST_TMPDIR/cfg/CLAUDE.md"
  put "$HOME/.claude/CLAUDE.md"
  CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg" scan
  kind file | grep -qF "$BATS_TEST_TMPDIR/cfg/CLAUDE.md"
  [ -z "$(kind file | grep -F "$HOME/.claude/CLAUDE.md")" ]
}

@test "claude: the memory index is that of the main checkout" {
  proj
  commit
  git -C "$PROJ" worktree add -q "$BATS_TEST_TMPDIR/wt" -b lane
  local wt slug
  wt="$(cd -P "$BATS_TEST_TMPDIR/wt" && pwd -P)"
  slug="$(jq -rn --arg p "$PROJ" '$p | gsub("[^A-Za-z0-9]"; "-")')"
  put "$HOME/.claude/projects/$slug/memory/MEMORY.md"
  scan claude "$wt"
  kind file | grep -qF "projects/$slug/memory/MEMORY.md"
}

@test "codex: every file of its table" {
  proj
  mkdir -p "$PROJ/alt/in"
  put "$PROJ/AGENTS.md"
  put "$PROJ/alt/AGENTS.md"
  put "$PROJ/alt/AGENTS.override.md"
  put "$PROJ/alt/in/AGENTS.md"
  put "$PROJ/CLAUDE.md" 'see @imported.md'
  put "$PROJ/imported.md"
  put "$PROJ/alt/CLAUDE.md"
  put "$PROJ/GEMINI.md"
  put "$BATS_TEST_TMPDIR/AGENTS.md"
  put "$HOME/.codex/AGENTS.override.md"
  put "$HOME/.codex/AGENTS.md"
  put "$HOME/.claude/CLAUDE.md"
  put "$PROJ/.claude/memokit/rules.md"
  scan codex "$PROJ/alt/in"
  is_files 'project outside codex P/AGENTS.md' 'project outside codex P/alt/AGENTS.override.md' \
    'project outside codex P/alt/in/AGENTS.md' 'project outside codex P/CLAUDE.md' \
    'user outside codex H/.codex/AGENTS.override.md' \
    'project outside codex P/.claude/memokit/rules.md' 'memokit outside codex M/core/WORKING-MODEL-CODE.md'
  rm "$HOME/.codex/AGENTS.override.md"
  mv "$HOME/.codex" "$BATS_TEST_TMPDIR/codex home"
  CODEX_HOME="$BATS_TEST_TMPDIR/codex home" scan codex
  kind file | grep -qF "$BATS_TEST_TMPDIR/codex home/AGENTS.md"
}

@test "antigravity: every file of its table, with the note" {
  proj
  local f
  for f in AGENTS.md GEMINI.md .agents/AGENTS.md .agents/GEMINI.md .agents/rules/r.md .agents/rules/sub/no.md CLAUDE.md; do
    put "$PROJ/$f"
  done
  for f in AGENTS.md GEMINI.md config/AGENTS.md config/GEMINI.md config/rules/u.md rules/no.md; do
    put "$HOME/.gemini/$f"
  done
  scan antigravity
  is_files 'project outside antigravity P/AGENTS.md' 'project outside antigravity P/GEMINI.md' \
    'project outside antigravity P/.agents/AGENTS.md' 'project outside antigravity P/.agents/GEMINI.md' \
    'project outside antigravity P/.agents/rules/r.md' 'project outside antigravity P/CLAUDE.md' \
    'user outside antigravity H/.gemini/AGENTS.md' 'user outside antigravity H/.gemini/GEMINI.md' \
    'user outside antigravity H/.gemini/config/AGENTS.md' 'user outside antigravity H/.gemini/config/GEMINI.md' \
    'user outside antigravity H/.gemini/config/rules/u.md' 'memokit outside antigravity M/core/WORKING-MODEL-CODE.md'
  has_note 'antigravity'
  has_note 'not measured'
}

@test "copilot: every file of its table" {
  proj
  local f
  for f in AGENTS.md CLAUDE.md .claude/CLAUDE.md GEMINI.md .github/copilot-instructions.md \
    .github/instructions/a.instructions.md .github/instructions/sub/b.instructions.md .github/instructions/no.md; do
    put "$PROJ/$f"
  done
  put "$HOME/.copilot/copilot-instructions.md"
  put "$HOME/.copilot/instructions/x/c.instructions.md"
  put "$HOME/.claude/CLAUDE.md"
  scan copilot
  is_files 'project outside copilot P/AGENTS.md' 'project outside copilot P/CLAUDE.md' \
    'project outside copilot P/.claude/CLAUDE.md' 'project outside copilot P/GEMINI.md' \
    'project outside copilot P/.github/copilot-instructions.md' \
    'project outside copilot P/.github/instructions/a.instructions.md' \
    'project outside copilot P/.github/instructions/sub/b.instructions.md' \
    'user outside copilot H/.copilot/copilot-instructions.md' \
    'user outside copilot H/.copilot/instructions/x/c.instructions.md' \
    'memokit outside copilot M/WORKING-MODEL.md'
  mv "$HOME/.copilot" "$BATS_TEST_TMPDIR/cop"
  COPILOT_HOME="$BATS_TEST_TMPDIR/cop" scan copilot
  kind file | grep -qF "$BATS_TEST_TMPDIR/cop/copilot-instructions.md"
}

@test "cursor: every file of its table, with the note" {
  proj
  local f
  for f in AGENTS.md CLAUDE.md CLAUDE.local.md .grok/rules/g.md .claude/rules/c.md .claude/rules/sub/no.md \
    .cursor/rules/a.mdc .cursor/rules/sub/b.mdc .cursor/rules/no.md; do
    put "$PROJ/$f"
  done
  put "$HOME/.grok/AGENTS.md"
  scan cursor
  is_files 'project outside cursor P/AGENTS.md' 'project outside cursor P/CLAUDE.md' \
    'project outside cursor P/CLAUDE.local.md' 'project outside cursor P/.grok/rules/g.md' \
    'project outside cursor P/.claude/rules/c.md' 'project outside cursor P/.cursor/rules/a.mdc' \
    'project outside cursor P/.cursor/rules/sub/b.mdc' 'user outside cursor H/.grok/AGENTS.md' \
    'memokit outside cursor M/WORKING-MODEL.md'
  has_note 'cursor'
  has_note 'not measured'
}

@test "content project: CONTENT text and STATE, no code overlays" {
  content
  put "$PROJ/AGENTS.md"
  put "$PROJ/docs/STATE.md"
  put "$PROJ/.claude/memokit/rules.md"
  put "$PROJ/CLAUDE.md"
  scan codex
  is_files 'project project codex P/AGENTS.md' 'working project codex P/docs/STATE.md' \
    'memokit outside codex M/core/WORKING-MODEL-CONTENT.md'
}

@test "a second tool with a role table adds its files, one without does not" {
  proj "$(jq -c --argjson t "$TABLE" '.roles = {codex: $t, antigravity: {coder: {model: "x"}}}' <<< "$CODE")"
  put "$PROJ/AGENTS.md"
  put "$PROJ/CLAUDE.md"
  put "$PROJ/GEMINI.md"
  put "$HOME/.codex/AGENTS.md"
  put "$PROJ/.claude/memokit/rules.md"
  scan claude
  is_files 'project outside claude,codex P/CLAUDE.md' 'project outside codex P/AGENTS.md' \
    'user outside codex H/.codex/AGENTS.md' 'project outside claude,codex P/.claude/memokit/rules.md' \
    'memokit outside claude M/WORKING-MODEL.md' 'memokit outside codex M/core/WORKING-MODEL-CODE.md'
}

@test "total: the number of files and their bytes; bytes and lines per file" {
  proj
  printf 'one\ntwo\nthree' > "$PROJ/CLAUDE.md"
  scan
  has_line "file${T}project${T}outside${T}claude${T}13${T}3${T}$PROJ/CLAUDE.md"
  local wm
  wm="$(wc -c < "$REPO/WORKING-MODEL.md" | tr -d ' ')"
  has_line "total${T}2${T}$((13 + wm))"
}

@test "record: tracked is project, ignored and user files are outside" {
  proj
  put "$PROJ/CLAUDE.md"
  put "$PROJ/CLAUDE.local.md"
  put "$PROJ/.gitignore" 'CLAUDE.local.md'
  put "$HOME/.claude/CLAUDE.md"
  commit
  scan
  is_files 'project project claude P/CLAUDE.md' 'project outside claude P/CLAUDE.local.md' \
    'user outside claude H/.claude/CLAUDE.md' 'memokit outside claude M/WORKING-MODEL.md'
}

@test "record: a tracked link to a file outside the project is outside" {
  proj
  put "$HOME/private.md"
  ln -s "$HOME/private.md" "$PROJ/CLAUDE.md"
  commit
  scan
  kind file | grep -qF "project${T}outside${T}claude" || { kind file; false; }
}

@test "record: without git, a file inside the project is project" {
  content
  put "$PROJ/AGENTS.md"
  put "$HOME/.claude/CLAUDE.md"
  put "$PROJ/CLAUDE.md"
  scan
  is_files 'project project claude P/CLAUDE.md' 'user outside claude H/.claude/CLAUDE.md' \
    'memokit outside claude M/core/WORKING-MODEL-CONTENT.md'
}

@test "imports: a chain of 5 stops after 4, a cycle ends, code is not an import" {
  proj
  put "$PROJ/CLAUDE.md" 'see @d/1.md, and @./cycle.md. Not `@span.md`, mail a@mail.md
```
@fenced.md
```'
  put "$PROJ/d/1.md" '@2.md'
  put "$PROJ/d/2.md" '@3.md'
  put "$PROJ/d/3.md" '@4.md'
  put "$PROJ/d/4.md" '@5.md'
  put "$PROJ/d/5.md"
  put "$PROJ/cycle.md" '@CLAUDE.md @cycle.md @d/1.md'
  put "$PROJ/span.md"
  put "$PROJ/mail.md"
  put "$PROJ/fenced.md"
  scan
  is_files 'project outside claude P/CLAUDE.md' 'project outside claude P/d/1.md' 'project outside claude P/d/2.md' \
    'project outside claude P/d/3.md' 'project outside claude P/d/4.md' 'project outside claude P/cycle.md' \
    'memokit outside claude M/WORKING-MODEL.md'
}

@test "dead: a missing path is printed with its line, an existing one is not" {
  proj
  put "$PROJ/CLAUDE.md" 'first
use `~/.claude/skills/graphify/SKILL.md` here'
  put "$HOME/.claude/CLAUDE.md" '[x](gone.md)'
  scan
  [ "$(dead)" = "$(printf 'P/CLAUDE.md 2 ~/.claude/skills/graphify/SKILL.md\nH/.claude/CLAUDE.md 1 gone.md')" ] || { dead; false; }
  put "$HOME/.claude/skills/graphify/SKILL.md"
  put "$HOME/.claude/gone.md"
  scan
  [ -z "$(dead)" ] || { dead; false; }
}

@test "dead: placeholders, globs, names, URLs and fenced paths are not reported" {
  proj
  mkdir -p "$PROJ/docs"
  put "$PROJ/CLAUDE.md" '`<core>/x.md` `docs/*.md` `/bin/l?` `./a?.md` `origin/main` `/memokit:resume` `https://a.b/c` `./a b` `~/$X/y`
`~/{a,b}` `./a|b` `./a…` `plain.md` @types/node @someone, me@docs/none.md
[u](https://a.b/c) [m](mailto:a@b.c) [h](#part) [g](<x y.md>) [s](docs/*.md)
    ~~~
    `./fenced.md` [f](fenced.md) @fenced.md
    ~~~
````text
```
`./still-fenced.md`
````'
  scan
  [ -z "$(dead)" ] || { dead; false; }
}

@test "dead: relative to the file or the root; line and anchor are cut" {
  proj
  put "$PROJ/.claude/rules/r.md" '`src/main.sh:12` [a](beside.md#top) [b](../../root.md) `./root.md` @beside.md
`src/none.sh:12` [a](none.md#top) `../none` `/usr/no/such` `/api/v2` [r](/api/v2) @/api/x.md @src/none.md @~/none.md
two `` ./tick`name `` and [p](none(1).md)'
  put "$PROJ/.claude/rules/beside.md"
  put "$PROJ/root.md"
  put "$PROJ/src/main.sh"
  scan
  local got want
  got="$(dead | awk '{ print $NF }')"
  want="$(printf '%s\n' src/none.sh none.md ../none /usr/no/such src/none.md '~/none.md' './tick`name' 'none(1).md')"
  [ "$(printf '%s\n' "$got" | LC_ALL=C sort)" = "$(printf '%s\n' "$want" | LC_ALL=C sort)" ] || { dead; false; }
}

@test "repeat: same words with other spacing, in the project and in memokit's text" {
  proj
  local same='Always run the whole suite before you commit it.'
  local wm
  local F='```'
  wm="$(LC_ALL=C awk '/^[A-Z]/ && length($0) >= 40 { print; exit }' "$REPO/WORKING-MODEL.md")"
  [ -n "$wm" ]
  put "$PROJ/CLAUDE.md" "- $same
123456789 123456789 123456789 123456789
## A heading that is longer than forty bytes, twice over
| --------------------------- | --------------------------- |
$F
a fenced line that is longer than forty bytes, twice over
$F
$wm
abcdefghi abcdefghi abcdefghi abcdefghij"
  put "$PROJ/.claude/memokit/rules.md" "
  1.   Always run   the whole${T}suite before you commit it.
123456789 123456789 123456789 123456789
abcdefghi abcdefghi abcdefghi abcdefghij
## A heading that is longer than forty bytes, twice over
| --------------------------- | --------------------------- |
$F
a fenced line that is longer than forty bytes, twice over
$F"
  put "$PROJ/.claude/rules/short.md" '123456789 123456789 123456789 12345678'
  scan
  # CLAUDE.md:2 and its copy are 39 bytes, CLAUDE.md:9 and its copy are 40
  [ "$(kind repeat | grep -c "$PROJ/CLAUDE.md")" -eq 3 ] || { kind repeat; false; }
  kind repeat | grep -qF "$PROJ/CLAUDE.md:9${T}$PROJ/.claude/memokit/rules.md:4${T}abcdefghi"
  has_line "repeat${T}$PROJ/CLAUDE.md:1${T}$PROJ/.claude/memokit/rules.md:2${T}$same"
  kind repeat | grep -qF "$PROJ/CLAUDE.md:8${T}$REPO/WORKING-MODEL.md:"
  [ -z "$(kind repeat | grep -F '123456789')" ]
  [ -z "$(kind repeat | grep -F 'longer than forty')" ]
}

@test "repeat: not between two memokit files; the text is cut at 120 characters" {
  proj "$(jq -c --argjson t "$TABLE" '.roles = {codex: $t}' <<< "$CODE")"
  scan claude
  [ -z "$(kind repeat)" ] || { kind repeat; false; }
  local long
  long="$(printf 'ş%.0s' $(seq 1 130))"
  put "$PROJ/CLAUDE.md" "$long
$long"
  scan claude
  local text
  text="$(kind repeat | awk -F'\t' '{ print $4 }')"
  [ "$text" = "$(printf 'ş%.0s' $(seq 1 120))" ] || { echo "$text"; false; }
}

@test "repeat: only between two files that share a tool" {
  proj "$(jq -c --argjson t "$TABLE" '.roles = {antigravity: $t}' <<< "$CODE")"
  local same='Always run the whole suite before you commit it.'
  put "$HOME/.claude/CLAUDE.md" "$same"
  put "$HOME/.gemini/GEMINI.md" "$same"
  scan claude
  kind file | grep -qF "$HOME/.gemini/GEMINI.md"
  [ -z "$(kind repeat)" ] || { kind repeat; false; }
  # the first copy is claude's alone: the two of antigravity still meet
  put "$HOME/.gemini/AGENTS.md" "$same"
  scan claude
  [ "$(kind repeat | wc -l)" -eq 1 ] || { kind repeat; false; }
  has_line "repeat${T}$HOME/.gemini/AGENTS.md:1${T}$HOME/.gemini/GEMINI.md:1${T}$same"
  # one file of claude and one of every tool
  rm "$HOME/.gemini/AGENTS.md" "$HOME/.gemini/GEMINI.md"
  put "$PROJ/.claude/memokit/rules.md" "$same"
  scan claude
  has_line "repeat${T}$HOME/.claude/CLAUDE.md:1${T}$PROJ/.claude/memokit/rules.md:1${T}$same"
}

@test "content: sharedRules inside and outside the root are loaded and judged" {
  content '{"version":1,"kind":"content","project":{"name":"D","tag":"DM"},"sharedRules":["kurallar/iç kural.md","../ortak.md","~/kendi.md","yok.md"]}'
  local same='Always run the whole suite before you commit it.'
  put "$PROJ/kurallar/iç kural.md" "$same
[a](yok-a.md)"
  put "$PROJ/../ortak.md" "$same
[b](yok-b.md)"
  put "$HOME/kendi.md"
  local parent
  parent="$(cd -P "$PROJ/.." && pwd -P)"
  scan codex
  is_files 'project project codex P/kurallar/iç kural.md' "user outside codex $parent/ortak.md" \
    'user outside codex H/kendi.md' 'memokit outside codex M/core/WORKING-MODEL-CONTENT.md'
  [ "$(kind dead | wc -l)" -eq 2 ] || { kind dead; false; }
  has_line "repeat${T}$PROJ/kurallar/iç kural.md:1${T}$parent/ortak.md:1${T}$same"
  # every tool in use, not only the session's
  jq -c --argjson t "$TABLE" '.roles = {claude: $t}' "$PROJ/.memokit/config.json" > "$ERR.cfg"
  cp "$ERR.cfg" "$PROJ/.memokit/config.json"
  scan codex
  kind file | grep -F 'ortak.md' | grep -qF 'codex,claude'
}

@test "STATE is working: counted, never judged" {
  proj
  local same='Always run the whole suite before you commit it.'
  put "$PROJ/CLAUDE.md" "$same
@docs/STATE.md"
  put "$PROJ/docs/STATE.md" "$same"$'\n''`./none.md`'
  scan
  [ -z "$(kind dead)" ]
  [ -z "$(kind repeat)" ]
  is_files 'project outside claude P/CLAUDE.md' 'working outside claude P/docs/STATE.md' \
    'memokit outside claude M/WORKING-MODEL.md'
  [ "$(kind total | awk -F'\t' '{ print $2 }')" -eq 3 ]
}

@test "paths with spaces and Turkish letters are found and printed whole" {
  proj
  put "$PROJ/.claude/rules/kural dosyası.md" '[a](belgeler/yok-şöyle.md) [b](my%20file.md) [c](yok%20dosya.md) @belgeler/çğ.md'
  put "$PROJ/.claude/rules/my file.md"
  put "$PROJ/belgeler/çğ.md"
  scan
  [ "$(dead)" = "$(printf 'P/.claude/rules/kural dosyası.md 1 belgeler/yok-şöyle.md\nP/.claude/rules/kural dosyası.md 1 yok%%20dosya.md')" ] || { dead; false; }
  kind file | grep -qF "$PROJ/.claude/rules/kural dosyası.md"
}

@test "a linked rule file is counted once and noted" {
  proj
  put "$PROJ/AGENTS.md" 'Always run the whole suite before you commit it.'
  ln -s AGENTS.md "$PROJ/CLAUDE.md"
  ln -s nowhere.md "$PROJ/CLAUDE.local.md"
  scan codex
  [ "$(kind file | grep -c "$PROJ")" -eq 1 ] || { kind file; false; }
  [ -z "$(kind repeat)" ]
  has_note "$PROJ/CLAUDE.md is a link"
  scan claude
  has_note "$PROJ/CLAUDE.local.md is a link to a missing file"
}

@test "an unreadable rule file or folder is noted" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  proj
  put "$PROJ/CLAUDE.md"
  put "$PROJ/.claude/rules/locked/a.md"
  chmod 000 "$PROJ/CLAUDE.md" "$PROJ/.claude/rules/locked"
  scan
  chmod 700 "$PROJ/CLAUDE.md" "$PROJ/.claude/rules/locked"
  has_note "$PROJ/CLAUDE.md cannot be read"
  has_note "$PROJ/.claude/rules"
  [ -z "$(kind file | grep -F "$PROJ")" ]
  [ ! -s "$ERR" ] || { cat "$ERR"; false; }
}

@test "a rule file that is not UTF-8 is noted, counted and still read" {
  proj
  printf 'bad \377 byte and `./none.md`\n' > "$PROJ/CLAUDE.md"
  scan
  has_note "$PROJ/CLAUDE.md is not valid UTF-8"
  kind file | grep -qF "$PROJ/CLAUDE.md"
  [ "$(dead)" = 'P/CLAUDE.md 1 ./none.md' ]
}

@test "a tab in a name is printed as a space" {
  proj
  put "$PROJ/.claude/rules/a${T}b.md"
  scan
  [ "$(kind file | grep -F "$PROJ/.claude/rules/a b.md" | awk -F'\t' '{ print NF }')" -eq 7 ]
}

@test "300 rule files are all listed and read, also with 256 descriptors" {
  proj
  mkdir -p "$PROJ/.claude/rules"
  local i
  for ((i = 0; i < 300; i++)); do
    printf '@./none%d.md\n' "$i" > "$PROJ/.claude/rules/r$i.md"
  done
  run "$MK_BASH" -c 'ulimit -n 256; "$0" "$@" 2>"$ERR"' "$MK_BASH" "$UPKEEP" scan --tool claude --dir "$PROJ"
  [ "$status" -eq 0 ] || { echo "status $status"; head "$ERR"; false; }
  [ "$(kind file | grep -c '/rules/r')" -eq 300 ]
  [ "$(kind dead | wc -l)" -eq 300 ]
  [ "$(kind file | awk -F'\t' '$3 != "outside"' | wc -l)" -eq 0 ]
  [ ! -s "$ERR" ]
}

@test "a linked rule file: the note names a target inside the project only" {
  proj
  mkdir -p "$BATS_TEST_TMPDIR/secretproj"
  put "$BATS_TEST_TMPDIR/secretproj/AGENTS.md"
  put "$PROJ/docs/iç kural.md"
  ln -s "$BATS_TEST_TMPDIR/secretproj/AGENTS.md" "$PROJ/CLAUDE.md"
  ln -s 'docs/iç kural.md' "$PROJ/CLAUDE.local.md"
  scan
  has_line "note${T}$PROJ/CLAUDE.md is a link to a file outside the project."
  has_line "note${T}$PROJ/CLAUDE.local.md is a link to docs/iç kural.md."
  lacks "$output" secretproj
}

@test "dead: every %XX of a link is decoded" {
  proj
  put "$PROJ/docs/şema.md"
  put "$PROJ/docs/a(b).md"
  put "$PROJ/docs/x%_ y.md"
  put "$PROJ/docs/lit%41.md"
  put "$PROJ/CLAUDE.md" '[a](docs/%C5%9Fema.md) [b](docs/a%28b%29.md) [c](docs/%c5%9fema.md) [d](docs/yok%28.md) [e](docs/x%_%20y.md) [f](docs/lit%41.md)'
  scan
  [ "$(dead)" = 'P/CLAUDE.md 1 docs/yok%28.md' ] || { dead; false; }
}

@test "dead: more text that is not a path" {
  proj
  mkdir -p "$PROJ/docs" "$PROJ/src"
  put "$PROJ/README.md"
  put "$PROJ/CLAUDE.md" '`docs/YYYY-MM-DD.md` `docs/%s.md` `docs/%d` `docs/[id].md` [a](docs/[id].md) @docs/x].md
`src/a.bats::name` `README.md/AGENTS.md` [b](//cdn.example/y) [c](docs/YYYY.md) [d](docs/%zz.md)'
  scan
  [ -z "$(dead)" ] || { dead; false; }
}

@test "imports are followed from claude's rule files only" {
  proj
  local slug f
  slug="$(jq -rn --arg p "$PROJ" '$p | gsub("[^A-Za-z0-9]"; "-")')"
  put "$PROJ/docs/STATE.md" '@big.md'
  put "$PROJ/.claude/memokit/coder.md" '@../../docs/big2.md'
  put "$HOME/.claude/projects/$slug/memory/MEMORY.md" '@note.md'
  put "$PROJ/docs/big.md"
  put "$PROJ/docs/big2.md"
  put "$HOME/.claude/projects/$slug/memory/note.md"
  put "$PROJ/CLAUDE.md" '@from/a.md'
  put "$PROJ/.claude/CLAUDE.md" '@../from/b.md'
  put "$PROJ/CLAUDE.local.md" '@from/c.md'
  put "$PROJ/.claude/rules/r.md" '@../../from/d.md'
  put "$HOME/.claude/CLAUDE.md" '@e.md'
  put "$HOME/.claude/rules/u.md" '@f.md'
  for f in a b c d; do put "$PROJ/from/$f.md"; done
  put "$HOME/.claude/e.md"
  put "$HOME/.claude/rules/f.txt"
  put "$HOME/.claude/rules/u.md" '@f.txt'
  scan
  [ "$(kind file | grep -cE '(big2?|note)\.md$')" -eq 0 ] || { kind file; false; }
  [ "$(kind file | grep -cE '(from/[abcd]\.md|/e\.md|/f\.txt)$')" -eq 6 ] || { kind file; false; }
}

@test "codex: an empty AGENTS.override.md leaves AGENTS.md in force" {
  proj
  : > "$PROJ/AGENTS.override.md"
  put "$PROJ/AGENTS.md"
  scan codex
  kind file | grep -qF "$PROJ/AGENTS.md"
  lacks "$output" AGENTS.override.md
}

@test "a config that is a link, or in a linked .claude, exits 4" {
  proj
  mv "$PROJ/.claude/memokit.json" "$PROJ/real.json"
  ln -s ../real.json "$PROJ/.claude/memokit.json"
  up scan --tool claude --dir "$PROJ"
  [ "$status" -eq 4 ]
  rm "$PROJ/.claude/memokit.json"
  mv "$PROJ/.claude" "$PROJ/real"
  mv "$PROJ/real.json" "$PROJ/real/memokit.json"
  ln -s real "$PROJ/.claude"
  up scan --tool claude --dir "$PROJ"
  [ "$status" -eq 4 ]
}

@test "CRLF: a fence still closes" {
  proj
  printf '```\r\n`./in.md`\r\n```\r\n`./out.md`\r\n' > "$PROJ/CLAUDE.md"
  scan
  [ "$(dead)" = 'P/CLAUDE.md 4 ./out.md' ] || { dead; false; }
}

@test "a byte order mark does not hide a fence on line 1" {
  proj
  printf '\357\273\277```\n`./in.md`\n```\n`./out.md`\n' > "$PROJ/CLAUDE.md"
  scan
  [ "$(dead)" = 'P/CLAUDE.md 4 ./out.md' ] || { dead; false; }
}

@test "dead: nothing behind a folder that cannot be entered" {
  [ "$(id -u)" -ne 0 ] || skip 'root enters every folder'
  proj
  put "$PROJ/locked/a.md"
  put "$PROJ/CLAUDE.md" '[a](locked/a.md) [b](locked/yok.md) [c](yok.md)'
  chmod 000 "$PROJ/locked"
  scan
  chmod 700 "$PROJ/locked"
  [ "$(dead)" = 'P/CLAUDE.md 1 yok.md' ] || { dead; false; }
}

@test "long lines of link openings do not stall the scan" {
  proj
  LC_ALL=C awk 'BEGIN { s = "A"; while (length(s) < 500000) s = s s
    print "![x](data:image/png;base64," substr(s, 1, 500000) ")"
    for (i = 0; i < 3000; i++) printf "](x "; print ""
    print "[y](yok.md)" }' > "$PROJ/CLAUDE.md"
  SECONDS=0
  scan
  [ "$SECONDS" -lt 15 ] || { echo "$SECONDS s"; false; }
  [ "$(dead)" = 'P/CLAUDE.md 3 yok.md' ]
}

snapshot() {
  find "$PROJ" "$HOME" | LC_ALL=C sort
  find "$PROJ" "$HOME" -type f -exec cksum {} + | LC_ALL=C sort
}

@test "memokit's own text that is not in the install is noted by its file name" {
  proj
  local i="$BATS_TEST_TMPDIR/inst/core"
  mkdir -p "$i/bin" "$i/lib"
  cp "$MK_REPO"/core/bin/memokit-upkeep.sh "$i/bin/"
  cp "$MK_REPO"/core/lib/*.sh "$MK_REPO"/core/lib/*.jq "$i/lib/"
  UPKEEP="$i/bin/memokit-upkeep.sh"
  scan
  has_line "note${T}memokit's WORKING-MODEL.md is not in this install; it is not counted."
}

@test "a scan that may write nowhere gives the same lines" {
  nowrite true 2>/dev/null || skip 'no sandbox-exec here'
  local shared="$BATS_TEST_TMPDIR/içerik ş/a * rules.md"
  content "$(jq -c '.sharedRules = ["a * rules.md", "  two  spaces.md"]' <<< "$CONTENT")"
  put "$shared" '`./none.md`'
  put "$PROJ/  two  spaces.md"
  put "$PROJ/CLAUDE.md" '@./b.md'
  put "$PROJ/b.md" '`./gone.md`'
  scan
  local want="$output"
  [ "$(kind dead | wc -l)" -eq 2 ]
  [ "$(kind file | grep -cF -e 'a * rules.md' -e '  two  spaces.md' -e '/b.md')" -eq 3 ]
  run nowrite "$MK_BASH" "$UPKEEP" scan --tool claude --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ] || { diff <(echo "$want") <(echo "$output"); return 1; }
}

@test "a shared rule that is a pattern stays as text, also beside files that match it" {
  content "$(jq -c '.sharedRules = ["*.md"]' <<< "$CONTENT")"
  put "$PROJ/a.md"
  put "$PROJ/b.md"
  cd "$PROJ"
  scan
  [ -z "$(kind file | grep -E '/[ab]\.md$')" ]
}

@test "scan writes nothing" {
  proj "$(jq -c --argjson t "$TABLE" '.roles = {codex: $t}' <<< "$CODE")"
  put "$PROJ/CLAUDE.md" '`./none.md`'
  put "$HOME/.claude/CLAUDE.md"
  commit
  touch "$PROJ/CLAUDE.md"
  local before
  before="$(snapshot)"
  scan
  [ "$(snapshot)" = "$before" ]
}
