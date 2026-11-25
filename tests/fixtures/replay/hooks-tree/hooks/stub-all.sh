#!/bin/bash
# Matcher-less stub: records that it ran, never denies.
cat > /dev/null
: > "$TMPDIR/all-ran"
exit 0
