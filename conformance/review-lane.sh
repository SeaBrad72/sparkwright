#!/bin/sh
# Why this gate: docs/architecture/2026-09-04-loop-stage-artifact-gate-design.md
# Also: docs/architecture/2026-09-05-review-lane-waiting-is-green-design.md
# review-lane.sh — LOOP-STAGE-ARTIFACT-GATE: the PLAN and REVIEW stages must leave ARTIFACTS, and the
# review artifact must name a reviewer who is not the builder.
#
# ⚠️ THE ATTESTATION LEG IS GONE (`REVIEW-LANE-WAITING-IS-GREEN`, 2026-09-05). This script no longer
# reads the forge at all, in any mode. It grades ARTIFACTS — a property of the code, decided once per
# push — and exits 0 or 2. There is no waiting state left to colour, because there is nothing left in
# it that waits on a human.
#   WHY: the leg returned rc 1 (WAITING) until a non-author approval sat on the head. A CI job has no
#   yellow, so WAITING rendered RED, and nothing triggers on `pull_request_review`, so the Approve that
#   cleared it never re-ran the job — measured on three consecutive PRs (#644, #645, #646), each
#   cleared by a MANUAL re-run of a matrix that had already graded the tree once.
#   WHAT REPLACES IT: nothing here — the forge's own review requirement, which enforces the same three
#   properties server-side, on every merge attempt, with no run and no colour:
#     a non-author APPROVED review exists  ->  required_approving_review_count >= 1
#     the approval sits on THIS head       ->  dismiss_stale_reviews (a push dismisses prior approvals)
#     the approver did not write the head  ->  require_last_push_approval (supersedes the deleted
#                                              rl_role_swap login-vs-email heuristic, as a rule)
#   All three are asserted live by `conformance/branch-protection.sh` (the `branch-protection-live`
#   required context). THE SETTINGS ARE THE CONTROL; THIS CHECK IS THE EXPLANATION — drop any of them
#   and an unattested PR merges green. That dependency is declared, not hidden (`REQUIRED-CHECKS.md`).
#
# ⚠️ THIS FILE WAS A 23-LINE PRESENCE CHECK UNTIL 2026-09-04 and is now a RECORD GRADER. The presence
# legs are KEPT VERBATIM as one leg (rl_presence_leg) — they were never wrong, only insufficient: they
# proved the TEMPLATE ships, never that anyone instantiated it. Measured at design time: zero review
# records existed in this tree and the shipped template had never been instantiated.
#
# WHAT IT PROVES, AND WHAT IT DOES NOT (design section 5 — read before quoting a green).
#   PROVES: a plan file and a review record exist at the graded head, are tracked regular files, are
#   well-formed, name commits INSIDE this PR, name a Reviewer string that differs from the Builder
#   string, close every round, dispose of every finding, resolve every design-promised control to an
#   EXECUTABLE line, and carry a security-review verdict (or a waiver with all four D-240904-1
#   criteria). A design doc this change adds carries the thirteen lens names under a Lens review heading
#   (presence, never content; DESIGN-SKILL-LENS-LIST).
#
#   ⚠️ THE REVIEWER TYPES NOTHING (owner ruling `D-240904-2`, 2026-09-04). Before that ruling the gate
#   required the approver to paste a typed attestation line (record path, its sha256, the head sha and
#   the security state) into the review body, and graded that line. It is STRUCK, with the stamp-
#   printing mode and the whole body-parsing arm.
#   The reason is the kit's own doctrine turned on itself: a typed line is AUTHOR-CONTROLLED TEXT. It
#   proved only that a human could copy a string a command printed for them — the ceremony was real,
#   the assurance was not — while making the approver's job a two-step ritual that a busy reviewer
#   would satisfy by pasting without reading, which is the very posture the row exists to end.
#   The keystroke that remains is a plain non-author Approve, and the forge — not this script — is
#   what binds it to the tree.
#
#   DOES NOT PROVE: that the reviewer read the diff, or the record, or that the findings are real, or
#   ANYTHING AT ALL ABOUT WHO APPROVED — since 2026-09-05 that is the forge's question, and this
#   script does not re-verify branch protection at runtime (the workflow token cannot read it;
#   `D-240828-1` (4)). What the gate buys is that "never reviewed" is RED: the record's own grading
#   (rules 2-7) refuses a PR with no record, a malformed one, or one whose reviewer is its builder.
#
# THE GRADER'S POSTURE (design 4.3, vet H4). In CI this script runs from the BASE tree, and everything
# it reads from the PR head is read AS AN OBJECT (`git ls-tree`, `git cat-file -p <head>:<path>`) —
# never a checkout. PR-head code therefore cannot alter the grader that judges it. Corollary, and it
# is disclosed rather than hidden: on the PR that INTRODUCES this grader the base tree still holds the
# 23-line presence check, so THAT PR CANNOT BE ITS OWN FIRST CI-GRADED RUN. It is graded by hand.
#
# HEAD-SIDE CONFINEMENT (design section 7, vet M4) — everything read from the head is DATA:
# trailer values are charset-bounded, prefix-bounded, `.md`-suffixed and traversal-free; the record
# blob must be mode 100644 (a symlink or a gitlink is refused); it must not carry the template's own
# "Copy into your project" marker sentence nor `___` placeholder residue; it is size-bounded; and C0
# bytes are stripped from anything that reaches a log or a step summary.
#
# EXIT CONTRACT — a two-value contract since `REVIEW-LANE-WAITING-IS-GREEN` (2026-09-05):
#     0  PASS, or N-A (the scope cut: an ORDINARY change-set that is also DOCS-ONLY owes nothing)
#     2  ANOMALY / REFUSAL — a missing, malformed, unreadable or self-reviewed RECORD (rules 2-7), or
#        a change-set the gate could not derive.
#   ⚠️ rc 1 IS RETIRED. It meant WAITING — "a human has not acted yet" — and it was the only rc this
#   gate could return that a CI job cannot render: a job has no yellow, so it showed RED and needed a
#   manual re-run to clear. Every property it waited on is now the forge's (see the block above). The
#   value is left UNUSED rather than recycled, so an old runner, an old workflow copy or a stale local
#   script that still branches on `rc == 1` finds nothing that produces it.
#   `--selftest` is NOT part of that contract: it returns 1 on a genuine suite failure.
#
# Usage:
#   sh conformance/review-lane.sh --pr <n> --head <sha> [--base-ref <ref>]   (the CI predicate)
#   sh conformance/review-lane.sh --pre-push                                 (operator, branch-keyed)
#   sh conformance/review-lane.sh --pr <n> --head <sha> --target <abs toplevel>  (contributor mode, SWAS-1292; also --pre-push)
#   sh conformance/review-lane.sh --selftest
#   `--target <abs>` (at most once; --pr and --pre-push only) grades THAT clone instead of this kit's own tree: RL_REPO is the
#   target, the class child gets `--target` and `--mode`, and the graded head must be the target's checked-out HEAD (RL-TARGET-HEAD).
#   Detection runs once (kit_mode, through scripts/kit-mode-lib.sh). `adopted` on a foreign target is refused (rc 2).
#   CONTRIBUTOR (SWAS-1297, P4b-1): the record legs run, bound by sha256 and not by tree path. Each `Kit-Plan` and `Kit-Review` value
#   is `sha256:<64 lower-case hex>` and is looked up BY HASH in the person's records dir (`kit_records_dir`; plans/ and reviews/), each
#   candidate copied once and the COPY hashed (`kit_record_by_hash`); zero or two matches is rc 2. A review is graded by rules 3-7 and
#   10 on that copy, and every commit it cites must lie inside this change (merge-base with the write remote's trunk). Rule 9 reads the
#   design the head's GO record binds from `ceremony-binding.sh --print-bound-design` (a child, scrubbed env) and re-resolves it by
#   hash with its own copy (`kit_record_named`). Rule 10's seat vocabulary is read from THIS kit's `agents/` (KIT_ROOT), never the
#   target's tree. A tree-path value is refused (RL-PATH-CONTRIB). Every contributor pass line is labelled `(attested, local)`:
#   the records are the person's own, so the verdict is a ceiling, not an authentication.
#   An ORDINARY head that carries neither trailer prints the legs as `not run` (the size ceiling reads the team tracker; P9), rc 0,
#   which grades nothing about them. UNION (any offline or odd answer): a SENSITIVE or CONTROL-PLANE head is refused
#   (CONTRIB-MODE-UNVERIFIED, rc 2); an ordinary head runs the adopted legs as P4a-1 built them.
#   SWAS-1270 (P6a): in CONTRIBUTOR mode only, `Kit-Plan` and `Kit-Review` are read at the sha `loop-state.sh --declaring <head>` names (rl_declaring_sha):
#   the head, or the declared first parent behind a forge "Update branch" merge when loop-state's five legs hold. A child that fails answers the head.
#   Adopted mode, union mode and a run with no --target never call it and read the head exactly as before.
#   Every `--target` verdict prints the five identity lines (target, graded sha, remote, mode, team sensitive file) on stdout.
#   `--pr <n>` is still ACCEPTED and still validated, and nothing reads it: the CI call site and the
#   version-skew probe both key on the flag, and the number is what a future forge-side leg would need.
#   The two modes now grade the SAME question; they differ only in how the head and base are supplied.
#
# What it changes: nothing — read-only. Reads git objects and the working tree's shipped docs. WITHOUT
# `--target` IT READS NO FORGE STATE AND REQUIRES NO NETWORK, NO `gh` AND NO `jq`, in either mode — pinned by
# the `forge never read` selftest case, whose aborting `gh` stub must never be invoked. UNDER `--target` it
# makes one forge read, `kit_mode` (the mode detection), and nothing else.
set -eu
# shellcheck disable=SC1007 # `CDPATH= cd` clears CDPATH for this one command so a user's CDPATH cannot
# redirect the cd; the empty assignment is intentional, not a mistyped value.
DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

# The repository whose HEAD is graded. Production is this repo; selftest() points it at throwaway
# fixtures IN-PROCESS. Deliberately NOT environment-overridable (the banked OBLIGATION-TESTMODE-ENV-FLAG
# rule): a gate whose graded tree can be moved by an ambient variable grades nothing.
RL_REPO="$DIR"
# SWAS-1292 (contributor mode). Plain script variables, set unconditionally here and only ever reassigned by rl_target_entry (and by
# selftest(), in-process): NEVER read from the environment. TGT is the graded clone under --target (empty = today's behaviour);
# G_MODE is adopted|contributor|union; G_REMOTE is the target's write remote ('' = none found, which grades union).
TGT=""; G_MODE=""; G_REMOTE=""; RL_CONTRIB=0; _rl_lib_loaded=0; _rl_target=""; _rl_target_n=0
RL_NOTRUN='not run (contributor mode: the size ceiling reads the team tracker; P9)'
# SWAS-1297: the in-process seam for rule 9's child (ceremony-binding --print-bound-design). A plain unconditional assignment: only selftest()
# reassigns it, never the environment (the KIT_MODE_FN precedent). The child runs its own mode detection, which a selftest cannot stub across a process.
RL_BOUND_FN=rl_bound_design
# SWAS-1270 (P6a): the in-process seam for the declaring-commit resolver (rl_declaring_sha: one `loop-state.sh --declaring` child). Same rule as
# RL_BOUND_FN: a plain unconditional assignment, only selftest() reassigns it (the child runs its own mode detection, which a selftest cannot stub
# across a process; the real arm is graded by loop-state's own selftest, cells R1a and RB). Called ONLY under --target in contributor mode.
RL_DECL_FN=rl_declaring_sha
# RECORD SIZE BOUND — 16 KB since 2026-09-04 (orchestrator design amendment; design §7, §10).
#
# ⚠️ IT WAS 8192, AND THAT NUMBER WAS BORROWED FROM THE WRONG THING. 8 KB is the STEP-SUMMARY RENDER
# precedent — the bound on how much text a gate may push into a GitHub summary before the forge drops
# it. This record is not rendered anywhere: it is a FILE, read as a git object, that must hold EVERY
# review round, every finding with its disposition, the design-promised-controls table and the security
# verdict. MEASURED on this gate's own record: 8171 bytes with ONE round recorded — a second round
# could not have fitted. A bound that refuses a record for carrying the second review is the gate
# refusing the very thing it exists to require, so the number now comes from the artifact's job rather
# than from an unrelated render limit.
# The head-side confinement argument is UNCHANGED and still holds at 16 KB: the point of a bound here is
# that an unbounded blob from the PR head must not be read into memory or into a log, not that records
# should be short. C0 stripping and the `grep -F` marker check are what actually confine the content.
RL_MAX_RECORD_BYTES=16384
# THE TEMPLATE MARKER, and its ceiling, stated (measured on this gate's own review record at the fix
# round): the match is a `grep -F` for the sentence anywhere in the file, so a record that legitimately
# QUOTES the marker while discussing it is refused exactly like an uncopied template. That is the blunt
# end of a blunt instrument and it is kept blunt on purpose — every narrowing (line position, "only
# outside code spans", pairing with a second template-only anchor) is a way for a real template to slip
# through, and the remedy for the false positive is one word of prose in the record.
RL_TEMPLATE_MARKER='Copy into your project'
RL_PLAN_PREFIX='docs/plans/'
RL_REVIEW_PREFIX='docs/reviews/'
# DESIGN-SKILL-LENS-LIST: the design docs this gate grades for lens PRESENCE, and the thirteen lens names a
# `## Lens review` table must carry. Constants, not environment-overridable (the rule above): there are two
# copies, this list and the table in skills/design/SKILL.md, kept in step by two selftest cells (the positive
# cell copies the skill's section, so a name here that the skill lacks reds it; the Team coexistence cell
# reds a design that lacks that one row, so dropping lens 13 from this list cannot pass unseen). The second
# direction is guarded for lens 13 only: a lens the skill gains later owes its own negative cell here.
RL_DESIGN_GLOB='docs/architecture/*-design.md'
RL_LENSES='Project principles
Friction
Software practice
Agentic practice
CI
DevOps and operations
Security, privacy and guardrails
Cost and efficiency
Product
Design
Architecture
UX and accessibility
Team coexistence'
# The four D-240904-1 waiver criteria, verbatim tokens. A security waiver must carry ALL FOUR — the
# design's test made literal, so "waived" can never be a bare word.
RL_WAIVER_CRITERIA='no-untrusted-input no-new-permission no-control-plane-surface no-operator-shell'
# THE STATE TOKENS ARE LINE-ANCHORED, NOT SUBSTRINGS, and that is a defect found and fixed during this
# build rather than shipped: a bare `grep 'ran'` matches `warranted`, `transparent`, `guarantee` — so a
# security section that said "no review was warranted" would have read as `ran` and been asked only for
# a verdict word. The token must open the line (optionally after a list bullet or `**`), and `waived`
# is anchored the same way so the two states cannot both match on prose.
RL_SEC_RAN_RE='^[[:space:]]*[-*]*[[:space:]]*(\*\*)?ran([^A-Za-z]|$)'
RL_SEC_WAIVED_RE='^[[:space:]]*[-*]*[[:space:]]*(\*\*)?waived([^A-Za-z]|$)'
# The only paths a commit AFTER the closing APPROVE round may touch (rule 3, vet H3). Without this the
# closed-round rule is unsatisfiable: the commit that appends the APPROVE row cannot cite its own sha.
RL_POST_APPROVE_PATHS="$RL_REVIEW_PREFIX $RL_PLAN_PREFIX BACKLOG.md"

# rl_safe — strip C0 + DEL before any head-controlled value reaches a log or the step summary
# (loop-state's measured rule: CR/LF alone still leaves ANSI/ESC log corruption reachable).
rl_safe() { LC_ALL=C printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177'; }

# ── LEG 0: the presence check this file used to BE. Kept whole. It reads $DIR (the tree the script
#    ships in), never $RL_REPO, so it asks the same question in the kit and in an adopter export while
#    the grading legs below are pointed at a fixture.
rl_presence_leg() {
  _rp=0
  _need()  { [ -e "$DIR/$1" ] || { echo "FAIL: missing $1"; _rp=1; }; }
  _grepq() { grep -qi "$2" "$DIR/$1" 2>/dev/null || { echo "FAIL: $1 missing '$2'"; _rp=1; }; }
  _need templates/REVIEW-RECORD-TEMPLATE.md
  _need templates/PLAN-RECORD-TEMPLATE.md
  _need docs/operations/review-lane.md
  _grepq docs/operations/review-lane.md 'High-risk'
  _grepq docs/operations/review-lane.md 'compensating'
  _grepq docs/operations/review-lane.md 'enforce_admins'
  _grepq templates/REVIEW-RECORD-TEMPLATE.md 'Acknowledgments'
  _grepq DEVELOPMENT-PROCESS.md 'review-lane'
  _grepq conformance/audit-evidence-checklist.md 'REVIEW-RECORD'
  return "$_rp"
}

# ── THE BASE. Same candidate-ladder SHAPE as ceremony-binding's containment_base: caller-first,
#    LOCAL READS ONLY (a merge gate that needs the network fails for the network's reasons). An
#    unresolvable base makes rl_base return 1 and the caller decides: `--pr` refuses with RL-NO-BASE,
#    `--pre-push` degrades (see below). Prints merge-base(base, head).
#    A SUPPLIED base resolves through exact refs only (SWAS-1264). Every supplied candidate other than the
#    40-hex sha is checked with `show-ref --verify`, so no name falls through git's lookup rules (even a
#    refs/-prefixed one) to a tag; it is then resolved once to a commit id, and that id, not the name,
#    reaches merge-base. The ladder, in order:
#      40-hex sha      -> the sha as an object id, then refs/remotes/origin/<sha>
#      refs/heads/* or refs/remotes/*  -> the value, then refs/remotes/origin/<value>
#      origin/<rest>   -> refs/remotes/origin/<rest>, then refs/remotes/origin/origin/<rest>
#      any other <b>   -> refs/heads/<b>, then refs/remotes/origin/<b> (local first)
#    Narrowed spellings (an abbreviated sha, a tag, a 64-hex id, a bare HEAD (it resolves only as
#    refs/remotes/origin/HEAD where that symref exists), FETCH_HEAD / origin, <other-remote>/<b>) no longer resolve. An unresolvable supplied base makes `--pr` refuse with RL-NO-BASE
#    (rc 2, see rl_run); `--pre-push` grades the head commit's own files with the docs-only cut DISABLED.
#    The no-base ladder (origin/HEAD, origin/main, ...) is unchanged: local short names, no show-ref.
rl_base() {   # $1 = graded head
  _rb_cands=""; _rb_sup=0; _rb_hex=0
  # SWAS-1292: the remote the ladder reads. `origin` without --target (byte-identical); the target's write remote under
  # --target, and an empty one there is NO base (the caller's existing RL-NO-BASE path), never a fall-through to another remote.
  _rb_rr=origin
  if [ -n "$TGT" ]; then
    [ -n "$G_REMOTE" ] || return 1
    _rb_rr="$G_REMOTE"
  fi
  if [ -n "${_rl_base_ref:-}" ]; then
    case "$_rl_base_ref" in
      -*) return 1 ;;
    esac
    case "$_rl_base_ref" in
      ''|*[!A-Za-z0-9_.:/-]*) return 1 ;;
    esac
    if [ "$RL_CONTRIB" = 1 ]; then
      # SWAS-1297 (review R1): in contributor mode a supplied base is the write remote's trunk as an exact ref and nothing else: never a 40-hex sha
      # (it skips show-ref), never another refs/remotes/<r>/* branch, never a local branch. Anything else is no base (RL-NO-BASE, rc 2).
      # The trunk is derived as the unsupplied ladder derives it (the write remote's HEAD symref, then its main, then its master; the first that
      # exists as an exact ref), never hardcoded: a team's trunk may be named anything. The symref target counts only inside this remote's namespace.
      _rb_trunk=""
      _rb_dh=$(git -C "$RL_REPO" symbolic-ref --quiet "refs/remotes/$_rb_rr/HEAD" 2>/dev/null || true)
      case "$_rb_dh" in
        "refs/remotes/$_rb_rr/"*) ;;
        *) _rb_dh="" ;;
      esac
      for _rb_t in "$_rb_dh" "refs/remotes/$_rb_rr/main" "refs/remotes/$_rb_rr/master"; do
        [ -n "$_rb_t" ] || continue
        git -C "$RL_REPO" show-ref --verify --quiet -- "$_rb_t" 2>/dev/null || continue
        _rb_trunk="$_rb_t"; break
      done
      [ -n "$_rb_trunk" ] || return 1
      [ "$_rl_base_ref" = "$_rb_trunk" ] || [ "refs/remotes/$_rb_rr/$_rl_base_ref" = "$_rb_trunk" ] || return 1
    fi
    _rb_hex=0
    case "$_rl_base_ref" in
      *[!0-9a-f]*) ;;
      *) if [ "${#_rl_base_ref}" -eq 40 ]; then _rb_hex=1; fi ;;
    esac
    _rb_sup=1
    if [ "$RL_CONTRIB" = 1 ]; then
      # Nit 8: under contributor mode the candidate is exactly the derived trunk ref; a 40-hex trunk NAME is never read as an object id.
      _rb_cands="$_rb_trunk"; _rb_hex=0
    elif [ "$_rb_hex" = 1 ]; then
      _rb_cands="$_rl_base_ref refs/remotes/$_rb_rr/$_rl_base_ref"
    elif [ -n "$TGT" ]; then
      # SWAS-1292 (errata E2): under --target a supplied base comes only from refs/remotes/<G_REMOTE>/*, never a local branch, tag or short name.
      case "$_rl_base_ref" in
        refs/remotes/"$_rb_rr"/*) _rb_cands="$_rl_base_ref refs/remotes/$_rb_rr/$_rl_base_ref" ;;
        *) _rb_cands="refs/remotes/$_rb_rr/$_rl_base_ref" ;;
      esac
    else
      case "$_rl_base_ref" in
        refs/heads/*|refs/remotes/*) _rb_cands="$_rl_base_ref refs/remotes/$_rb_rr/$_rl_base_ref" ;;
        "$_rb_rr"/*) _rb_cands="refs/remotes/$_rl_base_ref refs/remotes/$_rb_rr/$_rl_base_ref" ;;
        *) _rb_cands="refs/heads/$_rl_base_ref refs/remotes/$_rb_rr/$_rl_base_ref" ;;
      esac
    fi
  else
    if [ -n "$TGT" ]; then
      # SWAS-1292 (security finding 4, errata E2): under --target the ladder is the write remote's FULL refs only, each
      # checked with show-ref --verify below — no short names, no local main/master fallback.
      _rb_sup=1
      _rb_cands="refs/remotes/$_rb_rr/HEAD refs/remotes/$_rb_rr/main refs/remotes/$_rb_rr/master"
    else
      _rb_dh=$(git -C "$RL_REPO" symbolic-ref --quiet --short "refs/remotes/$_rb_rr/HEAD" 2>/dev/null || true)
      _rb_cands="$_rb_dh $_rb_rr/main $_rb_rr/master main master"
    fi
  fi
  # shellcheck disable=SC2086 # deliberate word-split; under --target every element is a full ref built from a remote name kit_gate_remote validated (kit_remote_name_ok), else a literal or charset-checked value.
  for _rb_c in $_rb_cands; do
    [ -n "$_rb_c" ] || continue
    if [ "$_rb_sup" = 1 ]; then
      # A supplied 40-hex value is the one candidate that skips the exact-ref check (SWAS-1264 E1).
      if [ "$_rb_hex" != 1 ] || [ "$_rb_c" != "$_rl_base_ref" ]; then
        git -C "$RL_REPO" show-ref --verify --quiet -- "$_rb_c" 2>/dev/null || continue
      fi
    fi
    _rb_id=$(git -C "$RL_REPO" rev-parse -q --verify "$_rb_c^{commit}" 2>/dev/null) || continue
    [ -n "$_rb_id" ] || continue
    if _rb_mb=$(git -C "$RL_REPO" merge-base "$_rb_id" "$1" 2>/dev/null) && [ -n "$_rb_mb" ]; then
      printf '%s\n' "$_rb_mb"; return 0
    fi
  done
  return 1
}

# ── CONTRIBUTOR MODE (SWAS-1292, P4a-1). Everything below runs ONLY under --target; without it none of it is reached.
# rl_load_lib — source scripts/kit-mode-lib.sh once, from the KIT's own tree ($DIR), never the target's. A failure is fail-closed.
rl_load_lib() {
  if [ "$_rl_lib_loaded" = 1 ]; then return 0; fi
  [ -r "$DIR/scripts/kit-mode-lib.sh" ] || return 1
  # shellcheck source=/dev/null
  . "$DIR/scripts/kit-mode-lib.sh" || return 1
  KIT_MODE_FN=kit_mode   # the in-process test seam (LS_CLASS_FN precedent): only selftest() reassigns it; never read from the env
  _rl_lib_loaded=1
  return 0
}

# rl_target_entry — I1/I3 at entry. Needs $_rl_target. Sets TGT, RL_REPO, G_REMOTE, G_MODE, RL_CONTRIB. rc 0 | 2.
# DIALS (I8): this gate reads no dial (no .kit/dials.conf, no environment value), so there is nothing to pin to strict here.
# Neither refusal message below names a path in the target.
rl_target_entry() {
  if ! rl_load_lib; then echo "RL-TARGET-LIB: scripts/kit-mode-lib.sh could not be loaded, so the mode cannot be detected — fail closed"; return 2; fi
  _rt_top=$(kit_target_ok "$_rl_target") || { echo "RL-TARGET: --target '$(rl_safe "$_rl_target")' is refused (it must be the absolute toplevel of a git clone)"; return 2; }
  [ -n "$_rt_top" ] || { echo "RL-TARGET: --target resolved to nothing — fail closed"; return 2; }
  # kit_mode runs ONCE: the remote is found locally, then detection judges it. A failed remote read is union (never a downgrade).
  G_REMOTE=$(kit_gate_remote "$_rt_top") || G_REMOTE=""
  G_MODE=$(kit_gate_mode "$_rt_top" "$G_REMOTE") || G_MODE=union
  case "$G_MODE" in
    adopted|contributor|union) ;;
    *) G_MODE=union ;;
  esac
  _rt_kit=$(cd -P -- "$DIR" && pwd -P)
  if [ "$G_MODE" = adopted ] && [ "$_rt_top" != "$_rt_kit" ]; then
    if kit_target_has_kit "$_rt_top"; then
      echo "RL-TARGET-ADOPTED: adopted target: run the target's own gates."
    else
      echo "RL-TARGET-ADOPTED: detection says adopted, but this clone carries no kit: check the write remote (T6)."
    fi
    return 2
  fi
  TGT="$_rt_top"; RL_REPO="$_rt_top"
  # Only a definite contributor takes the contributor arm (records by hash). Union runs every leg like adopted, except that a
  # sensitive or control-plane union head is refused (CONTRIB-MODE-UNVERIFIED, in rl_run; PE1).
  RL_CONTRIB=0
  [ "$G_MODE" = contributor ] && RL_CONTRIB=1
  return 0
}

# ── CONTRIBUTOR MODE, P4b-1 (SWAS-1297). The record legs, bound by sha256 from the person's records dir. Plan docs/plans/2026-12-06-contributor-mode-p4b-1-1297-plan.md
# Task C; errata PE1 (union) and PE3 (the bound design). Every value read from the head is DATA (charset-checked, hash-form only); every record is read from a
# COPY the lib made and hashed (kit_record_by_hash / kit_record_named), never from the original.

# rl_bound_design <scratch> — rule 9's child: the design the head's GO record binds, as ceremony-binding prints it (PE3). Its stdout is the answer, its rc the verdict
# (nonzero on ANY refusal), its stderr is kept in <scratch>/cb.err. The environment is scrubbed as rl_class's is: KIT_ADAPTERS_DIR and KIT_UNION_LIB move the
# class set. The child runs its own mode detection (one more forge read, fail closed).
rl_bound_design() {
  env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/ceremony-binding.sh" --target "$TGT" --print-bound-design 2>"$1/cb.err"
}

# rl_declaring_sha <head> — SWAS-1270 (P6a): the sha the head's Kit-Plan and Kit-Review are read at. ONE derivation, loop-state's: this asks
# `loop-state.sh --declaring <head> --target <TGT>` (plus --trunk when --base-ref named the trunk) and prints the sha it answers. A forge
# "Update branch" merge carries no trailers, so a declared PR would otherwise red here at the merge head; loop-state moves to the declared first
# parent only in contributor mode and only when its five legs hold. FAILS CLOSED TO THE HEAD: a child that fails, or prints anything but one
# 40-hex object name that is a commit here, makes the answer the head, so a broken resolver can only keep today's reading.
# SWAS-1270 (P6a review): the answer must also BE the head or an ANCESTOR of it (a name the child printed for some other commit is refused), and the child
# runs with KIT_ADAPTERS_DIR / KIT_UNION_LIB scrubbed, as rl_bound_design's does (they move the class set the child's own mode read could consult).
rl_declaring_sha() {   # $1 = head
  _ds_t=""
  # --base-ref may be given as a full ref, `<remote>/<name>` or a bare name; loop-state's --trunk takes the bare name.
  if [ -n "${_rl_base_ref:-}" ]; then _ds_t="${_rl_base_ref#refs/remotes/"$G_REMOTE"/}"; _ds_t="${_ds_t#"$G_REMOTE"/}"; fi
  if [ -n "$_ds_t" ]; then
    _ds_o=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/loop-state.sh" --declaring "$1" --trunk "$_ds_t" --target "$TGT" 2>/dev/null) || { printf '%s\n' "$1"; return 0; }
  else
    _ds_o=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/loop-state.sh" --declaring "$1" --target "$TGT" 2>/dev/null) || { printf '%s\n' "$1"; return 0; }
  fi
  case "$_ds_o" in
    *[!0-9a-f]*|'') printf '%s\n' "$1"; return 0 ;;
  esac
  if [ "${#_ds_o}" -ne 40 ] || ! git -C "$RL_REPO" cat-file -e "$_ds_o^{commit}" 2>/dev/null; then printf '%s\n' "$1"; return 0; fi
  if [ "$_ds_o" != "$1" ] && ! git -C "$RL_REPO" merge-base --is-ancestor "$_ds_o" "$1" 2>/dev/null; then printf '%s\n' "$1"; return 0; fi
  printf '%s\n' "$_ds_o"
}

# rl_contrib_lookup_err <err file> — each stderr line of a lib lookup, C0-stripped and tokened
rl_contrib_lookup_err() {
  while IFS= read -r _cle; do
    printf '%s\n' "RL-RECORD-LOOKUP: $(rl_safe "$_cle")"
  done < "$1"
}

# rl_contrib_one <key> <value> — one Kit-Plan / Kit-Review value in contributor mode: hash form only, looked up by hash in the records dir (the dir is $_cv_rec),
# the copy graded. Prints one refusal per defect. 0 | 2.
rl_contrib_one() {
  if ! kit_hash_value_ok "$2"; then
    case "$2" in
      */*|*.md) echo "RL-PATH-CONTRIB: '$(rl_safe "$2")' is a tree path ($1 names a committed artifact; contributor mode binds by sha256) — fix: carry sha256:<64 lower-case hex> of the file in the records dir" ;;
      *) echo "RL-HASH-MALFORMED: '$(rl_safe "$2")' is not an acceptable $1 value in contributor mode (it must be sha256: followed by exactly 64 lower-case hex characters)" ;;
    esac
    return 2
  fi
  _co_hex=${2#sha256:}
  case "$1" in
    Kit-Plan) _co_sub=plans; _co_cap=1048576 ;;
    *) _co_sub=reviews; _co_cap="$RL_MAX_RECORD_BYTES" ;;
  esac
  _co_copy=$(kit_record_by_hash "$_cv_rec/$_co_sub" "$_co_hex" "$_co_cap" "$_rl_d" 2>"$_rl_d/lk.err") || _co_copy=""
  if [ -z "$_co_copy" ] || [ ! -f "$_co_copy" ]; then
    rl_contrib_lookup_err "$_rl_d/lk.err"
    echo "RL-RECORD-MISSING: no single file in the records dir's $_co_sub/ answers $1 sha256:$_co_hex — fix: put exactly one file with these bytes there, or carry the hash of the file you meant"
    return 2
  fi
  if [ "$1" = Kit-Plan ]; then
    [ "$(wc -c < "$_co_copy" | tr -d ' ')" -ge 200 ] \
      || { echo "RL-PLAN-STUB: the plan sha256:$_co_hex is under 200 bytes — a stub is not a plan"; return 2; }
    echo "review-lane: plan sha256:$_co_hex matched on a fresh copy (attested, local)"
    return 0
  fi
  _co_g=0; rl_grade_record "$_rl_head" "$2" "$_rl_d" "$_co_copy" "$_cv_dcopy" || _co_g=$?
  [ "$_co_g" = 0 ] || return 2
  echo "review-lane: review sha256:$_co_hex matched on a fresh copy and graded (attested, local)"
  return 0
}

# rl_lens_check_file <file> <label> — the thirteen lens names under a `## Lens review` heading, presence only. 0 | 2. One list (RL_LENSES), two callers.
# Writes <file>.lens and <file>.cells beside the file (a scratch dir the caller owns).
rl_lens_check_file() {
  _lc_rc=0
  tr -d '\r' < "$1" > "$1.lens"
  if ! LC_ALL=C grep -Eq -e "$RL_LENS_HEAD" "$1.lens"; then
    echo "RL-DESIGN-NO-LENS-TABLE: $2 is a design doc added by this change and has no '## Lens review' section — the M/Sensitive/Control-plane design answers the thirteen lenses in skills/design/SKILL.md (N/A with a reason is an answer)"; return 2
  fi
  LC_ALL=C awk -v re="$RL_LENS_HEAD" 'BEGIN{i=0;d=0} /^## /{ if (d==0 && $0 ~ re) { i=1; d=1 } else { i=0 }; next } i==1 && /^\|/ { n=split($0, f, "|"); for (k=2; k<n; k++) { c=f[k]; gsub(/^[ \t]+/, "", c); gsub(/[ \t]+$/, "", c); if (length(c) > 4 && substr(c,1,2) == "**" && substr(c,length(c)-1) == "**") c=substr(c,3,length(c)-4); print c } }' "$1.lens" > "$1.cells"
  # The heredoc's lone `\` first line is dropped by the shell (unquoted heredoc); semgrep's bash grammar needs it to parse this loop whole.
  while IFS= read -r _lc_n; do
    # LEGACY ALIAS (SWAS-288): lens 8 was named 'Cost and size' until 2026-10; a cell with the old name still satisfies it, so no
    # in-flight or adopter design doc goes red on the rename. A second copy of a name (the single-copy rule bends here): the alias
    # retires with its own follow-up card, SWAS-531, named in the CHANGELOG entry for SWAS-288.
    _lc_alias=''
    if [ "$_lc_n" = 'Cost and efficiency' ]; then _lc_alias='Cost and size'; fi
    _lc_hit=no
    if grep -qFx "$_lc_n" "$1.cells"; then _lc_hit=yes; fi
    if [ -n "$_lc_alias" ] && grep -qFx "$_lc_alias" "$1.cells"; then _lc_hit=yes; fi
    if [ "$_lc_hit" = no ]; then echo "RL-DESIGN-LENS-MISSING: $2 has a Lens review section but no row for '$_lc_n' — add the row; N/A with a reason is an answer"; _lc_rc=2; fi
  done <<EOF
\
$RL_LENSES
EOF
  return "$_lc_rc"
}

# rl_contrib_bound — the design the head's GO binds (from the child, PE3), re-resolved by hash with this gate's own copy. Sets _cv_dcopy (the copy) and _cl_lbl. 0 | 2.
# Run once, BEFORE the reviews are graded: rule 6 takes its promised-control list from this copy (PE6), and rule 9 reads its lens table.
rl_contrib_bound() {
  _cv_dcopy=""
  : > "$_rl_d/cb.err"
  _cl_b=0; _cl_out=$("$RL_BOUND_FN" "$_rl_d") || _cl_b=$?
  if [ "$_cl_b" != 0 ]; then
    echo "RL-DESIGN-UNBOUND: the design bound by this head's GO record could not be resolved (ceremony-binding refused, rc $_cl_b) — rule 9 fails closed"
    while IFS= read -r _cl_l; do
      printf '%s\n' "    | $(rl_safe "$_cl_l")"
    done < "$_rl_d/cb.err"
    return 2
  fi
  if [ "$(printf '%s\n' "$_cl_out" | grep -c .)" != 1 ] || ! kit_basis_parse "$_cl_out"; then
    echo "RL-DESIGN-UNBOUND: ceremony-binding printed a value that is not 'sha256:<64 hex> design/<name>.md' — rule 9 fails closed"; return 2
  fi
  _cl_lbl="design/$KB_NAME"
  _cl_copy=$(kit_record_named "$_cv_rec/design" "$KB_NAME" "$KB_HEX" 1048576 "$_rl_d" 2>"$_rl_d/lk.err") || _cl_copy=""
  if [ -z "$_cl_copy" ] || [ ! -f "$_cl_copy" ]; then
    rl_contrib_lookup_err "$_rl_d/lk.err"
    echo "RL-DESIGN-UNBOUND: the bound design $_cl_lbl (sha256:$KB_HEX) could not be re-resolved in the records dir — rule 9 fails closed"; return 2
  fi
  _cv_dcopy="$_cl_copy"
  return 0
}

# rl_contrib_lens — rule 9 in contributor mode: the lens check on the bound design's copy (_cv_dcopy, from rl_contrib_bound). 0 | 2.
rl_contrib_lens() {
  rl_lens_check_file "$_cv_dcopy" "$_cl_lbl" || return 2
  echo "review-lane: rule 9 (design lens table) — $_cl_lbl carries the thirteen lens names, matched on a fresh copy (attested, local)"
  return 0
}

# rl_contrib_verdict <class> <nobase> — the whole verdict for a CONTRIBUTOR head (RL_CONTRIB=1). 0 | 2.
rl_contrib_verdict() {
  if [ "$2" = 1 ]; then
    echo "RL-NO-BASE: no base history could be resolved from the target's remote, so the change-set could not be derived — fail closed (contributor mode takes no scope cut on a change-set it never saw)"
    return 2
  fi
  # SWAS-1270 (P6a, errata E1): Kit-Plan and Kit-Review are read at the sha loop-state's resolver names: the head itself, or the declared
  # first parent behind a forge "Update branch" merge. This function runs ONLY when RL_CONTRIB=1 (contributor mode under --target); the
  # adopted, union and no-target runs never reach it, so they read the head exactly as before. Everything else (the class, the containment
  # of cited commits, the records) is still graded at the head.
  _cv_decl=$("$RL_DECL_FN" "$_rl_head") || _cv_decl=""
  [ -n "$_cv_decl" ] || _cv_decl="$_rl_head"
  _cv_np=$(rl_trailer_count "$_cv_decl" Kit-Plan); _cv_nr=$(rl_trailer_count "$_cv_decl" Kit-Review)
  if [ "$1" = ordinary ] && [ "$_cv_np" -eq 0 ] && [ "$_cv_nr" -eq 0 ]; then
    # An ORDINARY head that carries neither record: every leg this mode cannot grade is printed `not run`, and the rc 0 grades NOTHING about them.
    echo "review-lane: grading head $_rl_head (class=ordinary, mode=$G_MODE)"
    echo "review-lane: rule 9 (design lens table) not run (contributor mode: no design GO is owed on an ordinary head)"
    echo "review-lane: record legs (Kit-Plan, Kit-Review, the XS/S ceiling, rule 10 seat roles) $RL_NOTRUN"
    echo "review-lane: the legs above did not run, so this rc 0 grades nothing about them"
    return 0
  fi
  echo "review-lane: grading head $_rl_head (class=$1, mode=$G_MODE) (attested, local)"
  # SWAS-1270 (P6a review): the RL-TRAILER message names the commit the trailers were read at (ceremony-binding's _kr_who way).
  _cv_who="the head commit"
  if [ "$_cv_decl" != "$_rl_head" ]; then
    echo "review-lane: declaration read from $_cv_decl (clean trunk sync merge)"
    _cv_who="the declaring commit $(printf '%.12s' "$_cv_decl") (clean trunk sync merge)"
  fi
  # --- rule 2: exactly one of each, as today (both are owed once either is carried, or the class is not ordinary).
  _cv_rc=0
  for _cv_k in Kit-Plan Kit-Review; do
    _cv_n=$(rl_trailer_count "$_cv_decl" "$_cv_k")
    if [ "$_cv_n" -ne 1 ]; then
      echo "RL-TRAILER: $_cv_who carries $_cv_n '$_cv_k' trailer(s) — exactly one is required. The $1 change-set owes a plan and a review record, each as sha256:<64 hex>."
      _cv_rc=2
    fi
  done
  [ "$_cv_rc" = 0 ] || return 2
  _cv_rec=$(kit_records_dir "$TGT" "$G_REMOTE" 2>"$_rl_d/rec.err") || _cv_rec=""
  if [ -z "$_cv_rec" ]; then
    while IFS= read -r _cv_l; do
      printf '%s\n' "RL-RECORDS-DIR: $(rl_safe "$_cv_l") — contributor mode reads plans, reviews and the bound design from the records dir; fail closed"
    done < "$_rl_d/rec.err"
    return 2
  fi
  # The bound design is resolved first (PE6): its promised controls are what every review must list. An ordinary head owes no design GO.
  _cv_dcopy=""; _cv_bound=0
  if [ "$1" != ordinary ]; then
    rl_contrib_bound && _cv_bound=1 || _cv_rc=2
  fi
  for _cv_k in Kit-Plan Kit-Review; do
    # Each element of a comma set is judged on its own, the splitter never touching IFS (see rl_run's note).
    _cv_vals=$(rl_trailer "$_cv_decl" "$_cv_k" | head -1 | tr ',' '\n')
    # The heredoc's lone `\` first line is dropped by the shell (unquoted heredoc); semgrep's bash grammar needs it to parse this loop whole.
    while IFS= read -r _cv_v; do
      _cv_v=$(printf '%s' "$_cv_v" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
      rl_contrib_one "$_cv_k" "$_cv_v" || _cv_rc=2
    done <<EOF
\
$_cv_vals
EOF
  done
  # --- rule 9: the bound design's lens table. An ordinary head owes no design GO.
  if [ "$1" = ordinary ]; then
    echo "review-lane: rule 9 (design lens table) not run (contributor mode: no design GO is owed on an ordinary head)"
  elif [ "$_cv_bound" = 1 ]; then
    rl_contrib_lens || _cv_rc=2
  fi
  [ "$_cv_rc" = 0 ] || return 2
  echo "review-lane: attestation — contributor mode: the approval is the team's own review; nothing here is a kit GO (attested, local)"
  echo "review-lane: rc=0 (structural pass, attested, local: the records are the person's own)"
  return 0
}

# rl_changed — the change-set listing this gate classifies, written to $2. Cumulative base..head, which
# is the same surface REQUIRED-CHECKS' other PR gates judge.
rl_changed() {   # $1 = head, $2 = out file
  if [ -n "${_rl_mb:-}" ]; then
    git -C "$RL_REPO" diff --name-only "$_rl_mb" "$1" > "$2" 2>/dev/null || return 1
  else
    git -C "$RL_REPO" show --name-only --pretty=format: "$1" > "$2" 2>/dev/null || return 1
  fi
  return 0
}

# rl_class — the change-class from THE SINGLE AUTHORITY, never re-derived here. Fails CLOSED: an empty
# or unrecognised answer is a DERIVE FAILURE (rc 1), never an implicit `ordinary`, which would be
# fail-OPEN on exactly the decision this gate exists to protect. The child's environment is SCRUBBED
# (`env -u`), the banked precedent from ceremony-binding and backlog-presence: KIT_ADAPTERS_DIR moves
# the control-plane path set and KIT_UNION_LIB selects the matcher, so an ambient variable would decide
# whether the scope cut applies.
rl_class() {   # $1 = listing file
  if [ -n "$TGT" ] && [ -n "$G_REMOTE" ]; then
    _rc_out="$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/promotion-readiness.sh" \
                --target "$TGT" --mode "$G_MODE" --remote "$G_REMOTE" --changed "$1" --class 2>/dev/null | tail -1)" || _rc_out=""
  elif [ -n "$TGT" ]; then
    # E5: no write remote was found (mode union), so the child gets NO --remote (it rejects an empty one).
    _rc_out="$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/promotion-readiness.sh" \
                --target "$TGT" --mode "$G_MODE" --changed "$1" --class 2>/dev/null | tail -1)" || _rc_out=""
  else
    _rc_out="$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/promotion-readiness.sh" \
                --changed "$1" --class 2>/dev/null | tail -1)" || _rc_out=""
  fi
  case "$_rc_out" in
    ordinary|sensitive|control-plane) printf '%s\n' "$_rc_out"; return 0 ;;
    *) return 1 ;;
  esac
}

# rl_docs_only — the OTHER existing authority, used for two different questions: the scope cut, and the
# closed-round rule's "docs-only tail". Its verdict is its OUTPUT (it always exits 0), so an unreadable
# listing reads `false`, which is the fail-safe direction here too: not-docs-only means MORE is required.
rl_docs_only() {   # $1 = listing file -> 0 = docs-only
  [ "$(sh "$DIR/conformance/ci-classify-changes.sh" "$1" 2>/dev/null | tail -1)" = "docs_only=true" ]
}

# rl_warn — a FORM finding: advisory, never sets a failure accumulator (RECORD-GRAMMAR-ESSENTIALS §2).
# `WARN: <RL-token>: <what> — fix: <one line>` on stderr (ci-gates.sh's shape); under Actions the same
# text is also a `::warning::` annotation so it shows on the PR where the approver looks.
rl_warn() {
  printf 'WARN: %s\n' "$1" >&2
  if [ "${GITHUB_ACTIONS:-}" = true ]; then printf '::warning::%s\n' "$(rl_annot_escape "$1")"; fi
  return 0
}
# rl_annot_escape — GitHub's workflow-command data encoding: % -> %25, CR -> %0D, LF -> %0A, so a path
# or value in the text cannot end the annotation early or forge a second command.
rl_annot_escape() {
  _ae_cr=$(printf '\r')
  printf '%s' "$1" | sed -e 's/%/%25/g' -e "s/$_ae_cr/%0D/g" \
    | awk '{ if (NR > 1) printf "%%0A"; printf "%s", $0 }'
}

# ── THE XS/S ORDINARY CEILING (RECORD-GRAMMAR-ESSENTIALS §3). Every arm that cannot PROVE "ordinary,
#    sized XS/S at the merge-base, row bound to this PR" returns 1 = owed, today's RL-TRAILER path.
# rl_row_size <base> <row-id> <tmpdir> -> prints the row's Size cell on the BASE board; rc 1 = unknown.
rl_row_size() {
  _rs_f="$3/base-board.md"
  git -C "$RL_REPO" show "$1:BACKLOG.md" > "$_rs_f" 2>/dev/null || return 1
  mkdir -p "$3/bk"
  git -C "$RL_REPO" show "$1:CLAUDE.md" > "$3/bk/CLAUDE.md" 2>/dev/null || : > "$3/bk/CLAUDE.md"
  # shellcheck source=/dev/null
  . "$DIR/conformance/backlog-lib.sh"
  # The seam's own wrapper (never raw resolve_backend). A non-zero rc (unset root) or any non-md token
  # (a tracker backend, an unrecognized value) -> size unknown -> owed.
  # shellcheck disable=SC2034  # read by the sourced seam_backend (backlog-lib.sh)
  SEAM_ROOT="$3/bk"
  _rs_be=$(seam_backend 2>/dev/null) || return 1
  case "$_rs_be" in
    ''|md) ;;
    *) return 1 ;;
  esac
  _rs_hits=0; _rs_size=""
  for _rs_sec in "Ready" "In Progress" "In Review" "Blocked" "Released" "Done" "Backlog (unrefined)"; do
    _rs_rows=$(section_rows "$_rs_f" "$_rs_sec")
    [ -n "$_rs_rows" ] || continue
    _rs_hdr=$(printf '%s\n' "$_rs_rows" | head -1); _rs_ix=$(col_index "$_rs_hdr" Size); _rs_n=0
    # The heredoc's lone `\` first line is dropped by the shell (unquoted heredoc); semgrep's bash grammar needs it to parse this loop whole.
    while IFS= read -r _rs_row; do
      _rs_n=$((_rs_n + 1)); [ "$_rs_n" -eq 1 ] && continue
      is_sep_row "$_rs_row" && continue
      [ "$(backtick_id "$(gfm_cell "$_rs_row" 1)")" = "$2" ] || continue
      # A row already Done/Released at the merge-base cannot be the slice being built -> owed.
      case "$_rs_sec" in
        Done|Released) return 1 ;;
      esac
      _rs_hits=$((_rs_hits + 1))
      [ -z "$_rs_ix" ] || _rs_size=$(gfm_cell "$_rs_row" "$_rs_ix")
    done <<EOF
\
$_rs_rows
EOF
  done
  [ "$_rs_hits" -eq 1 ] && [ -n "$_rs_size" ] || return 1
  printf '%s' "$_rs_size"
}

# rl_row_touched <base> <head> <row-id> — the id, backticked, sits on an added/changed BACKLOG.md line.
rl_row_touched() {
  # shellcheck source=/dev/null
  . "$DIR/conformance/backlog-lib.sh"
  _rt_added=$(git -C "$RL_REPO" diff "$1" "$2" -- BACKLOG.md 2>/dev/null | grep '^+' | grep -v '^+++' || true)
  [ -n "$_rt_added" ] || return 1
  # Only a TABLE ROW whose Item cell LEADS with exactly this id counts: an Order line, a prose line or
  # another row's cell that merely mentions the id must not bind it.
  # The heredoc's lone `\` first line is dropped by the shell (unquoted heredoc); semgrep's bash grammar needs it to parse this loop whole.
  while IFS= read -r _rt_l; do
    _rt_l=${_rt_l#+}
    case "$_rt_l" in
      '|'*) ;;
      *) continue ;;
    esac
    [ "$(backtick_id "$(gfm_cell "$_rt_l" 1)")" = "$3" ] && return 0
  done <<EOF
\
$_rt_added
EOF
  return 1
}

# rl_ceiling_exempt <head> <class> <tmpdir> — rc 0 (and a NOTE) iff ordinary AND the head's Kit-Row is
# sized XS/S at the merge-base AND this PR's board diff touches it AND the head volunteers no records.
rl_ceiling_exempt() {
  [ "$2" = ordinary ] && [ -n "${_rl_mb:-}" ] || return 1
  [ "$(rl_trailer_count "$1" Kit-Plan)" -eq 0 ] && [ "$(rl_trailer_count "$1" Kit-Review)" -eq 0 ] || return 1
  [ "$(rl_trailer_count "$1" Kit-Row)" -eq 1 ] || return 1
  _ce_row=$(rl_trailer "$1" Kit-Row | head -1)
  case "$_ce_row" in
    ''|[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789]*|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-]*) return 1 ;;
  esac
  _ce_size=$(rl_row_size "$_rl_mb" "$_ce_row" "$3") || return 1
  case "$_ce_size" in
    XS|S) ;;
    *) return 1 ;;
  esac
  rl_row_touched "$_rl_mb" "$1" "$_ce_row" || return 1
  echo "review-lane: NOTE — XS/S ordinary ($_ce_row, size $_ce_size): no plan/record owed; the design note + task brief ride the PR body, the verdict rides the PR (body/comment) and the owner's forge Approve"
  return 0
}

# ── TRAILERS. loop-state's parser idiom, REUSED rather than re-derived: `%(trailers:key=…,valueonly)`
#    parses the trailer BLOCK, where `grep '^Kit-'` matches any line anywhere in the message — the
#    severed-block defect loop-state's own fixture pins. The two gates must not disagree on parsing, so
#    Kit-Plan / Kit-Review are also declared in loop-state's advisory map.
rl_trailer() {   # $1 = sha, $2 = key
  git -C "$RL_REPO" log -1 --format="%(trailers:key=$2,valueonly)" "$1" 2>/dev/null
}
rl_trailer_count() {   # `grep -c .`, never `wc -l` — the --format output appends a newline
  rl_trailer "$1" "$2" | grep -c . || true
}

# rl_path_ok — head-side confinement for ONE artifact path (design section 7). Charset, literal prefix,
# `.md` suffix, no `..` segment. Refused at the boundary, before the value reaches git or a log.
rl_path_ok() {   # $1 = path, $2 = required prefix
  case "$1" in
    ''|*[!A-Za-z0-9_./-]*) return 1 ;;
  esac
  case "$1" in
    "$2"*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *.md) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *..*) return 1 ;;
  esac
  return 0
}

# rl_blob_ok — the artifact is a TRACKED REGULAR FILE at the graded head. mode 100644 only: 120000 is a
# symlink (which would resolve outside the tree) and 160000 is a gitlink (a submodule pointer nobody
# grades). Reading by OBJECT is what makes "never check out the head" true rather than nearly-true.
rl_blob_ok() {   # $1 = head, $2 = path
  _bo=$(git -C "$RL_REPO" ls-tree "$1" -- "$2" 2>/dev/null | awk '{print $1}')
  [ "$_bo" = "100644" ]
}
rl_blob() { git -C "$RL_REPO" cat-file -p "$1:$2" 2>/dev/null; }

# ── RECORD STRUCTURE. Sections are `## <Name>` … next `## `; table rows are `|`-leading lines minus the
#    separator row and minus the FIRST row (the column header). Deliberately structural rather than a
#    grep: a grep for "APPROVE" is satisfied by the word appearing in prose.
rl_section() {   # $1 = file, $2 = section name
  awk -v s="## $2" 'BEGIN{i=0} /^## /{ i = ($0 == s) ? 1 : 0; next } i==1 {print}' "$1"
}
rl_rows() {   # stdin: a section; stdout: its data rows
  grep '^|' | grep -vE '^\|[[:space:]]*:?-' | awk 'NR>1'
}
rl_cell() { printf '%s' "$1" | awk -F'|' -v n="$2" '{print $(n+1)}' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

# rl_added_designs — the design docs this change-set ADDS (never amends: the 142 existing docs are in the
# base), one path per line to $2. --no-renames: a rename is an add plus a delete, so it owes the table.
rl_added_designs() {   # $1 = head, $2 = out file
  if [ -n "${_rl_mb:-}" ]; then
    git -C "$RL_REPO" diff --name-only --no-renames --diff-filter=A "$_rl_mb" "$1" > "$2.all" 2>/dev/null || return 1
  else
    git -C "$RL_REPO" show --name-only --no-renames --diff-filter=A --pretty=format: "$1" > "$2.all" 2>/dev/null || return 1
  fi
  : > "$2"
  while IFS= read -r _ad_p; do
    # shellcheck disable=SC2254  # the glob IS the pattern; RL_DESIGN_GLOB is a constant, never head-controlled
    case "$_ad_p" in
      $RL_DESIGN_GLOB) printf '%s\n' "$_ad_p" >> "$2" ;;
      # git QUOTES a name with a non-ASCII byte, control char, quote or backslash (core.quotePath); the
      # quoted line never matches the glob, so it is passed on for rl_lens_leg to refuse by charset.
      '"docs/architecture/'*'-design.md"') printf '%s\n' "$_ad_p" >> "$2" ;;
    esac
  done < "$2.all"
  return 0
}

# rl_lens_leg — rule 9. Each added design doc needs a `## Lens review` heading (a section prefix such as
# `9.`, `9a.` or `§9` is fine) and a table cell equal to each of the thirteen names. PRESENCE only: content is
# never read (the skill's veto on prose scanners). One pattern, read by the heading grep AND the awk cell pass.
RL_LENS_SECT=$(printf '\302\247')   # U+00A7 SECTION SIGN as its two UTF-8 bytes; the source stays ASCII
RL_LENS_HEAD="^## ((${RL_LENS_SECT})?[0-9]+[a-zA-Z]*[.]? )?Lens review"
rl_lens_leg() {   # $1 = head, $2 = scratch dir -> 0 | 2
  _ll_rc=0
  rl_added_designs "$1" "$2/added.txt" || { echo "RL-NO-CHANGESET: the added design docs could not be listed — fail closed"; return 2; }
  while IFS= read -r _ll_p; do
    [ -n "$_ll_p" ] || continue
    if ! rl_path_ok "$_ll_p" docs/architecture/ || ! rl_blob_ok "$1" "$_ll_p"; then
      # printf, never echo: dash and macOS sh turn a quoted name's literal \n back into a real newline (log forgery)
      printf '%s\n' "RL-DESIGN-PATH: '$(rl_safe "$_ll_p")' is an added design doc that is not a tracked regular file with a plain name — fail closed"; _ll_rc=2; continue
    fi
    rl_blob "$1" "$_ll_p" > "$2/design.md"
    rl_lens_check_file "$2/design.md" "$_ll_p" || _ll_rc=2
  done < "$2/added.txt"
  return "$_ll_rc"
}

# rl_containment — a cited commit must be an ANCESTOR of the graded head AND NOT an ancestor of the
# merge-base with the base. ceremony-binding's two legs, and for its measured reason: leg 1 alone is
# satisfied by any commit already on the mainline, so a record could cite integrated history and pass.
# `--is-ancestor` reports its verdict in the EXIT STATUS, so every call captures the rc rather than
# letting `set -e` kill the run mid-adjudication.
rl_containment() {   # $1 = commit, $2 = head -> 0 contained, 1 outside, 2 unevaluable
  _ct=0; git -C "$RL_REPO" merge-base --is-ancestor "$1" "$2" >/dev/null 2>&1 || _ct=$?
  [ "$_ct" = 0 ] || { [ "$_ct" = 1 ] && return 1; return 2; }
  if [ -n "${_rl_mb:-}" ]; then
    _ct2=0; git -C "$RL_REPO" merge-base --is-ancestor "$1" "$_rl_mb" >/dev/null 2>&1 || _ct2=$?
    [ "$_ct2" = 0 ] && return 1
    [ "$_ct2" = 1 ] || return 2
  fi
  return 0
}

# ── RULE 10 — THE SEAT ROLES (SWAS-300; docs/architecture/2026-10-18-typed-seats-day-one-design.md §5).
# The record names each seat by a ROLE (builder, reviewer, security, conductor), and the roles are
# the vocabulary the kit's neutral definitions declare: one `Seat role: <name>` line per
# `agents/*.agent.md`, read AS GIT OBJECTS at the MERGE-BASE, so a PR cannot widen the set it is graded
# against (the same posture as the grader itself, above). No `.claude/` file, no subagent type string
# and no model name is read: the vocabulary is harness-neutral, and the model or tier after the role
# word is free text that is never graded or required.
#
# ⚠️ THE CEILING, SAID HERE SO NOBODY QUOTES A GREEN AS MORE (the same words as rule 4's): every token
# is BUILDER-TYPED TEXT. A green from this rule means the record NAMES declared seats; it does not
# show that any seat ran, that two seats were two dispatches, or that a seat followed its skill. A
# conductor that reviewed inline can type `reviewer` and pass. The dispatch is conduct, not enforced.
RL_SEAT_LINE_RE='^Seat role: ([a-z][a-z-]*)$'

# rl_seat_vocab <scratch> — write the base's role set to <scratch>/vocab. Fails CLOSED (RL-SEAT-VOCAB, rc 2)
# on: no merge-base, no definition, a definition with zero or two `Seat role:` lines or a line off the
# strict grammar, or two definitions declaring the same role. A gate whose vocabulary is broken grades nothing.
rl_seat_vocab() {
  : > "$1/vocab"
  if [ "$RL_CONTRIB" = 1 ]; then
    # SWAS-1297 (O5): in contributor mode the vocabulary is THIS KIT's own agents/*.agent.md (KIT_ROOT, $DIR), regular files only, never the
    # target's tree: a team's tree has no agents/. No merge-base is needed for it.
    : > "$1/defs"
    for _sv_k in "$DIR"/agents/*.agent.md; do
      if [ -f "$_sv_k" ] && [ ! -L "$_sv_k" ]; then printf '%s\n' "$_sv_k" >> "$1/defs"; fi
    done
  elif [ -z "${_rl_mb:-}" ]; then
    echo "RL-SEAT-VOCAB: no merge-base, so there is no trusted seat vocabulary (the agents/*.agent.md definitions are read from the base, never the head) — fail closed"; return 2
  else
    git -C "$RL_REPO" ls-tree --name-only "$_rl_mb" agents/ > "$1/defs" 2>/dev/null || : > "$1/defs"
  fi
  _sv=0
  while IFS= read -r _sv_p; do
    case "$_sv_p" in
      agents/*.agent.md) ;;
      "$DIR"/agents/*.agent.md) ;;
      *) continue ;;
    esac
    if [ "$RL_CONTRIB" = 1 ]; then
      cat -- "$_sv_p" > "$1/def.md" 2>/dev/null || : > "$1/def.md"
    else
      rl_blob "$_rl_mb" "$_sv_p" > "$1/def.md" || : > "$1/def.md"
    fi
    _sv_loose=$(grep -c '^Seat role:' "$1/def.md" || true)
    _sv_strict=$(grep -Ec "$RL_SEAT_LINE_RE" "$1/def.md" || true)
    if [ "$_sv_loose" != 1 ] || [ "$_sv_strict" != 1 ]; then
      echo "RL-SEAT-VOCAB: the base definition '$(rl_safe "$_sv_p")' must carry exactly one line 'Seat role: <name>' ([a-z][a-z-]*, one space, nothing trailing) — found $_sv_loose, $_sv_strict well-formed"; _sv=2; continue
    fi
    grep -E "$RL_SEAT_LINE_RE" "$1/def.md" | sed 's/^Seat role: //' >> "$1/vocab"
  done < "$1/defs"
  if ! grep -q . "$1/vocab"; then
    echo "RL-SEAT-VOCAB: the base tree declares no seat role (no agents/*.agent.md with a 'Seat role:' line) — fail closed"; return 2
  fi
  if [ -n "$(sort "$1/vocab" | uniq -d)" ]; then
    echo "RL-SEAT-VOCAB: two base definitions declare the same role '$(rl_safe "$(sort "$1/vocab" | uniq -d | head -1)")' — a duplicate would let one seat stand in for another"; _sv=2
  fi
  return "$_sv"
}

# rl_seat_word — stdin: a record cell or line; prints its first whitespace-delimited word, normalised:
# surrounding backticks and bold stripped, one trailing ':' or ',' stripped, lowercased.
rl_seat_word() {
  awk '{ print $1; exit }' | sed -e 's/^[`*]*//' -e 's/[`*]*[:,]\{0,1\}[`*]*$//' | LC_ALL=C tr 'A-Z' 'a-z'
}

# rl_seat_member <word> <vocab-file> — 0 iff the word is a well-formed role AND a member.
rl_seat_member() {
  case "$1" in
    ''|[!a-z]*|*[!a-z-]*) return 1 ;;
  esac
  grep -qxF "$1" "$2"
}

# rl_seat_leg <record file> <scratch> <record path> — rule 10 proper. Prints one refusal per defect; 0 | 2.
rl_seat_leg() {
  _sl=0
  rl_seat_vocab "$2" || return 2
  _sl_set=$(tr '\n' ' ' < "$2/vocab" | sed 's/ $//')
  # 1. the Builder line opens with a declared role (`conductor` is legal: building inline stays visible).
  _sl_w=$(grep -m1 '^Builder:' "$1" | sed 's/^Builder:[[:space:]]*//' | rl_seat_word || true)
  if ! rl_seat_member "$_sl_w" "$2/vocab"; then
    echo "RL-SEAT-UNKNOWN: the Builder line of $3 opens with '$(rl_safe "$_sl_w")', which is not a declared seat role (declared: $_sl_set) — fix: open the line with a role, e.g. 'Builder: builder (two seats)'"; _sl=2
  fi
  # 2. every Rounds seat is a declared role, and the role is `reviewer`.
  while IFS= read -r _sl_row; do
    [ -n "$_sl_row" ] || continue
    _sl_w=$(rl_cell "$_sl_row" 2 | rl_seat_word || true)
    if ! rl_seat_member "$_sl_w" "$2/vocab"; then
      echo "RL-SEAT-UNKNOWN: a Rounds row of $3 names the seat '$(rl_safe "$_sl_w")', which is not a declared seat role (declared: $_sl_set) — fix: open the cell with 'reviewer'"; _sl=2
    elif [ "$_sl_w" != reviewer ]; then
      echo "RL-SEAT-NOT-REVIEWER: a Rounds row of $3 names the seat '$(rl_safe "$_sl_w")'; every review round is the 'reviewer' role — fix: open the cell with 'reviewer'"; _sl=2
    fi
  done < "$2/rounds"
  # 3 and 4. the security section: a `ran` line names a declared seat (`security` on Sensitive or
  # Control-plane work), and a `waived` section is refused on those classes.
  _sl_sec=$(rl_section "$1" 'Security review' 2>/dev/null || true)
  _sl_hard=0
  case "${_rl_class:-control-plane}" in
    ordinary) ;;
    *) _sl_hard=1 ;;
  esac
  if printf '%s' "$_sl_sec" | grep -qE "$RL_SEC_RAN_RE"; then
    _sl_w=$(printf '%s\n' "$_sl_sec" | grep -E "$RL_SEC_RAN_RE" | head -1 \
            | awk '{ for (i = 1; i < NF; i++) if ($i == "seat") { print $(i + 1); exit } }' | rl_seat_word || true)
    if [ -z "$_sl_w" ]; then
      echo "RL-SEAT-SECURITY-MISSING: the security line of $3 names no seat — fix: write 'ran — seat security, verdict: …' (declared roles: $_sl_set)"; _sl=2
    elif ! rl_seat_member "$_sl_w" "$2/vocab"; then
      echo "RL-SEAT-UNKNOWN: the security line of $3 names the seat '$(rl_safe "$_sl_w")', which is not a declared seat role (declared: $_sl_set) — fix: write 'seat security'"; _sl=2
    elif [ "$_sl_hard" = 1 ] && [ "$_sl_w" != security ]; then
      echo "RL-SEAT-SECURITY-NOT-DISTINCT: the security line of $3 names the seat '$(rl_safe "$_sl_w")'; on a ${_rl_class:-control-plane} change the security review is the separate 'security' seat — fix: write 'seat security'"; _sl=2
    fi
  elif [ "$_sl_hard" = 1 ] && printf '%s' "$_sl_sec" | grep -qE "$RL_SEC_WAIVED_RE"; then
    echo "RL-SEAT-SECURITY-WAIVED-CP: $3 waives the security review on a ${_rl_class:-control-plane} change; the four waiver criteria are literal tokens, and a change with this surface cannot honestly claim them — run the 'security' seat"; _sl=2
  fi
  return "$_sl"
}

# ── THE RECORD GRADER (design 4.2 rules 2-7). Prints one refusal line per defect, each carrying a
#    NAMED TOKEN so a consumer can key on the reason rather than on prose. Returns 0 or 2.
rl_grade_record() {   # $1 = head, $2 = record path (or, in contributor mode, the sha256: value), $3 = scratch dir, [$4 = a COPY of the record to read instead of the head blob], [$5 = a COPY of the bound design (PE6)]
  _gr=0; _gp="$2"; _gf="$3/record.md"
  if [ -n "${4:-}" ]; then
    # SWAS-1297: the bytes come from the lib's hashed COPY (kit_record_by_hash), never from the original and never from the head's tree.
    cat -- "$4" > "$_gf" 2>/dev/null || true
  else
    rl_blob "$1" "$_gp" > "$_gf" 2>/dev/null || true
  fi
  if [ ! -s "$_gf" ]; then
    echo "RL-RECORD-EMPTY: $_gp is empty at the graded head — a stub is not a record"; return 2
  fi
  if [ "$(wc -c < "$_gf" | tr -d ' ')" -gt "$RL_MAX_RECORD_BYTES" ]; then
    echo "RL-RECORD-OVERSIZE: $_gp exceeds $RL_MAX_RECORD_BYTES bytes at the graded head"; _gr=2
  fi
  if grep -qF "$RL_TEMPLATE_MARKER" "$_gf"; then
    echo "RL-RECORD-IS-TEMPLATE: $_gp still carries the template's '$RL_TEMPLATE_MARKER' marker sentence — the template itself is not a record"; _gr=2
  fi
  # `___` residue in the IDENTITY LINES: the template's own placeholder. A record whose Builder or
  # Reviewer is still `___` is unfilled, and a string-inequality test would happily pass two of them.
  # ANCHORED ON THE TWO LINES, not `head -8` (reviewer m5): the window was both too narrow and too
  # wide — a template with prose above the fields put them past line 8 (missed), while a legitimate
  # `___` in an unrelated header cell inside the window redded a filled-in record (false positive).
  if grep -qE '^(Builder|Reviewer):.*___' "$_gf"; then
    echo "RL-RECORD-PLACEHOLDER: $_gp still carries the template's '___' placeholder on its Builder or Reviewer line — the record is unfilled"; _gr=2
  fi

  # --- rule 4: Builder != Reviewer (normalised: trimmed, case-folded, whitespace-collapsed).
  _gb=$(grep -m1 '^Builder:' "$_gf" 2>/dev/null | sed 's/^Builder:[[:space:]]*//; s/[[:space:]]*Reviewer:.*$//' \
        | tr 'A-Z' 'a-z' | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')
  _gv=$(grep -m1 'Reviewer:' "$_gf" 2>/dev/null | sed 's/^.*Reviewer:[[:space:]]*//' \
        | tr 'A-Z' 'a-z' | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')
  if [ -z "$_gb" ] || [ -z "$_gv" ]; then
    echo "RL-IDENTITY-MISSING: $_gp must name both a Builder and a Reviewer"; _gr=2
  elif [ "$_gb" = "$_gv" ]; then
    # THE CEILING, SAID HERE SO NOBODY QUOTES THIS LEG AS MORE: both strings are BUILDER-TYPED. This
    # refuses the record that does not even CLAIM a second identity; what makes the review
    # non-self-attested is the forge's own review requirement (rule 8's declared dependency), not this
    # comparison.
    echo "RL-SAME-IDENTITY: $_gp names the same Builder and Reviewer ('$(rl_safe "$_gb")')"; _gr=2
  fi

  # --- rule 3: rounds — containment, then the CLOSED-ROUND rule.
  _grounds="$3/rounds"; rl_section "$_gf" 'Rounds' | rl_rows > "$_grounds" || true
  if ! grep -q '[^[:space:]]' "$_grounds" 2>/dev/null; then
    echo "RL-NO-ROUNDS: $_gp has no review round — an empty Rounds table records nothing"; return 2
  fi
  _glast=""; _gopen=0
  while IFS= read -r _grow; do
    [ -n "$_grow" ] || continue
    _gc=$(rl_cell "$_grow" 1); _gvd=$(rl_cell "$_grow" 3)
    case "$_gc" in
      *[!0123456789abcdefABCDEF]*|'') echo "RL-ROUND-SHA: round row cites '$(rl_safe "$_gc")', which is not a commit object name"; _gr=2; continue ;;
    esac
    if ! git -C "$RL_REPO" rev-parse -q --verify "$_gc^{commit}" >/dev/null 2>&1; then
      echo "RL-ROUND-UNKNOWN: $_gp cites commit $_gc, which is not in this repository — a force-push after the record leaves it citing commits no longer in the PR; re-review and re-attest"; _gr=2; continue
    fi
    _gcc=0; rl_containment "$_gc" "$1" || _gcc=$?
    if [ "$_gcc" = 1 ]; then
      echo "RL-ROUND-OUTSIDE: $_gp cites commit $_gc, which is not part of THIS change (not an ancestor of the head, or already integrated into the base)"; _gr=2; continue
    elif [ "$_gcc" = 2 ]; then
      echo "RL-ROUND-UNEVALUABLE: containment for $_gc could not be evaluated — fail closed"; _gr=2; continue
    fi
    case "$_gvd" in
      APPROVE)     _glast="$_gc"; _gopen=0 ;;
      NEEDS-FIXES) _gopen=1 ;;
      *) echo "RL-ROUND-VERDICT: round row for $_gc carries verdict '$(rl_safe "$_gvd")' — only APPROVE or NEEDS-FIXES"; _gr=2 ;;
    esac
  done < "$_grounds"
  if [ "$_gopen" = 1 ] || [ -z "$_glast" ]; then
    echo "RL-OPEN-ROUND: $_gp has no closing APPROVE round (a NEEDS-FIXES with no later APPROVE is an open review)"; _gr=2
  else
    # THE CLOSED-ROUND RULE (vet H3). The commit that APPENDS the APPROVE row cannot cite its own sha,
    # so a literal "the last round cites the head" is unsatisfiable. Instead: everything after the
    # closing APPROVE must be BOOKKEEPING — docs-only by the classifier's own verdict AND confined to
    # the record/plan/board paths. One code commit after the approval re-opens the round.
    _gtail="$3/tail"
    git -C "$RL_REPO" diff --name-only "$_glast" "$1" > "$_gtail" 2>/dev/null || : > "$_gtail"
    if grep -q '[^[:space:]]' "$_gtail"; then
      if ! rl_docs_only "$_gtail"; then
        rl_warn "RL-OPEN-ROUND: commits after the closing APPROVE ($_glast) are not docs-only — fix: re-review and re-approve at the new head if the change is substantive"
      else
        while IFS= read -r _gt; do
          [ -n "$_gt" ] || continue
          _gok=1
          for _gpfx in $RL_POST_APPROVE_PATHS; do
            case "$_gt" in
              "$_gpfx"*) _gok=0; break ;;
            esac
          done
          [ "$_gok" = 0 ] || rl_warn "RL-OPEN-ROUND: '$(rl_safe "$_gt")' changed after the closing APPROVE and is outside the bookkeeping set ($RL_POST_APPROVE_PATHS) — fix: re-review at the new head, or keep post-approval edits to the record, plan and board"
        done < "$_gtail"
      fi
    fi
  fi

  # --- rule 5: every finding is DISPOSED, in the grammar. An undisposed finding is how a real defect
  # becomes a note nobody actioned. An EMPTY table is legal — "no findings" is a recordable result.
  rl_section "$_gf" 'Findings' | rl_rows | while IFS= read -r _grow; do
    [ -n "$_grow" ] || continue
    _gd=$(rl_cell "$_grow" 4); _gi=$(rl_cell "$_grow" 1)
    case "$_gd" in
      # `fixed <sha>` IS CHECKED AGAINST THE PR, not merely against the hex charset (security S-L3).
      # An unchecked sha is a citation to nothing: `fixed deadbeef` disposed of a HIGH finding with a
      # string. The sha must be a real commit AND contained in this change — the same two-leg test the
      # Rounds table gets, because a fix that lives outside the PR is a fix this PR does not carry.
      'fixed '[0-9a-f]*)
        _gfx=$(printf '%s' "$_gd" | awk '{print $2}')
        if ! git -C "$RL_REPO" rev-parse -q --verify "$_gfx^{commit}" >/dev/null 2>&1; then
          echo "RL-FIX-OUTSIDE: finding '$(rl_safe "$_gi")' is disposed 'fixed $(rl_safe "$_gfx")', which is not a commit in this repository"
        else
          _gfc=0; rl_containment "$_gfx" "$1" || _gfc=$?
          [ "$_gfc" = 0 ] || echo "RL-FIX-OUTSIDE: finding '$(rl_safe "$_gi")' cites fix commit $_gfx, which is not part of THIS change (not an ancestor of the head, or already in the base)"
        fi ;;
      'accepted '*) [ "${#_gd}" -ge 20 ] || echo "RL-FINDING-DISPOSITION: finding '$(rl_safe "$_gi")' is accepted with no reason of substance" ;;
      'waived '*WAIVER-*) ;;
      *) echo "RL-FINDING-DISPOSITION: finding '$(rl_safe "$_gi")' carries no disposition in the grammar (fixed <sha> | accepted - <reason> | waived - WAIVER-<id>)" ;;
    esac
  done > "$3/find" 2>/dev/null || true
  if grep -q '[^[:space:]]' "$3/find" 2>/dev/null; then cat "$3/find"; _gr=2; fi
  # A waived finding must cite a WAIVER id that EXISTS in the register at the graded head. A citation to
  # nothing is the same hole as no disposition, wearing a process word.
  rl_section "$_gf" 'Findings' | rl_rows | while IFS= read -r _grow; do
    [ -n "$_grow" ] || continue
    _gd=$(rl_cell "$_grow" 4)
    case "$_gd" in
      *WAIVER-*) _gw=$(printf '%s' "$_gd" | sed 's/.*\(WAIVER-[A-Za-z0-9_.-]*\).*/\1/')
        rl_blob "$1" WAIVER-REGISTER.md 2>/dev/null | grep -qF "$_gw" \
          || echo "RL-WAIVER-MISSING: $_gw is cited but not present in WAIVER-REGISTER.md at the graded head" ;;
    esac
  done > "$3/waiv" 2>/dev/null || true
  if grep -q '[^[:space:]]' "$3/waiv" 2>/dev/null; then cat "$3/waiv"; _gr=2; fi

  # --- rule 6: every design-promised control RESOLVES. `path::test-name` must exist at the head AND
  # carry the token on an EXECUTABLE LINE — not a comment (the CI-lane slice's rule, vet M5). A control
  # discharged by a comment or a fixture string is discharged by nothing. Remaining ceiling, disclosed:
  # a DEAD function still resolves.
  _gsec="$3/ctl"; rl_section "$_gf" 'Design-promised controls' > "$_gsec" 2>/dev/null || : > "$_gsec"
  if [ ! -s "$_gsec" ]; then
    echo "RL-NO-CONTROLS-SECTION: $_gp has no 'Design-promised controls' section"; _gr=2
  fi
  rl_rows < "$_gsec" | while IFS= read -r _grow; do
    [ -n "$_grow" ] || continue
    _gk=$(rl_cell "$_grow" 1); _gdd=$(rl_cell "$_grow" 2)
    case "$_gdd" in
      *'not built, because'*)
        _gwhy=$(printf '%s' "$_gdd" | sed 's/.*not built, because//' | tr -d '[:space:]')
        [ "${#_gwhy}" -ge 20 ] || echo "RL-CONTROL-UNRESOLVED: control '$(rl_safe "$_gk")' says 'not built, because' with no reason of substance" ;;
      *::*)
        _gpath=$(printf '%s' "$_gdd" | sed 's/.*[^A-Za-z0-9_./-]\([A-Za-z0-9_./-]*\)::.*/\1/; s/^`//')
        _gtest=$(printf '%s' "$_gdd" | sed 's/.*:://; s/[`].*$//' | sed 's/[[:space:]]*$//')
        if [ -z "$_gpath" ] || [ -z "$_gtest" ]; then
          echo "RL-CONTROL-UNRESOLVED: control '$(rl_safe "$_gk")' cites an unparseable path::test-name"
        elif ! git -C "$RL_REPO" cat-file -e "$1:$_gpath" 2>/dev/null; then
          echo "RL-CONTROL-UNRESOLVED: control '$(rl_safe "$_gk")' cites '$(rl_safe "$_gpath")', which does not exist at the graded head"
        elif ! rl_blob "$1" "$_gpath" | grep -vE '^[[:space:]]*#' | grep -qF "$_gtest"; then
          echo "RL-CONTROL-UNRESOLVED: control '$(rl_safe "$_gk")' cites test '$(rl_safe "$_gtest")', which appears on no executable line of '$(rl_safe "$_gpath")'"
        fi ;;
      *) echo "RL-CONTROL-UNRESOLVED: control '$(rl_safe "$_gk")' is discharged by neither a path::test-name nor 'not built, because <reason>'" ;;
    esac
  done > "$3/ctlout" 2>/dev/null || true
  if grep -q '[^[:space:]]' "$3/ctlout" 2>/dev/null; then cat "$3/ctlout"; _gr=2; fi
  # PE6 (SWAS-1297, contributor mode): the promised list comes from the BOUND DESIGN's copy ($5), not from the review's own table, so a review that
  # omits a control the design promised is refused. Each control the review lists is resolved by the loop above; this leg adds presence.
  if [ -n "${5:-}" ]; then
    rl_section "$5" 'Design-promised controls' | rl_rows > "$3/dctl" 2>/dev/null || : > "$3/dctl"
    rl_rows < "$_gsec" | while IFS= read -r _grow; do
      [ -n "$_grow" ] || continue
      rl_cell "$_grow" 1
    done > "$3/rctl" 2>/dev/null || : > "$3/rctl"
    while IFS= read -r _grow; do
      [ -n "$_grow" ] || continue
      _gk=$(rl_cell "$_grow" 1)
      [ -n "$_gk" ] || continue
      grep -qFx -- "$_gk" "$3/rctl" || echo "RL-CONTROL-OMITTED: the bound design promised the control '$(rl_safe "$_gk")' and $_gp does not list it — fix: add the row to the review's Design-promised controls, discharged by path::test-name"
    done < "$3/dctl" > "$3/domit"
    if grep -q '[^[:space:]]' "$3/domit" 2>/dev/null; then cat "$3/domit"; _gr=2; fi
  fi

  # --- rule 7: the security review section (D-240904-1 made literal).
  _gsr=$(rl_section "$_gf" 'Security review' 2>/dev/null || true)
  if [ -z "$(printf '%s' "$_gsr" | tr -d '[:space:]')" ]; then
    echo "RL-SECURITY-ABSENT: $_gp has no 'Security review' section — D-240904-1 makes the diff security review the default, and its record is a stage artifact"; _gr=2
  elif printf '%s' "$_gsr" | grep -qE "$RL_SEC_RAN_RE"; then
    printf '%s' "$_gsr" | grep -qE 'verdict[[:space:]]*[:=]?[[:space:]]*[A-Za-z]' \
      || { echo "RL-SECURITY-NO-VERDICT: the security review says 'ran' but names no verdict"; _gr=2; }
  elif printf '%s' "$_gsr" | grep -qE "$RL_SEC_WAIVED_RE"; then
    for _gcr in $RL_WAIVER_CRITERIA; do
      printf '%s' "$_gsr" | grep -qF "$_gcr" \
        || { echo "RL-SECURITY-WAIVER-INCOMPLETE: the security waiver omits the criterion '$_gcr' — all four D-240904-1 tokens are required, verbatim"; _gr=2; }
    done
  else
    echo "RL-SECURITY-STATE: the security review section states neither 'ran' nor 'waived'"; _gr=2
  fi

  # --- rule 10: the record names declared seat roles (SWAS-300). Shape, not occurrence — see rl_seat_leg.
  rl_seat_leg "$_gf" "$3" "$_gp" || _gr=2
  return "$_gr"
}

# (`rl_security_state` lived here until `D-240904-2`. It existed only to put the record's `ran|waived`
# word into the typed attestation line so an approver would sign it explicitly. With the typed line
# struck it had no second consumer, so it is deleted rather than left as an unreferenced helper — the
# security section is still GRADED, by rule 7 above, which is where the assurance always came from.)

# ── LEG 8 IS NOT A LEG ANY MORE. `rl_attest` and `rl_role_swap` lived here until
# `REVIEW-LANE-WAITING-IS-GREEN` (2026-09-05), together with the `gh`/`jq` preconditions, the forge
# review-list read and the shared `group_by(login)|map(last)` jq filter. All of it is DELETED, not
# reduced: what it computed — a non-author APPROVED review, sitting on THIS head, from someone who did
# not write the head — is exactly what `required_approving_review_count >= 1`, `dismiss_stale_reviews`
# and `require_last_push_approval` enforce server-side on every merge attempt, with no run to wait on.
#
# `rl_role_swap` deserves its epitaph, because its successor is not identical. It matched a forge
# LOGIN against the head commit's author/committer name or email local-part, case-insensitively — a
# DETECTOR of the cheap swap, never a proof, since the two namespaces have no offline mapping.
# `require_last_push_approval` is stronger (a server-side rule on an account, not a string guess) but
# binds a DIFFERENT subject: the PUSHER, where the heuristic bound the commit's author/committer. A
# commit authored as B and pushed by A, approved by B, passes the forge and would have tripped the
# heuristic — a shape that needs two cooperating accounts, which no gate in this kit claims to stop.
# That is a stated ceiling, not a silent one (design §5).
#
# (`rl_stamp_line`, the stamp-printing mode and `rl_sha256` went one ruling earlier, under
# `D-240904-2`, when the typed attestation line was struck.)

# ── THE GATE. Assembles the legs and owns the exit contract.
rl_run() {   # uses $_rl_mode $_rl_pr $_rl_head $_rl_base_ref
  _rl_d=$(mktemp -d "${TMPDIR:-/tmp}/review-lane.XXXXXX") || { echo "review-lane: could not create a scratch directory"; return 2; }
  # TRAP-CLEAN, always: heavy conformance runs have leaked hundreds of GB in this repo before.
  trap 'rm -rf "$_rl_d"' EXIT INT TERM

  rl_presence_leg || { echo "review-lane: the lane's own artifacts are missing (see above)"; return 2; }

  if [ -z "$_rl_head" ]; then
    _rl_head=$(git -C "$RL_REPO" rev-parse -q --verify HEAD 2>/dev/null) || _rl_head=""
  fi
  _rl_head=$(git -C "$RL_REPO" rev-parse -q --verify "${_rl_head}^{commit}" 2>/dev/null) || _rl_head=""
  [ -n "$_rl_head" ] || { echo "RL-NO-HEAD: the graded head could not be resolved — the gate evaluated nothing"; return 2; }
  if [ -n "$TGT" ]; then
    # O13: the class child diffs the target's checked-out HEAD, so the graded head must BE that HEAD, or the identity line would overstate.
    _rt_h=$(git -C "$TGT" rev-parse -q --verify HEAD 2>/dev/null) || _rt_h=""
    [ "$_rt_h" = "$_rl_head" ] || { echo "RL-TARGET-HEAD: the graded head is not the target's checked-out HEAD — check the target out at the head to grade"; return 2; }
    kit_sensitive_globs "$TGT" "$G_REMOTE" >/dev/null || true
    kit_identity_lines "$TGT" "$_rl_head" "$G_MODE" "$G_REMOTE" || true
  fi

  # ── THE BASE, AND WHY AN UNRESOLVABLE ONE IS NOT A FREE PASS (security S-M1) ────────────────────
  # Without a merge-base, rl_changed falls back to the HEAD COMMIT's own file list. On a branch whose
  # last commit is a docs tidy sitting on top of real code, that listing is all-`.md` — so the class
  # derives `ordinary`, the docs-only predicate says true, and the gate takes the N-A SCOPE CUT on a
  # change-set it never saw. The cut is only sound when the change-set is the whole branch.
  #   --pr      : rc 2. CI always supplies a base; if it could not be resolved something is wrong with
  #               the checkout, and a gate that cannot see the change-set has evaluated nothing.
  #   --pre-push: GRADE ANYWAY, never N-A. A fresh local clone with no origin is a normal developer
  #               state and must not red for its shape, but it must also not buy the cut for free —
  #               so the artifacts are still required and containment degrades to reachability-only.
  #               SWAS-300: rule 10 now DOES red a record-owing --pre-push run with no base (RL-SEAT-VOCAB):
  #               there is no trusted seat vocabulary without a merge-base, and that is a deliberate refusal.
  _rl_mb=""; _rl_nobase=0
  _rl_mb=$(rl_base "$_rl_head") || { _rl_mb=""; _rl_nobase=1; }
  if [ "$_rl_nobase" = 1 ]; then
    if [ "$_rl_mode" = pr ]; then
      echo "RL-NO-BASE: no base history could be resolved, so the change-set could not be derived. CI supplies --base-ref, so this is a broken checkout, not a shallow clone (or a --base-ref spelling that no longer resolves, SWAS-1264: an abbreviated sha, a tag, <other-remote>/<b>) — and a gate that cannot see the change-set must not take the docs-only scope cut on it."
      return 2
    fi
    echo "review-lane: NOTE — no base history could be resolved. Containment runs with the reachability leg only, and the docs-only scope cut is DISABLED for this run (a cut taken on a change-set the gate could not derive is a pass bought by a missing remote)."
  fi

  rl_changed "$_rl_head" "$_rl_d/changed.txt" || { echo "RL-NO-CHANGESET: the change-set could not be derived — fail closed"; return 2; }
  _rl_class=$(rl_class "$_rl_d/changed.txt") || { echo "RL-CLASS-UNDERIVABLE: the change-class could not be derived; fail closed (never an implicit 'ordinary')"; return 2; }
  # PE1 (SWAS-1297): a SENSITIVE or CONTROL-PLANE head whose mode is not known (union: offline, or any odd answer) fails closed. An ordinary union head
  # keeps P4a-1's legs as built (below). The refusal names no path in the target.
  if [ -n "$TGT" ] && [ "$G_MODE" = union ] && [ "$_rl_class" != ordinary ]; then
    echo "CONTRIB-MODE-UNVERIFIED: the mode is not known; rerun when the remote answers"
    return 2
  fi
  if [ "$RL_CONTRIB" = 1 ]; then rl_contrib_verdict "$_rl_class" "$_rl_nobase"; return $?; fi
  if [ "$_rl_nobase" = 0 ] && [ "$_rl_class" = ordinary ] && rl_docs_only "$_rl_d/changed.txt"; then
    # DESIGN-SKILL-LENS-LIST amendment A1: a design doc added on a docs-only change-set is graded too, or
    # an M design filed in its own docs PR is never seen. No added design doc -> the N-A line below, unchanged.
    rl_added_designs "$_rl_head" "$_rl_d/docs-added.txt" || { echo "RL-NO-CHANGESET: the added design docs could not be listed — fail closed"; return 2; }
    if [ -s "$_rl_d/docs-added.txt" ]; then
      if rl_ceiling_exempt "$_rl_head" "$_rl_class" "$_rl_d"; then return 0; fi
      rl_lens_leg "$_rl_head" "$_rl_d" || return 2
    fi
    echo "review-lane: N-A — ordinary AND docs-only. The scope cut is the CLASSIFIER's, not this gate's judgment (design 4.1)."
    return 0
  fi
  if rl_ceiling_exempt "$_rl_head" "$_rl_class" "$_rl_d"; then return 0; fi
  echo "review-lane: grading head $_rl_head (class=$_rl_class)"

  # ★ LEG ORDER IS PART OF THE CONTRACT, NOT AN ACCIDENT OF LAYOUT (design 4.2, rules 1 then 2).
  # RULE 1 — resolve the base, derive the change-set, derive the class, apply or refuse the scope cut —
  # runs to completion ABOVE this line, and rule 2's trailer legs run below it. The order is load-
  # bearing in one direction: a head that carries no trailers AND has no derivable base must report
  # RL-NO-BASE, because "the gate could not see the change-set" is a stronger and earlier fact than
  # "the change-set owes artifacts". Invert them and the operator is told to add trailers to fix a
  # broken checkout. The `no base in --pr mode` selftest case pins this: its head has no trailers at
  # all, so if these two blocks are ever swapped it reds with RL-TRAILER and its token assertion fails.
  # --- rule 2: the two trailers, exactly one each, head-side-confined.
  _rl_rc=0; _rl_records=""
  for _rl_k in Kit-Plan Kit-Review; do
    _rl_n=$(rl_trailer_count "$_rl_head" "$_rl_k")
    if [ "$_rl_n" -ne 1 ]; then
      echo "RL-TRAILER: the head commit carries $_rl_n '$_rl_k' trailer(s) — exactly one is required. The $_rl_class change-set owes a plan file and a review record."
      _rl_rc=2; continue
    fi
    _rl_v=$(rl_trailer "$_rl_head" "$_rl_k" | head -1)
    case "$_rl_k" in
      Kit-Plan) _rl_pfx="$RL_PLAN_PREFIX" ;;
      *) _rl_pfx="$RL_REVIEW_PREFIX" ;;
    esac
    # Kit-Review may carry a COMMA-SEPARATED set when a consolidated PR absorbs several slices; each
    # element is confined independently, and every one is graded (design 4.4).
    # THE SPLIT NEVER TOUCHES $IFS — see loop-state.sh's note: semgrep's
    # `bash.lang.security.ifs-tampering` refuses an `IFS=<value>` assignment on the exported artifact,
    # and it flagged this pattern on PR #644. `IFS= read` is the read builtin's own idiom and is not
    # flagged. FIXED AS A CLASS: the CI report named loop-state.sh only, but this file carried the
    # identical shape in two places, so both move — repairing the reported instance and shipping the
    # sibling is how the same red comes back on the next PR.
    # The HEREDOC (not a pipe) keeps the loop in THIS shell: `_rl_rc=2` and `_rl_records` are assigned
    # in the body, and a subshell would discard both — the gate would collect no records and then
    # report a structural pass over an empty set.
    _rl_vals=$(printf '%s' "$_rl_v" | tr ',' '\n')
    # The heredoc's lone `\` first line is dropped by the shell (unquoted heredoc); semgrep's bash grammar needs it to parse this loop whole.
    while IFS= read -r _rl_p; do
      _rl_p=$(printf '%s' "$_rl_p" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
      if ! rl_path_ok "$_rl_p" "$_rl_pfx"; then
        echo "RL-PATH: '$(rl_safe "$_rl_p")' is not an acceptable $_rl_k value (charset [A-Za-z0-9_./-], prefix '$_rl_pfx', '.md' suffix, no '..')"; _rl_rc=2; continue
      fi
      if ! rl_blob_ok "$_rl_head" "$_rl_p"; then
        echo "RL-PATH-UNTRACKED: '$_rl_p' is not a tracked regular file (mode 100644) at the graded head — a symlink, a gitlink and an untracked path are all refused"; _rl_rc=2; continue
      fi
      if [ "$_rl_k" = Kit-Review ]; then
        _rl_g=0; rl_grade_record "$_rl_head" "$_rl_p" "$_rl_d" || _rl_g=$?
        [ "$_rl_g" = 0 ] || _rl_rc=2
        _rl_records="$_rl_records $_rl_p"
      else
        # The plan file is graded for EXISTENCE and SUBSTANCE only. Its content contract is the review
        # record's "Design-promised controls" table, which is graded above — pricing a second grammar
        # here would be ceremony with no assurance returned.
        [ "$(rl_blob "$_rl_head" "$_rl_p" | wc -c | tr -d ' ')" -ge 200 ] \
          || { echo "RL-PLAN-STUB: '$_rl_p' is under 200 bytes at the graded head — a stub is not a plan"; _rl_rc=2; }
      fi
    done <<EOF
\
$_rl_vals
EOF
  done
  # --- rule 9: an added design doc carries the thirteen lens names (presence). After the trailer loop so its
  # refusals print beside an RL-TRAILER one; past both scope cuts above, so XS/S ordinary is never graded.
  rl_lens_leg "$_rl_head" "$_rl_d" || _rl_rc=2
  [ "$_rl_rc" = 0 ] || return 2

  # --- rule 8: the attestation, DECLARED RATHER THAN EVALUATED, and identically in both modes since
  # `REVIEW-LANE-WAITING-IS-GREEN`. It is printed on every pass because the green above is otherwise
  # read as "the review lane passed" when what passed is the structural half only (security S-L1): the
  # line names the control that covers the other half and the check that asserts it live, so an
  # operator quoting this rc knows exactly which assurance came from where.
  echo "review-lane: attestation — the forge's review requirement (required_approving_review_count >= 1 + dismiss_stale_reviews + require_last_push_approval; asserted live by conformance/branch-protection.sh)"
  echo "review-lane: rc=0 (structural pass; the approval is branch protection's, not this check's)"
  return 0
}

selftest() {
  st=0
  # LIVENESS ANCHOR — the shipped tree's own presence leg must pass. An always-FAIL implementation
  # breaks THIS leg, and the negatives below break an always-PASS one.
  rl_presence_leg >/dev/null 2>&1 || { echo "selftest FAIL: the shipped lane artifacts must satisfy rl_presence_leg"; st=1; }

  _fx=$(mktemp -d "${TMPDIR:-/tmp}/rl-selftest.XXXXXX") || { echo "selftest FAIL: no scratch"; return 1; }
  trap 'rm -rf "$_fx"' EXIT INT TERM
  _sv_repo="$RL_REPO"

  # ── THE FIXTURE. A repo with a base branch, a head branch carrying a task commit, a plan, a review
  #    record, and a stubbed `gh` that answers `pr view --json reviews|author` from files. The stub is
  #    PATH-scoped INSIDE the fixture only (threat T4) — it is never installed globally.
  fx_new() {   # $1 = name -> prints the repo dir
    _r="$_fx/$1"; mkdir -p "$_r/docs/plans" "$_r/docs/reviews" "$_r/conformance"
    git -C "$_r" init -q 2>/dev/null || git init -q "$_r"
    # ★ THE INITIAL BRANCH NAME IS PINNED, NOT INHERITED — and this was a REAL non-hermeticity, caught
    # by `selftest-hermetic.sh --touched` face (a) and by CI, not by any local run. `git init` takes the
    # branch name from `init.defaultBranch`, which is GLOBAL CONFIG: a developer tree says `main`, a
    # stripped-env runner says `master`. The two no-base cases below delete the base branch to make
    # rl_base fail — and on the runner they deleted `main` while `master` still existed, so a base
    # resolved after all, RL-NO-BASE was never reached, and both cases redded for the wrong reason
    # (RL-TRAILER). `symbolic-ref` is used rather than `git init -b`: it works on every git version and
    # on a repo that already exists.
    git -C "$_r" symbolic-ref HEAD refs/heads/main
    git -C "$_r" config user.email t@e; git -C "$_r" config user.name t
    printf 'base\n' > "$_r/README.md"
    printf 'WAIVER-0001 — a real waiver\n' > "$_r/WAIVER-REGISTER.md"
    printf 'x() { :; }\ntest_review_lane_grades() { :; }\n' > "$_r/conformance/probe.sh"
    # SWAS-300: the BASE carries the four neutral seat definitions, so rule 10 has a vocabulary to read.
    mkdir -p "$_r/agents"
    for _fx_s in engineer:builder orchestrator:conductor reviewer:reviewer security:security; do
      printf '# %s (fixture definition)\n\n## Role\nSeat role: %s\n' "${_fx_s%%:*}" "${_fx_s##*:}" > "$_r/agents/${_fx_s%%:*}.agent.md"
    done
    git -C "$_r" add -A >/dev/null; git -C "$_r" commit -qm base >/dev/null
    git -C "$_r" branch -f main HEAD >/dev/null 2>&1 || true
    printf '%s\n' "$_r"
  }
  fx_plan() {
    mkdir -p "$(dirname "$2")"
    { printf '# Plan record — FIXTURE\n\n## Task list\n'
      printf '1. Build the grader and watch its fixtures red first.\n'
      printf '2. Extend the review record template with the graded shape.\n'
      printf '3. Wire the lane into CI and declare the required context.\n'
      printf '\n## Design-promised controls\n| control | expected discharge |\n|---|---|\n'
      printf '| an unattested approval is refused | `conformance/probe.sh::test_review_lane_grades` |\n'
    } > "$2"
  }
  # fx_record <file> <builder> <reviewer> <round-sha> <verdict> [findings] [controls] [security-line] [rounds-seat]
  fx_record() {
    _f=$1; mkdir -p "$(dirname "$_f")"
    { printf '# Review record — FIXTURE — PR #1 | branch feat/x\n'
      printf 'Builder: %s\n' "$2"
      printf 'Reviewer: %s\n' "$3"
      printf '\n## Rounds\n| commit | reviewer seat | verdict | findings (n) |\n|---|---|---|---|\n'
      printf '| %s | %s | %s | 0 |\n' "$4" "${9:-reviewer}" "$5"
      printf '\n## Findings\n| id | file:line | severity | disposition |\n|---|---|---|---|\n'
      printf '%s' "${6:-}"
      printf '\n## Design-promised controls\n| control | discharged by |\n|---|---|\n'
      printf '%s\n' "${7:-"| the grader refuses an unattested approval | \`conformance/probe.sh::test_review_lane_grades\` |"}"
      printf '\n\n## Security review\n%s\n' "${8:-ran — seat security, verdict: no findings}"
    } > "$_f"
  }
  # (`fx_gh` — a `gh` stub answering `pr view --json reviews|author` from files — and `rv`, which built
  # the review JSON, are DELETED with the leg they fed. The only `gh` stub left in this suite is the
  # ABORTING one in the `forge never read` case, whose job is to prove it is never called.)
  # run the gate inside a fixture, with the fixture's own .bin first on PATH
  fx_run() {   # $1 = repo, $2 = mode(pr|prepush), [$3 = base ref; '-' means NONE (the S-M1 no-base case)]
    RL_REPO="$1"; _rl_mode="$2"; _rl_pr=1; _rl_head=$(git -C "$1" rev-parse HEAD)
    case "${3:-main}" in
      -) _rl_base_ref="" ;;
      *) _rl_base_ref="${3:-main}" ;;
    esac
    # The gate's own output is CAPTURED, not discarded: a failing leg prints it (ck), so a red names
    # the refusal token rather than only the rc. A selftest that hides the reason costs an hour.
    _o=0; ( PATH="$1/.bin:$PATH"; rl_run ) > "$_fx/last.log" 2>&1 || _o=$?
    RL_REPO="$_sv_repo"; printf '%s' "$_o"
  }
  # fx_strip_base — remove EVERY branch except the checked-out one, then ASSERT that rl_base really
  # cannot resolve. The two no-base cases depend on a PRECONDITION, and a precondition a fixture merely
  # hopes for is how both of them passed locally and redded on the runner for an unrelated reason:
  # `git branch -D main` deleted a branch that a stripped-env `git init` had never created (it made
  # `master`), so a base still resolved. Deleting by enumeration removes the guess; asserting removes
  # the hope. If this assertion ever fires, the CASES below are void — not merely failing.
  fx_strip_base() {   # $1 = repo
    _cur=$(git -C "$1" symbolic-ref --short HEAD)
    git -C "$1" for-each-ref --format='%(refname:short)' refs/heads | while IFS= read -r _b; do
      [ "$_b" = "$_cur" ] || git -C "$1" branch -D "$_b" >/dev/null 2>&1 || true
    done
    RL_REPO="$1"; _rl_base_ref=""
    if rl_base "$(git -C "$1" rev-parse HEAD)" >/dev/null 2>&1; then
      echo "selftest FAIL: fx_strip_base left a resolvable base in $1 — the no-base cases below would grade a DIFFERENT question than their labels claim"; st=1
    fi
    RL_REPO="$_sv_repo"
  }

  # build a fully-conformant head, then let the caller perturb one thing
  fx_full() {   # $1 name -> repo dir, leaves $HEADSHA set
    _r=$(fx_new "$1")
    if [ "${2:-}" = olddoc ]; then   # the BASE carries an old design doc with no lens table
      mkdir -p "$_r/docs/architecture"; printf '# old design\nno table\n' > "$_r/docs/architecture/2026-01-01-old-design.md"
      git -C "$_r" add -A >/dev/null; git -C "$_r" commit -qm olddoc >/dev/null
    fi
    # SWAS-300: a BASE whose neutral definitions are broken (the vocabulary mutants N6, N8, N9).
    case "${2:-}" in
      upper) printf '# engineer\n\n## Role\nSeat role: Builder\n' > "$_r/agents/engineer.agent.md" ;;
      dup)  printf '# security\n\n## Role\nSeat role: reviewer\n' > "$_r/agents/security.agent.md" ;;
      zero) printf '# engineer\n\n## Role\nno role line here\n' > "$_r/agents/engineer.agent.md" ;;
      two)  printf '# engineer\n\n## Role\nSeat role: builder\nSeat role: security\n' > "$_r/agents/engineer.agent.md" ;;
    esac
    case "${2:-}" in
      dup|zero|two|upper) git -C "$_r" add -A >/dev/null; git -C "$_r" commit -qm "broken seat definitions" >/dev/null ;;
    esac
    git -C "$_r" checkout -qb feat/x
    printf 'code\n' > "$_r/conformance/thing.sh"; git -C "$_r" add -A >/dev/null
    git -C "$_r" commit -qm "task

Kit-Row: FIXTURE
Kit-Class: control-plane" >/dev/null
    _task=$(git -C "$_r" rev-parse HEAD)
    fx_plan "$_r" "$_r/docs/plans/2026-09-04-fixture.md"
    fx_record "$_r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$_task" APPROVE
    git -C "$_r" add -A >/dev/null
    git -C "$_r" commit -qm "record

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md" >/dev/null
    printf '%s' "$_r"
  }
  # ck <label> <expected-rc> <actual-rc> [expected-token]
  # THE TOKEN ARGUMENT IS THE POINT, not decoration. An rc-only assertion is satisfied by ANY refusal,
  # so a fixture meant to exercise the attestation leg can pass because the plan file was a stub two
  # legs earlier — measured during this build, on eight legs at once. Each negative therefore names the
  # refusal token it is FOR, and a red for a different reason is a selftest failure.
  ck() {
    if [ "$2" != "$3" ]; then
      echo "selftest FAIL: $1 expected rc $2, got $3"; sed 's/^/    | /' "$_fx/last.log" 2>/dev/null || true; st=1; return 0
    fi
    if [ -n "${4:-}" ] && ! grep -qF "$4" "$_fx/last.log" 2>/dev/null; then
      echo "selftest FAIL: $1 gave the right rc $3 for the WRONG reason — expected the token '$4'"
      sed 's/^/    | /' "$_fx/last.log" 2>/dev/null || true; st=1; return 0
    fi
    echo "OK: $1 -> rc $3${4:+" ($4)"}"; return 0
  }
  # ── THE `--pr` CASES. There is no approval case left to write: since
  # `REVIEW-LANE-WAITING-IS-GREEN` nothing here reads the forge, so what `--pr` grades is what
  # `--pre-push` grades. The two cases below are the ones that PIN that — one proves the forge is
  # never touched, the other proves the waiting state is gone — and every structural negative further
  # down runs through `--pre-push`, which is the same code path.

  # (+) POSITIVE — a full record + plan at the graded head -> 0, with no forge state anywhere.
  r=$(fx_full pos)
  ck "full record + plan at the graded head" 0 "$(fx_run "$r" pr)" "the approval is branch protection's"

  # (+) LIVENESS — THE FORGE IS NEVER READ (design §6). A `gh` stub that records its own invocation
  #     and then aborts sits first on PATH inside the fixture; a `--pr` run must pass without ever
  #     waking it. LOAD-BEARING NEGATIVE: re-introduce one `gh pr view` call and the stub fires, so the
  #     case reds twice over — the rc is no longer 0 and the sentinel file appears.
  r=$(fx_full noforge)
  mkdir -p "$r/.bin"
  printf '#!/bin/sh\n: > "%s"\nexit 99\n' "$r/.bin/gh-was-called" > "$r/.bin/gh"
  chmod +x "$r/.bin/gh"
  ck "forge never read" 0 "$(fx_run "$r" pr)" "grading head"
  if [ -e "$r/.bin/gh-was-called" ]; then
    echo "selftest FAIL: forge never read — the gh stub WAS invoked; --pr must read nothing from the forge"; st=1
  else
    echo "OK: forge never read — the aborting gh stub was never invoked"
  fi

  # (+) NO WAITING ARM. The same well-formed fixture with no approvals anywhere. Until
  #     REVIEW-LANE-WAITING-IS-GREEN this returned rc 1 with a WAITING verdict; a job has no yellow, so
  #     that rc rendered RED and only a manual re-run after the Approve ever cleared it. rc 0 now, and
  #     the word itself must not appear in the output.
  r=$(fx_full nowait)
  ck "no WAITING arm" 0 "$(fx_run "$r" pr)"
  if grep -q 'WAITING' "$_fx/last.log" 2>/dev/null; then
    echo "selftest FAIL: no WAITING arm — the --pr output still contains 'WAITING'"; st=1
  else
    echo "OK: no WAITING arm — the --pr output carries no waiting state"
  fi

  # ── SWAS-1264: THE BASE LADDER READS FULL REFS ONLY. These cells call rl_base directly (the same way
  #    fx_strip_base does) and compare the merge-base it prints, so the "rc" ck shows is a commit id.
  #    Fixture: b0 <- b1 (main) <- head (feat/x). origin/main points at b0 or b1 per the fixture.
  fx_b1264() {   # $1 = name, $2 = where refs/remotes/origin/main points (b0|b1); sets _r64 _b0 _b1 _h64
    _r64=$(fx_new "$1")
    _b0=$(git -C "$_r64" rev-parse HEAD)
    git -C "$_r64" commit -q --allow-empty -m b1 >/dev/null
    _b1=$(git -C "$_r64" rev-parse HEAD)
    git -C "$_r64" checkout -qb feat/x
    git -C "$_r64" commit -q --allow-empty -m head >/dev/null
    _h64=$(git -C "$_r64" rev-parse HEAD)
    case "$2" in
      b0) git -C "$_r64" update-ref refs/remotes/origin/main "$_b0" ;;
      *)  git -C "$_r64" update-ref refs/remotes/origin/main "$_b1" ;;
    esac
  }
  fx_b1264_base() {   # $1 = repo, $2 = base ref as supplied, $3 = head -> prints the base or UNRESOLVED
    RL_REPO="$1"; _rl_base_ref="$2"
    _fb=$(rl_base "$3" 2>/dev/null) || _fb="UNRESOLVED"
    RL_REPO="$_sv_repo"; _rl_base_ref=""; printf '%s' "$_fb"
  }

  # R1264-SPELL — main, refs/heads/main, refs/remotes/origin/main, origin/main and the 40-hex sha of main
  # all give the same base. Kills: dropping the 40-hex step, the full-ref step or the origin/ mapping.
  fx_b1264 spell1264 b1
  for _sp in main refs/heads/main refs/remotes/origin/main origin/main "$_b1"; do
    ck "R1264-SPELL base ref '$_sp'" "$_b1" "$(fx_b1264_base "$_r64" "$_sp" "$_h64")"
  done

  # R1264-LOCAL — a local main AHEAD of origin/main is the base for a bare main (local first).
  # Kills: swapping refs/heads and refs/remotes in the bare-name ladder.
  fx_b1264 local1264 b0
  ck "R1264-LOCAL local main ahead of origin/main" "$_b1" "$(fx_b1264_base "$_r64" main "$_h64")"

  # R1264-TAG — a tag named after the base branch points at ANOTHER commit; the base must not move.
  # Two shapes: a developer clone (local main exists) and the CI checkout shape (no local branch, only
  # the remote-tracking ref).
  # Decoys are planted with update-ref (a tag named refs/heads/main cannot be made with `git tag`) and
  # each is asserted to exist, so a decoy that failed to plant cannot turn the cell vacuously green.
  # Kills: removing the show-ref check (M10). The bare-candidate and origin/* pass-through mutants are
  # neutralized by show-ref, so they are not killed here; SPELL and LOCAL kill their replacing forms.
  fx_b1264 tag1264 b1
  git -C "$_r64" update-ref refs/tags/main "$_b0"
  ck "R1264-TAG decoy tag 'main' planted" "$_b0" "$(git -C "$_r64" rev-parse refs/tags/main 2>/dev/null)"
  ck "R1264-TAG tag 'main' beside local main" "$_b1" "$(fx_b1264_base "$_r64" main "$_h64")"
  git -C "$_r64" branch -D main >/dev/null 2>&1 || true
  git -C "$_r64" update-ref refs/tags/origin/main "$_b0"
  git -C "$_r64" update-ref refs/tags/refs/heads/main "$_b0"
  ck "R1264-TAG decoy tag 'origin/main' planted" "$_b0" "$(git -C "$_r64" rev-parse refs/tags/origin/main 2>/dev/null)"
  ck "R1264-TAG decoy tag 'refs/heads/main' planted" "$_b0" "$(git -C "$_r64" rev-parse refs/tags/refs/heads/main 2>/dev/null)"
  ck "R1264-TAG local main deleted (CI shape)" "gone" "$(git -C "$_r64" show-ref --verify --quiet refs/heads/main 2>/dev/null && echo present || echo gone)"
  ck "R1264-TAG decoys, remote-tracking only (CI shape), base 'main'" "$_b1" "$(fx_b1264_base "$_r64" main "$_h64")"
  ck "R1264-TAG decoys, remote-tracking only (CI shape), base 'origin/main'" "$_b1" "$(fx_b1264_base "$_r64" origin/main "$_h64")"
  ck "R1264-TAG decoys, remote-tracking only (CI shape), base 'refs/heads/main'" "UNRESOLVED" "$(fx_b1264_base "$_r64" refs/heads/main "$_h64")"

  # R1264-FALLBACK — a forge branch literally named origin/rel lives at refs/remotes/origin/origin/rel,
  # and there is no refs/remotes/origin/rel. The base ref origin/rel must still resolve (E2 trailing
  # candidate). Kills: dropping that trailing candidate.
  fx_b1264 fallback1264 b1
  git -C "$_r64" update-ref refs/remotes/origin/origin/rel "$_b1"
  ck "R1264-FALLBACK no refs/remotes/origin/rel" "gone" "$(git -C "$_r64" show-ref --verify --quiet refs/remotes/origin/rel 2>/dev/null && echo present || echo gone)"
  ck "R1264-FALLBACK base 'origin/rel' via refs/remotes/origin/origin/rel" "$_b1" "$(fx_b1264_base "$_r64" origin/rel "$_h64")"
  # (a) the refs/* trailing candidate: refs/remotes/origin/refs/heads/rel exists, no local refs/heads/rel.
  # Kills: dropping the trailing refs/remotes/origin/<value> candidate for a refs/heads|refs/remotes value.
  git -C "$_r64" update-ref refs/remotes/origin/refs/heads/rel "$_b1"
  ck "R1264-FALLBACK no local refs/heads/rel" "gone" "$(git -C "$_r64" show-ref --verify --quiet refs/heads/rel 2>/dev/null && echo present || echo gone)"
  ck "R1264-FALLBACK base 'refs/heads/rel' via refs/remotes/origin/refs/heads/rel" "$_b1" "$(fx_b1264_base "$_r64" refs/heads/rel "$_h64")"
  # (b) the 40-hex trailing candidate: this value is no object, so only refs/remotes/origin/<value> can resolve it.
  # Kills: dropping the trailing refs/remotes/origin/<sha> candidate for a 40-hex value.
  _h1264=1264126412641264126412641264126412641264
  git -C "$_r64" update-ref "refs/remotes/origin/$_h1264" "$_b1"
  ck "R1264-FALLBACK base '$_h1264' (no object) via refs/remotes/origin/<value>" "$_b1" "$(fx_b1264_base "$_r64" "$_h1264" "$_h64")"

  # (The cases that lived here — no approval, an author-only approval, an approval on a stale head, a
  # DISMISSED review, each expecting rc 1 and a WAITING verdict — are DELETED with the leg that
  # produced them. Their questions are the forge's now, and `branch-protection.sh`'s new arms are what
  # assert that the forge is configured to ask them.)

  # ── STRUCTURAL NEGATIVES (graded before the forge is ever read; --pre-push isolates them).
  # (+) --pre-push on a conformant head passes — the same question `--pr` asks, from a local head.
  r=$(fx_full pp); ck "--pre-push on a conformant head" 0 "$(fx_run "$r" prepush)"

  # (−) no Kit-Review trailer on a code PR.
  r=$(fx_new notrl); git -C "$r" checkout -qb feat/x
  printf 'code\n' > "$r/conformance/thing.sh"; git -C "$r" add -A >/dev/null; git -C "$r" commit -qm task >/dev/null
  ck "no Kit-Review on a code change" 2 "$(fx_run "$r" prepush)" RL-TRAILER

  # (+) docs-only ORDINARY is N-A — the classifier's cut, printed.
  r=$(fx_new na); git -C "$r" checkout -qb feat/x
  printf 'prose\n' > "$r/NOTES.md"; git -C "$r" add -A >/dev/null; git -C "$r" commit -qm docs >/dev/null
  ck "docs-only ordinary" 0 "$(fx_run "$r" prepush)" "N-A — ordinary AND docs-only"

  # (−) the record path is the TEMPLATE itself (it still carries the marker sentence).
  r=$(fx_full tmpl)
  printf '%s\n' "$RL_TEMPLATE_MARKER" >> "$r/docs/reviews/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "record still carries the template marker" 2 "$(fx_run "$r" prepush)" RL-RECORD-IS-TEMPLATE

  # (−) Builder == Reviewer.
  r=$(fx_full same); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" same-seat same-seat "$t" APPROVE
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "Builder == Reviewer" 2 "$(fx_run "$r" prepush)" RL-SAME-IDENTITY

  # (−) a round commit OUTSIDE the PR (a base commit — leg 2 of containment is what catches it).
  r=$(fx_full out); b=$(git -C "$r" rev-parse main)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$b" APPROVE
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "round commit already in the base" 2 "$(fx_run "$r" prepush)" RL-ROUND-OUTSIDE

  # (−) an OPEN round — NEEDS-FIXES with no later APPROVE.
  r=$(fx_full open); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" NEEDS-FIXES
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "open round (NEEDS-FIXES, no APPROVE)" 2 "$(fx_run "$r" prepush)" RL-OPEN-ROUND

  # (+) RECORD-GRAMMAR-ESSENTIALS (owner Q1): a CODE commit after the closing APPROVE is FORM, not
  #     substance — it WARNs (`WARN: RL-OPEN-ROUND: …`, same token operators already grep) and rc stays 0.
  #     It was rc 2; this leg is RED against that code. RL-OPEN-ROUND for a genuinely open round stays
  #     FAIL (the "open round" leg above).
  r=$(fx_full reopen)
  printf 'more\n' > "$r/conformance/late.sh"; git -C "$r" add -A >/dev/null
  git -C "$r" commit -qm "late code

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md" >/dev/null
  ck "code commit after the closing APPROVE warns, does not fail" 0 "$(fx_run "$r" prepush)" "WARN: RL-OPEN-ROUND: commits after the closing APPROVE"

  # (+) the second demoted rule: a docs-only commit after the APPROVE that is OUTSIDE the bookkeeping
  #     set (NOTES.md is not under docs/reviews/, docs/plans/ or BACKLOG.md) also WARNs, rc 0.
  r=$(fx_full reopenpath)
  printf 'prose\n' > "$r/NOTES.md"; git -C "$r" add -A >/dev/null
  git -C "$r" commit -qm "late prose

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md" >/dev/null
  ck "path outside the bookkeeping set after the APPROVE warns, does not fail" 0 "$(fx_run "$r" prepush)" "WARN: RL-OPEN-ROUND: 'NOTES.md' changed after the closing APPROVE"

  # (+) the WARN is ALSO an annotation in Actions, where the approver looks (design §2).
  _ga_was="${GITHUB_ACTIONS-__unset__}"
  export GITHUB_ACTIONS=true
  ck "WARN under GITHUB_ACTIONS=true still rc 0" 0 "$(fx_run "$r" prepush)" "WARN: RL-OPEN-ROUND"
  if grep -qF '::warning::' "$_fx/last.log" 2>/dev/null; then
    echo "OK: the WARN is emitted as a ::warning:: annotation under GITHUB_ACTIONS=true"
  else
    echo "selftest FAIL: no ::warning:: annotation under GITHUB_ACTIONS=true"; sed 's/^/    | /' "$_fx/last.log"; st=1
  fi
  if [ "$_ga_was" = "__unset__" ]; then unset GITHUB_ACTIONS; else export GITHUB_ACTIONS="$_ga_was"; fi

  # (−) a finding with no disposition.
  r=$(fx_full find); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | HIGH | noted |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "finding with no disposition" 2 "$(fx_run "$r" prepush)" RL-FINDING-DISPOSITION

  # (−) a waived finding citing a WAIVER id that is not in the register.
  r=$(fx_full waiv); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | LOW | waived — WAIVER-9999 |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "waiver id absent from the register" 2 "$(fx_run "$r" prepush)" RL-WAIVER-MISSING

  # (−) a control row citing a path::test that does not resolve.
  r=$(fx_full ctl); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '| a control | `conformance/probe.sh::test_that_does_not_exist` |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "control cites an unresolvable path::test" 2 "$(fx_run "$r" prepush)" "RL-CONTROL-UNRESOLVED: control 'a control' cites test"

  # SAST-PARSE-MERGE-TOOL: one cell per disposition / control arm whose case pattern was rewritten (a quoted literal where a
  # backslash-blank stood). Each pins ITS OWN refusal token, plus a liveness partner; they pin behaviour, not red-first.
  r=$(fx_full accshort); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | LOW | accepted - ok |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "accepted with no reason of substance" 2 "$(fx_run "$r" prepush)" "is accepted with no reason of substance"
  r=$(fx_full acclong); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | LOW | accepted - the reviewer judged this cosmetic and unreachable |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "accepted with a reason of substance" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"
  r=$(fx_full fixabsent); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | LOW | fixed deadbeefdeadbeef |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "fixed <sha> naming no commit" 2 "$(fx_run "$r" prepush)" "which is not a commit in this repository"
  r=$(fx_full fixword); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '| F1 | a.sh:1 | LOW | fixed zzz |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "fixed <non-hex> is no disposition" 2 "$(fx_run "$r" prepush)" "carries no disposition in the grammar"
  r=$(fx_full nbshort); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '| a control | not built, because no |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "control 'not built, because' with no reason of substance" 2 "$(fx_run "$r" prepush)" "says 'not built, because' with no reason of substance"
  r=$(fx_full nblong); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '| a control | not built, because the pinned test is deferred to a follow-up card |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "control 'not built, because' with a reason of substance" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"

  # (−) a control discharged by a COMMENT line only (vet M5's executable-line rule).
  r=$(fx_full cmt); t=$(git -C "$r" rev-parse HEAD~1)
  printf '# test_comment_only is mentioned only here\n' > "$r/conformance/probe.sh"
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '| a control | `conformance/probe.sh::test_comment_only` |
'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "control discharged by a comment line" 2 "$(fx_run "$r" prepush)" "appears on no executable line"

  # (−) the security-review section is ABSENT.
  r=$(fx_full nosec); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '' ''
  sed '/^## Security review$/,+1d' "$r/docs/reviews/2026-09-04-fixture.md" > "$r/.t" && mv "$r/.t" "$r/docs/reviews/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "security review section absent" 2 "$(fx_run "$r" prepush)" RL-SECURITY-ABSENT

  # (−) a security WAIVER carrying only three of the four D-240904-1 criteria.
  r=$(fx_full w3); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '' \
    'waived — no-untrusted-input · no-new-permission · no-control-plane-surface'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "security waiver with three of four criteria" 2 "$(fx_run "$r" prepush)" "RL-SECURITY-WAIVER-INCOMPLETE: the security waiver omits the criterion 'no-operator-shell'"

  # (−) REGRESSION, and it reproduced a real defect in this build: the state tokens were matched as
  #     SUBSTRINGS, so a section reading "no review was warranted" contained `ran` and was graded as a
  #     completed review that merely owed a verdict word. Line-anchored now; this case is red before
  #     that fix and green after.
  r=$(fx_full ransub); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE '' '' \
    'no review was warranted here, and the transparent guarantee is that nothing untrusted is read'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "prose containing the substring 'ran' is not a security verdict" 2 "$(fx_run "$r" prepush)" RL-SECURITY-STATE

  # (−) a SYMLINKED record path — head-side confinement (design section 7).
  r=$(fx_full link)
  rm "$r/docs/reviews/2026-09-04-fixture.md"
  ln -s ../../README.md "$r/docs/reviews/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "record path is a symlink" 2 "$(fx_run "$r" prepush)" RL-PATH-UNTRACKED

  # (−) a traversing Kit-Review value never reaches git.
  r=$(fx_full trav)
  git -C "$r" commit -q --amend -m "record

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/../../etc/passwd.md" >/dev/null
  ck "traversing Kit-Review value" 2 "$(fx_run "$r" prepush)" RL-PATH
  # SAST-PARSE-MERGE-TOOL: the other three rl_path_ok arms (charset, prefix, '.md' suffix), one cell each: all three assert `RL-PATH: `, and each value fails exactly one arm.
  _bpn=0
  for _bp in 'docs/reviews/a b.md' 'docs/plans/2026-09-04-fixture.md' 'docs/reviews/2026-09-04-fixture.txt'; do
    _bpn=$((_bpn + 1)); r=$(fx_full "badpath$_bpn")
    git -C "$r" commit -q --amend -m "record

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: $_bp" >/dev/null
    ck "Kit-Review value '$_bp' is refused by the path confinement" 2 "$(fx_run "$r" prepush)" "RL-PATH: "
  done
  # SAST-PARSE-MERGE-TOOL: rl_base refuses a flag-shaped or metacharacter --base-ref (never handed to git): in --pr mode no
  # base means RL-NO-BASE. The conformant head passes with the real base 'main' (the cell above), so the refusal is the ref's.
  r=$(fx_full basedash)
  ck "a --base-ref starting with '-' is refused" 2 "$(fx_run "$r" pr -x)" RL-NO-BASE
  # The metacharacter ref is a REAL branch at the base (git allows ';'), so only rl_base's charset arm can refuse it.
  r=$(fx_full basemeta); git -C "$r" branch 'ma;in' main
  ck "a --base-ref with a metacharacter is refused" 2 "$(fx_run "$r" pr 'ma;in')" RL-NO-BASE
  r=$(fx_full basegood)
  ck "a plain --base-ref resolves" 0 "$(fx_run "$r" pr main)" "the approval is branch protection's"

  # (+) CONSOLIDATED PR — BOTH records are graded (rules 2-7). Under the typed line this case came in
  #     pairs (one record named, both named) because the approver had to enumerate them; `D-240904-2`
  #     removed the enumeration and `REVIEW-LANE-WAITING-IS-GREEN` removed the approval read, so what
  #     remains is the part that was always load-bearing here: the tree's completeness is the
  #     Kit-Review trailer's job, and every record it names is graded. The SECOND record is
  #     deliberately well-formed here — the negative that matters is the next case, where it is not.
  r=$(fx_full cons); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-second.md" builder reviewer "$t" APPROVE
  git -C "$r" add -A >/dev/null
  git -C "$r" commit -q --amend -m "record

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md,docs/reviews/2026-09-04-second.md" >/dev/null
  ck "consolidated PR — both records graded" 0 "$(fx_run "$r" pr)"

  # (−) CONSOLIDATED PR where the SECOND record is defective. This is what stops a consolidated
  #     Kit-Review from loosening the set: one record in the set is not graded-clean, and rules 2-7
  #     refuse it. Without this leg "one trailer covers the set" would mean the set is unchecked.
  r=$(fx_full cons2); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-second.md" same-seat same-seat "$t" APPROVE
  git -C "$r" add -A >/dev/null
  git -C "$r" commit -q --amend -m "record

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md,docs/reviews/2026-09-04-second.md" >/dev/null
  ck "consolidated PR — the second record is self-reviewed" 2 "$(fx_run "$r" pr)" RL-SAME-IDENTITY

  # ── FIX-ROUND CASES (reviewer + security seats, 2026-09-04) ───────────────────────────────────
  # (+) R-M1 — A RECORD DERIVED FROM THE REAL SHIPPED TEMPLATE must grade. The first build's template
  #     used `###` for the five graded headings while rl_section matches `^## `, so EVERY record an
  #     adopter produced by following the template would have redded with "no review round" — the
  #     grader and its own template disagreed, and no fixture noticed because every fixture emitted
  #     its own markdown. This case reads THE SHIPPED FILE, so the two can never drift again.
  r=$(fx_full tmplok); t=$(git -C "$r" rev-parse HEAD~1)
  grep -vF "$RL_TEMPLATE_MARKER" "$DIR/templates/REVIEW-RECORD-TEMPLATE.md" \
    | sed -e 's/^Builder: ___/Builder: builder/' \
          -e 's/^Reviewer: ___/Reviewer: reviewer-seat/' \
          -e '/^| ___/d' \
          -e 's/^ran — seat security, verdict: ___/ran — seat security, verdict: no findings/' \
    | awk -v sha="$t" '{print} /^## Rounds$/{rr=1} rr==1 && /^\|---/{print "| " sha " | reviewer | APPROVE | 0 |"; rr=0}' \
    > "$r/docs/reviews/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "a record derived from the SHIPPED template grades" 0 "$(fx_run "$r" prepush)" "structural pass"

  # (−) R-M2 — THE SHIPPED TEMPLATE ITSELF, verbatim, must be refused. The marker sentence was LINE-
  #     WRAPPED in the template while the grader matches it with grep -F, so RL-RECORD-IS-TEMPLATE
  #     could never fire on the real file: the check was live, its subject was unreachable.
  r=$(fx_full tmplraw)
  cp "$DIR/templates/REVIEW-RECORD-TEMPLATE.md" "$r/docs/reviews/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "the shipped template used AS the record" 2 "$(fx_run "$r" prepush)" RL-RECORD-IS-TEMPLATE

  # (R-M3, the ROLE SWAP case — a non-author approval whose login was the head commit's own committer
  #  identity — is DELETED with `rl_role_swap`. Its successor is `require_last_push_approval`, which is
  #  the forge's rule, not this script's, and the case that pins it lives in
  #  `conformance/branch-protection.sh`'s selftest instead.)

  # (−) m4 — a round citing a sha that is not in this repository at all.
  r=$(fx_full unk)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa APPROVE
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "round cites a sha not in the repository" 2 "$(fx_run "$r" prepush)" RL-ROUND-UNKNOWN

  # (−) m4 — the plan file is a stub.
  r=$(fx_full planstub)
  printf '# Plan\n' > "$r/docs/plans/2026-09-04-fixture.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "plan file is a stub" 2 "$(fx_run "$r" prepush)" RL-PLAN-STUB

  # (−) m4 — the record is over the size bound.
  # ⚠️ THE PADDING IS DERIVED FROM $RL_MAX_RECORD_BYTES, NOT A FIXED LINE COUNT. It used to be a flat
  # 400 lines, which comfortably cleared 8192 and would still have cleared 16384 — so the leg would
  # have kept passing while saying "8 KB", and the next raise could have carried it past the real bound
  # into a silent always-green. Sized from the constant, the case tracks every future change to it, and
  # the assertion below pins that the padded record really is over.
  r=$(fx_full big)
  awk -v n="$RL_MAX_RECORD_BYTES" 'BEGIN{for(i=0;i<(n/40)+40;i++) print "padding padding padding padding padd"}' \
    >> "$r/docs/reviews/2026-09-04-fixture.md"
  [ "$(wc -c < "$r/docs/reviews/2026-09-04-fixture.md" | tr -d ' ')" -gt "$RL_MAX_RECORD_BYTES" ] \
    || { echo "selftest FAIL: the oversize fixture is NOT over $RL_MAX_RECORD_BYTES bytes — the leg would pass vacuously"; st=1; }
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "record exceeds the $RL_MAX_RECORD_BYTES-byte bound" 2 "$(fx_run "$r" prepush)" RL-RECORD-OVERSIZE

  # (−) m4 — the identity lines still carry the template's `___`.
  r=$(fx_full ph); t=$(git -C "$r" rev-parse HEAD~1)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" ___ reviewer-seat "$t" APPROVE
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "identity line still holds the ___ placeholder" 2 "$(fx_run "$r" prepush)" RL-RECORD-PLACEHOLDER

  # (The RL-FORGE-UNREADABLE case — a broken `gh` must not make the attestation half disappear — is
  #  DELETED. Its whole premise was that the gate reads the forge; the `forge never read` case above is
  #  its inverse and its replacement, asserting that a `gh` which would abort on contact never runs.)

  # (−) S-L3 — `fixed <sha>` citing a commit that is already in the base. A disposition is a citation;
  #     an uncheckable one disposes of a HIGH finding with a string.
  r=$(fx_full fixout); t=$(git -C "$r" rev-parse HEAD~1); b=$(git -C "$r" rev-parse main)
  fx_record "$r/docs/reviews/2026-09-04-fixture.md" builder reviewer "$t" APPROVE "| F1 | a.sh:1 | HIGH | fixed $b |
"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "a fix sha outside this change" 2 "$(fx_run "$r" prepush)" RL-FIX-OUTSIDE

  # (−) S-M1 — NO BASE + a docs-only HEAD COMMIT on top of code. Without a merge-base the change-set
  #     falls back to the head commit's own file list, which is all-.md here — so the class derives
  #     ordinary, docs-only says true, and the gate would take the N-A cut on a branch it never saw.
  #     The cut is DISABLED without a base; the artifacts are still owed.
  r=$(fx_new nobase); git -C "$r" checkout -qb feat/x
  printf 'code\n' > "$r/conformance/thing.sh"; git -C "$r" add -A >/dev/null; git -C "$r" commit -qm code >/dev/null
  printf 'prose\n' > "$r/NOTES.md"; git -C "$r" add -A >/dev/null; git -C "$r" commit -qm docs >/dev/null
  fx_strip_base "$r"
  ck "no base + docs-only head commit does NOT buy the scope cut" 2 "$(fx_run "$r" prepush -)" "scope cut is DISABLED"

  # (−) S-M1, the CI half — no base in --pr mode is a broken checkout, not a shallow clone.
  # ⚠️ THIS CASE IS ALSO THE LEG-ORDER PIN. Its head carries NO trailers at all, so if the base/scope
  # legs ever move BELOW the trailer legs it reds with RL-TRAILER instead and the token assertion
  # catches it — which is exactly how the runner reported this file's own non-hermeticity.
  r=$(fx_new nobasepr); git -C "$r" checkout -qb feat/x
  printf 'code\n' > "$r/conformance/thing.sh"; git -C "$r" add -A >/dev/null; git -C "$r" commit -qm code >/dev/null
  fx_strip_base "$r"
  ck "no base in --pr mode" 2 "$(fx_run "$r" pr -)" RL-NO-BASE

  # ── RECORD-GRAMMAR-ESSENTIALS — THE XS/S ORDINARY CEILING (design §3). ─────────────────────────────
  # fx_ord <name> <base-size> <head-size> <touch> <row-id|-> <code-path> [backend-text]
  #   Builds a repo whose BASE (main) carries a BACKLOG.md with row `XSROW` at <base-size>, and a feat/x
  #   head with ONE code commit at <code-path> carrying `Kit-Row: <row-id>` + `Kit-Class: ordinary`
  #   (no Kit-Plan / Kit-Review — the point). <touch> = 1 rewrites the row's Intent (and Size to
  #   <head-size>) on the head; 2 also boards a brand-new `NEWROW`; 0 leaves the board alone.
  #   <code-path> src/app.js derives ORDINARY and is not docs-only; conformance/thing.sh is control-plane.
  #   [backend-text] seeds a base CLAUDE.md `Backlog backend:` line. Prints the repo dir.
  fx_board() {   # $1 = file, $2 = size, $3 = intent text, [$4 = done | dup]
    printf '# Backlog\n\n## Ready\n| Item | Intent | Size |\n|---|---|---|\n' > "$1"
    [ "${4:-}" = "done" ] || printf '| `XSROW` · a slice | %s | %s |\n' "$3" "$2" >> "$1"
    printf '| `OTHER` · unrelated | o | XS |\n' >> "$1"
    [ "${4:-}" != dup ] || printf '\n## In Progress\n| Item | Owner |\n|---|---|\n| `XSROW` · dup | me |\n' >> "$1"
    # the `done` variant's Done table CARRIES a Size column (XSROW sized there), so the ONLY thing
    # that makes that leg owed is the Done/Released check, not a missing Size column.
    if [ "${4:-}" = "done" ]; then printf '\n## Done\n| Item | Closed | Size |\n|---|---|---|\n' >> "$1"
    else printf '\n## Done\n| Item | Closed | Retro/outcome |\n|---|---|---|\n' >> "$1"; fi
    [ "${4:-}" != "done" ] || printf '| `XSROW` · a slice | %s | %s |\n' "$3" "$2" >> "$1"
  }
  fx_ord() {
    _r=$(fx_new "$1")
    fx_board "$_r/BACKLOG.md" "$2" "base intent" "${8:-}"
    [ -z "${7:-}" ] || printf 'Backlog backend: %s\n' "$7" > "$_r/CLAUDE.md"
    git -C "$_r" add -A >/dev/null; git -C "$_r" commit -qm board >/dev/null
    git -C "$_r" checkout -qb feat/x
    mkdir -p "$(dirname "$_r/$6")"; printf 'code\n' > "$_r/$6"
    if [ "$4" != 0 ]; then
      case "$4" in
        3|4) fx_board "$_r/BACKLOG.md" "$3" "base intent" "${8:-}" ;;   # the row ITSELF is unchanged
        *)   fx_board "$_r/BACKLOG.md" "$3" "head intent" "${8:-}" ;;
      esac
      [ "$4" != 2 ] || printf '| `NEWROW` · new | n | XS |\n' >> "$_r/BACKLOG.md"
      [ "$4" != 3 ] || printf '> Order: `XSROW` first, then `OTHER`\n' >> "$_r/BACKLOG.md"
      [ "$4" != 4 ] || printf '| `OTHER2` · follows `XSROW` | x | XS |\n' >> "$_r/BACKLOG.md"
    fi
    _m="slice"
    if [ "$5" = - ]; then _m="$_m

Kit-Class: ordinary"; else _m="$_m

Kit-Row: $5
Kit-Class: ordinary"; fi
    git -C "$_r" add -A >/dev/null; git -C "$_r" commit -qm "$_m" >/dev/null
    printf '%s' "$_r"
  }

  # (+) XS ordinary, no trailers, row touched by this PR's own board diff, size read at the merge-base
  #     -> rc 0 with the NOTE. RED against the code that preceded this slice (it demanded the trailers).
  r=$(fx_ord xs XS XS 1 XSROW src/app.js)
  ck "XS ordinary, no trailers, row touched -> no plan/record owed" 0 "$(fx_run "$r" prepush)" "XS/S ordinary (XSROW, size XS): no plan/record owed"
  r=$(fx_ord sz S S 1 XSROW src/app.js)
  ck "S ordinary, no trailers, row touched -> no plan/record owed" 0 "$(fx_run "$r" prepush)" "size S"

  # (−) over-owe: every unknown or larger arm falls through to today's RL-TRAILER refusal.
  r=$(fx_ord mrow M M 1 XSROW src/app.js)
  ck "M ordinary, no trailers -> still owes the trailers" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord cpxs XS XS 1 XSROW conformance/thing.sh)
  ck "control-plane change citing an XS row -> still owes the trailers" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord shrink M S 1 XSROW src/app.js)
  ck "row shrunk M->S in the PR's own diff -> size is the BASE's, still owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord norow XS XS 1 - src/app.js)
  ck "ordinary non-docs with no Kit-Row -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord absent XS XS 2 NEWROW src/app.js)
  ck "Kit-Row boarded in this PR (absent at the base) -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord untouched XS XS 0 XSROW src/app.js)
  ck "Kit-Row names an XS row this PR's board diff does not touch -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  r=$(fx_ord trk XS XS 1 XSROW src/app.js Jira)
  ck "tracker backend -> size unknown -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  # SAST-PARSE-MERGE-TOOL: the ceiling's row-id charset arm (a one-line `case` split for semgrep) pins its own refusal.
  r=$(fx_ord lowid XS XS 1 xsrow src/app.js)
  ck "a lowercase Kit-Row is not a board id -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER

  # ── FIX ROUND 1 legs (row binding must be the ROW, not a mention; Done/Released/duplicate owed;
  #    annotation escaping). (a)(b)(c) and (e) are RED against the pre-fix hunk; (d) is a guard.
  # (a) the head edits a prose/Order-style line naming `XSROW`, not the row itself -> owed.
  r=$(fx_ord bindprose XS XS 3 XSROW src/app.js)
  ck "an Order/prose line mentioning the id does not bind the row" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  # (b) ANOTHER row's added cell mentions `XSROW` -> owed.
  r=$(fx_ord bindcell XS XS 4 XSROW src/app.js)
  ck "another row's cell mentioning the id does not bind the row" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  # (c) the row is already Done at the merge-base (and touched on the head) -> owed.
  r=$(fx_ord bdone XS XS 1 XSROW src/app.js "" "done")
  ck "a row already Done at the base cannot be the slice -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  # (d) the same id on two base sections -> ambiguous -> owed.
  r=$(fx_ord bdup XS XS 1 XSROW src/app.js "" dup)
  ck "a duplicate id at the base -> owed" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  # (e) a '%' in a WARN's text is percent-encoded in the ::warning:: annotation (and stays literal on stderr).
  r=$(fx_full warnesc)
  printf 'prose\n' > "$r/NOTES%x.md"; git -C "$r" add -A >/dev/null
  git -C "$r" commit -qm "late prose

Kit-Row: FIXTURE
Kit-Class: control-plane
Kit-Plan: docs/plans/2026-09-04-fixture.md
Kit-Review: docs/reviews/2026-09-04-fixture.md" >/dev/null
  _ga_was="${GITHUB_ACTIONS-__unset__}"; export GITHUB_ACTIONS=true
  ck "WARN naming a path with a percent sign, under Actions" 0 "$(fx_run "$r" prepush)" "WARN: RL-OPEN-ROUND: 'NOTES%x.md'"
  if grep -qF "::warning::RL-OPEN-ROUND: 'NOTES%25x.md'" "$_fx/last.log" 2>/dev/null; then
    echo "OK: the ::warning:: annotation percent-encodes '%' as %25"
  else
    echo "selftest FAIL: the ::warning:: annotation is not percent-encoded"; sed 's/^/    | /' "$_fx/last.log"; st=1
  fi
  if [ "$_ga_was" = "__unset__" ]; then unset GITHUB_ACTIONS; else export GITHUB_ACTIONS="$_ga_was"; fi

  # (−) a VOLUNTEERED pair of trailers is graded exactly as today: XS ordinary + a stub plan -> refused.
  r=$(fx_ord vol XS XS 1 XSROW src/app.js); t=$(git -C "$r" rev-parse HEAD)
  printf '# Plan\n' > "$r/docs/plans/2026-09-30-vol.md"
  fx_record "$r/docs/reviews/2026-09-30-vol.md" builder reviewer "$t" APPROVE
  git -C "$r" add -A >/dev/null
  git -C "$r" commit -qm "record

Kit-Row: XSROW
Kit-Class: ordinary
Kit-Plan: docs/plans/2026-09-30-vol.md
Kit-Review: docs/reviews/2026-09-30-vol.md" >/dev/null
  ck "XS ordinary that volunteers the trailers is graded (stub plan refused)" 2 "$(fx_run "$r" prepush)" RL-PLAN-STUB

  # ── DESIGN-SKILL-LENS-LIST — the lens leg. A design doc the change ADDS carries the thirteen lens names.
  # fx_design <repo> <mode: full|eleven|nocoexist|none> [heading] — writes an added design doc; `full` is the Lens review
  # section COPIED OUT OF the shipped skill, so a lens renamed in the skill or in RL_LENSES reds leg 1.
  fx_design() {
    mkdir -p "$1/docs/architecture"
    _fd="$1/docs/architecture/2026-10-08-fixture-design.md"
    case "$2" in
      none) printf '# fixture design\n\nno table here\n' > "$_fd" ;;
      *)    { printf '# fixture design\n\n'
            awk '/^## /{ i = ($0 ~ /^## Lens review/) } i' "$DIR/skills/design/SKILL.md"
            } > "$_fd"
            # SWAS-288: `eleven` drops the lens 8 row under EITHER name; `rename8=<name>` spells lens 8 literally, not as the skill has it.
            case "$2" in
              eleven)
                grep -v -e '| Cost and size |' -e '| Cost and efficiency |' "$_fd" > "$_fd.tmp"; mv "$_fd.tmp" "$_fd" ;;
              nocoexist)
                grep -v -e '| Team coexistence |' "$_fd" > "$_fd.tmp"; mv "$_fd.tmp" "$_fd" ;;
              rename8=*)
                sed -e "s/^| 8 | [^|]* |/| 8 | ${2#rename8=} |/" "$_fd" > "$_fd.tmp"; mv "$_fd.tmp" "$_fd" ;;
            esac ;;
    esac
    [ -z "${3:-}" ] || { awk -v h="$3" '/^## Lens review/ && !d { print h; d=1; next } 1' "$_fd" > "$_fd.tmp"; mv "$_fd.tmp" "$_fd"; }
    git -C "$1" add -A >/dev/null
  }
  # leg 1 (+): control-plane, added doc with the full table; the OLD doc is amended without one (not graded)
  r=$(fx_full lensok olddoc)
  printf '# old design\namended, still no table\n' > "$r/docs/architecture/2026-01-01-old-design.md"
  fx_design "$r" full; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "added design doc carries the lens table -> pass" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"
  # leg 2 (−): thirteen less one, no lens 8 row (either name) -> named. LOAD-BEARING: the call site in rl_run.
  r=$(fx_full lensmiss)
  fx_design "$r" eleven; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "M/CP design doc without a full lens table is named" 2 "$(fx_run "$r" prepush)" RL-DESIGN-LENS-MISSING
  grep -qF "Cost and efficiency" "$_fx/last.log" || { echo "selftest FAIL: the refusal must NAME the missing lens 'Cost and efficiency'"; st=1; }
  # SWAS-1286: lens 13 (Team coexistence). A design that lacks only that row is named; this cell kills a mutant that drops the name from RL_LENSES.
  r=$(fx_full lensnocoex)
  fx_design "$r" nocoexist; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "design doc without the Team coexistence row is named" 2 "$(fx_run "$r" prepush)" RL-DESIGN-LENS-MISSING
  grep -qF "Team coexistence" "$_fx/last.log" || { echo "selftest FAIL: the refusal must NAME the missing lens 'Team coexistence'"; st=1; }
  # SWAS-239 heading grammar: a section prefix (9a. / §9) is accepted; a different word or an extra word is not.
  # LOAD-BEARING: the positives and the agreement leg red (rc 2) on the pre-change `^## ([0-9]+[.] )?Lens review`.
  _sec=$(printf '\302\247')
  r=$(fx_full lenssub)
  fx_design "$r" full "## 9a. Lens review"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "heading '## 9a. Lens review' is accepted" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"
  r=$(fx_full lenssect)
  fx_design "$r" full "## ${_sec}9 Lens review"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "heading '## §9 Lens review' is accepted" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"
  r=$(fx_full lensless)
  fx_design "$r" full "## 9a. Lessons review"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "heading '## 9a. Lessons review' is NO-LENS-TABLE" 2 "$(fx_run "$r" prepush)" RL-DESIGN-NO-LENS-TABLE
  r=$(fx_full lensnot)
  fx_design "$r" full "## Not a Lens review"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "heading '## Not a Lens review' is NO-LENS-TABLE" 2 "$(fx_run "$r" prepush)" RL-DESIGN-NO-LENS-TABLE
  # agreement: the awk cell pass must see the section the grep accepted. LOAD-BEARING: revert only the awk and all thirteen are named.
  r=$(fx_full lensagree)
  fx_design "$r" eleven "## ${_sec}9 Lens review"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "section-sign heading with eleven rows names only the missing lens" 2 "$(fx_run "$r" prepush)" RL-DESIGN-LENS-MISSING
  [ "$(grep -c RL-DESIGN-LENS-MISSING "$_fx/last.log")" = 1 ] || { echo "selftest FAIL: the section-sign heading must name exactly one missing lens"; st=1; }
  grep -qF "'Cost and efficiency'" "$_fx/last.log" || { echo "selftest FAIL: the section-sign refusal must NAME 'Cost and efficiency'"; st=1; }
  ! grep -qF "'Project principles'" "$_fx/last.log" || { echo "selftest FAIL: the awk cell pass missed the section the grep accepted"; st=1; }
  ! grep -q RL-DESIGN-NO-LENS-TABLE "$_fx/last.log" || { echo "selftest FAIL: the section-sign heading was refused as no lens table"; st=1; }
  # ── SWAS-288 — lens 8 is "Cost and efficiency"; "Cost and size" stays a LEGACY ALIAS (design 2026-10-16-lens-8-cost-and-efficiency).
  # The cells spell lens 8 LITERALLY (rename8=), so they hold whatever the shipped skill says.
  # (+) the new name, in --pr mode against the fixture's main: the case of a design added by a branch cut after the rename.
  r=$(fx_full l8new)
  fx_design "$r" "rename8=Cost and efficiency"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "L8-NEW an added design doc with the lens 8 row 'Cost and efficiency' passes (--pr)" 0 "$(fx_run "$r" pr main)" "the approval is branch protection's"
  # (−) an unknown lens 8 name is still refused, and the refusal names the new name. Guards the alias against widening.
  r=$(fx_full l8unk)
  fx_design "$r" "rename8=Cost and speed"; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "L8-UNKNOWN an unknown lens 8 name is named" 2 "$(fx_run "$r" pr main)" "no row for 'Cost and efficiency'"
  # l8_frozen_table: a FROZEN copy of the Lens review section of a real landed design (SWAS-487, 2026-10-29), lens 8 under its old
  # name. It is fixture text, not a file read from the tree, so no later edit to that design can change what this cell grades.
  l8_frozen_table() {
    cat <<'LFROZENTABLE'
## Lens review

| # | Lens | Answer |
|---|---|---|
| 1 | Project principles | Honest by default: every narrowed assert is named, with where its coverage lives (§4). `D-240815-3`: the one loss was incidental coverage, and it is put to the owner (§9). |
| 2 | Friction | It removes ~4 min from every macOS lane selftest, for the maintainer. Nobody pays at run time. The cost is one hidden preflight flag to maintain. |
| 3 | Software practice | The standard move: test the unit, not the suite, five times. Concurrency (b) and caching (c) were considered and rejected in §2-3. |
| 4 | Agentic practice | The builder reads two files and follows the §3 placement rules. The cell wall is measured and printed by the lane, so an agent can check it rather than trust it. |
| 5 | CI | ±0 CI minutes for the lane cell (N/A on Linux). preflight's selftest gains about 3-5 s [E]. No new flake surface, because nothing runs concurrently. CI gains a graded proof that cell mode runs the cell. |
| 6 | DevOps and operations | No deploy surface. Rollback is a revert of two files. The signal is the lane's `took N s` line and the cell verdicts. |
| 7 | Security, privacy and guardrails | No new agent capability. The selector is flag-only (FLAG-NOT-ENV), live only under `--selftest`, and hidden from `--help`. The one-cell trailer has no `OK: preflight selftest` substring, so it cannot satisfy `adopter-preflight-wired.sh:30`'s unanchored grep; a substring cell and M-cvtrailer prove it. No data is touched. No DoR flags. |
| 8 | Cost and size | S; about 80-100 lines [E]. It saves 245-265 s [E] per macOS lane selftest. Upkeep: one selector with one cell name. |
| 9 | Product | Need: lane-touching slices pay 281 s [M] locally (owner 10-28: runs per merge are the cost). Metric: the cell's wall ≤ 60 s [M] on the first build run; §3 says what happens if it is over. |
| 10 | Design | The smaller shape, deleting the mutant arms, breaks the "mutants still go red" rule. A cache is not simpler once its key is complete. |
| 11 | Architecture | It keeps preflight's FLAG-NOT-ENV rule, the hermetic entry (`_hm_ok`), the captured-CI rule (`_stci_ok`) and the selftest-trailer contract. The lane's grammar and buckets are untouched. |
| 12 | UX and accessibility | The developer sees the same SKIP, NOTE and verdict lines, and a shorter run. The cell-mode trailer says it is not the full selftest. No user-facing UI. |
LFROZENTABLE
  }
  # l8_doc <repo> <old|c14|landed>: stage an added design doc whose lens 8 row carries the OLD name. c14 is the
  # Milestone C shape (`## 14. Lens review`); landed is the frozen copy of a real landed design's table (l8_frozen_table).
  l8_doc() {
    case "$2" in
      old)    fx_design "$1" "rename8=Cost and size" ;;
      c14)    fx_design "$1" "rename8=Cost and size" "## 14. Lens review" ;;
      landed) mkdir -p "$1/docs/architecture"
              # The frozen table is the twelve-row shape it landed in; an ADDED design owes lens 13 since SWAS-1286, so the row is
              # appended here, outside the frozen text, and the cell still grades only the lens 8 alias.
              { printf '# fixture design\n\n'; l8_frozen_table; printf '| 13 | Team coexistence | N/A: a fixture row; the frozen table predates lens 13. |\n'; } > "$1/docs/architecture/2026-10-08-fixture-design.md"
              git -C "$1" add -A >/dev/null ;;
    esac
  }
  # l8_copy <out> <repo> [<sed-script>]: write a throwaway copy of THIS script that grades <repo> and reads the real tree as its DIR
  # (only the lines that set DIR and RL_REPO are rewritten; nothing is read from the environment), optionally mutated by <sed-script>.
  # The two paths are escaped for the sed replacement (backslash, ampersand and the delimiter), which protects the sed splice only; the
  # copy is a script that is later run, so a path with a double quote, dollar sign, backtick, backslash or newline is refused (fail closed).
  l8_copy() {
    for _l8p in "$1" "$2" "$DIR"; do
      case "$_l8p" in
        *'"'*|*'$'*|*'`'*|*'\'*|*'
'*) echo "selftest FAIL: l8_copy path has a shell-special character"; st=1; return 1 ;;
      esac
    done
    _l8d=$(printf '%s' "$DIR" | sed -e 's/[\\&|]/\\&/g'); _l8r=$(printf '%s' "$2" | sed -e 's/[\\&|]/\\&/g')
    if [ -n "${3:-}" ]; then
      sed -e "s|^DIR=.*|DIR=\"$_l8d\"|" -e "s|^RL_REPO=\"\\\$DIR\"|RL_REPO=\"$_l8r\"|" -e "$3" "$0" > "$1"
    else
      sed -e "s|^DIR=.*|DIR=\"$_l8d\"|" -e "s|^RL_REPO=\"\\\$DIR\"|RL_REPO=\"$_l8r\"|" "$0" > "$1"
    fi
  }
  # l8_run <script>: run a copy in --pre-push mode; its output replaces last.log for ck.
  l8_run() { _o=0; sh "$1" --pre-push > "$_fx/last.log" 2>&1 || _o=$?; printf '%s' "$_o"; }
  # (+) the OLD name passes through the alias; (+) an UNMUTATED copy, run by the same route, agrees (liveness of the route);
  # (−) LOAD-BEARING: the copy with the alias dropped refuses the same doc and names the new lens. A sed that changes nothing is a FAIL.
  # l8_vacuous <plain> <mutant>: true when the mutant changed nothing (the vacuity guard). ONE function, used by L8-GUARD and the loop below.
  l8_vacuous() { cmp -s "$1" "$2"; }
  # GUARD LIVENESS: l8_vacuous must FIRE on a sed that matches nothing and stay QUIET on a sed that applies.
  # (The patterns' brackets keep them from matching their own text in this file; an unanchored token would rewrite this very line.)
  l8_copy "$_fx/l8g1.sh" "$_fx"; l8_copy "$_fx/l8g2.sh" "$_fx" "s/^ZZ[Q]NOMATCH/x/"
  l8_copy "$_fx/l8g3.sh" "$_fx" "s/^  l8_ru[n]() /  l8_rux() /"
  if l8_vacuous "$_fx/l8g1.sh" "$_fx/l8g2.sh"; then
    echo "OK: L8-GUARD-FIRES l8_vacuous is true for a copy whose sed matched nothing"
  else
    echo "selftest FAIL: L8-GUARD-FIRES l8_vacuous did not fire on a no-op mutation, so the vacuity guard cannot be trusted"; st=1
  fi
  if l8_vacuous "$_fx/l8g1.sh" "$_fx/l8g3.sh"; then
    echo "selftest FAIL: L8-GUARD-QUIET l8_vacuous fired on a mutation that applied, so it would flag every real mutant"; st=1
  else
    echo "OK: L8-GUARD-QUIET l8_vacuous is false for a copy whose sed applied"
  fi
  for _l8k in old c14 landed; do
    r=$(fx_full "l8$_l8k"); l8_doc "$r" "$_l8k"; git -C "$r" commit -q --amend --no-edit >/dev/null
    ck "L8-OLD-$_l8k a design doc with the legacy row 'Cost and size' passes through the alias" 0 "$(fx_run "$r" pr main)" "the approval is branch protection's"
    l8_copy "$_fx/l8plain.sh" "$r"
    # Anchored to the shipped alias line (an indented `if … then _lc_alias=`, now in rl_lens_check_file), so it cannot match the selftest line that quotes it.
    # The mutant token has no leading dash, so grep reads it as the pattern, not an option.
    l8_copy "$_fx/l8mut.sh" "$r" "s/^\\( *if .*then _lc_alias=\\)'Cost and size'/\\1'DROPPED'/"
    if l8_vacuous "$_fx/l8plain.sh" "$_fx/l8mut.sh"; then echo "selftest FAIL: the lens 8 alias mutant changed nothing — L8-MUT-$_l8k would be vacuous"; st=1; fi
    ck "L8-CTRL-$_l8k the unmutated copy passes the same doc" 0 "$(l8_run "$_fx/l8plain.sh")" "structural pass"
    ck "L8-MUT-$_l8k the copy with the alias dropped refuses the same doc" 2 "$(l8_run "$_fx/l8mut.sh")" "no row for 'Cost and efficiency'"
  done
  # leg 3 (+): XS ordinary adding a design doc with no table is exempt (the ceiling cut runs first)
  r=$(fx_ord xslens XS XS 1 XSROW src/app.js)
  fx_design "$r" none; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "XS ordinary design doc without a table is not flagged" 0 "$(fx_run "$r" prepush)" "XS/S ordinary (XSROW, size XS)"
  # leg 5 (−): git quotes a non-ASCII name; the quoted line must reach RL-DESIGN-PATH, not be skipped.
  # LOAD-BEARING: remove the quoted-name arm in rl_added_designs and this reds (rc 0).
  r=$(fx_full lensquote)
  mkdir -p "$r/docs/architecture"; printf '# x\n' > "$r/docs/architecture/caf$(printf '\303\251')-design.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "a quoted-name added design doc is refused" 2 "$(fx_run "$r" prepush)" RL-DESIGN-PATH
  # leg 5b (−): a newline in the name must not forge a log line (echo would expand the literal \n). LOAD-BEARING: swap printf for echo and this reds under dash.
  r=$(fx_full lensnl)
  _nl=$(printf '\nX'); _nl=${_nl%X}
  mkdir -p "$r/docs/architecture"; printf '# x\n' > "$r/docs/architecture/a${_nl}FORGED-LINE-design.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "a newline-bearing design doc name is refused" 2 "$(fx_run "$r" prepush)" RL-DESIGN-PATH
  ! grep -q '^FORGED-LINE' "$_fx/last.log" || { echo "selftest FAIL: a filename forged a log line"; st=1; }
  # leg 5c (+): a quoted NON-design name under docs/architecture is not the lens leg's business
  r=$(fx_full lensnd)
  mkdir -p "$r/docs/architecture"; printf '# x\n' > "$r/docs/architecture/caf$(printf '\303\251')-notes.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "a quoted non-design name is not refused by the lens leg" 0 "$(fx_run "$r" prepush)" "the approval is branch protection's"
  # leg 6 (+): an XS ordinary design-only docs PR (no code) is exempt. LOAD-BEARING: delete the
  # rl_ceiling_exempt line on the docs-only path and the lens leg reds this (rc 2).
  r=$(fx_ord xsdocs XS XS 1 XSROW docs/architecture/2026-10-08-fixture-design.md)
  ck "XS ordinary design-only docs PR without a table is not flagged" 0 "$(fx_run "$r" prepush)" "XS/S ordinary (XSROW, size XS)"
  # leg 4 (−), amendment A1: a design-only docs PR is graded too. LOAD-BEARING: the call site above the N-A return.
  r=$(fx_new lensdocs); git -C "$r" checkout -qb feat/x
  fx_design "$r" none; git -C "$r" commit -qm "design only" >/dev/null
  ck "design-only docs PR adding a design doc without the table is named" 2 "$(fx_run "$r" prepush)" RL-DESIGN-NO-LENS-TABLE

  # ── SWAS-300 — RULE 10, THE SEAT ROLES (design 2026-10-18-typed-seats-day-one-design.md, section 5.3).
  # fx_seat <name> <base-mode> <builder> <rounds-seat> <security-line> — a control-plane fixture whose
  # record is rewritten with the given seat words. <base-mode> '' | dup | zero | two breaks the BASE's
  # neutral definitions (the vocabulary mutants). Prints the repo dir.
  fx_seat() {
    _s=$(fx_full "$1" "$2"); _st=$(git -C "$_s" rev-parse HEAD~1)
    fx_record "$_s/docs/reviews/2026-09-04-fixture.md" "$3" reviewer "$_st" APPROVE '' '' "$5" "$4"
    git -C "$_s" add -A >/dev/null; git -C "$_s" commit -q --amend --no-edit >/dev/null
    printf '%s' "$_s"
  }
  r=$(fx_seat n1 "" builder general-purpose "")
  ck "SEAT-N1 a Rounds seat outside the vocabulary" 2 "$(fx_run "$r" prepush)" RL-SEAT-UNKNOWN
  r=$(fx_seat n2 "" builder reviewer "ran — seat reviewer, verdict: PASS")
  ck "SEAT-N2 a combined reviewer-plus-security seat on Control-plane" 2 "$(fx_run "$r" prepush)" RL-SEAT-SECURITY-NOT-DISTINCT
  r=$(fx_seat n3 "" builder reviewer "ran — verdict: PASS")
  ck "SEAT-N3 a security line naming no seat (the v3.240.0 shape)" 2 "$(fx_run "$r" prepush)" RL-SEAT-SECURITY-MISSING
  r=$(fx_seat n4 "" builder general-purpose "")
  printf '# gp\n\n## Role\nSeat role: general-purpose\n' > "$r/agents/general-purpose.agent.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "SEAT-N4 a definition the PR itself adds is not in the vocabulary" 2 "$(fx_run "$r" prepush)" RL-SEAT-UNKNOWN
  r=$(fx_seat n5 "" builder reviewer "ran — seat security-reviewer, verdict: PASS")
  ck "SEAT-N5 a harness binding name is not a role" 2 "$(fx_run "$r" prepush)" RL-SEAT-UNKNOWN
  r=$(fx_seat n6 dup builder reviewer "")
  ck "SEAT-N6 two base definitions declare the same role" 2 "$(fx_run "$r" prepush)" RL-SEAT-VOCAB
  r=$(fx_seat n7 "" builder reviewer "waived — no-untrusted-input · no-new-permission · no-control-plane-surface · no-operator-shell")
  ck "SEAT-N7 a security waiver on Control-plane" 2 "$(fx_run "$r" prepush)" RL-SEAT-SECURITY-WAIVED-CP
  r=$(fx_seat n8 zero builder reviewer "")
  ck "SEAT-N8 a base definition with no Seat role line" 2 "$(fx_run "$r" prepush)" RL-SEAT-VOCAB
  r=$(fx_seat n9 two builder reviewer "")
  ck "SEAT-N9 a base definition with two Seat role lines" 2 "$(fx_run "$r" prepush)" RL-SEAT-VOCAB
  r=$(fx_seat n13 upper builder reviewer "")
  ck "SEAT-N13 an off-grammar definition line" 2 "$(fx_run "$r" prepush)" RL-SEAT-VOCAB
  r=$(fx_seat n10 "" builder reviewer ""); fx_strip_base "$r"
  ck "SEAT-N10 no merge-base in --pr mode" 2 "$(fx_run "$r" pr -)" RL-NO-BASE
  ck "SEAT-N10 no merge-base, pre-push: no trusted vocabulary is a refusal, not an empty pass" 2 "$(fx_run "$r" prepush -)" RL-SEAT-VOCAB
  r=$(fx_seat n11 "" orchestrator reviewer "")
  ck "SEAT-N11 a Builder line opening with a file name, not a role" 2 "$(fx_run "$r" prepush)" RL-SEAT-UNKNOWN
  r=$(fx_seat n12 "" builder builder "")
  ck "SEAT-N12 a Rounds seat that is a role but not reviewer" 2 "$(fx_run "$r" prepush)" RL-SEAT-NOT-REVIEWER
  # P1: Ordinary M, security 'seat reviewer' is legal; the same record naming a seat outside the vocabulary is not.
  r=$(fx_ord p1 M M 1 XSROW src/app.js); t=$(git -C "$r" rev-parse HEAD)
  fx_plan "$r" "$r/docs/plans/2026-10-20-p1.md"
  fx_record "$r/docs/reviews/2026-10-20-p1.md" builder reviewer "$t" APPROVE '' '' 'ran — seat reviewer, verdict: PASS'
  git -C "$r" add -A >/dev/null
  git -C "$r" commit -qm "record

Kit-Row: XSROW
Kit-Class: ordinary
Kit-Plan: docs/plans/2026-10-20-p1.md
Kit-Review: docs/reviews/2026-10-20-p1.md" >/dev/null
  ck "SEAT-P1 Ordinary M, security seat reviewer is legal" 0 "$(fx_run "$r" prepush)" "structural pass"
  fx_record "$r/docs/reviews/2026-10-20-p1.md" builder reviewer "$t" APPROVE '' '' 'ran — seat general-purpose, verdict: PASS'
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "SEAT-P1b Ordinary M, a security seat outside the vocabulary is still refused" 2 "$(fx_run "$r" prepush)" RL-SEAT-UNKNOWN
  # P2: Control-plane, conductor builds inline, free text after the role is never graded.
  r=$(fx_seat p2 "" "conductor integrated" "reviewer (deep tier)" "ran — seat security, verdict: PASS-WITH-NOTES")
  ck "SEAT-P2 conductor, a tier note and a notes verdict are free text" 0 "$(fx_run "$r" prepush)" "structural pass"
  # P3: the record's role word is normalised (backticks, bold, one trailing , or :, case) before membership.
  r=$(fx_seat p3 "" '`Builder`: two seats' '**Reviewer**, deep tier' "ran — seat \`Security\`, verdict: PASS")
  ck "SEAT-P3 a decorated, mixed-case role word is read as the role" 0 "$(fx_run "$r" prepush)" "structural pass"

  # ── SWAS-1292 (P4a-1) — THE `--target` CELLS. kit_mode and the remote finder are STUBBED IN-PROCESS (KIT_MODE_FN, KIT_REMOTE_FN:
  # plain script variables, the LS_CLASS_FN precedent; never the environment), so no cell touches a forge. The stubs append a line to
  # $_fx/stub-calls, which counts the calls. Fixtures are throwaway repos under $_fx, removed with it.
  _stub_line=""; _stub_rc=0; _stub_remote=origin; _stub_remote_rc=0; _tgt_head=""
  _rl_stub_mode() {   # $1 = clone, $2 = remote
    printf 'x\n' >> "$_fx/stub-calls"
    [ -n "$2" ] || { printf 'contributor unverified url\n'; return 3; }
    printf '%s\n' "$_stub_line"; return "$_stub_rc"
  }
  _rl_stub_remote() {
    if [ "$_stub_remote_rc" != 0 ]; then echo "kit: no write remote found - add the team forge as a remote (recovery line)" >&2; return 1; fi
    printf '%s\n' "$_stub_remote"
  }
  if rl_load_lib; then
    echo "OK: TARGET-LIB scripts/kit-mode-lib.sh loads from the kit tree"
  else
    echo "selftest FAIL: TARGET-LIB scripts/kit-mode-lib.sh could not be loaded"; st=1
  fi
  # shellcheck disable=SC2034  # read by the sourced lib (kit_gate_mode / kit_gate_remote)
  KIT_MODE_FN=_rl_stub_mode
  # shellcheck disable=SC2034  # read by the sourced lib (kit_gate_mode / kit_gate_remote)
  KIT_REMOTE_FN=_rl_stub_remote
  # SWAS-1297: the home and the push URL are stubbed in-process too (KIT_HOME_FN, KIT_REMOTE_URL_FN: plain variables, never the environment), so the records dir
  # is a throwaway under $_fx and no cell reads the real account home. The records dir for the stubbed URL is $_fx/home/.sparkwright/repos/example.invalid/team/r/records.
  _rl_stub_home() { printf '%s\n' "$_fx/home"; }
  _rl_stub_url() { printf '%s\n' "https://example.invalid/team/r.git"; }
  # shellcheck disable=SC2034  # read by the sourced lib (_p4_keydir_check / _p4_remote_url)
  KIT_HOME_FN=_rl_stub_home
  # shellcheck disable=SC2034  # read by the sourced lib (_p4_keydir_check / _p4_remote_url)
  KIT_REMOTE_URL_FN=_rl_stub_url
  # fx_tgt <name> <path> — a team clone: base main, head feat/x with one commit adding <path>.
  fx_tgt() {
    _tr=$(fx_new "$1"); git -C "$_tr" checkout -qb feat/x
    git -C "$_tr" remote add origin https://example.invalid/team/r.git
    mkdir -p "$(dirname "$_tr/$2")"; printf 'code\n' > "$_tr/$2"
    git -C "$_tr" add -A >/dev/null; git -C "$_tr" commit -qm "team change" >/dev/null
    printf '%s' "$_tr"
  }
  # fx_tgt_rt <name> <path> — fx_tgt plus the write remote's remote-tracking base refs/remotes/origin/main (= the local main). Under --target a
  # supplied base resolves ONLY there (errata E2), so a cell that must reach a base needs it; the cells that pin its absence use plain fx_tgt.
  fx_tgt_rt() {
    _tr=$(fx_tgt "$1" "$2")
    # SWAS-1297 S7: no read of the real global or system git config (the _p4b_git form, spelled out: this runs before that helper is defined).
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$_tr" update-ref refs/remotes/origin/main "$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$_tr" rev-parse main)"
    printf '%s' "$_tr"
  }
  # fx_run_t <repo> <pr|prepush> <mode-stub-line> <mode-stub-rc> [base ref; '-' = none] — the dispatch's own entry, then the gate.
  fx_run_t() {
    _stub_line="$3"; _stub_rc="$4"
    _rl_target="$1"; _rl_mode="$2"; _rl_pr=1
    _rl_head="${_tgt_head:-$(git -C "$1" rev-parse HEAD 2>/dev/null || true)}"
    case "${5:-main}" in
      -) _rl_base_ref="" ;;
      *) _rl_base_ref="${5:-main}" ;;
    esac
    _o=0; ( rl_target_entry && rl_run ) > "$_fx/last.log" 2>&1 || _o=$?
    _rl_target=""; _rl_head=""; _rl_base_ref=""; RL_REPO="$_sv_repo"; TGT=""; G_MODE=""; G_REMOTE=""; RL_CONTRIB=0
    printf '%s' "$_o"
  }
  _stub_count() { if [ -f "$_fx/stub-calls" ]; then wc -l < "$_fx/stub-calls" | tr -d ' '; else printf '0'; fi; }

  # (+) TARGET-ORD — an ORDINARY head in contributor mode: rc 0, the legs say `not run`, the line never reads as a pass,
  #     the mode is detected exactly once, and the five identity lines name the TARGET (wrong-repo: not this kit).
  r=$(fx_tgt_rt tgtord src/app.js); h=$(git -C "$r" rev-parse HEAD); _tc=$(cd -P -- "$r" && pwd -P); rm -f "$_fx/stub-calls"
  ck "TARGET-ORD an ordinary head: the legs are not run, rc 0" 0 "$(fx_run_t "$r" prepush "contributor definite" 1)" "$RL_NOTRUN"
  grep -F "$RL_NOTRUN" "$_fx/last.log" | grep -qiE 'pass|ok' && { echo "selftest FAIL: TARGET-ORD a not-run line reads as a pass"; st=1; }
  [ "$(grep -cF "$RL_NOTRUN" "$_fx/last.log")" = 1 ] || { echo "selftest FAIL: TARGET-ORD the record legs must print the P9 not-run line exactly once"; st=1; }
  grep -qF "rule 9 (design lens table) not run (contributor mode: no design GO is owed on an ordinary head)" "$_fx/last.log" || { echo "selftest FAIL: TARGET-ORD rule 9 must say no design GO is owed on an ordinary head"; st=1; }
  [ "$(_stub_count)" = 1 ] || { echo "selftest FAIL: TARGET-ORD kit_mode must run exactly once, ran $(_stub_count) time(s)"; st=1; }
  for _id in "target: $_tc" "graded sha: $h" "remote: " "mode: contributor" "team sensitive file: "; do
    grep -qF "$_id" "$_fx/last.log" || { echo "selftest FAIL: TARGET-IDENTITY the identity line '$_id' is missing"; sed 's/^/    | /' "$_fx/last.log"; st=1; }
  done
  grep -qF "target: $_tc" "$_fx/last.log" && echo "OK: TARGET-IDENTITY five identity lines name the target, not the kit"
  # (+) TARGET-DESIGN — a TEAM design doc with no lens table is not this kit's business under --target; the same head WITHOUT it is refused.
  r=$(fx_tgt_rt tgtdes src/app.js)
  mkdir -p "$r/docs/architecture"; printf '# x\nno table\n' > "$r/docs/architecture/x-design.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -q --amend --no-edit >/dev/null
  ck "TARGET-DESIGN a team design doc without a lens table is not refused" 0 "$(fx_run_t "$r" prepush "contributor definite" 1)" "$RL_NOTRUN"
  ! grep -q RL-DESIGN-NO-LENS-TABLE "$_fx/last.log" || { echo "selftest FAIL: TARGET-DESIGN the lens leg ran under --target"; st=1; }
  ck "TARGET-DESIGN control: the same head without --target is refused" 2 "$(fx_run "$r" prepush)" RL-DESIGN-NO-LENS-TABLE
  # (−) TARGET-SENS / TARGET-CP — a sensitive or control-plane head owes both records (P4b-1): with neither carried it is refused for the missing trailers.
  # The old blanket refusal's token is built from two pieces so that this file never spells it on a code line (RLP4B-K01 reads the script).
  _p4b_tok="RL-CONTRIBUTOR""-P4B"
  r=$(fx_tgt_rt tgtsens auth/login.js)
  ck "TARGET-SENS a sensitive head with no records is refused for its trailers" 2 "$(fx_run_t "$r" prepush "contributor definite" 1)" RL-TRAILER
  ! grep -qF "$_p4b_tok" "$_fx/last.log" || { echo "selftest FAIL: TARGET-SENS the retired blanket refusal came back"; st=1; }
  r=$(fx_tgt_rt tgtcp .github/workflows/ci.yml)
  ck "TARGET-CP a control-plane head with no records is refused for its trailers" 2 "$(fx_run_t "$r" prepush "contributor definite" 1)" RL-TRAILER
  ! grep -qF "$_p4b_tok" "$_fx/last.log" || { echo "selftest FAIL: TARGET-CP the retired blanket refusal came back"; st=1; }
  # (+) TARGET-CONTRIB-ORD — scripts/deploy.sh is ORDINARY under --mode contributor but control-plane in the kit's own set. Kills the mutant
  #     that drops --target/--mode/--remote from rl_class's with-remote child call: the kit set would grade it control-plane and refuse.
  r=$(fx_tgt_rt tgtcord scripts/deploy.sh)
  ck "TARGET-CONTRIB-ORD a head ordinary only under the contributor set: the legs are not run, rc 0" 0 "$(fx_run_t "$r" prepush "contributor definite" 1)" "$RL_NOTRUN"
  ! grep -qF RL-TRAILER "$_fx/last.log" || { echo "selftest FAIL: TARGET-CONTRIB-ORD the class was graded by the kit's own set (the trailers were demanded)"; st=1; }
  # (+) union — an offline or odd answer grades union, and union runs EVERY leg like adopted (security finding 3): the
  #     fixture head carries no trailers, so the legs run and red with RL-TRAILER, and no leg prints `not run`.
  r=$(fx_tgt tgtun src/app.js)
  ck "TARGET-UNION local (exit 4) grades union and runs the legs" 2 "$(fx_run_t "$r" prepush local 4)" "mode: union"
  grep -qF RL-TRAILER "$_fx/last.log" || { echo "selftest FAIL: TARGET-UNION local did not run the trailer leg"; st=1; }
  ! grep -qF "$RL_NOTRUN" "$_fx/last.log" || { echo "selftest FAIL: TARGET-UNION local printed a not-run line"; st=1; }
  ck "TARGET-UNION an unverified answer grades union and runs the legs" 2 "$(fx_run_t "$r" prepush "contributor unverified fetch" 3)" "mode: union"
  grep -qF RL-TRAILER "$_fx/last.log" || { echo "selftest FAIL: TARGET-UNION unverified did not run the trailer leg"; st=1; }
  ! grep -qF "$RL_NOTRUN" "$_fx/last.log" || { echo "selftest FAIL: TARGET-UNION unverified printed a not-run line"; st=1; }
  # (−) TARGET-HEAD (O13) — the graded head is not the target's checked-out HEAD.
  r=$(fx_tgt tgthead src/app.js); git -C "$r" commit -q --allow-empty -m "later" >/dev/null
  _tgt_head=$(git -C "$r" rev-parse HEAD~1)
  ck "TARGET-HEAD a head that is not the target's HEAD is refused" 2 "$(fx_run_t "$r" prepush "contributor definite" 1)" RL-TARGET-HEAD
  _tgt_head=""
  # (−) TARGET-ADOPTED — adopted on a foreign target: refused before any grading, both messages, and neither names the target.
  r=$(fx_tgt tgtad1 src/app.js); _tc=$(cd -P -- "$r" && pwd -P)
  ck "TARGET-ADOPTED a clone with no kit markers" 2 "$(fx_run_t "$r" prepush adopted 0)" "detection says adopted, but this clone carries no kit: check the write remote (T6)."
  for _p in "$r" "$_tc"; do ! grep -qF "$_p" "$_fx/last.log" || { echo "selftest FAIL: TARGET-ADOPTED the refusal names a path in the target"; st=1; }; done
  r=$(fx_tgt tgtad2 src/app.js); _tc=$(cd -P -- "$r" && pwd -P)
  mkdir -p "$r/.claude/hooks"; printf '#\n' > "$r/.claude/hooks/guard-core.sh"; printf 'x\n' > "$r/REQUIRED-CHECKS.md"
  git -C "$r" add -A >/dev/null; git -C "$r" commit -qm "kit markers" >/dev/null
  ck "TARGET-ADOPTED a clone that carries the kit" 2 "$(fx_run_t "$r" prepush adopted 0)" "adopted target: run the target's own gates."
  for _p in "$r" "$_tc"; do ! grep -qF "$_p" "$_fx/last.log" || { echo "selftest FAIL: TARGET-ADOPTED the refusal names a path in the target"; st=1; }; done
  # (−) TARGET-BAD — a relative path and a non-repo are refused BEFORE detection runs.
  rm -f "$_fx/stub-calls"; mkdir -p "$_fx/notrepo"
  ck "TARGET-BAD a relative --target" 2 "$(fx_run_t relative/path prepush "contributor definite" 1)" "RL-TARGET: "
  ck "TARGET-BAD a directory that is not a repo" 2 "$(fx_run_t "$_fx/notrepo" prepush "contributor definite" 1)" "RL-TARGET: "
  [ "$(_stub_count)" = 0 ] || { echo "selftest FAIL: TARGET-BAD kit_mode ran for a refused target"; st=1; }
  # (+/−) TARGET-FORK — the base is read from the WRITE remote: a fork-shaped clone (base only under refs/remotes/upstream).
  r=$(fx_tgt tgtfork src/app.js); _b=$(git -C "$r" rev-parse main)
  git -C "$r" remote add upstream https://example.invalid/up/r.git
  git -C "$r" update-ref refs/remotes/upstream/main "$_b"; git -C "$r" branch -D main >/dev/null 2>&1 || true
  _stub_remote=upstream
  ck "TARGET-FORK the base resolves from refs/remotes/upstream (the write remote)" 0 "$(fx_run_t "$r" pr "contributor definite" 1)" "$RL_NOTRUN"
  _stub_remote=origin
  ck "TARGET-FORK control: the same clone with write remote origin has no base" 2 "$(fx_run_t "$r" pr "contributor definite" 1)" RL-NO-BASE
  # (−) TARGET-BASE-LOCAL (errata E2) — a supplied base under --target comes only from refs/remotes/<write remote>/*. Here `main` exists
  #     ONLY as the local branch refs/heads/main (fx_tgt's), nothing under refs/remotes/origin: it must refuse, not resolve the local branch.
  r=$(fx_tgt tgtbaselocal src/app.js)
  ck "TARGET-BASE-LOCAL precondition: refs/heads/main present" "present" "$(git -C "$r" show-ref --verify --quiet refs/heads/main 2>/dev/null && echo present || echo gone)"
  ck "TARGET-BASE-LOCAL precondition: no refs/remotes/origin/main" "gone" "$(git -C "$r" show-ref --verify --quiet refs/remotes/origin/main 2>/dev/null && echo present || echo gone)"
  ck "TARGET-BASE-LOCAL a supplied base that is only a local branch is refused under --target" 2 "$(fx_run_t "$r" pr "contributor definite" 1 main)" RL-NO-BASE
  # (−) TARGET-BASE-TRUNK (SWAS-1297 R1) — in contributor mode a supplied base is only the write remote's trunk as an exact ref: another remote branch and a
  #     40-hex sha are refused, the trunk (bare or full ref) resolves. Kills a rl_base that lets any refs/remotes/<r>/* or a sha through under contributor.
  r=$(fx_tgt_rt tgtbasetrunk src/app.js); _bm=$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" rev-parse main)
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" update-ref refs/remotes/origin/other "$_bm"
  ck "TARGET-BASE-TRUNK precondition: refs/remotes/origin/other present" "present" "$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" show-ref --verify --quiet refs/remotes/origin/other 2>/dev/null && echo present || echo gone)"
  ck "TARGET-BASE-TRUNK a contributor head with a non-trunk remote branch as --base-ref" 2 "$(fx_run_t "$r" pr "contributor definite" 1 refs/remotes/origin/other)" RL-NO-BASE
  ck "TARGET-BASE-TRUNK a contributor head with a 40-hex --base-ref" 2 "$(fx_run_t "$r" pr "contributor definite" 1 "$_bm")" RL-NO-BASE
  ck "TARGET-BASE-TRUNK control: the full trunk ref resolves" 0 "$(fx_run_t "$r" pr "contributor definite" 1 refs/remotes/origin/main)" "$RL_NOTRUN"
  # TARGET-BASE-DEVELOP — the trunk is whatever the write remote's HEAD symref names, not main: with origin/HEAD -> origin/develop, `develop` (bare or full
  # ref) is the base and `main` (which also exists as refs/remotes/origin/main) is refused. Kills a rl_base that hardcodes main/master.
  r=$(fx_tgt_rt tgtbasedev src/app.js); _bm=$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" rev-parse main)
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" update-ref refs/remotes/origin/develop "$_bm"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
  ck "TARGET-BASE-DEVELOP precondition: origin/HEAD names origin/develop" "refs/remotes/origin/develop" "$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$r" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null)"
  ck "TARGET-BASE-DEVELOP --base-ref develop is the trunk and passes" 0 "$(fx_run_t "$r" pr "contributor definite" 1 develop)" "$RL_NOTRUN"
  ck "TARGET-BASE-DEVELOP --base-ref refs/remotes/origin/develop passes" 0 "$(fx_run_t "$r" pr "contributor definite" 1 refs/remotes/origin/develop)" "$RL_NOTRUN"
  ck "TARGET-BASE-DEVELOP --base-ref main is not the trunk: refused" 2 "$(fx_run_t "$r" pr "contributor definite" 1 main)" RL-NO-BASE
  # (−) TARGET-NOREMOTE — the remote finder fails: union, its recovery line is printed, and there is no base to read.
  r=$(fx_tgt tgtnorem src/app.js); _stub_remote_rc=1
  ck "TARGET-NOREMOTE a failed remote read grades union and refuses with no base" 2 "$(fx_run_t "$r" pr "contributor definite" 1)" RL-NO-BASE
  grep -qF "recovery line" "$_fx/last.log" || { echo "selftest FAIL: TARGET-NOREMOTE the recovery line was not printed"; st=1; }
  grep -qF "mode: union" "$_fx/last.log" || { echo "selftest FAIL: TARGET-NOREMOTE the mode is not union"; st=1; }
  _stub_remote_rc=0
  # (−) TARGET-NOBASE — no base in contributor mode is a refusal, never a not-run rc 0 on a change-set the gate never saw.
  r=$(fx_tgt tgtnobase src/app.js); fx_strip_base "$r"
  ck "TARGET-NOBASE contributor mode with no base is refused" 2 "$(fx_run_t "$r" prepush "contributor definite" 1 -)" RL-NO-BASE
  # (+) NOTARGET-NO-MODE — without --target the detection is never called (and the forge-never-read cell above still stands).
  rm -f "$_fx/stub-calls"; r=$(fx_full notarget)
  ck "NOTARGET a plain run is unchanged" 0 "$(fx_run "$r" prepush)" "structural pass"
  [ "$(_stub_count)" = 0 ] || { echo "selftest FAIL: NOTARGET kit_mode ran without --target"; st=1; }

  # ── SWAS-1297 (P4b-1) — THE CONTRIBUTOR RECORD LEGS, BOUND BY SHA256 (plan Task C; errata PE1, PE3). Fixtures are throwaway clones under $_fx whose records dir lives at
  # $_pb_root (the stubbed home and URL above). Rule 9's child (ceremony-binding --print-bound-design) runs its own mode detection, which a selftest cannot stub across a
  # process, so RL_BOUND_FN is reassigned in-process to a stub (the KIT_MODE_FN precedent); the real child is graded by ceremony-binding's own selftest (CBP4B-K06).
  _pb_root="$_fx/home/.sparkwright/repos/example.invalid/team/r"
  _bound_rc=0; _bound_line=""; _pbv_plan=""; _pbv_rev=""; _pb=""; _pb_c=""; _cp_count="$_fx/cp-count"
  _rl_stub_bound() { [ "$_bound_rc" = 0 ] || return "$_bound_rc"; printf '%s\n' "$_bound_line"; }
  # a stub that PRINTS a design and still refuses: the gate must read the rc, never the output alone
  _rl_stub_bound_bad() { printf '%s\n' "$_bound_line"; return 2; }
  # counts only copies of a PLAN or REVIEW candidate: the bound design's copy (rule 9 and rule 6's list, PE6) is a legitimate lookup that runs whatever the trailers say
  _rl_count_cp() {
    case "$1" in
      */plans/*|*/reviews/*) printf 'x\n' >> "$_cp_count" ;;
    esac
    cp -P -- "$1" "$2"
  }
  RL_BOUND_FN=_rl_stub_bound
  # fx_p4b_open <name> <path> [noagents] — a contributor clone (fx_tgt_rt) and an empty 0700 records dir; sets _pb (the clone) and _pb_c (the change commit the review will cite).
  # noagents removes agents/ from the base AND the head, so rule 10 can only be read from the kit.
  # _p4b_git: every fixture git call of the P4b cells ignores the real global and system git config (SWAS-1297 S7).
  _p4b_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git "$@"; }
  fx_p4b_open() {
    _pb=$(fx_tgt_rt "$1" "$2")
    if [ "${3:-}" = noagents ]; then
      _p4b_git -C "$_pb" checkout -q main && _p4b_git -C "$_pb" rm -rq agents && _p4b_git -C "$_pb" commit -qm "no agents" >/dev/null
      _p4b_git -C "$_pb" update-ref refs/remotes/origin/main "$(_p4b_git -C "$_pb" rev-parse main)"
      _p4b_git -C "$_pb" checkout -q feat/x && _p4b_git -C "$_pb" rebase -q main >/dev/null 2>&1
    fi
    _pb_c=$(_p4b_git -C "$_pb" rev-parse HEAD)
    rm -rf "${_fx:?}/home"; rm -f "$_cp_count"
    mkdir -p "$_pb_root/records/plans" "$_pb_root/records/reviews" "$_pb_root/records/design"; chmod 700 "$_pb_root"
    _pbv_plan=""; _pbv_rev=""; _bound_rc=0; _bound_line=""
  }
  fx_p4b_plan() { fx_plan "$_pb" "$_pb_root/records/plans/p.md"; }
  # fx_p4b_review [cited commit] — a well-formed review naming the change commit (or <cited>) as its one APPROVE round
  # Its controls table lists BOTH controls the fixture design promises (PE6), each resolved to a line of conformance/probe.sh; <controls> overrides the table.
  fx_p4b_review() {
    _pb_ctl='| the grader refuses an unattested approval | `conformance/probe.sh::test_review_lane_grades` |
| a second promised control | `conformance/probe.sh::test_review_lane_grades` |'
    fx_record "$_pb_root/records/reviews/r.md" builder reviewer "${1:-$_pb_c}" APPROVE '' "${2-$_pb_ctl}"
  }
  # fx_p4b_design [full|nocoexist] — the Lens review section COPIED OUT OF the shipped skill, as fx_design does
  fx_p4b_design() {
    { printf '# fixture design\n\n'; awk '/^## /{ i = ($0 ~ /^## Lens review/) } i' "$DIR/skills/design/SKILL.md"
      printf '\n## Design-promised controls\n| control | expected discharge |\n|---|---|\n'
      printf '| the grader refuses an unattested approval | a test |\n| a second promised control | a test |\n'
    } > "$_pb_root/records/design/d.md"
    if [ "${1:-full}" = nocoexist ]; then
      grep -v -e '| Team coexistence |' "$_pb_root/records/design/d.md" > "$_fx/d.tmp"; cat "$_fx/d.tmp" > "$_pb_root/records/design/d.md"
    fi
  }
  # fx_p4b_seal [class] — hash what is in the records dir and commit an empty head that carries the two hash trailers (or _pbv_plan / _pbv_rev when set); sets _bound_line
  fx_p4b_seal() {
    _pb_hp=$(kit_sha256 "$_pb_root/records/plans/p.md" 2>/dev/null) || _pb_hp=""
    _pb_hr=$(kit_sha256 "$_pb_root/records/reviews/r.md" 2>/dev/null) || _pb_hr=""
    _pb_hd=$(kit_sha256 "$_pb_root/records/design/d.md" 2>/dev/null) || _pb_hd=""
    _bound_line="sha256:$_pb_hd design/d.md"
    _p4b_git -C "$_pb" commit -q --allow-empty -m "records

Kit-Row: FIXTURE
Kit-Class: ${1:-control-plane}
Kit-Plan: ${_pbv_plan:-sha256:$_pb_hp}
Kit-Review: ${_pbv_rev:-sha256:$_pb_hr}" >/dev/null
  }
  fx_p4b_all() { fx_p4b_open "$1" "$2" "${4:-}"; fx_p4b_plan; fx_p4b_review; fx_p4b_design; fx_p4b_seal "${3:-control-plane}"; }
  fx_p4b_run() { fx_run_t "$_pb" prepush "${1:-contributor definite}" "${2:-1}"; }
  _p4b_nolog() { ! grep -qF "$1" "$_fx/last.log" || { echo "selftest FAIL: $2"; sed 's/^/    | /' "$_fx/last.log"; st=1; }; }
  _p4b_inlog() { grep -qF "$1" "$_fx/last.log" || { echo "selftest FAIL: $2"; sed 's/^/    | /' "$_fx/last.log"; st=1; }; }

  # (+) RLP4B-C01 — a control-plane head: plan and review by hash, the bound design's lens table from the records dir; every pass line is labelled.
  fx_p4b_all p4bc01 .github/workflows/ci.yml
  ck "RLP4B-C01-green a control-plane contributor head passes with the records bound by sha256" 0 "$(fx_p4b_run)" "(attested, local)"
  _p4b_inlog "rule 9 (design lens table) — design/d.md carries the thirteen lens names" "RLP4B-C01 rule 9 did not run on the bound design"
  _p4b_inlog "review sha256:$_pb_hr matched on a fresh copy and graded (attested, local)" "RLP4B-C01 the review's pass line is not labelled"
  _p4b_nolog "not run" "RLP4B-C01 a leg printed not-run on a control-plane head"
  # (+) RLP4B-C02 — an ORDINARY head that carries both hashes is graded (rules 2-7, 10); rule 9 says no design GO is owed.
  fx_p4b_all p4bc02 src/app.js ordinary
  ck "RLP4B-C02-ordinary-carried an ordinary head carrying both hashes is graded" 0 "$(fx_p4b_run)" "(attested, local)"
  _p4b_inlog "review sha256:$_pb_hr matched on a fresh copy and graded" "RLP4B-C02 the carried review was not graded"
  _p4b_inlog "rule 9 (design lens table) not run (contributor mode: no design GO is owed on an ordinary head)" "RLP4B-C02 rule 9 must say no design GO is owed"
  # (+) RLP4B-C03 — the target has no agents/ (base or head): rule 10 reads KIT_ROOT's vocabulary and passes. Kills the mutant that reads the target's agents/.
  fx_p4b_all p4bc03 .github/workflows/ci.yml control-plane noagents
  ck "RLP4B-C03-vocab-kit-root precondition: the target has no agents/" "gone" "$([ -e "$_pb/agents" ] && echo present || echo gone)"
  ck "RLP4B-C03-vocab-kit-root the target has no agents/: rule 10 reads KIT_ROOT and passes" 0 "$(fx_p4b_run)" "(attested, local)"
  # (−) RLP4B-N01 — no review file hashes to the value: refused, the hash is named.
  fx_p4b_all p4bn01 .github/workflows/ci.yml; rm -f "$_pb_root/records/reviews/r.md"
  ck "RLP4B-N01-zero no review file hashes to the value" 2 "$(fx_p4b_run)" RL-RECORD-MISSING
  _p4b_inlog "$_pb_hr" "RLP4B-N01 the refusal must name the hash"
  # (−) RLP4B-N02 — two review files with the same bytes: refused, both are named.
  fx_p4b_all p4bn02 .github/workflows/ci.yml; cp "$_pb_root/records/reviews/r.md" "$_pb_root/records/reviews/r2.md"
  ck "RLP4B-N02-duplicate two review files with the same bytes" 2 "$(fx_p4b_run)" RL-RECORD-LOOKUP
  _p4b_inlog "r.md, r2.md" "RLP4B-N02 the refusal must name both files"
  # (−) RLP4B-N03 — a review whose Rounds cite a commit already in the base (another change's): RL-ROUND-OUTSIDE.
  fx_p4b_open p4bn03 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review "$(_p4b_git -C "$_pb" rev-parse main)"; fx_p4b_design; fx_p4b_seal
  ck "RLP4B-N03-foreign-review a review citing a commit outside this change" 2 "$(fx_p4b_run)" RL-ROUND-OUTSIDE
  # (−) RLP4B-N04 — a review one byte over the 16384 bound is skipped by the lookup, so nothing matches.
  fx_p4b_open p4bn04 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design
  awk -v n="$RL_MAX_RECORD_BYTES" 'BEGIN{for(i=0;i<n;i++) printf "x"; printf "\n"}' >> "$_pb_root/records/reviews/r.md"
  [ "$(wc -c < "$_pb_root/records/reviews/r.md" | tr -d ' ')" -gt "$RL_MAX_RECORD_BYTES" ] || { echo "selftest FAIL: RLP4B-N04 the oversize fixture is not over $RL_MAX_RECORD_BYTES bytes"; st=1; }
  fx_p4b_seal
  ck "RLP4B-N04-oversize a review over the size bound is no match" 2 "$(fx_p4b_run)" RL-RECORD-MISSING
  # (−) RLP4B-N05 — the bound design lacks the Team coexistence row: RL-DESIGN-LENS-MISSING.
  fx_p4b_open p4bn05 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design nocoexist; fx_p4b_seal
  ck "RLP4B-N05-lens the bound design without the Team coexistence row" 2 "$(fx_p4b_run)" RL-DESIGN-LENS-MISSING
  _p4b_inlog "Team coexistence" "RLP4B-N05 the refusal must name the missing lens"
  # (−) RLP4B-N06 — a tree path in a contributor head's Kit-Review (and Kit-Plan) is refused before any lookup.
  fx_p4b_open p4bn06 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design; _pbv_rev="docs/reviews/x.md"; fx_p4b_seal
  ck "RLP4B-N06-tree-path Kit-Review as a tree path in contributor mode" 2 "$(fx_p4b_run)" RL-PATH-CONTRIB
  fx_p4b_open p4bn06b .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design; _pbv_plan="docs/plans/x.md"; fx_p4b_seal
  ck "RLP4B-N06b-tree-path Kit-Plan as a tree path in contributor mode" 2 "$(fx_p4b_run)" RL-PATH-CONTRIB
  # (−) RLP4B-N07 — union (offline or odd answer) and a CONTROL-PLANE or SENSITIVE head: CONTRIB-MODE-UNVERIFIED, whatever the trailers say (PE1).
  fx_p4b_all p4bn07a .github/workflows/ci.yml
  ck "RLP4B-N07a-union-cp union and a control-plane head" 2 "$(fx_p4b_run local 4)" CONTRIB-MODE-UNVERIFIED
  _p4b_nolog "(attested, local)" "RLP4B-N07a a union refusal carries a pass label"
  fx_p4b_all p4bn07b auth/login.js sensitive
  ck "RLP4B-N07b-union-sensitive union and a sensitive head" 2 "$(fx_p4b_run local 4)" CONTRIB-MODE-UNVERIFIED
  ck "RLP4B-N07c-union-unverified an unverified answer and a control-plane head" 2 "$(fx_p4b_run "contributor unverified fetch" 3)" CONTRIB-MODE-UNVERIFIED
  # (−) RLP4B-N08 — union and an ORDINARY head carrying hash trailers: P4a-1's union legs run as built (PE1: ordinary union keeps them); the hash value is no tree
  #     path, so the adopted path check refuses it. It is never a pass and never carries the contributor label.
  fx_p4b_all p4bn08 src/app.js ordinary
  ck "RLP4B-N08-union-ordinary-hash union, an ordinary head with hash trailers: never a pass" 2 "$(fx_p4b_run local 4)" "RL-PATH: "
  _p4b_nolog "(attested, local)" "RLP4B-N08 a union verdict carries the contributor label"
  # (−) RLP4B-N09 — a plan under 200 bytes.
  fx_p4b_open p4bn09 .github/workflows/ci.yml; printf '%0150d' 0 > "$_pb_root/records/plans/p.md"; fx_p4b_review; fx_p4b_design; fx_p4b_seal
  ck "RLP4B-N09-plan-stub a 150-byte plan" 2 "$(fx_p4b_run)" RL-PLAN-STUB
  # (−) RLP4B-N10 — a malformed value (upper-case hex) is refused BEFORE any lookup: a counting stub on KIT_COPY_FN is never called. The control: a green head calls it.
  fx_p4b_open p4bn10 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design
  _pbv_plan="sha256:$(printf '%064d' 0 | tr 0 A)"; _pbv_rev="$_pbv_plan"; fx_p4b_seal
  KIT_COPY_FN=_rl_count_cp; : > "$_cp_count"
  ck "RLP4B-N10-malformed an upper-case hash is refused before any lookup" 2 "$(fx_p4b_run)" RL-HASH-MALFORMED
  [ ! -s "$_cp_count" ] || { echo "selftest FAIL: RLP4B-N10 the lookup ran for a malformed value ($(wc -l < "$_cp_count" | tr -d ' ') copies)"; st=1; }
  fx_p4b_all p4bn10c .github/workflows/ci.yml; : > "$_cp_count"
  ck "RLP4B-N10-control the same seam is live on a well-formed head" 0 "$(fx_p4b_run)" "(attested, local)"
  [ -s "$_cp_count" ] || { echo "selftest FAIL: RLP4B-N10 control: the copy seam was never called, so the counting stub proves nothing"; st=1; }
  KIT_COPY_FN=_p4b_cp
  # (−) RLP4B-N11 — the bound-design child refuses (rc 2) while printing a design: refused, never read from its output.
  fx_p4b_all p4bn11 .github/workflows/ci.yml
  RL_BOUND_FN=_rl_stub_bound_bad
  ck "RLP4B-N11-unbound a child that prints a design and exits nonzero" 2 "$(fx_p4b_run)" RL-DESIGN-UNBOUND
  RL_BOUND_FN=_rl_stub_bound; _bound_rc=3
  ck "RLP4B-N11b-unbound a child that refuses" 2 "$(fx_p4b_run)" RL-DESIGN-UNBOUND
  _bound_rc=0; _bound_line="not a basis value"
  ck "RLP4B-N11c-unbound a child that prints a value of the wrong shape" 2 "$(fx_p4b_run)" RL-DESIGN-UNBOUND
  # (−) RLP4B-N12 — the bound design is edited after the GO: re-resolved by hash with this gate's own copy, so it no longer matches.
  fx_p4b_all p4bn12 .github/workflows/ci.yml; printf 'one more line\n' >> "$_pb_root/records/design/d.md"
  ck "RLP4B-N12-design-edited the bound design edited after the GO" 2 "$(fx_p4b_run)" RL-DESIGN-UNBOUND
  # (−) RLP4B-N13 — no records dir for the key: refused, naming the rule and no path.
  fx_p4b_all p4bn13 .github/workflows/ci.yml; rm -rf "${_fx:?}/home"
  ck "RLP4B-N13-no-records no records dir for the repo's key" 2 "$(fx_p4b_run)" RL-RECORDS-DIR
  ! grep -F RL-RECORDS-DIR "$_fx/last.log" | grep -qF "$_fx" || { echo "selftest FAIL: RLP4B-N13 the refusal line names a path"; st=1; }
  # (−) RLP4B-N15 (PE6) — the review drops ONE control the bound design promised (its own table is still all-resolved): refused, naming the control. A mutant that reads the
  #     list from the review's table only passes this head, so this cell kills it. The control cell (both rows) is RLP4B-C01.
  fx_p4b_open p4bn15 .github/workflows/ci.yml; fx_p4b_plan
  fx_p4b_review "$_pb_c" '| the grader refuses an unattested approval | `conformance/probe.sh::test_review_lane_grades` |'
  fx_p4b_design; fx_p4b_seal
  ck "RLP4B-N15-control-omitted a review that omits a control the bound design promised" 2 "$(fx_p4b_run)" RL-CONTROL-OMITTED
  _p4b_inlog "a second promised control" "RLP4B-N15 the refusal must name the omitted control"
  # (−) RLP4B-N14 — Kit-Plan naming a file that exists only under reviews/: the lookup is per directory, so no plan matches.
  fx_p4b_open p4bn14 .github/workflows/ci.yml; fx_p4b_plan; fx_p4b_review; fx_p4b_design
  _pbv_plan="sha256:$(kit_sha256 "$_pb_root/records/reviews/r.md")"; fx_p4b_seal
  ck "RLP4B-N14-wrong-dir a plan hash that names a review file" 2 "$(fx_p4b_run)" RL-RECORD-MISSING
  # (+/−) RLP4B-K01 — the retired token appears on no code line of this script (comments are not code), and no cell's output above carried it.
  _k01=$(grep -v '^[[:space:]]*#' "$0" | grep -cF "$_p4b_tok" || true)
  ck "RLP4B-K01-no-p4b-token the retired blanket-refusal token is on no code line of the script" "0" "$_k01"
  # (+) RLP4B-K02 — an ordinary head with neither trailer prints the P9 not-run line, rc 0, and says the rc grades nothing.
  r=$(fx_tgt_rt p4bk02 src/app.js)
  ck "RLP4B-K02-ordinary-p9 an ordinary head with no trailers" 0 "$(fx_run_t "$r" prepush "contributor definite" 1)" "(contributor mode: the size ceiling reads the team tracker; P9)"
  _p4b_inlog "the legs above did not run, so this rc 0 grades nothing about them" "RLP4B-K02 the not-run rc must say it grades nothing"
  _p4b_nolog "(attested, local)" "RLP4B-K02 a not-run verdict carries the pass label"
  # (+) RLP4B-C05 — adopted mode on the kit's OWN checkout (the one adopted target the entry lets through) never takes the contributor arm: rc 0 and RL_CONTRIB=0.
  #     Kills the mutant `[ "$G_MODE" = contributor ] || [ "$G_MODE" = adopted ]` at RL_CONTRIB. In-process, stubbed mode (KIT_MODE_FN via _stub_line/_stub_rc), a subshell.
  #     RL_CONTRIB starts at 9 so an entry that returns before assigning it also fails the cell.
  _c05=$( _stub_line=adopted; _stub_rc=0; _stub_remote=origin; _stub_remote_rc=0
    _rl_target=$(cd -P -- "$DIR" && pwd -P); RL_CONTRIB=9
    _c05_rc=0; rl_target_entry >/dev/null 2>&1 || _c05_rc=$?
    printf '%s:%s' "$_c05_rc" "$RL_CONTRIB" )
  ck "RLP4B-C05-adopted-self adopted mode on the kit's own checkout: the entry returns 0 and RL_CONTRIB stays 0 (rc:flag)" "0:0" "$_c05"

  # ── SWAS-1270 (P6a) — THE DECLARING-COMMIT RESOLVER, review-lane's side (design §5 R1b, R10; errata E1 cell RA). review-lane reads Kit-Plan and Kit-Review through
  # ONE derivation, loop-state's `--declaring` arm; the child runs its own mode detection, which a selftest cannot stub across a process, so RL_DECL_FN is
  # reassigned in-process (the RL_BOUND_FN precedent) to stand in for it: _rl_stub_decl_p1 answers the head's first parent (what the resolver answers for a forge
  # sync merge over a declared P1), _rl_stub_decl_head answers the head (the resolver off). Both count their calls. The real arm is graded by loop-state's own
  # selftest (R1a, R5, RB). Fixture: a contributor clone sealed with both hashes (fx_p4b_all), then the trunk moves and the FORGE merges it in (a merge head with no trailers).
  _decl_calls="$_fx/decl-calls"
  _rl_stub_decl_p1() { printf 'x\n' >> "$_decl_calls"; git -C "$RL_REPO" rev-parse "$1^1"; }
  _rl_stub_decl_head() { printf 'x\n' >> "$_decl_calls"; printf '%s\n' "$1"; }
  _decl_count() { if [ -f "$_decl_calls" ]; then wc -l < "$_decl_calls" | tr -d ' '; else printf '0'; fi; }
  # fx_rs_sync <repo> <trunk ref to move> — advance the trunk by one commit (same tree) and merge it into the checked-out head as the forge, with no trailers on the merge
  fx_rs_sync() {
    _rs_t=$(_p4b_git -C "$1" commit-tree "$(_p4b_git -C "$1" rev-parse 'main^{tree}')" -p main -m trunk-moved)
    _p4b_git -C "$1" update-ref "$2" "$_rs_t"
    env GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      git -C "$1" merge -q --no-ff -m "Merge branch main" "$_rs_t" >/dev/null 2>&1 || echo "selftest FAIL: R1b fixture — the forge merge could not be made"
  }
  # (+) R1b / R10b — a forge sync merge over a declared P1: Kit-Plan and Kit-Review are read at P1 and the record legs pass. Mutant: the trailers are read at the head.
  fx_p4b_all rsr1b .github/workflows/ci.yml; fx_rs_sync "$_pb" refs/remotes/origin/main
  _p4b_ph=$(_p4b_git -C "$_pb" rev-parse HEAD); _p4b_pp=$(_p4b_git -C "$_pb" rev-parse "HEAD^1")
  ck "R1b precondition: the head is a two-parent merge whose first parent carries the seal" "2" "$(_p4b_git -C "$_pb" rev-list --parents -n 1 "$_p4b_ph" | awk '{print NF - 1}')"
  RL_DECL_FN=_rl_stub_decl_head; rm -f "$_decl_calls"
  ck "R1b-control the sync-merge head read AT the head (resolver answers the head) is refused for its trailers" 2 "$(fx_p4b_run)" RL-TRAILER
  RL_DECL_FN=_rl_stub_decl_p1; rm -f "$_decl_calls"
  ck "R1b a forge sync merge over a declared P1 passes, the records read at P1" 0 "$(fx_p4b_run)" "(attested, local)"
  _p4b_inlog "declaration read from $_p4b_pp (clean trunk sync merge)" "R1b the verdict must say where the declaration was read"
  _p4b_inlog "grading head $_p4b_ph" "R1b the head graded is still the merge head"
  [ "$(_decl_count)" -ge 1 ] || { echo "selftest FAIL: R1b the resolver seam was never called under contributor mode"; st=1; }
  # R1b-FAKE (SWAS-1270, P6a review) — the REAL rl_declaring_sha against a FAKE kit dir whose conformance/loop-state.sh is written below, run in a subshell with
  # TGT, RL_REPO, G_REMOTE (origin), _rl_base_ref (set by the --base-ref parse, the dispatch above) and DIR pointed there. (a) 40 hex that is no commit here -> the head.
  # (b) a real commit that is NOT an ancestor of the head (an orphan) -> the head; the positive control (the head's first parent) is answered as given, so (b)
  # is not vacuous. (c) the child's arguments: --trunk <bare name> from `origin/main` and from `refs/remotes/origin/main`, none from an empty base ref.
  # Mutants: (a) drop the cat-file check; (b) drop the ancestor check; (c) pass the --base-ref value through unstripped, or always pass --trunk.
  _rs_fk="$_fx/rs-fakekit"; mkdir -p "$_rs_fk/conformance"; _rs_af="$_fx/rs-args"
  _rs_real() {   # $1 = head, $2 = the --base-ref value
    ( TGT="$_pb"; RL_REPO="$_pb"; G_REMOTE=origin; _rl_base_ref="$2"; DIR="$_rs_fk"; rl_declaring_sha "$1" 2>/dev/null ) || printf '<rc>'
  }
  _rs_has() {
    _rs_args=" $(cat "$_rs_af" 2>/dev/null) "
    case "$_rs_args" in
      *" $1 "*) printf 1 ;;
      *) printf 0 ;;
    esac
  }
  printf 'echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$_rs_fk/conformance/loop-state.sh"
  ck "R1b-FAKE-a a resolver answering 40 hex that is no commit here -> the head" "$_p4b_ph" "$(_rs_real "$_p4b_ph" "")"
  _rs_orph=$(_p4b_git -C "$_pb" commit-tree "$(_p4b_git -C "$_pb" rev-parse "$_p4b_ph^{tree}")" -m orphan)
  ck "R1b-FAKE-b precondition: the orphan commit was made" 1 "$([ -n "$_rs_orph" ] && printf 1 || printf 0)"
  printf 'echo %s\n' "$_rs_orph" > "$_rs_fk/conformance/loop-state.sh"
  ck "R1b-FAKE-b a commit that is not an ancestor of the head -> the head" "$_p4b_ph" "$(_rs_real "$_p4b_ph" "")"
  printf 'echo %s\n' "$_p4b_pp" > "$_rs_fk/conformance/loop-state.sh"
  ck "R1b-FAKE-b control: the head's first parent (an ancestor) is answered as given" "$_p4b_pp" "$(_rs_real "$_p4b_ph" "")"
  printf 'echo "$*" > "%s"\necho %s\n' "$_rs_af" "$_p4b_ph" > "$_rs_fk/conformance/loop-state.sh"
  for _rs_b in origin/main refs/remotes/origin/main; do
    rm -f "$_rs_af"; _rs_real "$_p4b_ph" "$_rs_b" >/dev/null
    ck "R1b-FAKE-c base ref '$_rs_b' reaches the child as --trunk main" 1 "$(_rs_has '--trunk main')"
    ck "R1b-FAKE-c base ref '$_rs_b': the child gets --target the target" 1 "$(_rs_has "--target $_pb")"
    ck "R1b-FAKE-c base ref '$_rs_b': the child gets --declaring the head" 1 "$(_rs_has "--declaring $_p4b_ph")"
  done
  rm -f "$_rs_af"; _rs_real "$_p4b_ph" "" >/dev/null
  ck "R1b-FAKE-c an empty base ref: the child was run" 1 "$(_rs_has "--declaring $_p4b_ph")"
  ck "R1b-FAKE-c an empty base ref: no --trunk" 0 "$(_rs_has '--trunk')"
  # (−) RA (review-lane) — adopted/union never reach the resolver: union (an offline answer) grades the head and its trailers, and the seam is never called.
  RL_DECL_FN=_rl_stub_decl_p1; rm -f "$_decl_calls"
  ck "RA-union the same head in union mode is refused as today (the resolver is not called)" 2 "$(fx_p4b_run local 4)" CONTRIB-MODE-UNVERIFIED
  _p4b_nolog "declaration read from" "RA-union a union run named a declaring commit"
  [ "$(_decl_count)" = 0 ] || { echo "selftest FAIL: RA-union the resolver seam was called outside contributor mode"; st=1; }
  # (−) RA (review-lane) — no --target: a forge sync merge over a declared head reds on the missing trailers, as today, and the seam is never called.
  r=$(fx_full rsra)
  _rs_t=$(_p4b_git -C "$r" commit-tree "$(_p4b_git -C "$r" rev-parse 'main^{tree}')" -p main -m trunk-moved)
  _p4b_git -C "$r" update-ref refs/heads/main "$_rs_t"
  env GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git -C "$r" merge -q --no-ff -m "Merge branch main" "$_rs_t" >/dev/null 2>&1 || echo "selftest FAIL: RA fixture — the forge merge could not be made"
  RL_DECL_FN=_rl_stub_decl_p1; rm -f "$_decl_calls"
  ck "RA no --target: a forge sync merge over a declared head reds on the missing trailers, as today" 2 "$(fx_run "$r" prepush)" RL-TRAILER
  _p4b_nolog "declaration read from" "RA no --target: a declaring commit was named"
  [ "$(_decl_count)" = 0 ] || { echo "selftest FAIL: RA no --target: the resolver seam was called"; st=1; }
  RL_DECL_FN=rl_declaring_sha
  RL_BOUND_FN=rl_bound_design
  # shellcheck disable=SC2034 # KIT_COPY_FN is read by the sourced kit-mode-lib.sh (the copy seam)
  KIT_COPY_FN=_p4b_cp; _pbv_plan=""; _pbv_rev=""

  # ── THE STRUCK MODE IS STILL AN ASSERTION. `--stamp` was removed by `D-240904-2`, and the failure to
  # guard against is not that it stops working — it is that it silently starts DOING NOTHING while
  # exiting 0, which is exactly how the arm behaved for one commit before it was deleted. A stale
  # script, a copied runbook line or an operator's muscle memory must get a LOUD refusal, so the
  # dispatch must reject the flag rather than ignore it.
  if sh "$0" --stamp >/dev/null 2>&1; then
    echo "selftest FAIL: --stamp still SUCCEEDS; the struck mode must be refused, not silently accepted"; st=1
  else
    echo "OK: --stamp is refused with a usage error (struck by D-240904-2)"
  fi
  # SAST-PARSE-MERGE-TOOL: the dispatch's `--pr` number check (a one-line `case` split for semgrep) refuses a non-number, rc 2.
  _pr_rc=0; _pr_out=$(sh "$0" --pr 12x --head abc 2>&1) || _pr_rc=$?
  if [ "$_pr_rc" = 2 ] && printf '%s' "$_pr_out" | grep -qF 'review-lane: --pr needs a number'; then
    echo "OK: --pr 12x is refused (rc 2, 'review-lane: --pr needs a number')"
  else
    echo "selftest FAIL: --pr 12x rc=$_pr_rc out=[$_pr_out]"; st=1
  fi

  RL_REPO="$_sv_repo"
  rm -rf "$_fx"; trap - EXIT INT TERM
  [ "$st" = 0 ] && { echo "OK: review-lane — record grader load-bearing (structure, containment, dispositions, controls, security; no forge read, no waiting state)"; return 0; }
  echo "review-lane: SELFTEST FAILED"; return 1
}

# --- dispatch ---
_rl_mode=""; _rl_pr=""; _rl_head=""; _rl_base_ref=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)       _rl_mode='pr'; _rl_pr="${2:-}"; shift 2 ;;
    --head)     _rl_head="${2:-}"; shift 2 ;;
    --base-ref) _rl_base_ref="${2:-}"; shift 2 ;;
    --pre-push) _rl_mode=prepush; shift ;;
    --target)
      _rl_target_n=$((_rl_target_n + 1))
      if [ "$_rl_target_n" -gt 1 ]; then echo "review-lane: --target may be given once" >&2; exit 2; fi
      if [ "$#" -lt 2 ] || [ -z "$2" ]; then echo "review-lane: --target needs an absolute path" >&2; exit 2; fi
      _rl_target="$2"; shift 2 ;;
    # `--stamp` IS GONE (`D-240904-2`) and is deliberately NOT accepted as a no-op: an operator or a
    # stale script that still passes it gets the usage error and reads why, rather than a silent
    # success that leaves them believing they produced something the gate wants.
    --selftest) _rl_mode=selftest; shift ;;
    *) echo "usage: review-lane.sh --pr <n> --head <sha> [--base-ref <ref>] | --pre-push | --selftest   (--stamp was removed by D-240904-2: the reviewer types nothing — a plain non-author Approve on the graded head is the attestation, and since REVIEW-LANE-WAITING-IS-GREEN the forge enforces it, not this script)" >&2; exit 2 ;;
  esac
done

# rl_enter — under --target only: validate the target and detect the mode ONCE, after the arguments are validated.
rl_enter() {
  [ -n "$_rl_target" ] || return 0
  _re=0; rl_target_entry || _re=$?
  if [ "$_re" = 0 ]; then return 0; fi
  echo "review-lane => rc=$_re (0 pass/N-A · 2 anomaly/refusal)"
  exit "$_re"
}

case "$_rl_mode" in
  selftest)
    [ -z "$_rl_target" ] || { echo "review-lane: --target does not apply to --selftest" >&2; exit 2; }
    selftest ;;
  pr)
    case "$_rl_pr" in
      ''|*[!0-9]*) echo "review-lane: --pr needs a number" >&2; exit 2 ;;
    esac
    [ -n "$_rl_head" ] || { echo "review-lane: --pr requires --head <sha>" >&2; exit 2; }
    rl_enter
    _rc=0; rl_run || _rc=$?
    echo "review-lane => rc=$_rc (0 pass/N-A · 2 anomaly/refusal)"
    exit "$_rc" ;;
  prepush)
    rl_enter
    _rc=0; rl_run || _rc=$?
    echo "review-lane => rc=$_rc (0 pass/N-A · 2 anomaly/refusal)"
    exit "$_rc" ;;
  *) echo "usage: review-lane.sh --pr <n> --head <sha> [--base-ref <ref>] | --pre-push | --selftest" >&2; exit 2 ;;
esac
