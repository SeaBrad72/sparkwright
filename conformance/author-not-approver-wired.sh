#!/bin/sh
# author-not-approver-wired.sh — locks the E4e separation-of-duties FLOOR+NATIVE wiring.
# Proves (behaviour): scripts/sod-check.sh --selftest passes (the neutral logic), and each of its
#   thirteen --owner mutants (the MUT- markers) reds its named cell in the selftest.
# Locks (static): the contract doc, the GitHub reference workflow (wires sod-check.sh +
#   parses under actionlint when available), and the GitLab native-rule pointer all ship.
# Mode-blind (reads no process mode). No export-carve (all paths ship to adopters).
#   usage: sh conformance/author-not-approver-wired.sh [--selftest]
#   exit 0 = wired · 1 = a gap · 2 = bad usage. POSIX sh; dash-clean.
set -eu

ROOT="${SOD_WIRED_ROOT:-.}"
CORE="$ROOT/scripts/sod-check.sh"
DOC="$ROOT/docs/operations/separation-of-duties.md"
WF="$ROOT/docs/operations/sod-gate.github.yml"
GITLAB="$ROOT/docs/operations/gitlab-adoption.md"

check() {
  rc=0
  [ -f "$CORE" ] || { echo "FAIL: missing $CORE"; return 1; }
  sh "$CORE" --selftest >/dev/null 2>&1 || { echo "FAIL: sod-check.sh --selftest did not pass"; rc=1; }
  [ -f "$DOC" ] || { echo "FAIL: missing contract doc $DOC"; rc=1; }
  [ -f "$WF" ] || { echo "FAIL: missing reference workflow $WF"; rc=1; }
  if [ -f "$WF" ]; then
    grep -q 'sod-check.sh' "$WF" || { echo "FAIL: reference workflow does not invoke sod-check.sh"; rc=1; }
    if command -v actionlint >/dev/null 2>&1; then
      actionlint "$WF" >/dev/null 2>&1 || { echo "FAIL: reference workflow does not parse (actionlint)"; rc=1; }
    else
      echo "NOTE: actionlint absent — skipped parse-validation of $WF (not a pass of that sub-check)."
    fi
  fi
  if [ -f "$GITLAB" ]; then
    grep -q 'Prevent approval by author' "$GITLAB" || { echo "FAIL: gitlab-adoption.md missing the native SoD-rule pointer"; rc=1; }
  else
    echo "FAIL: gitlab-adoption.md missing the native SoD-rule pointer"
    rc=1
  fi
  [ "$rc" = 0 ] && echo "author-not-approver-wired: OK (FLOOR proven + GitHub/GitLab bindings present)."
  return "$rc"
}

# shellcheck disable=SC2016
selftest() {
  st=0
  d=$(mktemp -d)
  mkdir -p "$d/scripts" "$d/docs/operations"
  # a stub core that passes --selftest (the real logic is proven by sod-check's own --selftest in CI)
  # shellcheck disable=SC2016
  printf '#!/bin/sh\n[ "$1" = "--selftest" ] && { echo OK; exit 0; }\nexit 0\n' > "$d/scripts/sod-check.sh"
  chmod +x "$d/scripts/sod-check.sh"
  printf 'contract\n' > "$d/docs/operations/separation-of-duties.md"
  printf 'on: push\njobs:\n  x:\n    runs-on: ubuntu-latest\n    steps:\n      - run: sh scripts/sod-check.sh --require\n' > "$d/docs/operations/sod-gate.github.yml"
  printf 'Prevent approval by author\n' > "$d/docs/operations/gitlab-adoption.md"
  ( cd "$d" && SOD_WIRED_ROOT="$d" check ) >/dev/null 2>&1 && g=0 || g=$?
  if [ "$g" = 0 ]; then echo "selftest PASS: complete fixture -> wired"; else echo "selftest FAIL: complete fixture should pass (got $g)"; st=1; fi
  rm -f "$d/docs/operations/separation-of-duties.md"
  ( cd "$d" && SOD_WIRED_ROOT="$d" check ) >/dev/null 2>&1 && g=0 || g=$?
  if [ "$g" = 1 ]; then echo "selftest PASS: missing doc -> FAIL"; else echo "selftest FAIL: missing doc should fail (got $g)"; st=1; fi
  printf 'contract\n' > "$d/docs/operations/separation-of-duties.md"
  printf 'on: push\njobs:\n  x:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n' > "$d/docs/operations/sod-gate.github.yml"
  ( cd "$d" && SOD_WIRED_ROOT="$d" check ) >/dev/null 2>&1 && g=0 || g=$?
  if [ "$g" = 1 ]; then echo "selftest PASS: unwired workflow -> FAIL"; else echo "selftest FAIL: unwired workflow should fail (got $g)"; st=1; fi
  rm -rf "$d"
  # The thirteen --owner mutants run against the REAL sod-check.sh, not the stub above.
  _sod_mut() {  # marker sed-expr cell: the mutated copy must red that cell
    _m=$(mktemp -d)
    cp "$CORE" "$_m/base.sh"
    sed "$2" "$_m/base.sh" > "$_m/mut.sh"
    if cmp -s "$_m/base.sh" "$_m/mut.sh"; then
      echo "selftest FAIL: $1 did not apply (the marker line moved)"; st=1; rm -rf "$_m"; return 0
    fi
    _o=$(sh "$_m/mut.sh" --selftest 2>&1) && _r=0 || _r=$?
    if [ "$_r" != 0 ] && printf '%s\n' "$_o" | grep -q "^selftest FAIL: $3"; then
      echo "selftest PASS: $1 -> $3 reds"
    else
      echo "selftest FAIL: $1 survived"; st=1
    fi
    rm -rf "$_m"
  }
  _c=$(mktemp -d)
  cp "$CORE" "$_c/base.sh"
  sh "$_c/base.sh" --selftest >/dev/null 2>&1 && g=0 || g=$?
  if [ "$g" = 0 ]; then echo "selftest PASS: unmutated sod-check.sh -> selftest passes"; else echo "selftest FAIL: unmutated sod-check.sh selftest should pass (got $g)"; st=1; fi
  rm -rf "$_c"
  _sod_mut MUT-T1 '/# MUT-T1$/s/if _ow_same "\$_ow_tag" "\$_ow_owner"/if false/' sod-owner-t1-agent-is-owner
  _sod_mut MUT-T2 '/# MUT-T2$/s/\[ "\$_ow_tappst" = malformed-agent ]/false/' sod-owner-t2-malformed-agent
  _sod_mut MUT-OWNERVACUOUS '/# MUT-OWNERVACUOUS$/s/_ow_bad SOD_MODE || return \$?;/return 0;/' sod-owner-empty-ci
  _sod_mut MUT-OWNERSTATE '/# MUT-OWNERSTATE$/s/_ow_login_ok "\$2"/true/' sod-owner-state-required
  _sod_mut MUT-T3SELF '/# MUT-T3SELF$/s/"\$_ow_bag"/"$_ow_tag"/' t3-parent-declaration
  _sod_mut MUT-T3NODIFF '/# MUT-T3NODIFF$/s/_ow_differs/false/' trunk-t3-reading-differs-no-touch
  _sod_mut MUT-TFTIPONLY '/# MUT-TFTIPONLY$/s/ || \[ "\$_ow_brel" = fallback ]//' trunk-tf-either-reading
  _sod_mut MUT-T5ENFORCE '/# MUT-T5ENFORCE$/s/; return 0/; _ow_rc=1; return 0/' trunk-t5-advisory-under-enforce
  _sod_mut MUT-T4ENFORCE '/# MUT-T4ENFORCE$/s/; return 0/; _ow_rc=1; return 0/' trunk-t4-advisory-under-enforce
  _sod_mut MUT-TRUNKBOTOPEN '/# MUT-TRUNKBOTOPEN$/s/\[ "\$_ow_read" = ok ];/[ "$_ow_read" = ok ] || [ "$_ow_read" = bot-no-pr ];/' sod-owner-missing-declared-enforce
  _sod_mut MUT-MISSINGEITHER '/# MUT-MISSINGEITHER$/s/\[ "\$_ow_mode" = enforce ]/true/' sod-owner-missing-declared-observe
  _sod_mut MUT-FORCEUNDECL '/# MUT-FORCEUNDECL$/s/\[ "\$_ow_first" != 1 ] && \[ "\$_ow_brel" = error ]/false/' trunk-force-push-tip-undeclared
  _sod_mut MUT-FINDEITHER '/# MUT-FINDEITHER$/s/\[ "\$_ow_mode" = enforce ]/true/' trunk-find-observe-notice
  [ "$st" = 0 ] && echo "author-not-approver-wired --selftest: OK"
  return "$st"
}

case "${1:-}" in
  --selftest) selftest; exit $? ;;
  *) check ;;
esac
