#!/usr/bin/env bash
# Skills and their use. Sourced by memokit-upkeep.sh after upkeep-files.sh,
# whose UKF_TOP, ukf_walk and ukf_note it uses. bash 3.2-safe. Writes nothing.
# The records of a tool are private: of them only a count and a date are
# printed, for a name that a skill folder has, and no error of jq or git that
# could quote a line reaches the output. The vendors' plugin list commands may
# write files of their own on a first call.

# days that "used" looks back, and that a skill and the records must be old
# before "not-used"
UKS_SECONDS=$((30 * 86400))

# seconds a plugin list command may run
UKS_LIMIT="${MEMOKIT_UPKEEP_LIMIT:-8}"

# The skills found: tool, level, name, description bytes, folder and other
# names (each ended by \037), by index.
UKS_TOOL=()
UKS_LEVEL=()
UKS_NAME=()
UKS_DESC=()
UKS_DIR=()
UKS_ALT=()

# "seconds path" of each file; of a link itself, unless -L is added
if stat -c %Y / >/dev/null 2>&1; then UKS_STAT=(stat -c '%Y %n'); else UKS_STAT=(stat -f '%m %N'); fi

# uks_meta FILE -- "bytes<TAB>name" of the front matter: the bytes of the
# description value and the name, each "-" when absent.
uks_meta() {
  awk '
    function bare(v,   q) {
      sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      q = substr(v, 1, 1)
      if (length(v) > 1 && (q == "\"" || q == "\047") && substr(v, length(v)) == q) v = substr(v, 2, length(v) - 2)
      return v
    }
    { sub(/\r$/, "") }
    NR == 1 { sub(/^\357\273\277/, ""); if ($0 !~ /^---[ \t]*$/) exit; next }
    /^(---|\.\.\.)[ \t]*$/ { closed = 1; exit }
    on && /^([ \t]|$)/ {
      sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "")
      if ($0 != "") v = v (v == "" ? "" : " ") $0
      next
    }
    { on = 0 }
    /^name:/ { n = $0; sub(/^name:/, "", n); n = bare(n) }
    /^description:/ {
      on = 1; v = $0; sub(/^description:[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
      if (v ~ /^[|>][0-9+-]*$/) v = ""
    }
    END {
      v = bare(v); gsub(/[[:cntrl:]]/, " ", n)
      printf "%s\t%s\n", (closed && v != "" ? length(v) : "-"), (closed && n != "" ? n : "-")
    }' < "$1" 2>/dev/null
}

# uks_name INDEX NAME -- NAME is one more name of that skill.
uks_name() {
  [ "$2" != "${UKS_NAME[$1]}" ] || return 0
  case $'\037'"${UKS_ALT[$1]}" in *$'\037'"$2"$'\037'*) return 0 ;; esac
  UKS_ALT[$1]="${UKS_ALT[$1]}$2"$'\037'
}

# uks_add TOOL LEVEL PREFIX NAME FOLDER -- one skill; a folder that TOOL already
# has, under this or another name, is not added again: it gets the name.
uks_add() {
  local i n="${#UKS_DIR[@]}" desc=- named=- full="$3${4//[[:cntrl:]]/ }"
  if [ ! -f "$5/SKILL.md" ]; then
    if [ -d "$5" ] && [ ! -x "$5" ]; then uk_note "$5 cannot be read; its skill is not listed."; fi
    return 0
  fi
  for ((i = 0; i < n; i++)); do
    if [ "${UKS_TOOL[i]}" = "$1" ] && [ "$5" -ef "${UKS_DIR[i]}" ]; then uks_name "$i" "$full"; return 0; fi
  done
  if [ ! -r "$5/SKILL.md" ]; then
    uk_note "$5/SKILL.md cannot be read."
  else
    # no heredoc here or below: bash 3.2 writes one to a temp file and reads
    # nothing where it cannot
    desc="$(uks_meta "$5/SKILL.md")"
    named="${desc#*$'\t'}"; desc="${desc%%$'\t'*}"
    [ "$1" != codex ] || desc=-
  fi
  UKS_TOOL[n]="$1"; UKS_LEVEL[n]="$2"; UKS_NAME[n]="$full"
  UKS_DESC[n]="${desc:--}"; UKS_DIR[n]="$5"; UKS_ALT[n]=""
  [ "${named:--}" = - ] || uks_name "$n" "$3$named"
}

# uks_folder TOOL LEVEL PREFIX DIR -- the skills of the skills folder DIR.
uks_folder() {
  local d name
  [ -d "$4" ] || return 0
  if [ ! -r "$4" ] || [ ! -x "$4" ]; then ukf_note "$4 cannot be read; its skills are not listed."; return 0; fi
  for d in "$4"/*; do
    name="${d##*/}"
    case "$name" in skills-backup-*|skills-yedek-*) continue ;; esac
    uks_add "$1" "$2" "$3" "$name" "$d"
  done
}

# uks_tree TOOL PROJECT_DIRS USER_DIR... -- the project folders from the git top
# down, then the user folders.
uks_tree() {
  local tool="$1" subs="$2" d sub u mine
  shift 2
  ukf_walk "$UKF_TOP"
  for d in "${UKF_UP[@]}"; do
    for sub in $subs; do
      mine=""
      # a git top at the home folder: that folder is the user's
      for u in "$@"; do [ "$d/$sub" -ef "$u" ] && mine=1; done
      [ -n "$mine" ] || uks_folder "$tool" project '' "$d/$sub"
    done
  done
  for u in "$@"; do uks_folder "$tool" user '' "$u"; done
}

# uks_limited COMMAND... -- its stdout; a command still running after UKS_LIMIT
# seconds is ended and the status is not 0. The command has a process group of
# its own, ended whole also when it is done: a child it left would hold the
# pipe. So has the watchdog, to end its sleep with it. Job messages go nowhere.
# Limit: a child that starts a session of its own leaves the group.
uks_limited() {
  (
    set -m
    "$@" </dev/null 2>/dev/null &
    cmd=$!
    (sleep "$UKS_LIMIT"; kill -KILL -- "-$cmd") </dev/null >/dev/null 2>&1 &
    dog=$!
    wait "$cmd"
    rc=$?
    kill -KILL -- "-$dog"
    kill -KILL -- "-$cmd"
    wait
    exit "$rc"
  ) 2>/dev/null
}

# uks_claude_plugins -- the skills of the plugins that are on in this project.
uks_claude_plugins() {
  local json rows row id scope path dir level seen=$'\n'
  if ! command -v claude >/dev/null 2>&1; then
    uk_note 'claude is not on PATH; the skills of its plugins are not listed.'
    return 0
  fi
  # this project's entries first: they win over the user's entry of the same id
  if ! json="$(cd "$UK_ROOT" && uks_limited claude plugin list --json)" ||
     ! rows="$(printf '%s' "$json" | jq -rs 'if length == 1 and (.[0] | type) == "array" then .[0] else error("shape") end
          | map(select(type == "object" and .enabled == true)) | sort_by(.scope == "user") | .[]
          | [.id, .scope, .projectPath, .installPath]
          | map(if type == "string" and . != "" and (test("[[:cntrl:]]") | not) then . else "-" end)
          | join("\t")' 2>/dev/null)"; then
    uk_note 'claude plugin list gave no readable list; the skills of its plugins are not listed.'
    return 0
  fi
  ukf_split "$rows"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    # four fields, none empty
    id="${row%%$'\t'*}"; row="${row#*$'\t'}"
    scope="${row%%$'\t'*}"; row="${row#*$'\t'}"
    path="${row%%$'\t'*}"; dir="${row#*$'\t'}"
    case "$id" in ''|-) continue ;; esac
    [ "$scope" = user ] || [ "$path" -ef "$UK_ROOT" ] || continue
    case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
    seen="$seen$id"$'\n'
    case "$id" in *@builtin) continue ;; memokit@*) level=memokit ;; *) level=user ;; esac
    if [ "$dir" = - ] || [ ! -d "$dir" ] || [ ! -r "$dir" ] || [ ! -x "$dir" ]; then
      uk_note "The plugin $id has no folder that can be read; its skills are not listed."
      continue
    fi
    uks_folder claude "$level" "${id%%@*}:" "$dir/skills"
  done
}

# uks_plugin_count TOOL COMMAND -- their skills are not listed, their number is.
uks_plugin_count() {
  local json n=""
  if ! command -v "$2" >/dev/null 2>&1; then
    uk_note "$2 is not on PATH; the plugins of $1 are not counted."
    return 0
  fi
  if json="$(uks_limited "$2" plugin list --json)"; then
    n="$(printf '%s' "$json" | jq -rs 'if length == 1 then .[0] else empty end
          | (if type == "object" then .installed // .plugins else . end)
          | if type == "array" then map(select(type == "object" and .enabled == true)) | length else empty end
        ' 2>/dev/null)"
  fi
  case "$n" in
    ''|*[!0-9]*) uk_note "$2 plugin list gave no readable list; the plugins of $1 are not counted." ;;
    0) ;;
    *) uk_note "$n enabled $1 plugin(s); their skills are not listed." ;;
  esac
}

uks_collect() {
  local t="$1" h="${HOME:-}" cfg="${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}" d
  case "$t" in
    claude)
      uks_tree claude .claude/skills ${cfg:+"$cfg/skills"}
      if [ -n "$cfg" ]; then
        for d in "$cfg"/skills/synced/*; do
          if [ -d "$d" ]; then uks_folder claude user anthropic-skills: "$d"; fi
        done
      fi
      uks_claude_plugins ;;
    codex)
      uks_tree codex .agents/skills ${h:+"$h/.agents/skills"}
      uks_plugin_count codex codex ;;
    antigravity)
      uks_tree antigravity '.agents/skills .agent/skills' ${h:+"$h/.gemini/config/skills" "$h/.agents/skills" \
        "$h/.gemini/skills" "$h/.gemini/antigravity-cli/skills"}
      uks_plugin_count antigravity agy ;;
    copilot)
      d="${COPILOT_HOME:-${h:+$h/.copilot}}"
      uks_tree copilot '.github/skills .claude/skills .agents/skills' ${d:+"$d/skills"} ${h:+"$h/.agents/skills"} ;;
    cursor)
      uks_tree cursor '.grok/skills .agents/skills .cursor/skills .claude/skills' \
        ${h:+"$h/.grok/skills" "$h/.agents/skills" "$h/.cursor/skills"} ;;
  esac
}

# The use of the skills of one tool, as lines:
#   R OLDEST            the records can be read; OLDEST in seconds
#   U NAME COUNT LAST
#   B NAME              its entry cannot be read
#   X                   not all records were read
#   N SENTENCE          a note
# No R line: unknown.

uks_use_claude() {
  local f="${HOME:+$HOME/.claude.json}"
  [ -z "${CLAUDE_CONFIG_DIR:-}" ] || f="$CLAUDE_CONFIG_DIR/.claude.json"
  [ -f "$f" ] && [ -r "$f" ] || return 0
  # a time before 2020 or after tomorrow is not one in milliseconds
  jq -r --argjson now "$UK_NOW" '.skillUsage | objects | to_entries
      | map(select(.key | test("[[:cntrl:]]") | not)
          | {k: .key, v: (.value
              | if type == "object" and (.usageCount | type) == "number" and (.lastUsedAt | type) == "number"
                   and .lastUsedAt >= 1577836800000 and .lastUsedAt <= ($now + 86400) * 1000
                then . else null end)})
      | (.[] | select(.v == null) | "B\t\(.k)"),
        (map(select(.v)) | select(length > 0)
         | "R\t\(map(.v.lastUsedAt) | min / 1000 | floor)",
           (.[] | "U\t\(.k)\t\(.v.usageCount | floor)\t\(.v.lastUsedAt / 1000 | floor)"))' \
    < "$f" 2>/dev/null
}

# uks_walk TOOL DIR FIND_TEST... -- one look at the record files of DIR and its
# links. Prints "M seconds path" for a file that can be read, "Z seconds" for a
# compressed one and "X" for what cannot be read or is a link where a record can
# be: git grep follows no link.
uks_walk() {
  local tool="$1" dir="$2" list row at path partial=""
  shift 2
  list="$(cd "$dir" 2>/dev/null && find . \( -type l -o -type f \( "$@" \) \) -exec "${UKS_STAT[@]}" {} + 2>/dev/null)" || partial=1
  ukf_split "$list"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    # the first word and the rest, without the spaces before each
    row="${row#"${row%%[! ]*}"}"
    at="${row%% *}"
    path="${row#"$at"}"; path="${path#"${path%%[! ]*}"}"
    [ -n "$at" ] || continue
    # a name with a line break gives a line that starts with a part of it, and
    # that must not reach arithmetic
    case "$at" in *[!0-9]*) partial=1; continue ;; esac
    path="${path#./}"
    if [ -L "$dir/$path" ]; then
      # by the part below the first folder
      case "$tool:${path#"${path%%/*}"}" in
        codex:*) case "$path" in *.jsonl|*.jsonl.zst) partial=1; continue ;; esac ;;
        copilot:/events.jsonl|antigravity:/.system_generated/logs/transcript_full.jsonl) partial=1; continue ;;
        copilot:|antigravity:|antigravity:/.system_generated|antigravity:/.system_generated/logs) ;;
        *) continue ;;
      esac
      # a link to a folder, or to nothing
      { [ -e "$dir/$path" ] && [ ! -d "$dir/$path" ]; } || partial=1
    else
      case "$path" in
        *.zst) printf 'Z %s\n' "$at" ;;
        *) if [ -r "$dir/$path" ]; then printf 'M %s %s\n' "$at" "$path"; else partial=1; fi ;;
      esac
    fi
  done
  [ -z "$partial" ] || printf 'X\n'
}

# uks_use TOOL -- the use lines of TOOL. git grep reads the record files: it is
# fast and ends every line, also a file's last. Per line jq prints "K file" for
# a record of the known shape and "U file name" for a use.
uks_use() {
  local dir spec walk shape once=1 zst=0 young="" partial="" row
  local test=() keep=()
  case "$1" in
    claude) uks_use_claude; return 0 ;;
    codex)
      dir="${CODEX_HOME:-${HOME:+$HOME/.codex}}"
      [ -n "$dir" ] || return 0
      dir="$dir/sessions"
      spec=':(glob)**/rollout-*.jsonl'
      test=(-name 'rollout-*.jsonl' -o -name 'rollout-*.jsonl.zst')
      keep=(-e '"custom_tool_call"' -e '"function_call"' -e '<skill>')
      # only a tool call shows that the calls of a session are understood
      shape='.payload | objects
        | if (.type == "custom_tool_call" and (.input | type) == "string")
             or (.type == "function_call" and (.arguments | type) == "string") then
            "K", (if .type == "function_call" then .arguments else .input end
                  | scan("(?:[.]codex/(?:skills|plugins)|[.]agents/skills)/(?:[^ /\"]+/)*?([^ /\"*]+)/SKILL[.]md") | .[0])
          elif .type == "message" and .role == "user" and (.content | type) == "array" then
            .content[] | objects | .text | strings | select(startswith("<skill>"))
            | capture("<name>(?<n>[^<]*)</name>").n | sub("^.*:"; "")
          else empty end' ;;
    antigravity)
      [ -n "${HOME:-}" ] || return 0
      dir="$HOME/.gemini/antigravity-cli/brain"
      spec='*/.system_generated/logs/transcript_full.jsonl'
      test=(-path '*/.system_generated/logs/transcript_full.jsonl')
      keep=(-e '"tool_calls"')
      shape='.tool_calls | arrays | .[] | objects | select((.name | type) == "string")
        | "K", (select(.name == "read_file") | .args | objects | .Path | strings
                | scan("skills/([^/]+)/SKILL[.]md") | .[0])' ;;
    copilot)
      dir="${COPILOT_HOME:-${HOME:+$HOME/.copilot}}"
      [ -n "$dir" ] || return 0
      dir="$dir/session-state"
      spec=':(glob)*/events.jsonl'
      test=(-path '*/events.jsonl' ! -path '*/*/*/events.jsonl')
      keep=(-e '"session.start"' -e '"skill.invoked"')
      once=0
      shape='select((.type | type) == "string" and (.data | type) == "object")
        | "K", (select(.type == "skill.invoked") | .data.name | strings)' ;;
    *) return 0 ;;
  esac
  [ -d "$dir" ] || return 0
  walk="$(uks_walk "$1" "$dir" "${test[@]}")"
  ukf_split "$walk"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    case "$row" in
      X) partial=1 ;;
      'Z '*) zst=$((zst + 1)); [ $((UK_NOW - 10#${row#Z })) -gt "$UKS_SECONDS" ] || young=1 ;;
    esac
  done
  [ "$zst" -eq 0 ] || printf 'N\t%s Codex session files are compressed (.zst) and were not read.\n' "$zst"
  [ -z "$partial" ] || printf 'N\tSome records of %s cannot be read; "not-used" is not said for it.\n' "$1"
  [ -z "$partial$young" ] || printf 'X\n'
  {
    printf '%s\n=\n' "$walk"
    (cd "$dir" 2>/dev/null &&
      git -c grep.lineNumber=false -c grep.column=false \
        grep --no-index --no-color -z -a -h -H "${keep[@]}" -- "$spec" 2>/dev/null) |
      tr '\000' '\t' |
      jq -Rr 'split("\t") | .[0] as $f | .[1:] | join("\t") | fromjson? | objects
        | '"$shape"'
        | select(. == "K" or (. != "" and (test("[[:cntrl:]]") | not)))
        | if . == "K" then "K\t\($f)" else "U\t\($f)\t\(.)" end' 2>/dev/null
  } | awk -F'\t' -v once="$once" '
    !rec && $0 == "=" { rec = 1; next }
    !rec {
      if (substr($0, 1, 2) == "M ") {
        p = substr($0, 3); i = index(p, " "); at[substr(p, i + 1)] = substr(p, 1, i - 1) + 0
      }
      next
    }
    !($2 in at) { next }
    $1 == "K" { if (!oldest || at[$2] < oldest) oldest = at[$2]; next }
    {
      if (once && seen[$2, $3]++) next
      count[$3]++
      if (at[$2] > last[$3]) last[$3] = at[$2]
    }
    END {
      if (!oldest) exit
      printf "R\t%d\n", oldest
      for (name in count) printf "U\t%s\t%d\t%d\n", name, count[name], last[name]
    }'
}

# uks_lines TOOL -- the skill lines of TOOL.
uks_lines() {
  local t="$1" i n="${#UKS_DIR[@]}" use="" skills="" row line at
  for ((i = 0; i < n; i++)); do
    [ "${UKS_TOOL[i]}" = "$t" ] || continue
    at="$("${UKS_STAT[@]}" -L "${UKS_DIR[i]}/SKILL.md" 2>/dev/null)"
    at="${at%% *}"
    skills="$skills${UKS_LEVEL[i]}"$'\t'"$t"$'\t'"${UKS_NAME[i]}"$'\t'"${UKS_DESC[i]}"$'\t'"${at:--}"$'\t'"${UKS_DIR[i]//[[:cntrl:]]/ }"$'\t'"${UKS_ALT[i]}"$'\n'
  done
  [ -n "$skills" ] || return 0
  use="$(uks_use "$t")"
  ukf_split "$use"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    case "$row" in N$'\t'*) uk_note "${row#*$'\t'}" ;; esac
  done
  while IFS=$'\t' read -r -a line <&3; do
    uk_line skill "${line[@]}"
  done 3< <(printf '%s\n=\n%s' "$use" "$skills" | awk -F'\t' -v now="$UK_NOW" -v span="$UKS_SECONDS" '
    !list && $0 == "=" { list = 1; next }
    !list {
      if ($1 == "R") oldest = $2
      else if ($1 == "X") partial = 1
      else if ($1 == "B") bad[$2] = 1
      else if ($1 == "U") { count[$2] = $3; last[$2] = $4 }
      next
    }
    {
      name = $3; made = $5; uses = "-"; at = "-"; verdict = "unknown"
      # all names of the skill count as one
      n = split(name "\037" $7, names, "\037")
      total = 0; broken = 0
      for (i = 1; i <= n; i++) {
        k = names[i]
        if (k == "") continue
        if (k in bad) broken = 1
        total += count[k]
        if ((k in last) && (at == "-" || last[k] + 0 > at + 0)) at = last[k]
      }
      # with other names, or synced, only a record shows which one is counted
      strict = ($7 != "" || index(name, "anthropic-skills:") == 1)
      if (oldest != "") {
        uses = total
        if (at != "-" && now - at <= span) verdict = "used"
        else if (broken || made == "-" || (strict && at == "-")) verdict = "unknown"
        else if (now - made < span || now - oldest < span) verdict = "short"
        else if (!partial) verdict = "not-used"
        # a count of 0 from records that are not all read says nothing
        if (verdict == "unknown" && (uses == 0 || broken)) { uses = "-"; at = "-" }
      }
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", $1, $2, name, $4, uses, at, verdict, $6
    }' | jq -Rr 'split("\t") | .[5] |= (if . == "-" then . else tonumber | strftime("%Y-%m-%d") end) | join("\t")')
}

# uks_twice -- one name in two folders of one tool.
uks_twice() {
  local i j n="${#UKS_DIR[@]}"
  for ((j = 1; j < n; j++)); do
    for ((i = 0; i < j; i++)); do
      if [ "${UKS_TOOL[i]}" = "${UKS_TOOL[j]}" ] && [ "${UKS_NAME[i]}" = "${UKS_NAME[j]}" ]; then
        uk_line twice "${UKS_NAME[i]}" "${UKS_TOOL[i]}" "${UKS_DIR[i]}" "${UKS_DIR[j]}"
        break
      fi
    done
  done
}

# uk_skills -- the skill and twice lines.
uk_skills() {
  local t
  # shellcheck disable=SC2153 # memokit-upkeep.sh sets it
  for t in $UK_TOOLS; do uks_collect "$t"; done
  for t in $UK_TOOLS; do uks_lines "$t"; done
  uks_twice
}
