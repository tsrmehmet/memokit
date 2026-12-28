#!/usr/bin/env bats
load helpers

T=$'\t'
CODE='{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
CONTENT='{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"}}'
MODEL='claude-opus-5-6[1m]'

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/fake"
  export HOME="$(cd -P "$BATS_TEST_TMPDIR/home" && pwd -P)"
  unset CLAUDE_CONFIG_DIR CODEX_HOME COPILOT_HOME XDG_CONFIG_HOME
  local c
  for c in claude codex agy copilot; do
    printf '#!/bin/sh\necho "[]"\n' > "$BATS_TEST_TMPDIR/fake/$c"
    chmod +x "$BATS_TEST_TMPDIR/fake/$c"
  done
  export PATH="$BATS_TEST_TMPDIR/fake:$PATH"
  export TZ=UTC
  UPKEEP="$MK_REPO/core/bin/memokit-upkeep.sh"
  export ERR="$BATS_TEST_TMPDIR/err"
  export MEMOKIT_UPKEEP_NOW
  now 2026-12-28
}

# now DATE [TIME] -- the clock of the script, UTC.
now() { MEMOKIT_UPKEEP_NOW="$(jq -n --arg d "$1T${2:-12:00:00}Z" '$d | fromdate')"; }
# ago N -- the date N days before 2026-12-28.
ago() { jq -rn --argjson n "$1" '("2026-12-28T12:00:00Z" | fromdate) - $n * 86400 | strftime("%Y-%m-%d")'; }

up() { run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$UPKEEP" "$@"; }
# nowrite COMMAND... -- macOS: no file can be written, so no heredoc either.
nowrite() { sandbox-exec -p '(version 1)(allow default)(deny file-write*)(allow file-write* (literal "/dev/null"))' "$@"; }
scan() { up scan --tool claude --dir "$PROJ"; [ "$status" -eq 0 ] || { echo "status $status: $output"; cat "$ERR"; return 1; }; }
due() { up due --model "${1-$MODEL}" --dir "$PROJ"; [ "$status" -eq 0 ] || { echo "status $status"; return 1; }; [ ! -s "$ERR" ] || { cat "$ERR"; return 1; }; }
# is_due TEXT -- due prints exactly TEXT (empty: nothing).
is_due() { [ "$output" = "$1" ] || { printf 'got: %s\nwanted: %s\n' "$output" "$1"; return 1; }; }

trials() { printf '%s\n' "$output" | awk -F'\t' '$1 == "trial"'; }
is_trials() {
  local want got
  want="$([ $# -eq 0 ] || printf '%s\n' "$@" | LC_ALL=C sort)"; got="$(trials | LC_ALL=C sort)"
  [ "$got" = "$want" ] || { printf 'got:\n%s\nwanted:\n%s\n' "$got" "$want"; return 1; }
}
has_note() { printf '%s\n' "$output" | awk -F'\t' '$1 == "note"' | grep -qF -- "$1" || { echo "no note with '$1':"; printf '%s\n' "$output"; return 1; }; }

# proj [CONFIG] -- a code project with git, its config old; its path holds
# spaces and Turkish letters.
proj() {
  mkdir -p "$BATS_TEST_TMPDIR/proje ş ığ/.claude"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/proje ş ığ" && pwd -P)"
  printf '%s\n' "${1:-$CODE}" > "$PROJ/.claude/memokit.json"
  git -C "$PROJ" init -q
  touch -t 202001010000 "$PROJ/.claude/memokit.json"
}
# commit DATE [PATH] -- commits PATH (default: all) at noon of DATE.
commit() {
  git -C "$PROJ" add "${2:--A}"
  GIT_COMMITTER_DATE="$1T12:00:00Z" GIT_AUTHOR_DATE="$1T12:00:00Z" \
    git -C "$PROJ" -c user.email=t@t -c user.name=t commit -qm c
}

# record FILE DATE [MODEL] [STATUS] -- a record with front matter and no trial.
record() {
  mkdir -p "$(dirname "$1")"
  printf -- '---\ndate: %s\nmodel: %s\ntool: claude\nstatus: %s\n---\n# Upkeep %s\n' \
    "$2" "${3:-claude-opus-5-6}" "${4:-open}" "$2" > "$1"
}
# trial FILE N STATE [PLACE] -- appends a trial as the flow writes it.
trial() {
  printf '\n## Trial %s: %s\n- place: \140%s\140\n- watch: the error\n\n\140\140\140\140text\nremoved\n\140\140\140\140\n' \
    "$2" "$3" "${4:-CLAUDE.md:21}" >> "$1"
}
line() { printf 'trial\t%s\t%s\t%s\t%s' "$@"; }
sum() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 cksum && find . | LC_ALL=C sort); }

@test "trials: the running ones of open records, project and user" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md" b="$PROJ/docs/upkeep/2026-12-01-2.md"
  local c="$PROJ/docs/upkeep/2026-11-01.md" u="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$a" 2026-12-01
  trial "$a" 1 running
  trial "$a" 2 closed
  trial "$a" 3 restored
  trial "$a" 4 running 'docs/a b.md:3'
  record "$b" 2026-12-01
  trial "$b" 1 running
  record "$c" 2026-11-01 claude-opus-5-6 closed
  trial "$c" 1 running
  record "$u" 2026-12-02
  trial "$u" 1 running '~/.claude/CLAUDE.md:8'
  record "$PROJ/docs/upkeep/notes.md" 2026-12-01
  trial "$PROJ/docs/upkeep/notes.md" 1 running
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)" "$(line "$a" 4 2026-12-01 'docs/a b.md:3')" \
    "$(line "$b" 1 2026-12-01 CLAUDE.md:21)" "$(line "$u" 1 2026-12-02 '~/.claude/CLAUDE.md:8')"
  [ -z "$(printf '%s\n' "$output" | grep -F 'docs/upkeep' | grep '^note')" ]
}

@test "trials: a heading inside a fence is none" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md"
  record "$a" 2026-12-01
  printf '\n\140\140\140\140text\n\140\140\140\n## Trial 9: running\n\140\140\140\n## Trial 8: running\n\140\140\140\140\n' >> "$a"
  printf '\n~~~\n## Trial 7: running\n~~~\n' >> "$a"
  trial "$a" 1 running
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)"
}

@test "trials: a content project reads its records too" {
  mkdir -p "$BATS_TEST_TMPDIR/içerik ş/.memokit"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/içerik ş" && pwd -P)"
  printf '%s\n' "$CONTENT" > "$PROJ/.memokit/config.json"
  local a="$PROJ/docs/upkeep/2026-12-01.md"
  record "$a" 2026-12-01
  trial "$a" 1 running
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)"
}

@test "trials: a trial without a place still shows" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md"
  record "$a" 2026-12-01
  printf '\n## Trial 1: running\n\n## Trial 2: running\n- place: x.md:1\n' >> "$a"
  scan
  is_trials "$(line "$a" 1 2026-12-01 -)" "$(line "$a" 2 2026-12-01 x.md:1)"
}

@test "trials: records edited by hand give a note, the others still count" {
  proj
  local d="$PROJ/docs/upkeep" good="$PROJ/docs/upkeep/2026-12-01.md"
  record "$good" 2026-12-01
  trial "$good" 1 running
  # no front matter
  printf '# Upkeep\n' > "$d/2026-12-02.md"
  trial "$d/2026-12-02.md" 1 running
  # front matter never closed
  printf -- '---\ndate: 2026-12-03\nstatus: open\n' > "$d/2026-12-03.md"
  # bad date: the day of the file name stands in
  record "$d/2026-12-04.md" 2026-02-30
  trial "$d/2026-12-04.md" 1 running
  # CRLF
  record "$d/2026-12-05.md" 2026-12-05
  trial "$d/2026-12-05.md" 1 running
  awk '{ printf "%s\r\n", $0 }' "$d/2026-12-05.md" > "$d/crlf" && cat "$d/crlf" > "$d/2026-12-05.md"
  # unknown status, unknown trial state, unclosed fence, empty, not a file
  record "$d/2026-12-06.md" 2026-12-06 claude-opus-5-6 done
  trial "$d/2026-12-06.md" 1 running
  record "$d/2026-12-07.md" 2026-12-07
  trial "$d/2026-12-07.md" 1 runing
  record "$d/2026-12-08.md" 2026-12-08
  printf '\n\140\140\140\140text\n' >> "$d/2026-12-08.md"
  : > "$d/2026-12-09.md"
  mkdir "$d/2026-12-10.md"
  scan
  is_trials "$(line "$good" 1 2026-12-01 CLAUDE.md:21)" "$(line "$d/2026-12-04.md" 1 2026-12-04 CLAUDE.md:21)" \
    "$(line "$d/2026-12-05.md" 1 2026-12-05 CLAUDE.md:21)"
  local n
  for n in 02 03 04 05 06 07 08 09 10; do has_note "2026-12-$n.md"; done
}

@test "trials: an unreadable record gives a note" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  proj
  local good="$PROJ/docs/upkeep/2026-12-01.md"
  record "$good" 2026-12-01
  trial "$good" 1 running
  record "$PROJ/docs/upkeep/2026-12-02.md" 2026-12-02
  chmod 000 "$PROJ/docs/upkeep/2026-12-02.md"
  scan
  chmod 600 "$PROJ/docs/upkeep/2026-12-02.md"
  is_trials "$(line "$good" 1 2026-12-01 CLAUDE.md:21)"
  has_note 2026-12-02.md
}

@test "due: first, without any record" {
  proj
  due
  is_due "due${T}first${T}-"
  # a record in ~/.memokit is not one of this project
  record "$HOME/.memokit/upkeep/2026-12-27.md" 2026-12-27
  due
  is_due "due${T}first${T}-"
}

@test "due: a new project is left alone for 14 days, by the first commit of the config" {
  proj
  commit "$(ago 13)"
  due
  is_due ''
  touch -t 202001010000 "$PROJ/.claude/memokit.json"
  now 2026-12-29
  due
  is_due "due${T}first${T}-"
}

@test "due: a later commit of the config does not make the project new" {
  proj
  commit "$(ago 100)"
  printf '%s \n' "$CODE" > "$PROJ/.claude/memokit.json"
  commit "$(ago 1)"
  due
  is_due "due${T}first${T}-"
}

@test "due: without a commit the config's modification time counts" {
  proj
  touch -t "$(ago 13 | tr -d -)1200" "$PROJ/.claude/memokit.json"
  due
  is_due ''
  touch -t "$(ago 14 | tr -d -)1200" "$PROJ/.claude/memokit.json"
  due
  is_due "due${T}first${T}-"
  rm -rf "$PROJ/.git"
  due
  is_due "due${T}first${T}-"
}

@test "due: 59 and 60 days" {
  proj
  record "$PROJ/docs/upkeep/$(ago 59).md" "$(ago 59)"
  due
  is_due ''
  now 2026-12-29
  due
  is_due "due${T}age${T}$(ago 59)"
}

@test "due: the newest record gives the age and the date" {
  proj
  record "$PROJ/docs/upkeep/$(ago 200).md" "$(ago 200)"
  record "$PROJ/docs/upkeep/$(ago 3).md" "$(ago 3)" gpt-6
  due
  is_due ''
  due 'sonnet 5.6'
  is_due "due${T}model${T}$(ago 3)"
}

@test "due: two models that both have a record; an empty id skips the check" {
  proj
  record "$PROJ/docs/upkeep/$(ago 10).md" "$(ago 10)" claude-opus-5-6
  record "$PROJ/docs/upkeep/$(ago 5).md" "$(ago 5)" gpt-6.2-sol
  due
  is_due ''
  due gpt-6.2-sol
  is_due ''
  due ''
  is_due ''
  due claude-fable-1
  is_due "due${T}model${T}$(ago 5)"
}

@test "due: the same model under other spellings" {
  proj
  record "$PROJ/docs/upkeep/$(ago 5).md" "$(ago 5)" 'Opus 5.6'
  local m
  for m in 'claude-opus-5-6[1m]' 'claude-opus-5-6' 'opus-5.6' 'Claude Opus 5.6' 'claude-opus-5-6-20261101' 'OPUS 5 6'; do
    due "$m"
    is_due '' || { echo "id: $m"; return 1; }
  done
  due 'claude-opus-5'
  is_due "due${T}model${T}$(ago 5)"
}

@test "due: the day is the local one" {
  proj
  record "$PROJ/docs/upkeep/2026-10-30.md" 2026-10-30
  # 2026-12-28 23:00 UTC is the 29th in Istanbul: 60 days, not 59
  now 2026-12-28 23:00:00
  due
  is_due ''
  TZ=Europe/Istanbul due
  is_due "due${T}age${T}2026-10-30"
}

@test "snooze: 14 days, then due again" {
  proj
  up snooze --dir "$PROJ"
  [ "$status" -eq 0 ]; [ -z "$output" ]; [ ! -s "$ERR" ]
  local slug
  slug="$(jq -rn --arg p "$PROJ" '$p | gsub("[^A-Za-z0-9]"; "-")')"
  [ "$(cat "$HOME/.memokit/upkeep/snooze/$slug")" = 2027-01-11 ]
  now 2027-01-10
  due
  is_due ''
  now 2027-01-11
  due
  is_due "due${T}first${T}-"
}

@test "snooze: silences every reason; a broken snooze file silences nothing" {
  proj
  record "$PROJ/docs/upkeep/$(ago 90).md" "$(ago 90)"
  up snooze --dir "$PROJ"
  due other-model
  is_due ''
  local f
  f="$(echo "$HOME"/.memokit/upkeep/snooze/*)"
  printf '2099-99-99\n' > "$f"
  due
  is_due "due${T}age${T}$(ago 90)"
  printf '2099-01-01\r\n' > "$f"
  due
  is_due ''
}

@test "snooze: a folder that cannot be written exits 4 with one line" {
  proj
  mkdir -p "$HOME/.memokit"
  : > "$HOME/.memokit/upkeep"
  up snooze --dir "$PROJ"
  [ "$status" -eq 4 ]; [ -z "$output" ]
  [ "$(wc -l < "$ERR")" -eq 1 ]
  grep -q '^memokit: ' "$ERR"
}

@test "due: records edited by hand do not break it, the others count" {
  proj
  local d="$PROJ/docs/upkeep"
  record "$d/$(ago 5).md" "$(ago 5)"
  awk '{ printf "%s\r\n", $0 }' "$d/$(ago 5).md" > "$d/crlf" && cat "$d/crlf" > "$d/$(ago 5).md"
  printf '# none\n' > "$d/$(ago 1).md"
  : > "$d/$(ago 2).md"
  due
  is_due ''
  # a bad date in the front matter: the day of the file name stands in
  record "$d/$(ago 3).md" yesterday new-model
  due new-model
  is_due ''
}

@test "due: nothing and no file, never an upkeep, no ~/.memokit, nothing writable" {
  [ "$(id -u)" -ne 0 ] || skip 'root writes everywhere'
  proj
  commit "$(ago 1)"
  local before
  before="$(sum "$PROJ"; sum "$HOME")"
  chmod -R a-w "$PROJ" "$HOME"
  due
  chmod -R u+w "$PROJ" "$HOME"
  is_due ''
  [ "$(sum "$PROJ"; sum "$HOME")" = "$before" ]
}

@test "due: trouble is silent" {
  proj
  MEMOKIT_UPKEEP_NOW=soon
  due
  is_due ''
  now 2026-12-28
  HOME='' due
  is_due "due${T}first${T}-"
}

@test "trials: a trial heading in another form gives a note and is no trial" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md" h n=0
  record "$a" 2026-12-01
  trial "$a" 1 running
  # lines 14 and on: the place below must not move to trial 1
  for h in '##  Trial 2: running' '## trial 3: running' '## Trial 4 : running' '### Trial 5: running' \
    '## Trial 6 running' '# TRIAL 7' '##Trial 8: running'; do
    printf '\n%s\n- place: \140x.md:1\140\n' "$h" >> "$a"
  done
  printf '\n\140\140\140\140text\n## trial 9 inside\n\140\140\140\140\n## Trials so far\n' >> "$a"
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)"
  n="$(printf '%s\n' "$output" | grep -c 'looks like a trial heading')"
  [ "$n" -eq 7 ] || { echo "$n notes"; printf '%s\n' "$output"; return 1; }
  has_note "$a: line $(grep -n '^### Trial 5' "$a" | cut -d: -f1) "
}

# other N PROJECT -- a running trial in ~/.memokit with its project line.
other() {
  trial "$U" "$1" running "place-$1:1"
  awk -v n="$1" -v p="$2" '{ print } index($0, "- place:") == 1 && index($0, "place-" n ":") { print "- project: " p }' \
    "$U" > "$U.new" && cat "$U.new" > "$U"
}

@test "trials: in ~/.memokit those of this project are listed, of others only counted" {
  proj
  U="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$U" 2026-12-02
  local bt=$'\140'
  mkdir -p "$BATS_TEST_TMPDIR/secret-other"
  ln -s "$PROJ" "$BATS_TEST_TMPDIR/linked"
  other 1 "$bt$PROJ$bt"
  other 2 "$bt$PROJ/$bt  "
  other 3 "$bt$BATS_TEST_TMPDIR/linked$bt"
  other 4 "$bt$BATS_TEST_TMPDIR/secret-other$bt"
  other 5 "$bt$BATS_TEST_TMPDIR/secret-gone$bt"
  trial "$U" 6 running
  # closed ones are not counted
  other 7 "$bt$BATS_TEST_TMPDIR/secret-other$bt"
  awk '{ sub(/^## Trial 7: running/, "## Trial 7: closed"); print }' "$U" > "$U.new" && cat "$U.new" > "$U"
  scan
  is_trials "$(line "$U" 1 2026-12-02 place-1:1)" "$(line "$U" 2 2026-12-02 place-2:1)" \
    "$(line "$U" 3 2026-12-02 place-3:1)" "$(line "$U" 6 2026-12-02 CLAUDE.md:21)"
  printf '%s\n' "$output" | grep -qxF "note${T}2 running trials of other projects are not listed; they count towards the five."
  if printf '%s\n' "$output" | grep -qE 'secret-|place-[457]'; then printf '%s\n' "$output"; return 1; fi
}

@test "trials: one hidden trial, a closed record of another project, and project records" {
  proj
  U="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$U" 2026-12-02
  other 1 /nowhere/secret-a
  local c="$HOME/.memokit/upkeep/2026-12-03.md" a="$PROJ/docs/upkeep/2026-12-01.md"
  record "$c" 2026-12-03 m closed
  U="$c"
  other 2 /nowhere/secret-b
  record "$a" 2026-12-01
  U="$a"
  other 3 /nowhere/else
  scan
  is_trials "$(line "$a" 3 2026-12-01 place-3:1)"
  has_note '1 running trial of another project is not listed; it counts towards the five.'
}

@test "trials: both record folders unreadable, two notes" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  proj
  mkdir -p "$PROJ/docs/upkeep" "$HOME/.memokit/upkeep"
  chmod 000 "$PROJ/docs/upkeep" "$HOME/.memokit/upkeep"
  scan
  chmod 700 "$PROJ/docs/upkeep" "$HOME/.memokit/upkeep"
  has_note "$PROJ/docs/upkeep cannot be read"
  has_note "$HOME/.memokit/upkeep cannot be read"
}

@test "trials: a date after today gives a note and the name's date is used" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md" b="$PROJ/docs/upkeep/2062-01-01.md"
  record "$a" 2062-12-01
  trial "$a" 1 running
  record "$b" 2062-01-01
  trial "$b" 1 running
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)"
  has_note "$a has a date after today; the one of its name is used."
  has_note "$b has a date after today; it is not counted"
}

@test "due: a date after today does not switch the age reminder off" {
  proj
  record "$PROJ/docs/upkeep/$(ago 90).md" 2062-12-01
  record "$PROJ/docs/upkeep/2062-01-01.md" 2062-01-01
  due
  is_due "due${T}age${T}$(ago 90)"
}

@test "due: the newest record wins, whatever its name" {
  proj
  record "$PROJ/docs/upkeep/2026-09-01.md" 2026-10-01
  record "$PROJ/docs/upkeep/2026-10-02.md" 2026-12-20
  record "$PROJ/docs/upkeep/2026-12-25.md" 2026-09-15
  due other
  is_due "due${T}model${T}2026-12-20"
}

@test "due: an unreadable docs/upkeep is silent" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  proj
  mkdir -p "$PROJ/docs/upkeep"
  chmod 000 "$PROJ/docs/upkeep"
  due
  chmod 700 "$PROJ/docs/upkeep"
  is_due ''
}

@test "due: writes nothing where it could, for every answer" {
  proj
  commit "$(ago 100)"
  # same_after WANTED [MODEL]
  same_after() {
    local before after
    before="$(sum "$PROJ"; sum "$HOME")"
    due "${2:-$MODEL}" || return 1
    after="$(sum "$PROJ"; sum "$HOME")"
    is_due "$1" || return 1
    [ "$before" = "$after" ] || { echo "written: $1"; diff <(echo "$before") <(echo "$after"); return 1; }
  }
  same_after "due${T}first${T}-"
  record "$PROJ/docs/upkeep/$(ago 5).md" "$(ago 5)"
  same_after "due${T}model${T}$(ago 5)" other
  same_after ''
  rm "$PROJ/docs/upkeep/$(ago 5).md"
  record "$PROJ/docs/upkeep/$(ago 90).md" "$(ago 90)"
  same_after "due${T}age${T}$(ago 90)"
  up snooze --dir "$PROJ"
  same_after ''
  rm -r "$HOME/.memokit" "$PROJ/docs"
  git -C "$PROJ" update-ref -d HEAD
  touch "$PROJ/.claude/memokit.json"
  now "$(date -u +%Y-%m-%d)"
  same_after ''
}

@test "due: a treeless partial clone fetches and writes nothing" {
  proj
  commit "$(ago 100)"
  printf 'x\n' > "$PROJ/other"
  commit "$(ago 50)"
  git -C "$PROJ" config uploadpack.allowFilter true
  # a space in the origin's path and git ignores the filter
  local origin="$BATS_TEST_TMPDIR/origin" before
  mv "$PROJ" "$origin"
  git clone --no-local --filter=tree:0 "file://$origin" "$BATS_TEST_TMPDIR/clone" -q
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/clone" && pwd -P)"
  touch -t 202001010000 "$PROJ/.claude/memokit.json"
  before="$(sum "$PROJ")"
  due
  # the log fails, so the modification time counts
  is_due "due${T}first${T}-"
  [ "$(sum "$PROJ")" = "$before" ]
}

@test "trials and due: the same when nothing can be written" {
  nowrite true 2>/dev/null || skip 'no sandbox-exec here'
  proj
  local a="$PROJ/docs/upkeep/2026-09-01.md" want
  record "$a" 2026-09-01
  trial "$a" 1 running '* a  b'
  printf '\n## Trial 2: running\n' >> "$a"
  scan
  want="$output"
  is_trials "$(line "$a" 1 2026-09-01 '* a  b')" "$(line "$a" 2 2026-09-01 -)"
  run nowrite "$MK_BASH" "$UPKEEP" scan --tool claude --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ] || { diff <(echo "$want") <(echo "$output"); return 1; }
  run nowrite "$MK_BASH" "$UPKEEP" due --model "$MODEL" --dir "$PROJ"
  [ "$status" -eq 0 ]
  is_due "due${T}age${T}2026-09-01"
}

# subproj TOP -- a code project in the subfolder "uygulama ş" of the git
# repository TOP.
subproj() {
  mkdir -p "$1/uygulama ş/.claude"
  git -C "$1" init -q
  PROJ="$(cd -P "$1/uygulama ş" && pwd -P)"
  printf '%s\n' "$CODE" > "$PROJ/.claude/memokit.json"
}

# main_record MAIN -- a trial of each: MAIN, the path of the main checkout, the
# project root and another project that exists.
main_record() {
  local bt=$'\140'
  mkdir -p "$BATS_TEST_TMPDIR/secret-other"
  U="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$U" 2026-12-02
  other 1 "$bt$1$bt"
  other 2 "$bt$PROJ$bt"
  other 3 "$bt$BATS_TEST_TMPDIR/secret-other$bt"
}

# main_listed -- the trials of main_record that are this project's.
main_listed() {
  is_trials "$(line "$U" 1 2026-12-02 place-1:1)" "$(line "$U" 2 2026-12-02 place-2:1)"
  has_note '1 running trial of another project is not listed; it counts towards the five.'
  if printf '%s\n' "$output" | grep -qE 'secret-|place-3'; then printf '%s\n' "$output"; return 1; fi
}

@test "trials: a project in a subfolder lists the one that names the main checkout" {
  mkdir -p "$BATS_TEST_TMPDIR/depo ğ"
  local main
  main="$(cd -P "$BATS_TEST_TMPDIR/depo ğ" && pwd -P)"
  subproj "$main"
  main_record "$main"
  scan
  main_listed
}

@test "trials: a linked worktree lists the one that names the main checkout" {
  proj
  local main="$PROJ"
  commit "$(ago 100)"
  git -C "$main" worktree add -q "$BATS_TEST_TMPDIR/ağaç" -b side
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/ağaç" && pwd -P)"
  main_record "$main"
  scan
  main_listed
}

@test "trials: a project line in another form hides the trial, noted by line only" {
  proj
  U="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$U" 2026-12-02
  local v="$BATS_TEST_TMPDIR/secret-other" form n=0 at
  for form in "- Project: $v" "-  project: $v" "  - project: $v" "* project: $v" "- project : $v" \
    "project: $v" '- project:' '- project: /' "- **project:** $v"; do
    n=$((n + 1))
    printf '\n## Trial %s: running\n- place: \140place-%s:1\140\n%s\n' "$n" "$n" "$form" >> "$U"
  done
  # a closed one gives no note and is not counted
  printf '\n## Trial 10: closed\n- Project: %s\n' "$v" >> "$U"
  trial "$U" 11 running
  scan
  is_trials "$(line "$U" 11 2026-12-02 CLAUDE.md:21)"
  has_note '9 running trials of other projects are not listed; they count towards the five.'
  [ "$(printf '%s\n' "$output" | grep -c 'its trial is not listed')" -eq 9 ]
  for at in $(awk '/^## Trial [0-9]:/ { getline; getline; print NR }' "$U"); do
    has_note "$U: line $at is not a \"- project: PATH\" line; its trial is not listed."
  done
  if printf '%s\n' "$output" | grep -qE 'secret-|place-'; then printf '%s\n' "$output"; return 1; fi
}

@test "trials: after a valid project line, prose that starts with project: changes nothing" {
  proj
  U="$HOME/.memokit/upkeep/2026-12-02.md"
  record "$U" 2026-12-02
  other 1 "$PROJ"
  printf 'Project: rules moved\n  project: something\n- project: /nowhere\n' >> "$U"
  scan
  is_trials "$(line "$U" 1 2026-12-02 place-1:1)"
  [ -z "$(printf '%s\n' "$output" | grep -E 'is not a|another project')" ]
}

@test "trials: a place that is a pattern stays as text, also beside files that match it" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md" d="$BATS_TEST_TMPDIR/cwd"
  record "$a" 2026-12-01
  trial "$a" 1 running '*'
  mkdir -p "$d"
  : > "$d/x.md"
  : > "$d/y.md"
  cd "$d"
  scan
  is_trials "$(line "$a" 1 2026-12-01 '*')"
}

@test "trials: a project record is not judged by its project lines" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-01.md"
  record "$a" 2026-12-01
  trial "$a" 1 running
  printf -- '- Project: /nowhere\n' >> "$a"
  scan
  is_trials "$(line "$a" 1 2026-12-01 CLAUDE.md:21)"
  [ -z "$(printf '%s\n' "$output" | grep 'project:')" ]
}

@test "a record dated tomorrow counts without a note, two days ahead does not" {
  proj
  local a="$PROJ/docs/upkeep/2026-12-29.md" b="$PROJ/docs/upkeep/2026-12-30.md"
  record "$a" 2026-12-29
  trial "$a" 1 running
  scan
  is_trials "$(line "$a" 1 2026-12-29 CLAUDE.md:21)"
  [ -z "$(printf '%s\n' "$output" | grep 'after today')" ]
  due
  is_due ''
  rm "$a"
  record "$b" 2026-12-30
  scan
  has_note "$b has a date after today; it is not counted"
  due
  is_due "due${T}first${T}-"
}

@test "snooze: counts from the local day" {
  proj
  now 2026-12-28 23:00:00
  TZ=Europe/Istanbul up snooze --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME"/.memokit/upkeep/snooze/*)" = 2027-01-12 ]
}

@test "snooze: without HOME exits 4 with one line" {
  proj
  HOME='' up snooze --dir "$PROJ"
  [ "$status" -eq 4 ]; [ -z "$output" ]
  [ "$(wc -l < "$ERR")" -eq 1 ]
  grep -qF 'HOME is not set' "$ERR"
}

@test "snooze: a link or a FIFO at its file name exits 4 and is left alone" {
  proj
  up snooze --dir "$PROJ"
  local f
  f="$(echo "$HOME"/.memokit/upkeep/snooze/*)"
  printf 'keep\n' > "$BATS_TEST_TMPDIR/victim"
  rm "$f"
  ln -s "$BATS_TEST_TMPDIR/victim" "$f"
  up snooze --dir "$PROJ"
  [ "$status" -eq 4 ]; [ "$(wc -l < "$ERR")" -eq 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/victim")" = keep ]
  rm "$f"
  mkfifo "$f"
  # alarm: opening a FIFO blocks
  run perl -e 'alarm 10; exec @ARGV' "$MK_BASH" "$UPKEEP" snooze --dir "$PROJ"
  [ "$status" -eq 4 ]
}
