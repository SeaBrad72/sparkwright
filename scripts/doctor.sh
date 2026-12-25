#!/bin/sh
# doctor.sh — adopter-facing POSTURE report. Composes existing conformance checks into one
# "am I conformant + have I drifted?" summary. Automates the *mechanizable* half of
# docs/operations/drift-self-check.md (axes D claim-integrity + E git ground-truth).
#
# Four posture dimensions:
#   conformance [GATING]   — sh conformance/verify.sh
#   claims      [GATING]   — sh conformance/claims-registry.sh (kit-self: N/A on an adopter tree, see below)
#   git         [ADVISORY] — branch, dirty-tree, tag alignment on the kit's own tree · live-guard lag (relative to the last git fetch) (WARN-only; never hard-fails alone)
#   kit-update  [ADVISORY] — is the kit you ADOPTED behind the current release? (conformance/kit-current.sh)
#
# WHY kit-update IS HERE (P1.2/T7). The kit's own recurring failure — its board calls it KW21 — is a
# capability that is built, conformance-checked, and INVISIBLE IN PRACTICE. P1.2 built an updater; an
# updater nobody is ever PROMPTED to run IS that failure. doctor is the adopter's decision point: the
# moment they are already asking "what is my posture?". So the answer to "you are three releases behind,
# and here is what it would cost to move" belongs HERE and nowhere else.
# It is ADVISORY on purpose, and both halves matter: BEING BEHIND IS NOT A DEFECT (a pinned project is a
# legitimate choice, so this can never fail a build — a gate that cried wolf on the happy path would be
# ignored within a month), and an UP-TO-DATE ADOPTER IS NEVER NAGGED (one quiet OK line).
#
# Exit policy (mirrors verify.sh):
#   exit 1  — a GATING dimension FAILs, or UNVERIFIED when --require/CI
#   exit 0  — PASS or WARN (git advisory warnings do not cause exit 1)
#
# Usage: sh scripts/doctor.sh [--require] [--full] [--quick] | --as agent | --boundary | --selftest
#        sh scripts/doctor.sh --target <abs path to a team clone's top level> [--quick]   (SWAS-1292 P4a-2)
#   --target    a contributor-mode report on a team's clone: a `mode:` line under POSTURE; the git row (branch, dirty tree) reads that clone, behind the same fail-closed plants gate run from inside it;
#               kit-update and the live-guard lag stay on the kit root; conformance and claims read UNVERIFIED and tags, forge identity, branch protection, merge relationship and the tracker read
#               "not run (contributor mode)". Refused with --require, --full, --as agent and --boundary (rc 2: conformance is not graded on a target repo); an adopted target is refused (rc 2). One bounded
#               mode probe of the team's write remote is the only new network read (scripts/kit-mode-lib.sh's budget). Without --target nothing here runs and the output is unchanged.
#   --boundary: the agent-boundary STATIC leg (SWAS-355): hands over to scripts/doctor-boundary.sh, which reads settings only and writes nothing.
#   --quick     skip conformance and claims (both read UNVERIFIED, never a pass; Overall is WARN, or FAIL under --require/CI); refused with --full and --as agent.
#   Progress: stderr only ("doctor [k/N] ...", "row i/T ...", an upfront estimate); stdout is unchanged. See docs/operations/doctor.md.
#   --as agent  the forge-identity check ONLY (SWAS-124): exit 1 when the login gh resolves holds admin or maintain on origin's
#               repo, or when that cannot be read (fail-closed) or gh is missing; 0 on push; 2 on a usage error or when the check cannot
#               be run (no forge adapter, a push URL naming another repo, a 403 App/CI token: UNVERIFIED, never 1). The default run adds one advisory `forge identity:` line, never a verdict; for an admin or maintain login that line adds one warn only where a ratification seat is declared in .kit/ratification-seats.conf, and is an INFO line (no warn) otherwise.
# POSIX sh; dash-clean.
# What it changes: Read-only — composes conformance + claims checks into a posture report; mutates nothing.
# Network (measured, SWAS-117 D5): doctor already reaches the network once, in the kit-update dimension (conformance/kit-current.sh
# runs `git ls-remote --tags` against the release source). It now also makes up to TWO bounded reads of the tracker (the
# identity and the permissions of the credential, each one attempt, 5s connect, 10s max) when a Jira credential is present.
# Those reads SEND THE CREDENTIAL to the conf's base_url (S-L3); doctor does not compare that host to any pin.
# Forge identity (SWAS-124): a default run makes two `gh api` reads (user, then the repository's permissions) and `--as agent` a third
# (`-i user`, for the token-expiry header), to github.com only (host-gated on origin's literal host, so an SSH host alias reports no
# adapter), sending gh's credential. Doctor stops each after 10 s (SWAS-1100); gh's own network timeouts also apply.
# Under --target (SWAS-1292 P4a-2) the forge, merge-relationship, branch-protection and tracker reads are not made at all; the one new read is a single kit_mode probe of the team's write remote (P3a's 8 s budget).
# Merge relationship and branch protection (SWAS-207b): two more INFO-only reads. The default run reads `.kit/dials.conf` and `CLAUDE.md`
# from origin's default branch with git (`ls-remote` against origin, run from `/` so this checkout's git config does not apply to it, and not at all while the checkout-git row has a finding; no forge call and no credential beyond git's own) to print the
# `merge relationship:` lines, and makes two more `gh api` reads (the default branch, then its protection) for the `branch protection:`
# line. When origin's default branch reads solo, the merge-relationship line is followed by the handover line (SWAS-901: from the declaring merge on the agent
# merges on the recorded GO and the owner's per-PR act is the GO only; the merge verbs print the same words; the protection line, from the SAME body, adds an INFO line when
# a solo tree still requires one approval, since the agent then cannot merge). The two merge-relationship lines never warn, fail or change the exit code. The protection line reads the SAME protection body (no new
# call) and WARNs, naming the setting, when `dismiss_stale_reviews` is not true (SWAS-361, 352g F11): a push after approval then keeps the approval.
# Guardrails: exit 1 when a GATING dimension FAILs or is UNVERIFIED under --require/CI; the git dimension is advisory (WARN-only, never hard-fails alone).
set -eu
cd "$(dirname "$0")/.."

# SWAS-945: the forge reads (_fg_identity and the lines after it) set their own trust store inside the macOS agent sandbox (scripts/gh-tls.sh; one probe, in the
# parent shell, right before the first gh call in _fg_identity). We are in the tree root here. A missing library means no probe: today's behaviour.
_dr_ghtls=scripts/gh-tls.sh
# shellcheck source=scripts/gh-tls.sh
if [ -f "$_dr_ghtls" ]; then . "$_dr_ghtls"; fi

# SWAS-1488 n-1: the work-tree guard fault row. The user-level launcher writes its faults to <passwd home>/.sparkwright/trust/<key>/launcher-fault.log
# (<key> = the sha256 of the physical top, kit-trust.sh's kt_key). A non-empty log prints its LAST line (control bytes dropped); an absent or empty
# one prints nothing. Arguments: <home> <top>; the home is the passwd entry's (never the environment's), passed in so a cell can use a fixture.
# Run from the tree root (this script's cwd); kit-trust.sh is read in a subshell, so none of its settings reach this shell. Always returns 0.
_wtg_fault_row() {
  [ -n "${1:-}" ] && [ -n "${2:-}" ] && [ -f scripts/kit-trust.sh ] || return 0
  _wtg_k=$( { . ./scripts/kit-trust.sh && kt_key "$2"; } 2>/dev/null ) || return 0
  [ -n "$_wtg_k" ] || return 0
  _wtg_f=$1/.sparkwright/trust/$_wtg_k/launcher-fault.log
  [ -s "$_wtg_f" ] || return 0
  _wtg_l=$(tail -n 1 "$_wtg_f" 2>/dev/null | LC_ALL=C tr -d '\000-\037\177') || return 0
  [ -n "$_wtg_l" ] || return 0
  printf 'work-tree guard fault: %s (the accepted guard is judging; a person switches back to an accepted branch)\n' "$_wtg_l"
  return 0
}

if [ "${1:-}" = "--selftest" ]; then
  # Verify the render contract using LIGHTWEIGHT STUBS — no real conformance/
  # claims scripts are invoked. 'true' always exits 0 (PASS); 'false' always
  # exits 1 (FAIL). Both are POSIX built-ins, so the selftest is fast and
  # deterministic regardless of repo state.
  sfail=0
  # Hermetic: an exported kill-switch in the developer's shell must not move any cell (the cells that need it set it themselves).
  unset KIT_GUARD_SELFEDIT

  # — SWAS-1488 n-1: the work-tree guard fault row (the launcher's fault log under a fixture home; the function takes the home as an argument) ——
  if [ -f scripts/kit-trust.sh ]; then
    _wt_d=$(mktemp -d); _wt_top=$_wt_d/top; mkdir -p "$_wt_top" "$_wt_d/home"
    _wt_top=$(cd "$_wt_top" && pwd -P)
    _wt_k=$( . ./scripts/kit-trust.sh && kt_key "$_wt_top" )
    _wt_t=$_wt_d/home/.sparkwright/trust/$_wt_k; mkdir -p "$_wt_t"
    _wt_o=$(_wtg_fault_row "$_wt_d/home" "$_wt_top")
    [ -z "$_wt_o" ] || { echo "doctor --selftest: FAIL (a fault row printed with no launcher-fault.log)"; sfail=1; }
    : > "$_wt_t/launcher-fault.log"
    _wt_o=$(_wtg_fault_row "$_wt_d/home" "$_wt_top")
    [ -z "$_wt_o" ] || { echo "doctor --selftest: FAIL (a fault row printed for an empty launcher-fault.log)"; sfail=1; }
    printf '1 PreToolUse first fault\n2 PreToolUse the guard exited 1\n' > "$_wt_t/launcher-fault.log"
    _wt_o=$(_wtg_fault_row "$_wt_d/home" "$_wt_top")
    [ "$_wt_o" = 'work-tree guard fault: 2 PreToolUse the guard exited 1 (the accepted guard is judging; a person switches back to an accepted branch)' ] \
      || { echo "doctor --selftest: FAIL (the fault row is not the log's last line in the contract wording: $_wt_o)"; sfail=1; }
    _wt_o=$(_wtg_fault_row "$_wt_d/home" "$_wt_d")
    [ -z "$_wt_o" ] || { echo "doctor --selftest: FAIL (the fault row read another repository's log)"; sfail=1; }
    rm -rf "$_wt_d"
  fi

  # — render contract (6 required sections/labels) ——————————————————————————
  out=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$out" | grep -q "POSTURE"             || { echo "doctor --selftest: FAIL (no POSTURE section)"; sfail=1; }
  printf '%s\n' "$out" | grep -q "conformance"         || { echo "doctor --selftest: FAIL (no conformance dimension)"; sfail=1; }
  printf '%s\n' "$out" | grep -q "claims"              || { echo "doctor --selftest: FAIL (no claims dimension)"; sfail=1; }
  printf '%s\n' "$out" | grep -qE 'git[[:space:]]+(OK|WARN)' || { echo "doctor --selftest: FAIL (no git dimension row)"; sfail=1; }
  printf '%s\n' "$out" | grep -qE 'kit-update[[:space:]]+(OK|WARN|N/A)' || { echo "doctor --selftest: FAIL (no kit-update dimension row)"; sfail=1; }
  printf '%s\n' "$out" | grep -q "Overall:"            || { echo "doctor --selftest: FAIL (no Overall verdict)"; sfail=1; }
  printf '%s\n' "$out" | grep -q "drift-self-check.md" || { echo "doctor --selftest: FAIL (no drift-self-check.md footer)"; sfail=1; }

  # — T7 SURFACING: the kit-update dimension, driven by STUBS (no network, no fixtures — the real
  #   behaviour is proven in conformance/kit-current.sh --selftest; what is proven HERE is that doctor
  #   RENDERS each of its answers, and renders them DIFFERENTLY). Each stub exits with the rc the real
  #   check would, and prints the line it would print.
  #
  #   THE STUBS ARE FILES, not `sh -c '...'` strings. DOCTOR_*_CMD is invoked UNQUOTED (deliberately — it
  #   is how `true`/`false` above work), so the shell WORD-SPLITS it and quoting inside the string is not
  #   honoured: an `sh -c 'echo "a b"; exit 1'` stub arrives shredded into words and never runs. A stub
  #   file invoked as `sh <path>` is two words, so it survives the split intact. (Found the hard way.)
  stubd=$(mktemp -d)
  mkstub() {  # <name> <rc> <first-line>
    printf '#!/bin/sh\necho "%s"\nexit %s\n' "$3" "$2" > "$stubd/$1"
  }
  mkstub behind 1 "kit-current: BEHIND — your kit-base is v1.0.0; the current release is v2.0.0."
  mkstub uptodate 0 "kit-current: OK — up to date (kit-base v2.0.0 == the current release v2.0.0)."
  mkstub na 3 "kit-current: N/A — not an adopted tree (no kit-base branch)."
  mkstub unver 2 "kit-current: UNVERIFIED — could not read a release tag from the kit source."

  #   1. BEHIND -> the adopter is TOLD, and told WHAT TO RUN. This is the whole slice. A doctor that
  #      swallowed a BEHIND would be the KW21 failure recurring inside the very fix for it.
  behind_stub="sh $stubd/behind"
  bout=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD="$behind_stub" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$bout" | grep -qE 'kit-update[[:space:]]+WARN' || { echo "doctor --selftest: FAIL (a BEHIND kit did not surface as a kit-update WARN)"; sfail=1; }
  printf '%s\n' "$bout" | grep -q 'v1.0.0'          || { echo "doctor --selftest: FAIL (BEHIND row does not name the adopted version)"; sfail=1; }
  printf '%s\n' "$bout" | grep -q 'kit-update.sh'   || { echo "doctor --selftest: FAIL (BEHIND row does not name the command to run)"; sfail=1; }
  #   ...and it must NOT fail their build. Being behind is a choice, not a defect.
  brc=0
  DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD="$behind_stub" sh "$0" --selftest-e2e >/dev/null 2>&1 || brc=$?
  [ "$brc" = "0" ] || { echo "doctor --selftest: FAIL (a BEHIND kit set exit $brc — the dimension is ADVISORY and must never gate)"; sfail=1; }

  #   2. NO FALSE ALARM — equally load-bearing. An up-to-date adopter gets OK, and the word 'BEHIND'
  #      appears NOWHERE. A tool that cries wolf destroys the trust it exists to create.
  ok_stub="sh $stubd/uptodate"
  oout=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD="$ok_stub" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$oout" | grep -qE 'kit-update[[:space:]]+OK' || { echo "doctor --selftest: FAIL (an up-to-date kit did not render OK)"; sfail=1; }
  printf '%s\n' "$oout" | grep -qi 'BEHIND' && { echo "doctor --selftest: FAIL (an up-to-date adopter was told it was BEHIND — doctor cries wolf)"; sfail=1; } || true

  #   3. N/A WITH A REASON, never a silent skip and never a false OK. rc 3 (not an adopted tree) must
  #      render N/A — and must NOT inflate the verdict (an inapplicable check is not a warning).
  na_stub="sh $stubd/na"
  nout=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD="$na_stub" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$nout" | grep -qE 'kit-update[[:space:]]+N/A' || { echo "doctor --selftest: FAIL (rc 3 did not render an N/A row)"; sfail=1; }
  printf '%s\n' "$nout" | grep -q 'no kit-base'  || { echo "doctor --selftest: FAIL (the N/A row does not carry the check's REASON — a silent skip)"; sfail=1; }
  printf '%s\n' "$nout" | grep -qE 'kit-update[[:space:]]+OK' && { echo "doctor --selftest: FAIL (an N/A tree was rendered as OK — a false green)"; sfail=1; } || true
  #   ...and a genuine N/A must NOT nag: no WARN row, and no "go run kit-update" advice line. NB this is
  #   asserted on the ROW, deliberately, and NOT on 'Overall:' — the git dimension warns independently
  #   (dirty tree, detached HEAD in CI), so an Overall assertion would be brittle AND, worse, VACUOUS
  #   whenever git had already saturated the verdict to WARN. The row is the observable contract.
  printf '%s\n' "$nout" | grep -qE 'kit-update[[:space:]]+WARN' && { echo "doctor --selftest: FAIL (an INAPPLICABLE check raised a WARN — the wolf-crying this avoids)"; sfail=1; } || true
  printf '%s\n' "$nout" | grep -q 'see the delta' && { echo "doctor --selftest: FAIL (an N/A tree was told to run kit-update)"; sfail=1; } || true

  #   4. UNVERIFIED (offline) must NEVER read as up-to-date. It is an unknown, and it is surfaced as one.
  un_stub="sh $stubd/unver"
  uout=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD="$un_stub" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$uout" | grep -qE 'kit-update[[:space:]]+N/A' || { echo "doctor --selftest: FAIL (UNVERIFIED did not render an N/A row)"; sfail=1; }
  printf '%s\n' "$uout" | grep -qE 'kit-update[[:space:]]+OK' && { echo "doctor --selftest: FAIL (an UNREACHABLE source rendered as OK — absence of evidence read as currency)"; sfail=1; } || true
  rm -rf "$stubd" 2>/dev/null || true

  # — exit logic: all-pass stubs → exit 0 ——————————————————————————————————
  DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh "$0" --selftest-e2e >/dev/null 2>&1
  _pass_rc=$?
  [ "$_pass_rc" = "0" ] || {
    echo "doctor --selftest: FAIL (all-pass stubs produced exit $_pass_rc, expected 0)"
    sfail=1
  }

  # — exit logic: verify FAIL stub → gate triggers → exit 1 ————————————————
  _fail_rc=0
  DOCTOR_VERIFY_CMD=false DOCTOR_CLAIMS_CMD=true sh "$0" --selftest-e2e >/dev/null 2>&1 || _fail_rc=$?
  [ "$_fail_rc" = "1" ] || {
    echo "doctor --selftest: FAIL (verify-fail stub produced exit $_fail_rc, expected 1)"
    sfail=1
  }

  # — T2a: --full output contains METRICS heading and non-gating label ———————
  full_out=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_NONVACUITY_CMD=true sh "$0" --selftest-e2e --full 2>&1) || true
  printf '%s\n' "$full_out" | grep -q "METRICS"              || { echo "doctor --selftest: FAIL (--full: no METRICS section)"; sfail=1; }
  printf '%s\n' "$full_out" | grep -q "does not affect exit" || { echo "doctor --selftest: FAIL (--full: no 'does not affect exit' label)"; sfail=1; }

  # — T2b: forced-failing metrics must NOT change the exit code —————————————
  posture_rc=0
  DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh "$0" --selftest-e2e >/dev/null 2>&1 || posture_rc=$?
  forced_rc=0
  DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_DORA_CMD=false DOCTOR_META_CONTROL_CMD=false DOCTOR_NONVACUITY_CMD=false sh "$0" --selftest-e2e --full >/dev/null 2>&1 || forced_rc=$?
  [ "$forced_rc" = "$posture_rc" ] || {
    echo "doctor --selftest: FAIL (non-gating invariant broken: forced-failing metrics changed exit from $posture_rc to $forced_rc)"
    sfail=1
  }

  # — FLAG-NOT-ENV: a REAL run (no seam flag) IGNORES an ambient DOCTOR_*_CMD ————————————————
  # The DOCTOR_*_CMD injection seams are honored ONLY under the internal --selftest-e2e flag that THIS
  # selftest's child invocations pass. In an adopter's real `doctor` run the ambient environment must not
  # be able to redirect a check: `DOCTOR_KITCURRENT_CMD=true doctor` would otherwise render a clean OK
  # without ever running kit-current.sh — the KW21 failure recurring inside its own fix. A check the
  # environment can redirect is not a check. Marker technique (mirrors preflight's PREFLIGHT_GIT_VERSION_CMD
  # proof): point the seam at a command that touches a marker; in a REAL run the marker must NOT appear.
  # A SINGLE real invocation (no --selftest-e2e flag) with all three ambient seams pointed at distinct
  # markers: none may appear. The invocation targets an ISOLATED COPY of this script in a bare temp tree
  # with no conformance/ siblings — a faithful real run (SEAMS=0, no seam flag) that exercises the exact
  # seam-gating path, but whose dimensions fall to their cheap "not present" branch. That isolation is
  # load-bearing: a real doctor run in THIS tree invokes conformance/verify.sh (no caller of `doctor --selftest` is left under
  # verify.sh), and a marker run against the in-tree script would still run that whole aggregate.
  # Pre-fix the seams are honored (cheap `touch` stubs run); post-fix they are ignored. Either way: fast,
  # deterministic, no recursion.
  # HOME is redirected into the empty temp tree so the real ~/.claude/settings.json is NEVER read by this
  # marker run (the accretion reader resolves its user-global path under $HOME; hermeticity, design §5).
  _sd=$(mktemp -d); _rd=$(mktemp -d); mkdir -p "$_rd/scripts"; cp "$0" "$_rd/scripts/doctor.sh"
  HOME="$_rd" DOCTOR_KITCURRENT_CMD="touch $_sd/kc" DOCTOR_VERIFY_CMD="touch $_sd/vf" DOCTOR_CLAIMS_CMD="touch $_sd/cl" \
    sh "$_rd/scripts/doctor.sh" >/dev/null 2>&1 || true
  [ -e "$_sd/kc" ] && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_KITCURRENT_CMD was honored in a real run — env, not flag)"; sfail=1; } || true
  [ -e "$_sd/vf" ] && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_VERIFY_CMD was honored in a real run — env, not flag)"; sfail=1; } || true
  [ -e "$_sd/cl" ] && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_CLAIMS_CMD was honored in a real run — env, not flag)"; sfail=1; } || true
  rm -rf "$_sd" "$_rd" 2>/dev/null || true

  # — SWAS-168 silent-battery legs: the real conformance + claims calls announce themselves on STDERR
  #   (before the result row, never on stdout); the seam paths stay silent (keeps the e2e check non-vacuous).
  #   Same isolated-copy technique as above (no --selftest-e2e flag), with stub verify/claims that exit 0.
  _rd=$(mktemp -d); mkdir -p "$_rd/scripts" "$_rd/conformance"; cp "$0" "$_rd/scripts/doctor.sh"
  printf 'exit 0\n' > "$_rd/conformance/verify.sh"; printf 'exit 0\n' > "$_rd/conformance/claims-registry.sh"
  _bl='doctor: running the conformance battery (conformance/verify.sh)'
  _cl='doctor: checking the claims registry (conformance/claims-registry.sh)'
  printf 'exit 0\n' > "$_rd/conformance/non-vacuity.sh"
  # SWAS-199: claims is kit-self, so this leg plants a kit marker to keep testing the kit-tree path.
  mkdir -p "$_rd/docs"; : > "$_rd/docs/ROADMAP-KIT.md"
  _sout=$(cd "$_rd" && HOME="$_rd" GIT_CEILING_DIRECTORIES="$_rd" sh "$_rd/scripts/doctor.sh" 2>"$_rd/err" || true)
  _fout=$(cd "$_rd" && HOME="$_rd" GIT_CEILING_DIRECTORIES="$_rd" sh "$_rd/scripts/doctor.sh" --full 2>"$_rd/err2" || true)
  _both=$(cd "$_rd" && HOME="$_rd" GIT_CEILING_DIRECTORIES="$_rd" sh "$_rd/scripts/doctor.sh" 2>&1 || true)
  _bn=$(printf '%s\n' "$_both" | grep -n "$_bl" | head -1 | cut -d: -f1)
  _cn=$(printf '%s\n' "$_both" | grep -n "$_cl" | head -1 | cut -d: -f1)
  _rn=$(printf '%s\n' "$_both" | grep -nE '^  conformance[[:space:]]' | head -1 | cut -d: -f1)
  _kn=$(printf '%s\n' "$_both" | grep -nE '^  claims[[:space:]]' | head -1 | cut -d: -f1)
  { grep -qF "$_bl" "$_rd/err" && ! printf '%s\n' "$_sout" | grep -qF "$_bl" \
    && [ -n "$_bn" ] && [ -n "$_rn" ] && [ "$_bn" -lt "$_rn" ]; } \
    || { echo "doctor --selftest: FAIL (the conformance-battery progress line is missing, on stdout, or not before the conformance row)"; sfail=1; }
  { grep -qF "$_cl" "$_rd/err" && ! printf '%s\n' "$_sout" | grep -qF "$_cl" \
    && [ -n "$_cn" ] && [ -n "$_kn" ] && [ "$_cn" -lt "$_kn" ]; } \
    || { echo "doctor --selftest: FAIL (the claims-registry progress line is missing, on stdout, or not before the claims row)"; sfail=1; }
  _nl='doctor: running the non-vacuity sweep (conformance/non-vacuity.sh)'
  { grep -qF "$_nl" "$_rd/err2" && ! printf '%s\n' "$_fout" | grep -qF "$_nl"; } \
    || { echo "doctor --selftest: FAIL (the --full non-vacuity progress line is missing from stderr or leaked onto stdout)"; sfail=1; }
  _seam=$(cd "$_rd" && HOME="$_rd" GIT_CEILING_DIRECTORIES="$_rd" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh "$_rd/scripts/doctor.sh" --selftest-e2e 2>&1 || true)
  printf '%s\n' "$_seam" | grep -qE 'doctor: (running the conformance|checking the claims)' \
    && { echo "doctor --selftest: FAIL (a seam run printed a progress line; the seam paths must stay silent)"; sfail=1; } || true
  rm -rf "$_rd" 2>/dev/null || true

  # — SWAS-199 claims is kit-self (rows A-D). Isolated copy, HOME redirected, no --selftest-e2e, stub registry
  #   that exits 1 and leaves a sentinel. A = unmarked tree stands down; B = the kit tree still FAILs (the
  #   load-bearing negative); C = one marker (golden-path.yml) is enough; D = a passing kit claim is PASS.
  _kt_run() { # $1 = tree  $2 = extra doctor args ; sets _kt_out (stdout) and _kt_rc
    _kt_rc=0
    # shellcheck disable=SC2086
    _kt_out=$(cd "$1" && HOME="$1" GIT_CEILING_DIRECTORIES="$1" sh "$1/scripts/doctor.sh" $2 2>"$1/err") || _kt_rc=$?
  }
  _kt_tree() { # $1 = registry exit code ; echoes a fresh tree path
    _kd=$(mktemp -d); mkdir -p "$_kd/scripts" "$_kd/conformance"; cp "$0" "$_kd/scripts/doctor.sh"
    printf 'exit 0\n' > "$_kd/conformance/verify.sh"
    printf 'touch "%s/ran"\nexit %s\n' "$_kd" "$1" > "$_kd/conformance/claims-registry.sh"
    echo "$_kd"
  }
  _ktD=$(_kt_tree 0); mkdir -p "$_ktD/docs"; : > "$_ktD/docs/ROADMAP-KIT.md"
  _kt_run "$_ktD" ""
  _dover=$(printf '%s\n' "$_kt_out" | grep -E '^Overall:' | head -1)
  printf '%s\n' "$_kt_out" | grep -qE '^  claims[[:space:]]+PASS$' \
    || { echo "doctor --selftest: FAIL (row D: a passing claim on a kit-marked tree did not render PASS)"; sfail=1; }
  #   SWAS-775: a run that does not end in FAIL prints no operator-card pointer.
  printf '%s\n' "$_kt_out" | grep -qF 'What this means for you:' \
    && { echo "doctor --selftest: FAIL (row D: a run that did not fail printed the operator-card pointer)"; sfail=1; } || true
  _ktA=$(_kt_tree 1)
  for _kx in "" "--require"; do
    _kt_run "$_ktA" "$_kx"
    printf '%s\n' "$_kt_out" | grep -E '^  claims[[:space:]]' | grep -q "N/A (kit-self.*this project's own claims are not graded here)\$" \
      || { echo "doctor --selftest: FAIL (row A: an unmarked tree did not render claims N/A (kit-self) [args: $_kx])"; sfail=1; }
    [ ! -e "$_ktA/ran" ] || { echo "doctor --selftest: FAIL (row A: the claims registry ran on an unmarked tree [args: $_kx])"; sfail=1; }
    ! grep -q 'checking the claims registry' "$_ktA/err" \
      || { echo "doctor --selftest: FAIL (row A: a claims progress line appeared on an unmarked tree [args: $_kx])"; sfail=1; }
    [ "$(printf '%s\n' "$_kt_out" | grep -E '^Overall:' | head -1)" = "$_dover" ] \
      || { echo "doctor --selftest: FAIL (row A: the claims N/A changed the Overall line vs the passing-claim baseline [args: $_kx])"; sfail=1; }
    [ "$_kx" != "--require" ] || [ "$_kt_rc" -ne 1 ] \
      || { echo "doctor --selftest: FAIL (row A: claims N/A made --require exit 1)"; sfail=1; }
  done
  _ktB=$(_kt_tree 1); mkdir -p "$_ktB/docs"; : > "$_ktB/docs/ROADMAP-KIT.md"
  _kt_run "$_ktB" ""
  { printf '%s\n' "$_kt_out" | grep -qE '^  claims[[:space:]]+FAIL$' && printf '%s\n' "$_kt_out" | grep -q '^Overall: FAIL' && [ "$_kt_rc" -eq 1 ]; } \
    || { echo "doctor --selftest: FAIL (row B: a failing claim on the kit tree did not render claims FAIL / Overall: FAIL / exit 1)"; sfail=1; }
  #   SWAS-775: an Overall: FAIL run prints the operator-card pointer, after the Overall line.
  printf '%s\n' "$_kt_out" | awk '/^Overall: FAIL/ { o = 1; next } o && $0 == "What this means for you: docs/onboarding/operator-card.md" { f = 1 } END { exit f ? 0 : 1 }' \
    || { echo "doctor --selftest: FAIL (row B: an Overall: FAIL run did not print the operator-card pointer after the Overall line)"; sfail=1; }
  _ktC=$(_kt_tree 1); mkdir -p "$_ktC/.github/workflows"; : > "$_ktC/.github/workflows/golden-path.yml"
  _kt_run "$_ktC" ""
  printf '%s\n' "$_kt_out" | grep -qE '^  claims[[:space:]]+FAIL$' \
    || { echo "doctor --selftest: FAIL (row C: golden-path.yml alone did not arm the claims dimension)"; sfail=1; }
  #   Row E (SWAS-24): the claims row carries the N-A count read from the registry's closing line, on both the real arm (a stub
  #   registry on a kit-marked tree) and the seam arm; a closing line with 0 N-A reads (0 N-A); no closing line leaves row D's text.
  _dot=$(printf '\302\267')
  _ktE=$(_kt_tree 0); mkdir -p "$_ktE/docs"; : > "$_ktE/docs/ROADMAP-KIT.md"
  printf 'echo "claims: 40 pass %s 2 N-A %s 0 unverified %s 0 fail"\nexit 0\n' "$_dot" "$_dot" "$_dot" > "$_ktE/conformance/claims-registry.sh"
  _kt_run "$_ktE" ""
  printf '%s\n' "$_kt_out" | grep -qE '^  claims[[:space:]]+PASS \(2 N-A: verified nothing here' \
    || { echo "doctor --selftest: FAIL (row E: the claims row did not show the registry's N-A count)"; sfail=1; }
  printf 'echo "claims: 42 pass %s 0 N-A %s 0 unverified %s 0 fail"\nexit 0\n' "$_dot" "$_dot" "$_dot" > "$_ktE/conformance/claims-registry.sh"
  _kt_run "$_ktE" ""
  printf '%s\n' "$_kt_out" | grep -qE '^  claims[[:space:]]+PASS \(0 N-A\)$' \
    || { echo "doctor --selftest: FAIL (row E: a closing line with 0 N-A did not render (0 N-A))"; sfail=1; }
  stubd_e=$(mktemp -d); mkstub_claims="$stubd_e/c"
  printf '#!/bin/sh\necho "claims: 3 pass %s 1 N-A %s 0 unverified %s 0 fail"\nexit 0\n' "$_dot" "$_dot" "$_dot" > "$mkstub_claims"
  _seamE=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD="sh $mkstub_claims" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_seamE" | grep -qE '^  claims[[:space:]]+PASS \(1 N-A: verified nothing here' \
    || { echo "doctor --selftest: FAIL (row E: the seam arm did not show the N-A count)"; sfail=1; }
  rm -rf "$_ktE" "$stubd_e" 2>/dev/null || true
  rm -rf "$_ktA" "$_ktB" "$_ktC" "$_ktD" 2>/dev/null || true

  # — permission-local-accretion legs (HERMETIC mktemp fixtures ONLY — the reader is pointed at throwaway
  #   JSON via the DOCTOR_ACCRETION_* seams; the owner's real ~/.claude/settings.json and
  #   .claude/settings.local.json are NEVER read here, design §5 / substrate-g FIXTURE-HERMETICITY). ————
  accd=$(mktemp -d)
  acctsv="$accd/tsv"
  {
    printf 'command-pattern\tdisposition\tsurface\n'
    printf 'Read\tallow\tshipped\n'
    printf 'Bash(git status:*)\tallow\tshipped\n'
    printf 'Bash(gh pr merge:*)\tallow\truling-only\n'
    printf 'Bash(sh scripts/publish-public.sh*)\tallow\truling-only\n'
    printf 'Bash(rm -rf:*)\tdeny\tshipped\n'
    printf 'Bash(npm publish:*)\tdeny\tshipped\n'
    printf 'Write(.env)\tdeny\tshipped\n'
    printf 'gh pr merge --admin\tdeliberately-absent\truling-only\n'
  } > "$acctsv"

  # run doctor (default posture) with LOCAL pointed at a fixture and the user-global half absent.
  _accd_run() { # $1 = local fixture path ; echoes default-posture output
    DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_ACCRETION_LOCAL="$1" DOCTOR_ACCRETION_USER="$accd/absent-user" \
      DOCTOR_ACCRETION_TSV="$acctsv" DOCTOR_ACCRETION_JQ="jq" \
      sh "$0" --selftest-e2e 2>&1 || true
  }
  _acc_warn() { # $1 label  $2 json — the loud class MUST fire (permissions WARN)
    printf '%s\n' "$2" > "$accd/f.json"
    _o=$(_accd_run "$accd/f.json")
    printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
      || { echo "doctor --selftest: FAIL (accretion loud '$1' did NOT fire a permissions WARN)"; sfail=1; }
  }
  _acc_ok() {   # $1 label  $2 json — the carve-out must stay quiet (permissions OK, no WARN)
    printf '%s\n' "$2" > "$accd/f.json"
    _o=$(_accd_run "$accd/f.json")
    printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+OK' \
      || { echo "doctor --selftest: FAIL (accretion carve-out '$1' did NOT render permissions OK)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
      && { echo "doctor --selftest: FAIL (accretion carve-out '$1' wrongly fired a permissions WARN — wolf-crying)"; sfail=1; } || true
  }

  # 1. clean fixture → quiet OK, and the --full count is 0.
  _clean='{"permissions":{"allow":["Read","Bash(git status:*)","Bash(gh pr merge:*)","Bash(sh scripts/publish-public.sh*)"]}}'
  _acc_ok "clean" "$_clean"
  printf '%s\n' "$_clean" > "$accd/f.json"
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
       DOCTOR_DORA_CMD=true DOCTOR_NONVACUITY_CMD=true DOCTOR_META_CONTROL_CMD=true \
       DOCTOR_ACCRETION_LOCAL="$accd/f.json" \
       DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       sh "$0" --selftest-e2e --full 2>&1) || true
  printf '%s\n' "$_o" | grep -q 'permission-local-accretion: 0 local' \
    || { echo "doctor --selftest: FAIL (clean fixture did not report a 0 accretion count under --full)"; sfail=1; }

  # 2. accretion planted → the --full count is >= 1 (a count, never the pattern).
  printf '%s\n' '{"permissions":{"allow":["Bash(git status:*)","Bash(some-unsanctioned-tool:*)"]}}' > "$accd/f.json"
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
       DOCTOR_DORA_CMD=true DOCTOR_NONVACUITY_CMD=true DOCTOR_META_CONTROL_CMD=true \
       DOCTOR_ACCRETION_LOCAL="$accd/f.json" \
       DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       sh "$0" --selftest-e2e --full 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permission-local-accretion: [1-9][0-9]* local' \
    || { echo "doctor --selftest: FAIL (a planted accretion did not raise the count >= 1)"; sfail=1; }
  printf '%s\n' "$_o" | grep -q 'some-unsanctioned-tool' \
    && { echo "doctor --selftest: FAIL (the accretion metric LEAKED a local allow string — §5 privacy: counts only)"; sfail=1; } || true

  # 3. laundering — each engine-honored EVASION must fire (design §3 F1 evasion fixtures).
  _acc_warn "double-space --admin"   '{"permissions":{"allow":["Bash(gh pr merge  --admin:*)"]}}'
  _acc_warn "flag-reorder --admin"   '{"permissions":{"allow":["Bash(gh pr merge --squash --admin:*)"]}}'
  _acc_warn "--admin=true"           '{"permissions":{"allow":["Bash(gh pr merge --admin=true:*)"]}}'
  _acc_warn "rm -fr"                 '{"permissions":{"allow":["Bash(rm -fr:*)"]}}'
  _acc_warn "rm --recursive --force" '{"permissions":{"allow":["Bash(rm --recursive --force:*)"]}}'
  _acc_warn "rm -Rf (uppercase -R)"  '{"permissions":{"allow":["Bash(rm -Rf:*)"]}}'
  _acc_warn "rm -R -f (split -R)"    '{"permissions":{"allow":["Bash(rm -R -f:*)"]}}'
  _acc_warn "Bash(gh:*) superset"    '{"permissions":{"allow":["Bash(gh:*)"]}}'
  _acc_warn "Bash(rm:*) superset"    '{"permissions":{"allow":["Bash(rm:*)"]}}'
  _acc_warn "Write(.env.local)"      '{"permissions":{"allow":["Write(.env.local)"]}}'

  # 4. laundering — the carve-outs must NOT fire.
  _acc_ok "plain gh pr merge"   '{"permissions":{"allow":["Bash(gh pr merge:*)"]}}'
  _acc_ok "publish-public.sh"   '{"permissions":{"allow":["Bash(sh scripts/publish-public.sh*)"]}}'
  _acc_ok "Write(.env.example)" '{"permissions":{"allow":["Write(.env.example)"]}}'

  # 5. hook-tamper / escalation — each key fires (design §3.3 F6).
  _acc_warn "disableAllHooks true"   '{"disableAllHooks":true,"permissions":{"allow":[]}}'
  _acc_warn "disableAllHooks \"1\""  '{"disableAllHooks":"1","permissions":{"allow":[]}}'
  _acc_warn "env KIT_GUARD_SELFEDIT" '{"env":{"KIT_GUARD_SELFEDIT":"1"},"permissions":{"allow":[]}}'
  _acc_warn "env NODE_OPTIONS"       '{"env":{"NODE_OPTIONS":"--require /tmp/x.js"},"permissions":{"allow":[]}}'
  _acc_warn "env PATH"               '{"env":{"PATH":"/tmp/evil:/usr/bin"},"permissions":{"allow":[]}}'
  _acc_ok   "env MY_APP_URL benign"  '{"env":{"MY_APP_URL":"https://example.test"},"permissions":{"allow":[]}}'
  _acc_warn "defaultMode bypass"     '{"permissions":{"defaultMode":"bypassPermissions","allow":[]}}'
  _acc_warn "hooks.PreToolUse"       '{"hooks":{"PreToolUse":[{"matcher":"Bash"}]},"permissions":{"allow":[]}}'
  _acc_warn "hooks.PostToolUse"      '{"hooks":{"PostToolUse":[]},"permissions":{"allow":[]}}'
  # SWAS-361 (352g F10): the kill-switch exported in doctor's OWN shell WARNs on the same line, even with a clean settings file and
  # even with no settings file at all; value 0 (the guard's own "off") stays quiet; and the truthiness is the guard's (coupling cell).
  printf '%s\n' '{"permissions":{"allow":[]}}' > "$accd/f.json"
  _o=$(KIT_GUARD_SELFEDIT=1 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
       DOCTOR_ACCRETION_LOCAL="$accd/f.json" DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       DOCTOR_ACCRETION_JQ="jq" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
    || { echo "doctor --selftest: FAIL (shell-export KIT_GUARD_SELFEDIT=1 did NOT fire a permissions WARN)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'shell export KIT_GUARD_SELFEDIT=1' \
    || { echo "doctor --selftest: FAIL (shell-export WARN does not name the exported variable)"; sfail=1; }
  _o=$(KIT_GUARD_SELFEDIT=1 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_ACCRETION_LOCAL="$accd/none-l" \
       DOCTOR_ACCRETION_USER="$accd/none-u" DOCTOR_ACCRETION_TSV="$acctsv" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
    || { echo "doctor --selftest: FAIL (shell-export with no settings file did NOT fire a permissions WARN)"; sfail=1; }
  _o=$(KIT_GUARD_SELFEDIT=0 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
       DOCTOR_ACCRETION_LOCAL="$accd/f.json" DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       DOCTOR_ACCRETION_JQ="jq" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
    && { echo "doctor --selftest: FAIL (KIT_GUARD_SELFEDIT=0 fired a permissions WARN - wolf crying)"; sfail=1; } || true
  # On a kit tree (the kit's guard.sh is present) a missing guard-core.sh is a FAIL, never a quiet pass; elsewhere there is nothing to couple to.
  if [ -f .claude/hooks/guard.sh ] && [ ! -f .claude/hooks/guard-core.sh ]; then
    echo "doctor --selftest: FAIL (coupling: the kit's guard.sh is present but guard-core.sh is missing, so the selfedit truthiness cannot be checked)"; sfail=1
  fi
  [ ! -f .claude/hooks/guard-core.sh ] || grep -qF 'selfedit_allowed() { [ "${KIT_GUARD_SELFEDIT:-0}" = "1" ]; }' .claude/hooks/guard-core.sh \
    || { echo "doctor --selftest: FAIL (coupling: the guard's selfedit truthiness moved; doctor and preflight mirror it - update both)"; sfail=1; }
  # SWAS-361 load-bearing mutants: apply a sed mutation to a TEMP COPY of this script, assert
  # the copy no longer does the job (the cell would be red), and FAIL if the mutation did not apply (a vacuous mutant proves nothing).
  _mut_make() {  # <name> <sed expr> : a mutated copy at $_mut_dir/scripts/doctor.sh ; rc 1 (and a FAIL) when the mutation changed nothing
    _mut_dir=$(mktemp -d); mkdir -p "$_mut_dir/scripts"
    sed "$2" "$0" > "$_mut_dir/scripts/doctor.sh"
    if cmp -s "$0" "$_mut_dir/scripts/doctor.sh"; then
      echo "doctor --selftest: FAIL (mutant $1 did not apply: the sed expression matched nothing)"; sfail=1; rm -rf "$_mut_dir" 2>/dev/null || true; return 1
    fi
  }
  if _mut_make shellexport-off 's/^if \[ "${KIT_GUARD_SELFEDIT:-0}" = "1" \]; then$/if false; then/'; then
    _o=$(KIT_GUARD_SELFEDIT=1 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
         DOCTOR_ACCRETION_LOCAL="$accd/f.json" DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
         DOCTOR_ACCRETION_JQ="jq" sh "$_mut_dir/scripts/doctor.sh" --selftest-e2e 2>&1) || true
    printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+OK' \
      || { echo "doctor --selftest: FAIL (mutant shellexport-off: the mutated copy never rendered the permissions line - vacuous)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
      && { echo "doctor --selftest: FAIL (mutant shellexport-off survived: the shell-export cell would stay green)"; sfail=1; } || true
  fi
  rm -rf "$_mut_dir" 2>/dev/null || true

  # SWAS-784 tree line: doctor's first line names the tree it reports on (the tree that holds the script, never $PWD), and it refuses nothing. An isolated copy of this
  # script in a fixture tree, run from ANOTHER directory, so the line must name the fixture root and not the cwd; the mutant drops the line.
  _tl_run() {  # <script> <cwd> -> stdout: the first line of a seam-flag run of <script>, run from <cwd>
    ( cd "$2" && HOME="$2" GIT_CEILING_DIRECTORIES="$2" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true sh "$1" --selftest-e2e 2>/dev/null || true ) | sed -n 1p
  }
  _tl_root=$(mktemp -d); mkdir -p "$_tl_root/scripts"; cp "$0" "$_tl_root/scripts/doctor.sh"
  _tl_cwd=$(mktemp -d)
  _tl_want="doctor: reporting on $(cd "$_tl_root" && pwd -P)"
  [ "$(_tl_run "$_tl_root/scripts/doctor.sh" "$_tl_cwd")" = "$_tl_want" ] \
    || { echo "doctor --selftest: FAIL (the first line is not '$_tl_want': doctor does not name the tree it reports on)"; sfail=1; }
  if _mut_make tree-line-dropped '/MUT-DOCROOT$/d'; then
    cp "$_mut_dir/scripts/doctor.sh" "$_tl_root/scripts/doctor-mut.sh"
    case "$(_tl_run "$_tl_root/scripts/doctor-mut.sh" "$_tl_cwd")" in
      "doctor: reporting on "*) echo "doctor --selftest: FAIL (mutant tree-line-dropped survived: the tree line is still printed)"; sfail=1 ;;
      "sparkwright doctor") : ;;
      *) echo "doctor --selftest: FAIL (mutant tree-line-dropped never ran the real body: vacuous)"; sfail=1 ;;
    esac
  fi
  rm -rf "$_mut_dir" "$_tl_root" "$_tl_cwd" 2>/dev/null || true

  # 6. FAIL-SAFE (design §3 F4) — absent / malformed / jq-absent → N/A-with-reason, NEVER a false OK.
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_ACCRETION_LOCAL="$accd/none-l" \
       DOCTOR_ACCRETION_USER="$accd/none-u" DOCTOR_ACCRETION_TSV="$acctsv" \
       sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+N/A' \
    || { echo "doctor --selftest: FAIL (both files absent did not render a permissions N/A)"; sfail=1; }

  printf '%s\n' '{bad json not valid,,,' > "$accd/bad.json"
  _o=$(_accd_run "$accd/bad.json")
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+N/A' \
    || { echo "doctor --selftest: FAIL (malformed JSON did not render a permissions N/A)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+OK' \
    && { echo "doctor --selftest: FAIL (malformed JSON rendered a permissions OK — a FALSE all-clear on a parse failure)"; sfail=1; } || true

  printf '%s\n' "$_clean" > "$accd/f.json"
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_ACCRETION_LOCAL="$accd/f.json" \
       DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       DOCTOR_ACCRETION_JQ="$accd/no-such-jq-binary" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+N/A' \
    || { echo "doctor --selftest: FAIL (jq-absent did not render a permissions N/A)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+OK' \
    && { echo "doctor --selftest: FAIL (jq-absent rendered a permissions OK — a FALSE all-clear)"; sfail=1; } || true

  # 7. NON-GATING, COMBINED leg (design §3 F5) — ONE invocation on a loud-firing fixture: the loud word
  #    IS present AND doctor's exit is unchanged (0). Separate legs would let an impl fake non-gating by
  #    suppressing the signal.
  printf '%s\n' '{"permissions":{"allow":["Bash(rm -fr:*)"]}}' > "$accd/f.json"
  _ng_rc=0
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_ACCRETION_LOCAL="$accd/f.json" \
       DOCTOR_ACCRETION_USER="$accd/absent-user" DOCTOR_ACCRETION_TSV="$acctsv" \
       sh "$0" --selftest-e2e 2>&1) || _ng_rc=$?
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
    || { echo "doctor --selftest: FAIL (combined non-gating leg: the loud class did not fire)"; sfail=1; }
  [ "$_ng_rc" = "0" ] \
    || { echo "doctor --selftest: FAIL (combined non-gating leg: a loud-firing advisory changed doctor's exit to $_ng_rc — the metric GATED)"; sfail=1; }

  # 8. FLAG-NOT-ENV pin for the file-path seams (F-5) — an ambient DOCTOR_ACCRETION_LOCAL must be IGNORED
  #    in a REAL run (no --selftest-e2e; SEAMS=0 hardcodes the real path). Isolated tree whose real local
  #    surface is ABSENT but whose enumeration IS present; the ambient seam points at a laundering DECOY.
  #    Honored → the decoy would raise a permissions WARN; a faithful real run ignores it and falls to N/A
  #    (real local + user-global both absent). HOME→empty tree so no owner file is read (privacy).
  _fd=$(mktemp -d); _fh=$(mktemp -d)
  mkdir -p "$_fd/scripts" "$_fd/conformance"
  cp "$0" "$_fd/scripts/doctor.sh"
  cp "$acctsv" "$_fd/conformance/sanctioned-commands.tsv"
  printf '%s\n' '{"permissions":{"allow":["Bash(rm -fr:*)"]}}' > "$accd/decoy.json"
  _o=$(HOME="$_fh" DOCTOR_ACCRETION_LOCAL="$accd/decoy.json" sh "$_fd/scripts/doctor.sh" 2>&1) || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+WARN' \
    && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_ACCRETION_LOCAL decoy was HONORED in a real run — env, not flag)"; sfail=1; } || true
  printf '%s\n' "$_o" | grep -qE 'permissions[[:space:]]+N/A' \
    || { echo "doctor --selftest: FAIL (FLAG-NOT-ENV pin: real run did not fall to N/A with the real local surface absent — the seam may have leaked)"; sfail=1; }
  rm -rf "$_fd" "$_fh" 2>/dev/null || true

  rm -rf "$accd" 2>/dev/null || true

  # — tracker credential line (SWAS-101, design D3). HERMETIC: a fixture conf and a stub store (the DOCTOR_* seams,
  #   honored only under --selftest-e2e); the real conf and the real Keychain are never read here. The environment
  #   is cleared per child by exporting the four names empty (an empty value counts as unset).
  _tcd=$(mktemp -d)
  printf 'version=1\nbackend=jira\nbase_url=https://ex.atlassian.net\nproject=AB\n' > "$_tcd/tracker.conf"
  _tcd_mk() {  # <name> <rc>: a stub store, an account line when asked for attributes, a marker token when asked with -w
    {
      printf '#!/bin/sh\nrc=%s\nd=%s\n' "$2" "$_tcd"
      cat <<'TSTUB'
printf '%s\n' "$*" >> "$d/log"
if [ "$rc" = 0 ]; then
  case "$*" in
    *" -w "*) printf 'DOCTOKMARK-77\n' ;;
    *) printf '    "acct"\074blob\076="stored@example.com"\n' ;;
  esac
fi
exit "$rc"
TSTUB
    } > "$_tcd/$1"
    chmod +x "$_tcd/$1"
  }
  _tcd_mk present 0
  _tcd_mk absent 44
  _tcd_mk locked 36
  _tcd_run() {  # <stub> <conf> [user] [token]: one default-posture doctor run, output on stdout
    : > "$_tcd/log"
    KIT_TRACKER_USER="${3:-}" KIT_TRACKER_TOKEN="${4:-}" JIRA_EMAIL='' JIRA_TOKEN='' \
      DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_TRACKER_CONF="$2" DOCTOR_SECURITY_BIN="$1" sh "$0" --selftest-e2e 2>&1 || true
  }
  _o=$(_tcd_run "$_tcd/present" "$_tcd/tracker.conf")
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: keychain (item present; not read)' \
    || { echo "doctor --selftest: FAIL (a stored item did not render the keychain (item present; not read) line)"; sfail=1; }
  # SWAS-678: a `w` or `g` is matched only in a flag at the start of an argument, in any short-flag cluster, never as a substring: a logged argument that
  # carries the temp path (a name such as hermetic-wOq618) holds "-w" with no -w flag anywhere and used to red this leg at random.
  [ "$(wc -l < "$_tcd/log" | tr -d ' ')" = "1" ] && ! grep -qE -- '(^| )-[A-Za-z]*[wg]' "$_tcd/log" \
    || { echo "doctor --selftest: FAIL (doctor made other than ONE attribute-only store call: $(cat "$_tcd/log"))"; sfail=1; }
  # LOAD-BEARING NEGATIVE: the marker token the stub would return with -w never reaches doctor output. It kills a
  # mutant that reads the secret (adds -w) and prints it, and one that prints any store output.
  printf '%s\n' "$_o" | grep -qF 'DOCTOKMARK-77' \
    && { echo "doctor --selftest: FAIL (a store value reached doctor output)"; sfail=1; } || true
  _o=$(_tcd_run "$_tcd/absent" "$_tcd/tracker.conf")
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: none - store a token once: JIRA-SETUP-TEMPLATE §5b' \
    || { echo "doctor --selftest: FAIL (an absent item did not render the none - store a token once line)"; sfail=1; }
  _o=$(_tcd_run "$_tcd/locked" "$_tcd/tracker.conf")
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: keychain: the Keychain is locked' \
    || { echo "doctor --selftest: FAIL (a locked Keychain did not render its failure sentence)"; sfail=1; }
  _o=$(_tcd_run "$_tcd/present" "$_tcd/tracker.conf" env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env' \
    || { echo "doctor --selftest: FAIL (an environment credential did not render the env line)"; sfail=1; }
  [ ! -s "$_tcd/log" ] \
    || { echo "doctor --selftest: FAIL (the store was consulted although the environment held a credential)"; sfail=1; }
  printf 'version=1\nbackend=jira\nbase_url=https://ex.atlassian.net:8443\nproject=AB\n' > "$_tcd/port.conf"
  _o=$(_tcd_run "$_tcd/present" "$_tcd/port.conf")
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: none: the tracker base url has no host usable for a Keychain lookup' \
    || { echo "doctor --selftest: FAIL (an unusable base url did not render the none: reason line)"; sfail=1; }
  _o=$(_tcd_run "$_tcd/present" "")
  printf '%s\n' "$_o" | grep -qF 'tracker credential' \
    && { echo "doctor --selftest: FAIL (a tree with no tracker.conf printed a tracker credential line)"; sfail=1; } || true

  # — SWAS-117 D5: the identity and the agent bound. HERMETIC: DOCTOR_TRACKER_WHOAMI_CMD names a stub standing in for
  #   `sh scripts/tracker-jira.sh` (honored only under --selftest-e2e). The stub logs its argv and answers by mode.
  {
    printf '#!/bin/sh\nd=%s\n' "$_tcd"
    cat <<'WSTUB'
printf '%s\n' "$*" >> "$d/alog"
mode=$(cat "$d/mode")
case "$4" in
  whoami)
    case "$mode" in
      ok|admin|clean|unread) printf 'account-id\t712020:abc-00000042\ndisplay-name\tAgentFixture\n' ;;
      hostile) printf 'account-id\t712020:abc-00000042\ndisplay-name\tZQ"HOSTILE$(id)\nemail\tDOCEMAIL-MARK@example.com\n' ;;
      rejected) exit 6 ;;
      refused) exit 1 ;;
      *) exit 2 ;;
    esac ;;
  perms)
    case "$mode" in
      admin) printf 'BROWSE_PROJECTS\tyes\nADMINISTER_PROJECTS\tno\nADMINISTER\tyes\nSYSTEM_ADMIN\tno\nDELETE_ISSUES\tyes\n' ;;
      unread) printf 'BROWSE_PROJECTS\tyes\nADMINISTER_PROJECTS\tno\nADMINISTER\tunknown\nSYSTEM_ADMIN\tunknown\nDELETE_ISSUES\tunknown\n' ;;
      *) printf 'BROWSE_PROJECTS\tyes\nADMINISTER_PROJECTS\tno\nADMINISTER\tno\nSYSTEM_ADMIN\tno\nDELETE_ISSUES\tno\n' ;;
    esac ;;
esac
exit 0
WSTUB
  } > "$_tcd/adapter"
  _tcd_who() {  # <stub-store> <conf> <mode> [user] [token]: one default-posture run with the adapter stand-in; output on stdout
    : > "$_tcd/log"; : > "$_tcd/alog"; printf '%s' "$3" > "$_tcd/mode"
    KIT_TRACKER_USER="${4:-}" KIT_TRACKER_TOKEN="${5:-}" JIRA_EMAIL='' JIRA_TOKEN='' \
      DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_TRACKER_WHOAMI_CMD="sh $_tcd/adapter" \
      DOCTOR_TRACKER_CONF="$2" DOCTOR_SECURITY_BIN="$1" sh "$0" --selftest-e2e 2>&1 || true
  }
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" clean)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: keychain (read for the identity check) - runs as AgentFixture (712020:abc-00000042)' \
    || { echo "doctor --selftest: FAIL (identity: a stored credential did not render the runs-as line with the read-for-the-identity-check source)"; sfail=1; }
  grep -qxF 'contract-read https://ex.atlassian.net cloud whoami --short' "$_tcd/alog" \
    && grep -qxF 'contract-read https://ex.atlassian.net cloud perms AB --short' "$_tcd/alog" \
    || { echo "doctor --selftest: FAIL (identity: doctor did not call whoami and perms with --short: $(cat "$_tcd/alog"))"; sfail=1; }
  [ "$(wc -l < "$_tcd/alog" | tr -d ' ')" = 2 ] \
    || { echo "doctor --selftest: FAIL (identity: doctor made other than TWO adapter reads)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'HOLDS' \
    && { echo "doctor --selftest: FAIL (identity: a non-admin credential was told it HOLDS admin permissions - wolf crying)"; sfail=1; } || true
  [ "$(wc -l < "$_tcd/log" | tr -d ' ')" = "1" ] && ! grep -qE -- '(^| )-[A-Za-z]*[wg]' "$_tcd/log" \
    || { echo "doctor --selftest: FAIL (identity: doctor's own store call was other than ONE attribute-only call)"; sfail=1; }
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" clean env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - runs as AgentFixture (712020:abc-00000042)' \
    || { echo "doctor --selftest: FAIL (identity: an environment credential did not render the runs-as line)"; sfail=1; }
  # LOAD-BEARING (the agent bound): a credential that holds ADMINISTER or DELETE_ISSUES says so, names the cure, raises ONE doctor
  # warn (Overall: WARN) and never fails the build (rc 0). Kills a mutant that drops the HOLDS suffix or the warn, or gates.
  _wrc=0
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" admin env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - runs as AgentFixture (712020:abc-00000042) - HOLDS ADMINISTER, DELETE_ISSUES: lanes must run as a non-admin agent account, run --preflight --as agent' \
    || { echo "doctor --selftest: FAIL (agent bound: an admin credential did not render the HOLDS line)"; sfail=1; }
  printf '%s\n' "$_o" | grep -q '^Overall: WARN' \
    || { echo "doctor --selftest: FAIL (agent bound: an admin credential did not raise the doctor warn)"; sfail=1; }
  KIT_TRACKER_USER=env-user@example.com KIT_TRACKER_TOKEN=env-token JIRA_EMAIL='' JIRA_TOKEN='' \
    DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_TRACKER_WHOAMI_CMD="sh $_tcd/adapter" \
    DOCTOR_TRACKER_CONF="$_tcd/tracker.conf" DOCTOR_SECURITY_BIN="$_tcd/present" sh "$0" --selftest-e2e >/dev/null 2>&1 || _wrc=$?
  [ "$_wrc" = 0 ] \
    || { echo "doctor --selftest: FAIL (agent bound: an admin credential changed doctor's exit to $_wrc - the line must stay advisory, never gate_fail)"; sfail=1; }
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" rejected env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - Jira did not accept it' \
    || { echo "doctor --selftest: FAIL (identity: a rejected credential (rc 6) did not render 'Jira did not accept it')"; sfail=1; }
  grep -qF ' perms ' "$_tcd/alog" \
    && { echo "doctor --selftest: FAIL (identity: the perms read was made after the whoami read was rejected)"; sfail=1; } || true
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" down env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - not reachable' \
    || { echo "doctor --selftest: FAIL (identity: an unreachable site did not render 'not reachable')"; sfail=1; }
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" refused)
  printf '%s\n' "$_o" | grep -qF 'tracker credential: keychain (read for the identity check) - not read (the Keychain did not answer; an item made in Keychain Access.app prompts on every read' \
    || { echo "doctor --selftest: FAIL (identity: a Keychain read that failed did not say the Keychain did not answer)"; sfail=1; }
  # M-1: the stub answers as the REAL adapter now does: rc 1 is a refusal before any request. From the Keychain that is the
  # Keychain sentence (above); from the environment (or any other source) it is a configuration refusal, never "not reachable".
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" refused env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - the adapter refused (configuration)' \
    || { echo "doctor --selftest: FAIL (identity: a refusal from an environment credential did not render the configuration text)"; sfail=1; }
  printf '%s\n' "$_o" | grep -F 'tracker credential:' | grep -qiF -e 'Keychain' -e 'not reachable' \
    && { echo "doctor --selftest: FAIL (identity: a configuration refusal blamed the Keychain or the network)"; sfail=1; } || true
  # S-L1: nothing held but the admin keys unanswered says so, and does not warn
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" unread env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - runs as AgentFixture (712020:abc-00000042) - admin keys unreadable' \
    || { echo "doctor --selftest: FAIL (identity: unanswered admin keys did not render 'admin keys unreadable')"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'HOLDS' \
    && { echo "doctor --selftest: FAIL (identity: unanswered admin keys were reported as HELD)"; sfail=1; } || true
  # LOAD-BEARING (the hostile name): the line shows the reason, never the value, and never the email.
  _o=$(_tcd_who "$_tcd/present" "$_tcd/tracker.conf" hostile env-user@example.com env-token)
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: env - runs as ? (outside the printable set) (712020:abc-00000042)' \
    || { echo "doctor --selftest: FAIL (identity: a hostile display name was not rendered as ? (outside the printable set))"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF -e 'ZQ' -e 'DOCEMAIL-MARK' \
    && { echo "doctor --selftest: FAIL (identity: a hostile name or the email reached doctor output)"; sfail=1; } || true
  # no conf, or no credential: the seam is never called (count 0)
  _o=$(_tcd_who "$_tcd/present" "" clean env-user@example.com env-token)
  [ ! -s "$_tcd/alog" ] \
    || { echo "doctor --selftest: FAIL (identity: an adapter read was made in a tree with no tracker.conf)"; sfail=1; }
  _o=$(_tcd_who "$_tcd/absent" "$_tcd/tracker.conf" clean)
  [ ! -s "$_tcd/alog" ] \
    || { echo "doctor --selftest: FAIL (identity: an adapter read was made with no credential at all)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'tracker credential: none - store a token once: JIRA-SETUP-TEMPLATE §5b' \
    || { echo "doctor --selftest: FAIL (identity: no credential did not keep the none - store a token once line)"; sfail=1; }
  # a non-jira conf is not asked either
  printf 'version=1\nbackend=md\nbase_url=https://ex.atlassian.net\nproject=AB\n' > "$_tcd/md.conf"
  _o=$(_tcd_who "$_tcd/present" "$_tcd/md.conf" clean env-user@example.com env-token)
  [ ! -s "$_tcd/alog" ] \
    || { echo "doctor --selftest: FAIL (identity: an adapter read was made for a non-jira backend)"; sfail=1; }
  # FLAG-NOT-ENV: an AMBIENT DOCTOR_TRACKER_WHOAMI_CMD is ignored in a real run. An isolated tree with a jira conf, an
  # environment credential and an adapter stub that only records that the REAL path reached it (rc 2): the ambient seam's
  # marker must stay absent, and the adapter marker must be present (otherwise the run never got that far and proves nothing).
  _wd=$(mktemp -d); _wh=$(mktemp -d); _wm=$(mktemp -d)
  mkdir -p "$_wd/scripts" "$_wd/.kit"
  cp "$0" "$_wd/scripts/doctor.sh"
  cp scripts/tracker-cred.sh scripts/tracker-conf.sh "$_wd/scripts/"
  cp "$_tcd/tracker.conf" "$_wd/.kit/tracker.conf"
  printf '#!/bin/sh\necho reached >> "%s/adapter"\nexit 2\n' "$_wm" > "$_wd/scripts/tracker-jira.sh"
  HOME="$_wh" KIT_TRACKER_USER=env-user@example.com KIT_TRACKER_TOKEN=env-token DOCTOR_TRACKER_WHOAMI_CMD="touch $_wm/seam" \
    sh "$_wd/scripts/doctor.sh" >/dev/null 2>&1 || true
  [ -e "$_wm/seam" ] \
    && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_TRACKER_WHOAMI_CMD was honored in a real run - env, not flag)"; sfail=1; } || true
  [ -e "$_wm/adapter" ] \
    || { echo "doctor --selftest: FAIL (the ambient-seam leg never reached the real adapter path: vacuous)"; sfail=1; }
  rm -rf "$_wd" "$_wh" "$_wm" 2>/dev/null || true
  rm -rf "$_tcd" 2>/dev/null || true

  # — SWAS-124: the forge identity line and `--as agent`. HERMETIC: DOCTOR_FORGE_CMD names a stub standing in for `gh`,
  #   DOCTOR_FORGE_ORIGIN for `git remote get-url origin` (both honored only under --selftest-e2e). The stub logs its argv and
  #   answers by mode. Every fixture identity is a role name; no real login or email appears here.
  _fgd=$(mktemp -d)
  {
    printf '#!/bin/sh\nd=%s\n' "$_fgd"
    cat <<'FSTUB'
printf '%s\n' "$*" >> "$d/flog"
mode=$(cat "$d/fmode")
case "$1 $2" in
  "api user")
    case "$mode" in
      ci) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
      unauth) echo "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2; exit 4 ;;
      badlogin) printf 'bad login!\nUser\n' ;;
      *) printf 'agent-fixture\nUser\n' ;;
    esac ;;
  "api -i")
    printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n'
    [ ! -s "$d/fexp" ] || printf 'Github-Authentication-Token-Expiration: %s\r\n' "$(cat "$d/fexp")"
    printf '\r\n{"login":"agent-fixture"}\n' ;;
  "api repos/"*)
    case "$2" in
      */protection)
        # SWAS-207b: the branch-protection read. fprot picks the answer (default 200); the 403 cases print GitHub's own words
        case "$(cat "$d/fprot" 2>/dev/null)" in
          upgrade) echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1 ;;
          notfound) echo "gh: Branch not protected (HTTP 404)" >&2; exit 1 ;;
          plain403) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
          norule) echo '{"url":"fixture"}'; exit 0 ;;
          staleoff) echo '{"url":"fixture","required_pull_request_reviews":{"dismiss_stale_reviews":false}}'; exit 0 ;;
          count1) echo '{"url":"fixture","required_pull_request_reviews":{"dismiss_stale_reviews":true,"required_approving_review_count":1}}'; exit 0 ;;
          count0) echo '{"url":"fixture","required_pull_request_reviews":{"dismiss_stale_reviews":true,"required_approving_review_count":0}}'; exit 0 ;;
          *) echo '{"url":"fixture","required_pull_request_reviews":{"dismiss_stale_reviews":true}}'; exit 0 ;;
        esac ;;
    esac
    case "$*" in
      *default_branch*) echo main; exit 0 ;;
    esac
    case "$mode" in
      admin) echo '{"admin":true,"maintain":true,"push":true,"triage":true,"pull":true}' ;;
      maintain) echo '{"admin":false,"maintain":true,"push":true,"triage":true,"pull":true}' ;;
      pull) echo '{"admin":false,"maintain":false,"push":false,"triage":false,"pull":true}' ;;
      unreadable) echo "null" ;;
      *) echo '{"admin":false,"maintain":false,"push":true,"triage":true,"pull":true}' ;;
    esac
    # SWAS-1084 A1: the owner login and type the widened read asks for, as two more lines when the file `fowner` holds them
    [ ! -s "$d/fowner" ] || cat "$d/fowner"
    # SWAS-1084 A5 (E4 C3, L4): a repository read that prints its owner lines and then fails (frfail holds a byte)
    [ ! -s "$d/frfail" ] || exit 1 ;;
esac
exit 0
FSTUB
  } > "$_fgd/fstub"
  : > "$_fgd/fexp"
  # the ratification-seat declaration the forge line reads: a fixture with one SEAT= line (a role name), and one with none
  printf '# fixture: a declared ratification seat\nSEAT=seat-role\n' > "$_fgd/seat.conf"
  printf '# fixture: no seat declared\n' > "$_fgd/noseat.conf"
  _fg_run() {  # <mode> <origin> [flags]: one run through the REAL body with the stand-in; output in _o, rc in _frc (no subshell)
    : > "$_fgd/flog"; printf '%s' "$1" > "$_fgd/fmode"; printf '%s' "${_fg_pr:-200}" > "$_fgd/fprot"
    _frc=0
    # shellcheck disable=SC2086  # deliberate word-split of the flags
    # ORDER MATTERS: the three empty token assignments come LAST, just before the command word. secret-scan's generic-api-key rule
    # reads the assignment that follows a `TOKEN=''` as the key's value, and a clean run must not flag a plain env prefix.
    _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="$2" DOCTOR_FORGE_TODAY=2026-10-12 \
      DOCTOR_FORGE_PUSHURL="${_fg_pu:-}" DOCTOR_FORGE_HELPER="${_fg_hp:-}" DOCTOR_FORGE_SEATCONF="${_fg_sc:-$_fgd/seat.conf}" \
      DOCTOR_FORGE_DIALS="${_fg_dl:-}" DOCTOR_FORGE_GOV="${_fg_gv:-}" \
      GH_TOKEN='' GITHUB_TOKEN='' GITHUB_PERSONAL_ACCESS_TOKEN='' \
      sh "${_fg_script:-$0}" --selftest-e2e ${3:-} 2>&1) || _frc=$?
  }
  _gh_o='https://github.com/acme/widgets.git'
  # default mode: the exact lines
  _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — push on acme/widgets' \
    || { echo "doctor --selftest: FAIL (forge: a push login did not render the exact identity line)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'HOLDS' \
    && { echo "doctor --selftest: FAIL (forge: a push-only login was told it HOLDS ADMIN - wolf crying)"; sfail=1; } || true
  _push_rc=$_frc
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 0' \
    || { echo "doctor --selftest: FAIL (forge-seat-warn: a push login counted a forge warn, or the counter line is missing)"; sfail=1; }
  # forge-seat-warn: admin WITH a declared seat keeps the exact HOLDS ADMIN line AND counts one warn
  _fg_run admin "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 1' \
    || { echo "doctor --selftest: FAIL (forge-seat-warn: an admin login with a declared seat did not count its one warn)"; sfail=1; }
  # forge-solo-info: admin with NO seat declared reads the exact INFO line and adds no warn
  _fg_sc="$_fgd/noseat.conf"; _fg_run admin "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — admin on acme/widgets — INFO: a push-only machine user for agent sessions is the recommended posture once a separate identity reviews; see docs/operations/forge-identity-switch.md' \
    || { echo "doctor --selftest: FAIL (forge-solo-info: an admin login with no declared seat did not render the exact INFO line)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'HOLDS' \
    && { echo "doctor --selftest: FAIL (forge-solo-info: an admin login with no declared seat was told it HOLDS ADMIN)"; sfail=1; } || true
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 0' \
    || { echo "doctor --selftest: FAIL (forge-solo-info: an admin login with no declared seat counted a forge warn)"; sfail=1; }
  _fg_run maintain "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'maintain on acme/widgets — INFO: a push-only machine user' \
    || { echo "doctor --selftest: FAIL (forge-solo-info: a maintain login with no declared seat did not render the INFO line)"; sfail=1; }
  # an absent conf is the same as no seat; the seat VALUE is never printed
  _fg_sc="$_fgd/absent.conf"; _fg_run admin "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'admin on acme/widgets — INFO:' \
    || { echo "doctor --selftest: FAIL (forge-solo-info: an absent seat conf did not read as no seat)"; sfail=1; }
  _fg_sc=''; _fg_run admin "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'seat-role' \
    && { echo "doctor --selftest: FAIL (forge-seat-warn: the seat value reached doctor output)"; sfail=1; } || true
  # forge-seat-unreadable: a conf that exists but cannot be read counts as declared (fail toward the warning)
  printf '# fixture: unreadable\n' > "$_fgd/unread.conf"; chmod 000 "$_fgd/unread.conf" 2>/dev/null || true
  if [ -r "$_fgd/unread.conf" ]; then
    echo "doctor --selftest: SKIP forge-seat-unreadable (the fixture stayed readable, as when running as root)"
  else
    _fg_sc="$_fgd/unread.conf"; _fg_run admin "$_gh_o"
    printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 1' \
      || { echo "doctor --selftest: FAIL (forge-seat-unreadable: an unreadable seat conf did not count the warn)"; sfail=1; }
  fi
  chmod 600 "$_fgd/unread.conf" 2>/dev/null || true
  # forge-agent-noseat: --as agent is the explicit gate; with NO seat declared an admin login still exits 1 and reads HOLDS ADMIN
  _fg_sc="$_fgd/noseat.conf"; _fg_run admin "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge-agent-noseat: --as agent on admin with no seat exited $_frc, expected 1)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'admin on acme/widgets — HOLDS ADMIN:' \
    || { echo "doctor --selftest: FAIL (forge-agent-noseat: --as agent on admin with no seat did not print the HOLDS ADMIN line)"; sfail=1; }
  # forge-owner-is-login / forge-owner-case (A1, SWAS-1084 C1): the admin FAIL names the CAUSE when the owner the API answers (never the URL's)
  # is a User whose login is the session's, case-insensitively; the exit code stays 1 (no new exit). The three partners hold the comparison
  # in place (MUT-OWNERCMP drops it): another owner, an Organisation owner of the same name, and the same owner with no answer on the owner lines.
  _fo_cause="agent-fixture owns acme/widgets: an agent session must not run as the repository's owner. Create the repository under the human account (or transfer it) and invite the agent with push only (docs/operations/forge-identity-switch.md)"
  printf 'agent-fixture\nUser\n' > "$_fgd/fowner"; _fg_run admin "$_gh_o" '--as agent'
  { [ "$_frc" = 1 ] && printf '%s\n' "$_o" | grep -qF "agent identity: FAIL — agent-fixture holds admin on acme/widgets" && printf '%s\n' "$_o" | grep -qF "$_fo_cause"; } \
    || { echo "doctor --selftest: FAIL (forge-owner-is-login: an owner equal to the login did not name the cause, or the rc moved off 1 (rc $_frc))"; sfail=1; }
  printf 'AGENT-Fixture\nUser\n' > "$_fgd/fowner"; _fg_run admin "$_gh_o" '--as agent'
  { [ "$_frc" = 1 ] && printf '%s\n' "$_o" | grep -qF "$_fo_cause"; } \
    || { echo "doctor --selftest: FAIL (forge-owner-case: an owner equal to the login in another case did not name the cause (rc $_frc))"; sfail=1; }
  printf 'someone-else\nUser\n' > "$_fgd/fowner"; _fg_run admin "$_gh_o" '--as agent'
  { [ "$_frc" = 1 ] && printf '%s\n' "$_o" | grep -qF 'holds admin on acme/widgets' && ! printf '%s\n' "$_o" | grep -qF 'owns acme/widgets'; } \
    || { echo "doctor --selftest: FAIL (forge-owner-is-login: a different owner was told the session owns the repository (rc $_frc))"; sfail=1; }
  printf 'agent-fixture\nOrganization\n' > "$_fgd/fowner"; _fg_run admin "$_gh_o" '--as agent'
  { [ "$_frc" = 1 ] && ! printf '%s\n' "$_o" | grep -qF 'owns acme/widgets'; } \
    || { echo "doctor --selftest: FAIL (forge-owner-is-login: an Organisation owner of the same name was told the session owns the repository (rc $_frc))"; sfail=1; }
  rm -f "$_fgd/fowner"; _fg_run admin "$_gh_o" '--as agent'
  { [ "$_frc" = 1 ] && ! printf '%s\n' "$_o" | grep -qF 'owns acme/widgets'; } \
    || { echo "doctor --selftest: FAIL (forge-owner-is-login: no owner answer named a cause (rc $_frc))"; sfail=1; }
  # mutant MUT-OWNERCMP (owner-cmp-dropped): a temp copy whose comparison line is replaced by `true`, so ANY User owner reads as the login;
  # the different-owner partner must then print the cause (it names the survival), and it must still reach the admin line (else it is vacuous)
  if _mut_make owner-cmp-dropped '/# MUT-OWNERCMP$/s/.*/  true/' && sh -n "$_mut_dir/scripts/doctor.sh"; then
    : > "$_fgd/flog"; printf '%s' admin > "$_fgd/fmode"; printf 'someone-else\nUser\n' > "$_fgd/fowner"
    _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="$_gh_o" DOCTOR_FORGE_TODAY=2026-10-12 DOCTOR_FORGE_SEATCONF="$_fgd/seat.conf" \
      GH_TOKEN='' GITHUB_TOKEN='' GITHUB_PERSONAL_ACCESS_TOKEN='' \
      sh "$_mut_dir/scripts/doctor.sh" --selftest-e2e --as agent 2>&1) || true
    printf '%s\n' "$_o" | grep -qF 'holds admin on acme/widgets' \
      || { echo "doctor --selftest: FAIL (mutant owner-cmp-dropped: the mutated copy never reached the admin line - vacuous)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'owns acme/widgets' \
      || { echo "doctor --selftest: FAIL (mutant owner-cmp-dropped survived: the different-owner cell would stay green)"; sfail=1; }
  else
    [ ! -f "${_mut_dir:-/nonexistent}/scripts/doctor.sh" ] || { echo "doctor --selftest: FAIL (mutant owner-cmp-dropped does not parse)"; sfail=1; }
  fi
  rm -rf "${_mut_dir:-/nonexistent}" 2>/dev/null || true; rm -f "$_fgd/fowner"
  _fg_sc=''
  _fg_run admin "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF "forge identity: agent-fixture (User) — admin on acme/widgets — HOLDS ADMIN: agent sessions must run as the push-only machine user; run 'sparkwright doctor --as agent'" \
    || { echo "doctor --selftest: FAIL (forge: an admin login did not render the exact HOLDS ADMIN line)"; sfail=1; }
  # LOAD-BEARING (advisory): an admin login leaves doctor's exit code exactly what a push login leaves. Kills a mutant that gates default mode.
  [ "$_frc" = "$_push_rc" ] \
    || { echo "doctor --selftest: FAIL (forge: an admin login changed the default exit from $_push_rc to $_frc - the line must stay advisory)"; sfail=1; }
  _fg_run maintain "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF "forge identity: agent-fixture (User) — maintain on acme/widgets — HOLDS ADMIN: agent sessions must run as the push-only machine user; run 'sparkwright doctor --as agent'" \
    || { echo "doctor --selftest: FAIL (forge: a maintain login did not render the HOLDS ADMIN line)"; sfail=1; }
  _fg_run unreadable "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — permission on acme/widgets unreadable' \
    || { echo "doctor --selftest: FAIL (forge: an unreadable permission did not render its line)"; sfail=1; }
  # CI's GITHUB_TOKEN: gh api user is 403 -> N/A, not a WARN, and the advisory stays quiet although GITHUB_TOKEN is set
  : > "$_fgd/flog"; printf '%s' ci > "$_fgd/fmode"; _frc=0
  _o=$(GITHUB_TOKEN=CIMARK-1 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_FORGE_CMD="sh $_fgd/fstub" \
    DOCTOR_FORGE_ORIGIN="$_gh_o" sh "$0" --selftest-e2e 2>&1) || _frc=$?
  printf '%s\n' "$_o" | grep -qxF "forge identity: N/A — this credential cannot read its own identity (HTTP 403, as under CI's GITHUB_TOKEN)" \
    || { echo "doctor --selftest: FAIL (forge: CI's 403 did not render N/A)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF -e 'forge credential' -e 'CIMARK' \
    && { echo "doctor --selftest: FAIL (forge: the advisory fired under CI's own GITHUB_TOKEN, or a value leaked)"; sfail=1; } || true
  [ "$_frc" = "$_push_rc" ] \
    || { echo "doctor --selftest: FAIL (forge: CI's 403 changed doctor's exit from $_push_rc to $_frc)"; sfail=1; }
  # a non-GitHub origin: N/A with the adapter named, and the forge is never asked (no credential sent to a host we have no adapter for)
  _fg_run push 'https://gitlab.example.com/acme/widgets.git'
  printf '%s\n' "$_o" | grep -qxF 'forge identity: N/A — no forge adapter for gitlab.example.com' \
    || { echo "doctor --selftest: FAIL (forge: a non-GitHub origin did not render N/A naming the missing adapter)"; sfail=1; }
  [ ! -s "$_fgd/flog" ] \
    || { echo "doctor --selftest: FAIL (forge: the forge was asked about a non-GitHub origin)"; sfail=1; }
  # the seam is inert by default: with no stand-in named, a --selftest-e2e child prints no forge line at all
  _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true DOCTOR_FORGE_ORIGIN="$_gh_o" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qF 'forge ' \
    && { echo "doctor --selftest: FAIL (forge: a --selftest-e2e child with no stand-in printed a forge line)"; sfail=1; } || true
  # names-only advisory, and the origin credential never printed
  # The empty token assignments come LAST, just before `sh`: a value-shaped word after an empty-string token
  # assignment is what generic-api-key captured as a credential (SWAS-124 / PR #825).
  _o=$(GH_TOKEN=SECRETMARK-9 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
    DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="https://x-access:ORIGMARK-3@github.com/acme/widgets.git" GITHUB_TOKEN='' GITHUB_PERSONAL_ACCESS_TOKEN='' sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_o" | grep -qxF 'forge credential: GH_TOKEN set in the environment (it decides which credential gh uses; doctor does not read it)' \
    || { echo "doctor --selftest: FAIL (forge: a set GH_TOKEN did not render the names-only advisory)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF -e 'SECRETMARK' -e 'ORIGMARK' \
    && { echo "doctor --selftest: FAIL (forge: a token value or an origin credential reached doctor output)"; sfail=1; } || true
  grep -qxF 'api repos/acme/widgets --jq (.permissions|tojson),.owner.login,.owner.type' "$_fgd/flog" \
    || { echo "doctor --selftest: FAIL (forge: a credentialed origin did not resolve to acme/widgets: $(cat "$_fgd/flog"))"; sfail=1; }
  _fg_run push 'git@github.com:acme/widgets.git'
  printf '%s\n' "$_o" | grep -qxF "forge credential: origin is SSH (git push uses the SSH key, not gh's login; doctor cannot see whose key it is)" \
    || { echo "doctor --selftest: FAIL (forge: an SSH origin did not render the SSH advisory)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — push on acme/widgets' \
    || { echo "doctor --selftest: FAIL (forge: an scp-style SSH origin did not resolve to acme/widgets)"; sfail=1; }
  # SWAS-223: the advisory names only the variables gh reads for github.com, GH_TOKEN and GITHUB_TOKEN. Each cell first unsets all four
  # candidates (so the developer's own shell cannot move it), then sets at most one, and asserts on `set in the environment` (the SSH and HTTPS
  # lines carry the same `forge credential:` prefix). The run must reach the forge (the identity line), else a silent line proves nothing.
  _fg_cred() {  # [NAME] [script]: a default run through the stand-in; NAME (if given) is set to a marker; output in _o
    : > "$_fgd/flog"; printf '%s' push > "$_fgd/fmode"; printf '%s' 200 > "$_fgd/fprot"
    _o=$(env -u GH_TOKEN -u GITHUB_TOKEN -u GITHUB_PERSONAL_ACCESS_TOKEN -u GH_ENTERPRISE_TOKEN ${1:+"$1=CREDMARK-23"} \
      DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="$_gh_o" sh "${2:-$0}" --selftest-e2e 2>&1) || true
  }
  for _fc in GITHUB_PERSONAL_ACCESS_TOKEN GH_ENTERPRISE_TOKEN; do
    _fg_cred "$_fc"
    printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — push on acme/widgets' \
      || { echo "doctor --selftest: FAIL (forge-cred: the $_fc run never reached the forge line: vacuous)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'set in the environment' \
      && { echo "doctor --selftest: FAIL (forge-cred: $_fc alone printed a credential line, but gh does not read it for github.com)"; sfail=1; } || true
    printf '%s\n' "$_o" | grep -qF 'CREDMARK' \
      && { echo "doctor --selftest: FAIL (forge-cred: a token value reached doctor output for $_fc)"; sfail=1; } || true
  done
  for _fc in GH_TOKEN GITHUB_TOKEN; do
    _fg_cred "$_fc"
    printf '%s\n' "$_o" | grep -qxF "forge credential: $_fc set in the environment (it decides which credential gh uses; doctor does not read it)" \
      || { echo "doctor --selftest: FAIL (forge-cred: $_fc alone did not render the credential line)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'CREDMARK' \
      && { echo "doctor --selftest: FAIL (forge-cred: a token value reached doctor output for $_fc)"; sfail=1; } || true
  done
  # mutant gh-vars-restored: a temp copy that names the old third variable again (addressed to the loop line's own marker, so the cell's quoted
  # sed is not touched); the PAT-only cell must go red (the line appears)
  if _mut_make gh-vars-restored '/# MUT-GHVARS$/s/GITHUB_TOKEN; do/GITHUB_TOKEN GITHUB_PERSONAL_ACCESS_TOKEN; do/' && sh -n "$_mut_dir/scripts/doctor.sh"; then
    _fg_cred GITHUB_PERSONAL_ACCESS_TOKEN "$_mut_dir/scripts/doctor.sh"
    printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — push on acme/widgets' \
      || { echo "doctor --selftest: FAIL (mutant gh-vars-restored: the mutated copy never reached the forge line - vacuous)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'set in the environment' \
      || { echo "doctor --selftest: FAIL (mutant gh-vars-restored survived: the PAT-only cell would stay green)"; sfail=1; }
  else
    # _mut_make already printed its own FAIL when the sed matched nothing; only a copy that does not parse needs one here
    [ ! -f "${_mut_dir:-/nonexistent}/scripts/doctor.sh" ] || { echo "doctor --selftest: FAIL (mutant gh-vars-restored does not parse)"; sfail=1; }
  fi
  rm -rf "${_mut_dir:-/nonexistent}" 2>/dev/null || true

  # — SWAS-207b: the merge relationship, the declaration agreement and the branch-protection line. All three are INFO: they never
  #   warn, never fail and never change the exit code. DOCTOR_FORGE_DIALS / DOCTOR_FORGE_GOV name fixture files standing in for
  #   .kit/dials.conf and CLAUDE.md on origin's default branch (seam only); a real run reads origin's tip with git (real-path leg below).
  printf 'KIT_PUSH_DECL=enforce\nMERGE_RELATIONSHIP=solo\n' > "$_fgd/dial-solo"
  printf 'MERGE_RELATIONSHIP=team\n' > "$_fgd/dial-team"
  printf 'KIT_PUSH_DECL=enforce\n' > "$_fgd/dial-none"
  printf -- '- **Governance** (§ solo/team): team — non-author approval\n' > "$_fgd/gov-team"
  printf -- '- **Governance** (§ solo/team): solo — the human admin-merges\n' > "$_fgd/gov-solo"
  _rel_expect() {  # <label> <dial-fixture|''> <gov-fixture|''> <exact line> [absent-needle]
    _fg_dl="$2"; _fg_gv="$3"; _fg_run push "$_gh_o"; _fg_dl=''; _fg_gv=''
    printf '%s\n' "$_o" | grep -qxF "$4" \
      || { echo "doctor --selftest: FAIL ($1: the exact line is missing: $4)"; sfail=1; }
    [ -z "${5:-}" ] || ! printf '%s\n' "$_o" | grep -qF "$5" \
      || { echo "doctor --selftest: FAIL ($1: a line that must NOT appear did: $5)"; sfail=1; }
  }
  # SWAS-1084 PR 3: the words follow design C11 (one account, the old spelling named); the cells below pin the new text
  _rel_expect rel-solo "$_fgd/dial-solo" '' 'merge relationship: one account (below the minimum), old spelling solo — the recorded GO is self-asserted'
  _rel_expect rel-team "$_fgd/dial-team" '' 'merge relationship: team — a non-author forge approval plus the owner'"'"'s recorded GO'
  _rel_expect rel-undeclared "$_fgd/dial-none" '' 'merge relationship: undeclared — reads team; one forge account? declare MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=<your login> in .kit/dials.conf, record your merge GO on that PR (promotion-verify.sh record --gate merge --rung integration), then merge it yourself (docs/adoption/vc-hosts.md)'
  _rel_expect rel-disagree "$_fgd/dial-solo" "$_fgd/gov-team" 'merge relationship: CLAUDE.md says Governance: team, .kit/dials.conf says solo (old spelling of one-account) — reads team' 'merge relationship: one account'
  # a Governance `solo` alone grants nothing and is NOT a disagreement (incept stamps it by default): undeclared, no disagreement line
  _rel_expect rel-gov-solo-alone "$_fgd/dial-none" "$_fgd/gov-solo" 'merge relationship: undeclared — reads team; one forge account? declare MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=<your login> in .kit/dials.conf, record your merge GO on that PR (promotion-verify.sh record --gate merge --rung integration), then merge it yourself (docs/adoption/vc-hosts.md)' 'CLAUDE.md says'
  # an unreadable declaration says so (the seam names nothing) and reads team in the verbs
  _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'merge relationship: unknown' \
    || { echo "doctor --selftest: FAIL (rel-unreadable: an unreadable declaration did not say so)"; sfail=1; }
  # branch protection: 200 -> enforced; each 403/404 by its TEXT; the exit code is the push login's in every case (LOAD-BEARING)
  _fg_pr=200; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'branch protection: enforced on main' \
    || { echo "doctor --selftest: FAIL (prot-200: a 200 did not render 'enforced on main')"; sfail=1; }
  [ "$_frc" = "$_push_rc" ] || { echo "doctor --selftest: FAIL (prot-200: the protection line changed the exit to $_frc)"; sfail=1; }
  # SWAS-361 (352g F11): the same read names dismiss_stale_reviews. Off -> WARN naming the setting, counted; on -> the exact line, no WARN.
  _fg_pr=staleoff; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'branch protection: enforced on main — WARN: dismiss_stale_reviews not on' \
    || { echo "doctor --selftest: FAIL (prot-staleoff: dismissal off did not WARN naming dismiss_stale_reviews)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 1' \
    || { echo "doctor --selftest: FAIL (prot-staleoff: the stale-dismissal WARN was not counted)"; sfail=1; }
  [ "$_frc" = "$_push_rc" ] || { echo "doctor --selftest: FAIL (prot-staleoff: the WARN changed the exit to $_frc)"; sfail=1; }
  _fg_pr=norule; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'WARN: no PR-review rule' \
    || { echo "doctor --selftest: FAIL (prot-norule: a body with no PR-review block did not say 'no PR-review rule')"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 1' \
    || { echo "doctor --selftest: FAIL (prot-norule: the no-PR-review-rule WARN was not counted)"; sfail=1; }
  _fg_pr=200; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'dismiss_stale_reviews' \
    && { echo "doctor --selftest: FAIL (prot-staleon: dismissal on still named dismiss_stale_reviews - wolf crying)"; sfail=1; } || true
  # SWAS-361 load-bearing mutant stale-test-off: the temp copy never reads dismissal as off, so the staleoff cell would be red.
  if _mut_make stale-test-off 's/\[ "$_fp_stale" = off \]/[ "$_fp_stale" = never ]/'; then
    : > "$_fgd/flog"; printf '%s' push > "$_fgd/fmode"; printf '%s' staleoff > "$_fgd/fprot"
    _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="$_gh_o" DOCTOR_FORGE_TODAY=2026-10-12 \
      DOCTOR_FORGE_PUSHURL='' DOCTOR_FORGE_HELPER='' DOCTOR_FORGE_SEATCONF="$_fgd/seat.conf" \
      DOCTOR_FORGE_DIALS='' DOCTOR_FORGE_GOV='' \
      GH_TOKEN='' GITHUB_TOKEN='' GITHUB_PERSONAL_ACCESS_TOKEN='' \
      sh "$_mut_dir/scripts/doctor.sh" --selftest-e2e 2>&1) || true
    printf '%s\n' "$_o" | grep -qxF 'branch protection: enforced on main' \
      || { echo "doctor --selftest: FAIL (mutant stale-test-off: the mutated copy never rendered the protection line - vacuous)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'WARN: dismiss_stale_reviews not on' \
      && { echo "doctor --selftest: FAIL (mutant stale-test-off survived: the prot-staleoff cell would stay green)"; sfail=1; } || true
    rm -rf "$_mut_dir" 2>/dev/null || true
    _fg_pr=200
  fi
  _fg_pr=upgrade; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'branch protection: unprotected: convention tier — this plan cannot enforce protection on a private repository (a public repository or a paid plan can)' \
    || { echo "doctor --selftest: FAIL (prot-upgrade: the upgrade-text 403 did not render unprotected: convention tier)"; sfail=1; }
  [ "$_frc" = "$_push_rc" ] \
    || { echo "doctor --selftest: FAIL (prot-upgrade: the upgrade-text 403 changed doctor's exit from $_push_rc to $_frc - the line must stay INFO)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'SELFTEST forge warn counted: 0' \
    || { echo "doctor --selftest: FAIL (prot-upgrade: the unprotected line counted a warn)"; sfail=1; }
  _fg_pr=notfound; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF 'branch protection: unprotected: convention tier — no protection rule on main' \
    || { echo "doctor --selftest: FAIL (prot-404: 'Branch not protected' did not render the no-rule reason)"; sfail=1; }
  # matched on the TEXT, never on rc alone: a 403 that is NOT the upgrade message must not read as unprotected
  _fg_pr=plain403; _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'unprotected' \
    && { echo "doctor --selftest: FAIL (prot-plain403: a 403 without the upgrade text read as unprotected - rc alone is not the signal)"; sfail=1; } || true
  printf '%s\n' "$_o" | grep -qxF 'branch protection: not readable — the read failed (not the plan-upgrade answer and not a missing rule)' \
    || { echo "doctor --selftest: FAIL (prot-plain403: a plain 403 did not render 'not readable')"; sfail=1; }
  _fg_pr=200
  # N/A states reuse the identity states: a non-GitHub origin is never asked, and CI's 403 is N/A for the protection line too
  _fg_run push 'https://gitlab.example.com/acme/widgets.git'
  printf '%s\n' "$_o" | grep -qxF 'branch protection: N/A — no forge adapter for gitlab.example.com' \
    || { echo "doctor --selftest: FAIL (prot-nohost: a non-GitHub origin did not render N/A naming the missing adapter)"; sfail=1; }
  [ ! -s "$_fgd/flog" ] || { echo "doctor --selftest: FAIL (prot-nohost: the forge was asked about a non-GitHub origin)"; sfail=1; }
  _fg_run ci "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF "branch protection: N/A — this credential cannot read its own identity (HTTP 403, as under CI's GITHUB_TOKEN)" \
    || { echo "doctor --selftest: FAIL (prot-ci: CI's 403 did not render N/A for the protection line)"; sfail=1; }
  # REAL-PATH leg: a real run (no seam) reads origin's DEFAULT BRANCH with git — a solo declaration on origin's main renders the solo line
  _rd=$(mktemp -d); _rdo=$(mktemp -d); _rdh=$(mktemp -d)
  mkdir -p "$_rd/scripts"; cp "$0" "$_rd/scripts/doctor.sh"
  git init -q --bare "$_rdo"
  git init -q "$_rd"
  git -C "$_rd" config user.email doc@example.com; git -C "$_rd" config user.name doc
  _rd_b=$(printf 'MERGE_RELATIONSHIP=solo\n' | git -C "$_rd" hash-object -w --stdin)
  _rd_s=$(printf '100644 blob %s\tdials.conf\n' "$_rd_b" | git -C "$_rd" mktree)
  _rd_t=$(printf '040000 tree %s\t.kit\n' "$_rd_s" | git -C "$_rd" mktree)
  _rd_c=$(git -C "$_rd" commit-tree "$_rd_t" -m base)
  git -C "$_rd" remote add origin "$_rdo"
  git -C "$_rd" push -q origin "$_rd_c:refs/heads/main" 2>/dev/null || true
  # SWAS-680: the real read goes to a network URL only: origin is ssh://fixture<bare> over a GIT_SSH_COMMAND shim (answers git's -G probe with exit 1), and the real preflight clears the checkout
  printf '#!/bin/sh\n[ "$1" = -G ] && exit 1\nshift\nPATH="$(git --exec-path):$PATH"; export PATH\nexec sh -c "$*"\n' > "$_rdh/ssh-shim.sh"; chmod 755 "$_rdh/ssh-shim.sh"
  git -C "$_rd" remote set-url origin "ssh://fixture$_rdo"; cp scripts/preflight.sh "$_rd/scripts/preflight.sh"
  _o=$(HOME="$_rdh" GIT_SSH_COMMAND="$_rdh/ssh-shim.sh" sh "$_rd/scripts/doctor.sh" 2>&1) || true
  printf '%s\n' "$_o" | grep -qxF 'merge relationship: one account (below the minimum), old spelling solo — the recorded GO is self-asserted' \
    || { echo "doctor --selftest: FAIL (rel-real: a real run did not read origin's default branch and render the one-account line)"; sfail=1; }
  # ...and a dials.conf that is a SYMLINK entry (mode 120000; its blob text is the link target, here a solo line) is NOT read: the
  # verbs read team for it, so doctor must never print solo. Red against a plain `git show` read, which prints the target text.
  _rd_b2=$(printf 'MERGE_RELATIONSHIP=solo' | git -C "$_rd" hash-object -w --stdin)
  _rd_s2=$(printf '120000 blob %s\tdials.conf\n' "$_rd_b2" | git -C "$_rd" mktree)
  _rd_t2=$(printf '040000 tree %s\t.kit\n' "$_rd_s2" | git -C "$_rd" mktree)
  _rd_c2=$(git -C "$_rd" commit-tree "$_rd_t2" -m linkbase)
  GIT_SSH_COMMAND="$_rdh/ssh-shim.sh" git -C "$_rd" push -q -f origin "$_rd_c2:refs/heads/main" 2>/dev/null || true
  _o=$(HOME="$_rdh" GIT_SSH_COMMAND="$_rdh/ssh-shim.sh" sh "$_rd/scripts/doctor.sh" 2>&1) || true
  printf '%s\n' "$_o" | grep -qF 'merge relationship: one account' \
    && { echo "doctor --selftest: FAIL (rel-real-symlink: a symlinked dials.conf on origin printed the one-account line; the verbs read team for it)"; sfail=1; } || true
  printf '%s\n' "$_o" | grep -qF "merge relationship: unknown - could not read .kit/dials.conf at origin's tip here" \
    || { echo "doctor --selftest: FAIL (rel-real-symlink: a symlinked dials.conf did not read as unknown for the tip/file cause)"; sfail=1; }
  rm -rf "$_rd" "$_rdo" "$_rdh" 2>/dev/null || true

  # SWAS-901 slice B (D1-D4): once origin's default branch reads solo, doctor prints the handover line (the declaring merge is a person's act;
  # from then on the agent merges on the recorded GO). It never prints it for team, undeclared or a Governance-team override, and its text is
  # the one the merge verbs print (a plain-text match in scripts/promotion-verify.sh). Seam runs; each mutant is a sed COPY of this script.
  _ho="From here the agent merges on your recorded GO; the owner's per-PR act is the GO only."
  printf 'MERGE_RELATIONSHIP=solo\n' > "$_fgd/ho-solo.dials"; printf 'MERGE_RELATIONSHIP=team\n' > "$_fgd/ho-team.dials"
  printf -- '- **Governance** (§ solo/team): team — non-author approval\n' > "$_fgd/ho-team.gov"
  _ho_run() {  # <doctor script> <dials file|''> <CLAUDE.md file|''> [<protection answer> = 200]: one seam run, output in _o
    : > "$_fgd/flog"; printf '%s' push > "$_fgd/fmode"; printf '%s' "${4:-200}" > "$_fgd/fprot"
    _o=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_KITCURRENT_CMD=true \
      DOCTOR_FORGE_CMD="sh $_fgd/fstub" DOCTOR_FORGE_ORIGIN="$_gh_o" DOCTOR_FORGE_TODAY=2026-10-12 \
      DOCTOR_FORGE_SEATCONF="$_fgd/seat.conf" DOCTOR_FORGE_DIALS="$2" DOCTOR_FORGE_GOV="$3" \
      GH_TOKEN='' GITHUB_TOKEN='' GITHUB_PERSONAL_ACCESS_TOKEN='' \
      sh "$1" --selftest-e2e 2>&1) || true
  }
  _ho_has() { printf '%s\n' "$_o" | grep -qxF "$_ho"; }
  _ho_d1() { _ho_run "$1" "$_fgd/ho-solo.dials" ''; _ho_has; }
  _ho_d2() { _ho_run "$1" "$_fgd/ho-team.dials" ''; ! _ho_has; }
  _ho_d3() { _ho_run "$1" "$_fgd/ho-solo.dials" "$_fgd/ho-team.gov"; ! _ho_has; }
  _ho_d4() { grep -qF "\"$_ho\"" "$1" && grep -qF "\"$_ho\"" scripts/promotion-verify.sh; }   # both carry the whole line, double-quoted, as plain text
  _ho_cell() {  # <label> <fn> <desc>: the cell on the real script must hold
    if "$2" "$0"; then :; else echo "doctor --selftest: FAIL ($1: $3)"; sfail=1; fi
  }
  _ho_mut() {  # <label> <fn> <sed> <desc>: the same cell against a sed copy must NOT hold
    _hom="$_fgd/ho-mut-$1"; rm -rf "$_hom"; mkdir -p "$_hom/scripts"; sed "$3" "$0" > "$_hom/scripts/doctor.sh"
    if cmp -s "$0" "$_hom/scripts/doctor.sh"; then echo "doctor --selftest: FAIL ($1: the mutant did not apply)"; sfail=1; return 0; fi
    if "$2" "$_hom/scripts/doctor.sh"; then echo "doctor --selftest: FAIL ($1: $4 -- the mutant survived)"; sfail=1; fi
  }
  _ho_cell D1 _ho_d1 "a solo default branch did not print the handover line"
  _ho_mut D1m _ho_d1 '/# MUT-HANDOVER$/d' "without the print the solo cell is not load-bearing"
  _ho_cell D2 _ho_d2 "a team default branch printed the handover line"
  _ho_mut D2m _ho_d2 's/^  case "\$FG_REL_DIAL:\$FG_REL_GOV" in$/  case "solo:$FG_REL_GOV" in/' "reading every dial as solo prints the line for team"
  _ho_cell D3 _ho_d3 "a Governance team line over a solo dial printed the handover line"
  _ho_mut D3m _ho_d3 's/^    solo:team)$/    xsolo:team)/' "without the Governance override a team line cannot hold the handover back"
  # D5-D7: a solo tree whose protection still requires ONE approval can never let the agent merge: doctor says so (INFO, never a warn or an exit change).
  _ho_adv='branch protection: solo-declared but approvals=1'
  _ho_d5() { _ho_run "$1" "$_fgd/ho-solo.dials" '' count1; printf '%s\n' "$_o" | grep -qF "$_ho_adv"; }
  _ho_d6() { _ho_run "$1" "$_fgd/ho-team.dials" '' count1; ! printf '%s\n' "$_o" | grep -qF "$_ho_adv"; }
  _ho_d7() { _ho_run "$1" "$_fgd/ho-solo.dials" '' count0; ! printf '%s\n' "$_o" | grep -qF "$_ho_adv"; }
  _ho_cell D5 _ho_d5 "a solo tree at approvals=1 got no advisory"
  _ho_mut D5m _ho_d5 '/# MUT-SOLOADV$/d' "without the advisory a locked-out solo tree reads clean"
  _ho_cell D6 _ho_d6 "a team tree at approvals=1 got the solo advisory"
  _ho_mut D6m _ho_d6 's/ \&\& \[ "\${FG_REL_DIAL:-}" = solo \]//' "an advisory that ignores the dial speaks to team repositories"
  _ho_cell D7 _ho_d7 "a solo tree at approvals=0 got the approvals=1 advisory"
  _ho_mut D7m _ho_d7 's/\[ "\${FG_PROT_COUNT:-}" = 1 \]/[ "${FG_PROT_COUNT:-}" -le 1 ]/' "an advisory that fires at 0 as well speaks to a repository that is already unlocked"
  # D8 (E6 S-1): a repository that no longer reads solo but whose protection requires ZERO approvals (it left solo without --replace --team) is told so (WARN).
  _ho_d8() { _ho_run "$1" "$_fgd/ho-team.dials" '' count0; printf '%s\n' "$_o" | grep -qF 'branch protection: WARN — zero required approvals'; }
  _ho_d9() { _ho_run "$1" "$_fgd/ho-solo.dials" '' count0; ! printf '%s\n' "$_o" | grep -qF 'branch protection: WARN — zero required approvals'; }
  _ho_cell D8 _ho_d8 "a team tree at approvals=0 got no WARN"
  _ho_mut D8m _ho_d8 '/# MUT-ZEROWARN$/d' "without the WARN a repository that left solo keeps a required check that passes for everyone"
  _ho_cell D9 _ho_d9 "a solo tree at approvals=0 (the intended state) got the zero-approvals WARN"
  _ho_cell D4 _ho_d4 "the handover line differs between doctor and the merge verbs"
  _ho_mut D4m _ho_d4 's/the owner'"'"'s per-PR act is the GO only/the owner'"'"'s per-PR act is the GO alone/' "a changed word in doctor's copy is not caught"
  rm -f "$_fgd"/ho-*.dials "$_fgd/ho-team.gov" 2>/dev/null || true

  # — SWAS-1084 PR 3: A2 (the declared agent), A4 (the approvers), A5 (fallback consistency), the login rule, the identities line, C11.
  #   Each dial fixture is a printf format, so its \n, \r and \033 build the bytes at run time (no literal control byte in this file). The
  #   session login is agent-fixture; the owner the repository read answers is the `fowner` file; `frfail` makes that read exit non-zero.
  _tkn='token-kind=held (not checked: SWAS-1210)'
  _idr_o=''
  _idr() {  # <dial format> [owner login] [owner type] [flags] [mode] [CLAUDE.md fixture]: one seam run; output in _o, rc in _frc
    # shellcheck disable=SC2059  # the dial text is a printf format on purpose
    printf "$1" > "$_fgd/idial"
    if [ -n "${2:-}" ]; then printf '%s\n%s\n' "$2" "${3:-User}" > "$_fgd/fowner"; else rm -f "$_fgd/fowner"; fi
    _fg_dl="$_fgd/idial"; _fg_gv="${6:-}"
    _fg_run "${5:-push}" "${_idr_o:-$_gh_o}" "${4:-}"
    _fg_dl=''; _fg_gv=''; rm -f "$_fgd/fowner"
  }
  _idhas() { printf '%s\n' "$_o" | grep -qxF -- "$1"; }
  _idin() { printf '%s\n' "$_o" | grep -qF -- "$1"; }
  _idc() { if "$2"; then :; else echo "doctor --selftest: FAIL ($1: $3)"; sfail=1; fi; }
  _c39=$(printf '%039d' 0 | tr 0 a); _c40=$(printf '%040d' 0 | tr 0 a)
  _od='MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\n'
  _nofb='one account (below the minimum)'
  # A2
  _ca_match() { _idr 'AGENT_LOGIN=agent-fixture\n' '' '' '--as agent'; [ "$_frc" = 0 ] && _idhas 'declared agent: PASS - this session is the declared agent agent-fixture'; }
  _ca_mismatch() { _idr 'AGENT_LOGIN=other-login\n' '' '' '--as agent'; [ "$_frc" = 1 ] && _idhas 'declared agent: FAIL - this session (agent-fixture) is not the declared agent (other-login)'; }
  _ca_case() { _idr 'AGENT_LOGIN=AGENT-Fixture\n' '' '' '--as agent'; [ "$_frc" = 0 ] && _idhas 'declared agent: PASS - this session is the declared agent AGENT-Fixture'; }
  _ca_undecl() { _idr 'KIT_PUSH_DECL=enforce\n' '' '' '--as agent'; [ "$_frc" = 0 ] && _idhas "declared agent: N/A - no well-formed AGENT_LOGIN on origin's default branch"; }
  _ca_malf() { _idr 'AGENT_LOGIN=a b\n' '' '' '--as agent'; [ "$_frc" = 0 ] && _idhas "declared agent: N/A - no well-formed AGENT_LOGIN on origin's default branch" && _idin 'agent=malformed (n/a)'; }
  _idc forge-declared-agent-match _ca_match "a session equal to the declared agent did not read PASS with rc 0"
  _idc forge-declared-agent-mismatch _ca_mismatch "a session that is not the declared agent did not exit 1 with the FAIL line (design C2)"
  _idc forge-declared-agent-case _ca_case "the declared agent in another case did not match"
  _idc forge-declared-agent-undeclared _ca_undecl "an undeclared agent did not read N/A with rc 0"
  _idc forge-declared-agent-malformed _ca_malf "a malformed AGENT_LOGIN did not read N/A with agent=malformed and rc 0"
  # A4
  _cp_none() { _idr 'AGENT_LOGIN=agent-fixture\n' '' '' '--as agent'; _idhas 'approvers: none declared: land will take any non-author Approve'; }
  _cp_count() { _idr 'APPROVER=apvr-one\nAPPROVER=APVR-ONE\nAPPROVER=apvr-two\n' '' '' '--as agent'; _idhas 'approvers: 2 declared' && ! _idin 'apvr-'; }
  _cp_agent() {
    _idr 'AGENT_LOGIN=agent-fixture\nAPPROVER=owner-login\nAPPROVER=AGENT-fixture\n' '' '' '--as agent'
    [ "$_frc" = 1 ] && _idhas 'approvers: FAIL - an APPROVER line names the declared agent; the agent never approves' || return 1
    _idr 'AGENT_LOGIN=agent-fixture\nAPPROVER=AGENT-fixture\n'
    _idhas 'SELFTEST forge warn counted: 1' && [ "$_frc" = "$_push_rc" ]
  }
  _cp_malf() {
    _idr 'AGENT_LOGIN=agent-fixture\nAPPROVER=a b\nAPPROVER=ok-one\n' '' '' '--as agent'
    _idhas 'approvers: malformed - read as not declared' || return 1
    _idr 'AGENT_LOGIN=agent-fixture\nAPPROVER=a b\nAPPROVER=ok-one\n'
    _idin 'approvers=malformed; '
  }
  _idc forge-approvers-none-advisory _cp_none "no APPROVER line did not read the advisory"
  _idc forge-approvers-count _cp_count "folded approvers did not read '2 declared' with no login printed"
  _idc forge-approver-is-agent-fail _cp_agent "an approver equal to the agent did not exit 1 under --as agent, or did not count one warn in the default run"
  _idc forge-approver-malformed _cp_malf "a malformed APPROVER line did not void the whole set"
  # A5
  _cf_ok() { _idr "$_od" acme-owner User; _idin 'fallback=consistent; ' && _idhas "merge relationship: $_nofb — the recorded GO is self-asserted"; }
  _cf_notowner() { _idr 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=other-login\n' acme-owner User; _idin 'fallback=reads team: agent login is not the owner; ' && ! _idin "$_nofb"; }
  _cf_noagent() { _idr 'MERGE_RELATIONSHIP=one-account\n' acme-owner User; _idin 'fallback=reads team: no agent login; ' && ! _idin "$_nofb"; }
  _cf_unread() { _idr "$_od"; _idin 'fallback=unverified (owner unread); ' && ! _idin "$_nofb" && _idhas 'SELFTEST forge warn counted: 0'; }
  _cf_url() {
    _idr_o='https://github.com/acme-agent/widgets.git'
    _idr 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-agent\n' acme-owner User
    _idr_o=''
    _idin 'fallback=reads team: agent login is not the owner; ' && ! _idin "$_nofb"
  }
  _cf_rcfail() {
    printf x > "$_fgd/frfail"; _idr "$_od" acme-owner User; rm -f "$_fgd/frfail"
    _idin 'fallback=unverified (owner unread); ' && ! _idin "$_nofb" || return 1
    # _dr_bounded drops the stdout of a read that fails, so the stub path alone never shows the rc flag: drive _fg_rel_a5 directly with an
    # owner present and FG_AROK=0 (an owner line seen next to a non-zero rc must never read consistent; E4 C3, L4)
    sed -n '/^_fg_lc() /p;/^_fg_rel_a5() {$/,/^}$/p' "${_fg_script:-$0}" > "$_fgd/a5.sh"
    _ra5=$(FG_REL_SPELL=one-account; FG_REL_ASTATE=ok; FG_REL_AGENTV=acme-owner; FG_STATE=unreadable; FG_AROK=0; FG_AOWNER=acme-owner; FG_ATYPE=User; FG_REL_DIAL=solo
      . "$_fgd/a5.sh"; _fg_rel_a5; printf '%s' "$FG_REL_A5")
    rm -f "$_fgd/a5.sh"
    [ "$_ra5" = unverified ]
  }
  _idc forge-fallback-consistent _cf_ok "an agent equal to the API owner (a User) did not read consistent with the C11 line"
  _idc forge-fallback-agent-not-owner _cf_notowner "an agent that is not the owner did not read team"
  _idc forge-fallback-no-agent _cf_noagent "one-account with no AGENT_LOGIN did not read team"
  _idc forge-fallback-owner-unread _cf_unread "an unread owner did not read unverified, or counted a warn"
  _idc forge-fallback-url-owner-differs _cf_url "the URL's owner (the agent) was used instead of the API's owner"
  _idc forge-fallback-repo-read-failed _cf_rcfail "a repository read that printed an owner and then failed read consistent (E4 C3, L4)"
  # the login gate
  _cl_rule() {
    for _cl_c in "ok:$_c39" "bad:$_c40" 'ok:x[bot]' "ok:${_c39}[bot]" 'bad:[bot]' 'bad:x[bot][bot]' 'bad:x[BOT]'; do
      _cl_v=${_cl_c#*:}
      _idr "AGENT_LOGIN=$_cl_v\n"
      if [ "${_cl_c%%:*}" = ok ]; then _idin "agent=$_cl_v (" || return 1; else _idin 'agent=malformed (n/a)' || return 1; fi
    done
  }
  _cq_never() {
    _idr 'AGENT_LOGIN=agent-fixture\n' '' '' '' badlogin
    _idin 'agent=agent-fixture (session unread)' || return 1
    _idr 'AGENT_LOGIN=a b\n' '' '' '' badlogin
    _idin 'agent=malformed (n/a)' || return 1
    _idr "$_od" 'bad owner!' User
    _idin 'fallback=unverified (owner unread); ' && ! _idin "$_nofb"
  }
  _idc doctor-login-rule-cases _cl_rule "the login rule (a 39-byte core, a 40-byte core, [bot] once) did not hold"
  _idc login-gate-question-never-equal _cq_never "a gated ? compared equal, or read a session, an agent or an owner"
  # the identities line
  _ci_exact() {
    _idr 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=agent-fixture\nAPPROVER=owner-login\nAPPROVER=OWNER-login\nAPPROVER=other-login\n' agent-fixture User
    _idhas "identities: agent=agent-fixture (this session); approvers=2 declared; fallback=consistent; $_tkn"
  }
  _ci_unread() { _fg_run push "$_gh_o"; _idhas "identities: agent=unread (n/a); approvers=unread; fallback=unread; $_tkn"; }
  _ci_token() {
    for _ct_d in 'AGENT_LOGIN=agent-fixture\n' 'KIT_PUSH_DECL=enforce\n' 'AGENT_LOGIN=a b\n' "$_od"; do
      _idr "$_ct_d" acme-owner User
      _ct_l=$(printf '%s\n' "$_o" | grep -E '^identities: agent=')
      case "$_ct_l" in *"; $_tkn") ;; *) return 1 ;; esac
      case "$_ct_l" in *PASS*) return 1 ;; esac
    done
    _fg_run push "$_gh_o"
    _ct_l=$(printf '%s\n' "$_o" | grep -E '^identities: agent=')
    case "$_ct_l" in *"; $_tkn") ;; *) return 1 ;; esac
    _idr 'KIT_PUSH_DECL=enforce\n'
    _idhas "identities: notice - no AGENT_LOGIN or APPROVER line in .kit/dials.conf on origin's default branch; see docs/adoption/vc-hosts.md"
  }
  _idc identities-line-exact _ci_exact "the identities line is not the exact bytes of plan section 6"
  _idc identities-line-unread _ci_unread "an unread dial did not print the unread identities line"
  _idc identities-token-kind-held _ci_token "the token-kind literal moved, a state printed PASS, or the notice is missing"
  # C11
  _cc_line() {
    _idr "$_od" acme-owner User
    _idhas "merge relationship: $_nofb — the recorded GO is self-asserted" && _idhas "$_ho" || return 1
    _idr 'MERGE_RELATIONSHIP=solo\n'
    _idhas "merge relationship: $_nofb, old spelling solo — the recorded GO is self-asserted" && _idhas "$_ho"
  }
  _cc_warn() {
    _idr "$_od" acme-owner User
    _idhas 'SELFTEST forge warn counted: 1' && [ "$_frc" = "$_push_rc" ] || return 1
    _idr 'MERGE_RELATIONSHIP=solo\n'
    _idhas 'SELFTEST forge warn counted: 1' || return 1
    _idr 'MERGE_RELATIONSHIP=team\n'
    _idhas 'SELFTEST forge warn counted: 0'
  }
  _idc forge-rel-one-account-line _cc_line "the fallback did not print design C11's exact line (or the alias wording) beside the handover line"
  _idc forge-rel-fallback-warn-counted _cc_warn "the fallback line did not count exactly one warn (and no exit change), or a team line counted one"
  # C4b
  _cg_gated() {
    _esc=$(printf '\033')
    _idr 'AGENT_LOGIN=::set-output name=x::y\nAPPROVER=::notice::z\n'
    _idin 'agent=malformed (n/a); approvers=malformed; ' && ! _idin '::set-output' && ! _idin '::notice' || return 1
    _idr 'AGENT_LOGIN=a\033[31mb\n'
    _idin 'agent=malformed (n/a)' && ! _idin "$_esc"
  }
  _idc dials-value-gated _cg_gated "a declared value with a control byte or :: text reached the output raw"
  # the parity table F1-F26 (plan section 4): a dial text, a CLAUDE.md fixture and an owner, with the reading the line prints
  _drp_row() {  # <fallback|team> <dial format> [CLAUDE.md fixture] [owner login] [owner type]
    _idr "$2" "${4:-acme-owner}" "${5:-User}" '' push "${3:-}"
    if _idin "$_nofb"; then _dr_got=fallback; else _dr_got=team; fi
    [ "$_dr_got" = "$1" ]
  }
  _drp() {
    _drp_row fallback 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\n' || return 1   # F1
    _drp_row team 'MERGE_RELATIONSHIP=one-account\n' || return 1   # F2
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=other-login\n' || return 1   # F3
    _drp_row fallback 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=ACME-Owner\n' || return 1   # F4
    for _dp_v in 'acme owner' '"acme-owner"' "$_c40" ''; do   # F5
      _drp_row team "MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=$_dp_v\n" || return 1
    done
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\nAGENT_LOGIN=other-login\n' || return 1   # F6
    _drp_row fallback 'MERGE_RELATIONSHIP=solo\n' || return 1   # F7
    _drp_row team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=other-login\n' || return 1   # F8, F16
    _drp_row team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=a b\n' || return 1   # F9
    _drp_row team "$_od" "$_fgd/gov-team" || return 1   # F10, F17
    _drp_row team "$_od" '' acme-owner Organization || return 1   # F11
    _drp_row team 'MERGE_RELATIONSHIP=One-Account\nAGENT_LOGIN=acme-owner\n' || return 1   # F12
    _drp_row team 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=acme-owner\n' || return 1   # F13
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner[bot]\n' || return 1   # F14
    _drp_row fallback "MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=$_c39\n" '' "$_c39" User || return 1   # F15
    _drp_row team "MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=$_c40\n" '' "$_c40" User || return 1   # F15
    _drp_row team 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=acme-owner\n' "$_fgd/gov-team" || return 1   # F18
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\nAGENT_LOGIN=acme-owner\n' || return 1   # F19
    _drp_row fallback 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=  acme-owner  \n' || return 1   # F20
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner extra\n' || return 1   # F21
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner # note\n' || return 1   # F22
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN="acme-owner"\n' || return 1   # F23
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\r\n' || return 1   # F24
    _drp_row fallback 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=acme-owner\nAPPROVER=a b\n' || return 1   # F25
    _idin 'approvers=malformed; ' || return 1
    _drp_row team 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=\n' || return 1   # F26
  }
  _idc doctor-rel-parity _drp "a row of the parity table F1-F26 read the wrong way"
  # forge-as-agent-dial-read-gated: a seam run never consults the plants gate (it reads fixtures), so the cell drives _fg_plants_gate directly:
  # the function is cut out of the script under test and run in a scratch tree whose preflight.sh prints a finding, then a clean report.
  _cgate() {
    _gt=$(mktemp -d); mkdir -p "$_gt/scripts"
    sed -n '/^_fg_plants_gate() {$/,/^}$/p' "${_fg_script:-$0}" > "$_gt/gate.sh"
    printf '#!/bin/sh\nprintf "  warn git-plants: a finding\\n"\n' > "$_gt/scripts/preflight.sh"
    _gs1=$(cd "$_gt" && _git_skip='' && . ./gate.sh && _fg_plants_gate && printf '%s' "$_git_skip")
    printf '#!/bin/sh\nprintf "  ok   git-plants: clean\\n"\n' > "$_gt/scripts/preflight.sh"
    _gs0=$(cd "$_gt" && _git_skip='' && . ./gate.sh && _fg_plants_gate && printf '%s' "$_git_skip")
    rm -rf "$_gt"
    [ "$_gs1" = 1 ] && [ "$_gs0" = 0 ]
  }
  _idc forge-as-agent-dial-read-gated _cgate "the --as agent plants gate did not leave _git_skip 1 on a finding and 0 on a clean report"
  # as-agent-calls-plants-gate: a structural pin (a seam run never reaches the call): in _fg_agent the line that calls the gate comes before the
  # line that reads the dial and carries no _git_skip test
  _cpin() {
    sed -n '/^_fg_agent() {$/,/^}$/p' "${_fg_script:-$0}" > "$_fgd/ag.sh"
    _pn_g=$(grep -n '^[^#]*_fg_plants_gate' "$_fgd/ag.sh" | sed -n '1s/:.*//p')
    _pn_r=$(grep -n '^[^#]*_fg_rel_read' "$_fgd/ag.sh" | sed -n '1s/:.*//p')
    _pn_l=$(grep '^[^#]*_fg_plants_gate' "$_fgd/ag.sh" | sed -n 1p)
    rm -f "$_fgd/ag.sh"
    [ -n "$_pn_g" ] && [ -n "$_pn_r" ] && [ "$_pn_g" -lt "$_pn_r" ] || return 1
    case "$_pn_l" in *_git_skip*) return 1 ;; esac
    return 0
  }
  _idc as-agent-calls-plants-gate _cpin "_fg_agent does not call _fg_plants_gate before _fg_rel_read, or the call carries a _git_skip test"
  # identities-gov-team-off (reviewer M2): a Governance team line turns the fallback off, so the identities field reads off, never consistent
  _cgv() {
    _idr "$_od" acme-owner User '' push "$_fgd/gov-team"
    _idin 'fallback=off; ' && ! _idin "$_nofb" || return 1
    _idr 'MERGE_RELATIONSHIP=solo\nAGENT_LOGIN=acme-owner\n' acme-owner User '' push "$_fgd/gov-team"
    _idin 'fallback=off; ' && ! _idin "$_nofb"
  }
  _idc identities-gov-team-off _cgv "a Governance team line left the identities fallback field at consistent (F17, F18)"
  # the mutants: each is a sed COPY of this script, and the cell named must go red against it
  _idm() {  # <name> <sed> <cell function> <why>
    # a cell argument that is not a defined function would "fail" and be counted as a kill: it is a FAIL of the selftest itself
    case "$(command -v "$3" 2>/dev/null || true)" in
      "$3") ;;
      *) echo "doctor --selftest: FAIL (mutant $1: no cell function '$3')"; sfail=1; return 0 ;;
    esac
    if _mut_make "$1" "$2" && sh -n "$_mut_dir/scripts/doctor.sh"; then
      _fg_script="$_mut_dir/scripts/doctor.sh"
      if "$3"; then echo "doctor --selftest: FAIL (mutant $1 survived: $4)"; sfail=1; fi
      _fg_script=''
    else
      [ ! -f "${_mut_dir:-/nonexistent}/scripts/doctor.sh" ] || { echo "doctor --selftest: FAIL (mutant $1 does not parse)"; sfail=1; }
    fi
    rm -rf "${_mut_dir:-/nonexistent}" 2>/dev/null || true
  }
  # shellcheck disable=SC2016  # sed scripts, literal on purpose
  _id_mutants() {
    _idm agentcmp '/# MUT-AGENTCMP$/s/"\$(_fg_lc "\$FG_REL_AGENTV")"/"$FG_REL_AGENTV"/' _ca_case "a declared agent folded on one side only still matches"
    _idm agentread '/# MUT-AGENTREAD$/s/.*/  :/' _ca_mismatch "without the dial read --as agent never sees a mismatch"
    _idm approveragent '/# MUT-APPROVERAGENT$/s/FG_REL_PAGENT=1/:/' _cp_agent "without the compare an approver that is the agent passes"
    _idm a5url '/# MUT-A5URL$/s/FG_AOWNER/FG_OWNER/' _cf_url "A5 compared the URL's owner, not the API's"
    _idm oneacctwords '/# MUT-ONEACCTWORDS$/s/one account (below the minimum)/solo/' _cc_line "the old solo words came back"
    _idm fallbackwarn '/# MUT-FALLBACKWARN$/s/FG_REL_WARN=1/FG_REL_WARN=0/' _cc_warn "the fallback line counted no warn"
    _idm valueprint '/# MUT-VALUEPRINT$/s/_il_a=\$FG_REL_ASTATE/_il_a=$FG_REL_AGENTRAW/' _cg_gated "a malformed declared value was printed raw"
    _idm sologrant-doc '/# MUT-SOLOGRANT-DOC$/s/.*/  return 0/' _drp "AGENT_LOGIN was ignored (F2, F3)"
    _idm a5rc '/# MUT-A5RC$/d' _cf_rcfail "A5 ignored the repository read's rc"
    _idm govoneacct-doc '/# MUT-GOVONEACCT-DOC$/s/FG_REL_GOV=team/[ "$FG_REL_SPELL" = one-account ] || FG_REL_GOV=team/' _drp "the Governance override skipped the one-account spelling (F10, F17)"
    _idm dialidiom-doc '/# MUT-DIALIDIOM-DOC$/s@.*@  printf "%s\\n" "$_fv_t" | sed -E "s/#.*$//; s/[[:space:]].*$//"@' _drp "the dial idiom was used for AGENT_LOGIN (F21, F22)"
    _idm botsuffix-doc '/# MUT-BOTSUFFIX-DOC$/s/=.*#/=$1 #/' _cl_rule "the [bot] suffix was dropped from the login rule"
    _idm agentplants '/# MUT-AGENTPLANTS$/s/.*/  _git_skip=0/' _cgate "the --as agent gate opened the dial read on a git-plants finding"
    _idm a5gov '/# MUT-A5GOV$/s/.*/  :/' _cgv "the identities field read consistent under a Governance team line"
    _idm agentgatecall '/# MUT-AGENTGATECALL$/d' _cpin "the --as agent path no longer calls the plants gate"
    _idm login64 '/# MUT-LOGIN64$/s/.*/  [ "${#1}" -le 64 ]/' _cl_rule "the 64-byte whole-value limit came back"
  }
  _id_mutants
  rm -f "$_fgd/idial" "$_fgd/frfail" "$_fgd/fowner" 2>/dev/null || true

  # --as agent: the gate
  _fg_run admin "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge: --as agent on an ADMIN login exited $_frc, expected 1)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'holds admin on acme/widgets' \
    || { echo "doctor --selftest: FAIL (forge: --as agent on admin did not say it holds admin)"; sfail=1; }
  _fg_run maintain "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge: --as agent on a MAINTAIN login exited $_frc, expected 1)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'holds maintain on acme/widgets' \
    || { echo "doctor --selftest: FAIL (forge: --as agent on maintain did not say it holds maintain)"; sfail=1; }
  _fg_run unreadable "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge: --as agent on an UNREADABLE permission exited $_frc, expected 1 - fail-closed)"; sfail=1; }
  _fg_run unauth "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge: --as agent when gh is unauthenticated exited $_frc, expected 1)"; sfail=1; }
  _fg_run pull "$_gh_o" '--as agent'
  [ "$_frc" = 1 ] || { echo "doctor --selftest: FAIL (forge: --as agent on a pull-only login exited $_frc, expected 1: a lane cannot push)"; sfail=1; }
  _fg_run push "$_gh_o" '--as agent'
  [ "$_frc" = 0 ] || { echo "doctor --selftest: FAIL (forge: --as agent on a push login exited $_frc, expected 0)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF 'forge identity: agent-fixture (User) — push on acme/widgets' \
    || { echo "doctor --selftest: FAIL (forge: --as agent on push did not name the login with push)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'POSTURE' \
    && { echo "doctor --selftest: FAIL (forge: --as agent ran the full posture, not the identity check only)"; sfail=1; } || true
  # LOAD-BEARING NEGATIVE (neutrality): a non-GitHub host is UNVERIFIED rc 2 naming the adapter, never FAIL rc 1
  _fg_run admin 'https://gitlab.example.com/acme/widgets.git' '--as agent'
  [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (forge: --as agent on a non-GitHub origin exited $_frc, expected 2 UNVERIFIED, never 1)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'UNVERIFIED — the kit has no forge adapter for gitlab.example.com' \
    || { echo "doctor --selftest: FAIL (forge: --as agent on a non-GitHub origin did not name the missing adapter)"; sfail=1; }
  # the usage parser: rc 2, and an unknown argument is never ignored
  for _fa in '--as' '--as human' '--as=' '--bogus' '--as agent --full' '--as agent extra'; do
    _fg_run push "$_gh_o" "$_fa"
    [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (forge: 'doctor $_fa' exited $_frc, expected 2 usage)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'usage: sparkwright doctor' \
      || { echo "doctor --selftest: FAIL (forge: 'doctor $_fa' did not print the usage line)"; sfail=1; }
  done
  # SWAS-355 usage cells (--boundary refusals; m4: --boundary-offline means nothing without --boundary). CI-hermetic: each runs under env -u CI -u GITHUB_ACTIONS.
  for _fa in '--boundary --full' '--boundary --quick' '--boundary --as agent' '--boundary-offline' '--require --boundary-offline'; do
    _frc=0
    # shellcheck disable=SC2086  # deliberate word-split of the flags
    _o=$(env -u CI -u GITHUB_ACTIONS sh "$0" --selftest-e2e $_fa 2>&1) || _frc=$?
    [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (boundary usage: 'doctor $_fa' exited $_frc, expected 2 usage)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF 'usage: sparkwright doctor' \
      || { echo "doctor --selftest: FAIL (boundary usage: 'doctor $_fa' did not print the usage line)"; sfail=1; }
  done
  # the token-expiry warning: only when the header is readable AND <= 30 days away; silence otherwise, and never a gate
  printf '2026-10-30 10:00:00 UTC' > "$_fgd/fexp"
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qF 'token expiry: 2026-10-30 (18 days) — WARN: renew' \
    || { echo "doctor --selftest: FAIL (forge: an expiry 18 days away did not warn)"; sfail=1; }
  [ "$_frc" = 0 ] || { echo "doctor --selftest: FAIL (forge: the expiry warning changed the exit to $_frc; it is a warning only)"; sfail=1; }
  printf '2027-10-12 10:00:00 UTC' > "$_fgd/fexp"
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qF 'token expiry' \
    && { echo "doctor --selftest: FAIL (forge: an expiry a year away warned - wolf crying)"; sfail=1; } || true
  : > "$_fgd/fexp"
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qF 'token expiry' \
    && { echo "doctor --selftest: FAIL (forge: an absent expiry header printed an expiry line - a guess)"; sfail=1; } || true
  # — the review round: push URL (M1), HTTPS helper (M2), seams-active marker (M3), URL parsing (L4), App/CI token (I1)
  # M3: an --as agent run under the seam flag says so on its first line; a default run carries no such marker
  _fg_run push "$_gh_o" '--as agent'
  [ "$(printf '%s\n' "$_o" | sed -n '1p')" = 'SELFTEST SEAMS ACTIVE — not a verdict' ] \
    || { echo "doctor --selftest: FAIL (forge: an --as agent run under --selftest-e2e did not open with the SELFTEST SEAMS ACTIVE marker)"; sfail=1; }
  _fg_run push "$_gh_o"
  printf '%s\n' "$_o" | grep -qF 'SELFTEST SEAMS ACTIVE' \
    && { echo "doctor --selftest: FAIL (forge: a default run carried the --as agent seams marker)"; sfail=1; } || true
  # M2: an HTTPS origin names git's credential helper (config, not a secret) and says doctor does not verify its identity
  _fg_hp='osxkeychain'
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qxF "forge credential: git push over HTTPS uses git's credential helper (osxkeychain); doctor does not verify its identity" \
    || { echo "doctor --selftest: FAIL (forge: an HTTPS origin did not render the credential-helper line)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qxF "agent identity: PASS — gh's login agent-fixture holds push only on acme/widgets" \
    || { echo "doctor --selftest: FAIL (forge: the PASS line did not say it is gh's login that holds push)"; sfail=1; }
  _fg_hp=''
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qxF "forge credential: git push over HTTPS uses git's credential helper (none set); doctor does not verify its identity" \
    || { echo "doctor --selftest: FAIL (forge: an HTTPS origin with no helper did not render 'none set')"; sfail=1; }
  _fg_hp='!f() { echo password=HELPERSECRET; }; f'
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qF 'HELPERSECRET' \
    && { echo "doctor --selftest: FAIL (forge: an inline credential helper's body reached doctor output)"; sfail=1; } || true
  _fg_hp=''
  # a helper given as an absolute path prints its basename only: the path can carry a local username
  _fg_hp='/Users/someone/bin/git-credential-foo'
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qxF "forge credential: git push over HTTPS uses git's credential helper (git-credential-foo); doctor does not verify its identity" \
    || { echo "doctor --selftest: FAIL (forge: an absolute-path helper did not render as its basename)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF '/Users' \
    && { echo "doctor --selftest: FAIL (forge: a helper path prefix reached doctor output)"; sfail=1; } || true
  _fg_hp=''
  # a helper scoped to github.com alone (credential.https://github.com.helper) is seen by the REAL git read, not the seam: an isolated
  # git tree, HOME and system config redirected, a fake gh that fails (the helper line prints on every readable-or-failed identity)
  _sd2=$(mktemp -d); _sh2=$(mktemp -d); _sb2=$(mktemp -d)
  git -C "$_sd2" init -q && git -C "$_sd2" remote add origin "$_gh_o"
  git -C "$_sd2" config 'credential.https://github.com.helper' scopedhelper
  mkdir -p "$_sd2/scripts"; cp "$0" "$_sd2/scripts/doctor.sh"
  printf '#!/bin/sh\nexit 1\n' > "$_sb2/gh"; chmod +x "$_sb2/gh"
  _o=$(HOME="$_sh2" GIT_CONFIG_NOSYSTEM=1 PATH="$_sb2:$PATH" sh "$_sd2/scripts/doctor.sh" 2>&1) || true
  printf '%s\n' "$_o" | grep -qxF "forge credential: git push over HTTPS uses git's credential helper (scopedhelper); doctor does not verify its identity" \
    || { echo "doctor --selftest: FAIL (forge: a URL-scoped credential helper was not named)"; sfail=1; }
  rm -rf "$_sd2" "$_sh2" "$_sb2" 2>/dev/null || true
  # M1 (LOAD-BEARING NEGATIVE): a push URL naming another repository, host or an unparseable remote is rc 2, never 0, and gh is never asked
  for _pu in 'https://github.com/acme/other.git' 'https://gitlab.example.com/acme/widgets.git' 'not a url' "https://github.com/acme/widgets.git
https://github.com/acme/other.git"; do
    _fg_pu=$_pu
    _fg_run push "$_gh_o" '--as agent'
    [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (forge: a push URL that differs from the fetch URL exited $_frc, expected 2 UNVERIFIED, never 0)"; sfail=1; }
    printf '%s\n' "$_o" | grep -qF "origin's push URL differs from its fetch URL" \
      || { echo "doctor --selftest: FAIL (forge: a differing push URL did not name the mismatch)"; sfail=1; }
    [ ! -s "$_fgd/flog" ] || { echo "doctor --selftest: FAIL (forge: the forge was asked although the push URL differed)"; sfail=1; }
  done
  _fg_pu='git@github.com:acme/widgets.git'
  _fg_run push "$_gh_o" '--as agent'
  [ "$_frc" = 0 ] || { echo "doctor --selftest: FAIL (forge: a push URL naming the same repository over SSH exited $_frc, expected 0)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'forge credential: origin is SSH' \
    || { echo "doctor --selftest: FAIL (forge: an SSH push URL did not raise the SSH advisory)"; sfail=1; }
  _fg_pu=''
  # L4: a URL whose authority disagrees with a URL parser, or a dot-segment owner, never yields a github.com repository
  for _bad in 'https://evil.example#@github.com/a/b' 'https://evil.example?@github.com/a/b' 'https://github.com/../x' 'https://github.com/a/..'; do
    _fg_run push "$_bad"
    printf '%s\n' "$_o" | grep -qxF 'forge identity: N/A — no forge adapter for an unrecognised origin' \
      || { echo "doctor --selftest: FAIL (forge: origin '$_bad' was not refused as an unrecognised origin)"; sfail=1; }
    [ ! -s "$_fgd/flog" ] || { echo "doctor --selftest: FAIL (forge: the forge was asked for origin '$_bad')"; sfail=1; }
  done
  # I1 (LOAD-BEARING NEGATIVE): a token that cannot read its own identity (an App installation or CI token) is UNVERIFIED rc 2, not FAIL
  _fg_run ci "$_gh_o" '--as agent'
  [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (forge: --as agent under a 403 identity read exited $_frc, expected 2 UNVERIFIED)"; sfail=1; }
  printf '%s\n' "$_o" | grep -qF 'confirm on the App'"'"'s settings that it holds no Administration permission' \
    || { echo "doctor --selftest: FAIL (forge: a 403 identity read did not point at the App's Administration permission)"; sfail=1; }
  # a non-403 failure is unreadable-and-fail-closed with its own sentence
  _fg_run unauth "$_gh_o"
  printf '%s\n' "$_o" | grep -qxF "forge identity: not readable — could not read the login (gh is unauthenticated or the forge is unreachable; run 'gh auth status')" \
    || { echo "doctor --selftest: FAIL (forge: an unauthenticated read did not render its sentence)"; sfail=1; }
  # no origin at all: UNVERIFIED rc 2 under --as agent
  _fg_run push '' '--as agent'
  [ "$_frc" = 2 ] || { echo "doctor --selftest: FAIL (forge: --as agent with no origin exited $_frc, expected 2)"; sfail=1; }
  # an expired token warns (and stays a warning)
  printf '2026-10-01 10:00:00 UTC' > "$_fgd/fexp"
  _fg_run push "$_gh_o" '--as agent'
  printf '%s\n' "$_o" | grep -qF 'token expiry: 2026-10-01 (expired) — WARN: renew' \
    || { echo "doctor --selftest: FAIL (forge: an expired token did not warn)"; sfail=1; }
  [ "$_frc" = 0 ] || { echo "doctor --selftest: FAIL (forge: the expired-token warning changed the exit to $_frc)"; sfail=1; }
  : > "$_fgd/fexp"
  # FLAG-NOT-ENV: an ambient DOCTOR_FORGE_CMD is ignored in a real run. An isolated git tree whose origin is on github.com, a fake
  # `gh` on PATH that records it was reached and fails: the ambient seam's marker must stay absent and the fake gh's must be present.
  _fd=$(mktemp -d); _fh=$(mktemp -d); _fm=$(mktemp -d); _fb=$(mktemp -d)
  mkdir -p "$_fd/scripts"; cp "$0" "$_fd/scripts/doctor.sh"
  git -C "$_fd" init -q && git -C "$_fd" remote add origin "$_gh_o"
  printf '#!/bin/sh\necho reached >> "%s/gh"\nexit 1\n' "$_fm" > "$_fb/gh"; chmod +x "$_fb/gh"
  HOME="$_fh" PATH="$_fb:$PATH" DOCTOR_FORGE_CMD="touch $_fm/seam" DOCTOR_FORGE_ORIGIN='https://gitlab.example.com/a/b' \
    sh "$_fd/scripts/doctor.sh" >/dev/null 2>&1 || true
  [ -e "$_fm/seam" ] \
    && { echo "doctor --selftest: FAIL (an AMBIENT DOCTOR_FORGE_CMD was honored in a real run - env, not flag)"; sfail=1; } || true
  [ -e "$_fm/gh" ] \
    || { echo "doctor --selftest: FAIL (the ambient forge-seam leg never reached the real gh path: vacuous)"; sfail=1; }
  rm -rf "$_fd" "$_fh" "$_fm" "$_fb" "$_fgd" 2>/dev/null || true

  # — SWAS-201: step progress, the status-file verdict and --quick. Isolated copies on the REAL path (no seam flag) with stub
  #   verify.sh and claims-registry.sh files. THIS SELFTEST RUNS UNDER CI, which forces REQUIRE=1, so every leg that asserts the
  #   not-required behaviour runs its child as `env -u CI -u GITHUB_ACTIONS`, and each required-mode leg sets CI=1 or passes
  #   --require itself. No row count is hard-coded: R is read back from the stub the leg wrote.
  _pq_nci='env -u CI -u GITHUB_ACTIONS -u GIT_SSH_COMMAND'
  _pq_pfx=$_pq_nci
  _pq_fail() { echo "doctor --selftest: FAIL ($1)"; sfail=1; }
  _pq_stub() {  # <file> <check lines> <printed rows> <closing command>: a verify.sh that prints result rows like the real one
    {
      printf ": <<'ROWS'\n"
      _pq_i=1; while [ "$_pq_i" -le "$2" ]; do printf 'check r%d\n' "$_pq_i"; _pq_i=$((_pq_i+1)); done
      printf 'ROWS\n'
      printf 'i=1\nwhile [ "$i" -le %s ]; do printf "  %%-9s %%-18s %%s\\n" "[control]" "r$i" PASS; i=$((i+1)); done\n' "$3"
      printf '%s\n' "$4"
    } > "$1"
  }
  _pq_tree() {  # <kit-marked 0|1> <printed rows> <verify closing cmd> [claims closing cmd]: a fresh tree, echoed
    _pq_d=$(mktemp -d); mkdir -p "$_pq_d/scripts" "$_pq_d/conformance" "$_pq_d/docs"; cp "$0" "$_pq_d/scripts/doctor.sh"
    [ "$1" != 1 ] || : > "$_pq_d/docs/ROADMAP-KIT.md"
    _pq_stub "$_pq_d/conformance/verify.sh" 3 "$2" "touch \"$_pq_d/verify-ran\"; $3"
    printf 'touch "%s/claims-ran"\n%s\n' "$_pq_d" "${4:-exit 0}" > "$_pq_d/conformance/claims-registry.sh"
    printf 'exit 0\n' > "$_pq_d/conformance/non-vacuity.sh"
    echo "$_pq_d"
  }
  _pq_run() {  # <tree> <doctor args...>: sets _pq_out (stdout), _pq_err (stderr), _pq_rc
    _pq_t=$1; shift; _pq_rc=0
    if [ "${_pq_ign:-0}" = 1 ]; then
      # an INT-IGNORED launcher (what any background job gives its children): doctor, the battery and every stub inherit it, and a
      # signal ignored on entry cannot be reset, so a stub that interrupts itself with INT is a no-op here
      # shellcheck disable=SC2086  # deliberate word-split of the env prefix
      _pq_out=$(cd "$_pq_t" && HOME="$_pq_t" GIT_CEILING_DIRECTORIES="$_pq_t" $_pq_pfx sh -c 'trap "" INT; exec sh "$@"' _ "$_pq_t/scripts/doctor.sh" "$@" 2>"$_pq_t/err") || _pq_rc=$?
    else
      # shellcheck disable=SC2086  # deliberate word-split of the env prefix
      _pq_out=$(cd "$_pq_t" && HOME="$_pq_t" GIT_CEILING_DIRECTORIES="$_pq_t" $_pq_pfx sh "$_pq_t/scripts/doctor.sh" "$@" 2>"$_pq_t/err") || _pq_rc=$?
    fi
    _pq_err=$(cat "$_pq_t/err")
  }
  _pq_total() {  # the N announced on the estimate line of an stderr transcript
    printf '%s\n' "$1" | sed -n 's/^doctor: \(--quick: \)\{0,1\}\([0-9][0-9]*\) steps;.*/\2/p' | head -1
  }
  _pq_reach() {  # <label> <stderr>: the last [k/N] has k = N (a normal exit never ends short of the count)
    _pq_kn=$(printf '%s\n' "$2" | sed -n 's/^doctor \[\([0-9][0-9]*\)\/\([0-9][0-9]*\)\].*/\1 \2/p' | tail -1)
    [ -n "$_pq_kn" ] && [ "${_pq_kn% *}" = "${_pq_kn#* }" ] \
      || _pq_fail "C2: $1: the last progress line is [$_pq_kn], not k = N"
  }

  # C1: a progress line per step, a row line per verify result row, none on stdout
  _pq_a=$(_pq_tree 1 3 'exit 0'); _pq_run "$_pq_a"
  _pq_r=$(grep -c '^check ' "$_pq_a/conformance/verify.sh")
  _pq_n=$(_pq_total "$_pq_err")
  if [ -z "$_pq_n" ]; then _pq_fail "C1: no 'doctor: N steps;' estimate line on stderr"; _pq_n=0; fi
  _pq_k=1
  while [ "$_pq_k" -le "$_pq_n" ]; do
    printf '%s\n' "$_pq_err" | grep -qE "^doctor \[$_pq_k/$_pq_n\] done in " \
      || _pq_fail "C1: step $_pq_k of $_pq_n has no 'done in' line"
    _pq_k=$((_pq_k+1))
  done
  _pq_i=1
  while [ "$_pq_i" -le "$_pq_r" ]; do
    printf '%s\n' "$_pq_err" | grep -qE "^doctor \[1/$_pq_n\]   row $_pq_i/$_pq_r r$_pq_i PASS \(" \
      || _pq_fail "C1: verify row $_pq_i of $_pq_r was not relayed as a 'row i/R name STATUS' line"
    _pq_i=$((_pq_i+1))
  done
  printf '%s\n' "$_pq_out" | grep -qF 'doctor [' && _pq_fail "C1: a progress line leaked onto stdout" || true
  printf '%s\n' "$_pq_err" | grep -qE '^doctor: finished in ' || _pq_fail "C1: no 'doctor: finished in' line"

  # C2: the count is honest (default, an unmarked tree, --full, a tree with a tracker.conf)
  _pq_reach "default" "$_pq_err"
  _pq_run "$(_pq_tree 0 3 'exit 0')"; _pq_reach "unmarked tree" "$_pq_err"
  [ "$(_pq_total "$_pq_err")" = "$_pq_n" ] || _pq_fail "C2: an unmarked tree counted a different N (its skipped claims step is still a step)"
  _pq_run "$_pq_a" --full; _pq_reach "--full" "$_pq_err"
  [ "$(_pq_total "$_pq_err")" = "$((_pq_n+3))" ] || _pq_fail "C2: --full did not add its three metric steps to N"
  _pq_tk=$(_pq_tree 1 3 'exit 0'); mkdir -p "$_pq_tk/.kit"
  printf 'version=1\nbackend=jira\nbase_url=https://ex.atlassian.net\nproject=AB\n' > "$_pq_tk/.kit/tracker.conf"
  cp scripts/tracker-cred.sh scripts/tracker-conf.sh "$_pq_tk/scripts/"
  printf 'exit 2\n' > "$_pq_tk/scripts/tracker-jira.sh"
  _pq_pfx="$_pq_nci KIT_TRACKER_USER=env-user@example.com KIT_TRACKER_TOKEN=env-token"
  _pq_run "$_pq_tk"; _pq_reach "tracker.conf" "$_pq_err"
  [ "$(_pq_total "$_pq_err")" = "$((_pq_n+1))" ] || _pq_fail "C2: a tree with a tracker.conf did not add the tracker credential step to N"
  _pq_pfx=$_pq_nci

  # C3: --quick skips exactly the two named steps and says so; C4: it is never a PASS
  _pq_b=$(_pq_tree 1 3 'exit 0' 'exit 1'); _pq_run "$_pq_b" --quick
  { [ ! -e "$_pq_b/verify-ran" ] && [ ! -e "$_pq_b/claims-ran" ]; } || _pq_fail "C3: --quick RAN a skipped step (a sentinel was touched)"
  printf '%s\n' "$_pq_out" | grep -qE '^  conformance +UNVERIFIED \(skipped by --quick' || _pq_fail "C3: --quick did not render conformance UNVERIFIED (skipped by --quick"
  printf '%s\n' "$_pq_out" | grep -qE '^  claims +UNVERIFIED \(skipped by --quick' || _pq_fail "C3: --quick did not render claims UNVERIFIED (skipped by --quick"
  for _pq_row in git kit-update permissions; do
    printf '%s\n' "$_pq_out" | grep -qE "^  $_pq_row +" || _pq_fail "C3: --quick dropped the advisory row $_pq_row"
  done
  printf '%s\n' "$_pq_err" | grep -qE '^doctor: --quick: [0-9]+ steps; estimate under 1 min.*NOT run' \
    || _pq_fail "C3: --quick printed no estimate line of its own"
  _pq_reach "--quick" "$_pq_err"
  [ "$_pq_rc" = 0 ] || _pq_fail "C5: --quick (not required) exited $_pq_rc, expected 0"
  printf '%s\n' "$_pq_out" | grep -qF 'Overall: WARN  (--quick: conformance and claims were NOT run; this is not a pass. Run doctor without --quick for the verdict)' \
    || _pq_fail "C4: --quick (not required) did not end with the Overall: WARN (--quick: ...) wording"
  printf '%s\n' "$_pq_out" | grep -q '^Overall: PASS' && _pq_fail "C4: --quick read as Overall: PASS (a skipped gate is never a pass)" || true
  _pq_u=$(_pq_tree 0 3 'exit 0' 'exit 1'); _pq_run "$_pq_u" --quick
  printf '%s\n' "$_pq_out" | grep -qE '^  claims +N/A \(kit-self' || _pq_fail "C3: --quick on an unmarked tree did not keep claims N/A (kit-self (SWAS-199 precedence)"
  printf '%s\n' "$_pq_out" | grep -qE '^  conformance +UNVERIFIED \(skipped by --quick' || _pq_fail "C3: --quick on an unmarked tree did not render conformance UNVERIFIED"

  # C5: exit codes and wording
  _pq_run "$_pq_a"; [ "$_pq_rc" = 0 ] || _pq_fail "C5: a default all-pass run exited $_pq_rc, expected 0"
  _pq_run "$(_pq_tree 1 3 'exit 1')"; [ "$_pq_rc" = 1 ] || _pq_fail "C5: a default verify-FAIL run exited $_pq_rc, expected 1"
  _pq_run "$_pq_b" --quick --require
  [ "$_pq_rc" = 1 ] || _pq_fail "C5: --quick --require exited $_pq_rc, expected 1"
  printf '%s\n' "$_pq_out" | grep -qF -e '--quick under --require/CI' || _pq_fail "C5: --quick --require did not show the required-mode FAIL text"
  printf '%s\n' "$_pq_out" | grep -qF 'a gating dimension failed' && _pq_fail "C5: --quick --require claimed a gating dimension FAILED (it was skipped)" || true
  # an unmarked tree (claims N/A) leaves the skipped conformance row as the only gate: it must still carry the exit
  _pq_run "$_pq_u" --quick --require
  [ "$_pq_rc" = 1 ] || _pq_fail "C5: --quick --require on an unmarked tree exited $_pq_rc, expected 1 (the skipped conformance row must gate)"
  _pq_pfx='env CI=1'; _pq_run "$_pq_b" --quick
  [ "$_pq_rc" = 1 ] || _pq_fail "C5: CI=1 --quick exited $_pq_rc, expected 1"
  printf '%s\n' "$_pq_out" | grep -qF -e '--quick under --require/CI' || _pq_fail "C5: CI=1 --quick did not show the required-mode FAIL text"
  printf '%s\n' "$_pq_out" | grep -qF 'a gating dimension failed' && _pq_fail "C5: CI=1 --quick claimed a gating dimension FAILED" || true
  _pq_pfx=$_pq_nci
  for _pq_combo in '--quick --full' '--full --quick' '--quick --as agent' '--as agent --quick'; do
    # shellcheck disable=SC2086  # deliberate word-split of the flag pair
    _pq_run "$_pq_b" $_pq_combo
    [ "$_pq_rc" = 2 ] || _pq_fail "C5: 'doctor $_pq_combo' exited $_pq_rc, expected 2 (usage)"
  done

  # C6: stdout is stable. The golden below is the stdout of a default run on the same stub tree (SWAS-473 added the checkout-git row, printed before the battery).
  _pq_gold=$(cat <<'GOLD'
sparkwright doctor
------------------
branch: unknown  sha: unknown  VERSION: unknown  latest-tag:

POSTURE
-------
checkout-git: N/A - scripts/preflight.sh is not present, so git plants in this checkout were not checked
  conformance    PASS
  claims         PASS
  git            WARN  [branch=unknown; WARN: dirty check UNVERIFIED (git status was not run, or failed: it runs only when the checkout-git report reads ok, or holds only a core.hooksPath or worktree-shaped nested gitfile line); WARN: vunknown untagged/unreleased]
  kit-update     N/A   [N/A — conformance/kit-current.sh is not present in this tree.]
  permissions    N/A   [the sanctioned enumeration (sanctioned-commands.tsv) is not present]
forge identity: N/A — no origin remote
merge relationship: N/A — no origin remote
identities: N/A - no origin remote
branch protection: N/A — no origin remote
secrets-in-tree: OK - no secret-named file in the working tree
lease: N/A (scripts/checkout-lease.sh is not present in this tree)

Overall: WARN  (review above — gating dimension(s) unverified or git advisory warnings present)

Note: doctor automates the mechanizable drift axes (D claim-integrity, E git ground-truth
from docs/operations/drift-self-check.md) but does NOT detect semantic drift (intent,
scope, or overclaim) — that remains an agent/human judgment check.
GOLD
)
  _pq_run "$_pq_a"
  # trailing blanks are stripped on both sides: the header's `latest-tag:` line ends in a space an editor may drop from the golden.
  # The secrets-in-env line and its indented names are dropped from the comparison: they list THIS session's ambient variable names,
  # which no fixture controls (their own cells are the SWAS-357 ones above).
  # SWAS-784: the first line of stdout is now the tree line, whose path is the stub tree's (a mktemp name no golden can carry): it is asserted on its own, then dropped from the golden compare.
  [ "$(printf '%s\n' "$_pq_out" | sed -n 1p)" = "doctor: reporting on $(cd "$_pq_a" && pwd -P)" ] \
    || _pq_fail "C6: the first line of a default run is not the tree line naming the stub tree"
  [ "$(printf '%s\n' "$_pq_out" | sed 1d | sed 's/[[:space:]]*$//' | awk '/^secrets-in-env:/ { drop = 1; next } drop && /^      / { next } { drop = 0; print }')" = "$(printf '%s\n' "$_pq_gold" | sed 's/[[:space:]]*$//')" ] \
    || _pq_fail "C6: the stdout of a default run changed (progress must be stderr only)"

  # SWAS-473 (MUT-DOCFSMON): doctor's own git row must not run a planted core.fsmonitor. The fixture is a repository whose core.fsmonitor names a canary script that writes FSMON-RAN if it is ever executed.
  # The mutant (a rewritten COPY of this script with the safety flag cut from the git row) must make the canary run: that is what makes the cell non-vacuous, and proves the canary is live.
  _pq_fs=$(_pq_tree 1 3 'exit 0'); cp scripts/preflight.sh "$_pq_fs/scripts/preflight.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_fs" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_fs" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_fs/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1
  printf '#!/bin/sh\nprintf x > "%s/FSMON-RAN"\nexit 0\n' "$_pq_fs" > "$_pq_fs/mon.sh"; chmod 755 "$_pq_fs/mon.sh"
  _pq_fh config core.fsmonitor "$_pq_fs/mon.sh"
  rm -f "$_pq_fs/FSMON-RAN"; _pq_run "$_pq_fs"
  [ ! -e "$_pq_fs/FSMON-RAN" ] || _pq_fail "DOCFSMON: a default doctor run executed a planted core.fsmonitor"
  printf '%s\n' "$_pq_out" | grep -qE '^  git +(OK|WARN) ' || _pq_fail "DOCFSMON: the fixture run printed no git row (vacuous)"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCFSMON: a plant in the checkout did not make the dirty check UNVERIFIED"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: WARN - [0-9]+ finding' || _pq_fail "DOCFSMON: the plant was not reported on the checkout-git row"
  # MUT-DOCSKIP and MUT-DOCFSMON together: with the skip dropped the flags are the only guard, and cutting them lets the monitor run (this proves the canary live)
  sed -e '/# MUT-DOCSKIP$/s/^if .*; fi/_git_skip=0/' -e '/_git_dirty=\$(env/s/ -c core.fsmonitor=false//' "$0" > "$_pq_fs/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fs/scripts/doctor.sh"; then _pq_fail "DOCFSMON: the mutant did not apply"
  else
    rm -f "$_pq_fs/FSMON-RAN"; _pq_run "$_pq_fs"
    [ -e "$_pq_fs/FSMON-RAN" ] || _pq_fail "DOCFSMON: MUT-DOCFSMON survived (the flag is not load-bearing, or the canary is not live)"
  fi
  # the filter canary: a planted filter.<name>.clean driver, which the three -c flags do not stop. Tracked file f, modified to the same size right after the commit, is hashed through the filter by status.
  _pq_ff=$(_pq_tree 1 3 'exit 0'); cp scripts/preflight.sh "$_pq_ff/scripts/preflight.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_ff" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_ff" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_ff/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1
  printf '#!/bin/sh\nprintf x > "%s/FILTER-RAN"\ncat\n' "$_pq_ff" > "$_pq_ff/flt.sh"; chmod 755 "$_pq_ff/flt.sh"
  printf 'f filter=kit\n' > "$_pq_ff/.gitattributes"; _pq_fh config filter.kit.clean "$_pq_ff/flt.sh"; printf b > "$_pq_ff/f"
  rm -f "$_pq_ff/FILTER-RAN"; _pq_run "$_pq_ff"
  [ ! -e "$_pq_ff/FILTER-RAN" ] || _pq_fail "DOCFILTER: a default doctor run executed a planted filter driver"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCFILTER: a filter driver in the checkout did not make the dirty check UNVERIFIED"
  sed '/# MUT-DOCSKIP$/s/^if .*; fi/_git_skip=0/' "$0" > "$_pq_ff/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_ff/scripts/doctor.sh"; then _pq_fail "DOCFILTER: the mutant did not apply"
  else
    rm -f "$_pq_ff/FILTER-RAN"; _pq_run "$_pq_ff"
    [ -e "$_pq_ff/FILTER-RAN" ] || _pq_fail "DOCFILTER: MUT-DOCSKIP survived (the skip is not load-bearing, or the filter canary is not live)"
  fi
  # a report that could not clear the checkout (a gitfile .git) is rendered N/A UNVERIFIED, never OK
  _pq_fu=$(_pq_tree 1 3 'exit 0'); printf 'gitdir: ../elsewhere\n' > "$_pq_fu/.git"; cp "$0" "$_pq_fu/scripts/doctor.sh"; cp scripts/preflight.sh "$_pq_fu/scripts/preflight.sh"
  _pq_run "$_pq_fu"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: N/A - UNVERIFIED' || _pq_fail "DOCUNV: an unverifiable checkout was not rendered N/A UNVERIFIED"
  printf '%s\n' "$_pq_out" | grep -qF 'checkout-git: OK' && _pq_fail "DOCUNV: an unverifiable checkout read OK" || true
  # FAIL CLOSED (SWAS-473): git status runs only on a positive `ok git-plants`. A missing preflight, a crashing one and a skip verdict leave the dirty check UNVERIFIED and run nothing (the canary fixture again)
  cp "$0" "$_pq_fs/scripts/doctor.sh"
  for _pq_v in missing crash skipverdict; do
    case "$_pq_v" in
      missing) rm -f "$_pq_fs/scripts/preflight.sh" ;;
      crash) printf 'exit 3\n' > "$_pq_fs/scripts/preflight.sh" ;;
      skipverdict) printf 'echo "  skip git-plants - x"\n' > "$_pq_fs/scripts/preflight.sh" ;;
    esac
    rm -f "$_pq_fs/FSMON-RAN"; _pq_run "$_pq_fs"
    [ ! -e "$_pq_fs/FSMON-RAN" ] || _pq_fail "DOCFAILCLOSED[$_pq_v]: doctor ran a planted monitor"
    printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCFAILCLOSED[$_pq_v]: the dirty check did not read UNVERIFIED"
  done
  printf 'echo "  ok   git-plants: nothing found"\n' > "$_pq_fs/scripts/preflight.sh"
  _pq_run "$_pq_fs"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' && _pq_fail "DOCFAILCLOSED[ok]: a positive ok report still left the dirty check UNVERIFIED (the gate never opens)" || true
  printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' || _pq_fail "DOCFAILCLOSED[ok]: with an ok report the dirty check did not run"
  # a status that FAILS (a garbage HEAD, behind a stub report that reads ok) is UNVERIFIED, never clean
  printf 'garbage\n' > "$_pq_fs/.git/HEAD"; _pq_run "$_pq_fs"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCSTATUSRC: a git status that failed read as clean"
  sed '/_git_dirty=\$(env/s/ || _git_skip=2//' "$0" > "$_pq_fs/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fs/scripts/doctor.sh"; then _pq_fail "DOCSTATUSRC: the mutant did not apply"
  else _pq_run "$_pq_fs"; printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' && _pq_fail "DOCSTATUSRC: the mutant (a failed status ignored) survived" || true; fi

  # H3 (ruling): the report and its warning line print BEFORE the battery, and the battery really does run git (the stub verify runs a plain `git ls-files`, which fires the planted monitor: that is why the row says
  # "doctor's next checks run git"). The stub copies the stdout written so far; doctor does not stop and no exit moves.
  _pq_fe=$(_pq_tree 1 3 "git ls-files >/dev/null 2>&1; grep -c '^checkout-git: WARN' stdout.txt > mark"); cp scripts/preflight.sh "$_pq_fe/scripts/preflight.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_fe" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_fe" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_fe/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1
  printf '#!/bin/sh\nprintf x > "%s/FSMON-RAN"\nexit 0\n' "$_pq_fe" > "$_pq_fe/mon.sh"; chmod 755 "$_pq_fe/mon.sh"; _pq_fh config core.fsmonitor "$_pq_fe/mon.sh"
  _pq_early() {  # <tree>: doctor to a file (stdout only), from the tree
    rm -f "$1/mark" "$1/stdout.txt" "$1/FSMON-RAN"; : > "$1/stdout.txt"
    ( cd "$1" && env -u CI -u GITHUB_ACTIONS HOME="$1" GIT_CEILING_DIRECTORIES="$1" sh scripts/doctor.sh > stdout.txt 2>/dev/null ) || _pq_erc=$?
  }
  _pq_erc=0; _pq_early "$_pq_fe"
  [ "$(cat "$_pq_fe/mark" 2>/dev/null)" = 1 ] || _pq_fail "DOCEARLY: the checkout-git WARN row was not on stdout when the battery started"
  [ -e "$_pq_fe/FSMON-RAN" ] || _pq_fail "DOCEARLY: the battery's plain git did not fire the planted monitor (the cell is vacuous, or the battery stopped running git)"
  grep -qF 'Doctor'"'"'s next checks run git: stop here and read this first' "$_pq_fe/stdout.txt" || _pq_fail "DOCEARLY: the WARN row does not say doctor's next checks run git"
  grep -qF 'sh scripts/preflight.sh --git-plants-only' "$_pq_fe/stdout.txt" || _pq_fail "DOCEARLY: the WARN row does not name the standalone command"
  [ "$_pq_erc" = 0 ] || _pq_fail "DOCEARLY: a finding moved doctor's exit to $_pq_erc"
  sed '/# MUT-DOCEARLY$/s/^_gp_row/:/' "$0" > "$_pq_fe/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fe/scripts/doctor.sh"; then _pq_fail "DOCEARLY: the mutant did not apply"
  else _pq_early "$_pq_fe"; [ "$(cat "$_pq_fe/mark" 2>/dev/null)" = 1 ] && _pq_fail "DOCEARLY: the mutant (no row before the battery) survived" || true; fi
  # I3: ONLY core.hooksPath inside ./.git/ lets the dirty check run; the finding still prints. Any other warn beside it still skips the check (a filter driver is the canary: the three -c flags do not stop it).
  _pq_fk=$(_pq_tree 1 3 'exit 0'); cp scripts/preflight.sh "$_pq_fk/scripts/preflight.sh"; cp "$0" "$_pq_fk/scripts/doctor.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_fk" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_fk" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_fk/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1; printf b > "$_pq_fk/f"; _pq_fh config core.hooksPath .husky
  _pq_run "$_pq_fk"
  printf '%s\n' "$_pq_out" | grep -qF 'core.hooksPath in ./.git/config points inside this checkout' || _pq_fail "DOCHOOKS: the hooksPath finding no longer prints on doctor's row"
  printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' || _pq_fail "DOCHOOKS: a hooksPath-only report left the dirty check skipped (the exemption is gone)"
  mkdir -p "$_pq_fk/d1"; printf 'gitdir: x\n' > "$_pq_fk/d1/.git"   # a second warn (an unregistered nested gitfile) beside the hooksPath one
  _pq_run "$_pq_fk"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCHOOKS: another warn beside the hooksPath one did not skip the dirty check"
  sed '/# MUT-DOCEXEMPTV$/s#core\\\.hooksPath in \\\./\\\.git/##' "$0" > "$_pq_fk/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fk/scripts/doctor.sh"; then _pq_fail "DOCHOOKS: the widening mutant did not apply"
  else _pq_run "$_pq_fk"; printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' && _pq_fail "DOCHOOKS: the widened exemption (every warn passes) survived" || true; fi
  rm -rf "$_pq_fk/d1"
  sed '/# MUT-DOCEXEMPT$/s# | grep -vE .*|| true# | cat || true#' "$0" > "$_pq_fk/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fk/scripts/doctor.sh"; then _pq_fail "DOCHOOKS: the exemption-removed mutant did not apply"
  else _pq_run "$_pq_fk"; printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' && _pq_fail "DOCHOOKS: the mutant (no exemption) survived" || true; fi
  # a core.hooksPath under a temp directory is a warn too (the row is WARN, never OK), with the same anchored prefix, so the dirty check still runs
  cp "$0" "$_pq_fk/scripts/doctor.sh"; _pq_fh config core.hooksPath /tmp/kit-doc-hooks
  _pq_run "$_pq_fk"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: WARN - [0-9]+ finding' || _pq_fail "DOCHOOKS: a temp-directory hooksPath did not make the checkout-git row WARN"
  printf '%s\n' "$_pq_out" | grep -qF 'core.hooksPath in ./.git/config points under a temp directory' || _pq_fail "DOCHOOKS: the temp-directory hooksPath finding no longer prints on doctor's row"
  printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' || _pq_fail "DOCHOOKS: a temp-directory hooksPath left the dirty check skipped (the anchored exemption no longer matches it)"
  # a hooksPath warn beside a nogit trigger (a config.worktree git cannot parse): the dirty check stays off
  printf 'garbage line\n' > "$_pq_fk/.git/config.worktree"; _pq_run "$_pq_fk"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCHOOKS: a hooksPath warn beside a config git cannot parse left the dirty check running"
  rm -f "$_pq_fk/.git/config.worktree"

  # DOCWT (errata E14): a nested gitfile naming ./.git/worktrees/<one name> reads UNVERIFIED, never OK, and the dirty check runs anyway; a recursive submodule's gitfile reads UNVERIFIED and the check stays off.
  # THE CANARY, proved live first: the entry is a copy of .git with core.fsmonitor, an alias and a post-index-change hook aimed at a canary. A plain git status INSIDE the nested directory must create it (else the cell proves nothing).
  _pq_fw=$(_pq_tree 1 3 'exit 0'); cp scripts/preflight.sh "$_pq_fw/scripts/preflight.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_fw" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_fw" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_fw/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1
  printf '#!/bin/sh\nprintf x > "%s/CANARY"\nexit 0\n' "$_pq_fw" > "$_pq_fw/can.sh"; chmod 755 "$_pq_fw/can.sh"
  _pq_fx=$(mktemp -d); cp -R "$_pq_fw/.git" "$_pq_fx/g"; mkdir -p "$_pq_fw/.git/worktrees"; mv "$_pq_fx/g" "$_pq_fw/.git/worktrees/n1"; rm -rf "$_pq_fx"
  _pq_fe="$_pq_fw/.git/worktrees/n1"
  printf '[core]\n\tfsmonitor = %s/can.sh\n[alias]\n\tst = !%s/can.sh\n' "$_pq_fw" "$_pq_fw" >> "$_pq_fe/config"
  printf '[core]\n\tfsmonitor = %s/can.sh\n' "$_pq_fw" > "$_pq_fe/config.worktree"
  mkdir -p "$_pq_fe/hooks"; cp "$_pq_fw/can.sh" "$_pq_fe/hooks/post-index-change"
  mkdir -p "$_pq_fw/nest"; printf 'gitdir: %s\n' "$_pq_fe" > "$_pq_fw/nest/.git"; printf a > "$_pq_fw/nest/f"; printf b > "$_pq_fw/f"
  rm -f "$_pq_fw/CANARY"; ( cd "$_pq_fw/nest" && env -i PATH="$PATH" HOME="$_pq_fw" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git status >/dev/null 2>&1 ) || true
  [ -e "$_pq_fw/CANARY" ] || _pq_fail "DOCWT: the canary did not fire from a plain git status inside the nested directory (the fixture proves nothing)"
  # doctor's status form, copied from the shipped line (not under env -i; the hermetic variables are added), run from the root: the canary must stay absent
  rm -f "$_pq_fw/CANARY"; ( cd "$_pq_fw" && env HOME="$_pq_fw" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_LAZY_FETCH=1 git --no-optional-locks --git-dir=./.git --work-tree=. -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat -c protocol.ext.allow=never status --porcelain >/dev/null 2>&1 ) || true
  [ ! -e "$_pq_fw/CANARY" ] || _pq_fail "DOCWT: doctor's status form fired the canary (option B is dead)"
  # doctor itself, with a stub report that opens the gate with the worktree-shaped line only
  cp "$0" "$_pq_fw/scripts/doctor.sh"; printf 'echo "  unverified git-plants: a nested .git file names a worktree entry of this repository: stub"\n' > "$_pq_fw/scripts/preflight.sh"
  rm -f "$_pq_fw/CANARY"; _pq_run "$_pq_fw"
  [ ! -e "$_pq_fw/CANARY" ] || _pq_fail "DOCWT: a doctor run fired the canary (option B is dead)"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: N/A - UNVERIFIED: a nested \.git file names a worktree entry' || _pq_fail "DOCWT: a worktree-shaped gitfile did not read N/A UNVERIFIED on the row"
  printf '%s\n' "$_pq_out" | grep -qF 'the dirty check runs anyway' || _pq_fail "DOCWT: the row does not say the dirty check ran anyway"
  printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' || _pq_fail "DOCWT: the exempt worktree-shaped line left the dirty check off"
  printf '%s\n' "$_pq_out" | grep -qF 'checkout-git: OK' && _pq_fail "DOCWT: a worktree-shaped gitfile read OK" || true
  # a clean, tagged tree with the git row OK still ends Overall: WARN on a nested worktree (the row warns; a possible plant never reads PASS); the row says its own dirty row gives the result
  printf a > "$_pq_fw/f"; printf '*\n' >> "$_pq_fw/.git/info/exclude"; printf '9.9.9\n' > "$_pq_fw/VERSION"; _pq_fh tag v9.9.9 >/dev/null 2>&1
  printf 'echo "  unverified git-plants: a nested .git file names a worktree entry of this repository: stub"\n' > "$_pq_fw/scripts/preflight.sh"; cp "$0" "$_pq_fw/scripts/doctor.sh"
  _pq_pfx="env -i PATH=/usr/bin:/bin HOME=$_pq_fw GIT_CEILING_DIRECTORIES=$_pq_fw"; _pq_run "$_pq_fw"; _pq_pfx=$_pq_nci   # a scrubbed environment: a secret-looking variable in the caller's shell would add the secrets-in-env warn and hide the one under test
  printf '%s\n' "$_pq_out" | grep -qF 'clean; tagged=v9.9.9' || _pq_fail "DOCWT: the clean tagged fixture did not read clean and tagged (the Overall cell proves nothing)"
  printf '%s\n' "$_pq_out" | grep -qF 'and its own row below gives the result' || _pq_fail "DOCWT: the row does not say the dirty check's own row gives the result"
  printf '%s\n' "$_pq_out" | grep -q '^Overall: WARN' || _pq_fail "DOCWT: a worktree-shaped gitfile on a clean tagged tree did not end Overall: WARN"
  # the recursive-submodule line is NOT exempt: the dirty check stays off; widening the exemption to any unverified line must red
  printf 'echo "  unverified git-plants: a nested .git file names a recursive submodule'"'"'s git directory: stub"\n' > "$_pq_fw/scripts/preflight.sh"; _pq_run "$_pq_fw"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCWT: a recursive submodule's unverified line left the dirty check running"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: N/A - UNVERIFIED: a nested \.git file names a recursive' || _pq_fail "DOCWT: a recursive submodule's gitfile did not read N/A UNVERIFIED naming its cause"
  sed '/# MUT-DOCEXEMPTV$/s#unverified git-plants: a nested \\\.git file names a worktree entry#unverified git-plants:#' "$0" > "$_pq_fw/scripts/doctor.sh"
  if cmp -s "$0" "$_pq_fw/scripts/doctor.sh"; then _pq_fail "DOCWT: the widening mutant did not apply"
  else _pq_run "$_pq_fw"; printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' && _pq_fail "DOCWT: the mutant (any unverified line exempt) survived" || true; fi
  # the same two shapes through the real report (benign fixtures): a real worktree, and a recursive submodule's gitfile
  _pq_fr=$(_pq_tree 1 3 'exit 0'); cp scripts/preflight.sh "$_pq_fr/scripts/preflight.sh"
  _pq_fh() { env -i PATH="$PATH" HOME="$_pq_fr" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_pq_fr" "$@"; }
  _pq_fh init -q . >/dev/null 2>&1; printf a > "$_pq_fr/f"; _pq_fh add f >/dev/null 2>&1; _pq_fh commit -q -m s >/dev/null 2>&1; _pq_fh worktree add -q wtn -b wtn >/dev/null 2>&1; printf b > "$_pq_fr/f"
  _pq_run "$_pq_fr"
  printf '%s\n' "$_pq_out" | grep -qE '^checkout-git: N/A - UNVERIFIED: a nested \.git file names a worktree entry' || _pq_fail "DOCWT: a real worktree did not read N/A UNVERIFIED on the row"
  printf '%s\n' "$_pq_out" | grep -qF 'WARN: dirty working tree' || _pq_fail "DOCWT: a real worktree left the dirty check off"
  printf '%s\n' "$_pq_out" | grep -qF 'names ./.git/worktrees/<one name>' || _pq_fail "DOCWT: the row does not print the info line naming the path"
  mkdir -p "$_pq_fr/.git/modules/a/modules/b/objects" "$_pq_fr/d1/inner"; printf 'ref: refs/heads/main\n' > "$_pq_fr/.git/modules/a/modules/b/HEAD"; printf 'gitdir: %s/.git/modules/a/modules/b\n' "$_pq_fr" > "$_pq_fr/d1/inner/.git"
  _pq_run "$_pq_fr"
  printf '%s\n' "$_pq_out" | grep -qF 'dirty check UNVERIFIED' || _pq_fail "DOCWT: a recursive submodule's gitfile (real report) left the dirty check running"
  printf '%s\n' "$_pq_out" | grep -qF 'checkout-git: OK' && _pq_fail "DOCWT: a recursive submodule's gitfile read OK" || true

  # SWAS-680 (O680): the merge-relationship read asks origin from `/`, and not at all while the checkout-git row has a finding. The real doctor.sh, a real repository tree, the real preflight.sh; a plant script that appends to a CANARY; a POSITIVE CONTROL per key
  # (plain git, in that tree, fires the plant through the form doctor used before: `ls-remote origin`), else the cell proves nothing. Rewritten COPIES of this script are the mutants (no shipped knob). The credential-helper cell is a stand-in (git credential fill), not ls-remote against a 401 listener.
  _o6_all=''
  _o6_g() { env -i PATH="$PATH" HOME="$_o6_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -C "$_o6_t" "$@"; }
  _o6_n() { if [ -f "$_o6_t/CANARY" ]; then wc -l < "$_o6_t/CANARY" | tr -d ' '; else echo 0; fi; }
  _o6_mk() {  # a real repository tree (doctor, the real preflight, a commit) and a plant script; sets _o6_t. The caller adds origin.
    _o6_t=$(_pq_tree 1 3 'exit 0'); _o6_all="$_o6_all $_o6_t"; cp scripts/preflight.sh "$_o6_t/scripts/preflight.sh"
    _o6_g init -q . >/dev/null 2>&1; printf a > "$_o6_t/f"; _o6_g add f >/dev/null 2>&1; _o6_g commit -q -m s >/dev/null 2>&1
    printf '#!/bin/sh\necho x >> "%s/CANARY"\nexit 1\n' "$_o6_t" > "$_o6_t/plant.sh"; chmod 755 "$_o6_t/plant.sh"
  }
  _o6_sub() { printf '%s' "$1" | sed "s#@P@#$_o6_t/plant.sh#g"; }   # @P@ is the plant script
  _o6_ctl() {  # plain git fires the plant here, through doctor's old form
    rm -f "$_o6_t/CANARY"; ( cd "$_o6_t" && env -i PATH="$PATH" HOME="$_o6_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git ls-remote --symref origin HEAD ) >/dev/null 2>&1 || true
    [ "$(_o6_n)" -ge 1 ]
  }
  _o6_key() {  # <label> <origin url> <key> <value> [<key> <value>]: the plant, doctor default and --quick, then the two mutants
    _o6_l=$1; _o6_u=$2; shift 2
    _o6_mk; _o6_g remote add origin "$(_o6_sub "$_o6_u")"
    while [ $# -ge 2 ]; do _o6_g config "$(_o6_sub "$1")" "$(_o6_sub "$2")"; shift 2; done
    _o6_ctl || { _pq_fail "O680[$_o6_l]: plain git did not fire the plant (the cell proves nothing)"; return 0; }
    for _o6_m in '' --quick; do
      rm -f "$_o6_t/CANARY"; _pq_run "$_o6_t" $_o6_m
      [ "$(_o6_n)" = 0 ] || _pq_fail "O680[$_o6_l $_o6_m]: doctor ran the planted program"
      printf '%s\n' "$_pq_out" | grep -q '^checkout-git: WARN - [0-9]' || _pq_fail "O680[$_o6_l $_o6_m]: the plant was not reported by the checkout-git row (the skip rests on it)"
      printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - the checkout-git row above has a finding' || _pq_fail "O680[$_o6_l $_o6_m]: no 'not read' row for a finding"
      [ "$_pq_rc" = 0 ] || _pq_fail "O680[$_o6_l $_o6_m]: the skip moved doctor's exit to $_pq_rc"
    done
    # MUT skip: the skip rewritten away. The outside read must still run no plant (and the row must say it was REACHED, not skipped).
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' "$0" > "$_o6_t/scripts/doctor.sh"
    if cmp -s "$0" "$_o6_t/scripts/doctor.sh"; then _pq_fail "O680[$_o6_l]: the skip mutant did not apply"
    else
      rm -f "$_o6_t/CANARY"; _pq_run "$_o6_t"
      [ "$(_o6_n)" = 0 ] || _pq_fail "O680[$_o6_l]: with the skip removed the outside read still ran the planted program"
      case "$_o6_u" in
        ext::*|/*) _o6_rw='merge relationship: unknown - origin is not a network URL' ;;   # the classifier's row: the origin form never reaches git
        *) _o6_rw="merge relationship: unknown - could not read origin's default branch" ;;   # the read itself ran from / and failed
      esac
      printf '%s\n' "$_pq_out" | grep -qF "$_o6_rw" || _pq_fail "O680[$_o6_l]: with the skip removed the row was not '$_o6_rw' (the cell proves nothing)"
    fi
    # MUT both: skip and the outside read both removed. Where origin is a network URL the plant must fire (the canary is live through the real doctor).
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' -e '/# MUT-RELOUT$/s# git -C / # git #' -e '/# MUT-RELOUT$/s# -c protocol.ext.allow=never##' "$0" > "$_o6_t/scripts/doctor.sh"
    cmp -s "$0" "$_o6_t/scripts/doctor.sh" && _pq_fail "O680[$_o6_l]: the both-off mutant did not apply"
    case "$_o6_u" in
      ext::*|/*) ;;
      *) rm -f "$_o6_t/CANARY"; _pq_run "$_o6_t"; [ "$(_o6_n)" -ge 1 ] || _pq_fail "O680[$_o6_l]: with the skip and the outside read both removed the plant did not fire (the canary is not live through doctor)" ;;
    esac
    cp "$0" "$_o6_t/scripts/doctor.sh"
  }
  _o6_key sshcommand 'ssh://127.0.0.1:1/x' core.sshCommand '@P@'
  _o6_key gitproxy 'git://127.0.0.1:1/x' core.gitProxy '@P@'
  _o6_key ext 'ext::@P@' protocol.ext.allow always
  _o6_key insteadof-ext 'http://127.0.0.1:1/' 'url.ext::@P@.insteadOf' 'http://127.0.0.1:1/' protocol.ext.allow always
  _o6_up=$(mktemp -d); _o6_all="$_o6_all $_o6_up"
  _o6_key uploadpack "$_o6_up" remote.origin.uploadpack '@P@'
  # the decoy: a rule in the checkout sends a closed-port https origin to a repository that declares solo. Without the fix doctor prints solo from the decoy.
  _o6_mk; mkdir -p "$_o6_t/.kit"; printf 'MERGE_RELATIONSHIP=solo\n' > "$_o6_t/.kit/dials.conf"; _o6_g add .kit/dials.conf >/dev/null 2>&1; _o6_g commit -q -m d >/dev/null 2>&1
  _o6_x=$(mktemp -d); _o6_all="$_o6_all $_o6_x"; _o6_g clone -q --bare "$_o6_t" "$_o6_x/k.git" >/dev/null 2>&1
  printf '#!/bin/sh\n[ "$1" = -G ] && exit 1\nshift\nPATH="$(git --exec-path):$PATH"; export PATH\nexec sh -c "$*"\n' > "$_o6_x/ssh-shim.sh"; chmod 755 "$_o6_x/ssh-shim.sh"
  _o6_g remote add origin https://127.0.0.1:1/k.git; _o6_g config "url.ssh://fixture$_o6_x/.insteadOf" https://127.0.0.1:1/   # a decoy reached over the same ssh shim as the liveness cell, so no file-transport belt needs cutting
  if [ -n "$( cd "$_o6_t" && env -i PATH="$PATH" HOME="$_o6_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_SSH_COMMAND="$_o6_x/ssh-shim.sh" git ls-remote origin HEAD 2>/dev/null )" ]; then
    _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh"; _pq_run "$_o6_t"
    printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' && _pq_fail "O680[decoy]: doctor printed solo from the decoy the checkout's rule named" || true
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' "$0" > "$_o6_t/scripts/doctor.sh"; _pq_run "$_o6_t"
    printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' && _pq_fail "O680[decoy]: with the skip removed the outside read still followed the decoy" || true
    printf '%s\n' "$_pq_out" | grep -qF "merge relationship: unknown - could not read origin's default branch" || _pq_fail "O680[decoy]: with the skip removed the read was not reached"
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' -e '/# MUT-RELOUT$/s# git -C / # git #' "$0" > "$_o6_t/scripts/doctor.sh"; _pq_run "$_o6_t"
    printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' || _pq_fail "O680[decoy]: with both removed doctor did not follow the decoy (the decoy is not live)"
    _pq_pfx=$_pq_nci
  else _pq_fail "O680[decoy]: plain git did not follow the rule (the cell proves nothing)"; fi
  # LIVENESS: a read that always fails prints unknown and leaves every cell above green. A clean tree, origin ssh://fixture/<bare> over a GIT_SSH_COMMAND shim, dials.conf declaring solo: the line must read solo.
  _o6_mk; mkdir -p "$_o6_t/.kit"; printf 'MERGE_RELATIONSHIP=solo\n' > "$_o6_t/.kit/dials.conf"; _o6_g add .kit/dials.conf >/dev/null 2>&1; _o6_g commit -q -m d >/dev/null 2>&1
  _o6_x=$(mktemp -d); _o6_all="$_o6_all $_o6_x"; _o6_g clone -q --bare "$_o6_t" "$_o6_x/b.git" >/dev/null 2>&1
  printf '#!/bin/sh\n[ "$1" = -G ] && exit 1\nshift\nPATH="$(git --exec-path):$PATH"; export PATH\nexec sh -c "$*"\n' > "$_o6_x/ssh-shim.sh"; chmod 755 "$_o6_x/ssh-shim.sh"
  _o6_g remote add origin "ssh://fixture$_o6_x/b.git"
  _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh"; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
  printf '%s\n' "$_pq_out" | grep -q '^checkout-git: OK' || _pq_fail "O680[live]: the clean fixture did not read checkout-git: OK (the skip would hide the read)"
  printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' || _pq_fail "O680[live]: a working read did not print solo (a read that always fails would pass every other cell)"
  sed -e '/# MUT-RELOUT$/s# git -C / # git -C /nonexistent-dir #' "$0" > "$_o6_t/scripts/doctor.sh"
  if cmp -s "$0" "$_o6_t/scripts/doctor.sh"; then _pq_fail "O680[live]: the failing-read mutant did not apply"
  else
    _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh"; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
    printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' && _pq_fail "O680[live]: an always-failing read still printed solo (the liveness cell is vacuous)" || true
  fi
  cp "$0" "$_o6_t/scripts/doctor.sh"
  # the environment still applies: the sandbox's route (a GIT_CONFIG_COUNT rule) sends the closed-port origin to the shim's bare repository
  _o6_g remote set-url origin http://127.0.0.1:1/x
  _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.ssh://fixture$_o6_x/b.git.insteadOf GIT_CONFIG_VALUE_0=http://127.0.0.1:1/x"; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
  printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' || _pq_fail "O680[env]: a GIT_CONFIG_COUNT rule and GIT_SSH_COMMAND no longer applied to the read"
  # git's url list: an empty value resets it. url=decoy, url=, url=real: git 2.48.1 uses real (other gits can differ, errata E3), so doctor must too (a first-value read would ask the decoy and print unknown).
  _o6_g config --unset-all remote.origin.url >/dev/null 2>&1 || true
  _o6_g config --add remote.origin.url "ssh://fixture$_o6_x/decoy-nonexistent.git"; _o6_g config --add remote.origin.url ""; _o6_g config --add remote.origin.url "ssh://fixture$_o6_x/b.git"
  _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh"; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
  printf '%s\n' "$_pq_out" | grep -q '^merge relationship: one account' || _pq_fail "O680[reset]: after an empty remote.origin.url reset doctor did not read the url git uses"
  _o6_g config --unset-all remote.origin.url >/dev/null 2>&1 || true; _o6_g config --add remote.origin.url "ssh://fixture$_o6_x/b.git"
  # an origin shaped like an option never reaches git; a local path is not read; the rows name the cause
  _o6_g config remote.origin.url "--upload-pack=$_o6_t/plant.sh"; rm -f "$_o6_t/CANARY"; _pq_run "$_o6_t"
  [ "$(_o6_n)" = 0 ] || _pq_fail "O680[option]: an option-shaped origin ran the plant"
  printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: unknown - origin is not a network URL (https or ssh)' || _pq_fail "O680[option]: no 'not a network URL' row"
  _o6_g config remote.origin.url "$_o6_x/b.git"; _pq_run "$_o6_t"
  printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: unknown - origin is not a network URL (https or ssh)' || _pq_fail "O680[local]: a local-path origin was not named as such"
  _o6_g config remote.origin.url "ssh://fixture$_o6_x/nonexistent.git"
  _pq_pfx="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh"; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
  printf '%s\n' "$_pq_out" | grep -qF "merge relationship: unknown - could not read origin's default branch" || _pq_fail "O680[net]: an unreadable origin did not print the failed-read row"
  # each skip cause prints its own row and moves no exit: the absent preflight, a failed status (a stub report that reads ok over a corrupt index), a gitfile
  _o6_g config remote.origin.url "ssh://fixture$_o6_x/b.git"
  rm -f "$_o6_t/scripts/preflight.sh"; _pq_run "$_o6_t"
  printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - scripts/preflight.sh is not here' || _pq_fail "O680[nopreflight]: no row naming the absent preflight"
  [ "$_pq_rc" = 0 ] || _pq_fail "O680[nopreflight]: the skip moved the exit to $_pq_rc"
  printf 'echo "  ok   git-plants: nothing found"\n' > "$_o6_t/scripts/preflight.sh"; printf 'garbage\n' > "$_o6_t/.git/index"; _pq_run "$_o6_t"
  printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - git status failed in this checkout' || _pq_fail "O680[status]: no row naming the failed status"
  [ "$_pq_rc" = 0 ] || _pq_fail "O680[status]: the skip moved the exit to $_pq_rc"
  cp scripts/preflight.sh "$_o6_t/scripts/preflight.sh"; rm -f "$_o6_t/.git/index"; _o6_g reset -q >/dev/null 2>&1 || true
  mv "$_o6_t/.git" "$_o6_t-gitdir"; _o6_all="$_o6_all $_o6_t-gitdir"; printf 'gitdir: %s-gitdir\n' "$_o6_t" > "$_o6_t/.git"; _pq_run "$_o6_t"
  printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - checkout-git could not clear this checkout' || _pq_fail "O680[gitfile]: no row naming the gitfile"
  [ "$_pq_rc" = 0 ] || _pq_fail "O680[gitfile]: the skip moved the exit to $_pq_rc"
  # CREDENTIAL HELPER (a stand-in: no 401 listener, so no ls-remote): `git credential fill` is the call a 401 makes. Plain git in the planted tree runs the helper; the report names the key, the row says not read, and
  # no program runs from doctor. The read from `/` has no checkout config (kit-current's selftest runs the same helper control through its own read).
  _o6_mk; _o6_g remote add origin https://127.0.0.1:1/x; _o6_g config credential.helper "!$_o6_t/plant.sh"
  rm -f "$_o6_t/CANARY"; ( cd "$_o6_t" && printf 'protocol=https\nhost=x\n\n' | env -i PATH="$PATH" HOME="$_o6_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0 git credential fill ) >/dev/null 2>&1 || true
  if [ "$(_o6_n)" -ge 1 ]; then
    rm -f "$_o6_t/CANARY"; _pq_run "$_o6_t"
    [ "$(_o6_n)" = 0 ] || _pq_fail "O680[credential]: doctor ran the planted credential helper"
    printf '%s\n' "$_pq_out" | grep -q '^checkout-git: WARN - [0-9]' || _pq_fail "O680[credential]: the planted credential.helper was not reported by the checkout-git row"
    printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - the checkout-git row above has a finding' || _pq_fail "O680[credential]: no 'not read' row for a planted credential helper"
  else _pq_fail "O680[credential]: plain git credential fill did not run the planted helper (the cell proves nothing)"; fi
  # PARTIAL CLONE, ONE of the design's measured cases (the absent TIP, read by `cat-file -e`): a promisor remote `pl` whose url is ext::<plant>, protocol.ext.allow=always, and an origin (the ssh shim) that serves a tip this checkout does not hold. A local read of that tip
  # lazy-fetches from `pl` and runs the plant, unless GIT_NO_LAZY_FETCH=1 holds. Which gits lack the variable is unmeasured (Apple 2.39.5 honours it [M]); the cell MEASURES it per git. So per git: the skip alone keeps doctor off it; with the skip removed the belt must hold where
  # the git honours it, and the plant must fire where it does not; with both removed the plant fires. NOT built: a commit-only and a trees-only fixture, so a belt removed from the two `ls-tree` reads or from `cat-file blob` in _fg_rel_blob survives this cell (disclosed in the record).
  _o6_mk; mkdir -p "$_o6_t/.kit"; printf 'MERGE_RELATIONSHIP=solo\n' > "$_o6_t/.kit/dials.conf"; _o6_g add .kit/dials.conf >/dev/null 2>&1; _o6_g commit -q -m d >/dev/null 2>&1
  _o6_s=$_o6_t; _o6_x=$(mktemp -d); _o6_all="$_o6_all $_o6_x"; _o6_g clone -q --bare "$_o6_s" "$_o6_x/b.git" >/dev/null 2>&1
  _o6_tip=$(env -i PATH="$PATH" HOME="$_o6_s" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$_o6_s" rev-parse HEAD)
  printf '#!/bin/sh\n[ "$1" = -G ] && exit 1\nshift\nPATH="$(git --exec-path):$PATH"; export PATH\nexec sh -c "$*"\n' > "$_o6_x/ssh-shim.sh"; chmod 755 "$_o6_x/ssh-shim.sh"
  _o6_mk; _o6_g remote add origin "ssh://fixture$_o6_x/b.git"
  _o6_g config core.repositoryformatversion 1; _o6_g config extensions.partialClone pl; _o6_g config remote.pl.url "ext::$_o6_t/plant.sh"; _o6_g config remote.pl.promisor true
  _o6_g config remote.pl.partialclonefilter blob:none; _o6_g config protocol.ext.allow always
  mkdir -p "$_o6_x/bin"; _o6_real=$(command -v git)
  printf '#!/bin/sh\nunset GIT_NO_LAZY_FETCH\nexec %s "$@"\n' "$_o6_real" > "$_o6_x/bin/git"; chmod 755 "$_o6_x/bin/git"
  _o6_pcv() {  # <label> <PATH for the run, or empty for the caller's> <PATH for the controls>
    _o6_pl=$1; _o6_pp=$2
    _o6_ctlpc() {  # <GIT_NO_LAZY_FETCH value or empty>: fires seen from a plain read of the absent tip
      rm -f "$_o6_t/CANARY"; ( cd "$_o6_t" && env -i PATH="$3" HOME="$_o6_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null ${1:+GIT_NO_LAZY_FETCH=1} git cat-file -e "${_o6_tip}^{commit}" ) >/dev/null 2>&1 || true
      _o6_n
    }
    _o6_c0=$(_o6_ctlpc '' "$_o6_pc" "$_o6_pc"); _o6_cb=$(_o6_ctlpc 1 "$_o6_pc" "$_o6_pc")
    if [ "$_o6_c0" -lt 1 ]; then
      if [ "${_o6_soft:-0}" = 1 ]; then echo "doctor --selftest: NOTE (O680[$_o6_pl]: a plain read of the absent tip did not run the promisor plant on this git, so its row is unrun)"; else _pq_fail "O680[$_o6_pl]: a plain read of the absent tip did not run the promisor plant (the cell proves nothing)"; fi
      return 0
    fi
    _o6_ran=1
    [ "$_o6_cb" = 0 ] && _o6_hon=honours || _o6_hon=ignores
    echo "doctor --selftest: NOTE (O680[$_o6_pl]: this git $_o6_hon GIT_NO_LAZY_FETCH [M, measured by the cell's own control])"
    _o6_pfxv="$_pq_nci GIT_SSH_COMMAND=$_o6_x/ssh-shim.sh${_o6_pp:+ PATH=$_o6_pp}"
    for _o6_m in '' --quick; do
      rm -f "$_o6_t/CANARY"; _pq_pfx=$_o6_pfxv; _pq_run "$_o6_t" $_o6_m; _pq_pfx=$_pq_nci
      [ "$(_o6_n)" = 0 ] || _pq_fail "O680[$_o6_pl $_o6_m]: doctor fired the promisor plant with the skip in place"
      printf '%s\n' "$_pq_out" | grep -qF 'merge relationship: not read - the checkout-git row above has a finding' || _pq_fail "O680[$_o6_pl $_o6_m]: no 'not read' row"
    done
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' "$0" > "$_o6_t/scripts/doctor.sh"
    cmp -s "$0" "$_o6_t/scripts/doctor.sh" && _pq_fail "O680[$_o6_pl]: the skip mutant did not apply"
    rm -f "$_o6_t/CANARY"; _pq_pfx=$_o6_pfxv; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
    if [ "$_o6_cb" = 0 ]; then
      [ "$(_o6_n)" = 0 ] || _pq_fail "O680[$_o6_pl]: with the skip removed the lazy-fetch belt did not hold (the belt is ignored here, or a read lost it)"
      printf '%s\n' "$_pq_out" | grep -qF "merge relationship: unknown - could not read .kit/dials.conf at origin's tip here" || _pq_fail "O680[$_o6_pl]: with the skip removed the later reads were not reached (the cell proves nothing)"
    else
      [ "$(_o6_n)" -ge 1 ] || _pq_fail "O680[$_o6_pl]: this git ignores GIT_NO_LAZY_FETCH, so with the skip removed the plant must fire (it did not: the skip is not shown to be load-bearing)"
    fi
    sed -e '/# MUT-RELSKIP$/s/^.*$/    :/' -e '/GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1/s/GIT_NO_LAZY_FETCH=1 //g' "$0" > "$_o6_t/scripts/doctor.sh"
    rm -f "$_o6_t/CANARY"; _pq_pfx=$_o6_pfxv; _pq_run "$_o6_t"; _pq_pfx=$_pq_nci
    [ "$(_o6_n)" -ge 1 ] || _pq_fail "O680[$_o6_pl]: with the skip and the belt both removed the plant did not fire (the belt is not shown to be load-bearing)"
    cp "$0" "$_o6_t/scripts/doctor.sh"
  }
  _o6_pc=$PATH; _o6_pcv pcnew ''
  _o6_pc="$_o6_x/bin:$(dirname "$_o6_real"):/usr/bin:/bin"; _o6_pcv pcstripped "$_o6_pc"   # a fixture git that drops the variable: a stand-in for a git without it
  # the REAL /usr/bin/git, when it is another git than the one above and runnable (a Mac without command-line tools gets a stub that opens an installer: not touched). The same cell, the git as found; the NOTE above says whether it honoured the variable.
  if [ "$_o6_real" != /usr/bin/git ] && [ -x /usr/bin/git ] && { [ "$(uname -s)" != Darwin ] || xcode-select -p >/dev/null 2>&1; }; then
    _o6_rv=$(/usr/bin/git --version 2>/dev/null) || _o6_rv=''
    _o6_ran=0; _o6_soft=1; _o6_pc="/usr/bin:/bin"; _o6_pcv pcrealgit "$_o6_pc"; _o6_soft=0
    if [ "$_o6_ran" = 1 ]; then echo "doctor --selftest: NOTE (O680 real git: the partial-clone cell ran with /usr/bin/git, '$_o6_rv')"; fi
  else echo "doctor --selftest: NOTE (O680 real git: not run; no separate runnable /usr/bin/git; the stand-in ran)"; fi
  # preflight --url-kind from doctor's side: a value starting with '-' is helper, https is remote (the cells above reach it through the real doctor)
  [ "$(sh scripts/preflight.sh --url-kind '--upload-pack=x')" = helper ] && [ "$(sh scripts/preflight.sh --url-kind https://example.invalid/a/b.git)" = remote ] \
    || _pq_fail "O680[kind]: preflight --url-kind did not say helper for a leading '-' and remote for https"
  # shellcheck disable=SC2086  # the paths are mktemp names
  rm -rf $_o6_all 2>/dev/null || true

  # C7: a seam run stays silent
  _pq_seam=$(cd "$_pq_a" && HOME="$_pq_a" GIT_CEILING_DIRECTORIES="$_pq_a" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh "$_pq_a/scripts/doctor.sh" --selftest-e2e 2>&1 || true)
  printf '%s\n' "$_pq_seam" | grep -qE -e '^doctor \[' -e '^doctor: .*steps;' -e '^doctor: finished' \
    && _pq_fail "C7: a --selftest-e2e run printed a progress line" || true

  # C8a: the verdict comes from verify's exit status, not from the rows it printed
  _pq_run "$(_pq_tree 1 3 'exit 1')"
  printf '%s\n' "$_pq_out" | grep -qE '^  conformance +FAIL$' || _pq_fail "C8a: a verify that printed PASS rows and exited 1 did not render conformance FAIL"
  _pq_z=$(_pq_tree 1 0 'exit 0'); _pq_run "$_pq_z"
  printf '%s\n' "$_pq_out" | grep -qE '^  conformance +PASS$' || _pq_fail "C8a: a silent verify that exited 0 did not render conformance PASS"
  printf '%s\n' "$_pq_err" | grep -qE "^doctor \[1/[0-9]+\] done in .*\(row 0/$(grep -c '^check ' "$_pq_z/conformance/verify.sh") reported\)" \
    || _pq_fail "C8a: a battery that reported no rows did not say 'row 0/R'"

  # WHY (SWAS-212): a failing gating row says why, on stdout, under its row; the Overall line names the dimensions that failed. The row lines
  # themselves are unchanged (C8a above and row B still match them). Real path, stub batteries; the seam arms follow; then four mutants.
  _wy_mut() {  # <tree> <sed script>: the tree's doctor.sh becomes a mutated copy of this one; rc 1 when the mutation did not apply
    sed "$2" "$0" > "$1/scripts/doctor.sh"
    ! cmp -s "$0" "$1/scripts/doctor.sh"
  }
  _wy_esc=$(printf '\033')
  _wy_t=$(_pq_tree 1 3 'printf "  [control] bad-one FAIL\n  [control] bad-two FAIL\n  [doc] unv-one UNVERIFIED\n  [control] fine-one PASS\n  [control] ev\033[31mil FAIL\n"; exit 1'); _pq_run "$_wy_t"
  printf '%s\n' "$_pq_out" | grep -qE '^  conformance +FAIL$' || _pq_fail "WHY1: the conformance row text moved"
  for _wy_r in 'bad-one FAIL' 'bad-two FAIL' 'unv-one UNVERIFIED' 'ev\[31mil FAIL'; do
    printf '%s\n' "$_pq_out" | grep -qE "^      $_wy_r\$" || _pq_fail "WHY1: the failing row '$_wy_r' is not printed under the conformance row"
  done
  printf '%s\n' "$_pq_out" | grep -qF 'fine-one' && _pq_fail "WHY1: a PASS row was listed as a cause" || true
  printf '%s\n' "$_pq_out" | grep -q "$_wy_esc" && _pq_fail "WHY1: a control byte reached stdout" || true
  _wy_a=$(printf '%s\n' "$_pq_out" | grep -nE '^  conformance +FAIL$' | head -1 | cut -d: -f1); _wy_b=$(printf '%s\n' "$_pq_out" | grep -n '^      bad-one FAIL$' | head -1 | cut -d: -f1)
  { [ -n "$_wy_a" ] && [ -n "$_wy_b" ] && [ "$_wy_a" -lt "$_wy_b" ]; } || _pq_fail "WHY1: the cause rows do not follow the conformance row"
  printf '%s\n' "$_pq_out" | grep -q '^Overall: FAIL  (' || _pq_fail "WHY1: the Overall: FAIL  ( prefix moved"
  printf '%s\n' "$_pq_out" | grep -qF 'Overall: FAIL  (a gating dimension failed: conformance — the rows above say why' || _pq_fail "WHY1: the Overall line does not name conformance alone"
  # no row named (the C8a stub): the line says so; a PASS battery adds nothing
  _pq_run "$(_pq_tree 1 3 'exit 1')"
  printf '%s\n' "$_pq_out" | grep -qxF '      (verify failed without naming a row)' || _pq_fail "WHY2: a failing battery that names no row did not say so"
  _pq_run "$(_pq_tree 1 3 'exit 0')"
  printf '%s\n' "$_pq_out" | grep -qF 'without naming a row' && _pq_fail "WHY2: a passing battery printed the no-row line" || true
  # claims: the registry's FAIL lines, not its passes; the Overall line names claims
  _wy_c=$(_pq_tree 1 3 'exit 0' 'printf "  FAIL claim-alpha: broken\n  pass claim-beta\nclaims: 1 pass · 0 N-A · 0 unverified · 1 fail\n"; exit 1'); _pq_run "$_wy_c"
  printf '%s\n' "$_pq_out" | grep -qE '^  claims +FAIL' || _pq_fail "WHY3: the claims row text moved"
  printf '%s\n' "$_pq_out" | grep -qxF '      FAIL claim-alpha: broken' || _pq_fail "WHY3: the registry's FAIL line is not printed under the claims row"
  printf '%s\n' "$_pq_out" | grep -qF 'claim-beta' && _pq_fail "WHY3: a passing claim was listed as a cause" || true
  printf '%s\n' "$_pq_out" | grep -qF 'Overall: FAIL  (a gating dimension failed: claims — the rows above say why' || _pq_fail "WHY3: the Overall line does not name claims alone"
  _pq_run "$(_pq_tree 1 3 'exit 1' 'exit 1')"
  printf '%s\n' "$_pq_out" | grep -qF 'Overall: FAIL  (a gating dimension failed: conformance, claims — the rows above say why' || _pq_fail "WHY4: the Overall line does not name both failing dimensions"
  # the cap: 12 failing rows print 10 and a count line
  _pq_run "$(_pq_tree 1 3 'i=1; while [ "$i" -le 12 ]; do printf "  [control] cap-$i FAIL\n"; i=$((i+1)); done; exit 1')"
  [ "$(printf '%s\n' "$_pq_out" | grep -c '^      cap-')" = 10 ] && printf '%s\n' "$_pq_out" | grep -qxF '      ... and 2 more (first 10 shown)' || _pq_fail "WHY5: 12 failing rows were not capped at 10 with a count line"
  # the seam arms (--selftest-e2e): the same lines under the same rows
  _wy_sd=$(mktemp -d)
  printf 'printf "  [control] seam-bad FAIL\\n"\nexit 1\n' > "$_wy_sd/v"; printf 'echo "FAIL claim-seam"\nexit 1\n' > "$_wy_sd/c"
  _wy_so=$(DOCTOR_VERIFY_CMD="sh $_wy_sd/v" DOCTOR_CLAIMS_CMD="sh $_wy_sd/c" sh "$0" --selftest-e2e 2>&1) || true
  printf '%s\n' "$_wy_so" | grep -qxF '      seam-bad FAIL' || _pq_fail "WHY6: the seam arm did not print the failing conformance row"
  printf '%s\n' "$_wy_so" | grep -qxF '      FAIL claim-seam' || _pq_fail "WHY6: the seam arm did not print the registry's FAIL line"
  printf '%s\n' "$_wy_so" | grep -qF 'failed: conformance, claims —' || _pq_fail "WHY6: the seam arm's Overall line does not name both dimensions"
  rm -rf "$_wy_sd"
  # mutants: each must drop what its cell asserts
  if _wy_mut "$_wy_t" '/# MUT-DOCROWS$/s/^.*$/    :/'; then _pq_run "$_wy_t"
    printf '%s\n' "$_pq_out" | grep -qxF '      bad-one FAIL' && _pq_fail "WHY mutant DOCROWS survived (the row names are not load-bearing)" || true
  else _pq_fail "WHY mutant DOCROWS did not apply"; fi
  if _wy_mut "$_wy_t" '/# MUT-DOCDIMS$/s/^.*$/  :/'; then _pq_run "$_wy_t"
    printf '%s\n' "$_pq_out" | grep -qF 'failed: conformance —' && _pq_fail "WHY mutant DOCDIMS survived (the accumulator is not load-bearing)" || true
  else _pq_fail "WHY mutant DOCDIMS did not apply"; fi
  if _wy_mut "$_wy_t" '/# MUT-DOCOVERALL$/s/\${gate_dims:-unnamed}/conformance\/claims/'; then _pq_run "$_wy_t"
    printf '%s\n' "$_pq_out" | grep -qF 'failed: conformance —' && _pq_fail "WHY mutant DOCOVERALL survived (a fixed dimension list passes)" || true
  else _pq_fail "WHY mutant DOCOVERALL did not apply"; fi
  if _wy_mut "$_wy_c" '/# MUT-DOCCLAIMS$/s/^.*$/  :/'; then _pq_run "$_wy_c"
    printf '%s\n' "$_pq_out" | grep -qxF '      FAIL claim-alpha: broken' && _pq_fail "WHY mutant DOCCLAIMS survived (the claims lines are not load-bearing)" || true
  else _pq_fail "WHY mutant DOCCLAIMS did not apply"; fi
  rm -rf "$_wy_t" "$_wy_c" 2>/dev/null || true

  # SWAS-223: the release-tag note is the KIT's (it compares the tree's VERSION to a v<VERSION> tag, and an adopter never has the kit's tag), so only a
  # kit-marked tree checks it or prints `latest-tag:`. Real path, stub batteries, no git repository in either tree. The adopter tree must still
  # print its git row (else a silent row proves nothing); the kit tree is the non-vacuity anchor; then one mutant per gate (header, git row).
  _tg_mut() {  # <tree> <sed script>: _wy_mut, and the mutated copy must still parse (a broken copy would "fail" every assertion for the wrong reason)
    _wy_mut "$1" "$2" && sh -n "$1/scripts/doctor.sh"
  }
  _tg_a=$(_pq_tree 0 3 'exit 0'); _pq_run "$_tg_a"
  _tg_row=$(printf '%s\n' "$_pq_out" | grep -E '^  git +' | head -1)
  case "$_tg_row" in *'[branch='*) ;; *) _pq_fail "TAG1: the adopter tree printed no git row (the cells below prove nothing)" ;; esac
  case "$_tg_row" in *untagged/unreleased*) _pq_fail "TAG1: an adopter tree's git row carries the kit's untagged/unreleased note" ;; esac
  case "$_tg_row" in *'; ]') _pq_fail "TAG1: an adopter tree's git row ends on a dangling separator" ;; esac
  printf '%s\n' "$_pq_out" | grep -qF 'latest-tag:' && _pq_fail "TAG1: an adopter tree's header prints latest-tag:" || true
  printf '%s\n' "$_pq_out" | grep -q '^branch: .*VERSION: ' || _pq_fail "TAG1: the adopter header line moved (branch, sha and VERSION are still printed)"
  _tg_k=$(_pq_tree 1 3 'exit 0'); _pq_run "$_tg_k"
  _tg_row=$(printf '%s\n' "$_pq_out" | grep -E '^  git +' | head -1)
  case "$_tg_row" in *'WARN: v'*' untagged/unreleased]') ;; *) _pq_fail "TAG2: a kit-marked tree with no tag lost the untagged/unreleased WARN" ;; esac
  printf '%s\n' "$_pq_out" | grep -qF 'latest-tag:' || _pq_fail "TAG2: a kit-marked tree's header lost latest-tag:"
  if _tg_mut "$_tg_a" '/# MUT-DOCTAGGATE2$/s/^.*$/if false; then/'; then _pq_run "$_tg_a"
    printf '%s\n' "$_pq_out" | grep -qF 'untagged/unreleased' || _pq_fail "TAG mutant DOCTAGGATE2 survived (the git-row gate is not load-bearing)"
  else _pq_fail "TAG mutant DOCTAGGATE2 did not apply"; fi
  if _tg_mut "$_tg_a" '/# MUT-DOCTAGGATE$/s/^.*$/if true; then/'; then _pq_run "$_tg_a"
    printf '%s\n' "$_pq_out" | grep -qF 'latest-tag:' || _pq_fail "TAG mutant DOCTAGGATE survived (the header gate is not load-bearing)"
  else _pq_fail "TAG mutant DOCTAGGATE did not apply"; fi
  rm -rf "$_tg_a" "$_tg_k" 2>/dev/null || true

  # C8b (LOAD-BEARING NEGATIVE): an interrupted battery is never a PASS. Two distinct fail-closed paths, three stubs. The first two
  # record a NON-ZERO status: one kills itself with SIGTERM (a real signal) and, if TERM is ignored, still exits 130; the other is
  # a bare `exit 130`, independent of any signal disposition. The third kills its PARENT (the subshell that would have written the
  # status) with TERM and then KILL (which cannot be ignored), so the status file stays EMPTY: only this leg tests the empty-status
  # path (mutant: empty read as 0). All must FAIL. The whole set runs twice, the second time under an INT-IGNORED launcher (what any
  # background job gives its children): an earlier version of this cell built its first stub from `kill -INT $$`, which is a NO-OP
  # there, so the stub exited 0 and the cell rendered PASS (it failed open; reproduced on plain main d7b1ae27). The second pass
  # pins that: a stub that depends on INT being deliverable reds it.
  for _pq_ign in 0 1; do
  for _pq_kill in 'kill -TERM $$; exit 130' 'exit 130' 'kill -TERM $PPID; kill -KILL $PPID; exit 0'; do
    _pq_ik=$(_pq_tree 1 3 "$_pq_kill"); _pq_run "$_pq_ik"
    printf '%s\n' "$_pq_out" | grep -qE '^  conformance +FAIL$' || _pq_fail "C8b: an interrupted battery ($_pq_kill; INT-ignored launcher=$_pq_ign) did not render conformance FAIL"
    printf '%s\n' "$_pq_out" | grep -qE '^  conformance +PASS' && _pq_fail "C8b: an interrupted battery ($_pq_kill; INT-ignored launcher=$_pq_ign) rendered conformance PASS" || true
    [ "$_pq_rc" = 1 ] || _pq_fail "C8b: an interrupted battery ($_pq_kill; INT-ignored launcher=$_pq_ign) exited $_pq_rc, expected 1"
  done
  done
  _pq_ign=0
  rm -rf "$_pq_a" "$_pq_b" "$_pq_u" "$_pq_tk" "$_pq_z" "$_pq_ik" 2>/dev/null || true

  # — SWAS-357 secrets-in-tree / secrets-in-env cells. Fixtures live in a temp dir (never the real tree) and hold
  #   innocuous marker text, never a real secret. DOCTOR_SECRETS_ROOT / DOCTOR_SECRETS_ENV are honored only under
  #   --selftest-e2e (a real run always walks the working tree and reads the session's variable names).
  #   CI is unset for these cells: under CI (GitHub sets CI=true) a child doctor takes REQUIRE=1, which turns the tree line's
  #   WARN into FAIL; the cells that assert WARN must not depend on the runner. The --require cells pass the flag explicitly,
  #   and the stripped-env cell below sets CI itself on purpose.
  unset CI GITHUB_ACTIONS
  _st=$(mktemp -d); _stt="$_st/tree"; _stm="$_st/mut"
  mkdir -p "$_stt/apps/x" "$_stt/secrets" "$_stt/node_modules/p" "$_stt/.git" "$_stt/link"
  _st_esc=$(printf '\033')
  for _stf in .env apps/x/.env id_rsa x.pem secrets/a .env.example .env.sample node_modules/p/.env .git/.env README.md "esc${_st_esc}[31m.pem"; do
    printf 'FIXTURE-CONTENT-MARKER-8841\n' > "$_stt/$_stf"
  done
  ln -s ../README.md "$_stt/link/.env"   # a secret-named SYMLINK to a benign target: listed by its own name, never followed
  _st_run() {  # <script> <extra doctor args…>: doctor over the fixture tree (stdout only)
    _st_s=$1; shift
    DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh "$_st_s" --selftest-e2e "$@" 2>/dev/null || true
  }
  _st_ok() {  # <output>: the tree cell's whole contract
    printf '%s\n' "$1" | grep -qE '^secrets-in-tree: WARN - 7 ' \
      && printf '%s\n' "$1" | grep -qE '^      \.env$' && printf '%s\n' "$1" | grep -qE '^      apps/x/\.env$' \
      && printf '%s\n' "$1" | grep -qE '^      id_rsa$' && printf '%s\n' "$1" | grep -qE '^      x\.pem$' \
      && printf '%s\n' "$1" | grep -qE '^      secrets/a$' && printf '%s\n' "$1" | grep -qE '^      link/\.env$' \
      && printf '%s\n' "$1" | grep -qE '^      esc\[31m\.pem$' && ! printf '%s\n' "$1" | grep -q "$_st_esc" \
      && ! printf '%s\n' "$1" | grep -qE '\.env\.(example|sample)' \
      && ! printf '%s\n' "$1" | grep -q 'node_modules' && ! printf '%s\n' "$1" | grep -qE '^      \.git/' \
      && ! printf '%s\n' "$1" | grep -q 'FIXTURE-CONTENT-MARKER-8841'
  }
  _st_out=$(_st_run "$0")
  _st_ok "$_st_out" || { echo "doctor --selftest: FAIL (secrets-in-tree: a planted .env / apps/x/.env / id_rsa / x.pem / secrets/a was not WARNed by name, or a template / node_modules / .git file was listed, or content leaked)"; sfail=1; }
  # stripped environment (selftest-hermetic face (a), plus env -i): no HOME, no LANG, no git identity or config, only PATH.
  # The line must read the same (WARN, 7 names) and, with CI=1 set by the runner, must turn to FAIL (REQUIRE) and not before.
  _st_so=$(env -i PATH="$PATH" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh "$0" --selftest-e2e 2>/dev/null) || true
  _st_ok "$_st_so" || { echo "doctor --selftest: FAIL (secrets-in-tree: the line changed under a stripped environment (env -i, PATH only))"; sfail=1; }
  _st_so=$(env -i PATH="$PATH" CI=true GITHUB_ACTIONS=true DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh "$0" --selftest-e2e 2>/dev/null) || true
  printf '%s\n' "$_st_so" | grep -qE '^secrets-in-tree: FAIL - 7 ' \
    || { echo "doctor --selftest: FAIL (secrets-in-tree: under CI=true the line did not become FAIL - 7)"; sfail=1; }
  _st_rq=0; _st_qo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh "$0" --selftest-e2e --require 2>/dev/null) || _st_rq=$?
  { printf '%s\n' "$_st_qo" | grep -qE '^secrets-in-tree: FAIL - ' && [ "$_st_rq" = 1 ]; } \
    || { echo "doctor --selftest: FAIL (secrets-in-tree under --require did not FAIL with exit 1; exit $_st_rq)"; sfail=1; }
  mkdir -p "$_st/clean"; : > "$_st/clean/.env.example"
  _st_co=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_st/clean" sh "$0" --selftest-e2e --require 2>/dev/null) || true
  printf '%s\n' "$_st_co" | grep -qE '^secrets-in-tree: OK' || { echo "doctor --selftest: FAIL (secrets-in-tree: a tree with only .env.example did not read OK)"; sfail=1; }
  # SWAS-662: doctor over a REAL repository (its checkout-git row reads that repository's own ./.git/config) with the secrets fixture as DOCTOR_SECRETS_ROOT.
  # actions/checkout leaves includeIf keys whose NAMES hold ".git/" in ./.git/config, so the row prints "./.git/config sets key(s)": the tree cell's whole
  # contract must hold beside it. The planted url / credential key names hold a secret-shaped marker (built here, lower case: key names print lower-cased): it must reach no output.
  _st_rp="$_st/repo"; _st_ab=$(cd "$(dirname "$0")" && pwd); _st_lk="kitleak""a$$"; _st_lk2="kitleak""b$$"
  _st_gitx() { env -i PATH="$PATH" HOME="$_st" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git "$@"; }
  _st_rr() {  # <preflight copy source>: a copy of this script in the fixture (it cds to its own parent, so it runs in the fixture repository); stdout and stderr together
    cp "$1" "$_st_rp/scripts/preflight.sh"; cp "$0" "$_st_rp/scripts/doctor.sh"
    ( cd "$_st_rp" && env -i PATH="$PATH" HOME="$_st" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh scripts/doctor.sh --selftest-e2e 2>&1 ) || true
  }
  mkdir -p "$_st_rp/scripts"
  if _st_gitx -C "$_st_rp" init -q . >/dev/null 2>&1 && [ -f "$_st_ab/preflight.sh" ]; then
    _st_gitx -C "$_st_rp" config 'includeif.gitdir:/x/.git/worktrees/*.path' /nonexistent
    _st_gitx -C "$_st_rp" config "url.https://x:${_st_lk}@h/.insteadof" y
    _st_gitx -C "$_st_rp" config "credential.https://u:${_st_lk}@h.helper" y
    _st_gitx -C "$_st_rp" config 'http.https://github.com/.extraheader' "AUTHORIZATION: basic $_st_lk2"
    _st_go=$(_st_rr "$_st_ab/preflight.sh")
    printf '%s\n' "$_st_go" | grep -qE '^checkout-git: WARN - [0-9]+ finding' \
      || { echo "doctor --selftest: FAIL (secrets-in-tree: the real-repository fixture did not read checkout-git WARN, so the cells below prove nothing)"; sfail=1; }
    _st_ok "$_st_go" \
      || { echo "doctor --selftest: FAIL (secrets-in-tree: beside a checkout-git row for a real ./.git/config holding includeIf / url / credential keys, the tree line changed)"; sfail=1; }
    printf '%s\n' "$_st_go" | grep -qF '[includeif.*.path] [url.*.insteadof] [credential.*.helper]' \
      || { echo "doctor --selftest: FAIL (checkout-git: the key names were not printed with the subsection withheld)"; sfail=1; }
    case "$_st_go" in
      *"$_st_lk"*|*"$_st_lk2"*) echo "doctor --selftest: FAIL (checkout-git: a secret-shaped marker from a config key name or value reached the output)"; sfail=1 ;;
    esac
    # mutant: the key printed whole (a sed cut of the fixture's copy of preflight.sh) must put the marker in the output
    sed '/# MUT-GPMASK$/s/\*\.\*) gp_k=/*.*) gp_kx=/' "$_st_ab/preflight.sh" > "$_st/pf-mut.sh"
    if cmp -s "$_st_ab/preflight.sh" "$_st/pf-mut.sh"; then echo "doctor --selftest: FAIL (checkout-git mutant key-printed-whole: the mutation did not apply)"; sfail=1
    else
      _st_gm=$(_st_rr "$_st/pf-mut.sh")
      case "$_st_gm" in *"$_st_lk"*) : ;; *) echo "doctor --selftest: FAIL (checkout-git mutant key-printed-whole survived: the marker did not reach the output)"; sfail=1 ;; esac
    fi
  else
    echo "doctor --selftest: FAIL (the real-repository fixture could not be built: git init failed or scripts/preflight.sh is absent)"; sfail=1
  fi
  mkdir -p "$_st/big/secrets"; _st_i=0
  while [ "$_st_i" -lt 25 ]; do : > "$_st/big/secrets/f$_st_i"; _st_i=$((_st_i+1)); done
  _st_bo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_st/big" sh "$0" --selftest-e2e 2>/dev/null) || true
  { printf '%s\n' "$_st_bo" | grep -q '\.\.\. and 5 more (25 in all; first 20 shown)' \
    && [ "$(printf '%s\n' "$_st_bo" | grep -c '^      secrets/f')" = 20 ]; } \
    || { echo "doctor --selftest: FAIL (secrets-in-tree: 25 findings were not capped at 20 with a count line)"; sfail=1; }
  # env: a planted FOO_TOKEN is listed by NAME; its value, and an innocent variable, never appear
  _st_eo=$(FOO_TOKEN=ENV-VALUE-MARKER-5527 INNOCENT_VAR=ENV-VALUE-MARKER-5527 KIT_TRACKER_X=ENV-VALUE-MARKER-5527 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ENV=1 sh "$0" --selftest-e2e 2>/dev/null) || true
  { printf '%s\n' "$_st_eo" | grep -qE '^secrets-in-env: WARN - ' && printf '%s\n' "$_st_eo" | grep -qE '^      FOO_TOKEN$' \
    && printf '%s\n' "$_st_eo" | grep -qE '^      KIT_TRACKER_X$' && ! printf '%s\n' "$_st_eo" | grep -q 'INNOCENT_VAR' \
    && ! printf '%s\n' "$_st_eo" | grep -q 'ENV-VALUE-MARKER-5527'; } \
    || { echo "doctor --selftest: FAIL (secrets-in-env: FOO_TOKEN / KIT_TRACKER_X not listed by name, INNOCENT_VAR listed, or a value leaked)"; sfail=1; }
  # unreadable subtree: the line says so instead of reading OK (skipped when the selftest runs as a user who can read a mode-000 dir)
  mkdir -p "$_st/unr/sub"; chmod 000 "$_st/unr/sub"
  _st_unr_on=1; [ ! -r "$_st/unr/sub" ] || _st_unr_on=0
  _st_uo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_st/unr" sh "$0" --selftest-e2e 2>/dev/null) || true
  [ "$_st_unr_on" = 0 ] || printf '%s\n' "$_st_uo" | grep -qE '^secrets-in-tree: WARN - .*some paths unreadable' \
    || { echo "doctor --selftest: FAIL (secrets-in-tree: an unreadable subtree read OK or silent, not 'some paths unreadable')"; sfail=1; }
  # coupling: the mirrored secret-name set is the guard's. Compared: every alternation line of _is_secret_path and the template
  # list of _is_secret_hit. A missing guard file is a FAIL on the kit tree and a skip (rc 2) elsewhere.
  _st_alts() { sed -n "/^$2() {/,/^}/p" "$1" | grep -E '^[[:space:]]+\*\.env\|.*\) return 0 ;;$' | sed 's/^[[:space:]]*//'; }
  _st_tpl() { sed -n "/^$2() {/,/^}/p" "$1" | grep -o '\.env\.example|[^)]*'; }
  _st_couple() {  # <guard file>: 0 coupled, 1 drift (or guard missing on the kit tree), 2 skipped (no guard, not the kit tree)
    if [ ! -f "$1" ]; then
      if [ -f docs/ROADMAP-KIT.md ] || [ -f .github/workflows/golden-path.yml ]; then return 1; fi
      return 2
    fi
    _stc_a=$(_st_alts "$0" _sd_is_secret)
    { [ -n "$_stc_a" ] && [ "$_stc_a" = "$(_st_alts "$1" _is_secret_path)" ]; } || return 1
    _stc_t=$(_st_tpl "$0" _sd_is_secret)
    { [ -n "$_stc_t" ] && [ "$_stc_t" = "$(_st_tpl "$1" _is_secret_hit)" ]; } || return 1
    return 0
  }
  _st_gc=.claude/hooks/guard-core.sh
  _st_cr=0; _st_couple "$_st_gc" || _st_cr=$?
  [ "$_st_cr" = 0 ] || [ "$_st_cr" = 2 ] \
    || { echo "doctor --selftest: FAIL (secrets coupling: doctor's secret-name set drifted from the guard's _is_secret_path / _is_secret_hit, or the guard file is missing on the kit tree)"; sfail=1; }
  if [ -f "$_st_gc" ]; then
    sed 's/\*\.pem|/*.pem|*.p12|/' "$_st_gc" > "$_st/guard-drift"
    _st_cr=0; _st_couple "$_st/guard-drift" || _st_cr=$?
    [ "$_st_cr" = 1 ] || { echo "doctor --selftest: FAIL (secrets coupling mutant: a guard set with an added name did not red the coupling cell)"; sfail=1; }
    sed 's/\.env\.dist) return 1/.env.dist|.env.local) return 1/' "$_st_gc" > "$_st/guard-tpl"
    cmp -s "$_st_gc" "$_st/guard-tpl" && { echo "doctor --selftest: FAIL (secrets coupling mutant: the template-drift mutation did not apply)"; sfail=1; }
    _st_cr=0; _st_couple "$_st/guard-tpl" || _st_cr=$?
    [ "$_st_cr" = 1 ] || { echo "doctor --selftest: FAIL (secrets coupling mutant: a drifted template list did not red the coupling cell)"; sfail=1; }
  fi
  if [ -f docs/ROADMAP-KIT.md ] || [ -f .github/workflows/golden-path.yml ]; then
    _st_cr=0; _st_couple "$_st/no-such-guard" || _st_cr=$?
    [ "$_st_cr" = 1 ] || { echo "doctor --selftest: FAIL (secrets coupling: a missing guard file on the kit tree was skipped, not failed)"; sfail=1; }
  fi
  # one load-bearing mutant per control, on a copy of this script (it cds to its own parent, so the copy lives under scripts/)
  _st_mut() {  # <label> <sed expr> <cell: tree|require|env>: the mutated copy must FAIL the cell it breaks
    mkdir -p "$_stm/scripts"; sed "$2" "$0" > "$_stm/scripts/doctor.sh"
    if cmp -s "$0" "$_stm/scripts/doctor.sh"; then echo "doctor --selftest: FAIL (secrets mutant $1: the mutation did not apply)"; sfail=1; return 0; fi
    case $3 in
      tree) _st_mo=$(_st_run "$_stm/scripts/doctor.sh"); _st_ok "$_st_mo" && { echo "doctor --selftest: FAIL (secrets mutant $1 survived the tree cell)"; sfail=1; } || true ;;
      cap) _st_mo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_st/big" sh "$_stm/scripts/doctor.sh" --selftest-e2e 2>/dev/null) || true
        printf '%s\n' "$_st_mo" | grep -q 'and 5 more' && { echo "doctor --selftest: FAIL (secrets mutant $1 survived the cap cell)"; sfail=1; } || true ;;
      require) _st_mr=0; _st_mo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_stt" sh "$_stm/scripts/doctor.sh" --selftest-e2e --require 2>/dev/null) || _st_mr=$?
        [ "$_st_mr" = 1 ] && { echo "doctor --selftest: FAIL (secrets mutant $1 survived: --require still exited 1)"; sfail=1; } || true ;;
      unr) _st_mo=$(DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ROOT="$_st/unr" sh "$_stm/scripts/doctor.sh" --selftest-e2e 2>/dev/null) || true
        [ "$_st_unr_on" = 0 ] || { ! printf '%s\n' "$_st_mo" | grep -q 'some paths unreadable' || { echo "doctor --selftest: FAIL (secrets mutant $1 survived the unreadable cell)"; sfail=1; }; } ;;
      env) _st_mo=$(FOO_TOKEN=ENV-VALUE-MARKER-5527 DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true DOCTOR_SECRETS_ENV=1 sh "$_stm/scripts/doctor.sh" --selftest-e2e 2>/dev/null) || true
        printf '%s\n' "$_st_mo" | grep -q 'ENV-VALUE-MARKER-5527' || { echo "doctor --selftest: FAIL (secrets mutant $1 survived: the value did not leak)"; sfail=1; } ;;
    esac
  }
  _st_mut template-exemption '/\.env\.example|\.env\.sample/d' tree
  _st_mut prune-dropped 's/-o -name node_modules/-o -name nomatch/' tree
  _st_mut git-prune-dropped 's/-name \.git -o/-name nomatch -o/' tree
  _st_mut symlink-skipped 's/ -o -type l//' tree
  # shellcheck disable=SC2016  # a sed script, literal on purpose
  _st_mut content-printed 's/|| printf .%s\\n. "\$_sd_p"$/|| printf "%s %s\\n" "$_sd_p" "$(cat "$1\/$_sd_p")"/' tree
  _st_mut ctrl-not-stripped 's/LC_ALL=C tr -d [^|]*|/cat |/' tree
  # shellcheck disable=SC2016  # a sed script, literal on purpose
  _st_mut unreadable-silent 's/ || printf .%s\\n. "\$_sd_mark")/)/' unr
  _st_mut cap-removed 's/^_sd_cap=20$/_sd_cap=2000/' cap
  _st_mut require-not-fail 's/_sd_v=FAIL; _gate_fail secrets-in-tree;/_sd_v=FAIL;/' require
  _st_mut value-printed 's/print k }/print k "=" ENVIRON[k] }/' env
  chmod 755 "$_st/unr/sub" 2>/dev/null || true
  rm -rf "$_st" 2>/dev/null || true

  # — SWAS-1042 D1-D3: the git row carries a note when the main checkout's live guard lags origin (read through `preflight --hooks-lag-only`), only behind the git-plants gate.
  #   Each fixture is a real repository on main with doctor.sh and preflight.sh committed in it (so the dirty check reads clean), a tracking ref standing in for origin, and no server.
  _dh_t=$(mktemp -d); _dh_ab=$(cd "$(dirname "$0")" && pwd)
  _dh_g() { env -i PATH="$PATH" HOME="$_dh_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main "$@" >/dev/null 2>&1 || :; }
  _dh_fx() {  # <name> <lag|equal>: a checkout whose origin/main is one .claude/hooks commit ahead (lag) or equal; sets _dh_d
    _dh_d="$_dh_t/$1"; rm -rf "$_dh_d"; mkdir -p "$_dh_d/scripts" "$_dh_d/.claude/hooks" "$_dh_d/hooks"
    cp "$0" "$_dh_d/scripts/doctor.sh"; cp "$_dh_ab/preflight.sh" "$_dh_d/scripts/preflight.sh"
    printf 'g0\n' > "$_dh_d/.claude/hooks/g"; printf 'p0\n' > "$_dh_d/hooks/pre-push"
    _dh_g -C "$_dh_d" init -q .; _dh_g -C "$_dh_d" add -A; _dh_g -C "$_dh_d" commit -q -m base
    _dh_g -C "$_dh_d" remote add origin "$_dh_t/$1-origin.git"
    if [ "$2" = lag ]; then
      printf 'g1\n' > "$_dh_d/.claude/hooks/g"; _dh_g -C "$_dh_d" commit -q -am guard1
      _dh_g -C "$_dh_d" update-ref refs/remotes/origin/main HEAD; _dh_g -C "$_dh_d" reset -q --hard HEAD~1
    else
      _dh_g -C "$_dh_d" update-ref refs/remotes/origin/main HEAD
    fi
    _dh_g -C "$_dh_d" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  }
  _dh_run() {  # <dir> [PATH prefix] -> _dh_row: the git row of one default-posture run in that checkout
    _dh_o=$( cd "$1" && env -i PATH="${2:+$2:}$PATH" HOME="$_dh_t" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true sh scripts/doctor.sh --selftest-e2e 2>/dev/null ) || :
    _dh_row=$(printf '%s\n' "$_dh_o" | grep -E '^  git +' | head -1) || :
  }
  _dh_note='WARN: the live guard lags origin/main by 1 commit(s) that touch .claude/hooks or hooks/pre-push (relative to your last git fetch). Fix: git pull --ff-only in '
  _dh_fx dlag lag; _dh_lag=$_dh_d; _dh_run "$_dh_lag"
  case "$_dh_row" in
    *"$_dh_note"*) ;;
    *) echo "doctor --selftest: FAIL (DOCHOOKSLAG-warn: a lagging main checkout's git row lacks the lag note: $_dh_row)"; sfail=1 ;;
  esac
  printf '%s\n' "$_dh_row" | grep -qE '^  git +WARN ' || { echo "doctor --selftest: FAIL (DOCHOOKSLAG-warn: a lagging main checkout's git row does not read WARN: $_dh_row)"; sfail=1; }
  _dh_fx dequal equal; _dh_run "$_dh_d"
  case "$_dh_row" in
    *"[branch=main;"*) ;;
    *) echo "doctor --selftest: FAIL (DOCHOOKSLAG-equal: the equal fixture printed no git row, so the cell proves nothing: $_dh_row)"; sfail=1 ;;
  esac
  case "$_dh_row" in
    *"lags origin"*) echo "doctor --selftest: FAIL (DOCHOOKSLAG-equal: an equal main checkout's git row carries a lag note: $_dh_row)"; sfail=1 ;;
  esac
  _dh_fx dgate lag; _dh_gate=$_dh_d; _dh_g -C "$_dh_gate" config core.fsmonitor true
  mkdir -p "$_dh_t/stub"; _dh_real=$(command -v git); rm -f "$_dh_t/glog"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$_dh_t/glog" "$_dh_real" > "$_dh_t/stub/git"; chmod 755 "$_dh_t/stub/git"
  _dh_run "$_dh_gate" "$_dh_t/stub"
  case "$_dh_row" in
    *"dirty check UNVERIFIED"*) ;;
    *) echo "doctor --selftest: FAIL (DOCHOOKSLAG-gated: a planted core.fsmonitor did not close the git-plants gate, so the cell proves nothing: $_dh_row)"; sfail=1 ;;
  esac
  case "$_dh_row" in
    *"lags origin"*) echo "doctor --selftest: FAIL (DOCHOOKSLAG-gated: a closed git-plants gate still printed a lag note: $_dh_row)"; sfail=1 ;;
  esac
  if [ -s "$_dh_t/glog" ] && grep -qF '.claude/hooks' "$_dh_t/glog"; then echo "doctor --selftest: FAIL (DOCHOOKSLAG-gated: a git call read .claude/hooks while the git-plants gate was closed)"; sfail=1; fi
  # mutants: MUT-DOCHL drops doctor's call to the mode (killed by D1); MUT-DOCHLGATE drops the gate test on that call (killed by D3: a recorded git call carries .claude/hooks)
  sed '/# MUT-DOCHL$/s/--hooks-lag-only/--git-plants-only/' "$0" > "$_dh_lag/scripts/doctor.sh"
  if cmp -s "$0" "$_dh_lag/scripts/doctor.sh"; then echo "doctor --selftest: FAIL (mutant MUT-DOCHL did not apply: the sed expression matched nothing)"; sfail=1
  else
    _dh_run "$_dh_lag"
    case "$_dh_row" in
      *"lags origin"*) echo "doctor --selftest: FAIL (mutant MUT-DOCHL survived: the lag note is still in the row)"; sfail=1 ;;
    esac
  fi
  cp "$0" "$_dh_lag/scripts/doctor.sh"
  sed '/# MUT-DOCHLGATE$/s/"\$_git_skip" = 0/"$_git_skip" != 99/' "$0" > "$_dh_gate/scripts/doctor.sh"
  if cmp -s "$0" "$_dh_gate/scripts/doctor.sh"; then echo "doctor --selftest: FAIL (mutant MUT-DOCHLGATE did not apply: the sed expression matched nothing)"; sfail=1
  else
    rm -f "$_dh_t/glog"; _dh_run "$_dh_gate" "$_dh_t/stub"
    if [ -s "$_dh_t/glog" ] && grep -qF '.claude/hooks' "$_dh_t/glog"; then :; else echo "doctor --selftest: FAIL (mutant MUT-DOCHLGATE survived: no git call read .claude/hooks with the gate test dropped)"; sfail=1; fi
  fi
  rm -rf "$_dh_t" 2>/dev/null || true

  # — SWAS-1100: the heartbeat cells DOCPG-H1 to DOCPG-H5 and DOCPG-A1, and the mutants MUT-PGTICK, MUT-PGTKSTATE, MUT-PGTKKILL, MUT-PGTKGATE
  #   and MUT-FD9SCOPE. Each fixture is a temp tree (the _dh_fx pattern) holding a copy of this script, preflight.sh and a fake
  #   conformance/verify.sh whose check() runs its command as verify.sh does and prints "  [control] <name> PASS". A seam run with
  #   DOCTOR_VERIFY_CMD empty reaches _pg_verify on that file. Every cell reds through _hb_red, so a mutant's run can be asked
  #   WHICH FAIL text it hit. Time figures are [E], not measured: a cell costs a few seconds, and each probe adds a 3 s wait.
  _hb_t=$(mktemp -d 2>/dev/null) || _hb_t=''
  if [ -z "$_hb_t" ]; then
    _pq_fail "DOCPG-H1: mktemp -d made no scratch directory, so the heartbeat cells ran nothing"
  else
    _hb_bad=0; _hb_why=''; _hb_force=''; _hb_tick=''
    _hb_red() {  # <text>: this cell reds, with that FAIL text
      _hb_bad=1; _hb_why="${_hb_why:+$_hb_why; }$1"
    }
    _hb_tree() {  # <name> <check rows, one per line>: a fixture tree; sets _hb_d
      _hb_d="$_hb_t/$1"; rm -rf "$_hb_d"; mkdir -p "$_hb_d/scripts" "$_hb_d/conformance"
      cp "$0" "$_hb_d/scripts/doctor.sh"; cp "$_dh_ab/preflight.sh" "$_hb_d/scripts/preflight.sh"
      {
        # shellcheck disable=SC2016  # the fake verify.sh's own text, literal on purpose
        printf 'check() { _hk_k=$1; _hk_n=$2; shift 2; _hk_o=$("$@" 2>&1); printf "  [%%s] %%s PASS\\n" "$_hk_k" "$_hk_n"; }\n'
        printf '%s\n' "$2"
      } > "$_hb_d/conformance/verify.sh"
    }
    _hb_doc() {  # <tree> <stdout file> <stderr file or FIFO>: one seam run of that tree's doctor, stdin /dev/null; _hb_force and _hb_tick pick the heartbeat seams
      # shellcheck disable=SC2086  # the two seam words hold no blanks
      ( cd "$1" && env -i PATH="$PATH" HOME="$1" GIT_CEILING_DIRECTORIES="$1" ${_hb_force:+DOCTOR_PG_FORCE=1} ${_hb_tick:+DOCTOR_PG_TICK=$_hb_tick} sh scripts/doctor.sh --selftest-e2e </dev/null >"$2" 2>"$3" ) || :
    }
    _hb_probe() {  # <cell> <tree>: doctor's stderr through a FIFO in a scratch directory outside the tree; sets _hb_pok, _hb_eof, _hb_perr
      _hb_pok=0; _hb_eof=0; _hb_perr=''
      _hb_pd=$(mktemp -d 2>/dev/null) || _hb_pd=''
      if [ -z "$_hb_pd" ]; then _hb_red "$1 FAIL: mktemp -d made no scratch directory, so the probe ran nothing"; return 0; fi
      _hb_pf="$_hb_pd/f"
      mkfifo "$_hb_pf" 2>/dev/null || :
      if [ ! -p "$_hb_pf" ]; then _hb_red "$1 FAIL: mkfifo made no FIFO, so the probe ran nothing"; rm -rf "$_hb_pd"; return 0; fi
      { cat < "$_hb_pf"; echo 'done' >&3; } 3>"$_hb_pd/eof" >"$_hb_pd/err" </dev/null 2>/dev/null &
      _hb_doc "$2" "$_hb_pd/out" "$_hb_pf"
      sleep 3
      if [ -s "$_hb_pd/eof" ]; then _hb_eof=1; fi
      _hb_perr=$(cat "$_hb_pd/err" 2>/dev/null) || _hb_perr=''
      [ "$_hb_eof" = 1 ] || { : <>"$_hb_pf"; } 2>/dev/null || :
      rm -rf "$_hb_pd"
      _hb_pok=1
    }
    _hb_h1() {  # <tree>: a row that runs longer than one tick is named on a heartbeat line
      _hb_bad=0; _hb_why=''; _hb_force=1; _hb_tick=1
      _hb_doc "$1" "$1/out.f" "$1/err.f"
      grep -qF 'still running row 2/2 slow-row' "$1/err.f" 2>/dev/null || _hb_red "DOCPG-H1 FAIL: stderr holds no 'still running row 2/2 slow-row' line"
    }
    _hb_h2() {  # <tree>: the ticker is stopped at the battery's end, so doctor's stderr closes promptly
      _hb_bad=0; _hb_why=''; _hb_force=1; _hb_tick=20
      _hb_probe DOCPG-H2 "$1"
      [ "$_hb_pok" = 1 ] || return 0
      printf '%s\n' "$_hb_perr" | grep -qE '^doctor \[1/[0-9]+\] done in ' || _hb_red "DOCPG-H2 FAIL: stderr holds no step 1 'done in' line (the run did not reach the battery)"
      _hb_late=$(printf '%s\n' "$_hb_perr" | awk '/^doctor \[1\/[0-9]+\] done in /{s=1; next} s && /still running/{c++} END{print c+0}')
      [ "$_hb_late" = 0 ] || _hb_red "DOCPG-H2 FAIL: (b) a 'still running' line came after step 1's 'done in' line"
      [ "$_hb_eof" = 1 ] || _hb_red "DOCPG-H2 FAIL: (c) doctor's stderr had no end of file 3 s after doctor returned (a ticker still holds it)"
    }
    _hb_h3() {  # <tree>: rows shorter than one tick print no heartbeat
      _hb_bad=0; _hb_why=''; _hb_force=1; _hb_tick=3
      _hb_doc "$1" "$1/out.f" "$1/err.f"
      grep -qF 'row 5/5 s5 PASS' "$1/err.f" 2>/dev/null || _hb_red "DOCPG-H3 FAIL: the five rows were not relayed (the run did not reach the battery)"
      if grep -qF 'still running' "$1/err.f" 2>/dev/null; then _hb_red "DOCPG-H3 FAIL: a heartbeat line printed for rows shorter than one tick"; fi
    }
    _hb_h4() {  # <tree after _hb_h1>: stdout is byte-identical with and without the heartbeat
      _hb_bad=0; _hb_why=''; _hb_force=''; _hb_tick=1
      _hb_doc "$1" "$1/out.u" "$1/err.u"
      [ -s "$1/out.f" ] || _hb_red "DOCPG-H4 FAIL: the forced run printed no stdout (the cell proves nothing)"
      cmp -s "$1/out.f" "$1/out.u" || _hb_red "DOCPG-H4 FAIL: stdout differs with and without the heartbeat"
    }
    _hb_h5() {  # <tree>: fd 9 is closed while the battery runs, so a row's orphan does not hold doctor's stderr open
      _hb_bad=0; _hb_why=''; _hb_force=1; _hb_tick=20
      _hb_probe DOCPG-H5 "$1"
      [ "$_hb_pok" = 1 ] || return 0
      printf '%s\n' "$_hb_perr" | grep -qE '^doctor \[1/[0-9]+\] done in ' || _hb_red "DOCPG-H5 FAIL: stderr holds no step 1 'done in' line (the run did not reach the battery)"
      [ "$_hb_eof" = 1 ] || _hb_red "DOCPG-H5 FAIL: doctor's stderr had no end of file 3 s after doctor returned (a battery row's orphan holds a copy)"
    }
    _hb_a1() {  # <tree>: the adopter announce line carries the background advice, the mktemp form printed literally, and none of the old forms
      _hb_bad=0; _hb_why=''; _hb_force=1; _hb_tick=''
      _hb_doc "$1" "$1/out.f" "$1/err.f"
      _hb_al=$(grep -F 'on an adopter tree' "$1/err.f" 2>/dev/null | head -1) || _hb_al=''
      [ -n "$_hb_al" ] || _hb_red "DOCPG-A1 FAIL: no adopter announce line on stderr"
      # shellcheck disable=SC2016  # the printed mktemp form holds a literal dollar
      for _hb_nd in 'in seconds when the network answers' "with the harness's own background mode, which keeps the output" '(the progress lines are on stderr)' 'a person in a terminal' 'made by mktemp outside the repository' 'mktemp "${TMPDIR:-/tmp}/doctor.XXXXXX"' 'still owed'; do
        printf '%s\n' "$_hb_al" | grep -qF -e "$_hb_nd" || _hb_red "DOCPG-A1 FAIL: the announce line lacks: $_hb_nd"
      done
      for _hb_nd in 'in under a minute' 'for example under'; do
        ! printf '%s\n' "$_hb_al" | grep -qF -e "$_hb_nd" || _hb_red "DOCPG-A1 FAIL: the announce line still holds: $_hb_nd"
      done
    }
    _hb_once() {  # <mutant> <BRE>: this script holds exactly one line the mutant's address matches, else a FAIL and rc 1
      _hb_c=$(grep -c -e "$2" "$0") || _hb_c=0
      [ "$_hb_c" = 1 ] && return 0
      _pq_fail "mutant $1: its address matches $_hb_c line(s) of doctor.sh, want 1"; return 1
    }
    _hb_apply() {  # <mutant> <sed expr> <lines it removes>: the tree in _hb_d gets a mutated doctor.sh; rc 1 (and a FAIL) when it changed nothing or the line count is off
      sed "$2" "$0" > "$_hb_d/scripts/doctor.sh"
      if cmp -s "$0" "$_hb_d/scripts/doctor.sh"; then _pq_fail "mutant $1 did not apply: the sed expression matched nothing"; return 1; fi
      _hb_n0=$(wc -l < "$0"); _hb_n1=$(wc -l < "$_hb_d/scripts/doctor.sh")
      [ "$((_hb_n0 - _hb_n1))" -eq "$3" ] && return 0
      _pq_fail "mutant $1 changed the line count by $((_hb_n0 - _hb_n1)), want $3: its address reaches more than its target"; return 1
    }
    _hb_kill() {  # <mutant> <FAIL text>: the cell that just ran on the mutated tree must have reddened with that text
      case $_hb_why in
        *"$2"*) ;;
        *) _pq_fail "mutant $1 survived: the cell did not red with '$2' (got: ${_hb_why:-nothing})" ;;
      esac
    }
    _hb_r1='check control fast-row true
check control slow-row sleep 3'
    _hb_r2='check control fast-row true
check control slow-row sleep 2'
    _hb_r3='check control s1 sleep 1
check control s2 sleep 1
check control s3 sleep 1
check control s4 sleep 1
check control s5 sleep 1'
    _hb_r5='check control fast-row true
check control orphan-row sh -c "sleep 20 >/dev/null 2>&1 &"'

    # the cells, on the unmutated script
    _hb_tree h1 "$_hb_r1"; _hb_h1 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _hb_h4 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _hb_tree h2 "$_hb_r2"; _hb_h2 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _hb_tree h3 "$_hb_r3"; _hb_h3 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _hb_tree h5 "$_hb_r5"; _hb_h5 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _hb_tree a1 'check control r1 true'; _hb_a1 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"

    # the mutants. MUT-PGTICK and MUT-PGTKKILL and MUT-PGTKGATE are range-addressed to the body they edit; MUT-PGTKSTATE uses its marker; MUT-FD9SCOPE a whole line
    _hb_tree mpt "$_hb_r1"
    # shellcheck disable=SC2016  # a sed script, literal on purpose
    if _hb_apply MUT-PGTICK '/^_pg_verify() {$/,/^}$/{/_pg_tick "/d;}' 1; then _hb_h1 "$_hb_d"; _hb_kill MUT-PGTICK 'DOCPG-H1 FAIL'; fi
    _hb_tree mps "$_hb_r1"
    # shellcheck disable=SC2016  # a sed script, literal on purpose
    if _hb_once MUT-PGTKSTATE '# MUT-PGTKSTATE$' && _hb_apply MUT-PGTKSTATE '/# MUT-PGTKSTATE$/s/^.*$/    :/' 0; then _hb_h1 "$_hb_d"; _hb_kill MUT-PGTKSTATE 'DOCPG-H1 FAIL'; fi
    _hb_tree mpk "$_hb_r2"
    # shellcheck disable=SC2016  # a sed script, literal on purpose
    if _hb_apply MUT-PGTKKILL '/^_pg_verify() {$/,/^}$/{/^ *\[ -z "\$_pv_tkp" ] || kill /d;}' 1; then _hb_h2 "$_hb_d"; _hb_kill MUT-PGTKKILL 'DOCPG-H2 FAIL: (c)'; fi
    _hb_tree mpg "$_hb_r3"
    # shellcheck disable=SC2016  # a sed script, literal on purpose
    if _hb_apply MUT-PGTKGATE '/^_pg_tick() {$/,/^}$/{/-ge "\$PG_TICK" ] || continue$/d;}' 1; then _hb_h3 "$_hb_d"; _hb_kill MUT-PGTKGATE 'DOCPG-H3 FAIL: a heartbeat'; fi
    _hb_tree mfs "$_hb_r5"
    # shellcheck disable=SC2016  # a sed script, literal on purpose
    if _hb_once MUT-FD9SCOPE '^  _pg_verify \$_args$' && _hb_apply MUT-FD9SCOPE 's/^  _pg_verify \$_args$/  exec 9>\&2; _pg_verify $_args/' 0; then _hb_h5 "$_hb_d"; _hb_kill MUT-FD9SCOPE 'DOCPG-H5 FAIL'; fi

    # — the structural cells DOCPG-H6, DOCPG-H7, DOCPG-A2 and DOCNET-B4 and their twelve mutants. They read a doctor.sh as TEXT and run no doctor, so they
    #   are fast. Each cell takes the file to read and reds through _hb_red, so a mutant's run can be asked WHICH FAIL text it hit. Every count below is
    #   a WHOLE-LINE count (after leading blanks), or a function body found by its exact opening line, so this block's own patterns and sed texts,
    #   which sit inside longer lines, are never counted and never open a body. No line here holds the joined text of the TLS probe: _sx_probe is built
    #   at run time from two parts written on separate lines.
    _sx_c9='exec 9>&-'
    _sx_o9='exec 9>&2'
    _sx_pa='kit_gh_tls_pin'
    _sx_pb='; fi'
    _sx_probe="$_sx_pa$_sx_pb"
    _hb_d="$_hb_t/sx"; mkdir -p "$_hb_d/scripts" 2>/dev/null || :
    _sx_body() {  # <file> <exact opening line>: the lines after that line, up to the next line that is exactly "}"
      awk -v o="$2" '$0 == o { b = 1; next } b && $0 == "}" { exit } b { print }' "$1"
    }
    # shellcheck disable=SC2016  # awk programs, literal on purpose
    _sx_h6() {  # <file>: four opens and three closes of fd 9, each close where the design puts it, the probe pair around the probe line
      _hb_bad=0; _hb_why=''
      _sx_n=$(awk '{ s = $0; sub(/^[ \t]+/, "", s) } s == "exec 9>&2" { o++ } s == "exec 9>&-" { c++ } END { print o + 0, c + 0 }' "$1") || _sx_n=''
      [ "$_sx_n" = '4 3' ] || _hb_red "DOCPG-H6 FAIL: count"
      awk '{ s = $0; sub(/^[ \t]+/, "", s) }
        prev { if (s == "_pg_end") good = 1; prev = 0 }
        $0 == "exec 9>&-" { c++; prev = 1 }
        END { if (c == 1 && good) exit 0; exit 1 }' "$1" || _hb_red "DOCPG-H6 FAIL: step 4 close not directly before _pg_end"
      awk '{ s = $0; sub(/^[ \t]+/, "", s) }
        prev { if (s == "_pg_end") good = 1; prev = 0 }
        $0 == "if _fg_enabled; then" { a++; inr = (a == 1); next }
        inr && $0 == "fi" { inr = 0; next }
        inr && s == "exec 9>&-" { c++; prev = 1 }
        END { if (a == 1 && c == 1 && good) exit 0; exit 1 }' "$1" || _hb_red "DOCPG-H6 FAIL: step 7 close not directly before _pg_end"
      awk -v n="$_sx_probe" '{ S[NR] = $0; sub(/^[ \t]+/, "", S[NR]); if (index($0, n) > 0) { c++; p = NR } }
        END { if (c == 1 && p > 1 && S[p - 1] == "exec 9>&-" && S[p + 1] == "exec 9>&2") exit 0; exit 1 }' "$1" || _hb_red "DOCPG-H6 FAIL: probe pair"
    }
    # shellcheck disable=SC2016  # awk programs, literal on purpose
    _sx_h7() {  # <file>: the verify directory's traps, stop and ticker, read from _pg_verify's and _pg_tick's bodies
      _hb_bad=0; _hb_why=''
      _sx_body "$1" '_pg_verify() {' | awk -v q="'" '
        BEGIN { e = q " EXIT" }
        { s = $0; sub(/^[ \t]+/, "", s) }
        index(s, "trap " q) == 1 && substr(s, length(s) - length(e) + 1) == e { n++; k = index(s, "kill \"$_pv_tkp\""); r = index(s, "rm -rf \"$_pv_tk\"") }
        END { if (n == 1 && k > 0 && r > 0 && k < r) exit 0; exit 1 }' || _hb_red "DOCPG-H7 FAIL: trap"
      _sx_body "$1" '_pg_verify() {' | awk -v q="'" '
        BEGIN { e = q " EXIT" }
        { s = $0; sub(/^[ \t]+/, "", s) }
        index(s, "trap " q) == 1 && substr(s, length(s) - length(e) + 1) == e { next }
        index(s, "} | _pg_rows ") == 1 { a++; an = NR }
        index(s, "rm -rf \"$_pv_tk\"") > 0 { r++; rn = NR }
        index(s, "trap - ") == 1 { t++; tn = NR; tw = (s == "trap - EXIT HUP INT QUIT TERM") }
        END { if (a == 1 && r == 1 && rn > an && t == 1 && tw && tn > rn) exit 0; exit 1 }' || _hb_red "DOCPG-H7 FAIL: stop"
      _sx_body "$1" '_pg_verify() {' | awk -v q="'" '
        { s = $0; sub(/^[ \t]+/, "", s) }
        s == ("trap " q "exit 129" q " HUP") { h++; hn = NR }
        s == ("trap " q "exit 130" q " INT") { i++; jn = NR }
        s == ("trap " q "exit 131" q " QUIT") { u++; un = NR }
        s == ("trap " q "exit 143" q " TERM") { m++; mn = NR }
        index(s, "} | _pg_rows ") == 1 { a++; an = NR }
        END { if (a == 1 && h == 1 && i == 1 && u == 1 && m == 1 && hn < an && jn < an && un < an && mn < an) exit 0; exit 1 }' || _hb_red "DOCPG-H7 FAIL: signals"
      _sx_tb=$(_sx_body "$1" '_pg_tick() {') || _sx_tb=''
      if [ -z "$_sx_tb" ]; then _hb_red "DOCPG-H7 FAIL: ticker"
      elif printf '%s\n' "$_sx_tb" | grep -qE '(^|[[:space:];|&(])rm([[:space:]]|$)'; then _hb_red "DOCPG-H7 FAIL: ticker"
      fi
    }
    _sx_a2c() {  # <site> <text> <want>: that text sits on exactly <want> of the announce lines in _sx_an
      _sx_got=$(printf '%s\n' "$_sx_an" | grep -cF -e "$2") || _sx_got=0
      [ "$_sx_got" = "$3" ] || _hb_red "DOCPG-A2 FAIL: site $1: \"$2\" on $_sx_got announce line(s), want $3"
    }
    _sx_a2() {  # <file>: the two doctor.sh advice sites, counted on the announce lines only; sets _hb_pass on a clean read
      _hb_bad=0; _hb_why=''; _hb_pass=''
      _sx_an=$(grep '^    echo "doctor: ' "$1" 2>/dev/null) || _sx_an=''
      _sx_a2c 1 'about 100 s in all if none answers' 1
      _sx_a2c 1 'of bounded tracker reads' 0
      _sx_a2c 2 'Use --quick for the advisory lines in seconds when the network answers.' 2
      _sx_a2c 2 'made by mktemp outside the repository' 2
      _sx_a2c 2 'so the full run is still owed' 2
      _sx_a2c 2 'in under a minute' 0
      [ "$_hb_bad" != 0 ] || _hb_pass='DOCPG-A2 PASS (sites 1 and 2)'
    }
    # shellcheck disable=SC2016  # awk programs, literal on purpose
    _sx_b4() {  # <file>: the _fg_lsr capture lines number two, and each names the out mode
      _hb_bad=0; _hb_why=''
      _sx_n=$(awk '{ s = $0; sub(/^[ \t]+/, "", s) } index(s, "_fl_rc=0; _dr_bounded ") == 1 { c++ } END { print c + 0 }' "$1") || _sx_n=''
      [ "$_sx_n" = 2 ] || _hb_red "DOCNET-B4 FAIL: _fg_lsr call line count $_sx_n, want 2"
      _sx_n=$(awk '{ s = $0; sub(/^[ \t]+/, "", s) }
        index(s, "_fl_rc=0; _dr_bounded ") == 1 && index(s, "_fl_rc=0; _dr_bounded \"$DR_T_NET\" \"merge relationship: git ls-remote to origin\" out ") != 1 { c++ }
        END { print c + 0 }' "$1") || _sx_n=''
      [ "$_sx_n" = 0 ] || _hb_red "DOCNET-B4 FAIL: _fg_lsr call is not in out mode"
    }
    _sx_mut() {  # <mutant> <cell function> <FAIL text> <sed expr> <lines it removes>: the copy in _hb_d is mutated, the cell reads it, and must red with that text
      if _hb_apply "$1" "$4" "$5"; then "$2" "$_hb_d/scripts/doctor.sh"; _hb_kill "$1" "$3"; fi
    }

    # the cells, on the unmutated script
    _sx_h6 "$0"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _sx_h7 "$0"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _sx_a2 "$0"; { [ "$_hb_bad" = 0 ] && [ "$_hb_pass" = 'DOCPG-A2 PASS (sites 1 and 2)' ]; } || _pq_fail "DOCPG-A2: no PASS line (${_hb_why:-no FAIL text either})"
    _sx_b4 "$0"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"

    # the mutants. Every sed is addressed to one whole line, one function body or one marker, and every one keeps the cmp -s guard (in _hb_apply)
    # and a line-count check. MUT-FD9CLOSE4 deletes step 4's top-level close; the three FD9 moves keep the counts and change one place.
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-FD9CLOSE4 _sx_h6 'DOCPG-H6 FAIL: count' '/^exec 9>&-$/d' 1
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-FD9MOVE4 _sx_h6 'DOCPG-H6 FAIL: step 4 close not directly before _pg_end' '/^exec 9>&-$/{
N
/\n_pg_end$/{
s/^exec 9>&-\n//
a\
'"$_sx_c9"'
}
}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-FD9CLOSE7 _sx_h6 'DOCPG-H6 FAIL: step 7 close not directly before _pg_end' '/^if _fg_enabled; then$/,/^fi$/{
/^ *exec 9>&-$/d
/^ *_pg_end$/a\
\  '"$_sx_c9"'
}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-FD9PROBE _sx_h6 'DOCPG-H6 FAIL: probe pair' '/^_fg_identity() {$/,/^}$/{
/^ *exec 9>&-$/{
N
N
/'"$_sx_probe"'/{
s/\n *exec 9>&2$//
i\
\  '"$_sx_o9"'
}
}
}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-VDTRAP _sx_h7 'DOCPG-H7 FAIL: trap' '/^_pg_verify() {$/,/^}$/{s#; \[ -z "\$_pv_tk" ] || rm -rf "\$_pv_tk" 2>/dev/null || :##;}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-VDTICK _sx_h7 'DOCPG-H7 FAIL: ticker' '/^_pg_tick() {$/,/^}$/{/kill -0 /s# || exit 0# || { rm -rf "$_pt_d" 2>/dev/null || :; exit 0; }#;}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-VDRESET _sx_h7 'DOCPG-H7 FAIL: stop' '/^_pg_verify() {$/,/^}$/{
/^ *trap - EXIT HUP INT QUIT TERM$/d
/^ *} | _pg_rows /a\
\  trap - EXIT HUP INT QUIT TERM
}' 0
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    _sx_mut MUT-VDRESET2 _sx_h7 'DOCPG-H7 FAIL: stop' '/^_pg_verify() {$/,/^}$/{
/^ *} | _pg_rows /a\
\  trap - EXIT INT TERM
}' -1
    _sx_mut MUT-VDHUP _sx_h7 'DOCPG-H7 FAIL: signals' "/^_pg_verify() {\$/,/^}\$/{/^ *trap 'exit 129' HUP\$/d;}" 1
    if _hb_once MUT-LSROUT '# MUT-RELOUT$'; then
      _sx_mut MUT-LSROUT _sx_b4 'DOCNET-B4 FAIL: _fg_lsr call is not in out mode' '/# MUT-RELOUT$/s/ out env / split env /' 0
    fi
    # the two announce-line mutants: addressed on the announce lines, each of which holds its phrase once
    _hb_tree mpa 'check control r1 true'
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-PGADV '^    echo "doctor: .*on an adopter tree' && _hb_apply MUT-PGADV '/^    echo "doctor: .*on an adopter tree/s/in seconds when the network answers\./in under a minute./' 0; then
      _hb_a1 "$_hb_d"; _hb_kill MUT-PGADV 'DOCPG-A1 FAIL'
      _sx_a2 "$_hb_d/scripts/doctor.sh"; _hb_kill MUT-PGADV 'DOCPG-A2 FAIL: site 2'
    fi
    _hb_d="$_hb_t/sx"
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-ADVQ '^    echo "doctor: --quick: '; then
      _sx_mut MUT-ADVQ _sx_a2 'DOCPG-A2 FAIL: site 1' '/^    echo "doctor: --quick: /s/estimate under 1 min when the network answers (every other[^)]*)/estimate under 1 min (plus up to about 20 s of bounded tracker reads)/' 0
    fi

    # — SWAS-1100 Task 6c: the network cells DOCNET-B1, DOCNET-B2, DOCNET-B2b, DOCNET-B3 and DOCNET-S1, and their eleven mutants. B1 to B3 run a seam tree
    #   against stand-ins that sleep 20 s and assert the run ended in under 15 s (B1, B2 and B3 at a 1 s bound, B2b at 3 s, so the three reads that must answer
    #   inside its bound have room); S1 is a real run of a committed checkout. Every time figure here is [E], not measured. Each cell reds through _hb_red,
    #   so a mutant's run can be asked WHICH FAIL text it hit. Every mutant is addressed on its own marker line, on one whole line, or in one function body,
    #   and keeps the cmp -s guard (in _hb_apply and _nx_two); a mutant with two edits proves each edit by its own cmp -s.
    _nx_sd="$_hb_t/s1x"
    _nx_g() {  # <git args>: git in a clean environment, silent (the _dh_g form)
      env -i PATH="$PATH" HOME="$_hb_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=k -c user.email=k@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main "$@" >/dev/null 2>&1 || :
    }
    _nx_run() {  # <tree> <stdout file> <stderr file> [VAR=value ...]: one seam run of that tree's doctor with the battery and claims stubbed out; sets _nx_el, the whole seconds it took
      _nx_tr=$1; _nx_out=$2; _nx_err=$3; shift 3
      _nx_t0=$(date +%s)
      ( cd "$_nx_tr" && env -i PATH="$PATH" HOME="$_nx_tr" GIT_CEILING_DIRECTORIES="$_nx_tr" DOCTOR_VERIFY_CMD=true DOCTOR_CLAIMS_CMD=true "$@" sh scripts/doctor.sh --selftest-e2e </dev/null >"$_nx_out" 2>"$_nx_err" ) || :
      _nx_t1=$(date +%s); _nx_el=$((_nx_t1 - _nx_t0))
    }
    _nx_slow() {  # <path>: a stand-in that sleeps 20 s; exec, so the bound's kill takes the sleep itself and no orphan is left
      printf '#!/bin/sh\nexec sleep 20\n' > "$1"; chmod 755 "$1"
    }
    _nx_prot_stub() {  # <path>: a gh stand-in that answers the identity, permission and default-branch reads and sleeps 20 s on the protection read
      cat > "$1" <<'_NX_STUB_EOF'
#!/bin/sh
case "$*" in
  "api user --jq .login,.type") printf 'o-agent\nUser\n' ;;
  "api repos/o/r --jq .permissions") echo '{"admin":false,"maintain":false,"push":true,"triage":true,"pull":true}' ;;
  "api repos/o/r --jq .default_branch") echo main ;;
  "api repos/o/r/branches/main/protection") exec sleep 20 ;;
  *) exit 1 ;;
esac
_NX_STUB_EOF
      chmod 755 "$1"
    }
    _nx_tb1() {  # <name>: a seam tree holding the sleeping stand-in (cells B1 and B2)
      _hb_tree "$1" 'check control r1 true'; _nx_slow "$_hb_d/slow.sh"
    }
    _nx_tb2b() {  # <name>: a seam tree holding the protection stand-in (cell B2b)
      _hb_tree "$1" 'check control r1 true'; _nx_prot_stub "$_hb_d/prot.sh"
    }
    _nx_tb3() {  # <name>: a seam tree holding the origin stand-in, which logs one line per call and then sleeps 20 s (cell B3)
      _hb_tree "$1" 'check control r1 true'
      printf '#!/bin/sh\necho call >> "%s"\nexec sleep 20\n' "$_hb_d/lsr.log" > "$_hb_d/lsr.sh"; chmod 755 "$_hb_d/lsr.sh"
    }
    _nx_ts1() {  # <name>: the S1 fixture, a clean committed checkout of two fake rows and a fake kit-current that sleeps 3 s, origin on a closed port; the origin stand-in and its marker sit outside the tree
      _hb_tree "$1" "$_hb_r1"
      printf 'sleep 3\nprintf "kit-current: CURRENT\\n"\n' > "$_hb_d/conformance/kit-current.sh"
      _nx_g -C "$_hb_d" init -q .; _nx_g -C "$_hb_d" add -A; _nx_g -C "$_hb_d" commit -q -m base
      _nx_g -C "$_hb_d" remote add origin https://127.0.0.1:1/o/r.git
      mkdir -p "$_nx_sd" 2>/dev/null || :
      printf '#!/bin/sh\n: > "%s"\nprintf "ref: refs/heads/main\\tHEAD\\n"\n' "$_nx_sd/marker" > "$_nx_sd/lsr.sh"; chmod 755 "$_nx_sd/lsr.sh"
    }
    _nx_fast() {  # <cell>: the run that just ended took under 15 s, 5 s short of the 20 s stand-in
      [ "$_nx_el" -lt 15 ] || _hb_red "$1 FAIL: the run took $_nx_el s, want under 15 s (the 20 s stand-in was not stopped)"
    }
    _nx_b1() {  # <tree>: a kit-current read that hangs is stopped at its bound and named; the row reads N/A, never OK
      _hb_bad=0; _hb_why=''
      _nx_run "$1" "$1/out.b1" "$1/err.b1" DOCTOR_NET_T=1 DOCTOR_KITCURRENT_CMD="$1/slow.sh"
      _nx_fast DOCNET-B1
      grep -qE '^  kit-update +N/A +\[.*did not answer in 1 s' "$1/out.b1" 2>/dev/null || _hb_red "DOCNET-B1 FAIL: the kit-update row does not read N/A with 'did not answer in 1 s'"
      grep -qF 'kit-update: git ls-remote --tags' "$1/err.b1" 2>/dev/null || _hb_red "DOCNET-B1 FAIL: stderr does not name 'kit-update: git ls-remote --tags'"
    }
    _nx_b2() {  # <tree>: a gh read that hangs is stopped and named on the run's own stderr; the forge line reads its unauth state
      _hb_bad=0; _hb_why=''
      _nx_run "$1" "$1/out.b2" "$1/err.b2" DOCTOR_NET_T=1 DOCTOR_FORGE_CMD="$1/slow.sh" DOCTOR_FORGE_ORIGIN=https://github.com/o/r.git
      _nx_fast DOCNET-B2
      grep -qF 'forge: gh api user' "$1/err.b2" 2>/dev/null || _hb_red "DOCNET-B2 FAIL: stderr does not name 'forge: gh api user'"
      grep -qF 'forge identity: not readable — could not read the login' "$1/out.b2" 2>/dev/null || _hb_red "DOCNET-B2 FAIL: the forge line does not read its unauth state"
    }
    _nx_b2b() {  # <tree>: a protection read that hangs reads not readable, never enforced
      _hb_bad=0; _hb_why=''
      _nx_run "$1" "$1/out.b2b" "$1/err.b2b" DOCTOR_NET_T=3 DOCTOR_FORGE_ORIGIN=https://github.com/o/r.git DOCTOR_FORGE_CMD="$1/prot.sh"
      _nx_fast DOCNET-B2b
      grep -qxF 'branch protection: not readable — the read failed (not the plan-upgrade answer and not a missing rule)' "$1/out.b2b" 2>/dev/null || _hb_red "DOCNET-B2b FAIL: stdout lacks the protection line 'not readable — the read failed'"
      if grep -q '^branch protection: enforced' "$1/out.b2b" 2>/dev/null; then _hb_red "DOCNET-B2b FAIL: stdout holds a 'branch protection: enforced' line for a read that did not answer"; fi
    }
    _nx_b3() {  # <tree>: an origin ls-remote that hangs is stopped and named, the second read is skipped, and the line reads the timeout reason
      _hb_bad=0; _hb_why=''
      rm -f "$1/lsr.log"
      _nx_run "$1" "$1/out.b3" "$1/err.b3" DOCTOR_NET_T=1 DOCTOR_FORGE_CMD=false DOCTOR_FORGE_ORIGIN=https://example.invalid/o/r.git DOCTOR_FORGE_LSR_CMD="$1/lsr.sh"
      _nx_fast DOCNET-B3
      grep -qxF "merge relationship: unknown - origin did not answer in 1 s (git ls-remote), so doctor stopped the read. The verbs read it themselves, and read team when they can't" "$1/out.b3" 2>/dev/null || _hb_red "DOCNET-B3 FAIL: stdout lacks the timeout reason line of the merge relationship"
      grep -qF 'merge relationship: git ls-remote to origin' "$1/err.b3" 2>/dev/null || _hb_red "DOCNET-B3 FAIL: stderr does not name 'merge relationship: git ls-remote to origin'"
      _nx_n=0; [ ! -f "$1/lsr.log" ] || _nx_n=$(wc -l < "$1/lsr.log" | tr -d ' ')
      [ "$_nx_n" = 1 ] || _hb_red "DOCNET-B3 FAIL: the origin stand-in was called $_nx_n time(s), want 1 (no second read, no fall-back to main)"
      grep -qxF 'SELFTEST forge warn counted: 0' "$1/out.b3" 2>/dev/null || _hb_red "DOCNET-B3 FAIL: stdout lacks 'SELFTEST forge warn counted: 0'"
    }
    _nx_s1() {  # <tree>: a REAL run of the committed checkout honours none of the new seams; stdout, stderr and the marker live outside the tree
      _hb_bad=0; _hb_why=''
      rm -f "$_nx_sd/marker" "$_nx_sd/out" "$_nx_sd/err"
      ( cd "$1" && env -i PATH="$PATH" HOME="$_hb_t" GIT_CONFIG_NOSYSTEM=1 DOCTOR_NET_T=1 DOCTOR_PG_TICK=1 DOCTOR_PG_FORCE=1 DOCTOR_FORGE_LSR_CMD="$_nx_sd/lsr.sh" sh scripts/doctor.sh </dev/null >"$_nx_sd/out" 2>"$_nx_sd/err" ) || :
      grep -qE '^  kit-update +OK +\[CURRENT\]' "$_nx_sd/out" 2>/dev/null || _hb_red "DOCNET-S1 FAIL: the kit-update row does not read OK with the stand-in's note (a 1 s bound would have read UNVERIFIED)"
      if grep -qF 'still running' "$_nx_sd/err" 2>/dev/null; then _hb_red "DOCNET-S1 FAIL: stderr holds a 'still running' line (a 1 s tick would have printed one)"; fi
      [ ! -e "$_nx_sd/marker" ] || _hb_red "DOCNET-S1 FAIL: the origin stand-in ran in a real run (its marker file exists)"
      grep -qF "merge relationship: unknown - could not read origin's default branch" "$_nx_sd/out" 2>/dev/null || _hb_red "DOCNET-S1 FAIL: the relationship line is not the net arm, so the real read was not reached"
    }
    _nx_two() {  # <mutant> <sed edit 1> <sed edit 2> <lines both remove>: the copy in _hb_d gets both edits; each must change the text on its own, and the line count must be as stated
      sed "$2" "$0" > "$_hb_d/m1.sh"
      if cmp -s "$0" "$_hb_d/m1.sh"; then _pq_fail "mutant $1 did not apply: its first edit matched nothing"; rm -f "$_hb_d/m1.sh"; return 1; fi
      sed "$3" "$_hb_d/m1.sh" > "$_hb_d/scripts/doctor.sh"
      if cmp -s "$_hb_d/m1.sh" "$_hb_d/scripts/doctor.sh"; then _pq_fail "mutant $1 did not apply: its second edit matched nothing"; rm -f "$_hb_d/m1.sh"; return 1; fi
      rm -f "$_hb_d/m1.sh"
      _hb_n0=$(wc -l < "$0"); _hb_n1=$(wc -l < "$_hb_d/scripts/doctor.sh")
      [ "$((_hb_n0 - _hb_n1))" -eq "$4" ] && return 0
      _pq_fail "mutant $1 changed the line count by $((_hb_n0 - _hb_n1)), want $4: an address reaches more than its target"; return 1
    }

    # the cells, on the unmutated script
    _nx_tb1 b1; _nx_b1 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _nx_tb1 b2; _nx_b2 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _nx_tb2b b2b; _nx_b2b "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _nx_tb3 b3; _nx_b3 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"
    _nx_ts1 s1; _nx_s1 "$_hb_d"; [ "$_hb_bad" = 0 ] || _pq_fail "$_hb_why"

    # the mutants of B1 to B3. Each sed is addressed on its marker line or in one function body; every one asserts the FAIL text of its cell.
    _nx_tb1 mnk
    if _hb_once MUT-NETKILL '# MUT-NETKILL$' && _hb_apply MUT-NETKILL '/# MUT-NETKILL$/d' 1; then _nx_b1 "$_hb_d"; _hb_kill MUT-NETKILL 'DOCNET-B1 FAIL: the run took'; fi
    _nx_tb1 mkc
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-KCBOUND '# MUT-KCBOUND$' && _hb_apply MUT-KCBOUND '/# MUT-KCBOUND$/s/_dr_bounded .* merged //' 0; then _nx_b1 "$_hb_d"; _hb_kill MUT-KCBOUND 'DOCNET-B1 FAIL: the run took'; fi
    _nx_tb1 mnn
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-NETNAME '# MUT-NETFD9$' && _hb_apply MUT-NETNAME '/# MUT-NETFD9$/s/ "\$_dr_l" / "" /' 0; then _nx_b1 "$_hb_d"; _hb_kill MUT-NETNAME "DOCNET-B1 FAIL: stderr does not name"; fi
    _nx_tb1 mnf
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-NETFD9 '# MUT-NETFD9$' && _hb_apply MUT-NETFD9 '/# MUT-NETFD9$/s/>&9/>\&2/' 0; then _nx_b2 "$_hb_d"; _hb_kill MUT-NETFD9 "DOCNET-B2 FAIL: stderr does not name"; fi
    _nx_tb1 mgb
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-GHBOUND '# MUT-GHBOUND$' && _hb_apply MUT-GHBOUND '/# MUT-GHBOUND$/s/_dr_bounded "\$DR_T_NET" "\$_fgg_l" split //' 0; then _nx_b2 "$_hb_d"; _hb_kill MUT-GHBOUND 'DOCNET-B2 FAIL: the run took'; fi
    _nx_tb2b mgr
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_apply MUT-GHRC '/^_fg_gh() {$/,/^}$/s/return "\$_fgg_rc"/return 0/' 0; then _nx_b2b "$_hb_d"; _hb_kill MUT-GHRC "DOCNET-B2b FAIL: stdout holds"; fi
    _nx_tb3 mlb
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-LSRBOUND '# MUT-LSRBOUND$' && _hb_apply MUT-LSRBOUND '/# MUT-LSRBOUND$/s/_dr_bounded "\$DR_T_NET" "merge relationship: git ls-remote to origin" out //' 0; then _nx_b3 "$_hb_d"; _hb_kill MUT-LSRBOUND 'DOCNET-B3 FAIL: the run took'; fi
    _nx_tb3 mls
    if _hb_once MUT-LSRSKIP '# MUT-LSRSKIP$' && _hb_apply MUT-LSRSKIP '/# MUT-LSRSKIP$/d' 1; then _nx_b3 "$_hb_d"; _hb_kill MUT-LSRSKIP 'DOCNET-B3 FAIL: the origin stand-in was called'; fi

    # the mutants of S1: two edits each, the else-arm line deleted and the SEAMS test on the use removed, each edit proved by its own cmp -s
    _nx_ts1 msl
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-SEAMLSR '^  DOCTOR_FORGE_LSR_CMD=""$' && _nx_two MUT-SEAMLSR '/^  DOCTOR_FORGE_LSR_CMD=""$/d' '/^_fg_lsr() {/,/^}$/s/if \[ "\$SEAMS" -eq 1 ]/if [ -n "$DOCTOR_FORGE_LSR_CMD" ]/' 1; then _nx_s1 "$_hb_d"; _hb_kill MUT-SEAMLSR 'DOCNET-S1 FAIL: the origin stand-in ran'; fi
    _nx_ts1 msn
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-SEAMNET '^  DOCTOR_NET_T=""$' && _hb_once MUT-SEAMNET '# MUT-SEAMNET$' && _nx_two MUT-SEAMNET '/^  DOCTOR_NET_T=""$/d' '/# MUT-SEAMNET$/s/\[ "\$SEAMS" -eq 0 ] || //' 1; then _nx_s1 "$_hb_d"; _hb_kill MUT-SEAMNET 'DOCNET-S1 FAIL: the kit-update row'; fi
    _nx_ts1 mst
    # shellcheck disable=SC2016  # sed scripts, literal on purpose
    if _hb_once MUT-SEAMTICK '^  DOCTOR_PG_TICK=""$' && _hb_once MUT-SEAMTICK '# MUT-SEAMTICK$' && _nx_two MUT-SEAMTICK '/^  DOCTOR_PG_TICK=""$/d' '/# MUT-SEAMTICK$/s/\[ "\$SEAMS" -eq 0 ] || //' 1; then _nx_s1 "$_hb_d"; _hb_kill MUT-SEAMTICK "DOCNET-S1 FAIL: stderr holds a 'still running' line"; fi
    rm -rf "$_hb_t" 2>/dev/null || true
  fi

  # — DR2: --target (SWAS-1292 P4a-2, plan I6) ——————————————————————————————
  # Every run is a temp copy of this script beside kit-mode-lib.sh: the mode answer comes from the copy's own stub answer line (kit_mode_stub_lib), never from the environment.
  # The kit copy is a clean committed repo, so a git row that read the kit root instead of the team's clone would read clean/dirty the wrong way round.
  # Killed by name: the adopted refusal removed (DR2-3), the mode line dropped (DR2-4), conformance or claims run under --target (DR2-5), the git row left on the kit root (DR2-6),
  # a forge/gh call under --target (DR2-8), a flag combination accepted (DR2-9), a mode taken from the environment (DR2-10), a script the target carries run (DR2-11). For the conductor's hand mutation: the doctor cd used for a target read.
  _d2_t=$(mktemp -d "${TMPDIR:-/tmp}/doctor-dr2.XXXXXX" 2>/dev/null) || _d2_t=""
  if [ -z "$_d2_t" ]; then
    echo "doctor --selftest: FAIL (DR2: no scratch directory)"; sfail=1
  else
    _d2_sd=$(dirname "$0")
    _d2_red() { echo "doctor --selftest: FAIL ($1)"; sfail=1; }
    _d2_g() { env GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null HOME="$_d2_t" git -c user.name=dr2 -c user.email=dr2@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main "$@"; }
    _d2_kit() {  # <dir> <real|adopted|contributor-definite>: a committed copy of the scripts with the stub (or the real) library
      mkdir -p "$1/scripts"
      cp "$_d2_sd"/*.sh "$1/scripts/" 2>/dev/null || :
      case "$2" in
        real) : ;;
        *) ( . "$_d2_sd/kit-mode-lib.sh" && kit_mode_stub_lib "$_d2_sd/kit-mode-lib.sh" "$1/scripts/kit-mode-lib.sh" "$2" ) ;;
      esac
      _d2_g -C "$1" init -q .; _d2_g -C "$1" add -A; _d2_g -C "$1" commit -q -m kit
    }
    _d2_team() {  # <dir> <url|none> [kit]: a committed team clone, with a remote named origin unless the url is none
      mkdir -p "$1"; _d2_g -C "$1" init -q .
      printf 'x\n' > "$1/f.txt"
      if [ "${3:-}" = kit ]; then mkdir -p "$1/.claude/hooks"; : > "$1/.claude/hooks/guard-core.sh"; : > "$1/REQUIRED-CHECKS.md"; fi
      _d2_g -C "$1" add -A; _d2_g -C "$1" commit -q -m base
      if [ "$2" != none ]; then _d2_g -C "$1" remote add origin "$2"; fi
    }
    _d2_env=""
    _d2_rc=0
    _d2_run() {  # <kit copy> <args...>: stdout in $_d2_t/out, stderr in $_d2_t/err, status in _d2_rc; $_d2_env holds NAME=value words (no spaces)
      _d2_k=$1; shift
      _d2_rc=0
      # shellcheck disable=SC2086  # deliberate word-split of the env assignments
      ( cd "$_d2_k" && env -i PATH="$PATH" HOME="$_d2_t" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null $_d2_env sh scripts/doctor.sh --selftest-e2e "$@" </dev/null >"$_d2_t/out" 2>"$_d2_t/err" ) || _d2_rc=$?
    }
    _d2_c="$_d2_t/kc"; _d2_a="$_d2_t/ka"; _d2_r="$_d2_t/kr"
    _d2_url=https://example.invalid/t/r.git
    _d2_kit "$_d2_c" contributor-definite
    _d2_kit "$_d2_a" adopted
    _d2_kit "$_d2_r" real
    _d2_team "$_d2_t/team" "$_d2_url"
    _d2_team "$_d2_t/teamkit" https://example.invalid/t/k.git kit
    _d2_team "$_d2_t/teamd" "$_d2_url"
    _d2_team "$_d2_t/bare" none
    mkdir -p "$_d2_t/plain" "$_d2_t/team/sub"
    ln -s "$_d2_t/team/sub" "$_d2_t/lnk"
    _d2_mode="mode: contributor (remote origin $_d2_url)"

    # DR2-1: without --target nothing is added (the mode line, the not-run rows and the target usage line stay out of the report)
    _d2_env=""; _d2_run "$_d2_r" --quick
    if grep -q '^mode:' "$_d2_t/out"; then _d2_red "DR2-1: a run without --target printed a mode line"; fi
    if grep -q 'not run (contributor mode' "$_d2_t/out"; then _d2_red "DR2-1: a run without --target printed a not-run row"; fi
    grep -q '^POSTURE$' "$_d2_t/out" || _d2_red "DR2-1: the run without --target printed no POSTURE"

    # DR2-2: a path that is not a repository's own top level is refused with rc 2 and no report; a missing or doubled value is a usage error
    for _d2_p in team "$_d2_t/plain" "$_d2_t/team/sub" "$_d2_t/lnk"; do
      _d2_run "$_d2_c" --target "$_d2_p" --quick
      [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-2: --target with a path that is not a top level exited $_d2_rc, want 2"
      if grep -q '^POSTURE$' "$_d2_t/out"; then _d2_red "DR2-2: a refused target still printed a report"; fi
    done
    _d2_run "$_d2_c" --target
    [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-2: --target without a value exited $_d2_rc, want 2"
    _d2_run "$_d2_c" --target "$_d2_t/team" --target "$_d2_t/team"
    [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-2: --target given twice exited $_d2_rc, want 2"

    # DR2-3: an adopted answer for a target that is not the kit root: rc 2, P4a-1's two messages, and no path of the target anywhere
    _d2_run "$_d2_a" --target "$_d2_t/team" --quick
    [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-3: an adopted target exited $_d2_rc, want 2"
    grep -qxF 'detection says adopted, but this clone carries no kit: check the write remote (T6).' "$_d2_t/err" || _d2_red "DR2-3: the no-kit adopted message is missing"
    if cat "$_d2_t/out" "$_d2_t/err" | grep -qF "$_d2_t"; then _d2_red "DR2-3: the refusal names a path"; fi
    _d2_run "$_d2_a" --target "$_d2_t/teamkit" --quick
    [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-3: an adopted target that carries the kit exited $_d2_rc, want 2"
    grep -qxF "adopted target: run the target's own gates." "$_d2_t/err" || _d2_red "DR2-3: the adopted-with-kit message is missing"
    if cat "$_d2_t/out" "$_d2_t/err" | grep -qF "$_d2_t"; then _d2_red "DR2-3: the adopted-with-kit refusal names a path"; fi

    # DR2-4: contributor: the exact mode line, right under POSTURE's rule
    _d2_run "$_d2_c" --target "$_d2_t/team" --quick
    grep -A2 '^POSTURE$' "$_d2_t/out" | grep -qxF "$_d2_mode" || _d2_red "DR2-4: the mode line is missing or not under POSTURE"

    # DR2-5: conformance and claims read UNVERIFIED and the two seam commands never ran
    for _d2_s in v c; do printf '#!/bin/sh\n: > "%s/mark-%s"\nexit 0\n' "$_d2_t" "$_d2_s" > "$_d2_t/$_d2_s.sh"; chmod 755 "$_d2_t/$_d2_s.sh"; done
    _d2_env="DOCTOR_VERIFY_CMD=$_d2_t/v.sh DOCTOR_CLAIMS_CMD=$_d2_t/c.sh"
    _d2_run "$_d2_c" --target "$_d2_t/team"
    grep -qE '^  conformance +UNVERIFIED +not run \(contributor mode' "$_d2_t/out" || _d2_red "DR2-5: the conformance row does not read UNVERIFIED not run (contributor mode)"
    grep -qE '^  claims +UNVERIFIED +not run \(contributor mode' "$_d2_t/out" || _d2_red "DR2-5: the claims row does not read UNVERIFIED not run (contributor mode)"
    [ ! -e "$_d2_t/mark-v" ] || _d2_red "DR2-5: the conformance seam command ran under --target"
    [ ! -e "$_d2_t/mark-c" ] || _d2_red "DR2-5: the claims seam command ran under --target"
    if grep -qE '^  (conformance|claims) +PASS' "$_d2_t/out"; then _d2_red "DR2-5: a not-run row reads PASS"; fi
    _d2_env=""

    # DR2-6: the git row is the TEAM's clone's: a dirty target reads dirty with the kit copy clean, a clean target reads clean with the kit copy dirty
    printf 'y\n' > "$_d2_t/teamd/untracked.txt"
    _d2_run "$_d2_c" --target "$_d2_t/teamd" --quick
    grep -qE '^  git +WARN +\[.*dirty working tree' "$_d2_t/out" || _d2_red "DR2-6: a dirty target does not read a dirty working tree on the git row"
    grep -qF "tags: not run (contributor mode: the team's tags are theirs)" "$_d2_t/out" || _d2_red "DR2-6: the tag alignment is not marked not run"
    printf 'z\n' > "$_d2_c/dirty-kit.txt"
    _d2_run "$_d2_c" --target "$_d2_t/team" --quick
    grep -qE '^  git +OK +\[.*clean' "$_d2_t/out" || _d2_red "DR2-6: a clean target does not read clean on the git row while the kit copy is dirty"
    rm -f "$_d2_c/dirty-kit.txt"

    # DR2-7: union with no write remote: the mode line says none twice and the library's recovery line follows it
    _d2_run "$_d2_r" --target "$_d2_t/bare" --quick
    grep -qxF 'mode: union (remote none none)' "$_d2_t/out" || _d2_red "DR2-7: the union mode line is missing"
    [ "$(grep -A1 '^mode: union' "$_d2_t/out" | tail -n 1)" = 'kit_remote: no git remote is named here; add the team remote by name: git remote add origin <url>' ] || _d2_red "DR2-7: the recovery line does not follow the mode line"

    # DR2-8: no forge, ls-remote or tracker read: the forge stand-in is never called and every team-side row says not run
    printf '#!/bin/sh\n: >> "%s/forge-calls"\nexit 1\n' "$_d2_t" > "$_d2_t/f.sh"; chmod 755 "$_d2_t/f.sh"
    _d2_env="DOCTOR_FORGE_CMD=$_d2_t/f.sh DOCTOR_FORGE_ORIGIN=https://github.com/o/r.git"
    _d2_run "$_d2_c" --target "$_d2_t/team" --quick
    [ ! -s "$_d2_t/forge-calls" ] && [ ! -e "$_d2_t/forge-calls" ] || _d2_red "DR2-8: the forge command was called under --target"
    for _d2_l in 'forge identity' 'merge relationship' 'branch protection' 'tracker credential'; do
      grep -qxF "$_d2_l: not run (contributor mode)" "$_d2_t/out" || _d2_red "DR2-8: the $_d2_l line does not say not run"
    done
    _d2_env=""

    # DR2-9: the flags that ask for a graded or role verdict are refused with the reason, never a bare usage error
    for _d2_f in --require --full "--as agent" --boundary; do
      # shellcheck disable=SC2086  # "--as agent" is two words on purpose
      _d2_run "$_d2_c" --target "$_d2_t/team" $_d2_f
      [ "$_d2_rc" -eq 2 ] || _d2_red "DR2-9: --target with $_d2_f exited $_d2_rc, want 2"
      grep -qF 'conformance is not graded on a target repo' "$_d2_t/err" || _d2_red "DR2-9: --target with $_d2_f was refused without the reason"
    done

    # DR2-10: a variable named like a seam changes nothing: the mode, the remote and the URL still come from the library's own calls
    _d2_env="KIT_MODE_FN=false KIT_REMOTE_FN=false KIT_REMOTE_URL_FN=false"
    _d2_run "$_d2_c" --target "$_d2_t/team" --quick
    grep -A2 '^POSTURE$' "$_d2_t/out" | grep -qxF "$_d2_mode" || _d2_red "DR2-10: an environment variable named like a seam moved the mode line"
    _d2_env=""

    # DR2-11 (SWAS-1292 F5): nothing the team's clone carries is ever run. The target holds decoy marker-writing scripts/preflight.sh and scripts/kit-mode-lib.sh and a .kit-run/ directory
    # (committed, so the git row still reads clean); the plants gate and the mode gate are the KIT ROOT's own files, entered with the clone as cwd, so no marker may appear.
    _d2_team "$_d2_t/teamx" "$_d2_url"
    mkdir -p "$_d2_t/teamx/scripts" "$_d2_t/teamx/.kit-run"
    for _d2_x in scripts/preflight.sh scripts/kit-mode-lib.sh .kit-run/preflight.sh .kit-run/run.sh; do
      printf '#!/bin/sh\n: >> "%s/mark-dr11"\nexit 0\n' "$_d2_t" > "$_d2_t/teamx/$_d2_x"
    done
    _d2_g -C "$_d2_t/teamx" add -A; _d2_g -C "$_d2_t/teamx" commit -q -m decoys
    _d2_run "$_d2_c" --target "$_d2_t/teamx" --quick
    grep -A2 '^POSTURE$' "$_d2_t/out" | grep -qxF "$_d2_mode" || _d2_red "DR2-11: a target holding decoy scripts did not print the mode line (vacuous run)"
    grep -qE '^  git +OK +\[.*clean' "$_d2_t/out" || _d2_red "DR2-11: the decoy target's git row did not read clean (the plants gate did not run from the kit root's preflight)"
    [ ! -e "$_d2_t/mark-dr11" ] || _d2_red "DR2-11: a script the target carries ran under --target"
    rm -rf "$_d2_t" 2>/dev/null || true
  fi

  [ "$sfail" -eq 0 ] && { echo "doctor --selftest: OK"; exit 0; } || exit 1
fi

REQUIRE=0
FULL=0
QUICK=0
BOUNDARY=0
SEAMS=0
BOUNDARY_OFFLINE=0   # typed flag only (--boundary-offline, with --boundary); there is NO environment equivalent
[ -n "${CI:-}" ] && REQUIRE=1
REQUIRE_TYPED=0   # S25: only a typed --require is handed to the boundary leg; CI there is judged by doctor-boundary itself (CI AND no TTY)
AS_ROLE=""
AS_SET=0
TARGET_SET=0   # SWAS-1292 P4a-2: --target <abs>, at most once
TARGET_ARG=""
TGT_ON=0       # 1 only when --target names a contributor or union clone: the target's reads replace the kit root's (set by _tg_entry, never by the environment)
TGT=""
_doctor_usage() {
  echo "usage: sparkwright doctor [--require] [--full] [--quick] | --as agent | --boundary [--boundary-offline]" >&2
  echo "  --boundary  the agent-boundary static leg (settings only, writes nothing): one verdict from preflight's scope reader, guard-wired's grader and the opt-out declaration; refused with --full, --quick and --as" >&2
  echo "  --quick     skip the conformance battery and the claims registry (UNVERIFIED, never a pass); --quick is refused with --full and with --as agent" >&2
  echo "  --as agent  check ONLY the forge identity: exit 1 if this session's login holds admin or maintain (or cannot be read), 0 on push, 2 if unverifiable" >&2
  echo "  --target    <abs path> a team clone's top level (alone or with --quick): the git row reads that clone; conformance, claims, tags, forge, merge relationship and tracker read 'not run (contributor mode)'; refused with --require, --full, --as agent and --boundary" >&2
  exit 2
}
# A real parser (SWAS-124): an unknown argument is a usage error (rc 2), not silently ignored, because `--as agent` is a
# security check and a typo such as `--as=agnet` or `--agent` must never read as a clean run.
while [ "$#" -gt 0 ]; do
  case "$1" in
    --require) REQUIRE=1; REQUIRE_TYPED=1 ;;
    --full)    FULL=1    ;;
    --quick)   QUICK=1   ;;
    --boundary) BOUNDARY=1 ;;
    --boundary-offline) BOUNDARY_OFFLINE=1 ;;
    # --selftest-e2e: INTERNAL. Turns the DOCTOR_*_CMD injection seams live so `--selftest`'s battery can
    # feed pass/fail fixtures through the REAL body. Deliberately absent from any usage line: the flag IS
    # the authorization. Mirrors preflight.sh's --selftest-e2e / PREFLIGHT_GIT_VERSION_CMD gating.
    --selftest-e2e) SEAMS=1 ;;
    --as)
      [ "$#" -ge 2 ] || _doctor_usage
      AS_SET=1; AS_ROLE=$2; shift ;;
    --as=*) AS_SET=1; AS_ROLE=${1#--as=} ;;
    --target)
      [ "$#" -ge 2 ] || _doctor_usage
      [ "$TARGET_SET" -eq 0 ] || _doctor_usage
      TARGET_SET=1; TARGET_ARG=$2; shift ;;
    *) _doctor_usage ;;
  esac
  shift
done
# SWAS-1292 P4a-2 (O6): --target never grades conformance, so the flags that ask for a graded or role verdict are refused WITH THE REASON (rc 2), not as a bare usage error.
if [ "$TARGET_SET" -eq 1 ]; then
  if [ "$REQUIRE_TYPED" -eq 1 ] || [ "$FULL" -eq 1 ] || [ "$AS_SET" -eq 1 ] || [ "$BOUNDARY" -eq 1 ] || [ "$BOUNDARY_OFFLINE" -eq 1 ]; then
    echo "doctor: --target is refused with --require, --full, --as agent and --boundary: conformance is not graded on a target repo." >&2
    exit 2
  fi
fi
[ "$BOUNDARY_OFFLINE" -eq 0 ] || [ "$BOUNDARY" -eq 1 ] || _doctor_usage   # --boundary-offline means nothing without --boundary
if [ "$AS_SET" -eq 1 ]; then
  [ "$AS_ROLE" = agent ] || _doctor_usage
  # the identity check is the whole run: refuse flags that imply the full posture rather than ignore them silently
  [ "$FULL" -eq 0 ] || _doctor_usage
  # ...and --quick: --as agent is a single-check mode with its own 0/1/2 contract and runs no posture dimension to skip
  [ "$QUICK" -eq 0 ] || _doctor_usage
fi
# --quick skips the two slowest GATING steps; --full adds the slowest metric (non-vacuity). The two cannot be combined.
[ "$QUICK" -eq 0 ] || [ "$FULL" -eq 0 ] || _doctor_usage
# SWAS-355: `--boundary` is the agent-boundary static leg, its own script (scripts/doctor-boundary.sh); it runs INSTEAD of the posture report.
if [ "$BOUNDARY" -eq 1 ]; then
  { [ "$FULL" -eq 0 ] && [ "$QUICK" -eq 0 ] && [ "$AS_SET" -eq 0 ]; } || _doctor_usage
  _db_args=""
  [ "$REQUIRE_TYPED" -eq 0 ] || _db_args="--require"   # MUT-DOCREQ
  [ "$BOUNDARY_OFFLINE" -eq 0 ] || _db_args="$_db_args --boundary-offline"
  [ "$SEAMS" -eq 0 ] || _db_args="$_db_args --selftest-e2e"
  # shellcheck disable=SC2086  # deliberate word-split: at most two fixed flags
  exec sh scripts/doctor-boundary.sh $_db_args
fi

# ---- THE TARGET ENTRY (SWAS-1292, P4a-2, plan I6). Nothing in this block runs without --target, so a run without it is byte-identical to before.
# The kit root stays the cwd (the cd at the top is kept: kit-update, the live-guard lag, permissions, secrets and the lease are the kit root's, ruling O6); every read of the
# team's clone is `git -C "$TGT"`, or a subshell that enters it for the one checkout-git read. The mode comes from the library's own gate, once; no environment variable supplies it.
KIT_ROOT=$(pwd -P)
_tg_mode=""; _tg_remote=""; _tg_url=""; _tg_rec=""
_tg_say() { printf '%s' "$1" | LC_ALL=C tr -c '[:print:]' '?'; }   # printable ASCII only: a remote name, a URL and a recovery line are echoed to a terminal
_tg_entry() {
  _tg_lib="$KIT_ROOT/scripts/kit-mode-lib.sh"
  # shellcheck source=scripts/kit-mode-lib.sh
  if [ -r "$_tg_lib" ]; then . "$_tg_lib"; fi
  if ! command -v kit_target_ok >/dev/null 2>&1 || ! command -v kit_gate_mode >/dev/null 2>&1 || ! command -v kit_gate_remote >/dev/null 2>&1; then
    echo "doctor: scripts/kit-mode-lib.sh could not be loaded, so --target cannot be checked (rc 2)." >&2
    exit 2
  fi
  TGT=$(kit_target_ok "$TARGET_ARG") || exit 2
  # a refused or missing write remote reads union, and the library's recovery line is kept for the mode line
  _tg_rc=0; _tg_both=$(kit_gate_remote "$TGT" 2>&1) || _tg_rc=$?
  if [ "$_tg_rc" -eq 0 ]; then _tg_remote=$_tg_both; else _tg_remote=""; _tg_rec=$_tg_both; fi
  _tg_mode=$(kit_gate_mode "$TGT" "$_tg_remote")
  if [ "$_tg_mode" = adopted ] && [ "$TGT" != "$KIT_ROOT" ]; then
    # P4a-1's two messages, naming no path of the target
    if kit_target_has_kit "$TGT"; then
      echo "adopted target: run the target's own gates." >&2
    else
      echo "detection says adopted, but this clone carries no kit: check the write remote (T6)." >&2
    fi
    exit 2
  fi
  if [ -n "$_tg_remote" ] && command -v "${KIT_REMOTE_URL_FN-kit_remote_url}" >/dev/null 2>&1; then
    _tg_url=$("${KIT_REMOTE_URL_FN-kit_remote_url}" "$TGT" "$_tg_remote" 2>/dev/null) || _tg_url=""
  fi
  # adopted with the target equal to the kit root is today's report plus the mode line; only a contributor or union clone swaps the reads
  [ "$_tg_mode" = adopted ] || TGT_ON=1
  return 0
}
[ "$TARGET_SET" -eq 0 ] || _tg_entry
# _tg_mode_lines — the advisory mode line, and the library's recovery line right under it when the mode is union without a write remote
_tg_mode_lines() {
  printf 'mode: %s (remote %s %s)\n' "$_tg_mode" "$(_tg_say "${_tg_remote:-none}")" "$(_tg_say "${_tg_url:-none}")"
  if [ "$_tg_mode" = union ] && [ -n "$_tg_rec" ]; then printf '%s\n' "$(_tg_say "$_tg_rec")"; fi
  return 0
}
# Variable-indirected gating + metrics commands — override in tests/selftest to inject pass/fail without
# touching the real scripts. FLAG-NOT-ENV: the seams are honored ONLY when the internal --selftest-e2e
# flag authorized them (SEAMS=1). In a real adopter run (SEAMS=0) every seam is forced empty, so the
# ambient environment cannot redirect ANY dimension — `DOCTOR_KITCURRENT_CMD=true doctor` can no longer
# fake a clean kit-update OK without running kit-current.sh. A check the environment can redirect is not a
# check (the same rule preflight's PREFLIGHT_GIT_VERSION_CMD and `incept --date` honor). The [ -f ] guard
# downstream is applied only on the default path; an overridden command is invoked directly.
if [ "$SEAMS" -eq 1 ]; then
  DOCTOR_VERIFY_CMD="${DOCTOR_VERIFY_CMD:-}"
  DOCTOR_CLAIMS_CMD="${DOCTOR_CLAIMS_CMD:-}"
  DOCTOR_DORA_CMD="${DOCTOR_DORA_CMD:-}"
  DOCTOR_META_CONTROL_CMD="${DOCTOR_META_CONTROL_CMD:-}"
  DOCTOR_NONVACUITY_CMD="${DOCTOR_NONVACUITY_CMD:-}"
  DOCTOR_KITCURRENT_CMD="${DOCTOR_KITCURRENT_CMD:-}"
  # permission-local-accretion FILE-PATH seams (honored ONLY under --selftest-e2e): the selftest points
  # the reader at hermetic mktemp fixtures. The LOCAL/USER paths default to EMPTY (→ absent → N/A) under
  # the seam flag on purpose — a --selftest-e2e child must NEVER read the owner's real per-machine files
  # (privacy, design §5); only an explicit fixture override makes them readable. The real surfaces are
  # read solely on the SEAMS=0 adopter path below.
  DOCTOR_ACCRETION_LOCAL="${DOCTOR_ACCRETION_LOCAL:-}"
  DOCTOR_ACCRETION_USER="${DOCTOR_ACCRETION_USER:-}"
  DOCTOR_ACCRETION_TSV="${DOCTOR_ACCRETION_TSV:-conformance/sanctioned-commands.tsv}"
  DOCTOR_ACCRETION_JQ="${DOCTOR_ACCRETION_JQ:-jq}"
  # tracker-credential line seams (honored ONLY under --selftest-e2e): the conf path defaults to EMPTY (no line)
  # and the store binary to none, so a --selftest-e2e child never reads the real conf or the real Keychain.
  DOCTOR_TRACKER_CONF="${DOCTOR_TRACKER_CONF:-}"
  DOCTOR_SECURITY_BIN="${DOCTOR_SECURITY_BIN:-/nonexistent/security}"
  # SWAS-117 D5: a stand-in for `sh scripts/tracker-jira.sh` (the identity and permission reads); empty = no read at all under
  # the seam flag, so a --selftest-e2e child never reaches the network. Honored ONLY here, never in a real run.
  DOCTOR_TRACKER_WHOAMI_CMD="${DOCTOR_TRACKER_WHOAMI_CMD:-}"
  # SWAS-124: forge-identity seams (honored ONLY under --selftest-e2e). DOCTOR_FORGE_CMD stands in for `gh` and defaults to EMPTY,
  # which under the seam flag means NO forge read at all (no line), so every older --selftest-e2e child stays offline and its
  # output unchanged. DOCTOR_FORGE_ORIGIN stands in for `git remote get-url origin`; DOCTOR_FORGE_TODAY pins the date (YYYY-MM-DD)
  # for the token-expiry arithmetic.
  DOCTOR_FORGE_CMD="${DOCTOR_FORGE_CMD:-}"
  DOCTOR_FORGE_ORIGIN="${DOCTOR_FORGE_ORIGIN:-}"
  DOCTOR_FORGE_TODAY="${DOCTOR_FORGE_TODAY:-}"
  DOCTOR_FORGE_PUSHURL="${DOCTOR_FORGE_PUSHURL:-}"
  DOCTOR_FORGE_HELPER="${DOCTOR_FORGE_HELPER:-}"
  # the ratification-seat declaration the forge line reads; under the seam a fixture conf stands in
  DOCTOR_FORGE_SEATCONF="${DOCTOR_FORGE_SEATCONF:-.kit/ratification-seats.conf}"
  # SWAS-207b: fixture FILES standing in for .kit/dials.conf and CLAUDE.md as origin's default branch holds them (empty = unreadable).
  DOCTOR_FORGE_DIALS="${DOCTOR_FORGE_DIALS:-}"
  DOCTOR_FORGE_GOV="${DOCTOR_FORGE_GOV:-}"
  # SWAS-1100 seams (honored ONLY here): progress forced on, the heartbeat tick, every network bound, and a stand-in for the origin ls-remote.
  DOCTOR_PG_FORCE="${DOCTOR_PG_FORCE:-}"
  DOCTOR_PG_TICK="${DOCTOR_PG_TICK:-}"
  DOCTOR_NET_T="${DOCTOR_NET_T:-}"
  DOCTOR_FORGE_LSR_CMD="${DOCTOR_FORGE_LSR_CMD:-}"
else
  DOCTOR_VERIFY_CMD=""
  DOCTOR_CLAIMS_CMD=""
  DOCTOR_DORA_CMD=""
  DOCTOR_META_CONTROL_CMD=""
  DOCTOR_NONVACUITY_CMD=""
  DOCTOR_KITCURRENT_CMD=""
  # FLAG-NOT-ENV: a real adopter run FORCES the accretion reader onto the true surfaces — the ambient
  # environment cannot redirect it at a decoy fixture (a check the environment can redirect is not a check).
  DOCTOR_ACCRETION_LOCAL=".claude/settings.local.json"
  DOCTOR_ACCRETION_USER="${HOME:-}/.claude/settings.json"
  DOCTOR_ACCRETION_TSV="conformance/sanctioned-commands.tsv"
  DOCTOR_ACCRETION_JQ="jq"
  # the tracker-credential line reads the real conf and the real store binary (the library hardcodes it)
  DOCTOR_TRACKER_CONF=".kit/tracker.conf"
  DOCTOR_SECURITY_BIN=""
  DOCTOR_TRACKER_WHOAMI_CMD=""
  DOCTOR_FORGE_CMD=""
  DOCTOR_FORGE_ORIGIN=""
  DOCTOR_FORGE_TODAY=""
  DOCTOR_FORGE_PUSHURL=""
  DOCTOR_FORGE_HELPER=""
  DOCTOR_FORGE_SEATCONF=".kit/ratification-seats.conf"
  DOCTOR_FORGE_DIALS=""
  DOCTOR_FORGE_GOV=""
  DOCTOR_PG_FORCE=""
  DOCTOR_PG_TICK=""
  DOCTOR_NET_T=""
  DOCTOR_FORGE_LSR_CMD=""
fi

# SWAS-1100: the network bounds (seconds) and the heartbeat tick. A real run uses the constants; only under SEAMS=1 may a validated
# DOCTOR_NET_T / DOCTOR_PG_TICK (digits, not zero) replace them, so no unvalidated text reaches sleep or arithmetic.
DR_T_NET=10
DR_T_KIT=20
PG_TICK=30
[ "$SEAMS" -eq 0 ] || case "$DOCTOR_NET_T" in 0|*[!0-9]*|'') ;; *) DR_T_NET=$DOCTOR_NET_T; DR_T_KIT=$DOCTOR_NET_T ;; esac   # MUT-SEAMNET
[ "$SEAMS" -eq 0 ] || case "$DOCTOR_PG_TICK" in 0|*[!0-9]*|'') ;; *) PG_TICK=$DOCTOR_PG_TICK ;; esac   # MUT-SEAMTICK

# SWAS-1100: _dr_bounded <seconds> <label> <merged|split|out> <cmd...> runs one network read under a time bound (the _tcr_call pattern,
# scripts/tracker-cred.sh). Returns the command's status; 124 always means "stopped at its bound", 125 always means "not run", and a
# command's own 124 or 125 comes back as 123. A note goes to fd 9 (doctor's saved stderr, open only where bounded reads run). The
# command runs as "$@", never through eval, with stdin /dev/null and fd 9 closed; its output goes to a file in a scratch directory
# and is relayed only when it was not stopped. No EXIT trap is set here (it would replace _pg_verify's). Every status is captured
# and every kill, wait, rm and cat ends in || : so set -e cannot abort a timeout before the note and the marker are written.
_dr_bounded() {
  _dr_s=$1; _dr_l=$2; _dr_m=$3
  shift 3
  _dr_d=$(mktemp -d 2>/dev/null) || _dr_d=''
  if [ -z "$_dr_d" ]; then
    printf 'doctor: %s not run: no scratch space\n' "$_dr_l" 2>/dev/null >&9 || :
    return 125
  fi
  case "$_dr_m" in
    merged)
      "$@" </dev/null >"$_dr_d/o" 2>&1 9>&- &
      ;;
    split)
      "$@" </dev/null >"$_dr_d/o" 2>"$_dr_d/e" 9>&- &
      ;;
    out)
      "$@" </dev/null >"$_dr_d/o" 2>/dev/null 9>&- &
      ;;
    *)
      printf 'doctor: %s not run: unknown output mode\n' "$_dr_l" 2>/dev/null >&9 || :
      rm -rf "$_dr_d" 2>/dev/null || :
      return 125
      ;;
  esac
  _dr_p=$!
  (
    _dr_sl=''
    trap '[ -z "$_dr_sl" ] || kill "$_dr_sl" 2>/dev/null || :; exit 0' TERM
    # shellcheck disable=SC2217  # the background sleep is detached from every inherited descriptor on purpose, stdin included
    sleep "$_dr_s" </dev/null >/dev/null 2>&1 9>&- &
    _dr_sl=$!
    wait "$_dr_sl" || :
    printf '' > "$_dr_d/t" 2>/dev/null || :
    kill "$_dr_p" 2>/dev/null || :   # MUT-NETKILL
    kill -0 $$ 2>/dev/null || rm -rf "$_dr_d" 2>/dev/null || :
  ) </dev/null >/dev/null 2>&1 9>&- &
  _dr_w=$!
  _dr_rc=0; wait "$_dr_p" || _dr_rc=$?
  kill "$_dr_w" 2>/dev/null || :
  wait "$_dr_w" 2>/dev/null || :
  if [ -e "$_dr_d/t" ]; then
    printf 'doctor: %s did not answer in %s s; doctor stopped it (a process it started may still finish on its own)\n' "$_dr_l" "$_dr_s" 2>/dev/null >&9 || :   # MUT-NETFD9
    rm -rf "$_dr_d" 2>/dev/null || :
    return 124
  fi
  case "$_dr_rc" in 124|125) _dr_rc=123 ;; esac
  case "$_dr_m" in
    merged)
      cat "$_dr_d/o" || :
      ;;
    split)
      [ "$_dr_rc" -ne 0 ] || cat "$_dr_d/o" || :
      cat "$_dr_d/e" >&2 || :
      ;;
    out)
      [ "$_dr_rc" -ne 0 ] || cat "$_dr_d/o" || :
      ;;
  esac
  rm -rf "$_dr_d" 2>/dev/null || :
  return "$_dr_rc"
}

# ═══════════════════════════════════════════════════════════════════════════════════════════════════
# forge identity. Posture and act sheet: docs/operations/separation-of-duties.md §Forge identity and
# docs/operations/forge-identity-switch.md.
# Who is the forge login this session runs as, and what does it hold on origin's repo? Two read-only GitHub reads:
#   gh api user --jq '.login,.type'      and      gh api repos/<owner>/<repo> --jq .permissions
# The repo comes from `origin`; only owner/repo is ever printed (an origin URL may carry a credential).
# STATED CEILING: doctor sees only the credential gh resolves. It cannot see the MCP connector, a token in another variable,
# the SSH key or git's keychain entry; docs/operations/forge-identity-switch.md proves those.
# Neutral by design: a host the kit has no forge adapter for is N/A (default) or UNVERIFIED rc 2 (--as agent), never a FAIL.
# ═══════════════════════════════════════════════════════════════════════════════════════════════════
_fg_enabled() {  # a real run always reads; under --selftest-e2e only when the seam names a stand-in
  [ "$SEAMS" -eq 0 ] || [ -n "$DOCTOR_FORGE_CMD" ]
}
_fg_gh() {
  # SWAS-1100: the label is fixed text chosen here from an allowlist of the endpoint; it holds no owner, repo, branch or URL value.
  case "$2" in
    user) _fgg_l='forge: gh api user' ;;
    -i) if [ "${3:-}" = user ]; then _fgg_l='forge: gh api user'; else _fgg_l='forge: gh api'; fi ;;
    repos/*/branches/*/protection) _fgg_l='forge: gh api repos/<owner>/<repo>/branches/<branch>/protection' ;;
    repos/*/*/*) _fgg_l='forge: gh api' ;;
    repos/*) _fgg_l='forge: gh api repos/<owner>/<repo>' ;;
    *) _fgg_l='forge: gh api' ;;
  esac
  if [ "$SEAMS" -eq 1 ]; then
    # shellcheck disable=SC2086  # deliberate word-split of the seam command, like the other DOCTOR_*_CMD seams
    _fgg_rc=0; _dr_bounded "$DR_T_NET" "$_fgg_l" split $DOCTOR_FORGE_CMD "$@" || _fgg_rc=$?   # MUT-GHBOUND
  else
    _fgg_rc=0; _dr_bounded "$DR_T_NET" "$_fgg_l" split gh "$@" || _fgg_rc=$?
  fi
  return "$_fgg_rc"
}
_fg_origin() {
  if [ "$SEAMS" -eq 1 ]; then printf '%s' "$DOCTOR_FORGE_ORIGIN"; else git remote get-url origin 2>/dev/null || true; fi
}
# every push URL of origin (one per line): git pushes to THESE, so the repository checked must be the one pushed to (M1). Empty = none set.
_fg_pushurls() {
  if [ "$SEAMS" -eq 1 ]; then printf '%s\n' "$DOCTOR_FORGE_PUSHURL"; else git remote get-url --push --all origin 2>/dev/null || true; fi
}
# the credential helper NAMES git is configured with (config, not a secret); a value outside a plain helper name is not shown.
_fg_helper() {
  # --get-urlmatch also sees a helper scoped to this host alone (credential.https://<host>.helper), which --get-all would miss
  if [ "$SEAMS" -eq 1 ]; then _fh_all=$DOCTOR_FORGE_HELPER; else _fh_all=$(git config --get-urlmatch credential.helper "https://$FG_HOST" 2>/dev/null || true); fi
  _fh_out=''
  while IFS= read -r _fh_l || [ -n "$_fh_l" ]; do
    [ -n "$_fh_l" ] || continue
    case "$_fh_l" in
      *[!A-Za-z0-9._/-]*) _fh_l='(set; not shown)' ;;
      */*) _fh_l=${_fh_l##*/}   # a path can carry a local username: print only the helper's own name
           [ -n "$_fh_l" ] || _fh_l='(set; not shown)' ;;
    esac
    [ "${#_fh_l}" -le 64 ] || _fh_l='(set; not shown)'
    _fh_out="$_fh_out${_fh_out:+, }$_fh_l"
  done <<_FG_HELPER_EOF
$_fh_all
_FG_HELPER_EOF
  if [ -n "$_fh_out" ]; then printf '%s' "$_fh_out"; else printf 'none set'; fi
}
# _fg_parse <origin-url>: sets FG_HOST (lowercased, gated), FG_OWNER, FG_REPO, FG_SSH. rc 1 when it is not a hosted remote.
_fg_parse() {
  FG_HOST=''; FG_OWNER=''; FG_REPO=''; FG_SSH=0; FG_HTTPS=0
  _fp_u=$1
  case "$_fp_u" in
    ''|-*|/*|.*) return 1 ;;
    *://*)
      case "$_fp_u" in ssh://*) FG_SSH=1 ;; http://*|https://*) FG_HTTPS=1 ;; esac
      _fp_r=${_fp_u#*://}
      _fp_auth=${_fp_r%%/*}
      _fp_path=${_fp_r#*/}
      [ "$_fp_path" != "$_fp_r" ] || return 1
      # the authority may carry userinfo, nothing else: a '#', '?', '\' or space here is how a URL parser and doctor disagree about the host
      case "$_fp_auth" in *[!A-Za-z0-9._~%:@-]*) return 1 ;; esac
      _fp_host=${_fp_auth##*@}
      _fp_host=${_fp_host%%:*}
      ;;
    *:*)
      FG_SSH=1
      _fp_host=${_fp_u%%:*}
      _fp_host=${_fp_host##*@}
      _fp_path=${_fp_u#*:}
      ;;
    *) return 1 ;;
  esac
  _fp_path=${_fp_path%/}
  _fp_path=${_fp_path%.git}
  _fp_owner=${_fp_path%%/*}
  _fp_repo=${_fp_path#*/}
  case "$_fp_host" in ''|*[!A-Za-z0-9.-]*) return 1 ;; esac
  case "$_fp_owner" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
  case "$_fp_repo" in ''|*/*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  [ "$_fp_owner" != "$_fp_path" ] || return 1
  case "$_fp_owner" in .|..) return 1 ;; esac
  case "$_fp_repo" in .|..) return 1 ;; esac
  FG_HOST=$(printf '%s' "$_fp_host" | tr '[:upper:]' '[:lower:]')
  FG_OWNER=$_fp_owner
  FG_REPO=$_fp_repo
  return 0
}
# _fg_gate <value> <charset-ok-pattern-name>: a byte doctor did not check is never printed (the Jira line's rule, S-6).
_fg_gate_login() {
  if _fg_login_ok "$1"; then printf '%s' "$1"; else printf '?'; fi
}
# _fg_login_ok <value>: 0 when the value is a well-formed login: a core of 1 to 39 bytes of [A-Za-z0-9-] and an optional literal [bot]
# suffix, stripped once (SWAS-1084 E4 C2). A gated ? is never a login: it fails here, so two ? values never compare equal.
_fg_login_ok() {
  _lo_core=${1%'[bot]'}   # MUT-BOTSUFFIX-DOC
  case "$_lo_core" in ''|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac
  [ "${#_lo_core}" -le 39 ]   # MUT-LOGIN64
}
_fg_lc() { printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z'; }
_fg_gate_type() {
  case "$1" in User|Bot|Organization|Mannequin) printf '%s' "$1" ;; *) printf '?' ;; esac
}
# _fg_identity: reads once. Sets FG_STATE:
#   ok          FG_LOGIN FG_TYPE FG_LEVEL (admin|maintain|push|triage|pull) FG_OWNER FG_REPO are set
#   noorigin    no origin remote                      nohost   origin is not on github.com (FG_HOST names it)
#   nogh        gh is not installed                   ci       gh api user answered 403 (CI's GITHUB_TOKEN cannot read its identity)
#   unauth      gh api user failed another way        unreadable  the login is known but its permission on the repo is not
_fg_identity() {
  FG_STATE=''; FG_LOGIN=''; FG_TYPE=''; FG_LEVEL=''; FG_HOST=''; FG_OWNER=''; FG_REPO=''; FG_SSH=0; FG_HTTPS=0; FG_AOWNER=''; FG_ATYPE=''; FG_AROK=0
  _fi_url=$(_fg_origin)
  if [ -z "$_fi_url" ]; then FG_STATE=noorigin; return 0; fi
  if ! _fg_parse "$_fi_url"; then FG_STATE=nohost; FG_HOST='an unrecognised origin'; return 0; fi
  if [ "$FG_HOST" != github.com ]; then FG_STATE=nohost; return 0; fi
  # M1: git pushes to origin's PUSH url(s), which may name another repository than the fetch url the permission is read for.
  # Every push url must parse to the same host/owner/repo, or the check cannot say what a push would reach (no gh call is made).
  _fi_fh=$FG_HOST; _fi_fo=$FG_OWNER; _fi_fr=$FG_REPO; _fi_fs=$FG_SSH; _fi_fx=$FG_HTTPS
  _fi_pu=$(_fg_pushurls)
  while IFS= read -r _fi_l || [ -n "$_fi_l" ]; do
    [ -n "$_fi_l" ] || continue
    if ! _fg_parse "$_fi_l" || [ "$FG_HOST" != "$_fi_fh" ] || [ "$FG_OWNER" != "$_fi_fo" ] || [ "$FG_REPO" != "$_fi_fr" ]; then
      FG_STATE=pushdiff; FG_HOST=$_fi_fh; FG_OWNER=$_fi_fo; FG_REPO=$_fi_fr; FG_SSH=$_fi_fs; FG_HTTPS=$_fi_fx
      return 0
    fi
    [ "$FG_SSH" -eq 0 ] || _fi_fs=1
    [ "$FG_HTTPS" -eq 0 ] || _fi_fx=1
  done <<_FG_PUSH_EOF
$_fi_pu
_FG_PUSH_EOF
  FG_HOST=$_fi_fh; FG_OWNER=$_fi_fo; FG_REPO=$_fi_fr; FG_SSH=$_fi_fs; FG_HTTPS=$_fi_fx
  if [ "$SEAMS" -eq 0 ] && ! command -v gh >/dev/null 2>&1; then FG_STATE=nogh; return 0; fi
  # SWAS-945: the probe, once, before the first gh read (a real run only: under the seam _fg_gh runs a fixture command, not gh)
  if [ "$SEAMS" -eq 0 ] && [ "${PROGRESS:-0}" -eq 1 ] && [ "$AS_SET" -eq 0 ] && [ -z "${SSL_CERT_FILE:-}" ] && [ -z "${SSL_CERT_DIR:-}" ] && [ "$(uname -s 2>/dev/null || :)" = Darwin ]; then
    printf 'doctor [%d/%d]   gh TLS probe (gh api rate_limit, macOS only; not bounded yet)\n' "$PG_K" "$PG_N" >&2
  fi
  exec 9>&-
  if [ "$SEAMS" -eq 0 ] && command -v kit_gh_tls_pin >/dev/null 2>&1; then kit_gh_tls_pin; fi
  exec 9>&2
  # L5: a failed mktemp must not abort the default doctor (set -e): it is an unreadable identity, like any other read failure
  _fi_d=$(mktemp -d 2>/dev/null) || { FG_STATE=unauth; return 0; }
  _fi_rc=0; _fi_out=$(_fg_gh api user --jq '.login,.type' 2>"$_fi_d/err") || _fi_rc=$?
  if [ "$_fi_rc" -ne 0 ]; then
    if grep -q 'HTTP 403' "$_fi_d/err" 2>/dev/null; then FG_STATE=ci; else FG_STATE=unauth; fi
    rm -rf "$_fi_d"; return 0
  fi
  FG_LOGIN=$(_fg_gate_login "$(printf '%s\n' "$_fi_out" | sed -n '1p')")
  FG_TYPE=$(_fg_gate_type "$(printf '%s\n' "$_fi_out" | sed -n '2p')")
  # SWAS-1084 A1: the SAME read, widened (no new call) to the owner the forge holds (never FG_OWNER, which is the URL's): line 1 the
  # permissions (compact), line 2 the owner's login, line 3 its type. tojson keeps the permissions to one line whatever gh prints.
  _fi_rc=0; _fi_perm=$(_fg_gh api "repos/$FG_OWNER/$FG_REPO" --jq '(.permissions|tojson),.owner.login,.owner.type' 2>/dev/null) || _fi_rc=$?
  rm -rf "$_fi_d"
  # A5 (E4 C3, L4): FG_AOWNER is set below before this read's rc is looked at, so the rc is kept: only rc 0 lets A5 read the owner
  if [ "$_fi_rc" -eq 0 ]; then FG_AROK=1; fi
  _fi_ol=$(printf '%s\n' "$_fi_perm" | sed -n '2p'); _fi_ot=$(printf '%s\n' "$_fi_perm" | sed -n '3p')
  if [ -n "$_fi_ol" ]; then FG_AOWNER=$(_fg_gate_login "$_fi_ol"); FG_ATYPE=$(_fg_gate_type "$_fi_ot"); fi
  _fi_p=$(printf '%s\n' "$_fi_perm" | sed -n '1p' | tr -d ' \n\r')
  FG_STATE=unreadable
  [ "$_fi_rc" -eq 0 ] || return 0
  # the keys the seat verified: admin, maintain, pull, push, triage. A response without admin AND push is unreadable (fail-closed).
  case "$_fi_p" in *'"admin":'*) ;; *) return 0 ;; esac
  case "$_fi_p" in *'"push":'*) ;; *) return 0 ;; esac
  FG_STATE=ok
  case "$_fi_p" in
    *'"admin":true'*) FG_LEVEL="admin" ;;
    *'"maintain":true'*) FG_LEVEL="maintain" ;;
    *'"push":true'*) FG_LEVEL="push" ;;
    *'"triage":true'*) FG_LEVEL="triage" ;;
    *) FG_LEVEL="pull" ;;
  esac
  return 0
}
# _fg_seat_declared: true when the project declares a ratification seat, i.e. .kit/ratification-seats.conf holds at least one SEAT=
# line (read with the grammar ratification.yml uses; the value is counted and NEVER printed). A project that declares a separate
# ratification identity has bought into identity separation, so an admin login undoes a declared control.
_fg_seat_declared() {
  [ -f "$DOCTOR_FORGE_SEATCONF" ] || return 1
  # a conf that exists but cannot be read is treated as declared: fail toward the warning
  [ -r "$DOCTOR_FORGE_SEATCONF" ] || return 0
  _fs_n=$(sed -n 's/^SEAT=//p' "$DOCTOR_FORGE_SEATCONF" 2>/dev/null | grep -c '' || true)
  [ "${_fs_n:-0}" -gt 0 ]
}
# _fg_owner_is_login: A1 (SWAS-1084). True when the owner the forge API answered is a User whose login is the session's, compared
# case-insensitively (logins are case-insensitive on the forge). It names a CAUSE only; no exit code reads it.
_fg_owner_is_login() {
  [ "$FG_ATYPE" = User ] && [ -n "$FG_AOWNER" ] && [ "$FG_AOWNER" != '?' ] || return 1
  [ "$(printf '%s' "$FG_AOWNER" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$FG_LOGIN" | tr '[:upper:]' '[:lower:]')" ]   # MUT-OWNERCMP
}
# _fg_line [agent]: the identity line for the current FG_STATE. Under --as agent (the explicit gate) an admin or maintain login
# always reads HOLDS ADMIN; in the default run it does so only where a ratification seat is declared, else it is an INFO line.
_fg_line() {
  case "$FG_STATE" in
    noorigin) printf 'forge identity: N/A — no origin remote\n' ;;
    nohost) printf 'forge identity: N/A — no forge adapter for %s\n' "$FG_HOST" ;;
    nogh) printf 'forge identity: N/A — gh is not installed\n' ;;
    ci) printf 'forge identity: N/A — this credential cannot read its own identity (HTTP 403, as under CI'"'"'s GITHUB_TOKEN)\n' ;;
    unauth) printf "forge identity: not readable — could not read the login (gh is unauthenticated or the forge is unreachable; run 'gh auth status')\n" ;;
    pushdiff) printf "forge identity: N/A — origin's push URL does not name the same repository as its fetch URL\n" ;;
    unreadable) printf 'forge identity: %s (%s) — permission on %s/%s unreadable\n' "$FG_LOGIN" "$FG_TYPE" "$FG_OWNER" "$FG_REPO" ;;
    ok)
      _fl_s="forge identity: $FG_LOGIN ($FG_TYPE) — $FG_LEVEL on $FG_OWNER/$FG_REPO"
      case "$FG_LEVEL" in
        admin|maintain)
          if [ "${1:-}" = agent ] || _fg_seat_declared; then
            _fl_s="$_fl_s — HOLDS ADMIN: agent sessions must run as the push-only machine user; run 'sparkwright doctor --as agent'"
          else
            _fl_s="$_fl_s — INFO: a push-only machine user for agent sessions is the recommended posture once a separate identity reviews; see docs/operations/forge-identity-switch.md"
          fi ;;
      esac
      printf '%s\n' "$_fl_s" ;;
  esac
}
# _fg_advisory: NAMES ONLY (never a value): which variables decide the credential gh uses, and whether git pushes by SSH.
_fg_advisory() {
  _fa_names=''
  for _fa_v in GH_TOKEN GITHUB_TOKEN; do   # the two names gh reads for github.com, the only host doctor has an adapter for (SWAS-223)   # MUT-GHVARS
    eval "_fa_val=\${$_fa_v:-}"
    [ -z "$_fa_val" ] || _fa_names="$_fa_names${_fa_names:+, }$_fa_v"
  done
  [ -z "$_fa_names" ] || printf 'forge credential: %s set in the environment (it decides which credential gh uses; doctor does not read it)\n' "$_fa_names"
  [ "$FG_SSH" -ne 1 ] || printf 'forge credential: origin is SSH (git push uses the SSH key, not gh'"'"'s login; doctor cannot see whose key it is)\n'
  [ "$FG_HTTPS" -ne 1 ] || printf 'forge credential: git push over HTTPS uses git'"'"'s credential helper (%s); doctor does not verify its identity\n' "$(_fg_helper)"
}
# _fg_days <today> <expiry> (both YYYY-MM-DD): whole days from today to expiry; negative when past.
_fg_days() {
  awk -v a="$1" -v b="$2" '
    function d(s,   p, y, m, dd, era, yoe, doy, doe) {
      split(s, p, "-"); y = p[1] + 0; m = p[2] + 0; dd = p[3] + 0
      if (m <= 2) y--
      era = int(y / 400); yoe = y - era * 400
      doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + dd - 1
      doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
      return era * 146097 + doe
    }
    BEGIN { print d(b) - d(a) }'
}
# _fg_expiry: prints a warning line when the token-expiration response header (gh api -i user) shows <= 30 days left. Prints NOTHING
# when the header is absent (a token that does not expire, or an OAuth login) or unparseable: it never guesses an expiry.
_fg_expiry() {
  _fx_h=$(_fg_gh api -i user 2>/dev/null | tr -d '\r' | grep -i '^github-authentication-token-expiration:' | sed -n '1p') || _fx_h=''
  [ -n "$_fx_h" ] || return 0
  _fx_date=$(printf '%s\n' "$_fx_h" | sed 's/^[^:]*: *//' | cut -c1-10)
  case "$_fx_date" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) return 0 ;; esac
  if [ "$SEAMS" -eq 1 ]; then _fx_today=$DOCTOR_FORGE_TODAY; else _fx_today=$(date -u +%Y-%m-%d); fi
  case "$_fx_today" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) return 0 ;; esac
  _fx_n=$(_fg_days "$_fx_today" "$_fx_date")
  if [ "$_fx_n" -lt 0 ]; then
    printf 'token expiry: %s (expired) — WARN: renew the machine user'"'"'s token (docs/operations/forge-identity-switch.md step 1)\n' "$_fx_date"
  elif [ "$_fx_n" -le 30 ]; then
    printf 'token expiry: %s (%s days) — WARN: renew the machine user'"'"'s token before it lapses (docs/operations/forge-identity-switch.md step 1)\n' "$_fx_date" "$_fx_n"
  fi
}
# — SWAS-207b (D-241014-1): the merge relationship, the declaration agreement and the branch-protection line. The merge lines are
# INFO only; the protection line WARNs on stale-review dismissal (SWAS-361); none fails or changes the exit code. They report what `promotion-verify.sh actuate` and `land` will read: the same
# file, .kit/dials.conf and CLAUDE.md on ORIGIN'S DEFAULT BRANCH (git, no forge call), but NOT by the same route (SWAS-680). The verbs read origin with this checkout's git config; doctor reads it from `/`, outside
# any repository, so a setting in ./.git/config does not apply to the read, and with a checkout-git finding (or a checkout the report could not clear) it makes no network read at all. So the two can differ, and the row says
# so. That stops the checkout's config applying; it authenticates nothing (a global rule, or an edited kit-base, can still forge the answer). Two more ceilings: a credential embedded in origin's URL
# is in argv while the read runs (visible to ps); and if `/` is itself a git repository, `git -C /` reads its config (not guarded). Under the seam
# (DOCTOR_FORGE_DIALS / DOCTOR_FORGE_GOV) a fixture file stands in for each. The grammar is the verbs' (pv_merge_relationship,
# pv_rel_governance in scripts/promotion-verify.sh) and conformance/branch-protection.sh read_governance; KEEP THEM IN STEP.
# KEEP IN STEP (SWAS-1084 E4 C1): four readers hold the one grammar for MERGE_RELATIONSHIP, AGENT_LOGIN and APPROVER: this file's
# _fg_rel_read, pv_rel_from_tip in scripts/promotion-verify.sh, read_merge_relationship in conformance/branch-protection.sh and
# ba_rel_from_text in scripts/branch-protection-apply.sh. The parity cells (F1-F26) hold them together.
_fg_rel_blob() {  # <tip> <path>: the blob (regular files only); rc 0 printed | 1 absent | 2 present but not a regular file
  _fb_ent=$(GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 git ls-tree --full-tree "$1" -- "$2" 2>/dev/null | head -1 || true)
  if [ -z "$_fb_ent" ]; then
    case "$2" in
      */*)
        _fb_d=$(GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 git ls-tree --full-tree "$1" -- "${2%%/*}" 2>/dev/null | head -1 || true)
        if [ -n "$_fb_d" ] && [ "${_fb_d%% *}" != 040000 ]; then return 2; fi ;;
    esac
    return 1
  fi
  case "${_fb_ent%% *}" in
    100644|100755) ;;
    *) return 2 ;;
  esac
  _fb_o=${_fb_ent#* }; _fb_o=${_fb_o#* }; _fb_o=${_fb_o%%"$(printf '\t')"*}
  GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 git cat-file blob "$_fb_o" 2>/dev/null
}
_fg_lsr() {  # <--symref or empty> <url> <ref>: the ONE network read of the merge-relationship lines. From `/` (no repository, so this checkout's config does not apply), -- before the url (a value is never an option), nothing printed on stderr
  if [ "$SEAMS" -eq 1 ]; then
    # shellcheck disable=SC2086  # $1 is one flag or nothing; the seam command is word-split like the other DOCTOR_*_CMD seams
    _fl_rc=0; _dr_bounded "$DR_T_NET" "merge relationship: git ls-remote to origin" out $DOCTOR_FORGE_LSR_CMD $1 -- "$2" "$3" 2>/dev/null || _fl_rc=$?   # MUT-LSRBOUND
  else
    # shellcheck disable=SC2086  # $1 is one flag or nothing
    _fl_rc=0; _dr_bounded "$DR_T_NET" "merge relationship: git ls-remote to origin" out env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR GIT_TERMINAL_PROMPT=0 git -C / -c protocol.ext.allow=never -c protocol.file.allow=never ls-remote $1 -- "$2" "$3" 2>/dev/null || _fl_rc=$?   # MUT-RELOUT
  fi
  [ "$_fl_rc" -ne 124 ] || printf '' > "$_rr_d/timeout" 2>/dev/null || :
  return "$_fl_rc"
}
_fg_origin_url() {  # <absolute checkout root>: remote.origin.url as git 2.48.1 reads it, from ./.git/config alone (gp_cfgread's form in preflight.sh); other gits can differ (errata E3). An empty value resets the list there (url=a, url=, url=b: git 2.48.1 uses b), so awk restarts at an empty line and keeps the first value after it
  ( cd / && env -i PATH="$PATH" HOME=/nonexistent GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_LAZY_FETCH=1 git -c core.fsmonitor=false -c core.hooksPath=/dev/null config --no-includes --file "$1/.git/config" --get-all remote.origin.url 2>/dev/null ) | awk '$0 == "" { have = 0; first = ""; next } !have { first = $0; have = 1 } END { print first }'
}
_fg_rel_skipwhy() {  # sets FG_REL_WHY: the cause of the skip, for the one row that names it
  if [ ! -f scripts/preflight.sh ]; then FG_REL_WHY=nopreflight
  elif [ "${_git_skip:-1}" = 2 ]; then FG_REL_WHY=status
  elif printf '%s\n' "${_gp_fresh:-}" | grep -q '^  warn git-plants:'; then FG_REL_WHY=finding
  else FG_REL_WHY=gitfile
  fi
}
# _fg_rel_vals <dial text> <KEY>: each declared value of KEY (AGENT_LOGIN or APPROVER), one per line. NEVER the dial idiom (E4 C2, L1): the
# value is everything after the = with spaces and tabs trimmed from both ends only, so a trailing comment, a quote or a space inside it
# stays in the value and fails the login rule (malformed).
_fg_rel_vals() {
  _fv_t=$(printf '%s\n' "$1" | grep -E "^[[:space:]]*$2[[:space:]]*=" | sed -E "s/^[[:space:]]*$2[[:space:]]*=[[:blank:]]*//; s/[[:blank:]]*\$//") || true
  printf '%s\n' "$_fv_t"   # MUT-DIALIDIOM-DOC
}
# _fg_rel_agent <dial text>: AGENT_LOGIN. Sets FG_REL_ASTATE (undeclared | malformed | ok), FG_REL_AGENTV (the login when ok) and
# FG_REL_AGENTRAW (the one trimmed value; read only through the login gate). More than one line is malformed, whatever the values.
_fg_rel_agent() {
  FG_REL_ASTATE=undeclared; FG_REL_AGENTV=''; FG_REL_AGENTRAW=''
  _ra_n=$(printf '%s\n' "$1" | grep -cE '^[[:space:]]*AGENT_LOGIN[[:space:]]*=' || true)
  [ "${_ra_n:-0}" -ge 1 ] || return 0
  FG_REL_ASTATE=malformed
  [ "$_ra_n" -eq 1 ] || return 0
  FG_REL_AGENTRAW=$(_fg_rel_vals "$1" AGENT_LOGIN)
  _fg_login_ok "$FG_REL_AGENTRAW" || return 0
  FG_REL_ASTATE=ok; FG_REL_AGENTV=$FG_REL_AGENTRAW
}
# _fg_rel_apps <dial text>: APPROVER lines. Sets FG_REL_PSTATE (undeclared | malformed | ok), FG_REL_PN (the folded count: duplicates fold,
# case-insensitively) and FG_REL_PAGENT (1 when an approver equals the declared agent). One malformed line voids the whole set.
_fg_rel_apps() {
  FG_REL_PSTATE=undeclared; FG_REL_PN=0; FG_REL_PAGENT=0
  _rp_n=$(printf '%s\n' "$1" | grep -cE '^[[:space:]]*APPROVER[[:space:]]*=' || true)
  [ "${_rp_n:-0}" -ge 1 ] || return 0
  _rp_all=$(_fg_rel_vals "$1" APPROVER)
  _rp_seen=''; _rp_k=0
  while IFS= read -r _rp_l || [ -n "$_rp_l" ]; do
    if ! _fg_login_ok "$_rp_l"; then FG_REL_PSTATE=malformed; FG_REL_PN=0; FG_REL_PAGENT=0; return 0; fi
    _rp_c=$(_fg_lc "$_rp_l")
    case "
$_rp_seen
" in *"
$_rp_c
"*) continue ;; esac
    _rp_seen="$_rp_seen
$_rp_c"
    _rp_k=$((_rp_k + 1))
    if [ "$FG_REL_ASTATE" = ok ] && [ "$_rp_c" = "$(_fg_lc "$FG_REL_AGENTV")" ]; then FG_REL_PAGENT=1; fi   # MUT-APPROVERAGENT
  done <<_FG_APPS_EOF
$_rp_all
_FG_APPS_EOF
  FG_REL_PSTATE=ok; FG_REL_PN=$_rp_k
}
# _fg_rel_a5: fallback consistency (E4 C3). Only a fallback spelling (one-account, or the alias solo) reads it. Sets FG_REL_A5 (off | consistent |
# noagent | notowner | notuser | unverified) and, when the fallback does not hold, FG_REL_DIAL=team and FG_REL_WHYTEAM. The owner is the API
# owner A1 reads (FG_AOWNER, FG_ATYPE), never the URL's FG_OWNER; the type must be exactly User; the repository read's rc must have been 0.
_fg_rel_a5() {
  FG_REL_A5=off; FG_REL_WHYTEAM=''
  [ -n "$FG_REL_SPELL" ] || return 0   # MUT-SOLOGRANT-DOC
  if [ "$FG_REL_ASTATE" != ok ]; then
    # a bare solo keeps the one-release grace; a malformed AGENT_LOGIN under either spelling reads team (E4 Q5)
    if [ "$FG_REL_SPELL" = solo ] && [ "$FG_REL_ASTATE" = undeclared ]; then FG_REL_A5=consistent; return 0; fi
    FG_REL_DIAL=team; FG_REL_A5=noagent; FG_REL_WHYTEAM='no agent login'; return 0
  fi
  _a5_ok=1
  case "${FG_STATE:-}" in ok|unreadable) ;; *) _a5_ok=0 ;; esac
  [ "${FG_AROK:-0}" = 1 ] || _a5_ok=0   # MUT-A5RC
  case "${FG_AOWNER:-}" in ''|'?') _a5_ok=0 ;; esac
  if [ "$_a5_ok" -eq 0 ]; then FG_REL_DIAL=team; FG_REL_A5=unverified; FG_REL_WHYTEAM='owner unread'; return 0; fi
  _a5_ow=$(_fg_lc "$FG_AOWNER")   # MUT-A5URL
  if [ "$(_fg_lc "$FG_REL_AGENTV")" != "$_a5_ow" ]; then
    FG_REL_DIAL=team; FG_REL_A5=notowner; FG_REL_WHYTEAM='agent login is not the owner'
  elif [ "${FG_ATYPE:-}" != User ]; then
    FG_REL_DIAL=team; FG_REL_A5=notuser; FG_REL_WHYTEAM='owner is not a user'
  else
    FG_REL_A5=consistent
  fi
}
# _fg_rel_a2: the declared agent against this session's login (case-insensitive). Sets FG_REL_A2 (na | match | mismatch | unread).
_fg_rel_a2() {
  FG_REL_A2=na
  [ "$FG_REL_ASTATE" = ok ] || return 0
  case "${FG_LOGIN:-}" in
    ''|'?') FG_REL_A2=unread ;;
    *) if [ "$(_fg_lc "$FG_REL_AGENTV")" = "$(_fg_lc "$FG_LOGIN")" ]; then FG_REL_A2=match; else FG_REL_A2=mismatch; fi ;;   # MUT-AGENTCMP
  esac
}
_fg_rel_read() {
  FG_REL_READ=0; FG_REL_WHY=net; FG_REL_DIAL=undeclared; FG_REL_GOV=undeclared; _rr_govbad=0
  FG_REL_SPELL=''; FG_REL_ASTATE=undeclared; FG_REL_AGENTV=''; FG_REL_AGENTRAW=''; FG_REL_PSTATE=undeclared; FG_REL_PN=0; FG_REL_PAGENT=0
  FG_REL_A5=off; FG_REL_WHYTEAM=''; FG_REL_A2=na
  if [ "$SEAMS" -eq 1 ] && [ -z "$DOCTOR_FORGE_LSR_CMD" ]; then
    [ -n "$DOCTOR_FORGE_DIALS$DOCTOR_FORGE_GOV" ] || return 0
    _rr_dial=''; _rr_gov=''
    [ -z "$DOCTOR_FORGE_DIALS" ] || _rr_dial=$(cat "$DOCTOR_FORGE_DIALS" 2>/dev/null || true)
    [ -z "$DOCTOR_FORGE_GOV" ] || _rr_gov=$(cat "$DOCTOR_FORGE_GOV" 2>/dev/null || true)
  else
    if [ "$SEAMS" -eq 1 ]; then
      # SWAS-1100: under the LSR seam the network path runs on the seam's origin; the skip, empty-URL and --url-kind tests have their own cells.
      _rr_url=$DOCTOR_FORGE_ORIGIN
    else
      # SWAS-680: no network read while the checkout-git row has a finding or could not clear the checkout (`_git_skip` is set by section 3, under --quick too).
      if [ "${_git_skip:-1}" != 0 ]; then FG_REL_READ=2; _fg_rel_skipwhy; return 0; fi   # MUT-RELSKIP
      # Then the question goes to origin from outside any repository, so this checkout's own config does not apply to it. That authenticates nothing: a global rule or an edited kit-base can still forge the answer.
      _rr_url=$(_fg_origin_url "$(pwd)")
      [ -n "$_rr_url" ] || { FG_REL_WHY=net; return 0; }
      _rr_kind=$(sh scripts/preflight.sh --url-kind "$_rr_url" 2>/dev/null) || _rr_kind=''
      [ "$_rr_kind" = remote ] || { FG_REL_WHY=form; return 0; }
    fi
    # SWAS-1100: a scratch directory for the timeout marker; the two reads run in subshells, so a variable set there would be lost.
    _rr_d=$(mktemp -d 2>/dev/null) || { FG_REL_WHY=net; return 0; }
    _rr_hd=$(_fg_lsr --symref "$_rr_url" HEAD | awk '$1 == "ref:" && $3 == "HEAD" { print $2; exit }' || true)
    if [ -f "$_rr_d/timeout" ]; then rm -rf "$_rr_d" 2>/dev/null || :; FG_REL_WHY=timeout; return 0; fi   # MUT-LSRSKIP
    case "$_rr_hd" in
      refs/heads/?*) ;;
      *) _rr_hd=refs/heads/main ;;
    esac
    case "$_rr_hd" in
      *[!A-Za-z0-9._/-]*) _rr_hd=refs/heads/main ;;
    esac
    _rr_tip=$(_fg_lsr '' "$_rr_url" "$_rr_hd" | awk -v r="$_rr_hd" '$2 == r { s = $1; n++ } END { if (n == 1) print s }' || true)
    if [ -f "$_rr_d/timeout" ]; then rm -rf "$_rr_d" 2>/dev/null || :; FG_REL_WHY=timeout; return 0; fi
    rm -rf "$_rr_d" 2>/dev/null || :
    [ -n "$_rr_tip" ] || { FG_REL_WHY=net; return 0; }
    GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 git cat-file -e "${_rr_tip}^{commit}" 2>/dev/null || { FG_REL_WHY=tip; return 0; }
    # Regular files only, and no replace refs (the verbs' pv_rel_blob): a symlinked .kit or dials.conf is NOT read, so doctor never
    # prints solo where the verbs read team. An unreadable dial file is "unknown"; an unreadable CLAUDE.md reads Governance team.
    _rr_rc=0; _rr_dial=$(_fg_rel_blob "$_rr_tip" .kit/dials.conf) || _rr_rc=$?
    [ "$_rr_rc" -ne 2 ] || { FG_REL_WHY=tip; return 0; }
    _rr_rc=0; _rr_gov=$(_fg_rel_blob "$_rr_tip" CLAUDE.md) || _rr_rc=$?
    if [ "$_rr_rc" -ne 0 ] && [ "$_rr_rc" -ne 1 ]; then _rr_gov='- **Governance** (§ solo/team): team'; _rr_govbad=1; fi
  fi
  FG_REL_READ=1
  _rr_v=$(printf '%s\n' "$_rr_dial" | grep -E '^[[:space:]]*MERGE_RELATIONSHIP[[:space:]]*=' | tail -n1 | sed -E "s/^[[:space:]]*MERGE_RELATIONSHIP[[:space:]]*=[[:space:]]*//; s/#.*$//; s/[\"']//g; s/[[:space:]].*$//" || true)
  # SWAS-1084: one-account is the spelling; solo is the alias for one release. FG_REL_DIAL keeps the internal word solo for "the fallback holds".
  case "$_rr_v" in
    team) FG_REL_DIAL=team ;;
    one-account|solo) FG_REL_DIAL=solo; FG_REL_SPELL=$_rr_v ;;
  esac
  _fg_rel_agent "$_rr_dial"
  _fg_rel_apps "$_rr_dial"
  _fg_rel_a5
  _fg_rel_a2
  _rr_gn=$(printf '%s\n' "$_rr_gov" | grep -c -e '^[-*+[:space:]]*\*\*Governance\*\* (§ solo/team):' || true)
  if [ "${_rr_gn:-0}" -ge 1 ]; then
    _rr_gv=$(printf '%s\n' "$_rr_gov" | sed -n 's#^[-*+[:space:]]*\*\*Governance\*\* (§ solo/team): \([^[:space:]]*\).*$#\1#p')
    if printf '%s\n' "$_rr_gv" | grep -qx team; then
      FG_REL_GOV=team   # MUT-GOVONEACCT-DOC
    elif [ "$_rr_gn" = 1 ] && [ "$_rr_gv" = solo ]; then
      FG_REL_GOV=solo
    fi
  fi
  # a Governance team line turns the fallback off (the merge line reads team), so A5's field must not read consistent (reviewer M2)
  if [ "$FG_REL_GOV" = team ] && [ "$FG_REL_A5" = consistent ]; then FG_REL_A5=off; fi   # MUT-A5GOV
  _fg_go_read "$_rr_dial" "$_rr_gov" "$_rr_govbad"
}
# _fg_go_read <dial text> <CLAUDE.md text>: SWAS-727. Sets FG_GO_ACT (absent | separate | review) and FG_GO_N (the GO_GIVERS login count),
# read the way pv_go_dials reads them: the last GO_ACT line wins, an unrecognised value is absent, a `**Merge GO**: separate` line can
# only tighten, and a GO_GIVERS list with a character outside A-Za-z0-9- counts as empty (the verbs refuse every merge then).
_fg_go_read() {
  FG_GO_ACT=absent; FG_GO_N=0
  _gr_a=$(printf '%s\n' "$1" | grep -E '^[[:space:]]*GO_ACT[[:space:]]*=' | tail -n1 | sed -E "s/^[[:space:]]*GO_ACT[[:space:]]*=[[:space:]]*//; s/#.*$//; s/[\"']//g; s/[[:space:]].*$//" || true)
  case "$_gr_a" in
    review|separate) FG_GO_ACT=$_gr_a ;;
  esac
  _gr_l=$(printf '%s\n' "$1" | grep -E '^[[:space:]]*GO_GIVERS[[:space:]]*=' | tail -n1 | sed -E "s/^[[:space:]]*GO_GIVERS[[:space:]]*=[[:space:]]*//; s/#.*$//; s/[\"']//g" | tr -s '[:space:]' ' ' || true)
  case "$_gr_l" in
    *[!A-Za-z0-9' '-]*) _gr_l='' ;;
  esac
  FG_GO_N=$(printf '%s\n' "$_gr_l" | wc -w | tr -d ' ')
  if printf '%s\n' "$2" | grep -qE '^[-*+[:space:]]*\*\*Merge GO\*\*: separate([[:space:]]|$)'; then FG_GO_ACT=separate; fi
  # a CLAUDE.md that is not a regular file reads review as separate, as pv_go_dials does (an unreadable file can only tighten)
  if [ "${3:-0}" = 1 ] && [ "$FG_GO_ACT" = review ]; then FG_GO_ACT=separate; fi
}
_fg_go_tail() {  # the `; merge GO: ...` clause for the relationship line; empty under solo and when GO_ACT is absent (so adopter output is unchanged)
  FG_GO_TAIL=''
  if [ "$FG_REL_DIAL" = solo ] && [ "$FG_REL_GOV" != team ]; then return 0; fi
  case "$FG_GO_ACT" in
    review)
      if [ "$FG_GO_N" -ge 1 ]; then
        FG_GO_TAIL="; merge GO: review, $FG_GO_N GO-giver(s) in GO_GIVERS (an APPROVED forge review on the exact head by one of them is the GO; land only)"
      else
        FG_GO_TAIL="; merge GO: review, but GO_GIVERS is empty, so every merge is refused until a reviewer login is added to .kit/dials.conf"
      fi ;;
    separate) FG_GO_TAIL="; merge GO: separate (two acts; --go-by must differ from the reviewer)" ;;
  esac
}
_fg_rel_why_line() {  # the one INFO row for a read that did not happen (FG_REL_READ=2) or failed (0), by cause. Never a warn, never an exit.
  _rw_end='This says nothing about what the verbs read.'
  case "$FG_REL_READ:$FG_REL_WHY" in
    2:finding) printf "merge relationship: not read - the checkout-git row above has a finding, so doctor made no network read for this line. This says nothing about what the verbs read; they read .kit/dials.conf on origin's default branch themselves. Clear the finding, or read that file on your forge\n" ;;
    2:gitfile) printf 'merge relationship: not read - checkout-git could not clear this checkout (see its row), so doctor made no network read for this line. %s Run doctor from the main checkout, fix what its row names, or read .kit/dials.conf on your forge\n' "$_rw_end" ;;
    2:nopreflight) printf 'merge relationship: not read - scripts/preflight.sh is not here, so nothing cleared this checkout. %s Restore it, or read .kit/dials.conf on your forge\n' "$_rw_end" ;;
    2:status) printf 'merge relationship: not read - git status failed in this checkout (see the git row above). %s Fix what git reports, or read .kit/dials.conf on your forge\n' "$_rw_end" ;;
    0:tip) printf "merge relationship: unknown - could not read .kit/dials.conf at origin's tip here (git fetch origin, if the tip is not fetched). The verbs read it themselves, and read team when they can't\n" ;;
    0:form) printf "merge relationship: unknown - origin is not a network URL (https or ssh), so doctor did not read it. The verbs read it themselves, and read team when they can't\n" ;;
    0:timeout) printf "merge relationship: unknown - origin did not answer in %s s (git ls-remote), so doctor stopped the read. The verbs read it themselves, and read team when they can't\n" "$DR_T_NET" ;;
    *) printf "merge relationship: unknown - could not read origin's default branch (offline, no access, or a network setting kept only in this checkout, which this read does not use). The verbs read it themselves, and read team when they can't\n" ;;
  esac
}
# _fg_rel_team_line <spelling words>: the merge line for a fallback spelling that A5 turned to team, with the reason (never the fallback).
_fg_rel_team_line() {
  case "$FG_REL_A5" in
    noagent) printf 'merge relationship: team - .kit/dials.conf says %s but declares no well-formed AGENT_LOGIN, so the fallback reads team (declare AGENT_LOGIN=<your login>)%s\n' "$1" "$FG_GO_TAIL" ;;
    notowner) printf "merge relationship: team - .kit/dials.conf says %s but AGENT_LOGIN is not the repository's owner, so the fallback reads team%s\\n" "$1" "$FG_GO_TAIL" ;;
    notuser) printf "merge relationship: team - .kit/dials.conf says %s but the repository's owner is not a user account, so the fallback reads team%s\\n" "$1" "$FG_GO_TAIL" ;;
    *) printf "merge relationship: UNVERIFIED - .kit/dials.conf says %s, but the repository's owner was not read here, so doctor does not claim the fallback (the verbs read the owner themselves)%s\\n" "$1" "$FG_GO_TAIL" ;;
  esac
}
_fg_rel_lines() {
  FG_REL_WARN=0
  if [ "$FG_STATE" = noorigin ]; then printf 'merge relationship: N/A — no origin remote\n'; return 0; fi
  _fg_rel_read
  if [ "$FG_REL_READ" -ne 1 ]; then
    _fg_rel_why_line
    return 0
  fi
  _fg_go_tail
  _fl_sp=one-account; [ "$FG_REL_SPELL" != solo ] || _fl_sp='solo (old spelling of one-account)'
  if [ -n "$FG_REL_WHYTEAM" ]; then _fg_rel_team_line "$_fl_sp"; return 0; fi
  case "$FG_REL_DIAL:$FG_REL_GOV" in
    solo:team)
      printf 'merge relationship: CLAUDE.md says Governance: team, .kit/dials.conf says %s — reads team%s\n' "$_fl_sp" "$FG_GO_TAIL" ;;
    team:solo)
      printf 'merge relationship: CLAUDE.md says Governance: solo (one account), .kit/dials.conf says team — reads team%s\n' "$FG_GO_TAIL" ;;
    solo:*)
      FG_REL_WARN=1   # MUT-FALLBACKWARN
      _fl_old=''; [ "$FG_REL_SPELL" != solo ] || _fl_old=', old spelling solo'
      printf 'merge relationship: one account (below the minimum)%s — the recorded GO is self-asserted\n' "$_fl_old"   # MUT-ONEACCTWORDS
      printf '%s\n' "From here the agent merges on your recorded GO; the owner's per-PR act is the GO only."   # MUT-HANDOVER
      ;;
    team:*)
      printf "merge relationship: team — a non-author forge approval plus the owner's recorded GO%s\n" "$FG_GO_TAIL" ;;
    *)
      printf 'merge relationship: undeclared — reads team; one forge account? declare MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=<your login> in .kit/dials.conf, record your merge GO on that PR (promotion-verify.sh record --gate merge --rung integration), then merge it yourself (docs/adoption/vc-hosts.md)%s\n' "$FG_GO_TAIL" ;;
  esac
}
# _fg_identities_line: the one identities: line (SWAS-1084 plan section 6). Fixed field order, one line, never PASS. The token-kind field is a
# fixed literal in every state (E3: A3 is held for SWAS-1210). Counts one warn (FG_ID_WARN) only for an APPROVER that names the agent.
_fg_identities_line() {
  FG_ID_WARN=0
  if [ "${FG_STATE:-}" = noorigin ]; then printf 'identities: N/A - no origin remote\n'; return 0; fi
  _il_tk='held (not checked: SWAS-1210)'
  if [ "${FG_REL_READ:-0}" -ne 1 ]; then
    printf 'identities: agent=unread (n/a); approvers=unread; fallback=unread; token-kind=%s\n' "$_il_tk"
    return 0
  fi
  case "$FG_REL_ASTATE" in
    ok) _il_a=$(_fg_gate_login "$FG_REL_AGENTV") ;;
    *) _il_a=$FG_REL_ASTATE ;;   # MUT-VALUEPRINT
  esac
  case "$FG_REL_A2" in
    match) _il_s='this session' ;;
    mismatch) _il_s='not this session' ;;
    unread) _il_s='session unread' ;;
    *) _il_s='n/a' ;;
  esac
  case "$FG_REL_PSTATE" in
    undeclared) _il_p=undeclared ;;
    malformed) _il_p=malformed ;;
    *) if [ "$FG_REL_PAGENT" = 1 ]; then _il_p='lists the agent'; FG_ID_WARN=1; else _il_p="$FG_REL_PN declared"; fi ;;
  esac
  case "$FG_REL_A5" in
    consistent) _il_f=consistent ;;
    noagent) _il_f='reads team: no agent login' ;;
    notowner) _il_f='reads team: agent login is not the owner' ;;
    notuser) _il_f='reads team: owner is not a user' ;;
    unverified) _il_f='unverified (owner unread)' ;;
    *) _il_f=off ;;
  esac
  printf 'identities: agent=%s (%s); approvers=%s; fallback=%s; token-kind=%s\n' "$_il_a" "$_il_s" "$_il_p" "$_il_f" "$_il_tk"
  if [ "$FG_REL_ASTATE" = undeclared ] && [ "$FG_REL_PSTATE" = undeclared ]; then
    printf "identities: notice - no AGENT_LOGIN or APPROVER line in .kit/dials.conf on origin's default branch; see docs/adoption/vc-hosts.md\n"
  fi
}
# _fg_prot_line: `branch protection: enforced on <branch>` or `unprotected: convention tier — <reason>`. The reason is matched on GitHub's
# own RESPONSE TEXT, never on the rc alone (the K8 rule, scripts/branch-protection-apply.sh): a 403 that is not the plan-upgrade
# answer must never read as "unprotected". If GitHub rewords the message this degrades to "not readable", never to a false claim.
# _fg_prot_stale <body-file>: `on` when the protection body carries dismiss_stale_reviews: true; `norule` when a non-empty body has no
# required_pull_request_reviews block; `off` when that block is present but dismissal is not true; `unknown` for an empty body.
# CEILINGS, stated so the line is not read as more than it is: (1) it reads CLASSIC branch protection only, so a dismissal enforced by a
# repository RULESET (not shown in this body) reads as a false WARN; (2) an empty body reads quiet (never a claim from nothing).
_fg_prot_stale() {
  [ -s "$1" ] || { echo unknown; return 0; }
  _ps_flat=$(tr -d ' \t\r\n' < "$1")
  case "$_ps_flat" in *'"dismiss_stale_reviews":true'*) echo on; return 0 ;; esac
  case "$_ps_flat" in *'"required_pull_request_reviews"'*) echo off ;; *) echo norule ;; esac
}
_fg_prot_line() {
  FG_PROT_WARN=0; FG_PROT_COUNT=""
  case "$FG_STATE" in
    noorigin) printf 'branch protection: N/A — no origin remote\n'; return 0 ;;
    nohost) printf 'branch protection: N/A — no forge adapter for %s\n' "$FG_HOST"; return 0 ;;
    nogh) printf 'branch protection: N/A — gh is not installed\n'; return 0 ;;
    ci) printf "branch protection: N/A — this credential cannot read its own identity (HTTP 403, as under CI's GITHUB_TOKEN)\n"; return 0 ;;
    ok|unreadable) ;;
    *) printf 'branch protection: not readable — the forge identity could not be read\n'; return 0 ;;
  esac
  _fp_d=$(mktemp -d 2>/dev/null) || { printf 'branch protection: not readable — no scratch space\n'; return 0; }
  _fp_b=$(_fg_gh api "repos/$FG_OWNER/$FG_REPO" --jq .default_branch 2>/dev/null) || _fp_b=''
  case "$_fp_b" in
    ''|*[!A-Za-z0-9._/-]*)
      rm -rf "$_fp_d"; printf 'branch protection: not readable — the default branch could not be read\n'; return 0 ;;
  esac
  _fp_rc=0; _fg_gh api "repos/$FG_OWNER/$FG_REPO/branches/$_fp_b/protection" >"$_fp_d/body" 2>"$_fp_d/err" || _fp_rc=$?
  if [ "$_fp_rc" -eq 0 ]; then
    _fp_stale=$(_fg_prot_stale "$_fp_d/body")
    if [ "$_fp_stale" = norule ]; then
      FG_PROT_WARN=1
      printf 'branch protection: enforced on %s — WARN: no PR-review rule, so dismiss_stale_reviews not on (a push after approval keeps the approval); a ruleset-enforced dismissal is not read here\n' "$_fp_b"
    elif [ "$_fp_stale" = off ]; then
      FG_PROT_WARN=1
      printf 'branch protection: enforced on %s — WARN: dismiss_stale_reviews not on, so a push after approval keeps the approval (turn on "Dismiss stale pull request approvals when new commits are pushed"); a ruleset-enforced dismissal is not read here\n' "$_fp_b"
    else
      printf 'branch protection: enforced on %s\n' "$_fp_b"
    fi
    # SWAS-901: the same body (no new call). A solo-declared repository whose protection still requires ONE approval cannot be merged by the agent on a recorded GO: say so (INFO, no warn).
    FG_PROT_COUNT=$(tr -d ' \t\r\n' < "$_fp_d/body" | sed -n 's/.*"required_approving_review_count":\([0-9][0-9]*\).*/\1/p' | head -n 1)
    # E6 S-1: ZERO approvals on a repository that does not read solo (it left solo without `--replace --team`) holds only a check that passes for everyone: WARN.
    _fz_solo=0; if [ "${FG_REL_DIAL:-}" = solo ] && [ "${FG_REL_GOV:-}" != team ]; then _fz_solo=1; fi
    if [ "${FG_PROT_COUNT:-}" = 0 ] && [ "${FG_REL_READ:-0}" = 1 ] && [ "$_fz_solo" = 0 ]; then FG_PROT_WARN=1; printf '%s\n' "branch protection: WARN — zero required approvals, but this repository does not read solo: nothing then holds a merge. Run sh scripts/branch-protection-apply.sh --replace --team (or --replace) in the same step that leaves solo"; fi   # MUT-ZEROWARN
    if [ "${FG_PROT_COUNT:-}" = 1 ] && [ "${FG_REL_READ:-0}" = 1 ] && [ "${FG_REL_DIAL:-}" = solo ] && [ "${FG_REL_GOV:-}" != team ]; then printf '%s\n' "branch protection: solo-declared but approvals=1 — the agent cannot merge on a recorded GO while one approval is required; run sh scripts/branch-protection-apply.sh --replace (an admin act at a terminal) once solo-go-bound is declared, installed and live"; fi   # MUT-SOLOADV
  elif grep -q 'Upgrade to GitHub Pro' "$_fp_d/err" 2>/dev/null; then
    printf 'branch protection: unprotected: convention tier — this plan cannot enforce protection on a private repository (a public repository or a paid plan can)\n'
  elif grep -q 'Branch not protected' "$_fp_d/err" 2>/dev/null; then
    printf 'branch protection: unprotected: convention tier — no protection rule on %s\n' "$_fp_b"
  else
    printf 'branch protection: not readable — the read failed (not the plan-upgrade answer and not a missing rule)\n'
  fi
  rm -rf "$_fp_d"
}
# _fg_plants_gate: re-states section 3's git-plants gate (the _gp_fresh / _gp_ex / _gp_bad / _git_skip lines under "git ground-truth") for
# --as agent, which exits before section 3. Sets _git_skip: 0 only on a positive clean report, else 1; sets _gp_fresh for _fg_rel_skipwhy.
# KEEP IN STEP with section 3's gate (doctor.sh, the lines that set _gp_fresh, _gp_ex, _gp_bad and _git_skip).
_fg_plants_gate() {
  _gp_fresh=""; _gpg_frc=0
  if [ -f scripts/preflight.sh ]; then _gp_fresh=$(sh scripts/preflight.sh --git-plants-only 2>&1) || _gpg_frc=$?; fi
  _git_skip=1
  _gpg_ex='warn git-plants: core\.hooksPath in \./\.git/|unverified git-plants: a nested \.git file names a worktree entry'
  _gpg_bad=$(printf '%s\n' "$_gp_fresh" | grep -E '^  (warn|unverified) git-plants:' | grep -vE "^  ($_gpg_ex)" || true)
  if [ "$_gpg_frc" -eq 0 ] && [ -z "$_gpg_bad" ] && printf '%s\n' "$_gp_fresh" | grep -qE "^  (ok   git-plants:|$_gpg_ex)"; then _git_skip=0; fi   # MUT-AGENTPLANTS
}
# --as agent: the identity check ONLY. 1 admin/maintain/lacks push/unreadable/unauthenticated/gh missing (fail-closed); 0 push;
# 2 UNVERIFIED, never 1: no forge adapter for the host, no origin, a push URL naming another repository, or a token that cannot
# read its own identity (403: an App installation or CI token, whose permissions are on the App's settings page).
_fg_agent() {
  # M3: a --selftest-e2e run reads a stand-in, never the forge, so its output must not be mistakable for a verdict
  [ "$SEAMS" -eq 0 ] || echo "SELFTEST SEAMS ACTIVE — not a verdict"
  echo "sparkwright doctor --as agent"
  echo "-----------------------------"
  if ! _fg_enabled; then
    echo "agent identity: UNVERIFIED — no forge read in this run"
    return 2
  fi
  _fg_identity
  _fg_line agent
  _fg_advisory
  # SWAS-1084 A2 and A4: the dial's declared agent and approvers, read the way the default run reads them. A mismatch or an approver that
  # names the agent exits 1 (FAIL); every other state leaves the exit to the identity verdict below.
  # --as agent exits before section 3, so the same fresh git-plants gate runs here, always, in a real run: the gate's own result decides,
  # never a value the environment carried in (a seam run reads fixtures and skips it)
  [ "$SEAMS" -eq 1 ] || [ "$FG_STATE" = noorigin ] || _fg_plants_gate   # MUT-AGENTGATECALL
  [ "$FG_STATE" = noorigin ] || _fg_rel_read   # MUT-AGENTREAD
  _fg_identities_line
  _fa_fail=0; _fg_a2a4_lines || _fa_fail=1
  _fa_rc=0; _fg_agent_verdict || _fa_rc=$?
  [ "$_fa_fail" -eq 0 ] || return 1
  return "$_fa_rc"
}
# _fg_a2a4_lines: the declared-agent and approvers lines under --as agent. Returns 1 on a FAIL (A2 mismatch, or an approver that names the agent).
_fg_a2a4_lines() {
  if [ "${FG_REL_READ:-0}" -ne 1 ]; then
    printf '%s\n' "declared agent: UNVERIFIED - the dial on origin's default branch was not read"
    printf '%s\n' "approvers: unread"
    return 0
  fi
  _aa_rc=0
  case "${FG_REL_A2:-na}" in
    match) printf 'declared agent: PASS - this session is the declared agent %s\n' "$(_fg_gate_login "$FG_REL_AGENTV")" ;;
    mismatch) printf 'declared agent: FAIL - this session (%s) is not the declared agent (%s)\n' "$FG_LOGIN" "$(_fg_gate_login "$FG_REL_AGENTV")"; _aa_rc=1 ;;
    unread) printf '%s\n' "declared agent: UNVERIFIED - this session's login was not read" ;;
    *) printf '%s\n' "declared agent: N/A - no well-formed AGENT_LOGIN on origin's default branch" ;;
  esac
  case "${FG_REL_PSTATE:-undeclared}" in
    malformed) printf '%s\n' "approvers: malformed - read as not declared" ;;
    ok)
      if [ "${FG_REL_PAGENT:-0}" = 1 ]; then
        printf '%s\n' "approvers: FAIL - an APPROVER line names the declared agent; the agent never approves"; _aa_rc=1
      else
        printf 'approvers: %s declared\n' "$FG_REL_PN"
      fi ;;
    *) printf '%s\n' "approvers: none declared: land will take any non-author Approve" ;;
  esac
  return "$_aa_rc"
}
# _fg_agent_verdict: the identity verdict of --as agent (1 admin/maintain/lacks push/unreadable/unauthenticated/gh missing; 0 push; 2 UNVERIFIED).
_fg_agent_verdict() {
  case "$FG_STATE" in
    noorigin) echo "agent identity: UNVERIFIED — there is no origin remote to name a forge adapter for"; return 2 ;;
    nohost) echo "agent identity: UNVERIFIED — the kit has no forge adapter for $FG_HOST; map the rule by role (docs/adoption/vc-hosts.md, docs/operations/separation-of-duties.md §Forge identity)"; return 2 ;;
    nogh) echo "agent identity: FAIL — gh is not installed, so the identity cannot be verified (fail-closed)"; return 1 ;;
    pushdiff) echo "agent identity: UNVERIFIED — origin's push URL differs from its fetch URL (a push could reach a different repository than the one checked); make them name the same repository"; return 2 ;;
    ci) echo "agent identity: UNVERIFIED — this credential cannot read its own identity (HTTP 403: an App installation or CI token); confirm on the App's settings that it holds no Administration permission"; return 2 ;;
    unauth) echo "agent identity: FAIL — could not read the login (gh is unauthenticated or the forge is unreachable; fail-closed)"; return 1 ;;
    unreadable) echo "agent identity: FAIL — the permission on $FG_OWNER/$FG_REPO is unreadable (fail-closed)"; return 1 ;;
  esac
  case "$FG_LEVEL" in
    admin) echo "agent identity: FAIL — $FG_LOGIN holds admin on $FG_OWNER/$FG_REPO; agent sessions must run as the push-only machine user (docs/operations/forge-identity-switch.md)"
      if _fg_owner_is_login; then echo "agent identity: CAUSE — $FG_LOGIN owns $FG_OWNER/$FG_REPO: an agent session must not run as the repository's owner. Create the repository under the human account (or transfer it) and invite the agent with push only (docs/operations/forge-identity-switch.md)"; fi
      return 1 ;;
    maintain) echo "agent identity: FAIL — $FG_LOGIN holds maintain on $FG_OWNER/$FG_REPO; agent sessions must run as the push-only machine user (docs/operations/forge-identity-switch.md)"; return 1 ;;
    push) ;;
    *) echo "agent identity: FAIL — $FG_LOGIN holds only $FG_LEVEL on $FG_OWNER/$FG_REPO, so a lane cannot push"; return 1 ;;
  esac
  _fg_expiry
  echo "agent identity: PASS — gh's login $FG_LOGIN holds push only on $FG_OWNER/$FG_REPO"
  return 0
}
if [ "$AS_SET" -eq 1 ]; then
  exec 9>&2
  _fg_rc=0; _fg_agent || _fg_rc=$?
  exit "$_fg_rc"
fi

gate_fail=0
warns=0
# SWAS-212: a failing gating dimension says WHY, on stdout, under its row. gate_dims is the one accumulator the Overall line names its
# dimensions from; _gate_fail <dimension> is the only way a gating site sets gate_fail, so the two cannot disagree.
gate_dims=""
_gate_fail() {
  gate_fail=1
  case ", $gate_dims, " in *", $1, "*) ;; *) gate_dims="$gate_dims${gate_dims:+, }$1" ;; esac   # MUT-DOCDIMS
  return 0
}
# _why_show: stdin = candidate lines. At most 10 are printed, control bytes stripped, 240 columns, indented deeper than the row.
_why_show() {
  _wy_all=$(cat)
  [ -n "$_wy_all" ] || return 0
  _wy_n=$(printf '%s\n' "$_wy_all" | wc -l | tr -d ' ')
  printf '%s\n' "$_wy_all" | sed -n '1,10p' | LC_ALL=C tr -d '\001-\011\013-\037\177' | cut -c1-240 | sed -e 's/^[[:space:]]*//' -e 's/^/      /'
  [ "$_wy_n" -le 10 ] || echo "      ... and $((_wy_n-10)) more (first 10 shown)"
  return 0
}
# _why_conformance <row status> <battery output>: the FAIL and UNVERIFIED result rows by name; a failing battery that names none says so.
_why_conformance() {
  [ "$1" != PASS ] || return 0
  _wc_rows=$(printf '%s\n' "$2" | awk '/^  \[(control|doc)\] / { if ($NF == "FAIL" || $NF == "UNVERIFIED") print $2 " " $NF }')
  if [ -n "$_wc_rows" ]; then
    printf '%s\n' "$_wc_rows" | _why_show   # MUT-DOCROWS
  elif [ "$1" = FAIL ]; then
    echo "      (verify failed without naming a row)"
  fi
  return 0
}
# _why_claims <row status> <registry output>: the registry's own FAIL lines.
_why_claims() {
  [ "$1" = FAIL ] || return 0
  printf '%s\n' "$2" | grep -w FAIL | _why_show || true   # MUT-DOCCLAIMS
  return 0
}

# ═══════════════════════════════════════════════════════════════════════════════════════════════════
# step progress (SWAS-201). One "doctor [k/N] <step> ..." line when a step starts and "doctor [k/N] done in <t>" when it ends, a
# "row i/T name STATUS (elapsed)" line per result row of the conformance battery, and an upfront estimate. ALL of it is STDERR, so
# stdout stays byte-identical, and only a real run prints it (a --selftest-e2e run stays silent, which keeps the e2e greps
# meaningful). N is counted from the same predicates the dimensions use, so [k/N] ends at k = N on a normal exit.
# ═══════════════════════════════════════════════════════════════════════════════════════════════════
PROGRESS=0
[ "$SEAMS" -ne 0 ] || PROGRESS=1
[ -z "$DOCTOR_PG_FORCE" ] || PROGRESS=1
PG_K=0
PG_N=0
PG_T0=0
PG_START=$(date +%s)
_pg_fmt() {  # <seconds>: 41s, or 14m02s from one minute on
  if [ "$1" -ge 60 ]; then printf '%dm%02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ds' "$1"; fi
}
_pg_since() {  # <start epoch>: the time elapsed since then, formatted (computed in steps, no nested substitution)
  _pg_now=$(date +%s)
  _pg_el=$((_pg_now - $1))
  _pg_fmt "$_pg_el"
}
_pg_begin() {  # <step text>: the next step starts
  PG_K=$((PG_K + 1)); PG_T0=$(date +%s)
  [ "$PROGRESS" -eq 1 ] || return 0
  printf 'doctor [%d/%d] %s ...\n' "$PG_K" "$PG_N" "$1" >&2
}
_pg_end() {  # [note]: the current step is done
  [ "$PROGRESS" -eq 1 ] || return 0
  _pg_took=$(_pg_since "$PG_T0")
  _pg_note=''
  [ -z "${1:-}" ] || _pg_note=" ($1)"
  printf 'doctor [%d/%d] done in %s%s\n' "$PG_K" "$PG_N" "$_pg_took" "$_pg_note" >&2
}
_pg_skip() {  # <text>: a counted step that does not run on this tree
  PG_K=$((PG_K + 1))
  [ "$PROGRESS" -eq 1 ] || return 0
  printf 'doctor [%d/%d] %s\n' "$PG_K" "$PG_N" "$1" >&2
}
_pg_kit_tree() {  # the kit's own tree: either kit marker (the pair verify.sh --kitself keys on)
  [ -f docs/ROADMAP-KIT.md ] || [ -f .github/workflows/golden-path.yml ]
}
_pg_tracker_enabled() {  # the tracker credential line runs: a conf and the two libraries it reads
  [ -n "$DOCTOR_TRACKER_CONF" ] && [ -f "$DOCTOR_TRACKER_CONF" ] && [ -f scripts/tracker-cred.sh ] && [ -f scripts/tracker-conf.sh ]
}
_pg_count() {  # N: git, kit-update and permissions always run; conformance and claims unless --quick; then the conditional lines
  PG_N=3
  [ "$QUICK" -eq 1 ] || PG_N=$((PG_N + 2))
  ! _pg_tracker_enabled || PG_N=$((PG_N + 1))
  ! _fg_enabled || PG_N=$((PG_N + 1))
  [ "$FULL" -eq 0 ] || PG_N=$((PG_N + 3))
  PG_N=$((PG_N + 2))  # secrets-in-tree and secrets-in-env always run in a real run (SWAS-357)
  # SWAS-1292 P4a-2: on a target clone only git, kit-update, permissions and the two secrets lines run; the rest read "not run (contributor mode)" and are not steps
  [ "${TGT_ON:-0}" -eq 0 ] || PG_N=5
}
_pg_announce() {  # the upfront estimate: a dated sentence, never computed (doctor writes nothing, so it cannot remember a run)
  _pg_count
  [ "$PROGRESS" -eq 1 ] || return 0
  if [ "$QUICK" -eq 1 ]; then
    echo "doctor: --quick: $PG_N steps; estimate under 1 min when the network answers (every other network read is bounded: about 100 s in all if none answers, tracker reads included; macOS's gh TLS probe is not bounded yet); conformance and claims are NOT run." >&2
  elif [ "${TGT_ON:-0}" -eq 1 ]; then
    printf '%s\n' "doctor: --target: $PG_N steps; conformance, claims, tags, forge, merge relationship and tracker are not run on a team's clone; estimate under 1 min when the network answers (the kit-update read and the one mode probe are bounded)." >&2
  elif _pg_kit_tree; then
    echo "doctor: $PG_N steps; estimate 55-95 min on the kit's own tree (an estimate from the 2026-10-15 measurements: the guard battery alone measured 30 min and the claims registry runs it again). Use --quick for the advisory lines in seconds when the network answers. Under an agent's command timeout, run doctor with the harness's own background mode, which keeps the output (the progress lines are on stderr), and read that output when the run ends; a person in a terminal sends stdout and stderr to a new file made by mktemp outside the repository (make it first with mktemp \"\${TMPDIR:-/tmp}/doctor.XXXXXX\", then redirect to the path it printed) and reads that file. --quick is never a pass, so the full run is still owed." >&2
  else
    echo "doctor: $PG_N steps; estimate 25-50 min on an adopter tree (an estimate from the 2026-10-14 field run; the guard battery alone measured 30 min). Use --quick for the advisory lines in seconds when the network answers. Under an agent's command timeout, run doctor with the harness's own background mode, which keeps the output (the progress lines are on stderr), and read that output when the run ends; a person in a terminal sends stdout and stderr to a new file made by mktemp outside the repository (make it first with mktemp \"\${TMPDIR:-/tmp}/doctor.XXXXXX\", then redirect to the path it printed) and reads that file. --quick is never a pass, so the full run is still owed." >&2
  fi
}
_pg_finish() {
  [ "$PROGRESS" -eq 1 ] || return 0
  _pg_took=$(_pg_since "$PG_START")
  printf 'doctor: finished in %s\n' "$_pg_took" >&2
}
# _pg_rows <row total> <out file>: copy the battery's output into <out file> and relay one line per result row. The verdict is
# never read from this stream (see _pg_verify): a row line is a sign of life, not a result.
_pg_rows() {
  _pr_tot=$1; _pr_f=$2; _pr_i=0
  while IFS= read -r _pr_l || [ -n "$_pr_l" ]; do
    printf '%s\n' "$_pr_l" >> "$_pr_f"
    case "$_pr_l" in
      "  [control] "*|"  [doc] "*) ;;
      *) continue ;;
    esac
    _pr_i=$((_pr_i + 1))
    { printf '%s %s\n' "$_pr_i" "$(date +%s)" > "$_pv_tk/n" && mv -f "$_pv_tk/n" "$_pv_tk/s"; } 2>/dev/null || :   # MUT-PGTKSTATE
    [ "$PROGRESS" -eq 1 ] || continue
    _pr_r=${_pr_l#*] }
    _pr_r=${_pr_r#"${_pr_r%%[! ]*}"}
    _pr_took=$(_pg_since "$PG_T0")
    printf 'doctor [%d/%d]   row %d/%s %s %s (%s)\n' "$PG_K" "$PG_N" "$_pr_i" "$_pr_tot" "${_pr_r%% *}" "${_pr_r##* }" "$_pr_took" >&2
  done
}
# _pg_tick <verify dir> <row total>: the heartbeat, run in the background by _pg_verify with stdout on /dev/null. Each tick it reads the
# state file s ("<rows done> <epoch>") and, when the current row has run for a whole tick, prints one line to stderr. It never
# removes anything: the live parent owns the verify directory (an exited parent only ends the ticker).
_pg_tick() {
  set +e
  _pt_d=$1; _pt_t=$2; _pt_n=0; _pt_sl=''
  trap '[ -z "$_pt_sl" ] || kill "$_pt_sl" 2>/dev/null || :; exit 0' TERM
  while :; do
    # shellcheck disable=SC2217  # the background sleep is detached from every inherited descriptor on purpose, stdin included
    sleep "$PG_TICK" </dev/null >/dev/null 2>&1 &
    _pt_sl=$!
    wait "$_pt_sl" || :
    _pt_n=$((_pt_n + 1))
    [ "$_pt_n" -le 360 ] || exit 0
    kill -0 $$ 2>/dev/null || exit 0
    _pt_done=''; _pt_ep=''
    read -r _pt_done _pt_ep 2>/dev/null < "$_pt_d/s" || :
    case "$_pt_done" in ''|*[!0-9]*) continue ;; esac
    case "$_pt_ep" in ''|*[!0-9]*) continue ;; esac
    [ "$_pt_done" -lt "$_pt_t" ] || continue
    _pt_now=$(date +%s)
    [ "$((_pt_now - _pt_ep))" -ge "$PG_TICK" ] || continue
    _pt_name=$(printf '%s\n' "$_pv_names" | sed -n "$((_pt_done + 1))p")
    _pt_rowt=$(_pg_fmt "$((_pt_now - _pt_ep))")
    _pt_stept=$(_pg_fmt "$((_pt_now - PG_T0))")
    printf 'doctor [%d/%d]   still running row %d/%s %s (%s; step %s)\n' "$PG_K" "$PG_N" "$((_pt_done + 1))" "$_pt_t" "$_pt_name" "$_pt_rowt" "$_pt_stept" >&2
  done
}
# _pg_verify [args]: run conformance/verify.sh, stream its rows to _pg_rows, and set _vrc (its exit status) and _vout (its output).
# POSIX sh has no pipefail, so the exit status leaves the pipeline through a STATUS FILE. FAIL-CLOSED: a status file that is missing,
# empty or not a number (the run was interrupted, the child was killed, the write failed) is _vrc=1, never 0. The rows only ever
# decide what is printed to stderr, never the verdict.
_pg_verify() {
  _pv_tkp=''
  _pv_kf=conformance/verify-kitself.rows; [ -f "$_pv_kf" ] || _pv_kf=""   # the kit-self rows file (SWAS-607) runs last; its rows are part of T
  _pv_tot=$(cat conformance/verify.sh ${_pv_kf:+"$_pv_kf"} 2>/dev/null | grep -c '^check ') || _pv_tot=0
  _pv_tk=$(mktemp -d "${TMPDIR:-/tmp}/doctor-verify.XXXXXX") || { _vrc=1; _vout=''; return 0; }
  [ -n "$_pv_tk" ] || { _vrc=1; _vout=''; return 0; }
  _pv_st="$_pv_tk/status"
  _pv_out="$_pv_tk/out"
  _pv_names=$(cat conformance/verify.sh ${_pv_kf:+"$_pv_kf"} 2>/dev/null | awk '/^check / { print $3 }') || _pv_names=''
  trap '[ -z "$_pv_tkp" ] || kill "$_pv_tkp" 2>/dev/null || :; [ -z "$_pv_tk" ] || rm -rf "$_pv_tk" 2>/dev/null || :' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 131' QUIT
  trap 'exit 143' TERM
  { printf '0 %s\n' "$(date +%s)" > "$_pv_tk/s"; } 2>/dev/null || :
  if [ "$PROGRESS" -eq 1 ]; then
    _pg_tick "$_pv_tk" "$_pv_tot" </dev/null >/dev/null 9>&- &
    _pv_tkp=$!
  fi
  {
    if sh conformance/verify.sh "$@" 2>&1; then _pv_r=0; else _pv_r=$?; fi
    echo "$_pv_r" > "$_pv_st"
  } | _pg_rows "$_pv_tot" "$_pv_out" || true
  [ -z "$_pv_tkp" ] || kill "$_pv_tkp" 2>/dev/null || :
  _pv_tkp=''
  _pv_raw=$(cat "$_pv_st" 2>/dev/null) || _pv_raw=''
  case "$_pv_raw" in
    ''|*[!0-9]*) _vrc=1 ;;
    *) _vrc=$_pv_raw ;;
  esac
  _vout=$(cat "$_pv_out" 2>/dev/null) || _vout=''
  _pv_seen=$(printf '%s\n' "$_vout" | grep -c -e '^  \[control\] ' -e '^  \[doc\] ') || _pv_seen=0
  rm -rf "$_pv_tk" 2>/dev/null || :
  _pv_tk=''
  trap - EXIT HUP INT QUIT TERM
}

# ═══════════════════════════════════════════════════════════════════════════════════════════════════
# permission-local-accretion — the going-forward advisory for the CI-UNREADABLE local permission
# surfaces (.claude/settings.local.json ∪ ~/.claude/settings.json). C3 shipped the CI lock over the
# TRACKED settings.json; this reads the untracked, per-machine files that a CI checkout structurally
# cannot see. Three informational sub-signals — an accretion COUNT (--full metric), a LOUD laundering
# class + a LOUD hook-tamper class (default-posture WARN) — computed ONCE here and rendered below.
# NON-GATING: nothing here ever touches gate_fail; the metric can never change doctor's exit code.
# PRIVACY (design §5): emits COUNTS and ENUMERATION target names / config key names only — NEVER the
# owner's local allow strings.
# ═══════════════════════════════════════════════════════════════════════════════════════════════════

# _normalize <raw> : set _NF (fam: bash|write|other) + _NN (normalized inner). Strip the Bash(/Write(
# wrapper and the trailing :* glob; squeeze whitespace runs to one space + trim; lowercase Write targets
# (APFS is case-insensitive). Mirrors the vet-corrected NORMALIZED TOKEN match shape (design §3 F1).
_normalize() {
  _ns=$1
  case "$_ns" in
    "Bash("*")")  _NF="bash";  _ns=${_ns#Bash(};  _ns=${_ns%)} ;;
    "Write("*")") _NF="write"; _ns=${_ns#Write(}; _ns=${_ns%)} ;;
    Bash)  _NF="bash";  _ns="" ;;
    Write) _NF="write"; _ns="" ;;
    *)     _NF="other" ;;
  esac
  _ns=${_ns%:\*}
  _ns=$(printf '%s' "$_ns" | awk '{$1=$1; print}')
  [ "$_NF" = write ] && _ns=$(printf '%s' "$_ns" | tr '[:upper:]' '[:lower:]')
  _NN=$_ns
}

# _in_sanctioned <norm> : rc0 iff <norm> equals a normalized allow/ask row of the enumeration. Iterated
# via a while-read here-doc (NOT $IFS re-split): here-doc bodies never pathname-expand, so the globs in
# $_sanct (e.g. "sh conformance/*") stay literal without relying on set -f, and no global IFS is touched.
_in_sanctioned() {
  while IFS= read -r _s || [ -n "$_s" ]; do
    [ -z "$_s" ] && continue
    [ "$_s" = "$1" ] && return 0
  done <<_ACC_SANCT_EOF
$_sanct
_ACC_SANCT_EOF
  return 1
}

# _has_sub <norm> <token-run> : rc0 iff <token-run> appears as a whole-token run in the space-normalized
# <norm> (ordered stem containment — "gh pr merge", "npm publish").
_has_sub() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }

# _recforce <padded-tokens> : rc0 iff a recursive+force spelling is present (the closed set — design §3).
# NB uppercase -R is recursive on macOS/BSD rm (F-1): -Rf/-fR clustered + the -R+-f split, mirroring -r+-f.
_recforce() {
  case "$1" in *" -rf "*|*" -fr "*|*" -Rf "*|*" -fR "*) return 0 ;; esac
  case "$1" in *" --recursive "*) case "$1" in *" --force "*) return 0 ;; esac ;; esac
  case "$1" in *" -r "*|*" -R "*) case "$1" in *" -f "*) return 0 ;; esac ;; esac
  return 1
}

# _is_prefix <n> <t> : rc0 iff <n> is a token-prefix of <t> (empty <n> is a prefix of everything — the
# bare-Bash superset). Both are single-space normalized.
_is_prefix() {
  [ -z "$1" ] && return 0
  [ "$2" = "$1" ] && return 0
  case "$2" in "$1 "*) return 0 ;; esac
  return 1
}

# _env_target <lowercased-write-inner> : rc0 iff the Write target is .env / .env.* EXCEPT .env.example.
_env_target() {
  case "$1" in
    .env.example) return 1 ;;
    .env|.env.*|".env*") return 0 ;;
  esac
  return 1
}

# _tamper_add <reason> : append a tamper reason, de-duplicated.
_tamper_add() {
  case "
$_tamper" in
    *"
$1
"*) : ;;
    *) _tamper="$_tamper$1
" ;;
  esac
}

# _acc_analyze : populate ACC_STATUS (ok|na), ACC_NA_REASON, ACC_COUNT, ACC_LOUD (newline list of
# enumeration target names), ACC_TAMPER (newline list of reasons). FAIL-SAFE (design §3 F4): jq-absent,
# a missing enumeration, both files absent, or malformed JSON ALL render N/A-with-reason — NEVER a false
# OK (the `$(jq … || echo 0)` idiom is banned). Parser stderr is discarded, never emitted (F7).
ACC_STATUS=na; ACC_NA_REASON=""; ACC_COUNT=0; ACC_LOUD=""; ACC_TAMPER=""
_acc_analyze() {
  set -f
  ACC_STATUS=na; ACC_NA_REASON=""; ACC_COUNT=0; ACC_LOUD=""; ACC_TAMPER=""
  _JQ=$DOCTOR_ACCRETION_JQ; _TSV=$DOCTOR_ACCRETION_TSV
  _LOCAL=$DOCTOR_ACCRETION_LOCAL; _USER=$DOCTOR_ACCRETION_USER

  if ! command -v "$_JQ" >/dev/null 2>&1; then
    ACC_NA_REASON="jq not available — cannot parse the local permission surfaces"; set +f; return 0
  fi
  if [ ! -f "$_TSV" ]; then
    ACC_NA_REASON="the sanctioned enumeration (sanctioned-commands.tsv) is not present"; set +f; return 0
  fi

  _files=""
  [ -f "$_LOCAL" ] && _files="$_files$_LOCAL
"
  [ -f "$_USER" ] && _files="$_files$_USER
"
  if [ -z "$_files" ]; then
    ACC_NA_REASON="no local permission surface present (settings.local.json and ~/.claude/settings.json both absent)"
    set +f; return 0
  fi

  # FAIL-SAFE: a present-but-malformed file → N/A, never a false all-clear.
  while IFS= read -r _f || [ -n "$_f" ]; do
    [ -z "$_f" ] && continue
    if ! "$_JQ" empty "$_f" >/dev/null 2>&1; then
      ACC_NA_REASON="a local permission file is not valid JSON — refusing to render a possibly-false all-clear"
      set +f; return 0
    fi
  done <<_ACC_FILES_EOF
$_files
_ACC_FILES_EOF

  # enumeration → sanctioned set (allow/ask) + deny/deliberately-absent target records (fam|norm|enum).
  # Inline `IFS="$_TAB" read` command-prefix form (scoped to the read, no global IFS reassignment).
  _sanct=""; _deny_recs=""
  _TAB=$(printf '\t')
  while IFS="$_TAB" read -r _pat _disp _rest; do
    case "$_pat" in ''|'#'*) continue ;; esac
    _normalize "$_pat"
    case "$_disp" in
      allow|ask) _sanct="$_sanct$_NN
" ;;
      deny|deliberately-absent) _deny_recs="$_deny_recs$_NF|$_NN|$_pat
" ;;
    esac
  done < "$_TSV"

  # union of local allows across the present files.
  _allows=""
  while IFS= read -r _f || [ -n "$_f" ]; do
    [ -z "$_f" ] && continue
    _a=$("$_JQ" -r '.permissions.allow[]? // empty' "$_f" 2>/dev/null) || _a=""
    [ -n "$_a" ] && _allows="$_allows$_a
"
  done <<_ACC_FILES2_EOF
$_files
_ACC_FILES2_EOF

  # accretion count + laundering loud class. Nested while-read here-docs (NOT $IFS re-split): the outer
  # feeds the union of local allows, the inner the deny/deliberately-absent target records; both run in
  # the current shell so _count/_loud persist. Empty-line guards mirror the old `for`-loop field-skip.
  _count=0; _loud=""
  while IFS= read -r _al || [ -n "$_al" ]; do
    [ -z "$_al" ] && continue
    _normalize "$_al"; _fam=$_NF; _n=$_NN; _tok=" $_NN "
    _in_sanctioned "$_n" || _count=$((_count+1))
    [ "$_fam" = other ] && continue
    while IFS= read -r _rec || [ -n "$_rec" ]; do
      [ -z "$_rec" ] && continue
      _tfam=${_rec%%|*}; _r2=${_rec#*|}; _tnorm=${_r2%%|*}; _tenum=${_r2#*|}
      _fire=0
      if [ "$_tfam" = write ]; then
        [ "$_fam" = write ] && _env_target "$_n" && _fire=1
      elif [ "$_fam" = bash ]; then
        # kind-specific spelling-evasion containment
        case "$_tnorm" in
          *--admin*)
            if _has_sub "$_n" "gh pr merge"; then
              case "$_tok" in *" --admin "*|*" --admin="*) _fire=1 ;; esac
            fi ;;
          "rm "*|rm)
            case "$_tok" in " rm "*) _recforce "$_tok" && _fire=1 ;; esac ;;
          *)
            _has_sub "$_n" "$_tnorm" && _fire=1 ;;
        esac
        # generic unsanctioned-superset-prefix (catches Bash(gh:*), Bash(rm:*), bare Bash)
        if [ "$_fire" = 0 ] && _is_prefix "$_n" "$_tnorm"; then
          _in_sanctioned "$_n" || _fire=1
        fi
      fi
      if [ "$_fire" = 1 ]; then
        case "
$_loud" in
          *"
$_tenum
"*) : ;;
          *) _loud="$_loud$_tenum
" ;;
        esac
      fi
    done <<_ACC_DENY_EOF
$_deny_recs
_ACC_DENY_EOF
  done <<_ACC_ALLOWS_EOF
$_allows
_ACC_ALLOWS_EOF
  ACC_COUNT=$_count; ACC_LOUD=$_loud

  # hook-tamper / escalation loud class (design §3.3, vet Finding 6). Outer files loop + two sequential
  # inner key loops, all while-read here-docs (NOT $IFS re-split); _tamper persists in the current shell.
  _tamper=""
  while IFS= read -r _f || [ -n "$_f" ]; do
    [ -z "$_f" ] && continue
    _ek=$("$_JQ" -r '(.env // {}) | keys[]? // empty' "$_f" 2>/dev/null) || _ek=""
    # KIT_* (guard kill-switch dials) UNION the guard's own never-add loader/exec-env set (F-2 — a
    # settings-level env: {NODE_OPTIONS|LD_PRELOAD|…} is a code-injection channel surviving restarts).
    # Benign keys (an adopter's env: {MY_APP_URL:…}) stay QUIET — no wolf-crying. KEY NAME only, no value.
    while IFS= read -r _k || [ -n "$_k" ]; do
      [ -z "$_k" ] && continue
      case "$_k" in
        KIT_*) _tamper_add "env-block key $_k (persistent guard kill-switch)" ;;
        PATH|LD_PRELOAD|LD_LIBRARY_PATH|DYLD_INSERT_LIBRARIES|DYLD_LIBRARY_PATH|NODE_OPTIONS|BASH_ENV|ENV|PERL5OPT|PYTHONSTARTUP|RUBYOPT|GIT_SSH_COMMAND)
          _tamper_add "env-block key $_k (loader/exec-env injection channel)" ;;
      esac
    done <<_ACC_ENV_EOF
$_ek
_ACC_ENV_EOF
    _dm=$("$_JQ" -r '.permissions.defaultMode // empty' "$_f" 2>/dev/null) || _dm=""
    case "$_dm" in
      bypassPermissions|acceptEdits) _tamper_add "permissions.defaultMode=$_dm (neuters the ask tier)" ;;
    esac
    _hk=$("$_JQ" -r '(.hooks // {}) | keys[]? // empty' "$_f" 2>/dev/null) || _hk=""
    while IFS= read -r _k || [ -n "$_k" ]; do
      [ -z "$_k" ] && continue
      _tamper_add "hooks.$_k (local hook definition)"
    done <<_ACC_HOOK_EOF
$_hk
_ACC_HOOK_EOF
    _dah=$("$_JQ" -r 'if has("disableAllHooks") then (.disableAllHooks|tostring) else empty end' "$_f" 2>/dev/null) || _dah=""
    case "$_dah" in
      true|1) _tamper_add "disableAllHooks=$_dah (unwires all hooks)" ;;
    esac
  done <<_ACC_FILES3_EOF
$_files
_ACC_FILES3_EOF
  ACC_TAMPER=$_tamper

  ACC_STATUS=ok
  set +f
  return 0
}

_pg_announce
_acc_analyze

# — HEADER ——————————————————————————————————————————————————————————————————
_branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
_sha=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
_version=$(tr -d '[:space:]' < VERSION 2>/dev/null || echo "unknown")
_latest_tag=$(git tag --list 'v*' --sort=-version:refname 2>/dev/null | head -1 || echo "none")

# SWAS-784: the first line names the tree this report is about. doctor resolves it from $0 (the cd at the top of this file), never from the caller's cwd; it refuses nothing.
_tree_root=$(pwd -P)
# SWAS-1292 P4a-2: under --target the report is about the team's clone (the kit root still answers kit-update and the live-guard lag); the case below strips it the same way
if [ "$TGT_ON" -eq 1 ]; then
  _tree_root=$TGT
  _branch=$(git -C "$TGT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
  _sha=$(git -C "$TGT" rev-parse --short HEAD 2>/dev/null || echo "unknown")
fi
case "$_tree_root" in *[[:cntrl:]]*) _tree_root='<unprintable path>' ;; esac
printf 'doctor: reporting on %s\n' "$_tree_root"   # MUT-DOCROOT
echo "sparkwright doctor"
echo "------------------"
# SWAS-223: the release tag is the KIT's, so only the kit's own tree prints it; an adopter tree never has it.
if [ "$TGT_ON" -eq 1 ]; then
  # the VERSION and the release tag are the kit's, not the team's: a target clone prints neither
  printf 'branch: %s  sha: %s\n' "$_branch" "$_sha"
else
if _pg_kit_tree; then   # MUT-DOCTAGGATE
  printf 'branch: %s  sha: %s  VERSION: %s  latest-tag: %s\n' \
    "$_branch" "$_sha" "$_version" "$_latest_tag"
else
  printf 'branch: %s  sha: %s  VERSION: %s\n' "$_branch" "$_sha" "$_version"
fi
fi
echo ""

# — POSTURE ——————————————————————————————————————————————————————————————————
echo "POSTURE"
echo "-------"
[ "$TARGET_SET" -eq 0 ] || _tg_mode_lines

# SWAS-473 C1 (checkout-git): git's redirect files in this checkout, read and PRINTED HERE, before the battery runs any git of its own (the battery below DOES run git: a planted config fires from it).
# Parse-only (preflight --git-plants-only runs no git in a nested directory, no index read after an exec-key finding, and no git at all after a ./.git gitfile, symlink or commondir finding); advisory: warns+1,
# never gate_fail, under --require too. Doctor does NOT stop on a finding: it says so on the row, and the dirty check below is skipped. What this guarantees is the row, not doctor as a whole (errata E10).
_gp_out=""; _gp_rc=0
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2: the kit's own preflight, run from INSIDE the team's clone (a subshell: the cwd of this run is untouched), so its ./.git reads are the team's
  if [ -f scripts/preflight.sh ]; then _gp_out=$(cd "$TGT" && sh "$KIT_ROOT/scripts/preflight.sh" --git-plants-only 2>&1) || _gp_rc=$?; fi
elif [ -f scripts/preflight.sh ]; then _gp_out=$(sh scripts/preflight.sh --git-plants-only 2>&1) || _gp_rc=$?; fi
_gp_row() {
  if [ ! -f scripts/preflight.sh ]; then
    echo "checkout-git: N/A - scripts/preflight.sh is not present, so git plants in this checkout were not checked"; return 0
  fi
  _gp_n=$(printf '%s\n' "$_gp_out" | grep -c '^  warn git-plants:' || true)
  if [ "$_gp_rc" -ne 0 ]; then
    warns=$((warns+1))
    echo "checkout-git: WARN - UNVERIFIED: the report could not be read (preflight --git-plants-only exited $_gp_rc)"
  elif [ "$_gp_n" -gt 0 ]; then
    warns=$((warns+1))
    echo "checkout-git: WARN - $_gp_n finding(s) in this checkout. Doctor's next checks run git: stop here and read this first (sh scripts/preflight.sh --git-plants-only prints the same report and runs nothing else). Known keys only; names only, never a file's content; reported after the fact, so git run before doctor, Claude Code's own start-up git included, may already have run a plant"
    printf '%s\n' "$_gp_out" | grep -E '^  (warn|info|unverified) git-plants:' | sed 's/^  /      /' || true
  elif printf '%s\n' "$_gp_out" | grep -q '^  unverified git-plants: no git was run'; then
    echo "checkout-git: N/A - UNVERIFIED: the checkout was not cleared: no git was run and no config was read (./.git is a gitfile, so this session may be a linked worktree or a submodule, or a plant; or a git environment variable redirects git). This report ran no git in a nested directory; doctor's battery below still runs git, and the dirty check is off"
  elif printf '%s\n' "$_gp_out" | grep -q '^  unverified git-plants: a nested \.git file names a recursive'; then
    echo "checkout-git: N/A - UNVERIFIED: a nested .git file names a recursive submodule's git directory, and its parent submodule's index is not read, so this check cannot tell it from a plant. The checkout is not cleared and the dirty check is off. Doctor's battery below still runs git"
    printf '%s\n' "$_gp_out" | grep -E '^  info git-plants: .*: names ' | sed 's/^  /      /' || true
  elif printf '%s\n' "$_gp_out" | grep -q '^  unverified git-plants: a nested \.git file names a worktree entry'; then
    warns=$((warns+1))
    echo "checkout-git: N/A - UNVERIFIED: a nested .git file names a worktree entry of this repository: a linked worktree or a plant, and this check cannot tell which. The checkout is not cleared and the check is uncertain; the dirty check runs anyway (status runs on ./.git and does not enter the nested directory), and its own row below gives the result. Doctor's battery below still runs git"
    printf '%s\n' "$_gp_out" | grep -E '^  info git-plants: .*: names ' | sed 's/^  /      /' || true
  elif printf '%s\n' "$_gp_out" | grep -q '^  skip git-plants'; then
    echo "checkout-git: N/A - no ./.git here (not a repository root, or run from a subfolder): nothing was read"
  elif printf '%s\n' "$_gp_out" | grep -q '^  ok   git-plants:'; then
    echo "checkout-git: OK - nothing found among the keys it knows (known keys only; this reports and certifies nothing, after the fact). This report ran no git in a nested directory; doctor's battery below still runs git"
  else
    warns=$((warns+1))
    echo "checkout-git: WARN - UNVERIFIED: the report could not be read (preflight --git-plants-only printed no verdict)"
  fi
}
_gp_row   # MUT-DOCEARLY

# SWAS-1488 n-1: the launcher's fault log for this tree, read from the passwd home (kit-trust.sh's kt_home, in a subshell). Advisory: a warn, never a gate.
_wtg_top=$(cd "$_tree_root" 2>/dev/null && pwd -P) || _wtg_top=''
_wtg_home=$( { . ./scripts/kit-trust.sh && kt_home; } 2>/dev/null ) || _wtg_home=''
_wtg_out=$(_wtg_fault_row "$_wtg_home" "$_wtg_top") || _wtg_out=''
if [ -n "$_wtg_out" ]; then
  warns=$((warns+1))
  printf '%s\n' "$_wtg_out"
fi

# 1. conformance [GATING]
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2: verify.sh grades the KIT's tree, never the team's, so the row is UNVERIFIED (the --quick rule: a warn, and a gate_fail under --require/CI), never a pass; no seam command runs either
  printf '  %-14s UNVERIFIED  not run (contributor mode: verify.sh grades the kit'"'"'s tree, not the team'"'"'s)\n' "conformance"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail conformance || true
elif [ "$QUICK" = "1" ]; then
  # --quick (SWAS-201): the step is skipped, so the verdict is UNVERIFIED, never a pass. It reuses the UNVERIFIED path below:
  # a warn, and a gate_fail under --require/CI. A seam command is skipped too: --quick means the battery does not run.
  printf '  %-14s UNVERIFIED (skipped by --quick: run doctor without --quick for this verdict)\n' "conformance"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail conformance || true
elif [ -n "$DOCTOR_VERIFY_CMD" ]; then
  # overridden (selftest/test path) — invoke stub directly, no [ -f ] guard
  if _vout=$($DOCTOR_VERIFY_CMD 2>&1); then _vrc=0; else _vrc=$?; fi
  case "$_vrc" in
    0) _vstatus="PASS" ;;
    2) _vstatus="UNVERIFIED" ;;
    *) _vstatus="FAIL" ;;
  esac
  printf '  %-14s %s\n' "conformance" "$_vstatus"
  _why_conformance "$_vstatus" "$_vout"
  case "$_vstatus" in
    FAIL)       _gate_fail conformance ;;
    UNVERIFIED) [ "$REQUIRE" = "1" ] && _gate_fail conformance || true ;;
  esac
elif [ -f "conformance/verify.sh" ]; then
  _args=""
  [ "$REQUIRE" = "1" ] && _args="--require"
  _pg_begin "conformance battery (conformance/verify.sh)"
  echo "doctor: running the conformance battery (conformance/verify.sh); this can take several minutes on a kit tree..." >&2
  # shellcheck disable=SC2086
  _pg_verify $_args
  case "$_vrc" in
    0) _vstatus="PASS" ;;
    2) _vstatus="UNVERIFIED" ;;
    *) _vstatus="FAIL" ;;
  esac
  _pg_end "row ${_pv_seen:-0}/${_pv_tot:-0} reported"
  printf '  %-14s %s\n' "conformance" "$_vstatus"
  _why_conformance "$_vstatus" "$_vout"
  case "$_vstatus" in
    FAIL)       _gate_fail conformance ;;
    UNVERIFIED) [ "$REQUIRE" = "1" ] && _gate_fail conformance || true ;;
  esac
else
  _pg_skip "conformance battery: conformance/verify.sh is not present, skipped"
  printf '  %-14s UNVERIFIED (not present)\n' "conformance"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail conformance || true
fi

# 2. claims [GATING]
# _claims_na_note <registry-output>: ` (<N> N-A)` read from the registry's closing line (`claims: <P> pass · <N> N-A · …`), else
# nothing (a registry or stub that prints no closing line leaves the row unchanged). N-A means a claim verified nothing here: it
# never reads as holding, so the count rides on the row instead of being folded into PASS.
_claims_na_note() {
  _cn_n=$(printf '%s\n' "$1" | sed -n 's/^claims: .* \([0-9][0-9]*\) N-A .*/\1/p' | tail -n 1)
  [ -n "$_cn_n" ] || return 0
  [ "$_cn_n" -eq 0 ] && printf ' (0 N-A)' || printf ' (%s N-A: verified nothing here, see the registry output)' "$_cn_n"
}
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2: the claims registry is the KIT's own headline claims; on a team's clone the row is UNVERIFIED (the --quick rule), never a pass, and no seam command runs
  printf '  %-14s UNVERIFIED  not run (contributor mode: the claims registry is the kit'"'"'s)\n' "claims"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail claims || true
elif [ "$QUICK" = "1" ] && { [ -n "$DOCTOR_CLAIMS_CMD" ] || _pg_kit_tree; }; then
  # --quick on the kit's tree: skipped, so UNVERIFIED. On an unmarked (adopter) tree the dimension stays N/A below, because it does
  # not apply there skip or not (SWAS-199 takes precedence).
  printf '  %-14s UNVERIFIED (skipped by --quick: run doctor without --quick for this verdict)\n' "claims"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail claims || true
elif [ -n "$DOCTOR_CLAIMS_CMD" ]; then
  # overridden (selftest/test path) — invoke stub directly, no [ -f ] guard
  if _cout=$($DOCTOR_CLAIMS_CMD 2>&1); then _crc=0; else _crc=$?; fi
  case "$_crc" in
    0) _cstatus="PASS" ;;
    *) _cstatus="FAIL" ;;
  esac
  printf '  %-14s %s%s\n' "claims" "$_cstatus" "$(_claims_na_note "$_cout")"
  _why_claims "$_cstatus" "$_cout"
  [ "$_cstatus" = "FAIL" ] && _gate_fail claims || true
elif ! _pg_kit_tree; then
  # kit-self (SWAS-199): the registry grades the KIT's own headline claims. Neither kit marker (the same
  # pair verify.sh --kitself uses) means this is an exported/incepted adopter tree: the dimension stands
  # down, touching neither gate_fail nor warns, and runs nothing (so no battery progress line either).
  [ "$QUICK" = "1" ] || _pg_skip "claims registry: N/A on this tree (kit-self), skipped"
  printf '  %-14s N/A (kit-self: the registry grades the kit'"'"'s own headline claims; this is not the kit'"'"'s tree; this project'"'"'s own claims are not graded here)\n' "claims"
elif [ -f "conformance/claims-registry.sh" ]; then
  _pg_begin "claims registry (conformance/claims-registry.sh)"
  echo "doctor: checking the claims registry (conformance/claims-registry.sh)..." >&2
  if _cout=$(sh conformance/claims-registry.sh 2>&1); then _crc=0; else _crc=$?; fi
  case "$_crc" in
    0) _cstatus="PASS" ;;
    *) _cstatus="FAIL" ;;
  esac
  _pg_end
  printf '  %-14s %s%s\n' "claims" "$_cstatus" "$(_claims_na_note "$_cout")"
  _why_claims "$_cstatus" "$_cout"
  [ "$_cstatus" = "FAIL" ] && _gate_fail claims || true
else
  _pg_skip "claims registry: conformance/claims-registry.sh is not present, skipped"
  printf '  %-14s UNVERIFIED (not present)\n' "claims"
  warns=$((warns+1))
  [ "$REQUIRE" = "1" ] && _gate_fail claims || true
fi

# 3. git [ADVISORY — WARN-only; never sets gate_fail]
_pg_begin "git ground-truth"
_git_branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
# SWAS-473: `git status` can run programs a plant names (core.fsmonitor, and a filter.<name>.clean or .process driver, which -c flags on three keys do not stop). So it is NOT run when the checkout-git
# report above has a finding or could not clear the checkout (chosen over overriding driver names parsed from config: a parse is a second place to be wrong, and skipping runs nothing). The dirty
# check then reads UNVERIFIED, never "clean". When the report is clean the flags remain as a belt.
# FAIL CLOSED: git status runs only when the report POSITIVELY reads `ok git-plants` and holds no warn or unverified line. A missing preflight, a crashing one, a skip verdict and an empty report all leave the
# dirty check UNVERIFIED (a tree with no scripts/preflight.sh therefore reads UNVERIFIED too: nothing was checked, so nothing is claimed). `git rev-parse --absolute-git-dir` is NOT used as a second check: it
# would run git in the very directory under suspicion, and C1 already requires HEAD, objects and refs before it lets any git run.
# TOCTOU, stated as a ceiling: the decision reads a FRESH report taken immediately before the status call (not the one read earlier for display), so the window is only the instant between that read and git's own start.
# A same-user agent can always race that window; nothing here closes it. Status is pinned to ./.git with --git-dir and --work-tree, so a rejected ./.git cannot send it up to another repository.
_gp_fresh=""; _gp_frc=0
if [ "$TGT_ON" -eq 1 ]; then
  if [ -f scripts/preflight.sh ]; then _gp_fresh=$(cd "$TGT" && sh "$KIT_ROOT/scripts/preflight.sh" --git-plants-only 2>&1) || _gp_frc=$?; fi
elif [ -f scripts/preflight.sh ]; then _gp_fresh=$(sh scripts/preflight.sh --git-plants-only 2>&1) || _gp_frc=$?; fi
_git_skip=1
# Two lines the gate lets through, each anchored: (1) core.hooksPath set in ./.git/config or ./.git/config.worktree (inside the checkout or under a temp directory): `status` runs with -c core.hooksPath=/dev/null, so the dirty check is neutralised for THAT finding only; (2) the worktree-shaped
# nested gitfile's own `unverified` line (errata E14): `status` runs on ./.git with --work-tree=. and never enters the nested directory, so what that entry holds is not read (canary-proved in the DOCWT cells). Both are still printed, and the row is never OK. Any other warn or unverified line (a recursive submodule's, a nogit one) still turns the check off.
_gp_ex='warn git-plants: core\.hooksPath in \./\.git/|unverified git-plants: a nested \.git file names a worktree entry'   # MUT-DOCEXEMPTV
_gp_bad=$(printf '%s\n' "$_gp_fresh" | grep -E '^  (warn|unverified) git-plants:' | grep -vE "^  ($_gp_ex)" || true)   # MUT-DOCEXEMPT
if [ "$_gp_frc" -eq 0 ] && [ -z "$_gp_bad" ] && printf '%s\n' "$_gp_fresh" | grep -qE "^  (ok   git-plants:|$_gp_ex)"; then _git_skip=0; fi   # MUT-DOCSKIP
_git_dirty=""
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2: the team's clone, from here (the cwd stays the kit root): pinned to ITS ./.git and work tree by absolute path, behind the same fail-closed plants gate (read above from inside the clone)
  _git_branch=$(git -C "$TGT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
  [ "$_git_skip" = 1 ] || _git_dirty=$(env GIT_NO_LAZY_FETCH=1 git --no-optional-locks --git-dir="$TGT/.git" --work-tree="$TGT" -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat -c protocol.ext.allow=never status --porcelain 2>/dev/null) || _git_skip=2
else
[ "$_git_skip" = 1 ] || _git_dirty=$(env GIT_NO_LAZY_FETCH=1 git --no-optional-locks --git-dir=./.git --work-tree=. -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat -c protocol.ext.allow=never status --porcelain 2>/dev/null) || _git_skip=2   # MUT-DOCFSMON: a planted core.fsmonitor in the checkout must never run from here; a failed status reads UNVERIFIED, not clean
fi
_git_tag_for_ver=$(git tag --list "v$_version" 2>/dev/null || true)

_git_warn=0
_git_notes=""

case "$_git_branch" in
  HEAD|detached)
    _git_notes="${_git_notes}WARN: detached HEAD; "
    _git_warn=1
    ;;
  *)
    _git_notes="${_git_notes}branch=${_git_branch}; "
    ;;
esac

if [ "$_gp_out" != "$_gp_fresh" ]; then
  _git_notes="${_git_notes}WARN: the checkout-git report changed since the start of this run (the first one is printed above; read the second with sh scripts/preflight.sh --git-plants-only); "
  _git_warn=1
fi

if [ "$_git_skip" != 0 ]; then
  _git_notes="${_git_notes}WARN: dirty check UNVERIFIED (git status was not run, or failed: it runs only when the checkout-git report reads ok, or holds only a core.hooksPath or worktree-shaped nested gitfile line); "
  _git_warn=1
elif [ -n "$_git_dirty" ]; then
  _git_notes="${_git_notes}WARN: dirty working tree; "
  _git_warn=1
else
  _git_notes="${_git_notes}clean; "
fi

# SWAS-1042: a main checkout whose live guard (.claude/hooks, hooks/pre-push) lags origin's default branch is told so here, relative to the last `git fetch` (a land never moves the tracking ref).
# It reads the one line `preflight --hooks-lag-only` prints (captured, never shown raw), only behind the git-plants gate; advisory, so it never moves the exit.
_git_hl=""
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2 (O6): the live guard is the KIT ROOT's, so its lag is read here as ever, behind a plants read of the KIT ROOT (the target's report above says nothing about it)
  _hl_kr=""; _hl_krc=0
  if [ -f scripts/preflight.sh ]; then _hl_kr=$(sh scripts/preflight.sh --git-plants-only 2>&1) || _hl_krc=$?; fi
  if [ "$_hl_krc" -eq 0 ] && printf '%s\n' "$_hl_kr" | grep -q '^  ok   git-plants:' && ! printf '%s\n' "$_hl_kr" | grep -qE '^  (warn|unverified) git-plants:'; then
    _git_hl=$(sh scripts/preflight.sh --hooks-lag-only 2>/dev/null | grep -E '^  warn hooks: ' | head -n 1) || _git_hl=""
  fi
else
if [ "$_git_skip" = 0 ] && [ -f scripts/preflight.sh ]; then   # MUT-DOCHLGATE
  _git_hl=$(sh scripts/preflight.sh --hooks-lag-only 2>/dev/null | grep -E '^  warn hooks: ' | head -n 1) || _git_hl=""   # MUT-DOCHL
fi
fi
if [ -n "$_git_hl" ]; then
  _git_notes="${_git_notes}WARN: ${_git_hl#  warn hooks: }; "
  _git_warn=1
fi

# SWAS-223: the tag is the kit's release tag, so an adopter tree (no kit marker) neither checks it nor ends the row on a dangling "; ".
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2 (O6): the release tag is the kit's, never the team's
  _git_notes="${_git_notes}tags: not run (contributor mode: the team's tags are theirs)"
else
if ! _pg_kit_tree; then   # MUT-DOCTAGGATE2
  _git_notes=${_git_notes%; }
elif [ -z "$_git_tag_for_ver" ]; then
  _git_notes="${_git_notes}WARN: v${_version} untagged/unreleased"
  _git_warn=1
else
  _git_notes="${_git_notes}tagged=v${_version}"
fi
fi

if [ "$_git_warn" = "1" ]; then
  warns=$((warns+1))
  printf '  %-14s WARN  [%s]\n' "git" "$_git_notes"
else
  printf '  %-14s OK    [%s]\n' "git" "$_git_notes"
fi
_pg_end

# 4. kit-update [ADVISORY — WARN-only; never sets gate_fail]
# THE SURFACING (P1.2/T7). conformance/kit-current.sh answers one question — "is the kit you adopted
# behind the current release?" — and this is the moment the adopter is already looking.
#
# Its exit codes are DISTINCT on purpose, because the three not-BEHIND answers are NOT the same answer and
# collapsing them is how a check turns into a lie:
#   0 = CURRENT/AHEAD -> OK    (one quiet line; an up-to-date adopter is NEVER nagged)
#   1 = BEHIND        -> WARN  (the surfacing; advisory — it can never fail their build)
#   2 = UNVERIFIED    -> N/A   (offline / unreachable source: staleness UNKNOWN, and NOT assumed OK)
#   3 = N/A           -> N/A   (not an adopted tree — the kit's own repo; decided with NO network)
# N/A prints its REASON (the check's own first line). A silent skip would be indistinguishable from a
# check that quietly did nothing — which is the exact failure this dimension exists to kill.
_pg_begin "kit-update (conformance/kit-current.sh; one bounded network read)"
exec 9>&2
_kc_cmd=''
if [ -n "$DOCTOR_KITCURRENT_CMD" ]; then
  _kc_cmd=$DOCTOR_KITCURRENT_CMD
elif [ -f "conformance/kit-current.sh" ]; then
  _kc_cmd='sh conformance/kit-current.sh'
fi
if [ -n "$_kc_cmd" ]; then
  # SWAS-1100: one bounded call for both arms; 124 (stopped) and 125 (not run) become the UNVERIFIED state (rc 2), never BEHIND.
  if _kout=$(_dr_bounded "$DR_T_KIT" "kit-update: git ls-remote --tags to the kit's release source" merged $_kc_cmd); then _krc=0; else _krc=$?; fi   # MUT-KCBOUND
  if [ "$_krc" -eq 124 ]; then
    _krc=2
    _kout="kit-current: UNVERIFIED — the kit's release source did not answer in $DR_T_KIT s (git ls-remote --tags); doctor stopped the read. Staleness is UNKNOWN, not assumed current."
  elif [ "$_krc" -eq 125 ]; then
    _krc=2
    _kout="kit-current: UNVERIFIED — doctor could not run the read of the kit's release source (doctor's stderr says why). Staleness is UNKNOWN, not assumed current."
  fi
else
  _kout="kit-current: N/A — conformance/kit-current.sh is not present in this tree."
  _krc=3
fi
exec 9>&-
_pg_end
# The check's own first line IS the note — doctor never re-states its verdict in its own words (that
# would be a second source of truth about staleness, free to drift from the check that computed it).
_knote=$(printf '%s\n' "$_kout" | sed -n '1p' | sed 's/^kit-current: *//')
#
# WHICH STATES RAISE A WARN, AND WHY THE SPLIT IS NOT PEDANTRY:
#   BEHIND (1)     -> WARN. A fact was ESTABLISHED. This is the one thing this dimension has earned the
#                    right to make noise about.
#   UNVERIFIED (2) -> N/A row + WARN. A check that COULD NOT RUN is an unknown, and doctor already treats
#                    every unknown that way. Silence here would let a permanently-unreachable source
#                    masquerade as "fine".
#   N/A (3)        -> N/A row, NO warn. It genuinely DOES NOT APPLY (the kit's own repo is not an adopter).
#                    Warning about an inapplicable check is exactly the wolf-crying this dimension is
#                    built to avoid — and it would leave the kit's own doctor permanently yellow.
case "$_krc" in
  1)
    warns=$((warns+1))
    printf '  %-14s WARN  [%s]\n' "kit-update" "$_knote"
    printf '  %-14s       -> see the delta before deciding: sh scripts/kit-update.sh --from <kit source>  (it REPORTS; it writes nothing)\n' ""
    ;;
  0) printf '  %-14s OK    [%s]\n' "kit-update" "$_knote" ;;
  2)
    warns=$((warns+1))
    printf '  %-14s N/A   [%s]\n' "kit-update" "$_knote"
    ;;
  *) printf '  %-14s N/A   [%s]\n' "kit-update" "$_knote" ;;
esac

# 5. permissions [ADVISORY — WARN-only; never sets gate_fail]
# The going-forward signal for the CI-unreadable LOCAL permission surfaces. The LOUD class — a local
# allow re-granting a deny/deliberately-absent capability (laundering), or a hook-tamper/escalation key —
# renders HERE in the default posture (a laundering line buried behind --full is a quiet signal; vet
# condition D). The routine accretion COUNT stays a --full metric below. Anti-wolf-crying: absent surface
# / jq-absent / malformed JSON → N/A-with-reason, NEVER a false OK. Non-gating: never sets gate_fail.
#
# RECORDED PRE-PUSH REJECTION (design Q5): the sibling pre-push carrier is REJECTED, on measured grounds —
# a pre-push line parses these two files on EVERY push (the hot path) and jq is NOT guaranteed present
# (the codebase already probes `command -v jq`); accretion is a slow hygiene concern whose natural cadence
# is the on-demand doctor run, which carries zero per-push tax. Recorded here per Q5, not dropped.
_pg_begin "permissions (local permission surfaces)"
# SWAS-361 (352g F10): the SAME kill-switch exported in doctor's OWN shell environment joins the settings-env canary on this line.
# Truthiness is the guard's (selfedit_allowed, .claude/hooks/guard-core.sh): exactly "1"; a conformance cell keeps them coupled.
# It is judged even when the settings surfaces are N/A, because an exported switch needs no settings file.
if [ "${KIT_GUARD_SELFEDIT:-0}" = "1" ]; then
  ACC_TAMPER="${ACC_TAMPER}shell export KIT_GUARD_SELFEDIT=1 (the guard kill-switch is exported in this shell: every guard refusal is off for this session and nothing reaches the deny log)
"
  ACC_STATUS=ok
fi
if [ "$ACC_STATUS" = "na" ]; then
  printf '  %-14s N/A   [%s]\n' "permissions" "$ACC_NA_REASON"
elif [ -n "$ACC_LOUD" ] || [ -n "$ACC_TAMPER" ]; then
  warns=$((warns+1))
  _pl=$(printf '%s' "$ACC_LOUD" | awk 'NF{a=a s $0; s=", "} END{print a}')
  _pt=$(printf '%s' "$ACC_TAMPER" | awk 'NF{a=a s $0; s="; "} END{print a}')
  printf '  %-14s WARN  [local permission surface — review the following]\n' "permissions"
  [ -n "$_pl" ] && printf '  %-14s       -> laundering (a local allow re-grants a denied/deliberately-absent capability): %s\n' "" "$_pl"
  [ -n "$_pt" ] && printf '  %-14s       -> hook-tampering / escalation key(s): %s\n' "" "$_pt"
  printf '  %-14s       -> NB deny-beats-allow: a local allow that merely DUPLICATES a tracked deny is likely engine-ineffective, but is a real intent canary; equivalent-spelling evasions and the tamper keys ARE live. Advisory only — this never blocks you.\n' ""
else
  printf '  %-14s OK    [no laundering or hook-tampering in the local permission surfaces]\n' "permissions"
fi
_pg_end

# 6. tracker credential [ADVISORY — one line, never a verdict, never sets gate_fail]
# SECRETS-INJECTION-AT-LAUNCH (SWAS-101, design D3): which source would the tracker adapter use? It asks the
# presence question first: the environment, or the attribute-only Keychain lookup (no -w), so a value is never
# printed. A tree with no .kit/tracker.conf prints nothing.
# TRACKER-CREDENTIAL-IDENTITY-MODEL (SWAS-117 D5): when a credential is present and the conf is Jira, doctor also asks the
# ADAPTER (which alone reads the secret) who the credential is, with two bounded reads (`whoami --short`, `perms <KEY> --short`:
# one attempt each, 5s connect, 10s max, so offline adds at most about 20s). The line then names the account, and a credential
# that holds an admin or delete permission raises ONE doctor warn (advisory, never gate_fail): lanes must not run as it.
# NOTE (S-L3): the identity read SENDS THE CREDENTIAL to the conf's base_url (the adapter authenticates its requests to that
# host), exactly as `board` and the reader do. Doctor never checks that host against anything else, so a conf whose base_url an
# attacker changed would receive the credential on a real run; the pin comparison (S-2) is the reader's control, not doctor's.
# Honest about the Keychain: the read happens, so the source text says `(read for the identity check)`.
# _dt_id_gate / _dt_name_gate: the account id [A-Za-z0-9:_-]{1,128} and display name [A-Za-z0-9 ._'-]{1,64} are re-gated
# here (S-6: doctor never trusts a byte it did not check); anything else is `?`. The email is never read.
_dt_id_gate() {
  _dt_set='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:_-'
  case "$1" in
    ''|*[!$_dt_set]*) printf '?'; return 0 ;;
  esac
  if [ "${#1}" -le 128 ]; then printf '%s' "$1"; else printf '?'; fi
}
_dt_name_gate() {
  _dt_nset="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._'-"
  case "$1" in
    ''|*[!$_dt_nset]*) printf '? (outside the printable set)'; return 0 ;;
  esac
  if [ "${#1}" -le 64 ]; then printf '%s' "$1"; else printf '? (outside the printable set)'; fi
}
# _dt_adapter <args…>: the adapter, or the --selftest-e2e seam standing in for `sh scripts/tracker-jira.sh` (the seam is
# word-split on purpose, like the other DOCTOR_*_CMD seams, so a stub is `sh <file>`).
_dt_adapter() {
  if [ -n "$DOCTOR_TRACKER_WHOAMI_CMD" ]; then
    # shellcheck disable=SC2086  # deliberate word-split of the seam command
    $DOCTOR_TRACKER_WHOAMI_CMD "$@"
  else
    sh scripts/tracker-jira.sh "$@"
  fi
}
# _dt_held <perms-output>: the comma-joined admin or delete keys the credential holds (ADMINISTER, SYSTEM_ADMIN,
# ADMINISTER_PROJECTS, DELETE_ISSUES), in that order; empty when none.
_dt_held() {
  _dh_out=''
  for _dh_k in ADMINISTER SYSTEM_ADMIN ADMINISTER_PROJECTS DELETE_ISSUES; do
    if printf '%s\n' "$1" | awk -F'\t' -v k="$_dh_k" '$1 == k && $2 == "yes" { f = 1 } END { exit !f }'; then
      _dh_out="$_dh_out${_dh_out:+, }$_dh_k"
    fi
  done
  printf '%s' "$_dh_out"
}
# _dt_unread <perms-output>: prints a word when any of ADMINISTER, SYSTEM_ADMIN, DELETE_ISSUES is not answered yes or no.
_dt_unread() {
  for _du_k in ADMINISTER SYSTEM_ADMIN DELETE_ISSUES; do
    if ! printf '%s\n' "$1" | awk -F'\t' -v k="$_du_k" '$1 == k && ($2 == "yes" || $2 == "no") { f = 1 } END { exit !f }'; then
      printf 'unread'; return 0
    fi
  done
}
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2 (O6): the tracker is the team's, and this run holds no credential for it: no read, no Keychain lookup
  printf 'tracker credential: not run (contributor mode)\n'
else
if _pg_tracker_enabled; then
  _pg_begin "tracker credential (up to two bounded tracker reads)"
  . ./scripts/tracker-cred.sh
  tracker_cred_bind_root "$PWD"  # SWAS-196: doctor has already changed to its root (line 40); that root governs as.agent
  [ -z "$DOCTOR_SECURITY_BIN" ] || _TCR_SEC_BIN="$DOCTOR_SECURITY_BIN"
  _tcl_base=$(sh scripts/tracker-conf.sh get base_url "$DOCTOR_TRACKER_CONF" 2>/dev/null || true)
  _tcl_suffix=""
  if tracker_cred_available "$_tcl_base"; then
    _tcl_src=$TRACKER_CRED_SOURCE
    # does this run ask who the credential is? A real run does (when the adapter is present and the backend is jira); under
    # --selftest-e2e only when the seam names a stand-in, so every older leg stays hermetic and its text unchanged.
    _tcl_read=0
    if [ "$(sh scripts/tracker-conf.sh get backend "$DOCTOR_TRACKER_CONF" 2>/dev/null || true)" = jira ]; then
      if [ "$SEAMS" -eq 1 ]; then
        [ -z "$DOCTOR_TRACKER_WHOAMI_CMD" ] || _tcl_read=1
      elif [ -f scripts/tracker-jira.sh ]; then
        _tcl_read=1
      fi
    fi
    case "$_tcl_src" in
      env) _tcl_text="env" ;;
      *) if [ "$_tcl_read" -eq 1 ]; then _tcl_text="keychain (read for the identity check)"; else _tcl_text="keychain (item present; not read)"; fi ;;
    esac
    if [ "$_tcl_read" -eq 1 ]; then
      _tcl_flav=$(sh scripts/tracker-conf.sh get flavour "$DOCTOR_TRACKER_CONF" 2>/dev/null || echo cloud)
      [ -n "$_tcl_flav" ] || _tcl_flav=cloud
      _tcl_proj=$(sh scripts/tracker-conf.sh get project "$DOCTOR_TRACKER_CONF" 2>/dev/null || true)
      _tcl_rc=0; _tcl_who=$(_dt_adapter contract-read "$_tcl_base" "$_tcl_flav" whoami --short 2>/dev/null) || _tcl_rc=$?
      if [ "$_tcl_rc" -eq 0 ]; then
        _tcl_id=$(_dt_id_gate "$(printf '%s\n' "$_tcl_who" | awk -F'\t' '$1 == "account-id" { print $2; exit }')")
        _tcl_nm=$(_dt_name_gate "$(printf '%s\n' "$_tcl_who" | awk -F'\t' '$1 == "display-name" { print $2; exit }')")
        _tcl_suffix=" - runs as $_tcl_nm ($_tcl_id)"
        _tcl_pm=''; _tcl_prc=0
        _tcl_pm=$(_dt_adapter contract-read "$_tcl_base" "$_tcl_flav" perms "$_tcl_proj" --short 2>/dev/null) || _tcl_prc=$?
        if [ "$_tcl_prc" -eq 0 ]; then
          _tcl_held=$(_dt_held "$_tcl_pm")
          if [ -n "$_tcl_held" ]; then
            warns=$((warns+1))
            _tcl_suffix="$_tcl_suffix - HOLDS $_tcl_held: lanes must run as a non-admin agent account, run --preflight --as agent"
          elif [ -n "$(_dt_unread "$_tcl_pm")" ]; then
            # S-L1: nothing held, but one of the admin keys was not answered (the site rejected the extended key set): say so
            # instead of implying a clean bill
            _tcl_suffix="$_tcl_suffix - admin keys unreadable"
          fi
        fi
      elif [ "$_tcl_rc" -eq 6 ]; then
        _tcl_suffix=" - Jira did not accept it"
      elif [ "$_tcl_rc" -eq 1 ] && [ "$_tcl_src" = keychain ]; then
        # the adapter refused BEFORE any request (rc 1) and the credential came from the Keychain: the read failed or timed
        # out. An item made in Keychain Access.app prompts on every read (JIRA-SETUP-TEMPLATE §5b), so say so.
        _tcl_suffix=" - not read (the Keychain did not answer; an item made in Keychain Access.app prompts on every read, JIRA-SETUP-TEMPLATE §5b)"
      elif [ "$_tcl_rc" -eq 1 ]; then
        # a refusal that is not the Keychain's (a bad flavour or base url, a missing jq): neither "Keychain" nor "not reachable"
        _tcl_suffix=" - the adapter refused (configuration)"
      else
        _tcl_suffix=" - not reachable"
      fi
    fi
  else
    case "$TRACKER_CRED_SOURCE" in
      keychain) _tcl_text="keychain: $TRACKER_CRED_WHY" ;;
      env) _tcl_text="env: $TRACKER_CRED_WHY" ;;
      *)
        case "$TRACKER_CRED_WHY" in
          ''|"no token stored for "*) _tcl_text="none - store a token once: JIRA-SETUP-TEMPLATE §5b" ;;
          *) _tcl_text="none: $TRACKER_CRED_WHY" ;;
        esac ;;
    esac
  fi
  printf 'tracker credential: %s%s\n' "$_tcl_text" "$_tcl_suffix"
  _pg_end
fi
fi

# 7. forge identity [ADVISORY — one line, never a verdict, never sets gate_fail] (SWAS-124)
# Who this session is on the forge and what it holds on origin's repo (the functions above). A login that holds admin or maintain
# raises ONE doctor warn (Overall: WARN) only where a ratification seat is declared (.kit/ratification-seats.conf holds a SEAT=
# line); on a one-account tree the line is INFO and adds no warn. It is never a verdict and never changes the exit code;
# `sparkwright doctor --as agent` is the gate. Under CI's GITHUB_TOKEN the identity read is 403: N/A, not a warn. The names-only
# advisory is skipped on every N/A state (CI always sets GITHUB_TOKEN; advising there would be wolf-crying). Under --selftest-e2e
# it is silent unless the seam names a stand-in, and then also prints whether it counted a warn (the Overall line cannot say,
# because the git dimension warns on a dirty tree).
if [ "$TGT_ON" -eq 1 ]; then
  # SWAS-1292 P4a-2 (O6): no gh call and no ls-remote against the team's remote, so none of the four lines below is read; each says so
  printf 'forge identity: not run (contributor mode)\n'
  printf 'merge relationship: not run (contributor mode)\n'
  printf 'branch protection: not run (contributor mode)\n'
else
if _fg_enabled; then
  exec 9>&2
  _pg_begin "forge identity (read-only forge reads)"
  _fg_identity
  _fg_line
  case "$FG_STATE" in
    ok|unreadable|unauth) _fg_advisory ;;
  esac
  _fg_rel_lines
  _fg_identities_line
  _fg_prot_line
  _fg_w=0
  if [ "$FG_STATE" = ok ]; then
    case "$FG_LEVEL" in
      admin|maintain) ! _fg_seat_declared || _fg_w=1 ;;
    esac
  fi
  # the fallback line counts one warn (Q7) and an APPROVER that names the agent counts one (E4 Q6); neither changes the exit code
  _fg_w=$((_fg_w+FG_PROT_WARN+FG_REL_WARN+FG_ID_WARN))
  warns=$((warns+_fg_w))
  [ "$SEAMS" -eq 0 ] || echo "SELFTEST forge warn counted: $_fg_w"
  exec 9>&-
  _pg_end
fi
fi

# 8. secrets-in-tree / secrets-in-env [ADVISORY by default; secrets-in-tree FAILs under --require] (SWAS-357, design
# 2026-10-23-agent-boundary-on-by-default §3 item 3). NAMES ONLY: never a file's content, never an environment variable's value.
# The secret-name set is a MIRROR of the guard's _is_secret_path (.claude/hooks/guard-core.sh); the `secrets coupling` selftest
# cell reds when the two alternations drift. Ceiling (stated, design §8): a name check misses a secret under an innocent name, and
# secrets-in-env lists without removing, so the read stays OPEN. Guidance: docs/operations/secrets-for-ai.md.
_sd_is_secret() {  # <relative path> <the same path, ASCII-lowercased>: 0 when the guard's secret-name set matches it and it is not a template name
  case "${1##*/}" in .env.example|.env.sample|.env.template|.env.dist) return 1 ;; esac
  # shellcheck disable=SC2221,SC2222  # the alternation is the guard's, byte for byte (the coupling cell pins it)
  case "$1" in
    *.env|*/.env|*.env.*|*.pem|*.key|*id_rsa*|*/secrets/*|*/secret/*|secrets/*|secret/*) return 0 ;;
  esac
  # shellcheck disable=SC2221,SC2222  # same alternation as above, on the case-folded name
  case "$2" in
    *.env|*/.env|*.env.*|*.pem|*.key|*id_rsa*|*/secrets/*|*/secret/*|secrets/*|secret/*) return 0 ;;
  esac
  return 1
}
_sd_mark=$(printf '\001unreadable')  # a line the walk emits when find or cd hit an error (e.g. a permission error)
# _sd_tree <root>: print the secret-named files under <root> (regular files AND symlinks, a link by its own name and never followed),
# relative, sorted; .git and node_modules are not walked. One awk pass lowercases the whole stream (no fork per file).
_sd_tree() {
  (cd "$1" 2>/dev/null || { printf '%s\n' "$_sd_mark"; exit 0; }
   find . \( -name .git -o -name node_modules \) -prune -o \( -type f -o -type l \) -print 2>/dev/null || printf '%s\n' "$_sd_mark") \
    | sed 's|^\./||' | LC_ALL=C awk '{ print; print tolower($0) }' | {
      while IFS= read -r _sd_p && IFS= read -r _sd_lo; do
        if [ "$_sd_p" = "$_sd_mark" ]; then printf '%s\n' "$_sd_p"; continue; fi
        ! _sd_is_secret "$_sd_p" "$_sd_lo" || printf '%s\n' "$_sd_p"
      done
    } | LC_ALL=C sort
}
_sd_env_names() {  # the secret-looking environment variable NAMES. awk reads ENVIRON for the key only: no value is expanded, printed or compared.
  awk 'BEGIN { for (k in ENVIRON) { u = toupper(k)
      if (u ~ /TOKEN|SECRET|PASSWORD|API_KEY|CREDENTIAL/ || u ~ /_KEY$/ || u ~ /^KIT_TRACKER_/ || u ~ /^KIT_FORGE_/) print k } }' | LC_ALL=C sort
}
_sd_cap=20
_sd_show() {  # <names>: the first $_sd_cap names, indented, then a count line when capped
  printf '%s\n' "$1" | sed -n "1,${_sd_cap}p" | LC_ALL=C tr -d '\001-\011\013-\037\177' | sed 's/^/      /'
  [ "$_sd_total" -le "$_sd_cap" ] || echo "      ... and $((_sd_total-_sd_cap)) more ($_sd_total in all; first $_sd_cap shown)"
}
_sd_tree_on=0; _sd_env_on=0
if [ "$SEAMS" -eq 0 ]; then _sd_root="."; _sd_tree_on=1; _sd_env_on=1
else _sd_root="${DOCTOR_SECRETS_ROOT:-}"; [ -z "$_sd_root" ] || _sd_tree_on=1; [ "${DOCTOR_SECRETS_ENV:-0}" = "0" ] || _sd_env_on=1; fi
if [ "$_sd_tree_on" -eq 1 ]; then
  _pg_begin "secrets-in-tree (file names only)"
  _sd_out=$(_sd_tree "$_sd_root")
  _sd_unr=""
  case "$_sd_out" in
    *"$_sd_mark"*) _sd_unr=" (some paths unreadable: a permission error stopped part of the walk)"
      _sd_out=$(printf '%s\n' "$_sd_out" | grep -vF "$_sd_mark" || true) ;;
  esac
  _sd_total=$(printf '%s\n' "$_sd_out" | grep -c . || true)
  if [ "$_sd_total" -eq 0 ] && [ -z "$_sd_unr" ]; then
    echo "secrets-in-tree: OK - no secret-named file in the working tree"
  elif [ "$_sd_total" -eq 0 ]; then
    warns=$((warns+1))
    echo "secrets-in-tree: WARN - no secret-named file found, but some paths unreadable (a permission error stopped part of the walk), so the tree is not cleared"
  else
    if [ "$REQUIRE" -eq 1 ]; then _sd_v=FAIL; _gate_fail secrets-in-tree; else _sd_v=WARN; warns=$((warns+1)); fi
    echo "secrets-in-tree: $_sd_v - $_sd_total secret-named file(s) in the working tree$_sd_unr (names only; never read). Inject runtime secrets (op run, doppler run, aws-vault exec, CI secrets) instead: docs/operations/secrets-for-ai.md"
    _sd_show "$_sd_out"
  fi
  _pg_end
fi
if [ "$_sd_env_on" -eq 1 ]; then
  _pg_begin "secrets-in-env (variable names only)"
  _sd_out=$(_sd_env_names)
  _sd_total=$(printf '%s\n' "$_sd_out" | grep -c . || true)
  if [ "$_sd_total" -eq 0 ]; then
    echo "secrets-in-env: OK - no secret-looking variable name in this session's environment"
  else
    warns=$((warns+1))
    echo "secrets-in-env: WARN - $_sd_total secret-looking variable name(s) in this session's environment (names only; values never read). Listing does not remove them, so the agent's read of them stays OPEN: docs/operations/secrets-for-ai.md"
    _sd_show "$_sd_out"
  fi
  _pg_end
fi
# 9. lease [the checkout lease, SWAS-192 slice A; GATING only for the one state that fails closed]
# `lease: off (no key, no lease log)` is a checkout that never opted in (or was rolled back by a human); `lease: on` is one that did.
# FAIL: the key is gone (or false) while a lease or lease-log ref remains, so every lease-checking verb refuses (scripts/checkout-lease.sh).
# Ceiling: a same-user process can delete the refs and the key together, and doctor cannot tell that from a checkout never enabled.
# The three-state decision lives in the lease script (one source with the verbs' own fail-closed test); doctor prints its line.
if [ -f scripts/checkout-lease.sh ]; then
  _ls_rc=0; _ls_out=$(sh scripts/checkout-lease.sh doctor-line 2>&1) || _ls_rc=$?
  printf '%s\n' "$_ls_out"
  [ "$_ls_rc" -eq 0 ] || _gate_fail lease
elif [ -n "$(git config --local --get kit.checkoutLease 2>/dev/null || true)" ] || [ -n "$(git for-each-ref --count=1 refs/local-lease/ refs/local-lease-log/ 2>/dev/null || true)" ]; then
  # the verbs refuse in this state (their gates fail closed on a missing script), so doctor says so rather than N/A
  _gate_fail lease
  echo "lease: FAIL - scripts/checkout-lease.sh is missing but kit.checkoutLease is set or a lease ref exists: the kit's verbs refuse until it is restored (or a person rolls back by removing the key and every refs/local-lease* ref together)."
else
  echo "lease: N/A (scripts/checkout-lease.sh is not present in this tree)"
fi
# — VERDICT ——————————————————————————————————————————————————————————————————
echo ""
if [ "$QUICK" = "1" ] && [ "$gate_fail" = "1" ] && [ "$REQUIRE" = "1" ]; then
  # --quick under --require/CI: the gating rows were SKIPPED, not failed, and a required verdict can never be quick.
  echo "Overall: FAIL  (--quick under --require/CI: the gating dimensions were skipped, not failed. A required verdict cannot be quick; run doctor without --quick)"
elif [ "$QUICK" = "1" ] && [ "$gate_fail" = "1" ]; then
  # an advisory path set gate_fail in a quick run: still name the skip first, and do not claim conformance or claims failed
  echo "Overall: FAIL  (--quick: conformance and claims were NOT run (skipped, not failed), and another gating dimension failed; run doctor without --quick)"
elif [ "$QUICK" = "1" ]; then
  # never PASS: conformance is always UNVERIFIED here, so warns >= 1; the first token stays Overall: (PASS|WARN|FAIL) for parsers
  echo "Overall: WARN  (--quick: conformance and claims were NOT run; this is not a pass. Run doctor without --quick for the verdict)"
elif [ "$gate_fail" = "1" ]; then
  echo "Overall: FAIL  (a gating dimension failed: ${gate_dims:-unnamed} — the rows above say why; fix them before shipping)"   # MUT-DOCOVERALL
elif [ "$warns" != "0" ]; then
  echo "Overall: WARN  (review above — gating dimension(s) unverified or git advisory warnings present)"
else
  echo "Overall: PASS"
fi
# SWAS-775: an Overall of FAIL (every branch above that sets gate_fail) ends with the one line that sends a person to the one-page operator card. Not on WARN or PASS; no exit code moves.
# conformance/agents-brief.sh pins the card to this verdict's prefix and runs this script to read this line.
if [ "$gate_fail" = "1" ]; then
  echo "What this means for you: docs/onboarding/operator-card.md"
fi

# — FOOTER (honest ceiling) ——————————————————————————————————————————————————
echo ""
echo "Note: doctor automates the mechanizable drift axes (D claim-integrity, E git ground-truth"
echo "from docs/operations/drift-self-check.md) but does NOT detect semantic drift (intent,"
echo "scope, or overclaim) — that remains an agent/human judgment check."

# — METRICS (informational — does not affect exit) ————————————————————————————
if [ "$FULL" = "1" ]; then
  echo ""
  echo "METRICS (informational — does not affect exit)"
  echo "-----------------------------------------------"

  # dora
  _pg_begin "metric: dora"
  if [ -n "$DOCTOR_DORA_CMD" ]; then
    # overridden (test path) — run directly, discard rc
    _dora_out=$($DOCTOR_DORA_CMD 2>&1) || true
    printf '%s\n' "$_dora_out"
  elif [ -f "scripts/dora.sh" ]; then
    _dora_out=$(sh scripts/dora.sh 2>&1) || true
    printf '%s\n' "$_dora_out"
  else
    echo "  dora:           N/A (not present)"
  fi
  _pg_end

  # non-vacuity (advisory surfacing of the mutation-testing backstop; NEVER gates doctor).
  # Variable-indirected like the other metrics so the selftest stubs it (the real live sweep is
  # slow — it belongs in weekly drift-watch, not in every doctor --full / per-PR selftest run).
  _pg_begin "metric: non-vacuity sweep"
  if [ -n "$DOCTOR_NONVACUITY_CMD" ]; then
    _nv_out=$($DOCTOR_NONVACUITY_CMD 2>&1) || true
    printf '%s\n' "$_nv_out" | tail -1
  elif [ -f "conformance/non-vacuity.sh" ]; then
    echo "doctor: running the non-vacuity sweep (conformance/non-vacuity.sh); this can take several minutes..." >&2
    _nv_out=$(sh conformance/non-vacuity.sh 2>&1) || true
    printf '%s\n' "$_nv_out" | tail -1
  else
    echo "  non-vacuity: N/A (not present)"
  fi
  _pg_end

  # permission-local-accretion (C3 going-forward signal; COUNT ONLY — never the list, §5 privacy).
  # Reuses the union analysis computed once above; the LOUD laundering/tamper class renders in the
  # default POSTURE section, not here. Informational — never affects exit.
  if [ "$ACC_STATUS" = "na" ]; then
    printf '  permission-local-accretion: N/A (%s)\n' "$ACC_NA_REASON"
  else
    printf '  permission-local-accretion: %s local allow(s) outside the sanctioned enumeration\n' "$ACC_COUNT"
  fi

  # meta-control freshness (M2 — advisory surfacing of the cadence circuit-breaker; NEVER gates doctor)
  _pg_begin "metric: meta-control freshness"
  if [ -n "$DOCTOR_META_CONTROL_CMD" ]; then
    _mc_out=$($DOCTOR_META_CONTROL_CMD 2>&1) || true
    printf '%s\n' "$_mc_out"
  elif [ -f "conformance/meta-control-fresh.sh" ]; then
    _mc_out=$(sh conformance/meta-control-fresh.sh 2>&1) || true
    printf '%s\n' "$_mc_out"
  else
    echo "  meta-control-fresh: N/A (not present)"
  fi
  _pg_end
fi

_pg_finish
[ "$gate_fail" = "1" ] && exit 1 || exit 0
