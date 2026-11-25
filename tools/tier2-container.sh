#!/bin/bash
# Container side of the Tier 2 run: clone SRC_GIT at SHA into $HOME/repo, then
# run the BATS suite or the CI shellcheck line. bash 3.2-safe.
# Usage: tier2-container.sh SRC_GIT SHA MODE      (MODE: suite | shellcheck)
# Exit: bats exit (suite); shellcheck exit (shellcheck); 3 = CI file set not
# found; 4 = clone or checkout failed; 2 = bad usage.

src=${1:-}
sha=${2:-}
mode=${3:-}
case "$mode" in
  suite | shellcheck) ;;
  *)
    echo "usage: tier2-container.sh SRC_GIT SHA suite|shellcheck" >&2
    exit 2
    ;;
esac
if [ -z "$src" ] || [ -z "$sha" ]; then
  echo "usage: tier2-container.sh SRC_GIT SHA suite|shellcheck" >&2
  exit 2
fi

git config --global user.name ci
git config --global user.email ci@example.invalid
git config --global --add safe.directory '*'

repo="$HOME/repo"
if ! git clone -q "$src" "$repo" || ! git -C "$repo" checkout -q "$sha"; then
  echo "clone or checkout failed: $sha" >&2
  exit 4
fi
cd "$repo" || exit 4

echo "HEAD $(git rev-parse HEAD) user $(id -un)"

if [ "$mode" = suite ]; then
  trap '' PIPE
  bats tests/
  exit $?
fi

shellcheck --version | sed -n 2p
ci=.github/workflows/ci.yml
count=$(grep -c '^ *run: shellcheck -x ' "$ci" 2>/dev/null)
if [ "$count" != 1 ]; then
  echo "file set not found"
  exit 3
fi
cmd=$(grep '^ *run: shellcheck -x ' "$ci" | sed 's/^ *run: //')
/bin/bash -c "$cmd"
rc=$?
echo "shellcheck exit $rc"
exit "$rc"
