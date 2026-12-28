#!/usr/bin/env bash
# Upkeep records, the reminder and its snooze. Sourced by memokit-upkeep.sh
# after upkeep-files.sh, whose ukf_split and ukf_main_checkout it uses;
# memokit-upkeep.sh sets UK_ROOT, UK_CONFIG and UK_NOW and runs in the C locale.
# bash 3.2-safe. Only uk_snooze writes.
# Days are local calendar days: jq turns an epoch into the date in the user's
# time zone, and a date is counted as days since 1970-01-01.

# Days without an upkeep, after a snooze and after set-up.
UKR_AGE=60
UKR_SNOOZE=14
UKR_GRACE=14
# between fields: unlike a tab, read keeps an empty field
UKR_SEP=$'\037'
# jq: a YYYY-MM-DD date as its day number; nothing for any other text
# shellcheck disable=SC2016 # $d is jq's
UKR_DAY_JQ='def day: . as $d
  | try (select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
         | strptime("%Y-%m-%d") | mktime
         | select(strftime("%Y-%m-%d") == $d) | . / 86400 | floor) catch empty;'

# ukr_files DIR -- appends the records of DIR to UKR_FILES, DIR to UKR_HIDDEN
# when it cannot be read, and to UKR_BAD_FILES a record that cannot.
ukr_files() {
  local f name
  if [ -d "$1" ] && { [ ! -r "$1" ] || [ ! -x "$1" ]; }; then
    UKR_HIDDEN[${#UKR_HIDDEN[@]}]="$1"
    return 0
  fi
  for f in "$1"/*.md; do
    name="${f##*/}"
    [[ "$name" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(-[0-9]+)?\.md$ ]] || continue
    if [ ! -f "$f" ]; then UKR_BAD_FILES[${#UKR_BAD_FILES[@]}]="$f is not a regular file"
    elif [ ! -r "$f" ]; then UKR_BAD_FILES[${#UKR_BAD_FILES[@]}]="$f cannot be read"
    elif [ ! -s "$f" ]; then UKR_BAD_FILES[${#UKR_BAD_FILES[@]}]="$f is empty"
    else UKR_FILES[${#UKR_FILES[@]}]="$f"
    fi
  done
}

# ukr_fields ROW -- sets UKR_F: the fields of a row, empty ones kept (a last
# empty one is left out).
ukr_fields() {
  local IFS="$UKR_SEP"
  set -f
  # shellcheck disable=SC2206 # split at UKR_SEP, globbing off
  UKR_F=($1)
  set +f
}

# ukr_parse FILE... -- per file one "H index front date namedate model status
# crlf unclosed" line, after a "T index number state place project badline" line
# per trial (badline: of a project line in another form, else empty) and an
# "O index line" line per trial heading in another form. Nothing inside a fence
# is read.
ukr_parse() {
  awk -v sep="$UKR_SEP" '
    function clean(v) {
      gsub(/[[:cntrl:]]/, " ", v); sub(/^ +/, "", v); sub(/ +$/, "", v)
      return v
    }
    function trial() {
      if (num != "") print "T" sep idx sep num sep state sep place sep project sep bad
      num = ""
    }
    function record() {
      if (!idx) return
      trial()
      name = file
      sub(/^.*\//, "", name)
      print "H" sep idx sep (front == 2) sep date sep substr(name, 1, 10) sep model sep status sep crlf sep (open != "")
    }
    FNR == 1 {
      record()
      idx++; file = FILENAME
      front = 0; crlf = 0; open = ""; num = ""; date = ""; model = ""; status = ""
      sub(/^\357\273\277/, "")
    }
    { if (sub(/\r$/, "")) crlf = 1 }
    FNR == 1 { if ($0 ~ /^---[ \t]*$/) { front = 1; next } }
    front == 1 {
      if ($0 ~ /^---[ \t]*$/) front = 2
      else if (index($0, "date:") == 1) date = clean(substr($0, 6))
      else if (index($0, "model:") == 1) model = clean(substr($0, 7))
      else if (index($0, "status:") == 1) status = clean(substr($0, 8))
      next
    }
    front != 2 { next }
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
    /^##? / { trial() }
    /^## Trial [0-9]+:/ {
      s = substr($0, 10)
      num = s; sub(/:.*/, "", num)
      state = s; sub(/^[0-9]+:/, "", state); state = clean(state)
      place = ""; project = ""; bad = ""
      next
    }
    tolower($0) ~ /^[ \t]*#+[ \t]*trial[ \t]*[0-9]/ {
      trial()
      print "O" sep idx sep FNR
      next
    }
    num != "" && place == "" && /^- place:/ {
      place = clean(substr($0, 9))
      gsub(/`/, "", place)
    }
    num != "" && bad == "" && project == "" {
      s = tolower($0)
      sub(/^[ \t]*([-*+>]|[0-9]+[.)])?/, "", s)
      gsub(/[ \t*_`]/, "", s)
      if (s ~ /^project:/) {
        v = ""
        if ($0 ~ /^- project:/) {
          v = substr($0, 11)
          gsub(/`/, "", v)
          v = clean(v)
          sub(/\/+$/, "", v)
        }
        if (v == "") bad = FNR
        else project = v
      }
    }
    END { record() }
  ' "$@"
}

# ukr_read MODEL DIR... -- reads the records of the folders into UKR_ROWS:
#   N day date                                   today
#   M model                                      MODEL, made comparable
#   H index front day date badDate model status crlf unclosed
#   T index number state place project badline
#   O index line
# day and date are those of the front matter, else of the file name, else empty;
# a date more than one day after today is neither (a flight west leaves one day).
# badDate: 0 none, 1 unreadable, 2 more than one day after today.
# Returns 1 when jq or UK_NOW cannot be used.
ukr_read() {
  local model="$1" dir
  shift
  UKR_FILES=() UKR_BAD_FILES=() UKR_HIDDEN=()
  for dir in "$@"; do ukr_files "$dir"; done
  UKR_ROWS="$(
    { [ ${#UKR_FILES[@]} -eq 0 ] || ukr_parse "${UKR_FILES[@]}"; } |
      jq -Rrn --arg now "$UK_NOW" --arg model "$model" --arg sep "$UKR_SEP" "$UKR_DAY_JQ"'
        def id: ascii_downcase | gsub("\\[[^\\]]*\\]"; "") | gsub("^\\s+|\\s+$"; "")
          | gsub("[ .]+"; "-") | sub("^claude-"; "") | sub("-[0-9]{8}$"; "");
        ($now | tonumber | strflocaltime("%Y-%m-%d")) as $today
        | ($today | day) as $now_day
        | (["N", $now_day, $today], ["M", ($model | id)],
           (inputs | split($sep)
            | if .[0] != "H" then .
              else . as [$h, $i, $front, $date, $name, $m, $status, $crlf, $unclosed]
                | (first($date | day) // null) as $own
                | (if $own == null then 1 elif $own > $now_day + 1 then 2 else 0 end) as $bad
                | (if $bad == 0 then $date else $name end) as $used
                | (first($used | day | select(. <= $now_day + 1)) // null) as $day
                | [$h, $i, $front, $day, (if $day == null then "" else $used end),
                   $bad, ($m | id), $status, $crlf, $unclosed]
              end))
        | map(. // "" | tostring) | join($sep)' 2>/dev/null
  )"
  case "$UKR_ROWS" in N"$UKR_SEP"*) return 0 ;; esac
  return 1
}

# ukr_here PROJECT -- the "- project:" line of a trial names this project: its
# root, or the main checkout, as a trial in a MEMORY.md is written. The latter is
# worked out once, into UKR_MAIN of uk_trials.
ukr_here() {
  [ "$1" != "$UK_ROOT" ] || return 0
  case "$1" in /*) [ -d "$1" ] || return 1 ;; *) return 1 ;; esac
  [ ! "$1" -ef "$UK_ROOT" ] || return 0
  [ -n "$UKR_MAIN" ] || UKR_MAIN="$(ukf_main_checkout)"
  [ "$1" -ef "$UKR_MAIN" ]
}

# uk_trials -- the running trials of the open records, of the project and of the
# user: "trial record number date place". A trial of the user's records that
# names another project is only counted: nothing of that project is printed.
uk_trials() {
  local kind i front day date bad model status crlf unclosed file n row user=""
  local num=() state=() place=() project=() badline=() odd=() count=0 odds=0 others=0
  local dirs UKR_MAIN=""
  dirs=("$UK_ROOT/docs/upkeep")
  if [ -n "${HOME:-}" ]; then user="$HOME/.memokit/upkeep"; dirs[1]="$user"; fi
  if ! ukr_read '' "${dirs[@]}"; then
    uk_note 'The upkeep records could not be read; open trials are not listed.'
    return 0
  fi
  for ((n = 0; n < ${#UKR_HIDDEN[@]}; n++)); do
    uk_note "${UKR_HIDDEN[n]} cannot be read; its upkeep records are not counted."
  done
  for ((n = 0; n < ${#UKR_BAD_FILES[@]}; n++)); do
    uk_note "${UKR_BAD_FILES[n]}; it is not counted as an upkeep record."
  done
  ukf_split "$UKR_ROWS"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    ukr_fields "$row"
    kind="${UKR_F[0]:-}" i="${UKR_F[1]:-}" front="${UKR_F[2]:-}" day="${UKR_F[3]:-}"
    date="${UKR_F[4]:-}" bad="${UKR_F[5]:-}" model="${UKR_F[6]:-}" status="${UKR_F[7]:-}"
    crlf="${UKR_F[8]:-}" unclosed="${UKR_F[9]:-}"
    case "$kind" in
      T)
        # the fields of a T row: index number state place project badline
        num[count]="$front"; state[count]="$day"; place[count]="$date"; project[count]="$bad"
        badline[count]="$model"
        count=$((count + 1))
        continue ;;
      O) odd[odds]="$front"; odds=$((odds + 1)); continue ;;
      H) ;;
      *) continue ;;
    esac
    file="${UKR_FILES[i - 1]}"
    if [ "$front" != 1 ]; then
      uk_note "$file has no front matter; it is not counted as an upkeep record."
    elif [ -z "$date" ]; then
      if [ "$bad" = 2 ]; then
        uk_note "$file has a date after today; it is not counted as an upkeep record."
      else
        uk_note "$file has no date that can be read; it is not counted as an upkeep record."
      fi
    else
      [ "$bad" != 1 ] || uk_note "$file has a bad date; the one of its name is used."
      [ "$bad" != 2 ] || uk_note "$file has a date after today; the one of its name is used."
      [ "$crlf" != 1 ] || uk_note "$file has CRLF line ends."
      [ "$unclosed" != 1 ] || uk_note "$file has a fence that is never closed; trials below it are not read."
      case "$status" in
        open)
          for ((n = 0; n < odds; n++)); do
            uk_note "$file: line ${odd[n]} looks like a trial heading but is not \"## Trial N: state\"; it is not read."
          done
          for ((n = 0; n < count; n++)); do
            case "${state[n]}" in
              running)
                if [ -n "$user" ] && [ "${file%/*}" = "$user" ] && [ -n "${badline[n]}" ]; then
                  uk_note "$file: line ${badline[n]} is not a \"- project: PATH\" line; its trial is not listed."
                  others=$((others + 1))
                elif [ -n "$user" ] && [ "${file%/*}" = "$user" ] && [ -n "${project[n]}" ] &&
                   ! ukr_here "${project[n]}"; then
                  others=$((others + 1))
                else
                  uk_line trial "$file" "${num[n]}" "$date" "${place[n]:--}"
                fi ;;
              restored|closed) ;;
              *) uk_note "$file: trial ${num[n]} has no known state (running, restored or closed)." ;;
            esac
          done ;;
        closed) ;;
        *) uk_note "$file has no known status (open or closed); its trials are not listed." ;;
      esac
    fi
    num=() state=() place=() project=() badline=() odd=() count=0 odds=0
  done
  if [ "$others" -eq 1 ]; then
    uk_note '1 running trial of another project is not listed; it counts towards the five.'
  elif [ "$others" -gt 1 ]; then
    uk_note "$others running trials of other projects are not listed; they count towards the five."
  fi
}

# ukr_snooze_file -- sets UKR_SNOOZE_FILE; returns 1 without HOME.
ukr_snooze_file() {
  [ -n "${HOME:-}" ] || return 1
  UKR_SNOOZE_FILE="$HOME/.memokit/upkeep/snooze/$(uk_slug "$UK_ROOT")"
}

# ukr_day DATE -- prints the day number of DATE, or returns 1.
ukr_day() {
  jq -ern --arg d "$1" "$UKR_DAY_JQ"' $d | day' 2>/dev/null
}

# ukr_set_up -- prints the day the project was set up: of the first commit of
# its config, without one of the config's modification time.
ukr_set_up() {
  local at
  # a partial clone must not fetch; a failed log gives no date
  at="$(GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL='' GIT_OPTIONAL_LOCKS=0 git --literal-pathspecs \
    -C "$UK_ROOT" -c core.fsmonitor=false -c log.showSignature=false \
    log --format=%ct -- "${UK_CONFIG#"$UK_ROOT"/}" 2>/dev/null)" || at=""
  # the oldest is the last one
  at="${at##*$'\n'}"
  # GNU first: its "stat -f" means something else
  [ -n "$at" ] || at="$(stat -c %Y -- "$UK_CONFIG" 2>/dev/null || stat -f %m -- "$UK_CONFIG" 2>/dev/null)"
  [ -n "$at" ] || return 1
  ukr_day "$(jq -rn --arg at "$at" '$at | tonumber | strflocaltime("%Y-%m-%d")' 2>/dev/null)"
}

# ukr_due MODEL -- the body of uk_due.
ukr_due() {
  local kind i front day date model row
  local today="" id="" last_day="" last="-" known="" until="" set_up
  ukr_read "$1" "$UK_ROOT/docs/upkeep" || return 0
  [ ${#UKR_HIDDEN[@]} -eq 0 ] || return 0
  ukf_split "$UKR_ROWS"
  for row in ${UKF_LINES[@]+"${UKF_LINES[@]}"}; do
    ukr_fields "$row"
    kind="${UKR_F[0]:-}" i="${UKR_F[1]:-}" front="${UKR_F[2]:-}" day="${UKR_F[3]:-}"
    date="${UKR_F[4]:-}" model="${UKR_F[6]:-}"
    case "$kind" in
      N) today="$i" ;;
      M) id="$i" ;;
      H)
        { [ "$front" = 1 ] && [ -n "$date" ]; } || continue
        if [ -z "$last_day" ] || [ "$day" -gt "$last_day" ]; then last_day="$day"; last="$date"; fi
        [ "$model" != "$id" ] || known=1 ;;
    esac
  done
  if ukr_snooze_file && [ -f "$UKR_SNOOZE_FILE" ] && [ -r "$UKR_SNOOZE_FILE" ]; then
    IFS= read -r until < "$UKR_SNOOZE_FILE"
    until="$(ukr_day "${until%$'\r'}")" && [ "$until" -gt "$today" ] && return 0
  fi
  if [ -z "$last_day" ]; then
    set_up="$(ukr_set_up)" && [ $((today - set_up)) -lt "$UKR_GRACE" ] && return 0
    uk_line due first -
  elif [ -n "$id" ] && [ -z "$known" ]; then
    uk_line due model "$last"
  elif [ $((today - last_day)) -ge "$UKR_AGE" ]; then
    uk_line due age "$last"
  fi
}

# uk_due MODEL -- one line when an upkeep is due. It runs at every resume:
# trouble is silent and nothing is written.
uk_due() {
  ukr_due "$1" 2>/dev/null
  return 0
}

# uk_snooze -- silences the reminder for UKR_SNOOZE days.
uk_snooze() {
  local until
  until="$(jq -rn --arg now "$UK_NOW" --argjson days "$UKR_SNOOZE" "$UKR_DAY_JQ"'
    $now | tonumber | strflocaltime("%Y-%m-%d")
    | (day + $days) * 86400 | strftime("%Y-%m-%d")' 2>/dev/null)"
  [ -n "$until" ] || die 4 'the date cannot be worked out'
  ukr_snooze_file || die 4 'HOME is not set; the reminder cannot be silenced'
  if [ -L "$UKR_SNOOZE_FILE" ] || { [ -e "$UKR_SNOOZE_FILE" ] && [ ! -f "$UKR_SNOOZE_FILE" ]; }; then
    die 4 "$UKR_SNOOZE_FILE is a link or not a file; it is not written"
  fi
  { mkdir -p "${UKR_SNOOZE_FILE%/*}" && printf '%s\n' "$until" > "$UKR_SNOOZE_FILE"; } 2>/dev/null ||
    die 4 "$UKR_SNOOZE_FILE cannot be written"
}
