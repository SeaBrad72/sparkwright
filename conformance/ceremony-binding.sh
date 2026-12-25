#!/bin/sh
# Why this gate: docs/architecture/2026-07-26-loop-ceremony-binding-design.md
# ceremony-binding.sh — LOOP-CEREMONY-BINDING Slice 1: the DESIGN GATE backstop.
#
# A Sensitive/Control-plane change-set MUST carry a design artifact that (a) is named by a recorded
# `--gate design` GO SCOPED TO THIS CHANGE, (b) is tracked, not a symlink, and real rather than a stub,
# and (c) is touched by the commit that GO approves (or, in the inherited form, a design-only GO at P whose
# blob is identical). Ordinary change-sets are N-A: nothing is required.
#
# ⚠️ TWO ARMS SINCE 2026-08-15 (C8, GOVERNANCE-RECORD-PR-HAS-NO-DESIGN-BASIS). A PURE
# GOVERNANCE-RECORD change — a meta-control panel sitting plus its bookkeeping — has NO design of its
# own and never will: its artifact IS the panel record. Three shipped PRs (#508, #517, #532) answered
# that gate defect with the same workaround — point `basis:` at a design document the commit happens
# to amend and disclose it in the token — which is green-while-dark in slow motion, so the class is
# closed rather than routinised. Such a change now records `--gate governance` with a
# `CB_GOV_GLOB` (default `docs/architecture/*-meta-control-*.md`) basis, and is adjudicated by THE
# SAME CHAIN with exactly TWO deltas: the basis GLOB, and a GOVERNANCE DIFF-SHAPE GUARD requiring the
# change's cumulative file list to be a SUBSET of the enumerated governance set (_gov_path_in_set).
# The pass is therefore earned by a DERIVED property of the diff, never by an author's declaration.
#   * `scripts/promotion-verify.sh` is UNCHANGED BY C8 (SWAS-392 later made `record` require `--basis` for
#     `--gate design`) — `--gate` is free text there (prior art: the inert
#     `gate: design-void`), so the new value costs the record tool nothing.
#   * A record carrying BOTH accepted values is DEFECTIVE by DISQUALIFICATION, never dispatched to
#     one arm by matcher order.
#   * The DESIGN arm is byte-unchanged BY C8. The live defective record `1d9f0afa` (gate: design + a
#     meta-control basis) therefore STAYS defective — closing the gap does not retro-cure the
#     ledger's evidence of it.
#   * A MIXED PR (a governance record plus routed control-plane cures) still needs a design basis for
#     its payload. That is the gate being RIGHT, not a gap: the fix is to split the cures into their
#     own boarded slices. The narrowing was stated to the owner at the design GO.
#
# ⚠️ THIS GATE MAKES NO ORDERING CLAIM. It does NOT check that the design preceded the work. The
# ordering predicate was WITHDRAWN after being defeated five times in three adversarial rounds — see
# design §4.4 for the catalogue, and CEREMONY-ORDERING-PROOF for the boarded successor.
#
# THIS IS THE BACKSTOP, NOT THE CONTROL. The control is the touch point itself — the human's recorded
# GO at the DESIGN GATE. This check cannot create that moment; it can only refuse a merge that skipped
# it. See docs/architecture/2026-07-26-loop-ceremony-binding-design.md §4.0.
#
# ⚠️ EXIT CONTRACT — CHANGED, and it is a BREAKING change for anyone who wired this script into their
# own CI (docs/architecture/2026-07-28-waiting-gates-render-as-red-design.md §8.3, §9.3, §9.6).
# SCOPE: this is the GATE-RUN contract. `--selftest` is NOT part of it — it returns 1 on a genuine
# suite failure, so routing a selftest rc through the check-run colour map would render a broken test
# suite as the friendly amber. Arg-parse errors (missing --scope value, unknown argument, a
# --scope outside the permitted charset, a universal CB_DESIGN_GLOB) are rc 2, correctly: they are
# anomalies, not waits.
#
#     0  PASS, or N-A (change-class 'ordinary' — nothing is required)
#     1  WAITING — reserved for EXACTLY ONE state: no `--gate design` GO record scoped to this change
#        exists yet. A human has not approved yet. That is a normal stage of healthy work, and CI
#        renders it YELLOW (status: in_progress, no conclusion) — still BLOCKING, but not a red ✗.
#     2  ANOMALY — everything else. EVERY scoped GO that exists is DEFECTIVE (artifact missing,
#        untracked, stubbed, symlinked, traversing, or not a design artifact; approver line malformed
#        or too weak; approved-sha absent, malformed, unresolvable, or not touching the artifact;
#        C8: a record carrying BOTH accepted gate values, a governance record whose basis is not a
#        governance artifact, or a governance record whose change-set ESCAPES the governance set —
#        including the case where that set could not be DERIVED, which fails CLOSED because the
#        diff-shape guard is the governance arm's only anti-laundering leg),
#        OR the gate could not evaluate at all (change-class UNDERIVABLE, no --scope supplied, a
#        universal CB_DESIGN_GLOB or CB_GOV_GLOB). Renders RED, because something is broken and a
#        human must fix it.
#        SWAS-1375: a typed design record, or a typed inherited parent, under origin's DESIGN_GO_ACT=comment; an unreadable dial file (rc 2).
#
# ⚠️ EXIT CONTRACT — CHANGED AGAIN (B7 rider, 2026-08-08; the B2-A1 disclosure class). The match
# loop is now COLLECT-AND-ADJUDICATE-ALL in BOTH modes (--scope and --pre-push): every `gate:
# design` record matching the scope key is adjudicated; rc 0 if ANY survives (the verdict names
# the survivor's sha + the examined count); rc 2 ONLY when every matching record is defective
# (each named with its defect). Previously the first match in annotated-SHA order was adjudicated
# ALONE, so a defective record could SHADOW a valid same-key record by sort-order lottery
# (measured on PR #509: `00c0…` < `924e…`). Single-record semantics are unchanged; anyone who
# wired this script into their own CI and depended on "rc 2 = the first matching record is
# defective" now gets "rc 2 = ALL matching records are defective".
#
# ⚠️ SCOPE MATCH — TWO KEYS (BRANCH-SCOPE-END-TO-END, 2026-08-11; owner ruling D11 + D-240811-3).
# A record MATCHES when its `scope:` equals EITHER `PR-<n>` (the caller-supplied CI key) OR
# `branch/<head-branch>` (the key a design GO can carry BEFORE a PR exists). CI supplies the head
# branch as `--head-branch "$HEAD_REF"` (env-bound, never interpolated into a run: script). That
# RETIRES the [S4]#7 interim protocol — the PR-creation RE-RECORD — and with it the record->poster
# race the re-record caused (measured: one decider rerun per gated PR, 4x). Existing `scope: PR-<n>`
# records keep working forever; nothing is migrated. ONE matcher serves BOTH modes and the render.
#   ⚠️ THE BRANCH KEY IS AUTHOR-CONTROLLED, AND ITS RECORDS ARE NOW PERMANENT (no reaping re-record;
#   `promotion-verify.sh record` only overwrites a SAME-SHA note). `D-240811-3` ratifies that ceiling
#   AS NARROWED by three bounds, all of them live in this file:
#     (a) the D11 charset (`_scope_charset_bad`) — a key the record format cannot express is not a
#         key. `github.head_ref` is chosen by whoever opens the PR, so a charset-out name DROPS the
#         branch key and proceeds PR-KEY-ONLY, DISCLOSED on stderr, rc UNCHANGED (a degraded key is
#         not an anomaly: no record could ever have carried that key, so nothing is lost);
#     (b) CONTAINMENT, IN TWO LEGS — the record's `approved-sha` must be (1) an ANCESTOR of the
#         graded head (reachable: the approved commit is in the history being judged) AND (2) NOT an
#         ancestor of merge-base(graded head, base) (new: the approved commit is not already in the
#         base history). Leg 1 alone is NOT enough and that was MEASURED: once a historic branch is
#         MERGED OR REBASED into the base, its approved-sha sits on the MAINLINE, so a new branch
#         reusing the name inherits it reachably — the record satisfied unrelated work, rc 0. Leg 2
#         closes that class. Its base is `--base-ref <name-or-sha>` when CI supplies one, else the
#         locally-resolvable default branch; when NO base resolves — or when the resolved base
#         already CONTAINS the graded head, so it cannot tell historic work from new — leg 2 is
#         SKIPPED with a DISCLOSED one-line degradation and the rc is unchanged (containment is then
#         REACHABLE-ONLY, and the verdict says so). Never a red on a healthy clone shape, never a
#         silent skip;
#     (c) the `--render` block (D-240805-4) putting every matched record verbatim in front of the
#         human before the click.
#   FORK FACE, stated so a green is never over-read: a fork PR can reproduce both the branch NAME and
#   the approved COMMIT (both public), so its design gate CAN match this repo's record. This gate is
#   ONE required context; the merge control is the owner-only ratification approval, which still
#   fails closed on a fork. A green design gate on a hostile fork is not a merge.
#
# WHY IT CHANGED. Before this, rc 1 meant both "waiting on a human" and every one of the ~16 defects
# above, so routing the rc through the check-run colour map would have painted a FORGED OR BROKEN GO
# RECORD as the friendly yellow "just waiting for approval". Red must survive where it belongs, and the
# discriminator is PHASE-AWARE: red means ANOMALOUS, yellow means a normal expected stage of work.
#
# ⚠️ IF YOU ADD A REFUSAL, IT IS rc 2 unless it is a genuine wait on another party. The selftest's
# `_expect_fail` helper DEFAULTS its expected rc to 2, so a new negative leg asserts this for free and a
# defect accidentally left at rc 1 FAILS the suite (leg8b proved it: mutation-tested during T2).
#
# HONEST CEILING (do not overclaim):
#   * GREEN proves: a design artifact EXISTS, is tracked/non-symlink/non-placeholder, is named by a GO
#     record SCOPED TO THIS CHANGE (either key) whose approver carries a derived assurance label, is
#     TOUCHED by the commit that GO approves, and whose approved commit is CONTAINED in the graded
#     head's history AND — when a base resolves — is NOT already in that base's history. That is all.
#   * CONTAINMENT BOUNDS RECORD REUSE, NOT RECORD MINTING. It stops a historic same-name branch's
#     record vouching for a new branch; it says nothing about who wrote the record (`D-240805-3`'s
#     over-cooperation vector is governed by its own controls and is untouched here).
#   * CONTAINMENT IS TWO LEGS, AND ONLY ONE OF THEM IS ALWAYS AVAILABLE. Leg 2 needs a base history;
#     with none resolvable (shallow clone, no default-branch ref, no `--base-ref`) the run is
#     REACHABLE-ONLY and says so on stderr and in its verdict. A green from such a run does not
#     carry the not-already-integrated half — read the verdict's `containment:` state, not the rc.
#   * GOVERNANCE ARM (C8), what its green does and does NOT prove: it proves the change-set is a
#     SUBSET of the enumerated governance set and that a scoped GO names a touched, tracked,
#     substantive meta-control artifact. It does NOT bind that artifact's CONTENT to this change —
#     the same content-binding ceiling the design arm carries, inherited unchanged; the owner's read
#     of the artifact at the sitting is the content control (`D-240805-4`). And the governance set is
#     an ENUMERATION: a legitimate new governance surface REDS until it is added (fail direction
#     chosen deliberately — over-tight is loud, over-wide is green-while-dark). A governance-lane PR
#     can still carry a WRONG panel record — bad judgment in the right shape — and the review seat
#     plus ratification remain the semantic control, exactly as for a design basis.
#   * ⚠️ GOVERNANCE ARM — THE BASE-LADDER ASYMMETRY, disclosed because it bounds the arm in three
#     directions at once. The diff-shape guard's change-set comes from promotion-readiness.sh, whose
#     base ladder is `origin/main` then `main` when this script is given no `--trunk`, and is the named
#     trunk's own full refs (`origin/<NAME>`, then `<NAME>`, never a fallback to `main`) when it is
#     given `--trunk NAME` (SWAS-1258; CI passes the repo's default branch or its KIT_TRUNK variable).
#     Containment leg 2, by contrast, honours a caller-supplied `--base-ref`. So the two legs of this
#     gate can measure against DIFFERENT bases:
#       (a) WRONG SET — a governance PR targeting a non-trunk base is graded against the trunk
#           (`--trunk`, else `main`), so the
#           subset judgment is made over a change-set that is not this PR's;
#       (b) LANE UNAVAILABLE TO SOME ADOPTERS — CURED WHEN THE CALLER PASSES `--trunk NAME`
#           (SWAS-1258). Without it, where the default branch is `master`/`trunk`/`develop` and no
#           `origin/main` exists, the derivation NEVER resolves, so the guard fails CLOSED permanently
#           and the governance lane cannot be used at all; there the refusal's `fetch-depth: 0` cure
#           does not help, because the problem is the ladder, not the clone depth. With `--trunk NAME`
#           the set is derived against that trunk; a name that does not resolve still fails closed,
#           and the refusal says so;
#       (c) A FAIL-OPEN FACE THAT ANOTHER LEG CATCHES — if the graded head is already contained in the
#           resolved base (e.g. a reused branch merged into main), the derived set is EMPTY, an empty
#           set is trivially a subset, and this guard PASSES. What stops that being a bypass is
#           CONTAINMENT LEG 2 (ALREADY-INTEGRATED), which refuses the record outright. So the
#           governance arm's anti-laundering property is NOT self-contained: it depends on leg 2 being
#           evaluable. Where leg 2 is itself skipped (no base resolves) the guard has already failed
#           closed by (b), which is why the two degradations do not compose into a hole — but the
#           dependency is real and is stated here rather than discovered later.
#     Boarded as GOVERNANCE-GUARD-BASE-REF-PLUMB, NARROWED NOT CLOSED by SWAS-1258: asymmetry (b) is
#     cured by `--trunk`; (a) and (c) remain, because the class and the file list are never derived
#     against the PR's own base (the trunk is an admin-set value, never the PR author's choice).
#   * THE INHERITED FORM (SWAS-392; owner ruling Q1, D-241025-2) — what its green does and does NOT prove.
#     A design record whose `basis:` is `<P>:<path>` (anchored 7-40 hex, git's own notation) is judged
#     by check_inherited_parent INSTEAD of the touch-the-basis check. GREEN proves: at P there is a
#     design-only GO whose approver label is [committer] or stronger on every class; whose P was not
#     COMMITTED by a forge identity (name or email, whatever the approver) and whose approver is not a
#     forge identity (whatever the committer) — two unconditional refusals, STRICTER than design 2.3,
#     a disclosed fail-closed deviation; that names a human GO-giver in `go-by`; whose approved-sha is
#     P; which touches the path (a literal pathspec); that the graded head carries the SAME blob and the SAME regular-file mode; and that the
#     child quotes the parent's go-by byte for byte and its token as exactly `inherits <P>: <token>`.
#     It does NOT prove: that the BUILD matches the design (only the design FILE is identical; deltas
#     in the build still owe an amendment GO — conduct, not enforced); that the design covers THIS
#     scope (T5: the render, which prints the parent summary ahead of the fence, is the control); that
#     the parent note is authentic (a note binds, it does not authenticate, T6/T8: an agent can mint a
#     parent naming the owner in a `[self-asserted]` go-by); or that two records on one commit do not
#     overwrite each other (SWAS-323: the child is keyed on a NON-HEAD branch commit, such as the plan
#     commit, which makes an overwrite unlikely, not impossible).
#   * BRANCH-RETENTION DEPENDENCY (design 2.4 (b)): P must resolve in the clone that runs this gate. CI
#     fetches branches and notes, not `refs/pull/*/head`, so the branch that carries P must stay on
#     origin (D-240819-4); if it is deleted every inherited record refuses (fail closed) and the
#     refusal names the cause.
#   * LEGACY PARENTS (design 2.3a): a parent recorded with NO basis binds only when its full sha is on
#     the committed CB_LEGACY_PARENTS list; the list ships with this kit's ledger shas, so an adopter's
#     own basis-less parents are refused (their remedy is a confirming design).
#   * IT PROVES NOTHING ABOUT ORDER. The design may have been written after the work.
#   * `approved-sha` TOUCHES the artifact; it did not necessarily AUTHOR it — a zero-byte create or a
#     whitespace edit satisfies a touch. It binds the record to the artifact, nothing more.
#   * It does NOT prove the design was GOOD, or that anyone read it. That is P2 — explicitly out of
#     scope for this slice and separately boarded. PR #430 would have passed this check.
#   * `refs/notes/*` is OUTSIDE branch protection: anyone with push can add, overwrite or delete the GO
#     ledger with no PR and no review. The storage of this control is weaker than what it gates.
#   * A git NOTE binds, it does not AUTHENTICATE (scripts/promotion-verify.sh carries the same ceiling).
#   * THE SUBSTANCE FLOOR IS THE LOAD-BEARING HALF OF "is the artifact real", not the template signal.
#     obl_is_placeholder's default stub vocabulary is THREAT-MODEL-specific ([summary]/[threat]/[why]/…)
#     and the kit ships no design-doc template, so a design artifact has no stub vocabulary of its own:
#     in practice the `template` signal rarely fires here and >= OBL_MIN_SUBSTANCE_LINES non-blank lines
#     under a heading is what actually stops an empty file satisfying the gate. Measured during T2. Do
#     not read a green as "the design is substantive" — it means "not empty and not a threat-model stub".
#
# CLASS IS DERIVED BY A SINGLE AUTHORITY. This check does NOT re-derive the change-set: it shells out to
# conformance/promotion-readiness.sh --class, the derivation hardened at all five sites in v3.186.0
# (--no-renames + core.quotePath=false + -z + the newline fail-safe). Re-implementing it here would make
# a SIXTH derivation and duplicate the control-plane path contract with nothing locking the two together
# — the CP7R5-KEPTSET-LOCK failure, which is already boarded describing exactly this.
# THE SAME SINGLE-AUTHORITY RULE GOVERNS THE PRE-PUSH SCOPE KEY (prepush_scope_key, D11), and
# `--print-scope-key` is its ONE SANCTIONED CONSUMER PATH: a read-only print of that function's
# answer for hooks/pre-push, which must never re-derive a branch key of its own.
#
# Usage:
#   sh conformance/ceremony-binding.sh --scope PR-42 [--head-branch feat/x] [--base-ref main]
#                                                      (the CI predicate; two keys — the PR key and,
#                                                       when a head branch is supplied, `branch/feat/x`.
#                                                       --base-ref names the history containment leg 2
#                                                       measures "already integrated" against; without
#                                                       it the locally-resolvable default branch is
#                                                       used, and with neither, leg 2 is skipped and
#                                                       the degradation is disclosed)
#   sh conformance/ceremony-binding.sh --pre-push      (hook mode, B2 Δ1′: the SAME predicate, keyed on
#                                                       the DERIVED scope `branch/<current-branch>`
#                                                       instead of the caller-supplied `PR-<n>`)
#   sh conformance/ceremony-binding.sh --render --scope PR-42 [--head-branch feat/x]
#                                                      (the D-240805-4 visibility block on STDOUT, for
#                                                       $GITHUB_STEP_SUMMARY. THE SINGLE SOURCE of the
#                                                       render: both workflow legs INVOKE this, and the
#                                                       parity lock refuses a leg that regrows a copy.)
#   sh conformance/ceremony-binding.sh --print-scope-key
#                                                      (prints the DERIVED pre-push key
#                                                       `branch/<name>` and grades nothing; rc 1
#                                                       detached HEAD, rc 2 charset-out branch,
#                                                       rc 3 bad usage. hooks/pre-push's only
#                                                       sanctioned way to learn the branch key.)
#   sh conformance/ceremony-binding.sh --target /abs/toplevel --scope PR-42 [...]
#                                                      (SWAS-1292, P4a-1: grade THAT clone — its git, its
#                                                       working tree, its local refs/notes/promotions — instead
#                                                       of the checkout this script lives in. The path must be an
#                                                       absolute repository toplevel; given at most once. The mode
#                                                       (adopted | contributor | union) comes from scripts/kit-mode-lib.sh,
#                                                       once per run, never from the environment; an ADOPTED foreign
#                                                       target is refused rc 2 (run its own gates). Prints the verdict
#                                                       identity lines on stdout. Without --target nothing changes
#                                                       and the lib is never loaded.)
#   sh conformance/ceremony-binding.sh --target /abs/toplevel [--render]   (SWAS-1297, P4b-1: in CONTRIBUTOR mode the design GO
#                                                       binds by sha256 to design/<name>.md in the person's records dir, outside
#                                                       the clone: the GO sits on an EMPTY ANCHOR commit, the scope key is the
#                                                       checked-out branch (--scope, --head-branch and --base-ref are refused rc 2), leg 2 is
#                                                       never skipped, the head's Kit-Row must equal the record's, and every pass
#                                                       is labelled (attested, local). `union` on a sensitive or control-plane
#                                                       head is rc 2 CONTRIB-MODE-UNVERIFIED. Adopted mode and no --target: unchanged.)
#   sh conformance/ceremony-binding.sh --target /abs/toplevel --print-bound-design
#                                                      (read-only, contributor mode only, else rc 2: runs the whole adjudication
#                                                       and, on a survivor, prints ONE stdout line `sha256:<hex> design/<name>.md`
#                                                       (never a temp path); any refusal prints NOTHING on stdout and exits nonzero)
#   sh conformance/ceremony-binding.sh --selftest
#
# What it changes: nothing — read-only. Reads the working tree, git history, and refs/notes/promotions.
# Guardrails: fails CLOSED on an underivable change-class, an unreadable notes ref, a `basis:` path
# that does not resolve to a tracked file, a placeholder artifact, a `basis:` that is not a design
# artifact (or, on the governance arm, not a governance artifact), an `approved-sha:` that is not a
# hex object name or does not touch the artifact it approves, a record carrying BOTH accepted gate
# values, and — governance arm — a change-set that escapes the governance set or cannot be derived.
set -eu
# shellcheck disable=SC1007 # `CDPATH= cd` clears CDPATH for this one command so a user's CDPATH cannot
# redirect the cd; the empty assignment is intentional, not a mistyped value.
DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

NOTES_REF="${PROMOTION_NOTES_REF:-promotions}"

# ---- SWAS-1292 (P4a-1) — `--target <abs toplevel>`: grade a TARGET clone, not the kit's own checkout.
# TWO ROOTS. $DIR is the KIT ROOT (this script's parent): the gate's own code, the class authority and the
# lib are read from it. $TGT is the GRADED repository, set ONLY under --target (empty otherwise), and every
# git call that reads the graded repository goes through _cbg, which is `git -C "$TGT"` under --target and a
# plain `git` without it (so no --target is byte-identical). Under --target the ledger is the TARGET's local
# refs/notes/$NOTES_REF; the kit's own notes are never read. These three are PLAIN script variables, set only by
# run_ceremony_binding's --target entry (never from the environment): $G_REMOTE is the write remote
# kit_gate_remote names, $G_MODE is adopted | contributor | union (kit_gate_mode; an unverified or odd answer
# is union, which never downgrades a path).
TGT=""; G_MODE=""; G_REMOTE=""
# SWAS-1297 (P4b-1) — THE CONTRIBUTOR ARM. Plain script variables, set ONLY by run_ceremony_binding / _cb_target_entry (never from the
# environment): _cb_contrib is 1 only under --target with the mode `contributor`; _cb_printbound is the --print-bound-design flag;
# CB_BOUND_HEX / CB_BOUND_NAME are the survivor's bound design (the records-dir file name and its sha256), set by the hash arm.
_cb_contrib=0; _cb_printbound=0; CB_BOUND_HEX=""; CB_BOUND_NAME=""
# SWAS-1297 (S6): the contributor arm's scratch dirs. _cb_scratch_root is EMPTY in production (the dirs go under TMPDIR and an INT/TERM trap removes
# the live one); only selftest() sets it (to its own run dir, whose EXIT/INT/TERM trap then cleans them). Plain script variables, never the environment.
_cb_scratch_root=""; _cb_scratch_live=""
_cbg() { if [ -n "$TGT" ]; then git -C "$TGT" "$@"; else git "$@"; fi; }
# SWAS-1270 (P6a, erratum E3): the in-process seam for the declaring-commit resolver (_cbc_declaring_sha: one `loop-state.sh --declaring` child).
# A plain unconditional assignment that only selftest() reassigns, never the environment (review-lane's RL_DECL_FN precedent): the child runs its
# own mode detection, which a selftest cannot stub across a process; the real arm is graded by loop-state's own selftest (cells R1a and RB).
# Called ONLY from _cbc_kitrow, which runs only in the contributor arm (--target, mode contributor).
CB_DECL_FN=_cbc_declaring_sha

# The shape a `basis:` artifact must have. Default is the kit's own convention, used by design §8, by
# plan T1, and by every design document in this repo. Overridable for adopters who file designs
# elsewhere — but NOT unconstrained: an unconstrained basis lets any substantive tracked file satisfy
# the DESIGN GATE, which is the whole gate.
CB_DESIGN_GLOB="${CB_DESIGN_GLOB:-docs/architecture/*-design.md}"
# A UNIVERSAL GLOB IS AN OFF-SWITCH, SO REFUSE IT. This value is environment-borne, which the kit has
# already banked as the weaker shape ("use arguments, not env" — OBLIGATION-TESTMODE-ENV-FLAG), and it
# is gate-DEFINING: found by self-attack, `CB_DESIGN_GLOB='*'` reopened the whole defect this constraint
# was added to close (a repo with zero design documents passing by naming README.md). The engine already
# sets the precedent — obligation_gate refuses a glob that matches every path — so the same refusal
# applies here. It does NOT make the env route safe; it removes the one value that silently disables the
# check. An adopter narrowing to their own convention is fine; an adopter widening to everything is not.
case "$CB_DESIGN_GLOB" in
  ''|'*'|'**'|'*'*'*'|'?*')
    echo "ceremony-binding: CB_DESIGN_GLOB must not match every path — that disables the design-artifact" >&2
    echo "  constraint entirely. Narrow it to your design-document convention." >&2
    exit 2 ;;
esac

# ---- THE GOVERNANCE ARM's basis shape (C8, GOVERNANCE-RECORD-PR-HAS-NO-DESIGN-BASIS).
# A PURE governance-record change — a meta-control panel sitting and its bookkeeping — has no design
# of its own and never will: its artifact IS the panel record. Before this arm the only honest options
# were to skip the gate or to point `basis:` at a design document the commit happened to amend, which
# is what three shipped PRs did (#508, #517, #532 — the third was the workaround's last sanctioned
# use). That is a green-while-dark workaround for a gate defect, so the class is closed HERE instead:
# such a change records `--gate governance` with a meta-control artifact as its basis, and earns the
# pass by a DERIVED property (the diff shape, below) rather than by an author's declaration.
CB_GOV_GLOB="${CB_GOV_GLOB:-docs/architecture/*-meta-control-*.md}"
# ITS OWN universal-glob refusal, not a share of CB_DESIGN_GLOB's. Two globs, two refusals: a single
# shared check would have to be written against whichever variable it names, and the OTHER one would
# then be the unguarded off-switch — the exact shape of the defect leg5e exists for. `CB_GOV_GLOB='*'`
# would let ANY substantive tracked file be the "panel artifact", and since the governance arm's diff
# guard admits `skills/*/SKILL.md` and `docs/architecture/*-design.md`, that is the wider hole of the
# two, not the narrower.
case "$CB_GOV_GLOB" in
  ''|'*'|'**'|'*'*'*'|'?*')
    echo "ceremony-binding: CB_GOV_GLOB must not match every path — that disables the governance-artifact" >&2
    echo "  constraint entirely. Narrow it to your meta-control-artifact convention." >&2
    exit 2 ;;
esac

# ---- SWAS-392 — THE INHERITED DESIGN (design docs/architecture/2026-10-25-ceremony-binding-inherited-
# design-design.md). Three file-scope pieces, all deliberately NOT overridable from the environment.
#
# (1) THE LEGACY-PARENT LIST (design 2.3a, G2/G4). The full 40-hex `approved-sha` of every design note
# in this kit's ledger that was recorded with NO basis (`basis: (none recorded)`), taken from the note
# itself so a reviewer sees what each entry vouches for. A basis-less parent binds ONLY when its commit
# is on this list; the gate reads the whole entry (`<sha>  kit-row <row>  scope <scope>`) and compares sha,
# kit-row and scope to the parent record's own, each by exact string equality, never by prefix (SWAS-323:
# a note can hold several records, so the sha alone no longer names the parent record). UNCONDITIONAL assignment, never `${CB_LEGACY_PARENTS:-…}`: an
# environment variable of the same name is overwritten at load and can neither add nor remove an entry.
# Only selftest() reassigns it, inside the function, to its fixture shas. Adding an entry is a
# control-plane edit to this gate: visible in the diff and ratified like any change to the gate. After
# `promotion-verify.sh record` refuses a design GO with no --basis or the literal `(none recorded)`, the
# tool mints no new basis-less design note, and THIS LIST names the only ones the gate accepts (a note
# hand-written with `git notes add` is not on it either). The ledger is re-read at land (conduct, not
# enforced).
# CEILING (G3): this list ships to adopters holding THIS kit's ledger shas; an adopter's own basis-less
# parents are not on it and are refused ("not a legacy record"). The adopter's remedy is a confirming
# design (skills/design). A repo file was rejected: a new control-plane path costs three guard matchers.
CB_LEGACY_PARENTS='77c374a33cbf0377517091b28e91acc7f99b4797  kit-row SWAS-314  scope branch/docs/ci-shaping-314
68b5980606d90ac48026e666ad60a30373e22aa3  kit-row SWAS-290  scope branch/docs/milestone-c-design'

# (2) THE FORGE-IDENTITY LIST (design 2.3, N1). A squash-merge makes the forge the committer of a design
# on main, and `--approved-by <forge>` DERIVES `[committer]` (the open hole at the label check below),
# so an inherited PARENT may not be approved by, or name as its GO-giver, a forge identity. The
# environment can only EXTEND the built-in defaults, never replace them: an empty value, an empty entry
# or a character outside [A-Za-z0-9 ._@+-] (comma separates entries) is REFUSED, and no value removes a
# default. (Compare CB_DESIGN_GLOB above and the file's own "arguments, not env" rule.)
_forge_list() {   # prints the effective list, one identity per line; rc 2 when the setting is unusable
  printf '%s\n' 'GitHub' 'noreply@github.com'
  if [ "${CB_FORGE_COMMITTERS+set}" != set ]; then return 0; fi
  case "$CB_FORGE_COMMITTERS" in
    '') return 2 ;;
    *[!A-Za-z0-9' '._@+,-]*) return 2 ;;
  esac
  _fl_rest="$CB_FORGE_COMMITTERS,"
  while [ -n "$_fl_rest" ]; do
    _fl_e="${_fl_rest%%,*}"; _fl_rest="${_fl_rest#*,}"
    _fl_t="$(printf '%s' "$_fl_e" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [ -z "$_fl_t" ]; then return 2; fi
    printf '%s\n' "$_fl_t"
  done
  return 0
}
if ! _forge_list >/dev/null; then
  echo "ceremony-binding: CB_FORGE_COMMITTERS must be a non-empty comma-separated list of names or emails" >&2
  echo "  drawn from [A-Za-z0-9 ._@+-] with no empty entry. It can only EXTEND the built-in forge" >&2
  echo "  identities (GitHub, noreply@github.com), never replace them." >&2
  exit 2
fi
_forge_norm() {   # trimmed, lower-cased (M3)
  printf '%s' "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]'
}
_forge_has() {   # <identity> -> 0 when it is a forge identity (trimmed, case-insensitive); 2 on a bad setting
  _fh_v="$(_forge_norm "$1")"
  if [ -z "$_fh_v" ]; then return 1; fi
  _fh_list="$(_forge_list)" || return 2
  while IFS= read -r _fh_e; do
    if [ "$(_forge_norm "$_fh_e")" = "$_fh_v" ]; then return 0; fi
  done <<FORGE_LIST_EOF
$_fh_list
FORGE_LIST_EOF
  return 1
}

# (3) The quote helpers (design 2.2 step 5, M2). ONE matched pair of outer double quotes is removed,
# and only when the value both starts and ends with `"` (length >= 2); nothing else is trimmed or
# unescaped. `record` always stores the pair, so in practice both sides lose exactly one.
_cb_unquote() {
  _uq="$1"
  case "$_uq" in
    \"*\") if [ "${#_uq}" -ge 2 ]; then _uq="${_uq#\"}"; _uq="${_uq%\"}"; fi ;;
  esac
  printf '%s' "$_uq"
}
_legacy_parent() {   # <full 40-hex> <scope> <kit-row> -> 0 when an entry reads `<sha>  kit-row <row>  scope <scope>` exactly (SWAS-323: a note can
                     # hold several records, so the sha alone no longer names the parent record; an entry that omits either field matches nothing)
  while IFS= read -r _lp_line; do
    _lp_f="${_lp_line%%[[:space:]]*}"
    _lp_t="$(printf '%s\n' "$_lp_line" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
    if [ -n "$_lp_f" ] && [ "$_lp_f" = "$1" ] && [ "$_lp_t" = "$1 kit-row $3 scope $2" ]; then return 0; fi
  done <<LEGACY_PARENTS_EOF
$CB_LEGACY_PARENTS
LEGACY_PARENTS_EOF
  return 1
}

# THE GOVERNANCE SET — the ENUMERATED file set a `gate: governance` change may touch, and the arm's
# ONLY anti-laundering predicate. Membership is checked against the set that
# conformance/promotion-readiness.sh --changed-files DERIVES (never a local `git diff` — see
# _gov_diff_shape_guard), so class and shape are computed over the SAME paths.
#   ⚠️ IT IS AN ENUMERATION, AND THE FAIL DIRECTION IS DELIBERATE. A legitimate NEW governance surface
#   (some future bookkeeping file) REDS until it is added here. Over-tight is loud and safe — the
#   operator splits the change or records a design GO; over-wide is green-while-dark, which is the
#   whole defect this arm closes. Widening it is a control-plane change with its own ratification, and
#   the family risk is boarded as GOVERNANCE-SET-FAMILY-LOCK.
#   ⚠️ `skills/*/SKILL.md` and `docs/architecture/*-design.md` are the SHARPEST members: they are the
#   measured routed-cure surfaces (a sitting amends a skill; a panel appends to a design's §10 log).
#   Both are CONTROL-PLANE by the kit's own classifier — do not read them as harmless. What makes them
#   admissible is narrower and stated exactly: they carry no MACHINE-EXECUTABLE surface, so a change to
#   one cannot alter what CI or the guard DOES; the control over what they say is the owner's
#   ratification of the PR, not this gate. Both were named to the owner at the design GO.
#   `docs/plans/YYYY-MM-DD-*.md` and `docs/reviews/YYYY-MM-DD-*.md`: flat, dated record files; a nested
#   path or an undated name is refused, because nested names include agent-instruction surfaces
#   (`CLAUDE.md`, `AGENTS.md`, `.claude/`).
_gov_path_in_set() {   # <path> -> 0 (true) when the path is INSIDE the governance set
  case "$1" in
    BACKLOG.md|docs/governance/DECISIONS.md|docs/governance/.meta-control-last) return 0 ;;
    docs/governance/meta-control-log.md|docs/kit-internals/meta-control.md) return 0 ;;
    # POSIX `case` globbing does not stop `*` at a '/', so this also admits a nested
    # `skills/a/b/SKILL.md`. Deliberate and harmless: the member is the SKILL.md convention, not a
    # depth rule, and nothing else in the tree is named SKILL.md.
    skills/*/SKILL.md) return 0 ;;
    # NESTED record-directory paths are not records: no member below admits them (`*` crosses `/`).
    docs/plans/*/*|docs/reviews/*/*) ;;
    docs/plans/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*.md|docs/reviews/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*.md) return 0 ;;
  esac
  # ONE SPELLING for the meta-control family: the SAME glob the basis leg matches. Two spellings would
  # let an adopter narrow the basis convention while the diff guard kept admitting the old shape (or
  # the reverse) — a drift with nothing locking the halves together.
  # shellcheck disable=SC2254 # UNQUOTED ON PURPOSE: these are glob patterns, expanded as such. See
  # the identical disable at the design-artifact leg.
  case "$1" in $CB_GOV_GLOB) return 0 ;; esac
  # shellcheck disable=SC2254 # same reason
  case "$1" in $CB_DESIGN_GLOB) return 0 ;; esac
  return 1
}

# Tell the engine it is being SOURCED, so its own --selftest dispatch stays inert here: without this,
# `sh ceremony-binding.sh --selftest` would run the LIB's selftest (the sourced lib sees $1=--selftest)
# instead of this check's legs. Value is 'yes' (NOT '=1') so the non-vacuity sweep — which neuters a
# pre-marker <var>=1 — cannot flip it. Same idiom and same reason as threat-obligation.sh.
# shellcheck disable=SC2034 # read by obligation-lib.sh once sourced, not by this file
OBL_LIB_SOURCED=yes
# shellcheck disable=SC1091 # resolved at runtime from $DIR; shellcheck cannot follow a computed path
. "$DIR/conformance/obligation-lib.sh"

# Derive the change-class via the SINGLE hardened authority. Fails CLOSED: any non-zero exit, empty
# output, or unrecognised token from promotion-readiness.sh is a DERIVE FAILURE, never an implicit
# `ordinary` (which would be fail-OPEN on the decision this whole gate exists to protect).
# ★ THE CHILD'S ENVIRONMENT IS SCRUBBED, NOT INHERITED (review REV-I1) — the `env -u` precedent
# conformance/backlog-presence.sh already applies to this exact classifier, extended to the input
# GUARD-PATH-ENUMERATION-INCOMPLETE S2 added. MEASURED: with `KIT_ADAPTERS_DIR` pointing at an empty
# directory, `--class` answers `ordinary` for a `GEMINI.md`-only change-set, so an ambient variable
# would decide whether this gate's ordinary-class short-circuit applies. `KIT_UNION_LIB` is scrubbed
# in the same breath: it selects the matcher. Arguments, not env.
# ★ THE TRUNK IS AN ARGUMENT TOO (SWAS-1258). CB_TRUNK is a plain script variable set ONLY by this
# script's `--trunk NAME` parser (run_ceremony_binding); the live rung passes it on, so a repo whose
# trunk is not `main` derives its class against its own trunk. The scrub lists carry `-u KIT_TRUNK`
# so a stray environment variable can never reach the child. With `--changed` a trunk is ignored.
# SWAS-1375 item 4: `--trunk` is also the default branch whose committed dial is read (cb_dial_read): the
# default branch, for containment and the DESIGN_GO_ACT dial.
CB_TRUNK=""
derive_class() {   # args: [--changed FILE]
  _dc_out=""
  if [ "${1:-}" = "--changed" ] && [ -n "${2:-}" ]; then
    # SWAS-1292: under --target the child grades the TARGET with the mode this gate already derived (one
    # kit_mode call per run); --remote only when a write remote was named (E5: the child rejects an empty one).
    _dc_out="$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB -u KIT_TRUNK sh "$DIR/conformance/promotion-readiness.sh" ${TGT:+--target "$TGT" --mode "$G_MODE"} ${G_REMOTE:+--remote "$G_REMOTE"} --changed "$2" --class 2>/dev/null | tail -1)" || _dc_out=""
  else
    _dc_out="$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB -u KIT_TRUNK sh "$DIR/conformance/promotion-readiness.sh" ${TGT:+--target "$TGT" --mode "$G_MODE"} ${G_REMOTE:+--remote "$G_REMOTE"} ${CB_TRUNK:+--trunk "$CB_TRUNK"} --class 2>/dev/null | tail -1)" || _dc_out=""
  fi
  case "$_dc_out" in
    ordinary|sensitive|control-plane) printf '%s\n' "$_dc_out"; return 0 ;;
    *) return 1 ;;
  esac
}

# SCOPE CHARSET — ONE definition, used by the --scope boundary validator AND by the derived pre-push
# key. Widening it here widens both, deliberately: a key the record format cannot express is not a
# key. (promotion-verify.sh applies the same rule to the `branch/` shape at the front door.)
_scope_charset_bad() {   # <candidate> -> 0 (true) when it is empty or holds a disallowed character
  case "$1" in
    ''|*[!A-Za-z0-9_.:/-]*) return 0 ;;
  esac
  return 1
}

# prepush_scope_key — THE derivation of the pre-push scope key (owner ruling D11, 2026-07-28:
# "the GO record gains branch scoping — `scope: branch/<name>` alongside `scope: PR-<n>`", which is
# what lets a design GO bind BEFORE a PR exists).
#
# ⚠️ D11'S OWN TRAP WARNING IS BINDING, AND THIS FUNCTION IS THE ANSWER TO IT: BOTH consumers — this
# predicate and hooks/pre-push — must read the branch key from THIS ONE PLACE. The hook must NEVER
# re-derive it. That is the SIXTH-DERIVATION TRAP the file header already refuses for the CHANGE-SET
# derivation (see "CLASS IS DERIVED BY A SINGLE AUTHORITY" above, and the withdrawn ordering
# predicate's defeat #2, where a second derivation site let `git mv` collapse a control-plane
# change-set to ordinary). A second copy in the hook would be defect-compatible only until the two
# spellings drift — and nothing would lock them together.
#
# Prints `branch/<name>` on stdout. Returns 1 = no branch (detached HEAD) · 2 = the branch name is
# outside the scope charset, so no record could ever carry this key. Both are ANOMALIES for the
# caller (rc 2), never the waiting yellow: the gate evaluated nothing.
prepush_scope_key() {
  _ppk_branch="$(_cbg symbolic-ref -q --short HEAD 2>/dev/null)" || _ppk_branch=""
  [ -n "$_ppk_branch" ] || return 1
  _scope_charset_bad "$_ppk_branch" && return 2
  printf 'branch/%s\n' "$_ppk_branch"
  return 0
}

# print_scope_key_mode — the BODY of the `--print-scope-key` dispatch arm (design §3.1; hoisted here
# by reviewer R3). It lives ABOVE the selftest() marker on purpose: the non-vacuity sweep mutates
# only pre-marker lines, so a mode whose logic sat in the dispatch case at the foot of the file was
# invisible to it — legs P8a-d would have passed against an unmutatable body. Here the rc partition
# is a mutation target like any other check logic.
#
# It EVALUATES NOTHING and grades NOTHING: it relays prepush_scope_key's answer so hooks/pre-push's
# board-presence leg can name the branch without deriving a second key (D11's single-derivation
# rule — see that function's own trap warning). The rc partition IS the contract:
#   0 = `branch/<name>` on stdout · 1 = detached HEAD (NOTHING printed, on either stream) ·
#   2 = the branch name is outside the scope charset (nothing on stdout, one stderr reason) ·
#   3 = bad usage.
# rc 3 rather than this file's usual usage rc 2 is load-bearing: a consumer that cannot tell
# "evaluated: unrepresentable" from "could not evaluate: you called me wrong" would silently N/A a
# broken invocation and stop grading (the presence design's A1-1 HIGH). And the rc-1 path must stay
# SILENT: the hook keys its detached-HEAD N/A on "rc 1 AND no stderr" precisely because a `set -eu`
# preamble failure in this file also exits non-zero, but never quietly (that leg's S1).
print_scope_key_mode() {
  if [ "$#" -ne 1 ]; then
    echo "usage: ceremony-binding.sh --print-scope-key   (takes no other argument)" >&2
    return 3
  fi
  _psk_rc=0; _psk_key="$(prepush_scope_key)" || _psk_rc=$?
  case "$_psk_rc" in
    0) printf '%s\n' "$_psk_key"; return 0 ;;
    1) return 1 ;;
    *) echo "ceremony-binding: the checked-out branch name is outside the scope charset (A-Za-z0-9_.:/-), so no record could ever carry its key" >&2
       return 2 ;;
  esac
}

# containment_base — the BASIS for containment LEG 2 ("the approved commit is not already in the base
# history"). Prints merge-base(base, $1); returns 1 when there is no base to measure against, which the
# caller turns into a DISCLOSED skip, never a refusal.
#
# WHY A SECOND LEG AT ALL (fix round 1, security F1 — measured). Leg 1 (ancestor-of-graded-head) alone
# does NOT close the reused-name class the `D-240811-3` ratification claims closed: under merge/rebase
# integration a historic record's approved-sha lands on the MAINLINE, so a new branch of the same name
# inherits it REACHABLY and the record satisfies unrelated work (reproduced: rc 0). Leg 2 asks the
# question leg 1 cannot: is the approved commit NEW to this change, or already part of the base?
#
# LOCAL READS ONLY — no `git fetch`, no `git remote show`. A merge gate that depends on network
# reachability fails for the network's reasons, not the change's. The candidate ladder is the SHAPE
# `conformance/loop-state.sh`'s scope_base uses (pinned/derived candidates, first resolvable wins,
# unresolvable is a disclosed N/A) — re-derived here rather than imported: loop-state is a different
# gate with its own contract, and a shared helper across two gates is the coupling this file already
# refuses for the class derivation ("CLASS IS DERIVED BY A SINGLE AUTHORITY" — the same argument runs
# the other way for a helper neither gate owns).
containment_base() {   # $1 = graded head sha
  # Locals take the `_cbb_` prefix, NOT `_cb_`: that prefix is the ARGUMENT-PARSE state
  # (_cb_scope/_cb_prepush/_cb_head_branch/_cb_base_ref/_cb_render), and a helper that reused it
  # would be one careless name away from overwriting the caller's mode.
  _cbb_cands=""
  _cbb_sup=0
  # SWAS-1292: the remote-tracking namespace. `origin` without --target (byte-identical); under --target the
  # write remote kit_gate_remote named ($G_REMOTE), and an EMPTY one means no base at all (the disclosed skip).
  _cbb_rm=origin
  if [ -n "$TGT" ]; then
    _cbb_rm="$G_REMOTE"
    [ -n "$_cbb_rm" ] || return 1
  fi
  if [ -n "$_cb_base_ref" ]; then
    # AUTHOR-INFLUENCED VALUE (CI passes `github.base_ref`). Treated exactly like --head-branch: a
    # value the record charset cannot express, or one that could be read by git as an OPTION, is not
    # refused — it is UNUSABLE, so it yields the disclosed skip. Refusing would let the choice of base
    # branch paint this gate red, which is a denial of service through an input we cannot use anyway.
    case "$_cb_base_ref" in -*) return 1 ;; esac
    _scope_charset_bad "$_cb_base_ref" && return 1
    # A CI checkout has the base as a REMOTE ref, not a local branch. An explicit sha, a full ref, or a
    # local branch wins. Every candidate is an EXACT ref, checked with `git show-ref --verify` in the loop
    # below (SWAS-1264), so no name falls through to a tag: git applies its lookup rules even to a name that
    # starts with refs/, and a tag literally named refs/heads/<b> would otherwise still move the base. The
    # ladder, in order:
    #   a full 40-hex sha (lowercase)          -> itself, then refs/remotes/origin/<sha>
    #   refs/heads/* or refs/remotes/*         -> itself, then refs/remotes/origin/<value>
    #   origin/<rest>                          -> refs/remotes/origin/<rest>, then refs/remotes/origin/origin/<rest>
    #   anything else <b>                      -> refs/heads/<b>, then refs/remotes/origin/<b> (local first)
    # An unresolvable base takes the DISCLOSED skip (containment leg 2), never a refusal.
    # NARROWED SPELLINGS (they resolve to nothing here, so the caller takes the disclosed skip below): an
    # abbreviated sha, a tag, a 64-hex id, a bare FETCH_HEAD/origin, and <other-remote>/<b>. A bare HEAD
    # resolves only as refs/remotes/origin/HEAD, and only where that symref exists (show-ref follows it). An
    # origin/... branch name, a 40-hex branch name and a refs/... branch name still resolve, through the
    # trailing candidate.
    _cbb_sup=1
    _cbb_hex=0
    case "$_cb_base_ref" in
      *[!0-9a-f]*) : ;;
      *) if [ "${#_cb_base_ref}" -eq 40 ]; then _cbb_hex=1; fi ;;
    esac
    if [ "$_cbb_hex" -eq 1 ]; then
      _cbb_cands="$_cb_base_ref refs/remotes/$_cbb_rm/$_cb_base_ref"
    else
      case "$_cb_base_ref" in
        refs/heads/*|refs/remotes/*) _cbb_cands="$_cb_base_ref refs/remotes/$_cbb_rm/$_cb_base_ref" ;;
        "$_cbb_rm"/*) _cbb_cands="refs/remotes/$_cb_base_ref refs/remotes/$_cbb_rm/$_cb_base_ref" ;;
        *) _cbb_cands="refs/heads/$_cb_base_ref refs/remotes/$_cbb_rm/$_cb_base_ref" ;;
      esac
    fi
  elif [ -n "$TGT" ]; then
    # NO BASE SUPPLIED, under --target: FULL refs of the write remote only, each checked as an EXACT ref
    # (_cbb_sup=1), so no short name, tag or local branch can stand in (errata E2). The remote's own HEAD
    # symref first, then its main and master.
    _cbb_sup=1
    _cbb_dh=$(_cbg symbolic-ref --quiet "refs/remotes/$_cbb_rm/HEAD" 2>/dev/null || true)
    _cbb_cands="$_cbb_dh refs/remotes/$_cbb_rm/main refs/remotes/$_cbb_rm/master"
  else
    # NO BASE SUPPLIED (the --pre-push route, and any adopter CI that has not wired --base-ref):
    # derive the default branch locally. Nothing here is environment-overridable.
    _cbb_dh=$(_cbg symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
    _cbb_cands="$_cbb_dh origin/main origin/master main master"
  fi
  # shellcheck disable=SC2086 # deliberate word-split of the candidate list; every element is either a
  # fixed literal or charset-checked above, so it cannot contain whitespace.
  for _cbb_c in $_cbb_cands; do
    [ -n "$_cbb_c" ] || continue
    _cbb_ish=0
    case "$_cbb_c" in
      *[!0-9a-f]*) : ;;
      *) if [ "${#_cbb_c}" -eq 40 ]; then _cbb_ish=1; fi ;;
    esac
    # A supplied base's non-sha candidate counts only when that EXACT ref exists (no tag fallthrough).
    if [ "$_cbb_sup" -eq 1 ] && [ "$_cbb_ish" -eq 0 ]; then
      _cbg show-ref --verify --quiet -- "$_cbb_c" >/dev/null 2>&1 || continue
    fi
    _cbb_id=$(_cbg rev-parse -q --verify "$_cbb_c^{commit}" 2>/dev/null) || continue
    [ -n "$_cbb_id" ] || continue
    if _cbb_mb=$(_cbg merge-base "$_cbb_id" "$1" 2>/dev/null) && [ -n "$_cbb_mb" ]; then
      printf '%s\n' "$_cbb_mb"
      return 0
    fi
  done
  # NO FALLBACK from a SUPPLIED base ref to the derived ladder, deliberately: judging containment
  # against a history nobody named would be a different question answered silently. Unresolvable is
  # the disclosed skip, which is the fail-safe direction.
  return 1
}

# _assemble_scope_keys — THE SINGLE DERIVATION of "which scope keys bind a record to this change",
# consumed by the gate loop, by --render, and by the operator guidance. Reads $_cb_prepush /
# $_cb_scope / $_cb_head_branch; sets:
#   $_scope_keys    space-separated key list (every element inside the D11 charset, so word-splitting
#                   it is exact rather than lucky — the charset excludes space and newline)
#   $_record_key    the key to PRINT in "record one like this" guidance — the BRANCH key when there
#                   is one, because after Δ4 that is the key that never needs a re-record
#   $_keys_display  the same list rendered for humans ("PR-7 or branch/feat/x")
# Returns 0 = at least one usable key · 1 = none could be assembled (caller words the refusal) ·
# 2 = the mode could not derive its key at all (this function already printed the diagnosis).
_assemble_scope_keys() {
  _scope_keys=""; _record_key=""; _keys_display=""
  if [ "$_cb_prepush" -eq 1 ]; then
    _ppk_rc=0; _ppk_key="$(prepush_scope_key)" || _ppk_rc=$?
    case "$_ppk_rc" in
      0) _scope_keys="$_ppk_key"; _record_key="$_ppk_key" ;;
      1) echo "FAIL: ceremony-binding --pre-push — HEAD is not on a branch (detached HEAD), so there is no" >&2
         echo "      'branch/<name>' key to match a GO record against. The gate evaluated NOTHING, which is" >&2
         if [ "$_cb_contrib" -eq 1 ]; then
           echo "      an anomaly and not a wait (fail closed). Contributor mode keys the GO on the work branch: check out the work branch." >&2
         else
           echo "      an anomaly and not a wait (fail closed). Check out the branch you are pushing." >&2
         fi
         return 2 ;;
      *) echo "FAIL: ceremony-binding --pre-push — the current branch name may contain only [A-Za-z0-9_.:/-]," >&2
         echo "      and this one does not, so NO GO record could ever carry its 'branch/<name>' key. The" >&2
         echo "      charset is the RECORD FORMAT's (promotion-verify.sh --scope), reused here rather than" >&2
         echo "      widened — a key the ledger cannot express is not a key. Rename the branch." >&2
         return 2 ;;
    esac
  else
    if [ -n "$_cb_scope" ]; then _scope_keys="$_cb_scope"; _record_key="$_cb_scope"; fi
    if [ -n "$_cb_head_branch" ]; then
      if _scope_charset_bad "$_cb_head_branch"; then
        # THE DEGRADED-KEY DISCLOSURE (Δ1). NOT an anomaly and NOT silent: the head branch is
        # author-controlled (a fork PR names its own branch), and a name outside the D11 charset is a
        # name NO record could ever carry — so dropping the key loses nothing, while refusing would
        # hand any PR author an rc-2 red on this gate for free. Disclosed on STDERR (stdout in
        # --render mode IS the step-summary block), rc unchanged.
        echo "ceremony-binding: the supplied --head-branch is outside the record format's charset" >&2
        echo "  ([A-Za-z0-9_.:/-]), so NO GO record could carry its 'branch/<name>' key. DROPPING the" >&2
        echo "  branch key and proceeding on the PR key alone — degraded key, not an anomaly; rc" >&2
        echo "  unchanged. (The charset is promotion-verify.sh's own, reused rather than widened.)" >&2
      else
        _scope_keys="${_scope_keys:+$_scope_keys }branch/$_cb_head_branch"
        _record_key="branch/$_cb_head_branch"
      fi
    fi
  fi
  [ -n "$_scope_keys" ] || return 1
  _keys_display="$(printf '%s\n' "$_scope_keys" | sed 's/ / or /g')"
  return 0
}

# _gov_diff_shape_guard — THE GOVERNANCE ARM's anti-laundering predicate (C8). The graded change's
# CUMULATIVE file list must be a SUBSET of the governance set. Returns 0 = the shape is honest;
# 2 = DEFECTIVE (reason on stderr, in the shape check_design_record's callers already render).
#
# ⚠️ THE FILE LIST HAS ONE DERIVATION AUTHORITY, AND IT IS NOT THIS FILE. It is read from
# `promotion-readiness.sh --changed-files`, the mode added with this arm for exactly this consumer.
# Re-deriving it here with a local `git diff` would be the SIXTH DERIVATION the header already refuses
# for the change-CLASS — and it would be defeated on day one: without `--no-renames`, a
# `git mv .github/workflows/ci.yml docs/architecture/x-meta-control-y.md` emits ONLY the destination,
# the out-of-set SOURCE vanishes from the set, and a workflow DELETION launders through the governance
# lane while the class derivation (which does pass --no-renames) still sees it. Class and guard are
# computed over the SAME set by construction; that is the point of the seam.
#
# ⚠️ FAIL CLOSED ON AN UNDERIVABLE SET, and NOT by the containment-leg-2 precedent. Leg 2 discloses and
# SKIPS when no base resolves, because it is one of two containment legs and the other still bites.
# This guard has no sibling: it is the ONLY thing standing between "I recorded a governance GO" and
# "…so my workflow edit rode along", so a skip greens precisely the property the arm exists for. The
# cure is cheap and named in the refusal (`fetch-depth: 0`), and governance PRs exist only on a repo
# that runs this kit's own CI, which already fetches full history for the gate's job.
_gov_diff_shape_guard() {
  _gds_rc=0
  # SWAS-1258: the same scrub derive_class applies (arguments, not env), and the same --trunk. Without
  # the scrub a stray KIT_ADAPTERS_DIR / KIT_UNION_LIB / KIT_TRUNK would reach this child too.
  # SWAS-1292: under --target the child lists the TARGET's change-set with this gate's mode (and the write
  # remote only when one was named, E5).
  _gds_list="$( env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB -u KIT_TRUNK sh "$DIR/conformance/promotion-readiness.sh" ${TGT:+--target "$TGT" --mode "$G_MODE"} ${G_REMOTE:+--remote "$G_REMOTE"} ${CB_TRUNK:+--trunk "$CB_TRUNK"} --changed-files 2>/dev/null )" || _gds_rc=$?
  if [ "$_gds_rc" -ne 0 ]; then
    echo "FAIL: ceremony-binding — GOVERNANCE DIFF-SHAPE: the change-set could not be DERIVED" >&2
    echo "      (conformance/promotion-readiness.sh --changed-files exited $_gds_rc), so the governance" >&2
    echo "      arm's ONLY anti-laundering predicate could not run. FAIL CLOSED: skipping it would pass" >&2
    echo "      exactly the property this arm exists to prove." >&2
    echo "      CURE: give the checkout a base history — 'fetch-depth: 0' on actions/checkout (the" >&2
    echo "      kit's own gate job already does this), or run where origin/main or main resolves." >&2
    echo "      If your trunk is not 'main', pass --trunk <your trunk branch>: the ladder names only" >&2
    echo "      origin/main and main, so a deeper clone alone cannot help there." >&2
    return 2
  fi
  _gds_bad=""; _gds_n=0
  # HEREDOC, NOT A PIPE: the loop must run in THIS shell or the escaping-path list dies with the
  # subshell and the guard reports a clean set for a dirty one (the file's own `while | read` trap).
  while IFS= read -r _gds_p; do
    [ -n "$_gds_p" ] || continue
    if _gov_path_in_set "$_gds_p"; then continue; fi
    _gds_n=$((_gds_n + 1))
    _gds_bad="$_gds_bad
        $_gds_p"
  done <<GOV_SET_EOF
$_gds_list
GOV_SET_EOF
  # `if`, never `[ … ] && return 0`: under `set -e` a false `&&` list is itself a non-zero command and
  # would kill the run before the refusal below could be printed (this file has paid that price).
  # CB_GOV_SUBSET_JUDGED is set ON THIS PATH ONLY — the one place where a real list was really walked.
  # The verdict's "SUBSET of the governance set" line is gated on it, so a guard neutered to `return 0`
  # cannot keep printing the claim: the sentence becomes evidence that the judgment happened, instead
  # of an unconditional label. (Build review LOW-6: a leg must assert only what it measures.)
  if [ "$_gds_n" -eq 0 ]; then CB_GOV_SUBSET_JUDGED=1; return 0; fi
  echo "FAIL: ceremony-binding — GOVERNANCE DIFF-SHAPE: $_gds_n path(s) in this change are OUTSIDE the" >&2
  echo "      governance set, so this is not a PURE governance-record change and a 'gate: governance'" >&2
  echo "      GO cannot carry it:" >&2
  printf '%s\n' "$_gds_bad" >&2
  echo "      The governance set is: BACKLOG.md · $CB_GOV_GLOB · docs/governance/DECISIONS.md ·" >&2
  echo "      docs/governance/.meta-control-last · docs/governance/meta-control-log.md ·" >&2
  echo "      docs/kit-internals/meta-control.md · skills/*/SKILL.md · $CB_DESIGN_GLOB ·" >&2
  echo "      docs/plans/YYYY-MM-DD-*.md · docs/reviews/YYYY-MM-DD-*.md" >&2
  echo "      CURE — SPLIT YOUR CURES: route each payload change to its own boarded, designed slice," >&2
  echo "      or record a '--gate design' GO for the payload and let the DESIGN arm judge it. Mixing" >&2
  echo "      routed control-plane cures into a panel PR is the anti-pattern this arm refuses; the" >&2
  echo "      steward's charter routes findings to rows, it does not apply arbitrary cures in place." >&2
  return 2
}

# THE RECORD SPLITTER (SWAS-323): a note is a LIST of records. A record starts at a header line `record: promotion ` or
# `land: promotion ` (a `land:` record is of another type that no GO reader takes), and the blank lines between
# records are dropped, so each record's bytes are exactly what `record` composed. The note is DEFECTIVE, and holds NO record at
# all (so it binds nothing: fail closed), when its first line is not a header (D1), a non-blank line is not `key: value` (D2), or
# a key repeats inside one record (D3: the matcher greps every line while other readers take `head -1`, so a repeat would let
# them judge different values). Out = `bad` (1 when defective), `n` (record count, 0 when defective), `type` or `body` of record
# <k>. KEEP THE TWO IN STEP: scripts/promotion-verify.sh carries this block byte for byte (cell P1).
# BEGIN kit_note_records
kit_note_records() {
  awk -v out="$1" -v k="${2:-0}" '
    function hdr(s) { return s ~ /^(record|land): promotion / }
    NF == 0 { next }
    { if (NR == 1 && !hdr($0)) bad = 1
      if (hdr($0)) { n++; typ[n] = $0; sub(/: .*/, "", typ[n]) } else if (n == 0) bad = 1
      if ($0 !~ /^[A-Za-z0-9_-]+:( |$)/) bad = 1
      else { key = $0; sub(/:.*/, "", key); if ((n, key) in seen) bad = 1; seen[n, key] = 1 }
      if (n > 0) bod[n] = bod[n] $0 "\n" }
    END { if (n > 64) bad = 1
          if (bad) n = 0
          if (out == "bad") print bad + 0; else if (out == "n") print n + 0
          else if (out == "type") print typ[k]; else if (out == "body") printf "%s", bod[k] }'
}
# END kit_note_records
# _cb_unit_load <unit> — a unit is `<annotated object>:<record index>`. Sets _obj, _ri, _rn (the note's record count) and _body
# (that ONE record's lines), so the matcher, the classifier and every downstream leg see one record and never a union (SWAS-323).
_cb_unit_load() {
  _obj="${1%%:*}"; _ri="${1##*:}"
  _un="$(_cbg notes --ref="$NOTES_REF" show "$_obj" 2>/dev/null || true)"
  _rn="$(printf '%s\n' "$_un" | kit_note_records n)"
  _body="$(printf '%s\n' "$_un" | kit_note_records body "$_ri")"
}

# _matches_scope <record-body> — THE matcher, and the ONLY one. 0 (true) when the record carries a
# `scope:` line equal to ANY assembled key. Line-anchored + fixed-string (`grep -qF -x`) for the same
# reason the gate line is: a substring or multi-line pattern turns the binding into an OR that every
# design record satisfies by construction (measured, leg13b).
_matches_scope() {
  # shellcheck disable=SC2086 # deliberate word-split of the key list; see _assemble_scope_keys.
  for _msk in $_scope_keys; do
    if printf '%s\n' "$1" | grep -qF -x "scope: $_msk"; then return 0; fi
  done
  return 1
}

# _matched_key <record-body> — which key this record actually matched, for an honest verdict line
# ("matched on branch/feat/x" is a different fact from "matched on PR-7"). Prints the first hit.
_matched_key() {
  # shellcheck disable=SC2086 # deliberate word-split of the key list; see _assemble_scope_keys.
  for _mkk in $_scope_keys; do
    if printf '%s\n' "$1" | grep -qF -x "scope: $_mkk"; then printf '%s\n' "$_mkk"; return 0; fi
  done
  return 1
}

# _record_gate_type <record-body> — THE gate-value classifier, and the ONLY one (C8). Prints
# `design`, `governance`, or `design+governance`; returns 1 when the record carries neither accepted
# value, which is how every consumer skips a `gate: plan` / `gate: merge` / `gate: DoD` record.
#
# Each value is matched LINE-ANCHORED and FIXED-STRING, for the reason the design leg already carries:
# a substring test would accept `gate: design-review`, `gate: redesign` or `gate: governance-void`
# (and the ledger HAS prior art for an inert value minted exactly that way — `gate: design-void`).
#
# ⚠️ A RECORD CARRYING BOTH IS REPORTED AS BOTH, NEVER RESOLVED HERE. Adjudication by DISQUALIFICATION
# is the whole point: the two arms judge different things (a design basis; a governance basis plus the
# diff-shape guard), so dispatching on whichever line a matcher happened to see first would make the
# verdict a lottery on a hand-minted note — the same class as the #509 sort-order wedge, through a
# different door. check_design_record turns `design+governance` into a DEFECT.
_record_gate_type() {
  _rgt=""
  if printf '%s\n' "$1" | grep -qF -x 'gate: design'; then _rgt="design"; fi
  if printf '%s\n' "$1" | grep -qF -x 'gate: governance'; then
    if [ -n "$_rgt" ]; then _rgt="design+governance"; else _rgt="governance"; fi
  fi
  [ -n "$_rgt" ] || return 1
  printf '%s\n' "$_rgt"
  return 0
}

# render_records — Δ3, THE SINGLE SOURCE of the D-240805-4 judgment-surface render. Emits the
# matched-record visibility block on STDOUT (the caller appends it to $GITHUB_STEP_SUMMARY); the
# per-run log line goes to stderr so the block stays clean. Reads $_scope_keys and $NOTES_REF.
#
# ⚠️ THIS BEHAVIOUR USED TO EXIST THREE TIMES — here, in .github/workflows/ci.yml, and in
# profiles/adopter-gates.yml (B7 design §1.8, measured). It is single-sourced because Δ1 adds a
# SECOND key: a copy that kept matching on the PR key alone would render NOTHING on exactly the PRs
# the branch key enables, i.e. the gate would pass and the owner would click GO with no record in
# view — a D-240805-4 visibility lie manufactured by the fix. The two workflow legs now INVOKE this,
# and conformance/adopter-gates-parity.sh refuses a leg that drops the invocation or regrows a copy.
#
# Every property the inline copies carried is preserved verbatim and for its original reason:
#   * ALL matches, never the first — the gate passes if ANY match survives adjudication, so showing
#     one record could hide a defective sibling behind the survivor (B7 rider).
#   * VERBATIM bodies inside ONE grown fence, never per-field markdown — a record forged through the
#     front door closed a code span with its own backtick and emitted `<br>`, rendering a SECOND,
#     stronger-looking `approved-by` line (measured, B2 sec H2).
#   * An 8 KB bound that is TOTAL ACROSS RECORDS, with the cut ANNOUNCED — GitHub drops a whole
#     step summary past 1 MiB, and one forged field measured 1,601,670 bytes, so an unbounded render
#     hides the record by VOLUME; a silent truncation hides it just as well (self-review finding 4).
#
# SWAS-392 (design section 4, F5/N5): an INHERITED-form record (basis `<P>:<path>`) quotes a GO that was
# given elsewhere, and with only the 8 KB ledger-order fence a parent could be cut off by volume. So:
#   * an "inherited parents" block is printed AHEAD of the fence, one line per inherited child — the
#     child sha, P, and the parent's scope, kit-row, approved-by and go-by (each field cut at 120 bytes).
#     Lines whose parent resolves come first, then `NO PARENT RECORD AT <P>` lines (unresolved commit |
#     no note), each group in ledger order; the block has its own 2 KB bound with an ANNOUNCED cut that
#     takes the unresolved tail first, and its own grown fence;
#   * each resolved parent's full record follows its child INSIDE the main fence, labelled
#     `--- inherited parent <P40> of record <child> ---` (the 8 KB total bound is unchanged).
_rr_fence_for() {   # <text> -> a backtick fence longer than the longest backtick run in the text
  _rf_run=$(printf '%s\n' "$1" | LC_ALL=C awk '
    { n = 0
      for (i = 1; i <= length($0); i++) {
        if (substr($0, i, 1) == "`") { n++; if (n > m) m = n } else { n = 0 }
      } }
    END { print m + 0 }')
  case "$_rf_run" in ''|*[!0-9]*) _rf_run=8192 ;; esac
  _rf_fence='```'
  while [ "${#_rf_fence}" -le "$_rf_run" ]; do _rf_fence="$_rf_fence"'`'; done
  printf '%s' "$_rf_fence"
}
_rr_cut120() {   # control characters stripped FIRST (F-6), then cut at 120 bytes
  printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]' | LC_ALL=C cut -c1-120
}
render_records() {
  _rr_nl=$(printf '\nX'); _rr_nl=${_rr_nl%X}   # a literal newline
  _rr_body=''; _rr_matched=0; _rr_ok=''; _rr_bad=''
  if _cbg rev-parse -q --verify "refs/notes/$NOTES_REF" >/dev/null 2>&1; then
    for _rr_obj in $(_cbg notes --ref="$NOTES_REF" list 2>/dev/null | awk '{print $2}'); do
      # SWAS-323: a note is a LIST of records; each GO record is matched and rendered alone, labelled with its place in the note.
      _rr_note="$(_cbg notes --ref="$NOTES_REF" show "$_rr_obj" 2>/dev/null || true)"
      _rr_n="$(printf '%s\n' "$_rr_note" | kit_note_records n)"; _rr_k=0
      while [ "$_rr_k" -lt "$_rr_n" ]; do
      _rr_k=$((_rr_k + 1))
      [ "$(printf '%s\n' "$_rr_note" | kit_note_records type "$_rr_k")" = record ] || continue
      _rr_b="$(printf '%s\n' "$_rr_note" | kit_note_records body "$_rr_k")"
      # BOTH accepted gate values, LABELLED BY TYPE — and the label is derived HERE, inside the single
      # source, never in a workflow (the parity lock refuses a regrown workflow-side matcher, and a
      # copy that learned only `design` would render NOTHING on exactly the PRs the governance arm
      # enables: the gate green, the owner clicking GO with no record in view. That is the
      # D-240805-4 visibility lie the single-sourcing exists to prevent, and it is why the render
      # learns the new value in the SAME change that teaches the gate).
      _rr_type="$(_record_gate_type "$_rr_b")" || _rr_type=""
      [ -n "$_rr_type" ] || continue
      _matches_scope "$_rr_b" || continue
      _rr_matched=$((_rr_matched + 1))
      _rr_inh_rec=''
      _rr_bs="$(printf '%s\n' "$_rr_b" | sed -n 's/^basis: //p' | head -1)"
      if [ "$_rr_type" = design ] && printf '%s\n' "$_rr_bs" | grep -Eq '^[0-9a-fA-F]{7,40}:'; then
        _rr_pw="${_rr_bs%%:*}"
        _rr_p40="$(_cbg rev-parse -q --verify "${_rr_pw}^{commit}" 2>/dev/null)" || _rr_p40=''
        _rr_pn=''
        if [ -n "$_rr_p40" ]; then
          _rr_pn="$(_cbg notes --ref="$NOTES_REF" show "$_rr_p40" 2>/dev/null)" || _rr_pn=''
          # the picker reads the child through the judging globals; save them and put them back, so the render never leaks into a judgment (S6)
          _rr_sv_body="${_body-}"; _rr_sv_path="${_ip_path-}"; _rr_sv_w="${_ip_w-}"
          _body="$_rr_b"; _ip_path="${_rr_bs#*:}"; _ip_w="$_rr_pw"; _rr_pn="$(_ip_pick_parent "$_rr_pn")"
          _body="$_rr_sv_body"; _ip_path="$_rr_sv_path"; _ip_w="$_rr_sv_w"
          if [ "$_rr_pn" = AMBIGUOUS ]; then _rr_pn=''; fi
        fi
        if [ -n "$_rr_pn" ]; then
          _rr_f1="$(_rr_cut120 "$(printf '%s\n' "$_rr_pn" | sed -n 's/^scope: //p' | head -1)")"
          _rr_f2="$(_rr_cut120 "$(printf '%s\n' "$_rr_pn" | sed -n 's/^kit-row: //p' | head -1)")"
          _rr_f3="$(_rr_cut120 "$(printf '%s\n' "$_rr_pn" | sed -n 's/^approved-by: //p' | head -1)")"
          _rr_f4="$(_rr_cut120 "$(printf '%s\n' "$_rr_pn" | sed -n 's/^go-by: //p' | head -1)")"
          # SWAS-1297: a contributor-mode parent is named by hash and file name, never by a path (the part after `<P>:` is `sha256:<hex> design/<name>.md`).
          _rr_hf=""
          if [ "$_cb_contrib" -eq 1 ] && kit_basis_parse "${_rr_bs#*:}"; then
            _rr_hf=" hash $(printf '%.12s' "$KB_HEX") file design/${KB_NAME#design/}"
          fi
          _rr_ok="${_rr_ok:+$_rr_ok$_rr_nl}record $_rr_obj inherits $_rr_pw: scope $_rr_f1 kit-row $_rr_f2 approved-by $_rr_f3 go-by $_rr_f4$_rr_hf"
          _rr_inh_rec="--- inherited parent $_rr_p40 of record $_rr_obj ---${_rr_nl}${_rr_pn}"
        else
          _rr_why='unresolved commit'; if [ -n "$_rr_p40" ]; then _rr_why='no note'; fi
          _rr_bad="${_rr_bad:+$_rr_bad$_rr_nl}record $_rr_obj: NO PARENT RECORD AT $(_rr_cut120 "$_rr_pw") ($_rr_why)"
        fi
      fi
      if [ -z "$_rr_body" ]; then
        _rr_body="--- record $_rr_obj ($_rr_k of $_rr_n) [$_rr_type] ---${_rr_nl}${_rr_b}"
      else
        _rr_body="${_rr_body}${_rr_nl}--- record $_rr_obj ($_rr_k of $_rr_n) [$_rr_type] ---${_rr_nl}${_rr_b}"
      fi
      if [ -n "$_rr_inh_rec" ]; then _rr_body="${_rr_body}${_rr_nl}${_rr_inh_rec}"; fi
      done
    done
  fi
  if [ -z "$_rr_body" ]; then
    printf '%s\n' 'ceremony-binding: PASS/N-A with no scoped design record (ordinary change-class) — nothing to render.'
    return 0
  fi
  # awk, not `head -c`: `printf | head -c` SIGPIPEs the writer, which under `-o pipefail` aborts the
  # render and drops the record for a THIRD reason. LC_ALL=C so length() counts BYTES (a byte cap).
  _rr_trunc=0
  if [ "$(printf '%s' "$_rr_body" | LC_ALL=C wc -c | tr -d ' ')" -gt 8192 ]; then
    _rr_body=$(printf '%s\n' "$_rr_body" | LC_ALL=C awk -v max=8192 '
      used < max {
        if (used + length($0) + 1 > max) { printf "%s", substr($0, 1, max - used); exit }
        print $0; used += length($0) + 1
      }')
    _rr_trunc=1
  fi
  # FENCE-IN-BODY GUARD, ONE awk pass: the fence must be LONGER than the longest backtick RUN in the
  # body, so no ledger content can close it. The grow-and-rescan loop this replaced forked `grep`
  # once per backtick over author-controlled input (measured 9s on a 2,000-backtick body); a render
  # nobody waits for is not visibility. Fail-safe: an unusable run length yields the LONGEST fence.
  _rr_fence="$(_rr_fence_for "$_rr_body")"
  printf '%s\n' "## ceremony-binding — the design/governance-gate GO record(s) this merge rides on ($_rr_matched matched, rendered up to the 8 KB total bound)" ''
  if [ -n "$_rr_ok$_rr_bad" ]; then
    # THE INHERITED-PARENTS BLOCK: ahead of the fence, resolved first, its own 2 KB bound (announced cut,
    # unresolved tail first) and its own fence grown over its own content.
    _rr_blk="$_rr_ok"
    if [ -n "$_rr_bad" ]; then _rr_blk="${_rr_blk:+$_rr_blk$_rr_nl}$_rr_bad"; fi
    _rr_btrunc=0
    if [ "$(printf '%s' "$_rr_blk" | LC_ALL=C wc -c | tr -d ' ')" -gt 2048 ]; then
      _rr_blk=$(printf '%s\n' "$_rr_blk" | LC_ALL=C awk -v max=2048 '
        used < max {
          if (used + length($0) + 1 > max) { printf "%s", substr($0, 1, max - used); exit }
          print $0; used += length($0) + 1
        }')
      _rr_btrunc=1
    fi
    _rr_bfence="$(_rr_fence_for "$_rr_blk")"
    printf '%s\n' '### inherited parents (a record in the `<P>:<path>` form quotes a GO given elsewhere; resolved parents first)' ''
    printf '%s\n' "$_rr_bfence" "$_rr_blk" "$_rr_bfence"
    if [ "$_rr_btrunc" = 1 ]; then
      printf '%s\n' '' '**(inherited-parents block truncated at 2 KB — unresolved parents are cut first; read the ledger: `git notes --ref='"$NOTES_REF"' show <sha>`)**'
    fi
    printf '%s\n' ''
  fi
  printf '%s\n' "$_rr_fence" "$_rr_body" "$_rr_fence"
  if [ "$_rr_trunc" = 1 ]; then
    printf '%s\n' '' "**(truncated at 8 KB TOTAL across all $_rr_matched record(s) — read the full ledger: \`git notes --ref=$NOTES_REF show <sha>\`)**"
  fi
  printf '%s\n' '' "_Matched on: $_keys_display (a design or governance GO binds by \`scope: PR-<n>\` OR \`scope: branch/<head-branch>\`; each record above is tagged with the gate value it carries, and a record tagged \`design+governance\` is DEFECTIVE by disqualification, never adjudicated by whichever line was read first). Every record above is reproduced VERBATIM from the ledger, inside one code fence: nothing in it renders as markdown, so a field cannot forge a second one. The gate passes if ANY matching record survives adjudication — a defective sibling is SHOWN here, not hidden behind the survivor, within the 8 KB total bound; past it, the cut is announced and the ledger command shows the rest. Record bodies can contain separator-lookalike text; the header's matched-count is authoritative. A note **binds**, it does not **authenticate** — this render exists so a minted record walks into the owner's field of view before the click (\`D-240805-4\`)._"
  echo "ceremony-binding: $_rr_matched matched record(s) rendered into the step summary." >&2
  return 0
}

# _cb_target_entry <path as given> — the --target entry (SWAS-1292, P4a-1; design §2A-§2C, errata E1/E2/E5).
# Validates the path, names the write remote, derives the gate's mode ONCE (kit_gate_mode, one forge read), and
# refuses an adopted foreign target. Sets TGT, G_REMOTE, G_MODE and _cb_gsha (the graded head's full sha), then
# prints the verdict identity (I7). rc 0, or rc 2 with one stderr line; NEITHER message names a path in the target.
# The lib is sourced HERE and only here, so a run without --target never loads it and never calls kit_mode.
_cb_target_entry() {
  _cte_lib="$DIR/scripts/kit-mode-lib.sh"
  if ! command -v kit_gate_mode >/dev/null 2>&1; then
    if [ ! -r "$_cte_lib" ]; then
      echo "ceremony-binding: --target needs scripts/kit-mode-lib.sh, which cannot be read; refusing (fail closed)." >&2
      return 2
    fi
    # shellcheck disable=SC2034 # read by the lib's probe, which re-runs the lib by this path
    KM_LIB="$_cte_lib"
    # shellcheck disable=SC1090 # a computed path
    if ! . "$_cte_lib"; then
      echo "ceremony-binding: scripts/kit-mode-lib.sh failed to load; refusing --target (fail closed)." >&2
      return 2
    fi
  fi
  _cte_top="$(kit_target_ok "$1")" || return 2
  TGT="$_cte_top"
  # The write remote. A failure means UNION (never a narrower set): kit_gate_remote prints its own recovery line.
  # The lib validates the name itself (kit_remote_name_ok) and returns 1 on a bad one: no second charset here.
  G_REMOTE="$(kit_gate_remote "$TGT")" || G_REMOTE=""
  G_MODE="$(kit_gate_mode "$TGT" "$G_REMOTE")" || G_MODE=union
  case "$G_MODE" in adopted|contributor|union) ;; *) G_MODE=union ;; esac
  _cte_kit="$(CDPATH='' cd -P -- "$DIR" && pwd -P)" || _cte_kit="$DIR"
  if [ "$G_MODE" = adopted ] && [ "$TGT" != "$_cte_kit" ]; then
    if kit_target_has_kit "$TGT"; then
      echo "ceremony-binding: adopted target: run the target's own gates." >&2
    else
      echo "ceremony-binding: detection says adopted, but this clone carries no kit: check the write remote (T6)." >&2
    fi
    return 2
  fi
  # SWAS-1297 (P4b-1): the contributor arm runs ONLY here, on the mode this entry derived once. In it the ledger is pinned to
  # refs/notes/promotions whatever the environment says (PROMOTION_NOTES_REF is not read), and CB_DESIGN_GLOB is never consulted
  # (the hash form names its own file). Assigned in THIS shell (the entry is never called inside a command substitution).
  _cb_contrib=0
  if [ "$G_MODE" = contributor ]; then _cb_contrib=1; NOTES_REF=promotions; fi
  # O13: the class child diffs the target's HEAD, so the identity's graded sha must BE that HEAD.
  _cb_gsha="$(_cbg rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" || _cb_gsha=""
  _cte_h="$(_cbg rev-parse HEAD 2>/dev/null)" || _cte_h=""
  if [ -z "$_cb_gsha" ] || [ "$_cte_h" != "$_cb_gsha" ]; then
    echo "ceremony-binding: the target's HEAD is not the graded head (or does not resolve); refusing (fail closed)." >&2
    return 2
  fi
  # Set the sensitive globs in THIS shell (never inside a command substitution) so kit_identity_lines reads them.
  kit_sensitive_globs "$TGT" "$G_REMOTE" >/dev/null
  # I7: the verdict identity. The render's stdout IS the step-summary block, so there it goes to stderr; so does it under
  # --print-bound-design, whose stdout is ONE line (SWAS-1297).
  if [ "$_cb_render" -eq 1 ] || [ "$_cb_printbound" -eq 1 ]; then
    kit_identity_lines "$TGT" "$_cb_gsha" "$G_MODE" "$G_REMOTE" >&2 || return 2
  else
    kit_identity_lines "$TGT" "$_cb_gsha" "$G_MODE" "$G_REMOTE" || return 2
  fi
  return 0
}

run_ceremony_binding() {   # $1 = fixture listing ('' = derive from the ambient tree); rest: --scope ID | none
  # $1 is reachable ONLY as a function parameter: selftest() passes a listing in-process, and the
  # dispatcher at the bottom always passes '' — no command-line flag accepts one. Same shape as
  # loop-state's derive_class fixture parameter, and for the same reason: a gate that never
  # implements the flag cannot accept an author-supplied one.
  # ⚠️ `--changed` WAS that flag and is REMOVED — do not revive it under any spelling or enabling
  # switch. It was argv-borne but enabled by env KIT_CB_TEST=1, and in production it was parsed,
  # validated, and silently DISCARDED while the class derived from the AMBIENT tree (T0-03, measured
  # 2026-08-04: the same command line returned rc 0 or rc 1 flipped solely by the environment).
  # Removal per docs/architecture/2026-08-04-ceremony-binding-fixture-flag-design.md (option ii-b);
  # argv `--changed` now falls to the unknown-arg refusal below, rc 2. The env-borne CLASS lives on
  # in the engine's KIT_OBL_TEST, owned by the boarded OBLIGATION-TESTMODE-ENV-FLAG row.
  # `--base` was removed with the ordering predicate (design §4.4). It existed only to drive the
  # merge-base for the ancestry check; with no ordering there is no base to override.
  _cb_changed="$1"; shift
  _cb_scope=""
  _cb_prepush=0
  _cb_head_branch=""
  _cb_base_ref=""
  _cb_render=0
  _cb_trunk=""
  _cb_target=""; _cb_target_set=0
  # SWAS-1297: per-run state, reset here so a value from an earlier in-process call never leaks into this one.
  _cb_contrib=0; _cb_printbound=0; CB_BOUND_HEX=""; CB_BOUND_NAME=""
  # Initialised HERE, not at first use: check_design_record reads both under `set -u`, and a path that
  # reached it with either unset would die with no diagnostic (this file has paid that price twice).
  _mb_base=""; _contain_state="reachable-only (leg 2 not evaluated)"
  # Same reason, C8: the verdict reads it under `set -u`, and an unset value would kill the run with
  # no diagnostic on the one path that is supposed to be a PASS.
  CB_RECORD_TYPE="design"; CB_GOV_SUBSET_JUDGED=0; CB_INH_DESC=""
  CB_DIAL='unset'   # SWAS-1375: the dial, read once per run by cb_dial_read (comment | unset | unreadable)
  while [ $# -gt 0 ]; do
    case "$1" in
      # --pre-push — B2 Δ1′ (docs/architecture/2026-08-07-b2-go-records-prepush-design.md §3a): the
      # git hook's read-only mode. IDENTICAL to the CI predicate in every leg; the ONE difference is
      # WHICH SCOPE KEY binds the record to the change — CI passes `--scope PR-<n>`, this mode
      # DERIVES `branch/<current-branch>` (prepush_scope_key, owner ruling D11). That is what lets a
      # design GO bind BEFORE a PR exists (design S3: prebuild scopes are destroyed at re-record,
      # one sha one note) while still being a predicate that CAN REFUSE.
      # ⚠️ THE SCOPE LEG IS NOT WIDE, AND MUST NOT BE RE-WIDENED. The first build of Δ1 accepted any
      # '^gate: design$' record; on a ledger holding one surviving design record that is PERMANENTLY
      # GREEN (measured: B3's record satisfied a B2 push on the real 107-record ledger) — the same
      # configuration ci.yml describes in the kit's own words, and a leg that cannot refuse fails the
      # 2026-08-02 owner ruling. Withdrawn, with legP1b as its standing regression case.
      # rc contract unchanged: 0 pass/N-A · 1 WAITING (no record for this key) · 2 anomaly.
      # CEILING (bind-not-authenticate, restated where the leg lives): a git note BINDS, it does
      # not AUTHENTICATE (scripts/promotion-verify.sh:38-44) — an agent running under the owner's
      # git identity can mint a front-door record and no local mechanism can distinguish it.
      # PREVENTION IS NOT CLAIMED. The full disposition is: the subagent-brief ledger-write
      # prohibition (process) + the guard's raw-ledger-write deny (the back door) + the record
      # rendered VERBATIM at the CI judgment surface (visibility) — D-240805-3 / D-240805-4.
      --pre-push) _cb_prepush=1; shift ;;
      # `--scope` is a PRODUCTION argument, not a fixture flag: it is what BINDS the GO record to THIS
      # change. CI supplies the PR number. Argument-borne per the banked "arguments, not env" ruling.
      --scope)
        [ $# -ge 2 ] || { echo "ceremony-binding: --scope needs a value" >&2; return 2; }
        # VALIDATE AT THE BOUNDARY. `grep -F` treats a NEWLINE in the pattern string as a pattern
        # SEPARATOR, so a multi-line scope becomes an OR — and since every design record carries
        # `gate: design` by construction, `--scope "$(printf 'PR-9\ngate: design')"` matched
        # unconditionally and bypassed the binding entirely (reproduced by security review).
        # Not reachable from this repo's CI (a PR number is an integer), but `--scope` is a PRODUCTION
        # argument in a check adopters copy into their own CI, where it may be wired from a ticket id or
        # a PR title. Reject-by-default, the same rule promotion-verify.sh applies to the same field.
        if _scope_charset_bad "$2"; then
          echo "ceremony-binding: --scope must be non-empty and may contain only" >&2
          echo "  [A-Za-z0-9_.:/-] — got a value with a disallowed character (refused)." >&2
          return 2
        fi
        _cb_scope="$2"
        shift 2 ;;
      # `--head-branch` (BRANCH-SCOPE-END-TO-END Δ1) — the SECOND key's raw material, and the ONE
      # argument on this surface whose value is chosen by whoever opens the PR (`github.head_ref`).
      # DELIBERATELY NOT REFUSED AT THE BOUNDARY, unlike --scope: a name outside the record format's
      # charset cannot express a key, so there is nothing to refuse — the key is DROPPED (disclosed)
      # and the run proceeds on the PR key alone. Refusing instead would hand any fork author an rc-2
      # red on our gate by naming a branch `feat/a b`, which is a denial-of-service through an input
      # we already know can carry no record. The charset test itself is the SAME _scope_charset_bad
      # --scope uses, so no new charset hole is opened by the second key.
      --head-branch)
        [ $# -ge 2 ] || { echo "ceremony-binding: --head-branch needs a value" >&2; return 2; }
        _cb_head_branch="$2"
        shift 2 ;;
      # `--base-ref` (BRANCH-SCOPE-END-TO-END Δ2, fix round 1) — the history containment LEG 2 measures
      # "already integrated" against. CI passes `github.base_ref` (the PR's target branch) the same way
      # it passes the head branch: env-bound, argument-borne, never interpolated into a run: line.
      # It selects NO records — it only names a basis — which is why, unlike --head-branch, it is NOT
      # refused alongside --pre-push: the hook simply has a default (the locally-derived branch) and a
      # caller may pin the same thing explicitly. Unusable values are disposed of in containment_base
      # (disclosed skip, rc unchanged), not at this boundary, for --head-branch's reason.
      --base-ref)
        [ $# -ge 2 ] || { echo "ceremony-binding: --base-ref needs a value" >&2; return 2; }
        _cb_base_ref="$2"
        shift 2 ;;
      # `--trunk NAME` (SWAS-1258) — the trunk branch the change CLASS and the governance file list are
      # derived against, for a repo whose trunk is not `main`. An ARGUMENT, never read from the
      # environment (the banked "arguments, not env" rule): CI passes the repo's default branch or its
      # KIT_TRUNK variable as this value. An EMPTY value reads as absent (today's `origin/main`, then
      # `main`). A malformed or unresolvable name is refused by promotion-readiness.sh as a derive
      # failure, which this gate fails closed on. Unlike --base-ref it NEVER selects a record or the
      # containment basis, and the PR's own base is never a trunk (the author chooses it).
      # It is also the default branch for the DESIGN_GO_ACT dial (SWAS-1375): the default branch, for
      # containment and the DESIGN_GO_ACT dial.
      --trunk)
        [ $# -ge 2 ] || { echo "ceremony-binding: --trunk needs a branch name" >&2; return 2; }
        _cb_trunk="$2"
        shift 2 ;;
      # `--render` (Δ3) — NOT a gate run: it emits the matched-records visibility block on stdout for
      # $GITHUB_STEP_SUMMARY and makes NO verdict. It exists so the D-240805-4 render has ONE
      # implementation instead of the three copies the B7 design §1.8 measured (this matcher + two
      # inline workflow copies) — teaching the gate a second key without single-sourcing would have
      # made the render silently blind on exactly the PRs the second key enables.
      --render) _cb_render=1; shift ;;
      # `--print-bound-design` (SWAS-1297, P4b-1, PE3) — READ-ONLY, valid only with --target in contributor mode (checked below). It runs
      # the whole adjudication and, only on a survivor, prints ONE line, the bound design's records-relative name and sha256; it never
      # prints a temp path and never a pass line, and any refusal exits nonzero with NOTHING on stdout. review-lane's rule 9 consumes it.
      --print-bound-design) _cb_printbound=1; shift ;;
      # `--target <abs toplevel>` (SWAS-1292, P4a-1) — grade that clone instead of the checkout this script
      # lives in. At most once; validated at the entry below, before anything else runs. An argument, never
      # read from the environment.
      --target)
        [ $# -ge 2 ] || { echo "ceremony-binding: --target needs an absolute path" >&2; return 2; }
        if [ "$_cb_target_set" -eq 1 ]; then echo "ceremony-binding: --target may be given at most once" >&2; return 2; fi
        _cb_target="$2"; _cb_target_set=1
        shift 2 ;;
      *) echo "ceremony-binding: unknown arg '$1'" >&2; return 2 ;;
    esac
  done
  # Assigned UNCONDITIONALLY, so a value from an earlier in-process call never leaks into this one.
  CB_TRUNK="$_cb_trunk"
  TGT=""; G_MODE=""; G_REMOTE=""; _cb_gsha=""
  # --scope and --pre-push are mutually exclusive, REFUSED rather than reconciled: the pre-push key
  # is DERIVED (D11's single-derivation rule), so honouring a supplied scope would silently run a
  # DIFFERENT predicate than the caller asked --pre-push for, and ignoring it would misrepresent
  # what was checked. rc 2 — an anomaly (a broken wiring), never a wait.
  if [ "$_cb_prepush" -eq 1 ] && [ -n "$_cb_scope" ]; then
    echo "ceremony-binding: --scope cannot be combined with --pre-push — the pre-push scope key is" >&2
    echo "  DERIVED (branch/<current-branch>), never supplied. Run the CI predicate with --scope," >&2
    echo "  or --pre-push alone." >&2
    return 2
  fi
  # SAME RULE, SAME REASON, for the two arguments Δ1/Δ3 add. --pre-push DERIVES its one key from the
  # checked-out branch, so a supplied --head-branch would either be silently ignored (misrepresenting
  # what was checked) or honoured (running a different predicate than --pre-push names). And --render
  # makes no verdict, so pairing it with the hook mode would produce a run that neither renders a
  # CI key nor gates. Both are broken wirings: rc 2, never a wait.
  if [ "$_cb_prepush" -eq 1 ] && [ -n "$_cb_head_branch" ]; then
    echo "ceremony-binding: --head-branch cannot be combined with --pre-push — the pre-push scope key" >&2
    echo "  is DERIVED from the checked-out branch (D11's single-derivation rule), never supplied." >&2
    return 2
  fi
  if [ "$_cb_prepush" -eq 1 ] && [ "$_cb_render" -eq 1 ]; then
    echo "ceremony-binding: --render cannot be combined with --pre-push — the render is the CI" >&2
    echo "  judgment-surface block (D-240805-4) and makes no verdict; --pre-push is a predicate." >&2
    return 2
  fi
  if [ "$_cb_printbound" -eq 1 ] && { [ "$_cb_render" -eq 1 ] || [ "$_cb_target_set" -eq 0 ]; }; then
    echo "ceremony-binding: --print-bound-design needs --target (contributor mode) and cannot be combined with --render." >&2
    return 2
  fi
  # ---- SWAS-1292: the --target entry, before any git read of the graded repository.
  if [ "$_cb_target_set" -eq 1 ]; then
    _cbt_rc=0; _cb_target_entry "$_cb_target" || _cbt_rc=$?
    if [ "$_cbt_rc" -ne 0 ]; then return 2; fi
  fi
  # ---- SWAS-1297 (P4b-1): the contributor arm's run-level rules. The scope key is DERIVED from the checked-out branch (OQ4, the pre-push
  # key), never supplied: --scope and --head-branch are refused, and a detached HEAD is refused with "check out the work branch" by
  # the key assembler. --print-bound-design exists only here.
  if [ "$_cb_contrib" -eq 1 ]; then
    if [ -n "$_cb_scope" ] || [ -n "$_cb_head_branch" ]; then
      echo "ceremony-binding: --scope and --head-branch are not accepted in contributor mode: the GO is keyed on the checked-out" >&2
      echo "  branch (branch/<name>), which this gate derives from the clone. Drop the flag." >&2
      return 2
    fi
    # R1: leg 2's base is never caller-chosen here (a 40-hex sha, refs/heads/* or a local branch would move it); it comes only from
    # refs/remotes/<write remote>/<trunk>, read as an exact ref by containment_base.
    if [ -n "$_cb_base_ref" ]; then
      echo "ceremony-binding: --base-ref is not accepted in contributor mode: containment leg 2 measures against the write remote's own" >&2
      echo "  trunk (refs/remotes/<remote>/<trunk>), which this gate reads from the clone. Drop the flag." >&2
      return 2
    fi
    _cb_prepush=1
  fi
  if [ "$_cb_printbound" -eq 1 ] && [ "$_cb_contrib" -ne 1 ]; then
    echo "ceremony-binding: --print-bound-design is valid only for a contributor-mode target (refused; nothing printed)." >&2
    return 2
  fi

  # ---- Δ3 THE RENDER, dispatched BEFORE applicability and deliberately so: it makes no verdict, so
  # it must not inherit the gate's N-A early return (an `ordinary` change would otherwise write
  # "no design artifact required" into $GITHUB_STEP_SUMMARY instead of the render's own honest
  # "nothing to render" line). Its stdout IS the summary block; every diagnostic it emits goes to
  # stderr so the block cannot be polluted by one.
  if [ "$_cb_render" -eq 1 ]; then
    _ask_rc=0; _assemble_scope_keys || _ask_rc=$?
    if [ "$_ask_rc" -ne 0 ]; then
      echo "ceremony-binding --render: no usable scope key (pass --scope and/or an expressible" >&2
      echo "  --head-branch). Refusing to render an unbound set of records." >&2
      return 2
    fi
    render_records
    return 0
  fi

  # ---- Applicability: derive the class via the single hardened authority, fail CLOSED.
  if [ -n "$_cb_changed" ]; then
    _cls="$(derive_class --changed "$_cb_changed")" || _cls=""
  else
    _cls="$(derive_class)" || _cls=""
  fi
  if [ -z "$_cls" ]; then
    echo "FAIL: ceremony-binding — change-class is UNDERIVABLE; refusing to classify (fail closed)." >&2
    # rc 2, not 1 (WAITING-GATES-RENDER-AS-RED, design §8.3/§9.3). The gate evaluated NOTHING here, which
    # is anomalous — rc 1 is reserved for "a human has not recorded the GO yet", the one state that is a
    # normal stage of healthy work. Rendering this as the waiting yellow would tell an operator to go ask
    # for an approval when the real problem is that the classifier could not run.
    return 2
  fi
  if [ "$_cls" = "ordinary" ]; then
    if [ "$_cb_printbound" -eq 1 ]; then
      echo "ceremony-binding: --print-bound-design: change-class 'ordinary' owes no design GO, so no design is bound (refused, never a pass)." >&2
      return 2
    fi
    echo "N-A: ceremony-binding — change-class 'ordinary'; no design artifact required."
    return 0
  fi
  # SWAS-1297 (P4b-1, PE1): a sensitive or control-plane head in `union` mode (the mode could not be verified) fails CLOSED. A union repo may
  # be adopted, where committed records are owed; accepting the hash form there would let a sensitive change skip them. An ordinary union
  # head is N-A above, as before.
  if [ -n "$TGT" ] && [ "$G_MODE" = union ]; then
    echo "CONTRIB-MODE-UNVERIFIED: the mode is not known; rerun when the remote answers" >&2
    return 2
  fi

  # ---- The DESIGN GATE record: a `--gate design` GO must exist in refs/notes/promotions.
  # Matched LINE-ANCHORED (`^gate: design$`), never as a substring: a substring test would accept
  # `gate: design-review` or `gate: redesign` and let an unrelated record satisfy this gate. Same
  # discipline as promotion-verify.sh rejecting a mid-string `[signed: gpg]` decoy.
  # THE RECORD MUST BE BOUND TO **THIS** CHANGE (amendment §4.3, security HIGH-1). Selecting the first
  # `gate: design` record in the ledger was a full bypass: an unrelated design doc merged to trunk is an
  # ancestor of every later commit, so the ordering predicate (WITHDRAWN — see the tombstone below) went
  # vacuously true and ANY future control-plane PR passed with no design and no record of its own. The
  # scope id is what binds record to change; without it this gate stops exactly one merge — its own.
  # Scope is REQUIRED in CI mode only — --pre-push DERIVES its key (D11; prepush_scope_key above).
  # Everything else without a scope stays the rc-2 anomaly it always was.
  if [ "$_cb_prepush" -eq 0 ] && [ -z "$_cb_scope" ] && [ -z "$_cb_head_branch" ]; then
    echo "FAIL: ceremony-binding — no --scope supplied; refusing to match a GO record to this change" >&2
    echo "      by guesswork (fail closed). CI passes the PR number; locally pass --scope <id>." >&2
    # rc 2 (design §9.3, review finding). Left at 1 this renders as normal waiting, which is exactly
    # backwards: with no scope the gate did not evaluate ANYTHING. The live route is a broken CI wiring
    # or an empty PR number yielding the charset-legal scope `PR-`, and that must be investigated, not
    # read as "the owner has not got round to the GO yet".
    return 2
  fi
  # ---- THE SCOPE KEYS (B2 Δ1′, widened by Δ1). ONE assembler, ONE matcher, ONE record search serve
  # BOTH modes AND the render — same loop, same check_design_record, same verdict partition, no fork
  # of the predicate. The mode decides only WHICH KEYS bind record to change.
  _ask_rc=0; _assemble_scope_keys || _ask_rc=$?
  if [ "$_ask_rc" -ne 0 ]; then
    if [ "$_ask_rc" -eq 1 ]; then
      echo "FAIL: ceremony-binding — no --scope supplied, and the --head-branch given cannot express a" >&2
      echo "      scope key, so there is NO key to match a GO record on (fail closed)." >&2
    fi
    return 2
  fi

  # ── B7 RIDER — NO-SHADOWING (the #509 wedge, measured 2026-08-08). The loop below COLLECTS
  # every scope-matching record instead of breaking on the first: the ledger iterates in
  # annotated-SHA order and same-key duplicates exist legitimately (`notes add -f` overwrites only
  # same-SHA re-records; PR-433/PR-439 both carry live same-key pairs), so a first-match break made
  # the verdict a SORT-ORDER LOTTERY — a defective record with a lower annotated sha shadowed a
  # valid same-key record (measured: `00c0…` < `924e…` on #509). Restoring the `break` REDs legR1.
  # NOT FIXED HERE, on purpose: the record→poster race and any new scope key are slice (b)'s job
  # (BRANCH-SCOPE-END-TO-END, owner-ruled split 2026-08-08) — this rider changes ADJUDICATION only.
  _design_note=""; _gate_seen=0; _seen_gov=0; _seen_design=0; _match_count=0; _matches=""; _def_notes=""
  cb_dial_read   # SWAS-1375: once per run, local reads only, before any record is judged
  if _cbg rev-parse -q --verify "refs/notes/$NOTES_REF" >/dev/null 2>&1; then
    for _obj in $(_cbg notes --ref="$NOTES_REF" list 2>/dev/null | awk '{print $2}'); do
      # SWAS-323: the unit is ONE RECORD of the note (a note is a list). Every GO record is read alone, so a `scope:` line of one
      # record and a `gate:` line of another can never combine into a match; a record of another type (a land record) is skipped.
      _note="$(_cbg notes --ref="$NOTES_REF" show "$_obj" 2>/dev/null || true)"
      _rn="$(printf '%s\n' "$_note" | kit_note_records n)"; _ri=0
      # A DEFECTIVE note binds nothing, but one whose raw text carries a `scope:` line for THIS change is not silence: it is an
      # anomaly, reported after the loop as rc 2 (a broken record is red, never the waiting yellow).
      if [ "$(printf '%s\n' "$_note" | kit_note_records bad)" = 1 ] && _matches_scope "$_note"; then _def_notes="$_def_notes $_obj"; fi
      while [ "$_ri" -lt "$_rn" ]; do
      _ri=$((_ri + 1))
      [ "$(printf '%s\n' "$_note" | kit_note_records type "$_ri")" = record ] || continue
      _body="$(printf '%s\n' "$_note" | kit_note_records body "$_ri")"
      # BOTH conditions on the SAME record, each line-anchored. C8: the gate half now accepts EITHER
      # accepted value through the one classifier — a record carrying both is collected here and
      # DISQUALIFIED downstream, never silently routed to one arm.
      _rec_type="$(_record_gate_type "$_body")" || _rec_type=""
      [ -n "$_rec_type" ] || continue
      _gate_seen=1   # an accepted record exists, but maybe not for THIS scope — report the near-miss
      case "$_rec_type" in
        governance) _seen_gov=1 ;;
        design) _seen_design=1 ;;
        *) _seen_gov=1; _seen_design=1 ;;
      esac
      _matches_scope "$_body" || continue
      _matches="$_matches $_obj:$_ri"; _match_count=$((_match_count + 1))
      done
    done
  fi
  if [ "$_match_count" -eq 0 ] && [ -n "$_def_notes" ]; then
    echo "FAIL: ceremony-binding — the note on$_def_notes is DEFECTIVE (a first line that is not a header, a line that is not" >&2
    echo "      'key: value', a repeated key in one record, or more than 64 records) and names 'scope: $_keys_display'." >&2
    echo "      A defective note binds NOTHING, and a broken record for this change is an anomaly, not a wait: re-record the GO." >&2
    return 2
  fi
  # The ref name is environment-borne (PROMOTION_NOTES_REF), so it gets the same plain-byte filter; a separate
  # variable, so what the gate reads is unchanged. Empty or any byte outside [A-Za-z0-9._/-] prints '<ref>' (quoted).
  _cb_ref="$NOTES_REF"
  case "$_cb_ref" in
    ''|*[!A-Za-z0-9._/-]*) _cb_ref="'<ref>'" ;;
  esac
  # THE NEAR-MISS VOCABULARY, derived once for both modes' diagnostics (C8). An operator whose ledger
  # holds only GOVERNANCE records must not be told to record a DESIGN GO — that instruction is how a
  # correct governance-lane change gets "cured" back into the design-basis workaround this arm exists
  # to retire. An error stream is an instruction stream.
  _nm_kind="design"; _nm_gate="design"; _nm_basis="<design-doc-path>"
  if [ "$_seen_gov" -eq 1 ] && [ "$_seen_design" -eq 0 ]; then
    _nm_kind="governance"; _nm_gate="governance"; _nm_basis="<meta-control-artifact-path>"
  fi
  if [ "$_match_count" -eq 0 ] && [ "$_cb_prepush" -eq 1 ]; then
    # The hook mode's WAITING verdict (rc 1): the [S4] family — no design GO recorded for this
    # branch. Same two diagnoses as CI, phrased for the key that actually failed to match.
    if [ "$_gate_seen" -eq 1 ]; then
      echo "FAIL: ceremony-binding --pre-push — a 'gate: $_nm_kind' record exists, but NONE is scoped to this branch" >&2
      echo "      (expected 'scope: $_keys_display'). Another branch's GO does not satisfy this push, and neither" >&2
      echo "      does a 'scope: PR-<n>' record — that is CI's key, not this one. A leg that accepted any design" >&2
      echo "      record went PERMANENTLY GREEN after its own first use (measured); it was withdrawn." >&2
    else
      echo "FAIL: ceremony-binding --pre-push — change-class '$_cls' requires a recorded DESIGN GATE approval," >&2
      echo "      and no '--gate design' record was found in refs/notes/$_cb_ref." >&2
      echo "      (A PURE governance-record change — a meta-control sitting and its bookkeeping — records" >&2
      echo "      '--gate governance' with a '$CB_GOV_GLOB' basis instead; see docs/enterprise/meta-control.md.)" >&2
    fi
    if [ "$_cb_contrib" -eq 1 ]; then
      # SWAS-1297: contributor mode binds a file in the records dir by hash; the anchor is the empty commit the GO sits on.
      echo "      Record one: scripts/promotion-verify.sh record --no-push --gate design --scope $_record_key \\" >&2
      echo "        --approved-sha <the empty anchor commit 'chore: design approved for <Kit-Row>'> --approved-by <your git identity> --basis-file <a file name in your records/design dir> ..." >&2
    else
      echo "      Record one: scripts/promotion-verify.sh record --gate $_nm_gate --scope $_record_key \\" >&2
      echo "        --approved-sha <approved-commit> --approved-by <the design commit's committer name or email> --basis $_nm_basis ..." >&2
    fi
    if [ -n "$TGT" ] && [ "$G_MODE" != adopted ]; then
      # SWAS-1292 O12: under --target the record stays local (`record` runs --no-push in contributor mode), so this text names
      # no push and no remote. Without --target the push line below is unchanged. (Union on a sensitive or control-plane head is
      # rc 2 CONTRIB-MODE-UNVERIFIED above, so only a contributor-mode run reaches here; the `!= adopted` test stays fail-safe.)
      echo "      The record stays local: under --target, write it with 'record --no-push' and publish nothing to the team's forge." >&2
      echo "      This reader never fetches (offline discipline); the ledger it reads is this clone's own local notes." >&2
      return 1
    fi
    echo "      THEN PUBLISH IT: git push origin refs/notes/promotions" >&2
    echo "      THAT ONE RECORD IS ENOUGH: CI matches the SAME branch key (BRANCH-SCOPE-END-TO-END)," >&2
    echo "      so there is NO re-record at PR creation any more — the [S4]#7 interim protocol is" >&2
    echo "      RETIRED (2026-08-11), and with it the record->poster race it caused." >&2
    # <top> for the remedy lines: a local read only (no fetch, no ls-remote run). Any byte outside the plain set
    # prints the literal '<repo>' (single quotes included, so a pasted line cannot redirect); the path is a printf ARGUMENT.
    _cb_top=$(_cbg rev-parse --show-toplevel 2>/dev/null)
    case "$_cb_top" in
      ''|*[!A-Za-z0-9._/@:+=,-]*) _cb_top="'<repo>'" ;;
    esac
    printf '%s\n' "      STALENESS: this reader never fetches (offline discipline); a stale or partial local" >&2
    printf '      ledger can FALSE-REFUSE. Remedy: first compare \042git -C %s rev-parse refs/notes/%s\042\n' "$_cb_top" "$_cb_ref" >&2
    printf '      with \042git -C %s ls-remote origin refs/notes/%s\042 (equal: the ledger is current;\n' "$_cb_top" "$_cb_ref" >&2
    printf '%s\n' "      record the GO above). If they differ, or the local ref is absent:" >&2
    printf '        git -C %s fetch origin refs/notes/%s:refs/notes/%s\n' "$_cb_top" "$_cb_ref" "$_cb_ref" >&2
    printf '%s\n' "      No '+': git rejects that fetch if this repository holds records origin lacks, unless your config" >&2
    printf '%s\n' "      fetches notes with a '+' refspec (check: git config --get-all remote.origin.fetch); reconcile" >&2
    printf '%s\n' "      such records with 'sh scripts/promotion-verify.sh sync' from the repository root." >&2
    echo "      It can never weaken CI, which fetches the fresh ledger." >&2
    return 1
  fi
  if [ "$_match_count" -eq 0 ]; then
    # Two distinct causes, reported distinctly. They share a branch but not a diagnosis, and an operator
    # who recorded a GO for the wrong scope needs to be told that rather than "no record found".
    if [ "$_gate_seen" -eq 1 ]; then
      echo "FAIL: ceremony-binding — a 'gate: $_nm_kind' record exists, but NONE is scoped to this change" >&2
      echo "      (expected 'scope: $_keys_display'). A record for another scope does NOT satisfy this gate:" >&2
      echo "      that is what let an unrelated prior design vouch for every later change-set." >&2
    else
      echo "FAIL: ceremony-binding — change-class '$_cls' requires a recorded DESIGN GATE approval," >&2
      echo "      and no '--gate design' record was found in refs/notes/$_cb_ref." >&2
      echo "      (A PURE governance-record change — a meta-control sitting and its bookkeeping — records" >&2
      echo "      '--gate governance' with a '$CB_GOV_GLOB' basis instead; see docs/enterprise/meta-control.md.)" >&2
    fi
    if [ "$_cb_contrib" -eq 1 ]; then
      echo "      Record one: scripts/promotion-verify.sh record --no-push --gate design --scope $_record_key \\" >&2
      echo "        --approved-sha <the empty anchor commit 'chore: design approved for <Kit-Row>'> --approved-by <your git identity> --basis-file <a file name in your records/design dir> ..." >&2
    else
      echo "      Record one: scripts/promotion-verify.sh record --gate $_nm_gate --scope $_record_key \\" >&2
      echo "        --approved-sha <approved-commit> --approved-by <the design commit's committer name or email> --basis $_nm_basis ..." >&2
    fi
    if [ -n "$TGT" ] && [ "$G_MODE" != adopted ]; then
      # SWAS-1292 O12: under --target the record stays local; no push, no remote named. (Only a contributor-mode run reaches
      # here: a union run on a sensitive or control-plane head is rc 2 above, an ordinary one is N-A.)
      echo "      The record stays local: under --target, write it with 'record --no-push' and publish nothing to the team's forge." >&2
      return 1
    fi
    echo "      THEN PUBLISH IT: git push origin refs/notes/promotions" >&2
    echo "      Do BOTH BEFORE opening the PR — this gate reads the ledger the moment the PR exists." >&2
    echo "      A BRANCH-scoped record is the one to write: it binds before the PR exists AND is what" >&2
    echo "      CI matches here, so it needs no re-record (the [S4]#7 interim protocol is RETIRED)." >&2
    return 1
  fi

  # The downstream legs are SHARED by both modes (B2 Δ1′: no fork of the predicate), and — B7
  # rider — they now run over EVERY matching record: rc 0 if ANY survives (the survivor is named,
  # with the examined count), rc 2 only when ALL are defective (EACH named with its defect). A
  # defective SCOPED record among only-defective matches is the rc-2 anomaly in BOTH modes —
  # with branch scoping the matched records are bound to THIS change (legP3/leg14/legR3).
  # Pass 1 adjudicates each record in a SUBSHELL (capturing its verdict text without letting a
  # defect print on a passing run); pass 2 re-runs the survivor in THIS shell so
  # CB_DESIGN_DOC/_appr are set for the verdict below — same inputs, same predicate, no fork.
  # ---- Δ2 THE GRADED HEAD, resolved ONCE for the containment leg below. Deliberately AFTER the
  # no-match returns above, so a tree with no record still gets its rc-1 WAITING rather than an
  # rc-2 for a head that could not resolve — the containment leg only ever judges records that exist.
  # CI mode grades the PR head (the deciding job checks it out); --pre-push grades the pushed tip.
  # Both are HEAD in the tree the check runs in, which is why there is one resolution and not two.
  _graded_head="$(_cbg rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" || _graded_head=""
  if [ -z "$_graded_head" ]; then
    echo "FAIL: ceremony-binding — HEAD does not resolve to a commit, so REACHABILITY CONTAINMENT" >&2
    echo "      cannot be evaluated against the graded head. The gate evaluated NOTHING (fail closed)." >&2
    return 2
  fi
  # SWAS-1292 O13: under --target the sha the identity printed must be the head graded here.
  if [ -n "$TGT" ] && [ "$_graded_head" != "$_cb_gsha" ]; then
    echo "FAIL: ceremony-binding — the target's HEAD moved since the entry read it; the identity would name another sha (fail closed)." >&2
    return 2
  fi
  # ---- Δ2 LEG 2's BASIS, resolved ONCE for every record, with a DISCLOSED disposition ladder.
  # Three outcomes, and none of them is silent:
  #   base resolves and does NOT already contain the head -> leg 2 RUNS (full containment);
  #   base already CONTAINS the graded head -> it cannot discriminate historic work from new (every
  #     commit reachable from the head is in it by definition), so leg 2 would refuse EVERY record on
  #     a healthy shape — a repo with no remote whose default branch IS the checked-out branch, which
  #     is the shape of this file's own fixtures and of a fresh local repo. SKIPPED, disclosed. It is
  #     not a bypass: making it true requires a head the base already contains, i.e. a change-set that
  #     adds nothing to the base;
  #   nothing resolves (shallow clone, no default-branch ref, no --base-ref) -> SKIPPED, disclosed.
  # rc is UNCHANGED in the skip arms and the verdict carries the degraded state, so a green is never
  # read as more containment than was measured (never a red on a healthy clone shape, never a silent
  # skip — the B2-Δ2 clone-shape class and loop-state's scope-basis ladder, same disposition).
  if _mb_try="$(containment_base "$_graded_head")" && [ -n "$_mb_try" ]; then
    if [ "$_mb_try" = "$_graded_head" ] && [ "$_cb_contrib" -eq 1 ]; then
      # SWAS-1297: leg 2 is never skipped in contributor mode; a base that already holds the head cannot show the anchor is new work.
      echo "FAIL: ceremony-binding — CONTAINMENT leg 2 (not-already-integrated) cannot be skipped in contributor mode, and the resolved" >&2
      echo "      base already contains the graded head, so it cannot tell historic work from new. The gate evaluated NOTHING (fail closed)." >&2
      return 2
    fi
    if [ "$_mb_try" = "$_graded_head" ]; then
      _contain_state="reachable-only (leg 2 SKIPPED: the resolved base already contains this head)"
      echo "ceremony-binding: CONTAINMENT leg 2 (not-already-integrated) SKIPPED — the resolved base already contains the graded head, so it cannot tell historic work from new; containment is REACHABLE-ONLY for this run, rc unchanged." >&2
    else
      _mb_base="$_mb_try"
      _contain_state="reachable AND not already integrated (base merge-base $_mb_base)"
    fi
  else
    if [ "$_cb_contrib" -eq 1 ]; then
      echo "FAIL: ceremony-binding — CONTAINMENT leg 2 (not-already-integrated) cannot be skipped in contributor mode, and no base history resolved" >&2
      echo "      (no remote-tracking HEAD, main or master for the write remote). The gate evaluated NOTHING (fail closed)." >&2
      return 2
    fi
    _contain_state="reachable-only (leg 2 SKIPPED: no base history resolved)"
    echo "ceremony-binding: CONTAINMENT leg 2 (not-already-integrated) SKIPPED — no base history resolved (no usable --base-ref, and no local default-branch ref: shallow clone or absent ref); containment is REACHABLE-ONLY for this run, rc unchanged." >&2
  fi
  _survivor=""; _defects=""; _examined=0; _defect_n=0; _errata_n=0; _errata_lines=""
  for _unit in $_matches; do
    _examined=$((_examined + 1))
    _cb_unit_load "$_unit"
    _design_note="$_obj"
    # SWAS-1473 errata E1: an errata GO is judged as one, never as a defective design record. It is neither a survivor nor a defect.
    if _cb_errata_basis; then # MUT-CB-ERRATA
      _errata_n=$((_errata_n + 1))
      _errata_lines="${_errata_lines}    record $_obj is an ERRATA GO, not verified here (basis $CB_ERRATA_BASIS, for $CB_ERRATA_SIB): the design arm does not adjudicate an errata GO, and it never counts toward this gate.
      (record $_ri of $_rn on this commit)
"
      continue
    fi
    _cdr_rc=0
    _cdr_out="$( check_design_record 2>&1 )" || _cdr_rc=$?
    if [ "$_cdr_rc" -eq 0 ]; then
      [ -n "$_survivor" ] || _survivor="$_unit"
    else
      _defect_n=$((_defect_n + 1))
      # The gate value is APPENDED, never inserted: `record <sha> is DEFECTIVE` stays an intact
      # substring (legR3 and any adopter log-scraper match on it), while a governance defect is no
      # longer indistinguishable from a design one in a mixed-record verdict. SWAS-323: the record's
      # place in its note is named on the next line, so the substring above is untouched.
      _dfl="$(_record_gate_type "$_body")" || _dfl="unknown"
      _defects="$_defects
record $_obj is DEFECTIVE (gate: $_dfl):
  (record $_ri of $_rn on this commit)
$_cdr_out"
    fi
  done
  if [ -z "$_survivor" ]; then
    if [ "$_defect_n" -eq 0 ] && [ "$_errata_n" -gt 0 ]; then
      printf '%s' "$_errata_lines" >&2
      echo "FAIL: ceremony-binding — the $_errata_n matching record(s) for 'scope: $_keys_display' are all errata GOs; no design GO is recorded for this scope. Record the design GO (or its inherited form) on this change." >&2
      return 2
    fi
    printf '%s\n' "$_defects" >&2
    if [ "$_errata_n" -gt 0 ]; then
      printf '%s' "$_errata_lines" >&2
      echo "FAIL: ceremony-binding — $_defect_n of $_examined matching record(s) for 'scope: $_keys_display' are DEFECTIVE and $_errata_n are errata GOs" >&2
    else
      echo "FAIL: ceremony-binding — ALL $_examined matching record(s) for 'scope: $_keys_display' are DEFECTIVE" >&2
    fi
    echo "      (each named above); no surviving GO record. A defect in EVERY record bound to this" >&2
    echo "      change is broken, not patient (WAITING-GATES-RENDER-AS-RED)." >&2
    return 2
  fi
  _cb_unit_load "$_survivor"
  _survivor="$_obj"; _survivor_pos="(record $_ri of $_rn)"
  _design_note="$_survivor"
  if ! check_design_record >/dev/null 2>&1; then
    echo "FAIL: ceremony-binding — the surviving record's re-adjudication DIVERGED from its first pass" >&2
    echo "      (record $_survivor $_survivor_pos). Fail closed: a non-deterministic verdict is an anomaly." >&2
    return 2
  fi

  # SWAS-1473: the errata suffix and lines exist only when an errata GO was seen, so a run without one prints byte-identical output.
  _errata_sfx=""
  if [ "$_errata_n" -gt 0 ]; then _errata_sfx=", $_errata_n errata GO(s)"; fi
  _survivor_key="$(_matched_key "$_body")" || _survivor_key="$_keys_display"
  # C8 — the verdict NAMES THE ARM. "It passed" and "it passed as a governance-record change, judged
  # by the diff-shape guard" are different facts, and the second is the one an owner reading a green
  # on a panel PR needs (the same rule that makes the verdict name the matched KEY and the containment
  # STATE rather than just saying PASS).
  _gate_word="DESIGN GATE"
  if [ "$CB_RECORD_TYPE" = "governance" ]; then _gate_word="GOVERNANCE GATE"; fi
  # SWAS-1297 (PE3): --print-bound-design prints ONE line and nothing else, only on a survivor of the whole adjudication above (every
  # refusal returned before this point with nothing on stdout). The name is records-relative, never a temp path.
  if [ "$_cb_printbound" -eq 1 ]; then
    if [ "$CB_RECORD_TYPE" = "design" ] && [ -n "$CB_BOUND_HEX" ] && [ -n "$CB_BOUND_NAME" ]; then
      printf 'sha256:%s design/%s\n' "$CB_BOUND_HEX" "$CB_BOUND_NAME"
      return 0
    fi
    echo "ceremony-binding: --print-bound-design: the surviving record binds no records-dir design (refused; nothing printed)." >&2
    return 2
  fi
  if [ "$_cb_contrib" -eq 1 ]; then
    echo "OK: ceremony-binding --pre-push — change-class '$_cls'; $_gate_word recorded (scope $_keys_display) (attested, local)."
    echo "    Survivor: record $_survivor $_survivor_pos — examined $_examined matching record(s), $_defect_n defective$_errata_sfx"
    echo "    (a defective sibling cannot shadow a valid record — the #509 wedge)."
    printf '%s' "$_errata_lines"
    echo "    Matched on key: $_survivor_key."
    if [ -n "$CB_BOUND_HEX" ]; then
      echo "    Artifact: design/$CB_BOUND_NAME in the records dir, sha256 $CB_BOUND_HEX, matched on a fresh copy (attested, local)."
    else
      echo "    Artifact: $CB_DESIGN_DOC — tracked, not a symlink, above the substance floor."
    fi
    echo "    Approved by: $_appr, in a GO on an empty anchor commit scoped to this branch, CONTAINED in this head's history — containment: $_contain_state."
    if [ -n "$CB_INH_DESC" ]; then echo "    $CB_INH_DESC"; fi
    echo "    The ledger is this clone's local notes: a note binds, it does not authenticate (attested, local)."
    echo "    NO ORDERING CLAIM: this gate does not check whether the design preceded the work."
    return 0
  fi
  if [ "$_cb_prepush" -eq 1 ]; then
    echo "OK: ceremony-binding --pre-push — change-class '$_cls'; $_gate_word recorded (scope $_keys_display)."
    echo "    Survivor: record $_survivor $_survivor_pos — examined $_examined matching record(s), $_defect_n defective$_errata_sfx"
    echo "    (a defective sibling cannot shadow a valid record — the #509 wedge; defects render at CI)."
    printf '%s' "$_errata_lines"
    echo "    Matched on key: $_survivor_key."
    echo "    Artifact: $CB_DESIGN_DOC — tracked, not a symlink, above the substance floor."
    if [ -n "$CB_INH_DESC" ]; then
      echo "    Approved by: $_appr, in a GO scoped to this branch."
      echo "    $CB_INH_DESC The child approved commit is CONTAINED"
      echo "    in this head's history — containment: $_contain_state."
    else
      echo "    Approved by: $_appr, in a GO scoped to this branch, whose commit touches that artifact"
      echo "    and is CONTAINED in this head's history — containment: $_contain_state."
    fi
    echo "    CI matches this SAME branch key — no re-record at PR creation ([S4]#7 retired 2026-08-11)."
    if [ "$CB_RECORD_TYPE" = "governance" ]; then
      echo "    GOVERNANCE ARM: the change-set is a SUBSET of the governance set (derived by"
      echo "    promotion-readiness.sh --changed-files, the same authority the class comes from)."
    fi
    echo "    NO ORDERING CLAIM: this gate does not check whether the design preceded the work."
    return 0
  fi
  echo "OK: ceremony-binding — change-class '$_cls'; $_gate_word recorded (scope $_keys_display)."
  echo "    Survivor: record $_survivor $_survivor_pos — examined $_examined matching record(s), $_defect_n defective$_errata_sfx"
  echo "    (a defective sibling cannot shadow a valid record — the #509 wedge; ALL matches render at CI)."
  printf '%s' "$_errata_lines"
  echo "    Matched on key: $_survivor_key."
  echo "    Artifact: $CB_DESIGN_DOC — tracked, not a symlink, above the substance floor."
  if [ -n "$CB_INH_DESC" ]; then
    echo "    Approved by: $_appr, in a GO scoped to this change."
    echo "    $CB_INH_DESC The child approved commit is CONTAINED"
    echo "    in this head's history — containment: $_contain_state."
  else
    echo "    Approved by: $_appr, in a GO scoped to this change, whose commit touches that artifact"
    echo "    and is CONTAINED in this head's history — containment: $_contain_state."
  fi
  if [ "$CB_RECORD_TYPE" = "governance" ] && [ "$CB_GOV_SUBSET_JUDGED" = 1 ]; then
    echo "    GOVERNANCE ARM: the change-set is a SUBSET of the governance set (derived by"
    echo "    promotion-readiness.sh --changed-files, the same authority the class comes from)."
    echo "    NOT CLAIMED: that the panel artifact's CONTENT is about this change — only that the"
    echo "    record is scope-bound and the artifact is touched by the commit it approves (D-240805-4:"
    echo "    the owner's read of the artifact at the sitting is the content control)."
  fi
  echo "    NO ORDERING CLAIM: this gate does not check whether the design preceded the work."
  return 0
}

# _inh_fail <line>... — the refusal prefix of the inherited arm, on stderr, always rc 2 for the caller.
# _cb_clean <text> — control characters removed (m3): a hand-minted note can carry ESC sequences, and the
# parent's go-by, scope and kit-row reach the CI log through the verdict and the refusal messages.
_cb_clean() { printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]'; }
_inh_fail() {
  echo "FAIL: ceremony-binding — INHERITED DESIGN: $(_cb_clean "$1")" >&2
  shift
  for _if_l in "$@"; do echo "      $(_cb_clean "$_if_l")" >&2; done
}

# check_inherited_parent <P as written in the child's basis> <path> — SWAS-392 (design 2.2 steps 2-5,
# 2.3, 2.3a). Replaces ONLY the touch-the-basis check, and ONLY for the `<hex>:<path>` basis form on a
# design record. Reads $_body (the CHILD), $_graded_head and NOTES_REF. Returns 0 = the child binds to
# the owner's design GO at P (and sets CB_INH_DESC for the verdict); 2 = refused, reason on stderr.
# Every refusal is rc 2 (the file's rule). What each step PROVES is stated in the design's section 3.
# Four steps, in this order: _ip_parent_record (steps 2-3), _ip_parent_identity (label, forge, go-by,
# touch), _ip_blob_identity (step 4), _ip_quote (step 5). They share the _ip_* variables.
#
# _hex_is_prefix <written hex> <resolved 40-hex> (F-3) — `rev-parse <hex>^{commit}` also resolves a BRANCH
# or TAG that is spelled like hex, so a ref named `deadbee` could redirect P. The resolved commit must START
# WITH the written hex (lower-cased), which no ref redirect can satisfy.
_hex_is_prefix() {
  _hx_w="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$2" in "$_hx_w"*) return 0 ;; esac
  return 1
}
# _cb_goby_check <record body> — SWAS-1355 (CB-GOBY-LABEL): a labelled `go-by:` line carries exactly [self-asserted] or
# [authenticated: github-comment], and the latter only in the comment note shape (`go-act: comment` AND an `approval-token` of
# forge-comment:<digits>). Any other label is refused. A go-by with no label (e.g. `(none recorded)`) is left to the callers' existing
# checks. Returns 0 = fine, 2 = refused with the sentence in $_gc_msg (the caller prints it with its own prefix).
_cb_goby_check() {
  _gc_msg=""
  _gc_gb="$(printf '%s\n' "$1" | sed -n 's/^go-by: //p' | head -1)"
  case "$_gc_gb" in ?*\ \[*\]) : ;; *) return 0 ;; esac
  _gc_l="${_gc_gb##*\[}"; _gc_l="${_gc_l%]}"
  case "$_gc_l" in
    self-asserted) return 0 ;;
    "authenticated: github-comment")
      _gc_act="$(printf '%s\n' "$1" | sed -n 's/^go-act: //p' | head -1)"
      _gc_tk="$(_cb_unquote "$(printf '%s\n' "$1" | sed -n 's/^approval-token: //p' | head -1)")"
      case "$_gc_tk" in
        forge-comment:?*)
          case "${_gc_tk#forge-comment:}" in
            *[!0-9]*) : ;;
            *) if [ "$_gc_act" = comment ]; then return 0; fi ;;
          esac ;;
      esac ;;
  esac
  _gc_msg="the go-by label [$(_cb_clean "$_gc_l")] is not accepted: a go-by label is exactly [self-asserted], or [authenticated: github-comment] on a record that carries 'go-act: comment' and an approval-token of forge-comment:<digits>."
  return 2
}

# ---- SWAS-1375 item 4: the DESIGN_GO_ACT dial. Under `comment`, a bare-path design record (and the parent of an inherited child) must be
# comment-shaped: this is the merge-time backstop for `record`'s local dial read (PE9/PE10). The dial is read from origin's DEFAULT BRANCH as
# the forge last served it (refs/remotes/origin/<b>), never from the environment and never from the PR's own tree. LOCAL READS ONLY: no
# fetch, no ls-remote, full refs only. CI is the binding layer (the ref is fresh from checkout); under --pre-push the ref is rewritable, so
# there it is an early warning only.
# BEGIN dial-reader
# KEEP IN STEP with scripts/promotion-verify.sh pv_rel_blob + pv_dial_rest (the scripts cannot source each other; cell CB-DIAL-PARITY).
# cb_dial_blob <tip> <path> -> prints the blob of <path> at <tip> (regular files only); rc 0 = printed | 1 = absent | 2 = present but NOT a regular file.
cb_dial_blob() {
  _db_tab="$(printf '\t')"
  _db_ent="$(_cbg ls-tree --full-tree "$1" -- "$2" 2>/dev/null | head -1 || true)"
  if [ -z "$_db_ent" ]; then
    # A symlinked `.kit` makes the path-through lookup return NOTHING: ask for the directory entry itself.
    case "$2" in
      */*)
        _db_dent="$(_cbg ls-tree --full-tree "$1" -- "${2%%/*}" 2>/dev/null | head -1 || true)"
        if [ -n "$_db_dent" ] && [ "${_db_dent%% *}" != 040000 ]; then return 2; fi ;;
    esac
    return 1
  fi
  case "${_db_ent%% *}" in
    100644|100755) ;;
    *) return 2 ;;
  esac
  _db_obj="${_db_ent#* }"; _db_obj="${_db_obj#* }"; _db_obj="${_db_obj%%"$_db_tab"*}"
  _cbg cat-file blob "$_db_obj" 2>/dev/null
}
# cb_dial_rest <dial text> <KEY> -> the text after `KEY =` on the LAST such line (comment and quotes removed, trimmed).
cb_dial_rest() {
  printf '%s\n' "$1" | grep -E "^[[:space:]]*$2[[:space:]]*=" | tail -n1 \
    | sed -E "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*//; s/#.*$//; s/[\"']//g; s/[[:space:]]*$//" || true
}
# END dial-reader

# _cb_dial_value <dial text> -> `comment` when the dial's first word is exactly comment; anything else prints `unset`.
_cb_dial_value() {
  _dv_w="$(cb_dial_rest "$1" DESIGN_GO_ACT | sed 's/[[:space:]].*$//')"
  if [ "$_dv_w" = comment ]; then printf '%s\n' comment; else printf '%s\n' unset; fi
}

# cb_dial_read — once per run, before the collect loop. Sets CB_DIAL to comment | unset | unreadable. The branch is --trunk, else the
# refs/remotes/origin/HEAD symref, else main (the record charset check, as record does). The contributor arm is untouched: not read.
cb_dial_read() {
  if [ "$_cb_contrib" -eq 1 ]; then return 0; fi
  _cd_b="$CB_TRUNK"
  if [ -z "$_cd_b" ]; then
    _cd_b="$(_cbg symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null || true)"
    case "$_cd_b" in
      refs/remotes/origin/?*) _cd_b="${_cd_b#refs/remotes/origin/}" ;;
      *) _cd_b=main ;;
    esac
  fi
  # A malformed symref value (no --trunk) falls back to main. A malformed --trunk is NEVER swapped for main: no ref is read, the NOTE says so,
  # and HEAD's committed dial is the only source (it can only add a refusal).
  case "$_cd_b" in
    *[!A-Za-z0-9._/-]*|-*|*..*) if [ -n "$CB_TRUNK" ]; then _cd_b=""; else _cd_b=main; fi ;;
  esac
  # An EXACT ref (SWAS-1264): a tag spelled like the ref cannot stand in for it.
  _cd_tip=""
  if [ -n "$_cd_b" ] && _cbg show-ref --verify --quiet -- "refs/remotes/origin/$_cd_b" >/dev/null 2>&1; then
    _cd_tip="$(_cbg rev-parse --verify --quiet "refs/remotes/origin/$_cd_b^{commit}" 2>/dev/null || true)"
  fi
  _cd_rc=0; _cd_txt=""
  if [ -n "$_cd_tip" ]; then
    _cd_txt="$(cb_dial_blob "$_cd_tip" .kit/dials.conf)" || _cd_rc=$?
    case "$_cd_rc" in
      0) CB_DIAL="$(_cb_dial_value "$_cd_txt")" ;;
      1) CB_DIAL='unset' ;;
      *) CB_DIAL=unreadable ;;
    esac
    return 0
  fi
  # No tip to read: say so, then read HEAD's COMMITTED dial (a regular file). HEAD's tree can only ADD a refusal (`comment`), never remove one.
  if [ -n "$_cd_b" ]; then _cd_nm="no refs/remotes/origin/$_cd_b"; else _cd_nm="an invalid --trunk"; fi
  echo "NOTE: ceremony-binding: the DESIGN_GO_ACT dial was not read ($_cd_nm); reading HEAD's committed dial" >&2
  _cd_txt="$(cb_dial_blob HEAD .kit/dials.conf)" || _cd_rc=$?
  if [ "$_cd_rc" -eq 0 ]; then CB_DIAL="$(_cb_dial_value "$_cd_txt")"; fi
}

# cb_design_typed <record body> -> 0 when the record is TYPED, i.e. it lacks any of: `go-act: comment`, an approval-token of
# forge-comment:<digits>, and a go-by labelled [authenticated: github-comment]; 1 when it carries all three (the comment shape).
cb_design_typed() {
  printf '%s\n' "$1" | grep -qx 'go-act: comment' || return 0
  _dt_tk="$(_cb_unquote "$(printf '%s\n' "$1" | sed -n 's/^approval-token: //p' | head -1)")"
  case "$_dt_tk" in
    forge-comment:?*) ;;
    *) return 0 ;;
  esac
  case "${_dt_tk#forge-comment:}" in
    *[!0-9]*) return 0 ;;
  esac
  _dt_gb="$(printf '%s\n' "$1" | sed -n 's/^go-by: //p' | head -1)"
  case "$_dt_gb" in
    ?*" [authenticated: github-comment]") return 1 ;;
  esac
  return 0
}

# _cb_dial_check <record body> <what> -> 0 = fine; 2 = refused, with the sentence in $_dr_msg (the caller prints it with its own prefix),
# as _cb_goby_check does. Two refusals: DESIGN-GO-DIAL-UNREADABLE (origin's dial file is not a regular file; any record), and
# DESIGN-GO-DIAL-TYPED (the dial reads comment and the record is typed). <what> names the record in the sentence.
_cb_dial_check() {
  _dr_msg=""
  case "$CB_DIAL" in
    unreadable)
      _dr_msg="DESIGN-GO-DIAL-UNREADABLE: origin's .kit/dials.conf is not a regular file (a symlink or a submodule), so the DESIGN_GO_ACT dial cannot be read: restore a regular file on the default branch."
      return 2 ;;
    comment)
      if cb_design_typed "$1"; then
        _dr_msg="DESIGN-GO-DIAL-TYPED: origin sets DESIGN_GO_ACT=comment and $2 is typed: the owner posts \`GO design <sha>\` on the PR, then record by comment."
        return 2
      fi ;;
  esac
  return 0
}
_ip_pick_parent() {   # <P's whole note> -> prints the parent record (see the comment at its call); empty when the note holds no GO record
  _pp_n="$(printf '%s\n' "$1" | kit_note_records n)"; _pp_i=0; _pp_first=""; _pp_hits=0; _pp_hit=""
  _pp_cgb="$(printf '%s\n' "$_body" | sed -n 's/^go-by: //p' | head -1)"
  _pp_ctk="$(_cb_unquote "$(printf '%s\n' "$_body" | sed -n 's/^approval-token: //p' | head -1)")"
  while [ "$_pp_i" -lt "$_pp_n" ]; do
    _pp_i=$((_pp_i + 1))
    [ "$(printf '%s\n' "$1" | kit_note_records type "$_pp_i")" = record ] || continue
    _pp_r="$(printf '%s\n' "$1" | kit_note_records body "$_pp_i")"
    [ -n "$_pp_first" ] || _pp_first="$_pp_r"
    [ "$(_record_gate_type "$_pp_r" || true)" = design ] || continue
    [ "$(printf '%s\n' "$_pp_r" | sed -n 's/^basis: //p' | head -1)" = "$_ip_path" ] || continue
    [ "$(printf '%s\n' "$_pp_r" | sed -n 's/^go-by: //p' | head -1)" = "$_pp_cgb" ] || continue
    _pp_ptk="$(_cb_unquote "$(printf '%s\n' "$_pp_r" | sed -n 's/^approval-token: //p' | head -1)")"
    [ "$_pp_ctk" = "inherits $_ip_w: $_pp_ptk" ] || continue
    _pp_hits=$((_pp_hits + 1)); _pp_hit="$_pp_r"
  done
  # More than one record qualifies: the quote does not say which GO it inherits, so nothing binds (the caller refuses on the sentinel).
  if [ "$_pp_hits" -gt 1 ]; then printf '%s\n' AMBIGUOUS; return 0; fi
  if [ "$_pp_hits" -eq 1 ]; then printf '%s\n' "$_pp_hit"; return 0; fi
  printf '%s\n' "$_pp_first"
}
_ip_parent_record() {
  # ---- step 2: the parent commit resolves (it is reachable only while a branch holds it, 2.4 (b)).
  _ip_p40="$(_cbg rev-parse -q --verify "${_ip_w}^{commit}" 2>/dev/null)" || _ip_p40=""
  if [ -z "$_ip_p40" ]; then
    _inh_fail "the GO'd commit $_ip_w is not in this clone: the branch that carries it must stay on origin (D-240819-4);" \
      "restore it, or write a confirming design (skills/design)."
    return 2
  fi
  if ! _hex_is_prefix "$_ip_w" "$_ip_p40"; then
    _inh_fail "the written hex $_ip_w is not a prefix of the commit it resolves to ($_ip_p40): a branch or tag" \
      "spelled like hex cannot stand in for a commit id."
    return 2
  fi
  # SWAS-1297: a contributor child quotes ANOTHER branch's anchor; its own anchor is not a parent (a record cannot inherit itself).
  if [ "$_cbc" -eq 1 ] && [ "$_ip_p40" = "$_asha" ]; then
    _inh_fail "the parent commit $_ip_p40 is the child's own anchor: a GO cannot inherit itself."
    return 2
  fi
  # ---- step 3: a design GO exists AT P, gate `design` only, approved-sha == P.
  # SWAS-323: P's note is a LIST of records. The parent is the GO record at P with `gate: design` exactly whose basis path and
  # go-by satisfy the child's quote (the first one in note order; newest-wins is not used, and a record of another type, such
  # as a land record, never qualifies). With none that qualifies, the FIRST GO record is judged, so a one-record note gets
  # every refusal below exactly as before.
  _ip_pn="$(_cbg notes --ref="$NOTES_REF" show "$_ip_p40" 2>/dev/null)" || _ip_pn=""
  _ip_pb="$(_ip_pick_parent "$_ip_pn")"
  if [ "$_ip_pb" = AMBIGUOUS ]; then
    _inh_fail "more than one design record at $_ip_p40 satisfies the child's basis, go-by and token: the quote does not say which GO it inherits."
    return 2
  fi
  _ip_pt="$(_record_gate_type "$_ip_pb")" || _ip_pt=""
  if [ -z "$_ip_pt" ]; then
    _inh_fail "no design GO record at $_ip_p40 (named by the child's basis as $_ip_w):" \
      "a commit that merely touched a design file is not a GO."
    return 2
  fi
  if [ "$_ip_pt" != "design" ]; then
    _inh_fail "the parent gate is '$_ip_pt', and an inherited design needs a record of gate 'design' ONLY."
    return 2
  fi
  _ip_pa="$(printf '%s\n' "$_ip_pb" | sed -n 's/^approved-sha: //p' | head -1)"
  case "$_ip_pa" in
    ''|*[!0123456789abcdefABCDEF]*)
      _inh_fail "the parent approved-sha must be a hex object name, not a revision expression. Got: $_ip_pa"
      return 2 ;;
  esac
  if [ "${#_ip_pa}" -lt 7 ] || [ "${#_ip_pa}" -gt 40 ]; then
    _inh_fail "the parent approved-sha must be 7-40 hex characters. Got: $_ip_pa"
    return 2
  fi
  _ip_pa40="$(_cbg rev-parse -q --verify "${_ip_pa}^{commit}" 2>/dev/null)" || _ip_pa40=""
  if [ "$_ip_pa40" != "$_ip_p40" ]; then
    _inh_fail "the parent approved-sha $_ip_pa is not the GO'd commit $_ip_p40: a note re-keyed onto P is not a GO at P."
    return 2
  fi
  if ! _hex_is_prefix "$_ip_pa" "$_ip_pa40"; then
    _inh_fail "the parent approved-sha $_ip_pa is not a prefix of the commit it resolves to ($_ip_pa40): a branch or tag" \
      "spelled like hex cannot stand in for a commit id."
    return 2
  fi
  _ip_bs="$(printf '%s\n' "$_ip_pb" | sed -n 's/^basis: //p' | head -1)"
  if [ -z "$_ip_bs" ]; then
    _inh_fail "the parent record carries no basis line."
    return 2
  fi
  if printf '%s\n' "$_ip_bs" | grep -Eq '^[0-9a-fA-F]{7,40}:'; then
    _inh_fail "the parent record's basis is itself in the inherited form ($_ip_bs): one hop only —" \
      "a child cannot name another child as its parent."
    return 2
  fi
  if [ "$_ip_bs" = "(none recorded)" ]; then
    if ! _legacy_parent "$_ip_p40" "$(printf '%s\n' "$_ip_pb" | sed -n 's/^scope: //p' | head -1)" "$(printf '%s\n' "$_ip_pb" | sed -n 's/^kit-row: //p' | head -1)"; then
      _inh_fail "parent $_ip_w names no basis and is not a legacy record; re-record the design GO with --basis <path>" \
        "(a basis-less parent binds only when it is on this gate's committed legacy list; record refuses to mint new ones)."
      return 2
    fi
  elif [ "$_ip_bs" != "$_ip_path" ]; then
    _inh_fail "the parent record's basis '$_ip_bs' names another path than the child's '$_ip_path'."
    return 2
  fi
  return 0
}
_ip_parent_identity() {
  # the parent's label bar: [committer] or stronger on EVERY class (N3).
  _ip_ap="$(printf '%s\n' "$_ip_pb" | sed -n 's/^approved-by: //p' | head -1)"
  case "$_ip_ap" in
    ?*\ \[*\]) : ;;
    *) _inh_fail "the parent record carries no valid 'approved-by: <id> [<label>]' line."; return 2 ;;
  esac
  _ip_lab="${_ip_ap##*\[}"; _ip_lab="${_ip_lab%]}"
  _ip_id="${_ip_ap%% \[*}"
  case "$_ip_id" in *'['*|*']'*|'') _inh_fail "the parent approver id must not contain '[' or ']'. Got: $_ip_ap"; return 2 ;; esac
  if [ "$_ip_ap" != "$_ip_id [$_ip_lab]" ]; then
    _inh_fail "the parent 'approved-by:' must be exactly '<id> [<label>]'. Got: $_ip_ap"
    return 2
  fi
  case "$_ip_lab" in
    "signed: gpg"|committer|"authenticated: "*-review|"authenticated: github-comment") : ;;
    *) _inh_fail "the parent assurance label [$_ip_lab] is too weak: a design that stands in for other slices' GOs" \
         "needs [committer] or stronger on EVERY change class (not only control-plane)."
       return 2 ;;
  esac
  # the forge-identity check (2.3, F1) — STRICTER than design 2.3 (F-1/I2, a disclosed, fail-closed
  # deviation, coordinator ruling): the parent is judged WITHOUT containment, so a note minted on any
  # squash commit on main must not serve as a parent. TWO UNCONDITIONAL refusals, same trimmed,
  # case-insensitive compare: (a) P's committer name OR email is on the forge list, whatever the
  # approver; (b) the parent's approver id is on the forge list, whatever P's committer.
  _ip_cn="$(_cbg log -1 --no-show-signature --format=%cn "$_ip_p40" 2>/dev/null)" || _ip_cn=""
  _ip_ce="$(_cbg log -1 --no-show-signature --format=%ce "$_ip_p40" 2>/dev/null)" || _ip_ce=""
  for _ip_c in "$_ip_cn" "$_ip_ce"; do
    _ip_fr=0; _forge_has "$_ip_c" || _ip_fr=$?
    if [ "$_ip_fr" -ne 1 ]; then
      _inh_fail "the parent commit $_ip_p40 was committed by a forge identity ('$_ip_c'): a squash-merge makes the forge the" \
        "committer, so a design GO there is not a human's, whoever the approver names."
      return 2
    fi
  done
  _ip_fr=0; _forge_has "$_ip_id" || _ip_fr=$?
  if [ "$_ip_fr" -ne 1 ]; then
    _inh_fail "the parent's approver '$_ip_id' is a forge identity, whoever committed $_ip_p40: that is not a human approval" \
      "and cannot stand in for the owner's GO."
    return 2
  fi
  _ip_gb="$(printf '%s\n' "$_ip_pb" | sed -n 's/^go-by: //p' | head -1)"
  # SWAS-1355: the go-by label is judged first (an allow-list), then stripped (one trailing label) so the forge test sees the login.
  if ! _cb_goby_check "$_ip_pb"; then _inh_fail "$_gc_msg"; return 2; fi
  # SWAS-1375 item 4 (errata E1 Q1): the picked parent gets the same dial test as a bare-path record; the child's own `go-act: inherited` stays exempt.
  if [ "$_cbc" -eq 0 ]; then
    if ! _cb_dial_check "$_ip_pb" "the inherited parent record"; then _inh_fail "$_dr_msg"; return 2; fi
  fi
  case "$_ip_gb" in
    *" [authenticated: github-comment]") _ip_gn="${_ip_gb% \[authenticated: github-comment\]}" ;;
    *) _ip_gn="${_ip_gb% \[self-asserted\]}" ;;
  esac
  _ip_nogo=0
  if [ "$_ip_gb" = "(none recorded)" ] || [ -z "$(_forge_norm "$_ip_gn")" ]; then
    _ip_nogo=1
  else
    _ip_fr=0; _forge_has "$_ip_gn" || _ip_fr=$?
    if [ "$_ip_fr" -ne 1 ]; then _ip_nogo=1; fi
  fi
  if [ "$_ip_nogo" -eq 1 ]; then
    _inh_fail "the parent record names no human GO-giver (its go-by is '${_ip_gb:-<absent>}'): an inherited design" \
      "quotes a GO a named person gave; a forge identity or (none recorded) is not one."
    return 2
  fi
  # SWAS-1297: a contributor parent is an EMPTY ANCHOR, so there is no path for it to touch; the anchor shape stands in for F-4.
  if [ "$_cbc" -eq 1 ]; then
    if ! _cbc_empty_anchor "$_ip_p40"; then
      _inh_fail "the parent commit $_ip_p40 is not an empty anchor (exactly one parent and the parent's tree)."
      return 2
    fi
    return 0
  fi
  # F-4: the path is a LITERAL pathspec, so a `*` in a basis cannot match through glob magic.
  if [ "$(_cbg rev-list -1 "$_ip_p40" -- ":(literal)$_ip_path" 2>/dev/null)" != "$_ip_p40" ]; then
    _inh_fail "the parent commit does not touch $_ip_path: the GO'd commit must be the one that wrote the design."
    return 2
  fi
  return 0
}
# _ip_tree_entry <commit> <path> -> "<mode> <type> <object>" of EXACTLY that path ('' when absent). ls-tree
# takes patterns (and rejects `:(literal)` magic), so the answer is filtered to the line whose path IS the
# literal path (F-4).
_ip_tree_entry() {
  _te_tab="$(printf '\t')"
  _cbg -c core.quotePath=false ls-tree "$1" -- "$2" 2>/dev/null | while IFS= read -r _te_l; do
    if [ "${_te_l#*"$_te_tab"}" = "$2" ]; then printf '%s\n' "${_te_l%%"$_te_tab"*}"; fi
  done
}
_ip_blob_identity() {
  # SWAS-1297: a contributor design is a file in the records dir, named by hash; the identity is the fresh copy hashing to it.
  if [ "$_cbc" -eq 1 ]; then _ip_hash_identity; return $?; fi
  # ---- step 4: blob AND mode identity between the GO'd commit and the graded head.
  _ip_lp="$(_ip_tree_entry "$_ip_p40" "$_ip_path")"
  _ip_lh="$(_ip_tree_entry "$_graded_head" "$_ip_path")"
  # shellcheck disable=SC2086 # deliberate word-split of "<mode> <type> <object>"
  set -- $_ip_lp; _ip_pm="${1:-}"; _ip_pty="${2:-}"; _ip_po="${3:-}"
  # shellcheck disable=SC2086
  set -- $_ip_lh; _ip_hm="${1:-}"; _ip_hty="${2:-}"; _ip_ho="${3:-}"
  if [ -z "$_ip_pm" ] || [ -z "$_ip_hm" ] || [ "$_ip_pm" != "$_ip_hm" ]; then
    _inh_fail "the mode differs: the GO'd commit has '${_ip_pm:-absent}' at $_ip_path, the branch head has '${_ip_hm:-absent}'."
    return 2
  fi
  if [ "$_ip_pty" != blob ] || { [ "$_ip_pm" != 100644 ] && [ "$_ip_pm" != 100755 ]; }; then
    _inh_fail "$_ip_path must be a regular file at the GO'd commit (mode $_ip_pm): a symlink is not a design."
    return 2
  fi
  if [ -z "$_ip_po" ] || [ "$_ip_po" != "$_ip_ho" ]; then
    _inh_fail "the branch's copy differs from the GO'd blob: $_ip_path is ${_ip_po:-absent} at $_ip_w but ${_ip_ho:-absent} here." \
      "An edited design needs its own GO; an inherited one must be byte-identical."
    return 2
  fi
  return 0
}
_ip_quote() {
  # ---- step 5: the child QUOTES the parent — go-by byte for byte, token exactly (N2, M1, M2).
  _ip_cgb="$(printf '%s\n' "$_body" | sed -n 's/^go-by: //p' | head -1)"
  if [ "$_ip_cgb" != "$_ip_gb" ]; then
    _inh_fail "the child's go-by must equal the parent's byte for byte (the child cannot name a different GO-giver)." \
      "expected --go-by '$_ip_gn'"
    return 2
  fi
  _ip_ptk="$(_cb_unquote "$(printf '%s\n' "$_ip_pb" | sed -n 's/^approval-token: //p' | head -1)")"
  if [ -z "$(printf '%s' "$_ip_ptk" | tr -d ' \t')" ]; then
    _inh_fail "the parent token is empty after stripping its quotes: there is no GO text to quote, so it cannot be inherited."
    return 2
  fi
  _ip_ctk="$(_cb_unquote "$(printf '%s\n' "$_body" | sed -n 's/^approval-token: //p' | head -1)")"
  _ip_want="inherits $_ip_w: $_ip_ptk"
  if [ "$_ip_ctk" != "$_ip_want" ]; then
    _inh_fail "the child's token must be exactly 'inherits <P>: <the parent's token>' (equality, not containment)." \
      "expected --token '$_ip_want' (or the same words in a file given as --token-file)" \
      "and --go-by '$_ip_gn' (copy <P> into the token (--token or --token-file) exactly as it is written in --basis)."
    return 2
  fi
  _ip_ps="$(_cb_clean "$(printf '%s\n' "$_ip_pb" | sed -n 's/^scope: //p' | head -1)")"
  _ip_pr="$(_cb_clean "$(printf '%s\n' "$_ip_pb" | sed -n 's/^kit-row: //p' | head -1)")"
  _ip_gc="$(_cb_clean "$_ip_gn")"
  if [ "$_cbc" -eq 1 ]; then
    CB_INH_DESC="INHERITED: hash $(printf '%.12s' "$_cbc_hex") file design/$_cbc_name, GO'd at $_ip_w by $_ip_gc (parent scope $_ip_ps, kit-row $_ip_pr); a fresh copy of the file hashes to it."
    return 0
  fi
  CB_INH_DESC="INHERITED: $_ip_path at blob $(printf '%.12s' "$_ip_po") mode $_ip_pm, GO'd at $_ip_w by $_ip_gc (parent scope $_ip_ps, kit-row $_ip_pr); this branch's copy is identical."
  return 0
}
check_inherited_parent() {
  _ip_w="$1"; _ip_path="$2"
  _ip_parent_record || return 2
  _ip_parent_identity || return 2
  _ip_blob_identity || return 2
  _ip_quote || return 2
  return 0
}

# ---- SWAS-1297 (P4b-1): the CONTRIBUTOR ARM's helpers. In contributor mode the design is not a committed path: the GO's `basis:` is
# `sha256:<hex> design/<name>.md` (or `<P>:sha256:<hex> design/<name>.md` for a child), and the file lives in the records dir OUTSIDE the
# clone. Every read of that file goes through the lib's fresh-copy lookup (kit_record_named: the name is checked, the file must be a
# regular non-symlink, and the COPY is what is hashed), so the bytes judged are the bytes hashed. Each failure is rc 2 (never a wait).
_cbc_fail() {   # <headline> [detail...] — prints the refusal on stderr, returns 2
  echo "FAIL: ceremony-binding — CONTRIBUTOR DESIGN: $(_cb_clean "$1")" >&2
  shift
  for _cf_l in "$@"; do echo "      $(_cb_clean "$_cf_l")" >&2; done
  return 2
}
# _cbc_empty_anchor <commit> — 0 only for an EMPTY ANCHOR: exactly one parent and the SAME tree as that parent.
_cbc_empty_anchor() {
  _ea_w="$(_cbg rev-list --parents -n 1 "$1" 2>/dev/null)" || return 1
  # shellcheck disable=SC2086 # deliberate word-split of "<sha> <parent>..."
  set -- $_ea_w
  [ "$#" -eq 2 ] || return 1
  _ea_t="$(_cbg rev-parse -q --verify "$1^{tree}" 2>/dev/null)" || return 1
  _ea_pt="$(_cbg rev-parse -q --verify "$2^{tree}" 2>/dev/null)" || return 1
  [ -n "$_ea_t" ] && [ "$_ea_t" = "$_ea_pt" ]
}
# _cbc_records <scratch> — the records dir for this target and write remote (sets _cbc_rec); the lib's own reason is relayed.
_cbc_records() {
  _cbc_rec="$(kit_records_dir "$TGT" "$G_REMOTE" 2>"$1/err")" || _cbc_rec=""
  if [ -z "$_cbc_rec" ]; then
    _cr_m="$(head -n 1 "$1/err" 2>/dev/null | LC_ALL=C tr -d '[:cntrl:]' | LC_ALL=C cut -c1-160)"
    _cbc_fail "the records dir is unusable: ${_cr_m:-no reason given}" \
      "The design a contributor GO names lives in the records dir outside the clone, and it could not be read (fail closed)." || return 2
  fi
  return 0
}
# _cbc_named <scratch> <name> <hex> <what> — a fresh copy of design/<name> that hashes to <hex> (sets _cbc_cp), else rc 2.
_cbc_named() {
  _cbc_cp="$(kit_record_named "$_cbc_rec/design" "$2" "$3" 1048576 "$1" 2>/dev/null)" || _cbc_cp=""
  if [ -z "$_cbc_cp" ]; then
    _cbc_fail "the $4 the GO names cannot be bound: design/$2 against the recorded sha256 $3" \
      "It is absent, not a regular file, over the size cap, or its bytes no longer hash to the recorded value." \
      "An edited file needs its own GO (or a recorded erratum)." || return 2
  fi
  return 0
}
# _cbc_errata <scratch> — PE2: ONE line `basis-errata: <entry>[,<entry>]...`, each entry exactly `sha256:<hex> design/<name>.md`, comma
# separated with no spaces, at most 16, no duplicate. Any bad entry makes the record DEFECTIVE; each entry is bound like the design.
_cbc_errata() {
  printf '%s\n' "$_body" | grep -q '^basis-errata:' || return 0
  _ce_v="$(printf '%s\n' "$_body" | sed -n 's/^basis-errata: //p' | head -1)"
  # R5/S2: the lib's kit_errata_parse is the ONE parser (one entry per output line; any bad entry prints nothing and returns 1). It does not
  # say which rule failed, so the refusal names them all.
  _ce_l="$(kit_errata_parse "$_ce_v" 2>/dev/null)" || _ce_l=""
  if [ -z "$_ce_l" ]; then
    _cbc_fail "the basis-errata line is DEFECTIVE: $(_rr_cut120 "$_ce_v")" \
      "Each entry must be exactly 'sha256:<64 hex> design/<name>.md', comma-separated: an entry that is empty or padded with a space," \
      "listed twice, or not 'sha256:<64 hex> design/<name>.md', or more than 16 entries, makes the record DEFECTIVE." || return 2
  fi
  while IFS= read -r _ce_e; do
    [ -n "$_ce_e" ] || continue
    if ! kit_basis_parse "$_ce_e" || [ -n "$KB_P" ]; then
      _cbc_fail "a basis-errata entry is not 'sha256:<64 hex> design/<name>.md': $(_rr_cut120 "$_ce_e")" || return 2
    fi
    _cbc_named "$1" "${KB_NAME#design/}" "$KB_HEX" erratum || return 2
  done <<CBC_ERRATA_EOF
$_ce_l
CBC_ERRATA_EOF
  return 0
}
# _cbc_mkscratch / _cbc_rmscratch (S6) — a scratch dir for the copies. In production an INT/TERM trap removes the live one; under selftest the dir
# nests in the run's own scratch (_cb_scratch_root), whose trap cleans it. _cbc_mkscratch sets _cbc_sd ("" and rc 1 on failure).
_cbc_mkscratch() {
  _cms_root="${_cb_scratch_root:-${TMPDIR:-/tmp}}"
  _cbc_sd="$(mktemp -d "$_cms_root/cbc.XXXXXX" 2>/dev/null)" || _cbc_sd=""
  [ -n "$_cbc_sd" ] || return 1
  if [ -z "$_cb_scratch_root" ]; then
    _cb_scratch_live="$_cbc_sd"
    # Nit 6: one cleanup, two traps, so each signal keeps its conventional status (INT 130, TERM 143).
    trap 'rm -rf "$_cb_scratch_live"; exit 130' INT
    trap 'rm -rf "$_cb_scratch_live"; exit 143' TERM
  fi
  return 0
}
_cbc_rmscratch() {   # <dir>
  rm -rf "$1"
  if [ -z "$_cb_scratch_root" ]; then _cb_scratch_live=""; trap - INT TERM; fi
}
# _cbc_basis_in <scratch> — judges the record's basis in contributor mode. Reads $_basis and $_body. On success the design is bound by hash
# (CB_BOUND_HEX/CB_BOUND_NAME), and $_inh/$_inh_p/$_basis are set for the inherited arm exactly as the committed-path form sets them.
_cbc_basis_in() {
  if ! kit_basis_parse "$_basis"; then
    _cbc_fail "the basis '$(_rr_cut120 "$_basis")' is not a hash-form value ('sha256:<64 hex> design/<name>.md')." \
      "A tree path names a committed artifact; contributor mode binds by sha256 to a file in the records dir, so a tree-path basis is defective."
    return 2
  fi
  _cbc_p="$KB_P"; _cbc_hex="$KB_HEX"; _cbc_name="${KB_NAME#design/}"
  _cbc_records "$1" || return 2
  _cbc_named "$1" "$_cbc_name" "$_cbc_hex" design || return 2
  if obl_is_placeholder "$_cbc_cp"; then
    _cbc_fail "the design the GO names is a PLACEHOLDER (${OBL_PLACEHOLDER_REASON:-template}): design/$_cbc_name"
    return 2
  fi
  _cbc_errata "$1" || return 2
  CB_BOUND_HEX="$_cbc_hex"; CB_BOUND_NAME="$_cbc_name"
  if [ -n "$_cbc_p" ]; then _inh=1; _inh_p="$_cbc_p"; _basis="${_basis#*:}"; else _inh=0; _inh_p=""; fi
  return 0
}
_cbc_basis() {   # the scratch dir is made and removed here, so no path survives the call
  _cbc_mkscratch || _cbc_sd=""
  _cbw_d="$_cbc_sd"
  if [ -z "$_cbw_d" ]; then _cbc_fail "no scratch directory could be made (fail closed)." || return 2; fi
  _cbw_rc=0; _cbc_basis_in "$_cbw_d" || _cbw_rc=$?
  _cbc_rmscratch "$_cbw_d"
  return "$_cbw_rc"
}
# _cbc_declaring_sha <head> — SWAS-1270 (P6a, erratum E3): the sha the head's Kit-Row is read at. ONE derivation, loop-state's (the one review-lane's
# rl_declaring_sha asks): `loop-state.sh --declaring <head> --target <TGT>`, plus `--trunk <CB_TRUNK>` when this run was given --trunk. A forge "Update branch"
# merge carries no trailers; loop-state moves to the declared first parent only in contributor mode and only when its five legs hold.
# FAILS CLOSED TO THE HEAD: a child that fails, or prints anything but one 40-hex name of a commit in the target, makes the answer the head.
# SWAS-1270 (P6a review): the answer must also BE the head or an ANCESTOR of it, and the child runs with KIT_ADAPTERS_DIR / KIT_UNION_LIB scrubbed (the
# rl_bound_design way: they move the class set the child's own run could consult).
_cbc_declaring_sha() {   # $1 = head
  # The trunk is CB_TRUNK, the bare branch name this run's --trunk gave: the contributor arm refuses --base-ref, and containment leg 2 reads
  # refs/remotes/<write remote>/<CB_TRUNK> (default when empty), so the child tests ancestry against the same trunk. Empty: no --trunk, the child's default.
  _cds_t="${CB_TRUNK:-}"
  if [ -n "$_cds_t" ]; then
    _cds_o=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/loop-state.sh" --declaring "$1" --trunk "$_cds_t" --target "$TGT" 2>/dev/null) || { printf '%s\n' "$1"; return 0; }
  else
    _cds_o=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "$DIR/conformance/loop-state.sh" --declaring "$1" --target "$TGT" 2>/dev/null) || { printf '%s\n' "$1"; return 0; }
  fi
  case "$_cds_o" in
    *[!0-9a-f]*|'') printf '%s\n' "$1"; return 0 ;;
  esac
  if [ "${#_cds_o}" -ne 40 ] || ! _cbg cat-file -e "$_cds_o^{commit}" 2>/dev/null; then printf '%s\n' "$1"; return 0; fi
  if [ "$_cds_o" != "$1" ] && ! _cbg merge-base --is-ancestor "$_cds_o" "$1" 2>/dev/null; then printf '%s\n' "$1"; return 0; fi
  printf '%s\n' "$_cds_o"
}
# _cbc_kitrow — the graded head carries EXACTLY ONE Kit-Row trailer and it equals the record's kit-row. SWAS-1270 (E3): the head's trailer is read at
# the declaring commit (_cbc_declaring_sha via CB_DECL_FN), so a forge sync merge over a declared P1 is judged by P1's row. Containment and the
# anchor's row below are unchanged.
_cbc_kitrow() {
  _kr_rec="$(printf '%s\n' "$_body" | sed -n 's/^kit-row: //p' | head -1)"
  _kr_at=$("$CB_DECL_FN" "$_graded_head") || _kr_at=""
  [ -n "$_kr_at" ] || _kr_at="$_graded_head"
  _kr_who="the graded head's"
  if [ "$_kr_at" != "$_graded_head" ]; then _kr_who="the declaring commit $(printf '%.12s' "$_kr_at")'s (clean trunk sync merge)"; fi
  _kr_head="$(_cbg log -1 --no-show-signature --format='%(trailers:key=Kit-Row,valueonly)' "$_kr_at" 2>/dev/null)" || _kr_head=""
  _kr_n="$(printf '%s\n' "$_kr_head" | awk 'NF { n++ } END { print n + 0 }')"
  _kr_v="$(printf '%s\n' "$_kr_head" | awk 'NF { print; exit }')"
  if [ "$_kr_n" -ne 1 ] || [ -z "$_kr_rec" ] || [ "$_kr_v" != "$_kr_rec" ]; then
    _cbc_fail "$_kr_who Kit-Row trailer ('$(_rr_cut120 "$_kr_v")', $_kr_n trailer(s)) differs from the GO record's kit-row ('$(_rr_cut120 "$_kr_rec")')." \
      "A GO binds the row it approved: the head must carry exactly one Kit-Row trailer, equal to the record's." || return 2
  fi
  # S3: the approved ANCHOR commit carries the row too, exactly once, and it is the record's.
  _kr_an="$(_cbg log -1 --no-show-signature --format='%(trailers:key=Kit-Row,valueonly)' "$_asha" 2>/dev/null)" || _kr_an=""
  _kr_ann="$(printf '%s\n' "$_kr_an" | awk 'NF { n++ } END { print n + 0 }')"
  _kr_anv="$(printf '%s\n' "$_kr_an" | awk 'NF { print; exit }')"
  if [ "$_kr_ann" -ne 1 ] || [ "$_kr_anv" != "$_kr_rec" ]; then
    _cbc_fail "the approved anchor's Kit-Row trailer ('$(_rr_cut120 "$_kr_anv")', $_kr_ann trailer(s)) differs from the GO record's kit-row ('$(_rr_cut120 "$_kr_rec")')." \
      "The empty anchor 'chore: design approved for <Kit-Row>' must carry exactly one Kit-Row trailer, equal to the record's." || return 2
  fi
  return 0
}
# _ip_hash_identity — the inherited arm's step 4 in contributor mode: the parent and the child name ONE hash, and a fresh copy hashes to it.
_ip_hash_identity() {
  _cbc_mkscratch || _cbc_sd=""
  _ih_d="$_cbc_sd"
  if [ -z "$_ih_d" ]; then _inh_fail "no scratch directory could be made (fail closed)."; return 2; fi
  _ih_rc=0
  if _cbc_records "$_ih_d" 2>/dev/null && _cbc_named "$_ih_d" "$_cbc_name" "$_cbc_hex" "inherited design" 2>/dev/null; then
    _ip_po="$_cbc_hex"; _ip_pm="hash"
  else
    _inh_fail "the inherited design design/$_cbc_name no longer hashes to $_cbc_hex in the records dir: an edited design needs its own GO."
    _ih_rc=2
  fi
  _cbc_rmscratch "$_ih_d"
  return "$_ih_rc"
}

# _cb_errata_basis — SWAS-1473 errata E1: is the record in $_body an ERRATA GO? Returns 0 only for a 'gate: design' record whose basis is a
# bare docs/architecture/*-errata.md or *-errata-<digits>.md, whose sibling *-design.md matches CB_DESIGN_GLOB and is tracked in the graded
# tree. Mirrors `record`'s E2 globs; cell CE4 pins the accepted set here and cross-checks that promotion-verify's _pv_basis_role, extracted
# from the kit's script, classifies each row the same way. Any other shape (inherited form,
# contributor hash form, untracked sibling, '..' or absolute path) returns 1 and goes to the design arm as before. Sets CB_ERRATA_BASIS and
# CB_ERRATA_SIB on 0.
_cb_errata_basis() {
  [ "$(_record_gate_type "$_body")" = design ] || return 1
  [ "${_cb_contrib:-0}" -eq 0 ] || return 1
  _eb="$(printf '%s\n' "$_body" | sed -n 's/^basis: //p' | head -1)"
  case "$_eb" in
    ''|/*|*..*) return 1 ;;
  esac
  case "$_eb" in
    *\**|*\?*|*\[*) return 1 ;;
  esac
  if printf '%s\n' "$_eb" | grep -Eq '^[0-9a-fA-F]{7,40}:'; then return 1; fi
  # a basis the design glob matches is a design basis (E2's precedence)
  # shellcheck disable=SC2254 # UNQUOTED ON PURPOSE: CB_DESIGN_GLOB is a glob pattern.
  case "$_eb" in $CB_DESIGN_GLOB) return 1 ;; esac
  case "$_eb" in
    docs/architecture/*-errata.md) _eb_sib="${_eb%-errata.md}-design.md" ;;
    docs/architecture/*-errata-*.md)
      _eb_n="${_eb%.md}"; _eb_n="${_eb_n##*-errata-}"
      case "$_eb_n" in
        ''|*[!0-9]*) return 1 ;;
      esac
      _eb_sib="${_eb%-errata-"$_eb_n".md}-design.md" ;;
    *) return 1 ;;
  esac
  # shellcheck disable=SC2254 # UNQUOTED ON PURPOSE: CB_DESIGN_GLOB is a glob pattern (the design arm matches it the same way).
  case "$_eb_sib" in
    $CB_DESIGN_GLOB) : ;;
    *) return 1 ;;
  esac
  ( GIT_LITERAL_PATHSPECS=1; export GIT_LITERAL_PATHSPECS; _cbg ls-files --error-unmatch -- "$_eb_sib" ) >/dev/null 2>&1 || return 1
  CB_ERRATA_BASIS="$_eb"; CB_ERRATA_SIB="$_eb_sib"
  return 0
}

# check_design_record — the DOWNSTREAM legs, shared VERBATIM by both modes (B2: refactor-in-place,
# no fork of the predicate — CI and --pre-push run these exact lines). Reads $_body, $_design_note
# $_cls and $_graded_head (set by the caller's record search) plus NOTES_REF / CB_DESIGN_GLOB /
# CB_GOV_GLOB; on success sets CB_DESIGN_DOC, CB_RECORD_TYPE and $_appr for the caller's verdict text. Returns 0 = the record survives every
# leg; 2 = the record is DEFECTIVE, reason on stderr. The rc-2-everywhere rule is inherited
# (WAITING-GATES-RENDER-AS-RED): every refusal below is an anomaly, never a wait.
check_design_record() {
  # ---- C8: WHICH ARM IS JUDGING THIS RECORD. Derived from the record itself through the ONE
  # classifier, before any leg runs, because two legs below differ by arm (the basis GLOB, and the
  # governance-only diff-shape guard) and everything else is shared VERBATIM — the same
  # refactor-in-place discipline B2 applied to --pre-push, and for the same reason: a forked
  # predicate is two predicates that drift.
  # Reset per record: pass 2 re-adjudicates the survivor in THIS shell, so a flag left set by an
  # earlier record would let one record's judgment vouch for another's verdict line.
  CB_GOV_SUBSET_JUDGED=0
  CB_INH_DESC=""
  CB_BOUND_HEX=""; CB_BOUND_NAME=""
  _rt="$(_record_gate_type "$_body")" || _rt=""
  if [ "$_rt" = "design+governance" ]; then
    echo "FAIL: ceremony-binding — the GO record carries BOTH 'gate: design' and 'gate: governance'." >&2
    echo "      A record matching more than one accepted gate value is DEFECTIVE BY DISQUALIFICATION." >&2
    echo "      The two arms judge DIFFERENT things — a design basis, versus a governance basis plus" >&2
    echo "      the diff-shape guard — so dispatching on whichever line a matcher saw first would make" >&2
    echo "      the verdict a lottery on a hand-minted note (the #509 sort-order class, new door)." >&2
    echo "      Record ONE gate per GO: split it into two records, or drop the value that does not" >&2
    echo "      describe this change." >&2
    return 2
  fi
  if [ -z "$_rt" ]; then
    # Unreachable from the collect loop (which skips a record carrying neither value) — asserted here
    # anyway because check_design_record is called through TWO paths (pass 1 and the survivor's
    # re-adjudication) and an arm that silently defaulted would be the fail-open direction.
    echo "FAIL: ceremony-binding — the GO record carries no accepted gate value ('gate: design' or" >&2
    echo "      'gate: governance'); it cannot be adjudicated by either arm (fail closed)." >&2
    return 2
  fi
  # THE RECORD MUST NAME AN APPROVER (amendment §4.3, security HIGH-2). Before this the check read only
  # `gate:` and `basis:`, so a hand-written note with NO approver line passed and three shipped claims
  # about "a named human's recorded GO" were false. The label is the DERIVED assurance token that
  # promotion-verify.sh computes from the commit's own evidence — it is never accepted from input there,
  # so requiring it forces the record through the tool rather than a bare `git notes add`.
  _appr="$(printf '%s\n' "$_body" | sed -n 's/^approved-by: //p' | head -1)"
  case "$_appr" in
    ?*\ \[*\]) : ;;
    *) echo "FAIL: ceremony-binding — the GO record carries no valid 'approved-by: <id> [<label>]' line." >&2
       echo "      Record it through scripts/promotion-verify.sh record, which derives the label." >&2
       # ── rc 2 FROM HERE DOWN (WAITING-GATES-RENDER-AS-RED, design §8.3/§9.3). ──────────────────────
       # A scoped GO record EXISTS; it is DEFECTIVE. That is an anomaly, and anomalies are RED.
       # rc 1 is reserved, above, for the single state that is a normal stage of healthy work: no scoped
       # GO recorded yet. Everything past that point — a malformed approver line, a basis that is
       # missing, untracked, symlinked, traversing, or not a design artifact, a bad approved-sha — is a
       # defect a human must fix, and rendering it as the waiting yellow is how a broken record comes to
       # look like patience. If you add a new refusal below, it is rc 2 unless it is a genuine wait.
       return 2 ;;
  esac
  # ESCAPE THE BRACKET. `${_appr##*[}` has an UNESCAPED `[`, which starts a bracket expression in
  # POSIX pattern syntax. bash tolerates an unterminated one as a literal; DASH DOES NOT MATCH AT ALL
  # and returns the whole string. `/bin/sh` on ubuntu-latest IS dash, and every invocation of this
  # check is literal `sh` — the selftest inside the REQUIRED `conformance` job, the PR-context gate,
  # conformance/verify.sh, and the non-vacuity sweep. Measured: 16 of 25 legs FAIL under dash, and a
  # fully compliant branch is REJECTED on the production path. conformance/shellcheck.sh is green over
  # it, so nothing else in the fleet catches it.
  _label="${_appr##*\[}"; _label="${_label%]}"
  # EXACTLY ONE bracket group, and the id carries none. Found by self-attack: `##*[` is GREEDY, so
  # `approved-by: X [self-asserted] [committer]` extracted `committer` and a self-asserted record with an
  # appended decoy passed the control-plane tier. promotion-verify.sh already rejects '[' and ']'
  # ANYWHERE in --approved-by for the same reason (a mid-string decoy fooling a substring grep), so a
  # tool-written record can never have two groups — mirroring that rule here keeps the requirement
  # meaningful instead of decorative. (The claim that this "forces the record through the tool" was
  # RETRACTED — see below; it does not, and this file's own fixtures prove it.)
  # ⚠️ DO NOT RESTATE THE CLAIM THAT WAS HERE. It said requiring the label "forces the record through
  # the tool rather than a bare `git notes add`". THIS FILE'S OWN FIXTURES DISPROVE IT — _mkfix/_mkord/
  # _mklink all write `approved-by: … [committer]` with a bare `git notes add`, and legs 9/16/17 PASS on
  # them. Requiring the label makes a record SHAPED like a tool-written one; it does not authenticate
  # it. The true statement is the header's: a note BINDS, it does not AUTHENTICATE.
  _id="${_appr%% \[*}"
  case "$_id" in
    *'['*|*']'*|'')
      echo "FAIL: ceremony-binding — the approver id must not contain '[' or ']' (the assurance label is" >&2
      echo "      derived, never supplied). Got: $_appr" >&2
      return 2 ;;
  esac
  if [ "$_appr" != "$_id [$_label]" ]; then
    echo "FAIL: ceremony-binding — 'approved-by:' must be exactly '<id> [<label>]'; a trailing decoy" >&2
    echo "      label would otherwise override a weaker one. Got: $_appr" >&2
    return 2
  fi
  case "$_label" in
    # `authenticated:` is NOT a wildcard — promotion-verify.sh only ever derives `authenticated:
    # <forge>-review`, or (SWAS-1355, `record --go-act comment`) the exact literal `authenticated: github-comment`,
    # so `[authenticated: nonsense]` must not pass. Found by self-attack.
    "signed: gpg"|committer|"authenticated: "*-review|"authenticated: github-comment") : ;;
    "self-asserted")
      # Solo-compatible by design: for a design commit ON THIS BRANCH the owner IS its committer, so
      # [committer] is reached at no cost. `approver != author` is deliberately NOT imposed — unusable
      # solo, theatre here.
      # ⚠️ NOT TRUE OF AN ALREADY-MERGED DESIGN. Squash-merge replaces the committer with the forge —
      # measured 2026-07-29: 140 of 140 commits on `main` touching docs/architecture/*-design.md have
      # committer `GitHub <noreply@github.com>`, ZERO have the owner. So for an inherited design
      # [committer] is unreachable BY A HUMAN APPROVER — and this refusal is the one an inheriting
      # successor actually hits (it returns before the basis/touch checks below).
      # ⚠️⚠️ IT IS NOT UNREACHABLE, IT IS FORGEABLE. derive_assurance compares the caller-supplied
      # --approved-by string against %cn/%ce, so `--approved-by GitHub` on a squash-merged design
      # commit DERIVES [committer] and clears this bar. Measured end-to-end 2026-07-29 (security
      # re-review, then reproduced on this repo's own d347fd4). That makes the derivation an OPEN
      # HOLE, not a usability gap: the fix is to make the forge identity an UNACCEPTABLE APPROVER.
      # Boarded as ASSURANCE-FORGE-IDENTITY-ACCEPTED-AS-APPROVER. Do NOT read the message below as
      # "the weak path is impossible" — it is illegitimate, which prose cannot enforce.
      if [ "$_cls" = "control-plane" ]; then
        echo "FAIL: ceremony-binding — a control-plane DESIGN GATE needs an assurance stronger than" >&2
        echo "      [self-asserted]. Record with --approved-by matching the design commit's committer" >&2
        echo "      identity (yields [committer]) or sign the commit (yields [signed: gpg])." >&2
        echo "      A design GO binds to the COMMITTER of the design commit; [committer] is only as strong as" >&2
        echo "      user.name, and is hollow when the agent commits under the owner's identity." >&2
        echo "      ⚠️ INHERITING an already-merged design? The committer of a squash-merged commit is" >&2
        echo "      the FORGE, not a human. A GO naming the forge as approver is NOT a human approval" >&2
        echo "      and must not be recorded. Write THIS slice's own design artifact instead, which" >&2
        echo "      may CONFIRM the design you inherit rather than originate one. It records what" >&2
        echo "      it confirms, scope coverage, whether the inherited sizing still holds, deltas," >&2
        echo "      and inherited obligations. See skills/design ('Design provenance')." >&2
        echo "      THEN RE-RECORD the GO with --basis <the new artifact> and --approved-sha <the" >&2
        echo "      commit that touches it>. The label derives from approved-sha, so a new artifact" >&2
        echo "      with the old record still fails here." >&2
        return 2
      fi ;;
    *) echo "FAIL: ceremony-binding — unrecognised assurance label '[$_label]' on the GO record." >&2
       return 2 ;;
  esac

  # ---- Identification: the GO record NAMES the artifact, in its `basis:` field.
  # The pointer originally stopped the WITHDRAWN ordering predicate accepting ANY design doc in history
  # (every one is an ancestor of everything, so it would have gone VACUOUSLY GREEN). Ordering is gone —
  # see the tombstone below — so the pointer now does one job: bind the GO to the artifact. NO ordering claim.
  _basis="$(printf '%s\n' "$_body" | sed -n 's/^basis: //p' | head -1)"
  if [ -z "$_basis" ] || [ "$_basis" = "(none recorded)" ]; then
    echo "FAIL: ceremony-binding — the '--gate design' record on $_design_note names no artifact." >&2
    echo "      Re-record it with --basis <path-to-the-design-doc>." >&2
    return 2
  fi
  # SWAS-392 — THE INHERITED FORM. A DESIGN record whose basis matches `^<7-40 hex>:` names the owner's
  # GO'd design as `<P>:<path>`. ANCHORED (a basis that merely contains a `:` is a bare path, judged
  # exactly as before), and design arm only (the governance arm's glob refuses the form). From here on
  # `_basis` is the PATH; every path check below applies to it unchanged, and only the touch check is
  # replaced (by check_inherited_parent).
  # SWAS-1297: in contributor mode a DESIGN record's basis is a hash into the records dir (the committed-path checks below do not apply:
  # there is no tracked file); _cbc_basis binds it and sets _inh/_inh_p/_basis. The governance arm keeps the committed-path form.
  _cbc=0
  # S1: a governance record names a committed meta-control artifact, and the committed-path arm would skip the empty-anchor, Kit-Row and hash
  # binding yet still print the (attested, local) pass. Contributor mode binds designs only, so a surviving governance record is refused.
  if [ "$_cb_contrib" -eq 1 ] && [ "$_rt" = "governance" ]; then
    _cbc_fail "a 'gate: governance' record is not bound in contributor mode: governance records are not bound here (contributor mode binds a design by sha256 only)." \
      "Record the GO as 'gate: design' on an empty anchor: a design-gate record in the records dir, bound by sha256." || return 2
  fi
  if [ "$_cb_contrib" -eq 1 ] && [ "$_rt" = "design" ]; then _cbc=1; fi
  if [ "$_cbc" -eq 1 ]; then
    _cbc_basis || return 2
  else
  _inh=0; _inh_p=""
  if [ "$_rt" = "design" ] && printf '%s\n' "$_basis" | grep -Eq '^[0-9a-fA-F]{7,40}:'; then
    _inh=1; _inh_p="${_basis%%:*}"; _basis="${_basis#*:}"
  fi
  # SWAS-1355 (committed-path arm only): a bare-path record is never the inherited child, so `go-act: inherited` on it is DEFECTIVE
  # (CB-INH-BAREPATH), and its go-by label is judged as the inherited parent's is (CB-GOBY-LABEL). The child's own go-by is judged
  # through its parent, whose record must carry the comment shape. The block also runs on a contributor hash-form bare basis,
  # where it has no effect, because contributor records carry [self-asserted] and the CBP4B cells pin those verdicts.
  if [ "$_inh" = 0 ]; then
    if printf '%s\n' "$_body" | grep -qx 'go-act: inherited'; then
      echo "FAIL: ceremony-binding — the GO record carries 'go-act: inherited' but its basis is a bare path, not '<P>:<path>': that marker belongs to an inherited child only." >&2
      return 2
    fi
    if ! _cb_goby_check "$_body"; then echo "FAIL: ceremony-binding — $_gc_msg" >&2; return 2; fi
    # SWAS-1375 item 4: under origin's DESIGN_GO_ACT=comment a bare-path DESIGN record must be comment-shaped (typed = DEFECTIVE, rc 2, so
    # the B7 rule lets a comment sibling survive); an unreadable dial refuses too. The governance arm and the contributor arm are untouched.
    if [ "$_rt" = design ] && [ "$_cbc" -eq 0 ]; then
      if ! _cb_dial_check "$_body" "this design record"; then echo "FAIL: ceremony-binding — $_dr_msg" >&2; return 2; fi
    fi
  fi

  # PATH SAFETY. `basis:` is free text written by a human at GO time, so it is untrusted input to this
  # check. Reject an absolute path or any `..` segment BEFORE touching the filesystem, then require the
  # path to be a TRACKED file — `git ls-files --error-unmatch` also confines it to the repository, so a
  # symlink pointing outside the tree cannot satisfy the gate.
  case "$_basis" in
    /*|*..*)
      echo "FAIL: ceremony-binding — refusing a basis path that is absolute or contains '..'." >&2
      return 2 ;;
  esac
  # IT MUST BE A DESIGN ARTIFACT. Without this the chain validated traversal -> tracked -> non-symlink
  # -> non-placeholder and never asked WHAT the file is, so pointing `basis:` at any substantive
  # markdown the payload commit already touched satisfied the DESIGN GATE. Both reviewers reproduced it
  # independently on repos containing ZERO design documents (`basis: README.md`, `basis: CHANGELOG.md`).
  # Evade cost: zero — cheaper than all five defeats that got the ordering predicate withdrawn, and it
  # defeated the gate's entire remaining claim. It also made five shipped surfaces false, every one of
  # which says "design artifact".
  # The pattern is the kit's OWN convention (design §8, plan T1, and every design doc in this repo), so
  # this constrains the check to what the surfaces already promised rather than inventing a rule.
  # Adopters who keep designs elsewhere change CB_DESIGN_GLOB; the default is the kit convention.
  # C8 — DELTA (i) OF TWO: the GLOB is the arm's, and ONLY the glob. The governance arm asks the same
  # question ("is the basis the kind of artifact this gate names?") against the kind of artifact a
  # governance GO actually rides on — the meta-control panel record. The design arm is BYTE-UNCHANGED,
  # which is why the live defective record `1d9f0afa` (gate: design + a meta-control basis) STAYS
  # defective: the ledger's honesty about the gap is not retro-cured by closing the gap.
  if [ "$_rt" = "governance" ]; then
    # shellcheck disable=SC2254 # UNQUOTED ON PURPOSE: CB_GOV_GLOB is a glob pattern — see below.
    case "$_basis" in
      $CB_GOV_GLOB) : ;;
      *)
        echo "FAIL: ceremony-binding — basis '$_basis' is not a governance artifact." >&2
        echo "      Expected $CB_GOV_GLOB (the kit convention, e.g." >&2
        echo "      docs/architecture/2026-08-11-meta-control-39.md)." >&2
        echo "      A 'gate: governance' GO names the meta-control artifact of the sitting it records." >&2
        echo "      A design document is the DESIGN arm's basis, not this one — pointing a governance" >&2
        echo "      GO at one is the very workaround this arm exists to retire." >&2
        return 2 ;;
    esac
  else
  # shellcheck disable=SC2254 # UNQUOTED ON PURPOSE: CB_DESIGN_GLOB is a glob pattern and must be
  # expanded as one. Quoting it would match the literal string `docs/architecture/*-design.md`, which no
  # real path equals — the constraint would silently never match and every basis would be refused.
  case "$_basis" in
    $CB_DESIGN_GLOB) : ;;
    *)
      echo "FAIL: ceremony-binding — basis '$_basis' is not a design artifact." >&2
      echo "      Expected $CB_DESIGN_GLOB (the kit convention, e.g." >&2
      echo "      docs/architecture/2026-07-26-my-slice-design.md)." >&2
      echo "      A GO naming an arbitrary tracked file is not a recorded DESIGN decision." >&2
      return 2 ;;
  esac
  fi
  if ! _cbg ls-files --error-unmatch -- "$_basis" >/dev/null 2>&1; then
    echo "FAIL: ceremony-binding — the design artifact named by the GO record is not a tracked file:" >&2
    echo "      $_basis" >&2
    return 2
  fi
  # REFUSE A SYMLINK (git mode 120000). `ls-files --error-unmatch` proves the LINK is tracked; it does
  # NOT confine the target — obl_is_placeholder's `[ -r ]` and greps then FOLLOW it to content outside
  # the repository that appears in no diff. Reproduced by security review (MED-5) with a tracked
  # `docs/architecture/x-design.md -> ../../../outside/notes.md`. The header previously CLAIMED this was
  # closed by ls-files, which was false; now it is closed here and the claim is true.
  if [ "$(_cbg ls-files -s -- "$_basis" 2>/dev/null | awk '{print $1}')" = "120000" ]; then
    echo "FAIL: ceremony-binding — the design artifact is a SYMLINK; its content is not in this tree:" >&2
    echo "      $_basis" >&2
    return 2
  fi

  # ---- Is the artifact REAL, or a stub? Reuse the engine's placeholder detector rather than
  # re-implementing stub vocabulary: it already defeats "eight lines of prose under a heading", already
  # fails closed on an unreadable record, and already refuses a malformed pattern.
  # SWAS-1292: the artifact is read from the GRADED working tree, so under --target the cwd is the target for
  # exactly this call (the path is repo-relative) and is restored after, in this shell, so the reason survives.
  _cb_ph=0
  if [ -n "$TGT" ]; then
    _cb_ph_cwd="$(pwd)"
    cd "$TGT" || return 2
    if obl_is_placeholder "$_basis"; then _cb_ph=1; fi
    cd "$_cb_ph_cwd" || return 2
  elif obl_is_placeholder "$_basis"; then
    _cb_ph=1
  fi
  if [ "$_cb_ph" -eq 1 ]; then
    echo "FAIL: ceremony-binding — the design artifact is a PLACEHOLDER (${OBL_PLACEHOLDER_REASON:-template}):" >&2
    echo "      $_basis" >&2
    return 2
  fi

  fi   # end of the committed-path form (SWAS-1297: the contributor arm skips it)
  # shellcheck disable=SC2034 # consumed by T3's ancestry predicate, which resolves the commit that
  # introduced this artifact and asserts it precedes every implementation commit on the branch.
  # ---- Bind the GO to the ARTIFACT, and use it as the ordering anchor (round 3, owner-ratified).
  # The scope binding tied the RECORD to this change; the ARTIFACT stayed unbound, so a scoped GO could
  # name any pre-existing design doc whose first add is an ancestor of everything — and security
  # reproduced a brand-new branch with ZERO design authored passing on the production path.
  # `approved-sha:` is the field that closes it: promotion-verify.sh requires it, validates it resolves,
  # and derives the assurance label FROM it, so it is the one field already bound to real evidence.
  # It ALSO replaces the previous anchor. That was `git log --diff-filter=A … | tail -1` — the OLDEST
  # add of the path — which security defeated by writing the design after the payload at a path that had
  # existed and been deleted earlier in history: the stale add won and the ordering went vacuous.
  _asha="$(printf '%s\n' "$_body" | sed -n 's/^approved-sha: //p' | head -1)"
  case "$_asha" in
    ''|-*)
      # NO temp-file cleanup here: this validation now runs BEFORE $_trig/$_pcache exist, and under
      # `set -u` referencing them would abort the whole run — which is exactly what it did, killing the
      # selftest mid-list with no diagnostic at all.
      echo "FAIL: ceremony-binding — the GO record carries no usable 'approved-sha:' line." >&2
      return 2 ;;
  esac
  # NORMALISE FIRST. `git rev-list` always prints 40-hex, but promotion-verify.sh stores
  # `approved-sha:` VERBATIM as typed — it only checks resolvability, it never canonicalises. Measured
  # on this repo's real ledger: 34 of 61 records are 40-char, 24 are 7-char, 3 are 8-char. Comparing
  # the raw string against rev-list's output therefore FALSE-REDs 27 of 61 real records on a fully
  # compliant branch, with a message accusing the operator of the one thing they did correctly.
  # Reproduced before this fix. An uppercase 40-char SHA is the same class (rev-parse accepts it,
  # rev-list emits lowercase).
  # SHAPE FIRST, THEN NORMALISE. Normalising with `rev-parse` alone widened the field from an object
  # NAME to ANY git revision expression: `approved-sha: HEAD` and `approved-sha: <branch>` both began
  # to pass, and each RE-RESOLVES on every run to whatever the tip is at check time. That is not a
  # binding at all — it is the opposite of one, and it landed squarely on the single claim this slice
  # retained after the ordering withdrawal. Introduced by my own normalisation fix; caught in review.
  # `${#var}` is POSIX and dash-safe.
  _asha_raw="$_asha"
  case "$_asha" in
    ''|*[!0123456789abcdefABCDEF]*)
      echo "FAIL: ceremony-binding — approved-sha must be a hex object name, not a revision" >&2
      echo "      expression (a name like HEAD or a branch re-resolves at check time and binds" >&2
      echo "      nothing). Got: $_asha_raw" >&2
      return 2 ;;
  esac
  if [ "${#_asha}" -lt 7 ] || [ "${#_asha}" -gt 40 ]; then
    echo "FAIL: ceremony-binding — approved-sha must be 7-40 hex characters. Got: $_asha_raw" >&2
    return 2
  fi
  _asha="$(_cbg rev-parse -q --verify "${_asha}^{commit}" 2>/dev/null)" || _asha=""
  if [ -z "$_asha" ]; then
    echo "FAIL: ceremony-binding — approved-sha '$_asha_raw' does not resolve to a commit in this repo." >&2
    return 2
  fi
  # THE BINDING ITSELF: the approved commit must actually TOUCH the artifact it approves. Without this a
  # GO could name design doc A while approving commit B, and neither would constrain the other.
  # $_basis, not $CB_DESIGN_DOC: this validation now runs BEFORE that assignment, and under `set -u`
  # naming it here aborts the run with no diagnostic — which is precisely how it failed.
  if [ "$_cbc" -eq 1 ]; then
    # SWAS-1297: the GO sits on an EMPTY ANCHOR (one parent, the parent's tree), so there is no artifact for it to touch; the design is
    # bound by hash above. An inherited child quotes the parent's anchor; the row the head carries must be the row the GO approved.
    if ! _cbc_empty_anchor "$_asha"; then
      _cbc_fail "the approved commit $_asha is not an empty anchor (exactly one parent and the parent's tree)." \
        "A contributor GO sits on an empty commit 'chore: design approved for <Kit-Row>', so it cannot carry work." || return 2
    fi
    if [ "$_inh" = 1 ]; then check_inherited_parent "$_inh_p" "$_basis" || return 2; fi
    _cbc_kitrow || return 2
  elif [ "$_inh" = 1 ]; then
    # SWAS-392: the child's approved commit need not touch the design (it is a plan commit on the
    # branch); what binds is the OWNER's GO at P and the byte-identical blob. Containment (below) is
    # unchanged and still runs on the child's approved sha.
    check_inherited_parent "$_inh_p" "$_basis" || return 2
  elif [ "$(_cbg rev-list -1 "$_asha" -- "$_basis" 2>/dev/null)" != "$_asha" ]; then
    echo "FAIL: ceremony-binding — the approved commit does not touch the artifact it approves." >&2
    echo "      approved-sha: $_asha" >&2
    echo "      basis:        $_basis" >&2
    echo "      A GO must approve a commit that touches the design it names." >&2
    # SIGNPOST THE ESCAPE, DO NOT RELAX THE CHECK. This refusal is correct — it is the DESIGN STAGE
    # being enforced against a change-set with no design artifact of its own. Restating the rule was
    # not enough: a whole session was spent rediscovering the compliant path and then proposing to
    # delete this predicate twice. The ONE compliant satisfier is named here, and the artifact-to-scope
    # hole is warned against — an earlier draft offered it as "option 2" and security review measured
    # that as an endorsed bypass on a bound required context. So the next reader does
    # not repeat that. See docs/architecture/2026-07-29-ceremony-binding-inherits-d12-design.md.
    echo "      The compliant way to satisfy this:" >&2
    echo "        Write THIS slice's own design artifact and approve a commit that touches it." >&2
    echo "        It may ORIGINATE a design, or CONFIRM one you inherit (from the owner, a" >&2
    echo "        previous slice, or a backlog story's design link). A confirming design is a" >&2
    echo "        full design artifact: it records what it confirms, scope coverage, whether the" >&2
    echo "        inherited sizing still holds, deltas, and inherited obligations. See" >&2
    echo "        skills/design ('Design provenance')." >&2
    echo "        Or, when this branch carries the owner's GO'd design BYTE FOR BYTE (same blob, same mode):" >&2
    echo "        record --basis <the GO'd commit>:<path> (git's own <commit>:<path> notation) on a" >&2
    echo "        NON-HEAD branch commit such as this slice's plan commit, with the parent's --go-by" >&2
    echo "        and --token 'inherits <P>: <the parent token, verbatim>'. Copy <P> into --token exactly" >&2
    echo "        as it is written in --basis (the same hex, the same length); a refusal prints the" >&2
    echo "        exact expected --token. The GO'd commit must stay reachable from origin (D-240819-4)." >&2
    echo "      Do NOT instead point approved-sha at some older design's own commit to make this" >&2
    echo "      pass: NOTHING here binds the artifact's CONTENT to this change (only the RECORD is" >&2
    echo "      scope-bound), so that satisfies the gate with no design for the work at hand." >&2
    return 2
  fi

  # ---- Δ2 REACHABILITY CONTAINMENT (BRANCH-SCOPE-END-TO-END, 2026-08-11) — the approved commit must
  # be an ANCESTOR of the graded head. THIS IS NOT AN ORDERING CLAIM AND MUST NEVER BE READ AS ONE
  # (see the withdrawal tombstone below): it says the approved commit is IN THIS HISTORY, not that it
  # came first — `git commit --amend` defeats ordering and this check is indifferent to that.
  #
  # WHY IT EXISTS. Retiring the re-record makes branch-scoped records PERMANENT, and branch NAMES are
  # author-REUSABLE: without this, a record left behind by a historic `feat/x` would be inherited by
  # any future branch named `feat/x`. Containment cures the CLASS — a historic record's approved-sha
  # is not in the new branch's history, so the record is inert. Applied to the PR key too, for
  # symmetry: a record's own approved commit not being in the graded head is anomalous on any key.
  # The existing commit-touches-basis leg above is unchanged; this ADDS containment, it replaces
  # nothing. Fail-shape is DEFECTIVE-with-a-named-reason, so the adjudicate-all rider renders it and
  # a valid sibling still carries the gate (B7 rider semantics preserved exactly).
  #
  # `set -eu` DISCIPLINE: `--is-ancestor` reports its VERDICT in the exit status (1 = not an
  # ancestor), so the rc is captured with `|| _mb_rc=$?` — a bare call would abort the whole run
  # under `set -e` and turn a legitimate refusal into a silent death mid-adjudication.
  _mb_rc=0
  _cbg merge-base --is-ancestor "$_asha" "$_graded_head" >/dev/null 2>&1 || _mb_rc=$?
  if [ "$_mb_rc" -ne 0 ]; then
    if [ "$_mb_rc" -eq 1 ]; then
      echo "FAIL: ceremony-binding — CONTAINMENT: the approved commit is NOT an ancestor of the graded head," >&2
      echo "      so this GO approves a commit that is not in the history being judged." >&2
      echo "      approved-sha: $_asha" >&2
      echo "      graded head:  $_graded_head" >&2
      echo "      A branch name can be REUSED, so a record from a historic branch of the same name must" >&2
      echo "      not vouch for this one. Record a GO for THIS change (the branch key needs no" >&2
      echo "      re-record), or rebase so the approved commit is genuinely contained." >&2
    else
      echo "FAIL: ceremony-binding — CONTAINMENT could not be evaluated (git merge-base --is-ancestor" >&2
      echo "      exited $_mb_rc for approved-sha $_asha against graded head $_graded_head). Fail closed:" >&2
      echo "      an unevaluable containment check is an anomaly, not a pass." >&2
    fi
    return 2
  fi

  # ---- Δ2 CONTAINMENT, LEG 2: NOT ALREADY INTEGRATED (fix round 1, security F1).
  # Leg 1 above proves the approved commit is IN this history. It does NOT prove the record is about
  # THIS work, and the difference is the whole reused-name class: once a historic same-named branch is
  # MERGED OR REBASED into the base, its approved-sha lives on the MAINLINE — so every later branch
  # inherits it reachably and its record satisfies unrelated work. MEASURED as rc 0 on exactly that
  # shape, which is the class `D-240811-3` was ratified believing closed. Leg 2 closes it: the approved
  # commit must NOT be an ancestor of merge-base(graded head, base) — i.e. it must be NEW relative to
  # the base, not already integrated into it.
  # $_mb_base is EMPTY when no base could be resolved (or the resolved base already contains the head);
  # the caller has already DISCLOSED that degradation and $_contain_state carries it into the verdict.
  # Skipping here is deliberate and fail-safe: a red for a clone SHAPE would break every shallow
  # checkout and every fresh local repo, which is the green-on-clone failure class in reverse.
  if [ -n "$_mb_base" ]; then
    _mb2_rc=0
    _cbg merge-base --is-ancestor "$_asha" "$_mb_base" >/dev/null 2>&1 || _mb2_rc=$?
    if [ "$_mb2_rc" -eq 0 ]; then
      echo "FAIL: ceremony-binding — CONTAINMENT: ALREADY-INTEGRATED: the approved commit is in the base" >&2
      echo "      history — a historic record cannot approve new work; record a fresh GO." >&2
      echo "      This also catches a GO recorded at the FORK POINT (approved-sha == the merge-base):" >&2
      echo "      that record approves a commit the base already has, so it says nothing about this" >&2
      echo "      branch's work — the remedy is the same, a fresh GO on a commit of this change." >&2
      echo "      approved-sha:     $_asha" >&2
      echo "      base merge-base:  $_mb_base" >&2
      echo "      graded head:      $_graded_head" >&2
      return 2
    fi
    if [ "$_mb2_rc" -ne 1 ]; then
      echo "FAIL: ceremony-binding — CONTAINMENT leg 2 could not be evaluated (git merge-base" >&2
      echo "      --is-ancestor exited $_mb2_rc for approved-sha $_asha against base merge-base" >&2
      echo "      $_mb_base). Fail closed: an unevaluable containment check is an anomaly, not a pass." >&2
      return 2
    fi
  fi

  # ---- C8 — DELTA (ii) OF TWO, and the arm's THESIS: the GOVERNANCE DIFF-SHAPE GUARD. Deliberately
  # LAST, after every shared hygiene leg: a governance record that is malformed in a way BOTH arms
  # care about should be told THAT, not handed a diff-shape lecture. Runs for the governance arm
  # ONLY — the design arm imposes no diff constraint and gains none here (byte-unchanged behaviour).
  if [ "$_rt" = "governance" ]; then
    _gov_diff_shape_guard || return 2
  fi

  CB_DESIGN_DOC="$_basis"
  # The arm that judged this record, for the caller's verdict line. Set only on SUCCESS, next to
  # CB_DESIGN_DOC and for its reason: a verdict must never name an arm for a record that did not pass.
  CB_RECORD_TYPE="$_rt"

  # ---- ORDERING IS WITHDRAWN (design §4.4, owner-ratified 2026-07-26 after round 3).
  # FIVE defeats across three adversarial rounds, every one of them in the ordering predicate and
  # every one costing an attacker nothing:
  #   1. `--is-ancestor` is reflexive           -> design + work in one commit   (`git commit --amend`)
  #   2. a SIXTH derivation site                -> rename collapses to ordinary  (`git mv`)
  #   3. the anchor was a TOUCH test            -> zero-byte create, one blank line, or a mode change
  #   4. the stale anchor was merely RELOCATED  -> path created+deleted pre-base, design re-authored
  #   5. abbreviated approved-sha               -> false RED on 27 of this repo's 61 real records
  # Each fix relocated the defect instead of closing the class. Every OTHER component held across all
  # three rounds and appears on both reviewers' "tried and could not break" lists.
  # §4.0 already said the control is the TOUCH POINT, not the check — ordering was the backstop's
  # backstop. Withdrawing it costs the claim "and the design preceded the work", which has been
  # demonstrably false five times and demonstrably true never, and costs nothing else.
  # REMOVED WITH IT, and none of it may return piecemeal: the merge-base resolution, the per-path
  # commit partition (with its two mktemp files), the strict-ancestor check, the graded-commit count
  # and its anti-vacuity backstop, and the in-branch-vs-predates disclosure.
  # Boarded as CEREMONY-ORDERING-PROOF — a sound ordering proof needs its own design pass with the
  # five-defeat catalogue above as required input, the way CHANGESET-DERIVATION-LOCK carries its own.
  return 0
}

# ---- selftest() marker: the non-vacuity sweep mutates ONLY lines ABOVE here ----
selftest() {
  _tmp="$(mktemp -d "${TMPDIR:-/tmp}/ceremony-st.XXXXXX")"
  trap 'rm -rf "$_tmp"' EXIT INT TERM
  _cb_scratch_root="$_tmp"   # S6: the contributor arm's scratch dirs nest here, so the trap above cleans them on a signal
  # (The `export KIT_CB_TEST=1` that lived here died with the `--changed` flag it enabled — fixtures
  # now arrive as run_ceremony_binding's first function parameter, which has no external surface.)
  # PIN THE NOTES REF. Every fixture helper writes `git notes --ref=promotions`, but NOTES_REF is
  # resolved from PROMOTION_NOTES_REF at file scope, so a developer or adopter with that variable
  # exported got 13 red legs — and since this selftest is registered in conformance/verify.sh, a red
  # PRIMARY AGGREGATE. Same shape as the ambient-tree defect (C2), through the environment instead.
  # Setting only the env var is insufficient: NOTES_REF is already resolved by now, so pin both.
  NOTES_REF=promotions; PROMOTION_NOTES_REF=promotions; export PROMOTION_NOTES_REF
  # PIN THE DESIGN GLOB TOO, same reason. Every fixture files its design at
  # docs/architecture/d-design.md, so an adopter who legitimately narrows CB_DESIGN_GLOB to their own
  # convention would get a RED selftest — and it is registered in conformance/verify.sh, so that is a
  # red PRIMARY AGGREGATE for doing something the check explicitly invites. Measured:
  # `CB_DESIGN_GLOB='design/*.md' … --selftest` -> rc 1 before this pin. Identical class to the
  # PROMOTION_NOTES_REF defect, found the same way.
  CB_DESIGN_GLOB='docs/architecture/*-design.md'
  # PIN THE GOVERNANCE GLOB TOO (C8), for the identical reason: every governance fixture files its
  # panel artifact at docs/architecture/<date>-meta-control-<n>.md, so an adopter who legitimately
  # narrows CB_GOV_GLOB to their own convention would get a RED selftest — and this selftest is
  # registered in conformance/verify.sh, so that is a red PRIMARY AGGREGATE for doing exactly what
  # the check invites. Note the glob is ALSO a member of the governance set, so an unpinned value
  # would move the diff-shape guard's set underneath the fixtures as well.
  CB_GOV_GLOB='docs/architecture/*-meta-control-*.md'
  _fails=0; _legs=0

  # LEG 1 (liveness) — an ORDINARY change-set requires nothing: N-A, rc 0.
  _legs=$((_legs+1))   # leg1
  printf 'docs/x.md\n' > "$_tmp/changed-ordinary"
  if run_ceremony_binding "$_tmp/changed-ordinary" --scope PR-1 >/dev/null 2>&1; then
    echo "PASS leg1: ordinary change-set -> N-A rc 0"
  else
    echo "FAIL leg1: ordinary change-set should be N-A rc 0"; _fails=$((_fails+1))
  fi

  # LEG 2 (LOAD-BEARING NEGATIVE for applicability) — a CONTROL-PLANE change-set with no recorded
  # `--gate design` GO must FAIL. Without this leg a check that N-A'd everything would pass leg 1 and
  # look healthy: leg 1 alone cannot distinguish "correctly exempts ordinary" from "exempts everything".
  # ⚠️ THIS LEG MUST RUN IN ITS OWN FIXTURE, NOT THE AMBIENT REPOSITORY.
  # It originally ran against whatever repo the selftest was invoked in, so "no GO record" held only
  # while that repo had never used the feature. Reviewer reproduced the consequence: record this slice's
  # own DESIGN GATE GO — the step the plan mandates before merge — and leg 2 FAILED. Because the selftest
  # is registered in conformance/verify.sh, that reddened the PRIMARY AGGREGATE for every developer and
  # every adopter while CI stayed green (only the PR-context job fetches refs/notes/*). A self-defeating
  # check: using the feature broke its own test. Now hermetic, and asserting verdict text like every
  # other negative leg — leg 2 was the last one checking rc alone, against this file's own stated rule.
  printf 'conformance/x.sh\n' > "$_tmp/changed-cp"
  _mkbare "$_tmp/f2"
  # rc 1 EXPLICITLY. There is ONE waiting STATE (no scoped GO recorded yet), reported with TWO
  # diagnoses (no record at all / a record scoped elsewhere) from ONE code path, and covered by THREE
  # legs. The header says "exactly one state" and means the state; this means the legs.
  # which is a normal stage of healthy work, not a broken build.
  _expect_fail leg2 "$_tmp/f2" "no '--gate design' record was found" "control-plane with no GO record" 1

  # LEG 2b (A4 LOAD-BEARING NEGATIVE #1, T0-03) — the PRODUCTION surface must REFUSE `--changed`.
  # The flag used to be parsed, validated, and silently DISCARDED unless env KIT_CB_TEST=1: an
  # identical command line derived its class from the AMBIENT tree and waved a disagreeing listing
  # through green (measured 2026-08-04). Now no code path reads the flag — argv `--changed` falls to
  # the unknown-arg refusal, rc 2. Asserts rc AND the named refusal AND that the message advertises
  # no bypass and no test switch: an error stream is an instruction stream.
  _legs=$((_legs+1))   # leg2b
  _out2b="$( sh "$0" --changed "$_tmp/changed-cp" --scope PR-1 2>&1 )" && _rc2b=0 || _rc2b=$?
  case "$_rc2b:$_out2b" in
    2:*"unknown arg '--changed'"*)
      case "$_out2b" in
        *KIT_CB_TEST*|*selftest*)
          echo "FAIL leg2b: the refusal must advertise no bypass or test switch, got: $_out2b"
          _fails=$((_fails+1)) ;;
        *) echo "PASS leg2b: production --changed -> rc 2 named refusal, advertising nothing" ;;
      esac ;;
    *) echo "FAIL leg2b: production --changed must be REFUSED rc 2 naming the arg, got rc=$_rc2b: $_out2b"
       _fails=$((_fails+1)) ;;
  esac

  # LEG 2c (A4 LOAD-BEARING NEGATIVE #2) — KIT_CB_TEST in the environment is DEAD, not dormant: the
  # SAME command line must produce the IDENTICAL verdict (rc and text) with and without it. Under
  # the removed machinery the env var alone flipped the verdict — fixture honored versus silently
  # discarded — which is the env-borne shape the kit has banked as the weaker one
  # (OBLIGATION-TESTMODE-ENV-FLAG). That row still owns the engine's KIT_OBL_TEST; this leg pins
  # ceremony-binding's own instance shut.
  _legs=$((_legs+1))   # leg2c
  _out2c_off="$( KIT_CB_TEST='' sh "$0" --changed "$_tmp/changed-cp" --scope PR-1 2>&1 )" \
    && _rc2c_off=0 || _rc2c_off=$?
  _out2c_on="$( KIT_CB_TEST=1 sh "$0" --changed "$_tmp/changed-cp" --scope PR-1 2>&1 )" \
    && _rc2c_on=0 || _rc2c_on=$?
  if [ "$_rc2c_off" = "$_rc2c_on" ] && [ "$_out2c_off" = "$_out2c_on" ]; then
    echo "PASS leg2c: KIT_CB_TEST=1 changes no verdict (env var dead: rc $_rc2c_on both ways)"
  else
    echo "FAIL leg2c: KIT_CB_TEST=1 CHANGED the verdict (rc $_rc2c_off -> $_rc2c_on) — the env var is alive"
    _fails=$((_fails+1))
  fi

  # LEG 3 (fail-closed) — an UNDERIVABLE change-class must FAIL, never fall through to `ordinary`.
  #
  # ⚠️ THIS LEG WAS MIS-SPECIFIED ON FIRST WRITE AND THE CORRECTION IS THE POINT. The obvious fixture —
  # a listing path that does not exist — does NOT produce an underivable class: promotion-readiness.sh
  # fail-safes an unreadable change-set to `control-plane` (measured: rc 0, output `control-plane`).
  # So that fixture would have FAILed for LEG 2's reason (no GO record) while claiming to prove
  # fail-closed derivation — a TAUTOLOGICAL DUPLICATE of leg 2 that leaves derive_class's `return 1`
  # branch dead and unproven. The real branch is only reachable when the AUTHORITY ITSELF is
  # unavailable, so that is what this leg builds, and it asserts the SPECIFIC verdict text rather than
  # a bare non-zero rc — going through the exit code alone is exactly what made it confusable.
  _legs=$((_legs+1))   # leg3
  _nodir="$_tmp/no-authority"
  mkdir -p "$_nodir/conformance"
  _leg3_out="$( DIR="$_nodir" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 || true )"
  # ★ rc ASSERTED TOO (WAITING-GATES-RENDER-AS-RED). This is the ONE negative leg that does not route
  # through _expect_fail, so it was the ONE defect path the partition's rc default did not cover —
  # review mutated this branch 2 -> 1 and the whole suite stayed GREEN, which would have rendered an
  # UNDERIVABLE change-class (a gate that evaluated NOTHING) as the friendly waiting yellow. §8.1's
  # table rules that state RED. Text alone could not see it; text AND rc can.
  ( DIR="$_nodir" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) >/dev/null 2>&1 \
    && _rc3=0 || _rc3=$?
  case "$_rc3:$_leg3_out" in
    2:*UNDERIVABLE*) echo "PASS leg3: authority unavailable -> rc 2 (anomaly), verdict names UNDERIVABLE" ;;
    1:*) echo "FAIL leg3: UNDERIVABLE returned rc 1 — a gate that evaluated NOTHING would render as the normal waiting yellow"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL leg3: expected rc 2 with an UNDERIVABLE verdict, got rc=$_rc3: $_leg3_out"; _fails=$((_fails+1)) ;;
  esac

  # LEG 3d (GUARD-PATH-ENUMERATION-INCOMPLETE S2) — THE ADAPTER-UNION INHERITANCE.
  # This gate derives its change-class through promotion-readiness.sh, and that classifier used to
  # see only the GUARD-CORE half of the merge-time control-plane set. So a change-set touching only
  # an adapter-declared path (`GEMINI.md`, `.gemini/*`, `.cursor/rules/*`) derived `ordinary`, this
  # gate's ordinary-class short-circuit let it through, and the required ratification gate — which
  # unions the SAME manifests — then blocked the merge. S2 made the classifier union-aware, so this
  # gate inherits the cure with no edit of its own.
  # ⚠️ ASSERTED, NOT INHERITED. "It flips by construction once the classifier does" is a derivation,
  # not a measurement, and the sibling row exists precisely because a pair that was supposed to agree
  # by construction diverged for ten days. Driven through derive_class — this file's own authority
  # seam — so a future re-fork of that function reds here.
  _legs=$((_legs+1))   # leg3d
  printf 'GEMINI.md\n' > "$_tmp/changed-union"
  _l3d="$( derive_class --changed "$_tmp/changed-union" )" || _l3d="<derive failure>"
  if [ "$_l3d" = control-plane ]; then
    echo "PASS leg3d: an adapter-declared-only change-set derives control-plane (adapter union inherited)"
  else
    echo "FAIL leg3d: an adapter-declared-only change-set derived '$_l3d', want control-plane — this gate and the required ratification gate classify the same diff differently again"
    _fails=$((_fails+1))
  fi

  # ---- SWAS-1258 legs E2 / E4 / env-scrub: THE TRUNK IS AN ARGUMENT, NEVER THE ENVIRONMENT.
  # A real git fixture whose trunk is `trunk` (no `main`, no `master`: the ladder without --trunk has
  # nothing to resolve) and a `feature` branch whose one change is README.md (ordinary, non-empty, and
  # OUTSIDE the governance set). The live derivations run with the fixture as cwd.
  # THE FIXTURE IS ITS OWN KIT ROOT: promotion-readiness.sh does `cd "$(dirname "$0")/.."` and so always
  # classifies the repo that CONTAINS it, never the caller's cwd. The fixture carries copies of the
  # producer and the guard core (committed in the base, so the change stays README.md) and the cells
  # point DIR at it.
  mkdir -p "$_tmp/ftrunk/conformance" "$_tmp/ftrunk/.claude/hooks"
  cp "$DIR/conformance/promotion-readiness.sh" "$_tmp/ftrunk/conformance/promotion-readiness.sh"
  cp "$DIR/.claude/hooks/guard-core.sh" "$_tmp/ftrunk/.claude/hooks/guard-core.sh"
  (
    cd "$_tmp/ftrunk" || exit 1
    git init -q
    git symbolic-ref HEAD refs/heads/trunk
    git config user.email fixture@example.invalid; git config user.name Fixture
    printf 'base\n' > README.md
    git add -A; git commit -q -m base
    git checkout -q -b feature
    printf 'change\n' > README.md
    git add -A; git commit -q -m change
  ) >/dev/null 2>&1

  # LEG E2 — END TO END through the CLASS path: `--trunk trunk` makes the live class `ordinary` (N-A, rc 0);
  # the same fixture without it has no base, so the class fails closed to control-plane and, with no GO
  # record, WAITS (rc 1). The second half is the non-vacuity anchor: a derive_class that forgets to pass
  # --trunk (M6) reads control-plane in the first half and fails it.
  _legs=$((_legs+1))   # legE2
  _outE2="$( DIR="$_tmp/ftrunk"; cd "$_tmp/ftrunk" && run_ceremony_binding "" --scope PR-1 --trunk trunk 2>&1 )" \
    && _rcE2=0 || _rcE2=$?
  # KIT_TRUNK is EXPORTED on the no-flag run: a parser that read the environment (`_cb_trunk="${KIT_TRUNK:-}"`)
  # would pass the trunk on and read ordinary here, so this leg also kills that mutant.
  _outE2n="$( DIR="$_tmp/ftrunk"; KIT_TRUNK=trunk; export KIT_TRUNK; cd "$_tmp/ftrunk" && run_ceremony_binding "" --scope PR-1 2>&1 )" \
    && _rcE2n=0 || _rcE2n=$?
  case "$_rcE2:$_outE2:$_rcE2n:$_outE2n" in
    0:*"change-class 'ordinary'"*:1:*"change-class 'control-plane' requires"*)
      echo "PASS legE2: --trunk reaches the live class derivation (ordinary with it, control-plane without)" ;;
    *) echo "FAIL legE2: want rc 0 ordinary with --trunk and rc 1 control-plane without, got rc=$_rcE2 <$_outE2> and rc=$_rcE2n <$_outE2n>"
       _fails=$((_fails+1)) ;;
  esac

  # LEG E4 — END TO END through the GOVERNANCE path (_gov_diff_shape_guard, `--changed-files`): with the
  # trunk the derived list IS the fixture's change-set, so the guard names README.md as outside the
  # governance set; without it no base resolves and the guard fails closed on the derivation. A guard
  # that forgets to pass --trunk (M8) reads "could not be DERIVED" in the first half.
  _legs=$((_legs+1))   # legE4
  _outE4="$( DIR="$_tmp/ftrunk"; cd "$_tmp/ftrunk" && CB_TRUNK=trunk && _gov_diff_shape_guard 2>&1 )" \
    && _rcE4=0 || _rcE4=$?
  _outE4n="$( DIR="$_tmp/ftrunk"; cd "$_tmp/ftrunk" && CB_TRUNK='' && _gov_diff_shape_guard 2>&1 )" \
    && _rcE4n=0 || _rcE4n=$?
  case "$_rcE4:$_outE4:$_rcE4n:$_outE4n" in
    2:*"1 path(s) in this change are OUTSIDE the"*"README.md"*:2:*"the change-set could not be DERIVED"*)
      echo "PASS legE4: --trunk reaches the governance --changed-files derivation (README.md named; without it, not derivable)" ;;
    *) echo "FAIL legE4: want the derived set naming README.md with --trunk and 'could not be DERIVED' without, got rc=$_rcE4 <$_outE4> and rc=$_rcE4n <$_outE4n>"
       _fails=$((_fails+1)) ;;
  esac

  # LEG E3c — THE SCRUB HOLDS ON BOTH CHILDREN: KIT_TRUNK in the environment and no --trunk must read as
  # no flag, through derive_class AND the governance guard. The stub stands in for promotion-readiness.sh
  # and answers as if a trunk were given (`ordinary`, a list outside the governance set) if it sees EITHER
  # a --trunk argument or KIT_TRUNK in its environment, so a dropped `-u KIT_TRUNK` (M7) or a read of the
  # variable by this script reads the leaked answer. The last two legs prove the stub is sensitive.
  _legs=$((_legs+1))   # legE3c
  mkdir -p "$_tmp/trunk-stub/conformance"
  cat > "$_tmp/trunk-stub/conformance/promotion-readiness.sh" <<'STUB'
#!/bin/sh
leak=0
case " $* " in *" --trunk "*) leak=1 ;; esac
if [ -n "${KIT_TRUNK:-}" ]; then leak=1; fi
case " $* " in
  *" --changed-files "*) if [ "$leak" = 1 ]; then echo leaked.md; else echo docs/governance/DECISIONS.md; fi ;;
  *) if [ "$leak" = 1 ]; then echo ordinary; else echo control-plane; fi ;;
esac
STUB
  _e3_dcl="$( DIR="$_tmp/trunk-stub"; KIT_TRUNK=trunk; export KIT_TRUNK; CB_TRUNK=''; derive_class )" || _e3_dcl="<derive failure>"
  _e3_gdl=0
  ( DIR="$_tmp/trunk-stub"; KIT_TRUNK=trunk; export KIT_TRUNK; CB_TRUNK=''; _gov_diff_shape_guard ) >/dev/null 2>&1 || _e3_gdl=$?
  _e3_dcp="$( DIR="$_tmp/trunk-stub"; CB_TRUNK=trunk; derive_class )" || _e3_dcp="<derive failure>"
  _e3_gdp=0
  ( DIR="$_tmp/trunk-stub"; CB_TRUNK=trunk; _gov_diff_shape_guard ) >/dev/null 2>&1 || _e3_gdp=$?
  if [ "$_e3_dcl" = control-plane ] && [ "$_e3_gdl" -eq 0 ] && [ "$_e3_dcp" = ordinary ] && [ "$_e3_gdp" -eq 2 ]; then
    echo "PASS legE3c: KIT_TRUNK in the environment decides nothing on either child (scrubbed, never read); the argument does"
  else
    echo "FAIL legE3c: env-only class '$_e3_dcl' (want control-plane), env-only guard rc $_e3_gdl (want 0), argument class '$_e3_dcp' (want ordinary), argument guard rc $_e3_gdp (want 2)"
    _fails=$((_fails+1))
  fi

  # LEG E2p — `--trunk` needs a value: a bare trailing flag is a usage anomaly, rc 2.
  _legs=$((_legs+1))   # legE2p
  _outE2p="$( run_ceremony_binding "" --scope PR-1 --trunk 2>&1 )" && _rcE2p=0 || _rcE2p=$?
  case "$_rcE2p:$_outE2p" in
    2:*"--trunk needs a branch name"*) echo "PASS legE2p: a valueless --trunk -> rc 2 naming the refusal" ;;
    *) echo "FAIL legE2p: want rc 2 naming '--trunk needs a branch name', got rc=$_rcE2p: $_outE2p"
       _fails=$((_fails+1)) ;;
  esac

  # ---- T2 legs: the GO record must NAME a real, tracked, non-placeholder artifact.
  # Fixture repos are real git repos with real notes — a mocked note would prove nothing about the
  # parsing this check actually does in production.

  # (The identification-only liveness leg that lived here was REMOVED when T3 landed, not repaired.
  # Once ordering was enforced it began failing correctly — a single-commit fixture has no merge base,
  # so the check fails closed — and propping it up with a synthetic base would have made it assert a
  # state production never reaches. LEG 9 is the liveness anchor: it passes through applicability,
  # identification AND ordering end to end, so identification's PASS path stays proven.)

  # LEGS 5-8 assert the SPECIFIC VERDICT TEXT, never a bare non-zero rc.
  # ⚠️ THE REASON IS MEASURED, NOT STYLISTIC. Two legs in this file were caught failing for a DIFFERENT
  # reason than the one they named (leg 3's fixture, and leg 5's `none` fixture which had no commit and
  # therefore no record at all). Both would have shipped GREEN and proven nothing. An rc-only assertion
  # cannot tell "refused because the basis is untracked" from "refused because there is no record" —
  # so every negative leg below names the verdict it expects.
  _mkfix "$_tmp/f5" design "docs/architecture/absent-design.md" none
  _expect_fail leg5 "$_tmp/f5" "not a tracked file" "basis names an untracked path"

  _mkfix "$_tmp/f6" design "docs/architecture/d-design.md" stub
  _expect_fail leg6 "$_tmp/f6" "PLACEHOLDER (template)" "basis names a template stub"

  # Distinct signal from leg 6: that one fires `template`, this one fires `floor`. Discovered during T2
  # when a 5-line fixture read PLACEHOLDER(floor) — without this leg the floor half of the detector
  # would be relied on in production and proven by nothing here.
  _mkfix "$_tmp/f6b" design "docs/architecture/d-design.md" thin
  _expect_fail leg6b "$_tmp/f6b" "PLACEHOLDER (floor)" "artifact below the substance floor"

  # The line-anchoring proof: `gate: plan` must not match `^gate: design$`.
  _mkfix "$_tmp/f7" plan "docs/architecture/d-design.md" real
  _expect_fail leg7 "$_tmp/f7" "no '--gate design' record was found" "wrong-gate record" 1

  # LEG 13 (HIGH-1, THE LOAD-BEARING NEGATIVE FOR RECORD BINDING) — a perfectly valid design record
  # scoped to a DIFFERENT change must NOT satisfy this one. Before the scope binding, the first
  # `gate: design` note in the ledger satisfied every future control-plane PR, so the gate went
  # permanently green after its own first use.
  _scope=PR-999 _mkfix "$_tmp/f13" design "docs/architecture/d-design.md" real
  _expect_fail leg13 "$_tmp/f13" "NONE is scoped to this change" "GO record scoped to a different change" 1

  # LEG 14 (HIGH-2) — a record with NO approved-by line must FAIL. A hand-written `git notes add` that
  # never went through promotion-verify.sh has no derived assurance label, and before this the check
  # read only gate: and basis:, so an approver-free note passed while three shipped claims said a named
  # human had approved.
  _label=NONE _mkfix "$_tmp/f14" design "docs/architecture/d-design.md" real
  _expect_fail leg14 "$_tmp/f14" "no valid 'approved-by:" "GO record with no approver line"

  # LEG 15 (HIGH-2, control-plane tier) — [self-asserted] is rejected at control-plane. Solo-compatible:
  # the owner IS the committer of the design commit, so [committer] is reached at no cost.
  _label="self-asserted" _mkfix "$_tmp/f15" design "docs/architecture/d-design.md" real
  _expect_fail leg15 "$_tmp/f15" "stronger than" "self-asserted assurance at control-plane"

  # LEG 15b (self-attack) — a DECOY second label must not override a weaker first one. `##*[` is greedy,
  # so `X [self-asserted] [committer]` extracted `committer` and passed the control-plane tier.
  _label="self-asserted] [committer" _mkfix "$_tmp/f15b" design "docs/architecture/d-design.md" real
  _expect_fail leg15b "$_tmp/f15b" "trailing decoy" "decoy second assurance label"

  # LEG 15c (self-attack) — `authenticated:` is not a wildcard; only `authenticated: <forge>-review` is
  # a label promotion-verify.sh can derive. `[authenticated: nonsense]` used to pass.
  _label="authenticated: nonsense" _mkfix "$_tmp/f15c" design "docs/architecture/d-design.md" real
  _expect_fail leg15c "$_tmp/f15c" "unrecognised assurance label" "fabricated authenticated label"

  # LEG 5c (IMP-6) — `(none recorded)` is promotion-verify.sh's DEFAULT basis when --basis is omitted,
  # which makes it the most reachable of the fail-closed branches: 46 of this repo's 61 real records
  # carry exactly that literal.
  _mkfix "$_tmp/f5c" design "(none recorded)" real
  _expect_fail leg5c "$_tmp/f5c" "names no artifact" "GO record with the default empty basis"

  # LEG 13b (security MED-2) — a multi-line --scope must be REFUSED at the boundary. `grep -F` treats a
  # newline as a pattern separator, so `PR-9\ngate: design` became an OR that every design record
  # satisfies by construction, bypassing the binding entirely.
  # ⚠️ THIS LEG WAS VACUOUS AND MUTATION IS THE ONLY REASON I KNOW. It asserted rc alone, and
  # MUTANT-H (neuter the --scope charset check) left it PASSING — a multi-line scope then matched
  # `gate: design` as an OR, proceeded, and died later on `basis:`, so rc was non-zero for a wholly
  # unrelated reason. It was also the ONLY negative leg checking rc alone, which made this file's own
  # rule at the top of this section false, and made the shipped claim "every negative asserts its
  # specific verdict text" false in CHANGELOG.md and conformance/README.md. Fifth vacuous leg in this
  # slice; the other four were caught the same way.
  _legs=$((_legs+1))   # leg13b
  _out13b="$( run_ceremony_binding "$_tmp/changed-cp" \
                --scope "$(printf 'PR-9\ngate: design')" 2>&1 || true )"
  case "$_out13b" in
    *"may contain only"*) echo "PASS leg13b: multi-line --scope -> refused at the boundary" ;;
    *) echo "FAIL leg13b: expected a boundary refusal naming the charset, got: $_out13b"
       _fails=$((_fails+1)) ;;
  esac

  # LEG 13c (WAITING-GATES-RENDER-AS-RED) — NO --scope at all must be rc 2, the ANOMALY code, never rc 1.
  # This path had ZERO legs before this slice: every other invocation in this selftest supplies --scope,
  # so the partition's "no other path returns 1" claim was unprovable exactly here. It matters because
  # the live route is not a hand-typed command — it is a broken CI wiring, or an empty PR number
  # yielding the charset-LEGAL scope `PR-`. Left at rc 1 that renders as the normal yellow "the owner
  # has not recorded the GO yet", so an operator waits patiently for a gate that evaluated nothing.
  # Asserts rc AND verdict text together: rc alone cannot tell this refusal from any other.
  _legs=$((_legs+1))   # leg13c
  _out13c="$( cd "$_tmp/f2" && run_ceremony_binding "$_tmp/changed-cp" 2>&1 || true )"
  ( cd "$_tmp/f2" && run_ceremony_binding "$_tmp/changed-cp" ) >/dev/null 2>&1 \
    && _rc13c=0 || _rc13c=$?
  case "$_rc13c:$_out13c" in
    2:*"no --scope supplied"*) echo "PASS leg13c: absent --scope -> rc 2 (anomaly), naming the refusal" ;;
    1:*) echo "FAIL leg13c: absent --scope returned rc 1 — a gate that evaluated NOTHING would render as the normal waiting yellow"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL leg13c: expected rc 2 naming 'no --scope supplied', got rc=$_rc13c: $_out13c"
       _fails=$((_fails+1)) ;;
  esac

  # LEG 18 (security HIGH-1 residual, round 3) — a GO whose approved-sha does NOT touch the artifact it
  # names must FAIL. This is the artifact binding: without it a scoped GO could name design doc A while
  # approving commit B, and security reproduced a brand-new branch with ZERO design authored passing on
  # the production path by pointing `basis:` at a pre-existing doc.
  _asha_override=BASE _mkfix "$_tmp/f18" design "docs/architecture/d-design.md" real
  _expect_fail leg18 "$_tmp/f18" "does not touch the artifact" "GO approving a commit that never touched the artifact"

  # LEG 19 — a GO with no approved-sha at all must FAIL (the field promotion-verify.sh already mandates).
  _asha_override=NONE _mkfix "$_tmp/f19" design "docs/architecture/d-design.md" real
  _expect_fail leg19 "$_tmp/f19" "no usable 'approved-sha:'" "GO record with no approved-sha"

  # LEG 19b (liveness, security HIGH-2) — an ABBREVIATED approved-sha must PASS. 27 of this repo's 61
  # real GO records carry one, so an un-normalised comparison merge-blocks a compliant branch. This is
  # a LIVENESS leg: the negative direction is already covered by leg18/leg19, and what needed proving
  # is that the normalisation does not merely widen the check into accepting anything.
  _legs=$((_legs+1))   # leg19b
  # LEG 19c (reviewer I-A) — a SYMBOLIC approved-sha must FAIL. The normalisation that fixed the
  # abbreviated-SHA false RED also let `HEAD` and branch names through, and those re-resolve on every
  # run, so the record would bind to whatever the tip happens to be. Regression from my own fix.
  _asha_override=SYMBOLIC _mkfix "$_tmp/f19c" design "docs/architecture/d-design.md" real
  _expect_fail leg19c "$_tmp/f19c" "must be a hex object name" "symbolic approved-sha (HEAD)"

  _asha_override=SHORT _mkfix "$_tmp/f19b" design "docs/architecture/d-design.md" real
  if ( cd "$_tmp/f19b" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) >/dev/null 2>&1; then
    echo "PASS leg19b: abbreviated approved-sha -> PASS (normalised before comparison)"
  else
    echo "FAIL leg19b: an abbreviated approved-sha must not false-RED a compliant record"
    _fails=$((_fails+1))
  fi

  # LEG 5d (reviewer C-A / security HIGH-2, THE LOAD-BEARING NEGATIVE FOR THE ARTIFACT) — a GO naming
  # an ordinary tracked file must FAIL. Both reviewers independently reproduced a repo with ZERO design
  # documents passing the DESIGN GATE by pointing `basis:` at README.md / CHANGELOG.md — substantive
  # markdown the payload commit already touched. Evade cost was ZERO, cheaper than all five defeats
  # that got the ordering predicate withdrawn, and it defeated the gate's entire remaining claim.
  _mkfix "$_tmp/f5d" design "README.md" real
  _expect_fail leg5d "$_tmp/f5d" "not a design artifact" "GO naming an ordinary file as the design"

  # LEG 5e (self-attack) — a UNIVERSAL CB_DESIGN_GLOB must be REFUSED, not honoured. Found by
  # self-attacking my own C-A fix: `CB_DESIGN_GLOB='*'` reopened the entire defect the constraint was
  # added to close. The value is environment-borne (the weaker shape the kit has already banked) AND
  # gate-defining, so the one value that silently disables the check must not be accepted. Same
  # precedent as obligation_gate refusing a glob that matches every path.
  _legs=$((_legs+1))   # leg5e
  if ( CB_DESIGN_GLOB='*' sh "$0" --selftest ) >/dev/null 2>&1; then
    echo "FAIL leg5e: a universal CB_DESIGN_GLOB must be refused"; _fails=$((_fails+1))
  else
    echo "PASS leg5e: universal CB_DESIGN_GLOB -> refused"
  fi

  _mkfix "$_tmp/f8" design "../../../etc/passwd" real
  _expect_fail leg8 "$_tmp/f8" "absolute or contains" "traversal basis path"

  # LEG 8b (MED-5) — a TRACKED SYMLINK whose target lies outside the tree must FAIL. `ls-files` proves
  # the link is tracked but does not confine the target; the header used to claim otherwise.
  _mklink "$_tmp/f8b"
  _expect_fail leg8b "$_tmp/f8b" "is a SYMLINK" "basis is a tracked symlink escaping the tree"

  # (The ordering legs that lived here — 9, 10, 10b, 11, 16, 17 — were REMOVED with the ordering
  # predicate itself, design §4.4. They tested strict ancestry, the commit partition, the
  # anti-vacuity commit count and the derivation hardening, none of which exist any more.
  # They are NOT commented out and must not be revived piecemeal: a leg for a predicate the
  # check no longer has is the vacuous-green class this file has already produced five times.
  # LEG 12 — proves the deadlock the plan worried about CANNOT occur, so no exemption is needed.
  # A change-set of ceremony + version-finishing paths only derives `ordinary` (measured: every one of
  # VERSION/CHANGELOG.md/README.md/BACKLOG.md/docs/architecture/*/docs/plans/* is ordinary), so it
  # returns N-A long before the anti-vacuity backstop can see it.
  _legs=$((_legs+1))   # leg12
  printf '%s\n' 'docs/architecture/x-design.md' 'docs/plans/x-plan.md' VERSION CHANGELOG.md README.md \
    BACKLOG.md > "$_tmp/changed-ceremony"
  if run_ceremony_binding "$_tmp/changed-ceremony" --scope PR-1 >/dev/null 2>&1; then
    echo "PASS leg12: ceremony + version-finishing only -> N-A (no deadlock, no exemption needed)"
  else
    echo "FAIL leg12: a ceremony-only change-set should be N-A"; _fails=$((_fails+1))
  fi

  # ---- B2 legs: the --pre-push mode (Δ1′ — owner ruling D11, 2026-07-28). SAME script, SAME record
  # search, SAME downstream legs. The ONE difference is WHICH SCOPE KEY binds the record to the
  # change: CI passes `--scope PR-<n>`; the hook mode derives `branch/<current-branch>` from
  # prepush_scope_key(). That makes it a predicate that CAN REFUSE (the 2026-08-02 owner ruling),
  # with no PR number and no heuristic.
  # ⚠️ TOMBSTONE — the WITHDRAWN wide leg. Δ1 as first built accepted ANY '^gate: design$' record.
  # On any ledger holding one surviving design record that leg is PERMANENTLY GREEN (measured on
  # this repo's real 107-record ledger: B3's record satisfied a B2 push). legP1b is that defect's
  # standing regression case; do not re-widen the scope leg under any spelling.

  # LEG P1 (liveness) — a GO scoped to THIS branch PASSES, and the verdict names the key it matched.
  _legs=$((_legs+1))   # legP1
  _scope=branch/b2-pp _mkfix "$_tmp/fpp1" design "docs/architecture/d-design.md" real
  ( cd "$_tmp/fpp1" && git checkout -q -b b2-pp )
  _outP1="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP1=0 || _rcP1=$?
  case "$_rcP1:$_outP1" in
    0:*"scope branch/b2-pp"*)
      echo "PASS legP1: --pre-push passes on a GO scoped to THIS branch, naming the key" ;;
    *) echo "FAIL legP1: expected rc 0 naming 'scope branch/b2-pp', got rc=$_rcP1: $_outP1"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P1b (THE REGRESSION CASE for the withdrawn wide leg) — a FULLY VALID design GO scoped to
  # ANOTHER BRANCH must NOT satisfy this push. This exact fixture PASSED under Δ1 as first built.
  # rc 1 (a wait: the operator must record their own GO), and the near-miss is DIAGNOSED rather
  # than reported as "no record" — an operator who recorded a GO on the wrong branch needs to be
  # told that. Mirrors leg13, which pins the same property on the CI key.
  _legs=$((_legs+1))   # legP1b
  _scope=branch/some-other-branch _mkfix "$_tmp/fpp1b" design "docs/architecture/d-design.md" real
  ( cd "$_tmp/fpp1b" && git checkout -q -b b2-pp )
  _outP1b="$( cd "$_tmp/fpp1b" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP1b=0 || _rcP1b=$?
  case "$_rcP1b:$_outP1b" in
    1:*"NONE is scoped to this branch"*)
      echo "PASS legP1b: --pre-push REFUSES a GO scoped to another branch (the wide-leg defect dies)" ;;
    0:*) echo "FAIL legP1b: another branch's GO SATISFIED this push — the withdrawn wide leg is back"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legP1b: expected rc 1 naming the branch near-miss, got rc=$_rcP1b: $_outP1b"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P1c — a PR-SCOPED record alone does not satisfy pre-push. `scope: PR-<n>` is CI's key, not
  # this one; a record back-filled at PR creation cannot retroactively vouch for a local push.
  _legs=$((_legs+1))   # legP1c
  _scope=PR-777 _mkfix "$_tmp/fpp1c" design "docs/architecture/d-design.md" real
  ( cd "$_tmp/fpp1c" && git checkout -q -b b2-pp )
  _outP1c="$( cd "$_tmp/fpp1c" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP1c=0 || _rcP1c=$?
  case "$_rcP1c:$_outP1c" in
    1:*"NONE is scoped to this branch"*)
      echo "PASS legP1c: --pre-push is not satisfied by a PR-scoped record (CI's key, not ours)" ;;
    *) echo "FAIL legP1c: expected rc 1 naming the branch near-miss, got rc=$_rcP1c: $_outP1c"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P2 (LOAD-BEARING NEGATIVE) — NO design record at all: the WAITING verdict, rc 1, naming the
  # record command WITH the branch scope the operator must use. This is the [S4]-family failure
  # class the pre-push leg exists to catch.
  _legs=$((_legs+1))   # legP2
  _mkbare "$_tmp/fpp2"
  ( cd "$_tmp/fpp2" && git checkout -q -b b2-pp )
  _outP2="$( cd "$_tmp/fpp2" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP2=0 || _rcP2=$?
  case "$_rcP2:$_outP2" in
    1:*"--scope branch/b2-pp"*)
      echo "PASS legP2: --pre-push with no design record -> rc 1 WAITING, naming the branch-scoped record command" ;;
    *) echo "FAIL legP2: expected rc 1 naming '--scope branch/b2-pp', got rc=$_rcP2: $_outP2"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P2r (SWAS-1026) — the WAITING text names the single-ref fetch (no '+', no glob), its ls-remote
  # pre-check, and `git -C <top>` where <top> is the symlink-RESOLVED toplevel (macOS resolves a temp dir
  # through a symlink, so the raw $_tmp path is not what the gate prints). If that resolved path holds a
  # byte outside the plain set the gate prints '<repo>', and this cell expects that instead.
  _legs=$((_legs+1))   # legP2r
  _topP2r="$( cd "$_tmp/fpp2" && git rev-parse --show-toplevel )"
  _topP2rN="$_topP2r"; _topP2rM="the resolved path"
  case "$_topP2r" in ''|*[!A-Za-z0-9._/@:+=,-]*) _topP2rN="'<repo>'"; _topP2rM="'<repo>' (the resolved path holds an unsafe byte)" ;; esac
  # The two pre-check lines wrap their commands in double quotes (E1(a)), safe path or not.
  _wrapP2r=0
  case "$_outP2" in
    *'compare "git -C '*'with "git -C '*) _wrapP2r=1 ;;
  esac
  case "$_rcP2:$_outP2" in
    1:*"+refs/notes/*"*)
      echo "FAIL legP2r: the WAITING text still carries the forced '+refs/notes/*' glob remedy"
      _fails=$((_fails+1)) ;;
    1:*"fetch origin refs/notes/promotions:refs/notes/promotions"*"ls-remote origin refs/notes/promotions"* | \
    1:*"ls-remote origin refs/notes/promotions"*"fetch origin refs/notes/promotions:refs/notes/promotions"*)
      case "$_outP2" in
        *"git -C $_topP2rN fetch origin refs/notes/promotions:refs/notes/promotions"*)
          if [ "$_wrapP2r" = 1 ]; then
            echo "PASS legP2r: the WAITING text names the single-ref fetch and its double-quoted ls-remote pre-check under git -C $_topP2rM, no '+' glob"
          else
            echo "FAIL legP2r: the pre-check lines lack the double-quote wrapper 'compare \"git -C ' / 'with \"git -C ': $_outP2"
            _fails=$((_fails+1))
          fi ;;
        *) echo "FAIL legP2r: the WAITING text does not carry 'git -C $_topP2rN fetch origin refs/notes/promotions:refs/notes/promotions': $_outP2"
           _fails=$((_fails+1)) ;;
      esac ;;
    *) echo "FAIL legP2r: expected rc 1 holding the single-ref fetch and the ls-remote pre-check, got rc=$_rcP2: $_outP2"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P2p (SWAS-1026) — the path rule: a repository whose path holds a space prints '<repo>', never the path.
  _legs=$((_legs+1))   # legP2p
  _mkbare "$_tmp/fp p2"
  ( cd "$_tmp/fp p2" && git checkout -q -b b2-pp )
  _outP2p="$( cd "$_tmp/fp p2" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP2p=0 || _rcP2p=$?
  case "$_rcP2p:$_outP2p" in
    1:*"$_tmp/fp p2"*)
      echo "FAIL legP2p: the WAITING text printed the unsafe path: $_outP2p"
      _fails=$((_fails+1)) ;;
    1:*"git -C '<repo>' fetch origin refs/notes/promotions:refs/notes/promotions"*)
      echo "PASS legP2p: a path with a space prints '<repo>', never the path" ;;
    *) echo "FAIL legP2p: expected rc 1 holding \"git -C '<repo>' fetch origin refs/notes/promotions:refs/notes/promotions\", got rc=$_rcP2p: $_outP2p"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P2n (SWAS-1026) — the ref rule: a notes ref name holding a byte outside [A-Za-z0-9._/-] prints '<ref>',
  # never the name. The ref is set inside the subshell only, so nothing outside this cell sees it.
  _legs=$((_legs+1))   # legP2n
  _outP2n="$( cd "$_tmp/fpp2" && NOTES_REF='pro+motions' && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP2n=0 || _rcP2n=$?
  case "$_rcP2n:$_outP2n" in
    1:*"pro+motions"*)
      echo "FAIL legP2n: the WAITING text printed the unsafe notes ref name: $_outP2n"
      _fails=$((_fails+1)) ;;
    1:*"fetch origin refs/notes/'<ref>':refs/notes/'<ref>'"*)
      echo "PASS legP2n: an unsafe notes ref name prints '<ref>', never the name" ;;
    *) echo "FAIL legP2n: expected rc 1 holding \"fetch origin refs/notes/'<ref>':refs/notes/'<ref>'\", got rc=$_rcP2n: $_outP2n"
       _fails=$((_fails+1)) ;;
  esac
  # legP2n, case 2 — an EMPTY ref also prints '<ref>' (the empty value must still reach the WAITING text).
  _legs=$((_legs+1))   # legP2n-empty
  _outP2e="$( cd "$_tmp/fpp2" && NOTES_REF='' && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP2e=0 || _rcP2e=$?
  case "$_rcP2e:$_outP2e" in
    1:*"fetch origin refs/notes/'<ref>':refs/notes/'<ref>'"*)
      echo "PASS legP2n: an empty notes ref name prints '<ref>'" ;;
    *) echo "FAIL legP2n: empty ref: expected rc 1 holding \"fetch origin refs/notes/'<ref>':refs/notes/'<ref>'\", got rc=$_rcP2e: $_outP2e"
       _fails=$((_fails+1)) ;;
  esac
  # legP2n, case 3 — a valid non-default ref prints bare, never '<ref>'.
  _legs=$((_legs+1))   # legP2n-valid
  _outP2a="$( cd "$_tmp/fpp2" && NOTES_REF='promotions-alt' && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP2a=0 || _rcP2a=$?
  case "$_rcP2a:$_outP2a" in
    1:*"'<ref>'"*)
      echo "FAIL legP2n: a valid notes ref name printed '<ref>': $_outP2a"
      _fails=$((_fails+1)) ;;
    1:*"fetch origin refs/notes/promotions-alt:refs/notes/promotions-alt"*)
      echo "PASS legP2n: a valid non-default notes ref name prints bare" ;;
    *) echo "FAIL legP2n: valid ref: expected rc 1 holding 'fetch origin refs/notes/promotions-alt:refs/notes/promotions-alt', got rc=$_rcP2a: $_outP2a"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P3 (the downstream legs still bite, and the verdict PARTITION holds) — a record scoped to
  # THIS branch that is DEFECTIVE (no approver line) is the rc-2 ANOMALY, exactly as in CI mode
  # (leg14 pins the CI half of the same property).
  # ⚠️ THIS LEG CHANGED WITH Δ1′, deliberately. Under the withdrawn wide leg it was rc 1, on the
  # reasoning that "an old defective record elsewhere in the ledger is not an anomaly OF THIS PUSH".
  # With branch scoping the matched record IS bound to this change, so that reasoning is gone: a
  # defective record for THIS branch is broken, and broken renders red (WAITING-GATES-RENDER-AS-RED).
  _legs=$((_legs+1))   # legP3
  _label=NONE _scope=branch/b2-pp _mkfix "$_tmp/fpp3" design "docs/architecture/d-design.md" real
  ( cd "$_tmp/fpp3" && git checkout -q -b b2-pp )
  _outP3="$( cd "$_tmp/fpp3" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP3=0 || _rcP3=$?
  case "$_rcP3:$_outP3" in
    2:*"no valid 'approved-by:"*)
      echo "PASS legP3: --pre-push with a DEFECTIVE branch-scoped record -> rc 2 anomaly, named" ;;
    1:*) echo "FAIL legP3: a defective record bound to THIS branch must be the anomaly (rc 2), got rc 1: $_outP3"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legP3: expected rc 2 naming the approver defect, got rc=$_rcP3: $_outP3"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P4 — an ORDINARY change-set is N-A rc 0 in --pre-push mode too (applicability unchanged).
  _legs=$((_legs+1))   # legP4
  if run_ceremony_binding "$_tmp/changed-ordinary" --pre-push >/dev/null 2>&1; then
    echo "PASS legP4: --pre-push + ordinary change-set -> N-A rc 0"
  else
    echo "FAIL legP4: --pre-push + ordinary change-set should be N-A rc 0"; _fails=$((_fails+1))
  fi

  # LEG P5 — --pre-push and --scope together are REFUSED (rc 2, anomaly): the pre-push key is
  # DERIVED (D11's single-derivation rule), so honouring a supplied scope would run a different
  # predicate than the caller asked for, and ignoring it would misrepresent what was checked.
  _legs=$((_legs+1))   # legP5
  _outP5="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push --scope PR-1 2>&1 )" \
    && _rcP5=0 || _rcP5=$?
  case "$_rcP5:$_outP5" in
    2:*"--scope"*) echo "PASS legP5: --pre-push with --scope -> rc 2 refusal naming the conflict" ;;
    *) echo "FAIL legP5: expected rc 2 naming --scope, got rc=$_rcP5: $_outP5"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P5b / P5c — THE OTHER TWO MODE CONFLICTS, pinned by legP5's shape (reviewer LOW-2: both
  # refusals shipped with NO leg, so deleting either left the whole suite green while the run either
  # misrepresented what it checked or made no verdict at all).
  #   --head-branch: the pre-push key is DERIVED (D11's single-derivation rule), so honouring a
  #     supplied one runs a DIFFERENT predicate than --pre-push names, and ignoring it misrepresents
  #     what was checked. Deleting the refusal REDs this leg at rc 0/1, not rc 2 (demonstrated).
  #   --render: the render makes NO verdict, so pairing it with the hook mode yields a run that
  #     neither renders a CI key nor gates. Deleting the refusal REDs this leg at rc 0.
  # (--base-ref is deliberately NOT in this family — it selects no records, only the containment
  # basis, and --pre-push has a derived default for it. See its arg-parse comment.)
  _legs=$((_legs+1))   # legP5b
  _outP5b="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push --head-branch b2-pp 2>&1 )" \
    && _rcP5b=0 || _rcP5b=$?
  case "$_rcP5b:$_outP5b" in
    2:*"--head-branch cannot be combined with --pre-push"*)
      echo "PASS legP5b: --pre-push with --head-branch -> rc 2 refusal naming the conflict" ;;
    *) echo "FAIL legP5b: expected rc 2 naming the --head-branch conflict, got rc=$_rcP5b: $_outP5b"
       _fails=$((_fails+1)) ;;
  esac

  _legs=$((_legs+1))   # legP5c
  _outP5c="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push --render 2>&1 )" \
    && _rcP5c=0 || _rcP5c=$?
  case "$_rcP5c:$_outP5c" in
    2:*"--render cannot be combined with --pre-push"*)
      echo "PASS legP5c: --pre-push with --render -> rc 2 refusal naming the conflict" ;;
    *) echo "FAIL legP5c: expected rc 2 naming the --render conflict, got rc=$_rcP5c: $_outP5c"
       _fails=$((_fails+1)) ;;
  esac

  # LEG P6 — a DETACHED HEAD has no branch key to derive. FAIL CLOSED, rc 2 (the gate evaluated
  # nothing — that is an anomaly, never the waiting yellow), naming the state.
  _legs=$((_legs+1))   # legP6
  ( cd "$_tmp/fpp1" && git checkout -q --detach HEAD )
  _outP6="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP6=0 || _rcP6=$?
  case "$_rcP6:$_outP6" in
    2:*"detached HEAD"*) echo "PASS legP6: --pre-push on a detached HEAD -> rc 2, naming the state" ;;
    *) echo "FAIL legP6: expected rc 2 naming 'detached HEAD', got rc=$_rcP6: $_outP6"
       _fails=$((_fails+1)) ;;
  esac
  ( cd "$_tmp/fpp1" && git checkout -q b2-pp )

  # LEG P7 — a branch name the RECORD FORMAT CANNOT EXPRESS is rc 2, not a silent non-match. The
  # scope charset is promotion-verify.sh's (and CI's) — reused here rather than widened, so no new
  # charset hole is opened by the derived key. A '+' is legal in a git refname and illegal in a
  # scope; without this the key would simply never match and the operator would be told to record
  # a GO they cannot record.
  _legs=$((_legs+1))   # legP7
  ( cd "$_tmp/fpp1" && git checkout -q -b 'feat+plus' )
  _outP7="$( cd "$_tmp/fpp1" && run_ceremony_binding "$_tmp/changed-cp" --pre-push 2>&1 )" \
    && _rcP7=0 || _rcP7=$?
  case "$_rcP7:$_outP7" in
    2:*"may contain only"*) echo "PASS legP7: an unrepresentable branch name -> rc 2 naming the charset" ;;
    *) echo "FAIL legP7: expected rc 2 naming the charset, got rc=$_rcP7: $_outP7"
       _fails=$((_fails+1)) ;;
  esac
  ( cd "$_tmp/fpp1" && git checkout -q b2-pp )

  # ── LEGS P8a-d: `--print-scope-key`, the ONE sanctioned exit of prepush_scope_key to another
  # process (PRE-PUSH-RUNS-BACKLOG-PRESENCE design §3.1). hooks/pre-push's presence leg needs the
  # branch key and D11 forbids it deriving one, so this mode relays THIS function's answer and
  # nothing else. The rc partition is the contract the hook reads, and it must be UNAMBIGUOUS:
  # rc 0 + `branch/<name>` on stdout · rc 1 detached (the hook's ONLY N/A) · rc 2 charset · rc 3
  # BAD USAGE. Sharing rc 2 between "evaluated: unrepresentable" and "could not evaluate: bad
  # usage" is the A1-1 HIGH — the hook would N/A a broken invocation and the leg would silently
  # stop grading. Each leg re-invokes the script as a CHILD PROCESS (not the in-process function),
  # because the process boundary IS the thing under test.
  case "$0" in /*) _psk_self="$0" ;; *) _psk_self="$PWD/$0" ;; esac
  _legs=$((_legs+1))   # legP8a
  _outP8a="$( cd "$_tmp/fpp1" && sh "$_psk_self" --print-scope-key 2>/dev/null )" \
    && _rcP8a=0 || _rcP8a=$?
  if [ "$_rcP8a" = 0 ] && [ "$_outP8a" = "branch/b2-pp" ]; then
    echo "PASS legP8a: --print-scope-key prints 'branch/b2-pp' rc 0"
  else
    echo "FAIL legP8a: expected rc 0 + 'branch/b2-pp', got rc=$_rcP8a: '$_outP8a'"; _fails=$((_fails+1))
  fi

  # legP8b — detached HEAD: rc 1 with NOTHING on EITHER stream. The empty STDERR is as load-bearing
  # as the rc (security S1): hooks/pre-push treats "rc 1 and silent" as its only N/A, because this
  # file is `set -eu` and a preamble or source failure ALSO exits non-zero — with a reason. If this
  # path ever gained a diagnostic, the hook would start refusing legitimate detached pushes; if the
  # hook keyed on the rc alone, a broken predicate would be waved through as "detached". One of the
  # two must pin the stderr, and this is the cheaper side.
  _legs=$((_legs+1))   # legP8b
  ( cd "$_tmp/fpp1" && git checkout -q --detach HEAD )
  _errP8b="$_tmp/p8b.err"
  _outP8b="$( cd "$_tmp/fpp1" && sh "$_psk_self" --print-scope-key 2>"$_errP8b" )" \
    && _rcP8b=0 || _rcP8b=$?
  if [ "$_rcP8b" = 1 ] && [ -z "$_outP8b" ] && [ ! -s "$_errP8b" ]; then
    echo "PASS legP8b: --print-scope-key on a detached HEAD -> rc 1, silent on BOTH streams"
  else
    echo "FAIL legP8b: expected rc 1 + empty stdout + EMPTY stderr, got rc=$_rcP8b: '$_outP8b' err='$(cat "$_errP8b" 2>/dev/null)'"
    _fails=$((_fails+1))
  fi
  ( cd "$_tmp/fpp1" && git checkout -q b2-pp )

  _legs=$((_legs+1))   # legP8c
  # -B, not -b: legP7 above already created this branch in the same fixture, and under `set -e` a
  # second `-b` would abort the whole selftest rather than fail a leg (measured on first write).
  ( cd "$_tmp/fpp1" && git checkout -q -B 'feat+plus' )
  _errP8c="$_tmp/p8c.err"
  _outP8c="$( cd "$_tmp/fpp1" && sh "$_psk_self" --print-scope-key 2>"$_errP8c" )" \
    && _rcP8c=0 || _rcP8c=$?
  if [ "$_rcP8c" = 2 ] && [ -z "$_outP8c" ] && [ -s "$_errP8c" ]; then
    echo "PASS legP8c: a charset-out branch -> rc 2, empty stdout, one stderr reason"
  else
    echo "FAIL legP8c: expected rc 2 + empty stdout + a stderr reason, got rc=$_rcP8c: '$_outP8c' err='$(cat "$_errP8c" 2>/dev/null)'"
    _fails=$((_fails+1))
  fi
  ( cd "$_tmp/fpp1" && git checkout -q b2-pp )

  # legP8d — BAD USAGE IS ITS OWN RC (A1-1). Folding it into rc 2 would make the hook read a
  # broken invocation as an evaluated charset answer; folding it into rc 1 would make the hook
  # N/A the leg entirely. Deleting the `[ $# -ne 1 ]` refusal reds this leg at rc 0.
  _legs=$((_legs+1))   # legP8d
  _errP8d="$_tmp/p8d.err"
  _outP8d="$( cd "$_tmp/fpp1" && sh "$_psk_self" --print-scope-key --scope PR-1 2>"$_errP8d" )" \
    && _rcP8d=0 || _rcP8d=$?
  if [ "$_rcP8d" = 3 ] && [ -z "$_outP8d" ] && grep -q 'usage' "$_errP8d" 2>/dev/null; then
    echo "PASS legP8d: --print-scope-key with an extra argument -> rc 3 + usage on stderr"
  else
    echo "FAIL legP8d: expected rc 3 + usage on stderr, got rc=$_rcP8d: '$_outP8d' err='$(cat "$_errP8d" 2>/dev/null)'"
    _fails=$((_fails+1))
  fi

  # ── B7 RIDER legs: NO-SHADOWING (the #509 wedge, measured). The ledger iterates in
  # annotated-SHA order and the old match loop broke on FIRST scope-match, so a DEFECTIVE record
  # shadowed a VALID same-key record by sort-order lottery. The rider collects and adjudicates
  # ALL matching records: rc 0 if ANY survives, rc 2 only when EVERY one is defective.
  # BOTH sort orders are built (defective-on-lower = the measured #509 shape, iterated FIRST; and
  # the reverse), so a re-introduced `break` cannot hide behind a lucky ordering.

  # LEG R1 — defective on the LOWER sha + valid on the higher, same scope key: rc 0, the verdict
  # names the SURVIVOR's sha and the examined count. Under first-match-break this exact fixture
  # was the rc-2 wedge.
  _legs=$((_legs+1))   # legR1
  _mkfix2 "$_tmp/fR1" lower
  _outR1="$( cd "$_tmp/fR1" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 )" \
    && _rcR1=0 || _rcR1=$?
  _valR1=$(cat "$_tmp/fR1/.valid-sha" 2>/dev/null || echo MISSING)
  case "$_rcR1:$_outR1" in
    0:*"Survivor: record $_valR1"*)
      case "$_outR1" in
        (*"examined 2"*) echo "PASS legR1: defective(lower)+valid same key -> rc 0 naming survivor + examined count" ;;
        (*) echo "FAIL legR1: survivor named but the examined count is missing: $_outR1"; _fails=$((_fails+1)) ;;
      esac ;;
    *) echo "FAIL legR1: expected rc 0 naming 'Survivor: record $_valR1', got rc=$_rcR1: $_outR1"
       _fails=$((_fails+1)) ;;
  esac

  # LEG R2 — the REVERSE sort order (defective on the HIGHER sha): same verdict. A fix that only
  # works when the valid record happens to iterate first is the same lottery with a new winner.
  _legs=$((_legs+1))   # legR2
  _mkfix2 "$_tmp/fR2" higher
  _outR2="$( cd "$_tmp/fR2" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 )" \
    && _rcR2=0 || _rcR2=$?
  _valR2=$(cat "$_tmp/fR2/.valid-sha" 2>/dev/null || echo MISSING)
  case "$_rcR2:$_outR2" in
    0:*"Survivor: record $_valR2"*)
      echo "PASS legR2: defective(higher)+valid same key -> rc 0 naming the survivor (reverse order)" ;;
    *) echo "FAIL legR2: expected rc 0 naming 'Survivor: record $_valR2', got rc=$_rcR2: $_outR2"
       _fails=$((_fails+1)) ;;
  esac

  # LEG R3 — ALL matching records defective -> rc 2, EACH named with its defect (a single
  # anonymous FAIL would hide how many broken records carry this key).
  _legs=$((_legs+1))   # legR3
  _mkfix2 "$_tmp/fR3" both
  _outR3="$( cd "$_tmp/fR3" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fR3" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) >/dev/null 2>&1 \
    && _rcR3=0 || _rcR3=$?
  _d3a=$(sed -n 1p "$_tmp/fR3/.defective-shas" 2>/dev/null || echo MISSING)
  _d3b=$(sed -n 2p "$_tmp/fR3/.defective-shas" 2>/dev/null || echo MISSING)
  if [ "$_rcR3" = 2 ] && printf '%s' "$_outR3" | grep -qF "record $_d3a is DEFECTIVE" \
     && printf '%s' "$_outR3" | grep -qF "record $_d3b is DEFECTIVE" \
     && printf '%s' "$_outR3" | grep -qF "ALL 2 matching"; then
    echo "PASS legR3: two defective same-key records -> rc 2 naming EACH"
  else
    echo "FAIL legR3: expected rc 2 naming both defective records + 'ALL 2 matching', got rc=$_rcR3: $_outR3"
    _fails=$((_fails+1))
  fi

  # ── BRANCH-SCOPE-END-TO-END legs (Δ1 two-key match · Δ2 containment · Δ3 the render single-source).
  # The design's §7 list, in order. Every negative below was demonstrated RED FIRST against a
  # hand-built mutant of the production code (the standing discipline), never written green-first.

  # LEG B1 (Δ1 LIVENESS, and the whole point of the slice) — a record carrying ONLY the branch key
  # PASSES its PR. Before Δ1 this exact fixture was the rc-1 WAITING that forced the [S4]#7
  # re-record; the verdict must NAME the key it matched, or "it passed" and "it passed for the
  # reason we think" are indistinguishable.
  _legs=$((_legs+1))   # legB1
  _scope=branch/b2-pp _mkfix "$_tmp/fB1" design "docs/architecture/d-design.md" real
  _outB1="$( cd "$_tmp/fB1" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch b2-pp 2>&1 )" && _rcB1=0 || _rcB1=$?
  case "$_rcB1:$_outB1" in
    0:*"Matched on key: branch/b2-pp"*)
      echo "PASS legB1: a branch-key-only record PASSES its PR, and the verdict names the key" ;;
    1:*) echo "FAIL legB1: a branch-key-only record still WAITS — the two-key match is not live: $_outB1"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB1: expected rc 0 naming 'Matched on key: branch/b2-pp', got rc=$_rcB1: $_outB1"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B2 (THE LOAD-BEARING NEGATIVE for Δ1) — the SAME record must REFUSE a DIFFERENT branch's PR.
  # A second key that matched any branch would be the withdrawn wide leg with a new spelling: on a
  # ledger holding one surviving design record it goes permanently green (measured, legP1b's
  # tombstone). rc 1 (a genuine wait — the operator has not recorded a GO for THIS change).
  _legs=$((_legs+1))   # legB2
  _outB2="$( cd "$_tmp/fB1" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch some-other-branch 2>&1 )" && _rcB2=0 || _rcB2=$?
  case "$_rcB2:$_outB2" in
    1:*"NONE is scoped to this change"*)
      echo "PASS legB2: the same record REFUSES a different branch's PR (the second key is not wide)" ;;
    0:*) echo "FAIL legB2: another branch's GO SATISFIED this PR — the branch key matches anything"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB2: expected rc 1 naming the scope near-miss, got rc=$_rcB2: $_outB2"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B3 (THE LOAD-BEARING NEGATIVE for Δ2, the ratified ceiling's narrowing) — a record whose
  # NAME key matches but whose approved-sha is NOT an ancestor of the graded head is DEFECTIVE with
  # a NAMED containment reason. This is the permanence hazard made inert: branch names are
  # author-reusable and branch records no longer get reaped, so without this leg a historic
  # `feat/x` record would vouch for every future `feat/x`. rc 2 (a defect, not a wait).
  _legs=$((_legs+1))   # legB3
  _mkcontain "$_tmp/fB3" branch/b2-pp
  _outB3="$( cd "$_tmp/fB3" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch b2-pp 2>&1 || true )"
  ( cd "$_tmp/fB3" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 --head-branch b2-pp ) \
    >/dev/null 2>&1 && _rcB3=0 || _rcB3=$?
  case "$_rcB3:$_outB3" in
    2:*CONTAINMENT*"NOT an ancestor"*)
      echo "PASS legB3: a name-matching record outside the graded head's history -> rc 2, CONTAINMENT named" ;;
    0:*) echo "FAIL legB3: a record whose approved commit is NOT in this history SATISFIED the gate — a reused branch name inherits its predecessor's GO"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB3: expected rc 2 naming CONTAINMENT, got rc=$_rcB3: $_outB3"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B4 (Δ1 REGRESSION) — an existing PR-scoped record still passes, WITH a head branch supplied
  # that no record carries. Nothing is migrated and no adopter's ledger is invalidated: the PR key
  # is not deprecated, it is joined. Without this leg the second key could have REPLACED the first.
  _legs=$((_legs+1))   # legB4
  _scope=PR-1 _mkfix "$_tmp/fB4" design "docs/architecture/d-design.md" real
  _outB4="$( cd "$_tmp/fB4" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch a-branch-with-no-record 2>&1 )" && _rcB4=0 || _rcB4=$?
  case "$_rcB4:$_outB4" in
    0:*"Matched on key: PR-1"*)
      echo "PASS legB4: a PR-scoped record still passes when a second key is in play (no migration)" ;;
    *) echo "FAIL legB4: expected rc 0 naming 'Matched on key: PR-1', got rc=$_rcB4: $_outB4"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B5 (THE HOSTILE-INPUT DISPOSAL) — `github.head_ref` is chosen by whoever opens the PR, so a
  # name outside the record format's charset must DROP the branch key, DISCLOSE that it did, and
  # leave the rc alone. Two failure modes this leg pins shut, in both directions: refusing (rc 2)
  # would hand any fork author a red on this gate for free, and dropping SILENTLY would make the
  # verdict "PASS on the PR key" indistinguishable from "PASS on a branch key we never used".
  # The PR-scoped record of fB4 still carries the run, so the rc is UNCHANGED at 0.
  _legs=$((_legs+1))   # legB5
  _outB5="$( cd "$_tmp/fB4" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch 'feat/a b;rm -rf' 2>&1 )" && _rcB5=0 || _rcB5=$?
  case "$_rcB5:$_outB5" in
    0:*"outside the record format's charset"*"DROPPING the"*)
      case "$_outB5" in
        *"Matched on key: PR-1"*)
          echo "PASS legB5: a hostile head-branch name -> PR-key-only, disclosed, rc UNCHANGED (0)" ;;
        *) echo "FAIL legB5: the run passed but not on the PR key — the dropped key leaked into the match: $_outB5"
           _fails=$((_fails+1)) ;;
      esac ;;
    2:*) echo "FAIL legB5: a charset-out head branch REFUSED (rc 2) — an author-chosen name must not red this gate: $_outB5"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB5: expected rc 0 with a disclosed key drop, got rc=$_rcB5: $_outB5"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B6 (Δ3 — THE RENDER IS THIS SCRIPT'S, and it follows the same two keys). The D-240805-4
  # block used to be inlined in ci.yml AND profiles/adopter-gates.yml; a copy left matching the PR
  # key alone would render NOTHING on exactly the PRs Δ1 enables — the gate green, the owner
  # clicking GO with no record in view. Here: the render finds a BRANCH-keyed record verbatim,
  # inside a fence, and honestly renders nothing when no key matches. (The other half of the
  # single-source claim — that BOTH workflow legs INVOKE this rather than carrying a copy — is
  # conformance/adopter-gates-parity.sh's assert_render_single_sourced + cases 2h/2i/9.)
  _legs=$((_legs+1))   # legB6
  _outB6="$( cd "$_tmp/fB1" && run_ceremony_binding '' --render --scope PR-1 --head-branch b2-pp 2>/dev/null )" \
    && _rcB6=0 || _rcB6=$?
  _outB6b="$( cd "$_tmp/fB1" && run_ceremony_binding '' --render --scope PR-1 --head-branch nope 2>/dev/null )" \
    && _rcB6b=0 || _rcB6b=$?
  if [ "$_rcB6" = 0 ] && printf '%s\n' "$_outB6" | grep -qF 'scope: branch/b2-pp' \
     && printf '%s\n' "$_outB6" | grep -qF '(1 matched' \
     && printf '%s\n' "$_outB6" | grep -q '^```' \
     && [ "$_rcB6b" = 0 ] && printf '%s\n' "$_outB6b" | grep -qF 'nothing to render'; then
    echo "PASS legB6: --render is the single-sourced block — branch-keyed record verbatim in a fence, honest empty otherwise"
  else
    echo "FAIL legB6: --render did not emit the matched record block (rc=$_rcB6/$_rcB6b): $_outB6"
    _fails=$((_fails+1))
  fi

  # LEG B7 (Δ3 BOUND) — the render's 8 KB TOTAL bound and its ANNOUNCED cut move with the code, or
  # single-sourcing would have quietly dropped B2's measured volume defence (one forged field
  # emitted 1,601,670 bytes; GitHub DROPS a step summary past 1 MiB, so an unbounded render hides
  # the record by volume just as effectively as omitting it).
  _legs=$((_legs+1))   # legB7
  _mkbigrec "$_tmp/fB7" branch/b2-pp
  _outB7="$( cd "$_tmp/fB7" && run_ceremony_binding '' --render --scope PR-1 --head-branch b2-pp 2>/dev/null )" \
    && _rcB7=0 || _rcB7=$?
  _bytesB7=$(printf '%s' "$_outB7" | LC_ALL=C wc -c | tr -d ' ')
  if [ "$_rcB7" = 0 ] && [ "$_bytesB7" -le 65536 ] \
     && printf '%s\n' "$_outB7" | grep -qF 'truncated at 8 KB TOTAL' \
     && printf '%s\n' "$_outB7" | grep -qF 'gate: design'; then
    echo "PASS legB7: --render bounds an oversized record at 8 KB TOTAL ($_bytesB7 bytes) and ANNOUNCES the cut"
  else
    echo "FAIL legB7: expected a bounded, announced render (rc=$_rcB7, $_bytesB7 bytes)"
    _fails=$((_fails+1))
  fi

  # ── Δ2 CONTAINMENT LEG 2 — "not already integrated" (fix round 1, security F1). legB3 above pins
  # leg 1; these four pin the leg that actually closes the reused-name CLASS, plus its disclosed
  # degradation. Every negative was demonstrated RED FIRST against a hand-built mutant with leg 2
  # removed (the standing discipline), and under that mutant legB8/legB11 return rc 0 — which IS the
  # measured defect: a historic record satisfying unrelated work.

  # LEG B8 (THE CLASS KILLER) — the shape leg 1 CANNOT see: the historic branch's approved commit was
  # MERGED/REBASED into the base, so it sits on the MAINLINE; a NEW branch reusing the name inherits
  # it reachably and carries NO fresh record. Under leg 1 alone this is rc 0 (measured) — the record
  # from an unrelated, already-integrated slice vouches for this change. rc 2, ALREADY-INTEGRATED.
  # Exercises the EXPLICIT CI route (--base-ref, the way the workflows pass $GITHUB_BASE_REF).
  _legs=$((_legs+1))   # legB8
  _mkbase "$_tmp/fB8" integrated branch/feat/reused
  _outB8="$( cd "$_tmp/fB8" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch feat/reused --base-ref main 2>&1 || true )"
  ( cd "$_tmp/fB8" && run_ceremony_binding "$_tmp/changed-cp" \
      --scope PR-1 --head-branch feat/reused --base-ref main ) >/dev/null 2>&1 && _rcB8=0 || _rcB8=$?
  case "$_rcB8:$_outB8" in
    2:*ALREADY-INTEGRATED*)
      echo "PASS legB8: an already-integrated record on a REUSED branch name -> rc 2, ALREADY-INTEGRATED named" ;;
    0:*) echo "FAIL legB8: a record whose approved commit is ALREADY IN THE BASE satisfied a new branch of the same name — the reused-name class D-240811-3 claims closed is OPEN: $_outB8"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB8: expected rc 2 naming ALREADY-INTEGRATED, got rc=$_rcB8: $_outB8"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B9 (THE LIVENESS HALF, and the false-red guard) — OUR OWN FLOW: the design commit lives ON the
  # branch, not in the base. BOTH legs must pass and the verdict must SAY so, or leg 2 would refuse
  # every compliant slice in this repo. Uses the DERIVED base ladder (no --base-ref), because that is
  # the route the pre-push hook and any un-wired adopter CI take.
  _legs=$((_legs+1))   # legB9
  _mkbase "$_tmp/fB9" onbranch branch/feat/new
  _outB9="$( cd "$_tmp/fB9" && run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 --head-branch feat/new 2>&1 )" && _rcB9=0 || _rcB9=$?
  case "$_rcB9:$_outB9" in
    0:*"not already integrated"*)
      echo "PASS legB9: a design commit ON the branch passes BOTH containment legs, and the verdict names the state" ;;
    0:*) echo "FAIL legB9: the run passed but the verdict does not claim leg 2 — a skipped leg is being read as a full containment: $_outB9"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB9: our own compliant shape must PASS with both legs, got rc=$_rcB9: $_outB9"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B10 (THE DISCLOSED DEGRADATION) — with NO base resolvable (no --base-ref, no origin, no
  # main/master), leg 2 is SKIPPED: rc UNCHANGED, the skip DISCLOSED, and the verdict downgraded to
  # reachable-only. Two failure modes pinned in both directions — a red here would break every shallow
  # clone and every fresh local repo (the green-on-clone class in reverse), and a SILENT skip would let
  # a reachable-only green be read as the full containment the ratified ceiling claims.
  _legs=$((_legs+1))   # legB10
  _mkbase "$_tmp/fB10" nobase branch/feat/nobase
  _outB10="$( cd "$_tmp/fB10" && run_ceremony_binding "$_tmp/changed-cp" \
                --scope PR-1 --head-branch feat/nobase 2>&1 )" && _rcB10=0 || _rcB10=$?
  case "$_rcB10:$_outB10" in
    0:*"no base history resolved"*"reachable-only"*)
      echo "PASS legB10: an unresolvable base -> leg 2 SKIPPED, disclosed, rc UNCHANGED (0), verdict downgraded" ;;
    2:*) echo "FAIL legB10: an unresolvable base REDDENED the gate — a clone SHAPE must never be an anomaly: $_outB10"
         _fails=$((_fails+1)) ;;
    0:*) echo "FAIL legB10: leg 2 was skipped SILENTLY or the verdict still claims full containment: $_outB10"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB10: expected rc 0 with a disclosed degradation, got rc=$_rcB10: $_outB10"
       _fails=$((_fails+1)) ;;
  esac

  # LEG B11 (THE NAMED EDGE) — a GO recorded at the FORK POINT (approved-sha == merge-base) is
  # DEFECTIVE, and deliberately so: that commit is already in the base, so the record says nothing
  # about this branch's work. Named in the refusal's second sentence with its remedy (a fresh GO), and
  # pinned here so the edge is a DECISION rather than an accident of the predicate. Derived base route.
  _legs=$((_legs+1))   # legB11
  _mkbase "$_tmp/fB11" forkpoint branch/feat/fork
  _outB11="$( cd "$_tmp/fB11" && run_ceremony_binding "$_tmp/changed-cp" \
                --scope PR-1 --head-branch feat/fork 2>&1 || true )"
  ( cd "$_tmp/fB11" && run_ceremony_binding "$_tmp/changed-cp" \
      --scope PR-1 --head-branch feat/fork ) >/dev/null 2>&1 && _rcB11=0 || _rcB11=$?
  case "$_rcB11:$_outB11" in
    2:*ALREADY-INTEGRATED*"FORK POINT"*)
      echo "PASS legB11: a GO recorded at the fork point -> rc 2, ALREADY-INTEGRATED, the edge NAMED with its remedy" ;;
    2:*) echo "FAIL legB11: refused, but the fork-point edge is not NAMED — the operator is told to record a GO without being told why this one failed: $_outB11"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legB11: expected rc 2 naming ALREADY-INTEGRATED + the fork point, got rc=$_rcB11: $_outB11"
       _fails=$((_fails+1)) ;;
  esac

  # ── C8 GOVERNANCE-ARM legs (GOVERNANCE-RECORD-PR-HAS-NO-DESIGN-BASIS). Every one of them asserts a
  # GOVERNANCE-SPECIFIC string — the arm label `(gate: governance)` via _expect_fail_gov, or a message
  # only the governance arm can print — so none can go green on a design-arm refusal. The two
  # load-bearing negatives (legG6, legG7) run on TWO-BRANCH fixtures and exercise the REAL derivation
  # through the real authority; a fixture-listing shortcut would have proven the fixture, not the
  # production path.

  # LEG G1 (THE POSITIVE ANCHOR) — a governance GO on a PURE governance-record change PASSES and the
  # verdict NAMES the arm. Two properties, each measured rather than asserted:
  #   * the fixture touches EVERY member of the governance set, so DELETING a member from
  #     _gov_path_in_set REDs this leg (mutation-measured: dropping `skills/*/SKILL.md` -> rc 2). The
  #     enumeration cannot rot silently.
  #   * the "SUBSET of the governance set" sentence is emitted ONLY when the guard actually walked a
  #     derived list (CB_GOV_SUBSET_JUDGED), so asserting it here also kills a guard neutered to
  #     `return 0` — which, before build-review LOW-6, printed the claim unconditionally and left this
  #     leg green while the arm's only predicate was inert.
  _legs=$((_legs+1))   # legG1
  _mkgov "$_tmp/fG1" conforming
  # PREMISE, ASSERTED NOT ASSUMED: the record-directory members are only proven if the fixture's real
  # derivation lists both new paths. FAIL, never skip (legG7-premise precedent).
  _g1list="$( cd "$_tmp/fG1" && git diff --no-renames --name-only main...HEAD 2>/dev/null || true )"
  if printf '%s\n' "$_g1list" | grep -qxF 'docs/plans/2026-08-15-meta-control-41-disposition.md' \
     && printf '%s\n' "$_g1list" | grep -qxF 'docs/reviews/2026-08-15-meta-control-41-disposition.md'; then
    echo "PASS legG1-premise: the conforming fixture's derivation lists both record-directory members"
  else
    echo "FAIL legG1: premise — the fixture's diff does not list docs/plans and docs/reviews records, so legG1 cannot prove those members: $_g1list"
    _fails=$((_fails+1))
  fi
  _outG1="$( cd "$_tmp/fG1" && DIR="$_tmp/fG1" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 2>&1 )" && _rcG1=0 || _rcG1=$?
  case "$_rcG1:$_outG1" in
    0:*"GOVERNANCE GATE recorded"*)
      case "$_outG1" in
        *"SUBSET of the governance set"*)
          echo "PASS legG1: a pure governance-record change PASSES on a governance GO, verdict names the arm + the subset judgment" ;;
        *) echo "FAIL legG1: passed but the verdict does not claim the diff-shape judgment — a green would be read as more than was measured: $_outG1"
           _fails=$((_fails+1)) ;;
      esac ;;
    1:*) echo "FAIL legG1: a valid governance GO still WAITS — the governance gate value is not matched: $_outG1"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG1: expected rc 0 naming 'GOVERNANCE GATE recorded', got rc=$_rcG1: $_outG1"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G2 — a governance GO whose basis is an ORDINARY file. The design arm's leg5d, in the
  # governance arm's words: without the glob, any substantive tracked file would be a "panel record".
  _mkfix "$_tmp/fG2" governance "README.md" real
  _expect_fail_gov legG2 "$_tmp/fG2" "not a governance artifact" "governance GO naming an ordinary file as the panel artifact"

  # LEG G3 — a governance GO naming a panel artifact that does not exist. Asserts a SHARED-chain
  # message, which is exactly why _expect_fail_gov also pins the arm: the same words would appear if
  # this record had fallen through to the design arm.
  _mkfix "$_tmp/fG3" governance "docs/architecture/2026-08-15-meta-control-99.md" none
  _expect_fail_gov legG3 "$_tmp/fG3" "not a tracked file" "governance GO naming an absent panel artifact"

  # LEG G4 (THE DURABLE PIN FOR THE LIVE DEFECT) — the ledger's `1d9f0afa` body, replayed
  # byte-faithfully: `gate: design` + a meta-control basis. It must STAY defective. This is the
  # regression that stops a future "fix" from widening CB_DESIGN_GLOB to admit panel artifacts, which
  # would erase the design/governance distinction inside one glob (design §5, approach B — rejected).
  _legs=$((_legs+1))   # legG4
  _mkreplay "$_tmp/fG4"
  _outG4="$( cd "$_tmp/fG4" && DIR="$_tmp/fG4" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-517 2>&1 || true )"
  ( cd "$_tmp/fG4" && DIR="$_tmp/fG4" run_ceremony_binding "$_tmp/changed-cp" --scope PR-517 ) \
    >/dev/null 2>&1 && _rcG4=0 || _rcG4=$?
  case "$_rcG4:$_outG4" in
    2:*"is not a design artifact"*)
      case "$_outG4" in
        *"(gate: design)"*)
          echo "PASS legG4: the replayed live record (design gate + meta-control basis) stays DEFECTIVE on the DESIGN arm" ;;
        *) echo "FAIL legG4: refused, but the record was not adjudicated as a design record: $_outG4"
           _fails=$((_fails+1)) ;;
      esac ;;
    0:*) echo "FAIL legG4: the live defective record now PASSES — the governance arm has leaked into the design arm and the ledger's evidence of the gap is retro-cured"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG4: expected rc 2 naming 'is not a design artifact', got rc=$_rcG4: $_outG4"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G5 (ADJUDICATION BY DISQUALIFICATION) — a record carrying BOTH accepted gate values is
  # DEFECTIVE. The alternative is a dispatch lottery on a hand-minted note: whichever matcher ran
  # first would decide whether the diff-shape guard applies at all. Same class as the #509 wedge.
  # The gate parameter carries a literal newline, so _mkfix writes TWO `gate:` lines.
  _mkfix "$_tmp/fG5" "$(printf 'design\ngate: governance')" "docs/architecture/d-design.md" real
  # SWAS-323: two `gate:` lines in one record is a repeated key, so the note is DEFECTIVE at the splitter (D3) and is reported as an
  # rc-2 anomaly before any gate-value adjudication; the "BOTH" refusal in check_design_record is now defence in depth.
  _expect_fail legG5 "$_tmp/fG5" "is DEFECTIVE" \
    "a record carrying two accepted gate values (a repeated gate key: D3)" 2 "$_tmp/fG5"

  # LEG G6 (THE SLICE'S THESIS, AND ITS LOAD-BEARING NEGATIVE) — a VALID governance record whose
  # change-set carries a control-plane payload is DEFECTIVE, and the escaping path is NAMED. Every
  # other leg of the chain passes on this fixture; the diff shape is the only thing that can refuse.
  # TWO-BRANCH: the file list comes from the real authority walking the real merge-base.
  _legs=$((_legs+1))   # legG6
  _mkgov "$_tmp/fG6" escapes
  _outG6="$( cd "$_tmp/fG6" && DIR="$_tmp/fG6" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fG6" && DIR="$_tmp/fG6" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) \
    >/dev/null 2>&1 && _rcG6=0 || _rcG6=$?
  case "$_rcG6:$_outG6" in
    2:*"OUTSIDE the"*"governance set"*)
      case "$_outG6" in
        *conformance/x.sh*)
          case "$_outG6" in
            *"SPLIT YOUR CURES"*)
              echo "PASS legG6: a governance GO carrying a control-plane payload -> rc 2, the escaping path NAMED with the split-your-cures cure" ;;
            *) echo "FAIL legG6: refused and named the path, but the operator is not told the cure: $_outG6"
               _fails=$((_fails+1)) ;;
          esac ;;
        *) echo "FAIL legG6: refused without NAMING the escaping path — an operator cannot act on 'something escaped': $_outG6"
           _fails=$((_fails+1)) ;;
      esac ;;
    0:*) echo "FAIL legG6: a control-plane payload RODE ALONG on a governance record — the arm's only anti-laundering predicate is inert: $_outG6"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG6: expected rc 2 naming the escaping path, got rc=$_rcG6: $_outG6"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G7 (THE RENAME LEG — vet HIGH-1) — `git mv` of an out-of-set file ONTO an in-set name. With
  # git's default rename detection the derivation emits the DESTINATION ALONE and the workflow
  # DELETION vanishes from the change-set; only the authority's `--no-renames` keeps the source
  # visible. This is why the guard reads promotion-readiness.sh instead of running its own git diff.
  _legs=$((_legs+1))   # legG7
  _mkgov "$_tmp/fG7" rename
  # PREMISE, ASSERTED NOT ASSUMED: the leg is meaningless unless a rename-detecting derivation really
  # would have hidden the source. FAIL, never skip — a skipped premise is an unproven leg.
  _g7def="$( cd "$_tmp/fG7" && git diff --name-only main...HEAD 2>/dev/null || true )"
  if printf '%s\n' "$_g7def" | grep -qF '.github/workflows/ci.yml'; then
    echo "FAIL legG7: premise — the DEFAULT (rename-detecting) derivation still shows the source path, so this fixture cannot demonstrate the collapse and the leg proves NOTHING"
    _fails=$((_fails+1))
  else
    echo "PASS legG7-premise: the default rename-detecting derivation HIDES the moved-away source"
  fi
  _outG7="$( cd "$_tmp/fG7" && DIR="$_tmp/fG7" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fG7" && DIR="$_tmp/fG7" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) \
    >/dev/null 2>&1 && _rcG7=0 || _rcG7=$?
  case "$_rcG7:$_outG7" in
    2:*".github/workflows/ci.yml"*)
      echo "PASS legG7: a git mv of a workflow ONTO an in-set name -> rc 2, the SOURCE path named (--no-renames is inherited from the single authority)" ;;
    0:*) echo "FAIL legG7: a workflow DELETION laundered through the governance lane — the guard is deriving the change-set with rename detection on: $_outG7"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG7: expected rc 2 naming the renamed-away source, got rc=$_rcG7: $_outG7"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G8 (THE COMPOSITION LEG — vet Q4) — a defective design record and a governance record on the
  # SAME key, over a change-set that escapes the set. The B7 adjudicate-all rider passes if ANY record
  # survives, so this pins that two records cannot launder each other: each is defective on its own
  # arm, and the verdict names BOTH with the arm that judged each.
  _legs=$((_legs+1))   # legG8
  _mkgov "$_tmp/fG8" composition
  _outG8="$( cd "$_tmp/fG8" && DIR="$_tmp/fG8" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fG8" && DIR="$_tmp/fG8" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) \
    >/dev/null 2>&1 && _rcG8=0 || _rcG8=$?
  if [ "$_rcG8" = 2 ] && printf '%s' "$_outG8" | grep -qF '(gate: governance)' \
     && printf '%s' "$_outG8" | grep -qF '(gate: design)' \
     && printf '%s' "$_outG8" | grep -qF 'ALL 2 matching'; then
    echo "PASS legG8: a defective design record + a governance record over an escaping diff -> rc 2, each named with its arm (no laundering through the rider)"
  else
    echo "FAIL legG8: expected rc 2 naming BOTH arms and 'ALL 2 matching', got rc=$_rcG8: $_outG8"
    _fails=$((_fails+1))
  fi

  # LEG G9 (FAIL-CLOSED — vet MED-1) — with NO base resolvable the change-set is UNDERIVABLE, and the
  # governance arm must RED rather than skip. The containment-leg-2 disclosed-skip precedent does NOT
  # transfer: leg 2 has a sibling that still bites, this guard is the arm's only anti-laundering leg,
  # so a skip would green exactly the property the arm exists for. The refusal names the cure.
  _legs=$((_legs+1))   # legG9
  _mkgov "$_tmp/fG9" nobase
  _outG9="$( cd "$_tmp/fG9" && DIR="$_tmp/fG9" run_ceremony_binding "$_tmp/changed-cp" \
               --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fG9" && DIR="$_tmp/fG9" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) \
    >/dev/null 2>&1 && _rcG9=0 || _rcG9=$?
  case "$_rcG9:$_outG9" in
    2:*"could not be DERIVED"*"fetch-depth: 0"*)
      echo "PASS legG9: an underivable change-set -> rc 2 FAIL CLOSED, naming the fetch-depth cure" ;;
    0:*) echo "FAIL legG9: an underivable change-set PASSED — the guard skipped the only leg the governance arm has: $_outG9"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG9: expected rc 2 naming the derive failure + its cure, got rc=$_rcG9: $_outG9"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G10 (THE COLOUR LEG) — a governance-SHAPED change with NO record at all is the WAITING yellow
  # (rc 1), not red. The diff-shape guard must never fire on a PR that has no governance record to
  # judge: a change waiting for its GO is a normal stage of healthy work, and painting it red is how
  # a wait comes to look like a break. The guidance also has to MENTION the governance lane, or an
  # operator on a panel PR is instructed straight back into the design-basis workaround.
  _legs=$((_legs+1))   # legG10
  _mkgov "$_tmp/fG10" conforming
  ( cd "$_tmp/fG10" && git update-ref -d refs/notes/promotions 2>/dev/null || true )
  _outG10="$( cd "$_tmp/fG10" && DIR="$_tmp/fG10" run_ceremony_binding "$_tmp/changed-cp" \
                --scope PR-1 2>&1 || true )"
  ( cd "$_tmp/fG10" && DIR="$_tmp/fG10" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) \
    >/dev/null 2>&1 && _rcG10=0 || _rcG10=$?
  case "$_rcG10:$_outG10" in
    1:*"--gate governance"*)
      echo "PASS legG10: a governance-shaped change with no record -> rc 1 WAITING (yellow), and the guidance names the governance lane" ;;
    2:*) echo "FAIL legG10: a change with NO record RED-ed — the diff-shape guard fired with nothing to judge, turning a normal wait into a break: $_outG10"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG10: expected rc 1 with governance-aware guidance, got rc=$_rcG10: $_outG10"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G11 (TYPE-AWARE NEAR-MISS — vet LOW-2) — when the ledger holds ONLY governance records and
  # none is scoped here, the near-miss must say so and hand back the GOVERNANCE record form. Telling
  # that operator to record a DESIGN GO is how a correct governance change gets "cured" back into the
  # workaround. rc 1: still a wait.
  _legs=$((_legs+1))   # legG11
  _outG11="$( cd "$_tmp/fG1" && DIR="$_tmp/fG1" run_ceremony_binding "$_tmp/changed-cp" \
                --scope PR-42 2>&1 || true )"
  ( cd "$_tmp/fG1" && DIR="$_tmp/fG1" run_ceremony_binding "$_tmp/changed-cp" --scope PR-42 ) \
    >/dev/null 2>&1 && _rcG11=0 || _rcG11=$?
  case "$_rcG11:$_outG11" in
    1:*"a 'gate: governance' record exists"*"--gate governance"*)
      echo "PASS legG11: a governance-only ledger near-miss -> rc 1 naming the GOVERNANCE record form, never the design one" ;;
    1:*) echo "FAIL legG11: rc 1, but the near-miss diagnosis or the record-one guidance still speaks of a DESIGN GO: $_outG11"
         _fails=$((_fails+1)) ;;
    *) echo "FAIL legG11: expected rc 1 with a governance near-miss, got rc=$_rcG11: $_outG11"
       _fails=$((_fails+1)) ;;
  esac

  # LEG G12 (THE RENDER LEARNS THE VALUE — design §2.9, the D-240805-4 half) — a ledger with one
  # design and one governance record on the same key renders BOTH, each TAGGED with its gate value. A
  # render that matched `design` alone would show NOTHING on exactly the PRs this arm enables: the
  # gate green and the owner clicking GO with no record in view — a visibility lie manufactured by
  # the fix. (The other half of single-sourcing — that both workflow legs INVOKE this — is
  # adopter-gates-parity.sh's job.)
  _legs=$((_legs+1))   # legG12
  _outG12="$( cd "$_tmp/fG8" && DIR="$_tmp/fG8" run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" \
    && _rcG12=0 || _rcG12=$?
  if [ "$_rcG12" = 0 ] && printf '%s\n' "$_outG12" | grep -qF '[governance] ---' \
     && printf '%s\n' "$_outG12" | grep -qF '[design] ---' \
     && printf '%s\n' "$_outG12" | grep -qF 'gate: governance' \
     && printf '%s\n' "$_outG12" | grep -qF '(2 matched'; then
    echo "PASS legG12: --render shows BOTH a design and a governance record, each tagged with its gate value"
  else
    echo "FAIL legG12: the render did not show both records tagged by type (rc=$_rcG12): $_outG12"
    _fails=$((_fails+1))
  fi

  # LEG G13 (SELF-ATTACK, mirroring leg5e) — a UNIVERSAL CB_GOV_GLOB must be REFUSED. It is the wider
  # of the two off-switches: with `CB_GOV_GLOB='*'` any tracked file becomes a "panel artifact" AND
  # the governance set's meta-control member admits every path, so the diff-shape guard dies with it.
  _legs=$((_legs+1))   # legG13
  if ( CB_GOV_GLOB='*' sh "$0" --selftest ) >/dev/null 2>&1; then
    echo "FAIL legG13: a universal CB_GOV_GLOB must be refused"; _fails=$((_fails+1))
  else
    echo "PASS legG13: universal CB_GOV_GLOB -> refused"
  fi

  # LEG G14 (THE RECORD-DIRECTORY NEGATIVE) — the plan and review members admit only flat, dated `.md`
  # records. A fixture that differs from `conforming` only by escaping record-dir files must be REFUSED,
  # naming EACH path, in the three refused shapes: a non-.md file, an undated name, and a nested path
  # (agent-instruction files such as CLAUDE.md, AGENTS.md). Loosening any half of either member admits
  # its path, drops it from the refusal, and reds exactly this leg.
  _mkgov "$_tmp/fG14" recordscripts
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/plans/2026-08-15-x.sh" "a dated script in docs/plans is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/reviews/2026-08-15-x.sh" "a dated script in docs/reviews is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/reviews/CLAUDE.md" "an undated agent-instruction file in docs/reviews is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/plans/2026-08-15-a/CLAUDE.md" "a DATED nested agent-instruction file in docs/plans is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/plans/CLAUDE.md" "an undated agent-instruction file in docs/plans is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/reviews/a/AGENTS.md" "a nested agent-instruction file in docs/reviews is OUTSIDE the governance set"
  _expect_fail_gov legG14 "$_tmp/fG14" "docs/reviews/2026-08-15-a/AGENTS.md" "a DATED nested agent-instruction file in docs/reviews is OUTSIDE the governance set"

  # =====================================================================================================
  # SWAS-392 — THE INHERITED DESIGN (design docs/architecture/2026-10-25-ceremony-binding-inherited-
  # design-design.md, section 7). A slice that carries a design the owner already GO'd, byte for byte,
  # records `--basis <P>:<path>` on a NON-HEAD branch commit. Every cell differs from the passing one
  # (IN1) in exactly ONE respect, and every negative asserts its specific refusal text.
  # =====================================================================================================
  _cp="$_tmp/changed-cp"
  printf 'auth/x.js\n' > "$_tmp/changed-sens"; _sens="$_tmp/changed-sens"
  unset CB_FORGE_COMMITTERS
  # LEGACY-DEFAULT (no injection): the PRODUCTION list, as the file assigned it at load, parsed by the
  # production _legacy_parent. Both real legacy parents must be found and an off-list sha must not.
  _legs=$((_legs+1))   # LEGACY-DEFAULT
  _ld_ok=1
  # SWAS-323: an entry matches on sha, scope AND kit-row together; the values below are those of the two real parent notes (read from the ledger).
  _legacy_parent 77c374a33cbf0377517091b28e91acc7f99b4797 branch/docs/ci-shaping-314 SWAS-314 || _ld_ok=0
  _legacy_parent 68b5980606d90ac48026e666ad60a30373e22aa3 branch/docs/milestone-c-design SWAS-290 || _ld_ok=0
  if _legacy_parent 0123456789abcdef0123456789abcdef01234567 branch/docs/ci-shaping-314 SWAS-314 || _legacy_parent 77c374a branch/docs/ci-shaping-314 SWAS-314; then _ld_ok=0; fi
  if _legacy_parent 77c374a33cbf0377517091b28e91acc7f99b4797 branch/docs/other SWAS-314 || _legacy_parent 77c374a33cbf0377517091b28e91acc7f99b4797 branch/docs/ci-shaping-314 SWAS-1; then _ld_ok=0; fi
  if [ "$_ld_ok" = 1 ]; then
    echo "PASS LEGACY-DEFAULT: the production CB_LEGACY_PARENTS finds 77c374a3… and 68b59806… and refuses an off-list sha and a prefix"
  else
    echo "FAIL LEGACY-DEFAULT: the production legacy list does not parse to exactly its two entries"; _fails=$((_fails+1))
  fi
  CB_LEGACY_PARENTS=''      # only selftest() ever assigns the list; each cell injects its own fixture sha
  _dm="docs/architecture/d-design.md"

  _mkinh "$_tmp/i1"
  _inh_pos IN1 "$_tmp/i1" "$_cp" "INHERITED" "main carries D at blob B; the child on the plan commit quotes the parent's go-by and token"
  _inh_has IN1 "$_tmp/i1" "$_cp" "this branch's copy is" "the verdict states the identity, not a touch claim"
  _inh_hasnot IN1 "$_tmp/i1" "$_cp" "whose commit touches that artifact" "the inherited verdict does not claim a touch"
  _ih_where=branch; _mkinh "$_tmp/i2"
  _inh_pos IN2 "$_tmp/i2" "$_cp" "INHERITED" "the branch adds D itself at the same blob (no main copy)"
  _ih_edit=1; _mkinh "$_tmp/i3"
  _inh_neg IN3 "$_tmp/i3" "$_cp" "differs from the GO'd blob" "the branch edited D (a different blob)"
  _ih_pnote=0; _mkinh "$_tmp/i4"
  _inh_neg IN4 "$_tmp/i4" "$_cp" "no design GO record at" "P carries no note"
  _ih_pbasis="docs/architecture/other-design.md"; _mkinh "$_tmp/i5"
  _inh_neg IN5 "$_tmp/i5" "$_cp" "names another path" "the parent's basis names another path"
  _ih_pbasis="@P@:$_dm"; _mkinh "$_tmp/i6"
  _inh_neg IN6 "$_tmp/i6" "$_cp" "one hop" "the parent's basis is itself in the inherited form"
  _ih_plabel=self-asserted; _mkinh "$_tmp/i7"
  _inh_neg IN7 "$_tmp/i7" "$_cp" "parent assurance label" "a [self-asserted] parent on control-plane"
  _inh_neg IN7 "$_tmp/i7" "$_sens" "parent assurance label" "a [self-asserted] parent on a SENSITIVE change (N3: the bar is the same on every class)"
  _ih_cbasis="abcdef1234567:$_dm"; _mkinh "$_tmp/i8"
  _inh_neg IN8 "$_tmp/i8" "$_cp" "must stay on origin" "P does not resolve -> the branch-retention cause is named"
  _n9=0
  for _b9 in "HEAD:$_dm" "main:$_dm" "abc123:$_dm" "0123456789abcdef0123456789abcdef012345678:$_dm"; do
    _n9=$((_n9+1)); _ih_cbasis="$_b9"; _mkinh "$_tmp/i9_$_n9"
    _inh_neg IN9 "$_tmp/i9_$_n9" "$_cp" "not a design artifact" "a non-anchored-hex head ($_b9) is judged as a bare path"
  done
  _ih_cbasis="@P@:../x"; _mkinh "$_tmp/i9_t"
  _inh_neg IN9 "$_tmp/i9_t" "$_cp" "absolute or contains" "P:../x"
  _ih_cbasis="@P@:/abs"; _mkinh "$_tmp/i9_a"
  _inh_neg IN9 "$_tmp/i9_a" "$_cp" "absolute or contains" "P:/abs"
  _ih_cwhere=main; _mkinh "$_tmp/i10"
  _inh_neg IN10 "$_tmp/i10" "$_cp" "ALREADY-INTEGRATED" "the child's approved sha is already in the base"
  _ih_cbasis="$_dm"; _mkinh "$_tmp/i11"
  _inh_neg IN11 "$_tmp/i11" "$_cp" "does not touch the artifact" "a BARE basis on a commit that does not touch D (leg18 unchanged)"
  _ih_pat=M; _ih_pby=GitHub; _mkinh "$_tmp/i12"
  _inh_neg IN12 "$_tmp/i12" "$_cp" "forge identity" "a parent minted on the main squash commit, approver GitHub"
  _ih_pgoby="(none recorded)"; _mkinh "$_tmp/i12b"
  _inh_neg IN12 "$_tmp/i12b" "$_cp" "no human GO-giver" "a parent whose go-by is (none recorded)"
  _inh_sub IN12a "$_tmp/i12" 2 "CB_FORGE_COMMITTERS" "an EMPTY CB_FORGE_COMMITTERS is refused" "CB_FORGE_COMMITTERS="
  _inh_sub IN12b "$_tmp/i12" 2 "forge identity" "a decoy extension cannot remove a default" "CB_FORGE_COMMITTERS=Nobody"
  _inh_sub IN12b "$_tmp/i12" 2 "CB_FORGE_COMMITTERS" "a charset-bad extension is refused" "CB_FORGE_COMMITTERS=GitHub;*"
  _ih_ptouch=0; _mkinh "$_tmp/i13"
  _inh_neg IN13 "$_tmp/i13" "$_cp" "parent commit does not touch" "the parent commit does not touch the path"
  _ih_pasha=@OTHER@; _mkinh "$_tmp/i14"
  _inh_neg IN14 "$_tmp/i14" "$_cp" "parent approved-sha" "the parent's approved-sha is not P"
  _ih_pasha=HEAD; _mkinh "$_tmp/i14b"
  _inh_neg IN14 "$_tmp/i14b" "$_cp" "parent approved-sha" "the parent's approved-sha is a revision expression"
  _ih_pgate=governance; _mkinh "$_tmp/i15"
  _inh_neg IN15 "$_tmp/i15" "$_cp" "parent gate" "the parent's gate is governance"
  _ih_pgate="design+governance"; _mkinh "$_tmp/i15b"
  _inh_neg IN15 "$_tmp/i15b" "$_cp" "no design GO record at" "the parent's gate is design+governance (two gate lines: the parent note is DEFECTIVE and holds no record)"
  _ih_cwhere=side; _mkinh "$_tmp/i16"
  _inh_neg IN16 "$_tmp/i16" "$_cp" "NOT an ancestor of the graded head" "the child's approved sha is not in the head's history"
  _ih_rename=1; _ih_cbasis="@P@:docs/architecture/d2-design.md"; _mkinh "$_tmp/i17"
  _inh_neg IN17 "$_tmp/i17" "$_cp" "names another path" "renamed D to D2 at the same blob: the child names P:D2"
  _ih_rename=1; _mkinh "$_tmp/i17b"
  _inh_neg IN17 "$_tmp/i17b" "$_cp" "not a tracked file" "renamed: P:D where D is untracked at the head"
  _ih_psymlink=1; _mkinh "$_tmp/i18"
  _inh_neg IN18 "$_tmp/i18" "$_cp" "mode differs" "at P, D is a symlink"
  _ih_ctok="inherits @P@: a paraphrase"; _mkinh "$_tmp/i19a"
  _inh_neg IN19 "$_tmp/i19a" "$_cp" "token must be exactly" "the child paraphrases the parent's token"
  _inh_has IN19 "$_tmp/i19a" "$_cp" "expected --token 'inherits " "the refusal prints the exact expected --token (M1)"
  _ih_ctok="inherits @P@: GO the design plus extra"; _mkinh "$_tmp/i19b"
  _inh_neg IN19 "$_tmp/i19b" "$_cp" "token must be exactly" "the child's token holds the parent's plus extra text (containment is not enough)"
  _ih_ptok=""; _ih_ctok="inherits @P@: "; _mkinh "$_tmp/i19c"
  _inh_neg IN19 "$_tmp/i19c" "$_cp" "parent token is empty" "an EMPTY parent token cannot be quoted"
  _ih_cgoby="someone else [self-asserted]"; _mkinh "$_tmp/i19d"
  _inh_neg IN19 "$_tmp/i19d" "$_cp" "go-by must equal" "the child names a different GO-giver"
  _ih_ptok='"quoted" GO'; _ih_ctok='inherits @P@: "quoted" GO'; _mkinh "$_tmp/i19q"
  _inh_pos IN19q "$_tmp/i19q" "$_cp" "INHERITED" "a parent token with inner quotes binds when ONE outer pair is stripped"
  _ih_ptok='"quoted" GO'; _ih_ctok='inherits @P@: quoted GO'; _mkinh "$_tmp/i19r"
  _inh_neg IN19q "$_tmp/i19r" "$_cp" "token must be exactly" "a child that strips inner AND outer quotes is refused"
  _ih_pgoby=" github  [self-asserted]"; _mkinh "$_tmp/i19g1"
  _inh_neg IN19g "$_tmp/i19g1" "$_cp" "no human GO-giver" "go-by ' github ' (trimmed, case-insensitive)"
  _ih_pgoby="NOREPLY@GITHUB.COM [self-asserted]"; _mkinh "$_tmp/i19g2"
  _inh_neg IN19g "$_tmp/i19g2" "$_cp" "no human GO-giver" "go-by NOREPLY@GITHUB.COM"
  # F-1/I2 (stricter than design 2.3, DISCLOSED in the plan): the forge check is TWO unconditional refusals,
  # (a) P's committer name OR email is a forge identity, whatever the approver, and (b) the parent's
  # approver is a forge identity, whatever P's committer.
  _ih_pat=M; _mkinh "$_tmp/i12c"
  _inh_neg IN12c "$_tmp/i12c" "$_cp" "forge identity" "a forge-committed P with a HUMAN approver labelled [committer] (leg a)"
  _ih_pat=M; _ih_plabel="signed: gpg"; _mkinh "$_tmp/i12d"
  _inh_neg IN12d "$_tmp/i12d" "$_cp" "forge identity" "a forge-committed P with a human approver labelled [signed: gpg] (leg a)"
  _ih_pby=github; _mkinh "$_tmp/i12e"
  _inh_neg IN12e "$_tmp/i12e" "$_cp" "forge identity" "approver 'github [committer]' on a HUMAN-committed P (leg b)"
  # REAL-PARENTS (coordinator ruling): the two legacy-list parents' REAL committers must not be on the forge
  # list, or the two refusals above would refuse the parents this slice exists to bind. These commits exist
  # only in the kit's own history; elsewhere the cell says N-A and why, and never passes silently.
  for _rp in 77c374a33cbf0377517091b28e91acc7f99b4797 68b5980606d90ac48026e666ad60a30373e22aa3; do
    if ! git -C "$DIR" cat-file -e "${_rp}^{commit}" 2>/dev/null; then
      echo "N-A REALPARENTS: $_rp is not in this clone (an adopter tree or a shallow clone); the real committer cannot be read here, so this cell asserts nothing"
      continue
    fi
    _legs=$((_legs+1))
    _rpn="$(git -C "$DIR" log -1 --no-show-signature --format=%cn "$_rp")"; _rpe="$(git -C "$DIR" log -1 --no-show-signature --format=%ce "$_rp")"
    _rpr1=0; _forge_has "$_rpn" || _rpr1=$?; _rpr2=0; _forge_has "$_rpe" || _rpr2=$?
    if [ "$_rpr1" = 1 ] && [ "$_rpr2" = 1 ]; then
      echo "PASS REALPARENTS: the real committer of $_rp ('$_rpn' <$_rpe>) is not on the forge list"
    else
      echo "FAIL REALPARENTS: the real committer of $_rp ('$_rpn' <$_rpe>) IS on the forge list (rc $_rpr1/$_rpr2): the legacy parent would be refused"
      _fails=$((_fails+1))
    fi
  done
  # F-3: a branch or tag named like hex must not redirect P or the parent's approved-sha.
  _ih_hexbranch=deadbee; _ih_cbasis="deadbee:$_dm"; _ih_ctok="inherits deadbee: GO the design"; _mkinh "$_tmp/i3a"
  _inh_neg IN23 "$_tmp/i3a" "$_cp" "not a prefix" "a branch named deadbee redirects the child's P"
  _ih_hexbranch=deadbee; _ih_pasha=deadbee; _mkinh "$_tmp/i3b"
  _inh_neg IN23 "$_tmp/i3b" "$_cp" "parent approved-sha deadbee is not a prefix" "a branch named deadbee redirects the parent's approved-sha"
  # F-4: a path is a LITERAL pathspec. A real file named with `*` exists at the head; at P only D was touched.
  _ih_starfile=1; _ih_pbasis='docs/architecture/*-design.md'; _ih_cbasis='@P@:docs/architecture/*-design.md'; _mkinh "$_tmp/i24"
  _inh_neg IN24 "$_tmp/i24" "$_cp" "parent commit does not touch" "a path with * does not match through glob magic"
  # M1: ONLY the mode differs (same blob), both directions.
  _ih_pexec=1; _mkinh "$_tmp/i18b"
  _inh_neg IN18b "$_tmp/i18b" "$_cp" "mode differs" "D is 100755 at P and 100644 at the head, same blob"
  # F-6: control characters never reach the parent-summary line.
  _esc="$(printf '\033')"
  _ih_pgoby="owner ${_esc}[31mX [self-asserted]"; _mkinh "$_tmp/i25"
  _legs=$((_legs+1))   # IN25
  _o25="$( cd "$_tmp/i25" && run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" || true
  _l25="$(printf '%s\n' "$_o25" | grep -F 'kit-row SWAS-PARENT' | head -1)"
  case "$_l25" in
    '') echo "FAIL IN25: no parent summary line rendered: $_o25"; _fails=$((_fails+1)) ;;
    *"$_esc"*) echo "FAIL IN25: a control character reached the parent-summary line"; _fails=$((_fails+1)) ;;
    *) echo "PASS IN25: control characters are stripped from the parent-summary fields" ;;
  esac
  # IN25b/c (m3): the same hand-minted ESC must not reach the CI log through the INHERITED verdict line or
  # through a refusal message either (the child quotes the same ESC go-by, so IN25b binds).
  _inh_run "$_tmp/i25" "$_cp"; _legs=$((_legs+1))   # IN25b
  case "$_ir_rc:$_ir_out" in
    0:*"INHERITED"*"$_esc"*|0:*"$_esc"*"INHERITED"*) echo "FAIL IN25b: a control character reached the INHERITED verdict"; _fails=$((_fails+1)) ;;
    0:*"INHERITED"*) echo "PASS IN25b: the INHERITED verdict line carries no control character" ;;
    *) echo "FAIL IN25b: expected the ESC-go-by parent to bind (rc 0), got rc=$_ir_rc"; _fails=$((_fails+1)) ;;
  esac
  _ih_pgoby="owner ${_esc}[31mX [self-asserted]"; _ih_ctok="inherits @P@: a paraphrase"; _mkinh "$_tmp/i25c"
  _inh_run "$_tmp/i25c" "$_cp"; _legs=$((_legs+1))   # IN25c
  case "$_ir_rc:$_ir_out" in
    2:*"$_esc"*) echo "FAIL IN25c: a control character reached a refusal message"; _fails=$((_fails+1)) ;;
    2:*"token must be exactly"*) echo "PASS IN25c: a refusal message carries no control character" ;;
    *) echo "FAIL IN25c: expected the token refusal (rc 2), got rc=$_ir_rc: $_ir_out"; _fails=$((_fails+1)) ;;
  esac
  # IN21 — THE REAL PARENT replayed (shape of the 77c374a3 note: no basis, class ordinary, en dash).
  _ih_pbasis="(none recorded)"; _ih_pclass=ordinary; _ih_pgoby="owner (reviewer-login) [self-asserted]"
  _ih_ptok="GO SWAS-314 design, Q1–Q11 as recommended"
  _ih_ctok="inherits @P@: GO SWAS-314 design, Q1–Q11 as recommended"; _mkinh "$_tmp/i21"
  CB_LEGACY_PARENTS="$(cat "$_tmp/i21/.P")  kit-row SWAS-PARENT  scope branch/parent-x"   # SWAS-323: the entry now names the fixture parent's own kit-row and scope
  _inh_pos IN21 "$_tmp/i21" "$_cp" "INHERITED" "the real SWAS-314 parent shape, judged as control-plane, P on the injected legacy list"
  CB_LEGACY_PARENTS="0000000000000000000000000000000000000001  kit-row SWAS-1  scope branch/x"
  _inh_neg IN22 "$_tmp/i21" "$_cp" "not a legacy record" "the same parent with P NOT on the legacy list"
  _ih_pbasis="(none recorded)"; _ih_pclass=ordinary; _ih_pgoby="owner (reviewer-login) [self-asserted]"
  _ih_ptok="GO SWAS-314 design, Q1–Q11 as recommended"; _ih_prec=2026-01-01T00:00:00Z
  _ih_ctok="inherits @P@: GO SWAS-314 design, Q1–Q11 as recommended"; _mkinh "$_tmp/i22"
  _inh_neg IN22 "$_tmp/i22" "$_cp" "not a legacy record" "a parent BACKDATED to 2026-01-01 and off the list"
  _inh_sub IN22b "$_tmp/i21" 2 "not a legacy record" "the production entry ignores an env-supplied legacy list" "CB_LEGACY_PARENTS=$(cat "$_tmp/i21/.P")"
  CB_LEGACY_PARENTS=''
  # HERM1 (SWAS-741) — the reverse polarity: a fixture whose OWN diff is ordinary must read ordinary through
  # the production entry. The fail-safe never answers `ordinary`, so this proves the class was derived in the
  # fixture; with IN12b/IN22b (control-plane fixtures) a host-copy regression reds one of the two on any host.
  _mkherm "$_tmp/herm1"
  _inh_sub HERM1 "$_tmp/herm1" 0 "N-A: ceremony-binding — change-class 'ordinary'" "a fixture with an ordinary diff reads ordinary through its own authority copy" "CB_FORGE_COMMITTERS=Nobody"
  # HERM2 (SWAS-741) — the static lock: no subprocess in this selftest runs the HOST's copy of this script.
  # From selftest() to EOF, no non-comment line may RUN the script on the host path (sh/bash whose target is
  # "$0", $_psk_self, the host-copy variable, or any spelling of $DIR/conformance/ceremony-binding.sh), except
  # the class-free modes: the --changed load refusals (3), --print-scope-key (4) and the universal-glob
  # load refusals that re-enter --selftest (2). Those exempt runs are COUNTED and PINNED, so a new one reds
  # too. The patterns spell the host-copy variable and every path with bracket classes, so the lock's own
  # lines never match themselves and no skip marker is needed.
  # LIMIT: this is a static lock on the NAMED spellings only. It does not see an alias under another name
  # (_me="$0"; sh "$_me"), a direct run ("$0" ... or exec "$0"), a flag before the path (sh -e "$0"), or
  # sourcing (. "$0"). HERM1 together with IN12b/IN22b is the behavioural backstop for those.
  _legs=$((_legs+1))   # HERM2
  _h2_pin=9
  _h2_bad="$(awk -v pin="$_h2_pin" \
    -v r='(^|[^A-Za-z0-9_])(sh|bash)[ 	]+"?([$][{]?(0|_psk_self|_s[e]lf)[}]?|[$][{]?DIR[}]?"?/conformance/ceremony-binding[.]sh)' \
    -v a='(^|[^A-Za-z0-9_])_s[e]lf([^A-Za-z0-9_]|$)' '
    /^selftest\(\) \{/ { on=1 }
    on && $0 !~ /^[ 	]*#/ && ($0 ~ r || $0 ~ a) {
      if (index($0,"--print-scope-key")>0 || index($0,"--changed")>0 || index($0,"--selftest")>0) ex++
      else print NR": "$0
    }
    END {
      if (!on) print "NO selftest() FOUND (the lock would be vacuous)"
      if (ex+0 != pin+0) print "EXEMPT HOST-COPY RUNS: found " ex+0 ", pinned " pin
    }
  ' "$DIR/conformance/ceremony-binding.sh")"
  if [ -z "$_h2_bad" ]; then
    echo "PASS HERM2: no selftest() line runs the host's copy except the $_h2_pin pinned class-free runs (the --changed and universal-glob load refusals, and --print-scope-key)"
  else
    echo "FAIL HERM2: the host's copy is run from selftest(): $_h2_bad"; _fails=$((_fails+1))
  fi
  # IN20 — the render: parent summary ahead of the fence even past the 8 KB cut; an unresolved P is visible.
  _ih_cpad=1; _mkinh "$_tmp/i20"
  _legs=$((_legs+1))   # IN20
  _o20="$( cd "$_tmp/i20" && run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" && _rc20=0 || _rc20=$?
  _l_sum="$(printf '%s\n' "$_o20" | grep -n -F 'kit-row SWAS-PARENT' | head -1 | cut -d: -f1)"
  _l_nop="$(printf '%s\n' "$_o20" | grep -n -F 'NO PARENT RECORD AT deadbeef1234' | head -1 | cut -d: -f1)"
  _l_fen="$(printf '%s\n' "$_o20" | grep -n -F -e '--- record ' | head -1 | cut -d: -f1)"
  if [ "$_rc20" = 0 ] && [ -n "$_l_sum" ] && [ -n "$_l_nop" ] && [ -n "$_l_fen" ] \
     && [ "$_l_sum" -lt "$_l_nop" ] && [ "$_l_nop" -lt "$_l_fen" ] \
     && printf '%s\n' "$_o20" | grep -qF 'truncated at 8 KB' \
     && printf '%s\n' "$_o20" | grep -qF 'approved-by Fixture Human' \
     && printf '%s\n' "$_o20" | grep -qF 'go-by owner (Fixture)' \
     && printf '%s\n' "$_o20" | grep -qF -e 'unresolved commit'; then
    echo "PASS IN20: --render prints the resolved parent's summary, then NO PARENT RECORD AT <P>, ahead of the fence, and announces the 8 KB cut"
  else
    echo "FAIL IN20: render order/content wrong (rc=$_rc20 sum=$_l_sum nop=$_l_nop fence=$_l_fen): $(printf '%s\n' "$_o20" | head -30)"
    _fails=$((_fails+1))
  fi
  _legs=$((_legs+1))   # IN20b
  _mkinh "$_tmp/i20b"
  _o20b="$( cd "$_tmp/i20b" && run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" || true
  if printf '%s\n' "$_o20b" | grep -qF -e '--- inherited parent '; then
    echo "PASS IN20b: --render reproduces the full parent record directly after its child"
  else
    echo "FAIL IN20b: the full parent record is not rendered: $_o20b"; _fails=$((_fails+1))
  fi
  # IN20c (M5): more than 2 KB of RESOLVED parent lines. The block's own bound cuts, ANNOUNCES the cut, and the
  # unresolved tail is the first thing to go.
  _ih_many=20; _ih_cbad=1; _mkinh "$_tmp/i20c"
  _legs=$((_legs+1))   # IN20c
  _o20c="$( cd "$_tmp/i20c" && run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" || true
  if printf '%s\n' "$_o20c" | grep -qF 'inherited-parents block truncated at 2 KB' \
     && printf '%s\n' "$_o20c" | grep -qF 'kit-row SWAS-PARENT' \
     && ! printf '%s\n' "$_o20c" | grep -qF 'NO PARENT RECORD AT deadbeef1234'; then
    echo "PASS IN20c: past 2 KB of resolved parent lines the cut is announced and the unresolved tail dropped first"
  else
    echo "FAIL IN20c: expected an announced 2 KB cut, resolved lines kept and the unresolved line cut: $(printf '%s\n' "$_o20c" | head -20)"
    _fails=$((_fails+1))
  fi

  # ── SWAS-323 cells: a note is a LIST of records (C1 C2 L4 D1 D2 D3 P1, the parent-pick fallback, the legacy-parent key).
  # Load-bearing mutants: the splitter cells (D1 D2 D3 L4) and P1 carry theirs IN the cell (a sed over the splitter block, or over a copy of
  # the sibling file). C1 and C2 name theirs and are proven in a second clone with the Edit tool (see the report): C1 = the collect loop and
  # _cb_unit_load read the WHOLE note as one record (n forced to 1, body = the note); C2 = _matches_scope run over the whole note.
  _rec323() {   # <approved-sha> <gate> <scope> [<header line>] -> one record, the shape `record` writes
    printf '%s\n' "${4:-record: promotion GO (approve->execute->log)}" "approved-sha: $1" "approved-by: Fixture Human [committer]" \
      "gate: $2" "scope: $3" "change-class: control-plane" "basis: docs/architecture/d-design.md"
  }
  _m323() {   # <leg> <dir> <rc> <needle> <desc> [run_ceremony_binding args…]
    _legs=$((_legs+1)); _ml="$1"; _md="$2"; _mrc="$3"; _mn="$4"; _mde="$5"; shift 5
    _mo="$( cd "$_md" && run_ceremony_binding "$_tmp/changed-cp" "$@" 2>&1 )" && _mr=0 || _mr=$?
    case "$_mr:$_mo" in
      "$_mrc":*"$_mn"*) echo "PASS $_ml: $_mde" ;;
      *) echo "FAIL $_ml: $_mde — want rc $_mrc naming '$_mn', got rc=$_mr: $_mo"; _fails=$((_fails+1)) ;;
    esac
  }
  # C1: two GO records for two scopes on ONE commit; each scope binds, in CI mode and in --pre-push mode.
  _mkfix "$_tmp/m1" design "docs/architecture/d-design.md" real
  _a323="$(git -C "$_tmp/m1" rev-parse HEAD)"
  { _rec323 "$_a323" design PR-1; printf '\n'; _rec323 "$_a323" design branch/b2-pp; } > "$_tmp/m1.note"
  git -C "$_tmp/m1" notes --ref=promotions add -f -F "$_tmp/m1.note" HEAD
  _m323 C1a "$_tmp/m1" 0 "(record 1 of 2)" "the first of two records on one commit binds its scope" --scope PR-1
  _m323 C1b "$_tmp/m1" 0 "(record 2 of 2)" "the second record binds its own (branch) key" --scope PR-2 --head-branch b2-pp
  git -C "$_tmp/m1" checkout -q -b b2-pp
  _m323 C1c "$_tmp/m1" 0 "(record 2 of 2)" "--pre-push binds the second record by the branch key" --pre-push
  # C2: cross-record isolation. X = gate design, scope branch/x; Y = gate merge, scope PR-9. PR-9 alone must WAIT: Y's scope never combines with X's gate.
  _mkfix "$_tmp/m2" design "docs/architecture/d-design.md" real
  _a323="$(git -C "$_tmp/m2" rev-parse HEAD)"
  { _rec323 "$_a323" design branch/x; printf '\n'; _rec323 "$_a323" merge PR-9; } > "$_tmp/m2.note"
  git -C "$_tmp/m2" notes --ref=promotions add -f -F "$_tmp/m2.note" HEAD
  _m323 C2 "$_tmp/m2" 1 "NONE is scoped to this change" "a merge record's scope never combines with another record's design gate" --scope PR-9
  # L4: a land-typed record carrying gate: design satisfies nothing, and its lines are not folded into the GO record above it.
  _mkfix "$_tmp/m3" design "docs/architecture/d-design.md" real
  _a323="$(git -C "$_tmp/m3" rev-parse HEAD)"
  { _rec323 "$_a323" design PR-1; printf '\n'; _rec323 "$_a323" design PR-7 "land: promotion LAND (approve->execute->log)"; } > "$_tmp/m3.note"
  git -C "$_tmp/m3" notes --ref=promotions add -f -F "$_tmp/m3.note" HEAD
  _m323 L4a "$_tmp/m3" 1 "NONE is scoped to this change" "a land record with gate: design binds nothing" --scope PR-7
  _m323 L4b "$_tmp/m3" 0 "(record 1 of 2)" "the GO record above a land record still binds" --scope PR-1
  _legs=$((_legs+1))
  _o4="$( cd "$_tmp/m3" && run_ceremony_binding '' --render --scope PR-1 2>/dev/null )" || true
  case "$_o4" in
    *"scope: PR-7"*) echo "FAIL L4c: the land record's lines were folded into the rendered GO record"; _fails=$((_fails+1)) ;;
    *"(1 of 2)"*) echo "PASS L4c: the render shows the GO record alone, labelled (1 of 2)" ;;
    *) echo "FAIL L4c: the render did not label the record: $_o4"; _fails=$((_fails+1)) ;;
  esac
  # D1 D2 D3: a defective note holds no record, so it binds nothing (rc 1, as if there were no note at all).
  for _d323 in D1 D2 D3; do
    _mkfix "$_tmp/m$_d323" design "docs/architecture/d-design.md" real
    _a323="$(git -C "$_tmp/m$_d323" rev-parse HEAD)"
    case "$_d323" in
      D1) _rec323 "$_a323" design PR-1 | sed 1d ;;
      D2) { _rec323 "$_a323" design PR-1; printf '%s\n' 'this line is not a field'; } ;;
      D3) { _rec323 "$_a323" design PR-1; printf '%s\n' 'scope: PR-2'; } ;;
    esac > "$_tmp/m$_d323.note"
    git -C "$_tmp/m$_d323" notes --ref=promotions add -f -F "$_tmp/m$_d323.note" HEAD
    _m323 "$_d323" "$_tmp/m$_d323" 2 "is DEFECTIVE" "a defective note ($_d323) that names this scope is an rc-2 anomaly, never a pass or a wait" --scope PR-1
    _m323 "$_d323-other" "$_tmp/m$_d323" 1 "no '--gate design' record was found" "the same defective note binds nothing for another scope (rc 1: no record)" --scope PR-3
  done
  # S6: more than 64 records make the note defective (a volume bound on the splitter's work), end to end and at the splitter.
  _legs=$((_legs+1))
  _i65=0; : > "$_tmp/big.note"
  while [ "$_i65" -lt 65 ]; do
    _i65=$((_i65 + 1)); { _rec323 "$_a323" design "branch/big$_i65"; printf '\n'; } >> "$_tmp/big.note"
  done
  if [ "$(kit_note_records n < "$_tmp/big.note")" = 0 ] && [ "$(kit_note_records bad < "$_tmp/big.note")" = 1 ] \
     && [ "$(head -n 512 "$_tmp/big.note" | kit_note_records n)" = 64 ]; then
    echo "PASS S6: 65 records make the note defective; 64 are accepted"
  else
    echo "FAIL S6: the 64-record bound is not enforced"; _fails=$((_fails+1))
  fi
  # D3b: each record's bytes, and so their sha256, are exactly what `record` composed (the separator blank lines are not part of a record).
  _legs=$((_legs+1))
  _a323="$(git -C "$_tmp/m1" rev-parse HEAD)"
  if [ "$(kit_note_records body 2 < "$_tmp/m1.note")" = "$(_rec323 "$_a323" design branch/b2-pp)" ] \
     && [ "$(kit_note_records n < "$_tmp/m1.note")" = 2 ]; then
    echo "PASS D3b: record 2 of 2 is byte-exact to what was composed (no separator lines)"
  else
    echo "FAIL D3b: the split record differs from the composed bytes"; _fails=$((_fails+1))
  fi
  # The splitter's own mutants, in-cell: the block is extracted, sed-mutated, sourced over the original, judged, and the original restored.
  _blk323() { sed -n '/^# BEGIN kit_note_records$/,/^# END kit_note_records$/p' "$DIR/conformance/ceremony-binding.sh"; }
  _blk323 > "$_tmp/sp.orig"
  _sp_ok() { [ "$(printf 'record: promotion GO x\ngate: design\n\nrecord: promotion GO y\ngate: merge\n' | kit_note_records n)" = 2 ]; }
  _sp_d1() { [ "$(printf 'stray: x\nrecord: promotion GO x\ngate: design\n' | kit_note_records n)" = 0 ]; }
  _sp_d2() { [ "$(printf 'record: promotion GO x\ngate: design\nnot a field\n' | kit_note_records n)" = 0 ]; }
  _sp_d3() { [ "$(printf 'record: promotion GO x\nscope: a\nscope: b\n' | kit_note_records n)" = 0 ]; }
  _sp_l4() { [ "$(printf 'record: promotion GO x\ngate: design\n\nland: promotion LAND x\ngate: design\n' | kit_note_records n)" = 2 ]; }
  _sp323() {   # <leg> <predicate> <sed|-> <desc>
    _legs=$((_legs+1)); cp "$_tmp/sp.orig" "$_tmp/sp.cur"
    if [ "$3" != - ]; then
      sed "$3" "$_tmp/sp.orig" > "$_tmp/sp.cur"
      if cmp -s "$_tmp/sp.orig" "$_tmp/sp.cur"; then echo "FAIL $1: the mutant changed nothing (it no longer matches the splitter)"; _fails=$((_fails+1)); return 0; fi
    fi
    # shellcheck disable=SC1090,SC1091 # the extracted splitter block, sourced over the original and restored below
    . "$_tmp/sp.cur"
    if "$2"; then _spr=0; else _spr=1; fi
    # shellcheck disable=SC1090,SC1091
    . "$_tmp/sp.orig"
    if [ "$3" = - ]; then
      if [ "$_spr" = 0 ]; then echo "PASS $1: $4"; else echo "FAIL $1: $4"; _fails=$((_fails+1)); fi
    elif [ "$_spr" = 1 ]; then echo "PASS $1: $4 (the mutant is killed)"
    else echo "FAIL $1: $4 — the mutant SURVIVED"; _fails=$((_fails+1)); fi
  }
  _sp323 SP-live _sp_ok - "the splitter reads two records"
  _sp323 D1-split _sp_d1 - "a first line that is not a header makes the note hold no record"
  _sp323 D1-mut _sp_d1 '/NR == 1/ s/bad = 1/bad = 0/; /if (hdr(/ s/bad = 1/bad = 0/' "D1: the first-line rule"
  _sp323 D2-split _sp_d2 - "a line that is not key: value makes the note hold no record"
  _sp323 D2-mut _sp_d2 '/!~/ s/bad = 1/bad = 0/' "D2: the key: value rule"
  _sp323 D3-split _sp_d3 - "a repeated key makes the note hold no record"
  _sp323 D3-mut _sp_d3 '/in seen/ s/bad = 1/bad = 0/' "D3: the repeated-key rule"
  _sp323 L4-split _sp_l4 - "a land: header starts its own record"
  _sp323 L4-mut _sp_l4 '/function hdr/ s/(record|land): promotion/record: promotion/' "L4: the generic header rule"
  # P1: the splitter block is byte-identical in both files (cksum); the mutant edits one copy.
  _p1blk() { sed -n '/^# BEGIN kit_note_records$/,/^# END kit_note_records$/p' "$1" | cksum; }
  _p1v="$DIR/scripts/promotion-verify.sh"
  _legs=$((_legs+1))
  if [ -f "$_p1v" ] && [ "$(_p1blk "$DIR/conformance/ceremony-binding.sh")" = "$(_p1blk "$_p1v")" ] \
     && [ "$(_p1blk "$_p1v")" != "$(printf '' | cksum)" ]; then
    echo "PASS P1: the splitter block is byte-identical in promotion-verify.sh and ceremony-binding.sh"
  else
    echo "FAIL P1: the two splitter blocks differ (or one is missing)"; _fails=$((_fails+1))
  fi
  _legs=$((_legs+1))
  if [ -f "$_p1v" ]; then
    sed 's/NF == 0 { next }/NF == 1 { next }/' "$_p1v" > "$_tmp/p1.mut"
    if [ "$(_p1blk "$_tmp/p1.mut")" != "$(_p1blk "$DIR/conformance/ceremony-binding.sh")" ]; then
      echo "PASS P1m: editing one copy of the splitter makes the parity check differ (the mutant is killed)"
    else
      echo "FAIL P1m: the mutant copy still matched"; _fails=$((_fails+1))
    fi
  else
    echo "FAIL P1m: $_p1v is missing"; _fails=$((_fails+1))
  fi
  # D3b at the splitter: a record's bytes carry no separator blank line (so the record's sha256 is what `record` composed); the mutant keeps them.
  _sp_d3b() { [ "$(printf 'record: promotion GO x\ngate: design\n\nrecord: promotion GO y\ngate: merge\n' | kit_note_records body 1 | cksum)" = "$(printf 'record: promotion GO x\ngate: design\n' | cksum)" ]; }
  _sp323 D3b-split _sp_d3b - "record 1's bytes end at its last field line (no separator kept)"
  _sp323 D3b-mut _sp_d3b 's/NF == 0 { next }/NF == 0 { if (n > 0) bod[n] = bod[n] "\\n"; next }/' "D3b: the separator rule"
  # C1 / C2 in-cell mutants: the cell's property must hold on the fixture's OWN copy of this script (the production entry, through its own
  # authority copy) and must FAIL on a sed-mutated copy that still RUNS (a verdict from this script is printed). Run through the fixture's
  # copy, never the host's (HERM2).
  _mut323() {   # <leg> <fixture> <sed> <want rc> <needle> <desc> [args…]
    _legs=$((_legs+1)); _mg="$1"; _mfx="$2"; _msd="$3"; _mwr="$4"; _mwn="$5"; _mde="$6"; shift 6
    if ! _inh_authority "$_mfx"; then echo "FAIL $_mg: the authority copy into the fixture failed"; _fails=$((_fails+1)); return 0; fi
    _mo="$( cd "$_mfx" && sh "$_mfx/conformance/ceremony-binding.sh" "$@" 2>&1 )" && _mr=0 || _mr=$?
    cp "$_mfx/conformance/ceremony-binding.sh" "$_tmp/cb.orig"
    sed "$_msd" "$_tmp/cb.orig" > "$_mfx/conformance/ceremony-binding.sh"
    if cmp -s "$_tmp/cb.orig" "$_mfx/conformance/ceremony-binding.sh"; then
      echo "FAIL $_mg: the mutant changed nothing (it no longer matches this script)"; _fails=$((_fails+1)); cp "$_tmp/cb.orig" "$_mfx/conformance/ceremony-binding.sh"; return 0
    fi
    _mo2="$( cd "$_mfx" && sh "$_mfx/conformance/ceremony-binding.sh" "$@" 2>&1 )" && _mr2=0 || _mr2=$?
    cp "$_tmp/cb.orig" "$_mfx/conformance/ceremony-binding.sh"
    case "$_mr:$_mo" in
      "$_mwr":*"$_mwn"*) ;;
      *) echo "FAIL $_mg: $_mde — the property does not hold on the real copy: rc=$_mr: $_mo"; _fails=$((_fails+1)); return 0 ;;
    esac
    case "$_mo2" in
      *ceremony-binding*) ;;
      *) echo "FAIL $_mg: the mutant copy did not run to a verdict (a crashed copy would pass as killed): $_mo2"; _fails=$((_fails+1)); return 0 ;;
    esac
    case "$_mr2:$_mo2" in
      "$_mwr":*"$_mwn"*) echo "FAIL $_mg: $_mde — the mutant SURVIVED"; _fails=$((_fails+1)) ;;
      *) echo "PASS $_mg: $_mde (holds; the mutant is killed: rc=$_mr2)" ;;
    esac
  }
  # The subprocess fixtures: main = base; feat = the design commit (the approved one: it touches the artifact and is not in main) then a
  # conformance/x.sh head, so the production entry derives control-plane from the fixture's own diff.
  _mk323p() {   # <dir> <gate1> <scope1> <gate2> <scope2> -> two records on the design commit
    mkdir -p "$1"
    ( cd "$1" || exit 1
      git init -q 2>/dev/null; git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
      git config user.email fixture@example.invalid; git config user.name Fixture; git config commit.gpgsign false
      printf 'fixture repo\n' > README.md; git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
      git checkout -q -b feat; _ih_doc docs/architecture/d-design.md; git add -A 2>/dev/null; git commit -q -m design >/dev/null 2>&1
      _pa="$(git rev-parse HEAD)"
      mkdir -p conformance; printf '#!/bin/sh\necho x\n' > conformance/x.sh; git add -A 2>/dev/null; git commit -q -m head >/dev/null 2>&1
      { _rec323 "$_pa" "$2" "$3"; printf '\n'; _rec323 "$_pa" "$4" "$5"; } > .note323
      git notes --ref=promotions add -f -F .note323 "$_pa" )
  }
  _mk323p "$_tmp/mp1" design PR-1 design branch/feat
  _mk323p "$_tmp/mp2" design branch/x merge PR-9
  _mut323 C1m "$_tmp/mp1" 's/kit_note_records body "\$_ri")"/kit_note_records body 1)"/' 0 "(record 2 of 2)" \
    "C1: the second record binds its own key (the mutant reads record 1 for every index)" --scope PR-2 --head-branch feat
  _mut323 C2m "$_tmp/mp2" 's/_body="\$(printf .%s\\n. "\$_note" | kit_note_records body "\$_ri")"/_body="$_note"/;s/_body="\$(printf .%s\\n. "\$_un" | kit_note_records body "\$_ri")"/_body="$_un"/' 1 "NONE is scoped to this change" \
    "C2: a merge record's scope never combines with another record's design gate (the mutant judges the whole note)" --scope PR-9
  # SWAS-1026 legP2m: restore-old-remedy-gate. The fixture's notes ref is deleted (the legG10 idiom), so the pre-push gate is WAITING (rc 1)
  # and prints the remedy; the mutant puts the forced '+refs/notes/*' glob back on the built fetch line and the cell's needle must go.
  _mk323p "$_tmp/mpP2m" design PR-1 design branch/x
  ( cd "$_tmp/mpP2m" && git update-ref -d refs/notes/promotions 2>/dev/null || true )
  _mut323 legP2m "$_tmp/mpP2m" 's#fetch origin refs/notes/%s:refs/notes/%s#fetch origin +refs/notes/*:refs/notes/*#' 1 'fetch origin refs/notes/promotions:refs/notes/promotions' \
    "SWAS-1026: the WAITING text names the single-ref fetch, not the forced glob (the mutant restores the old remedy)" --pre-push
  # ── SWAS-1473 errata E1/E2 cells CE1-CE4: an errata GO is judged as an errata GO, never as a DEFECTIVE design record.
  # Each fixture's design commit tracks docs/architecture/d-design.md, d-errata.md and z-errata.md (z has NO sibling z-design.md).
  # The note holds the errata record FIRST (so the design record is record 2 and the cells do not depend on a lucky order).
  _mkce() {   # <dir> <errata basis> <1 = also a design record | 0 = errata only>
    mkdir -p "$1"
    ( cd "$1" || exit 1
      git init -q 2>/dev/null; git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
      git config user.email fixture@example.invalid; git config user.name Fixture; git config commit.gpgsign false
      printf 'fixture repo\n' > README.md; git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
      git checkout -q -b feat
      _ih_doc docs/architecture/d-design.md; _ih_doc docs/architecture/d-errata.md; _ih_doc docs/architecture/z-errata.md
      git add -A 2>/dev/null; git commit -q -m design >/dev/null 2>&1
      _pa="$(git rev-parse HEAD)"
      mkdir -p conformance; printf '#!/bin/sh\necho x\n' > conformance/x.sh; git add -A 2>/dev/null; git commit -q -m head >/dev/null 2>&1
      _rec323 "$_pa" design PR-1 | sed "s#^basis: .*#basis: $2#" > .note323
      if [ "$3" = 1 ]; then { printf '\n'; _rec323 "$_pa" design PR-1; } >> .note323; fi
      git notes --ref=promotions add -f -F .note323 "$_pa" )
  }
  _cece() {   # <leg> <fixture> <want rc> <needle> <must-not-contain | -> <desc>
    _legs=$((_legs+1)); _cel="$1"; _ced="$2"; _cerc="$3"; _cen="$4"; _cea="$5"; _cede="$6"
    if ! _inh_authority "$_ced"; then echo "FAIL $_cel: the authority copy into the fixture failed"; _fails=$((_fails+1)); return 0; fi
    _ceo="$( cd "$_ced" && sh "$_ced/conformance/ceremony-binding.sh" --scope PR-1 --head-branch feat 2>&1 )" && _cer=0 || _cer=$?
    case "$_cer:$_ceo" in
      "$_cerc":*"$_cen"*) ;;
      *) echo "FAIL $_cel: $_cede — want rc $_cerc naming '$_cen', got rc=$_cer: $_ceo"; _fails=$((_fails+1)); return 0 ;;
    esac
    if [ "$_cea" != - ]; then
      case "$_ceo" in
        *"$_cea"*) echo "FAIL $_cel: $_cede — the output must not contain '$_cea': $_ceo"; _fails=$((_fails+1)); return 0 ;;
      esac
    fi
    echo "PASS $_cel: $_cede"
  }
  _mkce "$_tmp/ce1" docs/architecture/d-errata.md 1
  _mkce "$_tmp/ce2" docs/architecture/d-errata.md 0
  _mkce "$_tmp/ce3" docs/architecture/z-errata.md 0
  _cece CE1 "$_tmp/ce1" 0 "0 defective, 1 errata GO(s)" DEFECTIVE "a design GO beside an errata GO passes and the survivor line counts the errata GO, with no defect named"
  _cece CE1b "$_tmp/ce1" 0 "is an ERRATA GO" DEFECTIVE "the errata GO is named as an errata GO in the verdict"
  _cece CE2 "$_tmp/ce2" 2 "are all errata GOs" DEFECTIVE "an errata GO alone cannot pass the design gate: rc 2, 'all errata GOs', no DEFECTIVE"
  _cece CE3 "$_tmp/ce3" 2 "is DEFECTIVE (gate: design)" - "an errata-looking basis whose sibling design is not tracked stays a DEFECTIVE design record"
  _mut323 CE1m "$_tmp/ce1" 's/if _cb_errata_basis/if false \&\& _cb_errata_basis/' 0 "is an ERRATA GO" \
    "MUT-CB-ERRATA: the errata GO is named as one (the mutant removes the classifier call)" --scope PR-1 --head-branch feat
  # CE4: the classifier's accepted set, called in-process on a tiny tracked tree (only x-design.md is tracked; the sibling must be tracked).
  mkdir -p "$_tmp/ce4/docs/architecture"
  ( cd "$_tmp/ce4" || exit 1
    git init -q 2>/dev/null; git config user.email fixture@example.invalid; git config user.name Fixture; git config commit.gpgsign false
    printf 'x\n' > docs/architecture/x-design.md; git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1 )
  # Each row also runs promotion-verify.sh's own _pv_basis_role (its text extracted from the kit's script, never a copy) and demands it print
  # errata:<basis> exactly when _cb_errata_basis returns 0, and design otherwise. A missing file, a missing function or an empty extract is a FAIL.
  _ce4() {   # <basis> <want: 0 errata | 1 not> [<CB_DESIGN_GLOB for this row only>]
    _legs=$((_legs+1))
    _body="record: promotion GO (approve->execute->log)
gate: design
basis: $1"
    _ce4pv="$DIR/scripts/promotion-verify.sh"
    _ce4fn=""
    if [ -f "$_ce4pv" ]; then _ce4fn="$(sed -n '/^_pv_basis_role() {$/,/^}$/p' "$_ce4pv" 2>/dev/null)" || _ce4fn=""; fi
    if [ -z "$_ce4fn" ]; then
      echo "FAIL CE4: basis '$1' — _pv_basis_role could not be extracted from $_ce4pv (no skip)"; _fails=$((_fails+1)); return 0
    fi
    if ( cd "$_tmp/ce4" && TGT='' && _cb_contrib=0 && CB_DESIGN_GLOB="${3:-$CB_DESIGN_GLOB}" && _cb_errata_basis ); then _ce4r=0; else _ce4r=1; fi
    _ce4role="$( cd "$_tmp/ce4" && CB_DESIGN_GLOB="${3:-$CB_DESIGN_GLOB}" && eval "$_ce4fn" && _pv_basis_role design "$1" )" || _ce4role="(failed)"
    if [ "$_ce4r" = 0 ]; then _ce4wr="errata:$1"; else _ce4wr=design; fi
    if [ "$_ce4r" = "$2" ] && [ "$_ce4role" = "$_ce4wr" ]; then echo "PASS CE4: basis '$1' classifies as want=$2 (0 = errata GO, 1 = not), and _pv_basis_role agrees ($_ce4role)"
    else echo "FAIL CE4: basis '$1' classified $_ce4r, want $2 (0 = errata GO, 1 = not); _pv_basis_role said '$_ce4role', want '$_ce4wr'"; _fails=$((_fails+1)); fi
  }
  _ce4 docs/architecture/x-errata.md 0
  _ce4 docs/architecture/x-errata-2.md 0
  _ce4 docs/architecture/x-errata-a.md 1
  _ce4 docs/architecture/x-errata-.md 1
  _ce4 docs/architecture/x-design.md 1
  _ce4 0123abc:docs/architecture/x-errata.md 1
  _ce4 ../docs/architecture/x-errata.md 1
  _ce4 /docs/architecture/x-errata.md 1
  _ce4 'docs/architecture/*-errata.md' 1
  _ce4 'docs/architecture/x-errata-?.md' 1
  _ce4 'docs/architecture/[x]-errata.md' 1
  _ce4 docs/architecture/x-errata.md 1 'docs/architecture/*.md'
  # S4: two design records at P that both satisfy the child's basis, go-by and token are ambiguous and bind nothing; two that differ in token
  # bind by the token the child quotes.
  _mkinh "$_tmp/i324"
  ( cd "$_tmp/i324" || exit 1
    _p="$(cat .P)"; git notes --ref=promotions show "$_p" > .pn
    { cat .pn; printf '\n'; sed 's/^recorded-at: .*/recorded-at: 2026-10-24T17:00:00Z/; s/^scope: .*/scope: branch\/parent-y/' .pn; } > .pn2
    git notes --ref=promotions add -f -F .pn2 "$_p" )
  _inh_neg IN324 "$_tmp/i324" "$_cp" "more than one design record at" "two design records at P both satisfy the quote: nothing binds"
  _mkinh "$_tmp/i325"
  ( cd "$_tmp/i325" || exit 1
    _p="$(cat .P)"; git notes --ref=promotions show "$_p" > .pn
    { sed 's/^approval-token: .*/approval-token: "another GO"/' .pn; printf '\n'; cat .pn; } > .pn2
    git notes --ref=promotions add -f -F .pn2 "$_p" )
  _inh_pos IN325 "$_tmp/i325" "$_cp" "INHERITED" "two design records at P differing in token: the one whose token the child quotes binds (not the first)"
  # IN326 (L1's end state, design 5 L1): a merge GO recorded on the design commit P sits beside P's design record, in either order, and an
  # inherited child at P still binds: the pick finds the design record by its gate, basis, go-by and token, never by position.
  for _o326 in design-first merge-first; do
    _mkinh "$_tmp/i326$_o326"
    ( cd "$_tmp/i326$_o326" || exit 1
      _p="$(cat .P)"; git notes --ref=promotions show "$_p" > .pn
      sed 's/^gate: design$/gate: release-candidate/; s/^scope: .*/scope: PR #5/' .pn > .pm
      if [ "$_o326" = design-first ]; then { cat .pn; printf '\n'; cat .pm; } > .pn2; else { cat .pm; printf '\n'; cat .pn; } > .pn2; fi
      git notes --ref=promotions add -f -F .pn2 "$_p" )
    _inh_pos "IN326-$_o326" "$_tmp/i326$_o326" "$_cp" "INHERITED" "a merge GO beside P's design record ($_o326): the inherited child at P still binds"
  done
  # IN323: the parent pick's fallback never binds. P holds a MERGE record (right basis) first and a DESIGN record with ANOTHER basis second:
  # no record qualifies, the first GO record is judged, and it is not a design GO, so the inherited child refuses.
  _ih_pbasis='docs/architecture/other-design.md'; _mkinh "$_tmp/i323"
  ( cd "$_tmp/i323" || exit 1
    _p="$(cat .P)"; git notes --ref=promotions show "$_p" > .pn
    { sed 's/^gate: design$/gate: merge/; s#^basis: .*#basis: docs/architecture/d-design.md#' .pn; printf '\n'; cat .pn; } > .pn2
    git notes --ref=promotions add -f -F .pn2 "$_p" )
  _inh_neg IN323 "$_tmp/i323" "$_cp" "no design GO record at" "a parent whose only design record has another basis does not bind, whatever merge record sits beside it"
  # IN22c: a legacy entry matches on sha, kit-row AND scope together.
  CB_LEGACY_PARENTS="$(cat "$_tmp/i21/.P")  kit-row SWAS-PARENT  scope branch/another"
  _inh_neg IN22c "$_tmp/i21" "$_cp" "not a legacy record" "the right sha with another scope is not a legacy parent"
  CB_LEGACY_PARENTS=''

  # ── SWAS-1355 (T4) cells: the gate learns the comment-mode design GO (committed-path arm ONLY; the contributor arm is untouched, PE1).
  # Design I7 + PE2: the approver label list (here and in the inherited parent's identity check) gains the EXACT literal
  # "authenticated: github-comment"; a go-by label is exactly [self-asserted] or [authenticated: github-comment], the latter only with the
  # comment note shape (`go-act: comment` AND an `approval-token` of forge-comment:<id>); `go-act: inherited` on a bare-path basis is DEFECTIVE.
  # Each cell differs from a passing one in ONE respect, and every negative asserts its specific refusal text. The contributor arm's verdict is
  # pinned unchanged by the CBP4B cells below (they run the same hash-form fixtures as before this block).
  # CB-LABEL-COMMENT — a bare-path design GO carrying the comment shape and the comment label passes, and the verdict names the approver.
  _cb1355_fix "$_tmp/cbc1" "authenticated: github-comment" "authenticated: github-comment" "forge-comment:123" "go-act: comment" "go-pr: 7"
  _inh_pos CB-LABEL-COMMENT "$_tmp/cbc1" "$_cp" "DESIGN GATE recorded" "a comment-mode record ([authenticated: github-comment], go-act: comment, forge-comment:<id>) passes the design gate"
  _inh_has CB-LABEL-COMMENT-verdict "$_tmp/cbc1" "$_cp" "Approved by: fixture-owner [authenticated: github-comment]" "the verdict names the approver and the comment label"
  # CB-LABEL-NONSENSE — the literal is EXACT: near misses stay refused ("authenticated:" is not a wildcard). These pass on today's code and
  # must keep passing; CBM-WILDCARD below is the mutant they (with the in-cell run) must kill.
  _cb1355_fix "$_tmp/cbn" committer - "GO the design"
  for _cbn_l in "authenticated: gitlab-comment" "authenticated: github-commentary" "authenticated: github-comment " "Authenticated: github-comment" "github-comment"; do
    _cb1355_note "$_tmp/cbn" "$_cbn_l" - "GO the design"
    _inh_neg CB-LABEL-NONSENSE "$_tmp/cbn" "$_cp" "unrecognised assurance label" "the near-miss approver label [$_cbn_l] is refused"
  done
  _ih_plabel="authenticated: gitlab-comment"; _mkinh "$_tmp/cbn2"
  _inh_neg CB-LABEL-NONSENSE-IP "$_tmp/cbn2" "$_cp" "parent assurance label" "an inherited parent labelled [authenticated: gitlab-comment] is refused (the parent's own label list is exact too)"
  # CB-IP-GN — a comment-mode parent is judged BY LOGIN. (a) the full comment shape binds: the parent's approver and go-by carry the comment label,
  # its token is forge-comment:<id>, its note carries go-act: comment and go-pr; the child quotes go-by and token and carries go-act: inherited.
  _ih_pby=fixture-owner; _ih_plabel="authenticated: github-comment"; _ih_pgoby="fixture-owner [authenticated: github-comment]"; _ih_ptok="forge-comment:123"
  _mkinh "$_tmp/cbg1"
  _cb1355_append "$_tmp/cbg1" "$(cat "$_tmp/cbg1/.P")" "go-act: comment" "go-pr: 7"
  _cb1355_append "$_tmp/cbg1" HEAD~1 "go-act: inherited"
  _inh_pos CB-IP-GN "$_tmp/cbg1" "$_cp" "INHERITED" "a comment-mode parent (login fixture-owner, label stripped) binds the inherited child"
  # (b) the label is stripped BEFORE the forge test: a comment-mode go-by naming a forge login is no human GO-giver (the approver is a person, so
  # only the go-by compare can refuse it).
  _ih_pby=fixture-owner; _ih_plabel="authenticated: github-comment"; _ih_pgoby="GitHub [authenticated: github-comment]"; _ih_ptok="forge-comment:123"
  _mkinh "$_tmp/cbg2"
  _cb1355_append "$_tmp/cbg2" "$(cat "$_tmp/cbg2/.P")" "go-act: comment" "go-pr: 7"
  _cb1355_append "$_tmp/cbg2" HEAD~1 "go-act: inherited"
  _inh_neg CB-IP-GN "$_tmp/cbg2" "$_cp" "no human GO-giver" "a comment-mode parent whose go-by login is GitHub is judged by the login, not the labelled string"
  # CB-GOBY-LABEL — the go-by label allow-list: exactly [self-asserted] and [authenticated: github-comment] (the latter only in the comment shape).
  # The parent's approver stays a valid [committer] so only the go-by differs from the passing IN1 shape.
  _ih_pgoby="fixture-owner [signed: gpg]"; _mkinh "$_tmp/cbl1"
  _inh_neg CB-GOBY-LABEL "$_tmp/cbl1" "$_cp" "go-by label" "a parent go-by labelled [signed: gpg] is DEFECTIVE"
  _ih_pgoby="fixture-owner [authenticated: github-review]"; _mkinh "$_tmp/cbl2"
  _inh_neg CB-GOBY-LABEL "$_tmp/cbl2" "$_cp" "go-by label" "a parent go-by labelled [authenticated: github-review] is DEFECTIVE"
  _ih_pgoby="fixture-owner [authenticated: github-comment]"; _mkinh "$_tmp/cbl3"
  _inh_neg CB-GOBY-LABEL "$_tmp/cbl3" "$_cp" "go-by label" "the comment label on a typed record (no go-act: comment, a typed token) is DEFECTIVE"
  _ih_pgoby="fixture-owner [authenticated: github-comment]"; _mkinh "$_tmp/cbl4"
  _cb1355_append "$_tmp/cbl4" "$(cat "$_tmp/cbl4/.P")" "go-act: comment" "go-pr: 7"
  _inh_neg CB-GOBY-LABEL "$_tmp/cbl4" "$_cp" "go-by label" "the comment label with go-act: comment but a typed token (not forge-comment:<id>) is DEFECTIVE"
  _ih_pgoby="fixture-owner [authenticated: github-comment]"; _ih_ptok="forge-comment:123"; _mkinh "$_tmp/cbl5"
  _inh_neg CB-GOBY-LABEL "$_tmp/cbl5" "$_cp" "go-by label" "the comment label with a forge-comment:<id> token but no go-act: comment line is DEFECTIVE"
  # CB-INH-BAREPATH — `go-act: inherited` is the child's marker and only means something on a <P>:<path> basis: on a bare path it is DEFECTIVE.
  # The control rewrites the SAME fixture without the line and must pass, so the refusal is the line's and nothing else's.
  _cb1355_fix "$_tmp/cbi1" committer - "GO the design" "go-act: inherited"
  _expect_fail CB-INH-BAREPATH "$_tmp/cbi1" "go-act" "a bare-path design GO carrying go-act: inherited is DEFECTIVE"
  _cb1355_note "$_tmp/cbi1" committer - "GO the design"
  _inh_pos CB-INH-BAREPATH-ctl "$_tmp/cbi1" "$_cp" "DESIGN GATE recorded" "the same record without the go-act line passes (the fixture is otherwise valid)"
  # CBM-WILDCARD — the mutant that widens the exact literal to `"authenticated: "*`. Two in-cell mutants, one per label list, each applied to a
  # fixture copy of this script (never the host's, HERM2) and killed by the near-miss label [authenticated: gitlab-comment] passing instead of
  # refusing. They need the literal to exist in both lists (they report "the mutant changed nothing" until it does).
  _mk323p "$_tmp/cbm1" design PR-1 design PR-9
  ( cd "$_tmp/cbm1" || exit 1
    git notes --ref=promotions show "$(git rev-parse HEAD~1)" | sed 's/\[committer\]/[authenticated: gitlab-comment]/' > .note1355
    git notes --ref=promotions add -f -F .note1355 "$(git rev-parse HEAD~1)" )
  _mut323 CBM-WILDCARD "$_tmp/cbm1" '/^check_design_record() {/,/^}/ s/"authenticated: github-comment")/"authenticated: "*)/;/^check_design_record() {/,/^}/ s/"authenticated: github-comment"|/"authenticated: "*|/' \
    2 "unrecognised assurance label" "the design gate's label list names the comment label exactly (the mutant widens it to every authenticated: label)" --scope PR-1
  _ih_plabel="authenticated: gitlab-comment"; _mkinh "$_tmp/cbm2"
  _mut323 CBM-WILDCARD-IP "$_tmp/cbm2" '/^_ip_parent_identity() {/,/^}/ s/"authenticated: github-comment")/"authenticated: "*)/;/^_ip_parent_identity() {/,/^}/ s/"authenticated: github-comment"|/"authenticated: "*|/' \
    2 "assurance label" "the inherited parent's label list names the comment label exactly (the mutant widens it to every authenticated: label)" --scope PR-1

  # ── SWAS-1375 item 4 (T3) cells: the DESIGN_GO_ACT dial at merge time. Under origin's `comment`, a bare-path design GO (and the parent of an
  # inherited child) must be comment-shaped. The dial is read from refs/remotes/origin/<default branch> only: never the environment, never the
  # head's own tree when that ref exists. _mkdial puts the dial on that ref (a child of main), and the feat head carries none unless a cell adds
  # one. Each cell differs from a passing one in ONE respect and asserts rc AND text (a refusal token, the NOTE, or the absence of either).
  _dx_dir=''; _dx_env=''
  # CB-DIAL-TYPED — a typed record under `comment` is DEFECTIVE: rc 2, the token, the fix, and no NOTE (the dial WAS read from origin's tip).
  _mkdial "$_tmp/dx1" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx1" PR-1 typed
  _inh_neg CB-DIAL-TYPED "$_tmp/dx1" "$_cp" "DESIGN-GO-DIAL-TYPED" "a typed bare-path design GO under origin's DESIGN_GO_ACT=comment is refused"
  _inh_has CB-DIAL-TYPED-fix "$_tmp/dx1" "$_cp" "GO design <sha>" "the refusal names the fix: the owner posts the GO on the PR"
  _inh_hasnot CB-DIAL-TYPED-read "$_tmp/dx1" "$_cp" "the DESIGN_GO_ACT dial was not read" "the dial was read from origin's tip, so no NOTE"
  # CB-DIAL-COMMENT — the comment shape passes under `comment`, with no dial token in the verdict.
  _mkdial "$_tmp/dx2" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx2" PR-1 comment
  _inh_pos CB-DIAL-COMMENT "$_tmp/dx2" "$_cp" "DESIGN GATE recorded" "a comment-shaped record under DESIGN_GO_ACT=comment passes"
  _inh_hasnot CB-DIAL-COMMENT-clean "$_tmp/dx2" "$_cp" "DESIGN-GO-DIAL" "a passing comment record carries no dial refusal"
  # CB-DIAL-NONE — no dial line, `typed`, or an unrecognised value all read typed: a typed record passes (the ref exists, so no NOTE).
  _mkdial "$_tmp/dx3" -; _dial_note "$_tmp/dx3" PR-1 typed
  _inh_pos CB-DIAL-NONE "$_tmp/dx3" "$_cp" "DESIGN GATE recorded" "origin's tip with no .kit/dials.conf reads typed: a typed record passes"
  _inh_hasnot CB-DIAL-NONE-read "$_tmp/dx3" "$_cp" "the DESIGN_GO_ACT dial was not read" "an absent dial FILE on a present ref is not the no-ref NOTE"
  _mkdial "$_tmp/dx3t" 'DESIGN_GO_ACT=typed'; _dial_note "$_tmp/dx3t" PR-1 typed
  _inh_pos CB-DIAL-NONE-typed "$_tmp/dx3t" "$_cp" "DESIGN GATE recorded" "DESIGN_GO_ACT=typed on origin: a typed record passes"
  _mkdial "$_tmp/dx3u" 'DESIGN_GO_ACT=banana'; _dial_note "$_tmp/dx3u" PR-1 typed
  _inh_pos CB-DIAL-NONE-unknown "$_tmp/dx3u" "$_cp" "DESIGN GATE recorded" "an unrecognised DESIGN_GO_ACT value reads typed: a typed record passes"
  # CB-DIAL-B7 — a typed record beside a comment record under `comment`: the typed one is DEFECTIVE, the comment one survives (adjudicate-all).
  _mkdial "$_tmp/dx4" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx4" PR-1 typed comment
  _inh_pos CB-DIAL-B7 "$_tmp/dx4" "$_cp" "2 matching record(s), 1 defective" "a typed sibling cannot shadow a valid comment record (B7): rc 0, one defective of two"
  # CB-DIAL-IH-PARENT — the picked parent gets the same test (E1 Q1): a typed parent under `comment` refuses the inherited child.
  _mkinh "$_tmp/dx5"; ( cd "$_tmp/dx5" && _dial_attach 'DESIGN_GO_ACT=comment' main )
  _inh_neg CB-DIAL-IH-PARENT "$_tmp/dx5" "$_cp" "DESIGN-GO-DIAL-TYPED" "an inherited child whose parent is typed is refused under DESIGN_GO_ACT=comment"
  _inh_has CB-DIAL-IH-PARENT-named "$_tmp/dx5" "$_cp" "the inherited parent record" "the refusal names the parent, not the child"
  # CB-DIAL-IH-OK — a comment-shaped parent under `comment` binds the child (the child's own go-act: inherited stays exempt). The setup is CB-IP-GN's.
  _ih_pby=fixture-owner; _ih_plabel="authenticated: github-comment"; _ih_pgoby="fixture-owner [authenticated: github-comment]"; _ih_ptok="forge-comment:123"
  _mkinh "$_tmp/dx6"
  _cb1355_append "$_tmp/dx6" "$(cat "$_tmp/dx6/.P")" "go-act: comment" "go-pr: 7"
  _cb1355_append "$_tmp/dx6" HEAD~1 "go-act: inherited"
  ( cd "$_tmp/dx6" && _dial_attach 'DESIGN_GO_ACT=comment' main )
  _inh_pos CB-DIAL-IH-OK "$_tmp/dx6" "$_cp" "INHERITED" "a comment-shaped parent under DESIGN_GO_ACT=comment binds the inherited child"
  _inh_hasnot CB-DIAL-IH-OK-read "$_tmp/dx6" "$_cp" "the DESIGN_GO_ACT dial was not read" "the dial was read from origin's tip (the attach worked), so the pass is not the unset path"
  # CB-DIAL-SYMLINK — origin's dial file is a symlink: the dial cannot be read, so ANY design record is refused (UNREADABLE, never fail-open).
  _mkdial "$_tmp/dx7" x main symlink; _dial_note "$_tmp/dx7" PR-1 typed
  _inh_neg CB-DIAL-SYMLINK "$_tmp/dx7" "$_cp" "DESIGN-GO-DIAL-UNREADABLE" "a symlinked .kit/dials.conf on origin refuses a typed record"
  _mkdial "$_tmp/dx7c" x main symlink; _dial_note "$_tmp/dx7c" PR-1 comment
  _inh_neg CB-DIAL-SYMLINK-comment "$_tmp/dx7c" "$_cp" "DESIGN-GO-DIAL-UNREADABLE" "a symlinked dial refuses a comment record too (any record)"
  # CB-DIAL-SYMLINK-dir — origin's .kit ITSELF is a symlink (a 120000 entry at .kit): the path-through lookup finds nothing, and that must not read as absent.
  _mkdial "$_tmp/dx7d" x main kitdir; _dial_note "$_tmp/dx7d" PR-1 typed
  _inh_neg CB-DIAL-SYMLINK-dir "$_tmp/dx7d" "$_cp" "DESIGN-GO-DIAL-UNREADABLE" "a symlinked .kit directory on origin refuses a typed record (never read as an absent dial)"
  # CB-DIAL-HEADONLY — a `comment` dial that exists ONLY in the head's tree does not count when origin's ref is present (a PR cannot arm or disarm it).
  _mkdial "$_tmp/dx8" -; _dial_head "$_tmp/dx8" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx8" PR-1 typed
  _inh_pos CB-DIAL-HEADONLY "$_tmp/dx8" "$_cp" "DESIGN GATE recorded" "the head's own dial is not read while origin's ref exists: a typed record passes"
  _inh_hasnot CB-DIAL-HEADONLY-clean "$_tmp/dx8" "$_cp" "DESIGN-GO-DIAL" "and no dial refusal appears"
  # CB-DIAL-ENV — the environment's DESIGN_GO_ACT is never read.
  _mkdial "$_tmp/dx9" -; _dial_note "$_tmp/dx9" PR-1 typed
  _dx_env=comment; _dial_run "$_tmp/dx9" "$_cp" --scope PR-1; _dx_env=''
  _dial_chk CB-DIAL-ENV 0 "DESIGN GATE recorded" "DESIGN_GO_ACT=comment in the environment, no dial file: a typed record passes"
  _dial_not CB-DIAL-ENV-clean "DESIGN-GO-DIAL" "the environment value produced no dial refusal"
  # CB-DIAL-NOREF — no refs/remotes/origin/<b> and no dial in HEAD: say so (the NOTE) and read typed.
  _mkdial "$_tmp/dx10" - NOREF; _dial_note "$_tmp/dx10" PR-1 typed
  _inh_pos CB-DIAL-NOREF "$_tmp/dx10" "$_cp" "the DESIGN_GO_ACT dial was not read" "no origin ref: the verdict carries the NOTE and rc stays 0"
  _inh_pos CB-DIAL-NOREF-ok "$_tmp/dx10" "$_cp" "DESIGN GATE recorded" "a typed record passes when nothing says comment"
  # CB-DIAL-NOREF-HEAD — no origin ref, but HEAD's committed dial says `comment`: the fallback can only ADD a refusal.
  _mkdial "$_tmp/dx11" - NOREF; _dial_head "$_tmp/dx11" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx11" PR-1 typed
  _inh_neg CB-DIAL-NOREF-HEAD "$_tmp/dx11" "$_cp" "DESIGN-GO-DIAL-TYPED" "no origin ref and a committed comment dial in HEAD: a typed record is refused"
  _inh_has CB-DIAL-NOREF-HEAD-note "$_tmp/dx11" "$_cp" "the DESIGN_GO_ACT dial was not read" "and the NOTE is printed"
  # CB-DIAL-TRUNK — --trunk names the default branch for the dial: a comment dial on origin/trunk binds only when --trunk trunk is given.
  _mkdial "$_tmp/dx12" 'DESIGN_GO_ACT=comment' trunk; _dial_note "$_tmp/dx12" PR-1 typed
  _dial_run "$_tmp/dx12" "$_cp" --scope PR-1 --trunk trunk
  _dial_chk CB-DIAL-TRUNK 2 "DESIGN-GO-DIAL-TYPED" "--trunk trunk reads origin/trunk's dial: a typed record is refused"
  _dial_run "$_tmp/dx12" "$_cp" --scope PR-1
  _dial_chk CB-DIAL-TRUNK-ctl 0 "(no refs/remotes/origin/main)" "without --trunk the ladder reads origin/main (absent here): the NOTE names it and the record passes"
  # CB-DIAL-SYMREF — no --trunk: the refs/remotes/origin/HEAD symref names the branch (here `trunk`, which carries the comment dial; origin/main does not exist).
  _mkdial "$_tmp/dx16" 'DESIGN_GO_ACT=comment' trunk; _dial_note "$_tmp/dx16" PR-1 typed
  ( cd "$_tmp/dx16" && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk ) >/dev/null 2>&1
  _dial_run "$_tmp/dx16" "$_cp" --scope PR-1
  _dial_chk CB-DIAL-SYMREF 2 "DESIGN-GO-DIAL-TYPED" "the origin/HEAD symref names the default branch: a typed record is refused with no --trunk"
  # CB-DIAL-TRUNK-bad — a --trunk outside the charset is NOT swapped for main: origin/main carries a comment dial, yet the run says it read no dial.
  _mkdial "$_tmp/dx17" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx17" PR-1 typed
  _dial_run "$_tmp/dx17" "$_cp" --scope PR-1 --trunk 'a+b'
  _dial_chk CB-DIAL-TRUNK-bad 0 "the DESIGN_GO_ACT dial was not read (an invalid --trunk)" "a malformed --trunk reads no origin ref (it never falls back to main) and says so"
  _dial_not CB-DIAL-TRUNK-bad-main "DESIGN-GO-DIAL" "origin/main's comment dial was not read for a malformed --trunk"
  # CB-DIAL-TRUNK-bad-head — the same malformed --trunk, but HEAD's committed dial says comment: the no-ref route can only ADD a refusal.
  _mkdial "$_tmp/dx18" -; _dial_head "$_tmp/dx18" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx18" PR-1 typed
  _dial_run "$_tmp/dx18" "$_cp" --scope PR-1 --trunk 'a+b'
  _dial_chk CB-DIAL-TRUNK-bad-head 2 "DESIGN-GO-DIAL-TYPED" "a malformed --trunk reads HEAD's committed dial: a comment dial there refuses a typed record"
  # CB-DIAL-GOV — the governance arm is untouched: a typed governance record passes under `comment`.
  _mkgov "$_tmp/dx13" conforming; ( cd "$_tmp/dx13" && _dial_attach 'DESIGN_GO_ACT=comment' main )
  _dx_dir="$_tmp/dx13"; _dial_run "$_tmp/dx13" "$_tmp/changed-cp" --scope PR-1; _dx_dir=''
  _dial_chk CB-DIAL-GOV 0 "GOVERNANCE GATE recorded" "a gate: governance record is not subject to the design dial"
  _dial_not CB-DIAL-GOV-read "the DESIGN_GO_ACT dial was not read" "the dial was read from origin's tip (the attach worked), so the pass is not the unset path"
  # CB-DIAL-PREPUSH — --pre-push shares every leg (the ref is rewritable locally there, so it is an early warning only): the twin of TYPED, and of COMMENT.
  _mkdial "$_tmp/dx14" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx14" branch/feat typed
  _dial_run "$_tmp/dx14" "$_cp" --pre-push
  _dial_chk CB-DIAL-PREPUSH 2 "DESIGN-GO-DIAL-TYPED" "--pre-push refuses a typed record under DESIGN_GO_ACT=comment"
  _mkdial "$_tmp/dx15" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dx15" branch/feat comment
  _dial_run "$_tmp/dx15" "$_cp" --pre-push
  _dial_chk CB-DIAL-PREPUSH-ok 0 "DESIGN GATE recorded" "--pre-push passes the comment shape under DESIGN_GO_ACT=comment"
  # CB-DIAL-PARITY — the reader restated here (the BEGIN/END dial-reader block) and promotion-verify's pv_rel_blob + pv_dial_rest answer alike on seven trees (the seventh, kitlink, makes .kit itself a symlink).
  # Both are cut out by sed and run in a subshell over the same repo (pv's $ROOT is pointed at the tree; cb's _cbg is too).
  _pqx_cb="$_tmp/pqx-cb.sh"; _pqx_pv="$_tmp/pqx-pv.sh"
  sed -n '/^# BEGIN dial-reader$/,/^# END dial-reader$/p' "$DIR/conformance/ceremony-binding.sh" > "$_pqx_cb"
  sed -n '/^pv_rel_blob() {$/,/^}$/p;/^pv_dial_rest() {$/,/^}$/p' "$DIR/scripts/promotion-verify.sh" | sed 's/\$ROOT/$_pqx_root/g' > "$_pqx_pv"
  _legs=$((_legs+1))
  if [ -s "$_pqx_cb" ] && [ -s "$_pqx_pv" ] && grep -q '^cb_dial_blob()' "$_pqx_cb" && grep -q '^cb_dial_rest()' "$_pqx_cb" \
     && grep -q '^pv_rel_blob()' "$_pqx_pv" && grep -q '^pv_dial_rest()' "$_pqx_pv"; then
    echo "PASS CB-DIAL-PARITY-blocks: both readers were cut out (two functions each), so the parity legs read real code"
  else
    echo "FAIL CB-DIAL-PARITY-blocks: a reader block is missing or empty (the parity legs would be vacuous)"; _fails=$((_fails+1))
  fi
  for _pqx_e in 'absent=1:' 'comment=0:comment' 'typed=0:typed' 'quoted=0:comment' 'lastwins=0:typed' 'symlink=2:' 'kitlink=2:'; do
    _pqx_k="${_pqx_e%%=*}"; _pqx_want="${_pqx_e#*=}"
    _pqx_tree "$_tmp/pqx-$_pqx_k" "$_pqx_k"
    _legs=$((_legs+1))
    _pqx_a="$(_pqx_read "$_tmp/pqx-$_pqx_k" cb)"; _pqx_b="$(_pqx_read "$_tmp/pqx-$_pqx_k" pv)"
    if [ "$_pqx_a" = "$_pqx_b" ] && [ "$_pqx_a" = "$_pqx_want" ]; then
      echo "PASS CB-DIAL-PARITY-$_pqx_k: both readers answer rc:value '$_pqx_a'"
    else
      echo "FAIL CB-DIAL-PARITY-$_pqx_k: cb='$_pqx_a' pv='$_pqx_b' want='$_pqx_want'"; _fails=$((_fails+1))
    fi
  done
  # CB-DIAL-SHAPE — cb_design_typed called in-process on bodies the cells above cannot isolate: both callers run _cb_goby_check first, which already
  # refuses a labelled record that lacks go-act: comment or a forge-comment:<digits> token, so only these legs hold the go-act test, the prefix test and
  # the digits test inside cb_design_typed. rc 1 = comment shape (not typed); rc 0 = typed.
  _dts() {   # <leg> <want rc> <desc> <body>
    _dts_rc=0; cb_design_typed "$4" || _dts_rc=$?
    _legs=$((_legs+1))
    if [ "$_dts_rc" -eq "$2" ]; then echo "PASS $1: $3 -> rc $2"; else echo "FAIL $1: $3 — want rc $2, got rc $_dts_rc"; _fails=$((_fails+1)); fi
  }
  _dts_gb='go-by: fixture-owner [authenticated: github-comment]'
  _dts CB-DIAL-SHAPE-full 1 "go-act: comment, forge-comment:123 and the comment label is the comment shape" \
    "$(printf '%s\n' 'go-act: comment' 'approval-token: "forge-comment:123"' "$_dts_gb")"
  _dts CB-DIAL-SHAPE-noact 0 "the label and the token without go-act: comment is typed" \
    "$(printf '%s\n' 'approval-token: "forge-comment:123"' "$_dts_gb")"
  _dts CB-DIAL-SHAPE-nodigits 0 "go-act and the label with forge-comment:12a (not all digits) is typed" \
    "$(printf '%s\n' 'go-act: comment' 'approval-token: "forge-comment:12a"' "$_dts_gb")"
  _dts CB-DIAL-SHAPE-noprefix 0 "go-act and the label with an all-digit token that lacks the forge-comment: prefix is typed" \
    "$(printf '%s\n' 'go-act: comment' 'approval-token: "123"' "$_dts_gb")"
  _dts CB-DIAL-SHAPE-nolabel 0 "go-act and the token without the comment go-by label is typed" \
    "$(printf '%s\n' 'go-act: comment' 'approval-token: "forge-comment:123"' 'go-by: fixture-owner [self-asserted]')"
  # The four hand mutants (each on a fixture copy of this script, never the host's: HERM2). Each is killed by the named cell's fixture: the real copy
  # holds the cell's verdict, the mutant copy loses it.
  # CBM-DIAL-TYPED — drop the TYPED refusal (the typed-record test never fires): CB-DIAL-TYPED's fixture passes instead of refusing.
  _mkdial "$_tmp/dxm1" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dxm1" PR-1 typed
  _mut323 CBM-DIAL-TYPED "$_tmp/dxm1" '/^_cb_dial_check() {/,/^}/ s/if cb_design_typed "\$1"; then/if false; then/' \
    2 "DESIGN-GO-DIAL-TYPED" "the dial refuses a typed record under comment (the mutant drops the typed test)" --scope PR-1
  # CBM-DIAL-PARENT — drop the parent's dial test: CB-DIAL-IH-PARENT's fixture binds instead of refusing.
  _mkinh "$_tmp/dxm2"; ( cd "$_tmp/dxm2" && _dial_attach 'DESIGN_GO_ACT=comment' main )
  _mut323 CBM-DIAL-PARENT "$_tmp/dxm2" '/^_ip_parent_identity() {/,/^}/ s/if ! _cb_dial_check "\$_ip_pb" "the inherited parent record"; then/if false; then/' \
    2 "DESIGN-GO-DIAL-TYPED" "the inherited parent gets the dial test (the mutant drops it)" --scope PR-1
  # CBM-DIAL-HEADFIRST — read HEAD's tree where origin's tip belongs: CB-DIAL-HEADONLY's fixture (a comment dial in HEAD only) is refused instead of passing.
  _mkdial "$_tmp/dxm3" -; _dial_head "$_tmp/dxm3" 'DESIGN_GO_ACT=comment'; _dial_note "$_tmp/dxm3" PR-1 typed
  _mut323 CBM-DIAL-HEADFIRST "$_tmp/dxm3" '/^cb_dial_read() {/,/^}/ s#cb_dial_blob "\$_cd_tip" #cb_dial_blob HEAD #' \
    0 "DESIGN GATE recorded" "the dial comes from origin's tip, not HEAD's tree (the mutant reads HEAD first)" --scope PR-1
  # CBM-DIAL-ENV — read the environment's DESIGN_GO_ACT: CB-DIAL-ENV's fixture is refused instead of passing. The variable is exported around the call.
  _mkdial "$_tmp/dxm4" -; _dial_note "$_tmp/dxm4" PR-1 typed
  DESIGN_GO_ACT=comment; export DESIGN_GO_ACT
  _mut323 CBM-DIAL-ENV "$_tmp/dxm4" '/^cb_dial_read() {/,/^}/ s/1) CB_DIAL=.unset. ;;/1) CB_DIAL="${DESIGN_GO_ACT:-unset}" ;;/' \
    0 "DESIGN GATE recorded" "the environment's DESIGN_GO_ACT is never read (the mutant reads it)" --scope PR-1
  unset DESIGN_GO_ACT

  # ── SWAS-1264 cells: containment_base reads FULL refs, never a short name a tag could shadow. They call
  # the function in-process (no subprocess, so HERM2 is untouched) on a plain fixture: main at A, a remote-
  # tracking ref origin/main at A, a feat head F; the "ahead" shape moves local main to M (child of A) and
  # branches feat from M, so local and remote-tracking bases differ and the ladder ORDER is observable.
  _mk1264() {   # <dir> <flat|ahead> -> the repo, left on branch feat
    mkdir -p "$1"
    ( cd "$1" || exit 1
      git init -q; git symbolic-ref HEAD refs/heads/main
      git config user.email fixture@example.invalid; git config user.name Fixture
      git config commit.gpgsign false; git config tag.gpgsign false
      printf 'a\n' > f; git add -A; git commit -q -m a
      git update-ref refs/remotes/origin/main HEAD
      if [ "$2" = ahead ]; then printf 'm\n' > f; git add -A; git commit -q -m m; fi
      git checkout -q -b feat; printf 'f\n' > f; git add -A; git commit -q -m f ) >/dev/null 2>&1
  }
  _cbq1264() {   # <dir> <head sha> <base ref> -> the base containment_base prints, or <none> on its disclosed skip
    ( cd "$1" && _cb_base_ref="$3" && containment_base "$2" ) 2>/dev/null || printf '<none>'
  }
  # CB1264-TAG — a tag named like the base branch, pointing at another commit, must not move the base.
  # Kills: removing the show-ref check (M10). The bare-candidate and origin/* pass-through mutants are
  # neutralized by show-ref (a bare name is never refs/-prefixed, so it fails the exact-ref check); CB1264-SPELL
  # and CB1264-LOCAL kill their replacing forms, not this leg.
  # The second half: a name that exists ONLY as a tag resolves to nothing (the disclosed skip, never a base).
  _legs=$((_legs+1))   # CB1264-TAG
  _mk1264 "$_tmp/cbt" flat
  _cbt_a="$(git -C "$_tmp/cbt" rev-parse refs/heads/main)"; _cbt_f="$(git -C "$_tmp/cbt" rev-parse HEAD)"
  # The decoys are planted with update-ref (a plain ref write, never `git tag ... || true`), so a failed plant
  # cannot pass silently: each is read back below.
  git -C "$_tmp/cbt" update-ref refs/tags/main "$_cbt_f"
  git -C "$_tmp/cbt" update-ref refs/tags/only-tag "$_cbt_f"
  _cbt_tagbad=""
  [ "$(git -C "$_tmp/cbt" rev-parse refs/tags/main 2>/dev/null)" = "$_cbt_f" ] || _cbt_tagbad="$_cbt_tagbad main"
  [ "$(git -C "$_tmp/cbt" rev-parse refs/tags/only-tag 2>/dev/null)" = "$_cbt_f" ] || _cbt_tagbad="$_cbt_tagbad only-tag"
  _cbt_o="$(_cbq1264 "$_tmp/cbt" "$_cbt_f" main)"; _cbt_n="$(_cbq1264 "$_tmp/cbt" "$_cbt_f" only-tag)"
  # CI shape: no local main (the checkout is detached or on the PR head), feat stays checked out, and tags
  # named main, origin/main and refs/heads/main all sit at F. refs/heads/main is absent, so the old bare
  # lookup would fall through to refs/tags/refs/heads/main; the exact-ref check must not.
  git -C "$_tmp/cbt" update-ref -d refs/heads/main
  for _cbt_t in main origin/main refs/heads/main; do
    git -C "$_tmp/cbt" update-ref "refs/tags/$_cbt_t" "$_cbt_f"
    [ "$(git -C "$_tmp/cbt" rev-parse "refs/tags/$_cbt_t" 2>/dev/null)" = "$_cbt_f" ] || _cbt_tagbad="$_cbt_tagbad $_cbt_t"
  done
  _cbt_c1="$(_cbq1264 "$_tmp/cbt" "$_cbt_f" main)"; _cbt_c2="$(_cbq1264 "$_tmp/cbt" "$_cbt_f" origin/main)"
  if [ "$_cbt_a" != "$_cbt_f" ] && [ "$_cbt_o" = "$_cbt_a" ] && [ "$_cbt_n" = '<none>' ] \
     && [ -z "$_cbt_tagbad" ] && [ "$_cbt_c1" = "$_cbt_a" ] && [ "$_cbt_c2" = "$_cbt_a" ]; then
    echo "PASS CB1264-TAG: a tag named like the base branch does not move the base (also with no local main and tags main, origin/main, refs/heads/main); a tag-only name resolves to nothing"
  else
    echo "FAIL CB1264-TAG: want base $_cbt_a for 'main' (tag at $_cbt_f), <none> for a tag-only name, and $_cbt_a for 'main' and 'origin/main' with no local main; got '$_cbt_o', '$_cbt_n', '$_cbt_c1', '$_cbt_c2' (tags not planted:$_cbt_tagbad)"
    _fails=$((_fails+1))
  fi
  # CB1264-FALLBACK — E2: a forge branch literally named origin/rel exists only as refs/remotes/origin/origin/rel
  # (no refs/remotes/origin/rel). The base `origin/rel` must still resolve, through the trailing candidate.
  _legs=$((_legs+1))   # CB1264-FALLBACK
  _mk1264 "$_tmp/cbf" flat
  _cbf_a="$(git -C "$_tmp/cbf" rev-parse refs/heads/main)"; _cbf_f="$(git -C "$_tmp/cbf" rev-parse HEAD)"
  git -C "$_tmp/cbf" update-ref refs/remotes/origin/origin/rel "$_cbf_a"
  _cbf_o="$(_cbq1264 "$_tmp/cbf" "$_cbf_f" origin/rel)"
  # (a) a branch literally named refs/heads/rel exists only as refs/remotes/origin/refs/heads/rel (no local
  # refs/heads/rel); (b) a branch named by 40 lowercase hex that is no object exists only as
  # refs/remotes/origin/<hex>. Each value must still resolve, through its trailing candidate.
  _cbf_hex=1264126412641264126412641264126412641264
  git -C "$_tmp/cbf" update-ref refs/remotes/origin/refs/heads/rel "$_cbf_a"
  git -C "$_tmp/cbf" update-ref "refs/remotes/origin/$_cbf_hex" "$_cbf_a"
  _cbf_r="$(_cbq1264 "$_tmp/cbf" "$_cbf_f" refs/heads/rel)"
  _cbf_x="$(_cbq1264 "$_tmp/cbf" "$_cbf_f" "$_cbf_hex")"
  if [ "$_cbf_a" != "$_cbf_f" ] && [ "$_cbf_o" = "$_cbf_a" ] && [ "$_cbf_r" = "$_cbf_a" ] && [ "$_cbf_x" = "$_cbf_a" ]; then
    echo "PASS CB1264-FALLBACK: a branch named origin/rel, refs/heads/rel or a 40-hex name (only the refs/remotes/origin/... form exists) resolves through the trailing candidate"
  else
    echo "FAIL CB1264-FALLBACK: want base $_cbf_a for 'origin/rel' (only refs/remotes/origin/origin/rel), 'refs/heads/rel' (only refs/remotes/origin/refs/heads/rel) and the 40-hex name (only refs/remotes/origin/<hex>), got '$_cbf_o', '$_cbf_r', '$_cbf_x'"
    _fails=$((_fails+1))
  fi
  # CB1264-SPELL — the spellings the ladder keeps all give the same base; the narrowed ones give none.
  _legs=$((_legs+1))   # CB1264-SPELL
  _mk1264 "$_tmp/cbs" flat
  _cbs_a="$(git -C "$_tmp/cbs" rev-parse refs/heads/main)"; _cbs_f="$(git -C "$_tmp/cbs" rev-parse HEAD)"
  _cbs_bad=""
  for _cbs_s in main refs/heads/main refs/remotes/origin/main origin/main "$_cbs_a"; do
    _cbs_o="$(_cbq1264 "$_tmp/cbs" "$_cbs_f" "$_cbs_s")"
    [ "$_cbs_o" = "$_cbs_a" ] || _cbs_bad="$_cbs_bad [$_cbs_s -> $_cbs_o]"
  done
  _cbs_ab="$(printf '%s' "$_cbs_a" | cut -c1-12)"
  for _cbs_s in "$_cbs_ab" HEAD; do
    _cbs_o="$(_cbq1264 "$_tmp/cbs" "$_cbs_f" "$_cbs_s")"
    [ "$_cbs_o" = '<none>' ] || _cbs_bad="$_cbs_bad [narrowed $_cbs_s -> $_cbs_o]"
  done
  if [ -z "$_cbs_bad" ]; then
    echo "PASS CB1264-SPELL: main, refs/heads/main, refs/remotes/origin/main, origin/main and the 40-hex sha give one base; an abbreviated sha and HEAD give none"
  else
    echo "FAIL CB1264-SPELL: want base $_cbs_a for every kept spelling and <none> for every narrowed one, got:$_cbs_bad"
    _fails=$((_fails+1))
  fi
  # CB1264-LOCAL — local main AHEAD of origin/main: a bare `main` takes the LOCAL base (M), while origin/main
  # takes the remote-tracking one (A). Swapping the candidate order, or dropping the origin/ mapping, reds it.
  _legs=$((_legs+1))   # CB1264-LOCAL
  _mk1264 "$_tmp/cbl" ahead
  _cbl_a="$(git -C "$_tmp/cbl" rev-parse refs/remotes/origin/main)"; _cbl_m="$(git -C "$_tmp/cbl" rev-parse refs/heads/main)"
  _cbl_f="$(git -C "$_tmp/cbl" rev-parse HEAD)"
  _cbl_l="$(_cbq1264 "$_tmp/cbl" "$_cbl_f" main)"; _cbl_r="$(_cbq1264 "$_tmp/cbl" "$_cbl_f" origin/main)"
  if [ "$_cbl_a" != "$_cbl_m" ] && [ "$_cbl_l" = "$_cbl_m" ] && [ "$_cbl_r" = "$_cbl_a" ]; then
    echo "PASS CB1264-LOCAL: a bare 'main' takes the local branch (ahead of origin/main); 'origin/main' takes the remote-tracking ref"
  else
    echo "FAIL CB1264-LOCAL: want local $_cbl_m for 'main' and remote $_cbl_a for 'origin/main', got '$_cbl_l' and '$_cbl_r'"
    _fails=$((_fails+1))
  fi

  # ── SWAS-1292 (P4a-1) cells: `--target`. In-process, with the mode and the write remote STUBBED through the
  # lib's two plain script-variable seams (KIT_MODE_FN, KIT_REMOTE_FN; never the environment). The kit side is
  # this checkout ($DIR, the real class authority); the graded side is a fixture repo, and the cell runs from a
  # DIFFERENT cwd, so a git call left bare would read the wrong repository. Fixtures live under $_tmp (mktemp).
  if ! command -v kit_gate_mode >/dev/null 2>&1; then
    # shellcheck disable=SC1091 # resolved at runtime from $DIR
    . "$DIR/scripts/kit-mode-lib.sh"
  fi
  _cbt_stub_mode() {   # <tgt> <remote> -> the stubbed kit_mode answer; every call is logged
    printf '%s|%s\n' "$1" "$2" >> "$_tmp/cbt-mode-calls"
    printf '%s\n' "$_cbt_ans"
    _cbt_sr=0; kit_mode_status "$_cbt_ans" || _cbt_sr=$?
    return "$_cbt_sr"
  }
  _cbt_stub_remote() {   # <tgt> -> the stubbed write remote, or a recovery line and rc 3
    if [ "${_cbt_rrc:-0}" -ne 0 ]; then echo "stub-recovery: name the write remote origin" >&2; return "$_cbt_rrc"; fi
    printf '%s\n' "$_cbt_rem"
  }
  # SWAS-1297 (P4b-1): the push URL and the home are stubbed through the lib's other two seams, so the records dir of a fixture is
  # <fixture>-home/.sparkwright/repos/<key>/records and no run reads the real home. The URL follows the remote's name (origin: team/r,
  # upstream: upstream/r), so the key follows the remote the run was told to use.
  _cbt_stub_url() {   # <tgt> <remote>
    case "$2" in
      upstream) printf '%s\n' https://example.invalid/upstream/r.git ;;
      *) printf '%s\n' https://example.invalid/team/r.git ;;
    esac
  }
  _cbt_stub_home() { printf '%s\n' "${TGT}-home"; }
  KIT_MODE_FN=_cbt_stub_mode; KIT_REMOTE_FN=_cbt_stub_remote
  KIT_REMOTE_URL_FN=_cbt_stub_url; KIT_HOME_FN=_cbt_stub_home
  _cbt_ans="contributor definite"; _cbt_rem=origin; _cbt_rrc=0
  # SWAS-1270 (E3): the resolver seam. By default it answers the head (today's reading), so every other cell runs exactly as before; the R1C cells
  # set the P1 stub (the answer loop-state gives on a forge sync merge whose five legs hold) and put the default back.
  _cbt_decl_head() { printf '%s\n' "$1"; }
  _cbt_decl_p1() { _cbg rev-parse -q --verify "$1^1" 2>/dev/null || printf '%s\n' "$1"; }
  CB_DECL_FN=_cbt_decl_head
  _mkcbt() {   # <dir> <remote> <changed path> <record 1|0> -> main at the remote's tip, feat one commit ahead (design doc + the path)
    mkdir -p "$1"
    ( cd "$1" || exit 1
      git init -q; git symbolic-ref HEAD refs/heads/main
      git config user.email fixture@example.invalid; git config user.name Fixture
      git config commit.gpgsign false; git config diff.renames true
      printf 'base\n' > README.md; git add -A; git commit -q -m base
      git remote add origin https://example.invalid/team/r.git
      if [ "$2" != origin ]; then git remote add "$2" https://example.invalid/upstream/r.git; fi
      git update-ref "refs/remotes/$2/main" HEAD
      git symbolic-ref "refs/remotes/$2/HEAD" "refs/remotes/$2/main"
      git checkout -q -b feat
      _ih_doc docs/architecture/d-design.md
      mkdir -p "$(dirname "$3")"; printf 'change\n' > "$3"
      git add -A; git commit -q -m change
      if [ "$4" = 1 ]; then
        printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" "scope: PR-1" \
          "approved-by: Fixture Human [committer]" "approved-sha: $(git rev-parse HEAD)" \
          "change-class: control-plane" "basis: docs/architecture/d-design.md" \
          | git notes --ref=promotions add -f -F - HEAD
      fi ) >/dev/null 2>&1
  }
  _cbt_run() {   # <cwd> <args...> -> _cbt_out, _cbt_rc (the production entry, in-process)
    _cbt_cwd="$1"; shift
    _cbt_out="$( cd "$_cbt_cwd" && run_ceremony_binding '' "$@" 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  }
  _cbt_chk() {   # <leg> <rc> <needle> <desc>
    _legs=$((_legs+1))
    case "$_cbt_rc:$_cbt_out" in
      "$2":*"$3"*) echo "PASS $1: $4" ;;
      *) echo "FAIL $1: $4 — want rc $2 naming '$3', got rc=$_cbt_rc: $_cbt_out"; _fails=$((_fails+1)) ;;
    esac
  }
  _cbt_not() {   # <leg> <needle> <desc> — the last run's output must NOT carry the needle
    _legs=$((_legs+1))
    case "$_cbt_out" in
      *"$2"*) echo "FAIL $1: $3 — '$2' must not appear in: $_cbt_out"; _fails=$((_fails+1)) ;;
      *) echo "PASS $1: $3" ;;
    esac
  }
  # ── SWAS-1297 (P4b-1) fixtures: the contributor arm. A GO sits on an EMPTY ANCHOR commit ('chore: design approved for <Kit-Row>', one parent,
  # the parent's tree) and its basis is `sha256:<hex> design/<name>.md`; the design lives in <fixture>-home/.sparkwright/repos/<key>/records/design,
  # OUTSIDE the clone. Knobs are globals `_pb_*`, read with ${var-default} and cleared by _pb_reset after every fixture, so each cell changes ONE
  # respect: remote, trunk, path, scope, nonempty (a non-empty anchor), rowhead / rowrec (the Kit-Row of the head / of the record), edit and
  # edit_err (the design / erratum edited AFTER its hash was taken), errata, norec (no records dir), basis (a literal basis), nobase (no
  # remote-tracking refs), basehead (the base already holds the head), symlink (the design is a symlink), old=merge|squash (a historic anchor),
  # child (an inherited GO) with phash / pown / pforge (the parent names another hash / is the child's own anchor / was committed by the forge),
  # nogo (no record) and detach (a detached HEAD). The design bytes are fixed, so every fixture's design hash is the same value.
  _pb_reset() {
    unset _pb_remote _pb_trunk _pb_path _pb_scope _pb_nonempty _pb_rowhead _pb_rowrec _pb_edit _pb_edit_err _pb_errata _pb_norec _pb_basis \
          _pb_nobase _pb_basehead _pb_symlink _pb_old _pb_child _pb_phash _pb_pown _pb_pforge _pb_nogo _pb_detach _pb_errline _pb_errmany \
          _pb_stub _pb_pnonempty _pb_mainahead _pb_gov _pb_atrail _pb_gatev
  }
  _pb_note() {   # <anchor> <scope> <kit-row> <basis> <token> [<extra line>] -> the GO record on the anchor, in the I3 shape
    { printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $1" \
        "approved-by: Fixture Human [committer]" "go-by: owner (Fixture) [self-asserted]" \
        "gate: ${_pb_gatev-design}" "rung: integration" "change-class: control-plane" "kit-row: $3" "scope: $2" \
        "approval-token: \"$5\"" "basis: $4" "recorded-at: 2026-12-06T10:00:00Z"
      if [ -n "${6-}" ]; then printf '%s\n' "$6"; fi
    } | git notes --ref=promotions add -f -F - "$1"
  }
  _pb_anchor() {   # <kit-row> [nonempty 1|0] -> one anchor commit with the Kit-Row trailer as the LAST paragraph (a non-empty one only for the N10 cell)
    if [ "${2-0}" = 1 ]; then printf 'x\n' > anchor.txt; git add -A; fi
    git commit -q --allow-empty -m "chore: design approved for $1" -m "Kit-Row: ${_pb_atrail-$1}"
  }
  _mkp4b() {   # <dir> -> the contributor fixture (knobs above); the design hash is left in _pb_lasthex, the erratum's in _pb_lastehex
    _pbd="$1"; _pbh="$1-home"; mkdir -p "$_pbd" "$_pbh/.src"
    _pbr="${_pb_remote-origin}"; _pbt="${_pb_trunk-main}"
    case "$_pbr" in upstream) _pbk=example.invalid/upstream/r ;; *) _pbk=example.invalid/team/r ;; esac
    _pbrec="$_pbh/.sparkwright/repos/$_pbk/records"
    _ih_doc "$_pbh/.src/d-design.md"
    if [ "${_pb_stub-0}" = 1 ]; then printf '%s\n' '# Design' '' 'TODO' > "$_pbh/.src/d-design.md"; fi   # a template stub: too few lines under the heading
    _pb_lasthex="$(kit_sha256 "$_pbh/.src/d-design.md")"
    _ih_doc "$_pbh/.src/e-erratum.md"; printf 'Erratum: the sizing changed.\n' >> "$_pbh/.src/e-erratum.md"
    _pb_lastehex="$(kit_sha256 "$_pbh/.src/e-erratum.md")"
    _pbem=""   # errmany=N: N distinct erratum files e1.md .. eN.md (same bytes) and the N-entry comma list that names them
    if [ -n "${_pb_errmany-}" ]; then
      _pbi=0
      while [ "$_pbi" -lt "$_pb_errmany" ]; do
        _pbi=$((_pbi + 1)); _pbem="${_pbem:+$_pbem,}sha256:$_pb_lastehex design/e$_pbi.md"
      done
    fi
    if [ "${_pb_norec-0}" != 1 ]; then
      if [ -n "${_pb_errmany-}" ]; then
        mkdir -p "$_pbrec/design"; _pbi=0
        while [ "$_pbi" -lt "$_pb_errmany" ]; do _pbi=$((_pbi + 1)); cp "$_pbh/.src/e-erratum.md" "$_pbrec/design/e$_pbi.md"; done
      fi
      mkdir -p "$_pbrec/design" "$_pbrec/plans" "$_pbrec/reviews"
      chmod 700 "$_pbh/.sparkwright/repos/$_pbk"
      cp "$_pbh/.src/d-design.md" "$_pbrec/design/d-design.md"; cp "$_pbh/.src/e-erratum.md" "$_pbrec/design/e-erratum.md"
      if [ "${_pb_edit-0}" = 1 ]; then printf 'A later edit.\n' >> "$_pbrec/design/d-design.md"; fi
      if [ "${_pb_edit_err-0}" = 1 ]; then printf 'A later edit.\n' >> "$_pbrec/design/e-erratum.md"; fi
      if [ "${_pb_symlink-0}" = 1 ]; then rm -f "$_pbrec/design/d-design.md"; ln -s "$_pbh/.src/d-design.md" "$_pbrec/design/d-design.md"; fi
    fi
    ( cd "$_pbd" || exit 1
      # S7: the fixture's git never reads the real ~/.gitconfig or the system config (scoped to this subshell)
      GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
      git init -q; git symbolic-ref HEAD refs/heads/main
      git config user.email fixture@example.invalid; git config user.name Fixture
      git config commit.gpgsign false; git config diff.renames true
      printf 'base\n' > README.md; git add -A; git commit -q -m base
      git remote add origin https://example.invalid/team/r.git
      if [ "$_pbr" != origin ]; then git remote add "$_pbr" https://example.invalid/upstream/r.git; fi
      _pbA=""
      case "${_pb_old-}" in
        merge)   # the historic anchor is on the MAINLINE (merged or rebased into the base)
          _pb_anchor SWAS-ROW; _pbA="$(git rev-parse HEAD)" ;;
        squash)  # the historic anchor is on a branch the base never contained (a squash-merge)
          git checkout -q -b old; _pb_anchor SWAS-ROW; _pbA="$(git rev-parse HEAD)"
          git checkout -q main; printf 'squashed\n' > squashed.txt; git add -A; git commit -q -m squash ;;
      esac
      if [ "${_pb_nobase-0}" != 1 ]; then
        git update-ref "refs/remotes/$_pbr/$_pbt" HEAD
        git symbolic-ref "refs/remotes/$_pbr/HEAD" "refs/remotes/$_pbr/$_pbt"
      fi
      # R6: local main one commit AHEAD of the remote's base, so a fallback to local main would pick another base than the remote's
      if [ "${_pb_mainahead-0}" = 1 ]; then git commit -q --allow-empty -m "local main ahead of the remote"; fi
      _pbP=""
      if [ "${_pb_child-0}" = 1 ]; then   # the parent's anchor, on a branch the head does not contain
        git checkout -q -b parent
        if [ "${_pb_pforge-0}" = 1 ]; then
          GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com git commit -q --allow-empty \
            -m "chore: design approved for SWAS-PARENT" -m "Kit-Row: SWAS-PARENT"
        else
          _pb_anchor SWAS-PARENT "${_pb_pnonempty-0}"
        fi
        _pbP="$(git rev-parse HEAD)"; git checkout -q main
      fi
      git checkout -q -b feat
      if [ -z "$_pbA" ]; then _pb_anchor SWAS-ROW "${_pb_nonempty-0}"; _pbA="$(git rev-parse HEAD)"; fi
      # R6 (cell CBP4B-C04): local main is ALSO moved to the anchor. This one line tells the bases apart: measured against local main the anchor would be
      # inside the base (ALREADY-INTEGRATED, rc 2); measured against the remote's develop it is not, so C04 passes only if the remote's trunk is the base.
      if [ "${_pb_mainahead-0}" = 1 ]; then git update-ref refs/heads/main "$_pbA"; fi
      _pbp="${_pb_path-.github/x}"; mkdir -p "$(dirname "$_pbp")"; printf 'change\n' > "$_pbp"
      if [ "${_pb_gov-0}" = 1 ]; then   # S1: a governance sitting: the artifact (substantive) and a governance-set skill file
        _ih_doc "$_pbp"; mkdir -p skills/design; printf '%s\n' '# Skill' 'Amended at the sitting.' > skills/design/SKILL.md
      fi
      git add -A
      git commit -q -m change -m "Kit-Row: ${_pb_rowhead-SWAS-ROW}"
      if [ "${_pb_basehead-0}" = 1 ]; then git update-ref "refs/remotes/$_pbr/$_pbt" HEAD; fi
      _pbb="sha256:$_pb_lasthex design/d-design.md"; _pbtok="GO the design"; _pbpb="$_pbb"
      if [ "${_pb_phash-0}" = 1 ]; then _pbpb="sha256:$(awk 'BEGIN { for (i = 0; i < 64; i++) printf "a" }') design/d-design.md"; fi
      if [ "${_pb_child-0}" = 1 ]; then
        _pbw="$(git rev-parse --short=12 "$_pbP")"
        if [ "${_pb_pown-0}" = 1 ]; then _pbw="$(git rev-parse --short=12 "$_pbA")"; fi
        _pb_note "$_pbP" branch/parent-x SWAS-PARENT "$_pbpb" "$_pbtok"
        _pbb="$_pbw:$_pbb"; _pbtok="inherits $_pbw: $_pbtok"
      fi
      if [ -n "${_pb_basis+x}" ]; then _pbb="$_pb_basis"; fi
      _pbe=""
      if [ "${_pb_errata-0}" = 1 ]; then _pbe="basis-errata: sha256:$_pb_lastehex design/e-erratum.md"; fi
      if [ -n "$_pbem" ]; then _pbe="basis-errata: $_pbem"; fi
      if [ -n "${_pb_errline+x}" ]; then _pbe="$_pb_errline"; fi
      if [ "${_pb_gov-0}" = 1 ]; then   # S1: a gate: governance GO on the change commit itself, its basis the committed artifact
        _pb_gatev=governance; _pb_note "$(git rev-parse HEAD)" "${_pb_scope-branch/feat}" "${_pb_rowrec-SWAS-ROW}" "$_pbp" "GO the sitting"; unset _pb_gatev
      elif [ "${_pb_nogo-0}" != 1 ]; then _pb_note "$_pbA" "${_pb_scope-branch/feat}" "${_pb_rowrec-SWAS-ROW}" "$_pbb" "$_pbtok" "$_pbe"; fi
      if [ "${_pb_detach-0}" = 1 ]; then git checkout -q --detach; fi ) >/dev/null 2>&1
    _pb_reset
  }
  _pb_runl() {   # <listing or ''> <cwd> <args...> -> _cbt_out, _cbt_rc (the production entry, in-process, with a class listing)
    _pbl="$1"; _cbt_cwd="$2"; shift 2
    _cbt_out="$( cd "$_cbt_cwd" && run_ceremony_binding "$_pbl" "$@" 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  }
  _pb_runo() {   # <listing or ''> <cwd> <args...> -> _pb_out (STDOUT ONLY), _pb_rc: what a consumer such as review-lane reads
    _pbl="$1"; _cbt_cwd="$2"; shift 2
    _pb_out="$( cd "$_cbt_cwd" && run_ceremony_binding "$_pbl" "$@" 2>/dev/null )" && _pb_rc=0 || _pb_rc=$?
  }
  printf '.github/x\n' > "$_tmp/changed-gh"
  _pb_reset
  _mkp4b "$_tmp/p4b-a"                                          # the green shape (C01)
  _pb_errata=1; _mkp4b "$_tmp/p4b-err"                          # a bound erratum (C02)
  _pb_child=1; _mkp4b "$_tmp/p4b-child"                         # an inherited GO (C03)
  _pb_remote=upstream; _pb_trunk=develop; _pb_mainahead=1; _mkp4b "$_tmp/p4b-dev"   # a fork clone whose trunk is develop, local main one commit ahead of it (C04)
  _pb_remote=upstream; _mkp4b "$_tmp/p4b-up"                    # a fork clone (the old FORK-BASE shape)
  _pb_nogo=1; _mkp4b "$_tmp/p4b-nogo"                           # no GO recorded (N03, K04)
  _pb_path=docs/x.md; _mkp4b "$_tmp/p4b-ord"                    # an ordinary head (K03)
  _mkp4b "$_tmp/p4b-sync"                                       # the green shape again; CBT-R1C then moves the trunk and lets the FORGE merge it in (SWAS-1270)
  _pb_rowhead=SWAS-OTHER; _mkp4b "$_tmp/p4b-syncrow"            # the same, but P1 declares another row than the GO's (CBT-R1C-ROW)
  _mkcbt "$_tmp/cbt-a" origin .github/x 1       # control-plane, with a GO in the TARGET's own notes
  _mkcbt "$_tmp/cbt-b" origin .github/x 0       # control-plane, no record
  _mkcbt "$_tmp/cbt-c" origin docs/x.md 0       # ordinary
  _mkcbt "$_tmp/cbt-up" upstream .github/x 1    # a fork-shaped clone: the base lives under refs/remotes/upstream
  _cbt_sha_a="$(git -C "$_tmp/p4b-a" rev-parse HEAD)"

  # CBT-R1C (SWAS-1270, P6a, design §5 R1c + erratum E3) — a forge "Update branch" merge over the declared P1 passes ceremony-binding in contributor
  # mode. Containment is unchanged: the GO record sits on the anchor (an ancestor of the merge head), and the anchor is not an ancestor of
  # merge-base(head, base) once the trunk has moved. The head's Kit-Row is read at the declaring commit (E3): the resolver seam answers P1, as
  # loop-state --declaring does when its five legs hold. The fixture is the green shape (C01) with the trunk advanced by one commit and merged into
  # the checked-out branch by the forge identity (a merge head with no trailers).
  # Mutants: (1) _cbc_kitrow reads Kit-Row at $_graded_head again (E3 undone): CBT-R1C reds. (2) containment leg 2 measures from P1 instead of
  # merge-base(head, base): the anchor is an ancestor of P1, so it reds.
  for _r1c_d in p4b-sync p4b-syncrow; do
    ( cd "$_tmp/$_r1c_d" || exit 1
      GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
      _r1c_t="$(git commit-tree 'main^{tree}' -p main -m trunk-moved)"
      git update-ref refs/remotes/origin/main "$_r1c_t"
      GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com git merge -q --no-ff -m "Merge branch main" "$_r1c_t" ) >/dev/null 2>&1
  done
  CB_DECL_FN=_cbt_decl_p1
  _cbt_run "$_tmp" --target "$_tmp/p4b-sync"
  _cbt_chk CBT-R1C 0 "DESIGN GATE recorded" "a forge sync merge over the declared P1 passes: the row is read at P1, the GO anchor is still contained (SWAS-1270 R1c, E3)"
  # CBT-R1C-ROW — the resolver moves to a P1 that declares ANOTHER row than the GO's: refused, and the message names the declaring commit.
  _cbt_run "$_tmp" --target "$_tmp/p4b-syncrow"
  _cbt_chk CBT-R1C-ROW 2 "(clean trunk sync merge) Kit-Row trailer ('SWAS-OTHER'" "a resolved P1 carrying another row than the GO's is refused (E3)"
  # CBT-R1C-CONTROL — the seam answers the head (the resolver did not move, or E3 is absent): the trailer-less merge head reds, as first measured.
  CB_DECL_FN=_cbt_decl_head
  _cbt_run "$_tmp" --target "$_tmp/p4b-sync"
  _cbt_chk CBT-R1C-CONTROL 2 "the graded head's Kit-Row trailer ('', 0 trailer(s))" "read at the head, the trailer-less forge merge reds (the E3 control)"
  # CBT-DIAL-CONTRIB (SWAS-1375) — the contributor arm does not read the DESIGN_GO_ACT dial: a contributor clone with NO refs/remotes/origin/* at all
  # (nobase) would print the "dial was not read" NOTE if cb_dial_read ran there, so its absence proves the early return. The run's rc is not asserted.
  _pb_nobase=1; _mkp4b "$_tmp/p4b-dialnb"
  _cbt_run "$_tmp" --target "$_tmp/p4b-dialnb"
  _cbt_not CBT-DIAL-CONTRIB "the DESIGN_GO_ACT dial was not read" "the contributor arm skips the dial read (no NOTE even with no origin ref)"
  # CBT-R1C-FAILCLOSED — the real _cbc_declaring_sha with a kit that has no loop-state: the child fails, so the answer is the head.
  _r1c_h="$(git -C "$_tmp/p4b-sync" rev-parse HEAD)"
  _r1c_o="$( TGT="$_tmp/p4b-sync"; G_REMOTE=origin; _cb_base_ref=""; DIR="$_tmp/r1c-nokit"; _cbc_declaring_sha "$_r1c_h" 2>/dev/null )" || _r1c_o="<rc>"
  _legs=$((_legs+1))
  if [ "$_r1c_o" = "$_r1c_h" ]; then echo "PASS CBT-R1C-FAILCLOSED: a resolver child that fails leaves the read at the head"
  else echo "FAIL CBT-R1C-FAILCLOSED: want the head $_r1c_h, got '$_r1c_o'"; _fails=$((_fails+1)); fi
  # CBT-R1C-FAKE (SWAS-1270, P6a review) — the REAL _cbc_declaring_sha against a FAKE kit dir whose conformance/loop-state.sh is written below, run in a subshell
  # with TGT, G_REMOTE (origin), CB_TRUNK (this run's --trunk, assigned from the parse at the dispatch above) and DIR pointed there, as CBT-R1C-FAILCLOSED does.
  # (a) 40 hex that is no commit in the target -> the head. (b) a real commit that is NOT an ancestor of the head (an orphan) -> the head; the control (the
  # head's first parent, an ancestor) is answered as given, so (b) is not vacuous. (c) the child's arguments: `--trunk <name>` for --trunk main and
  # --trunk develop (the trunk containment leg 2 measures against; the contributor arm refuses --base-ref), none for an empty value.
  # Mutants: (a) drop the cat-file check; (b) drop the ancestor check; (c) read the trunk from _cb_base_ref, or always pass --trunk.
  _r1c_fk="$_tmp/r1c-fakekit"; mkdir -p "$_r1c_fk/conformance"; _r1c_af="$_tmp/r1c-args"
  _r1c_real() {   # $1 = head, $2 = the CB_TRUNK value
    ( TGT="$_tmp/p4b-sync"; G_REMOTE=origin; CB_TRUNK="$2"; _cb_base_ref=""; DIR="$_r1c_fk"; _cbc_declaring_sha "$1" 2>/dev/null ) || printf '<rc>'
  }
  _r1c_has() { case " $(cat "$_r1c_af" 2>/dev/null) " in *" $1 "*) printf 1 ;; *) printf 0 ;; esac; }
  _r1c_eq() {   # $1 = label, $2 = want, $3 = got
    _legs=$((_legs+1))
    if [ "$2" = "$3" ]; then echo "PASS $1"
    else echo "FAIL $1: want '$2', got '$3'"; _fails=$((_fails+1)); fi
  }
  printf 'echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$_r1c_fk/conformance/loop-state.sh"
  _r1c_eq CBT-R1C-FAKE-a "$_r1c_h" "$(_r1c_real "$_r1c_h" "")"
  _r1c_orph="$(env GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid \
    git -C "$_tmp/p4b-sync" commit-tree "$(git -C "$_tmp/p4b-sync" rev-parse "$_r1c_h^{tree}")" -m orphan 2>/dev/null)" || _r1c_orph=""
  _r1c_eq CBT-R1C-FAKE-b-precondition 1 "$([ -n "$_r1c_orph" ] && printf 1 || printf 0)"
  printf 'echo %s\n' "$_r1c_orph" > "$_r1c_fk/conformance/loop-state.sh"
  _r1c_eq CBT-R1C-FAKE-b "$_r1c_h" "$(_r1c_real "$_r1c_h" "")"
  _r1c_p1="$(git -C "$_tmp/p4b-sync" rev-parse "$_r1c_h^1")"
  printf 'echo %s\n' "$_r1c_p1" > "$_r1c_fk/conformance/loop-state.sh"
  _r1c_eq CBT-R1C-FAKE-b-control "$_r1c_p1" "$(_r1c_real "$_r1c_h" "")"
  printf 'echo "$*" > "%s"\necho %s\n' "$_r1c_af" "$_r1c_h" > "$_r1c_fk/conformance/loop-state.sh"
  for _r1c_b in main develop; do
    rm -f "$_r1c_af"; _r1c_real "$_r1c_h" "$_r1c_b" >/dev/null
    _r1c_eq "CBT-R1C-FAKE-c-trunk ($_r1c_b)" 1 "$(_r1c_has "--trunk $_r1c_b")"
    _r1c_eq "CBT-R1C-FAKE-c-target ($_r1c_b)" 1 "$(_r1c_has "--target $_tmp/p4b-sync")"
    _r1c_eq "CBT-R1C-FAKE-c-declaring ($_r1c_b)" 1 "$(_r1c_has "--declaring $_r1c_h")"
  done
  rm -f "$_r1c_af"; _r1c_real "$_r1c_h" "" >/dev/null
  _r1c_eq CBT-R1C-FAKE-c-empty-ran 1 "$(_r1c_has "--declaring $_r1c_h")"
  _r1c_eq CBT-R1C-FAKE-c-empty-notrunk 0 "$(_r1c_has '--trunk')"

  # CBT-WRONG-REPO — the ledger is the TARGET's local refs/notes; the kit's (and the cwd's) are never read.
  # (a) the target carries the GO: the run PASSES from a cwd that is no repository at all. (b) the target has no
  # GO while the cwd repository has a valid one for the same scope: the run must WAIT (rc 1), not pass on the
  # cwd's record. A bare git call reads the cwd (or the kit) and flips (a) or (b).
  # SWAS-1297: the contributor arm keys the GO on the checked-out branch (no --scope), and the design is a file in the records dir
  # outside the clone, so (a) runs on the P4b-1 fixture and (b)'s decoy is that fixture's valid branch-scoped GO.
  : > "$_tmp/cbt-mode-calls"
  _cbt_run "$_tmp" --target "$_tmp/p4b-a"
  _cbt_chk CBT-LEDGER-TARGET 0 "DESIGN GATE recorded" "the target's own GO passes from a cwd that is no repository (the design is read from the records dir by hash)"
  _cbt_calls="$(wc -l < "$_tmp/cbt-mode-calls" | tr -d ' ')"
  _legs=$((_legs+1))
  if [ "$_cbt_calls" = 1 ]; then echo "PASS CBT-ONE-MODE-CALL: kit_mode is asked exactly once per --target run"
  else echo "FAIL CBT-ONE-MODE-CALL: want 1 kit_mode call, got $_cbt_calls"; _fails=$((_fails+1)); fi
  _cbt_chk CBT-IDENTITY 0 "graded sha: $_cbt_sha_a" "the verdict carries the identity: the graded sha"
  _cbt_phys_a="$(CDPATH='' cd -P -- "$_tmp/p4b-a" && pwd -P)"
  _cbt_chk CBT-IDENTITY-TARGET 0 "target: $_cbt_phys_a" "the verdict carries the identity: the target toplevel (physical path)"
  _cbt_chk CBT-IDENTITY-MODE 0 "mode: contributor" "the verdict carries the identity: the mode"
  _cbt_run "$_tmp/p4b-a" --target "$_tmp/p4b-nogo"
  _cbt_chk CBT-LEDGER-DECOY 1 "change-class 'control-plane' requires" "a valid GO in the cwd's repository does not satisfy the target (the target's ledger is read)"

  # CBT-CLASS — the class follows the TARGET (docs-only is ordinary in contributor mode; .github/ is control-plane).
  _cbt_run "$_tmp/p4b-a" --target "$_tmp/cbt-c"
  _cbt_chk CBT-CLASS-ORDINARY 0 "change-class 'ordinary'" "a docs-only target is ordinary, whatever the cwd repository holds"

  # CBT-ADOPTED — an adopted FOREIGN target is refused rc 2 before any grading, by one of two messages, and
  # neither names a path in the target.
  _cbt_ans=adopted
  _cbt_run "$_tmp" --scope PR-1 --target "$_tmp/cbt-c"
  _cbt_chk CBT-ADOPTED-NOKIT 2 "this clone carries no kit: check the write remote (T6)" "adopted, no kit markers tracked: the T6 message"
  _cbt_not CBT-ADOPTED-NOKIT-PATH "$_tmp/cbt-c" "the T6 refusal names no path in the target"
  ( cd "$_tmp/cbt-c" && mkdir -p .claude/hooks && printf 'x\n' > .claude/hooks/guard-core.sh && printf 'x\n' > REQUIRED-CHECKS.md \
      && git add -A && git commit -q -m markers ) >/dev/null 2>&1
  _cbt_run "$_tmp" --scope PR-1 --target "$_tmp/cbt-c"
  _cbt_chk CBT-ADOPTED-KIT 2 "adopted target: run the target's own gates." "adopted, both markers tracked: run the target's own gates"
  _cbt_not CBT-ADOPTED-KIT-PATH "$_tmp/cbt-c" "the adopted-target refusal names no path in the target"

  # CBT-REMEDY — contributor mode: no push line, the record stays local, no remote named. Union: unchanged text.
  _cbt_ans="contributor definite"
  _cbt_run "$_tmp" --target "$_tmp/cbt-b"
  _cbt_chk CBT-REMEDY-LOCAL 1 "The record stays local: under --target, write it with 'record --no-push' and publish nothing to the team's forge." "contributor mode: the remedy says the record stays local"
  _cbt_not CBT-REMEDY-NOPUSH "git push" "contributor mode: the remedy has no push line"
  _cbt_not CBT-REMEDY-NOPUBLISH "PUBLISH" "contributor mode: nothing is to be published"
  _cbt_ans=local
  # SWAS-1297 (PE1): a sensitive or control-plane head in union mode fails CLOSED (rc 2), so it never reaches a remedy.
  _cbt_run "$_tmp" --scope PR-1 --target "$_tmp/cbt-b"
  _cbt_chk CBT-REMEDY-UNION 2 "CONTRIB-MODE-UNVERIFIED" "union mode under --target on a control-plane head: rc 2, the mode is unverified (PE1)"
  _cbt_not CBT-REMEDY-UNION-NOPUSH "git push origin" "union mode under --target: no line names origin"
  # CBT-REMEDY-NOTARGET — WITHOUT --target the push line is unchanged (the byte-identical contract).
  _cbt_out="$( cd "$_tmp/f2" && run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBT-REMEDY-NOTARGET 1 "THEN PUBLISH IT: git push origin refs/notes/promotions" "no --target: the remedy still prints the push line"
  _cbt_ans="contributor definite"

  # CBT-O13 — the identity's sha must BE the target's HEAD: a lying `rev-parse HEAD` is refused rc 2.
  # The lying stub is a plain top-level function (no quoting layer around its body), so $TGT is read when the
  # stub RUNS, never when it is defined; every other git call falls through to the production _cbg's own rule.
  # The subshell then points _cbg at it, so the production _cbg is untouched after the cell.
  _cbt_lying_cbg() {
    case "$*" in
      'rev-parse HEAD') echo 0000000000000000000000000000000000000000 ;;
      *) if [ -n "${TGT:-}" ]; then git -C "${TGT:-}" "$@"; else git "$@"; fi ;;
    esac
  }
  _cbt_out="$( cd "$_tmp" && _cbg() { _cbt_lying_cbg "$@"; }; run_ceremony_binding '' --scope PR-1 --target "$_tmp/cbt-a" 2>&1 )" \
    && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBT-O13-HEAD 2 "HEAD is not the graded head" "the target's HEAD differing from the graded sha is refused rc 2"

  # CBT-CLASS-LISTING — the `--changed` rung of derive_class forwards --target and --mode to the classifier. A
  # head changing only scripts/deploy.sh is ORDINARY in contributor mode and control-plane in the kit's own set,
  # so grading the listing under --target (mode: contributor) must answer ordinary; a rung that drops its
  # forwards grades the kit's set, answers control-plane, and waits for a GO (rc 1) instead of the N-A line.
  printf 'scripts/deploy.sh\n' > "$_tmp/changed-deploy"
  _cbt_out="$( cd "$_tmp" && run_ceremony_binding "$_tmp/changed-deploy" --target "$_tmp/cbt-b" 2>&1 )" \
    && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBT-CLASS-LISTING 0 "change-class 'ordinary'" "a --changed listing under --target is graded in the target's mode (scripts/deploy.sh: ordinary for a contributor)"

  # CBT-REMOTE — a failed write-remote read is UNION (never narrower): the recovery line is printed and kit_mode
  # is NOT called (an empty remote gets no mode call; E1/GM15). A fork-shaped clone (base only under refs/remotes/upstream) grades against
  # the named remote's base, and against no base (the disclosed skip) when the remote is wrong.
  : > "$_tmp/cbt-mode-calls"; _cbt_rrc=3; _cbt_ans=local
  _cbt_run "$_tmp" --scope PR-1 --target "$_tmp/cbt-a"
  # SWAS-1297 (PE1): the control-plane head of cbt-a under UNION is rc 2 (CONTRIB-MODE-UNVERIFIED), still after the recovery line and the identity.
  _cbt_chk CBT-REMOTE-FAIL 2 "stub-recovery: name the write remote origin" "a failed write-remote read prints its recovery line"
  _cbt_chk CBT-REMOTE-UNION 2 "mode: union" "a failed write-remote read grades union (and a control-plane head is refused, PE1)"
  _legs=$((_legs+1))
  if [ ! -s "$_tmp/cbt-mode-calls" ]; then echo "PASS CBT-REMOTE-EMPTY: kit_mode is not called after the write-remote read failed"
  else echo "FAIL CBT-REMOTE-EMPTY: want no kit_mode call, got: $(cat "$_tmp/cbt-mode-calls")"; _fails=$((_fails+1)); fi
  _cbt_rrc=0; _cbt_ans="contributor definite"; _cbt_rem=upstream
  _cbt_run "$_tmp" --target "$_tmp/p4b-up"
  _cbt_chk CBT-FORK-BASE 0 "reachable AND not already integrated" "a fork-shaped clone: containment leg 2 measures against refs/remotes/upstream"
  _cbt_rem=origin
  # SWAS-1297: leg 2 is never skipped in contributor mode, so a clone judged against a remote that holds no base is rc 2, no longer a disclosed skip.
  _cbt_run "$_tmp" --target "$_tmp/p4b-up"
  _cbt_chk CBT-FORK-NOBASE 2 "no base history resolved" "the same clone judged against a remote that holds no base: rc 2, leg 2 cannot be skipped"
  _cbt_rem=origin

  # CBT-ARGS — the parser: at most once, a value required, an absolute toplevel; and a lib that cannot load is
  # fail-closed (the lib is unset and the kit root has none).
  _cbt_run "$_tmp" --scope PR-1 --target "$_tmp/cbt-a" --target "$_tmp/cbt-a"
  _cbt_chk CBT-TARGET-TWICE 2 "at most once" "--target given twice is refused"
  _cbt_run "$_tmp" --scope PR-1 --target
  _cbt_chk CBT-TARGET-VALUE 2 "needs an absolute path" "--target without a value is refused"
  _cbt_run "$_tmp" --scope PR-1 --target relative/dir
  _cbt_chk CBT-TARGET-RELATIVE 2 "" "a relative --target is refused rc 2"
  mkdir -p "$_tmp/cbt-nolib"
  _cbt_out="$( cd "$_tmp" && unset -f kit_gate_mode && DIR="$_tmp/cbt-nolib" run_ceremony_binding '' --scope PR-1 --target "$_tmp/cbt-a" 2>&1 )" \
    && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBT-LIB-FAIL-CLOSED 2 "kit-mode-lib.sh" "a lib that cannot be read refuses --target (fail closed)"

  # CBT-NOTARGET — no --target: byte-identical (the one N-A line), no kit_mode call, and no identity lines.
  : > "$_tmp/cbt-mode-calls"
  _cbt_out="$( cd "$_tmp/cbt-a" && run_ceremony_binding "$_tmp/changed-ordinary" --scope PR-1 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  _legs=$((_legs+1))
  if [ "$_cbt_rc" = 0 ] && [ "$_cbt_out" = "N-A: ceremony-binding — change-class 'ordinary'; no design artifact required." ] \
     && [ ! -s "$_tmp/cbt-mode-calls" ]; then
    echo "PASS CBT-NOTARGET: without --target the output is the plain N-A line and kit_mode is never called"
  else
    echo "FAIL CBT-NOTARGET: want the plain N-A line, rc 0 and no kit_mode call, got rc=$_cbt_rc: $_cbt_out"; _fails=$((_fails+1))
  fi

  # ══ SWAS-1297 (P4b-1) cells: the contributor arm of the design gate. In-process (HERM2 untouched), through the stubbed mode, remote, URL and
  # home seams, on the `_mkp4b` fixtures above. C = the passing shapes, N = one refusal each (every N differs from C01 in exactly ONE respect),
  # K = a knob or a surface (the notes ref, the glob, the remedy, the render, --print-bound-design). Mutants these cells are meant to kill: the
  # hash taken from the original instead of a copy; the anchor-shape check dropped; the Kit-Row compare dropped; leg 2 skipped again; the
  # --scope refusal dropped; the notes ref read from the environment; the glob read in the hash arm; --print-bound-design printing on a refusal.
  _cbt_ans="contributor definite"; _cbt_rem=origin; _cbt_rrc=0
  _pb_refused() {   # <leg> <desc> — the last _pb_runo: a nonzero rc AND an EMPTY stdout (what a consumer such as review-lane relies on)
    _legs=$((_legs+1))
    if [ "$_pb_rc" -ne 0 ] && [ -z "$_pb_out" ]; then echo "PASS $1: $2"
    else echo "FAIL $1: $2 — want a nonzero rc and an EMPTY stdout, got rc=$_pb_rc stdout: $_pb_out"; _fails=$((_fails+1)); fi
  }
  # C01 — the green shape. The pass is labelled attested, local (Q1) and names the hash a FRESH COPY matched.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-a"
  _cbt_chk CBP4B-C01-green 0 "(attested, local)" "a control-plane head, an empty anchor, a matching branch-scoped GO and a design in the records dir pass, labelled attested, local"
  _cbt_chk CBP4B-C01-hash 0 "sha256 $_pb_lasthex" "the verdict names the hash the fresh copy matched"
  _cbt_chk CBP4B-C01-anchor 0 "empty anchor commit" "the verdict says the GO sits on an empty anchor"
  _cbt_chk CBP4B-C01-key 0 "Matched on key: branch/feat" "the GO is matched on the checked-out branch's key"
  # C02 — a bound erratum (PE2): its fresh copy hashes to the recorded value.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-err"
  _cbt_chk CBP4B-C02-erratum 0 "(attested, local)" "a bound erratum passes"
  # C03 — an inherited child: the parent's anchor, quoted by hash and file name, never by a path.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-child"
  _cbt_chk CBP4B-C03-child 0 "INHERITED: hash $(printf '%.12s' "$_pb_lasthex") file design/d-design.md" "a child GO inherits the parent's empty anchor: the quote names the hash and file"
  # C04 — a fork clone whose trunk is develop: leg 2 measures against the remote's own HEAD symref (refs/remotes/upstream/develop).
  _cbt_rem=upstream
  _pb_runl "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-dev"
  _cbt_chk CBP4B-C04-develop 0 "base merge-base $(git -C "$_tmp/p4b-dev" rev-parse refs/remotes/upstream/develop))" "the base is the write remote's develop (its symref), and leg 2 ran"
  _cbt_rem=origin
  # PE2 — the errata line: one line, entries comma-separated with no spaces, at most 16, no duplicate; any bad entry is DEFECTIVE.
  _pb_xe="sha256:$_pb_lastehex design/e-erratum.md"
  _pb_errline="basis-errata: $_pb_xe,$_pb_xe"; _mkp4b "$_tmp/p4b-e1"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e1"
  _cbt_chk CBP4B-E1-duplicate 2 "listed twice" "an erratum entry named twice makes the record DEFECTIVE"
  _pb_errline="basis-errata: $_pb_xe, $_pb_xe"; _mkp4b "$_tmp/p4b-e2"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e2"
  _cbt_chk CBP4B-E2-spaced 2 "empty or padded with a space" "a space after the comma makes the record DEFECTIVE"
  _pb_errline="basis-errata: sha256:$(printf '%s' "$_pb_lastehex" | tr 'a-f' 'A-F') design/e-erratum.md"; _mkp4b "$_tmp/p4b-e3"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e3"
  _cbt_chk CBP4B-E3-upper 2 "not 'sha256:<64 hex> design/<name>.md'" "an upper-case hash in an entry makes the record DEFECTIVE"
  _pb_errline="basis-errata: $_pb_xe,"; _mkp4b "$_tmp/p4b-e4"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e4"
  _cbt_chk CBP4B-E4-trailing 2 "empty or padded with a space" "a trailing comma (an empty entry) makes the record DEFECTIVE"
  _pb_errmany=17; _mkp4b "$_tmp/p4b-e5"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e5"
  _cbt_chk CBP4B-E5-seventeen 2 "more than 16 entries" "17 entries make the record DEFECTIVE"
  _pb_errmany=16; _mkp4b "$_tmp/p4b-e6"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e6"
  _cbt_chk CBP4B-E6-sixteen 0 "(attested, local)" "16 distinct bound entries pass (the boundary control)"
  _pb_errline="basis-errata: sha256:$_pb_lastehex design/missing.md"; _mkp4b "$_tmp/p4b-e7"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-e7"
  _cbt_chk CBP4B-E7-missing 2 "the erratum the GO names cannot be bound" "an entry naming no file in the records dir makes the record DEFECTIVE"
  # N01 / N02 — an edited design / erratum no longer hashes to the recorded value (the copy is what is hashed).
  _pb_edit=1; _mkp4b "$_tmp/p4b-n01"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n01"
  _cbt_chk CBP4B-N01-design-edited 2 "recorded sha256 $_pb_lasthex" "a design edited after its GO is refused, naming the recorded hash"
  _pb_errata=1; _pb_edit_err=1; _mkp4b "$_tmp/p4b-n02"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n02"
  _cbt_chk CBP4B-N02-erratum-edited 2 "the erratum the GO names cannot be bound" "an erratum edited after its GO is refused"
  # N03 / N04 — no GO is a wait (rc 1), and a GO scoped to another branch binds nothing here.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-nogo"
  _cbt_chk CBP4B-N03-no-go 1 "no '--gate design' record was found" "no GO recorded: WAITING (rc 1)"
  _pb_scope=branch/other; _mkp4b "$_tmp/p4b-n04"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n04"
  _cbt_chk CBP4B-N04-other-scope 1 "NONE is scoped to this branch" "a GO scoped to another branch is a near miss, never a pass"
  # N05 — the mode could not be verified (union): a control-plane head fails CLOSED, and the verdict is never a pass (PE1).
  _cbt_ans=local
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-a"
  _cbt_chk CBP4B-N05-union 2 "CONTRIB-MODE-UNVERIFIED" "union on a control-plane head: rc 2, CONTRIB-MODE-UNVERIFIED"
  _cbt_not CBP4B-N05-union-nopass "(attested, local)" "union never prints an attested pass"
  _cbt_ans="contributor definite"
  # N06 — a detached HEAD has no branch key: rc 2, check out the work branch.
  _pb_detach=1; _mkp4b "$_tmp/p4b-n06"
  _pb_runl "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-n06"
  _cbt_chk CBP4B-N06-detached 2 "check out the work branch" "a detached HEAD is refused with the contributor wording"
  # N07 — a reused branch name: the historic anchor was merged into the base (leg 2) or squashed away (leg 1).
  _pb_old=merge; _mkp4b "$_tmp/p4b-n07a"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n07a"
  _cbt_chk CBP4B-N07a-reused-merge 2 "ALREADY-INTEGRATED" "a GO whose anchor is already in the base is refused"
  _pb_old=squash; _mkp4b "$_tmp/p4b-n07b"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n07b"
  _cbt_chk CBP4B-N07b-reused-squash 2 "NOT an ancestor" "a GO whose anchor is not in this history is refused"
  # N08 — the head's Kit-Row trailer is not the row the GO approved.
  _pb_rowhead=SWAS-OTHER; _mkp4b "$_tmp/p4b-n08"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n08"
  _cbt_chk CBP4B-N08-row 2 "differs from the GO record's kit-row" "a head carrying another row than the GO's is refused"
  # N09 — leg 2 is never skipped: no base at all, and a base that already holds the head.
  _pb_nobase=1; _mkp4b "$_tmp/p4b-n09a"
  _pb_runl "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-n09a"
  _cbt_chk CBP4B-N09a-nobase 2 "no base history resolved" "no base resolves: rc 2, never a disclosed skip"
  _cbt_chk CBP4B-N09a-nobase-word 2 "cannot be skipped in contributor mode" "the refusal says leg 2 cannot be skipped"
  _pb_basehead=1; _mkp4b "$_tmp/p4b-n09b"
  _pb_runl "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-n09b"
  _cbt_chk CBP4B-N09b-base-has-head 2 "already contains the graded head" "a base that already holds the head: rc 2, never a disclosed skip"
  _cbt_chk CBP4B-N09b-word 2 "cannot be skipped in contributor mode" "the refusal says leg 2 cannot be skipped"
  # N10 — the approved commit carries a change: not an empty anchor.
  _pb_nonempty=1; _mkp4b "$_tmp/p4b-n10"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n10"
  _cbt_chk CBP4B-N10-nonempty-anchor 2 "is not an empty anchor" "a GO on a commit that changes the tree is refused"
  # N11 — the design in the records dir is a symlink to a file with the right bytes: only its being a link differs.
  _pb_symlink=1; _mkp4b "$_tmp/p4b-n11"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n11"
  _cbt_chk CBP4B-N11-symlink-design 2 "cannot be bound" "a symlinked design is refused"
  # N12 — no records dir at all.
  _pb_norec=1; _mkp4b "$_tmp/p4b-n12"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n12"
  _cbt_chk CBP4B-N12-no-records 2 "records dir is unusable" "no records dir: rc 2"
  # N13 — the inherited arm: the parent names another hash / is the child's own anchor / was committed by the forge.
  _pb_child=1; _pb_phash=1; _mkp4b "$_tmp/p4b-n13a"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n13a"
  _cbt_chk CBP4B-N13a-parent-hash 2 "names another path" "a parent whose basis names another hash is refused"
  _pb_child=1; _pb_pown=1; _mkp4b "$_tmp/p4b-n13b"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n13b"
  _cbt_chk CBP4B-N13b-own-anchor 2 "own anchor" "a child whose P is its own anchor is refused"
  _pb_child=1; _pb_pforge=1; _mkp4b "$_tmp/p4b-n13c"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n13c"
  _cbt_chk CBP4B-N13c-parent-forge 2 "forge identity" "a parent anchor committed by the forge is refused"
  # N14 — a tree-path basis is defective in contributor mode (PE4 / OQ5).
  _pb_basis=docs/architecture/d-design.md; _mkp4b "$_tmp/p4b-n14"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n14"
  _cbt_chk CBP4B-N14-tree-basis 2 "tree path" "a committed-path basis is refused as defective"
  # N15 — the scope comes from the checked-out branch only (PE4 / OQ4).
  _pb_runl '' "$_tmp" --scope PR-7 --target "$_tmp/p4b-a"
  _cbt_chk CBP4B-N15-scope-flag 2 "not accepted in contributor mode" "--scope is refused in contributor mode"
  _pb_runl '' "$_tmp" --head-branch feat --target "$_tmp/p4b-a"
  _cbt_chk CBP4B-N15b-head-branch 2 "not accepted in contributor mode" "--head-branch is refused in contributor mode"
  # N16 — the design the GO names is a template stub (too few lines): the placeholder check on the COPY refuses it (R2).
  _pb_stub=1; _mkp4b "$_tmp/p4b-n16"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n16"
  _cbt_chk CBP4B-N16-placeholder 2 "PLACEHOLDER" "a stub design whose hash matches is still refused as a placeholder"
  # N17 — the PARENT's anchor carries a file (the child's own anchor is empty): the inherited arm refuses it (R3).
  _pb_child=1; _pb_pnonempty=1; _mkp4b "$_tmp/p4b-n17"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n17"
  _cbt_chk CBP4B-N17-parent-nonempty 2 "the parent commit" "a parent anchor that carries a file is refused"
  _cbt_chk CBP4B-N17-parent-nonempty-word 2 "is not an empty anchor" "the refusal says the parent is not an empty anchor"
  # N18 — --base-ref is refused in contributor mode (R1): the same reused-branch fixture as N07a, with a base that predates the anchor.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n07a" --base-ref "$(git -C "$_tmp/p4b-n07a" rev-parse refs/remotes/origin/main^)"
  _cbt_chk CBP4B-N18-base-ref 2 "--base-ref is not accepted in contributor mode" "--base-ref (a pre-anchor sha) cannot turn the ALREADY-INTEGRATED refusal into a pass"
  # N19 — a surviving gate: governance record is refused in contributor mode (S1): the committed-path arm would pass it, skipping the anchor and hash binding.
  _pb_gov=1; _pb_path=docs/architecture/2026-08-15-meta-control-41.md; _mkp4b "$_tmp/p4b-n19"
  _pb_runl "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-n19"
  _cbt_chk CBP4B-N19-governance 2 "governance records are not bound here" "a gate: governance GO is refused in contributor mode"
  _cbt_not CBP4B-N19-governance-nopass "(attested, local)" "a governance record never prints an attested pass"
  # N20 — the approved ANCHOR carries another Kit-Row trailer than the record's (the head's trailer is the record's): refused (S3).
  _pb_atrail=SWAS-OTHER; _mkp4b "$_tmp/p4b-n20"
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-n20"
  _cbt_chk CBP4B-N20-anchor-row 2 "approved anchor's Kit-Row trailer" "an anchor naming another row than the GO's is refused"
  # K01 — the notes ref is pinned: a NOTES_REF naming another ref (the environment's PROMOTION_NOTES_REF) is not read.
  _cbt_out="$( NOTES_REF=other; cd "$_tmp" && run_ceremony_binding '' --target "$_tmp/p4b-a" 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBP4B-K01-notes-ref 0 "(attested, local)" "the GO is read from refs/notes/promotions whatever NOTES_REF says"
  # K02 — the design glob is never consulted: a narrow CB_DESIGN_GLOB cannot refuse a hash-form basis.
  _cbt_out="$( CB_DESIGN_GLOB='nomatch/*.md'; cd "$_tmp" && run_ceremony_binding '' --target "$_tmp/p4b-a" 2>&1 )" && _cbt_rc=0 || _cbt_rc=$?
  _cbt_chk CBP4B-K02-glob-env 0 "(attested, local)" "CB_DESIGN_GLOB has no effect in contributor mode"
  # K03 — an ordinary head owes no GO.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-ord"
  _cbt_chk CBP4B-K03-ordinary 0 "change-class 'ordinary'" "an ordinary head is N-A in contributor mode"
  # K04 — the remedy: names the local `record --no-push` and a records-dir file; no push, fetch or sync.
  _pb_runl '' "$_tmp" --target "$_tmp/p4b-nogo"
  _cbt_chk CBP4B-K04-remedy 1 "--basis-file" "the waiting remedy names a basis file in the records dir"
  _cbt_chk CBP4B-K04-anchor 1 "empty anchor commit" "the waiting remedy names the empty anchor"
  _cbt_not CBP4B-K04-push "git push" "the contributor remedy has no push line"
  _cbt_not CBP4B-K04-fetch "fetch origin" "the contributor remedy has no fetch line"
  _cbt_not CBP4B-K04-sync "sync" "the contributor remedy has no sync line"
  # K05 — the render of an inherited child names the parent's design by hash and file name, never by a path (stdout only: it is the summary block).
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-child" --render
  _legs=$((_legs+1))
  case "$_pb_out" in
    *"hash $(printf '%.12s' "$_pb_lasthex") file design/d-design.md"*)
      case "$_pb_out" in
        *.sparkwright*) echo "FAIL CBP4B-K05-render: the render names a records-dir path: $_pb_out"; _fails=$((_fails+1)) ;;
        *) echo "PASS CBP4B-K05-render: the inherited-parents block names the design by hash and file name, no path" ;;
      esac ;;
    *) echo "FAIL CBP4B-K05-render: want 'hash <12 hex> file design/d-design.md' in: $_pb_out"; _fails=$((_fails+1)) ;;
  esac
  # K06 — --print-bound-design prints exactly ONE line, the records-relative name and the sha256, and rc 0.
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-a" --print-bound-design
  _legs=$((_legs+1))
  if [ "$_pb_rc" -eq 0 ] && [ "$_pb_out" = "sha256:$_pb_lasthex design/d-design.md" ]; then
    echo "PASS CBP4B-K06-bound: --print-bound-design prints exactly 'sha256:<hex> design/<name>.md' and rc 0"
  else
    echo "FAIL CBP4B-K06-bound: want rc 0 and exactly 'sha256:$_pb_lasthex design/d-design.md', got rc=$_pb_rc: $_pb_out"; _fails=$((_fails+1))
  fi
  # K07 — the one cell for the mutant that prints a design DESPITE a refusal (PE3): on every refusal the stdout is EMPTY and the rc is nonzero.
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-n01" --print-bound-design
  _pb_refused CBP4B-K07-edited "an edited design: refused, nothing printed"
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-n02" --print-bound-design
  _pb_refused CBP4B-K07-erratum "an edited erratum: refused, nothing printed"
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-nogo" --print-bound-design
  _pb_refused CBP4B-K07-no-go "no GO: waiting, nothing printed"
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-ord" --print-bound-design
  _pb_refused CBP4B-K07-ordinary "an ordinary head owes no GO: refused, nothing printed"
  _pb_runo '' "$_tmp" --print-bound-design
  _pb_refused CBP4B-K07-no-target "no --target: refused, nothing printed"
  _cbt_ans=local
  _pb_runo '' "$_tmp" --target "$_tmp/p4b-a" --print-bound-design
  _pb_refused CBP4B-K07-union "union: refused, nothing printed"
  _cbt_ans="contributor definite"
  _pb_runo "$_tmp/changed-gh" "$_tmp" --target "$_tmp/p4b-n09a" --print-bound-design
  _pb_refused CBP4B-K07-nobase "leg 2 cannot run: refused, nothing printed"
  # K08 — adopted mode on the kit's OWN checkout (the one adopted target the entry lets through) never takes the contributor arm: rc 0, _cb_contrib 0, NOTES_REF untouched.
  #       Kills the mutant `[ "$G_MODE" = contributor ] || [ "$G_MODE" = adopted ]` at the arm. In-process, mode stubbed (_cbt_ans through KIT_MODE_FN), a subshell;
  #       _cb_contrib starts at 9 and NOTES_REF at 'other', so an early return or a pin to 'promotions' also fails the cell. Nothing is asserted about the kit's HEAD.
  _cb_k08="$( _cbt_ans=adopted; _cbt_rem=origin; _cbt_rrc=0; _cb_render=0; _cb_printbound=0; _cb_contrib=9; NOTES_REF=other
    _cb_k08_rc=0; _cb_target_entry "$(CDPATH='' cd -P -- "$DIR" && pwd -P)" >/dev/null 2>&1 || _cb_k08_rc=$?
    printf '%s:%s:%s' "$_cb_k08_rc" "$_cb_contrib" "$NOTES_REF" )"
  _legs=$((_legs+1))
  if [ "$_cb_k08" = "0:0:other" ]; then
    echo "PASS CBP4B-K08-adopted-self: adopted mode on the kit's own checkout: rc 0, _cb_contrib 0, NOTES_REF unchanged"
  else
    echo "FAIL CBP4B-K08-adopted-self: want rc:_cb_contrib:NOTES_REF = 0:0:other, got '$_cb_k08'"; _fails=$((_fails+1))
  fi

  if [ "$_fails" -eq 0 ]; then
    # COUNT IS COMPUTED, NEVER HARDCODED. It drifted twice — 17->18 unnoticed, then 25 while 20 ran
    # after the ordering legs were deleted — and a hardcoded total is a claim the file makes about
    # itself that nothing checks. Now it cannot disagree with reality.
    echo "OK: ceremony-binding --selftest ($_legs legs)"; return 0
  fi
  echo "FAIL: ceremony-binding --selftest — $_fails leg(s) failed"; return 1
}

# _expect_fail <leg-name> <fixture-dir> <expected-substring> <description>
# The kill assertion for every negative leg: the run must FAIL *and* its verdict must contain the
# expected text. A leg that only checks rc cannot distinguish its own failure mode from any other, which
# is how two vacuous legs got written in this very file before this helper existed.
# <dir-override> (6th, C8) is the fixture's own $DIR: it makes the run consult the AUTHORITY COPY
# inside the fixture instead of the kit's, so the governance diff-shape guard derives the FIXTURE's
# change-set. Without it a governance leg would grade the kit's own working branch — non-hermetic,
# and green or red for reasons that have nothing to do with the fixture (the ambient-tree defect this
# file already paid for once, leg 2). POSITIONAL, not an inherited `_var=x` prefix: a prefix
# assignment on a FUNCTION call persists in some shells and not others, so the next leg would inherit
# it silently. Defaults to the real $DIR, so all 51 existing call sites are byte-unchanged in effect.
_expect_fail() {
  _ln="$1"; _fd="$2"; _exp="$3"; _desc="$4"; _exp_rc="${5:-2}"; _ef_dir="${6:-$DIR}"; _legs=$((_legs+1))
  _out="$( cd "$_fd" && DIR="$_ef_dir" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 || true )"
  # Capture the rc, guarded: a bare call would abort the whole selftest under `set -e`. The
  # `&& x=0 || x=$?` form is the file's existing idiom for this.
  ( cd "$_fd" && DIR="$_ef_dir" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) >/dev/null 2>&1 \
    && _got_rc=0 || _got_rc=$?
  if [ "$_got_rc" = 0 ]; then
    echo "FAIL $_ln: $_desc should FAIL but PASSed"; _fails=$((_fails+1)); return 0
  fi
  # ★ THE PARTITION ASSERTION (WAITING-GATES-RENDER-AS-RED). Defaulting to 2 is what makes this cheap
  # AND complete: every one of the 17 existing negative legs gains the check with its call site
  # UNEDITED, and only the three genuine waiting states opt in to 1. Before this the helper accepted
  # ANY non-zero rc, so a defect path left at rc 1 — rendering a broken GO record as the normal yellow
  # "waiting on a human" — would have passed all 17 legs unnoticed. A new negative leg must now
  # deliberately declare itself a wait; silence means anomaly.
  if [ "$_got_rc" != "$_exp_rc" ]; then
    echo "FAIL $_ln: $_desc exited rc=$_got_rc, expected rc=$_exp_rc (1 = WAITING/yellow, 2 = anomaly/red)"
    _fails=$((_fails+1))
  fi
  case "$_out" in
    *"$_exp"*) echo "PASS $_ln: $_desc -> FAIL naming '$_exp'" ;;
    *) echo "FAIL $_ln: FAILed for the WRONG reason — expected '$_exp', got: $_out"
       _fails=$((_fails+1)) ;;
  esac
}

# _expect_fail_gov <leg> <fixture-dir> <expected-substring> <description> [expected-rc]
# The C8 kill assertion for a GOVERNANCE leg. Everything _expect_fail does, plus TWO things it cannot:
#   (1) it runs with the FIXTURE as $DIR, so the diff-shape guard derives the fixture's own change-set
#       through the real authority (never the kit's working tree);
#   (2) it requires the verdict to identify the record as `(gate: governance)` IN ADDITION to the
#       expected text. Several legs below assert a SHARED-chain message ("not a tracked file"), and a
#       shared message proves nothing about WHICH arm ran — a governance leg that silently fell
#       through to the design arm would print exactly the same words. Pinning the arm is what stops a
#       governance leg going green on a design-arm message (the vet's Q7 condition).
_expect_fail_gov() {
  _gln="$1"; _gfd="$2"; _gexp="$3"; _gdesc="$4"; _gexp_rc="${5:-2}"; _legs=$((_legs+1))
  _gout="$( cd "$_gfd" && DIR="$_gfd" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 2>&1 || true )"
  ( cd "$_gfd" && DIR="$_gfd" run_ceremony_binding "$_tmp/changed-cp" --scope PR-1 ) >/dev/null 2>&1 \
    && _ggot_rc=0 || _ggot_rc=$?
  if [ "$_ggot_rc" = 0 ]; then
    echo "FAIL $_gln: $_gdesc should FAIL but PASSed"; _fails=$((_fails+1)); return 0
  fi
  if [ "$_ggot_rc" != "$_gexp_rc" ]; then
    echo "FAIL $_gln: $_gdesc exited rc=$_ggot_rc, expected rc=$_gexp_rc (1 = WAITING/yellow, 2 = anomaly/red)"
    _fails=$((_fails+1))
  fi
  case "$_gout" in
    *"$_gexp"*)
      case "$_gout" in
        *"(gate: governance)"*) echo "PASS $_gln: $_gdesc -> FAIL naming '$_gexp', adjudicated by the GOVERNANCE arm" ;;
        *) echo "FAIL $_gln: the verdict names '$_gexp' but NOT '(gate: governance)' — the leg cannot tell which arm refused, so it would pass on a design-arm message: $_gout"
           _fails=$((_fails+1)) ;;
      esac ;;
    *) echo "FAIL $_gln: FAILed for the WRONG reason — expected '$_gexp', got: $_gout"
       _fails=$((_fails+1)) ;;
  esac
}

# ---- selftest helpers. BELOW the marker DELIBERATELY: the CI non-vacuity sweep mutates only lines
# ABOVE the selftest() marker, so a kill-assertion helper placed above it would be neutered along with
# the code it is meant to police, and the selftest would go vacuous. (writing-conformance-check-selftests)
#
# _mkbare <dir> — a repo with one commit and NO notes ref at all (leg 2's shape). Hermetic: its verdict
# cannot be changed by whatever the surrounding repository's GO ledger happens to contain.
_mkbare() {
  mkdir -p "$1"
  (
    cd "$1" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; git commit -q -m fixture >/dev/null 2>&1
  )
}

# _mklink <dir> — a fixture whose basis is a TRACKED SYMLINK pointing outside the repository.
_mklink() {
  # `docs/architecture`, not `docs` — the basis must satisfy CB_DESIGN_GLOB, and if this mkdir is wrong
  # the `ln -s` below fails, which under `set -e` aborts the ENTIRE selftest with no diagnostic at all
  # (third time that failure mode has bitten in this file; it presents as a short run, not an error).
  _d="$1"; mkdir -p "$_d/docs/architecture" "$_d/../outside-$$"
  printf '%s\n' '# Outside' 'content that lives outside the repository and appears in no diff' \
    > "$_d/../outside-$$/notes.md"
  (
    cd "$_d" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture
    printf 'fixture repo\n' > README.md
    ln -s "../../../outside-$$/notes.md" docs/architecture/d-design.md 2>/dev/null
    git add -A 2>/dev/null; git commit -q -m fixture >/dev/null 2>&1
    printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" \
      "scope: PR-1" "approved-by: Fixture Human [committer]" "approved-sha: $(git rev-parse HEAD)" \
      "change-class: control-plane" "basis: docs/architecture/d-design.md" \
      | git notes --ref=promotions add -f -F - HEAD 2>/dev/null
  )
}



# _mkfix2 <dir> <defective:lower|higher|both> — TWO commits, EACH carrying a 'gate: design' record
# with the SAME scope key (PR-1): the #509 wedge shape. `git notes list` iterates in annotated-SHA
# order (measured 2026-08-08, insertion-order-independent), so 'lower' plants the DEFECTIVE record
# where the old first-match break examined it FIRST and the valid record was shadowed; 'higher' is
# the reverse; 'both' makes every match defective. The defective shape is leg14's (no approved-by
# line). Writes .valid-sha / .defective-sha(s) files for the legs' assertions — those are written
# AFTER the commits, so they stay untracked and cannot disturb the fixture's diff.
_mkfix2() {
  _d2="$1"; _w2="$2"
  mkdir -p "$_d2/docs/architecture"
  (
    cd "$_d2" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid
    git config user.name Fixture
    # Same substance shape as _mkfix's `real` (>= 8 non-blank lines under a heading) — the valid
    # record must clear obl_is_placeholder, or these legs silently test the floor instead.
    printf '%s\n' \
      '# Design — fixture' '' '## Approach' \
      'The gate derives the change class from the single hardened authority and refuses to' \
      'classify a change-set it cannot read. The trade-off is that a stricter refusal costs' \
      'an operator an explicit re-record when the base is unreachable, which is the fail-safe' \
      'direction and the one this kit takes everywhere else.' \
      'Identification rides on the GO record rather than a registry, so the binding claim' \
      'here is non-trivial instead of vacuously true of every document in history.' \
      '## Honest ceiling' \
      'Proves existence and record binding only; it does not prove the design is sound.' \
      > docs/architecture/d-design.md
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null
    git -c user.email=fixture@example.invalid -c user.name=Fixture commit -q -m fixture >/dev/null 2>&1
    _c1=$(git rev-parse HEAD)
    printf 'Amended: a second commit touching the artifact.\n' >> docs/architecture/d-design.md
    git add -A 2>/dev/null
    git -c user.email=fixture@example.invalid -c user.name=Fixture commit -q -m fixture2 >/dev/null 2>&1
    _c2=$(git rev-parse HEAD)
    # POSIX-portable lexicographic order (SC3012: `\<` in [ ] is undefined in POSIX sh —
    # CI's shellcheck flags it; a newer local one did not. LC_ALL=C pins the collation.)
    _lo=$(printf '%s\n%s\n' "$_c1" "$_c2" | LC_ALL=C sort | head -n 1)
    if [ "$_lo" = "$_c1" ]; then _hi="$_c2"; else _hi="$_c1"; fi
    _note2() { # <commit> <defective:1|0> — both commits touch the basis, so approved-sha binds
      if [ "$2" = 1 ]; then _ap2="x-no-approver: (this record carries no approved-by line)"; else _ap2="approved-by: Fixture Human [committer]"; fi
      printf '%s\n' "record: promotion GO (approve->execute->log)" \
        "gate: design" "scope: PR-1" "$_ap2" "approved-sha: $1" \
        "change-class: control-plane" "basis: docs/architecture/d-design.md" \
        | git notes --ref=promotions add -f -F - "$1" 2>/dev/null
    }
    case "$_w2" in
      (lower)  _note2 "$_lo" 1; _note2 "$_hi" 0
               printf '%s\n' "$_lo" > .defective-sha; printf '%s\n' "$_hi" > .valid-sha ;;
      (higher) _note2 "$_hi" 1; _note2 "$_lo" 0
               printf '%s\n' "$_hi" > .defective-sha; printf '%s\n' "$_lo" > .valid-sha ;;
      (both)   _note2 "$_c1" 1; _note2 "$_c2" 1
               printf '%s\n%s\n' "$_c1" "$_c2" > .defective-shas ;;
    esac
  )
}

# _mkcontain <dir> <scope> — the Δ2 CONTAINMENT fixture: a record whose scope key MATCHES and whose
# approved-sha TOUCHES the basis, but whose approved commit is NOT in the graded head's history.
# Shape: c1 authors the design doc; a side branch adds c2, which also touches it; HEAD is then
# detached back at c1 and the note is written on c2. So every other leg of check_design_record
# passes and CONTAINMENT is the ONLY thing that can refuse — the fixture differs from the passing
# case in exactly one respect, which is this file's own hard-won rule (leg 3 / leg 5's tautologies).
# This is the reused-branch-name hazard in miniature: the record is real, it is simply not ours.
_mkcontain() {
  _dc="$1"; _scc="$2"
  mkdir -p "$_dc/docs/architecture"
  (
    cd "$_dc" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture
    # >= 8 non-blank lines under a heading, or obl_is_placeholder fires the FLOOR signal and this
    # leg silently tests the substance floor instead of containment.
    printf '%s\n' \
      '# Design — fixture' '' '## Approach' \
      'The gate derives the change class from the single hardened authority and refuses to' \
      'classify a change-set it cannot read. The trade-off is that a stricter refusal costs' \
      'an operator an explicit correction when the base is unreachable, which is the fail-safe' \
      'direction and the one this kit takes everywhere else.' \
      'Identification rides on the GO record rather than a registry, so the binding claim' \
      'here is non-trivial instead of vacuously true of every document in history.' \
      '## Honest ceiling' \
      'Proves existence and record binding only; it does not prove the design is sound.' \
      > docs/architecture/d-design.md
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; git commit -q -m fixture >/dev/null 2>&1
    _cc1=$(git rev-parse HEAD)
    printf 'A second commit on the OTHER branch, touching the artifact.\n' >> docs/architecture/d-design.md
    git add -A 2>/dev/null; git commit -q -m fixture-elsewhere >/dev/null 2>&1
    _cc2=$(git rev-parse HEAD)
    printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" \
      "scope: $_scc" "approved-by: Fixture Human [committer]" "approved-sha: $_cc2" \
      "change-class: control-plane" "basis: docs/architecture/d-design.md" \
      | git notes --ref=promotions add -f -F - "$_cc2" 2>/dev/null
    # Graded head goes BACK to c1, which does not contain c2.
    git checkout -q --detach "$_cc1"
  )
}

# _mkbase <dir> <shape> <scope> — the Δ2 LEG 2 fixtures ("not already integrated"). Each shape differs
# from the PASSING one (`onbranch`) in exactly ONE respect — WHERE the approved commit sits relative to
# the base — so a leg can only fail for the reason it names (this file's hard-won rule; see leg 3/leg 5).
#   integrated  the historic branch was MERGED/REBASED into the base, so its approved commit is on the
#               MAINLINE; a NEW branch REUSES the name and carries no fresh record. THE MEASURED CLASS.
#   onbranch    our own compliant flow: the approved commit is on the branch, not in the base.
#   forkpoint   the GO was recorded at the merge-base itself (branched, then recorded at the fork point).
#   nobase      no base is resolvable at all: no remote, and the sole branch is named neither
#               main nor master, so the derived ladder finds nothing.
# ⚠️ THE DEFAULT BRANCH NAME IS SET EXPLICITLY, BEFORE THE FIRST COMMIT. `git init` honours the user's
# init.defaultBranch, so a developer configured to `master` (or anything else) would otherwise build a
# DIFFERENT fixture than CI does — and these legs turn on precisely whether that ref resolves. Same
# class as the PROMOTION_NOTES_REF / CB_DESIGN_GLOB pins at the top of selftest().
_mkbase() {
  _dz="$1"; _shz="$2"; _scz="$3"
  mkdir -p "$_dz/docs/architecture"
  (
    cd "$_dz" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture
    case "$_shz" in
      nobase) git symbolic-ref HEAD refs/heads/sole ;;
      *)      git symbolic-ref HEAD refs/heads/main ;;
    esac
    # >= 8 non-blank lines under a heading, or obl_is_placeholder fires the FLOOR signal and these
    # legs silently test the substance floor instead of containment.
    _mkbase_doc() {
      printf '%s\n' \
        '# Design — fixture' '' '## Approach' \
        'The gate derives the change class from the single hardened authority and refuses to' \
        'classify a change-set it cannot read. The trade-off is that a stricter refusal costs' \
        'an operator an explicit correction when the base is unreachable, which is the fail-safe' \
        'direction and the one this kit takes everywhere else.' \
        'Identification rides on the GO record rather than a registry, so the binding claim' \
        'here is non-trivial instead of vacuously true of every document in history.' \
        '## Honest ceiling' \
        'Proves existence and record binding only; it does not prove the design is sound.' \
        > docs/architecture/d-design.md
    }
    _mkbase_note() {   # <approved-sha>
      printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" \
        "scope: $_scz" "approved-by: Fixture Human [committer]" "approved-sha: $1" \
        "change-class: control-plane" "basis: docs/architecture/d-design.md" \
        | git notes --ref=promotions add -f -F - "$1" 2>/dev/null
    }
    printf 'fixture repo\n' > README.md
    case "$_shz" in
      integrated)
        git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
        # The APPROVED commit, landing on the MAINLINE — a historic branch's design commit after its
        # merge/rebase into the base, which is what makes it reachable from every later branch.
        _mkbase_doc
        git add -A 2>/dev/null; git commit -q -m "historic design, integrated into the base" >/dev/null 2>&1
        _bz_a=$(git rev-parse HEAD)
        git checkout -q -b feat/reused
        printf 'unrelated new work\n' > work.txt
        git add -A 2>/dev/null; git commit -q -m "new work on the REUSED branch name" >/dev/null 2>&1
        _mkbase_note "$_bz_a" ;;
      onbranch)
        git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
        git checkout -q -b feat/new
        _mkbase_doc
        git add -A 2>/dev/null; git commit -q -m "this slice's design, ON the branch" >/dev/null 2>&1
        _mkbase_note "$(git rev-parse HEAD)" ;;
      forkpoint)
        _mkbase_doc
        git add -A 2>/dev/null; git commit -q -m "base, touching the artifact" >/dev/null 2>&1
        _bz_f=$(git rev-parse HEAD)
        git checkout -q -b feat/fork
        printf 'work after the fork\n' > work.txt
        git add -A 2>/dev/null; git commit -q -m "work" >/dev/null 2>&1
        _mkbase_note "$_bz_f" ;;
      nobase)
        git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
        _mkbase_doc
        git add -A 2>/dev/null; git commit -q -m "design on the sole branch" >/dev/null 2>&1
        _mkbase_note "$(git rev-parse HEAD)" ;;
    esac
  )
}

# _mkbigrec <dir> <scope> — a single scope-matching record whose body is far past the render's 8 KB
# total bound (B2's measured volume attack in miniature: the real one emitted 1,601,670 bytes).
_mkbigrec() {
  _db="$1"; _scb="$2"
  mkdir -p "$_db"
  (
    cd "$_db" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture
    git commit -q --allow-empty -m fixture >/dev/null 2>&1
    { printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" "scope: $_scb"
      awk 'BEGIN { s = ""; for (i = 0; i < 1000; i++) s = s "A"; for (j = 0; j < 40; j++) print "pad-" j ": " s }'
    } | git notes --ref=promotions add -f -F - HEAD 2>/dev/null
  )
}

# _mkfix <dir> <gate> <basis> <doc-kind>
#   doc-kind: real = a filled design doc . stub = an unfilled template . none = no doc at all
_mkfix() {
  _d="$1"; _gate="$2"; _basis="$3"; _kind="$4"
  _sc="${_scope:-PR-1}"; _lb="${_label:-committer}"; _ao="${_asha_override:-}"
  # _label=NONE builds a record with NO approved-by line at all (leg 14's shape).
  if [ "$_lb" = NONE ]; then _apline="x-no-approver: (this record carries no approved-by line)"
  else _apline="approved-by: Fixture Human [$_lb]"; fi
  mkdir -p "$_d/docs/architecture"
  (
    cd "$_d" || exit 1
    git init -q 2>/dev/null
    # ⚠️ PIN THE DEFAULT BRANCH BEFORE THE FIRST COMMIT (C8; _mkbase already does this, for its own
    # reason). `git init` honours the user's init.defaultBranch, so this fixture is born on `main`
    # locally and `master` on a stock CI runner — and promotion-readiness.sh resolves its base as
    # `origin/main` then `main` ONLY. On `master` the base is UNRESOLVABLE, so any leg that reaches
    # the governance diff-shape guard would red for the RUNNER's configuration instead of the
    # fixture's shape. Behaviourally inert for the 51 pre-C8 legs (their class comes from a listing,
    # and the containment ladder resolves `main` here exactly as it resolved `master` before).
    git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    git config user.email fixture@example.invalid
    git config user.name Fixture
    # `real` must clear obl_is_placeholder's SUBSTANCE FLOOR: >= OBL_MIN_SUBSTANCE_LINES (8) non-blank
    # lines under at least one markdown heading. Measured during T2 — a 5-line fixture read
    # PLACEHOLDER(floor), which is the detector working correctly, not a defect. Keep this >= 8 or leg 4
    # silently stops proving the PASS path.
    case "$_kind" in
      real) printf '%s\n' \
              '# Design — fixture' '' '## Approach' \
              'The gate derives the change class from the single hardened authority and refuses to' \
              'classify a change-set it cannot read. The trade-off is that a stricter refusal costs' \
              'an operator an explicit re-record when the base is unreachable, which is the fail-safe' \
              'direction and the one this kit takes everywhere else.' \
              'Identification rides on the GO record rather than a registry, so the ordering claim' \
              'below is non-trivial instead of vacuously true of every document in history.' \
              '## Honest ceiling' \
              'Proves existence and commit-graph order only; it does not prove the design is sound,' \
              'and a rebase can manufacture the ordering it checks.' \
              > docs/architecture/d-design.md ;;
    # `stub` must CLEAR the substance floor and still be caught by the template signal — otherwise it
    # fires `floor` and becomes a duplicate of the `thin` fixture, testing one signal twice while
    # leaving the other unproven. That is exactly what happened on first write (measured: leg 6 fired
    # PLACEHOLDER(floor)), and it is why every negative leg asserts its verdict text. Needs >= 8
    # non-blank lines under a heading AND >= 3 stub markers (Signal 2's threshold).
    # Stub markers use OBL_DEFAULT_STUB_PATTERN's ACTUAL vocabulary ([summary]/[threat]/[why]), not an
    # invented one. Measured on first write: `[attach]` is NOT in the default pattern, so a fixture full
    # of it read FILLED and leg 6 passed while claiming to prove stub rejection — the third tautology
    # this file produced. >= 3 markers (Signal 2's threshold) and >= 8 non-blank lines (the floor), so
    # the TEMPLATE signal is the one under test and not the floor.
      stub) printf '%s\n' \
              '# Design' '' '## Approach' \
              '[summary]' '[threat]' '[why]' \
              'Filler prose so the record clears the substance floor and the template signal is the' \
              'one under test here, rather than the floor signal the thin fixture exercises.' \
              'This line and the next exist only to put the record above the eight-line minimum.' \
              '## Honest ceiling' '[summary]' \
              > docs/architecture/d-design.md ;;
      thin) printf '%s\n' '# Design' '' '## Approach' 'One real sentence, no stub vocabulary at all.' \
              > docs/architecture/d-design.md ;;
    esac
    # ALWAYS produce a commit, even for `none`. Without this the `none` fixture had nothing to commit,
    # so it had no HEAD, so `git notes add` failed, so there was no GO record at all — and leg 5 then
    # FAILed for LEG 2's reason ("no record") while claiming to prove "basis names an untracked path".
    # Second instance of the tautological-leg class in this file (see leg 3); a leg must fail for the
    # reason it names, so the fixture has to differ from the passing case in exactly ONE respect.
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null
    git commit -q -m "fixture" >/dev/null 2>&1
    # approved-sha shapes: default = the commit that authored the basis (HEAD);
    # BASE = an empty commit that touches nothing (leg18); NONE = omit the line (leg19).
    case "$_ao" in
      BASE) git commit -q --allow-empty -m "unrelated" >/dev/null 2>&1
            _ashaline="approved-sha: $(git rev-parse HEAD)" ;;
      SHORT) _ashaline="approved-sha: $(git rev-parse --short HEAD)" ;;
      SYMBOLIC) _ashaline="approved-sha: HEAD" ;;
      NONE) _ashaline="x-no-approved-sha: (this record carries no approved-sha line)" ;;
      *)    _ashaline="approved-sha: $(git rev-parse HEAD)" ;;
    esac
    printf '%s\n' "record: promotion GO (approve->execute->log)" \
      "gate: $_gate" "scope: $_sc" "$_apline" "$_ashaline" \
      "change-class: control-plane" "basis: $_basis" \
      | git notes --ref=promotions add -f -F - HEAD 2>/dev/null
  )
  # THE AUTHORITY COPY (C8), written AFTER the commit so it stays UNTRACKED and therefore never
  # appears in the fixture's own change-set. It exists so a leg may run with this fixture as $DIR —
  # then `promotion-readiness.sh` (which cd's to its own ../) derives THIS repo rather than the kit's
  # working tree. Copied unconditionally, defensively: a governance leg that fell through to the
  # guard without it would silently grade the kit's branch and its verdict would be an artifact of
  # whatever the builder happened to have staged.
  mkdir -p "$_d/conformance" "$_d/.claude/hooks"
  cp "$DIR/conformance/promotion-readiness.sh" "$_d/conformance/promotion-readiness.sh"
  # `if`, never `[ … ] && cp`: a false test makes the whole && list non-zero, and under `set -e` that
  # kills the selftest mid-list with no diagnostic (this file's third-most-expensive failure mode).
  if [ -f "$DIR/.claude/hooks/guard-core.sh" ]; then
    cp "$DIR/.claude/hooks/guard-core.sh" "$_d/.claude/hooks/guard-core.sh"
  fi
  return 0
}

# ---- C8 GOVERNANCE FIXTURES ---------------------------------------------------------------------
#
# _mkgov <dir> <shape> — the governance-arm fixtures. TWO-BRANCH BY CONSTRUCTION (the legB11
# fork-shape precedent), and that is the load-bearing property, not a convenience: the diff-shape
# guard's whole claim is about the REAL derivation, so a fixture that handed the leg a listing would
# prove the listing, not the production path (vet HIGH-2 — the C7 vacuity class aimed at this very
# design's core leg). Each fixture therefore carries its own COMMITTED copy of the derivation
# authority + the guard core, is born on `main`, forks to `gov`, and lets
# `promotion-readiness.sh --changed-files` walk merge-base(main, HEAD)...HEAD for real.
#
# Shapes — each differs from the PASSING one in exactly ONE respect, so a leg can only fail for the
# reason it names (this file's hard-won rule; see leg 3 / leg 5):
#   conforming   the branch touches every member of the governance set except CB_DESIGN_GLOB, and
#                nothing else. The positive anchor — and because it exercises every other member, DELETING a member from
#                _gov_path_in_set REDs it, which is what keeps the enumeration honest.
#   recordscripts conforming + scripts and agent-instruction files in the record dirs (x.sh, CLAUDE.md,
#                nested AGENTS.md).
#   escapes      conforming + `conformance/x.sh`. THE SLICE'S THESIS: a valid governance record must
#                not carry a control-plane payload.
#   rename       `git mv .github/workflows/ci.yml docs/kit-internals/meta-control.md` — the destination is
#                IN the set and the source is not. With rename detection on (pinned in the fixture's
#                own config) the default derivation emits the destination ALONE and the workflow
#                deletion vanishes; only the authority's `--no-renames` keeps the source visible.
#   composition  escapes + a SECOND, defective design record on the same scope key: the B7
#                adjudicate-all rider must not let a governance record and a design record launder
#                each other into a pass.
#   nobase       no `main`, no origin: the change-set is UNDERIVABLE, which must fail CLOSED.
_mkgov() {
  _dv="$1"; _shv="$2"
  mkdir -p "$_dv/conformance" "$_dv/.claude/hooks" "$_dv/docs/architecture" "$_dv/docs/governance" \
           "$_dv/docs/kit-internals" "$_dv/skills/design" "$_dv/.github/workflows" \
           "$_dv/docs/plans" "$_dv/docs/reviews"
  _inh_authority "$_dv" || { echo "FAIL GOV-AUTH: the authority copy into $_dv failed (SWAS-741: guard-core is required)"; _fails=$((_fails+1)); }
  (
    cd "$_dv" || exit 1
    git init -q 2>/dev/null
    # `nobase` is the ONE shape whose branch name matters: neither `main` nor `master` exists, and
    # there is no remote, so promotion-readiness's base ladder finds nothing at all.
    case "$_shv" in
      nobase) git symbolic-ref HEAD refs/heads/sole ;;
      *)      git symbolic-ref HEAD refs/heads/main ;;
    esac
    git config user.email fixture@example.invalid; git config user.name Fixture
    # PIN RENAME DETECTION ON in the fixture's OWN config (local outranks global), or the `rename`
    # leg's premise evaporates on a host configured with diff.renames=false: the unfixed derivation
    # would emit both paths anyway and the leg would pass while proving nothing. Same pin, same
    # reason, as promotion-readiness-wired.sh's mkrepo_mv.
    git config diff.renames true
    _gov_art() {   # >= 8 non-blank lines under a heading, or obl_is_placeholder fires FLOOR and the
                   # leg silently tests the substance floor instead of the arm it names
      printf '%s\n' \
        '# Meta-control panel 41 — the sitting record' '' '## Verdict' \
        'GO-WITH-CONDITIONS. The panel adjudicated the cadence, the two ledgers and the routing of' \
        'every finding to a boarded row, and recorded the rulings the owner gave in the sitting.' \
        'Ledger 1 (verified-as-quality) and Ledger 2 (fix-forward) are both reproduced below, ranked,' \
        'with the workstream each finding was routed to and the row that now carries it.' \
        'The freshness marker and the verdict log are updated in the same change, which is what makes' \
        'this a governance-record change rather than a design one.' \
        '## Honest ceiling' \
        'A panel record binds the sitting, not the quality of the judgments made in it.' \
        > docs/architecture/2026-08-15-meta-control-41.md
    }
    printf 'fixture repo\n' > README.md
    printf 'name: ci\non: [push]\njobs: {}\n' > .github/workflows/ci.yml
    git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
    case "$_shv" in
      nobase) : ;;                       # stay on `sole`: there is no base to fork from
      *)      git checkout -q -b gov ;;
    esac
    _gov_art
    case "$_shv" in
      rename)
        # ONE escaping path and one in-set destination: the source must NOT be re-created, or the
        # derivation would see a modify instead of the delete this leg is about.
        git mv .github/workflows/ci.yml docs/kit-internals/meta-control.md ;;
      *)
        # EVERY member of the governance set (the meta-control glob is the artifact above;
        # CB_DESIGN_GLOB is not exercised), so the positive anchor proves the whole enumeration rather than one lucky member.
        printf '%s\n' '- [x] GOVERNANCE-ROW — boarded by the panel' >> BACKLOG.md
        printf '%s\n' '- D-240815-1 — a ruling recorded at the sitting' >> docs/governance/DECISIONS.md
        printf '%s\n' 'v3.220.0 GO-WITH-CONDITIONS' > docs/governance/.meta-control-last
        printf '%s\n' '2026-08-15 · v3.220.0 · cadence · full · GO-WITH-CONDITIONS · panel 41' \
          >> docs/governance/meta-control-log.md
        printf '%s\n' '# Meta-control' 'The panel ceremony, amended at the sitting.' \
          > docs/kit-internals/meta-control.md
        printf '%s\n' '# Skill — design' 'Amended at the sitting: a governance GO names its panel artifact.' \
          > skills/design/SKILL.md
        printf '%s\n' '# Plan — panel 41 disposition' 'Tasks recorded at the sitting.' \
          > docs/plans/2026-08-15-meta-control-41-disposition.md
        printf '%s\n' '# Review — panel 41 disposition' 'Verdict recorded at the sitting.' \
          > docs/reviews/2026-08-15-meta-control-41-disposition.md ;;
    esac
    case "$_shv" in
      recordscripts)
        # THE OTHER ESCAPE: a script dropped into a record directory. `.md`-only members keep it out.
        printf '#!/bin/sh\necho "a script in a record directory"\n' > docs/plans/2026-08-15-x.sh
        printf '#!/bin/sh\necho "a script in a record directory"\n' > docs/reviews/2026-08-15-x.sh
        # Agent-instruction names: an undated direct child, and nested ones (A1).
        mkdir -p docs/reviews/a docs/reviews/2026-08-15-a docs/plans/2026-08-15-a
        printf '# agent instructions\n' > docs/plans/CLAUDE.md
        printf '# agent instructions\n' > docs/reviews/CLAUDE.md
        printf '# agent instructions\n' > docs/plans/2026-08-15-a/CLAUDE.md
        printf '# agent instructions\n' > docs/reviews/a/AGENTS.md
        # A DATED nested name: only the nested arm (not the date prefix) keeps this one out.
        printf '# agent instructions\n' > docs/reviews/2026-08-15-a/AGENTS.md ;;
    esac
    case "$_shv" in
      escapes|composition)
        # THE PAYLOAD THAT MUST NOT RIDE: a control-plane file, outside the set.
        printf '#!/bin/sh\necho "a routed cure that belongs in its own slice"\n' > conformance/x.sh ;;
    esac
    git add -A 2>/dev/null; git commit -q -m "governance sitting" >/dev/null 2>&1
    _gv_a=$(git rev-parse HEAD)
    printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: governance" \
      "scope: PR-1" "approved-by: Fixture Human [committer]" "approved-sha: $_gv_a" \
      "change-class: control-plane" "basis: docs/architecture/2026-08-15-meta-control-41.md" \
      | git notes --ref=promotions add -f -F - "$_gv_a" 2>/dev/null
    if [ "$_shv" = composition ]; then
      # A SECOND commit (one note per commit) touching the artifact, carrying a DEFECTIVE design
      # record on the SAME scope key: leg14's shape (no approved-by line).
      printf 'The sitting record, amended.\n' >> docs/architecture/2026-08-15-meta-control-41.md
      git add -A 2>/dev/null; git commit -q -m "sitting amendment" >/dev/null 2>&1
      _gv_b=$(git rev-parse HEAD)
      printf '%s\n' "record: promotion GO (approve->execute->log)" "gate: design" \
        "scope: PR-1" "change-class: control-plane" "approved-sha: $_gv_b" \
        "basis: docs/architecture/2026-08-15-meta-control-41.md" \
        | git notes --ref=promotions add -f -F - "$_gv_b" 2>/dev/null
    fi
  )
}

# _mkreplay <dir> — the DURABLE PIN for the live defect (vet MED-3). The record body below is the
# ledger's `1d9f0afa` REPLAYED byte-for-byte at 10 lines (the `approved-by` identity was later
# de-identified for PUBLIC-DEIDENTIFICATION, so the exact byte count has drifted from the original
# 536 read off the note blob 2f2f392c on refs/notes/promotions — nothing in this selftest asserts a
# byte count, only the shape below): a `gate: design` GO whose basis is a meta-control artifact —
# the exact workaround shape this arm retires. It must STAY defective forever, which is why the
# durable evidence is this fixture and not a one-time run against the live ledger.
# The approved-sha is the real one and does NOT resolve here, deliberately: the basis-glob leg fires
# BEFORE the sha is resolved, so the leg asserts the defect it names and the body stays unedited.
_mkreplay() {
  _dr="$1"
  mkdir -p "$_dr/docs/architecture" "$_dr/conformance" "$_dr/.claude/hooks"
  # The authority copy (as _mkfix and _mkgov carry): this leg runs with the fixture as $DIR, so the
  # CLASS derivation must resolve here too — without it the run dies at "change-class is UNDERIVABLE"
  # and the leg would assert the wrong refusal (measured on first write, exactly as leg 3 warns).
  _inh_authority "$_dr" || { echo "FAIL REPLAY-AUTH: the authority copy into $_dr failed (SWAS-741: guard-core is required)"; _fails=$((_fails+1)); }
  (
    cd "$_dr" || exit 1
    git init -q 2>/dev/null
    git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    git config user.email fixture@example.invalid; git config user.name Fixture
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; git commit -q -m fixture >/dev/null 2>&1
    printf '%s\n' \
      'record: promotion GO (approve->execute->log)' \
      'approved-sha: 1d9f0afaf756c8d51cbf118d6f97665fbaf2be5a' \
      'approved-by: Octo Cat [committer]' \
      'gate: design' \
      'rung: integration' \
      'change-class: control-plane' \
      'scope: PR-517' \
      'approval-token: "GO on the panel-39 sitting record — the five D-240811-2 rulings were given by the owner in-session 2026-08-11 (three as owner-lens revisions) and the owner has approved PR 517; orchestrator-recorded per D-240805-4."' \
      'basis: docs/architecture/2026-08-11-meta-control-39.md' \
      'recorded-at: 2026-08-11T21:48:47Z' \
      | git notes --ref=promotions add -f -F - HEAD 2>/dev/null
  )
}

# ---- SWAS-392 inherited-design fixtures and kill assertions (BELOW the marker, for the usual reason).
#
# _mkinh <dir> — the inherited-design fixture. Shape (the passing one, IN1):
#   main:  base, then M (a "forge squash" commit, committer GitHub) carrying the design D at blob B.
#   side:  base, then P — the owner's GO'd design commit, which also carries D at blob B and has a
#          [committer] design record (a parent) whose go-by and token the child must quote.
#   feat:  from M. Plan commit C1 (the CHILD record's key, NON-HEAD), then head C2 (touches
#          conformance/x.sh, so the production entry also derives control-plane from this tree).
# Knobs are globals `_ih_*` read here with `${var-default}` (an EMPTY value is meaningful) and unset
# again at the end, so one cell's knob cannot leak into the next. Each cell changes ONE respect.
_ih_reset() {
  unset _ih_where _ih_edit _ih_pnote _ih_pbasis _ih_pgate _ih_plabel _ih_pby _ih_pgoby _ih_ptok \
        _ih_pasha _ih_ptouch _ih_psymlink _ih_pat _ih_pclass _ih_prec _ih_cbasis _ih_ctok _ih_cgoby \
        _ih_cwhere _ih_rename _ih_cpad _ih_pexec _ih_starfile _ih_hexbranch _ih_many _ih_cbad
}
_ih_doc() {   # the design D: >= 8 non-blank lines under a heading, or the substance floor fires instead
  mkdir -p "$(dirname "$1")"
  printf '%s\n' \
    '# Design — fixture' '' '## Approach' \
    'The gate derives the change class from the single hardened authority and refuses to' \
    'classify a change-set it cannot read. The trade-off is that a stricter refusal costs' \
    'an operator an explicit correction when the base is unreachable, which is the fail-safe' \
    'direction and the one this kit takes everywhere else.' \
    'Identification rides on the GO record rather than a registry, so the binding claim' \
    'here is non-trivial instead of vacuously true of every document in history.' \
    '## Honest ceiling' \
    'Proves existence and record binding only; it does not prove the design is sound.' \
    > "$1"
}
_ih_commit() {   # <message> [committer name] [committer email]
  GIT_COMMITTER_NAME="${2:-Fixture Human}" GIT_COMMITTER_EMAIL="${3:-fixture@example.invalid}" \
    git commit -q -m "$1" >/dev/null 2>&1
}
_mkinh() {
  _hd="$1"; mkdir -p "$_hd"
  (
    cd "$_hd" || exit 1
    _hdm="docs/architecture/d-design.md"
    git init -q 2>/dev/null
    git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    git config user.email fixture@example.invalid; git config user.name Fixture
    git config commit.gpgsign false; git config diff.renames true
    mkdir -p docs/architecture docs/plans conformance
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; _ih_commit base
    _hb=$(git rev-parse HEAD)
    # ---- the owner's GO'd design commit P, on a side branch the head does not contain
    git checkout -q -b side
    mkdir -p docs/architecture
    _hspecial=0
    if [ "${_ih_psymlink-0}" = 1 ] || [ "${_ih_pexec-0}" = 1 ]; then
      # ONLY the mode differs from the head's copy (M1): the SAME blob, entered with another mode
      # straight into the index (no worktree file, so `git add -A` must not run for this commit).
      _hspecial=1; _ih_doc .git/ih-doc; _hblob=$(git hash-object -w .git/ih-doc)
      _hmode=120000; if [ "${_ih_pexec-0}" = 1 ]; then _hmode=100755; fi
      git update-index --add --cacheinfo "$_hmode,$_hblob,$_hdm"
    else
      _ih_doc "$_hdm"
    fi
    if [ "${_ih_ptouch-1}" = 0 ]; then
      git add -A 2>/dev/null; _ih_commit "D, before the parent"
      printf 'other\n' > other.txt
    fi
    if [ "$_hspecial" = 0 ]; then git add -A 2>/dev/null; fi
    _ih_commit parent
    _hp=$(git rev-parse HEAD)
    # ---- the branch: D arrives through main (a forge squash) or is added by the branch itself
    git checkout -q main
    _hm=""
    case "${_ih_where-main}" in
      main)
        _ih_doc "$_hdm"; git add -A 2>/dev/null
        _ih_commit "squash: the design lands on main" GitHub noreply@github.com
        _hm=$(git rev-parse HEAD)
        git checkout -q -b feat ;;
      *)
        git checkout -q -b feat
        _ih_doc "$_hdm"; git add -A 2>/dev/null; _ih_commit "the branch carries the design" ;;
    esac
    if [ "${_ih_edit-0}" = 1 ]; then
      printf 'A later edit to the design.\n' >> "$_hdm"; git add -A 2>/dev/null; _ih_commit "edit D"
    fi
    if [ "${_ih_rename-0}" = 1 ]; then
      git mv "$_hdm" docs/architecture/d2-design.md; _ih_commit "rename D to D2"
    fi
    if [ "${_ih_starfile-0}" = 1 ]; then   # a LITERAL file named with `*`: glob magic would match D through it
      _ih_doc 'docs/architecture/*-design.md'; git add -A 2>/dev/null; _ih_commit "a literal star file"
    fi
    mkdir -p docs/plans conformance
    printf '# plan\n' > docs/plans/p.md; git add -A 2>/dev/null; _ih_commit plan
    _hc1=$(git rev-parse HEAD)
    git checkout -q -b side2 "$_hb"; printf 's\n' > s2.txt; git add -A 2>/dev/null; _ih_commit side2
    _hs2=$(git rev-parse HEAD)
    git checkout -q feat
    _hn=0; : > .git/ih-many
    while [ "$_hn" -lt "${_ih_many-0}" ]; do   # N more non-head commits, each the key of one inherited child
      _hn=$((_hn+1)); git commit -q --allow-empty -m "m$_hn" >/dev/null 2>&1
      git rev-parse HEAD >> .git/ih-many
    done
    printf '#!/bin/sh\necho x\n' > conformance/x.sh; git add -A 2>/dev/null; _ih_commit head
    _hc2=$(git rev-parse HEAD)
    # ---- the parent record. P is the side commit, or M for the forge-parent cells.
    _hpar="$_hp"; if [ "${_ih_pat-side}" = M ]; then _hpar="$_hm"; fi
    _hpw=$(git rev-parse --short=12 "$_hpar")
    if [ -n "${_ih_hexbranch-}" ]; then git branch "$_ih_hexbranch" "$_hpar" 2>/dev/null; fi   # F-3: a ref named like hex
    _hsub() { printf '%s' "$1" | sed "s/@P@/$_hpw/g"; }
    _hgoby="${_ih_pgoby-owner (Fixture) [self-asserted]}"
    _hptok="${_ih_ptok-GO the design}"
    if [ "${_ih_pnote-1}" = 1 ]; then
      case "${_ih_pasha-}" in '') _hpa="$_hpar" ;; @OTHER@) _hpa="$_hb" ;; *) _hpa="$_ih_pasha" ;; esac
      case "${_ih_pgate-design}" in
        design+governance) _hg1="gate: design"; _hg2="gate: governance" ;;
        *) _hg1="gate: ${_ih_pgate-design}"; _hg2="rung: integration" ;;
      esac
      printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_hpa" \
        "approved-by: ${_ih_pby-Fixture Human} [${_ih_plabel-committer}]" "go-by: $_hgoby" \
        "$_hg1" "$_hg2" "change-class: ${_ih_pclass-control-plane}" "kit-row: SWAS-PARENT" \
        "scope: branch/parent-x" "approval-token: \"$_hptok\"" \
        "basis: $(_hsub "${_ih_pbasis-$_hdm}")" "recorded-at: ${_ih_prec-2026-10-24T16:49:20Z}" \
        | git notes --ref=promotions add -f -F - "$_hpar" 2>/dev/null
    fi
    # ---- the child record, keyed on a NON-HEAD commit (the plan commit by default)
    case "${_ih_cwhere-plan}" in
      main) _hck="$_hm" ;; side) _hck="$_hs2" ;; *) _hck="$_hc1" ;;
    esac
    _hctok="inherits $_hpw: $_hptok"; if [ -n "${_ih_ctok+x}" ]; then _hctok="$(_hsub "$_ih_ctok")"; fi
    {
      printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_hck" \
        "approved-by: Fixture Human [committer]" "go-by: ${_ih_cgoby-$_hgoby}" "gate: design" \
        "rung: integration" "change-class: control-plane" "kit-row: SWAS-CHILD" "scope: PR-1" \
        "approval-token: \"$_hctok\"" "basis: $(_hsub "${_ih_cbasis-@P@:$_hdm}")" \
        "recorded-at: 2026-10-25T10:00:00Z"
      if [ "${_ih_cpad-0}" = 1 ]; then   # the volume attack in miniature: this body alone passes 8 KB
        awk 'BEGIN { s = ""; for (i = 0; i < 1000; i++) s = s "A"; for (j = 0; j < 12; j++) print "pad-" j ": " s }'
      fi
    } | git notes --ref=promotions add -f -F - "$_hck" 2>/dev/null
    while IFS= read -r _hmk; do   # one inherited child per extra commit (the summary-block 2 KB bound)
      [ -n "$_hmk" ] || continue
      printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_hmk" \
        "approved-by: Fixture Human [committer]" "go-by: $_hgoby" "gate: design" "rung: integration" \
        "change-class: control-plane" "kit-row: SWAS-CHILDN" "scope: PR-1" \
        "approval-token: \"$_hctok\"" "basis: $(_hsub "${_ih_cbasis-@P@:$_hdm}")" \
        "recorded-at: 2026-10-25T10:00:00Z" \
        | git notes --ref=promotions add -f -F - "$_hmk" 2>/dev/null
    done < .git/ih-many
    if [ "${_ih_cpad-0}" = 1 ] || [ "${_ih_cbad-0}" = 1 ]; then   # a SECOND inherited child whose P resolves to nothing
      printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_hc2" \
        "approved-by: Fixture Human [committer]" "go-by: $_hgoby" "gate: design" "rung: integration" \
        "change-class: control-plane" "kit-row: SWAS-CHILD2" "scope: PR-1" \
        "approval-token: \"inherits deadbeef1234: x\"" "basis: deadbeef1234:$_hdm" \
        "recorded-at: 2026-10-25T10:00:00Z" \
        | git notes --ref=promotions add -f -F - "$_hc2" 2>/dev/null
    fi
    printf '%s\n' "$_hpar" > .P
  )
  _ih_reset
}
_inh_run() {   # <dir> <listing> -> _ir_out, _ir_rc  (in-process, the same entry the other cells use)
  _ir_out="$( cd "$1" && run_ceremony_binding "$2" --scope PR-1 2>&1 )" && _ir_rc=0 || _ir_rc=$?
}
_inh_neg() {   # <leg> <dir> <listing> <needle> <desc>   rc 2 AND the specific text
  _legs=$((_legs+1)); _inh_run "$2" "$3"
  if [ "$_ir_rc" != 2 ]; then
    echo "FAIL $1: $5 should be rc 2, got rc=$_ir_rc: $_ir_out"; _fails=$((_fails+1)); return 0
  fi
  case "$_ir_out" in
    *"$4"*) echo "PASS $1: $5 -> rc 2 naming '$4'" ;;
    *) echo "FAIL $1: $5 refused for the WRONG reason — expected '$4', got: $_ir_out"; _fails=$((_fails+1)) ;;
  esac
}
_inh_pos() {   # <leg> <dir> <listing> <needle> <desc>   rc 0 AND the text
  _legs=$((_legs+1)); _inh_run "$2" "$3"
  case "$_ir_rc:$_ir_out" in
    0:*"$4"*) echo "PASS $1: $5 -> rc 0, '$4'" ;;
    *) echo "FAIL $1: $5 should PASS naming '$4', got rc=$_ir_rc: $_ir_out"; _fails=$((_fails+1)) ;;
  esac
}
_inh_has() {   # <leg> <dir> <listing> <needle> <desc>   the verdict (any rc) contains the text
  _legs=$((_legs+1)); _inh_run "$2" "$3"
  case "$_ir_out" in
    *"$4"*) echo "PASS $1: $5" ;;
    *) echo "FAIL $1: $5 — expected '$4' in: $_ir_out"; _fails=$((_fails+1)) ;;
  esac
}
_inh_hasnot() {   # <leg> <dir> <listing> <needle> <desc>
  _legs=$((_legs+1)); _inh_run "$2" "$3"
  case "$_ir_out" in
    *"$4"*) echo "FAIL $1: $5 — '$4' must NOT appear in: $_ir_out"; _fails=$((_fails+1)) ;;
    *) echo "PASS $1: $5" ;;
  esac
}
# ---- SWAS-1355 (T4) fixtures: the comment-mode GO note on a plain _mkfix fixture, and extra note lines on an inherited fixture.
# _cb1355_note <dir> <approver label> <go-by label | -> <token> [<extra line>...] — (re)writes the GO note on the fixture's HEAD in the
# comment-mode shape (design I4): approver and go-by name ONE login, the token is quoted, the extra lines follow `recorded-at:`.
# A go-by label of `-` writes no go-by line (a typed, bare-path record).
_cb1355_note() {
  _cn_d="$1"; _cn_al="$2"; _cn_gl="$3"; _cn_tk="$4"; shift 4
  (
    cd "$_cn_d" || exit 1
    _cn_h="$(git rev-parse HEAD)"
    {
      printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_cn_h" "approved-by: fixture-owner [$_cn_al]"
      if [ "$_cn_gl" != - ]; then printf '%s\n' "go-by: fixture-owner [$_cn_gl]"; fi
      printf '%s\n' "gate: design" "rung: integration" "change-class: control-plane" "kit-row: SWAS-1355" "scope: PR-1" \
        "approval-token: \"$_cn_tk\"" "basis: docs/architecture/d-design.md" "recorded-at: 2026-12-09T10:00:00Z"
      for _cn_l in "$@"; do printf '%s\n' "$_cn_l"; done
    } | git notes --ref=promotions add -f -F - HEAD 2>/dev/null
  )
}
# _cb1355_fix <dir> <approver label> <go-by label | -> <token> [<extra line>...] — a _mkfix design fixture whose GO note is _cb1355_note's.
_cb1355_fix() {
  _cf_d="$1"
  _scope=PR-1 _label=committer _asha_override='' _mkfix "$_cf_d" design "docs/architecture/d-design.md" real
  _cb1355_note "$@"
}
# _cb1355_append <dir> <commit-spec> <line>... — appends lines to the note on <commit-spec> (resolved inside <dir>) of an inherited fixture:
# the parent is "$(cat <dir>/.P)", the child (keyed on the plan commit, the one before the head) is HEAD~1.
_cb1355_append() {
  _ca_d="$1"; _ca_c="$2"; shift 2
  (
    cd "$_ca_d" || exit 1
    _ca_o="$(git rev-parse "$_ca_c")"
    git notes --ref=promotions show "$_ca_o" > .cb1355-note
    for _ca_l in "$@"; do printf '%s\n' "$_ca_l" >> .cb1355-note; done
    git notes --ref=promotions add -f -F .cb1355-note "$_ca_o" 2>/dev/null
    rm -f .cb1355-note
  )
}
# ---- SWAS-1375 item 4 (T3) fixtures: the DESIGN_GO_ACT dial on origin's default branch. Local plumbing only; no network, no remote is configured.
# _dial_attach <dial text | -> <branch> [symlink] — run INSIDE a repo that has a local `main`: sets refs/remotes/origin/<branch> to a child of `main`
# whose tree carries .kit/dials.conf with the given text (`-`: no dial file; `symlink`: a symlink entry instead of a regular file). Nothing is
# checked out: a temporary index builds the tree, so the working tree and the current branch are untouched.
_dial_attach() {
  _dx_idx="$PWD/.git/dial-idx"; rm -f "$_dx_idx"
  GIT_INDEX_FILE="$_dx_idx" git read-tree main
  if [ "$1" != - ]; then
    _dx_path=.kit/dials.conf
    case "${3-}" in
      symlink) _dx_blob="$(printf '%s' elsewhere | git hash-object -w --stdin)"; _dx_mode=120000 ;;
      kitdir) _dx_blob="$(printf '%s' elsewhere | git hash-object -w --stdin)"; _dx_mode=120000; _dx_path=.kit ;;
      *) _dx_blob="$(printf '%s\n' "$1" | git hash-object -w --stdin)"; _dx_mode=100644 ;;
    esac
    GIT_INDEX_FILE="$_dx_idx" git update-index --add --cacheinfo "$_dx_mode,$_dx_blob,$_dx_path"
  fi
  _dx_tree="$(GIT_INDEX_FILE="$_dx_idx" git write-tree)"
  _dx_commit="$(git -c user.email=fixture@example.invalid -c user.name=Fixture commit-tree "$_dx_tree" -p main -m dial)"
  git update-ref "refs/remotes/origin/$2" "$_dx_commit"
  rm -f "$_dx_idx"
}
# _mkdial <dir> <dial text | -> [<branch> | NOREF] [symlink] — main = base; origin/<branch> (default main) = base + the dial (see _dial_attach; NOREF: no
# origin ref at all); feat = base, then D (the design doc, the approved commit, also named by refs/dialfx/D), then H (conformance/x.sh, so the
# production entry derives control-plane from the fixture's own diff). The feat head carries NO dial file. Records go on D via _dial_note.
_mkdial() {
  _dx_br="${3:-main}"
  mkdir -p "$1"
  (
    cd "$1" || exit 1
    git init -q 2>/dev/null
    git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    git config user.email fixture@example.invalid; git config user.name Fixture; git config commit.gpgsign false
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
    if [ "$_dx_br" != NOREF ]; then _dial_attach "$2" "$_dx_br" "${4-}"; fi
    git checkout -q -b feat
    _ih_doc docs/architecture/d-design.md
    git add -A 2>/dev/null; git commit -q -m design >/dev/null 2>&1
    git update-ref refs/dialfx/D HEAD
    mkdir -p conformance; printf '#!/bin/sh\necho x\n' > conformance/x.sh
    git add -A 2>/dev/null; git commit -q -m head >/dev/null 2>&1
  )
}
# _dial_head <dir> <dial text> — commits .kit/dials.conf onto the fixture's current branch (the head's OWN tree), after H.
_dial_head() {
  (
    cd "$1" || exit 1
    mkdir -p .kit; printf '%s\n' "$2" > .kit/dials.conf
    git add .kit/dials.conf; git commit -q -m 'a dial in the head tree' >/dev/null 2>&1
  )
}
# _dial_note <dir> <scope> <typed|comment>... — ONE note on D with one GO record per kind (a blank line between records). The typed shape has no
# go-act line, no go-by and a typed token; the comment shape is CB-LABEL-COMMENT's (the comment labels, forge-comment:<id>, go-act: comment).
_dial_note() {
  _dx_sc="$2"
  (
    cd "$1" || exit 1
    shift 2
    _dx_h="$(git rev-parse refs/dialfx/D)"; _dx_n=0
    {
      for _dx_k in "$@"; do
        if [ "$_dx_n" -gt 0 ]; then printf '\n'; fi
        _dx_n=$((_dx_n + 1))
        printf '%s\n' "record: promotion GO (approve->execute->log)" "approved-sha: $_dx_h"
        if [ "$_dx_k" = comment ]; then
          printf '%s\n' "approved-by: fixture-owner [authenticated: github-comment]" "go-by: fixture-owner [authenticated: github-comment]"
        else
          printf '%s\n' "approved-by: fixture-owner [committer]"
        fi
        printf '%s\n' "gate: design" "rung: integration" "change-class: control-plane" "kit-row: SWAS-1375" "scope: $_dx_sc"
        if [ "$_dx_k" = comment ]; then printf '%s\n' 'approval-token: "forge-comment:123"'; else printf '%s\n' 'approval-token: "GO the design"'; fi
        printf '%s\n' "basis: docs/architecture/d-design.md" "recorded-at: 2026-12-12T10:00:00Z"
        if [ "$_dx_k" = comment ]; then printf '%s\n' "go-act: comment" "go-pr: 7"; fi
      done
    } | git notes --ref=promotions add -f -F - "$_dx_h" 2>/dev/null
  )
}
# _dial_run <dir> <listing> [args...] -> _dx_out, _dx_rc — the production entry in-process, for the cells that need what _inh_run cannot carry:
# _dx_dir (a DIR override, as _expect_fail_gov's) and _dx_env (a DESIGN_GO_ACT in the run's environment), both applied inside the subshell only.
_dial_run() {
  _dx_wd="$1"; _dx_ls="$2"; shift 2
  _dx_out="$(
    cd "$_dx_wd" || exit 1
    DIR="${_dx_dir:-$DIR}"
    if [ -n "${_dx_env-}" ]; then DESIGN_GO_ACT="$_dx_env"; export DESIGN_GO_ACT; fi
    run_ceremony_binding "$_dx_ls" "$@" 2>&1
  )" && _dx_rc=0 || _dx_rc=$?
}
_dial_chk() {   # <leg> <rc> <needle> <desc> — the last _dial_run's rc AND text
  _legs=$((_legs+1))
  case "$_dx_rc:$_dx_out" in
    "$2":*"$3"*) echo "PASS $1: $4 -> rc $2 naming '$3'" ;;
    *) echo "FAIL $1: $4 — want rc $2 naming '$3', got rc=$_dx_rc: $_dx_out"; _fails=$((_fails+1)) ;;
  esac
}
_dial_not() {   # <leg> <needle> <desc> — the last _dial_run's text must NOT carry the needle
  _legs=$((_legs+1))
  case "$_dx_out" in
    *"$2"*) echo "FAIL $1: $3 — '$2' must not appear in: $_dx_out"; _fails=$((_fails+1)) ;;
    *) echo "PASS $1: $3" ;;
  esac
}
# ---- CB-DIAL-PARITY helpers. _pqx_tree <dir> <kind> — a one-commit repo whose HEAD tree carries the dial in the named shape (or none).
_pqx_tree() {
  mkdir -p "$1"
  (
    cd "$1" || exit 1
    git init -q 2>/dev/null
    git config user.email fixture@example.invalid; git config user.name Fixture; git config commit.gpgsign false
    mkdir -p .kit
    case "$2" in
      comment) printf '%s\n' '# dials' 'DESIGN_GO_ACT=comment' > .kit/dials.conf ;;
      typed) printf '%s\n' 'DESIGN_GO_ACT=typed' > .kit/dials.conf ;;
      quoted) printf '%s\n' 'OTHER=1' 'DESIGN_GO_ACT="comment"   # the owner flips this' > .kit/dials.conf ;;
      lastwins) printf '%s\n' 'DESIGN_GO_ACT=comment' 'DESIGN_GO_ACT=typed' > .kit/dials.conf ;;
      symlink) ln -s elsewhere .kit/dials.conf ;;
      kitlink) rmdir .kit && ln -s elsewhere .kit ;;
    esac
    printf 'x\n' > README.md
    git add -A 2>/dev/null; git commit -q -m t >/dev/null 2>&1
  )
}
# _pqx_read <dir> <cb|pv> -> "<rc>:<first word of the DESIGN_GO_ACT value>" from the cut-out reader (cb: cb_dial_blob + cb_dial_rest, with _cbg aimed at the
# tree; pv: pv_rel_blob + pv_dial_rest, with $ROOT already rewritten to _pqx_root). Runs in a subshell, so nothing leaks into the selftest.
_pqx_read() {
  (
    _pqx_root="$1"
    _cbg() { git -C "$_pqx_root" "$@"; }
    _pqx_rc=0
    if [ "$2" = cb ]; then
      # shellcheck disable=SC1090,SC1091 # the sed-cut dial-reader block of this very file
      . "$_pqx_cb"
      _pqx_t="$(cb_dial_blob HEAD .kit/dials.conf)" || _pqx_rc=$?
      _pqx_v="$(cb_dial_rest "$_pqx_t" DESIGN_GO_ACT | sed 's/[[:space:]].*$//')"
    else
      # shellcheck disable=SC1090,SC1091 # the sed-cut pv_rel_blob + pv_dial_rest of scripts/promotion-verify.sh
      . "$_pqx_pv"
      _pqx_t="$(pv_rel_blob HEAD .kit/dials.conf)" || _pqx_rc=$?
      _pqx_v="$(pv_dial_rest "$_pqx_t" DESIGN_GO_ACT | sed 's/[[:space:]].*$//')"
    fi
    printf '%s:%s\n' "$_pqx_rc" "$_pqx_v"
  )
}
# _inh_authority <dir> — SWAS-741: copy the authority into a fixture at the same relative paths, so a
# subprocess run INSIDE the fixture classifies the fixture, never the enclosing repository (the entry
# derives its class through promotion-readiness.sh, which cds to the repository it LIVES in). Every file
# is REQUIRED: a missing guard-core would degrade the classifier to its control-plane fail-safe and a
# cell would pass through it silently, so any miss returns non-zero and the calling cell FAILS.
# The copies are untracked in _inh_sub's fixtures and committed in the base by _mkgov/_mkreplay; either
# way they are never in base...HEAD.
_inh_authority() {
  for _ia_f in conformance/ceremony-binding.sh conformance/obligation-lib.sh \
               conformance/promotion-readiness.sh .claude/hooks/guard-core.sh; do
    [ -f "$DIR/$_ia_f" ] || return 1
    mkdir -p "$1/$(dirname "$_ia_f")" || return 1
    cp "$DIR/$_ia_f" "$1/$_ia_f" || return 1
  done
  unset _ia_f
}
# _mkherm <dir> — HERM1's fixture: a main base and a README-only head on feat, so ITS OWN diff is ordinary.
_mkherm() {
  mkdir -p "$1"
  (
    cd "$1" || exit 1
    git init -q 2>/dev/null
    git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    git config user.email fixture@example.invalid; git config user.name Fixture
    git config commit.gpgsign false; git config diff.renames true
    printf 'fixture repo\n' > README.md
    git add -A 2>/dev/null; git commit -q -m base >/dev/null 2>&1
    git checkout -q -b feat
    printf 'a docs-only change\n' >> README.md
    git add -A 2>/dev/null; git commit -q -m head >/dev/null 2>&1
  )
}
_inh_sub() {   # <leg> <dir> <rc> <needle> <desc> <VAR=value>   through the PRODUCTION entry (a subprocess), the FIXTURE's copy
  _legs=$((_legs+1))
  if ! _inh_authority "$2"; then
    echo "FAIL $1: $5 — the authority copy into the fixture failed (guard-core is required)"; _fails=$((_fails+1)); return 0
  fi
  _is_out="$( cd "$2" && env "$6" sh "$2/conformance/ceremony-binding.sh" --scope PR-1 2>&1 )" && _is_rc=0 || _is_rc=$?
  case "$_is_rc:$_is_out" in
    "$3":*"$4"*) echo "PASS $1: $5 -> rc $3 naming '$4'" ;;
    *) echo "FAIL $1: $5 expected rc $3 naming '$4', got rc=$_is_rc: $_is_out"; _fails=$((_fails+1)) ;;
  esac
}

case "${1:-}" in
  --selftest) selftest ;;
  # --print-scope-key — the ONE sanctioned exit of prepush_scope_key to another process (design
  # docs/architecture/2026-09-02-prepush-presence-design.md §3.1). It EVALUATES NOTHING and grades
  # NOTHING: it relays this file's derivation so hooks/pre-push's board-presence leg can name the
  # branch without deriving a second key (D11's single-derivation rule — see prepush_scope_key's
  # own trap warning). The rc partition IS the contract, and bad usage gets its OWN rc:
  #   0 = `branch/<name>` on stdout · 1 = detached HEAD (nothing printed) · 2 = the branch name is
  #   outside the scope charset (nothing printed, one stderr reason) · 3 = bad usage.
  # rc 3 rather than the file's usual usage rc 2 is load-bearing: a consumer that cannot tell
  # "evaluated: unrepresentable" from "could not evaluate: you called me wrong" would silently N/A
  # a broken invocation and stop grading (the presence design's A1-1 HIGH).
  --print-scope-key) print_scope_key_mode "$@"; exit $? ;;
  # The literal '' is the fixture parameter: production NEVER supplies a listing — the class always
  # derives from the ambient tree. Only selftest()'s in-process calls pass a real path.
  *) run_ceremony_binding '' "$@" ;;
esac
