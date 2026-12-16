#!/bin/bash
# Test double for bwrap: logs argv when BWRAP_LOG is set, then runs the command after --.
if [[ -n "${BWRAP_LOG:-}" ]]; then
    printf '%s\0' "$@" > "$BWRAP_LOG"
fi
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--" ]]; then
        shift
        break
    fi
    shift
done
exec "$@"
