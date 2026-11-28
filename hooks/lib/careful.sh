#!/usr/bin/env bash
# memokit destructive-command matcher (and approval grants).
# Sourced by guard-destructive.sh, inject-rules.sh and session-start.sh after
# lib/common.sh, never executed. bash 3.2-safe.
#
# Matching is text based: accident prevention, not a sandbox. Commands built
# from variables or hidden inside script files are not seen.
#
# Git/rm/kubectl/helm/docker/ef rules run per segment (split on && || ; |
# and newlines) and are case-sensitive (-D is not -d). SQL and project
# patterns run on the whole text, case-insensitive, because a heredoc body
# spans several lines.
#
# Recursive rm is also exempt inside the current session's temp scratchpad
# and for a whole stale sibling temp entry (lib/temp.sh, mk_temp_rm_safe),
# when the caller ran mk_temp_init (guard-destructive.sh does) and the whole
# command is one simple rm (mk_careful_single_rm), in either session.
#
# A command that writes to one of memokit's state files (the literal names in
# mk_careful_state_name; judged on the write targets mk_bash_write_targets
# extracts, so a name that is only read or used as a pattern is no hit) is
# labelled careful-state, in both sessions, and is never approvable.
#
# Every rule also runs on a flat view (mk_careful_flat) that undoes quoting,
# escaping and grouping, so "rm", r''m, \rm, {rm,-rf,x} or (git reset --hard)
# are seen as the command they run. Views are only ever added: a label found
# in any view stands. Fail closed: a command too long to check in bounded
# time is labelled too-large, a flat view that cannot be built unparsed.
#
# Exception to "views are only ever added" (0.11.0): for a command built from
# a small syntax set whose every segment starts with a text tool
# (MK_CF_TEXT_TOOLS: grep, echo, cat, jq, python3, ...), only the
# recursive-delete rules (rm-recursive, including find, and the rm-segment
# too-large) read a masked view instead (mk_careful_mask: quoted strings that
# hold a blank, and the body of a quoted-delimiter heredoc, are data). Every
# other builtin rule (SQL, git, ef, kubectl, helm, docker) reads the raw views.
# The accepted false positive "rm -rf" inside quotes therefore remains for
# every other tool (git commit -m "rm -rf x", sed, awk, rg, sort, ...), for a
# $( ) or backquote anywhere, and for every shape the masker declines. python
# and python3: only a heredoc body is data; the accepted gap is what the
# recursive-delete rule would have seen there (os.system("rm ...")). State
# files, project patterns, the temp exemption and the approval code always
# read the raw text.

MK_CF_SAFE_RM="node_modules bin obj dist build .next coverage TestResults __pycache__ .pytest_cache"
# Longer commands (in characters), or more distinct rm segments, are not
# matched but labelled too-large: the check stays well inside the hook
# timeout, which would let the command run unchecked.
MK_CF_MAX_CHARS=65536
MK_CF_MAX_RM_SEGS=1000
# Unique prefixes of long options, which git and GNU rm accept as the option:
# --fo .. --force, --ha .. --hard.
MK_CF_FORCE='--fo(r(ce?)?)?'
MK_CF_HARD='--ha(rd?)?'
# Set (as locals) only by _mk_cf_labels; see _mk_cf_rm.
_MK_CF_TEMP_OK=0

# Label greps run byte-wise (LC_ALL=C): GNU grep -i in a UTF-8
# locale is quadratic on one long line (2.7 s at 64 KiB on a CI runner, 3 ms
# byte-wise). Byte-wise matching alone would lose what a UTF-8 locale folded
# or counted as a blank, so a text that holds one of the sequences below is
# also matched in a folded copy (_mk_cf_fold); a hit on EITHER the raw or the
# folded text counts, so folding never removes a label (glibc's [[:space:]]
# lacks U+00A0, U+2007 and U+202F: folding them to a blank splits a word, the
# raw text still sees it whole). Folded: the long s U+017F to s, the Kelvin
# sign U+212A to k, sharp s U+00DF and U+1E9E to ss, the ligatures U+FB00
# to U+FB06 to ff fi fl ffi ffl st st, and the Unicode spaces U+00A0
# U+1680 U+2000-200A U+2028 U+2029 U+202F U+205F U+3000 to a blank
# ([[:space:]] matches them in UTF-8 on macOS, in part on glibc). Not folded,
# on purpose: Turkish dotless i and dotted I (U+0131, U+0130): the dotless i
# is everyday text (git commit -m "yapildi" with the dotless i). grep comes
# from PATH.
_mk_cf_b=$'\x80\x81\x82\x83\x84\x85\x86\x87\x88\x89\x8a\xa8\xa9\xaf'
_mk_cf_foldsed="s/"$'\xc5\xbf'"/s/g;s/"$'\xe2\x84\xaa'"/k/g;s/("$'\xc3\x9f|\xe1\xba\x9e'")/ss/g;s/"$'\xef\xac\x80'"/ff/g;s/"$'\xef\xac\x81'"/fi/g;s/"$'\xef\xac\x82'"/fl/g;s/"$'\xef\xac\x83'"/ffi/g;s/"$'\xef\xac\x84'"/ffl/g;s/("$'\xef\xac\x85|\xef\xac\x86'")/st/g;s/("$'\xc2\xa0|\xe1\x9a\x80|\xe2\x80'"[$_mk_cf_b]|"$'\xe2\x81\x9f|\xe3\x80\x80'")/ /g"
_MK_CF_FK=""; _MK_CF_FV=""; _MK_CF_FCHG=0
# _mk_cf_fold TEXT -- sets _MK_CF_FOLDED to TEXT with those sequences folded
# and _MK_CF_FCHG to 1 when it holds one (0: _MK_CF_FOLDED is TEXT).
# A bash pattern test finds them first, so the usual command costs no process;
# a text that holds one runs one sed per distinct text (the last result is
# remembered). A sed that fails or prints nothing for a non-empty text
# returns 1: the caller fails closed (a label).
_mk_cf_fold() {
  local LC_ALL=C
  _MK_CF_FOLDED="$1"; _MK_CF_FCHG=0
  case "$1" in
    *$'\xc5\xbf'*|*$'\xe2\x84\xaa'*|*$'\xc2\xa0'*|*$'\xe1\x9a\x80'*|*$'\xe2\x81\x9f'*|*$'\xe3\x80\x80'*|*$'\xc3\x9f'*|*$'\xe1\xba\x9e'*) ;;
    *$'\xe2\x80'["$_mk_cf_b"]*) ;;
    *$'\xef\xac'[$'\x80\x81\x82\x83\x84\x85\x86']*) ;;
    *) return 0 ;;
  esac
  _MK_CF_FCHG=1
  if [ "$1" = "$_MK_CF_FK" ]; then _MK_CF_FOLDED="$_MK_CF_FV"; return 0; fi
  _MK_CF_FOLDED="$(printf '%s' "$1" 2>/dev/null | LC_ALL=C sed -E "$_mk_cf_foldsed" 2>/dev/null)" || return 1
  [ -n "$_MK_CF_FOLDED" ] || return 1
  _MK_CF_FK="$1"; _MK_CF_FV="$_MK_CF_FOLDED"
}

# _mk_cf_has ERE TEXT [i] -- ERE test (case-insensitive with "i"), quiet, on
# TEXT and, when it holds a foldable sequence, on its folded copy too (one
# grep over both, newline-joined: the EREs match inside a line, never across
# one). Fail closed: a grep or fold error counts as a match.
_mk_cf_has() {
  local rc=0 txt="$2" nl='
'
  _mk_cf_fold "$2" || return 0
  [ "$_MK_CF_FCHG" = 1 ] && txt="$2$nl$_MK_CF_FOLDED"
  # grep -q may stop reading at its first match; with SIGPIPE ignored (as in
  # CI runners) printf then reports a write error: not a failure, keep quiet.
  printf '%s' "$txt" 2>/dev/null | LC_ALL=C grep -Eq"${3:-}" -- "$1" 2>/dev/null || rc=$?
  [ "$rc" -ne 1 ]
}

# _mk_cf_empty IN OUT -- true when a stage turned IN into an empty OUT that
# IN does not explain (IN holds more than blanks, quotes, backslashes, ; | &).
_mk_cf_empty() {
  [ -z "$2" ] || return 1
  case "$1" in *[!\\\"\'\;\|\&[:space:]]*) return 0 ;; esac
  return 1
}

# _mk_cf_cmdre WORD SUB-ERE -- ERE: WORD is a command (not part of a longer
# word) and SUB appears later in the segment as a whole word.
_mk_cf_cmdre() {
  printf '%s' "(^|[^[:alnum:]_.-])$1([[:space:]]+[^[:space:]]+)*[[:space:]]+($2)([[:space:]]|\$)"
}

# _mk_cf_rule SEGMENTS ERE... -- true when ONE segment (line) matches every
# ERE; an ERE starting with "!" must NOT match. One grep per ERE over all
# segments, so the fork count does not depend on the number of segments.
_mk_cf_rule() {
  local cur="$1" re rc
  shift
  for re in "$@"; do
    rc=0
    case "$re" in
      '!'*) cur="$(printf '%s\n' "$cur" 2>/dev/null | grep -Ev -- "${re#!}" 2>/dev/null)" || rc=$? ;;
      *) cur="$(printf '%s\n' "$cur" 2>/dev/null | grep -E -- "$re" 2>/dev/null)" || rc=$? ;;
    esac
    # grep exits 1 for "no line"; more is an error: fail closed, a match.
    [ "$rc" -gt 1 ] && return 0
  done
  [ -n "$cur" ]
}

# _mk_cf_rm SEGMENT -- recursive rm with at least one target outside the
# build-artifact safelist (and, see mk_careful_labels, the temp exemption),
# or with no target at all. Parsing starts after the FIRST token that is the
# rm command (rm, /bin/rm; not "git rm").
_mk_cf_rm() {
  local t u base prev="" started=0 skip=0 recursive=0 targets=0 unsafe=0 _f
  # Byte-wise (also for mk_temp_rm_safe, which runs in a subshell from here):
  # in a UTF-8 locale bash 3.2 runs pattern ops such as ${t%x} on a long
  # token in super-linear time (a 60 KB target took seconds).
  local LC_ALL=C
  local re_gitrm='git[[:space:]]+rm[[:space:]]'
  local re_rmr='(^|[^[:alnum:]_.-])rm[[:space:]]+(-[^[:space:]]*[rR]|--recursive)'
  case $- in *f*) _f=1 ;; *) _f=0 ;; esac
  set -f
  # shellcheck disable=SC2086  # word splitting is intended; globbing is off (set -f)
  for t in $1; do
    if [ "$started" -eq 0 ]; then
      u="$t"
      # Kept for the raw view, which must label what 0.5.1 labelled.
      while :; do
        case "$u" in
          [\(\`\"\'\\\$\{]*) u="${u#?}" ;;
          *) break ;;
        esac
      done
      case "$u" in
        rm|*/rm) [ "$prev" = git ] || started=1 ;;
      esac
      prev="$t"
      continue
    fi
    # A redirection operand is not an rm target.
    if [ "$skip" -eq 1 ]; then
      skip=0
      continue
    fi
    case "$t" in
      \"*|\'*) ;;
      '>'|'>>'|[0-9]'>'|[0-9]'>>'|'&>'|'&>>'|'<') skip=1; continue ;;
      [0-9]\>*|[0-9]\<*|\>*|\<*|\&\>*) continue ;;
    esac
    t="${t#\"}"; t="${t#\'}"; t="${t%\)}"; t="${t%\`}"; t="${t%\"}"; t="${t%\'}"
    case "$t" in
      '') continue ;;
      --r*) if [[ --recursive == "$t"* ]]; then recursive=1; fi; continue ;;
      --*) continue ;;
      -*[rR]*) recursive=1; continue ;;
      -*) continue ;;
    esac
    targets=$((targets + 1))
    # Last component, from the last 256 bytes only: ${x##*/} is quadratic in
    # the length even byte-wise, and a longer component is never a safelist
    # name anyway.
    base="${t%/}"
    [ "${#base}" -le 256 ] || base="${base:${#base}-256}"
    base="${base##*/}"
    case " $MK_CF_SAFE_RM " in
      *" $base "*) ;;
      *)
        # Temp exemption (lib/temp.sh): only when _mk_cf_labels allowed it
        # (_MK_CF_TEMP_OK, local there) and mk_temp_init found this session's
        # temp tree. Subshell: its entry listing needs globbing, which is
        # off here. Once unsafe, no more subshells: the verdict cannot change.
        if [ "$unsafe" -eq 0 ] && [ "${_MK_CF_TEMP_OK:-0}" = 1 ] && [ -n "${MK_TEMP_PROJECT_DIR:-}" ] &&
           ( set +f; mk_temp_rm_safe "$t" ); then :
        else unsafe=1; fi ;;
    esac
  done
  [ "$_f" = 1 ] || set +f
  # Fail closed: a recursive rm we could not tokenize as a command still counts.
  if [ "$started" -eq 0 ]; then
    [[ $1 =~ $re_gitrm ]] && return 1
    [[ $1 =~ $re_rmr ]] && return 0
    return 1
  fi
  [ "$recursive" -eq 1 ] && { [ "$unsafe" -eq 1 ] || [ "$targets" -eq 0 ]; }
}

# mk_careful_join CMD -- join backslash-newline continuation lines the way bash
# does: a line whose trailing run of backslashes has ODD length continues onto
# the next line (that one backslash and the newline are deleted, nothing is
# inserted, so `kub\<nl>ectl` becomes `kubectl`). An EVEN run is literal
# backslashes and the next line is a separate command. The buffer always ends
# in an even run, so only the current line needs matching (linear time).
# It does not parse comments, single quotes or quoted heredocs, where bash does
# not continue; mk_careful_labels also matches the stripped-raw text for those.
# Used for matching only; approval codes stay on the raw command text.
mk_careful_join() {
  printf '%s\n' "$1" 2>/dev/null | awk 'match($0, /\\+$/) && RLENGTH % 2 == 1 { buf = buf substr($0, 1, length($0) - 1); next } { print buf $0; buf = "" } END { if (buf != "") print buf }'
}

# mk_careful_strip CMD -- like mk_careful_join, except a continuation is NOT
# joined where bash might not continue: a line containing # or ' (comment or
# single quote), or any line once << has been seen (heredoc). The backslash is
# still removed there and the next line stays separate. Matched in union with
# the joined text so such lines are never hidden.
mk_careful_strip() {
  printf '%s\n' "$1" 2>/dev/null | awk '/<</ { hd = 1 } match($0, /\\+$/) && RLENGTH % 2 == 1 { $0 = substr($0, 1, length($0) - 1); if (!hd && $0 !~ /[#'"'"']/) { buf = buf $0; next } } { print buf $0; buf = "" } END { if (buf != "") print buf }'
}

# MK_CF_FOLD -- the sed expressions that lower-case a tool name written as a
# whole word in any letter case (mk_careful_flat), two per name: the first
# pass folds every spelling; the second (an alternation: the first upper-case
# letter at position 1, 2, ...) folds a spelling that still has an upper-case
# letter, i.e. a word the first pass skipped because the match before it
# consumed its left boundary. Built once when the library is sourced (no fork).
_mk_cf_fold_build() {
  local l='(^|[^[:alnum:]_.$-])' r='([^[:alnum:]_./-]|$)' pair lo up n i j cls alt pre
  MK_CF_FOLD=()
  for pair in rm:RM git:GIT kubectl:KUBECTL helm:HELM docker:DOCKER dotnet:DOTNET ssh:SSH scp:SCP sftp:SFTP rsync:RSYNC gh:GH find:FIND; do
    lo="${pair%%:*}" up="${pair#*:}"; n=${#lo} cls='' alt='' i=0
    while [ "$i" -lt "$n" ]; do
      cls="${cls}[${up:i:1}${lo:i:1}]"
      pre="${lo:0:i}${up:i:1}" j=$((i + 1))
      while [ "$j" -lt "$n" ]; do pre="${pre}[${up:j:1}${lo:j:1}]" j=$((j + 1)); done
      alt="$alt${alt:+|}$pre" i=$((i + 1))
    done
    MK_CF_FOLD+=(-e "s/$l$cls$r/\\1$lo\\2/g" -e "s/$l($alt)$r/\\1$lo\\3/g")
  done
}
_mk_cf_fold_build

# mk_careful_flat TEXT -- the flat view, in one linear sed pass (no parser).
# The expressions, in order, with an example each:
#   quotes, backslashes deleted     r""m 'rm' \rm      -> rm rm rm
#   ${ -> $                         "${RM}" -rf x       -> $RM} -rf x
#   :- -> blank                     ${GIT:-git} push    -> $GIT git} push
#   commas on a line with {         {rm,-rf,x}          -> {rm -rf x}
#   ( ) { } ` -> blank              (git reset --hard)  -> " git reset --hard "
#   .exe dropped from a word        kubectl.exe delete  -> kubectl delete
#   rm git kubectl helm docker      RM -rf x, Git push  -> rm -rf x, git push
#     dotnet ssh scp sftp rsync gh  (not after $: $GIT stays a variable)
#     in any case -> lower
#     Only a whole word: the byte before is the line start or not a
#     letter, digit, _ . $ -; the byte after is the line end or not a
#     letter, digit, _ . - / (MK_CF_FOLD). So /bin/RM, x;RM, RM>f, RM|x
#     fold; GitHub/, RMDIR, Helmet, /x/Git/y, Docker-images, Find.txt keep
#     their spelling (a path keeps its letter case). Matching the byte
#     after consumes it, so a g pass skips a word that directly follows a
#     folded one (RM;RM); a second pass that matches only a spelling with
#     an upper-case letter folds those: a word it skipped in the first
#     pass sits between two words that pass matched, so the second pass
#     never consumes its boundary (rm RM;RM, RM RM RM -> all lower).
#   $IFS / ${IFS}           rm${IFS}-rf${IFS}x  -> rm -rf x (a blank)
#   ; | -> blank-padded             x;git push -f|cat   -> x ; git push -f | cat
#   blank before < > after a word   rm>/dev/null -rf x  -> rm >/dev/null -rf x
#     (not after a digit, & < >:    2>&1 2>/dev/null &>f stay whole)
#   blank before a glued &          git push -f&        -> git push -f &
#   blank after that &              true &git push -f   -> true & git push -f
# Quoted prose is flattened too: those false positives are accepted
# (README). A per-call sentinel line proves sed read to the end; exit 1
# otherwise, and when MK_CF_FOLD is missing or empty.
mk_careful_flat() {
  local out nl='
' tok="mk-sentinel-$$-$RANDOM-$RANDOM"
  [ -n "${MK_CF_FOLD[0]+x}" ] || return 1 # no fold expressions: fail closed
  out="$(printf '%s\n%s\n' "$1" "$tok" 2>/dev/null | LC_ALL=C sed -E -e 's/["'\''\\]//g' -e 's/\$\{/$/g' -e 's/[$]IFS\}/ /g' -e 's/[$]IFS([^[:alnum:]_]|$)/ \1/g' -e 's/[$]IFS([^[:alnum:]_]|$)/ \1/g' -e 's/:-/ /g' \
    -e '/[{]/s/,/ /g' -e 's/[`(){}]/ /g' -e 's/\.[Ee][Xx][Ee]([^[:alnum:]_.-]|$)/\1/g' \
    "${MK_CF_FOLD[@]}" \
    -e 's/[;|]/ & /g' -e 's/([^0-9&<> ])([<>])/\1 \2/g' \
    -e 's/([^&<> ])&/\1 \&/g' -e 's/ &([^&>])/ \& \1/g')" || return 1
  case "$out" in *"$nl$tok") printf '%s' "${out%"$nl$tok"}" ;; *) return 1 ;; esac
}

# mk_careful_glue_counts RAW FLAT -- prints "G F": G counts the raw spellings
# that mk_careful_flat splits into a cwd word and a /x word (${PWD}/x,
# ${OLDPWD}"/x, ${HOME}/x, $(pwd)/x, `pwd -P`/x: braces, parentheses and backquotes
# become blanks), F the flat pairs (PWD /x, pwd /x). Every raw spelling
# becomes one flat pair (careful-flat.bats pins this), so F > G means a pair
# the raw command did not glue. $PWD/x, $PWD"/x and ~+/x stay one flat word.
# One awk; an awk that fails prints nothing.
MK_CF_GLUE_RAW='[{]((OLD)?PWD|HOME)[}]["'\'']*/|pwd( +-[PL])? *[)`]["'\'']*/'
MK_CF_GLUE_FLAT='(PWD|HOME)[[:blank:]]+/|pwd( +-[PL])?[[:blank:]]+/'
mk_careful_glue_counts() {
  MK_CF_R="$1" MK_CF_F="$2" MK_CF_GR="$MK_CF_GLUE_RAW" MK_CF_GF="$MK_CF_GLUE_FLAT" LC_ALL=C awk 'BEGIN {
    r = ENVIRON["MK_CF_R"]; f = ENVIRON["MK_CF_F"]
    g = gsub(ENVIRON["MK_CF_GR"], "", r); p = gsub(ENVIRON["MK_CF_GF"], "", f)
    print g " " p }' 2>/dev/null
}

# mk_careful_segments CMD -- one shell segment per line. Quotes are not
# parsed: a separator inside quotes makes an extra split. That is harmless for
# the rules that look for something in a segment (the pieces still hold the
# words), but it can fake a segment START: no rule may depend on a segment's
# first word.
mk_careful_segments() {
  printf '%s\n' "$1" 2>/dev/null | awk '{ gsub(/&&|\|\||;|\|/, "\n"); gsub(/[[:space:]]&[[:space:]]/, "\n"); print }'
}

# _mk_cf_find SEGS -- 0 when a segment is an UNFILTERED find that deletes
# (-delete, or -exec/-execdir/-ok/-okdir running rm, unlink, rmdir, shred,
# find or mv anywhere before the terminating ; or +: a mv moves the start dir
# away) from a start dir that is . or ..
# (any chain of them), a $PWD or $HOME word, ~, / or an absolute path (none
# given means .). The expression is walked in order: a filter (-name, -type,
# -prune ...) counts only BEFORE the delete in the same branch (reset at -o,
# -or and ,), not after ! or -not; parentheses are transparent. One awk over
# the segments.
_mk_cf_find() {
  # shellcheck disable=SC2016  # awk program, not an expansion
  printf '%s\n' "$1" 2>/dev/null | LC_ALL=C awk '
    function rooted(w) {
      if (w ~ /^(\.|\.\/|\.\.|\.\.\/|(\.\.\/)+\.\.\/?)$/) return 1
      if (w ~ /^(\$PWD|\$\{PWD\}|\$OLDPWD|\$\{OLDPWD\}|\$HOME|\$\{HOME\}|~\+|~-|~)(\/\.\.)*\/?$/) return 1
      return (w ~ /^\//)
    }
    { n = split($0, f, /[ \t]+/); i = 1
      while (i <= n) {
        w = f[i]
        if (w == "" || w ~ /^[({!]$/ || w ~ /=/ || w ~ /^-/ ||
            w ~ /^(sudo|command|nohup|time|env|exec|builtin|eval|xargs|if|elif|while|until|then|do|else|coproc)$/) { i++; continue }
        # function NAME, NAME() and a case arm prefix (PATTERN) lead a body
        if (w == "function") { i += 2; continue }
        if (w ~ /^[A-Za-z_][A-Za-z0-9_.-]*\(\)[{]?$/ || w ~ /^[^ ]*\)$/) { i++; continue }
        if (w == "case") { while (i <= n && f[i] !~ /\)$/) i++; i++; continue }
        break
      }
      if (i > n || tolower(f[i]) !~ /(^|\/)find$/) next
      i++; rt = 0; any = 0; inx = 0; hit = 0; flt = 0; ex = 0; pr = ""; dep = 0; ng = 0
      for (; i <= n; i++) {
        w = f[i]; if (w == "") continue
        if (!inx) {
          if (w ~ /^-[HLP]$|^-[DO]/) continue
          if (w ~ /^-/ || w ~ /^\\?[(!]/ || w == "MKFLP") inx = 1
          else { any = 1; if (rooted(w)) rt = 1; continue }
        }
        if (ex) {
          if (w ~ /^(\\?;|\\|\+|MKFSEMI)$/) ex = 0
          else if (!flt && (w == "-delete" || tolower(w) ~ /(^|\/)(rm|unlink|rmdir|shred|find|mv)$/)) hit = 1
          pr = w; continue
        }
        if (w ~ /^-(exec|execdir|ok|okdir)$/) ex = 1
        else if (w ~ /^(-o|-or|,)$/) flt = 0
        else if (w ~ /^(MKFLP|\\?\()$/) { dep++; if (pr ~ /^(!|-not|\\!)$/ && !ng) ng = dep }
        else if (w ~ /^(MKFRP|\\?\))$/) { if (ng == dep) ng = 0; if (dep > 0) dep-- }
        else if (w == "-delete") { if (!flt) hit = 1 }
        else if (w ~ /^-(name|iname|path|ipath|wholename|iwholename|regex|iregex|newer.*|type|mtime|mmin|atime|amin|ctime|cmin|size|user|group|perm|prune|empty|links)$/ && pr !~ /^(!|-not|\\!)$/ && !ng) flt = 1
        pr = w
      }
      if (!any) rt = 1
      if (rt && hit) found = 1 }
    END { exit(found ? 0 : 1) }'
}

# _mk_cf_segs VIEW TOK -- sets _MK_CF_SEGS to the segments of VIEW that name a
# tool a segment rule can match. Per-call sentinel lines (first line through
# the splitter, END line from the filter) prove each awk read the input; no
# constant output fakes them. A failing stage prints unparsed and falls back
# to the unprocessed text.
_mk_cf_segs() {
  local all nl='
'
  all="$(mk_careful_segments "$2$nl$1")"
  case "$all" in
    "$2") all="" ;;
    "$2$nl"*) all="${all#"$2$nl"}" ;;
    *) printf 'unparsed\n'; all="$1" ;;
  esac
  # Only segments naming a tool can match a segment rule; drop the rest and
  # duplicates once, not per rule.
  _MK_CF_SEGS="$(printf '%s\n' "$all" 2>/dev/null | awk -v s="$2" '/git|rm|kubectl|helm|docker|dotnet|[Ff][Ii][Nn][Dd]/ && !seen[$0]++ { print } END { print s }')"
  case "$_MK_CF_SEGS" in
    "$2") _MK_CF_SEGS="" ;;
    *"$nl$2") _MK_CF_SEGS="${_MK_CF_SEGS%"$nl$2"}" ;;
    *) printf 'unparsed\n'; _MK_CF_SEGS="$1" ;;
  esac
}

# _mk_cf_rm_labels VIEW SEGS TOK -- the recursive-delete labels (rm-recursive,
# and too-large from the rm segment count) of VIEW, whose segments are SEGS.
# This is the only builtin part that may read the masked view (0.11.0).
_mk_cf_rm_labels() {
  local rmsegs seg n fs m fa rc=0 nl='
'
  # rm: one grep pre-selects segments and the (fork-free) token parser runs,
  # at most MK_CF_MAX_RM_SEGS times (bounded time; fail closed past that).
  rmsegs="$(printf '%s\n' "$2" 2>/dev/null | grep -E '(^|[^[:alnum:]_.-])rm[[:space:]]' 2>/dev/null)" || rc=$?
  if [ "$rc" -gt 1 ]; then printf 'unparsed\n'; rmsegs="$2"; fi
  n=0
  while IFS= read -r seg; do
    [ -z "$seg" ] && continue
    n=$((n + 1))
    if [ "$n" -gt "$MK_CF_MAX_RM_SEGS" ]; then printf 'too-large\n'; break; fi
    if _mk_cf_rm "$seg"; then printf 'rm-recursive\n'; break; fi
  done <<EOF
$rmsegs
EOF
  fs="$2"
  case "$1" in
    *[Ff][Ii][Nn][Dd]*)
      # The escaped or quoted ; ( ) of a find expression become tokens
      # (MKFSEMI, MKFLP, MKFRP) before the split.
      # shellcheck disable=SC2016  # sed programs, not expansions
      if m="$(printf '%s' "$1" 2>/dev/null | LC_ALL=C sed -E -e 's/\\;/ MKFSEMI /g' -e 's/\\[(]/ MKFLP /g' -e 's/\\[)]/ MKFRP /g' \
          -e 's/[$]?'\''[;]'\''/ MKFSEMI /g' -e 's/[$]?'\''[(]'\''/ MKFLP /g' -e 's/[$]?'\''[)]'\''/ MKFRP /g' \
          -e 's/"[;]"/ MKFSEMI /g' -e 's/"[(]"/ MKFLP /g' -e 's/"[)]"/ MKFRP /g')" &&
         fa="$(mk_careful_segments "$3$nl$m")"; then
        case "$fa" in "$3$nl"*) fs="$fs$nl${fa#"$3$nl"}" ;; esac
      fi ;;
  esac
  if _mk_cf_find "$fs"; then printf 'rm-recursive\n'; fi
}

# mk_careful_builtin CMD [MASKED] -- builtin labels the command matches, one
# per line (careful-state is checked by mk_careful_labels). A failing stage
# prints unparsed and falls back to the unprocessed text, so no rule is
# skipped. Only the recursive-delete rules (rm-recursive, too-large) read
# MASKED (the masked view of CMD, see mk_careful_mask) when it is given; every
# other rule (SQL, git, kubectl, helm, docker, EF) reads CMD.
mk_careful_builtin() {
  local segs flat nl='
' tok="mk-sentinel-$$-$RANDOM-$RANDOM" _MK_CF_SEGS
  if ! flat="$(printf '%s' "$1" 2>/dev/null | tr '\n' ' ')" || _mk_cf_empty "$1" "$flat"; then printf 'unparsed\n'; flat="$1"; fi
  if { _mk_cf_has '(^|[^[:alnum:]_])(psql|pgcli|mysql|mariadb|sqlite3|sqlcmd)([^[:alnum:]_./-]|$)' "$1" i &&
       _mk_cf_has '(^|[^[:alnum:]_])(drop[[:space:]]+(table|database|schema)|truncate|delete[[:space:]]+from)([^[:alnum:]_]|$)' "$1$nl$flat" i; } ||
     _mk_cf_has '(^|[^[:alnum:]_.-])(dropdb|mysqladmin([[:space:]]+[^[:space:]]+)*[[:space:]]+drop)([[:space:]]|$)' "$1" i; then
    printf 'sql-destructive\n'
  fi
  _mk_cf_segs "$1" "$tok"
  segs="$_MK_CF_SEGS"
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git push)" \
       "[[:space:]](-f|$MK_CF_FORCE|-[a-zA-Z]*f[a-zA-Z]*|\\+[^[:space:]]+)([[:space:]]|\$)"; then
    printf 'git-force-push\n'
  fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git reset)" "[[:space:]]$MK_CF_HARD([[:space:]]|\$)"; then
    printf 'git-reset-hard\n'
  fi
  # No dry-run exemption: "-n" may be an option argument (git clean -f -e -n).
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git clean)" \
       "[[:space:]]($MK_CF_FORCE|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|\$)"; then
    printf 'git-clean\n'
  fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git branch)" '[[:space:]]-[a-zA-Z]*D[a-zA-Z]*([[:space:]]|$)' ||
     _mk_cf_rule "$segs" "$(_mk_cf_cmdre git branch)" '[[:space:]](-d|--delete)([[:space:]]|$)' \
       '[[:space:]](-f|--force)([[:space:]]|$)' ||
     _mk_cf_rule "$segs" "$(_mk_cf_cmdre git branch)" \
       '[[:space:]]-[a-zA-Z]*(d[a-zA-Z]*f|f[a-zA-Z]*d)[a-zA-Z]*([[:space:]]|$)'; then
    printf 'git-branch-delete\n'
  fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git worktree)" '[[:space:]]remove([[:space:]]|$)' \
       "[[:space:]]($MK_CF_FORCE|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|\$)"; then
    printf 'git-worktree-force\n'
  fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre git 'checkout|restore')" '[[:space:]]\.([[:space:]]|$)' \
       '![[:space:]](--staged|-S)([[:space:]]|$)' ||
     _mk_cf_rule "$segs" "$(_mk_cf_cmdre git 'checkout|restore')" '[[:space:]]\.([[:space:]]|$)' \
       '[[:space:]](--staged|-S)([[:space:]]|$)' '[[:space:]](--worktree|-W)([[:space:]]|$)'; then
    printf 'git-discard-all\n'
  fi
  if [ -n "${2:-}" ] && [ "$2" != "$1" ]; then
    _mk_cf_segs "$2" "$tok"
    _mk_cf_rm_labels "$2" "$_MK_CF_SEGS" "$tok"
  else
    _mk_cf_rm_labels "$1" "$segs" "$tok"
  fi
  if _mk_cf_rule "$segs" '(^|[^[:alnum:]_.-])dotnet[[:space:]]+ef[[:space:]]+database[[:space:]]+drop([[:space:]]|$)'; then
    printf 'ef-database-drop\n'
  fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre kubectl delete)"; then printf 'kubectl-delete\n'; fi
  if _mk_cf_rule "$segs" "$(_mk_cf_cmdre helm 'uninstall|delete|del|un')"; then printf 'helm-uninstall\n'; fi
  if _mk_cf_rule "$segs" '(^|[^[:alnum:]_.-])docker([[:space:]]+[^[:space:]]+)*[[:space:]]+(system[[:space:]]+prune|volume[[:space:]]+(prune|rm|remove))([[:space:]]|$)'; then
    printf 'docker-prune\n'
  fi
}

# _mk_cf_pattern I FIELD -- field of the I-th project pattern (jq -r adds the newline).
_mk_cf_pattern() { printf '%s' "$MK_CAREFUL_PATTERNS_JSON" 2>/dev/null | jq -r ".[$1].$2" 2>/dev/null; }

# mk_careful_project CMD -- labels of matching project patterns. A regex
# grep -E rejects makes grep exit 2, i.e. no match: only that pattern is off
# (session start names it). A failing jq prints unparsed instead.
mk_careful_project() {
  local n i re lab
  n="$(printf '%s' "$MK_CAREFUL_PATTERNS_JSON" 2>/dev/null | jq 'length' 2>/dev/null)" || { printf 'unparsed\n'; return 0; }
  i=0
  while [ "$i" -lt "${n:-0}" ]; do
    re="$(_mk_cf_pattern "$i" match)" || { printf 'unparsed\n'; return 0; }
    if printf '%s' "$1" 2>/dev/null | grep -Eiq -- "$re" 2>/dev/null; then
      lab="$(_mk_cf_pattern "$i" label)" || lab=unparsed
      printf '%s\n' "${lab:-unparsed}"
    fi
    i=$((i + 1))
  done
}

# mk_careful_single_rm CMD -- 0 only when CMD, after joining backslash-newline
# continuations, is exactly ONE simple rm invocation: "rm" (or /bin/rm,
# /usr/bin/rm) as the first word, then options, then targets that are bare
# words or wrapped whole in one pair of quotes. No other command, separator,
# grouping, substitution, redirection, expansion ($ ` ~ { }), escape,
# comment, assignment or wrapper (env, sudo, xargs, ...). Fail closed: any
# shape it does not recognise is "not single". This is the caller guarantee
# mk_temp_rm_safe needs: it judges the filesystem at check time only, so no
# other command in the same Bash call may create, remove or swap a path first.
mk_careful_single_rm() {
  local c="$1" nl t first=1 targets=0 dd=0 inner _f rc=0
  nl='
'
  # Fail closed and fast: a simple rm is short (each target may cost a
  # subshell in _mk_cf_rm), and ${c//...} below is quadratic in the number of
  # continuations on bash 3.2.
  [ "${#c}" -le 4096 ] || return 1
  case "$c" in *"\\$nl"*) [ "${#c}" -le 1024 ] || return 1 ;; esac
  # A continuation inside single quotes stays literal in bash, while the join
  # below would remove it: refuse that combination.
  case "$c" in *"\\$nl"*) case "$c" in *\'*) return 1 ;; esac ;; esac
  c="${c//\\$nl/}"
  while :; do case "$c" in *"$nl") c="${c%"$nl"}" ;; *) break ;; esac; done
  # Whitelist, spelled out (ranges are locale-dependent in bash patterns):
  # the target characters lib/temp.sh accepts, plus blank, tab and quotes.
  # Excluded among others: newline ; & | < > ( ) { } $ ` \ # ~ ^ = !
  # The executing shell may be zsh with the user's setopts, so this is judged
  # against zsh syntax under any option: ^ # ~ <a-b> ( ) **/ (EXTENDED_GLOB,
  # GLOB_STAR_SHORT), = (EQUALS: a word "=cmd" becomes the path of cmd;
  # MAGIC_EQUAL_SUBST: "x==cmd" becomes "x=/path/of/cmd") and ! (history
  # expansion in an interactive shell, bash or zsh) must all stay excluded
  # (no "/" may follow the scratchpad name, and lib/temp.sh rejects "**"
  # there). The rest stays inert under every option: @ + need "(" (KSH_GLOB),
  # "," needs "{", ":" modifiers need "$", "(" or "!", "%" is no word
  # expansion, and * ? only match within the scratchpad.
  case "$c" in
    *[!]ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/@+,:%*?[\"\'\ \	-]*) return 1 ;;
  esac
  case $- in *f*) _f=1 ;; *) _f=0 ;; esac
  set -f
  # shellcheck disable=SC2086  # word splitting is intended; globbing is off (set -f)
  for t in $c; do
    if [ "$first" -eq 1 ]; then
      first=0
      case "$t" in rm|/bin/rm|/usr/bin/rm) continue ;; *) rc=1; break ;; esac
    fi
    case "$t" in
      -*)
        # Options only before the first target and before "--": BSD rm takes
        # a later "-x" as a file name, which _mk_cf_rm would skip as an option.
        if [ "$targets" -ne 0 ] || [ "$dd" -ne 0 ]; then rc=1; break; fi
        case "$t" in
          --) dd=1; continue ;;
          --recursive|--force|--verbose|--dir|--one-file-system) continue ;;
          --*|-) rc=1; break ;;
          *[!dfiIPRrvWx-]*|-*-*) rc=1; break ;;
        esac
        continue ;;
    esac
    case "$t" in
      \"*\") inner="${t#\"}"; inner="${inner%\"}" ;;
      \'*\') inner="${t#\'}"; inner="${inner%\'}" ;;
      *) inner="$t" ;;
    esac
    case "$inner" in ''|-*|*[\"\']*) rc=1; break ;; esac
    targets=$((targets + 1))
  done
  [ "$_f" = 1 ] || set +f
  [ "$rc" -eq 0 ] && [ "$first" -eq 0 ] && [ "$targets" -gt 0 ]
}

# The masked view (0.11.0): quoted text is data, not a command. For a command
# that is built only from a small syntax set and whose every segment starts
# with a tool of MK_CF_TEXT_TOOLS, mk_careful_mask replaces each quoted string
# that holds a blank by the word MKQ and drops the body of a quoted-delimiter
# heredoc, so `grep -n 'rm -rf' f` or a heredoc fed to `python3 -` no longer
# reads as a recursive delete. Only the recursive-delete rules (rm-recursive,
# too-large) read the masked view; every other rule reads the raw views. The syntax set (anything else: no masked view,
# the raw views decide as in 0.10.0):
#   - words of letters, digits and _ . / - + , : @ % ^ ~ =, quoted strings
#     ('...' and "..."), blanks, ; && || | and newline;
#   - redirections > >> 2> 2>> 2>&1 >&2 &> &>> each followed by a plain word;
#   - at most one heredoc, with a quoted delimiter ('X' "X" \X, also in part);
#   - no $ and no backquote anywhere, quoted or not (only the body of a
#     quoted-delimiter heredoc is exempt): pieces cannot be joined into a
#     substitution that arithmetic, a subscript or printf -v would run;
#   - every segment that has a word or a redirection has a command word, and
#     it is on the list (zsh runs $NULLCMD on a bare redirection);
#   - NAME=value prefixes are allowed (not PATH, IFS, ENV, BASH_ENV,
#     SHELLOPTS, PS4, LD_*, DYLD_*);
#   - no printf -v, test -v, test -R (nor [ -v, [ -R).
# Everything else unquoted ($ backquote ( ) [ ] { } * ? ! # < & alone,
# a backslash, <<<, an unquoted heredoc delimiter, a second heredoc) and an
# unterminated quote or heredoc decline it. One parser both builds the view
# and checks that each segment starts with a listed tool (after NAME=value
# prefixes), so the two cannot disagree.
# python and python3: when any segment runs one, the only text masked in the
# whole command is a heredoc body fed directly to that segment; every quoted
# string stays as it is (python3 -c '...', echo '...' | python3, a file
# written and then run are read as before).
# Accepted gap (user decision): a recursive delete that python runs from that
# heredoc, e.g. os.system("rm ..."), is not seen; SQL and git text in it still is.
MK_CF_TEXT_TOOLS=" cd pwd ls cat tee echo printf grep egrep fgrep jq head tail wc uniq cut tr diff cmp mkdir touch date stat true test [ python python3 "

# mk_careful_mask CMD -- prints the masked command; exit 1 (no masked view)
# when it cannot be built. One awk (run with LC_ALL=C, so bytes, in any locale; portable
# to BWK awk, gawk and mawk: no gensub, no \y, no length of an array, no
# regex intervals), the command passed in the environment, behind a per-call
# sentinel: output that does not start and end with it is no masked view.
# Linear in the command: one pass, a heredoc body is split once (a second
# heredoc declines before any second scan).
mk_careful_mask() {
  local out tok="mk-sentinel-$$-$RANDOM-$RANDOM" nl='
'
  # shellcheck disable=SC2016  # awk program, not an expansion
  out="$(MK_CF_IN="$1" MK_CF_TOK="$tok" MK_CF_AL="$MK_CF_TEXT_TOOLS" LC_ALL=C awk '
function hasblank(t) { return index(t, " ") > 0 || index(t, "\t") > 0 || index(t, "\n") > 0 }
function isplain(ch) { return ch != "" && index(plain, ch) > 0 }
# a word is kept (up to 256 bytes) to judge command words and options
function wadd(t) {
  inword = 1
  if (wl < 256) { wd = wd substr(t, 1, 256 - wl); wl = length(wd) }
}
function wflush(i) { if (ps) { wadd(substr(s, ps, i - ps)); ps = 0 } }
function qstart() { wflush(i); if (!wq) { wq = 1; wpl = wl } inword = 1 }
function addspan(a, b, ty) { np++; sa[np] = a; sb[np] = b; st[np] = ty }
function wreset() { wd = ""; wl = 0; wq = 0; inword = 0 }
function wend(    p, nm) {
  if (!inword) return
  segany = 1
  if (skipw) skipw = 0
  else if (cmd == "") {
    p = index(wd, "=")
    if (p > 1 && (!wq || p <= wpl) && substr(wd, 1, p - 1) ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
      nm = substr(wd, 1, p - 1)
      if (nm ~ /^(PATH|path|fpath|cdpath|manpath|module_path|IFS|ENV|BASH_ENV|SHELLOPTS|PS4|LD_[A-Za-z0-9_]*|DYLD_[A-Za-z0-9_]*)$/) bad = 1
    } else {
      cmd = wd
      if (hasblank(wd) || index(al, " " wd " ") == 0) bad = 1
    }
  } else if (((cmd == "test" || cmd == "[") && (wd == "-v" || wd == "-R")) || (cmd == "printf" && substr(wd, 1, 2) == "-v")) bad = 1
  wreset()
}
function endseg(    py) {
  wend()
  if (segany && cmd == "") bad = 1
  segany = 0
  py = (cmd == "python" || cmd == "python3")
  if (py) anypy = 1
  if (hdp && !hdset) { hdset = 1; hdpy = py }
  cmd = ""
}
# after a redirection operator at i: a plain word must follow (blanks aside)
function redir(    j) {
  j = i
  while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
  if (!isplain(substr(s, j, 1))) bad = 1
  skipw = 1; segany = 1
}

BEGIN {
  s = ENVIRON["MK_CF_IN"]; tok = ENVIRON["MK_CF_TOK"]; al = ENVIRON["MK_CF_AL"]; n = length(s)
  plain = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./-+,:@%^~="
  i = 1
  while (i <= n && !bad) {
    c = substr(s, i, 1)
    if (index(plain, c)) { if (!ps) { ps = i; inword = 1 } i++; continue }
    wflush(i)
    if (c == " " || c == "\t") { wend(); i++; continue }
    if (c == "\n") {
      endseg(); i++
      if (hdp) {
        hdp = 0; b0 = i; m = split(substr(s, b0), ls, "\n"); pos = b0; found = 0
        for (k = 1; k <= m; k++) {
          chk = ls[k]
          if (hdt) sub(/^\t+/, "", chk)
          if (chk == hdl) { found = 1; break }
          pos += length(ls[k]) + 1
        }
        if (!found) { bad = 1; break }
        e = pos + length(ls[k]) - 1
        if (e < n) e++
        addspan(b0, e, hdpy ? 2 : 3); hdset = 0
        i = e + 1
      }
      continue
    }
    if (c == ";") { if (substr(s, i + 1, 1) == ";") { bad = 1; break } endseg(); i++; continue }
    if (c == "|") { endseg(); i++; if (substr(s, i, 1) == "|") i++; continue }
    if (c == "&") {
      d = substr(s, i + 1, 1)
      if (d == "&") { endseg(); i += 2; continue }
      if (d != ">") { bad = 1; break }
      wend(); i += 2
      if (substr(s, i, 1) == ">") i++
      redir(); continue
    }
    if (c == ">") {
      if (inword && !wq && wd ~ /^[0-9]+$/) {
        if (wd != "2") { bad = 1; break }
        wreset()
      } else wend()
      i++
      if (substr(s, i, 1) == ">" || substr(s, i, 1) == "&") i++
      redir(); continue
    }
    if (c == "<") {
      if (substr(s, i + 1, 1) != "<" || substr(s, i + 2, 1) == "<" || hdn) { bad = 1; break }
      wend(); hdn = 1; segany = 1; hdt = 0; hdq = 0; hdl = ""; j = i + 2
      if (substr(s, j, 1) == "-") { hdt = 1; j++ }
      while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
      while (j <= n) {
        cj = substr(s, j, 1)
        if (cj == "\047" || cj == "\"") {
          k = index(substr(s, j + 1), cj); if (!k) { bad = 1; break }
          t = substr(s, j + 1, k - 1)
          if (cj == "\"" && t ~ /[\\$`]/) { bad = 1; break }
          hdl = hdl t; hdq = 1; j += k + 1; continue
        }
        if (cj == "\\") {
          d = substr(s, j + 1, 1)
          if (!isplain(d)) { bad = 1; break }
          hdl = hdl d; hdq = 1; j += 2; continue
        }
        if (isplain(cj)) { hdl = hdl cj; j++; continue }
        break
      }
      if (bad) break
      if (!hdq || hdl == "" || index(hdl, "\n") > 0 || index(hdl, "$") || index(hdl, "`")) { bad = 1; break }
      hdp = 1; i = j; continue
    }
    if (c == "\047") {
      qstart()
      k = index(substr(s, i + 1, 256), "\047")
      if (!k) k = index(substr(s, i + 1), "\047")
      if (!k) { bad = 1; break }
      t = substr(s, i + 1, k - 1); wadd(t)
      if (index(t, "$") || index(t, "`")) { bad = 1; break }
      if (hasblank(t)) addspan(i, i + k, 1)
      i += k + 1; continue
    }
    if (c == "\"") {
      qstart(); j = i + 1; hb = 0; closed = 0
      while (j <= n) {
        d = substr(s, j, 1)
        if (d == "\"") { closed = 1; break }
        if (d == "\\") { if (hasblank(substr(s, j + 1, 1))) hb = 1; j += 2; continue }
        if (d == "`" || d == "$") break
        if (d == " " || d == "\t" || d == "\n") hb = 1
        j++
      }
      if (!closed) { bad = 1; break }
      t = substr(s, i + 1, j - i - 1); wadd(t)
      if (index(t, "$") || index(t, "`")) { bad = 1; break }
      if (hb) addspan(i, j, 1)
      i = j + 1; continue
    }
    bad = 1
  }
  if (!bad) { wflush(n + 1); endseg(); if (hdp) bad = 1 }
  if (bad) { print tok ":NO"; exit }
  out = ""; pos = 1
  for (k = 1; k <= np; k++) {
    if (anypy && st[k] != 2) continue
    if (st[k] == 3 && !anypy) st[k] = 2
    out = out substr(s, pos, sa[k] - pos)
    if (st[k] == 1) out = out "MKQ"
    pos = sb[k] + 1
  }
  print tok ":OK"
  printf "%s%s\n%s:END\n", out, substr(s, pos), tok
}' 2>/dev/null)" || return 1
  case "$out" in
    "$tok:OK$nl"*"$nl$tok:END") ;;
    *) return 1 ;;
  esac
  out="${out#"$tok:OK$nl"}"
  printf '%s' "${out%"$nl$tok:END"}"
}

# mk_careful_labels CMD -- builtin + project labels, de-duplicated, in order,
# without awk: the de-duplication itself cannot lose a label. The labelling
# runs in a subshell behind a per-call sentinel: one that did not run to its
# end (killed by the guard's CPU budget, a crash) reads as unparsed, never as
# "no label" (fix round 4).
mk_careful_labels() {
  local out l seen=" " tok="mk-sentinel-$$-$RANDOM-$RANDOM" nl='
'
  out="$(_mk_cf_labels "$1"; printf '%s\n' "$tok")"
  case "$out" in
    "$tok") out="" ;;
    *"$nl$tok") out="${out%"$nl$tok"}" ;;
    *) out="$out${nl}unparsed" ;;
  esac
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    case "$seen" in *" $l "*) continue ;; esac
    seen="$seen$l "
    printf '%s\n' "$l"
  done <<EOF
$out
EOF
}

# mk_careful_state_name TEXT -- 0 when TEXT holds the literal name of one of
# memokit's state files (the grants, the pending plans, the config snapshot and
# the document convert cache; the retired `careful-active` name stays
# protected too), in any letter case (macOS
# file systems are case-insensitive). A plain substring test: the caller
# decides what TEXT is (write targets, a file path).
mk_careful_state_name() {
  case "$1" in
    *[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-[Gg][Rr][Aa][Nn][Tt][Ss]*|\
    *[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-[Pp][Ee][Nn][Dd][Ii][Nn][Gg]*|\
    *[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-[Cc][Oo][Nn][Ff][Ii][Gg]*|\
    *[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-[Aa][Cc][Tt][Ii][Vv][Ee]*|\
    *[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-[Cc][Oo][Nn][Vv][Ee][Rr][Tt]*) return 0 ;;
  esac
  return 1
}

# _mk_cf_state CMD -- prints careful-state when a WRITE TARGET of CMD (heredoc
# bodies stripped, targets from mk_bash_write_targets: redirections, tee,
# dd of=, sed -i, truncate, ln, the last operand of cp/mv/install/rsync, every
# operand of touch/mkdir/rm) holds a state file name. A name that is only read
# or used as a pattern or a message is no hit. A stripping stage that fails
# prints unparsed (approvable) and the raw text is used.
_mk_cf_state() {
  local LC_ALL=C body tg tq nl='
'
  body="$1"
  # Heredoc bodies are data. The stripping only drops lines after an opener,
  # so its first line must be the command's first line: anything else (a tool
  # that failed or printed nothing sensible) reads as unparsed.
  case "$1" in
    *'<<'*)
      body="$(mk_strip_heredoc_bodies "$1")" || body=""
      if [ "${body%%"$nl"*}" != "${1%%"$nl"*}" ]; then printf 'unparsed\n'; body="$1"; fi ;;
  esac
  # Two sentinel write targets are appended and must come back out: a redirect
  # (read by pass 1 of the extraction: grep, sed) and a touch operand (pass 2:
  # tr, grep). A tool that failed or printed something else could not read the
  # targets (a tool that breaks must never turn a state write into "no
  # label"). Pass 2 missing (tr or grep broken): careful-state and unparsed.
  # Only pass 1 missing (sed broken): unparsed, plus careful-state when the raw
  # text, quotes and backslashes removed, holds a state name anywhere. Byte-wise,
  # so the tests below are linear in any locale.
  tg="$(mk_bash_write_targets "$body$nl: >mk-sen\"t\"inel-a${nl}touch mk-sen\"t\"inel-b" ln)"
  # quotes and backslashes the shell removes do not hide a name (grants spelled
  # gr""ants, "careful"-grants)
  tq="$(printf '%s' "$tg" 2>/dev/null | LC_ALL=C tr -d "\"'\\\\" 2>/dev/null)" || tq="$tg"
  case "$tq" in
    *mk-sentinel-b*) ;;
    *) printf 'careful-state\nunparsed\n'; return 0 ;;
  esac
  case "$tq" in
    *mk-sentinel-a*) ;;
    *)
      printf 'unparsed\n'
      tq="$(printf '%s' "$1" 2>/dev/null | LC_ALL=C tr -d "\"'\\\\" 2>/dev/null)" || tq="$1"
      if [ -z "$tq" ] || mk_careful_state_name "$tq"; then printf 'careful-state\n'; fi
      return 0 ;;
  esac
  if mk_careful_state_name "$tq"; then printf 'careful-state\n'; fi
  return 0
}

# _mk_cf_views TEXT -- the join / strip / flat views of TEXT, the one place that
# builds them (raw text and masked text alike). Sets _MK_CF_J (joined),
# _MK_CF_S (stripped) and _MK_CF_V (all views in one text: every rule is per
# line or "anywhere in the text", so one pass over it is the union of a pass
# per view). Returns 1 when a stage failed: the unprocessed text stands in for
# it and the caller decides (the raw path prints unparsed, the masked path has
# no masked view).
# join and strip only change backslash-newline continuations (and a trailing
# backslash): without one the views are the text itself (no awk, nothing to
# go wrong). With one, a per-call first line must come back first.
_mk_cf_views() {
  local tok flat rc=0 nl='
'
  _MK_CF_J="$1"; _MK_CF_S="$1"
  case "$1" in *"\\$nl"*|*\\)
    tok="mk-sentinel-$$-$RANDOM-$RANDOM"
    _MK_CF_J="$(mk_careful_join "$tok$nl$1")"
    case "$_MK_CF_J" in
      "$tok") _MK_CF_J="" ;;
      "$tok$nl"*) _MK_CF_J="${_MK_CF_J#"$tok$nl"}" ;;
      *) rc=1; _MK_CF_J="$1" ;;
    esac
    _MK_CF_S="$(mk_careful_strip "$tok$nl$1")"
    case "$_MK_CF_S" in
      "$tok") _MK_CF_S="" ;;
      "$tok$nl"*) _MK_CF_S="${_MK_CF_S#"$tok$nl"}" ;;
      *) rc=1; _MK_CF_S="$1" ;;
    esac ;;
  esac
  _MK_CF_V="$_MK_CF_J"
  [ "$_MK_CF_S" = "$_MK_CF_J" ] || _MK_CF_V="$_MK_CF_V$nl$_MK_CF_S"
  if flat="$(mk_careful_flat "$_MK_CF_V")" && ! _mk_cf_empty "$_MK_CF_V" "$flat"; then
    [ "$flat" = "$_MK_CF_V" ] || _MK_CF_V="$_MK_CF_V$nl$flat"
  else
    rc=1
  fi
  return "$rc"
}

# _mk_cf_labels CMD -- the labels, possibly repeated. Fail closed: a stage
# that fails or comes back empty prints unparsed and the next stage works on
# the unprocessed text, so a broken tool never turns into "no label".
_mk_cf_labels() {
  local tok joined stripped views mviews="" m _MK_CF_J _MK_CF_S _MK_CF_V _MK_CF_TEMP_OK=0
  # Too large for the views: the state test on the raw text (a long command
  # must not turn a state write approvable) and the too-large label; the main
  # session may approve that with a code, a subagent never gets one.
  # A backslash-newline inside a name is joined first (linear awk, never a
  # pattern substitution on the text).
  if [ "${#1}" -gt "$MK_CF_MAX_CHARS" ]; then
    _mk_cf_state "$1"
    tok="$(printf '%s\n' "$1" 2>/dev/null | LC_ALL=C grep -c '\\$' 2>/dev/null || true)"
    if [ "$tok" != 0 ]; then
      joined="$(mk_careful_join "$1")" && _mk_cf_state "$joined"
    fi
    printf 'too-large\n'; return 0
  fi
  _mk_cf_views "$1" || printf 'unparsed\n'
  joined="$_MK_CF_J"; stripped="$_MK_CF_S"; views="$_MK_CF_V"
  # The temp exemption, seen by _mk_cf_rm through dynamic scope; never set
  # anywhere else. Only the single-rm form (main session or subagent).
  if [ -n "${MK_TEMP_PROJECT_DIR:-}" ] && [ "$joined" = "$stripped" ] && mk_careful_single_rm "$1"; then
    _MK_CF_TEMP_OK=1
  fi
  # The masked view (quoted text is data, see mk_careful_mask): only for a
  # command that holds a quote or a heredoc, and only when it is built whole
  # (mask, join, strip, flat). Only the recursive-delete rules read it (the
  # second argument of mk_careful_builtin); SQL, git, kubectl, helm, docker
  # and EF read the raw views as before. The state test, the project
  # patterns, the temp exemption and the approval code stay on the raw text.
  case "$1" in
    *[\'\"]*|*'<<'*)
      if m="$(mk_careful_mask "$1")" && [ -n "$m" ] && _mk_cf_views "$m"; then mviews="$_MK_CF_V"; fi ;;
  esac
  _mk_cf_state "$joined"
  [ "$stripped" = "$joined" ] || _mk_cf_state "$stripped"
  mk_careful_builtin "$views" "$mviews"
  mk_careful_project "$views"
}

# mk_careful_bad_patterns -- labels of project patterns grep -E rejects.
mk_careful_bad_patterns() {
  local n i rc
  n="$(printf '%s' "$MK_CAREFUL_PATTERNS_JSON" 2>/dev/null | jq 'length' 2>/dev/null)" || n=0
  i=0
  while [ "$i" -lt "${n:-0}" ]; do
    rc=0
    printf '' | grep -E -- "$(_mk_cf_pattern "$i" match)" >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then _mk_cf_pattern "$i" label; fi
    i=$((i + 1))
  done
}

MK_CF_TTL=600

_mk_cf_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi
}

# mk_careful_code CMD -- approval code bound to this project root and the
# exact command text (one changed character gives another code).
mk_careful_code() {
  printf '%s\n%s' "$MK_ROOT" "$1" 2>/dev/null | _mk_cf_sha256 | cut -c1-6
}

mk_careful_grants_file() { mk_tmp careful-grants; }

# _mk_cf_unsafe FILE -- true when FILE exists but is a symlink or not ours
# (a pre-planted file in a shared temp dir must never be followed or trusted).
_mk_cf_unsafe() { [ -L "$1" ] || { [ -e "$1" ] && [ ! -O "$1" ]; }; }

# mk_careful_grant CODE -- single-use approval valid for MK_CF_TTL seconds.
mk_careful_grant() {
  local f exp
  f="$(mk_careful_grants_file)"
  _mk_cf_unsafe "$f" && return 1
  exp="$(( $(date +%s) + MK_CF_TTL ))"
  ( umask 077; printf '%s %s\n' "$1" "$exp" >> "$f" )
}

# mk_careful_consume CODE -- exit 0 and remove ONE unexpired line for CODE;
# exit 1 otherwise. Expired and malformed lines are dropped on every call.
mk_careful_consume() {
  local f tmp now c exp found=1
  f="$(mk_careful_grants_file)"
  _mk_cf_unsafe "$f" && return 1
  [ -f "$f" ] || return 1
  now="$(date +%s)"
  tmp="$( umask 077; mktemp "$f.XXXXXX" 2>/dev/null )" || return 1
  [ -n "$tmp" ] || return 1
  while read -r c exp; do
    case "$exp" in ''|*[!0-9]*) continue ;; esac
    [ "$exp" -gt "$now" ] || continue
    if [ "$found" -ne 0 ] && [ "$c" = "$1" ]; then found=0; continue; fi
    printf '%s %s\n' "$c" "$exp" >> "$tmp"
  done < "$f"
  mv "$tmp" "$f" || { rm -f "$tmp"; return 1; }
  return "$found"
}

# _mk_cf_write FILE LINE -- replace FILE atomically (mktemp + mv, umask 077)
# with the single line LINE. Refuses an unsafe (symlinked / foreign) FILE and
# a path that is not absolute (mk_tmp printed nothing: a broken sed).
_mk_cf_write() {
  local f="$1" tmp
  case "$f" in /?*) ;; *) return 1 ;; esac
  _mk_cf_unsafe "$f" && return 1
  [ -d "$f" ] && return 1
  tmp="$( umask 077; mktemp "$f.XXXXXX" 2>/dev/null )" || return 1
  [ -n "$tmp" ] || return 1
  printf '%s\n' "$2" > "$tmp" || { rm -f "$tmp"; return 1; }
  mv "$tmp" "$f" || { rm -f "$tmp"; return 1; }
}

# mk_careful_pending_file SESSION -- the session's pending plan file.
mk_careful_pending_file() {
  mk_tmp "careful-pending-$(printf '%s' "$1" 2>/dev/null | tr -c 'A-Za-z0-9_-' _)"
}

# mk_careful_pending_set SESSION CODE -- remember the code the
# user is asked to approve: one line "<code> <expiry>[!]", valid MK_CF_TTL
# seconds, replacing any earlier line of this session. The expiry carries a
# trailing "!" when
# this set REPLACED a different unexpired code (or a flagged line of the same
# code): two codes were shown to the user, so a bare approval must not pick
# one; only "onay <code>" grants a flagged line.
mk_careful_pending_set() {
  local f exp old oc oe flag=""
  f="$(mk_careful_pending_file "$1")"
  _mk_cf_unsafe "$f" && return 1
  case "$2" in ''|*[!0-9a-fA-F]*) return 1 ;; esac
  if old="$(mk_careful_pending_get "$1")"; then
    oc="${old%% *}"; oe="${old#* }"; oe="${oe%% *}"
    if [ "$oc" != "$2" ]; then flag="!"; fi
    case "$oe" in *!) flag="!" ;; esac
  fi
  exp="$(( $(date +%s) + MK_CF_TTL ))"
  _mk_cf_write "$f" "$2 $exp$flag"
}

# mk_careful_pending_clear SESSION -- drop the session's pending line.
mk_careful_pending_clear() {
  local f
  f="$(mk_careful_pending_file "$1")"
  _mk_cf_unsafe "$f" || rm -f "$f"
  return 0
}

# mk_careful_pending_get SESSION [CODE] -- print the pending line while it is
# unexpired (and, with CODE, matches it); exit 1 otherwise. The expiry keeps
# its "!" flag in the output. An expired or malformed file is removed; an
# expiry later than now + MK_CF_TTL is malformed.
mk_careful_pending_get() {
  local f code exp e now
  f="$(mk_careful_pending_file "$1")"
  _mk_cf_unsafe "$f" && return 1
  [ -f "$f" ] || return 1
  read -r code exp < "$f" || true
  e="${exp%!}"
  case "$e" in ''|*[!0-9]*) rm -f "$f"; return 1 ;; esac
  { [ "${#e}" -le 12 ] && [ -n "$code" ]; } || { rm -f "$f"; return 1; }
  now="$(date +%s)"
  { [ "$e" -gt "$now" ] && [ "$e" -le "$((now + MK_CF_TTL))" ]; } || { rm -f "$f"; return 1; }
  if [ -n "${2:-}" ] && [ "$code" != "$2" ]; then return 1; fi
  printf '%s %s\n' "$code" "$exp"
}
