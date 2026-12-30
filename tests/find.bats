#!/usr/bin/env bats
load helpers

# core/bin/memokit-find.sh and bin/mk-find: the lookup in decision and pattern
# records. decision, pattern and raw are those of records.bats (helpers.bash has
# another function named decision).

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/proje ş ığ/docs"
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/proje ş ığ" && pwd -P)"
  FIND="$MK_REPO/core/bin/memokit-find.sh"
  export ERR="$BATS_TEST_TMPDIR/err"
  OUT="$BATS_TEST_TMPDIR/out"
  WANT="$BATS_TEST_TMPDIR/want"
  D="$PROJ/docs/decisions"
  P="$PROJ/docs/patterns"
}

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
# more FILE LINE... -- more lines at the end of a decision.
more() { local f="$D/$1"; shift; printf '%s\n' "$@" >> "$f"; }
# indexed KIND... -- docs/DECISIONS.md / docs/PATTERNS.md as the records script writes them.
indexed() {
  local k t
  for k in "$@"; do
    t=DECISIONS
    [ "$k" = decisions ] || t=PATTERNS
    raw "$PROJ/docs/$t.md" "# $t" '' "Index, written by memokit from \`$k/\`. Do not edit; search here, open only the file you need."
  done
}

# find_raw ARG... -- the script, stdout in $OUT, stderr in $ERR.
find_raw() {
  run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$FIND" "$@"
  printf '%s' "${output:+$output$'\n'}" > "$OUT"
}
mf() { find_raw --dir "$PROJ" "$@"; }

# same FILE LINE... -- FILE holds exactly these lines (none: FILE is empty).
same() {
  local f="$1"
  shift
  if [ $# -eq 0 ]; then : > "$WANT"; else printf '%s\n' "$@" > "$WANT"; fi
  cmp "$WANT" "$f" || { echo "--- got $f"; cat "$f"; echo '--- wanted'; cat "$WANT"; return 1; }
}
ends() { [ "$status" -eq "$1" ] || { echo "status $status, wanted $1: $output"; cat "$ERR"; return 1; }; }
# ran LINE... -- exit 0, this stdout, nothing on stderr.
ran() { ends 0; same "$OUT" "$@"; same "$ERR"; }
# none WORD -- exit 1 and the one sentence.
none() { ends 1; same "$OUT" "no record holds \"$1\""; same "$ERR"; }

r() { printf -- '- %s | docs/%s' "$1" "$2"; }
# hint [EXAMPLE] -- the line after a cut list.
hint() {
  printf 'None of these fits? Search again with a rarer word or with neighbouring words in quotes%s: the archive is searched only for what no record holds.' \
    "${1:+, such as \"$1\"}"
}

@test "find: both files exist, are executable and have a bash shebang" {
  for f in "$FIND" "$MK_REPO/bin/mk-find"; do
    [ -x "$f" ] || { echo "not executable: $f"; false; }
    head -n 1 "$f" | grep -q 'bash' || { echo "no bash shebang: $f"; false; }
  done
}

@test "find: heading words rank above text words, newest first on a tie" {
  indexed decisions
  decision 2026-01-01-a.md 2026-01-01 T 'Alpha rule'
  decision 2026-01-02-b.md 2026-01-02 T 'Other one'
  decision 2026-01-03-c.md 2026-01-03 T 'Newer one'
  decision 2026-01-04-d.md 2026-01-04 T 'Unrelated'
  more 2026-01-02-b.md 'alpha and beta'
  more 2026-01-03-c.md 'alpha and beta'
  mf alpha beta
  ran '3 records fit:' \
    "$(r 'Alpha rule' decisions/2026-01-01-a.md)" \
    "$(r 'Newer one' decisions/2026-01-03-c.md)" \
    "$(r 'Other one' decisions/2026-01-02-b.md)"
}

@test "find: the later change and the replacement stand under the record; on a tie the replaced one comes last" {
  indexed decisions
  decision 2026-01-01-d12-old.md 2026-03-01 T 'D12 — Old rule' replaced 2026-02-01-d40-new.md
  decision 2026-01-15-part.md 2026-01-15 T 'Part rule'
  decision 2026-02-01-d40-new.md 2026-02-01 T 'D40 — New rule'
  more 2026-01-15-part.md '' 'Changed in part by: `2026-02-01-d40-new.md`' 'Changed in part by: ../outside.md' \
    'Changed in part by: 2026-01-20-x.md (the limit).'
  mf rule
  ran '3 records fit:' \
    "$(r 'D40 — New rule' decisions/2026-02-01-d40-new.md)" \
    "$(r 'Part rule' decisions/2026-01-15-part.md)" \
    '    changed in part by: docs/decisions/2026-02-01-d40-new.md' \
    '    changed in part by: docs/decisions/2026-01-20-x.md' \
    '    changed in part: names no usable file' \
    "$(r 'D12 — Old rule' decisions/2026-01-01-d12-old.md)" \
    '    replaced by: docs/decisions/2026-02-01-d40-new.md'
}

@test "find: a replaced record without a usable replaced-by is marked" {
  indexed decisions
  decision 2026-01-01-none.md 2026-01-03 T 'No field' replaced
  decision 2026-01-02-path.md 2026-01-02 T 'A path field' replaced docs/decisions/x.md
  decision 2026-01-03-bare.md 2026-01-01 T 'A bare field' replaced x
  mf field
  ran '3 records fit:' \
    "$(r 'No field' decisions/2026-01-01-none.md)" '    replaced: names no usable file' \
    "$(r 'A path field' decisions/2026-01-02-path.md)" '    replaced: names no usable file' \
    "$(r 'A bare field' decisions/2026-01-03-bare.md)" '    replaced: names no usable file'
}

@test "find: a 'Changed in part by' line without a usable name is marked once per record" {
  indexed decisions
  decision 2026-01-01-path.md 2026-01-04 T 'Path mark'
  decision 2026-01-02-number.md 2026-01-03 T 'Number mark'
  decision 2026-01-03-mixed.md 2026-01-02 T 'Mixed mark'
  decision 2026-01-04-twice.md 2026-01-01 T 'Twice mark'
  more 2026-01-01-path.md 'Changed in part by: docs/decisions/2026-02-01-n.md'
  more 2026-01-02-number.md 'Changed in part by: D360'
  more 2026-01-03-mixed.md 'Changed in part by: D360' 'Changed in part by: 2026-02-01-n.md'
  more 2026-01-04-twice.md 'Changed in part by: D360' 'Changed in part by:'
  mf mark
  ran '4 records fit:' \
    "$(r 'Path mark' decisions/2026-01-01-path.md)" '    changed in part: names no usable file' \
    "$(r 'Number mark' decisions/2026-01-02-number.md)" '    changed in part: names no usable file' \
    "$(r 'Mixed mark' decisions/2026-01-03-mixed.md)" '    changed in part by: docs/decisions/2026-02-01-n.md' \
    '    changed in part: names no usable file' \
    "$(r 'Twice mark' decisions/2026-01-04-twice.md)" '    changed in part: names no usable file'
}

@test "find: a repeated word counts once, a repeated change name is printed once" {
  indexed decisions
  decision 2026-01-01-a.md 2026-01-01 T 'Alpha'
  decision 2026-01-02-b.md 2026-01-02 T 'Beta'
  more 2026-01-02-b.md 'Changed in part by: 2026-02-01-n.md' 'Changed in part by: 2026-02-01-n.md'
  mf alpha ALPHA alpha beta
  ran '2 records fit:' "$(r Beta decisions/2026-01-02-b.md)" \
    '    changed in part by: docs/decisions/2026-02-01-n.md' "$(r Alpha decisions/2026-01-01-a.md)"
}

@test "find: a replaced record asked for by its number stays in the list beside 12 valid ones that mention it" {
  indexed decisions
  decision 2026-01-01-d12-old.md 2026-01-01 T 'D12 — Old rule' replaced 2026-02-01-n01.md
  for i in 01 02 03 04 05 06 07 08 09 10 11 12; do
    decision "2026-02-$i-n$i.md" "2026-02-$i" T "Note $i"
    more "2026-02-$i-n$i.md" 'see D12'
  done
  mf D12
  ends 0
  [ "$(sed -n 1p "$OUT")" = 'the best 10 of 13 records:' ]
  [ "$(sed -n 2p "$OUT")" = "$(r 'D12 — Old rule' decisions/2026-01-01-d12-old.md)" ]
  [ "$(sed -n 3p "$OUT")" = '    replaced by: docs/decisions/2026-02-01-n01.md' ]
}

@test "find: 12 fitting records give 10 and the count" {
  indexed decisions
  local want=() i
  for i in 01 02 03 04 05 06 07 08 09 10 11 12; do decision "2026-03-$i-w$i.md" "2026-03-$i" T "Word $i"; done
  for i in 12 11 10 09 08 07 06 05 04 03; do want[${#want[@]}]="$(r "Word $i" "decisions/2026-03-$i-w$i.md")"; done
  mf word
  ran 'the best 10 of 12 records:' "${want[@]}" "$(hint)"
}

# many N -- N records that hold "alpha" and "beta".
many() {
  local i
  indexed decisions
  for i in $(seq 1 "$1"); do decision "2026-03-01-w$i.md" 2026-03-01 T "Alpha beta $i"; done
}

@test "find: more than 10 records give the hint once, last, with the first two words as typed" {
  many 11
  mf ALPHA Beta alpha
  ends 0
  same "$ERR"
  [ "$(wc -l < "$OUT")" -eq 12 ]
  [ "$(tail -n 1 "$OUT")" = "$(hint 'ALPHA Beta')" ]
  [ "$(grep -c '^None of these fits' "$OUT")" -eq 1 ]
}

@test "find: the hint prints the words as plain data, also after --dir" {
  many 11
  more 2026-03-01-w1.md 'alpha %s \n $(id) "q r"'
  mf '%s \n' '$(id) "q'
  ends 0
  [ "$(wc -l < "$OUT")" -eq 2 ]
  local i
  for i in 2 3 4 5 6 7 8 9 10 11; do more "2026-03-01-w$i.md" 'alpha %s \n $(id) "q r"'; done
  mf '%s \n' '$(id) "q'
  ends 0
  [ "$(tail -n 1 "$OUT")" = "$(hint '%s \n $(id) "q')" ]
}

@test "find: with one word the hint has no example" {
  many 11
  mf alpha
  ends 0
  [ "$(wc -l < "$OUT")" -eq 12 ]
  [ "$(tail -n 1 "$OUT")" = "$(hint)" ]
}

@test "find: 10 records give no hint" {
  many 10
  mf alpha beta
  ends 0
  [ "$(wc -l < "$OUT")" -eq 11 ]
  [ "$(grep -c 'None of these fits' "$OUT")" -eq 0 ]
}

@test "find: the archive part follows the hint for a word that no record holds" {
  many 11
  raw "$PROJ/docs/archive/decisions-2026-12-29.md" 'gamma in the old file'
  mf alpha gamma
  ends 0
  same "$ERR"
  [ "$(sed -n 12p "$OUT")" = "$(hint 'alpha gamma')" ]
  [ "$(sed -n 13p "$OUT")" = 'no record holds "gamma"; in the archive:' ]
  [ "$(sed -n 14p "$OUT")" = 'docs/archive/decisions-2026-12-29.md:1: gamma in the old file' ]
  [ "$(wc -l < "$OUT")" -eq 14 ]
}

@test "find: capitals and missing Turkish letters find the same records" {
  indexed decisions
  decision 2026-04-01-gun.md 2026-04-01 T 'Gün sonu kasa'
  decision 2026-04-02-pay.md 2026-04-02 T 'PAYLAŞIM bağlantısı ve ĞÖÇÜ'
  decision 2026-04-03-ip.md 2026-04-03 T 'İptal akışı'
  decision 2026-04-04-dot.md 2026-04-04 T "$(printf 'i\314\207ade')"
  local l w
  for l in C en_US.UTF-8 tr_TR.UTF-8; do
    # a locale the machine lacks makes every bash warn: nothing to try there
    [ -z "$(LC_ALL=$l "$MK_BASH" -c : 2>&1)" ] || continue
    for w in 'GUN SONU' 'gün sonu' 'GÜN SONU'; do
      LC_ALL=$l mf $w
      ran '1 record fits:' "$(r 'Gün sonu kasa' decisions/2026-04-01-gun.md)"
    done
    for w in PAYLASIM paylaşım paylasim gocu ğöçü GOCU; do
      LC_ALL=$l mf "$w"
      ran '1 record fits:' "$(r 'PAYLAŞIM bağlantısı ve ĞÖÇÜ' decisions/2026-04-02-pay.md)"
    done
    for w in IPTAL iptal İptal ıptal; do
      LC_ALL=$l mf "$w"
      ran '1 record fits:' "$(r 'İptal akışı' decisions/2026-04-03-ip.md)"
    done
    LC_ALL=$l mf İade
    ran '1 record fits:' "$(r "$(printf 'i\314\207ade')" decisions/2026-04-04-dot.md)"
    LC_ALL=$l mf 'GUN SONU'
    ran '1 record fits:' "$(r 'Gün sonu kasa' decisions/2026-04-01-gun.md)"
  done
}

@test "find: D13 does not give D137" {
  indexed decisions
  decision 2026-05-01-a.md 2026-05-01 T 'D13 — Short'
  decision 2026-05-02-b.md 2026-05-02 T 'D137 — Long'
  decision 2026-05-03-c.md 2026-05-03 T 'Third'
  more 2026-05-03-c.md 'D137, then D13.'
  mf D13
  ran '2 records fit:' "$(r 'D13 — Short' decisions/2026-05-01-a.md)" "$(r Third decisions/2026-05-03-c.md)"
}

@test "find: words are plain text" {
  indexed decisions
  decision 2026-06-01-x.md 2026-06-01 T 'axb'
  decision 2026-06-02-y.md 2026-06-02 T 'Signs'
  more 2026-06-02-y.md 'a.b [x] 50% C# a\b -10 %s $(id) --dir'
  local w
  for w in 'a.b' '[x]' '50%' 'C#' 'a\b' '-10' '%s' '$(id)'; do
    mf "$w"
    ran '1 record fits:' "$(r Signs decisions/2026-06-02-y.md)"
  done
  # only a leading --dir is an option
  mf zzz --dir
  ends 0
  [ "$(sed -n 2p "$OUT")" = "$(r Signs decisions/2026-06-02-y.md)" ]
}

@test "find: a word that only the archive holds is shown beside the hits of the other words" {
  indexed decisions
  decision 2026-07-01-t.md 2026-07-01 T 'TEST plan'
  raw "$PROJ/docs/archive/decisions-2026-12-29.md" 'D137 in a sentence' 'filler' '## D137 — repair done' 'D1370 is another'
  raw "$D/archive-2026-12-28.md" 'D137 again' '# D137 old heading' 'D137 a fourth line'
  long="$(printf 'a%.0s' $(seq 1 151))"
  raw "$PROJ/docs/archive/patterns-2026-12-29.md" "## D999 ${long}ş and more"
  mf D137 TEST
  ran '1 record fits:' "$(r 'TEST plan' decisions/2026-07-01-t.md)" \
    'no record holds "D137"; in the archive:' \
    'docs/archive/decisions-2026-12-29.md:3: ## D137 — repair done' \
    'docs/decisions/archive-2026-12-28.md:2: # D137 old heading' \
    'docs/archive/decisions-2026-12-29.md:1: D137 in a sentence'
  mf D999 zzz
  ran 'no record holds "D999"; in the archive:' \
    "docs/archive/patterns-2026-12-29.md:1: ## D999 ${long}" \
    'no record holds "zzz"'
}

# rep N TEXT -- TEXT N times.
rep() { local i out=""; for ((i = 0; i < $1; i++)); do out="$out$2"; done; printf '%s' "$out"; }
# in_archive WORD LINE... -- the lines shown for a word that only the archive holds.
in_archive() {
  local w="$1"
  shift
  mkdir -p "$D"
  mf "$w"
  ran "no record holds \"$w\"; in the archive:" "$@"
}
A=docs/archive/decisions-2026-12-29.md

@test "find: an archive match far behind in a long line is visible and its section is named" {
  indexed decisions
  raw "$PROJ/$A" '# Top' '## D7 — The heading' '' "$(rep 300 a) needle tail"
  in_archive needle "$A:4 (## D7 — The heading): …$(rep 39 a) needle tail"
}

@test "find: an archive match within the first 160 bytes gives the start of the line, one byte further a window" {
  indexed decisions
  raw "$PROJ/$A" '## Head' "needle $(rep 200 a)" "$(rep 154 b)needle tail" "$(rep 155 c)needle tail"
  in_archive needle "$A:2 (## Head): needle $(rep 153 a)" \
    "$A:3 (## Head): $(rep 154 b)needle" \
    "$A:4 (## Head): …$(rep 40 c)needle tail"
}

@test "find: Turkish letters before the archive match do not shift the window" {
  indexed decisions
  local unit dot
  dot="$(printf 'i\314\207')"
  unit="İı${dot}ş"
  # 90 letters in 180 bytes: folded the match stands before byte 160, in the line after it
  raw "$PROJ/$A" "$(rep 90 ş)needle" "$(rep 40 "$unit")xx needle end" "$(rep 40 "$unit")xxİPTAL ${dot}ade"
  in_archive needle "$A:1: …$(rep 20 ş)needle" \
    "$A:2: …$(rep 4 "$unit")xx needle end"
  in_archive iptal "$A:3: …ş$(rep 4 "$unit")xxİPTAL ${dot}ade"
}

@test "find: the archive line shows D13, not an earlier D137 of the same line" {
  indexed decisions
  raw "$PROJ/$A" "D137 $(rep 200 a) D13 here"
  in_archive D13 "$A:1: …$(rep 39 a) D13 here"
}

@test "find: the archive cuts are never inside a character" {
  indexed decisions
  raw "$PROJ/$A" "## $(rep 76 h)ş tail" "$(rep 100 €)needle$(rep 100 €)"
  in_archive needle "$A:2 (## $(rep 76 h)): …$(rep 13 €)needle$(rep 38 €)"
}

@test "find: a long word in the archive is held whole, a longer one from its beginning" {
  indexed decisions
  local w150 w170 tr
  w150="$(rep 150 w)"
  w170="START$(rep 170 v)"
  tr="$(rep 150 u)ş"
  raw "$PROJ/$A" "$(rep 200 a)${w150}bbbb" "$(rep 200 a)${w170}bbbb" "$(rep 200 a)${tr}bbbb"
  in_archive "$w150" "$A:1: …$(rep 10 a)$w150"
  in_archive "$w170" "$A:2: …START$(rep 155 v)"
  # the match ends in a letter of two bytes: the window keeps all of it
  in_archive "$tr" "$A:3: …$(rep 8 a)$tr"
}

@test "find: no heading above, a heading line, and the heading of another archive file" {
  indexed decisions
  local b=docs/archive/patterns-2026-12-29.md
  raw "$PROJ/$A" 'needle before any heading' '## Upper heading' '## needle heading' '## Last heading'
  raw "$PROJ/$b" 'needle in the second file'
  in_archive needle "$A:3: ## needle heading" \
    "$A:1: needle before any heading" \
    "$b:1: needle in the second file"
}

@test "find: a heading behind a BOM names the section, a line such as #tag does not" {
  indexed decisions
  raw "$PROJ/$A" "$(printf '\357\273\277## First')" 'needle here' '## Real' '#tag' 'other here'
  in_archive needle "$A:2 (## First): needle here"
  in_archive other "$A:5 (## Real): other here"
}

@test "find: control characters in the section and the window are blanks, and both are plain data" {
  indexed decisions
  raw "$PROJ/$A" "$(printf '## A\tb %%s \\n\r')" "$(rep 200 a)$(printf '\033needle\t%%d\r')"
  in_archive needle "$A:2 (## A b %s \\n): …$(rep 39 a) needle %d"
}

@test "find: 700 records and an archive of 1.7 MB answer within 10 seconds" {
  indexed decisions
  mkdir -p "$D" "$PROJ/docs/archive"
  local i n t line
  for i in $(seq 1 700); do
    n="$(printf '%03d' "$i")"
    printf -- '---\ndate: 2026-01-01\ntopic: T\nstatus: valid\n---\n# D%s — about the common word\n\nThe common text.\n' "$i" > "$D/2026-01-01-r$n.md"
  done
  line="$(rep 100 'ş text ') needle"
  for i in $(seq 1 2100); do printf '## Section %s\n%s\n' "$i" "$line"; done > "$PROJ/$A"
  [ "$(wc -c < "$PROJ/$A")" -gt 1700000 ]
  t=$SECONDS
  mf common needle
  t=$((SECONDS - t))
  echo "# 700 records and the archive: ${t}s" >&3
  ends 0
  [ "$(grep -c "^$A:" "$OUT")" -eq 3 ]
  [ "$t" -lt 10 ]
}

@test "find: patterns are searched too, a gone one last on a tie" {
  indexed decisions patterns
  pattern old-way.md 2026-08-02 hooks 'Trap of the old way' gone
  pattern new-way.md 2026-08-01 hooks 'Trap of the new way'
  decision 2026-07-01-t.md 2026-07-01 T 'Unrelated'
  mf trap
  ran '2 records fit:' "$(r 'Trap of the new way' patterns/new-way.md)" "$(r 'Trap of the old way' patterns/old-way.md)" \
    '    gone: no longer applies'
}

@test "find: a table in docs/DECISIONS.md: exit 3 and the sentence; beside record patterns: exit 0 and the sentence" {
  raw "$PROJ/docs/DECISIONS.md" '| date | decision |' '| 2026-01-01 | trap |'
  mf trap
  ends 3
  same "$OUT"
  same "$ERR" 'docs/DECISIONS.md is not an index: search the file itself'
  cd "$PROJ"
  find_raw trap
  ends 3
  same "$ERR" 'docs/DECISIONS.md is not an index: search the file itself'
  indexed patterns
  pattern t.md 2026-08-01 hooks 'Trap'
  decision 2026-01-01-own.md 2026-01-01 T 'Trap of an own ADR'
  mf trap
  ends 0
  same "$OUT" '1 record fits:' "$(r Trap patterns/t.md)"
  same "$ERR" 'docs/DECISIONS.md is not an index: search the file itself'
}

@test "find: the empty index and no record folder inside a project with records: nothing of the outer one" {
  indexed decisions
  decision 2026-09-01-a.md 2026-09-01 T 'Outer word'
  local lane="$PROJ/.claude/worktrees/lane"
  raw "$lane/docs/DECISIONS.md" '# DECISIONS' '' 'Index, written by memokit from `decisions/`. Do not edit; search here, open only the file you need.'
  cd "$lane"
  find_raw outer
  ends 3
  same "$OUT"
  same "$ERR" "memokit: no records of the memokit form under $lane"
}

@test "find: a nested project with its own table inside a project with records: nothing of the outer one" {
  indexed decisions
  decision 2026-09-01-a.md 2026-09-01 T 'Outer word'
  raw "$PROJ/nested/docs/DECISIONS.md" '| date | decision |' '| 2026-01-01 | outer |'
  cd "$PROJ/nested"
  find_raw outer
  ends 3
  same "$OUT"
  same "$ERR" 'docs/DECISIONS.md is not an index: search the file itself'
}

@test "find: an own folder without an index is named beside the results of the other folder" {
  indexed patterns
  pattern t.md 2026-08-01 hooks 'Trap'
  raw "$D/0001-postgres.md" '# ADR 1: use postgres'
  mf postgres
  ends 1
  same "$OUT" 'no record holds "postgres"'
  same "$ERR" 'docs/decisions/ has no index: search the folder itself'
  mf trap
  ends 0
  same "$OUT" '1 record fits:' "$(r Trap patterns/t.md)"
  same "$ERR" 'docs/decisions/ has no index: search the folder itself'
}

@test "find: own folders alone are named, exit 3" {
  raw "$D/0001-postgres.md" '# ADR 1: use postgres'
  mf postgres
  ends 3
  same "$OUT"
  same "$ERR" 'docs/decisions/ has no index: search the folder itself'
  raw "$P/trap.md" '# Trap'
  mf postgres
  ends 3
  same "$ERR" 'docs/decisions/ has no index: search the folder itself' \
    'docs/patterns/ has no index: search the folder itself'
}

@test "find: no records at all is exit 3 with a sentence" {
  mkdir -p "$D"
  mf own
  ends 3
  same "$OUT"
  grep -q 'no records of the memokit form' "$ERR"
  # an empty folder is not named
  [ "$(wc -l < "$ERR")" -eq 1 ]
  find_raw --dir "$PROJ/no-such" own
  ends 3
}

@test "find: from a subfolder and through a linked mk-find" {
  indexed decisions
  decision 2026-09-01-a.md 2026-09-01 T 'Here'
  mkdir -p "$PROJ/src/deep" "$BATS_TEST_TMPDIR/link"
  ln -s "$MK_REPO/bin/mk-find" "$BATS_TEST_TMPDIR/link/mk-find"
  cd "$PROJ/src/deep"
  find_raw here
  ran '1 record fits:' "$(r Here decisions/2026-09-01-a.md)"
  run "$BATS_TEST_TMPDIR/link/mk-find" here
  [ "$status" -eq 0 ]
  [ "$output" = "1 record fits:"$'\n'"$(r Here decisions/2026-09-01-a.md)" ]
}

@test "find: nothing found is exit 1, no word or seven words exit 2" {
  indexed decisions
  decision 2026-09-01-a.md 2026-09-01 T 'Here'
  mf zzz
  none zzz
  mf a b c d e f
  ends 0
  local args
  mf; ends 2; same "$OUT"; grep -q '^usage: mk-find' "$ERR"
  mf a b c d e f g; ends 2
  mf ''; ends 2
  mf '  '; ends 2
  mf $'two\nlines'; ends 2
  mf $'a\tb'; ends 2
  mf "$(printf '\314\207')"; ends 2
  find_raw --dir; ends 2
  find_raw --dir '' x; ends 2
}

@test "find: a record that is a link, a linked folder, index or archive file is skipped" {
  indexed decisions patterns
  decision 2026-09-01-a.md 2026-09-01 T 'Own word'
  raw "$BATS_TEST_TMPDIR/away/2026-09-02-b.md" '---' 'date: 2026-09-02' '---' '# Linked word' 'secretword'
  ln -s "$BATS_TEST_TMPDIR/away/2026-09-02-b.md" "$D/2026-09-02-b.md"
  mkdir -p "$PROJ/docs/archive"
  ln -s "$BATS_TEST_TMPDIR/away/2026-09-02-b.md" "$PROJ/docs/archive/decisions-2026-01-01.md"
  ln -s "$BATS_TEST_TMPDIR/away" "$P"
  mf secretword
  none secretword
  rm "$PROJ/docs/DECISIONS.md"
  raw "$BATS_TEST_TMPDIR/away/index" 'Index, written by memokit from `decisions/`.'
  ln -s "$BATS_TEST_TMPDIR/away/index" "$PROJ/docs/DECISIONS.md"
  mf own
  ends 3
}

@test "find: CRLF and a BOM, the front matter only at the top, the file name without a heading" {
  indexed decisions
  mkdir -p "$D"
  printf '\357\273\277---\r\ndate: 2026-10-01\r\ntopic: T\r\nstatus: replaced\r\nreplaced-by: 2026-10-02-b.md\r\n---\r\n\r\n# Win\tline\033[1m\r\nstatus: valid\r\n' > "$D/2026-10-01-a.md"
  raw "$D/2026-10-02-b.md" 'win without a heading' '---' 'status: replaced' 'replaced-by: x.md' '---'
  mf win
  ran '2 records fit:' \
    '- Win line [1m | docs/decisions/2026-10-01-a.md' \
    '    replaced by: docs/decisions/2026-10-02-b.md' \
    '- 2026-10-02-b.md | docs/decisions/2026-10-02-b.md'
}

@test "find: 700 records answer within 10 seconds and in less than 4,000 bytes" {
  indexed decisions
  mkdir -p "$D"
  local i n t
  for i in $(seq 1 700); do
    n="$(printf '%03d' "$i")"
    printf -- '---\ndate: 2026-01-01\ntopic: T\nstatus: valid\n---\n# D%s — a decision about the common word\n\nThe common text of this record.\nWhy: a reason.\nChanged in part by: 2026-01-01-r001.md\n' "$i" > "$D/2026-01-01-r$n.md"
  done
  t=$SECONDS
  mf common word reason
  t=$((SECONDS - t))
  echo "# 700 records: ${t}s, $(wc -c < "$OUT") bytes" >&3
  ends 0
  [ "$(sed -n 1p "$OUT")" = 'the best 10 of 700 records:' ]
  [ "$t" -lt 10 ]
  [ "$(wc -c < "$OUT")" -lt 4000 ]
}
