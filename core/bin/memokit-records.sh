#!/usr/bin/env bash
# Writes the indexes of the decision and pattern records. bash 3.2-safe.
#   memokit-records.sh index --dir DIR
# DIR: the project root. docs/decisions/*.md give docs/DECISIONS.md,
# docs/patterns/*.md give docs/PATTERNS.md; a missing folder leaves its index
# alone. Text of a record or an index is data only.
# Each folder stands on its own: what stops one (bad records, an index that
# cannot be replaced or written) leaves only its own index unwritten.
# Exit: 0 written, 2 usage, 3 no record folder, 4 bad records in a folder (one
# line each), else 5 an index cannot be replaced or written; 5 and nothing
# written when docs/ is a link. Each index is replaced whole.
# A folder with entries of the project's own, no record and no index yet gets
# none, like bad records; dot names and archive-* files do not count.

# bytes, not characters: names and texts pass through as they are
export LC_ALL=C
unset GLOBIGNORE

NOTE_END='. Do not edit; search here, open only the file you need.'
BAD=""
TMPS=()

usage() {
  printf 'usage: memokit-records.sh index --dir DIR\n' >&2
  exit 2
}

die() { # die CODE REASON
  printf 'memokit: %s\n' "$2" >&2
  exit "$1"
}

# say FORMAT ARG... -- printf in a subshell: after a failed write bash 3.2 keeps
# the text in its buffer, and a child of the next folder would write it into its
# pipe, that is into the other index.
# shellcheck disable=SC2059 # the format is the caller's literal
say() { (printf "$@") 2>/dev/null; }

# bad PATH REASON -- one error line; control characters become spaces.
bad() {
  local line="$1: $2"
  BAD="$BAD${line//[[:cntrl:]]/ }"$'\n'
}

# flush_bad -- fails when error lines were collected, and prints them.
flush_bad() {
  [ -n "$BAD" ] || return 0
  say '%s' "$BAD" >&2
  BAD=""
  return 1
}

# runs from the EXIT trap
# shellcheck disable=SC2317,SC2329
cleanup() {
  local t
  for t in ${TMPS[@]+"${TMPS[@]}"}; do
    if [ -f "$t" ]; then rm -f -- "$t"; fi
  done
}

trap cleanup EXIT

# a closed output goes to /dev/null: bash 3.2 keeps its own message about a
# failed redirection to it in its buffer, which say cannot catch
(: >&2) || exec 2>/dev/null
(: >&1) 2>/dev/null || exec >/dev/null

# trim TEXT -- sets TRIMMED.
trim() {
  TRIMMED="${1#"${1%%[![:space:]]*}"}"
  TRIMMED="${TRIMMED%"${TRIMMED##*[![:space:]]}"}"
}

# is_date TEXT
is_date() {
  case "$1" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) return 0 ;; esac
  return 1
}

# read_record FILE KIND -- sets R_DATE R_TOPIC R_STATUS R_BY R_HEAD; on a bad
# front matter or heading sets R_ERR and fails.
read_record() {
  local line key val n=0 front=1 seen=' '
  R_DATE="" R_TOPIC="" R_STATUS="" R_BY="" R_HEAD="" R_ERR=""
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then
      [ "${line#$'\357\273\277'}" = --- ] || break
      continue
    fi
    if [ "$front" -eq 1 ]; then
      if [ "$line" = --- ]; then front=0; continue; fi
      case "$line" in *[![:space:]]*) ;; *) continue ;; esac
      case "$line" in *:*) ;; *) R_ERR="line $n is not 'field: value'"; return 1 ;; esac
      trim "${line%%:*}"; key="$TRIMMED"
      trim "${line#*:}"; val="$TRIMMED"
      case "$key" in
        date|topic|status) ;;
        replaced-by) [ "$2" = decisions ] || { R_ERR="unknown field $key"; return 1; } ;;
        *) R_ERR="unknown field $key"; return 1 ;;
      esac
      case "$seen" in *" $key "*) R_ERR="repeated field $key"; return 1 ;; esac
      seen="$seen$key "
      [ -n "$val" ] || { R_ERR="empty field $key"; return 1; }
      case "$key" in
        date) R_DATE="$val" ;;
        topic) R_TOPIC="$val" ;;
        status) R_STATUS="$val" ;;
        *) R_BY="$val" ;;
      esac
      continue
    fi
    case "$line" in *[![:space:]]*) ;; *) continue ;; esac
    case "$line" in '# '*) trim "${line#??}"; R_HEAD="$TRIMMED" ;; esac
    break
  done < "$1"
  if [ "$n" -eq 0 ] || { [ "$front" -eq 1 ] && [ "$n" -eq 1 ]; }; then
    R_ERR='no front matter'
  elif [ "$front" -eq 1 ]; then R_ERR='the front matter is not closed'
  elif [ -z "$R_DATE" ]; then R_ERR='no field date'
  elif [ -z "$R_TOPIC" ]; then R_ERR='no field topic'
  elif [ -z "$R_STATUS" ]; then R_ERR='no field status'
  elif [ -z "$R_HEAD" ]; then R_ERR='no heading'
  fi
  [ -z "$R_ERR" ]
}

# check_record FILE KIND FOLDER -- sets R_* and fails with R_ERR on a bad record.
check_record() {
  local file="$1" kind="$2" folder="$3" name slug other=replaced
  name="${file##*/}"
  slug="${name%.md}"
  if [ -L "$file" ]; then R_ERR='a link'; return 1; fi
  if [ ! -f "$file" ]; then R_ERR='not a file'; return 1; fi
  if [ "$kind" = decisions ]; then
    case "$slug" in
      [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-?*) ;;
      *) R_ERR='the file name is not YYYY-MM-DD-slug.md'; return 1 ;;
    esac
    case "${slug#???????????}" in
      *[!a-z0-9-]*) R_ERR='the file name is not YYYY-MM-DD-slug.md'; return 1 ;;
    esac
  else
    other=gone
    case "$slug" in ''|*[!a-z0-9-]*) R_ERR='the file name is not slug.md'; return 1 ;; esac
  fi
  if [ ! -r "$file" ]; then R_ERR='cannot be read'; return 1; fi
  read_record "$file" "$kind" || return 1
  if ! is_date "$R_DATE"; then R_ERR='date is not YYYY-MM-DD'; return 1; fi
  if [ "$R_STATUS" != valid ] && [ "$R_STATUS" != "$other" ]; then
    R_ERR="status is not valid or $other"; return 1
  fi
  [ "$kind" = decisions ] || return 0
  case "$name" in "$R_DATE"-*) ;; *) R_ERR='date differs from the file name'; return 1 ;; esac
  if [ "$R_STATUS" = valid ]; then
    [ -z "$R_BY" ] || { R_ERR='replaced-by without status replaced'; return 1; }
    return 0
  fi
  [ -n "$R_BY" ] || { R_ERR='status replaced needs replaced-by'; return 1; }
  case "$R_BY" in
    */*) ;;
    *.md) if [ "$R_BY" != "$name" ] && [ -f "$folder/$R_BY" ]; then return 0; fi ;;
  esac
  R_ERR='replaced-by names no other file of the folder'
  return 1
}

# build KIND TITLE -- checks docs/KIND; sets BODY (the whole index), VALID, ALL.
build() {
  local kind="$1" title="$2" folder="$ROOT/docs/$1" file name head topic rows="" last="" t
  local tab=$'\t' sorted
  VALID=0 ALL=0
  BODY="$title"$'\n\n'"Index, written by memokit from \`$kind/\`$NOTE_END"$'\n'
  if [ -L "$folder" ]; then bad "docs/$kind" 'a link'; return; fi
  if [ ! -d "$folder" ]; then bad "docs/$kind" 'not a folder'; return; fi
  # an unreadable folder would give an empty index
  if [ ! -r "$folder" ] || [ ! -x "$folder" ]; then bad "docs/$kind" 'cannot be read'; return; fi
  for file in "$folder"/*.md; do
    name="${file##*/}"
    # the pattern itself, when nothing matches
    if [ ! -e "$file" ] && [ ! -L "$file" ]; then continue; fi
    case "$name" in archive-*) continue ;; esac
    if ! check_record "$file" "$kind" "$folder"; then bad "docs/$kind/$name" "$R_ERR"; continue; fi
    ALL=$((ALL + 1))
    [ "$R_STATUS" = valid ] || continue
    VALID=$((VALID + 1))
    head="${R_HEAD//[[:cntrl:]]/ }"
    head="${head//\[/\\[}"
    head="${head//\]/\\]}"
    topic="${R_TOPIC//[[:cntrl:]]/ }"
    rows="$rows$topic$tab$R_DATE$tab$name$tab- [$head]($kind/$name) $R_DATE"$'\n'
  done
  # a folder with bad records gets no index
  if [ -n "$BAD" ] || [ -z "$rows" ]; then return 0; fi
  # topics in byte order; inside one, newest first, then by file name
  # where a reader of a pipe may stop early, the writer's "Broken pipe" is dropped
  sorted="$(printf '%s' "$rows" 2>/dev/null | sort -t "$tab" -k1,1 -k2,2r -k3,3)" || { say 'memokit: docs/%s: cannot be sorted\n' "$kind" >&2; return 1; }
  while IFS="$tab" read -r t _ _ head; do
    if [ "$t" != "$last" ]; then
      BODY="$BODY"$'\n'"## $t"$'\n'
      last="$t"
    fi
    BODY="$BODY$head"$'\n'
  done < <(printf '%s\n' "$sorted")
}

# check_index KIND TITLE -- the index may be replaced only when the script could
# have written every line of it and no line would vanish unseen: a '## ' line
# stands directly above a link line, and a link line names a record that is
# there, once in the index, and never an archive-* file.
check_index() {
  local kind="$1" name="docs/$2.md" target="$ROOT/docs/$2.md" out what n path
  if [ -L "$target" ]; then bad "$name" 'a link'; return; fi
  [ -e "$target" ] || return 0
  if [ ! -f "$target" ]; then bad "$name" 'not a file'; return; fi
  if [ ! -r "$target" ]; then bad "$name" 'cannot be read'; return; fi
  # awk drops what follows a NUL byte
  # both sides only read the file
  # shellcheck disable=SC2094
  if ! tr -d '\000' < "$target" 2>/dev/null | cmp -s - "$target"; then bad "$name" 'holds a NUL byte'; return; fi
  out="$(TITLE="# $2" NOTE="Index, written by memokit from \`$kind/\`$NOTE_END" DIR="$kind/" awk '
    function stop(n) { print "bad", n; failed = 1; exit }
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != ENVIRON["TITLE"]) stop(1); next }
    NR == 2 { if ($0 !~ /^[ \t]*$/) stop(2); next }
    NR == 3 { if ($0 != ENVIRON["NOTE"]) stop(3); next }
    { path = "" }
    /^- \[([^]]|\\\])*\]\((decisions|patterns)\/[a-z0-9-]+\.md\) [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ {
      path = $0; sub(/.*\]\(/, "", path); sub(/\).*/, "", path)
      if (index(path, ENVIRON["DIR"]) != 1) path = ""
    }
    path != "" && (seen[path]++ || index(path, ENVIRON["DIR"] "archive-") == 1) { stop(NR) }
    path != "" { topic = 0; print "link", NR, path; next }
    topic { stop(topic) }
    /^[ \t]*$/ { next }
    /^## / { topic = NR; next }
    { stop(NR) }
    END { if (!failed) { if (NR < 3) print "bad", NR + 1; else if (topic) print "bad", topic } }
  ' < "$target")" || { bad "$name" 'cannot be read'; return; }
  while read -r what n path; do
    case "$what" in
      bad) bad "$name:$n" 'not a line of the index'; return ;;
      link) [ -f "$ROOT/docs/$path" ] || { bad "$name:$n" 'no such record'; return; } ;;
    esac
  done < <(printf '%s\n' "$out" 2>/dev/null)
}

# stage NAME BODY -- BODY into a new temporary file beside docs/NAME; sets STAGED.
stage() {
  local tmp="$ROOT/docs/.$1.$$.tmp"
  # noclobber: only a file made here is written and removed
  if (set -C; : > "$tmp") 2>/dev/null; then
    TMPS[${#TMPS[@]}]="$tmp"
    # cat writes: after a failed write the printf of bash 3.2 puts the rest
    # of its buffer on stdout
    if { printf '%s' "$2" | cat > "$tmp"; } 2>/dev/null; then STAGED="$tmp"; return 0; fi
  fi
  bad "docs/$1" 'cannot be written'
  flush_bad
}

# has_own FOLDER -- something lies in it; dot names and archive-* files do not
# count.
has_own() {
  local f
  for f in "$1"/*; do
    # the pattern itself, when nothing matches
    if [ ! -e "$f" ] && [ ! -L "$f" ]; then continue; fi
    case "${f##*/}" in archive-*) [ -d "$f" ] || continue ;; esac
    return 0
  done
  return 1
}

# one_index KIND -- checks docs/KIND and writes its index; fails with 4 (bad
# records) or 5 (the index cannot be replaced or written).
one_index() {
  local kind="$1" title=DECISIONS
  [ "$kind" = decisions ] || title=PATTERNS
  build "$kind" "# $title" || return 5
  flush_bad || return 4
  if [ "$ALL" -eq 0 ] && [ ! -e "$ROOT/docs/$title.md" ] && [ ! -L "$ROOT/docs/$title.md" ] &&
    has_own "$ROOT/docs/$kind"; then
    bad "docs/$kind" 'holds no record'
    flush_bad || return 4
  fi
  check_index "$kind" "$title"
  flush_bad || return 5
  stage "$title.md" "$BODY" || return 5
  if ! mv -f -- "$STAGED" "$ROOT/docs/$title.md" 2>/dev/null; then
    say 'memokit: docs/%s.md cannot be written\n' "$title" >&2
    return 5
  fi
  say 'wrote docs/%s.md: %s of %s records\n' "$title" "$VALID" "$ALL"
  return 0
}

if [ $# -ne 3 ] || [ "$1" != index ] || [ "$2" != --dir ] || [ -z "$3" ]; then usage; fi
ROOT="$(CDPATH='' cd -P -- "$3" 2>/dev/null && pwd -P)" || die 3 'no such folder'

kinds=()
for k in decisions patterns; do
  if [ -e "$ROOT/docs/$k" ] || [ -L "$ROOT/docs/$k" ]; then kinds[${#kinds[@]}]="$k"; fi
done
[ "${#kinds[@]}" -gt 0 ] || die 3 'neither docs/decisions/ nor docs/patterns/ exists'
if [ -L "$ROOT/docs" ]; then bad docs 'a link'; flush_bad || exit 5; fi

code=0
for k in "${kinds[@]}"; do
  one_index "$k"
  case $? in
    0) ;;
    4) code=4 ;;
    *) [ "$code" -eq 4 ] || code=5 ;;
  esac
done
exit "$code"
