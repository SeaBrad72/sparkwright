#!/bin/sh
# kit-trust-tier2.sh — the tier-2 (managed) protection recipe names the setting that closes project hooks.
# SCOPE — proves docs/operations/kit-trust-tier2.md DOCUMENTS `allowManagedHooksOnly`; NOT that any
# managed install sets it or that a harness obeys it (declared != obeyed). Necessary, not sufficient.
# Guardrails: read-only; no network; --selftest writes only to a trap-cleaned temp dir.
# Usage: sh conformance/kit-trust-tier2.sh [--selftest]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DOC=docs/operations/kit-trust-tier2.md
MARKER=allowManagedHooksOnly

scan() {  # scan DIR -> 0 iff the recipe under DIR names the marker
  if grep -Fq "$MARKER" "$1/$DOC" 2>/dev/null; then echo "PASS: recipe lists $MARKER"; return 0
  else echo "FAIL: $MARKER absent in $1/$DOC"; return 1; fi
}

selftest() {
  fail=0
  if scan "$ROOT" >/dev/null 2>&1; then echo "PASS: real tree names the setting"; else echo "FAIL: real tree lacks the setting"; fail=1; fi
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/t/docs/operations"
  grep -vF "$MARKER" "$ROOT/$DOC" > "$tmp/t/$DOC" || true
  if scan "$tmp/t" >/dev/null 2>&1; then echo "FAIL: non-vacuity — stripping the marker still passed"; fail=1
  else echo "PASS: non-vacuity — stripping the marker fails the scan"; fi
  if [ "$fail" -eq 0 ]; then echo "kit-trust-tier2: ALL PASS"; exit 0; else echo "kit-trust-tier2: FAILURES"; exit 1; fi
}

case "${1:-}" in
  --selftest) selftest ;;
  *) if scan "$ROOT"; then echo "kit-trust-tier2: OK"; else echo "kit-trust-tier2: FAIL"; exit 1; fi ;;
esac
