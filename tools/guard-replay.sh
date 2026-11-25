#!/bin/bash
# Gate 4: replays real past Bash commands through the PreToolUse hooks of a
# commit and compares the verdicts of two commits. Orchestrator-only: the
# corpus is private data. Never runs a corpus command; writes only under --out.
# bash 3.2-safe; jq, git, coreutils, tar, xargs only.
# Usage:
#   guard-replay.sh build --out DIR [--projects-dir D]
#   guard-replay.sh run --corpus F --rev REV --out DIR [--jobs N] [--match ERE] [--sample K]
#   guard-replay.sh diff A.tsv B.tsv --corpus F --out DIR
# Exit: 0 ok, 1 bad input file (diff), 2 bad usage, unknown rev or a broken hooks tree.
# Column ms of the verdicts is coarse (whole seconds) where date has no %N (macOS).

usage() {
  {
    echo "usage: guard-replay.sh build --out DIR [--projects-dir D]"
    echo "       guard-replay.sh run --corpus F --rev REV --out DIR [--jobs N] [--match ERE] [--sample K]"
    echo "       guard-replay.sh diff A.tsv B.tsv --corpus F --out DIR"
  } >&2
  exit 2
}

self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

# Milliseconds since the epoch; whole seconds where date has no %N (macOS).
now_ms() {
  local t
  t=$(date +%s%N)
  case "$t" in
    *N) echo "$(date +%s)000" ;;
    *) echo "${t%??????}" ;;
  esac
}

# Nearest directory at or above $1 that holds .claude/memokit.json; empty if none.
find_root() {
  local d=$1
  while :; do
    if [ -f "$d/.claude/memokit.json" ]; then
      printf '%s' "$d"
      return 0
    fi
    [ "$d" = "/" ] && return 1
    [ -n "$d" ] || return 1
    d=$(dirname "$d")
  done
}

# ---------------------------------------------------------------- build
cmd_build() {
  local out="" pdir=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --out)
        [ $# -ge 2 ] || usage
        out=$2
        shift 2
        ;;
      --projects-dir)
        [ $# -ge 2 ] || usage
        pdir=$2
        shift 2
        ;;
      *) usage ;;
    esac
  done
  [ -n "$out" ] || usage
  [ -n "$pdir" ] || pdir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
  [ -d "$pdir" ] || {
    echo "projects dir not found: $pdir" >&2
    exit 2
  }
  mkdir -p "$out" || exit 2

  local raw="$out/raw.jsonl" keep="$out/keep-cwds.json" f aid
  : > "$raw"
  # One extractor for both roles: a bad line becomes {"__bad":true}.
  # shellcheck disable=SC2016 # jq program, $-names are jq variables
  local prog='
    (try fromjson catch {"__bad":true})
    | if type != "object" then empty
      elif .__bad then {"__bad":true}
      elif .type != "assistant" then empty
      else . as $r
        | ($r.message.content // [])
        | (if type == "array" then .[] else empty end)
        | select(type == "object" and .type == "tool_use" and .name == "Bash")
        | {role: $role, cwd: ($r.cwd // ""), session_id: ($r.sessionId // ""),
           transcript_path: $path,
           agent_id: (if $role == "sub" then ($r.agentId // $fid) else "" end),
           command: (.input.command // "")}
      end'
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    jq -R -c --arg role main --arg path "$f" --arg fid "" "select(length > 0) | $prog" "$f" >> "$raw" 2> /dev/null
  done < <(find "$pdir" -mindepth 2 -maxdepth 2 -type f -name '*.jsonl' | sort)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    aid=$(basename "$f" .jsonl)
    aid=${aid#agent-}
    jq -R -c --arg role sub --arg path "$f" --arg fid "$aid" "select(length > 0) | $prog" "$f" >> "$raw" 2> /dev/null
  done < <(find "$pdir" -mindepth 4 -type f -path '*/subagents/*' -name 'agent-*.jsonl' | sort)

  # Keep rows whose cwd lies in a memokit project today.
  jq -r 'select(.__bad | not) | .cwd | select(length > 0)' "$raw" | sort -u | while IFS= read -r c; do
    if find_root "$c" > /dev/null; then printf '%s\n' "$c"; fi
  done | jq -R . | jq -s . > "$keep"

  jq -c -s --slurpfile keep "$keep" '
    (reduce $keep[0][] as $c ({}; .[$c] = true)) as $set
    | [.[] | select((.__bad // false) | not) | select($set[.cwd])]
    | unique_by([.role, .cwd, .command])
    | to_entries[]
    | {id: (.key + 1)} + .value
    | {id, role, cwd, session_id, transcript_path, agent_id, command}' "$raw" > "$out/corpus.jsonl" || exit 2

  local n m s k
  n=$(wc -l < "$out/corpus.jsonl" | tr -d ' ')
  m=$(jq -s 'map(select(.role == "main")) | length' "$out/corpus.jsonl")
  s=$(jq -s 'map(select(.role == "sub")) | length' "$out/corpus.jsonl")
  k=$(jq -s 'map(select(.__bad // false)) | length' "$raw")
  echo "corpus $n rows (main $m, sub $s; skipped $k bad lines)"
}

# ---------------------------------------------------------------- run
# Worker: one corpus row against every hook of the tree; writes one tsv line.
# Args: tree out sha id. The row was split out of the corpus into rows-<sha>/.
cmd_row() {
  local tree=$1 out=$2 sha=$3 id=$4
  local line role cwd root payload hcmd hook rc stdout decision reason class
  local verdict=allow dhook=- dclass=- drc=0 ms0 ms1 tmpd="$out/tmp-$sha"
  local part name
  name=$(printf '%09d' "$id")
  part="$out/part-$sha/$name"
  line=$(cat "$out/rows-$sha/$name")
  role=$(printf '%s' "$line" | jq -r '.role')
  cwd=$(printf '%s' "$line" | jq -r '.cwd')
  ms0=$(now_ms)
  if [ ! -d "$cwd" ]; then
    printf '%s\t%s\tskip\t-\tcwd-missing\t0\t0\n' "$id" "$role" > "$part"
    return 0
  fi
  root=$(find_root "$cwd") || root=$cwd
  payload=$(printf '%s' "$line" | jq -c '
    {hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: .command},
     cwd: .cwd, session_id: .session_id, transcript_path: .transcript_path}
    + (if (.agent_id // "") != "" then {agent_id: .agent_id} else {} end)')
  while IFS= read -r hcmd; do
    [ -n "$hcmd" ] || continue
    stdout=$(cd "$cwd" && printf '%s' "$payload" | env CLAUDE_PLUGIN_ROOT="$tree" CLAUDE_PROJECT_DIR="$root" TMPDIR="$tmpd" MEMOKIT_AUTOCLEAN_OFF=1 /bin/bash -c "$hcmd" 2> "$tmpd/err-$id")
    rc=$?
    drc=$rc
    decision=$(printf '%s' "$stdout" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2> /dev/null)
    reason=""
    if [ "$decision" = "deny" ]; then
      reason=$(printf '%s' "$stdout" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2> /dev/null)
    elif [ "$rc" -eq 2 ]; then
      decision=deny
      reason=$(cat "$tmpd/err-$id" 2> /dev/null)
    fi
    if [ "$decision" = "deny" ]; then
      hook=$(printf '%s' "$hcmd" | sed -e 's#.*/##' -e "s#[\"' ].*\$##")
      class=$(printf '%s\n' "$reason" | head -n 1 | tr '\t' ' ' \
        | sed -E -e 's/[0-9a-fA-F]{6,}/<x>/g' -e "s#(^|[[:space:]\"'(=:])/[^[:space:]\"')]+#\\1<x>#g" \
        | cut -c1-80)
      [ -n "$class" ] || class="(no reason)"
      # Budget denies are printed in the project language (en and tr texts).
      if printf '%s' "$reason" | grep -Eiq 'out of time|timed out|budget|süresi doldu|süresini aştı'; then
        : > "$out/retry-$sha/$id"
      fi
      verdict=deny
      dhook=$hook
      dclass=$class
      break
    fi
  done < "$out/hooks-$sha.txt"
  ms1=$(($(now_ms) - ms0))
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$role" "$verdict" "$dhook" "$dclass" "$drc" "$ms1" > "$part"
  rm -f "$tmpd/err-$id"
}

collect_verdicts() {
  local out=$1 sha=$2
  find "$out/part-$sha" -type f -print | sort > "$out/parts-$sha.txt"
  : > "$out/verdicts-$sha.tsv"
  if [ -s "$out/parts-$sha.txt" ]; then
    tr '\n' '\0' < "$out/parts-$sha.txt" | xargs -0 cat >> "$out/verdicts-$sha.tsv"
  fi
}

cmd_run() {
  local corpus="" rev="" out="" jobs=4 match="" sample=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --corpus)
        [ $# -ge 2 ] || usage
        corpus=$2
        shift 2
        ;;
      --rev)
        [ $# -ge 2 ] || usage
        rev=$2
        shift 2
        ;;
      --out)
        [ $# -ge 2 ] || usage
        out=$2
        shift 2
        ;;
      --jobs)
        [ $# -ge 2 ] || usage
        jobs=$2
        shift 2
        ;;
      --match)
        [ $# -ge 2 ] || usage
        match=$2
        shift 2
        ;;
      --sample)
        [ $# -ge 2 ] || usage
        sample=$2
        shift 2
        ;;
      *) usage ;;
    esac
  done
  if [ -z "$corpus" ] || [ -z "$rev" ] || [ -z "$out" ]; then usage; fi
  case "$jobs" in '' | *[!0-9]* | 0) usage ;; esac
  case "$sample" in *[!0-9]* | 0) usage ;; esac
  [ -f "$corpus" ] || {
    echo "corpus not found: $corpus" >&2
    exit 2
  }
  if [ -n "$match" ] && ! jq -n --arg re "$match" '"" | test($re)' > /dev/null 2>&1; then
    echo "invalid --match regex: $match" >&2
    exit 2
  fi
  local sha
  sha=$(git rev-parse --verify --quiet "$rev^{commit}") || {
    echo "unknown rev: $rev" >&2
    exit 2
  }
  mkdir -p "$out" || exit 2
  out=$(cd "$out" && pwd -P)
  corpus=$(cd "$(dirname "$corpus")" && pwd -P)/$(basename "$corpus")
  local tree="$out/tree-$sha"
  # Fresh per-run state: a second run of the same sha must not inherit hook
  # state, parts or retry marks (all of it lives inside --out).
  rm -rf "$out/tmp-$sha" "$out/part-$sha" "$out/rows-$sha" "$out/retry-$sha"
  mkdir -p "$tree" "$out/tmp-$sha" "$out/part-$sha" "$out/rows-$sha" "$out/retry-$sha" || exit 2
  git archive -o "$out/tree-$sha.tar" "$sha" hooks .claude-plugin || {
    echo "git archive failed for $sha" >&2
    exit 2
  }
  tar -x -f "$out/tree-$sha.tar" -C "$tree" || {
    echo "tar failed for $sha" >&2
    exit 2
  }
  # Bash-matching PreToolUse commands, in file order, with the tree substituted.
  local hook_cmds
  hook_cmds=$(jq -r '.hooks.PreToolUse[]?
    | (.matcher // null) as $m
    | select($m == null or ("Bash" | test("^(" + $m + ")$")))
    | .hooks[]?.command' "$tree/hooks/hooks.json") || {
    echo "cannot read PreToolUse hooks of $sha (hooks/hooks.json missing or invalid)" >&2
    exit 2
  }
  [ -n "$hook_cmds" ] || {
    echo "no PreToolUse hook matches Bash in $sha" >&2
    exit 2
  }
  printf '%s\n' "${hook_cmds//\$\{CLAUDE_PLUGIN_ROOT\}/$tree}" > "$out/hooks-$sha.txt"

  local ids="$out/ids-$sha.txt"
  if [ -n "$match" ]; then
    jq -r --arg re "$match" 'select(.command | test($re)) | .id' "$corpus" > "$ids"
  else
    jq -r '.id' "$corpus" > "$ids"
  fi
  if [ -n "$sample" ]; then
    awk -v k="$sample" '(NR - 1) % k == 0' "$ids" > "$ids.s"
    cat "$ids.s" > "$ids"
    rm -f "$ids.s"
  fi

  # Split the selected rows out of the corpus in one pass (row file = line).
  awk -v dir="$out/rows-$sha" 'NR == FNR { want[$1] = 1; next }
    FNR in want { f = sprintf("%s/%09d", dir, FNR); print > f; close(f) }' "$ids" "$corpus"

  # xargs on empty input: GNU runs the command once, BSD not; skip it.
  if [ -s "$ids" ]; then
    xargs -n 1 -P "$jobs" /bin/bash "$self" _row "$tree" "$out" "$sha" < "$ids"
  fi
  collect_verdicts "$out" "$sha"
  # A deny that was a time budget is measured again, once, alone.
  local retry rid
  retry=$(find "$out/retry-$sha" -type f -print | sed 's#.*/##' | sort -n)
  if [ -n "$retry" ]; then
    rm -f "$out/retry-$sha"/*
    for rid in $retry; do
      cmd_row "$tree" "$out" "$sha" "$rid"
    done
    collect_verdicts "$out" "$sha"
  fi
  awk -F'\t' -v s="${sha:0:12}" '
    $3 == "allow" { a++ } $3 == "deny" { d++ } $3 == "skip" { k++ }
    END { printf "run %s: allow %d deny %d skip %d\n", s, a, d, k }' "$out/verdicts-$sha.tsv"
}

# ---------------------------------------------------------------- diff
check_tsv() {
  [ -f "$1" ] || return 1
  awk -F'\t' 'NF != 7 { bad = 1 } END { exit bad }' "$1"
}

cmd_diff() {
  local a="" b="" corpus="" out=""
  [ $# -ge 2 ] || usage
  a=$1
  b=$2
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --corpus)
        [ $# -ge 2 ] || usage
        corpus=$2
        shift 2
        ;;
      --out)
        [ $# -ge 2 ] || usage
        out=$2
        shift 2
        ;;
      *) usage ;;
    esac
  done
  if [ -z "$corpus" ] || [ -z "$out" ]; then usage; fi
  check_tsv "$a" || {
    echo "missing or malformed: $a" >&2
    exit 1
  }
  check_tsv "$b" || {
    echo "missing or malformed: $b" >&2
    exit 1
  }
  [ -f "$corpus" ] || {
    echo "missing corpus: $corpus" >&2
    exit 1
  }
  mkdir -p "$out" || exit 2
  local cmds="$out/diff-cmds.tsv" groups="$out/diff-groups.tsv" summary="$out/replay-summary.txt"
  jq -r '"\(.id)\t" + (.command | .[0:160] | gsub("\n"; "⏎") | gsub("\t"; " "))' "$corpus" > "$cmds" || {
    echo "malformed corpus: $corpus" >&2
    exit 1
  }
  awk -F'\t' -v cf="$cmds" -v af="$a" -v bf="$b" '
    FILENAME == cf { cmd[$1] = $2; next }
    FILENAME == af { av[$1] = $3; ac[$1] = $5; next }
    {
      r = $1
      if (!(r in av)) { next }
      o = av[r]; n = $3
      if (o == "allow" && n == "deny") sec = "allow->deny"
      else if (o == "deny" && n == "allow") sec = "deny->allow"
      else if (o == "deny" && n == "deny" && ac[r] != $5) sec = "deny->deny (class changed)"
      else next
      key = sec "\t" ac[r] " -> " $5
      cnt[key]++
      if (cnt[key] <= 5) smp[key] = smp[key] (cnt[key] > 1 ? "\001" : "") cmd[r]
    }
    END { for (k in cnt) printf "%s\t%d\t%s\n", k, cnt[k], smp[k] }' "$cmds" "$a" "$b" \
    | sort -t "$(printf '\t')" -k1,1 -k3,3nr -k2,2 > "$groups"
  {
    local f label
    for f in "$a" "$b"; do
      label=B
      [ "$f" = "$a" ] && label=A
      awk -F'\t' -v l="$label" -v f="$f" '
        $3 == "allow" { x++ } $3 == "deny" { y++ } $3 == "skip" { z++ }
        END { printf "%s (%s): allow %d deny %d skip %d\n", l, f, x, y, z }' "$f"
    done
    local sec
    for sec in "allow->deny" "deny->allow" "deny->deny (class changed)"; do
      printf '\n== %s ==\n' "$sec"
      awk -F'\t' -v s="$sec" '
        $1 == s {
          printf "%s  %s\n", $3, $2
          n = split($4, a, "\001")
          for (i = 1; i <= n; i++) printf "    %s\n", a[i]
        }' "$groups"
    done
  } > "$summary"
  awk -F'\t' '$3 == "allow" { x++ } $3 == "deny" { y++ } $3 == "skip" { z++ }
    END { printf "A: allow %d deny %d skip %d\n", x, y, z }' "$a"
  awk -F'\t' '$3 == "allow" { x++ } $3 == "deny" { y++ } $3 == "skip" { z++ }
    END { printf "B: allow %d deny %d skip %d\n", x, y, z }' "$b"
  echo "summary: $summary"
}

[ $# -ge 1 ] || usage
sub=$1
shift
case "$sub" in
  build) cmd_build "$@" ;;
  run) cmd_run "$@" ;;
  diff) cmd_diff "$@" ;;
  _row) cmd_row "$@" ;;
  *) usage ;;
esac
