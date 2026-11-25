#!/bin/bash
# Host side of the Tier 2 run: gates 1a 1b (macOS, here) and 2a 2b 3 (Docker).
# bash 3.2-safe. Gates run one after another; a red gate does not stop the rest.
# Usage: tools/tier2.sh --out DIR [--sha REV] [--gates 1a,1b,2a,2b,3]
# Exit: 0 all selected gates green, 1 any red, 2 bad usage or refused start.

all_gates="1a 1b 2a 2b 3"
out=""
rev=HEAD
gates_arg=""

usage() {
  echo "usage: tier2.sh --out DIR [--sha REV] [--gates 1a,1b,2a,2b,3]" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --out)
      [ $# -ge 2 ] || usage
      out=$2
      shift 2
      ;;
    --sha)
      [ $# -ge 2 ] || usage
      rev=$2
      shift 2
      ;;
    --gates)
      [ $# -ge 2 ] || usage
      gates_arg=$2
      shift 2
      ;;
    *) usage ;;
  esac
done
[ -n "$out" ] || usage

selected=" "
if [ -z "$gates_arg" ]; then
  selected=" $all_gates "
else
  old_ifs=$IFS
  IFS=,
  # shellcheck disable=SC2086
  set -- $gates_arg
  IFS=$old_ifs
  for g in "$@"; do
    case " $all_gates " in
      *" $g "*) selected="$selected$g " ;;
      *)
        echo "unknown gate id: $g" >&2
        exit 2
        ;;
    esac
  done
fi

top=$(git rev-parse --show-toplevel 2> /dev/null) || {
  echo "not inside a git checkout" >&2
  exit 2
}
sha=$(git -C "$top" rev-parse --verify --quiet "$rev^{commit}") || {
  echo "unknown sha: $rev" >&2
  exit 2
}
common=$(cd "$top" && cd "$(git rev-parse --git-common-dir)" && pwd -P) || {
  echo "cannot resolve the git common dir" >&2
  exit 2
}

case "$selected" in
  *" 1a "* | *" 1b "*)
    if [ -n "$(git -C "$top" status --porcelain --untracked-files=no)" ]; then
      echo "refused: tracked tree is dirty (macOS gates test the working tree)" >&2
      exit 2
    fi
    if [ "$sha" != "$(git -C "$top" rev-parse HEAD)" ]; then
      echo "refused: --sha $rev is not HEAD (macOS gates test the working tree)" >&2
      exit 2
    fi
    ;;
esac

mkdir -p "$out" || exit 2

# run_container IMAGE BASE MODE LOG: build the image when missing, then run.
run_container() {
  local image=$1 base=$2 mode=$3 log=$4
  if ! docker image inspect "$image" > /dev/null 2>&1; then
    echo "building $image"
    echo "building $image" >> "$log"
    docker build -f "$top/tools/Dockerfile.mk-ci" --build-arg "BASE=$base" \
      -t "$image" "$top/tools" >> "$log" 2>&1 || return 1
  fi
  docker run --rm --init -v "$common:/src.git:ro" \
    -v "$top/tools/tier2-container.sh:/tier2-container.sh:ro" \
    "$image" /bin/bash /tier2-container.sh /src.git "$sha" "$mode" >> "$log" 2>&1
}

run_gate() {
  local id=$1 log=$2
  : > "$log"
  case "$id" in
    1a) (cd "$top" && bats tests/) >> "$log" 2>&1 ;;
    1b) (cd "$top" && /bin/bash -c "trap '' PIPE; bats tests/") >> "$log" 2>&1 ;;
    2a) run_container mk-ci:24.04 ubuntu:24.04 suite "$log" ;;
    2b) run_container mk-ci:26.04 ubuntu:26.04 suite "$log" ;;
    3) run_container mk-ci:24.04 ubuntu:24.04 shellcheck "$log" ;;
  esac
}

fmt_time() {
  printf '%d:%02d' $(($1 / 60)) $(($1 % 60))
}

rows=""
red=""
for id in $all_gates; do
  case "$selected" in *" $id "*) ;; *) continue ;; esac
  log="$out/$id.log"
  echo "gate $id start"
  start=$SECONDS
  run_gate "$id" "$log"
  rc=$?
  elapsed=$(fmt_time $((SECONDS - start)))
  nok="-"
  nnot="-"
  nskip="-"
  green=0
  if [ "$id" = 3 ]; then
    if [ "$rc" -eq 0 ]; then green=1; fi
  else
    nok=$(grep -c '^ok ' "$log")
    nnot=$(grep -c '^not ok' "$log")
    nskip=$(grep -c '# skip' "$log")
    plan=$(grep -m1 '^1\.\.[0-9][0-9]*$' "$log" | sed 's/^1\.\.//')
    if [ "$rc" -eq 0 ] && [ -n "$plan" ] && [ "$nok" -eq "$plan" ] && [ "$nnot" -eq 0 ]; then
      green=1
    fi
  fi
  if [ "$green" -eq 1 ]; then
    echo "gate $id green $elapsed"
  else
    echo "gate $id red $elapsed"
    red="$red${red:+,}$id"
  fi
  rows="$rows$id | $nok | $nnot | $nskip | $elapsed | $log
"
done

{
  echo "gate | ok | not ok | skip | time | log"
  printf '%s' "$rows"
  if [ -z "$red" ]; then
    echo "result: green"
  else
    echo "result: red ($red)"
  fi
} > "$out/summary.txt"
cat "$out/summary.txt"

[ -z "$red" ]
