#!/usr/bin/env bats
load helpers

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
}

# root DIR -- mkc_root under the OS bash.
root() { run "$MK_BASH" -c '. "$1"; mkc_root "$2"' _ "$MK_REPO/core/lib/content.sh" "$1"; }

# cfg -- load PROJ's config, then print the variables.
cfg() {
  run "$MK_BASH" -c '
    . "$1"; mkc_load_config "$2"; rc=$?
    printf "rc=%s\nERR=%s\nWARN=%s\n" "$rc" "$MKC_CONFIG_ERR" "$MKC_CONFIG_WARN"
    printf "NAME=%s\nTAG=%s\nLANG=%s\nRULES=%s\n" "$MKC_NAME" "$MKC_TAG" "$MKC_LANG" "$MKC_SHARED_RULES"
    printf "CLAUDE=%s\nCODEX=%s\n" "$MKC_LIMIT_CLAUDE" "$MKC_LIMIT_CODEX"
    printf "ANTIGRAVITY=%s\n" "$MKC_LIMIT_ANTIGRAVITY"
  ' _ "$MK_REPO/core/lib/content.sh" "$PROJ"
}

has() { printf '%s\n' "$output" | grep -qxF -- "$1" || { echo "missing: $1"; echo "$output"; return 1; }; }

# config JQ_FILTER -- PROJ's config changed by the filter.
config() { printf '%s' "$DEFAULT_CONTENT_CONFIG" | jq -c "$1" > "$PROJ/.memokit/config.json"; }

@test "root found from a subfolder" {
  mk_content_project
  mkdir -p "$PROJ/bir klasör/iki"
  root "$PROJ/bir klasör/iki"
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJ" ]
  root "$PROJ"
  [ "$output" = "$PROJ" ]
}

@test "no root without a config, or for a missing folder" {
  root "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  root "$BATS_TEST_TMPDIR/absent"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "no root at or above HOME" {
  mk_content_project
  export HOME="$PROJ/ev"
  mkdir -p "$HOME/sub"
  root "$HOME/sub"
  [ "$status" -eq 1 ]
  root "$HOME"
  [ "$status" -eq 1 ]
  export HOME="$PROJ"
  root "$PROJ/docs"
  [ "$status" -eq 1 ]
}

@test "no root at or above HOME given as a symlink" {
  mk_content_project
  mkdir -p "$PROJ/sub"
  ln -s "$PROJ" "$BATS_TEST_TMPDIR/ev-linki"
  export HOME="$BATS_TEST_TMPDIR/ev-linki"
  root "$PROJ/sub"
  [ "$status" -eq 1 ]
}

@test "a code project inside a content project keeps its own folders" {
  mk_content_project
  mkdir -p "$PROJ/app/.claude" "$PROJ/app/src"
  git -C "$PROJ/app" init -q
  printf '%s' "$DEFAULT_CONFIG" > "$PROJ/app/.claude/memokit.json"
  root "$PROJ/app"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  root "$PROJ/app/src"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  root "$PROJ"
  [ "$output" = "$PROJ" ]
  root "$PROJ/docs"
  [ "$output" = "$PROJ" ]
}

@test "a worktree-style .git file marks the top level" {
  mk_content_project
  mkdir -p "$PROJ/kanal/.memokit" "$PROJ/.claude"
  cp "$PROJ/.memokit/config.json" "$PROJ/kanal/.memokit/config.json"
  printf 'gitdir: /somewhere/else\n' > "$PROJ/.git"
  printf '%s' "$DEFAULT_CONFIG" > "$PROJ/.claude/memokit.json"
  root "$PROJ/kanal"
  [ "$status" -eq 1 ]
}

# state_file -- mkc_state_file PROJ under the OS bash.
state_file() { run "$MK_BASH" -c '. "$1"; mkc_state_file "$2"' _ "$MK_REPO/core/lib/content.sh" "$PROJ"; }

@test "state file: a regular file inside the project, else 1 or 2" {
  mk_content_project
  state_file
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJ/docs/STATE.md" ]
  mv "$PROJ/docs/STATE.md" "$PROJ/docs/OLD.md"
  state_file
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  ln -s OLD.md "$PROJ/docs/STATE.md"
  state_file
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  rm "$PROJ/docs/STATE.md"
  mkdir "$PROJ/docs/STATE.md"
  state_file
  [ "$status" -eq 2 ]
  rmdir "$PROJ/docs/STATE.md"
  mv "$PROJ/docs/OLD.md" "$PROJ/docs/STATE.md"
  mv "$PROJ/docs" "$PROJ/notlar"
  state_file
  [ "$status" -eq 1 ]
  ln -s notlar "$PROJ/docs"
  state_file
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "state file: a linked docs/ without STATE.md is 2" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mv "$PROJ/docs" "$PROJ/notlar"
  ln -s notlar "$PROJ/docs"
  state_file
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  rm "$PROJ/docs"
  ln -s "$BATS_TEST_TMPDIR/absent" "$PROJ/docs"
  state_file
  [ "$status" -eq 2 ]
}

# /etc/hosts is root's: -O follows the link, so no chown is needed.
@test "no root when config.json belongs to another user" {
  [ "$(id -u)" -ne 0 ] || skip "root owns /etc/hosts"
  mk_content_project
  rm "$PROJ/.memokit/config.json"
  ln -s /etc/hosts "$PROJ/.memokit/config.json"
  root "$PROJ"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# why DIR -- mkc_root with its reason line; run merges stderr.
why() { MKC_WHY=1 root "$1"; }

@test "no root when config.json is a link, also to an own valid config" {
  mk_content_project
  mv "$PROJ/.memokit/config.json" "$BATS_TEST_TMPDIR/own.json"
  ln -s "$BATS_TEST_TMPDIR/own.json" "$PROJ/.memokit/config.json"
  root "$PROJ"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  why "$PROJ"
  [ "$output" = "memokit: $PROJ/.memokit/config.json is a link; it is ignored." ]
}

@test "no root when .memokit is a link" {
  mk_content_project
  mv "$PROJ/.memokit" "$BATS_TEST_TMPDIR/own"
  ln -s "$BATS_TEST_TMPDIR/own" "$PROJ/.memokit"
  root "$PROJ"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  why "$PROJ"
  [ "$output" = "memokit: $PROJ/.memokit is a link; it is ignored." ]
}

# A folder of another user cannot be made without root: [ is wrapped.
@test "no root when the .memokit folder belongs to another user" {
  mk_content_project
  local wrap='
    function [ {
      case "$*" in "-O $FOREIGN ]") return 1 ;; "! -O $FOREIGN ]") return 0 ;; esac
      builtin [ "$@"
    }
    . "$1"; MKC_WHY=1 mkc_root "$2"'
  FOREIGN="$PROJ/.memokit" run "$MK_BASH" -c "$wrap" _ "$MK_REPO/core/lib/content.sh" "$PROJ"
  [ "$status" -eq 1 ]
  [ "$output" = "memokit: $PROJ/.memokit belongs to another user; it is ignored." ]
  FOREIGN=other run "$MK_BASH" -c "$wrap" _ "$MK_REPO/core/lib/content.sh" "$PROJ"
  [ "$status" -eq 0 ]
  [ "$output" = "$PROJ" ]
}

# A STATE.md of another user cannot be made without root, so the shell's [ is
# wrapped to answer "not mine" for one file.
@test "state file of another user is 2" {
  mk_content_project
  local wrap='
    function [ {
      case "$*" in "-O $FOREIGN ]") return 1 ;; "! -O $FOREIGN ]") return 0 ;; esac
      builtin [ "$@"
    }
    . "$1"; mkc_state_file "$2"'
  FOREIGN="$PROJ/docs/STATE.md" run "$MK_BASH" -c "$wrap" _ "$MK_REPO/core/lib/content.sh" "$PROJ"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  FOREIGN=other run "$MK_BASH" -c "$wrap" _ "$MK_REPO/core/lib/content.sh" "$PROJ"
  [ "$status" -eq 0 ]
}

@test "code project at the same folder wins" {
  mk_content_project
  mkdir -p "$PROJ/.claude"
  printf '%s' "$DEFAULT_CONFIG" > "$PROJ/.claude/memokit.json"
  root "$PROJ"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "code project at the git top level wins" {
  mk_content_project
  top="$PROJ"
  mkdir -p "$top/kanal/.memokit" "$top/.claude"
  cp "$top/.memokit/config.json" "$top/kanal/.memokit/config.json"
  git -C "$top" init -q
  root "$top/kanal"
  [ "$status" -eq 0 ]
  printf '%s' "$DEFAULT_CONFIG" > "$top/.claude/memokit.json"
  root "$top/kanal"
  [ "$status" -eq 1 ]
}

@test "defaults" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"}}'
  cfg
  has "rc=0"; has "ERR="; has "WARN="; has "NAME=Demo"; has "TAG=DMO"; has "LANG=en"; has "RULES="
  has "CLAUDE=300000"; has "CODEX=175000"
}

@test "set values are loaded" {
  mk_content_project
  config '.sharedRules=["../CLAUDE.md","ortak kurallar.md"] | .contextBudget={"claude":250000,"codex":150000}'
  cfg
  has "rc=0"; has "LANG=tr"; has "RULES=../CLAUDE.md"; has "ortak kurallar.md"
  has "CLAUDE=250000"; has "CODEX=150000"
}

@test "invalid" {
  mk_content_project
  local pair filter key
  for pair in '.version=2|version' '.kind="code"|kind' 'del(.project.name)|project.name' \
    '.project.tag="x"|project.tag' '.language="de"|language' '.contextBudget={"claude":"abc"}|contextBudget.claude' \
    '.contextBudget={"codex":"abc"}|contextBudget.codex' '.contextBudget=5|contextBudget' \
    '.sharedRules="x"|sharedRules' '.sharedRules=["a\nb"]|sharedRules' \
    '.contextBudget={"claude":999}|contextBudget.claude' '.contextBudget={"codex":999}|contextBudget.codex' \
    '.contextBudget={"claude":1e17}|contextBudget.claude' '.contextBudget={"codex":10000001}|contextBudget.codex' '.project="x"|project.name'; do
    filter="${pair%|*}"; key="${pair##*|}"
    config "$filter"
    cfg
    has "rc=1"; has "ERR=$key"
    has "CLAUDE=300000"; has "CODEX=175000"; has "ANTIGRAVITY=175000"
  done
  printf '{' > "$PROJ/.memokit/config.json"
  cfg
  has "rc=1"; has "ERR=parse"
  has "CLAUDE=300000"; has "CODEX=175000"; has "ANTIGRAVITY=175000"
}

@test "the antigravity limit: default, set value, and the other tools keep theirs" {
  mk_content_project
  cfg
  has "rc=0"; has "ANTIGRAVITY=175000"
  config '.contextBudget={"antigravity":150000}'
  cfg
  has "rc=0"; has "ANTIGRAVITY=150000"; has "CLAUDE=300000"; has "CODEX=175000"
  config '.contextBudget={"claude":5000,"codex":7000}'
  cfg
  has "rc=0"; has "ANTIGRAVITY=175000"; has "CLAUDE=5000"; has "CODEX=7000"
}

@test "a bad contextBudget.antigravity is refused" {
  mk_content_project
  local filter
  for filter in '.contextBudget={"antigravity":"abc"}' '.contextBudget={"antigravity":999}' \
    '.contextBudget={"antigravity":10000001}' '.contextBudget={"antigravity":1e17}'; do
    config "$filter"
    cfg
    has "rc=1"; has "ERR=contextBudget.antigravity"
  done
}

@test "config values load literally" {
  local evil="'; touch X; \$(touch X)"
  mk_content_project "$(jq -nc --arg e "$evil" '{version:1,kind:"content",project:{name:$e,tag:"DMO"},sharedRules:[$e]} + {($e):1}')"
  cd "$PROJ"
  cfg
  has "rc=0"; has "NAME=$evil"; has "RULES=$evil"; has "WARN=$evil"
  [ ! -e X ]
}

@test "unknown key" {
  mk_content_project
  config '.renk="mavi"'
  cfg
  has "rc=0"; has "ERR="; has "WARN=renk"
}

@test "roles is a known key, whatever it holds" {
  mk_content_project
  config '.roles="x"'
  cfg
  has "rc=0"; has "ERR="; has "WARN="
  lacks "$output" 'WARN=roles'
}
