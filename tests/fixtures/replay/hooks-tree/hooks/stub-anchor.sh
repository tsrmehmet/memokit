#!/bin/bash
# Matcher "Bas" must not select a Bash call (the matcher is anchored).
cat > /dev/null
: > "$TMPDIR/anchor-ran"
exit 0
