#!/bin/sh
# Fixture actor for scripts/proofs/v32-proofs.sh (no model, no key). Reads one line on standard input, waits 6 seconds
# when the line contains SLOW, and answers with its own name and the line. Usage: fixture-route.sh NAME
x=$(cat)
case "$x" in
  *SLOW*) sleep 6 ;;
esac
printf '%s: %s' "$1" "$x"
