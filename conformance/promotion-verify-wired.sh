#!/bin/sh
# promotion-verify-wired.sh — regression-lock for the approve->execute->log integrity check
# (scripts/promotion-verify.sh). Proves the `check` mode is WIRED and NON-VACUOUS: a shipped ref /
# tag whose content does NOT carry the approved-sha MUST fail (exit 1); a bound record must never
# perturb the approved tree (tree-invariant); and the derived assurance label can never overclaim.
# Part of the Proportional Promotion Contract (docs/governance/promotion-contract.md), KW1 . D2.
#   sh conformance/promotion-verify-wired.sh [--selftest]
# Exit: 0 = ok . 1 = drift/vacuity . 2 = usage. POSIX sh; dash-clean.
#
# HONEST CEILING: this lock proves the INTEGRITY check works (shipped==approved is gateable), that
# the record BINDS tree-invariantly (git notes, not an in-tree file), and that the assurance label
# is HONEST (an unsigned commit can never be [signed: gpg]). It does NOT prove the agent actually
# ran it, nor that it waited for an explicit GO (`never-infer` is FLOOR discipline, un-gateable),
# nor that the note is tamper-evident (notes BIND, they do not AUTHENTICATE). It proves the
# gateable half only.
set -eu

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
VERIFY="$SCRIPT_DIR/promotion-verify.sh"                 # co-located (scratchpad authoring)
[ -f "$VERIFY" ] || VERIFY="$SCRIPT_DIR/../scripts/promotion-verify.sh"   # installed layout

# Build a throwaway git fixture exercising TREE-EQUALITY (shipped==approved = exact content match),
# the guarantee that neither false-FAILS a squash merge nor false-PASSES a revert / extra content.
#   BASE     — trunk root (VERSION 1.0.0, f.txt="a")
#   APPROVED — the reviewed feature tip (BASE + "b"); its tree is the approval fingerprint
#   SQUASH   — trunk after `git merge --squash` of the feature (NEW sha, NO ancestry link to
#              APPROVED) whose tree EQUALS APPROVED's tree  ← the squash-and-merge shape
#   v1.0.0   — correct tag ON the squash tip (tree==APPROVED, VERSION matches)
#   EXTRA    — SQUASH + one unapproved commit on top (tree now DIFFERS ← equality, not containment)
#   RC       — SQUASH + VERSION bump to 2.0.0, tagged v2.0.0 (tree/VERSION differ from APPROVED)
#   REVERT   — a lineage where APPROVED IS an ancestor (ancestry would FALSE-PASS) then reverted,
#              restoring BASE's tree ← tree equality correctly FAILS it
#   SIDE     — a divergent branch never merged to trunk (missing content)
# The GO record is bound as a git NOTE (refs/notes/promotions) on the approved-sha — NOT written into
# the tree — so recording it can never change what `check` compares (the tree-invariance property).
# The repo lives at $D/repo; sentinels ($D/.*) live OUTSIDE the work-tree so `git add`/checkout
# can never sweep them into a commit or delete them on branch switch.
build_fixture() {
  D="$1"; R="$D/repo"
  (
    set -e
    mkdir -p "$R"; cd "$R"
    git init -q
    git config user.email tester@example.com
    git config user.name  tester
    git config commit.gpgsign false
    printf '1.0.0\n' > VERSION
    printf 'a\n' > f.txt
    git add VERSION f.txt; git commit -qm base           # BASE (VERSION 1.0.0)
    git rev-parse --abbrev-ref HEAD > "$D/.TRUNK"         # the trunk branch name
    git rev-parse HEAD > "$D/.BASE"

    git checkout -q -b feat                               # the reviewed feature branch, off BASE
    printf 'b\n' >> f.txt
    git add f.txt; git commit -qm approved               # APPROVED = the reviewed tip (tree TA)
    git rev-parse HEAD > "$D/.APPROVED"

    git checkout -q "$(cat "$D/.TRUNK")"                  # back on trunk (still at BASE)
    git merge --squash feat >/dev/null 2>&1              # squash: stages the change, no commit yet
    git commit -qm 'squash-merge feat'                   # SQUASH: NEW sha, tree == TA, NOT desc. of APPROVED
    git rev-parse HEAD > "$D/.SQUASH"
    git tag v1.0.0                                       # correct tag on the squash tip

    git checkout -q -b extra "$(cat "$D/.SQUASH")"        # extra unapproved content rides on top
    printf 'c\n' >> f.txt
    git add f.txt; git commit -qm 'extra unapproved'     # EXTRA: tree DIFFERS from APPROVED
    git rev-parse HEAD > "$D/.EXTRA"

    git checkout -q -b rc "$(cat "$D/.SQUASH")"           # RC lane: bump VERSION, tag v2.0.0
    printf '2.0.0\n' > VERSION
    git add VERSION; git commit -qm 'rc bump'            # RC: VERSION 2.0.0 (tree differs)
    git rev-parse HEAD > "$D/.RC"
    git tag v2.0.0

    git checkout -q -b merged "$(cat "$D/.APPROVED")"     # APPROVED is the tip -> genuinely an ancestor
    git revert --no-edit HEAD >/dev/null 2>&1            # revert restores BASE's tree
    git rev-parse HEAD > "$D/.REVERT"

    git checkout -q -b side "$(cat "$D/.BASE")"           # divergent, never merged to trunk
    printf 'x\n' >> f.txt
    git add f.txt; git commit -qm side                  # SIDE = missing content
    git rev-parse HEAD > "$D/.SIDE"

    # DSG: a design commit on its own branch off BASE (SWAS-944). `record --gate design` refuses a basis the approved
    # commit does not track and touch, so the design-GO cells record here; APP's tree is unchanged by it.
    git checkout -q -b dsg "$(cat "$D/.BASE")"
    mkdir -p docs/architecture
    {
      printf '# Fixture design\n\n'
      printf 'This design describes the fixture change in several real lines so it is more than a stub.\n'
      printf 'It states the problem: the record step must bind a design GO to a design file that exists.\n'
      printf 'It states the approach: the approved commit adds this file, so the GO names a tracked artifact.\n'
      printf 'It states the trade-off: one extra branch in the fixture, no change to any other commit.\n'
      printf 'It states the test: record on this commit succeeds, record on a commit without it is refused.\n'
    } > docs/architecture/x-design.md
    git add docs/architecture/x-design.md; git commit -qm 'design'
    git rev-parse HEAD > "$D/.DSG"

    git checkout -q "$(cat "$D/.TRUNK")"                  # leave the work-tree on the clean squash tip
  )
}

# SWAS-1291 P3a (S8a): promotion-verify.sh now judges `record` (without --no-push), `sync` and `land` and re-checks before each push.
# Its fixtures' remotes are LOCAL paths, which the real lib calls `contributor unverified url`, so every cell runs the gate from a
# scripts-dir COPY beside a STUB lib (kit_mode_stub_lib: only the final answer is fixed; step 0, the re-check and the probe prep stay
# real) plus the lib's fixture-only URL relaxation (the line ending MUT-PATHURL-FIXTURE), as board-claim's selftest does.
# pv_mkscripts <real scripts dir> <dest root> <adopted|contributor-definite> [strict]: <dest>/scripts is a copy of the real scripts dir
# with the lib replaced by the stub; every other top-level entry of the real root is symlinked in, so the layout facts the gate reads
# (conformance/ci-gate-state.sh, .github/workflows/ci.yml, .kit/) stay visible.
pv_mkscripts() {
  _pm_src="$1"; _pm_dst="$2"
  mkdir -p "$_pm_dst/scripts" || return 1
  cp -R "$_pm_src/." "$_pm_dst/scripts/" || return 1
  _pm_root="$(cd -- "$_pm_src/.." && pwd)"
  for _pm_e in "$_pm_root"/* "$_pm_root"/.[!.]*; do
    [ -e "$_pm_e" ] || [ -L "$_pm_e" ] || continue
    _pm_b="$(basename "$_pm_e")"
    [ "$_pm_b" = scripts ] && continue
    [ -e "$_pm_dst/$_pm_b" ] || ln -s "$_pm_e" "$_pm_dst/$_pm_b" || return 1
  done
  [ -f "$_pm_src/kit-mode-lib.sh" ] || return 0
  # shellcheck source=/dev/null
  ( . "$_pm_src/kit-mode-lib.sh"; kit_mode_stub_lib "$_pm_src/kit-mode-lib.sh" "$_pm_dst/scripts/lib.stub" "$3" ) || return 1
  if [ "${4:-}" = strict ]; then
    mv "$_pm_dst/scripts/lib.stub" "$_pm_dst/scripts/kit-mode-lib.sh"
  else
    sed '/# MUT-PATHURL-FIXTURE$/s/.*/  return 0   # fixture only/' "$_pm_dst/scripts/lib.stub" > "$_pm_dst/scripts/kit-mode-lib.sh" \
      && rm -f "$_pm_dst/scripts/lib.stub"
  fi
}

# ⚠️ EVERY `record` BELOW THAT IS NOT A LEDGER-SYNC LEG PASSES `--no-push`, and that is not
# decoration. Since RECORD-FETCHES-AND-PUSHES-LEDGER, `record` is a transaction that fetches the
# ledger from `origin` first and REFUSES when it cannot read it — and this $R fixture is a bare
# `git init` with no remote at all, which is precisely the unreachable case. `--no-push` is the
# labelled offline escape those legs are entitled to: they are testing the note's CONTENT (shape,
# sanitising, projections), not its publication, which the ledger-sync legs at the end own.
selftest() {
  st=0
  # The shell the producer runs under: default `sh` (bash on macOS, dash on Debian CI). PROMOTION_VERIFY_SHELL=dash
  # runs every leg of the producer under dash on any host (dash's `echo` expands \0NNN — the A5 class).
  VSH="${PROMOTION_VERIFY_SHELL:-sh}"
  case "$VSH" in sh|dash|bash) ;; *) echo "FAIL: PROMOTION_VERIFY_SHELL must be sh|dash|bash (got '$VSH')"; return 1 ;; esac
  # SWAS-1291 P3a (S8a): the gate under test is a COPY of the scripts dir beside the adopted stub lib (see pv_mkscripts). PV_REAL keeps the
  # real gate for the PV cells that build their own copies (definite answer, strict URL, mutants).
  PV_REAL="$(cd -- "$(dirname "$VERIFY")" && pwd)"
  # The fixture root D is made HERE (the line that used to make it below no longer does) and PV_ROOT lives inside it, so whatever removes D at the
  # end of the selftest removes the copies too: no trap of mine to be overridden by a later one.
  D="$(mktemp -d)"; PV_ROOT="$D/pvroot"; mkdir -p "$PV_ROOT"
  pv_mkscripts "$PV_REAL" "$PV_ROOT/adopted" adopted || { echo "FAIL: could not build the stub-lib scripts copy"; return 1; }
  VERIFY="$PV_ROOT/adopted/scripts/promotion-verify.sh"
  # SWAS-537 fix round 2: the evidence leg reads its layout at TWO locations (the gate's own checkout AND the repository it runs in), so a
  # fixture repository that a gate in a kit layout runs in must carry the same two facts (conformance/ci-gate-state.sh, and a `gate:` job in
  # .github/workflows/ci.yml); an adopter-looking one carries neither. Written untracked and listed in info/exclude: no cell sees a dirty tree.
  fx_layout() {  # <repo dir> <decider 0|1> <gate-job 0|1> [<marker 0|1> = the decider's: conformance/adopter-census.sh, the kit-only third fact (SWAS-641)]
    mkdir -p "$1/conformance" "$1/.github/workflows"
    rm -f "$1/conformance/ci-gate-state.sh" "$1/conformance/adopter-census.sh"
    if [ "$2" = 1 ]; then : > "$1/conformance/ci-gate-state.sh"; fi
    if [ "${4:-$2}" = 1 ]; then : > "$1/conformance/adopter-census.sh"; fi
    if [ "$3" = 1 ]; then printf 'jobs:\n  gate:\n    runs-on: x\n  changes:\n    needs: gate\n' > "$1/.github/workflows/ci.yml"
    else printf 'jobs:\n  changes:\n    runs-on: x\n' > "$1/.github/workflows/ci.yml"; fi
    _fx_ex="$(git -C "$1" rev-parse --git-path info/exclude)"
    case "$_fx_ex" in /*) ;; *) _fx_ex="$1/$_fx_ex" ;; esac
    mkdir -p "$(dirname "$_fx_ex")"
    printf '/conformance/ci-gate-state.sh\n/conformance/adopter-census.sh\n/.github/workflows/ci.yml\n' >> "$_fx_ex"
  }
  # SWAS-537 fix round 3: the general land/trace fixtures plant the layout of the gate copy UNDER TEST, never a fixed kit one. In the
  # exported, adopter-shaped tree conformance/ci-gate-state.sh and the workflow are export-ignored, so the gate reads adopter at its own
  # checkout; a repository planted kit would be a layout-mismatch and every land would refuse. Read the two facts the way the gate does
  # (pv_ev_lay_of): <root> -> "<decider 0|1> <marker 0|1> <gate-job 0|1>". The cells that assert an evidence refusal or a FLAG only exist on a kit tree.
  fx_facts() {
    _ffd=0; _ffm=0; _ffg=0
    if [ -f "$1/conformance/ci-gate-state.sh" ]; then _ffd=1; fi
    if [ -f "$1/conformance/adopter-census.sh" ]; then _ffm=1; fi
    if grep -q '^  gate:[[:space:]]*$' "$1/.github/workflows/ci.yml" 2>/dev/null; then _ffg=1; fi
    echo "$_ffd $_ffm $_ffg"
  }
  FX_OWN="$(dirname "$VERIFY")/.."
  fx_like_own() {  # <repo dir> [<gate checkout root> = the gate under test's own]
    _fff="$(fx_facts "${2:-$FX_OWN}")"
    fx_layout "$1" "${_fff%% *}" "${_fff##* }" "$(printf '%s' "$_fff" | cut -d' ' -f2)"
  }
  case "$(fx_facts "$FX_OWN")" in
    "1 1 1") FX_KIND=kit ;;
    "0 0 0"|"0 0 1") FX_KIND=adopter ;;
    *) FX_KIND=half ;;
  esac
  # Every skip is COUNTED and the count is printed on the final line, so a silent narrowing shows on the export lane (a kit tree says 0).
  FX_SKIPS=0
  fx_skip() { FX_SKIPS=$((FX_SKIPS + 1)); echo "selftest SKIP: $1 — not a kit tree (the evidence leg is N/A here)"; }
  fx_skip_note() { echo "($1 SKIPPED: not a kit tree, counted per skip line above)"; }
  R="$D/repo"   # D was made above (the stub-lib scripts copy lives inside it)
  build_fixture "$D" || true
  for _s in .BASE .APPROVED .SQUASH .EXTRA .RC .REVERT .SIDE .TRUNK .DSG; do
    [ -f "$D/$_s" ] || { echo "FAIL: could not build git fixture (missing $_s)"; return 1; }
  done
  # .BASE and .RC are consumed inside build_fixture (BASE anchors branches; RC carries the v2.0.0
  # tag); the selftest asserts via the refs below. Only bind what the assertions reference.
  APP="$(cat "$D/.APPROVED")"; SQ="$(cat "$D/.SQUASH")"
  EXTRA="$(cat "$D/.EXTRA")"; REV="$(cat "$D/.REVERT")"
  SIDE="$(cat "$D/.SIDE")"; TRUNK="$(cat "$D/.TRUNK")"; DSG="$(cat "$D/.DSG")"

  # assert <want-rc> <label> <check-args...>
  assert() {
    _want="$1"; _lab="$2"; shift 2
    if ( cd "$R" && $VSH "$VERIFY" check "$@" >/dev/null 2>&1 ); then _got=0; else _got=$?; fi
    if [ "$_got" = "$_want" ]; then
      echo "PASS: $_lab (rc=$_got)"
    else
      echo "FAIL: $_lab want rc=$_want got rc=$_got"; st=1
    fi
  }

  # --- SQUASH positives: tree equality holds though the squash tip has NO ancestry link to
  #     APPROVED (the ancestry check false-FAILED these — the bug this fix closes) ---
  assert 0 "squash positive: squash tip tree == approved (no ancestry link)"  --ref "$SQ"    --approved-sha "$APP"
  assert 0 "squash positive via trunk branch ref"                             --ref "$TRUNK" --approved-sha "$APP"
  assert 0 "tag-on-squash positive: v1.0.0 tree == approved + VERSION match"  --ref v1.0.0   --approved-sha "$APP"

  # --- equality-not-containment NEGATIVE: the approved change IS present but extra unapproved
  #     content rides on top -> tree differs -> MUST FAIL (proves equality, not mere containment) ---
  assert 1 "extra-content NEGATIVE: approved+extra tree != approved"          --ref "$EXTRA" --approved-sha "$APP"

  # --- revert-after-merge NEGATIVE: APPROVED is genuinely an ancestor (ancestry FALSE-PASSED
  #     this) but the content was reverted -> tree differs -> MUST FAIL ---
  assert 1 "revert NEGATIVE: reverted tip tree != approved (ancestry would false-pass)" --ref "$REV" --approved-sha "$APP"

  # --- missing-content NEGATIVES (existing intent, still load-bearing) ---
  assert 1 "merge NEGATIVE: squash tip does NOT carry divergent side"         --ref "$SQ"    --approved-sha "$SIDE"
  # tag-on-wrong-commit / wrong-VERSION: v2.0.0 (VERSION 2.0.0) vs approved (VERSION 1.0.0)
  assert 1 "tag NEGATIVE: v2.0.0 tree/VERSION != approved's"                  --ref v2.0.0   --approved-sha "$APP"

  # =====================================================================================
  # S5a teeth (LOAD-BEARING): tree-invariance + note round-trip + label-can't-lie
  # =====================================================================================

  # --- TREE-INVARIANCE regression (directly regresses S4-finding #1): binding a GO record must
  #     NOT change the approved tree NOR dirty the work-tree. Old model appended to an in-tree
  #     promotion-log.md and merged -> the tree changed -> `check` false-failed. A git note binds
  #     OUTSIDE the tree. Load-bearing: a record that writes into the tree dirties the work-tree
  #     and/or changes the approved tree, and this block FAILs. ---
  APP_TREE_BEFORE="$( ( cd "$R" && git rev-parse "$APP^{tree}" ) )"
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
        --gate release-candidate --rung rc --class Ordinary \
        --scope "PR #999" --token "GO: merge #999 at $APP" --basis "reviewer APPROVE" >/dev/null 2>&1 ); then
    _rec=0; else _rec=$?; fi
  APP_TREE_AFTER="$( ( cd "$R" && git rev-parse "$APP^{tree}" ) )"
  DIRTY="$( ( cd "$R" && git status --porcelain ) )"
  if [ "$_rec" = 0 ] && [ "$APP_TREE_BEFORE" = "$APP_TREE_AFTER" ] && [ -z "$DIRTY" ]; then
    echo "PASS: tree-invariance: record bound a note WITHOUT changing the approved tree or dirtying the work-tree"
  else
    echo "FAIL: tree-invariance: record rc=$_rec, tree $APP_TREE_BEFORE->$APP_TREE_AFTER, dirty='$DIRTY'"; st=1
  fi
  # and `check` still holds after the record — the whole point: it can't false-fail on the record.
  assert 0 "tree-invariance: check still OK after record (note didn't perturb the tree)" --ref "$SQ" --approved-sha "$APP"

  # --- NOTE round-trip: record -> `log` lists it -> check resolves approved-sha from the note ---
  if ( cd "$R" && $VSH "$VERIFY" log 2>/dev/null | grep -q "$APP" ); then
    echo "PASS: note round-trip: log projects the recorded approved-sha"
  else
    echo "FAIL: note round-trip: log did not list $APP"; st=1
  fi
  assert 0 "note round-trip: check resolves latest approved-sha (APP) from the note" --ref "$SQ"
  # a LATER record binding the divergent SIDE -> resolve must now pick SIDE and FAIL.
  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$SIDE" --approved-by "solo maintainer" \
      --gate release-candidate --rung rc --class Ordinary \
      --scope "PR #1000" --token "GO: merge #1000 at $SIDE" >/dev/null 2>&1 ) \
    || { echo "FAIL: second record (SIDE) failed"; st=1; }
  assert 1 "note round-trip NEGATIVE: latest note (SIDE) tree != squash tip -> FAIL" --ref "$SQ"

  # --- LABEL-CAN'T-LIE (the non-vacuity anchor): the emitted label is DERIVED from the commit's
  #     evidence, never from input. On an UNSIGNED commit with a free-typed approver that is NOT the
  #     committer, the label MUST be [self-asserted] — never [signed: gpg]. (A smuggled bracket claim
  #     is now rejected outright at input — see the injection negatives below — so here we feed a
  #     CLEAN id and assert the derivation itself cannot overclaim.) ---
  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "attacker" \
      --gate release-candidate --rung rc --class Ordinary \
      --scope "PR #1001" --token "GO clean" >/dev/null 2>&1 ) \
    || { echo "FAIL: label-can't-lie record failed"; st=1; }
  LABEL_LINE="$( ( cd "$R" && git notes --ref=promotions show "$APP" 2>/dev/null | grep '^approved-by:' ) || true )"
  if [ -z "$LABEL_LINE" ]; then
    # non-vacuity: the record MUST have been bound (an empty note = no evidence to judge -> FAIL,
    # never a spurious pass).
    echo "FAIL: label-can't-lie: no approved-by note bound on $APP (record did not write a note)"; st=1
  elif printf '%s' "$LABEL_LINE" | grep -q '\[signed: gpg\]'; then
    echo "FAIL: label-can't-lie: unsigned commit emitted [signed: gpg] (OVERCLAIM) -> $LABEL_LINE"; st=1
  else
    echo "PASS: label-can't-lie: unsigned commit did NOT get [signed: gpg] -> $LABEL_LINE"
  fi

  # =====================================================================================
  # BRANCH SCOPING (owner ruling D11, 2026-07-28; B2 Δ1′) — `--scope branch/<name>` is the key
  # conformance/ceremony-binding.sh --pre-push DERIVES, so a design GO can bind BEFORE a PR exists.
  # Three legs: the shape is ACCEPTED and round-trips into the note VERBATIM (the gate matches it
  # with `grep -F -x`, so a mangled or normalised value would silently satisfy nothing), and the two
  # shapes the gate could never match are refused AT THE FRONT DOOR rather than recorded dead.
  # =====================================================================================
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$DSG" --approved-by "solo maintainer" \
        --gate design --rung integration --class control-plane \
        --scope "branch/feat-b2-go" --token "GO: design at $DSG" \
        --basis "docs/architecture/x-design.md" >/dev/null 2>&1 ); then _brc=0; else _brc=$?; fi
  _bscope="$( ( cd "$R" && git notes --ref=promotions show "$DSG" 2>/dev/null \
                 | grep -c '^scope: branch/feat-b2-go$' ) || true )"
  if [ "$_brc" = 0 ] && [ "$_bscope" = 1 ]; then
    echo "PASS: branch scoping: --scope branch/<name> accepted and round-trips verbatim into the note"
  else
    echo "FAIL: branch scoping: record rc=$_brc, exact 'scope: branch/feat-b2-go' lines in note=$_bscope"; st=1
  fi
  # PV3 (SWAS-392, G1b): these two negatives pass --basis, so the design-GO-needs-a-basis refusal
  # (below) cannot be the reason they are refused, and they assert the SCOPE-SPECIFIC message as well
  # as rc 2. Without --basis, and asserting rc alone, they would stay green for the wrong refusal.
  _b2out="$( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
        --gate design --rung integration --class control-plane --scope "branch/" \
        --token "GO" --basis "docs/architecture/x-design.md" 2>&1 )" && _b2rc=0 || _b2rc=$?
  if [ "$_b2rc" = 2 ] && printf '%s' "$_b2out" | grep -qF "names no branch"; then
    echo "PASS: branch scoping NEGATIVE (PV3): a bare 'branch/' names no branch -> rc 2 with the scope message"
  else
    echo "FAIL: branch scoping NEGATIVE (PV3): 'branch/' should be rc 2 'names no branch', got rc=$_b2rc: $_b2out"; st=1
  fi
  _b3out="$( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
        --gate design --rung integration --class control-plane --scope "branch/feat+plus" \
        --token "GO" --basis "docs/architecture/x-design.md" 2>&1 )" && _b3rc=0 || _b3rc=$?
  if [ "$_b3rc" = 2 ] && printf '%s' "$_b3out" | grep -qF "may contain only"; then
    echo "PASS: branch scoping NEGATIVE (PV3): a name outside the gate's scope charset -> rc 2 with the scope message (not recorded dead)"
  else
    echo "FAIL: branch scoping NEGATIVE (PV3): 'branch/feat+plus' should be rc 2 'may contain only', got rc=$_b3rc: $_b3out"; st=1
  fi
  # REGRESSION: the NEW rule applies to the `branch/` shape ONLY. Existing scopes keep their existing
  # hygiene — this repo's own ledger holds scopes with a space ("PR #999"), and retrofitting the
  # charset onto every scope would refuse records the gates already accept.
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$DSG" --approved-by "solo maintainer" \
        --gate design --rung integration --class Ordinary --scope "PR #1005" \
        --token "GO" --basis "docs/architecture/x-design.md" >/dev/null 2>&1 ); then _b4rc=0; else _b4rc=$?; fi
  if [ "$_b4rc" = 0 ]; then
    echo "PASS: branch scoping: a non-branch scope with a space is still accepted (no retrofit)"
  else
    echo "FAIL: branch scoping: 'PR #1005' must still record, got rc=$_b4rc"; st=1
  fi

  # PV1 (SWAS-392, design 2.3a): `record --gate design` WITHOUT --basis is refused, rc 2, on every class,
  # and writes NO note (the ledger ref is byte-identical afterwards). The gate that reads a design GO
  # (ceremony-binding.sh) refuses a basis-less one as "names no artifact", so the front door refuses to
  # mint a design GO that can never bind. ONLY the exact gate value `design` is affected (PV2).
  for _pv1c in "Ordinary:PR #1013" "control-plane:branch/pv1-cp"; do
    _pv1cls="${_pv1c%%:*}"; _pv1sc="${_pv1c#*:}"
    _pv1pre="$( cd "$R" && git rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none )"
    _pv1out="$( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
          --gate design --rung integration --class "$_pv1cls" --scope "$_pv1sc" \
          --token "GO" 2>&1 )" && _pv1rc=0 || _pv1rc=$?
    _pv1post="$( cd "$R" && git rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none )"
    if [ "$_pv1rc" = 2 ] && [ "$_pv1pre" = "$_pv1post" ] && printf '%s' "$_pv1out" | grep -qF -e "--basis"; then
      echo "PASS: PV1 ($_pv1cls): record --gate design without --basis -> rc 2 naming --basis, ledger untouched"
    else
      echo "FAIL: PV1 ($_pv1cls): expected rc 2 naming --basis and an untouched ledger, got rc=$_pv1rc pre=$_pv1pre post=$_pv1post: $_pv1out"; st=1
    fi
  done
  # PV4 (F-2/M3): the LITERAL `(none recorded)` is the omitted-basis default, so it is refused as a --basis
  # for a design GO too (trimmed, case-insensitive) -- else the refusal above is bypassed by typing the default.
  for _pv4b in "(none recorded)" "  (None Recorded) "; do
    _pv4pre="$( cd "$R" && git rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none )"
    _pv4out="$( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
          --gate design --rung integration --class Ordinary --scope "PR #1015" \
          --token "GO" --basis "$_pv4b" 2>&1 )" && _pv4rc=0 || _pv4rc=$?
    _pv4post="$( cd "$R" && git rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none )"
    if [ "$_pv4rc" = 2 ] && [ "$_pv4pre" = "$_pv4post" ] && printf '%s' "$_pv4out" | grep -qF -e "none recorded"; then
      echo "PASS: PV4: record --gate design --basis '$_pv4b' -> rc 2, ledger untouched"
    else
      echo "FAIL: PV4: --basis '$_pv4b' on a design GO must be rc 2 with an untouched ledger, got rc=$_pv4rc: $_pv4out"; st=1
    fi
  done
  # PV2: any OTHER gate keeps the optional basis -- rc 0 and the literal default, unchanged.
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
        --gate release-candidate --rung rc --class Ordinary --scope "PR #1014" \
        --token "GO" >/dev/null 2>&1 ) \
     && ( cd "$R" && git notes --ref=promotions show "$APP" 2>/dev/null | grep -qx 'basis: (none recorded)' ); then
    echo "PASS: PV2: record with another gate and no --basis -> rc 0, 'basis: (none recorded)' unchanged"
  else
    echo "FAIL: PV2: a non-design gate without --basis must still record with 'basis: (none recorded)'"; st=1
  fi

  # SWAS-948 (C1, C1b, C2, C3) — `record` takes --gate and --rung from LISTED values, folded to the lowercase list spelling, at the front
  # door (rc 2, no note, the list and one worked example per gate printed). g9_refused asserts rc 2, an untouched ledger ref and two needles.
  g9_ledger() { ( cd "$R" && git rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none ); }
  g9_rec() {   # <gate> <rung> -> _g9rc, _g9out (a fresh scope; no --basis)
    if _g9out="$( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$APP" --approved-by "solo maintainer" \
          --gate "$1" --rung "$2" --class Ordinary --scope "PR #948" --token "GO" 2>&1 )"; then _g9rc=0; else _g9rc=$?; fi
  }
  g9_refused() {   # <label> <needle 1> <needle 2> <gate> <rung>
    _g9l="$1"; _g9n1="$2"; _g9n2="$3"; shift 3
    _g9pre="$(g9_ledger)"; g9_rec "$@"; _g9post="$(g9_ledger)"
    if [ "$_g9rc" = 2 ] && [ "$_g9pre" = "$_g9post" ] && printf '%s' "$_g9out" | grep -qF -e "$_g9n1" && printf '%s' "$_g9out" | grep -qF -e "$_g9n2"; then
      echo "PASS: $_g9l (rc 2, ledger untouched, the message and the list printed)"
    else
      echo "FAIL: $_g9l: want rc 2 + '$_g9n1' + '$_g9n2' + an untouched ledger; got rc $_g9rc pre=$_g9pre post=$_g9post; out=$_g9out"; st=1
    fi
  }
  G9_GATES="design · plan · governance · merge · release-candidate"
  G9_RUNGS="spike · integration · rc · staging · production"
  g9_refused "948-C1a: --gate desgin is refused" "invalid --gate 'desgin'" "$G9_GATES" desgin integration
  g9_refused "948-C1a: --gate promotion is refused (it means merge; the writers moved)" "invalid --gate 'promotion'" "$G9_GATES" promotion integration
  _nl='
'
  g9_refused "948-C1c: a gate with a trailing newline is refused, never silently cleaned" "--gate" "--gate" "merge${_nl}" integration
  g9_refused "948-C1: an empty --gate keeps the existing 'missing --gate' message and the usage text carries the list" "record: missing --gate" "design | plan | governance | merge | release-candidate" "" integration
  g9_refused "948-C1b: --gate Design folds to design and so gets the design-basis check (no --basis)" "--gate design requires --basis" "--basis" Design integration
  g9_refused "948-C2: --rung 'Release candidate' is refused (the list spelling is rc)" "invalid --rung 'Release candidate'" "$G9_RUNGS" merge "Release candidate"
  # C3: the note stores the lowercase list spelling. Asserted by the ABSENCE of the typed spelling as well as the presence of the folded
  # one, because earlier cells recorded lowercase lines on the same commit and a record that skipped the fold would still match those.
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$DSG" --approved-by "solo maintainer" \
        --gate Design --rung Integration --class control-plane --scope "branch/feat-948-fold" \
        --token "GO: 948 fold at $DSG" --basis "docs/architecture/x-design.md" >/dev/null 2>&1 ); then _g9c3=0; else _g9c3=$?; fi
  _g9note="$( ( cd "$R" && git notes --ref=promotions show "$DSG" 2>/dev/null ) || true )"
  if [ "$_g9c3" = 0 ] && printf '%s\n' "$_g9note" | grep -qx 'gate: design' && printf '%s\n' "$_g9note" | grep -qx 'rung: integration' \
     && ! printf '%s\n' "$_g9note" | grep -qx 'gate: Design' && ! printf '%s\n' "$_g9note" | grep -qx 'rung: Integration'; then
    echo "PASS: 948-C3: --gate Design --rung Integration records 'gate: design' and 'rung: integration' (the typed spelling is not stored)"
  else
    echo "FAIL: 948-C3: want rc 0, 'gate: design', 'rung: integration' and no 'gate: Design' / 'rung: Integration'; got rc $_g9c3; note=$_g9note"; st=1
  fi

  # =====================================================================================
  # KIT-ROW PROJECTION + `trace` (ENTRY-DECLARATION-SEVERED-ON-MAIN, 2026-08-30).
  #
  # THE PROBLEM THIS MEASURES. A squash merge composes a NEW commit message on the forge, so the
  # head commit's Kit-Row trailer does not survive onto the trunk: MEASURED 0/60 on this repo's
  # main. The record path is where it CAN survive — `record` projects the approved commit's
  # Kit-Row into the note through git's own trailer parser, and `trace` recovers it for a trunk
  # commit by TREE equality (the same fingerprint `check` uses), never by ancestry (which a squash
  # breaks) and never by re-parsing the trunk message (which carries nothing).
  #
  # CEILING, ASSERTED HERE AND NOWHERE OVERSTATED: this proves the row is RECOVERABLE, not that it
  # was RIGHT. `trace` inherits the GO record's assurance exactly — bind-not-authenticate
  # (D-240805-3) — and a forged note is as forgeable as it ever was.
  # =====================================================================================
  # A row-bearing head off trunk, and its squash-shaped landing whose TREE equals it but whose
  # message carries nothing. This is the real-world shape, built rather than modelled.
  ( cd "$R" && git checkout -q -b rowfeat "$TRUNK" \
      && printf 'row\n' > rowfile.txt && git add rowfile.txt \
      && printf 'row-bearing head\n\nbody\n\nKit-Row: DEMO-ROW-42\nKit-Class: ordinary\n' \
         | git commit -q -F - ) || { echo "FAIL: could not build the row fixture"; st=1; }
  ROWC="$( ( cd "$R" && git rev-parse rowfeat ) )"
  ( cd "$R" && git checkout -q "$TRUNK" && git merge --squash rowfeat >/dev/null 2>&1 \
      && git commit -qm 'squash-merge rowfeat (forge-composed message, no trailers)' ) \
    || { echo "FAIL: could not build the squashed row landing"; st=1; }
  SQROW="$( ( cd "$R" && git rev-parse HEAD ) )"

  # NON-VACUITY OF THE FIXTURE ITSELF: the squashed commit must genuinely carry NO parseable
  # Kit-Row. If it did, `trace` could pass by reading the trunk message and the whole leg would be
  # measuring nothing.
  if [ -n "$( ( cd "$R" && git log -1 --format='%(trailers:key=Kit-Row,valueonly)' "$SQROW" ) )" ]; then
    echo "FAIL: fixture is vacuous — the squashed commit carries a parseable Kit-Row trailer"; st=1
  fi

  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$ROWC" --approved-by "solo maintainer" \
      --gate merge --rung integration --class Ordinary --scope "PR #1010" \
      --token "GO: merge #1010 at $ROWC" >/dev/null 2>&1 ) \
    || { echo "FAIL: record on the row-bearing commit failed"; st=1; }
  if ( cd "$R" && git notes --ref=promotions show "$ROWC" 2>/dev/null | grep -qxF 'kit-row: DEMO-ROW-42' ); then
    echo "PASS: kit-row projection: record wrote the approved commit's Kit-Row into the note"
  else
    echo "FAIL: kit-row projection: the note on $ROWC carries no 'kit-row: DEMO-ROW-42' line"; st=1
  fi

  # ABSENT ⇒ `(none)`, NEVER INVENTED. SIDE carries no trailers; a record on it must say so rather
  # than guess, inherit, or omit the field (an omitted field is indistinguishable from an old note).
  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$SIDE" --approved-by "solo maintainer" \
      --gate merge --rung integration --class Ordinary --scope "PR #1011" \
      --token "GO clean" >/dev/null 2>&1 ) || { echo "FAIL: record on the trailerless commit failed"; st=1; }
  if ( cd "$R" && git notes --ref=promotions show "$SIDE" 2>/dev/null | grep -qxF 'kit-row: (none)' ); then
    echo "PASS: kit-row projection: a commit with no Kit-Row records '(none)', never an invented row"
  else
    echo "FAIL: kit-row projection: the note on $SIDE does not carry 'kit-row: (none)'"; st=1
  fi

  # THE RECOVERY ITSELF: trace on the SQUASHED trunk commit finds the row the trunk message lost.
  if ( cd "$R" && $VSH "$VERIFY" trace --ref "$SQROW" 2>/dev/null | grep -qF 'DEMO-ROW-42' ); then
    echo "PASS: trace: the row is recoverable for a squashed trunk commit that carries no trailer"
  else
    echo "FAIL: trace --ref $SQROW did not recover kit-row DEMO-ROW-42"; st=1
  fi

  # GO-IDENTITY-AND-LAND-SOD L9: trace APPENDS both identities at the END of the per-commit line (the
  # existing prefix stays byte-stable for any reader). The note above was recorded with no --go-by, so it
  # reads `(none recorded)`; re-recorded with --go-by (record supersedes) it reads `<name> [self-asserted]`.
  _tr_l9="$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$SQROW" 2>/dev/null ) || true )"
  case "$_tr_l9" in
    *"gate: merge  scope: PR #1010  approved-by: solo maintainer [self-asserted]  go-by: (none recorded)") echo "PASS: trace L9: the per-commit line ends with the approver and 'go-by: (none recorded)' (prefix unchanged)" ;;
    *) echo "FAIL: trace L9: expected the line to end '...scope: PR #1010  approved-by: solo maintainer [self-asserted]  go-by: (none recorded)'; got: $_tr_l9"; st=1 ;;
  esac
  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$ROWC" --approved-by "solo maintainer" --go-by "Owner Fixture" \
      --gate merge --rung integration --class Ordinary --scope "PR #1010" \
      --token "GO: merge #1010 at $ROWC" >/dev/null 2>&1 ) || true
  _tr_l9="$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$SQROW" 2>/dev/null ) || true )"
  case "$_tr_l9" in
    *"approved-by: solo maintainer [self-asserted]  go-by: Owner Fixture [self-asserted]") echo "PASS: trace L9: a recorded --go-by is printed beside the approver, labelled [self-asserted]" ;;
    *) echo "FAIL: trace L9: expected 'go-by: Owner Fixture [self-asserted]' at the end of the line; got: $_tr_l9"; st=1 ;;
  esac
  # trace prints note-derived text: a control byte (an ESC in a hand-written go-by) must not reach the terminal.
  ( cd "$R" && git notes --ref=promotions show "$ROWC" | sed "s/^go-by: .*/go-by: Bad$(printf '\033')Name [self-asserted]/" \
      | git notes --ref=promotions add -f -F - "$ROWC" ) >/dev/null 2>&1
  _tr_l9="$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$SQROW" 2>/dev/null ) || true )"
  case "$_tr_l9" in
    *"go-by: BadName"*) if printf '%s' "$_tr_l9" | grep -q "$(printf '\033')"; then echo "FAIL: trace: an ESC byte reached the output"; st=1; else echo "PASS: trace: control bytes in a note's go-by are stripped from the printed line"; fi ;;
    *) echo "FAIL: trace: expected 'go-by: BadName' (control byte stripped, not the line dropped); got: $_tr_l9"; st=1 ;;
  esac
  ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$ROWC" --approved-by "solo maintainer" --go-by "Owner Fixture" \
      --gate merge --rung integration --class Ordinary --scope "PR #1010" \
      --token "GO: merge #1010 at $ROWC" >/dev/null 2>&1 ) || true
  # L9 (ceremony-binding half): the design-gate remedy names the committer, not an unspecified <human>.
  if grep -qF "<the design commit's committer name or email>" "$SCRIPT_DIR/ceremony-binding.sh" \
     && ! grep -qF -e '--approved-by <human>' "$SCRIPT_DIR/ceremony-binding.sh" \
     && grep -qF 'A design GO binds to the COMMITTER' "$SCRIPT_DIR/ceremony-binding.sh"; then
    echo "PASS: L9: ceremony-binding's remedy names the design commit's committer, and says the GO binds to it"
  else
    echo "FAIL: L9: ceremony-binding.sh still says '--approved-by <human>' or lacks the 'binds to the COMMITTER' line"; st=1
  fi

  # NEGATIVE: a trunk commit with NO matching note must exit 1 and NAME the commit. EXTRA's tree
  # equals nothing that was ever recorded. Without this leg an always-0 trace passes everything.
  if ( cd "$R" && $VSH "$VERIFY" trace --ref "$EXTRA" >/dev/null 2>&1 ); then
    echo "FAIL: trace on a commit with no matching promotion note must exit 1, but it passed"; st=1
  else
    echo "PASS: trace NEGATIVE: a commit with no matching note exits 1 (recordless merge is loud)"
  fi

  # --recent: the RECORDLESS-MERGE leg the kit's own CI runs. SWAS-943: the trunk's only root (BASE) now reads as the Inception baseline,
  # so it no longer reds the window. The window is re-anchored on one UNRECORDED PARENTED trunk commit (on a scratch branch, so the
  # later cells' trunk is untouched) on top of the two recorded ones: it must RED and be named by the 12-character sha the trace prints.
  ( cd "$R" && git checkout -q -b tbneg "$TRUNK" && printf 'recordless\n' > recordless.txt && git add recordless.txt \
      && git commit -qm 'recordless trunk commit (no GO)' ) >/dev/null 2>&1 \
    || { echo "FAIL: could not build the recordless-trunk-commit fixture"; st=1; }
  _tr_neg12="$( ( cd "$R" && git rev-parse tbneg ) | cut -c1-12 )"
  _tr_out="$( ( cd "$R" && $VSH "$VERIFY" trace --recent 3 --from tbneg 2>&1 ) || true )"
  if ( cd "$R" && $VSH "$VERIFY" trace --recent 3 --from tbneg >/dev/null 2>&1 ); then
    echo "FAIL: trace --recent over a window containing a recordless merge must RED"; st=1
  else
    echo "PASS: trace --recent NEGATIVE: a recordless trunk commit reds the window"
  fi
  case "$_tr_out" in
    *"$_tr_neg12"*"no promotion note"*) echo "PASS: trace --recent names what it could not recover" ;;
    *) echo "FAIL: trace --recent red did not name the unrecoverable commit $_tr_neg12: $_tr_out"; st=1 ;;
  esac
  ( cd "$R" && git checkout -q "$TRUNK" && git branch -D tbneg ) >/dev/null 2>&1 || true

  # POSITIVE WINDOW: a window of exactly the one recorded commit must be GREEN. Paired with the
  # negative above, this is the discriminant — an always-red trace fails here, an always-green one
  # fails there.
  if ( cd "$R" && $VSH "$VERIFY" trace --recent 1 --from "$SQROW" >/dev/null 2>&1 ); then
    echo "PASS: trace --recent POSITIVE: a fully recorded window is green"
  else
    echo "FAIL: trace --recent over the single recorded commit $SQROW must be green"; st=1
  fi

  # THE SUMMARY MUST NOT OVERSTATE. Every note on this repo's main today predates the kit-row
  # projection, so a `--recent` verdict reading "N/N carry a recoverable board row" over N
  # `(not recorded)` lines would be the exact overstatement this repo bans. A green window whose
  # single commit DOES carry a projected row must report 1 projected and 0 pre-projection; the
  # counts must be reported separately from the note-binding count.
  _tr_sum="$( ( cd "$R" && $VSH "$VERIFY" trace --recent 1 --from "$SQROW" 2>&1 ) || true )"
  case "$_tr_sum" in
    *"bound to a promotion note"*"1 carry a projected board row; 0 predate"*)
      echo "PASS: trace --recent reports note-binding and ROW projection as separate counts" ;;
    *) echo "FAIL: trace --recent summary conflates 'bound to a note' with 'carries a row': $_tr_sum"; st=1 ;;
  esac

  # …and the pre-projection case is COUNTED, not silently credited. APP's note was written before
  # kit-row existed in this fixture's first records; re-record it WITHOUT a row-bearing commit and
  # the window must say so. (SIDE recorded `(none)` above — a positive statement, distinct from a
  # note that has no kit-row line at all.)
  case "$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$SIDE" 2>&1 ) || true )" in
    *'kit-row: (none)'*) echo "PASS: trace prints '(none)' for an approved commit that carried no row" ;;
    *) echo "FAIL: trace did not report '(none)' for the trailerless approved commit"; st=1 ;;
  esac

  # ── MANY-TO-ONE TREE MATCH (security H-1 / review L2) ────────────────────────────────────────
  # Trees are not unique to commits. An EMPTY commit reproduces its parent's tree exactly, so it
  # matches its parent's note and would be credited with a GO nobody gave it — a recordless merge
  # wearing the previous merge's costume. Same shape as a revert-and-reapply pair. Within a window
  # each annotated sha may be claimed once, oldest first, so the BORROWER reds and not its victim.
  ( cd "$R" && git checkout -q "$TRUNK" && git commit -q --allow-empty -m 'empty commit (no tree change, no GO)' ) \
    || { echo "FAIL: could not build the empty-commit fixture"; st=1; }
  EMPTYC="$( ( cd "$R" && git rev-parse HEAD ) )"
  # NON-VACUITY OF THE FIXTURE: the empty commit's tree must really equal the recorded one's, or the
  # leg would be measuring an ordinary recordless merge instead of the borrowing case.
  if [ "$( ( cd "$R" && git rev-parse "$EMPTYC^{tree}" ) )" != "$( ( cd "$R" && git rev-parse "$SQROW^{tree}" ) )" ]; then
    echo "FAIL: fixture is vacuous — the empty commit's tree does not equal the recorded commit's"; st=1
  fi
  _tr_dup="$( ( cd "$R" && $VSH "$VERIFY" trace --recent 2 --from "$EMPTYC" 2>&1 ) || true )"
  if ( cd "$R" && $VSH "$VERIFY" trace --recent 2 --from "$EMPTYC" >/dev/null 2>&1 ); then
    echo "FAIL: an empty commit borrowing its parent's note must RED, but --recent 2 passed"; st=1
  else
    echo "PASS: shared-tree NEGATIVE: an empty commit cannot borrow its parent's promotion note"
  fi
  # …and it must name the BORROWER, not the commit that legitimately earned the note.
  case "$_tr_dup" in
    *"$EMPTYC"*"shared-tree"*|*"shared-tree"*"$EMPTYC"*)
      echo "PASS: the shared-tree red names the borrowing commit and says why" ;;
    *) echo "FAIL: the shared-tree red did not name $EMPTYC: $_tr_dup"; st=1 ;;
  esac

  # ── THE NOTE CARRIES THE TREE (first live run of the recordless-merge leg, CI PR #601) ────────
  # `record` now writes `approved-tree:`. Before that, `trace` resolved `approved-sha^{tree}` at
  # trace time, which silently required the approved COMMIT OBJECT to be present — true in a
  # developer clone, FALSE in a CI checkout where every approved-sha is a deleted PR-branch head.
  # These three legs pin the cure, its legacy fallback, and the honest failure in between.
  if ( cd "$R" && git notes --ref=promotions show "$ROWC" 2>/dev/null | grep -qE '^approved-tree: [0-9a-f]{40}$' ); then
    echo "PASS: record writes a 40-hex approved-tree: line into the note"
  else
    echo "FAIL: the note on $ROWC carries no well-formed 'approved-tree:' line"; st=1
  fi
  # THE PROPERTY THAT MATTERS: a note carrying approved-tree matches EVEN WHEN THE APPROVED COMMIT
  # OBJECT IS GONE. Built by hand-writing a note whose approved-sha is bogus (an object that has
  # never existed) but whose approved-tree is real — which is exactly the shape a CI checkout sees,
  # without needing to gc the fixture and risk collateral pruning.
  ( cd "$R" && git checkout -q "$TRUNK" && printf 'orphan\n' > orphan.txt && git add orphan.txt \
      && git commit -qm 'commit whose approver object will be unavailable' ) \
    || { echo "FAIL: could not build the orphan-tree fixture"; st=1; }
  ORPHANC="$( ( cd "$R" && git rev-parse HEAD ) )"
  ORPHANT="$( ( cd "$R" && git rev-parse "HEAD^{tree}" ) )"
  # 0000…0001 is a syntactically valid sha that names no object in any repository.
  ( cd "$R" && printf 'record: promotion GO (approve->execute->log)\napproved-sha: 0000000000000000000000000000000000000001\napproved-tree: %s\ngate: promotion\nkit-row: ORPHAN-ROW-7\nscope: PR #1013\n' "$ORPHANT" \
      | git notes --ref=promotions add -f -F - "$ORPHANC" ) >/dev/null 2>&1 \
    || { echo "FAIL: could not hand-write the tree-carrying note"; st=1; }
  _tr_orph="$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$ORPHANC" 2>&1 ) || true )"
  case "$_tr_orph" in
    *ORPHAN-ROW-7*) echo "PASS: a note carrying approved-tree matches even though its approved-sha names no object" ;;
    *) echo "FAIL: a tree-carrying note did not match with an unresolvable approved-sha: $_tr_orph"; st=1 ;;
  esac

  # LEGACY NOTE + UNREACHABLE APPROVED-SHA → `unresolvable`, and it must RED. Distinct from
  # "recordless merge": a GO exists, the object to compute its tree does not, and the remedy is a
  # fetch rather than a governance repair. Same hand-written shape, minus the approved-tree line.
  ( cd "$R" && git checkout -q "$TRUNK" && printf 'legacy\n' > legacy.txt && git add legacy.txt \
      && git commit -qm 'commit whose note predates approved-tree' ) \
    || { echo "FAIL: could not build the legacy-note fixture"; st=1; }
  LEGACYC="$( ( cd "$R" && git rev-parse HEAD ) )"
  ( cd "$R" && printf 'record: promotion GO (approve->execute->log)\napproved-sha: 0000000000000000000000000000000000000002\ngate: promotion\nkit-row: LEGACY-ROW-8\nscope: PR #1014\n' \
      | git notes --ref=promotions add -f -F - "$LEGACYC" ) >/dev/null 2>&1 \
    || { echo "FAIL: could not hand-write the legacy note"; st=1; }
  _tr_leg="$( ( cd "$R" && $VSH "$VERIFY" trace --ref "$LEGACYC" 2>&1 ) || true )"
  if ( cd "$R" && $VSH "$VERIFY" trace --ref "$LEGACYC" >/dev/null 2>&1 ); then
    echo "FAIL: a legacy note whose approved-sha is unreachable must RED, but trace passed"; st=1
  else
    case "$_tr_leg" in
      *unresolvable*"not reachable from this checkout"*)
        echo "PASS: a legacy note with an unreachable approved-sha reports 'unresolvable' and reds" ;;
      *) echo "FAIL: the legacy-note red did not say 'unresolvable': $_tr_leg"; st=1 ;;
    esac
  fi

  # ── EMPTY WINDOW FAIL-SAFE (review M2). A green over zero commits asserts nothing, so it must be
  # a FAIL. Untested until now, which is the same shape as the thing it guards against.
  _tr_zero="$( ( cd "$R" && $VSH "$VERIFY" trace --recent 0 --from "$TRUNK" 2>&1 ) || true )"
  if ( cd "$R" && $VSH "$VERIFY" trace --recent 0 --from "$TRUNK" >/dev/null 2>&1 ); then
    echo "FAIL: trace --recent 0 must FAIL (a green over an empty window asserts nothing)"; st=1
  else
    case "$_tr_zero" in
      *"walked ZERO commits"*) echo "PASS: empty-window fail-safe: --recent 0 FAILs and says it walked zero commits" ;;
      *) echo "FAIL: --recent 0 failed for the wrong reason: $_tr_zero"; st=1 ;;
    esac
  fi

  # ── KIT-ROW CONTROL-CHAR ARM (review M3 / security L-2). kit-row is DERIVED after the shared
  # sanitiser loop has run, so it carries its OWN control-char arm — which nothing exercised. A
  # trailer value is PR-controlled text and the note body is line-structured, so an ESC (or a
  # newline) here forges a note line exactly as one in --token would. Must be rc 2 with NO note.
  ( cd "$R" && git checkout -q -b ctrlrow "$TRUNK" && printf 'x\n' > ctrl.txt && git add ctrl.txt \
      && printf 'row with a control char\n\nKit-Row: DEMO\033ROW\nKit-Class: ordinary\n' \
         | git commit -q -F - ) || { echo "FAIL: could not build the control-char row fixture"; st=1; }
  CTRLC="$( ( cd "$R" && git rev-parse ctrlrow ) )"
  if ( cd "$R" && $VSH "$VERIFY" record --no-push --approved-sha "$CTRLC" --approved-by "solo maintainer" \
        --gate merge --rung integration --class Ordinary --scope "PR #1012" \
        --token "GO clean" >/dev/null 2>&1 ); then _ctrc=0; else _ctrc=$?; fi
  _ctnote="$( ( cd "$R" && git notes --ref=promotions show "$CTRLC" 2>/dev/null ) || true )"
  if [ "$_ctrc" = 2 ] && [ -z "$_ctnote" ]; then
    echo "PASS: kit-row control-char arm: a Kit-Row carrying an ESC is refused rc=2 with NO note bound"
  else
    echo "FAIL: kit-row control-char arm: want rc=2 + no note, got rc=$_ctrc note='$_ctnote'"; st=1
  fi

  # ── THE CI STEP IS SHAPE-LOCKED (security M-3). The recordless-merge leg is only a control while
  # it actually runs: commenting the line out, or appending `|| true`, leaves a green job that
  # checks nothing — and a reviewer reading the workflow would see the step name and believe it.
  # Anchored on the kit's own ci.yml, since the step is kit-tree only by design.
  #
  # ⚠️ KIT-TREE ONLY, AND THE LATCH IS NOT THE FILE UNDER TEST. `.github/workflows/ci.yml` is
  # `export-ignore`d, so it is legitimately ABSENT from an adopter export — and a leg that FAILed on
  # its absence reds every adopter's first push (measured: green-on-clone went RED on exactly this).
  # But latching on "ci.yml exists" would be a DARK GATE: delete the workflow on the kit tree and the
  # lock would N/A itself into silence. So the latch is `docs/ROADMAP-KIT.md` — a kit-only document,
  # also export-ignored — exactly the pattern the doc-families fold established. On a kit tree an
  # absent or gutted ci.yml still FAILS; only an adopter tree sees N/A.
  _ci="$SCRIPT_DIR/../.github/workflows/ci.yml"
  if [ ! -f "$SCRIPT_DIR/../docs/ROADMAP-KIT.md" ]; then
    echo "N/A: ci.yml trace-step lock — not a kit tree (no docs/ROADMAP-KIT.md); the kit's own CI is export-ignored"
  elif [ ! -f "$_ci" ]; then
    echo "FAIL: this IS a kit tree (docs/ROADMAP-KIT.md present) but .github/workflows/ci.yml is missing — the recordless-merge leg cannot be locked"; st=1
  else
    _ciline="$(grep -n 'promotion-verify\.sh trace --recent' "$_ci" | grep -v '^\s*#' | head -1)"
    if [ -z "$_ciline" ]; then
      echo "FAIL: ci.yml carries no live 'promotion-verify.sh trace --recent' run-line — the recordless-merge leg is not wired (or was commented out)"; st=1
    else
      case "$_ciline" in
        *'#'*'promotion-verify'*)
          echo "FAIL: the only trace --recent line in ci.yml is COMMENTED OUT: $_ciline"; st=1 ;;
        *'|| true'*|*'|| :'*|*'continue-on-error'*)
          echo "FAIL: the trace --recent line in ci.yml is neutered by an ignore-failure suffix: $_ciline"; st=1 ;;
        *) echo "PASS: ci.yml carries a LIVE, non-ignored 'promotion-verify.sh trace --recent' run-line" ;;
      esac
    fi
  fi

  # READ-ONLY: trace must not write a note, move a ref, or dirty the work-tree.
  _tr_notes_before="$( ( cd "$R" && git rev-parse refs/notes/promotions ) )"
  ( cd "$R" && $VSH "$VERIFY" trace --ref "$SQROW" >/dev/null 2>&1 ) || true
  _tr_notes_after="$( ( cd "$R" && git rev-parse refs/notes/promotions ) )"
  _tr_dirty="$( ( cd "$R" && git status --porcelain ) )"
  if [ "$_tr_notes_before" = "$_tr_notes_after" ] && [ -z "$_tr_dirty" ]; then
    echo "PASS: trace is read-only (notes ref unmoved, work-tree clean)"
  else
    echo "FAIL: trace mutated something: notes $_tr_notes_before->$_tr_notes_after dirty='$_tr_dirty'"; st=1
  fi

  # =====================================================================================
  # INJECTION NEGATIVES (LOAD-BEARING, FIX 1/2): the note body is line-structured text, so a control
  # char in ANY free-text field, or a bracket in --approved-by, must be REJECTED (rc=2) — a forged
  # `[signed: gpg]`/`[authenticated:` line can NEVER enter the note body. Load-bearing: a stub that
  # skips sanitization records the forged line (rc != 2) AND the note comes to contain the underived
  # label -> both halves FAIL. The last SUCCESSFUL record on APP above left [self-asserted], so a
  # forbidden label appearing = the injection landed.
  # =====================================================================================
  # reject_inj <label> <record-args...>: require rc=2 AND the note on APP holds no underived
  # [signed: gpg]/[authenticated:] line.
  reject_inj() {
    _lab="$1"; shift
    if ( cd "$R" && $VSH "$VERIFY" record "$@" >/dev/null 2>&1 ); then _irc=0; else _irc=$?; fi
    _forged="$( ( cd "$R" && git notes --ref=promotions show "$APP" 2>/dev/null \
                   | grep -E '\[signed: gpg\]|\[authenticated:' ) || true )"
    if [ "$_irc" = 2 ] && [ -z "$_forged" ]; then
      echo "PASS: $_lab (rejected rc=2, no forged label in note)"
    else
      echo "FAIL: $_lab want rc=2 + clean note, got rc=$_irc forged='$_forged'"; st=1
    fi
  }

  NL_TOK="$(printf 'GO\napproved-by: forged [signed: gpg]')"
  reject_inj "injection NEGATIVE: newline+forged [signed: gpg] in --token rejected" \
    --approved-sha "$APP" --approved-by "solo maintainer" --gate merge --rung integration --class Ordinary \
    --scope "PR #1002" --token "$NL_TOK"

  NL_BASIS="$(printf 'reviewer APPROVE\napproved-by: forged [authenticated: github-review]')"
  reject_inj "injection NEGATIVE: newline+forged [authenticated: in --basis rejected" \
    --approved-sha "$APP" --approved-by "solo maintainer" --gate merge --rung integration --class Ordinary \
    --scope "PR #1003" --token "GO clean" --basis "$NL_BASIS"

  reject_inj "injection NEGATIVE: mid-string [signed: gpg] in --approved-by rejected" \
    --approved-sha "$APP" --approved-by "attacker [signed: gpg] and more" --gate merge --rung integration \
    --class Ordinary --scope "PR #1004" --token "GO clean"

  # =====================================================================================
  # LAND — the one transactional actuation verb (SESSION-SURFACE slice 3d F3, Option A; design
  # 2026-09-10 §3 F3). `land` RECORDS the GO, CONFIRMS the note reached ORIGIN, then MERGES, then
  # leaves the branch intact — so a merge cannot be actuated on the direct/control-plane path
  # without a SHARED (on-origin) recoverable note being written first: the honest-but-forgetful
  # #658 failure (a forgotten second `gh pr merge`, AND a note that never left the local clone).
  #
  # ⚠️ VERB-SCOPED, NOT A HARD GATE (design A1). Every assertion here is scoped to the verb: `land`
  # refuses a recordless merge ONLY on its own path; the universal net is the CI recordless-merge
  # backstop. These legs run against a REAL bare-repo origin (mkorigin, mirroring the ledger-sync
  # harness below) so land's step-2 on-origin confirm actually executes — the old bare-$R fixture
  # had no remote and only exercised a LOCAL `git notes show`, which is the exact #658 state. A STUB
  # `--merge-cmd` records that it ran (the live `gh pr merge` is out of a selftest's scope, as
  # `actuate`'s is). LOAD-BEARING: liveness (a valid record + stub merge writes the note ON ORIGIN
  # and runs the merge) is the discriminant partner of negative(i). Since this slice's fix, `land`
  # REFUSES `--no-push` (a landing merge must publish) and its delete/--admin matcher is TOKENIZED
  # on IFS, so tab-separated and bundled-short-cluster forms are covered too.
  # =====================================================================================
  LR2=landx
  LAND_MARK="$D/.land-merged"
  # A STANDALONE one-word merge-cmd stub: it touches the marker and does NOTHING else — no shell
  # operator. Since this slice's step-3b declines the guard's whole word-shape set (; & | { } , * ? [
  # and $ backtick < > \), the old `<cmd> && touch MARK` / `; touch MARK` chaining would itself trip the
  # metachar arm and MISATTRIBUTE every leg's refusal (vacuous: land would refuse for the `&&`, not the
  # leg's intended reason). Instead each leg passes `"$LAND_STUB" <dangerous-token>` — the stub is the
  # command, the flag a separate ARG — so each leg still asserts its OWN reason. "Merge ran" == marker
  # present; land refuses before eval => marker absent.
  LAND_STUB="$D/land-stub"
  printf '#!/bin/sh\ntouch %s\n' "'$LAND_MARK'" > "$LAND_STUB"
  chmod +x "$LAND_STUB"
  # mkorigin <name> -> a bare remote.git + clone A carrying one commit pushed to origin/main. Sets
  # $LO (fixture root), $LOA (clone dir), $LOSHA (its head), $LOTRUNK (its branch). onote <sha> ->
  # true iff a note under refs/notes/$LR2 is bound to <sha> on the ORIGIN copy (never the local one).
  mkorigin() {
    LO="$D/land-$1"; rm -rf "$LO"; mkdir -p "$LO"
    git init -q --bare -b main "$LO/remote.git"
    ( set -e; cd "$LO"
      git clone -q remote.git A 2>/dev/null
      cd A
      git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; git add f.txt; git commit -qm base
      git push -q origin HEAD:refs/heads/main )
    fx_like_own "$LO/A"
    LOA="$LO/A"; LOSHA="$(git -C "$LOA" rev-parse HEAD)"
    LOTRUNK="$(git -C "$LOA" rev-parse --abbrev-ref HEAD)"
  }
  onote() { git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$1" >/dev/null 2>&1; }
  # _lgh_pushrun <dir> <knob> -> <dir>/pushrun, the script lgh's `event=push` arm runs with the gh argv as its one argument (SWAS-1151: the red-main read).
  # It answers one JSON run per line (the same shape as evrun), for the commit named by the query's head_sha=<40 hex>. The knob (LGH_MAIN):
  #   green (default) every commit has one completed success push run · red the first commit asked about (main's tip) has a failed push run
  #   order           the tip's failed run (id 100) and an older commit's success run (id 200): commit order, not run order, decides
  #   dispatch        the tip has only a workflow_dispatch success run, no push run · unread  the read fails (rc 1)
  #   norun:<sha>     that commit has no run at all, the others are green · redat4d  green on the first read of the tip, failed on the second
  _lgh_pushrun() {
    printf '%s\n' "d='$1'" "k='$2'" > "$1/pushrun"
    cat >> "$1/pushrun" <<'EOF'
sha=$(printf '%s' "$1" | sed -n 's/.*head_sha=\([0-9a-f]*\).*/\1/p')
row() { printf '{"id":%s,"path":".github/workflows/ci.yml","run_number":1,"run_attempt":1,"status":"completed","conclusion":"%s","head_sha":"%s","head_branch":"main","event":"%s"}\n' "$1" "$2" "$sha" "$3"; }
[ -f "$d/pr-first" ] || printf '%s\n' "$sha" > "$d/pr-first"
first=0; [ "$sha" != "$(cat "$d/pr-first")" ] || first=1
case "$k" in
  unread) exit 1 ;;
  norun:*) [ "$sha" != "${k#norun:}" ] || exit 0 ;;
esac
if [ "$first" = 0 ]; then row 200 success push; exit 0; fi
case "$k" in
  red) row 101 failure push ;;
  order) row 100 failure push ;;
  dispatch) row 102 success workflow_dispatch ;;
  redat4d) n=$(cat "$d/pr-count" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$d/pr-count"
           if [ "$n" -ge 2 ]; then row 103 failure push; else row 103 success push; fi ;;
  *) row 300 success push ;;
esac
EOF
  }
  # lgh <approved-sha> <approver> -> a dir holding a `gh` shim that answers the forge-review derivation
  # as a team repo would: <approver> has an APPROVED review bound to <approved-sha>, the PR author is a
  # different login. SINCE GO-IDENTITY-AND-LAND-SOD a control-plane `land` merges only on that
  # authenticated non-author approval (and needs --go-by), so every land leg that is NOT about that bar
  # supplies it here and keeps asserting its OWN reason. The shim prints the post-`--jq` TSV directly (no
  # jq dependency); the derivation itself is exercised against real jq in promotion-actuate-wired.sh.
  lgh() {
    _lgd="$(mktemp -d "$D/gh.XXXXXX")"
    # SWAS-537: `land` and `trace` also read exact-head CI evidence. The optional 3rd argument shapes that forge: by default the PR is
    # ready and its light run on <approved-sha> completed green with the gate job (the PR's head ref is `feat`); cheap (every shard
    # skipped), nogate (a run from before the gate job), redrun (the run failed), norun (no run) and apierr (the forge refuses) are the
    # TR cells' (the land cells about this evidence live in promotion-actuate-wired.sh).
    _lgk="${3:-light}"; _lgc=success; [ "$_lgk" != cheap ] || _lgc=skipped
    _lgr=success; [ "$_lgk" != redrun ] || _lgr=failure
    printf '{"id":900,"path":".github/workflows/ci.yml","run_number":1,"run_attempt":1,"status":"completed","conclusion":"%s","head_sha":"%s","head_branch":"feat","head_repository":{"full_name":"acme/kit"},"event":"pull_request"}\n' "$_lgr" "$1" > "$_lgd/evrun"
    [ "$_lgk" != norun ] || : > "$_lgd/evrun"
    for _lj in changes conformance-core conformance-selftests cf-doctor cf-export cf-export-claims cf-verify-enforced cf-claims cf-green-on-clone guard-battery guard-delta boundary-redteam h2-hermetic conformance-docs docs-links 'non-vacuity (1)'; do
      if [ "$_lgk" = noh2 ] && [ "$_lj" = h2-hermetic ]; then continue; fi   # noh2: a post-SWAS-864 run without its h2-hermetic job (an adopter's CI never has one)
      printf '{"name":"%s","conclusion":"%s"}\n' "$_lj" "$_lgc"
    done > "$_lgd/evjobs"
    printf '{"name":"conformance","conclusion":"success"}\n' >> "$_lgd/evjobs"
    printf '{"name":"a1-premise","conclusion":"success"}\n{"name":"a1-premise-full","conclusion":"success"}\n{"name":"plant-proof","conclusion":"success"}\n{"name":"shape-c-proof","conclusion":"success"}\n{"name":"aa-undef-proof","conclusion":"success"}\n' >> "$_lgd/evjobs"
    [ "$_lgk" = nogate ] || printf '{"name":"gate","conclusion":"success"}\n' >> "$_lgd/evjobs"
    {
      printf '#!/bin/sh\n'
      # SWAS-1355 T3a: LGH_GC=<dir> (the comment path's forge) logs EVERY gh call's argv to <dir>/calls.log, so a cell can prove which route, host and repo a read named
      # (an un-logged shim could pass by reading nothing). Unset in every other cell, so this adds no line to their shims.
      if [ -n "${LGH_GC:-}" ]; then printf 'printf "%%s\\n" "$*" >> "%s/calls.log"\n' "$LGH_GC"; fi
      printf 'case "$*" in\n'
      # SWAS-1291 P3a (S8b, E11): land reads the gh target (`gh repo view --json nameWithOwner,url --jq ...`) before it merges; an adopted-looking answer keeps every land cell's own result.
      printf '  "repo view"*) printf "acme/kit\\thttps://github.example/acme/kit\\n" ;;\n'
      # SWAS-1355 T3a: LGH_GC=<dir> also routes every `gh api --hostname <host> repos/<owner>/<repo>/...` read (the comment path's only spelling) to <dir>/gcrun,
      # a responder over canned files (pr.out, comments.out, reviews.out, and <route>.mode = fail | nonjson); see _gcb_fx in the SWAS-1355 T3a cells.
      if [ -n "${LGH_GC:-}" ]; then printf '  "api --hostname"*) sh "%s/gcrun" "$@" ;;\n' "$LGH_GC"; fi
      if [ -n "${4:-}" ]; then printf '  *pulls/%s\\ *) exit 1 ;;\n' "$4"; fi   # the 4th argument: a PR number the forge answers 404 for
      if [ "$_lgk" = apierr ]; then printf '  *draft*|*/actions/*|*rate_limit*) exit 1 ;;\n'; fi
      if [ -n "${LGH_NORATE:-}" ]; then printf '  *rate_limit*) exit 1 ;;\n'; fi   # LGH_NORATE=1: the forge answers the reads but REFUSES the credential-only probe (`gh api rate_limit`)
      # SWAS-1151: the red-main read (main's push runs) is matched on the query's `event=push`, BEFORE the workflows arm below, which answers the exact-head
      # read (`event=pull_request`) and so never sees it. LGH_MAIN shapes the answer (see _lgh_pushrun); the arm answers no other query.
      _lgh_pushrun "$_lgd" "${LGH_MAIN:-green}"
      printf '  *event=push*) sh "%s/pushrun" "$*" ;;\n' "$_lgd"
      printf '  *draft*) printf "false\\t%%s\\tfeat\\tacme/kit\\tacme/kit\\n" "%s" ;;\n  */actions/workflows/*) cat "%s/evrun" ;;\n  */actions/runs/*) cat "%s/evjobs" ;;\n' "$1" "$_lgd" "$_lgd"
      # LGH_NOREV=1 (SWAS-207b): the ONE-ACCOUNT forge — the reviews call answers NOTHING, so no approval can be derived
      if [ -n "${LGH_NOREV:-}" ]; then printf '  */reviews*) : ;;\n'
      else printf '  */reviews*) printf "APPROVED\\t%%s\\t%%s\\tUser\\n" "%s" "%s" ;;\n' "$1" "$2"; fi
      # SWAS-1084 V1: the session-login and repository-owner reads. The DEFAULT is a session that is not the owner (a non-owner User), so every
      # cell above this one is unaffected. LGH_V1 shapes it: session (the owner IS the session, in another case), org (an Organisation owner),
      # inst403 (the installation-token answer on `user`), rl403 (any other 403 on `user`), readfail (the owner read fails).
      case "${LGH_V1:-}" in
        inst403) printf '  "api user"*) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;\n' ;;
        rl403) printf '  "api user"*) echo "gh: You have exceeded a secondary rate limit (HTTP 403)" >&2; exit 1 ;;\n' ;;
        noise) printf '  "api user"*) echo "warning: a new release of gh is available" >&2; echo "v1-session" ;;\n' ;;   # a login on stdout, a warning on stderr
        nlogin) printf '  "api user"*) printf "v1-session\\nv1-other\\n" ;;\n' ;;   # two lines on stdout
        longlogin) printf '  "api user"*) echo "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;\n' ;;   # 40 bytes
        nulllogin) printf '  "api user"*) echo "null" ;;\n' ;;   # what jq prints for an absent .login
        *) printf '  "api user"*) echo "v1-session" ;;\n' ;;
      esac
      _lgv1o="v1-human"; _lgv1t="User"
      case "${LGH_V1:-}" in session|noise) _lgv1o="V1-Session" ;; org) _lgv1t="Organization" ;; typeunk) _lgv1t="" ;; esac
      if [ "${LGH_V1:-}" = readfail ]; then printf '  "api repos/{owner}/{repo} "*) exit 1 ;;\n'
      else printf '  "api repos/{owner}/{repo} "*) printf "%%s\\n" "%s" "%s" ;;\n' "$_lgv1o" "$_lgv1t"; fi
      # SWAS-1031: the stub records any update-branch call's arguments (appended, so a cell can count calls); the arm stays as a detector: land must never call update-branch since SWAS-1250, and a cell asserts the args file is absent
      printf '  *update-branch*) printf "%%s\\n" "$*" >> "%s" ;;\n' "$D/gh-upd.args"
      printf '  *"pr merge"*) printf "%%s\\n" "$*" >> "%s" ;;\n' "$D/gh-merge.args"
      printf '  *) printf "AuthorLogin\\n" ;;\nesac\n'
    } > "$_lgd/gh"
    chmod +x "$_lgd/gh"
    printf '%s\n' "$_lgd"
  }
  # lland <merge-cmd> <approved-sha> <class> <scope> [extra land args...] -> sets _ldc and _ld_out.
  # Runs in $LOA with PROMOTION_NOTES_REF=$LR2 so nothing here can touch the real ledger. A
  # `branch/<name>` scope is only a unique leg label here: the forge derivation needs a PR scope, so it
  # is sent as `PR #77` (the shim above answers for any PR number).
  # LLAND_RAW=1 passes <merge-cmd> to `land` unchanged; unset (or any other value) appends the pin token
  # ` --match-head-commit <approved-sha>` to it, as a caller of `land` is now expected to supply. An empty <merge-cmd> is passed through as
  # empty (land's default merge), with no pin appended.
  lland() {
    _lmc="$1"; _lasha="$2"; _lcls="$3"; _lscope="$4"; shift 4
    case "$_lscope" in branch/?*) _lscope="PR #77" ;; esac
    if [ "${LLAND_RAW:-}" = 1 ] || [ -z "$_lmc" ]; then _lmcp="$_lmc"; else _lmcp="$_lmc --match-head-commit $_lasha"; fi
    _lghd="$(lgh "$_lasha" "solo maintainer")"
    if _ld_out="$( cd "$LOA" && PATH="$_lghd:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" land \
          --ref 77 --merge-cmd "$_lmcp" --approved-sha "$_lasha" --approved-by "solo maintainer" \
          --go-by "the owner" --gate release-candidate --rung rc --class "$_lcls" \
          --scope "$_lscope" --token "GO: land at $_lasha" ${LLAND_TOK:+--lease-token "$LLAND_TOK"} "$@" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
  }
  # SWAS-1151: LLAND_TOK, when set and non-empty, is passed to `land` as --lease-token (unset in every existing cell, so they run as before; _dland sets and clears it).

  # =====================================================================================
  # SWAS-1151 PR 1, task 1: fixture plumbing, no cell. The dial, the lease in a layout copy, the red-main answer of lgh (above), the merge stubs and the plumbing
  # builders the later cells use. No existing fixture sets the dial, passes LLAND_TOK or reaches a `event=push` query, so every existing verdict and text is unchanged.
  # =====================================================================================
  # _dial_conf <on|solo> -> .kit/dials.conf staged in the cwd: LAND_BEHIND=disjoint, and MERGE_RELATIONSHIP=solo for `solo`.
  _dial_conf() {
    mkdir -p .kit
    printf 'LAND_BEHIND=disjoint\n' > .kit/dials.conf
    if [ "$1" = solo ]; then printf 'MERGE_RELATIONSHIP=solo\n' >> .kit/dials.conf; fi
    git add .kit/dials.conf
  }
  # _dial_on <name> [solo] -> mkorigin <name>, then one commit on origin's main adding the dial, so it is read at origin's tip. LOSHA is that tip.
  _dial_on() {
    mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-upd.args" "$D/gh-merge.args"
    ( set -e; cd "$LOA"; _dial_conf "${2:-on}"; git commit -qm 'declare the dial'; git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"
  }
  # _dial_behind <name> [solo|local] -> a behind head, as _l1_behind builds one: feat adds feat.txt, origin's main (the dial already in its history, so neither side's
  # listing carries it) adds newer.txt. `local` puts the dial in the PR's tree only. _l1_h is the head.
  _dial_behind() {
    _db_k="${2:-on}"
    if [ "$_db_k" = local ]; then mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-upd.args" "$D/gh-merge.args"; else _dial_on "$1" "$_db_k"; fi
    ( set -e; cd "$LOA"
      git checkout -q -b feat; printf 'f\n' > feat.txt; git add feat.txt
      if [ "$_db_k" = local ]; then _dial_conf on; fi
      git commit -qm feat-head
      git checkout -q "$LOTRUNK"; printf 'n\n' > newer.txt; git add newer.txt; git commit -qm newer
      git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    _l1_h="$(git -C "$LOA" rev-parse feat)"
  }
  # _lease_on <name> -> VERIFY becomes a layout copy of the gate under test (built as _j323 builds one; reused as is when _j323 already built a mutant copy) whose
  # scripts/ carries a stub checkout-lease.sh, so a land finds a lease at $(dirname "$0")/checkout-lease.sh. _j323 restores VERIFY after the cell. The stub answers
  # `gate` and `release` 0 and `acquire` with a `lease-token:` line; it logs its argv to $LO/lease.log; with $LO/lease.mode = held (_lease_hold) acquire answers rc 5;
  # with a sha in $LO/lease.hook (_lease_hook) acquire first force-pushes that commit (an object of $LOA) to origin's main: the "lease-take stub" of the RACE cells.
  _lease_on() {
    case "$VERIFY" in
      "$LROOT"/m323-*) _lo_d="$(dirname "$VERIFY")" ;;
      *) _lo_x="$(fx_facts "$FX_OWN")"
         tr_copy "$LROOT/l1151-$1" "${_lo_x%% *}" "${_lo_x##* }" "$(printf '%s' "$_lo_x" | cut -d' ' -f2)"
         VERIFY="$LROOT/l1151-$1/scripts/promotion-verify.sh"; _lo_d="$LROOT/l1151-$1/scripts" ;;
    esac
    printf '%s\n' '#!/bin/sh' "ctl='$LO'" \
      'printf "%s\n" "$*" >> "$ctl/lease.log"' \
      'case "$1" in' \
      '  gate|release) exit 0 ;;' \
      '  acquire)' \
      '    if [ "$(cat "$ctl/lease.mode" 2>/dev/null)" = held ]; then echo "checkout-lease: the land lease is held by another holder (fixture)" >&2; exit 5; fi' \
      '    if [ -s "$ctl/lease.hook" ]; then git -C "$ctl/A" push -q -f origin "$(cat "$ctl/lease.hook"):refs/heads/main" >/dev/null 2>&1; fi' \
      '    echo "lease-token: fixturelease"; exit 0 ;;' \
      '  sync)' \
      '    if [ -s "$ctl/sync.mode" ]; then _src="$(sed -n 1p "$ctl/sync.mode")"; sed -n 2p "$ctl/sync.mode" >&2; exit "$_src"; fi' \
      '    echo "checkout-lease: synced (fixture)"; exit 0 ;;' \
      'esac' 'exit 0' > "$_lo_d/checkout-lease.sh"
    rm -f "$LO/lease.mode" "$LO/lease.hook" "$LO/lease.log" "$LO/sync.mode"
  }
  # SWAS-1280: _lease_sync <rc> <text> -> the stub's `sync` answers <text> on stderr and exits <rc> (unset: it prints a synced line and exits 0). Every call is in lease.log.
  _lease_sync() { printf '%s\n%s\n' "$1" "$2" > "$LO/sync.mode"; }
  _lease_hold() { printf 'held\n' > "$LO/lease.mode"; }
  _lease_hook() { printf '%s\n' "$1" > "$LO/lease.hook"; }   # <sha>: acquire pushes that commit to origin's main
  # _dland <merge-cmd> <approved-sha> <scope> [land args...] -> lland as control-plane with LLAND_TOK=${_DL_TOK-fixturetok} (set _DL_TOK to the empty string for no token),
  # cleared afterwards so no later cell sees it.
  _dland() {
    _dl_mc="$1"; _dl_sha="$2"; _dl_sc="$3"; shift 3
    LLAND_TOK="${_DL_TOK-fixturetok}"; lland "$_dl_mc" "$_dl_sha" control-plane "$_dl_sc" "$@"; LLAND_TOK=""
  }
  # _mkmerge <variant> -> echoes the path of a merge stub (a bare path: no quote or parenthesis in its argv shape; lland pins it with --match-head-commit <head>). Each run
  # appends its argv to $D/gh-merge.args as the lgh `pr merge` arm does, touches $LAND_MARK, then acts on origin by plumbing only (merge-tree, commit-tree, update-index):
  #   sq squashes the head onto origin's tip and pushes it · sq+hunk | sq+path | sq+mode | sq+link | sq+gitlink: the squash plus one extra hunk in feat.txt, an extra
  #   path, a mode flip on feat.txt, an extra symlink, an extra gitlink · b2-then-sq pushes a disjoint b2.txt, then squashes onto it · sq-then-b3 squashes, then puts a
  #   disjoint b3.txt commit on top · sq-then-21 squashes, then 21 empty commits on top · none merges nothing visible.
  _mkmerge() {
    _mm_f="$D/mstub-$(printf '%s' "$1" | tr '+' '-')"
    printf '%s\n' '#!/bin/sh' "LOA='$LOA'" "V='$1'" "MARK='$LAND_MARK'" "ARGS='$D/gh-merge.args'" "IX='$D/mstub-index'" > "$_mm_f"
    cat >> "$_mm_f" <<'EOF'
for a in "$@"; do H=$a; done
printf '%s\n' "$*" >> "$ARGS"
: > "$MARK"
g() { git -C "$LOA" "$@"; }
push() { g push -q -f origin "$1:refs/heads/main"; }
kid() { printf 'stub\n' | g commit-tree "$1" -p "$2"; }
ixput() { GIT_INDEX_FILE="$IX" g update-index --add --cacheinfo "$1" "$2" "$3"; }
blob() { printf '%s\n' "$1" | g hash-object -w --stdin; }
addfile() { rm -f "$IX"; GIT_INDEX_FILE="$IX" g read-tree "$1^{tree}"; ixput 100644 "$(blob "$2")" "$2"; kid "$(GIT_INDEX_FILE="$IX" g write-tree)" "$1"; }
squash() {
  T=$(g merge-tree --write-tree "$1" "$H") || exit 1
  T=$(printf '%s\n' "$T" | head -1)
  rm -f "$IX"; GIT_INDEX_FILE="$IX" g read-tree "$T"
  case "$V" in
    sq+hunk) ixput 100644 "$(printf 'f\nextra\n' | g hash-object -w --stdin)" feat.txt ;;
    sq+path) ixput 100644 "$(blob x)" extra.txt ;;
    sq+mode) ixput 100755 "$(g rev-parse "$T:feat.txt")" feat.txt ;;
    sq+link) ixput 120000 "$(blob target)" lnk ;;
    sq+gitlink) ixput 160000 0123456789abcdef0123456789abcdef01234567 sub ;;
  esac
  kid "$(GIT_INDEX_FILE="$IX" g write-tree)" "$1"
}
g fetch -q origin main || exit 1
B=$(g rev-parse FETCH_HEAD)
case "$V" in
  none) exit 0 ;;
  b2-then-sq) B=$(addfile "$B" b2.txt) || exit 1; push "$B"; C=$(squash "$B") || exit 1; push "$C" ;;
  sq-then-b3) C=$(squash "$B") || exit 1; C=$(addfile "$C" b3.txt) || exit 1; push "$C" ;;
  sq-then-21) C=$(squash "$B") || exit 1; i=0
              while [ "$i" -lt 21 ]; do C=$(kid "$(g rev-parse "$C^{tree}")" "$C") || exit 1; i=$((i + 1)); done
              push "$C" ;;
  *) C=$(squash "$B") || exit 1; push "$C" ;;
esac
EOF
    chmod +x "$_mm_f"; printf '%s\n' "$_mm_f"
  }
  # Plumbing builders (git mktree-family commands over a scratch index; never a checkout, so a case-folding file system cannot change a fixture).
  # _p51_begin <repo> <base-commit> -> the scratch index holds the base commit's tree. _p51_put <repo> <mode> <text|sha:<40 hex>> <path> adds an entry (a text value
  # becomes a blob; a sha: value is used as is, a gitlink's included). _p51_del <repo> <path>. _p51_commit <repo> <message> <parent>... -> echoes a commit of the index tree.
  _p51_begin() {
    _p51_ix="$D/p51-index"; rm -f "$_p51_ix"
    GIT_INDEX_FILE="$_p51_ix" git -C "$1" read-tree "$2^{tree}"
  }
  _p51_put() {
    case "$3" in
      sha:*) _p51_bl="${3#sha:}" ;;
      *) _p51_bl="$(printf '%s\n' "$3" | git -C "$1" hash-object -w --stdin)" ;;
    esac
    GIT_INDEX_FILE="$_p51_ix" git -c core.precomposeunicode=false -C "$1" update-index --add --cacheinfo "$2" "$_p51_bl" "$4"
  }
  _p51_del() { GIT_INDEX_FILE="$_p51_ix" git -C "$1" update-index --force-remove -- "$2"; }
  _p51_commit() {
    _p51_r="$1"; _p51_m="$2"; shift 2
    _p51_t="$(GIT_INDEX_FILE="$_p51_ix" git -C "$_p51_r" write-tree)"
    _p51_n=$#
    for _p51_p in "$@"; do set -- "$@" -p "$_p51_p"; done
    shift "$_p51_n"
    printf '%s\n' "$_p51_m" | git -C "$_p51_r" commit-tree "$_p51_t" "$@"
  }
  _p51_g1=0123456789abcdef0123456789abcdef01234567
  _p51_g2=89abcdef0123456789abcdef0123456789abcdef
  # _p51_cross <base> -> _p51_f (head) and _p51_m (main's tip): p1 and p2 off the base, merged both ways, so the head and the tip have TWO merge bases.
  _p51_cross() {
    _p51_begin "$LOA" "$1"; _p51_put "$LOA" 100644 one p1.txt; _p51_p1="$(_p51_commit "$LOA" p1 "$1")"
    _p51_begin "$LOA" "$1"; _p51_put "$LOA" 100644 two p2.txt; _p51_p2="$(_p51_commit "$LOA" p2 "$1")"
    _p51_begin "$LOA" "$_p51_p1"; _p51_put "$LOA" 100644 two p2.txt; _p51_m1="$(_p51_commit "$LOA" m1 "$_p51_p1" "$_p51_p2")"
    _p51_begin "$LOA" "$_p51_p2"; _p51_put "$LOA" 100644 one p1.txt; _p51_m2="$(_p51_commit "$LOA" m2 "$_p51_p2" "$_p51_p1")"
    _p51_begin "$LOA" "$_p51_m1"; _p51_put "$LOA" 100644 f feat.txt; _p51_f="$(_p51_commit "$LOA" feat "$_p51_m1")"
    _p51_begin "$LOA" "$_p51_m2"; _p51_put "$LOA" 100644 n newer.txt; _p51_m="$(_p51_commit "$LOA" newer "$_p51_m2")"
  }
  # _p51_fx <name> <shape> [solo] -> a dial-on origin (_dial_on) and a behind head, _l1_h, on branch feat (not pushed); origin's main is the tip. The base (the merge base,
  # _p51_b) is pushed. Shapes (PR side / main side):
  #   foldcase  adds foo.txt / adds Foo.txt · nfcnfd  adds an NFD-spelled path / the NFC spelling of it · mode  edits z.sh / chmods z.sh
  #   modeonly  chmods m.sh / adds newer.txt · link  retargets symlink lnk / newer.txt · gitlink  moves gitlink sub / newer.txt
  #   subign    as gitlink, with .gitmodules ignore=all in the base · dirren  adds docs/a/new.md / renames docs/a/ to docs/b/ · crisscross  two merge bases
  _p51_fx() {
    _dial_on "$1" "${3:-on}"; _p51_b="$LOSHA"
    _p51_begin "$LOA" "$_p51_b"
    case "$2" in
      mode)     _p51_put "$LOA" 100644 'echo z' z.sh ;;
      modeonly) _p51_put "$LOA" 100644 'echo m' m.sh ;;
      link)     _p51_put "$LOA" 120000 a lnk ;;
      gitlink)  _p51_put "$LOA" 160000 "sha:$_p51_g1" sub ;;
      subign)   _p51_put "$LOA" 160000 "sha:$_p51_g1" sub
                _p51_put "$LOA" 100644 "$(printf '[submodule "sub"]\n\tpath = sub\n\turl = ./sub\n\tignore = all')" .gitmodules ;;
      dirren)   _p51_put "$LOA" 100644 one docs/a/one.md; _p51_put "$LOA" 100644 two docs/a/two.md ;;
    esac
    _p51_b="$(_p51_commit "$LOA" "base $2" "$_p51_b")"
    git -C "$LOA" push -q -f origin "$_p51_b:refs/heads/main" >/dev/null 2>&1
    if [ "$2" = crisscross ]; then
      _p51_cross "$_p51_b"
    else
      _p51_begin "$LOA" "$_p51_b"
      case "$2" in
        foldcase) _p51_put "$LOA" 100644 f foo.txt ;;
        nfcnfd)   _p51_put "$LOA" 100644 f "$(printf 'e\314\201.txt')" ;;
        mode)     _p51_put "$LOA" 100644 edited z.sh ;;
        modeonly) _p51_put "$LOA" 100755 'echo m' m.sh ;;
        link)     _p51_put "$LOA" 120000 b lnk ;;
        gitlink|subign) _p51_put "$LOA" 160000 "sha:$_p51_g2" sub ;;
        dirren)   _p51_put "$LOA" 100644 new docs/a/new.md ;;
        *)        _p51_put "$LOA" 100644 f feat.txt ;;
      esac
      _p51_f="$(_p51_commit "$LOA" "pr $2" "$_p51_b")"
      if [ "$2" = nfcnfd ] && ! git -C "$LOA" ls-tree -r --name-only -z "$_p51_f" | tr '\000' '\n' | grep -qF "$(printf 'e\314\201.txt')"; then
        echo "FAIL: fixture (nfcnfd): the NFD path was not stored as NFD" >&2; st=1
      fi
      _p51_begin "$LOA" "$_p51_b"
      case "$2" in
        foldcase) _p51_put "$LOA" 100644 m Foo.txt ;;
        nfcnfd)   _p51_put "$LOA" 100644 m "$(printf '\303\251.txt')" ;;
        mode)     _p51_put "$LOA" 100755 'echo z' z.sh ;;
        dirren)   _p51_del "$LOA" docs/a/one.md; _p51_del "$LOA" docs/a/two.md
                  _p51_put "$LOA" 100644 one docs/b/one.md; _p51_put "$LOA" 100644 two docs/b/two.md ;;
        *)        _p51_put "$LOA" 100644 n newer.txt ;;
      esac
      _p51_m="$(_p51_commit "$LOA" "main $2" "$_p51_b")"
    fi
    git -C "$LOA" push -q -f origin "$_p51_m:refs/heads/main" >/dev/null 2>&1
    git -C "$LOA" update-ref refs/heads/feat "$_p51_f"
    _l1_h="$_p51_f"
  }

  # SWAS-948 (C4, C5) — `land` folds --gate and --rung BEFORE any forge read or merge, and re-appends the FOLDED values for record, so the
  # (scope, gate) pick it reads back by finds the record it just wrote. The unlisted value arrives after lland's own valid pair (last wins).
  mkorigin g948gate
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/g948-gate" --gate desgin
  if [ "$_ldc" = 2 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -qF "land: invalid --gate 'desgin'"; then
    echo "PASS: 948-C4: land with an unlisted --gate is refused rc 2 before any merge, no note on origin"
  else
    echo "FAIL: 948-C4: want rc 2 + no merge + no note + \"land: invalid --gate 'desgin'\"; got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi
  mkorigin g948rung
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/g948-rung" --rung "Release candidate"
  if [ "$_ldc" = 2 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -qF "land: invalid --rung 'Release candidate'"; then
    echo "PASS: 948-C4: land with an unlisted --rung is refused rc 2 before any merge, no note on origin"
  else
    echo "FAIL: 948-C4: want rc 2 + no merge + no note + \"land: invalid --rung 'Release candidate'\"; got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi
  mkorigin g948nl
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/g948-nl" --gate "merge${_nl}"
  if [ "$_ldc" = 2 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q -e 'land: invalid --gate'; then
    echo "PASS: 948-C4: land with a gate that has a trailing newline is refused rc 2 before any merge, no note on origin"
  else
    echo "FAIL: 948-C4: want rc 2 + no merge + no note for --gate 'merge<newline>'; got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi
  mkorigin g948fold
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/g948-fold" --gate Merge --rung Integration
  _g9on="$(git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$LOSHA" 2>/dev/null || true)"
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && printf '%s\n' "$_g9on" | grep -qx 'gate: merge' && printf '%s\n' "$_g9on" | grep -qx 'rung: integration' \
     && ! printf '%s\n' "$_g9on" | grep -qx 'gate: Merge' && ! printf '%s\n' "$_g9on" | grep -qx 'rung: Integration'; then
    echo "PASS: 948-C4 fold: land --gate Merge --rung Integration finds its own record, merges the stub, and the note on origin holds the lowercase spelling"
  else
    echo "FAIL: 948-C4 fold: want rc 0 + merge + note on origin with 'gate: merge' / 'rung: integration'; got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out note=$_g9on"; st=1
  fi
  # C5: a hand-planted legacy `gate: promotion` note (the 218 in the ledger) is still READ by log and sync. The legacy note is a real record
  # rewritten in place, so its shape is whatever record writes today.
  mkorigin g948leg
  # SWAS-1093: the approved commit is ONE commit made in A and not pushed (ahead of origin's main), never LOSHA, which IS origin's tip: a merge GO
  # on the tip is labelled `order: recorded-after-merge`, and this cell plants and reads the plain shape. The rule is unchanged.
  ( cd "$LOA" && printf 'ahead\n' >> f.txt && git add f.txt && git commit -qm ahead ) >/dev/null 2>&1 \
    || { echo "FAIL: 948-C5: could not make the unpushed commit"; st=1; }
  _g9ah="$(git -C "$LOA" rev-parse HEAD)"
  g9_rl() {
    ( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" record --no-push --approved-sha "$_g9ah" --approved-by "solo maintainer" \
        --gate merge --rung integration --class control-plane --scope "PR #948" --token "GO: 948 legacy" >/dev/null 2>&1 )
  }
  g9_rl || { echo "FAIL: 948-C5: could not record the fixture note"; st=1; }
  ( cd "$LOA" && git notes --ref="$LR2" show "$_g9ah" | sed 's/^gate: merge$/gate: promotion/' | git notes --ref="$LR2" add -f -F - "$_g9ah" ) >/dev/null 2>&1 \
    || { echo "FAIL: 948-C5: could not plant the legacy note"; st=1; }
  if git -C "$LOA" notes --ref="$LR2" show "$_g9ah" 2>/dev/null | grep -qx 'gate: promotion'; then :; else echo "FAIL: 948-C5: the planted note carries no 'gate: promotion' line (the cell would be vacuous)"; st=1; fi
  if _g9lg="$( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" log 2>&1 )" && printf '%s' "$_g9lg" | grep -qF "$_g9ah"; then
    echo "PASS: 948-C5: log still reads a planted 'gate: promotion' note"
  else echo "FAIL: 948-C5: log did not list the planted legacy note; out=$_g9lg"; st=1; fi
  if _g9sy="$( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" sync --dry-run 2>&1 )" && ! printf '%s' "$_g9sy" | grep -qF "invalid --gate"; then
    echo "PASS: 948-C5: sync --dry-run still accepts a planted 'gate: promotion' note (rc 0, no gate refusal)"
  else echo "FAIL: 948-C5: sync --dry-run refused or errored on the planted legacy note; out=$_g9sy"; st=1; fi
  # (the legacy-beside-new coexistence cell, 948-COEX, is in the go-bound area below, on a solo base where go-bound judges)

  # (+) LIVENESS: a valid record + a stub merge -> rc 0, the stub ran, AND the GO note is ON ORIGIN
  #     (not merely local — the property #658 was missing). This exercises step-2's on-origin confirm.
  mkorigin live
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-live"
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA"; then
    echo "PASS: land liveness: a valid record + stub merge bound the GO note ON ORIGIN and ran the merge"
  else
    echo "FAIL: land liveness: want rc=0 + merge + note-on-origin, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) onorigin=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # =====================================================================================
  # SWAS-537 TR1-TR4 — `trace --recent`'s DETECTIVE evidence leg (ruling Q1: it prints and counts, and the exit code NEVER moves). A trunk
  # commit bound to a note naming PR 55 is read through the forge shim (lgh's 3rd argument shapes the forge). Every cell asserts the
  # exit code beside the printed lines, because "rc unchanged" is the contract.
  TRD="$D/tr537"; rm -rf "$TRD"; mkdir -p "$TRD"
  ( set -e; cd "$TRD"; git init -q -b main; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
    printf 'a\n' > f.txt; git add f.txt; git commit -qm 'squash merge of PR 55'
    _trc="$(git rev-parse HEAD)"
    printf 'record: promotion GO (approve->execute->log)\napproved-sha: %s\napproved-tree: %s\ngate: promotion\nkit-row: TR-ROW\nscope: PR #55\n' "$_trc" "$(git rev-parse 'HEAD^{tree}')" \
      | git notes --ref=promotions add -f -F - "$_trc" ) >/dev/null 2>&1 || { echo "FAIL: could not build the TR fixture"; st=1; }
  TRC="$(git -C "$TRD" rev-parse HEAD)"; TRC12="$(printf '%s' "$TRC" | cut -c1-12)"
  fx_like_own "$TRD"
  tr_run() {   # <forge kind|NOCRED> -> _trx_rc, _trx_out (a window of exactly the one bound commit)
    if [ "$1" = NOCRED ]; then _trg="$(mktemp -d "$D/gh.XXXXXX")"; printf '#!/bin/sh\nexit 1\n' > "$_trg/gh"; chmod +x "$_trg/gh"
    else _trg="$(lgh "$TRC" x "$1")"; fi
    if _trx_out="$( cd "$TRD" && PATH="$_trg:$PATH" $VSH "$VERIFY" trace --recent "${TRN:-1}" --from main 2>&1 )"; then _trx_rc=0; else _trx_rc=$?; fi
  }
  tr_cell() {  # <label> <forge kind> <expected rc> <needle> [must-not-contain]
    tr_run "$2"
    if [ "$_trx_rc" = "$3" ] && printf '%s' "$_trx_out" | grep -qF -e "$4" \
       && { [ -z "${5:-}" ] || ! printf '%s' "$_trx_out" | grep -qF -e "$5"; }; then echo "PASS: $1 (rc $_trx_rc)"
    else echo "FAIL: $1: want rc $3 + '$4'${5:+ and no '$5'}; got rc $_trx_rc; out=$_trx_out"; st=1; fi
  }
  if [ "$FX_KIND" = adopter ]; then fx_skip "TR1/TR2a-c/TR3/TR3b/TR3c/TR4"; else
  tr_cell "TR1: exact-head light evidence -> no flag, 1 commit read" light 0 "evidence leg: 0 FLAG(s) over 1 commit(s) read" "FLAG admin-merge"
  tr_cell "TR2a: a cheap run -> FLAG + count, rc unchanged" cheap 0 "FLAG admin-merge: $TRC12 head $TRC12 merged without exact-head light evidence (needed-job-not-success:changes)"
  tr_cell "TR2a: the summary counts the flag" cheap 0 "evidence leg: 1 FLAG(s) over 1 commit(s) read"
  tr_cell "TR2b: a red run -> FLAG run-not-success" redrun 0 "(run-not-success)"
  tr_cell "TR2c: no run at all -> FLAG no-graded-run" norun 0 "(no-graded-run)"
  tr_cell "TR3: no forge credential -> ONE UNVERIFIED line, no flag, rc unchanged" NOCRED 0 "evidence leg: UNVERIFIED (the first forge read failed" "FLAG admin-merge"
  tr_cell "TR3b: a forge that refuses every read -> the same UNVERIFIED, never a flag and never an ok" apierr 0 "evidence leg: UNVERIFIED" "0 FLAG(s)"
  tr_run NOCRED
  if [ "$(printf '%s\n' "$_trx_out" | grep -c '^evidence leg: UNVERIFIED')" = 1 ]; then echo "PASS: TR3c: exactly one UNVERIFIED line"
  else echo "FAIL: TR3c: want exactly one UNVERIFIED line; out=$_trx_out"; st=1; fi
  tr_cell "TR4: a run from before the gate job -> accepted as pre-gate, no flag" nogate 0 "pre-gate" "FLAG admin-merge"
  fi
  # rc parity: with a recordless commit on top (rc 1 today) the evidence leg moves nothing, flagged, unverified or ok.
  ( cd "$TRD" && printf 'b\n' >> f.txt && git commit -qam 'recordless merge' ) >/dev/null 2>&1
  TRN=2
  for _trk in light cheap NOCRED; do
    tr_run "$_trk"
    if [ "$_trx_rc" = 1 ] && printf '%s' "$_trx_out" | grep -qF -e 'has no promotion note'; then echo "PASS: TR-RC: a recordless commit in the window still reds (rc 1) with the evidence leg '$_trk'"
    else echo "FAIL: TR-RC ($_trk): want rc 1; got $_trx_rc; out=$_trx_out"; st=1; fi
  done
  TRN=1

  # =====================================================================================
  # SWAS-537 FIX ROUND, the trace leg. M1: the leg turns OFF only on proof of no credential, the FIRST forge read in the window
  # failing; after a successful read, a failing per-PR read prints a per-commit UNVERIFIED line and the walk goes on; the summary
  # counts FLAG, ok and UNVERIFIED commits and says PARTIAL when some were read. H1: the leg is scoped to the kit pipeline (the
  # decider beside the classifier AND a `gate:` job in that checkout's ci.yml): neither -> ONE N/A line; exactly one -> UNVERIFIED
  # kit-pipeline-half-present. A cell with a trailing sed script is a MUTANT: it rewrites a throwaway COPY of the gate (never a
  # switch in the shipped file) and passes only if the same assertion then FAILS. The window is two trunk commits: A (note PR #55,
  # oldest, walked first) then B (note PR #56).
  TR2D="$D/tr537b"; rm -rf "$TR2D"; mkdir -p "$TR2D"
  ( set -e; cd "$TR2D"; git init -q -b main; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
    printf 'a\n' > f.txt; git add f.txt; git commit -qm 'squash merge of PR 55'
    _ta1="$(git rev-parse HEAD)"; printf '%s\n' "$_ta1" > .ta1
    printf 'record: promotion GO (approve->execute->log)\napproved-sha: %s\napproved-tree: %s\ngate: promotion\nkit-row: TR-ROW\nscope: PR #55\n' "$_ta1" "$(git rev-parse 'HEAD^{tree}')" \
      | git notes --ref=promotions add -f -F - "$_ta1"
    printf 'b\n' >> f.txt; git commit -qam 'squash merge of PR 56'
    _ta2="$(git rev-parse HEAD)"
    printf 'record: promotion GO (approve->execute->log)\napproved-sha: %s\napproved-tree: %s\ngate: promotion\nkit-row: TR-ROW\nscope: PR #56\n' "$_ta1" "$(git rev-parse 'HEAD^{tree}')" \
      | git notes --ref=promotions add -f -F - "$_ta2" ) >/dev/null 2>&1 || { echo "FAIL: could not build the TR2 fixture"; st=1; }
  TA1="$(cat "$TR2D/.ta1" 2>/dev/null || true)"; TA2="$(git -C "$TR2D" rev-parse HEAD)"; TA12="$(printf '%s' "$TA1" | cut -c1-12)"; TB12="$(printf '%s' "$TA2" | cut -c1-12)"
  tr_copy() {  # <dir> <decider 0|1> <gate-job 0|1> [<marker 0|1> = the decider's] : a COPY of the gate in a kit-or-adopter layout (the classifier is always beside it)
    mkdir -p "$1/scripts" "$1/conformance" "$1/.github/workflows"
    cp "$VERIFY" "$1/scripts/promotion-verify.sh"
    cp "$(dirname "$VERIFY")/kit-mode-lib.sh" "$1/scripts/kit-mode-lib.sh"   # S8a: the adopted stub (+ relaxation) beside the copy
    cp "$(dirname "$VERIFY")/../conformance/ci-classify-changes.sh" "$1/conformance/ci-classify-changes.sh"
    if [ "$2" = 1 ]; then : > "$1/conformance/ci-gate-state.sh"; fi
    if [ "${4:-$2}" = 1 ]; then : > "$1/conformance/adopter-census.sh"; fi
    if [ "$3" = 1 ]; then printf 'jobs:\n  gate:\n    runs-on: x\n  changes:\n    needs: gate\n' > "$1/.github/workflows/ci.yml"
    else printf 'jobs:\n  changes:\n    runs-on: x\n' > "$1/.github/workflows/ci.yml"; fi
  }
  # tr_lay <label> <decider> <gate-job> <forge kind> <404-pr|-> <rc> <needle> <must-not|-> [<sed-script> = a mutant] [<repo decider> <repo gate-job> = the copy's] [<copy marker> = the decider's] [<repo marker> = the repo decider's] — trace --recent 2 through a gate COPY
  tr_lay() {
    _tl_dir="$D/trlay"; rm -rf "$_tl_dir"; tr_copy "$_tl_dir" "$2" "$3" "${12:-$2}"; _tl_mut=0
    fx_layout "$TR2D" "${10:-$2}" "${11:-$3}" "${13:-${10:-${12:-$2}}}"
    if [ -n "${9:-}" ]; then
      _tl_mut=1; cp "$_tl_dir/scripts/promotion-verify.sh" "$_tl_dir/orig.sh"; sed "$9" "$_tl_dir/orig.sh" > "$_tl_dir/scripts/promotion-verify.sh"
      if cmp -s "$_tl_dir/orig.sh" "$_tl_dir/scripts/promotion-verify.sh"; then echo "FAIL: $1: the mutant script changed nothing (it no longer matches the gate)"; st=1; return 0; fi
    fi
    _trg="$(lgh "$TA1" x "$4" "$([ "$5" = - ] || printf '%s' "$5")")"
    if _tl_out="$( cd "$TR2D" && PATH="$_trg:$PATH" $VSH "$_tl_dir/scripts/promotion-verify.sh" trace --recent "${TRW:-2}" --from main 2>&1 )"; then _tl_rc=0; else _tl_rc=$?; fi
    if [ "$_tl_rc" = "$6" ] && printf '%s' "$_tl_out" | grep -qF -e "$7" && { [ "$8" = - ] || ! printf '%s' "$_tl_out" | grep -qF -e "$8"; }; then _tl_ok=0; else _tl_ok=1; fi
    if [ "$_tl_mut" = 1 ]; then
      if [ "$_tl_ok" = 0 ]; then echo "FAIL: $1: the mutant SURVIVED (the cell passed against the broken gate)"; st=1; else echo "PASS: $1: the mutant is killed (the cell fails against it)"; fi
    elif [ "$_tl_ok" = 0 ]; then echo "PASS: $1 (rc $_tl_rc)"
    else echo "FAIL: $1: want rc $6 + '$7'$([ "$8" = - ] || printf ' and no %s' "$8"); got rc $_tl_rc; out=$_tl_out"; st=1; fi
  }
  TRM1A="evidence leg: PARTIAL — 1 FLAG(s), 0 ok, 0 pre-gate, 1 UNVERIFIED over 1 commit(s) read"
  tr_lay "M1a: a FLAG for the cheap commit read first, then the 404 PR -> its own UNVERIFIED line, the walk goes on" 1 1 cheap 56 0 "evidence leg: $TB12 UNVERIFIED (forge read failed)" -
  tr_lay "M1a: ... and the FLAG line for the cheap one" 1 1 cheap 56 0 "FLAG admin-merge: $TA12 head $TA12 merged without exact-head light evidence (needed-job-not-success:changes)" -
  tr_lay "M1a: ... and the summary says PARTIAL with the counts" 1 1 cheap 56 0 "$TRM1A" "no commit was checked"
  # M1b (fix round 2): a failing FIRST read with a WORKING credential (the credential-only probe `gh api rate_limit` answers) is that commit's
  # own UNVERIFIED line and the walk goes on, so the newer cheap commit B is still FLAGged. M1d: the probe fails too -> the single line.
  tr_lay "M1b: a 404 on the OLDEST PR with a working credential -> that commit's own UNVERIFIED line" 1 1 cheap 55 0 "evidence leg: $TA12 UNVERIFIED (forge read failed)" "the first forge read failed"
  tr_lay "M1b: ... and the newer cheap commit is still FLAGged" 1 1 cheap 55 0 "FLAG admin-merge: $TB12 head $TA12 merged without exact-head light evidence (needed-job-not-success:changes)" -
  tr_lay "M1b: ... and the summary says PARTIAL with the counts" 1 1 cheap 55 0 "evidence leg: PARTIAL — 1 FLAG(s), 0 ok, 0 pre-gate, 1 UNVERIFIED over 1 commit(s) read" "no commit was checked"
  LGH_NORATE=1
  tr_lay "M1d: the FIRST read fails AND the credential probe fails -> the single UNVERIFIED line, no flag, no partial" 1 1 cheap 55 0 "evidence leg: UNVERIFIED (the first forge read failed" "PARTIAL"
  tr_lay "M1d: ... and it never claims there is no credential" 1 1 cheap 55 0 "evidence leg: UNVERIFIED" "no forge credential"
  tr_lay "M1d: ... and no per-commit line follows" 1 1 cheap 55 0 "evidence leg: UNVERIFIED" "FLAG admin-merge"
  tr_lay "M1m2-mutant: the leg is never turned off (the failed probe is ignored)" 1 1 cheap 55 0 "evidence leg: UNVERIFIED (the first forge read failed" "PARTIAL" 's/if \[ "\$_tr_ev_n" -eq 0 \] && ! gh api rate_limit >\/dev\/null 2>&1; then _tr_ev_on=0/if false; then _tr_ev_on=0/'
  tr_lay "M1m4-mutant: the probe verdict is inverted" 1 1 cheap 55 0 "evidence leg: UNVERIFIED (the first forge read failed" "PARTIAL" 's/&& ! gh api rate_limit/\&\& gh api rate_limit/'
  LGH_NORATE=
  tr_lay "M1c: every read ok -> the summary counts FLAG, ok and UNVERIFIED" 1 1 light - 0 "evidence leg: 0 FLAG(s) over 2 commit(s) read (2 ok, 0 pre-gate, 0 UNVERIFIED)" "PARTIAL"
  tr_lay "M1m1-mutant: any failed read turns the leg off" 1 1 cheap 56 0 "$TRM1A" "no commit was checked" 's/if \[ "\$_tr_ev_n" -eq 0 \] && ! gh api rate_limit >\/dev\/null 2>&1; then _tr_ev_on=0/if true; then _tr_ev_on=0/'
  tr_lay "M1m3-mutant: the probe is not made (a failing first read always turns the leg off)" 1 1 cheap 55 0 "evidence leg: $TA12 UNVERIFIED (forge read failed)" "the first forge read failed" 's/ && ! gh api rate_limit >\/dev\/null 2>&1; then _tr_ev_on=0/; then _tr_ev_on=0/'
  tr_lay "H1-TR-a: an adopter layout -> the N/A line, once, no flag" 0 0 cheap - 0 "exact-head CI evidence: N/A (not the kit's own CI pipeline)" "FLAG admin-merge"
  tr_lay "H1-TR-b: a kit layout with a cheap run -> the FLAG" 1 1 cheap - 0 "FLAG admin-merge: $TA12" "N/A"
  tr_lay "H1-TR-c: decider only -> UNVERIFIED kit-pipeline-half-present, no flag" 1 0 cheap - 0 "evidence leg: UNVERIFIED (kit-pipeline-half-present" "FLAG admin-merge" "" "" "" 0
  tr_lay "H1-TR-d: an adopter's own gate job (no decider, no marker) -> the N/A line, no flag (SWAS-641)" 0 1 cheap - 0 "exact-head CI evidence: N/A (not the kit's own CI pipeline)" "FLAG admin-merge"
  tr_lay "H1-TR-e: the marker only -> UNVERIFIED kit-pipeline-half-present, no flag (SWAS-641)" 0 0 cheap - 0 "evidence leg: UNVERIFIED (kit-pipeline-half-present" "FLAG admin-merge" "" "" "" 1
  # SWAS-864: PG_NEEDED lists the kit-only join h2-hermetic, so the exact-head predicate must stay kit-only. An adopter layout reads its CI as N/A
  # before any job list is read (pv_ci_evidence and trace both stop at the layout), so a run with no h2-hermetic job is never refused for it; the kit layout does refuse it.
  tr_lay "H2-TR-a: an adopter layout whose CI run has no h2-hermetic job -> the N/A line, never needed-job-missing:h2-hermetic" 0 0 noh2 - 0 "exact-head CI evidence: N/A (not the kit's own CI pipeline)" "needed-job-missing:h2-hermetic"
  tr_lay "H2-TR-b: a kit layout whose CI run has no h2-hermetic job -> FLAG naming needed-job-missing:h2-hermetic" 1 1 noh2 - 0 "needed-job-missing:h2-hermetic" "N/A"
  # H2m-TR-1 is killed by its positive N/A needle, as H1m-TR-1 is; its must-not on needed-job-missing:h2-hermetic is the stronger proof only when paired with H2-TR-b.
  tr_lay "H2m-TR-1-mutant: the adopter branch runs the leg, so the missing h2-hermetic is held against an adopter" 0 0 noh2 - 0 "exact-head CI evidence: N/A (not the kit's own CI pipeline)" "needed-job-missing:h2-hermetic" 's/^    adopter\/adopter) _pv_ev_layout=adopter ;;/    adopter\/adopter) _pv_ev_layout=kit ;;/'
  tr_lay "H1m-TR-1-mutant: the adopter branch runs the leg" 0 0 cheap - 0 "exact-head CI evidence: N/A (not the kit's own CI pipeline)" "FLAG admin-merge" 's/^    adopter\/adopter) _pv_ev_layout=adopter ;;/    adopter\/adopter) _pv_ev_layout=kit ;;/'
  tr_lay "H1m-TR-2-mutant: the kit branch skips the leg" 1 1 cheap - 0 "FLAG admin-merge: $TA12" "N/A" 's/^    kit\/kit)         _pv_ev_layout=kit ;;/    kit\/kit)         _pv_ev_layout=adopter ;;/'
  tr_lay "H1m-TR-3-mutant: the half branch skips the leg" 1 0 cheap - 0 "evidence leg: UNVERIFIED (kit-pipeline-half-present" "FLAG admin-merge" 's/^    half\/\*|\*\/half)   _pv_ev_layout=refuse;/    half\/*|*\/half)   _pv_ev_layout=adopter;/'
  # LM-TR (fix round 2): the layout is read at the gate's own checkout AND the repository trace runs in. A mismatch either way prints ONE
  # UNVERIFIED line naming the token and both layouts, flags nothing, and leaves the exit code alone; a mutant per branch.
  tr_lay "LM-TR-a: an adopter-looking gate copy in a kit-layout repository -> UNVERIFIED layout-mismatch naming both layouts, no flag" 0 0 cheap - 0 "evidence leg: UNVERIFIED (layout-mismatch: this script's checkout reads adopter and the repository it operates on reads kit)" "FLAG admin-merge" "" 1 1
  tr_lay "LM-TR-b: a kit-layout gate copy in an adopter repository -> UNVERIFIED layout-mismatch naming both layouts, no flag" 1 1 cheap - 0 "evidence leg: UNVERIFIED (layout-mismatch: this script's checkout reads kit and the repository it operates on reads adopter)" "FLAG admin-merge" "" 0 0
  tr_lay "LM-TR-c: the repository is half -> UNVERIFIED kit-pipeline-half-present naming both layouts" 1 1 cheap - 0 "evidence leg: UNVERIFIED (kit-pipeline-half-present: this script's checkout reads kit and the repository it operates on reads half)" "FLAG admin-merge" "" 1 0
  tr_lay "LM-TR-m1-mutant: the mismatch branch fails open (adopter, the N/A line)" 0 0 cheap - 0 "evidence leg: UNVERIFIED (layout-mismatch" "N/A" 's/^    \*)               _pv_ev_layout=refuse; _pv_ev_lay_reason=layout-mismatch ;;/    *)               _pv_ev_layout=adopter ;;/' 1 1
  tr_lay "LM-TR-m2-mutant: the repository location is never read" 0 0 cheap - 0 "evidence leg: UNVERIFIED (layout-mismatch" "N/A" 's/_pl_repo="\$(pv_ev_lay_of "\$_pl_top")"/_pl_repo="$_pl_own"/' 1 1
  # no repository at all: the trace verb needs a repository to walk, so the no-git branch is proved by the evidence verb (promotion-actuate-wired.sh LM-d).
  # L4: a third commit whose note is scoped to a branch names no PR; a window of just that commit prints the per-commit UNVERIFIED line.
  ( cd "$TR2D" && printf 'c\n' >> f.txt && git commit -qam 'merge of branch x' && _tc3="$(git rev-parse HEAD)" \
    && printf 'record: promotion GO (approve->execute->log)\napproved-sha: %s\napproved-tree: %s\ngate: promotion\nkit-row: TR-ROW\nscope: branch/x\n' "$_tc3" "$(git rev-parse 'HEAD^{tree}')" \
      | git notes --ref=promotions add -f -F - "$_tc3" ) >/dev/null 2>&1 || { echo "FAIL: could not extend the TR2 fixture"; st=1; }
  TRW=1
  tr_lay "L4: a branch-scoped note prints a per-commit UNVERIFIED line, never a read, and the summary says none was read" 1 1 light - 0 "UNVERIFIED (the note's scope is not a PR id" "FLAG admin-merge"
  tr_lay "L4: ... and no commit was read" 1 1 light - 0 "evidence leg: UNVERIFIED — no commit was read" "PARTIAL"
  TRW=2
  rm -rf "$D/trlay" 2>/dev/null || true

  # =====================================================================================
  # SWAS-724 — `record --token-file`: the owner's GO words from a file, verbatim, never re-spelled. The agent guard refuses
  # one bare word on a command line wherever it sits, so a GO whose words hold that word ("...the full security read...")
  # could not be recorded through --token. R27 reads command lines, not file contents, and the line that runs this check
  # carries no such word, so cell 1 writes it literally here. Own throwaway repo (an own ledger) under $D/tfroot:
  #   repo/ the work tree · t/ the TMPDIR every cell runs with · out/ a directory under NEITHER root.
  # Every refusal cell asserts rc 2, the loader's OWN sentence and a byte-identical ledger ref. A cell with a sed script is a
  # MUTANT (M-TF1..4): it rewrites a throwaway COPY of the producer and passes only if the same refusal cell then FAILS.
  # =====================================================================================
  TFB="$D/tfroot"; TFR="$TFB/repo"; TFT="$TFB/t"; TFO="$TFB/out"; TF_V="$VERIFY"
  rm -rf "$TFB"; mkdir -p "$TFR" "$TFT/.hid" "$TFO"
  ( set -e; cd "$TFR"; git init -q -b main; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
    printf 'a\n' > f.txt; git add f.txt; git commit -qm 'token-file fixture' ) >/dev/null 2>&1 || { echo "FAIL: could not build the token-file fixture"; st=1; }
  TFC="$(git -C "$TFR" rev-parse HEAD 2>/dev/null)" || TFC=none
  tf_ledger() { git -C "$TFR" rev-parse -q --verify refs/notes/promotions 2>/dev/null || echo none; }
  tf_rec() {   # <TMPDIR for the run> <record args...> -> _tf_rc, _tf_out
    _tf_td="$1"; shift
    if _tf_out="$( cd "$TFR" && TMPDIR="$_tf_td" $VSH "$TF_V" record --no-push --approved-sha "$TFC" --approved-by "solo maintainer" \
          --gate merge --rung integration --class Ordinary --scope "branch/tf724" "$@" 2>&1 )"; then _tf_rc=0; else _tf_rc=$?; fi
  }
  tf_note() { git -C "$TFR" notes --ref=promotions show "$TFC" 2>/dev/null | grep -v '^recorded-at:' || true; }
  tf_refused() {   # <TMPDIR> <needle> <record args...>: 0 only when rc 2 + the needle + the ledger ref unchanged
    _tfr_td="$1"; _tfr_nd="$2"; shift 2
    _tfr_pre="$(tf_ledger)"; tf_rec "$_tfr_td" "$@"; _tfr_post="$(tf_ledger)"
    [ "$_tf_rc" = 2 ] && [ "$_tfr_pre" = "$_tfr_post" ] && printf '%s' "$_tf_out" | grep -qF -e "$_tfr_nd"
  }
  tf_cell() {   # <label> <TMPDIR> <needle> <record args...>
    _tfc_l="$1"; shift
    if tf_refused "$@"; then echo "PASS: $_tfc_l (rc 2, the loader's sentence, ledger untouched)"
    else echo "FAIL: $_tfc_l: want rc 2 + '$2' + an untouched ledger; got rc $_tf_rc; out=$_tf_out"; st=1; fi
  }
  tf_mut() {   # <label> <sed script> <TMPDIR> <needle> <record args...>: the same refusal cell must FAIL against the mutant
    _tfm_l="$1"; _tfm_s="$2"; shift 2
    rm -rf "$D/tfmut"; mkdir -p "$D/tfmut/scripts" "$D/tfmut/conformance"
    cp "$VERIFY" "$D/tfmut/orig.sh"; cp "$(dirname "$VERIFY")/../conformance/ci-classify-changes.sh" "$D/tfmut/conformance/ci-classify-changes.sh" 2>/dev/null || true
    sed "$_tfm_s" "$D/tfmut/orig.sh" > "$D/tfmut/scripts/promotion-verify.sh"
    if cmp -s "$D/tfmut/orig.sh" "$D/tfmut/scripts/promotion-verify.sh"; then echo "FAIL: $_tfm_l: the mutant script changed nothing (it no longer matches the producer)"; st=1; return 0; fi
    TF_V="$D/tfmut/scripts/promotion-verify.sh"
    # killed only when the cell fails AND the mutant run RECORDED (rc 0), not merely failed for another reason;
    # TF_MUT_WANT (when set) is the approval-token the mutant must have written into the note.
    _tfm_dead=1
    if tf_refused "$@"; then _tfm_dead=0
    elif [ "$_tf_rc" != 0 ]; then _tfm_dead=0
    elif [ -n "${TF_MUT_WANT:-}" ] && [ "$(tf_note | sed -n 's/^approval-token: //p')" != "$TF_MUT_WANT" ]; then _tfm_dead=0; fi
    if [ "$_tfm_dead" = 0 ]; then echo "FAIL: $_tfm_l: the mutant SURVIVED, or failed for another reason (rc $_tf_rc; want rc 0, a recorded note${TF_MUT_WANT:+ with approval-token $TF_MUT_WANT}); out=$_tf_out"; st=1
    else echo "PASS: $_tfm_l: the mutant is killed (the refusal cell fails against it and the mutant recorded)"; fi
    TF_V="$VERIFY"
  }

  # Cell 1: the owner's words, with the R27 word, recorded from a file and read back byte-identical.
  printf '%s\n' 'GO 717 design, with the full security read, as recommended' > "$TFT/r27"
  tf_rec "$TFT" --token-file "$TFT/r27"
  _tf_got="$(tf_note | sed -n 's/^approval-token: //p')"; _tf_want="\"$(cat "$TFT/r27")\""
  if [ "$_tf_rc" = 0 ] && [ "$_tf_got" = "$_tf_want" ]; then echo "PASS: TF1: a token holding the R27 word records from a file, byte-identical in the note"
  else echo "FAIL: TF1: want rc 0 and the note's approval-token == $_tf_want; got rc $_tf_rc, '$_tf_got'; out=$_tf_out"; st=1; fi
  # Cell 2: parity. The same words (no R27 word) by --token and by --token-file write the same note bytes (but the timestamp).
  printf '%s\n' 'GO: merge #724 parity' > "$TFT/par"
  tf_rec "$TFT" --token 'GO: merge #724 parity'; _tf_rc1=$_tf_rc; _tf_n1="$(tf_note)"
  tf_rec "$TFT" --token-file "$TFT/par"; _tf_n2="$(tf_note)"
  if [ "$_tf_rc1" = 0 ] && [ "$_tf_rc" = 0 ] && [ -n "$_tf_n1" ] && [ "$_tf_n1" = "$_tf_n2" ]; then echo "PASS: TF2: --token and --token-file write byte-identical notes"
  else echo "FAIL: TF2: rc $_tf_rc1/$_tf_rc; notes differ or are empty: [$_tf_n1] vs [$_tf_n2]"; st=1; fi

  # Cell 3: the refusals. Fixtures are built here at run time (no literal control byte, NUL or secret shape in this file).
  printf '%s\n' 'GO fine' > "$TFT/good"; ln -s "$TFT/good" "$TFT/link"
  printf '%s\n' 'GO fine' > "$TFO/tok"; printf '%s\n' 'GO fine' > "$TFT/.hid/tok"
  printf 'GO\nGO\n' > "$TFT/nl"; printf 'GO\n\n' > "$TFT/nl2"; printf 'GO\000x\n' > "$TFT/nul"
  : > "$TFT/empty"; head -c 4097 /dev/zero | LC_ALL=C tr '\000' 'a' > "$TFT/big"
  printf 'GO\001x\n' > "$TFT/ctl"; printf 'GO ghp_%036d\n' 0 > "$TFT/sec"
  tf_cell "TF3a: --token (even empty) and --token-file together" "$TFT" "give the token one way" --token "" --token-file "$TFT/good"
  tf_cell "TF3b: --token-file given twice" "$TFT" "was given twice" --token-file "$TFT/good" --token-file "$TFT/good"
  tf_cell "TF3c: a symlink" "$TFT" "must not be a symlink" --token-file "$TFT/link"
  tf_cell "TF3d: a path under neither the repo root nor TMPDIR" "$TFT" "must sit under the repo root" --token-file "$TFO/tok"
  tf_cell "TF3e: a dot component below the root" "$TFT" "must sit under the repo root" --token-file "$TFT/.hid/tok"
  tf_cell "TF3f: an embedded newline" "$TFT" "must hold exactly one line" --token-file "$TFT/nl"
  tf_cell "TF3g: two trailing newlines" "$TFT" "must hold exactly one line" --token-file "$TFT/nl2"
  tf_cell "TF3h: a NUL byte (mapped, then refused as a control character)" "$TFT" "control character" --token-file "$TFT/nul"
  tf_cell "TF3i: an empty file" "$TFT" "must be 1..4096 bytes" --token-file "$TFT/empty"
  tf_cell "TF3j: 4097 bytes" "$TFT" "must be 1..4096 bytes" --token-file "$TFT/big"
  tf_cell "TF3k: a control byte" "$TFT" "control character" --token-file "$TFT/ctl"
  tf_cell "TF3l: a secret shape" "$TFT" "token shape" --token-file "$TFT/sec"
  tf_cell "TF3m: --token-file with no value" "$TFT" "needs a path" --token-file
  # Cell 3 additions (reviewer Minors): a lone newline holds no content; a path with a non-printable byte; a dot component
  # below the REPO root; a file under the repo root accepted (TMPDIR points elsewhere, so only the repo root admits it).
  printf '\n' > "$TFT/lone"
  tf_cell "TF3n: a file holding only a newline" "$TFT" "holds no content" --token-file "$TFT/lone"
  _tf_badp="$TFT/bad$(printf '\001')name"; printf '%s\n' 'GO fine' > "$_tf_badp"
  tf_cell "TF3o: a path with a non-printable byte" "$TFT" "printable ASCII" --token-file "$_tf_badp"
  mkdir -p "$TFR/.dot" "$TFR/docs"; printf '%s\n' 'GO fine' > "$TFR/.dot/tok"; printf '%s\n' 'GO in repo' > "$TFR/docs/tok"
  tf_cell "TF3p: a dot component below the repo root" "$TFO" "must sit under the repo root" --token-file "$TFR/.dot/tok"
  tf_rec "$TFO" --token-file "$TFR/docs/tok"
  if [ "$_tf_rc" = 0 ] && [ "$(tf_note | sed -n 's/^approval-token: //p')" = '"GO in repo"' ]; then echo "PASS: TF3q: a file under the repo root is accepted (TMPDIR elsewhere)"
  else echo "FAIL: TF3q: want rc 0 and 'GO in repo'; got rc $_tf_rc; out=$_tf_out"; st=1; fi
  # Cell 4: the boundary. A 4095-byte line plus its newline is exactly 4096 raw bytes: accepted, the line verbatim.
  head -c 4095 /dev/zero | LC_ALL=C tr '\000' 'a' > "$TFT/edge"; printf '\n' >> "$TFT/edge"
  tf_rec "$TFT" --token-file "$TFT/edge"
  _tf_got="$(tf_note | sed -n 's/^approval-token: //p')"; _tf_want="\"$(head -c 4095 "$TFT/edge")\""
  if [ "$_tf_rc" = 0 ] && [ "$_tf_got" = "$_tf_want" ]; then echo "PASS: TF4: a 4096-byte file (4095-byte line + newline) records, the line verbatim"
  else echo "FAIL: TF4: want rc 0 and the 4095-byte line verbatim; got rc $_tf_rc; out=$_tf_out"; st=1; fi
  # Mutants. TF_MUT_WANT is reset first so an inherited environment value cannot leak into M-TF1 and M-TF2.
  TF_MUT_WANT=
  tf_mut "M-TF1: the sentinel removed (a plain command substitution eats every trailing newline)" 's/; printf x)$/)/;s/^  _tf_v=\${_tf_v%x}$/  _tf_v=$_tf_v/' "$TFT" "must hold exactly one line" --token-file "$TFT/nl2"
  tf_mut "M-TF2: the containment test removed" 's/^  _pv_tf_contained "\$_tf_phys" \\$/  true \\/' "$TFT" "must sit under the repo root" --token-file "$TFO/tok"
  TF_MUT_WANT='"GOx"'
  tf_mut "M-TF3: the NUL mapping removed (a NUL is dropped silently: GOx)" 's/ | LC_ALL=C tr .\\000. .\\001.; printf x)$/; printf x)/' "$TFT" "control character" --token-file "$TFT/nul"
  TF_MUT_WANT=
  tf_mut "M-TF4: the secret-shape refusal removed" 's/^  if _pv_tf_secret "\$_tf_v"; then$/  if false; then/' "$TFT" "token shape" --token-file "$TFT/sec"

  # SWAS-902 — `record` refuses template text in angle brackets (`<your name>`) in the eight screened fields, rc 2, before any write.
  # Every refuse cell asserts rc 2, an untouched ledger and its variant's line (a token sends the owner's words back to the owner; the
  # other fields say to write the value without the brackets). A later flag overrides tf_rec's default (the loop's last value wins).
  PH_TOK="never edit their words yourself"; PH_VAL="Write the value without '<' and '>'"
  tf_cell "PH1: --go-by '<your name>' is refused" "$TFT" "$PH_VAL" --token 'GO fine' --go-by '<your name>'
  tf_cell "PH2: --token '<your approval, in your words>' is refused, the owner is asked" "$TFT" "$PH_TOK" --token '<your approval, in your words>'
  printf '%s\n' "<the owner's words>" > "$TFT/ph1"
  tf_cell "PH3a: --token-file holding '<the owner's words>' is refused with the fixed first line (no span)" "$TFT" "record: --token-file holds text in angle brackets, which reads as an unfilled template." --token-file "$TFT/ph1"
  # PH3b/PH3c read the same run's output (_tf_out, left by PH3a): the ask-the-owner line is there, and no byte of the file is echoed.
  if printf '%s' "$_tf_out" | grep -qF -e "$PH_TOK"; then echo "PASS: PH3b: the --token-file refusal carries the ask-the-owner line"
  else echo "FAIL: PH3b: the --token-file refusal lacks '$PH_TOK'; out=$_tf_out"; st=1; fi
  if printf '%s' "$_tf_out" | grep -qF -e "the owner's words"; then echo "FAIL: PH3c: the --token-file refusal echoed the file's text; out=$_tf_out"; st=1
  else echo "PASS: PH3c: the --token-file refusal echoes no byte of the file"; fi
  tf_cell "PH4: --basis '<path-to-the-design-artifact>' is refused" "$TFT" "$PH_VAL" --token 'GO fine' --basis '<path-to-the-design-artifact>'
  tf_cell "PH5: --approved-by '<reviewer login>' is refused" "$TFT" "$PH_VAL" --token 'GO fine' --approved-by '<reviewer login>'
  tf_cell "PH6: --scope 'PR #<PR number>' is refused" "$TFT" "$PH_VAL" --token 'GO fine' --scope 'PR #<PR number>'
  tf_cell "PH7: --token '<…>' (an ellipsis span) is refused" "$TFT" "$PH_TOK" --token '<…>'
  tf_cell "PH8: --token 'I approve; tell <name> it shipped' is refused (the disclosed over-refusal, pinned)" "$TFT" "$PH_TOK" --token 'I approve; tell <name> it shipped'
  ph_allow() {   # <label> <note key> <want value> <record args...>: rc 0 and the note holds the value as stored
    _pa_l="$1"; _pa_k="$2"; _pa_w="$3"; shift 3
    tf_rec "$TFT" "$@"; _pa_g="$(tf_note | sed -n "s/^$_pa_k: //p")"
    if [ "$_tf_rc" = 0 ] && [ "$_pa_g" = "$_pa_w" ]; then echo "PASS: $_pa_l (recorded: $_pa_g)"
    else echo "FAIL: $_pa_l: want rc 0 and $_pa_k '$_pa_w'; got rc $_tf_rc, '$_pa_g'; out=$_tf_out"; st=1; fi
  }
  ph_allow "PH9: --token 'Go, merge PR 2' records" approval-token '"Go, merge PR 2"' --token 'Go, merge PR 2'
  ph_allow "PH10: --token 'ship it <3' records (a digit after '<')" approval-token '"ship it <3"' --token 'ship it <3'
  ph_allow "PH11: --token 'a < b and x -> y' records (no template span)" approval-token '"a < b and x -> y"' --token 'a < b and x -> y'
  ph_allow "PH12: --token 'a <= b' records ('=' after '<')" approval-token '"a <= b"' --token 'a <= b'
  ph_allow "PH13: --go-by 'Pat Doe <pat@example.com>' records (git's Name <email> form)" go-by 'Pat Doe <pat@example.com> [self-asserted]' --token 'GO fine' --go-by 'Pat Doe <pat@example.com>'
  # Mutants. 1: the CALL in record removed (the shared predicate stays), so the refuse cells record instead. 2: the '@' exclusion removed
  # from the grammar, so the allow cell PH13 is refused (the check below passes only when the mutant refuses it, rc 2, with the new message).
  TF_MUT_WANT=
  tf_mut "M-PH1a: the record call removed -> PH1's '<your name>' go-by records" 's|^    if _pv_placeholder_span "\$_fv" >/dev/null; then   # PV-PLACEHOLDER-RECORD$|    if false; then   # PV-PLACEHOLDER-RECORD|' "$TFT" "$PH_VAL" --token 'GO fine' --go-by '<your name>'
  tf_mut "M-PH1b: the record call removed -> PH2's template token records" 's|^    if _pv_placeholder_span "\$_fv" >/dev/null; then   # PV-PLACEHOLDER-RECORD$|    if false; then   # PV-PLACEHOLDER-RECORD|' "$TFT" "$PH_TOK" --token '<your approval, in your words>'
  rm -rf "$D/tfmut"; mkdir -p "$D/tfmut/scripts" "$D/tfmut/conformance"
  cp "$VERIFY" "$D/tfmut/orig.sh"; cp "$(dirname "$VERIFY")/../conformance/ci-classify-changes.sh" "$D/tfmut/conformance/ci-classify-changes.sh" 2>/dev/null || true
  sed 's/<>@]/<>]/g' "$D/tfmut/orig.sh" > "$D/tfmut/scripts/promotion-verify.sh"
  if cmp -s "$D/tfmut/orig.sh" "$D/tfmut/scripts/promotion-verify.sh"; then echo "FAIL: M-PH2: the mutant script changed nothing (it no longer matches the producer)"; st=1
  else
    TF_V="$D/tfmut/scripts/promotion-verify.sh"; tf_rec "$TFT" --token 'GO fine' --go-by 'Pat Doe <pat@example.com>'; TF_V="$VERIFY"
    if [ "$_tf_rc" = 2 ] && printf '%s' "$_tf_out" | grep -qF -e "$PH_VAL"; then echo "PASS: M-PH2: the '@' exclusion removed -> PH13's 'Name <email>' go-by is refused (the mutant is killed)"
    else echo "FAIL: M-PH2: the mutant SURVIVED (want rc 2 and '$PH_VAL'; got rc $_tf_rc); out=$_tf_out"; st=1; fi
  fi
  rm -rf "$D/tfmut" "$TFB" 2>/dev/null || true

  # =====================================================================================
  # SWAS-207b — `land` in a SOLO-DECLARED repo. The base (origin's main) carries MERGE_RELATIONSHIP=solo, so the forge shim answers
  # NO reviews (one account) and `land` still records, confirms on origin and merges: step 0b (SoD) and 0d(ii) (the forge
  # pre-derivation) are skipped, `--go-by`, scope == ref, the whole-note match, the origin confirm and the vet stay, and step 2b
  # judges the SOLO BAR on the note read back from origin. Every negative asserts the merge marker is ABSENT and its OWN reason.
  # =====================================================================================
  # lsolo_base <dial-line|NONE> [claude-md-line] — commits .kit/dials.conf (and CLAUDE.md) onto the fixture base and pushes it as
  # origin's main; LOSHA becomes that commit, so the approved head is the base tip itself (its tree carries the declaration too).
  lsolo_base() {
    ( set -e; cd "$LOA"
      if [ "$1" != NONE ]; then mkdir -p .kit; printf '%s\n' "$1" > .kit/dials.conf; git add .kit/dials.conf; fi
      if [ -n "${2:-}" ]; then printf '%s\n' "$2" > CLAUDE.md; git add CLAUDE.md; fi
      git commit -qm "declare the merge relationship"; git push -q origin HEAD:refs/heads/main )
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"
  }
  lsolo_report() {   # <label> <merge|refuse> <needle>: asserts rc, the marker and the label's own line from the last lland
    _lsl="$1"; _lsw="$2"; _lsn="$3"
    if [ "$_lsw" = merge ]; then
      if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && printf '%s' "$_ld_out" | grep -qF -e "$_lsn"; then
        echo "PASS: $_lsl"
      else
        echo "FAIL: $_lsl: want rc=0 + merge + note on origin + '$_lsn', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
      fi
    elif [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -qF -e "$_lsn"; then
      echo "PASS: $_lsl"
    else
      echo "FAIL: $_lsl: want rc!=0 + NO merge + '$_lsn', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
    fi
  }
  LGH_NOREV=1
  mkorigin lsolo; lsolo_base MERGE_RELATIONSHIP=solo
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-live"
  lsolo_report "land SOLO liveness: base declares solo, no forge review -> recorded, confirmed on origin, merged" merge "merge relationship: one account (below the minimum), old spelling solo (origin/main"
  if git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$LOSHA" | grep '^approved-by:' | grep -qF 'authenticated'; then
    echo "FAIL: land SOLO liveness: the recorded label claims an authenticated review that no forge gave"; st=1
  else
    echo "PASS: land SOLO liveness: the note on origin carries no authenticated label (nothing authenticates the solo GO)"
  fi
  # the author SoD (step 0b) is skipped in solo: the approver IS the commit author (one account)
  mkorigin lsolosod; lsolo_base MERGE_RELATIONSHIP=solo
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-sod" --approved-by t
  lsolo_report "land SOLO: approver == commit author is NOT refused (step 0b skipped) -> merged" merge "merge relationship: one account (below the minimum), old spelling solo"
  # the solo bar's gate leg, at 2b on the note read back from origin: a design GO is not a merge GO
  mkorigin lsologate; lsolo_base MERGE_RELATIONSHIP=solo
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-gate" --gate plan
  lsolo_report "land SOLO NEGATIVE: gate 'plan' (a typed pre-build gate; SWAS-948 moved it off the unlisted 'design-arm') fails the solo bar at 2b, refused before the merge" refuse "pre-build gate"
  # --go-by stays REQUIRED in solo (0d(i) is kept)
  mkorigin lsologoby; lsolo_base MERGE_RELATIONSHIP=solo
  rm -f "$LAND_MARK"
  if _ld_out="$( cd "$LOA" && PATH="$(lgh "$LOSHA" "x"):$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" land --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $LOSHA" \
        --approved-sha "$LOSHA" --approved-by "solo maintainer" --gate release-candidate --rung rc \
        --class control-plane --scope "PR #77" --token "GO" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
  lsolo_report "land SOLO NEGATIVE: no --go-by is still refused (0d(i) kept), nothing merged" refuse "--go-by"
  # SWAS-902: land reaches record's template-text refusal (solo, so no earlier team-mode refusal can pass for it): the new message, no merge,
  # no note on origin or in the clone's ledger. The later --go-by overrides lland's default one.
  mkorigin lsoloph; lsolo_base MERGE_RELATIONSHIP=solo
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-ph" --go-by '<the GO-giver>'
  lsolo_report "land SOLO NEGATIVE (SWAS-902): --go-by '<the GO-giver>' is refused by record's template-text check, nothing merged" refuse "Write the value without '<' and '>'"
  if onote "$LOSHA" || git -C "$LOA" notes --ref="$LR2" show "$LOSHA" >/dev/null 2>&1; then
    echo "FAIL: land SOLO NEGATIVE (SWAS-902): a note was written although the go-by was template text"; st=1
  else
    echo "PASS: land SOLO NEGATIVE (SWAS-902): no note on origin or in the clone's ledger"
  fi
  # a note planted on origin whose approved-tree is NOT the sha's tree: a post-receive hook on the bare origin rewrites the
  # note record just published, so land's step 2 reads the planted copy back and the solo bar's tree leg refuses it
  mkorigin lsolotree; lsolo_base MERGE_RELATIONSHIP=solo
  printf '#!/bin/sh\nfor o in $(git notes --ref=%s list | cut -d" " -f2); do\n  git notes --ref=%s show "$o" | sed "s/^approved-tree: .*/approved-tree: 0000000000000000000000000000000000000000/" \\\n    | GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@example.com GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@example.com git notes --ref=%s add -f -F - "$o"\ndone\n' "$LR2" "$LR2" "$LR2" > "$LO/remote.git/hooks/post-receive"
  chmod +x "$LO/remote.git/hooks/post-receive"
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-tree"
  lsolo_report "land SOLO NEGATIVE: a note planted on origin with approved-tree != the sha's tree is refused BEFORE the merge" refuse "approved-tree"
  # team unchanged: an UNDECLARED base keeps the authenticated-approval bar, so the same no-review run is refused at 0d(ii)
  mkorigin lteam
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-team"
  lsolo_report "land TEAM unchanged: an undeclared base + no forge review -> refused at 0d(ii), nothing merged" refuse "AUTHENTICATED NON-AUTHOR"
  # the declaration is read from the BASE, not the approved tree: the head declares solo, origin's main does not -> team bar
  mkorigin lsolobase
  ( set -e; cd "$LOA"; git checkout -q -b declares-solo; mkdir -p .kit; printf 'MERGE_RELATIONSHIP=solo\n' > .kit/dials.conf
    git add .kit/dials.conf; git commit -qm "declare solo in the PR" )
  LOSHA="$(git -C "$LOA" rev-parse HEAD)"
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-base"
  lsolo_report "land: the APPROVED TREE declares solo but origin's main does not -> the team bar refuses, nothing merged" refuse "AUTHENTICATED NON-AUTHOR"
  # a Governance team line on the base tightens a solo dial
  mkorigin lsologov; lsolo_base MERGE_RELATIONSHIP=solo '- **Governance** (§ solo/team): team — non-author approval'
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/ls-gov"
  lsolo_report "land: base dial solo + CLAUDE.md Governance team -> the team bar, and the override is said" refuse "CLAUDE.md Governance: team overrides MERGE_RELATIONSHIP=solo"
  LGH_NOREV=""

  # (+claim) LAND RELEASES THE ROW'S OWN CLAIM [B2-SESSION-IDENTITY-LEDGER, design decision 6].
  #     `do_actuate` has released the claim since BOARD-CLAIM-MECHANISM §3.5; `do_land` ended at the
  #     merge with nothing. THE EIGHT STALE CLAIM REFS OF 2026-09-15 ARE THAT GAP — eight shipped
  #     slices whose close never released the row, and with B4's WIP ceiling live the next `claim`
  #     would have refused. Both verbs now call ONE shared helper after their verification.
  #     The fixture commit carries a `Kit-Row:` trailer, so `record`'s own projection (never a flag)
  #     is what names the row; the claim's branch does not exist on origin, so the release is
  #     P1-provable and needs no dial.
  mkorigin claimrel
  rm -f "$LAND_MARK"
  # ⚠️ THE FIXTURE IS P3, NOT P1, SINCE FIX ROUND 1 (H2). It used to give the claim a branch that was
  # absent from origin and lean on that as the proof. "Branch absent" is no longer a proof — under
  # one-push-per-PR it is the normal state of a healthy in-build slice — so the fixture now models
  # what a real land actually produces: the row sitting in `## Done` on the DEFAULT BRANCH's board,
  # which is exactly the state the merge creates and is why a land release is P3-provable by
  # construction. The claim's branch is `feat/land-live` and it EXISTS on origin, so nothing here
  # can pass on the withdrawn proof by accident.
  ( set -e; cd "$LOA"
    printf 'b\n' >> f.txt; git add f.txt
    printf '%s\n' '# Fixture — Backlog' '' '## Done' '' \
      '| Item | Closed | Retro/outcome |' '|------|--------|---------------|' \
      '| `ROW-LAND` — landed by the fixture | 2026-09-16 | L1 retro. Disposition: none — fixture. |' \
      > BACKLOG.md
    git add BACKLOG.md
    git commit -qm "land claim fixture

Kit-Row: ROW-LAND"
    git push -q origin HEAD:refs/heads/main
    git push -q origin HEAD:refs/heads/feat/land-live ) >/dev/null 2>&1
  git --git-dir="$LO/remote.git" symbolic-ref HEAD refs/heads/main
  LOSHA2="$(git -C "$LOA" rev-parse HEAD)"
  _cl_blob=$(printf 'row: ROW-LAND\nclaimant: Builder <b@example.com>\nbranch: feat/land-live\nclaimed-at: 2026-09-01T00:00:00Z\nsession: s-20260901-aaaabbbb (declared)\n' | git -C "$LOA" hash-object -w --stdin)
  _cl_tree=$(printf '100644 blob %s\tCLAIM\n' "$_cl_blob" | git -C "$LOA" mktree)
  _cl_commit=$(printf 'claim ROW-LAND\n' | git -C "$LOA" commit-tree "$_cl_tree")
  git -C "$LOA" push -q origin "$_cl_commit:refs/claims/ROW-LAND"
  if git --git-dir="$LO/remote.git" rev-parse --verify -q refs/claims/ROW-LAND >/dev/null; then
    echo "PASS: land releases the claim — the fixture claim ref EXISTS on origin before the land"
  else
    echo "FAIL: land releases the claim — the fixture claim ref was never created (the leg would be vacuous)"; st=1
  fi
  lland "$LAND_STUB" "$LOSHA2" control-plane "branch/land-claimrel"
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] \
     && ! git --git-dir="$LO/remote.git" rev-parse --verify -q refs/claims/ROW-LAND >/dev/null \
     && git --git-dir="$LO/remote.git" rev-parse --verify -q refs/claims-log/ROW-LAND >/dev/null; then
    echo "PASS: land releases the claim — after a verified merge the claim ref is GONE and a refs/claims-log entry exists"
  else
    echo "FAIL: land releases the claim: want rc=0 + merge + claim gone + a claims-log entry, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) claim=$( git --git-dir="$LO/remote.git" rev-parse --verify -q refs/claims/ROW-LAND >/dev/null && echo present || echo gone ); out=$_ld_out"; st=1
  fi
  # …AND A FAILING RELEASE IS A WARN, NEVER A MERGE FAILURE. The merge ALREADY HAPPENED; returning
  #     non-zero would report a successful, verified promotion as failed, and no rc can un-merge it.
  #     The failure is made honestly: the claim verbs are pointed at a remote that does not exist.
  mkorigin claimwarn
  rm -f "$LAND_MARK"
  ( set -e; cd "$LOA"
    printf 'c\n' >> f.txt; git add f.txt
    git commit -qm "land claim warn fixture

Kit-Row: ROW-LANDWARN"
    git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
  LOSHA3="$(git -C "$LOA" rev-parse HEAD)"
  if _ld_out="$( cd "$LOA" && PATH="$(lgh "$LOSHA3" "solo maintainer"):$PATH" PROMOTION_NOTES_REF="$LR2" BOARD_CLAIM_REMOTE="$LO/no-such-remote.git" \
        $VSH "$VERIFY" land --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $LOSHA3" --approved-sha "$LOSHA3" \
        --approved-by "solo maintainer" --go-by "the owner" --gate release-candidate --rung rc \
        --class control-plane --scope "PR #77" --token "GO: land at $LOSHA3" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'WARN' \
     && printf '%s' "$_ld_out" | grep -q 'board-claim.sh release ROW-LANDWARN --stale'; then
    echo "PASS: land releases the claim — a FAILING release is a WARN carrying the by-hand command, and land still returns 0"
  else
    echo "FAIL: land releases the claim (warn path): want rc=0 + merge + WARN + the by-hand command, got rc=$_ldc; out=$_ld_out"; st=1
  fi

  # (−no-push) --no-push is REFUSED: a landing merge must PUBLISH the GO record so it reaches origin;
  #     landing on a local-only note would reopen #658. rc != 0, the stub must NOT run, reason names
  #     --no-push. (Finding 1: the old land passed --no-push through to record and merged on a note
  #     that never left the clone.)
  mkorigin nopush
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-np" --no-push
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'no-push'; then
    echo "PASS: land NEGATIVE(--no-push): a landing --no-push is refused, the merge did NOT run (closes #658)"
  else
    echo "FAIL: land NEGATIVE(--no-push): want rc!=0 + no merge + 'no-push', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−i) RECORD FAILS -> NO merge. A malformed --scope (`branch/` names no branch) reds `record` (rc 2)
  #      BEFORE any note is written, so the stub merge must NOT run and the reason is verb-scoped. The
  #      sha is PRESENT and the approver is not its author, so land's SoD (pv_sod_author_check) passes,
  #      and the class is control-plane so land's OWN class gate (F3-2) passes: the failure is genuinely
  #      record's. (This leg used to feed an UNRESOLVABLE sha; since ACTUATE-SOD-EMPTY-AUTHOR land's SoD
  #      refuses that first — SODEA-L1/METER(fix1 D) cover it. Discriminant partner of the liveness leg
  #      above; the bad-class case is caught by land's class gate — see NEGATIVE(unknown-class) below.)
  #      SINCE GO-IDENTITY-AND-LAND-SOD a bare `branch/` scope could never clear land's authenticated-
  #      approval bar (no PR to read reviews from), so land would refuse BEFORE record and this leg would
  #      stop reaching record at all. The record failure is made with an EMPTY --token instead (record
  #      refuses it rc 2 before any note), behind a bar that clears: the failure is still genuinely record's.
  mkorigin badscope
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-badtoken" --token ""
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'will not merge'; then
    echo "PASS: land NEGATIVE(i): a record failure -> land refuses (verb-scoped), the merge did NOT run"
  else
    echo "FAIL: land NEGATIVE(i): want rc!=0 + no merge + 'will not merge', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−ii) A SPACE-separated --delete-branch is REFUSED and the merge does NOT run. `land` NEVER
  #       deletes a branch (D-240819-4) — the branch object holds the commit the GO note binds. The
  #       merge-cmd is `<stub> --delete-branch`: land refuses at the step-4 delete arm before eval, so
  #       the stub never runs and a missing marker proves the refusal.
  mkorigin delspace
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --delete-branch" "$LOSHA" control-plane "branch/land-del"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'deletes a branch'; then
    echo "PASS: land NEGATIVE(ii): a space-separated --delete-branch is refused, the merge did NOT run"
  else
    echo "FAIL: land NEGATIVE(ii): want rc!=0 + no merge + 'deletes a branch', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−iii) A TAB-separated --delete-branch is REFUSED (the space-anchored glob missed this — Finding
  #        2). Tokenizing on IFS (which includes TAB) makes --delete-branch its own token regardless
  #        of the surrounding whitespace.
  mkorigin deltab
  rm -f "$LAND_MARK"
  _land_tabtok="$(printf '%s\t--delete-branch' "$LAND_STUB")"
  lland "$_land_tabtok" "$LOSHA" control-plane "branch/land-deltab"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'deletes a branch'; then
    echo "PASS: land NEGATIVE(iii): a TAB-separated --delete-branch is refused (IFS tokenization)"
  else
    echo "FAIL: land NEGATIVE(iii): want rc!=0 + no merge + 'deletes a branch', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−iv) A BUNDLED SHORT CLUSTER -sd (= --squash --delete-branch) is REFUSED (the space-anchored
  #       ' -d ' glob missed a bundled cluster — Finding 2). A single-dash token containing 'd' denies.
  mkorigin delcluster
  rm -f "$LAND_MARK"
  lland "$LAND_STUB -sd" "$LOSHA" control-plane "branch/land-sd"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'deletes a branch'; then
    echo "PASS: land NEGATIVE(iv): a bundled short cluster -sd is refused (single-dash token containing d)"
  else
    echo "FAIL: land NEGATIVE(iv): want rc!=0 + no merge + 'deletes a branch', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−v) --admin is REFUSED and the merge does NOT run (Finding 3: the --admin arm had no leg). Fed
  #      TAB-separated so it ALSO regresses the tokenization gap on the --admin arm (the old space
  #      glob would have missed this exact form). Approval authorizes promotion, never a bypass.
  mkorigin admin
  rm -f "$LAND_MARK"
  _land_admtok="$(printf '%s\t--admin' "$LAND_STUB")"
  lland "$_land_admtok" "$LOSHA" control-plane "branch/land-admin"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q -- '--admin'; then
    echo "PASS: land NEGATIVE(v): a TAB-separated --admin is refused, the merge did NOT run (deny arm has teeth)"
  else
    echo "FAIL: land NEGATIVE(v): want rc!=0 + no merge + '--admin', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−vii) --admin=VALUE is REFUSED (F3-1): the old EXACT-match --admin arm let the =value spelling
  #        through — --admin=true never exact-matched --admin, so a bypass rode in on a value suffix.
  #        A landing merge never needs --admin in ANY form, so --admin=* is refused as a class (the
  #        over-refusal of the cosmetic --admin=false is the correct, disclosed trade). Fed
  #        TAB-separated so it also covers the tokenization on the =value arm.
  mkorigin adminval
  rm -f "$LAND_MARK"
  _land_admvaltok="$(printf '%s\t--admin=true' "$LAND_STUB")"
  lland "$_land_admvaltok" "$LOSHA" control-plane "branch/land-adminval"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q -- '--admin'; then
    echo "PASS: land NEGATIVE(vii): --admin=true (=value spelling) is refused, the merge did NOT run"
  else
    echo "FAIL: land NEGATIVE(vii): want rc!=0 + no merge + '--admin', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−viii) A DOUBLE-QUOTED "--admin" is REFUSED (F3-1): the merge-cmd is one string, so a caller who
  #         quotes the flag leaves the quote bytes on the token here (this is a tokenize, not a shell
  #         re-lex). Stripping ' and " from each token before the case normalizes "--admin" -> --admin.
  mkorigin adminq
  rm -f "$LAND_MARK"
  _land_admqtok="$(printf '%s "--admin"' "$LAND_STUB")"
  lland "$_land_admqtok" "$LOSHA" control-plane "branch/land-adminq"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q -- '--admin'; then
    echo "PASS: land NEGATIVE(viii): a double-quoted \"--admin\" is refused (quote-strip before match)"
  else
    echo "FAIL: land NEGATIVE(viii): want rc!=0 + no merge + '--admin', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−ix) A SINGLE-QUOTED '--delete-branch' is REFUSED (F3-1): same quote-strip, so a quoted deletion
  #        flag cannot smuggle past the matcher.
  mkorigin delq
  rm -f "$LAND_MARK"
  _land_delqtok="$(printf "%s '--delete-branch'" "$LAND_STUB")"
  lland "$_land_delqtok" "$LOSHA" control-plane "branch/land-delq"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'deletes a branch'; then
    echo "PASS: land NEGATIVE(ix): a single-quoted '--delete-branch' is refused (quote-strip before match)"
  else
    echo "FAIL: land NEGATIVE(ix): want rc!=0 + no merge + 'deletes a branch', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−x) A SPLIT-QUOTE --del''ete-branch is REFUSED (F3-1): adjacent empty quotes inside a token
  #       survive word-splitting as the literal bytes --del''ete-branch; quote-strip reassembles
  #       --delete-branch before the case, so the split spelling cannot evade the delete arm.
  mkorigin delsplit
  rm -f "$LAND_MARK"
  _land_delsplittok="$(printf "%s --del''ete-branch" "$LAND_STUB")"
  lland "$_land_delsplittok" "$LOSHA" control-plane "branch/land-delsplit"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'deletes a branch'; then
    echo "PASS: land NEGATIVE(x): a split-quote --del''ete-branch is refused (quote-strip reassembles)"
  else
    echo "FAIL: land NEGATIVE(x): want rc!=0 + no merge + 'deletes a branch', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xi) --admin=false is now ALSO refused (F3-1, the disclosed over-refusal trade): a landing merge
  #        never needs --admin in ANY form, so the whole --admin=* class is refused rather than
  #        exact-matching only bare --admin (which had opened --admin=true). This INVERTS the old
  #        POSITIVE(exact-match) leg — the correct trade, owner-ruled: over-refusing a cosmetic no-op
  #        beats leaving a =value bypass open.
  mkorigin adminfalse
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --admin=false" "$LOSHA" control-plane "branch/land-adminfalse"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q -- '--admin'; then
    echo "PASS: land NEGATIVE(xi): --admin=false is refused too (--admin=* class; disclosed over-refusal)"
  else
    echo "FAIL: land NEGATIVE(xi): want rc!=0 + no merge + '--admin' for --admin=false, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xii/N1) A BACKSLASH-ESCAPED \--admin is REFUSED by the shell-metachar-decline arm. The token
  #        quote-strip removes only ' and ", NOT the backslash — so \--admin survives word-splitting as
  #        the literal bytes \--admin, matches NO deny arm (\--admin is not --admin, not --*, not -*d*),
  #        and the eval'd shell strips the backslash so `gh` sees the bare --admin and MERGES. The
  #        metachar-decline arm refuses ANY --merge-cmd carrying a word-shape metacharacter before the
  #        token scan (the default merge-cmd needs none). merge-cmd = `<stub> \--admin`: the flag is a
  #        separate ARG so the leg asserts the backslash reason ONLY (no `;` chaining, which the widened
  #        set would itself trip); a missing marker proves land refused before eval.
  mkorigin bslashadmin
  rm -f "$LAND_MARK"
  _mc_bsl="$(printf '%s \\--admin' "$LAND_STUB")"
  lland "$_mc_bsl" "$LOSHA" control-plane "branch/land-bslashadmin"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xii): a backslash-escaped \\--admin merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xii): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xiii/N1) A COMMAND-SUBSTITUTION --$(echo admin) is REFUSED by the metachar-decline arm ($). Without
  #        it the eval'd shell would expand $(echo admin) to `admin`, forming --admin at merge time — a
  #        spelling the static token scan cannot see. merge-cmd = `<stub> --$(echo admin)`; a missing
  #        marker proves refusal.
  mkorigin dolladmin
  rm -f "$LAND_MARK"
  _mc_dol="$(printf '%s --$(echo admin)' "$LAND_STUB")"
  lland "$_mc_dol" "$LOSHA" control-plane "branch/land-dolladmin"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xiii): a --\$(echo admin) command-substitution merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xiii): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xiv/N1) A BACKSLASH-SPLIT --del\ete-branch is REFUSED by the metachar-decline arm (backslash).
  #        --del\ete-branch is not --delete* (the backslash breaks the literal 'delete' prefix) and the
  #        eval'd shell strips the backslash so `gh` sees --delete-branch. merge-cmd = `<stub>
  #        --del\ete-branch`; a missing marker proves refusal.
  mkorigin bsldel
  rm -f "$LAND_MARK"
  _mc_bsldel="$(printf '%s --del\\ete-branch' "$LAND_STUB")"
  lland "$_mc_bsldel" "$LOSHA" control-plane "branch/land-bsldel"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xiv): a backslash-split --del\\ete-branch merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xiv): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xv/N3) A BRACE-EXPANSION --{admin,} is REFUSED by the metachar-decline arm ({ } ,). THIS IS THE
  #        REAL N3 GAP: the token scan's `--*` arm swallowed --{admin,} as an inert flag (not --admin,
  #        not --delete*), and the guard tier ALSO allowed it — yet the eval'd shell expands --{admin,}
  #        to the two words `--admin` and `--` (bash) / a set -f-inert single word land never lexes, so
  #        `gh` receives --admin. Widening step-3b to the guard's word-shape set ({ } , * ? [ …) closes
  #        it. merge-cmd = `<stub> --{admin,}`; a missing marker proves refusal before eval.
  mkorigin brace1
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --{admin,}" "$LOSHA" control-plane "branch/land-brace1"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xv): a brace-expansion --{admin,} merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xv): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xvi/N3) An INNER brace --ad{m,}in is REFUSED too ({ } ,): bash expands it to `--admin --adin`, so
  #        --admin rides in. Same word-shape decline; merge-cmd = `<stub> --ad{m,}in`.
  mkorigin brace2
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --ad{m,}in" "$LOSHA" control-plane "branch/land-brace2"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xvi): an inner-brace --ad{m,}in merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xvi): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xvii/N3) A GLOB --admi[n] is REFUSED ([). If a file named `--admin` exists in cwd the eval'd shell
  #        expands --admi[n] to it; the bracket also makes the token unmatchable to a literal scan.
  #        Refused ANYWHERE (not only leading) — the merge-cmd is one eval'd string. merge-cmd =
  #        `<stub> --admi[n]`.
  mkorigin glob1
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --admi[n]" "$LOSHA" control-plane "branch/land-glob1"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xvii): a glob --admi[n] merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xvii): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xviii/N3) A GLUED SEPARATOR --admin; is REFUSED (;): the token scan sees the single token
  #        `--admin;` (; is not IFS), which `--*` swallows as inert, but the eval'd shell treats `;` as a
  #        command terminator so `gh … --admin` runs as its own command. merge-cmd = `<stub> --admin;`.
  mkorigin semi1
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --admin;" "$LOSHA" control-plane "branch/land-semi1"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xviii): a glued-separator --admin; merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xviii): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xix/N3) A GLUED PIPE --admin|x is REFUSED (|): same inert-token blindness, but the shell pipes
  #        `gh … --admin` into `x`. merge-cmd = `<stub> --admin|x`.
  mkorigin pipe1
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --admin|x" "$LOSHA" control-plane "branch/land-pipe1"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xix): a glued-pipe --admin|x merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xix): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−xx/N3) A GLUED REDIRECT --admin>x is REFUSED (>): the shell strips `>x` as a redirection so `gh …
  #        --admin` runs. merge-cmd = `<stub> --admin>x`.
  mkorigin redir1
  rm -f "$LAND_MARK"
  lland "$LAND_STUB --admin>x" "$LOSHA" control-plane "branch/land-redir1"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'shell metacharacter'; then
    echo "PASS: land NEGATIVE(xx): a glued-redirect --admin>x merge-cmd is refused (metachar-decline), no merge"
  else
    echo "FAIL: land NEGATIVE(xx): want rc!=0 + no merge + 'shell metacharacter', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # =====================================================================================
  # LAND A9 — the hygiene re-read (T2-land-a9-hygiene; design docs/architecture/2026-09-26-tbg-wire-
  # local-design.md §8, D-240919-2(7)). A9 is HYGIENE, not a control — it NEVER hard-blocks land on a
  # can't-read; it refuses ONLY when a fresh re-read shows the row has demonstrably LEFT the
  # in-flight states. Reference pattern: hooks/pre-push's `_seam_tracker_prepare` (T1, 73c7cbd) — the
  # same conf/origin resolution, fixed record path, injectable shape, reader rc contract; a BOUNDED,
  # INTENTIONAL duplication (the file set forbids a shared helper here).
  # =====================================================================================
  LAND_A9_LIB="$SCRIPT_DIR/backlog-lib.sh"
  [ -f "$LAND_A9_LIB" ] || { echo "FAIL: land A9 fixture — conformance/backlog-lib.sh not found at $LAND_A9_LIB"; st=1; }

  # a9_setup <name> [push-conf:yes|no (default yes)] -> a fresh origin+clone (mkorigin) whose base
  # commit declares CLAUDE.md "Backlog backend: jira" and carries a `Kit-Row: AB-9` trailer (amended,
  # force-pushed so ORIGIN's main also carries it — asha, LOSHA, is this commit). Copies the REAL
  # backlog-lib.sh onto disk (untracked — read as a plain file, never via git) and writes
  # .kit/tracker.conf onto disk; when push-conf=yes that conf is ALSO committed+pushed to origin/main
  # (a second commit; LOSHA/asha stays the earlier trailer commit) so the S-2 origin-pin fetch
  # succeeds — when push-conf=no it exists locally only, exercising the "no origin pin" fail-closed
  # branch.
  a9_setup() {
    _a9_push="${2:-yes}"
    mkorigin "$1"
    printf 'Backlog backend: jira\n' > "$LOA/CLAUDE.md"
    git -C "$LOA" add CLAUDE.md
    git -C "$LOA" commit -q --amend -m "$(printf 'base\n\nKit-Row: AB-9')"
    git -C "$LOA" push -q -f origin HEAD:refs/heads/main
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"
    mkdir -p "$LOA/conformance"
    cp "$LAND_A9_LIB" "$LOA/conformance/backlog-lib.sh"
    mkdir -p "$LOA/.kit"
    printf 'version=1\nbackend=jira\nbase_url=https://example.atlassian.net\nflavour=cloud\nauth=basic\nproject=AB\nstate.in-progress=In Progress\n' \
      > "$LOA/.kit/tracker.conf"
    if [ "$_a9_push" = yes ]; then
      git -C "$LOA" add .kit/tracker.conf
      git -C "$LOA" commit -q -m "add tracker conf"
      git -C "$LOA" push -q origin HEAD:refs/heads/main
      # SWAS-323b: a serial land needs origin's main to be an ancestor of the approved head. The trailer-carrying commit is therefore
      # re-made ON TOP of the conf commit (not pushed): it is still the approved sha (LOSHA) and still not origin's tip, and origin's main
      # still carries the conf for the origin-pin fetch.
      git -C "$LOA" commit -q --allow-empty -m "$(printf 'head\n\nKit-Row: AB-9')"
      LOSHA="$(git -C "$LOA" rev-parse HEAD)"
    fi
  }
  # a9_setup_md <name> -> the same trailer-carrying commit, but NO CLAUDE.md at all (undeclared
  # backend — the same byte-identical path an `md` board takes; resolve_backend's own `[ -f "$_c" ]`
  # guard answers empty on either shape).
  a9_setup_md() {
    mkorigin "$1"
    git -C "$LOA" commit -q --amend -m "$(printf 'base\n\nKit-Row: AB-9')"
    git -C "$LOA" push -q -f origin HEAD:refs/heads/main
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"
    mkdir -p "$LOA/conformance"
    cp "$LAND_A9_LIB" "$LOA/conformance/backlog-lib.sh"
  }
  # a9_setup_declared_md <name> -> the same trailer-carrying commit, but CLAUDE.md EXPLICITLY
  # declares the md backend (`- **Backlog backend**: md`) rather than omitting the field — the
  # DECLARED-md shape, as distinct from a9_setup_md's UNDECLARED (no CLAUDE.md at all) shape. Both
  # resolve to the same `case` arm in do_land's A9 block (the `md` token itself), but only this leg
  # proves the DECLARED path is exercised, not merely inferred from the undeclared one.
  a9_setup_declared_md() {
    mkorigin "$1"
    printf -- '- **Backlog backend**: md\n' > "$LOA/CLAUDE.md"
    git -C "$LOA" add CLAUDE.md
    git -C "$LOA" commit -q --amend -m "$(printf 'base\n\nKit-Row: AB-9')"
    git -C "$LOA" push -q -f origin HEAD:refs/heads/main
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"
    mkdir -p "$LOA/conformance"
    cp "$LAND_A9_LIB" "$LOA/conformance/backlog-lib.sh"
  }
  # a9_reader <state> -> sets $_a9r_path to a stub script that touches "<path>.ran" (proving it ran)
  # and WRITES a bound §4.3 record (loop-state.sh's own fixture grammar) with `row AB-9 state=<state>`
  # to whatever record path do_land passes it — offline, no credential, no network.
  a9_reader() {
    _a9r_state="$1"; _a9r_path="$D/land-a9-reader-$_a9r_state"
    cat > "$_a9r_path" <<EOF
#!/bin/sh
touch "$_a9r_path.ran"
_pin=\$( { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } < "\$1" | awk '{print \$1}')
{
  echo "kit-tracker-read 1"
  echo "backend jira"
  echo "pin sha256:\$_pin"
  echo "head \$5"
  echo "requested \$4"
  echo "read-day \$(date -u +%Y-%m-%d)"
  echo "credential ok"
  echo "verdict bound"
  echo "row \$4 state=$_a9r_state"
} > "\$3"
exit 0
EOF
    chmod +x "$_a9r_path"
  }
  # a9_reader_fail <rc> -> sets $_a9rf_path to a stub that touches its own ".ran" marker (so a leg can
  # prove whether it was invoked at all) and exits <rc> WITHOUT writing any record.
  a9_reader_fail() {
    _a9rf_path="$D/land-a9-reader-fail-$1"
    cat > "$_a9rf_path" <<EOF
#!/bin/sh
touch "$_a9rf_path.ran"
exit $1
EOF
    chmod +x "$_a9rf_path"
  }
  # a9_reader_badbind <tag> -> sets $_a9rb_path to a stub that touches its own ".ran" marker, EXITS 0
  # (a successful read), but writes a record whose `requested` id does NOT match the caller's row
  # (\$4) — `_seam_tracker_answer`'s own requested==caller-id check (backlog-lib.sh) then refuses,
  # so `seam_row_state` returns rc2 (UNVERIFIED, can't bind) even though the READER itself succeeded.
  # This is the "reader rc0 but seam can't bind" branch (do_land, ~:1463-1477): hygiene never
  # hard-blocks on a non-answer, so land must still PROCEED and the reader must still show as run.
  a9_reader_badbind() {
    _a9rb_path="$D/land-a9-reader-badbind-$1"
    cat > "$_a9rb_path" <<EOF
#!/bin/sh
touch "$_a9rb_path.ran"
_pin=\$( { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } < "\$1" | awk '{print \$1}')
{
  echo "kit-tracker-read 1"
  echo "backend jira"
  echo "pin sha256:\$_pin"
  echo "head \$5"
  echo "requested NOT-\$4"
  echo "read-day \$(date -u +%Y-%m-%d)"
  echo "credential ok"
  echo "verdict bound"
  echo "row \$4 state=in-review"
} > "\$3"
exit 0
EOF
    chmod +x "$_a9rb_path"
  }

  # (1) REFUSE-HYGIENE ANCHOR: a fresh re-read shows the landing row has LEFT the in-flight states
  #     (now `done`) -> LAND REFUSED, labelled HYGIENE, the merge does NOT run.
  a9_setup a9-refuse
  a9_reader "done"
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9r_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-refuse"
  unset LAND_TRACKER_READER
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && [ -f "$_a9r_path.ran" ] \
      && printf '%s' "$_ld_out" | grep -qi 'HYGIENE'; then
    echo "PASS: land A9(1): a fresh re-read showing the row left in-flight (done) REFUSES, labelled HYGIENE, no merge"
  else
    echo "FAIL: land A9(1): want rc!=0 + no merge + HYGIENE + reader invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9r_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (2) PROCEED NEGATIVE: still in-flight (`in-review`) -> do_land does NOT refuse at A9, the merge
  #     runs and the note lands on origin exactly as it would have before this leg existed.
  a9_setup a9-proceed
  a9_reader in-review
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9r_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-proceed"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ -f "$_a9r_path.ran" ] && onote "$LOSHA"; then
    echo "PASS: land A9(2): a fresh re-read showing the row STILL in-flight (in-review) proceeds — merge ran"
  else
    echo "FAIL: land A9(2): want rc=0 + merge + reader invoked + note-on-origin, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9r_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (3a) CAN'T-READ, NO ORIGIN PIN: a recognised backend with a LOCAL tracker.conf but no copy on
  #      origin/main -> N/A, land PROCEEDS, and the reader is NEVER invoked (S-2 fail-closed: the
  #      token is not sent when there is nothing to pin-compare against).
  a9_setup a9-noorigin no
  a9_reader_fail 91
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9rf_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-noorigin"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && [ ! -f "$_a9rf_path.ran" ]; then
    echo "PASS: land A9(3a): no origin tracker.conf to pin against -> N/A, land proceeds, reader NEVER invoked"
  else
    echo "FAIL: land A9(3a): want rc=0 + merge + note-on-origin + reader NOT invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9rf_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (3b) CAN'T-READ, READER REFUSAL/UNVERIFIED: the origin pin exists, but the reader itself cannot
  #      verify (no token / no adapter, rc!=0) -> N/A, land still PROCEEDS (hygiene never hard-blocks
  #      on a non-answer).
  a9_setup a9-cantread yes
  a9_reader_fail 92
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9rf_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-cantread"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && [ -f "$_a9rf_path.ran" ]; then
    echo "PASS: land A9(3b): reader rc!=0 (unverified/no-adapter) -> N/A, land proceeds"
  else
    echo "FAIL: land A9(3b): want rc=0 + merge + note-on-origin + reader invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9rf_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (4) MD/UNDECLARED BYTE-IDENTICAL: no CLAUDE.md at all (the same shape an `md` board takes) ->
  #     the reader is NEVER invoked, land behaves exactly as it did before this leg existed.
  a9_setup_md a9-md
  a9_reader_fail 94
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9rf_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-md"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && [ ! -f "$_a9rf_path.ran" ]; then
    echo "PASS: land A9(4): md/undeclared backend is byte-identical — the reader is NEVER invoked"
  else
    echo "FAIL: land A9(4): want rc=0 + merge + note-on-origin + reader NOT invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9rf_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (4b) DECLARED-MD BYTE-IDENTICAL: CLAUDE.md EXPLICITLY declares `Backlog backend: md` (rather
  #      than omitting the field, as leg (4) does) -> the same `md` arm, the reader is NEVER
  #      invoked, land proceeds exactly as it always has.
  a9_setup_declared_md a9-md-declared
  a9_reader_fail 95
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9rf_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-md-declared"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && [ ! -f "$_a9rf_path.ran" ]; then
    echo "PASS: land A9(4b): an EXPLICITLY declared md backend is a no-op — the reader is NEVER invoked"
  else
    echo "FAIL: land A9(4b): want rc=0 + merge + note-on-origin + reader NOT invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9rf_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (5) READER RC0 BUT SEAM CAN'T BIND: the reader itself succeeds (rc0, writes a record), but the
  #     record's `requested` id does not match the landing row, so `seam_row_state` refuses (rc2,
  #     UNVERIFIED — `_seam_tracker_answer`'s requested==caller-id check). This is the
  #     `_land_srsrc != 0` (non-answer) proceed branch (do_land, ~:1463-1477), distinct from leg
  #     (3b)'s reader-level failure: HERE the reader ran and answered, but the ANSWER can't bind.
  #     Hygiene never hard-blocks on a non-answer -> land still PROCEEDS, and the reader shows as run.
  a9_setup a9-cantbind yes
  a9_reader_badbind a9-cantbind
  rm -f "$LAND_MARK"
  export LAND_TRACKER_READER="sh $_a9rb_path"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-a9-cantbind"
  unset LAND_TRACKER_READER
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && [ -f "$_a9rb_path.ran" ]; then
    echo "PASS: land A9(5): reader rc0 but the record can't bind (requested id mismatch) -> N/A, land proceeds, reader ran"
  else
    echo "FAIL: land A9(5): want rc=0 + merge + note-on-origin + reader invoked, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ran=$( [ -f "$_a9rb_path.ran" ] && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # =====================================================================================
  # F3-2 — land is the CP/direct-path verb + inherits do_actuate's SoD (owner-ruled 2026-09-10).
  #   * land REFUSES --class ordinary|sensitive (→ actuate, which carries the forge-review label bar
  #     + SoD for those classes); proceeds ONLY for control-plane; refuses unknown/missing (allowlist).
  #   * land inherits do_actuate's SoD drift-control for its CP path: after the on-origin note confirm
  #     and before the merge, refuse if the approver is empty OR equals the author of --approved-sha.
  #   The liveness leg above already proves the POSITIVE — land PROCEEDS for control-plane when the
  #   approver ('solo maintainer') != the author ('t') — so it is not repeated here.
  # =====================================================================================

  # (−ord) land refuses --class ordinary → actuate. Refused BEFORE record runs, so no note is written
  #        and the stub merge must NOT run.
  mkorigin ord
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" ordinary "branch/land-ord"
  if [ "$_ldc" != 0 ] && [ "$_ldc" != 3 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'actuate'; then
    echo "PASS: land NEGATIVE(ord): --class ordinary is refused (-> actuate), no record, no merge, and the rc is not 3 (3 means merged with a tree mismatch)"
  else
    echo "FAIL: land NEGATIVE(ord): want rc!=0 + no merge + no note + 'actuate', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−sens) land refuses --class sensitive → actuate too (same non-CP class family).
  mkorigin sens
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" sensitive "branch/land-sens"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'actuate'; then
    echo "PASS: land NEGATIVE(sens): --class sensitive is refused (-> actuate), no record, no merge"
  else
    echo "FAIL: land NEGATIVE(sens): want rc!=0 + no merge + no note + 'actuate', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−unknown-class) an unrecognised class ('bogus') is refused ALLOWLIST-style — land proceeds only
  #        for control-plane; an unjudgeable class is never a permission. Refused BEFORE record, no
  #        note, no merge. (Land's class gate now intercepts a bad class that record used to red.)
  mkorigin ucls
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" bogus "branch/land-ucls"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'allowlist'; then
    echo "PASS: land NEGATIVE(unknown-class): an unrecognised class is refused (allowlist), no record, no merge"
  else
    echo "FAIL: land NEGATIVE(unknown-class): want rc!=0 + no merge + no note + 'allowlist', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−sod) SoD: approver == author of the approved commit is REFUSED (builder != ratifier), BEFORE
  #        record runs — so a self-approval NEVER publishes a GO note on origin (N2: the check used to
  #        sit AFTER record+the on-origin confirm, so every SoD refusal left a PUBLISHED self-approved
  #        note the recordless-merge backstop trusts). The mkorigin base commit is authored by 't'; a
  #        trailing --approved-by t makes approver == author (last-wins in both land's peek and record).
  #        Assert NO note reached origin (! onote) AND the stub merge did NOT run.
  mkorigin sod
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-sod" --approved-by t
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'builder != ratifier'; then
    echo "PASS: land NEGATIVE(sod): approver == author is refused (SoD) BEFORE record — no note on origin, no merge"
  else
    echo "FAIL: land NEGATIVE(sod): want rc!=0 + no merge + no note + 'builder != ratifier', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−sod-pad) SoD normalizes the approver like do_actuate: a padded --approved-by 't ' (trailing
  #        whitespace) is stripped to 't', which equals the author, so it is REFUSED (N2: land used to
  #        compare the RAW approver, so 't ' slipped past land's SoD though actuate — which strips
  #        whitespace before comparing — would refuse the note it writes). Refused BEFORE record too:
  #        no note, no merge.
  mkorigin sodpad
  rm -f "$LAND_MARK"
  lland "$LAND_STUB" "$LOSHA" control-plane "branch/land-sodpad" --approved-by "t "
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$LOSHA" && printf '%s' "$_ld_out" | grep -q 'builder != ratifier'; then
    echo "PASS: land NEGATIVE(sod-pad): a padded approver 't ' normalizes to the author and is refused (SoD) — no note, no merge"
  else
    echo "FAIL: land NEGATIVE(sod-pad): want rc!=0 + no merge + no note + 'builder != ratifier', got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$LOSHA" && echo yes || echo no ); out=$_ld_out"; st=1
  fi

  # (−vi/+) POST-RUN RECOVERY: after a successful land whose stub actually squash-merges the feature
  #         into the trunk, `trace --recent 1` reads the trunk head bound to the GO note land wrote —
  #         the AC's proof that a merge actuated by this verb is recoverable, done POSITIVELY, over a
  #         real origin.
  mkorigin landtrace
  ( cd "$LOA" && git checkout -q -b landfeat \
      && printf 'land\n' > landfile.txt && git add landfile.txt \
      && printf 'land-verb head\n\nKit-Row: LAND-ROW-9\nKit-Class: control-plane\n' | git commit -q -F - ) \
    || { echo "FAIL: could not build the land feature fixture"; st=1; }
  LANDC="$( ( cd "$LOA" && git rev-parse landfeat ) )"
  # The merge itself needs `&&` and a `>` redirect, which the widened step-3b would refuse in a
  # merge-cmd string. Bake the real squash-merge into a STANDALONE stub and pass its path as the
  # one-word merge-cmd — the operators live INSIDE the script the shell runs, not in the eval'd string.
  LAND_TRACE_STUB="$D/land-trace-stub"
  printf '#!/bin/sh\ncd %s && git checkout -q %s && git merge --squash landfeat >/dev/null 2>&1 && git commit -qm %s\n' \
    "'$LOA'" "$LOTRUNK" "'squash-merge landfeat (land verb)'" > "$LAND_TRACE_STUB"
  chmod +x "$LAND_TRACE_STUB"
  lland "$LAND_TRACE_STUB" "$LANDC" control-plane "branch/landfeat"
  LANDTIP="$( ( cd "$LOA" && git rev-parse HEAD ) )"
  if [ "$_ldc" = 0 ] \
     && ( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" trace --recent 1 --from "$LANDTIP" >/dev/null 2>&1 ); then
    echo "PASS: land + trace: a merge landed by land is recoverable — trace --recent binds the trunk head"
  else
    echo "FAIL: land + trace: rc=$_ldc, trace --recent 1 did not bind the trunk head $LANDTIP; out=$_ld_out"; st=1
  fi
  # =====================================================================================
  # RUNAWAY-METERING-LANDING-GATE T2 — `land` consults the per-slice meter (runaway-guard.sh meter)
  # behind the RUNAWAY_METERING_GATE dial, AFTER SoD and BEFORE record. LOAD-BEARING NEGATIVES: a refusal
  # writes NO note (checked on ORIGIN) and attempts NO merge (the stub would leave a marker). The dial is
  # read from the APPROVED tree (git show <sha>:.kit/dials.conf), never the working tree; env may only
  # escalate. Owner ruling F3 = Option A: a breached row PROCEEDS with a loud STOP line.
  # EVERY leg sandboxes the tally through a temp HOME (never the real $HOME, never the override env as
  # isolation) and runs the gate from a KIT LAYOUT COPY (scripts/ + .kit/budget.conf + conformance/) so
  # a leg can remove the classifier or the guard. The fixture origin is built from scratch (mkorigin), so
  # the legs need nothing from the repo they run in (they pass in a --depth 1 clone).
  # =====================================================================================
  MG_ROOT="$D/mg"; mkdir -p "$MG_ROOT"
  MG_SRC="$(cd "$(dirname "$VERIFY")" && pwd)"
  MG_ENVX=""
  # mg_layout <dir> [noclassifier|noguard] — a copy of the kit layout the gate resolves its siblings from.
  mg_layout() {
    _mgk="$1"; _mgv="${2:-}"
    rm -rf "$_mgk"; mkdir -p "$_mgk/scripts" "$_mgk/.kit" "$_mgk/conformance"
    cp "$VERIFY" "$_mgk/scripts/promotion-verify.sh"
    cp "$MG_SRC/kit-mode-lib.sh" "$_mgk/scripts/kit-mode-lib.sh"   # S8a: the adopted stub (+ relaxation) beside the copy
    cp "$MG_SRC/../.kit/budget.conf" "$_mgk/.kit/budget.conf"
    printf '#!/bin/sh\nexit 0\n' > "$_mgk/scripts/board-claim.sh"
    if [ "$_mgv" = stubrc7 ]; then printf '#!/bin/sh\nexit 7\n' > "$_mgk/scripts/runaway-guard.sh"   # present, but exits an rc the gate has no named arm for
    elif [ "$_mgv" != noguard ]; then cp "$MG_SRC/runaway-guard.sh" "$_mgk/scripts/runaway-guard.sh"; fi
    [ "$_mgv" = noclassifier ] || cp "$MG_SRC/../conformance/ci-classify-changes.sh" "$_mgk/conformance/ci-classify-changes.sh"
  }
  MG_KIT="$MG_ROOT/kit"; mg_layout "$MG_KIT"
  MG_K="$MG_KIT"
  mg_put_dial() {   # writes the dial into the CURRENT tree (cwd) and stages it
    if [ "$_mgdial" = DIRLINK ]; then   # `.kit` ITSELF a 120000 symlink to a dir whose dials.conf says enforce
      rm -rf .kit kitreal; mkdir kitreal; printf 'RUNAWAY_METERING_GATE=enforce\n' > kitreal/dials.conf
      ln -s kitreal .kit; git add kitreal .kit; return 0
    fi
    if [ "$_mgdial" = GITLINK ]; then   # `.kit` a 160000 gitlink entry
      rm -rf .kit; git update-index --add --cacheinfo 160000,0123456789abcdef0123456789abcdef01234567,.kit; return 0
    fi
    mkdir -p .kit
    if [ "$_mgdial" = LINK ]; then
      printf 'RUNAWAY_METERING_GATE=enforce\n' > .kit/elsewhere.conf
      ln -s elsewhere.conf .kit/dials.conf
    else
      printf '%s\n' "$_mgdial" > .kit/dials.conf
    fi
    git add .kit
  }
  # mg_fx <name> <dial: NONE|LINK|<conf line>> <row: NONE|(none)|ROW> <kind: code|docs|rename> [feat|base]
  # -> a bare origin whose main carries x.sh (and the dial when `base`), plus a feature branch whose
  # head is $MG_ASHA. `docs`/`rename` change only a .md path / rename x.sh -> docs/x.md.
  mg_fx() {
    mkorigin "mg-$1"
    fx_layout "$LOA" 0 0   # the gate runs from a kit-layout COPY with no gate-state facts (an adopter's reading), so the repository it runs in reads adopter too
    _mgdial="$2"; _mgrow="$3"; _mgkind="$4"; _mgwhere="${5:-feat}"
    (
      set -e; cd "$LOA"
      printf '#!/bin/sh\n:\n' > x.sh; git add x.sh
      if [ "$_mgwhere" = base ] && [ "$_mgdial" != NONE ]; then mg_put_dial; fi
      git commit -qm base2; git push -q origin HEAD:refs/heads/main
      git checkout -q -b mgfeat
      [ -z "${MG_AUTHNAME:-}" ] || export GIT_AUTHOR_NAME="$MG_AUTHNAME"   # a leg may name the feature commit's author
      if [ "$_mgwhere" = feat ] && [ "$_mgdial" != NONE ]; then mg_put_dial; fi
      case "$_mgkind" in
        code)   printf 'c\n' > code.sh; git add code.sh ;;
        docs)   mkdir -p docs; printf 'hi\n' > docs/x.md; git add docs ;;
        rename) mkdir -p docs; git mv x.sh docs/x.md ;;
        codedocs) printf 'c\n' > code.sh; git add code.sh; git commit -qm codepart
                  mkdir -p docs; printf 'hi\n' > docs/x.md; git add docs ;;
      esac
      if [ "$_mgrow" = NONE ]; then printf 'mg feature\n\nKit-Class: control-plane\n' | git commit -q -F -
      else printf 'mg feature\n\nKit-Row: %s\nKit-Class: control-plane\n' "$_mgrow" | git commit -q -F -; fi
    ) || { echo "FAIL: could not build the metering-gate fixture $1"; st=1; }
    MG_ASHA="$(git -C "$LOA" rev-parse HEAD)"
    MG_H="$MG_ROOT/h-$1"; mkdir -p "$MG_H"
  }
  # mg_seed <row> <tokens> <agents> — a tally line for the fixture repo in the leg's temp HOME.
  mg_seed() {
    _mgkey="$(git -C "$LOA" rev-list --max-parents=0 --first-parent HEAD | tail -1)"
    mkdir -p "$MG_H/.local/state/sparkwright/runaway/$_mgkey"
    printf '1757900000 keyA %s %s %s\n' "$1" "$2" "$3" >> "$MG_H/.local/state/sparkwright/runaway/$_mgkey/tally.v2"
  }
  # mg_poison <row> — a tally the guard cannot read (rc 2). SWAS-302 (Q2 A2) dropped the unmetered-row refusal, so
  # the legs that proved the dial is read from the APPROVED tree (and the docs-only exemption) by a refusal now
  # take that refusal from this unreadable tally, which enforce still refuses.
  mg_poison() {
    mg_seed "$1" 1 1
    printf 'this line is not the tally grammar\n' >> "$MG_H/.local/state/sparkwright/runaway/$_mgkey/tally.v2"
  }
  # mg_land -> runs land from the fixture clone; the ambient redirection/dial env is scrubbed, $MG_ENVX re-adds a leg's own.
  mg_land() {
    rm -f "$LAND_MARK"
    _mgh="$(lgh "$MG_ASHA" "${MG_ABY:-solo maintainer}")"   # the authenticated non-author approval the CP bar needs
    if _ld_out="$( cd "$LOA/${MG_SUB:-}" && env -u KIT_RUNAWAY_SANDBOX -u RUNAWAY_TALLY -u RUNAWAY_BUDGET_CONFIG -u RUNAWAY_METERING_GATE \
          HOME="$MG_H" $MG_ENVX PATH="$_mgh:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$MG_K/scripts/promotion-verify.sh" land \
          --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $MG_ASHA" --approved-sha "$MG_ASHA" --approved-by "${MG_ABY:-solo maintainer}" \
          --go-by "the owner" --gate release-candidate --rung rc --class control-plane \
          --scope "PR #77" --token "GO: land mg" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
  }
  # mg_check <label> <proceed|refuse> <needle>... (a leading ! = must NOT appear)
  mg_check() {
    _mgl="$1"; _mgw="$2"; shift 2; _mgbad=""
    if [ "$_mgw" = proceed ]; then
      { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$MG_ASHA"; } \
        || _mgbad="want rc 0 + merge + note on origin, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no )"
    else
      { [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$MG_ASHA"; } \
        || _mgbad="want a refusal + NO merge + NO note on origin, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) note=$( onote "$MG_ASHA" && echo yes || echo no )"
    fi
    for _mgn in "$@"; do
      case "$_mgn" in
        '!'*) _mgn="${_mgn#!}"; if printf '%s' "$_ld_out" | grep -qF -- "$_mgn"; then _mgbad="$_mgbad; unexpected '$_mgn'"; fi ;;
        *)    printf '%s' "$_ld_out" | grep -qF -- "$_mgn" || _mgbad="$_mgbad; missing '$_mgn'" ;;
      esac
    done
    if [ -z "$_mgbad" ]; then echo "PASS: $_mgl [$VSH]"; else echo "FAIL: $_mgl [$VSH] — $_mgbad; out=$_ld_out"; st=1; fi
  }
  MG_DIAL_ENF='RUNAWAY_METERING_GATE=enforce'
  MG_DIAL_OBS='RUNAWAY_METERING_GATE=observe'

  # The legs run under the producer shell this run was given ($VSH) AND under dash explicitly when the
  # host has it (the A5 class: dash's echo expands \0NNN and its patterns differ) — so a plain
  # `sh conformance/promotion-verify-wired.sh --selftest` on macOS still proves the gate under dash.
  mg_legs() {
  # SWAS-302 Q2-A2 (owner: "2 A2"): the dial stays at enforce, and ONLY the refusal of a row with no meter line is
  # dropped. A row the conductor never metered lands (the unmetered line is a note, not a gate); a missing Kit-Row
  # and an absent guard STILL refuse, and a poisoned tally (rc 2) still refuses (the tests above and below).
  mg_fx a2unm "$MG_DIAL_ENF" ROW-A2U code; mg_land
  mg_check "land METER(A2, enforce, unmetered): PROCEEDS (merge + note), prints the unmetered line, names no step remedy" proceed \
    "unmetered: ROW-A2U" "!LAND REFUSED" "!step --row" "!never estimate"
  mg_fx a2norow "$MG_DIAL_ENF" NONE code; mg_land
  mg_check "land METER(A2 keeps, enforce, no Kit-Row): STILL refused — cannot meter an unnamed row" refuse "LAND REFUSED (metering gate)" "unnamed row"
  mg_fx a2nog "$MG_DIAL_ENF" ROW-A2G code; mg_layout "$MG_ROOT/kit-a2nog" noguard; MG_K="$MG_ROOT/kit-a2nog"; mg_land; MG_K="$MG_KIT"
  mg_check "land METER(A2 keeps, enforce, guard absent): STILL refused, naming the absence" refuse "LAND REFUSED (metering gate)" "the runaway guard script is absent (<path elided>)"

  mg_fx enfmet "$MG_DIAL_ENF" ROW-MG2 code; mg_seed ROW-MG2 100 2; mg_land
  mg_check "land METER(enforce, metered): proceeds and prints the meter line" proceed "metered: ROW-MG2 tokens(100/"

  mg_fx enfrc2 "$MG_DIAL_ENF" ROW-MG3 code; mg_seed ROW-MG3 100 2
  printf 'this line is not the tally grammar\n' >> "$MG_H/.local/state/sparkwright/runaway/$_mgkey/tally.v2"; mg_land
  mg_check "land METER(enforce, rc 2 poisoned tally): refused (fail-closed), no note, no merge" refuse "LAND REFUSED (metering gate)" "guard rc 2" "\$HOME…" "!$MG_H"

  mg_fx enfbr "$MG_DIAL_ENF" ROW-MG4 code; mg_seed ROW-MG4 999999999999 1; mg_land
  mg_check "land METER(enforce, breached, F3 Option A): PROCEEDS with the loud STOP line" proceed \
    "STOP: ROW-MG4 tokens(" "ceiling breached (landed anyway: approved)"
  if [ "$(printf '%s\n' "$_ld_out" | grep -c 'STOP: ROW-MG4')" -ge 2 ]; then
    echo "PASS: land METER(breached): the STOP line is repeated in the landing report (stderr at the gate, stdout summary)"
  else echo "FAIL: land METER(breached): the STOP line appears fewer than twice; out=$_ld_out"; st=1; fi

  mg_fx obsun "$MG_DIAL_OBS" ROW-MG5 code; mg_land
  mg_check "land METER(observe, unmetered): proceeds with the one line" proceed "unmetered: ROW-MG5 (observe — not gating)"

  mg_fx absent NONE ROW-MG6 code; mg_land
  mg_check "land METER(dial absent): silent — proceeds and prints nothing about the meter" proceed \
    "!metered" "!N/A: docs-only" "!metering gate" "!runaway"

  mg_fx docs "$MG_DIAL_ENF" ROW-MG7 docs base; mg_land
  mg_check "land METER(docs-only, enforce, unmetered): N/A — proceeds" proceed "N/A: docs-only change"

  mg_fx rename "$MG_DIAL_ENF" ROW-MG8 rename base; mg_poison ROW-MG8; mg_land
  mg_check "land METER(a .sh -> .md rename is NOT docs-only): refused in enforce" refuse "LAND REFUSED (metering gate)" "!N/A: docs-only"

  mg_fx nobase "$MG_DIAL_ENF" ROW-MG9 docs base; mg_poison ROW-MG9
  git -C "$LOA" remote set-url origin "$MG_ROOT/no-such-origin"; mg_land
  mg_check "land METER(remote unreachable -> no docs-only base): NOT docs-only — refused in enforce, says the base is unreadable (fix2 B)" refuse "LAND REFUSED (metering gate)" "!N/A: docs-only" \
    "docs-only exemption unavailable: cannot read origin's main"

  # fix round 1 (security HIGH): the dial read is FULL-TREE — from a SUBDIRECTORY the gate still reads the root .kit/dials.conf.
  mg_fx subdir "$MG_DIAL_ENF" ROW-MG21 code; mg_poison ROW-MG21; mkdir -p "$LOA/sub"; MG_SUB=sub; mg_land; MG_SUB=""
  mg_check "land METER(fix1 A): enforce + unreadable tally invoked from a SUBDIRECTORY -> still refused" refuse "LAND REFUSED (metering gate)" "guard rc 2"

  # fix round 1 (security MEDIUM): a refs/replace ref pointing the approved sha at a commit whose dial says observe must not de-escalate.
  mg_fx replace "$MG_DIAL_ENF" ROW-MG22 code; mg_poison ROW-MG22
  ( set -e; cd "$LOA"; git checkout -q -b crafted; printf 'RUNAWAY_METERING_GATE=observe\n' > .kit/dials.conf; git add .kit
    printf 'crafted\n\nKit-Row: ROW-MG22\nKit-Class: control-plane\n' | git commit -q -F -
    git replace -f "$MG_ASHA" "$(git rev-parse HEAD)"; git checkout -q mgfeat ) || { echo "FAIL: could not build the replace-ref fixture"; st=1; }
  mg_land
  mg_check "land METER(fix1 B): a replace ref redirecting the approved sha to an observe tree does NOT de-escalate -> refused" refuse "LAND REFUSED (metering gate)"

  # fix round 1 (security MEDIUM): the docs-only base is the REMOTE's main, not the local origin/main ref an agent can move.
  mg_fx movedbase "$MG_DIAL_ENF" ROW-MG23 codedocs base; mg_poison ROW-MG23
  git -C "$LOA" update-ref refs/remotes/origin/main "${MG_ASHA}^"; mg_land
  mg_check "land METER(fix1 C): a code+docs change with the LOCAL origin/main moved to the approved parent is NOT docs-only -> refused" refuse "LAND REFUSED (metering gate)" "!N/A: docs-only" "!docs-only exemption unavailable"

  # SWAS-245: ls-remote tail-matches and sorts, so a pushed a/refs/heads/main must not stand in for main.
  mg_fx decoyneg "$MG_DIAL_ENF" ROW-MG25 codedocs base; mg_poison ROW-MG25
  git -C "$LOA" push -q origin "${MG_ASHA}^:refs/heads/a/refs/heads/main"; mg_land
  mg_check "land METER(SWAS-245 MG25): a decoy branch a/refs/heads/main at the approved parent does NOT make a code+docs change docs-only -> refused" refuse "LAND REFUSED (metering gate)" "!N/A: docs-only"
  mg_fx decoypos "$MG_DIAL_ENF" ROW-MG26 docs base
  git -C "$LOA" push -q origin "$LOSHA:refs/heads/a/refs/heads/main"; mg_land
  mg_check "land METER(SWAS-245 MG26): a genuinely docs-only change with a decoy branch present reads the REAL main -> N/A, proceeds" proceed "N/A: docs-only change"

  # fix round 1 (security LOW): an approved sha that does not resolve cannot have its dial read -> the gate refuses
  # (env enforce; otherwise it stays silent and `record` refuses it — the existing NEGATIVE(i) is kept unchanged).
  mg_fx unres "$MG_DIAL_OBS" ROW-MG24 code
  _mg_real="$MG_ASHA"; MG_ASHA="0123456789abcdef0123456789abcdef01234567"; MG_ENVX="RUNAWAY_METERING_GATE=enforce"; mg_land; MG_ENVX=""
  _mg_out_unres="$_ld_out"; _mg_rc_unres="$_ldc"; MG_ASHA="$_mg_real"
  # ACTUATE-SOD-EMPTY-AUTHOR: SoD now speaks first (it cannot compare an unreadable author), so even in enforce the
  # refusal is the SoD reason, before the gate and before record. The gate's unresolvable-sha branch is a belt.
  if [ "$_mg_rc_unres" != 0 ] && printf '%s' "$_mg_out_unres" | grep -qF "is not in this clone — SoD cannot compare the approver to its author" \
     && ! printf '%s' "$_mg_out_unres" | grep -qF "(metering gate)" && [ ! -f "$LAND_MARK" ] && ! onote "$_mg_real"; then
    echo "PASS: land METER(fix1 D): an unresolvable approved sha is refused by SoD (before the gate), no merge, no note [$VSH]"
  else echo "FAIL: land METER(fix1 D): want a SoD refusal naming 'is not in this clone'; rc=$_mg_rc_unres out=$_mg_out_unres"; st=1; fi

  # SODEA-L1: an --approved-sha absent from the clone, dial in OBSERVE -> refused BY SoD with the new reason (not by
  # `record`), with the fetch remedy, and NO note on origin, NO merge.
  mg_fx sodl1 "$MG_DIAL_OBS" ROW-SL1 code
  _sl1_real="$MG_ASHA"; MG_ASHA="0123456789abcdef0123456789abcdef01234567"; mg_land; MG_ASHA="$_sl1_real"
  if [ "$_ldc" != 0 ] && printf '%s' "$_ld_out" | grep -qF "LAND REFUSED: the approved commit 0123456789abcdef0123456789abcdef01234567 is not in this clone" \
     && printf '%s' "$_ld_out" | grep -qF "git fetch origin" && ! printf '%s' "$_ld_out" | grep -qF "will not merge" \
     && [ ! -f "$LAND_MARK" ] && ! onote "0123456789abcdef0123456789abcdef01234567" && ! onote "$MG_ASHA"; then
    echo "PASS: SODEA-L1: land, unresolvable --approved-sha, observe -> refused by SoD with the fetch remedy (not by record); no note, no merge [$VSH]"
  else echo "FAIL: SODEA-L1: want the SoD reason + git fetch origin, no note, no merge; rc=$_ldc out=$_ld_out"; st=1; fi

  # SODEA-L2: --approved-by equal to the author's name, case-varied and whitespace-varied -> refused, NO note, NO merge.
  # (the author is 'Solo Maint'; the fixture would otherwise PROCEED on a distinct approver.)
  # The last two are full-ident spellings ('Name <email>' and a bare '<EMAIL>'; the fixture author's email is t@example.com).
  for _sl2 in 'solo maint' 'SOLO MAINT' 'Solo  Maint' ' Solo   Maint ' 'Solo Maint <t@example.com>' '<T@EXAMPLE.COM>'; do
    MG_AUTHNAME='Solo Maint'; mg_fx sodl2 "$MG_DIAL_OBS" ROW-SL2 code; MG_AUTHNAME=""
    MG_ABY="$_sl2"; mg_land; MG_ABY=""
    mg_check "SODEA-L2: land --approved-by '$_sl2' vs author 'Solo Maint' -> refused as a self-approval, NO note, NO merge" refuse "LAND REFUSED: approver" "equals the author of the approved commit"
  done

  # SODEA-L3: the fixture clone's OWN config sets log.showSignature=true and the approved commit is ssh-SIGNED, so an
  # unflagged `git show --format=%an` prints a signature line before the name. A real self-approval (approver == author)
  # must still be refused as one, NO note, NO merge. The fixture proves it is polluted, or the leg is not load-bearing.
  if ! command -v ssh-keygen >/dev/null 2>&1; then
    echo "N/A: SODEA-L3 (log.showSignature + signed commit): ssh-keygen is absent on this host, so no ssh-signed fixture can be built — NOT a PASS"
  else
    MG_AUTHNAME='Solo Maint'; mg_fx sodl3 "$MG_DIAL_OBS" ROW-SL3 code; MG_AUTHNAME=""
    # (an `&&` chain, not `set -e`: errexit is disabled inside an `if` condition)
    if ( cd "$LOA" && ssh-keygen -q -t ed25519 -N '' -f "$LO/k" && git config log.showSignature true \
         && GIT_AUTHOR_NAME='Solo Maint' git -c gpg.format=ssh -c user.signingkey="$LO/k.pub" commit -q -S --amend --no-edit ) >/dev/null 2>&1; then
      MG_ASHA="$(git -C "$LOA" rev-parse HEAD)"
      if [ "$(git -C "$LOA" show -s --format=%an "$MG_ASHA" 2>/dev/null | wc -l | tr -d ' ')" -lt 2 ]; then
        echo "FAIL: SODEA-L3 fixture: an unflagged %an read is NOT polluted, so the leg is not load-bearing"; st=1
      fi
      MG_ABY="Solo Maint"; mg_land; MG_ABY=""
      mg_check "SODEA-L3: log.showSignature=true + a signed approved commit, approver == author -> still refused as a self-approval, NO note, NO merge" refuse "LAND REFUSED: approver" "equals the author of the approved commit"
    else
      echo "N/A: SODEA-L3 (log.showSignature + signed commit): this host's git/ssh-keygen cannot make an ssh-signed commit — NOT a PASS"
    fi
  fi
  MG_AUTHNAME='Solo Maint'; mg_fx sodl2p "$MG_DIAL_OBS" ROW-SL2P code; MG_AUTHNAME=""
  MG_ABY="Solo Maintainer"; mg_land; MG_ABY=""
  mg_check "SODEA-L2 (liveness): a DIFFERENT approver 'Solo Maintainer' still lands — the fold is not a refuse-all" proceed

  mg_fx nocls "$MG_DIAL_ENF" ROW-MG10 docs base; mg_poison ROW-MG10; mg_layout "$MG_ROOT/kit-nocls" noclassifier; MG_K="$MG_ROOT/kit-nocls"; mg_land; MG_K="$MG_KIT"
  mg_check "land METER(classifier absent): NOT docs-only (fail-safe) — refused in enforce" refuse "LAND REFUSED (metering gate)" "!N/A: docs-only"

  mg_fx norow "$MG_DIAL_ENF" NONE code; mg_land
  mg_check "land METER(no Kit-Row trailer, enforce): refused — cannot meter an unnamed row" refuse "LAND REFUSED (metering gate)" "unnamed row"
  mg_fx nonerow "$MG_DIAL_ENF" '(none)' code; mg_land
  mg_check "land METER(Kit-Row: (none), enforce): refused" refuse "unnamed row"
  mg_fx norowobs "$MG_DIAL_OBS" NONE code; mg_land
  mg_check "land METER(no row, observe): proceeds with one line" proceed "unnamed row" "observe"

  mg_fx bad 'RUNAWAY_METERING_GATE=enforcee' ROW-MG11 code; mg_land
  mg_check "land METER(malformed conf value): reads as observe and WARNs on the conf side" proceed "WARN" ".kit/dials.conf" "unmetered: ROW-MG11 (observe — not gating)"

  mg_fx wtobs "$MG_DIAL_ENF" ROW-MG12 code; mg_poison ROW-MG12
  printf 'RUNAWAY_METERING_GATE=observe\n' > "$LOA/.kit/dials.conf"; mg_land
  mg_check "land METER(F1): the working tree says observe but the APPROVED tree says enforce -> refused" refuse "LAND REFUSED (metering gate)"
  mg_fx wtenf NONE ROW-MG13 code
  mkdir -p "$LOA/.kit"; printf 'RUNAWAY_METERING_GATE=enforce\n' > "$LOA/.kit/dials.conf"; mg_land
  mg_check "land METER(F1 converse): the working tree says enforce but the approved tree carries no key -> silent, proceeds" proceed "!metering gate" "!unmetered"

  mg_fx envobs "$MG_DIAL_ENF" ROW-MG14 code; mg_poison ROW-MG14; MG_ENVX="RUNAWAY_METERING_GATE=observe"; mg_land; MG_ENVX=""
  mg_check "land METER(F1): env =observe cannot de-escalate an enforcing approved tree -> refused, and says so" refuse "LAND REFUSED (metering gate)" "cannot de-escalate"
  mg_fx envenf NONE ROW-MG15 code; mg_poison ROW-MG15; MG_ENVX="RUNAWAY_METERING_GATE=enforce"; mg_land; MG_ENVX=""
  mg_check "land METER(F1): env =enforce escalates a tree with no key -> refused" refuse "LAND REFUSED (metering gate)"
  mg_fx envbad "$MG_DIAL_ENF" ROW-MG16 code; mg_poison ROW-MG16; MG_ENVX="RUNAWAY_METERING_GATE=bogus"; mg_land; MG_ENVX=""
  mg_check "land METER(F7): a garbage env value WARNs on the ENV side (worded apart from the conf side) and the tree still enforces" refuse "environment" "LAND REFUSED (metering gate)"

  mg_fx link LINK ROW-MG17 code; mg_land
  mg_check "land METER(F1 cond 2): a 120000 symlink dials entry reads observe with a loud line naming the symlink" proceed "symlink" "unmetered: ROW-MG17 (observe — not gating)"

  # fix round 3 (security F-A): `.kit` ITSELF a symlink or a gitlink made `ls-tree -- .kit/dials.conf` return
  # nothing -> mode `absent` -> the gate was SILENT. It must read observe LOUDLY, naming `.kit` and its mode.
  mg_fx dirlink DIRLINK ROW-MG30 code; mg_land
  mg_check "land METER(F-A): .kit itself a 120000 symlink reads observe with a WARN naming .kit (not silent)" proceed "WARN" ".kit" "120000" "unmetered: ROW-MG30 (observe — not gating)"
  mg_fx gitlink GITLINK ROW-MG31 code; mg_land
  mg_check "land METER(F-A): .kit a 160000 gitlink reads observe with a WARN naming .kit (not silent)" proceed "WARN" ".kit" "160000" "unmetered: ROW-MG31 (observe — not gating)"

  mg_fx sbx "$MG_DIAL_ENF" ROW-MG18 code
  mkdir -p "$MG_ROOT/sbx"; printf '1757900000 keyA ROW-MG18 100 1\n' > "$MG_ROOT/sbx/tally.v2"
  if ( cd "$LOA" && env HOME="$MG_H" KIT_RUNAWAY_SANDBOX="$MG_ROOT/sbx" RUNAWAY_TALLY="$MG_ROOT/sbx/tally.v2" \
         sh "$MG_KIT/scripts/runaway-guard.sh" meter --row ROW-MG18 >/dev/null 2>&1 ); then
    echo "PASS: land METER(F2) precondition: the sandbox env alone WOULD read ROW-MG18 as metered"
  else echo "FAIL: land METER(F2) precondition: the sandbox tally did not read as metered, the leg would be vacuous"; st=1; fi
  MG_ENVX="KIT_RUNAWAY_SANDBOX=$MG_ROOT/sbx RUNAWAY_TALLY=$MG_ROOT/sbx/tally.v2"; mg_land; MG_ENVX=""
  mg_check "land METER(F2): the sandbox env exported while the temp-HOME tally is unmetered -> the sandbox tally is NOT read (the row stays unmetered, noted, not refused)" proceed \
    "unmetered: ROW-MG18" "!metered: ROW-MG18 tokens("

  mg_fx noguard "$MG_DIAL_ENF" ROW-MG19 code; mg_layout "$MG_ROOT/kit-nog" noguard; MG_K="$MG_ROOT/kit-nog"; mg_land; MG_K="$MG_KIT"
  mg_check "land METER(F8): the guard script absent -> refused in enforce, naming the absence (deterministic under every shell)" refuse "LAND REFUSED (metering gate)" "the runaway guard script is absent (<path elided>)"

  mg_fx stub7 "$MG_DIAL_ENF" ROW-MG19B code; mg_layout "$MG_ROOT/kit-stub7" stubrc7; MG_K="$MG_ROOT/kit-stub7"; mg_land; MG_K="$MG_KIT"
  mg_check "land METER(F8b): a guard that is present but exits rc 7 -> the any-other-rc arm refuses in enforce (no fail-open on a crash)" refuse "LAND REFUSED (metering gate)" "exited rc 7"

  mg_fx obsrc2 "$MG_DIAL_OBS" ROW-MG20 code; mg_seed ROW-MG20 1 1
  printf 'this line is not the tally grammar\n' >> "$MG_H/.local/state/sparkwright/runaway/$_mgkey/tally.v2"; mg_land
  mg_check "land METER(observe, rc 2): ONE line, proceeds" proceed "guard rc 2" "observe"
  if [ "$(printf '%s\n' "$_ld_out" | grep -c 'guard rc 2')" = 1 ]; then echo "PASS: land METER(observe, rc 2): exactly one line [$VSH]"
  else echo "FAIL: land METER(observe, rc 2): not exactly one line [$VSH]; out=$_ld_out"; st=1; fi
  }
  MG_VSH_SAVED="$VSH"
  # `dash` is added only when the producer shell is not already dash: where /bin/sh IS dash (every Ubuntu
  # runner) a second dash pass runs every leg twice for nothing. If `sh` cannot be resolved, keep both.
  mg_sh_is_dash() { _mgp="$(command -v "$1" 2>/dev/null)" || return 1; _mgt="$(readlink -f "$_mgp" 2>/dev/null || readlink "$_mgp" 2>/dev/null || true)"
    case "$_mgt" in *dash*) return 0 ;; esac; return 1; }
  MG_SHELLS="$MG_VSH_SAVED"
  if [ "$MG_VSH_SAVED" != dash ] && ! mg_sh_is_dash "$MG_VSH_SAVED"; then MG_SHELLS="$MG_SHELLS dash"; fi
  for _mgsh in $MG_SHELLS; do
    command -v "$_mgsh" >/dev/null 2>&1 || continue
    VSH="$_mgsh"; mg_legs
  done
  VSH="$MG_VSH_SAVED"

  # SWAS-537 fix round 3, FXL: the general land fixtures follow the layout of the gate under test, and this runs in EVERY kind of tree
  # (the exported tree is adopter-shaped, so there the general cells above are the adopter/adopter reading; here an adopter-layout gate
  # COPY proves it on a kit tree too, the H1a shape). a: the fixture planted like the copy's own checkout (adopter) -> the N/A line, the
  # land proceeds. b: the OLD plant (both kit facts) against the same adopter copy -> REFUSED layout-mismatch, which is exactly what the
  # exported tree hit; it is the discriminant partner of a. c: the facts are read from the gate checkout, so the adopter copy reads 0 0.
  FXAD="$D/fxad"; mg_layout "$FXAD"
  fxl_land() {   # <repo dir> -> _ldc, _ld_out: a land of the repository's head through the adopter-layout gate COPY
    _fxsha="$(git -C "$1" rev-parse HEAD)"
    if _ld_out="$( cd "$1" && PATH="$(lgh "$_fxsha" "solo maintainer"):$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$FXAD/scripts/promotion-verify.sh" land \
          --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $_fxsha" --approved-sha "$_fxsha" --approved-by "solo maintainer" --go-by "the owner" \
          --gate release-candidate --rung rc --class control-plane --scope "PR #77" --token "GO: land at $_fxsha" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
  }
  if [ "$(fx_facts "$FXAD")" = "0 0 0" ]; then echo "PASS: FXL-c: the layout facts are read at the gate checkout (an adopter-layout copy reads 0 0 0)"
  else echo "FAIL: FXL-c: an adopter-layout gate copy read '$(fx_facts "$FXAD")', not '0 0 0'"; st=1; fi
  mkorigin fxla; fx_like_own "$LOA" "$FXAD"; rm -f "$LAND_MARK"; fxl_land "$LOA"
  if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && printf '%s' "$_ld_out" | grep -qF -e "exact-head CI evidence: N/A"; then
    echo "PASS: FXL-a: an adopter-layout gate copy + a fixture planted like it -> the N/A line, the general land proceeds (merge + note on origin)"
  else echo "FAIL: FXL-a: want rc=0 + merge + note on origin + the N/A line, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1; fi
  mkorigin fxlb; fx_layout "$LOA" 1 1; rm -f "$LAND_MARK"; fxl_land "$LOA"
  if [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -qF -e "layout-mismatch"; then
    echo "PASS: FXL-b: an adopter-layout gate copy + a kit-planted fixture (the old plant) -> REFUSED layout-mismatch, no merge"
  else echo "FAIL: FXL-b: want a layout-mismatch refusal and no merge, got rc=$_ldc merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ); out=$_ld_out"; st=1; fi

  rm -rf "$D"/land-*

  # =====================================================================================
  # LEDGER SYNC (RECORD-FETCHES-AND-PUSHES-LEDGER, design 2026-09-03 §6). `record` is a four-step
  # transaction — sync-in -> write -> publish -> unwind — so these legs need a REAL remote: each
  # builds its own bare "remote" plus two clones under $LROOT (trap-removed). Every leg drives the
  # FIXTURE ref through PROMOTION_NOTES_REF, so nothing here can touch the real ledger. Every
  # NEGATIVE asserts the rc AND the ledger state on BOTH sides (`git rev-parse` of the ref),
  # because "refused, but a dangling local record was left behind" is the exact failure this
  # transaction exists to prevent — an rc-only assertion would pass on it.
  # =====================================================================================
  LR=ledgerx
  LROOT="$D/ledger"
  trap 'rm -rf "$LROOT"' EXIT INT TERM
  mkdir -p "$LROOT"
  KITROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

  lpass() { if [ "$1" = 0 ]; then echo "PASS: $2"; else echo "FAIL: $2 -- $3"; st=1; fi; }
  lrev()  { git -C "$1" rev-parse -q --verify "refs/notes/$LR" 2>/dev/null || echo none; }
  rrev()  { git --git-dir="$1/remote.git" rev-parse -q --verify "refs/notes/$LR" 2>/dev/null || echo none; }
  lnote() { git -C "$1" notes --ref="$LR" show "$2" >/dev/null 2>&1; }
  rnote() { git --git-dir="$1/remote.git" notes --ref="$LR" show "$2" >/dev/null 2>&1; }
  rcount() { git --git-dir="$1/remote.git" rev-list --count "refs/notes/$LR" 2>/dev/null || echo 0; }

  # mkledger <name> -> $LF (fixture dir: remote.git + clones A and B). B carries its own unpushed
  # commit so the two sides record on DIFFERENT approved shas and the chain order is observable.
  mkledger() {
    LF="$LROOT/$1"
    mkdir -p "$LF"
    git init -q --bare -b main "$LF/remote.git"
    ( set -e
      cd "$LF"
      git clone -q remote.git A 2>/dev/null
      cd A
      git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt
      mkdir -p docs/architecture
      printf '# X design\n\nThe x fixture design: a record names this file as its basis.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds or touches it, as the record legs require.\n' > docs/architecture/x-design.md
      printf '# Y design\n\nThe y fixture design: a second tracked design file for a different basis.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds or touches it, as the record legs require.\n' > docs/architecture/y-design.md
      # SWAS-1473: two errata files of x-design.md, tracked in the base commit (the approved commit touches them, as record's leg 4 requires).
      printf '# X errata\n\nThe x fixture errata: an errata GO names this file as its basis.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds it, as the record legs require.\n' > docs/architecture/x-errata.md
      printf '# X errata 2\n\nThe x fixture second errata: an errata GO names this file as its basis.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds it, as the record legs require.\n' > docs/architecture/x-errata-2.md
      git add f.txt docs/architecture/x-design.md docs/architecture/y-design.md docs/architecture/x-errata.md docs/architecture/x-errata-2.md; git commit -qm base
      git push -q origin HEAD:refs/heads/main
      cd "$LF"
      git clone -q remote.git B 2>/dev/null
      cd B
      git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'b-side change\n' >> docs/architecture/x-design.md
      git add docs/architecture/x-design.md; git commit -q -m b-side )
    ASHA="$(git -C "$LF/A" rev-parse HEAD)"
    BSHA="$(git -C "$LF/B" rev-parse HEAD)"
  }
  # la2 <clone-dir> -> a commit message `a2` that TOUCHES x-design.md (a design record's approved commit must touch its basis).
  la2() {
    printf 'a2 change\n' >> "$1/docs/architecture/x-design.md"
    git -C "$1" add docs/architecture/x-design.md
    git -C "$1" commit -q -m a2
  }
  # lrec <clone-dir> <approved-sha> <scope> [extra record args...] -> sets LRC and LOUT.
  lrec() {
    _cd="$1"; _cs="$2"; _cp="$3"; shift 3
    if LOUT="$( cd "$_cd" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" record \
          --approved-sha "$_cs" --approved-by "solo maintainer" --gate design --rung integration \
          --class control-plane --scope "$_cp" --token "GO: $_cp" \
          --basis docs/architecture/x-design.md "$@" 2>&1 )"; then
      LRC=0; else LRC=$?; fi
  }
  # llog <clone-dir> [args...] -> sets LRC and LOUT
  llog() {
    _cd="$1"; shift
    if LOUT="$( cd "$_cd" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" log "$@" 2>&1 )"; then
      LRC=0; else LRC=$?; fi
  }
  # lracer <once|always> — writes A's `reference-transaction` hook: clone B records and PUBLISHES
  # (a real `record`, so it is the real race) the moment A's own ledger ref moves, i.e. in the
  # window between A's sync-in and A's push. THE HOOK CHOICE IS LOAD-BEARING (measured): a pre-push
  # hook fires AFTER git has already listed the remote's refs, so a race staged there produces the
  # server-side `cannot lock ref` variant instead of the non-fast-forward this design retries on.
  # reference-transaction fires before that listing, which is the window the row describes.
  lracer() {
    mkdir -p "$LF/hooks"
    { printf '#!/bin/sh\n[ "$1" = committed ] || exit 0\ngrep -q "refs/notes/%s" || exit 0\n' "$LR"
      if [ "$1" = once ]; then printf '[ -e "%s/.raced" ] && exit 0\n: > "%s/.raced"\n' "$LF" "$LF"; fi
      # S8a: step 0 of the verb refuses a hook's environment while GIT_EXEC_PATH or GIT_COMMON_DIR is set (git sets the first for every hook), so the racer's record
      # would exit 12 and never race; they are unset with the rest.
      printf 'unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_EXEC_PATH GIT_COMMON_DIR\n'
      printf '( cd "%s/B" && PROMOTION_NOTES_REF=%s sh "%s" record --approved-sha %s \\\n' \
             "$LF" "$LR" "$VERIFY" "$BSHA"
      printf '  --approved-by racer --gate design --rung integration --class control-plane \\\n'
      printf '  --scope branch/racer-$$ --token "GO: racer" --basis docs/architecture/x-design.md ) >/dev/null 2>&1\nexit 0\n'
    } > "$LF/hooks/reference-transaction"
    chmod +x "$LF/hooks/reference-transaction"
    git -C "$LF/A" config core.hooksPath "$LF/hooks"
  }

  # --- (+) FIRST-EVER RECORD: the remote has NO notes ref. The `ls-remote --exit-code` probe (rc 2
  #     = absent) is what distinguishes this from "unreachable" — both FETCH rc 128 — so this leg
  #     and the unreachable leg below are the two halves of that split. Publish creates the ref. ---
  mkledger first
  lrec "$LF/A" "$ASHA" "branch/first"
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'published' && rnote "$LF" "$ASHA" \
     && [ "$(lrev "$LF/A")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (+): first-ever record — absent remote ref, record creates and publishes it" "rc=$LRC out=$LOUT"

  # --- (+) FRESH RECORD onto a ledger that already exists: clone B has NO local notes ref, so the
  #     record can only land on top of A's if sync-in actually fetched. Chain must be 2, not 1. ---
  lrec "$LF/B" "$BSHA" "branch/second"
  if [ "$LRC" = 0 ] && rnote "$LF" "$BSHA" && rnote "$LF" "$ASHA" && [ "$(rcount "$LF")" = 2 ] \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (+): second clone fetches the remote chain and appends (chain=2, both records survive)" "rc=$LRC out=$LOUT"

  # --- (−) DIVERGED: A holds an unpublished record while the remote moved on. The non-forced fetch
  #     cannot fast-forward, so record REFUSES rc 2 and names the remedy — and neither side moves.
  #     (A forced `+` refspec here would silently DISCARD the local record: approach 1, struck.) ---
  _rpre="$(rrev "$LF")"
  lrec "$LF/A" "$ASHA" "branch/local-only" --no-push
  _adiv="$(lrev "$LF/A")"
  lrec "$LF/A" "$ASHA" "branch/blocked"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'diverged' \
     && printf '%s' "$LOUT" | grep -q -- '--unpushed' \
     && [ "$(lrev "$LF/A")" = "$_adiv" ] && [ "$(rrev "$LF")" = "$_rpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): local diverged -> rc 2 naming log --unpushed, BOTH refs untouched" "rc=$LRC out=$LOUT"

  # --- (+) `log --unpushed` is the remedy the refusal names, so it must actually list the
  #     unpublished record and only that one. ---
  llog "$LF/A" --unpushed
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "$ASHA" \
     && printf '%s' "$LOUT" | grep -qi 'unpublished' \
     && ! printf '%s' "$LOUT" | grep -q "$BSHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (+): log --unpushed lists the unpublished record and not the published one" "rc=$LRC out=$LOUT"

  # --- signposts (T3): the diverged refusal and the `log --unpushed` footer point at `sync` (a pin on
  #     the printed text, not a parse). The old advice, `git push origin refs/notes/...`, FAILS on a diverged ledger. ---
  lrec "$LF/A" "$ASHA" "branch/blocked2"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'ledger diverged' \
     && printf '%s' "$LOUT" | grep -q 'promotion-verify.sh sync' && printf '%s' "$LOUT" | grep -q 'sync --dry-run' \
     && ! printf '%s' "$LOUT" | grep -q 'publish them first'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "signpost (−): record's diverged refusal names 'promotion-verify.sh sync' (and --dry-run), not the push that fails" "rc=$LRC out=$LOUT"
  llog "$LF/A" --unpushed
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "$ASHA" \
     && [ "$(printf '%s\n' "$LOUT" | tail -n 1)" = '# reconcile: promotion-verify.sh sync  (preview: sync --dry-run)' ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "signpost (+): log --unpushed listing a record ends with the reconcile footer" "rc=$LRC out=$LOUT"
  mkledger nofooter
  lrec "$LF/A" "$ASHA" "branch/nf"
  llog "$LF/A" --unpushed
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q '^# Unpublished promotion records' \
     && ! printf '%s' "$LOUT" | grep -q '(unpublished)' && ! printf '%s' "$LOUT" | grep -q 'reconcile'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "signpost (−): log --unpushed listing nothing prints no reconcile footer" "rc=$LRC out=$LOUT"
  # The guard's deny text (arm 13, raw `git notes` writes) names the verb (its old sentence advised the push).
  if grep -qF 'to reconcile a diverged ledger, use scripts/promotion-verify.sh sync' "$KITROOT/.claude/hooks/guard-core.sh" 2>/dev/null; then _lc=0; else _lc=1; fi
  lpass "$_lc" "signpost: the guard's raw-notes-write deny text names promotion-verify.sh sync" "guard-core=$KITROOT/.claude/hooks/guard-core.sh"

  # --- (+) `--no-push`: the LABELLED escape (argument only, never env, never the default). Local
  #     note written, OK line says UNPUBLISHED, remote never touched. ---
  mkledger nopush
  lrec "$LF/A" "$ASHA" "branch/np" --no-push
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'UNPUBLISHED' && lnote "$LF/A" "$ASHA" \
     && [ "$(rrev "$LF")" = none ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (+): --no-push records locally, says UNPUBLISHED, leaves the remote alone" "rc=$LRC out=$LOUT"

  # --- (−) UNREACHABLE remote (the other half of the rc-128 split): refuse rc 2 naming the cause,
  #     and write NOTHING — an offline record is the race this row exists to end. ---
  _npre="$(lrev "$LF/A")"
  git -C "$LF/A" remote set-url origin "$LF/does-not-exist.git"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_asha2" "branch/offline"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qi 'reach' && ! lnote "$LF/A" "$_asha2" \
     && [ "$(lrev "$LF/A")" = "$_npre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): unreachable remote -> rc 2 naming the cause, NO local note written" "rc=$LRC out=$LOUT"

  # --- (−) `log --unpushed` FAILS CLOSED when the remote is unreachable: UNKNOWN + rc 2, never the
  #     dangerous "0 unpushed" that would read as "everything is published". ---
  llog "$LF/A" --unpushed
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'UNKNOWN'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): log --unpushed with an unreachable remote -> UNKNOWN, rc 2, never 0" "rc=$LRC out=$LOUT"

  # --- (−) SYMREF: a repointed ledger ref is refused BEFORE anything is written (guard bypass #8
  #     becomes a loud front-door refusal; fetch and plain update-ref write THROUGH a symref). ---
  mkledger symref
  git -C "$LF/A" update-ref refs/notes/decoy "$ASHA"
  git -C "$LF/A" symbolic-ref "refs/notes/$LR" refs/notes/decoy
  lrec "$LF/A" "$ASHA" "branch/sym"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'symbolic' \
     && [ "$(git -C "$LF/A" rev-parse refs/notes/decoy)" = "$ASHA" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): symbolic ledger ref -> rc 2 before any write, decoy target untouched" "rc=$LRC out=$LOUT"

  # --- (−) THE RACE, retried once: clone B records and publishes between A's fetch and A's push
  #     (a real `record` fired from A's own pre-push hook — the exact window). A must unwind, sync
  #     in again, re-write the SAME body and publish: chain = seed, racer, A. ---
  mkledger race
  lrec "$LF/A" "$ASHA" "branch/seed"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  lracer once
  lrec "$LF/A" "$_asha2" "branch/retry"
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'published' && rnote "$LF" "$_asha2" \
     && rnote "$LF" "$BSHA" && [ "$(rcount "$LF")" = 3 ] \
     && [ "$(lrev "$LF/A")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): remote moved mid-record -> unwind, re-sync, retry ONCE, published (chain=3)" "rc=$LRC out=$LOUT"

  # --- (−) THE HOOK-REJECTION RACE, AS MEASURED. The design expected this repo's own pre-push hook
  #     to be the FIRST refuser of a non-ff ledger push. It is not, and the correction is pinned
  #     here rather than left as prose: git's client-side fast-forward check rejects a NON-FORCED
  #     non-ff push BEFORE any pre-push hook runs (measured: the hook prints nothing), so the
  #     rejection `record` sees is always the plain `(non-fast-forward)` one. The hook's own
  #     `13: non-fast-forward` refusal is reachable only on a FORCED push, which `record` never
  #     issues. What this leg therefore proves is the property that actually matters: with the kit
  #     hook live in the pushing repo, the raced record still unwinds, re-syncs and publishes — the
  #     guard does not deadlock the ledger's own publish (design §4.3, vet L1) — plus both halves of
  #     the measurement above, so a future git or guard change that reverses either goes RED. ---
  mkledger hookrace
  if [ -f "$KITROOT/hooks/pre-push" ] && [ -f "$KITROOT/.claude/hooks/guard-core.sh" ]; then
    lrec "$LF/A" "$ASHA" "branch/seed"
    la2 "$LF/A"
    _asha2="$(git -C "$LF/A" rev-parse HEAD)"
    lracer once
    mkdir -p "$LF/A/.claude/hooks"
    cp "$KITROOT/hooks/pre-push" "$LF/hooks/pre-push"
    cp "$KITROOT/.claude/hooks/guard-core.sh" "$LF/A/.claude/hooks/guard-core.sh"
    lrec "$LF/A" "$_asha2" "branch/hookretry"
    # NON-VACUITY PROBES: the hook must be LIVE in this clone (else the green above only re-proves
    # the remote-rejection leg), and the two rejection routes must stay where they were measured.
    _hplain="$( cd "$LF/A" && git push origin \
        "$(git rev-parse "refs/notes/$LR^"):refs/notes/$LR" 2>&1 || true )"
    _hforce="$( cd "$LF/A" && git push -f origin \
        "$(git rev-parse "refs/notes/$LR^"):refs/notes/$LR" 2>&1 || true )"
    if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'published' && rnote "$LF" "$_asha2" \
       && [ "$(rcount "$LF")" = 3 ] \
       && printf '%s' "$_hplain" | grep -q 'non-fast-forward' \
       && ! printf '%s' "$_hplain" | grep -q 'kit guard' \
       && printf '%s' "$_hforce" | grep -q '13: non-fast-forward'; then _lc=0; else _lc=1; fi
    lpass "$_lc" "ledger sync (−): with the kit pre-push hook live the raced record still publishes; the hook's non-ff refusal is FORCED-push-only (git rejects a plain non-ff first)" "rc=$LRC out=$LOUT plain=$_hplain"
  else
    echo "FAIL: ledger sync: kit hooks/pre-push + guard-core.sh not found under $KITROOT (leg cannot run)"; st=1
  fi

  # --- (−) THE DOUBLE RACE: the remote moves on EVERY attempt. After the second rejection the
  #     record is unwound and REFUSED loudly — never retained locally, never published. ---
  mkledger race2
  lrec "$LF/A" "$ASHA" "branch/seed"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  lracer always
  lrec "$LF/A" "$_asha2" "branch/doomed"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'twice' && ! lnote "$LF/A" "$_asha2" \
     && ! rnote "$LF" "$_asha2"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): remote moved TWICE -> rc 2, no dangling local note, nothing published" "rc=$LRC out=$LOUT"

  # --- (−) A NON-NON-FF push failure (here: the remote declines the receive — the auth/protected-ref
  #     shape) must NOT retry: unwind once, refuse rc 2, and relay git's own stderr. ---
  mkledger authfail
  lrec "$LF/A" "$ASHA" "branch/seed"
  _rpre="$(lrev "$LF/A")"
  printf '#!/bin/sh\necho "FIXTURE-DENIED: ledger is read-only" >&2\nexit 1\n' > "$LF/remote.git/hooks/pre-receive"
  chmod +x "$LF/remote.git/hooks/pre-receive"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_asha2" "branch/denied"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'FIXTURE-DENIED' \
     && ! printf '%s' "$LOUT" | grep -q 'twice' && ! lnote "$LF/A" "$_asha2" \
     && [ "$(lrev "$LF/A")" = "$_rpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): non-ff-UNRELATED push failure -> unwind, rc 2, git's stderr relayed, no retry" "rc=$LRC out=$LOUT"

  # --- (−) CAS REFUSAL: something moved the local ledger between the write and the unwind. The
  #     old-value operand makes update-ref a compare-and-swap, so the unwind REFUSES rather than
  #     clobbering the interloper — and `record` says so instead of claiming a clean rollback. ---
  mkledger casfail
  lrec "$LF/A" "$ASHA" "branch/seed"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  mkdir -p "$LF/hooks"
  { printf '#!/bin/sh\nunset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX\n'
    printf 'cd "%s/A" && git notes --ref=%s add -f -m sidecar %s >/dev/null 2>&1\nexit 1\n' \
           "$LF" "$LR" "$ASHA"
  } > "$LF/hooks/pre-push"
  chmod +x "$LF/hooks/pre-push"
  git -C "$LF/A" config core.hooksPath "$LF/hooks"
  lrec "$LF/A" "$_asha2" "branch/cas"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'NOT unwound' && lnote "$LF/A" "$_asha2"; then
    _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): the ledger moved under the record -> CAS refuses, rc 2 says NOT unwound" "rc=$LRC out=$LOUT"

  # --- (−) THE SCRATCH REF IS NOT TRUSTED EITHER (security review SEC-M1). `log --unpushed` answers
  #     by comparing the local ledger against a scratch ref it just fetched. If that ref is deleted
  #     or repointed between the fetch and the walk, `git rev-list` FAILS — and a `for x in $(…)`
  #     loop would swallow that failure and render it as a confident, empty "nothing unpublished",
  #     which is the one answer this mode must never produce by accident. Here a reference-transaction
  #     hook deletes the scratch the moment it appears, and the mode must say UNKNOWN, rc 2. ---
  mkledger scratch
  lrec "$LF/A" "$ASHA" "branch/seed"
  la2 "$LF/A"
  _asha2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_asha2" "branch/np" --no-push
  mkdir -p "$LF/hooks"
  { printf '#!/bin/sh\n[ "$1" = committed ] || exit 0\n[ -e "%s/.dropped" ] && exit 0\n' "$LF"
    printf 'while read -r _o _n _r; do case "$_r" in refs/kit/notes-remote-*)\n'
    printf '  : > "%s/.dropped"; unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX\n' "$LF"
    printf '  cd "%s/A" && git update-ref -d "$_r" >/dev/null 2>&1 ;; esac; done\nexit 0\n' "$LF"
  } > "$LF/hooks/reference-transaction"
  chmod +x "$LF/hooks/reference-transaction"
  git -C "$LF/A" config core.hooksPath "$LF/hooks"
  llog "$LF/A" --unpushed
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'UNKNOWN' \
     && ! printf '%s' "$LOUT" | grep -q "## $_asha2"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): the scratch ref vanishing mid-walk -> UNKNOWN, rc 2, never an empty '0 unpushed'" "rc=$LRC out=$LOUT"

  # --- (−) THE LEDGER REF NAME IS INPUT (security review SEC-M2). `PROMOTION_NOTES_REF` was a local
  #     `git notes --ref` selector; since this slice it also composes a FETCH and a PUSH refspec, so
  #     it is validated at the front door. The leg asserts rc 2 AND that the remote's ref list is
  #     byte-identical afterwards: refusing loudly but having already fetched or pushed something
  #     first would satisfy an rc-only assertion. ---
  _rrefs="$(git --git-dir="$LF/remote.git" for-each-ref --format='%(refname) %(objectname)' 2>/dev/null || echo none)"
  if LOUT="$( cd "$LF/A" && PROMOTION_NOTES_REF='*' $VSH "$VERIFY" record --approved-sha "$ASHA" \
        --approved-by x --gate design --rung integration --class control-plane --scope branch/x \
        --token GO --basis docs/architecture/x-design.md 2>&1 )"; then LRC=0; else LRC=$?; fi
  _rrefs2="$(git --git-dir="$LF/remote.git" for-each-ref --format='%(refname) %(objectname)' 2>/dev/null || echo none)"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'invalid PROMOTION_NOTES_REF' \
     && [ "$_rrefs" = "$_rrefs2" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (−): a ref name outside [A-Za-z0-9._-] -> rc 2 before any fetch or push (remote ref list unchanged)" "rc=$LRC out=$LOUT"

  # --- (+) A REACHABLE REMOTE WITH NO LEDGER AT ALL is not UNKNOWN — it is the strongest possible
  #     "unpublished": everything local is. Reported as such rather than as an alarm. ---
  mkledger nolist
  lrec "$LF/A" "$ASHA" "branch/np" --no-push
  llog "$LF/A" --unpushed
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'every local record' \
     && printf '%s' "$LOUT" | grep -q "$ASHA" \
     && ! printf '%s' "$LOUT" | grep -q 'UNKNOWN'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "ledger sync (+): reachable remote with no ledger ref -> every local record listed as unpublished, rc 0" "rc=$LRC out=$LOUT"

  # =====================================================================================
  # `sync` (PROMOTION-LEDGER-SYNC-VERB, T1: classify / twin / voided / --dry-run). Fixtures are the
  # same bare-remote + two-clone shape; every leg asserts a POSITIVE ANCHOR first (the fixture
  # really diverged, so a vacuous "nothing to do" cannot pass), and after every sync no temp notes
  # ref (refs/notes/kit-sync-*, or a refs/notes/refs/* rewrite of a refs/kit/ name — I4) may survive
  # in the clone or the remote.
  # =====================================================================================
  # lsync <clone-dir> [args...] -> sets LRC and LOUT; also fails the run if a temp ref leaked.
  lsync() {
    _cd="$1"; shift
    if LOUT="$( cd "$_cd" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PATH="${LSHIM_DIR:+$LSHIM_DIR:}$PATH" FAIL_GIT_SUB="${LSHIM_SUB:-}" PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" sync "$@" 2>&1 )"; then
      LRC=0; else LRC=$?; fi
    _leak="$(git -C "$_cd" for-each-ref 'refs/notes/kit-sync-*' 'refs/notes/refs/*' 'refs/kit/notes-remote-*' 2>/dev/null)$(git --git-dir="$LF/remote.git" for-each-ref 'refs/notes/kit-sync-*' 'refs/notes/refs/*' 'refs/kit/notes-remote-*' 2>/dev/null)"
    if [ -n "$_leak" ]; then echo "FAIL: sync leaked a temp notes ref: $_leak"; st=1; fi
  }
  lfetch() { git -C "$1" fetch -q origin "refs/notes/$LR:refs/notes/$LR" 2>/dev/null; }
  # ldiverged <clone-dir>: 0 when neither the local ledger nor origin's is an ancestor of the other.
  ldiverged() {
    _lt="$(lrev "$1")"; _rt="$(rrev "$LF")"
    git -C "$1" fetch -q origin "refs/notes/$LR:refs/kit/anchor-remote" 2>/dev/null || return 1
    if git -C "$1" merge-base --is-ancestor "$_lt" "$_rt" 2>/dev/null \
       || git -C "$1" merge-base --is-ancestor "$_rt" "$_lt" 2>/dev/null; then _r=1; else _r=0; fi
    git -C "$1" update-ref -d refs/kit/anchor-remote
    return $_r
  }
  # lforge <clone> <sha> <label>: rewrite that note's approved-by label by writing the body directly.
  lforge() {
    git -C "$1" notes --ref="$LR" show "$2" | sed "s/^\(approved-by: .*\) \[[^]]*\]\$/\1 [$3]/" > "$LF/forged.txt"
    git -C "$1" notes --ref="$LR" add -f -F "$LF/forged.txt" "$2"
  }
  lrefs() { git -C "$1" for-each-ref --format='%(refname) %(objectname)'; }

  # (+) 1. fast-forward only: local strictly behind origin.
  mkledger sfast
  lrec "$LF/A" "$ASHA" "branch/s1"
  lfetch "$LF/B"
  la2 "$LF/A"; _a2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_a2" "branch/s1b"
  _bpre="$(lrev "$LF/B")"
  lsync "$LF/B"
  if [ "$_bpre" != "$(rrev "$LF")" ] && [ "$LRC" = 0 ] && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] \
     && printf '%s' "$LOUT" | grep -q 'fast-forwarded'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): fast-forward only -> local == origin, rc 0" "rc=$LRC out=$LOUT"

  # (+) 2. publish-only: local strictly ahead; reported (dry-run says WOULD candidate), nothing written.
  mkledger spubonly
  lrec "$LF/A" "$ASHA" "branch/s2"
  lfetch "$LF/B"
  lrec "$LF/B" "$BSHA" "branch/s2b" --no-push
  _lpre="$(lrev "$LF/B")"; _rpre="$(rrev "$LF")"
  lsync "$LF/B" --dry-run
  if [ "$_lpre" != "$_rpre" ] && git -C "$LF/B" merge-base --is-ancestor "$_rpre" "$_lpre" \
     && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "WOULD candidate $BSHA" \
     && [ "$(lrev "$LF/B")" = "$_lpre" ] && [ "$(rrev "$LF")" = "$_rpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): publish-only (local ahead) -> --dry-run says WOULD candidate, writes nothing" "rc=$LRC out=$LOUT"

  # (+) 3. byte-identical twin -> no-op reconcile (local dropped to origin's tip; no twin report).
  mkledger sident
  lrec "$LF/A" "$ASHA" "branch/s3"
  git -C "$LF/A" notes --ref="$LR" show "$ASHA" > "$LF/body.txt"
  # A distinct committer date: two identical bodies committed in the same second would hash to the
  # SAME notes commit, and the fixture would not be divergent at all.
  GIT_COMMITTER_DATE="2001-01-01T00:00:00" GIT_AUTHOR_DATE="2001-01-01T00:00:00" \
    git -C "$LF/B" notes --ref="$LR" add -F "$LF/body.txt" "$ASHA"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] \
     && ! printf '%s' "$LOUT" | grep -q 'twin-origin-wins'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): byte-identical twin -> no-op, rc 0, local == origin" "anc=$_anc rc=$LRC out=$LOUT"

  # (+) 4. free-text twin -> twin-origin-wins; local then equals origin's bytes for that sha.
  #     Also (10): --dry-run first leaves the local ledger and BOTH ref lists byte-identical.
  mkledger stwin
  lrec "$LF/A" "$ASHA" "branch/s4"
  lrec "$LF/B" "$ASHA" "branch/s4" --no-push --token "different token" --basis "docs/architecture/y-design.md"
  # Force the recorded-at difference (same-second records would otherwise be equal), so the
  # "only approval-token / basis / recorded-at may differ" claim is exercised on all three.
  git -C "$LF/B" notes --ref="$LR" show "$ASHA" | sed 's/^recorded-at: .*/recorded-at: 2001-01-01T00:00:00Z/' > "$LF/ts.txt"
  git -C "$LF/B" notes --ref="$LR" add -f -F "$LF/ts.txt" "$ASHA"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _l0="$(lrefs "$LF/B")"; _r0="$(git --git-dir="$LF/remote.git" for-each-ref --format='%(refname) %(objectname)')"
  lsync "$LF/B" --dry-run
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "WOULD twin-origin-wins $ASHA" \
     && [ "$_l0" = "$(lrefs "$LF/B")" ] \
     && [ "$_r0" = "$(git --git-dir="$LF/remote.git" for-each-ref --format='%(refname) %(objectname)')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): --dry-run prints WOULD twin-origin-wins and leaves local + remote ref lists byte-identical" "anc=$_anc rc=$LRC out=$LOUT"
  lsync "$LF/B"
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "twin-origin-wins $ASHA" \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] \
     && [ "$(git -C "$LF/B" notes --ref="$LR" show "$ASHA")" = "$(git -C "$LF/A" notes --ref="$LR" show "$ASHA")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): free-text twin -> twin-origin-wins, local ledger then equals origin's for that sha" "rc=$LRC out=$LOUT"

  # (−) 5. identity twin (different label) -> rc 2, both notes printed, --discard-local named, nothing moved.
  mkledger sident2
  lrec "$LF/A" "$ASHA" "branch/s5"
  lrec "$LF/B" "$ASHA" "branch/s5" --no-push --token "local token"
  lforge "$LF/B" "$ASHA" "authenticated: github-review"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'origin.s note' \
     && printf '%s' "$LOUT" | grep -q 'local note' && printf '%s' "$LOUT" | grep -q 'authenticated: github-review' \
     && printf '%s' "$LOUT" | grep -q 'approval-token: "GO: branch/s5"$' \
     && printf '%s' "$LOUT" | grep -q "sync --discard-local $ASHA" && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): identity twin (label differs) -> rc 2, both notes printed, --discard-local named, ledger untouched" "anc=$_anc rc=$LRC out=$LOUT"

  # (−) 6. --discard-local scopes to the sha it names: two refusing shas.
  mkledger sdisc
  la2 "$LF/A"; _a2="$(git -C "$LF/A" rev-parse HEAD)"
  git -C "$LF/A" push -q origin HEAD:refs/heads/main
  git -C "$LF/B" fetch -q origin
  lrec "$LF/A" "$ASHA" "branch/s6"
  lrec "$LF/A" "$_a2" "branch/s6b"
  lrec "$LF/B" "$ASHA" "branch/s6" --no-push --token "local token"
  lrec "$LF/B" "$_a2" "branch/s6b" --no-push --token "local token"
  lforge "$LF/B" "$ASHA" "signed: gpg"; lforge "$LF/B" "$_a2" "signed: gpg"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B" --discard-local "$ASHA"
  _c1="$LRC"; _o1="$LOUT"
  lsync "$LF/B" --discard-local "$ASHA" --discard-local "$_a2"
  if [ "$_anc" = 0 ] && [ "$_c1" = 2 ] && printf '%s' "$_o1" | grep -q "REFUSED $_a2" \
     && ! printf '%s' "$_o1" | grep -q "REFUSED $ASHA" \
     && [ "$LRC" = 0 ] && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): --discard-local <sha1> alone still refuses sha2 (rc 2); naming both -> rc 0, local == origin" "anc=$_anc c1=$_c1 o1=$_o1 rc=$LRC out=$LOUT"

  # (−) 7. voided upstream: origin once held the note and its tip no longer does.
  mkledger svoid
  lrec "$LF/A" "$ASHA" "branch/s7"
  lfetch "$LF/B"
  git --git-dir="$LF/remote.git" notes --ref="$LR" remove "$ASHA" 2>/dev/null \
    || GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e \
       git --git-dir="$LF/remote.git" notes --ref="$LR" remove "$ASHA"
  lrec "$LF/B" "$BSHA" "branch/s7b" --no-push
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $ASHA" \
     && printf '%s' "$LOUT" | grep -q 'VOIDED upstream' && printf '%s' "$LOUT" | grep -q "sync --discard-local $ASHA" \
     && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): voided upstream (published, removed on origin, kept locally) -> rc 2 naming the sha" "anc=$_anc rc=$LRC out=$LOUT"

  # (−) 8. offline -> rc 2, ledger unchanged.  (−) 9. symbolic ledger ref -> rc 2.
  mkledger soff
  lrec "$LF/B" "$BSHA" "branch/s8" --no-push
  _lpre="$(lrev "$LF/B")"
  git -C "$LF/B" remote set-url origin "$LF/does-not-exist.git"
  lsync "$LF/B"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'sync: cannot reach' && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): offline origin -> rc 2 naming the cause, ledger untouched" "rc=$LRC out=$LOUT"
  mkledger ssym
  git -C "$LF/A" update-ref refs/notes/decoy "$ASHA"
  git -C "$LF/A" symbolic-ref "refs/notes/$LR" refs/notes/decoy
  lsync "$LF/A"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'symbolic' \
     && [ "$(git -C "$LF/A" rev-parse refs/notes/decoy)" = "$ASHA" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): symbolic ledger ref -> rc 2 before any write, decoy untouched" "rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync, fix round 1: the FAIL-OPEN CLASS. A git read that feeds the classification or the voided
  # arm must never turn "the read failed" into "no difference" / "no history": every one refuses
  # (rc 2, `REFUSED`, ledger unchanged). A `git` shim on PATH forces one named subcommand to fail
  # (exit 128) for the sync run only; each shimmed leg is red on a fail-open read and asserts the
  # ledger sha is unchanged. Also: the live "candidates exist" stop, the merge-only voided history,
  # the pathname-expansion loop, and a twin that differs only in trailing newlines.
  # =====================================================================================
  lshim() {
    mkdir -p "$LROOT/shim"
    printf '%s\n' '#!/bin/sh' \
      'if [ -n "${FAIL_GIT_SUB:-}" ] && [ "${1:-}" = "$FAIL_GIT_SUB" ]; then echo "shim: forced git $1 failure" >&2; exit 128; fi' \
      'if [ -n "${SLEEP_GIT_SUB:-}" ] && [ "${1:-}" = "$SLEEP_GIT_SUB" ]; then [ -z "${SLEEP_MARK:-}" ] || : > "$SLEEP_MARK"; sleep 3; fi' \
      'if [ -n "${REQUIRE_ROOT:-}" ] && [ "${1:-}" = log ]; then case " $* " in *" --name-only "*) case " $* " in *" --root "*) ;; *) echo "shim: log without --root" >&2; exit 128 ;; esac ;; esac; fi' \
      'if [ -n "${WAIT_GIT_SUB:-}" ] && [ "${1:-}" = "$WAIT_GIT_SUB" ] && [ ! -e "$WAIT_MARK.started" ]; then : > "$WAIT_MARK.started"; while [ ! -e "$WAIT_MARK.go" ]; do sleep 0.1; done; fi' \
      "exec \"$(command -v git)\" \"\$@\"" > "$LROOT/shim/git"
    chmod +x "$LROOT/shim/git"
  }
  # lsyncf <clone> <failing-subcommand> [sync args...]
  lsyncf() {
    lshim; _fc="$1"; LSHIM_DIR="$LROOT/shim"; LSHIM_SUB="$2"; shift 2
    lsync "$_fc" "$@"
    LSHIM_DIR=""; LSHIM_SUB=""
  }
  lgid() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e "$@"; }
  # lrefused: 0 when the last sync refused (rc 2, REFUSED) and never reported a WOULD/kept/candidate line.
  lrefused() {
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'REFUSED' \
      && ! printf '%s' "$LOUT" | grep -q 'WOULD candidate' && ! printf '%s' "$LOUT" | grep -q 'ledger reconciled'
  }
  # ltwinfix <name>: a diverged fixture where B holds a free-text twin of origin's note on ASHA.
  ltwinfix() {
    mkledger "$1"
    lrec "$LF/A" "$ASHA" "branch/$1"
    lrec "$LF/B" "$ASHA" "branch/$1" --no-push --token "different token"
  }

  # F1(a): origin's ledger ref names a TREE, not a commit -> refused (dry-run and live), local unchanged.
  mkledger sbadref
  lrec "$LF/B" "$BSHA" "branch/f1a" --no-push
  _lpre="$(lrev "$LF/B")"
  _fb="$(printf 'x' | git --git-dir="$LF/remote.git" hash-object -w --stdin)"
  _ft="$(printf '100644 blob %s\tfoo\n' "$_fb" | git --git-dir="$LF/remote.git" mktree)"
  git --git-dir="$LF/remote.git" update-ref "refs/notes/$LR" "$_ft"
  lsync "$LF/B" --dry-run; _c1="$LRC"; _o1="$LOUT"; _k1=1; lrefused && _k1=0
  lsync "$LF/B"
  if [ "$(git --git-dir="$LF/remote.git" cat-file -t "refs/notes/$LR")" = tree ] && [ "$_k1" = 0 ] && lrefused \
     && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(a) (−): origin ledger ref is a tree -> --dry-run and live both REFUSED rc 2, ledger unchanged, no temp ref" "c1=$_c1 o1=$_o1 rc=$LRC out=$LOUT"
  # F1(a'): the LOCAL ledger tip is not a commit either.
  mkledger sbadlocal
  lrec "$LF/A" "$ASHA" "branch/f1a2"
  lfetch "$LF/B"
  _fb="$(printf 'y' | git -C "$LF/B" hash-object -w --stdin)"
  _ft="$(printf '100644 blob %s\tfoo\n' "$_fb" | git -C "$LF/B" mktree)"
  git -C "$LF/B" update-ref "refs/notes/$LR" "$_ft"
  lsync "$LF/B" --dry-run
  if [ "$(git -C "$LF/B" cat-file -t "refs/notes/$LR")" = tree ] && lrefused && [ "$(lrev "$LF/B")" = "$_ft" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(a') (−): local ledger tip is a tree -> REFUSED rc 2, ledger unchanged" "rc=$LRC out=$LOUT"

  # F1(b): the voided-history `git log` fails -> refused (old code: history empty -> WOULD candidate).
  mkledger sf1b
  lrec "$LF/A" "$ASHA" "branch/f1b"
  lfetch "$LF/B"
  lgid git --git-dir="$LF/remote.git" notes --ref="$LR" remove "$ASHA"
  lrec "$LF/B" "$BSHA" "branch/f1bb" --no-push
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsyncf "$LF/B" log --dry-run
  if [ "$_anc" = 0 ] && lrefused && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(b) (−): the voided-history git log fails -> REFUSED rc 2, never WOULD candidate, ledger unchanged" "anc=$_anc rc=$LRC out=$LOUT"
  # F1(c): the classifying diff-tree fails (old code: no shas -> CAS to origin's tip, dropping local).
  ltwinfix sf1c
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsyncf "$LF/B" diff-tree
  if [ "$_anc" = 0 ] && lrefused && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(c) (−): the classifying git diff-tree fails -> REFUSED rc 2, ledger unchanged" "anc=$_anc rc=$LRC out=$LOUT"
  # F1(d): cat-file of a note blob fails.  F1(e): ls-tree fails.  Old code: both sides empty -> silently skipped.
  ltwinfix sf1d
  _lpre="$(lrev "$LF/B")"
  lsyncf "$LF/B" cat-file --dry-run; _c1="$LRC"; _o1="$LOUT"; _k1=1; lrefused && _k1=0
  _k2=1; printf '%s' "$_o1" | grep -q "cannot read origin's note blob" && _k2=0
  lsyncf "$LF/B" ls-tree --dry-run
  # C1: each refusal is asserted by ITS OWN message, so the leg isolates the specific rc check (a
  # generic REFUSED would stay green if the origin ls-tree check were dropped and the local one caught it).
  if [ "$_k1" = 0 ] && [ "$_k2" = 0 ] && lrefused && printf '%s' "$LOUT" | grep -q "cannot list origin's ledger tree" \
     && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(d,e) (−): a failed cat-file / ls-tree -> REFUSED rc 2 by its own message, ledger unchanged (never a silent skip)" "c1=$_c1 o1=$_o1 rc=$LRC out=$LOUT"
  # F1(f): the fast-forward ancestry probe errors (rc 128, not 1) -> refused, not read as "diverged".
  mkledger sf1f
  lrec "$LF/A" "$ASHA" "branch/f1f"
  lfetch "$LF/B"
  la2 "$LF/A"; _a2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_a2" "branch/f1fb"
  _lpre="$(lrev "$LF/B")"
  lsyncf "$LF/B" merge-base --dry-run
  if [ "$_lpre" != "$(rrev "$LF")" ] && lrefused && ! printf '%s' "$LOUT" | grep -q 'WOULD' && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(f) (−): a failing merge-base is REFUSED rc 2 (not read as diverged), ledger unchanged" "rc=$LRC out=$LOUT"

  # F2(a) (converted in T2 from the T1 "publish step not yet built" stop): live, publish-only (local
  # strictly ahead) -> PUBLISHED: origin gains exactly the one new note, its new tip has ONE parent (its
  # old tip), the local ledger equals origin's, and no backup ref exists (nothing was dropped).
  mkledger sf2a
  lrec "$LF/A" "$ASHA" "branch/f2a"
  lfetch "$LF/B"
  lrec "$LF/B" "$BSHA" "branch/f2ab" --no-push
  _lpre="$(lrev "$LF/B")"; _rpre="$(rrev "$LF")"; _lb="$(git -C "$LF/B" notes --ref="$LR" list "$BSHA")"
  lsync "$LF/B"
  _np="$(git --git-dir="$LF/remote.git" cat-file -p "refs/notes/$LR" | grep -c '^parent ' || true)"
  if [ "$_lpre" != "$_rpre" ] && git -C "$LF/B" merge-base --is-ancestor "$_rpre" "$_lpre" && [ "$LRC" = 0 ] \
     && printf '%s' "$LOUT" | grep -q "published $BSHA" && [ "$_np" = 1 ] \
     && [ "$(git --git-dir="$LF/remote.git" rev-parse "refs/notes/$LR^")" = "$_rpre" ] \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$BSHA")" = "$_lb" ] \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*')" ] \
     && printf '%s' "$LOUT" | grep -q 'sync: reconciled — 1 published, 0 origin-wins, 0 discarded (no backup)'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(a) (+): live publish-only -> rc 0, note published byte-identical, one parent = origin's old tip, local == origin, no backup" "np=$_np rc=$LRC out=$LOUT"
  # F2(b) (converted): live, origin has NO ledger ref, a local record exists -> the push CREATES the ref
  # (a root commit: no parent), local == origin, one `published` line.
  mkledger sf2b
  lrec "$LF/B" "$BSHA" "branch/f2b" --no-push
  _lb="$(git -C "$LF/B" notes --ref="$LR" list "$BSHA")"
  lsync "$LF/B"
  if [ "$(git --git-dir="$LF/remote.git" cat-file -p "refs/notes/$LR" 2>/dev/null | grep -c '^parent ')" = 0 ] \
     && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" && [ "$(rrev "$LF")" != none ] \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$BSHA")" = "$_lb" ] \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(b) (+): live, origin has no ledger + a local record -> rc 0, ref created as a root commit, note byte-identical, local == origin" "rc=$LRC out=$LOUT"

  # F3: a note origin carried ONLY inside a merge commit (added and removed by merges) is still VOIDED.
  mkledger sf3
  lrec "$LF/A" "$ASHA" "branch/f3"
  lfetch "$LF/B"
  _rg="$LF/remote.git"
  _t1="$(git --git-dir="$_rg" rev-parse "refs/notes/$LR^{tree}")"
  _e="$(git --git-dir="$_rg" mktree </dev/null)"
  _e1="$(lgid git --git-dir="$_rg" commit-tree "$_e" -m e1)"; _e2="$(lgid git --git-dir="$_rg" commit-tree "$_e" -m e2)"
  _e3="$(lgid git --git-dir="$_rg" commit-tree "$_e" -m e3)"
  _m1="$(lgid git --git-dir="$_rg" commit-tree "$_t1" -p "$_e1" -p "$_e2" -m carried)"
  _m2="$(lgid git --git-dir="$_rg" commit-tree "$_e" -p "$_m1" -p "$_e3" -m voided)"
  git --git-dir="$_rg" update-ref "refs/notes/$LR" "$_m2"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsync "$LF/B" --dry-run
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $ASHA" \
     && printf '%s' "$LOUT" | grep -q 'VOIDED upstream' && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F3 (−): a note carried only by merge commits and removed by a merge is VOIDED (git log -m), rc 2" "anc=$_anc rc=$LRC out=$LOUT"

  # F4: an origin notes-tree entry named '*' must not glob-expand into the clone's files (a file named
  # like a real sha would be classified twice). Exactly ONE `candidate` line for that sha.
  mkledger sf4
  lrec "$LF/B" "$BSHA" "branch/f4" --no-push
  : > "$LF/B/$BSHA"
  _fb="$(printf 'z' | git --git-dir="$LF/remote.git" hash-object -w --stdin)"
  _ft="$(printf '100644 blob %s\t*\n' "$_fb" | git --git-dir="$LF/remote.git" mktree)"
  _fc2="$(lgid git --git-dir="$LF/remote.git" commit-tree "$_ft" -m star)"
  git --git-dir="$LF/remote.git" update-ref "refs/notes/$LR" "$_fc2"
  lsync "$LF/B" --dry-run
  _n="$(printf '%s\n' "$LOUT" | grep -c "candidate $BSHA")"
  if [ "$LRC" = 0 ] && [ "$_n" = 1 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F4 (−): a '*' path in origin's tree is not pathname-expanded (exactly one candidate line, rc 0)" "n=$_n rc=$LRC out=$LOUT"

  # F7: a twin differing ONLY in trailing newlines is a differing blob with the same identity: reported.
  mkledger sf7
  lrec "$LF/A" "$ASHA" "branch/f7"
  git -C "$LF/A" notes --ref="$LR" show "$ASHA" > "$LF/f7body.txt"
  printf '\n' >> "$LF/f7body.txt"
  _fb="$(git -C "$LF/B" hash-object -w "$LF/f7body.txt")"
  GIT_COMMITTER_DATE="2001-01-01T00:00:00" GIT_AUTHOR_DATE="2001-01-01T00:00:00" \
    git -C "$LF/B" notes --ref="$LR" add -f -C "$_fb" "$ASHA"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _sa="$(git -C "$LF/A" notes --ref="$LR" show "$ASHA" | wc -c)"; _sb="$(git -C "$LF/B" notes --ref="$LR" show "$ASHA" | wc -c)"
  lsync "$LF/B" --dry-run
  if [ "$_anc" = 0 ] && [ "$_sa" != "$_sb" ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "WOULD twin-origin-wins $ASHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F7 (+): a twin differing only in trailing newlines (blob ids differ) still reports twin-origin-wins" "anc=$_anc sa=$_sa sb=$_sb rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync, T2: re-validate (V1-V7), build on refs/notes/kit-sync-$$, back up (R2), swap, publish.
  # Every refusal leg builds a DIVERGED fixture whose local-only note is written by the REAL
  # `record --no-push` (so the candidate is valid until the leg damages exactly one thing), asserts the
  # ldiverged positive anchor, and asserts NOTHING moved: local ledger, origin ledger, both ref lists.
  # =====================================================================================
  rrefs() { git --git-dir="$LF/remote.git" for-each-ref --format='%(refname) %(objectname)'; }
  # lfix <name>: origin holds records on ASHA and a2 (published); B holds a local-only record on BSHA.
  lfix() {
    mkledger "$1"
    lrec "$LF/A" "$ASHA" "branch/$1a"
    lfetch "$LF/B"
    la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
    lrec "$LF/A" "$_fa2" "branch/$1b"
    lrec "$LF/B" "$BSHA" "branch/$1c" --no-push
  }
  # lmut <clone> <sha> <sed-script>: rewrite that note's body (written DIRECTLY, bypassing record).
  lmut() {
    git -C "$1" notes --ref="$LR" show "$2" | sed "$3" > "$LF/mut.txt"
    git -C "$1" notes --ref="$LR" add -f -F "$LF/mut.txt" "$2"
  }
  # lsnap: snapshot local (B) + origin state before a sync; lunmoved: 0 when both are byte-identical after.
  lsnap() { _s_l="$(lrev "$LF/B")"; _s_lr="$(lrefs "$LF/B")"; _s_rr="$(rrefs)"; }
  lunmoved() { [ "$(lrev "$LF/B")" = "$_s_l" ] && [ "$(lrefs "$LF/B")" = "$_s_lr" ] && [ "$(rrefs)" = "$_s_rr" ]; }
  # lvrefused <field>: the last sync refused THIS candidate on that field, named both remedies, moved nothing.
  lvrefused() {
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $BSHA" && printf '%s' "$LOUT" | grep -q "$1" \
      && printf '%s' "$LOUT" | grep -q "sync --discard-local $BSHA" && printf '%s' "$LOUT" | grep -q 'promotion-verify.sh record' \
      && ! printf '%s' "$LOUT" | grep -q "published" && lunmoved
  }
  # lvcase <description> <field>: the diverged anchor, then one sync that must refuse the candidate on <field>.
  lvcase() {
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsnap; lsync "$LF/B"
    if [ "$_anc" = 0 ] && lvrefused "$2"; then _lc=0; else _lc=1; fi
    lpass "$_lc" "$1" "anc=$_anc rc=$LRC out=$LOUT"
  }

  # (+) T2-1: a valid local-only candidate (real `record --no-push`, I6 round trip) on a DIVERGED
  # ledger is published: origin has the note byte-identical, its new tip has EXACTLY ONE parent (its old
  # tip), no merge commit, every note origin already had is byte-identical (I1), and origin's ref list
  # differs ONLY in the ledger ref (I3). Also (9b): a run that dropped nothing makes no backup.
  lfix s2pub
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _rpre="$(rrev "$LF")"; _lb="$(git -C "$LF/B" notes --ref="$LR" list "$BSHA")"
  _oa="$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$ASHA")"; _o2="$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$_fa2")"
  _rx="$(rrefs | grep -v " *refs/notes/$LR " || true)"
  lsync "$LF/B"
  _np="$(git --git-dir="$LF/remote.git" cat-file -p "refs/notes/$LR" | grep -c '^parent ' || true)"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$BSHA")" = "$_lb" ] \
     && [ "$_np" = 1 ] && [ "$(git --git-dir="$LF/remote.git" rev-parse "refs/notes/$LR^")" = "$_rpre" ] \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$ASHA")" = "$_oa" ] \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$_fa2")" = "$_o2" ] \
     && [ "$(rrefs | grep -v " *refs/notes/$LR " || true)" = "$_rx" ] \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): a valid record --no-push candidate on a diverged ledger is published byte-identical; one parent = origin's old tip; I1 old notes identical; I3 only the ledger ref moved; no backup" "anc=$_anc np=$_np rc=$LRC out=$LOUT"

  # (−) T2-2: a FORGED [authenticated: github-review] on a branch-scoped note (body written directly).
  lfix s2forge; lforge "$LF/B" "$BSHA" "authenticated: github-review"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'approved-by'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): forged [authenticated: github-review] on a branch scope -> rc 2 naming approved-by, sha, both remedies; nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # (−) T2-3: a forged [signed: gpg] (the fixture commits are unsigned: commit.gpgsign false).
  lfix s2gpg; lforge "$LF/B" "$BSHA" "signed: gpg"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'approved-by'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): forged [signed: gpg] on an unsigned commit -> rc 2 naming approved-by, nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # (−) T2-4: an approved-tree that is 40-hex but not the commit's tree.
  lfix s2tree; lmut "$LF/B" "$BSHA" 's/^approved-tree: .*/approved-tree: 0000000000000000000000000000000000000000/'
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'approved-tree'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): approved-tree mismatch -> rc 2 naming approved-tree, nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # (−) T2-5: kit-row mismatch — the commit carries `Kit-Row: A`, the note says B (anchor: the note said A first).
  mkledger s2row
  lrec "$LF/A" "$ASHA" "branch/s2rowa"; lfetch "$LF/B"
  la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_fa2" "branch/s2rowb"
  printf 'b-row change\n' >> "$LF/B/docs/architecture/x-design.md"; git -C "$LF/B" add docs/architecture/x-design.md
  git -C "$LF/B" commit -q -m b-row -m "Kit-Row: A"; BSHA="$(git -C "$LF/B" rev-parse HEAD)"
  lrec "$LF/B" "$BSHA" "branch/s2rowc" --no-push
  _kanc=1; git -C "$LF/B" notes --ref="$LR" show "$BSHA" | grep -q '^kit-row: A$' && _kanc=0
  lmut "$LF/B" "$BSHA" 's/^kit-row: .*/kit-row: B/'
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$_kanc" = 0 ] && lvrefused 'kit-row'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): kit-row mismatch (commit trailer A, note B) -> rc 2 naming kit-row, nothing moved" "anc=$_anc kanc=$_kanc rc=$LRC out=$LOUT"
  BSHA="$(git -C "$LF/B" rev-parse 'HEAD~1')"   # restore the plain b-side commit for later fixtures' lrec
  # (−) T2-6: an injected 13th line (a second approved-by:).
  lfix s2inj; { git -C "$LF/B" notes --ref="$LR" show "$BSHA"; echo 'approved-by: x [signed: gpg]'; } > "$LF/inj.txt"
  git -C "$LF/B" notes --ref="$LR" add -f -F "$LF/inj.txt" "$BSHA"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'grammar'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): an injected 13th line -> rc 2 naming the grammar (V1), nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # (−) T2-7 (I6, the negative half; the positive half is T2-1): rename ONE key of a record's own note
  # and V1 rejects it — so if `record` ever changes a key, the validator reds instead of silently drifting.
  lfix s2key; lmut "$LF/B" "$BSHA" 's/^gate: /gaet: /'
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'grammar'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): one renamed key (gate: -> gaet:) -> rc 2 naming the grammar (V1), nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # (−) T2-7b: --dry-run validates too (it is the owner's verification surface) — a forged note is refused, not WOULD-published.
  lfix s2dry; lforge "$LF/B" "$BSHA" "signed: gpg"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B" --dry-run
  if [ "$_anc" = 0 ] && lvrefused 'approved-by' && ! printf '%s' "$LOUT" | grep -q 'WOULD published'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): --dry-run re-validates candidates (a forged label is refused, rc 2, nothing moved)" "rc=$LRC out=$LOUT"
  # (+) T2-7c: --discard-local on the invalid candidate is its remedy (I2): the run then reconciles, a backup
  # exists, and origin never receives the forged note.
  lfix s2rem; lforge "$LF/B" "$BSHA" "signed: gpg"
  _rpre="$(rrev "$LF")"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B" --discard-local "$BSHA"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "discarded-local $BSHA" && [ -z "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$BSHA" 2>/dev/null)" ] \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] && [ "$(rrev "$LF")" = "$_rpre" ] \
     && [ "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*' | wc -l | tr -d ' ')" = 1 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): --discard-local <invalid candidate> is the remedy: rc 0, origin never sees the note, one backup ref" "rc=$LRC out=$LOUT"

  # GO-IDENTITY-AND-LAND-SOD L8: the note grammar is 12 lines (legacy, no go-by) OR 13 (go-by at line 5).
  # (+) a LEGACY 12-line note (the go-by line removed from a real record's body) still publishes; (+) a
  # 13-line note carrying `go-by: <name> [self-asserted]` publishes byte-identical; (−) any other label on
  # go-by is refused naming it (the kit never authenticates the GO-giver); (−) a same-sha twin differing
  # ONLY in go-by is a different GO (identity), while one differing only in go-by-less legacy form is not.
  lfix s8leg; lmut "$LF/B" "$BSHA" '/^go-by: /d'
  _l8n="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$_l8n" = 12 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" && rnote "$LF" "$BSHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync L8(a) (+): a LEGACY 12-line note (no go-by line) is accepted and published" "anc=$_anc lines=$_l8n rc=$LRC out=$LOUT"
  mkledger s8new
  lrec "$LF/A" "$ASHA" "branch/s8na"
  lrec "$LF/B" "$BSHA" "branch/s8nb" --no-push --go-by "owner-login"
  _l8n="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
  _l8g="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | sed -n '5p')"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$_l8n" = 13 ] && [ "$_l8g" = 'go-by: owner-login [self-asserted]' ] && [ "$LRC" = 0 ] \
     && printf '%s' "$LOUT" | grep -q "published $BSHA" && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '5p')" = "$_l8g" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync L8(b) (+): a 13-line note with 'go-by: owner-login [self-asserted]' at line 5 is accepted and published byte-identical" "anc=$_anc lines=$_l8n l5=$_l8g rc=$LRC out=$LOUT"
  for _l8lab in 'authenticated: github-review' 'committer' 'signed: gpg'; do
    _l8k=$((${_l8k:-0} + 1))
    lfix "s8forge$_l8k"; lrec "$LF/B" "$BSHA" "branch/s8forge${_l8k}c" --no-push --go-by "owner-login"   # lfix's own scope: this re-record supersedes (SWAS-323)
    lmut "$LF/B" "$BSHA" "s/^go-by: .*/go-by: owner-login [$_l8lab]/"
    lvcase "sync L8(c) (−): a go-by carrying [$_l8lab] is refused naming go-by (the GO-giver is never authenticated), nothing moved" 'go-by'
  done
  lfix s8blank; lrec "$LF/B" "$BSHA" "branch/s8blankc" --no-push --go-by "owner-login"
  lmut "$LF/B" "$BSHA" 's/^go-by: .*/go-by: owner-login/'
  lvcase "sync L8(c) (−): a go-by with no [self-asserted] label is refused naming go-by" 'go-by'
  # SWAS-902: `sync` re-validates a LOCAL-ONLY note as what record would write NOW, and record now refuses template text in angle brackets.
  # The notes are written directly (bypassing record); each cell refuses on the new line, publishes nothing, and moves nothing.
  lfix s902g; lmut "$LF/B" "$BSHA" 's/^go-by: .*/go-by: <your name> [self-asserted]/'
  lvcase "sync SWAS-902 (−): a local-only note whose go-by holds '<your name>' is refused naming the go-by field, nothing moved" 'go-by: template text in angle brackets'
  lfix s902t; lmut "$LF/B" "$BSHA" 's/^approval-token: .*/approval-token: "<your approval, in your words>"/'
  lvcase "sync SWAS-902 (−): a local-only note whose token holds template text is refused naming approval-token, nothing moved" 'approval-token: template text in angle brackets'
  # Mutant 3: the sync leg removed -> the same go-by note is PUBLISHED (the cell above fails against it; rc 0 and `published` prove the leg alone refused it).
  lfix s902m; lmut "$LF/B" "$BSHA" 's/^go-by: .*/go-by: <your name> [self-asserted]/'
  rm -rf "$D/phmut"; mkdir -p "$D/phmut/scripts" "$D/phmut/conformance"
  cp "$VERIFY" "$D/phmut/orig.sh"; cp "$(dirname "$VERIFY")/../conformance/ci-classify-changes.sh" "$D/phmut/conformance/ci-classify-changes.sh" 2>/dev/null || true
  cp "$(dirname "$VERIFY")/kit-mode-lib.sh" "$D/phmut/scripts/kit-mode-lib.sh"   # S8a: the mutant copy keeps the stub lib beside it
  sed 's|^  _pv_vc_placeholder .*# PV-PLACEHOLDER-SYNC.*$|  true|' "$D/phmut/orig.sh" > "$D/phmut/scripts/promotion-verify.sh"
  if cmp -s "$D/phmut/orig.sh" "$D/phmut/scripts/promotion-verify.sh"; then
    echo "FAIL: M-PH3: the mutant script changed nothing (it no longer matches the producer)"; st=1
  else
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    _ph_v="$VERIFY"; VERIFY="$D/phmut/scripts/promotion-verify.sh"; lsync "$LF/B"; VERIFY="$_ph_v"
    if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA"; then _lc=0; else _lc=1; fi
    lpass "$_lc" "sync M-PH3 (mutant): the sync leg removed -> the template-text go-by note is published (the mutant is killed)" "anc=$_anc rc=$LRC out=$LOUT"
  fi
  rm -rf "$D/phmut" 2>/dev/null || true
  # SAST-PARSE-MERGE-TOOL: one refuse cell per vet arm whose one-line `case` was split. Each pins its OWN message (a rewrite that
  # widens or drops a match turns it red); the cells pass on the code before the split too: they pin behaviour, not red-first.
  lfix s8brk; lrec "$LF/B" "$BSHA" "branch/s8brkc" --no-push --go-by "owner-login"
  lmut "$LF/B" "$BSHA" 's/^go-by: .*/go-by: owner[login [self-asserted]/'
  lvcase "sync SAST(−): a bracket inside the go-by name is refused with its own line" 'a bracket inside the name'
  lfix s8nolab; lrec "$LF/B" "$BSHA" "branch/s8nolabc" --no-push --go-by "owner-login"
  lmut "$LF/B" "$BSHA" 's/^approved-by: .*/approved-by: nolabel/'
  lvcase "sync SAST(−): an approved-by with no [label] is refused with its own line" "not '<id>"
  lfix s8idbr; lrec "$LF/B" "$BSHA" "branch/s8idbrc" --no-push --go-by "owner-login"
  lmut "$LF/B" "$BSHA" 's/^approved-by: .*/approved-by: a[b [self-asserted]/'
  lvcase "sync SAST(−): a bracket inside the approved-by id is refused with its own line" 'a bracket inside the id or the label'
  lfix s8dash; lrec "$LF/B" "$BSHA" "branch/s8dashc" --no-push --go-by "owner-login"
  lmut "$LF/B" "$BSHA" 's/^approved-sha: .*/approved-sha: -abc/'
  lvcase "sync SAST(−): an approved-sha starting with '-' is refused with its own line" "starts with '-'"
  lfix s8nom; lsync "$LF/B" --dry-run --discard-local 1234567890123456789012345678901234567890
  if [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF -e "--discard-local 1234567890123456789012345678901234567890 matched no refused or candidate record"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync SAST(+): a --discard-local naming no refused or candidate record is noted, not silently dropped (rc 0)" "rc=$LRC out=$LOUT"
  mkledger s8twin
  lrec "$LF/A" "$ASHA" "branch/s8t" --go-by "owner-login"
  lrec "$LF/B" "$ASHA" "branch/s8t" --no-push --token "local token" --go-by "SomeoneElse"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'DIFFERENT identity' && printf '%s' "$LOUT" | grep -q "REFUSED $ASHA" \
     && printf '%s' "$LOUT" | grep -q 'go-by: SomeoneElse \[self-asserted\]' && [ "$(lrev "$LF/B")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync L8(d) (−): a same-sha twin differing ONLY in go-by is a different GO -> rc 2 DIFFERENT identity, both notes printed, ledger untouched" "anc=$_anc rc=$LRC out=$LOUT"
  mkledger s8twin2
  lrec "$LF/A" "$ASHA" "branch/s8t2" --go-by "owner-login"
  lrec "$LF/B" "$ASHA" "branch/s8t2" --no-push --token "local token" --go-by "owner-login"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "twin-origin-wins $ASHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync L8(d) (+): the same twin with the SAME go-by is a free-text twin -> twin-origin-wins (the identity field is not a refuse-all)" "anc=$_anc rc=$LRC out=$LOUT"

  # SWAS-727 (test 13): `sync` gains two shapes, each the 13 lines plus lines after recorded-at: a ONE-ACT note (14 lines, `go-act: review`, one
  # authenticated login in go-by and approved-by, the token exactly "forge-review:<digits>") and a HELD-THEN-TYPED note (16 lines, `go-act: separate`,
  # `go-words` one quoted line of at most 1000 bytes, `go-words-sha256` 64 lowercase hex). A legacy note syncs unchanged (L8(a) above). The notes are
  # written DIRECTLY (bypassing record) from a real record's body, so each cell damages exactly one thing. The one-act shape also needs the forge to
  # re-derive its label (V7), so those cells put a `gh` shim on PATH that answers one APPROVED review by owner-rev on the sha under test.
  lgo() {  # <clone> <sha> <sed-script> [<line to append>...]
    _gc="$1"; _gs="$2"; _gsed="$3"; shift 3
    { git -C "$_gc" notes --ref="$LR" show "$_gs" | sed "$_gsed"; for _gl in "$@"; do printf '%s\n' "$_gl"; done; } > "$LF/go.txt"
    git -C "$_gc" notes --ref="$LR" add -f -F "$LF/go.txt" "$_gs"
  }
  _H64=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
  _GH727="$LROOT/gh727"; mkdir -p "$_GH727"
  printf '%s\n' '#!/bin/sh' 'd=$(dirname "$0")' 'case "$*" in' \
    '  */reviews*) printf '"'"'APPROVED\t%s\towner-rev\tUser\t5551\n'"'"' "$(cat "$d/sha")" ;;' \
    '  *) printf '"'"'SeaBrad72\n'"'"' ;;' 'esac' > "$_GH727/gh"
  chmod +x "$_GH727/gh"
  _RVSED='s/^approved-by: .*/approved-by: owner-rev [authenticated: github-review]/; s/^go-by: .*/go-by: owner-rev [authenticated: github-review]/; s/^approval-token: .*/approval-token: "forge-review:5551"/; s/^scope: .*/scope: PR #260/'
  _HSED='s/^go-by: .*/go-by: owner-login [self-asserted]/'
  # (+) the held-then-typed shape: 16 lines, accepted and published byte-identical
  lfix s13held; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate' 'go-words: "GO, with the full security read"' "go-words-sha256: $_H64"
  _l13n="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$_l13n" = 16 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '14p')" = 'go-act: separate' ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync 13(a) (+): a held-then-typed 16-line note (64-hex hash, one-line go-words) is accepted and published" "anc=$_anc lines=$_l13n rc=$LRC out=$LOUT"
  # (−) the same note damaged in exactly one place: a 63-char hash, an uppercase hash, 1010 bytes of words, unquoted words, a bare go-act line, an unknown go-act, no named giver
  lfix s13h63; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate' 'go-words: "GO"' "go-words-sha256: ${_H64%?}"
  lvcase "sync 13(b) (−): a 63-character go-words-sha256 is refused naming it, nothing moved" 'go-words-sha256'
  lfix s13hup; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate' 'go-words: "GO"' "go-words-sha256: $(printf '%s' "$_H64" | tr a-f A-F)"
  lvcase "sync 13(b) (−): an uppercase go-words-sha256 is refused naming it, nothing moved" 'go-words-sha256'
  lfix s13hlong; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate' "go-words: \"$(awk 'BEGIN { for (i = 0; i < 1010; i++) printf "x" }')\"" "go-words-sha256: $_H64"
  lvcase "sync 13(b) (−): go-words of 1010 bytes is refused naming go-words, nothing moved" 'go-words'
  lfix s13hunq; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate' 'go-words: GO unquoted' "go-words-sha256: $_H64"
  lvcase "sync 13(b) (−): unquoted go-words is refused naming go-words, nothing moved" 'go-words'
  lfix s13hbare; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: separate'
  lvcase "sync 13(b) (−): go-act: separate with no go-words lines (14 lines) is refused as a grammar break, nothing moved" 'grammar'
  lfix s13hunk; lgo "$LF/B" "$BSHA" "$_HSED" 'go-act: maybe'
  lvcase "sync 13(b) (−): an unknown go-act value is refused naming go-act, nothing moved" 'go-act'
  lfix s13hnone; lgo "$LF/B" "$BSHA" 's/^zzz//' 'go-act: separate' 'go-words: "GO"' "go-words-sha256: $_H64"
  lvcase "sync 13(b) (−): a held-then-typed note with no named GO-giver is refused naming go-by, nothing moved" 'go-by'
  # (+) the one-act shape under the three conditions (go-act review, both labels authenticated, go-by = approved-by) with the forge answering
  lfix s13rev; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED" 'go-act: review'
  _l13n="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lsync "$LF/B"; PATH="$_ppath"
  if [ "$_anc" = 0 ] && [ "$_l13n" = 14 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '14p')" = 'go-act: review' ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync 13(c) (+): a one-act 14-line note (go-act review, both labels authenticated, go-by = approved-by, token forge-review:<digits>) is accepted and published" "anc=$_anc lines=$_l13n rc=$LRC out=$LOUT"
  # (−) the one-act shape is not a way to publish a label the forge does not give: the same note with NO forge answer is refused at V7 (approved-by)
  lfix s13revnogh; lgo "$LF/B" "$BSHA" "$_RVSED" 'go-act: review'
  lvcase "sync 13(c) (−): the one-act note when the forge does not show the review (no gh shim) is refused naming approved-by" 'approved-by'
  # (−) each of the three conditions, one at a time (the forge answers throughout, so V7 is not the cause)
  lfix s13revdiff; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED; s/^go-by: .*/go-by: someone-else [authenticated: github-review]/" 'go-act: review'
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lvcase "sync 13(d) (−): a review-shaped note whose go-by differs from approved-by is refused naming go-by, nothing moved" 'go-by'; PATH="$_ppath"
  lfix s13revself; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED; s/^go-by: .*/go-by: owner-rev [self-asserted]/" 'go-act: review'
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lvcase "sync 13(d) (−): a review-shaped note whose go-by is [self-asserted] is refused naming go-by, nothing moved" 'go-by'; PATH="$_ppath"
  lfix s13revtok; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED; s/^approval-token: .*/approval-token: \"GO: owner said so\"/" 'go-act: review'
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lvcase "sync 13(d) (−): a review-shaped note whose token is not forge-review:<digits> is refused naming approval-token, nothing moved" 'approval-token'; PATH="$_ppath"
  lfix s13revtokx; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED; s/^approval-token: .*/approval-token: \"forge-review:55x1\"/" 'go-act: review'
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lvcase "sync 13(d) (−): a review-shaped note whose review id is not digits is refused naming approval-token, nothing moved" 'approval-token'; PATH="$_ppath"
  lfix s13revmore; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED" 'go-act: review' 'go-words: "GO"'
  _ppath="$PATH"; PATH="$_GH727:$PATH"; lvcase "sync 13(d) (−): a one-act note with a 15th line is refused as a grammar break, nothing moved" 'grammar'; PATH="$_ppath"

  # SWAS-727: `trace` prints "GO = forge review <id> by <login>" for a one-act note, and nothing extra for any other (the prefix stays byte-stable).
  _T727="$D/trace727"; mkdir -p "$_T727"
  ( cd "$_T727" && git init -q && git config user.email t@e && git config user.name t && git config commit.gpgsign false \
      && printf 'a\n' > f.txt && git add f.txt && git commit -qm base ) >/dev/null 2>&1
  _t727s="$(git -C "$_T727" rev-parse HEAD)"
  ( cd "$_T727" && $VSH "$VERIFY" record --no-push --approved-sha "$_t727s" --approved-by owner-rev --gate release-candidate \
      --rung RC --class control-plane --scope "PR #260" --token GO --go-by owner >/dev/null 2>&1 )
  _t727o="$( cd "$_T727" && $VSH "$VERIFY" trace --ref "$_t727s" 2>&1 )" && _t727c=0 || _t727c=$?
  if [ "$_t727c" = 0 ] && ! printf '%s' "$_t727o" | grep -q 'GO = forge review'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "trace 727 (+): an ordinary note prints no 'GO = forge review' tail" "rc=$_t727c out=$_t727o"
  { git -C "$_T727" notes --ref=promotions show "$_t727s" | sed "$_RVSED"; printf '%s\n' 'go-act: review'; } > "$_T727/.n"
  git -C "$_T727" notes --ref=promotions add -f -F "$_T727/.n" "$_t727s"
  _t727o="$( cd "$_T727" && $VSH "$VERIFY" trace --ref "$_t727s" 2>&1 )" && _t727c=0 || _t727c=$?
  if [ "$_t727c" = 0 ] && printf '%s' "$_t727o" | grep -qF 'go-by: owner-rev [authenticated: github-review]  GO = forge review 5551 by owner-rev'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "trace 727 (+): a one-act note prints 'GO = forge review 5551 by owner-rev' at the end of the line" "rc=$_t727c out=$_t727o"
  { git -C "$_T727" notes --ref=promotions show "$_t727s" | sed 's/^approval-token: .*/approval-token: "forge-review:55x1"/'; } > "$_T727/.n"
  git -C "$_T727" notes --ref=promotions add -f -F "$_T727/.n" "$_t727s"
  _t727o="$( cd "$_T727" && $VSH "$VERIFY" trace --ref "$_t727s" 2>&1 )" && _t727c=0 || _t727c=$?
  if [ "$_t727c" = 0 ] && ! printf '%s' "$_t727o" | grep -q 'GO = forge review'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "trace 727 (−): a go-act review note whose token is not digits prints no GO tail (nothing is invented)" "rc=$_t727c out=$_t727o"

  # (−) T2-8: a non-fast-forward RACE. A holds a free-text twin of ASHA (so the run DROPS content and
  # makes a backup) plus a new record on a2; the racer (clone B, via A's reference-transaction hook)
  # records and PUBLISHES the instant A's CAS moves the ledger, so A's first push is rejected. A must
  # unwind, delete the backup THIS run made, retry once, and publish. Both records end on origin, and
  # exactly ONE backup ref survives (the retry's), never two.
  mkledger s2race
  lrec "$LF/A" "$ASHA" "branch/s2r1"
  lrec "$LF/B" "$BSHA" "branch/s2r2"
  lrec "$LF/A" "$ASHA" "branch/s2r1" --no-push --token "local twin"
  la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_fa2" "branch/s2r3" --no-push
  if ldiverged "$LF/A"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/A")"
  lracer once
  lsync "$LF/A"
  _nb="$(git -C "$LF/A" for-each-ref 'refs/kit/promotions-presync-*' | wc -l | tr -d ' ')"
  if [ "$_anc" = 0 ] && [ -e "$LF/.raced" ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $_fa2" \
     && [ -n "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$_fa2")" ] \
     && git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | grep -q 'scope: branch/racer-' \
     && [ "$(lrev "$LF/A")" = "$(rrev "$LF")" ] && [ "$_nb" = 1 ] \
     && [ "$(git -C "$LF/A" rev-parse "$(git -C "$LF/A" for-each-ref --format='%(refname)' 'refs/kit/promotions-presync-*')")" = "$_lpre" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): non-ff race -> first push rejected, unwound, backup of the failed attempt deleted, retried ONCE, published; both records on origin; exactly one backup" "anc=$_anc nb=$_nb rc=$LRC out=$LOUT"

  # (+) T2-9 + T2-10: R2 backup + I1/I3 in ONE run with a twin AND a candidate. The twin (differing local
  # bytes) is dropped for origin's, so a backup ref exists and points at the OLD local tip; the candidate is
  # published. Origin's twin note is byte-identical afterwards (I1), and origin's ref list differs from
  # before ONLY in the ledger ref (I3: no backup ref or temp ref is ever pushed).
  mkledger s2bk
  lrec "$LF/A" "$ASHA" "branch/s2bk"
  lrec "$LF/B" "$ASHA" "branch/s2bk" --no-push --token "local twin"
  lrec "$LF/B" "$BSHA" "branch/s2bk2" --no-push
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"; _oa="$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$ASHA")"; _rpre0="$(rrev "$LF")"
  _rx="$(rrefs | grep -v " *refs/notes/$LR " || true)"
  lsync "$LF/B"
  _bk="$(git -C "$LF/B" for-each-ref --format='%(refname)' 'refs/kit/promotions-presync-*')"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && [ -n "$_bk" ] && [ "$(printf '%s\n' "$_bk" | wc -l | tr -d ' ')" = 1 ] \
     && [ "$(git -C "$LF/B" rev-parse "$_bk")" = "$_lpre" ] \
     && printf '%s' "$LOUT" | grep -q "sync: reconciled — 1 published, 1 origin-wins, 0 discarded (backup $_bk)"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): R2 — a twin-origin-wins with differing bytes leaves ONE backup ref at the old local tip; final line names it" "anc=$_anc bk=$_bk rc=$LRC out=$LOUT"
  if [ "$(rrev "$LF")" != "$_rpre0" ] && [ "$LRC" = 0 ] && [ -n "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$BSHA")" ] \
     && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" list "$ASHA")" = "$_oa" ] \
     && [ "$(rrefs | grep -v " *refs/notes/$LR " || true)" = "$_rx" ] \
     && [ -z "$(git --git-dir="$LF/remote.git" for-each-ref 'refs/kit/*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): I1 + I3 — origin's twin note byte-identical after; origin ref list differs only in the ledger; no backup/temp ref pushed" "rc=$LRC out=$LOUT"

  # (−) T2-11: origin has NO ledger and only discards would remain -> rc 2, the local ledger is never deleted.
  mkledger s2nolg
  lrec "$LF/B" "$BSHA" "branch/s2n" --no-push
  lsnap; lsync "$LF/B" --discard-local "$BSHA"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'origin has no ledger and nothing would remain to publish' \
     && printf '%s' "$LOUT" | grep -q 'record afresh' && [ "$(rrev "$LF")" = none ] && lunmoved \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (−): origin has no ledger + only a discard -> rc 2 'nothing would remain to publish', local ledger kept, no backup" "rc=$LRC out=$LOUT"

  # (−) C2: a BROKEN local ledger ref (points at a missing object) refuses with its own message; it must
  # never read as ABSENT (the old for-each-ref read skipped/blurred a broken ref).
  mkledger s2brk
  lrec "$LF/A" "$ASHA" "branch/s2brk"
  lfetch "$LF/B"
  printf '%s\n' 1111111111111111111111111111111111111111 > "$LF/B/.git/refs/notes/$LR"
  lsync "$LF/B"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'ledger ref .* is broken' \
     && [ "$(cat "$LF/B/.git/refs/notes/$LR")" = 1111111111111111111111111111111111111111 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync C2 (−): a broken local ledger ref -> rc 2 'ledger ref ... is broken', the ref is left as found (never read as absent)" "rc=$LRC out=$LOUT"

  # (−) C9: a TERM during sync cleans up its temp refs AND EXITS 143 (the trap used to clean up and CONTINUE).
  # A diverged twin fixture; the shimmed ls-tree sleeps 3s (scratch ref already fetched), TERM lands, and the
  # script must stop: ledger unchanged (the old code went on to CAS it to origin's tip), no temp ref left.
  # (INT is not tested: a non-interactive background shell starts with SIGINT ignored, so it cannot be trapped.)
  ltwinfix s2term
  lshim
  _lpre="$(lrev "$LF/B")"
  ( cd "$LF/B" && PATH="$LROOT/shim:$PATH" SLEEP_GIT_SUB=ls-tree PROMOTION_NOTES_REF="$LR" exec $VSH "$VERIFY" sync > "$LF/term.out" 2>&1 ) &
  _tp=$!
  sleep 1
  kill -TERM "$_tp" 2>/dev/null || true
  if wait "$_tp"; then _trc=0; else _trc=$?; fi
  if [ "$_trc" = 143 ] && [ "$(lrev "$LF/B")" = "$_lpre" ] \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/notes-remote-*' 'refs/notes/kit-sync-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync C9 (−): SIGTERM mid-sync -> temp refs cleaned AND exit 143 (does not continue), ledger unchanged" "trc=$_trc out=$(cat "$LF/term.out")"

  # =====================================================================================
  # sync T2, fix round 1. F1: DEFERRED SIGNALS. The C9 trap exited at once on INT/TERM, which broke
  # the publish-or-unwind guarantee (`record` AND `sync`): a TERM in the write->push->unwind window left
  # an UNPUBLISHED local note (the #658 stranded note), and a signal during the push left the publish
  # state unknown. The handler now only RECORDS the signal inside a critical section; on leaving it
  # the run exits with 130/143 having published or unwound. Outside a section it exits at once.
  # =====================================================================================
  # lsig <clone> <sleep-git-subcommand> <verb> [args...]: run the verb in the background with the git
  # shim SLEEPING (3s) on that subcommand; wait until the shim has started sleeping, send TERM, wait.
  lsig() {
    lshim; _sc="$1"; _ss="$2"; shift 2
    rm -f "$LF/sig.mark"
    ( cd "$_sc" && PATH="$LROOT/shim:$PATH" SLEEP_GIT_SUB="$_ss" SLEEP_MARK="$LF/sig.mark" PROMOTION_NOTES_REF="$LR" exec $VSH "$VERIFY" "$@" > "$LF/sig.out" 2>&1 ) &
    _sp=$!
    _sw=0; while [ ! -e "$LF/sig.mark" ] && [ "$_sw" -lt 100 ]; do sleep 0.1; _sw=$((_sw + 1)); done
    kill -TERM "$_sp" 2>/dev/null || true
    if wait "$_sp"; then LRC=0; else LRC=$?; fi
    LOUT="$(cat "$LF/sig.out")"
  }
  # lrejecthook: the fixture remote DECLINES every push (a pre-receive hook: not a non-ff, so never retried).
  lrejecthook() {
    printf '#!/bin/sh\necho declined-by-test\nexit 1\n' > "$LF/remote.git/hooks/pre-receive"
    chmod +x "$LF/remote.git/hooks/pre-receive"
  }
  # lput <clone> <object-name> <bodyfile>: add/replace a note ENTRY by plumbing (bypasses `notes add`'s
  # whitespace stripping and its object-must-exist check) as a new commit on the local ledger ref.
  lput() {
    _pb="$(git -C "$1" hash-object -w "$3")"; _pt="$(git -C "$1" rev-parse "refs/notes/$LR")"
    rm -f "$LF/lput.idx"
    GIT_INDEX_FILE="$LF/lput.idx" git -C "$1" read-tree "$_pt"
    GIT_INDEX_FILE="$LF/lput.idx" git -C "$1" update-index --add --cacheinfo "100644,$_pb,$2"
    _pn="$(GIT_INDEX_FILE="$LF/lput.idx" git -C "$1" write-tree)"
    _pc="$(lgid git -C "$1" commit-tree "$_pn" -p "$_pt" -m plumbed)"
    git -C "$1" update-ref "refs/notes/$LR" "$_pc"
  }
  # lsigfix <name>: diverged, with a twin (so a backup WOULD be made) and a valid candidate on BSHA.
  lsigfix() {
    mkledger "$1"
    lrec "$LF/A" "$ASHA" "branch/$1a"
    lrec "$LF/B" "$ASHA" "branch/$1a" --no-push --token "local twin"
    lrec "$LF/B" "$BSHA" "branch/$1b" --no-push
  }

  # (−) F1(a): `record`, TERM while the push sleeps and the remote then REJECTS -> the run still UNWINDS
  # (ledger back to its pre-record value, nothing unpublished) and exits 143.
  mkledger f1a
  lrec "$LF/A" "$ASHA" "branch/f1a0"
  lfetch "$LF/B"; _fpre="$(lrev "$LF/B")"
  lrejecthook
  lsig "$LF/B" push record --approved-sha "$BSHA" --approved-by "solo maintainer" --gate design --rung integration --class control-plane --scope branch/f1a --token "GO: f1a" --basis docs/architecture/x-design.md
  _frc="$LRC"; _fsout="$LOUT"
  llog "$LF/B" --unpushed
  if [ -e "$LF/sig.mark" ] && [ "$LRC" = 0 ] && [ "$(lrev "$LF/B")" = "$_fpre" ] && ! lnote "$LF/B" "$BSHA" \
     && ! printf '%s' "$LOUT" | grep -q "$BSHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(a) (−): record + TERM during a push the remote rejects -> ledger back at its pre-record value, nothing unpublished (log --unpushed lists no record)" "rrc=$_frc rout=$_fsout logrc=$LRC log=$LOUT"
  if [ "$_frc" = 143 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(a) (−): ... and that record run exits 143" "rc=$_frc out=$_fsout"

  # (+) F1(b): `record`, TERM while the push sleeps and the push SUCCEEDS -> the note is on origin, the local
  # ledger equals origin, exit 143, and the published record is NOT unwound.
  mkledger f1b
  lrec "$LF/A" "$ASHA" "branch/f1b0"
  lfetch "$LF/B"
  lsig "$LF/B" push record --approved-sha "$BSHA" --approved-by "solo maintainer" --gate design --rung integration --class control-plane --scope branch/f1b --token "GO: f1b" --basis docs/architecture/x-design.md
  if [ "$LRC" = 143 ] && rnote "$LF" "$BSHA" && lnote "$LF/B" "$BSHA" && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(b) (+): record + TERM during a push that SUCCEEDS -> note on origin, local == origin, exit 143, not unwound" "rc=$LRC out=$LOUT"

  # (−) F1(c): `sync`, TERM during the push with the remote rejecting -> the ledger is back at the old
  # local tip, THIS run's backup is deleted, exit 143 (nothing moved: local ledger, refs, origin).
  lsigfix f1c; lrejecthook
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsig "$LF/B" push sync
  if [ "$_anc" = 0 ] && [ -e "$LF/sig.mark" ] && [ "$LRC" = 143 ] && lunmoved \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*' 'refs/notes/kit-sync-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(c) (−): sync + TERM during a rejected push -> ledger back at the old local tip, this run's backup deleted, exit 143" "anc=$_anc rc=$LRC out=$LOUT"

  # (+) F1(d): `sync`, TERM BEFORE the critical section (a shimmed `git notes` sleeps during the BUILD) ->
  # no backup, no swap, ledger unchanged, no temp ref, exit 143. (Characterization: the section is not entered.)
  lsigfix f1d
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsig "$LF/B" notes sync
  if [ "$_anc" = 0 ] && [ -e "$LF/sig.mark" ] && [ "$LRC" = 143 ] && lunmoved \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*' 'refs/notes/kit-sync-*' 'refs/kit/notes-remote-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F1(d) (+): sync + TERM before the critical section (during the build) -> no backup, no swap, ledger unchanged, no temp ref, exit 143" "anc=$_anc rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync T2, fix round 1. F2: the security-relevant re-validation checks each get their own leg (a
  # mutant deleting the check reds it). lfix + lvrefused idiom; every leg damages exactly ONE thing.
  # =====================================================================================
  # (lvcase is defined with lvrefused, above)
  # V2: approved-sha names a DIFFERENT resolvable commit.
  lfix f2v2; lmut "$LF/B" "$BSHA" "s/^approved-sha: .*/approved-sha: $ASHA/"
  lvcase "sync F2(1) (−): approved-sha rewritten to a DIFFERENT resolvable commit -> rc 2 naming approved-sha, nothing moved (V2)" 'approved-sha'
  # V5: a change-class outside record's vocabulary.
  lfix f2v5; lmut "$LF/B" "$BSHA" 's/^change-class: .*/change-class: bogus/'
  lvcase "sync F2(2) (−): change-class: bogus -> rc 2 naming change-class, nothing moved (V5)" 'change-class'
  # V6 + I5: a scope record would refuse, PLUS a forged label: the scope is named, approved-by is NOT (V6 runs before V7).
  lfix f2v6; lmut "$LF/B" "$BSHA" 's/^scope: .*/scope: branch\/a b/; s/^\(approved-by: .*\) \[[^]]*\]$/\1 [authenticated: github-review]/'
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'scope' && ! printf '%s' "$LOUT" | grep -q 'approved-by'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(3) (−): scope 'branch/a b' + a forged label -> rc 2 naming scope and NOT approved-by (V6, and V1-V6 before V7)" "anc=$_anc rc=$LRC out=$LOUT"
  # V1 control bytes: an embedded CR.
  lfix f2cr; lmut "$LF/B" "$BSHA" "s/^gate: .*/gate: de$(printf '\r')sign/"
  lvcase "sync F2(4) (−): an embedded CR in the body -> rc 2 naming the grammar check, nothing moved (V1 control bytes)" 'grammar'
  # The approved commit object is ABSENT locally: a note entry on a name that resolves to no object.
  lfix f2obj; _x=1234567890123456789012345678901234567890
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" > "$LF/x.txt"; lput "$LF/B" "$_x" "$LF/x.txt"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $_x" \
     && printf '%s' "$LOUT" | grep -q 'not present locally' && ! printf '%s' "$LOUT" | grep -q 'published' && lunmoved; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(5) (−): a candidate whose approved commit object is absent locally -> rc 2 naming the missing object, nothing moved" "anc=$_anc rc=$LRC out=$LOUT"
  # A remote hook that prints an ESC byte and DECLINES (not a non-ff): rc 2, ledger unwound, no presync ref, NO ESC in the output.
  lfix f2esc
  printf '#!/bin/sh\nprintf "nope \\033[31mred\\033[0m\\n"\nexit 1\n' > "$LF/remote.git/hooks/pre-receive"; chmod +x "$LF/remote.git/hooks/pre-receive"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'nope' && lunmoved \
     && [ -z "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*')" ] \
     && ! printf '%s' "$LOUT" | grep -q "$(printf '\033')"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(6) (−): a remote hook printing an ESC and declining -> rc 2, ledger unwound, no presync ref, no ESC byte relayed (git's text still shown)" "anc=$_anc rc=$LRC out=$LOUT"
  # A SECOND non-ff (`lracer always`): rc 2, the ledger unwound, this run's backup deleted.
  mkledger f2race
  lrec "$LF/A" "$ASHA" "branch/f2r1"
  lrec "$LF/B" "$BSHA" "branch/f2r2"
  lrec "$LF/A" "$ASHA" "branch/f2r1" --no-push --token "local twin"
  la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_fa2" "branch/f2r3" --no-push
  if ldiverged "$LF/A"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/A")"
  lracer always
  lsync "$LF/A"
  git -C "$LF/A" config --unset core.hooksPath
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'moved twice' && [ "$(lrev "$LF/A")" = "$_lpre" ] \
     && [ -z "$(git -C "$LF/A" for-each-ref 'refs/kit/promotions-presync-*')" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F2(7) (−): a SECOND non-ff (racer always) -> rc 2 'moved twice', ledger unwound to the old local tip, this run's backup deleted" "anc=$_anc rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync T2, fix round 1. F3: the ledger ref is resolved by its EXACT full name (no DWIM).
  # =====================================================================================
  mkledger f3
  lrec "$LF/A" "$ASHA" "branch/f3"
  git -C "$LF/B" branch "refs/notes/$LR" HEAD 2>/dev/null
  _dwim="$(git -C "$LF/B" rev-parse -q --verify "refs/notes/$LR" 2>/dev/null || true)"
  lsync "$LF/B"
  # positive anchor: the DWIM really resolves (a branch), yet no notes ref existed before the sync
  if [ -n "$_dwim" ] && git -C "$LF/B" show-ref --verify -q "refs/heads/refs/notes/$LR" 2>/dev/null; then _f3a=0; else _f3a=1; fi
  if [ "$_f3a" = 0 ] && [ "$LRC" = 0 ] && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] && printf '%s' "$LOUT" | grep -q 'fast-forwarded'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F3 (−): a BRANCH named refs/notes/<ledger> and no notes ref -> the ledger reads as ABSENT (fast-forwarded to origin's), never as that branch" "dwim=$_dwim rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync T2, fix round 1. F4: V1 is byte-exact with what `record` stores (`notes add -F` strips trailing whitespace).
  # =====================================================================================
  mkledger f4a
  lrec "$LF/A" "$ASHA" "branch/f4a" --basis ' '
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'whitespace-only' && printf '%s' "$LOUT" | grep -q -- '--basis' && ! lnote "$LF/A" "$ASHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F4(a) (−): record --basis ' ' -> rc 2 '--basis is whitespace-only', no note" "rc=$LRC out=$LOUT"
  lrec "$LF/A" "$ASHA" "branch/f4a" --gate ' '
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'whitespace-only' && printf '%s' "$LOUT" | grep -q -- '--gate' && ! lnote "$LF/A" "$ASHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F4(a) (−): record --gate ' ' -> rc 2 '--gate is whitespace-only', no note" "rc=$LRC out=$LOUT"
  # (b) a hand-minted note with a trailing SPACE on basis: (plumbed: `notes add` would strip it).
  lfix f4b
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" | sed 's/^basis: .*/& /' > "$LF/ts.txt"; lput "$LF/B" "$BSHA" "$LF/ts.txt"
  lvcase "sync F4(b) (−): a trailing space on a body line -> rc 2 naming the grammar check (record never stores one)" 'grammar'
  # (c) recorded-at pinned to YYYY-MM-DDTHH:MM:SSZ or the literal 'unknown'.
  lfix f4c; lmut "$LF/B" "$BSHA" 's/^recorded-at: .*/recorded-at: yesterday/'
  lvcase "sync F4(c) (−): a malformed recorded-at -> rc 2 naming recorded-at" 'recorded-at'

  # =====================================================================================
  # sync T2, fix round 1. F5 (converted in T3 step 0): the postcondition read must not hide git's rc and
  # must pick the ONE line whose ref field is EXACTLY refs/notes/<ledger>. ls-remote patterns match
  # trailing path components, so a look-alike branch refs/heads/refs/notes/<ledger> answers too (and sorts
  # FIRST). (a) a look-alike at a STALE sha must not fail a successful publish nor be read as the answer.
  # (b) an origin that no longer answers the exact ref after the push -> POSTCONDITION FAILED rc 2.
  # (Two EXACT lines are not constructible: a ref name is unique in a repository.)
  # =====================================================================================
  lfix f5post
  printf '#!/bin/sh\ngit update-ref "refs/heads/refs/notes/%s" "$(git rev-parse "refs/notes/%s~1")"\nexit 0\n' "$LR" "$LR" > "$LF/remote.git/hooks/post-receive"
  chmod +x "$LF/remote.git/hooks/post-receive"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  _lk="$(git --git-dir="$LF/remote.git" for-each-ref "refs/heads/refs/notes/$LR" | grep -c .)"
  if [ "$_anc" = 0 ] && [ "$_lk" = 1 ] && [ "$LRC" = 0 ] && ! printf '%s' "$LOUT" | grep -q 'POSTCONDITION FAILED' \
     && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F5a (+): origin also carries refs/heads/refs/notes/<ledger> (stale sha, answers first) -> the exact-ref line is chosen: rc 0, postcondition passes" "anc=$_anc lk=$_lk rc=$LRC out=$LOUT"
  lfix f5gone
  printf '#!/bin/sh\ngit update-ref -d "refs/notes/%s"\nexit 0\n' "$LR" > "$LF/remote.git/hooks/post-receive"
  chmod +x "$LF/remote.git/hooks/post-receive"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'POSTCONDITION FAILED'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync F5b (−): the exact ref is absent on origin after the push -> POSTCONDITION FAILED rc 2" "anc=$_anc rc=$LRC out=$LOUT"

  # =====================================================================================
  # sync, WHOLE-BRANCH fix round 1 (A1-A7 from the whole-branch reviewer, B1-B7 from the security seat).
  # =====================================================================================
  # lputrm <git-dir-or-clone> <name>: remove one note ENTRY by plumbing, as a new commit on that repo's ledger.
  lputrm() {
    _rmt="$(git -C "$1" rev-parse "refs/notes/$LR")"
    _rmn="$(git -C "$1" ls-tree "$_rmt^{tree}" | grep -v "$(printf '\t')$2\$" | git -C "$1" mktree)"
    _rmc="$(lgid git -C "$1" commit-tree "$_rmn" -p "$_rmt" -m removed)"
    git -C "$1" update-ref "refs/notes/$LR" "$_rmc"
  }
  # lplant <clone> <symref-prefix> <verb> [args...]: run the producer with the git shim HOLDING its first
  # `rev-parse` (script line 56, before any mode runs), plant <prefix><its own pid> as a SYMBOLIC ref to the
  # ledger (the pid is `$!`: the subshell execs, so it IS the script's `$$`), then release it. Sets LRC/LOUT/_wpid.
  lplant() {
    lshim; _wc="$1"; _wf="$2"; shift 2
    rm -f "$LF/wait.started" "$LF/wait.go"
    ( cd "$_wc" && PATH="$LROOT/shim:$PATH" WAIT_GIT_SUB=rev-parse WAIT_MARK="$LF/wait" PROMOTION_NOTES_REF="${_wnr:-$LR}" exec $VSH "$VERIFY" "$@" > "$LF/plant.out" 2>&1 ) &
    _wpid=$!
    _ww=0; while [ ! -e "$LF/wait.started" ] && [ "$_ww" -lt 100 ]; do sleep 0.1; _ww=$((_ww + 1)); done
    git -C "$_wc" symbolic-ref "$_wf$_wpid" "refs/notes/${_wnr:-$LR}"
    : > "$LF/wait.go"
    if wait "$_wpid"; then LRC=0; else LRC=$?; fi
    LOUT="$(cat "$LF/plant.out")"
  }
  # lleaks <clone>: prints any temp/scratch notes ref left in the clone or on the remote.
  lleaks() {
    git -C "$1" for-each-ref 'refs/notes/kit-sync-*' 'refs/notes/refs/*' 'refs/kit/notes-remote-*' 2>/dev/null
    git --git-dir="$LF/remote.git" for-each-ref 'refs/notes/kit-sync-*' 'refs/notes/refs/*' 'refs/kit/notes-remote-*' 2>/dev/null
  }
  _esc="$(printf '\033')"

  # A1(a): the remedy for a candidate whose approved commit is ABSENT locally must be runnable — V2 prints
  # `sync --discard-local <sha>` for exactly this case, and the value used to be resolved to a COMMIT object.
  lfix a1a; _x=1234567890123456789012345678901234567890
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" > "$LF/x.txt"; lput "$LF/B" "$_x" "$LF/x.txt"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _rpre="$(rrev "$LF")"
  lsync "$LF/B" --discard-local "$_x" --discard-local "$BSHA"
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "discarded-local $_x" \
     && [ "$(rrev "$LF")" = "$_rpre" ] && [ "$(lrev "$LF/B")" = "$_rpre" ] \
     && [ "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*' | wc -l | tr -d ' ')" = 1 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A1(a) (+): --discard-local <40-hex of an ABSENT commit> is accepted -> rc 0, origin unchanged, one backup ref" "anc=$_anc rc=$LRC out=$LOUT"
  # A1(a'): a short prefix resolves against the NOTE PATHS (not commits): unique -> accepted; unknown, ambiguous,
  # uppercase -> refused naming the value. --dry-run, so one fixture serves every variant.
  lfix a1p
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" > "$LF/x.txt"; lput "$LF/B" "$_x" "$LF/x.txt"
  lsync "$LF/B" --dry-run --discard-local 12345678; _c1="$LRC"; _o1="$LOUT"
  lsync "$LF/B" --dry-run --discard-local dead; _c2="$LRC"; _o2="$LOUT"
  lsync "$LF/B" --dry-run --discard-local 12345678AB; _c3="$LRC"; _o3="$LOUT"
  lput "$LF/B" 1234567800000000000000000000000000000000 "$LF/x.txt"
  lsync "$LF/B" --dry-run --discard-local 12345678; _c4="$LRC"; _o4="$LOUT"
  if [ "$_c1" = 0 ] && printf '%s' "$_o1" | grep -q "WOULD discarded-local $_x" \
     && [ "$_c2" = 2 ] && printf '%s' "$_o2" | grep -q "dead" \
     && [ "$_c3" = 2 ] && printf '%s' "$_o3" | grep -q "12345678AB" \
     && [ "$_c4" = 2 ] && printf '%s' "$_o4" | grep -q "ambiguous"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A1(a') (−/+): a unique note-path prefix is accepted; unknown / uppercase / ambiguous are refused naming the value" "c1=$_c1 o1=$_o1 c2=$_c2 o2=$_o2 c3=$_c3 o3=$_o3 c4=$_c4 o4=$_o4"
  # A1(b): a VOIDED note on an absent commit (published, removed on origin) — the voided refusal prints the same remedy.
  mkledger a1b
  lrec "$LF/A" "$ASHA" "branch/a1b"
  lfetch "$LF/B"
  git -C "$LF/B" notes --ref="$LR" show "$ASHA" > "$LF/x.txt"; lput "$LF/B" "$_x" "$LF/x.txt"
  git -C "$LF/B" push -q origin "refs/notes/$LR" 2>/dev/null
  lputrm "$LF/remote.git" "$_x"
  lrec "$LF/B" "$BSHA" "branch/a1bb" --no-push
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"; _c1="$LRC"; _o1="$LOUT"
  lsync "$LF/B" --discard-local "$_x"
  if [ "$_anc" = 0 ] && [ "$_c1" = 2 ] && printf '%s' "$_o1" | grep -q "VOIDED upstream" && printf '%s' "$_o1" | grep -q "sync --discard-local $_x" \
     && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "discarded-local $_x (voided upstream)" \
     && [ -z "$(git --git-dir="$LF/remote.git" ls-tree "refs/notes/$LR^{tree}" | grep "$_x" || true)" ] \
     && [ "$(git -C "$LF/B" for-each-ref 'refs/kit/promotions-presync-*' | wc -l | tr -d ' ')" = 1 ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A1(b) (+): a VOIDED note on an absent commit — the printed remedy runs: rc 0, the voided note is not published, one backup ref" "anc=$_anc c1=$_c1 o1=$_o1 rc=$LRC out=$LOUT"

  # A2: config-sensitive porcelain. `log.showRoot=false` hides the ROOT commit's listing from a bare `git log
  # --name-only`; the voided-history read must pin `--root`. Anchors: the config really hides the root here, and
  # the flag really restores it (so a mutant dropping `--root` is caught even where the removal commit also lists it).
  mkledger a2root
  lrec "$LF/A" "$ASHA" "branch/a2r"
  lfetch "$LF/B"
  lgid git --git-dir="$LF/remote.git" notes --ref="$LR" remove "$ASHA"
  lrec "$LF/B" "$BSHA" "branch/a2rb" --no-push
  git -C "$LF/B" config log.showRoot false
  _h0="$(git -C "$LF/B" log --no-renames -m --name-only --format= "refs/notes/$LR" | tr -d '/')"
  _h1="$(git -C "$LF/B" log --root --no-renames -m --name-only --format= "refs/notes/$LR" | tr -d '/')"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lsync "$LF/B"
  _o1="$LOUT"; _c1="$LRC"
  # The removal commit ALSO lists the path, so the config alone cannot flip this scenario: pin the FLAG itself.
  # The shim fails any `git log --name-only` that lacks `--root` (rc 128); the sync must still reach VOIDED.
  lshim
  if _o2="$( cd "$LF/B" && PATH="$LROOT/shim:$PATH" REQUIRE_ROOT=1 PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" sync 2>&1 )"; then _c2=0; else _c2=$?; fi
  if ! printf '%s\n' "$_h0" | grep -qx "$ASHA" && printf '%s\n' "$_h1" | grep -qx "$ASHA" \
     && [ "$_anc" = 0 ] && [ "$_c1" = 2 ] && printf '%s' "$_o1" | grep -q "REFUSED $ASHA" \
     && printf '%s' "$_o1" | grep -q 'VOIDED upstream' && [ "$(lrev "$LF/B")" = "$_lpre" ] \
     && [ "$_c2" = 2 ] && printf '%s' "$_o2" | grep -q 'VOIDED upstream' && ! printf '%s' "$_o2" | grep -q 'shim: log without --root'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A2 (−): log.showRoot=false in the clone must not blind the voided arm (the FIRST-ever note, later removed) -> rc 2 VOIDED upstream, and the history read pins --root" "anc=$_anc c1=$_c1 o1=$_o1 c2=$_c2 o2=$_o2 h0=$_h0"

  # A3: V7 refuses a whitespace-only approver id, as `record` does (`approved-by:   [self-asserted]`).
  lfix a3; lmut "$LF/B" "$BSHA" 's/^approved-by: .*/approved-by:   [self-asserted]/'
  lvcase "sync A3 (−): a whitespace-only approver id -> rc 2 naming approved-by, nothing moved (V7)" 'approved-by'

  # A5 (dash `echo` expands \0NNN) + B2: a refusal message must never carry a control byte from note text
  # (A5: literal backslash-digits in the note's kit-row) or from a commit's own trailer (B2: a real ESC in Kit-Row).
  lfix a5; lmut "$LF/B" "$BSHA" 's/^kit-row: .*/kit-row: \\0033[2J/'
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && lvrefused 'kit-row' && printf '%s' "$LOUT" | grep -qF '\0033[2J' \
     && ! printf '%s' "$LOUT" | grep -q "$_esc"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A5 (−): note text carrying the literal characters backslash-0033[2J reaches a refusal as LITERAL text — no ESC byte (printf, not echo)" "anc=$_anc rc=$LRC out=$LOUT"
  lfix b2
  git -C "$LF/B" commit -q --allow-empty -m esc-row -m "Kit-Row: A${_esc}[2J"; _nb2="$(git -C "$LF/B" rev-parse HEAD)"
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" | sed "s/^approved-sha: .*/approved-sha: $_nb2/" > "$LF/x.txt"; lput "$LF/B" "$_nb2" "$LF/x.txt"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $_nb2" && printf '%s' "$LOUT" | grep -q "kit-row" \
     && printf '%s' "$LOUT" | grep -qF 'A[2J' && ! printf '%s' "$LOUT" | grep -q "$_esc" && lunmoved; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B2 (−): a commit whose own Kit-Row trailer carries an ESC is printed CLEANED in the V4 refusal (no ESC byte)" "anc=$_anc rc=$LRC out=$LOUT"

  # A7: I4 — no temp/scratch notes ref survives a successful, a refused and a dry-run sync (clone AND remote).
  lfix i4dry; lsync "$LF/B" --dry-run; _r1="$LRC"; _k1="$(lleaks "$LF/B")"
  lfix i4ref; lforge "$LF/B" "$BSHA" "signed: gpg"; lsync "$LF/B"; _r2="$LRC"; _k2="$(lleaks "$LF/B")"
  lfix i4ok; lsync "$LF/B"; _r3="$LRC"; _k3="$(lleaks "$LF/B")"; _o3="$LOUT"
  if [ "$_r1" = 0 ] && [ "$_r2" = 2 ] && [ "$_r3" = 0 ] && printf '%s' "$_o3" | grep -q "published $BSHA" \
     && [ -z "$_k1$_k2$_k3" ]; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync (+): I4 — no temp or scratch ref survives a successful, a refused and a dry-run sync" "r=$_r1/$_r2/$_r3 leaks=[$_k1|$_k2|$_k3]"

  # B1: a pre-planted SYMBOLIC ref at a temp-ref name must not be written through (nor deleted through by the
  # cleanup): the ledger itself would be clobbered / deleted. The run REFUSES, naming the ref; ledger + origin intact.
  lfix b1a
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"; _rpre="$(rrev "$LF")"
  lplant "$LF/B" "refs/notes/kit-sync-" sync
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && [ "$(lrev "$LF/B")" = "$_lpre" ] && [ "$(rrev "$LF")" = "$_rpre" ] \
     && printf '%s' "$LOUT" | grep -qF "refs/notes/kit-sync-$_wpid"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B1(a) (−): a symref planted at refs/notes/kit-sync-<pid> -> sync refuses naming it; the ledger and origin are intact" "anc=$_anc rc=$LRC lrev=$(lrev "$LF/B") want=$_lpre out=$LOUT"
  lfix b1b
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lplant "$LF/B" "refs/kit/notes-remote-" log --unpushed
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && [ "$(lrev "$LF/B")" = "$_lpre" ] \
     && printf '%s' "$LOUT" | grep -qF "refs/kit/notes-remote-$_wpid"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B1(b) (−): a symref planted at the scratch ref -> log --unpushed refuses naming it; the local ledger is intact" "anc=$_anc rc=$LRC lrev=$(lrev "$LF/B") want=$_lpre out=$LOUT"
  lfix b1c
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  _lpre="$(lrev "$LF/B")"
  lplant "$LF/B" "refs/kit/notes-remote-" record --approved-sha "$ASHA" --approved-by "solo maintainer" --gate design --rung integration --class control-plane --scope branch/b1c --token "GO: b1c" --basis docs/architecture/x-design.md
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && [ "$(lrev "$LF/B")" = "$_lpre" ] \
     && printf '%s' "$LOUT" | grep -qF "refs/kit/notes-remote-$_wpid"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B1(c) (−): the same symref at the scratch ref -> record's sync-in refuses naming it; the local ledger is intact" "anc=$_anc rc=$LRC lrev=$(lrev "$LF/B") want=$_lpre out=$LOUT"

  # B3: a non-40-hex path in the LOCAL ledger tree REFUSES (it used to be skipped silently, with no backup).
  lfix b3
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" > "$LF/x.txt"; lput "$LF/B" not-a-sha "$LF/x.txt"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsnap; lsync "$LF/B"
  if [ "$_anc" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qF 'not-a-sha' && ! printf '%s' "$LOUT" | grep -q 'published' && lunmoved \
     && printf '%s' "$LOUT" | grep -qF "git ls-tree -r refs/notes/$LR" && printf '%s' "$LOUT" | grep -qF 'operator-only'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B3 (−): a non-40-hex entry in the local ledger tree -> rc 2 naming the path AND the remedy (ls-tree inspect, operator-only repair), ledger unchanged (never silently dropped)" "anc=$_anc rc=$LRC out=$LOUT"

  # B4: the voided arm's horizon is the local object store — a SHALLOW repository is refused.
  mkledger b4
  lrec "$LF/A" "$ASHA" "branch/b4a"
  git clone -q --depth 1 -b main "file://$LF/remote.git" "$LF/S" 2>/dev/null
  # S8a: --depth needs the file:// form, which the lib's URL rule (rightly) does not accept; the clone stays shallow, its origin becomes the plain path (the fixture-only form the stub lib relaxes)
  git -C "$LF/S" remote set-url origin "$LF/remote.git"
  git -C "$LF/S" config user.email t@example.com; git -C "$LF/S" config user.name t; git -C "$LF/S" config commit.gpgsign false
  git -C "$LF/S" fetch -q origin "refs/notes/$LR:refs/notes/$LR"
  printf 's-side change\n' >> "$LF/S/docs/architecture/x-design.md"; git -C "$LF/S" add docs/architecture/x-design.md
  git -C "$LF/S" commit -q -m s-side; _ssha="$(git -C "$LF/S" rev-parse HEAD)"
  lrec "$LF/S" "$_ssha" "branch/b4s" --no-push
  la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_fa2" "branch/b4b"
  _shal="$(git -C "$LF/S" rev-parse --is-shallow-repository)"
  if git -C "$LF/S" merge-base --is-ancestor "$(lrev "$LF/S")" "$(rrev "$LF")" 2>/dev/null; then _anc=1; else _anc=0; fi
  _lpre="$(lrev "$LF/S")"
  lsync "$LF/S"
  if [ "$_shal" = true ] && [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $_ssha" && rnote "$LF" "$_ssha"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B4(a) (+): a shallow BRANCH clone whose notes chain was fetched in full syncs normally -> rc 0, published" "shallow=$_shal anc=$_anc rc=$LRC out=$LOUT"
  # B4(b): a notes chain TRUNCATED by --depth (its tip is a graft) is refused, naming 'shallow', ledger unchanged.
  mkledger b4b
  lrec "$LF/A" "$ASHA" "branch/b4ba"
  la2 "$LF/A"; _fa2="$(git -C "$LF/A" rev-parse HEAD)"
  lrec "$LF/A" "$_fa2" "branch/b4bb"
  git clone -q "file://$LF/remote.git" "$LF/S2" 2>/dev/null
  git -C "$LF/S2" remote set-url origin "$LF/remote.git"   # S8a: as for S above
  git -C "$LF/S2" config user.email t@example.com; git -C "$LF/S2" config user.name t; git -C "$LF/S2" config commit.gpgsign false
  git -C "$LF/S2" fetch -q --depth 1 origin "refs/notes/$LR:refs/notes/$LR"
  printf 's2-side change\n' >> "$LF/S2/docs/architecture/x-design.md"; git -C "$LF/S2" add docs/architecture/x-design.md
  git -C "$LF/S2" commit -q -m s2-side; _s2sha="$(git -C "$LF/S2" rev-parse HEAD)"
  lrec "$LF/S2" "$_s2sha" "branch/b4bs" --no-push
  _lpre="$(lrev "$LF/S2")"
  lsync "$LF/S2"
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qi 'shallow' && [ "$(lrev "$LF/S2")" = "$_lpre" ] && ! printf '%s' "$LOUT" | grep -q 'published'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B4(b) (−): a notes chain truncated by a shallow fetch -> rc 2 naming 'shallow', ledger unchanged" "rc=$LRC lrev=$(lrev "$LF/S2") want=$_lpre out=$LOUT"

  # B7: the postcondition must tell a benign race (another record landed on top of OUR push) from a failed publish.
  lfix b7
  printf '#!/bin/sh\nt="$(git rev-parse "refs/notes/%s^{tree}")"\nc="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e git commit-tree "$t" -p "refs/notes/%s" -m race)"\ngit update-ref "refs/notes/%s" "$c"\nexit 0\n' "$LR" "$LR" "$LR" > "$LF/remote.git/hooks/post-receive"
  chmod +x "$LF/remote.git/hooks/post-receive"
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  lsync "$LF/B"
  git -C "$LF/B" fetch -q origin "refs/notes/$LR:refs/kit/anchor-remote" 2>/dev/null
  _ob="$(git -C "$LF/B" merge-base --is-ancestor "$(lrev "$LF/B")" "$(rrev "$LF")" && echo yes || echo no)"
  git -C "$LF/B" update-ref -d refs/kit/anchor-remote
  if [ "$_anc" = 0 ] && [ "$LRC" = 0 ] && [ "$_ob" = yes ] && [ "$(lrev "$LF/B")" != "$(rrev "$LF")" ] \
     && printf '%s' "$LOUT" | grep -q 'origin has since moved on' && ! printf '%s' "$LOUT" | grep -q 'POSTCONDITION FAILED'; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync B7 (+): a record landing on top of our push is a benign race -> rc 0 'published (origin has since moved on)', not POSTCONDITION FAILED" "anc=$_anc ob=$_ob rc=$LRC out=$LOUT"

  # C1: with `remote.origin.fetch = +refs/notes/*:refs/notes/*` a fetch into the scratch ref would ALSO force-update
  # the local ledger through git's opportunistic remote-tracking update. `--refmap=` disables it: --dry-run must not
  # write the ledger, `log --unpushed` must still list the unpublished record, and a live sync must still publish.
  lfix c1
  if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
  git -C "$LF/B" config remote.origin.fetch '+refs/notes/*:refs/notes/*'
  lsnap; lsync "$LF/B" --dry-run; _c1="$LRC"; _o1="$LOUT"; _k1=1; lunmoved && _k1=0
  llog "$LF/B" --unpushed; _c2="$LRC"; _o2="$LOUT"; _k2=1; [ "$(lrev "$LF/B")" = "$_s_l" ] && _k2=0
  lsync "$LF/B"; _c3="$LRC"; _o3="$LOUT"
  if [ "$_anc" = 0 ] && [ "$_c1" = 0 ] && [ "$_k1" = 0 ] && printf '%s' "$_o1" | grep -q "candidate $BSHA" \
     && [ "$_c2" = 0 ] && [ "$_k2" = 0 ] && printf '%s' "$_o2" | grep -q "## $BSHA (unpublished)" \
     && [ "$_c3" = 0 ] && printf '%s' "$_o3" | grep -q "published $BSHA" && rnote "$LF" "$BSHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync C1 (−/+): an opportunistic notes refmap in the clone must not let a fetch write the ledger — dry-run leaves it unmoved, log --unpushed still lists the record, a live sync still publishes" "anc=$_anc c=$_c1/$_c2/$_c3 kept=$_k1/$_k2 o1=$_o1 o2=$_o2 o3=$_o3"

  # C2: land's confirm fetch must not write through (nor delete through) a symref planted at its pid-named ref.
  mkorigin c2; LF="$LO"; rm -f "$LAND_MARK"; _wnr="$LR2"
  # (the earlier land section's cleanup removed $LAND_STUB with the land-* fixtures: recreate a stub)
  LAND_STUB="$LROOT/c2-stub"; printf '#!/bin/sh\ntouch %s\n' "'$LAND_MARK'" > "$LAND_STUB"; chmod +x "$LAND_STUB"
  _c2_path="$PATH"; PATH="$(lgh "$LOSHA" "solo maintainer"):$PATH"
  lplant "$LOA" "refs/notes/kit-land-confirm-" land --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $LOSHA" --approved-sha "$LOSHA" --approved-by "solo maintainer" --go-by "the owner" --gate release-candidate --rung rc --class control-plane --scope "PR #77" --token "GO: land c2"
  PATH="$_c2_path"; _wnr=""
  if [ "$LRC" != 0 ] && printf '%s' "$LOUT" | grep -qF "refs/notes/kit-land-confirm-$_wpid" && [ ! -f "$LAND_MARK" ] \
     && git -C "$LOA" rev-parse -q --verify "refs/notes/$LR2" >/dev/null && onote "$LOSHA"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "land C2 (−): a symref planted at refs/notes/kit-land-confirm-<pid> -> land refuses naming it, no merge, the ledger (local and origin) intact" "rc=$LRC merged=$( [ -f "$LAND_MARK" ] && echo yes || echo no ) ledger=$(git -C "$LOA" rev-parse -q --verify "refs/notes/$LR2" || echo none) out=$LOUT"

  # C6: a prefix shared by a LOCAL-only and an ORIGIN-only note path is ambiguous.
  lfix a1q
  git -C "$LF/B" notes --ref="$LR" show "$BSHA" > "$LF/x.txt"; lput "$LF/B" 1234567890123456789012345678901234567890 "$LF/x.txt"
  lput "$LF/remote.git" 1234567855555555555555555555555555555555 "$LF/x.txt"
  lsync "$LF/B" --dry-run --discard-local 12345678
  if [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "ambiguous"; then _lc=0; else _lc=1; fi
  lpass "$_lc" "sync A1(a'') (−): a prefix shared by a local-only and an origin-only note path -> refused as ambiguous" "rc=$LRC out=$LOUT"

  # =====================================================================================
  # SWAS-323 slice A: a GO note is a LIST of records, keyed (scope, gate); a second GO on the same commit no longer erases the first.
  # Each cell is a function over a fixture NAME that returns 0 when the property holds. _j323 runs it against the real gate (must hold)
  # and, for a mutant, against a sed-edited COPY of the gate (must NOT hold: the cell has teeth). R1 R2 R3 R5 R7 R8 R9 R10 R11 R12 L1 S1 T1 D1.
  # =====================================================================================
  _j323() {   # <label> <cell fn> <sed|-> <desc>
    _jv0="$VERIFY"
    if [ "$3" != - ] && [ "${J323_COPY:-0}" = 1 ]; then
      # a LAND cell: the copy must carry the layout of the gate under test (the evidence leg reads it), so it is built by tr_copy, then sed-edited
      _jx="$(fx_facts "$FX_OWN")"
      tr_copy "$LROOT/m323-$1" "${_jx%% *}" "${_jx##* }" "$(printf '%s' "$_jx" | cut -d' ' -f2)"
      cp "$LROOT/m323-$1/scripts/promotion-verify.sh" "$LROOT/m323-$1/orig.sh"
      sed "$3" "$LROOT/m323-$1/orig.sh" > "$LROOT/m323-$1/scripts/promotion-verify.sh"
      if cmp -s "$LROOT/m323-$1/orig.sh" "$LROOT/m323-$1/scripts/promotion-verify.sh"; then echo "FAIL: $1: the mutant changed nothing"; st=1; VERIFY="$_jv0"; return 0; fi
      VERIFY="$LROOT/m323-$1/scripts/promotion-verify.sh"
    elif [ "$3" != - ]; then
      mkdir -p "$LROOT/m323-$1"; sed "$3" "$VERIFY" > "$LROOT/m323-$1/promotion-verify.sh"
      cp "$(dirname "$VERIFY")/kit-mode-lib.sh" "$LROOT/m323-$1/kit-mode-lib.sh"   # S8a: a single-file copy keeps its stub lib beside it
      if cmp -s "$VERIFY" "$LROOT/m323-$1/promotion-verify.sh"; then echo "FAIL: $1: the mutant changed nothing"; st=1; VERIFY="$_jv0"; return 0; fi
      VERIFY="$LROOT/m323-$1/promotion-verify.sh"
    fi
    _op323=1
    if "$2" "m323$1"; then _jr=0; else _jr=1; fi
    VERIFY="$_jv0"
    if [ "$3" = - ]; then lpass "$_jr" "$1: $4" "cell failed rc=$LRC out=$LOUT"
    elif [ "$_op323" != 0 ]; then echo "FAIL: $1: $4 -- the mutant copy's OPERATION failed outright (so its red proves nothing): rc=$LRC out=$LOUT"; st=1
    elif [ "$_jr" = 1 ]; then echo "PASS: $1: $4 (the mutant is killed)"
    else echo "FAIL: $1: $4 -- the mutant SURVIVED"; st=1; fi
  }
  # _opok: the operation under test RAN to its own verdict (no crash, no missing file): the cell sets _op323=0 only then, so under a mutant
  # only the property may differ.
  _opok() { case "$LOUT" in *'syntax error'*|*'not found'*|*'No such file'*) return 1 ;; esac; return 0; }
  _n323() { git -C "$LF/A" notes --ref="$LR" show "$ASHA" 2>/dev/null; }
  _f_r1() {   # two scopes on one sha: both kept, in order, and both on origin
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r1a"; _x1="$LRC"; lrec "$LF/A" "$ASHA" "branch/r1b"; _x2="$LRC"
    _nn="$(_n323)"; _ro="$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$ASHA" 2>/dev/null)"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ]; then _op323=0; fi   # both records WERE written: only the property may differ under a mutant
    [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] \
      && [ "$(printf '%s\n' "$_nn" | sed -n 's/^scope: //p' | tr '\n' ' ')" = 'branch/r1a branch/r1b ' ] && [ "$_ro" = "$_nn" ]
  }
  _f_r2() {   # a re-record of the same (scope, gate) supersedes only that key
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r2a"; lrec "$LF/A" "$ASHA" "branch/r2b"
    lrec "$LF/A" "$ASHA" "branch/r2a" --basis docs/architecture/y-design.md
    _nn="$(_n323)"
    if [ "$LRC" = 0 ]; then _op323=0; fi
    [ "$LRC" = 0 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^scope: branch/r2a$')" = 1 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] \
      && printf '%s\n' "$_nn" | grep -q '^basis: docs/architecture/y-design.md$' && printf '%s\n' "$_nn" | grep -q '^scope: branch/r2b$'
  }
  _f_r5() {   # a --go-by that reads 'promotion x' is only a field value: the note stays two records (one blank separator), not three pieces
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r5a" --go-by 'promotion x'; _x1="$LRC"; lrec "$LF/A" "$ASHA" "branch/r5b"; _x2="$LRC"
    _nn="$(_n323)"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ]; then _op323=0; fi
    [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^$')" = 1 ] \
      && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] && printf '%s\n' "$_nn" | grep -q '^go-by: promotion x \[self-asserted\]$'
  }
  # SWAS-1473: a design-gate record is keyed (scope, gate, role); role = design, or errata:<file> for an errata basis. R7 R8 R9 R10.
  _ERR="docs/architecture/x-errata.md"; _ERR2="docs/architecture/x-errata-2.md"; _DES="docs/architecture/x-design.md"
  _recby() {   # <note> <basis> -> the one record of the note whose basis line is that path, whole
    printf '%s\n' "$1" | awk -v RS= -v b="$2" 'index("\n" $0 "\n", "\nbasis: " b "\n") { print; exit }'
  }
  _f_r7() {   # a design GO then an errata GO on one sha, one scope: both kept, both on origin
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r7"; _x1="$LRC"
    lrec "$LF/A" "$ASHA" "branch/r7" --basis "$_ERR" --token "GO errata: branch/r7"; _x2="$LRC"
    _nn="$(_n323)"; _ro="$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$ASHA" 2>/dev/null)"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ]; then _op323=0; fi
    [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] \
      && [ "$(printf '%s\n' "$_nn" | grep -c "^basis: $_DES\$")" = 1 ] && [ "$(printf '%s\n' "$_nn" | grep -c "^basis: $_ERR\$")" = 1 ] \
      && [ "$_ro" = "$_nn" ]
  }
  _f_r8() {   # a second errata GO of the same file supersedes only the errata record; the design record is byte-identical
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r8"; _x1="$LRC"
    lrec "$LF/A" "$ASHA" "branch/r8" --basis "$_ERR" --token "GO errata: first"; _x2="$LRC"
    _d0="$(_recby "$(_n323)" "$_DES")"
    lrec "$LF/A" "$ASHA" "branch/r8" --basis "$_ERR" --token "GO errata: second"; _x3="$LRC"
    _nn="$(_n323)"; _d1="$(_recby "$_nn" "$_DES")"; _e1="$(_recby "$_nn" "$_ERR")"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$_x3" = 0 ]; then _op323=0; fi
    [ "$_x3" = 0 ] && [ -n "$_d0" ] && [ "$_d0" = "$_d1" ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] \
      && printf '%s\n' "$_e1" | grep -q '^approval-token: "GO errata: second"$'
  }
  _f_r9() {   # a second design GO supersedes only the design record; the errata record is byte-identical
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r9"; _x1="$LRC"
    lrec "$LF/A" "$ASHA" "branch/r9" --basis "$_ERR" --token "GO errata: first"; _x2="$LRC"
    _e0="$(_recby "$(_n323)" "$_ERR")"
    lrec "$LF/A" "$ASHA" "branch/r9" --token "GO design: second"; _x3="$LRC"
    _nn="$(_n323)"; _e1="$(_recby "$_nn" "$_ERR")"; _d1="$(_recby "$_nn" "$_DES")"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$_x3" = 0 ]; then _op323=0; fi
    [ "$_x3" = 0 ] && [ -n "$_e0" ] && [ "$_e0" = "$_e1" ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 2 ] \
      && printf '%s\n' "$_d1" | grep -q '^approval-token: "GO design: second"$'
  }
  _f_r10() {   # the role is per errata file: design + x-errata.md + x-errata-2.md (digit form) are three records
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r10"; _x1="$LRC"
    lrec "$LF/A" "$ASHA" "branch/r10" --basis "$_ERR" --token "GO errata: one"; _x2="$LRC"
    lrec "$LF/A" "$ASHA" "branch/r10" --basis "$_ERR2" --token "GO errata: two"; _x3="$LRC"
    _nn="$(_n323)"
    if [ "$_x1" = 0 ] && [ "$_x2" = 0 ] && [ "$_x3" = 0 ]; then _op323=0; fi
    [ "$_x3" = 0 ] && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 3 ] && [ -n "$(_recby "$_nn" "$_DES")" ] \
      && [ -n "$(_recby "$_nn" "$_ERR")" ] && [ -n "$(_recby "$_nn" "$_ERR2")" ]
  }
  _f_r11() {   # 64 records already on the sha: the 65th record refuses at the cap and the note still holds all 64
    mkledger "$1"; _i11=0
    while [ "$_i11" -lt 64 ]; do _i11=$((_i11 + 1)); lrec "$LF/A" "$ASHA" "branch/cap$_i11" --no-push; done
    lrec "$LF/A" "$ASHA" "branch/cap65" --no-push
    _nn="$(_n323)"
    if { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; } && _opok; then _op323=0; fi
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q 'capped at 64 records' && [ "$(printf '%s\n' "$_nn" | grep -c '^record: promotion')" = 64 ]
  }
  _f_r12() {   # a free-text value that ends in whitespace is refused, naming the field, and nothing is written
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r12" --token "GO "
    if { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; } && _opok; then _op323=0; fi
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q -e '--token ends in whitespace' && [ -z "$(_n323)" ]
  }
  _lracer323() {   # clone B records branch/r3racer on ASHA the moment A's ledger ref moves, once: the window between A's sync-in and A's push
    mkdir -p "$LF/hooks"
    { printf '#!/bin/sh\n[ "$1" = committed ] || exit 0\ngrep -q "refs/notes/%s" || exit 0\n' "$LR"
      printf '[ -e "%s/.raced" ] && exit 0\n: > "%s/.raced"\n' "$LF" "$LF"
      printf 'unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_EXEC_PATH GIT_COMMON_DIR\n'   # S8a: see lracer
      printf '( cd "%s/B" && PROMOTION_NOTES_REF=%s sh "%s" record --approved-sha %s \\\n' "$LF" "$LR" "$VERIFY" "$ASHA"
      printf '  --approved-by racer --gate design --rung integration --class control-plane \\\n'
      printf '  --scope branch/r3racer --token "GO: racer" --basis docs/architecture/x-design.md ) >/dev/null 2>&1\nexit 0\n'
    } > "$LF/hooks/reference-transaction"
    chmod +x "$LF/hooks/reference-transaction"; git -C "$LF/A" config core.hooksPath "$LF/hooks"
  }
  _f_r3() {   # a record that loses the push race re-reads the note after its next sync-in: origin ends with all three records
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/r3seed"; _lracer323; lrec "$LF/A" "$ASHA" "branch/r3a"
    _ro="$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$ASHA" 2>/dev/null)"
    if [ "$LRC" = 0 ]; then _op323=0; fi
    [ "$LRC" = 0 ] && [ "$(printf '%s\n' "$_ro" | sed -n 's/^scope: //p' | LC_ALL=C sort | tr '\n' ' ')" = 'branch/r3a branch/r3racer branch/r3seed ' ]
  }
  _f_l1() {   # a merge GO recorded on a design commit leaves that commit's design record in place
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/l1"; lrec "$LF/A" "$ASHA" "PR #5" --gate release-candidate --rung rc
    _nn="$(_n323)"
    if [ "$LRC" = 0 ]; then _op323=0; fi
    [ "$LRC" = 0 ] && printf '%s\n' "$_nn" | grep -q '^gate: design$' && printf '%s\n' "$_nn" | grep -q '^scope: branch/l1$' \
      && printf '%s\n' "$_nn" | grep -q '^gate: release-candidate$'
  }
  _f_s1a() {   # sync refuses a local-only note that holds two records
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/s1o"; lrec "$LF/B" "$BSHA" "branch/s1x" --no-push; lrec "$LF/B" "$BSHA" "branch/s1y" --no-push
    lsync "$LF/B"; _lpre="$(lrev "$LF/B")"
    if { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; } && _opok; then _op323=0; fi   # sync ran to its own verdict (refused, or published under a mutant)
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $BSHA" && printf '%s' "$LOUT" | grep -q "sync --discard-local $BSHA" \
      && printf '%s' "$LOUT" | grep -q 'holds more than one record' && ! printf '%s' "$LOUT" | grep -q "published $BSHA"
  }
  _f_s1b() {   # sync refuses a twin one side of which holds two records
    mkledger "$1"; lrec "$LF/A" "$ASHA" "branch/s1t1"; lrec "$LF/A" "$ASHA" "branch/s1t2"; lrec "$LF/B" "$ASHA" "branch/s1t1" --no-push --token "different token"   # different bytes: the same note in the same second would be the SAME ledger commit, a fast-forward
    lsync "$LF/B"
    if { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; } && _opok; then _op323=0; fi
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -q "REFUSED $ASHA" && printf '%s' "$LOUT" | grep -q "sync --discard-local $ASHA" \
      && printf '%s' "$LOUT" | grep -q 'holds more than one record'
  }
  # T1 / D1 repo: base B0 (tree t0), X1 (tree t1, the approved commit), Y (reverts to t0), Z (reapplies t1).
  _t323repo() {
    T3="$LROOT/$1"; mkdir -p "$T3"
    ( set -e; cd "$T3"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; git add f.txt; git commit -qm b0; git rev-parse HEAD > .B0
      printf 'b\n' >> f.txt; git add f.txt; git commit -qm x1; git rev-parse HEAD > .X1
      git revert --no-edit HEAD >/dev/null 2>&1; git rev-parse HEAD > .Y
      git cherry-pick "$(cat .X1)" >/dev/null 2>&1; git rev-parse HEAD > .Z )
    T3X="$(cat "$T3/.X1")"; T3Z="$(cat "$T3/.Z")"
    T3TREE="$(git -C "$T3" rev-parse "$T3X^{tree}")"
  }
  _t323rec() {   # <gate> <scope> -> a record with an approved-tree
    printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $T3X" "approved-tree: $T3TREE" "approved-by: o [self-asserted]" \
      "gate: $1" "rung: integration" "change-class: ordinary" "kit-row: (none)" "scope: $2" "approval-token: \"GO\"" "basis: b" "recorded-at: t"
  }
  _f_t1() {   # two records on one commit: a revert-and-reapply in the window cannot claim the commit a second time
    _t323repo "$1"; { _t323rec design branch/t1; printf '\n'; _t323rec release-candidate 'PR #1'; } > "$T3/.note"
    git -C "$T3" notes --ref=promotions add -f -F "$T3/.note" "$T3X"
    LOUT="$( cd "$T3" && $VSH "$VERIFY" trace --recent 4 --from "$T3Z" 2>&1 )" && LRC=0 || LRC=$?
    if { [ "$LRC" = 0 ] || [ "$LRC" = 1 ]; } && _opok; then _op323=0; fi   # trace walked the window to its own verdict
    [ "$LRC" != 0 ] && printf '%s' "$LOUT" | grep -q 'shared-tree with'
  }
  _f_d1() {   # a note whose first line is not a header binds nothing in trace
    _t323repo "$1"; { printf '%s\n' 'stray: not a header'; _t323rec release-candidate 'PR #1'; } > "$T3/.note"
    git -C "$T3" notes --ref=promotions add -f -F "$T3/.note" "$T3X"
    LOUT="$( cd "$T3" && $VSH "$VERIFY" trace --ref "$T3X" 2>&1 )" && LRC=0 || LRC=$?
    if { [ "$LRC" = 0 ] || [ "$LRC" = 1 ]; } && _opok; then _op323=0; fi
    [ "$LRC" = 1 ] && printf '%s' "$LOUT" | grep -q 'RECORDLESS MERGE'
  }
  _j323 R1 _f_r1 - "record scope A then scope B on one sha: both records kept, in order, and published"
  _j323 R1m _f_r1 's/^_pv_note_with() {$/_pv_note_with() { printf "%s\\n" "$nbody"; return 0/' "restoring the replace loses the first record"
  _j323 R2 _f_r2 - "a re-record of the same (scope, gate) supersedes that key once and leaves the other untouched"
  _j323 R2m _f_r2 's/\[ "\$(_pv_rec_field "\$_nw_rec" scope)" = "\$scope" \]/false/' "never dropping the same key leaves two copies"
  _j323 R3 _f_r3 - "a record that loses the push race keeps the racer's record (origin ends with all three)"
  _j323 R3m _f_r3 's/^    if git notes \(.*\) list "\$asha"\(.*\)$/    if [ "\$attempt" = 1 ] \&\& git notes \1 list "\$asha"\2/' "reading the note on the first attempt only erases the racer's record"
  _j323 R7 _f_r7 - "a design GO and an errata GO on one sha and scope: both records kept, both published"
  _j323 R7m _f_r7 's/^.*# MUT-PV-ROLEKEY$/       \&\& true; then/' "removing the role key lets the errata GO erase the design record"
  _j323 R8 _f_r8 - "a second errata GO supersedes only the errata record; the design record is untouched"
  _j323 R9 _f_r9 - "a second design GO supersedes only the design record; the errata record is untouched"
  _j323 R10 _f_r10 - "the role is per errata file (bare and digit forms): three records, none erased"
  _j323 R11 _f_r11 - "the 65th record on a sha refuses at the 64-record cap and the note keeps all 64"
  _j323 R11m _f_r11 's/if \[ \$((_nw_kept + 1)) -gt 64 \]; then/if false; then/' "dropping the refusal writes a 65th record (a defective note)"
  _j323 R12 _f_r12 - "a --token ending in whitespace is refused naming the field, and nothing is written"
  _j323 R12m _f_r12 's/^  for _p in "token=\$token" "basis=\$basis".*"gate=\$gate"; do$/  for _p in; do/' "dropping the refusal records a value the ledger will strip"
  _j323 R5 _f_r5 - "a --go-by of 'promotion x' stays a field value: two records, one separator"
  _j323 R5m _f_r5 '/function hdr/ s/(record|land)/[A-Za-z0-9_-]+/' "the generic header rule splits the record at the go-by line"
  _j323 L1 _f_l1 - "a merge GO on a design commit leaves its design record in place"
  _j323 L1m _f_l1 's/^_pv_note_with() {$/_pv_note_with() { printf "%s\\n" "$nbody"; return 0/' "restoring the replace erases the design record"
  _j323 S1a _f_s1a - "sync refuses a local-only note that holds two records, naming --discard-local"
  _j323 S1am _f_s1a 's/if _pv_sync_multi "\$_lo_body"; then _pv_sync_refuse_multi "\$1" "the local-only note"; return 0; fi/:/' "dropping the refusal publishes it"
  _j323 S1b _f_s1b - "sync refuses a twin one side of which holds two records"
  _j323 S1bm _f_s1b 's/if _pv_sync_multi "\$2" || _pv_sync_multi "\$3"; then/if false; then/' "dropping the refusal lets the first records decide"
  _j323 T1 _f_t1 - "a revert-and-reapply cannot claim an already-claimed commit a second time"
  _j323 T1m _f_t1 's/awk -v t="\$_tt" .\$1 == t {print \$2 " " \$3; exit}./awk -v t="$_tt" -v c=" $_tr_claimed " '"'"'$1 == t \&\& index(c, " " $2 "#" $3 " ") == 0 {print $2 " " $3; exit}'"'"'/;s/^    _tr_claimed="\$_tr_claimed \$_ta"$/    _tr_claimed="$_tr_claimed $_ta#$_tk"/' "a claim per (object, record) lets a revert-and-reapply take the second record"
  _j323 D1 _f_d1 - "a note with no header binds nothing in trace"
  _j323 D1m _f_d1 '/NR == 1/ s/bad = 1/bad = 0/; /if (hdr(/ s/bad = 1/bad = 0/' "without the first-line rule the stray-first note is traced"

  # =====================================================================================
  # SWAS-323 slice B: `land` writes a LAND record beside the GO record (one transaction, one push) and `trace` binds it. L2 L3 L5a L5b, the serial
  # precondition (SP) and the cap with the land record counted (CAP). The land cells' mutants are built over a layout-carrying COPY of the gate
  # (J323_COPY=1); the only mutant NOT built in-cell is the design's "write the land record in a second push" (it needs a structural change).
  # =====================================================================================
  J323_COPY=1
  _l323_land() {   # <name> -> one serial land on a fresh origin; _l_sq is a trunk squash commit carrying the approved tree
    mkorigin "$1"; rm -f "$LAND_MARK"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"
    _l_sq="$(git -C "$LOA" commit-tree "${LOSHA}^{tree}" -p "$LOSHA" -m squash 2>/dev/null)" || _l_sq=""
  }
  _l323_trace() {   # <commit> -> LRC, LOUT of `trace --ref`
    if LOUT="$( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" trace --ref "$1" 2>&1 )"; then LRC=0; else LRC=$?; fi
  }
  _l323_extra() {   # a trunk commit whose tree matches neither the approved tree nor any land record: the extra hunk
    ( cd "$LOA" && printf 'x\n' >> f.txt && git commit -qam extra ) >/dev/null 2>&1
    _l_x="$(git -C "$LOA" rev-parse HEAD)"
  }
  _f_l2() {   # the land record rides in the GO's own push, and trace binds the trunk squash through it
    _l323_land "$1"; _l323_trace "$_l_sq"
    if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$LRC" = 0 ]; then _op323=0; fi
    _on="$(git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$LOSHA" 2>/dev/null)"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(printf '%s\n' "$_on" | grep -c '^land: promotion LAND')" = 1 ] \
      && [ "$(printf '%s\n' "$_on" | grep -c '^record: promotion')" = 1 ] \
      && [ "$(git --git-dir="$LO/remote.git" rev-list --count "refs/notes/$LR2")" = 1 ] \
      && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q 'land: serial-.* (bound)'
  }
  _f_l3() {   # an extra hunk (a tree equal to neither landed-tree nor approved-tree) reds as recordless; the squash still binds
    _l323_land "$1"; _l323_extra
    _l323_trace "$_l_sq"; _l3a="$LRC"
    _l323_trace "$_l_x"; _l3b="$LRC"
    if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && { [ "$_l3b" = 0 ] || [ "$_l3b" = 1 ]; }; then _op323=0; fi
    [ "$_l3a" = 0 ] && [ "$_l3b" = 1 ] && printf '%s' "$LOUT" | grep -q 'RECORDLESS MERGE'
  }
  _f_l5a() {   # a re-record of the GO leaves the land record's go-record-sha256 dangling: the land record binds nothing
    _l323_land "$1"; _l323_trace "$_l_sq"; _l5pre="$LOUT"; _l5r0="$LRC"
    ( cd "$LOA" && PATH="$(lgh "$LOSHA" "solo maintainer"):$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" record --no-push \
        --approved-sha "$LOSHA" --approved-by "solo maintainer" --gate release-candidate --rung rc --class control-plane \
        --scope "PR #77" --go-by "the owner" --token "a different token" ) >/dev/null 2>&1 && _l5rc=0 || _l5rc=$?
    _l323_trace "$_l_sq"
    if [ "$_ldc" = 0 ] && [ "$_l5rc" = 0 ] && [ "$LRC" = 0 ]; then _op323=0; fi
    [ "$_l5r0" = 0 ] && printf '%s' "$_l5pre" | grep -q '(bound)' && ! printf '%s' "$LOUT" | grep -q '(bound)'
  }
  _f_l5b() {   # a land record whose landed-tree differs from its GO's approved-tree binds nothing: that tree reds as recordless
    _l323_land "$1"; _l323_extra
    _l5t="$(git -C "$LOA" rev-parse "${_l_x}^{tree}")"
    git -C "$LOA" notes --ref="$LR2" show "$LOSHA" | sed "s/^landed-tree: .*/landed-tree: $_l5t/" > "$LO/l5b.note"
    git -C "$LOA" notes --ref="$LR2" add -f -F "$LO/l5b.note" "$LOSHA" >/dev/null 2>&1
    _l323_trace "$_l_x"
    if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && { [ "$LRC" = 0 ] || [ "$LRC" = 1 ]; }; then _op323=0; fi
    [ "$LRC" = 1 ] && printf '%s' "$LOUT" | grep -q 'RECORDLESS MERGE'
  }
  _f_sp() {   # the serial precondition: origin's main is not an ancestor of the approved head, so nothing is recorded or merged
    mkorigin "$1"; rm -f "$LAND_MARK"
    ( cd "$LOA" && git checkout -q -b feat && printf 'f\n' > feat.txt && git add feat.txt && git commit -qm feat-head \
        && git checkout -q "$LOTRUNK" && printf 'n\n' > newer.txt && git add newer.txt && git commit -qm newer \
        && git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    _spx="$(git -C "$LOA" rev-parse feat)"
    lland "$LAND_STUB" "$_spx" control-plane "branch/$1"
    case "$_ld_out" in *'syntax error'*|*'not found'*) ;; *) if [ "$_ldc" = 0 ] || [ "$_ldc" = 1 ]; then _op323=0; fi ;; esac
    LOUT="$_ld_out"; LRC="$_ldc"
    [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_spx" \
      && printf '%s' "$_ld_out" | grep -q 'serial land needs an up-to-date head; the train computes prefixes'
  }
  _f_cap() {   # 63 records already on the sha: GO + land would make 65, so land refuses at the cap and merges nothing
    mkorigin "$1"; rm -f "$LAND_MARK"; _i63=0
    while [ "$_i63" -lt 63 ]; do
      _i63=$((_i63 + 1))
      ( cd "$LOA" && PATH="$(lgh "$LOSHA" "solo maintainer"):$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" record --no-push \
          --approved-sha "$LOSHA" --approved-by "solo maintainer" --gate release-candidate --rung rc --class control-plane \
          --scope "branch/cap$_i63" --token "GO" ) >/dev/null 2>&1 || true
    done
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"
    LOUT="$_ld_out"; LRC="$_ldc"
    case "$_ld_out" in *'syntax error'*|*'not found'*) ;; *) if [ "$_ldc" = 0 ] || [ "$_ldc" = 1 ] || [ "$_ldc" = 2 ]; then _op323=0; fi ;; esac
    [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -q 'capped at 64 records'
  }
  _j323 L2 _f_l2 - "land writes the land record in the GO's own push (one ledger commit) and trace binds the squash through it"
  _j323 L2m _f_l2 's/"landed-tree: \$_pl_lt" \\/"landed-tree: 0000000000000000000000000000000000000000" \\/' "a land record with a landed-tree that is not the approved tree is not bound by trace (the head is the base tip here, so base's tree is not a wrong tree)"
  _j323 L3 _f_l3 - "an extra hunk reds as recordless in trace while the real squash binds"
  _j323 L3m _f_l3 "s/'\$1 == t {print/'{print/" "matching a trunk commit without its tree binds the extra hunk"
  # L3m2, the design's ancestry mutant: a trunk commit is bound to any note whose approved commit is its ancestor. The extra commit in L3 is made on
  # the clone's branch, whose head is the approved commit, so it DOES descend from it and the mutant binds it (the tree test is what stops it).
  _j323 L3m2 _f_l3 's#^    _tak=.*$#    _tak=""; for _ao in $(printf %s "$_tr_map" | cut -d" " -f2); do if git merge-base --is-ancestor "$_ao" "$_tc" >/dev/null 2>\&1; then _tak="$_ao 1"; break; fi; done#' "binding a trunk commit by ancestry of the approved commit binds the extra hunk"
  _j323 L5a _f_l5a - "a re-recorded GO leaves the land record's hash dangling: it stops binding"
  _j323 L5am _f_l5a 's/if \[ "\$_lg_s" = "\$_lg_h" \] &&/if true \&\&/' "accepting a land record without the hash check binds a dangling one"
  _j323 L5b _f_l5b - "a land record whose landed-tree differs from its GO's approved-tree binds nothing"
  _j323 L5bm _f_l5b 's/ && \[ "\$(_pv_rec_field "\$_lg_r" approved-tree)" = "\$_lg_t" \]; then printf/; then printf/' "dropping the tree equality binds the lane-asserted tree"
  _j323 SP _f_sp - "land refuses a head that origin's main is not an ancestor of, before anything is recorded"
  _j323 SPm _f_sp 's/if \[ -z "\$_land_base" \] || \[ "\$_land_brc" -ne 0 \]; then/if false; then/' "dropping the refusal lands a stale head"
  _j323 CAP _f_cap - "the land record counts toward the 64-record cap: 63 records + GO + land refuses"
  _j323 CAPm _f_cap 's/^  if \[ -n "\${lbody:-}" \]; then _nw_kept=\$((_nw_kept + 1)); fi$/  :/' "not counting the land record writes a 65th record"

  # =====================================================================================
  # SWAS-1042: after a land whose merged diff touches .claude/hooks or hooks/pre-push, land's LAST line is a `hooks:` line: the lag line preflight's --hooks-lag-only reports for the
  # checkout land ran in (judged against origin's tip AFTER the land), else a generic line that claims nothing about the checkout. After any other land the last line is today's.
  # Fixture: a clone on main holding .claude/hooks, hooks/pre-push and a copy of scripts/preflight.sh, pushed as origin's main; feat = the approved head (one commit on the base, or on an
  # earlier guard commit already on origin); the merge stub fetches feat into the bare origin from inside it, the way a forge merge does, so it never touches the checkout's refs; only land's own post-merge --refmap= fetch can then reach the checkout's tracking ref, which the cell checks.
  # =====================================================================================
  _hl_fx() {   # <name> <guard|earlier|nopf> [onfeat] -> mkorigin + the fixture above; LOSHA = feat, LOHLB = the base, LOHLMERGE = the merge stub
    mkorigin "$1"; rm -f "$LAND_MARK"
    ( set -e; cd "$LOA"
      git branch -M main
      mkdir -p .claude/hooks scripts hooks; printf 'g0\n' > .claude/hooks/g; printf 'p0\n' > hooks/pre-push
      if [ "$2" != nopf ]; then cp "$KITROOT/scripts/preflight.sh" scripts/preflight.sh; fi
      git add -A; git commit -qm guard-base; git push -q origin HEAD:refs/heads/main; git fetch -q origin
      git checkout -q -b feat
      if [ "$2" = earlier ]; then
        printf 'g1\n' > .claude/hooks/g; git commit -qam earlier-guard; git push -q "$LO/remote.git" HEAD:refs/heads/main
        printf 'x\n' >> f.txt; git commit -qam feat-head
      else
        printf 'g1\n' > .claude/hooks/g; git commit -qam feat-guard
      fi
      if [ "${3:-}" != onfeat ]; then git checkout -q main; fi ) >/dev/null 2>&1
    LOSHA="$(git -C "$LOA" rev-parse feat)"; LOHLB="$(git -C "$LOA" rev-parse main)"; LOHLMERGE="$LO/merge-stub"
    printf '#!/bin/sh\ntouch %s\ngit --git-dir=%s fetch -q %s +refs/heads/feat:refs/heads/main\n' "'$LAND_MARK'" "'$LO/remote.git'" "'$LOA'" > "$LOHLMERGE"; chmod +x "$LOHLMERGE"
  }
  _hl_last() { printf '%s\n' "$_ld_out" | tail -n 1; }
  _hl_ran() { if { [ "$_ldc" = 0 ] || [ "$_ldc" = 3 ]; } && [ -f "$LAND_MARK" ]; then _op323=0; fi; LOUT="$_ld_out"; LRC="$_ldc"; }
  _hl_gen_ok() {   # the last line is land's generic hooks line, naming the 12-character tip prefixes
    case "$(_hl_last)" in
      "  warn hooks: origin/main moved from $(printf '%.12s' "$LOHLB") to $(printf '%.12s' "$LOSHA"), and the change touches .claude/hooks or hooks/pre-push; "*) return 0 ;;
    esac
    return 1
  }
  _f_hlwarn() {   # L1: a guard-changing land from a checkout of main: the lag line, relative to origin's tip after the land; the tracking ref does not move
    _hl_fx "$1" guard; _hl_t0="$(git -C "$LOA" rev-parse refs/remotes/origin/main)"
    lland "$LOHLMERGE" "$LOSHA" control-plane "branch/$1"; _hl_ran
    _hl_t1="$(git -C "$LOA" rev-parse refs/remotes/origin/main)"
    _hl_want="  warn hooks: the live guard lags origin/main by 1 commit(s) that touch .claude/hooks or hooks/pre-push (relative to origin's tip after this land). Fix: git pull --ff-only in $(cd "$LOA" && pwd -P) (a control-plane update: who may run it, and how under the sandbox, is in docs/operations/runtime-guards.md)"
    if [ "$_hl_t0" = "$_hl_t1" ] && [ "$(_hl_last)" = "$_hl_want" ]; then return 0; fi
    # failure only: name which half failed (the runner prints LOUT after "cell failed rc=... out=")
    LOUT="$(printf '%s\ndiag: t0=[%s] t1=[%s] git=[%s]\ndiag: last=[%s]\ndiag: want=[%s]' "$LOUT" "$_hl_t0" "$_hl_t1" "$(git --version 2>&1)" "$(_hl_last)" "$_hl_want")"
    return 1
  }
  _f_hlnone() {   # L2: the checkout already lags by an EARLIER guard commit; this merge touches neither path: no hooks line
    _hl_fx "$1" earlier
    lland "$LOHLMERGE" "$LOSHA" control-plane "branch/$1"; _hl_ran
    [ "$_ldc" = 0 ] && ! printf '%s' "$_ld_out" | grep -q 'warn hooks:'
  }
  _f_hlunmoved() {   # L3: origin has not moved: no hooks line
    _hl_fx "$1" guard
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"; _hl_ran
    [ "$_ldc" = 0 ] && printf '%s' "$_ld_out" | grep -q 'has not moved yet' && ! printf '%s' "$_ld_out" | grep -q 'warn hooks:'
  }
  _f_hlgen() {   # L4: land from a clone on a slice branch (the mode is silent there): the generic line
    _hl_fx "$1" guard onfeat
    lland "$LOHLMERGE" "$LOSHA" control-plane "branch/$1"; _hl_ran
    [ "$_ldc" = 0 ] && _hl_gen_ok
  }
  _f_hlnopf() {   # L5: no scripts/preflight.sh in the checkout: the generic line, no stderr about the missing script, exit unchanged
    # P4a-2: land reads preflight.sh from the KIT copy (KIT_ROOT = the parent of the running script's directory), so the cell removes it there: it runs a COPY of the kit without it.
    _hl_fx "$1" nopf; _h5="$LROOT/hl5-$1"; rm -rf "$_h5"
    case "$VERIFY" in
      "$LROOT"/m323-*) cp -R "${VERIFY%/scripts/promotion-verify.sh}" "$_h5" ;;
      *) _jx="$(fx_facts "$FX_OWN")"; tr_copy "$_h5" "${_jx%% *}" "${_jx##* }" "$(printf '%s' "$_jx" | cut -d' ' -f2)" ;;
    esac
    rm -f "$_h5/scripts/preflight.sh"
    if [ -f "$_h5/scripts/preflight.sh" ]; then echo "FAIL: $1: the kit copy still holds scripts/preflight.sh"; st=1; return 1; fi
    _hl_v0="$VERIFY"; VERIFY="$_h5/scripts/promotion-verify.sh"
    lland "$LOHLMERGE" "$LOSHA" control-plane "branch/$1"; _hl_ran
    VERIFY="$_hl_v0"
    [ "$_ldc" = 0 ] && _hl_gen_ok && ! printf '%s' "$_ld_out" | grep -q 'preflight.sh'
  }
  _f_hlnonhex() {   # L6: _land_ntip forced to a branch name that is a valid revision at a guard-changing commit: no hooks line (the hex test refuses it)
    _hl_fx "$1" guard; _h6="$LROOT/hl6-$1"; rm -rf "$_h6"
    case "$VERIFY" in
      "$LROOT"/m323-*) cp -R "${VERIFY%/scripts/promotion-verify.sh}" "$_h6" ;;
      *) _jx="$(fx_facts "$FX_OWN")"; tr_copy "$_h6" "${_jx%% *}" "${_jx##* }" "$(printf '%s' "$_jx" | cut -d' ' -f2)" ;;
    esac
    cp "$_h6/scripts/promotion-verify.sh" "$_h6/pre.sh"
    sed 's/^  _land_ntip="\$(pv_remote_ref_sha "\$_land_bref" || true)"$/  _land_ntip=feat/' "$_h6/pre.sh" > "$_h6/scripts/promotion-verify.sh"
    if cmp -s "$_h6/pre.sh" "$_h6/scripts/promotion-verify.sh"; then echo "FAIL: $1: the fixture edit forcing _land_ntip changed nothing"; st=1; return 1; fi
    _hl_v0="$VERIFY"; VERIFY="$_h6/scripts/promotion-verify.sh"
    lland "$LOHLMERGE" "$LOSHA" control-plane "branch/$1"; _hl_ran
    VERIFY="$_hl_v0"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && ! printf '%s' "$_ld_out" | grep -q 'warn hooks:'
  }
  _j323 land-hookslag-warn _f_hlwarn - "a guard-changing land from a checkout of main ends with the lag line (basis: origin's tip after this land) and leaves the tracking ref where it was"
  _j323 land-hookslag-warn-mhl _f_hlwarn '/MUT-LANDHL/s/sh "\$KIT_ROOT\/scripts\/preflight\.sh"/true/' "MUT-LANDHL: dropping land's preflight call prints the generic line instead of the lag line"
  _j323 land-hookslag-warn-magainst _f_hlwarn '/MUT-LANDAGAINST/s/ --against "\$_land_ntip"//' "MUT-LANDAGAINST: without --against the stale tracking ref reads equal, so the generic line prints instead of the lag line"
  _j323 land-hookslag-none _f_hlnone - "a land whose merge touches neither guard path prints no hooks line, although the checkout already lags from an earlier land"
  _j323 land-hookslag-none-mdiff _f_hlnone '/# MUT-LANDDIFF$/s/^.*$/    _land_hrc=1/' "MUT-LANDDIFF: forcing the diff gate open prints the earlier lag"
  _j323 land-hookslag-unmoved _f_hlunmoved - "origin has not moved: no hooks line"
  _j323 land-hookslag-generic _f_hlgen - "land from a clone on a slice branch ends with the generic hooks line naming both 12-character tip prefixes"
  _j323 land-hookslag-generic-mgen _f_hlgen '/# MUT-LANDGEN$/s/^.*$/      else :; fi/' "MUT-LANDGEN: dropping the generic line leaves land's last line the board tail"
  _j323 land-hookslag-no-preflight _f_hlnopf - "no scripts/preflight.sh: the generic line, no stderr naming the script, exit unchanged"
  _j323 land-hookslag-no-preflight-mfile _f_hlnopf '/MUT-LANDFILE/s/\[ -f "\$KIT_ROOT\/scripts\/preflight\.sh" \]/true/' "MUT-LANDFILE: dropping the file test makes sh report the missing script on stderr"
  _j323 land-hookslag-nonhex _f_hlnonhex - "a non-hex tip that is a valid revision (a branch name) prints no hooks line: the hex test refuses it"
  # MUT-LANDHEX (dropping the hooks line's hex test at promotion-verify.sh's "# MUT-LANDHEX" line) is equivalent since SWAS-1217 and is NOT built:
  # step 5b now refuses a non-hex _land_ntip with its own hex test before _land_hl is set (the "# MUT-1217-FH" line), so the hooks line's hex test
  # is a second layer on the same value and dropping it alone changes no verdict; land-hookslag-nonhex (the cell above) still pins the outcome.

  # =====================================================================================
  # SWAS-1031 (PR B): a behind head's refusal names the clone catch-up route (SWAS-1250 retired --update-behind and rc 6), and a MERGE head must be a plain update
  # from main (the belt: B1 two parents, B2 the second parent is an ancestor of origin's tip, B3 the tree is merge-tree's). Cells L1031-*; the
  # belt cells run one serial land of an H' built in a fixture origin: a base merge (ok), an evil merge, an octopus, a foreign second parent, a
  # plain commit (na), a main move of code plus CHANGELOG.md (code), and a clean merge where main and the PR changed CHANGELOG.md apart (overlap).
  # =====================================================================================
  _l1_cl() {   # <line> <text> -> $LOA/CHANGELOG.md of 20 lines (l1..l20) with line <line> replaced by <text> (line 0 replaces none)
    awk -v n="$1" -v t="$2" 'BEGIN { for (i = 1; i <= 20; i++) print (i == n ? t : "l" i) }' > "$LOA/CHANGELOG.md"
  }
  _l1031_fx() {   # <name> <kind> -> a fresh origin whose main moved to M; feat = P off the base; _l1_h = the head to land, by <kind>
    if [ "${_l1_dial:-0}" = 1 ]; then _dial_on "$1"; else mkorigin "$1"; fi   # SWAS-1151: _l1_dial=1 puts LAND_BEHIND=disjoint on origin's main first (L1151-BOVL-PIN); unset in every other cell
    rm -f "$LAND_MARK" "$D/gh-upd.args"; _l1k="$2"
    ( set -e; cd "$LOA"
      _l1_cl 0 x; git add CHANGELOG.md; git commit -qm cl; git push -q origin HEAD:refs/heads/main; git branch base
      git checkout -q -b feat; _l1_cl 1 p1; printf 'f\n' > feat.txt; git add CHANGELOG.md feat.txt; git commit -qm feat-head
      git checkout -q "$LOTRUNK"
      case "$_l1k" in
        code) _l1_cl 20 m20; printf 'echo m\n' > tool.sh; git add CHANGELOG.md tool.sh ;;
        overlap) _l1_cl 20 m20; git add CHANGELOG.md ;;
        conflict) _l1_cl 1 m1; git add CHANGELOG.md ;;
        *) mkdir -p docs; printf 'x\n' > docs/x.md; git add docs/x.md ;;
      esac
      git commit -qm main-move; git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    ( set -e; cd "$LOA"; git checkout -q feat; _l1m="$(git rev-parse "$LOTRUNK")"
      case "$_l1k" in
        evil) git merge -q --no-ff --no-commit "$_l1m"; printf 'evil\n' > evil.txt; git add evil.txt; git commit -qm evil ;;
        octo) _l1t="$(git merge-tree --write-tree "$_l1m" feat | head -n 1)"   # a B1-only octopus: the tree IS merge-tree's two-parent result, so only B1 can refuse it
              _l1o="$(git commit-tree "$_l1t" -p feat -p "$_l1m" -p base -m octo)"; git reset -q --hard "$_l1o" ;;
        conflict) _l1t="$(git merge-tree --write-tree "$_l1m" "$(git rev-parse feat)" | head -n 1)"   # the conflicted merge's own tree (merge-tree exits 1), committed as the head; feat as its full sha so the markers carry the labels the belt's own call would
                  _l1o="$(git commit-tree "$_l1t" -p feat -p "$_l1m" -m conflict)"; git reset -q --hard "$_l1o" ;;
        foreign) git merge -q --no-ff -m upd "$_l1m"; git checkout -q -b other base; printf 'o\n' > other.txt; git add other.txt; git commit -qm other
                 git checkout -q feat; git merge -q --no-ff -m foreign other ;;
        unrelated) git checkout -q --orphan unrel; git rm -rfq .; printf 'u\n' > u.txt; git add u.txt; git commit -qm unrelated-base   # a parentless base that becomes origin's tip, merged into feat as _rv_fx does
                   git push -q -f origin HEAD:refs/heads/main; git checkout -q feat; git merge -q --no-ff --allow-unrelated-histories -m upd unrel ;;
        na) git checkout -q -b feat2 "$_l1m"; printf 'f\n' > feat.txt; git add feat.txt; git commit -qm plain-on-main ;;
        *) git merge -q --no-ff -m upd "$_l1m" ;;
      esac ) >/dev/null 2>&1
    _l1_h="$(git -C "$LOA" rev-parse HEAD)"
  }
  _l1_behind() {   # <name> -> a head (feat) that origin's main is NOT an ancestor of (the _f_sp shape); _l1_h = that head
    mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-upd.args"
    ( cd "$LOA" && git checkout -q -b feat && printf 'f\n' > feat.txt && git add feat.txt && git commit -qm feat-head \
        && git checkout -q "$LOTRUNK" && printf 'n\n' > newer.txt && git add newer.txt && git commit -qm newer \
        && git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    _l1_h="$(git -C "$LOA" rev-parse feat)"
  }
  _l1_ran() {   # the land ran to its own verdict (no crash, no missing file): only the property may differ under a mutant
    LOUT="$_ld_out"; LRC="$_ldc"
    if ! printf '%s' "$_ld_out" | grep -qE 'syntax error|not found'; then _op323=0; fi
  }
  _l1_landed() { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ ! -f "$D/gh-upd.args" ]; }
  _l1_refused() {   # the belt refused: rc 1, nothing merged, no note on origin, the belt's own sentence
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'the head is a merge that is not a plain update from main'
  }
  _l1_belt() {   # <name> <kind> -> one land of the H' the fixture built for <kind>
    _l1031_fx "$1" "$2"; lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1"; _l1_ran
  }
  _l1250_route() {   # SWAS-1250: the output carries the one catch-up route (the fragment every cure sentence uses), the branch name left open
    printf '%s' "$_ld_out" | grep -qF "catch up in your clone: fetch, merge origin's " \
      && printf '%s' "$_ld_out" | grep -qF " into the PR branch, add one commit on top whose message ends with the head's Kit-* trailer block, run the fast gates, push once; wait for CI on the new head, then land again; land binds the approval to the exact head, so the new head needs a fresh approval"
  }
  _l1250_noflag() { ! printf '%s' "$_ld_out" | grep -qF -e '--update-behind'; }   # SWAS-1250: a cure sentence never names the retired flag
  _f_l1031_word() {   # a behind head, no flag: refused as today (first line byte-identical), nothing recorded, and the cure sentence names the clone route, not the flag
    _l1_behind "$1"; lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1"; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: serial land needs an up-to-date head; the train computes prefixes.' \
      && _l1250_route && _l1250_noflag \
      && printf '%s' "$_ld_out" | grep -qF 'wait for CI on the new head' \
      && ! printf '%s' "$_ld_out" | grep -qF 'update the branch, re-review, and record and land again'
  }
  _f_l1250_retired() {   # --update-behind on a behind head: retired (SWAS-1250): rc 1, the retired line, the route, no forge update call, nothing recorded or merged
    _l1_behind "$1"; lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1" --update-behind; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" && [ ! -f "$D/gh-upd.args" ] \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: --update-behind is retired (SWAS-1250)' \
      && printf '%s' "$_ld_out" | grep -qF 'Nothing was recorded or merged.' \
      && _l1250_route
  }
  _f_l1031_uptodate() {   # --update-behind on an up-to-date head: lands as today, and the forge update is never called
    mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-upd.args"; _l1_h="$LOSHA"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1" --update-behind; _l1_ran
    _l1_landed
  }
  _f_l1031_b_ok() { _l1_belt "$1" ok; _l1_landed; }   # a qualifying base merge (B1-B3 pass): lands
  _f_l1031_b_evil() { _l1_belt "$1" evil; _l1_refused && _l1250_route && _l1250_noflag; }   # B3: the merge's tree is not merge-tree's; SWAS-1250 (L1250-WORDS): the belt's cure names the clone route, never the retired flag
  _f_l1031_b_octo() { _l1_belt "$1" octo; _l1_refused && printf '%s' "$_ld_out" | grep -qF 'B1: it has 3 parents'; }   # B1 alone: three parents, merge-tree's own tree
  _f_l1031_b_conflict() { _l1_belt "$1" conflict; _l1_refused && printf '%s' "$_ld_out" | grep -qF 'the update conflicts (merge-tree exit 1)'; }   # B3: a conflicted merge's tree is not a plain update
  _f_l1031_b_oldgit() {   # B3: a git whose merge-tree --write-tree fails (exit 129, as git before 2.38 does) is refused, never read as "no tree"
    _l1031_fx "$1" ok; _og_real="$(command -v git)"; _og="$D/oldgit-$1"; mkdir -p "$_og"
    printf '#!/bin/sh\ncase "$*" in\n  *merge-tree*--write-tree*) echo "git: merge-tree: unknown option" >&2; exit 129 ;;\nesac\nexec "%s" "$@"\n' "$_og_real" > "$_og/git"
    chmod +x "$_og/git"; _og_path="$PATH"; PATH="$_og:$PATH"
    lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1"; PATH="$_og_path"; _l1_ran
    _l1_refused && printf '%s' "$_ld_out" | grep -qF 'could not run (needs git 2.38 or later)'
  }
  _f_l1031_b_foreign() { _l1_belt "$1" foreign; _l1_refused; }   # B2: the second parent is not an ancestor of origin's tip
  _f_l1031_b_unrelated() { _l1_belt "$1" unrelated; _l1_landed; }   # a clean merge of an unrelated (parentless) base that is origin's tip: B3 runs merge-tree with --allow-unrelated-histories, so it lands
  _f_l1031_b_na() { _l1_belt "$1" na; _l1_landed; }   # a head that is not a merge is not judged by the belt
  _f_l1031_b_code() { _l1_belt "$1" code; _l1_landed; }   # main's move is code plus CHANGELOG.md: the belt runs no classify, so it passes
  _f_l1031_b_overlap() { _l1_belt "$1" overlap; _l1_landed; }   # main and the PR changed CHANGELOG.md in different hunks: a clean merge, the belt passes
  _j323 L1031-WORD _f_l1031_word - "a behind head without the flag is refused with the clone catch-up route (no --update-behind in the sentence; wait for CI; land binds the approval to the exact head, so the new head needs a fresh approval), nothing recorded"
  _j323 L1250-RETIRED _f_l1250_retired - "--update-behind on a behind head is retired: rc 1, the retired line and the clone catch-up route, no forge update call, nothing recorded or merged"
  _j323 L1031-UPTODATE _f_l1031_uptodate - "--update-behind on an up-to-date head lands as today and never calls the forge update"
  _j323 L1031-B-OK _f_l1031_b_ok - "a head that is a plain base merge (two parents, main's tip as the second, merge-tree's tree) lands"
  _j323 L1031-B-EVIL _f_l1031_b_evil - "a merge whose tree is not merge-tree's (an evil merge) is refused by the belt"
  _j323 L1031-B-OCTO _f_l1031_b_octo - "an octopus merge head whose tree is merge-tree's two-parent result is refused by B1 alone"
  _j323 L1031-B-CONFLICT _f_l1031_b_conflict - "a head that commits a conflicted merge's tree (merge-tree exit 1) is refused by the belt, naming the conflict"
  _j323 L1031-B-OLDGIT _f_l1031_b_oldgit - "a git that cannot run merge-tree --write-tree (exit 129) is refused by the belt, naming the git 2.38 need"
  _j323 L1031-B-FOREIGN _f_l1031_b_foreign - "a merge whose second parent is not an ancestor of origin's tip is refused by the belt"
  _j323 L1031-B-UNRELATED _f_l1031_b_unrelated - "a head that is a clean merge of an unrelated (parentless) base that is origin's tip lands (the review-mode fixture shape)"
  _j323 L1031-B-NA _f_l1031_b_na - "a head that is not a merge lands as today (the belt does not judge it)"
  _j323 L1031-B-CODE _f_l1031_b_code - "a base merge whose main move is code plus CHANGELOG.md passes the belt and lands (the belt runs no classify)"
  _j323 L1031-B-OVERLAP _f_l1031_b_overlap - "a clean base merge where main and the PR changed CHANGELOG.md in different hunks passes the belt and lands"
  # The five PR B mutants, each a sed over a layout-carrying COPY of the gate (J323_COPY=1), on a line tagged MUT-1031-* in pv_land_belt
  # (M-EXPECT went with the forge update call, SWAS-1250). M-BELT-B1 is a single leg: the octopus fixture's tree is merge-tree's own two-parent result, so B3 passes it and
  # only B1 can refuse it. Its B3 test being on is what proves B1 stands alone. Then the two SWAS-1250 mutants, on lines tagged MUT-1250-* in step 0f.
  _j323 M1250-RETIRED _f_l1250_retired '/MUT-1250-RETIRED$/ s/return 1/return 0/' "the retired --update-behind refusal returning rc 0 instead of 1 would read as a landed or accepted flag"
  _j323 M1250-WORD _f_l1031_word '/MUT-1250-WORD$/ s/first, then catch up in your clone:/first, then land ... --update-behind:/' "putting land ... --update-behind back into the step 0f cure sentence names the retired flag instead of the clone route"
  _j323 M-BELT-B1 _f_l1031_b_octo '/MUT-1031-BELT-B1/ s/ && \[ "\$_pb_n" -ne 2 \]/ \&\& false/' "the two-parent test off lets an octopus merge land (its tree is merge-tree's, so B3 passes it)"
  _j323 M-BELT-B2 _f_l1031_b_foreign '/MUT-1031-BELT-B2/ s/ && ! git .*; then/ \&\& false; then/' "the second-parent ancestry test off lets a merge of a foreign second parent land"
  _j323 M-BELT-B3 _f_l1031_b_evil '/MUT-1031-BELT-B3/ s/ && {.*; }; then/ \&\& false; then/' "the merge-tree compare off lets an evil merge land"
  _j323 M-BELTB4 _f_l1031_b_overlap '/MUT-1031-BELTB4/ s#^.*$#  _pb_mb="$(git -C "$ROOT" merge-base "$_pb_p1" "$_pb_p2")"; for _b4 in $(git -C "$ROOT" diff --name-only "$_pb_mb" "$_pb_p2"); do if git -C "$ROOT" diff --name-only "$_pb_mb" "$_pb_p1" | grep -qx "$_b4"; then _pb_why="B4: $_b4 changed on both sides"; fi; done#' "adding a per-path main-bytes-only test to the belt refuses a clean overlapping base merge"
  _j323 M-BELTLANE _f_l1031_b_code '/MUT-1031-BELTLANE/ s#^.*$#  _pb_mb="$(git -C "$ROOT" merge-base "$_pb_p1" "$_pb_p2")"; for _bl in $(git -C "$ROOT" diff --name-only "$_pb_mb" "$_pb_p2"); do if [ "${_bl%.md}" = "$_bl" ]; then _pb_why="LANE: main moved $_bl, not docs-only"; fi; done#' "adding a docs-only classify test to the belt refuses a base merge whose main move is code"
  J323_COPY=0

  # =====================================================================================
  # SWAS-1153 (plan: docs/plans/2026-11-29-swas-1153-merge-cmd-binding-plan.md, task 2): a caller's --merge-cmd to land must be one pinned,
  # immediate merge of --ref in this repo. Red-first cells for the route, pin and shape checks. Every command goes through lland with
  # LLAND_RAW=1, so land receives it exactly as written, and the lgh shim records any merge argv in $D/gh-merge.args ("args file empty"
  # means that file is absent or empty). The text @H@ in a command stands for the fixture's head, filled in after mkorigin.
  # =====================================================================================
  J323_COPY=1
  _mc_ran() {   # <label> <merge-cmd> -> one land of exactly that command through the gate under test; sets _ldc, _ld_out, LOUT, LRC
    mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-merge.args"
    _mc_cmd="$(printf '%s' "$2" | LC_ALL=C sed "s|@H@|$LOSHA|g; s|@B@|$D/mcbin|g")"
    LLAND_RAW=1; lland "$_mc_cmd" "$LOSHA" control-plane "branch/$1"; LLAND_RAW=""
    _l1_ran
  }
  _mc_refused() {   # <cause> -> rc 1, no merge marker, no merge argv recorded, and the cell's OWN cause clause in the output
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && [ ! -s "$D/gh-merge.args" ] \
      && printf '%s' "$_ld_out" | grep -qF -e "$1"
  }
  _mc_one() {   # <label> <merge-cmd> <cause> -> one land of that command, refused with that cause
    _mc_ran "$1" "$2"; _mc_refused "$3"
  }
  _f_mcmd_otherpr1() {   # a pinned merge of ANOTHER pull request: refused, the GO note is recorded, nothing merged; also with tabs between the words
    _mc_bad=0
    _mc_one "$1-a" 'gh pr merge 78 --squash --match-head-commit @H@' 'LAND REFUSED: --merge-cmd merges 78, not --ref 77.' \
      && printf '%s' "$_ld_out" | grep -qF -e 'The GO note IS recorded' || _mc_bad=1
    _mc_t="$(printf '\t')"
    _mc_one "$1-b" "gh${_mc_t}pr${_mc_t}merge${_mc_t}78${_mc_t}--squash --match-head-commit @H@" 'LAND REFUSED: --merge-cmd merges 78, not --ref 77.' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_otherpr2() {   # PIN: a second positional after the right operand reaches the forge stub exactly as written, once
    _mc_ran "$1" 'gh pr merge 77 78 --squash --match-head-commit @H@'
    [ -f "$D/gh-merge.args" ] && [ "$(wc -l < "$D/gh-merge.args" | tr -d ' ')" = 1 ] \
      && grep -qxF -e "pr merge 77 78 --squash --match-head-commit $LOSHA" "$D/gh-merge.args"
  }
  _f_mcmd_nopin() {   # no --match-head-commit pin: refused, naming the approved sha
    _mc_one "$1" 'gh pr merge 77 --squash' 'must pin --match-head-commit' \
      && printf '%s' "$_ld_out" | grep -qF -e "($LOSHA)"
  }
  _f_mcmd_shape() {   # a '#' hides the pin from the shell: refused by the shape check (the vet does not see it)
    _mc_one "$1" 'gh pr merge 77 --squash # --match-head-commit @H@' "carries a '#'"
  }
  _f_mcmd_repo() {   # seven spellings that point the merge at another repo, each refused with its own line
    _mc_bad=0
    _mc_one "$1-a" 'gh -R o/r pr merge 77 --squash --match-head-commit @H@' 'redirects the repo (-R)' || _mc_bad=1
    _mc_one "$1-b" 'gh pr merge 77 --repo o/r --squash --match-head-commit @H@' 'redirects the repo (--repo)' || _mc_bad=1
    _mc_one "$1-c" 'gh pr merge 77 --repo=o/r --squash --match-head-commit @H@' 'redirects the repo (--repo=o/r)' || _mc_bad=1
    _mc_one "$1-d" 'GH_REPO=o/r gh pr merge 77 --squash --match-head-commit @H@' 'sets the environment (GH_REPO=o/r)' || _mc_bad=1
    _mc_one "$1-e" 'gh pr merge 77 -Ro/r --squash --match-head-commit @H@' 'redirects the repo (-Ro/r)' || _mc_bad=1
    _mc_one "$1-f" 'gh pr merge 77 -R=o/r --squash --match-head-commit @H@' 'redirects the repo (-R=o/r)' || _mc_bad=1
    _mc_one "$1-g" 'gh pr merge 77 -sR o/r --squash --match-head-commit @H@' 'redirects the repo (-sR)' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_auto() {   # an auto-merge fires outside the lease: refused in both spellings
    _mc_bad=0
    _mc_one "$1-a" 'gh pr merge 77 --auto --squash --match-head-commit @H@' 'asks for an auto-merge (--auto), which fires outside the lease' || _mc_bad=1
    _mc_one "$1-b" 'gh pr merge 77 --auto=true --squash --match-head-commit @H@' 'asks for an auto-merge (--auto), which fires outside the lease' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_nooperand() {   # no PR operand (gh would merge the current branch's PR): its own line, never the wrong-operand line
    _mc_one "$1" 'gh pr merge --squash --match-head-commit @H@' "names no pull request (it would merge the current branch's)" \
      && ! printf '%s' "$_ld_out" | grep -qF -e 'not --ref'
  }
  _f_mcmd_lead() {   # a token before gh (env, command) can change what runs: refused naming it
    _mc_bad=0
    _mc_one "$1-a" 'env gh pr merge 77 --squash --match-head-commit @H@' 'runs env before gh' || _mc_bad=1
    _mc_one "$1-b" 'command gh pr merge 77 --squash --match-head-commit @H@' 'runs command before gh' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_gap() {   # pr and merge NOT adjacent: not one gh pr merge, so the gh-only rule refuses it (it names gh, so the operand is never trusted)
    _mc_one "$1" 'gh pr --squash merge 78 --match-head-commit @H@' 'names gh but is not one gh pr merge'
  }
  _f_mcmd_ok() {   # PIN: the right operand with the pin goes through: the argv reaches the forge stub once, and no --merge-cmd refusal is printed; also with double spaces (the shell's eval makes the argv single-spaced)
    _mc_bad=0
    _mc_ran "$1-a" 'gh pr merge 77 --squash --match-head-commit @H@'
    { [ -f "$D/gh-merge.args" ] && [ "$(wc -l < "$D/gh-merge.args" | tr -d ' ')" = 1 ] \
      && grep -qxF -e "pr merge 77 --squash --match-head-commit $LOSHA" "$D/gh-merge.args" \
      && ! printf '%s' "$_ld_out" | grep -qF -e 'REFUSED: --merge-cmd'; } || _mc_bad=1
    _mc_ran "$1-b" 'gh  pr  merge  77  --squash --match-head-commit @H@'
    { [ -f "$D/gh-merge.args" ] && [ "$(wc -l < "$D/gh-merge.args" | tr -d ' ')" = 1 ] \
      && grep -qxF -e "pr merge 77 --squash --match-head-commit $LOSHA" "$D/gh-merge.args" \
      && ! printf '%s' "$_ld_out" | grep -qF -e 'REFUSED: --merge-cmd'; } || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_adminq() {   # PIN of the order: a double-quoted --admin (pinned by lland, not raw) is refused by the VET's own --admin line, not a later check's
    mkorigin "$1"; rm -f "$LAND_MARK" "$D/gh-merge.args"
    _mc_aq="$(printf '%s "--admin"' "$LAND_STUB")"
    lland "$_mc_aq" "$LOSHA" control-plane "branch/$1"; _l1_ran
    [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] \
      && printf '%s' "$_ld_out" | grep -qF -e 'LAND REFUSED: --merge-cmd carries an --admin token'
  }
  _f_mcmd_paren() {   # a parenthesis would run a subshell that hides gh from the route check: refused by the shape check
    _mc_one "$1" '(gh pr merge 78 --squash --match-head-commit @H@ )' "carries a parenthesis"
  }
  _f_mcmd_ghonly() {   # a gh command that is not gh, pr, merge as three adjacent words (spelled exactly) is refused with its own line
    _mc_bad=0
    _mc_one "$1-a" 'gh api -X PUT repos/o/r/pulls/78/merge --match-head-commit @H@' 'names gh but is not one gh pr merge' || _mc_bad=1
    _mc_one "$1-b" 'gh pm 78 --squash --match-head-commit @H@' 'names gh but is not one gh pr merge' || _mc_bad=1
    _mc_one "$1-c" 'gh pm pr merge 77 --squash --match-head-commit @H@' 'names gh but is not one gh pr merge' || _mc_bad=1
    _mc_one "$1-d" 'gh pr edit -t merge 77 --match-head-commit @H@' 'names gh but is not one gh pr merge' || _mc_bad=1
    _mc_one "$1-e" 'gh PR merge 77 --squash --match-head-commit @H@' 'names gh but is not one gh pr merge' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_ghpath() {   # gh named by a path, in upper case, or with a .exe, is still gh: the route check sees the merge of 78 and refuses it
    _mc_b="$D/mcbin"; mkdir -p "$_mc_b"
    for _mc_nm in gh GH gh.exe; do
      printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$D/gh-merge.args" > "$_mc_b/$_mc_nm"
      chmod +x "$_mc_b/$_mc_nm"
    done
    _mc_bad=0
    _mc_one "$1-a" '@B@/gh pr merge 78 --squash --match-head-commit @H@' 'merges 78, not --ref 77.' || _mc_bad=1
    _mc_one "$1-b" '@B@/GH pr merge 78 --squash --match-head-commit @H@' 'merges 78, not --ref 77.' || _mc_bad=1
    _mc_one "$1-c" '@B@/gh.exe pr merge 78 --squash --match-head-commit @H@' 'merges 78, not --ref 77.' || _mc_bad=1
    [ "$_mc_bad" = 0 ]
  }
  _f_mcmd_hibyte() {   # a byte that is invalid in UTF-8 (0xFF) before --repo must not hide the redirect: refused, under a UTF-8 locale
    # On BSD tr (macOS) this pins the LC_ALL=C fix (an unpinned tr stops at the byte and the route check never sees --repo); on GNU tr
    # (Linux CI) it passes either way. There is no mutant for it, because a mutant would survive on GNU tr.
    _mc_hb="$(printf '\377')"
    _mc_lcset=0
    if [ "${LC_ALL+set}" = set ]; then _mc_lcold="$LC_ALL"; _mc_lcset=1; fi
    LC_ALL=en_US.UTF-8; export LC_ALL
    _mc_one "$1" "gh pr merge 77 --subject=X$_mc_hb --repo o/r --squash --match-head-commit @H@" 'redirects the repo (--repo)'
    _mc_rc=$?
    if [ "$_mc_lcset" = 1 ]; then LC_ALL="$_mc_lcold"; export LC_ALL; else unset LC_ALL; fi
    return "$_mc_rc"
  }
  _j323 L1151-MCMD-OTHERPR1 _f_mcmd_otherpr1 - "a pinned merge of another pull request (78, not --ref 77) is refused with its own line, the GO note IS recorded, nothing merged; the same with tabs between the words"
  _j323 L1151-MCMD-OTHERPR2 _f_mcmd_otherpr2 - "a second positional after the right operand (77 78) reaches the forge stub exactly as written, once (pin)"
  _j323 L1151-MCMD-NOPIN _f_mcmd_nopin - "a caller merge command with no --match-head-commit pin is refused, naming the approved sha"
  _j323 L1151-MCMD-SHAPE _f_mcmd_shape - "a caller merge command carrying a # is refused by the shape check before any merge"
  _j323 L1151-MCMD-REPO _f_mcmd_repo - "seven spellings that redirect the repo (-R o/r, --repo o/r, --repo=o/r, GH_REPO=o/r, -Ro/r, -R=o/r, -sR o/r) are each refused with their own line"
  _j323 L1151-MCMD-AUTO _f_mcmd_auto - "--auto and --auto=true are each refused as an auto-merge that fires outside the lease"
  _j323 L1151-MCMD-NOOPERAND _f_mcmd_nooperand - "a gh pr merge with no PR operand is refused with the no-operand line, not the wrong-operand line"
  _j323 L1151-MCMD-LEAD _f_mcmd_lead - "env and command before gh are each refused naming the leading token"
  _j323 L1151-MCMD-GAP _f_mcmd_gap - "pr and merge not adjacent (gh pr --squash merge 78) is refused as not one gh pr merge"
  _j323 L1151-MCMD-OK _f_mcmd_ok - "a gh pr merge of --ref with the pin goes through to the forge stub once and prints no --merge-cmd refusal (pin); the same with double spaces between the words"
  _j323 L1151-MCMD-ADMINQ _f_mcmd_adminq - "a double-quoted --admin is refused with the vet's own --admin line (the vet runs first; pin of the order)"
  _j323 L1151-MCMD-PAREN _f_mcmd_paren - "a command with a parenthesis (a subshell around gh) is refused by the shape check before any merge"
  _j323 L1151-MCMD-GHONLY _f_mcmd_ghonly - "gh api, a gh alias (gh pm), an alias before pr merge (gh pm pr merge 77), merge as a flag value (gh pr edit -t merge 77) and a differently spelled pr (gh PR merge 77) are each refused as not one gh pr merge"
  _j323 L1151-MCMD-GHPATH _f_mcmd_ghpath - "gh named by a path (dir/gh), in upper case (dir/GH) or with a .exe (dir/gh.exe) is still seen as gh: a merge of 78 is refused, not run"
  _j323 L1151-MCMD-HIBYTE _f_mcmd_hibyte - "a command with a byte invalid in UTF-8 (0xFF) before --repo is still refused for the --repo redirect, under a UTF-8 locale (pins LC_ALL=C on BSD tr; no mutant)"
  # SWAS-1153 mutants: each breaks one rule of the gate copy; its killer cell must then FAIL.
  _j323 M1151-MCMDPR _f_mcmd_otherpr1 '/MUT-1153-PR/d' "deleting the operand-versus-ref comparison lets a pinned merge of another pull request through"
  _j323 M1151-MCMDPIN _f_mcmd_nopin '/MUT-1153-LANDPIN/ s/if ! pv_merge_cmd_pins/if false \&\& ! pv_merge_cmd_pins/' "switching the pin check off in land lets an unpinned caller merge command through"
  _j323 M1151-MCMDSHAPE _f_mcmd_shape '/MUT-1153-LANDSHAPE/d' "deleting land's shape check lets a command with a # (which hides the pin from the shell) through"
  _j323 M1151-MCMDORDER _f_mcmd_adminq 's/pv_merge_cmd_vet land "\$merge_cmd" || return 1/pv_actuate_cmd_shape "$merge_cmd" land || return 1; &/' "running the shape check before the vet makes a double-quoted --admin refused by the shape line, not the vet's own --admin line"
  _j323 M1151-MCMDREPO _f_mcmd_repo '/MUT-1153-REPO/d;/MUT-1153-SDR/d;/MUT-1153-ENV/d' "deleting the repo-redirect arms (--repo, -R in a short cluster, an environment assignment) lets those spellings through"
  _j323 M1151-MCMDAUTO _f_mcmd_auto '/MUT-1153-AUTO/d' "deleting the --auto arm lets an auto-merge through"
  _j323 M1151-MCMDNOOP _f_mcmd_nooperand '/MUT-1153-NOOP/d' "deleting the no-operand arm lets a gh pr merge with no pull request named through, to be caught later as a wrong operand"
  _j323 M1151-MCMDLEAD _f_mcmd_lead '/MUT-1153-LEAD/d' "deleting the leading-token check lets env or command before gh through"
  _j323 M1151-MCMDPAREN _f_mcmd_paren '/MUT-1153-PAREN/d' "deleting the parenthesis arm of the shape check lets a subshell-wrapped gh pr merge past the route check"
  _j323 M1151-MCMDGHONLY _f_mcmd_ghonly '/MUT-1153-GHONLY/d' "deleting the gh-only check lets gh api and a gh alias through"
  _j323 M1151-MCMDBASE _f_mcmd_ghpath '/MUT-1153-BASE/ s/_mr_base=.*/_mr_base="$_mr_norm"   # MUT-1153-BASE/' "not stripping the path off the first token hides dir/gh from the route check, so a merge of 78 runs"
  _j323 M1151-MCMDFOLD _f_mcmd_ghpath '/MUT-1153-FOLD/ s/_mr_lc=.*/_mr_lc="$_mr_base"   # MUT-1153-FOLD/' "not case-folding the first token hides dir/GH from the route check, so a merge of 78 runs"
  _j323 M1151-MCMDADJ _f_mcmd_ghonly '/MUT-1153-ADJ/ s/ && \[ "\$_mr_i" = "\$((_mr_gh + [12]))" ]//' "dropping the adjacency test (pr at gh+1, merge at gh+2) lets gh pm pr merge 77 be read as a pr merge of 77, which passes and runs"
  _j323 M1151-MCMDEXE _f_mcmd_ghpath '/MUT-1153-EXE/d' "not ignoring a trailing .exe hides dir/gh.exe from the route check, so a merge of 78 runs"

  # =====================================================================================
  # SWAS-1151 PR 1, task 2: the read-only `overlap --pr <n> --head <sha> --base <sha>` verb over pv_overlap. Fixtures are plumbing commits in $LOA (never a checkout, never
  # pushed: the verb reads git objects only). Cells LO-DISJ, LO-OVL, LO-UNREAD, LO-UPTODATE-ATTR (two fixtures), LO-REPLACE; mutants LO-Um, M1151-UPTODATE, M1151-OVREPL.
  # =====================================================================================
  _lo_fx() {   # <name> <pr-path> <main-path> -> _lo_h (the PR head) and _lo_b (main's tip), each one commit above the base _lo_m; the same path on both sides is an overlap
    mkorigin "$1"; _lo_m="$LOSHA"
    _p51_begin "$LOA" "$_lo_m"; _p51_put "$LOA" 100644 pr-change "$2"; _lo_h="$(_p51_commit "$LOA" pr "$_lo_m")"
    _p51_begin "$LOA" "$_lo_m"; _p51_put "$LOA" 100644 main-change "$3"; _lo_b="$(_p51_commit "$LOA" main "$_lo_m")"
  }
  _lo_run() {   # <head> <base> -> LRC, LOUT of the overlap verb run in $LOA; _op323 is set when the verb ran to its own verdict (only the property may differ under a mutant)
    if LOUT="$( cd "$LOA" && PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" overlap --pr 77 --head "$1" --base "$2" 2>&1 )"; then LRC=0; else LRC=$?; fi
    if _opok; then _op323=0; fi
  }
  _f_lo_disj() {   # the PR adds pr.txt, main adds main.txt: exit 0 and the disjoint line
    _lo_fx "$1" pr.txt main.txt; _lo_run "$_lo_h" "$_lo_b"
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF 'overlap: disjoint: no path changed on both sides since '
  }
  _f_lo_ovl() {   # both sides change x.txt: exit 1 and O1's own line naming it
    _lo_fx "$1" x.txt x.txt; _lo_run "$_lo_h" "$_lo_b"
    [ "$LRC" = 1 ] && printf '%s' "$LOUT" | grep -qF 'overlap: overlaps it: x.txt changed on both sides since '
  }
  _f_lo_unread() {   # a head that is not a commit in this clone: exit 2 and the unreadable line, not a verdict
    _lo_fx "$1" a.txt b.txt; _lo_run 0000000000000000000000000000000000000000 "$_lo_b"
    [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qF 'overlap: unreadable: the head or origin'
  }
  _lo_utd() {   # <path> -> 0 when a head one commit above main's tip that edits <path> reads "up to date", exit 0, with no attributes or live-set line
    _p51_begin "$LOA" "$_lo_b"; _p51_put "$LOA" 100644 edited "$1"; _lo_u="$(_p51_commit "$LOA" "up to date, edits $1" "$_lo_b")"
    _lo_run "$_lo_u" "$_lo_b"
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF 'overlap: up to date: ' && ! printf '%s' "$LOUT" | grep -qE 'attributes|live set'
  }
  _f_lo_uptodate() {   # an up-to-date PR that edits .gitattributes, and (second fixture) one that edits a live-set path, is never refused
    _lo_fx "$1" a.txt b.txt
    _lo_utd .gitattributes && _lo_utd .claude/hooks/x
  }
  _f_lo_replace() {   # a local refs/replace graft makes the head look like a child of main's tip, hiding the overlap from a replace-honouring merge-base: the verb still answers the real verdict
    _lo_fx "$1" x.txt x.txt
    git -C "$LOA" replace --graft "$_lo_h" "$_lo_b" >/dev/null 2>&1 || return 1
    _lo_run "$_lo_h" "$_lo_b"
    [ "$LRC" = 1 ] && printf '%s' "$LOUT" | grep -qF 'overlap: overlaps it: x.txt changed on both sides since '
  }
  _j323 LO-DISJ _f_lo_disj - "the overlap verb on a head and a tip that change different files exits 0 with the disjoint line"
  _j323 LO-OVL _f_lo_ovl - "the overlap verb on a head and a tip that both change x.txt exits 1 with O1's own line naming x.txt"
  _j323 LO-UNREAD _f_lo_unread - "the overlap verb on a head that is not in the clone exits 2 with the unreadable line"
  _j323 LO-UPTODATE-ATTR _f_lo_uptodate - "an up-to-date head that edits .gitattributes, and one that edits a live-set path, exit 0 as up to date with no attributes or live-set line"
  _j323 LO-REPLACE _f_lo_replace - "a refs/replace graft that hides the overlap from a plain merge-base does not change the verb's verdict: exit 1, x.txt named"
  _j323 LO-Um _f_lo_unread '/MUT-1151-LOUM/ s/return 2 ;;/return 0 ;;/' "the verb answering exit 0 for an unreadable case is caught by the unreadable cell"
  _j323 M1151-UPTODATE _f_lo_uptodate '/MUT-1151-UPTODATE/ s/if \[ "\$PV_OV_MB" = "\$_xo_b" \]/if false/' "without the up-to-date short-circuit an up-to-date head that edits .gitattributes meets the attributes rule and is refused"
  _j323 M1151-OVREPL _f_lo_replace '/MUT-1151-OVREPL/ s/git --no-replace-objects/env -u GIT_NO_REPLACE_OBJECTS git/' "a merge-base that honours refs/replace (the flag and the exported guard both off on that call) sees the grafted head as up to date and misses the overlap"

  # =====================================================================================
  # SWAS-1151 PR 1, task 3: the dial (LAND_BEHIND=disjoint, read at origin's tip), the mandatory lease under it, the red-main leg and the behind branch at step 0f, and
  # the behind-disjoint land record. Relief cells that land use the `none` merge stub (UNVERIFIED, rc 0): step 5b's patch form is task 5's. Every cell runs the gate
  # in a layout copy whose scripts/ carries the stub checkout-lease.sh (_lease_on); _dland passes the token. The red-main answer is lgh's `event=push` arm, shaped by
  # LGH_MAIN. Cells: L1151-OFF -DIAL-LOCAL -SOLO -SERIAL-REC -UB -LEASE-HELD -LEASE-NOTOKEN -REDMAIN -REDMAIN-ORDER -REDMAIN-DISPATCH -REDMAIN-UNREAD -REDMAIN-NORUN
  # -BOVL-PIN and L1151-REPLACE-0F (E2-9: the gate-wide GIT_NO_REPLACE_OBJECTS export, pinned by a read that has no per-call flag); mutants M1151-DIAL -SOLO -LEASE
  # -REDMAIN -REDORDER -REDNORUN -NOREPL.
  # =====================================================================================
  _t3_note() { git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$1" 2>/dev/null; }   # <sha> -> origin's whole note on it
  _t3_land_rec() { _t3_note "$1" | sed -n '/^land: promotion LAND/,$p'; }   # <sha> -> the land record of that note
  _t3_fx() {   # <name> -> a dial-on behind head (_l1_h) with the gate's layout copy and lease stub in place; _t3_tip12 = the first 12 hex of origin's tip
    _dial_behind "$1"; _lease_on "$1"
    _t3_tip="$(git -C "$LOA" rev-parse "$LOTRUNK")"; _t3_tip12="$(printf '%s' "$_t3_tip" | cut -c1-12)"
  }
  _t3_refused() {   # <text> -> the land refused at step 0f: rc 1, nothing recorded or merged, <text> in the output, and not today's serial refusal
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF -e "$1" && ! printf '%s' "$_ld_out" | grep -qF 'serial land needs an up-to-date head'
  }
  _t3_redland() {   # <knob> -> the behind head landed, main's push-run answer being <knob> (LGH_MAIN), with the none merge stub
    LGH_MAIN="$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/t3"; LGH_MAIN=""; _l1_ran
  }
  _f_t3_off() {   # the dial absent: a behind, disjoint head is refused with today's line, nothing recorded
    _l1_behind "$1"; lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1"; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: serial land needs an up-to-date head; the train computes prefixes.'
  }
  _f_t3_diallocal() {   # the dial only in the PR's tree, which is also the checked-out tree: origin does not carry it, so today's refusal
    _dial_behind "$1" local; git -C "$LOA" checkout -q feat >/dev/null 2>&1
    _lease_on "$1"; _dland "$LAND_STUB" "$_l1_h" "branch/$1"; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: serial land needs an up-to-date head; the train computes prefixes.'
  }
  _f_t3_solo() {   # MERGE_RELATIONSHIP=solo and the dial on origin: the relief applies, and the land record carries the behind fields
    _dial_behind "$1" solo; _lease_on "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
    _t3_rec="$(_t3_land_rec "$_l1_h")"
    _t3_t="$(git -C "$LOA" merge-tree --write-tree "$(git -C "$LOA" rev-parse "$LOTRUNK")" "$_l1_h" | head -n 1)"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'LAND_BEHIND=disjoint lets it land' \
      && [ "$(printf '%s\n' "$_t3_rec" | grep -c '^land-mode: behind-disjoint$')" = 1 ] \
      && printf '%s\n' "$_t3_rec" | grep -qx "merge-base: $LOSHA" \
      && printf '%s\n' "$_t3_rec" | grep -qE '^approved-patch: [0-9a-f]{64}$' \
      && printf '%s\n' "$_t3_rec" | grep -qx "landed-tree: $_t3_t" \
      && printf '%s\n' "$_t3_rec" | grep -qxF 'tested-tree: (none: behind-disjoint; main CI grades the landed tree)' \
      && [ "$(printf '%s\n' "$_t3_rec" | grep -cxF -e 'queue-sha: (none: behind-disjoint)' -e 'queue-run: (none: behind-disjoint)' -e 'verdict-run: (none: behind-disjoint)')" = 3 ]
  }
  _f_t3_serialrec() {   # the dial on, an up-to-date head: lands serially, and its land record is the serial one (no behind field, the three trees equal, the queue fields serial)
    _dial_on "$1"; _lease_on "$1"; _dland "$LAND_STUB" "$LOSHA" "branch/$1"; _l1_ran
    _t3_rec="$(_t3_land_rec "$LOSHA")"
    _t3_keys="$(printf '%s\n' "$_t3_rec" | sed -n 's/^\([a-z0-9-]*\): .*/\1/p' | tr '\n' ' ')"
    _t3_at="$(printf '%s\n' "$_t3_rec" | sed -n 's/^approved-tree: //p')"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && ! printf '%s' "$_ld_out" | grep -qF 'lets it land' \
      && [ "$_t3_keys" = 'land approved-sha approved-tree scope kit-row go-record-sha256 batch member members base-sha prefix-prev-tree landed-tree tested-tree queue-sha queue-run verdict-run recorded-at ' ] \
      && printf '%s\n' "$_t3_rec" | grep -qx "landed-tree: $_t3_at" && printf '%s\n' "$_t3_rec" | grep -qx "tested-tree: $_t3_at" \
      && [ "$(printf '%s\n' "$_t3_rec" | grep -cxF -e 'queue-sha: (none: serial)' -e 'queue-run: (none: serial)' -e 'verdict-run: (none: serial)')" = 3 ]
  }
  _f_t3_ub() {   # --update-behind under the dial is retired (SWAS-1250), and never enables the relief: rc 1, the retired line and the route, no forge update call, no record, nothing merged
    _t3_fx "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1" --update-behind; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" && [ ! -f "$D/gh-upd.args" ] \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: --update-behind is retired (SWAS-1250)' \
      && ! printf '%s' "$_ld_out" | grep -qF 'lets it land' \
      && _l1250_route
  }
  _f_t3_leasehold() {   # the land lease held by another holder: rc 5, the GO IS recorded, the merge stub never ran
    _t3_fx "$1"; _lease_hold; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
    [ "$_ldc" = 5 ] && [ ! -f "$LAND_MARK" ] && onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'the land lease is held or could not be taken'
  }
  _f_t3_leasenotoken() {   # no --lease-token under the dial: rc 5 with the no-token line and its cure, the GO IS recorded, the merge stub never ran
    _t3_fx "$1"; _DL_TOK=""; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; unset _DL_TOK; _l1_ran
    [ "$_ldc" = 5 ] && [ ! -f "$LAND_MARK" ] && onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF "land: REFUSED — LAND_BEHIND=disjoint is set on origin's main, so land merges only under the land lease, and this checkout holds no checkout lease token." \
      && printf '%s' "$_ld_out" | grep -qF 'Cure: a person opts the checkout in (git config kit.checkoutLease true)' \
      && printf '%s' "$_ld_out" | grep -qF 're-runs land with --lease-token <token>'
  }
  _f_t3_redmain() {   # main's latest graded run failed: the behind head is refused with the red-main line, and an up-to-date head in the same fixture lands
    _t3_fx "$1"; _t3_redland red
    _t3_refused "main's latest graded CI run (101, on $_t3_tip12) is failure; while main is red only an up-to-date head lands (catch up, or land the revert)." || return 1
    ( cd "$LOA" && git checkout -q -b up "$LOTRUNK" && printf 'u\n' > up.txt && git add up.txt && git commit -qm up-to-date ) >/dev/null 2>&1
    _t3_up="$(git -C "$LOA" rev-parse up)"; rm -f "$LAND_MARK"
    LGH_MAIN=red; _dland "$LAND_STUB" "$_t3_up" "branch/t3up"; LGH_MAIN=""
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ]
  }
  _f_t3_redorder() {   # the newest commit's run (100) failed and an older commit's run (200) succeeded: commit order decides, so refused
    _t3_fx "$1"; _t3_redland order
    _t3_refused "main's latest graded CI run (100, on $_t3_tip12) is failure; while main is red"
  }
  _f_t3_reddispatch() {   # the tip has only a workflow_dispatch run: it is no push run, so refused naming the commit
    _t3_fx "$1"; _t3_redland dispatch
    _t3_refused "main's latest graded CI run (none, on $_t3_tip12) is missing: no ci.yml push run exists for that first-parent commit"
  }
  _f_t3_redunread() {   # the runs cannot be read: refused with the named cause (fail closed)
    _t3_fx "$1"; _t3_redland unread
    _t3_refused "main's CI runs could not be read as ci.yml push runs"
  }
  _f_t3_rednorun() {   # the tip has no ci.yml push run at all: refused naming it, not walked past to an older green
    _t3_fx "$1"; _t3_redland "norun:$_t3_tip"
    _t3_refused "main's latest graded CI run (none, on $_t3_tip12) is missing: no ci.yml push run exists for that first-parent commit"
  }
  _f_t3_bovlpin() {   # L1031-B-OVERLAP's fixture with the dial on: an up-to-date merge head lands serially, the belt passes (a pin)
    _l1_dial=1; _l1031_fx "$1" overlap; _l1_dial=0; _lease_on "$1"
    _dland "$LAND_STUB" "$_l1_h" "branch/$1"; _l1_ran
    _l1_landed
  }
  _f_t3_replace0f() {   # E2-9, the dial absent: a local refs/replace graft makes origin's tip look like the head's parent; step 0f's ancestry read (no per-call flag) still refuses it as behind
    _l1_behind "$1"; git -C "$LOA" replace --graft "$_l1_h" "$(git -C "$LOA" rev-parse "$LOTRUNK")" >/dev/null 2>&1 || return 1
    lland "$LAND_STUB" "$_l1_h" control-plane "branch/$1"; _l1_ran
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF 'LAND REFUSED: serial land needs an up-to-date head; the train computes prefixes.'
  }
  J323_COPY=1
  _j323 L1151-OFF _f_t3_off - "the dial absent: a behind, disjoint head is refused with today's serial line, nothing recorded or merged (pin)"
  _j323 L1151-DIAL-LOCAL _f_t3_diallocal - "a LAND_BEHIND=disjoint only in the PR's own tree (the checked-out one) is not read: origin carries no dial, so today's serial refusal (pin)"
  _j323 L1151-SOLO _f_t3_solo - "MERGE_RELATIONSHIP=solo with the dial on origin: the behind head lands, and its land record carries land-mode, merge-base, approved-patch, merge-tree's landed-tree and the none: tested-tree and queue fields"
  _j323 L1151-SERIAL-REC _f_t3_serialrec - "the dial on and an up-to-date head: lands serially, its land record holds exactly today's keys with the three trees equal and the serial queue fields (pin)"
  _j323 L1151-UB _f_t3_ub - "a behind head with --update-behind under the dial: the retired refusal (rc 1, the route, no forge update call, no relief), no record, nothing merged"
  _j323 L1151-LEASE-HELD _f_t3_leasehold - "a behind head under the dial while the land lease is held by another holder: rc 5, the GO note IS recorded, the merge never runs"
  _j323 L1151-LEASE-NOTOKEN _f_t3_leasenotoken - "a land under the dial with no --lease-token: rc 5 with the no-token line and its cure, the GO note IS recorded, the merge never runs"
  _j323 L1151-REDMAIN _f_t3_redmain - "main's latest graded run failed: a behind head is refused with the red-main line, and an up-to-date head in the same fixture lands"
  _j323 L1151-REDMAIN-ORDER _f_t3_redorder - "the newest main commit's run failed and an older commit's run succeeded: commit order decides, so the behind head is refused"
  _j323 L1151-REDMAIN-DISPATCH _f_t3_reddispatch - "the tip's only run is a workflow_dispatch run: it is not a push run, so the behind head is refused naming the commit"
  _j323 L1151-REDMAIN-UNREAD _f_t3_redunread - "main's runs cannot be read: the behind head is refused with the named cause (fail closed)"
  _j323 L1151-REDMAIN-NORUN _f_t3_rednorun - "the tip has no ci.yml push run at all: the behind head is refused naming it, not walked past to an older green run"
  _j323 L1151-BOVL-PIN _f_t3_bovlpin - "the dial on, L1031-B-OVERLAP's up-to-date merge head: lands serially through the belt (pin)"
  _j323 L1151-REPLACE-0F _f_t3_replace0f - "dial absent: a refs/replace graft that makes origin's tip look like the behind head's parent does not change step 0f's verdict: refused as behind with today's serial line"
  _j323 M1151-DIAL _f_t3_diallocal '/MUT-1151-DIAL/ s|.*|  _lb_txt="$(cat "$ROOT/.kit/dials.conf" 2>/dev/null)"; _lb_rc=0   # MUT-1151-DIAL|' "reading the dial from the checked-out tree turns the relief on for a dial origin never carried"
  _j323 M1151-SOLO _f_t3_solo '/MUT-1151-SOLO/ s/\[ "\$_lb_rc" = 0 ]/[ "$_lb_rc" = 0 ] \&\& [ "$PV_REL" = team ]/' "reading the dial under team only leaves a solo repo's behind head refused"
  _j323 M1151-LEASE _f_t3_leasenotoken '/MUT-1151-LEASE/ s/\[ "\${PV_LAND_DIAL:-0}" = 1 ]/false/' "keeping the warn-and-run branch under the dial lets a land with no lease token merge"
  _j323 M1151-REDMAIN _f_t3_redmain '/MUT-1151-REDMAIN/ s/if ! pv_red_main/if false \&\& ! pv_red_main/' "switching the red-main leg off lets a behind head land while main's latest graded run is red"
  _j323 M1151-REDORDER _f_t3_redorder '/MUT-1151-REDORDER/ s/break ;;/case "$_rm_dec" in *" success") break ;; esac ;;/' "letting an older commit's success outrank a newer failure (not commit order) passes a red main"
  _j323 M1151-REDNORUN _f_t3_rednorun '/MUT-1151-REDNORUN/ s/none) .*/none) continue ;;   # MUT-1151-REDNORUN/' "walking past a commit with no push run reads an older green as main's state"
  _j323 M1151-NOREPL _f_t3_replace0f '/MUT-1151-NOREPL/d' "without the gate-wide GIT_NO_REPLACE_OBJECTS export, step 0f's ancestry read honours the planted graft and lands a behind head"

  # =====================================================================================
  # SWAS-1280: `land` fetches the approved commit, and origin's tip (at step 0a on every land, errata E1, and again at step 0f under the dial), from origin when this clone lacks it (objects only), and syncs an opted-in checkout after a clean merge whose new tip was verified here.
  # An origin-only commit is made and pushed from a SECOND clone ($LO/B) of the fixture's bare origin, so it never enters the land clone ($LOA). A git wrapper first on PATH logs every
  # fetch's argv and, around the helper's fetch (the one carrying --no-write-fetch-head), compares the refs and FETCH_HEAD of $LOA before and after: objects only means "unchanged".
  # Cells: L1280-FETCH -SOLO -ABSENT -LOCAL -BASE -ABBREV -SYNC -SYNCSKIP -SYNCFAIL -SYNCRC3 -SYNCESC -SYNCUNVER; mutants M1280-FETCH -TEAMONLY -ABSENT -ALWAYS -BASE -HEX -SYNC -SKIP -SYNCRC -RC3
  # -STRIP -UNVER. L1280-VERB and M1280-VERB (only `land` fetches origin's tip in the relationship read; `actuate`'s step 1c does not) live in promotion-actuate-wired.sh. (Each a sed on the line tagged MUT-1280-<NAME> in scripts/promotion-verify.sh; M1280-ABSENT has no tagged line to edit, so it addresses the PV_FETCH_TRIED test by its text).
  # =====================================================================================
  _l1280_ran() {   # the land ran to its own verdict (no crash): only the property may differ under a mutant
    LOUT="$_ld_out"; LRC="$_ldc"
    if ! printf '%s' "$_ld_out" | grep -qE 'syntax error|command not found|parameter not set|unbound variable'; then _op323=0; fi
  }
  _l1280_12() { printf '%s' "$1" | cut -c1-12; }
  _l1280_has() { printf '%s' "$_ld_out" | grep -qF -e "$1"; }   # <text> -> land's output carries it
  # _l1280_b <branch> <file> -> a second clone of $LO/remote.git ($LO/B) makes one commit adding <file> and pushes it to <branch> on origin ONLY; _l1280_h = that commit.
  # Fails (rc 1) when the commit could not be made, or when $LOA already has it (the cell would prove nothing).
  _l1280_b() {
    rm -rf "$LO/B"
    ( set -e; git clone -q "$LO/remote.git" "$LO/B"; cd "$LO/B"
      git config user.email t2@example.com; git config user.name t2; git config commit.gpgsign false
      if [ "$1" != main ]; then git checkout -q -b "$1"; fi
      printf 'o\n' > "$2"; git add "$2"; git commit -qm "origin-only $1"
      git push -q origin "HEAD:refs/heads/$1" ) >/dev/null 2>&1 || return 1
    _l1280_h="$(git -C "$LO/B" rev-parse HEAD)"
    if git -C "$LOA" cat-file -e "${_l1280_h}^{commit}" 2>/dev/null; then return 1; fi
    return 0
  }
  # _l1280_won <name> -> a git wrapper first on PATH (_l1280_woff puts PATH back). It logs each fetch's argv to $_w1280_log and, around a fetch that carries --no-write-fetch-head
  # (the helper's), writes `unchanged` (or CHANGED ...) to $_w1280_log.state by comparing $LOA's refs and FETCH_HEAD before and after.
  _l1280_won() {
    _w1280="$D/w1280-$1"; _w1280_log="$_w1280/fetch.log"; rm -rf "$_w1280"; mkdir -p "$_w1280"
    printf '%s\n' '#!/bin/sh' "real='$(command -v git)'" "log='$_w1280_log'" "root='$LOA'" > "$_w1280/git"
    cat >> "$_w1280/git" <<'EOF'
case " $* " in
  *" fetch "*) printf '%s\n' "$*" >> "$log" ;;
esac
case " $* " in
  *" fetch "*"--no-write-fetch-head"*)
    snap() { printf '%s|%s\n' "$("$real" -C "$root" for-each-ref --format='%(refname) %(objectname)' | LC_ALL=C sort | tr '\n' ';')" "$(cat "$root/.git/FETCH_HEAD" 2>/dev/null | tr '\n' ';')"; }
    before="$(snap)"
    "$real" "$@"; rc=$?
    after="$(snap)"
    if [ "$after" = "$before" ]; then echo unchanged >> "$log.state"; else echo "CHANGED $before => $after" >> "$log.state"; fi
    exit "$rc" ;;
esac
exec "$real" "$@"
EOF
    chmod +x "$_w1280/git"; _l1280_path="$PATH"; PATH="$_w1280:$PATH"
  }
  _l1280_woff() { PATH="$_l1280_path"; }
  _l1280_calls() { _l1280_cn="$(grep -c -e '--no-write-fetch-head' "$_w1280_log" 2>/dev/null)" || true; printf '%s' "${_l1280_cn:-0}"; }   # how many helper fetches ran
  _l1280_objonly() {   # <sha> -> exactly one helper fetch, no ref or FETCH_HEAD changed across it, and no ref in $LOA names <sha> afterwards
    [ "$(_l1280_calls)" = 1 ] && [ "$(cat "$_w1280_log.state" 2>/dev/null)" = unchanged ] \
      && ! git -C "$LOA" for-each-ref --format='%(objectname)' | grep -qF "$1"
  }
  _l1280_nsync() { _l1280_sn="$(grep -c '^sync ' "$LO/lease.log" 2>/dev/null)" || true; printf '%s' "${_l1280_sn:-0}"; }   # how many sync calls the lease stub logged
  _f_l1280_fetch() {   # the approved commit is on origin only: land fetches it, says so, proceeds past SoD; objects only
    mkorigin "$1"; rm -f "$LAND_MARK"; _l1280_b pr o.txt || return 1
    _l1280_won "$1"; lland "$LAND_STUB" "$_l1280_h" control-plane "branch/$1"; _l1280_woff; _l1280_ran
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1280_h" \
      && _l1280_has "land: fetched the approved commit $(_l1280_12 "$_l1280_h") from origin" && ! _l1280_has 'LAND REFUSED' \
      && _l1280_objonly "$_l1280_h"
  }
  _f_l1280_solo() {   # the same under MERGE_RELATIONSHIP=solo (the fetch sits outside the team arm); the dial makes the lease mandatory, so the lease stub and token are in place
    _dial_on "$1" solo; _l1280_b pr o.txt || return 1; _lease_on "$1"
    _l1280_won "$1"; _dland "$LAND_STUB" "$_l1280_h" "branch/$1"; _l1280_woff; _l1280_ran
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1280_h" \
      && _l1280_has "land: fetched the approved commit $(_l1280_12 "$_l1280_h") from origin" && ! _l1280_has 'LAND REFUSED' \
      && _l1280_objonly "$_l1280_h"
  }
  _f_l1280_absent() {   # a 40-hex sha origin lacks: today's refusal words plus the one new line; no note, no merge, one fetch tried
    mkorigin "$1"; rm -f "$LAND_MARK"; _l1280_ab=0123456789abcdef0123456789abcdef01234567
    _l1280_won "$1"; lland "$LAND_STUB" "$_l1280_ab" control-plane "branch/$1"; _l1280_woff; _l1280_ran
    [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1280_ab" \
      && _l1280_has "LAND REFUSED: the approved commit $_l1280_ab is not in this clone — SoD cannot compare the approver to its author." \
      && _l1280_has "Fetch it and re-run (do not change the approver): git fetch origin $_l1280_ab" \
      && _l1280_has "(land tried: git fetch origin $_l1280_ab; it did not bring the commit)" \
      && ! _l1280_has 'fetched the approved commit' && [ "$(_l1280_calls)" = 1 ]
  }
  _f_l1280_local() {   # the approved commit is already local (origin's tip): no helper fetch, no fetched line
    mkorigin "$1"; rm -f "$LAND_MARK"
    _l1280_won "$1"; lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"; _l1280_woff; _l1280_ran
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" \
      && ! _l1280_has 'fetched the approved commit' && [ "$(_l1280_calls)" = 0 ]
  }
  _f_l1280_base() {   # LAND_BEHIND=disjoint: a behind head whose files are disjoint from a new main commit that is on origin only: land fetches the tip and the relief lets it land
    _l1280_bs=other
    _dial_on "$1"
    ( set -e; cd "$LOA"; git checkout -q -b feat; printf 'f\n' > feat.txt; git add feat.txt; git commit -qm feat-head; git checkout -q "$LOTRUNK" ) >/dev/null 2>&1 || return 1
    _l1_h="$(git -C "$LOA" rev-parse feat)"
    _l1280_b main newer.txt || return 1; _l1280_tip="$_l1280_h"
    _lease_on "$1"
    _l1280_won "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1280_woff; _l1280_ran
    # objonly's after-land ref scan is not used here: the merge stub's own fetch moves the tracking ref; the wrapper's before/after snapshot around the helper fetch proves objects-only.
    if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h" && _l1280_has 'LAND_BEHIND=disjoint lets it land' \
       && _l1280_has "land: fetched origin's main tip $(_l1280_12 "$_l1280_tip") from origin" && [ "$(_l1280_calls)" = 1 ] && [ "$(cat "$_w1280_log.state" 2>/dev/null)" = unchanged ]; then _l1280_bs=landed
    elif [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h"; then _l1280_bs=refused-clean; fi   # a mutant's refusal: nothing recorded or merged
    [ "$_l1280_bs" = landed ]
  }
  _f_l1280_sync() {   # an opted-in land that moved origin's tip calls the checkout lease's sync once, with the checkout token, after the land lease went back
    _dial_on "$1"; _lease_on "$1"; _dland "$(_mkmerge sq)" "$LOSHA" "branch/$1"; _l1280_ran
    _ls_rel="$(grep -n '^release --lease land' "$LO/lease.log" 2>/dev/null | head -n 1 | cut -d: -f1)"
    _ls_syn="$(grep -n '^sync ' "$LO/lease.log" 2>/dev/null | head -n 1 | cut -d: -f1)"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 1 ] && grep -qx 'sync --lease-token fixturetok' "$LO/lease.log" \
      && [ -n "$_ls_rel" ] && [ -n "$_ls_syn" ] && [ "$_ls_syn" -gt "$_ls_rel" ] \
      && _l1280_has 'checkout-lease: synced (fixture)'
  }
  _f_l1280_syncskip() {   # no sync call: (a) no checkout token, though origin's tip moved; (b) origin's tip not moved; (c) a failed merge
    _ss_bad=0
    mkorigin "$1-a"; rm -f "$LAND_MARK"; _lease_on "$1-a"
    lland "$(_mkmerge sq)" "$LOSHA" control-plane "branch/$1-a"; _l1280_ran
    { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(git --git-dir="$LO/remote.git" rev-parse main)" != "$LOSHA" ] && [ "$(_l1280_nsync)" = 0 ]; } || _ss_bad=1
    _dial_on "$1-b"; _lease_on "$1-b"; _dland "$(_mkmerge none)" "$LOSHA" "branch/$1-b"; _l1280_ran
    { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 0 ] && _l1280_has 'has not moved yet' && ! _l1280_has "the checkout lease's sync was skipped"; } || _ss_bad=1   # an unmoved tip skips silently: the unverified block's line is for a moved tip that was not verified (it is what M1280-SKIP prints)
    _dial_on "$1-c"; _lease_on "$1-c"; printf '#!/bin/sh\nexit 1\n' > "$D/mstub-fail"; chmod +x "$D/mstub-fail"
    _dland "$D/mstub-fail" "$LOSHA" "branch/$1-c"; _l1280_ran
    { [ "$_ldc" = 1 ] && _l1280_has 'LAND FAILED: merge command exited 1' && [ "$(_l1280_nsync)" = 0 ]; } || _ss_bad=1
    [ "$_ss_bad" = 0 ]
  }
  _l1280_fail1() {   # <name> <rc> <text> -> one tip-moving land under the dial whose lease stub's sync answers <rc> and <text> (on stderr)
    _dial_on "$1"; _lease_on "$1"; _lease_sync "$2" "$3"; _dland "$(_mkmerge sq)" "$LOSHA" "branch/$1"; _l1280_ran
  }
  # checkout-lease.sh :515's sentence, verbatim (cl_err's argument). Land relays it with the non-printable bytes dropped (LC_ALL=C tr -cd '[:print:]\n'), so the cell reads its ASCII clauses.
  _l1280_s5="sync: REFUSED — local main has diverged from origin's main (a fast-forward is impossible). The lease was released. A human repairs main (push or reset it), then acquires again."
  _f_l1280_syncfail() {   # rc 5 with the "The lease was released" sentence, and rc 2: each relays the stub's words, gives its own WARN, and land still exits 0
    _sf_bad=0
    _l1280_fail1 "$1-a" 5 "$_l1280_s5"
    { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 1 ] \
      && _l1280_has "local main has diverged from origin's main (a fast-forward is impossible). The lease was released. A human repairs main (push or reset it), then acquires again." \
      && _l1280_has "WARN — land merged; the checkout lease was released by sync (local main diverged). A human repairs main, then acquires again." \
      && ! _l1280_has "sync did not complete"; } || _sf_bad=1
    _l1280_fail1 "$1-b" 2 "sync: origin is unreachable; nothing was changed."
    { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 1 ] \
      && _l1280_has "sync: origin is unreachable; nothing was changed." \
      && _l1280_has "WARN — land merged, but the checkout lease's sync did not complete (above); run 'sh scripts/checkout-lease.sh sync --lease-token <token>' before release." \
      && ! _l1280_has "released by sync"; } || _sf_bad=1
    [ "$_sf_bad" = 0 ]
  }
  _f_l1280_rc3() {   # a merge whose tree is not the approved tree (rc 3): no sync call, the skip line, and land's rc 3
    _dial_on "$1"; _lease_on "$1"; _dland "$(_mkmerge sq+hunk)" "$LOSHA" "branch/$1"; _l1280_ran
    [ "$_ldc" = 3 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 0 ] && _l1280_has 'SHIPPED != APPROVED' \
      && _l1280_has "land: the checkout lease's sync was skipped: the merge was not verified as the approved change (exit 3), so a human decides whether local main moves to it."
  }
  _f_l1280_syncesc() {   # a sync that exits 0 with ESC and CR bytes around plain words: land relays the words and neither byte
    _se_t="$(printf 'plain-before \033[31mred-words\033[0m\rplain-after')"
    _l1280_fail1 "$1" 0 "$_se_t"
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 1 ] \
      && _l1280_has 'plain-before' && _l1280_has 'red-words' && _l1280_has 'plain-after' \
      && ! printf '%s' "$_ld_out" | grep -q "$(printf '\033')" \
      && ! printf '%s' "$_ld_out" | grep -q "$(printf '\r')"
  }
  # _l1280_ufon <name> -> a git wrapper first on PATH that fails step 5b's post-merge fetch (fetch ... origin refs/heads/...) once the merge stub has run ($LAND_MARK exists);
  # every other git call passes through. _l1280_ufoff puts PATH back.
  _l1280_ufon() {
    _u1280="$D/w1280u-$1"; rm -rf "$_u1280"; mkdir -p "$_u1280"
    printf '%s\n' '#!/bin/sh' "real='$(command -v git)'" "mark='$LAND_MARK'" > "$_u1280/git"
    cat >> "$_u1280/git" <<'EOF'
case " $* " in
  *" fetch "*" origin refs/heads/"*)
    if [ -f "$mark" ]; then echo "fatal: simulated fetch failure" >&2; exit 1; fi ;;
esac
exec "$real" "$@"
EOF
    chmod +x "$_u1280/git"; _l1280_upath="$PATH"; PATH="$_u1280:$PATH"
  }
  _l1280_ufoff() { PATH="$_l1280_upath"; }
  _f_l1280_syncunver() {   # origin's tip moved but step 5b could not fetch it (UNVERIFIED): no sync call, the unverified skip line, and land's rc is the merge's (0)
    _dial_on "$1"; _lease_on "$1"
    _l1280_ufon "$1"; _dland "$(_mkmerge sq)" "$LOSHA" "branch/$1"; _l1280_ufoff; _l1280_ran
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ "$(_l1280_nsync)" = 0 ] \
      && _l1280_has 'could not be fetched, so the post-merge tree is UNVERIFIED here' \
      && _l1280_has "land: the checkout lease's sync was skipped: origin's new tip was not verified here as the approved change, so a human decides whether local main moves to it." \
      && ! _l1280_has 'checkout-lease: synced'
  }
  _f_l1280_abbrev() {   # an abbreviated (12-hex) name of a commit that is on origin only: land makes no helper fetch (only a full 40-hex sha can be fetched by name) and the refusal speaks
    mkorigin "$1"; rm -f "$LAND_MARK"; _l1280_b pr o.txt || return 1
    _ab_s="$(_l1280_12 "$_l1280_h")"
    _l1280_won "$1"; lland "$LAND_STUB" "$_ab_s" control-plane "branch/$1"; _l1280_woff; _l1280_ran
    [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1280_h" && [ "$(_l1280_calls)" = 0 ] \
      && ! _l1280_has 'fetched the approved commit' && ! git -C "$LOA" cat-file -e "${_l1280_h}^{commit}" 2>/dev/null
  }
  _j323 L1280-FETCH _f_l1280_fetch - "an approved commit that is on origin only (pushed from a second clone) is fetched by land, which says so and proceeds past SoD to the merge; the fetch wrote no ref and no FETCH_HEAD"
  _j323 L1280-SOLO _f_l1280_solo - "the same under MERGE_RELATIONSHIP=solo: the fetch is outside the team arm, so a solo land gets it too"
  _j323 L1280-ABSENT _f_l1280_absent - "a 40-hex sha origin lacks gets today's refusal words plus the (land tried: ...) line, one fetch was tried, no note on origin and no merge"
  _j323 L1280-LOCAL _f_l1280_local - "a commit that is already local makes no fetch call and prints no fetched line"
  _j323 L1280-BASE _f_l1280_base - "under LAND_BEHIND=disjoint a behind head, disjoint from a new main commit that is on origin only, lands: land fetches origin's tip first (objects only: no ref, no FETCH_HEAD)"
  _j323 L1280-SYNC _f_l1280_sync - "an opted-in land that moved origin's tip calls the checkout lease's sync exactly once with the checkout token, after release --lease land, and relays its line"
  _j323 L1280-SYNCSKIP _f_l1280_syncskip - "no sync call with no checkout token, with origin's tip unmoved, or after a failed merge"
  _j323 L1280-SYNCFAIL _f_l1280_syncfail - "a sync that exits 5 with checkout-lease.sh's diverged sentence, and one that exits 2, each give their own WARN after the relayed words, and land exits 0"
  _j323 L1280-SYNCRC3 _f_l1280_rc3 - "a merge whose tree is not the approved tree (rc 3) makes no sync call, prints the skip line, and land exits 3"
  _j323 L1280-ABBREV _f_l1280_abbrev - "an abbreviated 12-hex name of a commit that is on origin only makes no helper fetch (only a full 40-hex sha is fetched by name): land refuses, nothing recorded or merged"
  _j323 L1280-SYNCESC _f_l1280_syncesc - "a sync that exits 0 with ESC and CR bytes around plain words: land relays the words and neither byte"
  _j323 L1280-SYNCUNVER _f_l1280_syncunver - "a land whose origin tip moved but whose post-merge fetch failed (UNVERIFIED) makes no sync call, prints the unverified skip line, and exits 0"
  _j323 M1280-FETCH _f_l1280_fetch '/MUT-1280-FETCH$/ s/git -C "\$ROOT" fetch .*/true # MUT-1280-FETCH/' "with the fetch removed the commit stays absent and today's SoD refusal returns"
  _j323 M1280-TEAMONLY _f_l1280_solo '/MUT-1280-TEAMONLY$/ s/pv_fetch_commit land "\$asha"/[ "$PV_REL" != solo ] \&\& pv_fetch_commit land "$asha"/' "moving the fetch inside the team arm leaves a solo land without its commit"
  _j323 M1280-ABSENT _f_l1280_absent '/"\${PV_FETCH_TRIED:-}" = 1/ s/ = 1 / = 2 /' "without the tried-line condition the refusal no longer says land already tried the fetch"
  _j323 M1280-ALWAYS _f_l1280_local '/MUT-1280-ALWAYS$/ s/then return 0; fi/then :; fi/' "without the cat-file short-cut a commit that is already local still makes a fetch call and prints the fetched line"
  # M1280-BASE: the sed turns BOTH tagged calls (step 0a's, errata E1, and step 0f's) into `:`; with neither, origin's tip is not in the clone and the relief cannot land the behind head.
  # Removing the step 0f call ALONE is an equivalent mutant in these fixtures and is NOT built: step 0a has already fetched origin's tip, so 0f's call finds it local and makes no fetch
  # (L1280-BASE's one-helper-fetch count is 0a's). The 0f call is kept for a tip that moves between 0a and 0f.
  _j323 M1280-BASE _f_l1280_base '/MUT-1280-BASE$/ s/pv_fetch_commit.*/:   # MUT-1280-BASE/' "without the step 0a and 0f calls origin's tip is not in the clone, so the relief cannot land the behind head"
  if [ "$_l1280_bs" = refused-clean ]; then echo "PASS: M1280-BASE: under the mutant the land is refused with nothing recorded or merged (no one refusal sentence is asserted)"
  else echo "FAIL: M1280-BASE: under the mutant want a clean refusal (rc != 0, no merge, no note on origin); got state=$_l1280_bs rc=$LRC out=$LOUT"; st=1; fi
  _j323 M1280-SYNC _f_l1280_sync '/MUT-1280-SYNC$/ s|^.*$|  _pcs_out=""   # MUT-1280-SYNC|' "without the sync call an opted-in land leaves the checkout behind origin's main"
  _j323 M1280-SKIP _f_l1280_syncskip '/MUT-1280-SKIP$/ s|^.*$|  :   # MUT-1280-SKIP|' "without the moved-tip condition an unmoved tip falls into the unverified block and prints its skip line, which an unmoved tip must not print"
  _j323 M1280-SYNCRC _f_l1280_syncfail '/MUT-1280-SYNCRC$/ s/return 0 /return "$_pcs_rc" /; /^  pv_land_checkout_sync   #/ s/pv_land_checkout_sync/pv_land_checkout_sync || return $?/' "land returning the sync's own rc makes a merged land exit 5 or 2"
  _j323 M1280-RC3 _f_l1280_rc3 '/MUT-1280-RC3$/ s/\[ "\${_land_post:-0}" = 3 ]/false/' "without the tree-mismatch condition land syncs the checkout onto a tip it did not approve"
  _j323 M1280-HEX _f_l1280_abbrev '/MUT-1280-HEX$/ s|^.*$|  :   # MUT-1280-HEX|' "without the 40-character gate an abbreviated name reaches git fetch as a helper call"
  _j323 M1280-STRIP _f_l1280_syncesc '/MUT-1280-STRIP$/ s/| LC_ALL=C tr -cd [^)]*/| cat/' "without the control-byte strip the sync's ESC and CR bytes reach land's output"
  _j323 M1280-UNVER _f_l1280_syncunver '/MUT-1280-UNVER$/ s/\[ "\${_land_hl:-0}" != 1 ]/false/' "without the verified-tip condition land syncs the checkout onto a tip it could not fetch or check"

  # =====================================================================================
  # SWAS-1151 PR 1, task 4: the overlap test's LAND cells. Each is a dial-on, leased, green-main land of a behind head through step 0f (the `none` merge stub), asserting land's own
  # refusal frame ("LAND REFUSED: the head is behind origin's main and <cause>") with the CAUSE clause of the rule under test, or a landing whose record carries an approved-patch
  # the cell computes itself. Fixtures are plumbing (_p51_* and _t4_edit below), never a checkout. Cells: L1151-OVL -OVL-CASE -NONASCII -REN -DEL -MODE -MODEONLY -SAME -SUPERSET -DIRREN
  # -LIVE -LIVE-SRC -LIVE-ACTIONS -FOLDLIVE -FOLDATTR -RELATIVE -ATTR -GITMODULES -LFS -SUBIGN -ORDER -XCROSS -UNREAD -MTFAIL; mutants M1151-O1 -FOLD -NONASCII -RENAMES -RELATIVE -FOLDLIVE -LIVEONE -O2 -OLDSIDE
  # -LIVESET -LIVESRC -LIVEACT -ATTR -SUBIGN -XCROSS -UNREAD (each a sed on a line tagged MUT-1151-<NAME> in the overlap block). _T4_O1OFF=1 tells SAME and SUPERSET that O1 is switched off by the
  # mutant, so they assert O2's own line: a mutant that only dropped O2 or the old side would otherwise be killed by O1's missing text alone.
  # =====================================================================================
  _t4_z40=0000000000000000000000000000000000000000
  _t4_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
  _t4_base() {   # <name> [<mode> <text> <path>]... -> a dial-on origin whose main carries the given entries on top of the dial: _t4_b = that base, pushed
    _dial_on "$1"; shift; _p51_begin "$LOA" "$LOSHA"
    while [ $# -ge 3 ]; do _p51_put "$LOA" "$1" "$2" "$3"; shift 3; done
    _t4_b="$(_p51_commit "$LOA" base "$LOSHA")"
    git -C "$LOA" push -q -f origin "$_t4_b:refs/heads/main" >/dev/null 2>&1
  }
  _t4_edit() {   # <message> [<mode> <text> <path>]... -> a commit off _t4_b applying the triples (mode rm deletes the path); echoes the commit
    _te_m="$1"; shift; _p51_begin "$LOA" "$_t4_b"
    while [ $# -ge 3 ]; do
      if [ "$1" = rm ]; then _p51_del "$LOA" "$3"; else _p51_put "$LOA" "$1" "$2" "$3"; fi
      shift 3
    done
    _p51_commit "$LOA" "$_te_m" "$_t4_b"
  }
  _t4_push() {   # <pr-commit> <main-commit> -> origin's main is the main commit, feat is the PR head, _l1_h = the head
    git -C "$LOA" push -q -f origin "$2:refs/heads/main" >/dev/null 2>&1
    git -C "$LOA" update-ref refs/heads/feat "$1"; _l1_h="$1"
  }
  _t4_go() {   # <name> <pr-commit> <main-commit> -> the head pushed behind main, the lease stub in place, one dial-on land with the none merge stub; sets _ldc, _ld_out
    _t4_push "$2" "$3"; _lease_on "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
  }
  _t4_pgo() {   # <name> <_p51_fx shape> -> the same, over a _p51_fx fixture
    _p51_fx "$1" "$2"; _lease_on "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
  }
  _t4_refused() {   # <clause> -> land's frame with that cause: rc 1, no merge, no note on origin
    if [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && ! onote "$_l1_h" \
      && printf '%s' "$_ld_out" | grep -qF -e "LAND REFUSED: the head is behind origin's main $1"; then
      return 0
    fi
    # The real cell's failure shows land's whole output (diagnosis); a mutant run, where failing is the point, stays quiet.
    # (_lease_on swaps VERIFY for a layout copy on the real run too, so the mutant is told by its copy's path, which _j323 names m323-<label>.)
    case "$VERIFY" in
      */m323-*) : ;;
      *) printf '%s\n' "$_ld_out" | sed 's/^/FAIL: (the failing cell land output) /' ;;
    esac
    return 1
  }
  _t4_landed() { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h" && printf '%s' "$_ld_out" | grep -qF 'LAND_BEHIND=disjoint lets it land'; }
  _t4_patch() { _t3_land_rec "$_l1_h" | sed -n 's/^approved-patch: //p'; }   # the land record's approved-patch
  _t4_mb12() { printf '%s' "$1" | cut -c1-12; }
  _t4_x50() {   # <A|""> <B|""> -> a 50-line file: line 2 is A and line 45 is B when given, else l<n>
    awk -v a="$1" -v b="$2" 'BEGIN { for (i = 1; i <= 50; i++) print (i == 2 && a != "" ? a : (i == 45 && b != "" ? b : "l" i)) }'
  }
  _t4_both() {   # SAME and SUPERSET: O1's line, or (when a mutant switched O1 off, _T4_O1OFF=1) O2's own line
    if [ "${_T4_O1OFF:-}" = 1 ]; then _t4_refused "and the forge's merge would not apply exactly the approved patch"
    else _t4_refused "and overlaps it: x.txt changed on both sides since $(_t4_mb12 "$_t4_b")"; fi
  }
  _f_t4_ovl() {   # both sides change x.txt: O1's own line names it
    _t4_base "$1" 100644 base x.txt
    _t4_go "$1" "$(_t4_edit pr 100644 pr x.txt)" "$(_t4_edit main 100644 main x.txt)"
    _t4_refused "and overlaps it: x.txt changed on both sides since $(_t4_mb12 "$_t4_b")" \
      && _l1250_route && _l1250_noflag   # SWAS-1250 (L1250-WORDS): the overlap refusal names the clone route, never the retired flag
  }
  _f_t4_ovlcase() {   # main adds Foo.txt, the PR adds foo.txt: the folded pair is named
    _t4_pgo "$1" foldcase
    _t4_refused "and overlaps it: foo.txt changed on both sides since $(_t4_mb12 "$_p51_b")"
  }
  _f_t4_nonascii() {   # main adds an NFC path, the PR the NFD spelling of it: O1's non-ASCII line
    _t4_pgo "$1" nfcnfd
    _t4_refused "and a non-ASCII path changed on both sides ("
  }
  _f_t4_ren() {   # fixture 1: the PR renames a.txt, main edits it: a.txt named. Fixture 2: main is disjoint and the rename lands: approved-patch is the D+A sha256 computed here
    _t4_base "$1-a" 100644 one a.txt
    _t4_go "$1-a" "$(_t4_edit rename rm - a.txt 100644 one b.txt)" "$(_t4_edit main 100644 edited a.txt)"
    _t4_refused "and overlaps it: a.txt changed on both sides since $(_t4_mb12 "$_t4_b")" || return 1
    _t4_base "$1-b" 100644 one a.txt
    _t4_go "$1-b" "$(_t4_edit rename rm - a.txt 100644 one b.txt)" "$(_t4_edit main 100644 n newer.txt)"
    _t4_landed || return 1
    _t4_ab="$(git -C "$LOA" rev-parse "$_t4_b:a.txt")"
    _t4_want="$( { printf ':100644 000000 %s %s D\000a.txt\000' "$_t4_ab" "$_t4_z40"; printf ':000000 100644 %s %s A\000b.txt\000' "$_t4_z40" "$_t4_ab"; } | _t4_sha )"
    [ "$(_t4_patch)" = "$_t4_want" ]
  }
  _f_t4_del() {   # main deletes y.txt, the PR edits it: y.txt named
    _t4_base "$1" 100644 y y.txt
    _t4_go "$1" "$(_t4_edit pr 100644 edited y.txt)" "$(_t4_edit main rm - y.txt)"
    _t4_refused "and overlaps it: y.txt changed on both sides since $(_t4_mb12 "$_t4_b")"
  }
  _f_t4_mode() {   # main chmods z.sh, the PR edits it: z.sh named
    _t4_pgo "$1" mode
    _t4_refused "and overlaps it: z.sh changed on both sides since $(_t4_mb12 "$_p51_b")"
  }
  _f_t4_modeonly() {   # the PR's only change is a mode bit: it lands, and approved-patch is the M line with both modes, hashed here
    _t4_pgo "$1" modeonly
    _t4_landed || return 1
    _t4_mbl="$(git -C "$LOA" rev-parse "$_p51_b:m.sh")"
    _t4_want="$(printf ':100644 100755 %s %s M\000m.sh\000' "$_t4_mbl" "$_t4_mbl" | _t4_sha)"
    [ "$(_t4_patch)" = "$_t4_want" ]
  }
  _f_t4_same() {   # main already made the PR's exact change to x.txt
    _t4_base "$1" 100644 a x.txt
    _t4_go "$1" "$(_t4_edit pr 100644 b x.txt)" "$(_t4_edit main 100644 b x.txt)"
    _t4_both
  }
  _f_t4_superset() {   # a 50-line x.txt: main adds hunk A at line 2, the PR adds A there and B at line 45; the merge itself is clean
    _t4_base "$1" 100644 "$(_t4_x50 "" "")" x.txt
    _t4_su_pr="$(_t4_edit pr 100644 "$(_t4_x50 A B)" x.txt)"; _t4_su_mn="$(_t4_edit main 100644 "$(_t4_x50 A "")" x.txt)"
    git -C "$LOA" merge-tree --write-tree "$_t4_su_mn" "$_t4_su_pr" >/dev/null 2>&1 || { echo "FAIL: $1: the fixture's merge-tree did not exit 0, so the cell would refuse for a conflict"; return 1; }
    _t4_go "$1" "$_t4_su_pr" "$_t4_su_mn"
    _t4_both
  }
  _f_t4_dirren() {   # main renames docs/a/ to docs/b/, the PR adds docs/a/new.md: no shared path, refused by O2 (merge-tree non-zero)
    _t4_pgo "$1" dirren
    _t4_refused "and the merge cannot be predicted: merge-tree --write-tree exited "
  }
  _t4_live1() {   # <name> <pr path> <main path> -> both add a live-set member: the live-set line, naming each side's members
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 p "$2")" "$(_t4_edit main 100644 m "$3")"
    _t4_refused "and the live set changed on both sides (PR: $2; main: $3)"
  }
  _f_t4_live() {   # six fixtures: .claude/, hooks/, .kit/, .github/workflows/ (different files each), the one-set cross pair; and the same file of scripts/promotion-verify.sh, which O1's exact rule refuses first
    _t4_bad=0
    _t4_live1 "$1-a" .claude/a.sh .claude/b.sh || _t4_bad=1
    _t4_live1 "$1-b" hooks/a hooks/b || _t4_bad=1
    _t4_live1 "$1-c" .kit/a.conf .kit/b.conf || _t4_bad=1
    _t4_live1 "$1-d" .github/workflows/a.yml .github/workflows/b.yml || _t4_bad=1
    _t4_base "$1-e"
    _t4_go "$1-e" "$(_t4_edit pr 100644 p scripts/promotion-verify.sh)" "$(_t4_edit main 100644 m scripts/promotion-verify.sh)"
    _t4_refused "and overlaps it: scripts/promotion-verify.sh changed on both sides since $(_t4_mb12 "$_t4_b")" || _t4_bad=1
    _t4_live1 "$1-f" .github/workflows/x.yml scripts/promotion-verify.sh || _t4_bad=1
    [ "$_t4_bad" = 0 ]
  }
  _f_t4_livesrc() {   # the PR changes scripts/gh-tls.sh (sourced by the gate), main changes scripts/promotion-verify.sh: refused with the live-set clause
    _t4_live1 "$1" scripts/gh-tls.sh scripts/promotion-verify.sh
  }
  _f_t4_liveactions() {   # the PR changes a file under .github/actions/ (run by the workflows), main changes .claude/hooks/x: refused with the live-set clause
    _t4_live1 "$1" .github/actions/a/action.yml .claude/hooks/x
  }
  _f_t4_foldlive() {   # the PR adds .CLAUDE/hooks/x, main adds .claude/settings.x: the rule reads the folded paths
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 p .CLAUDE/hooks/x)" "$(_t4_edit main 100644 m .claude/settings.x)"
    _t4_refused "and the live set changed on both sides (PR: .claude/hooks/x; main: .claude/settings.x)"
  }
  _f_t4_foldattr() {   # main adds .GitAttributes, the PR is disjoint: the attributes rule reads the folded path
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 f feat.txt)" "$(_t4_edit main 100644 x .GitAttributes)"
    _t4_refused "and an attributes file changed on one side (.gitattributes): the other side's approved bytes would check out or export under attributes nobody approved them under"
  }
  _f_t4_relative() {   # a local diff.relative=true and land run from a subdirectory. Fixture 1: the overlap is outside it and is still named. Fixture 2: disjoint, and approved-patch is the A line hashed here
    _t4_base "$1-a" 100644 base x.txt; git -C "$LOA" config diff.relative true
    _t4_subgo "$1-a" "$(_t4_edit pr 100644 pr x.txt)" "$(_t4_edit main 100644 main x.txt)"
    _t4_refused "and overlaps it: x.txt changed on both sides since $(_t4_mb12 "$_t4_b")" || return 1
    _t4_base "$1-b" 100644 base x.txt; git -C "$LOA" config diff.relative true
    _t4_subgo "$1-b" "$(_t4_edit pr 100644 f feat.txt)" "$(_t4_edit main 100644 n newer.txt)"
    _t4_landed || return 1
    _t4_fb="$(git -C "$LOA" rev-parse "$_l1_h:feat.txt")"
    _t4_want="$(printf ':000000 100644 %s %s A\000feat.txt\000' "$_t4_z40" "$_t4_fb" | _t4_sha)"
    [ "$(_t4_patch)" = "$_t4_want" ]
  }
  _t4_subgo() {   # <name> <pr-commit> <main-commit> -> _t4_go, with land run from a subdirectory of the clone
    _t4_push "$2" "$3"; _lease_on "$1"; _t4_ms="$(_mkmerge none)"
    mkdir -p "$LOA/sub"; _t4_loa="$LOA"; LOA="$LOA/sub"
    _dland "$_t4_ms" "$_l1_h" "branch/$1"; LOA="$_t4_loa"; _l1_ran
  }
  _f_t4_attr() {   # main adds docs/.gitattributes (any depth), the PR is disjoint
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 f feat.txt)" "$(_t4_edit main 100644 x docs/.gitattributes)"
    _t4_refused "and an attributes file changed on one side (docs/.gitattributes)"
  }
  _f_t4_gitmodules() {   # the PR changes .gitmodules, main is disjoint
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 "$(printf '[submodule "s"]\n\tpath = s\n\turl = ./s')" .gitmodules)" "$(_t4_edit main 100644 n newer.txt)"
    _t4_refused "and an attributes file changed on one side (.gitmodules)"
  }
  _f_t4_lfs() {   # main adds .lfsconfig, the PR is disjoint
    _t4_base "$1"
    _t4_go "$1" "$(_t4_edit pr 100644 f feat.txt)" "$(_t4_edit main 100644 '[lfs]' .lfsconfig)"
    _t4_refused "and an attributes file changed on one side (.lfsconfig)"
  }
  _f_t4_subign() {   # the base's .gitmodules says ignore=all (and the clone's diff.ignoreSubmodules=all): the gitlink move is still in the listing, so in approved-patch (hashed here)
    _p51_fx "$1" subign; _lease_on "$1"; git -C "$LOA" config diff.ignoreSubmodules all
    _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
    git -C "$LOA" config --unset diff.ignoreSubmodules
    _t4_landed || return 1
    _t4_want="$(printf ':160000 160000 %s %s M\000sub\000' "$_p51_g1" "$_p51_g2" | _t4_sha)"
    [ "$(_t4_patch)" = "$_t4_want" ]
  }
  _f_t4_order() {   # a local diff.orderFile that puts b.txt before a.txt: approved-patch is still the listing in path order, hashed here
    _t4_base "$1"; printf 'b.txt\na.txt\n' > "$LO/order.txt"; git -C "$LOA" config diff.orderFile "$LO/order.txt"
    _t4_go "$1" "$(_t4_edit pr 100644 a a.txt 100644 b b.txt)" "$(_t4_edit main 100644 n newer.txt)"
    _t4_landed || return 1
    _t4_ba="$(git -C "$LOA" rev-parse "$_l1_h:a.txt")"; _t4_bb="$(git -C "$LOA" rev-parse "$_l1_h:b.txt")"
    _t4_want="$( { printf ':000000 100644 %s %s A\000a.txt\000' "$_t4_z40" "$_t4_ba"; printf ':000000 100644 %s %s A\000b.txt\000' "$_t4_z40" "$_t4_bb"; } | _t4_sha )"
    [ "$(_t4_patch)" = "$_t4_want" ]
  }
  _f_t4_xcross() {   # H and origin's tip have two merge bases
    _t4_pgo "$1" crisscross
    _t4_refused "and several merge bases (a criss-cross history): the overlap test needs exactly one"
  }
  _f_t4_unread() {   # the head's GRANDPARENT object is gone from the clone (the head and its parent still read), so the merge base cannot be read: refused, nothing recorded
    _t4_base "$1"
    _t4_q="$(_t4_edit grandparent 100644 q q.txt)"
    _p51_begin "$LOA" "$_t4_q"; _p51_put "$LOA" 100644 p p.txt; _t4_p="$(_p51_commit "$LOA" parent "$_t4_q")"
    _p51_begin "$LOA" "$_t4_p"; _p51_put "$LOA" 100644 f feat.txt; _t4_h="$(_p51_commit "$LOA" feat "$_t4_p")"
    _t4_push "$_t4_h" "$(_t4_edit main 100644 n newer.txt)"
    rm -f "$LOA/.git/objects/$(printf '%s' "$_t4_q" | cut -c1-2)/$(printf '%s' "$_t4_q" | cut -c3-)"
    _lease_on "$1"; _dland "$(_mkmerge none)" "$_l1_h" "branch/$1"; _l1_ran
    _t4_refused "and the overlap test could not run (unreadable: the merge base could not be read)"
  }
  _f_t4_mtfail() {   # a git whose merge-tree --write-tree exits 129 (as before 2.38): refused, naming it, never read as a clean merge
    _t4_base "$1"; _t4_push "$(_t4_edit pr 100644 f feat.txt)" "$(_t4_edit main 100644 n newer.txt)"
    _lease_on "$1"; _t4_ms="$(_mkmerge none)"; _og_real="$(command -v git)"; _og="$D/oldgit-t4-$1"; mkdir -p "$_og"
    printf '#!/bin/sh\ncase "$*" in\n  *merge-tree*--write-tree*) echo "git: merge-tree: unknown option" >&2; exit 129 ;;\nesac\nexec "%s" "$@"\n' "$_og_real" > "$_og/git"
    chmod +x "$_og/git"; _og_path="$PATH"; PATH="$_og:$PATH"
    _dland "$_t4_ms" "$_l1_h" "branch/$1"; PATH="$_og_path"; _l1_ran
    _t4_refused "and the merge cannot be predicted: merge-tree --write-tree exited 129 (a conflict, a directory-rename conflict, or a git older than 2.38, which has no --write-tree)"
  }
  _j323 L1151-OVL _f_t4_ovl - "dial on, a behind head whose files overlap main's (both changed x.txt): land refuses with O1's own line naming x.txt, nothing recorded or merged"
  _j323 L1151-OVL-CASE _f_t4_ovlcase - "main adds Foo.txt and the PR foo.txt: refused, O1's line names the folded path foo.txt"
  _j323 L1151-NONASCII _f_t4_nonascii - "main adds an NFC path and the PR its NFD spelling: refused with O1's non-ASCII line"
  _j323 L1151-REN _f_t4_ren - "a rename the other side edited is refused naming a.txt; a rename on a disjoint main lands and approved-patch is the D plus A sha256 computed independently (renames off)"
  _j323 L1151-DEL _f_t4_del - "main deletes y.txt and the PR edits it: refused, O1's line names y.txt"
  _j323 L1151-MODE _f_t4_mode - "main chmods z.sh and the PR edits it: refused, O1's line names z.sh"
  _j323 L1151-MODEONLY _f_t4_modeonly - "a PR whose only change is a mode bit on a path main did not touch lands, and approved-patch is the M line with both modes"
  _j323 L1151-SAME _f_t4_same - "main already made the PR's exact change to x.txt: refused (O1's line)"
  _j323 L1151-SUPERSET _f_t4_superset - "main adds hunk A at line 2 and the PR adds A there plus B at line 45 (merge-tree exits 0 on it): refused (O1's line)"
  _j323 L1151-DIRREN _f_t4_dirren - "main renames docs/a/ to docs/b/ and the PR adds docs/a/new.md: no shared path, refused by O2 (merge-tree non-zero under directoryRenames=conflict)"
  _j323 L1151-LIVE _f_t4_live - "both sides under .claude/, hooks/, .kit/ or .github/workflows/ (different files) and the cross pair (a workflow on one side, scripts/promotion-verify.sh on the other) are refused with the live-set line; the same scripts/promotion-verify.sh on both sides is refused by O1's exact rule first"
  _j323 L1151-LIVE-SRC _f_t4_livesrc - "the PR changes scripts/gh-tls.sh (sourced by the gate) and main scripts/promotion-verify.sh: refused with the live-set line naming each side's member"
  _j323 L1151-LIVE-ACTIONS _f_t4_liveactions - "the PR changes a file under .github/actions/ and main .claude/hooks/x: refused with the live-set line naming each side's member"
  _j323 L1151-FOLDLIVE _f_t4_foldlive - "the PR adds .CLAUDE/hooks/x and main .claude/settings.x: refused with the live-set line, the rule reading folded paths"
  _j323 L1151-FOLDATTR _f_t4_foldattr - "main adds .GitAttributes: refused with the attributes line, the rule reading the folded path"
  _j323 L1151-RELATIVE _f_t4_relative - "with a local diff.relative=true, land run from a subdirectory still names an overlap outside it, and approved-patch equals the top-level value"
  _j323 L1151-ATTR _f_t4_attr - "main adds docs/.gitattributes (any depth) on a disjoint PR: refused with the attributes line"
  _j323 L1151-GITMODULES _f_t4_gitmodules - "a PR that changes .gitmodules on a disjoint main is refused with the attributes line"
  _j323 L1151-LFS _f_t4_lfs - "main adds .lfsconfig on a disjoint PR: refused with the attributes line"
  _j323 L1151-SUBIGN _f_t4_subign - "with .gitmodules ignore=all and diff.ignoreSubmodules=all, a gitlink move is still in the listing: the head lands and approved-patch holds the gitlink M line"
  _j323 L1151-ORDER _f_t4_order - "a local diff.orderFile that reverses two added paths does not change approved-patch: the head lands with the path-ordered listing's sha256"
  _j323 L1151-XCROSS _f_t4_xcross - "a head and a tip with two merge bases (a criss-cross) are refused, naming several merge bases"
  _j323 L1151-UNREAD _f_t4_unread - "a head whose parent object is not in the clone (no readable merge base) is refused as unreadable, nothing recorded"
  _j323 L1151-MTFAIL _f_t4_mtfail - "a git whose merge-tree --write-tree exits 129 is refused naming the git 2.38 need, never read as a clean merge"
  _j323 M1151-O1 _f_t4_ovl '/MUT-1151-O1$/ s#if \[ -s "\$_o1_d/both" \]#if false#' "O1's path test off: the overlap is no longer refused by O1's line (O2 alone refuses with another)"
  _j323 M1151-FOLD _f_t4_ovlcase '/MUT-1151-FOLD$/ s/ | LC_ALL=C tr .A-Z. .a-z.//' "dropping the lower-case fold sees foo.txt and Foo.txt as two paths and lands the head"
  _j323 M1151-NONASCII _f_t4_nonascii '/MUT-1151-NONASCII/ s/if \[ "\$_o1_a" != 0 \] && \[ "\$_o1_b" != 0 \]/if false/' "the non-ASCII rule off lands an NFC and NFD pair as two distinct paths"
  _j323 M1151-RENAMES _f_t4_ren '/MUT-1151-RENAMES/ { s/ -c diff\.renames=false//; s/ --no-renames//; }' "letting git detect renames hashes an R line, not the D plus A the cell computes"
  _j323 M1151-RELATIVE _f_t4_relative '/MUT-1151-RELATIVE/ { s/ -C "\$ROOT"//; s/ --no-relative//; }' "without -C ROOT and --no-relative a local diff.relative hides a path outside the subdirectory from both listings"
  _j323 M1151-FOLDLIVE _f_t4_foldlive '/MUT-1151-FOLDLIVE/ { /a-z/ { p; s/ | LC_ALL=C tr .A-Z. .a-z.//; s/> "\$2"/> "$2.u"/; }; s#/prp"#/prp.u"#g; s#/mnp"#/mnp.u"#g; }' "the live-set rule reading unfolded paths lets .CLAUDE/hooks/x pass beside .claude/settings.x"
  _j323 M1151-FOLDATTR _f_t4_foldattr '/MUT-1151-FOLDLIVE/ { /a-z/ { p; s/ | LC_ALL=C tr .A-Z. .a-z.//; s/> "\$2"/> "$2.u"/; }; s#/prp"#/prp.u"#g; s#/mnp"#/mnp.u"#g; }' "the attributes rule reading unfolded paths lets .GitAttributes pass"
  _j323 M1151-LIVEONE _f_t4_live '/MUT-1151-LIVEONE/ s#^\( *\)if \[ -s "\$_o1_d/lp" \] && \[ -s "\$_o1_d/lm" \]; then#\1LC_ALL=C sed "s,/.*,," "$_o1_d/lp" | LC_ALL=C sort -u > "$_o1_d/xa"; LC_ALL=C sed "s,/.*,," "$_o1_d/lm" | LC_ALL=C sort -u > "$_o1_d/xb"; if [ -n "$(LC_ALL=C comm -12 "$_o1_d/xa" "$_o1_d/xb")" ]; then#' "judging the live set per top-level directory lets the cross pair (.github/workflows beside scripts/) pass"
  _T4_O1OFF=1
  _j323 M1151-O2 _f_t4_superset '/MUT-1151-O1$/ s#if \[ -s "\$_o1_d/both" \]#if false#; /MUT-1151-O2$/ s#if \[ "\$_o2_h" != "\$PV_OV_PATCH" \]#if false#' "with O1 and O2's patch compare both off, main's hunk A plus the PR's A and B lands (O1 alone off is refused by O2's own line)"
  _j323 M1151-O2-SAME _f_t4_same '/MUT-1151-O1$/ s#if \[ -s "\$_o1_d/both" \]#if false#; /MUT-1151-O2$/ s#if \[ "\$_o2_h" != "\$PV_OV_PATCH" \]#if false#' "with O1 and O2's patch compare both off, a change main already made lands"
  _j323 M1151-OLDSIDE _f_t4_superset '/MUT-1151-O1$/ s#if \[ -s "\$_o1_d/both" \]#if false#; /MUT-1151-OLDSIDE/ s/ --raw -z/ --name-status -z/' "a listing without the old side (status and path only) sees B to T equal to MB to H, so the superset lands"
  _T4_O1OFF=
  _j323 M1151-LIVESET _f_t4_live '/MUT-1151-LIVESET/ s#if \[ -s "\$_o1_d/lp" \] && \[ -s "\$_o1_d/lm" \]#if false#' "the live-set rule off lands every live-set pair"
  _j323 M1151-LIVESRC _f_t4_livesrc '/MUT-1151-LIVESRC/ s/|gh-tls//' "dropping scripts/gh-tls.sh from the live set lets a PR that changes it land beside main's change to scripts/promotion-verify.sh"
  _j323 M1151-LIVEACT _f_t4_liveactions '/MUT-1151-LIVEACT/ s#|\\\.github/actions/##' "dropping .github/actions/ from the live set lets a PR that changes a file there land beside main's change under .claude/"
  _j323 M1151-ATTR _f_t4_attr '/MUT-1151-ATTR/ s#if \[ -s "\$_o1_d/ap" \] || \[ -s "\$_o1_d/am" \]#if false#' "the attributes rule off lands a head beside main's docs/.gitattributes"
  _j323 M1151-SUBIGN _f_t4_subign '/MUT-1151-SUBIGN/ { s/ -c diff\.ignoreSubmodules=none//; s/ --ignore-submodules=none//; }' "without the ignore-submodules=none pins the clone's ignore=all hides the gitlink move: an empty listing, no patch to land"
  _j323 M1151-XCROSS _f_t4_xcross '/MUT-1151-XCROSS/ s#_pv_ov_say .*return 1 ;;#_xo_mbs="${_xo_mbs%%"$_xo_nl"*}" ;;#' "taking the first of several merge bases judges the head against the wrong base"
  _j323 M1151-UNREAD _f_t4_unread '/MUT-1151-UNREAD/ s/return 2 ;;/PV_OV_MB="$_xo_b"; return 0 ;;/' "an unreadable merge base read as up to date is no longer refused as unreadable: the cell kills on the clause text only (land still refuses through the belt, so the head does not land)"

  # =====================================================================================
  # SWAS-1151 PR 1, task 5: step 4d (main re-read under the lease: merge base, red-main leg, overlap test against the moved tip) and step 5b's PATCH form (the landed squash found
  # by walking first-parent history back to B1, its patch compared with the approved patch, both recomputed). Each cell is a dial-on, leased land of a behind head through the real
  # step 0f. The "lease-take stub" (_lease_hook) force-pushes a commit to origin's main when the lease is taken, so B1 is not B0; the merge stubs (_mkmerge) act on origin after that.
  # Cells: L1151-RACE-DISJ -RACE-UNVIS -RACE-OVL -RACE-FORCE -RACE-OUTSIDE -RACE-AFTER -POST-HUNK -POST-EXTRAPATH -POST-MODE -POST-LINK -POST-GITLINK -POST-FAR -REDMAIN-4D.
  # Mutants M1151-REREAD -MBEQ -POST -POSTOLD -POSTBASE -POSTWALK -REDMAIN4D, each a sed on a line tagged MUT-1151-<NAME> at its END (so -POST does not also match -POSTOLD).
  # =====================================================================================
  _t5_fx() {   # <name> -> a dial-on behind head (_l1_h), the lease stub in place; _t3_tip = origin's tip B0, LOSHA = the merge base
    _t3_fx "$1"
  }
  _t5_child() {   # <path> <text> -> a commit adding <text> at <path> on top of B0 (not pushed): the commit the lease-take stub makes origin's tip
    _p51_begin "$LOA" "$_t3_tip"; _p51_put "$LOA" 100644 "$2" "$1"; _p51_commit "$LOA" "main moves: $1" "$_t3_tip"
  }
  _t5_land() {   # <merge stub variant> -> one dial-on, leased land of the behind head; sets _ldc, _ld_out
    _dland "$(_mkmerge "$1")" "$_l1_h" "branch/t5"; _l1_ran
  }
  _t5_ok() { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h"; }   # landed, the GO note on origin
  _t5_has() { printf '%s' "$_ld_out" | grep -qF -e "$1"; }
  _t5_refused() {   # <clause> -> step 4d refused: rc 1, the merge stub never ran, the GO note IS on origin, the harmless-record tail and the cell's own clause in the output
    [ "$_ldc" = 1 ] && [ ! -f "$LAND_MARK" ] && onote "$_l1_h" && _t5_has 'The GO note IS recorded and the land record is harmless' && _t5_has "$1"
  }
  _t5_post() {   # <name> <variant> -> a land whose merge stub squashes the head plus <variant>'s extra; main did not move under the lease. rc 3, the mismatch line, merged and recorded
    _t5_fx "$1"; _t5_land "$2"
    [ "$_ldc" = 3 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h" \
      && _t5_has "SHIPPED != APPROVED: the landed squash's patch is not the approved patch" && ! _t5_has 'UNVERIFIED: B1'
  }
  _f_t5_racedisj() {   # main moves to a disjoint B1 under the lease: 4d re-checks against B1 and lands; C^1 is B1, so no moved line; 5b finds C and passes
    _t5_fx "$1"; _t5_b1="$(_t5_child b1.txt b1)"; _lease_hook "$_t5_b1"; _t5_land sq
    _t5_ok && _t5_has "origin's main moved from $(_t4_mb12 "$_t3_tip") to $(_t4_mb12 "$_t5_b1") under the land lease; the merge base, the red-main leg and the overlap test were run again against the new tip and hold" \
      && _t5_has 'carries exactly the approved patch' && ! _t5_has 'main moved between the re-read and the merge' && ! _t5_has 'SHIPPED != APPROVED' \
      && [ "$(git --git-dir="$LO/remote.git" rev-parse refs/heads/main^)" = "$_t5_b1" ]
  }
  _f_t5_raceunvis() {   # as RACE-DISJ, but the merge stub merges nothing visible: the tip is B1, the reference, so 5b says UNVERIFIED and exits 0 (not rc 3)
    _t5_fx "$1"; _t5_b1="$(_t5_child b1.txt b1)"; _lease_hook "$_t5_b1"; _t5_land none
    _t5_ok && _t5_has 'has not moved since the re-read, so the post-merge patch check is UNVERIFIED here' \
      && ! _t5_has 'SHIPPED != APPROVED' && ! _t5_has 'UNVERIFIED: B1'
  }
  _f_t5_raceovl() {   # main moves to a B1 that touches the PR's own path: refused at 4d, naming it; the merge stub never ran
    _t5_fx "$1"; _t5_b1="$(_t5_child feat.txt other)"; _lease_hook "$_t5_b1"; _t5_land none
    _t5_refused "and the head is behind the new tip and overlaps it: feat.txt changed on both sides since $(_t4_mb12 "$LOSHA")" \
      && _l1250_route && _l1250_noflag   # SWAS-1250 (L1250-WORDS): the lease-moved refusal names the clone route, never the retired flag
  }
  _f_t5_raceforce() {   # main is force-pushed to a commit off the merge base's parent, so the head's merge base with the new tip is not the record's: refused at 4d, "history changed"
    _t5_fx "$1"; _t5_x="$(git -C "$LOA" rev-parse "$LOSHA^")"
    _p51_begin "$LOA" "$_t5_x"; _p51_put "$LOA" 100644 force c.txt; _t5_b1="$(_p51_commit "$LOA" "force-pushed main" "$_t5_x")"
    _lease_hook "$_t5_b1"; _t5_land none
    _t5_refused "and main's history changed under the land: the merge base of the head and the new tip is no longer $(_t4_mb12 "$LOSHA")"
  }
  _f_t5_raceoutside() {   # an outside merge B2 lands first (disjoint), then the squash lands on it: 5b finds C, passes, and prints the moved line
    _t5_fx "$1"; _t5_land b2-then-sq
    _t5_ok && _t5_has 'carries exactly the approved patch' && _t5_has 'land: main moved between the re-read and the merge; the landed tree was not predicted here and main CI grades it' \
      && ! _t5_has 'SHIPPED != APPROVED'
  }
  _f_t5_raceafter() {   # the squash lands, then a disjoint commit goes on top: 5b's walk finds C below the tip and passes (no false rc 3)
    _t5_fx "$1"; _t5_land sq-then-b3
    _t5_ok && _t5_has 'carries exactly the approved patch' && ! _t5_has 'SHIPPED != APPROVED' && ! _t5_has 'UNVERIFIED: B1'
  }
  _f_t5_posthunk() { _t5_post "$1" sq+hunk; }   # the squash plus one more hunk in feat.txt
  _f_t5_postextrapath() { _t5_post "$1" sq+path; }   # plus one extra path
  _f_t5_postmode() { _t5_post "$1" sq+mode; }   # plus a mode flip on a touched path
  _f_t5_postlink() { _t5_post "$1" sq+link; }   # plus an extra symlink
  _f_t5_postgitlink() { _t5_post "$1" sq+gitlink; }   # plus an extra gitlink
  _f_t5_postfar() {   # the squash, then 21 commits on top: B1 is out of reach of the 20-commit walk, so UNVERIFIED (not SHIPPED != APPROVED) and rc 3 still
    _t5_fx "$1"; _t5_land sq-then-21
    [ "$_ldc" = 3 ] && [ -f "$LAND_MARK" ] && onote "$_l1_h" \
      && _t5_has "UNVERIFIED: B1 $(_t4_mb12 "$_t3_tip") is not within 20 first-parent commits of origin's new tip, so the landed squash could not be found" && ! _t5_has 'SHIPPED != APPROVED'
  }
  _f_t5_redmain4d() {   # green at 0f; main's tip is unmoved, but its push run reads failed at 4d: refused at 4d with the red-main line
    _t5_fx "$1"; LGH_MAIN=redat4d; _t5_land none; LGH_MAIN=""
    _t5_refused "main's latest graded CI run (103, on $(_t4_mb12 "$_t3_tip")) is failure; while main is red only an up-to-date head lands (catch up, or land the revert)."
  }
  _j323 L1151-RACE-DISJ _f_t5_racedisj - "main moves to a disjoint commit under the lease: step 4d runs the checks again against the new tip, the head lands onto it, and 5b finds the squash by its patch with no moved line"
  _j323 L1151-RACE-UNVIS _f_t5_raceunvis - "main moved under the lease and the merge stub merges nothing visible: 5b's reference is the re-read tip, so it prints UNVERIFIED and exits 0, not rc 3"
  _j323 L1151-RACE-OVL _f_t5_raceovl - "main moves under the lease to a commit that touches the PR's own path: refused at step 4d with the overlap cause, the merge stub never runs"
  _j323 L1151-RACE-FORCE _f_t5_raceforce - "main is force-pushed so the head's merge base with the new tip changes: refused at step 4d, 'main's history changed under the land', the merge stub never runs"
  _j323 L1151-RACE-OUTSIDE _f_t5_raceoutside - "an outside disjoint merge lands before the squash: the head lands, 5b passes and prints the 'main moved between the re-read and the merge' line"
  _j323 L1151-RACE-AFTER _f_t5_raceafter - "a disjoint commit lands on top of the squash: 5b's walk finds the squash below the tip and passes, with no false rc 3"
  _j323 L1151-POST-HUNK _f_t5_posthunk - "the landed squash carries one more hunk than the approved patch: rc 3, SHIPPED != APPROVED with the patch line (the merge happened)"
  _j323 L1151-POST-EXTRAPATH _f_t5_postextrapath - "the landed squash carries one extra path: rc 3 and the patch line"
  _j323 L1151-POST-MODE _f_t5_postmode - "the landed squash flips the mode of a touched path: rc 3 and the patch line"
  _j323 L1151-POST-LINK _f_t5_postlink - "the landed squash carries an extra symlink: rc 3 and the patch line"
  _j323 L1151-POST-GITLINK _f_t5_postgitlink - "the landed squash carries an extra gitlink: rc 3 and the patch line"
  _j323 L1151-POST-FAR _f_t5_postfar - "21 commits land on top of the squash, so B1 is beyond the 20-commit walk: the UNVERIFIED out-of-reach line and rc 3, not SHIPPED != APPROVED"
  _j323 L1151-REDMAIN-4D _f_t5_redmain4d - "main's push run is green at step 0f and failed at step 4d: refused at 4d with the red-main line, the merge stub never runs"
  _j323 M1151-REREAD _f_t5_raceovl '/MUT-1151-REREAD$/ s/\[ "\$PV_LAND_BEHIND" = 1 ]/false/' "without step 4d the overlap that appeared on main under the lease is not seen and the head lands"
  _j323 M1151-MBEQ _f_t5_raceforce '/MUT-1151-MBEQ$/ s/if \[ "\$_l4d_mb" != "\$PV_LAND_MB" ]; then/if false; then/' "without the merge-base equality a force-pushed main is judged on a new merge base and the head lands"
  _j323 M1151-POST _f_t5_posthunk '/MUT-1151-POST$/ s/\[ "\$_po_got" = "\$3" ]/true/' "without the patch compare a squash carrying an extra hunk passes 5b"
  _j323 M1151-POSTOLD _f_t5_postmode '/MUT-1151-POSTOLD$/ s#pv_rawsha "\$1" "\$2"#git --no-replace-objects -C "$ROOT" diff --name-only "$1" "$2" | pv_sha256#' "a listing without modes and blob ids (paths only) passes a squash that flips a mode"
  _j323 M1151-POSTBASE _f_t5_raceunvis '/MUT-1151-POSTBASE$/ s/"\$_land_b1"/"$_land_base"/' "taking B0 as 5b's reference reads the moved tip as the merge and reports a false rc 3"
  _j323 M1151-POSTWALK _f_t5_raceafter '/MUT-1151-POSTWALK$/ s/ -n 21 / -n 1 /' "reading only the new tip (no walk) misses the squash below a later commit and reports a false rc 3"
  _j323 M1151-REDMAIN4D _f_t5_redmain4d '/MUT-1151-REDMAIN4D$/ s|^.*$|  true|' "running the red-main leg at step 0f only lands a head while main's run went red under the lease"

  # =====================================================================================
  # SWAS-1217: land reads the tip it named (origin's ls-remote sha), never the checkout's shared FETCH_HEAD. A PATH-shim git runs the real git and, only after a successful
  # `fetch --refmap=` whose last argument ends in refs/heads/main, overwrites the checkout's FETCH_HEAD with an unpushed decoy commit (the concurrent fetch of another lane). The merge
  # stub's own `-C <clone> fetch -q origin main` and the notes fetch do not match the filter. Cells: L1217-FHRACE -SHIPPED-REAL (serial, step 5b) -BEHIND-FHRACE -BEHIND-SHIPPED-REAL
  # (behind land: step 4d's re-read and 5b's patch form). Mutants M1217-FH -SELF -REREAD -POSTPATCH, each a sed on a line tagged MUT-1217-<NAME> at its END.
  # =====================================================================================
  _t1217_sfx() {   # <name> -> a serial land fixture: _l1_h is one commit above origin's tip (feat adds feat.txt; not pushed), the clone back on the trunk
    mkorigin "$1"; rm -f "$LAND_MARK"
    ( cd "$LOA" && git checkout -q -b feat && printf 'f\n' > feat.txt && git add feat.txt && git commit -qm feat-head \
        && git checkout -q "$LOTRUNK" ) >/dev/null 2>&1
    _l1_h="$(git -C "$LOA" rev-parse feat)"
  }
  _t1217_shim() {   # <name> -> _t1217_d (an unpushed decoy commit off LOSHA, a tree no origin tip has) and PATH carrying the shim git; _t1217_path is the PATH to restore
    _p51_begin "$LOA" "$LOSHA"; _p51_put "$LOA" 100644 decoy decoy.txt; _t1217_d="$(_p51_commit "$LOA" decoy "$LOSHA")"
    _t1217_gs="$D/t1217git-$1"; rm -rf "$_t1217_gs"; mkdir -p "$_t1217_gs"; rm -f "$D/t1217-fired"
    printf '%s\n' '#!/bin/sh' "real='$(command -v git)'" "fh='$(cd "$LOA" && pwd -P)/.git/FETCH_HEAD'" "decoy='$_t1217_d'" "fired='$(cd "$D" && pwd -P)/t1217-fired'" > "$_t1217_gs/git"
    cat >> "$_t1217_gs/git" <<'EOF'
"$real" "$@"
rc=$?
if [ "$rc" = 0 ]; then
  case " $* " in
    *" fetch --refmap= "*)
      for last in "$@"; do :; done
      case "$last" in
        *refs/heads/main)
          printf '%s\t\tdecoy\n' "$decoy" > "$fh"
          : > "$fired" ;;
      esac ;;
  esac
fi
exit "$rc"
EOF
    chmod +x "$_t1217_gs/git"; _t1217_path="$PATH"; PATH="$_t1217_gs:$PATH"
  }
  _t1217_land() {   # <merge stub variant> -> a serial land (no lease) under the shim; PATH restored; sets _ldc, _ld_out
    lland "$(_mkmerge "$1")" "$_l1_h" control-plane "branch/t1217"; PATH="$_t1217_path"; _l1_ran
  }
  _f_t1217_fhrace() {   # serial land, a decoy written to FETCH_HEAD after land's fetch: the tip origin named is read, so the matching merge lands rc 0, no SHIPPED != APPROVED
    _t1217_sfx "$1"; _t1217_shim "$1"; _t1217_land sq
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && [ -f "$D/t1217-fired" ] && onote "$_l1_h" && ! _t5_has 'SHIPPED != APPROVED' && ! _t5_has 'could not be fetched'
  }
  _f_t1217_shipped_real() {   # serial land of a squash with an extra hunk, the decoy in FETCH_HEAD: rc 3, and the line names the REAL tip's tree, never the decoy's
    _t1217_sfx "$1"; _t1217_shim "$1"; _t1217_land sq+hunk
    _t1217_rt="$(git --git-dir="$LO/remote.git" rev-parse 'refs/heads/main^{tree}')"; _t1217_dt="$(git -C "$LOA" rev-parse "$_t1217_d^{tree}")"
    [ "$_ldc" = 3 ] && [ -f "$LAND_MARK" ] && [ -f "$D/t1217-fired" ] && onote "$_l1_h" && [ -n "$_t1217_rt" ] && [ "$_t1217_rt" != "$_t1217_dt" ] \
      && _t5_has "SHIPPED != APPROVED: origin's main tree after the merge ($_t1217_rt) is not the land record's landed-tree" && ! _t5_has "$_t1217_dt"
  }
  _f_t1217_behind_fhrace() {   # main moves under the lease (RACE-DISJ) with the decoy written after each of land's behind-path fetches: 4d and 5b's patch form still pass
    _t5_fx "$1"; _t5_b1="$(_t5_child b1.txt b1)"; _lease_hook "$_t5_b1"
    _t1217_shim "$1"; _t5_land sq; PATH="$_t1217_path"
    _t5_ok && [ -f "$D/t1217-fired" ] \
      && _t5_has "origin's main moved from $(_t4_mb12 "$_t3_tip") to $(_t4_mb12 "$_t5_b1") under the land lease; the merge base, the red-main leg and the overlap test were run again against the new tip and hold" \
      && _t5_has 'carries exactly the approved patch' && ! _t5_has 'SHIPPED != APPROVED' && ! _t5_has 'LAND REFUSED' && ! _t5_has 'UNVERIFIED: B1'
  }
  _f_t1217_behind_shipped_real() {   # a behind land of a squash with an extra hunk, the decoy in FETCH_HEAD: rc 3 with the patch mismatch line (the decoy hides nothing)
    _t5_fx "$1"; _t1217_shim "$1"; _t5_land sq+hunk; PATH="$_t1217_path"
    [ "$_ldc" = 3 ] && [ -f "$LAND_MARK" ] && [ -f "$D/t1217-fired" ] && onote "$_l1_h" \
      && _t5_has "SHIPPED != APPROVED: the landed squash's patch is not the approved patch" && ! _t5_has 'UNVERIFIED: B1'
  }
  _j323 L1217-FHRACE _f_t1217_fhrace - "serial land, a decoy commit written to FETCH_HEAD after land's fetch: step 5b reads the tip origin named, the matching merge lands rc 0 with no SHIPPED != APPROVED"
  _j323 L1217-SHIPPED-REAL _f_t1217_shipped_real - "serial land of a squash carrying an extra hunk, with the decoy in FETCH_HEAD: rc 3, the SHIPPED != APPROVED line names origin's real tip tree and never the decoy's"
  _j323 L1217-BEHIND-FHRACE _f_t1217_behind_fhrace - "behind land, main moved under the lease, a decoy written to FETCH_HEAD after each fetch: step 4d and 5b's patch form read the sha origin named, rc 0, the squash carries exactly the approved patch"
  _j323 L1217-BEHIND-SHIPPED-REAL _f_t1217_behind_shipped_real - "behind land of a squash carrying an extra hunk, with the decoy in FETCH_HEAD: rc 3 and the patch mismatch line, the decoy hides nothing"
  _j323 M1217-FH _f_t1217_fhrace '/MUT-1217-FH$/ s/\${_land_ntip}^{tree}/FETCH_HEAD^{tree}/' "restoring the FETCH_HEAD tree read makes step 5b judge the decoy's tree: a matching merge reads SHIPPED != APPROVED, rc 3"
  _j323 M1217-SELF _f_t1217_shipped_real '/MUT-1217-FH$/ s/\${_land_ntip}^{tree}/${asha}^{tree}/' "reading the approved head's own tree makes the extra hunk read as matching: rc 0, no SHIPPED != APPROVED"
  _j323 M1217-REREAD _f_t1217_behind_fhrace '/MUT-1217-REREAD$/ s#_l4d_f="\$_l4d_b1"#_l4d_f="$(git --no-replace-objects -C "$ROOT" rev-parse -q --verify FETCH_HEAD^{commit} 2>/dev/null)"#' "restoring the FETCH_HEAD read at step 4d judges the decoy against B1: LAND REFUSED, rc 1"
  _j323 M1217-POSTPATCH _f_t1217_behind_fhrace '/MUT-1217-POSTPATCH$/ s#_pp_f="\$_pp_tip"#_pp_f="$(git --no-replace-objects -C "$ROOT" rev-parse -q --verify FETCH_HEAD^{commit} 2>/dev/null)"#' "restoring the FETCH_HEAD read in 5b's patch form walks the decoy's history, never reaching B1: UNVERIFIED, rc 3"

  # =====================================================================================
  # SWAS-1151 PR 1, task 6: `trace`'s fetch-free recomputing bind for a behind-disjoint land (design 4.4) and the end-to-end relief cell. A trunk commit binds a behind-disjoint land record
  # only when trace itself shows, from objects already present: a PR scope, H found by object id, H's tree = the GO's approved-tree, `merge-base --all H C^1` = the record's merge base,
  # and rawsha(MB, H) recomputed = rawsha(C^1, C). Each cell does a real dial-on, leased land (the merge stubs of _mkmerge act on origin), syncs origin's main and notes into the
  # clone, and runs `trace` there (the evidence leg runs against lgh's forge shim; its lines never change the exit code). Cells: L1151-DISJ -TRACE-HUNK -TRACE-MOVED -TRACE-FORGED
  # -TRACE-NOHEAD -TRACE-BYOID -TRACE-NOPR -TRACE-DECOY. Mutants M1151-TRACE -TRACERC -TRACENOH -TRACEFETCH -TRACENOPR -TRACEFIRST, each a sed on a line tagged MUT-1151-<NAME>.
  # =====================================================================================
  _t6_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
  _t6_land() { _dland "$(_mkmerge "$1")" "$_l1_h" "branch/t6"; _l1_ran; }   # <merge stub variant> -> one dial-on, leased land of the behind head (_l1_h)
  _t6_sync() { git -C "$LOA" fetch -q origin '+refs/heads/main:refs/remotes/origin/main' "+refs/notes/$LR2:refs/notes/$LR2" >/dev/null 2>&1; }   # origin's main and its notes ledger into the clone
  _t6_tip() { git -C "$1" rev-parse refs/remotes/origin/main; }
  _t6_trace() {   # <repo> <trace args...> -> LRC, LOUT of `trace` run there (PATH gets $_T6_PATH first when set); the operation ran when trace reached its own verdict
    _t6_d="$1"; shift; _t6_gh="$(lgh "$_l1_h" "solo maintainer")"
    if LOUT="$( cd "$_t6_d" && PATH="${_T6_PATH:+$_T6_PATH:}$_t6_gh:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" trace "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
    case "$LOUT" in *'syntax error'*|*'not found'*) return 0 ;; esac
    if { [ "$LRC" = 0 ] || [ "$LRC" = 1 ]; } && _opok; then _op323=0; fi
  }
  _t6_has() { printf '%s\n' "$LOUT" | grep -qF -e "$1"; }
  _t6_bound() { _t6_has "approved-sha: $(printf '%s' "$_l1_h" | cut -c1-12)" && _t6_has '(bound)'; }   # the commit printed as bound to the GO on _l1_h, through its land record
  _t6_note_parts() {   # -> _t6_go (the GO record paragraph) and _t6_lr (the land record paragraph) of the local note on _l1_h
    _t6_note="$(git -C "$LOA" notes --ref="$LR2" show "$_l1_h")"
    _t6_go="$(printf '%s\n' "$_t6_note" | awk 'NF == 0 { exit } { print }')"
    _t6_lr="$(printf '%s\n' "$_t6_note" | sed -n '/^land: promotion LAND/,$p')"
  }
  _f_t6_disj() {   # END TO END: a behind head lands under the dial with the sq stub; its record carries the behind fields, 5b passes, and trace --recent binds the trunk commit
    _t3_fx "$1"; _t6_land sq; _t6_sync
    _t6_rec="$(_t3_land_rec "$_l1_h")"
    _t6_trace "$LOA" --recent 1 --from origin/main
    _t5_ok && _t5_has 'carries exactly the approved patch' && ! _t5_has 'SHIPPED != APPROVED' \
      && [ "$(printf '%s\n' "$_t6_rec" | grep -c '^land-mode: behind-disjoint$')" = 1 ] \
      && printf '%s\n' "$_t6_rec" | grep -qx "merge-base: $LOSHA" \
      && printf '%s\n' "$_t6_rec" | grep -qxF 'tested-tree: (none: behind-disjoint; main CI grades the landed tree)' \
      && [ "$LRC" = 0 ] && _t6_has 'OK: trace' && _t6_has '1/1 of the last 1 commit(s) on origin/main are bound to a promotion note' && _t6_bound
  }
  _f_t6_hunk() {   # the squash carries one more hunk than the approved patch, with a valid behind land record: trace reds it as recordless, never as bound
    _t3_fx "$1"; _t6_land sq+hunk; _t6_sync
    _t6_trace "$LOA" --ref "$(_t6_tip "$LOA")"
    [ "$LRC" = 1 ] && _t6_has "has no promotion note" && _t6_has 'RECORDLESS MERGE' && ! _t6_has 'DEFECTIVE' && ! _t6_has 'approved-sha:'
  }
  _f_t6_moved() {   # the squash landed on a main that moved (a disjoint outside merge first): trace binds it by the recomputed patch
    _t3_fx "$1"; _t6_land b2-then-sq; _t6_sync
    _t6_trace "$LOA" --ref "$(_t6_tip "$LOA")"
    [ "$LRC" = 0 ] && _t6_bound
  }
  _f_t6_forged() {   # a land record whose approved-patch names an UNAPPROVED trunk commit (valid go-record-sha256, true merge-base): the recompute from H does not match, so it reds
    _t3_fx "$1"; _t6_land none
    _t6_x="$(_t5_child evil.txt evil)"; git -C "$LOA" push -q -f origin "$_t6_x:refs/heads/main" >/dev/null 2>&1
    _t6_sync
    _t6_raw="$(git -C "$LOA" diff --raw -z --no-renames --full-index --no-abbrev -O/dev/null "$_t3_tip" "$_t6_x" -- | _t6_sha)"
    _t6_note_parts
    printf '%s\n\n%s\n' "$_t6_go" "$(printf '%s\n' "$_t6_lr" | sed "s/^approved-patch: .*/approved-patch: $_t6_raw/")" > "$D/t6.note"
    git -C "$LOA" notes --ref="$LR2" add -f -F "$D/t6.note" "$_l1_h"
    _t6_trace "$LOA" --ref "$_t6_x"
    [ "$LRC" = 1 ] && _t6_has "trace: $_t6_x DEFECTIVE behind-disjoint land record" && ! _t6_has 'approved-sha:'
  }
  _f_t6_nohead() {   # H is absent from the checkout (a fresh clone of origin: main and the notes only): UNRESOLVABLE with the remedy line, and a stub git records NO fetch
    _t3_fx "$1"; _t6_land sq
    _t6_c="$LO/T6"; rm -rf "$_t6_c"; git clone -q "$LO/remote.git" "$_t6_c" >/dev/null 2>&1
    git -C "$_t6_c" fetch -q origin "+refs/notes/$LR2:refs/notes/$LR2" >/dev/null 2>&1
    _t6_gs="$D/t6git"; mkdir -p "$_t6_gs"; rm -f "$_t6_gs/fetch.log"
    printf '%s\n' '#!/bin/sh' "real='$(command -v git)'" "log='$_t6_gs/fetch.log'" 'case " $* " in *" fetch "*) printf "%s\n" "$*" >> "$log" ;; esac' 'exec "$real" "$@"' > "$_t6_gs/git"
    chmod +x "$_t6_gs/git"
    _T6_PATH="$_t6_gs"; _t6_trace "$_t6_c" --ref "$(git -C "$_t6_c" rev-parse refs/remotes/origin/main)"; _T6_PATH=""
    [ "$LRC" = 1 ] && _t6_has 'unresolvable (approved commit object not reachable from this checkout' && _t6_has 'fetch refs/pull/*/head).' && _t6_has 'trace fetches nothing' \
      && ! _t6_has 'approved-sha:' && [ ! -s "$_t6_gs/fetch.log" ]
  }
  _f_t6_byoid() {   # H is present only as a loose object, under no ref: found by object id, so the commit binds
    _t3_fx "$1"; _t6_land sq
    git -C "$LOA" branch -q -D feat >/dev/null 2>&1; _t6_sync
    [ -z "$(git -C "$LOA" for-each-ref --contains "$_l1_h")" ] && git -C "$LOA" cat-file -e "$_l1_h^{commit}" || return 1
    _t6_trace "$LOA" --ref "$(_t6_tip "$LOA")"
    [ "$LRC" = 0 ] && _t6_bound
  }
  _f_t6_nopr() {   # the GO record's scope is not a PR id (its land record's hash re-pointed at the edited GO): UNRESOLVABLE, never bound
    _t3_fx "$1"; _t6_land sq; _t6_sync
    _t6_note_parts
    _t6_go2="$(printf '%s\n' "$_t6_go" | awk '/^scope: / && !d { print "scope: release-x"; d = 1; next } { print }')"
    _t6_h2="$(printf '%s\n' "$_t6_go2" | _t6_sha)"
    printf '%s\n\n%s\n' "$_t6_go2" "$(printf '%s\n' "$_t6_lr" | sed "s/^go-record-sha256: .*/go-record-sha256: $_t6_h2/")" > "$D/t6.note"
    git -C "$LOA" notes --ref="$LR2" add -f -F "$D/t6.note" "$_l1_h"
    _t6_trace "$LOA" --ref "$(_t6_tip "$LOA")"
    [ "$LRC" = 1 ] && _t6_has "its GO record's scope is not a pull request id" && _t6_has 'unresolvable' && ! _t6_has 'approved-sha:'
  }
  _f_t6_decoy() {   # two candidate land records share the approved-patch key; the first is a decoy whose merge-base fails leg 4, the second is real: it binds by the second
    _t3_fx "$1"; _t6_land sq; _t6_sync
    _t6_note_parts
    printf '%s\n\n%s\n\n%s\n' "$_t6_go" "$(printf '%s\n' "$_t6_lr" | sed 's/^merge-base: .*/merge-base: 0000000000000000000000000000000000000001/')" "$_t6_lr" > "$D/t6.note"
    git -C "$LOA" notes --ref="$LR2" add -f -F "$D/t6.note" "$_l1_h"
    _t6_trace "$LOA" --ref "$(_t6_tip "$LOA")"
    [ "$LRC" = 0 ] && _t6_bound
  }
  _j323 L1151-DISJ _f_t6_disj - "END TO END: a dial-on, leased, green-main behind land with the sq stub lands, its record carries land-mode, merge-base and the (none: behind-disjoint) tested-tree, 5b passes, and trace --recent binds the trunk commit"
  _j323 L1151-TRACE-HUNK _f_t6_hunk - "a trunk commit that is the behind squash plus one more hunk, with a valid behind land record, reds as recordless (not bound, not DEFECTIVE)"
  _j323 L1151-TRACE-MOVED _f_t6_moved - "a squash that landed on a moved, disjoint main is bound by the recomputed patch"
  _j323 L1151-TRACE-FORGED _f_t6_forged - "a land record whose approved-patch and merge-base name an unapproved trunk commit reds as DEFECTIVE: the patch recomputed from the approved head does not match"
  _j323 L1151-TRACE-NOHEAD _f_t6_nohead - "with the approved head absent from the checkout the commit is UNRESOLVABLE with the fetch remedy line, never bound on the record's word, and trace attempts no fetch (a stub git records none)"
  _j323 L1151-TRACE-BYOID _f_t6_byoid - "the approved head present only as a loose object under no ref still binds: it is found by object id"
  _j323 L1151-TRACE-NOPR _f_t6_nopr - "a GO record whose scope is not a PR id reads UNRESOLVABLE, never bound"
  _j323 L1151-TRACE-DECOY _f_t6_decoy - "a decoy land record sharing the patch key ahead of the real one cannot shadow it: the commit binds by the second"
  _j323 M1151-TRACE _f_t6_hunk '/MUT-1151-TRACE$/ s/grep "^\$_pb_k "/grep ""/; /MUT-1151-TRACERC$/ s/if \[ "\$_pb_w" != "\$_pb_k" \]/if false/' "with the key lookup and the recompute both off, a squash plus an extra hunk binds on the record alone"
  _j323 M1151-TRACERC _f_t6_forged '/MUT-1151-TRACERC$/ s/if \[ "\$_pb_w" != "\$_pb_k" \]/if false/' "comparing only the record's own approved-patch (never recomputing from H) binds the forged record"
  _j323 M1151-TRACENOH _f_t6_nohead '/MUT-1151-TRACENOH/ s/|| { _pb_nohd=1; continue; }/|| { _ta="$_pb_a"; _tk="$_pb_i"; _tbd=1; return 0; }/' "an absent approved head bound on the record's word reads as bound, not unresolvable"
  _j323 M1151-TRACEFETCH _f_t6_nohead '/MUT-1151-TRACEFETCH/ s#|| { _pb_nohd=1; continue; }#|| { git fetch -q origin "+refs/pull/*/head:refs/remotes/pull/*/head" >/dev/null 2>\&1 || :; _pb_nohd=1; continue; }#' "a trace that fetches the PR heads when H is absent is caught by the stub git's recorded fetch argv"
  _j323 M1151-TRACENOPR _f_t6_nopr '/MUT-1151-TRACENOPR/ s/|| { _pb_nopr=1; continue; }/|| :/' "accepting a scope that is not a PR id lets the record bind"
  _j323 M1151-TRACEFIRST _f_t6_decoy '/MUT-1151-TRACEFIRST/ s/grep "^\$_pb_k ")"/grep "^$_pb_k " | head -n 1)"/' "evaluating only the first candidate record lets a decoy shadow the real one"
  J323_COPY=0

  # =====================================================================================
  # SWAS-1291 P3a (S8a): contributor mode. `record` without --no-push, `sync` and `land` are judged BEFORE their first write and re-checked before every push
  # (status 12, the one sentence of design section 3); `record --no-push` is kept. The gate runs from a scripts-dir COPY beside a stub lib (pv_mkscripts):
  # adopted (the default VERIFY above) or contributor-definite (PV_ROOT/def). Cells PV01-PV08; each mutant is a sed of the ONE tagged line of a copy and must
  # be killed: MUT-PV-RECORD / -SYNC / -LAND / -GATE (not judged), MUT-PV-RECHECK / -RECORD / -SYNC / -LAND (re-check ignored). MUT-PV-STEP0 needs a
  # contaminated environment and is not built here. The nested-refusal arm of land's partial state (board-claim.sh exiting 12) is not built either.
  # =====================================================================================
  pv_mkscripts "$PV_REAL" "$PV_ROOT/def" contributor-definite || { echo "FAIL: could not build the contributor-definite scripts copy"; st=1; }
  PV_PATH=""; PV_SCOPE="PR #77"
  _pv_in() {   # <verify> <dir> <args...> -> LRC, LOUT (stdout+stderr): the gate <verify> run in <dir> beside lgh's forge shim, PV_PATH first when set
    _pi_v="$1"; _pi_d="$2"; shift 2
    if LOUT="$( cd "$_pi_d" && PATH="${PV_PATH:+$PV_PATH:}$(lgh "$LOSHA" "solo maintainer"):$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$_pi_v" "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
  }
  _pv_rec() {   # <verify> <dir> [extra record args] -> a release-candidate GO record on LOSHA for PV_SCOPE
    _pr_v="$1"; _pr_d="$2"; shift 2
    _pv_in "$_pr_v" "$_pr_d" record --approved-sha "${PV_SHA:-$LOSHA}" --approved-by "solo maintainer" --go-by "the owner" --gate release-candidate --rung rc \
      --class control-plane --scope "$PV_SCOPE" --token "GO: pv" "$@"
  }
  _pv_state() { printf '%s|%s' "$(git -C "$LOA" for-each-ref 2>/dev/null)" "$(git --git-dir="$LO/remote.git" for-each-ref 2>/dev/null)"; }
  _pv_say_ok() {   # <verb> -> LOUT carries the one sentence of design section 3 for that verb
    printf '%s' "$LOUT" | grep -qF "$1: contributor mode (origin's default branch does not carry the kit" \
      && printf '%s' "$LOUT" | grep -qF "$1 refused:" && printf '%s' "$LOUT" | grep -qF ' Instead: '
  }
  _pv_shim() {   # <name> -> PV_PATH: a git shim that moves origin's PUSH url in the clone after every fetch of a notes ref (sync's sync-in: after the judgement, before the publish)
    _ps_d="$D/pvshim-$1"; rm -rf "$_ps_d"; mkdir -p "$_ps_d"
    printf '%s\n' '#!/bin/sh' "real='$(command -v git)'" "clone='$LOA'" "n='$_ps_d/n'" '"$real" "$@"; rc=$?' \
      'case " $* " in *" fetch "*refs/notes/*) c=$(cat "$n" 2>/dev/null || echo 0); c=$((c + 1)); echo "$c" > "$n"; "$real" -C "$clone" config remote.origin.pushurl "/nonexistent/pv-gone-$c.git" ;; esac' \
      'exit "$rc"' > "$_ps_d/git"
    chmod +x "$_ps_d/git"; PV_PATH="$_ps_d"
  }
  _pv_hook() {   # <name> -> a reference-transaction hook in the clone: the moment the ledger ref moves (record's note write: after the judgement, before the re-check and the push) the push URL moves
    _ph_d="$D/pvhook-$1"; rm -rf "$_ph_d"; mkdir -p "$_ph_d"
    printf '%s\n' '#!/bin/sh' '[ "$1" = committed ] || exit 0' "grep -q 'refs/notes/$LR2' || exit 0" \
      'unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_EXEC_PATH GIT_COMMON_DIR' \
      "n='$_ph_d/n'; c=\$(cat \"\$n\" 2>/dev/null || echo 0); c=\$((c + 1)); echo \"\$c\" > \"\$n\"" \
      "git -C '$LOA' config remote.origin.pushurl \"/nonexistent/pv-gone-\$c.git\"" 'exit 0' > "$_ph_d/reference-transaction"
    chmod +x "$_ph_d/reference-transaction"; git -C "$LOA" config core.hooksPath "$_ph_d"
  }
  _f_pv01() {   # record without --no-push in a contributor clone: rc 12, the sentence, nothing written locally or on origin
    mkorigin "$1"; _pv_s0="$(_pv_state)"
    _pv_rec "$VERIFY" "$LOA"
    [ "$LRC" = 12 ] && _pv_say_ok record && printf '%s' "$LOUT" | grep -qF 'Instead: record --no-push' && [ "$(_pv_state)" = "$_pv_s0" ] \
      && ! onote "$LOSHA" && ! git -C "$LOA" notes --ref="$LR2" show "$LOSHA" >/dev/null 2>&1
  }
  _f_pv02() {   # record --no-push is kept: it writes the local note, pushes nothing, says nothing of contributor mode
    mkorigin "$1"
    _pv_rec "$VERIFY" "$LOA" --no-push
    [ "$LRC" = 0 ] && git -C "$LOA" notes --ref="$LR2" show "$LOSHA" >/dev/null 2>&1 && ! onote "$LOSHA" && ! printf '%s' "$LOUT" | grep -qF 'contributor mode'
  }
  _f_pv03() {   # land in a contributor clone: rc 12, the sentence, no merge, nothing recorded or pushed
    mkorigin "$1"; rm -f "$LAND_MARK"; _pv_s0="$(_pv_state)"
    # SWAS-1291 P3a (E11): land now also judges the gh target. The stub lib fixes every answer line (kit_mode_gh too) to the copy's answer, so a contributor-definite copy
    # would refuse at the gh judgement as well and MUT-PV-GATE would have nothing left to show. This cell's copy answers the gh judgement `adopted` (lgh's shim answers
    # `repo view` with an adopted-looking target), so the git-side gate is the only refuser here.
    printf '%s\n' 'kit_mode_gh() { printf "adopted\n"; return 0; }' >> "$(dirname "$VERIFY")/kit-mode-lib.sh"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"; LOUT="$_ld_out"; LRC="$_ldc"
    [ "$LRC" = 12 ] && [ ! -f "$LAND_MARK" ] && _pv_say_ok land && [ "$(_pv_state)" = "$_pv_s0" ] && ! onote "$LOSHA"
  }
  _f_pv04() {   # sync (and sync --dry-run) in a contributor clone with a local-only note: rc 12, the sentence, the ledger and origin unchanged
    mkorigin "$1"
    _pv_rec "$PV_ROOT/adopted/scripts/promotion-verify.sh" "$LOA" --no-push || return 1
    [ "$LRC" = 0 ] || return 1
    _pv_s0="$(_pv_state)"
    _pv_in "$VERIFY" "$LOA" sync; _pv_c1="$LRC"; _pv_o1="$LOUT"
    _pv_in "$VERIFY" "$LOA" sync --dry-run
    [ "$_pv_c1" = 12 ] && [ "$LRC" = 12 ] && printf '%s' "$_pv_o1" | grep -qF 'sync: contributor mode' && _pv_say_ok sync \
      && [ "$(_pv_state)" = "$_pv_s0" ] && ! onote "$LOSHA"
  }
  _f_pv05() {   # the three sentences carry no kit-only escape text: no dev clone, no exclamation mark, no P-number, no parent Q
    mkorigin "$1"
    _pv_rec "$VERIFY" "$LOA"; _pv_hy="$LOUT"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"; _pv_hy="$_pv_hy
$_ld_out"
    _pv_in "$VERIFY" "$LOA" sync; _pv_hy="$_pv_hy
$LOUT"; LOUT="$_pv_hy"
    [ "$(printf '%s\n' "$_pv_hy" | grep -c 'contributor mode')" = 3 ] \
      && ! printf '%s' "$_pv_hy" | grep -qiE 'dev clone|!|(^|[^A-Za-z0-9])P[0-9]|parent Q'
  }
  _f_pv06() {   # land's partial state: the push URL moves after the merge, so the claim release is re-checked and refused: merged, note pushed, rerun line, rc 12
    mkorigin "$1"; rm -f "$LAND_MARK"; _pv_ms="$LO/pushurl-stub"
    printf '#!/bin/sh\ntouch %s\ngit -C %s config remote.origin.pushurl %s\n' "'$LAND_MARK'" "'$LOA'" "'$LO/gone.git'" > "$_pv_ms"; chmod +x "$_pv_ms"
    lland "$_pv_ms" "$LOSHA" control-plane "branch/$1"; LOUT="$_ld_out"; LRC="$_ldc"
    [ "$LRC" = 12 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" \
      && printf '%s' "$LOUT" | grep -qF 'land: merged, note pushed, claim not released.' && printf '%s' "$LOUT" | grep -qF 'sh scripts/board.sh release '
  }
  _f_pv07() {   # record: the push URL moves between the judgement and the push: re-check refuses (12), the local ledger is unwound, origin holds nothing
    mkorigin "$1"; _pv_hook "$1"
    _pv_rec "$VERIFY" "$LOA"
    _pv_why=""
    [ "$LRC" = 12 ] || _pv_why="$_pv_why [rc is $LRC, not 12]"
    _pv_say_ok record || _pv_why="$_pv_why [no record sentence]"
    [ -f "$D/pvhook-$1/n" ] || _pv_why="$_pv_why [the hook never fired: the push URL never moved]"
    ! onote "$LOSHA" || _pv_why="$_pv_why [origin holds a note]"
    ! git -C "$LOA" rev-parse -q --verify "refs/notes/$LR2" >/dev/null 2>&1 \
      || _pv_why="$_pv_why [the local ledger ref survives: $(git -C "$LOA" rev-parse "refs/notes/$LR2" 2>&1)]"
    [ -z "$_pv_why" ] && return 0
    LOUT="FAILED CONJUNCTS:$_pv_why | $LOUT"; return 1
  }
  _f_pv08() {   # sync: the same window before its publish: re-check refuses (12), origin gains nothing, the local ledger tip stays
    mkorigin "$1"
    PV_SCOPE="PR #77"; _pv_rec "$PV_ROOT/adopted/scripts/promotion-verify.sh" "$LOA" || return 1
    [ "$LRC" = 0 ] || return 1
    # the second record is on ANOTHER commit: a second record on the pushed one would make a two-record note, which sync refuses (a twin of origin's)
    git -C "$LOA" commit -q --allow-empty -m pv-second; PV_SHA="$(git -C "$LOA" rev-parse HEAD)"
    PV_SCOPE="PR #78"; _pv_rec "$PV_ROOT/adopted/scripts/promotion-verify.sh" "$LOA" --no-push; PV_SCOPE="PR #77"; _pv_sec="$PV_SHA"; PV_SHA=""
    [ "$LRC" = 0 ] || return 1
    _pv_l0="$(git -C "$LOA" rev-parse "refs/notes/$LR2")"; _pv_r0="$(git --git-dir="$LO/remote.git" rev-parse "refs/notes/$LR2")"
    _pv_shim "$1"; _pv_in "$VERIFY" "$LOA" sync; PV_PATH=""
    _pv_why=""; _pv_l1="$(git -C "$LOA" rev-parse "refs/notes/$LR2" 2>&1)"; _pv_r1="$(git --git-dir="$LO/remote.git" rev-parse "refs/notes/$LR2" 2>&1)"
    [ "$LRC" = 12 ] || _pv_why="$_pv_why [rc is $LRC, not 12]"
    _pv_say_ok sync || _pv_why="$_pv_why [no sync sentence]"
    [ -f "$D/pvshim-$1/n" ] || _pv_why="$_pv_why [the shim never saw a notes fetch: the push URL never moved]"
    [ "$_pv_l1" = "$_pv_l0" ] || _pv_why="$_pv_why [local ledger tip moved: $_pv_l0 -> $_pv_l1]"
    [ "$_pv_r1" = "$_pv_r0" ] || _pv_why="$_pv_why [origin ledger tip moved: $_pv_r0 -> $_pv_r1]"
    [ -z "$_pv_why" ] && return 0
    LOUT="FAILED CONJUNCTS:$_pv_why | $LOUT"; return 1
  }
  _pvc() {   # <label> <cell fn> <def|adopted> <desc>: the cell must HOLD against that stub-lib copy
    _pc_v0="$VERIFY"; VERIFY="$PV_ROOT/$3/scripts/promotion-verify.sh"
    if "$2" "pv-$1"; then lpass 0 "$1: $4" ""; else lpass 1 "$1: $4" "rc=$LRC out=$LOUT"; fi
    VERIFY="$_pc_v0"
  }
  _pv_mutline() {   # <src> <dst> <TAG> <replacement>: the ONE line ending '# <TAG>' becomes <replacement>; the file must change
    [ "$(grep -c -- "# $3\$" "$1" || :)" -eq 1 ] || return 1
    _ml_r=$(printf '%s' "$4" | sed 's/[|&\\]/\\&/g') || return 1
    sed "/# $3\$/s|.*|$_ml_r|" "$1" > "$2" || return 1
    ! cmp -s "$1" "$2"
  }
  _pvm() {   # <label> <cell fn> <adopted|contributor-definite> <TAG> <replacement> <desc>: a sed mutant of that copy; the cell must FAIL against it
    _pm_n="$PV_ROOT/mut-$1"; rm -rf "$_pm_n"
    pv_mkscripts "$PV_REAL" "$_pm_n" "$3" || { echo "FAIL: $1: could not build the mutant copy"; st=1; return 0; }
    _pm_f="$_pm_n/scripts/promotion-verify.sh"
    _pv_mutline "$_pm_f" "$_pm_f.mut" "$4" "$5" || { echo "FAIL: $1: the line tagged $4 is not exactly one line, or the mutant changed nothing"; st=1; return 0; }
    mv "$_pm_f.mut" "$_pm_f"
    if ! $VSH -n "$_pm_f" >/dev/null 2>&1; then echo "FAIL: $1: the mutant does not parse (a red from a syntax error proves nothing)"; st=1; return 0; fi
    _pm_v0="$VERIFY"; VERIFY="$_pm_f"
    if "$2" "pvm-$1"; then echo "FAIL: $1: $6 -- the mutant SURVIVED"; st=1; else echo "PASS: $1: $6 (the mutant is killed)"; fi
    VERIFY="$_pm_v0"
  }
  _f_pv15() {   # record run from inside <clone>/.git (no work tree): the git dir is judged, so a contributor clone still refuses 12 and nothing is written or pushed
    mkorigin "$1"; _pv_s0="$(_pv_state)"
    _pv_rec "$VERIFY" "$LOA/.git"
    [ "$LRC" = 12 ] && _pv_say_ok record && [ "$(_pv_state)" = "$_pv_s0" ] && ! onote "$LOSHA"
  }
  _pvc PV01 _f_pv01 def "record without --no-push in a contributor clone is refused (rc 12) with the section 3 sentence and writes nothing, locally or on origin"
  _pvc PV02 _f_pv02 def "record --no-push is kept in a contributor clone: the local note is written, nothing is pushed, no contributor-mode text"
  _pvc PV03 _f_pv03 def "land in a contributor clone is refused (rc 12) before any record, push or merge"
  _pvc PV04 _f_pv04 def "sync and sync --dry-run in a contributor clone are refused (rc 12); the local ledger and origin are unchanged"
  _pvc PV05 _f_pv05 def "the record, land and sync sentences carry no dev clone, no exclamation mark, no P-number and no parent Q"
  _pvc PV06 _f_pv06 adopted "land: a push URL that moves after the merge is caught by the re-check: rc 12, merged, note pushed, claim not released, and the rerun line"
  _pvc PV07 _f_pv07 adopted "record: a push URL that moves between the judgement and the push is refused by the re-check (rc 12); the local ledger is unwound and origin holds nothing"
  _pvc PV08 _f_pv08 adopted "sync: a push URL that moves between the judgement and the publish is refused by the re-check (rc 12); origin and the local ledger tip are unchanged"
  _pvc PV15 _f_pv15 def "record run from inside .git (no work tree) in a contributor clone is refused (rc 12): the git dir is judged, nothing is written or pushed"
  _pvm PV15m-TOPLEVEL _f_pv15 contributor-definite MUT-PV-TOPLEVEL '  _pvkt=$(git rev-parse --show-toplevel 2>/dev/null) || return 0   # MUT-PV-TOPLEVEL' "MUT-PV-TOPLEVEL: a run with no work tree that skips the judgement lets a contributor clone through"
  _pvm PV01m-RECORD _f_pv01 contributor-definite MUT-PV-RECORD '    :' "MUT-PV-RECORD: record not judged lets a contributor clone push the ledger"
  _pvm PV03m-LAND _f_pv03 contributor-definite MUT-PV-LAND '    :' "MUT-PV-LAND: land not judged lets a contributor clone record, push and merge"
  _pvm PV03m-GATE _f_pv03 contributor-definite MUT-PV-GATE '  return 0' "MUT-PV-GATE: a contributor answer that returns 0 instead of 12 lets the verb run"
  _pvm PV04m-SYNC _f_pv04 contributor-definite MUT-PV-SYNC '    :' "MUT-PV-SYNC: sync not judged lets a contributor clone publish the ledger"
  _pvm PV06m-RECHECK-LAND _f_pv06 adopted MUT-PV-RECHECK-LAND '  _land_kmrc=0; PV_KM_NESTED=""' "MUT-PV-RECHECK-LAND: the re-check before the claim release ignored hides the partial state"
  _pvm PV07m-RECHECK-RECORD _f_pv07 adopted MUT-PV-RECHECK-RECORD '      _pv_kmrc=0' "MUT-PV-RECHECK-RECORD: the re-check before the notes push ignored lets a moved URL receive the ledger"
  _pvm PV07m-RECHECK _f_pv07 adopted MUT-PV-RECHECK '  return 0' "MUT-PV-RECHECK: a re-check that always passes never refuses a moved URL"
  _pvm PV08m-RECHECK-SYNC _f_pv08 adopted MUT-PV-RECHECK-SYNC '    _pp_kmrc=0' "MUT-PV-RECHECK-SYNC: the re-check before the publish ignored lets a moved URL receive the ledger"

  # =====================================================================================
  # SWAS-943: the trunk trace reads the Inception baseline as the baseline, not a recordless merge. In the --recent walk a commit is the
  # baseline only when it is the trunk's ONLY root (a property of the whole history, not of the window), the repository is not shallow, and no
  # note binds it. Cells TB1-TB9; mutants TB1m TB2m TB3m TB3m2 TB4m TB8m, run by _j323 over a sed-edited COPY of the gate. Every fixture is a
  # fresh repository on trunk `main`, root commit unrecorded; a recorded commit carries a hand-written note whose approved-tree is its own tree.
  # =====================================================================================
  _tb_init() {   # <name> -> TBR (a fresh repository, trunk `main`) and TBROOT (its root commit, no note)
    TBR="$LROOT/$1"; rm -rf "$TBR"; mkdir -p "$TBR"
    ( set -e; cd "$TBR"; git init -q; git symbolic-ref HEAD refs/heads/main
      git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; git add f.txt; git commit -qm base ) >/dev/null 2>&1
    TBROOT="$(git -C "$TBR" rev-parse HEAD)"
  }
  _tb_commit() {   # <repo> <file> <content> <message> -> TBC, one parented commit on the trunk
    ( cd "$1" && printf '%s\n' "$3" > "$2" && git add "$2" && git commit -qm "$4" ) >/dev/null 2>&1
    TBC="$(git -C "$1" rev-parse HEAD)"
  }
  _tb_rec() {   # <repo> <commit> <row> -> a GO note on <commit> whose approved-tree is that commit's own tree
    _tbt="$(git -C "$1" rev-parse "$2^{tree}")"
    printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $2" "approved-tree: $_tbt" \
      "approved-by: o [self-asserted]" "gate: release-candidate" "rung: r" "change-class: ordinary" "kit-row: $3" \
      "scope: PR #1" "approval-token: \"GO\"" "basis: b" "recorded-at: t" > "$1.note"
    git -C "$1" notes --ref=promotions add -f -F "$1.note" "$2" >/dev/null 2>&1
  }
  _tb_ledger() {   # <repo> -> a ledger that binds nothing on the trunk: one note on a side commit (off the trunk, on the empty tree no trunk commit has)
    _tbside="$(git -C "$1" commit-tree "$(git -C "$1" hash-object -t tree /dev/null)" -m side)"
    _tb_rec "$1" "$_tbside" TB-SIDE
  }
  _tb_splice() {   # <repo> -> TBO (an unrelated single-commit orphan) merged onto the trunk, TBC (the merge commit): a SECOND root
    ( cd "$1" && git checkout -q --orphan tborphan && git rm -rfq . && printf 'z\n' > z.txt && git add z.txt && git commit -qm orphan \
        && git checkout -q main && git merge -q --allow-unrelated-histories --no-edit tborphan ) >/dev/null 2>&1
    TBO="$(git -C "$1" rev-parse tborphan)"; TBC="$(git -C "$1" rev-parse HEAD)"
  }
  _tb_run() {   # <repo> <trace args...> -> LRC and LOUT (stdout and stderr together); the operation ran when it reached its own verdict
    _tbd="$1"; shift
    if LOUT="$( cd "$_tbd" && $VSH "$VERIFY" trace "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
    # The operation RAN only when the trace reached its own verdict: the no-ledger early exit (rc 1, "nothing to trace against") is no verdict,
    # so a mutant that reds through it is never counted as killed (_j323 reads _op323).
    case "$LOUT" in *'nothing to trace against'*) return 0 ;; esac
    if { [ "$LRC" = 0 ] || [ "$LRC" = 1 ]; } && _opok; then _op323=0; fi
  }
  _tb_has() { printf '%s\n' "$LOUT" | grep -qF -- "$1"; }
  _tb_cnt() { printf '%s\n' "$LOUT" | grep -cF -- "$1" || true; }
  _tb_s12() { printf '%s' "$1" | cut -c1-12; }
  _f_tb1() {   # root (no note), then one recorded commit: green, the baseline line, exact counts, no RECORDLESS text
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'recorded a'; _tb_rec "$TBR" "$TBC" TB-ROW-1
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 0 ] && _tb_has "$(_tb_s12 "$TBROOT")  baseline: the trunk's only root commit, unrecorded by design (Inception precedes the GO ledger)" \
      && _tb_has '1/1 bound of the last 2 commit(s)' && _tb_has '1 is the Inception baseline' && ! _tb_has 'RECORDLESS MERGE'
  }
  _f_tb2() {   # root (no note), then one unrecorded commit: the commit reds as RECORDLESS, the root reads as the baseline and only that
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'unrecorded a'; _tb_one="$TBC"; _tb_ledger "$TBR"
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 1 ] && _tb_has "trace: $_tb_one has no promotion note" && ! _tb_has "trace: $TBROOT has no promotion note" \
      && _tb_has "$(_tb_s12 "$TBROOT")  baseline: " && [ "$(_tb_cnt 'RECORDLESS MERGE')" = 1 ]
  }
  _f_tb3() {   # a second root spliced in (its merge commit recorded): nothing is exempt, so the root and the orphan both red
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'recorded a'; _tb_one="$TBC"; _tb_rec "$TBR" "$_tb_one" TB-ROW-3
    _tb_splice "$TBR"; _tb_rec "$TBR" "$TBC" TB-ROW-3m
    _tb_run "$TBR" --recent 4 --from main
    [ "$LRC" = 1 ] && ! _tb_has 'unrecorded by design' && _tb_has "trace: $TBO has no promotion note" \
      && _tb_has "trace: $TBROOT has no promotion note" && ! _tb_has "trace: $_tb_one has no promotion note" \
      && ! _tb_has "trace: $TBC has no promotion note" && [ "$(_tb_cnt 'RECORDLESS MERGE')" = 2 ]
  }
  _f_tb4() {   # a window holding only the baseline asserts nothing: it reds
    _tb_init "$1"; _tb_ledger "$TBR"
    _tb_run "$TBR" --recent 1 --from main
    [ "$LRC" = 1 ] && _tb_has 'only the Inception baseline' && _tb_has "$(_tb_s12 "$TBROOT")  baseline: " && ! _tb_has 'OK: trace'
  }
  _f_tb5() {   # --ref is unchanged: asked about the root by name, the trace still answers RECORDLESS
    _tb_init "$1"; _tb_ledger "$TBR"
    _tb_run "$TBR" --ref "$TBROOT"
    [ "$LRC" = 1 ] && _tb_has 'RECORDLESS MERGE' && ! _tb_has 'unrecorded by design'
  }
  _f_tb6() {   # the true root is OUTSIDE the window, a single-commit orphan is spliced in: two roots on the trunk, so the orphan is no baseline
    _tb_init "$1"; _tb_i=0
    while [ "$_tb_i" -lt 5 ]; do
      _tb_i=$((_tb_i + 1)); _tb_commit "$TBR" "t$_tb_i.txt" "v$_tb_i" "trunk $_tb_i"; _tb_rec "$TBR" "$TBC" "TB-ROW-6-$_tb_i"
    done
    _tb_splice "$TBR"; _tb_rec "$TBR" "$TBC" TB-ROW-6m
    _tb_run "$TBR" --recent 3 --from main
    [ "$LRC" = 1 ] && ! _tb_has 'unrecorded by design' && _tb_has "trace: $TBO has no promotion note" && [ "$(_tb_cnt 'RECORDLESS MERGE')" = 1 ]
  }
  _tb7_build() {   # <name> -> TBS, a depth-1 clone of a trunk whose tip carries no note; rc 1 when the clone cannot be made shallow here
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'recorded a'; _tb_rec "$TBR" "$TBC" TB-ROW-7
    _tb_commit "$TBR" b.txt b1 'unrecorded tip'; TBTIP="$TBC"
    TBS="$TBR-shallow"; rm -rf "$TBS"
    git clone -q --depth 1 "file://$TBR" "$TBS" >/dev/null 2>&1 || return 1
    git -C "$TBS" fetch -q origin "refs/notes/promotions:refs/notes/promotions" >/dev/null 2>&1 || return 1
    [ "$(git -C "$TBS" rev-parse --is-shallow-repository 2>/dev/null)" = true ]
  }
  _f_tb7() {   # a shallow clone: its boundary commit looks like a root, so no exemption; one line says why; the tip reds
    _tb7_build "$1" || return 1
    _tb_run "$TBS" --recent 2 --from main
    [ "$LRC" = 1 ] && _tb_has 'baseline: not checked (shallow clone; fetch the full history to exempt the Inception baseline)' \
      && ! _tb_has 'unrecorded by design' && _tb_has "trace: $TBTIP has no promotion note"
  }
  _f_tb8() {   # a replace-graft makes an unrecorded commit look parentless: the probe ignores it, so that commit is no baseline and reds
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'unrecorded one'; _tb_one="$TBC"
    _tb_commit "$TBR" b.txt b1 'recorded two'; _tb_rec "$TBR" "$TBC" TB-ROW-8
    git -C "$TBR" replace --graft "$_tb_one" >/dev/null 2>&1 || return 1
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 1 ] && ! _tb_has 'unrecorded by design' && _tb_has "trace: $_tb_one has no promotion note" && [ "$(_tb_cnt 'RECORDLESS MERGE')" = 1 ]
  }
  _f_tb10g() {   # a .git/info/grafts file cuts the real root off: the gate exempts nothing, says why, and the parentless-looking commit reds
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'unrecorded one'; _tb_one="$TBC"
    _tb_commit "$TBR" b.txt b1 'recorded two'; _tb_rec "$TBR" "$TBC" TB-ROW-10
    mkdir -p "$TBR/.git/info"; printf '%s\n' "$_tb_one" > "$TBR/.git/info/grafts"
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 1 ] && _tb_has 'baseline: not checked (a .git/info/grafts file is present; grafts can make any commit look like a root)' \
      && ! _tb_has 'unrecorded by design' && _tb_has "trace: $_tb_one has no promotion note" && [ "$(_tb_cnt 'RECORDLESS MERGE')" = 1 ]
  }
  _f_tb11() {   # the root carries its OWN note (plus one recorded commit): it binds like any commit, no baseline line, 2/2 bound
    _tb_init "$1"; _tb_rec "$TBR" "$TBROOT" TB-ROW-11r; _tb_commit "$TBR" a.txt a1 'recorded a'; _tb_rec "$TBR" "$TBC" TB-ROW-11
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 0 ] && ! _tb_has 'baseline:' && _tb_has '2/2 of the last 2 commit(s) on main are bound to a promotion note' && ! _tb_has 'Inception baseline'
  }
  _f_tb9() {   # two unrecorded PARENTED commits (the root is outside the window): neither is a baseline; both red
    _tb_init "$1"; _tb_commit "$TBR" a.txt a1 'unrecorded one'; _tb_one="$TBC"; _tb_commit "$TBR" b.txt b1 'unrecorded two'; _tb_two="$TBC"; _tb_ledger "$TBR"
    _tb_run "$TBR" --recent 2 --from main
    [ "$LRC" = 1 ] && ! _tb_has 'unrecorded by design' && _tb_has "trace: $_tb_one has no promotion note" \
      && _tb_has "trace: $_tb_two has no promotion note"
  }
  _j323 TB1 _f_tb1 - "the trunk's only root, unrecorded, reads as the Inception baseline: green, one baseline line, 1/1 bound, no RECORDLESS text"
  _j323 TB2 _f_tb2 - "an unrecorded commit after the baseline reds as RECORDLESS while the root reads as the baseline and only that"
  _j323 TB3 _f_tb3 - "a second root spliced in turns the exemption off: the root and the orphan both red"
  _j323 TB4 _f_tb4 - "a window holding only the baseline reds: no bound commit, so a green would assert nothing"
  _j323 TB5 _f_tb5 - "trace --ref on the root keeps its strict answer (RECORDLESS MERGE)"
  _j323 TB6 _f_tb6 - "a spliced orphan inside a window whose true root is outside it is no baseline (two roots on the trunk)"
  if _tb7_build tb7probe; then
    _j323 TB7 _f_tb7 - "a shallow clone exempts nothing and says so (the boundary commit looks like a root)"
  else
    echo "selftest TB7: not built, because the depth-1 clone could not be made shallow here (git clone --depth over file://, the notes fetch, or --is-shallow-repository was not available); TB7 and TB4m were NOT run"
  fi
  _j323 TB8 _f_tb8 - "a replace-graft cannot fake a root: the probe ignores replace refs, so the grafted commit reds"
  _j323 TB9 _f_tb9 - "an unrecorded PARENTED commit is never the baseline (the root test bites)"
  _j323 TB10g _f_tb10g - "a .git/info/grafts file turns the exemption off, says so, and the commit it makes look parentless reds"
  _j323 TB11 _f_tb11 - "a root that carries its own note binds like any commit: no baseline line, 2/2 bound, no baseline clause"
  _j323 TB10gm _f_tb10g 's/^    _tr_shallow=grafted$/    :/' "dropping the grafts test lets the grafted commit read as the only root, and exempts it"
  _j323 TB1m _f_tb9 's/\[ "\$_tr_roots" = "\$_tr_c" \]/true/' "treating any unbindable commit as the baseline exempts a parented one"
  _j323 TB2m _f_tb6 's#\[ "\$_tr_roots" = "\$_tr_c" \]#[ "$(git rev-list --parents -n 1 "$_tr_c" | wc -w | tr -d " ")" = 1 ]#' "testing 'a root in the window' instead of 'the trunk's only root' exempts a spliced orphan"
  _j323 TB3m _f_tb1 's/_tr_n - _tr_miss - _tr_base/_tr_n - _tr_miss/' "counting the baseline as bound changes the exact numbers"
  _j323 TB3m2 _f_tb4 's/_tr_n - _tr_miss - _tr_base/_tr_n - _tr_miss/' "counting the baseline as bound lets a baseline-only window go green"
  if _tb7_build tb7probe; then
    _j323 TB4m _f_tb7 's/\[ "\$_tr_shallow" = false \] && //' "skipping the shallow test exempts a shallow boundary commit"
  fi
  # TB8m: the gate exports GIT_NO_REPLACE_OBJECTS=1 for the whole script (line 120), so the probe's own --no-replace-objects is redundant and
  # dropping it alone changes nothing: that flag-only mutant is equivalent and is NOT built. This mutant drops BOTH, so the graft is honoured, the
  # grafted commit is the trunk's only reachable root, and it reads as the baseline (rc 0 plus the baseline line); the real gate reds it (rc 1).
  # A caller environment that itself exports GIT_NO_REPLACE_OBJECTS makes this mutant read SURVIVED, which fails closed (the cell then flags it).
  _j323 TB8m _f_tb8 's/^export GIT_NO_REPLACE_OBJECTS=1/:/;s/git -c core.commitGraph=false --no-replace-objects rev-list --max-parents=0/git -c core.commitGraph=false rev-list --max-parents=0/' "a gate that honours replace refs lets a graft make the grafted commit the only root, and exempts it"

  # =====================================================================================
  # SWAS-901 slice A: `go-bound`, the read-only verb the solo-go-bound workflow runs from the BASE branch. It prints exactly one line,
  # `go-bound: na|ok|missing|error [reason]`, and writes nothing. Each cell is run by _j323 against the real gate (must hold) and, for the
  # mutants, against a sed-edited COPY (must NOT hold). GB-T1..GB-T12 read the relationship from the DEFAULT branch's tip (refs/kit/solo-go-default, set to the base B by the fixture) and the PR head by sha; GB-T9c
  # is a LAND cell (a layout-carrying copy). The fixture is a plain repository: HEAD is the base B, the PR head sits on another branch, and
  # the GO notes are written by the real `record --no-push` (so a note has the shape the verb really reads).
  # =====================================================================================
  G901_REAL="$VERIFY"
  _g901_repo() {   # <name> <dial|NONE> <claude-md line|NONE> -> G_R (the repository, HEAD = the base tip) and G_B (that tip)
    G_R="$LROOT/g901-$1"; rm -rf "$G_R"; mkdir -p "$G_R"
    ( set -e; cd "$G_R"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; git add f.txt
      if [ "$2" != NONE ]; then mkdir -p .kit; printf '%s\n' "$2" > .kit/dials.conf; git add .kit/dials.conf; fi
      if [ "$3" != NONE ]; then printf '%s\n' "$3" > CLAUDE.md; git add CLAUDE.md; fi
      git commit -qm base; git update-ref refs/kit/solo-go-default HEAD ) >/dev/null 2>&1
    G_B="$(git -C "$G_R" rev-parse HEAD)"
  }
  _g901_head() {   # <repo> <parent> <change|design|empty> [<dial line>] -> G_H, a commit on <parent>; HEAD goes back to the base tip. `design` is `change` plus a docs/architecture/x-design.md the head adds (a design GO's basis must be touched by its approved commit, SWAS-944)
    ( set -e; cd "$1"; git checkout -q "$2"
      if [ "$3" = change ] || [ "$3" = design ]; then
        printf '%s\n' "$2" >> f.txt; git add f.txt
        if [ "$3" = design ]; then
          mkdir -p docs/architecture
          printf '# Fixture design\n\nA design the PR head adds so its design GO names a tracked, touched file.\nIt carries several real lines so it is more than a stub.\nThe approved commit is the one that last touched it.\n' > docs/architecture/x-design.md
          git add docs/architecture/x-design.md
        fi
        if [ -n "${4:-}" ]; then mkdir -p .kit; printf '%s\n' "$4" > .kit/dials.conf; git add .kit/dials.conf; fi
        git commit -qm pr
      else git commit -q --allow-empty -m empty; fi
      git rev-parse HEAD > "$1.sha"; git checkout -q "$G_B" ) >/dev/null 2>&1
    G_H="$(cat "$1.sha" 2>/dev/null || true)"
  }
  _g901_rec() {   # <repo> <sha> <scope> <gate> [<class>] -> one GO record on <sha>, written offline by the real verb
    if [ "$4" = design ]; then
      ( cd "$1" && $VSH "$G901_REAL" record --no-push --approved-sha "$2" --approved-by "solo maintainer" --go-by "the owner" --gate design \
          --rung integration --class "${5:-control-plane}" --scope "$3" --token "GO: design $2" --basis docs/architecture/x-design.md ) >/dev/null 2>&1
    else
      ( cd "$1" && $VSH "$G901_REAL" record --no-push --approved-sha "$2" --approved-by "solo maintainer" --go-by "the owner" --gate "$4" \
          --rung rc --class "${5:-ordinary}" --scope "$3" --token "GO: $4 $2" ) >/dev/null 2>&1
    fi
  }
  _g901_gb() {   # <repo> <sha> <pr> [<base-ref> = main] [<default-branch> = main] -> LOUT (stdout), LRC
    if LOUT="$( cd "$1" && $VSH "$VERIFY" go-bound --approved-sha "$2" --pr "$3" --base-ref "${4:-main}" --default-branch "${5:-main}" 2>/dev/null )"; then LRC=0; else LRC=$?; fi
  }
  _g901_ran() { case "$LOUT" in 'go-bound: '*) _op323=0 ;; esac; }   # the verb ran to its own verdict, so only the property may differ under a mutant
  _g901_is() {   # <word> -> 0 when LOUT is exactly one line, `go-bound: <word>` with an optional reason
    [ "$(printf '%s\n' "$LOUT" | wc -l | tr -d ' ')" = 1 ] || return 1
    case "$LOUT" in "go-bound: $1"|"go-bound: $1 "*) return 0 ;; esac
    return 1
  }
  _g901_snap() { ( cd "$1" && git for-each-ref && git notes --ref=promotions list ) 2>&1; }
  _g901_solo() {   # <name> [<head mode> = change] -> a solo base, a PR head G_H on it and a valid merge-gate record for PR #7 on that head
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" "${2:-change}"
    _g901_rec "$G_R" "$G_H" "PR #7" release-candidate
  }
  _f_gb1() {   # a base that reads team or has no dial is na, though the PR head declares solo and carries a valid note
    _g901_repo "${1}a" NONE NONE; _gr1="$G_R"; _g901_head "$_gr1" "$G_B" change MERGE_RELATIONSHIP=solo; _gh1="$G_H"
    _g901_rec "$_gr1" "$_gh1" "PR #7" release-candidate || return 1
    _g901_repo "${1}b" MERGE_RELATIONSHIP=team NONE; _gr2="$G_R"; _g901_head "$_gr2" "$G_B" change MERGE_RELATIONSHIP=solo; _gh2="$G_H"
    _g901_rec "$_gr2" "$_gh2" "PR #7" release-candidate || return 1
    _g901_gb "$_gr1" "$_gh1" 7; _gt1="$LOUT"; _gc1="$LRC"
    _g901_gb "$_gr2" "$_gh2" 7; _g901_ran
    [ "$_gt1" = "go-bound: na" ] && [ "$_gc1" = 0 ] && [ "$LOUT" = "go-bound: na" ] && [ "$LRC" = 0 ]
  }
  _f_gb2() {   # solo base + one valid merge-gate record for this PR, bound to the head -> ok
    _g901_solo "$1" || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is ok && [ "$LRC" = 0 ]
  }
  _f_gb3a() {   # a record that names the head but sits on ANOTHER sha (the base) is no GO on the head
    _g901_solo "$1" || return 1
    ( cd "$G_R" && git notes --ref=promotions copy "$G_H" "$G_B" && git notes --ref=promotions remove "$G_H" ) >/dev/null 2>&1 || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb3b() {   # a note on the head that names an OLDER sha with the SAME tree (an empty commit pushed after the GO) binds nothing
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" change; _gold="$G_H"
    _g901_head "$G_R" "$_gold" empty
    _g901_rec "$G_R" "$_gold" "PR #7" release-candidate || return 1
    ( cd "$G_R" && git notes --ref=promotions copy "$_gold" "$G_H" ) >/dev/null 2>&1 || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb3c() {   # an approved-sha line that is only the 12-character prefix of the head binds nothing
    _g901_solo "$1" || return 1
    ( cd "$G_R" && git notes --ref=promotions show "$G_H" | sed "s/^approved-sha: .*/approved-sha: $(printf '%s' "$G_H" | cut -c1-12)/" > "$G_R.note" \
        && git notes --ref=promotions add -f -F "$G_R.note" "$G_H" ) >/dev/null 2>&1 || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb4a() {   # a design-gate record and a merge-gate record for the same PR: the merge-gate one is judged -> ok
    _g901_solo "$1" design || return 1
    _g901_rec "$G_R" "$G_H" "PR #7" design || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is ok
  }
  _f_gb4b() {   # a design GO alone is not a merge GO -> missing
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" design
    _g901_rec "$G_R" "$G_H" "PR #7" design || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb5() {   # the only record is scoped to ANOTHER PR: no one-record shortcut -> missing
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" change
    _g901_rec "$G_R" "$G_H" "PR #8" release-candidate || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb6() {   # two merge-gate records for this PR (two gates) are ambiguous, never guessed -> missing
    _g901_solo "$1" || return 1
    _g901_rec "$G_R" "$G_H" "PR #7" merge || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb7() {   # a PR that targets a branch other than the default -> error, rc 2
    _g901_solo "$1" || return 1
    _g901_gb "$G_R" "$G_H" 7 feature main; _g901_ran
    _g901_is error && [ "$LRC" = 2 ]
  }
  _f_gb7b() {   # a base that reads team (or has no dial) is na even for a PR into a non-default branch: team reads na, never error
    _g901_repo "${1}a" MERGE_RELATIONSHIP=team NONE; _gr1="$G_R"; _g901_head "$_gr1" "$G_B" change; _g901_rec "$_gr1" "$G_H" "PR #7" release-candidate || return 1
    _g901_gb "$_gr1" "$G_H" 7 feature main; _gt1="$LOUT"; _gc1="$LRC"
    _g901_repo "${1}b" NONE NONE; _g901_head "$G_R" "$G_B" change; _g901_rec "$G_R" "$G_H" "PR #7" release-candidate || return 1
    _g901_gb "$G_R" "$G_H" 7 feature main; _g901_ran
    [ "$_gt1" = "go-bound: na" ] && [ "$_gc1" = 0 ] && [ "$LOUT" = "go-bound: na" ] && [ "$LRC" = 0 ]
  }
  _f_gb7c() {   # S-1: the default branch reads solo and the PR's own base (the checkout, HEAD) reads team: still error, never na
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE
    ( set -e; cd "$G_R"; git checkout -q "$G_B"; printf 'MERGE_RELATIONSHIP=team\n' > .kit/dials.conf; git commit -qam x; git rev-parse HEAD > "$G_R.x" ) >/dev/null 2>&1 || return 1
    _gx="$(cat "$G_R.x")"; _g901_head "$G_R" "$_gx" change; _g901_rec "$G_R" "$G_H" "PR #7" release-candidate || return 1
    ( cd "$G_R" && git checkout -q "$_gx" ) >/dev/null 2>&1 || return 1
    _g901_gb "$G_R" "$G_H" 7 x main; _g901_ran
    _g901_is error && [ "$LRC" = 2 ]
  }
  _f_gb10() {   # the head commit is not in the object store -> error, rc 2
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE
    _g901_gb "$G_R" 0123456789012345678901234567890123456789 7; _g901_ran
    _g901_is error && [ "$LRC" = 2 ]
  }
  _f_gb11() {   # a note whose first line is no record header is malformed and binds nothing -> missing
    _g901_solo "$1" || return 1
    ( cd "$G_R" && { printf 'stray: x\n'; git notes --ref=promotions show "$G_H"; } > "$G_R.bad" && git notes --ref=promotions add -f -F "$G_R.bad" "$G_H" ) >/dev/null 2>&1 || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gb12() {   # no GO ledger at all (S-2): a team default reads na, a solo default reads missing
    _g901_repo "${1}a" MERGE_RELATIONSHIP=team NONE; _g901_head "$G_R" "$G_B" change
    _g901_gb "$G_R" "$G_H" 7; _gt1="$LOUT"; _gc1="$LRC"
    _g901_repo "${1}b" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" change
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    [ "$_gt1" = "go-bound: na" ] && [ "$_gc1" = 0 ] && _g901_is missing && [ "$LRC" = 0 ]
  }
  _f_gb8() {   # a Governance team line on the base tightens a solo dial -> na
    _g901_repo "$1" MERGE_RELATIONSHIP=solo '- **Governance** (§ solo/team): team — non-author approval'; _g901_head "$G_R" "$G_B" change
    _g901_rec "$G_R" "$G_H" "PR #7" release-candidate || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is na
  }
  _f_gb9() {   # go-bound writes no ref and no note: the ref list and the ledger are equal before and after
    _g901_solo "$1" || return 1
    _g901_snap "$G_R" > "$G_R.s0"
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_snap "$G_R" > "$G_R.s1"
    _g901_is ok && [ -s "$G_R.s0" ] && cmp -s "$G_R.s0" "$G_R.s1"
  }
  _f_gb9b() {   # stdout is exactly one `go-bound:` line, and a bad flag is an error with rc 2
    _g901_solo "$1" || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran; _gok=1
    if [ "$(printf '%s\n' "$LOUT" | wc -l | tr -d ' ')" = 1 ] && printf '%s\n' "$LOUT" | grep -Eq '^go-bound: (na|ok|missing|error)( .*)?$'; then _gok=0; fi
    _g901_gb "$G_R" nothex 7
    [ "$_gok" = 0 ] && [ "$LRC" = 2 ] && _g901_is error
  }
  _f_gb9c() {   # the relationship and merge GO lines of a solo land are unchanged by the factoring (a LAND cell)
    mkorigin "$1"; lsolo_base MERGE_RELATIONSHIP=solo; rm -f "$LAND_MARK"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1"
    LOUT="$_ld_out"; LRC="$_ldc"
    if [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ]; then _op323=0; fi
    [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -qF -e 'merge relationship: one account (below the minimum), old spelling solo (origin/main'
  }
  # SWAS-948. record now refuses `--gate promotion`, so a legacy record is PLANTED here by rewriting the gate line of a real one.
  _g948_regate() {   # <repo> <sha> <sed script> -> rewrites the note on <sha> in place
    ( cd "$1" && git notes --ref=promotions show "$2" | sed "$3" > "$1.note" && git notes --ref=promotions add -f -F "$1.note" "$2" ) >/dev/null 2>&1
  }
  _f_coex() {   # THE DISCLOSED TRANSITIONAL STATE: a legacy `promotion` record beside a new `merge` record for one PR is two merge-gate records, so go-bound fails closed
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" change
    _g901_rec "$G_R" "$G_H" "PR #7" merge || return 1
    _g901_rec "$G_R" "$G_H" "PR #7" release-candidate || return 1
    _g948_regate "$G_R" "$G_H" 's/^gate: release-candidate$/gate: promotion/' || return 1
    _g948_n="$( cd "$G_R" && git notes --ref=promotions show "$G_H" 2>/dev/null )"
    printf '%s\n' "$_g948_n" | grep -qx 'gate: promotion' && printf '%s\n' "$_g948_n" | grep -qx 'gate: merge' || return 1   # both records exist on the same sha and scope
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing
  }
  _f_gbt() {   # pv_go_gate_typed's letter boundary, on a planted note: the pick keeps `planned-release` as a merge-gate record, so go-bound
    # reaches the solo bar, whose design*/plan* prefix then refuses it as a pre-build gate (fail closed). Without the boundary the pick drops
    # the record first and go-bound says missing for another reason, so the solo-bar reason is what pins the boundary.
    _g901_repo "$1" MERGE_RELATIONSHIP=solo NONE; _g901_head "$G_R" "$G_B" change
    _g901_rec "$G_R" "$G_H" "PR #7" merge || return 1
    _g948_regate "$G_R" "$G_H" 's/^gate: merge$/gate: planned-release/' || return 1
    ( cd "$G_R" && git notes --ref=promotions show "$G_H" 2>/dev/null | grep -qx 'gate: planned-release' ) || return 1
    _g901_gb "$G_R" "$G_H" 7; _g901_ran
    _g901_is missing && printf '%s' "$LOUT" | grep -qF -e "gate 'planned-release' is a pre-build gate"
  }
  J323_COPY=0
  _j323 GB-T1 _f_gb1 - "go-bound: a base that reads team or has no dial is na, though the PR head declares solo"
  _j323 GB-T1m _f_gb1 's@^  _gb_tip=.*$@  _gb_tip="$_gb_sha"@' "reading the dial from the PR head instead of the base tip opens a solo reading"
  _j323 GB-T2 _f_gb2 - "go-bound: a solo base and one valid merge-gate record scoped to the PR, bound to the head, is ok"
  _j323 GB-T2m _f_gb2 's@echo "go-bound: ok"@echo "go-bound: missing"@' "a verb that never says ok is not live"
  _j323 GB-T3a _f_gb3a - "go-bound: a record that names the head but sits on another sha is no GO on the head"
  _j323 GB-T3am _f_gb3a 's@notes --ref="\$NOTES_REF" show "\$_gb_sha"@notes --ref="$NOTES_REF" show HEAD@' "looking the note up on the base tip finds a GO that is not the head's"
  _j323 GB-T3b _f_gb3b - "go-bound: a note on the head that names an older sha with the same tree binds nothing"
  _j323 GB-T3bm _f_gb3b 's@if \[ "\$_sgb" != "\$_sga" .; then@if false; then@' "without leg 1 (the sha) only the tree is read, and a same-tree sha passes"
  _j323 GB-T3c _f_gb3c - "go-bound: a 12-character prefix in approved-sha binds nothing"
  _j323 GB-T3cm _f_gb3c 's@if \[ "\$_sgb" != "\$_sga" .; then@if [ -z "$_sgb" ] || [ "${_sga#"$_sgb"}" = "$_sga" ]; then@' "comparing the sha by prefix accepts a 12-character name"
  _j323 GB-T4a _f_gb4a - "go-bound: a design record beside a merge record for the PR leaves the merge record judged"
  _j323 GB-T4am _f_gb4a 's@^    if pv_go_gate_typed "\$(_pv_rec_field "\$_gp_r" gate)"; then continue; fi$@    :@' "without the gate filter two records are kept and the pick refuses"
  _j323 GB-T4b _f_gb4b - "go-bound: a design GO alone is not a merge GO"
  _j323 GB-T4bm _f_gb4b 's@^    if pv_go_gate_typed "\$(_pv_rec_field "\$_gp_r" gate)"; then continue; fi$@    :@;s@^    design\*|plan\*)$@    zz-never)@' "a typed gate treated as a merge gate in the pick and in leg 4 is judged ok"
  _j323 GB-T5 _f_gb5 - "go-bound: the only record is for another PR, so there is no one-record shortcut"
  _j323 GB-T5m _f_gb5 's@^    \[ "\$(pv_ev_pr_number .*|| continue$@    :@' "accepting a single record whatever its scope merges under another PR's GO"
  _j323 GB-T6 _f_gb6 - "go-bound: two merge-gate records for this PR are ambiguous, never guessed"
  _j323 GB-T6m _f_gb6 's@^  \[ "\$_gp_kept" = 1 . || return 1$@  [ "$_gp_kept" -ge 1 ] || return 1@' "picking the first of two records judges one by position"
  _j323 GB-T7 _f_gb7 - "go-bound: a PR into a branch that is not the default is an error, rc 2"
  _j323 GB-T7m _f_gb7 's@^  if \[ "\$_gb_base" != "\$_gb_def" .; then$@  if false; then@' "skipping the base-ref check judges a PR into a feature branch"
  _j323 GB-T7b _f_gb7b - "go-bound: a team or undeclared base is na even for a PR into a non-default branch"
  _j323 GB-T7bm _f_gb7b 's@^  if \[ "\$PV_REL" != solo \]; then _gb_say na; return 0; fi$@  if [ "$PV_REL" != solo ] \&\& [ "$_gb_base" = "$_gb_def" ]; then _gb_say na; return 0; fi@' "running the base-ref check ahead of the relationship read reds a team repository's PR into a feature branch"
  _j323 GB-T7c _f_gb7c - "go-bound: a default branch that reads solo is error for a PR whose own base reads team (a retargeted PR)"
  _j323 GB-T7cm _f_gb7c 's@^  _gb_tip=.*$@  _gb_tip="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"@' "reading the relationship from the checkout instead of the default branch tip lets a retargeted PR read team"
  _j323 GB-T10 _f_gb10 - "go-bound: a head commit that is not in the object store is an error, rc 2"
  _j323 GB-T10m _f_gb10 's@^  if ! git -C "\$ROOT" cat-file -e .*; then$@  if false; then@' "without the presence check a missing head reads as a missing note"
  _j323 GB-T11 _f_gb11 - "go-bound: a malformed note (its first line is no record header) binds nothing"
  _j323 GB-T11m _f_gb11 '/NR == 1/ s/bad = 1/bad = 0/; /if (hdr(/ s/bad = 1/bad = 0/' "without the first-line rule the stray-first note binds"
  _j323 GB-T12 _f_gb12 - "go-bound: with no GO ledger a team default is na and a solo default is missing"
  _j323 GB-T12m _f_gb12 's@_gb_say missing "no GO note on@_gb_say error "no GO note on@' "a missing ledger turned into an error reds the solo case as error"
  _j323 GB-T8 _f_gb8 - "go-bound: a Governance team line on the base overrides a solo dial"
  _j323 GB-T8m _f_gb8 's@^  if \[ "\$_mrgov" = team .; then.*$@  if false; then@' "letting the dial win over Governance team reads solo"
  _j323 GB-T9 _f_gb9 - "go-bound: writes no ref and no note"
  _j323 GB-T9m _f_gb9 's@echo "go-bound: ok"@git notes --ref=promotions add -f -m x "$_gb_sha" >/dev/null 2>\&1; echo "go-bound: ok"@' "a notes add inside go-bound moves the ledger"
  _j323 GB-948COEX _f_coex - "948-COEX: a legacy promotion record beside a new merge record on one PR reads missing in go-bound (fail closed)"
  _j323 GB-948T _f_gbt - "948-T: a planted planned-release note is kept by go-bound's pick (pv_go_gate_typed's letter boundary) and refused by the solo bar"
  _j323 GB-948Tm _f_gbt 's@design|plan|design\[!a-z\]\*|plan\[!a-z\]\*) return 0 ;;@design|plan|design*|plan*) return 0 ;;@' "a typed-gate test with no letter boundary treats planned-release as a plan gate, so the pick drops it before the solo bar"
  _j323 GB-T9b _f_gb9b - "go-bound: stdout is exactly one line, and a bad flag is an error, rc 2"
  _j323 GB-T9bm _f_gb9b 's@echo "go-bound: ok"@echo "go-bound: ok"; echo "go-bound: ok"@' "a second output line breaks the one-line grammar"
  # SWAS-1084 PR 3, Task 4 (E4 C4, I1, I2, L2): `go-bound` takes the repository's owner as the event's data (--repo-owner, --repo-owner-type) and
  # judges it ONLY under a fallback reading with an AGENT_LOGIN. pv_rel_owner_apply runs BEFORE the E6 S-1 arm (a demoted fallback reaches it as team:
  # error where solo-go-bound is declared, na where it is not), with its team line sent to /dev/null (one stdout line, always). A missing or malformed
  # owner there is an error whether or not solo-go-bound is declared. Owner and agent are placeholders; no real account is named.
  _t3d() {   # <spelling> <agent login> [<approver login>...] -> the dial text (no trailing newline)
    printf 'MERGE_RELATIONSHIP=%s\nAGENT_LOGIN=%s' "$1" "$2"; shift 2
    for _t3da in "$@"; do printf '\nAPPROVER=%s' "$_t3da"; done
  }
  _g901_d() {   # <name> <dial text> <declared 1|0> -> G_R, G_B: a base tip carrying that dial (and REQUIRED-CHECKS.md declaring solo-go-bound when 1)
    G_R="$LROOT/g901-$1"; rm -rf "$G_R"; mkdir -p "$G_R/.kit"
    ( set -e; cd "$G_R"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; printf '%s\n' "$2" > .kit/dials.conf
      if [ "$3" = 1 ]; then printf '```\nci\nsolo-go-bound\n```\n' > REQUIRED-CHECKS.md; fi
      git add -A; git commit -qm base; git update-ref refs/kit/solo-go-default HEAD ) >/dev/null 2>&1
    G_B="$(git -C "$G_R" rev-parse HEAD)"
  }
  _g901_dh() {   # <name> <dial text> <declared 1|0> -> _g901_d plus a PR head G_H and one valid merge-gate record for PR #7 on it
    _g901_d "$1" "$2" "$3"; _g901_head "$G_R" "$G_B" change; _g901_rec "$G_R" "$G_H" "PR #7" release-candidate
  }
  _g901_gbo() {   # <repo> <sha> <pr> <owner|-> <type|-> -> LOUT (stdout only), LRC; `-` leaves that flag out, an empty value is passed as given
    _gbo_o="$4"; _gbo_t="$5"; _gbo_r="$1"
    set -- --approved-sha "$2" --pr "$3" --base-ref main --default-branch main
    if [ "$_gbo_o" != - ]; then set -- "$@" --repo-owner "$_gbo_o"; fi
    if [ "$_gbo_t" != - ]; then set -- "$@" --repo-owner-type "$_gbo_t"; fi
    if LOUT="$( cd "$_gbo_r" && $VSH "$VERIFY" go-bound "$@" 2>/dev/null )"; then LRC=0; else LRC=$?; fi
  }
  _f_gbo_ok() {   # go-bound-one-account-ok: the agent is the owner (a User, in any case): ok; one stdout line
    _g901_dh "${1}a" "$(_t3d one-account owner-login)" 0 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User; _g901_ran
    _g901_is ok && [ "$LRC" = 0 ] || return 1
    _g901_gbo "$G_R" "$G_H" 7 OWNER-LOGIN User; _g901_is ok && [ "$LRC" = 0 ]
  }
  _f_gbo_alias() {   # go-bound-solo-alias-ok: the old spelling with the owner's login: ok; a bare solo (the grace) needs no owner and is ok
    _g901_dh "${1}a" "$(_t3d solo owner-login)" 0 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User; _g901_ran
    _g901_is ok && [ "$LRC" = 0 ] || return 1
    _g901_solo "${1}b" || return 1
    _g901_gbo "$G_R" "$G_H" 7 - -; _g901_is ok && [ "$LRC" = 0 ]
  }
  _f_gbo_na() {   # go-bound-agent-not-owner-na: another login, or an Organisation owner, with solo-go-bound NOT declared: na, never a green ok
    _g901_dh "${1}a" "$(_t3d one-account other-login)" 0 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User; _g901_ran
    _g901_is na && [ "$LRC" = 0 ] || return 1
    _g901_dh "${1}b" "$(_t3d one-account owner-login)" 0 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login Organization; _g901_is na && [ "$LRC" = 0 ]
  }
  _f_gbo_decl() {   # go-bound-agent-not-owner-declared-error (I1): the same demotion with solo-go-bound declared: error, rc 2, the S-1 arm's words
    _g901_dh "${1}a" "$(_t3d one-account other-login)" 1 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User; _g901_ran
    _g901_is error && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qF 'declares solo-go-bound'
  }
  _f_gbo_missing() {   # go-bound-owner-missing-error (L2): no owner, or half of it, under a fallback with an AGENT_LOGIN: error either way, declared or not
    for _gbm_c in 0 1; do
      _g901_dh "${1}$_gbm_c" "$(_t3d one-account owner-login)" "$_gbm_c" || return 1
      _g901_gbo "$G_R" "$G_H" 7 - -; _g901_ran
      { _g901_is error && [ "$LRC" = 2 ]; } || return 1
      _g901_gbo "$G_R" "$G_H" 7 owner-login -; { _g901_is error && [ "$LRC" = 2 ]; } || return 1
      _g901_gbo "$G_R" "$G_H" 7 - User; { _g901_is error && [ "$LRC" = 2 ]; } || return 1
    done
  }
  _f_gbo_typebad() {   # go-bound-owner-type-bad-error: user, Bot and empty are not an owner type; a malformed owner login is no owner either
    _g901_dh "${1}a" "$(_t3d one-account owner-login)" 0 || return 1
    for _gbt_v in user Bot ''; do
      _g901_gbo "$G_R" "$G_H" 7 owner-login "$_gbt_v"; _g901_ran
      { _g901_is error && [ "$LRC" = 2 ]; } || return 1
    done
    _g901_gbo "$G_R" "$G_H" 7 'own er' User; { _g901_is error && [ "$LRC" = 2 ]; } || return 1
    _g901_gbo "$G_R" "$G_H" 7 '' User; _g901_is error && [ "$LRC" = 2 ]
  }
  _f_gbo_oneline() {   # go-bound-demoted-one-stdout-line (I2): a demotion prints exactly one stdout line, `go-bound: ...`, on both readings
    _g901_dh "${1}a" "$(_t3d one-account other-login)" 0 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User; _g901_ran
    { _g901_is na && [ "$(printf '%s\n' "$LOUT" | wc -l | tr -d ' ')" = 1 ]; } || return 1
    _g901_dh "${1}b" "$(_t3d one-account other-login)" 1 || return 1
    _g901_gbo "$G_R" "$G_H" 7 owner-login User
    _g901_is error && [ "$(printf '%s\n' "$LOUT" | wc -l | tr -d ' ')" = 1 ] && case "$LOUT" in 'go-bound: '*) true ;; *) false ;; esac
  }
  _j323 go-bound-one-account-ok _f_gbo_ok - "go-bound: one-account with the owner's login (a User, in any case) and the owner's data is ok"
  _j323 go-bound-solo-alias-ok _f_gbo_alias - "go-bound: the old solo spelling with the owner's login is ok, and a bare solo (the grace) needs no owner"
  _j323 go-bound-agent-not-owner-na _f_gbo_na - "go-bound: an AGENT_LOGIN that is not the owner (or an Organisation owner), solo-go-bound not declared, reads na"
  _j323 go-bound-agent-not-owner-na-MUT-GBOWNER _f_gbo_na '/MUT-GBOWNER /s/"\$_gb_own"/"$PV_REL_AGENT"/' "ignoring the --repo-owner value (the agent is taken for the owner) reads the demoted tree as the fallback"
  _j323 go-bound-agent-not-owner-declared-error _f_gbo_decl - "go-bound: the same demotion with solo-go-bound declared is an error (the S-1 arm), never a green na"
  _j323 go-bound-agent-not-owner-declared-error-MUT-GBAFTERSA _f_gbo_decl '/MUT-GBAFTERSA/{h;d;};/E6 S-1$/G' "the helper call placed after the S-1 arm lets a demoted tree that declares solo-go-bound read na"
  _j323 go-bound-owner-missing-error _f_gbo_missing - "go-bound: a missing owner (or half of it) under a fallback with an AGENT_LOGIN is an error, declared or not"
  _j323 go-bound-owner-missing-error-MUT-GBOWNERMISSINGTEAM _f_gbo_missing '/MUT-GBOWNERMISSINGTEAM$/s@|| {.*@|| PV_REL=team@' "reading a missing owner as a demotion to team makes the undeclared tree read na instead of error"
  _j323 go-bound-owner-type-bad-error _f_gbo_typebad - "go-bound: an owner type of user, Bot or empty, and a malformed owner login, are errors"
  _j323 go-bound-demoted-one-stdout-line _f_gbo_oneline - "go-bound: a demotion prints exactly one stdout line (na, and error where solo-go-bound is declared)"
  _j323 go-bound-demoted-one-stdout-line-MUT-GBHELPEROUT _f_gbo_oneline '/MUT-GBHELPEROUT/s@ >/dev/null@@' "letting the helper's team line reach stdout makes a second line"
  # SWAS-901 E6 S-1: once the default branch's REQUIRED-CHECKS.md declares solo-go-bound, a default branch that no longer READS solo (a team dial, a
  # deleted or symlinked dial, a symlinked CLAUDE.md: the verbs' own reader) makes go-bound an `error`, never a green `na`, because protection would
  # otherwise hold a required check that passes for everyone. A team adopter that never declared it still reads `na`.
  _g901_s1() {  # <name> <dial: solo|team|link|none> <CLAUDE.md: none|link> <declared 1|0> -> G_R, G_B (the default tip; no PR head is needed: the relationship is read first)
    G_R="$LROOT/g901-$1"; rm -rf "$G_R"; mkdir -p "$G_R/.kit"
    ( set -e; cd "$G_R"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt
      if [ "$2" = solo ]; then printf 'MERGE_RELATIONSHIP=solo\n' > .kit/dials.conf
      elif [ "$2" = team ]; then printf 'MERGE_RELATIONSHIP=team\n' > .kit/dials.conf
      elif [ "$2" = link ]; then ln -s elsewhere .kit/dials.conf; fi
      if [ "$3" = link ]; then ln -s elsewhere CLAUDE.md; fi
      if [ "$4" = 1 ]; then printf '```\nci\nsolo-go-bound\n```\n' > REQUIRED-CHECKS.md
      elif [ "$4" = second ]; then printf '```\nci\n```\n\n```\nsolo-go-bound\n```\n' > REQUIRED-CHECKS.md
      elif [ "$4" = link ]; then ln -s elsewhere REQUIRED-CHECKS.md; fi
      git add -A; git commit -qm base; git update-ref refs/kit/solo-go-default HEAD ) >/dev/null 2>&1
    G_B="$(git -C "$G_R" rev-parse HEAD)"
  }
  _f_s1a() { _g901_s1 "$1" team none 0; _g901_gb "$G_R" "$G_B" 7; _g901_ran; [ "$LOUT" = "go-bound: na" ] && [ "$LRC" = 0 ]; }
  _f_s1b() { _g901_s1 "$1" link none 1; _g901_gb "$G_R" "$G_B" 7; _g901_ran; _g901_is error && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qF 'declares solo-go-bound'; }
  _f_s1c() { _g901_s1 "$1" none none 1; _g901_gb "$G_R" "$G_B" 7; _g901_ran; _g901_is error && [ "$LRC" = 2 ]; }
  _f_s1d() { _g901_s1 "$1" solo link 1; _g901_gb "$G_R" "$G_B" 7; _g901_ran; _g901_is error && [ "$LRC" = 2 ]; }
  _f_s1e() { _g901_s1 "$1" team none link; _g901_gb "$G_R" "$G_B" 7; _g901_ran; _g901_is error && [ "$LRC" = 2 ]; }   # R2-3: an unreadable declaration (a symlink) reads error, never "not declared"
  _f_s1f() { _g901_s1 "$1" team none second; _g901_gb "$G_R" "$G_B" 7; _g901_ran; [ "$LOUT" = "go-bound: na" ] && [ "$LRC" = 0 ]; }   # only the FIRST fenced block is the declaration
  _S1M='s@^  if \[ "\$_gb_dr" != 1 \]; then@  if false; then@'
  _j323 GB-E6a _f_s1a - "go-bound: a team default branch that never declared solo-go-bound still reads na"
  _j323 GB-E6b _f_s1b - "go-bound: solo-go-bound declared and the dial a symlink is an error, never na"
  _j323 GB-E6bm _f_s1b "$_S1M" "without the arm a declared check beside a symlinked dial reads a green na"
  _j323 GB-E6c _f_s1c - "go-bound: solo-go-bound declared and the dial deleted is an error"
  _j323 GB-E6cm _f_s1c "$_S1M" "without the arm a declared check beside a deleted dial reads a green na"
  _j323 GB-E6e _f_s1e - "go-bound: a REQUIRED-CHECKS.md that is a symlink reads error, never not-declared"
  _j323 GB-E6em _f_s1e 's@\[ "\$_gb_dr" != 1 \]@[ "$_gb_dr" = 0 ]@' "treating only rc 0 as a declaration reads an unreadable one as a green na"
  _j323 GB-E6f _f_s1f - "go-bound: solo-go-bound listed only in a SECOND fenced block is not the declaration: na"
  _j323 GB-E6fm _f_s1f 's@if (done) next; @@' "reading every fenced block lets a usage example declare the check"
  _j323 GB-E6d _f_s1d - "go-bound: solo-go-bound declared, a solo dial and a symlinked CLAUDE.md (the verbs read team) is an error"
  _j323 GB-E6dm _f_s1d "$_S1M" "without the arm a declared check beside a symlinked CLAUDE.md reads a green na"
  J323_COPY=1; LGH_NOREV=1
  _j323 GB-T9c _f_gb9c - "a solo land still prints its merge relationship line after the factoring"
  _j323 GB-T9cm _f_gb9c 's/old spelling solo (origin/old spelling SOLO (origin/' "editing one string in the factored reader changes land's line"
  J323_COPY=0; LGH_NOREV=""

  # =====================================================================================
  # SWAS-1084 PR 5b (errata E7 Q2; design P1; errata E1 section 6): `identity-owner`, the read-only, offline judge behind profiles/adopter-identity-owner.yml.
  # It reads the files of --from-dir (the workflow's read step; the contract is the comment above do_identity_owner) and the checkout's git (HEAD = the
  # default branch's tip), and prints exactly one `identity-owner: na|green|red|error <reason>` line (rc 0 for na and green, else 1). Each cell runs against
  # the real gate (must hold) and, for a mutant, against a sed-edited COPY (must NOT hold). Owner, agent and reviewers are placeholders; no real account is named.
  # =====================================================================================
  IO_H=0123456789012345678901234567890123456789; IO_H2=abcdef0123456789abcdef0123456789abcdef01
  _iof_repo() {   # <name> <dial text|NONE> -> G_R, a default-branch checkout (HEAD = the tip) carrying that dial
    if [ "$2" = NONE ]; then _g901_repo "$1" NONE NONE; else _g901_d "$1" "$2" 0; fi
  }
  _iof_repo_symlink() {   # <name> -> G_R, a default-branch checkout whose tip commits .kit/dials.conf as a symlink (to .kit/dials.real)
    G_R="$LROOT/g901-$1"; rm -rf "$G_R"; mkdir -p "$G_R"
    ( set -e; cd "$G_R"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; mkdir -p .kit; printf 'MERGE_RELATIONSHIP=team\n' > .kit/dials.real; ln -s dials.real .kit/dials.conf
      git add f.txt .kit/dials.real .kit/dials.conf; git commit -qm base; git update-ref refs/kit/solo-go-default HEAD ) >/dev/null 2>&1
    G_B="$(git -C "$G_R" rev-parse HEAD)"
  }
  _iof_repo_notree() {   # <name> -> G_R, a team-dial checkout whose tip's tree object is gone from the object store (the commit still reads)
    _g901_d "$1" MERGE_RELATIONSHIP=team 0 || return 1
    _iofx="$(git -C "$G_R" rev-parse 'HEAD^{tree}' 2>/dev/null)" || return 1
    [ -n "$_iofx" ] || return 1
    rm -f "$G_R/.git/objects/$(printf '%s' "$_iofx" | cut -c1-2)/$(printf '%s' "$_iofx" | cut -c3-)"
    [ ! -f "$G_R/.git/objects/$(printf '%s' "$_iofx" | cut -c1-2)/$(printf '%s' "$_iofx" | cut -c3-)" ]
  }
  _iof_dir() {   # <name> <api head> <author> -> IO_D, a read step's directory: every read ok, no reviews
    IO_D="$LROOT/io-$1"; rm -rf "$IO_D"; mkdir -p "$IO_D"
    printf '0\n' > "$IO_D/pull.rc"; printf '%s\n' "$2" > "$IO_D/api-head"; printf '%s\n' "$3" > "$IO_D/author"
    printf '0\n' > "$IO_D/reviews.rc"; : > "$IO_D/reviews.txt"
  }
  _iof_rv() { printf '%s %s %s %s\n' "$1" "$2" "$3" "$4" >> "$IO_D/reviews.txt"; }   # <login> <type> <state> <commit>
  _iof_pm() {   # <login> <permission> [<rc> = 0] -> the reviewer's permission files (the login in lower case)
    _iofp="$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z')"
    printf '%s\n' "$2" > "$IO_D/perm.$_iofp"; printf '%s\n' "${3:-0}" > "$IO_D/perm.$_iofp.rc"
  }
  _iof_base() { _iof_repo "$1" "${2:-NONE}"; _iof_dir "$1" "$IO_H" owner-login; }   # <name> [<dial text>]: author = owner, head IO_H, no reviews
  _iof_run() {   # <repo> <event head> <owner> <owner type> -> LOUT (stdout only), LRC
    if LOUT="$( cd "$1" && $VSH "$VERIFY" identity-owner --from-dir "$IO_D" --event-head "$2" --pr 7 --repo-owner "$3" --repo-owner-type "$4" --default-branch main 2>/dev/null )"; then LRC=0; else LRC=$?; fi
  }
  _iof_ran() { case "$LOUT" in 'identity-owner: '*) _op323=0 ;; esac; }   # the verb ran to its own verdict, so only the property may differ under a mutant
  _iof_is() {   # <word> -> exactly one line, `identity-owner: <word>` with an optional reason, and rc 0 for na and green, rc 1 for red and error
    [ "$(printf '%s\n' "$LOUT" | wc -l | tr -d ' ')" = 1 ] || return 1
    case "$LOUT" in
      "identity-owner: $1"|"identity-owner: $1 "*) ;;
      *) return 1 ;;
    esac
    case "$1" in
      na|green) [ "$LRC" = 0 ] ;;
      *) [ "$LRC" = 1 ] ;;
    esac
  }
  _iof_go() { _iof_run "$G_R" "$IO_H" owner-login User; _iof_ran; }   # the usual run: the owner is a User, the event head is IO_H
  _f_iof_red() {   # identity-owner-red: a User owner is the author (mixed case), nobody approved: red, and the title says to re-run
    _iof_base "$1"
    _iof_run "$G_R" "$IO_H" Owner-Login User; _iof_ran
    _iof_is red && printf '%s' "$LOUT" | grep -qF 're-run this check'
  }
  _f_iof_org() {   # identity-owner-org-green: an Organisation owner is never judged, even for a PR its own login authored
    _iof_base "$1"; _iof_run "$G_R" "$IO_H" owner-login Organization; _iof_ran
    _iof_is green
  }
  _f_iof_distinct() {   # identity-owner-distinct-green: the author is not the owner
    _iof_base "$1"; _iof_dir "$1" "$IO_H" someone-else; _iof_go
    _iof_is green
  }
  _f_iof_approved() {   # identity-owner-approved-green: a second human with write (write, maintain or admin); a later COMMENTED review does not cancel it
    _iof_base "$1"; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is green || return 1
    _iof_rv Rev-One User COMMENTED "$IO_H"; _iof_pm rev-one maintain
    _iof_go; _iof_is green || return 1
    _iof_pm rev-one admin; _iof_go; _iof_is green
  }
  _f_iof_nonwriter() {   # identity-owner-nonwriter-red: an approval from a reviewer with read or triage access (or none) does not count
    _iof_base "$1"; _iof_rv rev-one User APPROVED "$IO_H"
    for _iofw in read triage ''; do
      _iof_pm rev-one "$_iofw"; _iof_go
      _iof_is red || return 1
    done
  }
  _f_iof_bot() {   # identity-owner-bot-reviewer-red: a Bot reviewer with write access and a current approval does not count
    _iof_base "$1"; _iof_rv ci-helper Bot APPROVED "$IO_H"; _iof_pm ci-helper write
    _iof_go; _iof_is red
  }
  _f_iof_ownerrev() {   # identity-owner-owner-reviewer-red: the owner (any case) approving their own PR does not count
    _iof_base "$1"; _iof_rv OWNER-LOGIN User APPROVED "$IO_H"; _iof_pm owner-login write
    _iof_go; _iof_is red
  }
  _f_iof_agentrev() {   # identity-owner-agent-reviewer-red: the declared AGENT_LOGIN (any case) does not count; another human beside it does
    _iof_base "$1" "$(printf 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=agent-login')"
    _iof_rv Agent-Login User APPROVED "$IO_H"; _iof_pm agent-login write
    _iof_go; _iof_is red || return 1
    _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is green
  }
  _iof_malformed() { printf 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=agent-login\nAGENT_LOGIN=agent-login'; }   # AGENT_LOGIN declared twice: malformed
  _f_iof_agentmal() {   # identity-owner-agent-malformed-red: an unknown agent is red even beside a second human's approval
    _iof_base "$1" "$(_iof_malformed)"
    _iof_rv Agent-Login User APPROVED "$IO_H"; _iof_pm agent-login write
    _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red && printf '%s' "$LOUT" | grep -qF 'AGENT_LOGIN' && printf '%s' "$LOUT" | grep -qF 'malformed'
  }
  _f_iof_agentmalonly() {   # identity-owner-agent-malformed-agent-only-red: the agent's own approval, under a malformed dial, does not qualify
    _iof_base "$1" "$(_iof_malformed)"
    _iof_rv Agent-Login User APPROVED "$IO_H"; _iof_pm agent-login write
    _iof_go; _iof_is red
  }
  _f_iof_dialunread() {   # identity-owner-dial-unreadable-red: a dials file that is a symlink (rc 2) is red though a second human approved
    _iof_repo_symlink "$1" || return 1
    _iof_dir "$1" "$IO_H" owner-login; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red && printf '%s' "$LOUT" | grep -qF 'cannot be read'
  }
  _f_iof_treeunread() {   # identity-owner-tree-unreadable-red: a tip whose tree cannot be read is red though a second human approved
    _iof_repo_notree "$1" || return 1
    _iof_dir "$1" "$IO_H" owner-login; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red && printf '%s' "$LOUT" | grep -qF 'tree cannot be read'
  }
  _f_iof_stale() {   # identity-owner-stale-commit-red: an approval of an older commit is no approval of this head
    _iof_base "$1"; _iof_rv rev-one User APPROVED "$IO_H2"; _iof_pm rev-one write
    _iof_go; _iof_is red
  }
  _f_iof_latest() {   # identity-owner-latest-state-red: APPROVED then CHANGES_REQUESTED or DISMISSED (the reviewer's login in another case) cancels; the reverse order approves
    _iof_base "${1}a"; _iof_rv rev-one User APPROVED "$IO_H"; _iof_rv Rev-One User CHANGES_REQUESTED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red || return 1
    _iof_base "${1}b"; _iof_rv rev-one User APPROVED "$IO_H"; _iof_rv Rev-One User DISMISSED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red || return 1
    _iof_base "${1}c"; _iof_rv rev-one User CHANGES_REQUESTED "$IO_H"; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is green
  }
  _f_iof_permfail() {   # identity-owner-perm-read-fails-red: an approval whose permission read failed (or was never made) is never a pass
    _iof_base "$1"; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write 1
    _iof_go; _iof_is red || return 1
    rm -f "$IO_D/perm.rev-one" "$IO_D/perm.rev-one.rc"
    _iof_go; _iof_is red || return 1
    _iof_pm rev-one write; printf '1\n' > "$IO_D/reviews.rc"   # a failed reviews read is red too
    _iof_go; _iof_is red
  }
  _f_iof_fallback() {   # identity-owner-fallback-na: the default tip declares the fallback (one-account with AGENT_LOGIN = the owner, or a bare solo): na
    _iof_base "${1}a" "$(_t3d one-account owner-login)"; _iof_go
    _iof_is na || return 1
    _iof_base "${1}b" MERGE_RELATIONSHIP=solo; _iof_go
    _iof_is na
  }
  _f_iof_headfallback() {   # identity-owner-head-fallback-red: the PR head declares the fallback, the default tip does not: red
    _g901_repo "$1" NONE NONE; _g901_head "$G_R" "$G_B" change "$(_t3d one-account owner-login)"
    [ -n "$G_H" ] || return 1
    _iof_dir "$1" "$G_H" owner-login; _iof_run "$G_R" "$G_H" owner-login User; _iof_ran
    _iof_is red
  }
  _f_iof_headapi() {   # identity-owner-head-from-api: the head is the API's; the event's is older, so the run is superseded whatever the reviews say
    _iof_base "$1"; _iof_dir "$1" "$IO_H2" owner-login; _iof_rv rev-one User APPROVED "$IO_H2"; _iof_pm rev-one write
    _iof_go; _iof_is red && printf '%s' "$LOUT" | grep -qF 'superseded: a newer head exists'
  }
  _f_iof_headdrift() {   # identity-owner-head-drift-red: an approval of the EVENT's head, whose API head has moved on, is red as superseded
    _iof_base "$1"; _iof_dir "$1" "$IO_H2" owner-login; _iof_rv rev-one User APPROVED "$IO_H"; _iof_pm rev-one write
    _iof_go; _iof_is red && printf '%s' "$LOUT" | grep -qF 'superseded: a newer head exists'
  }
  _f_iof_retarget() {   # identity-owner-retarget-red: another branch declares the fallback, the default tip does not: red (the dial is never read from the PR's base)
    _g901_repo "$1" NONE NONE
    ( set -e; cd "$G_R"; git checkout -q -b other; mkdir -p .kit; printf 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=owner-login\n' > .kit/dials.conf
      git add .kit/dials.conf; git commit -qm other; git checkout -q "$G_B" ) >/dev/null 2>&1 || return 1
    _iof_dir "$1" "$IO_H" owner-login; _iof_go
    _iof_is red
  }
  _f_iof_tipfails() {   # identity-owner-tip-fetch-fails-red: a checkout whose HEAD cannot be read is red, never a pass
    G_R="$LROOT/io-$1-repo"; rm -rf "$G_R"; mkdir -p "$G_R"; ( cd "$G_R" && git init -q ) >/dev/null 2>&1 || return 1
    _iof_dir "$1" "$IO_H" owner-login; _iof_go
    _iof_is red && printf '%s' "$LOUT" | grep -qF 'default branch tip cannot be read'
  }
  _f_iof_a5() {   # identity-owner-fallback-agent-not-owner-red: AGENT_LOGIN is not the owner, so the fallback reads team (A5) and the PR is judged: red
    _iof_base "$1" "$(_t3d one-account other-login)"; _iof_go
    _iof_is red
  }
  _f_iof_oneline() {   # identity-owner-one-stdout-line: a demotion prints exactly one stdout line (the helper's team line stays off stdout), and a bad flag is an error
    _iof_base "$1" "$(_t3d one-account other-login)"; _iof_go
    _iof_is red || return 1
    _iof_run "$G_R" nothex owner-login User; _iof_ran
    _iof_is error
  }
  _j323 identity-owner-red _f_iof_red - "identity-owner: a User owner who is the PR author (mixed case) with no approval is red, and the title says to re-run"
  _j323 identity-owner-red-MUT-P1CASE _f_iof_red '/MUT-P1CASE/s/_io_lc "\$_io_own"/printf %s "$_io_own"/' "a case-sensitive owner and author compare reads Owner-Login and owner-login as two people"
  _j323 identity-owner-org-green _f_iof_org - "identity-owner: an Organisation owner is green"
  _j323 identity-owner-distinct-green _f_iof_distinct - "identity-owner: a PR whose author is not the owner is green"
  _j323 identity-owner-distinct-green-MUT-P1CMP _f_iof_distinct '/MUT-P1CMP/s/\[ "\$_io_olc" != "\$_io_alc" \]/false/' "dropping the owner and author comparison reds every PR"
  _j323 identity-owner-approved-green _f_iof_approved - "identity-owner: a current approval by a second human with write, maintain or admin is green, and a later comment does not cancel it"
  _j323 identity-owner-nonwriter-red _f_iof_nonwriter - "identity-owner: an approval from a reviewer with read or triage access (or none) is red"
  _j323 identity-owner-bot-reviewer-red _f_iof_bot - "identity-owner: a Bot reviewer with write access is red"
  _j323 identity-owner-bot-reviewer-red-MUT-P1BOT _f_iof_bot '/MUT-P1BOT/s/^.*$/  :/' "accepting any user.type lets a bot's approval count"
  _j323 identity-owner-owner-reviewer-red _f_iof_ownerrev - "identity-owner: the owner approving their own PR (another case) is red"
  _j323 identity-owner-owner-reviewer-red-MUT-P1SELF _f_iof_ownerrev '/MUT-P1SELF/s/^.*$/  :/' "letting the owner or author count makes a self-approval green"
  _j323 identity-owner-agent-reviewer-red _f_iof_agentrev - "identity-owner: the declared AGENT_LOGIN approving is red; a second human beside it is green"
  _j323 identity-owner-agent-reviewer-red-MUT-P1AGENT _f_iof_agentrev '/MUT-P1AGENT/s/^.*$/  :/' "letting AGENT_LOGIN count makes the agent's approval green"
  _j323 identity-owner-agent-malformed-red _f_iof_agentmal - "identity-owner: a malformed AGENT_LOGIN is red even with a second human's approval, and the line names AGENT_LOGIN and malformed"
  _j323 identity-owner-agent-malformed-red-MUT-IOAGENT-MAL _f_iof_agentmal '/MUT-IOAGENT-MAL/s/\[ "\$PV_REL_AGENTST" = malformed \]/false/' "without the malformed test an unknown agent is judged as if none were declared"
  _j323 identity-owner-agent-malformed-agent-only-red _f_iof_agentmalonly - "identity-owner: under a malformed AGENT_LOGIN the agent's own approval does not qualify"
  _j323 identity-owner-agent-malformed-agent-only-red-MUT-IOAGENT-MAL _f_iof_agentmalonly '/MUT-IOAGENT-MAL/s/\[ "\$PV_REL_AGENTST" = malformed \]/false/' "without the malformed test the agent's own approval qualifies, the harm itself"
  _j323 identity-owner-dial-unreadable-red _f_iof_dialunread - "identity-owner: a dials file that cannot be read (a symlink) is red, and the line says cannot be read"
  _j323 identity-owner-dial-unreadable-red-MUT-IOAGENT-RC _f_iof_dialunread '/MUT-IOAGENT-RC/s/\[ "\$PV_REL_DIALRC" != 0 \] && \[ "\$PV_REL_DIALRC" != 1 \]/false/' "without the dial rc test an unreadable dials file leaves the agent unknown and the walk opens"
  _j323 identity-owner-tree-unreadable-red _f_iof_treeunread - "identity-owner: a tip whose tree cannot be read is red, and the line says tree cannot be read"
  _j323 identity-owner-tree-unreadable-red-MUT-IOAGENT-TREE _f_iof_treeunread '/MUT-IOAGENT-TREE/s@git -C "\$ROOT" cat-file -e "\$_io_tip\^{tree}" 2>/dev/null@true@' "without the tree test a damaged tip reads absent and the walk opens"
  _j323 identity-owner-stale-commit-red _f_iof_stale - "identity-owner: an approval of another commit than the current head is red"
  _j323 identity-owner-stale-commit-red-MUT-P1STALE _f_iof_stale '/MUT-P1STALE/s/^.*$/  :/' "ignoring commit_id lets an approval of an older head count"
  _j323 identity-owner-latest-state-red _f_iof_latest - "identity-owner: APPROVED then CHANGES_REQUESTED or DISMISSED is red; CHANGES_REQUESTED then APPROVED is green"
  _j323 identity-owner-latest-state-red-MUT-P1LATEST _f_iof_latest '/MUT-P1LATEST/s/last\[l\] = \$0 }/if (!(l in last)) last[l] = $0 }/' "taking a reviewer's first review instead of the latest keeps a withdrawn approval"
  _j323 identity-owner-perm-read-fails-red _f_iof_permfail - "identity-owner: a failed or missing permission read, or a failed reviews read, is red"
  _j323 identity-owner-perm-read-fails-red-MUT-P1PERMOPEN _f_iof_permfail '/MUT-P1PERMOPEN/s/return 2/return 0/' "passing on a failed permission read turns a qualifying-but-unproven approval green"
  _j323 identity-owner-fallback-na _f_iof_fallback - "identity-owner: a one-account fallback naming the owner, or a bare solo, on the default tip reads na"
  _j323 identity-owner-head-fallback-red _f_iof_headfallback - "identity-owner: a fallback declared only on the PR head is red"
  _j323 identity-owner-head-fallback-red-MUT-P1HEAD _f_iof_headfallback '/MUT-P1HEAD/s/"\$_io_tip"/"$_io_ev"/' "reading the dial at the PR head lets the PR declare itself out of the check"
  _j323 identity-owner-head-from-api _f_iof_headapi - "identity-owner: the head comes from the API; an event head that differs is red as superseded"
  _j323 identity-owner-head-from-api-MUT-P1PAYLOADHEAD _f_iof_headapi '/MUT-P1PAYLOADHEAD/s/"\$(_io_val api-head)"/"$_io_ev"/' "taking the head from the event payload instead of the API hides a newer head"
  _j323 identity-owner-head-drift-red _f_iof_headdrift - "identity-owner: an approval of the event's old head is red as superseded"
  _j323 identity-owner-head-drift-red-MUT-P1PAYLOADHEAD _f_iof_headdrift '/MUT-P1PAYLOADHEAD/s/"\$(_io_val api-head)"/"$_io_ev"/' "taking the head from the event payload counts an approval of a head that is no longer the PR's"
  _j323 identity-owner-retarget-red _f_iof_retarget - "identity-owner: a fallback declared on another branch (a retarget) is red"
  _j323 identity-owner-retarget-red-MUT-P1BASE _f_iof_retarget '/MUT-P1BASE/s/"\$_io_tip"/other/' "reading the dial at the PR's base lets a retargeted PR read the fallback"
  _j323 identity-owner-tip-fetch-fails-red _f_iof_tipfails - "identity-owner: a default branch tip that cannot be read is red"
  _j323 identity-owner-tip-fetch-fails-red-MUT-P1TIPOPEN _f_iof_tipfails '/MUT-P1TIPOPEN/s/_io_say red/_io_say green/;/MUT-P1TIPOPEN/s/return 1/return 0/' "passing on an unreadable tip opens the check"
  _j323 identity-owner-fallback-agent-not-owner-red _f_iof_a5 - "identity-owner: a fallback whose AGENT_LOGIN is not the owner reads team (A5) and the PR is judged: red"
  _j323 identity-owner-fallback-agent-not-owner-red-MUT-P1A5CALL _f_iof_a5 '/MUT-P1A5CALL/s/^.*$/  :/' "without pv_rel_owner_apply a fallback naming another login reads na"
  _j323 identity-owner-one-stdout-line _f_iof_oneline - "identity-owner: a demotion prints exactly one stdout line, and a malformed flag is an error"

  # =====================================================================================
  # SWAS-901 slice B (B1): in a solo-declared repository the merge verbs (`land` here, `actuate` in promotion-actuate-wired.sh) read the
  # head's `solo-go-bound` runs, refuse a foreign one, re-run a red one and wait for it. `gh` is a PATH stub that serves fixture JSON through
  # the verb's own --jq filter (real jq), logs every call, and sends everything else to lgh's shim. It never reaches a forge. Each cell
  # has one mutant on a layout-carrying COPY of the gate (_j323, J323_COPY=1; the copy must differ from the gate, cmp proves it).
  # =====================================================================================
  _SGW=.github/workflows/solo-go.yml
  _sg_cr() { printf '{"id":%s,"app":{"slug":"%s"},"check_suite":{"id":%s},"status":"%s","conclusion":%s}' "$1" "$2" "$3" "$4" "$5"; }   # <id> <slug> <suite> <status> <conclusion JSON>
  _sg_wr() {   # <id> <path> <event> <suite> <attempt> <status> <conclusion JSON> <base ref|none>
    if [ "$8" = none ]; then _sgw_pr='[]'; else _sgw_pr="[{\"number\":77,\"base\":{\"ref\":\"$8\"}}]"; fi
    printf '{"id":%s,"path":"%s","event":"%s","check_suite_id":%s,"run_attempt":%s,"status":"%s","conclusion":%s,"pull_requests":%s}' "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$_sgw_pr"
  }
  _sg_list() {   # <key> <item>... -> {"<key>":[item,item,...]}
    _sgl_k="$1"; shift; _sgl_o=""
    for _sgl_i in "$@"; do _sgl_o="${_sgl_o:+$_sgl_o,}$_sgl_i"; done
    printf '{"%s":[%s]}\n' "$_sgl_k" "$_sgl_o"
  }
  _sg_gok() { _sg_wr "$1" "$_SGW" pull_request_target "$2" "${3:-1}" completed '"success"' "${4:-main}"; }   # <id> <suite> [<attempt>] [<base>]: a qualifying, green run
  _sg_stub() {   # <name> -> SG_D, the gh stub dir; the caller writes cr.json, wr.json and optionally cr-after.json (served once a re-run was posted)
    SG_D="$LROOT/sg-$1"; rm -rf "$SG_D"; mkdir -p "$SG_D"
    printf '%s\n' '#!/bin/sh' \
      'd=$(dirname "$0"); a="$*"; jqf=.; prev=' \
      'for x in "$@"; do if [ "$prev" = --jq ]; then jqf=$x; fi; prev=$x; done' \
      'case "$a" in' \
      '  *rerun-failed-jobs*) printf "POST %s\n" "$a" >> "$d/log"; if [ -f "$d/rerun-fail" ]; then exit 1; fi; : > "$d/rerun"; exit 0 ;;' \
      '  *check-runs*) printf "CR %s\n" "$a" >> "$d/log"; src=$d/cr.json; if [ -f "$d/rerun" ] && [ -f "$d/cr-after.json" ]; then src=$d/cr-after.json; fi; jq -r "$jqf" < "$src"; exit $? ;;' \
      '  *"actions/runs?head_sha"*) printf "WR %s\n" "$a" >> "$d/log"; jq -r "$jqf" < "$d/wr.json"; exit $? ;;' \
      '  *) exec "$SG_NEXT" "$@" ;;' \
      'esac' > "$SG_D/gh"
    chmod +x "$SG_D/gh"; : > "$SG_D/log"
  }
  _sg_fx() {   # <name> <dial line> <workflow 1|0> -> an origin whose main carries the dial (and the installed workflow); LOSHA is that tip
    mkorigin "$1"
    ( set -e; cd "$LOA"; mkdir -p .kit; printf '%s\n' "$2" > .kit/dials.conf; git add .kit/dials.conf
      if [ "$3" = 1 ]; then mkdir -p .github/workflows; printf '# COPY & ADAPT\nname: solo-go\n' > "$_SGW"; git add "$_SGW"; fi
      git commit -qm "declare"; git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    LOSHA="$(git -C "$LOA" rev-parse HEAD)"; rm -f "$LAND_MARK"
    _sg_stub "$1"
  }
  _sg_land() {   # <stub dir> -> _ld_out, _ldc: one `land` with the stub ahead of lgh's forge shim
    _sgl_d="$1"; _sgl_gh="$(lgh "$LOSHA" "solo maintainer")"
    if _ld_out="$( cd "$LOA" && SG_NEXT="$_sgl_gh/gh" PROMOTION_VERIFY_SG_POLL="${SG_POLL:-2}" PATH="$_sgl_d:$_sgl_gh:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" land \
          --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $LOSHA" --approved-sha "$LOSHA" --approved-by "solo maintainer" --go-by "the owner" \
          --gate release-candidate --rung rc --class control-plane --scope "PR #77" --token "GO: land at $LOSHA" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
    case "$_ld_out" in *'merge relationship: '*) _op323=0 ;; esac
  }
  _sg_merged() { [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ]; }
  _sg_refused() { [ "$_ldc" != 0 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ld_out" | grep -qF -e "$1"; }   # <needle>: refused, nothing merged, and it says why
  _sg_posts() { grep -c '^POST ' "$SG_D/log" || true; }
  _f_t16a() {   # red on the head, a late GO: the verb re-runs, re-reads, sees green and merges
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"failure"')" > "$SG_D/cr.json"
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" > "$SG_D/cr-after.json"
    _sg_list workflow_runs "$(_sg_wr 11 "$_SGW" pull_request_target 101 1 completed '"failure"' main)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_merged && [ "$(_sg_posts)" = 1 ] && [ "$(sed -n '$p' "$SG_D/log" | cut -c1-5)" != 'POST ' ]
  }
  _f_t16b() {   # red forever: one re-run, then refused at the bound, naming the run; nothing merged
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"failure"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_wr 11 "$_SGW" pull_request_target 101 1 completed '"failure"' main)" > "$SG_D/wr.json"
    SG_POLL=1; _sg_land "$SG_D"; SG_POLL=2
    _sg_refused 'run 11' && [ "$(_sg_posts)" = 1 ] && printf '%s' "$_ld_out" | grep -qF 'Nothing was merged'
  }
  _f_t17a() {   # three qualifying runs (opened, ready_for_review, a second attempt), all green: merges
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" "$(_sg_cr 2 github-actions 102 completed '"success"')" "$(_sg_cr 3 github-actions 103 completed '"success"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101)" "$(_sg_gok 12 102)" "$(_sg_gok 13 103 2)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_merged && [ "$(_sg_posts)" = 0 ]
  }
  _f_t17b() {   # plus a green job of the same name from another workflow on `pull_request`: refused naming it, no re-run
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" "$(_sg_cr 2 github-actions 104 completed '"success"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101)" "$(_sg_wr 14 .github/workflows/x.yml pull_request 104 1 completed '"success"' main)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_refused 'x.yml' && [ "$(_sg_posts)" = 0 ]
  }
  _f_t17c() {   # one check suite that joins two workflow runs is ambiguous: refused
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101)" "$(_sg_gok 12 101)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_refused 'check suite 101'
  }
  _f_t17d() {   # a green run whose PR base is not the default branch (S-1 residual): refused naming the base
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101 1 feature)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_refused 'base feature'
  }
  _f_t17e() {   # a check run from another app: refused
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 my-bot 101 completed '"success"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101)" > "$SG_D/wr.json"
    _sg_land "$SG_D"
    _sg_refused 'my-bot'
  }
  _f_t17f() {   # an older green and a newer red on one head, the re-run stays red: refused, only the red run re-run
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"success"')" "$(_sg_cr 2 github-actions 102 completed '"failure"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_gok 11 101)" "$(_sg_wr 12 "$_SGW" pull_request_target 102 1 completed '"failure"' main)" > "$SG_D/wr.json"
    SG_POLL=1; _sg_land "$SG_D"; SG_POLL=2
    _sg_refused 'run 12' && [ "$(_sg_posts)" = 1 ] && grep -q '^POST .*runs/12/' "$SG_D/log"
  }
  _f_t18() {   # a TEAM base, the same red stubs: the verb never asks about solo-go-bound
    _sg_fx "$1" MERGE_RELATIONSHIP=team 1
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"failure"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_wr 11 "$_SGW" pull_request_target 101 1 completed '"failure"' main)" > "$SG_D/wr.json"
    LGH_NOREV=""; SG_POLL=1; _sg_land "$SG_D"; SG_POLL=2; LGH_NOREV=1
    _sg_merged && [ ! -s "$SG_D/log" ]
  }
  _f_t18b() {   # solo but no installed workflow on the tip: one N/A line, nothing read, today's path
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 0
    _sg_list check_runs "$(_sg_cr 1 github-actions 101 completed '"failure"')" > "$SG_D/cr.json"
    _sg_list workflow_runs "$(_sg_wr 11 "$_SGW" pull_request_target 101 1 completed '"failure"' main)" > "$SG_D/wr.json"
    SG_POLL=1; _sg_land "$SG_D"; SG_POLL=2
    _sg_merged && [ ! -s "$SG_D/log" ] && printf '%s' "$_ld_out" | grep -qF 'solo-go-bound: not installed'
  }
  J323_COPY=1; LGH_NOREV=1
  _j323 T16a _f_t16a - "solo, a red solo-go-bound on the head: the verb re-runs it, re-reads, and merges once it is green"
  _j323 T16am _f_t16a 's@^    sleep "\$_sgstep"; _sgt=.*$@    return 0@' "returning after the re-run without reading again merges before the forge answered"
  _j323 T16b _f_t16b - "solo, red forever: one re-run, then refused at the bound naming the run, nothing merged"
  _j323 T16bm _f_t16b 's@^    if \[ "\$_sgt" -ge "\$_sgb" \]; then@    if [ "$_sgt" -ge "$_sgb" ]; then return 0@' "treating the bound as success merges on a red check"
  _j323 T16bs _f_t16b 's@^  pv_sg_gate land .*$@  :@' "land without the call site never reads solo-go-bound"
  _f_t16g() {   # no solo-go-bound run on the head at all (the verdict `none`): the refusal says so, in its own words
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 1
    _sg_list check_runs > "$SG_D/cr.json"; _sg_list workflow_runs > "$SG_D/wr.json"
    SG_POLL=1; _sg_land "$SG_D"; SG_POLL=2
    _sg_refused 'no solo-go-bound run exists on this head' && [ "$(_sg_posts)" = 0 ]
  }
  _j323 T16g _f_t16g - "solo, no solo-go-bound run on the head: refused at the bound saying no run exists, not that the GO is missing"
  _j323 T16gm _f_t16g '/MUT-SG-NONE$/d' "without the verdict-specific wording a missing run reads like a missing GO"
  _j323 T17a _f_t17a - "three qualifying runs on one head, all green, are not refused for being several"
  _j323 T17am _f_t17a 's@^      total++$@      if (++total > 1) { print "foreign more than one run"; fin = 1; exit }@' "refusing on more than one run blocks the re-run and the ready_for_review runs"
  _j323 T17b _f_t17b - "a green same-named job from another workflow on pull_request is refused naming it, and nothing is re-run"
  _j323 T17bm _f_t17b '/^      if (pth\[\$3\] != /d' "without the path and event rule a spoofing workflow's green merges"
  _j323 T17c _f_t17c - "one check suite joining two workflow runs is refused"
  _j323 T17cm _f_t17c '/^      if (cnt\[\$3\] != 1)/d' "without the join rule an ambiguous suite is judged by whichever run came last"
  _j323 T17d _f_t17d - "a green run whose PR base is a feature branch is refused naming the base"
  _j323 T17dm _f_t17d '/^      if (bas\[\$3\] != def)/d' "without the base rule a run for another base counts"
  _j323 T17e _f_t17e - "a check run from an app other than github-actions is refused"
  _j323 T17em _f_t17e '/^      if (\$2 != "github-actions")/d' "without the app rule a bot's check counts"
  _j323 T17f _f_t17f - "an older green beside a newer red is red: only the red run is re-run, and it is refused at the bound"
  _j323 T17fm _f_t17f 's@^      if (\$4 != "completed") pend = 1$@      if ($5 == "success") ok1 = 1; if ($4 != "completed") pend = 1@;s@^      else if (red) print "red " ids$@      else if (red \&\& !ok1) print "red " ids@' "accepting any green run beside a red one merges on the older head state"
  _j323 T18 _f_t18 - "a team base: the verb never reads solo-go-bound, runs nothing, and merges as before"
  _j323 T18m _f_t18 '/^  \[ "\$PV_REL" = solo \] || return 0$/d' "without the solo gate a team repository is asked about solo-go-bound"
  _j323 T18b _f_t18b - "solo with no installed workflow on the tip: one N/A line and today's path, nothing read"
  _j323 T18bm _f_t18b 's@^  if ! pv_sg_installed; then$@  if false; then@' "without the installed test a solo repository without the workflow is refused for want of a run"
  # SWAS-901 slice B, HO4: a solo `land` prints the handover line twice (after the relationship line, before the success text) and its success text no
  # longer says "authenticated non-author forge approval" (nothing authenticated a solo GO); HO4m1-m3 each undo one of the three on a COPY of the gate.
  _HO4='land: From here the agent merges on your recorded GO; the owner'"'"'s per-PR act is the GO only.'
  _f_ho4() {
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 0
    _sg_land "$SG_D"
    _sg_merged && [ "$(printf '%s\n' "$_ld_out" | grep -cxF -e "$_HO4")" = 2 ] && printf '%s' "$_ld_out" | grep -qF 'merged on your recorded GO' \
      && ! printf '%s' "$_ld_out" | grep -qF 'authenticated non-author'
  }
  _j323 HO4 _f_ho4 - "a solo land prints the handover line twice and a success text that does not claim a forge approval"
  _j323 HO4m1 _f_ho4 's@^  pv_handover land .*MUT-HO-REL$@  :@' "without the print after the relationship line the count is one"
  _j323 HO4m2 _f_ho4 's@^  pv_handover land .*MUT-HO-OK$@  :@' "without the print before the success text the count is one"
  _j323 HO4m3 _f_ho4 's@merged on your recorded GO, bound to the head sha@merged on an authenticated non-author forge approval@' "reverting the solo success text claims a forge approval that no forge gave"
  J323_COPY=0; LGH_NOREV=""

  # =====================================================================================
  # SWAS-1084 V1 (design C0b): `land` refuses when the repository's owner, read from the forge API, is a User whose login is the session's own
  # (case-insensitive), outside a solo fallback, BEFORE any note or merge. Every cell runs a TEAM base (the fallback is exempt) and asserts its
  # OWN line; the refused cells also assert no note on origin or in the clone's ledger. Only an installation-token 403 passes `user` (with a notice).
  # MUT-V1URL reads the owner from the origin URL (whose owner differs from the API's here); MUT-V1OPEN passes on a failed read; MUT-V1ANY403
  # passes on any 403. Each mutant is run by _j323 against a COPY of the gate and passes only when its cell then FAILS.
  # =====================================================================================
  _v1_run() {   # <cell name> <LGH_V1 mode|-> -> one team `land`, _ld_out and _ldc
    _sg_fx "$1" MERGE_RELATIONSHIP=team 0
    if [ "$2" = - ]; then LGH_V1=""; else LGH_V1="$2"; fi
    _sg_land "$SG_D"; LGH_V1=""
  }
  _v1_nonote() { ! onote "$LOSHA" && ! git -C "$LOA" notes --ref="$LR2" show "$LOSHA" >/dev/null 2>&1; }
  _f_v1a() {   # the owner is the session (another case): refused, no note, nothing merged
    _v1_run "$1" session
    _sg_refused "LAND REFUSED: 'V1-Session' owns this repository" && _v1_nonote
  }
  _f_v1b() {   # an Organisation owner: allowed, merged
    _v1_run "$1" org
    _sg_merged && ! printf '%s' "$_ld_out" | grep -qF 'REFUSED'
  }
  _f_v1c() {   # an installation token (403 + the integration text) passes `user` with a notice, and the repos read still runs: merged
    _v1_run "$1" inst403
    _sg_merged && printf '%s' "$_ld_out" | grep -qF 'NOTICE — the session is an App installation token'
  }
  _f_v1d() {   # any other 403 on `user` (a secondary rate limit) refuses
    _v1_run "$1" rl403
    _sg_refused "LAND REFUSED: the session's login could not be read" && _v1_nonote
  }
  _f_v1e() {   # the owner read fails: refused
    _v1_run "$1" readfail
    _sg_refused "LAND REFUSED: the repository's owner could not be read" && _v1_nonote
  }
  _f_v1f() {   # a stderr warning beside a valid login that IS the owner: still refused (the warning must not make the compare unequal)
    _v1_run "$1" noise
    _sg_refused "LAND REFUSED: 'V1-Session' owns this repository" && _v1_nonote
  }
  _f_v1g() {   # an owner type that is neither User nor Organization (empty here): refused, no note
    _v1_run "$1" typeunk
    _sg_refused "LAND REFUSED: the repository's owner type is neither User nor Organization" && _v1_nonote
  }
  _f_v1h() {   # a session login holding a newline (two lines on stdout): refused by the single-plain-login check
    _v1_run "$1" nlogin
    _sg_refused "LAND REFUSED: the session's login is not a single plain login" && _v1_nonote
  }
  _f_v1i() {   # a 40-byte session login: refused by the length check
    _v1_run "$1" longlogin
    _sg_refused "LAND REFUSED: the session's login is longer than a forge login can be" && _v1_nonote
  }
  _f_v1j() {   # a session login that reads exactly null (jq's answer for an absent login): refused, never compared
    _v1_run "$1" nulllogin
    _sg_refused "LAND REFUSED: the session's login is not a single plain login" && _v1_nonote
  }
  J323_COPY=1; LGH_NOREV=""
  _j323 land-owner-login-null-refused _f_v1j - "V1: a session login that reads null refuses"
  _j323 land-owner-type-unknown-refused _f_v1g - "V1: an owner type that is neither User nor Organization refuses (it never reads as a pass)"
  _j323 land-owner-type-unknown-refused-MUT-V1TYPE _f_v1g '/MUT-V1TYPE$/d' "without the type allowlist an unknown owner type passes the owner check"
  _j323 land-owner-login-newline-refused _f_v1h - "V1: a session login of two lines refuses"
  _j323 land-owner-login-long-refused _f_v1i - "V1: a 40-byte session login refuses"
  _j323 land-owner-stderr-noise-refused _f_v1f - "V1: a stderr warning beside the session's login does not turn the owner compare into a pass"
  _j323 land-owner-stderr-noise-refused-MUT-V1MERGE _f_v1f '/MUT-V1MERGE$/s@.*@  if ! _ov_sess="$(gh api user --jq .login 2>\&1)"; then@' "restoring the merged stdout+stderr capture puts the warning in the login, so the plain-login check refuses first with a different line and the owner-refusal cell reds"
  _j323 land-owner-session-refused _f_v1a - "V1: an owner who is the session (in another case) -> refused before any note, nothing merged"
  _j323 land-owner-session-refused-MUT-V1URL _f_v1a '/MUT-V1URL$/s@.*@  _ov_rc=0; _ov_own="$(git remote get-url origin | awk -F/ '\''{print $(NF-1)}'\''; echo User)"@' "reading the owner from the URL (a plain login that differs from the API's, which is the session) passes V1, so the merge runs and the refusal cell reds"
  _j323 land-owner-org-allowed _f_v1b - "V1: an Organisation owner is allowed and merges"
  _j323 land-owner-installation-403-notice _f_v1c - "V1: an installation token's 403 passes with a notice, and the owner read still runs"
  _j323 land-owner-ratelimit-403-refused _f_v1d - "V1: any other 403 on the session read refuses"
  _j323 land-owner-ratelimit-403-refused-MUT-V1ANY403 _f_v1d '/MUT-V1ANY403$/s@.*@      *HTTP*) _ov_inst=1 ;;@' "passing on any 403 merges for a rate-limited session"
  _j323 land-owner-read-fails-refused _f_v1e - "V1: a failed owner read refuses"
  _j323 land-owner-read-fails-refused-MUT-V1OPEN _f_v1e '/MUT-V1OPEN$/d' "without the guard line a failed owner read falls through to the owner-type check, which refuses with a different line, so the read-fails cell reds"
  J323_COPY=0

  # =====================================================================================
  # SWAS-1084 PR 3, Task 2: the promotion-verify reader (plan sections 3, 4 and 6; E4 C1, C2, Q5). The reader's functions are re-extracted from
  # $VERIFY on EVERY call (so a mutant copy is what runs) into one file a throwaway `sh -c` driver sources; each fixture row is a real commit
  # in a throwaway repository, read through pv_rel_from_tip and then pv_rel_owner_apply (the owner step V1 and go-bound will call). Rows F1-F26
  # are the plan's parity table; the owner of a MALFORMED row is the malformed text itself, so a gate that let it through would GRANT.
  # =====================================================================================
  _pr_p39="$(printf '%039d' 0 | tr 0 a)"; _pr_p40="${_pr_p39}a"; _pr_cr="$(printf '\r')"
  _pr_h() {   # the reader's functions out of $VERIFY into $LROOT/prh.fns
    for _prf in pv_rel_blob pv_rel_governance pv_rel_team pv_rel_login_ok pv_rel_agent_read pv_rel_approvers_read pv_rel_from_tip pv_rel_owner_apply; do
      sed -n "/^$_prf() {/,/^}/p" "$VERIFY"
    done > "$LROOT/prh.fns"
  }
  _PR_DRV='ROOT=$1; . "$2"; pv_rel_from_tip land "$3" main; pv_rel_owner_apply land "$4" "$5"; printf "REL=%s AGENT=%s AST=%s APPS=%s APST=%s\n" "$PV_REL" "$PV_REL_AGENT" "$PV_REL_AGENTST" "$PV_REL_APPROVERS" "$PV_REL_APPST"'
  _PR_LOGIN='. "$1"; if pv_rel_login_ok "$2"; then echo ok; else echo bad; fi'
  _pr_row() {   # <dial|NONE> <CLAUDE.md|NONE> <owner> <type> -> PR_OUT and PR_REL, PR_AGENT, PR_AST, PR_APPS, PR_APST (the text escapes of printf %b are read)
    rm -rf "$LROOT/prr"; mkdir -p "$LROOT/prr"
    ( set -e; cd "$LROOT/prr"; git init -q; git config core.autocrlf false; git config core.safecrlf false; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt
      if [ "$1" != NONE ]; then mkdir -p .kit; printf '%b\n' "$1" > .kit/dials.conf; fi
      if [ "$2" != NONE ]; then printf '%b\n' "$2" > CLAUDE.md; fi
      git add -A; git commit -qm row ) >/dev/null 2>&1 || return 1
    _pr_tip="$(git -C "$LROOT/prr" rev-parse HEAD)"; _pr_h
    PR_OUT="$(sh -c "$_PR_DRV" prh "$LROOT/prr" "$LROOT/prh.fns" "$_pr_tip" "$3" "$4" 2>&1)" || true
    case "$PR_OUT" in *'REL='*) _op323=0 ;; esac
    PR_REL="$(printf '%s\n' "$PR_OUT" | sed -n 's/^REL=\([a-z]*\) .*/\1/p')"
    PR_AGENT="$(printf '%s\n' "$PR_OUT" | sed -n 's/^REL=.* AGENT=\(.*\) AST=.*/\1/p')"
    PR_AST="$(printf '%s\n' "$PR_OUT" | sed -n 's/^REL=.* AST=\([a-z]*\) APPS=.*/\1/p')"
    PR_APPS="$(printf '%s\n' "$PR_OUT" | sed -n 's/^REL=.* APPS=\(.*\) APST=.*/\1/p')"
    PR_APST="$(printf '%s\n' "$PR_OUT" | sed -n 's/^REL=.* APST=\([a-z]*\)$/\1/p')"
  }
  _pr_want() {   # <row> <solo|team> <dial|NONE> <CLAUDE.md|NONE> <owner> <type> -> 0 when the row reads as wanted (PV_REL=solo is "the fallback holds")
    _pr_row "$3" "$4" "$5" "$6" || { LOUT="$1: the fixture commit failed"; return 1; }
    [ "$PR_REL" = "$2" ] && return 0
    LOUT="$1: want $2, got '$PR_REL'; out=$PR_OUT"; return 1
  }
  _PR_D1='MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN='
  _PR_GT='- **Governance** (§ solo/team): team'
  _f_pv1084_parity() {   # F1-F26 (plan section 4) through pv_rel_from_tip, then pv_rel_owner_apply with the row's owner
    LOUT=""
    _pr_want F1 solo "${_PR_D1}owner-login" NONE owner-login User \
      && _pr_want F2 team 'MERGE_RELATIONSHIP=one-account' NONE owner-login User \
      && _pr_want F3 team "${_PR_D1}other-login" NONE owner-login User \
      && _pr_want F4 solo "${_PR_D1}OWNER-LOGIN" NONE owner-login User \
      && _pr_want F5-space team "${_PR_D1}owner login" NONE 'owner login' User \
      && _pr_want F5-quote team "${_PR_D1}'owner-login'" NONE "'owner-login'" User \
      && _pr_want F5-40 team "${_PR_D1}${_pr_p40}" NONE "$_pr_p40" User \
      && _pr_want F5-empty team "${_PR_D1}" NONE owner-login User \
      && _pr_want F6 team "${_PR_D1}other-login\nAGENT_LOGIN=owner-login" NONE owner-login User \
      && _pr_want F7 solo 'MERGE_RELATIONSHIP=solo' NONE owner-login User \
      && _pr_want F8 team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=other-login' NONE owner-login User \
      && _pr_want F9 team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=owner login' NONE 'owner login' User \
      && _pr_want F10 team "${_PR_D1}owner-login" "$_PR_GT" owner-login User \
      && _pr_want F11 team "${_PR_D1}owner-login" NONE owner-login Organization \
      && _pr_want F12 team 'MERGE_RELATIONSHIP=One-Account\nAGENT_LOGIN=owner-login' NONE owner-login User \
      && _pr_want F13 team 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=owner-login' NONE owner-login User \
      && _pr_want F14 team "${_PR_D1}acme-app[bot]" NONE owner-login User \
      && _pr_want F15-39 solo "${_PR_D1}${_pr_p39}" NONE "$_pr_p39" User \
      && _pr_want F15-40 team "${_PR_D1}${_pr_p40}" NONE "$_pr_p40" User \
      && _pr_want F16 team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=other-login' NONE owner-login User \
      && _pr_want F17 team "${_PR_D1}owner-login" "$_PR_GT" owner-login User \
      && _pr_want F18 team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=owner-login' "$_PR_GT" owner-login User \
      && _pr_want F19 team "${_PR_D1}owner-login\nAGENT_LOGIN=owner-login" NONE owner-login User \
      && _pr_want F20 solo "${_PR_D1}  owner-login  " NONE owner-login User \
      && _pr_want F20-tab solo "${_PR_D1}\towner-login\t" NONE owner-login User \
      && _pr_want F21 team "${_PR_D1}owner-login extra" NONE owner-login User \
      && _pr_want F22 team "${_PR_D1}owner-login # note" NONE owner-login User \
      && _pr_want F23 team "${_PR_D1}\"owner-login\"" NONE owner-login User \
      && _pr_want F24 team "${_PR_D1}owner-login\r" NONE "owner-login$_pr_cr" User \
      && _pr_want F26 team "${_PR_D1}" NONE owner-login User \
      && _pr_row "${_PR_D1}owner-login\nAPPROVER=bee one" NONE owner-login User \
      && [ "$PR_REL" = solo ] && [ -z "$PR_APPS" ] && [ "$PR_APST" = malformed ] || { [ -n "${LOUT:-}" ] || LOUT="F25: want a void approver set; out=$PR_OUT"; return 1; }
  }
  _f_pv1084_agentbad() {   # design C6: a malformed AGENT_LOGIN (F5, F6, F9) never grants, and reads as not declared
    _pab_ok() { [ "$PR_REL" = team ] && [ -z "$PR_AGENT" ] && [ "$PR_AST" = malformed ] || { LOUT="a malformed AGENT_LOGIN read rel=$PR_REL agent=$PR_AGENT state=$PR_AST; out=$PR_OUT"; return 1; }; }
    _pr_row "${_PR_D1}owner login" NONE 'owner login' User || return 1; _pab_ok || return 1
    _pr_row "${_PR_D1}other-login\nAGENT_LOGIN=owner-login" NONE owner-login User || return 1; _pab_ok || return 1
    _pr_row 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=owner login' NONE 'owner login' User || return 1; _pab_ok || return 1
  }
  _f_pv1084_appbad() {   # E4 Q5: one malformed APPROVER line voids the WHOLE set; the fallback itself is untouched
    _pr_row "${_PR_D1}owner-login\nAPPROVER=good-one\nAPPROVER=bad one" NONE owner-login User || return 1
    [ "$PR_REL" = solo ] && [ -z "$PR_APPS" ] && [ "$PR_APST" = malformed ]
  }
  _f_pv1084_appdup() {   # E4 Q5: duplicate approvers fold into one, case-insensitively
    _pr_row "${_PR_D1}owner-login\nAPPROVER=Bee-One\nAPPROVER=bee-one\nAPPROVER=two-two" NONE owner-login User || return 1
    [ "$PR_APPS" = 'bee-one two-two' ] && [ "$PR_APST" = ok ]
  }
  _f_pv1084_login() {   # E4 C2: the login rule, seven cases (a 39-byte core, a 40-byte core, x[bot], 39+[bot], [bot] alone, x[bot][bot], x[BOT])
    _pr_h
    _prl() { sh -c "$_PR_LOGIN" prh "$LROOT/prh.fns" "$1" 2>&1; }
    case "$(_prl "$_pr_p39")" in ok|bad) _op323=0 ;; esac
    [ "$(_prl "$_pr_p39")" = ok ] && [ "$(_prl "$_pr_p40")" = bad ] && [ "$(_prl 'x[bot]')" = ok ] && [ "$(_prl "${_pr_p39}[bot]")" = ok ] \
      && [ "$(_prl '[bot]')" = bad ] && [ "$(_prl 'x[bot][bot]')" = bad ] && [ "$(_prl 'x[BOT]')" = bad ] || { LOUT="the login rule disagrees on a case"; return 1; }
  }
  # SWAS-1084 PR 4, Task 2 (E5 G1): the read-only `rel-read` verb. Each cell builds a throwaway repository and runs the verb from inside it, so a mutant
  # copy of $VERIFY is what runs. _op323 goes to 0 only when stdout holds the whole line `rel-read: v1` somewhere (the cell judges the five-line grammar), so a mutant that breaks the verb outright fails loud.
  _rrd_build() {   # <dial|NONE> <CLAUDE.md|NONE> -> RRD_REPO, RRD_TIP (the text escapes of printf %b are read)
    rm -rf "$LROOT/rrd"; mkdir -p "$LROOT/rrd"
    ( set -e; cd "$LROOT/rrd"; git init -q; git config core.autocrlf false; git config core.safecrlf false; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt
      if [ "$1" != NONE ]; then mkdir -p .kit; printf '%b\n' "$1" > .kit/dials.conf; fi
      if [ "$2" != NONE ]; then printf '%b\n' "$2" > CLAUDE.md; fi
      git add -A; git commit -qm row ) >/dev/null 2>&1 || return 1
    RRD_REPO="$LROOT/rrd"; RRD_TIP="$(git -C "$RRD_REPO" rev-parse HEAD)"
  }
  _rrd_exec() {   # <rel-read args> -> RRD_OUT (stdout only), RRD_ERR (stderr), RRD_RC
    if RRD_OUT="$(cd "$RRD_REPO" && $VSH "$VERIFY" rel-read "$@" 2>"$LROOT/rrd.err")"; then RRD_RC=0; else RRD_RC=$?; fi
    RRD_ERR="$(cat "$LROOT/rrd.err")"
    if printf '%s\n' "$RRD_OUT" | grep -qxF 'rel-read: v1'; then _op323=0; fi
  }
  _rrd_run() { _rrd_exec --tip "${3:-$RRD_TIP}" --branch main --repo-owner "$1" --repo-owner-type "$2"; }   # <owner> <type> [<tip>]
  _rrd_ln() { printf '%s\n' "$RRD_OUT" | sed -n "${1}p"; }
  _rrd_five() {   # RRD_OUT is exactly the five grammar lines, in order
    [ "$(printf '%s\n' "$RRD_OUT" | wc -l | tr -d ' ')" = 5 ] && [ "$(_rrd_ln 1)" = 'rel-read: v1' ] || return 1
    case "$(_rrd_ln 2)" in 'rel: '*) ;; *) return 1 ;; esac
    case "$(_rrd_ln 3)" in 'agent: '*) ;; *) return 1 ;; esac
    case "$(_rrd_ln 4)" in 'approvers: '*) ;; *) return 1 ;; esac
    case "$(_rrd_ln 5)" in 'owner: '*) ;; *) return 1 ;; esac
  }
  _rrd_want() {   # <row> <fallback|team> <agent line or -> <dial|NONE> <CLAUDE.md|NONE> <owner> <type> -> rc 0 when the verb reads the row as wanted
    _rrd_build "$4" "$5" || { LOUT="$1: the fixture commit failed"; return 1; }
    _rrd_run "$6" "$7"
    if [ "$RRD_RC" != 0 ] || [ "$(_rrd_ln 2)" != "rel: $2" ]; then LOUT="$1: want rel: $2, got rc=$RRD_RC out=$RRD_OUT"; return 1; fi
    [ "$3" = - ] && return 0
    [ "$(_rrd_ln 3)" = "agent: $3" ] && return 0
    LOUT="$1: want agent: $3; out=$RRD_OUT"; return 1
  }
  _f_rrd_grammar() {   # F1-F26 (PR 3 plan section 4) through the verb, with each row's owner; the agent line is read on the rows a raw print would break
    LOUT=""
    _rrd_want F1 fallback 'ok owner-login' "${_PR_D1}owner-login" NONE owner-login User \
      && _rrd_want F2 team - 'MERGE_RELATIONSHIP=one-account' NONE owner-login User \
      && _rrd_want F3 team 'ok other-login' "${_PR_D1}other-login" NONE owner-login User \
      && _rrd_want F4 fallback 'ok OWNER-LOGIN' "${_PR_D1}OWNER-LOGIN" NONE owner-login User \
      && _rrd_want F5-space team 'malformed' "${_PR_D1}owner login" NONE 'owner login' User \
      && _rrd_want F5-quote team - "${_PR_D1}'owner-login'" NONE "'owner-login'" User \
      && _rrd_want F5-40 team - "${_PR_D1}${_pr_p40}" NONE "$_pr_p40" User \
      && _rrd_want F5-empty team - "${_PR_D1}" NONE owner-login User \
      && _rrd_want F6 team - "${_PR_D1}other-login\nAGENT_LOGIN=owner-login" NONE owner-login User \
      && _rrd_want F7 fallback 'undeclared' 'MERGE_RELATIONSHIP=solo' NONE owner-login User \
      && _rrd_want F8 team - 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=other-login' NONE owner-login User \
      && _rrd_want F9 team - 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=owner login' NONE 'owner login' User \
      && _rrd_want F10 team - "${_PR_D1}owner-login" "$_PR_GT" owner-login User \
      && _rrd_want F11 team - "${_PR_D1}owner-login" NONE owner-login Organization \
      && _rrd_want F12 team - 'MERGE_RELATIONSHIP=One-Account\nAGENT_LOGIN=owner-login' NONE owner-login User \
      && _rrd_want F13 team - 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=owner-login' NONE owner-login User \
      && _rrd_want F14 team 'ok acme-app[bot]' "${_PR_D1}acme-app[bot]" NONE owner-login User \
      && _rrd_want F15-39 fallback - "${_PR_D1}${_pr_p39}" NONE "$_pr_p39" User \
      && _rrd_want F15-40 team - "${_PR_D1}${_pr_p40}" NONE "$_pr_p40" User \
      && _rrd_want F16 team - 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=other-login' NONE owner-login User \
      && _rrd_want F17 team - "${_PR_D1}owner-login" "$_PR_GT" owner-login User \
      && _rrd_want F18 team - 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=owner-login' "$_PR_GT" owner-login User \
      && _rrd_want F19 team - "${_PR_D1}owner-login\nAGENT_LOGIN=owner-login" NONE owner-login User \
      && _rrd_want F20 fallback 'ok owner-login' "${_PR_D1}  owner-login  " NONE owner-login User \
      && _rrd_want F20-tab fallback 'ok owner-login' "${_PR_D1}\towner-login\t" NONE owner-login User \
      && _rrd_want F21 team 'malformed' "${_PR_D1}owner-login extra" NONE owner-login User \
      && _rrd_want F22 team 'malformed' "${_PR_D1}owner-login # note" NONE owner-login User \
      && _rrd_want F23 team 'malformed' "${_PR_D1}\"owner-login\"" NONE owner-login User \
      && _rrd_want F24 team - "${_PR_D1}owner-login\r" NONE "owner-login$_pr_cr" User \
      && _rrd_want F26 team - "${_PR_D1}" NONE owner-login User \
      && _rrd_want F25 fallback - "${_PR_D1}owner-login\nAPPROVER=bee one" NONE owner-login User \
      && [ "$(_rrd_ln 4)" = 'approvers: malformed' ] || { [ -n "${LOUT:-}" ] || LOUT="F25: want approvers: malformed; out=$RRD_OUT"; return 1; }
  }
  _f_rrd_demoted() {   # a fallback whose agent is not the owner is team and says demoted; one whose agent is the owner holds
    _rrd_build "${_PR_D1}other-login" NONE || return 1
    _rrd_run owner-login User
    [ "$RRD_RC" = 0 ] && [ "$(_rrd_ln 2)" = 'rel: team' ] && [ "$(_rrd_ln 5)" = 'owner: demoted' ] || { LOUT="demoted: rc=$RRD_RC out=$RRD_OUT"; return 1; }
    _rrd_build "${_PR_D1}owner-login" NONE || return 1
    _rrd_run owner-login User
    [ "$RRD_RC" = 0 ] && [ "$(_rrd_ln 2)" = 'rel: fallback' ] && [ "$(_rrd_ln 5)" = 'owner: held' ] || { LOUT="held: rc=$RRD_RC out=$RRD_OUT"; return 1; }
    _rrd_build NONE NONE || return 1
    _rrd_run owner-login User
    [ "$RRD_RC" = 0 ] && [ "$(_rrd_ln 2)" = 'rel: team' ] && [ "$(_rrd_ln 5)" = 'owner: not-judged' ] || { LOUT="not-judged: rc=$RRD_RC out=$RRD_OUT"; return 1; }
  }
  _rrd_is_error() {   # <reason> -> the five error lines and rc 2
    [ "$RRD_RC" = 2 ] && _rrd_five && [ "$(_rrd_ln 2)" = "rel: error $1" ] && [ "$(_rrd_ln 3)" = 'agent: undeclared' ] \
      && [ "$(_rrd_ln 4)" = 'approvers: undeclared' ] && [ "$(_rrd_ln 5)" = 'owner: not-judged' ]
  }
  _f_rrd_ownermissing() {   # a fallback with an agent and no usable owner is an error, not a guess
    _rrd_build "${_PR_D1}owner-login" NONE || return 1
    _rrd_run '' User; _rrd_is_error owner-missing || { LOUT="empty owner: rc=$RRD_RC out=$RRD_OUT"; return 1; }
    _rrd_run owner-login user; _rrd_is_error owner-missing || { LOUT="type user: rc=$RRD_RC out=$RRD_OUT"; return 1; }
  }
  _f_rrd_unfetched() {   # a 40-hex tip that is not in the repository is tip-absent, never a team reading
    _rrd_build "${_PR_D1}owner-login" NONE || return 1
    _rrd_run owner-login User "$(printf '%040d' 0 | tr 0 b)"
    _rrd_is_error tip-absent || { LOUT="unfetched tip: rc=$RRD_RC out=$RRD_OUT"; return 1; }
  }
  _f_rrd_five() {   # exactly five stdout lines on a fallback, a team reading and each of the three errors; nothing from a helper reaches stdout
    _rrd_build "${_PR_D1}owner-login" NONE || return 1
    _rrd_run owner-login User; _rrd_five || { LOUT="fallback: out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_run other-login User; _rrd_five || { LOUT="demoted: out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_run '' User; _rrd_five && [ "$RRD_RC" = 2 ] || { LOUT="owner-missing: rc=$RRD_RC out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_run owner-login User "$(printf '%040d' 0 | tr 0 b)"; _rrd_five && [ "$RRD_RC" = 2 ] || { LOUT="tip-absent: rc=$RRD_RC out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_exec --tip nothex --branch main --repo-owner owner-login --repo-owner-type User
    _rrd_five && _rrd_is_error usage || { LOUT="usage: rc=$RRD_RC out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_exec --bogus
    _rrd_five && _rrd_is_error usage || { LOUT="unknown arg: rc=$RRD_RC out=$RRD_OUT err=$RRD_ERR"; return 1; }
    _rrd_build NONE NONE || return 1
    _rrd_run owner-login User; _rrd_five || { LOUT="team: out=$RRD_OUT err=$RRD_ERR"; return 1; }
  }
  _f_rrd_appisagent() {   # an approver equal to the agent reads malformed-agent, with the agent restored; a plain bad line stays malformed
    _rrd_build "${_PR_D1}owner-login\nAPPROVER=owner-login\nAPPROVER=bee-one" NONE || return 1
    _rrd_run owner-login User
    [ "$RRD_RC" = 0 ] && [ "$(_rrd_ln 3)" = 'agent: ok owner-login' ] && [ "$(_rrd_ln 4)" = 'approvers: malformed-agent' ] || { LOUT="approver is agent: rc=$RRD_RC out=$RRD_OUT"; return 1; }
    _rrd_build "${_PR_D1}owner-login\nAPPROVER=bee one" NONE || return 1
    _rrd_run owner-login User
    [ "$(_rrd_ln 4)" = 'approvers: malformed' ] || { LOUT="a bad approver line: out=$RRD_OUT"; return 1; }
    _rrd_build "${_PR_D1}owner-login\nAPPROVER=Bee-One\nAPPROVER=bee-one\nAPPROVER=two-two" NONE || return 1
    _rrd_run owner-login User
    [ "$(_rrd_ln 4)" = 'approvers: ok bee-one two-two' ] || { LOUT="a good set: out=$RRD_OUT"; return 1; }
  }
  _f_rrd_nogh() {   # the verb calls no forge: a stub gh first on PATH writes a marker, and the marker never appears
    mkdir -p "$LROOT/rrdgh"; rm -f "$LROOT/rrdgh/called"
    printf '#!/bin/sh\necho called > "%s/called"\nexit 1\n' "$LROOT/rrdgh" > "$LROOT/rrdgh/gh"; chmod +x "$LROOT/rrdgh/gh"
    _rrd_build "${_PR_D1}owner-login" NONE || return 1
    _rrd_savep="$PATH"; PATH="$LROOT/rrdgh:$PATH"
    _rrd_run owner-login User; _rrd_exec --bogus
    PATH="$_rrd_savep"
    [ ! -f "$LROOT/rrdgh/called" ] && _rrd_five || { LOUT="gh was called, or the verb printed no grammar; out=$RRD_OUT"; return 1; }
  }
  J323_COPY=0
  _j323 pv-rel-parity _f_pv1084_parity - "the promotion-verify reader reads the fixture table F1-F26 (pv_rel_from_tip, then pv_rel_owner_apply)"
  _j323 pv-rel-parity-MUT-SOLOGRANT-PV _f_pv1084_parity '/MUT-SOLOGRANT-PV$/s/.*/  if false; then/' "ignoring AGENT_LOGIN grants a one-account dial with no agent (F2)"
  _j323 pv-rel-parity-MUT-ONEACCT-PV _f_pv1084_parity '/MUT-ONEACCT-PV$/s/|one-account//' "dropping one-account from the recognised values reads F1 as an unrecognised value"
  _j323 pv-rel-parity-MUT-LOGINGATE _f_pv1084_parity '/MUT-LOGINGATE$/s/.*/    ""|zz-never) return 1 ;;/' "skipping the charset gate grants a malformed value equal to the owner (F5, F23, F24)"
  _j323 pv-rel-parity-MUT-OWNERFOLD _f_pv1084_parity '/MUT-OWNERFOLD$/s/.*/  _oaa="$PV_REL_AGENT"; _oao="$2"/' "a case-sensitive login compare demotes F4 (the agent names the owner in another case)"
  _j323 pv-rel-parity-MUT-GOVONEACCT-PV _f_pv1084_parity '/MUT-GOVONEACCT-PV$/s/= team \]/= team ] \&\& [ "$_mrval" != one-account ]/' "skipping the Governance override for one-account alone grants F17"
  _j323 pv-rel-parity-MUT-DIALIDIOM-PV _f_pv1084_parity '/MUT-DIALIDIOM-PV$/s@.*@  _arv="$(printf "%s" "$_arl" | tail -n1 | sed -E "s/^[[:space:]]*AGENT_LOGIN[[:space:]]*=[[:space:]]*//; s/#.*$//; s/[[:space:]].*$//")"@' "reading AGENT_LOGIN with the dial idiom takes the first word of a line with a trailing comment or extra word (F21, F22)"
  # SWAS-1084 PR 5a, Task S (C6): the stamping callers' login rule, stamp_login_ok in scripts/stamp-lib.sh, must hold the same `case` lines as
  # pv_rel_login_ok above, so a login that a stamp accepts is one the reader accepts. The body is cut with awk the way adopter-gates-parity.sh
  # cuts it (leading space and a trailing MUT comment trimmed). _j323 mutates the gate, not stamp-lib.sh, so the mutant cell builds its own
  # sed-edited copy of stamp-lib.sh and passes only when the pin then reds.
  _SLG_LIB="$(dirname "$VERIFY")/stamp-lib.sh"
  _slg_body() {   # <file> <function name> -> that function's body on stdout, leading space and a trailing MUT comment trimmed
    awk -v fn="$2() {" '{ l = $0; sub(/^[[:space:]]+/, "", l) } l == fn { on = 1; next } on && l == "}" { exit } on { sub(/[[:space:]]*# MUT-.*$/, "", l); print l }' "$1"
  }
  _slg_equal() {   # <stamp-lib file> -> rc 0 when stamp_login_ok's trimmed body equals pv_rel_login_ok's, and both are non-empty
    mkdir -p "$LROOT/slg"
    _slg_body "$1" stamp_login_ok > "$LROOT/slg/a"; _slg_body "$VERIFY" pv_rel_login_ok > "$LROOT/slg/b"
    [ -s "$LROOT/slg/a" ] && [ -s "$LROOT/slg/b" ] && cmp -s "$LROOT/slg/a" "$LROOT/slg/b"
  }
  _f_stamplogin() { _slg_equal "$_SLG_LIB"; }
  _j323 stamp-login-gate-parity _f_stamplogin - "SWAS-1084 PR 5a C6: stamp_login_ok's case lines equal pv_rel_login_ok's, so a stamp cannot accept a login the reader refuses"
  _slg_mutant() {
    mkdir -p "$LROOT/m-stamplogin"
    sed '/MUT-STAMPLOGINRANGE$/s/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz/A-Za-z/' "$_SLG_LIB" > "$LROOT/m-stamplogin/stamp-lib.sh"
    if cmp -s "$_SLG_LIB" "$LROOT/m-stamplogin/stamp-lib.sh"; then echo "FAIL: stamp-login-gate-parity-MUT-STAMPLOGINRANGE: the mutant changed nothing"; st=1; return 0; fi
    if _slg_equal "$LROOT/m-stamplogin/stamp-lib.sh"; then _slg_r=1; else _slg_r=0; fi
    if [ ! -s "$LROOT/slg/a" ]; then echo "FAIL: stamp-login-gate-parity-MUT-STAMPLOGINRANGE: the mutant copy's stamp_login_ok body could not be read (so its red proves nothing)"; st=1; return 0; fi
    lpass "$_slg_r" "stamp-login-gate-parity-MUT-STAMPLOGINRANGE: spelling A-Za-z in place of the alphabet in stamp_login_ok makes the pin red (the mutant is killed)" "the mutant SURVIVED: the pin still read the two login rules as equal"
  }
  _slg_mutant
  _j323 rel-read-grammar _f_rrd_grammar - "SWAS-1084 PR 4 G1: the rel-read verb reads the fixture table F1-F26 as pv-rel-parity does, and prints the agent only through the login gate"
  _j323 rel-read-grammar-MUT-RRRAW _f_rrd_grammar '/MUT-RRRAW$/s@.*@    *) printf "ok %s" "$(echo "$PV_REL_DIALTXT" | sed -n "s/^AGENT_LOGIN=//p" | head -n 1)" ;;@' "printing the agent from the dial text prints a trailing word or comment (F21, F22) and an unset agent as ok"
  _j323 rel-read-owner-demoted _f_rrd_demoted - "SWAS-1084 PR 4 G1: an agent that is not the owner reads team and owner: demoted; the owner's own agent holds"
  _j323 rel-read-owner-demoted-MUT-RRNOAPPLY _f_rrd_demoted '/MUT-RRNOAPPLY$/s/.*/  :/' "skipping the owner rows leaves a fallback that names another login standing"
  _j323 rel-read-owner-missing-error _f_rrd_ownermissing - "SWAS-1084 PR 4 G1: a fallback with an agent and an empty owner, or a type that is not User or Organization, is rel: error owner-missing with rc 2"
  _j323 rel-read-unfetched-tip-error _f_rrd_unfetched - "SWAS-1084 PR 4 G1: a tip that is not in the repository is rel: error tip-absent, never a team reading"
  _j323 rel-read-unfetched-tip-error-MUT-RRTIPABSENT _f_rrd_unfetched '/MUT-RRTIPABSENT$/s/.*/  :/' "without the tip check an unfetched tip reads as an absent dial, which is team, with rc 0"
  _j323 rel-read-stdout-five-lines _f_rrd_five - "SWAS-1084 PR 4 G1: exactly five grammar lines on a fallback, a team reading and each error (owner-missing, tip-absent, usage)"
  _j323 rel-read-stdout-five-lines-MUT-RRLEAK _f_rrd_five '/MUT-RRLEAK$/s@ >/dev/null@@' "letting the reader's own line reach stdout adds a line before the grammar"
  _j323 rel-read-approver-is-agent _f_rrd_appisagent - "SWAS-1084 PR 4 G1: an approver equal to the agent reads malformed-agent, with the agent restored"
  _j323 rel-read-no-gh _f_rrd_nogh - "SWAS-1084 PR 4 G1: the verb makes no gh call"
  _j323 dials-agent-malformed _f_pv1084_agentbad - "design C6: a malformed AGENT_LOGIN (a space, two lines, the solo alias) reads team and is never a grant"
  _j323 dials-approver-one-bad-line _f_pv1084_appbad - "E4 Q5: one malformed APPROVER line voids the whole approver set"
  _j323 dials-approver-duplicates-fold _f_pv1084_appdup - "E4 Q5: duplicate approvers fold into one, case-insensitively"
  _j323 pv-login-rule-cases _f_pv1084_login - "E4 C2: a 39-byte core and x[bot] are well-formed; a 40-byte core, [bot] alone, x[bot][bot] and x[BOT] are not"
  _j323 pv-login-rule-cases-MUT-BOTSUFFIX-PV _f_pv1084_login '/MUT-BOTSUFFIX-PV$/s/.*/    zz-never) : ;;/' "dropping the [bot] suffix makes x[bot] malformed (F14 reads team either way, so the login-rule cell is the killer)"

  # SWAS-1257 a1 (design 6.1, errata E1): the read-only, offline `agent-login --tip <sha>` verb. Each fixture is built with git plumbing, so a
  # symlinked or gitlinked .kit, a missing blob and a missing subtree are exact tree shapes. Each cell asserts the WHOLE line (so two error
  # routes cannot stand in for each other), rc 0, and that the verb wrote nothing (the ref list is byte-identical before and after).
  # Measured [M] before writing: a .kit subtree object that is missing makes the FIRST ls-tree (of .kit/dials.conf) exit 1, so the subtree
  # check after it (MUT-ALSUBTREE) is a belt no fixture can reach; PV-AL-7d asserts the error line and that mutant is not run (disclosed).
  _al_build() {   # <kind> -> AL_REPO, AL_TIP. ok | none | two | noline | dsym | blobmiss | kitmiss | ksym | kgit | knodials
    rm -rf "$LROOT/al"; mkdir -p "$LROOT/al"
    ( set -e; cd "$LROOT/al"; git init -q; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false
      _alf="$(printf 'a\n' | git hash-object -w --stdin)"
      case "$1" in
        ok)   _ald="$(printf 'LAND_BEHIND=disjoint\nAGENT_LOGIN=acme-agent\n' | git hash-object -w --stdin)"; _alk="$(printf '100644 blob %s\tdials.conf\n' "$_ald" | git mktree)" ;;
        two)  _ald="$(printf 'AGENT_LOGIN=acme-agent\nAGENT_LOGIN=other-agent\n' | git hash-object -w --stdin)"; _alk="$(printf '100644 blob %s\tdials.conf\n' "$_ald" | git mktree)" ;;
        noline) _ald="$(printf 'LAND_BEHIND=disjoint\n' | git hash-object -w --stdin)"; _alk="$(printf '100644 blob %s\tdials.conf\n' "$_ald" | git mktree)" ;;
        dsym) _ald="$(printf 'elsewhere' | git hash-object -w --stdin)"; _alk="$(printf '120000 blob %s\tdials.conf\n' "$_ald" | git mktree)" ;;
        blobmiss) _alk="$(printf '100644 blob %s\tdials.conf\n' 0123456789012345678901234567890123456789 | git mktree --missing)" ;;
        knodials) _alk="$(printf '100644 blob %s\tother.conf\n' "$_alf" | git mktree)" ;;
        kitmiss)  _alk="$(printf '100644 blob %s\tdials.conf\n' "$_alf" | git mktree)" ;;
        *) _alk="" ;;
      esac
      case "$1" in
        none) _alr="$(printf '100644 blob %s\tf.txt\n' "$_alf" | git mktree)" ;;
        ksym) _als="$(printf 'elsewhere' | git hash-object -w --stdin)"; _alr="$(printf '120000 blob %s\t.kit\n100644 blob %s\tf.txt\n' "$_als" "$_alf" | git mktree)" ;;
        kgit) _alr="$(printf '160000 commit %s\t.kit\n100644 blob %s\tf.txt\n' 0123456789012345678901234567890123456789 "$_alf" | git mktree --missing)" ;;
        *)    _alr="$(printf '040000 tree %s\t.kit\n100644 blob %s\tf.txt\n' "$_alk" "$_alf" | git mktree)" ;;
      esac
      _alc="$(echo row | git commit-tree "$_alr")"
      git update-ref refs/heads/main "$_alc"
      if [ "$1" = kitmiss ]; then _alp="$(printf '%s' "$_alk" | cut -c1-2)"; _alq="$(printf '%s' "$_alk" | cut -c3-)"; rm -f ".git/objects/$_alp/$_alq"; fi
      printf '%s\n' "$_alc" > "$LROOT/al.tip" ) >/dev/null 2>&1 || return 1
    AL_REPO="$LROOT/al"; AL_TIP="$(cat "$LROOT/al.tip")"
  }
  _al_exec() {   # <args...> -> AL_OUT (stdout), AL_RC; _op323=0 when stdout is one `agent-login: ` line
    _al_r0="$(git -C "$AL_REPO" for-each-ref 2>/dev/null)"
    if AL_OUT="$(cd "$AL_REPO" && $VSH "$VERIFY" agent-login "$@" 2>"$LROOT/al.err")"; then AL_RC=0; else AL_RC=$?; fi
    AL_WROTE=0; [ "$(git -C "$AL_REPO" for-each-ref 2>/dev/null)" = "$_al_r0" ] || AL_WROTE=1
    case "$AL_OUT" in 'agent-login: '*) [ "$(printf '%s\n' "$AL_OUT" | wc -l | tr -d ' ')" = 1 ] && _op323=0 ;; esac
  }
  _al_want() {   # <cell> <kind> <whole line> [<tip>] -> rc 0 when the verb prints exactly that one line, rc 0, and writes nothing
    _al_build "$2" || { LOUT="$1: the fixture build failed"; return 1; }
    _al_exec --tip "${4:-$AL_TIP}"
    [ "$AL_RC" = 0 ] && [ "$AL_OUT" = "$3" ] && [ "$AL_WROTE" = 0 ] && return 0
    LOUT="$1: want [$3] rc 0, no write; got rc=$AL_RC wrote=$AL_WROTE out=[$AL_OUT] err=$(cat "$LROOT/al.err" 2>/dev/null)"; return 1
  }
  _f_al1() { _al_want PV-AL-1 ok 'agent-login: ok acme-agent'; }
  _f_al2() { _al_want PV-AL-2 none 'agent-login: undeclared no .kit at the default tip'; }
  _f_al3() { _al_want PV-AL-3 two 'agent-login: malformed AGENT_LOGIN is declared more than once or is not a plain login'; }
  _f_al4() { _al_want PV-AL-4 dsym 'agent-login: malformed .kit/dials.conf is not a regular file'; }
  _f_al5() { _al_want PV-AL-5 blobmiss 'agent-login: error .kit/dials.conf was listed but could not be read'; }
  _f_al6() { _al_want PV-AL-6 kitmiss 'agent-login: error the tree of the tip could not be listed here'; }
  _f_al7a() { _al_want PV-AL-7a ksym 'agent-login: malformed .kit is not a directory'; }
  _f_al7b() { _al_want PV-AL-7b kgit 'agent-login: malformed .kit is not a directory'; }
  _f_al7c() { _al_want PV-AL-7c knodials 'agent-login: undeclared no .kit/dials.conf at the default tip'; }
  _f_al8() { _al_want PV-AL-8 noline 'agent-login: undeclared no AGENT_LOGIN line in .kit/dials.conf'; }
  _f_al7d() { _al_want PV-AL-7d kitmiss 'agent-login: error the tree of the tip could not be listed here'; }
  _f_altip() { _al_build ok || return 1; _al_want PV-AL-TIP ok 'agent-login: error the tip or its tree is not readable here' "$(printf '%040d' 0 | tr 0 b)"; }
  _f_alusage() {   # a usage error is one error line and rc 2
    _al_build ok || return 1
    _al_exec --tip nothex; [ "$AL_RC" = 2 ] && [ "$AL_OUT" = 'agent-login: error usage' ] || { LOUT="usage: rc=$AL_RC out=[$AL_OUT]"; return 1; }
    _al_exec --tip "$(printf '%s' "$AL_TIP" | cut -c1-39)"; [ "$AL_RC" = 2 ] && [ "$AL_OUT" = 'agent-login: error usage' ] || { LOUT="39-char tip: rc=$AL_RC out=[$AL_OUT]"; return 1; }
    _al_exec --bogus; [ "$AL_RC" = 2 ] && [ "$AL_OUT" = 'agent-login: error usage' ] || { LOUT="unknown arg: rc=$AL_RC out=[$AL_OUT]"; return 1; }
    _al_exec --tip "$AL_TIP" --branch main; [ "$AL_RC" = 2 ] && [ "$AL_OUT" = 'agent-login: error usage' ] || { LOUT="extra arg: rc=$AL_RC out=[$AL_OUT]"; return 1; }
  }
  _f_alnogh() {   # the verb calls no forge: a stub gh first on PATH writes a marker, and the marker never appears
    mkdir -p "$LROOT/algh"; rm -f "$LROOT/algh/called"
    printf '#!/bin/sh\necho called > "%s/called"\nexit 1\n' "$LROOT/algh" > "$LROOT/algh/gh"; chmod +x "$LROOT/algh/gh"
    _al_build ok || return 1
    _al_savep="$PATH"; PATH="$LROOT/algh:$PATH"
    _al_exec --tip "$AL_TIP"
    PATH="$_al_savep"
    [ ! -f "$LROOT/algh/called" ] && [ "$AL_OUT" = 'agent-login: ok acme-agent' ] || { LOUT="gh was called, or the verb did not read ok; out=[$AL_OUT]"; return 1; }
  }
  _j323 agent-login-ok _f_al1 - "SWAS-1257 PV-AL-1 (D19): AGENT_LOGIN on the tip reads ok <login>"
  _j323 agent-login-no-kit _f_al2 - "SWAS-1257 PV-AL-2 (D19, D25b): no .kit at the tip reads undeclared"
  _j323 agent-login-two-lines _f_al3 - "SWAS-1257 PV-AL-3 (D19): two AGENT_LOGIN lines read malformed"
  _j323 agent-login-dials-symlink _f_al4 - "SWAS-1257 PV-AL-4 (D13): a symlinked .kit/dials.conf reads malformed"
  _j323 agent-login-dials-symlink-MUT-ALBLOBRC _f_al4 '/MUT-ALBLOBRC$/,/esac/s/2) _al_say malformed/2) _al_say undeclared/' "mapping pv_rel_blob's rc 2 to undeclared opens the fallback on a symlinked dials file"
  _j323 agent-login-blob-unreadable _f_al5 - "SWAS-1257 PV-AL-5 (D24): a listed dials blob that cat-file cannot read is error"
  _j323 agent-login-blob-unreadable-MUT-ALBLOBRC _f_al5 '/MUT-ALBLOBRC$/,/esac/s/\*) _al_say error/*) _al_say undeclared/' "mapping a non-zero pv_rel_blob rc to undeclared opens the fallback on an unreadable blob"
  _j323 agent-login-tree-unlistable _f_al6 - "SWAS-1257 PV-AL-6 (D25): a tree ls-tree cannot list is error, by that route"
  _j323 agent-login-tree-unlistable-MUT-ALLSTREE _f_al6 '/MUT-ALLSTREE$/s/.*/  if false; then/' "not checking the listing's exit lets a failed listing go on as an empty one (it then reads by the subtree route)"
  _j323 agent-login-kit-symlink _f_al7a - "SWAS-1257 PV-AL-7a (D25b): a symlinked .kit reads malformed"
  _j323 agent-login-kit-symlink-MUT-ALKITENT _f_al7a '/MUT-ALKITENT$/,/esac/s/\*) _al_say malformed/*) _al_say undeclared/' "dropping the .kit entry check reads a symlinked .kit as no .kit"
  _j323 agent-login-kit-gitlink _f_al7b - "SWAS-1257 PV-AL-7b (D25b): a gitlinked .kit reads malformed"
  _j323 agent-login-kit-no-dials _f_al7c - "SWAS-1257 PV-AL-7c (D25b): a readable .kit tree with no dials.conf reads undeclared"
  _j323 agent-login-kit-subtree-missing _f_al7d - "SWAS-1257 PV-AL-7d (D25c): a .kit subtree object that is missing is error"
  _j323 agent-login-tip-absent _f_altip - "SWAS-1257 (design 6.1 step 1): a tip that is not in the repository is error, by the tip route"
  _j323 agent-login-tip-absent-MUT-ALTIP _f_altip '/MUT-ALTIP$/s/.*/  if false; then/' "without the tip check an absent tip is judged by a later route"
  _j323 agent-login-usage _f_alusage - "SWAS-1257 (design 6.1): a malformed call is one error usage line and rc 2"
  _j323 agent-login-usage-MUT-ALLEN _f_alusage '/MUT-ALLEN$/s/.*/  :/' "without the length check a 39-character prefix resolves as an abbreviated sha and is read"
  _j323 agent-login-no-line _f_al8 - "SWAS-1257 PV-AL-8 (D19): a dials file with no AGENT_LOGIN line reads undeclared (the fallback's one opening)"
  _j323 agent-login-no-line-MUT-ALUNDECL _f_al8 '/MUT-ALUNDECL$/s/_al_say undeclared/_al_say error/' "mapping the reader's undeclared to anything else hides the fallback's opening"
  _j323 agent-login-no-gh _f_alnogh - "SWAS-1257 (design 6.1): the verb makes no gh call"

  # The relationship line the verbs print, through a real `land` on a fallback base (no forge review, as in the solo cells above). V1's owner step
  # (Task 3) now judges the AGENT_LOGIN against the repository's owner, so the fixture names the login lgh's forge stub answers as the owner
  # (`v1-human`, a User); another login would demote the tree to team and the line would read team.
  _pr_line() {   # <verb> <spelling text> -> the exact fallback line for LOSHA, origin/main
    printf '%s: merge relationship: one account (below the minimum)%s (origin/main %s) — the recorded GO is self-asserted' "$1" "$2" "$(printf '%s' "$LOSHA" | cut -c1-8)"
  }
  _f_pv1084_landone() {   # a one-account dial with an AGENT_LOGIN: the new words, no old spelling
    _sg_fx "$1" 'MERGE_RELATIONSHIP=one-account
AGENT_LOGIN=v1-human' 0
    _sg_land "$SG_D"
    _sg_merged && printf '%s\n' "$_ld_out" | grep -qxF -e "$(_pr_line land '')" && ! printf '%s' "$_ld_out" | grep -qF 'old spelling'
  }
  _f_pv1084_landalias() {   # the bare old spelling (the grace): the same words plus ", old spelling solo"
    _sg_fx "$1" MERGE_RELATIONSHIP=solo 0
    _sg_land "$SG_D"
    _sg_merged && printf '%s\n' "$_ld_out" | grep -qxF -e "$(_pr_line land ', old spelling solo')"
  }
  _f_pv1084_v1sessbot() {   # a session login that is an App's [bot] login still refuses (E4 C2's departure), before any note or merge
    _sg_fx "$1" MERGE_RELATIONSHIP=team 0
    printf '%s\n' '#!/bin/sh' 'case "$*" in "api user "*) printf "%s\n" "acme-agent[bot]"; exit 0 ;; esac' 'exec "$SG_NEXT" "$@"' > "$SG_D/gh"; chmod +x "$SG_D/gh"
    _sg_land "$SG_D"
    _sg_refused "LAND REFUSED: the session's login is not a single plain login" && _v1_nonote
  }
  J323_COPY=1; LGH_NOREV=1
  _j323 land-rel-one-account-line _f_pv1084_landone - "land on a one-account base prints the one account line, without the old spelling"
  _j323 land-rel-solo-alias-line _f_pv1084_landalias - "land on a bare solo base prints the same line with ', old spelling solo' (the grace)"
  LGH_NOREV=""
  _j323 v1-session-bot-refused _f_pv1084_v1sessbot - "V1: a [bot] session login still refuses (the session check does not take the shared login rule)"
  _j323 v1-session-bot-refused-MUT-V1SESSBOT _f_pv1084_v1sessbot '/MUT-V1SESSBOT$/s/\*\[!A-Za-z0-9-\]\*)/zz-never)/' "accepting a [bot] session login at the plain-login check lets V1 pass (it can never equal an owner)"

  # SWAS-1084 PR 3, Task 3: A5 in V1 (pv_rel_owner_apply right after V1's owner read and type check), the handover line after V1, and the D6 notice.
  # lgh's default forge answers the session `v1-session` and the owner `v1-human` (a User); LGH_V1=session makes the owner the session's own login
  # (`V1-Session`). The dial helper _t3d is defined with the go-bound cells above.
  LGH_NOREV=1   # the one-account forge by default; the team cells below clear it for their own run and restore it
  _T3N="land: NOTICE - the approving login 'third-login' is not an APPROVER in .kit/dials.conf on origin's default branch (2 declared); this is a notice, and the merge goes on."
  _t3_land() {   # <approver login> -> _ld_out, _ldc: one `land` on the _sg_fx origin with a forge that APPROVES as that login (a team base)
    _t3_gh="$(lgh "$LOSHA" "$1")"
    if _ld_out="$( cd "$LOA" && SG_NEXT="$_t3_gh/gh" PROMOTION_VERIFY_SG_POLL=1 PATH="$SG_D:$_t3_gh:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" land \
          --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $LOSHA" --approved-sha "$LOSHA" --approved-by "$1" --go-by "the owner" \
          --gate release-candidate --rung rc --class control-plane --scope "PR #77" --token "GO: land at $LOSHA" 2>&1 )"; then _ldc=0; else _ldc=$?; fi
    case "$_ld_out" in *'merge relationship: '*) _op323=0 ;; esac
  }
  _f_t3_notowner() {   # a fallback whose AGENT_LOGIN is not the owner reads team; the session IS the owner, so V1 refuses (rc 1, no note)
    _sg_fx "$1" "$(_t3d one-account other-login)" 0
    LGH_V1=session; _sg_land "$SG_D"; LGH_V1=""
    [ "$_ldc" = 1 ] && _sg_refused "LAND REFUSED: 'V1-Session' owns this repository" && _v1_nonote \
      && printf '%s' "$_ld_out" | grep -qF "merge relationship: team (AGENT_LOGIN 'other-login' on origin/main is not the repository's owner"
  }
  _f_t3_exempt() {   # the fallback names the owner, and the session is the owner: V1 prints the below-the-minimum line and passes; merged
    _sg_fx "$1" "$(_t3d one-account v1-session)" 0
    LGH_V1=session; _sg_land "$SG_D"; LGH_V1=""
    _sg_merged && printf '%s' "$_ld_out" | grep -qF 'below the minimum: one account authored and owns this repository (declared one-account fallback)'
  }
  _f_t3_handover() {   # a demotion prints no handover line (the anchor: the same tree naming the owner prints it)
    _sg_fx "${1}a" "$(_t3d one-account v1-human)" 0
    _sg_land "$SG_D"
    _sg_merged && printf '%s\n' "$_ld_out" | grep -qxF -e "$_HO4" || return 1
    _sg_fx "${1}b" "$(_t3d one-account other-login)" 0
    LGH_NOREV=""; _sg_land "$SG_D"; LGH_NOREV=1
    _sg_merged && printf '%s' "$_ld_out" | grep -qF "merge relationship: team (AGENT_LOGIN 'other-login'" && ! printf '%s' "$_ld_out" | grep -qF 'From here the agent merges'
  }
  _f_t3_notice() {   # team, two APPROVER lines, a third login approves: the notice prints (stderr, merged here), the merge runs
    _sg_fx "$1" "$(_t3d team acme-agent bee-one bee-two)" 0
    LGH_NOREV=""; _t3_land third-login; LGH_NOREV=1
    _sg_merged && [ "$(printf '%s\n' "$_ld_out" | grep -cxF -e "$_T3N")" = 1 ]
  }
  _f_t3_quiet() {   # the approver is a declared login in another case: no notice, the merge runs
    _sg_fx "$1" "$(_t3d team acme-agent bee-one bee-two)" 0
    LGH_NOREV=""; _t3_land BEE-ONE; LGH_NOREV=1
    _sg_merged && ! printf '%s' "$_ld_out" | grep -qF 'NOTICE - the approving login'
  }
  _f_t3_none() {   # no APPROVER line: no notice, the merge runs
    _sg_fx "$1" 'MERGE_RELATIONSHIP=team' 0
    LGH_NOREV=""; _t3_land third-login; LGH_NOREV=1
    _sg_merged && ! printf '%s' "$_ld_out" | grep -qF 'NOTICE - the approving login'
  }
  _j323 land-v1-agent-not-owner-refused _f_t3_notowner - "A5 in V1: a fallback whose AGENT_LOGIN is not the owner reads team, so a session that owns the repository is refused (rc 1, no note)"
  _j323 land-v1-agent-not-owner-refused-MUT-A5VERB _f_t3_notowner '/MUT-A5VERB/d' "without the owner step in V1 the fallback holds and the owner-session exemption merges"
  _j323 land-v1-one-account-exempt _f_t3_exempt - "A5 in V1: the fallback naming the owner keeps V1's below-the-minimum exemption and merges"
  _j323 land-handover-after-demotion _f_t3_handover - "a fallback demoted to team prints no handover line (the same tree naming the owner still prints it)"
  _j323 land-handover-after-demotion-MUT-HOORDER _f_t3_handover '/^  pv_handover land .*MUT-HO-REL$/d;s@^  pv_owner_session_ok land || return 1 .*@  pv_handover land; pv_owner_session_ok land || return 1@' "the handover line back before V1 announces a fallback that V1 then turns to team"
  _j323 land-approver-undeclared-notice _f_t3_notice - "D6: a team land whose approver is not an APPROVER prints the notice and merges (the rc is as without it)"
  _j323 land-approver-undeclared-notice-MUT-D6REFUSE _f_t3_notice '/MUT-D6REFUSE$/s/return 0/return 1/' "a notice that returns 1 stops the merge, and the cell reds on the rc"
  _j323 land-approver-declared-quiet _f_t3_quiet - "D6: an approver declared in another case prints no notice"
  _j323 land-approver-declared-quiet-MUT-D6CMP _f_t3_quiet '/MUT-D6CMP$/s@.*@  _d6l="$2"@' "a case-sensitive compare prints the notice for an approver declared in another case"
  _j323 land-approvers-none-quiet _f_t3_none - "D6: with no APPROVER line there is no notice"
  LGH_NOREV=""
  J323_COPY=0

  # =====================================================================================
  # SWAS-944: `record --gate design` checks its basis BEFORE it writes (design 2026-11-18-record-input-at-write-944 §2e rev 3, errata E2 + E3).
  # Every negative asserts rc 2, ITS OWN leg's message, no new note, and a ledger that is unmoved or fast-forwarded to origin's tip. Each cell is
  # run by _j323 against the real gate (must hold) and its mutants against a sed-edited COPY (must NOT hold). RI1-RI21 with RI8i and RI17d, E2's
  # RI22a-e, E3's RI17e-h and RI15b. E1's RI17e-g are replaced by E3's (E3 says so). Not built: none.
  # =====================================================================================
  J323_COPY=0
  _ri_head() { git -C "$1" rev-parse HEAD; }
  _ri_pre() { _rip_l="$(lrev "$1")"; _rip_o="$(rrev "$LF")"; }   # <clone>: the ledger's state before the operation under test
  _ri_ran() { if { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; } && _opok; then _op323=0; fi; }
  _ri_ran_any() { if _opok; then _op323=0; fi; }
  _ri_said() { printf '%s' "$LOUT" | grep -qF -e "$1"; }
  _ri_neg0() {   # <clone> <needle>... -> rc 2, every needle printed, origin's ledger unmoved, the clone's unmoved or fast-forwarded to origin's tip
    _rn_c="$1"; shift
    [ "$LRC" = 2 ] || return 1
    for _rn_n in "$@"; do _ri_said "$_rn_n" || return 1; done
    [ "$(rrev "$LF")" = "$_rip_o" ] || return 1
    [ "$(lrev "$_rn_c")" = "$_rip_l" ] || [ "$(lrev "$_rn_c")" = "$(rrev "$LF")" ] || return 1
    return 0
  }
  _ri_neg() { _ri_neg0 "$@" && _ri_said 'Nothing was written'; }
  _ri_nonote() { ! lnote "$1" "$2" && ! rnote "$LF" "$2"; }   # <clone> <sha>: no note on that sha, locally or on origin
  _ri_fetch_line() { printf '%s\n' "$LOUT" | grep -qxF "        git fetch origin refs/notes/$LR:refs/notes/$LR"; }
  # P4a-2 (I4, O8): in adopted mode the sync line carries the KIT's own path, absolute and single-quoted: the parent of the directory of the script the cell runs ($VERIFY).
  _ri_sync_line() { printf '%s\n' "$LOUT" | grep -qxF "        sh '$(cd "$(dirname "$VERIFY")/.." && pwd -P)/scripts/promotion-verify.sh' sync"; }
  _ri_nostar() {   # every printed remedy line carries neither a glob nor a leading plus, and at least one is printed
    _rns="$(printf '%s\n' "$LOUT" | grep -E "^        (git fetch origin |sh '.*/scripts/promotion-verify.sh' sync)")"
    [ -n "$_rns" ] || return 1
    ! printf '%s\n' "$_rns" | grep -qE '[*]|[+]refs'
  }
  _rir() {   # <clone> <sha> <scope> <basis> [extra record args...] -> LRC, LOUT: a design GO (a later --gate overrides, last wins). _RI_GLOB, when set, is CB_DESIGN_GLOB
    _ric="$1"; _ris="$2"; _rix="$3"; _rib="$4"; shift 4
    if LOUT="$( cd "$_ric" && { if [ -n "${_RI_GLOB+x}" ]; then CB_DESIGN_GLOB="$_RI_GLOB"; export CB_DESIGN_GLOB; fi; } \
        && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" record \
          --approved-sha "$_ris" --approved-by "solo maintainer" --gate design --rung integration \
          --class control-plane --scope "$_rix" --token "GO: $_rix" \
          --basis "$_rib" "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
  }
  _ri_links() {   # <name> -> mkledger plus _riLNK (docs/architecture/link-design.md as a symlink) and _riA3 (the same path replaced by a regular file)
    mkledger "$1"
    ( set -e; cd "$LF/A"
      ln -s x-design.md docs/architecture/link-design.md; git add docs/architecture/link-design.md; git commit -qm lnk; git rev-parse HEAD > "$LF/.lnk"
      git rm -q docs/architecture/link-design.md
      printf '# Link design\n\nNow a regular file.\nIt carries several real lines so it is more than a stub.\nThe approved commit replaces the symlink with it.\n' > docs/architecture/link-design.md
      git add docs/architecture/link-design.md; git commit -qm a3; git rev-parse HEAD > "$LF/.a3" ) >/dev/null 2>&1
    _riLNK="$(cat "$LF/.lnk")"; _riA3="$(cat "$LF/.a3")"
  }
  _ri_errata() {   # <name> -> mkledger plus _riE1, a commit adding five errata-shaped files (x-errata, x-errata-2, z-design, z-errata, q-errata)
    mkledger "$1"
    ( set -e; cd "$LF/A"
      for _rif in x-errata x-errata-2 z-design z-errata q-errata; do
        printf '# %s\n\nA fixture file for the errata cells.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds it.\n' "$_rif" > "docs/architecture/$_rif.md"
      done
      git add docs/architecture; git commit -qm errata; git rev-parse HEAD > "$LF/.e1" ) >/dev/null 2>&1
    _riE1="$(cat "$LF/.e1")"
  }
  _riX=docs/architecture/x-design.md
  _riY=docs/architecture/y-design.md

  _f_ri1() {   # a bare basis the approved commit touches, a full 40-hex sha: recorded and published
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri1 "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _f_ri2() {   # the same with a 7-hex --approved-sha: recorded, and the note says it exactly as typed
    mkledger "$1"; _ri2s="$(printf '%s' "$ASHA" | cut -c1-7)"
    _rir "$LF/A" "$_ri2s" branch/ri2 "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && rnote "$LF" "$ASHA" && git -C "$LF/A" notes --ref="$LR" show "$ASHA" | grep -qx "approved-sha: $_ri2s"
  }
  _f_ri3() {   # run B: --basis <asha>:<path> with nothing at P is refused with the "use --basis <path>" remedy
    mkledger "$1"; _ri_pre "$LF/A"
    _rir "$LF/A" "$ASHA" branch/ri3 "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/A" "use --basis $_riX, or approve a later commit on this branch" && _ri_nonote "$LF/A" "$ASHA"
  }
  _f_ri4() {   # P = asha through a short P against a full asha, and a full P against a short asha: refused by leg 5, not by rc alone
    mkledger "$1"; _ri_pre "$LF/A"; _ri4s="$(printf '%s' "$ASHA" | cut -c1-7)"
    _rir "$LF/A" "$ASHA" branch/ri4a "$_ri4s:$_riX"; _ri_ran
    _ri_neg "$LF/A" "use --basis $_riX" || return 1
    _rir "$LF/A" "$_ri4s" branch/ri4b "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/A" "use --basis $_riX" && _ri_nonote "$LF/A" "$ASHA"
  }
  _f_ri5() {   # a stacked child: P = asha, P carries a bare design record naming the path under another scope -> accepted (the gate accepts it)
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri5p "$_riX"; [ "$LRC" = 0 ] || return 1
    _rir "$LF/A" "$ASHA" branch/ri5c "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/ri5p"; _ri_ran   # SWAS-1355 T5: the token a child gives is the composed one
    [ "$LRC" = 0 ] && [ "$(git -C "$LF/A" notes --ref="$LR" show "$ASHA" | grep -c '^record: promotion')" = 2 ]
  }
  _f_ri6() {   # the same with the parent's own scope: it would replace the very GO it quotes
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri6 "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$ASHA" branch/ri6 "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/A" "would replace the design GO it quotes" && [ "$(git -C "$LF/A" notes --ref="$LR" show "$ASHA" | grep -c '^record: promotion')" = 1 ]
  }
  _f_ri7() {   # a bare basis the approved commit does not touch: refused, naming the commit that last touched it
    mkledger "$1"; la2 "$LF/A"; _ri7a="$(_ri_head "$LF/A")"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri7a" branch/ri7 "$_riY"; _ri_ran
    _ri_neg "$LF/A" "does not touch '$_riY' (last touched by $ASHA)" && _ri_nonote "$LF/A" "$_ri7a"
  }
  _f_ri8() {   # path safety (two cases), a path absent at asha, and a symlink at asha: each refused by its own leg
    _ri_links "$1"; _ri_pre "$LF/A"
    _rir "$LF/A" "$ASHA" branch/ri8a ../x-design.md; _ri_ran
    _ri_neg "$LF/A" "absolute or contains '..'" || return 1
    _rir "$LF/A" "$ASHA" branch/ri8b /abs/x-design.md; _ri_ran
    _ri_neg "$LF/A" "absolute or contains '..'" || return 1
    _rir "$LF/A" "$ASHA" branch/ri8c docs/architecture/nope-design.md; _ri_ran
    _ri_neg "$LF/A" "is not a regular file at the approved commit" || return 1
    _rir "$LF/A" "$_riLNK" branch/ri8d docs/architecture/link-design.md; _ri_ran
    _ri_neg "$LF/A" "is not a regular file at the approved commit" && _ri_nonote "$LF/A" "$_riLNK"
  }
  _f_ri8i() {   # the inherited form: the path is a symlink at P (and a regular file at asha): refused at P by leg 3i
    _ri_links "$1"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_riA3" branch/ri8i "$_riLNK:docs/architecture/link-design.md"; _ri_ran
    _ri_neg "$LF/A" "is not a regular file at $_riLNK" && _ri_nonote "$LF/A" "$_riA3"
  }
  _f_ri9() {   # README.md on a commit that touches it: only the glob refuses it
    mkledger "$1"
    ( cd "$LF/A" && printf '# readme\n' > README.md && git add README.md && git commit -qm readme ) >/dev/null 2>&1; _ri9a="$(_ri_head "$LF/A")"
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri9a" branch/ri9 README.md; _ri_ran
    _ri_neg "$LF/A" "is not a design artifact" && _ri_nonote "$LF/A" "$_ri9a"
  }
  _f_ri10() {   # inherited, a ledger on origin but no design GO record at P
    mkledger "$1"; la2 "$LF/A"; _ri10a="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri10a" branch/ri10x "$_riX"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _ri10b="$(_ri_head "$LF/A")"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri10b" branch/ri10 "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/A" "no design GO record at $ASHA" && _ri_nonote "$LF/A" "$_ri10b"
  }
  _f_ri11() {   # inherited, P's only design record is itself inherited: one hop only
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri11g "$_riX"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _ri11a="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri11a" branch/ri11c "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/ri11g"; [ "$LRC" = 0 ] || return 1   # SWAS-1355 T5: the composed token
    la2 "$LF/A"; _ri11b="$(_ri_head "$LF/A")"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri11b" branch/ri11d "$_ri11a:$_riX"; _ri_ran
    _ri_neg "$LF/A" "one hop only" && _ri_nonote "$LF/A" "$_ri11b"
  }
  _f_ri12() {   # inherited, P's design record names another path: refused, naming both paths
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri12p "$_riY"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _ri12a="$(_ri_head "$LF/A")"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri12a" branch/ri12 "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/A" "name '$_riY', not '$_riX'" && _ri_nonote "$LF/A" "$_ri12a"
  }
  _f_ri13() {   # inherited, a valid bare parent at an earlier P: accepted
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri13p "$_riX"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _ri13a="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri13a" branch/ri13 "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/ri13p"; _ri_ran   # SWAS-1355 T5: the composed token
    [ "$LRC" = 0 ] && rnote "$LF" "$_ri13a"
  }
  _f_ri14() {   # inherited, a basis-less (legacy-shaped) design parent: accepted; CI judges the list and the position
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri14p "$_riX"; [ "$LRC" = 0 ] || return 1
    git -C "$LF/A" notes --ref="$LR" show "$ASHA" | sed 's/^basis: .*/basis: (none recorded)/' > "$LF/ri14.note" || return 1
    git -C "$LF/A" notes --ref="$LR" add -f -F "$LF/ri14.note" "$ASHA" >/dev/null 2>&1 || return 1
    la2 "$LF/A"; _ri14a="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri14a" branch/ri14c "$ASHA:$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$_ri14a"
  }
  _f_ri15() {   # --approved-sha HEAD, a branch name and 6 hex characters, each resolving to a commit that passes legs 1-4: leg 0 alone refuses
    mkledger "$1"; la2 "$LF/A"; _ri15a="$(_ri_head "$LF/A")"; git -C "$LF/A" branch ri15br "$_ri15a"; _ri_pre "$LF/A"
    _rir "$LF/A" HEAD branch/ri15a "$_riX"; _ri_ran
    _ri_neg "$LF/A" "must be a hex object name of 7-40 characters" || return 1
    _rir "$LF/A" ri15br branch/ri15b "$_riX"; _ri_ran
    _ri_neg "$LF/A" "must be a hex object name of 7-40 characters" || return 1
    _rir "$LF/A" "$(printf '%s' "$_ri15a" | cut -c1-6)" branch/ri15c "$_riX"; _ri_ran
    _ri_neg "$LF/A" "must be a hex object name of 7-40 characters" && _ri_nonote "$LF/A" "$_ri15a"
  }
  _f_ri15b() {   # E3: --approved-sha deadbee, a branch named like hex that points at a valid design commit: the written hex is no prefix of it
    mkledger "$1"; la2 "$LF/A"; _ri15d="$(_ri_head "$LF/A")"; git -C "$LF/A" branch deadbee "$_ri15d"; _ri_pre "$LF/A"
    _rir "$LF/A" deadbee branch/ri15d "$_riX"; _ri_ran
    _ri_neg "$LF/A" "is not a hex object name of a commit" && _ri_nonote "$LF/A" "$_ri15d"
  }
  _f_ri16() {   # glob parity: (a) the same default line in record and in the gate, (b) '*' refused by both, (c) an override is honoured
    mkledger "$1"; _ri16ok=0
    _ri16g="$KITROOT/conformance/ceremony-binding.sh"; _ri16l='CB_DESIGN_GLOB="${CB_DESIGN_GLOB:-docs/architecture/*-design.md}"'
    grep -qF -e "$_ri16l" "$G901_REAL" && grep -qF -e "$_ri16l" "$_ri16g" || _ri16ok=1
    _ri_pre "$LF/A"
    _RI_GLOB='*'; _rir "$LF/A" "$ASHA" branch/ri16b "$_riX"; unset _RI_GLOB; _ri_ran
    _ri_neg "$LF/A" "CB_DESIGN_GLOB must not match every path" || _ri16ok=1
    # SWAS-1050 S1b (erratum E2 item 2, branch A): the gate refuses a universal glob at file scope, before it reads any working tree, so this run needs no live root; it runs in the ledger fixture and names the script by the live root (hardening, held by ci-gates PV-CB-FX)
    if _ri16o="$( cd "$LF/A" && CB_DESIGN_GLOB='*' $VSH "$KITROOT/conformance/ceremony-binding.sh" 2>&1 )"; then _ri16c=0; else _ri16c=$?; fi
    [ "$_ri16c" = 2 ] && printf '%s' "$_ri16o" | grep -qF 'CB_DESIGN_GLOB must not match every path' || _ri16ok=1
    ( cd "$LF/A" && mkdir -p docs/designs && printf '# A\n\nA design under an overridden glob.\nIt carries several real lines so it is more than a stub.\nThe approved commit adds it.\n' > docs/designs/a.md \
        && git add docs/designs/a.md && git commit -qm dd ) >/dev/null 2>&1; _ri16d="$(_ri_head "$LF/A")"
    _RI_GLOB='docs/designs/*.md'; _rir "$LF/A" "$_ri16d" branch/ri16c docs/designs/a.md; _ri16r="$LRC"; _ri_ran
    [ "$_ri16r" = 0 ] || _ri16ok=1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri16d" branch/ri16d "$_riX"; unset _RI_GLOB; _ri_ran
    _ri_neg "$LF/A" "is not a design artifact" || _ri16ok=1
    return "$_ri16ok"
  }
  # RI17: two clones. The parent design GO is published from A; B starts behind origin (it has no ledger yet).
  _f_ri17a() {   # (a) publishing: the pre-leg fetch finds the parent -> rc 0, published, B's ledger equals origin's
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri17ap "$_riX"; [ "$LRC" = 0 ] || return 1
    _rir "$LF/B" "$BSHA" branch/ri17a "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/ri17ap"; _ri_ran   # SWAS-1355 T5: the composed token
    [ "$LRC" = 0 ] && rnote "$LF" "$BSHA" && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ]
  }
  _f_ri17b() {   # (b) --no-push: B reads its local ledger only; "not fetched", the fetch line (B has no ledger), B's ledger unchanged
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri17bp "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17b "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg "$LF/B" "in the local ledger, NOT FETCHED" && _ri_fetch_line && _ri_nostar && _ri_nonote "$LF/B" "$BSHA" && [ "$(lrev "$LF/B")" = none ]
  }
  _f_ri17c() {   # (c) origin unreachable: the existing "cannot reach" refusal, not a basis message; B's ledger unchanged
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri17cp "$_riX"; [ "$LRC" = 0 ] || return 1
    git -C "$LF/B" remote set-url origin "$LF/nowhere.git"
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17c "$ASHA:$_riX"; _ri_ran
    _ri_neg0 "$LF/B" "cannot reach the ledger remote" && ! _ri_said "no design GO record" && [ "$(lrev "$LF/B")" = none ]
  }
  _f_ri17d() {   # as (a), but the child names a path no record at P names: leg 6 refuses; B's ledger equals origin's tip (the allowed fast-forward)
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri17dp "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17d "$ASHA:$_riY"; _ri_ran
    _ri_neg "$LF/B" "name '$_riX', not '$_riY'" && [ "$(lrev "$LF/B")" = "$(rrev "$LF")" ] && [ "$(lrev "$LF/B")" != "$_rip_l" ] && _ri_nonote "$LF/B" "$BSHA"
  }
  _f_ri17e() {   # E3: B's ledger equals origin's -> the single-ref fetch line, byte for byte, with no glob and no +refs
    mkledger "$1"; la2 "$LF/A"; _ri17ea="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri17ea" branch/ri17ep "$_riX"; [ "$LRC" = 0 ] || return 1
    lfetch "$LF/B"; _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17e "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg "$LF/B" "in the local ledger, NOT FETCHED" && _ri_fetch_line && _ri_nostar && ! _ri_sync_line
  }
  _f_ri17f() {   # E3: B's ledger is ahead of origin's (a --no-push record first; origin's tip is local) -> sync, and the fetch line is absent
    mkledger "$1"; la2 "$LF/A"; _ri17fa="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri17fa" branch/ri17fp "$_riX"; [ "$LRC" = 0 ] || return 1
    lfetch "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17fx "$_riX" --no-push; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17f "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg "$LF/B" "in the local ledger, NOT FETCHED" && _ri_sync_line && _ri_nostar && ! _ri_said "git fetch origin refs/notes/"
  }
  _f_ri17g() {   # E3: origin moved on after B's fetch, so its tip is not local (behind) -> sync, and the fetch line is absent
    mkledger "$1"; la2 "$LF/A"; _ri17ga="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri17ga" branch/ri17gp "$_riX"; [ "$LRC" = 0 ] || return 1
    lfetch "$LF/B"
    la2 "$LF/A"; _ri17gb="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri17gb" branch/ri17gq "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17g "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg "$LF/B" "in the local ledger, NOT FETCHED" && _ri_sync_line && _ri_nostar && ! _ri_said "git fetch origin refs/notes/"
  }
  _f_ri17h() {   # E3: origin has no ledger -> "record the parent design GO first" and no fetch line (--no-push); without --no-push the leg 5/6 refusal says so
    mkledger "$1"; _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri17h "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg "$LF/B" "origin has no ledger yet: record the parent design GO first." || return 1
    ! _ri_said "git fetch origin refs/notes/" || return 1
    _rir "$LF/B" "$BSHA" branch/ri17i "$ASHA:$_riX"; _ri_ran
    _ri_neg "$LF/B" "origin has no ledger yet, so no parent design GO at $ASHA is published" && _ri_nonote "$LF/B" "$BSHA"
  }
  _f_ri18() {   # land --gate design with a basis the approved commit does not touch: leg 4 refuses, no merge, no note (local or on origin)
    mkorigin "$1"; rm -f "$LAND_MARK"
    ( set -e; cd "$LOA"; mkdir -p docs/architecture
      printf '# X design\n\nThe x fixture design.\nIt carries several real lines so it is more than a stub.\nThe head below does not touch it.\n' > docs/architecture/x-design.md
      git add docs/architecture/x-design.md; git commit -qm design
      printf 'f2\n' >> f.txt; git add f.txt; git commit -qm head
      git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    _ri18="$(git -C "$LOA" rev-parse HEAD)"; _ri18g="$(lgh "$_ri18" "solo maintainer")"
    if _ri18o="$( cd "$LOA" && PATH="$_ri18g:$PATH" PROMOTION_NOTES_REF="$LR2" $VSH "$VERIFY" land \
          --ref 77 --merge-cmd "$LAND_STUB --match-head-commit $_ri18" --approved-sha "$_ri18" --approved-by "solo maintainer" \
          --go-by "the owner" --gate design --rung integration --class control-plane \
          --scope "PR #77" --token "GO: land design at $_ri18" --basis "$_riX" 2>&1 )"; then _ri18c=0; else _ri18c=$?; fi
    case "$_ri18o" in *'syntax error'*|*'not found'*) ;; *) if [ "$_ri18c" = 0 ] || [ "$_ri18c" = 2 ]; then _op323=0; fi ;; esac
    [ "$_ri18c" = 2 ] && [ ! -f "$LAND_MARK" ] && printf '%s' "$_ri18o" | grep -qF "does not touch '$_riX'" \
      && ! onote "$_ri18" && ! git -C "$LOA" notes --ref="$LR2" show "$_ri18" >/dev/null 2>&1
  }
  _f_ri19() {   # other gates are unchanged (rc 0 on three inputs the design gate refuses), and the same inputs under --gate design are refused by legs 2, 5 and 0
    mkledger "$1"; _ri19ok=0
    ( cd "$LF/A" && printf '# readme\n' > README.md && git add README.md && git commit -qm readme ) >/dev/null 2>&1
    la2 "$LF/A"; _ri19a="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_ri19a" "PR #51" README.md --gate release-candidate --rung rc; _ri_ran
    [ "$LRC" = 0 ] || _ri19ok=1
    _rir "$LF/A" "$_ri19a" "PR #52" "$_ri19a:$_riX" --gate release-candidate --rung rc; _ri_ran
    [ "$LRC" = 0 ] || _ri19ok=1
    _rir "$LF/A" HEAD "PR #53" "$_riX" --gate release-candidate --rung rc; _ri_ran
    [ "$LRC" = 0 ] || _ri19ok=1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri19a" branch/ri19a README.md; _ri_ran
    _ri_neg "$LF/A" "is not a design artifact" || _ri19ok=1
    _rir "$LF/A" "$_ri19a" branch/ri19b "$_ri19a:$_riX"; _ri_ran
    _ri_neg "$LF/A" "use --basis $_riX" || _ri19ok=1
    _rir "$LF/A" HEAD branch/ri19c "$_riX"; _ri_ran
    _ri_neg "$LF/A" "must be a hex object name of 7-40 characters" || _ri19ok=1
    return "$_ri19ok"
  }
  _f_ri20() {   # a symref'd ledger and an inherited basis, without --no-push: refused as symbolic BEFORE the fetch, so the decoy ref never moves
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri20p "$_riX"; [ "$LRC" = 0 ] || return 1
    git -C "$LF/B" symbolic-ref "refs/notes/$LR" refs/notes/decoy
    _ri_pre "$LF/B"
    _rir "$LF/B" "$BSHA" branch/ri20 "$ASHA:$_riX"; _ri_ran_any
    _ri_neg0 "$LF/B" "is symbolic" && [ -z "$(git -C "$LF/B" rev-parse -q --verify refs/notes/decoy 2>/dev/null)" ] && _ri_nonote "$LF/B" "$BSHA"
  }
  _f_ri21() {   # a branch named like hex (deadbee, no object starts with it) holds a valid bare parent GO: the written hex is no prefix of what it resolves to
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ri21p "$_riX"; [ "$LRC" = 0 ] || return 1
    git -C "$LF/A" branch deadbee "$ASHA"; la2 "$LF/A"; _ri21a="$(_ri_head "$LF/A")"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_ri21a" branch/ri21 "deadbee:$_riX"; _ri_ran
    _ri_neg "$LF/A" "is not a prefix of the commit it resolves to" && _ri_nonote "$LF/A" "$_ri21a"
  }
  # E2: an errata GO is accepted beside its design GO (same scope and kit-row), refused alone, and refused on another design's GO.
  _f_ri22a() {   # a design GO with a *-design.md basis, then the errata GO for the same scope with that design's -errata.md
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/ri22a "$_riX"; [ "$LRC" = 0 ] || return 1
    _rir "$LF/A" "$_riE1" branch/ri22a docs/architecture/x-errata.md; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$_riE1"
  }
  _f_ri22b() {   # the same errata GO with no prior design GO for the scope
    _ri_errata "$1"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_riE1" branch/ri22b docs/architecture/x-errata.md; _ri_ran
    _ri_neg "$LF/A" "an errata GO needs its design GO first (scope branch/ri22b)" && _ri_nonote "$LF/A" "$_riE1"
  }
  _f_ri22c() {   # a prior design GO for the scope, but the errata file's own design is not a tracked file: refused by condition 1
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/ri22c "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_riE1" branch/ri22c docs/architecture/q-errata.md; _ri_ran
    _ri_neg "$LF/A" "its design 'docs/architecture/q-design.md' is not a tracked file" && _ri_nonote "$LF/A" "$_riE1"
  }
  _f_ri22c2() {   # a prior design GO for the scope that names ANOTHER design: the errata of z-design cannot ride on x-design's GO (condition 2)
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/ri22k "$_riX"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_riE1" branch/ri22k docs/architecture/z-errata.md; _ri_ran
    _ri_neg "$LF/A" "an errata GO needs its design GO first (scope branch/ri22k)" "naming 'docs/architecture/z-design.md'" && _ri_nonote "$LF/A" "$_riE1"
  }
  _f_ri22d() {   # an -errata-2.md basis beside its design GO: the numbered form is accepted
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/ri22d "$_riX"; [ "$LRC" = 0 ] || return 1
    _rir "$LF/A" "$_riE1" branch/ri22d docs/architecture/x-errata-2.md; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$_riE1"
  }
  _f_ri22e() {   # an inherited <P>:<errata path> basis is never accepted
    _ri_errata "$1"; _ri_pre "$LF/A"
    _rir "$LF/A" "$_riE1" branch/ri22e "$ASHA:docs/architecture/x-errata.md"; _ri_ran
    _ri_neg "$LF/A" "an errata GO names its errata file as a bare path" && _ri_nonote "$LF/A" "$_riE1"
  }
  _f_ri23() {   # S1: the same valid design GO as RI1, run from a subdirectory with a repo-root-relative basis: recorded and published
    mkledger "$1"
    _rir "$LF/A/docs" "$ASHA" branch/ri23 "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _j323 RI23 _f_ri23 - "a valid design GO run from a subdirectory of the repository is recorded and published"
  _j323 RI23m _f_ri23 's/git -C "\$ROOT" rev-list -1/git rev-list -1/' "dropping -C ROOT from leg 4 reads the basis relative to the subdirectory and refuses"
  _j323 RI1 _f_ri1 - "a design GO whose bare basis the approved commit touches (full sha) is recorded and published"
  _j323 RI2 _f_ri2 - "the same with a 7-hex --approved-sha is recorded, and the note says approved-sha exactly as typed"
  _j323 RI2m _f_ri2 's/^    if \[ "\$_dl_last" != "\$_dl_a40" \]; then$/    if [ "$_dl_last" != "$asha" ]; then/' "comparing leg 4 against the typed sha refuses a short sha"
  _j323 RI3 _f_ri3 - "run B: --basis <asha>:<path> with nothing at P is refused with the 'use --basis <path>' remedy, nothing written"
  _j323 RI3m _f_ri3 's/^  if \[ "\$_dl_p40" = "\$_dl_a40" \]; then$/  if false; then/' "dropping the P = approved commit refusal changes leg 5's message"
  _j323 RI4 _f_ri4 - "a short P against a full asha, and a full P against a short asha, are both refused by leg 5"
  _j323 RI4m _f_ri4 's/^  if \[ "\$_dl_p40" = "\$_dl_a40" \]; then$/  if [ "$_dl_ip" = "$asha" ]; then/' "comparing P and asha as typed lets a short P through leg 5"
  _j323 RI5 _f_ri5 - "a stacked child (P = asha, a parent GO under another scope) is accepted, as the gate accepts it"
  _j323 RI6 _f_ri6 - "the same under the parent's own scope is refused: it would replace the design GO it quotes"
  _j323 RI6m _f_ri6 's/^    if \[ "\$_ds_same" -gt 0 \]; then$/    if false; then/' "dropping the same-scope arm changes the message to the run-B remedy"
  _j323 RI7 _f_ri7 - "a bare basis the approved commit does not touch is refused, naming the commit that last touched it"
  _j323 RI7m _f_ri7 's/^    if \[ "\$_dl_last" != "\$_dl_a40" \]; then$/    if false; then/' "dropping leg 4 records an untouched design"
  _j323 RI8 _f_ri8 - "../ and /abs bases (path safety), a path absent at asha and a symlink at asha are each refused by their own leg"
  _j323 RI8m1 _f_ri8 's#^    /\*|\*\.\.\*)$#    zz-never)#' "dropping path safety lets ../ reach the glob leg instead"
  _j323 RI8m2 _f_ri8 's/^  if \[ "\$_dl_inh" = 0 \] && ! _pv_dl_blob "\$_dl_a40" "\$_dl_path"; then$/  if false; then/' "dropping the regular-file check lets an absent path and a symlink reach leg 4 or pass"
  _j323 RI8i _f_ri8i - "inherited: a symlink at P (a regular file at asha) is refused at P by leg 3i"
  _j323 RI8im _f_ri8i 's/^  if ! _pv_dl_blob "\$_dl_p40" "\$_dl_path"; then$/  if ! _pv_dl_blob "$_dl_a40" "$_dl_path"; then/' "running leg 3 at asha for the inherited form misses the symlink at P"
  _j323 RI9 _f_ri9 - "README.md on a commit that touches it is refused by the glob alone"
  _j323 RI9m _f_ri9 's/^    \$CB_DESIGN_GLOB) : ;;$/    *) : ;;/' "dropping the glob leg records any tracked touched file"
  _j323 RI10 _f_ri10 - "inherited, a ledger on origin and no design GO record at P: refused"
  _j323 RI11 _f_ri11 - "inherited, P's only design record is itself inherited: refused as one hop only"
  _j323 RI11m _f_ri11 's/^  if \[ "\$_ds_hop" -gt 0 \]; then$/  if false; then/' "dropping the one-hop arm changes the message to a generic one"
  _j323 RI12 _f_ri12 - "inherited, P's design record names another path: refused naming both paths"
  _j323 RI12m _f_ri12 's/^    if \[ "\$_ds_b" = "\$2" \] || /    if true || /' "dropping leg 6's path comparison accepts any design record at P"
  _j323 RI13 _f_ri13 - "inherited, a valid bare parent at an earlier P is accepted"
  _j323 RI14 _f_ri14 - "inherited, a basis-less (legacy-shaped) design parent is accepted; CI judges the list and the position"
  _j323 RI14m _f_ri14 's/ || \[ "\$_ds_b" = "(none recorded)" \]; then$/; then/' "dropping the legacy arm refuses a parent the gate accepts"
  _j323 RI15 _f_ri15 - "--approved-sha HEAD, a branch name and 6 hex characters are each refused by leg 0 (each resolves to a commit that passes legs 1-4)"
  _j323 RI15m _f_ri15 's/^  if \[ "\$_dl_bad" = 1 \] || .*; then$/  if false; then/' "dropping leg 0 changes the message, or records the 6-hex sha"
  _j323 RI15b _f_ri15b - "E3: --approved-sha deadbee (a branch named like hex) is refused: the written hex is no prefix of the commit"
  _j323 RI15bm _f_ri15b 's/ || ! _pv_dl_hexprefix "\$asha" "\$_dl_a40"; then$/; then/' "dropping leg 0's prefix check records the branch's commit"
  _j323 RI16 _f_ri16 - "glob parity: the same default line, '*' refused by record and by the gate, an override honoured"
  _j323 RI16m _f_ri16 's/^  case "\$CB_DESIGN_GLOB" in$/  case zz in/' "dropping the match-everything refusal lets CB_DESIGN_GLOB='*' record"
  _j323 RI17a _f_ri17a - "two clones, B behind: the pre-leg fetch finds the parent, rc 0, published, B equals origin"
  _j323 RI17am _f_ri17a 's/^  if \[ "\$nopush" = 0 \]; then _pv_sync_in quiet || return 2; fi$/  :/' "dropping the pre-leg fetch refuses a child whose parent B has not fetched"
  _j323 RI17b _f_ri17b - "--no-push: 'local ledger, NOT FETCHED', the single-ref fetch line, B's ledger unchanged"
  _j323 RI17c _f_ri17c - "origin unreachable: the existing 'cannot reach' refusal, not a basis message, B's ledger unchanged"
  _j323 RI17d _f_ri17d - "leg 6 refuses after the fetch; B's ledger equals origin's tip, no note on the approved sha"
  _j323 RI17e _f_ri17e - "E3: B's ledger equals origin's -> the fetch line byte for byte, with no glob and no +refs"
  _j323 RI17f _f_ri17f - "E3: B's ledger ahead of origin's -> the sync line, no fetch line"
  _j323 RI17fm _f_ri17f 's/^  case "\$_rm_state" in$/  case fetch in/' "always printing the fetch line is refused by an ahead ledger"
  _j323 RI17g _f_ri17g - "E3: origin's tip is not local (behind) -> the sync line, no fetch line"
  _j323 RI17gm _f_ri17g 's/^  case "\$_rm_state" in$/  case fetch in/' "always printing the fetch line is refused by an origin tip not held locally"
  _j323 RI17h _f_ri17h - "E3: origin has no ledger -> 'record the parent design GO first', and no fetch line"
  _j323 RI18 _f_ri18 - "land --gate design with an untouched basis: leg 4 refuses, no merge, no note local or on origin"
  _j323 RI19 _f_ri19 - "other gates unchanged (rc 0 on inputs the design gate refuses by legs 2, 5 and 0)"
  _j323 RI20 _f_ri20 - "a symref'd ledger is refused as symbolic before the fetch; the decoy ref never moves"
  _j323 RI20m _f_ri20 's#^  if git symbolic-ref -q "refs/notes/\$NOTES_REF" >/dev/null 2>[&]1; then$#  if [ "$gate" != design ] \&\& git symbolic-ref -q "refs/notes/$NOTES_REF" >/dev/null 2>\&1; then#;s#^  if \[ "\$gate" = design \]; then _pv_design_legs || return 2; fi$#  if [ "$gate" = design ]; then _pv_design_legs || return 2; if git symbolic-ref -q "refs/notes/$NOTES_REF" >/dev/null 2>\&1; then echo "record: ledger ref refs/notes/$NOTES_REF is symbolic, moved below the fetch." >\&2; return 2; fi; fi#' "moving the symref check below the pre-leg fetch still refuses as symbolic, but the fetch has written through the symref (only the decoy assertion kills it)"
  _j323 RI21 _f_ri21 - "a branch named like hex holding a valid parent GO is refused: the written hex is no prefix of the commit"
  _j323 RI21m _f_ri21 's/^  if ! _pv_dl_hexprefix "\$_dl_ip" "\$_dl_p40"; then$/  if false; then/' "dropping leg 5's prefix check lets the branch stand in for P"
  _j323 RI22a _f_ri22a - "E2: an errata GO beside its design GO (same scope and kit-row) is recorded and published"
  _j323 RI22b _f_ri22b - "E2: the errata GO with no prior design GO is refused"
  _j323 RI22bm _f_ri22b 's/^_pv_dl_errata_go() {$/_pv_dl_errata_go() { return 0/' "dropping condition 2 records an errata GO alone"
  _j323 RI22c _f_ri22c - "E2: an errata file whose design is not a tracked file is refused by condition 1"
  _j323 RI22cm _f_ri22c 's/^      if ! _pv_dl_blob "\$_dl_a40" "\$_dl_sib"; then$/      if false; then/' "dropping the sibling-path test changes the refusal to the generic one"
  _j323 RI22c2 _f_ri22c2 - "E2: the errata of another tracked design cannot ride on this design's GO"
  _j323 RI22c2m _f_ri22c2 's/^      if \[ "\$_eg_b" = "\$1" \]; then return 0; fi$/      if true; then return 0; fi/' "dropping the basis comparison accepts any design GO of the scope"
  _j323 RI22d _f_ri22d - "E2: an -errata-2.md basis beside its design GO is recorded (the numbered form)"
  _j323 RI22e _f_ri22e - "E2: an inherited <P>:<errata path> basis is refused"

  # =====================================================================================
  # SWAS-1093: a merge GO recorded AFTER the merge it approves says so. `record --gate merge` asks whether the approved sha is already on
  # origin's default branch (ancestry, then merge-tree, then a tree walk) and labels the note `order: recorded-after-merge <40-hex>`
  # (plus ` (change present)` on the merge-tree leg). Every cell runs the real gate (_j323 ... -) and then a sed-edited copy that must not
  # hold. The order test lives in scripts/promotion-verify.sh (_pv_order_tip, _pv_order_leg, _pv_order_test). C11 (the Owed list's own
  # sentence) lives in scripts/new.sh; its half of C6b (the gate named in the Owed line) is that script's cell N1. The cells split C9 in
  # three (sync accepts the labelled shape, refuses a malformed value, still refuses a one-act note that carries an order line).
  # =====================================================================================
  J323_COPY=0
  OSHIM_DIR=""
  # _o93rec <clone> <sha> <scope> <gate> [extra record args...] -> LRC, LOUT (stdout and stderr together). A merge-style record by default;
  # OSHIM_DIR, when set, leads PATH for this one call (a git shim). Later extra args win (--token, --basis, --no-push).
  _o93rec() {
    _cd="$1"; _cs="$2"; _cp="$3"; _cg="$4"; shift 4
    if LOUT="$( cd "$_cd" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PATH="${OSHIM_DIR:+$OSHIM_DIR:}$PATH" PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" record \
          --approved-sha "$_cs" --approved-by "solo maintainer" --gate "$_cg" --rung integration \
          --class control-plane --scope "$_cp" --token "GO: $_cp" "$@" 2>&1 )"; then
      LRC=0; else LRC=$?; fi
  }
  _o93note() { git -C "$1" notes --ref="$LR" show "$2" 2>/dev/null; }   # <clone> <sha>: the note on that commit
  # _o93ran: the record RAN to its own verdict (rc 0 or the refusal's 2, no crash): only then may a mutant's red count as a kill.
  _o93ran() { _opok && { [ "$LRC" = 0 ] || [ "$LRC" = 2 ]; }; }
  # _o93sq <fixture> <behind 0|1> -> mkledger, then A's feature head is SQUASH-merged onto origin's main and pushed. Sets O93K (A's trunk branch),
  # O93H (the feature head), O93T (the squash commit, origin's tip). behind=1: trunk moves on first, so the head is BEHIND trunk (its tree is
  # not the squash's). rc 1 when origin's main is not the squash commit (the fixture failed).
  _o93sq() {
    mkledger "$1"; O93K="$(git -C "$LF/A" rev-parse --abbrev-ref HEAD)"
    ( set -e; cd "$LF/A"
      git checkout -q -b ofeat; printf 'feat change\n' > feat.txt; git add feat.txt; git commit -q -m feat
      git checkout -q "$O93K"
      if [ "$2" = 1 ]; then printf 'other\n' > other.txt; git add other.txt; git commit -q -m other; fi
      git merge --squash ofeat >/dev/null 2>&1
      git commit -q -m squash
      git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    O93H="$(git -C "$LF/A" rev-parse ofeat)"; O93T="$(git -C "$LF/A" rev-parse HEAD)"
    [ "$(git --git-dir="$LF/remote.git" rev-parse refs/heads/main)" = "$O93T" ]
  }
  # _o93nf <fixture> -> mkledger, then A's feature head is merged with --no-ff and trunk moves on, pushed. Sets O93K, O93H (the head), O93M (the merge
  # commit), O93T (origin's tip, one commit past the merge). rc 1 when origin's main is not O93T.
  _o93nf() {
    mkledger "$1"; O93K="$(git -C "$LF/A" rev-parse --abbrev-ref HEAD)"
    ( set -e; cd "$LF/A"
      git checkout -q -b ofeat; printf 'feat change\n' > feat.txt; git add feat.txt; git commit -q -m feat
      git checkout -q "$O93K"
      git merge -q --no-ff ofeat -m merge >/dev/null 2>&1
      git rev-parse HEAD > "$LF/o93m"
      printf 'other\n' > other.txt; git add other.txt; git commit -q -m other
      git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    O93H="$(git -C "$LF/A" rev-parse ofeat)"; O93M="$(cat "$LF/o93m" 2>/dev/null || true)"; O93T="$(git -C "$LF/A" rev-parse HEAD)"
    [ "$(git --git-dir="$LF/remote.git" rev-parse refs/heads/main)" = "$O93T" ]
  }
  # _o93oldgit -> OSHIM_DIR = a dir whose `git` fails `merge-tree --write-tree` with exit 129 (git before 2.38; the L1031-B-OLDGIT shape), else passes through.
  _o93oldgit() {
    _og_real="$(command -v git)"; OSHIM_DIR="$D/o93-oldgit"; mkdir -p "$OSHIM_DIR"
    printf '#!/bin/sh\ncase "$*" in\n  *merge-tree*--write-tree*) echo "git: merge-tree: unknown option" >&2; exit 129 ;;\nesac\nexec "%s" "$@"\n' "$_og_real" > "$OSHIM_DIR/git"
    chmod +x "$OSHIM_DIR/git"
  }
  # The three squash-shaped legs. The merge-tree leg's note line names the squash commit (the tip) with ` (change present)`; the tree leg names
  # the squash commit without it.
  _f_o93_c1() {   # a squash of a head that was not behind trunk: labelled by the merge-tree leg
    _o93sq "$1" 0 || return 1
    _o93rec "$LF/A" "$O93H" branch/c1 merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$O93H" | grep -qxF "order: recorded-after-merge $O93T (change present)" \
      && printf '%s' "$LOUT" | grep -qF 'by merge-tree' && printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE'
  }
  _f_o93_c1b() {   # the same on a git whose merge-tree --write-tree fails (exit 129): the tree leg labels it, with no "(change present)"
    _o93sq "$1" 0 || return 1
    _o93oldgit; _o93rec "$LF/A" "$O93H" branch/c1b merge; OSHIM_DIR=""
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$O93H" | grep -qxF "order: recorded-after-merge $O93T" \
      && printf '%s' "$LOUT" | grep -qF 'by tree' && printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE'
  }
  _f_o93_c1c() {   # the head was BEHIND trunk when squashed (its tree is not the squash's): only the merge-tree leg finds it
    _o93sq "$1" 1 || return 1
    [ "$(git -C "$LF/A" rev-parse "$O93H^{tree}")" != "$(git -C "$LF/A" rev-parse "$O93T^{tree}")" ] || return 1   # the fixture is not vacuous: the trees differ
    _o93rec "$LF/A" "$O93H" branch/c1c merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$O93H" | grep -qxF "order: recorded-after-merge $O93T (change present)" \
      && printf '%s' "$LOUT" | grep -qF 'by merge-tree'
  }
  _f_o93_c2a() {   # the approved sha IS origin's tip: labelled by ancestry, naming itself
    mkledger "$1"
    _o93rec "$LF/A" "$ASHA" branch/c2a merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$ASHA" | grep -qxF "order: recorded-after-merge $ASHA" \
      && printf '%s' "$LOUT" | grep -qF 'by ancestry'
  }
  _f_o93_c2b() {   # a --no-ff merge of the head, then trunk moved on: labelled by ancestry, naming the merge commit
    _o93nf "$1" || return 1
    _o93rec "$LF/A" "$O93H" branch/c2b merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$O93H" | grep -qxF "order: recorded-after-merge $O93M" \
      && printf '%s' "$LOUT" | grep -qF 'by ancestry'
  }
  _f_o93_c2c() {   # the head was FAST-FORWARDED onto origin's main, then trunk moved on: labelled by ancestry, naming the head itself
    mkledger "$1"; O93K="$(git -C "$LF/A" rev-parse --abbrev-ref HEAD)"
    ( set -e; cd "$LF/A"
      git checkout -q -b ofeat; printf 'feat change\n' > feat.txt; git add feat.txt; git commit -q -m feat
      git checkout -q "$O93K"
      git merge -q --ff-only ofeat >/dev/null 2>&1
      printf 'other\n' > other.txt; git add other.txt; git commit -q -m other
      git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    O93H="$(git -C "$LF/A" rev-parse ofeat)"; O93T="$(git -C "$LF/A" rev-parse HEAD)"
    [ "$(git --git-dir="$LF/remote.git" rev-parse refs/heads/main)" = "$O93T" ] && [ "$O93H" != "$O93T" ] || return 1   # the fixture is not vacuous: trunk is past the head
    _o93rec "$LF/A" "$O93H" branch/c2c merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _o93note "$LF/A" "$O93H" | grep -qxF "order: recorded-after-merge $O93H" \
      && printf '%s' "$LOUT" | grep -qF 'by ancestry'
  }
  _f_o93_c3() {   # before the merge: B's head is not on origin, so no label, no WARN, and the plain 13-line note
    mkledger "$1"
    _o93rec "$LF/B" "$BSHA" branch/c3 merge
    if _o93ran; then _op323=0; fi
    _c3n="$(_o93note "$LF/B" "$BSHA")"
    [ "$LRC" = 0 ] && [ "$(printf '%s\n' "$_c3n" | wc -l | tr -d ' ')" = 13 ] && ! printf '%s\n' "$_c3n" | grep -q '^order:' \
      && ! printf '%s' "$LOUT" | grep -qF 'already on origin' && ! printf '%s' "$LOUT" | grep -qF 'order not checked' \
      && ! printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE' && ! printf '%s' "$LOUT" | grep -qF 'last fetch'
  }
  _f_o93_c4() {   # an unlabelled merge record, the head is merged, a re-record is refused (rc 2): the first record stands, nothing is written
    mkledger "$1"
    _o93rec "$LF/B" "$BSHA" branch/c4 merge; _c4a="$LRC"   # before any merge: unlabelled
    git -C "$LF/B" push -q origin HEAD:refs/heads/main >/dev/null 2>&1   # BSHA is now merged (origin's main fast-forwards to it)
    _c4l="$(lrev "$LF/B")"; _c4r="$(rrev "$LF")"; _c4n="$(_o93note "$LF/B" "$BSHA")"
    _o93rec "$LF/B" "$BSHA" branch/c4 merge
    if [ "$_c4a" = 0 ] && _o93ran; then _op323=0; fi
    [ "$_c4a" = 0 ] && [ "$LRC" = 2 ] && printf '%s' "$LOUT" | grep -qF 'already holds an unlabelled merge GO for branch/c4' \
      && [ "$(lrev "$LF/B")" = "$_c4l" ] && [ "$(rrev "$LF")" = "$_c4r" ] && [ "$(_o93note "$LF/B" "$BSHA")" = "$_c4n" ]
  }
  _f_o93_c5() {   # a record already labelled may be replaced: rc 0, still one record for the scope, still labelled, the new token kept
    mkledger "$1"
    _o93rec "$LF/A" "$ASHA" branch/c5 merge; _c5a="$LRC"   # ASHA is origin's tip: labelled
    _o93rec "$LF/A" "$ASHA" branch/c5 merge --token "GO: c5 again"
    if [ "$_c5a" = 0 ] && _o93ran; then _op323=0; fi
    _c5n="$(_o93note "$LF/A" "$ASHA")"
    [ "$_c5a" = 0 ] && [ "$LRC" = 0 ] && [ "$(printf '%s\n' "$_c5n" | grep -c '^record: promotion')" = 1 ] \
      && printf '%s\n' "$_c5n" | grep -qxF 'approval-token: "GO: c5 again"' && printf '%s\n' "$_c5n" | grep -qxF "order: recorded-after-merge $ASHA" \
      && printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE'
  }
  _f_o93_c6() {   # the other gates (design, governance, release-candidate) on origin's tip: no line, no WARN
    mkledger "$1"; _c6ok=1
    _o93rec "$LF/A" "$ASHA" branch/c6d design --basis docs/architecture/x-design.md; _c6a="$LRC"; _c6oa="$LOUT"
    _o93rec "$LF/A" "$ASHA" branch/c6g governance; _c6b="$LRC"; _c6ob="$LOUT"
    _o93rec "$LF/A" "$ASHA" branch/c6r release-candidate; _c6c="$LRC"; _c6oc="$LOUT"
    if _opok; then _op323=0; fi
    [ "$_c6a" = 0 ] && [ "$_c6b" = 0 ] && [ "$_c6c" = 0 ] || _c6ok=0
    _c6n="$(_o93note "$LF/A" "$ASHA")"
    [ "$_c6ok" = 1 ] && [ "$(printf '%s\n' "$_c6n" | grep -c '^record: promotion')" = 3 ] && ! printf '%s\n' "$_c6n" | grep -q '^order:' \
      && ! printf '%s' "$_c6oa$_c6ob$_c6oc" | grep -qF 'already on origin' && ! printf '%s' "$_c6oa$_c6ob$_c6oc" | grep -qF 'RECORDED AFTER MERGE'
  }
  # C6b (the kit-tree half; the Owed list's half is scripts/new.sh's cell N1): the owner-facing words name the gate. vc-hosts.md and the solo bar's
  # refusal both say `--gate merge --rung integration`. Latched on docs/ROADMAP-KIT.md like the ci.yml trace-step lock above, so an adopter tree
  # (which has neither the kit's doc set nor its mutant) sees N/A and a kit tree never skips.
  _f_o93_c6b() {
    _op323=0
    grep -qF -e '--gate merge --rung integration' "$SCRIPT_DIR/../docs/adoption/vc-hosts.md" \
      && grep -qF -e 'merge GO at its own gate: --gate merge --rung integration' "$VERIFY"
  }
  _f_o96_c1() { _op323=0; grep -qF -e 'record your GO on that PR with --gate merge --rung integration' "$VERIFY" && grep -qF -e 'record each merge GO the same way' "$VERIFY"; }
  _f_o93_c7() {   # origin has moved (A lacks its tip) and A has no tracking ref: "order not checked", no label, the record goes on
    mkledger "$1"
    git -C "$LF/B" push -q origin HEAD:refs/heads/main >/dev/null 2>&1
    git -C "$LF/A" update-ref -d refs/remotes/origin/main
    if git -C "$LF/A" cat-file -e "${BSHA}^{commit}" 2>/dev/null; then return 1; fi   # the fixture is not vacuous: A does not hold origin's tip
    _o93rec "$LF/A" "$ASHA" branch/c7 merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF 'order not checked: no fetched copy of origin/main' \
      && ! _o93note "$LF/A" "$ASHA" | grep -q '^order:' && ! printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE'
  }
  _f_o93_c7b() {   # origin has moved, A holds the last fetch (ASHA, merged): "origin has moved", labelled from the tracking ref
    mkledger "$1"
    git -C "$LF/B" push -q origin HEAD:refs/heads/main >/dev/null 2>&1
    if git -C "$LF/A" cat-file -e "${BSHA}^{commit}" 2>/dev/null; then return 1; fi
    _o93rec "$LF/A" "$ASHA" branch/c7b merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF 'origin has moved' && printf '%s' "$LOUT" | grep -qF "origin's main per the last fetch" \
      && printf '%s' "$LOUT" | grep -qF 'by ancestry' \
      && _o93note "$LF/A" "$ASHA" | grep -qxF "order: recorded-after-merge $ASHA"
  }
  _f_o93_c7c() {   # --no-push, origin unreachable, every git call logged: no ls-remote runs, the tracking ref is read, the record is labelled
    mkledger "$1"
    _c7l="$D/o93-c7c-$1.log"; : > "$_c7l"; _c7s="$D/o93-c7c-shim-$1"; mkdir -p "$_c7s"; _c7g="$(command -v git)"
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$_c7l" "$_c7g" > "$_c7s/git"; chmod +x "$_c7s/git"
    git -C "$LF/A" remote set-url origin "$LF/no-such-remote.git"
    OSHIM_DIR="$_c7s"; _o93rec "$LF/A" "$ASHA" branch/c7c merge --no-push; OSHIM_DIR=""
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && [ -s "$_c7l" ] && ! grep -q 'ls-remote' "$_c7l" && printf '%s' "$LOUT" | grep -qF 'by ancestry' \
      && _o93note "$LF/A" "$ASHA" | grep -qxF "order: recorded-after-merge $ASHA"
  }
  _f_o93_c7d() {   # origin has moved, the last fetch does not hold the head: the "checked against the last fetch" line, no label
    mkledger "$1"
    git -C "$LF/B" push -q origin HEAD:refs/heads/main >/dev/null 2>&1
    printf 'a-local\n' >> "$LF/A/f.txt"; git -C "$LF/A" add f.txt; git -C "$LF/A" commit -q -m a-local
    _c7da="$(git -C "$LF/A" rev-parse HEAD)"
    _o93rec "$LF/A" "$_c7da" branch/c7d merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -qF 'order checked against the last fetch of origin/main' && printf '%s' "$LOUT" | grep -qF 'no merge seen' \
      && ! _o93note "$LF/A" "$_c7da" | grep -q '^order:'
  }
  _f_o93_c8() {   # trace: --ref prints the suffix; --recent counts the late record in an OK window and in a FAIL window, with the exit codes unchanged
    _o93sq "$1" 0 || return 1
    _o93rec "$LF/A" "$O93H" branch/c8 merge
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] || return 1
    _c8r="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --ref "$O93T" 2>&1 )" && _c8rc=0 || _c8rc=$?
    _c8o="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --recent 2 --from "$O93K" 2>&1 )" && _c8oc=0 || _c8oc=$?
    printf 'x\n' >> "$LF/A/f.txt"; git -C "$LF/A" commit -q -am extra   # a recordless trunk commit: the window now FAILS
    _c8f="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --recent 3 --from "$O93K" 2>&1 )" && _c8fc=0 || _c8fc=$?
    LRC="$_c8rc/$_c8oc/$_c8fc"; LOUT="$_c8r | $_c8o | $_c8f"
    [ "$_c8rc" = 0 ] && [ "$_c8oc" = 0 ] && [ "$_c8fc" = 1 ] \
      && printf '%s' "$_c8r" | grep -qF 'go-by: (none recorded)  order: recorded-after-merge' \
      && printf '%s' "$_c8o" | grep -qF 'of those, 1 were recorded after their merge' && printf '%s' "$_c8f" | grep -qF 'of those, 1 were recorded after their merge'
  }
  # sync (V1): the labelled shape (13 lines plus the order line = 14) is accepted and published byte-identical; a malformed order value is refused
  # naming it; a one-act note that carries an order line is still refused as a grammar break (13(d)).
  _f_o93_c9() {
    lfix "$1"; lgo "$LF/B" "$BSHA" 's/^zzz//' "order: recorded-after-merge $ASHA"
    _c9n="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && [ "$_c9n" = 14 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" \
      && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '14p')" = "order: recorded-after-merge $ASHA" ]
  }
  _f_o93_c9d() {   # the merge-tree spelling: the order line carries ` (change present)`; sync accepts it and publishes it byte-identical
    lfix "$1"; lgo "$LF/B" "$BSHA" 's/^zzz//' "order: recorded-after-merge $ASHA (change present)"
    _c9dn="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && [ "$_c9dn" = 14 ] && [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" \
      && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '14p')" = "order: recorded-after-merge $ASHA (change present)" ]
  }
  _f_o93_c9b() {
    lfix "$1"; lgo "$LF/B" "$BSHA" 's/^zzz//' "order: recorded-after-merge not-a-sha"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && lvrefused "order: not 'recorded-after-merge <40 hex>'"
  }
  _f_o93_c9c() {
    lfix "$1"; printf '%s\n' "$BSHA" > "$_GH727/sha"; lgo "$LF/B" "$BSHA" "$_RVSED" 'go-act: review' "order: recorded-after-merge $ASHA"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    _ppath="$PATH"; PATH="$_GH727:$PATH"; lsnap; lsync "$LF/B"; PATH="$_ppath"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && lvrefused 'grammar'
  }
  _f_o93_c10() {   # land never runs the order test: a squash-merged head is refused by 0f (no note); a head equal to the tip lands with no order line
    mkorigin "$1"; rm -f "$LAND_MARK"
    ( set -e; cd "$LOA"; git checkout -q -b c10feat; printf 'feat\n' > feat.txt; git add feat.txt; git commit -q -m feat
      _c10h="$(git rev-parse HEAD)"; printf '%s\n' "$_c10h" > "$LO/c10h"
      git checkout -q "$LOTRUNK"; git merge --squash c10feat >/dev/null 2>&1; git commit -q -m squash; git push -q origin HEAD:refs/heads/main ) >/dev/null 2>&1
    _c10h="$(cat "$LO/c10h" 2>/dev/null || true)"; [ -n "$_c10h" ] || return 1
    lland "$LAND_STUB" "$_c10h" control-plane "branch/$1" --gate merge --rung integration
    _c10a="$_ldc"; _c10ao="$_ld_out"; _c10am=no; [ ! -f "$LAND_MARK" ] || _c10am=yes
    if onote "$_c10h"; then _c10an=yes; else _c10an=no; fi
    mkorigin "$1-tip"; rm -f "$LAND_MARK"
    lland "$LAND_STUB" "$LOSHA" control-plane "branch/$1" --gate merge --rung integration
    _c10bn="$(git --git-dir="$LO/remote.git" notes --ref="$LR2" show "$LOSHA" 2>/dev/null || true)"
    LRC="$_c10a/$_ldc"; LOUT="$_c10ao | $_ld_out"
    if _opok; then _op323=0; fi
    [ "$_c10a" = 1 ] && [ "$_c10am" = no ] && [ "$_c10an" = no ] && printf '%s' "$_c10ao" | grep -qF 'serial land needs an up-to-date head' \
      && [ "$_ldc" = 0 ] && [ -f "$LAND_MARK" ] && onote "$LOSHA" && printf '%s\n' "$_c10bn" | grep -qxF 'gate: merge' && ! printf '%s\n' "$_c10bn" | grep -q '^order:'
  }
  _f_o93_c12() {   # no origin remote at all: no check, no line, no WARN (the offline fixture shape)
    _c12="$LROOT/$1"; rm -rf "$_c12"; mkdir -p "$_c12"
    ( set -e; cd "$_c12"; git init -q; git config user.email t@e; git config user.name t; git config commit.gpgsign false
      printf 'a\n' > f.txt; git add f.txt; git commit -qm base ) >/dev/null 2>&1
    _c12s="$(git -C "$_c12" rev-parse HEAD)"
    _o93rec "$_c12" "$_c12s" branch/c12 merge --no-push
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && ! printf '%s' "$LOUT" | grep -qF 'order not checked' && ! printf '%s' "$LOUT" | grep -qF 'already on origin' \
      && ! printf '%s' "$LOUT" | grep -qF 'RECORDED AFTER MERGE' && ! _o93note "$_c12" "$_c12s" | grep -q '^order:'
  }
  _j323 1093-C1 _f_o93_c1 - "a squash of a head that was not behind trunk is labelled by the merge-tree leg: the note names the squash commit with (change present), the WARN says by merge-tree, the OK line says RECORDED AFTER MERGE"
  _j323 1093-C1m _f_o93_c1 's/if \[ -n "\$_od_mt" \] && \[ "\$_od_mt" = "\$_od_tt" \]; then _od_leg=merge-tree/if false; then _od_leg=merge-tree/' "dropping the merge-tree leg labels it by the tree leg instead"
  _j323 1093-C1b _f_o93_c1b - "on a git whose merge-tree --write-tree fails (exit 129) the tree leg labels the squash: by tree, no (change present)"
  _j323 1093-C1bm _f_o93_c1b 's/then _od_leg=tree; fi/then :; fi/' "dropping the tree leg leaves the squash unlabelled on an old git"
  _j323 1093-C1c _f_o93_c1c - "a head that was behind trunk when squashed (its tree differs from the squash's) is still labelled by the merge-tree leg"
  _j323 1093-C1cm _f_o93_c1c 's/if \[ -n "\$_od_mt" \] && \[ "\$_od_mt" = "\$_od_tt" \]; then _od_leg=merge-tree/if false; then _od_leg=merge-tree/' "with the merge-tree leg gone only the tree leg is left, and it misses a head that was behind"
  _j323 1093-C2a _f_o93_c2a - "a merge GO on origin's tip itself is labelled by ancestry, naming that sha"
  _j323 1093-C2am _f_o93_c2a 's/0) _od_leg=ancestry/9) _od_leg=ancestry/' "dropping the ancestry leg turns the tip itself into 'order not checked', unlabelled"
  _j323 1093-C2b _f_o93_c2b - "a --no-ff merge of the head, with trunk moved on, is labelled by ancestry, naming the merge commit"
  _j323 1093-C2bm _f_o93_c2b 's|git -C "\$ROOT" merge-base --is-ancestor "\$_od_a" "\$_od_tip" >/dev/null 2>&1|[ "$_od_a" = "$_od_tip" ]|' "an ancestry leg that reads only 'asha equals the tip' hands the merge to the merge-tree leg (by merge-tree, not by ancestry)"
  _j323 1093-C2c _f_o93_c2c - "a head fast-forwarded onto origin's main, then trunk moved on, is labelled by ancestry, naming the head itself"
  _j323 1093-C2cm _f_o93_c2c '/\${_od_trunk}^1/ s/|| _od_trunk="\$_od_a"$/|| :/' "without the fast-forward check the note names the trunk commit after the head, not the head"
  _j323 1093-C3 _f_o93_c3 - "a head that is not on origin gets no order line, no WARN and the plain 13-line note"
  _j323 1093-C3m _f_o93_c3 's/if \[ -z "\$_od_leg" \]; then/if false; then/' "labelling every record adds an order line to a head that is not merged"
  _j323 1093-C4 _f_o93_c4 - "a re-record over an unlabelled merge record, once the head is merged, is refused rc 2 and writes nothing"
  _j323 1093-C4m _f_o93_c4 's/if \[ "\$PV_ORD_AFTER" = 1 \] && _pv_ordpk=/if false \&\& _pv_ordpk=/' "deleting the refusal lets the late record replace the earlier one"
  _j323 1093-C5 _f_o93_c5 - "a record that is already labelled may be replaced by another late one: rc 0, one record for the scope, still labelled"
  _j323 1093-C5m _f_o93_c5 's/\[ -z "\$(_pv_rec_field "\$_pv_ordpk" order)" \]/true/' "refusing every re-record refuses the replacement of a labelled record"
  _j323 1093-C6 _f_o93_c6 - "design, governance and release-candidate GOs on origin's tip carry no order line and no WARN"
  _j323 1093-C6m _f_o93_c6 's/if \[ "\$gate" = merge \] && \[ "\$PV_REC_LAND" != 1 \]; then _pv_order_test/if [ "$PV_REC_LAND" != 1 ]; then _pv_order_test/' "running the test for every gate labels a design, governance or release-candidate GO"
  if [ ! -f "$SCRIPT_DIR/../docs/ROADMAP-KIT.md" ]; then
    echo "N/A: 1093-C6b: the gate named in vc-hosts.md and in the solo-bar refusal — not a kit tree (no docs/ROADMAP-KIT.md)"
  else
    _j323 1093-C6b _f_o93_c6b - "vc-hosts.md and the solo bar's refusal both name the gate: --gate merge --rung integration"
    _j323 1093-C6bm _f_o93_c6b 's/at its own gate: --gate merge --rung integration/at its own gate/' "dropping the gate from the solo bar's refusal leaves an owner reading no gate to record at"
  fi
  _j323 1196-C1 _f_o96_c1 - "land's team-bar refusal names the merge gate for the declaring PR and for each interim merge GO"
  _j323 1196-C1m _f_o96_c1 's/on that PR with --gate merge --rung integration/on that PR/' "dropping the gate from land's refusal leaves an adopter free to record the declaring GO at another gate"
  _j323 1196-C1n _f_o96_c1 's/record each merge GO the same way/record each GO the same way/' "widening the interim words to each GO tells an adopter to record design GOs at the merge gate"
  _j323 1093-C7 _f_o93_c7 - "origin has moved and A has no tracking ref: 'order not checked: no fetched copy', no label, the record still succeeds"
  _j323 1093-C7m _f_o93_c7 '/no fetched copy of/ s/echo /: /' "an unreadable tip that warns nothing reads as 'before the merge' silently"
  _j323 1093-C7b _f_o93_c7b - "origin has moved and A holds the last fetch: 'origin has moved', and the record is labelled from the tracking ref"
  _j323 1093-C7bm _f_o93_c7b '/cat-file -e "\${_od_tip}/ s/elif ! /elif false \&\& ! /' "trusting a tip that is not local (no fall back to the tracking ref) cannot compare, so it does not label"
  _j323 1093-C7c _f_o93_c7c - "--no-push with origin unreachable and every git call logged: no ls-remote, the tracking ref is read, labelled by ancestry"
  _j323 1093-C7cm _f_o93_c7c '/^_pv_order_tip() {/,/^}/ s/if \[ "\$nopush" = 0 \]; then/if true; then/' "running ls-remote under --no-push puts an ls-remote in the git log"
  _j323 1093-C7d _f_o93_c7d - "origin has moved and the last fetch does not hold the head: the 'checked against the last fetch ... no merge seen' line, no label"
  _j323 1093-C7dm _f_o93_c7d '/order checked against the last fetch/ s/echo /: /' "dropping the 'checked against the last fetch' line hides that the answer came from a stale tracking ref"
  _j323 1093-C8 _f_o93_c8 - "trace --ref prints the order suffix; --recent counts the late record in an OK window and in a FAIL window; the exit codes are 0, 0 and 1"
  _j323 1093-C8m _f_o93_c8 's/_tgx="\$_tgx  order: recorded-after-merge"/_tgx="$_tgx"/' "dropping the suffix leaves trace --ref silent about a late record"
  _j323 1093-C9 _f_o93_c9 - "sync accepts a labelled local-only note (13 lines plus the order line) and publishes it byte-identical"
  _j323 1093-C9m _f_o93_c9 's/"order: recorded-after-merge "\*) _vc_fmt=15 ;;/"order: recorded-after-merge "*) _vc_fmt=13 ;;/' "not recognising the order line as a shape refuses a labelled note as a 14th line of a 13-line shape"
  _j323 1093-C9d _f_o93_c9d - "sync accepts a labelled local-only note whose order line ends (change present) and publishes it byte-identical"
  _j323 1093-C9dm _f_o93_c9d '/^_pv_vc_order() {/,/^}/ s/^  _vc_ov="\${_vc_ov%.*$/  :/' "not stripping (change present) before the hex check refuses the merge-tree spelling that record writes"
  _j323 1093-C9b _f_o93_c9b - "sync refuses a malformed order value, naming order, with both remedies and nothing moved"
  _j323 1093-C9bm _f_o93_c9b '/^_pv_vc_order() {/,/^}/ s/_pv_ord_hex40 "\$_vc_ov" ||/true ||/' "an unvalidated order value publishes a note record could never write"
  _j323 1093-C9c _f_o93_c9c - "a one-act note that carries an order line is still refused as a grammar break (13(d) unchanged)"
  _j323 1093-C9cm _f_o93_c9c 's/echo go-pr; fi ;;/echo go-pr; elif [ "$_vc_fmt" = 14 ]; then echo order; fi ;;/; s/^    15) _vc_want=14 ;;/    14) _vc_want=15 ;;/' "letting a one-act note take a 15th order line accepts a shape record never writes"
  _j323 1093-C10 _f_o93_c10 - "land never runs the order test: a squash-merged head is refused by 0f with no note; a head equal to origin's tip lands with no order line"
  J323_COPY=1
  _j323 1093-C10m _f_o93_c10 's/ && \[ "\$PV_REC_LAND" != 1 \]; then _pv_order_test/; then _pv_order_test/' "running the check on the land path labels the head that equals origin's tip"
  J323_COPY=0
  _j323 1093-C12 _f_o93_c12 - "a repository with no origin remote: no check, no line, no WARN"
  _j323 1093-C12m _f_o93_c12 '/^_pv_order_test() {/,/^}/ s#git -C "\$ROOT" config --get remote.origin.url >/dev/null 2>&1 || return 0#:#' "checking with no origin remote prints an 'order not checked' WARN"

  # =====================================================================================
  # SWAS-1355 T2 (phase 1: cells only; they are red until the code lands): the design GO's dial (DESIGN_GO_ACT, read from origin's default
  # branch like GO_ACT), the typed-path refusal under it, the mode exclusions for the comment path, and the `record` flag parse (I1-I3, PE2, PE3, E5).
  # Every refusal here asserts rc 2, the exact first-line token `record: design GO refused (<token>)`, no note on the sha, and an unmoved ledger.
  # Fixtures reuse mkledger: origin's main gets a `.kit/dials.conf` commit written straight into the bare repository (_gc_dial), so the clone's
  # working tree and the approved tree never carry it. The T2 stub (--go-act comment, all else valid) stops at read-failed:api and writes no note;
  # T3a replaces that cell. Not here: the comment-path errata leg (T3b), the read, the binding and the note shape (T3a, T3b).
  # Globals and tokens the code must honour are listed in the phase-1 hand-back (the contract for phase 2).
  # =====================================================================================
  J323_COPY=0
  _gcNL='
'
  _gc_dial() {   # <dial text> -> origin's main gets a new commit whose .kit/dials.conf is <dial text>; A fetches it (A's tree and branch are untouched)
    _gcrg="$LF/remote.git"
    git --git-dir="$_gcrg" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1 || return 1
    if ! git --git-dir="$_gcrg" rev-parse -q --verify refs/heads/main >/dev/null 2>&1; then
      git -C "$LF/A" push -q origin "$ASHA:refs/heads/main" >/dev/null 2>&1 || return 1
    fi
    _gcbl="$(printf '%s\n' "$1" | git --git-dir="$_gcrg" hash-object -w --stdin)" || return 1
    _gcix="$LF/gc.index"; rm -f "$_gcix"
    GIT_INDEX_FILE="$_gcix" git --git-dir="$_gcrg" read-tree refs/heads/main || return 1
    GIT_INDEX_FILE="$_gcix" git --git-dir="$_gcrg" update-index --add --cacheinfo "100644,$_gcbl,.kit/dials.conf" || return 1
    _gctr="$(GIT_INDEX_FILE="$_gcix" git --git-dir="$_gcrg" write-tree)" || return 1
    _gcc2="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e git --git-dir="$_gcrg" commit-tree "$_gctr" -p refs/heads/main -m dials)" || return 1
    git --git-dir="$_gcrg" update-ref refs/heads/main "$_gcc2" || return 1
    [ "${_GC_NOFETCH:-0}" = 1 ] && return 0   # F-K: GC-DIAL-TIP-UNFETCHED leaves origin's new tip out of A
    git -C "$LF/A" fetch -q origin >/dev/null 2>&1 || return 1
  }
  _gc_fx() { mkledger "$1" && _gc_dial "$2"; }   # <name> <dial text>: a ledger fixture whose origin carries that dial file
  _gcc() {   # <clone> <sha> <scope> <basis> [args...] -> LRC, LOUT: a design record with NO --approved-by and NO --token (the comment spelling is the caller's)
    _gcc_c="$1"; _gcc_s="$2"; _gcc_x="$3"; _gcc_b="$4"; shift 4
    # SWAS-1355 T3a: _GC_GHD (set by _gcb_fx, else empty) is the lgh shim dir for the comment path's forge; first on PATH, so no live forge call can be made
    if LOUT="$( cd "$_gcc_c" && { [ -z "${_GC_GHD:-}" ] || PATH="$_GC_GHD:$PATH"; } && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" record \
        --approved-sha "$_gcc_s" --gate design --rung integration --class control-plane --scope "$_gcc_x" --basis "$_gcc_b" "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
  }
  _gc_chk() {   # <token> [args...] -> comment-spelling record on A at ASHA is refused rc 2 with that token, no note, ledgers unmoved
    _gk_t="$1"; shift; _ri_pre "$LF/A"
    _gcc "$LF/A" "$ASHA" branch/gck "$_riX" "$@"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused ($_gk_t)" && _ri_nonote "$LF/A" "$ASHA"
  }
  _gc_chkre() {   # <token regex, ERE> [args...] -> as _gc_chk, the token matched as an ERE (flag-given:<flag> may or may not carry its dashes)
    _gk_r="$1"; shift; _ri_pre "$LF/A"
    _gcc "$LF/A" "$ASHA" branch/gck "$_riX" "$@"; _ri_ran
    [ "$LRC" = 2 ] && printf '%s\n' "$LOUT" | grep -Eq "design GO refused [(]${_gk_r}[)]" && _ri_nonote "$LF/A" "$ASHA" \
      && [ "$(rrev "$LF")" = "$_rip_o" ]
  }
  _gc_typed_chk() {   # <token> [extra record args...] -> a TYPED design GO (_rir) is refused rc 2 with that token, no note on ASHA, ledgers unmoved
    _gt_t="$1"; shift; _ri_pre "$LF/A"
    _rir "$LF/A" "$ASHA" branch/gct "$_riX" "$@"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused ($_gt_t)" && _ri_nonote "$LF/A" "$ASHA"
  }
  _gc_contrib_on() {   # swap the gate under test for the contributor-definite copy (restore with _gc_contrib_off before asserting)
    [ -f "$PV_ROOT/contrib/scripts/promotion-verify.sh" ] || pv_mkscripts "$PV_REAL" "$PV_ROOT/contrib" contributor-definite || return 1
    _gcv0="$VERIFY"; VERIFY="$PV_ROOT/contrib/scripts/promotion-verify.sh"
  }
  _gc_contrib_off() { VERIFY="$_gcv0"; }

  # --- GC-DIAL-*: the dial read from ORIGIN's default branch, never the approved tree, never the environment (I3) ---
  _f_gc_dialtyped() {   # origin says comment: the typed bare-path design GO is refused, naming the exact line to post; nothing written
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    _gc_typed_chk dial-typed && _ri_said "GO design $ASHA"
  }
  _f_gc_dialabsent() {   # origin has a dials.conf with no DESIGN_GO_ACT: today's typed GO records and publishes (passes today)
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _rir "$LF/A" "$ASHA" branch/gcda "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _f_gc_dialtypedval() {   # DESIGN_GO_ACT=typed reads the same as absent: the typed GO records (passes today)
    _gc_fx "$1" "DESIGN_GO_ACT=typed" || return 1
    _rir "$LF/A" "$ASHA" branch/gcdv "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _f_gc_dialorigin() {   # origin unreadable while the LOCAL .kit/dials.conf reads comment: refused origin-unreadable (--no-push with no tracking tip reaches the F-A fallback, PE10; then pushing, the same committed-HEAD fallback)
    # F-A: the local fallback reads the dial as COMMITTED at HEAD, never the working tree, so the file is committed at A's HEAD (ASHA stays the approved sha).
    mkledger "$1"; mkdir -p "$LF/A/.kit"; printf 'DESIGN_GO_ACT=comment\n' > "$LF/A/.kit/dials.conf"
    ( cd "$LF/A" && git add .kit/dials.conf && git commit -qm localdial ) >/dev/null 2>&1 || return 1
    git -C "$LF/A" remote set-url origin "$LF/nowhere.git"
    git -C "$LF/A" symbolic-ref -d refs/remotes/origin/HEAD >/dev/null 2>&1 || :   # PE10: with no tracking tip, --no-push takes the F-A fallback, which refuses on HEAD's committed comment dial
    git -C "$LF/A" update-ref -d refs/remotes/origin/main >/dev/null 2>&1 || :
    ! git -C "$LF/A" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1 || return 1
    _gc_typed_chk origin-unreadable --no-push || return 1
    _gc_typed_chk origin-unreadable
  }
  _f_gc_dialuntracked() {   # F-A: origin unreadable and the comment dial only in the UNCOMMITTED working tree: not read, the typed GO records
    mkledger "$1"; mkdir -p "$LF/A/.kit"; printf 'DESIGN_GO_ACT=comment\n' > "$LF/A/.kit/dials.conf"
    git -C "$LF/A" remote set-url origin "$LF/nowhere.git"
    _rir "$LF/A" "$ASHA" branch/gcdu "$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$ASHA"
  }
  _f_gc_dialtipunfetched() {   # F-A: origin's tip carries the comment dial but is NOT in A: record fetches it and refuses dial-typed (the typed GO is not recorded)
    _GC_NOFETCH=1; _gc_fx "$1" "DESIGN_GO_ACT=comment" || { _GC_NOFETCH=0; return 1; }
    _GC_NOFETCH=0
    _gc_typed_chk dial-typed && _ri_said "GO design $ASHA"
  }
  _f_gc_dialoriginnone() {   # origin unreadable and no local dial reading comment: the typed path stands (--no-push records; passes today)
    mkledger "$1"; mkdir -p "$LF/A/.kit"; printf 'DESIGN_GO_ACT=typed\n' > "$LF/A/.kit/dials.conf"
    git -C "$LF/A" remote set-url origin "$LF/nowhere.git"
    _rir "$LF/A" "$ASHA" branch/gcdn "$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$ASHA"
  }
  _f_gc_dialtree() {   # the dial only in the APPROVED tree (origin has none): not read, the typed GO records (passes today)
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    ( cd "$LF/A" && printf '\nA line the approved commit adds so it touches the design.\n' >> docs/architecture/x-design.md \
        && mkdir -p .kit && printf 'DESIGN_GO_ACT=comment\n' > .kit/dials.conf && git add docs/architecture/x-design.md .kit/dials.conf && git commit -qm treedial ) >/dev/null 2>&1 || return 1
    _gct="$(_ri_head "$LF/A")"
    _rir "$LF/A" "$_gct" branch/gcdt "$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$_gct"
  }
  _f_gc_dialenv() {   # DESIGN_GO_ACT=comment in the environment, origin without it: not read, the typed GO records (passes today)
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    DESIGN_GO_ACT=comment; export DESIGN_GO_ACT
    _rir "$LF/A" "$ASHA" branch/gcde "$_riX"; _ri_ran
    unset DESIGN_GO_ACT
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _f_gc_dialcase() {   # --gate DESIGN (folded to design) is judged as a design GO: refused under the dial
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    _gc_typed_chk dial-typed --gate DESIGN
  }
  _f_gc_dialnopush() {   # --no-push is no way round the dial (the unpublished note would ride out with the next push)
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    _gc_typed_chk dial-typed --no-push && [ "$(lrev "$LF/A")" = none ]
  }
  _f_gc_nopushnotrack() {   # PE10: --no-push with origin configured but no tracking tip takes the F-A fallback; HEAD carries no dial, so the typed GO records (the brownfield/PV2 shape)
    mkledger "$1" || return 1
    git -C "$LF/A" symbolic-ref -d refs/remotes/origin/HEAD >/dev/null 2>&1 || :
    git -C "$LF/A" update-ref -d refs/remotes/origin/main >/dev/null 2>&1 || :
    ! git -C "$LF/A" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1 || return 1
    _rir "$LF/A" "$ASHA" branch/gcnt "$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$ASHA"
  }
  _f_gc_nopushnoorigin() {   # PE9: --no-push with NO origin remote at all: no relationship to read, the typed GO records as today (committed-HEAD fallback, no dial)
    mkledger "$1" || return 1
    git -C "$LF/A" remote remove origin >/dev/null 2>&1 || return 1
    _rir "$LF/A" "$ASHA" branch/gcno "$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$ASHA"
  }
  _f_gc_errata() {   # a typed ERRATA design GO (its design GO already recorded, before the dial) is refused under the dial
    # The comment-path errata leg (a comment GO that records an errata-basis GO) belongs to T3b and is NOT asserted here.
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/gce "$_riX"; [ "$LRC" = 0 ] || return 1
    _gc_dial "DESIGN_GO_ACT=comment" || return 1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_riE1" branch/gce docs/architecture/x-errata.md; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (dial-typed)" && _ri_nonote "$LF/A" "$_riE1"
  }
  _f_gc_inhunaff() {   # an inherited-form (<P>:<path>) design GO is not refused by the dial (passes today)
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/gcip "$_riX"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _gci="$(_ri_head "$LF/A")"
    _gc_dial "DESIGN_GO_ACT=comment" || return 1
    _rir "$LF/A" "$_gci" branch/gci "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/gcip"; _ri_ran   # SWAS-1355 T5: the composed token
    [ "$LRC" = 0 ] && rnote "$LF" "$_gci"
  }
  _j323 GC-DIAL-TYPED _f_gc_dialtyped - "origin sets DESIGN_GO_ACT=comment: a typed bare-path design GO is refused rc 2 (dial-typed), the first line names the token, the line to post names the full sha, nothing is written"
  _f_gc_dialhashform() {   # contributor definite + origin sets the dial + a typed HASH-FORM basis, --no-push: still refused dial-typed (TM-18/E5)
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    _gc_contrib_on || return 1
    _gch2="$(printf '%064d' 0)"
    _ri_pre "$LF/A"; _rir "$LF/A" "$ASHA" branch/gchf "sha256:$_gch2 design/x-design.md" --no-push; _ri_ran
    _gc_contrib_off
    _ri_neg0 "$LF/A" "design GO refused (dial-typed)" && _ri_nonote "$LF/A" "$ASHA"
  }
  _j323 GC-DIAL-HASHFORM _f_gc_dialhashform - "contributor definite, origin sets the dial, a typed hash-form basis (--no-push): refused dial-typed, no note (the dial check precedes the design legs)"
  _j323 GC-DIAL-ABSENT _f_gc_dialabsent - "origin's dials.conf carries no DESIGN_GO_ACT: the typed design GO records and publishes as today"
  _j323 GC-DIAL-TYPEDVAL _f_gc_dialtypedval - "DESIGN_GO_ACT=typed on origin reads as absent: the typed design GO records and publishes"
  _j323 GC-DIAL-ORIGIN _f_gc_dialorigin - "origin unreadable while the local .kit/dials.conf reads comment: refused rc 2 (origin-unreadable), with --no-push and without, nothing written"
  _j323 GC-DIAL-ORIGINm _f_gc_dialorigin '/# MUT-1355-FALLBACK-REFUSE$/s/_pv_gc_refuse origin-unreadable/return 0; _pv_gc_refuse origin-unreadable/' "dropping the fallback's comment refusal lets a typed GO record over HEAD's comment dial when origin is unreadable or untracked"
  _j323 GC-DIAL-ORIGIN-NONE _f_gc_dialoriginnone - "origin unreadable and the local dial reads typed: the typed path stands (--no-push records)"
  _j323 GC-DIAL-ORIGIN-UNTRACKED _f_gc_dialuntracked - "origin unreadable and an UNCOMMITTED working-tree dial reads comment: not read (only HEAD's committed dial is), the typed path stands (--no-push records)"
  _j323 GC-DIAL-TIP-UNFETCHED _f_gc_dialtipunfetched - "origin's tip (carrying DESIGN_GO_ACT=comment) is seen but not in the clone: record fetches it and refuses dial-typed, never falling to the local file"
  _j323 GC-DIAL-TREE _f_gc_dialtree - "the dial only in the approved tree (origin has none) is not read: the typed design GO records"
  _j323 GC-DIAL-ENV _f_gc_dialenv - "DESIGN_GO_ACT=comment exported in the environment, origin without it, is not read: the typed design GO records"
  _j323 GC-DIAL-CASE _f_gc_dialcase - "--gate DESIGN typed under the dial is judged after the fold and refused (dial-typed)"
  _j323 GC-DIAL-NOPUSH _f_gc_dialnopush - "a typed design GO with --no-push under the dial is refused (dial-typed): no unpublished note is left to ride out with a later push"
  _j323 GC-NOPUSH-NOTRACK _f_gc_nopushnotrack - "PE10: --no-push with origin configured and no refs/remotes/origin/<branch> takes the F-A fallback; HEAD has no dial, so the typed GO records (main's PV2 brownfield shape)"
  _j323 GC-NOPUSH-NOTRACKm _f_gc_nopushnotrack '/# MUT-1355-FALLBACK$/s/|| return 0/|| :/' "a fallback that refuses with no dial at HEAD blocks an unfetched clone's typed GO"
  _j323 GC-NOPUSH-NOORIGIN _f_gc_nopushnoorigin - "PE9/PE10: --no-push with no origin remote at all records the typed GO as today (no refusal)"
  _j323 GC-NOPUSH-NOORIGINm _f_gc_nopushnoorigin '/# MUT-1355-FALLBACK$/s/|| return 0/|| :/' "a fallback that refuses with no dial at HEAD blocks an offline repository's typed GO"
  _j323 GC-ERRATA _f_gc_errata - "a typed errata-basis design GO under the dial is refused (dial-typed); the comment-path errata leg is T3b's"
  _j323 GC-INH-UNAFFECTED _f_gc_inhunaff - "an inherited-form (<P>:<path>) design GO under the dial is not refused by it and records"

  # --- GC-1ACCT: under the one-account fallback (one-account, or the old spelling solo) the dial is NOT read; the comment path is refused (E5, PE3) ---
  _gcOA="MERGE_RELATIONSHIP=one-account${_gcNL}AGENT_LOGIN=acme-agent${_gcNL}DESIGN_GO_ACT=comment"
  _gcSO="MERGE_RELATIONSHIP=solo${_gcNL}DESIGN_GO_ACT=comment"
  # F-D: the fallback holds only when AGENT_LOGIN is the owner of origin's URL, so the one-account fixtures name an owner-matching forge URL (insteadOf sends git traffic to the bare repository).
  _gc1a_wire() { git -C "$LF/A" config url."$LF/remote.git".insteadOf "https://github.com/$2/widgets.git" && git -C "$LF/A" remote set-url origin "https://github.com/$2/widgets.git"; }   # <name unused> <owner>
  _f_gc_1a_typed_oa() { _gc_fx "$1" "$_gcOA" || return 1; _gc1a_wire "$1" acme-agent || return 1; _rir "$LF/A" "$ASHA" branch/gc1a "$_riX"; _ri_ran; [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"; }
  _f_gc_1a_typed_solo() { _gc_fx "$1" "$_gcSO" || return 1; _rir "$LF/A" "$ASHA" branch/gc1b "$_riX"; _ri_ran; [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"; }
  _f_gc_1a_typed_nonowner() {   # F-D: AGENT_LOGIN is not origin's owner (another login, then a case-differing one is the owner and holds): the fallback reads team, the dial is read, the typed GO is refused
    _gc_fx "$1" "$_gcOA" || return 1; _gc1a_wire "$1" someone-else || return 1
    _gc_typed_chk dial-typed || return 1
    git -C "$LF/A" config --unset url."$LF/remote.git".insteadOf || return 1
    _gc1a_wire "$1" ACME-Agent || return 1   # the owner compare folds case: the fallback holds and the typed GO records
    _rir "$LF/A" "$ASHA" branch/gc1n "$_riX"; _ri_ran; [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$ASHA"
  }
  _f_gc_1a_comment_oa() { _gc_fx "$1" "$_gcOA" || return 1; _gc1a_wire "$1" acme-agent || return 1; _gc_chk relationship-one-account --go-act comment --pr 7; }
  _f_gc_1a_comment_solo() { _gc_fx "$1" "$_gcSO" || return 1; _gc_chk relationship-one-account --go-act comment --pr 7; }
  _j323 GC-1ACCT-TYPED _f_gc_1a_typed_oa - "MERGE_RELATIONSHIP=one-account (with AGENT_LOGIN) and DESIGN_GO_ACT=comment on origin: the dial is not read, the typed design GO records"
  _j323 GC-1ACCT-NONOWNER _f_gc_1a_typed_nonowner - "AGENT_LOGIN that is not the owner of origin's URL reads team: the dial is read and the typed design GO is refused (dial-typed); an owner differing only in case holds the fallback and the typed GO records"
  _j323 GC-1ACCT-TYPED-SOLO _f_gc_1a_typed_solo - "the old spelling solo with DESIGN_GO_ACT=comment: the dial is not read, the typed design GO records"
  _j323 GC-1ACCT-COMMENT _f_gc_1a_comment_oa - "--go-act comment under one-account is refused rc 2 (relationship-one-account), nothing written"
  _j323 GC-1ACCT-COMMENT-SOLO _f_gc_1a_comment_solo - "--go-act comment under the old spelling solo is refused rc 2 (relationship-one-account), nothing written"

  # --- GC-CONTRIB: contributor mode (E5). The dial IS read: a typed GO is refused only when origin itself sets it; the comment path is refused ---
  _f_gc_contrib_dial() {   # contributor definite, origin sets the dial, --no-push (the contributor spelling): refused dial-typed
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    _gc_contrib_on || return 1
    _ri_pre "$LF/A"; _rir "$LF/A" "$ASHA" branch/gcc1 "$_riX" --no-push; _ri_ran
    _gc_contrib_off
    _ri_neg0 "$LF/A" "design GO refused (dial-typed)" && _ri_nonote "$LF/A" "$ASHA"
  }
  _f_gc_contrib_nodial() {   # contributor definite, origin carries no dial: the typed GO records (a non-kit origin never deadlocks)
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_contrib_on || return 1
    _rir "$LF/A" "$ASHA" branch/gcc2 "$_riX" --no-push; _ri_ran
    _gc_contrib_off
    [ "$LRC" = 0 ] && lnote "$LF/A" "$ASHA"
  }
  _f_gc_contrib_comment() {   # contributor definite: --go-act comment is refused (contributor-mode), before any read, nothing written
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_contrib_on || return 1
    _gcrc=0; _gc_chk contributor-mode --go-act comment --pr 7 || _gcrc=$?
    _gc_contrib_off
    return "$_gcrc"
  }
  _f_gc_contrib_unver() {   # GIT_SSH set (kit-mode would answer contributor unverified env): the dial is still read; refused dial-typed, --no-push or pushing
    _gc_fx "$1" "DESIGN_GO_ACT=comment" || return 1
    GIT_SSH=/bin/false; export GIT_SSH
    _gcu1=0; _gc_typed_chk dial-typed --no-push || _gcu1=1
    _gcu2=0; _gc_typed_chk dial-typed || _gcu2=1
    unset GIT_SSH
    [ "$_gcu1" = 0 ] && [ "$_gcu2" = 0 ]
  }
  _j323 GC-CONTRIB-DIAL _f_gc_contrib_dial - "contributor definite, origin sets the dial: a typed design GO (--no-push) is refused (dial-typed)"
  _j323 GC-CONTRIB-NODIAL _f_gc_contrib_nodial - "contributor definite, origin carries no dial: the typed design GO records"
  _j323 GC-CONTRIB-COMMENT _f_gc_contrib_comment - "contributor definite: --go-act comment is refused rc 2 (contributor-mode), nothing written"
  _j323 GC-CONTRIB-UNVERIFIED _f_gc_contrib_unver - "GIT_SSH set so kit-mode would answer contributor unverified: a typed design GO under the dial is STILL refused (dial-typed), with --no-push and pushing"

  # --- GC-ENV-GLOBALS: no environment variable steers the note (every new comment-mode global is assigned at entry) ---
  _f_gc_envglobals() {   # the same typed record twice, the second with decoy comment-mode globals exported: byte-identical notes (but recorded-at)
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/gceg "$_riX" --no-push; [ "$LRC" = 0 ] || return 1
    _gcn1="$(git -C "$LF/A" notes --ref="$LR" show "$ASHA" | grep -v '^recorded-at:')"
    PV_REC_GOACT=comment; PV_GC_ACT=comment; PV_GC_PR=7; PV_GC_ID=123456; PV_GC_LOGIN=owner-x; PV_GC_WORDS=injected; PV_GC_NOTE=injected
    export PV_REC_GOACT PV_GC_ACT PV_GC_PR PV_GC_ID PV_GC_LOGIN PV_GC_WORDS PV_GC_NOTE
    _rir "$LF/A" "$ASHA" branch/gceg "$_riX" --no-push; _ri_ran
    unset PV_REC_GOACT PV_GC_ACT PV_GC_PR PV_GC_ID PV_GC_LOGIN PV_GC_WORDS PV_GC_NOTE
    _gcn2="$(git -C "$LF/A" notes --ref="$LR" show "$ASHA" | grep -v '^recorded-at:')"
    [ "$LRC" = 0 ] && [ -n "$_gcn1" ] && [ "$_gcn1" = "$_gcn2" ] && ! printf '%s\n' "$_gcn2" | grep -q '^go-act:'
  }
  _j323 GC-ENV-GLOBALS _f_gc_envglobals - "decoy comment-mode globals exported (PV_REC_GOACT=comment and the PV_GC_* names) leave a typed note byte-identical to one recorded without them, with no go-act line"

  # --- GC-FLAG-*: the I1 flag parse (OQ3: --pr is ^[1-9][0-9]{0,19}$) ---
  _f_gc_flagvalue() {   # only the value comment is accepted
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_chk go-act-value --go-act typed --pr 7 || return 1
    _gc_chk go-act-value --go-act Comment --pr 7 || return 1
    _gc_chk go-act-value --go-act "" --pr 7
  }
  _f_gc_flagpr() {   # --go-act comment needs a --pr of 1-20 digits, no leading zero, no sign
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_chk pr-invalid --go-act comment || return 1
    for _gcp in 0 007 -3 12abc 123456789012345678901; do
      _gc_chk pr-invalid --go-act comment --pr "$_gcp" || return 1
    done
    # the 20-digit bound itself passes the --pr check; this fixture's origin is a local path (no forge URL), so the read stops it at read-failed:api, NOT pr-invalid
    _gc_chk read-failed:api --go-act comment --pr 12345678901234567890
  }
  _f_gc_flagnocomment() {   # --pr without --go-act comment (a typed record)
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_typed_chk pr-without-comment --pr 7
  }
  _f_gc_flaggate() {   # --go-act comment is a design-gate act only
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_chk go-act-gate --go-act comment --pr 7 --gate plan || return 1
    _gc_chk go-act-gate --go-act comment --pr 7 --gate merge
  }
  _f_gc_flaginh() {   # an inherited <P>:<path> basis, and the contributor hash forms (TM-31), are refused for the comment path
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gch="$(printf '%064d' 0)"
    _gc_chk go-act-inherited --go-act comment --pr 7 --basis "$ASHA:$_riX" || return 1
    _gc_chk go-act-inherited --go-act comment --pr 7 --basis "sha256:$_gch design/x-design.md" || return 1
    _gc_chk go-act-inherited --go-act comment --pr 7 --basis "$ASHA:sha256:$_gch design/x-design.md"
  }
  _f_gc_flagneg() {   # the typed spelling's flags are refused alongside --go-act comment (I1): token, token-file, go-by, approved-by
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    printf 'GO x\n' > "$LF/A/gc-tok.txt"
    _gc_chkre 'flag-given:(--)?token' --go-act comment --pr 7 --token "GO x" || return 1
    _gc_chkre 'flag-given:(--)?token-file' --go-act comment --pr 7 --token-file "$LF/A/gc-tok.txt" || return 1
    _gc_chkre 'flag-given:(--)?go-by' --go-act comment --pr 7 --go-by owner-x || return 1
    _gc_chkre 'flag-given:(--)?approved-by' --go-act comment --pr 7 --approved-by owner-x
  }
  _f_gc_readorigin() {   # SWAS-1355 T3a (replaces the T2 stub cell): a local-path origin names no forge, so the read stops at read-failed:api before any call; dial absent (OQ2) or present
    _GC_GHD=""
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gc_chk read-failed:api --go-act comment --pr 7 && _ri_said "not a forge URL" || return 1
    _gc_dial "DESIGN_GO_ACT=comment" || return 1
    _gc_chk read-failed:api --go-act comment --pr 7 && _ri_said "not a forge URL"
  }
  _j323 GC-FLAG-VALUE _f_gc_flagvalue - "--go-act takes only comment: typed, Comment and an empty value are refused rc 2 (go-act-value)"
  _j323 GC-FLAG-PR _f_gc_flagpr - "--go-act comment needs --pr matching ^[1-9][0-9]{0,19}\$: absent, 0, 007, -3, 12abc and 21 digits are refused (pr-invalid); 20 digits passes the check"
  _j323 GC-FLAG-NOCOMMENT _f_gc_flagnocomment - "--pr with no --go-act comment is refused rc 2 (pr-without-comment)"
  _j323 GC-FLAG-GATE _f_gc_flaggate - "--go-act comment with --gate plan or merge is refused rc 2 (go-act-gate)"
  _j323 GC-FLAG-INHERITED _f_gc_flaginh - "--go-act comment with an inherited <P>:<path> basis, a hash-form basis or a <P>:sha256 basis is refused rc 2 (go-act-inherited)"
  _j323 GC-FLAG-NEG _f_gc_flagneg - "--go-act comment with --token, --token-file, --go-by or --approved-by is refused rc 2 (flag-given:<flag>)"
  _j323 GC-READ-ORIGIN _f_gc_readorigin - "a local-path origin names no forge: --go-act comment stops at rc 2 read-failed:api (not a forge URL), dial absent and present, no note, ledgers unmoved"

  # =====================================================================================
  # SWAS-1355 T3a (cells and code in ONE pass, plan errata PE4): the forge read and the binding (design errata E3 blob, E4 repo; PE2 repo/blob/fork-null/head-sha shape).
  # Every cell asserts rc 2, the exact I2 token on the first line, no note on the sha, unmoved ledgers (_gc_chk), and that a forge call WAS made (calls.log non-empty)
  # except GC-NEG-GIVERS-EMPTY, which asserts none was. The forge is the lgh shim with LGH_GC set: it logs every argv to calls.log and answers
  # `api --hostname ...` from canned files via gcrun. The fixture's origin is named https://github.com/acme/widgets.git (an insteadOf rewrites it to the local bare
  # repository for git traffic only), so the read parses owner/repo/host from it. Every call must be `api --hostname github.com repos/acme/widgets/...` (E4).
  # GC-NEG-TOKEN, GC-NEG-TOKENFILE, GC-NEG-GOBY and GC-NEG-ABY are GC-FLAG-NEG above (T2 already asserts each flag-given:<flag> refusal; not duplicated).
  # =====================================================================================
  _gcb_pr() {   # <head.ref> <head repo> <base repo> <head sha> <author> <comment count> [number=7] -> the one-row PR answer (an empty field is a JSON null)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${7:-7}" "$1" "$2" "$3" "$4" "$5" "$6" > "$_GC_D/pr.out"
  }
  _gcb_rows() {   # <n> -> n six-field issue-comment rows (id, login, type, created, updated, body)
    : > "$_GC_D/comments.out"; _gcr=0
    while [ "$_gcr" -lt "$1" ]; do
      _gcr=$((_gcr + 1))
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$_gcr" owner-x User 2026-12-09T00:00:00Z 2026-12-09T00:00:00Z "row $_gcr" >> "$_GC_D/comments.out"
    done
  }
  _gcb_head() {   # <n> -> GCH: the tip of an n-commit branch off ASHA (each commit adds one file; none touches a design file), written into ORIGIN's bare repository only, so A never holds it
    _gb0="${_GCB_BASE:-$ASHA}"   # SWAS-1355 T3b: the head's base commit: ASHA, or _GCB_BASE (the errata and approved-tree cells' approved sha)
    git -C "$LF/A" push -q origin "$_gb0:refs/heads/gcbase" >/dev/null 2>&1 || return 1
    _gbg="$LF/remote.git"; _gbx="$LF/gcb.index"; rm -f "$_gbx"
    GIT_INDEX_FILE="$_gbx" git --git-dir="$_gbg" read-tree "$_gb0" || return 1
    _gbp="$_gb0"; _gbi=0
    while [ "$_gbi" -lt "$1" ]; do
      _gbi=$((_gbi + 1))
      _gbb="$(printf 'gc %s\n' "$_gbi" | git --git-dir="$_gbg" hash-object -w --stdin)" || return 1
      GIT_INDEX_FILE="$_gbx" git --git-dir="$_gbg" update-index --add --cacheinfo "100644,$_gbb,gcf$_gbi.txt" || return 1
      _gbt="$(GIT_INDEX_FILE="$_gbx" git --git-dir="$_gbg" write-tree)" || return 1
      _gbp="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e git --git-dir="$_gbg" commit-tree "$_gbt" -p "$_gbp" -m "gc$_gbi")" || return 1
    done
    GCH="$_gbp"
    git --git-dir="$_gbg" update-ref refs/heads/gcpr "$GCH"
  }
  _gcb_orphan() {   # -> GCH: a parentless commit (the approved sha is not its ancestor), in origin's bare repository only
    _gbg="$LF/remote.git"; _gbe="$(git --git-dir="$_gbg" mktree </dev/null)" || return 1
    GCH="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e git --git-dir="$_gbg" commit-tree "$_gbe" -m orphan)" || return 1
    git --git-dir="$_gbg" update-ref refs/heads/gcorph "$GCH"
  }
  _gcb_wire() {   # <n> -> A's origin named as a forge URL, the n-commit head, the shim dir (_GC_GHD), the canned answers (_GC_D) and the default valid PR (head ref gck) with one comment row
    _GCB_BASE=""
    git -C "$LF/A" config url."$LF/remote.git".insteadOf https://github.com/acme/widgets.git || return 1
    git -C "$LF/A" remote set-url origin https://github.com/acme/widgets.git || return 1
    _gcb_head "$1" || return 1
    _GC_D="$LF/gcd"; mkdir -p "$_GC_D"; : > "$_GC_D/calls.log"
    cat > "$_GC_D/gcrun" <<'GCEOF'
d=$(dirname "$0")
r=""
for a in "$@"; do case "$a" in repos/*) r="$a" ;; esac; done
case "$r" in
  */reviews) k=reviews ;;
  */reviews/*/comments) k=rvc ;;
  */issues/*/comments) k=comments ;;
  */pulls/*) k=pr ;;
  *) exit 1 ;;
esac
if [ "$k" = rvc ]; then   # SWAS-1355 T3b: one review's line comments: its count, from rvc-<id>.out (0 when absent); rvc-<id>.mode = fail refuses the read
  i="${r%/comments}"; i="${i##*/}"
  if [ "$(cat "$d/rvc-$i.mode" 2>/dev/null)" = fail ]; then exit 1; fi
  if [ -f "$d/rvc-$i.out" ]; then cat "$d/rvc-$i.out"; else echo 0; fi
  exit 0
fi
if [ -f "$d/$k.mode" ]; then
  case "$(cat "$d/$k.mode")" in
    fail) exit 1 ;;
    nonjson) echo '<html>not json</html>'; exit 0 ;;
  esac
fi
cat "$d/$k.out"
GCEOF
    _GC_GHD="$( LGH_GC="$_GC_D"; export LGH_GC; lgh "$ASHA" owner-x )" || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 1; _gcb_rows 1
    : > "$_GC_D/reviews.out"   # SWAS-1355 T3b: no review by default (the reviews read is made once a GO comment is picked)
  }
  _gcb_fx() { _GCB_BASE=""; _gc_fx "$1" "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=owner-x" && _gcb_wire "$2"; }   # <name> <n commits in the head>
  # _gcb_calls: the forge calls the comment path made = calls.log less the SWAS-903 trust probe. On macOS, kit_gh_tls_pin runs `gh api rate_limit --jq .rate.limit` once at record's
  # dispatch (a credential check, no repository read); the shim logs it like any gh call, so the raw log is never empty and never all-explicit there. CI (Linux) logs no probe line.
  _gcb_calls() { grep -vxF 'api rate_limit --jq .rate.limit' "$_GC_D/calls.log" || true; }
  _gcb_explicit() { [ -n "$(_gcb_calls)" ] && ! _gcb_calls | grep -qv '^api --hostname github.com repos/acme/widgets/'; }
  _gcb_chk() { _gc_chk "$1" --go-act comment --pr 7 && [ -n "$(_gcb_calls)" ]; }   # <token>: refused with it, after at least one forge call
  _gcb_stub() {   # every binding and read held: the comment match finds no GO line in the default canned rows and refuses comment-none, and every forge call named host and repo explicitly
    _gc_chk comment-none --go-act comment --pr 7 && _gcb_explicit
  }

  # --- GC-BIND-*: the PR is the one the approved design belongs to (ref, fork, repo, ancestry, blob, head-sha shape) ---
  _f_gc_bind_ref() { _gcb_fx "$1" 1 || return 1; _gcb_pr other acme/widgets acme/widgets "$GCH" agent-x 1; _gcb_chk pr-binding:ref; }
  _f_gc_bind_fork() { _gcb_fx "$1" 1 || return 1; _gcb_pr gck evil/widgets acme/widgets "$GCH" agent-x 1; _gcb_chk pr-binding:fork; }
  _f_gc_bind_forknull() { _gcb_fx "$1" 1 || return 1; _gcb_pr gck "" acme/widgets "$GCH" agent-x 1; _gcb_chk pr-binding:fork; }
  _f_gc_bind_repo() {   # a base repository that is not origin's; then GH_REPO/GH_HOST naming another target choose nothing (E4); then a case-folded match passes
    _gcb_fx "$1" 1 || return 1
    _gcb_pr gck other/repo other/repo "$GCH" agent-x 1; _gcb_chk pr-binding:repo || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 1
    GH_REPO=evil/other; GH_HOST=evil.example; export GH_REPO GH_HOST
    _gcb_stub; _gbr=$?
    unset GH_REPO GH_HOST
    [ "$_gbr" = 0 ] || return 1
    _gcb_pr gck ACME/Widgets ACME/WIDGETS "$GCH" agent-x 1; _gcb_stub
  }
  _f_gc_bind_ancestry() { _gcb_fx "$1" 1 || return 1; _gcb_orphan || return 1; _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 1; _gcb_chk pr-binding:ancestry; }
  _f_gc_bind_blob() {   # the head carries another version of the basis file than the approved sha does (BSHA touches x-design.md, descends from ASHA)
    _gcb_fx "$1" 1 || return 1
    git -C "$LF/B" push -q "$LF/remote.git" "$BSHA:refs/heads/gcblob" >/dev/null 2>&1 || return 1
    _gcb_pr gck acme/widgets acme/widgets "$BSHA" agent-x 1; _gcb_chk pr-binding:blob
  }
  _f_gc_bind_shape() {   # a head sha that is not 40 lowercase hex is refused read-failed:pr BEFORE any git call; the option-shaped one never runs (the canary stays absent)
    _gcb_fx "$1" 1 || return 1
    rm -f "$LF/pwned"
    for _gcbv in "--upload-pack=touch $LF/pwned" "$(printf '%039d' 0 | tr 0 a)" "$(printf '%041d' 0 | tr 0 a)" "$(printf '%s' "$GCH" | tr a-f A-F)" "-x" "HEAD"; do
      _gcb_pr gck acme/widgets acme/widgets "$_gcbv" agent-x 1
      _gcb_chk read-failed:pr || return 1
    done
    [ ! -e "$LF/pwned" ]
  }
  _f_gc_bind_long() {   # a 30-commit head, absent from A: fetched by sha, ancestry holds; the read reaches the comment match (comment-none); the head object is then present
    _gcb_fx "$1" 30 || return 1
    git -C "$LF/A" cat-file -e "${GCH}^{commit}" 2>/dev/null && return 1
    _gcb_stub || return 1
    grep -q ' repos/acme/widgets/pulls/7 ' "$_GC_D/calls.log" && grep -q ' repos/acme/widgets/issues/7/comments ' "$_GC_D/calls.log" \
      && git -C "$LF/A" cat-file -e "${GCH}^{commit}" 2>/dev/null
  }
  _f_gc_fetch_nofh() {   # the head fetch never writes FETCH_HEAD: its bytes (or absence) are the same before and after the record, yet the head object is fetched
    _gcb_fx "$1" 3 || return 1
    _gfh="$(git -C "$LF/A" rev-parse --absolute-git-dir)/FETCH_HEAD"
    git -C "$LF/A" cat-file -e "${GCH}^{commit}" 2>/dev/null && return 1
    _gf0="$(cat "$_gfh" 2>/dev/null; echo x)"
    _gcb_stub || return 1
    _gf1="$(cat "$_gfh" 2>/dev/null; echo x)"
    git -C "$LF/A" cat-file -e "${GCH}^{commit}" 2>/dev/null && [ "$_gf0" = "$_gf1" ]
  }
  _j323 GC-BIND-REF _f_gc_bind_ref - "the PR's head branch is not the --scope branch: refused rc 2 (pr-binding:ref), no note"
  _j323 GC-BIND-REF-MUT-REFOFF _f_gc_bind_ref '/MUT-GC-REFCHK$/s/if \[ /if false \&\& [ /' "without the head-ref compare a PR from another branch passes the binding and the cell reds"
  _f_gc_bind_scope() {   # F-C: a --scope that is not branch/<name> cannot be bound to the PR's head ref: refused pr-binding:ref before any forge call
    _gcb_fx "$1" 1 || return 1
    for _gbs in PR-9 gck branch/; do
      _ri_pre "$LF/A"; _gcc "$LF/A" "$ASHA" "$_gbs" "$_riX" --go-act comment --pr 7; _ri_ran
      _ri_neg0 "$LF/A" "design GO refused (pr-binding:ref)" && _ri_nonote "$LF/A" "$ASHA" && [ -z "$(_gcb_calls)" ] || return 1
    done
  }
  _j323 GC-BIND-SCOPE _f_gc_bind_scope - "--go-act comment with a --scope that is not branch/<name> (PR-9, a bare name, an empty branch/) is refused rc 2 (pr-binding:ref) before any forge call, no note"
  _j323 GC-BIND-FORK _f_gc_bind_fork - "the PR's head repository is another repository: refused rc 2 (pr-binding:fork), no note"
  _j323 GC-BIND-FORK-NULL _f_gc_bind_forknull - "the PR's head repository is null (a deleted fork): refused rc 2 (pr-binding:fork), no note"
  _j323 GC-BIND-REPO _f_gc_bind_repo - "the PR's base repository is not origin's: refused rc 2 (pr-binding:repo); GH_REPO and GH_HOST choose no target (every call is explicit); a case-folded match passes"
  _j323 GC-BIND-ANCESTRY _f_gc_bind_ancestry - "the approved sha is not an ancestor of the PR's head: refused rc 2 (pr-binding:ancestry), no note"
  _j323 GC-BIND-BLOB _f_gc_bind_blob - "the basis file differs at the PR's head from the approved sha: refused rc 2 (pr-binding:blob), no note"
  _j323 GC-BIND-HEADSHA-SHAPE _f_gc_bind_shape - "a head sha that is option-shaped, 39 or 41 hex, uppercase, dashed or a name is refused rc 2 (read-failed:pr) before any git call; the canary file is never made"
  _j323 GC-BIND-LONG _f_gc_bind_long - "a 30-commit head absent from A is fetched by sha, ancestry holds, and the read reaches the comment match (comment-none) with only explicit forge calls"
  _j323 GC-FETCH-NOFH _f_gc_fetch_nofh - "fetching the head leaves FETCH_HEAD's bytes unchanged (no-write-fetch-head) and the head object present"

  # --- GC-READ-*: a read that fails, is partial, is not JSON, or has no author is refused with its own token; nothing falls back ---
  _f_gc_read_api() {
    _gcb_fx "$1" 1 || return 1
    printf 'fail\n' > "$_GC_D/pr.mode"; _gcb_chk read-failed:api || return 1
    rm -f "$_GC_D/pr.mode"; printf 'fail\n' > "$_GC_D/comments.mode"; _gcb_chk read-failed:api
  }
  _f_gc_read_partial() {   # the PR says 3 comments, the paginated read held 2 (and 0)
    _gcb_fx "$1" 1 || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 3; _gcb_rows 2; _gcb_chk read-failed:partial || return 1
    _gcb_rows 0; _gcb_chk read-failed:partial
  }
  _f_gc_read_count() {   # the boundary: 100 comments with 99 rows is partial; with 100 or 101 rows it reaches the stub
    _gcb_fx "$1" 1 || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 100
    _gcb_rows 99; _gcb_chk read-failed:partial || return 1
    _gcb_rows 100; _gcb_stub || return 1
    _gcb_rows 101; _gcb_stub
  }
  _f_gc_read_nonjson() {   # an html answer, a row of the wrong field count, and a PR with no comment count
    _gcb_fx "$1" 1 || return 1
    printf 'nonjson\n' > "$_GC_D/pr.mode"; _gcb_chk read-failed:nonjson || return 1
    rm -f "$_GC_D/pr.mode"; printf 'nonjson\n' > "$_GC_D/comments.mode"; _gcb_chk read-failed:nonjson || return 1
    rm -f "$_GC_D/comments.mode"; printf 'a\tb\n' > "$_GC_D/comments.out"; _gcb_chk read-failed:nonjson || return 1
    _gcb_rows 1; printf 'x\n' > "$_GC_D/pr.out"; _gcb_chk read-failed:nonjson || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x ""; _gcb_chk read-failed:nonjson
  }
  _f_gc_read_author() {   # an empty, spaced, [bot]-suffixed or 40-character login is no forge login
    _gcb_fx "$1" 1 || return 1
    for _gcba in "" "bad user" "x[bot]" "$(printf '%040d' 0 | tr 0 a)"; do
      _gcb_pr gck acme/widgets acme/widgets "$GCH" "$_gcba" 1
      _gcb_chk read-failed:author || return 1
    done
  }
  _f_gc_read_pr() {   # the forge answers an empty head sha, or the answer is for another PR number
    _gcb_fx "$1" 1 || return 1
    _gcb_pr gck acme/widgets acme/widgets "" agent-x 1; _gcb_chk read-failed:pr || return 1
    _gcb_pr gck acme/widgets acme/widgets "$GCH" agent-x 1 8; _gcb_chk read-failed:pr
  }
  _f_gc_read_fetch() {   # a well-formed head sha that origin does not hold
    _gcb_fx "$1" 1 || return 1
    _gcb_pr gck acme/widgets acme/widgets "$(printf '%040d' 0 | tr 0 a)" agent-x 1; _gcb_chk read-failed:fetch
  }
  _j323 GC-READ-API _f_gc_read_api - "the forge read of the PR, then of the comments, fails: refused rc 2 (read-failed:api), no fallback, no note"
  _j323 GC-READ-API-MUT-FALLOPEN _f_gc_read_api '/MUT-GC-FALLOPEN$/s/_pv_gc_refuse read-failed:api "[^"]*"; return 2/:/' "a failed forge read that is not refused falls through to another token (or none), and the cell reds"
  _j323 GC-READ-PARTIAL _f_gc_read_partial - "fewer comment rows than the PR's comment count: refused rc 2 (read-failed:partial), no note"
  _j323 GC-READ-COUNT _f_gc_read_count - "the comment-count boundary: 99 rows of 100 is partial, 100 and 101 rows pass the read"
  _j323 GC-READ-COUNT-MUT-COUNT _f_gc_read_count '/MUT-GC-COUNT$/s/if \[ /if false \&\& [ /' "without the row-count check a truncated read passes and the boundary cell reds"
  _j323 GC-READ-NONJSON _f_gc_read_nonjson - "an html answer (PR or comments), a wrong-field-count row, a one-field PR row, and a PR with no comment count are refused rc 2 (read-failed:nonjson)"
  _j323 GC-READ-AUTHOR _f_gc_read_author - "an empty, spaced, [bot] or over-39-character PR author is refused rc 2 (read-failed:author)"
  _j323 GC-READ-PR _f_gc_read_pr - "an empty head sha or an answer for another PR number is refused rc 2 (read-failed:pr)"
  _j323 GC-READ-FETCH _f_gc_read_fetch - "a well-formed head sha origin does not hold is refused rc 2 (read-failed:fetch), no note"
  _j323 GC-BIND-FORK-NULL-MUT-FORKNULL _f_gc_bind_forknull '/MUT-GC-FORKNULL$/s/if \[ -z/if false \&\& [ -z/' "without the null check a deleted fork's head passes the binding and the cell reds"
  _j323 GC-BIND-REPO-MUT-REPO _f_gc_bind_repo '/MUT-GC-REPO$/s/if \[ /if false \&\& [ /' "without the base-repo compare another repository's PR passes the binding and the cell reds"
  _j323 GC-BIND-BLOB-MUT-BLOB _f_gc_bind_blob '/MUT-GC-BLOB$/s/if \[ -z "\$_ph_ba" \] || /if false \&\& /' "without the blob compare a head that changed the design passes the binding and the cell reds"
  _j323 GC-BIND-HEADSHA-SHAPE-MUT-SHAPE _f_gc_bind_shape '/MUT-GC-SHAPE$/s/if ! _pv_gc_hex40/if false \&\& _pv_gc_hex40/' "without the shape check a malformed head sha reaches git (or the next token) and the cell reds"
  _j323 GC-FETCH-NOFH-MUT-NOFH _f_gc_fetch_nofh '/MUT-GC-NOFH$/s/pv_fetch_commit record "\$PV_GC_HEAD" "[^"]*"/git -C "$ROOT" fetch -q origin "$PV_GC_HEAD"/' "a head fetch that writes FETCH_HEAD (a plain git fetch in place of pv_fetch_commit) changes its bytes and the cell reds"

  # --- GC-NEG-GIVERS-EMPTY: no usable GO_GIVERS on origin's default branch means no comment can be a GO: refused before any forge call ---
  _f_gc_neg_givers() {
    _gc_fx "$1" "MERGE_RELATIONSHIP=team" || return 1
    _gcb_wire 1 || return 1
    for _gcbd in "MERGE_RELATIONSHIP=team" "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=" "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=bad*login" "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=owner-x bad*login"; do
      _gc_dial "$_gcbd" || return 1
      _gc_chk givers-empty --go-act comment --pr 7 || return 1
      [ -z "$(_gcb_calls)" ] || return 1
    done
    _gc_dial "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=owner-x" || return 1
    # F-J: git keeps the FIRST of two same-length insteadOf rewrites, so the working one is unset before the dead one is set; origin is then really unreadable.
    git -C "$LF/A" config --unset url."$LF/remote.git".insteadOf || return 1
    git -C "$LF/A" config url."$LF/nowhere.git".insteadOf https://github.com/acme/widgets.git || return 1   # origin unreadable: the list cannot be read
    _gc_chk givers-empty --go-act comment --pr 7 && [ -z "$(_gcb_calls)" ]
  }
  _j323 GC-NEG-GIVERS-EMPTY _f_gc_neg_givers - "GO_GIVERS absent, empty, with an invalid entry, or unreadable (origin down) is refused rc 2 (givers-empty) before any forge call, no note"

  # =====================================================================================
  # SWAS-1355 T3b (cells and code in ONE pass, plan errata PE4): the GO comment, the holds, the note, the words (I4, I5; design errata E2 reviews and E6 the line terminator;
  # threat model GC-GIVERS-SOURCE, GC-HOLD-REVIEW, GC-HOLD-OTHERSHA, GC-CRLF, GC-ERRATA's comment leg, GC-INJECT's extension). The forge is the T3a shim: comments.out holds
  # @tsv-ESCAPED rows (id, login, type, created_at, updated_at, body: \n \t \r \\ are two-character escapes), reviews.out seven-field rows (state, commit, login, type, id,
  # submitted_at, body length), rvc-<id>.out one review's line-comment count (0 when absent). A refusal cell asserts rc 2, the exact I2 token on the first line, no note,
  # unmoved ledgers (_gc_chk) and that a forge call WAS made; a record cell asserts rc 0, published, and the note's exact lines.
  # =====================================================================================
  _gcl_T0=2026-12-09T10:00:00Z; _gcl_T1=2026-12-09T10:01:00Z; _gcl_T2=2026-12-09T10:02:00Z
  _gcl_sha=""; _gcl_basis=""; _gcl_ref=gck; _gcl_author=agent-x; _gcl_n=0; _GCB_BASE=""
  _gcl_begin() { : > "$_GC_D/comments.out"; : > "$_GC_D/reviews.out"; _gcl_n=0; _gcl_ref=gck; _gcl_author=agent-x; _gcl_sha=""; _gcl_basis=""; }   # a fresh canned PR: no comment, no review
  _gcl_add() {   # <id> <login> <type> <created_at> <updated_at> <escaped body> -> one comment row
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" >> "$_GC_D/comments.out"; _gcl_n=$((_gcl_n + 1))
  }
  _gcl_go() {   # <id> <login> [time] [escaped text after the sha] -> one valid, unedited GO row for the approved sha
    _gcl_add "$1" "$2" User "${3:-$_gcl_T0}" "${3:-$_gcl_T0}" "GO design ${_gcl_sha:-$ASHA}${4:-}"
  }
  _gcl_rv() {   # <state> <login> <id> <submitted_at> <body length> -> one review row
    printf '%s\t%s\t%s\tUser\t%s\t%s\t%s\n' "$1" "$GCH" "$2" "$3" "$4" "$5" >> "$_GC_D/reviews.out"
  }
  _gcl_end() { _gcb_pr "$_gcl_ref" acme/widgets acme/widgets "$GCH" "$_gcl_author" "$_gcl_n"; }   # the PR's comment count is the rows written, so the read is whole
  _gcl_chk() { _gcl_end; _gcb_chk "$1"; }   # <token>: refused with it (rc 2, first line, no note, ledgers unmoved), after at least one forge call
  _gcl_ok() {   # the comment record on the approved sha: rc 0, published, the note on origin
    _gcl_end; _ri_pre "$LF/A"
    _gcc "$LF/A" "${_gcl_sha:-$ASHA}" "branch/$_gcl_ref" "${_gcl_basis:-$_riX}" --go-act comment --pr 7; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "${_gcl_sha:-$ASHA}"
  }
  _gcl_note() { git -C "$LF/A" notes --ref="$LR" show "${_gcl_sha:-$ASHA}"; }
  _gcl_has() { _gcl_note | grep -qxF -e "$1"; }   # <exact note line>
  _gcl_sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

  # --- GC-LIVE: the whole comment-mode note (I4) ---
  _f_gc_live() {   # a valid GO comment by a GO_GIVERS login (not the author, a User, unedited, unheld) records the 13 lines plus go-act and go-pr
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 90 acme-dev User "$_gcl_T0" "$_gcl_T0" "looks fine to me"; _gcl_go 101 owner-x "$_gcl_T1"
    _gcl_ok || return 1
    _gln="$(_gcl_note)"
    for _gll in "approved-by: owner-x [authenticated: github-comment]" "go-by: owner-x [authenticated: github-comment]" 'approval-token: "forge-comment:101"' \
        "gate: design" "scope: branch/gck" "basis: $_riX" "go-act: comment" "go-pr: 7"; do
      printf '%s\n' "$_gln" | grep -qxF -e "$_gll" || return 1
    done
    # the shape ceremony-binding.sh must accept (T4's CB-LABEL-COMMENT): both labels the fixed literal, go-by = approved-by, go-act: comment, token forge-comment:<digits>
    [ "$(printf '%s\n' "$_gln" | sed -n 13p | cut -c1-13)" = "recorded-at: " ] && [ "$(printf '%s\n' "$_gln" | sed -n 14p)" = "go-act: comment" ] \
      && [ "$(printf '%s\n' "$_gln" | sed -n 15p)" = "go-pr: 7" ] && [ "$(printf '%s\n' "$_gln" | wc -l | tr -d ' ')" = 15 ] || return 1
    ! printf '%s\n' "$_gln" | grep -q '^go-words' || return 1
    # non-vacuity: the PR, the comments and the reviews were all read, every call explicit
    grep -q ' repos/acme/widgets/pulls/7/reviews ' "$_GC_D/calls.log" && grep -q ' repos/acme/widgets/issues/7/comments ' "$_GC_D/calls.log" && _gcb_explicit
  }
  _j323 GC-LIVE _f_gc_live - "a GO design <sha> comment by a GO_GIVERS login records rc 0: approved-by and go-by '<login> [authenticated: github-comment]', approval-token forge-comment:<id>, go-act: comment, go-pr: 7 after recorded-at, no go-words; the PR, comments and reviews were read through explicit calls"

  # --- GC-PREFIX*: only the full approved sha is a GO line ---
  _f_gc_prefix() {   # a 7-hex prefix, 39 or 41 hex, upper case, glued text, a lower-cased verb and a doubled space are no GO line
    _gcb_fx "$1" 1 || return 1
    _gp7="$(printf '%s' "$ASHA" | cut -c1-7)"
    for _gpb in "GO design $_gp7" "GO design $(printf '%s' "$ASHA" | cut -c1-39)" "GO design ${ASHA}a" "GO design $(printf '%s' "$ASHA" | tr a-f A-F)" "GO design ${ASHA}x" "go design $ASHA" "GO  design $ASHA"; do
      _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "$_gpb"; _gcl_chk comment-none || return 1
    done
  }
  _f_gc_prefixcollide() {   # the owner's 7-hex prefix completed to ANOTHER full sha (a stand-in for a ground-out collision) is not this commit's GO
    _gcb_fx "$1" 1 || return 1
    _gp7="$(printf '%s' "$ASHA" | cut -c1-7)"
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $_gp7$(printf '%033d' 0)"; _gcl_chk comment-none
  }
  _j323 GC-PREFIX _f_gc_prefix - "a 7-hex prefix, 39 or 41 hex, upper case, glued text, a lower-cased verb and a doubled space are refused rc 2 (comment-none)"
  _j323 GC-PREFIX-COLLIDE _f_gc_prefixcollide - "the owner's 7-hex prefix completed to another full sha is refused rc 2 (comment-none): the full sha is compared"

  # --- GC-EDIT: an edited comment is never a GO ---
  _f_gc_edit() {
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T1" "GO design $ASHA"; _gcl_chk comment-edited || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T1" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-edited || return 1
    _gcl_begin; _gcl_add 101 owner-x User "" "" "GO design $ASHA"; _gcl_chk comment-edited || return 1
    # the refusal is the PICKED comment's: a fresh unedited GO line after an edited one is the GO (the edited one is provably earlier)
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T1" "GO design $ASHA"; _gcl_go 102 owner-x "$_gcl_T2"
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:102"'
  }
  _j323 GC-EDIT _f_gc_edit - "updated_at differing from created_at (either way), or no created_at, is refused rc 2 (comment-edited); a fresh unedited GO line after an edited one records"
  _j323 GCM-EDIT-SKIP _f_gc_edit '/MUT-GC-EDIT$/s/if \[ /if false \&\& [ /' "without the edit refusal an edited owner comment is a GO and the cell reds"

  # --- GC-HOLD-*: a later comment by a GO_GIVERS login holds the GO (the _fr_later_ids order) ---
  _gcl_hold1() {   # <name> <later comment body> -> the GO, then that comment by the owner: held
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_add 102 owner-x User "$_gcl_T1" "$_gcl_T1" "$2"
    _gcl_chk comment-held
  }
  _f_gc_hold_prose() { _gcl_hold1 "$1" "wait, the security pass is not in yet"; }
  _f_gc_hold_typo() { _gcl_hold1 "$1" "GO desgin $ASHA"; }
  _f_gc_hold_nogo() { _gcl_hold1 "$1" "NO-GO design $ASHA"; }
  _f_gc_hold_repeat() {   # a byte-identical repeat of the GO line holds nothing, even in the same second (a tie): the later row is the GO
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_go 102 owner-x "$_gcl_T0"
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:102"'
  }
  _f_gc_hold_rego() {   # GO, a hold, then a fresh GO: the fresh one is again a GO
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_add 102 owner-x User "$_gcl_T1" "$_gcl_T1" "wait"; _gcl_chk comment-held || return 1
    _gcl_go 103 owner-x "$_gcl_T2"
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:103"'
  }
  _f_gc_hold_tie() {   # a hold listed before the GO in the SAME second is not provably earlier: it holds
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 100 owner-x User "$_gcl_T0" "$_gcl_T0" "hold on a second"; _gcl_go 101 owner-x "$_gcl_T0"
    _gcl_chk comment-held
  }
  _f_gc_hold_badts() {   # a hold with a malformed stamp is not provably earlier: it holds
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 100 owner-x User yesterday yesterday "hold on"; _gcl_go 101 owner-x "$_gcl_T0"
    _gcl_chk comment-held
  }
  _f_gc_hold_nongiver() {   # a later comment by a login NOT on GO_GIVERS holds nothing (R10)
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_add 102 acme-dev User "$_gcl_T1" "$_gcl_T1" "wait, not yet"
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:101"'
  }
  _f_gc_hold_othersha() {   # a later GO line for ANOTHER sha holds this GO; an EARLIER one for another sha does not
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_add 102 owner-x User "$_gcl_T1" "$_gcl_T1" "GO design $BSHA"; _gcl_chk comment-held || return 1
    _gcl_begin; _gcl_add 99 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $BSHA"; _gcl_go 101 owner-x "$_gcl_T1"
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:101"'
  }
  _j323 GC-HOLD-PROSE _f_gc_hold_prose - "a later plain-prose comment by the owner holds the GO: refused rc 2 (comment-held)"
  _j323 GC-HOLD-TYPO _f_gc_hold_typo - "a later typo'd GO line (GO desgin) holds the GO: refused rc 2 (comment-held)"
  _j323 GC-HOLD-NOGO _f_gc_hold_nogo - "a later NO-GO line holds the GO: refused rc 2 (comment-held)"
  _j323 GC-HOLD-REPEAT _f_gc_hold_repeat - "a byte-identical repeat of the GO line, even in the same second, holds nothing: records, the later row is the GO"
  _j323 GC-HOLD-REGO _f_gc_hold_rego - "GO, hold, fresh GO: held after the hold, recorded after the fresh GO (forge-comment:103)"
  _j323 GC-HOLD-TIE _f_gc_hold_tie - "a hold in the same second as the GO is not provably earlier: refused rc 2 (comment-held)"
  _j323 GC-HOLD-BADTS _f_gc_hold_badts - "a hold with a malformed created_at is not provably earlier: refused rc 2 (comment-held)"
  _j323 GC-HOLD-NONGIVER _f_gc_hold_nongiver - "a later comment by a login not on GO_GIVERS holds nothing: records"
  _j323 GC-HOLD-OTHERSHA _f_gc_hold_othersha - "a later GO line for another sha holds (comment-held); an earlier one for another sha does not (records)"
  _j323 GCM-LATER _f_gc_hold_prose '/MUT-GC-LATER$/s/in \$_hd_late;/in;/' "without the later-comment scan a hold is ignored and the GO records, so the cell reds"
  _j323 GCM-LATER-OTHERSHA _f_gc_hold_othersha '/MUT-GC-LATER$/s/in \$_hd_late;/in;/' "without the later-comment scan a later GO line for another sha is ignored and the cell reds"

  # --- GC-HOLD-REVIEW: E2, a later review by a GO_GIVERS login holds on CHANGES_REQUESTED, words or line comments ---
  _f_gc_hold_review() {
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T1"
    _gcl_rv CHANGES_REQUESTED owner-x 501 "$_gcl_T2" 0; _gcl_chk comment-held || return 1
    : > "$_GC_D/reviews.out"; _gcl_rv COMMENTED owner-x 502 "$_gcl_T2" 14; _gcl_chk comment-held || return 1
    : > "$_GC_D/reviews.out"; _gcl_rv COMMENTED owner-x 503 "$_gcl_T2" 0; printf '2\n' > "$_GC_D/rvc-503.out"; _gcl_chk comment-held || return 1
    rm -f "$_GC_D/rvc-503.out"
    : > "$_GC_D/reviews.out"; _gcl_rv CHANGES_REQUESTED owner-x 504 "$_gcl_T1" 0; _gcl_chk comment-held || return 1
    : > "$_GC_D/reviews.out"; _gcl_rv CHANGES_REQUESTED owner-x 505 yesterday 0; _gcl_chk comment-held
  }
  _f_gc_review_pass() {   # an earlier review, a non-giver's review and an empty later review (APPROVED, COMMENTED) hold nothing; only the later giver reviews cost a line-comment read
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T1"
    _gcl_rv CHANGES_REQUESTED owner-x 511 "$_gcl_T0" 12; _gcl_rv CHANGES_REQUESTED acme-dev 512 "$_gcl_T2" 12
    _gcl_rv COMMENTED owner-x 513 "$_gcl_T2" 0; _gcl_rv APPROVED owner-x 514 "$_gcl_T2" 0
    _gcl_ok && _gcl_has 'approval-token: "forge-comment:101"' || return 1
    grep -q ' repos/acme/widgets/pulls/7/reviews/513/comments ' "$_GC_D/calls.log" && grep -q ' repos/acme/widgets/pulls/7/reviews/514/comments ' "$_GC_D/calls.log" \
      && ! grep -q ' reviews/511/comments ' "$_GC_D/calls.log" && ! grep -q ' reviews/512/comments ' "$_GC_D/calls.log" && _gcb_explicit
  }
  _f_gc_read_reviews() {   # a failed, non-JSON or malformed reviews read, and a failed or non-numeric line-comment read, refuse read-failed:reviews
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T1"
    printf 'fail\n' > "$_GC_D/reviews.mode"; _gcl_chk read-failed:reviews || return 1
    printf 'nonjson\n' > "$_GC_D/reviews.mode"; _gcl_chk read-failed:reviews || return 1
    rm -f "$_GC_D/reviews.mode"; printf 'a\tb\n' > "$_GC_D/reviews.out"; _gcl_chk read-failed:reviews || return 1
    : > "$_GC_D/reviews.out"; _gcl_rv COMMENTED owner-x 521 "$_gcl_T2" 0
    printf 'fail\n' > "$_GC_D/rvc-521.mode"; _gcl_chk read-failed:reviews || return 1
    rm -f "$_GC_D/rvc-521.mode"; printf 'x\n' > "$_GC_D/rvc-521.out"; _gcl_chk read-failed:reviews
  }
  _j323 GC-HOLD-REVIEW _f_gc_hold_review - "a later (or same-second, or badly stamped) review by the owner that requests changes, carries words, or carries line comments holds the GO: refused rc 2 (comment-held)"
  _j323 GCM-REVHOLD _f_gc_hold_review '/MUT-GC-REVHOLD$/s/in \$_rv_late;/in;/' "without the reviews scan a review hold is ignored and the GO records, so the cell reds"
  _j323 GC-HOLD-REVIEW-PASS _f_gc_review_pass - "an earlier review, a non-giver's review and an empty later review hold nothing: records; only the later giver reviews are read for line comments"
  _j323 GC-READ-REVIEWS _f_gc_read_reviews - "a failed, non-JSON or malformed reviews read, and a failed or non-numeric line-comment read, are refused rc 2 (read-failed:reviews)"

  # --- GC-LOGIN-*: the login is charset-anchored, case-folded, and the note carries the GO_GIVERS entry's bytes ---
  _f_gc_logincharset() {
    _gcb_fx "$1" 1 || return 1
    for _glc in "owner-x " " owner-x" "owner x" "owner_x" "owner-x[bot]" 'owner-x\r' 'owner-x\n' "owner-x$(printf '\033')" "$(printf '%040d' 0 | tr 0 a)"; do
      _gcl_begin; _gcl_add 101 "$_glc" User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-none || return 1
    done
  }
  _f_gc_logincase() {   # GO_GIVERS lists SeaBrad72; the forge says seabrad72 (then SEABRAD72): the note writes the entry's bytes, SeaBrad72
    _gc_fx "$1" "MERGE_RELATIONSHIP=team${_gcNL}GO_GIVERS=SeaBrad72 owner-x" && _gcb_wire 1 || return 1
    _gcl_begin; _gcl_go 101 seabrad72 "$_gcl_T0"
    _gcl_ok && _gcl_has "approved-by: SeaBrad72 [authenticated: github-comment]" && _gcl_has "go-by: SeaBrad72 [authenticated: github-comment]" || return 1
    _gcl_begin; _gcl_go 102 SEABRAD72 "$_gcl_T0"
    _gcl_ok && _gcl_has "approved-by: SeaBrad72 [authenticated: github-comment]" && _gcl_has 'approval-token: "forge-comment:102"'
  }
  _j323 GC-LOGIN-CHARSET _f_gc_logincharset - "a login with a trailing or leading space, an inner space, an underscore, [bot], an escaped CR or newline, an ESC byte, or 40 characters is never a GO-giver: refused rc 2 (comment-none)"
  _j323 GC-LOGIN-CASE _f_gc_logincase - "the forge's seabrad72 and SEABRAD72 match the GO_GIVERS entry SeaBrad72 case-folded; the note writes the entry's bytes (SeaBrad72), never the forge's"

  # --- GC-NEG-*: who is not a GO-giver ---
  _f_gc_neg_unlisted() {
    _gcb_fx "$1" 1 || return 1
    for _gnu in acme-dev owner owner-xy agent-x; do
      _gcl_begin; _gcl_go 101 "$_gnu" "$_gcl_T0"; _gcl_chk comment-none || return 1
    done
  }
  _f_gc_neg_author() {   # the PR's author is on GO_GIVERS and posts the GO: refused, in any case
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_author=owner-x; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_chk comment-author || return 1
    _gcl_begin; _gcl_author=OWNER-X; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_chk comment-author
  }
  _f_gc_neg_bot() {
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 101 owner-x Bot "$_gcl_T0" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-bot
  }
  _f_gc_neg_id() {   # an id that is not 1-20 digits (letters, empty, 21 digits) is no id
    _gcb_fx "$1" 1 || return 1
    for _gni in 12ab "" 123456789012345678901 -5; do
      _gcl_begin; _gcl_add "$_gni" owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-id || return 1
    done
  }
  _j323 GC-NEG-UNLISTED _f_gc_neg_unlisted - "a GO line by a login not on GO_GIVERS (another login, a prefix of the listed one, an extension of it, the PR author) is refused rc 2 (comment-none)"
  _j323 GC-NEG-AUTHOR _f_gc_neg_author - "a GO line by the PR's author, who is on GO_GIVERS, is refused rc 2 (comment-author), in either case"
  _j323 GCM-AUTHOR _f_gc_neg_author '/MUT-GC-AUTHOR$/s/if \[ /if false \&\& [ /' "without the author refusal the author's own GO records and the cell reds"
  _j323 GC-NEG-BOT _f_gc_neg_bot - "a GO line by a user.type Bot is refused rc 2 (comment-bot)"
  _j323 GCM-BOT _f_gc_neg_bot '/MUT-GC-BOT$/s/if \[ /if false \&\& [ /' "without the Bot refusal a Bot's GO records and the cell reds"
  _j323 GC-NEG-ID _f_gc_neg_id - "a GO comment whose id is letters, empty, 21 digits or signed is refused rc 2 (comment-id)"

  # --- GC-WORDS: the words are kept, made safe and capped as land makes a held review's, and never hold ---
  _f_gc_words() {
    _gcb_fx "$1" 1 || return 1
    _gwb="GO design $ASHA looks good, ship it\\nsecond \"quoted\" line\\\\ with backslash"
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "$_gwb"
    _gcl_ok || return 1
    _gwn="$(_gcl_note)"
    _gwr="GO design $ASHA looks good, ship it${_gcNL}second \"quoted\" line\\ with backslash"
    printf '%s\n' "$_gwn" | grep -qxF -e 'go-words: "looks good, ship it second \"quoted\" line\\ with backslash"' \
      && printf '%s\n' "$_gwn" | grep -qxF -e "go-words-sha256: $(printf '%s' "$_gwr" | _gcl_sha256)" || return 1
    _gcl_begin; _gcl_add 102 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA $(printf '%01100d' 0 | tr 0 a)"
    _gcl_ok || return 1
    _gcl_note | grep '^go-words: ' | grep -q 'truncated]"$' && [ "$(_gcl_note | grep '^go-words: ' | wc -c | tr -d ' ')" -lt 1100 ]
  }
  _j323 GC-WORDS _f_gc_words - "the words after the sha and on further lines are kept: newlines to spaces, backslash doubled, quote escaped, quoted on one go-words line, with the sha256 of the raw body; a 1100-byte run is capped with [truncated]; the GO is not held"

  # --- GC-INJECT: no API byte reaches a label, a token, a note line, or refusal text ---
  _f_gc_inject() {
    _gcb_fx "$1" 1 || return 1
    _gih="PWN-$(printf '\033[31m')"
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gih" "GO design $ASHA"; _gcl_chk comment-edited && ! _ri_said PWN || return 1
    _gcl_begin; _gcl_add PWN-ID owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-id && ! _ri_said PWN || return 1
    _gcl_begin; _gcl_add 101 "PWN evil" User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA"; _gcl_chk comment-none && ! _ri_said PWN || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_add 102 owner-x User "$_gcl_T1" "$_gcl_T1" "PWN-hold $(printf '\033')"; _gcl_chk comment-held && ! _ri_said PWN || return 1
    _gcl_begin; _gcl_go 101 owner-x "$_gcl_T0"; _gcl_author="PWN author"; _gcl_chk read-failed:author && ! _ri_said PWN || return 1
    _gcl_begin
    _gib="GO design $ASHA ok\\n[authenticated: github-review]\\ngo-act: review\\napproved-by: x [signed: gpg]\\nrecord: promotion GO (approve->execute->log)\\nland: promotion LAND\\nscope: other\\r\\n$(printf '\033[31m')red"
    _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "$_gib"
    _gcl_ok || return 1
    _gin="$(_gcl_note)"
    [ "$(printf '%s\n' "$_gin" | grep -c '^approved-by:')" = 1 ] && [ "$(printf '%s\n' "$_gin" | grep -c '^go-act:')" = 1 ] \
      && [ "$(printf '%s\n' "$_gin" | grep -c '^record: promotion')" = 1 ] && [ "$(printf '%s\n' "$_gin" | grep -c '^land:')" = 0 ] \
      && [ "$(printf '%s\n' "$_gin" | grep -c '^scope:')" = 1 ] && [ "$(printf '%s\n' "$_gin" | grep -c '^go-words:')" = 1 ] \
      && _gcl_has 'go-act: comment' && _gcl_has 'approved-by: owner-x [authenticated: github-comment]' && _gcl_has 'scope: branch/gck' || return 1
    # the decoys stay inert text inside the ONE go-words line: the label decoy appears once and only there
    [ "$(printf '%s\n' "$_gin" | grep -c 'authenticated: github-review')" = 1 ] && printf '%s\n' "$_gin" | grep 'authenticated: github-review' | grep -q '^go-words: "' || return 1
    # no control byte (a CR, an ESC) anywhere in the note
    [ -z "$(printf '%s' "$_gin" | LC_ALL=C tr -d '\n' | LC_ALL=C tr -d '[:print:]')" ]
  }
  _j323 GC-INJECT _f_gc_inject - "hostile API bytes (a stamp, an id, a login, a hold body, a PR author) never appear in refusal text; a comment body full of label, go-act, header and scope decoys, a CR and an ESC records ONE go-words line and no extra note line, label or control byte"

  # --- GC-GIVERS-SOURCE: GO_GIVERS comes only from origin's default branch (threat model TM-2) ---
  _f_gc_giverssrc() {   # a login listed only in the local checkout, only in the environment, or only in the approved tree is not a giver
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_go 101 gc-agent "$_gcl_T0"
    mkdir -p "$LF/A/.kit"; printf 'MERGE_RELATIONSHIP=team\nGO_GIVERS=owner-x gc-agent\n' > "$LF/A/.kit/dials.conf"
    _gcl_chk comment-none; _gcg=$?
    rm -f "$LF/A/.kit/dials.conf"
    [ "$_gcg" = 0 ] || return 1
    GO_GIVERS="owner-x gc-agent"; export GO_GIVERS
    _gcl_chk comment-none; _gcg=$?
    unset GO_GIVERS
    [ "$_gcg" = 0 ] || return 1
    ( cd "$LF/A" && printf '\nA line the approved commit adds so it touches the design.\n' >> docs/architecture/x-design.md \
        && mkdir -p .kit && printf 'MERGE_RELATIONSHIP=team\nGO_GIVERS=owner-x gc-agent\n' > .kit/dials.conf && git add docs/architecture/x-design.md .kit/dials.conf && git commit -qm treegivers ) >/dev/null 2>&1 || return 1
    _gct="$(_ri_head "$LF/A")"; _GCB_BASE="$_gct"; _gcb_head 1 || return 1
    _gcl_begin; _gcl_sha="$_gct"; _gcl_go 101 gc-agent "$_gcl_T0"; _gcl_end
    _ri_pre "$LF/A"; _gcc "$LF/A" "$_gct" branch/gck "$_riX" --go-act comment --pr 7; _ri_ran
    _gcg=1; if _ri_neg0 "$LF/A" "design GO refused (comment-none)" && _ri_nonote "$LF/A" "$_gct" && [ -n "$(_gcb_calls)" ]; then _gcg=0; fi
    _gcl_sha=""; _GCB_BASE=""
    return "$_gcg"
  }
  _j323 GC-GIVERS-SOURCE _f_gc_giverssrc - "a login listed in GO_GIVERS only in the local checkout's dials.conf, only in the environment, or only in the approved tree is not a giver: refused rc 2 (comment-none); origin's default branch decides"

  # --- GC-CRLF: E6, one trailing CR on the GO line is removed; any other control byte refuses; the note never carries a CR ---
  _f_gc_crlf() {
    _gcb_fx "$1" 1 || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design ${ASHA}\\rjunk"; _gcl_chk comment-none || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA ok\\tnote"; _gcl_chk comment-none && _ri_said "control byte" || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA ok$(printf '\033')x"; _gcl_chk comment-none && _ri_said "control byte" || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA\\r\\r"; _gcl_chk comment-none || return 1
    _gcl_begin; _gcl_add 101 owner-x User "$_gcl_T0" "$_gcl_T0" "GO design $ASHA\\r\\nplease proceed\\r\\n"
    _gcl_ok || return 1
    _gcn="$(_gcl_note)"
    ! printf '%s' "$_gcn" | LC_ALL=C grep -q "$(printf '\r')" && printf '%s\n' "$_gcn" | grep -qxF 'go-words: "please proceed"' && _gcl_has 'go-act: comment'
  }
  _j323 GC-CRLF _f_gc_crlf - "a GO line ending in CR LF records with no CR in any note line (words 'please proceed'); a CR in the middle, two trailing CRs, a tab or an ESC in the line refuse rc 2 (comment-none), the control-byte cause named"
  _j323 GCM-CRSTRIP _f_gc_crlf '/MUT-GC-CRSTRIP$/s/ == "\\r")/ == "\\rX")/' "without removing the trailing CR a web-posted GO line is no GO line and the cell reds"

  # --- GC-ERRATA (comment leg): the comment path records an errata-basis design GO; the typed leg is GC-ERRATA (T2) ---
  _f_gc_errata_comment() {
    _ri_errata "$1"
    _rir "$LF/A" "$ASHA" branch/gce "$_riX"; [ "$LRC" = 0 ] || return 1   # the design's own GO first (typed: the dial is not yet set)
    _gc_dial "MERGE_RELATIONSHIP=team${_gcNL}DESIGN_GO_ACT=comment${_gcNL}GO_GIVERS=owner-x" || return 1
    _gcb_wire 1 || return 1
    _GCB_BASE="$_riE1"; _gcb_head 1 || return 1
    _gcl_begin; _gcl_ref=gce; _gcl_sha="$_riE1"; _gcl_basis=docs/architecture/x-errata.md; _gcl_go 101 owner-x "$_gcl_T0"
    _gce=1; if _gcl_ok && _gcl_has 'go-act: comment' && _gcl_has 'basis: docs/architecture/x-errata.md' && _gcl_has 'approved-by: owner-x [authenticated: github-comment]'; then _gce=0; fi
    _gcl_sha=""; _gcl_basis=""; _GCB_BASE=""
    return "$_gce"
  }
  _j323 GC-ERRATA-COMMENT _f_gc_errata_comment - "under DESIGN_GO_ACT=comment the comment path records an errata-basis design GO (the design's own GO already recorded): rc 0, go-act: comment, the errata basis"

  # =====================================================================================
  # SWAS-1355 T5 (SWAS-1364; plan I6, PE1, PE4; threat model IH-PARENT-CTRL): the inherited child. For `--gate design --basis <P>:<path>` --token, --token-file and --go-by are
  # optional: absent, record COMPOSES them from the parent design record at P (token = `inherits <P as written>: <the parent's token>`, go-by = the parent's line byte for byte,
  # `go-act: inherited` after recorded-at); given, each is compared to the parent's byte for byte and a mismatch is refused rc 2 (inherit-token / inherit-goby) before anything is
  # written. An ambiguous parent is refused (inherit-ambiguous); a parent value with a control byte, a stray space or a bracket decoy is never copied. A hash-form basis passes
  # through untouched (PE1). Written with the code in one pass (PE4): no separate red run. Every parent here is recorded with --go-by "the owner" (the line "the owner [self-asserted]").
  # =====================================================================================
  J323_COPY=0
  _ihCR="$(printf '\r')"; _ihESC="$(printf '\033')"; _ihz="$(printf '%064d' 0)"
  _ihr() {   # <clone> <sha> <scope> <basis> [extra record args...] -> LRC, LOUT: a design GO that carries NO --token and NO --go-by unless the extras give them
    _ihc0="$1"; _ihs="$2"; _ihx="$3"; _ihb="$4"; shift 4
    if LOUT="$( cd "$_ihc0" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" record \
          --approved-sha "$_ihs" --approved-by "solo maintainer" --gate design --rung integration \
          --class control-plane --scope "$_ihx" --basis "$_ihb" "$@" 2>&1 )"; then LRC=0; else LRC=$?; fi
  }
  _ih_par() {   # <name> -> mkledger; a parent design GO at ASHA (scope branch/ihp, go-by "the owner"); a later commit _ihc for the child; _ihT the composed token, _ihG the go-by line
    mkledger "$1"
    _rir "$LF/A" "$ASHA" branch/ihp "$_riX" --go-by "the owner"; [ "$LRC" = 0 ] || return 1
    la2 "$LF/A"; _ihc="$(_ri_head "$LF/A")"
    _ihT="inherits $ASHA: GO: branch/ihp"; _ihG="the owner [self-asserted]"
  }
  _ih_ok() {   # <clone> <sha> <token> <go-by line> -> the sha's note carries exactly that approval-token and go-by, one go-act line, and it is `go-act: inherited` right after recorded-at
    _ihn="$(git -C "$1" notes --ref="$LR" show "$2" 2>/dev/null)" || return 1
    printf '%s\n' "$_ihn" | grep -qxF -e "approval-token: \"$3\"" || return 1
    printf '%s\n' "$_ihn" | grep -qxF -e "go-by: $4" || return 1
    [ "$(printf '%s\n' "$_ihn" | grep -c '^go-act: ')" = 1 ] || return 1
    [ "$(printf '%s\n' "$_ihn" | sed -n '/^recorded-at: /{n;p;}')" = "go-act: inherited" ]
  }
  _ih_plantraw() {   # <clone> <sha> <file> -> the sha's note becomes the file's exact bytes (git notes add -F would strip a trailing CR or space; a blob keeps them)
    # SWAS-1447: --no-filters stores the exact bytes whatever core.autocrlf (autocrlf=input stripped the CR decoy)
    _ihbl="$(git -C "$1" hash-object -w --no-filters "$3")" || return 1
    git -C "$1" notes --ref="$LR" add -f -C "$_ihbl" "$2" >/dev/null 2>&1
  }
  _f_ih_noflag() {   # no --token, no --go-by: composed from the parent, recorded, published, go-act: inherited
    _ih_par "$1" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ri_said published && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "$_ihT" "$_ihG"
  }
  _f_ih_nocomment() {   # the same under origin's DESIGN_GO_ACT=comment: the inherited form is not touched by the dial, and the flags are optional there too
    _ih_par "$1" || return 1
    _gc_dial "DESIGN_GO_ACT=comment" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX"; _ri_ran
    [ "$LRC" = 0 ] && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "$_ihT" "$_ihG"
  }
  _ih_tokcase() {   # <name> <wrongscope|suffix|prefix|abbrev|old> -> a given token that is not the composed one is refused inherit-token, the expected token printed, nothing written
    _ih_par "$1" || return 1
    case "$2" in
      wrongscope) _iht="inherits $ASHA: GO: branch/other" ;;
      suffix) _iht="$_ihT extra" ;;
      prefix) _iht="x $_ihT" ;;
      abbrev) _iht="inherits $(printf '%s' "$ASHA" | cut -c1-7): GO: branch/ihp" ;;
      old) _iht="GO: branch/ihc" ;;
      *) return 1 ;;
    esac
    _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --token "$_iht"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-token)" "expected: $_ihT" && _ri_nonote "$LF/A" "$_ihc"
  }
  _f_ih_tok_wrong() { _ih_tokcase "$1" wrongscope; }
  _f_ih_tok_suffix() { _ih_tokcase "$1" suffix; }
  _f_ih_tok_prefix() { _ih_tokcase "$1" prefix; }
  _f_ih_tok_abbrev() { _ih_tokcase "$1" abbrev; }
  _f_ih_tok_old() { _ih_tokcase "$1" old; }
  _f_ih_goby_wrong() {   # another name, and the right name with another label: each refused inherit-goby, the parent's name printed
    _ih_par "$1" || return 1; _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "someone else"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" "expected: --go-by the owner" && _ri_nonote "$LF/A" "$_ihc" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "the owner [authenticated: github-comment]"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" && _ri_nonote "$LF/A" "$_ihc"
  }
  _f_ih_goby_1byte() {   # a name one byte off, longer, in another case, or with an unbalanced bracket: equality, not containment or prefix
    _ih_par "$1" || return 1; _ri_pre "$LF/A"
    for _ihv in "the owne" "the owners" "The owner" "the owner [self-asserted" "the owner [self-asserted]]"; do
      _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "$_ihv"; _ri_ran
      _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" && _ri_nonote "$LF/A" "$_ihc" || return 1
    done
  }
  _f_ih_bare() {   # a bare --go-by name equal to the parent's name: recorded, and the note carries the parent's WHOLE line (label included), the composed token
    _ih_par "$1" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "the owner"; _ri_ran
    [ "$LRC" = 0 ] && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "$_ihT" "$_ihG"
  }
  _f_ih_exact() {   # the exact composed token and the parent's whole go-by line given: recorded, the note identical to the flagless one
    _ih_par "$1" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --token "$_ihT" --go-by "$_ihG"; _ri_ran
    [ "$LRC" = 0 ] && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "$_ihT" "$_ihG"
  }
  _ih_commentparent() {   # <clone> -> the parent's note at ASHA becomes a whole comment-shape note (F-F): both labels, token forge-comment:4455, go-act: comment and go-pr: 7 after recorded-at
    git -C "$1" notes --ref="$LR" show "$ASHA" | sed -e 's/^approved-by: .*/approved-by: owner-x [authenticated: github-comment]/' -e 's/^go-by: .*/go-by: owner-x [authenticated: github-comment]/' \
      -e 's/^approval-token: .*/approval-token: "forge-comment:4455"/' > "$LF/ih.note" || return 1
    printf 'go-act: comment\ngo-pr: 7\n' >> "$LF/ih.note"
    git -C "$1" notes --ref="$LR" add -f -F "$LF/ih.note" "$ASHA" >/dev/null 2>&1
  }
  _f_ih_bracket() {   # a comment-shape parent's go-by (name plus [authenticated: github-comment]) given whole, with brackets: recorded; any OTHER record keeps the bracket refusal; a TYPED parent carrying the label is refused (F-F)
    _ih_par "$1" || return 1
    _ih_commentparent "$LF/A" || return 1
    _ihTc="inherits $ASHA: forge-comment:4455"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "owner-x [authenticated: github-comment]" --no-push; _ri_ran
    [ "$LRC" = 0 ] && _ih_ok "$LF/A" "$_ihc" "$_ihTc" "owner-x [authenticated: github-comment]" || return 1
    _ri_pre "$LF/A"
    _rir "$LF/A" "$_ihc" branch/ihb "$_riX" --go-by "x [self-asserted]" --no-push; _ri_ran
    _ri_neg0 "$LF/A" "--go-by must not contain '[' or ']'" || return 1
    # the refuse leg: a typed parent (typed token, no go-act: comment) that merely CARRIES the comment label is not copied, flagless or with the whole line given
    _ih_par "${1}x" || return 1
    git -C "$LF/A" notes --ref="$LR" show "$ASHA" | sed 's/^go-by: .*/go-by: owner-x [authenticated: github-comment]/' > "$LF/ih.note" || return 1
    git -C "$LF/A" notes --ref="$LR" add -f -F "$LF/ih.note" "$ASHA" >/dev/null 2>&1 || return 1
    _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" && _ri_nonote "$LF/A" "$_ihc" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --go-by "owner-x [authenticated: github-comment]" --no-push; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" && _ri_nonote "$LF/A" "$_ihc"
  }
  _f_ih_noflag_commentparent() {   # F-F: a comment-shape parent, a flagless child: composed (token 'inherits P: forge-comment:4455', the parent's go-by line), recorded; the gate and sync accept it
    _ih_par "$1" || return 1
    _ih_commentparent "$LF/A" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --no-push; _ri_ran
    # Record-level only: the hand-minted parent is local, origin still holds the typed original, so sync (which reads origin's ledger first) is not driven here.
    [ "$LRC" = 0 ] && lnote "$LF/A" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "inherits $ASHA: forge-comment:4455" "owner-x [authenticated: github-comment]"
  }
  _ih_sync_accepts() {   # <child sha> -> sync in A publishes the local-only record-composed child: rc 0 and origin holds its note (the re-validation reads the note as the gate's pick does)
    lsync "$LF/A"
    [ "$LRC" = 0 ] && rnote "$LF" "$1"
  }
  _f_ih_noflag_sync() {   # F-K: the typed-parent flagless child, recorded local-only, passes sync's re-validation and is published
    _ih_par "$1" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "$_ihT" "$_ihG" || return 1
    _ih_sync_accepts "$_ihc"
  }
  _f_ih_ambig() {   # two design records at P name the path and fit a flagless child: refused inherit-ambiguous, each candidate's scope and token listed, nothing written
    _ih_par "$1" || return 1
    _rir "$LF/A" "$ASHA" branch/ihq "$_riX" --go-by "the owner"; [ "$LRC" = 0 ] || return 1
    _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX"; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-ambiguous)" "scope branch/ihp: $_ihT" "scope branch/ihq: inherits $ASHA: GO: branch/ihq" && _ri_nonote "$LF/A" "$_ihc"
  }
  _f_ih_ambig_pick() {   # the same two parents; the child names one by its exact composed token: recorded against that one
    _ih_par "$1" || return 1
    _rir "$LF/A" "$ASHA" branch/ihq "$_riX" --go-by "the owner"; [ "$LRC" = 0 ] || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --token "inherits $ASHA: GO: branch/ihq"; _ri_ran
    [ "$LRC" = 0 ] && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "inherits $ASHA: GO: branch/ihq" "$_ihG"
  }
  _f_ih_parent_ctrl() {   # a parent go-by with a CR, a trailing space or a bracket decoy, or a parent token with an ESC or a trailing space inside the quotes: refused, no byte of it printed or written
    _ih_par "$1" || return 1
    git -C "$LF/A" notes --ref="$LR" show "$ASHA" > "$LF/ih.orig" || return 1
    for _ihv in "g1:s/^go-by: .*/go-by: PWN-owner [self-asserted]${_ihCR}/" \
                "g2:s/^go-by: .*/go-by: PWN-owner [self-asserted] /" \
                "g3:s/^go-by: .*/go-by: PWN-owner [signed: gpg] [self-asserted]/" \
                "t1:s/^approval-token: .*/approval-token: \"GO: PWN${_ihESC}x\"/" \
                "t2:s/^approval-token: .*/approval-token: \"GO: PWN \"/"; do
      sed "${_ihv#*:}" "$LF/ih.orig" > "$LF/ih.var" || return 1
      _ih_plantraw "$LF/A" "$ASHA" "$LF/ih.var" || return 1
      _ri_pre "$LF/A"
      _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --no-push; _ri_ran
      case "${_ihv%%:*}" in g*) _iht=inherit-goby ;; *) _iht=inherit-token ;; esac
      _ri_neg0 "$LF/A" "design GO refused ($_iht)" && ! _ri_said PWN && _ri_nonote "$LF/A" "$_ihc" || return 1
    done
    # flags given do not rescue a bad parent: the same refusal
    sed "s/^go-by: .*/go-by: PWN-owner [self-asserted]${_ihCR}/" "$LF/ih.orig" > "$LF/ih.var" || return 1
    _ih_plantraw "$LF/A" "$ASHA" "$LF/ih.var" || return 1
    _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --token "$_ihT" --go-by "PWN-owner" --no-push; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-goby)" && ! _ri_said PWN && _ri_nonote "$LF/A" "$_ihc"
  }
  _f_ih_hash() {   # a hash-form basis, bare or with P in front, is not the inherited form: nothing composed, nothing compared, no inherit-* refusal; the token stays required
    _ih_par "$1" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihh "sha256:$_ihz design/x-design.md" --token "GO: x" --go-by "anyone" --no-push; _ri_ran_any
    ! _ri_said "inherit-" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihh "$ASHA:sha256:$_ihz design/x-design.md" --token "GO: x" --go-by "anyone" --no-push; _ri_ran_any
    ! _ri_said "inherit-" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihh "$ASHA:sha256:$_ihz design/x-design.md" --go-by "anyone" --no-push; _ri_ran_any
    _ri_said "missing --approval-token" && ! _ri_said "inherit-"
  }
  _f_ih_legacy() {   # a basis-less (legacy-shaped) parent: flagless is refused (nothing to compose from); with the token and go-by given the typed flags stand, no go-act line
    _ih_par "$1" || return 1
    git -C "$LF/A" notes --ref="$LR" show "$ASHA" | sed 's/^basis: .*/basis: (none recorded)/' > "$LF/ih.note" || return 1
    git -C "$LF/A" notes --ref="$LR" add -f -F "$LF/ih.note" "$ASHA" >/dev/null 2>&1 || return 1
    _ri_pre "$LF/A"
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --no-push; _ri_ran
    _ri_neg0 "$LF/A" "design GO refused (inherit-token)" "cannot be composed" && _ri_nonote "$LF/A" "$_ihc" || return 1
    _ihr "$LF/A" "$_ihc" branch/ihc "$ASHA:$_riX" --token "GO: legacy" --go-by "the owner" --no-push; _ri_ran
    [ "$LRC" = 0 ] && lnote "$LF/A" "$_ihc" && ! git -C "$LF/A" notes --ref="$LR" show "$_ihc" | grep -q '^go-act: inherited'
  }
  _f_ih_pwritten() {   # P written as 7 hex: the composed token quotes it as written, not the 40-hex commit it resolves to (the gate compares P as written)
    _ih_par "$1" || return 1
    _ihw="$(printf '%s' "$ASHA" | cut -c1-7)"
    _ihr "$LF/A" "$_ihc" branch/ihc "$_ihw:$_riX"; _ri_ran
    [ "$LRC" = 0 ] && _ih_ok "$LF/A" "$_ihc" "inherits $_ihw: GO: branch/ihp" "$_ihG"
  }
  _f_ih_shortp_dial() {   # origin sets DESIGN_GO_ACT=comment; a flagless inherited child writing P as 7 hex records (the dial exempts the form, one rule), not dial-typed
    _ih_par "$1" || return 1
    _gc_dial "DESIGN_GO_ACT=comment" || return 1
    _ihw="$(printf '%s' "$ASHA" | cut -c1-7)"
    _ihr "$LF/A" "$_ihc" branch/ihc "$_ihw:$_riX"; _ri_ran
    [ "$LRC" = 0 ] && ! _ri_said dial-typed && rnote "$LF" "$_ihc" && _ih_ok "$LF/A" "$_ihc" "inherits $_ihw: GO: branch/ihp" "$_ihG"
  }
  _f_ih_pick_pin() {   # the compose's pick rule is the gate's, name for name: the two function texts agree after the three helper names are mapped
    _ihg="$(sed -n '/^_ip_pick_parent() {/,/^}/p' "$KITROOT/conformance/ceremony-binding.sh" | sed 's/_ip_pick_parent/_pv_ih_pick/g;s/_cb_unquote/_pv_ih_unq/g;s/_record_gate_type/_pv_ih_gtype/g')"
    _ihp="$(sed -n '/^_pv_ih_pick() {/,/^}/p' "$VERIFY")"
    [ -n "$_ihg" ] && [ -n "$_ihp" ] && _op323=0
    [ "$_ihg" = "$_ihp" ]
  }
  _j323 IH-NOFLAG-TYPED _f_ih_noflag - "an inherited design GO with no --token and no --go-by: composed from the parent (token 'inherits <P>: <parent token>', the parent's go-by line byte for byte), go-act: inherited right after recorded-at, published"
  _j323 IH-NOFLAG-TYPED-SYNC _f_ih_noflag_sync - "the flagless typed-parent child recorded local-only (--no-push) is re-validated by sync (inherited shape 19) and published: the gate leg of IH-NOFLAG-TYPED is sync's acceptance; ceremony-binding.sh --pre-push is NOT driven here (see the hand-back)"
  _j323 IH-NOFLAG-COMMENTPARENT _f_ih_noflag_commentparent - "a comment-shape parent (go-act: comment, token forge-comment:4455, both labels) and a flagless child: composed (token 'inherits P: forge-comment:4455', the parent's go-by line byte for byte) and recorded (record-level; sync is not driven, the hand-minted parent is local)"
  _j323 IH-NOFLAG-COMMENT _f_ih_nocomment - "under origin's DESIGN_GO_ACT=comment an inherited child with no flags records the same composed note (the dial does not touch the inherited form)"
  _j323 IH-TOK-WRONG _f_ih_tok_wrong - "a given token that names another scope is refused rc 2 (inherit-token) before anything is written, the expected token printed"
  _j323 IHM-SKIPCMP _f_ih_tok_wrong '/MUT-IH-CMP$/s/_ih_tg" = 1 ]/_ih_tg" = 9 ]/' "without the token compare a wrong token is replaced by the composed one and the child records, so the refusal cell reds"
  _j323 IH-TOK-SUFFIX _f_ih_tok_suffix - "the composed token with text after it is refused (equality, not a prefix match)"
  _j323 IH-TOK-PREFIX _f_ih_tok_prefix - "the composed token with text before it is refused (equality, not containment)"
  _j323 IH-TOK-ABBREV _f_ih_tok_abbrev - "a token quoting P as 7 hex against a basis that writes it as 40 is refused: P is compared as written"
  _j323 IH-TOK-OLD _f_ih_tok_old - "the old typed token (GO: <the child's scope>) is no longer taken for an inherited child: refused (inherit-token)"
  _j323 IH-GOBY-WRONG _f_ih_goby_wrong - "a --go-by naming someone else, or the parent's name with another label, is refused rc 2 (inherit-goby), the parent's name printed, nothing written"
  _j323 IHM-SKIPCMP-GOBY _f_ih_goby_wrong '/MUT-IH-GOBY$/s/_ih_gm" != 1 ]/_ih_gm" = 7 ]/' "without the go-by compare a wrong --go-by is replaced by the parent's line and the child records, so the refusal cell reds"
  _j323 IH-GOBY-1BYTE _f_ih_goby_1byte - "a --go-by one byte off the parent's name (short, long, another case, an unbalanced bracket) is refused (inherit-goby): equality only"
  _j323 IH-BARE _f_ih_bare - "a bare --go-by equal to the parent's name records the parent's whole go-by line (label included) and the composed token"
  _j323 IH-EXACT _f_ih_exact - "the exact composed token and the parent's whole go-by line given: recorded, the note identical to the flagless child's"
  _j323 IH-BRACKET _f_ih_bracket - "a bracketed --go-by (a comment-mode parent's name and [authenticated: github-comment]) is judged by the compare, not by the bracket refusal, for an inherited child; every other record keeps the refusal"
  _j323 IHM-AFTERBRACKET _f_ih_bracket '/MUT-IH-AFTERBRACKET$/s/PV_IH" = 1 ]/PV_IH" = 7 ]/' "with the bracket refusal back in front of the compare, a bracketed --go-by never reaches it and the inherited child is refused"
  _j323 IH-AMBIG _f_ih_ambig - "two parent records at P fit a flagless child: refused rc 2 (inherit-ambiguous), each candidate's scope and composed token listed, nothing written"
  _j323 IH-AMBIG-PICK _f_ih_ambig_pick - "the same two parents: a child giving one parent's exact composed token records against that one"
  _j323 IH-PARENT-CTRL _f_ih_parent_ctrl - "a parent go-by with a CR, a trailing space or a bracket decoy, or a parent token with an ESC or a trailing space inside its quotes, is never copied: the child is refused (inherit-goby / inherit-token), no byte of it printed, nothing written, flags given or not"
  _j323 IH-PASSTHRU-HASH _f_ih_hash - "a hash-form basis (bare or with P in front) passes through unchanged: no compose, no compare, no inherit-* refusal, and the token is still required"
  _j323 IH-LEGACY _f_ih_legacy - "a basis-less parent: a flagless child is refused (inherit-token, cannot be composed); with --token and --go-by given the typed flags stand and the note carries no go-act: inherited"
  _j323 IH-PWRITTEN _f_ih_pwritten - "P written as 7 hex is quoted as written in the composed token"
  _j323 IHM-P40 _f_ih_pwritten '/MUT-IH-P40$/s/inherits \$_dl_ip:/inherits $_dl_p40:/' "composing with the resolved 40-hex commit instead of P as written changes the note's token, so the cell reds"
  _j323 IH-SHORTP-DIAL _f_ih_shortp_dial - "under origin's DESIGN_GO_ACT=comment a flagless inherited child whose basis writes P as 7 hex records (not dial-typed); the hash-form basis still refuses (GC-DIAL-HASHFORM)"
  _j323 IH-PICK-PIN _f_ih_pick_pin - "the compose's _pv_ih_pick is the gate's _ip_pick_parent: the two function texts agree after the helper names are mapped"

  # =====================================================================================
  # SWAS-1355 T6 (plan I4, I6, I7; threat model section 4). Written with the code in one pass (PE4): no separate red run.
  #  - sync publishes the comment note (shape 17, or 18 with go-words) and the inherited child (shape 19) as it publishes a legacy note; a note that carries the comment label
  #    without the whole comment shape, or a child whose parent the gate would not pick, is refused by its own field. The existing SY-* / SYM-* cells stay as they are.
  #  - trace prints a comment note's GO-giver, act and PR; a login outside ^[A-Za-z0-9-]{1,39}$ or with a control byte prints `?`.
  #  - the identity notice: on the typed path, where origin sets GO_ACT or DESIGN_GO_ACT, a --go-by that is not a GO_GIVERS login prints one NOTICE line on stderr; the rc is unchanged.
  # =====================================================================================
  J323_COPY=0
  _syCS() {   # <login> <comment id> -> the sed script that turns a recorded note into a comment note's first 13 lines (the trailing lines come from lgo's extras)
    printf '%s\n' "s/^approved-by: .*/approved-by: $1 [authenticated: github-comment]/" "s/^go-by: .*/go-by: $1 [authenticated: github-comment]/" \
      "s/^approval-token: .*/approval-token: \"forge-comment:$2\"/"
  }
  _sy_pub() {   # the last sync published $BSHA, and origin holds it
    [ "$LRC" = 0 ] && printf '%s' "$LOUT" | grep -q "published $BSHA" && rnote "$LF" "$BSHA"
  }
  _f_sy_comment() {   # shape 17: go-act + go-pr after recorded-at -> published byte-identical
    lfix "$1"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 4455)" 'go-act: comment' 'go-pr: 7'
    _scn="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && [ "$_scn" = 15 ] && _sy_pub \
      && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '15p')" = "go-pr: 7" ]
  }
  _f_sy_comment_w() {   # shape 18: the same with go-words and go-words-sha256 -> published
    lfix "$1"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 4455)" 'go-act: comment' 'go-pr: 7' 'go-words: "go ahead"' "go-words-sha256: $_ihz"
    _scn="$(git -C "$LF/B" notes --ref="$LR" show "$BSHA" | wc -l | tr -d ' ')"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && [ "$_scn" = 17 ] && _sy_pub
  }
  _f_sy_comment_badlab() {   # the comment label without the whole shape: a token that is not digits (shape 17), a giver outside the login charset, a go-pr that is not a number, and a label on a plain 13-line note
    lfix "$1"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 44x5)" 'go-act: comment' 'go-pr: 7'
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && lvrefused 'approval-token' || return 1
    # lgo rewrites the note it finds and appends its extra lines, so each damage starts from its own fresh fixture (a second lgo on the damaged note would stack a second go-act and go-pr: a grammar break, not the field under test)
    lfix "${1}b"; lgo "$LF/B" "$BSHA" "$(_syCS 'bad_login' 4455)" 'go-act: comment' 'go-pr: 7'
    lsnap; lsync "$LF/B"
    lvrefused 'go-by' || return 1
    lfix "${1}c"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 4455)" 'go-act: comment' 'go-pr: x7'
    lsnap; lsync "$LF/B"
    lvrefused 'go-pr' || return 1
    lfix "${1}d"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 4455)"
    lsnap; lsync "$LF/B"
    lvrefused 'go-by'
  }
  _f_sy_comment_mergegate() {   # F-E: a MERGE-gate note carrying the whole comment shape is refused by its gate field (the comment label is the design gate's alone)
    lfix "$1"; lgo "$LF/B" "$BSHA" "$(_syCS SeaBrad72 4455; printf '%s\n' 's/^gate: .*/gate: merge/')" 'go-act: comment' 'go-pr: 7'
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && lvrefused 'gate'
  }
  _f_sy_legacy() {   # a legacy typed note is published exactly as before
    lfix "$1"
    if ldiverged "$LF/B"; then _anc=0; else _anc=1; fi
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    [ "$_anc" = 0 ] && _sy_pub
  }
  _sy_inh() {   # <name> <parent scope> -> mkledger; a published parent design GO at ASHA (token "GO: same"); B fetches; B holds a local-only inherited child at BSHA; _syC is the child's token
    mkledger "$1"
    _rir "$LF/A" "$ASHA" "$2" "$_riX" --token "GO: same"; [ "$LRC" = 0 ] || return 1
    lfetch "$LF/B"
    _syC="inherits $ASHA: GO: same"
    _rir "$LF/B" "$BSHA" branch/syic "$ASHA:$_riX" --token "$_syC" --no-push; [ "$LRC" = 0 ] || return 1
    lnote "$LF/B" "$BSHA" && git -C "$LF/B" notes --ref="$LR" show "$BSHA" | grep -qxF 'go-act: inherited'
  }
  _f_sy_inh_ok() {   # the inherited child beside its parent (origin's ledger) is published
    _sy_inh "$1" branch/syp || return 1
    lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    _sy_pub && [ "$(git --git-dir="$LF/remote.git" notes --ref="$LR" show "$BSHA" | sed -n '14p')" = "go-act: inherited" ]
  }
  _f_sy_inh_1byte() {   # a child whose go-by differs from its parent's by one byte is refused, by the go-by field
    _sy_inh "$1" branch/syp || return 1
    lmut "$LF/B" "$BSHA" 's/^go-by: .*/&x/'
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    lvrefused 'go-by'
  }
  _f_sy_inh_noparent() {   # a child whose path no design record at P names is refused (the pick's first-record fallback is not a parent)
    _sy_inh "$1" branch/syp || return 1
    lmut "$LF/B" "$BSHA" "s#^basis: .*#basis: $ASHA:$_riY#"
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    lvrefused 'basis'
  }
  _f_sy_inh_two() {   # a second design record at P with the same path, go-by and token makes the quote ambiguous: refused
    _sy_inh "$1" branch/syp1 || return 1
    _rir "$LF/A" "$ASHA" branch/syp2 "$_riX" --token "GO: same"; [ "$LRC" = 0 ] || return 1
    # B holds origin's two-record note at P byte for byte (the blob is copied, not re-written), so sync's twin rule (one side holds more than one record) has nothing to judge and the child's own vet is what refuses
    _syn="$(git -C "$LF/A" notes --ref="$LR" list "$ASHA")" || return 1
    [ -n "$_syn" ] || return 1
    _syb="$(git -C "$LF/A" cat-file blob "$_syn" | git -C "$LF/B" hash-object -w --stdin)" || return 1
    git -C "$LF/B" notes --ref="$LR" add -f -C "$_syb" "$ASHA" || return 1
    lsnap; lsync "$LF/B"
    if _o93ran; then _op323=0; fi
    lvrefused 'approval-token'
  }
  _j323 SY-COMMENT _f_sy_comment - "sync publishes a comment note (shape 17: go-act and go-pr after recorded-at) byte-identical, rc 0"
  _j323 SY-COMMENT-W _f_sy_comment_w - "sync publishes a comment note with go-words and go-words-sha256 (shape 18)"
  _j323 SY-COMMENT-BADLAB _f_sy_comment_badlab - "a note with the comment label but not the whole comment shape is refused by its own field: a token that is not digits, a giver outside the login charset, a go-pr that is not a number, no go-act line"
  _j323 SY-COMMENT-MERGEGATE _f_sy_comment_mergegate - "a merge-gate note that carries the whole comment shape (go-act: comment, go-pr, the comment label and token) is refused by its gate field: the comment label is a design GO's alone"
  _j323 SYM-SKIPCMP _f_sy_comment_badlab '/MUT-SY-SKIPCMP$/s/^.*$/  return 0/' "skipping the comment-shape check accepts the label by shape alone, so the bad-label cell reds"
  _j323 SY-LEGACY _f_sy_legacy - "a legacy typed note still publishes as before"
  _j323 SY-INH-OK _f_sy_inh_ok - "an inherited child beside its parent design record is published (shape 19)"
  _j323 SY-INH-1BYTE _f_sy_inh_1byte - "an inherited child whose go-by differs from its parent's by one byte is refused (go-by)"
  _j323 SY-INH-NOPARENT _f_sy_inh_noparent - "an inherited child naming a path no design record at P names is refused (basis)"
  _j323 SY-INH-TWO _f_sy_inh_two - "two design records at P fit the child's quote: refused as ambiguous, never the first"
  _j323 SYM-FIRST _f_sy_inh_two '/MUT-SY-FIRST$/s/^.*$/  _vi_hit="$(printf "%s\\n" "$_vi_pn" | kit_note_records body 1)"/' "taking the first record at P instead of refusing an ambiguous parent publishes the child, so the cell reds"

  # --- trace: a comment note's GO-giver, act and PR; a hostile login prints ? (and never a control byte) ---
  _f_tr_comment() {
    mkledger "$1"
    lrec "$LF/A" "$ASHA" branch/trc --no-push
    lgo "$LF/A" "$ASHA" "$(_syCS SeaBrad72 4455)" 'go-act: comment' 'go-pr: 7'
    _trc="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --ref "$ASHA" 2>&1 )" && _trr=0 || _trr=$?
    if _o93ran; then _op323=0; fi
    [ "$_trr" = 0 ] && printf '%s' "$_trc" | grep -qF 'GO = forge comment 4455 by SeaBrad72 on PR #7'
  }
  _f_tr_comment_hostile() {
    mkledger "$1"
    lrec "$LF/A" "$ASHA" branch/trh --no-push
    lgo "$LF/A" "$ASHA" "$(_syCS "bad${_ihESC}x" 4455)" 'go-act: comment' 'go-pr: 7'
    _trc="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --ref "$ASHA" 2>&1 )" && _trr=0 || _trr=$?
    if _o93ran; then _op323=0; fi
    printf '%s' "$_trc" | grep -qF 'GO = forge comment 4455 by ? on PR #7' || return 1
    ! printf '%s' "$_trc" | LC_ALL=C grep -q "$_ihESC" || return 1
    # a fresh ledger: lgo appends its extra lines to the note it finds, so a second lgo on the first would stack a second go-act and go-pr
    mkledger "${1}b"
    lrec "$LF/A" "$ASHA" branch/trh2 --no-push
    lgo "$LF/A" "$ASHA" "$(_syCS 'bad_login' 4455)" 'go-act: comment' 'go-pr: 7'
    _trc="$( cd "$LF/A" && PROMOTION_NOTES_REF="$LR" $VSH "$VERIFY" trace --ref "$ASHA" 2>&1 )" || true
    printf '%s' "$_trc" | grep -qF 'GO = forge comment 4455 by ? on PR #7'
  }
  _j323 TR-COMMENT _f_tr_comment - "trace prints a comment note's act: GO = forge comment <id> by <login> on PR #<n>"
  _j323 TR-COMMENT-HOSTILE _f_tr_comment_hostile - "a login with a control byte, or outside the login charset, prints ? and no control byte reaches the terminal"

  # --- the identity notice (I7): typed path, origin sets GO_ACT, --go-by not a GO_GIVERS login -> one NOTICE line, rc unchanged ---
  _f_id_notice() {
    mkledger "$1"
    _gc_dial "MERGE_RELATIONSHIP=team${_gcNL}GO_ACT=review${_gcNL}GO_GIVERS=owner-x" || return 1
    _rir "$LF/A" "$ASHA" branch/idn "$_riX" --go-by "somebody-else"
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && _ri_said "record: NOTICE — --go-by 'somebody-else' is not a GO_GIVERS login (SWAS-1351)" && rnote "$LF" "$ASHA"
  }
  _f_id_ok() {   # a listed giver draws no notice; neither does a typed record under no dial at all
    mkledger "$1"
    _gc_dial "MERGE_RELATIONSHIP=team${_gcNL}GO_ACT=review${_gcNL}GO_GIVERS=owner-x" || return 1
    _rir "$LF/A" "$ASHA" branch/ido "$_riX" --go-by "owner-x"
    if _o93ran; then _op323=0; fi
    [ "$LRC" = 0 ] && ! _ri_said "NOTICE" && rnote "$LF" "$ASHA"
  }
  _j323 ID-NOTICE _f_id_notice - "typed design GO, origin sets GO_ACT, --go-by is not a GO_GIVERS login: the NOTICE line is printed on stderr and the record is still written, rc 0"
  _j323 ID-OK _f_id_ok - "a --go-by that is a GO_GIVERS login prints no notice"

  # ===== SWAS-1292 P4a-2 (B1), cells PV2-0..PV2-12: the two roots (KIT_ROOT is the kit the script belongs to, ROOT the repo it acts on), and the ledger
  # remedy that reads the mode LOCALLY (pv_cm_mode: the clone's last fetch, no network). Each cell runs a COPY of the scripts dir (pv_mkscripts: a stub
  # lib answering adopted or contributor-definite; the fixture-only URL relaxation) by ABSOLUTE path from a separate fixture clone that has no scripts/.
  # The remedy is reached by an errata GO whose design GO is not in the local ledger, under --no-push (the only path that prints it). Hand mutants for the
  # three kit reads that need a forge (land's A9 lib and tracker-read.sh, the preflight call) are the conductor's (plan section 8).
  # P2 is the PHYSICAL path (pwd -P): the gate resolves KIT_ROOT with cd -P, so a fixture under a symlinked temp dir (macOS /var -> /private/var) must name it the same way.
  mkdir -p "$D/pv2"; P2="$(cd -P -- "$D/pv2" && pwd -P)"; P2A=""; P2OUT=""; P2RC=0
  p2_t() { _p2l="$1"; shift; if "$@"; then echo "PASS: $_p2l"; else echo "FAIL: $_p2l"; st=1; fi; }
  p2_not() { ! "$@"; }
  p2_line() { printf '%s\n' "$P2OUT" | grep -qxF -- "$1"; }       # the output holds this exact line
  p2_sub() { printf '%s\n' "$P2OUT" | grep -qF -- "$1"; }          # the output holds this text
  p2_repo() {   # <dir>: one commit that adds a design file and its errata file (the record's approved commit is the repo's HEAD)
    rm -rf "$1"; mkdir -p "$1/docs/architecture"
    ( set -e; cd "$1"; git init -q; git config user.email t@e; git config user.name t; git config commit.gpgsign false
      printf '# design\n' > docs/architecture/x-design.md; printf '# errata\n' > docs/architecture/x-errata.md
      git add . ; git commit -qm c1 ) > /dev/null 2>&1
  }
  p2_errata() {   # <repo> <kit scripts dir> [NAME=value ...]: an errata GO under --no-push; sets P2OUT (stdout+stderr) and P2RC
    _p2r="$1"; _p2k="$2"; shift 2
    P2A="$(git -C "$_p2r" rev-parse HEAD)"; P2RC=0
    P2OUT="$( cd "$_p2r" && env "$@" $VSH "$_p2k/promotion-verify.sh" record --approved-sha "$P2A" --approved-by tester --gate design --rung integration \
      --class ordinary --scope branch/pv2 --token "GO: errata" --basis docs/architecture/x-errata.md --no-push 2>&1 )" || P2RC=$?
  }
  p2_plain() {   # <repo> <kit scripts dir> [--no-push]: a release-candidate GO (reaches no remedy)
    _p2r="$1"; _p2k="$2"; P2A="$(git -C "$_p2r" rev-parse HEAD)"; P2RC=0
    P2OUT="$( cd "$_p2r" && $VSH "$_p2k/promotion-verify.sh" record --approved-sha "$P2A" --approved-by tester --gate release-candidate --rung rc \
      --class Ordinary --scope "PR #999" --token "GO: merge #999 at $P2A" --basis "reviewer APPROVE" ${3-} 2>&1 )" || P2RC=$?
  }
  p2_countlib() {   # <kit dir> <calls file>: the local reading replaced by a stub that logs each call and answers contributor definite
    _p2lib="$1/scripts/kit-mode-lib.sh"
    sed "s|^KIT_MODE_LOCAL_FN=kit_mode_local .*|KIT_MODE_LOCAL_FN=p2_local_stub; p2_local_stub() { echo called >> \"$2\"; echo 'contributor definite'; return 1; }|" "$_p2lib" > "$_p2lib.new" \
      && ! cmp -s "$_p2lib" "$_p2lib.new" && mv "$_p2lib.new" "$_p2lib"
  }
  p2_hrun() {   # <repo> <kit dir> <shell code>: the code runs after the script's functions are defined (its dispatch cut off), $0 = the kit's own script
    ( cd "$1" && $VSH -c ". \"\$1\"; $3" "$2/scripts/promotion-verify.sh" "$2/scripts/pv-harness.sh" ) 2>&1
  }
  p2_n() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
  p2_head() { git -C "$1" symbolic-ref "refs/remotes/$2/HEAD" "refs/remotes/$2/main"; }   # <repo> <remote>: record the remote's default branch, as a clone (or set-head) does
  # the kits: adopted (kA), a path with a space (kS), contributor (kC), counting contributor (kN) for the cells that must see how often the reading ran
  pv_mkscripts "$PV_REAL" "$P2/kA" adopted || { echo "FAIL: PV2: kit kA"; st=1; }
  pv_mkscripts "$PV_REAL" "$P2/k s'p" adopted || { echo "FAIL: PV2: kit kS"; st=1; }
  pv_mkscripts "$PV_REAL" "$P2/kC" contributor-definite || { echo "FAIL: PV2: kit kC"; st=1; }
  pv_mkscripts "$PV_REAL" "$P2/kN" contributor-definite || { echo "FAIL: PV2: kit kN"; st=1; }
  pv_mkscripts "$PV_REAL" "$P2/kB" adopted || { echo "FAIL: PV2: kit kB"; st=1; }   # kB: adopted, its conformance/ replaced by a stub (PV2-2)
  if p2_countlib "$P2/kN" "$P2/kN.calls" && [ -f "$P2/kN/scripts/kit-mode-lib.sh" ] && ! cmp -s "$PV_REAL/kit-mode-lib.sh" "$P2/kN/scripts/kit-mode-lib.sh" \
     && sed '/^cmd="/,$d' "$P2/kB/scripts/promotion-verify.sh" > "$P2/kB/scripts/pv-harness.sh" && grep -q '^pv_cm_mode() {' "$P2/kB/scripts/pv-harness.sh" \
     && sed '/^cmd="/,$d' "$P2/kN/scripts/promotion-verify.sh" > "$P2/kN/scripts/pv-harness.sh" && grep -q '^pv_cm_mode() {' "$P2/kN/scripts/pv-harness.sh" \
     && sed '/^cmd="/,$d' "$P2/kA/scripts/promotion-verify.sh" > "$P2/kA/scripts/pv-harness.sh" && grep -q '^pv_cm_mode() {' "$P2/kA/scripts/pv-harness.sh" \
     && ! grep -q '^case "\$cmd" in' "$P2/kA/scripts/pv-harness.sh"; then echo "PASS: PV2-0 guard: the counting copy differs from the real lib; the harness copies have pv_cm_mode and no dispatch"
  else echo "FAIL: PV2-0 guard: the counting copy or a harness copy could not be made"; st=1; fi

  # PV2-1: from a clone with no scripts/, the remedy's sync line names THIS kit's script, absolute and single-quoted (a relative path, or the cwd's, kills it)
  p2_repo "$P2/c1" && git -C "$P2/c1" remote add origin "$P2/nowhere.git" && p2_head "$P2/c1" origin
  p2_errata "$P2/c1" "$P2/kA/scripts"
  p2_t "PV2-1: the sync line is absolute and quoted: sh '<kit>/scripts/promotion-verify.sh' sync (relative path kept would fail)" \
    p2_line "        sh '$P2/kA/scripts/promotion-verify.sh' sync"
  p2_t "PV2-1: the run was refused (rc 2)" test "$P2RC" = 2
  p2_errata "$P2/c1" "$P2/k s'p/scripts"
  p2_t "PV2-1b: a kit path holding a space and a quote is quoted whole, the quote escaped as '\\''" \
    p2_line "        sh '$P2/k s'\\''p/scripts/promotion-verify.sh' sync"

  # PV2-2: a kit-code read resolves under KIT_ROOT when the cwd's repo lacks the file. pv_tracker_backend reads conformance/backlog-lib.sh: the kit holds a stub that
  # names a backend, the repo has no conformance/ at all (a read left on ROOT finds nothing and prints nothing). land's A9 reads and the preflight call need a forge: by hand.
  rm -rf "$P2/kB/conformance"; mkdir -p "$P2/kB/conformance"; printf 'seam_backend() { echo jira; }\n' > "$P2/kB/conformance/backlog-lib.sh"
  p2_repo "$P2/c2"
  P2OUT="$(p2_hrun "$P2/c2" "$P2/kB" 'pv_tracker_backend')"
  p2_t "PV2-2: pv_tracker_backend reads the kit's backlog-lib.sh (KIT_ROOT), not the repo's (a read left on ROOT would print nothing)" test "$P2OUT" = jira
  P2OUT="$(p2_hrun "$P2/c2" "$P2/kB" 'printf "%s|%s\n" "$KIT_ROOT" "$ROOT"')"
  p2_t "PV2-2: KIT_ROOT is the kit copy and ROOT is the repo, two different directories" test "$P2OUT" = "$P2/kB|$(cd "$P2/c2" && git rev-parse --show-toplevel)"

  # PV2-3: a plain record --no-push that reaches no remedy never reads the mode (the counting stub would log a call); a call made eagerly kills it
  # c3 has a remote (as c4 does): without one pv_cm_mode returns before the reading, so an eager call would log nothing and the mutant would live
  p2_repo "$P2/c3" && git -C "$P2/c3" remote add origin "$P2/nowhere.git"; rm -f "$P2/kN.calls"
  p2_plain "$P2/c3" "$P2/kN/scripts" --no-push
  p2_t "PV2-3: a plain record --no-push succeeds (rc 0) and the local reading was never called" sh -c "[ '$P2RC' = 0 ] && [ ! -e '$P2/kN.calls' ]"

  # PV2-4: the errata path has two consumers (the lead line and the remedy): one reading, however many consumers
  p2_repo "$P2/c4" && git -C "$P2/c4" remote add origin "$P2/nowhere.git"; rm -f "$P2/kN.calls"
  p2_errata "$P2/c4" "$P2/kN/scripts"
  p2_t "PV2-4: two consumers in one run read the mode once (one logged call)" test "$(p2_n "$P2/kN.calls")" = 1
  rm -f "$P2/kN.calls"
  P2OUT="$(p2_hrun "$P2/c4" "$P2/kN" 'pv_cm_mode; pv_cm_mode; printf "%s %s\n" "$PV_CM_MODE" "$PV_CM_REMOTE"')"
  p2_t "PV2-4: pv_cm_mode called twice reads once (one logged call)" test "$(p2_n "$P2/kN.calls")" = 1
  p2_t "PV2-4: and the answer is the E1 map of the reading: contributor origin" test "$P2OUT" = "contributor origin"

  # PV2-5: contributor remedy: the one line (O1: says it is the last fetch), no remote named, no sync command, no fetch command, and no ls-remote of any remote
  p2_repo "$P2/c5" && git -C "$P2/c5" remote add team "$P2/nowhere.git" && p2_head "$P2/c5" team; rm -f "$P2/trace5"
  p2_errata "$P2/c5" "$P2/kC/scripts" "GIT_TRACE=$P2/trace5"
  P2OUT5="$P2OUT"
  p2_t "PV2-5: contributor: the I4 line, with the reading's provenance" \
    p2_line "        contributor mode: this clone's ledger is local (record runs --no-push, and sync is refused); record the parent design GO in this clone first. (local reading: from the last fetch)"
  p2_t "PV2-5: contributor: the lead line carries the reading's provenance too (R3)" \
    p2_line "record: an errata GO needs its design GO first (scope branch/pv2): none naming 'docs/architecture/x-design.md' is in the local ledger (--no-push reads only this clone's ledger). Nothing was written. (local reading: from the last fetch)"
  p2_t "PV2-5: contributor: no remote named, no sync or fetch command printed" sh -c "! printf '%s\n' \"\$1\" | grep -Ei -e 'team|origin|promotion-verify.sh|git fetch|ls-remote'" sh "$P2OUT"
  p2_t "PV2-5: contributor: git ran (the trace is not empty) and no ls-remote was run (origin probed in contributor mode would show)" \
    sh -c "[ -s '$P2/trace5' ] && ! grep -q 'ls-remote' '$P2/trace5'"

  # PV2-6: union remedy (the write remote cannot be read: pushDefault names no remote): the label and BOTH texts, nothing probed; treating union as contributor kills it
  p2_repo "$P2/c6" && git -C "$P2/c6" remote add origin "$P2/nowhere.git" && git -C "$P2/c6" config remote.pushDefault nosuch; rm -f "$P2/trace6"
  p2_errata "$P2/c6" "$P2/kA/scripts" "GIT_TRACE=$P2/trace6"
  p2_t "PV2-6: union: the label says the mode could not be read locally, from the last fetch, with the recovery line" p2_sub "the mode could not be read locally (from the last fetch: "
  p2_t "PV2-6: union: the contributor text is there" p2_sub "this clone's ledger is local (record runs --no-push, and sync is refused); record the parent design GO in this clone first."
  p2_t "PV2-6: union: today's fetch line and the absolute sync line are there too" sh -c "printf '%s\n' \"\$1\" | grep -qxF '        git fetch origin refs/notes/promotions:refs/notes/promotions' && printf '%s\n' \"\$1\" | grep -qxF \"        sh '$P2/kA/scripts/promotion-verify.sh' sync\"" sh "$P2OUT"
  p2_t "PV2-6: union probes nothing: the trace holds no ls-remote" sh -c "[ -s '$P2/trace6' ] && ! grep -q 'ls-remote' '$P2/trace6'"

  # PV2-7: adopted remedy: today's lines byte for byte, except the sync path; the lead line still names the one ls-remote
  p2_repo "$P2/c7" && git -C "$P2/c7" remote add origin "$P2/nowhere.git" && p2_head "$P2/c7" origin
  p2_errata "$P2/c7" "$P2/kA/scripts"
  p2_t "PV2-7: adopted: today's lead line, naming the one ls-remote" \
    p2_line "record: an errata GO needs its design GO first (scope branch/pv2): none naming 'docs/architecture/x-design.md' is in the local ledger, NOT FETCHED (--no-push fetches and writes nothing; one ls-remote reads origin's tip to choose the remedy). Nothing was written."
  p2_t "PV2-7: adopted: today's unreadable-state lines, the sync line absolute" sh -c "printf '%s\n' \"\$1\" | grep -qxF \"        the ledger's state against origin could not be read; one of these applies:\" \
    && printf '%s\n' \"\$1\" | grep -qxF \"        if your local ledger is absent, behind or equal to origin's, fetch it:\" \
    && printf '%s\n' \"\$1\" | grep -qxF '        git fetch origin refs/notes/promotions:refs/notes/promotions' \
    && printf '%s\n' \"\$1\" | grep -qxF \"        if your local ledger holds notes origin does not have, reconcile it:\" \
    && printf '%s\n' \"\$1\" | grep -qxF \"        sh '$P2/kA/scripts/promotion-verify.sh' sync\"" sh "$P2OUT"

  # PV2-8: nothing in the caller's environment moves the mode (SM-1's shape): the seams, PV_CM_MODE, PV_CM_DONE and PV_CM_REMOTE are ignored; the output equals PV2-5's
  p2_errata "$P2/c5" "$P2/kC/scripts" KIT_MODE_FN=p2_nope KIT_REMOTE_FN=p2_nope KIT_MODE_LOCAL_FN=p2_nope KIT_REMOTE_URL_FN=p2_nope PV_CM_MODE=adopted PV_CM_DONE=1 PV_CM_REMOTE=zzz
  p2_t "PV2-8: with the seams and the PV_CM_* variables set in the environment the output is the contributor output of PV2-5, byte for byte" test "$P2OUT" = "$P2OUT5"

  # PV2-9: pushDefault naming no remote -> union, no remote, and PV_CM_NOTE carries kit_remote's recovery line (the first line it printed)
  _p2note="$( . "$P2/kA/scripts/kit-mode-lib.sh"; kit_remote "$P2/c6" 2>&1 >/dev/null | sed -n '1p' )"
  P2OUT="$(p2_hrun "$P2/c6" "$P2/kA" 'pv_cm_mode; printf "%s|%s|%s\n" "$PV_CM_MODE" "$PV_CM_REMOTE" "$PV_CM_NOTE"')"
  p2_t "PV2-9: union, no remote, the note is kit_remote's recovery line (and not empty)" sh -c '[ -n "$2" ] && [ "$1" = "union||$2" ]' sh "$P2OUT" "$_p2note"

  # PV2-10: a remote name kit_remote_name_ok refuses (a double dot) -> union, the refusal line in the note, and no git call carries the name
  p2_repo "$P2/c10" && git -C "$P2/c10" config remote.a..b.url "$P2/nowhere.git" && git -C "$P2/c10" config remote.pushDefault a..b; rm -f "$P2/trace10"
  p2_errata "$P2/c10" "$P2/kA/scripts" "GIT_TRACE=$P2/trace10"
  p2_t "PV2-10: the refused name reads union (label printed, today's lines kept)" p2_sub "the mode could not be read locally (from the last fetch: "
  p2_t "PV2-10: the note is the name rule's line, never the name" sh -c "printf '%s\n' \"\$1\" | grep -q 'the write remote.s name is refused' && ! printf '%s\n' \"\$1\" | grep -qF 'a..b'" sh "$P2OUT"
  p2_t "PV2-10: no git call carried the refused name" sh -c "[ -s '$P2/trace10' ] && ! grep -qF 'a..b' '$P2/trace10'"

  # PV2-11: WITHOUT --no-push P3a's live judgement of origin is unchanged: status 12, the contributor sentence naming origin, and the local reading never runs
  p2_repo "$P2/c11"; git init -q --bare "$P2/o11.git" > /dev/null 2>&1; git -C "$P2/c11" remote add origin "$P2/o11.git"; rm -f "$P2/kN.calls"
  p2_plain "$P2/c11" "$P2/kN/scripts" ""
  p2_t "PV2-11: record without --no-push: status 12 and P3a's sentence about origin's default branch" sh -c "[ '$P2RC' = 12 ] && printf '%s\n' \"\$1\" | grep -qF \"origin's default branch does not carry the kit\"" sh "$P2OUT"
  p2_t "PV2-11: and no local reading was made" test ! -e "$P2/kN.calls"

  # PV2-12 (Designer ruling B, R2): a git init + remote add + fetch clone (the brownfield shape) has no <remote>/HEAD, so its local reading cannot name the mode:
  # the remedy prints BOTH texts, each labelled, plus the set-head cure, and the lead line follows the union wording. With the remote's HEAD recorded the same
  # clone reads adopted and prints neither the union nor the cure (so a cure printed always is killed too). ready stays fail-closed for P8 (kit_mode_local is unchanged).
  p2_repo "$P2/s12" && git clone -q --bare "$P2/s12" "$P2/o12.git" > /dev/null 2>&1
  p2_repo "$P2/c12" && git -C "$P2/c12" remote add origin "$P2/o12.git" && git -C "$P2/c12" fetch -q origin > /dev/null 2>&1
  git -C "$P2/c12" remote set-head origin -d > /dev/null 2>&1 || :   # git 2.48+ fetch creates <remote>/HEAD itself (followRemoteHEAD); the no-HEAD shape is set explicitly
  rm -f "$P2/trace12"
  p2_t "PV2-12: the fixture is the no-HEAD shape (fetched, origin/HEAD absent)" sh -c "[ -n \"\$(git -C '$P2/c12' for-each-ref refs/remotes/origin/)\" ] && ! git -C '$P2/c12' symbolic-ref -q refs/remotes/origin/HEAD >/dev/null"
  p2_errata "$P2/c12" "$P2/kA/scripts" "GIT_TRACE=$P2/trace12"
  p2_t "PV2-12: the lead line follows the union wording, with the reading's provenance" \
    p2_line "record: an errata GO needs its design GO first (scope branch/pv2): none naming 'docs/architecture/x-design.md' is in the local ledger, NOT FETCHED (--no-push fetches and writes nothing). Nothing was written. (local reading: from the last fetch)"
  p2_t "PV2-12: both labelled texts: the contributor text and the adopted texts (fetch and absolute sync lines)" sh -c "printf '%s\n' \"\$1\" | grep -qF 'if this is a contributor clone: this clone' && printf '%s\n' \"\$1\" | grep -qF 'if this repository adopted the kit and its ledger lives on origin:' && printf '%s\n' \"\$1\" | grep -qxF '        git fetch origin refs/notes/promotions:refs/notes/promotions' && printf '%s\n' \"\$1\" | grep -qxF \"        sh '$P2/kA/scripts/promotion-verify.sh' sync\"" sh "$P2OUT"
  p2_t "PV2-12: the cure line names the remote, single-quoted" \
    p2_line "        the remote's default branch is not recorded in this clone; to read the mode, run: git remote set-head 'origin' -a"
  p2_t "PV2-12: nothing was probed (no ls-remote in the trace)" sh -c "[ -s '$P2/trace12' ] && ! grep -q 'ls-remote' '$P2/trace12'"
  p2_head "$P2/c12" origin
  p2_errata "$P2/c12" "$P2/kA/scripts"
  p2_t "PV2-12: with the remote's HEAD recorded the same clone gets today's adopted lead and no cure line" sh -c "printf '%s\n' \"\$1\" | grep -qF 'one ls-remote reads origin' && ! printf '%s\n' \"\$1\" | grep -qF 'set-head'" sh "$P2OUT"

  # ===== SWAS-1331 P8 (A1), cells PV8-1..PV8-8 (plan PV-1..PV-7): `record --gate ready` is admitted for record only, in contributor mode only, with --no-push and
  # --scope PR-<digits>; land still refuses it (_pv_gate_ok is unchanged); and no forge-review read is made for it. Each cell runs on the real gate copy (the
  # contributor or adopted stub-lib kit, like PV2), then on a MUTANT copy whose marked line (MUT-PV-READY-*) is replaced; the cell must fail on the mutant.
  # The mode reading is the local one (pv_cm_mode): the remote "team" has its default branch recorded (p2_head) except where a cell says otherwise.
  # A stub gh on PATH logs every call and fails, so a forge read would show in $P8/gh.log.
  mkdir -p "$D/pv8/bin"; P8="$(cd -P -- "$D/pv8" && pwd -P)"; P8A=""; P8OUT=""; P8RC=0; P8GATE=ready
  { printf '#!/bin/sh\n'; printf 'printf "%%s\\n" "$*" >> "%s"\n' "$P8/gh.log"; printf 'exit 1\n'; } > "$P8/bin/gh"; chmod +x "$P8/bin/gh"; : > "$P8/gh.log"
  p8_harness() { sed '/^cmd="/,$d' "$1/scripts/promotion-verify.sh" > "$1/scripts/pv-harness.sh"; }   # <kit root>: the script's functions without its dispatch
  p8_kit() { pv_mkscripts "$PV_REAL" "$1" "$2" && p8_harness "$1"; }   # <kit root> <adopted|contributor-definite>
  p8_new() {   # <name> <head 1|0>: a fixture clone with the remote team; head 1 records the remote's default branch
    p2_repo "$P8/$1" && git -C "$P8/$1" remote add team "$P2/nowhere.git" || return 1
    if [ "$2" = 1 ]; then p2_head "$P8/$1" team; fi
  }
  p8_rec() {   # <repo> <kit root> <scope> [flags...]: record a ready GO (P8GATE says which gate) at the repo's HEAD; sets P8A, P8OUT (stdout+stderr), P8RC
    _p8r="$1"; _p8k="$2"; _p8s="$3"; shift 3
    P8A="$(git -C "$_p8r" rev-parse HEAD)"; P8RC=0
    P8OUT="$( cd "$_p8r" && PATH="$P8/bin:$PATH" $VSH "$_p8k/scripts/promotion-verify.sh" record --approved-sha "$P8A" --approved-by tester --gate "$P8GATE" \
      --rung integration --class ordinary --scope "$_p8s" --token "GO: ready" --go-by tester "$@" 2>&1 )" || P8RC=$?
  }
  p8_has() { git -C "$1" notes --ref=promotions show "$P8A" 2>/dev/null | grep -qxF "gate: $2"; }   # <repo> <gate>: the note on P8A holds a record of that gate
  p8_c1() {   # contributor + --no-push + PR-12: accepted, the note holds gate: ready
    p8_new "$2" 1 && p8_rec "$P8/$2" "$1" PR-12 --no-push && [ "$P8RC" = 0 ] && p8_has "$P8/$2" ready
  }
  p8_c2() {   # adopted mode: rc 2 and no note
    p8_new "$2" 1 && p8_rec "$P8/$2" "$1" PR-12 --no-push && [ "$P8RC" = 2 ] && ! p8_has "$P8/$2" ready
  }
  p8_c2b() {   # a contributor reading with no recorded default branch for the remote (PV_CM_NOHEAD=1) is not contributor: rc 2 and no note
    p8_new "$2" 0 && p8_rec "$P8/$2" "$1" PR-12 --no-push && [ "$P8RC" = 2 ] && ! p8_has "$P8/$2" ready
  }
  p8_c3() {   # no --no-push: rc 2 (the refusal comes before the live judgement, which would say 12) and no note
    p8_new "$2" 1 && p8_rec "$P8/$2" "$1" PR-12 && [ "$P8RC" = 2 ] && ! p8_has "$P8/$2" ready
  }
  p8_c4() {   # a scope of another shape: each rc 2, no note
    _p8n=0
    for _p8sc in branch/x 12 PR-12x PR-; do
      _p8n=$((_p8n + 1))
      p8_new "$2-$_p8n" 1 || return 1
      p8_rec "$P8/$2-$_p8n" "$1" "$_p8sc" --no-push
      [ "$P8RC" = 2 ] || return 1
      if p8_has "$P8/$2-$_p8n" ready; then return 1; fi
    done
    return 0
  }
  p8_c5() {   # land --gate ready fails and writes no note; _pv_gate_ok ready says no
    p8_new "$2" 1 || return 1
    P8A="$(git -C "$P8/$2" rev-parse HEAD)"; P8RC=0
    P8OUT="$( cd "$P8/$2" && PATH="$P8/bin:$PATH" $VSH "$1/scripts/promotion-verify.sh" land --ref 12 --merge-cmd "gh pr merge 12 --squash --match-head-commit $P8A" \
      --approved-sha "$P8A" --approved-by tester --gate ready --rung integration --class ordinary --scope PR-12 --token "GO: ready" --go-by tester 2>&1 )" || P8RC=$?
    [ "$P8RC" != 0 ] || return 1
    if p8_has "$P8/$2" ready; then return 1; fi
    _p8g="$(p2_hrun "$P8/$2" "$1" 'if _pv_gate_ok ready >/dev/null; then echo yes; else echo no; fi')"
    [ "$_p8g" = no ]
  }
  p8_c6() {   # no pulls/reviews or pr view call, and the label is not authenticated
    p8_new "$2" 1 || return 1
    : > "$P8/gh.log"
    p8_rec "$P8/$2" "$1" PR-12 --no-push
    [ "$P8RC" = 0 ] || return 1
    if grep -Eq 'pulls|reviews|pr view' "$P8/gh.log"; then return 1; fi
    if git -C "$P8/$2" notes --ref=promotions show "$P8A" | grep -q '^approved-by: .*authenticated'; then return 1; fi
    p8_has "$P8/$2" ready
  }
  p8_c7() {   # usage names the gate
    p8_new "$2" 1 || return 1
    P8OUT="$( cd "$P8/$2" && $VSH "$1/scripts/promotion-verify.sh" record 2>&1 )" || :
    printf '%s\n' "$P8OUT" | grep -qF 'ready (contributor mode only)'
  }
  p8_c7b() {   # the vocabulary refusal for --gate bogus names it
    p8_new "$2" 1 || return 1
    P8GATE=bogus; p8_rec "$P8/$2" "$1" PR-12 --no-push; P8GATE=ready
    [ "$P8RC" = 2 ] && printf '%s\n' "$P8OUT" | grep -qF "invalid --gate 'bogus'" && printf '%s\n' "$P8OUT" | grep -qF 'ready (contributor mode only)'
  }
  p8_c8() {   # a ready note and a merge note on one head both stay (only the same scope and gate supersede); a second ready record leaves two records
    p8_new "$2" 1 || return 1
    p8_rec "$P8/$2" "$1" PR-12 --no-push; [ "$P8RC" = 0 ] || return 1
    P8GATE=merge; p8_rec "$P8/$2" "$1" PR-12 --no-push; P8GATE=ready
    [ "$P8RC" = 0 ] || return 1
    p8_rec "$P8/$2" "$1" PR-12 --no-push; [ "$P8RC" = 0 ] || return 1
    p8_has "$P8/$2" ready && p8_has "$P8/$2" merge && [ "$(git -C "$P8/$2" notes --ref=promotions show "$P8A" | grep -c '^gate: ')" = 2 ]
  }
  p8_mut() {   # <label> <cell fn> <kit type> <sed script> <tag>: the cell on a mutant copy of the gate; the cell must fail there
    _p8m="$P8/mut-$5"
    if p8_kit "$_p8m" "$3" && sed "$4" "$_p8m/scripts/promotion-verify.sh" > "$_p8m/scripts/pv.new" && ! cmp -s "$_p8m/scripts/pv.new" "$_p8m/scripts/promotion-verify.sh" \
       && mv "$_p8m/scripts/pv.new" "$_p8m/scripts/promotion-verify.sh" && p8_harness "$_p8m"; then
      if "$2" "$_p8m" "m-$5"; then echo "FAIL: $1 (the mutant survived)"; st=1; else echo "PASS: $1 (the mutant is killed)"; fi
    else echo "FAIL: $1 (the mutant copy could not be made, or the sed changed nothing)"; st=1; fi
  }
  p8_kit "$P8/kC" contributor-definite || { echo "FAIL: PV8: kit kC"; st=1; }
  p8_kit "$P8/kA" adopted || { echo "FAIL: PV8: kit kA"; st=1; }
  p8_sed_adm='/MUT-PV-READY-ADMIT$/s/^.*$/    return 2/'
  p8_sed_mode='/MUT-PV-READY-MODE$/s/^.*$/  :/'
  p8_sed_nopush='/MUT-PV-READY-NOPUSH$/s/^.*$/  :/'
  p8_sed_scope='/MUT-PV-READY-SCOPE$/s/^.*$/  :/'
  p8_sed_upg='/MUT-PV-READY-UPGRADE$/s/ && \[ "\$gate" != ready ]//'
  p8_sed_gateok='s/^    design|plan|governance|merge|release-candidate)$/    design|plan|governance|merge|release-candidate|ready)/'

  p2_t "PV8-1 (plan PV-1..7's admitted case): record --gate ready --no-push --scope PR-12 in a contributor clone is accepted and the note holds gate: ready" p8_c1 "$P8/kC" r1
  p8_mut "PV8-1m: with the admission refusing every ready, the accepted case reds (MUT-PV-READY-ADMIT)" p8_c1 contributor-definite "$p8_sed_adm" adm
  p2_t "PV8-2 (plan PV-5): in an adopted clone ready is refused rc 2 with no note" p8_c2 "$P8/kA" r2
  p8_mut "PV8-2m: with the mode test removed, an adopted clone is admitted (MUT-PV-READY-MODE)" p8_c2 adopted "$p8_sed_mode" mode
  p2_t "PV8-2b (plan PV-5): a contributor reading with no recorded default branch (NOHEAD) is refused rc 2 with no note" p8_c2b "$P8/kC" r2b
  p8_mut "PV8-2bm: with the mode test removed, the NOHEAD clone is admitted (MUT-PV-READY-MODE)" p8_c2b contributor-definite "$p8_sed_mode" modeb
  p2_t "PV8-3 (plan PV-4): without --no-push ready is refused rc 2 (not the live judgement's 12), no note" p8_c3 "$P8/kC" r3
  p8_mut "PV8-3m: with the --no-push test removed, the run reaches the live judgement (rc 12) (MUT-PV-READY-NOPUSH)" p8_c3 contributor-definite "$p8_sed_nopush" nopush
  p2_t "PV8-4 (plan PV-3): scopes branch/x, 12, PR-12x and PR- are each refused rc 2 with no note" p8_c4 "$P8/kC" r4
  p8_mut "PV8-4m: with the scope test removed, a scope of another shape is admitted (MUT-PV-READY-SCOPE)" p8_c4 contributor-definite "$p8_sed_scope" scope
  p2_t "PV8-5 (plan PV-1): land --gate ready fails with no note, and _pv_gate_ok ready says no" p8_c5 "$P8/kA" r5
  p8_mut "PV8-5m: with ready added to _pv_gate_ok's list, _pv_gate_ok ready says yes and the cell reds" p8_c5 adopted "$p8_sed_gateok" gateok
  p2_t "PV8-6 (plan PV-2): record --gate ready makes no pulls, reviews or pr view call (a stub gh logs every call) and the label is not authenticated" p8_c6 "$P8/kC" r6
  p8_mut "PV8-6m: with the forge-review skip dropped, the reviews read is made and the cell reds (MUT-PV-READY-UPGRADE)" p8_c6 contributor-definite "$p8_sed_upg" upg
  p2_t "PV8-7 (plan PV-6): the usage text names ready (contributor mode only)" p8_c7 "$P8/kC" r7
  p2_t "PV8-7b (plan PV-6): the vocabulary refusal for --gate bogus names ready (contributor mode only)" p8_c7b "$P8/kC" r7b
  p2_t "PV8-8 (plan PV-7): a ready note and a merge note on one head both stay; a second ready record supersedes only the first (real gate only, no mutant)" p8_c8 "$P8/kC" r8

  # FXS: the skip count is load-bearing. A skip call raises it by exactly one, and the note carries the number (0 prints as "0 SKIPPED").
  _fxs0="$FX_SKIPS"; fx_skip "FXS-probe" >/dev/null; _fxs1="$FX_SKIPS"; FX_SKIPS="$_fxs0"
  if [ "$_fxs1" = "$((_fxs0 + 1))" ] && [ "$(fx_skip_note 3)" = "(3 SKIPPED: not a kit tree, counted per skip line above)" ] \
     && fx_skip_note 0 | grep -qF "0 SKIPPED"; then echo "PASS: FXS: a skip is counted once and the summary note carries the count"
  else echo "FAIL: FXS: skip count $_fxs0 -> $_fxs1, note '$(fx_skip_note 3)'"; st=1; fi
  # FXS-kit: a kit tree never skips. The judge kills the mutant (a skip forced on a kit tree) and spares an adopter tree.
  fx_skip_ok() { [ "$1" != "1 1" ] || [ "$2" = 0 ]; }
  if fx_skip_ok "1 1" 0 && ! fx_skip_ok "1 1" 2 && fx_skip_ok "0 0" 2; then echo "PASS: FXS-kit: the judge kills a skip forced on a kit tree and allows an adopter tree's"
  else echo "FAIL: FXS-kit: the judge does not separate a kit tree's skips from an adopter tree's"; st=1; fi
  if fx_skip_ok "$(fx_facts "$FX_OWN")" "$FX_SKIPS"; then echo "PASS: FXS-kit: this tree skipped $FX_SKIPS cell group(s) and reads $FX_KIND"
  else echo "FAIL: FXS-kit: a KIT tree skipped $FX_SKIPS cell group(s)"; st=1; fi

  if [ "$st" = 0 ]; then
    echo "OK: promotion-verify-wired selftest [producer shell: $VSH] $(fx_skip_note "$FX_SKIPS") (fixture left in $D)"
  else
    echo "FAIL: promotion-verify-wired selftest [producer shell: $VSH] $(fx_skip_note "$FX_SKIPS") (fixture left in $D)"
  fi
  return $st
}

case "${1:-}" in
  --selftest) selftest; exit $? ;;
  "") [ -f "$VERIFY" ] || { echo "FAIL: missing producer $VERIFY"; exit 1; }
      echo "OK: promotion-verify producer present ($VERIFY)"; exit 0 ;;
  *) echo "usage: promotion-verify-wired.sh [--selftest]" >&2; exit 2 ;;
esac
