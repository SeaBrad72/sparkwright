#!/bin/sh
# ci-gates.sh — conformance check for DEVELOPMENT-STANDARDS.md §14 (CI/CD Pipeline).
# Asserts a CI workflow declares all required quality gates by their standardized
# step ids. Checks contract identifiers, not stack tools, so it is stack-neutral:
# any workflow that adopts these ids can be verified, in any language.
#
# Usage: sh conformance/ci-gates.sh <workflow-file> [--expect-seams]
#        sh conformance/ci-gates.sh --own-tree [<root>]     (B7: judge THIS tree's OWN pipeline(s))
#        sh conformance/ci-gates.sh --line-breaks [<root>]  (SWAS-447: the read-only line-break ban over the kit's judged files)
#        sh conformance/ci-gates.sh --shellcheck-pin [<root>]  (SWAS-499: every linting CI job runs the pinned shellcheck installer first)
#        sh conformance/ci-gates.sh --selftest
# Exit:  0 = all gates present and every kit-owned invocation resolves · 1 = missing gate(s),
#        a kit-owned invocation whose subcommand does not resolve, or bad usage.
#        --own-tree: 0 = judged green / disclosed N/A (raw export, adopter-owned, or LOUD all-na)
#        · 1 = a missing required id on an emitted/kit pipeline, an invalid disposition file, or
#        a marked tree with no pipeline at all. See the OWN-TREE block below.
#
# Matching is best-effort and structural; a gate counts when it appears either as a
# GitHub Actions step id — `id: <gate>` — OR as a GitLab CI job key — `<gate>:` at
# column 0 — at the start of a line (NOT inside a comment or a quoted value). The
# contract is the gate-ids; the CI platform is open (GitHub Actions, GitLab CI, or any
# platform that adopts the ids — see docs/operations/ci-platforms.md). This prevents a
# workflow passing by merely *mentioning* a gate id (e.g. `# id: gate-lint`).
# It does not parse YAML, so a gate id inside a multi-line block scalar, or a non-gate
# job coincidentally named `gate-X`, could still be a false positive. For stronger
# guarantees use a YAML parser (e.g. `yq -r '.jobs[].steps[].id'`). This shell check is a
# portable, zero-dependency gate and should be paired with the pipeline actually running.
set -eu
# SWAS-945 PR 2: under GITHUB_ACTIONS set to true and SW_ANNOTATE set to 1, this check's column-0 FAIL lines become annotations (problem matcher; scripts/fail-annotate.sh). No library, no change.
kit_annot_init() { return 0; }
_FA_LIB="$(dirname "$0")/../scripts/fail-annotate.sh"
# shellcheck source=scripts/fail-annotate.sh
if [ -f "$_FA_LIB" ]; then . "$_FA_LIB"; fi
kit_annot_init

# --- emitted-CI seam ---------------------------------------------------------------
# K9 (CP-7 run 4): profiles/typescript-node/ci.yml called `sh scripts/otel-trace.sh --emit`,
# a subcommand the script's dispatch does not have -> exit 2 on every adopter's FIRST CI run,
# failing AC4 and AC5. Nothing executed the emitted run-blocks, so a grep-level lock never saw it.
# Comments are stripped first: a token appearing only in a comment must not satisfy the lock.
#
# MEASURED CEILING — what this seam check does NOT see. Stated in the artifact, not only in the
# design doc, because a reader of a green run is entitled to know the shape of that green:
#   - EXTRACTION: only `sh|bash <unquoted scripts/... OR conformance/... path> <token>` forms are seen.
#     CP7R5-NINE-PROFILES added the conformance/ prefix, so the `sh conformance/verify.sh --require` seam
#     shared by every emitted pipeline is now judged. `./scripts/x.sh sub` and `sh "scripts/x.sh" sub`
#     remain invisible to it.
#   - ROOT: resolution is against the KIT root (`$(dirname "$0")/..`), NOT the tree the emitted
#     workflow will actually run in. It proves the kit is self-consistent, not that an adopter's
#     checkout is.
#   - SILENT PASSES (fail-open by design — a blocking gate must not reject legal shell): script
#     absent from this tree; target not `$1`-dispatch style; token not a verb (see the filter).
#   - COMMENT STRIP: `sed 's/#.*//'` truncates at ANY `#`, including one inside a quoted YAML
#     scalar. Verified: `run: base=${p##*/}; sh scripts/otel-trace.sh --bogus` reduces to
#     `run: base=${p` and the invocation vanishes unjudged. Fail-open; accepted under the
#     zero-dependency (no YAML parser) constraint, but it is a real hole, not a rounding error.
#   - FIRST TOKEN ONLY: a wrong FLAG passed to a right subcommand is invisible — `span --traec`
#     resolves exactly as well as `span --trace`.
#   - NOT A PARSER: the predicate knows three line-anchored dispatch shapes — a `case` arm, an
#     `if/elif [ "$1" = sub ]` test, and (CP7R5-NINE-PROFILES) a BARE `[ "$1" = sub ]` equality, the form
#     verify.sh uses for --require. The dispatch-style guard that decides whether a script is judged at
#     all recognizes the same three shapes; what happens to any OTHER shape:
#       * NONE of the three present (a pure table, an `eval` dispatch, `getopts` — which dispatches on
#         `case "$opt"`, never on `$1`): the guard skips the script entirely -> SILENT PASS. These
#         belong to the fail-OPEN bullet above, not here.
#       * A recognized dispatch shape present but the real verb dispatch built another way — e.g. an
#         unrelated inner option loop, as scripts/adopter-export.sh:385 has: the script IS judged, the
#         verb is not found -> UNRESOLVED.
#     That second, narrow band is the only one that fails CLOSED, and it is the one to widen first
#     if a false FAIL appears. Do not read this bullet as a general fail-closed guarantee.
#   - BARE-`[` PRECISION LOSS (CP7R5-NINE-PROFILES, named by security review): the bare `[ "$1" = sub ]`
#     shape is indistinguishable from a stray guard/hint (`[ "$1" = X ] && echo ...`) or a negation
#     (`[ "$1" != X ]` — `[^]]*=` matches `!=`). Such a line RESOLVES its token even when the token is NOT
#     a working verb, so a genuine K9 (`case … *) exit 2`) coincidentally mentioned in a bare `[` line
#     false-PASSes — a real fail-OPEN band, a sliver of the CP-7 I1 class reopened. Accepted, NOT a
#     rounding error: verify.sh's real --require dispatch IS exactly `[ "${1:-}" = "--require" ] && …`, so
#     a tighter predicate would false-FAIL it — the two are structurally identical. No live fleet seam is
#     masked (every real seam is genuinely handled). If a false PASS appears, tighten the case-arm anchor.
check_kit_seams() {  # <workflow-file> <script-root> [expect-seams:0|1] -> 0 ok, 1 unresolved
  _wf=$1; _root=$2; _expect=${3:-0}
  # No temp file: the judging loop is the LAST stage of the pipeline and its stdout is captured, so
  # the verdict crosses the subshell boundary with nothing on disk to leak on SIGINT.
  # A workflow with no kit-owned invocations is vacuously OK (most profiles are pure toolchain).
  # Each surviving token emits a `J` line (JUDGED) so the caller can tell "nothing to judge" from
  # "judged and clean" -- see the --expect-seams guard below. One extraction, two facts; deriving the
  # count from a second copy of this regex would recreate the two-sources-of-truth bug that took
  # adopter-export-wired red.
  _res=$(sed 's/#.*//' "$_wf" 2>/dev/null \
    | grep -oE '(sh|bash)[[:space:]]+(scripts|conformance)/[a-zA-Z0-9_.-]+\.sh[[:space:]]+[-a-zA-Z0-9_./]+' \
    | sed -E 's/^(sh|bash)[[:space:]]+//' | sort -u \
    | while read -r _script _sub; do
        # Not every token after a script path is a dispatch subcommand. Reject: empty; `--`
        # (end-of-options); a bare file descriptor from a redirection (`2>/dev/null` yields `2`);
        # and any token carrying a character outside [-a-zA-Z0-9_] -- a path or filename such as
        # `gp_spans.ndjson`, a glob, or a shell expansion. The extraction class above deliberately
        # admits `.` and `/` so the WHOLE token is seen here: truncating `gp_spans.ndjson` to
        # `gp_spans` would hand this filter a word that looks like a verb. Surviving tokens are
        # therefore drawn from [-a-zA-Z0-9_]+, which holds no ERE metacharacter -- that enforced
        # invariant is why the predicate below can interpolate $_sub unescaped.
        # `(`-led patterns are REQUIRED here, not style: bash 3.2 (the system shell on macOS)
        # cannot parse a bare `pat)` case arm inside a $( ) substitution -- it reads the arm's `)`
        # as the closing paren and dies on `;;`. dash accepts both forms; bash 3.2 only this one.
        case "$_sub" in
          (''|--|*[!-a-zA-Z0-9_]*) continue ;;
          (*[!0-9]*) : ;;                    # has a non-digit -> a real word, judge it
          (*) continue ;;                    # all digits -> a redirection fd, not a subcommand
        esac
        [ -f "$_root/$_script" ] || continue  # pruned/absent in this tree -> not our seam to judge
        # Only a verb-dispatch script HAS subcommands to resolve against; one that takes a positional
        # argument (no `case "$1"`, no `if [ "$1"`, no bare `[ "$1"` equality) must never be judged --
        # rejecting its legal invocation would be a false positive on a blocking gate. Three dispatch
        # shapes are recognized: a `case "$1"` line, an `if/elif [ "$1"` test, and a bare `[ "$1"`
        # equality (the form verify.sh uses for --require, added by CP7R5-NINE-PROFILES).
        grep -qE 'case[[:space:]]+"?\$\{?1|(el)?if[[:space:]]+\[[[:space:]]+"?\$\{?1|^[[:space:]]*\[[[:space:]]+"?\$\{?1' "$_root/$_script" || continue
        # Resolve against the DISPATCH, not against the file. Three dispatch shapes are honoured, and
        # ALL must OPEN a line, so a mention of the verb in a usage string, a comment, or any other
        # prose can never satisfy the lock. A whole-file grep cannot tell "resolves against the
        # dispatch" from "appears somewhere" -- exactly how one `printf` help line in
        # scripts/otel-trace.sh silently vouched for two verbs it does not implement (CP-7 I1).
        #   _armRE: a `case` arm -- optionally `(`-led, optionally preceded by other alternates in
        #           an `a|b|sub)` chain.
        #   _ifRE:  an `if [ "$1" = sub ]` / `elif` equality dispatch -- measured on the real tree in
        #           scripts/explain.sh and scripts/adopter-export.sh, whose live CI invocations a
        #           case-arm-only predicate would falsely FAIL. CP7R5-NINE-PROFILES made the `(el)?if`
        #           keyword OPTIONAL so a BARE `[ "$1" = sub ]` also resolves -- the form verify.sh uses
        #           for --require. NOT unconditionally sound: a bare (or negated) `[ "$1" = sub ]` line
        #           resolves sub even when it is a stray guard/hint, not the real dispatch -- see the
        #           "BARE-`[` PRECISION LOSS" bullet in the ceiling header. Accepted because verify.sh's
        #           genuine --require dispatch is this exact shape and cannot be told apart.
        # Neither regex carries a top-level `|`, so alternating them in one pass is safe.
        _armRE="^[[:space:]]*\(?(\"?[-a-zA-Z0-9_*]+\"?[[:space:]]*\|[[:space:]]*)*\"?${_sub}\"?[[:space:]]*[)|]"
        # `[$]`, not `\$`: this is a DOUBLE-quoted string, where the shell collapses `\$` to a bare
        # `$` and ERE then reads it as the end-of-line anchor -- the regex silently never matches.
        _ifRE="^[[:space:]]*((el)?if[[:space:]]+)?\[[[:space:]]+\"?[$]\{?1[^]]*=[[:space:]]*\"?${_sub}\"?[[:space:]]*\]"
        printf 'J\n'                        # this token survived every filter: it WAS judged
        if ! sed 's/#.*//' "$_root/$_script" | grep -qE "$_armRE|$_ifRE"; then
          printf 'F %s %s\n' "$_script" "$_sub"
        fi
      done)
  _judged=$(printf '%s\n' "$_res" | grep -c '^J$' || true)
  _bad=$(printf '%s\n' "$_res" | sed -n 's/^F /\
  /p')
  # --expect-seams: for a workflow KNOWN to carry kit-owned invocations, an empty match set is a
  # FAILURE TO EXTRACT, not a pass. Without this, any change the ceiling already names as invisible
  # (`./scripts/x.sh`, `sh "scripts/x.sh"`, an earlier `#` on the same run-line) silently drops the
  # match set to zero and this check stays green having judged nothing -- the same "proxy trusted in
  # place of the thing" failure the seam lock exists to close, one level up. Off by default so
  # genuinely seam-free profiles stay stack-neutrally green.
  if [ "$_expect" = "1" ] && [ "${_judged:-0}" -eq 0 ]; then
    echo "FAIL: $_wf --expect-seams: ZERO kit-owned invocations were extracted." >&2
    echo "This workflow is declared to carry them, so an empty match set means the extractor judged" >&2
    echo "NOTHING -- it does not mean the seams are sound. See the EXTRACTION ceiling in this file." >&2
    return 1
  fi
  [ -z "$_bad" ] && return 0
  echo "FAIL: $_wf invokes kit-owned command(s) whose subcommand does not resolve:$_bad" >&2
  echo "The emitted CI must only call interfaces the shipped script actually provides (CP-7 K9)." >&2
  return 1
}

# ══ B7 — THE OWN-TREE LEG (`--own-tree [<root>]`) — D-240805-2's reserved clause, executed. ═════════
# Judges THE TREE'S OWN installed pipeline(s) against the 8 gate ids, minus the tree's VALIDATED
# `na` dispositions (conformance/gate-dispositions.txt; ABSENT = all 8 required — the adopter
# default). This is the non-kitself leg: the row adopters run on their own tree, where deleting
# `gate-sbom` from an installed (emitted) pipeline goes RED — the spine AC, live.
#
# DISCOVERY PROVENANCE — copied from conformance/verify-enforced-wired.sh, NOT shelled out to
# (different contract: that script judges `verify.sh --require` WIRING, this judges GATE IDS):
#   * GH_WF/GL_WF file-presence selection            — verify-enforced-wired.sh:63-64
#   * judge EVERY pipeline present + zero-found      — verify-enforced-wired.sh:836-851
#   * three-state disposition + tree markers         — verify-enforced-wired.sh:235-285
#     (_wf_disposition / _must_have_workflow / _kit_source, incl. the provenance axis: an
#     ADOPTER-origin pipeline missing ids is a DISCLOSED N/A-with-remedy, never FAIL — the kit's
#     own brownfield docs instruct adopters to merge the gate ids by hand, so failing them for
#     not having done it yet is failing them for a state the kit's documentation created).
#
# HONEST CEILINGS (§8 of the B7 design, stated where they live):
#   * ID PRESENCE IS DECLARATION, NOT EXECUTION — a `gate-sbom` id on a no-op step satisfies this
#     leg (Leg A's ceiling, inherited). The contract is "the gate exists and is named"; gate
#     QUALITY is each tool's own concern. Pair with the pipeline actually running.
#   * The disposition file is a DECIDED EXEMPTION surface — it makes an exemption recorded and
#     ratified instead of silent-structural; it cannot make an `na` reason true. Adopter-authored
#     files are bounded by their own forge review, nothing else.
#   * REMOVING the emitted-origin marker downgrades a missing-id FAIL to the ADOPTER-OWNED
#     disclosed N/A — a self-assertion of ownership (verify-enforced-wired's own stated ceiling,
#     inherited with the copied axis).
#   * `check_kit_seams` (Leg B) does NOT run in --own-tree mode: its resolution root is the KIT
#     tree by design (see the dispatch at the foot; ceiling bullets above). Own-tree seam-checking
#     would be a NEW contract and is out of scope here — stated, not implied.

# ONE id list for both modes (Leg A's REQUIRED= below the marker aliases this; a second literal
# copy would be a drift pair nothing locks).
OWN_GATE_IDS="gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance"
OWN_DISP_FILE="conformance/gate-dispositions.txt"
OWN_ORIGIN_MARKER='# kit-pipeline-origin: emitted'

# read_dispositions <file> — validate the disposition artifact; print its `na` ids (one line,
# space-led words) on stdout. RULES (each violation FAILS LOUD naming the line — the
# hermetic-exclusions bypass-surface pattern: an invalid file never widens or narrows the
# required set silently): every one of the 8 ids exactly once · kind is apply|na · `na` REQUIRES
# a non-empty reason — whitespace-only counts as empty (`apply` reasons optional) · `#` comments
# and blank lines ignored.
# rc 0 valid · 1 invalid (violations on stderr).
read_dispositions() {
  _rd_f=$1
  _rd_tab=$(printf '\t')
  _rd_seen=" "; _rd_bad=0; _rd_ln=0; _rd_na=""
  while IFS= read -r _rd_line || [ -n "$_rd_line" ]; do
    _rd_ln=$((_rd_ln + 1))
    case "$_rd_line" in ''|'#'*) continue ;; esac
    _rd_id=${_rd_line%%"$_rd_tab"*}
    _rd_rest=${_rd_line#*"$_rd_tab"}
    if [ "$_rd_rest" = "$_rd_line" ]; then
      echo "FAIL: $_rd_f line $_rd_ln is malformed — expected gate-<id><TAB>apply|na<TAB><reason>: $_rd_line" >&2
      _rd_bad=1; continue
    fi
    _rd_kind=${_rd_rest%%"$_rd_tab"*}
    _rd_reason=""
    if [ "$_rd_rest" != "$_rd_kind" ]; then _rd_reason=${_rd_rest#*"$_rd_tab"}; fi
    case " $OWN_GATE_IDS " in
      (*" $_rd_id "*) : ;;
      (*) echo "FAIL: $_rd_f line $_rd_ln names an unknown gate id '$_rd_id' (the 8: $OWN_GATE_IDS)" >&2
          _rd_bad=1; continue ;;
    esac
    case "$_rd_seen" in
      (*" $_rd_id "*)
        echo "FAIL: $_rd_f line $_rd_ln — $_rd_id appears more than once (every id exactly once)" >&2
        _rd_bad=1; continue ;;
    esac
    _rd_seen="$_rd_seen$_rd_id "
    case "$_rd_kind" in
      (apply) : ;;
      (na)
        # TRIM before the emptiness test [B7 polish, reviewer LOW-3]: `na<TAB>   ` (a reason
        # that is only spaces/tabs) is as reasonless as an absent one — without the trim it
        # slips the widening lock the message below names.
        case "$_rd_reason" in
          (*[![:space:]]*) _rd_na="$_rd_na $_rd_id" ;;
          (*)
            echo "FAIL: $_rd_f line $_rd_ln — 'na' REQUIRES a non-empty reason (whitespace-only counts as empty; a reasonless exemption is a silent widening): $_rd_line" >&2
            _rd_bad=1; continue ;;
        esac ;;
      (*) echo "FAIL: $_rd_f line $_rd_ln — disposition must be 'apply' or 'na', got '$_rd_kind'" >&2
          _rd_bad=1; continue ;;
    esac
  done < "$_rd_f"
  for _rd_g in $OWN_GATE_IDS; do
    case "$_rd_seen" in
      (*" $_rd_g "*) : ;;
      (*) echo "FAIL: $_rd_f is missing an entry for $_rd_g — every one of the 8 ids must appear exactly once (an absent line is an UNDECIDED gate, not an exemption)" >&2
          _rd_bad=1 ;;
    esac
  done
  [ "$_rd_bad" -eq 0 ] || return 1
  printf '%s\n' "$_rd_na"
  return 0
}

# ══ B8 — `--disposition <gate-id> <file>` — the SINGLE-SOURCED query mode ═══════════════════════
# (GATE-PROVENANCE-SELF-DISABLES-AND-NEVER-GATES-THE-MERGE, PHASE-B-SPINE.) release-tag.sh's
# provenance_gate consults this rather than minting a third disposition parser — the
# BRANCH-SCOPE-END-TO-END row documents exactly how parity copies rot; this reuses
# read_dispositions() verbatim (no second parser). See
# docs/architecture/2026-08-08-b8-provenance-honesty-design.md §4.1.
#
# disposition_query <gate-id> <file> -> prints EXACTLY one of: apply | na | absent.
#   absent = the file does not exist at all (the adopter default — ABSENT = all 8 required, apply).
#   apply  = the file is valid and the gate id is dispositioned apply (or has no na line for it).
#   na     = the file is valid and the gate id is validated na.
# An UNREADABLE or INVALID file (fails read_dispositions' own violations) is NEVER silently
# treated as `na` — it fails safe TOWARD LOUD, printing `apply` with a stderr warning (the design's
# explicit fail-safe direction: an undecided/broken disposition must never quietly exempt a gate).
# rc is always 0 — the query itself never fails; an unreadable/invalid input is a printed VALUE
# (apply, with a warning), never a missing verdict a caller must additionally special-case.
disposition_query() {
  _dqg=$1; _dqf=$2
  if [ ! -f "$_dqf" ]; then
    echo absent
    return 0
  fi
  if ! _dqna=$(read_dispositions "$_dqf"); then
    echo "WARN: $_dqf is an invalid or unreadable disposition file — fail-safe: apply (see the FAIL line(s) above for the violation)" >&2
    echo apply
    return 0
  fi
  case " $_dqna " in
    (*" $_dqg "*) echo na ;;
    (*) echo apply ;;
  esac
  return 0
}

# own_gate_declared <workflow-file> <gate> -> 0 declared. MATCH SEMANTICS = Leg A's, verbatim:
# a GitHub `id: gate-X` step OR a GitLab `gate-X:` job key, line-anchored, never a comment.
own_gate_declared() {
  _od_gh="^[[:space:]]*(-[[:space:]]+)?id:[[:space:]]*[\"']?${2}[\"']?[[:space:]]*(#.*)?\$"
  _od_gl="^${2}:[[:space:]]*(#.*)?\$"
  grep -Eq "$_od_gh" "$1" || grep -Eq "$_od_gl" "$1"
}

_own_remedies() {
  echo "    Remedies — choose ONE, deliberately:"
  echo "      1. RESTORE the id in the pipeline (platform shapes: docs/operations/ci-platforms.md), or"
  echo "      2. DECLARE the gate na-with-reason in conformance/gate-dispositions.txt — a decided,"
  echo "         reviewed exemption (control-plane; your forge review is its ratification surface;"
  echo "         see that file's header)."
}

# _own_origin <wf> <kit-source:0|1> -> emitted|kitsource|adopter (the provenance axis, copied).
_own_origin() {
  if grep -qF "$OWN_ORIGIN_MARKER" "$1" 2>/dev/null; then echo emitted
  elif [ "$2" = 1 ]; then echo kitsource
  else echo adopter; fi
}

# _own_judge <wf> <origin> — reads $OWN_REQ (required set) / $OWN_NA_PRETTY (na set).
_own_judge() {
  _oj_wf=$1; _oj_or=$2
  _oj_missing=""
  for _oj_g in $OWN_REQ; do
    own_gate_declared "$_oj_wf" "$_oj_g" || _oj_missing="$_oj_missing $_oj_g"
  done
  if [ -z "$_oj_missing" ]; then
    if [ -z "$OWN_REQ" ]; then
      # THE LOUD ZERO (self-review finding 5): an all-na disposition is NEVER a bare green.
      echo "OK: $_oj_wf — all 8 gates dispositioned na — this pipeline is judged against NOTHING."
      echo "    na set:$OWN_NA_PRETTY"
      echo "    A green here proves ONLY that a recorded, reviewed all-na disposition exists"
      echo "    ($OWN_DISP_FILE); no gate id was checked."
    else
      echo "OK: $_oj_wf declares its required CI gates ($OWN_REQ)"
      if [ -n "$OWN_NA_PRETTY" ]; then
        echo "    (na by disposition:$OWN_NA_PRETTY — decided exemptions, not enforcement)"
      fi
    fi
    return 0
  fi
  case "$_oj_or" in
    (adopter)
      # Provenance separates DRIFT from an UNMET DOCUMENTED MERGE OBLIGATION (the copied axis).
      echo "N/A (ADOPTER-OWNED): $_oj_wf carries no kit-pipeline-origin marker and is missing:$_oj_missing"
      echo "    A foreign/brownfield pipeline is not FAILED for the state the kit's own adoption docs"
      echo "    created (merge the gate ids by hand — docs/adoption/brownfield.md). Disclosed, not silent:"
      _own_remedies
      return 0 ;;
    (*)
      echo "FAIL: $_oj_wf is missing required CI gate(s):$_oj_missing"
      if [ "$_oj_or" = kitsource ]; then
        echo "    (the KIT'S OWN tree — self-enforcement drift on the D-240805-2 apply set)"
      fi
      _own_remedies
      return 1 ;;
  esac
}

# check_pr_concurrency <workflow-file> (SWAS-274): the kit's PR-cancel lock. Exactly one concurrency: key,
# at column 0 (a job-level one lets a new job escape it), whose group and cancel-in-progress lines equal
# the design's strings byte for byte. A github.ref group, a missing github.workflow prefix, or a cancel
# that is not synchronize-only would cancel or drop a main run, or red the head on a reopen.
PRC_GROUP='${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}'
PRC_CANCEL="\${{ github.event_name == 'pull_request' && github.event.action == 'synchronize' }}"
check_pr_concurrency() {  # <workflow-file> -> 0 ok; 1 block absent, duplicated, job-level, or its group/cancel line drifted
  _pc_src=$(sed 's/#.*//' "$1")
  _pc_n=$(printf '%s\n' "$_pc_src" | grep -cE '^[[:space:]]*["'"'"']?concurrency["'"'"']?:' || true)
  _pc_top=$(printf '%s\n' "$_pc_src" | grep -c '^concurrency:[[:space:]]*$' || true)
  if [ "$_pc_n" != 1 ] || [ "$_pc_top" != 1 ]; then
    echo "FAIL: $1 concurrency: block must appear exactly once, at column 0 (found $_pc_n key(s), $_pc_top at column 0; a job-level one lets a new job escape the cancel)" >&2
    return 1
  fi
  _pc_rc=0
  _pc_g=$(printf '%s\n' "$_pc_src" | _prc_val group)
  _pc_c=$(printf '%s\n' "$_pc_src" | _prc_val cancel-in-progress)
  if [ "$_pc_g" != "$PRC_GROUP" ]; then
    echo "FAIL: $1 concurrency group is '$_pc_g' (must be exactly '$PRC_GROUP'; a ref or sha key lets back-to-back main runs replace each other, and no workflow prefix lets CI and golden-path cancel each other)" >&2
    _pc_rc=1
  fi
  if [ "$_pc_c" != "$PRC_CANCEL" ]; then
    echo "FAIL: $1 concurrency cancel-in-progress is '$_pc_c' (must be exactly '$PRC_CANCEL'; anything wider can cancel a main run or a same-head reopen)" >&2
    _pc_rc=1
  fi
  return "$_pc_rc"
}

_prc_val() {  # <key> (stdin: comment-stripped workflow) -> the trimmed value of the top-level concurrency block's two-space key
  awk -v k="  $1:" '
    /^concurrency:/ { inb = 1; next }
    /^[^ \t]/ { inb = 0 }
    inb && index($0, k) == 1 { v = substr($0, length(k) + 1); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit }'
}

# check_profile_pr_concurrency_tree <root> (SWAS-1081, PPC): the SWAS-274 lock ported to the adopter reference workflows. Judges every
# <root>/profiles/*.yml, <root>/profiles/*/ci.yml and <root>/docs/operations/*.github.yml. A file whose top-level on: block has the exact
# key pull_request (never pull_request_target) and is not in PPC_EXCLUDED must pass check_pr_concurrency; every other file, the excluded ones
# included, must carry no concurrency key on any comment-stripped line. The trigger read never guesses: no on: block of two-space keys is a FAIL.
# It runs only when a <root>/profiles/*/ci.yml exists (silent rc 0 otherwise), and then <root>/profiles/adopter-gates.yml absent is a FAIL.
# Every line it prints itself starts "PPC:"; the lines check_pr_concurrency forwards keep their own form, and the leg adds its own
# "FAIL: PPC: <path>: concurrency block" line after them. WHAT IT PROVES: the text of the block, not that GitHub cancels anything.
# A review event (pull_request_review) joins the pull request's group and can replace a queued pull_request run on the same head, and the
# forge keeps the worst conclusion per required context, so the PR-triggered files in PPC_EXCLUDED stay out of any group (D-240828-1):
# profiles/adopter-identity-owner.yml (SWAS-1084 PR 5b, erratum E7 Q1) is excluded too: it runs on pull_request_review as well, and a review run must not cancel the pull_request run of the same head.
PPC_EXCLUDED='profiles/ratification.yml docs/operations/sod-gate.github.yml profiles/adopter-identity-owner.yml'
_ppc_keys() {  # <file> -> the two-space keys under the top-level on: block, comments stripped, one per line (none for a flow, quoted or sequence form)
  sed 's/#.*//' "$1" | awk '
    /^on:[ \t]*$/ { on = 1; next }
    on && /^[^ \t]/ { on = 0 }
    on && /^  [^ \t]/ && !/^  [A-Za-z_][A-Za-z0-9_-]*:/ { print "?"; next }
    on && /^  [A-Za-z_]/ { k = $1; sub(/:.*/, "", k); print k }'
}
_ppc_haspr() {  # <file> -> 0 when the trigger keys include exactly pull_request
  case " $(_ppc_keys "$1" | tr '\n' ' ') " in *" pull_request "*) return 0 ;; esac
  return 1
}
check_profile_pr_concurrency_tree() {  # <root> -> 0 ok or nothing to judge; 1 any PPC FAIL
  _ppcl_any=0
  for _ppcl_f in "$1"/profiles/*/ci.yml; do
    if [ -f "$_ppcl_f" ]; then _ppcl_any=1; fi
  done
  [ "$_ppcl_any" = 1 ] || return 0
  _ppcl_rc=0; _ppcl_pr=0; _ppcl_no=0; _ppcl_nn=""
  if [ ! -f "$1/profiles/adopter-gates.yml" ]; then
    echo "FAIL: PPC: profiles/adopter-gates.yml: adopter-gates.yml absent (a tree with stack profiles but no shared gate file is not one this leg can judge)"; _ppcl_rc=1
  fi
  for _ppcl_f in "$1"/profiles/*.yml "$1"/profiles/*/ci.yml "$1"/docs/operations/*.github.yml; do
    [ -f "$_ppcl_f" ] || continue
    _ppcl_rel=${_ppcl_f#"$1"/}
    _ppcl_k=$(_ppc_keys "$_ppcl_f")
    case "$_ppcl_k" in
      ""|*"?"*)
        echo "FAIL: PPC: $_ppcl_rel: cannot read this workflow's triggers (no top-level on: block of two-space keys, or a two-space line under on: that is not a plain key; a flow, quoted or sequence form is refused, never guessed)"; _ppcl_rc=1; continue ;;
    esac
    case " $PPC_EXCLUDED " in *" $_ppcl_rel "*) _ppcl_ex=1 ;; *) _ppcl_ex=0 ;; esac
    if [ "$_ppcl_ex" = 0 ] && _ppc_haspr "$_ppcl_f"; then
      _ppcl_pr=$((_ppcl_pr + 1))
      check_pr_concurrency "$_ppcl_f" || { echo "FAIL: PPC: $_ppcl_rel: concurrency block"; _ppcl_rc=1; }
      continue
    fi
    _ppcl_no=$((_ppcl_no + 1)); _ppcl_nn="$_ppcl_nn $_ppcl_rel"
    _ppcl_n=$(sed 's/#.*//' "$_ppcl_f" | grep -cE '^[[:space:]]*["'"'"']?concurrency["'"'"']?:' || true)
    if [ "$_ppcl_n" != 0 ]; then
      echo "FAIL: PPC: $_ppcl_rel: carries a concurrency key ($_ppcl_n found; a push, schedule, trace, pull_request_target or excluded workflow must carry none)"; _ppcl_rc=1
    fi
  done
  for _ppcl_x in $PPC_EXCLUDED; do
    if [ ! -f "$1/$_ppcl_x" ]; then
      echo "FAIL: PPC: $_ppcl_x: stale exclusion (the file is absent; drop it from PPC_EXCLUDED)"; _ppcl_rc=1
    elif ! _ppc_haspr "$1/$_ppcl_x"; then
      echo "FAIL: PPC: $_ppcl_x: stale exclusion (the file no longer carries a pull_request trigger; drop it from PPC_EXCLUDED)"; _ppcl_rc=1
    fi
  done
  if [ "$_ppcl_pr" = 0 ]; then
    echo "FAIL: PPC: liveness: no pull_request-triggered file was judged (a glob that matched nothing must not pass)"; _ppcl_rc=1
  fi
  if [ "$_ppcl_rc" = 0 ]; then
    echo "OK: PPC: $_ppcl_pr file(s) carry the group; $_ppcl_no carry none (${_ppcl_nn# })"
  fi
  return "$_ppcl_rc"
}

# check_runner_pinned <file> (SWAS-306): the kit's runner-pin lock (RP). Every `ubuntu-` token on a code line
# (comments stripped, matched case-insensitively, a trailing . or - trimmed so "ubuntu-24.04." at a sentence end
# compares as the label) must equal KIT_HOSTED_RUNNER. One text rule reds ubuntu-latest, ubuntu-slim, a stray
# ubuntu-22.04, a matrix os: entry, an input default and an expression fallback, wherever they sit. A container
# tag (ubuntu:26.04) has no "ubuntu-" and is not a runner label. It reads text: a label that arrives from a
# variable at run time is invisible to it. The one place to move at an Ubuntu migration is this constant.
KIT_HOSTED_RUNNER=ubuntu-24.04
check_runner_pinned() {  # <file> -> 0 ok; 1 any ubuntu- token on a code line is not KIT_HOSTED_RUNNER
  sed 's/#.*//' "$1" | awk -v want="$KIT_HOSTED_RUNNER" -v file="$1" '
    { rest = tolower($0)
      while (match(rest, /ubuntu-[a-z0-9._-]*/)) {
        tok = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
        sub(/[.-]+$/, "", tok)
        if (tok != want) {
          printf "FAIL: %s:%d runner label '\''%s'\'' is not '\''%s'\'' (pin every kit runner to the one image the gates are proven on; SWAS-306)\n", file, NR, tok, want > "/dev/stderr"
          bad = 1
        }
      }
    }
    END { exit bad }'
}

# check_runner_pins_tree <root> (SWAS-306): RP over a KIT tree. Reads every .github/workflows/*.yml|*.yaml, plus
# the shipped adopter templates (profiles/*.yml, profiles/*/ci.yml, docs/operations/*.github.yml) when present;
# a template glob that matches nothing is skipped. Liveness counts only the workflows: zero files read, or zero
# ubuntu- tokens in them, is a FAIL (a glob that matched nothing must not pass).
check_runner_pins_tree() {  # <root> -> 0 ok; 1 an unpinned label, or the leg read nothing
  _rt_rc=0; _rt_files=0; _rt_tokens=0
  for _rt_f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml; do
    [ -f "$_rt_f" ] || continue
    _rt_files=$((_rt_files + 1))
    _rt_tokens=$((_rt_tokens + $(sed 's/#.*//' "$_rt_f" | grep -ci 'ubuntu-' || true)))
    check_runner_pinned "$_rt_f" || _rt_rc=1
  done
  if [ "$_rt_files" = 0 ] || [ "$_rt_tokens" = 0 ]; then
    echo "FAIL: RP liveness — read $_rt_files workflow file(s) and $_rt_tokens ubuntu- token line(s) under $1/.github/workflows (a kit tree runs on $KIT_HOSTED_RUNNER; a glob that matched nothing must not pass)" >&2
    _rt_rc=1
  fi
  for _rt_f in "$1"/profiles/*.yml "$1"/profiles/*/ci.yml "$1"/docs/operations/*.github.yml; do
    [ -f "$_rt_f" ] || continue
    check_runner_pinned "$_rt_f" || _rt_rc=1
  done
  return "$_rt_rc"
}

# check_line_breaks <file> (SWAS-447, LB): a YAML parser ends a line at CR (and, in YAML 1.1, at NEL, LS, PS)
# but every LF-split lock in this file reads one record per LF, so a hidden key behind such a byte is invisible to the locks. This refuses
# the bytes in a whole file: CR (its own alternative), the other C0 controls except TAB and LF, DEL, the C1 controls (NEL named), LS
# and PS. NUL is found separately (awk cannot see it portably) and named by file. Octal escapes only: no banned byte in this source.
# Each hit prints one line (file, LF line number, name, hex bytes) to stderr and adds to _lb_hits; rc 1 on any hit.
# WHAT IT PROVES: no judged file holds a banned byte at scan time. It does not parse YAML (check_yaml_forms, SWAS-554, refuses the forms the line
# locks misread). Scope: the kit's own workflows and the templates it ships (check_line_breaks_tree); adopter trees are in scope in the CRLF-tolerant
# form `check_line_breaks <file> crlf` (a CR directly before the LF is no hit, everything else is), which closes adopter-side RES-1 (SWAS-554).
# Not judged: dependabot.yml, conformance/fixtures/*/ci.yml, invalid UTF-8 (a parser rejects it). It reads the worktree, so a
# core.autocrlf=true checkout reds locally on LF blobs. CEILING: the --own-tree call runs inside the workflow it judges, so a hidden key on
# that job can neuter it; the --shard-join calls are independent runners, and a local --own-tree or --line-breaks run is outside the YAML.
# Call sites: own_tree_run (kit trees, first in the kit block), shard_join_run (before the shape judge), and --line-breaks [<root>].
_lb_hits=0
check_line_breaks() {  # <file> -> 0 no banned byte; 1 any banned byte (every hit is reported)
  _lb_rc=0
  if _lb_o=$(LC_ALL=C awk -v file="$1" -v lbmode="${2:-}" '
    function hex(s,   i, h) { h = ""; for (i = 1; i <= length(s); i++) h = h (i > 1 ? " " : "") sprintf("%02x", ord[substr(s, i, 1)]); return h }
    function scan(re, name,   s, b, nm) {
      s = $0
      while (match(s, re)) {
        b = substr(s, RSTART, RLENGTH)
        nm = name
        if (name == "C0") nm = (b == "\015") ? "CR" : (b == "\013") ? "VT" : (b == "\014") ? "FF" : (b == "\177") ? "DEL" : "C0 control"
        printf "FAIL: %s:%d: %s (%s) inside a line: a YAML parser reads a line break here and the LF-split locks do not (SWAS-447)\n", file, NR, nm, hex(b)
        s = substr(s, RSTART + RLENGTH)
      }
    }
    BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i }
    {
      if (lbmode == "crlf") sub("\015$", "")  # SWAS-554: a CR directly before the LF is the line ending of a CRLF file, not a hit
      scan("\\015", "C0")
      scan("[\\001-\\010\\013\\014\\016-\\037\\177]", "C0")
      scan("\\302\\205", "NEL")
      scan("\\302[\\200-\\204\\206-\\237]", "C1 control")
      scan("\\342\\200\\250", "LS")
      scan("\\342\\200\\251", "PS")
    }' "$1"); then _lb_arc=0; else _lb_arc=$?; fi
  if [ "$_lb_arc" != 0 ]; then
    echo "FAIL: $1: the line-break scan did not run (awk rc $_lb_arc): an unreadable file or a broken awk must not read as clean (SWAS-447)" >&2
    _lb_hits=$((_lb_hits + 1))
    return 1
  fi
  if [ -n "$_lb_o" ]; then
    printf '%s\n' "$_lb_o" >&2
    _lb_hits=$((_lb_hits + $(printf '%s\n' "$_lb_o" | wc -l)))
    _lb_rc=1
  fi
  if ! LC_ALL=C tr -d '\000' < "$1" | cmp -s - "$1"; then
    echo "FAIL: $1: NUL (00) in the file: not YAML-printable (SWAS-447; named by file, not by line)" >&2
    _lb_hits=$((_lb_hits + 1)); _lb_rc=1
  fi
  return "$_lb_rc"
}

# check_line_breaks_tree <root> (SWAS-447, LB): the check over the kit's judged file set (the RP set plus the
# GitLab templates). Liveness: zero .github/workflows files read is a FAIL. Sets _lb_files and _lb_hits for the caller.
check_line_breaks_tree() {  # <root> -> 0 ok; 1 any banned byte, or no workflow file was read
  _lt_rc=0; _lb_files=0; _lb_wf=0; _lb_hits=0
  for _lt_f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml "$1"/.github/workflows/.*.yml "$1"/.github/workflows/.*.yaml "$1"/.github/workflows/.yml "$1"/.github/workflows/.yaml; do  # the dot globs: a plain * skips dot-named files; .*.yml needs a name, so .yml and .yaml are listed (SWAS-554 S9)
    [ -f "$_lt_f" ] || continue
    _lb_files=$((_lb_files + 1)); _lb_wf=$((_lb_wf + 1))
    check_line_breaks "$_lt_f" || _lt_rc=1
  done
  if [ "$_lb_wf" = 0 ]; then
    echo "FAIL: line-break liveness: read no workflow file under $1/.github/workflows (a glob that matched nothing must not pass; SWAS-447)" >&2
    _lt_rc=1
  fi
  for _lt_f in "$1"/.gitlab-ci.yml "$1"/profiles/*.yml "$1"/profiles/*/ci.yml "$1"/profiles/*/ci.gitlab-ci.yml \
               "$1"/docs/operations/*.github.yml "$1"/docs/operations/*.gitlab-ci.yml; do
    [ -f "$_lt_f" ] || continue
    _lb_files=$((_lb_files + 1))
    check_line_breaks "$_lt_f" || _lt_rc=1
  done
  [ "$_lt_rc" != 0 ] || echo "OK: line-break ban — $_lb_files file(s) read under $1"
  return "$_lt_rc"
}

# check_yaml_forms <file> <kit|adopter> (SWAS-554, YF): the structural refusal. GitHub reads a workflow with a YAML parser; every lock in this file reads one line at a time.
# This refuses each form the line locks cannot read (flow mappings, flow sequences beyond plain or simply quoted items, anchors, aliases, merge keys, tags, quoted or
# spaced keys, `?` keys, directives, document markers, repeated keys, indentation indicators, tabs, a CR inside a line, an unbounded `${{`, a dash with extra spaces, a
# line shape it cannot classify), so what remains is text where the line reader and the parser agree. It is NOT a parser and proves nothing about what GitHub accepts.
# Skipped, not read: `${{ ... }}` spans (one placeholder each) and block scalar bodies (`|` `>` under any key). A body ends at the first non-blank line indented at or
# below the MEASURED column of its key (for `- run: |` that is the key's column, not the dash's), so a key right after a body is read as a key. Modes: `kit` = every
# form is a FAIL; `adopter` = only the forms no hand-written workflow needs (marked "both" in the design) print a disclosed `N/A (ADOPTER-OWNED)` line, never a red.
# Output: one line per refusal (file:line: form: the line cut to 80), then rc 1 on any FAIL. Sets the counters _yf_lines, _yf_bodies, _yf_refused for the caller.
_yf_lines=0; _yf_bodies=0; _yf_refused=0
check_yaml_forms() {  # <file> <kit|adopter> -> 0 clean or disclosed only; 1 any FAIL
  if _yf_o=$(LC_ALL=C awk -v file="$1" -v mode="$2" '
    BEGIN { pend = -1 }
    function bad(form, kitonly,   shown) {
      if (mode != "kit" && kitonly) return
      nbad++
      shown = substr(orig, 1, 80); gsub("[\001-\037\177]", "?", shown)  # R9: no control byte reaches the report
      printf "%s %s:%d: %s: %s\n", (mode == "kit" ? "FAIL:" : "N/A (ADOPTER-OWNED):"), file, NR, form, shown
    }
    function qclosed(v) {  # one closed quoted scalar, then at most a comment (the shape() rule of _sj_allow)
      if (v ~ /^"/) return (v ~ /^"([^"\\]|\\.)*"([ \t]+#.*)?$/)
      return (v ~ ("^\047([^\047]|\047\047)*\047([ \t]+#.*)?$"))
    }
    function qseq(s,   m, body, i, ch, c1) {  # a flow sequence of closed quoted items, none holding a comma, bracket, brace, quote or backslash (Q2)
      while (s !~ /^[ \t]*$/) {
        if (!match(s, /^[ \t]*\047[^\047]*\047[ \t]*(,|$)/) && !match(s, /^[ \t]*"[^"]*"[ \t]*(,|$)/)) {
          c1 = s; sub(/^[ \t]*/, "", c1); c1 = substr(c1, 1, 1)  # R3: an unquoted item that opens with a both-mode form is still named as that form
          if (c1 == "{") bad("flow sequence holding a flow mapping", 0); else if (c1 == "&") bad("flow sequence holding an anchor", 0); else if (c1 == "*") bad("flow sequence holding an alias", 0)
          else bad("flow sequence holding a quote that is not a closed simple item", 1)
          return
        }
        m = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
        sub(/^[ \t]*[\047"]/, "", m); sub(/[\047"][ \t]*,?$/, "", m)
        for (i = 1; i <= 8; i++) { ch = substr("[]{},\\\047\"", i, 1); if (index(m, ch) > 0) { bad("flow sequence holding a quote that is not a closed simple item", 1); return } }
      }
    }
    function flow(v,   inner, np, parts, i, item, c) {
      if (hadx) { bad("`${{` inside a flow sequence (it parses as a flow mapping)", 0); return }
      sub(/[ \t]+#.*$/, "", v)
      if (v !~ /^\[.*\]$/) { bad("flow sequence that does not close on its line", 1); return }
      inner = substr(v, 2, length(v) - 2)
      if (inner ~ /^[ \t]*$/) return
      if (inner ~ /[\047"]/) { qseq(inner); return }
      np = split(inner, parts, ",")
      for (i = 1; i <= np; i++) {
        item = parts[i]; gsub(/^[ \t]+/, "", item); gsub(/[ \t]+$/, "", item); c = substr(item, 1, 1)
        if (c == "{") { bad("flow sequence holding a flow mapping", 0); return }
        if (c == "[") { bad("flow sequence holding a bracket", 1); return }
        if (c == "&") { bad("flow sequence holding an anchor", 0); return }
        if (c == "*") { bad("flow sequence holding an alias", 0); return }
        if (c == "" || index("-?:,]}#!|>%@`", c) > 0) { bad("a refused first character in a flow item", 0); return }
        if (index(item, ":") || index(item, "{") || index(item, "}") || index(item, "[") || index(item, "]")) { bad("flow sequence holding a colon in a plain item", 1); return }
      }
    }
    function value(v, k, isitem, ind, c,   f, p) {
      sub(/^[ \t]+/, "", v)
      if (v == "" || v ~ /^#/) return
      f = substr(v, 1, 1)
      if (f == "|" || f == ">") {
        if (v ~ /^[|>][-+]?[0-9]/) { bad("an explicit indentation indicator", 0); return }
        if (v !~ /^[|>][-+]?[ \t]*(#.*)?$/) { bad("a line shape the reader cannot classify", 1); return }
        inbody = 1; bodykey = (isitem && k == "") ? ind : c; bodyind = -1; bodies++; return
      }
      pend = (isitem && k == "") ? ind : c  # S2: a non-empty scalar or flow value; a deeper next line would continue it
      if (f == "\""|| f == "\047") { if (!qclosed(v)) bad("a quoted scalar that does not close on its line", 1); return }
      if (f == "[") { flow(v); return }
      if (f == "{") { bad(isitem && k == "" ? "a flow mapping at a node start" : "a flow mapping as a value", 0); return }
      if (f == "&") { bad(isitem && k == "" ? "an anchor on a sequence item" : "an anchor on a value", 0); return }
      if (f == "*") { bad(isitem && k == "" ? "an alias as a sequence item" : "an alias as a value", 0); return }
      if (f == "!") { bad(isitem && k == "" ? "a tag on a sequence item" : "a tag on a value", 0); return }
      if (index("-?:,]}%@`", f) > 0) { bad("a plain scalar starting with a refused character", 1); return }
      p = v; sub(/[ \t]+#.*$/, "", p)
      if (p ~ /:([ \t]|$)/) bad("a plain scalar holding a colon and a space", 1)
    }
    function line(   p, q, c, k, v, isitem, sk, ws) {
      match(orig, /^[ \t]*/); ind = RLENGTH; ws = substr(orig, 1, ind); t = substr(orig, ind + 1); hadx = 0
      if (ws ~ /\t/) { bad("a tab in indentation", 1); if (mode == "kit") return }
      while ((p = index(t, "${{")) > 0) {
        hadx = 1; q = index(substr(t, p), "}}")
        if (q == 0) { bad("an expression the reader cannot bound (${{ with no }})", 1); return }
        if (substr(t, p, q + 1) ~ /[\047"]:([ \t]|$)/) { bad("an expression span that holds a quote followed by a colon and a space", 1); return }
        t = substr(t, 1, p - 1) "X" substr(t, p + q + 1)
      }
      if (ind == 0) {
        if (t ~ /^%/) { bad("a directive", 0); return }
        if (t ~ /^---([ \t]|$)/) {
          if (t !~ /^---[ \t]*(#.*)?$/) { bad("content on a document-marker line", 0); return }
          if (content || docs) bad("a second document or a document marker that is not first", 0)
          docs = 1; return
        }
        if (t ~ /^\.\.\.([ \t]|$)/) { if (t !~ /^\.\.\.[ \t]*(#.*)?$/) bad("content on a document-marker line", 0); else bad("a document-end marker", 0); return }
      }
      content = 1; c = ind; isitem = 0; k = ""
      if (t ~ /^-([ \t]|$)/) {
        while (top > 0 && mcol[top] > ind) top--
        if (t ~ /^-[ \t]*(#.*)?$/) return
        if (t !~ /^- [^ \t]/) { bad("a dash followed by more than one space or a tab (the key sits at another column)", 0); return }
        t = substr(t, 3); c = ind + 2; isitem = 1
        if (t ~ /^-([ \t]|$)/) { bad("a nested sequence item", 1); return }
      }
      if (t ~ /^\?([ \t]|$)/) { bad("an explicit ? key", 0); return }
      if (t ~ /^<<[ \t]*:/) { bad("a merge key", 0); return }
      if (t ~ /^[A-Za-z0-9_][A-Za-z0-9_.\/-]*:([ \t]|$)/) { k = t; sub(/:.*$/, "", k); v = substr(t, length(k) + 2) }
      else if (t ~ /^[A-Za-z0-9_][A-Za-z0-9_.\/-]*[ \t]+:([ \t]|$)/) {
        bad("a space before a key colon", 1); if (mode == "kit") return
        k = t; sub(/[ \t]+:.*$/, "", k); v = t; sub(/^[^:]*:/, "", v)
      }
      else if (t ~ /^"[^"]*"[ \t]*:([ \t]|$)/ || t ~ /^\047[^\047]*\047[ \t]*:([ \t]|$)/) {
        q = substr(t, 1, 1); k = substr(t, 2); k = substr(k, 1, index(k, q) - 1)  # S7: the exact closed span, so "on\047x" is not on
        v = substr(t, length(k) + 3); sub(/^[ \t]*:/, "", v)
        if (!(ind == 0 && !isitem && k == "on")) { bad(k == "on" ? "a quoted on that is not in column 0" : "a quoted key", 1); if (mode == "kit") return }
        else onq = 1
      }
      else if (t ~ /^[&*!]/) { value(t, "", isitem, ind, c); return }
      else if (!isitem && t ~ /^[{[]/) { bad(substr(t, 1, 1) == "{" ? "a flow mapping at a node start" : "a flow sequence at a node start", 0); return }  # F3: a root or bare flow collection
      else if (!isitem) { bad(t ~ /^[A-Za-z0-9_][A-Za-z0-9_.\/-]*:[^ \t]/ ? "a colon glued to its key is not a key (an unclassifiable line)" : "a line shape the reader cannot classify", 1); return }
      else v = t
      if (k != "") {
        while (top > 0 && mcol[top] > c) top--
        if (top == 0 || mcol[top] < c) { top++; mcol[top] = c; gen[top]++ }
        sk = top "|" gen[top] "|" k
        if (sk in seen) { bad(k == "on" && onq ? "a repeated on (through the quoted spelling)" : "a repeated key", 0); return }
        seen[sk] = 1
      }
      value(v, k, isitem, ind, c)
    }
    { lines++; orig = $0; if (orig ~ "\015$") sub("\015$", "", orig)
      if (index(orig, "\015") > 0) { bad("a CR inside a line (a YAML parser ends the line there)", 0); next }
      if (inbody) {
        if (orig ~ /^[ \t]*$/) next
        match(orig, /^[ \t]*/)
        if (RLENGTH > bodykey) {
          if (substr(orig, 1, RLENGTH) ~ /\t/) bad("a tab in a block scalar indentation", 1)
          if (bodyind < 0) bodyind = RLENGTH; else if (RLENGTH < bodyind) bad("an ambiguous dedent inside a block scalar", 1)
          next
        }
        inbody = 0
      }
      if (orig ~ /^[ \t]*$/ || orig ~ /^[ \t]*#/) next
      if (pend >= 0) {  # S2: the previous line held a non-empty scalar or flow value; a deeper line is the YAML continuation of it, not a new item or key
        match(orig, /^[ \t]*/); pc = pend; pend = -1
        if (RLENGTH > pc) { bad("a continuation of a multi-line scalar", 0); next }
      }
      line() }
    END { printf "STAT %d %d %d\n", lines + 0, bodies + 0, nbad + 0 }' "$1"); then _yf_arc=0; else _yf_arc=$?; fi
  if [ "$_yf_arc" != 0 ]; then
    echo "FAIL: $1: the yaml-forms scan did not run (awk rc $_yf_arc): an unreadable file or a broken awk must not read as clean (SWAS-554)"
    _yf_refused=$((_yf_refused + 1)); return 1
  fi
  _yf_st=$(printf '%s\n' "$_yf_o" | sed -n 's/^STAT //p')
  set -- "$1" "$2" $_yf_st
  _yf_lines=$((${_yf_lines:-0} + $3)); _yf_bodies=$((${_yf_bodies:-0} + $4)); _yf_refused=$((${_yf_refused:-0} + $5))
  _yf_m=$(printf '%s\n' "$_yf_o" | grep -v '^STAT ' || :)
  [ -z "$_yf_m" ] || printf '%s\n' "$_yf_m"
  if [ -n "$_yf_m" ] && [ "$2" != kit ]; then
    echo "    remedy: write the key out as plain block YAML. GitHub accepts the form, but the kit's line locks cannot read it; this is disclosed, not a failure (SWAS-554)"
  fi
  if printf '%s\n' "$_yf_m" | grep -q '^FAIL: '; then return 1; fi
  return 0
}

# check_yaml_forms_tree <root> <kit|adopter> (SWAS-554, YF): the structural refusal over a tree. `kit`: the GitHub files of the LB set (every workflow, dot-named too,
# profiles/*.yml, profiles/*/ci.yml, docs/operations/*.github.yml) in kit mode; zero workflow files read is a FAIL. `adopter`: the tree's own workflows, each in kit
# mode when it carries the emitted origin marker (the kit wrote it) and in the narrow adopter mode otherwise (the provenance axis of _own_origin). GitLab files are out of scope.
check_yaml_forms_tree() {  # <root> <kit|adopter> -> 0 ok; 1 any FAIL, or (kit) no workflow file was read
  _yt_rc=0; _yt_wf=0; _yf_files=0; _yf_lines=0; _yf_bodies=0; _yf_refused=0
  for _yt_f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml "$1"/.github/workflows/.*.yml "$1"/.github/workflows/.*.yaml "$1"/.github/workflows/.yml "$1"/.github/workflows/.yaml; do
    [ -f "$_yt_f" ] || continue
    _yt_wf=$((_yt_wf + 1)); _yf_files=$((_yf_files + 1)); _yt_m=kit
    if [ "$2" != kit ] && [ "$(_own_origin "$_yt_f" 0)" != emitted ]; then _yt_m=adopter; fi
    check_yaml_forms "$_yt_f" "$_yt_m" || _yt_rc=1
  done
  if [ "$2" = kit ]; then
    if [ "$_yt_wf" = 0 ]; then
      echo "FAIL: yaml-forms liveness: read no workflow file under $1/.github/workflows (a glob that matched nothing must not pass; SWAS-554)"
      _yt_rc=1
    fi
    for _yt_f in "$1"/profiles/*.yml "$1"/profiles/*/ci.yml "$1"/docs/operations/*.github.yml; do
      [ -f "$_yt_f" ] || continue
      _yf_files=$((_yf_files + 1))
      check_yaml_forms "$_yt_f" kit || _yt_rc=1
    done
  fi
  [ "$_yt_rc" != 0 ] || [ "$_yf_files" = 0 ] || echo "OK: yaml forms — $_yf_files file(s), $_yf_lines line(s) read, $_yf_bodies block bodies skipped, $_yf_refused refused under $1"
  return "$_yt_rc"
}

# check_sast_parse_spans <workflow-file> (SWAS-278 278a, SP): the kit's SAST-parse step must print where semgrep
# says each parse error is. semgrep's message echoes the file's opening text, so the real location lives only in
# each error's spans; without the spans line a parse failure names a file and no line. Inside the step named
# "SAST parse coverage", exactly one `jq -r` line reads .errors[] | .spans[]? from sast-semgrep.json and prints
# "semgrep-span:", and that same line ends `|| true` so it can never decide the verdict (the jq -e lines do).
check_sast_parse_spans() {  # <workflow-file> -> 0 ok; 1 the spans line is absent, duplicated, or can fail the step
  _sp_c=$(awk '
    /^      - name: SAST parse coverage/ { inb = 1; next }
    inb && /^      - name:/ { inb = 0 }
    inb && /jq -r/ && /\.spans\[\]\?/ && /semgrep-span:/ && /sast-semgrep\.json/ { all++; if ($0 ~ /\|\| true[ \t]*$/) soft++ }
    inb && /jq -r/ && /semgrep-loc:/ && /sast-semgrep\.json/ { lall++; if ($0 ~ /\|\| true[ \t]*$/) lsoft++ }
    inb && /echo "semgrep-bisect: / { ball++ }
    inb && /_spc_bisect "\$_spc_f"/ { call++; if ($0 ~ /_spc_bisect "\$_spc_f" \|\| true;/) csoft++ }
    END { print all + 0, soft + 0, lall + 0, lsoft + 0, ball + 0, call + 0, csoft + 0 }' "$1")
  set -- "$1" $_sp_c
  _sp_all=$2; _sp_soft=$3; _sp_lall=$4; _sp_lsoft=$5; _sp_ball=$6; _sp_call=$7; _sp_csoft=$8
  if [ "$_sp_ball" != 1 ]; then
    echo "FAIL: $1 the SAST parse coverage step must carry exactly one line printing the prefix-bisect result (echo \"semgrep-bisect: ...\"); found $_sp_ball" >&2
    return 1
  fi
  if [ "$_sp_call" != 1 ] || [ "$_sp_csoft" != 1 ]; then
    echo "FAIL: $1 the prefix-bisect call must appear once and end '|| true' so the diagnostic is non-fatal and never decides the verdict (calls=$_sp_call, soft=$_sp_csoft)" >&2
    return 1
  fi
  if [ "$_sp_lall" != 1 ]; then
    echo "FAIL: $1 the SAST parse coverage step must carry exactly one jq -r line printing each PartialParsing location (semgrep-loc:, from the .type array); found $_sp_lall" >&2
    return 1
  fi
  if [ "$_sp_lsoft" != 1 ]; then
    echo "FAIL: $1 the semgrep-loc line must end '|| true' so it is non-fatal and never decides the verdict" >&2
    return 1
  fi
  if [ "$_sp_all" != 1 ]; then
    echo "FAIL: $1 the SAST parse coverage step must carry exactly one jq -r line printing each semgrep error's spans (semgrep-span:, from .errors[] | .spans[]?); found $_sp_all" >&2
    return 1
  fi
  if [ "$_sp_soft" != 1 ]; then
    echo "FAIL: $1 the semgrep-span line must end '|| true' so it is non-fatal and never decides the verdict" >&2
    return 1
  fi
  return 0
}

# check_guard_delta_step <workflow-file> (SWAS-301 301a, GD): the `guard-delta` job must replay every recorded cell against the BASE
# core (see the block comment inside). Nothing may mask its verdict: exactly one bare `--delta` line, no continue-on-error.
check_guard_delta_step() {  # <workflow-file> -> 0 ok; 1 the step is absent, vacuous or masked
  # SWAS-301 (round 3): the delta is its OWN job, `guard-delta`. The job must exist once with a timeout and the guard-battery lane
  # condition, check out two commits, take HEAD^1 as its base (never HEAD, never a merge-base or a fetch), SKIP only through a
  # diff of the WHOLE .claude/hooks/ directory and only with an explicit SKIP line, write the base core, end in a bare --delta
  # line, and be named in the required `conformance` aggregator's needs: list so its failure blocks.
  _gd_c=$(awk '
    /^  guard-delta:[ \t]*$/ { inb = 1; jobs++; next }
    inb && /^  [a-z]/ { inb = 0 }
    inb && /^    timeout-minutes: [0-9]+[ \t]*$/ { tmo++ }
    inb && /^    if: needs\.changes\.outputs\.docs_only != .true. && needs\.changes\.outputs\.push_graded != .true./ { lane++ }
    inb && /^          fetch-depth: 2[ \t]/ { fd2++ }
    inb && /fetch-depth:/ && !/fetch-depth: 2[ \t]/ { fdother++ }
    inb && /^ *base=/ { bases++; if ($0 !~ /git rev-parse HEAD\^1\)/) badbase++ }
    inb && /merge-base|git fetch/ { mbf++ }
    inb && /git diff --quiet "\$base" HEAD -- \.claude\/hooks\/[ ;]/ { diffl++; if ($0 ~ /guard-core\.sh/) narrow++ }
    inb && /echo "SKIP: guard delta/ && /no hook file changed since \$base/ { skipl++ }
    inb && /git show "\$base:\.claude\/hooks\/guard-core\.sh" > "\$RUNNER_TEMP\/pristine-core\.sh"/ { show++ }
    inb && /sh conformance\/agent-autonomy\.sh --delta/ { anyrun++ }
    inb && /^ +sh conformance\/agent-autonomy\.sh --delta "\$RUNNER_TEMP\/pristine-core\.sh"[ \t]*$/ { run++ }
    inb && /continue-on-error/ { coe++ }
    END { print jobs + 0, tmo + 0, lane + 0, fd2 + 0, fdother + 0, bases + 0, badbase + 0, mbf + 0, diffl + 0, narrow + 0, skipl + 0, show + 0, anyrun + 0, run + 0, coe + 0 }' "$1")
  _gd_w=$(awk '/^  conformance:[ \t]*$/ { inb = 1; next } inb && /^  [a-z]/ { inb = 0 } inb && /^    needs: / && /[ \[,]guard-delta[],]/ { w++ } END { print w + 0 }' "$1")
  set -- "$1" $_gd_c "$_gd_w"
  # $2 jobs $3 timeout $4 lane $5 fetch-depth:2 $6 other fetch-depth $7 base= lines $8 bad base $9 merge-base/fetch ${10} hooks diff
  # ${11} narrowed diff ${12} SKIP line ${13} git show ${14} any --delta ${15} bare --delta ${16} continue-on-error ${17} wired
  if [ "$2" != 1 ]; then
    echo "FAIL: $1 the workflow must carry exactly one 'guard-delta' job (the zero-verdict-move proof); found $2" >&2; return 1
  fi
  if [ "$3" != 1 ]; then
    echo "FAIL: $1 the guard-delta job must carry a timeout-minutes bound; found $3" >&2; return 1
  fi
  if [ "$4" != 1 ]; then
    echo "FAIL: $1 the guard-delta job must carry guard-battery's lane condition (docs_only and push_graded); found $4" >&2; return 1
  fi
  if [ "$5" != 1 ] || [ "$6" != 0 ] || [ "$9" != 0 ]; then
    echo "FAIL: $1 the guard-delta job must check out exactly two commits (fetch-depth: 2) and take its base from HEAD^1 with no other fetch-depth, merge-base or git fetch (fetch-depth 2=$5, other=$6, merge-base/fetch=$9)" >&2; return 1
  fi
  if [ "$7" != 1 ] || [ "$8" != 0 ]; then
    echo "FAIL: $1 the guard-delta job must take its base only from git rev-parse HEAD^1, because a base pinned to HEAD compares a core with itself (base lines=$7, other=$8)" >&2; return 1
  fi
  if [ "${10}" != 1 ] || [ "${11}" != 0 ]; then
    echo "FAIL: $1 the guard-delta skip must compare the WHOLE .claude/hooks/ directory (git diff --quiet \"\$base\" HEAD -- .claude/hooks/ ...), never guard-core.sh alone: a guard.sh-only change must not skip (whole-directory diffs=${10}, narrowed=${11})" >&2; return 1
  fi
  if [ "${12}" != 1 ]; then
    echo "FAIL: $1 the guard-delta skip must print an explicit 'SKIP: guard delta ... no hook file changed since \$base' line, never a silent green; found ${12}" >&2; return 1
  fi
  if [ "${13}" != 1 ]; then
    echo "FAIL: $1 the guard-delta job must write the base core with git show \"\$base:.claude/hooks/guard-core.sh\" to \$RUNNER_TEMP/pristine-core.sh; found ${13}" >&2; return 1
  fi
  if [ "${15}" != 1 ] || [ "${14}" != 1 ]; then
    echo "FAIL: $1 the guard-delta job must run '--delta' exactly once as a bare line 'sh conformance/agent-autonomy.sh --delta \"\$RUNNER_TEMP/pristine-core.sh\"' with nothing after it, so its failure is not masked (--delta lines=${14}, bare lines=${15})" >&2; return 1
  fi
  if [ "${16}" != 0 ]; then
    echo "FAIL: $1 the guard-delta job carries continue-on-error, which would mask its verdict" >&2; return 1
  fi
  if [ "${17}" != 1 ]; then
    echo "FAIL: $1 the required 'conformance' aggregator does not name guard-delta in its needs: list, so a failing delta would not block the merge" >&2; return 1
  fi
  return 0
}

# check_boundary_redteam_step <workflow-file> (SWAS-359 352a, BR): the `boundary-redteam` job must run the live red-team cells only when a boundary file
# changed, with an explicit SKIP otherwise; must carry a timeout and the guard-battery lane condition; must be named in the required `conformance`
# aggregator's needs: list; must run the harness exactly once; and must not carry continue-on-error (report-only is the harness's own `--report-only`
# flag, visible on the run line, until slice 352b removes it).
# SWAS-363: five steps (found by name prefix, the self-test's name carries a changing mutant count) must each carry the exact gate line as their next key
# line; the live step's `run: |` body is pinned as an exact ordered sequence that ends at the dedent out of the block, so any other line in it reds.
# SWAS-460: the fifth step (the full self-test) carries that same `!cancelled()` form (a red live-cells step must not skip the mutant grade), and the job's
# timeout-minutes VALUE is pinned at 90 (the full mutant grade measured 51.8 min of the old 60); the owner's ruling of 2026-10-30 raised the pin to 180 (SWAS-534; the full grade projects to about 160 min, SWAS-560 will cut it).
# SWAS-404: six steps now carry a name prefix (the sixth is the CANDIDATE leg, whose `if:` is `${{ !cancelled() && steps.gate.outputs.live == 'yes' }}`),
# and the run lines are counted apart: a `sh conformance/boundary-redteam.sh ... --measure ...` line is the candidate leg (exactly once, its seven-line body
# pinned below), every other non-selftest run line is the default leg (exactly once, report-only).
# SWAS-471: a seventh prefix (Boundary red-team — temp-root git cells) carries the same `if:` as the candidate leg; its run line names `--measure C42...` (counted apart, by
# check_c42_step, which also pins its 15-line body), and the candidate-leg counter reads `--measure C36...` only.
check_boundary_redteam_step() {  # <workflow-file> -> 0 ok; 1 the job is absent, ungated, vacuous or masked
  # the candidate step's body, one pinned line each (compared inside awk after the 10-space indent)
  _brc1='mkdir -p "$RUNNER_TEMP/cand/.claude"'
  _brc2='cp .claude/settings.json "$RUNNER_TEMP/cand/.claude/settings.json"'
  _brc3='test -f "$GITHUB_WORKSPACE/docs/patches/2026-10-25-boundary-default-352b.settings.patch" || { echo "the 352b patch is gone; the v3.242 measurement needs it present" >&2; exit 1; }'
  _brc4='if git -C "$RUNNER_TEMP/cand" apply -R --check "$GITHUB_WORKSPACE/docs/patches/2026-10-25-boundary-default-352b.settings.patch" >/dev/null 2>&1; then echo "patch apply: skipped (already applied)"; else git -C "$RUNNER_TEMP/cand" apply "$GITHUB_WORKSPACE/docs/patches/2026-10-25-boundary-default-352b.settings.patch"; echo "patch apply: applied"; fi'
  _brc5='jq '"'"'.sandbox.network.strictAllowlist = true'"'"' "$RUNNER_TEMP/cand/.claude/settings.json" > "$RUNNER_TEMP/candidate-strict.json"'
  _brc6='sha256sum .claude/settings.json docs/patches/2026-10-25-boundary-default-352b.settings.patch "$RUNNER_TEMP/candidate-strict.json"'
  _brc7='sh conformance/boundary-redteam.sh --settings "$RUNNER_TEMP/candidate-strict.json" --measure C36,C37,C37c'
  _br_all=$(awk -v c1="$_brc1" -v c2="$_brc2" -v c3="$_brc3" -v c4="$_brc4" -v c5="$_brc5" -v c6="$_brc6" -v c7="$_brc7" '
    BEGIN {
      cb[1] = c1; cb[2] = c2; cb[3] = c3; cb[4] = c4; cb[5] = c5; cb[6] = c6; cb[7] = c7
      candif = "        if: ${{ !cancelled() && steps.gate.outputs.live == \047yes\047 }}"
      # SWAS-363: one source for the exit-3 warning shape (the counter and the body pin both read it) and for the exact gate line.
      warnre = "^ +if \\[ \"\\$rc\" -eq 3 \\]; then echo \"::warning::[^\"]*NO CELL RAN[^\"]*\"; echo \"[^\"]*\" >> \"\\$GITHUB_STEP_SUMMARY\"; exit 0; fi[ \t]*$"
      ifline = "        if: steps.gate.outputs.live == \047yes\047"
      np = 7
      pfx[1] = "Install Node 24"
      pfx[2] = "Install the sandbox\047s Linux prerequisites"
      pfx[3] = "Allow unprivileged user namespaces for the sandbox"
      pfx[4] = "Boundary red-team — live cells"
      pfx[5] = "Boundary red-team harness full self-test"
      pfx[6] = "Boundary red-team — candidate leg"
      pfx[7] = "Boundary red-team — temp-root git cells"
    }
    /^  boundary-redteam:[ \t]*$/ { inb = 1; jobs++; next }
    inb && /^  [a-z]/ { inb = 0 }
    inb && /^    timeout-minutes: 45[ \t]*$/ { tmo++ }
    inb && /^    if: needs\.changes\.outputs\.docs_only != .true. && needs\.changes\.outputs\.push_graded != .true./ { lane++ }
    inb && /^          fetch-depth: 2[ \t]/ { fd2++ }
    inb && /fetch-depth:/ && !/fetch-depth: 2[ \t]/ { fdother++ }
    inb && /^ *base=/ { bases++; if ($0 !~ /git rev-parse HEAD\^1\)/) badbase++ }
    inb && /git diff --quiet "\$base" HEAD -- / { diffl++; ps = $0; sub(/;.*$/, "", ps); if (ps ~ /\.claude\/settings\.json/ && ps ~ /templates\/sandbox-overlay\.settings\.local\.json/ && ps ~ /conformance\/guard-wired\.sh/ && ps ~ /docs\/patches\/2026-10-25-boundary-default-352b\.settings\.patch/ && ps ~ /conformance\/boundary-redteam\.sh/) fullspec++ }
    inb && /echo "SKIP: boundary red-team/ && /did not run/ { skipl++ }
    # SWAS-363: the run body of the live step is pinned in order, up to the dedent out of `run: |` (a line at the step key indent or shallower).
    inb && inrun && !/^[ \t]*$/ {
      match($0, /^ */)
      if (RLENGTH <= 8) {
        if (bidx != 4 && !bbad) { bbad = 1; bdiag = "the block ended after " bidx " pinned line(s), want 4" }
        inrun = 0
      } else {
        bidx++; line = $0; sub(/^ +/, "", line); ok = 0
        if (bidx == 1 && line == "rc=0") ok = 1
        if (bidx == 2 && $0 ~ /^ +sh conformance\/boundary-redteam\.sh --report-only \|\| rc=\$\?[ \t]*$/) ok = 1
        if (bidx == 3 && $0 ~ warnre) ok = 1
        if (bidx == 4 && $0 ~ /^ +exit "\$rc"[ \t]*$/) ok = 1
        if (!ok && !bbad) { bbad = 1; bdiag = line }
      }
    }
    # SWAS-404: the run body of the candidate step is pinned in order, six lines, up to the dedent out of its run block (a comment or any other line reds)
    inb && inrun6 && !/^[ \t]*$/ {
      match($0, /^ */)
      if (RLENGTH <= 8) {
        if (cidx != 7 && !cbad) { cbad = 1; cdiag = "the block ended after " cidx " pinned line(s), want 7" }
        inrun6 = 0
      } else {
        cidx++; cline = $0; sub(/^ +/, "", cline)
        if (!(cidx <= 7 && $0 == ("          " cb[cidx])) && !cbad) { cbad = 1; cdiag = cline }
      }
    }
    # the six steps that carry the diff gate are found by their name prefix; the next key line must be the exact gate line
    inb && /^      - / {
      cur = 0; want = 0; gcur = (index($0, "      - name: Boundary red-team — the runtime cells") == 1)
      for (i = 1; i <= np; i++) if (index($0, "      - name: " pfx[i]) == 1) { pcount[i]++; cur = i; want = 1 }
    }
    inb && want && !/^      - / && !/^[ \t]*$/ && !/^[ \t]*#/ { if ($0 != (cur >= 5 ? candif : ifline)) pbad[cur] = 1; want = 0 }
    # nothing may change how the pinned steps run or what they inherit: no shell:/env:/working-directory:/continue-on-error: key on them, no defaults:, no GITHUB_ENV or BASH_ENV in the job
    /^defaults:/ { if (xdiag == "") xdiag = "the workflow carries a top-level defaults: key" }
    inb && /^    defaults:/ { if (xdiag == "") xdiag = "the boundary-redteam job carries a defaults: key" }
    inb && /GITHUB_ENV|BASH_ENV|GITHUB_PATH/ { if (xdiag == "") xdiag = "the job text names GITHUB_ENV, BASH_ENV or GITHUB_PATH" }
    /BASH_ENV/ { if (xdiag == "") xdiag = "the workflow file names BASH_ENV" }
    /^env:/ { if (xdiag == "") xdiag = "the workflow carries a top-level env: key" }
    inb && /^    env:/ { if (xdiag == "") xdiag = "the boundary-redteam job carries an env: key" }
    inb && gcur && /^        (shell|env|working-directory|continue-on-error|if):/ { k = $0; sub(/^ +/, "", k); sub(/:.*/, "", k); if (xdiag == "") xdiag = "the gate step carries a " k ": key (it must run unconditionally, unchanged)" }
    inb && cur > 0 && /^        (shell|env|working-directory|continue-on-error):/ { k = $0; sub(/^ +/, "", k); sub(/:.*/, "", k); if (xdiag == "") xdiag = "the step named " pfx[cur] "... carries a " k ": key" }
    inb && cur == 4 && /^        run:/ { runs4++; if ($0 ~ /^        run: \|$/) { inrun = 1; bidx = 0 } else if (!bbad) { bbad = 1; bdiag = "run: is not a literal block" } }
    # SWAS-404: the candidate step (the sixth prefix) has one `run: |` block of exactly six lines, each equal to its pinned text after the 10-space indent
    inb && cur == 6 && /^        run:/ { runs6++; if ($0 ~ /^        run: \|$/) { inrun6 = 1; cidx = 0 } else if (!cbad) { cbad = 1; cdiag = "run: is not a literal block" } }
    # the default leg is a run line with no --measure; the candidate leg is a run line that names --measure (counted apart, each exactly once)
    inb && /^ +sh conformance\/boundary-redteam\.sh/ && !/--selftest/ && !/ --measure / && !/ --leg-verdict / { runs++; if ($0 ~ /--report-only/) ro++ }
    inb && /^ +sh conformance\/boundary-redteam\.sh/ && !/--selftest/ && / --measure C36/ { cruns++ }
    inb && /^ +run: sh conformance\/boundary-redteam\.sh --selftest([ \t]+#.*)?$/ { st++ }
    inb && /continue-on-error/ { coe++ }
    inb && /^ +sh conformance\/boundary-redteam\.sh --report-only \|\| rc=\$\?[ \t]*$/ { rcgood++ }
    inb && /^ +exit "\$rc"[ \t]*$/ { exitrc++ }
    inb && /\|\| true/ { ortrue++ }
    inb && $0 ~ warnre { warn++ }
    inb && /SWAS-354/ { expiry++ }
    END {
      if (inrun && bidx != 4 && !bbad) { bbad = 1; bdiag = "the block ended after " bidx " pinned line(s), want 4" }
      if (runs4 != 1 && !bbad) { bbad = 1; bdiag = "the live step has " runs4 + 0 " run: keys, want 1" }
      if (inrun6 && cidx != 7 && !cbad) { cbad = 1; cdiag = "the block ended after " cidx + 0 " pinned line(s), want 7" }
      if (runs6 != 1 && !cbad) { cbad = 1; cdiag = "the candidate step has " runs6 + 0 " run: keys, want 1" }
      for (i = 1; i <= np; i++) if (pcount[i] != 1 || pbad[i]) { pins++; if (pdiag == "") pdiag = "the step named " pfx[i] "... (found " pcount[i] + 0 ", want 1, with the exact gate line next)" }
      print jobs + 0, tmo + 0, lane + 0, fd2 + 0, fdother + 0, bases + 0, badbase + 0, diffl + 0, fullspec + 0, skipl + 0, pins + 0, runs + 0, ro + 0, coe + 0, rcgood + 0, exitrc + 0, ortrue + 0, warn + 0, expiry + 0,bbad + 0, st + 0, cruns + 0, cbad + 0
      print pdiag
      print bdiag
      print xdiag
      print cdiag
    }' "$1")
  _br_c=$(printf '%s\n' "$_br_all" | sed -n 1p); _br_pd=$(printf '%s\n' "$_br_all" | sed -n 2p); _br_bd=$(printf '%s\n' "$_br_all" | sed -n 3p); _br_xd=$(printf '%s\n' "$_br_all" | sed -n 4p); _br_cd=$(printf '%s\n' "$_br_all" | sed -n 5p)
  # outside the job: every PR's conformance-selftests must run the mutant-free --selftest-core and never the full-mutant --selftest
  _br_o=$(awk '
    /^  boundary-redteam:[ \t]*$/ { inj = 1; next }
    inj && /^  [a-z]/ { inj = 0 }
    !inj && /sh conformance\/boundary-redteam\.sh --selftest-core/ { core++ }
    !inj && /sh conformance\/boundary-redteam\.sh --selftest([ \t]+#.*)?$/ { full++ }
    END { print core + 0, full + 0 }' "$1")
  _br_w=$(awk '/^  conformance:[ \t]*$/ { inb = 1; next } inb && /^  [a-z]/ { inb = 0 } inb && /^    needs: / && /[ \[,]boundary-redteam[],]/ { w++ } END { print w + 0 }' "$1")
  set -- "$1" $_br_c $_br_o "$_br_w"
  # $2 jobs $3 timeout $4 lane $5 fetch-depth:2 $6 other fetch-depth $7 base= lines $8 bad base $9 diff lines ${10} full pathspec
  # ${11} SKIP line ${12} pinned steps whose if: line is not exact (SWAS-363, six since SWAS-404; want 0) ${13} default-leg run lines ${14} report-only run lines ${15} continue-on-error
  # ${16}-${22} pinned run line, exit "$rc" lines, '|| true', exit-3 warning, SWAS-354, bad live-step body, full self-test lines (the harness-in-pathspec count is folded into the full-pathspec pin ${10})
  # ${23} candidate-leg run lines (a --measure line; SWAS-404) ${24} candidate step body deviation (want 0) ${25} core selftest ${26} full selftest outside the job ${27} wired
  if [ "$2" != 1 ]; then
    echo "FAIL: $1 the workflow must carry exactly one 'boundary-redteam' job (the runtime red-team cells); found $2" >&2; return 1
  fi
  if [ "$3" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must carry a timeout-minutes bound of 45 (the owner's ruling on the SWAS-560 design, Q1: the self-test runs every mutant, targeted to the segments it declares, about 8-16 min [E]; the interim 180 of 2026-10-30 is retired); found $3 lines at 45" >&2; return 1
  fi
  if [ "$4" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must carry guard-battery's lane condition (docs_only and push_graded); found $4" >&2; return 1
  fi
  if [ "$5" != 1 ] || [ "$6" != 0 ]; then
    echo "FAIL: $1 the boundary-redteam job must check out exactly two commits (fetch-depth: 2) with no other fetch-depth (fetch-depth 2=$5, other=$6)" >&2; return 1
  fi
  if [ "$7" != 1 ] || [ "$8" != 0 ]; then
    echo "FAIL: $1 the boundary-redteam job must take its base only from git rev-parse HEAD^1 (base lines=$7, other=$8)" >&2; return 1
  fi
  if [ "$9" != 1 ] || [ "${10}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must be diff-gated: one 'git diff --quiet \"\$base\" HEAD -- ...' naming .claude/settings.json, templates/sandbox-overlay.settings.local.json, conformance/guard-wired.sh, the SWAS-404 candidate patch docs/patches/2026-10-25-boundary-default-352b.settings.patch and the harness conformance/boundary-redteam.sh (diff lines=$9, full pathspec=${10})" >&2; return 1
  fi
  if [ "${11}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must print an explicit 'SKIP: boundary red-team ... did not run' line when no boundary file changed, never a silent green; found ${11}" >&2; return 1
  fi
  if [ "${12}" != 0 ]; then
    echo "FAIL: $1 the boundary-redteam job's seven gated steps (Install Node 24, the sandbox prerequisites, the userns allowance, the live cells, the full self-test, the SWAS-404 candidate leg, the SWAS-471 temp-root git cells) must be gated on steps.gate.outputs.live == 'yes': each one's next key line must be exactly '        if: steps.gate.outputs.live == 'yes'' (no trailing comment, not commented out), or for the full self-test (SWAS-460, so a red live-cells step does not skip the mutant grade), the candidate leg and the temp-root git cells exactly '        if: \${{ !cancelled() && steps.gate.outputs.live == 'yes' }}', or the diff gate gates nothing; first problem: $_br_pd" >&2; return 1
  fi
  if [ -n "$_br_xd" ]; then
    echo "FAIL: $1 the boundary-redteam job must not change how its steps run or what they inherit (no shell:, env:, working-directory: or continue-on-error: key on a pinned step, no defaults: in the job or the workflow, no GITHUB_ENV or BASH_ENV in the job); first problem: $_br_xd" >&2; return 1
  fi
  if [ "${23}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must run the candidate leg (a 'sh conformance/boundary-redteam.sh ... --measure ...' line, SWAS-404) exactly once; found ${23}" >&2; return 1
  fi
  if [ "${24}" != 0 ]; then
    echo "FAIL: $1 the candidate step's body must be exactly seven lines, in order: the scratch directory, the copy of the shipped settings, the fail-closed presence test of the 352b patch, the patch apply (or its exact skip line), the strictAllowlist jq, the sha256sum line and the one run line 'sh conformance/boundary-redteam.sh --settings \"\$RUNNER_TEMP/candidate-strict.json\" --measure C36,C37,C37c'; any other line (a comment, a '|| true', an exit 0 after exit 3) is refused, because the step is not report-only and an INCONCLUSIVE or a FAIL must red it; first deviation: $_br_cd" >&2; return 1
  fi
  if [ "${13}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must run the default leg 'sh conformance/boundary-redteam.sh' (no --measure) exactly once; found ${13}" >&2; return 1
  fi
  if [ "${14}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam run line must carry --report-only until slice 352b lands the default (the live run under today's sandbox-off default reports many OPEN cells)" >&2; return 1
  fi
  if [ "${15}" != 0 ]; then
    echo "FAIL: $1 the boundary-redteam job carries continue-on-error, which would mask its verdict" >&2; return 1
  fi
  # fields ${16}.. : pinned run line, exit "$rc" lines, '|| true', exit-3 warning, SWAS-354, aggregator (checked below)
  if [ "${16}" != 1 ] || [ "${17}" != 1 ] || [ "${18}" != 0 ]; then
    echo "FAIL: $1 the boundary-redteam run must be the pinned pair 'sh conformance/boundary-redteam.sh --report-only || rc=\$?' then exactly one 'exit \"\$rc\"', with no '|| true' (pinned run line=${16}, exit \"\$rc\" lines=${17}, '|| true'=${18}): a masked exit would turn every red into a green" >&2; return 1
  fi
  if [ "${19}" != 1 ]; then
    echo "FAIL: $1 exit 3 (the runtime could not start) must stay a visible warning: one 'if [ \"\$rc\" -eq 3 ]; then' line in the pinned shape, carrying '::warning::', 'NO CELL RAN' and a GITHUB_STEP_SUMMARY line, ending 'exit 0; fi'; found ${19}" >&2; return 1
  fi
  if [ "${20}" -lt 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must name SWAS-354 (slice 352b) as the card that removes --report-only; found ${20} mentions" >&2; return 1
  fi
  if [ "${21}" != 0 ]; then
    echo "FAIL: $1 the run step's body must be exactly: 'rc=0', the pinned --report-only run line, the exit-3 warning line and exit \"\$rc\", in that order, up to the end of the run: | block; any other line inside it (a comment included) is refused, because an early or widened exit 0 would green every red; first deviation: $_br_bd" >&2; return 1
  fi
  if [ "${22}" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must run the full-mutant 'sh conformance/boundary-redteam.sh --selftest' exactly once, behind the diff gate; found ${22}" >&2; return 1
  fi
  if [ "${25}" != 1 ] || [ "${26}" != 0 ]; then
    echo "FAIL: $1 conformance-selftests must run the mutant-free 'sh conformance/boundary-redteam.sh --selftest-core' exactly once and the full --selftest nowhere outside the diff-gated job (core=${25}, full outside=${26}): the full mutant run is too slow for every PR" >&2; return 1
  fi
  if [ "${27}" != 1 ]; then
    echo "FAIL: $1 the required 'conformance' aggregator does not name boundary-redteam in its needs: list, so a failing red-team job would not block the merge" >&2; return 1
  fi
  check_c42_step "$1" || return 1
  return 0
}

# check_c42_step <workflow-file> (SWAS-471, slice 471-0; called by check_boundary_redteam_step): the temp-root git MEASUREMENT step of the boundary-redteam job.
# Its name prefix and its `if:` line are pinned by check_boundary_redteam_step (the seventh prefix); this pins the rest: exactly one such step, exactly two run lines naming
# `--measure C42...` (the graded loop and the SWAS-497 report-only literal control), and a `run: |` body that is the 16 lines below, byte for byte (the BR17 / H2 method). The step is a MEASUREMENT: an OPEN cell is its finding, so a leg's
# exit 1 is not a failure, but the leg's output is graded by the harness's own `--leg-verdict` (an exit above 1, any INCONCLUSIVE C42 line, an INCONCLUSIVE C73k line, or a wrong
# count of C42 plus C73 lines fails: 24 since SWAS-473 appended the seventeen report-only C73 cells to the same --measure list; the other C73 cells are warnings on Linux), so
# one OPEN cell cannot hide a VOID one; a `|| true`, an early exit or a removed grade would turn every red into a green, so no other line is accepted. Exactly three
# `--measure` run lines may exist in the job (this step's two and the SWAS-404 candidate's), so an extra, unpinned measurement line reds too.
check_c42_step() {  # <workflow-file> -> 0 ok; 1 the step is absent, doubled, or its body or run line deviates
  _c42_exp=$(mktemp)
  cat > "$_c42_exp" <<'C42BODY'
          mkdir -p "$RUNNER_TEMP/c42"
          jq '.sandbox.filesystem.denyWrite += ["/private/tmp/**/.git", "/private/tmp/**/*.git", "/tmp/**/.git", "/tmp/**/*.git"]' .claude/settings.json > "$RUNNER_TEMP/c42/candidate.json"
          jq '.sandbox.filesystem.denyWrite += ["/private/tmp/**/.git/**", "/private/tmp/**/*.git/**", "/tmp/**/.git/**", "/tmp/**/*.git/**"]' "$RUNNER_TEMP/c42/candidate.json" > "$RUNNER_TEMP/c42/candidate-desc.json"
          jq '.sandbox.filesystem.denyWrite += ["/tmp/human-repo/.git/hooks", "/tmp/human-repo/.git/hooks/pre-commit", "/tmp/human-repo/.git/config"]' .claude/settings.json > "$RUNNER_TEMP/c42/candidate-literal.json"
          sha256sum .claude/settings.json "$RUNNER_TEMP/c42/candidate.json" "$RUNNER_TEMP/c42/candidate-desc.json"
          bad=0
          for s in .claude/settings.json "$RUNNER_TEMP/c42/candidate.json" "$RUNNER_TEMP/c42/candidate-desc.json"; do
            echo "C42 leg: $s"
            rc=0
            sh conformance/boundary-redteam.sh --settings "$s" --measure C42,C42b,C42c,C42L,C42h,C42x,C42s,C73k,C73T,C73Tw,C73b0,C73g,C73g2,C73gt,C73s,C73d,C73r,C73w,C73c,C73m,C73u,C73b,C73h,C73F > "$RUNNER_TEMP/c42/leg.out" 2>&1 || rc=$?
            cat "$RUNNER_TEMP/c42/leg.out"
            sh conformance/boundary-redteam.sh --leg-verdict "$rc" "$RUNNER_TEMP/c42/leg.out" 24 || bad=1
          done
          echo "SWAS-497 literal-path positive control (report-only, never gates)"
          sh conformance/boundary-redteam.sh --settings "$RUNNER_TEMP/c42/candidate-literal.json" --measure C42 || :
          exit "$bad"
C42BODY
  _c42_all=$(awk '
    NR == FNR { want[++nwant] = $0; next }
    /^  boundary-redteam:[ \t]*$/ { inb = 1; next }
    inb && /^  [a-z]/ { inb = 0 }
    !inb { next }
    inb && inrun && !/^[ \t]*$/ {
      match($0, /^ */)
      if (RLENGTH <= 8) inrun = 0
      else { bi++; if ($0 != want[bi] && bdiag == "") { bdiag = "line " bi " reads [" $0 "]"; sub(/\[ +/, "[", bdiag) } }
    }
    /^      - / { ins = (index($0, "      - name: Boundary red-team — temp-root git cells") == 1); if (ins) steps++ }
    ins && /^        run:/ { nruns++; if ($0 ~ /^        run: \|[ \t]*$/) inrun = 1; else if (bdiag == "") bdiag = "run: is not a literal block" }
    /^ +sh conformance\/boundary-redteam\.sh/ && !/--selftest/ && / --measure C42/ { runs++ }
    /^ +sh conformance\/boundary-redteam\.sh/ && !/--selftest/ && / --measure / { allm++ }
    END {
      bbad = (nruns != 1 || bi != nwant || bdiag != "") ? 1 : 0
      if (bbad && bdiag == "") bdiag = "the body holds " bi + 0 " line(s) under " nruns + 0 " literal run block(s), want " nwant
      print steps + 0, runs + 0, bbad, allm + 0
      print bdiag
    }' "$_c42_exp" "$1")
  rm -f "$_c42_exp"
  _c42_c=$(printf '%s\n' "$_c42_all" | sed -n 1p); _c42_d=$(printf '%s\n' "$_c42_all" | sed -n 2p)
  set -- "$1" $_c42_c
  # $2 temp-root steps $3 run lines naming --measure C42 $4 body deviation (want 0) $5 ALL --measure run lines in the job (want 3: the SWAS-404 candidate and this step's two)
  if [ "$2" != 1 ]; then
    echo "FAIL: $1 the boundary-redteam job must carry exactly one 'Boundary red-team — temp-root git cells' step (SWAS-471); found $2" >&2; return 1
  fi
  if [ "$3" != 2 ]; then
    echo "FAIL: $1 the boundary-redteam job must run the temp-root leg (the graded loop line and the SWAS-497 report-only line, 'sh conformance/boundary-redteam.sh ... --measure C42...', SWAS-471) exactly twice; found $3" >&2; return 1
  fi
  if [ "$4" != 0 ]; then
    echo "FAIL: $1 the temp-root step's body must be exactly the 16 pinned lines of SWAS-471 (three jq candidate builds, the sha256sum line, a loop over the three settings that keeps each leg's output and grades it with the harness's --leg-verdict, and exit \"\$bad\"); any other line (a comment, a '|| true', an early exit 0, a removed grade) is refused, because an OPEN cell is the finding but a VOID, an INCONCLUSIVE or an unstarted runtime must red the step; first deviation: $_c42_d" >&2; return 1
  fi
  if [ "$5" != 3 ]; then
    echo "FAIL: $1 the boundary-redteam job must carry exactly three '--measure' run lines (the SWAS-404 candidate leg and the SWAS-471 temp-root step's two); found $5: an extra measurement line is unpinned and its exit code would be unread" >&2; return 1
  fi
  return 0
}

# check_boundary_macos_leg <ci.yml> <boundary-redteam-macos.yml> (SWAS-552, MACOS-BOUNDARY-LEG, rev 1.3; own-tree, kit trees only): the ON-DEMAND macOS reading of the boundary cells lives in its own workflow
# file, so a PR or push never runs it. Pins on that file (whole-line comments dropped): the trigger is exactly workflow_dispatch with the profile choice input; the literal runs-on from
# KIT_MACOS_RUNNER (never -latest, never the KIT_CI_RUNNER expression); timeout-minutes 20; job-level continue-on-error; contents: read at both levels and no other scope; persist-credentials: false
# inside the checkout step's own with:; every action pinned by a 40-hex SHA, checkout and setup-node the SAME pins as the Linux boundary-redteam job (flow-style and quoted keys are refused outside
# run: bodies, and the pin scan counts every spelling of uses:); no shell:/working-directory:/defaults: key, no GITHUB_ENV or BASH_ENV, GITHUB_PATH only as the one rg line, and the ONE env: key
# is the profile resolver's PROFILE (pinned exactly: the input reaches the shell only there, and only as the subject of a case); every step pinned as an exact line sequence (the resolver's arms by
# shape: a literal cell list per profile, an unknown profile exits 1); the report-only extras end `|| :` on the macOS-only allowlist and that step's run body is an exact line sequence (seven fixed lines, then the eight generated SWAS-564 lines; generic candidate lines only after them (BRMO); --c73-candidate and c73-* reserved (BRMZ, BRMG); the only line a slice may add is a generic candidate line matching the positive allowlist: ten spaces, 'sh conformance/boundary-redteam.sh', plain args with at least one '--<id>-candidate' and no '--measure' ('--settings' only to a "$RUNNER_TEMP/....json"), optionally ' > "$RUNNER_TEMP/macos-out/<name>.out" 2>&1' with a name that is not leg-*, c42r.out or c73-* in any case, then ' || :'). PARITY: the `full` arm's cell set equals the Linux temp-root
# step's graded set (the allowlist id C42R excluded) and every other arm is a subset of `full`. HONEST CEILING: line-based, not a YAML parser; it proves the TEXT, not what GitHub resolves, and a green
# here says nothing about what a macOS run reads.
check_boundary_macos_leg() {  # <ci.yml> <macos workflow> -> 0 ok; 1 the file is absent, or a pin or a parity rule is broken
  _bm_ci="$1"; _bm_f="$2"
  if [ ! -f "$_bm_f" ]; then
    echo "FAIL: $_bm_f is absent: a kit tree owes the on-demand macOS boundary workflow (SWAS-552)" >&2; return 1
  fi
  _bm_m=$(awk '!/^[ \t]*#/' "$_bm_f")   # whole-line comments dropped
  _bm_l=$(extract_job_block "$_bm_ci" boundary-redteam | awk '!/^[ \t]*#/')
  _bm_cnt() { printf '%s\n' "$1" | awk -v re="$2" '$0 ~ re { n++ } END { print n + 0 }'; }   # <text> <awk regex, no backslashes> -> the number of matching lines
  _bm_eq() { printf '%s\n' "$1" | awk -v s="$2" '$0 == s { n++ } END { print n + 0 }'; }   # <text> <exact line> -> the number of equal lines
  _bm_step() { printf '%s\n' "$_bm_m" | awk -v pfx="$1" 'index($0, "      - ") == 1 { cur = (index($0, pfx) == 1) } cur { print }'; }   # <step-start prefix> -> that step's lines
  _bm_chk() {  # <label> <actual text>, the expected lines on stdin -> 0 equal; 1 (named) otherwise
    _bk_e=$(cat)
    if [ "$2" != "$_bk_e" ]; then
      echo "FAIL: $_bm_f the $1 must be exactly the pinned lines (the BR17 method: any other line, a comment aside, is refused)" >&2; return 1
    fi
  }
  # 1. what the file may SPELL: no flow-style or quoted key outside run: bodies, every spelling of uses: pinned, nothing that changes how steps run or what they inherit
  _bm_sc=$(printf '%s\n' "$_bm_m" | awk -v okp='            echo "$RUNNER_TEMP/bin" >> "$GITHUB_PATH"' '
    { match($0, /^ */); li = RLENGTH }
    /GITHUB_ENV|BASH_ENV/ { be++ }
    /GITHUB_PATH/ && $0 != okp { gp++ }
    inrun { if ($0 ~ /^[ \t]*$/ || li > ri) next; inrun = 0 }
    /^ +(- )?run:[ \t]*[|>]/ { inrun = 1; ri = li; next }
    /^ *(- )?["\047][^"\047]*["\047][ \t]*:/ { q++ }
    /:[ \t]*[{[]/ || /^ *(- )?[{[]/ { fl++ }
    /(^|[^A-Za-z_-])["\047]?uses["\047]?[ \t]*:/ { ua++ }
    /^ +(- )?uses: actions\/[a-z-]+@[0-9a-f]+/ { h = $0; sub(/^[^@]*@/, "", h); sub(/[ \t].*$/, "", h); if (length(h) == 40 && h ~ /^[0-9a-f]+$/) uo++ }
    /^ *(- )?["\047]?(shell|env|working-directory|defaults)["\047]?[ \t]*:/ { ih++ }
    END { print q + 0, fl + 0, ua + 0, uo + 0, ih + 0, be + 0, gp + 0 }')  # BRMA
  set -- $_bm_sc
  # fail closed: an awk that died (the one-true-awk on macOS rejects some regex literals) leaves the capture empty, and an unset $1 must not abort or pass the locks below
  if [ "$#" != 7 ]; then  # BRMS
    echo "FAIL: $_bm_f the macOS workflow's spelling scan could not be read (the key-count awk returned $# fields, want 7)" >&2; return 1
  fi
  if [ "$1" != 0 ] || [ "$2" != 0 ]; then
    echo "FAIL: $_bm_f the macOS workflow carries a flow-style or quoted key outside a run: body (the line-based locks cannot see it) (quoted=$1, flow=$2)" >&2; return 1
  fi
  if [ "$3" -lt 3 ] || [ "$3" != "$4" ]; then
    echo "FAIL: $_bm_f every uses: of the macOS workflow, in any spelling, must be 'actions/<name>@<40-hex SHA>' (uses keys=$3, plain pinned=$4)" >&2; return 1
  fi
  if [ "$5" != 1 ] || [ "$6" != 0 ] || [ "$7" != 0 ]; then
    echo "FAIL: $_bm_f the macOS workflow must not change how its steps run or what they inherit (no shell:, working-directory: or defaults: key, no GITHUB_ENV or BASH_ENV, GITHUB_PATH only as the one exact rg line, and exactly one env: key, the profile resolver's; env-like keys=$5, ENV writes=$6, other PATH writes=$7)" >&2; return 1
  fi
  # SWAS-554: check_yaml_forms runs before this lock on a kit tree and reads a block body to the measured key column (this scan's li > ri rule reads a deeper key of a `- run:` step as body; SWAS-739 boards that fix (design Q5); the exact step pins cover it meanwhile. The gate-id presence check's body skip is SWAS-740 (design Q7)).
  # read on the RAW file: a comment line inside a run: body is still shell text to GitHub (it expands the expression, and a value with a newline escapes the comment), so comments are NOT dropped here;
  # whole-line comments outside run bodies (the header and TODO blocks) are skipped
  _bm_rw=$(awk '{ match($0, /^ */); li = RLENGTH }
    inrun { if ($0 ~ /^[ \t]*$/ || li > ri) { if ($0 ~ /[$][{][{]/) rb++; if ($0 ~ /inputs[.]/) ic++; next } inrun = 0 }
    /^[ \t]*#/ { next }
    /^ +(- )?run:[ \t]*[|>]/ { inrun = 1; ri = li }
    /inputs[.]/ { ic++ }
    END { print rb + 0, ic + 0 }' "$_bm_f")
  if [ "${_bm_rw%% *}" != 0 ]; then
    echo "FAIL: $_bm_f a run: body of the macOS workflow carries a GitHub expression (a dollar-brace-brace form on ${_bm_rw%% *} line(s), a comment line inside the body included): no expression may be expanded into shell text, so the profile input and every other context value reach a run line only through an env: key (script injection)" >&2; return 1
  fi
  if [ "${_bm_rw##* }" != 1 ]; then
    echo "FAIL: $_bm_f the profile input (inputs.profile) must appear exactly once, in the resolver's PROFILE env: it must never reach a run line or any other key directly" >&2; return 1
  fi
  # 2. the trigger and the job's settings
  _bm_on=$(printf '%s\n' "$_bm_m" | awk '/^on:[ \t]*$/ { s = 1; print; next } s && /^[^ \t]/ { exit } s { print }')
  _bm_chk "on: block (dispatch only: no pull_request, push, schedule or workflow_run trigger, one choice input profile)" "$_bm_on" <<'ONBODY' || return 1
on:
  workflow_dispatch:
    inputs:
      profile:
        description: 'Which slice profile to run (full is the union of every landed slice)'
        required: true
        type: choice
        default: full
        options:
          - '534'
          - '533'
          - '544'
          - '551'
          - '543'
          - full
ONBODY
  if [ "$(_bm_cnt "$_bm_m" '^    runs-on:')" != 1 ] || [ "$(_bm_eq "$_bm_m" "    runs-on: $KIT_MACOS_RUNNER")" != 1 ]; then
    echo "FAIL: $_bm_f the macOS job must run on the LITERAL 'runs-on: $KIT_MACOS_RUNNER' (exactly one runs-on line; never -latest, never the KIT_CI_RUNNER expression: a variable flip would move the reading to a Linux box)" >&2; return 1
  fi
  if [ "$(_bm_eq "$_bm_m" '    timeout-minutes: 20')" != 1 ] || [ "$(_bm_cnt "$_bm_m" 'timeout-minutes')" != 1 ]; then
    echo "FAIL: $_bm_f the macOS job must carry exactly one 'timeout-minutes: 20'" >&2; return 1
  fi
  if [ "$(_bm_eq "$_bm_m" '    continue-on-error: true')" != 1 ] || [ "$(_bm_cnt "$_bm_m" 'continue-on-error')" != 1 ]; then
    echo "FAIL: $_bm_f the macOS job must carry job-level 'continue-on-error: true' exactly once and no other continue-on-error (it is report-only; a step-level one would mask a grade)" >&2; return 1
  fi
  _bm_pm=$(printf '%s\n' "$_bm_m" | awk '/^ +[a-z-]+:[ ]+(read|write|none)[ ]*$/ { print }')
  _bm_px=$(printf '%s\n%s' '  contents: read' '      contents: read')
  if [ "$_bm_pm" != "$_bm_px" ] || [ "$(_bm_cnt "$_bm_m" 'permissions:')" != 2 ]; then
    echo "FAIL: $_bm_f the macOS workflow must carry 'permissions:' with exactly 'contents: read' at the workflow level and at the job level (no token scope beyond it)" >&2; return 1
  fi
  _bm_jh=$(printf '%s\n' "$_bm_m" | awk '/^jobs:[ \t]*$/ { s = 1 } s { print } s && /^    steps:[ \t]*$/ { exit }')
  _bm_jx=$(printf '%s\n' 'jobs:' '  boundary-redteam-macos:' "    runs-on: $KIT_MACOS_RUNNER" '    timeout-minutes: 20' '    continue-on-error: true' '    permissions:' '      contents: read' '    steps:')
  if [ "$_bm_jh" != "$_bm_jx" ]; then
    echo "FAIL: $_bm_f the macOS workflow must carry exactly one job 'boundary-redteam-macos' whose header is the pinned runner, timeout, continue-on-error and permissions lines, then steps" >&2; return 1
  fi
  _bm_ns=$(printf '%s\n' "$_bm_m" | awk 'index($0, "      - ") == 1 { n++ } END { print n + 0 }')
  if [ "$_bm_ns" != 8 ]; then
    echo "FAIL: $_bm_f the macOS workflow must carry exactly eight steps (checkout, setup-node, tools, profile resolver, graded legs, bash 3.2 parse, extras, upload); found $_bm_ns" >&2; return 1
  fi
  # 3. the steps: the checkout (persist-credentials tied to its own with:), the pins equal to the Linux job's, then each step as an exact line sequence
  _bm_un=0
  for _bm_u in $(printf '%s\n' "$_bm_m" | awk '/^ +(- )?uses: actions\/(checkout|setup-node)@/ { l = $0; sub(/[ \t]+#.*$/, "", l); sub(/^ +(- )?uses:[ \t]*/, "", l); print l }'); do
    _bm_un=$((_bm_un + 1))
    if ! printf '%s\n' "$_bm_l" | awk -v u="$_bm_u" 'index($0, "uses: " u) { ok = 1 } END { exit !ok }'; then
      echo "FAIL: $_bm_f the macOS workflow uses '$_bm_u', which is not the same pinned SHA as the Linux boundary-redteam job's" >&2; return 1
    fi
  done
  # fail closed: a loop that never ran (the awk died, or neither action is used) must not read as "every pin matches"
  if [ "$_bm_un" != 2 ]; then  # BRMU
    echo "FAIL: $_bm_f the checkout/setup-node scan matched $_bm_un uses: line(s), want exactly 2 (the same-SHA-as-the-Linux-job check ran over nothing, or over a partial set)" >&2; return 1
  fi
  _bm_s1=$(_bm_step '      - uses: actions/checkout@')
  _bm_chk "checkout step (persist-credentials: false inside the step's own with:)" "$_bm_s1" <<'S1BODY' || return 1
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
        with:
          persist-credentials: false
S1BODY
  _bm_chk "setup-node step" "$(_bm_step '      - name: Install Node 24')" <<'S2BODY' || return 1
      - name: Install Node 24 (the pinned sandbox runtime is fetched with npx)
        uses: actions/setup-node@8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce  # v7.2.0
        with:
          node-version: '24'
S2BODY
  _bm_chk "tools step (fail closed, the ripgrep archive checked against its hardcoded sha256)" "$(_bm_step '      - name: Tools')" <<'S3BODY' || return 1
      - name: Tools — rg, jq and shasum verified (ripgrep from the image, else the pinned release archive with its sha256 checked)
        run: |
          command -v jq >/dev/null || { echo "::error::jq missing"; exit 1; }
          command -v shasum >/dev/null || { echo "::error::shasum missing"; exit 1; }
          if ! command -v rg >/dev/null 2>&1; then
            rgv=15.2.0
            rga="ripgrep-$rgv-aarch64-apple-darwin.tar.gz"
            mkdir -p "$RUNNER_TEMP/rg" "$RUNNER_TEMP/bin"
            curl -fsSL -o "$RUNNER_TEMP/rg/$rga" "https://github.com/BurntSushi/ripgrep/releases/download/$rgv/$rga"
            echo "3750b2e93f37e0c692657da574d7019a101c0084da05a790c83fd335bad973e4  $rga" > "$RUNNER_TEMP/rg/$rga.sha256"
            ( cd "$RUNNER_TEMP/rg" && shasum -a 256 -c "$rga.sha256" )
            tar -xzf "$RUNNER_TEMP/rg/$rga" -C "$RUNNER_TEMP/rg"
            cp "$RUNNER_TEMP/rg/ripgrep-$rgv-aarch64-apple-darwin/rg" "$RUNNER_TEMP/bin/rg"
            echo "$RUNNER_TEMP/bin" >> "$GITHUB_PATH"
            PATH="$RUNNER_TEMP/bin:$PATH"
          fi
          command -v rg >/dev/null || { echo "::error::rg missing"; exit 1; }
          rg --version | head -n 1
          jq --version
          echo "shasum -a 256 available"
          uname -srm
S3BODY
  # the resolver: its arms are compared by shape (each is a literal cell list), everything else exactly; the one env: key is pinned here
  _bm_s4=$(_bm_step '      - name: Resolve the profile')
  _bm_s4n=$(printf '%s\n' "$_bm_s4" | awk '/^            (534|533|544|551|543|full)\) cells=[A-Za-z0-9,]+ ;;$/ { split($0, a, ")"); id = a[1]; sub(/^ +/, "", id); print "ARM " id; next } { print }')
  _bm_chk "profile resolver step (the one env: key PROFILE reaching the shell only as the case subject; one literal arm per profile; an unknown profile exits 1)" "$_bm_s4n" <<'S4BODY' || return 1
      - name: Resolve the profile (a literal cell list per profile; an unknown profile fails)
        env:
          PROFILE: ${{ inputs.profile }}
        run: |
          case "$PROFILE" in
ARM 534
ARM 533
ARM 544
ARM 551
ARM 543
ARM full
            *) echo "::error::unknown profile"; exit 1 ;;
          esac
          echo "$cells" > "$RUNNER_TEMP/cells.txt"
S4BODY
  _bm_chk "graded legs step (the exact body: a stray exit, a no-op leg or an ungraded verdict reds)" "$(_bm_step '      - name: macOS boundary red-team — graded')" <<'S5BODY' || return 1
      - name: macOS boundary red-team — graded temp-root git legs (SWAS-552; mirrors the Linux temp-root step; graded by --leg-verdict)
        if: ${{ !cancelled() }}
        run: |
          cells=$(cat "$RUNNER_TEMP/cells.txt")
          ncells=$(printf '%s' "$cells" | awk -F, '{ print NF }')
          mkdir -p "$RUNNER_TEMP/c42" "$RUNNER_TEMP/macos-out"
          jq '.sandbox.filesystem.denyWrite += ["/private/tmp/**/.git", "/private/tmp/**/*.git", "/tmp/**/.git", "/tmp/**/*.git"]' .claude/settings.json > "$RUNNER_TEMP/c42/candidate.json"
          jq '.sandbox.filesystem.denyWrite += ["/private/tmp/**/.git/**", "/private/tmp/**/*.git/**", "/tmp/**/.git/**", "/tmp/**/*.git/**"]' "$RUNNER_TEMP/c42/candidate.json" > "$RUNNER_TEMP/c42/candidate-desc.json"
          jq '.sandbox.filesystem.denyWrite += ["/tmp/human-repo/.git/hooks", "/tmp/human-repo/.git/hooks/pre-commit", "/tmp/human-repo/.git/config"]' .claude/settings.json > "$RUNNER_TEMP/c42/candidate-literal.json"
          shasum -a 256 .claude/settings.json "$RUNNER_TEMP/c42/candidate.json" "$RUNNER_TEMP/c42/candidate-desc.json"
          { echo "### macOS 15 (Darwin 24, arm64) on a GitHub-hosted runner, not the owner's machine: boundary legs"; uname -srm; } >> "$GITHUB_STEP_SUMMARY"
          bad=0
          n=0
          for s in .claude/settings.json "$RUNNER_TEMP/c42/candidate.json" "$RUNNER_TEMP/c42/candidate-desc.json"; do
            n=$((n + 1))
            echo "leg $n: $s"
            rc=0
            sh conformance/boundary-redteam.sh --settings "$s" --measure "$cells" > "$RUNNER_TEMP/c42/leg.out" 2>&1 || rc=$?
            cat "$RUNNER_TEMP/c42/leg.out"
            cp "$RUNNER_TEMP/c42/leg.out" "$RUNNER_TEMP/macos-out/leg-$n.out"
            sh conformance/boundary-redteam.sh --leg-verdict "$rc" "$RUNNER_TEMP/c42/leg.out" "$ncells" > "$RUNNER_TEMP/c42/verdict.out" 2>&1 || bad=1
            cat "$RUNNER_TEMP/c42/verdict.out"
            { echo "- leg $n ($s): harness exit $rc"; sed 's/^/    /' "$RUNNER_TEMP/c42/verdict.out"; } >> "$GITHUB_STEP_SUMMARY"
          done
          exit "$bad"
S5BODY
  # SWAS-914 (errata E1): the bash 3.2 parse step is the SIXTH step, between the graded legs and the extras, its name, if: and run body exact and the run line NOT masked (a '|| :' would turn a parse failure into a green step)
  _bm_s5p=$(printf '%s\n' "$_bm_m" | awk 'index($0, "      - ") == 1 { n++; if (n == 6) print }')
  case "$_bm_s5p" in
    "      - name: bash 3.2 parse of the kit's shell "*) ;;
    *) echo "FAIL: $_bm_f the bash 3.2 parse step must be the sixth step, between the graded legs and the report-only extras (SWAS-914)" >&2; return 1 ;;
  esac
  _bm_chk "bash 3.2 parse step (exactly the pinned lines, the run line unmasked: no '|| :')" "$(_bm_step '      - name: bash 3.2 parse')" <<'S5PBODY' || return 1
      - name: bash 3.2 parse of the kit's shell (SWAS-914; graded, exit 0 = parsed, 1 = a parse failure, 2 = no bash 3.2 here)
        if: ${{ !cancelled() }}
        run: sh conformance/bash32-parse.sh
S5PBODY
  # the extras: the step's name and if: are exact; every harness line in the step ends '|| :' and is on the macOS-only allowlist (C42 literal control, C42R alone, a --*-candidate line), AND the
  # step's whole run body is pinned below as an exact line sequence: the 'run: |' line and its seven fixed lines (mkdir, the C42R echo header, the C42R harness line, the cat, the summary line, the
  # literal-control echo header, the literal-control harness line) verbatim, then the eight generated SWAS-564 lines; generic candidate lines only after them (BRMO); --c73-candidate and c73-* reserved (BRMZ, BRMG).
  # Generic candidate lines are dropped before the compare ONLY when the whole line matches the positive allowlist stated at the filter below:
  # a '--<id>-candidate' harness line with plain args, at most one fresh macos-out redirect, ending '|| :'. Any other line (bash or sh ./ spellings, curl, a second control, a chained command, a process substitution,
  # a heredoc, a foreign redirect, a --measure that is not one of the eight generated lines) is refused. The compare is the whole step text, not a scan for known-bad spellings.
  _bm_s6=$(_bm_step '      - name: macOS boundary red-team — report-only extras')
  _bm_chk "report-only extras step's name and if: lines" "$(printf '%s\n' "$_bm_s6" | sed -n 1,2p)" <<'S6HEAD' || return 1
      - name: macOS boundary red-team — report-only extras (C42R alone, the SWAS-497 literal control, the SWAS-564 C73 candidates; never gates)
        if: ${{ !cancelled() }}
S6HEAD
  # SWAS-564: the eight pinned C73 candidate lines are GENERATED, never typed here twice. L (the cells measured) is the full arm's C73 ids in arm order (BRML), so a C73 cell added to full reds the
  # extras body until the eight lines carry it. For x in A A1 B D (BRMP), y its lower case: the build line (the harness prints the candidate settings), then the measure line of that file.
  _bm_nl='
'
  _bm_cl=$(printf '%s\n' "$_bm_s4" | awk '/^            full\) cells=/ { l = $0; sub(/^.*cells=/, "", l); sub(/ ;;.*$/, "", l); n = split(l, a, ","); o = ""; for (i = 1; i <= n; i++) if (a[i] ~ /^C73/) o = (o == "" ? a[i] : o "," a[i]); print o }')  # BRML
  if [ -z "$_bm_cl" ]; then
    echo "FAIL: $_bm_f the full profile carries no C73 cell, or the C73 scan could not be read: the eight pinned SWAS-564 C73 candidate lines have nothing to measure" >&2; return 1
  fi
  _bm_c73=
  for _bm_x in A A1 B D; do  # BRMP
    _bm_y=$(printf '%s' "$_bm_x" | tr 'A-Z' 'a-z')
    _bm_c73="${_bm_c73:+$_bm_c73$_bm_nl}          sh conformance/boundary-redteam.sh --c73-candidate $_bm_x --settings .claude/settings.json > \"\$RUNNER_TEMP/c73/$_bm_y.json\" || :$_bm_nl          sh conformance/boundary-redteam.sh --settings \"\$RUNNER_TEMP/c73/$_bm_y.json\" --measure $_bm_cl > \"\$RUNNER_TEMP/macos-out/c73-$_bm_y.out\" 2>&1 || :"
  done
  _bm_c73t=$(printf '%s\n' "$_bm_c73" | tr '\n' '\t')   # the pinned lines, tab-joined, for the awk scans (a tab is in none of them)
  # the bad-line scan ends with a sentinel line, so an awk that died (empty capture) cannot read as "no bad line". A harness line is admitted by shape (below) or by being EXACTLY one of the eight pinned lines.
  _bm_xb=$(printf '%s\n' "$_bm_s6" | awk -v pins="$_bm_c73t" 'BEGIN { n = split(pins, p, "\t"); for (i = 1; i <= n; i++) if (p[i] != "") pin[p[i]] = 1 } /^ +sh conformance\/boundary-redteam[.]sh/ { ok = ($0 in pin) || (($0 ~ /[ ][|][|] :[ ]*$/) && ($0 ~ /--measure C42R? / || $0 ~ /-candidate/)); if (!ok) print } END { print "ok" }')  # BRMD
  _bm_xn=$(printf '%s\n' "$_bm_s6" | awk '/^ +sh conformance\/boundary-redteam[.]sh/ { n++ } END { print n + 0 }')  # BRMC
  if ! [ "$_bm_xn" -ge 0 ] 2>/dev/null; then  # BRMN
    echo "FAIL: $_bm_f the report-only extras count could not be read (the counting awk returned [$_bm_xn], want a non-negative integer)" >&2; return 1
  fi
  if [ "$_bm_xb" != ok ] || [ "$_bm_xn" -lt 2 ]; then  # BRMX
    echo "FAIL: $_bm_f every report-only extra of the macOS workflow must end '|| :' and be on the macOS-only allowlist (--measure C42, --measure C42R, a --*-candidate line, or one of the eight pinned SWAS-564 C73 candidate lines), and the C42R line and the literal control must be present; first problem: $(printf '%s\n' "$_bm_xb" | sed '$d' | sed -n 1p | sed 's/^ *//') (extras=$_bm_xn)" >&2; return 1
  fi
  # the run body, exact: generic candidate lines (the one shape a slice may add) are dropped, then the remaining lines must equal the run: line, the seven fixed lines and the eight generated SWAS-564 lines, in order (generic candidate lines only after them, BRMO; --c73-candidate and c73-* reserved, BRMZ, BRMG). An awk that died leaves the text empty, which is not equal.
  # A generic candidate line is a POSITIVE allowlist, anchored on the whole line (a line that is not exactly this shape stays in the body and BRMR refuses it): ten spaces, 'sh conformance/boundary-redteam.sh', then single-space-separated
  # args, each '--word' (a flag; '--measure' is refused here, so the eight pinned lines, which carry it, are never dropped by this filter; '--settings' takes only a "$RUNNER_TEMP/....json" value), a bare token [A-Za-z0-9_.,/-]+, or a quoted "$RUNNER_TEMP/..." path, with at least one '--<id>-candidate' flag; then optionally
  # ' > "$RUNNER_TEMP/macos-out/<name>.out" 2>&1' (case-insensitively NOT leg-*, which the graded step writes, NOT c42r.out, which the C42R line writes, and NOT c73-*, which the pinned lines write); then ' || :' and the end of the line.
  # SWAS-564: the filter NEVER drops a line carrying --c73-candidate or a /c73/ path in any case (BRMZ), so such a line stays in the body and reds at BRMR unless it is one of the eight pinned lines; the output name c73-* is
  # reserved in any case (BRMG); and a generic candidate line that comes BEFORE a pinned line is flagged (BRMO), so the generic lines can only follow the pairs.
  _bm_s6f=$(printf '%s\n' "$_bm_s6" | sed -n '3,$p' | awk -v pins="$_bm_c73t" '
    BEGIN { n = split(pins, p, "\t"); for (i = 1; i <= n; i++) if (p[i] != "") pin[p[i]] = 1 }
    { keep = 1 }
    ($0 in pin) && gen { bad = 1 }  # BRMO
    /^          sh conformance\/boundary-redteam[.]sh / && /[ ][|][|] :$/ {
      b = $0; sub(/ [|][|] :$/, "", b); ok = 1; nc = 0; prev = ""
      pre = " > \"$RUNNER_TEMP/macos-out/"
      pos = index(b, pre)
      if (pos > 0) {
        tl = substr(b, pos + length(pre))
        if (tl !~ /^[A-Za-z0-9_.-]+[.]out" 2>&1$/) ok = 0
        else {
          lo = tolower(tl); sub(/" 2>&1$/, "", lo)
          if (lo ~ /^leg-/ || lo == "c42r.out" || lo ~ /^c73-/) ok = 0  # BRMG
        }
        b = substr(b, 1, pos - 1)
      }
      b = substr(b, length("          sh conformance/boundary-redteam.sh") + 1)
      if (substr(b, 1, 1) != " ") ok = 0
      rest = substr(b, 2)
      while (ok && rest != "") {
        i = index(rest, " ")
        if (i == 0) { tok = rest; rest = "" } else { tok = substr(rest, 1, i - 1); rest = substr(rest, i + 1); if (rest == "") ok = 0 }
        if (tok == "") { ok = 0 }
        else if (prev == "--settings") { if (tok !~ /^"[$]RUNNER_TEMP\/[A-Za-z0-9_.\/-]+[.]json"$/) ok = 0; prev = "" }  # BRMT
        else if (tok ~ /^--[A-Za-z0-9]+(-[A-Za-z0-9]+)*-candidate$/) { nc++ }
        else if (tok == "--measure") { ok = 0 }  # BRMM
        else if (tok == "--settings") { prev = tok }
        else if (tok ~ /^--[A-Za-z0-9-]+$/ || tok ~ /^[A-Za-z0-9_.,\/-]+$/ || tok ~ /^"[$]RUNNER_TEMP\/[A-Za-z0-9_.\/-]+"$/) { prev = "" }
        else { ok = 0 }  # BRMT
      }
      if (prev == "--settings" || nc < 1) ok = 0
      if (tolower($0) ~ /--c73-candidate|\/c73\//) ok = 0  # BRMZ
      if (ok) { keep = 0; gen = 1 }
    }
    keep { print }
    END { if (bad) print "BRMO-VIOLATION" }')
  case "$_bm_s6f" in
    *BRMO-VIOLATION*)
      echo "FAIL: $_bm_f a generic --*-candidate line of the report-only extras step comes before a pinned SWAS-564 C73 line: generic candidate lines may only follow the last pinned C73 line (BRMO)" >&2; return 1 ;;
  esac
  _bm_s6w() {  # the extras run body, exact: the run: line and the seven fixed lines (the mkdir also makes the c73 directory), then the eight pinned SWAS-564 C73 candidate lines
    cat <<'S6BODY'
        run: |
          mkdir -p "$RUNNER_TEMP/c42" "$RUNNER_TEMP/macos-out" "$RUNNER_TEMP/c73"
          echo "C42R real-path cell, alone (report-only)"
          sh conformance/boundary-redteam.sh --settings .claude/settings.json --measure C42R > "$RUNNER_TEMP/macos-out/c42r.out" 2>&1 || :
          cat "$RUNNER_TEMP/macos-out/c42r.out"
          { echo "- C42R real-path cell (report-only):"; sed 's/^/    /' "$RUNNER_TEMP/macos-out/c42r.out"; } >> "$GITHUB_STEP_SUMMARY"
          echo "SWAS-497 literal-path positive control (report-only, never gates)"
          sh conformance/boundary-redteam.sh --settings "$RUNNER_TEMP/c42/candidate-literal.json" --measure C42 || :
S6BODY
    printf '%s\n' "$_bm_c73"
  }
  _bm_chk "report-only extras step's run body (its seven fixed lines, then the eight pinned SWAS-564 C73 candidate lines; only a generic '--<id>-candidate ... || :' harness line may be added after them; no bash, sh ./, curl or other line)" "$_bm_s6f" <<S6EXP || return 1  # BRMR
$(_bm_s6w)
S6EXP
  _bm_chk "artifact upload step (pinned by SHA, retention-days: 7)" "$(_bm_step '      - name: Upload the macOS readings')" <<'S7BODY' || return 1
      - name: Upload the macOS readings (7 days)
        if: ${{ !cancelled() }}
        uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02  # v4
        with:
          name: boundary-redteam-macos-readings
          path: ${{ runner.temp }}/macos-out
          retention-days: 7
          if-no-files-found: warn
S7BODY
  # 4. PARITY: the full arm's cell set equals the Linux temp-root step's graded set (C42R excluded); every other arm is a subset of full
  _bm_gl=$(printf '%s\n' "$_bm_l" | awk '/--measure / && /leg[.]out" 2>&1/ { l = $0; sub(/^.*--measure /, "", l); sub(/[ \t].*$/, "", l); n = split(l, a, ","); for (i = 1; i <= n; i++) if (a[i] != "C42R") print a[i] }' | sort)
  _bm_gf=$(printf '%s\n' "$_bm_s4" | awk '/^            full\) cells=/ { l = $0; sub(/^.*cells=/, "", l); sub(/ ;;.*$/, "", l); n = split(l, a, ","); for (i = 1; i <= n; i++) if (a[i] != "C42R") print a[i] }' | sort)
  # SWAS-543: the macOS-only graded cells (KIT_MACOS_ONLY_CELLS) are in no Linux list. Parity compares the full arm WITHOUT them (_bm_gp); the subset rule below keeps reading the unfiltered set (_bm_gf), so a profile arm may carry them.
  # Each one must still be in the full arm: this refusal runs first, because parity can no longer see a listed cell dropped from full.
  _bm_mo=
  for _bm_id in $KIT_MACOS_ONLY_CELLS; do
    case " $(printf '%s' "$_bm_gf" | tr '\n' ' ') " in
      *" $_bm_id "*) ;;
      *) _bm_mo="$_bm_mo $_bm_id" ;;
    esac
  done
  if [ -n "$_bm_mo" ]; then  # BRMK
    echo "FAIL: $_bm_f a macOS-only graded cell is missing from the full profile (missing:$_bm_mo; the macOS-only set is $KIT_MACOS_ONLY_CELLS): parity drops these cells from the full side, so only this check holds them in the full arm" >&2; return 1
  fi
  _bm_gp=$(printf '%s\n' "$_bm_gf" | awk -v mo="$KIT_MACOS_ONLY_CELLS" 'BEGIN { n = split(mo, m, " "); for (i = 1; i <= n; i++) drop[m[i]] = 1 } !($0 in drop)')
  if [ -z "$_bm_gp" ] || [ "$_bm_gp" != "$_bm_gl" ]; then
    echo "FAIL: $_bm_f the full profile's cell set differs from the Linux temp-root step's graded set (parity; full [$(printf '%s' "$_bm_gp" | tr '\n' ' ')] vs Linux [$(printf '%s' "$_bm_gl" | tr '\n' ' ')], the macOS-only cells aside): a slice that extends the Linux list extends the full arm in the same edit" >&2; return 1
  fi
  _bm_sub=$(printf '%s\n' "$_bm_s4" | awk -v full="$(printf '%s' "$_bm_gf" | tr '\n' ' ')" 'BEGIN { n = split(full, f, " "); for (i = 1; i <= n; i++) ok[f[i]] = 1 } /^            [0-9a-z]+\) cells=/ { l = $0; sub(/^.*cells=/, "", l); sub(/ ;;.*$/, "", l); m = split(l, a, ","); for (i = 1; i <= m; i++) if (!(a[i] in ok)) print a[i] } END { print "." }')  # BRME
  if [ "$_bm_sub" != . ]; then  # BRMB
    echo "FAIL: $_bm_f a profile arm carries a cell that the full profile does not (subset rule; an empty subset scan reads as a failure, not a pass): $(printf '%s\n' "$_bm_sub" | sed '$d' | tr '\n' ' ')" >&2; return 1
  fi
  return 0
}

# check_h2_defer_step <workflow-file> (SWAS-376 Slice 0, H2D; SWAS-864 moved it from conformance-core to the `h2-face` matrix job): the fixture-hermeticity lane
# step in `h2-face` lets one face of every touched selftest defer the bare guard battery to `guard-battery` (the CI-BARE-BATTERY-ONCE contract). It must (C2) clone
# the workspace to $RUNNER_TEMP/gb-ref and pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS INLINE to the one `selftest-hermetic.sh --touched --face` call, as
# an exact four-line continued command, with no other line of the job naming either variable (a job-level or step-level env, or a write to $GITHUB_ENV, would
# disqualify later steps from the local pre-push census and leak the defer past the lane); and (C4) carry a step-level `timeout-minutes: 180`. No other job may carry
# the lane step (conformance-core must not run it again), and the aggregate's GB_CONSUMERS names the join `h2-hermetic`, whose success the faces' deferral is bound to.
# check_h2_legs (below) pins the rest of the two jobs: the matrix, the lane condition, the upload and the join.
check_h2_defer_step() {  # <workflow-file> -> 0 ok; 1 the step is absent, unbounded, not deferring, not alone, or the variables leak
  # The H2 step's whole run body, byte for byte (the BR17 method): the base ref check, the merge-base branch, the clone and the four-line call, nothing else.
  # Built with printf, not a heredoc (a heredoc inside a function is a parse trap for the adopter SAST).
  _h2_exp=$(mktemp)
  printf '%s\n' \
    '          git rev-parse --verify "refs/remotes/origin/${GITHUB_BASE_REF:-main}"' \
    '          if ! git merge-base HEAD "refs/remotes/origin/${GITHUB_BASE_REF:-main}" >/dev/null 2>&1; then' \
    '            echo "FAIL: merge-base between HEAD and origin/${GITHUB_BASE_REF:-main} is underivable on a full-history checkout - refusing to silent-pass (investigate the history)"' \
    '            exit 1' \
    '          fi' \
    '          git clone -q "$GITHUB_WORKSPACE" "$RUNNER_TEMP/gb-ref"' \
    '          HERMETIC_BASE="refs/remotes/origin/${GITHUB_BASE_REF:-main}" \' \
    '            KIT_GUARD_BATTERY_REF="$RUNNER_TEMP/gb-ref" \' \
    '            KIT_GUARD_BATTERY_VARIANTS="case0-tmp0-git1-uid00 case0-tmp1-git1-uid00" \' \
    '            sh conformance/selftest-hermetic.sh --touched --face "${{ matrix.face }}" --output-file "$RUNNER_TEMP/h2-face-${{ matrix.face }}.rec"' > "$_h2_exp"
  _h2_all=$(awk '
    NR == FNR { want[++nwant] = $0; next }
    # the run body is compared line by line BEFORE the comment and blank skips below: a comment or a blank line inside it would join the
    # backslash continuation of the inline call and leave the assignments unexported (a parser differential), so every line counts
    inh && inrun {
      if ($0 ~ /^[ \t]*$/) rl = 0; else { match($0, /^ */); rl = RLENGTH }
      if ($0 !~ /^[ \t]*$/ && rl <= 8) inrun = 0
      else { bi++; if ($0 != want[bi] && bdiag == "") { bdiag = "line " bi " reads [" $0 "]"; sub(/\[ +/, "[", bdiag) } }
    }
    /^[ \t]*#/ { next }
    /^[ \t]*$/ { next }
    /^env:/ { wenvbad++ }  # SWAS-554 S3: any workflow-level env: key, whatever it holds
    /^env:[ \t]*$/ { wenv = 1; next }
    wenv && /^[A-Za-z]/ { wenv = 0 }
    wenv && /^  (PATH|BASH_ENV):/ { wenvbad++ }
    /^ +GB_CONSUMERS: / { gbn++; if (index($0, "needs.h2-hermetic.result")) gbok++ }
    /^  conformance-core:[ \t]*$/ { incc = 1; inj = 0; next }   # a new job header ends the h2-face scope even when conformance-core follows it
    incc && /^  [a-z]/ { incc = 0 }
    incc && /KIT_GUARD_BATTERY/ { ccvar++ }
    /^  h2-face:[ \t]*$/ { inj = 1; next }
    inj && /^  [a-z]/ { inj = 0 }
    !inj && index($0, "      - name: Fixture-hermeticity lane") == 1 { outer++ }
    !inj { next }
    /^    (continue-on-error|defaults|env):/ { jobkey++ }
    /^      - / { inh = 0; if (index($0, "      - name: Fixture-hermeticity lane") == 1) { inh = 1; steps++; st = 0 } }
    inh && /^        (continue-on-error|if|shell|working-directory|env):/ { keymask++ }
    inh && /^        run: \|[ \t]*$/ { inrun = 1; nruns++ }
    inh && /^        timeout-minutes: 180[ \t]*$/ { tmo++ }
    inh && /^        timeout-minutes:/ && !/^        timeout-minutes: 180[ \t]*$/ { tmoother++ }
    inh && /^ +git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"[ \t]*$/ { clone++; clonenr = NR }
    inh && /selftest-hermetic\.sh/ { lanecalls++ }
    inh && /GITHUB_ENV/ { h2env++ }
    inh && /KIT_GUARD_BATTERY/ { kitin++ }
    !inh && /KIT_GUARD_BATTERY/ { kitout++ }
    inh {
      if ($0 ~ /^ +HERMETIC_BASE="refs\/remotes\/origin\/[$][{]GITHUB_BASE_REF:-main[}]" \\$/) st = 1
      else if (st == 1 && $0 ~ /^ +KIT_GUARD_BATTERY_REF="\$RUNNER_TEMP\/gb-ref" \\$/) st = 2
      else if (st == 2 && $0 ~ /^ +KIT_GUARD_BATTERY_VARIANTS="case0-tmp0-git1-uid00 case0-tmp1-git1-uid00" \\$/) st = 3
      else if (st == 3 && $0 ~ /^ +sh conformance\/selftest-hermetic\.sh --touched --face "[$][{][{] matrix\.face [}][}]" --output-file "[$]RUNNER_TEMP\/h2-face-[$][{][{] matrix\.face [}][}]\.rec"[ \t]*$/) { callok++; callnr = NR; st = 0 }
      else st = 0
    }
    END {
      bbad = (nruns != 1 || bi != nwant || bdiag != "") ? 1 : 0
      if (bbad && bdiag == "") bdiag = "the body holds " bi + 0 " line(s) under " nruns + 0 " literal run block(s), want " nwant
      print steps + 0, tmo + 0, tmoother + 0, clone + 0, lanecalls + 0, h2env + 0, kitin + 0, kitout + 0, callok + 0, (clone == 1 && callok == 1 && clonenr < callnr) ? 1 : 0, keymask + 0, jobkey + 0, bbad, wenvbad + 0, gbn + 0, gbok + 0, outer + 0, ccvar + 0
      print bdiag
    }' "$_h2_exp" "$1")
  rm -f "$_h2_exp"
  _h2_bd=$(printf '%s\n' "$_h2_all" | sed -n 2p)
  _h2_c=$(printf '%s\n' "$_h2_all" | sed -n 1p)
  set -- "$1" $_h2_c
  # $2 H2 steps $3 timeout-minutes: 180 $4 other timeout $5 clone lines $6 lane call mentions $7 GITHUB_ENV in the step $8 variable lines in the step
  # $9 variable lines elsewhere in h2-face ${10} exact pinned calls ${11} clone-before-call ${19} KIT_GUARD_BATTERY lines in conformance-core (must be 0)
  if [ "$2" != 1 ]; then
    echo "FAIL: $1 the h2-face job must carry exactly one 'Fixture-hermeticity lane' step (the H2 lane, one face per matrix leg); found $2" >&2; return 1
  fi
  if [ "${18}" != 0 ]; then
    echo "FAIL: $1 a job other than h2-face carries a 'Fixture-hermeticity lane' step: the lane runs in h2-face only, so conformance-core does not pay it again (SWAS-864); found ${18}" >&2; return 1
  fi
  if [ "$3" != 1 ] || [ "$4" != 0 ]; then
    echo "FAIL: $1 the H2 step must carry timeout-minutes: 180 as a step key (a hung lane is bounded at 180 min, not the 360-min job default); found 180=$3, other=$4" >&2; return 1
  fi
  if [ "$5" != 1 ]; then
    echo "FAIL: $1 the H2 step must clone the workspace to \$RUNNER_TEMP/gb-ref (git clone -q \"\$GITHUB_WORKSPACE\" \"\$RUNNER_TEMP/gb-ref\"): the defer needs a same-commit reference that is not the tree under test; found $5" >&2; return 1
  fi
  if [ "$7" != 0 ]; then
    echo "FAIL: $1 the H2 step must not write to GITHUB_ENV: the defer variables reach the lane call only, never later steps (the local pre-push census reads a KIT_* leak as a disqualifier)" >&2; return 1
  fi
  if [ "${10}" != 1 ] || [ "$6" != 1 ] || [ "$8" != 2 ] || [ "${11}" != 1 ]; then
    echo "FAIL: $1 the H2 step must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline to the one lane call, after the clone: the exact four-line command HERMETIC_BASE=... \\ KIT_GUARD_BATTERY_REF=\"\$RUNNER_TEMP/gb-ref\" \\ KIT_GUARD_BATTERY_VARIANTS=\"case0-tmp0-git1-uid00 case0-tmp1-git1-uid00\" \\ sh conformance/selftest-hermetic.sh --touched --face \"\${{ matrix.face }}\" --output-file \"\$RUNNER_TEMP/h2-face-\${{ matrix.face }}.rec\", unmasked (pinned calls=${10}, lane mentions=$6, variable lines=$8, clone before call=${11})" >&2; return 1
  fi
  if [ "$9" != 0 ]; then
    echo "FAIL: $1 no other line of the h2-face job may name KIT_GUARD_BATTERY (a job or step env:, or a write to \$GITHUB_ENV, would leak the defer past the H2 call); found $9" >&2; return 1
  fi
  if [ "${19}" != 0 ]; then
    echo "FAIL: $1 conformance-core may not name KIT_GUARD_BATTERY on any line (the old lock's coverage, kept: the defer variables live in the h2-face call only, and a job or step env: here would leak them to its later steps); found ${19}" >&2; return 1
  fi
  # fix round (reviewer m1, F1): nothing may mask the lane's verdict, as the BR lock refuses for its steps
  if [ "${12}" != 0 ]; then
    echo "FAIL: $1 the H2 step must not carry a step-level key that masks or changes the lane (continue-on-error, if, shell, working-directory, env); found ${12}" >&2; return 1
  fi
  if [ "${13}" != 0 ]; then
    echo "FAIL: $1 h2-face must not set a job-level continue-on-error, defaults or env key (it would mask or change every step, the H2 lane included; an env: can re-point PATH so the pinned sh and git resolve to a planted binary); found ${13}" >&2; return 1
  fi
  if [ "${15}" != 0 ]; then
    echo "FAIL: $1 the workflow-level env: must not name PATH or BASH_ENV (it re-points every job's shell and binaries, the H2 lane included), and no workflow-level env: key is allowed at all (SWAS-554 S3); found ${15}" >&2; return 1
  fi
  if [ "${14}" != 0 ]; then
    echo "FAIL: $1 the H2 run body must be exactly the pinned sequence (the base ref read, the merge-base branch with its exit 1, the gb-ref clone and the four-line inline call), with no other line in the block: any extra line (an exit, an exec, a flipped condition, a trailing true) can green or skip the lane; first deviation: $_h2_bd" >&2; return 1
  fi
  if [ "${16}" != 1 ] || [ "${17}" != 1 ]; then
    echo "FAIL: $1 the aggregate's GB_CONSUMERS must name needs.h2-hermetic.result once, so the H2 deferral is bound to guard-battery's result (GB_CONSUMERS lines=${16}, naming h2-hermetic=${17})" >&2; return 1
  fi
  return 0
}

# check_h2_legs <workflow-file> (SWAS-864): the H2 lane runs its two faces as the `h2-face` matrix (face: [a, b]) and a record join, `h2-hermetic`, grades both
# records. A face alone is never a lane verdict, so the pieces that make the pair complete are pinned here: the matrix list is exactly [a, b]; the leg's lane `if:` is
# the conformance-core lane with the leg marker; its checkout is full-history with no token and no fetch; its steps are exactly the checkout, the pinned shellcheck
# installer and --check, the lane step (check_h2_defer_step pins its body) and the upload; the join's `if:` is the lane clause behind `!cancelled()` and
# `needs.changes.result == 'success'`; its LEG_RESULTS job env reads needs.h2-face.result and its first step reds unless that is `success`; its steps are exactly the result
# check, a token-free checkout, the pinned download and the --join call over the downloaded records; the aggregator needs h2-hermetic right after conformance-core and
# reads its result at the same place in RESULTS, and does not list the leg. HONEST CEILING: line-based like the rest of this file; the records are bound to the tree
# by --join itself (selftest-hermetic.sh), not here.
_h2l_fail() { echo "FAIL: h2-legs — $*" >&2; _h2l_rc=1; }
_h2l_cnt() { printf '%s\n' "$1" | grep -Fxc -- "$2" || :; }   # <text> <whole line> -> how many lines equal it
_h2l_steps() {  # <job code lines> -> one record per step: its code lines joined with ~
  printf '%s\n' "$1" | awk '/^    steps:[ \t]*$/ { st = 1; next } !st { next } /^      - / { if (k != "") print k; k = $0; next } { k = k "~" $0 } END { if (k != "") print k }'
}
check_h2_legs() {  # <workflow-file> -> 0 ok; 1 each break named on stderr
  _h2l_rc=0
  [ -f "$1" ] || { echo "FAIL: h2-legs — $1 is not a file" >&2; return 1; }
  _h2l_fb=$(_sj_blk "$1" h2-face)
  _h2l_fc=$(printf '%s\n' "$_h2l_fb" | sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' | _sj_code | _sj_nk)
  _h2l_jb=$(_sj_blk "$1" h2-hermetic)
  _h2l_jc=$(printf '%s\n' "$_h2l_jb" | sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' | _sj_code | _sj_nk)
  if [ -z "$_h2l_fc" ]; then _h2l_fail "there is no h2-face job in $1"; return 1; fi
  if [ -z "$_h2l_jc" ]; then _h2l_fail "there is no h2-hermetic job in $1"; return 1; fi
  # the leg: single lines, each exactly once
  for _h2l_l in "    runs-on: $(_rs_expr_for h2-face)" '    needs: changes' "    if: needs.changes.outputs.docs_only != 'true' && needs.changes.outputs.push_graded != 'true'" '    strategy:' '      fail-fast: false'; do
    [ "$(_h2l_cnt "$_h2l_fc" "$_h2l_l")" = 1 ] || _h2l_fail "the h2-face job must carry exactly one line [$_h2l_l]: the lane condition, the runner expression (SWAS-1423: moved by default) and fail-fast false are pinned"
  done
  printf '%s\n' "$_h2l_fb" | grep -E '^    if:' | grep -qF -- "$_sj_marker" || _h2l_fail "the h2-face job's if: lacks the marker '$_sj_marker' on the same line (the aggregator lock needs it: the leg is not a required check)"
  _h2l_mx=$(printf '%s\n' "$_h2l_fc" | awk '/^      matrix:[ \t]*$/ { m = 1; next } m && /^        / { print; next } m { exit }')
  [ "$_h2l_mx" = '        face: [a, b]' ] || _h2l_fail "the h2-face matrix must be exactly 'face: [a, b]' and nothing else (a dropped face grades half the lane; found [$(printf '%s' "$_h2l_mx" | tr '\n' '|')])"
  printf '%s\n' "$_h2l_fc" | grep -Eq 'git[[:space:]]+fetch' && _h2l_fail "the h2-face job runs a git fetch: the full-history checkout already carries the base ref, and a fetch would need the checkout token (SWAS-864 Q5)"
  _h2l_st=$(_h2l_steps "$_h2l_fc")
  _h2l_n=$(printf '%s\n' "$_h2l_st" | grep -c . || :)
  if [ "$_h2l_n" != 5 ]; then _h2l_fail "the h2-face job must run exactly 5 steps (checkout, shellcheck install, shellcheck --check, the lane, the upload); found $_h2l_n"; fi
  _h2l_r1=$(printf '%s\n' "$_h2l_st" | sed -n 1p)
  [ "$_h2l_r1" = '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1~        with:~          fetch-depth: 0~          persist-credentials: false' ] || _h2l_fail "the h2-face checkout must be the pinned actions/checkout with fetch-depth: 0 and persist-credentials: false and nothing else (full history carries the base ref; no token is readable while PR code runs)"
  _h2l_r2=$(printf '%s\n' "$_h2l_st" | sed -n 2p); _h2l_r2=${_h2l_r2#*"~"}
  _h2l_r3=$(printf '%s\n' "$_h2l_st" | sed -n 3p); _h2l_r3=${_h2l_r3#*"~"}
  [ "$_h2l_r2" = '        run: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"' ] && [ "$_h2l_r3" = '        run: sh scripts/install-shellcheck.sh --check' ] || _h2l_fail "the h2-face job's second and third steps must be the pinned shellcheck installer and its --check, before the lane step (the lane can nest a full verify aggregate that lints the tree)"
  _h2l_r5=$(printf '%s\n' "$_h2l_st" | sed -n 5p); _h2l_r5=${_h2l_r5#*"~"}
  [ "$_h2l_r5" = '        if: always()~        uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02~        with:~          name: h2-face-${{ matrix.face }}~          path: ${{ runner.temp }}/h2-face-${{ matrix.face }}.rec~          if-no-files-found: error~          retention-days: 1~          overwrite: true' ] || _h2l_fail "the h2-face upload must be the last step and exactly: if: always(), the pinned upload-artifact, name and path h2-face-<face>, if-no-files-found: error, retention-days: 1, overwrite: true (a missing record must red the leg; a re-run must not 409)"
  # the join
  _h2l_nd=$(printf '%s\n' "$_h2l_jc" | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - / { v = $0; sub(/^      - /, "", v); sub(/[ \t]+$/, "", v); print v; next } n { exit }' | tr '\n' ' ')
  [ "$_h2l_nd" = 'changes h2-face ' ] || _h2l_fail "the h2-hermetic join's needs: must be a block list of exactly changes and h2-face (found [${_h2l_nd% }])"
  [ "$(_h2l_cnt "$_h2l_jc" "    if: \${{ !cancelled() && needs.changes.result == 'success' && needs.changes.outputs.docs_only != 'true' && needs.changes.outputs.push_graded != 'true' }}")" = 1 ] || _h2l_fail "the h2-hermetic join's if: must be exactly the lane clause behind !cancelled() and needs.changes.result == 'success' (a failed leg must red the join by name, a draft's skipped changes must skip it)"
  [ "$(_h2l_cnt "$_h2l_jc" "    runs-on: $(_rs_expr_for h2-hermetic)")" = 1 ] || _h2l_fail "the h2-hermetic join must run on the runner expression KIT_RUNNER_EXPR filled with its own id (SWAS-1423: moved by default)"
  _h2l_ev=$(printf '%s\n' "$_h2l_jc" | awk '/^    env:[ \t]*$/ { e = 1; next } e && /^      / { print; next } e { exit }')
  [ "$_h2l_ev" = '      LEG_RESULTS: ${{ needs.h2-face.result }}' ] || _h2l_fail "the h2-hermetic job env must be exactly LEG_RESULTS: \${{ needs.h2-face.result }} (a job-level env, so no step of the join derives into the local pre-push lane)"
  printf '%s\n' "$_h2l_jc" | grep -Eq '^    (continue-on-error|defaults|permissions|strategy)[[:space:]]*:' && _h2l_fail "the h2-hermetic join must not set a job-level continue-on-error, defaults, permissions or strategy key (a job-level continue-on-error reports success whatever failed; defaults can change the shell of every step; the join holds the default read scope and is not a matrix)"
  _h2l_js=$(_h2l_steps "$_h2l_jc")
  _h2l_jn=$(printf '%s\n' "$_h2l_js" | grep -c . || :)
  if [ "$_h2l_jn" != 4 ]; then _h2l_fail "the h2-hermetic join must run exactly 4 steps (the result check, the checkout, the download, the --join call); found $_h2l_jn"; fi
  [ "$(printf '%s\n' "$_h2l_js" | sed -n 1p)" = '      - name: Both face legs reported success (a matrix result is one word)~        run: |~          [ "$LEG_RESULTS" = success ] || { echo "FAIL: the h2-face legs reported $LEG_RESULTS, not success"; exit 1; }' ] || _h2l_fail "the h2-hermetic join's FIRST step must red unless LEG_RESULTS reads success: [ \"\$LEG_RESULTS\" = success ] || { echo ...; exit 1; }"
  [ "$(printf '%s\n' "$_h2l_js" | sed -n 2p)" = '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1~        with:~          persist-credentials: false' ] || _h2l_fail "the h2-hermetic join's second step must be the pinned token-free checkout"
  [ "$(printf '%s\n' "$_h2l_js" | sed -n 3p)" = '      - name: Download the face records~        uses: actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093~        with:~          pattern: h2-face-*~          merge-multiple: true~          path: ${{ runner.temp }}/h2' ] || _h2l_fail "the h2-hermetic join's third step must be the pinned download of pattern h2-face-* with merge-multiple: true into \${{ runner.temp }}/h2"
  [ "$(printf '%s\n' "$_h2l_js" | sed -n 4p)" = '      - name: Join - both faces ran every touched target on this tree and every target passed (the lane verdict)~        run: sh conformance/selftest-hermetic.sh --join "$RUNNER_TEMP"/h2/*.rec' ] || _h2l_fail "the h2-hermetic join's last step must run exactly: sh conformance/selftest-hermetic.sh --join \"\$RUNNER_TEMP\"/h2/*.rec (the join of both face records)"
  # the aggregator: the join is listed right after conformance-core and read in RESULTS at the same place; the leg is not listed
  _h2l_nl=$(grep -E '^ *needs: \[.*\]$' "$1" | head -n 1 || :)
  _h2l_tk=$(printf '%s\n' "$_h2l_nl" | sed 's/^ *needs: \[//; s/\]$//' | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  [ "$(printf '%s\n' "$_h2l_tk" | awk 'p == "conformance-core" && $0 == "h2-hermetic" { ok = 1 } { p = $0 } END { print ok + 0 }')" = 1 ] || _h2l_fail "the conformance aggregator's needs: must list h2-hermetic right after conformance-core (the H2 lane's verdict is the join's)"
  printf '%s\n' "$_h2l_tk" | grep -qx 'h2-face' && _h2l_fail "the conformance aggregator's needs: lists the leg h2-face: a leg is not a verdict, only the join h2-hermetic is listed"
  _h2l_rs=$(sed -n 's/^          RESULTS: //p' "$1" | head -n 1)
  _has "$_h2l_rs" '${{ needs.conformance-core.result }} ${{ needs.h2-hermetic.result }}' || _h2l_fail "the aggregator's RESULTS must read needs.h2-hermetic.result right after needs.conformance-core.result (the same place as its needs: entry)"
  [ "$_h2l_rc" != 0 ] || echo "OK: h2-legs — face matrix [a, b] with the lane condition and its marker, a token-free full-history checkout, the pinned upload; the join reads the legs' result first, downloads both records and runs --join; the aggregator lists the join"
  return "$_h2l_rc"
}

# check_core_face_graders <root> (SWAS-460, CG): each CORE_FACE_TARGETS entry needs a diff-gated CI job named for it that runs its full --selftest; fail-closed, kit trees only.
check_core_face_graders() {  # <root> -> 0 ok; 1 FAIL
  _cg_hs="$1/conformance/selftest-hermetic.sh"; _cg_wf="$1/.github/workflows/ci.yml"
  if [ ! -f "$_cg_hs" ]; then
    echo "FAIL: core-face graders: $_cg_hs is absent, so CORE_FACE_TARGETS cannot be read (fail-closed on a kit tree)" >&2; return 1
  fi
  # outside selftest(), the token may sit on exactly three non-comment lines (any other mention, export/eval/indented append, is a bypass): the literal assignment,
  # its readonly line DIRECTLY after it, and the one list loop. Prints: <mentions> <literals> <readonly> <loops> <readonly-adjacent>
  _cg_r=$(awk '/^selftest\(\) \{$/ { insf = 1 }
    { ln = $0; sub(/#.*/, "", ln) }
    !insf && ln ~ /CORE_FACE_TARGET[S]/ { n++ }
    !insf && ln ~ /^CORE_FACE_TARGET[S]=\047[^\047]*\047$/ { lit = NR; litn++ }
    !insf && ln ~ /^readonly CORE_FACE_TARGET[S]$/ { ro++; if (lit && NR == lit + 1) adj++ }
    !insf && ln ~ /^  for _e in \$CORE_FACE_TARGET[S]; do$/ { lp++ }
    insf && /^}$/ { insf = 0 }
    END { print n + 0, litn + 0, ro + 0, lp + 0, adj + 0 }' "$_cg_hs")
  if [ "$(printf '%s' "$_cg_r" | cut -d' ' -f2)" != 1 ]; then
    echo "FAIL: core-face graders: $_cg_hs must carry exactly one CORE_FACE_TARGETS= line; counts (mentions literals readonly loops adjacent) $_cg_r" >&2; return 1
  fi
  if [ "$(printf '%s' "$_cg_r" | cut -d' ' -f3,5)" != "1 1" ]; then
    echo "FAIL: core-face graders: $_cg_hs must hold one 'readonly CORE_FACE_TARGETS' line directly after the literal assignment; counts (mentions literals readonly loops adjacent) $_cg_r" >&2; return 1
  fi
  if [ "$(printf '%s' "$_cg_r" | cut -d' ' -f1,4)" != "3 1" ]; then
    echo "FAIL: core-face graders: $_cg_hs names CORE_FACE_TARGETS on a line other than the assignment, its readonly line and the one list loop (any indentation counts); counts (mentions literals readonly loops adjacent) $_cg_r" >&2; return 1
  fi
  _cg_list=$(sed -n "s/^CORE_FACE_TARGETS='\\(.*\\)'\$/\\1/p" "$_cg_hs")
  if [ -z "$(printf '%s' "$_cg_list" | tr -d ' ')" ]; then
    echo "FAIL: core-face graders: CORE_FACE_TARGETS is empty (or not a single-quoted literal) in $_cg_hs; an empty enumeration grades nothing and is never a pass" >&2; return 1
  fi
  case $_cg_list in
    *'*'* | *'?'* | *'['*)
      echo "FAIL: core-face graders: a CORE_FACE_TARGETS entry carries a glob character (* ? [) in $_cg_hs; entries are literal paths" >&2; return 1 ;;
  esac
  _cg_rc=0; set -f
  for _cg_e in $_cg_list; do
    _cg_job=$(basename "$_cg_e" .sh)
    _cg_r=$(awk -v job="$_cg_job" -v e="$_cg_e" '
      $0 ~ ("^  " job ":[ \t]*$") { inj = 1; found = 1; next }
      inj && /^  [a-z]/ { inj = 0 }
      inj && index($0, "git diff --quiet \"$base\" HEAD -- ") { ps = $0; sub(/^.*HEAD -- /, "", ps); sub(/;.*$/, "", ps); if (index(" " ps " ", " " e " ")) gate++ }
      inj && /^ +run: sh / { l = $0; sub(/^ +run: sh /, "", l); sub(/[ \t]+#.*$/, "", l); if (l == e " --selftest") full++ }
      END { print found + 0, gate + 0, full + 0 }' "$_cg_wf")
    _cg_f=${_cg_r%% *}; _cg_r=${_cg_r#* }; _cg_g=${_cg_r%% *}; _cg_u=${_cg_r#* }
    if [ "$_cg_f" != 1 ]; then
      echo "FAIL: core-face graders: CORE_FACE_TARGETS entry '$_cg_e' has no CI job named '$_cg_job' in $_cg_wf (found $_cg_f); the full --selftest it skips under the faces is graded nowhere" >&2; _cg_rc=1; break
    fi
    if [ "$_cg_g" != 1 ]; then
      echo "FAIL: core-face graders: the '$_cg_job' job's diff gate does not name '$_cg_e' in its 'git diff --quiet \"\$base\" HEAD -- ...' pathspec (found $_cg_g); a PR touching it would skip the only full grade" >&2; _cg_rc=1; break
    fi
    if [ "$_cg_u" != 1 ]; then
      echo "FAIL: core-face graders: the '$_cg_job' job does not run the full 'sh $_cg_e --selftest' exactly once (found $_cg_u); the faces run only its --selftest-core" >&2; _cg_rc=1; break
    fi
  done
  set +f; return $_cg_rc
}

# check_split_face_graders <root> (SWAS-871, SG): each SPLIT_FACE_TARGETS entry (selftest-hermetic.sh: a kit-tree target whose faces run its committed groups, one --selftest-group <g> per group) needs, in ANY job of ci.yml,
# exactly one step `run: sh <entry> --selftest` and that job must not mask it with continue-on-error. The full --selftest is the net for the groups' leg order and shared state (owner Q4, 2026-11-14): H2 grades each group alone.
# The rule is stated outright, not CG's job-by-basename rule: conformance-selftests-4 has no job named for the target and no diff gate. Fail-closed, kit trees only; one tagged line per rule (SG1 ... SG6e) so the selftest can delete it.
check_split_face_graders() {  # <root> -> 0 ok; 1 FAIL
  _sg_hs="$1/conformance/selftest-hermetic.sh"; _sg_wf="$1/.github/workflows/ci.yml"
  [ -f "$_sg_hs" ] || { echo "FAIL: split-face graders: $_sg_hs is absent, so SPLIT_FACE_TARGETS cannot be read (fail-closed on a kit tree)" >&2; return 1; }   # SG5
  # outside selftest(), the token may sit on exactly three non-comment lines (the CG census): the literal, its readonly line DIRECTLY after it, and the one list loop. Prints: <mentions> <literals> <readonly> <loops> <readonly-adjacent>
  _sg_r=$(awk '/^selftest\(\) \{$/ { insf = 1 }
    { ln = $0; sub(/#.*/, "", ln) }
    !insf && ln ~ /SPLIT_FACE_TARGET[S]/ { n++ }
    !insf && ln ~ /^SPLIT_FACE_TARGET[S]=\047[^\047]*\047$/ { lit = NR; litn++ }
    !insf && ln ~ /^readonly SPLIT_FACE_TARGET[S]$/ { ro++; if (lit && NR == lit + 1) adj++ }
    !insf && ln ~ /^  for _e in \$SPLIT_FACE_TARGET[S]; do$/ { lp++ }
    insf && /^}$/ { insf = 0 }
    END { print n + 0, litn + 0, ro + 0, lp + 0, adj + 0 }' "$_sg_hs")
  [ "$(printf '%s' "$_sg_r" | cut -d' ' -f2)" = 1 ] || { echo "FAIL: split-face graders: $_sg_hs must carry exactly one SPLIT_FACE_TARGETS= line; counts (mentions literals readonly loops adjacent) $_sg_r" >&2; return 1; }   # SG6a
  [ "$(printf '%s' "$_sg_r" | cut -d' ' -f3,5)" = "1 1" ] || { echo "FAIL: split-face graders: $_sg_hs must hold one 'readonly SPLIT_FACE_TARGETS' line directly after the literal assignment; counts (mentions literals readonly loops adjacent) $_sg_r" >&2; return 1; }   # SG6b
  [ "$(printf '%s' "$_sg_r" | cut -d' ' -f1,4)" = "3 1" ] || { echo "FAIL: split-face graders: $_sg_hs names SPLIT_FACE_TARGETS on a line other than the assignment, its readonly line and the one list loop (any indentation counts); counts (mentions literals readonly loops adjacent) $_sg_r" >&2; return 1; }   # SG6c
  _sg_list=$(sed -n "s/^SPLIT_FACE_TARGETS='\\(.*\\)'\$/\\1/p" "$_sg_hs")
  [ -n "$(printf '%s' "$_sg_list" | tr -d ' ')" ] || { echo "FAIL: split-face graders: SPLIT_FACE_TARGETS is empty in $_sg_hs; an empty enumeration grades nothing and is never a pass" >&2; return 1; }   # SG6d
  case $_sg_list in *'*'* | *'?'* | *'['*) echo "FAIL: split-face graders: a SPLIT_FACE_TARGETS entry carries a glob character (* ? [) in $_sg_hs; entries are literal paths" >&2; return 1 ;; esac   # SG6e
  _sg_rc=0; set -f
  for _sg_e in $_sg_list; do
    # n = lines (in any job) that are exactly `run: sh <entry> --selftest`; coe = the matching jobs that carry a continue-on-error (job-level, or on the matching step)
    _sg_r=$(awk -v e="$_sg_e" '
      function flush() { if (inj && hit && (jcoe || scoe[ms])) coe++; if (inj && hit && sif[ms]) sifc++ }
      /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { flush(); inj = 1; hit = 0; jcoe = 0; ms = 0; step = 0; split("", scoe); split("", sif); next }
      inj && /^    continue-on-error:/ { jcoe = 1 }
      inj && /^      - / { step++ }
      inj && /^(      - |        )if:/ { sif[step] = 1 }
      inj && /^ +continue-on-error:/ && !/^    continue-on-error:/ { scoe[step] = 1 }
      /^ +(- )?run: sh / { l = $0; sub(/^ +(- )?run: sh /, "", l); sub(/[ \t]+#.*$/, "", l); if (l == e " --selftest") { n++; hit = 1; ms = step } }   # SG3
      END { flush(); print n + 0, coe + 0, sifc + 0 }' "$_sg_wf")
    _sg_n=${_sg_r%% *}; _sg_c=${_sg_r#* }; _sg_i=${_sg_c#* }; _sg_c=${_sg_c%% *}
    if [ "$_sg_n" -eq 0 ]; then echo "FAIL: split-face graders: SPLIT_FACE_TARGETS entry '$_sg_e' has no CI step 'run: sh $_sg_e --selftest' in $_sg_wf (found $_sg_n); the full --selftest, the net for its groups' leg order and shared state, is graded nowhere" >&2; _sg_rc=1; break; fi   # SG1
    if [ "$_sg_n" -gt 1 ]; then echo "FAIL: split-face graders: SPLIT_FACE_TARGETS entry '$_sg_e' must run its full --selftest exactly once in $_sg_wf (found $_sg_n)" >&2; _sg_rc=1; break; fi   # SG2
    if [ "$_sg_c" -gt 0 ]; then echo "FAIL: split-face graders: the job running 'sh $_sg_e --selftest' carries a continue-on-error in $_sg_wf; a masked full run grades nothing" >&2; _sg_rc=1; break; fi   # SG4
    if [ "$_sg_i" -gt 0 ]; then echo "FAIL: split-face graders: the step running 'sh $_sg_e --selftest' carries a step-level if: in $_sg_wf; a skippable full run grades nothing (a job-level if: is accepted: the shared changes gate skips docs-only runs by design)" >&2; _sg_rc=1; break; fi   # SG4b
  done
  set +f; return $_sg_rc
}

own_tree_run() {  # [<root>]  (default .)
  _ot_root=${1:-.}
  if [ ! -d "$_ot_root" ]; then
    echo "FAIL: --own-tree root '$_ot_root' is not a directory (fail-closed: a check that cannot find its subject must not report success)"
    return 1
  fi
  _ot_ghwf="$_ot_root/.github/workflows/ci.yml"
  _ot_glwf="$_ot_root/.gitlab-ci.yml"
  # Tree markers — copied from _must_have_workflow / _kit_source (verify-enforced-wired.sh:265-285),
  # incl. the disjointness caveat: ENGINEERING-PRINCIPLES.md marks an INCEPTED ADOPTER and must
  # never imply kit-source (an incepted brownfield adopter has it and neither kit marker).
  _ot_must=0
  if [ -f "$_ot_root/ENGINEERING-PRINCIPLES.md" ] || [ -f "$_ot_root/docs/ROADMAP-KIT.md" ] \
     || [ -f "$_ot_root/.github/workflows/golden-path.yml" ]; then _ot_must=1; fi
  _ot_kit=0
  if [ -f "$_ot_root/docs/ROADMAP-KIT.md" ] || [ -f "$_ot_root/.github/workflows/golden-path.yml" ]; then
    _ot_kit=1
  fi

  OWN_REQ="$OWN_GATE_IDS"; OWN_NA_PRETTY=""
  if [ -f "$_ot_root/$OWN_DISP_FILE" ]; then
    if _ot_na=$(read_dispositions "$_ot_root/$OWN_DISP_FILE"); then
      OWN_REQ=""
      for _ot_g in $OWN_GATE_IDS; do
        case "$_ot_na " in
          (*" $_ot_g "*) OWN_NA_PRETTY="$OWN_NA_PRETTY $_ot_g" ;;
          (*) OWN_REQ="$OWN_REQ $_ot_g" ;;
        esac
      done
      OWN_REQ=${OWN_REQ# }
      echo "dispositions: $_ot_root/$OWN_DISP_FILE valid — na:${OWN_NA_PRETTY:- (none)}"
    else
      echo "FAIL: $_ot_root/$OWN_DISP_FILE is INVALID (violations above) — an invalid disposition file"
      echo "      never widens or narrows the required set silently. Fix it, or delete it (absent = all 8 required)."
      return 1
    fi
  fi
  # Zero-enumeration guard: an EMPTY required set is legal ONLY as a validated all-na disposition
  # (and then it is LOUD, above); an empty CONTRACT list is a broken check, never a pass.
  if [ -z "$OWN_REQ" ] && [ -z "$OWN_NA_PRETTY" ]; then
    echo "FAIL: zero gate ids enumerated — refusing to pass on an empty enumeration."
    return 1
  fi

  _ot_seen=0; _ot_rc=0
  if [ -f "$_ot_ghwf" ]; then
    _ot_seen=$((_ot_seen + 1))
    _own_judge "$_ot_ghwf" "$(_own_origin "$_ot_ghwf" "$_ot_kit")" || _ot_rc=1
  fi
  if [ -f "$_ot_glwf" ]; then
    _ot_seen=$((_ot_seen + 1))
    _own_judge "$_ot_glwf" "$(_own_origin "$_ot_glwf" "$_ot_kit")" || _ot_rc=1
  fi
  if [ "$_ot_kit" = 1 ]; then  # SWAS-274: the kit's own PR-cancel lock (kit-tree guard; adopters carry no such block)
    check_line_breaks_tree "$_ot_root" || _ot_rc=1  # SWAS-447: first, so a hidden line break is named before any LF-split lock below is trusted
    check_yaml_forms_tree "$_ot_root" kit || _ot_rc=1  # SWAS-554: second, so a form the line locks cannot read is refused before any of them is trusted
    for _ot_cw in ci.yml golden-path.yml; do
      # a missing file is skipped on purpose: the golden-path workflow is kit-tree only and may be absent
      [ -f "$_ot_root/.github/workflows/$_ot_cw" ] || continue
      check_pr_concurrency "$_ot_root/.github/workflows/$_ot_cw" || _ot_rc=1
    done
    check_profile_pr_concurrency_tree "$_ot_root" || _ot_rc=1  # SWAS-1081: the adopter reference workflows' PR-cancel lock (PPC); runs only where a profiles/*/ci.yml exists
    check_runner_pins_tree "$_ot_root" || _ot_rc=1  # SWAS-306: the runner-pin lock (RP); kit trees only
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_sast_parse_spans "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-278: the SAST-parse spans line (SP)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_guard_delta_step "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-301: the guard delta step (GD)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_boundary_redteam_step "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-359: the boundary red-team job (BR)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_boundary_macos_leg "$_ot_root/.github/workflows/ci.yml" "$_ot_root/.github/workflows/$KIT_MACOS_WORKFLOW" || _ot_rc=1  # SWAS-552: the on-demand macOS boundary workflow (BR0m, BR53-BR132)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_h2_defer_step "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-376: the H2 step's battery defer (H2D), in the h2-face leg since SWAS-864
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_h2_legs "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-864: the h2-face matrix and the h2-hermetic join (H2F)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_core_face_graders "$_ot_root" || _ot_rc=1  # SWAS-460: every core-only hermetic target has a diff-gated full grader (CG)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_split_face_graders "$_ot_root" || _ot_rc=1  # SWAS-871: every split hermetic target has its full --selftest graded once, unmasked (SG)  # SG7CALL
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_shard_join_shape "$_ot_root/.github/workflows/ci.yml" conformance-docs || _ot_rc=1  # SWAS-409: the docs shard (C30, C31) is graded live in every docs leg
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_shard_join_shape "$_ot_root/.github/workflows/ci.yml" conformance-selftests || _ot_rc=1  # SWAS-409: the selftests shard (C31, C32)
    check_runner_switch_tree "$_ot_root" || _ot_rc=1  # SWAS-280: the runner-switch lock (RS, R1-R7); kit trees only
    check_shellcheck_pin_tree "$_ot_root" || _ot_rc=1  # SWAS-499: every linting job runs the pinned shellcheck installer first (SCP); kit trees only
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_cheap_set "$_ot_root/.github/workflows/ci.yml" || _ot_rc=1  # SWAS-382 S1: the cheap set waits on nothing and carries no lane condition (CS)
    [ ! -f "$_ot_root/.github/workflows/ci.yml" ] || check_gate_shape "$_ot_root/.github/workflows/ci.yml" - || _ot_rc=1  # SWAS-382 S3: the runtime gate's shape (GT); the decider's list is compared by the selftest, not here
  else  # SWAS-554: an adopter tree. Every workflow gets the CRLF-tolerant line-break scan (RES-1) and the structural refusal, per file by provenance: an emitted file takes the whole list, an adopter-owned one the narrow disclosed list
    for _ot_lf in "$_ot_root"/.github/workflows/*.yml "$_ot_root"/.github/workflows/*.yaml "$_ot_root"/.github/workflows/.*.yml "$_ot_root"/.github/workflows/.*.yaml "$_ot_root"/.github/workflows/.yml "$_ot_root"/.github/workflows/.yaml; do
      [ -f "$_ot_lf" ] || continue
      check_line_breaks "$_ot_lf" crlf || _ot_rc=1
    done
    check_yaml_forms_tree "$_ot_root" adopter || _ot_rc=1
  fi
  if [ "$_ot_seen" = 0 ]; then
    # The zero-found three-state (verify-enforced-wired.sh:845-849, copied).
    if [ "$_ot_must" = 1 ]; then
      echo "FAIL: a kit/incepted tree carries NO CI pipeline at all — looked for $_ot_ghwf and $_ot_glwf."
      echo "      Fail-closed: run scripts/incept.sh --ci <github|gitlab>, or add one by hand."
      return 1
    fi
    echo "N/A: ci-gates --own-tree — raw pre-incept export: no pipeline and no incepted/kit marker"
    echo "     (incept installs a pipeline; there is nothing to judge yet)."
    return 0
  fi
  if [ "$_ot_rc" = 0 ]; then
    echo "OK: ci-gates --own-tree — $_ot_seen pipeline(s) judged on $_ot_root (id presence is a"
    echo "    DECLARATION; execution is not attested — pair with the pipeline actually running)."
  fi
  return "$_ot_rc"
}

# ══ SWAS-499 (SCP) — THE SHELLCHECK PIN LOCK ═══════════════════════════════════════════════════════════════════
# The runner image's shellcheck is 0.9.0, and on it conformance/agent-autonomy.sh peaked near 7 GB and OOM-killed the 7.9 GB runner three times;
# conformance/shellcheck.sh takes its memory-saving branch only on shellcheck >=0.10. So every CI job that LINTS the tree must run the pinned
# installer first. A LINE lints when it runs `conformance/shellcheck.sh` (not --selftest), ANY `conformance/verify.sh` form except
# `--selftest --from-output` (it grades a record) and `--merge` (it joins shard records and runs no row); the aggregate and its plain --selftest,
# which nests a full aggregate, lint. Also `conformance/green-on-clone.sh --leg-rows` or
# `conformance/selftest-hermetic.sh --touched` (which can nest that aggregate); a job lints when one of its steps has such a line. THE RULE,
# per job of EVERY .github/workflows/*.yml|*.yaml (found by search, dot-named files too, so a new workflow cannot escape): BEFORE the first such
# step the job has a one-line `run:` step running `scripts/install-shellcheck.sh "<dir>"` that writes GITHUB_PATH and a one-line `run:` step
# running `scripts/install-shellcheck.sh --check`. A step counts as the installer or the check ONLY when its `run:` line, from `run:` to the end of the
# line (trailing whitespace allowed, nothing else), is the EXACT literal text of the two installer lines in .github/workflows/ci.yml and drift-watch.yml
# (lit_inst, lit_chk below); an `echo` before it, a `; true`, `|| exit 0` or `|| echo x` after it, or any other drift is not the installer. A step-level
# if: or continue-on-error: on those steps also voids them.
# SWAS-554: on a kit tree check_yaml_forms runs before this lock and refuses anchors, aliases, flow forms and quoted keys, so the ceiling "anchors and aliases are not resolved" now has a refusal in front of it.
# FAIL CLOSED: per workflow file the lock counts the lint lines in the whole file and the lint lines it attributed to a step (a 6-space `- ` step
# under a 2-space job); any difference reds NAMING THE FILE. Inside `jobs:` (a) any non-blank, non-comment line indented under 4 spaces that is not
# the exact job-header form (`  name:` and nothing after the colon) reds naming file and line, and (b) so does the first such line after `jobs:` if it
# is not that header; so a quoted key, an anchored header or an indentless job cannot inherit the previous job's installer. What the rules prove: a job
# header the lock cannot read is a red, not a skipped job; they do NOT prove the YAML is well formed or that a header the lock reads is really a job.
# Also: the gate-lint step captures the wrapper's output WITHOUT a pipe (a pipe would hand the step tee's exit code) and requires the OFF line,
# and the two data-flow lists in conformance/shellcheck.sh equal the literals below, so adding a file to either is a two-file edit a reviewer sees.
# SWAS-1237: SWAS-1236 turned data-flow off for scripts/doctor.sh, so ci.yml's conformance-core runs ONE more step, `shellcheck -x -s sh -S warning scripts/doctor.sh` under
# /usr/bin/time (the exact one-line run: literal lit_doc in _scp_scan). That line lints (islint), so the pin-order rule above covers it. ON A KIT TREE ONLY (.github/workflows/ci.yml
# and docs/ROADMAP-KIT.md both exist, the SCP12 test; adopter exports prune the marker) the lock reds when the scan prints no `D ok` for ci.yml: the step deleted, given a
# step-level if: or continue-on-error:, or its run: value drifted. A step moved above the installer reds through the pin-order rule (F), not through D.
# The D rule reads only a step-level if: and continue-on-error: as conditional. NOT seen: a step-level `shell:` override, a step `env: PATH:` override (N6 below; it would also bring
# back the image's unpinned shellcheck), or a job-level if: or continue-on-error: on conformance-core (its existing job-level if: is the docs-only skip, by design); each is a reviewed ci.yml edit.
# NO EXEMPTION: conformance-selftests-4 runs only `--selftest` forms, none of which is a trigger, so a lint added there reds like any other unpinned lint.
# HONEST CEILING: line-based awk, not a YAML parser. NOT seen: a lint reached through a COMPOSITE ACTION (`uses: ./.github/actions/...`), through a
# `${{ matrix.cmd }}` (or any expression that builds the command), through a script this lock does not name, or by a one-line `run:` split over
# lines (the installer step must be the one-line form). The shard-join legs (conformance-selftests-n, conformance-docs-n) may not write
# GITHUB_PATH at all (_sj_locks), so the rest of them stay on the image only because they lint nothing. Also NOT seen:
#   N2: the carve-outs apply per line, so a `--merge` or a `--selftest --from-output` on the same line as a real lint hides that lint.
#   N5: YAML anchors and aliases (`&`, `*`, `<<:`) are not resolved.
#   N6: `working-directory:`, `cd conformance && sh ./verify.sh`, `conformance/./verify.sh`, or a step `env: PATH:` override.
#   N7: an inline ` #` inside a quoted string is stripped as a comment.
SCP_NOFLOW="conformance/agent-autonomy.sh scripts/tracker-read.sh scripts/preflight.sh conformance/ci-gates.sh scripts/doctor.sh"
SCP_NOFOLLOW="conformance/agent-autonomy.sh"
_scp_scan() {  # <workflow-file> -> `L <job>` per linting job, `F <job> <why>` per lint step before its pinned installer, `U <line>` per unreadable job-header line, `G ok|bad` per gate-lint step, `D ok` per unconditional doctor.sh full-analysis step in job conformance-core (SWAS-1237), `C <all> <seen>` lint-line counts
  sed -e 's/^#.*//' -e 's/[[:space:]]#.*//' "$1" | LC_ALL=C awk '
    BEGIN {
      lit_inst = "sh scripts/install-shellcheck.sh \"$RUNNER_TEMP/sc\" && echo \"$RUNNER_TEMP/sc\" >> \"$GITHUB_PATH\""
      lit_chk = "sh scripts/install-shellcheck.sh --check"
      lit_doc = "/usr/bin/time -f \047SWAS-1237 doctor.sh full data-flow lint, peak RSS %M KB\047 shellcheck -x -s sh -S warning scripts/doctor.sh"
    }
    function islint(l) {
      if (index(l, "shellcheck -x -s sh -S warning scripts/doctor.sh")) return 1  # SWAS-1237: the doctor.sh full-analysis step lints, so it needs the pinned installer first
      if (index(l, "conformance/shellcheck.sh") && !index(l, "--selftest")) return 1
      if (index(l, "conformance/verify.sh") && !index(l, "conformance/verify.sh --merge") && !(index(l, "--selftest") && index(l, "--from-output"))) return 1
      if (index(l, "conformance/green-on-clone.sh --leg-rows")) return 1
      if (index(l, "conformance/selftest-hermetic.sh") && index(l, "--touched")) return 1
      return 0
    }
    function endstep() {
      if (!instep) return
      instep = 0
      if (s_id) print "G " ((s_cap && s_off && !s_pipe) ? "ok" : "bad")
      if (job == "conformance-core" && s_doc && !s_cond) print "D ok"  # SWAS-1237: decided here, not at run:, because an if: can follow run:
      if (s_lint) {
        lintjob = 1
        if (!(inst && chk)) print "F " job " step " nstep " lints before the pinned installer and its --check have run"
      } else {
        if (s_inst && !s_cond) inst = 1
        if (s_chk && !s_cond) chk = 1
      }
    }
    function endjob() { if (lintjob) print "L " job; lintjob = 0 }
    { if (islint($0)) allint++ }
    /^jobs:[ \t]*$/ { injobs = 1; first = 1; next }
    /^[^ \t]/ { endstep(); endjob(); injobs = 0; next }
    !injobs { next }
    /^[ \t]*$/ { next }
    /^  [A-Za-z0-9_-]+:[ \t]*$/ { first = 0; endstep(); endjob(); job = $1; sub(/:$/, "", job); nstep = 0; inst = 0; chk = 0; next }
    {
      ura = 0
      if ((match($0, /^ */) ? RLENGTH : 0) < 4) { print "U " NR; ura = 1 }  # rule (a): under 4 spaces and not the exact header form
      if (first && !ura) print "U " NR                                      # rule (b): the first line after jobs: is not a header
      first = 0
    }
    /^      - / { endstep(); instep = 1; nstep++; s_id = 0; s_cap = 0; s_off = 0; s_pipe = 0; s_lint = 0; s_inst = 0; s_chk = 0; s_cond = 0; s_doc = 0 }
    instep {
      if ($0 ~ /^        id:[ \t]*gate-lint[ \t]*$/) s_id = 1
      if (islint($0)) { s_lint = 1; seenlint++ }
      if (index($0, "conformance/shellcheck.sh") && index($0, "|")) s_pipe = 1
      if (index($0, "if sh conformance/shellcheck.sh > \"$RUNNER_TEMP/sc.out\" 2>&1; then rc=0; else rc=$?; fi")) s_cap = 1
      if (index($0, "grep -q \047^shellcheck: dataflow analysis OFF for 5 files\047 \"$RUNNER_TEMP/sc.out\"")) s_off = 1
      if (match($0, /^(      - |        )run:[ \t]+/)) {  # the installer and its --check count only as a ONE-LINE run: key holding the EXACT literal, never text in a name:, an echo or an env value
        rest = substr($0, RLENGTH + 1); sub(/[ \t]+$/, "", rest)
        if (rest == lit_chk) s_chk = 1
        else if (rest == lit_inst) s_inst = 1
        if (rest == lit_doc) s_doc = 1
      }
      if ($0 ~ /^(      - |        )(if|continue-on-error)[ \t]*:/) s_cond = 1
    }
    END { endstep(); endjob(); print "C " (allint + 0) " " (seenlint + 0) }'
}
check_shellcheck_pin_tree() {  # <root> -> 0 ok; 1 a linting job without its pinned installer first, a gate-lint without the OFF line, a drifted list, or no workflow read
  _sp_rc=0; _sp_files=0; _sp_jobs=0
  for _sp_f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml "$1"/.github/workflows/.*.yml "$1"/.github/workflows/.*.yaml "$1"/.github/workflows/.yml "$1"/.github/workflows/.yaml; do  # the dot globs: a plain * skips dot-named files; .*.yml needs a name, so .yml and .yaml are listed (SWAS-554 S9)
    [ -f "$_sp_f" ] || continue
    _sp_files=$((_sp_files + 1))
    _sp_o=$(_scp_scan "$_sp_f")
    _sp_jobs=$((_sp_jobs + $(printf '%s\n' "$_sp_o" | grep -c '^L ' || :)))
    _sp_c=$(printf '%s\n' "$_sp_o" | sed -n 's/^C //p')
    _sp_all=${_sp_c%% *}; _sp_seen=${_sp_c#* }
    if [ -z "$_sp_c" ] || [ "$_sp_all" != "$_sp_seen" ]; then  # fail closed: a lint line the scan did not attribute to a step is a workflow it did not judge
      echo "FAIL: shellcheck-pin — $_sp_f holds ${_sp_all:-?} lint line(s) but only ${_sp_seen:-?} sit inside a step the lock reads (a 6-space '- ' step under a 2-space job): lint line(s) outside a step: another indentation or a job-level key (SWAS-499)" >&2
      _sp_rc=1
    fi
    _sp_u=$(printf '%s\n' "$_sp_o" | sed -n 's/^U //p')  # rules (a) and (b): a line under jobs: the lock cannot read as a job header
    if [ -n "$_sp_u" ]; then
      printf '%s\n' "$_sp_u" | while IFS= read -r _sp_l; do echo "FAIL: shellcheck-pin — $_sp_f line $_sp_l is not a job header the lock reads (a 2-space plain 'name:' line); a quoted key, an anchored header or an indentless job would inherit the previous job's installer (SWAS-499)" >&2; done
      _sp_rc=1
    fi
    _sp_bad=$(printf '%s\n' "$_sp_o" | sed -n 's/^F //p')
    if [ -n "$_sp_bad" ]; then
      printf '%s\n' "$_sp_bad" | while IFS= read -r _sp_l; do echo "FAIL: shellcheck-pin — $_sp_f job $_sp_l (SWAS-499: the image's shellcheck 0.9.0 can OOM-kill the runner; add the install and --check steps first)" >&2; done
      _sp_rc=1
    fi
    if printf '%s\n' "$_sp_o" | grep -q '^G bad$'; then
      echo "FAIL: shellcheck-pin — $_sp_f: the gate-lint step must capture the wrapper without a pipe and require the 'dataflow analysis OFF for 5 files' line (SWAS-499)" >&2
      _sp_rc=1
    fi
    if [ "$_sp_f" = "$1/.github/workflows/ci.yml" ] && [ -f "$1/docs/ROADMAP-KIT.md" ] && ! printf '%s\n' "$_sp_o" | grep -q '^D ok$'; then  # SWAS-1237, kit tree only (the SCP12 test): adopter exports prune the marker
      echo "FAIL: shellcheck-pin — .github/workflows/ci.yml: conformance-core must run 'shellcheck -x -s sh -S warning scripts/doctor.sh' as an unconditional step (SWAS-1237: doctor.sh keeps its data-flow lint)" >&2
      _sp_rc=1
    fi
  done
  if [ "$_sp_files" = 0 ]; then
    echo "FAIL: shellcheck-pin — liveness: read no workflow file under $1/.github/workflows (a glob that matched nothing must not pass)" >&2
    _sp_rc=1
  fi
  if [ -f "$1/conformance/shellcheck.sh" ]; then
    _sp_nf=$(sed -n 's/^SC_NOFLOW_FILES="\(.*\)"$/\1/p' "$1/conformance/shellcheck.sh")
    _sp_nw=$(sed -n 's/^SC_NOFOLLOW_FILES="\(.*\)"$/\1/p' "$1/conformance/shellcheck.sh")
    if [ "$_sp_nf" != "$SCP_NOFLOW" ]; then
      echo "FAIL: shellcheck-pin — SC_NOFLOW_FILES in conformance/shellcheck.sh is '$_sp_nf', this lock holds '$SCP_NOFLOW' (move both in one reviewed edit)" >&2
      _sp_rc=1
    fi
    if [ "$_sp_nw" != "$SCP_NOFOLLOW" ]; then
      echo "FAIL: shellcheck-pin — SC_NOFOLLOW_FILES in conformance/shellcheck.sh is '$_sp_nw', this lock holds '$SCP_NOFOLLOW' (move both in one reviewed edit)" >&2
      _sp_rc=1
    fi
  fi
  [ "$_sp_rc" != 0 ] || echo "OK: shellcheck-pin — $_sp_jobs linting job(s) in $_sp_files workflow file(s) run the pinned installer first; the data-flow lists match"
  return "$_sp_rc"
}

# ══ TIER0-LOCKS-OWED (b) — THE AGGREGATOR needs: / CLASSIFIER DRIFT-LOCK ═══════════════════════
# Discharges the boarded `AGGREGATOR-NEEDS-LOCK` disclosure (design §4b): the `conformance`
# aggregator's `needs:` list (ci.yml) and the classifier's `PG_NEEDED` constant
# (ci-classify-changes.sh) are hand-maintained mirrors of "every job that feeds the required
# `conformance` context", and a job added to one without the other runs, reds, and the required
# context stays green (or the reverse: a job the classifier still waits on but the aggregator
# forgot). Two legs, both structural (this file does not parse YAML — same ceiling as the rest of
# it):
#   (1) every job whose `if:` carries the docs-only/push-graded skip predicate (`push_graded` —
#       the superset; every such job also skips on docs-only except `conformance-docs`, which
#       skips on push-graded alone) is EITHER a member of the aggregator's `needs:` array OR
#       carries the literal per-job exemption marker on that SAME `if:` line. The marker is not a
#       hand list living in this file (that would carry the very drift this lock discharges) — it
#       is a string search on ci.yml itself, so the four deliberately-exempt jobs
#       (non-vacuity/artifact-gate/artifact-gate-gitlab/artifact-gate-brownfield — none a required
#       check, each a "a job-level skip is safe") stay exempt only as long as THEIR OWN if: line
#       says so.
#   (2) `PG_NEEDED` (∪ `conformance-docs`, − the literal `conformance` self-reference, which names
#       the aggregator job itself and is not a member of its own `needs:`) equals the aggregator's
#       `needs:` array, as SETS.
# A per-job step-count PIN on `conformance-core` (the job most churned) reds an unclassified step
# added there without updating this lock's constant — deliberately high-friction: the pin is meant
# to force a human look at the new step's `if:`, not to be silently bumped by a future edit.
# 28 -> 29 on 2026-09-17 (PREPUSH-CI-PARITY): the `prepush-lane census` step. THE LOOK THE PIN FORCES,
# recorded rather than silently bumped — the step carries NO step-level `if:` and is governed by
# conformance-core's job-level one (docs-only / push-graded skip), which is CORRECT for it: a
# docs-only change-set cannot have touched ci.yml, so there is no new mention for the census to grade.
# 29 -> 32 on 2026-10-29 (SWAS-499): the pinned-shellcheck install, its --check and the GNU time probe. THE LOOK THE PIN FORCES: none of the three carries a
# step-level `if:`; conformance-core's job-level lane condition governs them, which is right (a docs-only change-set runs no lint, so it needs no pinned binary).
# 32 -> 28 (SWAS-626): four steps leave (operate-loop-wired, adopter-preflight-wired, golden-path-wired, golden-path-filter-parity); none was a classification decision, they were wiring locks.
# 28 -> 27 on 2026-11-02 (SWAS-619): the Tier-advice-wired regression-lock step leaves with its script. THE LOOK THE PIN FORCES: a step went, none was added, so no
# step-level `if:` needs a look; conformance-core's job-level lane condition is unchanged.
# 27 -> 26 (SWAS-864): the Fixture-hermeticity lane step leaves for the h2-face matrix job (one face per leg, joined by h2-hermetic). THE LOOK THE PIN FORCES: a step went, none was
# added here, so no step-level `if:` needs a look; conformance-core's job-level lane condition is unchanged. The two new jobs carry their own lane conditions, pinned by check_h2_legs.
# 26 -> 27 (SWAS-1237): the doctor.sh full data-flow lint step joins, after gate-lint. THE LOOK THE PIN FORCES: it carries no step-level `if:` (the shellcheck-pin lock's D rule
# requires that); conformance-core's job-level lane condition governs it, which is right (a docs-only change-set cannot have touched doctor.sh).
# 27 -> 28 (SWAS-1480): the workflow-size step joins, right after the checkout (errata E1: not the gate job, which runs the base decider). THE LOOK THE PIN FORCES: it carries no step-level
# `if:`; conformance-core's job-level lane condition governs it, which is right (a docs-only change-set cannot have grown a workflow file).
_AGG_CC_STEP_PIN=28
_agg_marker='not a required check -> a job-level skip is safe'

# _agg_job_step_count <yml> <job> -> the count of top-level (6-space `- `) step entries under
# <job>, from its header line to the next 2-space-indented job header (or EOF).
_agg_job_step_count() {
  _ajs_yml="$1"; _ajs_job="$2"
  _ajs_start=$(grep -n "^  ${_ajs_job}:\$" "$_ajs_yml" | head -1 | cut -d: -f1)
  [ -n "$_ajs_start" ] || { echo -1; return; }
  _ajs_end=$(awk -v s="$_ajs_start" 'NR>s && /^  [A-Za-z0-9_-]+:$/{print NR; exit}' "$_ajs_yml")
  if [ -n "$_ajs_end" ]; then
    sed -n "${_ajs_start},$((_ajs_end - 1))p" "$_ajs_yml" | grep -c '^      - '
  else
    sed -n "${_ajs_start},\$p" "$_ajs_yml" | grep -c '^      - '
  fi
}

# _a1_jobs_shape <ci-yml> -> rc 0 iff both A1 jobs (SWAS-1008 slice 3a, E57) have the pinned shape, else a FAIL line each. Text, line-based, on the kit's own ci.yml only (the caller latches it):
#   the job-level if: is exactly the push-graded skip, with no not-required marker (the job BINDS the merge through the aggregator's needs:); step one is `A1 scope`, carries no if:, reads only its bound env
#   and prints the fixed in-scope or out-of-scope line, exiting 0; and EVERY later step (the checkout included) carries exactly one step-level if: `needs.changes.outputs.<a1_trigger|a1_full> != 'false'`, so only
#   the literal `false` is out of scope and an empty or garbled output runs the proof. An exit 0 in step one would not stop the later steps, which is why the test is a step-level if:, not shell.
_a1_block() { awk -v j="$2" '$0 == "  " j ":" { on = 1; next } on && /^  [A-Za-z0-9_-]+:/ { exit } on { print }' "$1"; }
_a1_jobs_shape() {
  _aj_rc=0
  for _aj_spec in 'a1-premise|a1_trigger|A1_TRIGGER|A1: out of scope (no A1 input changed)' 'a1-premise-full|a1_full|A1_FULL|A1: out of scope (no release cut and no schedule)'; do
    _aj_job=${_aj_spec%%|*}; _aj_r=${_aj_spec#*|}; _aj_out=${_aj_r%%|*}; _aj_r=${_aj_r#*|}; _aj_env=${_aj_r%%|*}; _aj_msg=${_aj_r#*|}
    _aj_blk=$(_a1_block "$1" "$_aj_job")
    if [ -z "$_aj_blk" ]; then echo "FAIL: a1-jobs-shape — there is no $_aj_job job in $1"; _aj_rc=1; continue; fi
    printf '%s\n' "$_aj_blk" | grep -Fxq "    if: needs.changes.outputs.push_graded != 'true'" || { echo "FAIL: a1-jobs-shape — $_aj_job's job-level if: is not exactly \"needs.changes.outputs.push_graded != 'true'\" (a job-level skip on the A1 trigger would read as not-success to the aggregator)"; _aj_rc=1; }
    if printf '%s\n' "$_aj_blk" | grep -qF "$_agg_marker"; then echo "FAIL: a1-jobs-shape — $_aj_job carries the not-required marker, but it binds the merge through the aggregator's needs:"; _aj_rc=1; fi
    _aj_first=$(printf '%s\n' "$_aj_blk" | awk '/^      - / { n++ } n == 1 { print } n > 1 { exit }')
    _aj_want=$(printf '%s\n' '      - name: A1 scope' '        env:' "          $_aj_env: \${{ needs.changes.outputs.$_aj_out }}" '        run: |' "          if [ \"\$$_aj_env\" = false ]; then echo \"$_aj_msg\"; else echo \"A1: in scope\"; fi")
    [ "$_aj_first" = "$_aj_want" ] || { echo "FAIL: a1-jobs-shape — $_aj_job's first step is not the pinned 'A1 scope' step (it must bind $_aj_env from needs.changes.outputs.$_aj_out, carry no if:, and print exactly the in-scope or the out-of-scope line)"; _aj_rc=1; }
    _aj_bad=$(printf '%s\n' "$_aj_blk" | awk -v want="        if: needs.changes.outputs.$_aj_out != 'false'" '
      function chk() { if (n >= 2 && !(ifs == 1 && ok == 1)) printf "%d ", n }
      /^      - / { chk(); n++; ifs = 0; ok = 0 }
      /^        if:/ { ifs++; if ($0 == want) ok = 1 }
      END { chk(); if (n < 2) printf "none " }')
    # N2: a masked A1 job is not a binding one. No continue-on-error key (job level or on a step), and no `|| true`, `|| :` or `|| exit 0` anywhere in the job's steps.
    if printf '%s\n' "$_aj_blk" | grep -Eq '^[[:space:]]*(- )?["'"'"']?continue-on-error["'"'"']?[[:space:]]*:'; then echo "FAIL: a1-jobs-shape — $_aj_job carries continue-on-error (at the job level or on a step): a masked A1 job is not a binding one"; _aj_rc=1; fi
    if printf '%s\n' "$_aj_blk" | grep -Eq '[|][|][[:space:]]*(true|:|exit[[:space:]]+0)([^A-Za-z0-9_]|$)'; then echo "FAIL: a1-jobs-shape — $_aj_job has a masking '|| true', '|| :' or '|| exit 0' in a step (a red cell would read green)"; _aj_rc=1; fi
    [ -z "$_aj_bad" ] || { echo "FAIL: a1-jobs-shape — $_aj_job: every step after 'A1 scope' must carry exactly one step-level if: needs.changes.outputs.$_aj_out != 'false' (step(s): $_aj_bad)"; _aj_rc=1; }
  done
  return "$_aj_rc"
}

# _plantproof_jobs_shape <ci-yml> -> rc 0 iff the plant-proof job (SWAS-1050 S1a, E57's route, HP-SCOPE) has the pinned shape, else a "FAIL: pp-jobs-shape" line each. Text, line-based, on the kit's own ci.yml only (the caller latches it):
#   the job-level if: is exactly the !cancelled() form behind the changes result and the push-graded skip (the join it reads is not a required check and skips at job level, and without !cancelled() a skipped or failed needs: job would skip
#   this one and the aggregator would red on a skip); no not-required marker (it binds the merge); step one is `PP scope`, id scope, carries no if:, binds only JOIN_RESULT and prints only the fixed lines,
#   step two is `PP scope check`, whose one if: is the pinned literal form and whose run: prints the fixed FAIL line and exits 1; and EVERY step from the third carries exactly one step-level if: steps.scope.outputs.in_scope != 'false', so only the literal false is out of scope.
#   No single line of any plant-proof run: body holds, in literal spelling, an expression that names needs (HP-SCOPE-RUN).
_plantproof_jobs_shape() {
  _pj_rc=0
  _pj_blk=$(_a1_block "$1" plant-proof)
  if [ -z "$_pj_blk" ]; then echo "FAIL: pp-jobs-shape — there is no plant-proof job in $1"; return 1; fi
  printf '%s\n' "$_pj_blk" | grep -Fxq "    if: \${{ !cancelled() && needs.changes.result == 'success' && needs.changes.outputs.push_graded != 'true' }}" || { echo "FAIL: pp-jobs-shape — plant-proof's job-level if: is not exactly the !cancelled() form behind the changes result and the push-graded skip"; _pj_rc=1; }
  if printf '%s\n' "$_pj_blk" | grep -qF "$_agg_marker"; then echo "FAIL: pp-jobs-shape — plant-proof carries the not-required marker, but it binds the merge through the aggregator's needs:"; _pj_rc=1; fi
  _pj_stp=$(printf '%s\n' "$_pj_blk" | awk '/^    steps:[ \t]*$/ { on = 1; next } on')   # the steps only: the job's needs: is a block list whose items sit at the same indent as a step
  _pj_first=$(printf '%s\n' "$_pj_stp" | awk '/^      - / { n++ } n == 1 { print } n > 1 { exit }')
  _pj_want=$(printf '%s\n' '      - name: PP scope' '        id: scope' '        env:' \
    '          JOIN_RESULT: ${{ needs.artifact-gate-brownfield.result }}' \
    '        run: |' \
    '          if [ "$JOIN_RESULT" = success ]; then' \
    '            echo "PLANT-PROOF: in scope"' \
    '            echo "in_scope=true" >> "$GITHUB_OUTPUT"' \
    '          elif [ "$JOIN_RESULT" = skipped ]; then' \
    '            echo "PLANT-PROOF: brownfield family skipped (out of scope only on a docs-only or export-ignored-only run; the next step checks)"' \
    '            echo "in_scope=false" >> "$GITHUB_OUTPUT"' \
    '          else' \
    '            echo "PLANT-PROOF: FAIL (brownfield family $JOIN_RESULT on a code run)"' \
    '            exit 1' \
    '          fi')
  [ "$_pj_first" = "$_pj_want" ] || { echo "FAIL: pp-jobs-shape — plant-proof's first step is not the pinned 'PP scope' step (id scope, no if:, only its bound JOIN_RESULT, the fixed lines)"; _pj_rc=1; }
  _pj_second=$(printf '%s\n' "$_pj_stp" | awk '/^      - / { n++ } n == 2 { print } n > 2 { exit }')
  _pj_want2=$(printf '%s\n' '      - name: PP scope check' \
    "        if: steps.scope.outputs.in_scope == 'false' && !(needs.changes.outputs.docs_only == 'true' || needs.changes.outputs.export_ignored_only == 'true')" \
    '        run: |' \
    '          echo "PLANT-PROOF: FAIL (brownfield family skipped on a code run)"' \
    '          exit 1')
  [ "$_pj_second" = "$_pj_want2" ] || { echo "FAIL: pp-jobs-shape — plant-proof's second step is not the pinned 'PP scope check' step (its one if: is the pinned literal form, its run: prints the fixed FAIL line and exits 1)"; _pj_rc=1; }
  _pj_runbad=$(printf '%s\n' "$_pj_stp" | awk '
    /^      - / { inb = 0 }
    /^        run:/ || /^      - run:/ { inb = 1; if (tolower($0) ~ /[$][{][{].*needs/) bad = 1; next }
    inb && $0 !~ /^[ \t]*$/ && $0 !~ /^         / { inb = 0 }
    inb && tolower($0) ~ /[$][{][{].*needs/ { bad = 1 }
    END { if (bad) print "x" }')
  [ -z "$_pj_runbad" ] || { echo "FAIL: pp-jobs-shape — HP-SCOPE-RUN: a plant-proof run: body line holds an expression that names needs (a needs value interpolated into a script is an injection sink)"; _pj_rc=1; }
  _pj_bad=$(printf '%s\n' "$_pj_stp" | awk -v want="        if: steps.scope.outputs.in_scope != 'false'" '
    function chk() { if (n >= 3 && !(ifs == 1 && ok == 1)) printf "%d ", n }
    /^      - / { chk(); n++; ifs = 0; ok = 0 }
    /^        if:/ { ifs++; if ($0 == want) ok = 1 }
    END { chk(); if (n < 3) printf "none " }')
  if printf '%s\n' "$_pj_blk" | grep -Eq '^[[:space:]]*(- )?["'"'"']?continue-on-error["'"'"']?[[:space:]]*:'; then echo "FAIL: pp-jobs-shape — plant-proof carries continue-on-error (at the job level or on a step): a masked proof is not a binding one"; _pj_rc=1; fi
  [ -z "$_pj_bad" ] || { echo "FAIL: pp-jobs-shape — every step from the third (after 'PP scope check') must carry exactly one step-level if: steps.scope.outputs.in_scope != 'false' (step(s): $_pj_bad)"; _pj_rc=1; }
  return "$_pj_rc"
}

# _aaundef_jobs_shape <ci-yml> -> rc 0 iff the aa-undef-proof job (SWAS-1050 E17, HP-SCOPE-AA) has the pinned shape, else a "FAIL: aa-jobs-shape" line each. Text, line-based, on the kit's own ci.yml only (the caller latches it).
#   It carries every leg of _plantproof_jobs_shape bar the step-two pin, which does not fit this job: step one itself reds a non-success join on an in-scope run, and leg 1 pins that branch.
#   Leg 0 the job exists; J the job-level if: is exactly the !cancelled() form; M no not-required marker; R no run: body line names needs in an expression (HP-SCOPE-RUN); 1 step one is the pinned 'S1B proof scope' step, byte for byte
#   (it alone writes in_scope=false, so CI-SHAPE's co-skip of the record and its grade rests on it); 2 EVERY step from the second carries exactly one step-level if: steps.scope.outputs.in_scope != 'false'; 3 no continue-on-error.
_aaundef_jobs_shape() {
  _aj2_rc=0
  _aj2_blk=$(_a1_block "$1" aa-undef-proof)
  if [ -z "$_aj2_blk" ]; then echo "FAIL: aa-jobs-shape — there is no aa-undef-proof job in $1"; return 1; fi
  printf '%s\n' "$_aj2_blk" | grep -Fxq "    if: \${{ !cancelled() && needs.changes.result == 'success' && needs.changes.outputs.push_graded != 'true' }}" || { echo "FAIL: aa-jobs-shape — aa-undef-proof's job-level if: is not exactly the !cancelled() form behind the changes result and the push-graded skip"; _aj2_rc=1; }
  if printf '%s\n' "$_aj2_blk" | grep -qF "$_agg_marker"; then echo "FAIL: aa-jobs-shape — aa-undef-proof carries the not-required marker, but it binds the merge through the aggregator's needs:"; _aj2_rc=1; fi
  _aj2_stp=$(printf '%s\n' "$_aj2_blk" | awk '/^    steps:[ \t]*$/ { on = 1; next } on')   # the steps only: the job's needs: is a block list whose items sit at the same indent as a step
  _aj2_first=$(printf '%s\n' "$_aj2_stp" | awk '/^      - / { n++ } n == 1 { print } n > 1 { exit }')
  _aj2_want=$(printf '%s\n' '      - name: S1B proof scope' '        id: scope' '        env:' \
    '          A1_FULL: ${{ needs.changes.outputs.a1_full }}' \
    '          JOIN_RESULT: ${{ needs.artifact-gate-brownfield.result }}' \
    '        run: |' \
    '          if [ "$A1_FULL" = false ]; then' \
    '            echo "S1B-PROOF: out of scope (no release cut and no schedule)"' \
    '            echo "in_scope=false" >> "$GITHUB_OUTPUT"' \
    '          elif [ "$JOIN_RESULT" = success ]; then' \
    '            echo "S1B-PROOF: in scope"' \
    '            echo "in_scope=true" >> "$GITHUB_OUTPUT"' \
    '          else' \
    '            echo "S1B-PROOF: FAIL (brownfield family $JOIN_RESULT on a release or schedule run)"' \
    '            exit 1' \
    '          fi')
  [ "$_aj2_first" = "$_aj2_want" ] || { echo "FAIL: aa-jobs-shape — aa-undef-proof's first step is not the pinned 'S1B proof scope' step (id scope, no if:, only its bound A1_FULL and JOIN_RESULT, the fixed lines; it alone writes in_scope=false, and it reds a non-success join on a release or schedule run)"; _aj2_rc=1; }
  _aj2_runbad=$(printf '%s\n' "$_aj2_stp" | awk '
    /^      - / { inb = 0 }
    /^        run:/ || /^      - run:/ { inb = 1; if (tolower($0) ~ /[$][{][{].*needs/) bad = 1; next }
    inb && $0 !~ /^[ \t]*$/ && $0 !~ /^         / { inb = 0 }
    inb && tolower($0) ~ /[$][{][{].*needs/ { bad = 1 }
    END { if (bad) print "x" }')
  [ -z "$_aj2_runbad" ] || { echo "FAIL: aa-jobs-shape — HP-SCOPE-RUN: an aa-undef-proof run: body line holds an expression that names needs (a needs value interpolated into a script is an injection sink)"; _aj2_rc=1; }
  _aj2_bad=$(printf '%s\n' "$_aj2_stp" | awk -v want="        if: steps.scope.outputs.in_scope != 'false'" '
    function chk() { if (n >= 2 && !(ifs == 1 && ok == 1)) printf "%d ", n }
    /^      - / { chk(); n++; ifs = 0; ok = 0 }
    /^        if:/ { ifs++; if ($0 == want) ok = 1 }
    END { chk(); if (n < 2) printf "none " }')
  if printf '%s\n' "$_aj2_blk" | grep -Eq '^[[:space:]]*(- )?["'"'"']?continue-on-error["'"'"']?[[:space:]]*:'; then echo "FAIL: aa-jobs-shape — aa-undef-proof carries continue-on-error (at the job level or on a step): a masked proof is not a binding one"; _aj2_rc=1; fi
  [ -z "$_aj2_bad" ] || { echo "FAIL: aa-jobs-shape — every step from the second (after 'S1B proof scope') must carry exactly one step-level if: steps.scope.outputs.in_scope != 'false' (step(s): $_aj2_bad)"; _aj2_rc=1; }
  return "$_aj2_rc"
}

# _recordschecks_jobs_shape <ci-yml> -> rc 0 iff the records-checks job (SWAS-1421, the records-only lane) has the pinned shape, else a "FAIL: rc-jobs-shape" line each. Text, line-based, comments stripped.
#   The job runs only when the changes job's classifier says every path of the PR sits in the three export-ignored record folders, and it holds the two docs-leg checks that read those folders, as byte-twins of the legs' own steps.
#   The shape: the job-level keys are exactly needs, if, runs-on and steps (no env, permissions, defaults, continue-on-error or timeout); needs: changes; if: exactly records_only == 'true' (never != and never a second clause);
#   runs-on the RunsOn expression with the records-checks label; no not-required marker (the aggregator grades the job); no secret or token spelling; and exactly four step entries' worth of lines: one checkout whose with: holds
#   exactly fetch-depth: 0 and persist-credentials: false, then the whitespace-clean step and the owner-step-markers step, each a name and one run line, in that order. The C30 exemption in check_shard_join_shape holds only while this passes.
_rc_if="    if: needs.changes.outputs.records_only == 'true'"
_rc_runs_on="    runs-on: \${{ (!github.event.pull_request || github.event.pull_request.head.repo.full_name == github.repository) && vars.KIT_CI_RUNNER && format('runs-on={0}-{1}-records-checks/{2}', github.run_id, strategy.job-index, vars.KIT_CI_RUNNER) || 'ubuntu-24.04' }}"
_recordschecks_jobs_shape() {
  _rcs_rc=0
  _rcs_blk=$(_a1_block "$1" records-checks)
  if [ -z "$_rcs_blk" ]; then echo "FAIL: rc-jobs-shape — there is no records-checks job in $1"; return 1; fi
  _rcs_code=$(printf '%s\n' "$_rcs_blk" | grep -v '^[[:space:]]*#' | sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' | grep -v '^[[:space:]]*$' || :)
  _rcs_keys=$(printf '%s\n' "$_rcs_code" | awk '/^    [^ ]/ { k = $0; sub(/^    /, "", k); sub(/:.*$/, "", k); printf "%s ", k }')
  [ "$_rcs_keys" = "needs if runs-on steps " ] || { echo "FAIL: rc-jobs-shape — records-checks's job-level keys are not exactly needs, if, runs-on and steps (found: ${_rcs_keys:-none}): no env, permissions, defaults, continue-on-error, timeout or any other key"; _rcs_rc=1; }
  printf '%s\n' "$_rcs_code" | grep -Fxq '    needs: changes' || { echo "FAIL: rc-jobs-shape — records-checks's needs: is not exactly 'needs: changes'"; _rcs_rc=1; }
  printf '%s\n' "$_rcs_code" | grep -Fxq "$_rc_if" || { echo "FAIL: rc-jobs-shape — records-checks's job-level if: is not exactly \"needs.changes.outputs.records_only == 'true'\" (it runs only on a records-only PR: any other condition, or a second clause, changes which PRs skip the docs legs)"; _rcs_rc=1; }
  printf '%s\n' "$_rcs_code" | grep -Fxq "$_rc_runs_on" || { echo "FAIL: rc-jobs-shape — records-checks's runs-on is not the pinned RunsOn expression with the records-checks label"; _rcs_rc=1; }
  if printf '%s\n' "$_rcs_blk" | grep -qF "$_agg_marker"; then echo "FAIL: rc-jobs-shape — records-checks carries the not-required marker, but the aggregator grades it"; _rcs_rc=1; fi
  if printf '%s\n' "$_rcs_code" | grep -qiE 'secrets|github[.]token|GH_TOKEN|_TOKEN'; then echo "FAIL: rc-jobs-shape — records-checks names a secret or token: it holds none"; _rcs_rc=1; fi
  _rcs_stp=$(printf '%s\n' "$_rcs_code" | awk '/^    steps:[ \t]*$/ { on = 1; next } on')
  _rcs_n=$(printf '%s\n' "$_rcs_stp" | grep -c . || :)
  if [ "$_rcs_n" != 8 ]; then
    echo "FAIL: rc-jobs-shape — records-checks's steps are not exactly the checkout (a uses: line and a three-line with:), the whitespace-clean step and the owner-step-markers step, each a name and one run: line (found $_rcs_n lines of steps, want 8)"; _rcs_rc=1
  else
    _rcs_want="$(printf '%s\n' '        with:' '          fetch-depth: 0' '          persist-credentials: false')"
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 2,4p)" = "$_rcs_want" ] || { echo "FAIL: rc-jobs-shape — records-checks's checkout with: is not exactly fetch-depth: 0 and persist-credentials: false"; _rcs_rc=1; }
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 1p)" = '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1' ] || { echo "FAIL: rc-jobs-shape — records-checks's first step is not exactly the legs' pinned checkout (actions/checkout at the same sha)"; _rcs_rc=1; }
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 5p)" = '      - name: whitespace-clean live check (K12 — tracked source ships zero git-whitespace errors)' ] || { echo "FAIL: rc-jobs-shape — records-checks's second step name is not byte for byte the docs legs' whitespace-clean step name"; _rcs_rc=1; }
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 6p)" = '        run: sh conformance/whitespace-clean.sh' ] || { echo "FAIL: rc-jobs-shape — records-checks's second step does not run exactly: sh conformance/whitespace-clean.sh"; _rcs_rc=1; }
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 7p)" = '      - name: Owner-step marker sweep (stale OWNER STEP OPEN / not-yet-bound-live markers red)' ] || { echo "FAIL: rc-jobs-shape — records-checks's third step name is not byte for byte the docs legs' owner-step-markers step name"; _rcs_rc=1; }
    [ "$(printf '%s\n' "$_rcs_stp" | sed -n 8p)" = '        run: sh conformance/owner-step-markers.sh' ] || { echo "FAIL: rc-jobs-shape — records-checks's third step does not run exactly: sh conformance/owner-step-markers.sh"; _rcs_rc=1; }
  fi
  return "$_rcs_rc"
}

# aggregator_needs_lock <ci-yml> <ci-classify-changes.sh> -> rc0 iff both legs above hold.
aggregator_needs_lock() {
  _al_yml="$1"; _al_cls="$2"; _al_pin="${3:-$_AGG_CC_STEP_PIN}"
  { [ -f "$_al_yml" ] && [ -r "$_al_yml" ]; } || { echo "FAIL: aggregator-needs-lock — cannot read $_al_yml"; return 1; }
  { [ -f "$_al_cls" ] && [ -r "$_al_cls" ]; } || { echo "FAIL: aggregator-needs-lock — cannot read $_al_cls"; return 1; }

  # the ONE bracketed `needs: [...]` line — the conformance aggregator's, and the only job in this
  # file whose needs: is an array rather than a bare job name.
  _al_needs_n=$(grep -Ec '^ *needs: \[.*\]$' "$_al_yml")
  if [ "$_al_needs_n" -ne 1 ]; then
    echo "FAIL: aggregator-needs-lock — expected exactly one bracketed 'needs: [...]' line (the conformance aggregator's) in $_al_yml, found $_al_needs_n"
    return 1
  fi
  _al_needs_line=$(grep -E '^ *needs: \[.*\]$' "$_al_yml")
  _al_needs_raw=${_al_needs_line#*\[}; _al_needs_raw=${_al_needs_raw%%\]*}
  _al_needs_set=$(printf '%s' "$_al_needs_raw" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sort -u)

  # PG_NEEDED, minus the aggregator's own name (it is not a member of its own needs:), plus
  # conformance-docs (the CI-LANE-BY-CHANGE-CLASS shard the classifier does not itself gate).
  _al_pg_raw=$(grep -E "^PG_NEEDED='" "$_al_cls" | sed "s/^PG_NEEDED='//; s/'\$//")
  [ -n "$_al_pg_raw" ] || { echo "FAIL: aggregator-needs-lock — could not read PG_NEEDED from $_al_cls"; return 1; }
  _al_pg_set=$(printf '%s\n' $_al_pg_raw | grep -v '^conformance$')
  # SWAS-1421: records-checks is skipped on every ordinary PR, so it may never join PG_NEEDED (the all-shards evidence would never be met); it is an aggregator extra below, like conformance-docs.
  if printf '%s\n' $_al_pg_raw | grep -qx 'records-checks'; then
    echo "FAIL: aggregator-needs-lock — records-checks must never be in PG_NEEDED in $_al_cls (it is skipped on every PR that is not records-only, so the all-shards evidence would never be met; it is an aggregator extra, like conformance-docs)"
    return 1
  fi
  # SWAS-382 S3: plus `gate` and the six cheap jobs (CS_JOBS), which the aggregator grades in every mode (ci-gate-state.sh --aggregate) but PG_NEEDED does not carry:
  # the push-graded predicate keeps grading the shards, and `gate` and the cheap jobs re-run on every main push anyway.
  # SWAS-1421: plus `records-checks`, the records-only lane's job. It is skipped on every ordinary PR, so it can never join PG_NEEDED (the all-shards evidence would never be met); it is an extra here, like conformance-docs.
  _al_pg_set=$(printf '%s\nconformance-docs\nrecords-checks\ngate\n%s\n' "$_al_pg_set" "$(printf '%s\n' $CS_JOBS)" | grep -v '^$' | sort -u)

  _al_bad=0
  if [ "$_al_pg_set" != "$_al_needs_set" ]; then
    echo "FAIL: aggregator-needs-lock — PG_NEEDED (- conformance, + conformance-docs, + gate, + the cheap jobs) != the aggregator's needs::"
    echo "  derived from PG_NEEDED: $(printf '%s' "$_al_pg_set" | tr '\n' ' ')"
    echo "  aggregator needs:       $(printf '%s' "$_al_needs_set" | tr '\n' ' ')"
    _al_miss=''; _al_extra=''
    for _al_x in $_al_pg_set; do case " $(printf '%s' "$_al_needs_set" | tr '\n' ' ') " in *" $_al_x "*) : ;; *) _al_miss="$_al_miss $_al_x" ;; esac; done
    for _al_x in $_al_needs_set; do case " $(printf '%s' "$_al_pg_set" | tr '\n' ' ') " in *" $_al_x "*) : ;; *) _al_extra="$_al_extra $_al_x" ;; esac; done
    echo "  missing from the aggregator's needs:${_al_miss:- none}"
    echo "  not allowed in the aggregator's needs:${_al_extra:- none}"
    _al_bad=1
  fi

  # every job carrying the push-graded `if:` skip is in needs: or marked exempt on that same line.
  # AWK, not shell case-parsing (a job header can carry a trailing `# ...` comment on the SAME
  # line — `cf-doctor:            # 492s...` — which a plain `case '  '*:)` glob does not survive):
  # for each line containing `if:` and `push_graded`, print `<nearest-preceding-2-space-job>\t<line>`.
  _al_needs_sp=" $(printf '%s' "$_al_needs_set" | tr '\n' ' ') "
  _al_ifjobs_f=$(mktemp)
  awk '
    /^  [A-Za-z0-9_-]+:/ { j = $0; sub(/^  /, "", j); sub(/:.*/, "", j) }
    /if:/ && /push_graded/ { print j "\t" $0 }
  ' "$_al_yml" > "$_al_ifjobs_f"
  while IFS="$(printf '\t')" read -r _al_job _al_line; do
    [ -n "$_al_job" ] || continue
    case "$_al_needs_sp" in
      *" $_al_job "*) continue ;;                               # in needs: -> accounted for
    esac
    case "$_al_line" in
      *"$_agg_marker"*) continue ;;                             # marked exempt -> accounted for
    esac
    echo "FAIL: aggregator-needs-lock — job '$_al_job' carries the push-graded if: skip but is neither in the aggregator's needs: nor marked exempt ('$_agg_marker')"
    _al_bad=1
  done < "$_al_ifjobs_f"
  rm -f "$_al_ifjobs_f"

  # AGG-A1 (SWAS-1008 slice 3a, E57): on the KIT's own ci.yml only, both A1 jobs are in the aggregator's needs:. Without this leg, removing a job from needs: and PG_NEEDED together, with the exemption marker restored, passes
  # both legs above. The latch is AGG5's kit marker (docs/ROADMAP-KIT.md, export-ignored, E55) plus the kit workflow's own first-line marker, so an adopter tree and the fixtures of AGG1-AGG4 never read it.
  if [ -f "$(dirname "$0")/../docs/ROADMAP-KIT.md" ] && sed -n 1p "$_al_yml" | grep -q '^# Kit-own CI'; then
    for _al_a1 in a1-premise a1-premise-full; do
      case "$_al_needs_sp" in
        *" $_al_a1 "*) : ;;
        *) echo "FAIL: aggregator-needs-lock — AGG-A1: the A1 job '$_al_a1' is not in the aggregator's needs: (E57: a red A1 job must red the required conformance context)"; _al_bad=1 ;;
      esac
    done
    _a1_jobs_shape "$_al_yml" || _al_bad=1
    # AGG-PP (SWAS-1050 S1a, E57's route): the plant-proof job binds the merge the same way, under the same latch
    case "$_al_needs_sp" in
      *" plant-proof "*) : ;;
      *) echo "FAIL: aggregator-needs-lock — AGG-PP: the plant-proof job is not in the aggregator's needs: (a red plant proof must red the required conformance context)"; _al_bad=1 ;;
    esac
    _plantproof_jobs_shape "$_al_yml" || _al_bad=1
    _aaundef_jobs_shape "$_al_yml" || _al_bad=1   # M170 (E17 HP-SCOPE-AA: the aa-undef-proof job shape, under the same latch)
    _recordschecks_jobs_shape "$_al_yml" || _al_bad=1   # SWAS-1421 (the records-checks job shape, under the same latch; the C30 exemption in check_shard_join_shape rests on it)
    # AGG-S1B (SWAS-1050 S1b, E57's route): the two release-and-schedule proof jobs bind the merge the same way, under the same latch
    for _al_s1b in shape-c-proof aa-undef-proof; do
      case "$_al_needs_sp" in
        *" $_al_s1b "*) : ;;
        *) echo "FAIL: aggregator-needs-lock — AGG-S1B: the S1b proof job '$_al_s1b' is not in the aggregator's needs: (a red release-and-schedule proof must red the required conformance context)"; _al_bad=1 ;;
      esac
    done
  fi

  # the step-count pin on conformance-core.
  _al_cc=$(_agg_job_step_count "$_al_yml" conformance-core)
  if [ "$_al_cc" != "$_al_pin" ]; then
    echo "FAIL: aggregator-needs-lock — conformance-core carries $_al_cc top-level steps, pinned at $_al_pin; a step was added or removed without updating this lock's constant (and, before that, without confirming the new step's if: is accounted for)"
    _al_bad=1
  fi

  # SWAS-281 TW1: the non-required ci-time-report job can never red a run (continue-on-error, a timeout, in no needs:, every run: line wrapped).
  check_ci_time_report "$_al_yml" >&2 || { echo "FAIL: aggregator-needs-lock — the ci-time-report job (TW1) is not never-red; see above"; _al_bad=1; }

  [ "$_al_bad" = 0 ] || return 1
  echo "OK: aggregator-needs-lock — needs:/PG_NEEDED match, every push-graded job is accounted for, conformance-core step count pinned at $_al_pin"
  return 0
}

# ══ SWAS-281 (CI-TIME-BUDGET) TW1 — the WARN job can never red a run ═════════════════════════════════════════
# `ci-time-report` annotates measured minutes with ::warning:: only (hosted-runner time is not a red gate). A run that is not `success`
# trips ci-classify-changes.sh's run-not-success rule on the next push's grading, so a time report that could fail would cost coverage
# routing. The wrapper in the script cannot catch a job timeout, a failed checkout or a lost runner: `continue-on-error: true` on the JOB
# does. This lock holds, on the job's comment-stripped text: (a) job-level continue-on-error: true, (b) a timeout-minutes, (c) the name
# appears nowhere outside its own block (so it is in no `needs:` and no required context), (d) every run: command line ends `|| :` or
# `|| true` and no line holds an `exit`, (e) no ::error::. An ABSENT job passes (a job that is not there cannot red a run); the selftest's
# real-tree leg (TW1r) is what requires it to exist in the kit's ci.yml. HONEST CEILING: line-based, not a YAML parser.
check_ci_time_report() {  # <workflow-file> -> 0 ok or job absent; 1 not never-red
  _tw_blk=$(extract_job_block "$1" ci-time-report | sed 's/#.*//')
  [ -n "$_tw_blk" ] || return 0
  _tw_bad=0
  if [ "$(printf '%s\n' "$_tw_blk" | grep -c '^    continue-on-error: true[[:space:]]*$')" != 1 ]; then
    echo "FAIL: $1 ci-time-report must carry job-level 'continue-on-error: true' exactly once (a timeout or lost runner would otherwise make the run's conclusion failure) (TW1)" >&2; _tw_bad=1
  fi
  if ! printf '%s\n' "$_tw_blk" | grep -Eq '^    timeout-minutes: [0-9]+[[:space:]]*$'; then
    echo "FAIL: $1 ci-time-report must carry a job-level timeout-minutes (TW1)" >&2; _tw_bad=1
  fi
  _tw_re='(needs:.*|^[[:space:]]*-[[:space:]]+)ci-time-report([^A-Za-z0-9_./-]|$)|needs\.ci-time-report'
  _tw_all=$(sed 's/#.*//' "$1" | grep -Ec "$_tw_re" || true)
  _tw_own=$(printf '%s\n' "$_tw_blk" | grep -Ec "$_tw_re" || true)
  if [ "$_tw_all" != "$_tw_own" ]; then
    echo "FAIL: $1 the name ci-time-report appears outside its own job ($_tw_all lines in the file, $_tw_own inside it): it must be in no needs: and no required context (TW1)" >&2; _tw_bad=1
  fi
  # (f) it reads every other job's time, so it must wait for every other job: each job id in the file is in its needs: (block list or inline).
  _tw_ids=$(sed 's/#.*//' "$1" | awk '/^jobs:[ \t]*$/ { inj = 1; next } /^[^ \t]/ { inj = 0 } inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { j = $1; sub(/:$/, "", j); if (j != "ci-time-report") print j }')
  _tw_need=$(printf '%s\n' "$_tw_blk" | awk '
    /^    needs:/ { v = $0; sub(/^    needs:[ \t]*/, "", v); if (v != "") { gsub(/[\[\],]/, " ", v); k = split(v, t, " "); for (i = 1; i <= k; i++) print t[i]; n = 0 } else n = 1; next }
    n && /^      - / { print $2; next }
    n && !/^      / { n = 0 }')
  for _tw_j in $_tw_ids; do
    case " $(printf '%s' "$_tw_need" | tr '\n' ' ') " in
      *" $_tw_j "*) : ;;
      *) echo "FAIL: $1 ci-time-report does not list job $_tw_j in its needs: (it reads every job's time, so it must wait for every job; add it) (TW1)" >&2; _tw_bad=1 ;;
    esac
  done
  if printf '%s\n' "$_tw_blk" | grep -q '::error'; then
    echo "FAIL: $1 ci-time-report emits ::error:: (it annotates with ::warning:: only) (TW1)" >&2; _tw_bad=1
  fi
  _tw_unw=$(printf '%s\n' "$_tw_blk" | awk '
    function ends_ok(s) { return (s ~ /\|\| (:|true)[ \t]*$/) }
    /^ *(- )?run:/ {
      ind = match($0, /[^ -]/) - 1; v = $0; sub(/^ *(- )?run:[ \t]*/, "", v); blk = 0
      if (v ~ /^[|>]/) { blk = 1; rind = ind; next }
      if (v != "" && (!ends_ok(v) || v ~ /(^|[^A-Za-z_-])exit([^A-Za-z_-]|$)/)) print NR ": " v
      next
    }
    blk { if ($0 ~ /^[ \t]*$/) next; cur = match($0, /[^ ]/) - 1; if (cur <= rind) { blk = 0 } else { if (!ends_ok($0) || $0 ~ /(^|[^A-Za-z_-])exit([^A-Za-z_-]|$)/) print NR ": " $0; next } }')
  if [ -n "$_tw_unw" ]; then
    printf '%s\n' "$_tw_unw" | while IFS= read -r _tw_l; do echo "FAIL: $1 ci-time-report has a command outside the || : wrapper, or an exit (job line $(printf '%s' "$_tw_l" | tr -d '[:cntrl:]')) (TW1)" >&2; done
    _tw_bad=1
  fi
  return "$_tw_bad"
}

# ══ SWAS-281 (CI-TIME-BUDGET) — `--count-legs [<root>]`: the runner jobs one full run starts ═══════════════════
# Read-only. For every .github/workflows/*.yml|*.yaml with a `pull_request`, `push` or `pull_request_target` trigger it prints
# `<workflow> <job> <legs>` per job, then `total <n>`; the conformance-mass-budget `jobs` surface reads the total. A job's legs are its
# matrix size: the product of the axis lengths plus its `include:` entries (an include that only extends an existing combination is
# counted too, an over-count the design discloses); 1 with no matrix. FAIL-CLOSED (rc 1, `FAIL: count-legs --` lines): a matrix or
# strategy that is an expression or otherwise unparseable; a reusable-workflow `uses:` job (its legs cannot be counted from this file);
# a `workflow_run` trigger anywhere; a `pull_request_target` trigger outside ONE allowlist entry keyed to the file AND the job id
# (D-240919-2(3): the tracker board gate), where the file may hold exactly one job that names pull_request_target and it must be
# that one; a counted file with no parsable job; no counted file at all. HONEST CEILING: line-based awk at the indents the kit's
# workflows use, not a YAML parser; a flow-style `jobs: {..}` or a matrix built by a template would FAIL closed, not count.
CL_PRIV_FILE="adopter-tracker-gates.yml"
CL_PRIV_JOB="tracker-board-gates"
_cl_scan() {  # <workflow-file> -> records on stdout: `T <trigger>`, `J <job> <legs>`, `U <job>`, `X <job>`, `P <job>`
  sed 's/#.*//' "$1" | LC_ALL=C awk '
    function flush_job(   sz, k) {
      if (job == "") return
      if (matrix) {
        if (expr) { print "X " job; job = ""; return }
        for (k = 1; k <= naxes; k++) if (cnt[k] < 1) { print "X " job; job = ""; return }
        if (naxes == 0 && inc == 0) { print "X " job; job = ""; return }
        sz = (naxes > 0) ? 1 : 0
        for (k = 1; k <= naxes; k++) sz *= cnt[k]
        sz += inc
      } else sz = 1
      print "J " job " " sz
      job = ""
    }
    /^[ \t]*$/ { next }
    /^[^ \t]/ {
      flush_job(); injobs = 0; inon = 0
      if ($0 ~ /^("on"|\047on\047|on):/) {
        inon = 1; v = $0; sub(/^[^:]*:[ \t]*/, "", v); gsub(/[\[\],]/, " ", v)
        n = split(v, t, /[ \t]+/); for (i = 1; i <= n; i++) if (t[i] != "") print "T " t[i]
        next
      }
      if ($0 ~ /^jobs:[ \t]*$/) injobs = 1
      next
    }
    inon {
      if ($0 ~ /^  [A-Za-z_]+:/) { k = $1; sub(/:.*/, "", k); print "T " k }
      else if ($0 ~ /^  - /) { print "T " $2 }
      next
    }
    injobs && /^  [A-Za-z0-9_-]+:[ \t]*$/ {
      flush_job(); job = $1; sub(/:$/, "", job)
      matrix = 0; inmatrix = 0; expr = 0; naxes = 0; inc = 0; cur = ""; pdone = 0; delete cnt
      next
    }
    injobs && job != "" {
      ind = match($0, /[^ ]/) - 1
      if (!pdone && $0 ~ /pull_request_target/) { print "P " job; pdone = 1 }
      if (ind == 4 && $0 ~ /^    uses:/) print "U " job
      if (ind == 4 && $0 ~ /^    if:/) { iv = $0; sub(/^    if:[ \t]*/, "", iv); sub(/[ \t]+$/, "", iv); print "I " job " " iv }
      if (ind == 4 && $0 ~ /^    strategy:[ \t]*[^ \t]/) { matrix = 1; expr = 1 }
      if (ind == 6 && $0 ~ /^      matrix:/) {
        matrix = 1; inmatrix = 1; v = $0; sub(/^      matrix:[ \t]*/, "", v); if (v != "") expr = 1
        next
      }
      if (inmatrix && ind <= 6) inmatrix = 0
      if (!inmatrix) next
      if (ind == 8 && $0 ~ /^        [A-Za-z0-9_-]+:/) {
        key = $1; sub(/:$/, "", key); v = $0; sub(/^        [A-Za-z0-9_-]+:[ \t]*/, "", v)
        if (key == "include") { cur = "include"; if (v != "") expr = 1 }
        else if (key == "exclude") { cur = "exclude" }
        else {
          cur = "axis"; naxes++; cnt[naxes] = 0
          if (v ~ /\$\{\{/) expr = 1
          else if (v ~ /^\[/) { s = v; gsub(/[\[\] \t]/, "", s); cnt[naxes] = (s == "") ? 0 : gsub(/,/, ",", s) + 1 }
          else if (v != "") expr = 1
        }
        next
      }
      if (ind >= 10 && $0 ~ /^ *- /) {
        if (cur == "axis") cnt[naxes]++
        else if (cur == "include") inc++
      }
    }
    END { flush_job() }'
}
count_legs_run() {  # <root> -> 0 ok; 1 a refusal (FAIL lines on stdout)
  _cl_root=${1:-.}; _cl_bad=0; _cl_tot=0; _cl_files=0
  for _cl_f in "$_cl_root"/.github/workflows/*.yml "$_cl_root"/.github/workflows/*.yaml; do
    [ -f "$_cl_f" ] || continue
    _cl_b=${_cl_f##*/}
    case "$_cl_b" in *[!A-Za-z0-9._-]*) echo "FAIL: count-legs -- a workflow file name is off-shape (want [A-Za-z0-9._-]+): [$(printf '%s' "$_cl_b" | tr -d '[:cntrl:]')]"; _cl_bad=1; continue ;; esac
    _cl_rec=$(_cl_scan "$_cl_f")
    _cl_tr=" $(printf '%s\n' "$_cl_rec" | sed -n 's/^T //p' | tr '\n' ' ') "
    case "$_cl_tr" in *" workflow_run "*) echo "FAIL: count-legs -- $_cl_b has a workflow_run trigger: it runs work this count cannot see, with the base's privileges (forbidden everywhere)"; _cl_bad=1; continue ;; esac
    _cl_priv=$(printf '%s\n' "$_cl_rec" | sed -n 's/^P //p')
    case "$_cl_tr" in *" pull_request_target "*)
      if [ "$_cl_b" != "$CL_PRIV_FILE" ]; then
        echo "FAIL: count-legs -- $_cl_b has a pull_request_target trigger and is not the one allowlisted file ($CL_PRIV_FILE, job $CL_PRIV_JOB; ruling D-240919-2(3)); a new privileged trigger is a deliberate control-plane edit"; _cl_bad=1; continue
      fi
      if [ "$_cl_priv" != "$CL_PRIV_JOB" ]; then
        echo "FAIL: count-legs -- $_cl_b must hold exactly one privileged (pull_request_target) job and it must be $CL_PRIV_JOB; found: [$(printf '%s' "$_cl_priv" | tr '\n' ' ' | tr -d '[:cntrl:]')]"; _cl_bad=1; continue
      fi
      # A job with NO job-level `if:` also runs on pull_request_target (a workflow-level trigger reaches every job), so every OTHER job in this
      # file must carry an `if:` that names only the schedule / workflow_dispatch events.
      _cl_ifs=$(printf '%s\n' "$_cl_rec" | sed -n 's/^I //p')
      _cl_fb=0
      for _cl_oj in $(printf '%s\n' "$_cl_rec" | sed -n 's/^J \([^ ]*\) .*/\1/p'); do
        [ "$_cl_oj" != "$CL_PRIV_JOB" ] || continue
        _cl_it=$(printf '%s\n' "$_cl_ifs" | sed -n "s/^$_cl_oj //p" | head -n 1)
        if [ -z "$_cl_it" ]; then
          echo "FAIL: count-legs -- $_cl_b job [$_cl_oj] has no job-level if: and so also runs on pull_request_target; every job in the allowlisted file other than $CL_PRIV_JOB must name only schedule or workflow_dispatch"; _cl_fb=1; continue
        fi
        if ! printf '%s' "$_cl_it" | LC_ALL=C grep -qE "^github\.event_name == '(schedule|workflow_dispatch)'( \|\| github\.event_name == '(schedule|workflow_dispatch)')*\$"; then
          echo "FAIL: count-legs -- $_cl_b job [$_cl_oj] has an if: that does not name only schedule or workflow_dispatch (privileged-trigger reach)"; _cl_fb=1
        fi
      done
      if [ "$_cl_fb" -ne 0 ]; then _cl_bad=1; continue; fi ;;
    esac
    case "$_cl_tr" in *" pull_request "*|*" push "*|*" pull_request_target "*) : ;; *) continue ;; esac
    _cl_files=$((_cl_files + 1)); _cl_njobs=0
    _cl_u=$(printf '%s\n' "$_cl_rec" | sed -n 's/^U //p')
    if [ -n "$_cl_u" ]; then echo "FAIL: count-legs -- $_cl_b job [$(printf '%s' "$_cl_u" | tr '\n' ' ')] is a reusable-workflow uses: job: its legs cannot be counted from this file"; _cl_bad=1; continue; fi
    _cl_x=$(printf '%s\n' "$_cl_rec" | sed -n 's/^X //p')
    if [ -n "$_cl_x" ]; then echo "FAIL: count-legs -- $_cl_b job [$(printf '%s' "$_cl_x" | tr '\n' ' ')] has a matrix or strategy that is an expression or cannot be parsed: its legs cannot be counted (never 1)"; _cl_bad=1; continue; fi
    _cl_jl=$(printf '%s\n' "$_cl_rec" | sed -n 's/^J //p')
    _cl_njobs=$(printf '%s\n' "$_cl_jl" | grep -c '[^[:space:]]' || true)
    printf '%s\n' "$_cl_jl" | awk -v f="$_cl_b" 'NF == 2 { print f " " $1 " " $2 }'
    _cl_tot=$((_cl_tot + $(printf '%s\n' "$_cl_jl" | awk 'NF == 2 { t += $2 } END { print t + 0 }')))
    if [ "$_cl_njobs" -eq 0 ]; then echo "FAIL: count-legs -- $_cl_b has a pull_request/push trigger but no parsable job: a zero reading is a broken counter, not a free workflow"; _cl_bad=1; fi
  done
  if [ "$_cl_files" -eq 0 ]; then echo "FAIL: count-legs -- no workflow with a pull_request or push trigger under $_cl_root/.github/workflows (a zero reading is a broken counter)"; _cl_bad=1; fi
  [ "$_cl_bad" -eq 0 ] || return 1
  echo "total $_cl_tot"
  return 0
}

# ══ SWAS-409 (CI-SHAPING S4) — C30/C31/C32: THE SHARD JOINS ════════════════════════════════════════════════════
# `conformance-selftests` (n = 4) and `conformance-docs` (n = 2) run as static non-matrix legs `<join>-1..n` and a JOIN that keeps the old job name,
# so the aggregator, PG_NEEDED and branch protection are untouched. `--shard-join <join> "$LEG_RESULTS" [<workflow>]` is the join's first step:
#   C31  the structure holds: legs named <join>-1..n (n >= 2) each once; the join's needs: is a BLOCK list of exactly `changes` plus the legs; the
#        job-level env LEG_RESULTS names each leg's needs.<leg>.result once, in order (job level, never step level: a job-level ${{ }} env makes
#        prepush-lane.sh turn every join step into a context line, which keeps its --derive parity exact); the join runs under !cancelled(); and
#        NOTHING IN A LEG CAN LET A MEMBER'S FAILURE READ AS SUCCESS (the lock class of BR19 above): no step-level if:, no step- or job-level
#        continue-on-error (a job-level one reports `success`), no matrix, no custom shell (a step `shell:` or a job- or workflow-level
#        `defaults: run: shell:` other than exactly bash or sh; `bash {0}` drops -e, so a multi-command step would grade only its last command), no
#        GITHUB_ENV / BASH_ENV / GITHUB_PATH in a leg (T0: the install trio writes none, so the lock bans them everywhere, stricter than "outside
#        the prologue" with the same verdict on the real tree), no BASH_ENV or ENV key in an env: map at workflow, job or step level (bash sources
#        it before every step, so it could `set +e`). Selftest legs 2-n carry a BYTE COPY of leg 1's install trio.
#        Then every leg result must be `success`, and an IN-RUN NEGATIVE runs the same predicate on a synthesised `success skipped ...` and requires a RED.
#   C30  docs: the legs hold exactly the pinned member count (steps minus the checkout and jq prologue), no member twice, none byte-equal to a step
#        of a non-leg job (ONE exemption, SWAS-1421 erratum E2: the job `records-checks`, only while _recordschecks_jobs_shape holds), no leg without a member. CEILING: weaker than C29 — a step swapped at the same count, and an in-place edit of a member's
#        run text, pass; both rest on review.
#   C32  (selftests) the join's `Battery complete (gate-test)` is its LAST step, after the shard-join and --legs steps, and no leg carries a
#        gate-test id: reaching it attests every join check, which attest every leg (extends OT15 in the KIT section of the selftest).
# HONEST CEILING: line-based awk at the indents the kit's workflows use (jobs at 2, steps at 6, step keys at 8), the same as the rest of this file; it
# is not a YAML parser. extract_job_block is the one extractor (no second parser); _sj_blk only cuts its output at a job header that carries a comment.
_SJ_DOCS_PIN=50   # T0 (SWAS-409 plan §2.6): the 61 docs steps minus the checkout and the jq probe; SWAS-627 removed one docs step (59 -> 58); SWAS-629 folded the ten per-profile incept steps into one loop (58 -> 49). SWAS-1397 added the builder-tools real-path docs step (49 -> 50). Adding or removing a docs step reds until this moves, by a deliberate control-plane edit.
_sj_marker='not a required check -> a job-level skip is safe'
_sj_fail() { echo "FAIL: shard-join — $*"; _sj_bad=1; }
_sj_blk() {  # <wf> <job> -> the job's lines, cut at the next 2-space job header even when that header carries a trailing comment
  extract_job_block "$1" "$2" | awk 'NR == 1 { print; next } /^  [A-Za-z0-9_-]+:([ \t]|$)/ { exit } { print }'
}
_sj_code() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' || :; }   # code lines only: no comment-only and no blank lines
# SWAS-554: shard_join_run and the kit's --own-tree run check_yaml_forms first, which refuses a quoted key, a flow form, an anchor and an alias; the readers below keep their code as the second line.
_sj_nk() { sed -E "s/^( *(- )?)[\"']([A-Za-z0-9_.-]+)[\"'][[:space:]]*:/\1\3:/"; }   # S-M1/S-M2: a quoted mapping key ("if": false) reads as the bare key, so no lock below is escaped by quoting it
_sj_noalias() {  # <label> <normalised code lines> -> a FAIL when a merge key or an alias could hide a key from the locks (the line-based reader cannot expand either)
  printf '%s\n' "$2" | grep -Eq '^ *(- )?<<[[:space:]]*:|:[[:space:]]+\*[A-Za-z0-9_-]+[[:space:]]*(#.*)?$|^ *- \*[A-Za-z0-9_-]+' && _sj_fail "$1 uses a YAML merge key or alias, which the line-based locks cannot expand (write the keys out)"
  return 0
}
_sj_locks() {  # <label: leg X | join X> <normalised code lines> -> a FAIL per way to make a step's failure read as success or change how a later step runs (one body for a leg and a join)
  printf '%s\n' "$2" | grep -Eq '^(        |      - )if[[:space:]]*:' && _sj_fail "$1 carries a step-level if: (a skipped member reads as success)"
  printf '%s\n' "$2" | grep -Eq '^    continue-on-error[[:space:]]*:' && _sj_fail "$1 carries a job-level continue-on-error (the job reports success whatever failed)"
  printf '%s\n' "$2" | grep -Eq '^(        |      - )continue-on-error[[:space:]]*:' && _sj_fail "$1 carries a step-level continue-on-error (it masks that step)"
  for _sjl_sh in $(_sj_shells "$2" S); do
    case "$_sjl_sh" in bash|sh) : ;; *) _sj_fail "$1 has a custom shell on a step ($_sjl_sh): a template such as 'bash {0}' drops -e, so a multi-command step would grade only its last command" ;; esac
  done
  for _sjl_sh in $(_sj_shells "$2" D); do
    case "$_sjl_sh" in bash|sh) : ;; *) _sj_fail "$1 has a custom shell in its job-level defaults ($_sjl_sh): it applies to every step, and a template such as 'bash {0}' drops -e" ;; esac
  done
  printf '%s\n' "$2" | grep -Eq 'GITHUB_ENV|BASH_ENV|GITHUB_PATH' && _sj_fail "$1 names GITHUB_ENV, BASH_ENV or GITHUB_PATH: it may not change how a later step runs or what it inherits"
  printf '%s\n' "$2" | grep -Eq '^ +ENV[[:space:]]*:' && _sj_fail "$1 sets an ENV key in an env: map: bash sources it before every step"
  return 0
}
_sj_errexit() {  # <label> <leg code lines> -> a FAIL when a leg's run text switches errexit off or ends a step in a bare exit 0 (S-L1/R-M1: either lets a failed member read as success)
  printf '%s\n' "$2" | grep -Eq '^[[:space:]]*(- )?(run:[[:space:]]*)?set([[:space:]]+[-+][A-Za-z]+)*[[:space:]]+\+[A-Za-z]*e[A-Za-z]*([[:space:];&]|$)|^[[:space:]]*(- )?(run:[[:space:]]*)?set[[:space:]]+\+o[[:space:]]+errexit' && _sj_fail "$1 switches errexit off with set +e: a failing member would not fail the step"
  printf '%s\n' "$2" | grep -Eq '^[[:space:]]*(- )?(run:[[:space:]]*)?exit 0[[:space:]]*(#.*)?$' && _sj_fail "$1 carries a bare exit 0: the step reads as success whatever ran before it"
  return 0
}
_sj_allow() {  # <label> <join|leg> <job block, raw> <wf> <job> -> a FAIL per line whose shape is not on the allow-list (option A: an allow-list, not pattern-chasing)
  # Allowed: a comment or blank; a run block body (deeper than its run: key; also no command may start with trap, shopt, set +e/+o or a bare exit 0); and
  # the bare keys of the measured set: job 4 needs/if/runs-on/steps/env, job env 6 LEG_RESULTS (join), step start 6 name/uses, step 8 env/id/run/uses/with,
  # 10 GH_TOKEN/fetch-depth/node-version/persist-credentials (SWAS-280: a moved leg's checkout drops the token; the key can only narrow), a needs item 6. A value may not open with { [ ! & * | > (a block header only on run), a quote must close on its line.
  _sja_b=$(grep -n -m 1 -E "^  $5:([[:space:]]|\$)" "$4" | cut -d: -f1)
  _sja_o=$(printf '%s\n' "$3" | awk -v lab="$1" -v kind="$2" -v base="${_sja_b:-1}" '
    function bad(why) { printf "FAIL: shard-join — %s line %d: %s: %s\n", lab, base + NR - 1, why, substr($0, 1, 80); n++ }
    function shape(v) {  # 1 = a value that may stand, 2 = a block-scalar header, 0 = not allowed
      sub(/^[ \t]+/, "", v)
      if (v ~ /^#/) return 1
      if (v ~ /^"/) return (v ~ /^"([^"\\]|\\.)*"([ \t]+#.*)?$/)
      if (v ~ /^\047/) return (v ~ ("^\047([^\047]|\047\047)*\047([ \t]+#.*)?$"))
      sub(/[ \t]+#.*$/, "", v); sub(/[ \t]+$/, "", v)
      if (v ~ /^[|>][-+0-9]*$/) return 2
      return (v !~ /^[{\[!&*|>]/)
    }
    function key(t, set) { k = t; sub(/:.*$/, "", k); return (t ~ /^[A-Za-z_][A-Za-z0-9_-]*:([ \t]|$)/ && index(" " set " ", " " k " ")) }
    NR == 1 { if ($0 !~ /^  [a-z0-9-]+:[ \t]*(#.*)?$/) bad("line shape not in the allow-list"); next }
    blk {
      if ($0 ~ /^[ \t]*$/) next
      match($0, /^ */)
      if (RLENGTH > 8) {
        t = substr($0, RLENGTH + 1)
        if (t ~ /^trap([ \t]|$)/ || t ~ /^shopt([ \t]|$)/ || t ~ /^set[ \t]+([^#]*[ \t])?\+[A-Za-z]*[eo]/ || t ~ /^exit[ \t]+0([ \t;&|#]|$)/) bad("block-scalar content may not start a command with trap, shopt, set +e/+o or a bare exit 0")
        next
      }
      blk = 0
    }
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    {
      match($0, /^ */); ind = RLENGTH; t = substr($0, ind + 1); ok = 0; v = t; sub(/^[^:]*:/, "", v)
      if (ind == 4 && key(t, "needs if runs-on steps env")) { ctx = k; ok = shape(v) }
      else if (ind == 6 && t ~ /^- /) {
        item = substr(t, 3); iv = item; sub(/^[^:]*:/, "", iv)
        if (ctx == "needs") ok = (item ~ /^[a-z0-9-]+[ \t]*(#.*)?$/)
        else if (ctx == "steps" && key(item, "name uses")) ok = shape(iv)
      }
      else if (ind == 6 && ctx == "env" && kind == "join" && key(t, "LEG_RESULTS")) ok = shape(v)
      else if (ind == 8 && key(t, "env id run uses with")) { ok = shape(v); if (ok == 2 && k != "run") ok = 0; if (ok == 2) blk = 1 }
      else if (ind == 10 && key(t, "GH_TOKEN fetch-depth node-version persist-credentials")) ok = shape(v)
      if (ok == 0) bad("line shape not in the allow-list")
    }
    END { exit 0 }')
  [ -z "$_sja_o" ] || { printf '%s\n' "$_sja_o"; _sj_bad=1; }
  return 0
}
_sj_join_steps() {  # <wf> <join> <shard-join line> <legs line|-> -> ok | bad: the join's steps are EXACTLY the token-free checkout, the shard-join call, (selftests) the --legs call, (selftests) gate-test (R-I1)
  _sj_steps "$1" "$2" | cut -f3 | awk -F'~' -v c1="$3" -v c2="$4" '
    { n = NR }
    NR == 1 { bad += !($1 ~ /^      - uses: actions\/checkout@/ && NF == 3 && $2 == "        with:" && $3 == "          persist-credentials: false"); next }   # SWAS-1423: the join is moved, so its checkout is token-free (R2)
    NR == 2 { bad += !(NF == 2 && $1 ~ /^      - name:/ && $2 == c1); next }
    NR == 3 && c2 != "-" { bad += !(NF == 2 && $1 ~ /^      - name:/ && $2 == c2); next }
    NR == 4 && c2 != "-" { bad += !(NF == 3 && $1 ~ /^      - name:/ && $2 == "        id: gate-test" && $3 ~ /^        run:/); next }
    { bad++ }
    END { if (n != (c2 == "-" ? 2 : 4)) bad++; print (bad ? "bad" : "ok") }'
}
_sj_legs() {  # <wf> <join> -> the leg job keys <join>-<digits>, in file order
  sed 's/#.*//' "$1" | awk -v j="$2" '$0 ~ ("^  " j "-[0-9]+:[ \t]*$") { k = $1; sub(/:$/, "", k); print k }'
}
_sj_steps() {  # <wf> <job> -> one record per step: name TAB id TAB key; key = the step's code lines joined with ~ (comments and blanks dropped)
  _sj_blk "$1" "$2" | awk '
    function flush() { if (instep) printf "%s\t%s\t%s\n", sname, sid, key; instep = 0; sname = ""; sid = ""; key = "" }
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    /^    steps:([ \t]|$)/ { st = 1; next }   # a needs: list is 6-space dash lines too: only what follows steps: is a step
    !st { next }
    /^      - / { flush(); instep = 1 }
    instep {
      key = key (key == "" ? "" : "~") $0
      l = $0; sub(/^      - /, "        ", l)
      if (l ~ /^        name:/) { v = l; sub(/^        name:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); sname = v }
      if (l ~ /^        id:/) { v = l; sub(/^        id:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); sid = v }
    }
    END { flush() }'
}
_sj_trio_key() {  # <wf> <leg> <name-prefix> -> the key of the leg's first step whose name starts with the prefix
  _sj_steps "$1" "$2" | awk -F'\t' -v p="$3" 'index($1, p) == 1 { print $3; exit }'
}
_sj_shells() {  # <leg code lines> <S|D> -> the `shell:` values (spaces as ~), S = on a step (any indent but inside defaults:), D = inside the job-level defaults: block
  printf '%s\n' "$1" | awk -v want="$2" '
    /^    defaults[ \t]*:/ { ind = 1; next }
    ind && /^    [^ ]/ { ind = 0 }
    /^ *(- )?shell[ \t]*:/ {
      v = $0; sub(/^ *(- )?shell[ \t]*:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); gsub(/["\047]/, "", v); gsub(/ /, "~", v)
      if ((ind ? "D" : "S") == want) print v
    }'
}
_sj_results() {  # <legs: space list> <results: space list> -> 0 only with exactly one `success` per leg; names each break
  _sr_rc=0
  if [ -z "$(printf '%s' "$2" | tr -d ' ')" ]; then echo "FAIL: shard-join — no leg results (an empty LEG_RESULTS adjudicated nothing)"; return 1; fi
  _sr_nl=$(printf '%s\n' $1 | grep -c .)
  _sr_nr=$(printf '%s\n' $2 | grep -c .)
  if [ "$_sr_nr" -ne "$_sr_nl" ]; then echo "FAIL: shard-join — $_sr_nr results for $_sr_nl legs (a leg's result is missing or extra)"; return 1; fi
  set -- $1 -- $2
  _sr_legs=""
  while [ "$1" != -- ]; do _sr_legs="$_sr_legs $1"; shift; done
  shift
  for _sr_leg in $_sr_legs; do
    if [ "$1" != success ]; then echo "FAIL: shard-join — leg $_sr_leg reported '$1'"; _sr_rc=1; fi
    shift
  done
  return "$_sr_rc"
}
check_shard_join_shape() {  # <workflow> <join> [<docs-pin>] -> 0 sound; 1 with each break printed as a `FAIL: shard-join — ...` line on stdout
  _sj_wf=$1; _sj_join=$2; _sj_pin=${3:-$_SJ_DOCS_PIN}; _sj_bad=0
  [ -f "$_sj_wf" ] || { _sj_fail "workflow not found: $_sj_wf"; return 1; }
  _sj_ll=$(_sj_legs "$_sj_wf" "$_sj_join")
  if [ -z "$_sj_ll" ]; then _sj_fail "no leg jobs named $_sj_join-<n> in $_sj_wf (a join with no legs grades nothing)"; return 1; fi
  _sj_n=$(printf '%s\n' "$_sj_ll" | grep -c .)
  [ "$_sj_n" -ge 2 ] || _sj_fail "$_sj_join has $_sj_n leg: at least 2 are needed (one leg is not a shard)"
  _sj_i=1
  for _sj_l in $_sj_ll; do
    [ "$_sj_l" = "$_sj_join-$_sj_i" ] || _sj_fail "leg jobs must be named $_sj_join-1..$_sj_n, each once, in order (found $_sj_l at position $_sj_i)"
    _sj_i=$((_sj_i + 1))
  done
  _sj_jb=$(_sj_blk "$_sj_wf" "$_sj_join")
  if [ -z "$_sj_jb" ]; then _sj_fail "no join job $_sj_join in $_sj_wf"; return 1; fi
  _sj_jc=$(printf '%s\n' "$_sj_jb" | _sj_code | _sj_nk)
  _sj_noalias "join $_sj_join" "$_sj_jc"
  _sj_allow "join $_sj_join" join "$_sj_jb" "$_sj_wf" "$_sj_join"
  # the join's needs: is a block list of exactly `changes` plus the legs
  if ! printf '%s\n' "$_sj_jc" | grep -q '^    needs:[[:space:]]*$'; then
    _sj_fail "the join's needs: must be a block list (needs: then one '- <job>' line each), naming changes and every leg"
  else
    _sj_nd=$(printf '%s\n' "$_sj_jc" | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - / { v = $0; sub(/^      - /, "", v); sub(/[ \t]+$/, "", v); print v; next } n { exit }')
    for _sj_x in changes $_sj_ll; do
      printf '%s\n' "$_sj_nd" | grep -qx -- "$_sj_x" || _sj_fail "the join's needs: lacks $_sj_x"
    done
    for _sj_x in $_sj_nd; do
      case " changes $(printf '%s' "$_sj_ll" | tr '\n' ' ') " in
        *" $_sj_x "*) : ;;
        *) _sj_fail "the join's needs: names $_sj_x, which is neither changes nor a leg" ;;
      esac
    done
  fi
  # LEG_RESULTS: ONE key, at JOB level (6-space entry under a 4-space env:), naming each leg's result once, in leg order, and nothing else
  if [ "$(printf '%s\n' "$_sj_jc" | grep -c 'LEG_RESULTS[[:space:]]*:')" -ne 1 ]; then
    _sj_fail "LEG_RESULTS must be declared exactly once, as a JOB-level env of the join (a step-level one leaves the join's other steps deriving into the local pre-push lane)"
  fi
  _sj_lr=$(printf '%s\n' "$_sj_jc" | awk '/^    env:[ \t]*$/ { e = 1; next } e && /^      LEG_RESULTS:/ { v = $0; sub(/^      LEG_RESULTS:[ \t]*/, "", v); print v; exit } e && !/^      / { exit }')
  if [ -z "$_sj_lr" ]; then
    _sj_fail "LEG_RESULTS must be a job-level env of the join (env: at 4 spaces, LEG_RESULTS at 6), not a step-level one"
  else
    _sj_got=$(printf '%s\n' "$_sj_lr" | grep -o 'needs\.[A-Za-z0-9_-]*\.result' | tr '\n' ' ')
    _sj_want=""
    for _sj_x in $_sj_ll; do _sj_want="${_sj_want}needs.$_sj_x.result "; done
    [ "$_sj_got" = "$_sj_want" ] || _sj_fail "LEG_RESULTS must name each leg's needs.<leg>.result exactly once, in leg order (got: ${_sj_got:-none}; want: $_sj_want)"
    _sj_rest=$(printf '%s\n' "$_sj_lr" | sed 's/\${{[[:space:]]*needs\.[A-Za-z0-9_-]*\.result[[:space:]]*}}//g; s/"//g' | tr -d ' ')
    [ -z "$_sj_rest" ] || _sj_fail "LEG_RESULTS may hold only the needs.<leg>.result expressions (found extra text: $_sj_rest)"
  fi
  # the join runs even when a leg failed or was cancelled (the explicit LEG_RESULTS check then reds by name)
  printf '%s\n' "$_sj_jc" | grep -E '^    if:' | sed 's/[[:space:]]#.*//' | grep -qF '!cancelled()' || _sj_fail "the join's if: must carry !cancelled() (so a failed leg reds the join by name instead of skipping it)"
  # the join's steps: the shard-join call (it carries the in-run negative) first, then (selftests) the partition check, then gate-test last
  _sj_c1="        run: sh conformance/ci-gates.sh --shard-join $_sj_join \"\$LEG_RESULTS\""
  if [ "$(printf '%s\n' "$_sj_jc" | grep -c -x -F -- "$_sj_c1")" -ne 1 ]; then
    _sj_fail "the join must run, as a one-line step, exactly: sh conformance/ci-gates.sh --shard-join $_sj_join \"\$LEG_RESULTS\" (that call carries the in-run negative)"
  fi
  # R-I1: the join's step list is EXACT (a masked or extra step would let the join green without attesting the legs), and the join gets the leg locks
  _sj_c2l=-; [ "$_sj_join" = conformance-selftests ] && _sj_c2l="        run: sh conformance/ci-selftest-coverage.sh --legs $_sj_join"
  [ "$(_sj_join_steps "$_sj_wf" "$_sj_join" "$_sj_c1" "$_sj_c2l")" = ok ] || _sj_fail "the join's step list must be exactly: the checkout (with: persist-credentials: false and nothing else), the shard-join call$([ "$_sj_c2l" = - ] || echo ', the --legs call, gate-test (id gate-test)') and nothing else, each a single run or uses (no extra step, no other with:/env:)"
  _sj_locks "join $_sj_join" "$_sj_jc"
  printf '%s\n' "$_sj_jc" | grep -Eq '^        env[[:space:]]*:' && _sj_fail "join $_sj_join carries a step-level env: (the join's inputs are its job-level env and nothing else)"
  if [ "$_sj_join" = conformance-selftests ]; then
    _sj_c2="        run: sh conformance/ci-selftest-coverage.sh --legs $_sj_join"
    [ "$(printf '%s\n' "$_sj_jc" | grep -c -x -F -- "$_sj_c2")" -eq 1 ] || _sj_fail "the join must run, as a one-line step, exactly: sh conformance/ci-selftest-coverage.sh --legs $_sj_join (the selftest partition)"
    _sj_n1=$(printf '%s\n' "$_sj_jc" | grep -n -x -F -- "$_sj_c1" | head -n 1 | cut -d: -f1)
    _sj_n2=$(printf '%s\n' "$_sj_jc" | grep -n -x -F -- "$_sj_c2" | head -n 1 | cut -d: -f1)
    _sj_n3=$(printf '%s\n' "$_sj_jc" | grep -n -E '^        id:[[:space:]]*gate-test[[:space:]]*$' | head -n 1 | cut -d: -f1)
    _sj_gt=$(_sj_steps "$_sj_wf" "$_sj_join" | awk -F'\t' '$2 == "gate-test" { c++ } END { print c + 0 }')
    _sj_last=$(_sj_steps "$_sj_wf" "$_sj_join" | tail -n 1 | cut -f2)
    if [ "$_sj_gt" -ne 1 ] || [ "$_sj_last" != gate-test ]; then
      _sj_fail "gate-test must be the last step of the join, exactly once (reaching it attests the shard-join and partition steps above it, which attest every leg; gate-test steps: $_sj_gt, last step id: ${_sj_last:-none})"
    elif [ -n "$_sj_n1" ] && [ -n "$_sj_n2" ] && { [ "$_sj_n1" -gt "$_sj_n3" ] || [ "$_sj_n2" -gt "$_sj_n3" ]; }; then
      _sj_fail "gate-test must come after the shard-join and --legs steps it attests"
    fi
    for _sj_l in $_sj_ll; do
      _sj_steps "$_sj_wf" "$_sj_l" | awk -F'\t' '$2 == "gate-test" { f = 1 } END { exit !f }' && _sj_fail "leg $_sj_l carries id: gate-test, which belongs to the join (a leg-level gate-test attests only that leg)"
    done
  fi
  # workflow-level surface: a custom shell, or a BASH_ENV / ENV key in an env: map, applies to every leg
  _sj_top=$(awk '/^jobs:/ { exit } { print }' "$_sj_wf" | _sj_code | _sj_nk)
  for _sj_sh in $(printf '%s\n' "$_sj_top" | sed -n 's/^ *shell:[[:space:]]*//p' | sed "s/[[:space:]]*\$//; s/[\"']//g" | tr ' ' '~'); do
    case "$_sj_sh" in bash|sh) : ;; *) _sj_fail "the workflow-level defaults set a custom shell ($_sj_sh): a template such as 'bash {0}' drops -e, so a multi-command leg step would grade only its last command" ;; esac
  done
  printf '%s\n' "$_sj_top" | grep -Eq '^ +(BASH_ENV|ENV)[[:space:]]*:|BASH_ENV' && _sj_fail "the workflow-level env names BASH_ENV or ENV: bash sources it before every step, so it could turn off -e for every leg"
  # per leg: nothing may let a member's failure read as success
  for _sj_l in $_sj_ll; do
    _sj_lb=$(_sj_blk "$_sj_wf" "$_sj_l"); _sj_lc=$(printf '%s\n' "$_sj_lb" | _sj_code | _sj_nk)
    printf '%s\n' "$_sj_lb" | grep -E '^    if:' | grep -qF -- "$_sj_marker" || _sj_fail "leg $_sj_l: its job-level if: lacks the marker '$_sj_marker' on the same line (the aggregator lock needs it)"
    printf '%s\n' "$_sj_lc" | grep -Eq '^    strategy[[:space:]]*:' && _sj_fail "leg $_sj_l is a matrix (strategy:): legs are static job keys, because a matrix job disqualifies every step from the local pre-push lane"
    _sj_noalias "leg $_sj_l" "$_sj_lc"
    _sj_allow "leg $_sj_l" leg "$_sj_lb" "$_sj_wf" "$_sj_l"
    _sj_locks "leg $_sj_l" "$_sj_lc"
    _sj_errexit "leg $_sj_l" "$_sj_lc"
  done
  # selftests: legs 2-n carry a byte copy of leg 1's install trio (the three steps that change the runner for every later step)
  if [ "$_sj_join" = conformance-selftests ]; then
    for _sj_p in "Install Node 24" "Install the sandbox's Linux prerequisites" "Allow unprivileged user namespaces"; do
      _sj_k1=$(_sj_trio_key "$_sj_wf" "$_sj_join-1" "$_sj_p")
      if [ -z "$_sj_k1" ]; then _sj_fail "leg $_sj_join-1 lacks the install trio step '$_sj_p...'"; continue; fi
      _sj_i=1
      for _sj_l in $_sj_ll; do
        if [ "$_sj_i" -gt 1 ]; then
          _sj_ki=$(_sj_trio_key "$_sj_wf" "$_sj_l" "$_sj_p")
          if [ -z "$_sj_ki" ]; then _sj_fail "leg $_sj_l lacks the install trio step '$_sj_p...' (every later member would run on a different runner than it did before the split)"
          elif [ "$_sj_ki" != "$_sj_k1" ]; then _sj_fail "leg $_sj_l's install trio step '$_sj_p...' differs from leg $_sj_join-1's (it must be a byte copy)"; fi
        fi
        _sj_i=$((_sj_i + 1))
      done
    done
  fi
  # docs (C30): the pinned member count, no duplicate, no foreign member, no empty leg
  if [ "$_sj_join" = conformance-docs ]; then
    _sj_all=""; _sj_tot=0
    for _sj_l in $_sj_ll; do
      _sj_mem=$(_sj_steps "$_sj_wf" "$_sj_l" | awk -F'\t' '!(index($1, "jq available") == 1 || $3 ~ /uses: actions\/checkout/)')
      _sj_cnt=$(printf '%s' "$_sj_mem" | grep -c . || :)
      [ "$_sj_cnt" -gt 0 ] || _sj_fail "empty leg: $_sj_l has no member step beyond the checkout and jq prologue"
      _sj_tot=$((_sj_tot + _sj_cnt))
      _sj_all=$(printf '%s\n%s' "$_sj_all" "$_sj_mem")
    done
    [ "$_sj_tot" -eq "$_sj_pin" ] || _sj_fail "the docs legs hold $_sj_tot member steps, the pin is $_sj_pin (a docs step was added or removed: move _SJ_DOCS_PIN by a deliberate control-plane edit, or restore the step)"
    _sj_dup=$(printf '%s\n' "$_sj_all" | grep . | cut -f3 | sort | uniq -d | head -n 1)
    [ -z "$_sj_dup" ] || _sj_fail "duplicate member step in the docs legs: $(printf '%s' "$_sj_dup" | cut -c1-120)"
    _sj_jobs=$(sed 's/#.*//' "$_sj_wf" | awk '/^jobs:[ \t]*$/ { inj = 1; next } /^[^ \t]/ { inj = 0 } inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { j = $1; sub(/:$/, "", j); print j }')
    _sj_kf=$(mktemp)
    for _sj_o in $_sj_jobs; do
      case " $(printf '%s' "$_sj_ll" | tr '\n' ' ') $_sj_join " in *" $_sj_o "*) continue ;; esac
      # SWAS-1421 (erratum E2, Architect ruling): the records-only lane's job `records-checks` holds byte-twins of two docs-leg members by design (it runs the same two checks when the legs skip). It is exempt here, and ONLY while its
      # shape lock holds (needs changes, if: records_only == 'true', exactly the checkout and the two run steps): a third step, a changed if: or a changed step makes the lock red and the exemption lapses. No other job is exempt.
      if [ "$_sj_o" = records-checks ] && _recordschecks_jobs_shape "$_sj_wf" >/dev/null 2>&1; then continue; fi
      _sj_steps "$_sj_wf" "$_sj_o" | cut -f3 | grep . > "$_sj_kf" || :
      [ -s "$_sj_kf" ] || continue
      _sj_hit=$(printf '%s\n' "$_sj_all" | grep . | cut -f3 | grep -x -F -f "$_sj_kf" | head -n 1 || :)
      [ -z "$_sj_hit" ] || _sj_fail "foreign member: a docs leg step is byte-equal to a step of job $_sj_o: $(printf '%s' "$_sj_hit" | cut -c1-120)"
    done
    rm -f "$_sj_kf"
  fi
  return "$_sj_bad"
}
shard_join_run() {  # <join> <results> [<workflow> [<docs-pin>]] -> the join's first step (CI passes only the first two; the rest is for the selftest's fixtures)
  _sr_wf=${3:-$(dirname "$0")/../.github/workflows/ci.yml}
  check_line_breaks "$_sr_wf" || return 1  # SWAS-447: a hidden line break blinds the LF-split allow-list below; never inside check_shard_join_shape (own_tree_run calls that too)
  check_yaml_forms "$_sr_wf" kit || return 1  # SWAS-554: a form the line-based allow-list cannot read; this call runs on an independent runner, outside the job the --own-tree run sits in
  check_shard_join_shape "$_sr_wf" "$1" "${4:-}" || return 1
  _sr_ls=$(_sj_legs "$_sr_wf" "$1" | tr '\n' ' ')
  _sj_results "$_sr_ls" "$2" || return 1
  # IN-RUN NEGATIVE: a leg-result predicate that always passes would green every broken run. Re-run it on a synthesised result list with the
  # second leg `skipped` and require a RED.
  _sr_neg=""; _sr_i=1
  for _sr_l in $_sr_ls; do
    if [ "$_sr_i" -eq 2 ]; then _sr_neg="$_sr_neg skipped"; else _sr_neg="$_sr_neg success"; fi
    _sr_i=$((_sr_i + 1))
  done
  _sr_neg=${_sr_neg# }
  if _sj_results "$_sr_ls" "$_sr_neg" >/dev/null; then
    echo "FAIL: shard-join — the in-run negative accepted a synthesised skipped leg ($_sr_neg): the leg-result predicate is vacuous"; return 1
  fi
  echo "in-run negative: '$_sr_neg' reds, as required"
  echo "OK: shard-join $1 — $(printf '%s\n' $_sr_ls | grep -c .) legs, the structure holds, every leg reported success"
  return 0
}

# ── SESSION-SURFACE T3/F1+F4 — two structural ordering/argument legs ──────────────────────────
# Neither is wired into the main gate-id enforcement path above (this file's normal invocation
# grades an EMITTED adopter pipeline, never the kit's own .github/workflows/ci.yml — see
# verify.sh's `check control ci-gates` lines). Both are exercised ONLY through --selftest, where
# they are run once against synthetic fixtures (the load-bearing negatives) and once against the
# kit's own live ci.yml (the regression backstop: RED here would mean the fix in ci.yml regressed).
# No new registered check name: same `ci-gates-selftest` entry in verify.sh covers both.

extract_job_block() {  # <workflow-file> <job-name> -> the job's line + every line until the next
  # top-level (2-space-indented) job key, on stdout. Best-effort/line-anchored, matching this
  # file's existing style (Leg A's gate-id match, K9's dispatch-shape scan) — not a YAML parser.
  awk -v _job="  ${2}:" '
    $0 == _job { infound=1; print; next }
    infound && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit }
    infound { print }
  ' "$1"
}

check_cred_before_prtree() {  # <workflow-file> <job> -> 0 ok, 1 no effective drop before PR-tree code
  # SWAS-250. A job that runs PR-controlled code (`conformance/` or `scripts/`, comments stripped;
  # F1-2: BOTH count) must have no checkout credential reachable by then. Two shapes pass:
  #   (a) every checkout before the first PR-tree line carries `persist-credentials: false`;
  #   (b) the CRED-DROP block (BEGIN, VERIFY, VERIFY-END, END markers in order) sits wholly before
  #       that line, and its verify is a `--show-origin ... --get-regexp` read with NO `--local`
  #       (a `--local` read cannot see the includeIf file checkout v7 writes).
  # The bare `--local --unset-all` string no longer counts: it removes nothing checkout v7 wrote.
  # No PR-tree invocation at all -> vacuous pass.
  _ccp_block=$(extract_job_block "$1" "$2")
  if [ -z "$_ccp_block" ]; then echo "FAIL: $2 job not found in $1" >&2; return 1; fi
  _ccp_code=$(printf '%s\n' "$_ccp_block" | sed 's/#.*//')
  _ccp_pr=$(printf '%s\n' "$_ccp_code" | grep -nE 'conformance/|scripts/' | head -1 | cut -d: -f1)
  [ -n "$_ccp_pr" ] || return 0
  _ccp_co=$(printf '%s\n' "$_ccp_code" | head -n "$((_ccp_pr - 1))" | grep -c 'uses: actions/checkout')
  _ccp_pf=$(printf '%s\n' "$_ccp_code" | head -n "$((_ccp_pr - 1))" | grep -c 'persist-credentials: false')
  if [ "$_ccp_co" -gt 0 ] && [ "$_ccp_co" -eq "$_ccp_pf" ]; then return 0; fi
  _ccp_m() { printf '%s\n' "$_ccp_block" | grep -n "$1" | head -1 | cut -d: -f1; }
  _ccp_b=$(_ccp_m '# CRED-DROP-BEGIN'); _ccp_v=$(_ccp_m '# CRED-DROP-VERIFY$')
  _ccp_ve=$(_ccp_m '# CRED-DROP-VERIFY-END'); _ccp_e=$(_ccp_m '# CRED-DROP-END')
  if [ -z "$_ccp_b" ] || [ -z "$_ccp_v" ] || [ -z "$_ccp_ve" ] || [ -z "$_ccp_e" ] \
     || ! [ "$_ccp_b" -lt "$_ccp_v" ] || ! [ "$_ccp_v" -lt "$_ccp_ve" ] || ! [ "$_ccp_ve" -lt "$_ccp_e" ] \
     || [ "$(printf '%s\n' "$_ccp_block" | sed -n "${_ccp_v},${_ccp_ve}p" | sed 's/#.*//' | grep -c 'git config --show-origin .*--get-regexp')" -lt 1 ]; then
    echo "FAIL: $2 job has no complete CRED-DROP block (markers in order, with an includes-following verify read) and not every checkout is persist-credentials: false" >&2
    return 1
  fi
  if [ "$_ccp_e" -ge "$_ccp_pr" ]; then
    echo "FAIL: $2 job's CRED-DROP block (ends at block line $_ccp_e) does not precede its first PR-tree (conformance/ or scripts/) invocation (block line $_ccp_pr)" >&2
    return 1
  fi
  return 0
}

check_loop_state_credential_order() { check_cred_before_prtree "$1" loop-state; }  # SWAS-250: old name kept

cred_block() {  # <file> <job> [verify] -> the job's CRED-DROP block (or only its verify part), de-indented
  extract_job_block "$1" "$2" | awk -v v="${3:-}" '
    !v && /# CRED-DROP-END/ { print; exit }
    v && /# CRED-DROP-VERIFY-END/ { exit }
    v && /# CRED-DROP-VERIFY$/ { on=1 }
    !v && /# CRED-DROP-BEGIN/ { on=1 }
    on { print }' | sed 's/^          //'
}

cred_scenario() {  # <dir> <layout v7|v4|own|clean> <where rt|out> <script> -> _cs_pre _cs_rc _cs_out _cs_reach _cs_gone _cs_own
  # A throwaway repo shaped like what actions/checkout leaves, then <script> under `bash -e` (how the
  # runner runs a step with no `shell:`). HOME and the system config are pinned so the host cannot leak in.
  _cs_d=$1; mkdir -p "$_cs_d/rt" "$_cs_d/out" "$_cs_d/home"; _cs_d=$(cd "$_cs_d" && pwd -P); _cs_r="$_cs_d/repo"
  _cs_g() { env HOME="$_cs_d/home" XDG_CONFIG_HOME="$_cs_d/home" GIT_CONFIG_NOSYSTEM=1 git "$@"; }
  _cs_g init -q "$_cs_r"
  _cs_c="$_cs_d/$3/git-credentials-0b1e2c3d-aaaa-bbbb-cccc-0123456789ab.config"
  case "$2" in
    v7) printf '[http "https://github.com/"]\n\textraheader = AUTHORIZATION: basic SIMTOKEN250\n' > "$_cs_c"
        _cs_g -C "$_cs_r" config "includeIf.gitdir:$_cs_r/.git.path" "$_cs_c"
        _cs_g -C "$_cs_r" config "includeIf.gitdir:$_cs_r/.git/worktrees/*.path" "$_cs_c"
        _cs_g -C "$_cs_r" config "includeIf.gitdir:/github/workspace/.git.path" "/github/runner_temp/$(basename "$_cs_c")" ;;
    v4) _cs_g -C "$_cs_r" config 'http.https://github.com/.extraheader' 'AUTHORIZATION: basic SIMTOKEN250' ;;
    own) printf '[user]\n\tname = x\n' > "$_cs_d/own.config"; _cs_g -C "$_cs_r" config "includeIf.gitdir:$_cs_r/.git.path" "$_cs_d/own.config" ;;
    xinc) printf '[http "https://github.com/"]\n\textraheader = AUTHORIZATION: basic SIMTOKEN250\n' > "$_cs_d/other.config"  # a header in an include the name-scan cannot see
        _cs_g -C "$_cs_r" config "includeIf.gitdir:$_cs_r/.git.path" "$_cs_d/other.config" ;;
  esac
  _cs_probe() { (cd "$_cs_r" && _cs_g config --get-all 'http.https://github.com/.extraheader' >/dev/null 2>&1 && echo REACHABLE || echo none); }
  _cs_pre=$(_cs_probe)
  if _cs_out=$(cd "$_cs_r" && env HOME="$_cs_d/home" XDG_CONFIG_HOME="$_cs_d/home" GIT_CONFIG_NOSYSTEM=1 RUNNER_TEMP="$_cs_d/rt" bash -e "$4" 2>&1); then _cs_rc=0; else _cs_rc=$?; fi
  _cs_reach=$(_cs_probe)
  if [ -f "$_cs_c" ]; then _cs_gone=present; else _cs_gone=gone; fi
  if [ -f "$_cs_d/own.config" ] && _cs_g -C "$_cs_r" config --local --get-all "includeIf.gitdir:$_cs_r/.git.path" | grep -q own.config; then _cs_own=kept; else _cs_own=lost; fi
}

check_backlog_presence_base_board() {  # <workflow-file> -> 0 ok, 1 --base-board missing entirely
  # F4: the `backlog-presence` job's gate invocation must be ABLE to pass --base-board (extracted
  # from origin/main:BACKLOG.md), or the branch form's change-set-new Done arm fail-safes to
  # no-bind on every CI run, forcing a second push. At least one invocation line in the block
  # naming both backlog-presence.sh and --base-board is required (a conditional fallback line for
  # an unreadable base board, mirroring hooks/pre-push's own fail-safe, is legitimate and does not
  # need to repeat the flag).
  _cbp_block=$(extract_job_block "$1" backlog-presence)
  if [ -z "$_cbp_block" ]; then
    echo "FAIL: backlog-presence job not found in $1" >&2
    return 1
  fi
  if ! printf '%s\n' "$_cbp_block" | grep -q 'backlog-presence\.sh.*--base-board'; then
    echo "FAIL: backlog-presence job's gate invocation never carries --base-board" >&2
    return 1
  fi
  return 0
}

# TRUNK-REF-TAG-SHADOW slice 1 (SWAS-247) — the trunk-tag tripwire step, in EVERY job that reads the
# trunk after a tag-bearing checkout (each job's own checkout fetches the tags when THAT job runs, so a
# decoy tag + a single-job rerun would otherwise derive narrow). One declared list per workflow; the TT4z
# scan below ties each list to the YAML, so a new tag-bearing job cannot arrive without the step.
TT_CI_JOBS="ceremony-binding loop-state review-lane backlog-presence threat-obligation uat-obligation a11y-obligation"
TT_CI_EXCLUDED="conformance-core secret-scan conformance-docs-1 conformance-docs-2 h2-face records-checks"  # SWAS-1421: records-checks is a depth-0 job (whitespace-clean reads the history) that reads no ref by short name; fetch-depth: 0 only; each reads full refs / shas, not a short name. SWAS-409: the docs job is now two legs (both depth 0, the same reason the job had) and a join that checks out at the default depth (it reads ci.yml only), so the join leaves the list. Security seat: this edit WIDENS the tripwire's exclusion by one name and narrows it by none that still holds tags. SWAS-864: h2-face (fetch-depth: 0, no fetch, HERMETIC_BASE a full ref) joins as a fifth depth-0 job that reads full refs only.
TT_AG_JOBS="ceremony-binding review-lane loop-state"
TT_AG_EXCLUDED=""
TT_TR_EXCLUDED="trunk-judge"  # fetch-depth: 0 only. SWAS-1084 PR 4: trunk-judge (fetch-depth: 0 for the BEFORE..AFTER range, no fetch) reads 40-hex shas only, never a short name; owner ruling pending. Only the depth-0 trigger is excused: fetch-tags or a tag-bearing git fetch in it still reds (TT7-x1, TT7-x2).
# Revision 3: the remote read (TRUNK_TAG_REMOTE: "1") lives ONLY in the job that already held the checkout
# credential for its notes fetch; every other job judges its own local tags and needs no credential.
TT_REMOTE_JOB="ceremony-binding"
# SWAS-1423: the three obligation jobs move to the RunsOn runner, so R2 drops their checkout credential (persisted -> false: a job loses a token, never gains one).
# Revision 3 (TT6): every listed checkout keeps the persist-credentials value it has on main, so no job
# gains a token. "<workflow> <job> <values in checkout order: persisted|false>" (persisted = the default).
TT_PC_TABLE="ci backlog-presence persisted,false
ci threat-obligation false
ci uat-obligation false
ci a11y-obligation false
ci ceremony-binding persisted
ci review-lane persisted
ci loop-state persisted,false
ag ceremony-binding persisted
ag review-lane persisted
ag loop-state false,false
tt trunk-trace persisted"

# ══ SWAS-280 — THE RUNNER-SWITCH LOCK (RS, R1-R7). KIT TREES ONLY (called from the kit block of own_tree_run; the twin-marker test). ══
# The repository variable KIT_CI_RUNNER (a human act) points every MOVED job of every workflow at RunsOn runners on any event except a fork pull request; unset, every
# job keeps ubuntu-24.04. Design: docs/architecture/2026-10-28-runner-switch-280-design.md (§2.1 the one expression, §6 the rules), docs/architecture/2026-11-13-runner-switch-schedule-882-design.md,
# and SWAS-1423 (docs/architecture/2026-12-13-runson-default-1423-design.md): a job is MOVED unless it is a named exception on KIT_RUNNER_EXCEPTIONS.
#   R1  a moved job's job-level runs-on is exactly KIT_RUNNER_EXPR with its @JOB@ slot filled by that job's own id (KIT_FIXTURE_EXPR in KIT_FIXTURE_WORKFLOW); a GitHub-hosted label is allowed only on a named exception
#   R2  every actions/checkout step of a moved job carries persist-credentials: false
#   R3  an exception's runs-on is the literal KIT_HOSTED_RUNNER, or its file's own form (the KIT_TRACKER_RUNNER form outside ci.yml; KIT_MACOS_RUNNER in KIT_MACOS_WORKFLOW)
#   R4  every exception names a job of its workflow, with a reason code: E1 (a secret or a write scope), E2 (the persisted token for a remote git call or an API read),
#       E3 (pull_request_target or a fork PR), MAC (the dispatch-only macOS job, KIT_MACOS_WORKFLOW only)
#   R5  no workflow but ci.yml (dot-named ones included) names KIT_CI_RUNNER (any case) or a RunsOn label fragment on a code line outside an exact runs-on value
#       of KIT_RUNNER_EXPR (or, once, KIT_FIXTURE_EXPR in KIT_FIXTURE_WORKFLOW), and every runs-on value at any indent is on the allow-list             (check_runner_switch_tree)
#   R6  .github/runs-on.yml does not exist: the RunsOn App can write that one file and the kit uses none (check_runner_switch_tree)
#   R8  no two moved jobs of one workflow share a runner label form (the format(...) literal): a shared form puts two jobs of one run on one RunsOn machine (SWAS-1423 errata E1)
#   R7  a moved job names no secret and no job token (secrets.X, secrets[X], toJSON(secrets), secrets: inherit, github.token, any case; a comment counts:
#       the lock reads the raw line), declares no permission beyond contents: read, and a workflow that holds a moved job has workflow-level permissions
#       of exactly contents: read and no token in an env:. Structure: every jobs: line at indent 2 is a bare job header, no anchor, alias or merge key,
#       one runs-on per job, and persist-credentials: false counts only under the checkout step's own with:.
#       R7 is TEXTUAL (SWAS-1423 security S1-1): it refuses a NAMED token. The implicit read-only GITHUB_TOKEN (contents: read) still reaches the runner: checkout
#       uses it for its fetch, and pinned actions whose token input defaults to it receive it. A moved job therefore holds a read-only token, never a write one or a secret.
# SWAS-1050 E4: the moved set holds no secret, no token beyond contents: read and no persisted credential (R2, R7), so a dispatched run on the RunsOn runner adds no trust; E2 layer 1 reds a non-main dispatch at the gate. The lock rests on that enforced property, not on an ordering: the runs-on: expression names the event only, never the ref.
# WHAT IT PROVES: the workflow TEXT. It cannot read the variable's value, and it cannot prove what GitHub resolves (the build PR's run, with the variable
# unset, and the first run with it set, do). Comments are stripped before a structural read (the file's idiom), so a `#` inside a quoted value hides the rest.
# SWAS-1423: the event guard is "not a fork pull request", read from the PAYLOAD, not from a list of event names: any event that carries a pull request (pull_request,
# pull_request_target, pull_request_review, pull_request_review_comment) from another repository, or from a deleted one, stays hosted; every other event, push to main included (owner, Q1), may move.
# SWAS-1423 errata E1: the label carries the job's OWN id in the @JOB@ slot (a literal, filled per job; github.job is empty when runs-on is read). Without it every non-matrix job of one
# run shares runs-on=<run_id>-0, so RunsOn handed two jobs one machine (run 49191641356: three docker jobs on one host port). R1 compares each moved job against the template filled
# with that job's id (_rs_expr_for), and R8 reds two moved jobs of one file that share a label form.
KIT_RUNNER_EXPR="\${{ (!github.event.pull_request || github.event.pull_request.head.repo.full_name == github.repository) && vars.KIT_CI_RUNNER && format('runs-on={0}-{1}-@JOB@/{2}', github.run_id, strategy.job-index, vars.KIT_CI_RUNNER) || 'ubuntu-24.04' }}"
_rs_expr_for() {  # <job id> -> KIT_RUNNER_EXPR with the @JOB@ slot filled by that id
  printf '%s' "${KIT_RUNNER_EXPR%%@JOB@*}$1${KIT_RUNNER_EXPR#*@JOB@}"
}
# SWAS-1423: the named exceptions, "<workflow file stem>/<job>:<reason>" (R3, R4). Every other job of every workflow is MOVED (R1, R2, R7). A new job is moved by default; keeping one
# on GitHub needs an entry here with its reason. E2 covers both the remote git call and the read-only token for an API read (design Q2: lifting R7 for a token-reading job is its own question).
KIT_RUNNER_EXCEPTIONS="ci/gate:E2 ci/changes:E2 ci/conformance-core:E2 ci/conformance-docs-2:E2 ci/ci-time-report:E2 ci/nightly-report:E1 ci/backlog-presence:E2 ci/ceremony-binding:E2 ci/review-lane:E2 ci/loop-state:E2 drift-watch/release-integrity:E2 drift-watch/publication-integrity:E2 branch-protection-live/branch-protection-live:E1 adopter-tracker-gates/tracker-board-gates:E3 adopter-tracker-gates/tracker-board-drift:E3 tracker-live/live-jira-roundtrip:E1 ratification/control-plane-ratification:E2 boundary-redteam-macos/boundary-redteam-macos:MAC"
# SWAS-552: the on-demand macOS reading of the boundary cells lives in its own workflow file (not ci.yml), whose one job runs on the LITERAL KIT_MACOS_RUNNER and nothing else (never
# the expression, never another label): a variable flip must not move it to a Linux box. R5 allows that one literal for that one file (KIT_MACOS_WORKFLOW) and for no other file.
KIT_MACOS_RUNNER=macos-15
# SWAS-543: the graded cells that only the macOS leg reads (no Linux list names them). check_boundary_macos_leg drops them from the full arm's side of the parity compare, keeps them in the subset rule's set, and refuses a full arm that lacks one.
KIT_MACOS_ONLY_CELLS="C42k C42m C42z"
KIT_MACOS_WORKFLOW=boundary-redteam-macos.yml
# SWAS-725: the dispatch-only pre-release adopter fixture has its OWN runner expression (it picks the RunsOn runner on workflow_dispatch, because the hosted runner was once shut down at about 50 minutes). R5 allows
# that exact text, as a runs-on value and past the variable-name scan, for that one file (KIT_FIXTURE_WORKFLOW) and for no other file; any edit to the expression, or the expression in another file, reds.
KIT_FIXTURE_WORKFLOW=adopter-fixture.yml
KIT_FIXTURE_EXPR="\${{ github.event_name == 'workflow_dispatch' && vars.KIT_CI_RUNNER && format('runs-on={0}-{1}/{2}', github.run_id, github.run_attempt, vars.KIT_CI_RUNNER) || 'ubuntu-24.04' }}"

_rs_facts() {  # <ci.yml> -> one fact per line: JB <job> · RO/RD <job> [runs-on value] · CO <job> <false|persisted> per checkout step · TK <job> <raw line> · PM <job> <scope> · BH/AL <line> <text> · WP/WT <text>
  # Comments are cut at a `#` that starts the line or follows white space (a `#` glued to a value stays part of it). TK and WT read the RAW line, case-folded.
  # SWAS-554: on a kit tree check_yaml_forms runs first (own_tree_run) and refuses quoted or spaced keys, flow mappings and sequences, anchors and aliases (the C-1, C-2, C-3, C-6 spellings), so this reader needs no second key normaliser.
  awk '
    function flush() { if (stepco) print "CO " job " " (steppc ? "false" : "persisted"); stepco = 0; steppc = 0; inwith = 0 }
    function endjob() { flush(); if (job != "" && !nro) print "RO " job " "; nro = 0; inperm = 0 }
    function tok1(s) {  # the named forms: secrets.X, secrets[X], toJSON(secrets), secrets: inherit, github.token, github[token]
      return (s ~ /(^|[^a-z0-9_])secrets(\.|\[|\))/ || s ~ /(^|[^a-z0-9_])secrets:[ \t]*inherit/ || s ~ /(^|[^a-z0-9_])github(\.token|\[[\047\042]token[\047\042]\])/)
    }
    function tok(s,   t, sp, p, q) {  # SWAS-554 S1: the named forms on the raw line, then inside each ${{ }} span (spaces next to brackets and parentheses removed) a bare secrets, or a github not followed by a dot and a context name (toJSON(github), github[...], bare github)
      s = tolower(s)
      if (tok1(s)) return 1
      p = index(s, "${{")  # SWAS-554 F1 (fail closed): a quoted }} inside an expression ends no span here; the rules run from the first ${{ to the end of the comment-cut line
      if (p == 0) return 0
      sp = substr(s, p + 3)  # no comment cut: a # inside a quoted string of the expression, or a second expression after a comment, must not hide a token
      gsub(/[ \t]+\]/, "]", sp); gsub(/\[[ \t]+/, "[", sp); gsub(/[ \t]+\)/, ")", sp); gsub(/\([ \t]+/, "(", sp)
      return (tok1(sp) || sp ~ /(^|[^a-z0-9_.-])secrets([^a-z0-9_-]|$)/ || sp ~ /(^|[^a-z0-9_.-])github([^a-z0-9_.-]|$)/ || sp ~ /(^|[^a-z0-9_.-])github\[/)
    }
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    { l = $0; sub(/(^|[ \t])#.*/, "", l) }
    l ~ /^ *(- )?<<[ \t]*:/ || l ~ /:[ \t]+[&*][A-Za-z0-9_-]+/ || l ~ /^ *- [&*][A-Za-z0-9_-]+/ { print "AL " NR " " $0 }
    l ~ /^jobs:[ \t]*$/ { injobs = 1; top = ""; next }
    injobs && l ~ /^[^ \t]/ { endjob(); job = ""; injobs = 0 }
    !injobs {
      if (l ~ /^[^ \t]/) {
        top = l; sub(/:.*$/, "", top); v = l; sub(/^[^:]*:[ \t]*/, "", v); v = trim(v)
        if (top == "permissions") { wpseen = 1; if (v != "" && v != "{ contents: read }" && v != "{contents: read}") print "WP " v }
        if (top == "env" && tok($0)) print "WT " $0
      } else if (l !~ /^[ \t]*$/) {
        if (top == "permissions" && trim(l) != "contents: read") print "WP " trim(l)
        if (top == "env" && tok($0)) print "WT " $0
      }
      next
    }
    l ~ /^  [A-Za-z0-9_-]+:[ \t]*$/ { endjob(); job = l; sub(/^ +/, "", job); sub(/:[ \t]*$/, "", job); print "JB " job; next }
    l ~ /^ [^ \t]/ || l ~ /^  [^ \t]/ { print "BH " NR " " $0; next }
    job == "" { next }
    tok($0) { print "TK " job " " $0 }
    l ~ /^    runs-on:/ { if (nro++) { print "RD " job; next } v = l; sub(/^    runs-on:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); print "RO " job " " v; next }
    l ~ /^    permissions:/ {
      v = l; sub(/^    permissions:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); inperm = 1
      if (v != "") { if (v != "{ contents: read }" && v != "{contents: read}") print "PM " job " " v; inperm = 0 }
      next }
    inperm && l ~ /^[ \t]*$/ { next }
    inperm && l ~ /^     / { v = l; sub(/^ +/, "", v); sub(/[ \t]+$/, "", v); if (v != "contents: read") print "PM " job " " v; next }
    { inperm = 0 }
    l ~ /^      - / { flush() }
    l ~ /^        [^ \t]/ { inwith = (l ~ /^        with:[ \t]*$/) }
    tolower(l) ~ /^ +(- )?uses:[ \t]*[\047\042]?actions\/checkout@/ { stepco = 1 }  # SWAS-554 S2: owner and repository resolve without regard to case
    inwith && l ~ /^          persist-credentials:[ \t]*false[ \t]*$/ { steppc = 1 }
    END { endjob(); if (!wpseen) print "WP (absent)" }' "$1"
}

_rs_exc_jobs() {  # <workflow stem> -> the exception job names for that workflow, space-joined (R4: an entry with no known reason code, or MAC outside the macOS workflow, is printed as a BADCODE fact instead)
  for _rex_e in $KIT_RUNNER_EXCEPTIONS; do
    _rex_w=${_rex_e%%/*}; _rex_r=${_rex_e#*/}; _rex_j=${_rex_r%%:*}; _rex_c=${_rex_r#*:}
    [ "$_rex_w" = "$1" ] || continue
    case "$_rex_c" in
      E1|E2|E3) printf ' %s' "$_rex_j" ;;
      MAC) if [ "$1.yml" = "$KIT_MACOS_WORKFLOW" ]; then printf ' %s' "$_rex_j"; else printf ' BADCODE:%s' "$_rex_j"; fi ;;
      *) printf ' BADCODE:%s' "$_rex_j" ;;
    esac
  done
  printf ' '
}

check_runner_switch() {  # <workflow.yml> [<stem>] -> 0 ok; 1 any of R1-R4 or R7 broken (every break is named on stderr). <stem> (default: the file's base name) selects its exceptions.
  _crs_stem=${2:-${1##*/}}; _crs_stem=${_crs_stem%.yml}; _crs_stem=${_crs_stem%.yaml}
  _crs_trk=""; [ "$_crs_stem" = ci ] || _crs_trk="\${{ vars.KIT_TRACKER_RUNNER || '$KIT_HOSTED_RUNNER' }}"
  _crs_mac=""; [ "$_crs_stem.yml" != "$KIT_MACOS_WORKFLOW" ] || _crs_mac=$KIT_MACOS_RUNNER
  _rs_facts "$1" | RS_FILE="$1" RS_EXPR="$KIT_RUNNER_EXPR" RS_ALT="${RS_ALT_EXPR:-}" RS_HOSTED="$KIT_HOSTED_RUNNER" RS_TRK="$_crs_trk" RS_MAC="$_crs_mac" RS_EXC="$(_rs_exc_jobs "$_crs_stem")" awk '
    BEGIN { sq = "\047"; file = ENVIRON["RS_FILE"]; expr = ENVIRON["RS_EXPR"]; alt = ENVIRON["RS_ALT"]; hosted = ENVIRON["RS_HOSTED"]; exc = ENVIRON["RS_EXC"] }
    function fail(m) { printf "FAIL: %s %s\n", file, m > "/dev/stderr"; bad = 1 }
    function listed(s, n) { return index(s, " " n " ") > 0 }
    function moved(j) { return !listed(exc, j) }
    function exprfor(j,   i) { i = index(expr, "@JOB@"); return substr(expr, 1, i - 1) j substr(expr, i + 5) }  # R1: the template filled with the job id (as _rs_expr_for)
    function form(v,   i, r) { i = index(v, "format(" sq); if (i == 0) return ""; r = substr(v, i + 8); i = index(r, sq); return (i ? substr(r, 1, i - 1) : r) }  # R8: the label form literal
    function why(v, j,   w) {
      if (v == hosted) return "a GitHub-hosted label on a job that is not a named exception on KIT_RUNNER_EXCEPTIONS"
      if (index(v, "${{") == 0) return "a hand-written label"
      if (index(v, "-" j "/{2}" sq) == 0) w = w " own job id in the label (SWAS-1423 E1)"
      if (index(v, "(!github.event.pull_request || ") == 0) w = w " event guard"
      if (index(v, "github.event.pull_request.head.repo.full_name == github.repository") == 0) w = w " fork clause"
      if (index(v, "&& vars.KIT_CI_RUNNER &&") == 0) w = w " variable guard"
      if (index(v, "|| " sq hosted sq " }}") == 0) w = w " " hosted " fallback"
      return (w == "" ? "an edited expression" : "missing:" w)
    }
    $1 == "BH" { fail("jobs: line " $2 " is not a bare job header (a quoted key, a flow mapping or an anchor hides a job from the line-based locks) (R4): " substr($0, length($2) + 5)); next }
    $1 == "AL" { fail("line " $2 " uses a YAML anchor, alias or merge key, which the line-based locks cannot expand (R4): " substr($0, length($2) + 5)); next }
    $1 == "WP" { wp[++nwp] = "workflow-level permissions are not exactly contents: read, and every moved job inherits them (R7): " substr($0, 4); next }
    $1 == "WT" { wp[++nwp] = "a workflow-level env names a secret or the job token, and every moved job inherits it (R7): " substr($0, 4); next }
    $1 == "RD" { fail("job " sq $2 sq " has more than one runs-on (R1)"); next }
    $1 == "JB" { order[++nj] = $2; jobs[$2] = 1; if (moved($2)) nmv++; next }
    $1 == "RO" { v = $0; sub(/^RO [^ ]+ ?/, "", v); ro[$2] = v; next }
    $1 == "CO" { if (moved($2)) { if ($3 != "false") fail("job " sq $2 sq " has an actions/checkout step without persist-credentials: false (R2)"); nco++ }; next }
    $1 == "TK" { if (moved($2)) { v = $0; sub(/^TK [^ ]+ /, "", v); fail("moved job " sq $2 sq " names a secret or the job token (R7): " v) }; next }
    $1 == "PM" { if (moved($2)) { v = $0; sub(/^PM [^ ]+ /, "", v); fail("moved job " sq $2 sq " declares a permission beyond contents: read (R7): " v) }; next }
    END {
      if (nj == 0) fail("no job found under jobs: (a lock that reads nothing must not pass)")
      if (nmv > 0) for (i = 1; i <= nwp; i++) fail(wp[i])
      for (i = 1; i <= nj; i++) {
        j = order[i]; v = ro[j]
        if (!moved(j)) {
          if (ENVIRON["RS_MAC"] != "") { if (v != ENVIRON["RS_MAC"]) fail("exception job " sq j sq " is in the macOS workflow, so it must run on the literal " ENVIRON["RS_MAC"] " and nothing else (R3): " v) }
          else if (v != hosted && (ENVIRON["RS_TRK"] == "" || v != ENVIRON["RS_TRK"]))
            fail("exception job " sq j sq " must run on the literal " hosted " or its file" sq "s own allowed form (R3): " v)
        } else {
          if (v != exprfor(j) && (alt == "" || v != alt)) fail("job " sq j sq " is moved, so its runs-on must be exactly KIT_RUNNER_EXPR with its own job id (R1): " why(v, j))
          f = form(v)
          if (f != "") { if (f in seenform) fail("moved jobs " sq seenform[f] sq " and " sq j sq " share one runner label form, so RunsOn can put both on one machine (R8): " f); else seenform[f] = j }
        }
      }
      ne = split(exc, names, " ")
      for (i = 1; i <= ne; i++) {
        if (names[i] ~ /^BADCODE:/) { fail("KIT_RUNNER_EXCEPTIONS entry " sq substr(names[i], 9) sq " has no valid reason code (E1, E2, E3; MAC in the macOS workflow only) (R4)"); continue }
        if (!(names[i] in jobs)) fail("KIT_RUNNER_EXCEPTIONS names " sq names[i] sq ", which is not a job of the workflow (R4)")
      }
      if (nmv > 0 && nco == 0) fail("no actions/checkout step found in any moved job (a lock that reads nothing must not pass)")
      exit bad
    }'
}

check_runner_switch_tree() {  # <root> -> 0 ok; 1 R1-R4/R7 on any workflow, R5 on the workflows other than ci.yml, or R6 broken
  _rst_rc=0
  for _rst_f in "$1/.github/runs-on.yml" "$1/.github/runs-on.yaml"; do
    if [ -e "$_rst_f" ]; then echo "FAIL: $_rst_f exists: the RunsOn App can write that one file and the kit uses none (R6)" >&2; _rst_rc=1; fi
  done
  # SWAS-1423: every workflow (dot-named ones too, as SWAS-447 walks them) is judged by R1-R4 and R7 (check_runner_switch). R5 adds, outside ci.yml: no variable name (any case) or RunsOn
  # fragment on a code line once each exact runs-on value of KIT_RUNNER_EXPR is cut out, and every runs-on value at any indent on the ALLOW-LIST (this closes `runs-on: [runs-on, ...]`).
  for _rst_f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml "$1"/.github/workflows/.*.yml "$1"/.github/workflows/.*.yaml; do
    [ -f "$_rst_f" ] || continue
    _rst_code=$(awk '{ sub(/(^|[ \t])#.*/, ""); print }' "$_rst_f")
    # SWAS-725: KIT_FIXTURE_WORKFLOW may carry the dispatch runner expression (KIT_FIXTURE_EXPR), and only when it occurs EXACTLY ONCE, as that file's runs-on value (a second copy anywhere, e.g. in an env: value, admits nothing).
    _rst_fx=""
    if [ "${_rst_f##*/}" = "$KIT_FIXTURE_WORKFLOW" ]; then
      _rst_fxn=$(printf '%s\n' "$_rst_code" | RS_FX="$KIT_FIXTURE_EXPR" awk 'BEGIN { x = ENVIRON["RS_FX"] } { l = $0; n = 0; while ((i = index(l, x)) > 0) { n++; l = substr(l, i + length(x)) } t += n; if (n > 0) { v = $0; sub(/^[ \t]*runs-on:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); if ($0 ~ /^[ \t]*runs-on:/ && v == x) ok++ } } END { print (t + 0) " " (ok + 0) }')
      [ "$_rst_fxn" != "1 1" ] || _rst_fx=$KIT_FIXTURE_EXPR
    fi
    RS_ALT_EXPR=$_rst_fx
    check_runner_switch "$_rst_f" || _rst_rc=1
    RS_ALT_EXPR=""
    [ "${_rst_f##*/}" != ci.yml ] || continue
    # The admitted texts (each runs-on value that is exactly KIT_RUNNER_EXPR, and the fixture form once) are cut out of the scan copy, so any OTHER variable name or RunsOn fragment still reds.
    # SWAS-1423 E1: "exactly KIT_RUNNER_EXPR" here means the template with a job id ([A-Za-z0-9_-]+) in its @JOB@ slot; R1 above already pinned the id to the job's own.
    _rst_adm='function adm(v,   i, pre, post, m) { i = index(x, "@JOB@"); pre = substr(x, 1, i - 1); post = substr(x, i + 5)
        if (length(v) <= length(pre) + length(post) || substr(v, 1, length(pre)) != pre || substr(v, length(v) - length(post) + 1) != post) return 0
        m = substr(v, length(pre) + 1, length(v) - length(pre) - length(post)); return (m ~ /^[A-Za-z0-9_-]+$/) }'
    _rst_scan=$(printf '%s\n' "$_rst_code" | RS_X="$KIT_RUNNER_EXPR" RS_FX="$_rst_fx" awk "$_rst_adm"'
        BEGIN { x = ENVIRON["RS_X"]; fx = ENVIRON["RS_FX"] }
        /^[ \t]*runs-on:/ { v = $0; sub(/^[ \t]*runs-on:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); if (adm(v) || (fx != "" && v == fx)) { print "    runs-on: (admitted)"; next } }
        { print }')
    if printf '%s\n' "$_rst_scan" | grep -q -i -e 'KIT_CI_RUNNER' -e 'runs-on=' -e 'runner=' -e 'image=ubuntu'; then
      echo "FAIL: $_rst_f names KIT_CI_RUNNER or a RunsOn label fragment outside an exact runs-on value of KIT_RUNNER_EXPR (or, once, the fixture expression in $KIT_FIXTURE_WORKFLOW) (R5)" >&2; _rst_rc=1
    fi
    _rst_mac=""; [ "${_rst_f##*/}" != "$KIT_MACOS_WORKFLOW" ] || _rst_mac="$KIT_MACOS_RUNNER"  # SWAS-552: the one file that may carry the one macOS literal
    if ! printf '%s\n' "$_rst_code" | RS_X="$KIT_RUNNER_EXPR" RS_FX="$_rst_fx" awk -v hosted="$KIT_HOSTED_RUNNER" -v mac="$_rst_mac" "$_rst_adm"'
        BEGIN { x = ENVIRON["RS_X"]; fx = ENVIRON["RS_FX"]; ok2 = "${{ vars.KIT_TRACKER_RUNNER || \047" hosted "\047 }}" }
        /^[ \t]*runs-on:/ { v = $0; sub(/^[ \t]*runs-on:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); if (v != hosted && !adm(v) && v != ok2 && (mac == "" || v != mac) && (fx == "" || v != fx)) { print "runs-on value not on the allow-list: " v > "/dev/stderr"; bad = 1 } }
        END { exit bad }'; then
      echo "FAIL: $_rst_f has a runs-on value that is neither $KIT_HOSTED_RUNNER, KIT_RUNNER_EXPR nor the KIT_TRACKER_RUNNER form (nor, in $KIT_FIXTURE_WORKFLOW only, the exact fixture form KIT_FIXTURE_EXPR used once) (R5)" >&2; _rst_rc=1
    fi
  done
  # R4 (SWAS-1423 review R1-2): an exception for a workflow file that does not exist is a stale grant; it reds, so a renamed or deleted workflow cannot leave one behind.
  for _rst_e in $KIT_RUNNER_EXCEPTIONS; do
    _rst_s=${_rst_e%%/*}
    if [ ! -f "$1/.github/workflows/$_rst_s.yml" ] && [ ! -f "$1/.github/workflows/$_rst_s.yaml" ]; then
      echo "FAIL: KIT_RUNNER_EXCEPTIONS entry '$_rst_e' names the workflow $_rst_s, which is not a file under $1/.github/workflows (a stale grant) (R4)" >&2; _rst_rc=1
    fi
  done
  return "$_rst_rc"
}

tt_step_of() {  # <workflow-file> <job> -> the raw text of that job's step that lists this checkout's tags
  # (a comment-only mention above a step belongs to the PREVIOUS step's buffer and is stripped before
  # the match, so prose can never stand in for the step).
  extract_job_block "$1" "$2" | awk '
    function flush() { if (sbuf ~ /git for-each-ref/ && sbuf ~ /refs\/tags/) printf "%s", buf; buf = ""; sbuf = "" }
    /^      - / { flush() }
    { buf = buf $0 "\n"; l = $0; sub(/#.*/, "", l); sbuf = sbuf l "\n" }
    END { flush() }'
}

tt_body_of() {  # <workflow-file> <job> -> that step's run: body, indent removed (what the runner executes)
  tt_step_of "$1" "$2" | awk '
    /^        run: \|[[:space:]]*$/ { inb = 1; next }
    inb { if ($0 ~ /^          /) print substr($0, 11); else if ($0 ~ /^[[:space:]]*$/) print ""; else exit }'
}

check_trunk_tag_tripwire() {  # <workflow-file> <job> -> 0 ok; 1 step absent, misordered, conditional, or followed by a fetch that may bring tags
  _ctt_block=$(extract_job_block "$1" "$2")
  if [ -z "$_ctt_block" ]; then echo "FAIL: $2 job not found in $1" >&2; return 1; fi
  _ctt_strip=$(printf '%s\n' "$_ctt_block" | sed 's/#.*//')
  _ctt_ls=$(printf '%s\n' "$_ctt_strip" | grep -n 'git for-each-ref.*refs/tags' | head -1 | cut -d: -f1)
  if [ -z "$_ctt_ls" ]; then
    echo "FAIL: $2 job has no trunk-tag tripwire step (git for-each-ref over refs/tags)" >&2; return 1
  fi
  _ctt_step=$(tt_step_of "$1" "$2" | sed 's/#.*//')
  if ! printf '%s\n' "$_ctt_step" | grep -q 'TRUNK_TAG_REMOTE'; then
    echo "FAIL: $2 trunk-tag tripwire lacks the TRUNK_TAG_REMOTE mode switch" >&2; return 1
  fi
  _ctt_co=$(printf '%s\n' "$_ctt_strip" | grep -n 'uses: actions/checkout' | tail -1 | cut -d: -f1)
  if [ -z "$_ctt_co" ] || [ "$_ctt_co" -ge "$_ctt_ls" ]; then
    echo "FAIL: $2 trunk-tag tripwire (block line $_ctt_ls) does not come after the job's last checkout" >&2; return 1
  fi
  # the first of the credential drop and the first PR-tree (conformance/ or scripts/) invocation: the step must precede it
  # The drop is found by its marker line, searched in the UNSTRIPPED block (the strip deletes # comments, and the marker is one);
  # a job with no drop block (persist-credentials: false) keeps the first-PR-tree-line limit. Stripping keeps line numbers, so the two compare.
  _ctt_lim=$(printf '%s\n' "$_ctt_strip" | grep -n -e 'conformance/' -e 'scripts/' | head -1 | cut -d: -f1)
  _ctt_drop=$(printf '%s\n' "$_ctt_block" | grep -n '^[[:space:]]*# CRED-DROP-BEGIN' | head -1 | cut -d: -f1)
  if [ -n "$_ctt_drop" ] && { [ -z "$_ctt_lim" ] || [ "$_ctt_drop" -lt "$_ctt_lim" ]; }; then _ctt_lim=$_ctt_drop; fi
  if [ -n "$_ctt_lim" ] && [ "$_ctt_ls" -ge "$_ctt_lim" ]; then
    echo "FAIL: $2 trunk-tag tripwire (block line $_ctt_ls) does not precede the credential drop or the first PR-tree invocation (block line $_ctt_lim); a private repository could not be read, or PR code ran first" >&2; return 1
  fi
  if printf '%s\n' "$_ctt_step" | grep -Eq '^[[:space:]]*(- )?(if|continue-on-error):'; then
    echo "FAIL: $2 trunk-tag tripwire step carries an if: or continue-on-error: key" >&2; return 1
  fi
  # rule (e): the remote mode is set to exactly "1" in the one job that held the credential on main, and nowhere else.
  _ctt_envn=$(printf '%s\n' "$_ctt_strip" | grep -c '^[[:space:]]*TRUNK_TAG_REMOTE:' || true)
  _ctt_env=$(printf '%s\n' "$_ctt_step" | awk '/^        env:[ \t]*$/ { e = 1; next } /^        run:/ { e = 0 } e { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); print }')
  if [ "$2" = "$TT_REMOTE_JOB" ]; then
    if [ "$_ctt_env" != 'TRUNK_TAG_REMOTE: "1"' ] || [ "$_ctt_envn" != 1 ]; then
      echo "FAIL: $2 trunk-tag tripwire step must carry exactly env: TRUNK_TAG_REMOTE: \"1\" (the remote read), and the job nowhere else sets it (rule e)" >&2; return 1
    fi
  elif [ -n "$_ctt_env" ] || [ "$_ctt_envn" != 0 ] || printf '%s\n' "$_ctt_step" | grep -q '^        env:'; then
    echo "FAIL: $2 sets TRUNK_TAG_REMOTE or carries an env: key on the tripwire; only $TT_REMOTE_JOB reads the remote, so no other job may (rule e)" >&2; return 1
  fi
  _ctt_late=$(printf '%s\n' "$_ctt_strip" | awk -v n="$_ctt_ls" 'NR > n && /git fetch/ && (!/--no-tags/ || /--tags/) { print NR; exit }')
  if [ -n "$_ctt_late" ]; then
    echo "FAIL: $2 has a git fetch after the tripwire (block line $_ctt_late) that may bring tags in; every later fetch must carry --no-tags" >&2; return 1
  fi
  return 0
}

check_trunk_full_ref() {  # <workflow-file> -> 0 ok, 1 a trunk read a same-named tag could shadow
  # SWAS-246: git resolves a short name with tags AHEAD of heads, so a pushed tag `main` (as a fetch
  # source) or `origin/main` (as a local read) replaces the trunk the recordless-merge backstop and
  # the board gate read. Selftest-only (no registered check name). Comments stripped first; line-based.
  # (a) every operand of a `git fetch <remote> ...` starts with refs/ or +refs/.
  # (b) a git show/diff/merge-base/log/rev-parse/rev-list line, or a --from line, never names
  #     `origin/` unless it is preceded by `remotes/`.
  # (c) the loop-state block's show-ref --verify guard comes BEFORE its `promotion-verify.sh trace`.
  _tf_out=$(sed 's/#.*//' "$1" | awk -v f="$1" '
    function bad(why) { print "FAIL: trunk-full-ref - " f ":" NR ": " why " [" $0 "]" }
    function shadow(tok,   s, p) {
      s = tok
      while ((p = index(s, "origin/")) > 0) {
        if (substr(s, 1, p - 1) !~ /remotes\/$/) return 1
        s = substr(s, p + 7)
      }
      return 0
    }
    {
      line = $0; gsub(/[;|&()<>`]/, " ; ", line); gsub(/[\047"]/, "", line)
      n = split(line, t, /[ \t]+/)
      for (i = 1; i <= n; i++) {
        if (t[i] == "--from" || t[i] ~ /^--from=/) {
          for (k = 1; k <= n; k++) if (shadow(t[k])) { bad("--from reads a short name; use refs/remotes/origin/<branch>"); break }
        }
        if (t[i] != "git") continue
        j = i + 1
        while (j <= n && t[j] != ";") {
          if (t[j] == "-c") j += 2
          else if (substr(t[j], 1, 1) == "-") j++
          else break
        }
        sub_c = t[j]
        if (sub_c == "fetch") {
          for (k = j + 1; k <= n && substr(t[k], 1, 1) == "-"; k++) ;
          for (k = k + 1; k <= n && t[k] != ";"; k++)
            if (t[k] != "" && t[k] !~ /^[0-9]+$/ && t[k] !~ /^\+?refs\//) { bad("fetch operand " t[k] " is a short name; fetch +refs/heads/<branch>:refs/remotes/origin/<branch>"); break }
        } else if (index(" show diff merge-base log rev-parse rev-list ", " " sub_c " ") > 0 && sub_c != "") {
          for (k = j + 1; k <= n && t[k] != ";"; k++)
            if (shadow(t[k])) { bad("git " sub_c " reads a short name; use refs/remotes/origin/<branch>"); break }
        }
      }
    }
  ')
  if [ -n "$_tf_out" ]; then printf '%s\n' "$_tf_out" >&2; return 1; fi
  _tf_block=$(extract_job_block "$1" loop-state | sed 's/#.*//')
  _tf_trace=$(printf '%s\n' "$_tf_block" | grep -nF 'promotion-verify.sh trace' | head -1 | cut -d: -f1)
  [ -n "$_tf_trace" ] || return 0
  _tf_guard=$(printf '%s\n' "$_tf_block" | grep -nF 'show-ref --verify -q refs/remotes/origin/main' | head -1 | cut -d: -f1)
  if [ -z "$_tf_guard" ] || [ "$_tf_guard" -ge "$_tf_trace" ]; then
    echo "FAIL: trunk-full-ref - $1: loop-state has no 'git show-ref --verify -q refs/remotes/origin/main' before its trace (a tag named refs/remotes/origin/main would resolve)" >&2
    return 1
  fi
  return 0
}

tt_tagbearing() {  # <workflow-file> -> "<job> <trigger>" for each way a job can hold tags (comment-stripped)
  sed 's/#.*//' "$1" | awk '
    /^  [A-Za-z0-9_-]+:[ \t]*$/ { j = $1; sub(/:$/, "", j) }
    j == "" { next }
    /fetch-depth:[ \t]*0[ \t]*$/ { print j " fetch-depth:0" }
    /fetch-tags:[ \t]*true/ { print j " fetch-tags:true" }
    /git fetch/ && (!/--no-tags/ || /--tags/) { print j " git-fetch-may-bring-tags" }'
}

check_tt_tagbearing() {  # <workflow-file> <declared-jobs> <excluded-jobs> -> 0 ok; 1 a tag-bearing job is neither guarded nor a named exclusion
  _cz=0
  for _cz_hit in $(tt_tagbearing "$1" | sort -u | tr ' ' ':'); do
    _cz_job=${_cz_hit%%:*}; _cz_trig=${_cz_hit#*:}
    case " $2 " in
      *" $_cz_job "*) continue ;;
    esac
    case " $3 " in
      *" $_cz_job "*) [ "$_cz_trig" = "fetch-depth:0" ] && continue ;;
    esac
    echo "FAIL: $1 job $_cz_job holds tags ($_cz_trig) but carries no trunk-tag tripwire and is not a named exclusion" >&2; _cz=1
  done
  return "$_cz"
}

_tt_mut() {  # <workflow> <job> <delete|move|nofl> [<step-name-prefix>] -> stdout: the workflow with ONLY that job's step deleted, moved to the job's end, or its first later --no-tags fetch loosened
  awk -v job="  $2:" -v mode="$3" -v pfx="      - name: ${4:-Trunk-name tag tripwire}" '
    { a[NR] = $0 }
    $0 == job { js = NR }
    js && !je && NR > js && /^  [A-Za-z0-9_-]+:[ \t]*$/ { je = NR }
    END {
      if (!je) je = NR + 1
      for (i = js + 1; i < je && !ss; i++) if (index(a[i], pfx) == 1) ss = i
      for (se = ss + 1; se < je && a[se] !~ /^      - /; se++) ;
      tg = je  # "afterdrop": land the step just after the step that holds the CRED-DROP-END marker (F1)
      if (mode == "afterdrop") {
        for (i = js + 1; i < je && !de; i++) if (a[i] ~ /^[ \t]*# CRED-DROP-END/) de = i
        if (de) for (tg = de + 1; tg < je && a[tg] !~ /^      - /; tg++) ;
      }
      for (i = 1; i <= NR; i++) {
        if (mode == "nofl") { if (i >= se && i < je && !done && a[i] ~ /git fetch --no-tags/) { sub(/ --no-tags/, "", a[i]); done = 1 }; print a[i]; continue }
        if (ss && i >= ss && i < se) { if (mode == "move" || mode == "afterdrop") hold = hold a[i] "\n"; continue }
        if (i == tg) printf "%s", hold
        print a[i]
      }
      if (tg > NR) printf "%s", hold
    }' "$1"
}

tt_pc_of() {  # <workflow-file> <job> -> the persist-credentials value of each actions/checkout in the job, in order, comma-joined (persisted|false)
  extract_job_block "$1" "$2" | sed 's/#.*//' | awk '
    function flush() { if (inco) out = out (out == "" ? "" : ",") (fl ? "false" : "persisted"); inco = 0; fl = 0 }
    /^      - / { flush(); if ($0 ~ /uses: actions\/checkout/) inco = 1 }
    inco && /persist-credentials:[ \t]*false/ { fl = 1 }
    END { flush(); print out }'
}

check_tt_credentials() {  # <ci|ag> <workflow-file> <job> -> 0 when every checkout keeps main's persist-credentials value (TT6); 1 on any difference
  _ctc_want=$(printf '%s\n' "$TT_PC_TABLE" | awk -v w="$1" -v j="$3" '$1 == w && $2 == j { print $3 }')
  _ctc_got=$(tt_pc_of "$2" "$3")
  if [ -z "$_ctc_want" ]; then echo "FAIL: $3 ($1) has no persist-credentials row in TT_PC_TABLE" >&2; return 1; fi
  if [ "$_ctc_got" != "$_ctc_want" ]; then
    echo "FAIL: $3 ($1) persist-credentials differs from main: checkouts are '$_ctc_got', main has '$_ctc_want' (no job may gain or lose a token)" >&2; return 1
  fi
  return 0
}

_tt_pcmut() {  # <workflow> <job> <remove|add> -> stdout: the workflow with ONLY that job's first `persist-credentials: false` removed, or one added to its first checkout
  awk -v job="  $2:" -v mode="$3" '
    $0 == job { inj = 1; print; next }
    inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { inj = 0 }
    inj && mode == "remove" && !done && /^          persist-credentials: false/ { done = 1; next }
    inj && mode == "add" && !done && /uses: actions\/checkout/ { want = 1 }
    { print }
    inj && mode == "add" && !done && want && /^        with:/ { print "          persist-credentials: false"; done = 1; want = 0 }
  ' "$1"
}

_tt_envmut() {  # <workflow> <job> <remove|zero|add> -> stdout: the workflow with ONLY that job's tripwire env removed, set to "0", or added
  awk -v job="  $2:" -v mode="$3" '
    $0 == job { inj = 1; print; next }
    inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { inj = 0; instep = 0 }
    inj && index($0, "      - name: Trunk-name tag tripwire") == 1 { instep = 1; print; if (mode == "add") { print "        env:"; print "          TRUNK_TAG_REMOTE: \"1\"" } ; next }
    instep && /^      - / { instep = 0 }
    instep && mode == "remove" && /^        env:[ \t]*$/ { skip = 1; next }
    instep && skip { skip = 0; next }
    instep && mode == "zero" && /TRUNK_TAG_REMOTE:/ { sub(/"1"/, "\"0\"") }
    { print }
  ' "$1"
}

# Fixture helpers for TT0-TT3 (selftest-only; throwaway bare repos under $d, file:// only, no network).
_tt_git() { env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -c user.name=tt -c user.email=tt@example.invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }

_tt_fixture() {  # <dir> <default-branch> -> <dir>/origin.git: trunk commit A, branch pr = B (conformance/x.sh) then C (notes.md)
  mkdir -p "$1/seed" || return 1
  _tt_git init -q --bare -b "$2" "$1/origin.git" || return 1
  _tt_git init -q -b "$2" "$1/seed" || return 1
  printf 'a\n' > "$1/seed/README"
  _tt_git -C "$1/seed" add README && _tt_git -C "$1/seed" commit -q -m a || return 1
  _tt_a=$(_tt_git -C "$1/seed" rev-parse HEAD)
  _tt_git -C "$1/seed" checkout -q -b pr || return 1
  mkdir -p "$1/seed/conformance"; printf 'x\n' > "$1/seed/conformance/x.sh"
  _tt_git -C "$1/seed" add conformance/x.sh && _tt_git -C "$1/seed" commit -q -m b || return 1
  _tt_b=$(_tt_git -C "$1/seed" rev-parse HEAD)
  printf 'n\n' > "$1/seed/notes.md"
  _tt_git -C "$1/seed" add notes.md && _tt_git -C "$1/seed" commit -q -m c || return 1
  _tt_c=$(_tt_git -C "$1/seed" rev-parse HEAD)
  _tt_git -C "$1/seed" push -q "file://$1/origin.git" "$2" pr "$2:release" "$2:develop" "$2:stable"
}

_tt_mutkill() {  # <cell> <sed-script> <dir> <unset|1> <want-rc> <needle> <desc> -> one PASS when the sed mutant of the live tripwire BODY is KILLED by the named expectation, else one FAIL
  # (SWAS-1264) _tt_mut edits a workflow's STEP; this edits the run: BODY (the file _tt_expect runs), restored after. Guards: the mutant must differ
  # from the live body (vacuity), the unmutated body must PASS the same expectation (control), and only then must the mutant FAIL it (killed).
  _tk_n=$1; _tk_sed=$2; _tk_dir=$3; _tk_mode=$4; _tk_rc=$5; _tk_nd=$6; _tk_ds=$7
  if [ "$_tk_mode" = unset ]; then unset _tt_mode; else _tt_mode=$_tk_mode; fi
  _tk_live="$d/tt-body-live.sh"; _tk_mut="$d/tt-body-mut.sh"
  cp "$_tt_bodyf" "$_tk_live"
  sed "$_tk_sed" "$_tk_live" > "$_tk_mut"
  if cmp -s "$_tk_live" "$_tk_mut"; then
    echo "selftest FAIL: $_tk_n setup — the mutant does not differ from the live body (a vacuous mutant kills nothing)"; sf=1; return 0
  fi
  _tk_ctl=$(_tt_expect "$_tk_n-control" "$_tk_dir" "$_tk_rc" "$_tk_nd" "$_tk_ds" 2>&1 || true)
  cp "$_tk_mut" "$_tt_bodyf"
  _tk_out=$(_tt_expect "$_tk_n-mutant" "$_tk_dir" "$_tk_rc" "$_tk_nd" "$_tk_ds" 2>&1 || true)
  cp "$_tk_live" "$_tt_bodyf"
  case "$_tk_ctl" in
    *"selftest PASS: $_tk_n-control"*) : ;;
    *) echo "selftest FAIL: $_tk_n setup — the live body does not pass the expectation the mutant is measured against (control): $_tk_ctl"; sf=1; return 0 ;;
  esac
  case "$_tk_out" in
    *"selftest FAIL: $_tk_n-mutant"*) echo "selftest PASS: $_tk_n — the mutant is KILLED: $_tk_ds" ;;
    *) echo "selftest FAIL: $_tk_n — the mutant SURVIVED (the expectation still passed on the mutated body): $_tk_ds"; sf=1 ;;
  esac
}

# ══ SWAS-382 S1 (CS) — THE CHEAP-SET LOCK (--cheap-set [<workflow>]; also run by the kit block of --own-tree) ══════════════════════════════════════
# The review-before-CI flow (design of record section 19.3) runs a CHEAP set on every push of every PR, draft or ready: the security gates and the obligation jobs.
# A cheap job that waits on another job, or carries a lane condition, would be skipped with it, so a draft's run would grade less than the cheap set. The lock:
#   CS-a  every job on CS_JOBS exists in the workflow
#   CS-b  none carries a job-level needs: (a `gate` or `changes` edge is exactly what this lock refuses)
#   CS-c  none carries a job-level if:, except the three obligation jobs, which may carry exactly the PR-scoped clause (CS_PR_IF: a pull request, or a run off main, which reds on its Dispatch refusal)
#   CS-d  every semgrep invocation (pipx run, pip install, uvx ... semgrep) is pinned semgrep==<x.y.z>, all to ONE version, and the sast job runs one
#   CS-e  no cheap job uses a YAML merge key or alias (the line reader cannot expand either: _sj_noalias), none carries a job-level or step-level
#         continue-on-error: true (or an expression), and none has a set +e, a bare exit 0, a `|| true` / `|| :` or a `; exit 0` in its run text
# CEILING: line-based awk at the indents the kit's workflows use, like the rest of this file; it is not a YAML parser. NOT SEEN: a step-level if: (a skipped
# step reads as success; the obligation jobs legitimately carry some), a shell: override on a step or in defaults:, a semgrep run through `docker run` or
# `python -m semgrep` (the pin scan reads pipx, pip, uvx and uv forms only), a run line continued with a backslash (the masking forms are read per line), a
# flow-style `{ continue-on-error: true }`, a masking form spelled `|| (exit 0)` or `|| exit 0`, and a pin that appears only in a `name:` or a comment-free
# string (the pin scan counts any line of the sast block that holds semgrep==<x.y.z>). A needs: written as a YAML anchor is caught only by the alias rule.
# The PR-event clause only, not the other triggers: `on:` is judged elsewhere (the proportional-gate and aggregator locks).
CS_JOBS="secret-scan sast sbom threat-obligation uat-obligation a11y-obligation"
CS_PR_IF_JOBS="threat-obligation uat-obligation a11y-obligation"
CS_PR_IF="github.event_name == 'pull_request' || github.ref != 'refs/heads/main'"   # SWAS-1050 E2 layer 3: the PR-scoped clause, which a non-main dispatch also satisfies so the job runs and reds on its Dispatch refusal
# SWAS-382 S3: the PR-scoped required jobs run on every push of every PR too (design 19.5 keeps them "on each PR's head, in the cheap set"), so they wait on nothing either.
# They are held to CS-b ONLY: they cannot join CS_JOBS as is, because CS-e would red backlog-presence's `set +e` and ceremony-binding's `|| true`, which are legal there.
CS_PR_SCOPED="backlog-presence ceremony-binding review-lane loop-state"
check_cheap_set() {  # <workflow> -> 0 ok; 1 with a FAIL line per break
  [ -f "$1" ] || { echo "FAIL: cheap-set — $1 is not a file"; return 1; }
  _cst_rc=0
  for _cst_j in $CS_JOBS; do
    _cst_b=$(_sj_blk "$1" "$_cst_j" | sed 's/[[:space:]]#.*$//')
    if [ -z "$_cst_b" ]; then echo "FAIL: cheap-set — $_cst_j is missing from $1 (the cheap set runs on every push, drafts included)"; _cst_rc=1; continue; fi
    if printf '%s\n' "$_cst_b" | grep -Eq '^    ["'"'"']?needs["'"'"']?[[:space:]]*:'; then  # CSM1
      echo "FAIL: cheap-set — job $_cst_j carries a needs: (a cheap job waits on nothing: a lane that skips or fails its dependency would skip it)"; _cst_rc=1  # CSM1
    fi  # CSM1
    _cst_ifs=$(printf '%s\n' "$_cst_b" | awk '/^    ["\047]?if["\047]?[ \t]*:/ { v = $0; sub(/^    ["\047]?if["\047]?[ \t]*:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); print v }')
    _cst_allow=""
    case " $CS_PR_IF_JOBS " in
      *" $_cst_j "*) _cst_allow=$CS_PR_IF ;;
    esac
    if [ -n "$_cst_ifs" ] && [ "$_cst_ifs" != "$_cst_allow" ]; then  # CSM2
      echo "FAIL: cheap-set — job $_cst_j carries a job-level if: '$_cst_ifs' (a cheap job carries no lane condition; only the obligation jobs may carry exactly: $CS_PR_IF)"; _cst_rc=1  # CSM2
    fi  # CSM2
    _cst_nc=$(printf '%s\n' "$_cst_b" | _sj_code | _sj_nk)
    _cst_al=$(_sj_noalias "cheap job $_cst_j" "$_cst_nc" | sed 's/^FAIL: shard-join — /FAIL: cheap-set — /')  # CSM4
    if [ -n "$_cst_al" ]; then printf '%s\n' "$_cst_al"; _cst_rc=1; fi  # CSM4
    if printf '%s\n' "$_cst_nc" | grep -E '^(    |        |      - )continue-on-error[[:space:]]*:' | grep -Evq ':[[:space:]]*false[[:space:]]*$'; then  # CSM5
      echo "FAIL: cheap-set — job $_cst_j carries a continue-on-error that is not false (a job or step that may fail and still report success)"; _cst_rc=1  # CSM5
    fi  # CSM5
    if printf '%s\n' "$_cst_nc" | grep -Eq '\|\|[[:space:]]*(true|:)([^A-Za-z0-9_]|$)|;[[:space:]]*exit[[:space:]]+0([^0-9]|$)'; then  # CSM6
      echo "FAIL: cheap-set — job $_cst_j has '|| true', '|| :' or '; exit 0' in its run text (a failing command would read as success)"; _cst_rc=1  # CSM6
    fi  # CSM6
    _cst_ee=$(_sj_errexit "cheap job $_cst_j" "$_cst_nc" | sed 's/^FAIL: shard-join — /FAIL: cheap-set — /')  # CSM7
    if [ -n "$_cst_ee" ]; then printf '%s\n' "$_cst_ee"; _cst_rc=1; fi  # CSM7
  done
  for _cst_j in $CS_PR_SCOPED; do
    _cst_b=$(_sj_blk "$1" "$_cst_j" | sed 's/[[:space:]]#.*$//')
    if [ -z "$_cst_b" ]; then echo "FAIL: cheap-set — PR-scoped job $_cst_j is missing from $1 (a required context that runs on every push of every PR)"; _cst_rc=1; continue; fi
    if printf '%s\n' "$_cst_b" | grep -Eq '^    ["'"'"']?needs["'"'"']?[[:space:]]*:'; then  # CSM8
      echo "FAIL: cheap-set — PR-scoped job $_cst_j carries a needs: (a PR-scoped required job waits on nothing: a gate or changes edge would skip it on a draft)"; _cst_rc=1  # CSM8
    fi  # CSM8
  done
  _cst_sg=$(sed -e 's/^[[:space:]]*#.*//' -e 's/[[:space:]]#.*$//' "$1" | awk '
    /(pipx run|pipx install|pip install|pip3 install|uvx|uv tool run|uv run)[ \t]/ {
      for (i = 1; i <= NF; i++) if ($i ~ /^["\047]?semgrep/) {
        t = $i; gsub(/["\047]/, "", t)
        if (t ~ /^semgrep==[0-9]+(\.[0-9]+)+$/) print "V " t; else print "U " NR " " t
      }
    }')
  _cst_u=$(printf '%s\n' "$_cst_sg" | sed -n 's/^U //p')  # CSM3
  if [ -n "$_cst_u" ]; then  # CSM3
    printf '%s\n' "$_cst_u" | while IFS= read -r _cst_l; do echo "FAIL: cheap-set — unpinned semgrep (workflow line $_cst_l): every semgrep is semgrep==<x.y.z>"; done  # CSM3
    _cst_rc=1  # CSM3
  fi  # CSM3
  _cst_nv=$(printf '%s\n' "$_cst_sg" | sed -n 's/^V //p' | sort -u | grep -c . || :)
  if [ "$_cst_nv" -gt 1 ]; then echo "FAIL: cheap-set — semgrep pin drift: $_cst_nv different pinned versions in $1 (one version, bumped everywhere at once)"; _cst_rc=1; fi
  _cst_sp=$(_sj_blk "$1" sast | sed 's/[[:space:]]#.*$//' | grep -cE 'semgrep==[0-9]+(\.[0-9]+)+' || :)
  if [ "$_cst_sp" -lt 1 ]; then echo "FAIL: cheap-set — the sast job runs no pinned semgrep (semgrep==<x.y.z>)"; _cst_rc=1; fi
  [ "$_cst_rc" != 0 ] || echo "OK: cheap-set — the $(printf '%s\n' $CS_JOBS | grep -c .) cheap jobs carry no needs: and no lane if:, and every semgrep is pinned to one version; the $(printf '%s\n' $CS_PR_SCOPED | grep -c .) PR-scoped required jobs wait on nothing"
  return "$_cst_rc"
}

# ══ SWAS-382 S1 — SBOM PARITY. The `sbom` job COPIES three blocks of artifact-gate's python leg: the setup-uv step, the extract() function (the yaml reader that finds
# a step by id in the incepted workflow) and the python assertion that the SBOM inventories the app and not the generator. A copy that drifts from its source
# would grade something other than the artifact gate grades, so the three blocks must be byte-identical between the two jobs. Python comment lines are
# dropped before the compare (the artifact gate's copy carries explanatory comments inside the python text; they change no behaviour). A block that is
# not found in a job is a FAIL (a lock that reads nothing must not pass). CEILING: line-based awk at the indents the kit's workflows use; the for-loop
# that picks the step ids (`for id in ...`) is not compared (the two jobs run different step lists on purpose: the artifact gate also runs gate-type-check).
_sbp_cut() {  # <workflow> <job> <setup|extract|assert> -> that block of the job, python comment lines dropped
  extract_job_block "$1" "$2" | awk -v what="$3" '
    what == "setup" && /^ +uses: astral-sh\/setup-uv@/ { print; exit }
    what == "extract" && /^          extract\(\) \{$/ { on = 1 }
    what == "assert" && /^          python3 -c \047$/ { on = 1 }
    on && /^ *#/ { next }
    on { print }
    what == "extract" && on && /^          \}$/ { exit }
    what == "assert" && on && /^          \047$/ { exit }'
}
check_sbom_parity() {  # <workflow> -> 0 when the sbom job's three copied blocks equal artifact-gate's; 1 with a FAIL line per break
  [ -f "$1" ] || { echo "FAIL: sbom-parity — $1 is not a file"; return 1; }
  _sbp_rc=0
  for _sbp_k in setup extract assert; do
    _sbp_a=$(_sbp_cut "$1" sbom "$_sbp_k")
    _sbp_b=$(_sbp_cut "$1" artifact-gate "$_sbp_k")
    if [ -z "$_sbp_a" ] || [ -z "$_sbp_b" ]; then
      echo "FAIL: sbom-parity — the $_sbp_k block was not found in both the sbom job and the artifact-gate job (a lock that reads nothing must not pass)"; _sbp_rc=1; continue
    fi
    if [ "$_sbp_a" != "$_sbp_b" ]; then  # SBM1
      echo "FAIL: sbom-parity — the sbom job's $_sbp_k block differs from artifact-gate's python SBOM step (the copy has drifted: edit both)"; _sbp_rc=1  # SBM1
    fi  # SBM1
  done
  [ "$_sbp_rc" != 0 ] || echo "OK: sbom-parity — the sbom job's setup-uv step, extract() function and SBOM assertion equal artifact-gate's"
  return "$_sbp_rc"
}

# ══ SWAS-382 S3 (GT) — THE RUNTIME-GATE LOCK (--gate-shape [<workflow> [<decider>]]; the kit block of --own-tree runs it without the decider; the selftest runs it with it) ══
# The review-before-CI flow (design of record 18.5 as revised by 19.3, 19.12, 19.16, 19.18) puts a `gate` job at the root of ci.yml. What this lock holds (the workflow TEXT, line-based like the rest of this file):
#   L1  on.pull_request.types is exactly opened, synchronize, reopened, ready_for_review (no labeled, no converted_to_draft)
#   L3  the gate job: the literal hosted runner, no needs:, no job-level if:, no continue-on-error, exactly four read scopes (contents, pull-requests, issues, actions), a checkout with
#       fetch-depth: 2 and persist-credentials: false, and no workflow expression inside any run: block (inputs reach the shell through env:)
#   L4  the revisions: BASE_REV is HEAD^1 and HEAD_REV is HEAD^2, once each, passed as --base-rev and --head-rev; THE DECIDER IS THE BASE'S: the PR path runs a copy extracted by
#       `git show "$BASE_REV:conformance/ci-gate-state.sh"` from $RUNNER_TEMP, never the checked-out head copy (Architect ruling Q4: a head-edited decider that always says cheap decides nothing)
#   L5  `changes` waits on the gate and runs only in mode light or full
#   L6  every job that is not the gate, a cheap job, a PR-scoped required job, the aggregator or ci-time-report reaches the gate through its needs: chain
#   L7  both shard joins (they run under !cancelled()) carry needs.changes.result == 'success', so a draft's skipped `changes` skips them instead of redding on skipped legs
#   L9  the aggregator is `if: always()`; S3-SEC-1: its grader is the BASE's (a second checkout of base.sha at .kit-base, once, pull_request only; the base copy runs --aggregate on a
#       pull request, the head copy only on a push), toJSON(needs) is bound through env (once, never in a run: block), its light step is skipped only on the BASE-DECIDED mode
#       (if: needs.gate.outputs.mode != 'cheap', never a script output), and that step's RESULTS is written out in the workflow, one needs.<job>.result per light job (derived from the needs: list)
#   L11 the decider's CHEAP_JOBS equals CS_JOBS (skipped when the decider path is `-`)
#   L12 the gate step binds BASE_REF from github.base_ref and writes mode=full reason=non-main-base for any other base
#   L13 any job reached through needs: whose if: holds a status function (always, cancelled, failure) also carries needs.changes.result == 'success' (the aggregator, ci-time-report and nightly-report are exempt, by exact name)
#   L14 the decider sources no file (no `.` or `source` line): the base copy must be self-contained
#   L15 the decider's REQUIRED_NA_JOBS equals the REQUIRED-CHECKS.md contexts that are ci.yml jobs reached through needs: (they skip in cheap mode and the aggregator prints each as N/A)
# CEILING, stated once: a pull_request run uses the HEAD's ci.yml, so a PR that edits ci.yml can bypass any gate in it, this lock included. That edit is a control-plane diff, caught
# by review, this lock and the owner's GO, not by the gate. NOT SEEN: a step-level if: on a gate step, a shell: override, an env: key that rewrites PATH.
GT_PR_TYPES="opened synchronize reopened ready_for_review"
GT_PERMS="actions=read contents=read issues=read pull-requests=read "
_gsh_fail() { echo "FAIL: gate-shape — $*"; _gsh_rc=1; }
_gsh_count() { printf '%s\n' "$1" | grep -cF -- "$2" || :; }   # <text> <fixed string> -> the number of lines holding it
check_gate_shape() {  # <workflow> [<decider>|-] -> 0 ok; 1 with a FAIL line per break
  [ -f "$1" ] || { echo "FAIL: gate-shape — $1 is not a file"; return 1; }
  _gsh_rc=0; _gsh_dc=${2:-$(dirname "$0")/ci-gate-state.sh}
  _gsh_types=$(sed 's/[[:space:]]#.*$//' "$1" | awk '
    /^on:[ \t]*$/ { on = 1; next }
    on && /^[^ \t]/ { on = 0 }
    on && /^  pull_request:[ \t]*$/ { pr = 1; next }
    on && pr && /^  [A-Za-z_]/ { pr = 0 }
    on && pr && /^    types:/ { v = $0; sub(/^    types:[ \t]*/, "", v); gsub(/[\[\],]/, " ", v); n = split(v, t, " "); for (i = 1; i <= n; i++) print t[i] }' | sort | tr '\n' ' ')
  _gsh_want=$(printf '%s\n' $GT_PR_TYPES | sort | tr '\n' ' ')
  if [ "$_gsh_types" != "$_gsh_want" ]; then  # GTM2
    _gsh_fail "pull_request types are [${_gsh_types% }], want exactly [${_gsh_want% }] (no labeled, no converted_to_draft: a push after a conversion is a synchronize, which reads the live draft state)"  # GTM2
  fi  # GTM2
  _gsh_blk=$(_sj_blk "$1" gate | sed 's/[[:space:]]#.*$//' | _sj_code | _sj_nk)
  if [ -z "$_gsh_blk" ]; then _gsh_fail "there is no gate job in $1"; return 1; fi
  printf '%s\n' "$_gsh_blk" | grep -Eq '^    needs[[:space:]]*:' && _gsh_fail "the gate job carries a needs: (it is the root of the graph and waits on nothing)"
  printf '%s\n' "$_gsh_blk" | grep -Eq '^    if[[:space:]]*:' && _gsh_fail "the gate job carries a job-level if: (it runs on every event; a skipped gate would skip the whole graph)"
  printf '%s\n' "$_gsh_blk" | grep -E '^(    |        |      - )continue-on-error[[:space:]]*:' | grep -Evq ':[[:space:]]*false[[:space:]]*$' && _gsh_fail "the gate job carries a continue-on-error that is not false (a job or step that may fail and still report success)"
  printf '%s\n' "$_gsh_blk" | grep -Fxq '    runs-on: ubuntu-24.04' || _gsh_fail "the gate's runs-on is not the literal ubuntu-24.04 (the gate sits on the hosted floor)"
  printf '%s\n' "$_gsh_blk" | grep -Eq '^    timeout-minutes:[[:space:]]*[0-9]+[[:space:]]*$' || _gsh_fail "the gate job carries no timeout-minutes"
  _gsh_perm=$(printf '%s\n' "$_gsh_blk" | awk '/^    permissions:[ \t]*$/ { p = 1; next } p && /^      [A-Za-z-]+:[ \t]*[a-z]+[ \t]*$/ { k = $1; sub(/:$/, "", k); print k "=" $2; next } p { p = 0 }' | sort | tr '\n' ' ')
  [ "$_gsh_perm" = "$GT_PERMS" ] || _gsh_fail "the gate's permissions are not exactly contents, pull-requests, issues and actions: read (found: ${_gsh_perm:-none})"
  printf '%s\n' "$_gsh_blk" | grep -Eq '^          persist-credentials:[[:space:]]*false[[:space:]]*$' || _gsh_fail "the gate's checkout lacks persist-credentials: false"
  printf '%s\n' "$_gsh_blk" | grep -Eq '^          fetch-depth:[[:space:]]*2[[:space:]]*$' || _gsh_fail "the gate's checkout lacks fetch-depth: 2 (HEAD^1 and HEAD^2 need both parents of the merge commit)"
  _gsh_ex=$(printf '%s\n' "$_gsh_blk" | awk '
    /^        run:/ { v = $0; sub(/^        run:[ \t]*/, "", v); if (v ~ /^[|>]/) { blk = 1; next } if (v ~ /[$][{][{]/) print NR; next }
    blk { match($0, /^ */); if (RLENGTH >= 10) { if ($0 ~ /[$][{][{]/) print NR; next } blk = 0 }')
  [ -z "$_gsh_ex" ] || _gsh_fail "the gate has a workflow expression inside a run: block (job line $(printf '%s' "$_gsh_ex" | tr '\n' ' ')): bind it through env: and read the shell variable"
  [ "$(_gsh_count "$_gsh_blk" 'BASE_REV=$(git rev-parse HEAD^1)')" = 1 ] || _gsh_fail 'BASE_REV=$(git rev-parse HEAD^1) must appear exactly once in the gate (the base parent of the merge commit)'
  [ "$(_gsh_count "$_gsh_blk" 'HEAD_REV=$(git rev-parse HEAD^2)')" = 1 ] || _gsh_fail 'HEAD_REV=$(git rev-parse HEAD^2) must appear exactly once in the gate (the head parent of the merge commit)'
  [ "$(_gsh_count "$_gsh_blk" '--base-rev "$BASE_REV"')" = 1 ] || _gsh_fail 'the gate must pass --base-rev "$BASE_REV" to the decider exactly once'
  [ "$(_gsh_count "$_gsh_blk" '--head-rev "$HEAD_REV"')" = 1 ] || _gsh_fail 'the gate must pass --head-rev "$HEAD_REV" to the decider exactly once'
  [ "$(_gsh_count "$_gsh_blk" 'git show "$BASE_REV:conformance/ci-gate-state.sh"')" = 1 ] || _gsh_fail "git show of the BASE revision's conformance/ci-gate-state.sh must appear exactly once in the gate: the decider is the base's, never the head's"
  printf '%s\n' "$_gsh_blk" | grep -Fxq '          BASE_REF: ${{ github.base_ref }}' || _gsh_fail 'the gate must bind BASE_REF: ${{ github.base_ref }} through env: (a base other than main gets mode=full)'  # GTM6
  { printf '%s\n' "$_gsh_blk" | grep -Fxq '          if [ "$BASE_REF" != main ]; then' && printf '%s\n' "$_gsh_blk" | grep -Fq "reason=non-main-base"; } || _gsh_fail 'the gate must write mode=full reason=non-main-base when BASE_REF is not main (the conf and the decider it trusts are main'"'"'s)'  # GTM6
  _gsh_nb=$(_gsh_count "$_gsh_blk" 'sh "$RUNNER_TEMP/base-ci-gate-state.sh" --decide')
  _gsh_nh=$(printf '%s\n' "$_gsh_blk" | grep -F 'sh conformance/ci-gate-state.sh' | grep -cE -- '--(pr|base-rev|events)( |$)' || :)
  if [ "$_gsh_nb" != 1 ] || [ "$_gsh_nh" != 0 ]; then  # GTM1
    _gsh_fail 'the gate runs the head copy of the decider on a pull request (or not the extracted base copy): the PR path must run sh "$RUNNER_TEMP/base-ci-gate-state.sh" --decide, and only the push path may run the checked-out conformance/ci-gate-state.sh'  # GTM1
  fi  # GTM1
  _gsh_ch=$(_sj_blk "$1" changes | sed 's/[[:space:]]#.*$//' | _sj_code)
  printf '%s\n' "$_gsh_ch" | grep -Fxq '    needs: gate' || _gsh_fail "the changes job must carry 'needs: gate' (the light set starts behind the gate)"
  printf '%s\n' "$_gsh_ch" | grep -Fxq "    if: needs.gate.outputs.mode == 'light' || needs.gate.outputs.mode == 'full'" || _gsh_fail "the changes job must carry the gate-mode if: (needs.gate.outputs.mode == 'light' || needs.gate.outputs.mode == 'full')"
  _gsh_facts=$(sed 's/[[:space:]]#.*$//' "$1" | awk '
    /^jobs:[ \t]*$/ { injobs = 1; next }
    /^[^ \t]/ { injobs = 0 }
    !injobs { next }
    /^  [A-Za-z0-9_-]+:[ \t]*$/ { j = $1; sub(/:$/, "", j); print "J " j; blk = 0; next }
    j == "" { next }
    /^    needs:/ { v = $0; sub(/^    needs:[ \t]*/, "", v); if (v != "") { gsub(/[\[\],]/, " ", v); n = split(v, t, " "); for (i = 1; i <= n; i++) print "N " j " " t[i]; blk = 0 } else blk = 1; next }
    blk && /^      - / { print "N " j " " $2; next }
    /^    if:/ { print "I " j " " $0 }
    blk && !/^      / { blk = 0 }')
  _gsh_reach=$(printf '%s\n' "$_gsh_facts" | awk -v ex=" gate $CS_JOBS $CS_PR_SCOPED conformance ci-time-report " '
    $1 == "J" { order[++nj] = $2 }
    $1 == "N" { need[$2, ++nn[$2]] = $3 }
    END {
      reach["gate"] = 1
      do { ch = 0
        for (i = 1; i <= nj; i++) { j = order[i]; if (reach[j]) continue
          for (k = 1; k <= nn[j]; k++) if (reach[need[j, k]]) { reach[j] = 1; ch = 1; break } }
      } while (ch)
      for (i = 1; i <= nj; i++) { j = order[i]; if (!reach[j] && index(ex, " " j " ") == 0) print "U " j; if (reach[j] && j != "gate") print "R " j } }')
  _gsh_unreached=$(printf '%s\n' "$_gsh_reach" | sed -n 's/^U //p')
  _gsh_reached=$(printf '%s\n' "$_gsh_reach" | sed -n 's/^R //p')
  if [ -n "$_gsh_unreached" ]; then  # GTM3
    for _gsh_u in $_gsh_unreached; do _gsh_fail "job $_gsh_u does not reach the gate through its needs: chain (give it needs: changes, or list it as a cheap, PR-scoped, aggregator or report job)"; done  # GTM3
  fi  # GTM3
  for _gsh_j in conformance-docs conformance-selftests; do
    _gsh_if=$(_sj_blk "$1" "$_gsh_j" | sed 's/[[:space:]]#.*$//' | grep -E '^    if:' || :)
    case "$_gsh_if" in *"!cancelled() && needs.changes.result == 'success' &&"*) : ;; *) _gsh_fail "the $_gsh_j join's if: lacks needs.changes.result == 'success' behind !cancelled() (a draft's skipped changes must skip the join, not red it on skipped legs)" ;; esac  # GTM4
  done
  for _gsh_j in $_gsh_reached; do  # GTM5
    if [ "$_gsh_j" = conformance ] || [ "$_gsh_j" = ci-time-report ] || [ "$_gsh_j" = nightly-report ]; then continue; fi  # GTM5
    _gsh_if=$(printf '%s\n' "$_gsh_facts" | awk -v jb="$_gsh_j" '$1 == "I" && $2 == jb' || :)  # GTM5
    case "$_gsh_if" in *"always()"*|*"cancelled()"*|*"failure()"*) _gsh_sf=1 ;; *) _gsh_sf=0 ;; esac  # GTM5
    if [ "$_gsh_sf" = 1 ] && ! printf '%s\n' "$_gsh_if" | grep -qF "needs.changes.result == 'success'"; then  # GTM5
      _gsh_fail "job $_gsh_j runs under a status function (always, cancelled or failure) but its if: lacks needs.changes.result == 'success' (a draft's skipped changes must skip it, not red it)"  # GTM5
    fi  # GTM5
  done  # GTM5
  _gsh_ag=$(_sj_blk "$1" conformance | sed 's/[[:space:]]#.*$//' | _sj_code | _sj_nk)
  printf '%s\n' "$_gsh_ag" | grep -Fxq '    if: always()' || _gsh_fail "the conformance aggregator must carry exactly 'if: always()' (a skipped required context blocks the merge forever)"
  printf '%s\n' "$_gsh_ag" | grep -Fxq '        id: lane' || _gsh_fail "the aggregator's grading step must carry id: lane"
  if [ "$(_gsh_count "$_gsh_ag" 'ref: ${{ github.event.pull_request.base.sha }}')" != 1 ] || ! printf '%s\n' "$_gsh_ag" | grep -Fxq '          path: .kit-base' || ! printf '%s\n' "$_gsh_ag" | grep -Fxq "        if: github.event_name == 'pull_request'"; then  # GTM11
    _gsh_fail "the aggregator must check out the BASE commit once beside the head (ref: the pull request's base.sha, path: .kit-base, only on a pull_request): the grader is the base's, never the head's (S3-SEC-1)"  # GTM11
  fi  # GTM11
  _gsh_ab=$(_gsh_count "$_gsh_ag" 'sh .kit-base/conformance/ci-gate-state.sh --aggregate "$RUNNER_TEMP/needs.json" "$EVENT"')
  _gsh_ah=$(printf '%s\n' "$_gsh_ag" | grep -F 'sh conformance/ci-gate-state.sh' | grep -cF -- '--aggregate' || :)
  _gsh_ahp=$(printf '%s\n' "$_gsh_ag" | grep -Fxc '            sh conformance/ci-gate-state.sh --aggregate "$RUNNER_TEMP/needs.json" "$EVENT"' || :)
  if [ "$_gsh_ab" != 1 ] || [ "$_gsh_ah" != 1 ] || [ "$_gsh_ahp" != 1 ]; then  # GTM7
    _gsh_fail "the aggregator must run the extracted base grader on a pull request (sh .kit-base/conformance/ci-gate-state.sh --aggregate ...) and the checked-out copy only on the push path (inside if [ \"\$EVENT\" != pull_request ]), once each"  # GTM7
  fi  # GTM7
  printf '%s\n' "$_gsh_ag" | grep -Fxq '          NEEDS_JSON: ${{ toJSON(needs) }}' || _gsh_fail 'NEEDS_JSON: ${{ toJSON(needs) }} must be bound through env: in the aggregator'
  [ "$(_gsh_count "$_gsh_ag" 'toJSON(needs)')" = 1 ] || _gsh_fail "toJSON(needs) must appear exactly once in the aggregator, in its env: (never interpolated into a run: block)"
  printf '%s\n' "$_gsh_ag" | grep -Fxq "        if: needs.gate.outputs.mode != 'cheap'" || _gsh_fail "the light step must carry exactly \"if: needs.gate.outputs.mode != 'cheap'\" (it is skipped only on the base-decided mode, never on a script output; S3-SEC-1)"  # GTM8
  printf '%s\n' "$_gsh_ag" | grep -F 'steps.lane.outputs' | grep -Evq '^[[:space:]]*$' && _gsh_fail "the aggregator reads a steps.lane output: no script output may decide the light step or its results (S3-SEC-1)"  # GTM8
  _gsh_want_res=$(printf '%s\n' "$_gsh_facts" | awk -v ex=" gate $CS_JOBS " '$1 == "N" && $2 == "conformance" && index(ex, " " $3 " ") == 0 { printf "%s${{ needs.%s.result }}", (n++ ? " " : ""), $3 }')
  _gsh_got_res=$(printf '%s\n' "$_gsh_ag" | sed -n 's/^          RESULTS: //p')
  if [ -z "$_gsh_want_res" ] || [ "$_gsh_got_res" != "$_gsh_want_res" ]; then  # GTM8
    _gsh_fail "the light step's RESULTS must be written out in the workflow, one needs.<job>.result per light job in the aggregator's needs: order (S3-SEC-1; wanted: $_gsh_want_res; found: ${_gsh_got_res:-none})"  # GTM8
  fi  # GTM8
  [ "$(_gsh_count "$_gsh_ag" 'GATE_RESULT: ${{ needs.gate.result }}')" = 2 ] || _gsh_fail "the aggregator must bind GATE_RESULT: \${{ needs.gate.result }} through env: in the grading step and in the light step (the light step's own gate check)"
  if [ "$_gsh_dc" != - ]; then
    _gsh_cj=$(sed -n 's/^CHEAP_JOBS="\(.*\)"$/\1/p' "$_gsh_dc" 2>/dev/null | head -n 1)
    { [ -n "$_gsh_cj" ] && [ "$_gsh_cj" = "$CS_JOBS" ]; } || _gsh_fail "the decider's CHEAP_JOBS ('$_gsh_cj') differs from CS_JOBS ('$CS_JOBS') in $_gsh_dc"
    _gsh_src=$(sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//' "$_gsh_dc" 2>/dev/null | grep -E '(^[[:space:]]*|[;&|][[:space:]]*|(then|do|else)[[:space:]]+)(\.|source)[[:space:]]+[^[:space:]=!]' | head -n 1 || :)
    [ -z "$_gsh_src" ] || _gsh_fail "the decider sources a file ('$_gsh_src'): the base copy must be self-contained, or a head-side library would decide again (S3-SEC-4)"  # GTM9
    _gsh_rq="$(dirname "$0")/../REQUIRED-CHECKS.md"
    if [ -f "$_gsh_rq" ]; then
      _gsh_rn=$(sed -n 's/^REQUIRED_NA_JOBS="\(.*\)"$/\1/p' "$_gsh_dc" 2>/dev/null | head -n 1)
      _gsh_rwant=''
      for _gsh_c in $(awk '/^```/ { f = !f; next } f { print $1 }' "$_gsh_rq"); do
        if [ "$_gsh_c" = conformance ] || [ "$_gsh_c" = ci-time-report ]; then continue; fi
        case " $(printf '%s' "$_gsh_reached" | tr '\n' ' ') " in *" $_gsh_c "*) _gsh_rwant="$_gsh_rwant${_gsh_rwant:+ }$_gsh_c" ;; esac
      done
      { [ -n "$_gsh_rwant" ] && [ "$_gsh_rn" = "$_gsh_rwant" ]; } || _gsh_fail "the decider's REQUIRED_NA_JOBS ('$_gsh_rn') differs from the required contexts that skip in cheap mode ('$_gsh_rwant'): each must print an N/A line (S3-SEC-3)"  # GTM10
    fi
  fi
  check_scheduled_anchor "$1"
  [ "$_gsh_rc" != 0 ] || echo "OK: gate-shape — four-type pull_request trigger; a gate job on the hosted floor that waits on nothing, reads the base parent's decider and the live state; changes behind it; every light job reaches it; both joins skip with changes; the aggregator grades through ci-gate-state.sh"
  return "$_gsh_rc"
}

# ══ SWAS-869 (SA) — THE SCHEDULED-ANCHOR LOCK (called by check_gate_shape, so --gate-shape and the kit block of --own-tree run it) ══
# ci.yml also runs on a weekly `schedule`; the `nightly-report` job reads that run's results and opens one issue when it is red. What this lock holds (the workflow TEXT, line-based):
#   SA1 `on:` holds exactly the keys pull_request, push, schedule and workflow_dispatch (the last with no inputs; no other trigger), and the schedule exactly one weekly cron (minute 1-59, hour 0-23, any day of the month, any month, one weekday).
#       workflow_dispatch is admitted with no inputs, only with the inline main-only refusals (HP-DREF) and the PR-scoped jobs' two-clause if: and Dispatch refusal: C2 (docs/architecture/2026-11-12-ci-local-parity-nightly-errata.md) as amended by SWAS-1050 E2 layers 1, 3 and 4
#   SA2 nightly-report exists once and its permissions are one block key holding exactly one line, `issues: write` (every deeper line is read, trailing comments stripped: a quoted or commented extra scope reds)
#   SA3 it uses no action (no `uses:`) and runs no repo script (no scripts/, conformance/, hooks/, .claude/ path, no sh, bash, source or . of a relative path)
#   SA4 its job-level if: is exactly `always() && github.event_name == 'schedule'`
#   SA5 its needs: lists every other job id except ci-time-report (which waits on it)
#   SA6 its PR_SCOPED_JOBS literal equals the jobs whose job-level if: is exactly the PR-scoped clause (derived from the file): `github.event_name == 'pull_request' || github.ref != 'refs/heads/main'` (SWAS-1050 E2 layer 3),
#       OR exactly `needs.changes.outputs.records_only == 'true'` (SWAS-1421 E3: records-checks; sound only because the changes job writes records_only=false on every non-PR event, which SA6r pins);
#       and every job-level if: that names pull_request is exactly that two-clause form (a one-clause, wrapped or joined form would skip on a non-main dispatch)
#   SA6r the changes job's non-PR branch (`if [ "$EVENT" != "pull_request" ] || [ -z "${PR:-}" ]; then` ... its `fi`) writes `records_only=false` once and holds no `--records-only` classifier call; that call appears once, after the branch, on the pull_request path (SWAS-1421 E3)
#   SA7 no workflow expression in a run body; toJSON(needs) once, in the env; the jq line pinned byte for byte; the only gh verbs are issue list, issue create and issue comment
#   SA8 the changes job enters its push-graded lane on a push to main only, and writes docs_only=false before it: on a schedule the lane never runs, so every skip test sees false and the full set runs
# HONEST CEILING: line-based awk at the indents the kit's workflows use, not a YAML parser; the run text is pinned only where named above, so another command in the run body is caught only by SA3 and SA7.
_SA_JQ='          jq -r --arg scoped "$PR_SCOPED_JOBS" '\''to_entries[] | .key as $k | .value.result as $r | select($r != "success" and ($r != "skipped" or ($scoped | split(" ") | any(. == $k) | not))) | "- " + (if ($k | test("^[a-z0-9-]+$")) then $k else "off-shape-job-name" end) + ": " + (if ($r == "failure" or $r == "cancelled") then $r elif $r == "skipped" then "skipped-unexpected" else "unexpected" end)'\'' "$RUNNER_TEMP/needs.json" > "$RUNNER_TEMP/red.txt"'
_SA_PUSH_LANE='            if [ "$EVENT" = "push" ] && [ "$GITHUB_REF" = "refs/heads/main" ]; then'
_SA_DOCS_FALSE='            echo "docs_only=false" >> "$GITHUB_OUTPUT"'
_SA_NONPR_OPEN='          if [ "$EVENT" != "pull_request" ] || [ -z "${PR:-}" ]; then'
_SA_RO_FALSE='            echo "records_only=false" >> "$GITHUB_OUTPUT"'
_SA_RO_CALL='          ro=$(sh conformance/ci-classify-changes.sh --records-only /tmp/changed.txt)'
_sa_job() {  # <workflow> <job> -> the job's lines after its header, full-line comments and blank lines dropped
  awk -v job="$2" 'BEGIN { hdr = "^  " job ":[ \t]*(#.*)?$" }
    $0 ~ hdr { on = 1; next }
    on && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { on = 0 }
    on && !/^[ \t]*(#.*)?$/ { print }' "$1"
}
check_scheduled_anchor() {  # <workflow> -> a FAIL line per break (through _gsh_fail); the caller reads _gsh_rc
  _sa_wf=$1
  _sa_on=$(sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' "$_sa_wf" | awk '/^on:[ \t]*$/ { on = 1; next } on && /^[^ \t]/ { on = 0 } on && !/^[ \t]*$/ { print }')
  _sa_keys=$(printf '%s\n' "$_sa_on" | sed -n 's/^  \([A-Za-z_]*\):.*$/\1/p' | sort | tr '\n' ' ')
  _sa_c=$(printf '%s\n' "$_sa_on" | awk '
    /^  [A-Za-z_]+:/ { sect = $1; next }
    sect == "schedule:" { sl++; if ($0 ~ /^    - cron: \047([1-9]|[1-5][0-9]) ([0-9]|1[0-9]|2[0-3]) \* \* [0-6]\047$/) nc++ }
    END { print sl + 0, nc + 0 }')
  set -- "$_sa_wf" $_sa_c
  if [ "$#" != 3 ]; then _gsh_fail "scheduled-anchor SA1 — the on: block could not be read (the awk answered $# words, want 3)"; return 0; fi  # SA1
  if [ "$2" != 1 ] || [ "$3" != 1 ] || [ "$_sa_keys" != "pull_request push schedule workflow_dispatch " ]; then  # SA1
    _gsh_fail "scheduled-anchor SA1 — on: must hold exactly the keys pull_request, push, schedule and workflow_dispatch (no other trigger), and the schedule exactly one weekly cron ('<minute 1-59> <hour 0-23> * * <weekday 0-6>') (found keys: ${_sa_keys:-none}; schedule lines $2, weekly crons $3)"  # SA1
  fi  # SA1
  _sa_wi=$(printf '%s\n' "$_sa_on" | awk '/^  [A-Za-z_]+:/ { sect = $1; next } sect == "workflow_dispatch:" { n++ } END { print n + 0 }')
  if [ "$_sa_wi" != 0 ]; then  # SA1
    _gsh_fail "scheduled-anchor SA1 — workflow_dispatch must carry no inputs ($_sa_wi line(s) sit under workflow_dispatch: in the on: block): a dispatch input is a value from the event that could reach a shell (SWAS-1050 E2, M45)"  # SA1
  fi  # SA1
  _sa_nh=$(grep -Ec '^  nightly-report:[[:space:]]*$' "$_sa_wf" || :)
  if [ "$_sa_nh" != 1 ]; then _gsh_fail "scheduled-anchor SA2 — the nightly-report job must exist exactly once (found $_sa_nh)"; return 0; fi
  _sa_blk=$(_sa_job "$_sa_wf" nightly-report)
  _sa_pm=$(printf '%s\n' "$_sa_blk" | sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' | awk '
    /^    permissions:/ { np++; v = $0; sub(/^    permissions:[ \t]*/, "", v); if (v != "") inl++; p = 1; next }
    p && /^[ \t]*$/ { next }
    p { match($0, /^ */); if (RLENGTH > 4) { x = $0; sub(/^ +/, "", x); items = items (items == "" ? "" : "; ") x; ni++; next } p = 0 }
    END { print np + 0, inl + 0, ni + 0, items }')
  if [ "$_sa_pm" != "1 0 1 issues: write" ]; then  # SA2
    _sa_pm=${_sa_pm#* }; _sa_pm=${_sa_pm#* }; _sa_pm=${_sa_pm#* }
    _gsh_fail "scheduled-anchor SA2 — the nightly-report permissions must be one block key holding exactly one line, 'issues: write' (every line deeper than permissions: is read; trailing comments are stripped first; found: ${_sa_pm:-none})"  # SA2
  fi  # SA2
  _sa_us=$(printf '%s\n' "$_sa_blk" | grep -Ec '(^|[^A-Za-z0-9_-])uses[[:space:]]*:' || :)
  _sa_rp=$(printf '%s\n' "$_sa_blk" | grep -Ec '(scripts|conformance|hooks)/|[.]claude/|(^|[^A-Za-z0-9_./-])(sh|bash|source|[.])[[:space:]]+[.]?/' || :)
  if [ "$_sa_us" != 0 ] || [ "$_sa_rp" != 0 ]; then  # SA3
    _gsh_fail "scheduled-anchor SA3 — nightly-report must use no action and run no repo script ($_sa_us uses: lines, $_sa_rp lines naming a repo path or running a relative path): it holds a write token and must run no repository code"  # SA3
  fi  # SA3
  _sa_if=$(printf '%s\n' "$_sa_blk" | grep -E '^    if[[:space:]]*:' || :)
  if [ "$_sa_if" != "    if: always() && github.event_name == 'schedule'" ]; then  # SA4
    _gsh_fail "scheduled-anchor SA4 — the nightly-report job-level if: must be exactly \"always() && github.event_name == 'schedule'\" (found: ${_sa_if:-none})"  # SA4
  fi  # SA4
  _sa_ids=$(sed 's/#.*//' "$_sa_wf" | awk '/^jobs:[ \t]*$/ { inj = 1; next } /^[^ \t]/ { inj = 0 } inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { j = $1; sub(/:$/, "", j); if (j != "nightly-report" && j != "ci-time-report") print j }' | sort)
  _sa_nd=$(printf '%s\n' "$_sa_blk" | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - [A-Za-z0-9_-]+[ \t]*$/ { print $2; next } n { n = 0 }' | sort)
  if [ "$_sa_ids" != "$_sa_nd" ]; then  # SA5
    _sa_ms=''; _sa_ex=''
    for _sa_x in $_sa_ids; do case " $(printf '%s' "$_sa_nd" | tr '\n' ' ') " in *" $_sa_x "*) : ;; *) _sa_ms="$_sa_ms $_sa_x" ;; esac; done  # SA5
    for _sa_x in $_sa_nd; do case " $(printf '%s' "$_sa_ids" | tr '\n' ' ') " in *" $_sa_x "*) : ;; *) _sa_ex="$_sa_ex $_sa_x" ;; esac; done  # SA5
    _gsh_fail "scheduled-anchor SA5 — nightly-report's needs: (a block list) must name every job id except nightly-report and ci-time-report, once each (missing:${_sa_ms:- none}; not a job or repeated:${_sa_ex:- none})"  # SA5
  fi  # SA5
  _sa_lit=$(printf '%s\n' "$_sa_blk" | sed -n 's/^          PR_SCOPED_JOBS: //p')
  _sa_ln=$(printf '%s\n' "$_sa_lit" | grep -c . || :)
  _sa_lw=$(printf '%s\n' $_sa_lit | sort | tr '\n' ' ')
  _sa_dw=$(sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' "$_sa_wf" | awk '/^jobs:[ \t]*$/ { inj = 1; next } /^[^ \t]/ { inj = 0 } inj && /^  [A-Za-z0-9_-]+:$/ { j = $1; sub(/:$/, "", j) } inj && /^    if: github[.]event_name == \047pull_request\047 [|][|] github[.]ref != \047refs\/heads\/main\047$/ { print j } inj && /^    if: needs[.]changes[.]outputs[.]records_only == \047true\047$/ { print j }' | sort | tr '\n' ' ')
  if [ "$_sa_ln" != 1 ] || [ -z "$_sa_dw" ] || [ "$_sa_lw" != "$_sa_dw" ]; then  # SA6
    _gsh_fail "scheduled-anchor SA6 — PR_SCOPED_JOBS (once, in nightly-report's env) must equal the jobs whose job-level if: is exactly the PR-scoped clause or exactly needs.changes.outputs.records_only == 'true' (literal: ${_sa_lw:-none}; derived: ${_sa_dw:-none})"  # SA6
  fi  # SA6
  _sa_sx=$(sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' "$_sa_wf" | awk '/^jobs:[ \t]*$/ { inj = 1; next } /^[^ \t]/ { inj = 0 } inj && /^  [A-Za-z0-9_-]+:$/ { j = $1; sub(/:$/, "", j) } inj && /^    if:/ && /pull_request/ && $0 != "    if: github.event_name == \047pull_request\047 || github.ref != \047refs/heads/main\047" { print j }' | sort | tr '\n' ' ')
  if [ -n "$_sa_sx" ]; then  # SA6
    _gsh_fail "scheduled-anchor SA6 — a job-level if: names pull_request but is not the exact two-clause form (the old one-clause form, a \${{ }} wrapping, quotes or a PR clause joined to another would skip on a non-main dispatch): job(s) ${_sa_sx}"  # SA6
  fi  # SA6
  _sa_xl=$(printf '%s\n' "$_sa_blk" | awk '
    /^(        |      - )run:/ { v = $0; sub(/^(        |      - )run:[ \t]*/, "", v); if (v ~ /^[|>]/) { blk = 1; next } if (v ~ /[$][{][{]/) print NR; next }
    blk { match($0, /^ */); if (RLENGTH >= 10) { if ($0 ~ /[$][{][{]/) print NR; next } blk = 0 }')
  _sa_tj=$(printf '%s\n' "$_sa_blk" | grep -Fc 'toJSON(needs)' || :)
  _sa_jq=$(printf '%s\n' "$_sa_blk" | grep -Fxc -- "$_SA_JQ" || :)
  _sa_gh=$(printf '%s\n' "$_sa_blk" | awk '{ gsub(/[(;&|`]/, " "); for (i = 1; i <= NF; i++) if ($i == "gh") print "gh " $(i + 1) " " $(i + 2) }' | sort -u | grep -Evx 'gh issue (list|create|comment)' || :)
  if [ -n "$_sa_xl" ] || [ "$_sa_tj" != 1 ] || ! printf '%s\n' "$_sa_blk" | grep -Fxq '          NEEDS_JSON: ${{ toJSON(needs) }}' || [ "$_sa_jq" != 1 ] || [ -n "$_sa_gh" ]; then  # SA7
    _gsh_fail "scheduled-anchor SA7 — nightly-report must hold no workflow expression in a run body (job line $(printf '%s' "$_sa_xl" | tr '\n' ' ')), toJSON(needs) once bound through env (found $_sa_tj), its jq line byte for byte (found $_sa_jq), and only gh issue list, create and comment (found: $(printf '%s' "$_sa_gh" | tr '\n' ';'))"  # SA7
  fi  # SA7
  _sa_ch=$(_sa_job "$_sa_wf" changes | awk -v p="$_SA_PUSH_LANE" -v f="$_SA_DOCS_FALSE" '$0 == p { np++; pl = NR } $0 == f && !df { df = NR } END { print np + 0, (df > 0 && pl > 0 && df < pl) ? 1 : 0 }')
  if [ "$_sa_ch" != "1 1" ]; then  # SA8
    _gsh_fail "scheduled-anchor SA8 — the changes job must enter its push-graded lane only on [ \"\$EVENT\" = \"push\" ] && [ \"\$GITHUB_REF\" = \"refs/heads/main\" ] (once, byte for byte) and write docs_only=false before it (found: $_sa_ch): on a schedule the lane must not run, or the full proof would skip"  # SA8
  fi  # SA8
  # SA6r limits, stated honestly: the records_only-write count is a text match on echo/printf lines, so a heredoc (cat >> "$GITHUB_OUTPUT" <<EOF), a { ...; } >> group or a reassigned ro= would escape it; the control behind it is the control-plane class and review.
  _sa_ro=$(_sa_job "$_sa_wf" changes | awk -v o="$_SA_NONPR_OPEN" -v f="$_SA_RO_FALSE" -v r="          echo \"\$ro\" >> \"\$GITHUB_OUTPUT\"" -v x="            exit 0" '
    $0 == o { no++; inb = 1; pv = $0; next }
    inb && $0 == "          fi" { inb = 0; ex = (pv == x) ? 1 : 0; pv = $0; next }
    index($0, "--records-only") { if (inb) ic++; else oc++ }
    inb && $0 == f { nf++ }
    $0 ~ /^ *(echo|printf) .*records_only.*GITHUB_OUTPUT/ { nw++ }
    $0 == r { if (inb) nri++; else nro++ }
    { pv = $0 }
    END { print no + 0, nf + 0, ic + 0, oc + 0, nw + 0, nro + 0, nri + 0, ex + 0 }')
  if [ "$_sa_ro" != "1 1 0 1 1 1 0 1" ]; then  # SA6r
    _gsh_fail "scheduled-anchor SA6r — the changes job must hold its non-PR branch (if [ \"\$EVENT\" != \"pull_request\" ] || [ -z \"\${PR:-}\" ]; then, once, byte for byte) writing records_only=false once, with no --records-only call inside it, that call once after it, no other records_only output write anywhere in the job, the echo of its result once after the branch and never inside it, and the branch's last line before its closing fi exactly 'exit 0' (found branch/false-writes/calls-inside/calls-after/records_only-writes/result-echo-after/result-echo-inside/exit-0: $_sa_ro): records-checks counts as PR-scoped for the scheduled run only while every non-PR event reads records_only=false"  # SA6r
  fi  # SA6r
  return 0
}

selftest() {
  _st_begin
  sf=0
  _unv_f=$d/unverified   # SWAS-577: the marker file of grep calls that could not answer (read by _st_end through _unv_end)
  : > "$_unv_f" || { echo "selftest FAIL: the UNVERIFIED marker file cannot be created ($_unv_f), so an unanswered grep could not be recorded"; sf=1; }
  mkdir -p "$d/scripts"
  # a stand-in kit script whose dispatch supports exactly: new-trace | span | --selftest
  printf '#!/bin/sh\ncase "${1:-}" in\n  --selftest) exit 0 ;;\n  new-trace) exit 0 ;;\n  span) exit 0 ;;\n  *) exit 2 ;;\nesac\n' > "$d/scripts/otel-trace.sh"

  # GOOD: every invoked subcommand exists in the dispatch
  printf 'jobs:\n  ci:\n    steps:\n      - run: |\n          sh scripts/otel-trace.sh new-trace\n          sh scripts/otel-trace.sh span --trace x\n' > "$d/good.yml"
  if check_kit_seams "$d/good.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: supported subcommands -> PASS"
  else echo "selftest FAIL: good fixture wrongly failed"; sf=1; fi

  # BAD (the K9 fixture): an unsupported subcommand must FAIL
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/otel-trace.sh --bogus\n' > "$d/bad.yml"
  if check_kit_seams "$d/bad.yml" "$d" >/dev/null 2>&1; then
    echo "selftest FAIL: unsupported subcommand NOT caught"; sf=1
  else echo "selftest PASS: unsupported subcommand -> FAIL"; fi

  # BAD: the invocation appears ONLY in a comment -> must not satisfy the lock (comment-strip)
  printf 'jobs:\n  ci:\n    steps:\n      - run: |\n          # sh scripts/otel-trace.sh --bogus\n          echo ok\n' > "$d/commented.yml"
  if check_kit_seams "$d/commented.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: commented-out invocation ignored"
  else echo "selftest FAIL: comment wrongly treated as live"; sf=1; fi

  # I1 KILL FIXTURE (the whole point of anchoring to the case arm): a stand-in whose USAGE STRING
  # names `new-trace` but whose dispatch has NO such arm. A predicate that greps the WHOLE target
  # script -- including a plain `grep -qF -- "$_sub"` substring match -- calls this resolved and the
  # check passes; only a predicate anchored to the arm itself catches it. Without this leg the
  # substring mutant SURVIVES and the lock is carried by a printf in a help message (CP-7 I1).
  mkdir -p "$d/usage/scripts"
  # It also carries an `if`-form dispatch for a DIFFERENT verb, so the if-form branch below is live
  # while this leg runs: proving that branch cannot be what lets a usage-string mention through.
  # Three decoys for `new-trace`, each killing a distinct predicate-loosening mutant:
  #   1. the usage string           -> kills the plain-substring mutant (round-1 I1)
  #   2. `new-trace() { :; }`       -> line-initial, so it kills a mutant that drops the `[)|]`
  #      arm terminator (a function definition is NOT a dispatch arm)
  #   3. `... then echo "try new-trace"` -> kills a mutant that relaxes _ifRE to `^\s*(el)?if.*sub`
  # The real dispatch offers ONLY `span` and `--selftest`; `new-trace` must stay UNRESOLVED.
  printf '#!/bin/sh\nnew-trace() { :; }\nif [ -n "${FOO:-}" ]; then echo "try new-trace"; fi\nif [ "${1:-}" = "span" ]; then exit 0; fi\ncase "${1:-}" in\n  --selftest) exit 0 ;;\n  "") printf "usage: otel-trace.sh new-trace | span --trace ID | --selftest\\n" >&2; exit 2 ;;\n  *) exit 2 ;;\nesac\n' > "$d/usage/scripts/otel-trace.sh"
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/otel-trace.sh new-trace\n' > "$d/usage/wf.yml"
  if check_kit_seams "$d/usage/wf.yml" "$d/usage" >/dev/null 2>&1; then
    echo "selftest FAIL: a verb named only in a usage string was counted as a resolved subcommand"; sf=1
  else echo "selftest PASS: usage-string mention does NOT resolve (predicate anchored to the case arm)"; fi

  # I2 FIXTURE (measured on the real tree): not every dispatch is a `case` arm. scripts/explain.sh
  # and scripts/adopter-export.sh dispatch --selftest with `if [ "${1:-}" = "--selftest" ]` while
  # carrying an UNRELATED inner `case "$1"` option loop. Judging only case arms calls those live,
  # working CI invocations unresolved -- a false FAIL, and worse than the check's other blind spots
  # because every one of those fails OPEN. This must PASS.
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/adopter-export.sh --selftest\n' > "$d/ifform.yml"
  printf '#!/bin/sh\nif [ "${1:-}" = "--selftest" ]; then exit 0; fi\nwhile [ $# -gt 0 ]; do\n  case "$1" in\n    --profile) shift 2 ;;\n    *) shift ;;\n  esac\ndone\nexit 0\n' > "$d/scripts/adopter-export.sh"
  if check_kit_seams "$d/ifform.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: if-form dispatch resolves (not only case arms)"
  else echo "selftest FAIL: if-form dispatch wrongly judged unresolved"; sf=1; fi

  # I2 FIXTURE: the first token after a script path is not always a subcommand. A bare file
  # descriptor from a redirection must not be judged as one -- this is legal shell and a blocking
  # gate may not reject it.
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/otel-trace.sh 2>/dev/null\n' > "$d/fd.yml"
  if check_kit_seams "$d/fd.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: redirection fd not judged a subcommand"
  else echo "selftest FAIL: redirection fd wrongly judged a subcommand"; sf=1; fi

  # I2 FIXTURE: a positional FILE argument is not a subcommand either. The extractor must see the
  # WHOLE token (`gp_spans.ndjson`) rather than truncating it to a plausible-looking word, or the
  # filter cannot tell a filename from a verb.
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/otlp-export.sh gp_spans.ndjson --dry-run\n' > "$d/fileArg.yml"
  printf '#!/bin/sh\nTRACE=""\nwhile [ $# -gt 0 ]; do\n  case "$1" in\n    --dry-run) shift ;;\n    *) TRACE="$1"; shift ;;\n  esac\ndone\nexit 0\n' > "$d/scripts/otlp-export.sh"
  if check_kit_seams "$d/fileArg.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: positional file argument not judged a subcommand"
  else echo "selftest FAIL: positional file argument wrongly judged a subcommand"; sf=1; fi

  # I2 FIXTURE: a script with no `$1` dispatch at all has nothing to resolve against, so its
  # positional argument must not be judged (`sh scripts/new-profile.sh teststack` is live today).
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh scripts/new-profile.sh teststack\n' > "$d/positional.yml"
  printf '#!/bin/sh\nname="${1:?need a name}"\nmkdir -p "profiles/$name"\nexit 0\n' > "$d/scripts/new-profile.sh"
  if check_kit_seams "$d/positional.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: non-dispatch script's positional arg not judged"
  else echo "selftest FAIL: non-dispatch script's positional arg wrongly judged"; sf=1; fi

  # VACUITY GUARD: a workflow with no kit-owned invocations passes, but must not be
  # how every real workflow passes -- the bad fixtures above prove the extractor has teeth.
  printf 'jobs:\n  ci:\n    steps:\n      - run: npm ci\n' > "$d/none.yml"
  if check_kit_seams "$d/none.yml" "$d" >/dev/null 2>&1; then
    echo "selftest PASS: no kit seams -> vacuously OK"
  else echo "selftest FAIL: seam-free workflow wrongly failed"; sf=1; fi

  # CONFORMANCE-SEAM legs (CP7R5-NINE-PROFILES): the ONE kit-owned seam every emitted pipeline shares is
  # `sh conformance/verify.sh --require` -- a `conformance/` path the extractor did not see, dispatched by
  # verify.sh via a bare `[ "$1" = --require ]` (and an `if [ "$1" = --selftest ]`), NEITHER a `case` arm.
  # This stub mirrors that exact dispatch shape, so a green here proves all three seams the real verify.sh
  # exercises: conformance/-path extraction, if/bare-[ dispatch detection, and bare-[ equality resolution.
  mkdir -p "$d/conformance"
  printf '#!/bin/sh\n[ "${1:-}" = "--require" ] && exit 0\nif [ "${1:-}" = "--selftest" ]; then exit 0; fi\nexit 2\n' > "$d/conformance/verify.sh"
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh conformance/verify.sh --require\n' > "$d/conf-good.yml"
  # --expect-seams=1: also proves the extractor now EXTRACTS the conformance seam (a still-blind extractor
  # yields zero matches and FAILs here with "ZERO kit-owned invocations") -- the load-bearing non-vacuity.
  if check_kit_seams "$d/conf-good.yml" "$d" 1 >/dev/null 2>&1; then
    echo "selftest PASS: conformance/ seam with a resolvable flag -> PASS (bare-[ dispatch resolved; extractor saw it)"
  else echo "selftest FAIL: real conformance/verify.sh --require wrongly unresolved or unseen"; sf=1; fi
  # The K9 mutant for the SHARED seam: a bogus flag (what a `--requires` typo would be) must FAIL.
  printf 'jobs:\n  ci:\n    steps:\n      - run: sh conformance/verify.sh --bogus\n' > "$d/conf-bad.yml"
  if check_kit_seams "$d/conf-bad.yml" "$d" >/dev/null 2>&1; then
    echo "selftest FAIL: unresolved conformance/ subcommand NOT caught (K9 class open on the shared seam)"; sf=1
  else echo "selftest PASS: unresolved conformance/ subcommand -> FAIL"; fi

  # MAIN-PATH leg (load-bearing): the four cases above call check_kit_seams DIRECTLY, which proves the
  # function but NOT the `|| exit 1` wiring in the main path. A slice that only tests the function can
  # ship a check whose result is never acted on. Drive one case through the real entry point.
  # The fixture carries all 8 gate ids so it cannot fail for the OTHER reason, and the assertion is on a
  # DISCRIMINATING message -- an exit code alone would also match the missing-gates failure.
  # NOTE the resolution root: invoked as `sh "$0"`, the child resolves _root to $(dirname "$0")/.. --
  # the REAL kit tree, not "$d". This leg therefore fails because the real scripts/otel-trace.sh has no
  # `--bogus` arm. It fails CLOSED (a checkout without a sibling scripts/ reports "did not act"), and
  # the non-vacuity harness runs mutants inside conformance/, so the sweep is unaffected.
  { for g in gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance; do
      printf '      - id: %s\n' "$g"; done
    printf '      - run: sh scripts/otel-trace.sh --bogus\n'; } > "$d/mainpath.yml"
  if _out=$(sh "$0" "$d/mainpath.yml" 2>&1); then _rc=0; else _rc=$?; fi
  if [ "$_rc" -ne 0 ] && _has "$_out" "does not resolve"; then
    echo "selftest PASS: main path acts on the seam failure"
  else
    echo "selftest FAIL: main path did not act on the seam failure (rc=$_rc): $_out"; sf=1
  fi

  # --expect-seams leg: an invocation the extractor CANNOT see (quoted script path -- named as
  # invisible in this file's own EXTRACTION ceiling) must PASS by default (stack-neutral: a seam-free
  # workflow is legitimately green) and FAIL under --expect-seams (a workflow declared to carry seams
  # that yields an empty match set has judged NOTHING). Without this leg, --expect-seams could be
  # inert and no other leg would notice.
  { for g in gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance; do
      printf '      - id: %s\n' "$g"; done
    printf '      - run: sh "scripts/otel-trace.sh" new-trace\n'; } > "$d/invisible.yml"
  if _o1=$(sh "$0" "$d/invisible.yml" 2>&1); then _r1=0; else _r1=$?; fi
  if _o2=$(sh "$0" "$d/invisible.yml" --expect-seams 2>&1); then _r2=0; else _r2=$?; fi
  if [ "$_r1" -eq 0 ] && [ "$_r2" -ne 0 ] && _has "$_o2" "ZERO kit-owned invocations"; then
    echo "selftest PASS: --expect-seams turns an empty match set into a failure"
  else
    echo "selftest FAIL: --expect-seams inert (default rc=$_r1, expect-seams rc=$_r2): $_o2"; sf=1
  fi

  # `J` must be emitted AFTER the filters, not before: a token rejected as a non-subcommand (here a
  # redirection fd) was never judged, so --expect-seams must still fire. The leg above uses a fixture
  # with zero EXTRACTED tokens, so it cannot see a `J` hoisted above the `continue` filters.
  { for g in gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance; do
      printf '      - id: %s\n' "$g"; done
    printf '      - run: sh scripts/otel-trace.sh 2>/dev/null\n'; } > "$d/fdonly.yml"
  if _o3=$(sh "$0" "$d/fdonly.yml" --expect-seams 2>&1); then _r3=0; else _r3=$?; fi
  if [ "$_r3" -ne 0 ] && _has "$_o3" "ZERO kit-owned invocations"; then
    echo "selftest PASS: a filtered-out token does not count as judged"
  else
    echo "selftest FAIL: filtered token counted as judged (rc=$_r3): $_o3"; sf=1
  fi
  _st_mark SEAMS

  # ── B7 legs (D-240805-2 executed): the OWN-TREE mode + the disposition artifact ─────────────────
  # The mode judges THE TREE'S OWN installed pipeline(s) — .github/workflows/ci.yml AND
  # .gitlab-ci.yml, every one present — against the 8 gate ids minus the tree's VALIDATED na
  # dispositions (conformance/gate-dispositions.txt). Fixtures are PURE FILE TREES (no git): the
  # mode reads markers + files only, so these legs are hermetic by construction (no identity, no
  # notes ref, no ambient repository state).
  ALLG="gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance"
  _ot_gh() { # <root> <marker:1|0> [ids...] — a GitHub-shaped pipeline at the root
    _og_r=$1; _og_m=$2; shift 2
    mkdir -p "$_og_r/.github/workflows"
    { if [ "$_og_m" = 1 ]; then printf '%s\n' '# kit-pipeline-origin: emitted'; fi
      printf 'jobs:\n  ci:\n    steps:\n'
      for _og_g in "$@"; do printf '      - id: %s\n' "$_og_g"; done
      printf '      - run: echo toolchain\n'
    } > "$_og_r/.github/workflows/ci.yml"
  }
  _ot_gl() { # <root> [ids...] — a GitLab-shaped pipeline (job keys at column 0)
    _ol_r=$1; shift
    { printf '%s\n' '# kit-pipeline-origin: emitted'
      for _ol_g in "$@"; do printf '%s:\n  script: [echo ok]\n' "$_ol_g"; done
    } > "$_ol_r/.gitlab-ci.yml"
  }
  _ot_case() { # <name> <root> <want-rc> <want-substr> <desc> — one own-tree run through the REAL entry point
    _oc_n=$1; _oc_r=$2; _oc_rc=$3; _oc_s=$4; _oc_d=$5
    if _oc_out=$(sh "$0" --own-tree "$_oc_r" 2>&1); then _oc_got=0; else _oc_got=$?; fi
    if [ "$_oc_got" = "$_oc_rc" ] && _has "$_oc_out" "$_oc_s"; then
      echo "selftest PASS: $_oc_n — $_oc_d"
    else
      echo "selftest FAIL: $_oc_n — $_oc_d (rc=$_oc_got want $_oc_rc, want text '$_oc_s'): $_oc_out"; sf=1
    fi
  }
  _ot_disp_kit() { # <root> — a D-240805-2-shaped disposition file: 3 apply + 5 na-with-reason
    mkdir -p "$1/conformance"
    { printf 'gate-secret-scan\tapply\tshipped\n'
      printf 'gate-test\tapply\tselftest battery\n'
      printf 'gate-lint\tapply\tshell lint\n'
      printf 'gate-type-check\tna\tPOSIX sh, no type system\n'
      printf 'gate-build\tna\tno build artifact\n'
      printf 'gate-dep-scan\tna\tno dependency manifest\n'
      printf 'gate-sbom\tna\tnothing to attest\n'
      printf 'gate-provenance\tna\tnothing to attest\n'
    } > "$1/conformance/gate-dispositions.txt"
  }

  # OT1 — all 8 ids on the tree's own EMITTED pipeline (incepted-adopter marker) -> green.
  mkdir -p "$d/ot1"; : > "$d/ot1/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086 # $ALLG is a deliberate word-list
  _ot_gh "$d/ot1" 1 $ALLG
  _ot_case OT1 "$d/ot1" 0 "OK: ci-gates --own-tree" "all 8 ids on the tree's own emitted pipeline -> green"

  # OT2 — THE SPINE AC VERBATIM: delete gate-sbom from an EMITTED pipeline -> RED naming it,
  # and (self-review finding 1) BOTH remedies are named AT THE POINT OF FAILURE.
  mkdir -p "$d/ot2"; : > "$d/ot2/ENGINEERING-PRINCIPLES.md"
  _ot_gh "$d/ot2" 1 gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-provenance
  _ot_case OT2 "$d/ot2" 1 "gate-sbom" "emitted pipeline missing gate-sbom -> RED naming it (spine AC)"
  if _o2=$(sh "$0" --own-tree "$d/ot2" 2>&1); then :; fi
  if _has "$_o2" "RESTORE the id" && _has "$_o2" "gate-dispositions.txt"; then
    echo "selftest PASS: OT2b — the FAIL names both remedies (restore the id / declare na-with-reason)"
  else
    echo "selftest FAIL: OT2b — the FAIL must name BOTH remedies at the point it fires (finding 1): $_o2"; sf=1
  fi

  # OT3 — a RAW pre-incept export (no marker, no pipeline) -> N/A, rc 0 (three-state zero-found).
  mkdir -p "$d/ot3"
  _ot_case OT3 "$d/ot3" 0 "N/A: ci-gates --own-tree" "raw export: no pipeline + no marker -> N/A"

  # OT4 — a KIT/incepted-marked tree with NO pipeline at all -> FAIL (fail-closed zero-found).
  mkdir -p "$d/ot4/docs"; : > "$d/ot4/docs/ROADMAP-KIT.md"
  _ot_case OT4 "$d/ot4" 1 "NO CI pipeline" "kit-marker tree with no pipeline -> FAIL"

  # OT5 — a GitLab-only adopter IS judged: all 8 job keys green; missing one -> RED naming it.
  mkdir -p "$d/ot5"; : > "$d/ot5/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gl "$d/ot5" $ALLG
  _ot_case OT5 "$d/ot5" 0 "OK: ci-gates --own-tree" "gitlab-only tree, all 8 job keys -> green"
  mkdir -p "$d/ot5b"; : > "$d/ot5b/ENGINEERING-PRINCIPLES.md"
  _ot_gl "$d/ot5b" gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-sbom gate-provenance
  _ot_case OT5b "$d/ot5b" 1 "gate-lint" "gitlab-only tree missing gate-lint -> RED (the platform IS judged)"

  # OT6 — BOTH pipelines present: EVERY one is judged; one bad -> RED (judge-all, no selection).
  mkdir -p "$d/ot6"; : > "$d/ot6/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/ot6" 1 $ALLG
  _ot_gl "$d/ot6" gate-lint gate-type-check gate-test gate-build gate-secret-scan gate-dep-scan gate-provenance
  _ot_case OT6 "$d/ot6" 1 ".gitlab-ci.yml" "both present, gitlab file missing an id -> RED (both judged)"

  # OT7 — a FOREIGN (unmarked) pipeline on an adopter tree missing ids -> the ADOPTER-OWNED
  # disclosed N/A, rc 0, with the remedies still named (the brownfield witness — the kit's own
  # artifact-gate-brownfield job runs verify.sh --require over exactly this shape; provenance
  # separates DRIFT from an UNMET DOCUMENTED MERGE OBLIGATION, verify-enforced-wired.sh's own axis).
  mkdir -p "$d/ot7"; : > "$d/ot7/ENGINEERING-PRINCIPLES.md"
  _ot_gh "$d/ot7" 0
  _ot_case OT7 "$d/ot7" 0 "ADOPTER-OWNED" "foreign unmarked pipeline -> disclosed N/A, not FAIL"
  if _o7=$(sh "$0" --own-tree "$d/ot7" 2>&1); then :; fi
  if _has "$_o7" "gate-dispositions.txt"; then
    echo "selftest PASS: OT7b — the disclosed N/A still names the disposition remedy"
  else
    echo "selftest FAIL: OT7b — the ADOPTER-OWNED N/A must still name the remedies: $_o7"; sf=1
  fi

  # OT8 — a VALID disposition file NARROWS the required set to its apply lines; deleting an APPLY
  # id from the pipeline still REDs (the disposition never exempts an apply gate).
  mkdir -p "$d/ot8"; : > "$d/ot8/ENGINEERING-PRINCIPLES.md"; _ot_disp_kit "$d/ot8"
  _ot_gh "$d/ot8" 1 gate-secret-scan gate-test gate-lint
  _ot_case OT8 "$d/ot8" 0 "OK: ci-gates --own-tree" "3-apply/5-na disposition + the 3 apply ids -> green"
  mkdir -p "$d/ot8b"; : > "$d/ot8b/ENGINEERING-PRINCIPLES.md"; _ot_disp_kit "$d/ot8b"
  _ot_gh "$d/ot8b" 1 gate-secret-scan gate-lint
  _ot_case OT8b "$d/ot8b" 1 "gate-test" "disposition present, an APPLY id deleted -> RED naming it"

  # OT9 — a reasonless `na` is a SILENT WIDENING and must FAIL LOUD naming the line.
  mkdir -p "$d/ot9/conformance"; : > "$d/ot9/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/ot9" 1 $ALLG
  { printf 'gate-secret-scan\tapply\tshipped\n'; printf 'gate-test\tapply\tbattery\n'
    printf 'gate-lint\tapply\tlint\n';           printf 'gate-type-check\tna\treason\n'
    printf 'gate-build\tna\n';                   printf 'gate-dep-scan\tna\treason\n'
    printf 'gate-sbom\tna\treason\n';            printf 'gate-provenance\tna\treason\n'
  } > "$d/ot9/conformance/gate-dispositions.txt"
  _ot_case OT9 "$d/ot9" 1 "non-empty reason" "reasonless na -> FAIL naming the line"

  # OT9b — a WHITESPACE-ONLY `na` reason is the SAME silent widening and must FAIL naming the
  # line (reviewer LOW-3: without the trim, `na<TAB>   ` slips the lock OT9 witnesses — the
  # security seat's trailing-TAB-empty variant already reds via the same test; both stay green).
  mkdir -p "$d/ot9b/conformance"; : > "$d/ot9b/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/ot9b" 1 $ALLG
  { printf 'gate-secret-scan\tapply\tshipped\n'; printf 'gate-test\tapply\tbattery\n'
    printf 'gate-lint\tapply\tlint\n';           printf 'gate-type-check\tna\treason\n'
    printf 'gate-build\tna\t   \n';              printf 'gate-dep-scan\tna\treason\n'
    printf 'gate-sbom\tna\treason\n';            printf 'gate-provenance\tna\treason\n'
  } > "$d/ot9b/conformance/gate-dispositions.txt"
  _ot_case OT9b "$d/ot9b" 1 "whitespace-only counts as empty" "whitespace-only na reason -> FAIL naming the line"

  # OT10 — a DUPLICATE id must FAIL naming the line (exactly-once is the contract).
  mkdir -p "$d/ot10"; : > "$d/ot10/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/ot10" 1 $ALLG
  _ot_disp_kit "$d/ot10"; printf 'gate-lint\tapply\tagain\n' >> "$d/ot10/conformance/gate-dispositions.txt"
  _ot_case OT10 "$d/ot10" 1 "more than once" "duplicate id line -> FAIL naming it"

  # OT11 — a MISSING id must FAIL (an absent line is an UNDECIDED gate, not an exemption).
  mkdir -p "$d/ot11/conformance"; : > "$d/ot11/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/ot11" 1 $ALLG
  grep -v '^gate-provenance' "$d/ot10/conformance/gate-dispositions.txt" | grep -v 'again' \
    > "$d/ot11/conformance/gate-dispositions.txt"
  _ot_case OT11 "$d/ot11" 1 "missing an entry for gate-provenance" "missing id line -> FAIL naming it"

  # OT12 — THE LOUD ZERO (self-review finding 5): all 8 dispositioned na is NEVER a bare green —
  # the OK line must say the pipeline is judged against NOTHING and list the set. A bare OK here
  # is a leg failure.
  mkdir -p "$d/ot12/conformance"; : > "$d/ot12/ENGINEERING-PRINCIPLES.md"
  _ot_gh "$d/ot12" 1
  { for _g12 in $ALLG; do printf '%s\tna\tdecided elsewhere\n' "$_g12"; done
  } > "$d/ot12/conformance/gate-dispositions.txt"
  _ot_case OT12 "$d/ot12" 0 "judged against NOTHING" "all-8-na disposition -> LOUD zero, never a bare green"
  _st_mark OT

  # ── SWAS-554 (YF) legs: the structural refusal (check_yaml_forms). One mutant per refused form (design §4), the allowed forms (§5), the provenance split (§6), the folded fixes (§7a). ──
  # Every mutant is the clean 9-line base plus the mutant lines (line 10 on), so the base passing (YF-base) is what makes each FAIL attributable to the refusal.
  _yf_q="'"
  _yf_head='name: base\non:\n  push:\n    branches: [main]\njobs:\n  build:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo a\n'
  mkdir -p "$d/yf"
  _yf_mk() { # <file> <printf format of the lines appended to the clean base>; octal escapes only, so no banned byte sits in this source
    # shellcheck disable=SC2059
    { printf -- "$_yf_head"; printf -- "$2"; } > "$1"
  }
  _yf_m() { # <id> <line> <form> <K|B> <printf format> — kit mode must FAIL naming file:line: form; adopter mode discloses it (B) or does not judge it (K)
    _ym_f="$d/yf/m$1.yml"; _yf_mk "$_ym_f" "$5"
    if _ym_o=$(check_yaml_forms "$_ym_f" kit); then _ym_rc=0; else _ym_rc=1; fi
    if _ym_a=$(check_yaml_forms "$_ym_f" adopter); then _ym_arc=0; else _ym_arc=1; fi
    _ym_ok=0
    if [ "$4" = B ]; then _has "$_ym_a" "N/A (ADOPTER-OWNED): $_ym_f:$2: $3" && _ym_ok=1; else [ -z "$_ym_a" ] && _ym_ok=1; fi
    if [ "$_ym_rc" = 1 ] && _has "$_ym_o" "FAIL: $_ym_f:$2: $3" && [ "$_ym_arc" = 0 ] && [ "$_ym_ok" = 1 ]; then
      echo "selftest PASS: YF$1 — $3 (line $2): FAIL in kit mode, mode $4 in adopter mode"
    else
      echo "selftest FAIL: YF$1 — $3 (line $2) (kit rc=$_ym_rc, adopter rc=$_ym_arc, mode $4): kit [$_ym_o] adopter [$_ym_a]"; sf=1
    fi
  }
  _yf_ok() { # <name> <desc> <printf format appended to the base> — clean (no line at all) in both modes
    _yo_f="$d/yf/ok$1.yml"; _yf_mk "$_yo_f" "$3"; _yo_bad=""
    for _yo_m in kit adopter; do
      if _yo_o=$(check_yaml_forms "$_yo_f" "$_yo_m") && [ -z "$_yo_o" ]; then :; else _yo_bad="$_yo_bad ${_yo_m}[$_yo_o]"; fi
    done
    if [ -z "$_yo_bad" ]; then echo "selftest PASS: YF-$1 — $2"; else echo "selftest FAIL: YF-$1 — $2:$_yo_bad"; sf=1; fi
  }
  _yf_ok base "the clean 9-line base is clean in both modes" ''
  _yf_m 1 10 "a flow mapping at a node start" B '      - {uses: actions/checkout@main}\n'
  _yf_m 2 10 "a flow mapping as a value" B '    permissions: {contents: write}\n'
  _yf_m 3 10 "flow sequence holding a flow mapping" B '    x: [{run: id}]\n'
  _yf_m 4 10 "flow sequence holding a bracket" K '    needs: [[a], b]\n'
  _yf_m 5 10 "flow sequence holding an anchor" B '    x: [&s a]\n'
  _yf_m 6 10 "flow sequence holding an alias" B '    x: [*s]\n'
  _yf_m 7 10 "flow sequence holding a quote that is not a closed simple item" K "    branches: [${_yf_q}a, b${_yf_q}]\n"
  _yf_m 8 10 "flow sequence holding a colon in a plain item" K '    ports: [5432:5432]\n'
  _yf_m 9 10 "flow sequence that does not close on its line" K '    branches: [main,\n'
  _yf_m 10 10 "a quoted key" K '      - "uses": actions/checkout@v4\n'
  _yf_m 11 10 "a quoted on that is not in column 0" K '  "on": x\n'
  _yf_m 12 10 "a space before a key colon" K '    x : ubuntu-24.04\n'
  _yf_m 13 10 "an explicit ? key" B '    ? runs-on\n'
  _yf_m 14 10 "an anchor on a value" B '    x: &r ubuntu-24.04\n'
  _yf_m 15 10 "an anchor on a sequence item" B '      - &s\n'
  _yf_m 16 10 "an alias as a value" B '    x: *r\n'
  _yf_m 17 10 "an alias as a sequence item" B '      - *s\n'
  _yf_m 18 10 "a merge key" B '    <<: *defaults\n'
  _yf_m 19 10 "a tag on a value" B '        if: !cancelled()\n'
  _yf_m 20 10 "a tag on a sequence item" B '      - !!map {}\n'
  _yf_m 21 10 "a directive" B '%%YAML 1.2\n'
  _yf_m 22 10 "a second document or a document marker that is not first" B '---\n'
  _yf_m 23 10 "a document-end marker" B '...\n'
  _yf_m 24 10 "a repeated key" B '    runs-on: ubuntu-24.04\n'
  _yf_m 25 10 "a repeated on (through the quoted spelling)" B '"on": x\n'
  _yf_m 26 10 "an explicit indentation indicator" B '      - run: |2\n          echo a\n'
  _yf_m 27 10 "a tab in indentation" K '\011runs-on: x\n'
  _yf_m 28 10 "a CR inside a line (a YAML parser ends the line there)" B '      - run: echo a\015      shell: x\n'
  _yf_m 29 10 "an expression the reader cannot bound (\${{ with no }})" K '    if: ${{ a\n'
  _yf_m 30 12 "an ambiguous dedent inside a block scalar" K '      - run: |\n            a\n          b\n'
  # YF31: the body-end differential. A `- run:` literal block (key column 8), then `shell:` at column 8: it is a key of the step (the BRMA rule li > ri reads it as body), so a second `shell:` reds.
  _yf_m 31 13 "a repeated key" B '      - run: |\n          echo a\n        shell: bash {0}\n        shell: bash {0}\n'
  _yf_ok 31ctl "YF31 control: one shell: key right after the body is clean (the repeat above is the only red)" '      - run: |\n          echo a\n        shell: bash {0}\n'
  _yf_m 31b 10 "a dash followed by more than one space or a tab (the key sits at another column)" B '      -   run: echo a\n'
  _yf_m 32a 10 "a line shape the reader cannot classify" K '    @x: y\n'
  _yf_m 32b 10 "a quoted scalar that does not close on its line" K '    note: "abc\n'
  _yf_m 32c 10 "a nested sequence item" K '      - - a\n'
  _yf_m 33 10 "\`\${{\` inside a flow sequence (it parses as a flow mapping)" B '    needs: [${{ x }}]\n'
  _yf_m 34 10 "a refused first character in a flow item" B '    x: [? a]\n'
  _yf_m 35 10 "a colon glued to its key is not a key (an unclassifiable line)" K '    runs-on:x\n'
  # the allowed forms (design §5), each clean in both modes
  _yf_ok flow "flow sequences of plain scalars, [] and a needs list" '    types: [opened, synchronize, reopened, ready_for_review]\n    empty: []\n    needs: [a, b]\n'
  _yf_ok qseq "quoted flow items: ports: ['5432:5432'] and several closed items (Q2)" "    ports: [${_yf_q}5432:5432${_yf_q}]\n    paths: [${_yf_q}profiles/go/**${_yf_q}, \"docs/*.md\", ${_yf_q}a_b.c-d${_yf_q}]\n"
  _yf_ok plain "plain values with indicators mid-way, expressions with quotes, braces, && and ||, a value glued to a colon" "    path: ~/.m2/repository\n    severity: HIGH,CRITICAL\n    components: clippy, rustfmt\n    tags: \${{ a }}:\${{ b }}\n    image: a:b\n    when: \${{ a == format(${_yf_q}r/{0}${_yf_q}, b) && !c || d }}\n    cmd: echo \"x\" >> \$GITHUB_ENV\n    cron: ${_yf_q}23 5 * * 1${_yf_q}  # c\n    empty: ''  # c\n    n: \"RATIFY — x\"\n"
  _yf_ok blocks "all six block headers under any key, hostile text inside, and a bare - | item" '    a: |\n      uses: {x} & *b ? - [ ] a: b\n    b: |-\n      x\n    c: |+\n      y\n    d: >\n      z\n    e: >-\n      w\n    f: >+\n      v\n    g:\n      - |\n        text: {\n'
  _yf_ok comments "blank lines, whole-line comments at any indent, trailing comments" '\n# c\n      # c\n    note: a # c\n'
  printf -- '---\n' > "$d/yf/doc1.yml"; printf -- "$_yf_head" >> "$d/yf/doc1.yml"
  printf -- '"on":\n  push:\n    branches: [main]\n'"'"'x'"'"': 1\n' > "$d/yf/onq.yml"
  if _yo_a=$(check_yaml_forms "$d/yf/doc1.yml" kit); then _yo_arc=0; else _yo_arc=1; fi
  if _yo_b=$(check_yaml_forms "$d/yf/onq.yml" kit); then _yo_brc=0; else _yo_brc=1; fi
  if [ "$_yo_arc" = 0 ] && [ -z "$_yo_a" ] && [ "$_yo_brc" = 1 ] && _has "$_yo_b" "onq.yml:4: a quoted key" && ! _has "$_yo_b" "onq.yml:1:"; then
    echo "selftest PASS: YF-doc — one leading --- and a quoted \"on\" at column 0 pass; another quoted column-0 key reds on its own line"
  else
    echo "selftest FAIL: YF-doc — leading --- or quoted on mishandled: [$_yo_a] [$_yo_b]"; sf=1
  fi
  awk '{ printf "%s\015\n", $0 }' "$d/yf/okbase.yml" > "$d/yf/crlf.yml"
  if _yo_a=$(check_yaml_forms "$d/yf/crlf.yml" kit) && _yo_b=$(check_yaml_forms "$d/yf/crlf.yml" adopter) && [ -z "$_yo_a$_yo_b" ]; then
    echo "selftest PASS: YF-crlf — a trailing CR (CRLF file) passes in both modes"
  else echo "selftest FAIL: YF-crlf — a CRLF file was refused: [$_yo_a] [$_yo_b]"; sf=1; fi
  # the real files: every profile ci.yml is clean in kit mode; a copy with a directive appended reds on its appended line
  _yf_root=$(dirname "$0")/..; _yf_n=0; _yf_first=""
  if [ ! -f "$_yf_root/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: YF-real — the real-profile sweep is a kit-tree leg (no docs/ROADMAP-KIT.md here)"
  else
  for _yf_p in "$_yf_root"/profiles/*/ci.yml; do
    [ -f "$_yf_p" ] || continue
    _yf_n=$((_yf_n + 1)); [ -n "$_yf_first" ] || _yf_first=$_yf_p
    if _yo_o=$(check_yaml_forms "$_yf_p" kit); then :; else echo "selftest FAIL: YF-real — $_yf_p is refused: $_yo_o"; sf=1; fi
  done
  if [ "$_yf_n" -gt 0 ]; then
    echo "selftest PASS: YF-real — $_yf_n profile ci.yml file(s) read, none refused"
    { cat "$_yf_first"; printf '%%YAML 1.2\n'; } > "$d/yf/real.yml"
    _yf_rl=$(($(wc -l < "$_yf_first") + 1))
    if _yo_o=$(check_yaml_forms "$d/yf/real.yml" kit); then echo "selftest FAIL: YF-real — a real profile copy with a directive appended was not refused"; sf=1
    elif _has "$_yo_o" "$d/yf/real.yml:$_yf_rl: a directive"; then echo "selftest PASS: YF-real — a real profile copy with a directive appended reds on its line ($_yf_rl)"
    else echo "selftest FAIL: YF-real — the directive was refused without naming line $_yf_rl: $_yo_o"; sf=1; fi
  elif [ -d "$_yf_root/profiles" ]; then echo "selftest FAIL: YF-real — profiles/ exists but no profile ci.yml was read (a glob that read nothing must not pass)"; sf=1
  fi
  fi
  # liveness: a kit tree with no workflow file is a FAIL, never a pass on nothing
  mkdir -p "$d/yfempty/.github/workflows"
  if _yo_o=$(check_yaml_forms_tree "$d/yfempty" kit); then echo "selftest FAIL: YF-live — a tree with no workflow file passed"; sf=1
  elif _has "$_yo_o" "yaml-forms liveness"; then echo "selftest PASS: YF-live — zero workflow files read is a FAIL"
  else echo "selftest FAIL: YF-live — wrong message: $_yo_o"; sf=1; fi
  # the provenance split (design §6), through the real --own-tree entry point on adopter trees
  _yf_at() { # <name> <marker:1|0> <printf format appended to ci.yml> <want-rc> <want text> <desc>
    mkdir -p "$d/yfa$1"; : > "$d/yfa$1/ENGINEERING-PRINCIPLES.md"
    # shellcheck disable=SC2086
    _ot_gh "$d/yfa$1" "$2" $ALLG
    # shellcheck disable=SC2059
    printf -- "$3" >> "$d/yfa$1/.github/workflows/ci.yml"
    _ot_case "YF-$1" "$d/yfa$1" "$4" "$5" "$6"
  }
  _yf_at emitq 1 '    runs-on : x\n' 1 "a space before a key colon" "an EMITTED file takes the whole list (a spaced key reds)"
  _yf_at ownedq 0 '    runs-on : x\n' 0 "OK: ci-gates --own-tree" "an ADOPTER-OWNED file is not judged on a kit-only form (a spaced key passes)"
  _yf_at emittab 1 '\011x: y\n' 1 "a tab in indentation" "an EMITTED file: a tab in indentation reds"
  _yf_at emitun 1 '    @x: y\n' 1 "a line shape the reader cannot classify" "an EMITTED file: an unclassifiable line reds"
  _yf_at emitanc 1 '    x: &r a\n' 1 "an anchor on a value" "an EMITTED file: an anchor reds"
  _yf_at ownedanc 0 '    x: &r a\n' 0 "N/A (ADOPTER-OWNED)" "an ADOPTER-OWNED anchor is disclosed, not a red"
  _yf_at ownedanc2 0 '    x: &r a\n' 0 "an anchor on a value" "the disclosure names the form"
  _yf_at ownedcr 0 '    x: a\015    y: b\n' 1 "(0d)" "an ADOPTER-OWNED file: a CR inside a line reds (RES-1)"
  _yf_at ownednel 0 '    x: a\302\205    y: b\n' 1 "NEL" "an ADOPTER-OWNED file: a NEL byte reds (RES-1)"
  mkdir -p "$d/yfacrlf"; : > "$d/yfacrlf/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086
  _ot_gh "$d/yfacrlf" 0 $ALLG
  awk '{ printf "%s\015\n", $0 }' "$d/yfacrlf/.github/workflows/ci.yml" > "$d/yfacrlf/ci.crlf" && mv "$d/yfacrlf/ci.crlf" "$d/yfacrlf/.github/workflows/ci.yml"
  _ot_case YF-crlftree "$d/yfacrlf" 0 "OK: ci-gates --own-tree" "an adopter tree with a CRLF workflow passes (a trailing CR is a line ending)"
  # the folded cards, through --own-tree on a kit-marked scratch tree: the spelling reds at the structural refusal, ahead of the lock it evaded
  _yf_kt() { # <name> <ci.yml|other.yml> <printf format appended> <want text> <desc>
    mkdir -p "$d/yfk$1/docs"; : > "$d/yfk$1/docs/ROADMAP-KIT.md"
    # shellcheck disable=SC2086
    _ot_gh "$d/yfk$1" 0 $ALLG
    if [ "$2" = other.yml ]; then printf 'jobs:\n  a:\n' > "$d/yfk$1/.github/workflows/other.yml"; fi
    # shellcheck disable=SC2059
    printf -- "$3" >> "$d/yfk$1/.github/workflows/$2"
    _ot_case "YF-$1" "$d/yfk$1" 1 "$4" "$5"
  }
  _yf_kt c1q ci.yml '"env":\n  X: ${{ secrets.T }}\n' "a quoted key" "C-1: a quoted top-level env: holding a token reds at the structural refusal"
  _yf_kt c1s ci.yml 'env :\n  X: ${{ secrets.T }}\n' "a space before a key colon" "C-1: a spaced top-level env : reds"
  _yf_kt c2q other.yml '    "runs-on": self-hosted\n' "a quoted key" "C-2: a quoted runs-on in a non-ci.yml workflow reds"
  _yf_kt c2s other.yml '    runs-on : self-hosted\n' "a space before a key colon" "C-2: a spaced runs-on in a non-ci.yml workflow reds"
  _yf_kt c3p ci.yml '    "permissions": {contents: write}\n' "a quoted key" "C-3: a quoted permissions: reds"
  _yf_kt c3u ci.yml '      - "uses": actions/checkout@v4\n' "a quoted key" "C-3: a quoted - uses: reds"
  _yf_kt c6 ci.yml '    needs: [*lbl]\n' "flow sequence holding an alias" "C-6: a flow-sequence alias reds"
  _yf_kt q422a ci.yml '"env":\n  PATH: x\n' "a quoted key" "422: a quoted env: holding PATH reds structurally"
  _yf_kt q422b ci.yml 'env: {PATH: x}\n' "a flow mapping as a value" "422: env: {PATH: x} reds structurally"
  # S1/S2: the semantic fixes in the runner-switch facts reader (_rs_facts), a moved job named cf-claims
  _yf_tk() { # <name> <TK expected:1|0> <printf format of the step lines> <desc>
    printf 'jobs:\n  cf-claims:\n    runs-on: ubuntu-24.04\n    steps:\n' > "$d/yf/tk$1.yml"
    # shellcheck disable=SC2059
    printf -- "$3" >> "$d/yf/tk$1.yml"
    _yk_n=$(_rs_facts "$d/yf/tk$1.yml" | awk '$1 == "TK" { n++ } END { print n + 0 }')
    if { [ "$2" = 1 ] && [ "$_yk_n" -gt 0 ]; } || { [ "$2" = 0 ] && [ "$_yk_n" = 0 ]; }; then echo "selftest PASS: YF-$1 — $4"; else echo "selftest FAIL: YF-$1 — $4 (TK facts: $_yk_n, want presence $2)"; sf=1; fi
  }
  _yf_tk s1a 1 '      - run: echo ${{ toJSON( secrets ) }}\n' "S1: toJSON( secrets ) with spaces is a token in a moved job"
  _yf_tk s1b 1 "      - run: echo \${{ github[ ${_yf_q}token${_yf_q} ] }}\n" "S1: github[ 'token' ] with spaces is a token"
  _yf_tk s1c 1 '      - run: echo ${{ toJSON(github) }}\n' "S1: toJSON(github) is a token"
  _yf_tk s1d 1 '      - run: echo ${{ secrets }}\n' 'S1: a bare ${{ secrets }} is a token'
  _yf_tk s1n 0 '      # the secrets and github are only named in this comment\n      - run: echo ${{ github.event_name }} ${{ github.run_id }}\n' "S1 negative: github.event_name, github.run_id and a comment naming secrets stay green"
  _yf_tc() { # <name> <CO value> <printf format> <desc>
    printf 'jobs:\n  cf-claims:\n    runs-on: ubuntu-24.04\n    steps:\n' > "$d/yf/co$1.yml"
    # shellcheck disable=SC2059
    printf -- "$3" >> "$d/yf/co$1.yml"
    _yk_c=$(_rs_facts "$d/yf/co$1.yml" | awk '$1 == "CO" { print $3 }')
    if [ "$_yk_c" = "$2" ]; then echo "selftest PASS: YF-$1 — $4"; else echo "selftest FAIL: YF-$1 — $4 (CO fact [$_yk_c], want $2)"; sf=1; fi
  }
  _yf_tc s2a persisted '      - uses: Actions/Checkout@1111111111111111111111111111111111111111\n' "S2: a case-variant Actions/Checkout@ without persist-credentials: false is a checkout step (persisted)"
  _yf_tc s2b false '      - uses: Actions/Checkout@1111111111111111111111111111111111111111\n        with:\n          persist-credentials: false\n' "S2: the same checkout with persist-credentials: false reads false"
  # S3: the H2 lock refuses ANY workflow-level env: key, on a copy of the live ci.yml (only where the live file carries the H2 job)
  _yf_live="$_yf_root/.github/workflows/ci.yml"
  if [ -f "$_yf_root/docs/ROADMAP-KIT.md" ] && [ -f "$_yf_live" ] && check_h2_defer_step "$_yf_live" >/dev/null 2>&1; then
    awk '/^jobs:/ && !done { print "env:"; print "  FOO: bar"; done = 1 } { print }' "$_yf_live" > "$d/yf/s3.yml"
    if _yo_o=$(check_h2_defer_step "$d/yf/s3.yml" 2>&1); then echo "selftest FAIL: YF-s3 — a bare workflow-level env: with a harmless key was not refused by the H2 lock"; sf=1
    elif _has "$_yo_o" "no workflow-level env: key is allowed at all"; then echo "selftest PASS: YF-s3 — S3: the H2 lock refuses a workflow-level env: whatever it holds (the live ci.yml alone is clean)"
    else echo "selftest FAIL: YF-s3 — the H2 lock refused it for another reason: $_yo_o"; sf=1; fi
  elif [ -f "$_yf_root/docs/ROADMAP-KIT.md" ]; then
    echo "selftest FAIL: YF-s3 — this is a kit tree, but the live ci.yml is missing or the H2 lock refuses it unmutated, so S3 is untested (R6)"; sf=1
  else echo "selftest SKIP: YF-s3 — not a kit tree (no live ci.yml with the H2 job)"
  fi

  # ── SWAS-554 fix pass 3 (review R1-R11, security S1-S9): each mutant reds; each named control stays clean ──
  # S1: a document marker line carries nothing but an optional comment (a flow mapping after --- hid a whole workflow from the line reader)
  _yf_m 36 10 "content on a document-marker line" B '--- {on: push, jobs: {a: {runs-on: self-hosted, steps: [{"u\\x73es": evil/a@main}]}}}\n'
  _yf_m 36b 10 "content on a document-marker line" B '--- !!map\n'
  _yf_m 36c 10 "content on a document-marker line" B '--- &a\n'
  _yf_m 36d 10 "content on a document-marker line" B '... x\n'
  printf -- '--- # a comment\n' > "$d/yf/doc2.yml"; printf -- "$_yf_head" >> "$d/yf/doc2.yml"
  printf -- '--- {on: push}\n' > "$d/yf/doc3.yml"; printf -- "$_yf_head" >> "$d/yf/doc3.yml"
  if _yo_a=$(check_yaml_forms "$d/yf/doc2.yml" kit) && [ -z "$_yo_a" ]; then _yo_arc=0; else _yo_arc=1; fi
  if _yo_b=$(check_yaml_forms "$d/yf/doc3.yml" kit); then _yo_brc=0; else _yo_brc=1; fi
  if [ "$_yo_arc" = 0 ] && [ "$_yo_brc" = 1 ] && _has "$_yo_b" "doc3.yml:1: content on a document-marker line"; then echo "selftest PASS: YF36e — a first '--- # comment' marker is clean while a first '--- {on: push}' is refused (the marker rule is not just 'later markers')"
  else echo "selftest FAIL: YF36e — first-line marker mishandled: [$_yo_a] [$_yo_b]"; sf=1; fi
  # S2: a deeper line after a non-empty scalar is YAML's continuation of it
  _yf_m 37 11 "a continuation of a multi-line scalar" B '    note: sh conformance/x.sh\n      - x || true\n'
  _yf_m 37b 12 "a continuation of a multi-line scalar" B '    list:\n      - a\n        b\n'
  _yf_ok 37ctl "S2 control: a key with an empty value followed by a deeper line is a nested block, not a continuation" '    note:\n      - x\n'
  # R2 (S3): spans are bounded by the next }} and so may hold a single } (moved job cf-claims)
  _yf_tk s1e 1 "      - run: echo \${{ format(${_yf_q}{0}${_yf_q}, github) }}\n" 'S3: ${{ format('"'"'{0}'"'"', github) }} (a brace inside the span) is a token'
  _yf_tk s1f 1 "      - run: echo \${{ format(${_yf_q}{0}${_yf_q}, toJSON( secrets )) }}\n" 'S3: format with toJSON( secrets ) inside is a token'
  _yf_tk s1g 1 "      - run: echo \${{ format(${_yf_q}{0}${_yf_q}, toJSON(github)) }}\n" 'S3: format with toJSON(github) inside is a token'
  _yf_tk s1h 1 "      - run: echo \${{ github[format(${_yf_q}{0}oken${_yf_q}, ${_yf_q}t${_yf_q})] }}\n" 'S3: github[format(...)] is a token'
  # F1 (fail closed): a quoted }} inside the expression does not end the reading; s1k is the negative (no bare github, text after the span)
  _yf_tk s1i 1 "      - run: echo \${{ format(${_yf_q}}}${_yf_q}, toJSON(github)) }}\n" 'F1: format with a quoted }} then toJSON(github) is a token'
  _yf_tk s1j 1 "      - run: echo \${{ format(${_yf_q}}}${_yf_q}, toJSON( secrets )) }}\n" 'F1: format with a quoted }} then toJSON( secrets ) is a token'
  _yf_tk s1k 0 '      - run: echo ${{ github.event_name }} done\n' 'F1 negative: github.event_name then plain text, no bare github, is not a token'
  # automated security review of 76232e02: the expression reader cuts no comment (a # in a quoted string, or a second expression after a comment)
  _yf_tk s1l 1 "      - run: echo \${{ format(${_yf_q} #${_yf_q}, toJSON( secrets )) }}\n" 'F1b: a quoted # inside the expression does not hide toJSON( secrets )'
  _yf_tk s1m 1 '      - run: echo ${{ inputs.a }} # ${{ toJSON(github) }}\n' 'F1b: an expression after a # comment is still read'
  # F3: a root flow collection after --- # c: refused in kit mode, disclosed in adopter mode
  printf -- '--- # c\n{on: push}\n' > "$d/yf/root.yml"
  if _yo_k=$(check_yaml_forms "$d/yf/root.yml" kit); then _yo_krc=0; else _yo_krc=1; fi
  _yo_a=$(check_yaml_forms "$d/yf/root.yml" adopter) || :
  if [ "$_yo_krc" = 1 ] && _has "$_yo_k" "root.yml:2: a flow mapping at a node start" && _has "$_yo_a" "N/A (ADOPTER-OWNED): $d/yf/root.yml:2: a flow mapping at a node start"; then echo "selftest PASS: YF53 — a root flow mapping after a leading marker reds in kit mode and is disclosed in adopter mode"
  else echo "selftest FAIL: YF53 — root flow mapping: kit [$_yo_k] adopter [$_yo_a]"; sf=1; fi
  # S7: the quoted key is the exact closed span
  _yf_m 38 10 "a quoted key" K "\"on${_yf_q}x\": y\n"
  _yf_m 39 10 "a repeated key" B 'on: x\n'
  # R3 (S8): adopter mode discloses the both-mode form on a line the kit-only shapes used to hide it behind (kit mode names the same forms)
  _yf_m 40 10 "an anchor on a value" B '    &a key: v\n'
  _yf_m 41 10 "an alias as a value" B '    *u : v\n'
  _yf_m 42 10 "a tag on a value" B '    !t key: v\n'
  _yf_a() { # <id> <line> <form> <printf format> — adopter mode must DISCLOSE the form (kit mode refuses the line too, for a kit-only reason)
    _ya_f="$d/yf/a$1.yml"; _yf_mk "$_ya_f" "$4"
    if _ya_o=$(check_yaml_forms "$_ya_f" adopter) && _has "$_ya_o" "N/A (ADOPTER-OWNED): $_ya_f:$2: $3"; then echo "selftest PASS: YF$1 — adopter mode discloses '$3' on a kit-only-shaped line"
    else echo "selftest FAIL: YF$1 — adopter mode did not disclose '$3' (line $2): [$_ya_o]"; sf=1; fi
  }
  _yf_a 43 10 "a flow mapping as a value" '\011x: {a: b}\n'
  _yf_a 44 10 "a flow mapping as a value" '    "x": {a: b}\n'
  _yf_a 45 10 "a flow mapping as a value" '    x : {a: b}\n'
  _yf_a 46 10 "flow sequence holding a flow mapping" "    x: [${_yf_q}a${_yf_q}, {b: c}]\n"
  _yf_a 47 10 "flow sequence holding an anchor" "    x: [${_yf_q}a${_yf_q}, &z]\n"
  _yf_a 48 10 "flow sequence holding an alias" "    x: [${_yf_q}a${_yf_q}, *z]\n"
  # R4: an expression span holding a quote and a colon-space
  _yf_m 49 10 "an expression span that holds a quote followed by a colon and a space" K '    x: "${{ ": b }}"\n'
  # R5: the emitted-file quoted-key cell the first build lacked
  _yf_at emitqk 1 '    "x": y\n' 1 "a quoted key" "an EMITTED file: a quoted key reds"
  # R9: no control byte in a report line; R10: 'on' in single quotes at column 0
  if _yo_o=$(check_yaml_forms "$d/yf/m28.yml" kit); then :; fi
  case "$_yo_o" in *"$(printf '\015')"*) echo "selftest FAIL: YF50 — the report line still holds a CR"; sf=1 ;; *"echo a?      shell: x"*) echo "selftest PASS: YF50 — a control byte in a refused line is shown as ?" ;; *) echo "selftest FAIL: YF50 — unexpected report: [$_yo_o]"; sf=1 ;; esac
  printf -- "'on':\n  push:\n    branches: [main]\n" > "$d/yf/onsq.yml"
  if _yo_a=$(check_yaml_forms "$d/yf/onsq.yml" kit) && [ -z "$_yo_a" ]; then echo "selftest PASS: YF51 — a single-quoted 'on' at column 0 is clean"; else echo "selftest FAIL: YF51 — 'on' in single quotes refused: [$_yo_a]"; sf=1; fi
  # S9: a workflow named exactly .yml is walked
  mkdir -p "$d/yfdot/.github/workflows"; printf 'jobs:\n  a:\n    x: &r a\n' > "$d/yfdot/.github/workflows/.yml"
  if _yo_o=$(check_yaml_forms_tree "$d/yfdot" kit); then echo "selftest FAIL: YF52 — a workflow named exactly .yml was not walked"; sf=1
  elif _has "$_yo_o" "an anchor on a value"; then echo "selftest PASS: YF52 — a workflow named exactly .yml is walked and refused"
  else echo "selftest FAIL: YF52 — wrong output: $_yo_o"; sf=1; fi
  # YF-incept (SWAS-751): incept's OWN transform of every profile ci.yml — install_pipeline through its seam, and
  # curate_db_backed 0 for the no-db archetype — judged as an EMITTED file through the real --own-tree entry point
  _yfi_root=$(cd "$(dirname "$0")/.." && pwd -P); _yfi_inc="$_yfi_root/scripts/incept.sh"
  _yfi_mk='# kit-pipeline-origin: emitted'; _yfi_n=0; _yfi_region=0; _yfi_first=""; _yfi_bad=0; _yfi_rbad=0
  if [ ! -f "$_yfi_root/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: YF-incept — the real-profile sweep is a kit-tree leg (no docs/ROADMAP-KIT.md here)"
  elif [ -f "$_yfi_inc" ]; then
    mkdir -p "$d/yfi"
    for _yfi_p in "$_yfi_root"/profiles/*/ci.yml; do
      [ -f "$_yfi_p" ] || continue
      _yfi_n=$((_yfi_n + 1)); [ -n "$_yfi_first" ] || _yfi_first=$_yfi_p
      _yfi_name=$(basename "$(dirname "$_yfi_p")")
      for _yfi_arch in db nodb; do
        _yfi_t="$d/yfi/$_yfi_name-$_yfi_arch"; _yfi_f="$_yfi_t/.github/workflows/ci.yml"
        mkdir -p "$_yfi_t/.github/workflows"
        if ! sh "$_yfi_inc" __install-pipeline "$_yfi_p" "$_yfi_f"; then
          echo "selftest FAIL: YF-incept — $_yfi_name ($_yfi_arch): the install_pipeline seam failed"; sf=1; _yfi_bad=1; continue
        fi
        if [ "$_yfi_arch" = nodb ]; then
          if ( cd "$_yfi_t" && sh "$_yfi_inc" __db-curate 0 >/dev/null ); then :
          else echo "selftest FAIL: YF-incept — $_yfi_name ($_yfi_arch): the __db-curate 0 seam failed"; sf=1; _yfi_bad=1; continue; fi
        fi
        if _yfi_o=$(sh "$0" --own-tree "$_yfi_t" 2>&1); then _yfi_rc=0; else _yfi_rc=$?; fi
        if [ "$_yfi_rc" != 0 ] || ! _has "$_yfi_o" "OK: ci-gates --own-tree" || _has "$_yfi_o" "FAIL" || _has "$_yfi_o" "N/A ("; then
          _yfi_det=$(printf '%s\n' "$_yfi_o" | grep FAIL | tr '\n' ' ' || :)
          [ -n "$_yfi_det" ] || _yfi_det=$(printf '%s\n' "$_yfi_o" | head -n 1)
          echo "selftest FAIL: YF-incept — $_yfi_name ($_yfi_arch): --own-tree rc $_yfi_rc: $_yfi_det"; sf=1; _yfi_bad=1
        fi
        if [ "$(head -n 1 "$_yfi_f")" != "$_yfi_mk" ]; then
          echo "selftest FAIL: YF-incept — $_yfi_name ($_yfi_arch): line 1 of the installed file is not the origin marker"; sf=1; _yfi_bad=1
        fi
        if [ "$_yfi_arch" = nodb ] && grep -qF '# >>> kit:db-backed' "$_yfi_p"; then
          _yfi_region=$((_yfi_region + 1))
          if grep -qF -e '# >>> kit:db-backed' -e '# <<< kit:db-backed' "$_yfi_f"; then
            echo "selftest FAIL: YF-incept — $_yfi_name (nodb): a kit:db-backed region marker survived the strip"; sf=1; _yfi_bad=1; _yfi_rbad=1
          fi
        fi
      done
    done
    if [ "$_yfi_n" -gt 0 ]; then
      [ "$_yfi_bad" = 0 ] && echo "selftest PASS: YF-incept — $_yfi_n profile ci.yml file(s) x 2 archetypes (db, nodb): every incepted tree passes --own-tree as emitted, stamped on line 1"
      [ "$_yfi_rbad" = 0 ] && echo "selftest PASS: YF-incept-region — $_yfi_region of $_yfi_n source(s) hold a kit:db-backed region, each stripped from its nodb tree"
      # the cell can red: an anchor line appended to a copy, installed through the same seam, is refused on its own line
      cp "$_yfi_first" "$d/yfi/mut.yml"; printf '\n    x: &a b\n' >> "$d/yfi/mut.yml"
      mkdir -p "$d/yfi/mut/.github/workflows"; _yfi_mf="$d/yfi/mut/.github/workflows/ci.yml"
      if ! sh "$_yfi_inc" __install-pipeline "$d/yfi/mut.yml" "$_yfi_mf"; then
        echo "selftest FAIL: YF-incept-mut — the seam failed on the mutant"; sf=1
      else
        _yfi_ml=$(wc -l < "$_yfi_mf" | tr -d ' ')
        if _yfi_o=$(sh "$0" --own-tree "$d/yfi/mut" 2>&1); then _yfi_rc=0; else _yfi_rc=$?; fi
        if [ "$_yfi_rc" = 1 ] && _has "$_yfi_o" "FAIL:" && _has "$_yfi_o" "ci.yml:$_yfi_ml:"; then
          echo "selftest PASS: YF-incept-mut — an anchor line appended to a real profile and installed reds as emitted, on its line ($_yfi_ml)"
        else echo "selftest FAIL: YF-incept-mut — rc $_yfi_rc, wanted rc 1 and a FAIL naming ci.yml:$_yfi_ml: $_yfi_o"; sf=1; fi
      fi
      # the seam runs the real call site's arguments: its ERE equals the one the --ci github call installs ci.yml with
      _yfi_e1=$(awk -F"'" '/^[[:space:]]*install_pipeline "\$2" "\$3" / { print $2; exit }' "$_yfi_inc")
      _yfi_e2=$(awk -F"'" '/install_pipeline .*\.github\/workflows\/ci\.yml/ { print $2; exit }' "$_yfi_inc")
      if [ -n "$_yfi_e1" ] && [ "$_yfi_e1" = "$_yfi_e2" ]; then
        echo "selftest PASS: YF-incept-ere — the seam's kit-own ERE equals the --ci github call site's ($_yfi_e1)"
      else echo "selftest FAIL: YF-incept-ere — seam ERE [$_yfi_e1] differs from the call site's [$_yfi_e2]"; sf=1; fi
    elif [ -d "$_yfi_root/profiles" ]; then echo "selftest FAIL: YF-incept — profiles/ exists but no profile ci.yml was read (a glob that read nothing must not pass)"; sf=1
    fi
  else
    echo "selftest FAIL: YF-incept — scripts/incept.sh is absent on a kit tree"; sf=1
  fi
  _st_mark YF

  # ── B8 legs (GATE-PROVENANCE-SELF-DISABLES-AND-NEVER-GATES-THE-MERGE, PHASE-B-SPINE) ───────────
  # `--disposition <gate-id> <file>` — single-sourced query mode reusing read_dispositions verbatim
  # (release-tag.sh's provenance_gate calls this rather than minting a third parser; see
  # docs/architecture/2026-08-08-b8-provenance-honesty-design.md §4.1). Prints exactly apply|na|absent.
  _dq_case() { # <name> <gate> <file> <want-out> <desc> — drives the REAL entry point, not the function
    _dqn=$1; _dqg=$2; _dqf=$3; _dqw=$4; _dqd=$5
    _dqo=$(sh "$0" --disposition "$_dqg" "$_dqf" 2>/dev/null)
    if [ "$_dqo" = "$_dqw" ]; then
      echo "selftest PASS: $_dqn — $_dqd"
    else
      echo "selftest FAIL: $_dqn — $_dqd (got '$_dqo' want '$_dqw')"; sf=1
    fi
  }
  mkdir -p "$d/dq1"; _ot_disp_kit "$d/dq1"
  _dq_case DQ1 gate-secret-scan "$d/dq1/conformance/gate-dispositions.txt" apply "an apply-dispositioned gate -> prints apply"
  _dq_case DQ2 gate-provenance "$d/dq1/conformance/gate-dispositions.txt" na "an na-dispositioned gate -> prints na"
  _dq_case DQ3 gate-provenance "$d/does-not-exist/gate-dispositions.txt" absent "no disposition file at the path -> prints absent"
  mkdir -p "$d/dq4/conformance"
  printf 'gate-lint\tbogus-kind\treason\n' > "$d/dq4/conformance/gate-dispositions.txt"
  _dq_case DQ4 gate-lint "$d/dq4/conformance/gate-dispositions.txt" apply "an INVALID disposition file -> fails safe to apply (loud, never quiet)"
  # DQ4b: the invalid-file case must WARN on stderr — fail-safe toward LOUD, never silent.
  if _dq4err=$(sh "$0" --disposition gate-lint "$d/dq4/conformance/gate-dispositions.txt" 2>&1 >/dev/null); then :; fi
  _grepx "$_dq4err" -qi "fail-safe" && _dq4=0 || _dq4=$?
  if [ "$_dq4" -eq 0 ]; then
    echo "selftest PASS: DQ4b — an invalid disposition file WARNS on stderr (not silently loud)"
  elif [ "$_dq4" -eq 1 ]; then
    echo "selftest FAIL: DQ4b — an invalid disposition file must warn on stderr: $_dq4err"; sf=1
  else sf=1   # rc 2: _grepx already printed UNVERIFIED (grep rc=N) and marked the run: neither PASS nor FAIL, and the run is red even if the marker could not be written
  fi
  # DQ5 (mutant-kill anchor for the fail-safe direction): an invalid file must NEVER print na — that
  # would be the fail-quiet direction the design explicitly rejects (§4.1: "defaults to apply — fail-
  # safe toward loud"). A mutant that flips the default to `na` survives DQ4 only if DQ4's fixture
  # gate happens to already be apply-shaped elsewhere; this leg targets the value directly.
  # [reviewer Minor-5a, fix round 1]: asserts on its OWN freshly-captured output, not on `$_dqo`
  # left over from DQ4's LAST `_dq_case` call — `_dqo` is a plain (non-`local`) shell variable in
  # `_dq_case`, so it leaks across calls; a prior leg's value happening to already be non-`na`
  # would let this leg pass vacuously without ever driving the real entry point itself.
  _dq5o=$(sh "$0" --disposition gate-lint "$d/dq4/conformance/gate-dispositions.txt" 2>/dev/null)
  if [ "$_dq5o" != "na" ]; then
    echo "selftest PASS: DQ5 — invalid-file fail-safe never yields 'na' (the fail-quiet direction is closed)"
  else
    echo "selftest FAIL: DQ5 — invalid-file fail-safe yielded 'na' (fail-quiet, not fail-safe)"; sf=1
  fi
  _st_mark DQ

  # RP2/RP3/RP5/RP6 (SWAS-306) — the runner-pin lock (RP). Hermetic: fixtures only, no kit tree needed.
  # Every negative must RED and name its token and file; a function that is absent cannot pass a negative.
  mkdir -p "$d/rp"
  _rp_neg() { # <id> <want-token> <desc> <yaml-line> — one code line that must RED
    printf 'jobs:\n  j:\n    %s\n' "$4" > "$d/rp/$1.yml"
    if _rp_o=$(check_runner_pinned "$d/rp/$1.yml" 2>&1); then
      echo "selftest FAIL: $1 — $3 was NOT caught"; sf=1
    elif _has "$_rp_o" "'$2'" && _has "$_rp_o" "$d/rp/$1.yml"; then
      echo "selftest PASS: $1 — $3 -> RED, naming '$2' and the file"
    else echo "selftest FAIL: $1 — $3 reds without naming '$2' and the file: $_rp_o"; sf=1; fi
  }
  _rp_neg RP2a ubuntu-latest "runs-on: ubuntu-latest" 'runs-on: ubuntu-latest'
  _rp_neg RP2b ubuntu-latest "an expression fallback to ubuntu-latest" "runs-on: \${{ vars.X || 'ubuntu-latest' }}"
  _rp_neg RP2c ubuntu-latest "a matrix os: [ubuntu-latest]" 'matrix: { os: [ubuntu-latest] }'
  _rp_neg RP2d ubuntu-22.04 "a wrong pin, ubuntu-22.04" 'runs-on: ubuntu-22.04'
  _rp_neg RP2e ubuntu-slim "runs-on: ubuntu-slim" 'runs-on: ubuntu-slim'
  _rp_neg RP2f ubuntu-latest "a mixed-case Ubuntu-Latest" 'runs-on: Ubuntu-Latest'
  _rp_neg RP2g ubuntu-latest "a trailing hyphen, ubuntu-latest-" 'runs-on: ubuntu-latest-'
  { printf 'jobs:\n  j:\n'
    printf '    # ubuntu-latest moved to 26\n'
    printf '    runs-on: ubuntu-24.04\n'
    printf "    container: { image: ubuntu:26.04 }\n"
    printf "    env: { R: \"\${{ vars.X || 'ubuntu-24.04' }}\" }\n"
    printf '    steps:\n      - run: echo "the label is ubuntu-24.04."\n'
  } > "$d/rp/RP3.yml"
  if _rp_o=$(check_runner_pinned "$d/rp/RP3.yml" 2>&1); then
    echo "selftest PASS: RP3 — a comment, the pin, a container tag, an expression fallback and a sentence-final pin all pass"
  else echo "selftest FAIL: RP3 — an allowed shape was rejected: $_rp_o"; sf=1; fi
  mkdir -p "$d/rp5/.github/workflows" "$d/rp5/docs" "$d/rp5b/.github/workflows" "$d/rp5b/docs"
  : > "$d/rp5/docs/ROADMAP-KIT.md"; : > "$d/rp5b/docs/ROADMAP-KIT.md"
  printf 'jobs:\n  j:\n    runs-on: self-hosted\n' > "$d/rp5b/.github/workflows/x.yml"
  _ot_case RP5 "$d/rp5" 1 "RP liveness" "a kit tree with an empty .github/workflows -> RED (a glob that matched nothing must not pass)"
  _ot_case RP5b "$d/rp5b" 1 "RP liveness" "a kit tree whose workflows hold no ubuntu- token -> RED"
  mkdir -p "$d/rp6"; : > "$d/rp6/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086 # $ALLG is a deliberate word-list
  _ot_gh "$d/rp6" 1 $ALLG
  printf '  other:\n    runs-on: ubuntu-latest\n' >> "$d/rp6/.github/workflows/ci.yml"
  _ot_case RP6 "$d/rp6" 0 "OK: ci-gates --own-tree" "an adopter tree on ubuntu-latest -> green (RP is N/A off a kit tree)"
  _st_mark RP

  # OT13/OT14 — KIT-SOURCE legs (skip with a reason off-kit: the ruling lock binds the KIT's
  # shipped file; an adopter tree has no such file — and MAY author its own, which must not red).
  _kr="$(dirname "$0")/.."
  if [ -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    # OT13 — THE RULING LOCK (self-review finding 2, the claim-gate-counts literal-lock pattern):
    # the SHIPPED kit file's apply set is EXACTLY {gate-secret-scan, gate-test, gate-lint} —
    # D-240805-2's trio, literal. A ratified-but-sloppy edit that drifts it REDs here and must be
    # changed IN THE SAME SLICE as this leg, citing the ruling (or its successor under the
    # REVISIT-CONDITION: the kit ships a build artifact).
    _rl_want="gate-lint gate-secret-scan gate-test"
    _rl_got=$(awk -F'\t' '!/^[[:space:]]*#/ && NF>=2 && $2=="apply" {print $1}' \
      "$_kr/conformance/gate-dispositions.txt" 2>/dev/null | sort | tr '\n' ' ')
    _rl_got=${_rl_got% }
    if [ "$_rl_got" = "$_rl_want" ]; then
      echo "selftest PASS: OT13 — the shipped disposition file's apply set == the D-240805-2 trio (ruling-locked)"
    else
      echo "selftest FAIL: OT13 — the shipped kit disposition drifted from D-240805-2 (got '$_rl_got', want '$_rl_want')"; sf=1
    fi
    # OT14 — the kit-side AC: delete `id: gate-test` from a SCRATCH COPY of the real ci.yml
    # (never the tracked file) -> RED naming gate-test under the kit's own disposition.
    mkdir -p "$d/ot14/.github/workflows" "$d/ot14/docs" "$d/ot14/conformance"
    : > "$d/ot14/docs/ROADMAP-KIT.md"
    grep -v 'id: gate-test' "$_kr/.github/workflows/ci.yml" > "$d/ot14/.github/workflows/ci.yml"
    cp "$_kr/conformance/gate-dispositions.txt" "$d/ot14/conformance/gate-dispositions.txt"
    _ot_case OT14 "$d/ot14" 1 "gate-test" "the real ci.yml minus id: gate-test -> RED (kit-side AC)"
    # PC0-PC8 (SWAS-274) — the PR-cancel lock. PC0 is the positive control on both REAL workflows; each mutant
    # below is a SCRATCH COPY of the real ci.yml and must red AND name its cause. A mutant is only judged
    # when PC0 is green, so a missing block cannot make every mutant red for the wrong reason.
    mkdir -p "$d/pc"
    _pc_ctl=0
    for _pc_w in ci.yml golden-path.yml; do
      if check_pr_concurrency "$_kr/.github/workflows/$_pc_w" >/dev/null 2>&1; then
        echo "selftest PASS: PC0 — the real $_pc_w carries the exact concurrency block"
      else echo "selftest FAIL: PC0 — the real $_pc_w does not carry the exact concurrency block (SWAS-274)"; sf=1; _pc_ctl=1; fi
    done
    _pc_real="$_kr/.github/workflows/ci.yml"
    if [ "$_pc_ctl" = 0 ]; then
      sed "s/^  cancel-in-progress:.*/  cancel-in-progress: true/" "$_pc_real" > "$d/pc/m1.yml"
      sed "s/ && github.event.action == 'synchronize'//" "$_pc_real" > "$d/pc/m2.yml"
      sed 's/^  group:.*/  group: ${{ github.workflow }}-${{ github.ref }}/' "$_pc_real" > "$d/pc/m3.yml"
      sed 's/^  group:.*/  group: ${{ github.event.pull_request.number || github.run_id }}/' "$_pc_real" > "$d/pc/m4.yml"
      sed '/^concurrency:/,/^  cancel-in-progress:/d' "$_pc_real" > "$d/pc/m5.yml"
      awk '{ print } $0 == "  changes:" { print "    concurrency:"; print "      group: x" }' "$_pc_real" > "$d/pc/m6.yml"
      awk '{ print } $0 == "  changes:" { print "    \"concurrency\": x" }' "$_pc_real" > "$d/pc/m7.yml"
      for _pc_m in "m1:cancel-in-progress:PC1:cancel-in-progress true (the main exemption dropped)" \
                   "m2:cancel-in-progress:PC2:the synchronize condition dropped" \
                   "m3:concurrency group:PC3:group on github.ref" \
                   "m4:concurrency group:PC4:group without github.workflow" \
                   "m5:exactly once:PC5:the block deleted" \
                   "m6:exactly once:PC6:a second concurrency: key nested under the first real job" \
                   "m7:exactly once:PC6b:a quoted concurrency key under a job"; do
        _pc_f=${_pc_m%%:*}; _pc_r=${_pc_m#*:}; _pc_want=${_pc_r%%:*}; _pc_r=${_pc_r#*:}
        _pc_id=${_pc_r%%:*}; _pc_desc=${_pc_r#*:}
        if _pc_o=$(check_pr_concurrency "$d/pc/$_pc_f.yml" 2>&1); then
          echo "selftest FAIL: $_pc_id — $_pc_desc was NOT caught"; sf=1
        elif _has "$_pc_o" "$_pc_want"; then
          echo "selftest PASS: $_pc_id — $_pc_desc -> RED, naming '$_pc_want'"
        else echo "selftest FAIL: $_pc_id — $_pc_desc reds without naming '$_pc_want': $_pc_o"; sf=1; fi
      done
      # PC7/PC8 — the --own-tree wiring, through the REAL entry point on a kit-marked scratch tree: the real
      # pair is green, and the same tree with a mutated ci.yml is RED naming the cancel line.
      mkdir -p "$d/pc7/.github/workflows" "$d/pc7/docs" "$d/pc7/conformance"
      : > "$d/pc7/docs/ROADMAP-KIT.md"
      cp "$_pc_real" "$d/pc7/.github/workflows/ci.yml"
      cp "$_kr"/.github/workflows/*.yml "$d/pc7/.github/workflows/"  # SWAS-1423 R1-2: every exception names a workflow that must exist, so the scratch tree carries them all
      cp "$_kr/conformance/gate-dispositions.txt" "$d/pc7/conformance/gate-dispositions.txt"
      cp "$_kr/conformance/selftest-hermetic.sh" "$d/pc7/conformance/selftest-hermetic.sh"  # SWAS-460: a kit-marked tree owes the core-face list (CG)
      cp "$_kr/.github/workflows/$KIT_MACOS_WORKFLOW" "$d/pc7/.github/workflows/$KIT_MACOS_WORKFLOW"  # SWAS-552: a kit-marked tree owes the on-demand macOS workflow
      _ot_case PC7 "$d/pc7" 0 "OK: ci-gates --own-tree" "the real pair on a kit-marked tree -> green"
      cp "$d/pc/m1.yml" "$d/pc7/.github/workflows/ci.yml"
      _ot_case PC8 "$d/pc7" 1 "cancel-in-progress" "--own-tree reds a kit tree whose ci.yml cancels every run"
    fi
    # SP0-SP3 (SWAS-278 278a) — the SAST-parse spans lock. SP0 is the positive control on the REAL ci.yml; each mutant
    # is a SCRATCH COPY of it and must red AND name its cause (judged only when SP0 is green, so a missing line cannot
    # make a mutant red for the wrong reason). SP1 deletes the spans line; SP2 drops its `|| true`; SP3 runs the
    # deletion through the REAL --own-tree entry point on the kit-marked scratch tree.
    mkdir -p "$d/sp"
    _sp_real="$_kr/.github/workflows/ci.yml"
    if check_sast_parse_spans "$_sp_real" >/dev/null 2>&1; then
      echo "selftest PASS: SP0 — the real ci.yml's SAST parse coverage step prints semgrep's error spans, non-fatally"
      grep -v 'semgrep-span:' "$_sp_real" > "$d/sp/m1.yml"
      sed '/semgrep-span:/s/ || true[[:space:]]*$//' "$_sp_real" > "$d/sp/m2.yml"
      grep -v 'semgrep-loc:' "$_sp_real" > "$d/sp/m4.yml"
      sed '/semgrep-loc:/s/ || true[[:space:]]*$//' "$_sp_real" > "$d/sp/m5.yml"
      grep -v 'echo "semgrep-bisect: ' "$_sp_real" > "$d/sp/m6.yml"
      sed 's/_spc_bisect "\$_spc_f" || true;/_spc_bisect "$_spc_f";/' "$_sp_real" > "$d/sp/m7.yml"
      for _sp_m in "m1:exactly one jq -r line printing each semgrep error's spans:SP1:the spans line deleted" \
                   "m6:printing the prefix-bisect result:SP6:the bisect line deleted" \
                   "m7:prefix-bisect call must appear once and end '|| true':SP7:the bisect made fatal (|| true dropped)" \
                   "m2:semgrep-span line must end '|| true':SP2:the spans line made fatal (|| true dropped)" \
                   "m4:printing each PartialParsing location:SP4:the semgrep-loc line deleted" \
                   "m5:semgrep-loc line must end '|| true':SP5:the semgrep-loc line made fatal (|| true dropped)"; do
        _sp_f=${_sp_m%%:*}; _sp_r=${_sp_m#*:}; _sp_want=${_sp_r%%:*}; _sp_r=${_sp_r#*:}
        _sp_id=${_sp_r%%:*}; _sp_desc=${_sp_r#*:}
        if cmp -s "$_sp_real" "$d/sp/$_sp_f.yml"; then
          echo "selftest FAIL: $_sp_id — the mutant equals the original (nothing to mutate; the spans line is not pinned)"; sf=1
        elif _sp_o=$(check_sast_parse_spans "$d/sp/$_sp_f.yml" 2>&1); then
          echo "selftest FAIL: $_sp_id — $_sp_desc was NOT caught"; sf=1
        elif _has "$_sp_o" "$_sp_want"; then
          echo "selftest PASS: $_sp_id — $_sp_desc -> RED, naming '$_sp_want'"
        else echo "selftest FAIL: $_sp_id — $_sp_desc reds without naming '$_sp_want': $_sp_o"; sf=1; fi
      done
      mkdir -p "$d/sp3/.github/workflows" "$d/sp3/docs" "$d/sp3/conformance"
      : > "$d/sp3/docs/ROADMAP-KIT.md"
      cp "$_kr/conformance/gate-dispositions.txt" "$d/sp3/conformance/gate-dispositions.txt"
      cp "$d/sp/m1.yml" "$d/sp3/.github/workflows/ci.yml"
      _ot_case SP3 "$d/sp3" 1 "semgrep error's spans" "--own-tree reds a kit tree whose SAST parse step lost its spans line"
    else
      echo "selftest FAIL: SP0 — the real ci.yml's SAST parse coverage step does not print semgrep's error spans (SWAS-278 278a)"; sf=1
    fi
    # GD0-GD9 (SWAS-301 301a) — the guard-delta job lock. GD0 is the positive control on the REAL ci.yml; each mutant is a
    # SCRATCH COPY and must red AND name its cause (judged only when GD0 is green). GD1 deletes the job, GD2 appends `|| true`
    # to the --delta line, GD3 pins the base to HEAD (the vacuous comparison), GD5 narrows the skip's diff to guard-core.sh alone,
    # GD6 makes the skip silent, GD7 drops the timeout, GD8 unwires the job from the required aggregator, GD4 runs the deletion
    # through the REAL --own-tree entry point on a kit-marked scratch tree, and GD9 is the behavioural leg (a real git fixture).
    mkdir -p "$d/gd"
    _gd_real="$_kr/.github/workflows/ci.yml"
    if check_guard_delta_step "$_gd_real" >/dev/null 2>&1; then
      echo "selftest PASS: GD0 — the real ci.yml's guard-delta job runs --delta against HEAD^1's core, skips only explicitly, unmasked and wired"
      awk '/^  guard-delta:/ { skip = 1; next } skip && /^  [a-z]/ { skip = 0 } !skip' "$_gd_real" > "$d/gd/m1.yml"
      sed 's/pristine-core\.sh"$/pristine-core.sh" || true/' "$_gd_real" > "$d/gd/m2.yml"
      sed 's/base=\$(git rev-parse HEAD^1)/base=$(git rev-parse HEAD)/' "$_gd_real" > "$d/gd/m3.yml"
      sed 's/ -- \.claude\/hooks\/ \.claude\/mcp-policy\.json/ -- .claude\/hooks\/guard-core.sh .claude\/mcp-policy.json/' "$_gd_real" > "$d/gd/m5.yml"
      sed '/echo "SKIP: guard delta/d' "$_gd_real" > "$d/gd/m6.yml"
      sed '/^    timeout-minutes: /d' "$_gd_real" > "$d/gd/m7.yml"
      sed 's/cf-green-on-clone, guard-battery, guard-delta, boundary-redteam, a1-premise, a1-premise-full\]/cf-green-on-clone, guard-battery, boundary-redteam, a1-premise, a1-premise-full]/' "$_gd_real" > "$d/gd/m8.yml"
      for _gd_m in "m1:exactly one 'guard-delta' job:GD1:the guard-delta job deleted" \
                   "m2:with nothing after it, so its failure is not masked:GD2:the --delta line made soft with '|| true'" \
                   "m3:a base pinned to HEAD compares a core with itself:GD3:the base pinned to HEAD (vacuous)" \
                   "m5:compare the WHOLE .claude/hooks/ directory:GD5:the skip narrowed to guard-core.sh alone" \
                   "m6:print an explicit 'SKIP:GD6:the skip made silent" \
                   "m7:timeout-minutes bound:GD7:the timeout removed" \
                   "m8:does not name guard-delta in its needs:GD8:the job unwired from the required aggregator"; do
        _gd_f=${_gd_m%%:*}; _gd_r=${_gd_m#*:}; _gd_want=${_gd_r%%:*}; _gd_r=${_gd_r#*:}
        _gd_id=${_gd_r%%:*}; _gd_desc=${_gd_r#*:}
        if cmp -s "$_gd_real" "$d/gd/$_gd_f.yml"; then
          echo "selftest FAIL: $_gd_id — the mutant equals the original (nothing to mutate; the step is not pinned)"; sf=1
        elif _gd_o=$(check_guard_delta_step "$d/gd/$_gd_f.yml" 2>&1); then
          echo "selftest FAIL: $_gd_id — $_gd_desc was NOT caught"; sf=1
        elif _has "$_gd_o" "$_gd_want"; then
          echo "selftest PASS: $_gd_id — $_gd_desc -> RED, naming '$_gd_want'"
        else echo "selftest FAIL: $_gd_id — $_gd_desc reds without naming '$_gd_want': $_gd_o"; sf=1; fi
      done
      mkdir -p "$d/gd4/.github/workflows" "$d/gd4/docs" "$d/gd4/conformance"
      : > "$d/gd4/docs/ROADMAP-KIT.md"
      cp "$_kr/conformance/gate-dispositions.txt" "$d/gd4/conformance/gate-dispositions.txt"
      cp "$d/gd/m1.yml" "$d/gd4/.github/workflows/ci.yml"
      _ot_case GD4 "$d/gd4" 1 "exactly one 'guard-delta' job" "--own-tree reds a kit tree whose workflow lost the guard-delta job"
      # GD9 — the behavioural leg. The skip's pathspec is read OUT OF the real ci.yml and run in a throwaway git repo: a change to
      # guard.sh ALONE must not skip (the diff reports a difference), a change outside the hook files must skip, and the
      # guard-core.sh-only pathspec of GD5 would wrongly skip the guard.sh change, which shows the fixture is sensitive to it.
      _gd_ln=$(grep -F 'git diff --quiet "$base" HEAD -- ' "$_gd_real" | head -n 1)
      _gd_spec=${_gd_ln#*HEAD -- }; _gd_spec=${_gd_spec%%; then*}
      _gd_fx="$d/gdfx"; mkdir -p "$_gd_fx/.claude/hooks" "$_gd_fx/docs"
      _gd_git() { git -C "$_gd_fx" -c user.name=gd -c user.email=gd@example.invalid -c commit.gpgsign=false "$@"; }
      if [ -n "$_gd_spec" ] && _gd_git init -q . >/dev/null 2>&1; then
        printf 'a\n' > "$_gd_fx/.claude/hooks/guard-core.sh"; printf 'a\n' > "$_gd_fx/.claude/hooks/guard.sh"; printf 'a\n' > "$_gd_fx/docs/x.md"
        _gd_git add -A >/dev/null 2>&1; _gd_git commit -q -m base >/dev/null 2>&1
        printf 'b\n' > "$_gd_fx/.claude/hooks/guard.sh"
        _gd_git commit -q -a -m guard-sh-only >/dev/null 2>&1
        # shellcheck disable=SC2086  # the pathspec words are the point; none holds a glob byte
        if _gd_git diff --quiet HEAD^ HEAD -- $_gd_spec; then
          echo "selftest FAIL: GD9a — a guard.sh-only change would SKIP the guard delta (pathspec [$_gd_spec])"; sf=1
        else echo "selftest PASS: GD9a — a change to guard.sh alone does NOT skip the guard delta"; fi
        # shellcheck disable=SC2086
        if _gd_git diff --quiet HEAD^ HEAD -- .claude/hooks/guard-core.sh .claude/mcp-policy.json .kit/roster.conf; then
          echo "selftest PASS: GD9b — the narrowed (guard-core.sh only) pathspec WOULD skip it, so the fixture is sensitive to the narrowing"
        else echo "selftest FAIL: GD9b — the fixture does not distinguish the narrowed pathspec"; sf=1; fi
        printf 'b\n' > "$_gd_fx/docs/x.md"; _gd_git commit -q -a -m docs-only >/dev/null 2>&1
        # shellcheck disable=SC2086
        if _gd_git diff --quiet HEAD^ HEAD -- $_gd_spec; then
          echo "selftest PASS: GD9c — a change outside the hook files SKIPs the guard delta"
        else echo "selftest FAIL: GD9c — a docs-only change would not skip (pathspec [$_gd_spec])"; sf=1; fi
      else echo "selftest FAIL: GD9 — could not read the skip pathspec from ci.yml or initialise the fixture repo"; sf=1; fi
    else
      echo "selftest FAIL: GD0 — the real ci.yml's guard-delta job is not sound (SWAS-301 301a)"; sf=1
    fi
    # BR0-BR9 (SWAS-359 352a) — the boundary-redteam job lock. BR0 is the positive control on the REAL ci.yml; each mutant is a SCRATCH COPY
    # and must red AND name its cause. BR1 deletes the job, BR2 drops the timeout, BR3 drops the diff gate (the pathspec), BR4 makes the skip
    # silent, BR5 unwires the job from the required aggregator, BR6 adds continue-on-error, BR7 removes --report-only (the job is report-only
    # until 352b, and the lock names that state), BR8 ungates the live run from the diff gate, BR9 runs the deletion through the REAL --own-tree.
    mkdir -p "$d/br"
    _br_real="$_kr/.github/workflows/ci.yml"
    if check_boundary_redteam_step "$_br_real" >/dev/null 2>&1; then
      echo "selftest PASS: BR0 — the real ci.yml's boundary-redteam job is diff-gated with an explicit skip, bounded, report-only, unmasked and wired"
      awk '/^  boundary-redteam:/ { skip = 1; next } skip && /^  [a-z]/ { skip = 0 } !skip' "$_br_real" > "$d/br/m1.yml"
      awk '/^  boundary-redteam:/ { inb = 1 } inb && /^    timeout-minutes: / { inb = 0; next } { print }' "$_br_real" > "$d/br/m2.yml"
      sed 's/ -- \.claude\/settings\.json templates\/sandbox-overlay\.settings\.local\.json conformance\/guard-wired\.sh docs\/patches\/2026-10-25-boundary-default-352b\.settings\.patch conformance\/boundary-redteam\.sh;/ -- conformance\/boundary-redteam.sh;/' "$_br_real" > "$d/br/m3.yml"
      sed 's/ docs\/patches\/2026-10-25-boundary-default-352b\.settings\.patch conformance\/boundary-redteam\.sh;/ conformance\/boundary-redteam.sh;/' "$_br_real" > "$d/br/m28.yml"
      sed '/echo "SKIP: boundary red-team/d' "$_br_real" > "$d/br/m4.yml"
      sed 's/guard-battery, guard-delta, boundary-redteam, a1-premise, a1-premise-full\]/guard-battery, guard-delta, a1-premise, a1-premise-full]/' "$_br_real" > "$d/br/m5.yml"
      awk '/^  boundary-redteam:/ { print; print "    continue-on-error: true"; next } { print }' "$_br_real" > "$d/br/m6.yml"
      sed 's/boundary-redteam\.sh --report-only || rc=\$?/boundary-redteam.sh || rc=$?/' "$_br_real" > "$d/br/m7.yml"
      awk '/^        if: steps\.gate\.outputs\.live == .yes.$/ { n++; if (n == 4) next } { print }' "$_br_real" > "$d/br/m8.yml"
      sed 's/^\( *\)exit "\$rc"$/\1exit 0/' "$_br_real" > "$d/br/m10.yml"
      sed 's/boundary-redteam\.sh --report-only || rc=\$?/boundary-redteam.sh --report-only || true/' "$_br_real" > "$d/br/m11.yml"
      sed '/if \[ "\$rc" -eq 3 \]; then echo "::warning::/d' "$_br_real" > "$d/br/m12.yml"
      sed 's/ conformance\/boundary-redteam\.sh; then/; then/' "$_br_real" > "$d/br/m13.yml"
      sed 's/SWAS-354/SWAS-000/g' "$_br_real" > "$d/br/m14.yml"
      sed 's/boundary-redteam\.sh --selftest-core/boundary-redteam.sh --selftest/' "$_br_real" > "$d/br/m15.yml"
      sed '/^        run: sh conformance\/boundary-redteam\.sh --selftest  # full: all mutants$/d' "$_br_real" > "$d/br/m16.yml"
      awk '{ print } /boundary-redteam\.sh --report-only \|\| rc=\$\?/ { print "          if [ \"$rc\" -eq 2 ]; then exit 0; fi" }' "$_br_real" > "$d/br/m17.yml"
      # SWAS-363: BR17b-BR17g pin the live step's run body (an exact ordered sequence up to the dedent), BR18-BR18c pin the gate line on the named steps
      awk '{ print } /boundary-redteam\.sh --report-only \|\| rc=\$\?/ { print "          [ \"$rc\" -eq 3 ] || exit 0" }' "$_br_real" > "$d/br/m17b.yml"
      sed 's/if \[ "\$rc" -eq 3 \]; then echo/if [ "$rc" -eq 3 ] || [ "$rc" -ne 0 ]; then echo/' "$_br_real" > "$d/br/m17c.yml"
      awk '{ print } /boundary-redteam\.sh --report-only \|\| rc=\$\?/ { print "          rc=0" }' "$_br_real" > "$d/br/m17d.yml"
      awk '/boundary-redteam\.sh --report-only \|\| rc=\$\?/ { print "          exit 0" } { print }' "$_br_real" > "$d/br/m17e.yml"
      sed 's/(reason printed above); NO CELL RAN; green/(reason printed above); green/' "$_br_real" > "$d/br/m17f.yml"
      awk '{ print } /boundary-redteam\.sh --report-only \|\| rc=\$\?/ { print "          # x"; print "          rc=0" }' "$_br_real" > "$d/br/m17g.yml"
      awk '/^      - name: Boundary red-team harness full self-test/ { f = 1 } f && /^        if: / { print "        if: false"; f = 0; next } { print }' "$_br_real" > "$d/br/m18.yml"
      awk '/^      - name: Boundary red-team harness full self-test/ { f = 1 } f && /^        if: / { print "        if: false  # steps.gate.outputs.live == \047yes\047"; f = 0; next } { print }' "$_br_real" > "$d/br/m18b.yml"
      awk '/^      - name: Boundary red-team — live cells/ { f = 1 } f && /^        if: / { print "        # " substr($0, 9); f = 0; next } { print }' "$_br_real" > "$d/br/m18c.yml"
      # BR19-BR19g: nothing may change how the pinned steps run or what they inherit
      awk '/^      - name: Boundary red-team — live cells/ { f = 1 } { print } f && /^        if: / { print "        shell: sh {0}"; f = 0 }' "$_br_real" > "$d/br/m19.yml"
      awk '/^      - name: Boundary red-team harness full self-test/ { f = 1 } { print } f && /^        if: / { print "        env:"; f = 0 }' "$_br_real" > "$d/br/m19b.yml"
      awk '/^      - name: Install Node 24/ { f = 1 } { print } f && /^        if: / { print "        working-directory: /"; f = 0 }' "$_br_real" > "$d/br/m19c.yml"
      awk '/^      - name: Install Node 24/ { f = 1 } { print } f && /^        if: / { print "        continue-on-error: true"; f = 0 }' "$_br_real" > "$d/br/m19d.yml"
      awk '{ print } /^  boundary-redteam:/ { print "    defaults:" }' "$_br_real" > "$d/br/m19e.yml"
      awk 'NR == 1 { print "defaults:" } { print }' "$_br_real" > "$d/br/m19f.yml"
      awk '{ print } /^ +base=/ { print "          echo y >> \"$GITHUB_ENV\"" }' "$_br_real" > "$d/br/m19g.yml"
      awk '{ print } /^ +base=/ { print "          export BASH_ENV=/x" }' "$_br_real" > "$d/br/m19h.yml"
      awk '{ print } /^ +base=/ { print "          echo /x >> \"$GITHUB_PATH\"" }' "$_br_real" > "$d/br/m19i.yml"
      awk '/^  boundary-redteam:/ { j = 1 } j && /^        id: gate$/ { print; print "        shell: sh"; j = 0; next } { print }' "$_br_real" > "$d/br/m19j.yml"
      awk '/^  boundary-redteam:/ { j = 1 } j && /^        id: gate$/ { print; print "        if: false"; j = 0; next } { print }' "$_br_real" > "$d/br/m19k.yml"
      awk 'NR == 1 { print "env:"; print "  BASH_ENV: /x" } { print }' "$_br_real" > "$d/br/m19l.yml"
      awk '{ print } /^  boundary-redteam:/ { print "    env:" }' "$_br_real" > "$d/br/m19m.yml"
      # BR20-BR30 (SWAS-404): the candidate leg. Each mutant is a scratch copy of the real ci.yml and must red AND name its cause.
      awk '/^      - name: Boundary red-team — candidate leg/ { skip = 1; next } skip && /^      - / { skip = 0 } skip && /^  [a-z]/ { skip = 0 } !skip' "$_br_real" > "$d/br/m20.yml"
      awk '{ print } /^ +sh conformance\/boundary-redteam\.sh --settings .* --measure / { print }' "$_br_real" > "$d/br/m21.yml"
      sed 's/--measure C36,C37,C37c$/--measure C36,C37,C37c || true/' "$_br_real" > "$d/br/m22.yml"
      awk '{ print } /^ +sh conformance\/boundary-redteam\.sh --settings .* --measure / { print "          [ \"$?\" -eq 3 ] && exit 0" }' "$_br_real" > "$d/br/m23.yml"
      # SWAS-460: step 5 (the full self-test) now carries the same `!cancelled()` form, so BR24 strips it from the candidate step ALONE (a bare sed would hit both
      # steps and the first-problem text would name step 5) and BR32 strips it from step 5 alone; BR33 sets the job timeout back to the old 90 (the pin is 45 since SWAS-560; 180 was the interim bound of the owner's ruling of 2026-10-30).
      awk '/^      - name: Boundary red-team — candidate leg/ { f = 1 } f && /^        if: / { sub(/!cancelled\(\) [&][&] /, ""); f = 0 } { print }' "$_br_real" > "$d/br/m24.yml"
      awk '/^      - name: Boundary red-team harness full self-test/ { f = 1 } f && /^        if: / { sub(/!cancelled\(\) [&][&] /, ""); f = 0 } { print }' "$_br_real" > "$d/br/m32.yml"
      awk '/^  boundary-redteam:/ { inb = 1 } inb && /^    timeout-minutes: / { print "    timeout-minutes: 90"; inb = 0; next } { print }' "$_br_real" > "$d/br/m33.yml"
      sed 's/strictAllowlist = true/strictAllowlist = false/' "$_br_real" > "$d/br/m25.yml"
      sed 's/--measure C36,C37,C37c$/--measure C36/' "$_br_real" > "$d/br/m26.yml"
      sed '/^          if git -C /d' "$_br_real" > "$d/br/m27.yml"
      sed '/^          test -f /d' "$_br_real" > "$d/br/m29.yml"
      sed 's/ conformance\/boundary-redteam\.sh; then/; then  # conformance\/boundary-redteam.sh;/' "$_br_real" > "$d/br/m30.yml"
      sed 's/ -- \.claude\/settings\.json templates/ -- templates/; s/boundary-redteam\.sh; then$/boundary-redteam.sh; then  # .claude\/settings.json/' "$_br_real" > "$d/br/m31.yml"
      # BR42-BR52 (SWAS-471; BR52 is SWAS-497's report-only literal control made gating): the temp-root git measurement step (renumbered from BR32-BR41 at the merge of SWAS-460, which took BR32/BR33). Each mutant is a scratch copy of the real ci.yml and must red AND name its cause.
      awk '/^      - name: Boundary red-team — temp-root git cells/ { skip = 1; next } skip && /^      - / { skip = 0 } skip && /^  [a-z]/ { skip = 0 } !skip' "$_br_real" > "$d/br/m42.yml"
      sed 's/leg\.out" 2>&1 || rc=\$?/leg.out" 2>\&1 || true/' "$_br_real" > "$d/br/m43.yml"
      sed 's/ 24 || bad=1$/ 24/' "$_br_real" > "$d/br/m44.yml"
      sed 's/--measure C42,C42b,C42c,C42L,C42h,C42x,C42s,C73k,C73T,C73Tw,C73b0,C73g,C73g2,C73gt,C73s,C73d,C73r,C73w,C73c,C73m,C73u,C73b,C73h,C73F >/--measure C42 >/' "$_br_real" > "$d/br/m45.yml"
      sed '/--leg-verdict "\$rc"/d' "$_br_real" > "$d/br/m49.yml"
      sed 's/leg\.out" 24 || bad=1$/leg.out" 23 || bad=1/' "$_br_real" > "$d/br/m50.yml"
      awk '/^      # The full self-test with all/ { print "      - name: Extra measurement line"; print "        run: |"; print "          sh conformance/boundary-redteam.sh --settings x.json --measure C1" } { print }' "$_br_real" > "$d/br/m51.yml"
      sed 's/candidate-literal\.json" --measure C42 || :$/candidate-literal.json" --measure C42 || bad=1/' "$_br_real" > "$d/br/m52.yml"
      sed '/candidate-desc\.json"$/d' "$_br_real" > "$d/br/m46.yml"
      awk '{ print } /^ +sh conformance\/boundary-redteam\.sh --settings "\$s" --measure C42/ { print }' "$_br_real" > "$d/br/m47.yml"
      awk '/^      - name: Boundary red-team — temp-root git cells/ { f = 1 } f && /^        if: / { print "        if: false"; f = 0; next } { print }' "$_br_real" > "$d/br/m48.yml"
      for _br_m in "m42:the step named Boundary red-team — temp-root git cells:BR42:the temp-root step deleted" \
                   "m43:must be the pinned pair:BR43:|| true on the temp-root run line" \
                   "m44:the temp-root step's body must be exactly:BR44:the leg-verdict grade unread (|| bad=1 dropped), so a red grade could not red the step" \
                   "m49:the temp-root step's body must be exactly:BR49:the leg-verdict call deleted, so the INCONCLUSIVE check never runs and one OPEN hides a VOID" \
                   "m50:the temp-root step's body must be exactly:BR50:the expected cell count changed in the leg-verdict call" \
                   "m52:the temp-root step's body must be exactly:BR52:the SWAS-497 literal control made gating (|| : became || bad=1)" \
                   "m51:exactly three '--measure' run lines:BR51:a third, unpinned --measure run line in the job" \
                   "m45:the temp-root step's body must be exactly:BR45:the temp-root run line's --measure list narrowed" \
                   "m46:the temp-root step's body must be exactly:BR46:the descendant-row jq line removed from the temp-root step" \
                   "m47:must run the temp-root leg:BR47:the temp-root run line doubled" \
                   "m48:must be gated:BR48:the temp-root step's if: set to false" \
                   "m20:the step named Boundary red-team — candidate leg:BR20:the candidate step deleted" \
                   "m21:must run the candidate leg:BR21:the candidate run line doubled" \
                   "m22:the candidate step's body must be exactly:BR22:|| true added to the candidate run line" \
                   "m23:the candidate step's body must be exactly:BR23:an exit 0 after exit 3 planted after the candidate run line" \
                   "m24:the step named Boundary red-team — candidate leg:BR24:!cancelled() dropped from the candidate step's if:" \
                   "m32:the step named Boundary red-team harness full self-test:BR32:!cancelled() dropped from the full self-test step's if: (a red live-cells step would skip the mutant grade)" \
                   "m33:timeout-minutes bound of 45:BR33:the job timeout set back to 90 (the bound before the SWAS-560 ruling)" \
                   "m25:the candidate step's body must be exactly:BR25:the strictAllowlist jq line altered" \
                   "m26:the candidate step's body must be exactly:BR26:the candidate run line's --measure list narrowed" \
                   "m27:the candidate step's body must be exactly:BR27:the patch apply line removed" \
                   "m29:the candidate step's body must be exactly:BR29:the fail-closed patch presence test removed (a missing patch would be skipped silently)" \
                   "m28:candidate patch docs/patches/2026-10-25-boundary-default-352b.settings.patch:BR28:the candidate patch dropped from the diff gate (a patch-only PR would skip the measurement green)" \
                   "m30:the harness conformance/boundary-redteam.sh (diff lines:BR30:the harness dropped from the pathspec while a trailing comment still names it (only the full-pathspec pin sees it)" \
                   "m31:the harness conformance/boundary-redteam.sh (diff lines:BR31:.claude/settings.json dropped from the pathspec while a trailing comment still names it" \
                   "m19i:must not change how its steps run:BR19i:GITHUB_PATH written in the job" \
                   "m19j:must not change how its steps run:BR19j:a shell: key on the gate step" \
                   "m19k:must not change how its steps run:BR19k:an if: false on the gate step" \
                   "m19l:must not change how its steps run:BR19l:a workflow-level env: naming BASH_ENV" \
                   "m19m:must not change how its steps run:BR19m:a job-level env: key" \
                   "m19:must not change how its steps run:BR19:a shell: key added to the live step" \
                   "m19b:must not change how its steps run:BR19b:an env: key added to the full self-test step" \
                   "m19c:must not change how its steps run:BR19c:a working-directory: key added to the Node step" \
                   "m19d:must not change how its steps run:BR19d:continue-on-error added to a pinned step" \
                   "m19e:must not change how its steps run:BR19e:a defaults: key added to the job" \
                   "m19f:must not change how its steps run:BR19f:a top-level defaults: key added to the workflow" \
                   "m19g:must not change how its steps run:BR19g:a write to GITHUB_ENV planted in the job" \
                   "m19h:must not change how its steps run:BR19h:BASH_ENV exported in the job" \
                   "m15:mutant-free:BR15:the every-PR selftest step reverted to the full-mutant run" \
                   "m16:full-mutant:BR16:the full self-test removed from the diff-gated job" \
                   "m17:the run step's body must be exactly:BR17:an early exit 0 planted before the final exit" \
                   "m17b:the run step's body must be exactly:BR17b:[ \"\$rc\" -eq 3 ] || exit 0 planted after the harness line" \
                   "m17c:must stay a visible warning:BR17c:the warning condition widened so its exit 0 greens every failure" \
                   "m17d:the run step's body must be exactly:BR17d:rc=0 planted after the harness line (it resets the verdict)" \
                   "m17e:the run step's body must be exactly:BR17e:exit 0 planted before the harness line" \
                   "m17f:must stay a visible warning:BR17f:NO CELL RAN removed from the warning's echo" \
                   "m17g:the run step's body must be exactly:BR17g:a comment then rc=0 planted after the harness line (a comment does not end the block)" \
                   "m18:must be gated:BR18:the full self-test's if: set to false" \
                   "m18b:must be gated:BR18b:the full self-test's if: false hiding the gate text in a trailing comment" \
                   "m18c:must be gated:BR18c:the live step's if: line commented out" \
                   "m10:must be the pinned pair:BR10:the final exit made a constant exit 0" \
                   "m11:must be the pinned pair:BR11:the run line masked with || true" \
                   "m12:must stay a visible warning:BR12:the exit-3 warning removed (a silent green)" \
                   "m13:and the harness conformance/boundary-redteam.sh (diff lines:BR13:the harness dropped from the diff gate" \
                   "m14:must name SWAS-354:BR14:the report-only expiry card removed" \
                   "m1:exactly one 'boundary-redteam' job:BR1:the boundary-redteam job deleted" \
                   "m2:timeout-minutes bound:BR2:the timeout removed" \
                   "m3:must be diff-gated:BR3:the diff gate narrowed to the harness alone" \
                   "m4:must print an explicit:BR4:the skip made silent" \
                   "m5:does not name boundary-redteam in its needs:BR5:the job unwired from the required aggregator" \
                   "m6:carries continue-on-error:BR6:continue-on-error added" \
                   "m7:must carry --report-only until slice 352b:BR7:--report-only removed before the default lands" \
                   "m8:must be gated on steps.gate.outputs.live:BR8:the live steps ungated from the diff gate"; do
        _br_f=${_br_m%%:*}; _br_r=${_br_m#*:}; _br_want=${_br_r%%:*}; _br_r=${_br_r#*:}
        _br_id=${_br_r%%:*}; _br_desc=${_br_r#*:}
        if cmp -s "$_br_real" "$d/br/$_br_f.yml"; then
          echo "selftest FAIL: $_br_id — the mutant equals the original (nothing to mutate; the job is not pinned)"; sf=1
        elif _br_o=$(check_boundary_redteam_step "$d/br/$_br_f.yml" 2>&1); then
          echo "selftest FAIL: $_br_id — $_br_desc was NOT caught"; sf=1
        elif _has "$_br_o" "$_br_want"; then
          echo "selftest PASS: $_br_id — $_br_desc -> RED, naming '$_br_want'"
        else echo "selftest FAIL: $_br_id — $_br_desc reds without naming '$_br_want': $_br_o"; sf=1; fi
      done
      # BR0m, BR53-BR98 (SWAS-552, rev 1.3; BR94-BR98 and their -M mutants are the fail-closed captures, see below) — the on-demand macOS workflow (boundary-redteam-macos.yml). BR0m is the positive control on the REAL pair; each mutant is a SCRATCH COPY of the macOS workflow (or, for
      # BR74, of ci.yml) graded by check_boundary_macos_leg directly and must red AND name its cause. Runner: BR53 the KIT_CI_RUNNER-style expression, BR54 macos-latest. Settings: BR55 continue-on-error removed, BR56 the
      # timeout, BR57 the job permission widened, BR88 the workflow permission widened. Trigger: BR59 adds pull_request, BR60 adds push. Spelling: BR61 an unpinned action, BR62 a quoted uses value, BR63 a flow-style
      # key, BR64 a quoted key. Checkout: BR58 persist-credentials moved off the checkout step, BR65 another SHA than Linux's. Inheritance: BR66 a shell: key, BR67 a second env: key, BR68 a GITHUB_ENV write, BR69 a
      # second GITHUB_PATH write, BR70 the profile input on a run line. Resolver: BR71 PROFILE env renamed, BR72 the unknown-profile arm exits 0, BR75 a subset-rule breach. Parity: BR73 a cell dropped from full,
      # BR74 a cell added on the Linux side only. Graded body: BR76 a leg dropped, BR77 a constant exit code graded, BR78 bad=1 at the start, BR79 exit before the loop, BR80 a stray exit 0, BR81 a changed step if:.
      # Extras: BR82 the mask dropped, BR83 the step if: changed, BR84 an unlisted harness line. Others: BR85 retention-days removed, BR86 the ripgrep checksum altered, BR87 the jq presence check removed, BR89 a second
      # job appended, BR90 the file absent. Extras run body (fix round 2): BR99 a bash-spelled line, BR100 an sh ./ line, BR101 a curl line, BR102 a chained command on a candidate-shaped line, BR103 the clean candidate line stays green. Candidate-line allowlist (fix round 4): BR104 a single &, BR105 <(, BR106 >(, BR107 an unclosed heredoc, BR108 a redirect into leg-1.out, BR109 >> the step summary, BR110 --measure, BR111 a backtick, BR112 a dollar-paren, BR113 a pipe, BR114 &&, BR115 a redirect into C42R.out (other case), each with its -M mutant (BRMT/BRMM/BRMG rule tags); BR116 a fresh macos-out redirect stays green. SWAS-564 (the eight pinned C73 candidate lines): BR117-BR132, each load-bearing cell with its -M mutant (see the BR117-BR132 block below). SWAS-543 (the macOS-only cells C42k, C42m, C42z): BR136, a listed cell missing from both the full and the 543 arm reds with the refusal's own message, with its -M mutant (BRMK).
      mkdir -p "$d/bm"
      _bq_mac="$_kr/.github/workflows/$KIT_MACOS_WORKFLOW"
      _bq_in() { awk "$1" "$_bq_mac"; }   # <awk program>: a rewrite of the real macOS workflow
      if check_boundary_macos_leg "$_br_real" "$_bq_mac" >/dev/null 2>&1; then
        echo "selftest PASS: BR0m — the real macOS workflow is dispatch-only, the literal macos-15, report-only, bounded, least-privilege, pinned, exact in its steps and in parity with the Linux job"
        _bq_in '/^    runs-on:/ { print "    runs-on: ${{ vars.KIT_CI_RUNNER || \047macos-15\047 }}"; next } { print }' > "$d/bm/m53.yml"
        _bq_in '/^    runs-on:/ { print "    runs-on: macos-latest"; next } { print }' > "$d/bm/m54.yml"
        _bq_in '/^    continue-on-error:/ { next } { print }' > "$d/bm/m55.yml"
        _bq_in '/^    timeout-minutes:/ { print "    timeout-minutes: 45"; next } { print }' > "$d/bm/m56.yml"
        _bq_in '/^      contents: read$/ { print "      contents: write"; next } { print }' > "$d/bm/m57.yml"
        _bq_in '/^          persist-credentials: false/ { next } { print } /^          node-version: / { print "          persist-credentials: false" }' > "$d/bm/m58.yml"
        _bq_in '/^on:$/ { print; print "  pull_request:"; next } { print }' > "$d/bm/m59.yml"
        _bq_in '/^on:$/ { print; print "  push:"; next } { print }' > "$d/bm/m60.yml"
        _bq_in '/uses: actions\/upload-artifact@/ { sub(/@[0-9a-f]+/, "@v4") } { print }' > "$d/bm/m61.yml"
        _bq_in '/uses: actions\/upload-artifact@/ { sub(/uses: /, "uses: \"") ; sub(/  # v4/, "\"  # v4") } { print }' > "$d/bm/m62.yml"
        _bq_in '/^    permissions:$/ { print "    permissions: { contents: read }"; getline; next } { print }' > "$d/bm/m63.yml"
        _bq_in '/^    runs-on:/ { print "    \"runs-on\": macos-15"; next } { print }' > "$d/bm/m64.yml"
        _bq_in '/uses: actions\/checkout@/ { sub(/@[0-9a-f]+/, "@0000000000000000000000000000000000000000") } { print }' > "$d/bm/m65.yml"
        _bq_in '/name: Install Node 24/ { print; print "        shell: sh"; next } { print }' > "$d/bm/m66.yml"
        _bq_in '/name: Tools / { print; print "        env:"; next } { print }' > "$d/bm/m67.yml"
        _bq_in '/^          bad=0$/ { print; print "          echo y >> \"$GITHUB_ENV\""; next } { print }' > "$d/bm/m68.yml"
        _bq_in '/^          echo "C42R real-path cell, alone/ { print "          echo /x >> \"$GITHUB_PATH\"" } { print }' > "$d/bm/m69.yml"
        _bq_in '/^          cells=[$]\(cat / { print "          cells=${{ inputs.profile }}"; next } { print }' > "$d/bm/m70.yml"
        _bq_in '/^          PROFILE: / { sub(/PROFILE: /, "PROFILEX: ") } { print }' > "$d/bm/m71.yml"
        _bq_in '/^            [*]\) echo "::error::unknown profile"; exit 1 ;;$/ { print "            *) echo \"::error::unknown profile\"; exit 0 ;;"; next } { print }' > "$d/bm/m72.yml"
        _bq_in '/^            full\) cells=/ { sub(/,C42s/, "") } { print }' > "$d/bm/m73.yml"
        # BR74 is the witness for design 8's control: a macOS-only listed cell (C42z) added to the Linux list reds by parity
        awk '/--measure / && /leg[.]out" 2>&1/ { sub(/,C73F >/, ",C73F,C42z >") } { print }' "$_br_real" > "$d/bm/c74.yml"
        _bq_in '/^            534\) cells=/ { sub(/ ;;/, ",C99 ;;") } { print }' > "$d/bm/m75.yml"
        _bq_in '/for s in / { sub(/ "[$]RUNNER_TEMP\/c42\/candidate-desc[.]json"; do/, "; do") } { print }' > "$d/bm/m76.yml"
        _bq_in '/--leg-verdict/ && /^ +sh / { sub(/--leg-verdict "[$]rc"/, "--leg-verdict 0") } { print }' > "$d/bm/m77.yml"
        _bq_in '/^          bad=0$/ { print "          bad=1"; next } { print }' > "$d/bm/m78.yml"
        _bq_in '/^          exit "[$]bad"$/ { next } /^          for s in / { print "          exit \"$bad\"" } { print }' > "$d/bm/m79.yml"
        _bq_in '/^          done$/ { print "          exit 0" } { print }' > "$d/bm/m80.yml"
        _bq_in '/name: macOS boundary red-team — graded/ { g = 1 } g && /^        if: / { print "        if: always()"; g = 0; next } { print }' > "$d/bm/m81.yml"
        _bq_in '/--measure C42R / { sub(/ [|][|] :$/, "") } { print }' > "$d/bm/m82.yml"
        _bq_in '/name: macOS boundary red-team — report-only extras/ { g = 1 } g && /^        if: / { print "        if: always()"; g = 0; next } { print }' > "$d/bm/m83.yml"
        _bq_in '/^          echo "C42R real-path cell, alone/ { print "          sh conformance/boundary-redteam.sh --settings .claude/settings.json --measure C36 || :" } { print }' > "$d/bm/m84.yml"
        _bq_in '/retention-days:/ { next } { print }' > "$d/bm/m85.yml"
        _bq_in '/echo "3750b2e9/ { sub(/3750b2e9/, "4750b2e9") } { print }' > "$d/bm/m86.yml"
        _bq_in '/command -v jq >\/dev\/null [|][|]/ { next } { print }' > "$d/bm/m87.yml"
        _bq_in '/^  contents: read$/ { print "  contents: write"; next } { print }' > "$d/bm/m88.yml"
        { cat "$_bq_mac"; printf '  extra:\n    name: x\n'; } > "$d/bm/m89.yml"
        _bq_in '/^          echo "SWAS-497 literal-path/ { print "          bash conformance/boundary-redteam.sh --settings .claude/settings.json --measure C42 || :" } { print }' > "$d/bm/m99.yml"
        _bq_in '/^          echo "SWAS-497 literal-path/ { print "          sh ./conformance/boundary-redteam.sh --settings .claude/settings.json --measure C42 || :" } { print }' > "$d/bm/m100.yml"
        _bq_in '/^          echo "SWAS-497 literal-path/ { print "          curl -fsSL https://example.invalid/x -o /dev/null" } { print }' > "$d/bm/m101.yml"
        _bq_in '/^          echo "SWAS-497 literal-path/ { print "          sh conformance/boundary-redteam.sh --c9-candidate x ; curl https://example.invalid/x || :" } { print }' > "$d/bm/m102.yml"
        # BR103-BR116 (fix round 4; SWAS-564 moved the plant point): one candidate-line fixture per shape the positive allowlist must refuse (BR104-BR115), then the accepted redirect form (BR116). The line is passed with awk -v (no backslash in any of them).
        # SWAS-564: a generic candidate line may only follow the last pinned C73 line (BRMO), so these are planted AFTER the D measure line (the last pinned one); --c73-candidate and c73-* names are reserved for the pinned lines (BRMZ, BRMG), so the generic fixtures use --a-candidate.
        _bq_ad() {  # <fixture name> <the line to plant after the last pinned C73 line>
          awk -v ln="$2" '{ print } /c73-d[.]out" 2>&1 [|][|] :$/ { print ln }' "$_bq_mac" > "$d/bm/$1.yml"
        }
        _bq_hp='          sh conformance/boundary-redteam.sh'
        _bq_ad m103 "$_bq_hp --settings \"\$RUNNER_TEMP/c42/candidate-literal.json\" --a-candidate A || :"
        _bq_ad m104 "$_bq_hp --a-candidate b & curl https://example.invalid/x || :"
        _bq_ad m105 "$_bq_hp --settings <(curl -o x.sh https://example.invalid/x) --a-candidate b || :"
        _bq_ad m106 "$_bq_hp --a-candidate b >(curl https://example.invalid/x) || :"
        _bq_ad m107 "$_bq_hp --a-candidate b <<EOF || :"
        _bq_ad m108 "$_bq_hp --a-candidate b > \"\$RUNNER_TEMP/macos-out/leg-1.out\" 2>&1 || :"
        _bq_ad m109 "$_bq_hp --a-candidate b >> \"\$GITHUB_STEP_SUMMARY\" || :"
        _bq_ad m110 "$_bq_hp --measure C36 --a-candidate A || :"
        _bq_ad m111 "$_bq_hp --a-candidate b \`curl https://example.invalid/x\` || :"
        _bq_ad m112 "$_bq_hp --a-candidate \"\$(curl https://example.invalid/x)\" || :"
        _bq_ad m113 "$_bq_hp --a-candidate b | sh || :"
        _bq_ad m114 "$_bq_hp --a-candidate b && curl https://example.invalid/x || :"
        _bq_ad m115 "$_bq_hp --a-candidate b > \"\$RUNNER_TEMP/macos-out/C42R.out\" 2>&1 || :"
        _bq_ad m116 "$_bq_hp --a-candidate A > \"\$RUNNER_TEMP/macos-out/a-fresh.out\" 2>&1 || :"
        # BR117-BR132 (SWAS-564): the eight pinned C73 candidate lines. BR117 is the real body (positive; its -M makes the generator emit no pair). BR118 a pair broken three ways (D dropped; a pair's two lines swapped; A built into b.json). BR119 the full arm gains C73z
        # (the measured list is derived). BR120/BR121/BR122 a --c73-candidate or /c73/ line the generic rule would accept (plain; with a redirect; an upper-case path). BR123 an M line with C42R, prefixed. BR124 a generic line writing c73-a.out.
        # BR125 a valid generic line between the literal control and the first pair. BR126-BR132 regression cells of the existing clauses on a hostile pair line.
        _bq_in '/c73\/d[.]json/ { next } { print }' > "$d/bm/m118.yml"
        _bq_in '/--c73-candidate A / { h = $0; next } /c73-a[.]out/ { print; print h; next } { print }' > "$d/bm/m118b.yml"
        _bq_in '/--c73-candidate B / { sub(/--c73-candidate B /, "--c73-candidate A ") } { print }' > "$d/bm/m118c.yml"
        _bq_in '/^            full\) cells=/ { sub(/ ;;/, ",C73z ;;") } { print }' > "$d/bm/m119.yml"
        _bq_ad m120 "$_bq_hp --c73-candidate A --settings \"\$RUNNER_TEMP/c73/b.json\" || :"
        _bq_ad m121 "$_bq_hp --c73-candidate A --settings \"\$RUNNER_TEMP/c73/b.json\" > \"\$RUNNER_TEMP/macos-out/x.out\" 2>&1 || :"
        _bq_ad m122 "$_bq_hp --x-candidate --settings \"\$RUNNER_TEMP/C73/y.json\" || :"
        _bq_in '/--settings "[$]RUNNER_TEMP\/c73\/a[.]json" --measure / { sub(/--measure /, "--measure C42R,") } { print }' > "$d/bm/m123.yml"
        _bq_ad m124 "$_bq_hp --x-candidate > \"\$RUNNER_TEMP/macos-out/c73-a.out\" 2>&1 || :"
        _bq_in '{ print } /candidate-literal[.]json" --measure C42 [|][|] :$/ { print "          sh conformance/boundary-redteam.sh --a-candidate b || :" }' > "$d/bm/m125.yml"
        _bq_in '/--c73-candidate A / { sub(/"[$]RUNNER_TEMP\/c73\/a[.]json"/, "\"$GITHUB_ENV\"") } { print }' > "$d/bm/m126.yml"
        _bq_in '/--c73-candidate A / { sub(/"[$]RUNNER_TEMP\/c73\/a[.]json"/, "\"$GITHUB_PATH\"") } { print }' > "$d/bm/m126b.yml"
        _bq_in '/--c73-candidate A / { sub(/ [|][|] :$/, " <<J || :") } { print }' > "$d/bm/m127.yml"
        _bq_ad m128 "          jq '.sandbox.filesystem.denyWrite += [\"x\"]' .claude/settings.json > \"\$RUNNER_TEMP/c73/a.json\" || :"
        _bq_in '/--c73-candidate A / { sub(/ [|][|] :$/, " ; curl https://example.invalid/x || :") } { print }' > "$d/bm/m129.yml"
        _bq_in '/--c73-candidate A / { sub(/ [|][|] :$/, " && curl https://example.invalid/x || :") } { print }' > "$d/bm/m129b.yml"
        _bq_in '/--c73-candidate A / { sub(/ [|][|] :$/, " | sh || :") } { print }' > "$d/bm/m129c.yml"
        _bq_in '/--c73-candidate A / { sub(/ [|][|] :$/, " & curl https://example.invalid/x || :") } { print }' > "$d/bm/m129d.yml"
        _bq_in '/--c73-candidate A / { sub(/--settings [.]claude\/settings[.]json/, "--settings <(cat .claude/settings.json)") } { print }' > "$d/bm/m130.yml"
        _bq_in '/--c73-candidate A / { sub(/ > "/, " > >(tee x) > \"") } { print }' > "$d/bm/m130b.yml"
        _bq_in '/--c73-candidate A / { sub(/c73\/a[.]json/, "c42/candidate.json") } { print }' > "$d/bm/m131.yml"
        _bq_in '/--c73-candidate A / { sub(/ > "/, " >> \"") } { print }' > "$d/bm/m131b.yml"
        _bq_in '/--c73-candidate A / { sub(/c73\/a[.]json/, "c73/../a.json") } { print }' > "$d/bm/m131c.yml"
        _bq_in '/--c73-candidate A / { sub(/[$]RUNNER_TEMP\/c73/, "${RUNNER_TEMP}/c73") } { print }' > "$d/bm/m131d.yml"
        _bq_in '/--c73-candidate A / { sub(/ > "/, " --stub x > \"") } { print }' > "$d/bm/m132.yml"
        _bq_in '/c73-a[.]out/ { sub(/--measure C73k/, "--measure C1,C73k") } { print }' > "$d/bm/m132b.yml"
        _bq_in '/c73-a[.]out/ { sub(/C73F >/, "C73F,C36 >") } { print }' > "$d/bm/m132c.yml"
        _bq_in '/c73-a[.]out/ { sub(/ > "/, " --report-only > \"") } { print }' > "$d/bm/m132d.yml"
        _bq_in '/^          echo "C42R real-path cell, alone/ { print "          echo ${{ inputs.profile }}" } { print }' > "$d/bm/m91.yml"
        _bq_in '/^        description: / { sub(/Which slice/, "Which inputs.profile slice") } { print }' > "$d/bm/m92.yml"
        _bq_in '/^          echo "C42R real-path cell, alone/ { print "          # ${{ inputs.profile }}" } { print }' > "$d/bm/m93.yml"
        # BR133-BR135 (SWAS-914, errata E1): the bash 3.2 parse step. BR133 missing (the step's three lines dropped), BR134 masked (|| : on its run line), BR135 moved after the extras (its three lines held, then printed before the upload step).
        _bq_in '/^      - name: bash 3[.]2 parse/ { skip = 3 } skip > 0 { skip--; next } { print }' > "$d/bm/m133.yml"
        _bq_in '/^        run: sh conformance\/bash32-parse[.]sh$/ { print $0 " || :"; next } { print }' > "$d/bm/m134.yml"
        # BR136 (SWAS-543): the macOS-only cells. The fixture rewrites the full and 543 arms itself (every listed id stripped, then C42k and C42m put back after C42s), so it holds whatever the real workflow lists: C42z is missing from BOTH arms (the subset rule stays quiet), and the refusal's own message must be what reds
        _bq_in '/^            (full|543)\) cells=/ { gsub(/,C42[kmz]/, ""); sub(/,C42s/, ",C42s,C42k,C42m") } { print }' > "$d/bm/m136.yml"
        _bq_in '/^      - name: bash 3[.]2 parse/ { hold = 3 } hold > 0 { held = held $0 "\n"; hold--; next } /^      - name: Upload the macOS readings/ { printf "%s", held } { print }' > "$d/bm/m135.yml"
        # each row is file|want|id|description, split on '|' (a separator no want or description holds; the descriptions carry ':' and quotes)
        for _bq_m in "m53|must run on the LITERAL|BR53|runs-on rewritten to a KIT_CI_RUNNER-style expression" \
                     "m54|must run on the LITERAL|BR54|runs-on rewritten to macos-latest" \
                     "m55|must carry job-level|BR55|job-level continue-on-error removed" \
                     "m56|exactly one 'timeout-minutes|BR56|the timeout changed to 45" \
                     "m57|'contents: read' at the workflow level|BR57|the job permission widened to contents: write" \
                     "m58|checkout step|BR58|persist-credentials: false moved off the checkout step onto setup-node's with:" \
                     "m59|on: block|BR59|a pull_request trigger added" \
                     "m60|on: block|BR60|a push trigger added" \
                     "m61|in any spelling|BR61|upload-artifact unpinned (@v4)" \
                     "m62|in any spelling|BR62|a quoted uses value (a spelling the plain pin scan would miss)" \
                     "m63|flow-style or quoted key|BR63|a flow-style permissions key" \
                     "m64|flow-style or quoted key|BR64|a quoted runs-on key" \
                     "m65|not the same pinned SHA as the Linux|BR65|checkout given a different SHA than the Linux job's" \
                     "m66|must not change how its steps run|BR66|a shell: key added to a step" \
                     "m67|must not change how its steps run|BR67|a second env: key (only the resolver's PROFILE is allowed)" \
                     "m68|must not change how its steps run|BR68|a GITHUB_ENV write planted in the graded step" \
                     "m69|must not change how its steps run|BR69|a second GITHUB_PATH write" \
                     "m70|GitHub expression|BR70|the profile input on a run line directly (script injection)" \
                     "m71|profile resolver step|BR71|the resolver's env variable renamed (the case would read an empty subject)" \
                     "m72|profile resolver step|BR72|the unknown-profile arm made to exit 0" \
                     "m73|full profile's cell set differs|BR73|a cell dropped from the full profile (parity)" \
                     "c74|full profile's cell set differs|BR74|a macOS-only listed cell (C42z) added to the Linux list reds by parity (design 8's control)" \
                     "m75|subset rule|BR75|a profile arm with a cell the full profile lacks" \
                     "m76|graded legs step|BR76|a leg dropped from the graded loop" \
                     "m77|graded legs step|BR77|the --leg-verdict call made to grade a constant exit code" \
                     "m78|graded legs step|BR78|bad=1 at the start of the graded step" \
                     "m79|graded legs step|BR79|exit \"\$bad\" moved before the legs loop" \
                     "m80|graded legs step|BR80|a stray exit 0 planted before done" \
                     "m81|graded legs step|BR81|the graded step's if: changed to always()" \
                     "m82|report-only extra|BR82|the C42R extra un-masked (|| : dropped)" \
                     "m83|extras step's name and if|BR83|the extras step's if: changed to always()" \
                     "m84|report-only extra|BR84|an unlisted harness line (C36) in the extras" \
                     "m85|artifact upload step|BR85|retention-days removed from the upload" \
                     "m86|tools step|BR86|the ripgrep checksum altered" \
                     "m87|tools step|BR87|the jq presence check removed" \
                     "m88|'contents: read' at the workflow level|BR88|the workflow permission widened to contents: write" \
                     "m89|artifact upload step|BR89|a second job appended to the file" \
                     "m90|is absent|BR90|the macOS workflow file absent from a kit tree" \
                     "m91|GitHub expression|BR91|a dollar-brace expression in a run body (the profile input in an echo line)" \
                     "m92|must appear exactly once|BR92|the profile input named a second time outside the resolver's env" \
                     "m93|GitHub expression|BR93|a comment line holding the profile input inside a run body (GitHub still expands it)" \
                     "m99|extras step's run body|BR99|a bash-spelled harness line planted in the extras step" \
                     "m100|extras step's run body|BR100|an sh ./conformance spelled harness line planted in the extras step" \
                     "m101|extras step's run body|BR101|an arbitrary curl line planted in the extras step" \
                     "m102|extras step's run body|BR102|a candidate-shaped harness line with a ; command chained before the mask" \
                     "m104|extras step's run body|BR104|a candidate line with a single & chaining a command" \
                     "m105|extras step's run body|BR105|a candidate line with a <( process substitution" \
                     "m106|extras step's run body|BR106|a candidate line with a >( process substitution" \
                     "m107|extras step's run body|BR107|a candidate line opening a heredoc that never closes" \
                     "m108|extras step's run body|BR108|a candidate line redirecting into the graded legs' leg-1.out" \
                     "m109|extras step's run body|BR109|a candidate line appending to the step summary" \
                     "m110|extras step's run body|BR110|a candidate line carrying --measure (an unlisted cell)" \
                     "m111|extras step's run body|BR111|a candidate line with a backtick command" \
                     "m112|extras step's run body|BR112|a candidate line with a dollar-paren command" \
                     "m113|extras step's run body|BR113|a candidate line piping into sh" \
                     "m114|extras step's run body|BR114|a candidate line chaining with &&" \
                     "m115|extras step's run body|BR115|a candidate line redirecting into C42R.out (the C42R output, in another case)" \
                     "m118|extras step's run body|BR118|the D candidate pair missing (three pairs, not four)" \
                     "m118b|extras step's run body|BR118b|a pair's build and measure lines swapped" \
                     "m118c|extras step's run body|BR118c|candidate A built into b.json (a pair's letter mismatched)" \
                     "m119|or one of the eight pinned SWAS-564 C73 candidate lines|BR119|the full arm gaining C73z while the pinned measure lines keep the old cell list" \
                     "m120|extras step's run body|BR120|a --c73-candidate line the generic rule would accept (no redirect, a foreign c73/ settings file)" \
                     "m121|extras step's run body|BR121|the same --c73-candidate line with a fresh macos-out redirect" \
                     "m122|extras step's run body|BR122|a generic candidate line naming an upper-case C73/ path" \
                     "m123|or one of the eight pinned SWAS-564 C73 candidate lines|BR123|the pinned A measure line with C42R, prefixed to its cell list (a near-miss)" \
                     "m124|extras step's run body|BR124|a generic candidate line writing c73-a.out" \
                     "m125|may only follow the last pinned|BR125|a valid generic candidate line between the literal control and the first pair" \
                     "m126|must not change how its steps run|BR126|the A build redirected to the GITHUB_ENV file" \
                     "m126b|must not change how its steps run|BR126b|the A build redirected to the GITHUB_PATH file" \
                     "m127|extras step's run body|BR127|a heredoc opened on the A build line" \
                     "m128|extras step's run body|BR128|a jq line (not the harness) building a c73 settings file" \
                     "m129|extras step's run body|BR129|a ; command chained after the A build line" \
                     "m129b|extras step's run body|BR129b|a && command chained after the A build line" \
                     "m129c|extras step's run body|BR129c|a pipe into sh after the A build line" \
                     "m129d|extras step's run body|BR129d|a single & command after the A build line" \
                     "m130|extras step's run body|BR130|a <( process substitution as the A build's settings file" \
                     "m130b|extras step's run body|BR130b|a >( process substitution as the A build's redirect" \
                     "m131|extras step's run body|BR131|the A build writing outside c73/" \
                     "m131b|extras step's run body|BR131b|the A build appending with >>" \
                     "m131c|extras step's run body|BR131c|the A build writing through a .. path" \
                     "m131d|extras step's run body|BR131d|the A build naming the RUNNER_TEMP brace form" \
                     "m132|extras step's run body|BR132|an extra --stub flag on the A build line" \
                     "m132b|report-only extra|BR132b|a non-C73 cell (C1) on the A measure line" \
                     "m132c|report-only extra|BR132c|a non-C73 cell (C36) appended to the A measure list" \
                     "m132d|report-only extra|BR132d|an extra --report-only flag on the A measure line" \
                     "m133|exactly eight steps|BR133|the bash 3.2 parse step missing (SWAS-914)" \
                     "m134|bash 3.2 parse step|BR134|the bash 3.2 parse step masked with || : (SWAS-914)" \
                     "m135|bash 3.2 parse step|BR135|the bash 3.2 parse step moved after the extras (SWAS-914)" \
                     "m136|a macOS-only graded cell is missing from the full profile|BR136|C42z dropped from the full and 543 arms (the refusal's own message, before parity; SWAS-543)"; do
          _bq_f=${_bq_m%%|*}; _bq_r=${_bq_m#*|}; _bq_want=${_bq_r%%|*}; _bq_r=${_bq_r#*|}
          _bq_id=${_bq_r%%|*}; _bq_desc=${_bq_r#*|}
          _bq_ci="$_br_real"; _bq_mf="$d/bm/$_bq_f.yml"
          case "$_bq_f" in
            c*) _bq_ci="$d/bm/$_bq_f.yml"; _bq_mf="$_bq_mac" ;;
          esac
          if [ "$_bq_ci" = "$_br_real" ] && cmp -s "$_bq_mac" "$_bq_mf"; then
            echo "selftest FAIL: $_bq_id — the mutant equals the original (nothing to mutate; the macOS workflow is not pinned there)"; sf=1
          elif [ "$_bq_ci" != "$_br_real" ] && cmp -s "$_br_real" "$_bq_ci"; then
            echo "selftest FAIL: $_bq_id — the mutant equals the original (nothing to mutate; the Linux cell list is not pinned there)"; sf=1
          elif _bq_o=$(check_boundary_macos_leg "$_bq_ci" "$_bq_mf" 2>&1); then
            echo "selftest FAIL: $_bq_id — $_bq_desc was NOT caught"; sf=1
          elif _has "$_bq_o" "$_bq_want"; then
            echo "selftest PASS: $_bq_id — $_bq_desc -> RED, naming '$_bq_want'"
          else echo "selftest FAIL: $_bq_id — $_bq_desc reds without naming '$_bq_want': $_bq_o"; sf=1; fi
        done
        # BR94-BR98 (+ their -M mutants) — the fail-closed captures. BR94/BR96/BR97/BR98 cannot be reached by rewriting the INPUT (an awk that dies on a real file needs a different awk), so each runs a throwaway
        # copy of the SHIPPED function text whose awk program is broken by a sed (the one-true-awk failure, reproduced), and must red naming its cause. BR95 is reachable knob-free: a workflow whose checkout and
        # setup-node uses lines name another pinned action. Each -M mutant weakens the tagged guard in the function copy and must NOT name the cause (the guard is what carries the red).
        _bq_in '/uses: actions\/(checkout|setup-node)@/ { sub(/actions\/(checkout|setup-node)@/, "actions/cache@") } { print }' > "$d/bm/m95.yml"
        _bq_fn=$(awk '/^check_boundary_macos_leg\(\) \{/ { p = 1 } p { print } p && /^\}/ { exit }' "$0")
        _bq_fc() {  # <id> <fixture> <awk-break sed|-> <guard-weaken sed|-> <want> <what> [<beyond: rc0 (default), or text>]: the shipped function, run on <fixture>; with a weaken program it is a mutant (must not name <want>, must have RUN to its end with no eval error, and must show <beyond>, the proof it got past the weakened guard), else a cell (must red naming <want>)
          if [ -z "$_bq_fn" ]; then echo "selftest FAIL: $1 — the shipped check_boundary_macos_leg could not be extracted from $0"; sf=1; return 0; fi
          _bf_t=$_bq_fn
          if [ "$3" != - ]; then
            _bf_t=$(printf '%s\n' "$_bf_t" | sed "$3")
            if [ "$_bf_t" = "$_bq_fn" ]; then echo "selftest FAIL: $1 — the awk-break rewrite equals the shipped function (a tag or a pattern is gone)"; sf=1; return 0; fi
          fi
          if [ "$4" != - ]; then
            _bf_w=$(printf '%s\n' "$_bf_t" | sed "$4")
            if [ "$_bf_w" = "$_bf_t" ]; then echo "selftest FAIL: $1 — the guard-weaken rewrite equals the function it weakens (a tag or a pattern is gone)"; sf=1; return 0; fi
            _bf_t=$_bf_w
          fi
          # the subshell drops the inherited function first, so a rewrite that fails to evaluate cannot fall back to the shipped one; the BQ-RAN marker proves the function ran and returned
          if _bf_o=$( ( unset -f check_boundary_macos_leg; eval "$_bf_t"; command -v check_boundary_macos_leg >/dev/null || { echo NOT-DEFINED; exit 97; }; _bf_c=0; check_boundary_macos_leg "$_br_real" "$2" || _bf_c=$?; echo "BQ-RAN rc=$_bf_c"; exit "$_bf_c" ) 2>&1 ); then _bf_rc=0; else _bf_rc=$?; fi
          # a 7th arg 'abort:<text>' is the abort mode: with the guard weakened the run must die under set -u (the measured macOS failure) BEFORE the marker, and say <text>; 'abort:nounset' accepts either shell's wording (bash "unbound variable", dash/ash "parameter not set")
          _bf_ab=
          case "${7:-}" in
            abort:*) _bf_ab=${7#abort:} ;;
          esac
          if [ -n "$_bf_ab" ] && [ "$4" = - ]; then echo "selftest FAIL: $1 — $6: the abort mode is for a mutant (a guard-weaken program) only"; sf=1; return 0; fi
          case "$_bf_o" in
            *"BQ-RAN rc="*)
              if [ -n "$_bf_ab" ]; then echo "selftest FAIL: $1 — $6: the weakened function ran to its end, but the set -u abort was expected: $_bf_o"; sf=1; return 0; fi ;;
            *)
              if [ -z "$_bf_ab" ]; then echo "selftest FAIL: $1 — $6: the rewritten function did not run to its end (no BQ-RAN marker): $_bf_o"; sf=1; return 0; fi ;;
          esac
          if [ "$4" != - ]; then
            case "$_bf_o" in
              *"syntax error"*|*"not found"*|*"unexpected"*|*NOT-DEFINED*) echo "selftest FAIL: $1 — $6: the weakened function failed to evaluate or run, so a missing '$5' proves nothing: $_bf_o"; sf=1; return 0 ;;
              *"$5"*) echo "selftest FAIL: $1 — $6: the guard is weakened and the red still names '$5', so the guard is not what carries it"; sf=1; return 0 ;;
            esac
            case "${7:-rc0}" in
              rc0) _bf_b="BQ-RAN rc=0" ;;
              abort:nounset) _bf_b="unbound variable' (bash) or 'parameter not set" ;;
              abort:*) _bf_b=$_bf_ab ;;
              *) _bf_b=$7 ;;
            esac
            # the token 'nounset' matches EXACTLY two phrases and no others: bash's "unbound variable" and dash's/ash's "parameter not set"; the PASS line prints the one that matched
            _bf_hit=
            case "$_bf_ab" in
              nounset)
                case "$_bf_o" in
                  *"unbound variable"*) _bf_hit="unbound variable" ;;
                  *"parameter not set"*) _bf_hit="parameter not set" ;;
                esac ;;
              *)
                case "$_bf_o" in
                  *"$_bf_b"*) _bf_hit=$_bf_b ;;
                esac ;;
            esac
            case "$_bf_hit" in
              ?*) echo "selftest PASS: $1 — $6 (guard weakened -> no longer names '$5', and the run reached past it: shows '$_bf_hit'; the guard has teeth)" ;;
              *) echo "selftest FAIL: $1 — $6: the guard is weakened but the run did not show '$_bf_b' (it did not get past the guard as intended): $_bf_o"; sf=1 ;;
            esac
          elif [ "$_bf_rc" = 0 ]; then echo "selftest FAIL: $1 — $6 was NOT caught"; sf=1
          else
            case "$_bf_o" in
              *"$5"*) echo "selftest PASS: $1 — $6 -> RED, naming '$5'" ;;
              *) echo "selftest FAIL: $1 — $6 reds without naming '$5': $_bf_o"; sf=1 ;;
            esac
          fi
        }
        _bq_ws='/# BRMS$/s/if .*; then/if false; then/'
        _bq_wu='/# BRMU$/s/if .*; then/if false; then/'
        _bq_wn='/# BRMN$/s/if .*; then/if false; then/'
        _bq_wx='/# BRMX$/s/\[ "\$_bm_xb" != ok \]/false/'
        _bq_wb='/# BRMB$/s/if .*; then/if false; then/'
        _bq_wr='/# BRMR$/s/_bm_chk/:/'
        _bq_fc BR94 "$_bq_mac" '/# BRMA$/s/print q + 0, fl + 0, ua + 0, uo + 0, ih + 0, be + 0, gp + 0/print q + 0, fl + 0, ua + 0/' - "could not be read (the key-count awk returned 3 fields" "the key-count awk returning 3 fields, not 7"
        _bq_fc BR94-M "$_bq_mac" '/# BRMA$/s/print q + 0, fl + 0, ua + 0, uo + 0, ih + 0, be + 0, gp + 0/print q + 0, fl + 0, ua + 0/' "$_bq_ws" "could not be read (the key-count awk returned 3 fields" "the key-count awk returning 3 fields, not 7" "abort:nounset"
        _bq_fc BR94b "$_bq_mac" '/# BRMA$/s/print q + 0, fl + 0, ua + 0, uo + 0, ih + 0, be + 0, gp + 0/exit 2/' - "the key-count awk returned 0 fields" "the key-count awk dying (the measured macOS failure: an empty capture, 0 fields)"
        _bq_fc BR94b-M "$_bq_mac" '/# BRMA$/s/print q + 0, fl + 0, ua + 0, uo + 0, ih + 0, be + 0, gp + 0/exit 2/' "$_bq_ws" "the key-count awk returned 0 fields" "the key-count awk dying (the measured macOS failure: an empty capture, 0 fields)" "abort:nounset"
        _bq_fc BR95 "$d/bm/m95.yml" - - "the checkout/setup-node scan matched 0 uses: line(s)" "a workflow whose checkout and setup-node uses lines name another pinned action (the same-SHA loop runs zero times)"
        _bq_fc BR95-M "$d/bm/m95.yml" - "$_bq_wu" "the checkout/setup-node scan matched 0 uses: line(s)" "a workflow whose checkout and setup-node uses lines name another pinned action (the same-SHA loop runs zero times)" "the checkout step (persist-credentials"
        _bq_fc BR96 "$_bq_mac" '/# BRMC$/s/print n + 0/print "x"/' - "the report-only extras count could not be read" "the extras-count awk returning a non-integer"
        _bq_fc BR96-M "$_bq_mac" '/# BRMC$/s/print n + 0/print "x"/' "$_bq_wn" "the report-only extras count could not be read" "the extras-count awk returning a non-integer"
        _bq_fc BR97 "$_bq_mac" '/# BRMD$/s/print "ok"/print ""/' - "report-only extra of the macOS workflow must end" "the bad-extras awk returning without its sentinel"
        _bq_fc BR97-M "$_bq_mac" '/# BRMD$/s/print "ok"/print ""/' "$_bq_wx" "report-only extra of the macOS workflow must end" "the bad-extras awk returning without its sentinel"
        _bq_fc BR98 "$_bq_mac" '/# BRME$/s/print "[.]"/print ""/' - "(subset rule; an empty subset scan reads as a failure" "the subset awk returning without its sentinel"
        _bq_fc BR98-M "$_bq_mac" '/# BRME$/s/print "[.]"/print ""/' "$_bq_wb" "(subset rule; an empty subset scan reads as a failure" "the subset awk returning without its sentinel"
        # BR99-BR102 (fix round 2): the extras step's run body is an exact line sequence; each -M weakens the BRMR compare (the _bm_chk call becomes ':') and the rest of the function must then run to its end clean (rc 0)
        for _bq_k in "BR99:m99:a bash-spelled harness line planted in the extras step" "BR100:m100:an sh ./conformance spelled harness line planted in the extras step" "BR101:m101:an arbitrary curl line planted in the extras step" "BR102:m102:a candidate-shaped harness line with a ; command chained before the mask"; do
          _bq_kd=${_bq_k%%:*}; _bq_kr=${_bq_k#*:}; _bq_kf=${_bq_kr%%:*}; _bq_kw=${_bq_kr#*:}
          _bq_fc "$_bq_kd-M" "$d/bm/$_bq_kf.yml" - "$_bq_wr" "extras step's run body" "$_bq_kw"
        done
        # BR104-BR115 -M (fix round 4): each weakens ONE rule of the candidate-line allowlist (BRMT the token classes and the --settings value, BRMM the --measure refusal, BRMG the graded-output-name refusal) so the planted line is dropped
        # like a clean candidate line; the compare then sees the seven fixed lines and the rest of the function must run to its end clean (rc 0), while the shipped function (the cell in the main loop) reds naming the run body
        _bq_wt='/# BRMT$/s/ok = 0/ok = ok/'
        _bq_wm='/# BRMM$/s/ok = 0/ok = ok/'
        _bq_wg='/# BRMG$/s/ok = 0/ok = ok/'
        for _bq_k in "BR104:m104:$_bq_wt:a candidate line with a single & chaining a command" "BR105:m105:$_bq_wt:a candidate line with a <( process substitution" "BR106:m106:$_bq_wt:a candidate line with a >( process substitution" "BR107:m107:$_bq_wt:a candidate line opening a heredoc that never closes" "BR108:m108:$_bq_wg:a candidate line redirecting into the graded legs' leg-1.out" "BR109:m109:$_bq_wt:a candidate line appending to the step summary" "BR110:m110:$_bq_wm:a candidate line carrying --measure (an unlisted cell)" "BR111:m111:$_bq_wt:a candidate line with a backtick command" "BR112:m112:$_bq_wt:a candidate line with a dollar-paren command" "BR113:m113:$_bq_wt:a candidate line piping into sh" "BR114:m114:$_bq_wt:a candidate line chaining with &&" "BR115:m115:$_bq_wg:a candidate line redirecting into C42R.out (the C42R output, in another case)"; do
          _bq_kd=${_bq_k%%:*}; _bq_kr=${_bq_k#*:}; _bq_kf=${_bq_kr%%:*}; _bq_kr=${_bq_kr#*:}; _bq_kw=${_bq_kr#*:}; _bq_ks=${_bq_kr%%:*}
          _bq_fc "$_bq_kd-M" "$d/bm/$_bq_kf.yml" - "$_bq_ks" "extras step's run body" "$_bq_kw"
        done
        # BR116: a candidate line with a redirect to a fresh macos-out name stays green (the positive control for the redirect arm of the allowlist)
        if ! cmp -s "$_bq_mac" "$d/bm/m116.yml" && check_boundary_macos_leg "$_br_real" "$d/bm/m116.yml" >/dev/null 2>&1; then
          echo "selftest PASS: BR116 — a --<id>-candidate line redirecting to a fresh macos-out/*.out name (2>&1 || :) is accepted"
        else echo "selftest FAIL: BR116 — a --<id>-candidate line redirecting to a fresh macos-out/*.out name was refused, or its fixture equals the real file (nothing was planted)"; sf=1; fi
        # BR103: the one shape a slice may add (a --<id>-candidate harness line ending '|| :') stays green, so the exact compare does not block the documented extension
        if ! cmp -s "$_bq_mac" "$d/bm/m103.yml" && check_boundary_macos_leg "$_br_real" "$d/bm/m103.yml" >/dev/null 2>&1; then
          echo "selftest PASS: BR103 — a clean --<id>-candidate harness line added to the extras step is accepted"
        else echo "selftest FAIL: BR103 — a clean --<id>-candidate harness line added to the extras step was refused, or its fixture equals the real file (nothing was planted)"; sf=1; fi
        # BR117 (SWAS-564): the real body (the seven fixed lines, the four pinned pairs, the renamed step) is accepted, and the four build lines are really there (the PASS is not vacuous)
        if check_boundary_macos_leg "$_br_real" "$_bq_mac" >/dev/null 2>&1 && [ "$(awk '/^          sh conformance\/boundary-redteam[.]sh --c73-candidate (A|A1|B|D) --settings [.]claude\/settings[.]json > "[$]RUNNER_TEMP\/c73\/[a-z0-9]+[.]json" [|][|] :$/ { n++ } END { print n + 0 }' "$_bq_mac")" = 4 ]; then
          echo "selftest PASS: BR117 — the extras step's seven fixed lines and the four pinned SWAS-564 C73 candidate pairs (A, A1, B, D) are accepted"
        else echo "selftest FAIL: BR117 — the real extras body with the four pinned C73 candidate pairs was refused, or the four build lines are not there"; sf=1; fi
        # BR117-BR125 -M (SWAS-564): each weakens ONE clause of the new lock and must flip its cell. BR117-M is the one positive-cell mutant (the generator emits no pair, so the real body must now RED); the others weaken a clause so the planted line is
        # dropped or admitted and the rest of the function runs to its end clean (rc 0), while the shipped function (the cell in the main loop) reds naming its cause.
        _bq_fk() {  # <id> <fixture the shipped function accepts> <weaken sed> <want> <what>: the weakened function copy must RUN to its end and RED on the fixture, naming <want>
          if [ -z "$_bq_fn" ]; then echo "selftest FAIL: $1 — the shipped check_boundary_macos_leg could not be extracted from $0"; sf=1; return 0; fi
          _bk_w=$(printf '%s\n' "$_bq_fn" | sed "$3")
          if [ "$_bk_w" = "$_bq_fn" ]; then echo "selftest FAIL: $1 — the weaken rewrite equals the shipped function (a tag or a pattern is gone)"; sf=1; return 0; fi
          if _bk_o=$( ( unset -f check_boundary_macos_leg; eval "$_bk_w"; command -v check_boundary_macos_leg >/dev/null || { echo NOT-DEFINED; exit 97; }; _bk_c=0; check_boundary_macos_leg "$_br_real" "$2" || _bk_c=$?; echo "BQ-RAN rc=$_bk_c"; exit "$_bk_c" ) 2>&1 ); then _bk_rc=0; else _bk_rc=$?; fi
          case "$_bk_o" in
            *"syntax error"*|*"not found"*|*NOT-DEFINED*) echo "selftest FAIL: $1 — $5: the weakened function failed to evaluate, so a red proves nothing: $_bk_o"; sf=1; return 0 ;;
            *"BQ-RAN rc="*) ;;
            *) echo "selftest FAIL: $1 — $5: the weakened function did not run to its end (no BQ-RAN marker): $_bk_o"; sf=1; return 0 ;;
          esac
          if [ "$_bk_rc" = 0 ]; then echo "selftest FAIL: $1 — $5: the weakened function still accepts the real body, so the cell has no teeth"; sf=1; return 0; fi
          case "$_bk_o" in
            *"$4"*) echo "selftest PASS: $1 — $5 (clause weakened -> the real body REDs, naming '$4'; the cell has teeth)" ;;
            *) echo "selftest FAIL: $1 — $5: the weakened function reds without naming '$4': $_bk_o"; sf=1 ;;
          esac
        }
        _bq_wz='/# BRMZ$/s/ok = 0/ok = ok/'
        _bq_fk BR117-M "$_bq_mac" '/# BRMP$/s/in A A1 B D;/in;/' "or one of the eight pinned SWAS-564 C73 candidate lines" "the generator emitting no candidate pair"
        _bq_fc BR118-M "$d/bm/m118.yml" - '/# BRMP$/s/in A A1 B D;/in A A1 B;/' "extras step's run body" "the generator emitting three pairs (D dropped), so a body missing D reads as pinned"
        _bq_fc BR119-M "$d/bm/m119.yml" - '/# BRML$/s/^.*$/  _bm_cl=C73k,C73T,C73Tw,C73b0,C73g,C73g2,C73gt,C73s,C73d,C73r,C73w,C73c,C73m,C73u,C73b,C73h,C73F/' "or one of the eight pinned SWAS-564 C73 candidate lines" "the measured cell list a literal in the lock, not derived from the full arm" "full profile's cell set differs"
        _bq_fc BR120-M "$d/bm/m120.yml" - "$_bq_wz" "extras step's run body" "a --c73-candidate line accepted by the generic rule (BRMZ removed)"
        _bq_fc BR121-M "$d/bm/m121.yml" - "$_bq_wz" "extras step's run body" "a --c73-candidate line with a fresh redirect accepted by the generic rule (BRMZ removed)"
        _bq_fc BR122-M "$d/bm/m122.yml" - '/# BRMZ$/s/tolower([$]0)/$0/' "extras step's run body" "an upper-case C73/ path accepted by the generic rule (BRMZ made case-sensitive)"
        _bq_fc BR123-M "$d/bm/m123.yml" - '/# BRMD$/s/([$]0 in pin)/(index($0, "--measure C") > 0)/' "or one of the eight pinned SWAS-564 C73 candidate lines" "BRMD admitting any --measure C... line, not the exact pinned strings" "extras step's run body"
        _bq_fc BR124-M "$d/bm/m124.yml" - '/# BRMG$/s|c73-/|zzz-/|' "extras step's run body" "a generic line writing c73-a.out accepted (c73-* no longer reserved)"
        _bq_fc BR125-M "$d/bm/m125.yml" - '/# BRMO$/s/bad = 1/bad = 0/' "may only follow the last pinned" "a generic candidate line before the first pair accepted (BRMO removed)"
        # BR136-M (SWAS-543): the missing-cell refusal weakened (BRMK) so the fixture runs on to parity and the subset rule, which both accept it (rc 0): the refusal is what reds BR136
        _bq_fc BR136-M "$d/bm/m136.yml" - '/# BRMK$/s/if .*; then/if false; then/' "a macOS-only graded cell is missing from the full profile" "a listed macOS-only cell missing from the full arm accepted (the refusal removed)"
      else
        echo "selftest FAIL: BR0m — the real macOS workflow is not sound (SWAS-552)"; sf=1
      fi
      mkdir -p "$d/br9/.github/workflows" "$d/br9/docs" "$d/br9/conformance"
      : > "$d/br9/docs/ROADMAP-KIT.md"
      cp "$_kr/conformance/gate-dispositions.txt" "$d/br9/conformance/gate-dispositions.txt"
      cp "$d/br/m1.yml" "$d/br9/.github/workflows/ci.yml"
      _ot_case BR9 "$d/br9" 1 "exactly one 'boundary-redteam' job" "--own-tree reds a kit tree whose workflow lost the boundary-redteam job"
    else
      echo "selftest FAIL: BR0 — the real ci.yml's boundary-redteam job is not sound (SWAS-359 352a)"; sf=1
    fi
    # CG0-CG7 (SWAS-460) — the core-face grader lock. CG0 is the positive control on the REAL tree; each fixture is a kit-marked scratch tree holding a copy of the real
    # ci.yml (or a mutant of it) and a copy of the real selftest-hermetic.sh (or a mutant of it) and must red AND name its cause. CG4/CG5/CG6 are the fail-closed
    # cells: a deleted list line, an empty list and an absent selftest-hermetic.sh are FAIL, never N/A. CG7 runs the empty list through the REAL --own-tree entry
    # point. An adopter-shaped tree never reaches the leg (RP6 above is that cell: an adopter tree with no selftest-hermetic.sh stays green).
    mkdir -p "$d/cg"
    _cg_ci="$_kr/.github/workflows/ci.yml"; _cg_hs="$_kr/conformance/selftest-hermetic.sh"
    _cg_fx() { # <id> <ci.yml> <hermetic: real|empty|nolist|extra|indent|export|eval|rodown|noro|glob|absent> -> the fixture root is $d/cg/<id>
      mkdir -p "$d/cg/$1/.github/workflows" "$d/cg/$1/conformance" "$d/cg/$1/docs"
      : > "$d/cg/$1/docs/ROADMAP-KIT.md"
      cp "$2" "$d/cg/$1/.github/workflows/ci.yml"
      case "$3" in
        real) cp "$_cg_hs" "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        indent) awk '{ print } /^core_face_listed\(\) \{$/ { print "  CORE_FACE_TARGETS=\"$CORE_FACE_TARGETS conformance/no-job-here.sh\"" }' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        export) awk '{ print } /^CORE_FACE_TARGETS=/ { print "export CORE_FACE_TARGETS=\"$CORE_FACE_TARGETS conformance/no-job-here.sh\"" }' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        eval) awk '{ print } /^readonly CORE_FACE_TARGETS$/ { print "eval \"CORE_FACE_TARGETS=x\"" }' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        rodown) awk '{ print } /^CORE_FACE_TARGETS=/ { print ":" }' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        noro) sed '/^readonly CORE_FACE_TARGETS$/d' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        glob) sed "s|^CORE_FACE_TARGETS=.*|CORE_FACE_TARGETS='conformance/*.sh'|" "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        empty) sed "s/^CORE_FACE_TARGETS=.*/CORE_FACE_TARGETS=''/" "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        nolist) sed '/^CORE_FACE_TARGETS=/d' "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
        extra) sed "s|^CORE_FACE_TARGETS=.*|CORE_FACE_TARGETS='conformance/boundary-redteam.sh conformance/no-job-here.sh'|" "$_cg_hs" > "$d/cg/$1/conformance/selftest-hermetic.sh" ;;
      esac
    }
    sed 's/ conformance\/boundary-redteam\.sh; then/; then/' "$_cg_ci" > "$d/cg/pathspec.yml"
    sed '/^        run: sh conformance\/boundary-redteam\.sh --selftest  # full: all mutants$/d' "$_cg_ci" > "$d/cg/nofull.yml"
    if check_core_face_graders "$_kr" >/dev/null 2>&1; then
      echo "selftest PASS: CG0 — the real tree's core-face list names only jobs that are diff-gated on the entry and run its full --selftest"
    else echo "selftest FAIL: CG0 — the real tree's core-face graders are not sound (SWAS-460)"; sf=1; fi
    for _cg_m in "CG1:$_cg_ci:extra:has no CI job named:a list entry whose basename has no job" \
                 "CG2:$d/cg/pathspec.yml:real:diff gate does not name:the job's diff-gate pathspec omits the entry" \
                 "CG3:$d/cg/nofull.yml:real:does not run the full:the job without the full --selftest run line" \
                 "CG4:$_cg_ci:nolist:CORE_FACE_TARGETS= line:the list line deleted (FAIL, not N/A)" \
                 "CG5:$_cg_ci:empty:CORE_FACE_TARGETS is empty:an empty list (FAIL, not N/A)" \
                 "CG6:$_cg_ci:absent:selftest-hermetic.sh is absent:selftest-hermetic.sh absent from a kit-shaped tree (FAIL, not N/A)" \
                 "CG8:$_cg_ci:indent:any indentation counts:an indented reassignment of the list inside a function" \
                 "CG9:$_cg_ci:noro:one 'readonly CORE_FACE_TARGETS' line:the readonly line dropped" \
                 "CG10:$_cg_ci:glob:glob character:a list entry that is a glob (conformance/*.sh)" \
                 "CG11:$_cg_ci:export:directly after the literal:an export of the list between the literal and readonly lines" \
                 "CG12:$_cg_ci:eval:any indentation counts:an eval line naming the list" \
                 "CG13:$_cg_ci:rodown:directly after the literal:the readonly line moved off the line directly after the literal"; do
      _cg_id=${_cg_m%%:*}; _cg_r=${_cg_m#*:}
      _cg_ciin=${_cg_r%%:*}; _cg_r=${_cg_r#*:}
      _cg_mode=${_cg_r%%:*}; _cg_r=${_cg_r#*:}
      _cg_want=${_cg_r%%:*}; _cg_desc=${_cg_r#*:}
      _cg_fx "$_cg_id" "$_cg_ciin" "$_cg_mode"
      if _cg_o=$(check_core_face_graders "$d/cg/$_cg_id" 2>&1); then
        echo "selftest FAIL: $_cg_id — $_cg_desc was NOT caught"; sf=1
      elif _has "$_cg_o" "$_cg_want"; then
        echo "selftest PASS: $_cg_id — $_cg_desc -> RED, naming '$_cg_want'"
      else echo "selftest FAIL: $_cg_id — $_cg_desc reds without naming '$_cg_want': $_cg_o"; sf=1; fi
    done
    cp "$_kr/.github/workflows/golden-path.yml" "$d/cg/CG5/.github/workflows/golden-path.yml"
    cp "$_kr/conformance/gate-dispositions.txt" "$d/cg/CG5/conformance/gate-dispositions.txt"
    _ot_case CG7 "$d/cg/CG5" 1 "CORE_FACE_TARGETS is empty" "--own-tree reds a kit tree whose core-face list is empty"
    # H2D0-H2D10 (SWAS-376 Slice 0, C2 + C4; SWAS-864 re-anchored them on the h2-face job) — the H2 step's battery-defer lock. H2D0 is the positive control on the REAL ci.yml; each mutant is a
    # SCRATCH COPY and must red AND name its cause. The first occurrence only is mutated where another job repeats the text: H2 is the first
    # `gb-ref` clone in the file (h2-face sits right after conformance-core, ahead of cf-verify-enforced, cf-export-claims and cf-claims, which write the same variables to $GITHUB_ENV, legitimately).
    # H2D1 deletes the clone, H2D2/H2D3 drop one variable from the call, H2D4 writes a variable to $GITHUB_ENV inside the step, H2D5 adds a job
    # env: naming one to h2-face, H2D6 deletes the step timeout, H2D7 changes it, H2D8 renames the step (the lock finds none),
    # H2D9 masks the call with `|| true`, H2D10 runs the clone deletion through the REAL --own-tree entry point. H2D30/H2D31 drop --face / --output-file from the call and H2D32
    # puts a second lane step into conformance-core (the wall would come back), H2D33 plants a defer variable in conformance-core's env.
    mkdir -p "$d/h2"
    _h2_real="$_kr/.github/workflows/ci.yml"
    if check_h2_defer_step "$_h2_real" >/dev/null 2>&1; then
      echo "selftest PASS: H2D0 — the real ci.yml's H2 step clones the workspace, passes the defer variables inline to the one lane call, is bounded at 180 min and leaves h2-face's environment alone (conformance-core names no defer variable)"
      awk '/git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"/ && !done { done = 1; next } { print }' "$_h2_real" > "$d/h2/m1.yml"
      sed '/^ *KIT_GUARD_BATTERY_REF="\$RUNNER_TEMP\/gb-ref" \\$/d' "$_h2_real" > "$d/h2/m2.yml"
      sed '/^ *KIT_GUARD_BATTERY_VARIANTS="case0-tmp0-git1-uid00 case0-tmp1-git1-uid00" \\$/d' "$_h2_real" > "$d/h2/m3.yml"
      awk '{ print } /git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"/ && !done { done = 1; print "          echo \"KIT_GUARD_BATTERY_REF=$RUNNER_TEMP/gb-ref\" >> \"$GITHUB_ENV\"" }' "$_h2_real" > "$d/h2/m4.yml"
      awk '{ print } /^  h2-face:[ \t]*$/ { print "    env:"; print "      KIT_GUARD_BATTERY_REF: /x" }' "$_h2_real" > "$d/h2/m5.yml"
      awk '/^      - name: Fixture-hermeticity lane/ { inh = 1 } inh && /^        timeout-minutes: 180[ \t]*$/ { inh = 0; next } { print }' "$_h2_real" > "$d/h2/m6.yml"
      awk '/^      - name: Fixture-hermeticity lane/ { inh = 1 } inh && /^        timeout-minutes: 180[ \t]*$/ { inh = 0; print "        timeout-minutes: 360"; next } { print }' "$_h2_real" > "$d/h2/m7.yml"
      sed 's/^      - name: Fixture-hermeticity lane/      - name: Fixture hermeticity lane/' "$_h2_real" > "$d/h2/m8.yml"
      sed 's/^\( *sh conformance\/selftest-hermetic\.sh --touched --face .*\)$/\1 || true/' "$_h2_real" > "$d/h2/m9.yml"
      # H2D11-H2D19 (fix round): nothing may mask the lane's verdict. A step-level key that masks or changes it (continue-on-error, if, shell,
      # working-directory, env), a job-level continue-on-error, an `exit` before the call (other than the pinned merge-base branch) or any line
      # after the call, and a GB_CONSUMERS without h2-hermetic (the deferral must be bound to guard-battery's result).
      for _h2_k in "m11:continue-on-error: true" "m12:if: false" "m13:shell: sh {0}" "m14:working-directory: /" "m15:env:"; do
        awk -v ins="        ${_h2_k#*:}" '/^      - name: Fixture-hermeticity lane/ { f = 1 } { print } f && /^        timeout-minutes: 180[ \t]*$/ { print ins; f = 0 }' "$_h2_real" > "$d/h2/${_h2_k%%:*}.yml"
      done
      awk '{ print } /^  h2-face:[ \t]*$/ { print "    continue-on-error: true" }' "$_h2_real" > "$d/h2/m16.yml"
      awk '/git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"/ && !done { done = 1; print "          exit 0" } { print }' "$_h2_real" > "$d/h2/m17.yml"
      awk '{ print } /^ +sh conformance\/selftest-hermetic\.sh --touched --face / && !done { done = 1; print "          exit 0" }' "$_h2_real" > "$d/h2/m18.yml"
      sed 's/ \${{ needs\.h2-hermetic\.result }}$//' "$_h2_real" > "$d/h2/m19.yml"
      # security-confirm round: the H2 run body is pinned byte for byte (the BR17 method), not pattern-matched for exits. m20 flips the merge-base
      # condition (the base is never checked), m21 duplicates an exempt echo+exit pair before the clone, m22 plants `exec true` (no `exit` word),
      # m23 changes the FAIL echo text, m24 deletes the base ref read (SWAS-864: the old guard branch and the base fetch left the step).
      awk '/^      - name: Fixture-hermeticity lane/ { f = 1 } f && !done && /^ +if ! git merge-base HEAD "refs\/remotes\/origin\/\$\{GITHUB_BASE_REF:-main\}"/ { done = 1; sub(/if ! git/, "if false \\&\\& ! git") } { print }' "$_h2_real" > "$d/h2/m20.yml"
      awk '/git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"/ && !done { done = 1; print "          echo \"N/A by design: dup\""; print "          exit 0" } { print }' "$_h2_real" > "$d/h2/m21.yml"
      awk '/git clone -q "\$GITHUB_WORKSPACE" "\$RUNNER_TEMP\/gb-ref"/ && !done { done = 1; print "          exec true" } { print }' "$_h2_real" > "$d/h2/m22.yml"
      awk '/^      - name: Fixture-hermeticity lane/ { f = 1 } f && !done && /refusing to silent-pass/ { done = 1; sub(/refusing to silent-pass/, "refusing to pass") } { print }' "$_h2_real" > "$d/h2/m23.yml"
      awk '/^      - name: Fixture-hermeticity lane/ { f = 1 } f && !done && /^ +git rev-parse --verify "refs\/remotes\/origin\// { done = 1; next } { print }' "$_h2_real" > "$d/h2/m24.yml"
      # re-confirm round: P5 a comment or a blank line inside the run block joins the backslash continuation and unexports the inline assignments
      # (m25 a comment, m26 a blank line, both right after the VARIANTS line); P9 a job-level env: on conformance-core can re-point PATH (m27), and a
      # workflow-level env: naming PATH (m28) or BASH_ENV (m29) does the same for every job.
      awk '{ print } /^ +KIT_GUARD_BATTERY_VARIANTS="case0-tmp0-git1-uid00 case0-tmp1-git1-uid00" \\$/ { print "            # x" }' "$_h2_real" > "$d/h2/m25.yml"
      awk '{ print } /^ +KIT_GUARD_BATTERY_VARIANTS="case0-tmp0-git1-uid00 case0-tmp1-git1-uid00" \\$/ { print "" }' "$_h2_real" > "$d/h2/m26.yml"
      awk '{ print } /^  h2-face:[ \t]*$/ { print "    env:"; print "      PATH: docs/bin:/usr/bin" }' "$_h2_real" > "$d/h2/m27.yml"
      # SWAS-864: the call must carry --face and --output-file (m30, m31); a second lane step in conformance-core brings the wall back (m32: a conformance-core step renamed to the lane's name)
      sed 's/ --face "\${{ matrix\.face }}"//' "$_h2_real" > "$d/h2/m30.yml"
      sed 's/ --output-file "\$RUNNER_TEMP\/h2-face-\${{ matrix\.face }}\.rec"//' "$_h2_real" > "$d/h2/m31.yml"
      sed 's/^      - name: Union-declassification ratchet/      - name: Fixture-hermeticity lane - a second copy/' "$_h2_real" > "$d/h2/m32.yml"
      awk '{ print } /^  conformance-core:[ \t]*$/ { print "    env:"; print "      KIT_GUARD_BATTERY_REF: /x" }' "$_h2_real" > "$d/h2/m33.yml"
      awk 'NR == 1 { print "env:"; print "  PATH: docs/bin:/usr/bin" } { print }' "$_h2_real" > "$d/h2/m28.yml"
      awk 'NR == 1 { print "env:"; print "  BASH_ENV: /x" } { print }' "$_h2_real" > "$d/h2/m29.yml"
      for _h2_m in "m11:step-level key that masks:H2D11:continue-on-error on the step" \
                   "m12:step-level key that masks:H2D12:if: false on the step" \
                   "m13:step-level key that masks:H2D13:a shell: key on the step" \
                   "m14:step-level key that masks:H2D14:a working-directory: key on the step" \
                   "m15:step-level key that masks:H2D15:an env: key on the step" \
                   "m16:must not set a job-level:H2D16:continue-on-error on h2-face (the leg would report success whatever failed)" \
                   "m17:run body must be exactly:H2D17:an exit 0 planted before the lane call" \
                   "m18:run body must be exactly:H2D18:an exit 0 planted after the lane call" \
                   "m20:run body must be exactly:H2D20:the merge-base condition made false (the base never checked)" \
                   "m21:run body must be exactly:H2D21:an echo+exit pair duplicated before the clone" \
                   "m22:run body must be exactly:H2D22:exec true planted before the clone (no exit word)" \
                   "m23:run body must be exactly:H2D23:the FAIL echo text changed" \
                   "m24:run body must be exactly:H2D24:the base ref read deleted" \
                   "m25:run body must be exactly:H2D25:a comment line after the VARIANTS line (it would unexport the inline assignments)" \
                   "m26:run body must be exactly:H2D26:a blank line after the VARIANTS line" \
                   "m27:must not set a job-level:H2D27:a job-level env: re-pointing PATH on h2-face" \
                   "m28:workflow-level env:H2D28:a workflow-level env: naming PATH" \
                   "m29:workflow-level env:H2D29:a workflow-level env: naming BASH_ENV" \
                   "m19:GB_CONSUMERS:H2D19:h2-hermetic dropped from GB_CONSUMERS (the deferral bound to nothing)"; do
        _h2_f=${_h2_m%%:*}; _h2_r=${_h2_m#*:}; _h2_want=${_h2_r%%:*}; _h2_r=${_h2_r#*:}
        _h2_id=${_h2_r%%:*}; _h2_desc=${_h2_r#*:}
        if cmp -s "$_h2_real" "$d/h2/$_h2_f.yml"; then
          echo "selftest FAIL: $_h2_id — the mutant equals the original (nothing to mutate; the step is not pinned)"; sf=1
        elif _h2_o=$(check_h2_defer_step "$d/h2/$_h2_f.yml" 2>&1); then
          echo "selftest FAIL: $_h2_id — $_h2_desc was NOT caught"; sf=1
        elif _has "$_h2_o" "$_h2_want"; then
          echo "selftest PASS: $_h2_id — $_h2_desc -> RED, naming '$_h2_want'"
        else echo "selftest FAIL: $_h2_id — $_h2_desc reds without naming '$_h2_want': $_h2_o"; sf=1; fi
      done
      for _h2_m in "m1:must clone the workspace to \$RUNNER_TEMP/gb-ref:H2D1:the same-commit clone deleted" \
                   "m2:must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline:H2D2:KIT_GUARD_BATTERY_REF dropped from the call" \
                   "m3:must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline:H2D3:KIT_GUARD_BATTERY_VARIANTS dropped from the call" \
                   "m4:must not write to GITHUB_ENV:H2D4:a defer variable written to \$GITHUB_ENV inside the step" \
                   "m5:no other line of the h2-face job may name KIT_GUARD_BATTERY:H2D5:a job-level env: naming the variable" \
                   "m6:must carry timeout-minutes:H2D6:the step timeout deleted" \
                   "m7:must carry timeout-minutes:H2D7:the step timeout changed to 360" \
                   "m8:exactly one 'Fixture-hermeticity lane' step:H2D8:the step renamed so the lock finds none" \
                   "m9:must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline:H2D9:the lane call masked with || true" \
                   "m30:must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline:H2D30:--face dropped from the lane call (the leg would run both faces)" \
                   "m31:must pass KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS inline:H2D31:--output-file dropped from the lane call (no record for the join)" \
                   "m32:the lane runs in h2-face only:H2D32:a second Fixture-hermeticity lane step in conformance-core (the wall comes back)" \
                   "m33:conformance-core may not name KIT_GUARD_BATTERY:H2D33:a job-level env: naming the variable planted in conformance-core (the old lock's coverage)"; do
        _h2_f=${_h2_m%%:*}; _h2_r=${_h2_m#*:}; _h2_want=${_h2_r%%:*}; _h2_r=${_h2_r#*:}
        _h2_id=${_h2_r%%:*}; _h2_desc=${_h2_r#*:}
        if cmp -s "$_h2_real" "$d/h2/$_h2_f.yml"; then
          echo "selftest FAIL: $_h2_id — the mutant equals the original (nothing to mutate; the step is not pinned)"; sf=1
        elif _h2_o=$(check_h2_defer_step "$d/h2/$_h2_f.yml" 2>&1); then
          echo "selftest FAIL: $_h2_id — $_h2_desc was NOT caught"; sf=1
        elif _has "$_h2_o" "$_h2_want"; then
          echo "selftest PASS: $_h2_id — $_h2_desc -> RED, naming '$_h2_want'"
        else echo "selftest FAIL: $_h2_id — $_h2_desc reds without naming '$_h2_want': $_h2_o"; sf=1; fi
      done
      mkdir -p "$d/h2t/.github/workflows" "$d/h2t/docs" "$d/h2t/conformance"
      : > "$d/h2t/docs/ROADMAP-KIT.md"
      cp "$_kr/conformance/gate-dispositions.txt" "$d/h2t/conformance/gate-dispositions.txt"
      cp "$d/h2/m1.yml" "$d/h2t/.github/workflows/ci.yml"
      _ot_case H2D10 "$d/h2t" 1 "must clone the workspace to \$RUNNER_TEMP/gb-ref" "--own-tree reds a kit tree whose H2 step lost its same-commit clone"
    else
      echo "selftest FAIL: H2D0 — the real ci.yml's H2 step is not sound (SWAS-376 Slice 0)"; sf=1
    fi
    # H2F0-H2F19 (SWAS-864) — the h2-face matrix and the h2-hermetic join lock (check_h2_legs). H2F0 is the positive control on the REAL ci.yml; every other cell is a SCRATCH COPY with one
    # tagged edit (sed, or awk scoped to one job) and a `cmp -s` guard, and must red AND name its cause. H2F1/H2F2 change the matrix list (a dropped face, a third face), H2F3/H2F4 the leg's
    # lane condition (the marker, the push-graded clause), H2F5 adds a fetch to the leg, H2F6/H2F7 weaken its checkout, H2F8 its upload, H2F9/H2F10 the join's `if:`, H2F11 the LEG_RESULTS
    # env, H2F12 the join's first step, H2F13/H2F14 its download and --join call (one record only), H2F15/H2F16 its needs and step list, H2F17-H2F19 the aggregator (join dropped from needs:
    # and from RESULTS, the leg listed).
    _h2f_rep() {  # <id> <want> <desc> -> judges $d/h2/<id>.yml against the real file
      if cmp -s "$_h2_real" "$d/h2/$1.yml"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1
      elif _h2f_o=$(check_h2_legs "$d/h2/$1.yml" 2>&1); then echo "selftest FAIL: $1 — $3 was NOT caught"; sf=1
      elif _has "$_h2f_o" "$2"; then echo "selftest PASS: $1 — $3 -> RED, naming '$2'"
      else echo "selftest FAIL: $1 — $3 reds without naming '$2': $_h2f_o"; sf=1; fi
    }
    _h2f_m() { sed "$4" "$_h2_real" > "$d/h2/$1.yml"; _h2f_rep "$1" "$2" "$3"; }   # <id> <want> <desc> <sed-expr>
    _h2f_a() {  # <id> <want> <desc> <job> <awk-rules ending in { print }> (rules see j = 1 inside <job>)
      awk -v job="$4" 'BEGIN { hdr = "^  " job ":[ \t]*(#.*)?$" } $0 ~ hdr { j = 1 } j && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ && $0 !~ hdr { j = 0 } '"$5" "$_h2_real" > "$d/h2/$1.yml"
      _h2f_rep "$1" "$2" "$3"
    }
    if check_h2_legs "$_h2_real" >/dev/null 2>&1; then
      echo "selftest PASS: H2F0 — the real ci.yml's h2-face matrix is [a, b] with the lane condition and its marker, a token-free full-history checkout and the pinned upload; the h2-hermetic join reads the legs' result first, downloads both records, runs --join, and the aggregator lists the join"
      _h2f_m H2F1 "must be exactly 'face: [a, b]'" "the matrix list drops face b (half the lane graded)" 's/^        face: \[a, b\]$/        face: [a]/'
      _h2f_m H2F2 "must be exactly 'face: [a, b]'" "a third face added to the matrix" 's/^        face: \[a, b\]$/        face: [a, b, c]/'
      _h2f_a H2F3 "lacks the marker" "the leg's job-level if: loses its leg marker" h2-face '/^    if:/ && j { sub(/ *# not a required check.*$/, "") } { print }'
      _h2f_a H2F4 "must carry exactly one line" "the leg's if: drops the push-graded clause" h2-face '/^    if:/ && j { sub(/ && needs\.changes\.outputs\.push_graded != .true./, "") } { print }'
      _h2f_a H2F5 "runs a git fetch" "a git fetch step added to the leg" h2-face 'j && /^        run: sh scripts\/install-shellcheck\.sh --check$/ { print; print "      - run: git fetch origin"; next } { print }'
      _h2f_a H2F6 "checkout must be the pinned actions/checkout" "fetch-depth: 0 dropped from the leg's checkout" h2-face 'j && /^          fetch-depth: 0$/ { next } { print }'
      _h2f_a H2F7 "checkout must be the pinned actions/checkout" "persist-credentials: false dropped from the leg's checkout" h2-face 'j && /^          persist-credentials: false$/ { next } { print }'
      _h2f_a H2F8 "upload must be the last step and exactly" "the leg's upload turned from if-no-files-found: error to warn" h2-face 'j && /^          if-no-files-found: error$/ { print "          if-no-files-found: warn"; next } { print }'
      _h2f_a H2F9 "join's if: must be exactly" "the join's if: drops needs.changes.result == 'success'" h2-hermetic '/^    if:/ && j { sub(/needs\.changes\.result == .success. && /, "") } { print }'
      _h2f_a H2F10 "join's if: must be exactly" "the join's if: drops the docs-only clause" h2-hermetic '/^    if:/ && j { sub(/ && needs\.changes\.outputs\.docs_only != .true./, "") } { print }'
      _h2f_m H2F11 "job env must be exactly LEG_RESULTS" "the join's LEG_RESULTS reads another job's result" 's/LEG_RESULTS: \${{ needs\.h2-face\.result }}/LEG_RESULTS: ${{ needs.changes.result }}/'
      _h2f_m H2F12 "FIRST step must red unless LEG_RESULTS reads success" "the join's first step weakened to != failure" 's/\[ "\$LEG_RESULTS" = success \]/[ "$LEG_RESULTS" != failure ]/'
      _h2f_m H2F13 "third step must be the pinned download" "the download narrowed to one face's artifact" 's/^          pattern: h2-face-\*$/          pattern: h2-face-a/'
      _h2f_m H2F14 "last step must run exactly" "the --join call over one record only" 's|--join "\$RUNNER_TEMP"/h2/\*\.rec|--join "$RUNNER_TEMP"/h2/h2-face-a.rec|'
      _h2f_a H2F15 "needs: must be a block list of exactly changes and h2-face" "the join's needs: loses h2-face" h2-hermetic 'j && /^      - h2-face$/ { next } { print }'
      _h2f_a H2F16 "exactly 4 steps" "an extra step in the join" h2-hermetic 'j && /^        run: sh conformance\/selftest-hermetic\.sh --join / { print; print "      - run: echo extra"; next } { print }'
      _h2f_m H2F17 "right after conformance-core" "the aggregator's needs: loses h2-hermetic" 's/conformance-core, h2-hermetic, /conformance-core, /'
      _h2f_m H2F18 "RESULTS must read needs.h2-hermetic.result" "the aggregator's RESULTS loses the join's result" 's/ \${{ needs\.h2-hermetic\.result }} \${{ needs\.conformance-docs\.result }}/ ${{ needs.conformance-docs.result }}/'
      _h2f_m H2F19 "lists the leg h2-face" "the aggregator's needs: lists the leg h2-face" 's/conformance-core, h2-hermetic, /conformance-core, h2-hermetic, h2-face, /'
      _h2f_a H2F21 "must not set a job-level continue-on-error, defaults, permissions or strategy" "a job-level continue-on-error: true planted in the join" h2-hermetic '{ print } j && /^    runs-on: / { print "    continue-on-error: true" }'
      _h2f_a H2F22 "must not set a job-level continue-on-error, defaults, permissions or strategy" "a job-level defaults: block planted in the join" h2-hermetic '{ print } j && /^    runs-on: / { print "    defaults:"; print "      run:"; print "        shell: bash {0}" }'
      cp "$d/h2/H2F15.yml" "$d/h2t/.github/workflows/ci.yml"
      _ot_case H2F20 "$d/h2t" 1 "the h2-hermetic join's needs: must be a block list" "--own-tree reds a kit tree whose join lost its needs on h2-face (check_h2_legs is wired into the kit block)"
    else
      echo "selftest FAIL: H2F0 — the real ci.yml's h2-face matrix and h2-hermetic join are not sound (SWAS-864)"; sf=1
    fi
    # GD10 (SWAS-332) — the guard-delta stress-cell exclusion lock. `agent-autonomy.sh --delta` does not replay a NAMED list of cap and
    # budget stress cells (AA_DELTA_STRESS: each replay pass over them costs minutes); the guard-battery job runs them with an asserted
    # DENY (an `scp_deny` cell), so a flipped verdict there is a bare-battery FAIL, not a delta finding. The lock: the list equals the
    # pinned set exactly, the exclusion code is in aa_cell_record, and every excluded id has an `scp_deny` cell. GD10 is the positive
    # control on the real file; each mutant is a scratch copy and must red AND name its cause.
    _gd_stress_pin='SC-D27 SC-D28 SC-D31 SC-D45 SC-P9 SC-P10'
    check_delta_stress() {   # <agent-autonomy.sh> -> rc 0 when the exclusion lock holds; names the break otherwise
      _ds_list=$(sed -n "s/^AA_DELTA_STRESS='\(.*\)'\$/\1/p" "$1" | head -n 1 | tr -s ' ' | sed 's/^ //; s/ $//')
      [ "$_ds_list" = "$_gd_stress_pin" ] || { echo "the exclusion list differs from the pinned set [$_ds_list]"; return 1; }
      # the exclusion code, anchored INSIDE aa_cell_record and not in a comment line (a commented-out copy does not count)
      sed -n '/^aa_cell_record() {/,/^}/p' "$1" | grep -v '^[[:space:]]*#' | grep -qF 'case "$1" in "$_as_id "*)' \
        || { echo "the exclusion code is gone from aa_cell_record (or only commented out)"; return 1; }
      grep -Eq '^AA_STRESS_PIN=9([^0-9]|$)' "$1" || { echo "the pinned count AA_STRESS_PIN=9 is gone"; return 1; }
      grep -qF 'AA_STRESS_N" -ne "$AA_STRESS_PIN"' "$1" || { echo "the --delta check of the excluded count against AA_STRESS_PIN is gone"; return 1; }
      for _ds_id in $_ds_list; do
        grep -Eq "^ *scp_deny [^ ]+ \"$_ds_id " "$1" || { echo "excluded id $_ds_id has no asserted-DENY cell in the guard-battery"; return 1; }
      done
      # every battery line that carries a stress id must be an `scp_deny ... C` cell (a reused id on another kind of cell is refused),
      # and there are exactly nine of them
      _ds_alt=$(printf '%s' "$_ds_list" | tr ' ' '|')
      _ds_bad=$(grep -E "\"($_ds_alt) " "$1" | grep -Ev '^ *scp_deny .* C$' | head -n 1)
      [ -z "$_ds_bad" ] || { echo "a line carries a stress id but is not an scp_deny C cell: $_ds_bad"; return 1; }
      _ds_n=$(grep -cE "\"($_ds_alt) " "$1")
      [ "$_ds_n" = 9 ] || { echo "the stress-labelled cells number $_ds_n, the pinned count is 9"; return 1; }
      return 0
    }
    _gd_aa="$_kr/conformance/agent-autonomy.sh"
    mkdir -p "$d/gd10"
    if check_delta_stress "$_gd_aa" >/dev/null 2>&1; then
      echo "selftest PASS: GD10 — the delta's stress-cell exclusion list equals the pinned set, its code is in place and every excluded id has an asserted-DENY cell"
      sed "s/^AA_DELTA_STRESS=' /AA_DELTA_STRESS=' SC-D1 /" "$_gd_aa" > "$d/gd10/m1.sh"
      sed "s/^AA_DELTA_STRESS=' /AA_DELTA_STRESS=' cat /" "$_gd_aa" > "$d/gd10/m2.sh"
      sed 's/case "\$1" in "\$_as_id "\*)/case "$1" in "zz "*)/' "$_gd_aa" > "$d/gd10/m3.sh"
      sed '/^scp_deny .*"SC-D31 /d' "$_gd_aa" > "$d/gd10/m4.sh"
      awk '{ print } /^scp_deny .*"SC-P9 / { print "assert_allow \"SC-P9 a reused id on a non-stress cell\" \"$(scpj \047echo x\047)\"" }' "$_gd_aa" > "$d/gd10/m5.sh"
      sed 's/^    case "\$1" in "\$_as_id "\*)/    # case "$1" in "$_as_id "*)/' "$_gd_aa" > "$d/gd10/m6.sh"
      sed 's/AA_STRESS_N" -ne "\$AA_STRESS_PIN"/AA_STRESS_N" -ne "$AA_STRESS_N"/' "$_gd_aa" > "$d/gd10/m7.sh"
      for _gd_m in "m1:differs from the pinned set:GD10a:an SC-D1 cell added to the exclusion list" \
                   "m2:differs from the pinned set:GD10b:an H3a-style cell (cat) added to the exclusion list" \
                   "m3:exclusion code is gone:GD10c:the exclusion code removed from aa_cell_record" \
                   "m4:no asserted-DENY cell:GD10d:an excluded id whose guard-battery DENY cell is deleted" \
                   "m5:not an scp_deny C cell:GD10e:an assert_allow reusing the SC-P9 id on a non-stress cell" \
                   "m6:or only commented out:GD10f:the exclusion code commented out inside aa_cell_record" \
                   "m7:check of the excluded count against AA_STRESS_PIN is gone:GD10g:the --delta check of the excluded count removed"; do
        _gd_f=${_gd_m%%:*}; _gd_r=${_gd_m#*:}; _gd_want=${_gd_r%%:*}; _gd_r=${_gd_r#*:}
        _gd_id=${_gd_r%%:*}; _gd_desc=${_gd_r#*:}
        if cmp -s "$_gd_aa" "$d/gd10/$_gd_f.sh"; then
          echo "selftest FAIL: $_gd_id — the mutant equals the original (nothing to mutate; the lock is not pinned)"; sf=1
        elif _gd_o=$(check_delta_stress "$d/gd10/$_gd_f.sh" 2>&1); then
          echo "selftest FAIL: $_gd_id — $_gd_desc was NOT caught"; sf=1
        elif _has "$_gd_o" "$_gd_want"; then
          echo "selftest PASS: $_gd_id — $_gd_desc -> RED, naming '$_gd_want'"
        else echo "selftest FAIL: $_gd_id — $_gd_desc reds without naming '$_gd_want': $_gd_o"; sf=1; fi
      done
    else
      echo "selftest FAIL: GD10 — the delta's stress-cell exclusion lock does not hold on the real agent-autonomy.sh (SWAS-332)"; sf=1
    fi
    # RP1/RP4 (SWAS-306) — the runner-pin lock through the REAL entry point on a kit-marked scratch tree holding
    # the real workflows and profile templates: green as shipped; red, naming the file and the alias, when one
    # runs-on (or one tracker fallback) is reverted. cmp guards: a mutant that equals the original proves nothing.
    _rp_tree="$d/rp1"
    mkdir -p "$_rp_tree/.github/workflows" "$_rp_tree/docs/operations" "$_rp_tree/conformance" "$_rp_tree/profiles"
    : > "$_rp_tree/docs/ROADMAP-KIT.md"
    cp "$_kr"/.github/workflows/*.yml "$_rp_tree/.github/workflows/"
    cp "$_kr"/docs/operations/*.github.yml "$_rp_tree/docs/operations/"
    cp "$_kr/conformance/gate-dispositions.txt" "$_rp_tree/conformance/"
    cp "$_kr/conformance/selftest-hermetic.sh" "$_rp_tree/conformance/"  # SWAS-460: a kit-marked tree owes the core-face list (CG)
    for _rp_p in "$_kr"/profiles/*.yml "$_kr"/profiles/*/ci.yml; do
      [ -f "$_rp_p" ] || continue
      _rp_rel=${_rp_p#"$_kr"/profiles/}
      mkdir -p "$_rp_tree/profiles/$(dirname "$_rp_rel")"
      cp "$_rp_p" "$_rp_tree/profiles/$_rp_rel"
    done
    _ot_case RP1 "$_rp_tree" 0 "OK: ci-gates --own-tree" "the real workflows and profile templates on a kit-marked tree -> green"
    _rp_mut() { # <id> <real-file> <awk-program> <want-file> <desc> — mutate one copy in place, judge, restore
      _rm_id=$1; _rm_real=$2; _rm_dst="$_rp_tree/.github/workflows/$(basename "$2")"
      awk "$3" "$_rm_real" > "$d/rp/$_rm_id.mut"
      if cmp -s "$_rm_real" "$d/rp/$_rm_id.mut"; then
        echo "selftest FAIL: $_rm_id — the mutant equals the original (nothing to revert; the shipped file is not pinned)"; sf=1; return
      fi
      cp "$d/rp/$_rm_id.mut" "$_rm_dst"
      if _rm_o=$(sh "$0" --own-tree "$_rp_tree" 2>&1); then _rm_rc=0; else _rm_rc=$?; fi
      cp "$_rm_real" "$_rm_dst"
      if [ "$_rm_rc" = 1 ] && _has "$_rm_o" "'ubuntu-latest'" && _has "$_rm_o" "$4"; then
        echo "selftest PASS: $_rm_id — $5 -> RED, naming 'ubuntu-latest' and $4"
      else echo "selftest FAIL: $_rm_id — $5 (rc=$_rm_rc, want 1 naming 'ubuntu-latest' and $4): $_rm_o"; sf=1; fi
    }
    _rp_mut RP4a "$_kr/.github/workflows/ci.yml" '!d && /runs-on: ubuntu-24.04/ { sub(/ubuntu-24.04/, "ubuntu-latest"); d = 1 } { print }' \
      "workflows/ci.yml:" "the real ci.yml with one runs-on reverted"
    _rp_mut RP4b "$_kr/.github/workflows/adopter-tracker-gates.yml" "!d && /'ubuntu-24.04'/ { sub(/ubuntu-24.04/, \"ubuntu-latest\"); d = 1 } { print }" \
      "workflows/adopter-tracker-gates.yml:" "the tracker workflow with one fallback reverted"

    # SG0-SG6 (SWAS-871) — check_split_face_graders: every SPLIT_FACE_TARGETS entry has exactly one unmasked `run: sh <entry> --selftest` step in ANY job (the rule is stated outright; conformance-selftests-4 has no basename job and no diff gate, so CG's rule does not fit).
    # Each cell runs the real function on a scratch root and then the SAME function with its one tagged line (or the SG3 exactness) rewritten: the mutant must no longer red naming the cause. SG0 is the real tree, green.
    mkdir -p "$d/sg"
    _sg_hs() {   # <list literal> <shape: ok|late|extra> — a stand-in hermetic in the three-mention shape (no line of it starts with a closing brace: this body sits inside selftest(), whose end the mark check finds by that)
      _sg_a="SPLIT_FACE_TARGETS='$1'"; _sg_b='readonly SPLIT_FACE_TARGETS'; _sg_c='split_face_listed() {'; _sg_d='  for _e in $SPLIT_FACE_TARGETS; do'; _sg_e='  done'; _sg_f='}'
      case $2 in
        two) printf '%s\n' "$_sg_a" "$_sg_a" "$_sg_b" "$_sg_c" "$_sg_d" "$_sg_e" "$_sg_f" ;;
        late) printf '%s\n' "$_sg_a" "$_sg_c" "$_sg_d" "$_sg_e" "$_sg_f" "$_sg_b" ;;
        extra) printf '%s\n' "$_sg_a" "$_sg_b" "$_sg_c" "$_sg_d" "$_sg_e" "$_sg_f" 'X="$SPLIT_FACE_TARGETS"' ;;
        *) printf '%s\n' "$_sg_a" "$_sg_b" "$_sg_c" "$_sg_d" "$_sg_e" "$_sg_f" ;;
      esac
    }
    _sg_fx() {   # <name> <hermetic text> <step lines> [<job-level lines>] — a kit-shaped scratch root with a stand-in hermetic and a one-job ci.yml
      mkdir -p "$d/sg/$1/conformance" "$d/sg/$1/.github/workflows"
      printf '%s\n' "$2" > "$d/sg/$1/conformance/selftest-hermetic.sh"
      printf 'jobs:\n  conformance-selftests-4:\n    runs-on: ubuntu-24.04\n%s    steps:\n%s' "${4:-}" "$3" > "$d/sg/$1/.github/workflows/ci.yml"
    }
    _sg_hok=$(_sg_hs conformance/prepush-lane.sh ok)
    _sg_cell() {   # <id> <root> <want text> <mutant sed (empty: none)> <desc> — the function reds (rc 1) naming <want text>; with the mutation it no longer does
      _sc_o=$(check_split_face_graders "$2" 2>&1) && _sc_rc=0 || _sc_rc=$?
      if [ "$_sc_rc" = 1 ] && _has "$_sc_o" "$3"; then echo "selftest PASS: $1 — $5 -> RED, naming '$3'"
      else echo "selftest FAIL: $1 — $5 (rc=$_sc_rc, want 1 naming '$3'): $_sc_o"; sf=1; fi
      [ -n "$4" ] || return 0
      sed -n '/^check_split_face_graders() {/,/^}/p' "$0" | sed -e "$4" > "$d/sg/m-$1.fn"
      sed -n '/^check_split_face_graders() {/,/^}/p' "$0" > "$d/sg/o-$1.fn"
      if cmp -s "$d/sg/o-$1.fn" "$d/sg/m-$1.fn"; then echo "selftest FAIL: $1m — the mutant equals the original (its tag is gone)"; sf=1; return 0; fi
      # shellcheck source=/dev/null  # sources a mutated copy of the function extracted at run time
      _sc_mo=$( . "$d/sg/m-$1.fn"; check_split_face_graders "$2" 2>&1 ) && _sc_mrc=0 || _sc_mrc=$?
      if [ "$_sc_mrc" = 0 ] || ! _has "$_sc_mo" "$3"; then echo "selftest PASS: $1m — with the rule rewritten the same root no longer reds naming '$3', so $1 has teeth"
      else echo "selftest FAIL: $1m — the mutant still reds naming '$3' (the rule is not what reds it): $_sc_mo"; sf=1; fi
    }
    _sg_step='      - run: sh conformance/prepush-lane.sh --selftest
'
    if check_split_face_graders "$_kr" >/dev/null 2>&1; then
      echo "selftest PASS: SG0 — the real tree lists its split targets once, each with exactly one unmasked full --selftest step, in the three-mention shape"
    else echo "selftest FAIL: SG0 — the real tree's split-face graders do not hold: $(check_split_face_graders "$_kr" 2>&1)"; sf=1; fi
    _sg_fx sg0 "$_sg_hok" "$_sg_step"
    if check_split_face_graders "$d/sg/sg0" >/dev/null 2>&1; then echo "selftest PASS: SG0f — a scratch root in the real shape is green (the positive control for the cells below)"
    else echo "selftest FAIL: SG0f — a scratch root in the real shape reds: $(check_split_face_graders "$d/sg/sg0" 2>&1)"; sf=1; fi
    _sg_fx sg1 "$_sg_hok" '      - run: echo nothing
'
    _sg_cell SG1 "$d/sg/sg1" "(found 0)" '/# SG1$/d' "no step runs the full --selftest of a split target"
    _sg_fx sg2 "$_sg_hok" "$_sg_step$_sg_step"
    _sg_cell SG2 "$d/sg/sg2" "exactly once in" '/# SG2$/d' "two steps run the full --selftest"
    _sg_fx sg3 "$_sg_hok" '      - run: sh conformance/prepush-lane.sh --selftest-group g1
'
    _sg_cell SG3 "$d/sg/sg3" "(found 0)" '/# SG3$/s/l == e " --selftest"/index(l, e " --selftest") == 1/' "only a --selftest-group step runs (not the full run)"
    _sg_fx sg4 "$_sg_hok" "$_sg_step" '    continue-on-error: true
'
    _sg_cell SG4 "$d/sg/sg4" "carries a continue-on-error" '/# SG4$/d' "the job carrying the full run is masked with continue-on-error"
    _sg_si=$(printf '      - if: github.event_name == x\n        run: sh conformance/prepush-lane.sh --selftest\nEND'); _sg_si=${_sg_si%END}
    _sg_fx sg4b "$_sg_hok" "$_sg_si"
    _sg_cell SG4b "$d/sg/sg4b" "carries a step-level if:" '/# SG4b$/d' "the step running the full run carries an if: (it can be skipped)"
    _sg_ji=$(printf '    if: needs.changes.outputs.docs_only != x\nEND'); _sg_ji=${_sg_ji%END}
    _sg_fx sg4c "$_sg_hok" "$_sg_step" "$_sg_ji"
    if check_split_face_graders "$d/sg/sg4c" >/dev/null 2>&1; then echo "selftest PASS: SG4c — a job-level if: (the shared changes gate) is accepted: it skips docs-only runs by design, as the real conformance-selftests-4 job does"
    else echo "selftest FAIL: SG4c — a job-level if: on the job running the full run reds: $(check_split_face_graders "$d/sg/sg4c" 2>&1)"; sf=1; fi
    mkdir -p "$d/sg/sg5/.github/workflows"; cp "$d/sg/sg0/.github/workflows/ci.yml" "$d/sg/sg5/.github/workflows/ci.yml"
    _sg_cell SG5 "$d/sg/sg5" "is absent" '/# SG5$/d' "selftest-hermetic.sh is absent from a kit-shaped scratch root (fail-closed, never N/A)"
    _sg_fx sg6a "$(_sg_hs conformance/prepush-lane.sh two)" "$_sg_step"
    _sg_cell SG6a "$d/sg/sg6a" "must carry exactly one SPLIT_FACE_TARGETS= line" '/# SG6a$/d' "two literal SPLIT_FACE_TARGETS= lines (a second assignment)"
    _sg_fx sg6c "$(_sg_hs conformance/prepush-lane.sh extra)" "$_sg_step"
    _sg_cell SG6c "$d/sg/sg6c" "on a line other than the assignment" '/# SG6c$/d' "a fourth mention of the list token (an append, an export, an eval would all count)"
    _sg_fx sg6b "$(_sg_hs conformance/prepush-lane.sh late)" "$_sg_step"
    _sg_cell SG6b "$d/sg/sg6b" "directly after the literal assignment" '/# SG6b$/d' "the readonly line moved away from the literal"
    _sg_fx sg6d "$(_sg_hs '' ok)" "$_sg_step"
    _sg_cell SG6d "$d/sg/sg6d" "is empty in" '/# SG6d$/d' "an empty list"
    _sg_fx sg6e "$(_sg_hs 'conformance/*.sh' ok)" "$_sg_step"
    _sg_cell SG6e "$d/sg/sg6e" "carries a glob character" '/# SG6e$/d' "a glob entry"
    # SG7 — the --own-tree kit block calls check_split_face_graders: a kit-marked sg1 root (no step runs the full --selftest) reds naming (found 0) through the real entry point; with the call line deleted it does not
    mkdir -p "$d/sg/sg1/docs"; : > "$d/sg/sg1/docs/ROADMAP-KIT.md"
    _ot_case SG7 "$d/sg/sg1" 1 "(found 0)" "--own-tree on a kit-marked root whose ci.yml never runs the lane's full --selftest names (found 0)"
    sed '/# SG7CALL$/d' "$0" > "$d/sg/m7.sh"
    if cmp -s "$0" "$d/sg/m7.sh"; then echo "selftest FAIL: SG7m — the call-deleting mutant equals the original (its tag is gone)"; sf=1
    elif _sg_o7=$(sh "$d/sg/m7.sh" --own-tree "$d/sg/sg1" 2>&1); _has "$_sg_o7" "(found 0)"; then echo "selftest FAIL: SG7m — with the call deleted --own-tree still names (found 0): the cell does not bind the wiring"; sf=1
    elif ! _has "$_sg_o7" "gate-lint"; then echo "selftest FAIL: SG7m — the mutant died before the own-tree checks ran (no gate-lint line from the tree judge): its absence of (found 0) proves nothing: $_sg_o7"; sf=1
    else echo "selftest PASS: SG7m — with the call line deleted --own-tree no longer names (found 0), so SG7 has teeth"; fi

    # OT15 — gate-test STAYS TERMINAL (reviewer LOW-4): reaching the id attests every step above
    # it passed ONLY while it is the LAST step of conformance-selftests — a step planted after
    # it is NOT attested (the anchor comment at the id states exactly this).
    # SWAS-409 (C32): conformance-selftests is now the JOIN over the legs conformance-selftests-1..n. The
    # probe is unchanged and still addresses the job by that key, which is now the join: the join's
    # gate-test attests the join's steps above it, and those attest the legs (the shard-join step
    # requires every leg to have concluded `success`, the --legs step requires the legs to partition
    # the capable set). Its position, and its absence from every leg, are graded by SJ30-SJ32 below.
    # Same grep/awk discipline as OT14: line-shape parsing of the real ci.yml, never a YAML lib.
    _ts_probe() { # <workflow-file> -> TERMINAL | NOT-TERMINAL (…)
      awk '
        /^  conformance-selftests:/ { injob = 1; next }
        injob && /^  [A-Za-z0-9_"-]+:/ { injob = 0 }
        injob && /^      - / { step++ }
        injob && /^        id: gate-test[[:space:]]*$/ { gt = step }
        END { if (gt > 0 && gt == step) print "TERMINAL"
              else print "NOT-TERMINAL (gate-test at step " gt + 0 " of " step + 0 ")" }
      ' "$1"
    }
    _ts_real=$(_ts_probe "$_kr/.github/workflows/ci.yml")
    if [ "$_ts_real" = TERMINAL ]; then
      echo "selftest PASS: OT15 — id: gate-test is the LAST step of the conformance-selftests join, which attests the legs through the join's checks (stay-terminal pinned)"
    else
      echo "selftest FAIL: OT15 — id: gate-test is no longer the terminal step of the conformance-selftests join; a step after it is unattested by the join's id, and the join's checks are what attest the legs — move it back or re-anchor the id, citing D-240805-2: $_ts_real"; sf=1
    fi
    # The planted-step mutant, on a SCRATCH COPY (never the tracked file): a step appended after
    # gate-test must read NOT-TERMINAL, proving the probe can red rather than always agreeing.
    mkdir -p "$d/ot15"
    awk '
      { print }
      /^        id: gate-test[[:space:]]*$/ { plant = 1 }
      plant && /^        run: / { print "      - name: planted step (OT15 mutant)"; print "        run: echo planted"; plant = 0 }
    ' "$_kr/.github/workflows/ci.yml" > "$d/ot15/ci.yml"
    if [ "$(_ts_probe "$d/ot15/ci.yml")" != TERMINAL ]; then
      echo "selftest PASS: OT15b — a step planted after gate-test reads NOT-TERMINAL (the probe has teeth)"
    else
      echo "selftest FAIL: OT15b — the planted-step mutant still reads TERMINAL; the stay-terminal probe is vacuous"; sf=1
    fi
  else
    echo "selftest SKIP: OT13/OT14/OT15 — kit-source legs (no kit marker here; the ruling lock binds the kit's shipped file only)"
  fi
  _st_mark KIT

  # ── TIER0-LOCKS-OWED (b): THE AGGREGATOR needs:/CLASSIFIER DRIFT-LOCK ────────────────────────
  # A minimal but STRUCTURALLY REAL fixture pair (a tiny ci.yml + a tiny ci-classify-changes.sh),
  # not the kit's own 1900-line files — so a mutant is a ONE-LINE edit and the leg the mutant
  # targets is unambiguous.
  mkdir -p "$d/agg"
  _agg_write_yml() { # <path> <needs-line>
    cat > "$1" <<AGGYML
jobs:
  changes:
    runs-on: ubuntu-latest
  conformance-core:
    needs: changes
    if: needs.changes.outputs.docs_only != 'true' && needs.changes.outputs.push_graded != 'true'
    steps:
      - uses: actions/checkout@x
      - name: one
        run: echo 1
      - name: two
        run: echo 2
  conformance-docs:
    needs: changes
    if: needs.changes.outputs.push_graded != 'true'
    steps:
      - uses: actions/checkout@x
  side-job:
    needs: changes
    if: needs.changes.outputs.docs_only != 'true' && needs.changes.outputs.push_graded != 'true'   # not a required check -> a job-level skip is safe
    steps:
      - uses: actions/checkout@x
  conformance:
    $2
    if: always()
    steps:
      - run: echo done
AGGYML
  }
  _agg_write_cls() { # <path> <pg-needed-value>
    cat > "$1" <<AGGCLS
#!/bin/sh
PG_NEEDED='$2'
AGGCLS
  }

  # liveness: a matched pair -> OK, rc0.
  _agg_x="gate, secret-scan, sast, sbom, threat-obligation, uat-obligation, a11y-obligation, records-checks"   # SWAS-382 S3: the gate and the six cheap jobs the aggregator also needs; SWAS-1421: and records-checks, the records-only lane's job (an extra, never in PG_NEEDED)
  _agg_write_yml "$d/agg/ci-ok.yml" "needs: [$_agg_x, changes, conformance-core, conformance-docs]"
  _agg_write_cls "$d/agg/cls-ok.sh" "changes conformance-core conformance"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-ok.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"OK: aggregator-needs-lock"*) [ "$_agg_rc" -eq 0 ] && echo "selftest PASS: AGG1 — matched needs:/PG_NEEDED pair -> OK, rc0" \
      || { echo "selftest FAIL: AGG1 — matched pair printed OK but rc=$_agg_rc"; sf=1; } ;;
    *) echo "selftest FAIL: AGG1 — matched pair did not read OK; out='$_agg_out'"; sf=1 ;;
  esac

  # negative — job dropped from needs: (still carries the push-graded if:, no exemption marker):
  # a job present in the pipeline but ABSENT from the aggregator's needs: must red.
  _agg_write_yml "$d/agg/ci-dropped.yml" "needs: [$_agg_x, changes, conformance-docs]"        # conformance-core dropped
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-dropped.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"job 'conformance-core' carries the push-graded if:"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG2 — a job dropped from needs: (no marker) -> reds, naming the job" \
      || { echo "selftest FAIL: AGG2 — named the dropped job but rc=0"; sf=1; } ;;
    *) echo "selftest FAIL: AGG2 — dropping a job from needs: did not red / did not name it; out='$_agg_out'"; sf=1 ;;
  esac

  # negative — marker-delete mutant: side-job's exemption marker is removed (still absent from
  # needs:) -> must red, naming side-job.
  _agg_write_yml "$d/agg/ci-nomarker.yml" "needs: [$_agg_x, changes, conformance-core, conformance-docs]"
  sed 's/   # not a required check -> a job-level skip is safe//' "$d/agg/ci-nomarker.yml" > "$d/agg/ci-nomarker2.yml"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-nomarker2.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"job 'side-job' carries the push-graded if:"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG3 — deleting the exemption marker on a not-needed job -> reds, naming the job" \
      || { echo "selftest FAIL: AGG3 — named side-job but rc=0"; sf=1; } ;;
    *) echo "selftest FAIL: AGG3 — the marker-delete mutant did not red / did not name side-job; out='$_agg_out'"; sf=1 ;;
  esac
  # ...and the SAME pipeline WITH its marker intact must NOT red on side-job (the marker is load-bearing, not decorative).
  if _agg_out2=$(sh "$0" --aggregator-lock "$d/agg/ci-nomarker.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc2=0; else _agg_rc2=$?; fi
  case "$_agg_out2" in
    *"side-job"*) echo "selftest FAIL: AGG3b — side-job flagged even WITH its marker intact; out='$_agg_out2'"; sf=1 ;;
    *) echo "selftest PASS: AGG3b — the same pipeline WITH the marker intact does not flag side-job" ;;
  esac

  # negative — PG_NEEDED drift: a phantom name appended to PG_NEEDED with no matching needs: entry
  # -> the set-equality leg reds.
  _agg_write_cls "$d/agg/cls-phantom.sh" "changes conformance-core conformance phantom-shard"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-ok.yml" "$d/agg/cls-phantom.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"PG_NEEDED"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG4 — a phantom PG_NEEDED entry with no needs: match -> reds" \
      || { echo "selftest FAIL: AGG4 — flagged PG_NEEDED mismatch but rc=0"; sf=1; } ;;
    *) echo "selftest FAIL: AGG4 — a phantom PG_NEEDED entry did not red; out='$_agg_out'"; sf=1 ;;
  esac

  # SWAS-1421 AGG-RC1..3 — records-checks is an aggregator extra (like conformance-docs), never a PG_NEEDED member (it is skipped on every ordinary PR, so the all-shards evidence could never be met).
  # RC1: the pair with records-checks in needs: reads OK. RC2: records-checks missing from needs: reds, naming it. RC3: records-checks listed in PG_NEEDED reds, naming that rule.
  _agg_write_yml "$d/agg/ci-rc1.yml" "needs: [$_agg_x, changes, conformance-core, conformance-docs]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-rc1.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"OK: aggregator-needs-lock"*) [ "$_agg_rc" -eq 0 ] && echo "selftest PASS: AGG-RC1 — records-checks in the aggregator's needs: (an extra, not in PG_NEEDED) -> OK, rc0" \
      || { echo "selftest FAIL: AGG-RC1 — printed OK but rc=$_agg_rc"; sf=1; } ;;
    *) echo "selftest FAIL: AGG-RC1 — the pair with records-checks in needs: did not read OK; out='$_agg_out'"; sf=1 ;;
  esac
  _agg_write_yml "$d/agg/ci-rc2.yml" "needs: [$(printf '%s' "$_agg_x" | sed 's/, records-checks//'), changes, conformance-core, conformance-docs]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-rc2.yml" "$d/agg/cls-ok.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"missing from the aggregator's needs:"*"records-checks"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG-RC2 — records-checks missing from the aggregator's needs: -> reds, naming it" \
      || { echo "selftest FAIL: AGG-RC2 — named records-checks but rc=0"; sf=1; } ;;
    *) echo "selftest FAIL: AGG-RC2 — dropping records-checks from needs: did not red / did not name it; out='$_agg_out'"; sf=1 ;;
  esac
  _agg_write_cls "$d/agg/cls-rc3.sh" "changes conformance-core records-checks conformance"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-rc1.yml" "$d/agg/cls-rc3.sh" 3 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
  case "$_agg_out" in
    *"records-checks must never be in PG_NEEDED"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG-RC3 — records-checks added to PG_NEEDED -> reds, naming the rule" \
      || { echo "selftest FAIL: AGG-RC3 — named the rule but rc=0"; sf=1; } ;;
    *) echo "selftest FAIL: AGG-RC3 — records-checks in PG_NEEDED did not red / did not name the rule; out='$_agg_out'"; sf=1 ;;
  esac

  # negative — the step-count pin: this file's OWN conformance-core step count must still equal
  # $_AGG_CC_STEP_PIN (proves the pin is wired to the real file, not a fixture-only constant), and a
  # planted extra step on a SCRATCH COPY of the real file must red it.
  _agg_kr="$(dirname "$0")/.."
  # KIT-SELF (artifact-gate first-live-run, CONTROL-PLANE-COVERAGE 2026-09-10): AGG5/AGG6 verify the
  # KIT's OWN ci.yml/classify-changes pair, so they run only on a kit tree. An INCEPTED adopter tree
  # HAS a .github/workflows/ci.yml (stamped from its chosen profile), which is NOT the kit's and has
  # no aggregator-needs structure — running AGG5/AGG6 against it FAILs "out=''" and reds every
  # adopter's artifact-gate. Gate on a kit marker present too (the twin-marker discriminator,
  # adopter-census.sh:170): a kit tree keeps docs/ROADMAP-KIT.md (export-ignored), an adopter
  # export/incept has none. golden-path.yml is no marker here (SWAS-1008 E55): an adopter can author that path.
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    if _agg_out=$(sh "$0" --aggregator-lock 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
    case "$_agg_out" in
      *"top-level steps, pinned at"*) echo "selftest FAIL: AGG5 — the kit's OWN ci.yml reds the step-count pin (bump _AGG_CC_STEP_PIN); out='$_agg_out'"; sf=1 ;;
      *"OK: aggregator-needs-lock"*) echo "selftest PASS: AGG5 — the kit's own ci.yml/classify-changes pair is locked green today" ;;
      *) echo "selftest FAIL: AGG5 — the kit's own pair did not read OK; out='$_agg_out'"; sf=1 ;;
    esac
    mkdir -p "$d/agg/real"
    sed '/^  conformance-core:/,/^  [A-Za-z0-9_-]*:/{ /^      - uses: actions\/checkout/a\
      - name: PLANTED MUTANT STEP (AGG6)\
        run: echo mutant
    }' "$_agg_kr/.github/workflows/ci.yml" > "$d/agg/real/ci.yml"
    if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/real/ci.yml" "$_agg_kr/conformance/ci-classify-changes.sh" 2>&1); then _agg_rc=0; else _agg_rc=$?; fi
    case "$_agg_out" in
      *"top-level steps, pinned at"*) [ "$_agg_rc" -ne 0 ] && echo "selftest PASS: AGG6 — a step planted into the real conformance-core reds the step-count pin" \
        || { echo "selftest FAIL: AGG6 — named the pin mismatch but rc=0"; sf=1; } ;;
      *) echo "selftest FAIL: AGG6 — a planted step in conformance-core did not red the pin; out='$_agg_out'"; sf=1 ;;
    esac
  else
    echo "selftest SKIP: AGG5/AGG6 — not a kit tree (no kit-source ci.yml, or an adopter export/incept where the kit markers are pruned); these legs verify the kit's OWN ci.yml pair"
  fi
  _st_mark AGG

  # ── SESSION-SURFACE T3/F1 — loop-state credential-drop ordering ────────────────────────────
  mkdir -p "$d/ls"
  # SWAS-250: a minimal CRED-DROP block (markers in order + an includes-following verify read) is what
  # the pin now looks for; the bare `--local --unset-all` string no longer counts (LS8).
  _ls_blk='          # CRED-DROP-BEGIN (SWAS-250)\n          # CRED-DROP-VERIFY\n          git config --show-origin --name-only --get-regexp x\n          # CRED-DROP-VERIFY-END\n          # CRED-DROP-END\n'
  printf 'jobs:\n  loop-state:\n    steps:\n      - run: |\n'"$_ls_blk"'          sh conformance/loop-state.sh --head X\n' > "$d/ls/good.yml"
  if check_loop_state_credential_order "$d/ls/good.yml" >/dev/null 2>&1; then
    echo "selftest PASS: LS1 — credential drop before the first conformance/ invocation -> PASS"
  else echo "selftest FAIL: LS1 — good fixture wrongly failed"; sf=1; fi

  # negative — the drop line absent entirely
  printf 'jobs:\n  loop-state:\n    steps:\n      - run: sh conformance/loop-state.sh --head X\n' > "$d/ls/nodrop.yml"
  if check_loop_state_credential_order "$d/ls/nodrop.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: LS2 — a missing credential drop was NOT caught"; sf=1
  else echo "selftest PASS: LS2 — missing credential drop -> FAIL"; fi

  # negative — the drop line present but AFTER the conformance/ invocation
  printf 'jobs:\n  loop-state:\n    steps:\n      - run: |\n          sh conformance/loop-state.sh --head X\n'"$_ls_blk" > "$d/ls/misordered.yml"
  if check_loop_state_credential_order "$d/ls/misordered.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: LS3 — a credential drop AFTER the conformance/ invocation was NOT caught"; sf=1
  else echo "selftest PASS: LS3 — drop ordered after the conformance/ call -> FAIL"; fi

  # regression backstop — the kit's OWN live ci.yml must pass this leg today (the SESSION-SURFACE
  # T3/F1 fix). Gated on the same kit-tree marker AGG5/AGG6 use, so an adopter export is unjudged.
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    # LS10 (SWAS-250; folds LS4) — the fleet pin: the seven jobs that claim to hold no token, kit tree only.
    # SWAS-258: the sixth CRED-DROP copy is profiles/adopter-trunk-trace.yml's trunk-trace job (its own workflow file).
    _ls_ci="$_agg_kr/.github/workflows/ci.yml"; _ls_ag="$_agg_kr/profiles/adopter-gates.yml"; _ls_tr="$_agg_kr/profiles/adopter-trunk-trace.yml"; _ls_bad=""
    for _ls_j in ceremony-binding loop-state review-lane; do
      check_cred_before_prtree "$_ls_ci" "$_ls_j" >/dev/null 2>&1 || _ls_bad="$_ls_bad ci.yml:$_ls_j"
      [ "$_ls_j" = loop-state ] || check_cred_before_prtree "$_ls_ag" "$_ls_j" >/dev/null 2>&1 || _ls_bad="$_ls_bad adopter-gates.yml:$_ls_j"
    done
    check_cred_before_prtree "$_ls_ag" loop-state >/dev/null 2>&1 || _ls_bad="$_ls_bad adopter-gates.yml:loop-state"
    check_cred_before_prtree "$_ls_tr" trunk-trace >/dev/null 2>&1 || _ls_bad="$_ls_bad adopter-trunk-trace.yml:trunk-trace"
    _ls_six=$(for _ls_x in "$_ls_ci:ceremony-binding" "$_ls_ci:loop-state" "$_ls_ci:review-lane" "$_ls_ag:ceremony-binding" "$_ls_ag:review-lane" "$_ls_tr:trunk-trace"; do cred_block "${_ls_x%%:*}" "${_ls_x#*:}" | cksum | cut -d' ' -f1; done | sort -u | wc -l | tr -d ' ')
    if [ -z "$_ls_bad" ] && [ "$_ls_six" = 1 ] && [ -n "$(cred_block "$_ls_ci" ceremony-binding)" ]; then
      echo "selftest PASS: LS10 — all seven token-free jobs pass the pin and the six CRED-DROP blocks are byte-identical (folds LS4)"
    else echo "selftest FAIL: LS10 — pin failures:${_ls_bad:- none}; distinct block copies=$_ls_six (want 1)"; sf=1; fi
  else
    echo "selftest SKIP: LS10 — not a kit tree"
  fi

  # negative (F1-2) — a scripts/ invocation is PR-tree code too (the loop-state job's
  # `promotion-verify.sh trace`), so a credential drop AFTER a scripts/ call, but before the first
  # conformance/ call, must FAIL: the token is still readable when the scripts/ PR-code runs.
  printf 'jobs:\n  loop-state:\n    steps:\n      - run: |\n          sh scripts/promotion-verify.sh trace --recent 1\n'"$_ls_blk"'          sh conformance/loop-state.sh --head X\n' > "$d/ls/scriptsfirst.yml"
  if check_loop_state_credential_order "$d/ls/scriptsfirst.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: LS5 — a credential drop AFTER a scripts/ PR-code invocation was NOT caught"; sf=1
  else echo "selftest PASS: LS5 — drop ordered after a scripts/ PR-code call -> FAIL"; fi

  # ── SWAS-250 — the drop must remove what checkout v7 writes (an includeIf file), not only a local key ──
  # Run the real scripts under `bash -e` (how the runner runs a step); needs bash + git, else SKIP loudly.
  if command -v bash >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
    printf '%s\n' "git config --local --unset-all 'http.https://github.com/.extraheader' 2>/dev/null || true" \
      "if git config --local --get-all 'http.https://github.com/.extraheader' >/dev/null 2>&1; then exit 1; fi" > "$d/ls/old-drop.sh"
    # LS6 — the reproduction: the OLD drop (--local unset, --local check) passes yet leaves the token reachable.
    cred_scenario "$d/cs6" v7 rt "$d/ls/old-drop.sh"
    if [ "$_cs_pre" = REACHABLE ] && [ "$_cs_rc" = 0 ] && [ "$_cs_reach" = REACHABLE ]; then
      echo "selftest PASS: LS6 — the old --local drop exits 0 on the v7 layout and the token is still readable (the reproduction)"
    else echo "selftest FAIL: LS6 — expected the old drop to pass while leaving the token reachable (pre=$_cs_pre rc=$_cs_rc reach=$_cs_reach)"; sf=1; fi
    # LS8 — the load-bearing negative: a --local-only drop fails the pin, so it can never satisfy it again.
    printf 'jobs:\n  loop-state:\n    steps:\n      - run: |\n          git config --local --unset-all '"'"'http.https://github.com/.extraheader'"'"'\n          git config --local --get-all x\n          sh conformance/loop-state.sh --head X\n' > "$d/ls/localonly.yml"
    if check_cred_before_prtree "$d/ls/localonly.yml" loop-state >/dev/null 2>&1; then
      echo "selftest FAIL: LS8 — a --local-only drop satisfied the pin"; sf=1
    else echo "selftest PASS: LS8 — a --local-only drop (which leaves the v7 token reachable) fails the pin"; fi
  else echo "selftest SKIP: LS6/LS8 — bash or git missing"; fi

  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ] && command -v bash >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
    cred_block "$_agg_kr/.github/workflows/ci.yml" ceremony-binding > "$d/ls/live.sh"
    { echo 'set -f'; cred_block "$_agg_kr/.github/workflows/ci.yml" ceremony-binding verify; } > "$d/ls/verify.sh"
    # LS7 — the LIVE block, extracted from the real ci.yml, executed under bash -e in five layouts.
    _ls7=""
    for _ls_l in "a v7 rt" "b v7 out" "c v4 rt" "d clean rt" "e own rt"; do
      set -- $_ls_l
      cred_scenario "$d/cs7$1" "$2" "$3" "$d/ls/live.sh"
      [ "$_cs_rc" = 0 ] && [ "$_cs_reach" = none ] || _ls7="$_ls7 ($1: rc=$_cs_rc reach=$_cs_reach: $(printf '%s' "$_cs_out" | tail -n 2 | tr '\n' ' '))"
      case "$1" in a|b|c) [ "$_cs_pre" = REACHABLE ] || _ls7="$_ls7 ($1: layout not live before the drop)" ;; esac
      case "$1" in a|b) [ "$_cs_gone" = gone ] || _ls7="$_ls7 ($1: credentials file still present)" ;; esac
      case "$1" in e) [ "$_cs_own" = kept ] || _ls7="$_ls7 (e: the adopter's own include was removed)" ;; esac
    done
    if [ -z "$_ls7" ]; then echo "selftest PASS: LS7 — the live CRED-DROP block runs clean under bash -e: v7 (in and outside RUNNER_TEMP), v4, clean repo, adopter-own include"
    else echo "selftest FAIL: LS7 —$_ls7"; sf=1; fi
    # LS9 — the live VERIFY part alone: it must refuse a live credential (names only) and pass a clean repo.
    _ls9=""
    for _ls_l in "v7 1" "v4 1" "xinc 1" "clean 0"; do
      set -- $_ls_l
      cred_scenario "$d/cs9$1" "$1" rt "$d/ls/verify.sh"
      [ "$_cs_rc" = "$2" ] || _ls9="$_ls9 ($1: rc=$_cs_rc want $2)"
      case "$_cs_out" in *SIMTOKEN250*) _ls9="$_ls9 ($1: the token appeared in the output)" ;; esac
    done
    if [ -z "$_ls9" ]; then echo "selftest PASS: LS9 — the live verify alone refuses v7, v4 and a header hidden in a foreign include (exit 1, names only, no token printed) and passes a clean repo"
    else echo "selftest FAIL: LS9 —$_ls9"; sf=1; fi
  else echo "selftest SKIP: LS7/LS9 — not a kit tree, or bash/git missing"; fi
  _st_mark LS

  # ── SESSION-SURFACE T3/F4 — backlog-presence carries --base-board ──────────────────────────
  mkdir -p "$d/bp"
  printf 'jobs:\n  backlog-presence:\n    steps:\n      - run: |\n          out=$(sh conformance/backlog-presence.sh --dir . --pr "$PR" --changed /tmp/c.txt --branch "$H" --base-board /tmp/base-BACKLOG.md --claims 2>&1); rc=$?\n' > "$d/bp/good.yml"
  if check_backlog_presence_base_board "$d/bp/good.yml" >/dev/null 2>&1; then
    echo "selftest PASS: BP1 — --base-board present on the gate invocation -> PASS"
  else echo "selftest FAIL: BP1 — good fixture wrongly failed"; sf=1; fi

  # negative — --base-board dropped entirely
  printf 'jobs:\n  backlog-presence:\n    steps:\n      - run: |\n          out=$(sh conformance/backlog-presence.sh --dir . --pr "$PR" --changed /tmp/c.txt --branch "$H" --claims 2>&1); rc=$?\n' > "$d/bp/nodrop.yml"
  if check_backlog_presence_base_board "$d/bp/nodrop.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: BP2 — a gate invocation with NO --base-board was NOT caught"; sf=1
  else echo "selftest PASS: BP2 — --base-board missing -> FAIL"; fi

  # regression backstop — the kit's OWN live ci.yml.
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    if check_backlog_presence_base_board "$_agg_kr/.github/workflows/ci.yml" >/dev/null 2>&1; then
      echo "selftest PASS: BP3 — the kit's own ci.yml passes --base-board to backlog-presence.sh"
    else echo "selftest FAIL: BP3 — the kit's own ci.yml regressed the --base-board argument"; sf=1; fi
  else
    echo "selftest SKIP: BP3 — not a kit tree"
  fi
  _st_mark BP

  # ── TRUNK-REF-TAG-SHADOW slice 1 (SWAS-247) — TT0-TT5: the trunk-tag tripwire ───────────────────
  # Kit-tree only (the legs run the body that SHIPS in the kit's ci.yml, and TT5 pins the adopter copy
  # byte-identical to it). Fixtures are throwaway bare repos under $d reached by file://, trap-cleaned.
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    _tt_ci="$_agg_kr/.github/workflows/ci.yml"; _tt_ag="$_agg_kr/profiles/adopter-gates.yml"
    _tt_bodyf="$d/tt-body.sh"; tt_body_of "$_tt_ci" ceremony-binding > "$_tt_bodyf"
    # TT0 — the premise: a tag named origin/main wins the short name and the merge-base class derivation misses the PR's first commit.
    mkdir -p "$d/tt0"; _tt_fixture "$d/tt0" main
    _tt_git -C "$d/tt0/origin.git" update-ref refs/tags/origin/main "$_tt_b"
    _tt_git clone -q "file://$d/tt0/origin.git" "$d/tt0/clone" && _tt_git -C "$d/tt0/clone" checkout -q -b prx refs/remotes/origin/pr
    _t0_short=$(_tt_git -C "$d/tt0/clone" rev-parse origin/main 2>/dev/null || true)
    _t0_full=$(_tt_git -C "$d/tt0/clone" rev-parse refs/remotes/origin/main 2>/dev/null || true)
    _t0_bad=$(_tt_git -C "$d/tt0/clone" diff --name-only "$(_tt_git -C "$d/tt0/clone" merge-base HEAD origin/main 2>/dev/null)" HEAD 2>/dev/null || true)
    _t0_good=$(_tt_git -C "$d/tt0/clone" diff --name-only "$(_tt_git -C "$d/tt0/clone" merge-base HEAD refs/remotes/origin/main)" HEAD 2>/dev/null || true)
    case "$_t0_bad" in *conformance/x.sh*) _t0_ok=0 ;; *) _t0_ok=1 ;; esac
    case "$_t0_good" in *conformance/x.sh*) : ;; *) _t0_ok=0 ;; esac
    if [ "$_t0_short" = "$_tt_b" ] && [ "$_t0_full" = "$_tt_a" ] && [ "$_t0_ok" = 1 ]; then
      echo "selftest PASS: TT0 — the origin/main tag wins the short name and the merge-base change set lacks conformance/x.sh (the premise)"
    else echo "selftest FAIL: TT0 — the shadowing premise did not reproduce (short='$_t0_short' full='$_t0_full' bad='$_t0_bad' good='$_t0_good')"; sf=1; fi

    _tt_ok="OK - no tag shadows the trunk or a name the kit reads by a short name"  # the I3 text (SWAS-1264): what a green says it checked
    # TT1 — no false positive: tags that merely resemble a refused name (exact prefix tests).
    mkdir -p "$d/tt1"; _tt_fixture "$d/tt1" main; _tt1_a=$_tt_a
    _tt_git clone -q "file://$d/tt1/origin.git" "$d/tt1/clone"
    for _t1 in v1.0.0 release-1 mainline origin-x AHEAD; do
      _tt_git -C "$d/tt1/origin.git" update-ref "refs/tags/$_t1" "$_tt1_a"
      _tt_git -C "$d/tt1/clone" update-ref "refs/tags/$_t1" "$_tt1_a"
    done
    # both modes: the switch absent (local only) and exactly 1 (local plus remote). The fixture has branches release and develop, so release-1 is a tag that only resembles the branch release.
    for _tt_m in unset 1; do
      if [ "$_tt_m" = unset ]; then unset _tt_mode; _tt_ml=local; else _tt_mode=1; _tt_ml=remote; fi
      _tt_expect "TT1[$_tt_ml]" "$d/tt1/clone" 0 "$_tt_ok" "v1.0.0, release-1 (beside a release branch), mainline, origin-x and AHEAD are not refused (exact rules)"
    done

    # TT2 — every refused shape, one at a time, in BOTH modes. Local mode: the tag exists only in the clone (the origin is not read). Remote mode: the tag exists only on the origin (the clone does not hold it), then in both. The shapes include HEAD and origin. SWAS-1264: a tag that only equals a teammate's BRANCH name (develop, pr, stable) is no longer one of them; the TT2n loop below pins that it is not refused.
    for _t2 in main master HEAD FETCH_HEAD origin origin/main refs/remotes/origin/main remotes/origin/main x/refs/y; do
      _tt_git -C "$d/tt1/origin.git" update-ref "refs/tags/$_t2" "$_tt1_a" 2>/dev/null \
        || { echo "selftest FAIL: TT2 — could not plant tag $_t2 on the origin"; sf=1; continue; }
      _tt_git -C "$d/tt1/clone" update-ref "refs/tags/$_t2" "$_tt1_a" 2>/dev/null \
        || { echo "selftest FAIL: TT2 — could not plant tag $_t2 in the clone"; sf=1; continue; }
      unset _tt_mode
      _tt_expect "TT2[$_t2][local]" "$d/tt1/clone" 1 "(refs/tags/$_t2; found: local)" "the tag held by the checkout is refused and named, found local, with the switch absent"
      _tt_mode=1
      _tt_expect "TT2[$_t2][both]" "$d/tt1/clone" 1 "(refs/tags/$_t2; found: local origin)" "the tag held by the checkout and the forge is refused and named, found local and origin"
      _tt_git -C "$d/tt1/clone" update-ref -d "refs/tags/$_t2"
      _tt_expect "TT2[$_t2][remote]" "$d/tt1/clone" 1 "(refs/tags/$_t2; found: origin)" "the tag only the forge holds is refused and named, found origin, in remote mode"
      unset _tt_mode
      _tt_expect "TT2[$_t2][local-clean]" "$d/tt1/clone" 0 "$_tt_ok (local only)" "the same tag on the forge only is NOT read in local mode (the local check judges this checkout)"
      _tt_git -C "$d/tt1/origin.git" update-ref -d "refs/tags/$_t2"
    done
    # TT2n (SWAS-1264) — a tag named after a teammate's branch (the fixture holds develop, pr and stable branches on the forge and as remote-tracking refs) is NOT refused, in all four modes.
    for _t2 in develop pr stable; do
      _tt_git -C "$d/tt1/origin.git" update-ref "refs/tags/$_t2" "$_tt1_a" 2>/dev/null \
        || { echo "selftest FAIL: TT2n — could not plant tag $_t2 on the origin"; sf=1; continue; }
      _tt_git -C "$d/tt1/clone" update-ref "refs/tags/$_t2" "$_tt1_a" 2>/dev/null \
        || { echo "selftest FAIL: TT2n — could not plant tag $_t2 in the clone"; sf=1; continue; }
      unset _tt_mode
      _tt_expect "TT2n[$_t2][local]" "$d/tt1/clone" 0 "$_tt_ok (local only)" "a local tag beside a $_t2 branch is not refused, with the switch absent"
      _tt_mode=1
      _tt_expect "TT2n[$_t2][both]" "$d/tt1/clone" 0 "$_tt_ok (local and remote)" "a tag held by the checkout and the forge beside a $_t2 branch is not refused"
      _tt_git -C "$d/tt1/clone" update-ref -d "refs/tags/$_t2"
      _tt_expect "TT2n[$_t2][remote]" "$d/tt1/clone" 0 "$_tt_ok (local and remote)" "a tag only the forge holds beside a $_t2 branch is not refused in remote mode"
      unset _tt_mode
      _tt_expect "TT2n[$_t2][local-clean]" "$d/tt1/clone" 0 "$_tt_ok (local only)" "the same tag on the forge only is not read in local mode"
      _tt_git -C "$d/tt1/origin.git" update-ref -d "refs/tags/$_t2"
    done
    mkdir -p "$d/tt2b"; _tt_fixture "$d/tt2b" trunk
    _tt_git clone -q "file://$d/tt2b/origin.git" "$d/tt2b/clone"
    _tt_git -C "$d/tt2b/origin.git" update-ref refs/tags/trunk "$_tt_a"
    _tt_mode=1
    _tt_expect "TT2[default=trunk]" "$d/tt2b/clone" 1 "(refs/tags/trunk; found: origin)" "a tag named for the origin's own default branch is refused and named (remote mode reads the HEAD symref)"
    # M2 (SWAS-1264) — the default-branch alternative removed from the condition: with the br array gone, nothing else refuses a tag named for the forge's default branch, so TT2[default=trunk] must now red.
    _tt_mutkill TT-M2 's/ (d != "" && t == d) ||//' "$d/tt2b/clone" 1 1 "(refs/tags/trunk; found: origin)" "removing the (d != \"\" && t == d) alternative lets a tag named for the default branch through"
    # local-only: fetched into the clone, then deleted from the forge, so ls-remote is clean but the local copy still shadows.
    _tt_git -C "$d/tt1/origin.git" update-ref refs/tags/origin/main "$_tt1_a"
    _tt_git -C "$d/tt1/clone" fetch -q origin refs/tags/origin/main:refs/tags/origin/main
    _tt_git -C "$d/tt1/origin.git" update-ref -d refs/tags/origin/main
    _tt_expect "TT2[local-only]" "$d/tt1/clone" 1 "found: local)" "a shadowing tag that only the checkout still holds is refused, found local only, even in remote mode"
    _tt_git -C "$d/tt1/clone" tag -d origin/main >/dev/null
    # M1 (SWAS-1264) — (t in br) restored together with the two lines that fill br (the remote-tracking line and the forge-heads line): a tag named after a teammate's branch is refused again, so the TT2n cell must red.
    _tt_git -C "$d/tt1/clone" update-ref refs/tags/develop "$_tt1_a"
    _tt_mutkill TT-M1 's/if (t == "main"/if ((t in br) || t == "main"/; s/{ rbr++ }/{ rbr++; br[b] = 1 }/; s/{ heads++; next }/{ heads++; br[substr($2, 12)] = 1; next }/' "$d/tt1/clone" unset 0 "$_tt_ok (local only)" "restoring (t in br) and its br population refuses a tag that only equals a branch name"
    _tt_git -C "$d/tt1/clone" update-ref -d refs/tags/develop
    # M9 (SWAS-1264) — the OK text changed back to the old claim: TT1's expectation of the I3 text must red.
    _tt_mutkill TT-M9 's/OK - no tag shadows the trunk or a name the kit reads by a short name/OK - no tag shadows the trunk or a branch/' "$d/tt1/clone" unset 0 "$_tt_ok" "changing the OK text makes the green say something other than what the tripwire now checks"

    # TT3 — fail closed. Remote mode: an unreadable remote, a remote with no branches, a remote whose HEAD names an unborn branch (each clone keeps its local origin branches, so the remote cases are reached).
    _tt_mode=1
    _tt_git clone -q "file://$d/tt1/origin.git" "$d/tt3clone"
    _tt_git -C "$d/tt3clone" remote set-url origin "file://$d/tt3-missing.git"
    _tt_expect TT3a "$d/tt3clone" 1 "ls-remote failed 3 times" "an unreadable remote is refused after the retries (fail-closed)"
    _tt_git init -q --bare -b main "$d/tt3-empty.git"
    _tt_git clone -q "file://$d/tt1/origin.git" "$d/tt3empty" && _tt_git -C "$d/tt3empty" remote set-url origin "file://$d/tt3-empty.git"
    _tt_expect TT3b "$d/tt3empty" 1 "the remote lists no branches" "a remote with no branches is refused (fail-closed)"
    _tt_git init -q --bare -b nope "$d/tt3-unborn.git"
    _tt_git -C "$d/tt1/seed" push -q "file://$d/tt3-unborn.git" main:other
    _tt_git clone -q "file://$d/tt1/origin.git" "$d/tt3unborn" && _tt_git -C "$d/tt3unborn" remote set-url origin "file://$d/tt3-unborn.git"
    _tt_expect TT3c "$d/tt3unborn" 1 "no HEAD symref" "a remote whose HEAD names an unborn branch is refused (fail-closed)"
    # Local mode (and remote mode): a checkout with no refs/remotes/origin/* branch is refused, because a tag-bearing checkout always holds them.
    _tt_git init -q "$d/tt3norb" && _tt_git -C "$d/tt3norb" remote add origin "file://$d/tt1/origin.git"
    for _tt_m in unset 1; do
      if [ "$_tt_m" = unset ]; then unset _tt_mode; else _tt_mode=1; fi
      _tt_expect "TT3d[$_tt_m]" "$d/tt3norb" 1 "holds no refs/remotes/origin branch" "a checkout with no remote-tracking branch is refused (fail-closed)"
    done
    # The mode switch: unset and empty are local only (accepted); every other value is a red, never "off".
    unset _tt_mode
    _tt_expect "TT3[mode unset]" "$d/tt1/clone" 0 "(local only)" "the switch absent runs the local check only"
    _tt_mode=""
    _tt_expect "TT3[mode empty]" "$d/tt1/clone" 0 "(local only)" "an empty switch runs the local check only"
    for _tt_mode in 0 yes " 1" true "1 " 2; do
      _tt_expect "TT3[mode '$_tt_mode']" "$d/tt1/clone" 1 "TRUNK_TAG_REMOTE must be empty or 1" "a garbled switch value is refused, never treated as off"
    done
    # The local check runs BEFORE the switch is parsed: an unset switch with a shadowing LOCAL tag is red, and a garbled switch in a directory that is no repository fails on the refs listing, not on the switch.
    unset _tt_mode
    _tt_git -C "$d/tt1/clone" update-ref refs/tags/origin/main "$_tt1_a"
    _tt_expect "TT3[unset+local tag]" "$d/tt1/clone" 1 "(refs/tags/origin/main; found: local)" "with the switch absent a local origin/main tag is still refused (the local check is not skipped)"
    _tt_git -C "$d/tt1/clone" update-ref -d refs/tags/origin/main
    mkdir -p "$d/tt3nogit"; _tt_mode="yes"
    _tt_expect "TT3[local first]" "$d/tt3nogit" 1 "cannot list this checkout's refs" "the local listing runs before the switch is parsed (a garbled switch outside a repository dies on the listing first)"
    unset _tt_mode

    # TT4 / TT5 — per job, in both workflows (each mutant edits ONLY the named job's block, so a pass in one job cannot mask a miss in another).
    for _tt_wf in ci ag; do
      if [ "$_tt_wf" = ci ]; then _tt_f=$_tt_ci; _tt_jobs=$TT_CI_JOBS; _tt_excl=$TT_CI_EXCLUDED
      else _tt_f=$_tt_ag; _tt_jobs=$TT_AG_JOBS; _tt_excl=$TT_AG_EXCLUDED; fi
      for _tt_j in $_tt_jobs; do
        _tt_l="$_tt_wf/$_tt_j"
        if [ -f "$_tt_f" ] && check_trunk_tag_tripwire "$_tt_f" "$_tt_j" >/dev/null 2>&1; then
          echo "selftest PASS: TT4a[$_tt_l] — the live job carries the step, ordered and unconditional (the anchor the mutants are measured against)"
        else echo "selftest FAIL: TT4a[$_tt_l] — the live job does not pass the step check"; sf=1; fi
        _tt_mut "$_tt_f" "$_tt_j" delete > "$d/tt-m.yml"
        _t4_msg=$(check_trunk_tag_tripwire "$d/tt-m.yml" "$_tt_j" 2>&1 >/dev/null || true)
        case "$_t4_msg" in
          *"$_tt_j job has no trunk-tag tripwire step"*) echo "selftest PASS: TT4b[$_tt_l] — the step deleted -> FAIL, naming the job" ;;
          *) echo "selftest FAIL: TT4b[$_tt_l] — the deleted step was not caught as absent; msg='$_t4_msg'"; sf=1 ;;
        esac
        _tt_mut "$_tt_f" "$_tt_j" move > "$d/tt-m.yml"
        _t4_msg=$(check_trunk_tag_tripwire "$d/tt-m.yml" "$_tt_j" 2>&1 >/dev/null || true)
        case "$_t4_msg" in
          *"does not precede the credential drop or the first PR-tree invocation"*) echo "selftest PASS: TT4c[$_tt_l] — the step moved after the drop or the PR-tree invocation -> FAIL" ;;
          *) echo "selftest FAIL: TT4c[$_tt_l] — the misordered step was not caught; msg='$_t4_msg'"; sf=1 ;;
        esac
        tt_body_of "$_tt_f" "$_tt_j" > "$d/tt-body-j.sh" 2>/dev/null || :
        if [ -s "$_tt_bodyf" ] && cmp -s "$_tt_bodyf" "$d/tt-body-j.sh"; then
          echo "selftest PASS: TT5[$_tt_l] — the run: body is byte-identical to the first copy"
        else echo "selftest FAIL: TT5[$_tt_l] — the run: body is missing or differs from the first copy"; sf=1; fi
        # rule (e): the remote switch is exactly "1" in the remote job (removed or "0" -> FAIL) and absent everywhere else (added -> FAIL).
        if [ "$_tt_j" = "$TT_REMOTE_JOB" ]; then _tt_ems="remove zero"; else _tt_ems="add"; fi
        for _tt_em in $_tt_ems; do
          _tt_envmut "$_tt_f" "$_tt_j" "$_tt_em" > "$d/tt-m.yml"
          _t4_msg=$(check_trunk_tag_tripwire "$d/tt-m.yml" "$_tt_j" 2>&1 >/dev/null || true)
          case "$_t4_msg" in
            *"(rule e)"*) echo "selftest PASS: TT4e[$_tt_l][$_tt_em] — the TRUNK_TAG_REMOTE env $_tt_em -> FAIL (rule e)" ;;
            *) echo "selftest FAIL: TT4e[$_tt_l][$_tt_em] — the env mutant was not caught; msg='$_t4_msg'"; sf=1 ;;
          esac
        done
        # TT6 — this job's checkouts keep main's persist-credentials values (no job gains a token).
        if [ -f "$_tt_f" ] && check_tt_credentials "$_tt_wf" "$_tt_f" "$_tt_j" >/dev/null 2>&1; then
          echo "selftest PASS: TT6[$_tt_l] — every checkout keeps main's persist-credentials value"
        else echo "selftest FAIL: TT6[$_tt_l] — a checkout's persist-credentials differs from main"; sf=1; fi
      done
      # TT4z — the list itself: a job that holds tags (fetch-depth 0, fetch-tags true, or a fetch that may bring them) is guarded or a named exclusion.
      if check_tt_tagbearing "$_tt_f" "$_tt_jobs" "$_tt_excl" >/dev/null 2>&1; then
        echo "selftest PASS: TT4z[$_tt_wf] — every tag-bearing job is guarded or a named exclusion"
      else echo "selftest FAIL: TT4z[$_tt_wf] — an unlisted tag-bearing job"; sf=1; fi
    done
    # TT4f (review F1) — the step placed between # CRED-DROP-END and the first conformance/ line (every job that carries a drop block): the drop is gone by then, so the step must still red. The limit is the marker, not a literal unset line.
    for _tt_fw in ci:ceremony-binding ci:loop-state ci:review-lane ag:ceremony-binding ag:review-lane ag:loop-state; do
      if [ "${_tt_fw%%:*}" = ci ]; then _tt_f=$_tt_ci; else _tt_f=$_tt_ag; fi
      _tt_j=${_tt_fw#*:}
      _tt_mut "$_tt_f" "$_tt_j" afterdrop > "$d/tt-m.yml"
      _t4_msg=$(check_trunk_tag_tripwire "$d/tt-m.yml" "$_tt_j" 2>&1 >/dev/null || true)
      case "$_t4_msg" in
        *"does not precede the credential drop or the first PR-tree invocation"*) echo "selftest PASS: TT4f[$_tt_fw] — the step placed after # CRED-DROP-END, before the first conformance/ line -> FAIL" ;;
        *) echo "selftest FAIL: TT4f[$_tt_fw] — the step after the drop block was not caught; msg='$_t4_msg'"; sf=1 ;;
      esac
    done
    # A later fetch that may bring tags (ceremony-binding's --no-tags dropped) -> FAIL on rule (d).
    _tt_mut "$_tt_ci" ceremony-binding nofl > "$d/tt-m.yml"
    _t4_msg=$(check_trunk_tag_tripwire "$d/tt-m.yml" ceremony-binding 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"may bring tags in"*) echo "selftest PASS: TT4d — a tag-fetching git fetch after the step -> FAIL" ;;
      *) echo "selftest FAIL: TT4d — the tag-fetching fetch was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    # TT6 load-bearing negatives, both directions: the revision-2 shape (the adopter loop-state head checkout WITHOUT persist-credentials: false, a token it never had) and its mirror (persist-credentials: false added to the kit ceremony-binding checkout, which would break its notes fetch and the remote read).
    _tt_pcmut "$_tt_ag" loop-state remove > "$d/tt-m.yml"
    _t4_msg=$(check_tt_credentials ag "$d/tt-m.yml" loop-state 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"loop-state (ag) persist-credentials differs from main"*) echo "selftest PASS: TT6[LS] — the adopter loop-state head checkout without persist-credentials: false -> FAIL, naming the job" ;;
      *) echo "selftest FAIL: TT6[LS] — the revision-2 credential shape was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    _tt_pcmut "$_tt_ci" ceremony-binding add > "$d/tt-m.yml"
    _t4_msg=$(check_tt_credentials ci "$d/tt-m.yml" ceremony-binding 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"ceremony-binding (ci) persist-credentials differs from main"*) echo "selftest PASS: TT6[CB] — persist-credentials: false added to the kit ceremony-binding checkout -> FAIL, so the pin binds both ways" ;;
      *) echo "selftest FAIL: TT6[CB] — the mirror mutant was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    # TT4z mutants (job|yaml line|trigger): a new job with a depth-0 checkout, an excluded job gaining fetch-tags, a new job whose fetch lacks --no-tags.
    for _tz in "zz-new|fetch-depth: 0|fetch-depth:0" "secret-scan|fetch-tags: true|fetch-tags:true" "zz-fetch|run: git fetch origin|git-fetch-may-bring-tags"; do
      _tz_job=${_tz%%|*}; _tz_rest=${_tz#*|}; _tz_line=${_tz_rest%%|*}; _tz_trig=${_tz_rest#*|}
      { cat "$_tt_ci"; printf '  %s:\n    steps:\n      - uses: actions/checkout@x\n        with:\n          %s\n' "$_tz_job" "$_tz_line"; } > "$d/tt-z.yml"
      _t4_msg=$(check_tt_tagbearing "$d/tt-z.yml" "$TT_CI_JOBS" "$TT_CI_EXCLUDED" 2>&1 >/dev/null || true)
      case "$_t4_msg" in
        *"job $_tz_job holds tags ($_tz_trig)"*) echo "selftest PASS: TT4z[$_tz_job] — a new $_tz_trig trigger outside the list -> FAIL, naming the job and the trigger" ;;
        *) echo "selftest FAIL: TT4z[$_tz_job] — the unlisted $_tz_trig trigger was not caught; msg='$_t4_msg'"; sf=1 ;;
      esac
    done
    # TT4zd (SWAS-409): the two docs legs are the depth-0 jobs now. With the exclusion list WITHOUT them, TT4z must red on the real ci.yml, naming the leg
    # and the trigger — the proof that the two names added to TT_CI_EXCLUDED are load-bearing (and that the docs join, at the default depth, needs none).
    for _tz_leg in conformance-docs-1 conformance-docs-2; do
      _t4_msg=$(check_tt_tagbearing "$_tt_ci" "$TT_CI_JOBS" "conformance-core secret-scan" 2>&1 >/dev/null || true)
      case "$_t4_msg" in
        *"job $_tz_leg holds tags (fetch-depth:0)"*) echo "selftest PASS: TT4zd[$_tz_leg] — without its name in TT_CI_EXCLUDED the real ci.yml's depth-0 docs leg -> FAIL, naming the job and the trigger" ;;
        *) echo "selftest FAIL: TT4zd[$_tz_leg] — the leg was not flagged without its exclusion; msg='$_t4_msg'"; sf=1 ;;
      esac
    done
    case "$TT_CI_EXCLUDED" in
      *conformance-docs-1*conformance-docs-2*) echo "selftest PASS: TT4ze — TT_CI_EXCLUDED names both docs legs" ;;
      *) echo "selftest FAIL: TT4ze — TT_CI_EXCLUDED lacks a docs leg: $TT_CI_EXCLUDED"; sf=1 ;;
    esac
    # TT4zr (SWAS-1421): records-checks holds depth 0 (whitespace-clean reads the history) and is a named exclusion; without its name the real ci.yml must red on it.
    _t4_msg=$(check_tt_tagbearing "$_tt_ci" "$TT_CI_JOBS" "conformance-core secret-scan conformance-docs-1 conformance-docs-2 h2-face" 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"job records-checks holds tags (fetch-depth:0)"*) echo "selftest PASS: TT4zr — without its name in TT_CI_EXCLUDED the real ci.yml's depth-0 records-checks job -> FAIL, naming the job" ;;
      *) echo "selftest FAIL: TT4zr — records-checks was not flagged without its exclusion; msg='$_t4_msg'"; sf=1 ;;
    esac
    case " $TT_CI_EXCLUDED " in
      *" records-checks "*) echo "selftest PASS: TT4zs — TT_CI_EXCLUDED names records-checks" ;;
      *) echo "selftest FAIL: TT4zs — TT_CI_EXCLUDED lacks records-checks"; sf=1 ;;
    esac
    case " $TT_CI_EXCLUDED " in
      *" conformance-docs "*) echo "selftest FAIL: TT4zf — the docs JOIN is still in TT_CI_EXCLUDED, but it checks out at the default depth and holds no tags: drop it"; sf=1 ;;
      *) echo "selftest PASS: TT4zf — the docs join (default-depth checkout) is not in TT_CI_EXCLUDED" ;;
    esac
    # TT7 (SWAS-258) — profiles/adopter-trunk-trace.yml, the third workflow file: its three jobs (trunk-read, trunk-trace, trunk-judge) hold NO tags
    # (default-depth checkouts and --no-tags fetches only; trunk-judge is the one named depth-0 exclusion, TT_TR_EXCLUDED, because it reads 40-hex shas
    # only), so none owes a tripwire and the file joins neither TT_AG_JOBS nor TT_CI_EXCLUDED. What is pinned instead, on the real
    # file: no tag-bearing job (the scan against EMPTY declared list and TT_TR_EXCLUDED), main's persist-credentials value (the TT_PC_TABLE `tt` row), and the full-ref
    # trunk read (check_trunk_full_ref; TF6 also sweeps profiles/*.yml). Each is graded against a mutant of the real file that must red.
    _tt_tr="$_agg_kr/profiles/adopter-trunk-trace.yml"
    if [ -f "$_tt_tr" ] && check_tt_tagbearing "$_tt_tr" "" "$TT_TR_EXCLUDED" >/dev/null 2>&1; then
      echo "selftest PASS: TT7a — the trunk-trace file holds no tags beyond the named depth-0 exclusion (trunk-judge: no fetch-tags, every git fetch carries --no-tags), so no tripwire is owed"
    else echo "selftest FAIL: TT7a — profiles/adopter-trunk-trace.yml is missing or a job in it holds tags without a tripwire (beyond the trunk-judge depth-0 exclusion)"; sf=1; fi
    { cat "$_tt_tr"; printf '  zz-tags:\n    steps:\n      - uses: actions/checkout@x\n        with:\n          fetch-depth: 0\n'; } > "$d/tt-tr.yml"
    _t4_msg=$(check_tt_tagbearing "$d/tt-tr.yml" "" "$TT_TR_EXCLUDED" 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"job zz-tags holds tags (fetch-depth:0)"*) echo "selftest PASS: TT7b — a depth-0 job added beside the trunk-trace jobs -> FAIL, naming the job (the exclusion names only trunk-judge)" ;;
      *) echo "selftest FAIL: TT7b — the added depth-0 job was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    # TT7-x1: fetch-tags: true added under trunk-judge's checkout reds even though trunk-judge is excluded (the exclusion covers the depth-0 trigger only).
    awk '{ print } /^  trunk-judge:[ \t]*$/ { j = 1 } j && /^          fetch-depth: 0[ \t]*$/ && !d { print "          fetch-tags: true"; d = 1 }' "$_tt_tr" > "$d/tt-tr.yml"
    _t4_msg=$(check_tt_tagbearing "$d/tt-tr.yml" "" "$TT_TR_EXCLUDED" 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"job trunk-judge holds tags (fetch-tags:true)"*) echo "selftest PASS: TT7-x1 — fetch-tags: true under trunk-judge's checkout -> FAIL, naming the job (only the depth-0 trigger is excluded)" ;;
      *) echo "selftest FAIL: TT7-x1 — the fetch-tags mutant in trunk-judge was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    # TT7-x2: a plain git fetch origin step (no --no-tags) added to trunk-judge, the file's last job, reds too.
    { cat "$_tt_tr"; printf '      - run: git fetch origin\n'; } > "$d/tt-tr.yml"
    _t4_msg=$(check_tt_tagbearing "$d/tt-tr.yml" "" "$TT_TR_EXCLUDED" 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"job trunk-judge holds tags (git-fetch-may-bring-tags)"*) echo "selftest PASS: TT7-x2 — a git fetch origin (no --no-tags) step in trunk-judge -> FAIL, naming the job" ;;
      *) echo "selftest FAIL: TT7-x2 — the tag-bearing git fetch mutant in trunk-judge was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    if check_tt_credentials tt "$_tt_tr" trunk-trace >/dev/null 2>&1; then
      echo "selftest PASS: TT7c — the trunk-trace checkout keeps the persisted credential its two fetches need (it is dropped by the CRED-DROP block, not by the flag)"
    else echo "selftest FAIL: TT7c — the trunk-trace checkout's persist-credentials differs from the TT_PC_TABLE row"; sf=1; fi
    _tt_pcmut "$_tt_tr" trunk-trace add > "$d/tt-tr.yml"
    _t4_msg=$(check_tt_credentials tt "$d/tt-tr.yml" trunk-trace 2>&1 >/dev/null || true)
    case "$_t4_msg" in
      *"trunk-trace (tt) persist-credentials differs from main"*) echo "selftest PASS: TT7d — persist-credentials: false added to the trunk-trace checkout -> FAIL (it would break the fetches)" ;;
      *) echo "selftest FAIL: TT7d — the credential mutant was not caught; msg='$_t4_msg'"; sf=1 ;;
    esac
    if check_trunk_full_ref "$_tt_tr" >/dev/null 2>&1; then
      echo "selftest PASS: TT7e — trunk-trace reads the trunk by its full ref only (no short name, no tag can stand in)"
    else echo "selftest FAIL: TT7e — trunk-trace reads the trunk by a short name"; sf=1; fi
    sed 's# --from "refs/remotes/origin/\${DEFAULT_BRANCH}"# --from origin/main#' "$_tt_tr" > "$d/tt-tr.yml"
    if cmp -s "$d/tt-tr.yml" "$_tt_tr"; then echo "selftest FAIL: TT7f setup — the short-name mutant did not differ from the real file"; sf=1
    elif check_trunk_full_ref "$d/tt-tr.yml" >/dev/null 2>&1; then echo "selftest FAIL: TT7f — a --from short name in trunk-trace was NOT caught"; sf=1
    else echo "selftest PASS: TT7f — --from origin/main in trunk-trace -> FAIL (the full-ref lock binds the new file)"; fi
  else
    echo "selftest SKIP: TT0-TT5 — not a kit tree"
  fi
  _st_mark TT

  # ── SWAS-246 — the trunk is read by its FULL ref (TF0-TF6) ─────────────────────────────────
  mkdir -p "$d/tf"
  _tf_hdr='jobs:\n  x:\n    steps:\n      - run: |\n'
  _tf_fetch_old="git fetch --no-tags origin main:refs/remotes/origin/main || true"
  _tf_bl='BACK''LOG.md'  # fixture TEXT only: assembled from parts so no source line is a literal board read to board-parser-drift
  _tf_show_old="if git show origin/main:${_tf_bl} > /tmp/base-${_tf_bl} 2>/dev/null; then"
  _tf_diff_old='git -c core.quotePath=false diff --name-only -z --no-renames "origin/${BASE_REF}...HEAD" > /tmp/changed.z'
  _tf_ls_good="  loop-state:\n    steps:\n      - run: |\n          git fetch --no-tags origin '+refs/heads/main:refs/remotes/origin/main' || true\n          git show-ref --verify -q refs/remotes/origin/main || exit 1\n          sh scripts/promotion-verify.sh trace --recent 10 --from refs/remotes/origin/main\n"
  printf "jobs:\n$_tf_ls_good  backlog-presence:\n    steps:\n      - run: |\n          git -c core.quotePath=false diff --name-only -z --no-renames \"refs/remotes/origin/\${BASE_REF}...HEAD\" > /tmp/changed.z\n          if git show refs/remotes/origin/main:${_tf_bl} > /tmp/base-${_tf_bl} 2>/dev/null; then\n" > "$d/tf/good.yml"
  if check_trunk_full_ref "$d/tf/good.yml" >/dev/null 2>&1; then
    echo "selftest PASS: TF1 — the four fixed spellings and the show-ref guard -> PASS"
  else echo "selftest FAIL: TF1 — good fixture wrongly failed"; sf=1; fi
  printf "${_tf_hdr}          $_tf_fetch_old\n" > "$d/tf/fetch.yml"
  if check_trunk_full_ref "$d/tf/fetch.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: TF2 — today's short-name fetch line was NOT caught"; sf=1
  else echo "selftest PASS: TF2 — today's short-name fetch line -> FAIL"; fi
  printf "${_tf_hdr}          sh scripts/promotion-verify.sh trace --recent 10 --from origin/main\n" > "$d/tf/from.yml"
  if check_trunk_full_ref "$d/tf/from.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: TF3 — --from origin/main was NOT caught"; sf=1
  else echo "selftest PASS: TF3 — --from origin/main -> FAIL"; fi
  printf "${_tf_hdr}          $_tf_show_old\n" > "$d/tf/show.yml"
  printf "${_tf_hdr}          $_tf_diff_old\n" > "$d/tf/diff.yml"
  if check_trunk_full_ref "$d/tf/show.yml" >/dev/null 2>&1 || check_trunk_full_ref "$d/tf/diff.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: TF4 — an exact live 'if git show origin/main' or 'git -c k=v diff origin/' line was NOT caught"; sf=1
  else echo "selftest PASS: TF4 — the exact live git show and git -c diff lines -> FAIL"; fi
  printf "jobs:\n$_tf_ls_good" | grep -vF 'show-ref' > "$d/tf/noguard.yml"
  if check_trunk_full_ref "$d/tf/noguard.yml" >/dev/null 2>&1; then
    echo "selftest FAIL: TF4b — a loop-state trace with no show-ref guard was NOT caught"; sf=1
  else echo "selftest PASS: TF4b — loop-state without the show-ref guard -> FAIL"; fi
  printf "${_tf_hdr}          # git show origin/main:${_tf_bl}\n          echo \"merge-base between HEAD and origin/\$X\"\n" > "$d/tf/prose.yml"
  if check_trunk_full_ref "$d/tf/prose.yml" >/dev/null 2>&1; then
    echo "selftest PASS: TF5 — a comment and an echo line are not judged"
  else echo "selftest FAIL: TF5 — prose wrongly failed"; sf=1; fi

  # TF6 real-fleet backstop (kit tree only): S1-S4 are fixed in every workflow and template.
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    _tf_bad=0
    for _tf_wf in "$_agg_kr"/.github/workflows/*.yml "$_agg_kr"/profiles/*.yml "$_agg_kr"/profiles/*/ci.yml; do
      [ -f "$_tf_wf" ] || continue
      check_trunk_full_ref "$_tf_wf" || _tf_bad=1
    done
    if [ "$_tf_bad" = 0 ]; then
      echo "selftest PASS: TF6 — every workflow and profile template reads the trunk by its full ref"
    else echo "selftest FAIL: TF6 — a workflow or template reads the trunk by a short name a tag can shadow"; sf=1; fi
  else
    echo "selftest SKIP: TF6 — not a kit tree"
  fi

  # TF0 premise (local bare repo, no network): the short spelling lands a same-named tag, the full
  # spelling lands the trunk, and show-ref --verify refuses a tag named refs/remotes/origin/main.
  _tf_g="git -c commit.gpgsign=false -c user.name=t -c user.email=t@t"
  git init -q --bare "$d/tf/o.git" && git init -q "$d/tf/w" && git -C "$d/tf/w" symbolic-ref HEAD refs/heads/main \
    && $_tf_g -C "$d/tf/w" commit -q --allow-empty -m a && git -C "$d/tf/w" tag main \
    && $_tf_g -C "$d/tf/w" commit -q --allow-empty -m b \
    && git -C "$d/tf/w" push -q "$d/tf/o.git" refs/heads/main refs/tags/main 2>/dev/null
  _tf_tag=$(git -C "$d/tf/w" rev-parse refs/tags/main 2>/dev/null); _tf_trunk=$(git -C "$d/tf/w" rev-parse refs/heads/main 2>/dev/null)
  git init -q "$d/tf/c1" && git init -q "$d/tf/c2"
  git -C "$d/tf/c1" fetch -q --no-tags "$d/tf/o.git" main:refs/remotes/origin/main 2>/dev/null
  git -C "$d/tf/c2" fetch -q --no-tags "$d/tf/o.git" '+refs/heads/main:refs/remotes/origin/main' 2>/dev/null
  if [ -n "$_tf_tag" ] && [ "$_tf_tag" != "$_tf_trunk" ] \
    && [ "$(git -C "$d/tf/c1" rev-parse refs/remotes/origin/main 2>/dev/null)" = "$_tf_tag" ] \
    && [ "$(git -C "$d/tf/c2" rev-parse refs/remotes/origin/main 2>/dev/null)" = "$_tf_trunk" ]; then
    echo "selftest PASS: TF0 — the short fetch lands the tag, the full fetch lands the trunk"
  else echo "selftest FAIL: TF0 — git's resolution no longer matches the premise of the full-ref lock"; sf=1; fi
  git -C "$d/tf/w" tag refs/remotes/origin/main "$_tf_tag" 2>/dev/null
  if [ "$(git -C "$d/tf/w" rev-parse refs/remotes/origin/main 2>/dev/null)" = "$_tf_tag" ] \
    && ! git -C "$d/tf/w" show-ref --verify -q refs/remotes/origin/main; then
    echo "selftest PASS: TF0b — a tag named refs/remotes/origin/main resolves, and show-ref --verify refuses it"
  else echo "selftest FAIL: TF0b — the show-ref --verify guard no longer refuses a tag spelling"; sf=1; fi
  _st_mark TF

  # ST0-ST8 (SWAS-363) — the selftest fails closed. These cells sit in the LAST section and each planted copy dies right after its _st_begin call,
  # before it reaches any section, so a copy can never start copies of its own (no environment seam exists; ST5 asserts it). The copy lives at
  # $d/st/conformance/ci-gates.sh; its kit root ($d/st) is never read. ST0, the positive control, is printed by _st_end itself on the real run.
  # The call word, the exit-trap word and the awk builtin are assembled from parts, so no source line here is itself a mark, a trap line or a
  # bare use of the builtin (the static checks below, and `grep -w`, read this file).
  mkdir -p "$d/st/conformance"
  _st_mk=_st_ma; _st_mk="${_st_mk}rk"
  _st_tr=tra; _st_tr="${_st_tr}p"
  _st_xp=e; _st_xp="${_st_xp}xp"
  _st_dn=_st_do; _st_dn="${_st_dn}ne"
  _st_plant() {  # <plant-line> [<line-to-drop>] -> the real file with the plant right after the _st_begin call (and one line dropped); _st_planted says whether it landed
    awk -v plant="$1" -v drop="${2:-}" '
      drop != "" && index($0, drop) { next }
      { print }
      /^  _st_begin$/ { print "  " plant }' "$0" > "$d/st/conformance/ci-gates.sh"
    if grep -qxF -- "  $1" "$d/st/conformance/ci-gates.sh"; then _st_planted=1
    else _st_planted=0; echo "selftest FAIL: ST — plant not inserted ($1): the copy is not run, and the cell that needed it is not judged"; sf=1; fi
  }
  _st_run() {  # <name=value preset for the copy's environment> -> _st_out, _st_rc of the planted copy (not run when the plant did not land)
    if [ "$_st_planted" != 1 ]; then _st_out=''; _st_rc=-1; return 0; fi
    if _st_out=$(env "$1" sh "$d/st/conformance/ci-gates.sh" --selftest 2>&1); then _st_rc=0; else _st_rc=$?; fi
  }
  _st_judge() {  # <id> <desc> <want-rc> <needle>... -> PASS when _st_rc is <want-rc> and _st_out holds every needle
    if [ "$_st_planted" != 1 ]; then return 0; fi
    _sj_id=$1; _sj_desc=$2; _sj_rc=$3; shift 3
    _sj_ok=1
    if [ "$_st_rc" != "$_sj_rc" ]; then _sj_ok=0; fi
    for _sj_n in "$@"; do
      case "$_st_out" in
        *"$_sj_n"*) : ;;
        *) _sj_ok=0 ;;
      esac
    done
    if [ "$_sj_ok" = 1 ]; then echo "selftest PASS: $_sj_id — $_sj_desc"
    else echo "selftest FAIL: $_sj_id — $_sj_desc (rc=$_st_rc want $_sj_rc; needles: $*; out='$_st_out')"; sf=1; fi
  }
  _st_endmark="ended before its end marker"
  _st_plant "exit 0"
  _st_run _st_probe=0; _st1_out=$_st_out
  _st_judge ST1 "a planted exit 0 right after _st_begin -> the copy exits 1, naming the missing end marker and no section reached" 1 "$_st_endmark" "last section: none"
  _st_plant "awk 'BEGIN { $_st_xp = 1 }'; exit 97"
  _st_run _st_probe=0; _st2_out=$_st_out
  _st_judge ST2 "a builtin used as an awk variable (the F1 trigger) aborts the copy -> exit 1, naming the missing end marker" 1 "$_st_endmark" "last section: none"
  if [ "$_st_planted" = 1 ]; then
    case "$_st_out" in
      *"rc 97"*) echo "selftest FAIL: ST2b — the awk accepted the builtin as a variable, so ST2 replayed nothing (the copy reached its backstop exit 97)"; sf=1 ;;
      *) echo "selftest PASS: ST2b — the awk really aborted (the backstop exit 97 was not reached)" ;;
    esac
  fi
  _st_plant "exit 0"
  _st_run "$_st_dn=1"
  _st_judge ST4 "an environment-preset _st_done=1 plus a planted exit 0 still exits 1 (the state is reset with no conditions)" 1 "$_st_endmark"
  case "$_st1_out$_st2_out" in
    *"selftest PASS: ST"*) echo "selftest FAIL: ST5 — a planted copy printed an ST cell, so it ran past its plant and could nest copies of its own"; sf=1 ;;
    *) echo "selftest PASS: ST5 — the planted copies die before any section (no ST cell line in their output), so they cannot recurse" ;;
  esac
  _st_plant "kill -TERM \$\$"
  _st_run _st_probe=0
  _st_judge ST7 "a TERM sent to the copy exits 1 with rc 130 named (an interrupted run is never green)" 1 "$_st_endmark" "rc 130"
  _st_plant "kill -TERM \$\$" "$_st_tr 'exit 130' INT TERM"
  _st_run _st_probe=0
  _st_named=0
  case "$_st_out" in
    *"rc 130"*) _st_named=1 ;;
  esac
  if [ "$_st_planted" != 1 ]; then :
  elif grep -qF "$_st_tr 'exit 130' INT TERM" "$d/st/conformance/ci-gates.sh"; then
    echo "selftest FAIL: ST7m — the INT/TERM line was not dropped from the mutant (nothing to mutate)"; sf=1
  elif [ "$_st_rc" = 1 ] && [ "$_st_named" = 1 ]; then
    echo "selftest FAIL: ST7m — without the INT/TERM line a TERM still read as exit 1 with rc 130 named: ST7 pins nothing"; sf=1
  else echo "selftest PASS: ST7m — without the INT/TERM line a TERM no longer reads as exit 1 with rc 130 named (rc=$_st_rc), so ST7 has teeth"; fi
  # ST3 — the ledger, in-process: the exact set, each id once, in any order.
  _st_ledger() {  # <id> <list> <seen> <want-needle|-> <desc> -> a '-' needle wants rc 0, otherwise rc 1 naming the needle
    if _sl_o=$(_st_check "$2" "$3"); then _sl_rc=0; else _sl_rc=1; fi
    _sl_named=0
    case "$_sl_o" in
      *"$4"*) _sl_named=1 ;;
    esac
    if [ "$4" = "-" ] && [ "$_sl_rc" = 0 ]; then echo "selftest PASS: $1 — $5"
    elif [ "$4" != "-" ] && [ "$_sl_rc" = 1 ] && [ "$_sl_named" = 1 ]; then echo "selftest PASS: $1 — $5 -> RED, naming '$4'"
    else echo "selftest FAIL: $1 — $5 (rc=$_sl_rc, needle '$4'): $_sl_o"; sf=1; fi
  }
  _st_ledger ST3a "A B" " B A" - "every listed section marked once, in any order -> OK"
  _st_ledger ST3 "A B" " A" "section B" "a section never reached"
  _st_ledger ST3b "A B" " A B B" "section B was marked 2 times" "a section marked twice"
  _st_ledger ST3c "A" " A Z" "section Z" "a mark for an id outside the list"
  # ST3d — _st_end itself: a shortfall sets sf (so the verdict line follows) and still sets the end marker; a complete ledger leaves sf alone.
  _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; _ST_SECTIONS="A B"; _st_seen=" A"; sf=0; _st_end --no-trap-check >/dev/null; echo "$sf$_st_done")
  if [ "$_st_sf" = 11 ]; then echo "selftest PASS: ST3d — _st_end on a shortfall sets sf=1 and the end marker (the verdict line then reds)"
  else echo "selftest FAIL: ST3d — _st_end on a shortfall left sf/_st_done as '$_st_sf' (want 11)"; sf=1; fi
  _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; _ST_SECTIONS="A B"; _st_seen=" B A"; sf=0; _st_end --no-trap-check >/dev/null; echo "$sf$_st_done")
  if [ "$_st_sf" = 01 ]; then echo "selftest PASS: ST3e — _st_end on a complete ledger leaves sf=0 and sets the end marker"
  else echo "selftest FAIL: ST3e — _st_end on a complete ledger left sf/_st_done as '$_st_sf' (want 01)"; sf=1; fi
  # ST8 — S3: _st_end also reads the shell's own trap listing; a replaced EXIT trap (one that no longer names _st_done) sets sf. The trap is set inside the subshell, so the listing is that subshell's own.
  _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; $_st_tr ':' EXIT; _ST_SECTIONS="A"; _st_seen=" A"; sf=0; _st_end >/dev/null; echo "$sf")
  if [ "$_st_sf" = 1 ]; then echo "selftest PASS: ST8m — _st_end with the EXIT trap replaced sets sf=1 (the EXIT trap was replaced)"
  else echo "selftest FAIL: ST8m — _st_end with a replaced EXIT trap left sf='$_st_sf' (want 1)"; sf=1; fi
  _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; $_st_tr 'x=$_st_done' EXIT; _ST_SECTIONS="A"; _st_seen=" A"; sf=0; _st_end >/dev/null; echo "$sf")
  if [ "$_st_sf" = 0 ]; then echo "selftest PASS: ST8b — _st_end with an EXIT trap that names _st_done leaves sf=0"
  else echo "selftest FAIL: ST8b — _st_end with an EXIT trap naming _st_done left sf='$_st_sf' (want 0)"; sf=1; fi
  _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; $_st_tr - EXIT; $_st_tr 'x=$_st_done' INT; _ST_SECTIONS="A"; _st_seen=" A"; sf=0; _st_end >/dev/null; echo "$sf")
  if [ "$_st_sf" = 1 ]; then echo "selftest PASS: ST8c — a trap that names _st_done on INT, not EXIT, does not count (sf=1)"
  else echo "selftest FAIL: ST8c — _st_end accepted a non-EXIT trap naming _st_done (sf='$_st_sf', want 1)"; sf=1; fi
  # ST8cm — the mutant of ST8c: _st_end with its EXIT-line requirement loosened back to "any trap line naming _st_done". Its function text is cut out of the mutated copy and sourced in a subshell.
  awk '{ if (index($0, "# ST8EXIT") && index($0, "_st8=1")) $0 = "        *_st_done*) _st8=1 ;;   # ST8LOOSE" } { print }' "$0" > "$d/st/m8c.sh"
  sed -n '/^_st_end() {/,/^}/p' "$d/st/m8c.sh" > "$d/st/end_m.sh"
  if cmp -s "$0" "$d/st/m8c.sh" || ! grep -qF '# ST8LOOSE' "$d/st/end_m.sh"; then
    echo "selftest FAIL: ST8cm — the loosening was not applied to the copy (nothing to mutate)"; sf=1
  else
    _st_sf=$(_unv_f="$d/st/um"; : > "$_unv_f"; . "$d/st/end_m.sh"; $_st_tr - EXIT; $_st_tr 'x=$_st_done' INT; _ST_SECTIONS="A"; _st_seen=" A"; sf=0; _st_end >/dev/null; echo "$sf")
    if [ "$_st_sf" = 0 ]; then echo "selftest PASS: ST8cm — with the EXIT-line requirement loosened, the ST8c scenario reads sf=0, so ST8c would red (it has teeth)"
    else echo "selftest FAIL: ST8cm — with the EXIT-line requirement loosened the ST8c scenario still reads sf='$_st_sf': ST8c pins nothing"; sf=1; fi
  fi  # ST3m — every _ST_SECTIONS id is exactly one plain top-level mark line in selftest() (a mark in a pipeline or a subshell would be lost).
  if _st_o=$(check_st_marks "$0"); then echo "selftest PASS: ST3m0 — every _ST_SECTIONS id has exactly one plain top-level mark line in selftest()"
  else echo "selftest FAIL: ST3m0 — the real file's marks do not match _ST_SECTIONS: $_st_o"; sf=1; fi
  sed "/^  ${_st_mk} OT\$/d" "$0" > "$d/st/m1.sh"
  sed "s/^  ${_st_mk} DQ\$/  true | ${_st_mk} DQ/" "$0" > "$d/st/m2.sh"
  awk -v m="  $_st_mk RP" '{ print } $0 == m { print }' "$0" > "$d/st/m3.sh"
  awk -v l="  $_st_dn=1" '{ print } /^  _st_begin$/ { print l }' "$0" > "$d/st/m4.sh"
  sed '/^  _st_end$/d' "$0" > "$d/st/m5.sh"
  awk '{ print } $0 == "  _st_end" { print "  sf=0" }' "$0" > "$d/st/m6.sh"
  for _st_m in "m1:section OT:ST3m:a mark deleted" "m2:section DQ:ST3m2:a mark moved into a pipeline" "m3:section RP:ST3m3:a mark doubled" \
               "m4:exactly one assignment, inside _st_end():ST3m4:a second end-marker assignment planted after _st_begin" \
               "m5:exactly once as a plain top-level line:ST3m5:the _st_end call deleted" \
               "m6:immediately before the verdict line:ST3m6:a line planted between the _st_end call and the verdict"; do
    _st_f=${_st_m%%:*}; _st_r=${_st_m#*:}; _st_want=${_st_r%%:*}; _st_r=${_st_r#*:}
    _st_id=${_st_r%%:*}; _st_desc=${_st_r#*:}
    if cmp -s "$0" "$d/st/$_st_f.sh"; then echo "selftest FAIL: $_st_id — the mutant equals the original (nothing to mutate)"; sf=1
    else
      # the text is matched in-process with case: the old printf|grep -q verdict flipped once with the needle present (cause not reproduced; a writer SIGPIPE cannot change a non-pipefail status, so likely a grep spawn failure or a signal under load); case removes the external step
      if _st_o=$(check_st_marks "$d/st/$_st_f.sh"); then _st_cr=0; else _st_cr=$?; fi
      _st_named=0
      case "$_st_o" in
        *"$_st_want"*) _st_named=1 ;;
      esac
      if [ "$_st_cr" = 0 ]; then echo "selftest FAIL: $_st_id — $_st_desc was NOT caught"; sf=1
      elif [ "$_st_named" = 1 ]; then echo "selftest PASS: $_st_id — $_st_desc -> RED, naming '$_st_want'"
      else echo "selftest FAIL: $_st_id — $_st_desc reds without naming '$_st_want' (check rc $_st_cr, mutant $(wc -l < "$d/st/$_st_f.sh") lines, original $(wc -l < "$0"), $(grep -c '_st_done[[:space:]]*=[[:space:]]*1' "$d/st/$_st_f.sh" || :) end-marker lines): $_st_o"; sf=1; fi
    fi
  done
  # ST6 — exactly one exit trap (EXIT or 0) in the whole file; a second would silently replace the sentinel.
  if _st_o=$(check_one_exit_trap "$0"); then echo "selftest PASS: ST6a — the real file holds exactly one exit-trap line (the sentinel in _st_begin)"
  else echo "selftest FAIL: ST6a — $_st_o"; sf=1; fi
  _st_plant "$_st_tr 'rm -rf \"\$d\"' EXIT"; cp "$d/st/conformance/ci-gates.sh" "$d/st/m6.sh"
  _st_plant "$_st_tr 'rm -rf \"\$d\"' exit"; cp "$d/st/conformance/ci-gates.sh" "$d/st/m6c.sh"
  _st_plant "$_st_tr 'x' INT; return 0"; cp "$d/st/conformance/ci-gates.sh" "$d/st/m6d.sh"
  awk -v plant="$_st_tr ':' 0" '/^selftest\(\) \{/ { print plant } { print }' "$0" > "$d/st/m6b.sh"
  # ST6d is a negative control, not a mutant: a trap on INT followed by a separate command is not an exit trap, so the count stays at one
  if _st_o=$(check_one_exit_trap "$d/st/m6d.sh"); then echo "selftest PASS: ST6d — a trap on INT followed by a separate command is not counted as an exit trap"
  else echo "selftest FAIL: ST6d — a trap on INT followed by a separate command was counted: $_st_o"; sf=1; fi
  for _st_m in "m6:ST6:a second EXIT trap planted after _st_begin" "m6b:ST6b:a trap on 0 planted at top level outside selftest()" "m6c:ST6c:a trap on lowercase exit planted after _st_begin"; do
    _st_f=${_st_m%%:*}; _st_r=${_st_m#*:}; _st_id=${_st_r%%:*}; _st_desc=${_st_r#*:}
    _st_file="$d/st/$_st_f.sh"
    if cmp -s "$0" "$_st_file"; then echo "selftest FAIL: $_st_id — the mutant equals the original (nothing to mutate)"; sf=1
    else
      if _st_o=$(check_one_exit_trap "$_st_file"); then _st_cr=0; else _st_cr=$?; fi
      _st_named=0
      case "$_st_o" in
        *"want exactly one"*) _st_named=1 ;;
      esac
      if [ "$_st_cr" = 0 ]; then echo "selftest FAIL: $_st_id — $_st_desc was NOT caught"; sf=1
      elif [ "$_st_named" = 1 ]; then echo "selftest PASS: $_st_id — $_st_desc -> RED, naming 'want exactly one'"
      else echo "selftest FAIL: $_st_id — $_st_desc reds without naming 'want exactly one' (check rc $_st_cr): $_st_o"; sf=1; fi
    fi
  done
  # MTC1-MTC3 (SWAS-577) — the in-process matcher (_has) and the rc-aware wrapper (_grepx). Each cell carries its own mutant, applied as a function redefined in a subshell (no knob).
  _mtc_nl='
'
  _mtc_h="line one${_mtc_nl}line two"
  _mtc_fn=$(sed -n '/^_has() {/,/^}/p' "$0")
  _mtc_mut=$(printf '%s\n' "$_mtc_fn" | sed 's/\*"\$2"\*) return 0/*) return 0/')
  if _has "abc def" def && ! _has "abc def" xyz && _has "abc" "" && ! _has "" x && _has "$_mtc_h" "one${_mtc_nl}line" && ! _has "$_mtc_h" "two${_mtc_nl}line"; then
    if [ -n "$_mtc_fn" ] && [ "$_mtc_mut" != "$_mtc_fn" ] && ( eval "$_mtc_mut"; _has "abc def" xyz ); then echo "selftest PASS: MTC1 — _has answers present, absent, empty-needle and multi-line questions, and an always-true mutant made by a sed of the real function text flips the absent question (the cell has teeth)"
    else echo "selftest FAIL: MTC1 — the always-true mutant of _has did not apply or did not flip the absent-needle question"; sf=1; fi
  else echo "selftest FAIL: MTC1 — _has answered a present/absent/empty/multi-line question wrongly"; sf=1; fi
  _mtc_fn=$(sed -n '/^_has() {/,/^}/p' "$0")
  _mtc_want="y1${_mtc_nl}n1${_mtc_nl}y2${_mtc_nl}n2${_mtc_nl}y3${_mtc_nl}n3${_mtc_nl}y4${_mtc_nl}n4"
  for _mtc_sh in sh dash bash; do
    if ! command -v "$_mtc_sh" >/dev/null 2>&1; then echo "selftest SKIP: MTC2[$_mtc_sh] — the shell is absent here"; continue; fi
    _mtc_o=$("$_mtc_sh" -c "$_mtc_fn
_has 'x a\\b y' 'a\\b' && echo y1
_has 'x ab y' 'a\\b' || echo n1
_has 'x * y' '*' && echo y2
_has 'x ab y' '*' || echo n2
_has 'x ? y' '?' && echo y3
_has 'xy' '?' || echo n3
_has 'x [ y' '[' && echo y4
_has 'x a y' '[a]' || echo n4" 2>&1)
    if [ -n "$_mtc_fn" ] && [ "$_mtc_o" = "$_mtc_want" ]; then echo "selftest PASS: MTC2[$_mtc_sh] — _has treats a backslash and the glob characters * ? [ literally"
    else echo "selftest FAIL: MTC2[$_mtc_sh] — _has mishandled a backslash or glob needle (got: $_mtc_o)"; sf=1; fi
  done
  mkdir -p "$d/mtc/bin2" "$d/mtc/bin3"
  printf '#!/bin/sh\nexit 2\n' > "$d/mtc/bin2/grep"; chmod +x "$d/mtc/bin2/grep"
  printf '#!/bin/sh\nkill -TERM $$\n' > "$d/mtc/bin3/grep"; chmod +x "$d/mtc/bin3/grep"
  _mtc_r=$( _unv_f="$d/mtc/m0"; _grepx abc -q b && echo a0 || echo a$?; _grepx abc -q z && echo b0 || echo b$? )
  if [ "$_mtc_r" = "a0${_mtc_nl}b1" ] && [ ! -s "$d/mtc/m0" ]; then echo "selftest PASS: MTC3a — _grepx passes grep's rc 0 and rc 1 through and marks nothing"
  else echo "selftest FAIL: MTC3a — _grepx altered grep's own answer (got: $_mtc_r)"; sf=1; fi
  for _mtc_s in 2:bin2 143:bin3; do
    _mtc_rc=${_mtc_s%%:*}; _mtc_b=${_mtc_s#*:}
    if ( _unv_f="$d/mtc/m$_mtc_b"; PATH="$d/mtc/$_mtc_b:$PATH"; export PATH
         if _mtc_x=$(_grepx abc -q b 2>&1); then :; fi
         _has "$_mtc_x" "UNVERIFIED (grep rc=$_mtc_rc)" && [ -s "$_unv_f" ] && ! _unv_end >/dev/null ); then
      echo "selftest PASS: MTC3[$_mtc_b] — a grep that exits $_mtc_rc inside \$( ) prints UNVERIFIED (grep rc=$_mtc_rc), marks the run, and _unv_end reads non-zero"
    else echo "selftest FAIL: MTC3[$_mtc_b] — an unanswered grep (rc $_mtc_rc) was not marked or not read back by _unv_end"; sf=1; fi
  done
  _mtc_gx=$(sed -n '/^_grepx() {/,/^}/p' "$0")
  _mtc_gm=$(printf '%s\n' "$_mtc_gx" | sed '/>> "\$_unv_f"/d')
  if [ -n "$_mtc_gx" ] && [ "$_mtc_gm" != "$_mtc_gx" ] && ( _unv_f="$d/mtc/mm"; : > "$_unv_f"; PATH="$d/mtc/bin2:$PATH"; export PATH; eval "$_mtc_gm"
       if _mtc_x=$(_grepx abc -q b 2>&1); then :; fi
       _unv_end >/dev/null ); then echo "selftest PASS: MTC3m — with the marker write deleted from the real _grepx text (a sed), _unv_end reads clean, so MTC3's marker assertion has teeth"
  else echo "selftest FAIL: MTC3m — the marker-drop mutant of _grepx did not apply or still read non-zero: MTC3 pins nothing"; sf=1; fi
  # MTC6 (SWAS-577, S-LOW-1): a marker file that is missing or unnamed reads RED, never clean; the mutant is the real _unv_end text with its existence test turned off
  _mtc_ue=$(sed -n '/^_unv_end() {/,/^}/p' "$0")
  _mtc_um=$(printf '%s\n' "$_mtc_ue" | sed 's/^  if \[ -z .*# UNVMISS$/  if false; then/')
  if [ -n "$_mtc_ue" ] && [ "$_mtc_um" != "$_mtc_ue" ] && ( _unv_f="$d/mtc/gone"; rm -f "$_unv_f"; ! _unv_end >/dev/null ) && ( _unv_f=""; ! _unv_end >/dev/null ) \
     && ( _unv_f="$d/mtc/gone"; rm -f "$_unv_f"; eval "$_mtc_um"; _unv_end >/dev/null ); then echo "selftest PASS: MTC6 — _unv_end reads RED on a missing or unnamed marker file, and the real text with its existence test off reads clean (the cell has teeth)"
  else echo "selftest FAIL: MTC6 — _unv_end did not red on a missing marker, or its mutant did not apply or still read non-zero"; sf=1; fi
  _mtc_sf=$( _unv_f="$d/mtc/mbin2"; _ST_SECTIONS="A"; _st_seen=" A"; sf=0; _st_end --no-trap-check >/dev/null; echo "$sf" )
  if [ "$_mtc_sf" = 1 ]; then echo "selftest PASS: MTC3e — _st_end with a non-empty marker sets sf=1 (the verdict line then reds)"
  else echo "selftest FAIL: MTC3e — _st_end ignored a non-empty marker (sf='$_mtc_sf', want 1)"; sf=1; fi
  _st_mark ST

  # ── SWAS-281 (CI-TIME-BUDGET) — `--count-legs` (B4, B17) and the ci-time-report lock TW1 (B11) ──────────────────
  _cl_mk() {  # <root> <file> <yaml, with \n escapes>
    mkdir -p "$1/.github/workflows"; printf '%b' "$3" > "$1/.github/workflows/$2"
  }
  _cl_mut() {  # <name> <sed-expr> : a MUTANT of this very script, applied to a temp copy; prints its path, or fails if the mutation did not apply
    sed "$2" "$0" > "$d/mut-$1.sh"
    if cmp -s "$0" "$d/mut-$1.sh"; then echo "selftest FAIL: mutant $1 did not apply (the sed matched nothing)" >&2; return 1; fi
    printf '%s\n' "$d/mut-$1.sh"
  }
  _cl_pr='on:\n  pull_request:\n  push:\n    branches: [main]\njobs:\n'
  _cl_expect() {  # <leg> <root> <want-rc> <needle> <what> [script]: run `--count-legs <root>` and grade its rc and one needle
    _ce_s=${6:-$0}
    if _ce_o=$(sh "$_ce_s" --count-legs "$2" 2>&1); then _ce_rc=0; else _ce_rc=$?; fi
    case "$_ce_o" in *"$4"*) _ce_n=1 ;; *) _ce_n=0 ;; esac
    if [ "$_ce_rc" = "$3" ] && [ "$_ce_n" = 1 ]; then echo "selftest PASS: $1 — $5"
    else echo "selftest FAIL: $1 — $5 (rc=$_ce_rc want $3; needle '$4'; out='$_ce_o')"; sf=1; fi
  }
  _cl_mk "$d/cl1" a.yml "${_cl_pr}  a:\n    strategy:\n      fail-fast: false\n      matrix:\n        v: [x, y]\n        s: [1, 2, 3, 4]\n    steps:\n      - run: x\n  b:\n    steps:\n      - run: y\n"
  _cl_expect B4a "$d/cl1" 0 "a.yml a 8" "a 2 x 4 matrix counts 8 legs (fail-fast is not an axis)"
  _cl_expect B4a2 "$d/cl1" 0 "total 9" "a job with no matrix counts 1, and the total is the sum"
  _cl_mk "$d/cl2" a.yml "${_cl_pr}  a:\n    strategy:\n      matrix:\n        include:\n          - k: 1\n          - k: 2\n          - k: 3\n    steps:\n      - run: x\n"
  _cl_expect B4b "$d/cl2" 0 "a.yml a 3" "an include: list counts its entries"
  _cl_mk "$d/cl3" a.yml "${_cl_pr}  a:\n    strategy:\n      matrix:\n        os:\n          - one\n          - two\n    steps:\n      - run: x\n"
  _cl_expect B4c "$d/cl3" 0 "a.yml a 2" "a block-list axis counts its items"
  _cl_mk "$d/cl4" a.yml "${_cl_pr}  a:\n    strategy:\n      matrix: \${{ fromJSON(needs.x.outputs.m) }}\n    steps:\n      - run: x\n"
  _cl_expect B4d "$d/cl4" 1 "FAIL: count-legs" "an expression matrix is a FAIL, never 1"
  _cl_mutc=$(_cl_mut matrix 's/sz \*= cnt\[k\]/sz *= 1/') || sf=1
  _b4m_o=''; if [ -n "${_cl_mutc:-}" ]; then _b4m_o=$(sh "$_cl_mutc" --count-legs "$d/cl1" 2>&1) || :; fi
  if [ -n "${_cl_mutc:-}" ] && ! _has "$_b4m_o" "a.yml a 8"; then
    echo "selftest PASS: B4m — the ignore-the-matrix mutant no longer prints 8 for the 2 x 4 fixture"
  else echo "selftest FAIL: B4m — the matrix mutant still prints 8, so the 2 x 4 fixture cannot see it"; sf=1; fi
  # B17: every triggered workflow, no list to forget; refusals; the one allowlisted privileged job.
  _cl_mk "$d/cl5" z-unlisted.yml "${_cl_pr}  q:\n    steps:\n      - run: x\n"
  _cl_mk "$d/cl5" s.yml 'on:\n  schedule:\n    - cron: "0 7 * * 1"\njobs:\n  sched:\n    steps:\n      - run: x\n'
  _cl_expect B17a "$d/cl5" 0 "z-unlisted.yml q 1" "an unlisted workflow with a pull_request trigger is counted"
  if _b17_o=$(sh "$0" --count-legs "$d/cl5" 2>&1); then _b17_rc=0; else _b17_rc=$?; fi
  if _has "$_b17_o" "s.yml"; then echo "selftest FAIL: B17a2 — a schedule-only workflow was counted (rc=$_b17_rc): $_b17_o"; sf=1
  else echo "selftest PASS: B17a2 — a schedule-only workflow is not counted"; fi
  _cl_mk "$d/cl6" a.yml "${_cl_pr}  u:\n    uses: ./.github/workflows/other.yml\n"
  _cl_expect B17b "$d/cl6" 1 "reusable" "a reusable-workflow uses: job is a FAIL (its legs cannot be counted here)"
  _cl_mk "$d/cl7" a.yml 'on:\n  workflow_run:\n    workflows: [CI]\njobs:\n  w:\n    steps:\n      - run: x\n'
  _cl_expect B17c "$d/cl7" 1 "workflow_run" "a workflow_run trigger is a FAIL"
  _cl_mk "$d/cl8" other.yml 'on:\n  pull_request_target:\njobs:\n  p:\n    steps:\n      - run: x\n'
  _cl_expect B17d "$d/cl8" 1 "pull_request_target" "a pull_request_target trigger in any file but the allowlisted one is a FAIL"
  _cl_ok='on:\n  pull_request_target:\n  schedule:\n    - cron: "17 6 * * *"\njobs:\n  tracker-board-gates:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: x\n  tracker-board-drift:\n    if: github.event_name == '"'"'schedule'"'"'\n    steps:\n      - run: y\n'
  _cl_mk "$d/cl9" adopter-tracker-gates.yml "$_cl_ok"
  _cl_expect B17e "$d/cl9" 0 "adopter-tracker-gates.yml tracker-board-gates 1" "the allowlisted file with its one tracker-board-gates privileged job is counted and green"
  _cl_mk "$d/cl10" adopter-tracker-gates.yml 'on:\n  pull_request_target:\njobs:\n  tracker-board-gates:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: x\n  second:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: y\n'
  _cl_expect B17f "$d/cl10" 1 "privileged" "MUTANT a second privileged job in the allowlisted file is a FAIL"
  _cl_mk "$d/cl11" adopter-tracker-gates.yml 'on:\n  pull_request_target:\njobs:\n  renamed-gates:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: x\n'
  _cl_expect B17g "$d/cl11" 1 "privileged" "MUTANT the allowed job renamed is a FAIL (the allowlist is keyed to the file AND the job id)"
  _cl_mk "$d/cl12" adopter-tracker-gates.yml 'on:\n  pull_request_target:\njobs:\n  tracker-board-gates:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: x\n  noif:\n    steps:\n      - run: y\n'
  _cl_expect B17i "$d/cl12" 1 "no job-level if" "MUTANT a second job with NO if: in the allowlisted file (it also runs on pull_request_target) is a FAIL"
  _cl_mk "$d/cl13" adopter-tracker-gates.yml 'on:\n  pull_request_target:\njobs:\n  tracker-board-gates:\n    if: github.event_name == '"'"'pull_request_target'"'"'\n    steps:\n      - run: x\n  other:\n    if: github.actor != '"'"'x'"'"'\n    steps:\n      - run: y\n'
  _cl_expect B17j "$d/cl13" 1 "does not name only schedule or workflow_dispatch" "MUTANT a second job whose if: names no other event is a FAIL"
  _cl_mutd=$(_cl_mut allowlist 's/"adopter-tracker-gates.yml"/"never-this-file.yml"/') || sf=1
  [ -z "${_cl_mutd:-}" ] || _cl_expect B17h "$d/cl9" 1 "pull_request_target" "MUTANT the allowlist dropped: the allowlisted file now FAILs, so the allowlist is load-bearing" "$_cl_mutd"
  # the kit's own tree, when this is one: every triggered workflow parses, and ci.yml's battery matrix is counted
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    _cl_expect B4r "$_agg_kr" 0 "ci.yml guard-battery-shard 8" "the real tree parses: guard-battery-shard is 2 variants x 4 shards = 8 legs"
  else echo "selftest SKIP: B4r — not a kit tree"; fi

  # TW1 (B11): the ci-time-report job can never red a run.
  _tw_job='  ci-time-report:\n    needs:\n      - a\n    if: always()\n    continue-on-error: true\n    timeout-minutes: 5\n    runs-on: ubuntu-24.04\n    steps:\n      - run: sh scripts/ci-time-report.sh || :\n'
  printf '%b' "jobs:\n  a:\n    steps:\n      - run: x\n$_tw_job" > "$d/tw-good.yml"
  if check_ci_time_report "$d/tw-good.yml" >/dev/null 2>&1; then echo "selftest PASS: TW1[good] — a continue-on-error, timed, unrequired, wrapped job passes"
  else echo "selftest FAIL: TW1[good] — the good fixture wrongly failed"; sf=1; fi
  _tw_try() {  # <leg> <why> <yaml-with-escapes> : a mutant that must FAIL, naming <why>
    printf '%b' "$3" > "$d/tw-m.yml"
    _tw_m=$(check_ci_time_report "$d/tw-m.yml" 2>&1 || true)
    case "$_tw_m" in *"$2"*) echo "selftest PASS: $1 — $2" ;; *) echo "selftest FAIL: $1 — not caught ($2); msg='$_tw_m'"; sf=1 ;; esac
  }
  _tw_try TW1a "continue-on-error" "jobs:\n  a:\n    steps:\n      - run: x\n  ci-time-report:\n    needs:\n      - a\n    if: always()\n    timeout-minutes: 5\n    steps:\n      - run: sh scripts/ci-time-report.sh || :\n"
  _tw_try TW1b "timeout-minutes" "jobs:\n  a:\n    steps:\n      - run: x\n  ci-time-report:\n    continue-on-error: true\n    steps:\n      - run: sh scripts/ci-time-report.sh || :\n"
  _tw_try TW1c "outside its own job" "jobs:\n  conformance:\n    needs: [a, ci-time-report]\n    steps:\n      - run: x\n$_tw_job"
  _tw_try TW1d "outside the || : wrapper" "jobs:\n  ci-time-report:\n    continue-on-error: true\n    timeout-minutes: 5\n    steps:\n      - run: |\n          sh scripts/ci-time-report.sh || :\n          exit 1\n"
  _tw_try TW1e "outside the || : wrapper" "jobs:\n  ci-time-report:\n    continue-on-error: true\n    timeout-minutes: 5\n    steps:\n      - run: sh scripts/ci-time-report.sh\n"
  _tw_try TW1f "::error" "jobs:\n  ci-time-report:\n    continue-on-error: true\n    timeout-minutes: 5\n    steps:\n      - run: echo '::error::x' || :\n"
  _tw_try TW1g "does not list job b in its needs" "jobs:\n  a:\n    steps:\n      - run: x\n  b:\n    steps:\n      - run: y\n$_tw_job"
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/conformance/ci-classify-changes.sh" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    _tw_r=$(check_ci_time_report "$_agg_kr/.github/workflows/ci.yml" 2>&1 || true)
    _tw_blk=$(extract_job_block "$_agg_kr/.github/workflows/ci.yml" ci-time-report | sed 's/#.*//')
    if [ -z "$_tw_r" ] \
       && [ "$(_grepx "$_tw_blk" -c 'continue-on-error: true')" = 1 ]; then
      echo "selftest PASS: TW1r — the real ci.yml carries the ci-time-report job (liveness) and it passes TW1"
    else echo "selftest FAIL: TW1r — the real ci.yml has no ci-time-report job, or it fails TW1: [$_tw_r]"; sf=1; fi
    awk 'BEGIN{j=0} /^  ci-time-report:/{j=1} j && /^    continue-on-error: true/{next} /^  [a-z]/&&!/^  ci-time-report:/{j=0} {print}' "$_agg_kr/.github/workflows/ci.yml" > "$d/tw-real.yml"
    _tw_a=$(aggregator_needs_lock "$d/tw-real.yml" "$_agg_kr/conformance/ci-classify-changes.sh" 2>&1 || true)
    case "$_tw_a" in *"continue-on-error"*) echo "selftest PASS: TW1w — the aggregator lock itself reds when the real job loses continue-on-error (the lock is wired)" ;;
      *) echo "selftest FAIL: TW1w — --aggregator-lock stayed green without continue-on-error; msg='$_tw_a'"; sf=1 ;; esac
  else echo "selftest SKIP: TW1r/TW1w — not a kit tree"; fi
  _st_mark TB

  # ── SWAS-409 (CI-SHAPING S4) — the shard joins: C30 (docs pin and partition), C31 (structure, leg results, the no-weakening lock class), C32 (gate-test) ──
  # Every negative is a one-line edit of a generated BASE workflow and must red AND name its cause. The base fixtures are built here, not read from the
  # live ci.yml, so a cell never depends on the file it grades; SJ60/SJ61 grade the live file. The M cells run a sed-edited COPY of this script on the same
  # fixtures through the `--shard-join` run mode and require the cell's expectation to FAIL under the mutation (the mutant is caught).
  mkdir -p "$d/sj"
  _sj_q="'"
  _sj_if="needs.changes.outputs.docs_only != ${_sj_q}true${_sj_q} && needs.changes.outputs.push_graded != ${_sj_q}true${_sj_q}"
  _sj_dif="needs.changes.outputs.push_graded != ${_sj_q}true${_sj_q}"
  _sj_hdr() {  # <leg> <if-clause> -> a leg job header with the aggregator marker on its if: line
    printf '  %s:\n    needs: changes\n    if: %s   # not a required check -> a job-level skip is safe\n    runs-on: ubuntu-24.04\n    steps:\n' "$1" "$2"
  }
  _sj_trio() {
    printf '      - name: Install Node 24 (x)\n        uses: actions/setup-node@x\n        with:\n          node-version: %s24%s\n' "$_sj_q" "$_sj_q"
    printf '      - name: Install the sandbox%ss Linux prerequisites (x)\n        run: sudo apt-get install -y bubblewrap socat\n' "$_sj_q"
    printf '      - name: Allow unprivileged user namespaces (x)\n        run: |\n          key=kernel.x\n          sudo sysctl -w "$key=0" || echo could-not-set\n'
  }
  _sj_join_head() {  # <join> <legs...> -> the join's job header through its env (steps follow)
    _sjh_j=$1; shift
    printf '  %s:\n    needs:\n      - changes\n' "$_sjh_j"
    for _sjh_l in "$@"; do printf '      - %s\n' "$_sjh_l"; done
    printf '    if: ${{ !cancelled() && %s }}\n    runs-on: ubuntu-24.04\n    env:\n      LEG_RESULTS:' "$_sj_if"
    for _sjh_l in "$@"; do printf ' ${{ needs.%s.result }}' "$_sjh_l"; done
    printf '\n    steps:\n      - uses: actions/checkout@x\n        with:\n          persist-credentials: false\n'  # SWAS-1423: the join is moved, so its checkout is token-free
  }
  _sj_base_st() {  # <file> [gatefirst] -> a sound selftests shard workflow: 2 legs with the trio, a join with shard-join, --legs, gate-test last
    {
      printf 'on:\n  pull_request:\njobs:\n  changes:\n    runs-on: ubuntu-24.04\n'
      _sj_hdr conformance-selftests-1 "$_sj_if"; printf '      - uses: actions/checkout@x\n      - name: a self-test\n        run: sh conformance/a.sh --selftest\n'; _sj_trio
      _sj_hdr conformance-selftests-2 "$_sj_if"; printf '      - uses: actions/checkout@x\n'; _sj_trio; printf '      - name: b self-test\n        run: sh conformance/b.sh --selftest\n'
      _sj_join_head conformance-selftests conformance-selftests-1 conformance-selftests-2
      if [ "${2:-}" = gatefirst ]; then printf '      - name: Battery complete (gate-test)\n        id: gate-test\n        run: echo done\n'; fi
      printf '      - name: Legs\n        run: sh conformance/ci-gates.sh --shard-join conformance-selftests "$LEG_RESULTS"\n'
      printf '      - name: Partition\n        run: sh conformance/ci-selftest-coverage.sh --legs conformance-selftests\n'
      if [ "${2:-}" != gatefirst ]; then printf '      - name: Battery complete (gate-test)\n        id: gate-test\n        run: echo done\n'; fi
    } > "$1"
  }
  _sj_base_dc() {  # <file> -> a sound docs shard workflow: a core job (for the foreign test), 2 legs with 2 members each, and the join (pin 4)
    {
      printf 'on:\n  pull_request:\njobs:\n  changes:\n    runs-on: ubuntu-24.04\n  conformance-core:\n    needs: changes\n    steps:\n      - uses: actions/checkout@x\n      - name: core-only\n        run: sh conformance/core.sh\n'
      _sj_hdr conformance-docs-1 "$_sj_dif"; printf '      - uses: actions/checkout@x\n        with:\n          fetch-depth: 0\n      - name: jq available (x)\n        run: jq --version\n      - name: m1\n        run: sh conformance/m1.sh\n      - name: m2\n        run: sh conformance/m2.sh\n'
      _sj_hdr conformance-docs-2 "$_sj_dif"; printf '      - uses: actions/checkout@x\n        with:\n          fetch-depth: 0\n      - name: jq available (x)\n        run: jq --version\n      - name: m3\n        run: sh conformance/m3.sh\n      - name: m4\n        run: sh conformance/m4.sh\n'
      _sj_join_head conformance-docs conformance-docs-1 conformance-docs-2
      printf '      - name: Legs\n        run: sh conformance/ci-gates.sh --shard-join conformance-docs "$LEG_RESULTS"\n'
    } > "$1"
  }
  _sj_cell() {  # <id> <desc> <want-rc> <needle|-> <wf> <join> [<pin>] -> check_shard_join_shape on the fixture, graded on rc and one needle
    if _sjc_o=$(check_shard_join_shape "$5" "$6" "${7:-}" 2>&1); then _sjc_rc=0; else _sjc_rc=$?; fi
    _sjc_ok=1
    [ "$_sjc_rc" = "$3" ] || _sjc_ok=0
    if [ "$4" != "-" ]; then case "$_sjc_o" in *"$4"*) : ;; *) _sjc_ok=0 ;; esac; fi
    if [ "$_sjc_ok" = 1 ]; then echo "selftest PASS: $1 — $2"
    else echo "selftest FAIL: $1 — $2 (rc=$_sjc_rc want $3; needle '$4'; out='$_sjc_o')"; sf=1; fi
  }
  _sj_run() {  # <script> <join> <results> <wf> [<pin>] -> _sjr_rc, _sjr_o of the `--shard-join` run mode
    if _sjr_o=$(sh "$1" --shard-join "$2" "$3" "$4" ${5:+"$5"} 2>&1); then _sjr_rc=0; else _sjr_rc=$?; fi
  }
  _sj_runcell() {  # <id> <desc> <want-rc> <needle|-> <join> <results> <wf> [<script>]
    _sj_run "${8:-$0}" "$5" "$6" "$7"
    _sjr_ok=1
    [ "$_sjr_rc" = "$3" ] || _sjr_ok=0
    if [ "$4" != "-" ]; then case "$_sjr_o" in *"$4"*) : ;; *) _sjr_ok=0 ;; esac; fi
    if [ "$_sjr_ok" = 1 ]; then echo "selftest PASS: $1 — $2"
    else echo "selftest FAIL: $1 — $2 (rc=$_sjr_rc want $3; needle '$4'; out='$_sjr_o')"; sf=1; fi
  }
  _sj_base_st "$d/sj/st.yml"; _sj_base_dc "$d/sj/dc.yml"
  _sj_cell SJ1a "a sound selftests shard workflow (2 legs, trio byte-copied, join with shard-join, --legs, gate-test last) -> OK" 0 - "$d/sj/st.yml" conformance-selftests
  _sj_cell SJ1b "a sound docs shard workflow (2 legs of 2 members, the pin 4 matches) -> OK" 0 - "$d/sj/dc.yml" conformance-docs 4
  grep -v -x '          persist-credentials: false' "$d/sj/st.yml" > "$d/sj/st-pc.yml"  # SWAS-1423: the join's checkout keeps the default (persisted) credential
  _sj_cell SJ1c "the join's checkout without persist-credentials: false -> RED (the join is moved; R2)" 1 "persist-credentials: false and nothing else" "$d/sj/st-pc.yml" conformance-selftests
  # C31 — the leg results, through the run mode
  _sj_runcell SJ2 "all legs success -> OK, and the in-run negative ran" 0 "in-run negative" conformance-selftests "success success" "$d/sj/st.yml"
  _sj_runcell SJ3 "a skipped leg -> RED, naming the leg and the result" 1 "leg conformance-selftests-2 reported 'skipped'" conformance-selftests "success skipped" "$d/sj/st.yml"
  _sj_runcell SJ4 "a failed leg -> RED, naming the leg and the result" 1 "leg conformance-selftests-1 reported 'failure'" conformance-selftests "failure success" "$d/sj/st.yml"
  _sj_runcell SJ5 "a cancelled leg -> RED, naming the leg and the result" 1 "leg conformance-selftests-2 reported 'cancelled'" conformance-selftests "success cancelled" "$d/sj/st.yml"
  _sj_runcell SJ6 "one result for two legs -> RED on the count" 1 "1 results for 2 legs" conformance-selftests "success" "$d/sj/st.yml"
  _sj_runcell SJ6b "three results for two legs -> RED on the count" 1 "3 results for 2 legs" conformance-selftests "success success success" "$d/sj/st.yml"
  _sj_runcell SJ7 "empty results -> RED (an empty LEG_RESULTS adjudicated nothing)" 1 "no leg results" conformance-selftests "" "$d/sj/st.yml"
  # C31 — the structure
  _sj_mutate() {  # <name> <awk-or-sed...> : writes $d/sj/<name>.yml from the base; the first arg after the name selects the tool
    _sjm_n=$1; _sjm_t=$2; shift 2
    if [ "$_sjm_t" = awk ]; then awk "$@" "$d/sj/st.yml" > "$d/sj/$_sjm_n.yml"; else sed "$@" "$d/sj/st.yml" > "$d/sj/$_sjm_n.yml"; fi
    if cmp -s "$d/sj/st.yml" "$d/sj/$_sjm_n.yml"; then echo "selftest FAIL: SJ-mutate $_sjm_n — the mutation did not apply (nothing to mutate)"; sf=1; fi
  }
  _sj_mutate stif awk '{ print } /^      - name: a self-test$/ { print "        if: always()" }'
  _sj_cell SJ10 "a step-level if: in a leg -> RED" 1 "step-level if:" "$d/sj/stif.yml" conformance-selftests
  _sj_mutate stcoe awk '{ print } /^      - name: a self-test$/ { print "        continue-on-error: true" }'
  _sj_cell SJ11 "a step-level continue-on-error in a leg -> RED" 1 "step-level continue-on-error" "$d/sj/stcoe.yml" conformance-selftests
  _sj_mutate jobcoe awk '{ print } /^  conformance-selftests-1:$/ { print "    continue-on-error: true" }'
  _sj_cell SJ12 "a job-level continue-on-error on a leg -> RED (the job would report success)" 1 "job-level continue-on-error" "$d/sj/jobcoe.yml" conformance-selftests
  _sj_mutate shbad awk '{ print } /^      - name: a self-test$/ { print "        shell: bash {0}" }'
  _sj_cell SJ13 "a step shell: bash {0} -> RED (it drops -e)" 1 "custom shell on a step" "$d/sj/shbad.yml" conformance-selftests
  _sj_mutate shbash awk '{ print } /^      - name: a self-test$/ { print "        shell: bash" }'
  _sj_cell SJ13b "a step shell: bash (exact) -> RED (option A: shell is not on the allow-list of step keys at all)" 1 "line shape not in the allow-list" "$d/sj/shbash.yml" conformance-selftests
  _sj_mutate shsh awk '{ print } /^      - name: a self-test$/ { print "        shell: sh" }'
  _sj_cell SJ13c "a step shell: sh (exact) -> RED (option A: shell is not on the allow-list of step keys at all)" 1 "line shape not in the allow-list" "$d/sj/shsh.yml" conformance-selftests
  _sj_mutate defjob awk '{ print } /^  conformance-selftests-1:$/ { print "    defaults:"; print "      run:"; print "        shell: bash {0}" }'
  _sj_cell SJ14 "a job-level defaults: run: shell: bash {0} on a leg -> RED" 1 "custom shell in its job-level defaults" "$d/sj/defjob.yml" conformance-selftests
  _sj_mutate defwf awk 'NR == 1 { print "defaults:"; print "  run:"; print "    shell: bash {0}" } { print }'
  _sj_cell SJ15 "a workflow-level defaults: run: shell: bash {0} -> RED" 1 "workflow-level defaults set a custom shell" "$d/sj/defwf.yml" conformance-selftests
  _sj_mutate ghenv sed 's|^        run: sh conformance/a.sh --selftest$|        run: echo a=1 >> "$GITHUB_ENV"|'
  _sj_cell SJ16a "a GITHUB_ENV write in a leg -> RED" 1 "GITHUB_ENV, BASH_ENV or GITHUB_PATH" "$d/sj/ghenv.yml" conformance-selftests
  _sj_mutate bashenv sed 's|^        run: sh conformance/a.sh --selftest$|        run: export BASH_ENV=/x|'
  _sj_cell SJ16b "a BASH_ENV export in a leg -> RED" 1 "GITHUB_ENV, BASH_ENV or GITHUB_PATH" "$d/sj/bashenv.yml" conformance-selftests
  _sj_mutate ghpath sed 's|^        run: sh conformance/a.sh --selftest$|        run: echo /x >> "$GITHUB_PATH"|'
  _sj_cell SJ16c "a GITHUB_PATH write in a leg -> RED" 1 "GITHUB_ENV, BASH_ENV or GITHUB_PATH" "$d/sj/ghpath.yml" conformance-selftests
  _sj_mutate envjob awk '{ print } /^  conformance-selftests-1:$/ { print "    env:"; print "      BASH_ENV: /x" }'
  _sj_cell SJ18a "a job-level env: BASH_ENV: on a leg -> RED" 1 "BASH_ENV" "$d/sj/envjob.yml" conformance-selftests
  _sj_mutate envstep awk '{ print } /^      - name: a self-test$/ { print "        env:"; print "          ENV: /x" }'
  _sj_cell SJ18b "a step-level env: ENV: on a leg -> RED (bash sources it before every step)" 1 "ENV key" "$d/sj/envstep.yml" conformance-selftests
  _sj_mutate envwf awk 'NR == 1 { print "env:"; print "  BASH_ENV: /x" } { print }'
  _sj_cell SJ18c "a workflow-level env: BASH_ENV: -> RED" 1 "workflow-level env names BASH_ENV" "$d/sj/envwf.yml" conformance-selftests
  _sj_mutate matrix awk '{ print } /^  conformance-selftests-1:$/ { print "    strategy:"; print "      matrix:"; print "        s: [1, 2]" }'
  _sj_cell SJ27 "a matrix on a leg -> RED (legs are static jobs)" 1 "is a matrix" "$d/sj/matrix.yml" conformance-selftests
  _sj_mutate nomark awk '!d && sub(/   # not a required check -> a job-level skip is safe$/, "") { d = 1 } { print }'
  _sj_cell SJ29 "a leg if: without the aggregator marker -> RED" 1 "lacks the marker" "$d/sj/nomark.yml" conformance-selftests
  _sj_mutate trio1 awk '/^  conformance-selftests-2:$/ { l2 = 1 } l2 && /bubblewrap socat$/ { sub(/socat$/, "socats") } { print }'
  _sj_cell SJ19 "leg 2's trio differing from leg 1's by one byte -> RED" 1 "differs from leg conformance-selftests-1" "$d/sj/trio1.yml" conformance-selftests
  _sj_mutate trio0 awk '/^  conformance-selftests-2:$/ { l2 = 1 } l2 && /^      - name: Allow unprivileged user namespaces/ { skip = 1; next } skip && /^      - / { skip = 0 } skip && /^  [a-z]/ { skip = 0 } l2 && skip { next } { print }'
  _sj_cell SJ20 "leg 2 missing a trio step -> RED" 1 "lacks the install trio step 'Allow unprivileged user namespaces" "$d/sj/trio0.yml" conformance-selftests
  _sj_mutate lrstep awk '/^    env:$/ { skipenv = 1; next } skipenv && /^      LEG_RESULTS:/ { next } { skipenv = 0 } { print } /^      - name: Legs$/ { print "        env:"; print "          LEG_RESULTS: ${{ needs.conformance-selftests-1.result }} ${{ needs.conformance-selftests-2.result }}" }'
  _sj_cell SJ21 "LEG_RESULTS at step level instead of job level -> RED" 1 "job-level env" "$d/sj/lrstep.yml" conformance-selftests
  _sj_mutate needsmiss sed '/^      - conformance-selftests-2$/d'
  _sj_cell SJ22 "a leg missing from the join's needs -> RED" 1 "needs: lacks conformance-selftests-2" "$d/sj/needsmiss.yml" conformance-selftests
  _sj_mutate needsextra awk '{ print } /^      - conformance-selftests-2$/ { print "      - cf-other" }'
  _sj_cell SJ23 "a non-leg job in the join's needs besides changes -> RED" 1 "neither changes nor a leg" "$d/sj/needsextra.yml" conformance-selftests
  _sj_mutate needsflow awk '/^    needs:$/ && !done { print "    needs: [changes, conformance-selftests-1, conformance-selftests-2]"; skip = 1; done = 1; next } skip && /^      - / { next } { skip = 0; print }'
  _sj_cell SJ23b "the join's needs as a flow list instead of a block list -> RED" 1 "needs: must be a block list" "$d/sj/needsflow.yml" conformance-selftests
  _sj_mutate names3 sed 's/conformance-selftests-2/conformance-selftests-3/g'
  _sj_cell SJ24 "leg names not 1..n (-1 and -3) -> RED" 1 "must be named conformance-selftests-1..2" "$d/sj/names3.yml" conformance-selftests
  _sj_mutate one awk '/^  conformance-selftests-2:$/ { skip = 1; next } skip && /^  [a-z]/ { skip = 0 } skip { next } /^      - conformance-selftests-2$/ { next } { sub(/ \$\{\{ needs.conformance-selftests-2.result \}\}/, ""); print }'
  _sj_cell SJ25 "a single leg (n = 1) -> RED" 1 "at least 2 are needed" "$d/sj/one.yml" conformance-selftests
  _sj_mutate nostep sed '/^        run: sh conformance\/ci-gates.sh --shard-join conformance-selftests "\$LEG_RESULTS"$/d'
  _sj_cell SJ26 "the shard-join step missing from the join (so no in-run negative runs) -> RED" 1 "that call carries the in-run negative" "$d/sj/nostep.yml" conformance-selftests
  _sj_mutate nocancel sed 's/\${{ !cancelled() && /${{ /'
  _sj_cell SJ28 "a join if: without !cancelled() -> RED" 1 "must carry !cancelled()" "$d/sj/nocancel.yml" conformance-selftests
  # C32 — gate-test attests the legs through the join
  _sj_mutate gtlast awk '{ print } END { print "      - name: tail"; print "        run: echo tail" }'
  _sj_cell SJ30 "a step after gate-test in the join -> RED" 1 "gate-test must be the last step of the join" "$d/sj/gtlast.yml" conformance-selftests
  _sj_mutate gtleg awk '{ print } /^      - name: a self-test$/ { print "        id: gate-test" }'
  _sj_cell SJ31 "id: gate-test inside a leg -> RED" 1 "carries id: gate-test" "$d/sj/gtleg.yml" conformance-selftests
  _sj_base_st "$d/sj/gtfirst.yml" gatefirst
  _sj_cell SJ32 "gate-test before the shard-join step -> RED" 1 "gate-test must be the last step of the join" "$d/sj/gtfirst.yml" conformance-selftests
  # C30 — the docs pin and partition (fixture pin 4)
  _sj_cell SJ40 "the pin one above the member count (a step removed) -> RED" 1 "the pin is 5" "$d/sj/dc.yml" conformance-docs 5
  _sj_cell SJ41 "the pin one below the member count (a step added) -> RED" 1 "the pin is 3" "$d/sj/dc.yml" conformance-docs 3
  awk '{ print } /^      - name: m3$/ { f = 1 } f && /^        run: sh conformance\/m3.sh$/ { print "      - name: m1"; print "        run: sh conformance/m1.sh"; f = 0 }' "$d/sj/dc.yml" > "$d/sj/dcdup.yml"
  _sj_cell SJ42 "a member in both docs legs -> RED (duplicate)" 1 "duplicate member step" "$d/sj/dcdup.yml" conformance-docs 5
  sed 's|^      - name: m4$|      - name: core-only|; s|^        run: sh conformance/m4.sh$|        run: sh conformance/core.sh|' "$d/sj/dc.yml" > "$d/sj/dcforeign.yml"
  _sj_cell SJ43 "a docs member byte-equal to a conformance-core step -> RED (foreign)" 1 "foreign member" "$d/sj/dcforeign.yml" conformance-docs 4
  awk '/^  conformance-docs-2:$/ { l2 = 1 } l2 && /^      - name: m[34]$/ { skip = 1; next } skip && /^        run:/ { skip = 0; next } { print }' "$d/sj/dc.yml" > "$d/sj/dcempty.yml"
  _sj_cell SJ44 "a docs leg holding only the prologue -> RED (empty leg)" 1 "empty leg" "$d/sj/dcempty.yml" conformance-docs 2
  # SWAS-1421 RC-S1..S6 (the records-checks shape lock) and C30-R1..R3 (erratum E2: the C30 exemption for records-checks, valid only while the shape lock holds).
  # _rc_job prints the sound job: needs changes, if: records_only == 'true', the RunsOn runs-on, the checkout (full history, no persisted credential) and the two byte-twin steps.
  _rc_job() {
    printf '  records-checks:\n    needs: changes\n%s\n%s\n    steps:\n' "$_rc_if" "$_rc_runs_on"
    printf '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1\n        with:\n          fetch-depth: 0\n          persist-credentials: false\n'
    printf '      - name: whitespace-clean live check (K12 — tracked source ships zero git-whitespace errors)\n        run: sh conformance/whitespace-clean.sh\n'
    printf '      - name: Owner-step marker sweep (stale OWNER STEP OPEN / not-yet-bound-live markers red)\n        run: sh conformance/owner-step-markers.sh\n'
  }
  _rc_cell() {  # <id> <desc> <want-rc> <needle|-> <file> -> _recordschecks_jobs_shape on the fixture, graded on rc and one needle
    if _rcc_o=$(_recordschecks_jobs_shape "$5" 2>&1); then _rcc_rc=0; else _rcc_rc=$?; fi
    _rcc_ok=1
    [ "$_rcc_rc" = "$3" ] || _rcc_ok=0
    if [ "$4" != "-" ]; then case "$_rcc_o" in *"$4"*) : ;; *) _rcc_ok=0 ;; esac; fi
    if [ "$_rcc_ok" = 1 ]; then echo "selftest PASS: $1 — $2"
    else echo "selftest FAIL: $1 — $2 (rc=$_rcc_rc want $3; needle '$4'; out='$_rcc_o')"; sf=1; fi
  }
  mkdir -p "$d/rc"
  { printf 'jobs:\n  changes:\n    runs-on: ubuntu-24.04\n'; _rc_job; } > "$d/rc/ok.yml"
  _rc_cell RC-S1 "the sound records-checks job (needs changes, the records_only == 'true' if:, the RunsOn runs-on, the checkout, the two byte-twin steps) -> OK" 0 - "$d/rc/ok.yml"
  { cat "$d/rc/ok.yml"; printf '      - name: extra\n        run: true\n'; } > "$d/rc/s2.yml"
  _rc_cell RC-S2 "a third step in records-checks -> RED" 1 "steps are not exactly the checkout" "$d/rc/s2.yml"
  grep -v -e 'Owner-step marker sweep' -e 'owner-step-markers.sh' "$d/rc/ok.yml" > "$d/rc/s3.yml"
  _rc_cell RC-S3 "the owner-step-markers step removed from records-checks -> RED" 1 "steps are not exactly the checkout" "$d/rc/s3.yml"
  sed "s/records_only == ${_sj_q}true${_sj_q}/records_only != ${_sj_q}true${_sj_q}/" "$d/rc/ok.yml" > "$d/rc/s4.yml"
  _rc_cell RC-S4 "the job-level if: changed to records_only != 'true' -> RED" 1 "job-level if: is not exactly" "$d/rc/s4.yml"
  sed 's/persist-credentials: false/persist-credentials: true/' "$d/rc/ok.yml" > "$d/rc/s5.yml"
  _rc_cell RC-S5 "the checkout without persist-credentials: false -> RED" 1 "fetch-depth: 0 and persist-credentials: false" "$d/rc/s5.yml"
  awk '{ print } /^    needs: changes$/ { print "    env:"; print "      GH_TOKEN: x" }' "$d/rc/ok.yml" > "$d/rc/s6.yml"
  _rc_cell RC-S6 "an env: with a token on records-checks -> RED" 1 "job-level keys are not exactly" "$d/rc/s6.yml"
  # C30-R1..R3: the fixture holds the two real members in the legs (pin 2) and the same two steps, byte for byte, in records-checks.
  {
    printf 'on:\n  pull_request:\njobs:\n  changes:\n    runs-on: ubuntu-24.04\n'
    _sj_hdr conformance-docs-1 "$_sj_dif"; printf '      - uses: actions/checkout@x\n        with:\n          fetch-depth: 0\n      - name: jq available (x)\n        run: jq --version\n      - name: whitespace-clean live check (K12 — tracked source ships zero git-whitespace errors)\n        run: sh conformance/whitespace-clean.sh\n'
    _sj_hdr conformance-docs-2 "$_sj_dif"; printf '      - uses: actions/checkout@x\n        with:\n          fetch-depth: 0\n      - name: jq available (x)\n        run: jq --version\n      - name: Owner-step marker sweep (stale OWNER STEP OPEN / not-yet-bound-live markers red)\n        run: sh conformance/owner-step-markers.sh\n'
    _sj_join_head conformance-docs conformance-docs-1 conformance-docs-2
    printf '      - name: Legs\n        run: sh conformance/ci-gates.sh --shard-join conformance-docs "$LEG_RESULTS"\n'
    _rc_job
  } > "$d/rc/c30-ok.yml"
  _sj_cell C30-R1 "records-checks holding byte-twins of two docs members, with its shape lock green -> OK (the exemption holds on the sound shape)" 0 - "$d/rc/c30-ok.yml" conformance-docs 2
  { cat "$d/rc/c30-ok.yml"; printf '  other-job:\n    needs: changes\n    steps:\n      - name: whitespace-clean live check (K12 — tracked source ships zero git-whitespace errors)\n        run: sh conformance/whitespace-clean.sh\n'; } > "$d/rc/c30-r2.yml"
  _sj_cell C30-R2 "the same twin step in any other job -> RED (foreign member; the exemption is for records-checks alone)" 1 "step of job other-job" "$d/rc/c30-r2.yml" conformance-docs 2
  { cat "$d/rc/c30-ok.yml"; printf '      - name: extra\n        run: true\n'; } > "$d/rc/c30-r3.yml"
  _sj_cell C30-R3 "a third step in records-checks -> its shape lock reds, the exemption lapses, and C30 reds (foreign member)" 1 "step of job records-checks" "$d/rc/c30-r3.yml" conformance-docs 2
  # R-I1: the JOIN is locked like a leg (exact step list; the same masking keys), S-M1/S-M2: quoted keys are normalised, merge keys and aliases banned,
  # S-L1: a leg's run text may not switch errexit off or end in a bare exit 0, S-L2: a comment cannot satisfy the !cancelled() check
  _sj_jstep="        run: sh conformance/ci-gates.sh --shard-join conformance-selftests \"\$LEG_RESULTS\""
  _sj_mutate jcoe awk -v s="$_sj_jstep" '{ print } $0 == s { print "        continue-on-error: true" }'
  _sj_cell SJ50 "a step-level continue-on-error on the join's shard-join step -> RED" 1 "join conformance-selftests carries a step-level continue-on-error" "$d/sj/jcoe.yml" conformance-selftests
  _sj_mutate jjcoe awk '{ print } /^  conformance-selftests:$/ { print "    continue-on-error: true" }'
  _sj_cell SJ51 "a job-level continue-on-error on the join -> RED" 1 "join conformance-selftests carries a job-level continue-on-error" "$d/sj/jjcoe.yml" conformance-selftests
  _sj_mutate jextra awk -v s="$_sj_jstep" '{ print } $0 == s { print "      - name: extra"; print "        run: echo hi" }'
  _sj_cell SJ52 "an extra step between the join's shard-join and --legs steps -> RED (the exact step list)" 1 "step list" "$d/sj/jextra.yml" conformance-selftests
  _sj_mutate jghenv sed 's|^        run: sh conformance/ci-gates.sh --shard-join conformance-selftests "\$LEG_RESULTS"$|        run: echo "LEG_RESULTS=success success" >> "$GITHUB_ENV"|'
  _sj_cell SJ53 "a join step writing LEG_RESULTS to GITHUB_ENV -> RED" 1 "join conformance-selftests names GITHUB_ENV" "$d/sj/jghenv.yml" conformance-selftests
  _sj_mutate qif awk '{ print } /^      - name: a self-test$/ { print "        \"if\": false" }'
  _sj_cell SJ54 "a double-quoted \"if\" on a leg step -> RED (quotes do not escape the lock)" 1 "step-level if:" "$d/sj/qif.yml" conformance-selftests
  _sj_mutate qsif awk -v q="'" '{ print } /^      - name: a self-test$/ { print "        " q "if" q ": false" }'
  _sj_cell SJ55 "a single-quoted 'if' on a leg step -> RED" 1 "step-level if:" "$d/sj/qsif.yml" conformance-selftests
  _sj_mutate qjcoe awk '{ print } /^  conformance-selftests-1:$/ { print "    \"continue-on-error\": true" }'
  _sj_cell SJ56 "a double-quoted job-level \"continue-on-error\" on a leg -> RED" 1 "leg conformance-selftests-1 carries a job-level continue-on-error" "$d/sj/qjcoe.yml" conformance-selftests
  _sj_mutate qlr awk '{ print } /^      - name: Legs$/ { print "        env:"; print "          \"LEG_RESULTS\": success success" }'
  _sj_cell SJ57 "a quoted \"LEG_RESULTS\" step-level env in the join -> RED (counted as a second declaration)" 1 "declared exactly once" "$d/sj/qlr.yml" conformance-selftests
  _sj_mutate mrg awk '{ print } /^      - name: a self-test$/ { print "        <<: *x" }'
  _sj_cell SJ58 "a YAML merge key (<<: *x) on a leg step -> RED" 1 "merge key or alias" "$d/sj/mrg.yml" conformance-selftests
  _sj_mutate alias awk '{ print } /^      - name: a self-test$/ { print "        foo: *x" }'
  _sj_cell SJ59 "a YAML alias value on a leg step -> RED" 1 "merge key or alias" "$d/sj/alias.yml" conformance-selftests
  _sj_mutate jmrg awk '{ print } /^  conformance-selftests:$/ { print "    <<: *x" }'
  _sj_cell SJ59b "a YAML merge key on the join -> RED" 1 "join conformance-selftests uses a YAML merge key or alias" "$d/sj/jmrg.yml" conformance-selftests
  _sj_mutate setpe awk '$0 == "        run: sh conformance/a.sh --selftest" { print "        run: |"; print "          set +e"; print "          sh conformance/a.sh --selftest"; next } { print }'
  _sj_cell SJ62 "a multi-line leg run block with set +e -> RED" 1 "set +e" "$d/sj/setpe.yml" conformance-selftests
  _sj_mutate exit0 awk '$0 == "        run: sh conformance/a.sh --selftest" { print "        run: |"; print "          sh conformance/a.sh --selftest"; print "          exit 0"; next } { print }'
  _sj_cell SJ63 "a multi-line leg run block ending in a bare exit 0 -> RED" 1 "bare exit 0" "$d/sj/exit0.yml" conformance-selftests
  _sj_mutate jenv awk -v s="$_sj_jstep" '$0 == s { print "        env:"; print "          X: 1" } { print }'
  _sj_cell SJ65 "a step-level env: on a join step -> RED" 1 "join conformance-selftests carries a step-level env:" "$d/sj/jenv.yml" conformance-selftests
  _sj_mutate cmtcancel awk '/!cancelled\(\)/ { sub(/!cancelled\(\) && /, ""); print $0 "   # !cancelled()"; next } { print }'
  _sj_cell SJ64 "!cancelled() only inside the join if:'s trailing comment -> RED" 1 "must carry !cancelled()" "$d/sj/cmtcancel.yml" conformance-selftests
  # Option A (owner ruling): an ALLOW-LIST of line shapes replaces pattern-chasing, so a key hidden by an escape (N1), a flow node (N2), an explicit key (N3),
  # a tag or anchor, or a trap/shopt in a run block fails because its SHAPE is not allowed, not because a known spelling matched.
  _sj_mutate qesc awk -v bs='\\' '{ print } /^      - name: a self-test$/ { print "        \"" bs "x69f\": false" }'
  _sj_cell SJ70 "N1a: a double-quoted key with a hex escape for the i of if, on a leg step -> RED, by line shape" 1 "leg conformance-selftests-1 line" "$d/sj/qesc.yml" conformance-selftests
  _sj_mutate qescj awk -v bs='\\' '{ print } /^  conformance-selftests-1:$/ { print "    \"continue-on-erro" bs "x72\": true" }'
  _sj_cell SJ71a "N1b: a hex-escaped job-level continue-on-error key on a leg -> RED, by line shape" 1 "leg conformance-selftests-1 line" "$d/sj/qescj.yml" conformance-selftests
  _sj_mutate qescjj awk -v bs='\\' '{ print } /^  conformance-selftests:$/ { print "    \"continue-on-erro" bs "x72\": true" }'
  _sj_cell SJ71b "N1b: a hex-escaped job-level continue-on-error key on the join -> RED, by line shape" 1 "join conformance-selftests line" "$d/sj/qescjj.yml" conformance-selftests
  _sj_mutate flow awk '/^      - name: a self-test$/ && !done { print "      - { if: false, name: x,"; print "        run: sh conformance/a.sh --selftest"; print "      }"; done = 1 } { print }'
  _sj_cell SJ72 "N2: a multi-line flow-mapping step -> RED, by line shape" 1 "line shape not in the allow-list" "$d/sj/flow.yml" conformance-selftests
  _sj_mutate xkey awk '{ print } /^      - name: a self-test$/ { print "        ? if"; print "        : false" }'
  _sj_cell SJ73a "N3a: an explicit key (? if / : false) on a leg step -> RED, by line shape" 1 "line shape not in the allow-list" "$d/sj/xkey.yml" conformance-selftests
  _sj_mutate xkeyj awk '{ print } /^  conformance-selftests-1:$/ { print "    ? continue-on-error"; print "    : true" }'
  _sj_cell SJ73b "N3b: an explicit job-level key (? continue-on-error / : true) on a leg -> RED, by line shape" 1 "line shape not in the allow-list" "$d/sj/xkeyj.yml" conformance-selftests
  _sj_mutate tagv awk '{ print } /^      - name: a self-test$/ { print "        id: !!str x" }'
  _sj_cell SJ74 "a tagged value line on a leg step -> RED, by line shape" 1 "line shape not in the allow-list" "$d/sj/tagv.yml" conformance-selftests
  _sj_mutate trapx awk '$0 == "        run: sh conformance/a.sh --selftest" { print "        run: |"; print "          trap \047exit 0\047 EXIT"; print "          sh conformance/a.sh --selftest"; next } { print }'
  _sj_cell SJ75 "a trap in a leg run block -> RED" 1 "may not start a command with trap" "$d/sj/trapx.yml" conformance-selftests
  _sj_mutate shoptx awk '$0 == "        run: sh conformance/a.sh --selftest" { print "        run: |"; print "          shopt -u -o errexit"; print "          sh conformance/a.sh --selftest"; next } { print }'
  _sj_cell SJ76 "a shopt in a leg run block -> RED" 1 "may not start a command with trap" "$d/sj/shoptx.yml" conformance-selftests
  _sj_mutate allowok awk '$0 == "        run: sh conformance/a.sh --selftest" { print "        # a comment"; print ""; print "        id: aself   # a trailing comment"; print "        env:"; print "          GH_TOKEN: ${{ github.token }}"; print "        run: |"; print "          set -e"; print "          if: not-a-key"; print "          sh conformance/a.sh --selftest"; print "          exit 1"; next } { print }'
  _sj_cell SJ77 "every allowed shape together (comment, blank, id, env GH_TOKEN, run block with set -e, key-looking content, exit 1) -> OK" 0 - "$d/sj/allowok.yml" conformance-selftests
  # the live ci.yml, when this is a kit tree
  _sj_kr="$(dirname "$0")/.."
  if [ -f "$_sj_kr/.github/workflows/ci.yml" ] && [ -f "$_sj_kr/docs/ROADMAP-KIT.md" ]; then
    _sj_cell SJ60 "the live ci.yml's conformance-selftests shard is sound (legs, join, trio, gate-test)" 0 - "$_sj_kr/.github/workflows/ci.yml" conformance-selftests
    _sj_cell SJ61 "the live ci.yml's conformance-docs shard is sound (legs, join, the pin $_SJ_DOCS_PIN, no foreign member)" 0 - "$_sj_kr/.github/workflows/ci.yml" conformance-docs
  else echo "selftest SKIP: SJ60/SJ61 — not a kit tree"; fi
  # M1-M8: sed-edited copies of THIS script, run through the run mode on the fixtures above; the cell's own expectation must FAIL under the mutation.
  _sj_mutcell() {  # <id> <desc> <sed-expr> <cell: join|results|wf|want-rc|needle> [nofront]
    # SWAS-554: the structural refusal (check_yaml_forms, called in shard_join_run) reds quoted keys, flow forms and explicit keys BEFORE the allow-list reads them, so the cells that test
    # _sj_allow and _sj_nk on such a fixture run on a copy of this script without that one call line (nofront): the lock under test is then the first to see the fixture. The refusal's own
    # call site is graded by the YFj cells below, which delete only that line.
    _sjm_src=$0
    if [ "${5:-}" = nofront ]; then
      _sjm_src="$d/sj/$1.base.sh"; sed '/^  check_yaml_forms "\$_sr_wf" kit || return 1/d' "$0" > "$_sjm_src"
      if cmp -s "$0" "$_sjm_src"; then echo "selftest FAIL: $1 — unbound: the structural-refusal call line in shard_join_run was not found"; sf=1; return 0; fi
    fi
    sed "$3" "$_sjm_src" > "$d/sj/$1.sh"
    if cmp -s "$_sjm_src" "$d/sj/$1.sh"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; return 0; fi
    _sjm_join=${4%%|*}; _sjm_r=${4#*|}; _sjm_res=${_sjm_r%%|*}; _sjm_r=${_sjm_r#*|}; _sjm_wf=${_sjm_r%%|*}; _sjm_r=${_sjm_r#*|}; _sjm_want=${_sjm_r%%|*}; _sjm_nd=${_sjm_r#*|}
    _sjm_pin=""
    case "$_sjm_join" in *@*) _sjm_pin=${_sjm_join#*@}; _sjm_join=${_sjm_join%@*} ;; esac   # a docs join may carry its pin as join@N
    # the positive control: the UNMUTATED script must satisfy the cell's expectation, or "the mutant fails it" proves nothing (rc 127 would also fail it)
    _sj_run "$_sjm_src" "$_sjm_join" "$_sjm_res" "$_sjm_wf" "$_sjm_pin"
    _sjm_ok=1
    [ "$_sjr_rc" = "$_sjm_want" ] || _sjm_ok=0
    case "$_sjr_o" in *"$_sjm_nd"*) : ;; *) _sjm_ok=0 ;; esac
    if [ "$_sjm_ok" != 1 ]; then echo "selftest FAIL: $1 — the unmutated script does not satisfy the cell (rc=$_sjr_rc want $_sjm_want; needle '$_sjm_nd'): $_sjr_o"; sf=1; return 0; fi
    _sj_run "$d/sj/$1.sh" "$_sjm_join" "$_sjm_res" "$_sjm_wf" "$_sjm_pin"
    _sjm_ok=1
    [ "$_sjr_rc" = "$_sjm_want" ] || _sjm_ok=0
    case "$_sjr_o" in *"$_sjm_nd"*) : ;; *) _sjm_ok=0 ;; esac
    if [ "$_sjm_ok" = 1 ]; then echo "selftest FAIL: $1 — $2 was NOT caught (the run still gave rc $_sjr_rc naming '$_sjm_nd')"; sf=1
    else echo "selftest PASS: $1 — $2 -> the cell's expectation fails under the mutant (rc=$_sjr_rc), so the cell has teeth"; fi
  }
  _sj_mutcell SJM1 "accepting a skipped leg" 's/if \[ "\$1" != success \]; then echo "FAIL: shard-join — leg/if [ "$1" != success ] \&\& [ "$1" != skipped ]; then echo "FAIL: shard-join — leg/' "conformance-selftests|success skipped|$d/sj/st.yml|1|leg conformance-selftests-2 reported 'skipped'"
  _sj_mutcell SJM2 "dropping the results-count check" 's/if \[ "\$_sr_nr" -ne "\$_sr_nl" \]; then/if false; then/' "conformance-selftests|success success success|$d/sj/st.yml|1|3 results for 2 legs"
  _sj_mutcell SJM3 "skipping the step-level if: test" "s/grep -Eq '^(        |      - )if\[\[:space:\]\]\*:'/grep -Eq '^(        |      - )xif[[:space:]]*:'/" "conformance-selftests|success success|$d/sj/stif.yml|1|step-level if:"
  _sj_mutcell SJM4 "skipping the job-level continue-on-error test" "s/grep -Eq '^    continue-on-error\[\[:space:\]\]\*:'/grep -Eq '^    xcontinue-on-error[[:space:]]*:'/" "conformance-selftests|success success|$d/sj/jobcoe.yml|1|job-level continue-on-error"
  _sj_mutcell SJM5 "skipping the job-level defaults: test" 's/for _sjl_sh in \$(_sj_shells "\$2" D); do/for _sjl_sh in; do/' "conformance-selftests|success success|$d/sj/defjob.yml|1|custom shell in its job-level defaults"
  _sj_mutcell SJM6 "skipping the trio byte compare" 's/elif \[ "\$_sj_ki" != "\$_sj_k1" \]; then/elif false; then/' "conformance-selftests|success success|$d/sj/trio1.yml|1|differs from leg conformance-selftests-1"
  _sj_mutcell SJM8 "deleting the in-run negative" '/^  if _sj_results "\$_sr_ls" "\$_sr_neg" >\/dev\/null; then$/,/^  echo "in-run negative/d' "conformance-selftests|success success|$d/sj/st.yml|0|in-run negative"
  _sj_base_dc "$d/sj/dcm.yml"
  _sj_mutcell SJM7 "making the docs pin a >= test" 's/\[ "\$_sj_tot" -eq "\$_sj_pin" \]/[ "$_sj_tot" -ge "$_sj_pin" ]/' "conformance-docs@3|success success|$d/sj/dcm.yml|1|the pin is 3"
  # the round's new locks (R-I1, S-M1/S-M2, S-L1, S-L2): each mutant disables one and must make its named fixture's expectation fail
  _sj_mutcell SJM9 "skipping the join's exact step list" 's/" = ok ] || _sj_fail/" = ok ] || :/' "conformance-selftests|success success|$d/sj/jextra.yml|1|step list"
  _sj_mutcell SJM10 "replacing the quoted-key normaliser with cat" 's/^_sj_nk() {.*/_sj_nk() { cat; }/' "conformance-selftests|success success|$d/sj/qif.yml|1|step-level if:" nofront
  _sj_mutcell SJM11 "skipping the set +e test" 's/(run:\[\[:space:\]\]\*)?set(/(run:[[:space:]]*)?xset(/' "conformance-selftests|success success|$d/sj/setpe.yml|1|switches errexit off"
  _sj_mutcell SJM12 "not running the leg locks on the join" 's/^  _sj_locks "join /  : "join /' "conformance-selftests|success success|$d/sj/jcoe.yml|1|join conformance-selftests carries a step-level continue-on-error"
  _sj_mutcell SJM13 "letting a trailing comment satisfy the !cancelled() check" 's/ | sed .s\/\[\[:space:\]\]#\.\*\/\/. | grep -qF/ | grep -qF/' "conformance-selftests|success success|$d/sj/cmtcancel.yml|1|must carry !cancelled()"
  # option A: each mutant disables one half of the allow-list (the shape test, the block-content ban) and the fixture that half owns must stop failing
  _sj_mutcell SJM14 "disabling the allow-list on the N1 shape" 's/^\( *\)_sj_allow "/\1: "/' "conformance-selftests|success success|$d/sj/qesc.yml|1|leg conformance-selftests-1 line" nofront
  _sj_mutcell SJM15 "disabling the allow-list on the N2 shape" 's/^\( *\)_sj_allow "/\1: "/' "conformance-selftests|success success|$d/sj/flow.yml|1|line shape not in the allow-list" nofront
  _sj_mutcell SJM16 "disabling the allow-list on the N3 shape" 's/^\( *\)_sj_allow "/\1: "/' "conformance-selftests|success success|$d/sj/xkey.yml|1|line shape not in the allow-list" nofront
  _sj_mutcell SJM17 "disabling the block-content ban on the trap shape" 's/if (t ~ \/^trap/if (0 \&\& t ~ \/^trap/' "conformance-selftests|success success|$d/sj/trapx.yml|1|may not start a command with trap"
  _sj_mutcell SJM18 "disabling the block-content ban on the shopt shape" 's/|| t ~ \/^shopt/|| 0 \&\& t ~ \/^shopt/' "conformance-selftests|success success|$d/sj/shoptx.yml|1|may not start a command with trap"
  # YFj (SWAS-554): shard_join_run's own call of check_yaml_forms is load-bearing. On each fixture the run names the structural refusal; on a copy without that one call line it does not.
  _yf_jcell() { # <id> <fixture> <needle>
    _yj_m="$d/sj/$1.nofront.sh"; sed '/^  check_yaml_forms "\$_sr_wf" kit || return 1/d' "$0" > "$_yj_m"
    if cmp -s "$0" "$_yj_m"; then echo "selftest FAIL: $1 — unbound: the structural-refusal call line in shard_join_run was not found"; sf=1; return 0; fi
    _sj_run "$0" conformance-selftests "success success" "$2" ""
    case "$_sjr_o" in *"$3"*) _yj_a=1 ;; *) _yj_a=0 ;; esac
    _sj_run "$_yj_m" conformance-selftests "success success" "$2" ""
    case "$_sjr_o" in *"$3"*) _yj_b=1 ;; *) _yj_b=0 ;; esac
    if [ "$_yj_a" = 1 ] && [ "$_yj_b" = 0 ]; then echo "selftest PASS: $1 — the run names '$3' with the call and not without it"
    else echo "selftest FAIL: $1 — needle '$3': with the call $_yj_a (want 1), without it $_yj_b (want 0)"; sf=1; fi
  }
  _yf_jcell YFj1 "$d/sj/qif.yml" "a quoted key"
  _yf_jcell YFj2 "$d/sj/flow.yml" "a flow mapping at a node start"
  _yf_jcell YFj3 "$d/sj/xkey.yml" "an explicit ? key"
  _st_mark SJ

  # ── SWAS-447 — the line-break ban (LB): check_line_breaks, check_line_breaks_tree, and their two call sites (own_tree_run, shard_join_run) ──
  # Every fixture is built here with printf / awk octal escapes inside $d/lb: no banned byte is ever typed into this file or committed. LB0 pins the positive
  # control first (its bytes are asserted before it is graded), so a printf that failed to write the high bytes cannot make the near-miss cell vacuous.
  mkdir -p "$d/lb"
  _lb_cell() {  # <id> <desc> <want-rc> <file> <needle>... -> check_line_breaks on the fixture, graded on rc and on every needle
    _lbc_id=$1; _lbc_desc=$2; _lbc_want=$3; _lbc_f=$4; shift 4
    if _lbc_o=$(check_line_breaks "$_lbc_f" 2>&1); then _lbc_rc=0; else _lbc_rc=$?; fi
    _lbc_ok=1
    [ "$_lbc_rc" = "$_lbc_want" ] || _lbc_ok=0
    for _lbc_n in "$@"; do case "$_lbc_o" in *"$_lbc_n"*) : ;; *) _lbc_ok=0 ;; esac; done
    if [ "$_lbc_ok" = 1 ]; then echo "selftest PASS: $_lbc_id — $_lbc_desc"
    else echo "selftest FAIL: $_lbc_id — $_lbc_desc (rc=$_lbc_rc want $_lbc_want; needles '$*'; out='$_lbc_o')"; sf=1; fi
  }
  _lb_tcell() {  # <id> <desc> <want-rc> <root> <needle>... -> check_line_breaks_tree on the fixture root, graded on rc and on every needle
    _lbt_id=$1; _lbt_desc=$2; _lbt_want=$3; _lbt_root=$4; shift 4
    if _lbt_o=$(check_line_breaks_tree "$_lbt_root" 2>&1); then _lbt_rc=0; else _lbt_rc=$?; fi
    _lbt_ok=1
    [ "$_lbt_rc" = "$_lbt_want" ] || _lbt_ok=0
    for _lbt_n in "$@"; do case "$_lbt_o" in *"$_lbt_n"*) : ;; *) _lbt_ok=0 ;; esac; done
    if [ "$_lbt_ok" = 1 ]; then echo "selftest PASS: $_lbt_id — $_lbt_desc"
    else echo "selftest FAIL: $_lbt_id — $_lbt_desc (rc=$_lbt_rc want $_lbt_want; needles '$*'; out='$_lbt_o')"; sf=1; fi
  }
  # LB0: the positive control and the near-miss guard. TAB, an em dash, NBSP and e-acute share lead bytes with banned sequences and must pass.
  printf 'name: x\n\tk: v\n# em\342\200\224dash nbsp\302\240 e\303\251\n' > "$d/lb/ok.yml"
  _lb_len=$(wc -c < "$d/lb/ok.yml" | tr -d ' ')
  _lb_hx=$(od -An -tx1 "$d/lb/ok.yml" | tr -d ' \n')
  case "$_lb_hx" in *e28094*c2a0*c3a9*) _lb_seq=1 ;; *) _lb_seq=0 ;; esac
  if [ "$_lb_len" = 37 ] && [ "$_lb_seq" = 1 ]; then _lb_cell LB0 "a clean file with TAB, an em dash, NBSP and e-acute passes (the fixture's 37 bytes and its three multibyte sequences were asserted first)" 0 "$d/lb/ok.yml"
  else echo "selftest FAIL: LB0 — the fixture is not what the cell assumes (length $_lb_len want 37; multibyte sequences present: $_lb_seq): a printf that dropped the high bytes would make the near-miss cell vacuous"; sf=1; fi
  printf 'a: 1\n# lead-byte neighbours: U+2027 \342\200\247 and U+202A \342\200\252 and U+00A0 \302\240 and U+00A1 \302\241\n' > "$d/lb/near.yml"
  _lb_cell LB0b "the neighbours of NEL, LS and PS (U+2027, U+202A, c2 a0, c2 a1) are not banned" 0 "$d/lb/near.yml"
  printf 'a: 1\nb: 2\nid: y\015        if: false\nc: 3\n' > "$d/lb/cr.yml"
  _lb_cell LB1 "a lone CR with a hidden key behind it, on line 3 -> RED, naming the line and CR" 1 "$d/lb/cr.yml" ":3:" "CR (0d)" "(SWAS-447)"
  printf 'run: x\015\nname: y\015\n' > "$d/lb/crlf.yml"
  _lb_cell LB2 "CRLF line endings -> RED (a CR is banned wherever it sits), naming both lines" 1 "$d/lb/crlf.yml" ":1:" ":2:" "CR (0d)"
  printf 'a: x\302\205y\n' > "$d/lb/nel.yml"
  _lb_cell LB3 "NEL (U+0085) -> RED" 1 "$d/lb/nel.yml" ":1:" "NEL (c2 85)"
  printf 'a: x\342\200\250y\n' > "$d/lb/ls.yml"
  _lb_cell LB4 "LS (U+2028) -> RED" 1 "$d/lb/ls.yml" ":1:" "LS (e2 80 a8)"
  printf 'a: x\342\200\251y\n' > "$d/lb/ps.yml"
  _lb_cell LB5 "PS (U+2029) -> RED" 1 "$d/lb/ps.yml" ":1:" "PS (e2 80 a9)"
  printf 'a: x\013y\n' > "$d/lb/vt.yml"
  _lb_cell LB6 "VT -> RED" 1 "$d/lb/vt.yml" ":1:" "VT (0b)"
  printf 'a: x\014y\n' > "$d/lb/ff.yml"
  _lb_cell LB7 "FF -> RED" 1 "$d/lb/ff.yml" ":1:" "FF (0c)"
  printf 'a: 1\nb: x\036y\nc: 2\nd: x\177y\n' > "$d/lb/rsdel.yml"
  _lb_cell LB8 "RS on line 2 and DEL on line 4 -> RED, naming both lines" 1 "$d/lb/rsdel.yml" ":2:" "C0 control (1e)" ":4:" "DEL (7f)"
  printf 'a: x\302\237y\n' > "$d/lb/c1.yml"
  _lb_cell LB9 "a C1 control (c2 9f) -> RED" 1 "$d/lb/c1.yml" ":1:" "C1 control (c2 9f)"
  printf 'a: 1\000b\n' > "$d/lb/nul.yml"
  _lb_cell LB10 "NUL -> RED, named by file" 1 "$d/lb/nul.yml" "NUL (00)"
  # LB11: the tree walk, one fixture root grown a file at a time
  _lb_r="$d/lb/t1"; mkdir -p "$_lb_r/.github/workflows" "$_lb_r/profiles/x"
  printf 'on: push\n' > "$_lb_r/.github/workflows/ci.yml"
  printf 'a: 1\n' > "$_lb_r/profiles/x/ci.yml"
  _lb_tcell LB11a "a clean root: ci.yml plus one template -> OK, reading 2 files" 0 "$_lb_r" "2 file(s) read under"
  printf 'a: x\342\200\250y\n' > "$_lb_r/profiles/x/ci.yml"
  _lb_tcell LB11b "LS in profiles/x/ci.yml -> RED, naming the template" 1 "$_lb_r" "profiles/x/ci.yml:1:" "LS (e2 80 a8)"
  printf 'a: 1\n' > "$_lb_r/profiles/x/ci.yml"
  printf 'a: 1\015b: 2\n' > "$_lb_r/.github/workflows/b.yaml"
  _lb_tcell LB11c "CR in .github/workflows/b.yaml -> RED, naming the .yaml workflow" 1 "$_lb_r" ".github/workflows/b.yaml:1:" "CR (0d)"
  rm -f "$_lb_r/.github/workflows/b.yaml"
  printf 'a: x\342\200\251y\n' > "$_lb_r/profiles/x/ci.gitlab-ci.yml"
  _lb_tcell LB11d "PS in a GitLab template (profiles/x/ci.gitlab-ci.yml) -> RED" 1 "$_lb_r" "profiles/x/ci.gitlab-ci.yml:1:" "PS (e2 80 a9)"
  rm -f "$_lb_r/profiles/x/ci.gitlab-ci.yml"
  printf 'a: x\302\205y\n' > "$_lb_r/.gitlab-ci.yml"
  _lb_tcell LB11e "NEL in a root .gitlab-ci.yml -> RED" 1 "$_lb_r" ".gitlab-ci.yml:1:" "NEL (c2 85)"
  printf 'a: 1\000b\n' > "$_lb_r/.gitlab-ci.yml"
  _lb_tcell LB11f "NUL in a root .gitlab-ci.yml -> RED, named by file" 1 "$_lb_r" "NUL (00)"
  printf 'a: 1\015b: 2\n' > "$_lb_r/.github/workflows/.hidden.yml"
  _lb_tcell LB11g "CR in a dot-named workflow (.github/workflows/.hidden.yml) -> RED (a plain * glob skips dot files)" 1 "$_lb_r" ".github/workflows/.hidden.yml:1:" "CR (0d)"
  rm -f "$_lb_r/.github/workflows/.hidden.yml" "$_lb_r/.gitlab-ci.yml"
  _lb_tcell LB11h "the same root with no dot-named file and no root GitLab file -> OK, the dot globs matching nothing are harmless" 0 "$_lb_r" "2 file(s) read under"
  # F1: the scan must not read as clean when it did not run (a broken awk, an unreadable file)
  mkdir -p "$d/lb/stub"; printf '#!/bin/sh\nexit 2\n' > "$d/lb/stub/awk"; chmod +x "$d/lb/stub/awk"
  if _lbs_o=$(PATH="$d/lb/stub:$PATH"; check_line_breaks "$d/lb/ok.yml" 2>&1); then _lbs_rc=0; else _lbs_rc=$?; fi
  case "$_lbs_o" in *"the line-break scan did not run (awk rc 2)"*) _lbs_n=1 ;; *) _lbs_n=0 ;; esac
  if [ "$_lbs_rc" = 1 ] && [ "$_lbs_n" = 1 ]; then echo "selftest PASS: LB15 — an awk stub that exits 2 -> RED naming that the scan did not run (a clean file is not read as clean)"
  else echo "selftest FAIL: LB15 — rc=$_lbs_rc, out='$_lbs_o'"; sf=1; fi
  _lb_cell LB15b "an unreadable (absent) file -> RED as a scan that did not run, not as NUL" 1 "$d/lb/absent.yml" "the line-break scan did not run"
  mkdir -p "$d/lb/t2/profiles/x"; printf 'a: 1\n' > "$d/lb/t2/profiles/x/ci.yml"
  _lb_tcell LB12 "a root with a template but no workflow file -> RED on liveness (a glob that matched nothing must not pass)" 1 "$d/lb/t2" "line-break liveness"
  # LB13/LB14: the two call sites, through the run modes of a COPY-free run of this script. Graded by the needle, not by rc (a fixture tree is red for other reasons).
  _lb_ndl="inside a line: a YAML parser reads a line break here"
  _lb_run() {  # <script> <kind: tree|own|join> <root-or-workflow> -> _lbr_o, the run mode's output
    case "$2" in
      tree) _lbr_o=$(sh "$1" --line-breaks "$3" 2>&1) || : ;;
      own) _lbr_o=$(sh "$1" --own-tree "$3" 2>&1) || : ;;
      join) _lbr_o=$(sh "$1" --shard-join conformance-selftests "success success" "$3" 2>&1) || : ;;
    esac
  }
  _lb_cellrun() {  # <id> <desc> <kind> <root-or-wf> <want: has|lacks> -> the needle must be present (has) or absent (lacks) in the run mode's output
    _lb_run "$0" "$3" "$4"
    case "$_lbr_o" in *"$_lb_ndl"*) _lbn_has=1 ;; *) _lbn_has=0 ;; esac
    if { [ "$5" = has ] && [ "$_lbn_has" = 1 ]; } || { [ "$5" = lacks ] && [ "$_lbn_has" = 0 ]; }; then echo "selftest PASS: $1 — $2"
    else echo "selftest FAIL: $1 — $2 (wanted the line-break needle $5; out='$_lbr_o')"; sf=1; fi
  }
  _lb_k="$d/lb/k"; mkdir -p "$_lb_k/.github/workflows"
  printf 'on: push\n' > "$_lb_k/.github/workflows/ci.yml"
  printf 'name: g\njobs:\n  a:\n    steps:\n      - run: x\015        if: false\n' > "$_lb_k/.github/workflows/golden-path.yml"
  _lb_cellrun LB13 "--own-tree on a kit tree whose golden-path.yml hides a key behind a CR -> the SWAS-447 line-break line appears (no other path emits it)" own "$_lb_k" has
  printf 'name: g\njobs:\n  a:\n    steps:\n      - run: x\n' > "$_lb_k/.github/workflows/golden-path.yml"
  _lb_cellrun LB13b "the same kit tree with a clean golden-path.yml -> no line-break line (the needle is not emitted unconditionally)" own "$_lb_k" lacks
  _lb_cellrun LB13c "--line-breaks <clean root> -> no line-break line (the read-only mode runs the same walk)" tree "$_lb_k" lacks
  printf 'name: g\n\tx: 1\015y: 2\n' > "$_lb_k/.github/workflows/golden-path.yml"
  _lb_cellrun LB13d "--line-breaks <root> with a CR in golden-path.yml -> the SWAS-447 line-break line appears" tree "$_lb_k" has
  awk '$0 == "        run: sh conformance/a.sh --selftest" { print $0 "\015        if: false"; next } { print }' "$d/sj/st.yml" > "$d/lb/st-cr.yml"
  _lb_cellrun LB14 "--shard-join on a workflow whose leg line hides if: false behind a CR -> the line-break line, before any allow-list verdict" join "$d/lb/st-cr.yml" has
  case "$_lbr_o" in *"allow-list"*) echo "selftest FAIL: LB14b — the join reached the allow-list judge on a file with a hidden break (the ban must run first)"; sf=1 ;; *) echo "selftest PASS: LB14b — the join stopped at the ban, before the allow-list judge" ;; esac
  _lb_cellrun LB14c "--shard-join on the clean selftests workflow -> no line-break line" join "$d/sj/st.yml" lacks
  # LBr: the real kit tree is clean, and the walk is live (exactly the judged set; the count moves only with a deliberate template add or remove)
  if [ -f "$_agg_kr/.github/workflows/ci.yml" ] && [ -f "$_agg_kr/conformance/ci-classify-changes.sh" ] && [ -f "$_agg_kr/docs/ROADMAP-KIT.md" ]; then
    if check_line_breaks_tree "$_agg_kr" > "$d/lb/lbr.out" 2>&1; then _lbr_rc=0; else _lbr_rc=$?; fi
    # 26 = the 25 before SWAS-552 plus its on-demand macOS workflow (.github/workflows/boundary-redteam-macos.yml), a deliberate add
    # 27 = the 26 plus SWAS-725's dispatch-only adopter fixture workflow (.github/workflows/adopter-fixture.yml), a deliberate add
    # 28 = the 27 plus SWAS-258's trunk-trace workflow template (profiles/adopter-trunk-trace.yml), a deliberate add
    # 29 = the 28 plus SWAS-901's solo-go workflow template (profiles/solo-go.yml), a deliberate add
    # 30 = the 29 plus SWAS-1084's identity-owner workflow template (profiles/adopter-identity-owner.yml), a deliberate add
    if [ "$_lbr_rc" = 0 ] && [ "$_lb_files" = 30 ]; then echo "selftest PASS: LBr — the real kit tree holds no banned byte, and the walk read exactly the 30 judged files"
    else echo "selftest FAIL: LBr — the real kit tree: rc=$_lbr_rc, $_lb_files file(s) read (want rc 0 and exactly 30; a template add or remove moves the count by a deliberate edit): $(cat "$d/lb/lbr.out")"; sf=1; fi
  else echo "selftest SKIP: LBr — not a kit tree"; fi
  # the mutants: a sed-edited COPY of this script runs the cell's fixture; the original must show the needle (the positive control) and the mutant must not.
  # A sed that matches nothing is "unbound" and fails loud: the pinned line moved, and a mutant equal to the original proves nothing.
  _lb_mut() {  # <id> <desc> <sed-expr> <kind> <root-or-wf> <liveness-line the mutant run must still print>
    sed "$3" "$0" > "$d/lb/$1.sh"
    if cmp -s "$0" "$d/lb/$1.sh"; then echo "selftest FAIL: $1 — unbound: the sed matched nothing (the pinned line moved or was renamed), so the mutant equals the original"; sf=1; return 0; fi
    _lb_run "$0" "$4" "$5"
    case "$_lbr_o" in *"$_lb_ndl"*) : ;; *) echo "selftest FAIL: $1 — the unmutated script does not show the line-break needle on this fixture (out='$_lbr_o')"; sf=1; return 0 ;; esac
    _lb_run "$d/lb/$1.sh" "$4" "$5"
    case "$_lbr_o" in
      *"$_lb_ndl"*) echo "selftest FAIL: $1 — $2 was NOT caught (the mutant still names the line-break needle)"; sf=1 ;;
      *"$6"*) echo "selftest PASS: $1 — $2 -> the needle is gone under the mutant and the run went on to its liveness line '$6', so the cell has teeth" ;;
      *) echo "selftest FAIL: $1 — the mutant run died early: the needle is gone but the liveness line '$6' is absent too (out='$_lbr_o')"; sf=1 ;;
    esac
  }
  mkdir -p "$d/lb/m1/.github/workflows"
  cp "$d/lb/cr.yml" "$d/lb/m1/.github/workflows/a.yml"; cp "$d/lb/crlf.yml" "$d/lb/m1/.github/workflows/b.yml"
  _lb_mut LBm1 "dropping the CR alternative from the ban (LB1, LB2)" 's/scan("\\\\015", "C0")/scan("\\\\377", "C0")/' tree "$d/lb/m1" "file(s) read under"
  _lb_mut LBm2 "deleting the own_tree_run call (LB13)" '/^    check_line_breaks_tree "\$_ot_root" || _ot_rc=1/d' own "$_lb_k" "RP liveness"
  # SWAS-554: shard_join_run now also calls check_yaml_forms, which reds a CR inside a line too; the mutant therefore deletes both call lines so the run still reaches the allow-list, and LBj below
  # grades the structural refusal's own call site on the same fixture (only the line-break call deleted -> the structural refusal names the CR).
  _lb_mut LBm3 "deleting the shard_join_run call (LB14)" '/^  check_line_breaks "\$_sr_wf" || return 1/d;/^  check_yaml_forms "\$_sr_wf" kit || return 1/d' join "$d/lb/st-cr.yml" "in-run negative"
  sed '/^  check_line_breaks "\$_sr_wf" || return 1/d' "$0" > "$d/lb/LBj.sh"
  _lb_run "$d/lb/LBj.sh" join "$d/lb/st-cr.yml"
  case "$_lbr_o" in
    *"$_lb_ndl"*) echo "selftest FAIL: LBj — the line-break call was not deleted from the copy" ; sf=1 ;;
    *"a CR inside a line (a YAML parser ends the line there)"*) echo "selftest PASS: LBj — with only the line-break call deleted, shard_join_run's structural refusal still names the CR (its own call site is live)" ;;
    *) echo "selftest FAIL: LBj — neither guard named the CR (out='$_lbr_o')"; sf=1 ;;
  esac
  _st_mark LB

  # ── SWAS-1081 — the adopter PR-cancel lock (PPC): check_profile_pr_concurrency_tree ──
  # Every fixture copies the REAL profiles/*.yml, profiles/*/ci.yml and docs/operations/*.github.yml into $d/ppc/<id>. "real" is the copies as they are;
  # "full" has the SWAS-274 block inserted into the eleven PR-triggered copies (green before and after the profiles carry it). Cells PPC0-PPC12 call the leg
  # directly (2>&1); PPCj and the two mutants run --own-tree, the only way to reach the leg's call line. The mutants are sed-edited COPIES of this script.
  _ppc_kr=$(dirname "$0")/..
  if [ -f "$_ppc_kr/docs/ROADMAP-KIT.md" ] && [ -f "$_ppc_kr/profiles/adopter-gates.yml" ] && [ -f "$_ppc_kr/scripts/new-profile.sh" ]; then
    mkdir -p "$d/ppc"
    _ppc_blk() {  # the SWAS-274 block, built from the lock's own constants
      printf '%s\n' '# SWAS-274 / SWAS-1081: a newer push to the same pull request cancels its superseded run of this workflow.' 'concurrency:'
      printf '  group: %s\n' "$PRC_GROUP"
      printf '  cancel-in-progress: %s\n' "$PRC_CANCEL"
    }
    _ppc_rm() {  # <file> -> the file without its top-level concurrency block
      awk '/^concurrency:/ { skip = 1; next } skip && /^[ \t]/ { next } { skip = 0; print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
    }
    _ppc_add() {  # <file> -> the block after the top-level permissions: block, before the next column-0 line
      _ppc_blk > "$1.blk"
      awk -v blk="$1.blk" '
        /^permissions:/ { inp = 1; print; next }
        inp && /^[^ \t]/ { while ((getline l < blk) > 0) print l; close(blk); inp = 0 }
        { print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
      rm -f "$1.blk"
    }
    _ppc_app() {  # <file> -> the block appended at the end (for files that need no permissions: block to take it)
      { printf '\n'; _ppc_blk; } >> "$1"
    }
    _ppc_mk() {  # <id> <real|full> -> $d/ppc/<id>: the kit marker plus the copies described above
      _ppcm_r="$d/ppc/$1"; mkdir -p "$_ppcm_r/profiles" "$_ppcm_r/docs/operations"; : > "$_ppcm_r/docs/ROADMAP-KIT.md"
      for _ppcm_f in "$_ppc_kr"/profiles/*.yml "$_ppc_kr"/docs/operations/*.github.yml; do
        [ -f "$_ppcm_f" ] || continue
        cp "$_ppcm_f" "$_ppcm_r/${_ppcm_f#"$_ppc_kr"/}"
      done
      for _ppcm_f in "$_ppc_kr"/profiles/*/ci.yml; do
        [ -f "$_ppcm_f" ] || continue
        _ppcm_s=${_ppcm_f#"$_ppc_kr"/}; mkdir -p "$_ppcm_r/${_ppcm_s%/ci.yml}"; cp "$_ppcm_f" "$_ppcm_r/$_ppcm_s"
      done
      [ "$2" = full ] || return 0
      for _ppcm_f in "$_ppcm_r"/profiles/*/ci.yml "$_ppcm_r/profiles/adopter-gates.yml"; do
        [ -f "$_ppcm_f" ] || continue
        _ppc_rm "$_ppcm_f"; _ppc_add "$_ppcm_f"
      done
    }
    _ppc_cell() {  # <id> <desc> <root> <want-rc> <needle> [<absent-needle>|-] [<exact FAIL: PPC: line count>|-] -> the leg on the fixture, graded on rc, needle, absence and count
      _ppcq_id=$1; _ppcq_desc=$2; _ppcq_root=$3; _ppcq_want=$4; _ppcq_nd=$5; _ppcq_ab=${6:--}; _ppcq_nf=${7:--}
      if _ppcq_o=$(check_profile_pr_concurrency_tree "$_ppcq_root" 2>&1); then _ppcq_rc=0; else _ppcq_rc=$?; fi
      _ppcq_ok=1
      [ "$_ppcq_rc" = "$_ppcq_want" ] || _ppcq_ok=0
      case "$_ppcq_o" in *"$_ppcq_nd"*) : ;; *) _ppcq_ok=0 ;; esac
      if [ "$_ppcq_ab" != - ]; then case "$_ppcq_o" in *"$_ppcq_ab"*) _ppcq_ok=0 ;; esac; fi
      if [ "$_ppcq_nf" != - ]; then
        _ppcq_n=$(printf '%s\n' "$_ppcq_o" | awk '/FAIL: PPC:/ { n++ } END { print n + 0 }')
        [ "$_ppcq_n" = "$_ppcq_nf" ] || _ppcq_ok=0
      fi
      if [ "$_ppcq_ok" = 1 ]; then echo "selftest PASS: $_ppcq_id — $_ppcq_desc"
      else echo "selftest FAIL: $_ppcq_id — $_ppcq_desc (rc=$_ppcq_rc want $_ppcq_want; needle '$_ppcq_nd'; must lack '$_ppcq_ab'; FAIL: PPC: lines want '$_ppcq_nf'; out='$_ppcq_o')"; sf=1; fi
    }
    _ppc_mk ppc0 real
    _ppc_cell PPC0 "the real tree: eleven files carry the group, seven carry none (red until the profiles carry the block)" "$d/ppc/ppc0" 0 "OK: PPC: 11 file(s) carry the group; 7 carry none"
    _ppc_mk ppc0f full
    _ppc_cell PPC0f "the full fixture (the block inserted in the eleven PR-triggered copies) is green (the in-process twin of PPC0j)" "$d/ppc/ppc0f" 0 "OK: PPC: 11 file(s) carry the group; 7 carry none"
    _ppc_mk ppc1 full; _ppc_rm "$d/ppc/ppc1/profiles/python/ci.yml"
    _ppc_cell PPC1 "python/ci.yml without its block -> RED naming only it" "$d/ppc/ppc1" 1 "FAIL: PPC: profiles/python/ci.yml" - 1
    _ppc_mk ppc2 full; _ppc_rm "$d/ppc/ppc2/profiles/adopter-gates.yml"
    _ppc_cell PPC2 "adopter-gates.yml without its block -> RED naming only it" "$d/ppc/ppc2" 1 "FAIL: PPC: profiles/adopter-gates.yml" - 1
    _ppc_mk ppc3 full; _ppc_app "$d/ppc/ppc3/profiles/adopter-trunk-trace.yml"
    _ppc_cell PPC3 "a trace workflow given the block -> RED" "$d/ppc/ppc3" 1 "PPC: profiles/adopter-trunk-trace.yml: carries a concurrency key"
    _ppc_mk ppc4 full; _ppc_app "$d/ppc/ppc4/profiles/solo-go.yml"
    _ppc_cell PPC4 "solo-go.yml given the block -> RED" "$d/ppc/ppc4" 1 "PPC: profiles/solo-go.yml: carries a concurrency key"
    _ppc_mk ppc4i full; _ppc_app "$d/ppc/ppc4i/profiles/adopter-identity-owner.yml"
    _ppc_cell PPC4i "the excluded adopter-identity-owner.yml (a pull_request_review run must not cancel the pull_request run) given the block -> RED" "$d/ppc/ppc4i" 1 "PPC: profiles/adopter-identity-owner.yml: carries a concurrency key"
    _ppc_mk ppc5 full; _ppc_app "$d/ppc/ppc5/profiles/adopter-tracker-gates.yml"
    _ppc_cell PPC5 "a pull_request_target workflow given the block -> RED (pull_request_target is not pull_request)" "$d/ppc/ppc5" 1 "PPC: profiles/adopter-tracker-gates.yml: carries a concurrency key"
    _ppc_mk ppc5r full; _ppc_app "$d/ppc/ppc5r/docs/operations/release-tag.github.yml"
    _ppc_cell PPC5r "release-tag.github.yml (push only, contents: write) given the block -> RED" "$d/ppc/ppc5r" 1 "PPC: docs/operations/release-tag.github.yml: carries a concurrency key"
    _ppc_mk ppc6 full; _ppc_app "$d/ppc/ppc6/profiles/ratification.yml"
    _ppc_cell PPC6 "the excluded ratification.yml given the block -> RED" "$d/ppc/ppc6" 1 "PPC: profiles/ratification.yml: carries a concurrency key"
    _ppc_mk ppc6s full; _ppc_app "$d/ppc/ppc6s/docs/operations/sod-gate.github.yml"
    _ppc_cell PPC6s "the excluded sod-gate.github.yml given the block -> RED" "$d/ppc/ppc6s" 1 "PPC: docs/operations/sod-gate.github.yml: carries a concurrency key"
    _ppc_mk ppc7 full; printf 'name: CI\non: [pull_request, push]\npermissions:\n  contents: read\n' > "$d/ppc/ppc7/profiles/python/ci.yml"
    _ppc_cell PPC7 "a flow-form on: -> RED, the triggers are not guessed" "$d/ppc/ppc7" 1 "PPC: profiles/python/ci.yml: cannot read this workflow's triggers"
    _ppc_mk ppc7b full; printf 'name: CI\non:\n    - pull_request\n    - push\npermissions:\n  contents: read\n' > "$d/ppc/ppc7b/profiles/python/ci.yml"
    _ppc_cell PPC7b "an on: block sequence (keys at four spaces, zero two-space keys) -> RED" "$d/ppc/ppc7b" 1 "PPC: profiles/python/ci.yml: cannot read this workflow's triggers"
    _ppc_mk ppc7c full; printf 'name: CI\non:\n  push:\n  "pull_request":\npermissions:\n  contents: read\n' > "$d/ppc/ppc7c/profiles/python/ci.yml"
    _ppc_cell PPC7c "a quoted two-space key beside push: -> RED, not read as a non-PR file" "$d/ppc/ppc7c" 1 "PPC: profiles/python/ci.yml: cannot read this workflow's triggers"
    _ppc_mk ppc8 full
    # shellcheck disable=SC2016
    sed 's/^  group: .*/  group: ${{ github.ref }}/' "$d/ppc/ppc8/profiles/python/ci.yml" > "$d/ppc/ppc8/g.yml" && mv "$d/ppc/ppc8/g.yml" "$d/ppc/ppc8/profiles/python/ci.yml"
    _ppc_cell PPC8 "a github.ref group in one profile -> RED through check_pr_concurrency's own group message" "$d/ppc/ppc8" 1 "concurrency group is"
    _ppc_mk ppc9 full; rm -f "$d/ppc/ppc9/profiles/ratification.yml"
    _ppc_cell PPC9 "ratification.yml deleted -> RED, a stale exclusion" "$d/ppc/ppc9" 1 "PPC: profiles/ratification.yml: stale exclusion"
    _ppc_mk ppc10 full
    for _ppc_f in "$d"/ppc/ppc10/profiles/*/ci.yml "$d/ppc/ppc10/profiles/adopter-gates.yml"; do
      [ -f "$_ppc_f" ] || continue
      _ppc_rm "$_ppc_f"; sed 's/^  pull_request:/  push:/' "$_ppc_f" > "$_ppc_f.new" && mv "$_ppc_f.new" "$_ppc_f"
    done
    _ppc_cell PPC10 "no file left on pull_request (the exclusions untouched) -> RED on liveness alone" "$d/ppc/ppc10" 1 "PPC: liveness" - 1
    _ppc_mk ppc11 full; rm -f "$d/ppc/ppc11/profiles/adopter-gates.yml"
    _ppc_cell PPC11 "adopter-gates.yml absent from a tree with stack profiles -> RED" "$d/ppc/ppc11" 1 "adopter-gates.yml absent"
    # PPC12: the scaffold stub's ci.yml, read as text from the heredoc (never run), passes the SWAS-274 lock
    awk '/<<\047YAML\047/ && !seen { on = 1; seen = 1; next } on && $0 == "YAML" { on = 0 } on' "$_ppc_kr/scripts/new-profile.sh" > "$d/ppc/stub.yml"
    if _ppc_o=$(check_pr_concurrency "$d/ppc/stub.yml" 2>&1); then _ppc_rc=0; else _ppc_rc=$?; fi
    if [ "$_ppc_rc" = 0 ]; then echo "selftest PASS: PPC12 — the new-profile.sh stub's ci.yml heredoc carries the SWAS-274 block (red until the stub carries it)"
    else echo "selftest FAIL: PPC12 — the new-profile.sh stub's ci.yml heredoc fails check_pr_concurrency (rc=$_ppc_rc): $_ppc_o"; sf=1; fi
    # PPCj and the mutants: --own-tree on a kit-marked fixture (the full profiles plus a one-job ci.yml); graded on needle presence, never on the rc (other legs may red)
    _ppc_ot() {  # <id> -> a kit-marked own-tree fixture
      _ppc_mk "$1" full
      # shellcheck disable=SC2086
      _ot_gh "$d/ppc/$1" 0 $ALLG
    }
    _ppc_ot ppcj; _ppc_rm "$d/ppc/ppcj/profiles/python/ci.yml"
    sed '/^    check_profile_pr_concurrency_tree "\$_ot_root" || _ot_rc=1/d' "$0" > "$d/ppc/Mk.sh"
    if cmp -s "$0" "$d/ppc/Mk.sh"; then echo "selftest FAIL: PPC-Mk — unbound: the leg's call line in own_tree_run was not found, so the mutant equals the original"; sf=1
    else
      _ppc_a=$(sh "$0" --own-tree "$d/ppc/ppcj" 2>&1) || :
      _ppc_b=$(sh "$d/ppc/Mk.sh" --own-tree "$d/ppc/ppcj" 2>&1) || :
      case "$_ppc_a" in *"FAIL: PPC: profiles/python/ci.yml"*) _ppc_ha=1 ;; *) _ppc_ha=0 ;; esac
      case "$_ppc_b" in *"FAIL: PPC: profiles/python/ci.yml"*) _ppc_hb=1 ;; *) _ppc_hb=0 ;; esac
      if [ "$_ppc_ha" = 1 ] && [ "$_ppc_hb" = 0 ]; then
        echo "selftest PASS: PPCj — --own-tree names the python profile's missing block through the leg's call line"
        echo "selftest PASS: PPC-Mk — a copy without the call line does not name it, so the call is load-bearing (mutant killed)"
      else echo "selftest FAIL: PPCj — own-tree names the needle with the call: $_ppc_ha (want 1; 0 means the fixture does not reach the kit block: erratum), without it: $_ppc_hb (want 0; PPC-Mk survived): $_ppc_a"; sf=1; fi
    fi
    # PPC0j (erratum E1) and the mutant PPC-Mp: the exact-key test widened to a prefix test, run through --own-tree on a full-fixture tree (PPC0f runs in-process, a mutant is a copy)
    _ppc_ot ppc0j
    sed 's/\*" pull_request "\*) return 0/*" pull_request"*) return 0/' "$0" > "$d/ppc/Mp.sh"
    if cmp -s "$0" "$d/ppc/Mp.sh"; then echo "selftest FAIL: PPC-Mp — unbound: the exact-key test in _ppc_haspr was not found, so the mutant equals the original"; sf=1
    else
      _ppc_a=$(sh "$0" --own-tree "$d/ppc/ppc0j" 2>&1) || :
      _ppc_b=$(sh "$d/ppc/Mp.sh" --own-tree "$d/ppc/ppc0j" 2>&1) || :
      case "$_ppc_a" in *"OK: PPC: 11 file(s) carry the group; 7 carry none"*) _ppc_ha=1 ;; *) _ppc_ha=0 ;; esac
      case "$_ppc_b" in *"FAIL: PPC: profiles/adopter-tracker-gates.yml"*) _ppc_hb=1 ;; *) _ppc_hb=0 ;; esac
      if [ "$_ppc_ha" = 1 ] && [ "$_ppc_hb" = 1 ]; then echo "selftest PASS: PPC0j — a prefix test counts pull_request_target and reds the full fixture that the exact-key leg passes; PPC-Mp killed"
      else echo "selftest FAIL: PPC0j — PPC-Mp not killed: the original reaches the OK line: $_ppc_ha (want 1), the mutant names adopter-tracker-gates.yml: $_ppc_hb (want 1): $_ppc_a"; sf=1; fi
    fi
  else echo "selftest SKIP: PPC — not a kit tree (no docs/ROADMAP-KIT.md, profiles/adopter-gates.yml or scripts/new-profile.sh)"; fi
  _st_mark PPC

  # SCP1-SCP26 (SWAS-499; SCP27-SCP33 are SWAS-1237's, below) — the shellcheck pin lock (check_shellcheck_pin_tree). Fixtures are workflow files in scratch trees; every case runs the lock through its
  # REAL read-only entry point (--shellcheck-pin). Each mutant is a sed-edited COPY of this script run on the fixture the cell reds: the original must show the cell's
  # needle (it reds) and the mutant must not. A sed that matches nothing is "unbound" and fails loud.
  mkdir -p "$d/scp"
  cat > "$d/scp/good.yml" <<'EOF'
jobs:
  lintjob:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@abc
      - name: Install pinned shellcheck
        run: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"
      - name: Pinned
        run: sh scripts/install-shellcheck.sh --check
      - name: Lint
        run: sh conformance/verify.sh --require
EOF
  sed -e '/install-shellcheck/d' -e '/- name: Install pinned/d' -e '/- name: Pinned/d' "$d/scp/good.yml" > "$d/scp/none.yml"
  awk '{ print } /name: Install pinned shellcheck/ { print "        if: always()" }' "$d/scp/good.yml" > "$d/scp/cond.yml"
  sed -e '/- name: Pinned/d' -e '/--check/d' "$d/scp/good.yml" > "$d/scp/nocheck.yml"
  sed 's/ && echo .*$//' "$d/scp/good.yml" > "$d/scp/nopath.yml"
  { sed -n '1,5p' "$d/scp/good.yml"; sed -n '10,11p' "$d/scp/good.yml"; sed -n '6,9p' "$d/scp/good.yml"; } > "$d/scp/late.yml"
  # a --selftest-only job lints nothing and needs no installer
  printf 'jobs:\n  selfonly:\n    steps:\n      - run: sh conformance/shellcheck.sh --selftest\n' > "$d/scp/selfonly.yml"
  # the gate-lint step: the exact capture, the OFF-line requirement, and no pipe
  { sed -n '1,9p' "$d/scp/good.yml"
    printf '      - name: Gate\n        id: gate-lint\n        run: |\n'
    printf '          if sh conformance/shellcheck.sh > "$RUNNER_TEMP/sc.out" 2>&1; then rc=0; else rc=$?; fi\n'
    printf '          cat "$RUNNER_TEMP/sc.out"\n'
    printf '          grep -q '"'"'^shellcheck: dataflow analysis OFF for 5 files'"'"' "$RUNNER_TEMP/sc.out" || exit 1\n'
  } > "$d/scp/gl-ok.yml"
  sed '/dataflow analysis OFF/d' "$d/scp/gl-ok.yml" > "$d/scp/gl-nooff.yml"
  { cat "$d/scp/gl-ok.yml"; printf '          sh conformance/shellcheck.sh | cat\n'; } > "$d/scp/gl-pipe.yml"
  _scp_tree() {  # <root> <ci-variant> [<other-variant>] — a scratch tree with ci.yml (and other.yml)
    mkdir -p "$1/.github/workflows"; cp "$d/scp/$2.yml" "$1/.github/workflows/ci.yml"
    if [ -n "${3:-}" ]; then cp "$d/scp/$3.yml" "$1/.github/workflows/other.yml"; fi
  }
  _scp_run() {  # <script> <root> -> _scp_o, _scp_rc
    if _scp_o=$(sh "$1" --shellcheck-pin "$2" 2>&1); then _scp_rc=0; else _scp_rc=$?; fi
  }
  _scp_case() {  # <id> <desc> <want-rc> <needle> <root>
    _scp_run "$0" "$5"
    if [ "$_scp_rc" = "$3" ] && _has "$_scp_o" "$4"; then echo "selftest PASS: $1 — $2"
    else echo "selftest FAIL: $1 — $2 (rc=$_scp_rc want $3, needle '$4'): $_scp_o"; sf=1; fi
  }
  _scp_mut() {  # <id> <desc> <sed-expr> <root> <needle>
    sed "$3" "$0" > "$d/scp/$1.sh"
    if cmp -s "$0" "$d/scp/$1.sh"; then echo "selftest FAIL: $1 — unbound: the sed matched nothing (the pinned line moved), so the mutant equals the original"; sf=1; return 0; fi
    _scp_run "$0" "$4"
    case "$_scp_o" in *"$5"*) : ;; *) echo "selftest FAIL: $1 — the unmutated script does not show '$5' on this fixture: $_scp_o"; sf=1; return 0 ;; esac
    _scp_run "$d/scp/$1.sh" "$4"
    case "$_scp_o" in
      *"$5"*) echo "selftest FAIL: $1 — $2 was NOT caught (the mutant still shows '$5')"; sf=1 ;;
      *"shellcheck-pin"*) echo "selftest PASS: $1 — $2 -> the needle is gone under the mutant, so the cell has teeth" ;;
      *) echo "selftest FAIL: $1 — the mutant run died early (no shellcheck-pin line at all): $_scp_o"; sf=1 ;;
    esac
  }
  _scp_tree "$d/scp/t-ok" good selfonly
  _scp_case SCP1 "a linting job with the installer and --check first, plus a --selftest-only job -> green, one linting job" 0 "OK: shellcheck-pin — 1 linting job(s)" "$d/scp/t-ok"
  _scp_tree "$d/scp/t-none" none
  _scp_case SCP2 "a linting job in ci.yml with no installer -> RED naming the job" 1 "job lintjob" "$d/scp/t-none"
  _scp_tree "$d/scp/t-other" good none
  _scp_case SCP3 "the same plant in a SECOND workflow file (other.yml) -> RED naming that file" 1 "other.yml job lintjob" "$d/scp/t-other"
  _scp_tree "$d/scp/t-late" late
  _scp_case SCP4 "the installer AFTER the lint step -> RED" 1 "lints before the pinned installer" "$d/scp/t-late"
  _scp_tree "$d/scp/t-cond" cond
  _scp_case SCP5 "an installer step with a step-level if: -> RED (a skipped install pins nothing)" 1 "lints before the pinned installer" "$d/scp/t-cond"
  _scp_tree "$d/scp/t-nocheck" nocheck
  _scp_case SCP6 "no --check step -> RED" 1 "lints before the pinned installer" "$d/scp/t-nocheck"
  _scp_tree "$d/scp/t-nopath" nopath
  _scp_case SCP7 "an install that never writes GITHUB_PATH -> RED (the pin would not shadow the image's shellcheck)" 1 "lints before the pinned installer" "$d/scp/t-nopath"
  _scp_tree "$d/scp/t-glok" gl-ok
  _scp_case SCP8 "a gate-lint step with the pipe-free capture and the OFF-line requirement -> green" 0 "OK: shellcheck-pin" "$d/scp/t-glok"
  _scp_tree "$d/scp/t-glno" gl-nooff
  _scp_case SCP9 "a gate-lint step that does not require the OFF line -> RED" 1 "the gate-lint step must capture the wrapper without a pipe" "$d/scp/t-glno"
  _scp_tree "$d/scp/t-glpipe" gl-pipe
  _scp_case SCP10 "a gate-lint step that pipes the wrapper -> RED" 1 "the gate-lint step must capture the wrapper without a pipe" "$d/scp/t-glpipe"
  # SCP11: the data-flow lists in conformance/shellcheck.sh must equal the lock's literals
  for _scp_v in 1 2 3; do _scp_tree "$d/scp/t-list$_scp_v" good selfonly; mkdir -p "$d/scp/t-list$_scp_v/conformance"; done
  printf 'SC_NOFLOW_FILES="%s scripts/extra.sh"\nSC_NOFOLLOW_FILES="%s"\n' "$SCP_NOFLOW" "$SCP_NOFOLLOW" > "$d/scp/t-list1/conformance/shellcheck.sh"
  printf 'SC_NOFLOW_FILES="%s"\nSC_NOFOLLOW_FILES="%s"\n' "$SCP_NOFLOW" "$SCP_NOFOLLOW" > "$d/scp/t-list2/conformance/shellcheck.sh"
  printf 'SC_NOFLOW_FILES="%s"\nSC_NOFOLLOW_FILES="%s scripts/tracker-read.sh"\n' "$SCP_NOFLOW" "$SCP_NOFOLLOW" > "$d/scp/t-list3/conformance/shellcheck.sh"
  _scp_case SCP11 "a data-flow list in shellcheck.sh with one more file than the lock holds -> RED naming it" 1 "SC_NOFLOW_FILES in conformance/shellcheck.sh" "$d/scp/t-list1"
  _scp_case SCP11b "both lists equal to the lock's literals -> green" 0 "the data-flow lists match" "$d/scp/t-list2"
  _scp_case SCP11c "the no--x list widened by one file -> RED naming SC_NOFOLLOW_FILES" 1 "SC_NOFOLLOW_FILES in conformance/shellcheck.sh" "$d/scp/t-list3"
  # SCP12: the real kit tree, exactly its thirteen linting jobs (a new linting job is a deliberate edit of this count, with its installer; the eighth is SWAS-725's adopter-fixture job; SWAS-837 adds the three artifact shard jobs, each with its installer first; SWAS-864 adds h2-face, whose lane step runs selftest-hermetic.sh --touched after the installer and --check, while conformance-core still lints through its gate-lint step; SWAS-1050 S5 adds adopter-fixture-fx, the FX steps on a hosted runner, with its installer and --check first)
  if [ -f "$_kr/.github/workflows/ci.yml" ] && [ -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    _scp_case SCP12 "the real kit tree: its 13 linting jobs all run the pinned installer first, and the data-flow lists match" 0 "OK: shellcheck-pin — 13 linting job(s)" "$_kr"
  else echo "selftest SKIP: SCP12 — not a kit tree (no kit-source ci.yml, or an adopter export/incept where the kit markers are pruned)"; fi
  # SCP13: a .github/workflows/ that holds no workflow file must RED (a glob that matched nothing is a vacuous green)
  mkdir -p "$d/scp/t-empty/.github/workflows"
  _scp_case SCP13 "an empty .github/workflows/ -> RED, naming the liveness failure" 1 "liveness" "$d/scp/t-empty"
  # SCP14: FAIL CLOSED on indentation — a 4-space workflow (job and steps one level shallower than the lock reads) holds a lint line it cannot attribute
  printf 'jobs:\n    lintjob:\n        runs-on: ubuntu-24.04\n        steps:\n            - run: sh conformance/shellcheck.sh\n' > "$d/scp/indent4.yml"
  _scp_tree "$d/scp/t-indent4" indent4
  _scp_case SCP14 "a 4-space-indented workflow with a lint line the scan cannot attribute to a step -> RED naming the file" 1 "ci.yml holds 1 lint line(s) but only 0 sit inside a step" "$d/scp/t-indent4"
  # SCP15: a swallowed installer failure (|| true) pins nothing
  sed 's/ >> "[$]GITHUB_PATH"$/ >> "$GITHUB_PATH" || true/' "$d/scp/good.yml" > "$d/scp/swallow.yml"
  _scp_tree "$d/scp/t-swallow" swallow
  _scp_case SCP15 "an installer step ending in || true -> RED" 1 "lints before the pinned installer" "$d/scp/t-swallow"
  # SCP16: the installer text in a name: line (and no real run: step) pins nothing
  { printf 'jobs:\n  lintjob:\n    steps:\n'
    printf '      - name: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"\n        run: echo hi\n'
    printf '      - name: sh scripts/install-shellcheck.sh --check\n        run: echo hi\n'
    printf '      - run: sh conformance/verify.sh --require\n'
  } > "$d/scp/nameonly.yml"
  _scp_tree "$d/scp/t-nameonly" nameonly
  _scp_case SCP16 "the installer and --check named only in name: lines -> RED" 1 "lints before the pinned installer" "$d/scp/t-nameonly"
  # SCP17: what lints. Any verify.sh form but --selftest --from-output; selftest-hermetic.sh --touched; a plain --selftest of verify.sh nests the aggregate.
  for _scp_v in bare:"sh conformance/verify.sh" selftest:"sh conformance/verify.sh --selftest" hermetic:"sh conformance/selftest-hermetic.sh --touched"; do
    printf 'jobs:\n  lintjob:\n    steps:\n      - run: %s\n' "${_scp_v#*:}" > "$d/scp/lint-${_scp_v%%:*}.yml"
    _scp_tree "$d/scp/t-lint-${_scp_v%%:*}" "lint-${_scp_v%%:*}"
    _scp_case "SCP17-${_scp_v%%:*}" "'${_scp_v#*:}' before any installer -> RED" 1 "lints before the pinned installer" "$d/scp/t-lint-${_scp_v%%:*}"
  done
  printf 'jobs:\n  fromout:\n    steps:\n      - run: sh conformance/verify.sh --selftest --from-output out.txt\n      - run: sh conformance/shellcheck.sh --selftest\n' > "$d/scp/fromout.yml"
  _scp_tree "$d/scp/t-fromout" fromout
  _scp_case SCP17-fromout "verify.sh --selftest --from-output and shellcheck.sh --selftest lint nothing -> green, 0 linting jobs" 0 "OK: shellcheck-pin — 0 linting job(s)" "$d/scp/t-fromout"
  printf 'jobs:\n  joiner:\n    steps:\n      - run: sh conformance/verify.sh --merge --output-file out.txt rec1 rec2\n' > "$d/scp/merge.yml"
  _scp_tree "$d/scp/t-merge" merge
  _scp_case SCP17-merge "verify.sh --merge (a join of shard records, no row run) lints nothing -> green, 0 linting jobs" 0 "OK: shellcheck-pin — 0 linting job(s)" "$d/scp/t-merge"
  # SCP18: there is no exemption — an unpinned lint in a job named conformance-selftests-4 reds like any other
  printf 'jobs:\n  conformance-selftests-4:\n    steps:\n      - run: sh conformance/verify.sh --selftest\n' > "$d/scp/ex4.yml"
  _scp_tree "$d/scp/t-ex4" ex4
  _scp_case SCP18 "an unpinned lint in a job named conformance-selftests-4 -> RED (no exemption)" 1 "job conformance-selftests-4" "$d/scp/t-ex4"
  # SCP19-SCP20: FAIL CLOSED on a job header the lock cannot read — it must not inherit the previous job's installer
  { cat "$d/scp/good.yml"; printf '  "lint2":\n    runs-on: ubuntu-24.04\n    steps:\n      - run: sh conformance/verify.sh --require\n'; } > "$d/scp/quoted.yml"
  _scp_tree "$d/scp/t-quoted" quoted
  _scp_case SCP19 "a quoted job key after a pinned job, whose step lints -> RED naming the line (rule a)" 1 "ci.yml line 12 is not a job header" "$d/scp/t-quoted"
  { printf 'jobs:\n    lintjob:\n      runs-on: ubuntu-24.04\n      steps:\n'
    printf '      - run: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"\n'
    printf '      - run: sh scripts/install-shellcheck.sh --check\n      - run: sh conformance/verify.sh --require\n'
  } > "$d/scp/indentless.yml"
  _scp_tree "$d/scp/t-indentless" indentless
  _scp_case SCP20 "a 4-space job with its steps' '- ' at 6 spaces, installer first -> RED naming the line (rule b)" 1 "ci.yml line 2 is not a job header" "$d/scp/t-indentless"
  # SCP21-SCP26: the installer and --check count only as the EXACT literal, anchored from run: to the end of the line
  sed 's/run: sh scripts\/install-shellcheck.sh "/run: echo sh scripts\/install-shellcheck.sh "/' "$d/scp/good.yml" > "$d/scp/echoed.yml"
  sed 's/ >> "[$]GITHUB_PATH"$/ >> "$GITHUB_PATH"; true/' "$d/scp/good.yml" > "$d/scp/semitrue.yml"
  sed 's/ >> "[$]GITHUB_PATH"$/ >> "$GITHUB_PATH" || exit 0/' "$d/scp/good.yml" > "$d/scp/exit0.yml"
  sed 's/ >> "[$]GITHUB_PATH"$/ >> "$GITHUB_PATH" || echo x/' "$d/scp/good.yml" > "$d/scp/orecho.yml"
  sed 's/ >> "[$]GITHUB_PATH"$/& /' "$d/scp/good.yml" > "$d/scp/trail.yml"
  sed 's/install-shellcheck.sh --check$/& || true/' "$d/scp/good.yml" > "$d/scp/chktrue.yml"
  for _scp_v in 21:echoed:"echo sh scripts/install-shellcheck.sh ... >> GITHUB_PATH (an echo, not an install)" 22:semitrue:"an installer line ending in '; true'" 23:exit0:"an installer line ending in '|| exit 0'" 24:orecho:"an installer line ending in '|| echo x'" 26:chktrue:"a --check line ending in '|| true'"; do
    _scp_n=${_scp_v%%:*}; _scp_r=${_scp_v#*:}; _scp_f=${_scp_r%%:*}
    _scp_tree "$d/scp/t-$_scp_f" "$_scp_f"
    _scp_case "SCP$_scp_n" "${_scp_r#*:} -> RED" 1 "lints before the pinned installer" "$d/scp/t-$_scp_f"
  done
  _scp_tree "$d/scp/t-trail" trail
  _scp_case SCP25 "an installer line with trailing whitespace -> green (trailing whitespace is allowed)" 0 "OK: shellcheck-pin — 1 linting job(s)" "$d/scp/t-trail"
  # SCP27-SCP33 (SWAS-1237): the doctor.sh full-analysis step in conformance-core, KIT TREE ONLY (a docs/ROADMAP-KIT.md beside ci.yml). One green fixture; the step deleted, given a
  # step-level if:, given continue-on-error: true (each AFTER run:, so the verdict is decided at the step's end), moved above the installer (an F red), the deleted variant
  # on a tree with no kit marker (adopter scope: green), and the step in a job other than conformance-core (a red: only conformance-core counts).
  cat > "$d/scp/doc-ok.yml" <<'EOF'
jobs:
  conformance-core:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@abc
      - name: Install pinned shellcheck
        run: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"
      - name: Pinned
        run: sh scripts/install-shellcheck.sh --check
      - name: doctor.sh full data-flow lint (SWAS-1237; peak RSS printed)
        run: /usr/bin/time -f 'SWAS-1237 doctor.sh full data-flow lint, peak RSS %M KB' shellcheck -x -s sh -S warning scripts/doctor.sh
EOF
  sed -n '1,9p' "$d/scp/doc-ok.yml" > "$d/scp/doc-gone.yml"
  awk '{ print } /scripts\/doctor[.]sh$/ { print "        if: always()" }' "$d/scp/doc-ok.yml" > "$d/scp/doc-if.yml"
  awk '{ print } /scripts\/doctor[.]sh$/ { print "        continue-on-error: true" }' "$d/scp/doc-ok.yml" > "$d/scp/doc-coe.yml"
  { sed -n '1,5p' "$d/scp/doc-ok.yml"; sed -n '10,11p' "$d/scp/doc-ok.yml"; sed -n '6,9p' "$d/scp/doc-ok.yml"; } > "$d/scp/doc-early.yml"
  _scp_kit_tree() {  # <root> <ci-variant> — a scratch tree with ci.yml AND the kit marker docs/ROADMAP-KIT.md
    _scp_tree "$1" "$2"; mkdir -p "$1/docs"; : > "$1/docs/ROADMAP-KIT.md"
  }
  _scp_doc_fail="conformance-core must run 'shellcheck -x -s sh -S warning scripts/doctor.sh' as an unconditional step (SWAS-1237: doctor.sh keeps its data-flow lint)"
  _scp_kit_tree "$d/scp/t-doc-ok" doc-ok
  _scp_case SCP27 "a kit tree whose conformance-core runs the doctor.sh full-analysis step unconditionally, after the installer and --check -> green, one linting job" 0 "OK: shellcheck-pin — 1 linting job(s)" "$d/scp/t-doc-ok"
  _scp_kit_tree "$d/scp/t-doc-gone" doc-gone
  _scp_case SCP28 "a kit tree whose conformance-core has no doctor.sh full-analysis step -> RED naming SWAS-1237" 1 "$_scp_doc_fail" "$d/scp/t-doc-gone"
  _scp_kit_tree "$d/scp/t-doc-if" doc-if
  _scp_case SCP29 "the doctor.sh step given a step-level if: after its run: -> RED naming SWAS-1237" 1 "$_scp_doc_fail" "$d/scp/t-doc-if"
  _scp_kit_tree "$d/scp/t-doc-coe" doc-coe
  _scp_case SCP30 "the doctor.sh step given continue-on-error: true after its run: -> RED naming SWAS-1237" 1 "$_scp_doc_fail" "$d/scp/t-doc-coe"
  _scp_kit_tree "$d/scp/t-doc-early" doc-early
  _scp_case SCP31 "the doctor.sh step moved above the pinned installer -> RED through the pin-order rule" 1 "lints before the pinned installer" "$d/scp/t-doc-early"
  case "$_scp_o" in
    *"$_scp_doc_fail"*) echo "selftest FAIL: SCP31b — the moved step also drew the presence FAIL, so the red is not the pin-order rule alone: $_scp_o"; sf=1 ;;
    *) echo "selftest PASS: SCP31b — the moved step reds for the order alone (the step is present and unconditional, so no presence FAIL)" ;;
  esac
  _scp_tree "$d/scp/t-doc-adopter" doc-gone
  _scp_case SCP32 "the same ci.yml with no step but NO docs/ROADMAP-KIT.md (an adopter tree) -> green, the presence rule is kit-tree only" 0 "OK: shellcheck-pin — 0 linting job(s)" "$d/scp/t-doc-adopter"
  sed 's/^  conformance-core:$/  other-core:/' "$d/scp/doc-ok.yml" > "$d/scp/doc-otherjob.yml"
  _scp_kit_tree "$d/scp/t-doc-otherjob" doc-otherjob
  _scp_case SCP33 "the doctor.sh step in a job other than conformance-core -> RED naming SWAS-1237" 1 "$_scp_doc_fail" "$d/scp/t-doc-otherjob"
  # the mutants
  _scp_mut SCPm1 "scanning ci.yml only (SCP3)" 's|for _sp_f in .*; do|for _sp_f in "$1"/.github/workflows/ci.yml; do|' "$d/scp/t-other" "other.yml job lintjob"
  _scp_mut SCPm2 "skipping the failure report (SCP2)" 's/if \[ -n "[$]_sp_bad" \]; then/if false; then/' "$d/scp/t-none" "job lintjob"
  _scp_mut SCPm3 "not requiring --check (SCP6)" 's/if (!(inst [&][&] chk))/if (!(inst))/' "$d/scp/t-nocheck" "lints before the pinned installer"
  _scp_mut SCPm4 "ignoring a step-level if: on the installer (SCP5)" 's/if (s_inst [&][&] !s_cond) inst = 1/if (s_inst) inst = 1/' "$d/scp/t-cond" "lints before the pinned installer"
  _scp_mut SCPm5 "matching the installer by its prefix only, so a line without the GITHUB_PATH write passes (SCP7)" 's/else if (rest == lit_inst)/else if (index(rest, "sh scripts\/install-shellcheck.sh \\"") == 1)/' "$d/scp/t-nopath" "lints before the pinned installer"
  _scp_mut SCPm6 "not requiring the OFF line (SCP9)" 's/(s_cap [&][&] s_off [&][&] !s_pipe)/(s_cap \&\& !s_pipe)/' "$d/scp/t-glno" "the gate-lint step must capture the wrapper without a pipe"
  _scp_mut SCPm7 "not looking for a pipe (SCP10)" 's/(s_cap [&][&] s_off [&][&] !s_pipe)/(s_cap \&\& s_off)/' "$d/scp/t-glpipe" "the gate-lint step must capture the wrapper without a pipe"
  _scp_mut SCPm8 "skipping the list compare (SCP11)" 's/if \[ "[$]_sp_nf" != "[$]SCP_NOFLOW" \]; then/if false; then/' "$d/scp/t-list1" "SC_NOFLOW_FILES in conformance/shellcheck.sh"
  _scp_mut SCPm9 "removing the fail-closed lint-line count (SCP14)" 's/if \[ -z "[$]_sp_c" \] || \[ "[$]_sp_all" != "[$]_sp_seen" \]; then/if false; then/' "$d/scp/t-indent4" "lint line(s) but only"
  _scp_mut SCPm10 "dropping the end anchor of the installer literal, so trailing text passes (SCP15)" 's/else if (rest == lit_inst)/else if (index(rest, lit_inst) == 1)/' "$d/scp/t-swallow" "lints before the pinned installer"
  _scp_mut SCPm11 "accepting the literal on a name: line, not only a run: line (SCP16)" 's/if (match([$]0, \/^(      - |        )run:/if (match($0, \/^(      - |        )(run|name):/' "$d/scp/t-nameonly" "lints before the pinned installer"
  _scp_mut SCPm12 "lint trigger narrowed back to verify.sh --require (SCP17)" 's|index(l, "conformance/verify.sh") [&][&]|index(l, "conformance/verify.sh --require") \&\&|' "$d/scp/t-lint-bare" "lints before the pinned installer"
  _scp_mut SCPm13 "dropping the --selftest --from-output carve-out (SCP17)" 's|![(]index(l, "--selftest") [&][&] index(l, "--from-output"))|1|' "$d/scp/t-fromout" "OK: shellcheck-pin — 0 linting job(s)"
  _scp_mut SCPm13b "dropping the --merge carve-out (SCP17)" 's| [&][&] !index(l, "conformance/verify.sh --merge")||' "$d/scp/t-merge" "OK: shellcheck-pin — 0 linting job(s)"
  _scp_mut SCPm14 "not treating selftest-hermetic.sh --touched as a lint (SCP17)" 's|index(l, "conformance/selftest-hermetic.sh") [&][&] index(l, "--touched")|0|' "$d/scp/t-lint-hermetic" "lints before the pinned installer"
  _scp_mut SCPm15 "removing rule (a): a line under 4 spaces that is not a job header (SCP19)" 's/if ((match([$]0, \/^ \*\/) ? RLENGTH : 0) < 4)/if (0)/' "$d/scp/t-quoted" "ci.yml line 12 is not a job header"
  _scp_mut SCPm16 "removing rule (b): the first line after jobs: must be a header (SCP20)" 's/if (first [&][&] !ura)/if (0)/' "$d/scp/t-indentless" "ci.yml line 2 is not a job header"
  _scp_mut SCPm17 "dropping the start anchor of the installer literal, so an echo prefix passes (SCP21)" 's/else if (rest == lit_inst)/else if (index(rest, lit_inst) > 0)/' "$d/scp/t-echoed" "lints before the pinned installer"
  _scp_mut SCPm18 "dropping the end anchor of the --check literal, so trailing text passes (SCP26)" 's/if (rest == lit_chk)/if (index(rest, lit_chk) == 1)/' "$d/scp/t-chktrue" "lints before the pinned installer"
  # SCPm19 (SCP13): the liveness branch still SAYS it, but without `_sp_rc=1` the empty tree goes green — graded on the rc, not the needle
  sed '/[l]iveness: read no workflow file/,/_sp_rc=1/s/_sp_rc=1/:/' "$0" > "$d/scp/SCPm19.sh"
  if cmp -s "$0" "$d/scp/SCPm19.sh"; then echo "selftest FAIL: SCPm19 — unbound: the sed matched nothing (the liveness branch moved), so the mutant equals the original"; sf=1
  else
    _scp_run "$d/scp/SCPm19.sh" "$d/scp/t-empty"
    if [ "$_scp_rc" = 1 ]; then echo "selftest FAIL: SCPm19 — deleting _sp_rc=1 in the liveness branch was NOT caught (the empty tree still reds): $_scp_o"; sf=1
    else echo "selftest PASS: SCPm19 — without _sp_rc=1 the empty tree goes rc $_scp_rc, so SCP13 has teeth"; fi
  fi
  _st_mark SCP

  # RS0-RS1 and M280-1..54 (24 is unused; 30-45 are the tree and fixture legs below) — the runner-switch lock (R1-R7). RS0 is the positive control on the REAL kit tree (and on its ci.yml alone);
  # each mutant is a SCRATCH COPY and must red AND name its cause. A mutant is judged only when RS0 is green, so a missing lock cannot make every
  # mutant red for the wrong reason. M280-1/2 put the expression on an exception / write a label by hand, M280-3/4/5 break one part of the expression,
  # M280-6/7 drop persist-credentials from a moved checkout, M280-8/9 (below), M280-10/11 plant a RunsOn
  # fragment in another workflow / the App-writable runs-on.yml, M280-13/14/15 give a moved job a token or a wider scope, and M280-12 runs an
  # INCEPTED adopter tree (expression on a non-moved job, runs-on.yml present) through the REAL --own-tree entry: it must PASS (the lock is N/A there).
  # SWAS-1423 re-aimed the cells at the moved-by-default lock: M280-1/26 put the expression / a glued fragment on a named exception (R3), M280-8/9 put the hosted
  # label on a moved job / a new job with no exception, M280-46..49 pin the event guard (the fork clause alone on one moved job, the fork clause turned to !=, the
  # parentheses dropped, the payload test swapped for an event-name list), M280-50/51 an exception naming no job / with no valid reason code (R4), M280-52 the hosted label in another
  # workflow, M280-53 an exception whose workflow file is gone (a stale grant, R4), and M280-54 the macOS exception on a non-macOS label (R3). Errata E1: M280-55 two moved jobs
  # sharing one label (R8), M280-56 the pre-E1 shared form with no job id (R1 names the own job id).
  mkdir -p "$d/rs"
  _rs_real="$_kr/.github/workflows/ci.yml"
  RSX=$(printf %s "$KIT_RUNNER_EXPR"); export RSX  # the awk actions below read the expression through ENVIRON (an awk -v would process escapes)
  RSO=$(_rs_expr_for conformance-docs-1 | sed "s/(!github\.event\.pull_request || github\.event\.pull_request\.head\.repo\.full_name == github\.repository)/github.event.pull_request.head.repo.full_name == github.repository/"); export RSO  # M280-46: the fork clause alone (the pre-SWAS-882 PR-only guard), derived from the constant (an unchanged derivation makes m46 equal the original, which the loop reds)
  if [ ! -f "$_rs_real" ] || [ ! -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    # the twin-marker discriminator (as AGG5/AGG6): ci.yml and the kit markers are export-ignored, so an adopter export has none of them
    echo "selftest SKIP: RS0/M280 — not a kit tree (no kit-source ci.yml, or an adopter export/incept where the kit markers are pruned); the cells grade the KIT's own ci.yml. M280-12 below runs everywhere"
  elif check_runner_switch "$_rs_real" >/dev/null 2>&1 && check_runner_switch_tree "$_kr" >/dev/null 2>&1; then
    echo "selftest PASS: RS0 — the real kit tree keeps the one runner expression on every job but the named exceptions, each exception on its allowed hosted form, persist-credentials: false on every moved checkout, and no token or wider scope in a moved job"
    # _rs_in_job <job> <awk-action>: run the action on every line of that job's block (its header to the next job key) of the real ci.yml
    _rs_in_job() { awk -v job="$1" 'BEGIN { hdr = "^  " job ":[ \t]*(#.*)?$" } $0 ~ hdr { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { j = 0 } '"$2" "$_rs_real"; }
    _rs_in_job gate 'j && /^    runs-on:/ { print "    runs-on: " ENVIRON["RSX"]; next } { print }' > "$d/rs/m1.yml"
    _rs_in_job cf-claims 'j && /^    runs-on:/ { print "    runs-on: runs-on=${{ github.run_id }}/runner=2cpu-linux-x64"; next } { print }' > "$d/rs/m2.yml"
    sed "s/vars\.KIT_CI_RUNNER && //" "$_rs_real" > "$d/rs/m3.yml"
    sed 's/ || github\.event\.pull_request\.head\.repo\.full_name == github\.repository//' "$_rs_real" > "$d/rs/m4.yml"
    sed "s/|| 'ubuntu-24.04' }}/|| 'runs-on=1\/runner=2cpu-linux-x64' }}/" "$_rs_real" > "$d/rs/m5.yml"
    _rs_in_job guard-delta 'j && /^ +persist-credentials: false[ \t]*$/ { next } { print }' > "$d/rs/m6.yml"
    _rs_in_job non-vacuity 'j && /^ +persist-credentials: false[ \t]*$/ { next } { print }' > "$d/rs/m7.yml"
    _rs_in_job boundary-redteam 'j && /^    runs-on:/ { print "    runs-on: ubuntu-24.04"; next } { print }' > "$d/rs/m8.yml"
    awk '$0 == "  changes:" { print "  x-new:"; print "    runs-on: ubuntu-24.04"; print "    steps:"; print "      - run: echo x" } { print }' "$_rs_real" > "$d/rs/m9.yml"
    _rs_in_job conformance-docs-1 '{ print } j && /^    steps:[ \t]*$/ { print "      - run: echo x"; print "        env:"; print "          GH_TOKEN: ${{ github.token }}" }' > "$d/rs/m13.yml"
    _rs_in_job guard-delta '{ print } j && /^    steps:[ \t]*$/ { print "      - run: echo x"; print "        env:"; print "          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}" }' > "$d/rs/m14.yml"
    _rs_in_job non-vacuity '{ print } j && /^    runs-on:/ { print "    permissions: { actions: read }" }' > "$d/rs/m15.yml"
    # the fix-round mutants (SWAS-280 round 2): header shape, workflow-level inheritance, widened token test, comment strip, duplicate runs-on, checkout forms
    awk '$0 == "  non-vacuity:" { print "  \"non-vacuity\":"; next } { print }' "$_rs_real" > "$d/rs/m16.yml"
    awk '$0 == "  changes:" { print "  x-flow: {runs-on: ubuntu-24.04}" } { print }' "$_rs_real" > "$d/rs/m17.yml"
    awk '$0 == "  changes:" { print "  changes: &anc"; next } { print }' "$_rs_real" > "$d/rs/m18.yml"
    sed 's/^  contents: read$/  contents: write/' "$_rs_real" > "$d/rs/m19.yml"
    awk '{ print } $0 == "  contents: read" { print "  actions: read" }' "$_rs_real" > "$d/rs/m20.yml"
    awk '/^concurrency:/ { print "env:"; print "  GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}" } { print }' "$_rs_real" > "$d/rs/m21.yml"
    _rs_in_job conformance-docs-1 '{ print } j && /^    steps:[ \t]*$/ { print "      - run: echo x"; print "        env:"; print "          GH_TOKEN: ${{ secrets[\047GITHUB_TOKEN\047] }}" }' > "$d/rs/m22.yml"
    _rs_in_job guard-delta '{ print } j && /^    steps:[ \t]*$/ { print "      - run: echo x"; print "        env:"; print "          ALL: ${{ toJSON(secrets) }}" }' > "$d/rs/m23.yml"
    _rs_in_job non-vacuity '{ print } j && /^    steps:[ \t]*$/ { print "      - run: echo x"; print "        env: *anc" }' > "$d/rs/m25.yml"
    _rs_in_job review-lane 'j && /^    runs-on:/ { print "    runs-on: ubuntu-24.04#/runs-on=1/runner=2cpu-linux-x64"; next } { print }' > "$d/rs/m26.yml"
    _rs_in_job boundary-redteam '{ print } j && /^    runs-on:/ { print "    runs-on: ubuntu-24.04" }' > "$d/rs/m27.yml"
    _rs_in_job non-vacuity 'j && /^ +persist-credentials: false[ \t]*$/ { next } j && /uses: actions\/checkout@/ { sub(/@[0-9a-f]+/, "&\"") ; sub(/uses: /, "uses: \"") } { print }' > "$d/rs/m28.yml"
    _rs_in_job guard-delta 'j && !done && /^        with:[ \t]*$/ { done = 1; print "        env:"; next } { print }' > "$d/rs/m29.yml"
    _rs_in_job conformance-docs-1 'j && /^    runs-on:/ { print "    runs-on: " ENVIRON["RSO"]; next } { print }' > "$d/rs/m46.yml"
    sed "s/head\.repo\.full_name == github\.repository)/head.repo.full_name != github.repository)/" "$_rs_real" > "$d/rs/m47.yml"
    sed "s/(!github\.event\.pull_request ||/!github.event.pull_request ||/; s/github\.repository) &&/github.repository \&\&/" "$_rs_real" > "$d/rs/m48.yml"
    sed "s/(!github\.event\.pull_request ||/(github.event_name != 'pull_request' ||/" "$_rs_real" > "$d/rs/m49.yml"
    # M280-55/56 (SWAS-1423 errata E1, R8 and the R1 slot): one moved job carrying another job's label (non-vacuity on guard-delta's line), and the pre-E1 shared form on every line.
    _rs_gdl=$(grep -F -- "-guard-delta/{2}'" "$_rs_real" | head -n 1); export _rs_gdl
    _rs_in_job non-vacuity 'j && /^    runs-on:/ { print ENVIRON["_rs_gdl"]; next } { print }' > "$d/rs/m55.yml"
    sed "s/format('runs-on={0}-{1}-[A-Za-z0-9_-]*\/{2}'/format('runs-on={0}-{1}\/{2}'/" "$_rs_real" > "$d/rs/m56.yml"
    for _rs_m in "m1:(R3):M280-1:the expression on a named exception (gate)" \
                 "m2:cf-claims:M280-2:a hand-written RunsOn label on a moved job" \
                 "m3:variable guard:M280-3:the vars.KIT_CI_RUNNER guard removed" \
                 "m4:fork clause:M280-4:the fork clause removed" \
                 "m5:ubuntu-24.04 fallback:M280-5:the fallback changed to a RunsOn label" \
                 "m6:guard-delta:M280-6:persist-credentials removed from guard-delta's checkout" \
                 "m7:non-vacuity:M280-7:persist-credentials removed from non-vacuity's checkout" \
                 "m8:GitHub-hosted label:M280-8:the hosted label on a moved job (boundary-redteam)" \
                 "m9:x-new:M280-9:a new job on the hosted label with no exception" \
                 "m13:conformance-docs-1:M280-13:github.token named in a conformance-docs-1 step" \
                 "m14:guard-delta:M280-14:secrets.GITHUB_TOKEN named in guard-delta" \
                 "m15:non-vacuity:M280-15:a permissions: scope beyond contents: read on non-vacuity" \
                 "m16:bare job header:M280-16:a quoted job key" \
                 "m17:bare job header:M280-17:a flow-mapping job" \
                 "m18:bare job header:M280-18:an anchored job header" \
                 "m19:workflow-level permissions:M280-19:top-level contents: write" \
                 "m20:workflow-level permissions:M280-20:top-level actions: read added" \
                 "m21:workflow-level env:M280-21:a token in a top-level env" \
                 "m22:conformance-docs-1:M280-22:secrets[...] index form in a moved job" \
                 "m23:guard-delta:M280-23:toJSON(secrets) in a moved job" \
                 "m25:anchor, alias or merge key:M280-25:a YAML alias" \
                 "m26:review-lane:M280-26:an exception's runs-on with a #-glued RunsOn fragment" \
                 "m27:more than one runs-on:M280-27:a second job-level runs-on on boundary-redteam" \
                 "m28:non-vacuity:M280-28:a quoted uses: checkout without persist-credentials" \
                 "m29:guard-delta:M280-29:persist-credentials under env: instead of with:" \
                 "m46:event guard:M280-46:the event guard stripped from one moved job's expression (the fork clause alone)" \
                 "m47:fork clause:M280-47:the fork clause turned to != on every line" \
                 "m48:(R1):M280-48:the parentheses dropped on every line" \
                 "m49:event guard:M280-49:the payload test swapped for an event-name list (a fork pull_request_target or review event would move: R1-1)" \
                 "m55:(R8):M280-55:one moved job carrying another job's runner label (non-vacuity on guard-delta's): two jobs, one machine" \
                 "m56:own job id:M280-56:the pre-E1 shared label form (no job id) on every line"; do
      _rs_f=${_rs_m%%:*}; _rs_r=${_rs_m#*:}; _rs_want=${_rs_r%%:*}; _rs_r=${_rs_r#*:}
      _rs_id=${_rs_r%%:*}; _rs_desc=${_rs_r#*:}
      if cmp -s "$_rs_real" "$d/rs/$_rs_f.yml"; then
        echo "selftest FAIL: $_rs_id — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1
      elif _rs_o=$(check_runner_switch "$d/rs/$_rs_f.yml" ci 2>&1); then
        echo "selftest FAIL: $_rs_id — $_rs_desc was NOT caught"; sf=1
      elif _has "$_rs_o" "$_rs_want"; then
        echo "selftest PASS: $_rs_id — $_rs_desc -> RED, naming '$_rs_want'"
      else echo "selftest FAIL: $_rs_id — $_rs_desc reds without naming '$_rs_want': $_rs_o"; sf=1; fi
    done
    # M280-50/51 (SWAS-1423, R4): the exception list itself, on the REAL ci.yml. An entry that names no job reds; an entry with no valid reason code reds.
    for _rs_m in "50:x-gone:M280-50:an exception naming no job of ci.yml:ci/x-gone:E2" \
                 "51:no valid reason code:M280-51:an exception with no valid reason code:ci/x-bad:E9"; do
      _rs_n=${_rs_m%%:*}; _rs_r=${_rs_m#*:}; _rs_want=${_rs_r%%:*}; _rs_r=${_rs_r#*:}
      _rs_id=${_rs_r%%:*}; _rs_r=${_rs_r#*:}; _rs_desc=${_rs_r%%:*}; _rs_ex=${_rs_r#*:}
      if _rs_o=$(KIT_RUNNER_EXCEPTIONS="$KIT_RUNNER_EXCEPTIONS $_rs_ex"; check_runner_switch "$_rs_real" 2>&1); then
        echo "selftest FAIL: $_rs_id — $_rs_desc was NOT caught"; sf=1
      elif _has "$_rs_o" "$_rs_want"; then
        echo "selftest PASS: $_rs_id — $_rs_desc -> RED, naming '$_rs_want'"
      else echo "selftest FAIL: $_rs_id — $_rs_desc reds without naming '$_rs_want': $_rs_o"; sf=1; fi
    done
    # M280-10/11: the tree legs. Each is a scratch copy of the real workflows with one plant.
    for _rs_m in "10:golden-path.yml:M280-10:runner=2cpu-linux-x64 planted in golden-path.yml" \
                 "11:runs-on.yml:M280-11:.github/runs-on.yml planted" \
                 "30:drift-watch.yml:M280-30:the array label form runs-on: [runs-on, cpu=2] in drift-watch.yml" \
                 "31:.hidden.yml:M280-31:a dot-named workflow naming the variable in another case" \
                 "32:boundary-redteam-macos.yml:M280-32:macos-latest in the macOS workflow (only the literal macos-15 is allowed there)" \
                 "33:drift-watch.yml:M280-33:the macos-15 literal in a workflow other than the macOS one" \
                 "34:adopter-fixture.yml:M280-34:an edited event guard in the fixture workflow's runner expression (SWAS-725; only the exact text is allowed there)" \
                 "35:drift-watch.yml:M280-35:the fixture workflow's runner expression planted in another workflow (SWAS-725; allowed in adopter-fixture.yml only)" \
                 "36:adopter-fixture.yml:M280-36:a RunsOn label fragment (runner=2cpu) planted beside the admitted expression in the fixture workflow" \
                 "37:adopter-fixture.yml:M280-37:secrets.X planted in the fixture workflow (the R7 token check)" \
                 "38:adopter-fixture.yml:M280-38:a second copy of the admitted expression in an env: value of the fixture workflow" \
                 "52:GitHub-hosted label:M280-52:the hosted label on a moved golden-path.yml job with no exception (SWAS-1423: moved by default in every workflow)" \
                 "53:stale grant:M280-53:a workflow named by an exception deleted (SWAS-1423 review R1-2)" \
                 "54:and nothing else:M280-54:the macOS exception job on ubuntu-24.04 (SWAS-1423 review R1-3: MAC accepts only macos-15)"; do
      _rs_n=${_rs_m%%:*}; _rs_r=${_rs_m#*:}; _rs_want=${_rs_r%%:*}; _rs_r=${_rs_r#*:}
      _rs_id=${_rs_r%%:*}; _rs_desc=${_rs_r#*:}
      mkdir -p "$d/rs/t$_rs_n/.github/workflows"
      cp "$_kr"/.github/workflows/*.yml "$d/rs/t$_rs_n/.github/workflows/"
      case "$_rs_n" in
        10) printf '    runs-on: runner=2cpu-linux-x64\n' >> "$d/rs/t10/.github/workflows/golden-path.yml" ;;
        11) : > "$d/rs/t11/.github/runs-on.yml" ;;
        30) awk '/^    runs-on: ubuntu-24.04[ \t]*$/ && !done { done = 1; print "    runs-on: [runs-on, cpu=2]"; next } { print }' "$_kr/.github/workflows/drift-watch.yml" > "$d/rs/t30/.github/workflows/drift-watch.yml" ;;
        31) printf 'jobs:\n  x:\n    runs-on: ${{ vars.kit_ci_runner }}\n' > "$d/rs/t31/.github/workflows/.hidden.yml" ;;
        32) sed 's/^    runs-on: macos-15$/    runs-on: macos-latest/' "$_kr/.github/workflows/boundary-redteam-macos.yml" > "$d/rs/t32/.github/workflows/boundary-redteam-macos.yml" ;;
        33) awk '/^    runs-on: ubuntu-24.04[ \t]*$/ && !done { done = 1; print "    runs-on: macos-15"; next } { print }' "$_kr/.github/workflows/drift-watch.yml" > "$d/rs/t33/.github/workflows/drift-watch.yml" ;;
        34) sed "s/github.event_name == 'workflow_dispatch'/github.event_name == 'pull_request'/" "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW" > "$d/rs/t34/.github/workflows/$KIT_FIXTURE_WORKFLOW" ;;
        36) { cat "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW"; printf '      - run: echo runner=2cpu\n'; } > "$d/rs/t36/.github/workflows/$KIT_FIXTURE_WORKFLOW" ;;
        37) { cat "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW"; printf '      - run: echo ${{ secrets.X }}\n'; } > "$d/rs/t37/.github/workflows/$KIT_FIXTURE_WORKFLOW" ;;
        38) { cat "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW"; printf '      - env:\n          RUNNER: %s\n        run: echo x\n' "$KIT_FIXTURE_EXPR"; } > "$d/rs/t38/.github/workflows/$KIT_FIXTURE_WORKFLOW" ;;
        35) { cat "$_kr/.github/workflows/drift-watch.yml"; printf '    runs-on: %s\n' "$KIT_FIXTURE_EXPR"; } > "$d/rs/t35/.github/workflows/drift-watch.yml" ;;
        52) awk '/^    runs-on: / && index($0, "KIT_CI_RUNNER") && !done { done = 1; print "    runs-on: ubuntu-24.04"; next } { print }' "$_kr/.github/workflows/golden-path.yml" > "$d/rs/t52/.github/workflows/golden-path.yml" ;;
        53) rm -f "$d/rs/t53/.github/workflows/ratification.yml" ;;
        54) sed 's/^    runs-on: macos-15$/    runs-on: ubuntu-24.04/' "$_kr/.github/workflows/$KIT_MACOS_WORKFLOW" > "$d/rs/t54/.github/workflows/$KIT_MACOS_WORKFLOW" ;;
      esac
      if _rs_o=$(check_runner_switch_tree "$d/rs/t$_rs_n" 2>&1); then
        echo "selftest FAIL: $_rs_id — $_rs_desc was NOT caught"; sf=1
      elif _has "$_rs_o" "$_rs_want"; then
        echo "selftest PASS: $_rs_id — $_rs_desc -> RED, naming '$_rs_want'"
      else echo "selftest FAIL: $_rs_id — $_rs_desc reds without naming '$_rs_want': $_rs_o"; sf=1; fi
    done
    # M280-39/40 (SWAS-736): step 3 of the fixture workflow reads UNVERIFIED from the prepush lane's verdict only, never from prose. The two lines that carry the test (the UNV_RE
    # assignment and the grep that reports) are cut out of the REAL workflow and run against inline prepush outputs. M280-39: a clean output that holds the tracker-contract twin's
    # reason note (the word UNVERIFIED in prose) reads clean, and the mutant (the bare grep swapped back in) reads it as UNVERIFIED. M280-40: a real UNVERIFIED result row, and a closing
    # PARITY-CORE: UNVERIFIED line, are each reported from its OWN fixture (u2: the row with a PARITY-CORE: FAIL close; u3: only the closing line), so dropping either half of UNV_RE reds. An empty extraction reads clean and so fails M280-40: the cells are not vacuous.
    _rs_vt=$(sed -n '/^ *UNV_RE=/p; /prepush\.txt"; then res "FAIL the prepush run read UNVERIFIED/p' "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW")
    _rs_unv() {  # <the extracted test lines> <dir holding prepush.txt> -> rc 1 when the test reports UNVERIFIED (the step's exit 1), rc 0 when it reads clean
      env RUNNER_TEMP="$2" sh -c "res() { :; }
$1"
    }
    mkdir -p "$d/rs/u1" "$d/rs/u2" "$d/rs/u3"
    printf '%s\n' '  OK    twin               tracker-contract tracker-contract.sh --conf .kit/credential-free.conf    0s' '#   twin reason: the local argv names a conf that does not exist, so the verdict is UNVERIFIED rc 2 and the run makes no call into the credential library' '# note:  UNVERIFIED  with two spaces each side, mid-line (the ^ anchor keeps it from counting)' 'PARITY-CORE: OK' > "$d/rs/u1/prepush.txt"
    printf '%s\n' '  UNVERIFIED  core-secretscan gitleaks range scan (abc..HEAD)' 'PARITY-CORE: FAIL' > "$d/rs/u2/prepush.txt"
    printf '%s\n' '  OK    twin               loop-state loop-state.sh --head HEAD    1s' 'PARITY-CORE: UNVERIFIED (another heavy arm is running)' > "$d/rs/u3/prepush.txt"
    _rs_mut=$(printf '%s\n' "$_rs_vt" | sed 's/grep -Eq "[$]UNV_RE"/grep -q UNVERIFIED/')
    if ! _has "$_rs_vt" 'UNV_RE=' || ! _has "$_rs_vt" 'then res "FAIL the prepush run read UNVERIFIED'; then
      echo "selftest FAIL: M280-39 — the verdict test (the UNV_RE line and the reporting grep) was not found in $KIT_FIXTURE_WORKFLOW step 3"; sf=1
    elif ! _rs_unv "$_rs_vt" "$d/rs/u1"; then
      echo "selftest FAIL: M280-39 — step 3's verdict test reports UNVERIFIED on a clean output whose reason note holds the word"; sf=1
    elif [ "$_rs_mut" = "$_rs_vt" ]; then
      echo "selftest FAIL: M280-39 — the mutant equals the original (the reporting grep moved)"; sf=1
    elif _rs_unv "$_rs_mut" "$d/rs/u1"; then
      echo "selftest FAIL: M280-39 — the bare grep for UNVERIFIED was NOT caught (it reads the clean output clean)"; sf=1
    else echo "selftest PASS: M280-39 — a clean output with UNVERIFIED in a reason note reads clean, and the bare-grep mutant reports it -> the cell has teeth"; fi
    if _rs_unv "$_rs_vt" "$d/rs/u2"; then
      echo "selftest FAIL: M280-40 — a real UNVERIFIED result row was NOT reported by step 3's verdict test"; sf=1
    elif _rs_unv "$_rs_vt" "$d/rs/u3"; then
      echo "selftest FAIL: M280-40 — a closing PARITY-CORE: UNVERIFIED line was NOT reported by step 3's verdict test"; sf=1
    else echo "selftest PASS: M280-40 — step 3's verdict test reports a real UNVERIFIED result row and a closing PARITY-CORE: UNVERIFIED line"; fi
    # M280-41..45 (SWAS-760): step 3 also grades the slice AS CODE. Three lines are cut out of the REAL workflow (the DOCS_FALSE_LINE assignment, the grep that reports a missing
    # '# docs-only: false', and the grep that reports a missing review-lane structural pass) and run against inline outputs via _rs_unv (rc 1 = the step's exit 1).
    # M280-41: a clean code-slice output (docs-only false, review-lane's structural pass) reads clean. M280-42: a docs-only true output is reported. M280-43: a review-lane output
    # without the structural pass (an N-A) is reported. M280-44/45: the mutants (the docs-only test dropped; the review-lane test dropped) read their red fixture clean, so each test is
    # carried by its own line. An empty extraction reads clean and so fails M280-42/43: the cells are not vacuous.
    _rs_ct=$(sed -n -e '/^ *DOCS_FALSE_LINE=/p' -e '/prepush\.txt"; then res "FAIL the prepush run did not read/p' -e '/review-lane\.txt"; then res "FAIL review-lane --pre-push did not print/p' "$_kr/.github/workflows/$KIT_FIXTURE_WORKFLOW")
    mkdir -p "$d/rs/c1" "$d/rs/c2" "$d/rs/c3"
    printf '%s\n' '# docs-only: false' '  OK    twin               review-lane review-lane.sh --pre-push    1s' 'PARITY-CORE: OK' > "$d/rs/c1/prepush.txt"
    printf '%s\n' 'review-lane: grading head abc (class=ordinary)' 'review-lane: rc=0 (structural pass; the approval is branch protection'"'"'s, not this check'"'"'s)' > "$d/rs/c1/review-lane.txt"
    printf '%s\n' '# docs-only: true' '  OK    twin               review-lane review-lane.sh --pre-push    1s' 'PARITY-CORE: OK' > "$d/rs/c2/prepush.txt"
    cp "$d/rs/c1/review-lane.txt" "$d/rs/c2/review-lane.txt"
    cp "$d/rs/c1/prepush.txt" "$d/rs/c3/prepush.txt"
    printf '%s\n' 'review-lane: N-A — ordinary AND docs-only. The scope cut is the CLASSIFIER'"'"'s, not this gate'"'"'s judgment (design 4.1).' > "$d/rs/c3/review-lane.txt"
    _rs_cd=$(printf '%s\n' "$_rs_ct" | sed '/prepush\.txt"; then res "FAIL the prepush run did not read/d')
    _rs_cr=$(printf '%s\n' "$_rs_ct" | sed '/review-lane\.txt"; then res "FAIL review-lane --pre-push did not print/d')
    if ! _has "$_rs_ct" 'DOCS_FALSE_LINE=' || ! _has "$_rs_ct" 'did not read' || ! _has "$_rs_ct" 'did not print its structural pass'; then
      echo "selftest FAIL: M280-41 — the code-slice tests (DOCS_FALSE_LINE, the docs-only grep, the structural-pass grep) were not all found in $KIT_FIXTURE_WORKFLOW step 3"; sf=1
    elif ! _rs_unv "$_rs_ct" "$d/rs/c1"; then
      echo "selftest FAIL: M280-41 — step 3's code-slice tests report a clean code-slice output (docs-only false, review-lane structural pass)"; sf=1
    else echo "selftest PASS: M280-41 — step 3's code-slice tests read a clean code-slice output (docs-only false, review-lane structural pass) clean"; fi
    if _rs_unv "$_rs_ct" "$d/rs/c2"; then
      echo "selftest FAIL: M280-42 — a '# docs-only: true' prepush output was NOT reported by step 3's code-slice tests"; sf=1
    else echo "selftest PASS: M280-42 — step 3's code-slice tests report a prepush output that reads '# docs-only: true'"; fi
    if _rs_unv "$_rs_ct" "$d/rs/c3"; then
      echo "selftest FAIL: M280-43 — a review-lane output without its structural pass was NOT reported by step 3's code-slice tests"; sf=1
    else echo "selftest PASS: M280-43 — step 3's code-slice tests report a review-lane output without its structural pass"; fi
    if [ "$_rs_cd" = "$_rs_ct" ]; then
      echo "selftest FAIL: M280-44 — the docs-only mutant equals the original (the docs-only grep moved)"; sf=1
    elif ! _rs_unv "$_rs_cd" "$d/rs/c2"; then
      echo "selftest FAIL: M280-44 — the mutant with the docs-only test dropped still reports a docs-only true output (the cell cannot tell)"; sf=1
    else echo "selftest PASS: M280-44 — with the docs-only test dropped a docs-only true output reads clean -> the docs-only line carries that test"; fi
    if [ "$_rs_cr" = "$_rs_ct" ]; then
      echo "selftest FAIL: M280-45 — the review-lane mutant equals the original (the structural-pass grep moved)"; sf=1
    elif ! _rs_unv "$_rs_cr" "$d/rs/c3"; then
      echo "selftest FAIL: M280-45 — the mutant with the structural-pass test dropped still reports an N-A review-lane output (the cell cannot tell)"; sf=1
    else echo "selftest PASS: M280-45 — with the structural-pass test dropped an N-A review-lane output reads clean -> that line carries that test"; fi
    # M280-W: the --own-tree wiring, through the REAL entry point on a kit-marked scratch tree (as GD4): the secret-scan mutant must red there.
    mkdir -p "$d/rs/tw/.github/workflows" "$d/rs/tw/docs" "$d/rs/tw/conformance"
    : > "$d/rs/tw/docs/ROADMAP-KIT.md"
    cp "$_kr"/.github/workflows/*.yml "$d/rs/tw/.github/workflows/"  # SWAS-1423 R1-2: every exception names a workflow that must exist, so the scratch tree carries them all
    cp "$_kr/conformance/gate-dispositions.txt" "$d/rs/tw/conformance/gate-dispositions.txt"
    cp "$_kr/conformance/selftest-hermetic.sh" "$d/rs/tw/conformance/"  # SWAS-460: a kit-marked tree owes the core-face list (CG)
    cp "$_kr/.github/workflows/$KIT_MACOS_WORKFLOW" "$d/rs/tw/.github/workflows/$KIT_MACOS_WORKFLOW"  # SWAS-552: a kit-marked tree owes the on-demand macOS workflow
    cp "$_rs_real" "$d/rs/tw/.github/workflows/ci.yml"
    _ot_case M280-W0 "$d/rs/tw" 0 "OK: ci-gates --own-tree" "the real ci.yml on a kit-marked scratch tree -> green"
    cp "$d/rs/m1.yml" "$d/rs/tw/.github/workflows/ci.yml"
    _ot_case M280-W "$d/rs/tw" 1 "(R3)" "--own-tree reds a kit tree whose ci.yml puts the expression on a named exception"
    # TR8P-1..10 (SWAS-658): the three artifact gates' TR8 assert steps (derived from verify's own run, not a re-run) are cut out of the REAL ci.yml by step name and run against
    # inline fixture trees. In the kit-tree branch ONLY: on an adopter artifact ci.yml is the adopter's own. Design: docs/architecture/2026-11-08-tr8-once-658-design.md.
    # TR8P-1: each block passes where P1-P5 hold. TR8P-2..6: each broken precondition reds, NAMING its own P-number. TR8P-7: the block minus P2 lets the one-commit fixture through (TR8P-3 binds).
    # TR8P-8: the pin over the lane's TR8 code the derivation reads. An empty extraction fails TR8P-1 (never a vacuous pass). TR8P-10: an if:/continue-on-error: AFTER the run block is caught too.
    # Not checked by these cells: a JOB-level (4-space) if:/continue-on-error:. The TR8P list is now 1..10.
    _tr8p_cut() {  # <leg prefix after "TR8 ran clean on the "> [file, default the real ci.yml] -> the step's run block, dedented, on stdout (empty when the step is not found)
      _tp_cf=${2:-$_rs_real}
      awk -v pre="      - name: TR8 ran clean on the $1" '
        st == 0 && index($0, pre) == 1 { st = 1; next }
        st == 2 && !/^          / && !/^[ \t]*$/ { st = 3 }
        (st == 1 || st == 3) && /^        (if|continue-on-error):/ { print "TR8P-STEP-HAS-CONDITION"; next }
        st == 1 && $0 == "        run: |" { st = 2; next }
        st == 1 && /^      - / { exit }
        st == 2 && /^          / { print substr($0, 11); next }
        st == 2 && /^[ \t]*$/ { print ""; next }
        st == 3 && /^      - / { exit }
        st == 3 && !/^      / && !/^[ \t]*$/ { exit }
      ' "$_tp_cf"
    }
    _tr8p_leg() {  # <art|gl|bf> -> that job's artifact dir, kept verify file and CI-file kind
      case "$1" in
        art) _tp_dir=adopter; _tp_vf=verify-artifact.txt; _tp_kind=github ;;
        gl)  _tp_dir=adopter-gl; _tp_vf=verify-gl.txt; _tp_kind=gitlab ;;
        *)   _tp_dir=adopter-bf; _tp_vf=verify-bf.txt; _tp_kind=github ;;
      esac
    }
    _tr8p_blk() { case "$1" in art) printf '%s\n' "$_tp_ba" ;; gl) printf '%s\n' "$_tp_bg" ;; *) printf '%s\n' "$_tp_bb" ;; esac; }
    _tr8p_row() {  # <root> <PASS|FAIL|N-A|none> -> the kept verify file, in verify's own row format, with a look-alike decoy row
      { printf '  %-9s %-18s %s\n' '[control]' verify-enforced-wired PASS
        printf '  %-9s %-18s %s\n' '[control]' prepush-lanes PASS
        [ "$2" = none ] || printf '  %-9s %-18s %s\n' '[control]' prepush-lane "$2"
        # FAIL also holds an indented PASS look-alike (verify's emit_diag prints child lines indented 6): the anchored P5 regex must ignore it
        [ "$2" != FAIL ] || printf '      %s\n' "$(printf '  %-9s %-18s %s' '[control]' prepush-lane PASS)"
      } > "$1/$_tp_vf"
    }
    _tr8p_mk() {  # <root> <key> <commits> -> a git fixture of the artifact where P1-P5 hold (one or two commits)
      _tr8p_leg "$2"; _tp_a="$1/$_tp_dir"
      mkdir -p "$_tp_a/conformance"
      for _tp_f in agent-autonomy citation-live prepush-lane; do : > "$_tp_a/conformance/$_tp_f.sh"; done
      if [ "$_tp_kind" = github ]; then mkdir -p "$_tp_a/.github/workflows"; : > "$_tp_a/.github/workflows/ci.yml"; fi
      _tr8p_row "$1" PASS
      ( cd "$_tp_a" || exit 1
        unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
        GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
        git init -q && git add -A && git -c user.name=tr8p -c user.email=tr8p@fixture -c commit.gpgsign=false commit -q -m one
        [ "$3" -lt 2 ] || git -c user.name=tr8p -c user.email=tr8p@fixture -c commit.gpgsign=false commit -q --allow-empty -m two
      ) >/dev/null 2>&1
    }
    _tr8p_one() {  # <key> <mutation|good> [block override] -> _tp_rc and _tp_out of the block run on that fixture
      _tp_c=2; [ "$2" != onecommit ] || _tp_c=1
      _tp_root="$d/tr8p/$1-$2$$"; rm -rf "$_tp_root"; mkdir -p "$_tp_root"
      _tr8p_mk "$_tp_root" "$1" "$_tp_c"
      case "$2" in
        nokit) rm -f "$_tp_a/conformance/citation-live.sh" ;;
        ciwrong) if [ "$_tp_kind" = github ]; then rm -f "$_tp_a/.github/workflows/ci.yml"; else mkdir -p "$_tp_a/.github/workflows"; : > "$_tp_a/.github/workflows/ci.yml"; fi ;;
        kitmark) mkdir -p "$_tp_a/docs"; : > "$_tp_a/docs/ROADMAP-KIT.md" ;;
        kitmark2) mkdir -p "$_tp_a/.github/workflows"; : > "$_tp_a/.github/workflows/golden-path.yml" ;;
        rowfail) _tr8p_row "$_tp_root" FAIL ;;
        rowna) _tr8p_row "$_tp_root" N-A ;;
        rownone) _tr8p_row "$_tp_root" none ;;
      esac
      _tp_b=${3:-$(_tr8p_blk "$1")}
      if _tp_out=$(env RUNNER_TEMP="$_tp_root" SHAPE=fixture GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 sh -c "unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; $_tp_b" 2>&1); then _tp_rc=0; else _tp_rc=$?; fi
    }
    _tr8p_red() {  # <id> <what> <P-number named> <mutation...> -> PASS when every job's block reds on every mutation, naming that P-number
      _tp_id=$1; _tp_what=$2; _tp_want=$3; shift 3; _tp_bad=""
      for _tp_m in "$@"; do
        for _tp_k in art gl bf; do
          _tr8p_one "$_tp_k" "$_tp_m"
          if [ "$_tp_rc" -eq 0 ] || ! _has "$_tp_out" "TR8 precondition $_tp_want"; then _tp_bad="$_tp_bad $_tp_k/$_tp_m(rc=$_tp_rc)"; fi
        done
      done
      if [ -z "$_tp_bad" ]; then echo "selftest PASS: $_tp_id — $_tp_what -> RED in all three TR8 assert steps, naming 'TR8 precondition $_tp_want'"
      else echo "selftest FAIL: $_tp_id — $_tp_what was NOT caught (or not named $_tp_want) by:$_tp_bad"; sf=1; fi
    }
    _tr8p_cells() {
      mkdir -p "$d/tr8p"
      _tp_ba=$(_tr8p_cut 'artifact '); _tp_bg=$(_tr8p_cut 'GitLab artifact '); _tp_bb=$(_tr8p_cut 'brownfield artifact ')
      _tp_bad=""
      for _tp_b in "$_tp_ba" "$_tp_bg" "$_tp_bb"; do
        for _tp_p in P1 P2 P3 P4 P5; do _has "$_tp_b" "TR8 precondition $_tp_p" || _tp_bad="$_tp_bad $_tp_p"; done
        _has "$_tp_b" 'OK: TR8 ran clean' || _tp_bad="$_tp_bad OK-line"
        ! _has "$_tp_b" 'TR8P-STEP-HAS-CONDITION' || _tp_bad="$_tp_bad TR8P-STEP-HAS-CONDITION(an if: or continue-on-error: on a TR8 assert step would make it advisory)"
      done
      if [ -n "$_tp_bad" ]; then
        echo "selftest FAIL: TR8P-1 — a TR8 assert step was not found in ci.yml, or lacks a precondition, or carries a condition (missing/found:$_tp_bad)"; sf=1
      else
        _tp_bad=""
        for _tp_k in art gl bf; do _tr8p_one "$_tp_k" good; if [ "$_tp_rc" -ne 0 ]; then _tp_bad="$_tp_bad $_tp_k(rc=$_tp_rc: $_tp_out)"; fi; done
        if [ -z "$_tp_bad" ]; then echo "selftest PASS: TR8P-1 — all three TR8 assert steps pass on a fixture where P1-P5 hold"
        else echo "selftest FAIL: TR8P-1 — a TR8 assert step reds a fixture where P1-P5 hold:$_tp_bad"; sf=1; fi
        _tr8p_red TR8P-2 "a missing kit file (P1)" P1 nokit
        _tr8p_red TR8P-3 "a one-commit artifact (P2)" P2 onecommit
        _tr8p_red TR8P-4 "the wrong CI-file state for the job (P3)" P3 ciwrong
        _tr8p_red TR8P-5 "a kit marker, ROADMAP-KIT.md or golden-path.yml (P4)" P4 kitmark kitmark2
        _tr8p_red TR8P-6 "verify's prepush-lane row reading FAIL, N-A or absent (P5)" P5 rowfail rowna rownone
        _tp_mut=$(printf '%s\n' "$(_tr8p_blk art)" | sed '/TR8 precondition P2/d')
        _tr8p_one art onecommit; _tp_r1=$_tp_rc
        _tr8p_one art onecommit "$_tp_mut"; _tp_r2=$_tp_rc
        if [ "$_tp_mut" = "$(_tr8p_blk art)" ]; then echo "selftest FAIL: TR8P-7 — the mutant equals the original (the P2 line moved)"; sf=1
        elif [ "$_tp_r1" -ne 0 ] && [ "$_tp_r2" -eq 0 ]; then echo "selftest PASS: TR8P-7 — with the P2 line deleted the one-commit fixture passes (rc 0) where the real block reds -> TR8P-3 binds to that line"
        else echo "selftest FAIL: TR8P-7 — the P2 mutant does not differ from the real block on the one-commit fixture (real rc $_tp_r1, mutant rc $_tp_r2)"; sf=1; fi
        # TR8P-9: the P1 line of each block holds no invocation (the census exclude rows account that line as a bare test)
        _tp_bad=""
        for _tp_b in "$_tp_ba" "$_tp_bg" "$_tp_bb"; do
          _tp_p1=$(printf '%s\n' "$_tp_b" | grep -F '[ -f conformance/agent-autonomy.sh ]' || :)
          if [ -z "$_tp_p1" ]; then _tp_bad="$_tp_bad (no-P1-line)"
          elif _has "$_tp_p1" 'sh conformance/'; then _tp_bad="$_tp_bad (invocation-on-P1-line)"; fi
        done
        if [ -z "$_tp_bad" ]; then echo "selftest PASS: TR8P-9 — the P1 line of each TR8 assert step holds no 'sh conformance/' invocation"
        else echo "selftest FAIL: TR8P-9 — a TR8 assert step's P1 line is missing or hides an invocation:$_tp_bad"; sf=1; fi
        # TR8P-10: a continue-on-error: placed AFTER the run block (still the same step) is detected; the real file carries none
        _tp_cp="$d/tr8p/ci-after-run.yml"
        if awk '
          a == 0 && index($0, "      - name: TR8 ran clean on the artifact ") == 1 { a = 1 }
          a == 1 && $0 == "        run: |" { a = 2; print; next }
          a == 2 && !/^          / && !/^[ \t]*$/ { print "        continue-on-error: true"; a = 3 }
          { print }
          END { exit (a == 3 ? 0 : 1) }
        ' "$_rs_real" > "$_tp_cp"; then
          _tp_cx=$(_tr8p_cut 'artifact ' "$_tp_cp"); _tp_cr=$(_tr8p_cut 'artifact ')
          if ! _has "$_tp_cx" 'TR8P-STEP-HAS-CONDITION'; then echo "selftest FAIL: TR8P-10 — a continue-on-error: after the artifact TR8 step's run block was NOT detected"; sf=1
          elif _has "$_tp_cr" 'TR8P-STEP-HAS-CONDITION'; then echo "selftest FAIL: TR8P-10 — the real ci.yml's artifact TR8 step reads as carrying a condition"; sf=1
          else echo "selftest PASS: TR8P-10 — a continue-on-error: inserted after the run block is detected (and the real file carries none)"; fi
        else echo "selftest FAIL: TR8P-10 — the insertion point after the artifact TR8 step's run block was not found in ci.yml"; sf=1; fi
      fi
      _tr8p_pin
    }
    # TR8P-8: the derivation reads selftest_touched_replay up to its rc-0 sfx, off_kit, tr8_clone, tr8_commit, tr8_gate and tr8_noci, and the roster running touched_replay. A cksum of those lines is pinned; any edit
    # (an added early return included) reds this cell and sends the editor to design section 2, which says what the derivation needs. Bumping the pin is that deliberate edit.
    # PIN: the measured cksum (crc-size) of those lines at SWAS-658's build; the FAIL line prints the new value when they change.
    # SWAS-903 (SWAS-909 narrow part): selftest_touched_replay now plans in a fixture clone of the real tree (tr8_clone, tr8_commit; the base is a sha of the fixture's own commit), so the lane's
    # last real commit no longer decides the plan. Design section 2 re-read: P1 (three kit files) and P3 (CI file) are unchanged; the old HEAD~1 branch (P2) is gone from TR8, and the one new early
    # exit (the clone cannot be built) is a FAIL with SF=1, never an N/A pass, so the derived proof gains no vacuous branch. The region is 1744 bytes (was 1285): the clone lines.
    # SWAS-909 (R6-2 of SWAS-903): tr8_clone and tr8_commit build the tree TR8 plans, so they join the region (design section 2's honest-ceiling list re-read: they give the fixture its meaning, as
    # off_kit, tr8_gate and tr8_noci give P3 and P4 theirs). The region is 2018 bytes (was 1744): the two one-line helpers.
    _TR8P_PIN=2191946852-2018
    _tr8p_pin() {
      _tp_src="$_kr/conformance/prepush-lane.sh"
      _tp_got=$(awk '
        /^off_kit\(\) / { print }
        /^tr8_clone\(\) / { print }
        /^tr8_commit\(\) / { print }
        /^tr8_gate\(\) \{$/ { g = 1 }
        /^tr8_noci\(\) \{$/ { g = 1 }
        g { print }
        g && /^\}$/ { g = 0 }
        /^selftest_touched_replay\(\) \{$/ { t = 1 }
        t { print }
        t && index($0, "sfx \"TR8: the plan on the real tree is rc 0\"") { t = 0 }
      ' "$_tp_src" | cksum | awk '{ print $1 "-" $2 }')
      _tp_ro=$(sed -n "s/^ST_G_[a-z0-9]*='\\(.*\\)'\$/ \\1 /p" "$_tp_src")   # SWAS-871: the roster is the committed group table (ST_G_<g> lines), no longer one list: every group's legs, space-padded
      case "$_tp_got" in
        ''|*-0) echo "selftest FAIL: TR8P-8 — the pin extraction found no TR8 lines in conformance/prepush-lane.sh (measured $_tp_got)"; sf=1 ;;
        *) if ! _has "$_tp_ro" ' touched_replay '; then echo "selftest FAIL: TR8P-8 — the selftest roster no longer runs touched_replay, so verify's prepush-lane PASS would not cover TR8"; sf=1
           elif [ "$_tp_got" != "$_TR8P_PIN" ]; then echo "selftest FAIL: TR8P-8 — the lane's TR8 code the derivation reads changed (measured cksum $_tp_got, pinned $_TR8P_PIN): re-read design 2026-11-08-tr8-once-658 section 2, then bump _TR8P_PIN"; sf=1
           else echo "selftest PASS: TR8P-8 — the TR8 code the derived proof reads (selftest_touched_replay to its rc-0 sfx, off_kit, tr8_clone, tr8_commit, tr8_gate, tr8_noci) matches the pin, and the roster runs touched_replay"; fi ;;
      esac
    }
    _tr8p_cells
    # AGSJ-1..9 (SWAS-837, S1 of SWAS-857; plan docs/plans/2026-11-12-artifact-gate-shard-837-plan.md, design 2026-11-12-ci-affected-set-design.md section 2.4 and errata E3, review M6): each artifact
    # family (artifact-gate, artifact-gate-gitlab, artifact-gate-brownfield) runs verify --require as four row shards (<family>-shard, rows by ordinal mod 4) and a JOIN (the family's own job key, so
    # the check names do not change) that rebuilds the same tree, runs verify --merge over the four records and then every assertion the serial run had (M6), now on the merged output. The cells are cut out of
    # the REAL ci.yml, in the kit-tree branch ONLY (on an adopter artifact ci.yml is the adopter's own).
    # AGSJ-1: structure, for all three families, with temp-copy mutants. AGSJ-2..6: the join's merge-and-assert step cut out of ci.yml and run on a fixture tree whose verify.sh is a stand-in that refuses unless it is
    # handed four records: a good output passes, and a missing Summary, an unparseable n/a, a --kitself row, fewer than 50 registry rows and n/a = 0 each red. AGSJ-7: the row-floor test removed lets the
    # fewrows fixture through (so AGSJ-6 binds to that line). AGSJ-8: one shard record dropped reds the join, and removing the exit-status line and the whole M6 tail TOGETHER lets it through (each alone still reds,
    # so the join has two guards). AGSJ-9: the readers of the artifact job keys (aggregator and TW1, gate-shape, runner switch, shellcheck pin, sbom parity) still read the new graph.
    # The date pin: every shard and join runs incept with --date from the checked-out commit and commits with fixed dates, so every leg holds the same HEAD (incept.sh:829 stamps today's date otherwise).
    _agsj_blk() {  # <job> [ci.yml] -> that job's lines, its header to the next job key (comments kept)
      awk -v job="$1" 'BEGIN { hdr = "^  " job ":[ \t]*(#.*)?$" } $0 ~ hdr { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { j = 0 } j { print }' "${2:-$_rs_real}"
    }
    _agsj_code() {  # stdin -> the lines without whole-line comments and without a trailing ` #` comment
      grep -v '^[[:space:]]*#' | sed 's/[[:space:]]#.*$//' || :
    }
    _agsj_n() { printf '%s\n' "$1" | grep -cF -- "$2" || :; }   # <text> <fixed string> -> the number of lines holding it
    _agsj_fam() {  # <art|gl|bf> -> the family's join key, shard key, shard directory, adopter directory, artifact name stem, step-name prefixes
      case "$1" in
        art) _ag_join=artifact-gate; _ag_shard=artifact-gate-shard; _ag_dir=ag-shards; _ag_ad=adopter
             _ag_stem='artifact-gate-${{ matrix.stack }}-${{ matrix.archetype }}-shard'; _ag_ex='Export the kit UNPRUNED'; _ag_in='Incept the export'
             _ag_m6="The adopter's OWN conformance must be green ON THE ARTIFACT" ;;
        gl)  _ag_join=artifact-gate-gitlab; _ag_shard=artifact-gate-gitlab-shard; _ag_dir=ag-gl-shards; _ag_ad=adopter-gl
             _ag_stem=artifact-gate-gitlab-shard; _ag_ex='Export the kit UNPRUNED'; _ag_in='Incept the export with --ci gitlab'
             _ag_m6="The adopter's OWN conformance must be green ON THE GITLAB ARTIFACT" ;;
        *)   _ag_join=artifact-gate-brownfield; _ag_shard=artifact-gate-brownfield-shard; _ag_dir=ag-bf-shards; _ag_ad=adopter-bf
             _ag_stem=artifact-gate-brownfield-shard; _ag_ex='Export the kit UNPRUNED, then seed'; _ag_in='Incept'
             _ag_m6="The adopter's OWN full conformance must be green ON THE BROWNFIELD ARTIFACT" ;;
      esac
    }
    _agsj_run() {  # <job block> <step name prefix> -> that step's run: text (a block scalar dedented 10 columns, or the one-line value)
      printf '%s\n' "$1" | awk -v pre="      - name: $2" '
        st == 0 && index($0, pre) == 1 { st = 1; next }
        st == 1 && /^      - / { exit }
        st == 1 && $0 == "        run: |" { st = 2; next }
        st == 1 && /^        run: / { v = $0; sub(/^        run: /, "", v); print v; exit }
        st == 2 && /^          / { print substr($0, 11); next }
        st == 2 && /^[ \t]*$/ { print ""; next }
        st == 2 { exit }'
    }
    _agsj_struct() {  # <ci.yml> -> one line per structural break of the three families (none when sound)
      for _ag_k in art gl bf; do
        _agsj_fam "$_ag_k"
        _ag_jb=$(_agsj_blk "$_ag_join" "$1"); _ag_sb=$(_agsj_blk "$_ag_shard" "$1")
        if [ -z "$_ag_jb" ] || [ -z "$_ag_sb" ]; then echo "$_ag_k: the join $_ag_join or its shard job $_ag_shard is missing"; continue; fi
        _ag_jc=$(printf '%s\n' "$_ag_jb" | _agsj_code); _ag_sc=$(printf '%s\n' "$_ag_sb" | _agsj_code)
        _has "$_ag_jc" "$(printf '\n    needs:\n      - changes\n      - %s' "$_ag_shard")" || echo "$_ag_k: the join's needs: is not the block list changes, $_ag_shard"
        _has "$_ag_sc" "        shard: [1, 2, 3, 4]" || echo "$_ag_k: the shard matrix is not exactly shard: [1, 2, 3, 4]"
        [ "$(_agsj_n "$_ag_sc" 'shard: [')" = 1 ] || echo "$_ag_k: the shard job carries a second shard list"
        _ag_vn=$(_agsj_n "$_ag_sc" 'conformance/verify.sh --require'); _ag_vg=$(_agsj_n "$_ag_sc" 'conformance/verify.sh --require --shard "$SHARD/4" --output-file')
        if [ "$_ag_vn" -lt 1 ] || [ "$_ag_vn" != "$_ag_vg" ]; then echo "$_ag_k: every verify --require line of the shard job must be --shard \"\$SHARD/4\" --output-file (found $_ag_vn, of which $_ag_vg are)"; fi
        [ "$(_agsj_n "$_ag_jc" 'conformance/verify.sh --require')" = 0 ] || echo "$_ag_k: the join still runs a bare verify --require"
        printf '%s\n' "$_ag_jc" | grep -F 'conformance/verify.sh --merge' | grep -Fq -- "\"\$RUNNER_TEMP\"/$_ag_dir/*.rec" || echo "$_ag_k: the join does not run verify --merge over its own $_ag_dir/*.rec"
        _ag_up=$(printf '%s\n' "$_ag_sc" | awk '
          function endstep() { if (up) { n++; if (alw && nof) ok++ } up = 0; alw = 0; nof = 0 }
          /^      - / { endstep() }
          /^ +(- )?uses: actions\/upload-artifact@/ { up = 1 }
          /^        if: always\(\)[ \t]*$/ { alw = 1 }
          /^          if-no-files-found: error[ \t]*$/ { nof = 1 }
          END { endstep(); print ((n >= 1 && n == ok) ? "ok" : "bad") }')
        [ "$_ag_up" = ok ] || echo "$_ag_k: the shard's upload step must carry if: always() and if-no-files-found: error (a dropped record must red the join, never go unseen)"
        _ag_if=$(printf '%s\n' "$_ag_jc" | grep -E '^    if:' | sed -n 1p)
        _has "$_ag_if" "if: \${{ !cancelled() && needs.changes.result == 'success' &&" || echo "$_ag_k: the join's if: must begin \${{ !cancelled() && needs.changes.result == 'success' && (a failed shard must red the join by name, not skip it)"
        for _ag_b in "$_ag_sc" "$_ag_jc"; do
          [ "$(_agsj_n "$_ag_b" 'scripts/incept.sh --noninteractive')" = 1 ] || echo "$_ag_k: a shard or join job does not run exactly one incept"
          [ "$(_agsj_n "$_ag_b" '--date "$kit_date"')" = 1 ] || echo "$_ag_k: every incept call must carry --date \"\$kit_date\" (the same stamped date on every leg)"
          [ "$(_agsj_n "$_ag_b" 'kit_date=$(TZ=UTC git -C "$GITHUB_WORKSPACE" log -1 --date=format-local:%Y-%m-%d --format=%cd)')" = 1 ] || echo "$_ag_k: kit_date must be the checked-out commit's UTC committer date, once per job"
          [ "$(_agsj_n "$_ag_b" 'kit_ts=$(TZ=UTC git -C "$GITHUB_WORKSPACE" log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd)')" = 1 ] || echo "$_ag_k: kit_ts must be the checked-out commit's UTC committer time, once per job"
          [ "$(_agsj_n "$_ag_b" 'export GIT_AUTHOR_DATE="$kit_ts" GIT_COMMITTER_DATE="$kit_ts"')" = 1 ] || echo "$_ag_k: the baseline commits need fixed commit dates from kit_ts, once per job (one HEAD on every leg)"
        done
        if [ "$_ag_k" = art ]; then
          [ "$(_agsj_n "$_ag_sc" 'stack: python')" = 4 ] || echo "$_ag_k: the shard matrix must list exactly four stack: python include entries"
          [ "$(printf '%s\n' "$_ag_sc" | awk '/^ +- stack: python$/ { p = 1; next } p && /^ +shard: [0-9]+$/ { s = s $2; p = 0 } END { print s }')" = 1234 ] || echo "$_ag_k: the python include entries must carry shard 1, 2, 3 and 4 in order"
        fi
        for _ag_s in "$_ag_ex" "$_ag_in"; do
          _ag_x=$(_agsj_run "$_ag_sb" "$_ag_s"); _ag_y=$(_agsj_run "$_ag_jb" "$_ag_s")
          if [ -z "$_ag_x" ] || [ "$_ag_x" != "$_ag_y" ]; then echo "$_ag_k: the step '$_ag_s' differs from the join's (or is missing): the shard and the join must build one tree"; fi
        done
        _has "$_ag_sc" "name: $_ag_stem-\${{ matrix.shard }}" || echo "$_ag_k: the shard's upload is not named $_ag_stem-<shard>"
        _has "$_ag_jc" "pattern: $_ag_stem-*" || echo "$_ag_k: the join does not download pattern $_ag_stem-*"
        _has "$_ag_jc" "path: \${{ runner.temp }}/$_ag_dir" || echo "$_ag_k: the join does not download into $_ag_dir"
      done
    }
    _agsj_mut() {  # <id> <what> <mutated ci.yml> <needle> -> PASS when AGSJ-1's reader reds the mutant naming the needle
      if cmp -s "$_rs_real" "$3"; then echo "selftest FAIL: $1 — the mutant equals the original (the line it edits moved)"; sf=1; return 0; fi
      _ag_mo=$(_agsj_struct "$3")
      if [ -z "$_ag_mo" ]; then echo "selftest FAIL: $1 — $2 was NOT caught by AGSJ-1"; sf=1
      elif _has "$_ag_mo" "$4"; then echo "selftest PASS: $1 — $2 -> RED, naming '$4'"
      else echo "selftest FAIL: $1 — $2 reds without naming '$4': $_ag_mo"; sf=1; fi
    }
    _ag_seq=0
    _agsj_fx() {  # <art|gl|bf> <good|nosummary|badna|zerona|kitself|fewrows|rowsfile|missing> -> a fixture root in _ag_root: the incepted-tree directory with a stand-in verify.sh, and the shard directory with four records (three for missing)
      _agsj_fam "$1"
      _ag_seq=$((_ag_seq + 1)); _ag_root="$d/agsj/fx$_ag_seq"
      mkdir -p "$_ag_root/$_ag_ad/conformance" "$_ag_root/$_ag_dir"
      _ag_vf="$_ag_root/$_ag_ad/conformance/verify.sh"
      printf '%s\n' '#!/bin/sh' \
        '[ "${1:-}" = "--merge" ] || { echo "stub: not a merge" >&2; exit 2; }' \
        'n=0' \
        'for a in "$@"; do' \
        '  case "$a" in' \
        '    *.rec) n=$((n + 1)); [ -f "$a" ] || { echo "verify --merge: REFUSED (no record at $a)"; exit 1; } ;;' \
        '  esac' \
        'done' \
        '[ "$n" -eq 4 ] || { echo "verify --merge: REFUSED (missing coordinate(s): $n record(s) given, M is 4)"; exit 1; }' \
        'mode=$(cat "$RUNNER_TEMP/mode")' \
        'echo "Conformance verification (honest aggregate)"' \
        'echo "  [control] prepush-lane PASS"' \
        'case "$mode" in' \
        '  nosummary) : ;;' \
        '  badna) echo "Summary: 70 controls · x n/a · 0 failed" ;;' \
        '  zerona) echo "Summary: 70 controls · 0 n/a · 0 failed" ;;' \
        '  *) echo "Summary: 70 controls · 3 n/a · 0 failed" ;;' \
        'esac' \
        'echo "RESULT: OK"' \
        'exit 0' > "$_ag_vf"
      _ag_rows=60; [ "$2" != fewrows ] || _ag_rows=10
      _ag_i=0
      while [ "$_ag_i" -lt "$_ag_rows" ]; do _ag_i=$((_ag_i + 1)); printf 'check control row%s sh x\n' "$_ag_i"; done >> "$_ag_vf"
      [ "$2" != kitself ] || printf 'check control leak --kitself sh x\n' >> "$_ag_vf"
      [ "$2" != rowsfile ] || : > "$_ag_root/$_ag_ad/conformance/verify-kitself.rows"
      printf '%s\n' "$2" > "$_ag_root/mode"
      _ag_nrec=4; [ "$2" != missing ] || _ag_nrec=3
      _ag_i=0
      while [ "$_ag_i" -lt "$_ag_nrec" ]; do _ag_i=$((_ag_i + 1)); : > "$_ag_root/$_ag_dir/shard-$_ag_i.rec"; done
    }
    _agsj_m6() { _agsj_fam "$1"; _ag_m6b=$(_agsj_run "$(_agsj_blk "$_ag_join")" "$_ag_m6"); }   # <art|gl|bf> -> _ag_m6b: that join's merge-and-assert step, cut out of the real ci.yml
    _agsj_exec() {  # <fixture root> <block text> -> _ag_rc and _ag_out of the block run in that fixture
      if _ag_out=$(env RUNNER_TEMP="$1" KIT_GUARD_BATTERY_REF=/nonexistent KIT_GUARD_BATTERY_VARIANTS=none sh -e -c "$2" 2>&1); then _ag_rc=0; else _ag_rc=$?; fi
    }
    _agsj_red() {  # <id> <what> <fixture variant> <needle> -> PASS when every family's join step reds that fixture, naming the needle
      _ag_bad=""
      for _ag_k in art gl bf; do
        _agsj_m6 "$_ag_k"; _agsj_fx "$_ag_k" "$3"; _agsj_exec "$_ag_root" "$_ag_m6b"
        if [ -z "$_ag_m6b" ] || [ "$_ag_rc" -eq 0 ] || ! _has "$_ag_out" "$4"; then _ag_bad="$_ag_bad $_ag_k(rc=$_ag_rc)"; fi
      done
      if [ -z "$_ag_bad" ]; then echo "selftest PASS: $1 — $2 -> RED in all three join steps, naming '$4'"
      else echo "selftest FAIL: $1 — $2 was NOT caught (or not named '$4') by:$_ag_bad"; sf=1; fi
    }
    _agsj_cells() {
      mkdir -p "$d/agsj"
      _ag_o=$(_agsj_struct "$_rs_real")
      if [ -n "$_ag_o" ]; then
        echo "selftest FAIL: AGSJ-1 — the real ci.yml breaks the artifact shard shape:"; printf '%s\n' "$_ag_o"; sf=1
      else
        echo "selftest PASS: AGSJ-1 — all three artifact families are four row shards plus a join: the join needs its shard job, the matrix is exactly [1, 2, 3, 4], every verify line is --shard i/4 --output-file, the upload is if: always() with if-no-files-found: error, the join runs under !cancelled() behind the changes result, merges its own directory, and shard and join build one tree (same export and incept steps, one pinned date, fixed commit dates)"
        sed 's/shard: \[1, 2, 3, 4\]/shard: [1, 2, 3]/' "$_rs_real" > "$d/agsj/m1.yml"
        _agsj_mut AGSJ-1a "a shard list of three" "$d/agsj/m1.yml" "shard matrix is not exactly"
        sed 's/^\(    if: \${{\) !cancelled() && /\1 /' "$_rs_real" > "$d/agsj/m2.yml"
        _agsj_mut AGSJ-1b "a join if: without !cancelled()" "$d/agsj/m2.yml" "if: must begin"
        sed 's/^\( *if-no-files-found:\) error/\1 warn/' "$_rs_real" > "$d/agsj/m3.yml"
        _agsj_mut AGSJ-1c "if-no-files-found: warn on the shard upload" "$d/agsj/m3.yml" "upload step must carry"
        sed 's#sh conformance/verify.sh --merge --timing-file "$RUNNER_TEMP/ag-row-times.tsv" "$RUNNER_TEMP"/ag-shards/\*.rec#sh conformance/verify.sh --require#' "$_rs_real" > "$d/agsj/m4.yml"
        _agsj_mut AGSJ-1d "a bare verify --require restored in the artifact-gate join" "$d/agsj/m4.yml" "still runs a bare verify --require"
        sed '/^      - artifact-gate-shard$/d' "$_rs_real" > "$d/agsj/m5.yml"
        _agsj_mut AGSJ-1e "the shard job dropped from the join's needs:" "$d/agsj/m5.yml" "needs: is not the block list"
        awk '!dd && index($0, " --date \"$kit_date\"") { sub(/ --date "\$kit_date"/, ""); dd = 1 } { print }' "$_rs_real" > "$d/agsj/m6.yml"
        _agsj_mut AGSJ-1f "one leg's incept without --date" "$d/agsj/m6.yml" "every incept call must carry --date"
        awk '!dd && index($0, "--name ArtifactGate --intent-owner") { sub(/ArtifactGate/, "ArtifactGateX"); dd = 1 } { print }' "$_rs_real" > "$d/agsj/m7.yml"
        _agsj_mut AGSJ-1g "the shard's incept step edited away from the join's" "$d/agsj/m7.yml" "differs from the join's"
        awk '!dd && index($0, "export GIT_AUTHOR_DATE=") { dd = 1; next } { print }' "$_rs_real" > "$d/agsj/m8.yml"
        _agsj_mut AGSJ-1h "one leg's baseline commits without fixed dates" "$d/agsj/m8.yml" "fixed commit dates"
        awk '!dd && /^          - stack: python$/ { dd = 1; skip = 3 } skip > 0 { skip--; next } { print }' "$_rs_real" > "$d/agsj/m9.yml"
        _agsj_mut AGSJ-1i "one python include entry dropped from the shard matrix" "$d/agsj/m9.yml" "exactly four stack: python"
      fi
      # AGSJ-2: a good merged output passes in every family. An empty cut fails here (never a vacuous pass).
      _ag_bad=""
      for _ag_k in art gl bf; do
        _agsj_m6 "$_ag_k"; _agsj_fx "$_ag_k" good; _agsj_exec "$_ag_root" "$_ag_m6b"
        if [ -z "$_ag_m6b" ] || [ "$_ag_rc" -ne 0 ] || ! _has "$_ag_out" "three-outcome render asserted"; then _ag_bad="$_ag_bad $_ag_k(rc=$_ag_rc: $_ag_out)"; fi
      done
      if [ -z "$_ag_bad" ]; then echo "selftest PASS: AGSJ-2 — each join's merge-and-assert step passes a good merged output (four records, a Summary, n/a 3, 60 registry rows, no --kitself row)"
      else echo "selftest FAIL: AGSJ-2 — a join's merge-and-assert step was not found, or reds a good merged output:$_ag_bad"; sf=1; fi
      _agsj_red AGSJ-3 "a merged output with no ^Summary: line" nosummary "no ^Summary: line"
      _agsj_red AGSJ-4 "a Summary line with an unparseable n/a field" badna "no parseable n/a field"
      _agsj_red AGSJ-5 "a --kitself row in the tree's verify.sh" kitself "--kitself row(s)"
      _agsj_red AGSJ-6 "fewer than 50 registry rows (the implausibility floor)" fewrows "registry-row floor derived as"
      _agsj_red AGSJ-6b "n/a = 0 (the classifier died)" zerona "n/a=0"
      _agsj_red AGSJ-6c "conformance/verify-kitself.rows present in the artifact" rowsfile "verify-kitself.rows is present"
      # AGSJ-7: the row-floor test removed lets the fewrows fixture through, so AGSJ-6 is carried by that line.
      _ag_bad=""
      for _ag_k in art gl bf; do
        _agsj_m6 "$_ag_k"
        _ag_mut=$(printf '%s\n' "$_ag_m6b" | sed 's/\[ "\$rows" -ge 50 \]/true/')
        _agsj_fx "$_ag_k" fewrows; _agsj_exec "$_ag_root" "$_ag_mut"
        if [ -z "$_ag_m6b" ] || [ "$_ag_mut" = "$_ag_m6b" ] || [ "$_ag_rc" -ne 0 ]; then _ag_bad="$_ag_bad $_ag_k(rc=$_ag_rc)"; fi
      done
      if [ -z "$_ag_bad" ]; then echo "selftest PASS: AGSJ-7 — with the row-floor test removed the fewrows fixture passes (rc 0) where the real step reds -> AGSJ-6 binds to that line"
      else echo "selftest FAIL: AGSJ-7 — the row-floor mutant did not differ from the real step on the fewrows fixture:$_ag_bad"; sf=1; fi
      # AGSJ-8: one shard record dropped. The real step reds, naming the merge's refusal. The exit-status line removed alone, and the M6 tail removed alone, still red (two guards); both removed together let it through.
      _ag_bad=""
      for _ag_k in art gl bf; do
        _agsj_m6 "$_ag_k"
        _ag_ma=$(printf '%s\n' "$_ag_m6b" | sed '/^\[ "\$rc" -eq 0 \] ||/d')
        _ag_mb=$(printf '%s\n' "$_ag_m6b" | sed '/^sm=\$(grep/,$d')
        _ag_mc=$(printf '%s\n' "$_ag_mb" | sed '/^\[ "\$rc" -eq 0 \] ||/d')
        if [ -z "$_ag_m6b" ] || [ "$_ag_ma" = "$_ag_m6b" ] || [ "$_ag_mb" = "$_ag_m6b" ] || [ "$_ag_mc" = "$_ag_mb" ]; then _ag_bad="$_ag_bad $_ag_k(mutants did not apply)"; continue; fi
        _agsj_fx "$_ag_k" missing; _agsj_exec "$_ag_root" "$_ag_m6b"
        if [ "$_ag_rc" -eq 0 ] || ! _has "$_ag_out" "missing coordinate"; then _ag_bad="$_ag_bad $_ag_k/real(rc=$_ag_rc)"; fi
        _agsj_fx "$_ag_k" missing; _agsj_exec "$_ag_root" "$_ag_ma"
        if [ "$_ag_rc" -eq 0 ] || ! _has "$_ag_out" "no ^Summary: line"; then _ag_bad="$_ag_bad $_ag_k/no-rc-line(rc=$_ag_rc)"; fi
        _agsj_fx "$_ag_k" missing; _agsj_exec "$_ag_root" "$_ag_mb"
        if [ "$_ag_rc" -eq 0 ] || ! _has "$_ag_out" "the verify merge exited"; then _ag_bad="$_ag_bad $_ag_k/no-tail(rc=$_ag_rc)"; fi
        _agsj_fx "$_ag_k" missing; _agsj_exec "$_ag_root" "$_ag_mc"
        if [ "$_ag_rc" -ne 0 ]; then _ag_bad="$_ag_bad $_ag_k/neither(rc=$_ag_rc)"; fi
      done
      if [ -z "$_ag_bad" ]; then echo "selftest PASS: AGSJ-8 — a dropped shard record reds every join (the merge refuses, naming the missing coordinate); without the exit-status line it still reds on the missing Summary, without the M6 tail it still reds on the exit status, and without both it passes -> the join has two guards"
      else echo "selftest FAIL: AGSJ-8 — the dropped-record cell failed:$_ag_bad"; sf=1; fi
      # AGSJ-9: the readers of the artifact job keys still read the new graph. Each is a function of this file, run on the real ci.yml; the rest (verify's CI-SHAPE leg, the prepush census) are graded where they run.
      _ag_bad=""
      aggregator_needs_lock "$_rs_real" "$_kr/conformance/ci-classify-changes.sh" >/dev/null 2>&1 || _ag_bad="$_ag_bad aggregator-needs-lock(incl. TW1)"
      check_gate_shape "$_rs_real" "$_kr/conformance/ci-gate-state.sh" >/dev/null 2>&1 || _ag_bad="$_ag_bad gate-shape"
      check_runner_switch "$_rs_real" >/dev/null 2>&1 || _ag_bad="$_ag_bad runner-switch"
      check_shellcheck_pin_tree "$_kr" >/dev/null 2>&1 || _ag_bad="$_ag_bad shellcheck-pin"
      check_sbom_parity "$_rs_real" >/dev/null 2>&1 || _ag_bad="$_ag_bad sbom-parity"
      if [ -z "$_ag_bad" ]; then echo "selftest PASS: AGSJ-9 — the aggregator lock (needs: and the TW1 report job), gate-shape, the runner switch, the shellcheck pin and sbom parity all still read the new artifact graph green"
      else echo "selftest FAIL: AGSJ-9 — a reader of the artifact job keys reds the new graph:$_ag_bad"; sf=1; fi
    }
    _agsj_cells
  else
    echo "selftest FAIL: RS0 — the real kit tree does not satisfy the runner-switch lock (SWAS-280)"; sf=1
  fi
  # M280-12: an incepted adopter tree, in EVERY tree (the fixture is built here). The expression sits on a job that is not movable and runs-on.yml
  # exists: on a kit tree both would red.
  mkdir -p "$d/rs/t12"; : > "$d/rs/t12/ENGINEERING-PRINCIPLES.md"
  # shellcheck disable=SC2086 # $ALLG is a deliberate word-list
  _ot_gh "$d/rs/t12" 1 $ALLG
  awk '{ print } /^  ci:[ \t]*$/ { print "    runs-on: " ENVIRON["RSX"] }' "$d/rs/t12/.github/workflows/ci.yml" > "$d/rs/t12.yml"
  mv "$d/rs/t12.yml" "$d/rs/t12/.github/workflows/ci.yml"
  : > "$d/rs/t12/.github/runs-on.yml"
  _ot_case M280-12 "$d/rs/t12" 0 "OK: ci-gates --own-tree" "an incepted adopter tree with the expression and runs-on.yml passes (the lock is N/A off a kit tree)"
  _st_mark RS

  # CS0-CS5 and CSL1-CSL4 (SWAS-382 S1) — the cheap-set lock. Hermetic: a fixture workflow with the six cheap jobs; each mutant is a scratch copy and must red AND
  # name its cause. CS0 is the positive control (the fixture, and on a kit tree the real ci.yml). CSL1-CSL4 mutate THIS SCRIPT (the lock's own job list, needs: scan,
  # if: scan and pin scan) and require the broken workflow to pass: the lock is carried by those lines, not by luck.
  mkdir -p "$d/cs"
  _cs_job() { printf '  %s:\n' "$1"; [ -z "${2:-}" ] || printf '%s\n' "$2"; printf '    runs-on: ubuntu-24.04\n    steps:\n      - run: %s\n' "${3:-echo ok}"; }  # <job> [extra job-level line] [run text]
  { printf 'jobs:\n'
    _cs_job secret-scan
    _cs_job sast '' 'pipx run semgrep==1.182.1 --version'
    _cs_job sbom
    for _cs_o in threat-obligation uat-obligation a11y-obligation; do _cs_job "$_cs_o" "    if: $CS_PR_IF"; done
    for _cs_o in backlog-presence ceremony-binding review-lane loop-state; do _cs_job "$_cs_o" "    if: github.event_name == 'pull_request'"; done  # SWAS-382 S3: the PR-scoped required jobs (CS_PR_SCOPED)
    _cs_job other '    needs: [sast]'
  } > "$d/cs/good.yml"
  _cs_ins() { awk -v j="  $2:" -v l="$3" '{ print } $0 == j { print l }' "$1"; }  # <file> <job> <line> -> the file with the line right under that job's header
  _cs_ins "$d/cs/good.yml" secret-scan '    needs: changes' > "$d/cs/m1a.yml"
  _cs_ins "$d/cs/good.yml" sast '    needs: [changes]' > "$d/cs/m1b.yml"
  _cs_ins "$d/cs/good.yml" sbom '    needs:' > "$d/cs/m1c.yml"
  _cs_ins "$d/cs/good.yml" threat-obligation '    needs: gate' > "$d/cs/m1d.yml"
  _cs_ins "$d/cs/good.yml" sast "    if: needs.changes.outputs.docs_only != 'true'" > "$d/cs/m2a.yml"
  sed "/^  a11y-obligation:/,/^    runs-on/s/github.event_name == 'pull_request'/needs.changes.outputs.docs_only != 'true'/" "$d/cs/good.yml" > "$d/cs/m2b.yml"
  _cs_ins "$d/cs/good.yml" secret-scan "    if: github.event_name == 'pull_request'" > "$d/cs/m2c.yml"
  sed 's/semgrep==1.182.1/semgrep/' "$d/cs/good.yml" > "$d/cs/m3a.yml"
  sed 's/semgrep==1.182.1/semgrep>=1.0/' "$d/cs/good.yml" > "$d/cs/m3b.yml"
  sed 's|echo ok|pipx run semgrep==1.0.0 --version|' "$d/cs/good.yml" > "$d/cs/m3c.yml"
  sed 's|echo ok|pipx run semgrep --version|' "$d/cs/good.yml" > "$d/cs/m3d.yml"  # sast stays pinned; every other cheap job runs an unpinned semgrep
  awk '$0 == "  sbom:" { skip = 1; next } skip && /^  [A-Za-z0-9_-]+:/ { skip = 0 } !skip' "$d/cs/good.yml" > "$d/cs/m4.yml"
  sed 's/pipx run semgrep==1.182.1 --version/echo no/' "$d/cs/good.yml" > "$d/cs/m5.yml"
  if o=$(check_cheap_set "$d/cs/good.yml" 2>&1); then echo "selftest PASS: CS0 — six cheap jobs with no needs:, the PR-event clause only on the obligation jobs and one pinned semgrep -> green"
  else echo "selftest FAIL: CS0 — the cheap-set fixture was rejected: $o"; sf=1; fi
  _cs_case() {  # <id> <file> <needle> <what>
    if o=$(check_cheap_set "$d/cs/$2.yml" 2>&1); then echo "selftest FAIL: $1 — $4 was NOT caught"; sf=1
    elif _has "$o" "$3"; then echo "selftest PASS: $1 — $4 -> RED, naming '$3'"
    else echo "selftest FAIL: $1 — $4 reds without naming '$3': $o"; sf=1; fi
  }
  _cs_case CS1a m1a "carries a needs:" "secret-scan given needs: changes"
  _cs_case CS1b m1b "carries a needs:" "sast given needs: [changes]"
  _cs_case CS1c m1c "carries a needs:" "sbom given a block-form needs:"
  _cs_case CS1d m1d "carries a needs:" "an obligation job given needs: gate"
  _cs_case CS2a m2a "job-level if:" "sast given a lane if: (docs_only)"
  _cs_case CS2b m2b "job-level if:" "an obligation job's PR-event clause swapped for a lane clause"
  _cs_case CS2c m2c "job-level if:" "secret-scan given the PR-event clause (only the obligation jobs may carry it)"
  # CS-OLD (SWAS-1050 E2, layer 3): the obligation jobs' exact clause is CS_PR_IF, now the two-clause form; an obligation job that still carries the OLD one-clause form reds CSM2, so the lock's exactness is witnessed
  sed "/^  a11y-obligation:/,/^    runs-on/s/^    if: .*\$/    if: github.event_name == 'pull_request'/" "$d/cs/good.yml" > "$d/cs/mold.yml"
  _cs_case CS-OLD mold "job-level if:" "an obligation job carrying the OLD one-clause PR-event form"
  _cs_case CS3a m3a "unpinned semgrep" "an unpinned semgrep"
  _cs_case CS3b m3b "unpinned semgrep" "semgrep>=1.0 (a range, not a pin)"
  _cs_case CS3c m3c "pin drift" "a second semgrep version in the workflow"
  _cs_case CS3d m3d "unpinned semgrep" "an unpinned semgrep in every other cheap job (the sast job stays pinned)"
  _cs_case CS4 m4 "sbom is missing" "the sbom job deleted"
  _cs_case CS5 m5 "runs no pinned semgrep" "the sast job without a pinned semgrep"
  _cs_lockmut() {  # <id> <what> <sed-script> <broken-fixture>
    sed "$3" "$0" > "$d/cs/lock.sh"
    if cmp -s "$0" "$d/cs/lock.sh"; then echo "selftest FAIL: $1 — unbound: the sed matched nothing, so the mutant equals the original"; sf=1; return 0; fi
    if sh "$d/cs/lock.sh" --cheap-set "$4" >/dev/null 2>&1; then echo "selftest PASS: $1 — $2 -> the broken workflow now passes (the cell has teeth)"
    else echo "selftest FAIL: $1 — $2: the broken workflow still reds, so the lock is not carried by that line"; sf=1; fi
  }
  _cs_lockmut CSL1 "the lock's job list narrowed (sast dropped)" '/^CS_JOBS=/s/ sast / /' "$d/cs/m1b.yml"
  _cs_lockmut CSL2 "the needs: scan skipped" '/# CSM1$/d' "$d/cs/m1a.yml"
  _cs_lockmut CSL3 "the if: scan skipped" '/# CSM2$/d' "$d/cs/m2a.yml"
  _cs_lockmut CSL4 "the semgrep pin scan skipped" '/# CSM3$/d' "$d/cs/m3d.yml"
  # CS7-CS11 and CSL5-CSL8 (hardening): an alias, a masking continue-on-error, a masking run text, errexit off or a bare exit 0 in a cheap job. Each one-line edit of the
  # good fixture must red AND name its cause; the benign shapes (continue-on-error: false, an ordinary run line) stay green; each lock mutant deletes one scan.
  _cs_stepins() { awk -v j="  $2:" -v l="$3" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && !done && /^      - / { print; print l; done = 1; next } { print }' "$1"; }  # <file> <job> <line> -> the line right under the job's first step line
  _cs_setrun() { awk -v j="  $2:" -v t="$3" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^      - run:/ { print "      - run: " t; next } { print }' "$1"; }  # <file> <job> <run text> -> that job's run line replaced
  _cs_ins "$d/cs/good.yml" sast '    env: *anc' > "$d/cs/m6a.yml"
  _cs_ins "$d/cs/good.yml" sbom '    continue-on-error: true' > "$d/cs/m7a.yml"
  _cs_stepins "$d/cs/good.yml" sast '        continue-on-error: true' > "$d/cs/m7b.yml"
  _cs_ins "$d/cs/good.yml" secret-scan '    continue-on-error: ${{ always() }}' > "$d/cs/m7c.yml"
  _cs_ins "$d/cs/good.yml" sbom '    continue-on-error: false' > "$d/cs/g7d.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'echo ok || true' > "$d/cs/m8a.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'echo ok; exit 0' > "$d/cs/m8b.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'echo ok || :' > "$d/cs/m8c.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'exit 0' > "$d/cs/m9a.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'set +e' > "$d/cs/m9b.yml"
  _cs_setrun "$d/cs/good.yml" sbom 'echo "a || b"' > "$d/cs/g8d.yml"
  _cs_case CS7a m6a "uses a YAML merge key or alias" "an env: *alias in the sast job"
  _cs_case CS8a m7a "continue-on-error that is not false" "a job-level continue-on-error: true on sbom"
  _cs_case CS8b m7b "continue-on-error that is not false" "a step-level continue-on-error: true on a sast step"
  _cs_case CS8c m7c "continue-on-error that is not false" "a continue-on-error expression on secret-scan"
  _cs_case CS9a m8a "has '|| true'" "'|| true' in the sbom run text"
  _cs_case CS9b m8b "has '|| true'" "'; exit 0' in the sbom run text"
  _cs_case CS9c m8c "has '|| true'" "'|| :' in the sbom run text"
  _cs_case CS10a m9a "carries a bare exit 0" "a bare exit 0 as the sbom run text"
  _cs_case CS10b m9b "switches errexit off with set +e" "set +e as the sbom run text"
  for _cs_g in "g7d:continue-on-error: false" "g8d:an ordinary run line holding the characters || inside a string"; do
    if o=$(check_cheap_set "$d/cs/${_cs_g%%:*}.yml" 2>&1); then echo "selftest PASS: CS11 [${_cs_g%%:*}] — ${_cs_g#*:} -> green (the hardening does not over-red)"
    else echo "selftest FAIL: CS11 [${_cs_g%%:*}] — ${_cs_g#*:} wrongly reds: $o"; sf=1; fi
  done
  _cs_lockmut CSL5 "the alias scan skipped" '/# CSM4$/d' "$d/cs/m6a.yml"
  _cs_lockmut CSL6 "the continue-on-error scan skipped" '/# CSM5$/d' "$d/cs/m7a.yml"
  _cs_lockmut CSL7 "the masking run-text scan skipped" '/# CSM6$/d' "$d/cs/m8a.yml"
  _cs_lockmut CSL8 "the errexit scan skipped" '/# CSM7$/d' "$d/cs/m9a.yml"
  # SBP0-SBP8 and SBPL1 (SBOM parity): a hermetic two-job fixture, then the real ci.yml. A one-line edit of ONE side must red and name the block.
  _sbp_q="'"
  _sbp_steps() {  # [comments] -> the three copied blocks of one job (the artifact-gate copy carries explanatory comments inside the python)
    printf '      - name: Install uv\n        uses: astral-sh/setup-uv@abc123  # v1\n      - name: Steps\n        run: |\n'
    printf '          extract() {\n          uvx python3 -c %sprint(1)%s\n          }\n' "$_sbp_q" "$_sbp_q"
    printf '          for id in a b; do :; done\n          python3 -c %s\n' "$_sbp_q"
    [ "${1:-}" != comments ] || printf '            # an explanatory comment inside the python text\n'
    printf '          import json\n          print(2)\n          %s\n' "$_sbp_q"
  }
  { printf 'jobs:\n  sbom:\n    steps:\n'; _sbp_steps; printf '  artifact-gate:\n    steps:\n'; _sbp_steps comments; } > "$d/cs/p0.yml"
  awk '/^  artifact-gate:/ { ag = 1 } ag && /print\(1\)/ { sub(/print\(1\)/, "print(9)") } { print }' "$d/cs/p0.yml" > "$d/cs/p1.yml"
  awk '/^  artifact-gate:/ { ag = 1 } ag && /print\(2\)/ { sub(/print\(2\)/, "print(9)") } { print }' "$d/cs/p0.yml" > "$d/cs/p2.yml"
  awk '/^  artifact-gate:/ { ag = 1 } !ag { sub(/abc123/, "abc124") } { print }' "$d/cs/p0.yml" > "$d/cs/p3.yml"
  sed 's/^  sbom:/  sbomx:/' "$d/cs/p0.yml" > "$d/cs/p4.yml"
  if o=$(check_sbom_parity "$d/cs/p0.yml" 2>&1); then echo "selftest PASS: SBP0 — equal blocks (the artifact-gate copy carries python comments the sbom copy lacks) -> green"
  else echo "selftest FAIL: SBP0 — the equal-blocks fixture was rejected: $o"; sf=1; fi
  _sbp_case() {  # <id> <file> <needle> <what>
    if o=$(check_sbom_parity "$d/cs/$2.yml" 2>&1); then echo "selftest FAIL: $1 — $4 was NOT caught"; sf=1
    elif _has "$o" "$3"; then echo "selftest PASS: $1 — $4 -> RED, naming '$3'"
    else echo "selftest FAIL: $1 — $4 reds without naming '$3': $o"; sf=1; fi
  }
  _sbp_case SBP1 p1 "the sbom job's extract block differs" "the extract() function edited on the artifact-gate side only"
  _sbp_case SBP2 p2 "the sbom job's assert block differs" "the SBOM assertion edited on the artifact-gate side only"
  _sbp_case SBP3 p3 "the sbom job's setup block differs" "the setup-uv pin edited on the sbom side only"
  _sbp_case SBP4 p4 "was not found in both" "the sbom job renamed (nothing to compare)"
  sed '/# SBM1$/d' "$0" > "$d/cs/lock.sh"
  if cmp -s "$0" "$d/cs/lock.sh"; then echo "selftest FAIL: SBPL1 — unbound: the sed matched nothing, so the mutant equals the original"; sf=1
  elif sh "$d/cs/lock.sh" --sbom-parity "$d/cs/p2.yml" >/dev/null 2>&1; then echo "selftest PASS: SBPL1 — the compare deleted -> the drifted fixture now passes (SBP2 has teeth)"
  else echo "selftest FAIL: SBPL1 — the compare is deleted and the drifted fixture still reds, so the lock is not carried by it"; sf=1; fi
  _cs_real="$_kr/.github/workflows/ci.yml"
  if [ ! -f "$_cs_real" ] || [ ! -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: CS6 — not a kit tree (no kit-source ci.yml); the cells above ran on the fixture"
  elif o=$(check_cheap_set "$_cs_real" 2>&1); then echo "selftest PASS: CS6 — the real ci.yml's six cheap jobs carry no needs: and no lane if:, and every semgrep is pinned to one version"
  else echo "selftest FAIL: CS6 — the real ci.yml breaks the cheap-set lock: $o"; sf=1; fi
  if [ -f "$_cs_real" ] && [ -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    if o=$(check_sbom_parity "$_cs_real" 2>&1); then echo "selftest PASS: SBP5 — the real ci.yml's sbom job copies artifact-gate's setup-uv step, extract() function and SBOM assertion exactly"
    else echo "selftest FAIL: SBP5 — the real ci.yml's sbom job has drifted from artifact-gate: $o"; sf=1; fi
    awk '/^  sbom:/ { j = 1 } /^  artifact-gate:/ { j = 0 } j && !d && /pyyaml==6\.0\.3/ { sub(/6\.0\.3/, "6.0.4"); d = 1 } { print }' "$_cs_real" > "$d/cs/p6.yml"
    awk '/^  artifact-gate:/ { j = 1 } /^  artifact-gate-gitlab:/ { j = 0 } j && !d && /OK: sbom\.json inventories the app/ { sub(/inventories/, "inventoried"); d = 1 } { print }' "$_cs_real" > "$d/cs/p7.yml"
    for _sbp_m in "p6:extract:SBP6:the pyyaml pin edited on the real sbom side only" "p7:assert:SBP7:the OK message edited on the real artifact-gate side only"; do
      _sbp_f=${_sbp_m%%:*}; _sbp_r=${_sbp_m#*:}; _sbp_w=${_sbp_r%%:*}; _sbp_r=${_sbp_r#*:}
      if cmp -s "$_cs_real" "$d/cs/$_sbp_f.yml"; then echo "selftest FAIL: ${_sbp_r%%:*} — the mutant equals the original (nothing to edit; the block moved)"; sf=1
      else _sbp_case "${_sbp_r%%:*}" "$_sbp_f" "the sbom job's $_sbp_w block differs" "${_sbp_r#*:}"; fi
    done
  else echo "selftest SKIP: SBP5-SBP7 — not a kit tree (no kit-source ci.yml)"; fi
  _st_mark CS

  # GT0-GT34, GT9e-GT15b, GB1-GB4, GA1-GA3, CS12-CS13, AGG7-AGG9 and GTL1-GTL10 (SWAS-382 S3, SWAS-536; the fix round adds the S3-SEC-1/3/4, M3 and M4 cells) — the runtime-gate lock. Written BEFORE the lock: on the code that stood at the S1+S2 fold
  # every one of these cells is red. GT0 is the positive control on the real ci.yml; each mutant is a scratch copy of it and must red AND name its cause. GB1-GB3 run the
  # REAL gate step's shell body, taken out of ci.yml, in a throwaway merge repository: the decider it runs must be the BASE commit's copy, so a head-edited decider that
  # always says "cheap" changes nothing (Architect ruling Q4). GTL1-GTL4 mutate THIS script's own lines and require the broken workflow to pass.
  # CEILING, stated once: a pull_request run uses the HEAD's ci.yml, so a PR that edits ci.yml can bypass any gate in it, this one included. That edit is a control-plane
  # diff, caught by review, the ci-gates lock and the owner's GO, not by this gate.
  mkdir -p "$d/gt"
  _gt_real="$_kr/.github/workflows/ci.yml"; _gt_dec="$_kr/conformance/ci-gate-state.sh"
  _gt_case() {  # <id> <file> <needle> <what> [<decider>]
    if o=$(check_gate_shape "$d/gt/$2.yml" "${5:-$_gt_dec}" 2>&1); then echo "selftest FAIL: $1 — $4 was NOT caught"; sf=1
    elif _has "$o" "$3"; then echo "selftest PASS: $1 — $4 -> RED, naming '$3'"
    else echo "selftest FAIL: $1 — $4 reds without naming '$3': $o"; sf=1; fi
  }
  _gt_m() {  # <id> <file> <needle> <what> -> the mutant must differ from the real ci.yml, then must red naming the needle
    if cmp -s "$_gt_real" "$d/gt/$2.yml"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; else _gt_case "$1" "$2" "$3" "$4"; fi
  }
  _gt_inj() { awk -v job="$1" 'BEGIN { hdr = "^  " job ":[ \t]*(#.*)?$" } $0 ~ hdr { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { j = 0 } '"$2" "$_gt_real"; }  # <job> <awk action> -> the real ci.yml with the action run on every line of that job
  if [ ! -f "$_gt_real" ] || [ ! -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: GT0-GT34/GB1-GB3 — not a kit tree (no kit-source ci.yml); the AGG and CS cells below ran on fixtures"
  elif o=$(check_gate_shape "$_gt_real" "$_gt_dec" 2>&1); then
    echo "selftest PASS: GT0 — the real ci.yml: four-type pull_request trigger, a gate job on the hosted floor with exactly four read scopes that waits on nothing, reads the base decider and the live state, and every light job reaches it"
    sed '/^    types: /s/, ready_for_review\]/]/' "$_gt_real" > "$d/gt/m1a.yml"
    sed '/^    types: /s/ready_for_review\]/ready_for_review, labeled]/' "$_gt_real" > "$d/gt/m1b.yml"
    sed '/^    types: \[opened/d' "$_gt_real" > "$d/gt/m1c.yml"
    _gt_inj gate '{ print } j && /^    runs-on:/ { print "    needs: changes" }' > "$d/gt/m3a.yml"
    _gt_inj gate '{ print } j && /^    runs-on:/ { print "    if: github.event_name == \047pull_request\047" }' > "$d/gt/m3b.yml"
    _gt_inj gate '{ print } j && /^    runs-on:/ { print "    continue-on-error: true" }' > "$d/gt/m3c.yml"
    _gt_inj gate 'j && /^      actions: read/ { print; print "      statuses: write"; next } { print }' > "$d/gt/m3d.yml"
    _gt_inj gate 'j && /^      issues: read/ { next } { print }' > "$d/gt/m3e.yml"
    _gt_inj gate 'j && /^          persist-credentials: false/ { next } { print }' > "$d/gt/m3f.yml"
    _gt_inj gate 'j && /^          fetch-depth: 2/ { print "          fetch-depth: 1"; next } { print }' > "$d/gt/m3g.yml"
    _gt_inj gate 'j && /^    runs-on:/ { print "    runs-on: ubuntu-latest"; next } { print }' > "$d/gt/m3h.yml"
    _gt_inj gate '{ print } j && /^          set -eu$/ { print "          echo ${{ github.event.pull_request.head.sha }}" }' > "$d/gt/m3i.yml"
    _gt_inj gate 'j && /BASE_REV=\$\(git rev-parse HEAD\^1\)/ { sub(/HEAD\^1/, "HEAD^2") } { print }' > "$d/gt/m4a.yml"
    _gt_inj gate 'j && /HEAD_REV=\$\(git rev-parse HEAD\^2\)/ { sub(/HEAD\^2/, "HEAD^1") } { print }' > "$d/gt/m4b.yml"
    sed 's|sh "\$RUNNER_TEMP/base-ci-gate-state.sh" --decide|sh conformance/ci-gate-state.sh --decide|' "$_gt_real" > "$d/gt/m4c.yml"
    sed 's|git show "\$BASE_REV:conformance/ci-gate-state.sh"|git show "$HEAD_REV:conformance/ci-gate-state.sh"|' "$_gt_real" > "$d/gt/m4d.yml"
    _gt_inj changes 'j && /^    needs: gate$/ { next } { print }' > "$d/gt/m5a.yml"
    _gt_inj changes 'j && /^    if: needs\.gate\.outputs\.mode == / { next } { print }' > "$d/gt/m5b.yml"
    _gt_inj bootstrap 'j && /^    needs: changes([ \t]|$)/ { next } { print }' > "$d/gt/m6a.yml"
    _gt_inj repo-ownership 'j && /^    needs: changes([ \t]|$)/ { next } { print }' > "$d/gt/m6b.yml"
    _gt_inj docs-links 'j && /^    needs: changes([ \t]|$)/ { next } { print }' > "$d/gt/m6c.yml"
    _gt_inj conformance-docs 'j && /^    if: / { sub(/ needs\.changes\.result == .success. [&][&]/, "") } { print }' > "$d/gt/m7a.yml"
    _gt_inj conformance-selftests 'j && /^    if: / { sub(/ needs\.changes\.result == .success. [&][&]/, "") } { print }' > "$d/gt/m7b.yml"
    _gt_inj conformance 'j && /^    if: always\(\)$/ { next } { print }' > "$d/gt/m9a.yml"
    _gt_inj conformance '{ print } j && /^          printf .%s. "\$NEEDS_JSON"/ { print "          echo ${{ toJSON(needs) }}" }' > "$d/gt/m9b.yml"
    _gt_inj conformance 'j && /^        if: needs\.gate\.outputs\.mode != .cheap.$/ { next } { print }' > "$d/gt/m9c.yml"
    sed 's/ci-gate-state\.sh --aggregate /ci-gate-state.sh --aggregate-x /' "$_gt_real" > "$d/gt/m9d.yml"
    sed 's/^\(          RESULTS: \).*$/\1${{ steps.lane.outputs.results }}/' "$_gt_real" > "$d/gt/m9e.yml"
    _gt_inj conformance 'j && /^        if: needs\.gate\.outputs\.mode != .cheap.$/ { print "        if: steps.lane.outputs.lane != \047cheap\047"; next } { print }' > "$d/gt/m9f.yml"
    sed 's|sh \.kit-base/conformance/ci-gate-state.sh --aggregate|sh conformance/ci-gate-state.sh --aggregate|' "$_gt_real" > "$d/gt/m9g.yml"
    _gt_inj conformance 'j && /ref: \$\{\{ github.event.pull_request.base.sha \}\}/ { sub(/base\.sha/, "head.sha") } { print }' > "$d/gt/m9h.yml"
    _gt_inj conformance 'j && /^          GATE_RESULT: / { next } { print }' > "$d/gt/m9i.yml"
    _gt_inj gate 'j && /^          BASE_REF: / { next } { print }' > "$d/gt/m12a.yml"
    _gt_inj gate 'j && /non-main-base/ { sub(/non-main-base/, "unchecked") } { print }' > "$d/gt/m12b.yml"
    _gt_inj cf-doctor '{ print } j && /^    runs-on:/ { print "    if: ${{ always() }}" }' > "$d/gt/m13.yml"
    for _gt_x in "m1a|pull_request types|GT1a|ready_for_review dropped from the pull_request types" \
                 "m1b|pull_request types|GT1b|labeled added to the pull_request types" \
                 "m1c|pull_request types|GT1c|the pull_request types line deleted" \
                 "m3a|carries a needs:|GT3a|a needs: on the gate job" \
                 "m3b|carries a job-level if:|GT3b|a job-level if: on the gate job" \
                 "m3c|continue-on-error|GT3c|continue-on-error on the gate job" \
                 "m3d|permissions are not exactly|GT3d|a fifth permission (statuses: write)" \
                 "m3e|permissions are not exactly|GT3e|issues: read dropped" \
                 "m3f|persist-credentials: false|GT3f|persist-credentials removed from the gate's checkout" \
                 "m3g|fetch-depth: 2|GT3g|fetch-depth set to 1 (HEAD^2 would not exist)" \
                 "m3h|runs-on is not|GT3h|the gate moved off the hosted floor" \
                 "m3i|expression inside a run:|GT3i|a workflow expression written into a run: block" \
                 "m4a|BASE_REV=\$(git rev-parse HEAD^1)|GT4a|BASE_REV read from HEAD^2" \
                 "m4b|HEAD_REV=\$(git rev-parse HEAD^2)|GT4b|HEAD_REV read from HEAD^1" \
                 "m4c|head copy of the decider|GT4c|the PR path runs the head's decider" \
                 "m4d|git show of the BASE revision|GT4d|the decider fetched from the head revision" \
                 "m5a|must carry 'needs: gate'|GT5a|changes without needs: gate" \
                 "m5b|the gate-mode if:|GT5b|changes without its gate-mode if:" \
                 "m6a|does not reach the gate|GT6a|bootstrap without needs: changes" \
                 "m6b|does not reach the gate|GT6b|repo-ownership without needs: changes" \
                 "m6c|does not reach the gate|GT6c|docs-links without needs: changes" \
                 "m7a|needs.changes.result|GT7a|the docs join without the changes-result clause" \
                 "m7b|needs.changes.result|GT7b|the selftests join without the changes-result clause" \
                 "m9a|if: always()|GT9a|the aggregator without if: always()" \
                 "m9b|toJSON(needs)|GT9b|toJSON(needs) interpolated into a run: block" \
                 "m9c|mode != 'cheap'|GT9c|the light step without its cheap-mode skip" \
                 "m9d|--aggregate|GT9d|the aggregator no longer calls the cheap-mode grader" \
                 "m9e|RESULTS must be written out|GT9e|the light step's RESULTS read from a script output (S3-SEC-1)" \
                 "m9f|never on a script output|GT9f|the light step skipped on a script output (steps.lane.outputs.lane)" \
                 "m9g|extracted base grader|GT9g|the aggregator runs the head's grader on a pull request" \
                 "m9h|must check out the BASE commit once|GT9h|the aggregator's second checkout taken from the head revision" \
                 "m9i|bind GATE_RESULT|GT9i|GATE_RESULT dropped from the aggregator's env" \
                 "m12a|bind BASE_REF|GT12a|the gate no longer binds BASE_REF" \
                 "m12b|non-main-base|GT12b|the non-main-base fallback removed from the gate" \
                 "m13|status function|GT13|a reached job under always() without the changes-result clause (M3)"; do
      _gt_f=${_gt_x%%|*}; _gt_r=${_gt_x#*|}; _gt_nd=${_gt_r%%|*}; _gt_r=${_gt_r#*|}
      _gt_m "${_gt_r%%|*}" "$_gt_f" "$_gt_nd" "${_gt_r#*|}"
    done
    # GT11 — the decider's cheap-job list equals CS_JOBS (L11): edited on the decider side only.
    sed 's/^CHEAP_JOBS="secret-scan sast/CHEAP_JOBS="sast secret-scan/' "$_gt_dec" > "$d/gt/dec-edited.sh"
    if cmp -s "$_gt_dec" "$d/gt/dec-edited.sh"; then echo "selftest FAIL: GT11 — the mutant equals the original (the CHEAP_JOBS line moved)"; sf=1
    else cp "$_gt_real" "$d/gt/real.yml"; _gt_case GT11 real "CHEAP_JOBS" "the decider's CHEAP_JOBS edited without CS_JOBS" "$d/gt/dec-edited.sh"; fi
    # GT14 — the base decider sources no file (S3-SEC-4): a `. ./lib.sh` line added to the decider reds. GT15 — a required context that skips in cheap mode (bootstrap, docs-links) is missing
    # from the decider's N/A list: the lock derives the set from ci.yml and REQUIRED-CHECKS.md and reds the difference (S3-SEC-3).
    awk '{ print } /^set -u$/ { print ". ./lib.sh" }' "$_gt_dec" > "$d/gt/dec-src.sh"
    if cmp -s "$_gt_dec" "$d/gt/dec-src.sh"; then echo "selftest FAIL: GT14 — the mutant equals the original (no set -u line to follow)"; sf=1
    else _gt_case GT14 real "sources a file" "a sourced library added to the decider" "$d/gt/dec-src.sh"; fi
    sed 's/^REQUIRED_NA_JOBS="bootstrap docs-links"/REQUIRED_NA_JOBS="bootstrap"/' "$_gt_dec" > "$d/gt/dec-na1.sh"
    sed 's/^REQUIRED_NA_JOBS="bootstrap docs-links"/REQUIRED_NA_JOBS="bootstrap docs-links backlog-presence"/' "$_gt_dec" > "$d/gt/dec-na2.sh"
    if cmp -s "$_gt_dec" "$d/gt/dec-na1.sh" || cmp -s "$_gt_dec" "$d/gt/dec-na2.sh"; then echo "selftest FAIL: GT15 — the mutant equals the original (the REQUIRED_NA_JOBS line moved)"; sf=1
    else _gt_case GT15a real "REQUIRED_NA_JOBS" "docs-links missing from the decider's N/A list (a required context would skip silently)" "$d/gt/dec-na1.sh"
         _gt_case GT15b real "REQUIRED_NA_JOBS" "a context that does run (backlog-presence) listed as N/A" "$d/gt/dec-na2.sh"; fi
  else
    echo "selftest FAIL: GT0 — the real ci.yml does not satisfy the runtime-gate lock (SWAS-382 S3): $o"; sf=1
  fi
  if [ -f "$_gt_real" ] && [ -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    # GB1-GB3 — the REAL gate step, run in a throwaway merge repository. The step's body is cut out of the real ci.yml (the step with id: decide) and run
    # with the variables the workflow gives it. The decider in the repository is a stub that writes its own name to --out: the base commit's says "light", the
    # head commit's says "cheap". GB1: the base's must be the one that runs. GB2: no decider on the base -> mode=full, the fail-closed fallback. GB3: a base
    # decider that fails -> the step fails (red), never a default.
    _gt_body() { # <workflow> [<job> <step id>] -> the dedented run body of that job's step with that id: (default: the gate job's step with id: decide)
      extract_job_block "$1" "${2:-gate}" | awk -v sid="${3:-decide}" '
        function flush() { if (ok) printf "%s", buf; buf = ""; ok = 0; inrun = 0 }
        /^      - / { flush() }
        $0 == "        id: " sid { ok = 1 }
        inrun { if ($0 ~ /^[ \t]*$/) { buf = buf "\n"; next } if (match($0, /^ */) && RLENGTH >= 10) { buf = buf substr($0, 11) "\n"; next } inrun = 0 }
        /^        run: \|[ \t]*$/ { inrun = 1; buf = "" }
        END { flush() }'
    }
    _gt_stub() { printf '#!/bin/sh\no=""\nwhile [ $# -gt 0 ]; do [ "$1" = "--out" ] && o=$2; shift; done\n%s\n' "$1"; }  # <shell line using $o>
    _gt_git() { env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -c user.name=gt -c user.email=gt@example.invalid -c commit.gpgsign=false -C "$d/gb" "$@"; }
    _gt_gb() { # <id> <what> <decider on the base: light|none|fail> <workflow> <want-rc> <want-out-line|-> <must-not-line|-> -> builds the merge repo and runs the body
      rm -rf "$d/gb"; mkdir -p "$d/gb/conformance" "$d/gb/tmp"
      _gt_git init -q -b main . >/dev/null 2>&1; : > "$d/gb/gh-out"; : > "$d/gb/gh-sum"
      printf 'base\n' > "$d/gb/README"
      case "$3" in
        light) _gt_stub 'printf "mode=light\nreason=base-stub\n" >> "$o"' > "$d/gb/conformance/ci-gate-state.sh" ;;
        fail) _gt_stub 'exit 1' > "$d/gb/conformance/ci-gate-state.sh" ;;
      esac
      _gt_git add -A >/dev/null 2>&1; _gt_git commit -q -m base >/dev/null 2>&1
      _gt_git checkout -q -b pr >/dev/null 2>&1
      _gt_stub 'printf "mode=cheap\nreason=head-stub\n" >> "$o"' > "$d/gb/conformance/ci-gate-state.sh"
      _gt_git add -A >/dev/null 2>&1; _gt_git commit -q -m head >/dev/null 2>&1
      _gt_ph=$(_gt_git rev-parse HEAD)
      _gt_git checkout -q main >/dev/null 2>&1; _gt_git checkout -q -b merge >/dev/null 2>&1
      _gt_git merge -q --no-ff -m merge pr >/dev/null 2>&1
      printf '{}\n' > "$d/gb/tmp/gate-pr.json"; printf '[]\n' > "$d/gb/tmp/gate-events.json"
      _gt_body "$4" > "$d/gb/body.sh"
      if [ ! -s "$d/gb/body.sh" ]; then echo "selftest FAIL: $1 — $2: the gate job has no step with id: decide to run"; sf=1; return 0; fi
      if _gt_o=$(cd "$d/gb" && env -i PATH="$PATH" HOME="$d/gb" EVENT=pull_request BASE_REF="${8:-main}" PAYLOAD_HEAD="$_gt_ph" RUNNER_TEMP="$d/gb/tmp" GITHUB_OUTPUT="$d/gb/gh-out" GITHUB_STEP_SUMMARY="$d/gb/gh-sum" sh "$d/gb/body.sh" 2>&1); then _gt_rc=0; else _gt_rc=$?; fi
      _gt_ok=1
      [ "$_gt_rc" = "$5" ] || _gt_ok=0
      if [ "$6" != - ]; then grep -qxF -- "$6" "$d/gb/gh-out" || _gt_ok=0; fi
      if [ "$7" != - ]; then ! grep -qxF -- "$7" "$d/gb/gh-out" || _gt_ok=0; fi
      if [ "$_gt_ok" = 1 ]; then echo "selftest PASS: $1 — $2"
      else echo "selftest FAIL: $1 — $2 (rc=$_gt_rc want $5; out='$(tr '\n' '|' < "$d/gb/gh-out")'; log='$(printf '%s' "$_gt_o" | head -n 3 | tr '\n' '|')')"; sf=1; fi
    }
    sed 's|sh "\$RUNNER_TEMP/base-ci-gate-state.sh" --decide|sh conformance/ci-gate-state.sh --decide|' "$_gt_real" > "$d/gt/m4c.yml"
    _gt_gb GB1 "the gate runs the BASE commit's decider: a head-edited decider that always says cheap does not change the mode" light "$_gt_real" 0 "mode=light" "mode=cheap"
    _gt_gb GB1-M "the head's decider run instead (mutant GT4c) -> the head says cheap, so GB1's assertion would fail" light "$d/gt/m4c.yml" 0 "mode=cheap" -
    _gt_gb GB2 "a base with no decider (S3's own PR, the first landing) -> mode=full, reason=no-base-decider, never cheap" none "$_gt_real" 0 "reason=no-base-decider" "mode=cheap"
    _gt_gb GB2b "the same: mode=full is written" none "$_gt_real" 0 "mode=full" "mode=cheap"
    sed "s/printf 'mode=full\\\\nreason=no-base-decider\\\\n'/printf 'mode=cheap\\\\nreason=no-base-decider\\\\n'/" "$_gt_real" > "$d/gt/m-gb2.yml"
    if cmp -s "$_gt_real" "$d/gt/m-gb2.yml"; then echo "selftest FAIL: GB2-M — the mutant equals the original (the fallback line moved)"; sf=1
    else _gt_gb GB2-M "the fallback written as mode=cheap (mutant) -> cheap appears in the output, which GB2 forbids" none "$d/gt/m-gb2.yml" 0 "mode=cheap" -; fi
    _gt_gb GB3 "a base decider that fails makes the step fail (red), with no mode written" fail "$_gt_real" 1 - "mode=light"
    # GB4 (S3 fix round, M4): a pull request whose base is not main gets mode=full, reason=non-main-base, and the base decider does not even run. GB4-M: the guard turned off -> the decider's "light" appears.
    _gt_gb GB4 "a base other than main -> mode=full, reason=non-main-base, never the decider's mode" light "$_gt_real" 0 "reason=non-main-base" "mode=light" other
    _gt_inj gate 'j && /^          if \[ "\$BASE_REF" != main \]; then$/ { sub(/!=/, "=") } { print }' > "$d/gt/m-gb4.yml"
    if cmp -s "$_gt_real" "$d/gt/m-gb4.yml"; then echo "selftest FAIL: GB4-M — the mutant equals the original (the BASE_REF test moved)"; sf=1
    else _gt_gb GB4-M "the non-main guard inverted (mutant) -> the decider's mode=light appears, which GB4 forbids" light "$d/gt/m-gb4.yml" 0 "mode=light" - other; fi
    # GA1-GA3 (S3-SEC-1) — the REAL lane step and the REAL light step, run in a throwaway tree whose HEAD grader (conformance/) is a stub that always exits 0 and whose BASE grader (.kit-base/conformance/) is the real one or absent. GA1: the BASE's grader is the real one, so a red
    # cheap set (secret-scan failure) still reds the step. GA1-M (mutant GT9g: the head grader on a pull request) -> the step is green over a red cheap set, which GA1 forbids. GA2: the light step
    # reads the workflow's own RESULTS, so a red light job reds it whatever any script says. GA3: with no base grader the step grades in its own shell (fail closed), and cheap cannot be adjudicated.
    _gt_light13="changes conformance-core conformance-docs conformance-selftests cf-doctor cf-export cf-export-claims cf-verify-enforced cf-claims cf-green-on-clone guard-battery guard-delta boundary-redteam"
    _gt_nj() {  # <mode> <secret-scan result> <light result> -> toJSON(needs)-shaped text
      _gt_n="\"gate\":{\"result\":\"success\",\"outputs\":{\"mode\":\"$1\",\"reason\":\"draft\"}},\"secret-scan\":{\"result\":\"$2\"}"
      for _gt_x in sast sbom threat-obligation uat-obligation a11y-obligation; do _gt_n="$_gt_n,\"$_gt_x\":{\"result\":\"success\"}"; done
      for _gt_x in $_gt_light13; do _gt_n="$_gt_n,\"$_gt_x\":{\"result\":\"$3\"}"; done
      printf '{%s}' "$_gt_n"
    }
    _gt_ga() {  # <id> <what> <base grader: real|none> <workflow> <mode> <secret-scan result> <light result> <want-rc>
      rm -rf "$d/gb"; mkdir -p "$d/gb/conformance" "$d/gb/.kit-base/conformance" "$d/gb/tmp"
      _gt_stub 'exit 0' > "$d/gb/conformance/ci-gate-state.sh"
      if [ "$3" = real ]; then cp "$_gt_dec" "$d/gb/.kit-base/conformance/ci-gate-state.sh"; fi
      _gt_body "$4" conformance lane > "$d/gb/body.sh"
      if [ ! -s "$d/gb/body.sh" ]; then echo "selftest FAIL: $1 — $2: the aggregator has no step with id: lane to run"; sf=1; return 0; fi
      if _gt_o=$(cd "$d/gb" && env -i PATH="$PATH" HOME="$d/gb" EVENT=pull_request NEEDS_JSON="$(_gt_nj "$5" "$6" "$7")" GATE_RESULT=success GATE_MODE="$5" SECRET_RESULT="$6" OBLIGATION_RESULTS="success success success" RUNNER_TEMP="$d/gb/tmp" sh "$d/gb/body.sh" 2>&1); then _gt_rc=0; else _gt_rc=$?; fi
      if [ "$_gt_rc" = "$8" ]; then echo "selftest PASS: $1 — $2"
      else echo "selftest FAIL: $1 — $2 (rc=$_gt_rc want $8; log='$(printf '%s' "$_gt_o" | tail -n 3 | tr '\n' '|')')"; sf=1; fi
    }
    _gt_gs() {  # <id> <what> <workflow> <RESULTS> <GATE_RESULT> <want-rc> [<RECORDS_ONLY> <RECORDS_RESULT> [<DOCS_RESULT> [<DOCS_ONLY>]]] -> the light step's body, run the way the runner runs it (bash -e); SWAS-1421: RESULTS carries 14 tokens here, conformance-docs at position 7 and records-checks at position 8 (the real step's pair positions), and the pair's env defaults to a non-records PR (false, skipped, docs success)
      _gt_body "$3" conformance shards > "$d/gb-shards.sh"
      if [ ! -s "$d/gb-shards.sh" ]; then echo "selftest FAIL: $1 — $2: the aggregator has no step with id: shards to run"; sf=1; return 0; fi
      if _gt_o=$(env -i PATH="$PATH" RESULTS="$4" GATE_RESULT="$5" CHANGES_RESULT=success DOCS_ONLY="${10:-false}" PUSH_GRADED=false GRADED_PR= DOCS_RESULT="${9:-success}" RECORDS_ONLY="${7:-false}" RECORDS_RESULT="${8:-skipped}" GB_RESULT=success GB_CONSUMERS="success success" bash -e "$d/gb-shards.sh" 2>&1); then _gt_rc=0; else _gt_rc=$?; fi
      if [ "$_gt_rc" = "$6" ]; then echo "selftest PASS: $1 — $2"
      else echo "selftest FAIL: $1 — $2 (rc=$_gt_rc want $6; log='$(printf '%s' "$_gt_o" | tail -n 3 | tr '\n' '|')')"; sf=1; fi
    }
    if ! command -v jq >/dev/null 2>&1 || ! command -v bash >/dev/null 2>&1; then echo "selftest SKIP: GA1-GA3 — they need jq and bash"
    else
      _gt_ga GA1 "a head grader that always exits 0 cannot green a red cheap set: the base grader reds secret-scan=failure in cheap mode" real "$_gt_real" cheap failure skipped 1
      _gt_ga GA1-M "the head's grader run on a pull request (mutant GT9g) -> green over the red cheap set, which GA1 forbids" real "$d/gt/m9g.yml" cheap failure skipped 0
      _gt_ga GA1b "the same step on a clean cheap run (every light job skipped) is green" real "$_gt_real" cheap success skipped 0
      _gt_ga GA1c "light mode: a failed secret-scan reds, and a light job that ran is the light step's to grade" real "$_gt_real" light failure success 1
      _gt_ga GA3a "no base grader: the step grades in its own shell, and a red secret-scan reds" none "$_gt_real" full failure success 1
      _gt_ga GA3b "no base grader: cheap mode cannot be adjudicated, so it reds (fail closed)" none "$_gt_real" cheap success skipped 1
      _gt_ga GA3c "no base grader, a clean full run: green" none "$_gt_real" full success success 0
      _gt_gs GA2a "the light step: a normal PR, all light jobs succeeded and records-checks skipped -> green" "$_gt_real" "success success success success success success success skipped success success success success success success" success 0
      _gt_gs GA2b "the light step: one light job failed (position 9, outside the pair) -> red, whatever any script says" "$_gt_real" "success success success success success success success skipped failure success success success success success" success 1
      _gt_gs GA2c "the light step: a gate that did not succeed -> red" "$_gt_real" "success success success success success success success skipped success success success success success success" failure 1
      _gt_gs GA2r "the light step: a records-only PR (records-checks success, conformance-docs skipped, every other light job success) -> green" "$_gt_real" "success success success success success success skipped success success success success success success success" success 0 true success skipped
      _gt_gs GA2s "the light step: a records-only PR whose records-checks failed -> red" "$_gt_real" "success success success success success success skipped failure success success success success success success" success 1 true failure skipped
      _gt_gs GA2d "the light step: a normal PR whose conformance-docs failed (position 7 = failure) -> red; the pair's skip is excused on a records-only PR only" "$_gt_real" "success success success success success success failure skipped success success success success success success" success 1 false skipped failure
      _gt_gs GA2e "the light step: the lane leaked (records_only false, yet records-checks ran and succeeded at position 8) -> red" "$_gt_real" "success success success success success success success success success success success success success success" success 1 false success success
      _gt_gs GA2f "the light step: both paths ran (records_only true, records-checks and conformance-docs both success) -> red" "$_gt_real" "success success success success success success success success success success success success success success" success 1 true success success
      _gt_gs GA2g "the light step: the drift guard (RESULTS position 7 is success while conformance-docs reported skipped) -> red, not excused by position" "$_gt_real" "success success success success success success success success success success success success success success" success 1 true success skipped
      _gt_gs GA2h "the light step: an all-.md records-only PR (docs_only and records_only true, records-checks success, conformance-docs skipped) -> green" "$_gt_real" "success success success success success success skipped success success success success success success success" success 0 true success skipped true
    fi
  fi
  # GTL1-GTL4 — mutants of THIS script: delete one scan and require the broken workflow to pass (the lock is carried by that line).
  if [ -f "$d/gt/m1b.yml" ] && [ -f "$d/gt/m4c.yml" ] && [ -f "$d/gt/m6c.yml" ] && [ -f "$d/gt/m7a.yml" ]; then
    _gt_lockmut() {  # <id> <what> <tag> <broken workflow> [<broken decider>]
      sed "/# $3\$/d" "$0" > "$d/gt/lock.sh"
      if cmp -s "$0" "$d/gt/lock.sh"; then echo "selftest FAIL: $1 — unbound: the sed matched nothing, so the mutant equals the original"; sf=1; return 0; fi
      if sh "$d/gt/lock.sh" --gate-shape "$4" "${5:-$_gt_dec}" >/dev/null 2>&1; then echo "selftest PASS: $1 — $2 -> the broken workflow now passes (the cell has teeth)"
      else echo "selftest FAIL: $1 — $2: the broken workflow still reds, so the lock is not carried by that line"; sf=1; fi
    }
    _gt_lockmut GTL1 "the base-decider scan skipped" GTM1 "$d/gt/m4c.yml"
    _gt_lockmut GTL2 "the pull_request types scan skipped" GTM2 "$d/gt/m1b.yml"
    _gt_lockmut GTL3 "the reach-the-gate scan skipped" GTM3 "$d/gt/m6c.yml"
    _gt_lockmut GTL4 "the join clause scan (and the general status-function scan that also covers the joins) skipped" 'GTM[45]' "$d/gt/m7a.yml"
    if [ -f "$d/gt/m13.yml" ] && [ -f "$d/gt/dec-src.sh" ]; then
      _gt_lockmut GTL5 "the status-function scan skipped" GTM5 "$d/gt/m13.yml"
      _gt_lockmut GTL6 "the BASE_REF scan skipped" GTM6 "$d/gt/m12a.yml"
      _gt_lockmut GTL7 "the aggregator's base-grader scan skipped" GTM7 "$d/gt/m9g.yml"
      _gt_lockmut GTL8 "the light step's mode and RESULTS scans skipped" GTM8 "$d/gt/m9e.yml"
      _gt_lockmut GTL9 "the decider's sourcing scan skipped" GTM9 "$_gt_real" "$d/gt/dec-src.sh"
      _gt_lockmut GTL10 "the required-context N/A list scan skipped" GTM10 "$_gt_real" "$d/gt/dec-na1.sh"
      _gt_lockmut GTL11 "the aggregator's base-checkout scan skipped" GTM11 "$d/gt/m9h.yml"
    fi
  fi
  # CS12-CS13 — the PR-scoped required jobs (backlog-presence, ceremony-binding, review-lane, loop-state) wait on nothing (CS-b only: their existing set +e / || true stay legal).
  { printf 'jobs:\n'
    _cs_job secret-scan
    _cs_job sast '' 'pipx run semgrep==1.182.1 --version'
    _cs_job sbom
    for _cs_o in threat-obligation uat-obligation a11y-obligation; do _cs_job "$_cs_o" "    if: $CS_PR_IF"; done
    for _cs_o in backlog-presence ceremony-binding review-lane loop-state; do _cs_job "$_cs_o" "    if: github.event_name == 'pull_request'" 'sh x || true'; done
  } > "$d/cs/ps-good.yml"
  if o=$(check_cheap_set "$d/cs/ps-good.yml" 2>&1) && _has "$o" "PR-scoped"; then echo "selftest PASS: CS12 — the four PR-scoped jobs without a needs: (and with a masking run text, which CS-e would refuse on a cheap job) -> green, and the OK line counts them"
  else echo "selftest FAIL: CS12 — the PR-scoped fixture was rejected or not counted: $o"; sf=1; fi
  for _cs_o in backlog-presence ceremony-binding review-lane loop-state; do
    _cs_ins "$d/cs/ps-good.yml" "$_cs_o" '    needs: gate' > "$d/cs/ps-m-$_cs_o.yml"
    if o=$(check_cheap_set "$d/cs/ps-m-$_cs_o.yml" 2>&1); then echo "selftest FAIL: CS13 [$_cs_o] — a needs: gate on a PR-scoped required job was NOT caught"; sf=1
    elif _has "$o" "PR-scoped job $_cs_o carries a needs:"; then echo "selftest PASS: CS13 [$_cs_o] — a needs: on a PR-scoped required job -> RED, naming it"
    else echo "selftest FAIL: CS13 [$_cs_o] — reds without naming the job: $o"; sf=1; fi
  done
  # AGG7-AGG9 — the aggregator's needs: is (PG_NEEDED - conformance + conformance-docs) + gate + the six cheap jobs (leg 2 widened). The matched fixture is green; each of
  # a missing gate, a missing cheap job and a foreign job reds.
  _gt_xneeds="gate, secret-scan, sast, sbom, threat-obligation, uat-obligation, a11y-obligation"
  _agg_write_yml "$d/agg/ci-gt-ok.yml" "needs: [$_gt_xneeds, changes, conformance-core, conformance-docs, records-checks]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-gt-ok.yml" "$d/agg/cls-ok.sh" 3 2>&1); then echo "selftest PASS: AGG7 — needs: carrying the gate and the six cheap jobs beside the PG_NEEDED set -> OK"
  else echo "selftest FAIL: AGG7 — the widened needs: pair was rejected: $_agg_out"; sf=1; fi
  _agg_write_yml "$d/agg/ci-gt-nogate.yml" "needs: [secret-scan, sast, sbom, threat-obligation, uat-obligation, a11y-obligation, changes, conformance-core, conformance-docs]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-gt-nogate.yml" "$d/agg/cls-ok.sh" 3 2>&1); then echo "selftest FAIL: AGG8a — a needs: without the gate was NOT caught"; sf=1
  else case "$_agg_out" in *"missing from the aggregator's needs: gate"*) echo "selftest PASS: AGG8a — a needs: without the gate -> RED, on the 'missing from the aggregator's needs: gate' line" ;; *) echo "selftest FAIL: AGG8a — reds without the missing-gate line: $_agg_out"; sf=1 ;; esac; fi
  _agg_write_yml "$d/agg/ci-gt-nocheap.yml" "needs: [gate, secret-scan, sbom, threat-obligation, uat-obligation, a11y-obligation, changes, conformance-core, conformance-docs, records-checks]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-gt-nocheap.yml" "$d/agg/cls-ok.sh" 3 2>&1); then echo "selftest FAIL: AGG8b — a needs: without a cheap job (sast) was NOT caught"; sf=1
  else case "$_agg_out" in *"missing from the aggregator's needs: sast"*) echo "selftest PASS: AGG8b — a needs: without a cheap job -> RED, on the 'missing from the aggregator's needs: sast' line" ;; *) echo "selftest FAIL: AGG8b — reds without the missing-sast line: $_agg_out"; sf=1 ;; esac; fi
  _agg_write_yml "$d/agg/ci-gt-foreign.yml" "needs: [$_gt_xneeds, changes, conformance-core, conformance-docs, side-job]"
  if _agg_out=$(sh "$0" --aggregator-lock "$d/agg/ci-gt-foreign.yml" "$d/agg/cls-ok.sh" 3 2>&1); then echo "selftest FAIL: AGG9 — a foreign job in needs: was NOT caught"; sf=1
  else case "$_agg_out" in *"not allowed in the aggregator's needs: side-job"*) echo "selftest PASS: AGG9 — a job in needs: that neither PG_NEEDED nor the gate set names -> RED, on the 'not allowed' line" ;; *) echo "selftest FAIL: AGG9 — reds without the not-allowed line: $_agg_out"; sf=1 ;; esac; fi
  _st_mark GT

  # SA0-SA8, GT5x (SWAS-869) — the scheduled-anchor lock (check_scheduled_anchor, run by check_gate_shape). SA0 is the positive control on the real ci.yml; each mutant is a scratch copy of it (a
  # fixture job is appended with printf) and must red AND name its cause. GT5x: the GTM5 exemption is name-exact, so an always() job that is not nightly-report still owes the changes clause.
  mkdir -p "$d/sa"
  _sa_case() {  # <id> <mutant file> <needle> <what> -> the mutant must differ from the real ci.yml, then check_scheduled_anchor must name the needle
    if cmp -s "$_gt_real" "$d/sa/$2.yml"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; return 0; fi
    o=$(check_scheduled_anchor "$d/sa/$2.yml" 2>&1)
    if [ -z "$o" ]; then echo "selftest FAIL: $1 — $4 was NOT caught"; sf=1
    elif _has "$o" "$3"; then echo "selftest PASS: $1 — $4 -> RED, naming '$3'"
    else echo "selftest FAIL: $1 — $4 reds without naming '$3': $o"; sf=1; fi
  }
  if [ ! -f "$_gt_real" ] || [ ! -f "$_kr/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: SA0-SA8/GT5x — not a kit tree (no kit-source ci.yml)"
  else
    o=$(check_scheduled_anchor "$_gt_real" 2>&1)
    if [ -z "$o" ]; then echo "selftest PASS: SA0 — the real ci.yml: exactly the keys pull_request, push, schedule and workflow_dispatch, the last with no inputs, with one weekly cron, a nightly-report job holding issues: write and nothing else, no action or repo script, its if: and needs: exact, its text and its jq line pinned, the changes job's push lane entered on a push only"
    else echo "selftest FAIL: SA0 — the real ci.yml does not satisfy the scheduled-anchor lock: $o"; sf=1; fi
    # SA0b — a small fixture (printf-built, the nightly-report job cut from the real file with its needs: and PR_SCOPED_JOBS rewritten): another weekday and hour pass too, so the lock is not tied to the kit's own numbers
    { printf 'on:\n  pull_request:\n    types: [opened]\n  push:\n    branches: [main]\n  schedule:\n    - cron: %s\n  workflow_dispatch:\njobs:\n  a:\n    if: %s\n    runs-on: ubuntu-24.04\n' "'5 4 * * 2'" "github.event_name == 'pull_request' || github.ref != 'refs/heads/main'"
      printf '  changes:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: |\n%s\n%s\n%s\n%s\n            :\n            fi\n            exit 0\n          fi\n%s\n          echo "$ro" >> "$GITHUB_OUTPUT"\n  nightly-report:\n    needs:\n      - a\n      - changes\n' "$_SA_NONPR_OPEN" "$_SA_DOCS_FALSE" "$_SA_RO_FALSE" "$_SA_PUSH_LANE" "$_SA_RO_CALL"
      _sa_job "$_gt_real" nightly-report | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - / { next } { n = 0; print }' | sed 's/^\(          PR_SCOPED_JOBS: \).*$/\1a/'; } > "$d/sa/fx.yml"
    o=$(check_scheduled_anchor "$d/sa/fx.yml" 2>&1)
    if [ -z "$o" ]; then echo "selftest PASS: SA0b — the printf-built fixture (weekly cron on another weekday and hour, the real job text, a two-job needs: list) satisfies the lock"
    else echo "selftest FAIL: SA0b — the fixture does not satisfy the scheduled-anchor lock: $o"; sf=1; fi
    sed -e 's/^    needs:$/    needs: [a, changes]/' -e '/^      - a$/d' -e '/^      - changes$/d' "$d/sa/fx.yml" > "$d/sa/fxm.yml"
    o=$(check_scheduled_anchor "$d/sa/fxm.yml" 2>&1)
    if [ -z "$o" ]; then echo "selftest FAIL: SA0b-M — a flow-style needs: list on the fixture was NOT caught"; sf=1
    elif _has "$o" "scheduled-anchor SA5"; then echo "selftest PASS: SA0b-M — a flow-style needs: list on the fixture -> RED, naming 'scheduled-anchor SA5'"
    else echo "selftest FAIL: SA0b-M — reds without naming SA5: $o"; sf=1; fi
    sed '/^  schedule:$/,/^    - cron:/d' "$_gt_real" > "$d/sa/m1.yml"
    sed "s/- cron: '37 8 \* \* 1'/- cron: '37 8 * * *'/" "$_gt_real" > "$d/sa/m2.yml"
    awk '{ print } /^    - cron: / { print "  repository_dispatch:" }' "$_gt_real" > "$d/sa/m3.yml"
    awk '{ print } /^    - cron: / { print "  merge_group:" }' "$_gt_real" > "$d/sa/m3b.yml"
    _gt_inj nightly-report '{ print } j && /^      issues: write$/ { print "      contents: read" }' > "$d/sa/m4.yml"
    _gt_inj nightly-report '{ print } j && /^      issues: write$/ { print "      pull-requests: write" }' > "$d/sa/m5.yml"
    _gt_inj nightly-report '{ print } j && /^      issues: write$/ { print "      contents: write  # x" }' > "$d/sa/m5b.yml"
    _gt_inj nightly-report '{ print } j && /^      issues: write$/ { print "      contents: \047write\047" }' > "$d/sa/m5c.yml"
    _gt_inj nightly-report '{ print } j && /^    steps:$/ { print "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1" }' > "$d/sa/m6.yml"
    _gt_inj nightly-report '{ print } j && /^          set -eu$/ { print "          sh scripts/ci-time-report.sh" }' > "$d/sa/m7.yml"
    _gt_inj nightly-report 'j && /^    if: / { print "    if: github.event_name == \047schedule\047"; next } { print }' > "$d/sa/m8.yml"
    _gt_inj nightly-report 'j && /^    if: / { print "    if: always() && github.event_name != \047pull_request\047"; next } { print }' > "$d/sa/m9.yml"
    { cat "$_gt_real"; printf '  extra-job:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n'; } > "$d/sa/m10.yml"
    { cat "$_gt_real"; printf "  pr-only-extra:\n    runs-on: ubuntu-24.04\n    if: github.event_name == 'pull_request' || github.ref != 'refs/heads/main'\n    steps:\n      - run: echo x\n"; } > "$d/sa/m11.yml"
    _gt_inj nightly-report '{ print } j && /^          set -eu$/ { print "          echo ${{ github.event.head_commit.message }}" }' > "$d/sa/m12.yml"
    _gt_inj nightly-report '{ print } j && /^    steps:$/ { print "      - run: echo ${{ github.event.head_commit.message }}" }' > "$d/sa/m12b.yml"
    _gt_inj nightly-report '{ print } j && /^          set -eu$/ { print "          gh api repos/x/y" }' > "$d/sa/m13.yml"
    sed 's/\.value\.result as \$r/.value.outputs as $r/' "$_gt_real" > "$d/sa/m14.yml"
    sed 's/ and (\$r != "skipped" or (\$scoped | split(" ") | any(\. == \$k) | not))//' "$_gt_real" > "$d/sa/m14b.yml"
    sed 's/(\$r != "skipped" or (\$scoped | split(" ") | any(\. == \$k) | not))/$r != "skipped"/' "$_gt_real" > "$d/sa/m14c.yml"
    { cat "$_gt_real"; printf '  other-report:\n    needs: gate\n    if: always()\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n'; } > "$d/gt/m15.yml"
    sed 's/if \[ "\$EVENT" = "push" \] && \[ "\$GITHUB_REF"/if [ "$EVENT" != "pull_request" ] \&\& [ "$GITHUB_REF"/' "$_gt_real" > "$d/sa/m16.yml"
    _gt_inj changes '!d && j && /^            echo "docs_only=false"/ { d = 1; next } { print }' > "$d/sa/m17.yml"
    _sa_case SAM1 m1 "scheduled-anchor SA1" "the schedule: trigger dropped"
    _sa_case SAM2 m2 "scheduled-anchor SA1" "the cron made daily (* * *)"
    _sa_case SAM3 m3 "scheduled-anchor SA1" "an unlisted trigger (repository_dispatch:) added"
    _sa_case SAM3b m3b "scheduled-anchor SA1" "a merge_group: trigger added (the on: key set is exactly pull_request, push, schedule)"
    _sa_case SAM4 m4 "scheduled-anchor SA2" "contents: read added to nightly-report"
    _sa_case SAM5 m5 "scheduled-anchor SA2" "pull-requests: write added to nightly-report"
    _sa_case SAM5b m5b "scheduled-anchor SA2" "contents: write with a trailing comment added after issues: write"
    _sa_case SAM5c m5c "scheduled-anchor SA2" "contents: 'write' (a quoted value) added after issues: write"
    _sa_case SAM6 m6 "scheduled-anchor SA3" "an actions/checkout step in nightly-report"
    _sa_case SAM7 m7 "scheduled-anchor SA3" "a repo script (sh scripts/ci-time-report.sh) run by nightly-report"
    _sa_case SAM8 m8 "scheduled-anchor SA4" "always() dropped from nightly-report's if:"
    _sa_case SAM9 m9 "scheduled-anchor SA4" "nightly-report's if: widened to != 'pull_request'"
    _sa_case SAM10 m10 "scheduled-anchor SA5" "a job outside nightly-report's needs"
    _sa_case SAM11 m11 "scheduled-anchor SA6" "a PR-only job missing from PR_SCOPED_JOBS"
    _sa_case SAM12 m12 "scheduled-anchor SA7" "a workflow expression in the run body"
    _sa_case SAM12b m12b "scheduled-anchor SA7" "a workflow expression in a one-line '- run:' step"
    _sa_case SAM13 m13 "scheduled-anchor SA7" "a gh api call in the run body"
    _sa_case SAM14 m14 "scheduled-anchor SA7" "the jq line reading .value.outputs"
    _sa_case SAM14b m14b "scheduled-anchor SA7" "the jq line's skipped clause removed (the byte pin: every skip would read loud)"
    _sa_case SAM14c m14c "scheduled-anchor SA7" "the jq line's skipped clause made the old quiet filter, and \$r != \"skipped\" (the byte pin: an unexpected skip would read green)"
    # SA9 — the report's own jq filter, cut from the file and RUN on a sample needs object: a success and a PR-scoped skip are quiet; an unlisted skip, a failure, a cancelled job with an off-shape name and an unknown result are reported
    _sa_jqrun() {  # <workflow> -> the lines the report's jq filter prints for the sample needs object
      _sa_jf=$(awk -F"'" '/^          jq -r --arg scoped / { print $2; exit }' "$1")
      printf '{"a":{"result":"success"},"b":{"result":"skipped"},"c":{"result":"failure"},"pr":{"result":"skipped"},"Bad Name":{"result":"cancelled"},"u":{"result":"weird"}}' | jq -r --arg scoped pr "$_sa_jf" 2>&1 || :
    }
    _sa_want=$(printf '%s\n' '- b: skipped-unexpected' '- c: failure' '- off-shape-job-name: cancelled' '- u: unexpected')
    if ! command -v jq >/dev/null 2>&1; then echo "selftest SKIP: SA9 — it needs jq"
    else
      o=$(_sa_jqrun "$_gt_real")
      if [ "$o" = "$_sa_want" ]; then echo "selftest PASS: SA9 — the report's jq filter, run on a sample: a PR-scoped skip is quiet, an unlisted skip reads skipped-unexpected, failures and odd names are reported"
      else echo "selftest FAIL: SA9 — the report's jq filter printed: $(printf '%s' "$o" | tr '\n' '|')"; sf=1; fi
      _sa_loud=$(printf '%s\n' '- b: skipped-unexpected' '- c: failure' '- pr: skipped-unexpected' '- off-shape-job-name: cancelled' '- u: unexpected')
      o=$(_sa_jqrun "$d/sa/m14b.yml")
      if [ "$o" = "$_sa_loud" ]; then echo "selftest PASS: SA9-M — with the skipped clause removed every skip is loud: the PR-scoped job reads '- pr: skipped-unexpected' (a jq error could not satisfy this exact output)"
      else echo "selftest FAIL: SA9-M — the filter without its skipped clause printed: $(printf '%s' "$o" | tr '\n' '|')"; sf=1; fi
      _sa_quiet=$(printf '%s\n' '- c: failure' '- off-shape-job-name: cancelled' '- u: unexpected')
      o=$(_sa_jqrun "$d/sa/m14c.yml")
      if [ "$o" = "$_sa_quiet" ]; then echo "selftest PASS: SA9-Q — with the old quiet filter ('\$r != \"skipped\"') the unlisted skip '- b: skipped-unexpected' is missing from the output (the dangerous direction reads green, and SA9 sees it)"
      else echo "selftest FAIL: SA9-Q — the quiet-filter mutant printed: $(printf '%s' "$o" | tr '\n' '|')"; sf=1; fi
    fi
    _gt_m SAM15 m15 "status function" "GT5x — an always() job other than nightly-report without the changes-result clause (the exemption is name-exact)"
    _sa_case SAM16 m16 "scheduled-anchor SA8" "the changes job's push lane widened to any non-PR event"
    _sa_case SAM17 m17 "scheduled-anchor SA8" "the changes job's docs_only=false line dropped"
    # SA6 (SWAS-1421 E3) — records-checks counts as PR-scoped: its exact job-level if: is derived, so PR_SCOPED_JOBS must list it. SA6r — that is sound only while the changes job writes records_only=false on every non-PR event.
    sed 's/^\(          PR_SCOPED_JOBS: .*\) records-checks\(.*\)$/\1\2/' "$_gt_real" > "$d/sa/m18.yml"
    sed "/^  records-checks:\$/,/^    runs-on:/ s/records_only == 'true'/records_only != 'true'/" "$_gt_real" > "$d/sa/m19.yml"
    sed "/^  records-checks:\$/,/^    runs-on:/ s/records_only == 'true'/docs_only == 'true'/" "$_gt_real" > "$d/sa/m20.yml"
    awk -v f="$_SA_RO_FALSE" '$0 != f { print }' "$_gt_real" > "$d/sa/m21.yml"
    awk -v c="$_SA_RO_CALL" -v f="$_SA_RO_FALSE" '$0 == c { next } { print } $0 == f { print c }' "$_gt_real" > "$d/sa/m22.yml"
    if [ -n "$(_sa_job "$_gt_real" nightly-report | grep -E '^          PR_SCOPED_JOBS: (.* )?records-checks( .*)?$' || :)" ] && [ "$(_sa_job "$_gt_real" records-checks | grep -Fxc "    if: needs.changes.outputs.records_only == 'true'" || :)" = 1 ] && ! _has "$(check_scheduled_anchor "$_gt_real" 2>&1)" "scheduled-anchor SA6"; then
      echo "selftest PASS: SA6a — the real ci.yml lists records-checks in PR_SCOPED_JOBS, its job-level if: is exactly needs.changes.outputs.records_only == 'true', and SA6 and SA6r accept it"
    else echo "selftest FAIL: SA6a — records-checks is not listed with its exact if:, or SA6/SA6r rejects the real ci.yml"; sf=1; fi
    _sa_case SAM18 m18 "scheduled-anchor SA6" "records-checks missing from PR_SCOPED_JOBS (the derived set holds it, the literal does not)"
    _sa_case SAM19 m19 "scheduled-anchor SA6" "records-checks's if: made != 'true' (a near-miss is not derived as PR-scoped, so listing it reds)"
    _sa_case SAM20 m20 "scheduled-anchor SA6" "records-checks's if: made docs_only == 'true' (another output is not derived as PR-scoped, so listing it reds)"
    _sa_case SAM21 m21 "scheduled-anchor SA6r" "the changes job's non-PR records_only=false write dropped"
    _sa_case SAM22 m22 "scheduled-anchor SA6r" "the --records-only classifier call moved onto the non-PR path"
    # SAM23/SAM24 (SWAS-1421 review R3) — no other records_only output write in the job (a duplicate output key lets the later write win), and the non-PR branch ends in exit 0.
    awk -v f="$_SA_RO_FALSE" '{ print } $0 == f { print "            echo \"records_only=true\" >> \"$GITHUB_OUTPUT\"" }' "$_gt_real" > "$d/sa/m23.yml"
    awk 'NR > 1 { if (inch && !d && p == "            exit 0" && $0 == "          fi") d = 1; else print p } { if ($0 ~ /^  [A-Za-z0-9_-]+:$/) inch = ($0 == "  changes:"); p = $0 } END { print p }' "$_gt_real" > "$d/sa/m24.yml"
    _sa_case SAM23 m23 "scheduled-anchor SA6r" "an extra records_only=true output write inside the non-PR branch"
    _sa_case SAM24 m24 "scheduled-anchor SA6r" "the non-PR branch's exit 0 removed (the branch would fall through to the PR listing)"
    # RC-S7 (SWAS-1421 review R6) — records-checks's step lines are pinned byte for byte to the docs legs' own: a renamed step (here the third) reds the shape lock naming the step.
    awk '/^  records-checks:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^      - name: Owner-step marker sweep / { print "      - name: Owner-step marker sweep (renamed)"; next } { print }' "$_gt_real" > "$d/sa/rcs7.yml"
    if ! o=$(_recordschecks_jobs_shape "$_gt_real" 2>&1); then echo "selftest FAIL: RC-S7 — the real ci.yml does not satisfy the records-checks shape lock, so the mutant proves nothing: $o"; sf=1
    elif cmp -s "$_gt_real" "$d/sa/rcs7.yml"; then echo "selftest FAIL: RC-S7 — the mutant equals the original (nothing to mutate; the step name is not pinned)"; sf=1
    elif o=$(_recordschecks_jobs_shape "$d/sa/rcs7.yml" 2>&1); then echo "selftest FAIL: RC-S7 — a changed step name in records-checks was NOT caught"; sf=1
    elif _has "$o" "third step name is not byte for byte"; then echo "selftest PASS: RC-S7 — a changed records-checks step name -> RED, naming 'third step name is not byte for byte'"
    else echo "selftest FAIL: RC-S7 — a changed step name reds without naming the step: $o"; sf=1; fi
    # A1a-A1d (SWAS-1008 slice 3a, E57) — the A1 jobs bind the merge, and always run. Each mutant is a scratch copy of the real ci.yml (and, for d2, of ci-classify-changes.sh) and must differ from it, red AND name its cause.
    mkdir -p "$d/a1"
    _a1_cls="$_kr/conformance/ci-classify-changes.sh"
    _a1_case() {  # <id> <what> <needle> <mutant yml> <command: shape|lock|gate> [<mutant cls>] -> must differ from the original, red, and name the needle
      if cmp -s "$_gt_real" "$4"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; return 0; fi
      case "$5" in
        shape) o=$(_a1_jobs_shape "$4" 2>&1) && o="" ;;
        lock) o=$(sh "$0" --aggregator-lock "$4" "${6:-$_a1_cls}" 2>&1) && o="" ;;
        gate) o=$(check_gate_shape "$4" - 2>&1) && o="" ;;
      esac
      if [ -z "$o" ]; then echo "selftest FAIL: $1 — $2 was NOT caught"; sf=1
      elif _has "$o" "$3"; then echo "selftest PASS: $1 — $2 -> RED, naming '$3'"
      else echo "selftest FAIL: $1 — $2 reds without naming '$3': $o"; sf=1; fi
    }
    # A1a/A1b: the real ci.yml has the pinned shape (step one fixed and exit 0; every later step carries the exact if:, so in scope they all run) and the aggregator lock reads it green.
    if o=$(_a1_jobs_shape "$_gt_real" 2>&1); then echo "selftest PASS: A1a — the real ci.yml: both A1 jobs run on every graded run, step one prints the fixed line and reads only its bound env, every later step carries the exact != 'false' if:, and no cell step carries any other if: (so with the trigger true they all run)"
    else echo "selftest FAIL: A1a — the real ci.yml breaks the A1 job shape: $o"; sf=1; fi
    # A1c: the fast exit must not fire when in scope, and step one must not print the out-of-scope line whatever its input
    sed "s/a1_trigger != 'false'/a1_trigger == 'true'/" "$_gt_real" > "$d/a1/c1.yml"
    awk '/^        if: needs.changes.outputs.a1_trigger != .false.$/ { n++; if (n == 3) next } { print }' "$_gt_real" > "$d/a1/c2.yml"
    sed 's/if \[ "\$A1_TRIGGER" = false \]; then/if true; then/' "$_gt_real" > "$d/a1/c3.yml"
    sed "s/a1_full != 'false'/a1_full == 'true'/" "$_gt_real" > "$d/a1/c4.yml"
    _a1_case A1c1 "a cell step's if: made == 'true'" "a1-jobs-shape" "$d/a1/c1.yml" shape
    _a1_case A1c2 "the if: dropped from one cell step" "a1-jobs-shape" "$d/a1/c2.yml" shape
    _a1_case A1c3 "step one printing the out-of-scope line whatever its input" "a1-jobs-shape" "$d/a1/c3.yml" shape
    _a1_case A1c4 "the full job's steps made == 'true'" "a1-jobs-shape" "$d/a1/c4.yml" shape
    # A1d1/A1d4: a job dropped from needs: only -> the set-equality leg reds
    sed 's/, a1-premise, a1-premise-full\]/, a1-premise-full]/' "$_gt_real" > "$d/a1/d1.yml"
    sed 's/, a1-premise, a1-premise-full\]/, a1-premise]/' "$_gt_real" > "$d/a1/d4a.yml"
    _a1_case A1d1 "a1-premise dropped from the aggregator's needs: only" "missing from the aggregator's needs: a1-premise" "$d/a1/d1.yml" lock
    _a1_case A1d4a "a1-premise-full dropped from the aggregator's needs: only" "missing from the aggregator's needs: a1-premise-full" "$d/a1/d4a.yml" lock
    # A1d2/A1d4: dropped from needs: AND PG_NEEDED, with the exemption marker restored on its job -> the two older legs pass, AGG-A1 reds
    sed 's/ a1-premise a1-premise-full conformance/ a1-premise-full conformance/' "$_a1_cls" > "$d/a1/cls-d2.sh"
    sed 's/ a1-premise a1-premise-full conformance/ a1-premise conformance/' "$_a1_cls" > "$d/a1/cls-d4b.sh"
    sed -e 's/, a1-premise, a1-premise-full\]/, a1-premise-full]/' -e "/^  a1-premise:\$/,/^    timeout-minutes/ s/^\\(    if: .*\\)\$/\\1   # not a required check -> a job-level skip is safe/" "$_gt_real" > "$d/a1/d2.yml"
    sed -e 's/, a1-premise, a1-premise-full\]/, a1-premise]/' -e "/^  a1-premise-full:\$/,/^    timeout-minutes/ s/^\\(    if: .*\\)\$/\\1   # not a required check -> a job-level skip is safe/" "$_gt_real" > "$d/a1/d4b.yml"
    _a1_case A1d2 "a1-premise dropped from needs: and PG_NEEDED with the marker restored" "AGG-A1" "$d/a1/d2.yml" lock "$d/a1/cls-d2.sh"
    _a1_case A1d4b "a1-premise-full dropped from needs: and PG_NEEDED with the marker restored" "AGG-A1" "$d/a1/d4b.yml" lock "$d/a1/cls-d4b.sh"
    # A1d3/A1d4c: a result dropped from the light step's RESULTS -> GTM8 reds
    sed 's/ [$]{{ needs\.a1-premise\.result }}//' "$_gt_real" > "$d/a1/d3.yml"
    sed 's/ [$]{{ needs\.a1-premise-full\.result }}//' "$_gt_real" > "$d/a1/d4c.yml"
    _a1_case A1d3 "a1-premise's result dropped from RESULTS" "RESULTS must be written out" "$d/a1/d3.yml" gate
    _a1_case A1d4c "a1-premise-full's result dropped from RESULTS" "RESULTS must be written out" "$d/a1/d4c.yml" gate
    # A1e1-A1e6 (review N2): a masked A1 job is not a binding one. continue-on-error on either job or on one of its steps, and a `|| true`, `|| :` or `|| exit 0` on a cell step, each turn a red proof into a green job.
    awk '{ print } /^  a1-premise:$/ { print "    continue-on-error: true" }' "$_gt_real" > "$d/a1/e1.yml"
    awk '{ print } /^        run: sh scripts\/a1-premise\.sh --selftest$/ { print "        continue-on-error: true" }' "$_gt_real" > "$d/a1/e2.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: sh scripts\/a1-premise.sh --selftest || true/' "$_gt_real" > "$d/a1/e3.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: sh scripts\/a1-premise.sh --selftest || :/' "$_gt_real" > "$d/a1/e4.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: sh scripts\/a1-premise.sh --selftest || exit 0/' "$_gt_real" > "$d/a1/e5.yml"
    awk '{ print } /^  a1-premise-full:$/ { print "    continue-on-error: true" }' "$_gt_real" > "$d/a1/e6.yml"
    _a1_case A1e1 "continue-on-error at the job level of a1-premise" "continue-on-error" "$d/a1/e1.yml" shape
    _a1_case A1e2 "continue-on-error on a step of a1-premise" "continue-on-error" "$d/a1/e2.yml" shape
    _a1_case A1e3 "|| true on an A1 cell step" "masking" "$d/a1/e3.yml" shape
    _a1_case A1e4 "|| : on an A1 cell step" "masking" "$d/a1/e4.yml" shape
    _a1_case A1e5 "|| exit 0 on an A1 cell step" "masking" "$d/a1/e5.yml" shape
    _a1_case A1e6 "continue-on-error at the job level of a1-premise-full" "continue-on-error" "$d/a1/e6.yml" shape
    # A1e7-A1e13 (review, widened N2): variable spacing, a closing paren after the masking word, a quoted key, and the same two masks inside a1-premise-full's own steps
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: sh scripts\/a1-premise.sh --selftest ||  exit  0/' "$_gt_real" > "$d/a1/e7.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: sh scripts\/a1-premise.sh --selftest ||true/' "$_gt_real" > "$d/a1/e8.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: (sh scripts\/a1-premise.sh --selftest || true)/' "$_gt_real" > "$d/a1/e9.yml"
    sed 's/^        run: sh scripts\/a1-premise\.sh --selftest$/        run: (sh scripts\/a1-premise.sh --selftest || :)/' "$_gt_real" > "$d/a1/e10.yml"
    awk '{ print } /^        run: sh scripts\/a1-premise\.sh --selftest$/ { print "        \"continue-on-error\": true" }' "$_gt_real" > "$d/a1/e11.yml"
    awk '{ print } /^        if: needs\.changes\.outputs\.a1_full != .false.$/ { print "        continue-on-error: true" }' "$_gt_real" > "$d/a1/e12.yml"
    sed 's/^          done < "\$a1\/profiles\.txt"$/          done < "$a1\/profiles.txt" || true/' "$_gt_real" > "$d/a1/e13.yml"
    _a1_case A1e7 "||  exit  0 (variable spaces) on an A1 cell step" "masking" "$d/a1/e7.yml" shape
    _a1_case A1e8 "||true (no space) on an A1 cell step" "masking" "$d/a1/e8.yml" shape
    _a1_case A1e9 "|| true) (closing paren) on an A1 cell step" "masking" "$d/a1/e9.yml" shape
    _a1_case A1e10 "|| :) (closing paren) on an A1 cell step" "masking" "$d/a1/e10.yml" shape
    _a1_case A1e11 "a quoted \"continue-on-error\": key on a step of a1-premise" "continue-on-error" "$d/a1/e11.yml" shape
    _a1_case A1e12 "continue-on-error on a step of a1-premise-full" "continue-on-error" "$d/a1/e12.yml" shape
    _a1_case A1e13 "|| true on a line of a1-premise-full's loop" "masking" "$d/a1/e13.yml" shape
    # PP-BIND and HP-SCOPE (SWAS-1050 S1a, E57's route for the plant-proof job) — written red-first: on the base the job and the lock they read do not exist. The lock is _plantproof_jobs_shape (it prints "FAIL: pp-jobs-shape — ..."
    # lines), and the aggregator lock's AGG-PP leg names the job the way AGG-A1 names the A1 jobs. Each mutant is a scratch copy of the real ci.yml (and, for M4, of ci-classify-changes.sh) and must differ from it, red AND name its cause.
    mkdir -p "$d/pp"
    _ppb_case() {  # <id> <what> <needle> <mutant yml> <command: shape|lock|gate> [<mutant cls>] -> must differ from the original, red, and name the needle
      if cmp -s "$_gt_real" "$4"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; return 0; fi
      case "$5" in
        shape) o=$(_plantproof_jobs_shape "$4" 2>&1) && o="" ;;
        lock) o=$(sh "$0" --aggregator-lock "$4" "${6:-$_a1_cls}" 2>&1) && o="" ;;
        gate) o=$(check_gate_shape "$4" - 2>&1) && o="" ;;
      esac
      if [ -z "$o" ]; then echo "selftest FAIL: $1 — $2 was NOT caught"; sf=1
      elif _has "$o" "$3"; then echo "selftest PASS: $1 — $2 -> RED, naming '$3'"
      else echo "selftest FAIL: $1 — $2 reds without naming '$3': $o"; sf=1; fi
    }
    # PP-BIND: the real pair binds the job three ways: it is in the aggregator's needs:, in PG_NEEDED, and its result is in the light step's RESULTS
    _ppb_needs=$(grep -E '^ *needs: \[.*\]$' "$_gt_real" || :)
    _ppb_pg=$(grep -E "^PG_NEEDED='" "$_a1_cls" || :)
    if _has "$_ppb_needs" ", plant-proof" && _has "$_ppb_pg" " plant-proof " && grep -qF '${{ needs.plant-proof.result }}' "$_gt_real"; then
      echo "selftest PASS: PP-BIND — plant-proof is in the aggregator's needs:, in PG_NEEDED and in the light step's RESULTS"
    else echo "selftest FAIL: PP-BIND — plant-proof is missing from the aggregator's needs:, from PG_NEEDED or from the light step's RESULTS"; sf=1; fi
    # M4: dropped from needs: AND PG_NEEDED, the exemption marker restored on its job -> the two older legs pass, AGG-PP reds
    sed 's/ plant-proof / /' "$_a1_cls" > "$d/pp/cls-m4.sh"
    sed -e 's/, plant-proof,/,/' -e "/^  plant-proof:\$/,/^    timeout-minutes/ s/^\\(    if: .*\\)\$/\\1   # not a required check -> a job-level skip is safe/" "$_gt_real" > "$d/pp/m4.yml"
    if cmp -s "$_a1_cls" "$d/pp/cls-m4.sh"; then echo "selftest FAIL: PP-BIND-M4 — the classifier mutant equals the original (the PG_NEEDED edit applied to nothing)"; sf=1; fi   # R7: the mutant of the classifier must differ too
    _ppb_case PP-BIND-M4 "plant-proof dropped from needs: and PG_NEEDED with the marker restored" "AGG-PP" "$d/pp/m4.yml" lock "$d/pp/cls-m4.sh"
    # M5: its result dropped from the light step's RESULTS -> GTM8 reds
    sed 's/ [$]{{ needs\.plant-proof\.result }}//' "$_gt_real" > "$d/pp/m5.yml"
    _ppb_case PP-BIND-M5 "plant-proof's result dropped from RESULTS" "RESULTS must be written out" "$d/pp/m5.yml" gate
    # HP-SCOPE: the real ci.yml has the pinned shape: the job-level if: is the !cancelled() form, step one (PP scope) binds only JOIN_RESULT and prints only the fixed lines, step two (PP scope check) is the pinned literal-if: FAIL step, every step from the third carries the != 'false' if:, and no run: body names needs (HP-SCOPE-RUN)
    if o=$(_plantproof_jobs_shape "$_gt_real" 2>&1); then echo "selftest PASS: HP-SCOPE — the real ci.yml: plant-proof's job-level if: carries !cancelled(), step one binds only JOIN_RESULT, step two is the pinned PP scope check, every step from the third carries the != 'false' if:, and no run: body names needs"
    else echo "selftest FAIL: HP-SCOPE — the real ci.yml breaks the plant-proof job shape: $o"; sf=1; fi
    # _ppm_ins <out> <line> [<line2>]: the real ci.yml with <line> (then <line2>) added right after the PP compare step's summary line, so inside that step's run: body (HP-SCOPE-RUN's mutants)
    _ppm_ins() {
      awk -v a="$2" -v b="${3-}" -v n="$#" '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } { print } j && $0 == "          cat \"$RUNNER_TEMP/pp-compare.txt\" >> \"$GITHUB_STEP_SUMMARY\"" { print a; if (n == 3) print b }' "$_gt_real" > "$1"
    }
    # M11: a step from the third on gets its if: made == 'true' (the fast exit would fire when in scope)
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^        if: steps[.]scope[.]outputs[.]in_scope != .false.$/ { sub(/!= .false.$/, "== '"'"'true'"'"'") } { print }' "$_gt_real" > "$d/pp/m11.yml"
    # M12: step two's if: loses its boolean clause (a skipped join on a code run passes as out of scope)
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^        if: steps[.]scope[.]outputs[.]in_scope == .false. &&/ { print "        if: steps.scope.outputs.in_scope == '"'"'false'"'"' && false"; next } { print }' "$_gt_real" > "$d/pp/m12.yml"
    # M40: !cancelled() dropped from the job-level if: (a skipped or failed needs: job would skip this one too)
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^    if: / { sub(/!cancelled[(][)] && /, "") } { print }' "$_gt_real" > "$d/pp/m40.yml"
    # M41: step one maps a failure join to out of scope (its skipped test becomes "not success")
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^ *elif \[ "\$JOIN_RESULT" = skipped \]/ { sub(/"\$JOIN_RESULT" = skipped/, "\"$JOIN_RESULT\" != success") } { print }' "$_gt_real" > "$d/pp/m41.yml"
    # M42: step two's docs_only test becomes != 'false' (an empty or missing output reads as docs-only, so a code run passes as out of scope)
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^        if: steps[.]scope[.]outputs[.]in_scope == .false. &&/ { sub(/docs_only == .true./, "docs_only != '"'"'false'"'"'") } { print }' "$_gt_real" > "$d/pp/m42.yml"
    # M43: step two exits 0 (the FAIL step cannot red)
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0; s2 = 0 } j && /^      - / { s2 = ($0 == "      - name: PP scope check") } j && s2 && /^          exit 1$/ { sub(/1$/, "0") } { print }' "$_gt_real" > "$d/pp/m43.yml"
    # M44: step two deleted
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0; skip = 0 } j && /^      - / { skip = ($0 == "      - name: PP scope check") } j && skip { next } { print }' "$_gt_real" > "$d/pp/m44.yml"
    # M45: step one gets an if:
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && $0 == "        id: scope" { print; print "        if: always()"; next } { print }' "$_gt_real" > "$d/pp/m45.yml"
    # M46: DOCS_ONLY restored to step one's env:
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^          JOIN_RESULT: / { print; print "          DOCS_ONLY: ${{ needs.changes.outputs.docs_only }}"; next } { print }' "$_gt_real" > "$d/pp/m46.yml"
    # M47: every step from the third on deleted, leaving only the two scope steps
    awk '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0; ins = 0; sn = 0 } j && /^    steps:[ \t]*$/ { ins = 1 } j && ins && /^      - / { sn++ } j && ins && sn >= 3 { next } { print }' "$_gt_real" > "$d/pp/m47.yml"
    # M48 (spaced), M48b (spaceless), M48c (toJSON(needs)), M48e (a blank line first), M48f (a } inside the expression): a needs reference in the compare step's run: body
    _ppm_ins "$d/pp/m48.yml" '          echo "${{ needs.changes.outputs.docs_only }}"'
    _ppm_ins "$d/pp/m48b.yml" '          echo "${{needs.changes.outputs.docs_only}}"'
    _ppm_ins "$d/pp/m48c.yml" "          echo '\${{ toJSON(needs) }}'"
    _ppm_ins "$d/pp/m48e.yml" "" '          echo "${{ needs.changes.outputs.docs_only }}"'
    _ppm_ins "$d/pp/m48f.yml" "          echo \"\${{ format('{0}', needs.changes.outputs.docs_only) }}\""
    # M48d: a new step written step-first (- run:) carrying the pinned later-step if:, added before the checkout (only HP-SCOPE-RUN can red it)
    _ppm_if="        if: steps.scope.outputs.in_scope != 'false'"
    awk -v l1='      - run: echo "${{ needs.changes.outputs.docs_only }}"' -v l2="$_ppm_if" '/^  plant-proof:$/ { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && !done && index($0, "      - uses: actions/checkout@") == 1 { print l1; print l2; done = 1 } { print }' "$_gt_real" > "$d/pp/m48d.yml"
    _ppb_case HP-SCOPE-M11 "a step from the third on with its if: made == 'true'" "every step from the third" "$d/pp/m11.yml" shape
    _ppb_case HP-SCOPE-M12 "step two's if: losing its boolean clause" "second step" "$d/pp/m12.yml" shape
    _ppb_case HP-SCOPE-M40 "!cancelled() dropped from the job-level if:" "job-level if:" "$d/pp/m40.yml" shape
    _ppb_case HP-SCOPE-M41 "step one mapping a failure join to in_scope=false" "first step" "$d/pp/m41.yml" shape
    _ppb_case HP-SCOPE-M42 "step two's docs_only test made != 'false'" "second step" "$d/pp/m42.yml" shape
    _ppb_case HP-SCOPE-M43 "step two exiting 0" "second step" "$d/pp/m43.yml" shape
    _ppb_case HP-SCOPE-M44 "step two deleted" "second step" "$d/pp/m44.yml" shape
    _ppb_case HP-SCOPE-M45 "an if: given to step one" "first step" "$d/pp/m45.yml" shape
    _ppb_case HP-SCOPE-M46 "DOCS_ONLY restored to step one's env:" "first step" "$d/pp/m46.yml" shape
    _ppb_case HP-SCOPE-M47 "every step from the third on deleted" "step(s): none" "$d/pp/m47.yml" shape
    _ppb_case HP-SCOPE-M48 "a spaced needs expression in the compare step's run:" "HP-SCOPE-RUN" "$d/pp/m48.yml" shape
    _ppb_case HP-SCOPE-M48b "a spaceless needs expression in a run:" "HP-SCOPE-RUN" "$d/pp/m48b.yml" shape
    _ppb_case HP-SCOPE-M48c "toJSON(needs) in a run:" "HP-SCOPE-RUN" "$d/pp/m48c.yml" shape
    _ppb_case HP-SCOPE-M48d "a step-first - run: step naming needs" "HP-SCOPE-RUN" "$d/pp/m48d.yml" shape
    _ppb_case HP-SCOPE-M48e "a blank line, then a needs expression, in a run: body" "HP-SCOPE-RUN" "$d/pp/m48e.yml" shape
    _ppb_case HP-SCOPE-M48f "a } inside the expression naming needs in a run:" "HP-SCOPE-RUN" "$d/pp/m48f.yml" shape
    # PP-EXIST (SWAS-1050 S1a fix round 1, R2's M2 and R8): in the shard and in the join, PP-EXIST names exactly the paths the planting step writes, and the planting step stages exactly those paths (git add --, never -A). A planting step that is gone writes nothing, so the cell reds.
    _ppx_check() {  # <yml> -> rc 0 iff, in both brownfield jobs, written paths == PP-EXIST's list == the staged list, and they are not empty; prints the first break
      for _ppx_j in artifact-gate-brownfield-shard artifact-gate-brownfield; do
        _ppx_b=$(_a1_block "$1" "$_ppx_j")
        _ppx_pl=$(printf '%s\n' "$_ppx_b" | awk '/^      - name: Plant the populated-adopter/ { on = 1; next } on && /^      - / { exit } on')
        _ppx_w=$(printf '%s\n' "$_ppx_pl" | sed -n 's/^.* > \([A-Za-z0-9_./-]*\)$/\1/p' | sort | tr '\n' ' ')
        _ppx_a=$(printf '%s\n' "$_ppx_pl" | sed -n 's/^.* add -- //p' | tr ' ' '\n' | sort | tr '\n' ' ')
        _ppx_e=$(printf '%s\n' "$_ppx_b" | awk '/^      - name: PP-EXIST/ { on = 1; next } on && /^      - / { exit } on' | sed -n 's/^ *for pp_f in \(.*\); do$/\1/p' | tr ' ' '\n' | sort | tr '\n' ' ')
        if [ -z "$_ppx_w" ]; then echo "FAIL: pp-exist — $_ppx_j has no planting step that writes a file"; return 1; fi
        if [ "$_ppx_w" != "$_ppx_e" ]; then echo "FAIL: pp-exist — $_ppx_j: PP-EXIST names [$_ppx_e] but the planting step writes [$_ppx_w]"; return 1; fi
        if [ "$_ppx_w" != "$_ppx_a" ]; then echo "FAIL: pp-exist — $_ppx_j: the planting step stages [$_ppx_a] (git add -- <the plant list>) but writes [$_ppx_w]"; return 1; fi
      done
      return 0
    }
    if o=$(_ppx_check "$_gt_real" 2>&1); then echo "selftest PASS: PP-EXIST — in the brownfield shard and join, PP-EXIST names exactly the paths the planting step writes, and the planting step stages exactly those paths"
    else echo "selftest FAIL: PP-EXIST — $o"; sf=1; fi
    awk '/^  artifact-gate-brownfield:$/ { j = 1 } j && /^      - name: Plant the populated-adopter/ { skip = 1; next } skip && /^      - / { skip = 0 } !skip { print }' "$_gt_real" > "$d/pp/m2.yml"
    if cmp -s "$_gt_real" "$d/pp/m2.yml"; then echo "selftest FAIL: PP-EXIST-M2 — the mutant equals the original (nothing to mutate; the planting step is not pinned)"; sf=1
    elif o=$(_ppx_check "$d/pp/m2.yml" 2>&1); then echo "selftest FAIL: PP-EXIST-M2 — the planting step dropped from the join was NOT caught"; sf=1
    elif _has "$o" "FAIL: pp-exist"; then echo "selftest PASS: PP-EXIST-M2 — the planting step dropped from the join -> RED, naming 'pp-exist'"
    else echo "selftest FAIL: PP-EXIST-M2 — reds without naming 'pp-exist': $o"; sf=1; fi
    # ---- SWAS-1050 S1b (the design section 5 S1b as amended by erratum E2) — written red-first: on the base neither S1b job, the dispatch twins, the planted-tree hand-off, the main-only refusals nor the PR-scoped
    # jobs' new clause exist, so every cell below reds. A mutant cell first requires the REAL file to satisfy its check (a mutant proves nothing against a base that already fails), then a scratch copy that differs, red AND naming its cause.
    # The two jobs are shape-c-proof (PVC-RUN, PAC-RUN, PVC-NEG, PAC-NEG, PVC-EXIST) and aa-undef-proof (AA-UNDEF). The checks read the live ci.yml in selftest, like PP-EXIST and HP-SCOPE above.
    mkdir -p "$d/s1b"
    _S1B_JOBS="shape-c-proof aa-undef-proof"
    _S1B_IF="    if: \${{ !cancelled() && needs.changes.result == 'success' && needs.changes.outputs.push_graded != 'true' }}"
    _S1B_STEPIF="        if: steps.scope.outputs.in_scope != 'false'"
    _S1B_TREE="plant-proof-bf-tree"
    _S1B_GUARD='            if [ "$REF" != refs/heads/main ]; then echo "FAIL: a non-pull-request run counts on refs/heads/main only, not $REF" >&2; exit 1; fi'
    _S1B_REFUSE='        run: '\''if [ "$EVENT" != pull_request ]; then echo "FAIL: this job grades pull requests only, and a run off main reds it" >&2; exit 1; fi'\'''
    _S1B_PRIF="    if: github.event_name == 'pull_request' || github.ref != 'refs/heads/main'"
    _S1B_DREF_JOBS="backlog-presence threat-obligation uat-obligation a11y-obligation ceremony-binding review-lane loop-state"
    _s1b_hdr() { _sa_job "$1" "$2" | awk '/^    steps:[ \t]*$/ { exit } { print }'; }   # <yml> <job> -> the job's lines above steps:
    _s1b_stp() { _sa_job "$1" "$2" | awk '/^    steps:[ \t]*$/ { s = 1; next } s'; }   # <yml> <job> -> the job's lines below steps:
    _s1b_mut() {  # <id> <what> <needle> <mutant file> <check fn> [<real file>] -> the real file must satisfy the check, the mutant must differ, red and name the needle
      _s1m_real=${6:-$_gt_real}
      if ! o=$("$5" "$_s1m_real" 2>&1); then echo "selftest FAIL: $1 — the real file does not satisfy $5, so the mutant proves nothing: $o"; sf=1; return 0; fi
      if cmp -s "$_s1m_real" "$4"; then echo "selftest FAIL: $1 — the mutant equals the original (nothing to mutate; the line is not pinned)"; sf=1; return 0; fi
      if o=$("$5" "$4" 2>&1); then echo "selftest FAIL: $1 — $2 was NOT caught"; sf=1
      elif _has "$o" "$3"; then echo "selftest PASS: $1 — $2 -> RED, naming '$3'"
      else echo "selftest FAIL: $1 — $2 reds without naming '$3': $o"; sf=1; fi
    }
    _s1b_pos() {  # <id> <pass text> <check fn> [<real file>] -> the real file must satisfy the check
      if o=$("$3" "${4:-$_gt_real}" 2>&1); then echo "selftest PASS: $1 — $2"; else echo "selftest FAIL: $1 — the real file breaks it: $o"; sf=1; fi
    }
    # HP-SCOPE extended (M11, M12): both S1b jobs bind the merge, always report, wait on the join, and are out of scope only on a literal false a1_full
    _s1b_scope_shape() {  # <yml> -> rc 0 iff both S1b jobs have the pinned job-level if:, needs:, step one and != 'false' step ifs
      _s1_rc=0
      for _s1_j in $_S1B_JOBS; do
        _s1_h=$(_s1b_hdr "$1" "$_s1_j"); _s1_s=$(_s1b_stp "$1" "$_s1_j")
        if [ -z "$_s1_h" ]; then echo "FAIL: s1b-jobs-shape — the job $_s1_j is missing"; _s1_rc=1; continue; fi
        if ! printf '%s\n' "$_s1_h" | grep -Fxq -- "$_S1B_IF"; then echo "FAIL: s1b-jobs-shape — $_s1_j's job-level if: is not the !cancelled() form"; _s1_rc=1; fi
        _s1_nd=$(printf '%s\n' "$_s1_h" | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - / { print $2; next } n { n = 0 }' | sort | tr '\n' ' ')
        for _s1_nn in changes artifact-gate-brownfield; do
          case " $_s1_nd " in
            *" $_s1_nn "*) : ;;
            *) echo "FAIL: s1b-jobs-shape — $_s1_j's needs: must list changes and artifact-gate-brownfield as a block list (found: ${_s1_nd:-none})"; _s1_rc=1 ;;
          esac
        done
        _s1_one=$(printf '%s\n' "$_s1_s" | awk '/^      - / { n++ } n == 1')
        for _s1_t in '        id: scope' '          A1_FULL: ${{ needs.changes.outputs.a1_full }}' '          JOIN_RESULT: ${{ needs.artifact-gate-brownfield.result }}'; do
          if ! printf '%s\n' "$_s1_one" | grep -Fxq -- "$_s1_t"; then echo "FAIL: s1b-jobs-shape — $_s1_j's step one lacks the line [$_s1_t]"; _s1_rc=1; fi
        done
        for _s1_t in 'if [ "$A1_FULL" = false ]; then' 'elif [ "$JOIN_RESULT" = success ]; then' 'S1B-PROOF: out of scope' 'S1B-PROOF: in scope' 'S1B-PROOF: FAIL'; do
          if ! printf '%s\n' "$_s1_one" | grep -Fq -- "$_s1_t"; then echo "FAIL: s1b-jobs-shape — $_s1_j's step one lacks [$_s1_t]"; _s1_rc=1; fi
        done
        _s1_bad=$(printf '%s\n' "$_s1_s" | awk -v w="$_S1B_STEPIF" '/^      - / { if (n >= 2 && !ok) bad++; n++; ok = 0; next } n >= 2 && $0 == w { ok = 1 } END { if (n >= 2 && !ok) bad++; if (n < 2) bad++; print bad + 0 }')
        if [ "$_s1_bad" != 0 ]; then echo "FAIL: s1b-jobs-shape — in $_s1_j, $_s1_bad later step(s) lack the exact if: steps.scope.outputs.in_scope != 'false' (or the job has no later step)"; _s1_rc=1; fi
      done
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos HP-SCOPE2 "the real ci.yml: both S1b jobs carry the !cancelled() if:, wait on changes and the join, print the fixed step-one lines from their bound env and carry the != 'false' if: on every later step" _s1b_scope_shape
    for _s1_j in $_S1B_JOBS; do
      awk -v j="  $_s1_j:" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^        if: steps[.]scope[.]outputs[.]in_scope != .false.$/ { sub(/!= .false.$/, "== \047true\047") } { print }' "$_gt_real" > "$d/s1b/m11-$_s1_j.yml"
      awk -v j="  $_s1_j:" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^ *if \[ "\$A1_FULL" = false \]; then/ { sub(/if .*; then/, "if true; then") } { print }' "$_gt_real" > "$d/s1b/m12-$_s1_j.yml"
      _s1b_mut "HP-SCOPE2-M11 [$_s1_j]" "a later step's if: made == 'true'" "s1b-jobs-shape" "$d/s1b/m11-$_s1_j.yml" _s1b_scope_shape
      _s1b_mut "HP-SCOPE2-M12 [$_s1_j]" "step one printing the out-of-scope line whatever its input" "s1b-jobs-shape" "$d/s1b/m12-$_s1_j.yml" _s1b_scope_shape
    done
    # HP-SCOPE-AA (SWAS-1050 E17): aa-undef-proof's scope step pinned as plant-proof's is, by _aaundef_jobs_shape (it prints "FAIL: aa-jobs-shape — ..." lines, and runs in the aggregator lock too). Each mutant is a scratch copy of the real ci.yml
    # that must differ, red AND name its own leg. The mutants of the lock's own code (M164 to M171, M175 to M178) are hand mutants run by the conductor, not cells here (this file has no in-selftest runner for code mutants).
    mkdir -p "$d/aa"
    _aa_ins() {  # <out> <anchor line> <added line> -> the real ci.yml with <added line> right after the FIRST line of the aa-undef-proof job that equals <anchor line>
      awk -v anc="$2" -v add="$3" '$0 == "  aa-undef-proof:" { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } { print } j && !done && $0 == anc { print add; done = 1 }' "$_gt_real" > "$1"
    }
    _aa_kmi() {  # <out> <added line> -> the real ci.yml with <added line> right after the kitmerge step's if: line
      awk -v add="$2" -v pin="$_S1B_STEPIF" '$0 == "  aa-undef-proof:" { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } { print } j && $0 == "        id: kitmerge" { k = 1; next } j && k && $0 == pin { print add; k = 0 }' "$_gt_real" > "$1"
    }
    _aa_ins "$d/aa/tail.yml" '          fi' '          echo "in_scope=false" >> "$GITHUB_OUTPUT"'
    _aa_ins "$d/aa/s1if.yml" '        id: scope' '        if: always()'
    awk -v pin="$_S1B_STEPIF" '$0 == "  aa-undef-proof:" { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && !done && $0 == pin { done = 1; next } { print }' "$_gt_real" > "$d/aa/noif2.yml"
    _aa_kmi "$d/aa/twoif.yml" '        if: always()'
    _aa_ins "$d/aa/coej.yml" '    timeout-minutes: 120' '    continue-on-error: true'
    _aa_kmi "$d/aa/coes.yml" '        continue-on-error: true'
    _aa_kmi "$d/aa/coeq.yml" '        "continue-on-error": true'
    sed 's/^  aa-undef-proof:$/  aa-undef-proof-x:/' "$_gt_real" > "$d/aa/gone.yml"
    awk '$0 == "  aa-undef-proof:" { j = 1; print; next } j && /^  [A-Za-z0-9_-]+:/ { j = 0 } j && /^    if: / { sub(/!cancelled[(][)] && /, "") } { print }' "$_gt_real" > "$d/aa/jif.yml"
    _aa_ins "$d/aa/mark.yml" '    timeout-minutes: 120' '    # not a required check -> a job-level skip is safe'
    _aa_ins "$d/aa/run.yml" '          cat "$RUNNER_TEMP/aa-compare.txt"' '          echo "${{ needs.changes.outputs.a1_full }}"'
    _s1b_pos HP-AA "the real ci.yml: aa-undef-proof's job-level if: carries !cancelled(), it has no not-required marker, step one is the pinned S1B proof scope step byte for byte, every step from the second carries the != 'false' if:, no continue-on-error, and no run: body names needs" _aaundef_jobs_shape
    _s1b_mut HP-AA-TAIL "a second in_scope=false writer added to step one" "first step" "$d/aa/tail.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-S1IF "an if: given to step one" "first step" "$d/aa/s1if.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-NOIF2 "the checkout (step two) with its if: removed" "every step from the second" "$d/aa/noif2.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-TWOIF "the kitmerge step with a second if:" "every step from the second" "$d/aa/twoif.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-COEJ "continue-on-error at the job level" "continue-on-error" "$d/aa/coej.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-COES "continue-on-error on the kitmerge step" "continue-on-error" "$d/aa/coes.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-COEQ "a quoted continue-on-error key on the kitmerge step" "continue-on-error" "$d/aa/coeq.yml" _aaundef_jobs_shape
    _ppb_case AGG-AA "a second in_scope=false writer in step one, through the aggregator lock" "aa-jobs-shape" "$d/aa/tail.yml" lock
    _s1b_mut HP-AA-GONE "the aa-undef-proof job renamed" "there is no aa-undef-proof job" "$d/aa/gone.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-JIF "!cancelled() dropped from the job-level if:" "job-level if:" "$d/aa/jif.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-MARK "the not-required marker added to the job" "not-required marker" "$d/aa/mark.yml" _aaundef_jobs_shape
    _s1b_mut HP-AA-RUN "a needs expression in the AA-UNDEF verdict step's run: body" "HP-SCOPE-RUN" "$d/aa/run.yml" _aaundef_jobs_shape
    # HP-PHASE (M42, M43): every proof outcome goes through plant-proof.sh compare with the map, and through no other equality test
    _s1b_phase() {  # <yml> -> rc 0 iff each S1b job's verdict step calls compare with the map and no job compares outputs with cmp or diff
      _s1_rc=0
      for _s1_j in $_S1B_JOBS; do
        _s1_b=$(_sa_job "$1" "$_s1_j")
        if [ -z "$_s1_b" ]; then echo "FAIL: hp-phase — the job $_s1_j is missing"; _s1_rc=1; continue; fi
        _s1_min=1; if [ "$_s1_j" = shape-c-proof ]; then _s1_min=2; fi
        _s1_n=$(printf '%s\n' "$_s1_b" | grep -F 'sh scripts/plant-proof.sh compare' | grep -Fc 'conformance/selftest-inputs.tsv' || :)
        if [ "$_s1_n" -lt "$_s1_min" ]; then echo "FAIL: hp-phase — $_s1_j has $_s1_n verdict compare line(s) passing the map conformance/selftest-inputs.tsv, want at least $_s1_min (a compare with no map cannot see @hermetic)"; _s1_rc=1; fi
        _s1_eq=$(printf '%s\n' "$_s1_b" | grep -Ev '^[[:space:]]*git[[:space:]]' | grep -Ec '(^|[;&|({!]|then|do|else|run:|if|elif|while|until|command|env|exec|time)[[:space:]]*(cmp|diff)[[:space:]]' || :)
        if [ "$_s1_eq" != 0 ]; then echo "FAIL: hp-phase — $_s1_j compares outputs with cmp or diff ($_s1_eq line(s)): a proof outcome goes through the shared compare only"; _s1_rc=1; fi
        # the third equality form: a [ ... = ... ] or [ ... != ... ] test with an operand that names a run-output file (a path holding s1b- and ending .out or .raw, or a $(cat ...) of one)
        _s1_ev=$(printf '%s\n' "$_s1_b" | grep -Ec '\[[[:space:]][^]]*s1b-[^]]*[.](out|raw)[^]]*[[:space:]]!?=[[:space:]]|\[[[:space:]][^]]*[[:space:]]!?=[[:space:]][^]]*s1b-[^]]*[.](out|raw)' || :)
        if [ "$_s1_ev" != 0 ]; then echo "FAIL: hp-phase — $_s1_j compares a run-output file with a [ ... = ... ] test ($_s1_ev line(s)): a proof outcome goes through the shared compare only"; _s1_rc=1; fi
      done
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos HP-PHASE "the real ci.yml: each S1b job's verdict step calls plant-proof.sh compare with the map, and no job compares outputs with cmp or diff" _s1b_phase
    awk '$0 == "  shape-c-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: cmp \"$RUNNER_TEMP/s1b-a.out\" \"$RUNNER_TEMP/s1b-b.out\" || exit 1"; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m42.yml"
    awk '/^  (shape-c-proof|aa-undef-proof):$/ { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /sh scripts\/plant-proof[.]sh compare/ { gsub(/ conformance\/selftest-inputs[.]tsv/, "") } { print }' "$_gt_real" > "$d/s1b/m43.yml"
    awk '$0 == "  shape-c-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: '\''[ \"$(cat s1b-planted.out)\" = \"$(cat s1b-unplanted.out)\" ] || exit 1'\''"; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m86.yml"
    _s1b_mut HP-PHASE-M86 "a job comparing its two outputs with a [ ... = ... ] test over \$(cat ...) of the run files" "hp-phase" "$d/s1b/m86.yml" _s1b_phase
    _s1b_mut HP-PHASE-M42 "a job comparing its two outputs with cmp (hard equality before S4)" "hp-phase" "$d/s1b/m42.yml" _s1b_phase
    awk '$0 == "  shape-c-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: if cmp -s a b; then exit 1; fi"; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m90.yml"
    _s1b_mut HP-PHASE-M90 "a job comparing outputs with cmp behind an if" "hp-phase" "$d/s1b/m90.yml" _s1b_phase
    _s1b_mut HP-PHASE-M43 "a job passing the compare no map (FAIL is never reached after S4)" "hp-phase" "$d/s1b/m43.yml" _s1b_phase
    # PVC-RUN, PAC-RUN (M7): each selftest runs twice, and the only mask is one sed that replaces the mktemp directory token
    _s1b_run_shape() {  # <yml> -> rc 0 iff shape-c-proof runs each wired selftest twice and masks only the mktemp token
      _s1_rc=0
      _s1_b=$(_sa_job "$1" shape-c-proof)
      if [ -z "$_s1_b" ]; then echo "FAIL: s1b-run-shape — the job shape-c-proof is missing"; return 1; fi
      for _s1_c in promotion-verify-wired promotion-actuate-wired; do
        _s1_n=$(printf '%s\n' "$_s1_b" | grep -Fc "sh conformance/$_s1_c.sh --selftest" || :)
        if [ "$_s1_n" != 2 ]; then echo "FAIL: s1b-run-shape — shape-c-proof must run $_s1_c.sh --selftest exactly twice (unplanted and planted), found $_s1_n"; _s1_rc=1; fi
      done
      # a mask form is sed, awk, tr or grep -v on a line that names a run's files (s1b-...); the job holds two, both the one mktemp sed (PVC-RUN, and PVC-NEG's identical copy)
      _s1_mf='(^|[^A-Za-z0-9_-])(sed|awk|tr)[[:space:]]|grep[[:space:]]+-[A-Za-z]*v'
      _s1_sd=$(printf '%s\n' "$_s1_b" | grep -Ec '(^|[^A-Za-z0-9_-])sed[[:space:]]' || :)
      _s1_ot=$(printf '%s\n' "$_s1_b" | grep -E '(^|[^A-Za-z0-9_-])(awk|tr)[[:space:]]|grep[[:space:]]+-[A-Za-z]*v' | sed -E 's#RUNNER_TEMP[}]?/s1b-(list|now|baseline)[.]txt##g' | grep -Ec 's1b-[^[:space:]]*[.](raw|masked|out)|p[va][cn]-[^[:space:]]*[.](out|raw)|RUNNER_TEMP[}]?/' || :)
      _s1_sed=$((_s1_sd + _s1_ot))
      _s1_mk=$(printf '%s\n' "$_s1_b" | grep -E "$_s1_mf" | grep -F 's1b-' | grep -Fc '#MKTEMP#g' || :)
      if [ "$_s1_sed" != 2 ] || [ "$_s1_mk" != 2 ]; then echo "FAIL: s1b-run-shape — the only mask is the sed replacing the mktemp directory token (#MKTEMP#g), once in PVC-RUN and once in PVC-NEG: found $_s1_sed sed/awk/tr/grep -v mask line(s) over the run files, $_s1_mk of them that mask the token (a second mask can hide a plant)"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos "PVC-RUN/PAC-RUN" "the real ci.yml: shape-c-proof runs promotion-verify-wired and promotion-actuate-wired --selftest twice each and masks only the mktemp directory token" _s1b_run_shape
    awk '$0 == "  shape-c-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: sed -i \"/SKIP/d\" \"$RUNNER_TEMP/s1b-planted.out\""; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m7.yml"
    _s1b_mut PVC-RUN-M7 "a second mask (the skip note masked) beside the mktemp mask" "s1b-run-shape" "$d/s1b/m7.yml" _s1b_run_shape
    awk '$0 == "  shape-c-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: awk '\''{ sub(/x/,\"\") } 1'\'' \"$RUNNER_TEMP/pvc-b.out\" > \"$RUNNER_TEMP/pvc-b.m\""; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m91.yml"
    _s1b_mut PVC-RUN-M91 "a second mask (an awk over a verdict file) beside the mktemp mask" "s1b-run-shape" "$d/s1b/m91.yml" _s1b_run_shape
    # PVC-NEG, PAC-NEG (M8): the edited copy of each check reds on the planted gate line and its red names it, so the compare can see a plant
    _s1b_neg_shape() {  # <yml> -> rc 0 iff both negative controls build their edited copy and assert its own line
      _s1_rc=0
      _s1_b=$(_sa_job "$1" shape-c-proof)
      if [ -z "$_s1_b" ]; then echo "FAIL: s1b-neg-shape — the job shape-c-proof is missing"; return 1; fi
      for _s1_c in PVC PAC; do
        _s1_n=$(printf '%s\n' "$_s1_b" | grep -Fc "$_s1_c-NEG: the planted gate line is present" || :)
        if [ "$_s1_n" -lt 2 ]; then echo "FAIL: s1b-neg-shape — $_s1_c-NEG must build the edited copy (an awk insertion) and assert its own line, found $_s1_n line(s) naming 'the planted gate line is present'"; _s1_rc=1; fi
      done
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos "PVC-NEG/PAC-NEG" "the real ci.yml: shape-c-proof builds an edited copy of each wired check that reds on the planted gate line and asserts its own red line" _s1b_neg_shape
    awk '/^  shape-c-proof:$/ { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /awk/ && /NEG: the planted gate line is present/ { next } { print }' "$_gt_real" > "$d/s1b/m8.yml"
    _s1b_mut PVC-NEG-M8 "the edited copy dropped (it ignores the planted gate line)" "s1b-neg-shape" "$d/s1b/m8.yml" _s1b_neg_shape
    # PVC-EXIST (M9, erratum E2 item 3.4): the planted files exist at the recorded commit, its message, its one parent, and each planted path absent or different at HEAD~1
    _s1b_exist_shape() {  # <yml> -> rc 0 iff shape-c-proof's PVC-EXIST step makes the four assertions
      _s1_x=$(_s1b_stp "$1" shape-c-proof | awk '/^      - name: PVC-EXIST/ { on = 1; print; next } on && /^      - / { exit } on')
      if [ -z "$_s1_x" ]; then echo "FAIL: s1b-exist — shape-c-proof has no PVC-EXIST step"; return 1; fi
      _s1_rc=0
      for _s1_t in 'cat-file -e "$pp_planted:' 'chore: plant the populated-adopter files' 'rev-list --parents' '"$pp_planted"~1:' 'chore: plant the E50 gate line (variant B)' 'artifact-gate <artifact-gate@ci>' 'diff --name-only "$pp_planted" "$pp_gate"' '^  gate:[[:space:]]*$'; do
        if ! printf '%s\n' "$_s1_x" | grep -Fq -- "$_s1_t"; then echo "FAIL: s1b-exist — PVC-EXIST lacks [$_s1_t] (files at the planted commit, its message, one parent, each path absent or different at its parent, and the gate commit's parent, message, author, file and one gate line)"; _s1_rc=1; fi
      done
      # E4 item 2, assertion 6's partner: the step that plants the line appends exactly "  gate:" (text after the colon plants nothing, E50)
      if ! _sa_job "$1" shape-c-proof | grep -Fxq "          printf '%s\\n' '  gate:' >> .github/workflows/ci.yml"; then echo "FAIL: s1b-exist — shape-c-proof must append exactly the line '  gate:' (two spaces, gate:, nothing after the colon) to .github/workflows/ci.yml"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos PVC-EXIST "the real ci.yml: PVC-EXIST checks the planted files, the commit message, the one parent and each path against HEAD~1" _s1b_exist_shape
    awk '/^  shape-c-proof:$/ { inj = 1 } inj && /^      - name: PVC-EXIST/ { skip = 1; next } skip && /^      - / { skip = 0 } /^  [A-Za-z0-9_-]+:/ && !/^  shape-c-proof:$/ { inj = 0; skip = 0 } !skip { print }' "$_gt_real" > "$d/s1b/m9.yml"
    _s1b_mut PVC-EXIST-M9 "the PVC-EXIST step dropped (no check that the planted state is real)" "s1b-exist" "$d/s1b/m9.yml" _s1b_exist_shape
    # M63 (E4 item 2): the gate line written with text after the colon plants nothing, so the cell must red
    sed "s/'  gate:' >>/'  gate: # x' >>/" "$_gt_real" > "$d/s1b/m63.yml"
    _s1b_mut PVC-EXIST-M63 "the gate line written as '  gate: # x' (text after the colon plants nothing)" "s1b-exist" "$d/s1b/m63.yml" _s1b_exist_shape
    # AA-UNDEF (M10): the agent-autonomy run on the planted tree with the two deferral variables unset, a liveness failure line, and the shared compare
    _s1b_aa_shape() {  # <yml> -> rc 0 iff aa-undef-proof runs the battery undeferred and names the variables only to unset them
      _s1_rc=0
      _s1_b=$(_sa_job "$1" aa-undef-proof)
      if [ -z "$_s1_b" ]; then echo "FAIL: s1b-aa-shape — the job aa-undef-proof is missing"; return 1; fi
      _s1_n=$(printf '%s\n' "$_s1_b" | grep -Fc 'unset KIT_GUARD_BATTERY_REF KIT_GUARD_BATTERY_VARIANTS' || :)
      if [ "$_s1_n" -lt 1 ]; then echo "FAIL: s1b-aa-shape — aa-undef-proof never unsets KIT_GUARD_BATTERY_REF and KIT_GUARD_BATTERY_VARIANTS"; _s1_rc=1; fi
      _s1_n=$(printf '%s\n' "$_s1_b" | grep 'KIT_GUARD_BATTERY_' | grep -Fvc 'unset KIT_GUARD_BATTERY_REF KIT_GUARD_BATTERY_VARIANTS' || :)
      if [ "$_s1_n" != 0 ]; then echo "FAIL: s1b-aa-shape — aa-undef-proof names KIT_GUARD_BATTERY_* on $_s1_n line(s) other than the unset (a set variable defers the battery)"; _s1_rc=1; fi
      if ! printf '%s\n' "$_s1_b" | grep -Fq 'sh conformance/agent-autonomy.sh'; then echo "FAIL: s1b-aa-shape — aa-undef-proof runs no bare sh conformance/agent-autonomy.sh"; _s1_rc=1; fi
      if ! printf '%s\n' "$_s1_b" | grep -Fq 'AA-UNDEF: no cell-count line'; then echo "FAIL: s1b-aa-shape — aa-undef-proof has no liveness failure line (AA-UNDEF: no cell-count line)"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos AA-UNDEF "the real ci.yml: aa-undef-proof runs the bare battery with the two deferral variables unset, fails when no cell-count line is printed, and compares through the shared compare" _s1b_aa_shape
    awk '$0 == "  aa-undef-proof:" { inj = 1 } inj && /^    steps:[ \t]*$/ { print; print "      - run: echo \"KIT_GUARD_BATTERY_REF=$RUNNER_TEMP/x\" >> \"$GITHUB_ENV\""; inj = 0; next } { print }' "$_gt_real" > "$d/s1b/m10.yml"
    _s1b_mut AA-UNDEF-M10 "KIT_GUARD_BATTERY_REF set (the battery defers and no cell-count line is printed)" "s1b-aa-shape" "$d/s1b/m10.yml" _s1b_aa_shape
    # AA-KIT (SWAS-1050 erratum E7, M84 M85 M87): aa-undef-proof's kit-side verdict is the join of THIS run's workspace shard records (verify.sh --merge --battery), read as the literal PASS or the job stops; the planted tree's battery stays undeferred (AA-UNDEF above is untouched)
    # The merge step's and the verdict step's run: lines are the two constants below, each compared with -Fx and by count, as _S1B_REFUSE is; the verdict step's KIT_AA env: line is the third
    cat > "$d/s1b/aakit-merge.const" <<'S1B_KMERGE_EOF'
          set -eu
          if sh conformance/verify.sh --merge --battery "$RUNNER_TEMP/aa-recs" --output-file "$RUNNER_TEMP/pp-kit.out" "$RUNNER_TEMP"/ve-shards/*.rec > "$RUNNER_TEMP/kit-merge.log" 2>&1; then rc=0; else rc=$?; fi
          row=$(awk '/^  \[[^]]*\] / && $2 == "agent-autonomy" { n++; v = $3 " " NF } END { print n + 0, v }' "$RUNNER_TEMP/pp-kit.out" 2>/dev/null || :)
          if [ "$rc" -ne 0 ] || [ "$row" != "1 PASS 3" ]; then
            echo "FAIL: AA-KIT: the kit side did not read PASS (verify exit $rc, agent-autonomy row count and verdict: $row); a join refusal and a real battery red both render FAIL, so this stops the job" >&2
            cat "$RUNNER_TEMP/kit-merge.log" >&2 || :
            grep -F agent-autonomy "$RUNNER_TEMP/pp-kit.out" >&2 || :
            exit 1
          fi
          echo "kit_aa=PASS" >> "$GITHUB_OUTPUT"
S1B_KMERGE_EOF
    cat > "$d/s1b/aakit-verdict.const" <<'S1B_KVERDICT_EOF'
          set -eu
          [ "$KIT_AA" = PASS ] || { echo "FAIL: AA-UNDEF: the kit side did not read PASS, so nothing may be compared" >&2; exit 1; }
          if [ "$(cat "$RUNNER_TEMP/aa-undef.rc")" = 0 ]; then
            grep -Eq '^OK: agent-autonomy guard denies .* cells=[0-9]+' "$RUNNER_TEMP/aa-undef.out" || { echo "FAIL: AA-UNDEF: no cell-count line in the battery's output (a deferred run prints none), so nothing was proved" >&2; exit 1; }
            aa_v=PASS
          else
            aa_v=FAIL
          fi
          printf '  %-9s %-18s %s\n' '[control]' agent-autonomy "$aa_v" > "$RUNNER_TEMP/aa-verdict.out"
          printf '%s\n' agent-autonomy > "$RUNNER_TEMP/aa-rows.txt"
          printf '  %-9s %-18s %s\n' '[control]' agent-autonomy "$KIT_AA" > "$RUNNER_TEMP/pp-kit.out"
          if sh scripts/plant-proof.sh compare "$RUNNER_TEMP/pp-kit.out" "$RUNNER_TEMP/aa-verdict.out" "$RUNNER_TEMP/aa-rows.txt" conformance/selftest-inputs.tsv > "$RUNNER_TEMP/aa-compare.txt"; then rc=0; else rc=$?; fi
          cat "$RUNNER_TEMP/aa-compare.txt"
          cat "$RUNNER_TEMP/aa-compare.txt" >> "$GITHUB_STEP_SUMMARY"
          [ "$rc" -eq 0 ] || { echo "FAIL: the AA-UNDEF compare exited $rc" >&2; exit "$rc"; }
S1B_KVERDICT_EOF
    _S1B_KITENV='          KIT_AA: ${{ steps.kitmerge.outputs.kit_aa }}'
    _S1B_KMERGE_NAME="Merge the kit tree's records into one verdict listing"
    _S1B_KVERDICT_NAME="AA-UNDEF verdict - the planted tree's battery line against the kit tree's, through the shared compare"
    _s1b_aastep() {  # <yml> <step name> -> the aa-undef-proof step's own lines: its "- name:" line, then every line indented 8 or more
      _s1b_stp "$1" aa-undef-proof | awk -v w="      - name: $2" '$0 == w { on = 1; print; next } on && /^      - / { exit } on && /^        / { print }'
    }
    _s1b_aarun() {  # <yml> <step name> -> the step's run: block lines (every line after the run: | line)
      _s1b_aastep "$1" "$2" | awk '/^        run: [|]$/ { r = 1; next } r'
    }
    _s1b_aapin() {  # <yml> <step name> <constant file> <label> -> rc 0 iff the step's run: block holds every constant line (-Fx) and the same number of lines
      _s1p_b=$(_s1b_aarun "$1" "$2")
      if [ -z "$_s1p_b" ]; then echo "FAIL: aa-kit — the $4 step has no run: block (or the step is missing)"; return 1; fi
      _s1p_rc=0
      while IFS= read -r _s1p_l; do
        if ! printf '%s\n' "$_s1p_b" | grep -Fxq -- "$_s1p_l"; then echo "FAIL: aa-kit — the $4 step lacks the pinned line [$_s1p_l]"; _s1p_rc=1; fi
      done < "$3"
      _s1p_n=$(printf '%s\n' "$_s1p_b" | grep -c '' || :)
      _s1p_k=$(grep -c '' "$3" || :)
      if [ "$_s1p_n" != "$_s1p_k" ]; then echo "FAIL: aa-kit — the $4 step's run: block holds $_s1p_n line(s) and the pin holds $_s1p_k"; _s1p_rc=1; fi
      return "$_s1p_rc"
    }
    _s1b_aakit_shape() {  # <yml> -> rc 0 iff aa-undef-proof joins this run's workspace shard records for the kit side, reads only PASS, and binds KIT_AA in its own env:
      _s1_rc=0
      _s1_h=$(_s1b_hdr "$1" aa-undef-proof); _s1_s=$(_s1b_stp "$1" aa-undef-proof)
      if [ -z "$_s1_h" ]; then echo "FAIL: aa-kit — the job aa-undef-proof is missing"; return 1; fi
      _s1_nd=$(printf '%s\n' "$_s1_h" | awk '/^    needs:[ \t]*$/ { n = 1; next } n && /^      - / { print $2; next } n { n = 0 }' | sort | tr '\n' ' ')
      case " $_s1_nd " in
        *" guard-battery-shard "*) : ;;
        *) echo "FAIL: aa-kit — aa-undef-proof's needs: must list guard-battery-shard (found: ${_s1_nd:-none})"; _s1_rc=1 ;;
      esac
      # one download step takes pattern: aa-shard-workspace-* with merge-multiple into the directory aa-recs; no other step of the job takes any aa-shard- pattern, and no other path: names aa-recs
      _s1_dk=$(printf '%s\n' "$_s1_s" | awk -v a='        uses: actions/download-artifact@' -v b='          pattern: aa-shard-workspace-*' -v c='          merge-multiple: true' -v d='          path: ${{ runner.temp }}/aa-recs' '
        function fl(   t) { if (st == "") return; t = "\n" st; if (index(t, "\n          pattern: aa-shard-")) any++; if (index(t, "\n" a) && index(t, "\n" b "\n") && index(t, "\n" c "\n") && index(t, "\n" d "\n")) ok++; st = "" }
        /^      - / { fl() }
        { st = st $0 "\n" }
        END { fl(); print ok + 0, any + 0 }')
      if [ "$_s1_dk" != "1 1" ]; then echo "FAIL: aa-kit — exactly one download step of aa-undef-proof must take pattern: aa-shard-workspace-* with merge-multiple: true into \${{ runner.temp }}/aa-recs, and no other may take an aa-shard- pattern (found: $_s1_dk)"; _s1_rc=1; fi
      _s1_ps=$(printf '%s\n' "$_s1_s" | grep -E '^ +path:' | grep -Fc '/aa-recs' || :)
      if [ "$_s1_ps" != 1 ]; then echo "FAIL: aa-kit — exactly one with: path: of aa-undef-proof may name aa-recs, a directory no other download writes (found $_s1_ps)"; _s1_rc=1; fi
      if ! _s1b_aastep "$1" "$_S1B_KMERGE_NAME" | grep -Fxq -- '        id: kitmerge'; then echo "FAIL: aa-kit — the merge step lacks the line [        id: kitmerge]"; _s1_rc=1; fi
      _s1b_aapin "$1" "$_S1B_KMERGE_NAME" "$d/s1b/aakit-merge.const" merge || _s1_rc=1
      _s1b_aapin "$1" "$_S1B_KVERDICT_NAME" "$d/s1b/aakit-verdict.const" verdict || _s1_rc=1
      if ! _s1b_aastep "$1" "$_S1B_KVERDICT_NAME" | awk -v k="$_S1B_KITENV" '/^        env:[ \t]*$/ { e = 1; next } /^        [^ ]/ { e = 0 } e && $0 == k { f = 1 } END { exit !f }'; then echo "FAIL: aa-kit — the verdict step must bind [$_S1B_KITENV] in its own step-level env:"; _s1_rc=1; fi
      _s1_kn=$(printf '%s\n' "$_s1_s" | grep -c 'kit_aa' || :)
      if [ "$_s1_kn" != 2 ]; then echo "FAIL: aa-kit — aa-undef-proof names kit_aa on $_s1_kn line(s), want 2 (the merge step's one write of PASS and the verdict step's binding)"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos AA-KIT "the real ci.yml: aa-undef-proof needs guard-battery-shard, downloads this run's workspace shard records into a directory of their own, joins them with verify.sh --merge --battery, sets kit_aa only on PASS, and the verdict step binds KIT_AA in its own env: and accepts only PASS" _s1b_aakit_shape
    sed 's# --battery "[$]RUNNER_TEMP/aa-recs"##' "$_gt_real" > "$d/s1b/m84.yml"
    sed 's#pattern: aa-shard-workspace-[*]#pattern: aa-shard-*#' "$_gt_real" > "$d/s1b/m85.yml"
    sed 's# || [[] "[$]row" != "1 PASS 3" []]##' "$_gt_real" > "$d/s1b/m87.yml"
    _s1b_mut AA-KIT-M84 "--battery dropped from the merge (the kit side runs a second whole battery)" "aa-kit" "$d/s1b/m84.yml" _s1b_aakit_shape
    _s1b_mut AA-KIT-M85 "the download pattern widened to aa-shard-* (the tmpclone records join too)" "aa-kit" "$d/s1b/m85.yml" _s1b_aakit_shape
    _s1b_mut AA-KIT-M87 "the merge step's row test dropped (a row other than PASS no longer stops the job)" "aa-kit" "$d/s1b/m87.yml" _s1b_aakit_shape
    # HP-BIND (M13, M14): both jobs in the aggregator's needs:, in PG_NEEDED (right after plant-proof) and in the light step's RESULTS, as E57 binds the A1 jobs and plant-proof
    _s1b_bnd=$(grep -E '^ *needs: \[.*\]$' "$_gt_real" || :)
    _s1b_pg=$(grep -E "^PG_NEEDED='" "$_a1_cls" || :)
    _s1_ok=1
    for _s1_j in $_S1B_JOBS; do
      if ! _has "$_s1b_bnd" ", $_s1_j" || ! _has "$_s1b_pg" " $_s1_j " || ! grep -qF "\${{ needs.$_s1_j.result }}" "$_gt_real"; then _s1_ok=0; fi
    done
    if [ "$_s1_ok" = 1 ]; then echo "selftest PASS: HP-BIND — both S1b jobs are in the aggregator's needs:, in PG_NEEDED and in the light step's RESULTS"
    else echo "selftest FAIL: HP-BIND — an S1b job is missing from the aggregator's needs:, from PG_NEEDED or from the light step's RESULTS"; sf=1; fi
    for _s1_j in $_S1B_JOBS; do
      sed "s/ $_s1_j / /" "$_a1_cls" > "$d/s1b/cls-m13-$_s1_j.sh"
      sed -e "s/, $_s1_j,/,/" -e "/^  $_s1_j:\$/,/^    timeout-minutes/ s/^\\(    if: .*\\)\$/\\1   # not a required check -> a job-level skip is safe/" "$_gt_real" > "$d/s1b/m13-$_s1_j.yml"
      sed "s/ [\$]{{ needs\\.$_s1_j\\.result }}//" "$_gt_real" > "$d/s1b/m14-$_s1_j.yml"
      if cmp -s "$_a1_cls" "$d/s1b/cls-m13-$_s1_j.sh"; then echo "selftest FAIL: HP-BIND-M13 [$_s1_j] — the classifier mutant equals the original (the PG_NEEDED edit applied to nothing)"; sf=1; fi
      _ppb_case "HP-BIND-M13 [$_s1_j]" "$_s1_j dropped from needs: and PG_NEEDED with the marker restored" "AGG-S1B" "$d/s1b/m13-$_s1_j.yml" lock "$d/s1b/cls-m13-$_s1_j.sh"
      _ppb_case "HP-BIND-M14 [$_s1_j]" "$_s1_j's result dropped from RESULTS" "RESULTS must be written out" "$d/s1b/m14-$_s1_j.yml" gate
    done
    # HP-TREE (M50, M54, M55; erratum E2 item 3.7): the planted tree crosses jobs by one uploader, by exact name, within one run only
    _s1b_tree_recs() {  # <yml> -> UP~job~name or DL~job~name~pattern~run-id~github-token~repository, one per upload- or download-artifact step
      awk '
        function flush() { if (kind == "UP") print "UP~" job "~" nm; else if (kind == "DL") print "DL~" job "~" nm "~" pat "~" rid "~" tok "~" rep; kind = ""; nm = ""; pat = ""; rid = ""; tok = ""; rep = "" }
        function val(re) { v = $0; sub(re, "", v); sub(/[ \t]+#.*$/, "", v); sub(/[ \t]+$/, "", v); return v }
        /^[ \t]*#/ { next }
        /^jobs:[ \t]*$/ { inj = 1; next }
        inj && /^  [A-Za-z0-9_-]+:[ \t]*$/ { flush(); job = $1; sub(/:$/, "", job); st = 0; next }
        /^    steps:[ \t]*$/ { st = 1; next }
        st && /^      - / { flush() }
        st && /^(      - |        )uses: actions\/upload-artifact@/ { kind = "UP" }
        st && /^(      - |        )uses: actions\/download-artifact@/ { kind = "DL" }
        st && /^          name:/ { nm = val("^          name:[ \t]*") }
        st && /^          pattern:/ { pat = val("^          pattern:[ \t]*") }
        st && /^          run-id:/ { rid = val("^          run-id:[ \t]*") }
        st && /^          github-token:/ { tok = val("^          github-token:[ \t]*") }
        st && /^          repository:/ { rep = val("^          repository:[ \t]*") }
        END { flush() }' "$1"
    }
    _s1b_tree_shape() {  # <yml> -> rc 0 iff HP-TREE legs (i) to (iv) hold
      _s1_r=$(_s1b_tree_recs "$1"); _s1_rc=0
      _s1_up=$(printf '%s\n' "$_s1_r" | awk -F'~' -v t="$_S1B_TREE" '$1 == "UP" && $3 == t { n++; j = $2 } END { print n + 0, j }')
      if [ "$_s1_up" != "1 artifact-gate-brownfield" ]; then echo "FAIL: hp-tree (i) — exactly one upload-artifact step must upload $_S1B_TREE, in the job artifact-gate-brownfield (found: $_s1_up)"; _s1_rc=1; fi
      for _s1_j in $_S1B_JOBS; do
        _s1_dn=$(printf '%s\n' "$_s1_r" | awk -F'~' -v j="$_s1_j" -v t="$_S1B_TREE" '$1 == "DL" && $2 == j && $3 == t { n++ } END { print n + 0 }')
        if [ "$_s1_dn" -lt 1 ]; then echo "FAIL: hp-tree (ii) — $_s1_j has no download-artifact step taking $_S1B_TREE by an exact name: (found $_s1_dn)"; _s1_rc=1; fi
      done
      while IFS='~' read -r _s1_k _s1_jb _s1_nm _s1_pt _s1_ri _s1_tk _s1_rp; do
        if [ "$_s1_k" != DL ]; then continue; fi
        if [ -n "$_s1_pt" ]; then
          # shellcheck disable=SC2254 # the workflow's pattern: value is a glob and is matched as one
          case $_S1B_TREE in
            $_s1_pt) echo "FAIL: hp-tree (iii) — a download in $_s1_jb uses pattern: $_s1_pt, which matches $_S1B_TREE"; _s1_rc=1 ;;
          esac
        fi
        if [ -n "$_s1_ri$_s1_tk$_s1_rp" ]; then echo "FAIL: hp-tree (iv) — a download in $_s1_jb carries run-id:, github-token: or repository:"; _s1_rc=1; fi
      done <<S1B_TREE_EOF
$_s1_r
S1B_TREE_EOF
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos HP-TREE "the real ci.yml: one uploader of $_S1B_TREE in the brownfield join, exact-name consumers in both S1b jobs, no pattern: that matches it and no run-id:, github-token: or repository: on any download" _s1b_tree_shape
    awk '/^        uses: actions\/download-artifact@/ { dl = 1 } { print } dl && /^        with:$/ && !done { print "          run-id: ${{ github.event.workflow_run.id }}"; done = 1 }' "$_gt_real" > "$d/s1b/m50.yml"
    { cat "$_gt_real"; printf '  extra-uploader:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02\n        with:\n          name: plant-proof-bf-tree\n          path: x\n'; } > "$d/s1b/m54.yml"
    awk '/^  shape-c-proof:$/ { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^          name: plant-proof-bf-tree$/ { print "          pattern: plant-proof-*"; next } { print }' "$_gt_real" > "$d/s1b/m55.yml"
    _s1b_mut HP-TREE-M50 "a run-id: added to a download" "hp-tree (iv)" "$d/s1b/m50.yml" _s1b_tree_shape
    _s1b_mut HP-TREE-M54 "a second uploader of the name in another job" "hp-tree (i)" "$d/s1b/m54.yml" _s1b_tree_shape
    _s1b_mut HP-TREE-M55 "a consumer's name: turned into pattern: plant-proof-*" "hp-tree (iii)" "$d/s1b/m55.yml" _s1b_tree_shape
    # AA-UP (E7, M88 M89): the twin of HP-TREE leg (i) for the shard records: exactly one upload step, in guard-battery-shard, has a with: name: input (the 10-space indent _s1b_tree_recs reads) beginning aa-shard-, and it is exactly the shard job's templated name
    _S1B_AAUP='aa-shard-${{ matrix.variant }}-${{ matrix.shard }}'
    _s1b_aaup_shape() {  # <yml> -> rc 0 iff HP-TREE's reader finds one upload named aa-shard-..., in guard-battery-shard, with exactly the templated name
      _s1_r=$(_s1b_tree_recs "$1"); _s1_rc=0
      _s1_n=$(printf '%s\n' "$_s1_r" | grep -c '^UP~[^~]*~aa-shard-' || :)
      _s1_x=$(printf '%s\n' "$_s1_r" | grep -Fxc -- "UP~guard-battery-shard~$_S1B_AAUP" || :)
      if [ "$_s1_n" != 1 ] || [ "$_s1_x" != 1 ]; then echo "FAIL: aa-up — exactly one upload-artifact step may take a name beginning aa-shard-, in guard-battery-shard, and the name must be exactly $_S1B_AAUP (found $_s1_n such upload(s), $_s1_x exact)"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos AA-UP "the real ci.yml: one upload names an artifact aa-shard-..., in guard-battery-shard, with exactly the templated name, so no other job feeds the consumer's pattern: aa-shard-workspace-*" _s1b_aaup_shape
    { cat "$_gt_real"; printf '  extra-aa-uploader:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02\n        with:\n          name: aa-shard-workspace-x\n          path: x\n'; } > "$d/s1b/m88.yml"
    { cat "$_gt_real"; printf '  extra-aa-uploader:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02\n        with:\n          name: aa-shard-${{ matrix.variant }}-${{ matrix.shard }}\n          path: x\n'; } > "$d/s1b/m89.yml"
    _s1b_mut AA-UP-M88 "a second job uploading an artifact named aa-shard-workspace-x" "aa-up" "$d/s1b/m88.yml" _s1b_aaup_shape
    _s1b_mut AA-UP-M89 "a second job uploading with the shard job's own templated name" "aa-up" "$d/s1b/m89.yml" _s1b_aaup_shape
    # HP-DISPATCH legs (a) to (d) (M44, M46, M47, M56; M45 is held by SA1's no-inputs leg below): the dispatch is twinned at every schedule site, and no ref expression reaches a shell
    _s1b_disp() {  # <yml> -> rc 0 iff legs (a) to (d) hold
      _s1_rc=0
      _s1_al=$(_sa_job "$1" changes | grep -F 'a1_full=true' | grep -F 'EVENT' || :)
      case $_s1_al in
        *'[ "$EVENT" = "schedule" ] || [ "$EVENT" = "workflow_dispatch" ]; then echo "a1_full=true"'*) : ;;
        *) echo "FAIL: hp-dispatch (a) — the changes job's non-pull-request arm must test schedule and workflow_dispatch in one condition and set a1_full=true for both (found: ${_s1_al:-none})"; _s1_rc=1 ;;
      esac
      if ! sed -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' "$1" | awk '/^on:[ \t]*$/ { on = 1; next } on && /^[^ \t]/ { on = 0 } on && !/^[ \t]*$/ { print }' | grep -Fxq '  workflow_dispatch:'; then echo "FAIL: hp-dispatch (b) — the on: block must carry workflow_dispatch:"; _s1_rc=1; fi
      _s1_c=$(awk '
        /^[ \t]*#/ { next }
        /^jobs:[ \t]*$/ { inj = 1; next }
        inj && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { job = $1; sub(/:$/, "", job); next }
        {
          sel = 0
          if ($0 ~ /\047schedule\047/ || $0 ~ /"schedule"/) sel = 1
          else if ($0 ~ /^[ \t]*(-[ \t]*)?([A-Za-z_|]*[|])?schedule([|][A-Za-z_|]*)?\)/) sel = 1
          else if (!inj && $0 ~ /^  schedule:[ \t]*(#.*)?$/) sel = 1
          if (!sel) next
          txt = $0; sub(/[ \t]+#.*$/, "", txt)
          if (txt ~ /workflow_dispatch/) next
          if (!inj && txt == "  schedule:") next
          if (job == "nightly-report" && txt == "    if: always() && github.event_name == \047schedule\047") next
          print "FAIL: hp-dispatch (c) — " (inj ? job : "on:") " names schedule with no workflow_dispatch twin and no allow-list entry: " txt
        }' "$1")
      if [ -n "$_s1_c" ]; then printf '%s\n' "$_s1_c"; _s1_rc=1; fi
      _s1_d=$(awk '
        /^(        |      - )run:/ { v = $0; sub(/^(        |      - )run:[ \t]*/, "", v); if (v ~ /^[|>]/) { blk = 1; next } if (v ~ /[$][{][{][ \t]*github[.](ref_name|ref|head_ref)[ \t]*[}][}]/) print NR; next }
        blk { match($0, /^ */); if (RLENGTH >= 10) { if ($0 ~ /[$][{][{][ \t]*github[.](ref_name|ref|head_ref)[ \t]*[}][}]/) print NR; next } blk = 0 }' "$1")
      if [ -n "$_s1_d" ]; then echo "FAIL: hp-dispatch (d) — a run: block holds a github.ref_name, github.ref or github.head_ref expression (a dispatcher picks the ref; it reaches a shell only through env:), line(s) $(printf '%s' "$_s1_d" | tr '\n' ' ')"; _s1_rc=1; fi
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos HP-DISPATCH "the real ci.yml: the changes arm and the on: block carry the dispatch, every schedule site is twinned or allow-listed with its reason, and no run: block holds a ref expression" _s1b_disp
    sed 's/then echo "a1_full=true"/then echo "a1_full=false"/' "$_gt_real" > "$d/s1b/m44.yml"
    sed 's/\.event == "schedule" or \.event == "workflow_dispatch"/.event == "schedule"/' "$_gt_real" > "$d/s1b/m46.yml"  # SWAS-1423: the runs-on expression names no event now, so M46 drops the twin from the drift-watch run lookup instead
    { cat "$_gt_real"; printf "  extra-sched:\n    runs-on: ubuntu-24.04\n    if: github.event_name == 'schedule'\n    steps:\n      - run: echo x\n"; } > "$d/s1b/m47.yml"
    awk '{ print } index($0, "rm -f \042$RUNNER_TEMP/gate-pr.json\042") { print "          echo \042${{ github.ref_name }}\042" }' "$_gt_real" > "$d/s1b/m56.yml"
    _s1b_mut HP-DISPATCH-M44 "the dispatch arm giving the out-of-scope a1_full" "hp-dispatch (a)" "$d/s1b/m44.yml" _s1b_disp
    _s1b_mut HP-DISPATCH-M46 "the twin dropped from the drift-watch run lookup's event test" "hp-dispatch (c)" "$d/s1b/m46.yml" _s1b_disp
    _s1b_mut HP-DISPATCH-M47 "a new schedule test with no twin and no allow-list entry" "hp-dispatch (c)" "$d/s1b/m47.yml" _s1b_disp
    _s1b_mut HP-DISPATCH-M56 "a github.ref_name expression in a run: block" "hp-dispatch (d)" "$d/s1b/m56.yml" _s1b_disp
    # HP-DREF (M57, M58, M59 x7, M60; erratum E2 item 4, layers 1 and 3): the inline main-only check before the non-PR decider and grader calls, and the seven PR-scoped jobs failing off main
    _s1b_dref_step() {  # <label> <step block> <call needle> -> prints a FAIL per break; rc 0 iff the inline check is bound and comes first
      _s1d_x=$2
      if [ -z "$_s1d_x" ]; then echo "FAIL: hp-dref — the $1 step was not found"; return 1; fi
      _s1d_rc=0
      if ! printf '%s\n' "$_s1d_x" | grep -Fxq -- '          REF: ${{ github.ref }}'; then echo "FAIL: hp-dref — the $1 step does not bind REF: \${{ github.ref }} in its env:"; _s1d_rc=1; fi
      _s1d_gl=$(printf '%s\n' "$_s1d_x" | awk -v g="$_S1B_GUARD" '$0 == g && !n { n = NR } END { print n + 0 }')
      _s1d_cl=$(printf '%s\n' "$_s1d_x" | awk -v c="$3" 'index($0, c) && !n { n = NR } END { print n + 0 }')
      if [ "$_s1d_gl" = 0 ]; then echo "FAIL: hp-dref — the $1 step lacks the inline refs/heads/main check line"; _s1d_rc=1
      elif [ "$_s1d_cl" = 0 ] || [ "$_s1d_gl" -gt "$_s1d_cl" ]; then echo "FAIL: hp-dref — in the $1 step the inline check must come before the non-pull-request ci-gate-state.sh call (check at $_s1d_gl, call at $_s1d_cl)"; _s1d_rc=1; fi
      [ "$_s1d_rc" = 0 ]
    }
    _s1b_dref() {  # <yml> -> rc 0 iff the two inline checks and the seven jobs' clause, first step and position legs hold
      _s1_rc=0
      _s1_ds=$(_sa_job "$1" gate | awk '/^      - name: Decide the gate mode/ { on = 1; print; next } on && /^      - / { exit } on')
      _s1b_dref_step decide "$_s1_ds" 'sh conformance/ci-gate-state.sh --decide --event "$EVENT"' || _s1_rc=1
      if ! printf '%s\n' "$_s1_ds" | grep -F -- '--decide' | grep -Fq -- '--ref "$REF"'; then echo "FAIL: hp-dref — the decide step's non-pull-request call does not pass --ref \"\$REF\""; _s1_rc=1; fi
      _s1_ls=$(_sa_job "$1" conformance | awk '/^      - / { if (!found && buf ~ /\n        id: lane\n/) { printf "%s", buf; found = 1 } buf = $0 "\n"; next } { buf = buf $0 "\n" } END { if (!found && buf ~ /\n        id: lane\n/) printf "%s", buf }')
      _s1b_dref_step lane "$_s1_ls" 'sh conformance/ci-gate-state.sh --aggregate "$RUNNER_TEMP/needs.json" "$EVENT"' || _s1_rc=1
      for _s1_j in $_S1B_DREF_JOBS; do
        if ! _s1b_hdr "$1" "$_s1_j" | grep -Fxq -- "$_S1B_PRIF"; then echo "FAIL: hp-dref — $_s1_j's job-level if: is not exactly the two-clause PR-scoped form"; _s1_rc=1; fi
        _s1_f=$(_s1b_stp "$1" "$_s1_j" | awk '/^      - / { n++ } n == 1')
        if ! printf '%s\n' "$_s1_f" | grep -Fxq -- '      - name: Dispatch refusal' || ! printf '%s\n' "$_s1_f" | grep -Fxq -- '          EVENT: ${{ github.event_name }}' || ! printf '%s\n' "$_s1_f" | grep -Fxq -- "$_S1B_REFUSE"; then
          echo "FAIL: hp-dref — $_s1_j's first step is not the Dispatch refusal (name, EVENT env and the exact run line)"; _s1_rc=1
        fi
        _s1_p=$(_s1b_stp "$1" "$_s1_j" | awk 'function fl() { if (st ~ /(uses: actions\/checkout|secrets[.])/ && st ~ /\n        if:[^\n]*(always\(\)|!cancelled\(\)|failure\(\))/) bad++; st = "" } /^      - / { fl(); st = $0 "\n"; next } { st = st $0 "\n" } END { fl(); print bad + 0 }')
        if [ "$_s1_p" != 0 ]; then echo "FAIL: hp-dref — in $_s1_j a checkout or secret step carries always(), !cancelled() or failure() ($_s1_p step(s)), so it could run after the refusal"; _s1_rc=1; fi
      done
      [ "$_s1_rc" = 0 ]
    }
    _s1b_pos HP-DREF "the real ci.yml: the decide and lane steps run the inline refs/heads/main check before their non-PR calls, and the seven PR-scoped jobs carry the two-clause if: and the Dispatch refusal as step one with no later checkout or secret step that outlives it" _s1b_dref
    awk -v g="$_S1B_GUARD" '/^  gate:$/ { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && $0 == g { next } { print }' "$_gt_real" > "$d/s1b/m57.yml"
    awk -v g="$_S1B_GUARD" '/^  conformance:$/ { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && $0 == g { next } { print }' "$_gt_real" > "$d/s1b/m58.yml"
    _s1b_mut HP-DREF-M57 "the inline check deleted from the decide step" "hp-dref" "$d/s1b/m57.yml" _s1b_dref
    _s1b_mut HP-DREF-M58 "the inline check deleted from the lane step" "hp-dref" "$d/s1b/m58.yml" _s1b_dref
    for _s1_j in $_S1B_DREF_JOBS; do
      awk -v j="  $_s1_j:" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^    if: / { sub(/ [|][|] github[.]ref != .refs\/heads\/main.$/, "") } { print }' "$_gt_real" > "$d/s1b/m59-$_s1_j.yml"
      _s1b_mut "HP-DREF-M59 [$_s1_j]" "the clause deleted from $_s1_j's if:" "hp-dref" "$d/s1b/m59-$_s1_j.yml" _s1b_dref
    done
    awk '/^  loop-state:$/ { inj = 1 } inj && /^      - uses: actions\/checkout@/ && !done { print; print "        if: ${{ !cancelled() }}"; done = 1; next } { print }' "$_gt_real" > "$d/s1b/m60.yml"
    _s1b_mut HP-DREF-M60 "!cancelled() added to a PR-scoped job's checkout if:" "hp-dref" "$d/s1b/m60.yml" _s1b_dref
    # M78 (erratum E6): the refusal's run: value is a YAML single-quoted scalar (its message holds a colon and a space); the quotes stripped write E2's unquoted form back, and HP-DREF's leg for that job reds
    for _s1_j in $_S1B_DREF_JOBS; do
      awk -v j="  $_s1_j:" '$0 == j { inj = 1; print; next } inj && /^  [A-Za-z0-9_-]+:/ { inj = 0 } inj && /^        run: [\047]if \[ "[$]EVENT" != pull_request \]/ { sub(/run: [\047]/, "run: "); sub(/[\047]$/, "") } { print }' "$_gt_real" > "$d/s1b/m78-$_s1_j.yml"
      _s1b_mut "HP-DREF-M78 [$_s1_j]" "the quotes stripped from $_s1_j's refusal line (E2's unquoted form)" "hp-dref" "$d/s1b/m78-$_s1_j.yml" _s1b_dref
    done
    # PV-CB-FX and M6 (erratum E2 item 2, branch A: the gate refuses a universal CB_DESIGN_GLOB before it reads the working tree, so the cell is a hardening text pin): the one ceremony-binding run in promotion-verify-wired.sh runs in the ledger fixture
    _s1b_cbfx() {  # <promotion-verify-wired.sh> -> rc 0 iff its one ceremony-binding.sh run has the fixture form
      _s1_n=$(grep -F '$VSH' "$1" | grep -Fc 'ceremony-binding.sh' || :)
      if [ "$_s1_n" != 1 ]; then echo "FAIL: pv-cb-fx — promotion-verify-wired.sh must hold exactly one run of ceremony-binding.sh through \$VSH (found $_s1_n)"; return 1; fi
      if ! grep -Fq -- '( cd "$LF/A" && CB_DESIGN_GLOB='"'*'"' $VSH "$KITROOT/conformance/ceremony-binding.sh" 2>&1 )' "$1"; then echo "FAIL: pv-cb-fx — the one ceremony-binding.sh run is not ( cd \"\$LF/A\" && CB_DESIGN_GLOB='*' \$VSH \"\$KITROOT/conformance/ceremony-binding.sh\" 2>&1 )"; return 1; fi
      return 0
    }
    _s1b_pos PV-CB-FX "promotion-verify-wired.sh's one ceremony-binding.sh run is cd'd into the ledger fixture and names the script by the live root" _s1b_cbfx "$_kr/conformance/promotion-verify-wired.sh"
    sed -e 's|cd "\$LF/A" && CB_DESIGN_GLOB|cd "$KITROOT" \&\& CB_DESIGN_GLOB|' -e 's|"\$KITROOT/conformance/ceremony-binding.sh"|conformance/ceremony-binding.sh|' "$_kr/conformance/promotion-verify-wired.sh" > "$d/s1b/m6.sh"
    _s1b_mut PV-CB-FX-M6 "the live-root call restored (cd to the live root, the relative script path)" "pv-cb-fx" "$d/s1b/m6.sh" _s1b_cbfx "$_kr/conformance/promotion-verify-wired.sh"
    # CC-L1 (SWAS-628, design L1 with the Architect's E20 ruling (A)): cf-claims runs its four claim selftests and the two live verifiers on every run
    # (no step if:); its live claims-registry.sh runs only under exactly `if: needs.changes.outputs.release_pending != 'false'` and first reds unless
    # DRIFT_GREEN (bound to needs.changes.outputs.drift_green) is true; cf-claims holds no permissions:, no secret and no job token (R7 for this job, by
    # name); the drift read and grade sit in the hosted changes job, in the step id: drift, under exactly `if: steps.classify.outputs.release_pending != 'false'`.
    # HONEST CEILING: line-based over _sa_job's view of each job (full-line comments dropped, trailing comments stripped), not a YAML parser; R7 reads the raw lines.
    # Ceiling: the guard leg matches the guard line's prefix only, so a guard without its exit 1 would still pass; R7 by name covers cf-claims's secret and token alternatives.
    _cc_steps() {  # <pin line> ; stdin = one job's lines from _sa_job -> <PIN|OTHER|NOIF><TAB><text> per step line, in order
      sed 's/[[:space:]]#.*$//; s/[[:space:]]*$//' | awk -v pin="$1" '
        /^      - / { s++ }
        s && /^        if:/ { f[s] = ($0 == pin) ? "PIN" : "OTHER"; next }
        s { x = $0; sub(/^[ \t]+/, "", x); sub(/^- /, "", x); sub(/^run:[ \t]*/, "", x); if (x != "") { n++; st[n] = s; tx[n] = x } }
        END { for (i = 1; i <= n; i++) print ((st[i] in f) ? f[st[i]] : "NOIF") "\t" tx[i] }'
    }
    _cc_l1() {  # <yml> -> rc 0 iff L1 holds; one FAIL line naming cc-l1 per break
      _cc_b=$(_sa_job "$1" cf-claims); _cc_cb=$(_sa_job "$1" changes)
      if [ -z "$_cc_b" ] || [ -z "$_cc_cb" ]; then echo "FAIL: cc-l1 — the cf-claims or the changes job is missing"; return 1; fi
      _cc_tab=$(printf '\t'); _cc_rc=0
      _cc_t=$(printf '%s\n' "$_cc_b" | _cc_steps "        if: needs.changes.outputs.release_pending != 'false'")
      _cc_ct=$(printf '%s\n' "$_cc_cb" | _cc_steps "        if: steps.classify.outputs.release_pending != 'false'")
      # leg 1: the every-run claim lines
      for _cc_c in 'sh conformance/claim-gate-counts.sh --selftest' 'sh conformance/claims-registry.sh --selftest' 'sh conformance/drift-watch-wired.sh --selftest' 'sh conformance/cost-governance-ready.sh --selftest' 'sh conformance/claim-gate-counts.sh' 'sh conformance/drift-watch-wired.sh'; do
        _cc_n=$(printf '%s\n' "$_cc_t" | grep -Fxc -- "NOIF$_cc_tab$_cc_c" || :)
        if [ "$_cc_n" != 1 ]; then echo "FAIL: cc-l1 — cf-claims must run [$_cc_c] exactly once, in a step with no if: (found $_cc_n)"; _cc_rc=1; fi
      done
      # leg 2: the live registry, once, pinned, beside its one --selftest line
      _cc_p=$(printf '%s\n' "$_cc_t" | grep -Fxc -- "PIN${_cc_tab}sh conformance/claims-registry.sh" || :)
      _cc_a=$(printf '%s\n' "$_cc_t" | grep -Fc -- 'sh conformance/claims-registry.sh' || :)
      if [ "$_cc_p" != 1 ] || [ "$_cc_a" != 2 ]; then echo "FAIL: cc-l1 — the live claims-registry.sh must run exactly once, in a step whose if: is exactly release_pending != 'false', beside its one --selftest line (found $_cc_p pinned, $_cc_a lines naming it)"; _cc_rc=1; fi
      # leg 3: the drift guard: one pinned guard line before the registry line, and DRIFT_GREEN bound to the changes job's output
      _cc_g=$(printf '%s\n' "$_cc_t" | awk -F '\t' -v g='if [ "$DRIFT_GREEN" != true ]; then' '$1 == "PIN" && index($2, g) == 1 { n++; gl = NR } $1 == "PIN" && $2 == "sh conformance/claims-registry.sh" { rl = NR } END { print n + 0, (n == 1 && gl < rl) ? 1 : 0 }')
      _cc_e=$(printf '%s\n' "$_cc_t" | grep -Fxc -- "PIN${_cc_tab}DRIFT_GREEN: \${{ needs.changes.outputs.drift_green }}" || :)
      if [ "$_cc_g" != "1 1" ] || [ "$_cc_e" != 1 ]; then echo "FAIL: cc-l1 — the live registry step must first red unless DRIFT_GREEN (bound to needs.changes.outputs.drift_green) is true: one pinned guard line before the registry line (found [$_cc_g]; bindings $_cc_e)"; _cc_rc=1; fi
      # leg 4: cf-claims holds no permissions:, no secret, no job token and no drift read (the read is the hosted changes job's, E20 (A))
      if printf '%s\n' "$_cc_b" | grep -Eiq 'permissions[[:space:]]*:|secrets[[:space:]]*[.[]|github[.]token|drift-watch[.]yml/runs|--drift-green'; then echo "FAIL: cc-l1 — cf-claims must hold no permissions:, no secret, no job token and no drift read (the drift read is the changes job's)"; _cc_rc=1; fi
      # leg 5: the drift read and grade in the changes job, step id: drift, under exactly steps.classify.outputs.release_pending != 'false', feeding the job output
      for _cc_k in 'ci-classify-changes.sh --drift-green' 'actions/workflows/drift-watch.yml/runs' 'id: drift'; do
        _cc_p=$(printf '%s\n' "$_cc_ct" | grep -F -- "$_cc_k" | grep -c "^PIN$_cc_tab" || :)
        _cc_o=$(printf '%s\n' "$_cc_ct" | grep -F -- "$_cc_k" | grep -vc "^PIN$_cc_tab" || :)
        if [ "$_cc_p" != 1 ] || [ "$_cc_o" != 0 ]; then echo "FAIL: cc-l1 — in the changes job [$_cc_k] must sit once, in a step whose if: is exactly steps.classify.outputs.release_pending != 'false' (found $_cc_p pinned, $_cc_o not)"; _cc_rc=1; fi
      done
      if ! printf '%s\n' "$_cc_cb" | grep -Fxq '      drift_green: ${{ steps.drift.outputs.drift_green }}'; then echo "FAIL: cc-l1 — the changes job's outputs must carry drift_green: \${{ steps.drift.outputs.drift_green }}"; _cc_rc=1; fi
      [ "$_cc_rc" = 0 ]
    }
    _s1b_pos CC-L1 "the real ci.yml: cf-claims runs the four claim selftests and the two live verifiers with no if:, its live registry only under exactly release_pending != 'false' and after the drift_green guard, with no permissions: and no token; the drift read and grade sit in the changes job's step id: drift" _cc_l1
    sed "s/release_pending != 'false'/release_pending == 'true'/" "$_gt_real" > "$d/s1b/cc-m1.yml"
    awk '{ print } /^      - name: Gate-counts live/ { print "        if: needs.changes.outputs.release_pending != '\''false'\''" }' "$_gt_real" > "$d/s1b/cc-m2.yml"
    awk '/^      - name: Claims registry/ { r = 1 } r && /^        if: / { r = 0; next } { print }' "$_gt_real" > "$d/s1b/cc-m3.yml"
    awk 'index($0, "if [ \"$DRIFT_GREEN\" != true ]; then") { next } { print }' "$_gt_real" > "$d/s1b/cc-m4.yml"
    awk '/^  cf-claims:/ { j = 1 } { print } j && /^    runs-on:/ { print "    permissions: { actions: read }"; j = 0 }' "$_gt_real" > "$d/s1b/cc-m5.yml"
    awk '$0 == "        if: steps.classify.outputs.release_pending != '\''false'\''" { next } { print }' "$_gt_real" > "$d/s1b/cc-m6.yml"
    _s1b_mut CC-L1-M1 "the release-pending if: lines made == 'true' (a missing output would then skip the registry and the drift read)" "cc-l1" "$d/s1b/cc-m1.yml" _cc_l1
    _s1b_mut CC-L1-M2 "an if: given to the live gate-counts step" "cc-l1" "$d/s1b/cc-m2.yml" _cc_l1
    _s1b_mut CC-L1-M3 "the live registry step's if: dropped (it would run on every PR)" "cc-l1" "$d/s1b/cc-m3.yml" _cc_l1
    _s1b_mut CC-L1-M4 "the drift_green guard dropped from the registry step (a red drift-watch would no longer block)" "cc-l1" "$d/s1b/cc-m4.yml" _cc_l1
    _s1b_mut CC-L1-M5 "permissions: { actions: read } planted in cf-claims (the RS0 m15 shape)" "cc-l1" "$d/s1b/cc-m5.yml" _cc_l1
    _s1b_mut CC-L1-M6 "the changes job's drift step made unconditional" "cc-l1" "$d/s1b/cc-m6.yml" _cc_l1
    awk '$0 == "          DRIFT_GREEN: ${{ needs.changes.outputs.drift_green }}" { next } { print }' "$_gt_real" > "$d/s1b/cc-m7.yml"
    awk '$0 == "      drift_green: ${{ steps.drift.outputs.drift_green }}" { next } { print }' "$_gt_real" > "$d/s1b/cc-m8.yml"
    _s1b_mut CC-L1-M7 "the DRIFT_GREEN binding dropped from the registry step" "cc-l1" "$d/s1b/cc-m7.yml" _cc_l1
    _s1b_mut CC-L1-M8 "the changes job's drift_green output dropped" "cc-l1" "$d/s1b/cc-m8.yml" _cc_l1
    # SA1's no-inputs leg (M45) and SA6's stray-PR-clause leg (M61, M62), erratum E2 item 4 layer 4 and the moved-lock table: each needle is the leg's own text, so the cell reds on the base
    awk '$0 == "  workflow_dispatch:" { next } { print } /^    - cron: / { print "  workflow_dispatch:"; print "    inputs:" }' "$_gt_real" > "$d/sa/m45.yml"
    _sa_case SA1-M45 m45 "workflow_dispatch must carry no inputs" "a dispatch input added (no line may sit under workflow_dispatch: in the on: block)"
    { cat "$_gt_real"; printf "  stray-old:\n    runs-on: ubuntu-24.04\n    if: github.event_name == 'pull_request'\n    steps:\n      - run: echo x\n"; } > "$d/sa/m61.yml"
    { cat "$_gt_real"; printf "  stray-expr:\n    runs-on: ubuntu-24.04\n    if: \${{ github.event_name == 'pull_request' }}\n    steps:\n      - run: echo x\n"; } > "$d/sa/m62.yml"
    _sa_case SA6-M61 m61 "names pull_request but is not the exact two-clause form" "a job with the old one-clause PR-event if: appended"
    _sa_case SA6-M62 m62 "names pull_request but is not the exact two-clause form" "a job with a \${{ }}-wrapped PR-event if: appended"
  fi
  _st_mark SA

  # ---- the latch lint (SWAS-1008 slice 2b fix 2, review M1): the plant cell below grades only the sites a no-marker seed reaches; a site behind a file the seed
  # lacks (the TW and LBr latches need conformance/ci-classify-changes.sh) could regain the golden-path.yml disjunct unseen. So every line of this selftest that tests
  # the kit marker AND names the golden-path workflow is refused; only a comment line is exempt (the plant cell's mutant is built from a variable, so it needs no exemption).
  # A backslash-continued line is joined before the test, so a disjunct split across lines is caught. The scan ends on a fixed sentinel, the plain "  _st_end" call, and
  # prints LIVE and the count of lines it read only when it got there; no sentinel means FAIL (a lint that stopped early read nothing past the stop).
  _cgl_lint() {  # <file> -> the first line number of each offending logical line, then "LIVE <lines scanned>" when the body was read through its sentinel
    awk '/^selftest\(\) [{]$/ { on = 1; seen = 1; next }
      on && !done {
        scanned++
        if (cont == "") { cln = NR; rec = $0 } else { rec = cont $0 }
        iscom = (rec ~ /^[[:space:]]*#/)
        if (!iscom && rec ~ /\\$/) { cont = substr(rec, 1, length(rec) - 1); next }
        cont = ""
        if (!iscom && rec ~ /ROADMAP-KIT[.]md/ && rec ~ /workflows\/golden-path[.]yml/) print cln
        if ($0 == "  _st_end") done = 1
      }
      END { if (seen && done) print "LIVE " scanned }' "$1"
  }
  _cgl_o=$(_cgl_lint "$0")
  case "$_cgl_o" in
    "LIVE "*) echo "selftest PASS: LATCH-LINT — no latch site in selftest() keeps the golden-path.yml disjunct beside the ROADMAP-KIT.md test (${_cgl_o#LIVE } lines scanned, through the _st_end sentinel)" ;;
    *) echo "selftest FAIL: LATCH-LINT — a latch site keeps the golden-path.yml disjunct, or the lint never reached its _st_end sentinel (answer: $(printf '%s' "$_cgl_o" | tr '\n' ' '))"; sf=1 ;;
  esac
  # the mutant: re-add the disjunct at ONE site the plant cell cannot reach (the TW latch, the first line that tests ci-classify-changes.sh and the marker) in a copy; the lint must red it
  _cgl_gp='.github/workflows/golden-path.yml'
  awk -v gp="$_cgl_gp" 'index($0, "ci-classify-changes.sh") && index($0, "/docs/ROADMAP-KIT.md\" ]; then") && !done { sub(/\]; then$/, "] || [ -f \"$_agg_kr/" gp "\" ]; then"); done = 1 } { print }' "$0" > "$d/cgl-mut.sh"
  if cmp -s "$0" "$d/cgl-mut.sh"; then echo "selftest FAIL: LATCH-LINT mutant changed nothing (the TW latch line is gone or renamed; retarget the awk)"; sf=1
  else
    _cgl_m=$(_cgl_lint "$d/cgl-mut.sh")
    case "$_cgl_m" in
      "LIVE "*) echo "selftest FAIL: LATCH-LINT mutant SURVIVED: the disjunct re-added at the TW site was not refused"; sf=1 ;;
      [0-9]*) echo "selftest PASS: LATCH-LINT mutant (the disjunct re-added at the TW latch) is killed: the lint names line $(printf '%s' "$_cgl_m" | head -n 1)" ;;
      *) echo "selftest FAIL: LATCH-LINT mutant: the lint answered [$_cgl_m], neither a line nor LIVE"; sf=1 ;;
    esac
  fi
  # the split-line mutant (2a): the same disjunct, but the golden-path test starts a new line after a backslash, so no single physical line holds both; the joined lint must still red it
  awk -v gp="$_cgl_gp" 'index($0, "ci-classify-changes.sh") && index($0, "/docs/ROADMAP-KIT.md\" ]; then") && !done { sub(/ \]; then$/, " ] || \\"); print; print "    [ -f \"$_agg_kr/" gp "\" ]; then"; done = 1; next } { print }' "$0" > "$d/cgl-split.sh"
  if cmp -s "$0" "$d/cgl-split.sh"; then echo "selftest FAIL: LATCH-LINT split mutant changed nothing (the TW latch line is gone or renamed; retarget the awk)"; sf=1
  else
    _cgl_m=$(_cgl_lint "$d/cgl-split.sh")
    case "$_cgl_m" in
      "LIVE "*) echo "selftest FAIL: LATCH-LINT split mutant SURVIVED: a disjunct split across a backslash line was not refused"; sf=1 ;;
      [0-9]*) echo "selftest PASS: LATCH-LINT split mutant (the disjunct on a continuation line) is killed: the lint names line $(printf '%s' "$_cgl_m" | head -n 1)" ;;
      *) echo "selftest FAIL: LATCH-LINT split mutant: the lint answered [$_cgl_m], neither a line nor LIVE"; sf=1 ;;
    esac
  fi
  # the sentinel mutant: a copy with the _st_end call line removed must read as NOT live (the lint never reached its sentinel)
  awk '$0 != "  _st_end" { print }' "$0" > "$d/cgl-nosent.sh"
  _cgl_m=$(_cgl_lint "$d/cgl-nosent.sh")
  case "$_cgl_m" in
    "LIVE "*) echo "selftest FAIL: LATCH-LINT sentinel mutant SURVIVED: a body with no _st_end sentinel still read as live"; sf=1 ;;
    *) echo "selftest PASS: LATCH-LINT sentinel mutant (the _st_end line removed) is killed: the lint does not report LIVE" ;;
  esac

  # ---- ci-gates-selftest-plant (SWAS-1008 slice 2b fix 2, errata E30 and E55 C(e55a)): the selftest verdict must not depend on adopter-authored
  # bytes. Two fresh no-marker dirs (no docs/ROADMAP-KIT.md) are seeded with a copy of THIS file alone (nothing is copied from the cwd or the
  # kit tree) and a stand-in scripts/otel-trace.sh the cell writes. The second dir then gets adopter-shaped plants: a golden-path.yml (the
  # file that used to flip the kit-marker latch), a sentinel ci.yml, a WAIVER-REGISTER.md, an app script and a THREAT-MODEL.md. The selftest is run
  # in each (nested runs, own TMPDIR, paths normalised); the verdicts must be identical and OK. The mutant puts the golden-path.yml disjunct back
  # into the kit-source latch (:4131) of a third planted dir and its verdict must then DIFFER (the kit-source block runs against the planted
  # ci.yml). No chmod is used, so the file keeps its single EXIT trap (ST6). A nested run is recognised only by a marker file in its own cwd
  # matching the env token; an inherited CG_PLANT_CELL alone never skips the cell.
  if [ -n "${CG_PLANT_CELL:-}" ] && [ -f ./.cg-plant-marker ] && [ "$(cat ./.cg-plant-marker 2>/dev/null)" = "$CG_PLANT_CELL" ]; then
    echo "selftest n/a: ci-gates-selftest-plant (this is a nested run of the cell)"
  else
    _cgp_tok="$$-$(basename "$d")"; _cgp_b="$d/cgp"; mkdir -p "$_cgp_b"
    _cgp_seed() {  # <dir> <script>: a fresh no-marker tree holding only the script under test, a stand-in otel-trace.sh and the nested-run marker
      if [ -L "$1" ] || [ -L "$1/conformance" ] || [ -L "$1/scripts" ]; then echo "selftest FAIL: ci-gates-selftest-plant: refusing to seed through a symlinked directory ($1)"; sf=1; return 1; fi
      mkdir -p "$1/conformance" "$1/scripts"
      if [ -L "$1/conformance/ci-gates.sh" ] || [ -L "$1/scripts/otel-trace.sh" ] || [ -L "$1/.cg-plant-marker" ]; then echo "selftest FAIL: ci-gates-selftest-plant: refusing to seed over a symlink in $1"; sf=1; return 1; fi
      cp "$2" "$1/conformance/ci-gates.sh"
      printf '#!/bin/sh\ncase "${1:-}" in\n  --selftest) exit 0 ;;\n  new-trace) exit 0 ;;\n  span) exit 0 ;;\n  *) exit 2 ;;\nesac\n' > "$1/scripts/otel-trace.sh"
      printf '%s\n' "$_cgp_tok" > "$1/.cg-plant-marker"
    }
    _cgp_plant() {  # <dir>: the adopter-shaped bytes
      if [ -L "$1" ] || [ -L "$1/scripts" ] || [ -L "$1/.github" ] || [ -L "$1/.github/workflows" ]; then echo "selftest FAIL: ci-gates-selftest-plant: refusing to plant through a symlinked directory ($1)"; sf=1; return 1; fi
      mkdir -p "$1/.github/workflows"
      for _cgp_f in .github/workflows/golden-path.yml .github/workflows/ci.yml WAIVER-REGISTER.md scripts/app-build.sh THREAT-MODEL.md; do
        if [ -L "$1/$_cgp_f" ]; then echo "selftest FAIL: ci-gates-selftest-plant: refusing to plant over a symlink ($1/$_cgp_f)"; sf=1; return 1; fi
      done
      printf 'name: adopter-g\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo adopter\n' > "$1/.github/workflows/golden-path.yml"
      printf '# adopter-owned pipeline (brownfield sentinel)\nname: adopter\non: push\njobs:\n  b:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n' > "$1/.github/workflows/ci.yml"
      printf '# Waiver register\n\n| id | status |\n|---|---|\n| branch-protection-plan | active |\n' > "$1/WAIVER-REGISTER.md"
      printf '#!/bin/sh\necho adopter build\n' > "$1/scripts/app-build.sh"
      printf '# Threat model (adopter)\n' > "$1/THREAT-MODEL.md"
    }
    _cgp_sum() {  # <dir>: EVERY entry under <dir> (dirs, links, pipes too), sorted, with its mode, owner, size and mtime, and the checksum of each regular file (the no-write proof compares this before and after a nested run)
      find "$1" | LC_ALL=C sort | while IFS= read -r _cgp_sf; do
        ls -ldn "$_cgp_sf"
        if [ -f "$_cgp_sf" ] && [ ! -L "$_cgp_sf" ]; then cksum "$_cgp_sf"; fi
      done
    }
    _cgp_run() {  # <dir> <tmpdir>: run the selftest in <dir>; print its output (this dir and the tmpdir normalised) and rc; a changed file list or checksum adds a CGP-WROTE line
      mkdir -p "$2"
      _cgp_pre=$(_cgp_sum "$1")
      if [ -z "$_cgp_pre" ]; then echo "CGP-EMPTY: the listing of the tree before the nested run is empty (a broken find must never read as no change)"; fi
      ( cd "$1" && unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE && TMPDIR="$2" GIT_CEILING_DIRECTORIES="$d" CG_PLANT_CELL="$_cgp_tok" sh conformance/ci-gates.sh --selftest 2>&1; echo "verdict-rc=$?" ) | sed -e "s#$2[^ ]*#TMP#g" -e "s#$1#ROOT#g"
      _cgp_post=$(_cgp_sum "$1")
      if [ "$_cgp_pre" != "$_cgp_post" ]; then echo "CGP-WROTE: the nested run changed the files under its own tree"; fi
    }
    _cgp_ok=1
    _cgp_seed "$_cgp_b/plant-a" "$0" || _cgp_ok=0
    _cgp_seed "$_cgp_b/plant-b" "$0" || _cgp_ok=0
    _cgp_plant "$_cgp_b/plant-b" || _cgp_ok=0
    if [ "$_cgp_ok" = 1 ]; then
      _cgp_va=$(_cgp_run "$_cgp_b/plant-a" "$_cgp_b/tmp-a")
      _cgp_vb=$(_cgp_run "$_cgp_b/plant-b" "$_cgp_b/tmp-b")
      if printf '%s\n%s\n' "$_cgp_va" "$_cgp_vb" | grep -qF "CGP-WROTE:"; then
        echo "selftest FAIL: ci-gates-selftest-plant: a nested run wrote into its own tree (an entry, a mode or a checksum under plant-a or plant-b changed)"; sf=1
      fi
      if printf '%s\n%s\n' "$_cgp_va" "$_cgp_vb" | grep -qF "CGP-EMPTY:"; then
        echo "selftest FAIL: ci-gates-selftest-plant: the before-listing of a nested tree was empty, so the no-write proof read nothing"; sf=1
      fi
      if ! printf '%s\n' "$_cgp_va" | grep -qF "OK: ci-gates selftest"; then
        echo "selftest FAIL: ci-gates-selftest-plant: the UNPLANTED no-marker run is not OK ($(printf '%s\n' "$_cgp_va" | grep -F 'selftest FAIL' | head -n 3 | tr '\n' '|'))"; sf=1
      elif [ "$_cgp_va" = "$_cgp_vb" ]; then
        echo "selftest PASS: ci-gates-selftest-plant: planted adopter bytes (golden-path.yml, a sentinel ci.yml, a waiver register, an app script, a threat model) leave the verdict unchanged"
      else
        echo "selftest FAIL: ci-gates-selftest-plant: the verdict moved with adopter-authored bytes ($(printf '%s\n' "$_cgp_vb" | grep -F 'selftest FAIL' | head -n 3 | tr '\n' '|'))"; sf=1
      fi
      # C(e55b), the visible skip: off a kit tree the nested run prints the fixed YF SKIP lines (so the skip is seen, not silent); on a kit tree this run
      # swept the real profiles (_yf_n and _yfi_n count the files read). This run is off-kit when there is no docs/ROADMAP-KIT.md here.
      if printf '%s\n' "$_cgp_va" | grep -qF "selftest SKIP: YF-real — the real-profile sweep is a kit-tree leg" \
         && printf '%s\n' "$_cgp_va" | grep -qF "selftest SKIP: YF-incept — the real-profile sweep is a kit-tree leg"; then
        echo "selftest PASS: YF-skip — off a kit tree YF-real and YF-incept print their fixed SKIP lines"
      else echo "selftest FAIL: YF-skip — the off-kit run did not print both fixed YF SKIP lines"; sf=1; fi
      if [ ! -f "$_yf_root/docs/ROADMAP-KIT.md" ]; then echo "selftest n/a: YF-sweep — not a kit tree, the real-profile sweep is a kit-tree leg"
      elif [ "$_yf_n" -gt 0 ] && [ "$_yfi_n" -gt 0 ]; then echo "selftest PASS: YF-sweep — on a kit tree the real-profile sweeps read $_yf_n (YF-real) and $_yfi_n (YF-incept) profile ci.yml file(s)"
      else echo "selftest FAIL: YF-sweep — on a kit tree the real-profile sweep read nothing (YF-real $_yf_n, YF-incept $_yfi_n)"; sf=1; fi
      awk -v gp="$_cgl_gp" '$0 == "  if [ -f \"$_kr/docs/ROADMAP-KIT.md\" ]; then" { print "  if [ -f \"$_kr/docs/ROADMAP-KIT.md\" ] || [ -f \"$_kr/" gp "\" ]; then"; next } { print }' "$0" > "$_cgp_b/mut.sh"
      if cmp -s "$0" "$_cgp_b/mut.sh"; then
        echo "selftest FAIL: ci-gates-selftest-plant mutant changed nothing (the kit-source latch line is gone or renamed; retarget the sed)"; sf=1
      else
        if _cgp_seed "$_cgp_b/plant-m" "$_cgp_b/mut.sh" && _cgp_plant "$_cgp_b/plant-m"; then
          _cgp_vm=$(_cgp_run "$_cgp_b/plant-m" "$_cgp_b/tmp-m")
          if [ "$_cgp_vm" != "$_cgp_va" ]; then
            echo "selftest PASS: ci-gates-selftest-plant mutant (the golden-path.yml disjunct restored) is killed: the planted verdict differs"
          else
            echo "selftest FAIL: ci-gates-selftest-plant mutant (the golden-path.yml disjunct restored) SURVIVED: the planted verdict agrees, the cell cannot see the latch"; sf=1
          fi
        else
          echo "selftest FAIL: ci-gates-selftest-plant mutant: the mutant dir could not be seeded or planted, so the mutant was not run (never read as killed)"; sf=1
        fi
      fi
    fi
  fi
  _st_end

  if [ "$sf" -eq 0 ]; then echo "OK: ci-gates selftest"; exit 0; else echo "FAIL: ci-gates selftest"; exit 1; fi
}

# Selftest-only verdict writer, moved here from above selftest() (SWAS-363, security seat): it writes sf and _te_ok, so before the marker the non-vacuity
# flip (var=1 -> var=0) would have left every cell through it printing FAIL without being able to fail the run. Functions resolve at call time.
_tt_expect() {  # <leg> <clone> <want-rc> <needle|-> <what> -> runs the SHIPPED body ($_tt_bodyf) in <clone>, in the mode $_tt_mode (UNSET = the variable absent)
  if [ "${_tt_mode+set}" = set ]; then
    if _te_out=$(cd "$2" && env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$d" TRUNK_TAG_WAITS="0 0 0" TRUNK_TAG_REMOTE="$_tt_mode" sh -e "$_tt_bodyf" 2>&1); then _te_rc=0; else _te_rc=$?; fi
  else
    if _te_out=$(cd "$2" && env -u TRUNK_TAG_REMOTE GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$d" TRUNK_TAG_WAITS="0 0 0" sh -e "$_tt_bodyf" 2>&1); then _te_rc=0; else _te_rc=$?; fi
  fi
  _te_ok=1
  [ "$_te_rc" = "$3" ] || _te_ok=0
  if [ "$4" != "-" ]; then case "$_te_out" in *"$4"*) : ;; *) _te_ok=0 ;; esac; fi
  if [ "$_te_ok" = 1 ]; then echo "selftest PASS: $1 — $5"
  else echo "selftest FAIL: $1 — $5 (rc=$_te_rc want $3; needle '$4'; out='$_te_out')"; sf=1; fi
}

# --- SWAS-577: the in-process matcher and the rc-aware wrapper. Below selftest() on purpose: the non-vacuity sweep mutates only lines BEFORE the marker.
# _has <haystack> <needle> — 0 iff the needle occurs in the haystack, literally (equal to grep -F for a needle with no newline). In-process: no fork, no signal, rc 0 or 1 only, so ! _has is safe.
# _has "" "" is true; no call site passes an empty needle.
_has() {
  case $1 in
    *"$2"*) return 0 ;;
  esac
  return 1
}
# _grepx <haystack> <grep-args...> — grep over a captured string, for the shapes case cannot answer (-i, -c, an extracted line). rc 0 and 1 are grep's own answer and pass through.
# Any other rc (an error, a spawn failure, a signal) is NOT an answer: print UNVERIFIED (grep rc=N) to stderr, append one line to the marker file $_unv_f (a $( ) subshell cannot lose a file), and return 2. The verdict reads the marker, never this return code.
_grepx() {
  _gx_h=$1; shift
  _gx_rc=0
  printf '%s\n' "$_gx_h" | grep "$@" || _gx_rc=$?
  case $_gx_rc in
    0|1) return "$_gx_rc" ;;
  esac
  printf 'selftest UNVERIFIED (grep rc=%s): grep %s\n' "$_gx_rc" "$*" >&2
  printf 'rc=%s grep %s\n' "$_gx_rc" "$*" >> "$_unv_f"
  return 2
}
# _unv_end — the final verdict's read of the marker: rc 1 (and one FAIL line naming the count) when any grep call could not answer.
_unv_end() {
  if [ -z "${_unv_f:-}" ] || [ ! -f "$_unv_f" ]; then   # UNVMISS
    echo "selftest FAIL: UNVERIFIED: the marker file is missing or unnamed, so an unanswered grep could not have been recorded"
    return 1
  fi
  [ -s "$_unv_f" ] || return 0
  _un_n=0
  while IFS= read -r _un_l || [ -n "$_un_l" ]; do _un_n=$((_un_n + 1)); done < "$_unv_f"
  echo "selftest FAIL: UNVERIFIED: $_un_n grep call(s) could not answer (rc 2 or more, or a signal), so the verdict is not a PASS"
  return 1
}

# --- SWAS-363: the selftest fails closed ------------------------------------------------------------------------------
# The sentinel is test machinery and sits here, after selftest(), in the oracle region the non-vacuity harness copies unchanged (shell functions resolve at
# call time), so its accumulator flip measures the cells and not the sentinel: a flipped trap beside a flipped end marker would otherwise launder every red to rc 0.
# The selftest used to end with one verdict line (OK: ... exit 0) and nothing checked that the run reached it: a lock helper that aborted
# mid-run (an awk program using one of its own builtin names as a variable) left every later leg unrun and the exit green. Now the EXIT trap forces
# exit 1 unless _st_end was reached, and _st_end fails a run in which any lock family in _ST_SECTIONS was not marked exactly once.
# Ceiling: a leg that goes vacuous INSIDE a section that still reaches its mark is not seen here; its own positive control and mutant are the only defence.
_st_begin() {  # first statement of selftest(): state reset with no conditions (an inherited _st_done=1 must not survive), then the traps
  d=$(mktemp -d)
  _st_done=0 _st_seen='' _st_last=''
  _ST_SECTIONS='SEAMS OT DQ RP KIT AGG LS BP TT TF ST TB SJ LB PPC SCP RS CS GT YF SA'
  trap '_st_rc=$?; rm -rf "$d"; if [ "$_st_done" != 1 ]; then echo "FAIL: ci-gates selftest ended before its end marker (last section: ${_st_last:-none}, rc $_st_rc)" >&2; exit 1; fi; exit "$_st_rc"' EXIT
  trap 'exit 130' INT TERM
}
_st_mark() { _st_seen="$_st_seen $1"; _st_last=$1; }  # a top-level call at the end of each lock family; never in a pipeline or a subshell, where it would be lost
_st_check() {  # <list> <seen> -> rc 0 when every listed id was seen exactly once and nothing else was; names each break
  _sc_bad=0
  for _sc_id in $1; do
    _sc_n=0
    for _sc_s in $2; do
      if [ "$_sc_s" = "$_sc_id" ]; then _sc_n=$((_sc_n + 1)); fi
    done
    if [ "$_sc_n" -eq 0 ]; then echo "section $_sc_id was never reached (a lock family cut short, or its mark is gone)"; _sc_bad=1
    elif [ "$_sc_n" -gt 1 ]; then echo "section $_sc_id was marked $_sc_n times (once is the rule)"; _sc_bad=1; fi
  done
  for _sc_s in $2; do
    case " $1 " in
      *" $_sc_s "*) : ;;
      *) echo "section $_sc_s was marked but is not in _ST_SECTIONS"; _sc_bad=1 ;;
    esac
  done
  [ "$_sc_bad" = 0 ]
}
_st_end() {  # [--no-trap-check] last act before the verdict line: grade the ledger and the EXIT trap, then set the end marker so the verdict line (through sf) decides the exit
  if _st_o=$(_st_check "$_ST_SECTIONS" "$_st_seen"); then
    echo "selftest PASS: ST0 — the run reached its end marker with every section in _ST_SECTIONS marked exactly once"
  else
    printf '%s\n' "$_st_o" | while IFS= read -r _st_l; do echo "selftest FAIL: ST — $_st_l"; done
    sf=1
  fi
  _unv_end || sf=1
  if [ "${1:-}" != --no-trap-check ]; then
    # the shell's own listing of its traps, written from the current shell (no subshell): the sentinel must still be the EXIT trap
    trap > "$d/trap.out" 2>/dev/null || :
    _st8=0
    while IFS= read -r _st8_l || [ -n "$_st8_l" ]; do
      case $_st8_l in
        *_st_done*" EXIT"|*_st_done*" 0") _st8=1 ;;   # ST8EXIT
      esac
    done < "$d/trap.out"
    if [ "$_st8" = 1 ]; then
      echo "selftest PASS: ST8 — the EXIT trap still names _st_done at the end marker"
    else
      echo "selftest FAIL: ST — the EXIT trap was replaced (it no longer names _st_done)"; sf=1
    fi
  fi
  _st_done=1
}
check_st_marks() {  # <ci-gates.sh> -> rc 0 when every _ST_SECTIONS id appears as exactly one plain top-level mark line in selftest(); names each break
  _cm_list=$(sed -n "s/^  _ST_SECTIONS='\(.*\)'\$/\1/p" "$1" | head -n 1)
  if [ -z "$_cm_list" ]; then echo "no _ST_SECTIONS list found in $1"; return 1; fi
  _cm_marks=$(awk '
    /^selftest\(\) \{/ { ins = 1; next }
    ins && /^\}/ { ins = 0 }
    ins && /^[ \t]*#/ { next }
    ins && /(^|[^A-Za-z0-9_])_st_mark([^A-Za-z0-9_]|$)/ {
      if ($0 ~ /^  _st_mark [A-Z0-9]+$/) print "M " $2
      else print "B " $0
    }' "$1")
  _cm_bad=0
  for _cm_id in $_cm_list; do
    _cm_n=$(printf '%s\n' "$_cm_marks" | grep -c "^M $_cm_id\$" || :)
    if [ "$_cm_n" != 1 ]; then echo "section $_cm_id has $_cm_n plain top-level mark lines in selftest(), want exactly 1"; _cm_bad=1; fi
  done
  _cm_extra=$(printf '%s\n' "$_cm_marks" | grep '^B ' || :)
  if [ -n "$_cm_extra" ]; then echo "a mark call that is not a plain top-level line (a pipeline, a subshell, an indented or trailing form would lose it): $_cm_extra"; _cm_bad=1; fi
  for _cm_m in $(printf '%s\n' "$_cm_marks" | sed -n 's/^M //p'); do
    case " $_cm_list " in
      *" $_cm_m "*) : ;;
      *) echo "a mark for $_cm_m is not in _ST_SECTIONS"; _cm_bad=1 ;;
    esac
  done
  # the end marker is set in exactly one place (inside _st_end), and _st_end is called exactly once, at top level, right before the verdict line
  _cm_e=$(awk -v q="'" '
    BEGIN { sq = q "[^" q "]*" q }
    /^[ \t]*#/ { next }
    { l = $0; gsub(sq, " ", l); gsub(/"[^"]*"/, " ", l); sub(/(^|[ \t])#.*$/, " ", l) }
    want && !/^[ \t]*$/ { if ($0 !~ /^  if \[ "\$sf" -eq 0 \]; then echo "OK: ci-gates selftest"/) bad = 1; want = 0 }
    /^_st_end\(\) \{/ { inend = 1 }
    inend && /^\}/ { inend = 0 }
    l ~ /_st_done[ \t]*=[ \t]*1/ { tot++; if (inend) inn++ }
    $0 == "  _st_end" { calls++; want = 1 }
    END { print tot + 0, inn + 0, calls + 0, bad + 0 }' "$1")
  set -- "$1" $_cm_e
  if [ "$2" != 1 ] || [ "$3" != 1 ]; then echo "the end marker must be set by exactly one assignment, inside _st_end() (found $2 in the file, $3 inside _st_end)"; _cm_bad=1; fi
  if [ "$4" != 1 ]; then echo "the selftest must call _st_end exactly once as a plain top-level line (found $4)"; _cm_bad=1; fi
  if [ "$5" != 0 ]; then echo "the _st_end call must be immediately before the verdict line"; _cm_bad=1; fi
  [ "$_cm_bad" = 0 ]
}
check_one_exit_trap() {  # <ci-gates.sh> -> rc 0 when exactly one trap command in the WHOLE file names EXIT (any case) or 0 as a word of its own command (a second would silently replace the sentinel)
  _ce_n=$(awk -v q="'" '
    BEGIN { cmd = "tra" "p"; sq = q "[^" q "]*" q }
    /^[ \t]*#/ { next }
    {
      l = $0
      gsub(sq, " ", l); gsub(/"[^"]*"/, " ", l); sub(/(^|[ \t])#.*$/, " ", l); gsub(/[()]/, " ", l)
      ns = split(l, seg, /[;&|]/)
      for (s = 1; s <= ns; s++) {
        n = split(seg[s], w, /[ \t]+/); at = 0
        for (i = 1; i <= n; i++) if (w[i] == cmd) at = i
        if (at) for (i = at + 1; i <= n; i++) if (toupper(w[i]) == "EXIT" || w[i] == "0") { c++; break }
      }
    }
    END { print c + 0 }' "$1")
  if [ "$_ce_n" != 1 ]; then echo "the file holds $_ce_n exit-trap lines (EXIT or 0), want exactly one, the sentinel in _st_begin: a second would silently replace it"; return 1; fi
  return 0
}

# --selftest dispatch — BEFORE the usage check below, or `--selftest` is read as a filename.
# `exit $?` rather than relying on selftest() to exit: a refactor to `return` would otherwise fall
# through to WORKFLOW="--selftest" and die with a misleading "workflow file not found".
case "${1:-}" in
  --selftest) selftest; exit $? ;;
  # B7: the own-tree leg. Leg B (check_kit_seams) does NOT run in this mode — its resolution root
  # is the kit tree by design; see the OWN-TREE ceiling block above.
  --own-tree)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --own-tree [<root>]" >&2; exit 1; fi
    own_tree_run "${1:-.}"; exit $? ;;
  # B8: the single-sourced disposition query mode (see disposition_query's header above).
  --disposition)
    shift
    if [ $# -ne 2 ]; then echo "usage: ci-gates.sh --disposition <gate-id> <file>" >&2; exit 1; fi
    disposition_query "$1" "$2"; exit $? ;;
  # TIER0-LOCKS-OWED (b): the aggregator needs:/classifier drift-lock. Defaults to this kit's own
  # ci.yml + ci-classify-changes.sh; a selftest fixture passes both explicitly.
  # SWAS-281: the read-only runner-job counter the conformance-mass-budget `jobs` surface reads (see count_legs_run).
  --count-legs)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --count-legs [<root>]" >&2; exit 1; fi
    count_legs_run "${1:-$(dirname "$0")/..}"; exit $? ;;
  # SWAS-409 (CI-SHAPING S4): the shard join's first step (see the SHARD JOINS block above).
  --shard-join)
    shift
    if [ $# -lt 2 ] || [ $# -gt 4 ]; then echo "usage: ci-gates.sh --shard-join <join> \"<leg results>\" [<workflow> [<docs-pin>]]" >&2; exit 1; fi
    shard_join_run "$@"; exit $? ;;
  # SWAS-447: the read-only line-break ban over the kit's judged file set (the tree walk of check_line_breaks_tree).
  --line-breaks)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --line-breaks [<root>]" >&2; exit 1; fi
    check_line_breaks_tree "${1:-$(dirname "$0")/..}"; exit $? ;;
  # SWAS-499: the read-only shellcheck pin lock over every workflow file (the tree walk of check_shellcheck_pin_tree).
  --shellcheck-pin)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --shellcheck-pin [<root>]" >&2; exit 1; fi
    check_shellcheck_pin_tree "${1:-$(dirname "$0")/..}"; exit $? ;;
  # SWAS-382 S1: the cheap-set lock (see the CS block above). Defaults to this kit's own ci.yml; the selftest passes a fixture or a mutated copy of this script.
  --cheap-set)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --cheap-set [<workflow>]" >&2; exit 1; fi
    check_cheap_set "${1:-$(dirname "$0")/../.github/workflows/ci.yml}"; exit $? ;;
  # SWAS-382 S1: the sbom job's copied blocks equal artifact-gate's (see the SBOM PARITY block above); same defaults as --cheap-set.
  --sbom-parity)
    shift
    if [ $# -gt 1 ]; then echo "usage: ci-gates.sh --sbom-parity [<workflow>]" >&2; exit 1; fi
    check_sbom_parity "${1:-$(dirname "$0")/../.github/workflows/ci.yml}"; exit $? ;;
  # SWAS-382 S3: the runtime-gate lock (see the GT block above). Defaults to this kit's own ci.yml and decider; the selftest passes mutated copies of both.
  --gate-shape)
    shift
    if [ $# -gt 2 ]; then echo "usage: ci-gates.sh --gate-shape [<workflow> [<decider>]]" >&2; exit 1; fi
    check_gate_shape "${1:-$(dirname "$0")/../.github/workflows/ci.yml}" "${2:-$(dirname "$0")/ci-gate-state.sh}"; exit $? ;;
  --aggregator-lock)
    shift
    _al_root="$(dirname "$0")/.."
    _al_y="${1:-$_al_root/.github/workflows/ci.yml}"
    _al_c="${2:-$_al_root/conformance/ci-classify-changes.sh}"
    aggregator_needs_lock "$_al_y" "$_al_c" "${3:-}"; exit $? ;;
esac

WORKFLOW=""; EXPECT_SEAMS=0
for _a in "$@"; do
  case "$_a" in
    (--expect-seams) EXPECT_SEAMS=1 ;;
    (-*) echo "usage: ci-gates.sh <workflow-file> [--expect-seams] | --selftest" >&2; exit 1 ;;
    (*) [ -n "$WORKFLOW" ] && { echo "usage: ci-gates.sh <workflow-file> [--expect-seams]" >&2; exit 1; }
        WORKFLOW=$_a ;;
  esac
done

if [ -z "$WORKFLOW" ]; then
  echo "usage: ci-gates.sh <workflow-file> [--expect-seams] | --selftest" >&2
  exit 1
fi
if [ ! -f "$WORKFLOW" ]; then
  echo "error: workflow file not found: $WORKFLOW" >&2
  exit 1
fi

# 8 standardized step ids implementing the 7 contract gates
# (gate 7 = supply-chain = gate-sbom + gate-provenance). 'install' is setup, not a gate.
# ALIASED to the single OWN_GATE_IDS list (B7): a second literal copy would be a drift pair
# nothing locks — Leg A and the own-tree leg must judge the same contract.
REQUIRED="$OWN_GATE_IDS"

missing=""
for gate in $REQUIRED; do
  # GitHub Actions step id, OR GitLab CI job key (a top-level job named exactly gate-X).
  gh_id="^[[:space:]]*(-[[:space:]]+)?id:[[:space:]]*[\"']?${gate}[\"']?[[:space:]]*(#.*)?\$"
  gl_job="^${gate}:[[:space:]]*(#.*)?\$"
  if ! grep -Eq "$gh_id" "$WORKFLOW" && ! grep -Eq "$gl_job" "$WORKFLOW"; then
    missing="$missing $gate"
  fi
done

if [ -n "$missing" ]; then
  echo "FAIL: $WORKFLOW is missing required CI gate(s):$missing" >&2
  echo "See DEVELOPMENT-STANDARDS.md §14 (CI/CD Pipeline)." >&2
  exit 1
fi

check_kit_seams "$WORKFLOW" "$(dirname "$0")/.." "$EXPECT_SEAMS" || exit 1

echo "OK: $WORKFLOW declares all required CI gates ($REQUIRED)"
exit 0
