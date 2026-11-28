#!/usr/bin/env bats
# tools/tier2-container.sh and tools/Dockerfile.mk-ci. Stubs stand in for bats
# and shellcheck; no real docker, no real suite.
load helpers

setup() {
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/stubs" "$T/home" "$T/src/tests" "$T/src/.github/workflows"
  export HOME="$T/home"
  unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL
  export STUB_BATS_LOG="$T/bats.log"
  printf '#!/bin/sh\nprintf "%%s %%s\\n" "$PWD" "$*" > "$STUB_BATS_LOG"\nprintf "%%s\\n" "$STUB_TAP"\nexit "${STUB_RC:-0}"\n' > "$T/stubs/bats"
  printf '#!/bin/sh\nif [ "$1" = "--version" ]; then echo "ShellCheck stub"; exit 0; fi\nprintf "%%s\\n" "$*" > "$STUB_SC_LOG"\nexit "${STUB_SC_RC:-0}"\n' > "$T/stubs/shellcheck"
  chmod +x "$T/stubs/bats" "$T/stubs/shellcheck"
  export STUB_SC_LOG="$T/sc.log"
  export PATH="$T/stubs:$PATH"
  printf '@test "a" { true; }\n' > "$T/src/tests/a.bats"
  printf 'jobs:\n  x:\n    steps:\n      - name: shellcheck\n        run: shellcheck -x a.sh b.sh\n' > "$T/src/.github/workflows/ci.yml"
  git -C "$T/src" init -q
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid add -A
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid commit -q -m one
  SHA1="$(git -C "$T/src" rev-parse HEAD)"
}

@test "container suite mode clones the sha and runs bats with the TAP passed through" {
  export STUB_TAP=$'1..1\nok 1 a' STUB_RC=1
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$SHA1" suite
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "HEAD $SHA1 user $(id -un)" ]
  [[ "$output" == *"1..1"* ]] || false
  [[ "$output" == *"ok 1 a"* ]] || false
  [ "$(git config --file "$HOME/.gitconfig" user.name)" = "ci" ]
  [ "$(git config --file "$HOME/.gitconfig" user.email)" = "ci@example.invalid" ]
  [ "$(git config --file "$HOME/.gitconfig" safe.directory)" = "*" ]
  [ "$(cat "$T/bats.log")" = "$HOME/repo tests/" ]
}

@test "container suite mode checks out the given sha, not the branch tip" {
  printf 'x\n' > "$T/src/more"
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid add -A
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid commit -q -m two
  export STUB_TAP='1..0'
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$SHA1" suite
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "HEAD $SHA1 user $(id -un)" ]
}

@test "container shellcheck mode runs the CI line" {
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$SHA1" shellcheck
  [ "$status" -eq 0 ]
  [[ "$output" == *"shellcheck exit 0"* ]] || false
  [ "$(cat "$T/sc.log")" = "-x a.sh b.sh" ]
}

@test "shellcheck mode without exactly one CI line is red" {
  printf 'jobs: {}\n' > "$T/src/.github/workflows/ci.yml"
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid commit -q -am none
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$(git -C "$T/src" rev-parse HEAD)" shellcheck
  [ "$status" -eq 3 ]
  [[ "$output" == *"file set not found"* ]] || false
  printf '    run: shellcheck -x a.sh\n    run: shellcheck -x b.sh\n' > "$T/src/.github/workflows/ci.yml"
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid commit -q -am two
  export HOME="$T/home2"
  mkdir -p "$HOME"
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$(git -C "$T/src" rev-parse HEAD)" shellcheck
  [ "$status" -eq 3 ]
  [[ "$output" == *"file set not found"* ]] || false
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid rm -q .github/workflows/ci.yml
  git -C "$T/src" -c user.name=t -c user.email=t@example.invalid commit -q -m three
  export HOME="$T/home3"
  mkdir -p "$HOME"
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" "$(git -C "$T/src" rev-parse HEAD)" shellcheck
  [ "$status" -eq 3 ]
  [[ "$output" == *"file set not found"* ]]
}

@test "a bad sha exits 4" {
  run /bin/bash "$MK_REPO/tools/tier2-container.sh" "$T/src/.git" 0123456789abcdef0123456789abcdef01234567 suite
  [ "$status" -eq 4 ]
}

@test "ci.yml shellcheck line covers tools" {
  grep -qF 'tools/*.sh' "$MK_REPO/.github/workflows/ci.yml"
}

@test "ci matrix has no zsh dimension" {
  run grep -qi zsh "$MK_REPO/.github/workflows/ci.yml"
  [ "$status" -eq 1 ]
  grep -qF 'name: test (${{ matrix.os }})' "$MK_REPO/.github/workflows/ci.yml"
}

@test "Dockerfile takes BASE and no ZSH" {
  grep -qx 'ARG BASE=ubuntu:24.04' "$MK_REPO/tools/Dockerfile.mk-ci"
  grep -qxF 'FROM ${BASE}' "$MK_REPO/tools/Dockerfile.mk-ci"
  run grep -qi zsh "$MK_REPO/tools/Dockerfile.mk-ci"
  [ "$status" -eq 1 ]
  grep -qx 'USER ci' "$MK_REPO/tools/Dockerfile.mk-ci"
}

# ---- tools/tier2.sh (host side) ----

# A real temp repo with a committed copy of tools/, plus stubs for bats and docker
# that append their argv to $STUB_CALLS.
t2_setup() {
  R="$T/r"
  mkdir -p "$R/tools" "$R/tests"
  cp "$MK_REPO/tools/tier2.sh" "$MK_REPO/tools/tier2-container.sh" "$MK_REPO/tools/Dockerfile.mk-ci" "$R/tools/" 2> /dev/null || true
  printf '@test "a" { true; }\n' > "$R/tests/a.bats"
  git -C "$R" init -q
  git -C "$R" -c user.name=t -c user.email=t@example.invalid add -A
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -m one
  export STUB_CALLS="$T/calls.log"
  : > "$STUB_CALLS"
  export STUB_TAP=$'1..2\nok 1 a\nok 2 b # skip why'
  cat > "$T/stubs/bats" <<'STUB'
#!/bin/sh
printf 'bats %s\n' "$*" >> "$STUB_CALLS"
printf '%s\n' "$STUB_TAP"
exit "${STUB_RC:-0}"
STUB
  cat > "$T/stubs/docker" <<'STUB'
#!/bin/sh
printf 'docker %s\n' "$*" >> "$STUB_CALLS"
if [ "$1" = image ]; then
  case " $STUB_NOIMG " in *" $3 "*) exit 1 ;; esac
  exit 0
fi
if [ "$1" = build ]; then exit "${STUB_BUILD_RC:-0}"; fi
if [ -n "$STUB_FAIL_RUN" ]; then
  case "$*" in *"$STUB_FAIL_RUN"*) exit 1 ;; esac
fi
printf '%s\n' "$STUB_TAP"
exit "${STUB_RC:-0}"
STUB
  chmod +x "$T/stubs/bats" "$T/stubs/docker"
}

t2() {
  (cd "$R" && "$@")
}

@test "out is required" {
  t2_setup
  run t2 /bin/bash tools/tier2.sh
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_CALLS" ]
}

@test "an unknown gate id is refused" {
  t2_setup
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 1a,9z
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_CALLS" ]
}

@test "an unknown sha is refused before any gate" {
  t2_setup
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --sha nosuchrev
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_CALLS" ]
}

@test "a dirty tree is refused when a macOS gate is selected" {
  t2_setup
  printf 'changed\n' >> "$R/tests/a.bats"
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 1a
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_CALLS" ]
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2a
  [ "$status" -eq 0 ]
}

@test "a sha other than HEAD is refused for macOS gates" {
  t2_setup
  first=$(git -C "$R" rev-parse HEAD)
  printf 'x\n' > "$R/more"
  git -C "$R" -c user.name=t -c user.email=t@example.invalid add -A
  git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -m two
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --sha "$first" --gates 1b
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_CALLS" ]
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --sha "$first" --gates 2a
  [ "$status" -eq 0 ]
}

@test "all gates green prints the table and exits 0" {
  t2_setup
  run t2 /bin/bash tools/tier2.sh --out "$T/out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gate 1a start"* ]] || false
  [[ "$output" == *"gate 3 green"* ]] || false
  table=$(printf '%s\n' "$output" | sed -n '/^gate | ok/,$p')
  [ "$(printf '%s\n' "$table" | sed -n 1p)" = "gate | ok | not ok | skip | time | log" ]
  [ "$(printf '%s\n' "$table" | sed -n '2,6p' | cut -d' ' -f1 | tr '\n' ' ')" = "1a 1b 2a 2b 3 " ]
  [ "$(printf '%s\n' "$table" | sed -n '$p')" = "result: green" ]
  [[ "$(printf '%s\n' "$table" | sed -n 2p)" == "1a | 2 | 0 | 1 | "* ]] || false
  [[ "$(printf '%s\n' "$table" | sed -n 6p)" == "3 | - | - | - | "* ]] || false
  [ "$(cat "$T/out/summary.txt")" = "$table" ]
  [ -f "$T/out/1a.log" ]
  grep -qx 'bats tests/' "$STUB_CALLS"
}

@test "a red gate still runs the rest and exits 1" {
  t2_setup
  export STUB_FAIL_RUN="mk-ci:24.04 /bin/bash /tier2-container.sh /src.git $(git -C "$R" rev-parse HEAD) suite"
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2a,2b,3
  [ "$status" -eq 1 ]
  [[ "$output" == *"gate 2a red"* ]] || false
  [[ "$output" == *"result: red (2a)"* ]] || false
  grep -q 'mk-ci:26.04 .* suite' "$STUB_CALLS"
  grep -q 'mk-ci:24.04 .* shellcheck' "$STUB_CALLS"
}

@test "a truncated TAP stream is red" {
  t2_setup
  export STUB_TAP=$'1..3\nok 1 a\nok 2 b'
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2b
  [ "$status" -eq 1 ]
  [[ "$output" == *"result: red (2b)"* ]] || false
  export STUB_TAP=$'ok 1 a'
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2b
  [ "$status" -eq 1 ]
}

@test "docker mount uses the git common dir from a worktree" {
  t2_setup
  git -C "$R" worktree add -q "$T/wt" -b lane
  run /bin/bash -c "cd '$T/wt' && /bin/bash tools/tier2.sh --out '$T/out' --gates 2a"
  [ "$status" -eq 0 ]
  common=$(cd "$R/.git" && pwd -P)
  grep -q -- " -v $common:/src.git:ro " "$STUB_CALLS"
  run grep -q -- "$T/wt/.git" "$STUB_CALLS"
  [ "$status" -eq 1 ]
  grep -q -- "-v .*/wt/tools/tier2-container.sh:/tier2-container.sh:ro" "$STUB_CALLS"
}

@test "--sha short form passes the full sha to docker" {
  t2_setup
  full=$(git -C "$R" rev-parse HEAD)
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --sha "${full:0:8}" --gates 2a
  [ "$status" -eq 0 ]
  grep -q -- "/tier2-container.sh /src.git $full suite" "$STUB_CALLS"
}

@test "a missing image is built with the right args" {
  t2_setup
  export STUB_NOIMG="mk-ci:26.04"
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2a,2b
  [ "$status" -eq 0 ]
  [[ "$output" == *"building mk-ci:26.04"* ]] || false
  [ "$(grep -c '^docker build ' "$STUB_CALLS")" -eq 1 ]
  line=$(grep '^docker build ' "$STUB_CALLS")
  [[ "$line" == *"--build-arg BASE=ubuntu:26.04"* ]] || false
  lacks "$line" ZSH
  [[ "$line" == *"-t mk-ci:26.04 "* ]] || false
  [[ "$line" == *"/tools/Dockerfile.mk-ci"* ]]
}

@test "tier2 images are mk-ci:24.04 and mk-ci:26.04" {
  t2_setup
  export STUB_NOIMG="mk-ci:24.04 mk-ci:26.04"
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2a,2b,3
  [ "$status" -eq 0 ]
  grep -q '^docker image inspect mk-ci:24.04$' "$STUB_CALLS"
  grep -q '^docker image inspect mk-ci:26.04$' "$STUB_CALLS"
  grep -q -- '--build-arg BASE=ubuntu:26.04 -t mk-ci:26.04 ' "$STUB_CALLS"
  run grep -qi zsh "$STUB_CALLS"
  [ "$status" -eq 1 ]
}

@test "--gates 2b,3 runs only those, in order" {
  t2_setup
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 3,2b
  [ "$status" -eq 0 ]
  [ "$(grep -c '^docker run' "$STUB_CALLS")" -eq 2 ]
  [[ "$(grep '^docker run' "$STUB_CALLS" | sed -n 1p)" == *"mk-ci:26.04 "* ]] || false
  [[ "$(grep '^docker run' "$STUB_CALLS" | sed -n 2p)" == *"mk-ci:24.04 "* ]] || false
  run grep -q '^bats' "$STUB_CALLS"
  [ "$status" -eq 1 ]
  [ ! -e "$T/out/1a.log" ]
}

@test "out dir is created and summary rewritten" {
  t2_setup
  mkdir -p "$T/out"
  printf 'old\n' > "$T/out/2a.log"
  printf 'old\n' > "$T/out/summary.txt"
  run t2 /bin/bash tools/tier2.sh --out "$T/out/new/deep" --gates 2a
  [ "$status" -eq 0 ]
  [ -f "$T/out/new/deep/2a.log" ]
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 2a
  [ "$status" -eq 0 ]
  run grep -q '^old' "$T/out/2a.log"
  [ "$status" -eq 1 ]
  run grep -q '^old' "$T/out/summary.txt"
  [ "$status" -eq 1 ]
  [ "$(sed -n 1p "$T/out/summary.txt")" = "gate | ok | not ok | skip | time | log" ]
  [ "$(grep -c '^gate | ok' "$T/out/summary.txt")" -eq 1 ]
  grep -qx 'result: green' "$T/out/summary.txt"
}

@test "gate 3 red when the shellcheck run fails" {
  t2_setup
  export STUB_FAIL_RUN="shellcheck"
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 3
  [ "$status" -eq 1 ]
  [[ "$output" == *"gate 3 red"* ]] || false
  [[ "$output" == *"result: red (3)"* ]]
}

@test "a complete TAP stream with a non-zero bats exit is red" {
  t2_setup
  export STUB_RC=1
  run t2 /bin/bash tools/tier2.sh --out "$T/out" --gates 1a
  [ "$status" -eq 1 ]
  [[ "$output" == *"gate 1a red"* ]] || false
  [[ "$output" == *"result: red (1a)"* ]]
}
