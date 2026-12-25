#!/usr/bin/env bats
load helpers

@test "every hook sources common.sh and gates on mk_active" {
  for f in "$HOOKS"/*.sh; do
    # no hook of its own: it stands in front of them (its own gate test below)
    [ "${f##*/}" != adapter.sh ] || continue
    grep -q '^\. "$(dirname "$0")/lib/common.sh"$' "$f" || { echo "no source: $f"; false; }
    grep -q 'mk_active' "$f" || { echo "no gate: $f"; false; }
  done
}

@test "adapter.sh asks mk_active before every deny of its own" {
  # a block opens where common.sh is loaded and closes at its subshell's end
  run awk '
    /^[[:space:]]*\. "\$dir\/lib\/common\.sh"$/ { open = 1; gated = 0; blocks++ }
    open && /^[[:space:]]*mk_active \|\| exit/ { gated = 1 }
    /permissionDecision"?:"deny"/ && !(open && gated) { print "deny without mk_active: line " NR; bad = 1 }
    open && /^  \)$/ { if (!gated) { print "no mk_active: block ending at line " NR; bad = 1 }; open = 0 }
    END { if (blocks < 2) { print "common.sh loads found: " blocks + 0; bad = 1 }; exit bad }
  ' "$HOOKS/adapter.sh"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "guards check kill switch before reading config" {
  for f in guard-edit.sh guard-subagent-authority.sh; do
    a=$(grep -n 'mk_guard_off' "$HOOKS/$f" | head -1 | cut -d: -f1)
    b=$(grep -n 'mk_load_config' "$HOOKS/$f" | head -1 | cut -d: -f1)
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || { echo "order: $f"; false; }
  done
}
