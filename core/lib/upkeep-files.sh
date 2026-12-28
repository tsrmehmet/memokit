#!/usr/bin/env bash
# The files a project loads, its dead references and exact repeats. Sourced by
# memokit-upkeep.sh, which sets UK_ROOT, UK_KIND, UK_CONFIG, UK_CORE, UK_DIR
# and UK_TOOLS and runs in the C locale. bash 3.2-safe. Writes nothing.
# "~/" is matched and printed as the text a rule file holds.
# shellcheck disable=SC2088

# Import levels below a rule file that are followed.
UKF_MAX_DEPTH=4

# The list: path, level, tools (space-joined) and import depth, by index.
UKF_PATH=()
UKF_LEVEL=()
UKF_HAS=()
UKF_DEPTH=()
# set while Claude Code's rule files are added: imports are followed from them
UKF_SEED=()
UKF_SEEDING=""
UKF_NOTED=$'\n'

# ukf_split TEXT -- sets UKF_LINES: the lines of TEXT that are not empty. No
# heredoc: bash 3.2 writes one to a temp file and reads nothing where it cannot.
ukf_split() {
  local IFS=$'\n'
  set -f
  # shellcheck disable=SC2206 # split at newlines, globbing off
  UKF_LINES=($1)
  set +f
}

# ukf_fields LINE -- a line of "ukf_read refs": sets UKF_REC_KIND, UKF_REC_LINE and
# UKF_REC_TOKEN. Tabs at the ends of the token are cut.
ukf_fields() {
  local rest="${1#*$'\t'}"
  UKF_REC_KIND="${1%%$'\t'*}"
  UKF_REC_LINE="${rest%%$'\t'*}"
  UKF_REC_TOKEN="${rest#*$'\t'}"
  while [[ $UKF_REC_TOKEN == $'\t'* ]]; do UKF_REC_TOKEN="${UKF_REC_TOKEN#?}"; done
  while [[ $UKF_REC_TOKEN == *$'\t' ]]; do UKF_REC_TOKEN="${UKF_REC_TOKEN%?}"; done
}

# ukf_note SENTENCE -- once.
ukf_note() {
  case "$UKF_NOTED" in *$'\n'"$1"$'\n'*) return 0 ;; esac
  UKF_NOTED="$UKF_NOTED$1"$'\n'
  uk_note "$1"
}

# ukf_real PATH -- sets UKF_REAL: the file PATH leads to, links followed and its
# folder physical.
ukf_real() {
  local p="$1" to d n=0
  while [ -L "$p" ] && [ "$n" -lt 40 ]; do
    to="$(readlink "$p")"
    case "$to" in /*) p="$to" ;; *) p="${p%/*}/$to" ;; esac
    n=$((n + 1))
  done
  d="$(CDPATH='' cd -P -- "${p%/*}/" 2>/dev/null && pwd -P)" || d="${p%/*}"
  UKF_REAL="${d%/}/${p##*/}"
}

# ukf_note_link PATH -- a target outside the project is not named: it can be
# another project's.
ukf_note_link() {
  ukf_real "$1"
  case "$UKF_REAL" in
    "$UK_ROOT"/*) ukf_note "$1 is a link to ${UKF_REAL#"$UK_ROOT"/}." ;;
    *) ukf_note "$1 is a link to a file outside the project." ;;
  esac
}

# ukf_add PATH TOOLS [LEVEL] -- the file PATH, which TOOLS load. A file already
# listed, under this or another name, gets the tools and keeps its level. Sets
# UKF_AT to its index, or -1 when nothing is listed. LEVEL: by default project
# inside the root, else user.
ukf_add() {
  local p="$1" level="${3:-}" t i n up="${1%/*}"
  UKF_AT=-1
  if [ ! -e "$p" ]; then
    if [ -L "$p" ]; then
      ukf_note "$p is a link to a missing file; nothing is read from it."
    elif [ -d "$up" ] && [ ! -x "$up" ]; then
      ukf_note "$up cannot be read; a rule file in it may be missing."
    fi
    return 0
  fi
  if [ ! -f "$p" ]; then ukf_note "$p is not a regular file; it is not read."; return 0; fi
  if [ ! -r "$p" ]; then ukf_note "$p cannot be read; it is not counted."; return 0; fi
  if [ -L "$p" ]; then ukf_note_link "$p"; fi
  n=${#UKF_PATH[@]}
  for ((i = 0; i < n; i++)); do
    [ "$p" -ef "${UKF_PATH[i]}" ] || continue
    [ "$p" = "${UKF_PATH[i]}" ] || ukf_note "$p is the same file as ${UKF_PATH[i]}; it is counted once."
    for t in $2; do
      case " ${UKF_HAS[i]} " in *" $t "*) ;; *) UKF_HAS[i]="${UKF_HAS[i]} $t" ;; esac
    done
    UKF_AT=$i
    [ -z "$UKF_SEEDING" ] || UKF_SEED[i]=1
    return 0
  done
  if [ -z "$level" ]; then
    case "$p" in "$UK_ROOT"/*) level=project ;; *) level=user ;; esac
  fi
  UKF_PATH[n]="$p"; UKF_LEVEL[n]="$level"; UKF_HAS[n]="$2"
  UKF_AT=$n
  [ -z "$UKF_SEEDING" ] || UKF_SEED[n]=1
}

# ukf_tree DIR PATTERN DEPTH TOOL -- the files of DIR that match PATTERN, DEPTH
# folders deep at most.
ukf_tree() {
  local f
  [ -d "$1" ] || return 0
  while IFS= read -r -d '' f; do
    ukf_add "$f" "$4"
  done < <(find -L "$1" -maxdepth "$3" -name "$2" ! -type d -print0 2>/dev/null | sort -z)
  find -L "$1" -maxdepth "$3" -name "$2" >/dev/null 2>&1 ||
    ukf_note "$1 cannot be read whole; a rule file in it may be missing."
}

# ukf_walk TOP -- sets UKF_UP to the folders from TOP ("/" by default) down to
# UK_DIR. Each is without its last "/".
ukf_walk() {
  local d="$UK_DIR"
  UKF_UP=()
  while :; do
    UKF_UP=("${d%/}" ${UKF_UP[@]+"${UKF_UP[@]}"})
    if [ "$d" = "$1" ] || [ "$d" = / ]; then break; fi
    d="${d%/*}"
    [ -n "$d" ] || d=/
  done
}

# ukf_first DIR TOOL -- AGENTS.override.md of DIR when it has text, else
# AGENTS.md (Codex).
ukf_first() {
  local o="$1/AGENTS.override.md"
  if [ -s "$o" ]; then ukf_add "$o" "$2"; return 0; fi
  if [ -L "$o" ] && [ ! -e "$o" ]; then ukf_add "$o" "$2"; fi
  ukf_add "$1/AGENTS.md" "$2"
}

# ukf_main_checkout -- the folder Claude Code names the project's memory after:
# the main checkout of the repository, or the root without git.
ukf_main_checkout() {
  local common
  if common="$(git -C "$UK_ROOT" rev-parse --git-common-dir 2>/dev/null)" &&
     common="$(CDPATH='' cd -P -- "$UK_ROOT" && CDPATH='' cd -P -- "$common" 2>/dev/null && pwd -P)"; then
    case "$common" in
      */.git) printf '%s\n' "${common%/.git}" ;;
      *) mkc_git_top "$UK_ROOT" ;;
    esac
    return
  fi
  printf '%s\n' "$UK_ROOT"
}

# uk_slug PATH -- every character outside A-Za-z0-9 as "-" (jq counts
# characters, not bytes, as Claude Code does).
uk_slug() { jq -rn --arg p "$1" '$p | gsub("[^A-Za-z0-9]"; "-")'; }

ukf_claude() {
  local d f has="" cfg="${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}"
  ukf_walk /
  for d in "${UKF_UP[@]}"; do
    for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do
      if [ -e "$d/$f" ] && ! [ "$d/$f" -ef "$cfg/CLAUDE.md" ]; then has=1; fi
    done
  done
  UKF_SEEDING=1
  for d in "${UKF_UP[@]}"; do
    ukf_add "$d/CLAUDE.md" claude
    ukf_add "$d/.claude/CLAUDE.md" claude
    ukf_add "$d/CLAUDE.local.md" claude
    [ -n "$has" ] || ukf_add "$d/AGENTS.md" claude
    ukf_tree "$d/.claude/rules" '*.md' 99 claude
  done
  if [ -n "$cfg" ]; then
    ukf_add "$cfg/CLAUDE.md" claude user
    ukf_tree "$cfg/rules" '*.md' 99 claude
  fi
  UKF_SEEDING=""
  [ -n "$cfg" ] || return 0
  ukf_add "$cfg/projects/$(uk_slug "$(ukf_main_checkout)")/memory/MEMORY.md" claude user
}

ukf_codex() {
  local d home="${CODEX_HOME:-${HOME:+$HOME/.codex}}"
  ukf_walk "$UKF_TOP"
  for d in "${UKF_UP[@]}"; do ukf_first "$d" codex; done
  [ "$UK_KIND" != code ] || ukf_add "$UK_ROOT/CLAUDE.md" codex
  [ -z "$home" ] || ukf_first "$home" codex
}

ukf_antigravity() {
  local d f
  ukf_walk "$UKF_TOP"
  for d in "${UKF_UP[@]}"; do
    for f in AGENTS.md GEMINI.md .agents/AGENTS.md .agents/GEMINI.md; do ukf_add "$d/$f" antigravity; done
    ukf_tree "$d/.agents/rules" '*.md' 1 antigravity
  done
  [ "$UK_KIND" != code ] || ukf_add "$UK_ROOT/CLAUDE.md" antigravity
  if [ -n "${HOME:-}" ]; then
    for f in AGENTS.md GEMINI.md config/AGENTS.md config/GEMINI.md; do ukf_add "$HOME/.gemini/$f" antigravity; done
    ukf_tree "$HOME/.gemini/config/rules" '*.md' 1 antigravity
  fi
  ukf_note "The list of files antigravity loads is from the tool's docs, not measured."
}

ukf_copilot() {
  local d f home="${COPILOT_HOME:-${HOME:+$HOME/.copilot}}"
  ukf_walk "$UKF_TOP"
  for d in "${UKF_UP[@]}"; do
    for f in AGENTS.md CLAUDE.md .claude/CLAUDE.md GEMINI.md .github/copilot-instructions.md; do
      ukf_add "$d/$f" copilot
    done
    ukf_tree "$d/.github/instructions" '*.instructions.md' 99 copilot
  done
  [ -n "$home" ] || return 0
  ukf_add "$home/copilot-instructions.md" copilot
  ukf_tree "$home/instructions" '*.instructions.md' 99 copilot
}

ukf_cursor() {
  local d f
  ukf_walk "$UKF_TOP"
  for d in "${UKF_UP[@]}"; do
    for f in AGENTS.md CLAUDE.md CLAUDE.local.md; do ukf_add "$d/$f" cursor; done
    ukf_tree "$d/.grok/rules" '*.md' 1 cursor
    ukf_tree "$d/.claude/rules" '*.md' 1 cursor
    ukf_tree "$d/.cursor/rules" '*.mdc' 99 cursor
  done
  [ -z "${HOME:-}" ] || ukf_add "$HOME/.grok/AGENTS.md" cursor
  ukf_note "The list of files cursor loads is from the tool's docs, not measured."
}

# ukf_memokit FILE TOOL -- memokit's own text.
ukf_memokit() {
  if [ -e "$1" ]; then ukf_add "$1" "$2" memokit
  else ukf_note "memokit's ${1##*/} is not in this install; it is not counted."; fi
}

# ukf_read MODE FILE -- outside fenced blocks, MODE refs: "KIND line token" for
# every code span (S), link target (L) and @import (I); MODE lines: "line text"
# for every line that can be a repeat.
ukf_read() {
  awk -v mode="$1" '
    function out(k, t) { if (t != "") printf "%s\t%d\t%s\n", k, NR, t }
    { sub(/\r$/, "") }
    NR == 1 { sub(/^\357\273\277/, "") }
    {
      s = $0; sub(/^[ \t]+/, "", s)
      if (match(s, /^```+/) || match(s, /^~~~+/)) {
        c = substr(s, 1, 1); n = RLENGTH; after = substr(s, n + 1)
        if (open == "") {
          if (c == "~" || index(after, "`") == 0) { open = c; olen = n; next }
        } else if (c == open && n >= olen && after ~ /^[ \t]*$/) { open = ""; next }
      }
      if (open != "") next
    }
    mode == "lines" {
      if (s ~ /^#/) next
      sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", s)
      sub(/^\[[ xX]\][ \t]+/, "", s)
      if (s ~ /^#/ || s ~ /^[|: \t-]+$/) next
      gsub(/[ \t\r\v\f]+/, " ", s); sub(/ $/, "", s)
      if (length(s) >= 40) printf "%d\t%s\n", NR, s
      next
    }
    {
      rest = $0; plain = ""
      while ((i = index(rest, "`"))) {
        plain = plain substr(rest, 1, i - 1); rest = substr(rest, i)
        match(rest, /^`+/); n = RLENGTH; body = substr(rest, n + 1)
        b = body; off = 0; pos = 0
        while (match(b, /`+/)) {
          if (RLENGTH == n) { pos = off + RSTART; break }
          off += RSTART + RLENGTH - 1; b = substr(b, RSTART + RLENGTH)
        }
        if (pos) {
          span = substr(body, 1, pos - 1)
          if (span ~ /^ .* $/) span = substr(span, 2, length(span) - 2)
          out("S", span); plain = plain "_"; rest = substr(body, pos + n)
        } else { plain = plain substr(rest, 1, n); rest = body }
      }
      plain = plain rest

      # a target longer than a path can be is not looked at: the time stays
      # in step with the length of the line
      parts = split(plain, seg, /\]\(/)
      for (p = 2; p <= parts; p++) {
        u = substr(seg[p], 1, 1024); depth = 0; off = 0; w = u
        while (match(w, /[()]/)) {
          if (substr(w, RSTART, 1) == "(") depth++
          else if (depth == 0) { out("L", substr(u, 1, off + RSTART - 1)); break }
          else depth--
          off += RSTART; w = substr(w, RSTART + 1)
        }
      }

      count = split(plain, word, /[ \t]+/)
      for (w = 1; w <= count; w++) {
        t = word[w]; sub(/^[(\["*\047]+/, "", t)
        if (substr(t, 1, 1) != "@") continue
        t = substr(t, 2)
        if (t ~ /^\[/) continue
        if (match(t, /[)"<>]/)) t = substr(t, 1, RSTART - 1)
        sub(/\]+$/, "", t); sub(/[.,;:!?*\047]+$/, "", t)
        out("I", t)
      }
    }' < "$2"
}

# ukf_beside FILE REF -- sets UKF_TO: REF as a path, seen from FILE.
ukf_beside() {
  case "$2" in
    '~/'*) UKF_TO="${HOME:-}/${2#??}" ;;
    /*) UKF_TO="$2" ;;
    *) UKF_TO="${1%/*}/$2" ;;
  esac
}

# ukf_norm PATH -- sets UKF_NORM: PATH without "." and "..", by its text.
ukf_norm() {
  local IFS=/ part
  local kept=()
  set -f
  for part in $1; do
    case "$part" in
      ''|.) ;;
      ..) [ ${#kept[@]} -eq 0 ] || unset "kept[${#kept[@]}-1]" ;;
      *) kept[${#kept[@]}]="$part" ;;
    esac
  done
  set +f
  UKF_NORM="/${kept[*]}"
}

# ukf_exists PATH -- it is there, or a folder on the way cannot be entered, so
# nobody can tell.
ukf_exists() {
  local d="${1%/*}"
  [ ! -e "$1" ] || return 0
  while [ -n "$d" ] && [ ! -d "$d" ]; do d="${d%/*}"; done
  [ -n "$d" ] && [ ! -x "$d" ]
}

# ukf_decode TEXT -- sets UKF_DECODED: TEXT with every %XX as its byte.
ukf_decode() {
  local rest="$1" c
  UKF_DECODED=""
  while :; do
    case "$rest" in *%*) ;; *) break ;; esac
    UKF_DECODED="$UKF_DECODED${rest%%\%*}"
    rest="${rest#*\%}"
    case "$rest" in
      [0-9A-Fa-f][0-9A-Fa-f]*)
        printf -v c '%b' "\\x${rest:0:2}"
        rest="${rest:2}" ;;
      *) c=% ;;
    esac
    UKF_DECODED="$UKF_DECODED$c"
  done
  UKF_DECODED="$UKF_DECODED$rest"
}

# ukf_dead KIND TOKEN FILE -- TOKEN names a path that does not exist; sets
# UKF_REF to it without a ":line" or "#anchor".
ukf_dead() {
  local kind="$1" t="$2" file="$3" path line='^(.*):[0-9]+(-[0-9]+)?$' scheme='^[A-Za-z][A-Za-z0-9+.-]+:'
  # "%s": a format, not the %XX of a link
  local format='%([G-Zg-z]|[A-Fa-f]([^0-9A-Fa-f]|$))'
  case "$t" in
    *' '*|*$'\t'*|*'<'*|*'>'*|*'*'*|*'?'*|*'{'*|*'}'*|*'$'*|*'|'*|*'…'*|*'://'*) return 1 ;;
    *'['*|*']'*|*'::'*|*YYYY*) return 1 ;;
  esac
  if [[ "$t" =~ $format ]]; then return 1; fi
  t="${t%%#*}"
  while [[ "$t" =~ $line ]]; do t="${BASH_REMATCH[1]}"; done
  [ -n "$t" ] || return 1
  case "$kind" in
    S)
      case "$t" in
        '~/'*|./*|../*|/?*/?*) ;;
        /*) return 1 ;;
        */*) [ -d "$UK_ROOT/${t%%/*}" ] || return 1 ;;
        *) return 1 ;;
      esac ;;
    L)
      case "$t" in //*) return 1 ;; esac
      if [[ "$t" =~ $scheme ]]; then return 1; fi ;;
    I)
      case "$t" in
        '~/'*|./*|../*|/?*/?*) ;;
        /*) return 1 ;;
        *.md|*.mdc|*.txt|*.json|*.yaml|*.yml|*.toml|*.sh) ;;
        */*) [ -e "$UK_ROOT/${t%%/*}" ] || [ -e "${file%/*}/${t%%/*}" ] || return 1 ;;
        *) return 1 ;;
      esac ;;
  esac
  UKF_REF="$t"
  path="$t"
  if [ "$kind" = L ]; then
    # a name can hold "%41" as it stands
    ukf_beside "$file" "$t"
    ukf_exists "$UKF_TO" && return 1
    ukf_exists "$UK_ROOT/$t" && return 1
    ukf_decode "$t"; path="$UKF_DECODED"
  fi
  case "$path" in
    '~/'*) [ -n "${HOME:-}" ] || return 1 ;;
    # "/api/v2" is a URL route: a path only when its first part is here
    /*) path="${path#/}"; [ -e "/${path%%/*}" ] || return 1; path="/$path" ;;
  esac
  ukf_beside "$file" "$path"
  ukf_exists "$UKF_TO" && return 1
  case "$path" in
    '~/'*|/*) return 0 ;;
  esac
  ! ukf_exists "$UK_ROOT/$path"
}

# ukf_imports -- the @imports of what Claude Code loads, UKF_MAX_DEPTH deep.
ukf_imports() {
  local queue=() i j k n rec
  n=${#UKF_PATH[@]}
  for ((i = 0; i < n; i++)); do
    [ -n "${UKF_SEED[i]:-}" ] || continue
    UKF_DEPTH[i]=0
    queue[${#queue[@]}]=$i
  done
  for ((k = 0; k < ${#queue[@]}; k++)); do
    i=${queue[k]}
    [ "${UKF_DEPTH[i]}" -lt "$UKF_MAX_DEPTH" ] || continue
    ukf_split "$(ukf_read refs "${UKF_PATH[i]}")"
    for rec in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
      ukf_fields "$rec"
      [ "$UKF_REC_KIND" = I ] || continue
      ukf_beside "${UKF_PATH[i]}" "$UKF_REC_TOKEN"
      ukf_norm "$UKF_TO"
      [ ! -d "$UKF_NORM" ] || continue
      ukf_add "$UKF_NORM" claude
      j=$UKF_AT
      if [ "$j" -ge 0 ] && [ -z "${UKF_DEPTH[j]:-}" ]; then
        UKF_DEPTH[j]=$((UKF_DEPTH[i] + 1))
        queue[${#queue[@]}]=$j
      fi
    done
  done
}

# ukf_docs -- the documents of sessionStart.docs ("path" or "path — note").
ukf_docs() {
  local doc
  while IFS= read -r doc <&3; do
    doc="${doc%% — *}"
    [ -n "$doc" ] || continue
    case "$doc" in /*) ;; *) doc="$UK_ROOT/$doc" ;; esac
    ukf_norm "$doc"
    ukf_add "$UKF_NORM" "$UK_TOOLS" working
  done 3< <(jq -r '(.sessionStart | objects | .docs | arrays | .[] | strings) // empty' "$UK_CONFIG" 2>/dev/null)
}

# ukf_shared -- the sharedRules of a content project: the opening tells the tool
# to read them.
ukf_shared() {
  local rule
  ukf_split "${MKC_SHARED_RULES:-}"
  for rule in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    case "$rule" in
      '~/'*) [ -n "${HOME:-}" ] || continue; rule="$HOME/${rule#??}" ;;
      /*) ;;
      *) rule="$UK_ROOT/$rule" ;;
    esac
    ukf_norm "$rule"
    ukf_add "$UKF_NORM" "$UK_TOOLS"
  done
}

ukf_collect() {
  local t f
  UKF_TOP="$(mkc_git_top "$UK_DIR")" || UKF_TOP="$UK_ROOT"
  # first: STATE stays working, also when a rule file imports it
  ukf_add "$UK_ROOT/docs/STATE.md" "$UK_TOOLS" working
  for t in $UK_TOOLS; do "ukf_$t"; done
  if [ "$UK_KIND" = code ]; then
    for f in "$UK_ROOT"/.claude/memokit/*.md; do
      # an unmatched pattern stays as text
      case "$f" in */'*.md') [ -e "$f" ] || [ -L "$f" ] || continue ;; esac
      ukf_add "$f" "$UK_TOOLS"
    done
  fi
  ukf_imports
  if [ "$UK_KIND" = code ]; then ukf_docs; else ukf_shared; fi
  for t in $UK_TOOLS; do
    if [ "$UK_KIND" = content ]; then ukf_memokit "$UK_CORE/WORKING-MODEL-CONTENT.md" "$t"
    else
      case "$t" in
        codex|antigravity) ukf_memokit "$UK_CORE/WORKING-MODEL-CODE.md" "$t" ;;
        *) ukf_memokit "${UK_CORE%/*}/WORKING-MODEL.md" "$t" ;;
      esac
    fi
  done
}

# ukf_record PATH -- project when the project's git tracks the file that PATH
# leads to, or when there is no git and that file is inside the project.
ukf_record() {
  local p
  ukf_real "$1"
  p="$UKF_REAL"
  if [ -n "$UKF_GIT" ]; then
    if GIT_OPTIONAL_LOCKS=0 git --literal-pathspecs -C "$UK_ROOT" -c core.fsmonitor=false \
         ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then
      echo project
    else
      echo outside
    fi
  else
    case "$p" in "$UK_ROOT"/*) echo project ;; *) echo outside ;; esac
  fi
}

# ukf_list -- the file and total lines, with a note for a file that is not UTF-8.
ukf_list() {
  local i n t tools p bytes lines total=0
  UKF_GIT=""
  if mkc_git_top "$UK_ROOT" >/dev/null; then UKF_GIT=1; fi
  n=${#UKF_PATH[@]}
  for ((i = 0; i < n; i++)); do
    p="${UKF_PATH[i]}"
    tools=""
    for t in $UK_TOOLS; do
      case " ${UKF_HAS[i]} " in *" $t "*) tools="$tools${tools:+,}$t" ;; esac
    done
    bytes=$(($(wc -c < "$p")))
    lines="$(awk 'END { print NR }' < "$p")"
    total=$((total + bytes))
    uk_line file "${UKF_LEVEL[i]}" "$(ukf_record "$p")" "$tools" "$bytes" "$lines" "$p"
    # shellcheck disable=SC2094 # both sides only read
    jq -Rsj . < "$p" 2>/dev/null | cmp -s - "$p" || ukf_note "$p is not valid UTF-8."
  done
  uk_line total "$n" "$total"
}

ukf_dead_lines() {
  local i n rec
  n=${#UKF_PATH[@]}
  for ((i = 0; i < n; i++)); do
    case "${UKF_LEVEL[i]}" in project|user) ;; *) continue ;; esac
    # not <(...): bash 3.2 keeps a descriptor per one of a loop
    ukf_split "$(ukf_read refs "${UKF_PATH[i]}")"
    for rec in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
      ukf_fields "$rec"
      if ukf_dead "$UKF_REC_KIND" "$UKF_REC_TOKEN" "${UKF_PATH[i]}"; then
        uk_line dead "${UKF_PATH[i]}" "$UKF_REC_LINE" "$UKF_REF"
      fi
    done
  done
}

# ukf_candidates -- "memokit(0|1) index tools line text" of every line that can be a
# repeat, memokit's files last: a pair then starts in a file of the project or
# the user whenever it has one.
ukf_candidates() {
  local i n own
  n=${#UKF_PATH[@]}
  for own in 0 1; do
    for ((i = 0; i < n; i++)); do
      case "$own ${UKF_LEVEL[i]}" in '0 project'|'0 user'|'1 memokit') ;; *) continue ;; esac
      ukf_read lines "${UKF_PATH[i]}" |
        awk -v head="$own"$'\t'"$i"$'\t'"${UKF_HAS[i]}" '{ print head "\t" $0 }'
    done
  done
}

# ukf_repeat_lines -- every line with the first earlier copy that is loaded
# together with it: in the same file, or in one that shares a tool.
ukf_repeat_lines() {
  local a la b lb text
  while IFS=$'\t' read -r a la b lb text <&3; do
    uk_line repeat "${UKF_PATH[a]}:$la" "${UKF_PATH[b]}:$lb" "$text"
  done 3< <(ukf_candidates | awk -F'\t' '
    function together(x, y,   part, k, m) {
      m = split(x, part, " ")
      for (k = 1; k <= m; k++) if (index(" " y " ", " " part[k] " ")) return 1
      return 0
    }
    {
      t = $5; m = n[t]
      for (k = 1; k <= m; k++) {
        if (own[t, k] == 1 && $1 == 1) continue
        if (file[t, k] != $2 && !together(has[t, k], $3)) continue
        print file[t, k] "\t" line[t, k] "\t" $2 "\t" $4 "\t" t
        break
      }
      m++; n[t] = m; own[t, m] = $1; file[t, m] = $2; has[t, m] = $3; line[t, m] = $4
    }' | jq -Rr 'split("\t") | .[4] |= .[0:120] | join("\t")')
}

uk_files() {
  ukf_collect
  ukf_list
  ukf_dead_lines
  ukf_repeat_lines
}
