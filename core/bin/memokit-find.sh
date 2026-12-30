#!/usr/bin/env bash
# Looks up decision and pattern records by words. Reads only; bash 3.2-safe.
#   memokit-find.sh [--dir DIR] WORD...    1 to 6 words, a quoted phrase is one
# Root: DIR, else the nearest folder from here upwards that holds
# docs/decisions/, docs/patterns/, docs/DECISIONS.md or docs/PATTERNS.md: the
# nearest project, never one above it. A folder is searched only when its index
# (docs/DECISIONS.md, docs/PATTERNS.md) is the one memokit writes. Text of a
# record, an index or an archive is data only; links are not followed.
# Exit: 0 something printed, 1 nothing found, 2 usage, 3 no records of the
# memokit form.

# bytes, not characters: case and Turkish letters are folded by the code below
export LC_ALL=C
unset GLOBIGNORE
set -o pipefail

usage() {
  printf 'usage: mk-find [--dir DIR] WORD... (1 to 6 words; a quoted phrase is one word)\n' >&2
  exit 2
}

die() { # die CODE REASON
  printf 'memokit: %s\n' "$2" >&2
  exit "$1"
}

# shared by both passes; octal escapes are the UTF-8 bytes of the letters
# shellcheck disable=SC2016 # awk, not shell
AWK_LIB='
function fold(s) {
  gsub(/\314\207/, "", s)
  gsub(/\304\260|\304\261/, "i", s)
  gsub(/\305\236|\305\237/, "s", s)
  gsub(/\304\236|\304\237/, "g", s)
  gsub(/\303\207|\303\247/, "c", s)
  gsub(/\303\226|\303\266/, "o", s)
  gsub(/\303\234|\303\274/, "u", s)
  return tolower(s)
}
# the words from the environment: -v would read backslashes
function words(   i, n, raw, w, seen) {
  n = split(ENVIRON["MK_WORDS"], raw, "\n")
  for (i = 1; i <= n; i++) {
    w = fold(raw[i])
    if (w == "" || (w in seen)) continue
    seen[w] = 1
    word[++nw] = w
    orig[nw] = raw[i]
    digit[nw] = (w ~ /[0-9]$/)
  }
}
# where the word first stands in the line, or 0; a word that ends in a digit
# fits only where no digit follows
function place(line, i,   p, off) {
  if (!digit[i]) return index(line, word[i])
  while ((p = index(line, word[i])) > 0) {
    if (substr(line, p + length(word[i]), 1) !~ /[0-9]/) return off + p
    line = substr(line, p + 1)
    off += p
  }
  return 0
}
function holds(line, i) { return place(line, i) > 0 }
function clean(s) { gsub(/[\001-\037\177]/, " ", s); return s }
'

# one line per record that holds a word: 1 score rank date name path heading
# changes replaced-by gone unnamed-change; one per word that no record holds: 2 -number word
# shellcheck disable=SC2016 # awk, not shell
AWK_RECORDS='
BEGIN { words() }
# a name of a file in the record folder, or nothing
function record_name(s) {
  if (s ~ /\.md$/ && index(s, "/") == 0 && s !~ /[\001-\037\177]/) return s
  return ""
}
function flush(   i, score, name, i2) {
  if (file == "") return
  for (i = 1; i <= nw; i++) {
    if (i in inall) { score++; found[i] = 1 }
    if (i in inhead) score += 3
  }
  if (score) {
    name = file; sub(/.*\//, "", name)
    if (head == "") head = name
    if (date !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) date = "0"
    print "1\t" score "\t" (status == "replaced" || status == "gone") "\t" date "\t" name "\t" file "\t" clean(head) "\t" (changes == "" ? "-" : changes) "\t" (by != "" ? by : (status == "replaced" ? "?" : "-")) "\t" (status == "gone" ? "gone" : "-") "\t" (unnamed ? "unnamed" : "-")
  }
  for (i2 in inall) delete inall[i2]
  for (i2 in inhead) delete inhead[i2]
  for (i2 in named) delete named[i2]
}
FNR == 1 { flush(); file = FILENAME; head = date = status = by = changes = ""; front = unnamed = 0 }
{
  line = $0
  sub(/\r$/, "", line)
  low = fold(line)
  for (i = 1; i <= nw; i++) if (holds(low, i)) inall[i] = 1
}
FNR == 1 {
  first = line
  sub(/^\357\273\277/, "", first)
  if (first == "---") { front = 1; next }
}
front {
  if (line == "---") { front = 0; next }
  p = index(line, ":")
  if (p) {
    key = substr(line, 1, p - 1); val = substr(line, p + 1)
    gsub(/^[ \t]+|[ \t]+$/, "", key); gsub(/^[ \t]+|[ \t]+$/, "", val)
    if (key == "date") date = val
    if (key == "status") status = val
    if (key == "replaced-by") by = record_name(val)
  }
  next
}
head == "" && /^# / {
  head = substr(line, 3)
  gsub(/^[ \t]+|[ \t]+$/, "", head)
  low = fold(head)
  for (i = 1; i <= nw; i++) if (holds(low, i)) inhead[i] = 1
}
/^Changed in part by:/ {
  n = split(substr(line, 20), token, /[ \t`,;()<>]+|\[|\]/)
  usable = 0
  for (i = 1; i <= n; i++) {
    t = token[i]
    sub(/\.$/, "", t)
    t = record_name(t)
    if (t == "") continue
    usable = 1
    if (!(t in named)) { named[t] = 1; changes = changes (changes == "" ? "" : "/") t }
  }
  if (!usable) unnamed = 1
}
END {
  flush()
  for (i = 1; i <= nw; i++) if (!(i in found)) print "2\t-" i "\t" orig[i]
}
'

# the words that no record holds, in the old whole files: at most 3 lines per
# word, heading lines first. Exit 0 when a line was found.
# shellcheck disable=SC2016 # awk, not shell
AWK_ARCHIVE='
BEGIN { words() }
# at most max bytes, never inside a UTF-8 character
function cut(s, max,   n) {
  if (length(s) <= max) return s
  n = max
  while (n > 0 && substr(s, n + 1, 1) ~ /^[\200-\277]/) n--
  return substr(s, 1, n)
}
# the byte of the line that became byte p of fold(line): a combining dot is
# dropped there and a Turkish letter of two bytes is one
function origin(line, p,   n, m, i, j, part, piece, len, at, done) {
  n = split(line, part, /\314\207/)
  for (i = 1; i <= n; i++) {
    m = split(part[i], piece, /\304\260|\304\261|\305\236|\305\237|\304\236|\304\237|\303\207|\303\247|\303\226|\303\266|\303\234|\303\274/)
    for (j = 1; j <= m; j++) {
      len = length(piece[j])
      if (done + len >= p) return at + p - done
      done += len
      at += len
      if (j == m) break
      if (++done >= p) return at + 1
      at += 2
    }
    at += 2
  }
  return at
}
# the text of an archive line: its start, or a window that holds the whole match
function shown(line, low, i,   p, first, last, from) {
  p = place(low, i)
  first = origin(line, p)
  last = origin(line, p + length(word[i]) - 1)
  while (substr(line, last + 1, 1) ~ /^[\200-\277]/) last++
  if (last <= length(cut(line, 160))) return clean(cut(line, 160))
  from = first - 40
  if (from < last - 159) from = last - 159
  if (from > first) from = first
  while (substr(line, from, 1) ~ /^[\200-\277]/) from++
  return "\342\200\246" clean(cut(substr(line, from), 160))
}
FNR == 1 { section = "" }
{
  line = $0
  sub(/\r$/, "", line)
  low = fold(line)
  heading = (line ~ /^#/)
  for (i = 1; i <= nw; i++) {
    if (!holds(low, i)) continue
    # only the lines that are kept are worth the work
    if ((heading ? nh[i] : nt[i]) >= 3) continue
    under = (heading || section == "") ? "" : " (" clean(cut(section, 80)) ")"
    out = FILENAME ":" FNR under ": " shown(line, low, i)
    if (heading) h[i, ++nh[i]] = out
    else t[i, ++nt[i]] = out
  }
  bare = line
  if (FNR == 1) sub(/^\357\273\277/, "", bare)
  if (bare ~ /^#+[ \t]+[^ \t]/) section = bare
}
END {
  for (i = 1; i <= nw; i++) {
    said = "no record holds \"" orig[i] "\""
    if (!(nh[i] + nt[i])) { print said; continue }
    any = 1
    print said "; in the archive:"
    left = 3
    for (k = 1; k <= nh[i] && left > 0; k++) { print h[i, k]; left-- }
    for (k = 1; k <= nt[i] && left > 0; k++) { print t[i, k]; left-- }
  }
  exit !any
}
'

# plain_file PATH -- a readable regular file that is no link, its name without
# control characters.
plain_file() {
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ]
}

# plain_dir PATH -- a folder that is no link.
plain_dir() { [ ! -L "$1" ] && [ -d "$1" ]; }

# own_folder PATH -- a folder that is no link and holds a record file.
own_folder() {
  local f
  plain_dir "$1" || return 1
  for f in "$1"/*.md; do
    if plain_file "$f"; then return 0; fi
  done
  return 1
}

# is_index PATH -- the index that memokit writes.
is_index() {
  plain_file "$1" && grep -q '^Index, written by memokit from ' "$1"
}

# find_root NAME... -- sets ROOT to the nearest folder from here upwards that
# holds one of the names.
find_root() {
  local d name
  d="$(pwd -P)" || return 1
  while :; do
    for name in "$@"; do
      if [ -e "${d%/}/$name" ]; then ROOT="$d"; return 0; fi
    done
    [ -n "${d%/}" ] || return 1
    d="${d%/*}"
    [ -n "$d" ] || d=/
  done
}

dir=""
if [ "${1:-}" = --dir ]; then
  if [ $# -lt 2 ] || [ -z "$2" ]; then usage; fi
  dir="$2"
  shift 2
fi
if [ $# -lt 1 ] || [ $# -gt 6 ]; then usage; fi
WORDS=""
for w in "$@"; do
  case "$w" in *[[:cntrl:]]*) usage ;; esac
  # nothing but blanks, or the dot that folding drops, would fit every record
  rest="${w//$'\314\207'/}"
  case "$rest" in *[![:space:]]*) ;; *) usage ;; esac
  WORDS="$WORDS$w"$'\n'
done

ROOT=""
if [ -n "$dir" ]; then
  ROOT="$(CDPATH='' cd -P -- "$dir" 2>/dev/null && pwd -P)" || die 3 'no such folder'
else
  # one search for all four: a lane or a nested project with an index file and
  # no record folder must not show the records of a folder above it
  find_root docs/decisions docs/patterns docs/DECISIONS.md docs/PATTERNS.md ||
    die 3 'no records of the memokit form here'
fi
CDPATH='' cd -P -- "$ROOT" || die 3 'no such folder'

files=() archives=() said=0 counted=0
if plain_dir docs; then
  for f in docs/archive/decisions-*.md docs/archive/patterns-*.md; do
    if plain_dir docs/archive && plain_file "$f"; then archives[${#archives[@]}]="$f"; fi
  done
  for kind in decisions patterns; do
    index=docs/DECISIONS.md
    [ "$kind" = decisions ] || index=docs/PATTERNS.md
    if ! is_index "$index"; then
      if [ -e "$index" ] || [ -L "$index" ]; then
        printf '%s is not an index: search the file itself\n' "$index" >&2
        said=1
      elif own_folder "docs/$kind"; then
        printf 'docs/%s/ has no index: search the folder itself\n' "$kind" >&2
        said=1
      fi
      continue
    fi
    plain_dir "docs/$kind" || continue
    counted=1
    for f in "docs/$kind"/*.md; do
      plain_file "$f" || continue
      case "${f##*/}" in
        archive-*) archives[${#archives[@]}]="$f" ;;
        *) files[${#files[@]}]="$f" ;;
      esac
    done
  done
fi
if [ "$counted" -eq 0 ]; then
  [ "$said" -eq 1 ] || printf 'memokit: no records of the memokit form under %s\n' "${ROOT//[[:cntrl:]]/ }" >&2
  exit 3
fi

# /dev/null: without a file awk would read standard input
ranked="$(MK_WORDS="$WORDS" awk "$AWK_LIB$AWK_RECORDS" ${files[@]+"${files[@]}"} /dev/null |
  sort -t $'\t' -k1,1n -k2,2nr -k3,3n -k4,4r -k5,5 -k6,6)" || die 3 'the records cannot be read'

total=0 shown="" missing=""
while IFS=$'\t' read -r type _ b _ _ path head changes by gone unnamed; do
  case "$type" in
    2) missing="$missing$b"$'\n' ;;
    1)
      total=$((total + 1))
      [ "$total" -le 10 ] || continue
      shown="$shown- $head | $path"$'\n'
      folder="${path%/*}"
      while [ "$changes" != - ] && [ -n "$changes" ]; do
        shown="$shown    changed in part by: $folder/${changes%%/*}"$'\n'
        case "$changes" in */*) changes="${changes#*/}" ;; *) changes="" ;; esac
      done
      [ "$unnamed" = - ] || shown="$shown    changed in part: names no usable file"$'\n'
      # no file name is "?": every usable one ends in .md
      case "$by" in
        -) ;;
        '?') shown="$shown    replaced: names no usable file"$'\n' ;;
        *) shown="$shown    replaced by: $folder/$by"$'\n' ;;
      esac
      [ "$gone" = - ] || shown="$shown    gone: no longer applies"$'\n'
      ;;
  esac
done < <(printf '%s\n' "$ranked" 2>/dev/null)

code=1
if [ "$total" -gt 0 ]; then
  code=0
  if [ "$total" -gt 10 ]; then
    printf 'the best 10 of %s records:\n' "$total"
  elif [ "$total" -eq 1 ]; then
    printf '1 record fits:\n'
  else
    printf '%s records fit:\n' "$total"
  fi
  printf '%s' "$shown"
  if [ "$total" -gt 10 ]; then
    example=""
    if [ $# -ge 2 ]; then example=", such as \"$1 $2\""; fi
    printf 'None of these fits? Search again with a rarer word or with neighbouring words in quotes%s: the archive is searched only for what no record holds.\n' "$example"
  fi
fi
if [ -n "$missing" ]; then
  if MK_WORDS="$missing" awk "$AWK_LIB$AWK_ARCHIVE" ${archives[@]+"${archives[@]}"} /dev/null; then code=0; fi
fi
exit "$code"
