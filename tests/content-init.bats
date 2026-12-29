#!/usr/bin/env bats
# core/bin/memokit-content-init.sh: inventory, backup, write-config, scaffold,
# check-lines.
load helpers

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  DIR="$BATS_TEST_TMPDIR/içerik ş klasörü"
  mkdir -p "$DIR"
  DIR="$(cd -P "$DIR" && pwd -P)"
}

init() { run "$MK_BASH" "$MK_REPO/core/bin/memokit-content-init.sh" "$@"; }

# field FILTER -- from the JSON in $output.
field() { printf '%s' "$output" | jq -r "$1"; }

# repo FILE... -- DIR as a git repo tracking the files.
repo() {
  local f
  git -C "$DIR" init -q
  for f in "$@"; do mkdir -p "$(dirname "$DIR/$f")"; printf 'x\n' > "$DIR/$f"; done
  git -C "$DIR" add -A
}

# secrets -- secret and key files in DIR.
secrets() {
  mkdir -p "$DIR/secrets"
  printf 'GIZLI-token\n' > "$DIR/secrets/token.json"
  printf 'GIZLI-env\n' > "$DIR/.env.local"
  printf 'GIZLI-pem\n' > "$DIR/a.pem"
  printf 'GIZLI-key\n' > "$DIR/b.KEY"
  printf 'GIZLI-id\n' > "$DIR/id_ed25519"
}

no_backup() { [ ! -e "$DIR/.memokit/backup" ]; }

# old_new -- backs up the given files of DIR; BK is the backup folder.
old_new() {
  init backup "$DIR" "$@"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  BK="$output"
}

@test "usage errors exit 2" {
  init
  [ "$status" -eq 2 ]
  init nope "$DIR"
  [ "$status" -eq 2 ]
  init inventory
  [ "$status" -eq 2 ]
  init inventory "$DIR/absent"
  [ "$status" -eq 2 ]
  init backup "$DIR"
  [ "$status" -eq 2 ]
  init write-config "$DIR"
  [ "$status" -eq 2 ]
  init check-lines "$DIR"
  [ "$status" -eq 2 ]
}

@test "inventory without git recommends content" {
  printf 'x\n' > "$DIR/a.js"
  init inventory "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field .git)" = false ]
  [ "$(field .sourceFiles)" = 0 ]
  [ "$(field .recommend)" = content ]
  [ "$(field .codeProject)" = false ]
  [ "$(field .configured)" = false ]
  [ "$(field '.files | length')" = 0 ]
}

@test "git repo with package.json and src/a.js recommends code" {
  repo package.json src/a.js "src/ölçüm.py"
  init inventory "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field .git)" = true ]
  [ "$(field .sourceFiles)" = 2 ]
  [ "$(field .recommend)" = code ]
}

@test "git repo without source files recommends content" {
  repo notlar.md video/a.srt
  init inventory "$DIR"
  [ "$(field .git)" = true ]
  [ "$(field .recommend)" = content ]
}

# sparse_partial -- DIR as a partial clone with a sparse index and a missing tree
# object, which "git ls-files" asks for when it expands the index.
sparse_partial() {
  local tree
  repo in/a.js out/b.js
  git -C "$DIR" -c user.name=t -c user.email=t@t commit -qm i
  git -C "$DIR" sparse-checkout set --cone --sparse-index in
  tree="$(git -C "$DIR" rev-parse HEAD:out)"
  rm -f "$DIR/.git/objects/${tree:0:2}/${tree:2}"
  git -C "$DIR" config remote.origin.url "file://$BATS_TEST_TMPDIR/absent"
  git -C "$DIR" config remote.origin.promisor true
}

# The missing tree is fetched with the command the repo config names.
@test "inventory runs no fetch command of a partial clone" {
  local ran="$BATS_TEST_TMPDIR/fetch-ran"
  sparse_partial
  git -C "$DIR" config remote.origin.uploadpack "touch '$ran'; false"
  init inventory "$DIR"
  [ "$status" -eq 0 ] || { echo "$status $output"; false; }
  [ ! -e "$ran" ]
}

# A started fetch reads fetch.bundleURI before any protocol is checked.
@test "inventory starts no fetch at all in a partial clone" {
  local v maj min
  v="$(git --version | awk '{ print $3 }')"
  IFS=. read -r maj min _ <<<"$v"
  [ "$maj" -gt 2 ] || [ "$min" -ge 45 ] || skip "git $v is older than 2.45: no GIT_NO_LAZY_FETCH"
  sparse_partial
  git -C "$DIR" config fetch.bundleURI http://127.0.0.1:9/x
  export GIT_TRACE="$BATS_TEST_TMPDIR/trace"
  init inventory "$DIR"
  [ "$status" -eq 0 ] || { echo "$status $output"; false; }
  [ -s "$GIT_TRACE" ]
  lacks "$(cat "$GIT_TRACE")" ' fetch '
  lacks "$(cat "$GIT_TRACE")" 'remote-http'
}

@test "inventory lists the known files with size and role" {
  mkdir -p "$DIR/docs" "$DIR/.memokit"
  printf 'abc\n' > "$DIR/CLAUDE.md"
  printf 'ab\n' > "$DIR/docs/STATE.md"
  printf 'a\n' > "$DIR/LESSONS.md"
  printf 'a\n' > "$DIR/docs/DECISIONS.md"
  printf 'a\n' > "$DIR/docs/HISTORY.md"
  printf 'a\n' > "$DIR/docs/other.md"
  ln -s CLAUDE.md "$DIR/AGENTS.md"
  printf '{}' > "$DIR/.memokit/config.json"
  init inventory "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field .configured)" = true ]
  [ "$(field '[.files[] | "\(.path):\(.bytes):\(.role)"] | sort | join(" ")')" = \
    "CLAUDE.md:4:claude LESSONS.md:2:lessons docs/DECISIONS.md:2:decisions docs/HISTORY.md:2:history docs/STATE.md:3:state" ]
}

@test "inventory skips the files of a linked docs folder" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  printf 'x\n' > "$BATS_TEST_TMPDIR/elsewhere/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$DIR/docs"
  init inventory "$DIR"
  [ "$(field '.files | length')" = 0 ]
}

@test "inventory lists a parent CLAUDE.md" {
  mkdir -p "$DIR/kanal"
  printf 'x\n' > "$DIR/CLAUDE.md"
  printf 'x\n' > "$DIR/kanal/AGENTS.md"
  init inventory "$DIR/kanal"
  [ "$status" -eq 0 ]
  [ "$(field '.parentRules | join(",")')" = "$DIR/CLAUDE.md" ]
}

@test "inventory stops the parent search below HOME" {
  export HOME="$DIR"
  mkdir -p "$DIR/a/b"
  printf 'x\n' > "$DIR/CLAUDE.md"
  printf 'x\n' > "$DIR/a/CLAUDE.md"
  init inventory "$DIR/a/b"
  [ "$(field '.parentRules | join(",")')" = "$DIR/a/CLAUDE.md" ]
}

@test "inventory reports a code project" {
  mkdir -p "$DIR/.claude" "$DIR/sub"
  printf '%s' "$DEFAULT_CONFIG" > "$DIR/.claude/memokit.json"
  init inventory "$DIR/sub"
  [ "$(field .codeProject)" = true ]
}

@test "backup copies the files and prints the folder" {
  mkdir -p "$DIR/docs"
  printf 'bir\n' > "$DIR/CLAUDE.md"
  printf 'iki\n' > "$DIR/docs/eski notlar.md"
  old_new CLAUDE.md "$DIR/docs/eski notlar.md"
  case "$BK" in "$DIR/.memokit/backup/init-"*) ;; *) echo "$BK"; false ;; esac
  cmp "$DIR/CLAUDE.md" "$BK/CLAUDE.md"
  cmp "$DIR/docs/eski notlar.md" "$BK/docs/eski notlar.md"
  first="$BK"
  old_new CLAUDE.md
  [ "$BK" != "$first" ]
}

@test "backup refuses secrets/token.json, .env.local and a.pem with exit 2" {
  secrets
  printf 'ok\n' > "$DIR/CLAUDE.md"
  for f in secrets/token.json .env.local a.pem b.KEY id_ed25519 SECRETS/token.json "$DIR/secrets/token.json" secrets/absent.json; do
    init backup "$DIR" CLAUDE.md "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status"; false; }
    no_backup
  done
}

@test "no output names a file inside secrets/" {
  secrets
  ln -s secrets/token.json "$DIR/masum.md"
  ln -s secrets "$DIR/klasor"
  for f in secrets/token.json secrets/absent.json masum.md klasor/token.json; do
    init backup "$DIR" "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status"; false; }
    lacks "$output" token
    lacks "$output" absent.json
    lacks "$output" GIZLI
    no_backup
  done
  init inventory "$DIR"
  lacks "$output" token
}

@test "backup refuses a symlink, a folder and a missing file" {
  printf 'ok\n' > "$DIR/CLAUDE.md"
  ln -s CLAUDE.md "$DIR/AGENTS.md"
  mkdir -p "$DIR/docs"
  for f in AGENTS.md docs absent.md; do
    init backup "$DIR" CLAUDE.md "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status"; false; }
    no_backup
  done
}

@test "backup refuses a path outside DIR" {
  printf 'ok\n' > "$DIR/CLAUDE.md"
  printf 'dis\n' > "$BATS_TEST_TMPDIR/dis.md"
  ln -s "$BATS_TEST_TMPDIR" "$DIR/yol"
  for f in "$BATS_TEST_TMPDIR/dis.md" ../dis.md yol/dis.md; do
    init backup "$DIR" CLAUDE.md "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status"; false; }
    no_backup
  done
}

@test "backup does not write through a linked .memokit" {
  printf 'ok\n' > "$DIR/CLAUDE.md"
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$DIR/.memokit"
  init backup "$DIR" CLAUDE.md
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/elsewhere")" ]
}

# source_config JSON -- a config file to hand to write-config.
source_config() { SRC="$BATS_TEST_TMPDIR/new config.json"; printf '%s' "$1" > "$SRC"; }

@test "write-config writes a valid config" {
  source_config "$DEFAULT_CONTENT_CONFIG"
  init write-config "$DIR" "$SRC"
  [ "$status" -eq 0 ]
  cmp "$SRC" "$DIR/.memokit/config.json"
}

@test "write-config: invalid config exits 4 and writes nothing" {
  for bad in '{"version":1}' 'not json' '' "$DEFAULT_CONTENT_CONFIG$DEFAULT_CONTENT_CONFIG"; do
    source_config "$bad"
    init write-config "$DIR" "$SRC"
    [ "$status" -eq 4 ] || { echo "$bad: $status"; false; }
    [ ! -e "$DIR/.memokit/config.json" ]
  done
}

@test "write-config keeps an existing config" {
  mkdir -p "$DIR/.memokit"
  printf 'eski' > "$DIR/.memokit/config.json"
  source_config "$DEFAULT_CONTENT_CONFIG"
  init write-config "$DIR" "$SRC"
  [ "$status" -eq 2 ]
  [ "$(cat "$DIR/.memokit/config.json")" = eski ]
}

@test "write-config refuses a code project" {
  source_config "$DEFAULT_CONTENT_CONFIG"
  repo a.js
  mkdir -p "$DIR/.claude" "$DIR/sub"
  printf '%s' "$DEFAULT_CONFIG" > "$DIR/.claude/memokit.json"
  for d in "$DIR" "$DIR/sub"; do
    init write-config "$d" "$SRC"
    [ "$status" -eq 2 ] || { echo "$d: $status"; false; }
    [ ! -e "$d/.memokit/config.json" ]
  done
}

@test "write-config refuses HOME and a secret source file" {
  source_config "$DEFAULT_CONTENT_CONFIG"
  export HOME="$DIR"
  init write-config "$DIR" "$SRC"
  [ "$status" -eq 2 ]
  [ ! -e "$DIR/.memokit/config.json" ]
  export HOME="$BATS_TEST_TMPDIR/home"
  cp "$SRC" "$BATS_TEST_TMPDIR/.env"
  init write-config "$DIR" "$BATS_TEST_TMPDIR/.env"
  [ "$status" -eq 2 ]
  [ ! -e "$DIR/.memokit/config.json" ]
}

@test "scaffold creates the files and reports them" {
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  for f in AGENTS.md CLAUDE.md docs/STATE.md docs/HISTORY.md docs/DECISIONS.md docs/LESSONS.md .memokit/.gitignore; do
    [ -f "$DIR/$f" ] || { echo "no $f"; false; }
    printf '%s\n' "$output" | grep -qxF "created $f"
  done
  [ "$(cat "$DIR/.memokit/.gitignore")" = "$(printf 'backup/\nsession/\nwork/')" ]
  # no config yet: the block waits for one
  lacks "$(cat "$DIR/AGENTS.md")" 'memokit:orchestrator'
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  lacks "$output" created
  printf '%s\n' "$output" | grep -qxF "kept docs/STATE.md"
}

@test "scaffold keeps an existing STATE byte for byte" {
  mkdir -p "$DIR/docs"
  printf 'eski durum ş\r\nson satır' > "$DIR/docs/STATE.md"
  cp "$DIR/docs/STATE.md" "$BATS_TEST_TMPDIR/once"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  cmp "$DIR/docs/STATE.md" "$BATS_TEST_TMPDIR/once"
  printf '%s\n' "$output" | grep -qxF "kept docs/STATE.md"
}

@test "scaffold completes an existing .gitignore" {
  mkdir -p "$DIR/.memokit"
  printf 'cache/\nbackup/' > "$DIR/.memokit/.gitignore"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$DIR/.memokit/.gitignore")" = "$(printf 'cache/\nbackup/\nsession/\nwork/')" ]
}

# configured -- DIR holds a content config.
configured() { mkdir -p "$DIR/.memokit"; printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$DIR/.memokit/config.json"; }

# block_of FILE -- the lines between the markers.
block_of() { sed -n '/^<!-- memokit:orchestrator -->$/,/^<!-- \/memokit:orchestrator -->$/p' "$1" | sed '1d;$d'; }

@test "scaffold puts the orchestrator block into AGENTS.md of a configured project, once" {
  configured
  init scaffold "$DIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  printf '%s\n' "$output" | grep -qxF 'created the orchestrator block in AGENTS.md'
  block_of "$DIR/AGENTS.md" | cmp - "$MK_REPO/core/templates/orchestrator-block.md"
  cp "$DIR/AGENTS.md" "$BATS_TEST_TMPDIR/once"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  lacks "$output" created
  printf '%s\n' "$output" | grep -qxF 'kept the orchestrator block in AGENTS.md'
  cmp "$DIR/AGENTS.md" "$BATS_TEST_TMPDIR/once"
}

@test "after backup and scaffold, AGENTS.md differs from its copy by the block only" {
  printf '# Rules\nkeep this rule\n' > "$DIR/AGENTS.md"
  init backup "$DIR" AGENTS.md
  [ "$status" -eq 0 ]
  bk="$output"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$BATS_TEST_TMPDIR/config.json"
  init write-config "$DIR" "$BATS_TEST_TMPDIR/config.json"
  [ "$status" -eq 0 ]
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  run diff "$bk/AGENTS.md" "$DIR/AGENTS.md"
  [ "$status" -eq 1 ]
  # one hunk, lines added only, and they are the block
  printf '%s\n' "${lines[0]}" | grep -qE '^2a3(,[0-9]+)?$'
  got="$(printf '%s\n' "$output" | sed -e 1d -e 's/^> //')"
  want="$(printf '\n<!-- memokit:orchestrator -->\n'; cat "$MK_REPO/core/templates/orchestrator-block.md"; printf '<!-- /memokit:orchestrator -->\n')"
  [ "$got" = "$want" ]
}

@test "scaffold on a 0.14.0 project adds work/ and the block and changes no other line" {
  configured
  mkdir -p "$DIR/docs"
  printf '# Kanal\n\neski kural ş\n' > "$DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
  for f in STATE HISTORY DECISIONS LESSONS; do printf '# %s\nmine\n' "$f" > "$DIR/docs/$f.md"; done
  printf 'backup/\nsession/\n' > "$DIR/.memokit/.gitignore"
  cp -R "$DIR" "$BATS_TEST_TMPDIR/before"
  init scaffold "$DIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run diff -r "$BATS_TEST_TMPDIR/before" "$DIR"
  # only added lines: no removed or changed one
  removed="$(printf '%s\n' "$output" | grep -E '^(<|[0-9,]+[cd][0-9,]+$|Only in)' || true)"
  [ -z "$removed" ] || { echo "$output"; false; }
  added="$(printf '%s\n' "$output" | sed -n 's/^> //p')"
  want="$(printf 'work/\n\n<!-- memokit:orchestrator -->\n'; cat "$MK_REPO/core/templates/orchestrator-block.md"; printf '<!-- /memokit:orchestrator -->\n')"
  [ "$(printf '%s\n' "$added" | LC_ALL=C sort)" = "$(printf '%s\n' "$want" | LC_ALL=C sort)" ] || { echo "$output"; false; }
}

@test "scaffold leaves a linked AGENTS.md alone with a message" {
  configured
  printf 'mine\n' > "$BATS_TEST_TMPDIR/hedef.md"
  ln -s "$BATS_TEST_TMPDIR/hedef.md" "$DIR/AGENTS.md"
  init scaffold "$DIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  printf '%s\n' "$output" | grep -qF 'AGENTS.md is a link: the orchestrator block was not added'
  [ -L "$DIR/AGENTS.md" ]
  [ "$(cat "$BATS_TEST_TMPDIR/hedef.md")" = mine ]
  [ -f "$DIR/.memokit/.gitignore" ]
}

@test "scaffold fails on broken block markers and leaves AGENTS.md" {
  configured
  printf '<!-- memokit:orchestrator -->\nx\n' > "$DIR/AGENTS.md"
  init scaffold "$DIR"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  printf '%s\n' "$output" | grep -qF 'markers are broken'
  # the ignore file is written before the block is tried
  grep -qxF 'work/' "$DIR/.memokit/.gitignore"
  [ "$(wc -l < "$DIR/AGENTS.md" | tr -d ' ')" -eq 2 ]
}

@test "the AGENTS.md template names the job folders" {
  grep -q '^- `\.memokit/work/`' "$MK_REPO/core/templates/AGENTS.md"
}

@test "scaffold does not write through a symlink" {
  ln -s "$BATS_TEST_TMPDIR/hedef.md" "$DIR/AGENTS.md"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/hedef.md" ]
  [ -L "$DIR/AGENTS.md" ]
}

@test "scaffold refuses a linked docs folder before writing anything" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$DIR/docs"
  init scaffold "$DIR"
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/elsewhere")" ]
  [ ! -e "$DIR/AGENTS.md" ]
}

@test "scaffold refuses a code project" {
  mkdir -p "$DIR/.claude"
  printf '%s' "$DEFAULT_CONFIG" > "$DIR/.claude/memokit.json"
  init scaffold "$DIR"
  [ "$status" -eq 2 ]
  [ ! -e "$DIR/AGENTS.md" ]
}

@test "template CLAUDE.md is exactly \"@AGENTS.md\"" {
  printf '@AGENTS.md\n' | cmp - "$MK_REPO/core/templates/CLAUDE.md"
}

@test "template STATE has the fixed first lines and fits" {
  f="$MK_REPO/core/templates/STATE.md"
  [ "$(sed -n 1p "$f")" = "# STATE" ]
  sed -n 2p "$f" | grep -q '^Left by: '
  sed -n 3p "$f" | grep -q '^Next step: '
  [ "$(wc -c < "$f")" -le 5120 ]
}

@test "check-lines accepts moved, retrimmed and CRLF lines" {
  printf '# Kurallar\r\n\r\n  girintili ş satır  \r\nnot\r\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  mkdir -p "$DIR/docs/alt klasör"
  printf '# Kurallar\ngirintili ş satır\n' > "$DIR/AGENTS.md"
  printf '\tnot\n' > "$DIR/docs/alt klasör/x.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -z "$output" ]
}

@test "check-lines finds one lost line and names it" {
  printf 'bir\n\nkayıp satır\nkayıp satır\nüç\n' > "$DIR/CLAUDE.md"
  : > "$DIR/bos.md"
  old_new CLAUDE.md bos.md
  printf 'bir\n' > "$DIR/AGENTS.md"
  printf 'üç\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ]
  [ "$output" = "CLAUDE.md:3: kayıp satır" ] || { echo "$output"; false; }
}

@test "check-lines accepts a dropped line" {
  printf 'bir\n  atılan satır\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  printf 'bir\n' > "$DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
  printf 'atılan satır\n' > "$BATS_TEST_TMPDIR/dropped.txt"
  init check-lines "$DIR" "$BK" "$BATS_TEST_TMPDIR/dropped.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "24001-byte AGENTS.md fails" {
  printf 'a\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  awk 'BEGIN { printf "a\n"; for (i = 0; i < 23998; i++) printf "x"; }' > "$DIR/AGENTS.md"
  [ "$(wc -c < "$DIR/AGENTS.md")" -eq 24000 ]
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 0 ]
  printf 'x' >> "$DIR/AGENTS.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ]
  printf '%s' "$output" | grep -qF 'AGENTS.md is 24001 bytes'
}

@test "check-lines never reads a secret file" {
  printf 'gizli satır\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  printf 'GIZLI-eski\n' > "$BK/a.pem"
  mkdir -p "$DIR/docs/secrets"
  printf 'gizli satır\n' > "$DIR/docs/secrets/not.md"
  printf 'x\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ]
  [ "$output" = "CLAUDE.md:1: gizli satır" ] || { echo "$output"; false; }
  printf 'gizli satır\n' > "$DIR/.env"
  init check-lines "$DIR" "$BK" "$DIR/.env"
  [ "$status" -eq 2 ]
}

@test "check-lines refuses a folder that is not a backup, and an empty one" {
  printf 'a\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$DIR"
  [ "$status" -eq 2 ]
  mkdir -p "$DIR/.memokit/backup/init-bos"
  init check-lines "$DIR" "$DIR/.memokit/backup/init-bos"
  [ "$status" -eq 2 ]
  old_new CLAUDE.md
  init check-lines "$DIR" "$BK" "$BATS_TEST_TMPDIR/absent.txt"
  [ "$status" -eq 2 ]
}

# shim NAME BODY -- a failing or interfering stand-in for a command; only
# shimmed() sees it.
shim() {
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  printf '#!/bin/sh\n%s\n' "$2" > "$BATS_TEST_TMPDIR/shim/$1"
  chmod +x "$BATS_TEST_TMPDIR/shim/$1"
}

shimmed() { run env PATH="$BATS_TEST_TMPDIR/shim:$PATH" "$MK_BASH" "$MK_REPO/core/bin/memokit-content-init.sh" "$@"; }

# lost_one -- a backup whose second line is in no kept file.
lost_one() {
  printf 'bir\nkayıp\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  printf 'bir\n' > "$DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
}

@test "check-lines refuses a dropped-lines file inside a backup" {
  lost_one
  cp "$BK/CLAUDE.md" "$BK/dropped.txt"
  mkdir -p "$DIR/.memokit/backup/baska"
  cp "$BK/CLAUDE.md" "$DIR/.memokit/backup/baska/d.txt"
  ln -s .memokit/backup "$DIR/yedek"
  for f in "$BK/CLAUDE.md" "$BK/dropped.txt" "$DIR/.memokit/backup/baska/d.txt" "$DIR/yedek/baska/d.txt"; do
    init check-lines "$DIR" "$BK" "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status $output"; false; }
  done
}

@test "check-lines fails on a NUL byte in an old, kept or dropped file" {
  printf 'bir\0 asla silme\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  printf 'bir\n' > "$DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  printf '%s' "$output" | grep -qF 'CLAUDE.md holds a NUL byte'

  printf 'bir\n' > "$BK/CLAUDE.md"
  mkdir -p "$DIR/docs"
  printf 'x\0y\n' > "$DIR/docs/n.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ]
  printf '%s' "$output" | grep -qF 'docs/n.md holds a NUL byte'

  printf 'x\n' > "$DIR/docs/n.md"
  printf 'x\0y\n' > "$BATS_TEST_TMPDIR/dropped.txt"
  init check-lines "$DIR" "$BK" "$BATS_TEST_TMPDIR/dropped.txt"
  [ "$status" -eq 6 ]
  printf '%s' "$output" | grep -qF 'dropped.txt holds a NUL byte'
}

@test "check-lines fails when a folder of the backup or of docs cannot be read" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  mkdir -p "$DIR/n" "$DIR/docs/kapalı"
  printf 'kayıp\n' > "$DIR/n/x.md"
  printf 'a\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md n/x.md
  chmod 000 "$BK/n"
  init check-lines "$DIR" "$BK"
  chmod 755 "$BK/n"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  printf '%s' "$output" | grep -qF 'memokit: cannot read'
  printf 'kayıp\n' > "$DIR/AGENTS.md"
  chmod 000 "$DIR/docs/kapalı"
  init check-lines "$DIR" "$BK"
  chmod 755 "$DIR/docs/kapalı"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  printf '%s' "$output" | grep -qF 'memokit: cannot read'
}

@test "inventory prints null bytes for an unreadable file" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  printf 'a\n' > "$DIR/CLAUDE.md"
  printf 'ab\n' > "$DIR/AGENTS.md"
  chmod 000 "$DIR/CLAUDE.md"
  init inventory "$DIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(field '[.files[] | "\(.path):\(.bytes)"] | join(" ")')" = "CLAUDE.md:null AGENTS.md:3" ]
}

@test "a linked folder or link into secrets/ is refused" {
  lost_one
  mkdir -p "$DIR/secrets"
  printf 'kayıp\n' > "$DIR/secrets/t.txt"
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$DIR/secrets/c.json"
  ln -s secrets "$DIR/k"
  ln -s secrets/c.json "$DIR/c.json"
  init check-lines "$DIR" "$BK" "$DIR/k/t.txt"
  [ "$status" -eq 2 ] || { echo "$status $output"; false; }
  for f in "$DIR/k/c.json" "$DIR/c.json"; do
    init write-config "$DIR" "$f"
    [ "$status" -eq 2 ] || { echo "$f: $status $output"; false; }
    [ ! -e "$DIR/.memokit/config.json" ]
  done
}

@test "write-config refuses a linked source file" {
  source_config "$DEFAULT_CONTENT_CONFIG"
  ln -s "$SRC" "$BATS_TEST_TMPDIR/link.json"
  init write-config "$DIR" "$BATS_TEST_TMPDIR/link.json"
  [ "$status" -eq 2 ]
  [ ! -e "$DIR/.memokit/config.json" ]
}

@test "check-lines refuses a linked dropped-lines file" {
  lost_one
  printf 'kayıp\n' > "$BATS_TEST_TMPDIR/dropped.txt"
  ln -s "$BATS_TEST_TMPDIR/dropped.txt" "$BATS_TEST_TMPDIR/link.txt"
  init check-lines "$DIR" "$BK" "$BATS_TEST_TMPDIR/link.txt"
  [ "$status" -eq 2 ]
}

@test "backup refuses an unreadable file before anything is written" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  printf 'a\n' > "$DIR/a.md"
  printf 'b\n' > "$DIR/b.md"
  chmod 000 "$DIR/b.md"
  init backup "$DIR" a.md b.md
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  no_backup
}

@test "backup tolerates a read-only file named twice" {
  printf 'a\n' > "$DIR/a.md"
  chmod 444 "$DIR/a.md"
  old_new a.md "$DIR/a.md"
  cmp "$DIR/a.md" "$BK/a.md"
}

@test "scaffold fails when .gitignore cannot be completed" {
  [ "$(id -u)" -ne 0 ] || skip "root ignores file modes"
  mkdir -p "$DIR/.memokit"
  printf 'cache/\n' > "$DIR/.memokit/.gitignore"
  chmod 444 "$DIR/.memokit/.gitignore"
  init scaffold "$DIR"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  lacks "$output" "updated .memokit/.gitignore"
  [ "$(cat "$DIR/.memokit/.gitignore")" = "cache/" ]
}

@test "a failed write removes only what this run created" {
  shim cat 'printf yarim; exit 1'
  printf 'benim\n' > "$DIR/AGENTS.md"
  shimmed scaffold "$DIR"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  [ ! -e "$DIR/CLAUDE.md" ]
  [ "$(cat "$DIR/AGENTS.md")" = benim ]
  source_config "$DEFAULT_CONTENT_CONFIG"
  shimmed write-config "$DIR" "$SRC"
  [ "$status" -eq 6 ]
  [ ! -e "$DIR/.memokit/config.json" ]
}

@test "write-config keeps a config that appears while it runs" {
  source_config "$DEFAULT_CONTENT_CONFIG"
  real_jq="$(command -v jq)"
  shim jq "mkdir -p '$DIR/.memokit'; printf baska > '$DIR/.memokit/config.json'; exec '$real_jq' \"\$@\""
  shimmed write-config "$DIR" "$SRC"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
  [ "$(cat "$DIR/.memokit/config.json")" = baska ]
  lacks "$output" "overwrite existing"
}

@test "check-lines fails when awk fails" {
  lost_one
  shim awk 'exit 2'
  shimmed check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ] || { echo "$status $output"; false; }
}

@test "a line found only in a docs file that is not Markdown is lost" {
  lost_one
  mkdir -p "$DIR/docs"
  printf 'kayıp\n' > "$DIR/docs/x.txt"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 6 ]
  [ "$output" = "CLAUDE.md:2: kayıp" ] || { echo "$output"; false; }
}

@test "check-lines ignores a byte order mark" {
  printf '\357\273\277bir\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  printf 'bir\n' > "$DIR/AGENTS.md"
  printf '@AGENTS.md\n' > "$DIR/CLAUDE.md"
  init check-lines "$DIR" "$BK"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "scaffold and write-config do not write through a linked .memokit" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$DIR/.memokit"
  init scaffold "$DIR"
  [ "$status" -eq 2 ]
  source_config "$DEFAULT_CONTENT_CONFIG"
  init write-config "$DIR" "$SRC"
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/elsewhere")" ]
}

@test "backup does not write through a linked .memokit/backup" {
  printf 'ok\n' > "$DIR/CLAUDE.md"
  mkdir -p "$DIR/.memokit" "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$DIR/.memokit/backup"
  init backup "$DIR" CLAUDE.md
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/elsewhere")" ]
}

@test "a code project at the git top above HOME is seen" {
  export HOME="$DIR"
  git -C "$DIR" init -q
  mkdir -p "$DIR/.claude" "$DIR/sub"
  printf '%s' "$DEFAULT_CONFIG" > "$DIR/.claude/memokit.json"
  init inventory "$DIR/sub"
  [ "$(field .codeProject)" = true ]
  source_config "$DEFAULT_CONTENT_CONFIG"
  init write-config "$DIR/sub" "$SRC"
  [ "$status" -eq 2 ]
}

# The DEBUG trap runs before the command that writes the content, so the rename
# falls between creating the target and writing it.
@test "a file renamed onto the target during a write survives" {
  printf 'baska\n' > "$BATS_TEST_TMPDIR/other"
  cat > "$BATS_TEST_TMPDIR/race.sh" <<EOF
set -T
trap 'case "\$BASH_COMMAND" in "cat "*) [ ! -f "$BATS_TEST_TMPDIR/other" ] || mv -f "$BATS_TEST_TMPDIR/other" "$DIR/AGENTS.md" ;; esac' DEBUG
EOF
  run env BASH_ENV="$BATS_TEST_TMPDIR/race.sh" "$MK_BASH" "$MK_REPO/core/bin/memokit-content-init.sh" scaffold "$DIR"
  [ "$status" -eq 0 ] || { echo "$status $output"; false; }
  [ ! -e "$BATS_TEST_TMPDIR/other" ]
  [ "$(cat "$DIR/AGENTS.md")" = baska ]
}

@test "check-lines does not walk docs/secrets" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  printf 'bir\n' > "$DIR/CLAUDE.md"
  old_new CLAUDE.md
  mkdir -p "$DIR/docs/Secrets/gizli-ad"
  printf 'bir\n' > "$DIR/AGENTS.md"
  chmod 000 "$DIR/docs/Secrets/gizli-ad"
  init check-lines "$DIR" "$BK"
  inner="$status $output"
  chmod 000 "$DIR/docs/Secrets"
  init check-lines "$DIR" "$BK"
  chmod 755 "$DIR/docs/Secrets"
  chmod 755 "$DIR/docs/Secrets/gizli-ad"
  [ "$inner" = "0 " ] || { echo "$inner"; false; }
  [ "$status $output" = "0 " ] || { echo "$status $output"; false; }
}

# ---- records: new projects start with the index -----------------------------

@test "scaffold: a new content project holds the bare index, and the script accepts it after the first record" {
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  cmp "$MK_REPO/core/templates/DECISIONS.md" "$DIR/docs/DECISIONS.md"
  mkdir -p "$DIR/docs/decisions"
  printf -- '---\ndate: 2026-01-02\ntopic: T\nstatus: valid\n---\n# First\n' > "$DIR/docs/decisions/2026-01-02-first.md"
  run "$MK_BASH" "$MK_REPO/core/bin/memokit-records.sh" index --dir "$DIR"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qxF -- '- [First](decisions/2026-01-02-first.md) 2026-01-02' "$DIR/docs/DECISIONS.md"
}

@test "scaffold: a content project keeps an existing decision table byte for byte" {
  mkdir -p "$DIR/docs"
  printf '| Date | Decision |\r\n| 2026-01-01 | eski karar ş |' > "$DIR/docs/DECISIONS.md"
  cp "$DIR/docs/DECISIONS.md" "$BATS_TEST_TMPDIR/table"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF 'kept docs/DECISIONS.md'
  cmp "$DIR/docs/DECISIONS.md" "$BATS_TEST_TMPDIR/table"
}

@test "scaffold: a content project with its own docs/decisions/ gets no index" {
  mkdir -p "$DIR/docs/decisions"
  printf '# mine\n' > "$DIR/docs/decisions/notes.md"
  init scaffold "$DIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF 'kept docs/decisions/ (no index written)'
  [ ! -e "$DIR/docs/DECISIONS.md" ]
}
