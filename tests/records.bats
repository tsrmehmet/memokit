#!/usr/bin/env bats
load helpers

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/proje ş ığ/docs"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/proje ş ığ" && pwd -P)"
  RECORDS="$MK_REPO/core/bin/memokit-records.sh"
  export ERR="$BATS_TEST_TMPDIR/err"
  WANT="$BATS_TEST_TMPDIR/want"
  D="$PROJ/docs/decisions"
  P="$PROJ/docs/patterns"
  IDX="$PROJ/docs/DECISIONS.md"
  PIDX="$PROJ/docs/PATTERNS.md"
}

rec() { run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$RECORDS" "$@"; printf '%s' "${output:+$output$'\n'}" > "$BATS_TEST_TMPDIR/out"; }
index() { rec index --dir "$PROJ"; }

# same FILE LINE... -- FILE holds exactly these lines (none: FILE is empty).
same() {
  local f="$1"
  shift
  if [ $# -eq 0 ]; then : > "$WANT"; else printf '%s\n' "$@" > "$WANT"; fi
  cmp "$WANT" "$f" || { echo "--- got $f"; cat "$f"; echo '--- wanted'; cat "$WANT"; return 1; }
}
# ends STATUS -- the exit code of the last run, the streams shown when it differs.
ends() { [ "$status" -eq "$1" ] || { echo "status $status, wanted $1: $output"; cat "$ERR"; return 1; }; }
# ran LINE... -- exit 0, this stdout, nothing on stderr.
ran() { ends 0; same "$BATS_TEST_TMPDIR/out" "$@"; same "$ERR"; }
# refused STATUS LINE... -- this exit code and stderr, nothing on stdout.
refused() { ends "$1"; shift; same "$ERR" "$@"; same "$BATS_TEST_TMPDIR/out"; }

# decision FILE DATE TOPIC HEADING [STATUS [REPLACED-BY]]
decision() {
  mkdir -p "$D"
  {
    printf -- '---\ndate: %s\ntopic: %s\nstatus: %s\n' "$2" "$3" "${5:-valid}"
    if [ -n "${6:-}" ]; then printf 'replaced-by: %s\n' "$6"; fi
    printf -- '---\n# %s\n\nThe decision.\n\nWhy: a reason.\n' "$4"
  } > "$D/$1"
}
# pattern FILE DATE TOPIC HEADING [STATUS]
pattern() {
  mkdir -p "$P"
  printf -- '---\ndate: %s\ntopic: %s\nstatus: %s\n---\n\n# %s\n' "$2" "$3" "${5:-valid}" "$4" > "$P/$1"
}
# raw PATH LINE... -- a file with exactly these lines.
raw() { mkdir -p "${1%/*}"; local f="$1"; shift; printf '%s\n' "$@" > "$f"; }

H1='# DECISIONS'
H3='Index, written by memokit from `decisions/`. Do not edit; search here, open only the file you need.'
P1='# PATTERNS'
P3='Index, written by memokit from `patterns/`. Do not edit; search here, open only the file you need.'

@test "index: the valid decisions by topic, newest first; replaced and archive-* left out" {
  decision 2026-01-05-b.md 2026-01-05 Release Second
  decision 2026-03-01-a.md 2026-03-01 Release Newest
  decision 2026-02-01-c.md 2026-02-01 Guards 'Guard layer frozen'
  decision 2026-01-01-old.md 2026-01-01 Guards Old replaced 2026-02-01-c.md
  raw "$D/archive-2026-12-28.md" '| date | decision |'
  raw "$D/.draft.md" 'not a record'
  index
  ran 'wrote docs/DECISIONS.md: 3 of 4 records'
  same "$IDX" "$H1" '' "$H3" \
    '' '## Guards' '- [Guard layer frozen](decisions/2026-02-01-c.md) 2026-02-01' \
    '' '## Release' '- [Newest](decisions/2026-03-01-a.md) 2026-03-01' '- [Second](decisions/2026-01-05-b.md) 2026-01-05'
  [ ! -e "$PIDX" ]
  [ "$(ls -A "$PROJ/docs")" = "$(printf 'DECISIONS.md\ndecisions')" ]
}

@test "index: patterns, a gone one left out; decisions untouched when only patterns exist" {
  raw "$IDX" '| an old | table |'
  cp "$IDX" "$BATS_TEST_TMPDIR/table"
  pattern trim-crlf.md 2026-02-02 hooks 'CR at the line end'
  pattern old-trap.md 2026-02-03 hooks 'Gone trap' gone
  index
  ran 'wrote docs/PATTERNS.md: 1 of 2 records'
  same "$PIDX" "$P1" '' "$P3" '' '## hooks' '- [CR at the line end](patterns/trim-crlf.md) 2026-02-02'
  cmp "$IDX" "$BATS_TEST_TMPDIR/table"
}

@test "index: an empty folder gives the bare index, byte-equal to core/templates/DECISIONS.md" {
  mkdir -p "$D" "$P"
  index
  ran 'wrote docs/DECISIONS.md: 0 of 0 records' 'wrote docs/PATTERNS.md: 0 of 0 records'
  same "$IDX" "$H1" '' "$H3"
  same "$PIDX" "$P1" '' "$P3"
  cmp "$IDX" "$MK_REPO/core/templates/DECISIONS.md"
  cmp "$IDX" "$MK_REPO/skills/init/templates/DECISIONS.md"
}

@test "index: twice gives the same bytes, also with records of one day" {
  decision 2026-01-05-zeta.md 2026-01-05 Release Zeta
  decision 2026-01-05-alpha.md 2026-01-05 Release Alpha
  decision 2026-01-05-mid.md 2026-01-05 release Lower
  pattern a.md 2026-01-05 x 'A trap'
  index
  ran 'wrote docs/DECISIONS.md: 3 of 3 records' 'wrote docs/PATTERNS.md: 1 of 1 records'
  same "$IDX" "$H1" '' "$H3" \
    '' '## Release' '- [Alpha](decisions/2026-01-05-alpha.md) 2026-01-05' '- [Zeta](decisions/2026-01-05-zeta.md) 2026-01-05' \
    '' '## release' '- [Lower](decisions/2026-01-05-mid.md) 2026-01-05'
  cp "$IDX" "$BATS_TEST_TMPDIR/first"
  cp "$PIDX" "$BATS_TEST_TMPDIR/pfirst"
  index
  ran 'wrote docs/DECISIONS.md: 3 of 3 records' 'wrote docs/PATTERNS.md: 1 of 1 records'
  cmp "$IDX" "$BATS_TEST_TMPDIR/first"
  cmp "$PIDX" "$BATS_TEST_TMPDIR/pfirst"
}

@test "index: CRLF, Turkish letters, brackets, a pipe and backticks in a heading" {
  mkdir -p "$D"
  printf '\357\273\277---\r\ndate: 2026-01-05\r\ntopic:  Sürüm akışı \r\n\r\nstatus: valid\r\n---\r\n\r\n# Çıktı [a] | `b c` ](x) %%s $(id) \\n a\\[ \r\n' > "$D/2026-01-05-tr.md"
  printf -- '---\ndate: 2026-01-06\ntopic: T\001b\nstatus: valid\n---\n# one\ttwo\001three\177four\033[0m\n' > "$D/2026-01-06-ctl.md"
  index
  ran 'wrote docs/DECISIONS.md: 2 of 2 records'
  same "$IDX" "$H1" '' "$H3" \
    '' '## Sürüm akışı' '- [Çıktı \[a\] | `b c` \](x) %s $(id) \n a\\[](decisions/2026-01-05-tr.md) 2026-01-05' \
    '' '## T b' '- [one two three four \[0m](decisions/2026-01-06-ctl.md) 2026-01-06'
  # its own output is accepted again, also after a CRLF checkout
  cp "$IDX" "$BATS_TEST_TMPDIR/first"
  awk '{ printf "%s\r\n", $0 }' "$BATS_TEST_TMPDIR/first" > "$IDX"
  index
  ran 'wrote docs/DECISIONS.md: 2 of 2 records'
  cmp "$IDX" "$BATS_TEST_TMPDIR/first"
}

@test "index: a path with spaces, no git, a content project" {
  raw "$PROJ/.memokit/config.json" '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"}}'
  decision 2026-01-05-a.md 2026-01-05 Videos 'One a week'
  [ ! -e "$PROJ/.git" ]
  cd "$BATS_TEST_TMPDIR"
  rec index --dir "proje ş ığ"
  ran 'wrote docs/DECISIONS.md: 1 of 1 records'
  same "$IDX" "$H1" '' "$H3" '' '## Videos' '- [One a week](decisions/2026-01-05-a.md) 2026-01-05'
}

@test "bad records: every one is named, nothing is written" {
  local ok='date: 2026-01-05' t='topic: T' s='status: valid' f
  decision 2026-01-05-good.md 2026-01-05 T Good
  pattern good.md 2026-01-05 T Good
  raw "$D/2026-01-05-a.md" '# no front matter'
  raw "$D/2026-01-05-b.md" --- "$ok" "$t" "$s"
  raw "$D/2026-01-05-c.md" --- "$t" "$s" --- '# H'
  raw "$D/2026-01-05-d.md" --- "$ok" "$s" --- '# H'
  raw "$D/2026-01-05-e.md" --- "$ok" "$t" --- '# H'
  raw "$D/2026-01-05-f.md" --- "$ok" 'topic:  ' "$s" --- '# H'
  raw "$D/2026-01-05-g.md" --- "$ok" "$t" "$s" 'owner: x' --- '# H'
  raw "$D/2026-01-05-h.md" --- "$ok" "$t" "$t" "$s" --- '# H'
  raw "$D/2026-01-05-i.md" --- "$ok" "$t" 'status: gone' --- '# H'
  raw "$D/2026-01-05-j.md" --- "$ok" "$t" 'status: replaced' --- '# H'
  raw "$D/2026-01-05-k.md" --- "$ok" "$t" "$s" 'replaced-by: 2026-01-05-good.md' --- '# H'
  raw "$D/2026-01-05-l.md" --- "$ok" "$t" 'status: replaced' 'replaced-by: 2026-01-05-none.md' --- '# H'
  raw "$D/2026-01-05-m.md" --- "$ok" "$t" 'status: replaced' 'replaced-by: 2026-01-05-m.md' --- '# H'
  raw "$D/2026-01-05-n.md" --- "$ok" "$t" 'status: replaced' 'replaced-by: ../decisions/2026-01-05-good.md' --- '# H'
  raw "$D/2026-01-05-o.md" --- "$ok" "$t" "$s" --- '' 'text first' '# H'
  raw "$D/2026-01-05-p.md" --- "$ok" "$t" "$s" --- '#  '
  raw "$D/2026-01-05-q.md" --- "$ok" "$t" "$s" 'a sentence' --- '# H'
  raw "$D/2026-01-05-r.md" --- 'date: 2026-01-06' "$t" "$s" --- '# H'
  raw "$D/2026-01-05-s.md" --- 'date: 5 May' "$t" "$s" --- '# H'
  raw "$D/2026-01-05-T.md" --- "$ok" "$t" "$s" --- '# H'
  raw "$D/2026-01-05-.md" --- "$ok" "$t" "$s" --- '# H'
  raw "$D/nodate.md" --- "$ok" "$t" "$s" --- '# H'
  raw "$D/2026-01-05-u$(printf '\033')x.md" '# H'
  mkdir "$D/2026-01-05-v.md"
  ln -s 2026-01-05-good.md "$D/2026-01-05-w.md"
  : > "$D/2026-01-05-x.md"
  raw "$D/2026-01-05-y.md" --- "$ok" "$t" "$s" 'old status: x' --- '# H'
  raw "$P/Bad_name.md" --- "$ok" "$t" "$s" --- '# H'
  raw "$P/date.md" --- 'date: yesterday' "$t" "$s" --- '# H'
  raw "$P/replaced.md" --- "$ok" "$t" 'status: replaced' --- '# H'
  raw "$P/by.md" --- "$ok" "$t" 'status: gone' 'replaced-by: good.md' --- '# H'
  raw "$IDX" "$H1" '' "$H3"
  raw "$PIDX" "$P1" '' "$P3"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  cp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
  index
  f='docs/decisions/2026-01-05'
  refused 4 \
    "$f-.md: the file name is not YYYY-MM-DD-slug.md" \
    "$f-T.md: the file name is not YYYY-MM-DD-slug.md" \
    "$f-a.md: no front matter" \
    "$f-b.md: the front matter is not closed" \
    "$f-c.md: no field date" \
    "$f-d.md: no field topic" \
    "$f-e.md: no field status" \
    "$f-f.md: empty field topic" \
    "$f-g.md: unknown field owner" \
    "$f-h.md: repeated field topic" \
    "$f-i.md: status is not valid or replaced" \
    "$f-j.md: status replaced needs replaced-by" \
    "$f-k.md: replaced-by without status replaced" \
    "$f-l.md: replaced-by names no other file of the folder" \
    "$f-m.md: replaced-by names no other file of the folder" \
    "$f-n.md: replaced-by names no other file of the folder" \
    "$f-o.md: no heading" \
    "$f-p.md: no heading" \
    "$f-q.md: line 5 is not 'field: value'" \
    "$f-r.md: date differs from the file name" \
    "$f-s.md: date is not YYYY-MM-DD" \
    "$f-u x.md: the file name is not YYYY-MM-DD-slug.md" \
    "$f-v.md: not a file" \
    "$f-w.md: a link" \
    "$f-x.md: no front matter" \
    "$f-y.md: unknown field old status" \
    'docs/decisions/nodate.md: the file name is not YYYY-MM-DD-slug.md' \
    'docs/patterns/Bad_name.md: the file name is not slug.md' \
    'docs/patterns/by.md: unknown field replaced-by' \
    'docs/patterns/date.md: date is not YYYY-MM-DD' \
    'docs/patterns/replaced.md: status is not valid or gone'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
  cmp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
}

@test "bad records: a linked folder, a file in its place, an unreadable record or folder" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$D"
  : > "$P"
  index
  refused 4 'docs/decisions: a link' 'docs/patterns: not a folder'
  [ ! -e "$IDX" ]
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  rm "$D" "$P"
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  chmod 000 "$D/2026-01-05-a.md" "$P"
  index
  chmod 755 "$P"
  refused 4 'docs/decisions/2026-01-05-a.md: cannot be read' 'docs/patterns: cannot be read'
  [ ! -e "$IDX" ]
}

# keeps LINE... -- the decision index is refused with these lines and stays byte
# for byte as before; a pattern folder beside it gets its index.
keeps() {
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  index
  ends 5
  same "$ERR" "$@"
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
  if [ -d "$P" ]; then
    same "$BATS_TEST_TMPDIR/out" 'wrote docs/PATTERNS.md: 1 of 1 records'
    same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'
  else
    same "$BATS_TEST_TMPDIR/out"
    [ ! -e "$PIDX" ]
  fi
}

@test "refuses an old table, a hand-added row under the index, a link, a folder; the file stays byte-identical and the line is named" {
  local link='- [A](decisions/2026-01-05-a.md) 2026-01-05' no='not a line of the index' row
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  raw "$IDX" '# Decisions' '' '| date | decision |'
  keeps "docs/DECISIONS.md:1: $no"
  raw "$IDX" "$H1" 'text' "$H3"
  keeps "docs/DECISIONS.md:2: $no"
  raw "$IDX" "$H1" '' 'My own note.'
  keeps "docs/DECISIONS.md:3: $no"
  raw "$IDX" "$H1" ''
  keeps "docs/DECISIONS.md:3: $no"
  : > "$IDX"
  keeps "docs/DECISIONS.md:1: $no"
  for row in '| 2026-01-06 | a row |' 'A sentence.' "$link and a note" \
    '- [A] a note [B](decisions/2026-01-05-a.md) 2026-01-05' \
    '- [A](patterns/b.md) 2026-01-05' '- a bullet'; do
    raw "$IDX" "$H1" '' "$H3" '' '## T' "$link" "$row"
    keeps "docs/DECISIONS.md:7: $no"
  done
  # no final newline
  printf '%s\n\n%s\nlast' "$H1" "$H3" > "$IDX"
  keeps "docs/DECISIONS.md:4: $no"
  printf '%s\n\n%s\n\000hidden\n' "$H1" "$H3" > "$IDX"
  keeps 'docs/DECISIONS.md: holds a NUL byte'

  rm "$IDX"
  raw "$BATS_TEST_TMPDIR/target" "$H1" '' "$H3"
  cp "$BATS_TEST_TMPDIR/target" "$BATS_TEST_TMPDIR/target.before"
  ln -s "$BATS_TEST_TMPDIR/target" "$IDX"
  rm "$PIDX"
  index
  half 5 'wrote docs/PATTERNS.md: 1 of 1 records' 'docs/DECISIONS.md: a link'
  [ -L "$IDX" ]
  cmp "$BATS_TEST_TMPDIR/target" "$BATS_TEST_TMPDIR/target.before"
  [ -f "$PIDX" ]

  rm "$IDX" "$PIDX"
  mkdir "$IDX"
  mkdir "$PIDX"
  index
  refused 5 'docs/DECISIONS.md: not a file' 'docs/PATTERNS.md: not a file'
  [ -z "$(ls -A "$IDX")" ]
}

@test "refuses a linked docs folder and a docs folder that cannot be written" {
  decision 2026-01-05-a.md 2026-01-05 T A
  mv "$PROJ/docs" "$BATS_TEST_TMPDIR/real"
  ln -s "$BATS_TEST_TMPDIR/real" "$PROJ/docs"
  index
  refused 5 'docs: a link'
  [ ! -e "$BATS_TEST_TMPDIR/real/DECISIONS.md" ]
  [ "$(id -u)" -ne 0 ] || skip 'root writes everything'
  rm "$PROJ/docs"
  mv "$BATS_TEST_TMPDIR/real" "$PROJ/docs"
  chmod a-w "$PROJ/docs"
  index
  chmod u+w "$PROJ/docs"
  refused 5 'docs/DECISIONS.md: cannot be written'
  [ "$(ls -A "$PROJ/docs")" = decisions ]
}

@test "usage 2, no folder 3" {
  local args
  for args in '' 'index' 'index --dir' 'scan --dir .' 'index --root .' 'index --dir . extra'; do
    # shellcheck disable=SC2086
    rec $args
    refused 2 'usage: memokit-records.sh index --dir DIR'
  done
  index
  refused 3 'memokit: neither docs/decisions/ nor docs/patterns/ exists'
  rec index --dir "$PROJ/none"
  refused 3 'memokit: no such folder'
  [ -z "$(ls -A "$PROJ/docs")" ]
}

@test "refuses a '## ' line that no link line follows, and names it" {
  local link='- [A](decisions/2026-01-05-a.md) 2026-01-05' no='not a line of the index'
  decision 2026-01-05-a.md 2026-01-05 T A
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$link" '' '## TODO: we decided to drop it, ask Ali'
  keeps "docs/DECISIONS.md:8: $no"
  raw "$IDX" "$H1" '' "$H3" '' '## A note' '' '## T' "$link"
  keeps "docs/DECISIONS.md:5: $no"
  raw "$IDX" "$H1" '' "$H3" '' '## A note' '## T' "$link"
  keeps "docs/DECISIONS.md:5: $no"
  raw "$IDX" "$H1" '' "$H3" '' '## A note' 'A sentence.'
  keeps "docs/DECISIONS.md:5: $no"
}

@test "refuses a link line whose record is not in the folder, and names it" {
  local link='- [A](decisions/2026-01-05-a.md) 2026-01-05'
  local lost='- [Hand-added](decisions/2026-01-07-lost.md) 2026-01-07'
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$link" "$lost"
  keeps 'docs/DECISIONS.md:7: no such record'
  # a heading that holds the folder's name does not make another folder's link one of this index
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$link" '- [x \](decisions/](patterns/b.md) 2026-01-05'
  keeps 'docs/DECISIONS.md:7: not a line of the index'
  rm "$IDX"
  raw "$PIDX" "$P1" '' "$P3" '' '## T' '- [Gone](patterns/none.md) 2026-01-05'
  cp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
  index
  half 5 'wrote docs/DECISIONS.md: 1 of 1 records' 'docs/PATTERNS.md:6: no such record'
  same "$IDX" "$H1" '' "$H3" '' '## T' "$link"
  cmp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
  # the line of a record that is replaced by now leaves without a word
  rm "$PIDX"
  index
  ran 'wrote docs/DECISIONS.md: 1 of 1 records' 'wrote docs/PATTERNS.md: 1 of 1 records'
  pattern b.md 2026-01-05 T B gone
  index
  ran 'wrote docs/DECISIONS.md: 1 of 1 records' 'wrote docs/PATTERNS.md: 0 of 1 records'
  same "$PIDX" "$P1" '' "$P3"
}

@test "refuses an index with a BOM: the script never writes one" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  printf '\357\273\277%s\n\n%s\n' "$H1" "$H3" > "$IDX"
  keeps 'docs/DECISIONS.md:1: not a line of the index'
}

# stub NAME LINE... -- a command of that name, first in PATH for the next run.
stub() {
  local f="$BATS_TEST_TMPDIR/bin/$1"
  shift
  raw "$f" '#!/bin/sh' "$@"
  chmod +x "$f"
}
stubbed_index() {
  local old="$PATH"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  index
  PATH="$old"
}

@test "a failing sort of the only folder: exit 5 and nothing is written" {
  decision 2026-01-05-a.md 2026-01-05 T A
  raw "$IDX" "$H1" '' "$H3"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  stub sort 'exit 2'
  stubbed_index
  refused 5 'memokit: docs/decisions: cannot be sorted'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
  [ "$(ls -A "$PROJ/docs")" = "$(printf 'DECISIONS.md\ndecisions')" ]
}

@test "a write that fails half way: exit 5, the old index, no temporary file, no other output" {
  local i long
  long="$(printf '%0300d' 0)"
  for i in 1 2 3 4 5 6 7 8; do decision "2026-01-0$i-a.md" "2026-01-0$i" T "$long"; done
  raw "$IDX" "$H1" '' "$H3"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  # the second run with XFSZ left alone: the writer is killed
  local xfsz
  for xfsz in "trap '' XFSZ;" ''; do
    run "$MK_BASH" -c "$xfsz"' ulimit -f 1; "$0" "$@" 2>"$ERR"' "$MK_BASH" "$RECORDS" index --dir "$PROJ"
    printf '%s' "${output:+$output$'\n'}" > "$BATS_TEST_TMPDIR/out"
    refused 5 'docs/DECISIONS.md: cannot be written'
    cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
    [ "$(ls -A "$PROJ/docs")" = "$(printf 'DECISIONS.md\ndecisions')" ]
  done
}

@test "a move that fails: exit 5, each index whole, no temporary file" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  raw "$IDX" "$H1" '' "$H3"
  raw "$PIDX" "$P1" '' "$P3"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  cp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
  stub mv 'for a; do t=$a; done' 'case "$t" in */"$FAIL_MV") echo "mv: stub says no" >&2; exit 1 ;; esac' 'exec /bin/mv "$@"'
  export FAIL_MV=DECISIONS.md
  stubbed_index
  half 5 'wrote docs/PATTERNS.md: 1 of 1 records' 'memokit: docs/DECISIONS.md cannot be written'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'
  cp "$BATS_TEST_TMPDIR/pidx" "$PIDX"
  [ "$(LC_ALL=C ls -A "$PROJ/docs")" = "$(printf 'DECISIONS.md\nPATTERNS.md\ndecisions\npatterns')" ]
  export FAIL_MV=PATTERNS.md
  stubbed_index
  ends 5
  same "$BATS_TEST_TMPDIR/out" 'wrote docs/DECISIONS.md: 1 of 1 records'
  same "$ERR" 'memokit: docs/PATTERNS.md cannot be written'
  same "$IDX" "$H1" '' "$H3" '' '## T' '- [A](decisions/2026-01-05-a.md) 2026-01-05'
  cmp "$PIDX" "$BATS_TEST_TMPDIR/pidx"
  [ "$(LC_ALL=C ls -A "$PROJ/docs")" = "$(printf 'DECISIONS.md\nPATTERNS.md\ndecisions\npatterns')" ]
}

@test "bad records: a folder that cannot be entered, a dangling link" {
  decision 2026-01-05-a.md 2026-01-05 T A
  index
  ran 'wrote docs/DECISIONS.md: 1 of 1 records'
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  ln -s nowhere "$D/2026-01-05-z.md"
  index
  refused 4 'docs/decisions/2026-01-05-z.md: a link'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
  [ "$(id -u)" -ne 0 ] || skip 'root enters everything'
  rm "$D/2026-01-05-z.md"
  chmod 644 "$D"
  index
  chmod 755 "$D"
  refused 4 'docs/decisions: cannot be read'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
}

@test "index: a heading in a last line without a newline" {
  mkdir -p "$D"
  printf -- '---\ndate: 2026-01-05\ntopic: T\nstatus: valid\n---\n# Last' > "$D/2026-01-05-a.md"
  index
  ran 'wrote docs/DECISIONS.md: 1 of 1 records'
  same "$IDX" "$H1" '' "$H3" '' '## T' '- [Last](decisions/2026-01-05-a.md) 2026-01-05'
}

@test "refuses a second line for one record and a line that links to an archive-* file" {
  local a='- [A](decisions/2026-01-05-a.md) 2026-01-05' b='- [B](decisions/2026-01-04-b.md) 2026-01-04'
  local no='not a line of the index'
  decision 2026-01-05-a.md 2026-01-05 T A
  decision 2026-01-04-b.md 2026-01-04 T B
  pattern b.md 2026-01-05 T B
  raw "$D/archive-2026-12-28.md" '| date | decision |'
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$a" '- [Decided: drop the old API](decisions/2026-01-05-a.md) 2026-01-09' "$b"
  keeps "docs/DECISIONS.md:7: $no"
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$a" "$b" '' '## U' "$a"
  keeps "docs/DECISIONS.md:10: $no"
  raw "$IDX" "$H1" '' "$H3" '' '## T' "$a" '- [Old rows, 23](decisions/archive-2026-12-28.md) 2026-12-28'
  keeps "docs/DECISIONS.md:7: $no"
}

# piped_index -- a run with SIGPIPE ignored, as a CI step starts.
piped_index() {
  run "$MK_BASH" -c 'trap "" PIPE; "$0" "$@" 2>"$ERR"' "$MK_BASH" "$RECORDS" index --dir "$PROJ"
  printf '%s' "${output:+$output$'\n'}" > "$BATS_TEST_TMPDIR/out"
}

@test "SIGPIPE ignored: a sort that dies unread brings no message of bash" {
  local i long
  long="$(printf '%020000d' 0)"
  # rows larger than a pipe buffer, so that the writer always meets the closed end
  for i in 1 2 3 4 5; do decision "2026-01-0$i-a.md" "2026-01-0$i" T "$long"; done
  stub sort 'exit 2'
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" piped_index
  refused 5 'memokit: docs/decisions: cannot be sorted'
  [ ! -e "$IDX" ]
}

@test "SIGPIPE ignored: a big index with an early NUL byte brings no message of tr" {
  decision 2026-01-05-a.md 2026-01-05 T A
  { printf '%s\n\n%s\n\000\n' "$H1" "$H3"; printf '%0300000d\n' 0; } > "$IDX"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  piped_index
  refused 5 'docs/DECISIONS.md: holds a NUL byte'
  cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
}

@test "SIGPIPE ignored: a big index refused at its first link brings no message of bash" {
  decision 2026-01-05-a.md 2026-01-05 T A
  {
    printf '%s\n\n%s\n\n## T\n' "$H1" "$H3"
    awk 'BEGIN { for (i = 1; i <= 4000; i++) printf "- [G](decisions/2026-01-05-gone-%d.md) 2026-01-05\n", i }'
  } > "$IDX"
  piped_index
  # the writer of the lines may still be on its way out
  sleep 1
  refused 5 'docs/DECISIONS.md:6: no such record'
}

@test "a file or a link that lies at the temporary name is neither written nor removed" {
  local how t
  decision 2026-01-05-a.md 2026-01-05 T A
  raw "$IDX" "$H1" '' "$H3"
  cp "$IDX" "$BATS_TEST_TMPDIR/idx"
  raw "$BATS_TEST_TMPDIR/target" mine
  for how in file link; do
    # exec keeps the process id, which is part of the name
    run "$MK_BASH" -c 't="$1/docs/.DECISIONS.md.$$.tmp"
      if [ "$2" = link ]; then ln -s "$3" "$t"; else printf "mine\n" > "$t"; fi
      exec "$0" "$4" index --dir "$1" 2>"$ERR"' "$MK_BASH" "$PROJ" "$how" "$BATS_TEST_TMPDIR/target" "$RECORDS"
    printf '%s' "${output:+$output$'\n'}" > "$BATS_TEST_TMPDIR/out"
    refused 5 'docs/DECISIONS.md: cannot be written'
    cmp "$IDX" "$BATS_TEST_TMPDIR/idx"
    set -- "$PROJ"/docs/.DECISIONS.md.*.tmp
    [ $# -eq 1 ]
    [ "$how" = file ] || [ -L "$1" ]
    same "$1" mine
    same "$BATS_TEST_TMPDIR/target" mine
    rm "$1"
  done
}

# half STATUS WRITTEN LINE... -- this exit code, the one "wrote" line, these errors.
half() {
  ends "$1"
  same "$BATS_TEST_TMPDIR/out" "$2"
  shift 2
  same "$ERR" "$@"
}
# docs_holds NAME... -- docs/ holds exactly these: no temporary file is left.
docs_holds() { [ "$(LC_ALL=C ls -A "$PROJ/docs")" = "$(printf '%s\n' "$@")" ] || { ls -A "$PROJ/docs"; return 1; }; }

@test "own docs/patterns/ does not stop the decision index" {
  raw "$IDX" "$H1" '' "$H3"
  raw "$P/buttons.md" '# Buttons' 'ours'
  cp "$P/buttons.md" "$BATS_TEST_TMPDIR/own"
  decision 2026-01-05-a.md 2026-01-05 T A
  index
  half 4 'wrote docs/DECISIONS.md: 1 of 1 records' 'docs/patterns/buttons.md: no front matter'
  same "$IDX" "$H1" '' "$H3" '' '## T' '- [A](decisions/2026-01-05-a.md) 2026-01-05'
  cmp "$P/buttons.md" "$BATS_TEST_TMPDIR/own"
  docs_holds DECISIONS.md decisions patterns
}

@test "own ADRs in docs/decisions/ do not stop the pattern index" {
  raw "$D/0001-x.md" '# ADR 1'
  pattern clock.md 2026-01-05 T Clock
  index
  half 4 'wrote docs/PATTERNS.md: 1 of 1 records' \
    'docs/decisions/0001-x.md: the file name is not YYYY-MM-DD-slug.md'
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [Clock](patterns/clock.md) 2026-01-05'
  same "$D/0001-x.md" '# ADR 1'
  docs_holds PATTERNS.md decisions patterns
}

@test "own ADRs beside an old decision table: the pattern index is written, the table stays" {
  raw "$D/0001-x.md" '# ADR 1'
  raw "$IDX" '# Decisions' '' '| date | decision |'
  cp "$IDX" "$BATS_TEST_TMPDIR/table"
  pattern clock.md 2026-01-05 T Clock
  index
  half 4 'wrote docs/PATTERNS.md: 1 of 1 records' \
    'docs/decisions/0001-x.md: the file name is not YYYY-MM-DD-slug.md'
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [Clock](patterns/clock.md) 2026-01-05'
  cmp "$IDX" "$BATS_TEST_TMPDIR/table"
  docs_holds DECISIONS.md PATTERNS.md decisions patterns
}

@test "an index that cannot be replaced leaves only its own folder unwritten" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  raw "$IDX" '| an old | table |'
  cp "$IDX" "$BATS_TEST_TMPDIR/table"
  index
  half 5 'wrote docs/PATTERNS.md: 1 of 1 records' 'docs/DECISIONS.md:1: not a line of the index'
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'
  cmp "$IDX" "$BATS_TEST_TMPDIR/table"

  rm "$IDX"
  raw "$PIDX" 'own notes'
  index
  half 5 'wrote docs/DECISIONS.md: 1 of 1 records' 'docs/PATTERNS.md:1: not a line of the index'
  same "$IDX" "$H1" '' "$H3" '' '## T' '- [A](decisions/2026-01-05-a.md) 2026-01-05'
  same "$PIDX" 'own notes'
  docs_holds DECISIONS.md PATTERNS.md decisions patterns
}

@test "a temporary file that cannot be made leaves only its own index unwritten" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  run "$MK_BASH" -c 'printf "mine\n" > "$1/docs/.DECISIONS.md.$$.tmp"
    exec "$0" "$2" index --dir "$1" 2>"$ERR"' "$MK_BASH" "$PROJ" "$RECORDS"
  printf '%s' "${output:+$output$'\n'}" > "$BATS_TEST_TMPDIR/out"
  half 5 'wrote docs/PATTERNS.md: 1 of 1 records' 'docs/DECISIONS.md: cannot be written'
  [ ! -e "$IDX" ]
  same "$PROJ"/docs/.DECISIONS.md.*.tmp mine
  [ "$(ls -A "$PROJ/docs" | grep -c 'tmp$')" -eq 1 ]
}

@test "a failing sort leaves only its own index unwritten" {
  decision 2026-01-05-a.md 2026-01-05 T A
  mkdir -p "$P"
  stub sort 'exit 2'
  stubbed_index
  half 5 'wrote docs/PATTERNS.md: 0 of 0 records' 'memokit: docs/decisions: cannot be sorted'
  [ ! -e "$IDX" ]
  docs_holds PATTERNS.md decisions patterns
}

@test "bad records in one folder, an index that cannot be replaced in the other: exit 4, both named" {
  decision 2026-01-05-a.md 2026-01-05 T A
  raw "$P/buttons.md" '# Buttons'
  raw "$IDX" 'table'
  index
  refused 4 'docs/DECISIONS.md:1: not a line of the index' 'docs/patterns/buttons.md: no front matter'
  same "$IDX" table
  [ ! -e "$PIDX" ]

  rm "$IDX" "$D/2026-01-05-a.md" "$P/buttons.md"
  raw "$D/0001-x.md" '# ADR 1'
  pattern b.md 2026-01-05 T B
  raw "$PIDX" 'table'
  index
  refused 4 'docs/decisions/0001-x.md: the file name is not YYYY-MM-DD-slug.md' \
    'docs/PATTERNS.md:1: not a line of the index'
  same "$PIDX" table
  [ ! -e "$IDX" ]
}

# gone SCRIPT-REDIRECTIONS -- a run with SIGPIPE ignored; fd 6 is a pipe whose
# reader has left, so every write to it fails.
gone() {
  local fifo="$BATS_TEST_TMPDIR/fifo"
  [ -p "$fifo" ] || mkfifo "$fifo"
  run "$MK_BASH" -c 'trap "" PIPE; exec 5<>"$1" 6>"$1" 5<&-; shift; "$0" "$@" '"$1" "$MK_BASH" "$fifo" "$RECORDS" index --dir "$PROJ"
}
# both_right -- the two indexes of one record each, whole.
both_right() {
  same "$IDX" "$H1" '' "$H3" '' '## T' '- [A](decisions/2026-01-05-a.md) 2026-01-05'
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'
}

@test "a closed stdout: both indexes whole, exit 0, no message" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  run "$MK_BASH" -c '"$0" "$@" >&- 2>"$ERR"' "$MK_BASH" "$RECORDS" index --dir "$PROJ"
  ends 0
  same "$ERR"
  both_right
}

@test "SIGPIPE ignored: a stdout without a reader leaves both indexes whole and brings no message" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  gone '>&6 2>"$ERR"'
  ends 0
  same "$ERR"
  both_right
}

@test "SIGPIPE ignored: a bad first folder and no reader for both outputs: the second index is whole" {
  raw "$D/0001-x.md" '# ADR 1'
  pattern b.md 2026-01-05 T B
  gone '>&6 2>&6'
  ends 4
  same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'
  [ ! -e "$IDX" ]
}

@test "a folder with entries of its own and no record gets no index: exit 4, the other one is written" {
  raw "$D/adr/0001-x.md" '# ADR 1'
  pattern b.md 2026-01-05 T B
  index
  half 4 'wrote docs/PATTERNS.md: 1 of 1 records' 'docs/decisions: holds no record'
  [ ! -e "$IDX" ]

  rm -r "$D" "$P" "$PIDX"
  decision 2026-01-05-a.md 2026-01-05 T A
  raw "$P/button.html" '<button>'
  index
  half 4 'wrote docs/DECISIONS.md: 1 of 1 records' 'docs/patterns: holds no record'
  [ ! -e "$PIDX" ]

  # a folder named like an archive file is an entry of the project's own
  rm -r "$D" "$P" "$IDX"
  mkdir -p "$D/archive-old"
  index
  refused 4 'docs/decisions: holds no record'
}

@test "an empty folder, or one with only archive-* files, gives the bare index" {
  raw "$D/.gitkeep" ''
  raw "$P/archive-2026-12-28.md" '| old |'
  index
  ran 'wrote docs/DECISIONS.md: 0 of 0 records' 'wrote docs/PATTERNS.md: 0 of 0 records'
  same "$IDX" "$H1" '' "$H3"
  same "$PIDX" "$P1" '' "$P3"
}

@test "an index that is already there is rewritten beside a subfolder" {
  raw "$D/adr/0001-x.md" '# ADR 1'
  raw "$IDX" "$H1" '' "$H3"
  index
  ran 'wrote docs/DECISIONS.md: 0 of 0 records'
  same "$IDX" "$H1" '' "$H3"
}

# closed ARG... -- a run of the script with stdout and stderr closed.
closed() { run "$MK_BASH" -c '"$0" "$@" >&- 2>&-' "$MK_BASH" "$RECORDS" "$@"; }
# patterns_right -- the pattern index of one record, whole.
patterns_right() { same "$PIDX" "$P1" '' "$P3" '' '## T' '- [B](patterns/b.md) 2026-01-05'; }

@test "both outputs closed and a bad first folder: exit 4, the second index is whole" {
  raw "$D/0001-x.md" '# ADR 1'
  pattern b.md 2026-01-05 T B
  closed index --dir "$PROJ"
  ends 4
  patterns_right
  [ ! -e "$IDX" ]
}

@test "both outputs closed and a first index that cannot be replaced: exit 5, the second index is whole" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  raw "$IDX" 'table'
  closed index --dir "$PROJ"
  ends 5
  patterns_right
  same "$IDX" table
}

@test "both outputs closed: usage stays 2, no folder stays 3" {
  closed
  ends 2
  closed index --dir "$PROJ/none"
  ends 3
}

@test "SIGPIPE ignored: a failed move without a reader for both outputs leaves the second index whole" {
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  stub mv 'for a; do t=$a; done' 'case "$t" in */DECISIONS.md) exit 1 ;; esac' 'exec /bin/mv "$@"'
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" gone '>&6 2>&6'
  ends 5
  patterns_right
  [ ! -e "$IDX" ]
}

@test "SIGPIPE ignored: a failed sort without a reader for both outputs leaves the second index whole" {
  local real
  real="$(command -v sort)"
  decision 2026-01-05-a.md 2026-01-05 T A
  pattern b.md 2026-01-05 T B
  # fails for the decision rows only
  stub sort 'in=$(cat)' 'case "$in" in *"](decisions/"*) exit 2 ;; esac' "printf '%s\\n' \"\$in\" | $real \"\$@\""
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" gone '>&6 2>&6'
  ends 5
  patterns_right
  [ ! -e "$IDX" ]
}
