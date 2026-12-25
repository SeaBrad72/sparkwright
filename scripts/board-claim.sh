#!/bin/sh
# board-claim.sh — entering In Progress is a FORGE-SERIALIZED claim, not a sentence
# (BOARD-CLAIM-MECHANISM; docs/architecture/2026-09-04-board-claim-mechanism-design.md).
#
# THE DEFECT THIS CLOSES. `DEVELOPMENT-PROCESS.md` §6/§12, `docs/work-tracking/adapters.md` and
# BACKLOG.md's own "How to use" all say entering In Progress is an ATOMIC ownership claim. For the
# BACKLOG.md backend the mechanism behind that sentence was: the row move is a commit on a feature
# branch, and git serializes two such commits at the SECOND SQUASH-MERGE — days after both sessions
# started, when the loser has already built. `conformance/backlog-current.sh` is offline by contract,
# so a second In Progress row on another branch is invisible to it. That is MERGE-TIME serialization
# described as claim-time serialization.
#
# THE MECHANISM. A claim is a git ref on the forge: `refs/claims/<ROW-ID>` on origin, pointing at a
# small ORPHAN commit whose single file `CLAIM` records `row`, `claimant`, `branch`, `claimed-at`.
# Creating it is one `git push origin <sha>:refs/claims/<ROW-ID>` WITHOUT a leading `+`. The forge's
# non-fast-forward rule is the server-side compare-and-swap: a second push of an UNRELATED commit is
# rejected, and this verb then reads the existing claim and names its holder. Release deletes the ref
# under a `--force-with-lease` old-value. Nothing touches a branch: no PR, no admin bypass, no
# branch-protection interaction, and hooks/pre-push returns 0 for every non-`refs/heads/*` ref.
#
#   sh scripts/board-claim.sh claim   <ROW-ID> [--branch <name>] [--links <text>] [--dry-run]
#                                              [--board-already-moved]
#   sh scripts/board-claim.sh release <ROW-ID> [--stale]
#   sh scripts/board-claim.sh move    <ROW-ID> <in-review|done|blocked> [--cell-text <one line>] [--branch <name>]
#   sh scripts/board-claim.sh check   [<ROW-ID> [--default] | --all]
#   sh scripts/board-claim.sh status
#   sh scripts/board-claim.sh claim-ref   <ROW-ID> [--branch <name>] [--then <shell-command>]
#   sh scripts/board-claim.sh release-ref <ROW-ID> [--stale] [--then <shell-command>]
#   sh scripts/board-claim.sh publish
#   sh scripts/board-claim.sh --selftest
#
# A NEW PROJECT WITH NO REMOTE YET (SWAS-783; design docs/architecture/2026-11-08-local-first-claim-783-design.md).
# `bc_remote_state` answers none | unreachable | reachable. Only `none` — `git ls-remote` gives no answer, `git
# remote` lists nothing AND BOARD_CLAIM_REMOTE is strictly unset (an empty one is "set") — lets the md `claim`
# record the claim in this repository, as `refs/local-claims/<ROW-ID>`: the same CLAIM blob, written with a
# create-only `git update-ref` (the zero object id as the old value) that IS the compare-and-swap. It is never
# `refs/claims/*`, so a fetch refspec cannot plant one. Once origin exists, `claim`, `release` and `publish` RE-MINT each
# valid local claim as a fresh single-entry orphan commit (fixed fields only), push that through the front door (no `+`)
# and delete the local ref; a row that collides with origin warns and blocks only its own row, and a claim is published
# only while the md board shows its row In Progress on the same branch. HONEST CEILING: a claim that is still local is
# invisible to every other clone, to `backlog-presence --claims` and to a stale-release proof until it is published, and
# `refs/local-claims/*` is not guarded: a raw write there by the same user is indistinguishable from this script's own.
#
# claim-ref / release-ref (TBG-SEAM-CONSUMERS-DERIVED T4, §6a S-5) — BACKEND-AGNOSTIC ref-only
# primitives: the git ref IS the lock on every backend, so unlike `claim`/`release` they never read
# or write a board of any kind. Lane 2's `board.sh` CALLS these (it does not edit this file) to
# sequence a tracker-side write around the ref: `claim-ref ROW --then '<tracker write>'` takes the
# ref FIRST (the non-fast-forward rejection is the atomic lock) and, if `--then`'s command fails,
# COMPENSATES by deleting the ref it just pushed (under `--force-with-lease` on the sha it pushed)
# before exiting non-zero — so a tracker-write failure never leaves an orphaned claim behind.
# `release-ref ROW --then '<tracker write>'` runs the REVERSE order: `--then` runs FIRST (the
# tracker-side release), and the ref is deleted only once it succeeds; if `--then` fails the ref is
# left untouched (nothing to compensate — the release never started) AND NOTHING IS LOGGED; if
# `--then` SUCCEEDS but the ref-delete then fails, that is a FAILED COMPENSATION and it exits non-zero
# NAMING the recovery verb (`release-ref ROW` again, with no `--then`, to retry just the delete) —
# never a silent half-state. With `--stale`, the release record (`refs/claims-log/<ROW>`) is written
# AFTER `--then` succeeds and BEFORE the delete — never before `--then`, so a failed tracker-side step
# never leaves a log entry asserting a release that did not happen (security fix round, M-2).
#
# EXIT CODES (a silent 0 is never an answer here):
#   claim   : 0 claimed / resumed · 2 usage / bad row id / bad branch / session-state refusal /
#             board refusal / REMOTE UNREACHABLE / a rejected resume push · 3 ALREADY CLAIMED
#   release : 0 released · 1 no claim to release / not the holder (without --stale) / --stale with
#             NO PROOF of staleness · 2 usage / REMOTE UNREACHABLE / a short force reason / a
#             release record that could not be written
#   check   : 0 a claim exists · 1 no claim · 2 usage / REMOTE UNREACHABLE
#   status  : 0 rendered · 1 no claims · 2 usage / REMOTE UNREACHABLE
#   claim-ref   : 0 claimed or re-pointed (and, with --then, the following step succeeded) · 1 --then failed and
#                 was compensated (ref deleted), OR --then failed AND the compensation itself failed
#                 (named, non-zero) · 2 usage / bad row id / bad branch / REMOTE UNREACHABLE /
#                 a re-point whose lease did not hold, or whose claim is gone or moved since board.sh read it ·
#                 3 ALREADY CLAIMED (every refused re-point included)
#   release-ref : 0 released (and, with --then, the following step succeeded first) · 1 --then failed
#                 (ref untouched) / no claim to release / not the holder (without --stale) / --stale
#                 with no proof · 2 usage / REMOTE UNREACHABLE / a short force reason / a release
#                 record that could not be written · non-zero, NAMING `release-ref` as the recovery
#                 verb, when --then succeeded but the compensating ref-delete then failed
#
# HONEST CEILING — read this before quoting the word "atomic" anywhere:
#   * The claim stops ACCIDENTAL double-work between cooperating sessions. An actor with push rights
#     OVERWRITES OR DELETES `refs/claims/*` AT WILL, and — MEASURED at fix round 1, not assumed —
#     `--force` is not even needed for the overwrite: a claim commit that is a CHILD of the existing
#     one is a fast-forward, so a plain push replaces the holder. A cooperating client refuses
#     (`fetch first`); an actor with push rights overwrites with or without `--force`. The refs are
#     unprotected today. WHETHER ANY OF THAT LEAVES A TRACE IS FORGE-DEPENDENT: on an organisation
#     with git-event audit logging the pusher is recorded; on a PERSONAL repository — which is what
#     this kit's own origin is — there is no git-event audit log and branch activity covers only
#     `refs/heads/*`, so a deleted claim ref leaves no trace at all. This is ONE TIER above merge-time
#     serialization and BELOW a server-enforced transition condition. A ruleset protecting
#     `refs/claims/**` (the `history-refs-immutable` shape) would raise it, and that is an owner
#     keystroke, named not done.
#   * Claimant identity is the claim commit's COMMITTER — self-set, forgeable, exactly like every
#     other `[committer]` label in the kit. This records identity; it does not authenticate it.
#   * The board move is MECHANICAL and lossy by schema: the Ready table carries nine columns and the
#     In Progress table four, so the moved row keeps its Item cell verbatim and takes Owner/Started/
#     Links from this verb. Intent, acceptance criteria, size, risk, type and success metric are NOT
#     carried across — the same loss a human move makes, made visibly and in one act. The verb does
#     NOT commit the edit; the slice's first commit carries it, and the reviewer reads the diff.
#   * A stale claim is released by `release --stale`, which now REFUSES unless staleness is PROVEN
#     (P2/P3 below — "branch absent" is evidence, not a proof), and is visible in `check --all` and
#     `status`. Nothing here proves the
#     claimant is still working — `status` reads LIVE for "not provably dead", which is a weaker
#     statement than it looks.
#
# HONEST CEILING, B2-SESSION-IDENTITY-LEDGER ADDITIONS (decisions 2/3/4) — read these too:
#   * `session:` IS DECLARED, NEVER AUTHENTICATED. It is minted by this verb into
#     `<toplevel>/.kit-run/session.id` and is an input to NOTHING that authorizes anything. Two LIVE
#     sessions of one human on one branch look exactly like a cold resume, and the resume names the
#     previous session rather than judging it. An adopter may write a harness's own id into that
#     file (it is the seam) — which is why the READ grammar is wider than the MINT grammar.
#   * `BOARD_CLAIM_REMOTE` / `BOARD_CLAIM_BOARD` REACH EVERY VERB BY AN EXPORTED VARIABLE. That is
#     pre-existing (since this verb shipped) and it is not a hole this slice opened, but say it
#     plainly: `git remote set-url` is guard-denied and an `export` is not, so an agent can point
#     these verbs at another remote or another board. Nothing downstream re-derives them.
#     SWAS-1292 (Q4): `BOARD_CLAIM_REMOTE` is DEPRECATED. It still names the claim remote in this release, and a verb run with
#     it set (an empty value counts as set) prints one line on stderr saying so; a later release reads `origin` only.
#   * THE PROOF SET IS **P2 AND P3 ONLY**, and "branch absent on origin" (the old P1) IS NOT ONE.
#     Withdrawn at fix round 1 on live acceptance: under `ONE-PUSH-PER-PR` every in-build slice's
#     branch is absent from origin until its final push, so that test is true of the HEALTHY case —
#     it rated this kit's own live claim releasable mid-build. It was also manufacturable (pushing a
#     branch deletion is an allowed agent call; `D-240819-4` makes deletion a human act BY RULING,
#     guard face boarded as `GUARD-PUSH-DELETE-BRANCH-UNCOVERED`). It is printed as EVIDENCE, with
#     the sentence saying so, and it decides nothing.
#   * A DEAD SESSION WHOSE WORK NEVER REACHED ORIGIN HAS NO AUTOMATIC PROOF, and that is deliberate:
#     it is the human dial's case (`KIT_CLAIM_FORCE_RELEASE`), logged to `refs/claims-log/<ROW>`.
#   * P2/P3 ARE THE FORGE PR AND THE **md BOARD**. ⚠️ RETIRED (TBG-SEAM-CONSUMERS-DERIVED T3, F5):
#     `claim` used to REFUSE to run at all on a declared non-md backend (S-L5, `bc_backend`), on the
#     theory that "no claim primitive to reclaim" there. `claim-ref`/`release-ref` below are the
#     backend-agnostic ref-only primitives that theory was blocking — the git ref is the lock on
#     EVERY backend, so the claim path no longer resolves a backend to refuse non-md. P3 (the md
#     board) stays an md-SPECIFIC proof `release --stale`/`status` may print when a board exists
#     (`bc_ev_row` degrades to `unknown` when one does not); it is no longer gated on a backend
#     declaration, only on whether a `BACKLOG.md` blob is actually there to read.
#   * READS NEVER SHALLOW-POISON THE CALLER'S CLONE. Every read bounds its fetch with `--depth`, and
#     a `--depth` fetch writes `.git/shallow` into the repo it fetches into; a repo carrying
#     `.git/shallow` has its next push REJECTED by a remote that enforces `receive.shallowUpdate`
#     (ubuntu git does; macOS git 2.48 does not, which hid this for two rounds). So every bounded
#     read runs in an ISOLATED throwaway git dir, never the caller's clone — the operator's own
#     `git push` is never at risk from having run a claim verb.
#   * `refs/claims-log/*` IS APPEND-ONLY, AND ITS **LAST** ENTRY IS THE TRUTH. The record is pushed
#     BEFORE the delete (a release that leaves no trace is what it exists to prevent), so a delete
#     that then FAILS would leave an entry asserting a release that never happened — measured real,
#     not theoretical: the delete used to be refused under `kit-guard install-shims` by the force-push
#     rule. That refusal is cured (SWAS-842: the rule admits this one compare-and-swap form under the
#     claims sentinel), but the compensation stays for a delete refused for any other reason.
#     A failed delete therefore appends a COMPENSATING `<proof>-FAILED` entry with
#     `released-sha: (not deleted)`. Read the last entry for a row, never the first.
#   * `refs/claims-log/*` IS A TRACE, NOT TAMPER-EVIDENCE. It is one more unprotected ref namespace:
#     anyone with push rights deletes an entry exactly as they delete a claim. It exists because the
#     terminal banner on a FORCED release is not a control; a durable line a human reads later is
#     one tier better, and one tier only.
#   * THE FORCE DIAL'S REACH IS MEASURED, NOT ASSERTED. The in-line `KIT_CLAIM_FORCE_RELEASE=` prefix
#     over the in-tree script is DENIED to an agent under the guard (the unvetted-prefix rule, same
#     as B4's `KIT_RUNAWAY_SANDBOX`); `export` as its own call, a COPIED script and an agent-authored
#     `make` wrapper are MEASURED-UNCOVERED wherever the tool shell persists env, and are pinned as
#     such beside the deny in `conformance/agent-autonomy.sh`. The sentence "not reachable from an
#     agent" is NOT made here.
#   * THE GUARD ARM IS HARNESS-LOCAL. Raw `refs/claims/*` and `refs/claims-log/*` pushes are denied
#     to an agent under the Claude PreToolUse guard (and under `kit-guard install-shims`); this
#     verb's own pushes pass by exporting `KIT_CLAIM_FRONT_DOOR=1` into the guard's PROCESS
#     environment. It does not bind an actor with push rights and a plain terminal. The forge
#     ruleset that would (`refs/claims/**`, `refs/claims-log/**`) is an owner keystroke, named not done.
#
# POSIX sh; dash-clean (no `local`, no bashisms). Transaction discipline is COPIED, not reinvented,
# from scripts/promotion-verify.sh's `_pv_sync_in`: `git ls-remote --exit-code` is the probe that
# splits "absent" (rc 2) from "unreachable" (anything else), because a bare `git fetch` exits 128 for
# BOTH and its rc therefore cannot be read as an answer.
# What it changes: `claim` MINTS `<toplevel>/.kit-run/session.id` when absent, PUSHES a new ref
#   `refs/claims/<ROW-ID>` to origin (or a CHILD commit on it when a new session resumes the row) and
#   REWRITES BACKLOG.md in place (moving one row Ready -> In Progress, uncommitted); `release`
#   DELETES that ref on origin under a compare-and-swap old-value and, for a `--stale` release,
#   PUSHES a record to `refs/claims-log/<ROW-ID>` first; `check` and `status` are read-only. Nothing
#   else on the remote is touched — no branch, no tag, no note.
# Guardrails: the row id is validated against `[A-Z0-9][A-Z0-9-]*` BEFORE it becomes a ref name and
#   before any network call, so `/`, `..`, whitespace, control bytes and lowercase are refused
#   offline; the push carries NO leading `+` (the forge's non-fast-forward rejection IS the
#   compare-and-swap); `release` uses `--force-with-lease=<ref>:<observed-sha>` so it can only ever
#   delete the claim it read, and refuses a claim held by someone else unless `--stale` is given
#   (naming the holder either way); a fetched `CLAIM` file is UNTRUSTED TEXT — parsed by fixed field
#   names, never `eval`'d, and sanitised with `tr -d '[:cntrl:]'` before it reaches a terminal; an
#   unreachable remote REFUSES (rc 2) and is never reported as "no claim"; a `branch:` value is held
#   to `git check-ref-format --branch` at WRITE and at every READ and is only ever passed onward as a
#   full refspec or as `--head=<b>`, never as a bare argument; `<toplevel>/.kit-run/session.id` is
#   refused (rc 2, naming the path) unless its directory and itself are real, non-symlink,
#   link-count-1, uid-owned, and its content is one line of [A-Za-z0-9._-]{1,64} read through
#   `head -c 256`; `release --stale` REFUSES without a forge-visible proof of staleness and logs
#   every non-holder release to `refs/claims-log/<ROW-ID>` BEFORE it deletes anything; the scratch ref every read
#   fetches into is PID-scoped, fetched `--depth=1`, and dropped by an EXIT trap; the CLAIM blob is
#   read through `head -c 4096` and a blob carrying no `claimant:` field inside that bound is REFUSED
#   as malformed rather than parsed into a holder sentence; `claim` refuses when no BACKLOG.md is
#   present at all (regardless of any declared backend — RETIRED S-L5/`bc_backend`, T3); and
#   `claim-ref`/`release-ref` are backend-agnostic ref-only primitives that never touch a board.
set -eu

BC_REMOTE="${BOARD_CLAIM_REMOTE:-origin}"
# SWAS-1291 (P3a, S6a): contributor mode. The detection library is sourced from this script's own directory and its
# path is made absolute (KM_LIB) BEFORE any cd; kit_mode_kit_root is called once, here, before any cd. A missing library
# is a refusal (rc 2), never a silent pass: every verb judges its writes through it.
BC_KMLIB=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)/kit-mode-lib.sh
if [ -f "$BC_KMLIB" ]; then
  export KM_LIB=$BC_KMLIB
  # shellcheck source=scripts/kit-mode-lib.sh
  . "$BC_KMLIB"
  kit_mode_kit_root "$0" || true
else
  echo "board-claim: scripts/kit-mode-lib.sh is missing beside this script; nothing was changed." >&2
  exit 2
fi
# SWAS-905: the board is the REPOSITORY's, not the working directory's. It defaults to <toplevel>/BACKLOG.md (the
# backend and the session file already resolve from the toplevel), falling back to $(pwd)/BACKLOG.md outside a
# repository, as board.sh's bd_root does. A relative BOARD_CLAIM_BOARD resolves against the toplevel too; an absolute
# one is used as given. The result is always absolute, so every md write can print `board: <absolute path>`.
bc_board_path() {
  _bbtop=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  case "${BOARD_CLAIM_BOARD:-}" in
    '')  printf '%s/BACKLOG.md\n' "$_bbtop" ;;
    /*)  printf '%s\n' "$BOARD_CLAIM_BOARD" ;;
    *)   printf '%s/%s\n' "$_bbtop" "$BOARD_CLAIM_BOARD" ;;
  esac
}
BC_BOARD=$(bc_board_path)

# ⚠️ A BACKSTOP ONLY, SINCE FIX ROUND 2. Reads no longer fetch into the caller's clone at all (they
# use isolated throwaway dirs — see below), so these PID-scoped scratch refs are never created here
# any more. This removes any left by an INTERRUPTED run of an older build in the same clone; it is
# defensive, not load-bearing, and deletes refs that on a current build simply do not exist.
BC_SCRATCH="refs/kit/claim-scratch-$$"
bc_drop_scratch() {
  git update-ref -d "$BC_SCRATCH" >/dev/null 2>&1 || true
  git update-ref -d "refs/kit/claim-board-$$" >/dev/null 2>&1 || true
  git update-ref -d "refs/kit/claim-log-$$" >/dev/null 2>&1 || true
}

# ── ISOLATED READS — A `--depth` FETCH NEVER TOUCHES THE CALLER'S OWN CLONE (fix round 2) ────────
# THE BUG THIS CLOSES, and it is production, not a selftest artefact. Every read here bounds the
# fetch with `--depth` (against a maliciously deep-history claim ref, the M4 hardening). Fetching a
# ref `--depth=N` writes `.git/shallow` into the repository it fetches INTO — and a repository that
# carries `.git/shallow` is refused BY THE REMOTE on its next push (`receive.shallowUpdate` is off
# by default: "shallow update not allowed"). So a `claim`/`check`/`status`/`release` that read a
# claim into the CALLER'S working clone left it shallow, and the operator's very next `git push`
# (their own branch, the claim itself, anything) was rejected. MEASURED: ubuntu git 2.43/2.48
# enforces it and the kit's CI went red on exactly this; macOS git 2.48 ALLOWS the push, which is
# why it passed locally for two rounds. The cure is not to drop the depth bound — it is to do the
# bounded fetch in a THROWAWAY git dir the caller never pushes from, and delete it. The dir being
# shallow is fine: nothing the operator relies on is ever shallow, and a CHILD-commit push (resume,
# claims-log) from a throwaway shallow dir whose parent the remote already has is accepted (MEASURED
# on ubuntu — only ORPHAN/disconnected pushes from a shallow repo are refused, and those paths never
# fetch, so their throwaway dir is not shallow).
#
# The remote is resolved to a URL/path ONCE, because a throwaway `git init` dir has no `origin`
# remote to name — a named remote must become the URL it points at; a value that is already a
# path/URL (the selftest's `BOARD_CLAIM_REMOTE`) is used as-is.
# SWAS-783: BC_URL_OVERRIDE points a read at the URL `git ls-remote --get-url` resolved (the handover). It is a
# plain script variable assigned here, so nothing in the environment can set it, and it is only ever set inside a
# command substitution, never for a later read. (A LOCAL claim is read in place, with no fetch: bc_read_local.)
BC_URL_OVERRIDE=""
bc_remote_url() {
  if [ -n "$BC_URL_OVERRIDE" ]; then printf '%s' "$BC_URL_OVERRIDE"; return 0; fi
  git remote get-url "$BC_REMOTE" 2>/dev/null || printf '%s' "$BC_REMOTE"
}

# All throwaway dirs live under ONE root, removed by the EXIT trap so an interrupted read leaks
# nothing (the disk-safety lesson again).
# ⚠️ THE ROOT IS CREATED HERE, IN THE PARENT SHELL, NOT LAZILY INSIDE bc_iso_dir — and that is not a
# style choice. bc_iso_dir is always called as `x=$(bc_iso_dir)`, i.e. in a command-substitution
# SUBSHELL; a `BC_ISO_ROOT=$(mktemp -d)` there would set the root in the subshell only, the parent's
# EXIT trap would see it empty, and every throwaway dir would leak. Every verb performs at least one
# isolated read, so eager creation is never wasted; if mktemp fails the root is empty and bc_iso_dir
# degrades (rc 1), which every caller already handles as "unreadable".
# SWAS-1291 (S6a): the root is created AFTER step 0, still in the parent shell, by bc_km_step0 (below) with the explicit
# template, so a TMPDIR inside a repository (which step 0 refuses) is never written to. Empty here, until then.
BC_ISO_ROOT=""
# SWAS-1291 (P3a, S6b): what bc_km_enter recorded when the clone was judged ADOPTED. BC_KM_URL is the tested push URL (the one
# the probe read); a throwaway dir made while it is set is prepped with the probe's own scratch config (kit_mode_prep), and
# every deciding read and every form-2 push goes through kit_mode_git to that URL. Empty = a verb that is not judged (status,
# check), or an `own` / `local` answer: those behave as they did.
BC_KM_ANS=""; BC_KM_TOP=""; BC_KM_URL=""; BC_KM_VERB=""; BC_KM_WRITES=""; BC_KM_INSTEAD=""
# bc_iso_dir -> echoes a fresh throwaway git dir carrying the caller's identity (so a child-commit
# path can `commit-tree` in it), or empty + rc 1 on failure. rc 12: the probe's config could not be copied into it.
bc_iso_dir() {
  [ -n "$BC_ISO_ROOT" ] || return 1
  _iso=$(mktemp -d "$BC_ISO_ROOT/gd.XXXXXX") || return 1
  if ! git init -q "$_iso" >/dev/null 2>&1; then { rm -rf "$_iso" >/dev/null 2>&1; } || :; return 1; fi
  # the prep runs BEFORE the identity and gpgsign keys below, so those keys (an unsigned commit) stay ours
  if [ -n "$BC_KM_URL" ] && [ -z "$BC_URL_OVERRIDE" ]; then
    if ! kit_mode_prep "$_iso" >/dev/null 2>&1; then { rm -rf "$_iso" >/dev/null 2>&1; } || :; return 12; fi
  fi
  git -C "$_iso" config user.name "$(git config user.name  2>/dev/null || echo kit)" >/dev/null 2>&1 || true
  git -C "$_iso" config user.email "$(git config user.email 2>/dev/null || echo kit@local)" >/dev/null 2>&1 || true
  git -C "$_iso" config commit.gpgsign false >/dev/null 2>&1 || true
  printf '%s\n' "$_iso"
}
# S-L3 — the selftest's `mktemp -d` fixture tree is removed on EVERY exit path, not just the happy
# one. Each run builds a bare remote plus two clones; leaving them behind on the first failing leg is
# how a CI runner's disk fills up one red at a time (the disk-safety lesson, paid for once already).
# `bc_base` is only ever set by selftest(), so the guard is what keeps this trap a no-op for the verbs.
# ⚠️ EVERY LINE HERE IS BEST-EFFORT, AND THAT IS LOAD-BEARING (fix round 3). This is an EXIT trap,
# and in dash a command that FAILS inside an EXIT trap OVERRIDES the script's `exit 0` — so a
# cleanup step that cannot complete would report a SUCCESSFUL verb as failed. That is not
# hypothetical: under `kit-guard install-shims` (a supported adopter mode) `rm` is shimmed and the
# guard BLOCKS `rm -rf` ("recursive rm is irreversible - human-gated"), so the round-2 `rm -rf
# "$BC_ISO_ROOT"` turned every claim/check/status/release under shims into an rc-1 "failure" on top
# of a "claim: OK". So each destructive step is wrapped so it can NEVER change the exit code, and
# `2>/dev/null` also swallows the guard's block message so a normal shimmed run stays quiet. The
# leaked temp dir under a blocked `rm` is the correct trade: a false failure is worse than a temp
# dir the OS reaps, and a guarded runtime is exactly where deleting things is meant to be hard.
bc_cleanup() {
  bc_drop_scratch 2>/dev/null || true
  { [ -n "${BC_ISO_ROOT:-}" ] && rm -rf "$BC_ISO_ROOT" 2>/dev/null; } || true
  { [ -n "${bc_base:-}" ] && rm -rf "$bc_base" 2>/dev/null; } || true
  # SWAS-905: the board swap's two temp files (the new board and the pre-image copy) are registered here the moment they exist,
  # so an interrupted run (INT, TERM) leaves no `BACKLOG.md.XXXXXX` beside the board.
  { [ -n "${BC_TMP_A:-}" ] && rm -f "$BC_TMP_A" 2>/dev/null; } || true
  { [ -n "${BC_TMP_B:-}" ] && rm -f "$BC_TMP_B" 2>/dev/null; } || true
  return 0
}
BC_TMP_A=""; BC_TMP_B=""; BC_WROTE=""; BC_SWAP_RECHECK=""
# SWAS-905 (round 3): an INT or TERM runs the cleanup and then EXITS (130 / 143). The old shape returned from the handler and let the run
# carry on, so an interrupted move could still reach its rename after the temp files were gone. EXIT keeps the cleanup as before.
trap 'bc_cleanup' EXIT
trap 'bc_cleanup; exit 130' INT
trap 'bc_cleanup; exit 143' TERM

# ── CONTRIBUTOR MODE (SWAS-1291 P3a, S6a) ────────────────────────────────────────────────────────
# Every verb runs step 0 ONCE, in the parent shell, after its arguments are parsed (bc_km_step0), and the verbs that write
# judge the clone before their first write (bc_km_enter). A contributor answer (the remote's default branch does not carry
# the kit, or could not be read) refuses with status 12 and one message; adopted and own change nothing. `local` (no git
# remote at all) keeps the local claims of SWAS-783 and refuses only the pushes. Status 12 is used by nothing else here.
# bc_km_say <verb> <what was seen> <what is refused> <what to do instead> — the one refusal sentence, on stderr.
bc_km_say() {
  printf '%s: %s — %s refused: %s. Instead: %s.\n' "$1" "$2" "$1" "$3" "$4" >&2
}
# bc_km_step0 <verb> -> rc 0 and BC_ISO_ROOT made (template spelled out, TMPDIR checked first by step 0), or rc 12.
bc_km_step0() {
  # the repository-redirect refusal (rc 2, its own sentence) is older than step 0 and runs first, so a GIT_DIR / GIT_COMMON_DIR with no remote keeps it
  if [ -n "${GIT_DIR:-}" ] || [ -n "${GIT_COMMON_DIR:-}" ]; then
    if bc_remote_state >/dev/null; then :; else return 2; fi
  fi
  if kit_mode_step0 >&2; then :; else   # MUT-BC-STEP0
    bc_km_say "$1" "contributor mode (the environment could not be read: a git variable, a shell function or a TMPDIR inside a repository is set)" "every write" "unset it and run $1 again"
    return 12
  fi
  BC_ISO_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX" 2>/dev/null || echo '')
  return 0
}
# bc_km_enter <verb> <what it writes> <instead> <local-mode> — step 0, then the judgement of this clone.
# <local-mode> 0: refused when there is no remote (a ref-only push verb) · 1: allowed unless the remote is reachable (its pushes
# are refused) · 2: allowed (it writes no push).
bc_km_enter() {
  bc_km_step0 "$1" || return $?
  # Inside .git there is no work tree, and the git dir is judged; neither readable refuses (review item 2).
  _kt=$(git rev-parse --show-toplevel 2>/dev/null) || _kt=$(git rev-parse --absolute-git-dir 2>/dev/null) || { echo "$1: not inside a git repository; nothing was changed." >&2; return 2; }   # MUT-TOPLEVEL
  _kd=$(printf '%s' "$BC_REMOTE" | tr -d '[:cntrl:]')
  if _ka=$(kit_mode "$_kt" "$BC_REMOTE"); then :; fi
  case "$_ka" in
    own) return 0 ;;
    adopted) bc_km_record "$1" "$2" "$3" "$_kt" "$_ka"; return 0 ;;
    local)
      _kseen="no git remote is named here"; _kdo="add the team's remote with git remote add origin <url> and run $1 again"
      case "$4" in
        2) return 0 ;;
        1) _kdo="add the remote by name: git remote add origin <url>"   # an alias (insteadOf) reaches origin, but no remote is named: it answers local, not contributor mode (errata E8; P3a GO Q3, N8)
           if _ks=$(bc_remote_state 2>/dev/null); then :; else _ks=none; fi
           [ "$_ks" = reachable ] || return 0 ;;   # MUT-BC-LOCALPUSH
      esac
      bc_km_say "$1" "$_kseen" "$2" "$_kdo" ;;
    "contributor definite")
      bc_km_say "$1" "contributor mode ($_kd's default branch does not carry the kit)" "$2" "$3" ;;
    *)
      bc_km_say "$1" "contributor mode ($_kd's default branch does not carry the kit, or: could not be read: ${_ka#contributor unverified })" "$2" "$3" ;;
  esac
  return 12   # MUT-BC-GATE
}
# bc_km_board <verb> <what it writes> <instead> — the board file is judged on its own (an absolute BOARD_CLAIM_BOARD can name a
# file in another repository): anything but adopted, local or own refuses before the board is written.
bc_km_board() {
  # kit_mode_file clears a caller's GIT_CEILING_DIRECTORIES in its own discovery (BC04 proves it), so nothing is unset here
  if _kb=$(kit_mode_file "$BC_BOARD"); then :; fi
  case "$_kb" in
    adopted|local|own) return 0 ;;
  esac
  bc_km_say "$1" "contributor mode (the repository holding the board $(printf '%s' "$BC_BOARD" | tr -d '[:cntrl:]') does not carry the kit, or could not be read)" "$2" "$3"
  return 12   # MUT-BC-BOARD
}
# ── SWAS-1291 (P3a, S6b): the pushes and the deciding reads run on the URL the probe tested ─────────────────────────────────
# bc_km_record <verb> <writes> <instead> <toplevel> <answer> — in the PARENT shell, after an `adopted` answer (kit_mode itself ran
# in a subshell): loads the probe's inputs (no network) and keeps the tested push URL. When BC_REMOTE is not a configured
# remote NAME (not listed by `git remote`), kit_mode_load takes BC_REMOTE itself, the literal URL or path, as the push URL
# (docs/architecture/2026-12-05-contributor-mode-p3-design.md:120). The real kit_mode answers "contributor unverified url" for
# such a remote, so this branch runs only from a copy whose lib answers adopted (the kit's own selftests); kit_mode_recheck reloads
# through the same function, so the recheck and bc_f2_gate see the same URL. An empty URL is not refused here (a verb
# that never pushes is unaffected); every push site fails closed on it (bc_f2_gate, and kit_mode_recheck for a form-1 push).
bc_km_record() {
  BC_KM_VERB=$1; BC_KM_WRITES=$2; BC_KM_INSTEAD=$3; BC_KM_TOP=$4; BC_KM_ANS=$5; BC_KM_URL=""
  if kit_mode_load "$BC_KM_TOP" "$BC_REMOTE" >/dev/null 2>&1 && [ -n "${KM_PUSH_URLS-}" ]; then BC_KM_URL=${KM_PUSH_URLS%"$_nl"}; fi
  return 0
}
# bc_km_refuse <step> — the one refusal sentence of a re-check or a gate that failed; rc 12
bc_km_refuse() {
  _kd=$(printf '%s' "$BC_REMOTE" | tr -d '[:cntrl:]')
  bc_km_say "$BC_KM_VERB" "contributor mode ($_kd's default branch does not carry the kit, or: could not be read: $1)" "$BC_KM_WRITES" "$BC_KM_INSTEAD"
  return 0
}
# bc_km_recheck — before EVERY push: steps 0-2 again, locally, and the push URL still the tested one; rc 0, or 12 with the sentence.
# A clone judged anything but adopted (own, local, or not judged at all) has nothing to compare, and is as it was.
bc_km_recheck() {
  [ -n "$BC_KM_ANS" ] || return 0
  if kit_mode_recheck "$BC_KM_TOP" "$BC_REMOTE" "$BC_KM_URL" "$BC_KM_ANS"; then return 0; fi   # MUT-BC-RECHECK
  if _kp=$(_km_pre); then :; else _kp=""; fi
  case "$_kp" in "contributor unverified "*) bc_km_refuse "${_kp#contributor unverified }" ;; *) bc_km_refuse url ;; esac
  return 12
}
# bc_f2_gate <throwaway dir> — before a form-2 push: the scratch remote must give the tested URL back (no rewrite), then the
# re-check. rc 0, or 12 with the dir removed. A clone that was not judged adopted pushes as it did.
bc_f2_gate() {
  [ -n "$BC_KM_ANS" ] || return 0
  if [ -z "$BC_KM_URL" ]; then { rm -rf "$1" >/dev/null 2>&1; } || :; bc_km_refuse url; return 12; fi
  if ! kit_mode_norewrite "$1" "$BC_KM_URL"; then { rm -rf "$1" >/dev/null 2>&1; } || :; bc_km_refuse url; return 12; fi
  if bc_km_recheck; then return 0; fi
  { rm -rf "$1" >/dev/null 2>&1; } || :
  return 12
}
# bc_f2_push <throwaway dir> <git push args…> — the form-2 push: through the prepped dir's origin (the tested URL), under the
# probe's own environment, unsigned (bc_iso_dir wrote commit.gpgsign false on top of the prep). Not judged: the old push.
bc_f2_push() {
  _fd=$1; shift
  if [ -z "$BC_KM_ANS" ]; then KIT_CLAIM_FRONT_DOOR=1 git -C "$_fd" push "$(bc_remote_url)" "$@"; return $?; fi
  ( KIT_CLAIM_FRONT_DOOR=1; export KIT_CLAIM_FRONT_DOOR; kit_mode_git "$_fd" push origin "$@" )   # MUT-BC-F2URL
}
# bc_fetch_in <dir> <src> <dst> — the bounded read fetch in a throwaway dir: on the tested URL (the prepped dir's origin) when the
# clone was judged adopted, else on the fetch URL as it always was.
bc_fetch_in() {
  if [ -n "$BC_KM_URL" ] && [ -z "$BC_URL_OVERRIDE" ]; then kit_mode_git "$1" fetch --no-tags --depth=1 origin "$2:$3"; return $?; fi
  git -C "$1" fetch --no-tags --depth=1 "$(bc_remote_url)" "$2:$3"
}
# bc_ls <ls-remote args…> — a deciding read of the remote's refs: through kit_mode_git on the tested URL when judged adopted
# (a scratch dir carries the prepped origin), else `git ls-remote <remote>` as it was. Args are everything after the remote.
bc_ls() {
  _lso=""
  while [ $# -gt 0 ]; do
    case "$1" in -*) _lso="$_lso $1"; shift ;; *) break ;; esac
  done
  if [ -n "$BC_KM_URL" ] && [ -z "$BC_URL_OVERRIDE" ] && [ -n "$BC_ISO_ROOT" ]; then
    _lsd=$(bc_iso_dir) || return 1
    _lsr=0
    # shellcheck disable=SC2086
    kit_mode_git "$_lsd" ls-remote $_lso origin "$@" >"$_lsd/out" 2>"$_lsd/err" || _lsr=$?
    cat "$_lsd/out"; cat "$_lsd/err" >&2
    { rm -rf "$_lsd" >/dev/null 2>&1; } || :
    return "$_lsr"
  fi
  # shellcheck disable=SC2086
  git ls-remote $_lso "$BC_REMOTE" "$@"
}

bc_usage() {
  echo "usage:" >&2
  echo "  board-claim.sh claim   <ROW-ID> [--branch <name>] [--links <text>] [--dry-run] [--board-already-moved] [--lease-token <sha>]" >&2
  echo "  board-claim.sh release <ROW-ID> [--stale] [--lease-token <sha>]" >&2
  echo "  board-claim.sh move    <ROW-ID> <in-review|done|blocked> [--cell-text <one line>] [--pr <number>] [--branch <name>] [--lease-token <sha>]   (md: board.sh move is the front door; in-review needs --pr)" >&2
  echo "  board-claim.sh check   [<ROW-ID> [--default] | --all]" >&2
  echo "  board-claim.sh status" >&2
  echo "  board-claim.sh claim-ref   <ROW-ID> [--branch <name>] [--then <shell-command>] [--lease-token <sha>]" >&2
  echo "  board-claim.sh release-ref <ROW-ID> [--stale] [--then <shell-command>] [--lease-token <sha>]" >&2
  echo "  board-claim.sh publish" >&2
  echo "  board-claim.sh --selftest" >&2
}

# ── ROW-ID GRAMMAR — THE FIRST THING THAT RUNS, BEFORE ANY NETWORK OR BOARD READ ────────────────
# The row id becomes a REF NAME (`refs/claims/<ROW-ID>`), so it is validated at the front door
# against the board's own backticked-identifier shape: an initial [A-Z0-9] then [A-Z0-9-]. That
# refuses `/` (ref escape), `..` (illegal ref component), whitespace, control bytes, `~^:?*[`,
# a leading `-` (option injection) and lowercase, offline, with no partially-composed refspec.
# ⚠️ THIS IS A DELIBERATE SECOND COPY of `conformance/backlog-lib.sh::row_id_ok`, for the reason
# the board-read block at :210-224 gives: this script must run before and independently of the
# conformance tree. The copy is GATED, not merely disclosed — `backlog-current.sh --selftest`'s
# `rid/twin` leg compares the two `case` bodies byte for byte and reds on any drift. Edit one, edit
# both, or that leg will say so.
bc_row_ok() {
  case "$1" in
    '')            return 1 ;;
    [!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789]*)    return 1 ;;
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-]*)  return 1 ;;
  esac
  [ "${#1}" -le 128 ] || return 1   # SWAS-905: one bound, 1-128, outside the case the twin leg compares
  return 0
}
bc_require_row() {
  if bc_row_ok "$1"; then return 0; fi
  echo "board-claim: invalid row id '$(printf '%s' "$1" | tr -d '[:cntrl:]')' — a row id must match [A-Z0-9][A-Z0-9-]*, 1-128 characters (it becomes a ref name)." >&2
  return 2
}

# ── THE DECLARED SESSION — `<toplevel>/.kit-run/session.id` (B2 decision 1) ─────────────────────
# ONE id per worktree, for the life of the worktree: minted by `claim` when absent, read by
# everything else. It is DECLARED, NEVER AUTHENTICATED — a coordination mechanism so `status` and
# `resume` can say which session holds a row, and an input to NOTHING that authorizes anything. A
# file rather than an env var because an inherited variable follows a `cd` into another worktree;
# that removes the ACCIDENTAL route, and nothing more (B4 decision 2's sentence still stands).
#
# ⚠️ HYGIENE IS NOT DECORATION HERE [sec-1, HIGH]. Writes under `.kit-run/` are NOT control-plane to
# the guard, so a planted `.kit-run/session.id -> hooks/pre-push` would turn the next `claim` — the
# OWNER'S own, from `!` — into a truncating write onto the control plane, and `-> /dev/zero` would
# hang the read. So this follows `scripts/runaway-guard.sh`'s state-dir discipline exactly (the
# `rg_safe_dir`/`rg_safe_file` shapes, re-derived here because this script must run without it):
# refuse (rc 2, NAMING the path) unless `.kit-run` is a real non-symlink uid-owned directory and the
# file is absent, or a regular non-symlink LINK-COUNT-1 uid-owned file. `-L` is tested BEFORE `-e`
# for the dangling-symlink plant (the append would CREATE the target). The read is bounded by
# `head -c 256` before the grammar runs, and a malformed file is REFUSED, never sanitized into a
# value: half a session id is a worse answer than a named refusal.
BC_SESSION_MAX_BYTES=256
bc_session_file() { # -> <toplevel>/.kit-run/session.id, or empty outside a work tree
  _bstop=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  [ -n "$_bstop" ] || return 0
  printf '%s/.kit-run/session.id\n' "$_bstop"
}
bc_session_refuse() { # <path> <why>
  echo "board-claim: REFUSED (2) — '$1' $2." >&2
  echo "             The declared session id is per-worktree state; a planted or malformed one is" >&2
  echo "             refused, never followed and never sanitized into a value. Remove or fix the file." >&2
  return 2
}
# bc_session_read <file> -> echo the id (empty when the file is absent); rc 0 ok · 2 refused
bc_session_read() {
  [ -L "$1" ] && { bc_session_refuse "$1" "is a symlink; refusing to read or write THROUGH it"; return 2; }
  [ -e "$1" ] || return 0
  [ -f "$1" ] || { bc_session_refuse "$1" "is not a regular file"; return 2; }
  # shellcheck disable=SC3067  # `-O` is outside POSIX test and MEASURED present on every shell this
  # runs under (dash 0.5.12, bash 3.2 on macOS, the CI ubuntu /bin/sh); a shell lacking it makes `[`
  # fail, which lands on the refusal — the fail-CLOSED direction, by construction.
  [ -O "$1" ] || { bc_session_refuse "$1" "is not owned by this user"; return 2; }
  _bsln=$(ls -ld -- "$1" 2>/dev/null | awk '{print $2}')
  if [ "$_bsln" != 1 ]; then
    bc_session_refuse "$1" "has link count $_bsln, not 1 (a hard-linked state file is a plant)"; return 2
  fi
  _bsraw=$(head -c "$BC_SESSION_MAX_BYTES" -- "$1" 2>/dev/null || true)
  # Command substitution strips TRAILING newlines, so a well-formed one-line file leaves NO newline
  # in `_bsraw`; any embedded newline means the file carries a second line.
  # ⚠️ THE PATTERN IS A LITERAL NEWLINE IN SINGLE QUOTES, NOT `$(printf '\n')` — and that was a real
  # bug, caught RED by this leg's own fixtures: command substitution strips the trailing newline from
  # `printf '\n'` too, so the pattern collapsed to the EMPTY STRING and `*""*` matched every file.
  # Every well-formed session id was refused as "more than one line".
  _bsnl='
'
  case "$_bsraw" in
    *"$_bsnl"*) bc_session_refuse "$1" "carries more than one line"; return 2 ;;
  esac
  case "$_bsraw" in
    '')                       bc_session_refuse "$1" "is empty"; return 2 ;;
    *[!A-Za-z0-9._-]*)        bc_session_refuse "$1" "is not [A-Za-z0-9._-]{1,64}"; return 2 ;;
  esac
  if [ "${#_bsraw}" -gt 64 ]; then
    bc_session_refuse "$1" "is longer than 64 characters"; return 2
  fi
  printf '%s\n' "$_bsraw"
  return 0
}
# bc_session_id [--mint] -> echo the id, or `unknown` when there is no work tree; rc 0 · 2 refused
# The mint is `mktemp` inside `.kit-run` + `mv` under `umask 077`: a RENAME replaces a planted link
# rather than following it, and the file is never world-readable for a moment.
bc_session_id() {
  _bsmint=0; [ "${1:-}" = --mint ] && _bsmint=1
  _bsf=$(bc_session_file)
  [ -n "$_bsf" ] || { printf 'unknown\n'; return 0; }
  _bsdir=$(dirname -- "$_bsf")
  if [ -L "$_bsdir" ]; then
    bc_session_refuse "$_bsdir" "is a symlink; refusing to keep session state in a redirected directory"
    return 2
  fi
  if [ -e "$_bsdir" ]; then
    [ -d "$_bsdir" ] || { bc_session_refuse "$_bsdir" "is not a directory"; return 2; }
    # shellcheck disable=SC3067  # see the note in bc_session_read: measured-present, fail-closed if not.
    [ -O "$_bsdir" ] || { bc_session_refuse "$_bsdir" "is not owned by this user"; return 2; }
  fi
  if _bsid=$(bc_session_read "$_bsf"); then :; else return 2; fi
  if [ -n "$_bsid" ]; then printf '%s\n' "$_bsid"; return 0; fi
  if [ "$_bsmint" != 1 ]; then printf 'unknown\n'; return 0; fi
  [ -d "$_bsdir" ] || (umask 077; mkdir -p "$_bsdir") || {
    bc_session_refuse "$_bsdir" "could not be created"; return 2; }
  _bsnew="s-$(date -u +%Y%m%d)-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
  _bstmp=$(umask 077; mktemp "$_bsdir/session.XXXXXX") || {
    bc_session_refuse "$_bsf" "could not be minted (mktemp failed in its directory)"; return 2; }
  (umask 077; printf '%s\n' "$_bsnew" > "$_bstmp") && mv -f "$_bstmp" "$_bsf" || {
    rm -f "$_bstmp" 2>/dev/null || true
    bc_session_refuse "$_bsf" "could not be minted (the atomic rename failed)"; return 2; }
  printf '%s\n' "$_bsnew"
  return 0
}

# ── BRANCH GRAMMAR — VALIDATED AT WRITE **AND** AT EVERY READ (B2 decision 2, sec-2) ────────────
# A branch name reaches `git fetch`, `git ls-remote` and `gh` in later verbs. `do_claim` used to
# write `branch:` unvalidated and `bc_field` strips control bytes only, so a front-door claim with
# `--branch '--upload-pack=<cmd>'` was a LEGITIMATE claim whose value a later reader would hand to
# git as a bare argument — remote command execution on the next reader's machine, the owner's
# included. Two layers, and the offline one runs FIRST because `git check-ref-format --branch` would
# itself parse a leading `-` as an option (and expands `@{-1}`):
#   (a) an offline charset/shape refusal: non-empty, no leading `-`, only [A-Za-z0-9._/-], no `@{`;
#   (b) git's own `check-ref-format --branch`, which owns the rest of the ref grammar (`..`, `//`,
#       trailing `.lock`, a lone `@`, control bytes).
# Every verb that passes a branch onward passes it as a FULL REFSPEC (`refs/heads/<b>:…`) or as
# `--head=<b>` to `gh` — a `refs/heads/` prefix cannot be an option, and `--head=` is one token.
bc_branch_ok() {
  case "$1" in
    '')                    return 1 ;;
    -*)                    return 1 ;;
    *[!A-Za-z0-9._/-]*)    return 1 ;;
    *'@{'*)                return 1 ;;
  esac
  git check-ref-format --branch "$1" >/dev/null 2>&1 || return 1
  return 0
}
bc_require_branch() { # <value> <where>
  if bc_branch_ok "$1"; then return 0; fi
  echo "board-claim: '$(printf '%s' "$1" | tr -d '[:cntrl:]' | cut -c1-80)' is not a valid branch name ($2)." >&2
  echo "             A branch value becomes an argument to git and gh, so it is held to" >&2
  echo "             [A-Za-z0-9._/-] plus git's own check-ref-format --branch, at write AND at read." >&2
  return 2
}

# ── THE REMOTE PROBE — absent and unreachable are DIFFERENT ANSWERS ─────────────────────────────
# `git ls-remote --exit-code <remote> <ref>`: 0 = present · 2 = the remote ANSWERED and does not have
# it · anything else = the remote did not answer. `git fetch` exits 128 for both of the last two, so
# its rc cannot split them — the measured lesson from promotion-verify.sh's record transaction,
# reused rather than rediscovered. Echoes the claim's sha on rc 0.
bc_probe() { # <ref> -> stdout sha (when present); rc 0 present · 2 absent · 3 unreachable
  # ⚠️ `$?` IS CAPTURED IN THE `else` BRANCH, NEVER AFTER `fi`. POSIX gives an `if` with no
  # else-clause the status 0 when its condition FAILS, so `if cmd; then …; fi; rc=$?` reads 0 for a
  # command that just failed — every unreachable remote would have been reported as "present". The
  # same class (R-1) bit the previous slice; the shape below is the cure, and it is not optional.
  if _bc_out=$(bc_ls --exit-code "$1" 2>/dev/null); then
    printf '%s\n' "$_bc_out" | awk '{print $1; exit}'
    return 0
  else
    _bc_rc=$?
  fi
  if [ "$_bc_rc" = 2 ]; then return 2; fi
  return 3
}

bc_unreachable() { # <ref>
  echo "board-claim: cannot reach $BC_REMOTE — 'git ls-remote $BC_REMOTE $1' did not answer." >&2
  echo "             A claim decision taken against a remote this process cannot read is exactly the" >&2
  echo "             race this mechanism exists to end, so proceeding blind is REFUSED (rc 2)." >&2
}

# ── THE REMOTE'S STATE — "no remote configured" and "unreachable" are DIFFERENT ANSWERS (SWAS-783) ───
# bc_remote_state -> none | unreachable | reachable on stdout; rc 2 (sentence on stderr) when a git environment
# variable redirects the repository and the state would otherwise be `none`.
#   * It tries the remote FIRST (`git ls-remote`), so an `url.<x>.insteadOf origin` rule or an `./origin` directory
#     is `reachable` even with no `git remote` entry.
#   * `none` needs all three: no answer from that `ls-remote`, an empty `git remote`, AND BOARD_CLAIM_REMOTE
#     strictly unset (`${X+x}`; an EMPTY one is "set" — `:-origin` would fold it into the default and local mode
#     must not). So the selftest's missing-path seam is never `none`.
#   * GIT_DIR / GIT_COMMON_DIR exported to an empty repository must not reach local mode in a project that has a
#     remote, so only where the state would be `none` do they refuse. GIT_CONFIG* is not covered: it cannot hide
#     the repository's own remote config.
#   * The namespace is `refs/local-claims`, NOT `refs/kit/*`: the guard denies raw writes under `refs/kit/*` (R22, the
#     kit-base trust chain), and a claim is a data blob that kit-update never reads.
BC_LOCAL_NS="refs/local-claims"
bc_remote_state() {
  git rev-parse --git-dir >/dev/null 2>&1 || { printf 'unreachable\n'; return 0; }
  if git ls-remote "$BC_REMOTE" 'refs/claims/*' >/dev/null 2>&1; then printf 'reachable\n'; return 0; fi   # MUT-LC10
  [ -z "$(git remote 2>/dev/null)" ] || { printf 'unreachable\n'; return 0; }
  [ -z "${BOARD_CLAIM_REMOTE+x}" ] || { printf 'unreachable\n'; return 0; }   # MUT-LC9
  if [ -n "${GIT_DIR:-}" ] || [ -n "${GIT_COMMON_DIR:-}" ]; then
    echo "board-claim: a git environment variable redirects this repository; unset it before claiming" >&2
    return 2
  fi
  printf 'none\n'   # MUT-LC1
}

# bc_read_at <url> <ref> — bc_read_claim against another URL (the handover reads origin through the URL that
# `git ls-remote --get-url` resolved). It sets a variable, so call it ONLY inside a command substitution.
bc_read_at() { BC_URL_OVERRIDE=$1; bc_read_claim "$2"; }

# A local claim is a plain ref, never a symbolic one. An entry with a symref is refused and never read, published or
# deleted: a write that followed it would land on the branch it points at. The sentence names the way out.
bc_local_symref() { # <ref> -> rc 0 when the ref is a symbolic ref
  [ -n "$(git for-each-ref --format='%(symref)' "$1" 2>/dev/null)" ]
}
bc_local_symref_refuse() { # <ref>
  _lsr=$(printf '%s' "$1" | tr -d '[:cntrl:]')
  echo "board-claim: $_lsr is a symbolic ref, and a local claim never is; it is refused, and never read, published or deleted." >&2
  echo "             If it is yours to remove, in a plain terminal: git update-ref --no-deref -d $_lsr" >&2
}
# bc_local_exists <ref> -> rc 0 when that exact ref is listed (a symbolic ref included).
bc_local_exists() { [ "$(git for-each-ref --format='%(refname)' "$1" 2>/dev/null)" = "$1" ]; }

# bc_read_local <ref> -> print the CLAIM blob of a local claim, read in place with `git cat-file` (no fetch, so no
# URL is formed). The same bounds as bc_read_claim: the blob is SIZED before it is read, a blob with no `claimant:`
# field is MALFORMED, and a `branch:` that is not a valid branch name is refused. A symbolic ref is refused first.
bc_read_local() {
  if bc_local_symref "$1"; then bc_local_symref_refuse "$1"; return 1; fi
  _rl_size=$(git cat-file -s "$1:CLAIM" 2>/dev/null) || return 1
  case "$_rl_size" in ''|*[!0-9]*) return 1 ;; esac
  if [ "$_rl_size" -gt "$BC_CLAIM_MAX_BYTES" ]; then
    echo "board-claim: the CLAIM blob at $1 is $_rl_size bytes, past the $BC_CLAIM_MAX_BYTES-byte bound. Refusing to read a holder out of it." >&2
    return 1
  fi
  _rl_txt=$(git cat-file blob "$1:CLAIM" 2>/dev/null) || return 1
  case "$_rl_txt" in
    *"claimant: "*) ;;
    *)
      echo "board-claim: the CLAIM blob at $1 is MALFORMED — no 'claimant:' field in its first $BC_CLAIM_MAX_BYTES bytes. Refusing to read a holder out of it." >&2
      return 1 ;;
  esac
  _rl_br=$(printf '%s\n' "$_rl_txt" | grep '^branch: ' | head -1 | cut -d' ' -f2- | tr -d '[:cntrl:]')
  if [ -n "$_rl_br" ] && ! bc_branch_ok "$_rl_br"; then
    echo "board-claim: the CLAIM blob at $1 is MALFORMED — its 'branch:' field is not a valid branch name. Refusing to read a holder out of it." >&2
    return 1
  fi
  printf '%s\n' "$_rl_txt"
}

# bc_local_create <ref> <commit> -> rc 0 when the ref was created. The old value is the ZERO object id, so git
# refuses when the ref exists: that IS the compare-and-swap. The zero id is as long as a real id in this repository
# (40 on SHA-1, 64 on SHA-256). `--no-deref` keeps a symbolic ref from redirecting the write to the branch it names.
bc_local_create() {
  _lz=$(printf '%0*d' "${#2}" 0)   # MUT-LC2
  KIT_CLAIM_FRONT_DOOR=1 git update-ref --no-deref "$1" "$2" "$_lz" >/dev/null 2>&1   # MUT-LC19
}

# bc_local_rows -> one row id per line, for every ref in the local namespace.
bc_local_rows() {
  git for-each-ref --format='%(refname)' "$BC_LOCAL_NS/" 2>/dev/null \
    | awk -v p="$BC_LOCAL_NS/" 'index($0, p) == 1 { print substr($0, length(p) + 1) }'
}

# bc_wip_gate <verb> <others> <what> [<label>] -> rc 0 under the ceiling (or no guard) · 2 at it, sentence on stderr.
# <others> is the number of OTHER claims in progress, exactly what `runaway-guard.sh wip --count` takes.
bc_wip_gate() {
  [ -f "$BC_GUARD" ] || return 0
  if _wgout=$(sh "$BC_GUARD" wip --count "$2" 2>&1); then return 0; fi
  echo "$1: ${4:-REFUSED} — this machine is at its work-in-progress ceiling." >&2
  printf '%s\n' "$_wgout" | sed 's/^/       /' >&2
  echo "       WIP is counted from $3, against MAX_WIP in .kit/budget.conf." >&2
  echo "       Finish or release a slice (\`board-claim.sh release\`), or raise MAX_WIP — which is a ratified act, like every other ceiling in that file." >&2
  return 2
}

# ── THE LOCAL CLAIM — md backend, remote state `none` only (SWAS-783) ────────────────────────────────
# The same orphan CLAIM commit as the remote claim, in its own namespace. The create-only `update-ref` (old value
# the zero object id: refuse if the ref exists) IS the compare-and-swap — written FIRST, the holder read only when
# it refuses, the push-then-read shape of the remote path, so there is no probe-then-write race. Reads of the
# holder go through bc_read_local (git cat-file, in place), so the size and branch bounds apply.
# These two functions read do_claim's variables (_row _branch _name _email _me _when _session _dry _moved).
bc_claim_local() {
  _lref="$BC_LOCAL_NS/$_row"
  _lwn=$(git for-each-ref --format='%(refname)' "$BC_LOCAL_NS/" 2>/dev/null \
           | awk -v me="$_lref" '$1 != "" && $1 != me { n++ } END { print n + 0 }')
  bc_wip_gate claim "$_lwn" "the local claims (\`$BC_LOCAL_NS/*\`, excluding \`$_row\`)" || return 2
  if [ "$_dry" = 1 ]; then
    if git rev-parse -q --verify "$_lref" >/dev/null 2>&1; then bc_local_holder; return $?; fi
    echo "claim: DRY RUN — would record a local claim on $_lref as '$_name <$_email>' from branch '$_branch' at $_when; board untouched."
    return 0
  fi
  _blob=$(printf 'row: %s\nclaimant: %s <%s>\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\n' \
            "$_row" "$_name" "$_email" "$_branch" "$_when" "$_session" | git hash-object -w --stdin)
  _tree=$(printf '100644 blob %s\tCLAIM\n' "$_blob" | git mktree)
  _commit=$(printf 'claim %s\n' "$_row" | git commit-tree "$_tree")
  if bc_local_create "$_lref" "$_commit"; then
    echo "board-claim: this repository has no git remote yet; the claim on $_row is recorded in this repository and is published to origin by the next claim, release or 'board.sh publish' once origin exists."
    echo "claim: OK — \`$_row\` claimed LOCALLY as $_lref ($_commit)"
    echo "       claimant '$_name <$_email>' · branch '$_branch' · at $_when"
    bc_board_move recorded
    return $?
  fi
  bc_local_holder
  return $?
}

# bc_local_holder — the local ref would not take the create-only write (or a dry run found it held): read the
# holder and apply the remote path's rules. The same session short-circuits; the same claimant and branch
# resumes with a CHILD commit under a compare-and-swap on the sha that was read; anyone else is rc 3.
bc_local_holder() {
  if bc_local_symref "$_lref"; then bc_local_symref_refuse "$_lref"; return 2; fi
  _held=$(git rev-parse -q --verify "$_lref" 2>/dev/null || true)
  _txt=""
  if [ -n "$_held" ]; then _txt=$(bc_read_local "$_lref" || true); fi
  if [ -z "$_txt" ]; then
    echo "claim: could not write the local claim $_lref, and no existing claim could be read from it. Nothing was moved." >&2
    return 2
  fi
  if [ "$(bc_field "$_txt" claimant)" = "$_me" ] && [ "$(bc_field "$_txt" branch)" = "$_branch" ]; then
    _wassess=$(bc_claim_session "$_txt")
    if [ "$_wassess" = "$_session" ]; then
      echo "claim: held by you since $(bc_field "$_txt" claimed-at) — \`$_row\` on branch '$_branch' (a local claim, $_held)."
      echo "       Nothing written, board NOT edited. This is the resume path, not a new claim."
      return 0
    fi
    if [ "$_dry" = 1 ]; then
      echo "claim: DRY RUN — would extend the local claim on $_lref with a child commit for session '$_session' (was '$_wassess'); nothing written."
      return 0
    fi
    _rblob=$(printf 'row: %s\nclaimant: %s <%s>\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\nresumed-at: %s\n' \
               "$_row" "$_name" "$_email" "$_branch" "$(bc_field "$_txt" claimed-at)" "$_session" "$_when" | git hash-object -w --stdin)
    _rtree=$(printf '100644 blob %s\tCLAIM\n' "$_rblob" | git mktree)
    _rcommit=$(printf 'claim %s resumed by session %s\n' "$_row" "$_session" | git commit-tree "$_rtree" -p "$_held")
    if KIT_CLAIM_FRONT_DOOR=1 git update-ref --no-deref "$_lref" "$_rcommit" "$_held" >/dev/null 2>&1; then   # MUT-LC24
      echo "board-claim: this repository has no git remote yet; the claim on $_row is recorded in this repository and is published to origin by the next claim, release or 'board.sh publish' once origin exists."
      echo "claim: OK — \`$_row\` RESUMED locally; session '$_wassess' -> '$_session' ($_rcommit)."
      echo "       The local claim now carries both sessions as a chain; the board is NOT edited."
      return 0
    fi
    echo "claim: REFUSED — the local resume write on $_lref did not hold (the claim moved since it was read)." >&2
    echo "       The existing claim is left untouched. Re-run: this verb re-reads the claim and will extend whatever is there now." >&2
    return 2
  fi
  echo "claim: $(bc_holder_line "$_txt")" >&2
  echo "       Row \`$_row\` is ALREADY CLAIMED (a local claim in this repository). Release it (\`board-claim.sh release $_row\`) or take another row." >&2
  return 3
}

# ── THE HANDOVER — local claims go to origin once it exists (SWAS-783) ───────────────────────────────
# bc_publish_local runs first in `claim`, `release` and `publish` when the remote is `reachable` and the local
# namespace is not empty. It counts WIP over origin PLUS the local claims before it pushes anything: over the
# ceiling, `claim` and `publish` push nothing (rc 2); `release` prints the sentence as a warning and publishes
# nothing but goes on, because a release only lowers WIP and must never be blocked by it. Each claim is
# validated field by field (row = ref name, claimant = me, branch well-formed, claimed-at / resumed-at in the
# timestamp format the local write produces, session in its read grammar, blob within the size bound), must have
# its row In Progress on the md board naming the same branch, and is then RE-MINTED: a fresh single-entry orphan
# commit built from those fixed fields alone, so nothing else in the local object (an extra tree entry, a parent,
# a stray blob line) ever reaches origin. Only that commit is pushed, through the front door with NO `+`;
# accepted -> the local ref is deleted under a lease; rejected -> origin's claim is read: the same row, claimant
# and branch means already published (the local ref goes); anything else is a collision, a per-row warning that
# keeps the local ref and refuses only that row. Every read here resolves the remote through
# `git ls-remote --get-url`, so an insteadOf rule in this repository's config applies to a read made from a
# throwaway directory too.
BC_PUB_COLLIDED=""; BC_PUB_BAD=0; BC_PUB_DONE=0; BC_PUB_STOPPED=0
bc_pub_collided() { case " $BC_PUB_COLLIDED " in *" $1 "*) return 0 ;; esac; return 1; }

# bc_same_claim <claim-text> <claim-text> -> rc 0 when both name the same row, claimant and branch.
bc_same_claim() {
  [ "$(bc_field "$1" row)" = "$(bc_field "$2" row)" ] \
    && [ "$(bc_field "$1" claimant)" = "$(bc_field "$2" claimant)" ] \
    && [ "$(bc_field "$1" branch)" = "$(bc_field "$2" branch)" ]
}

# bc_ts_ok <value> -> rc 0 when it is exactly the timestamp format the local write produces (%Y-%m-%dT%H:%M:%SZ).
bc_ts_ok() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) return 0 ;;
  esac
  return 1
}

# bc_session_ok <value> -> rc 0 when it is a session id in the read grammar, [A-Za-z0-9._-]{1,64}.
bc_session_ok() {
  case "$1" in
    ''|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  [ "${#1}" -le 64 ]
}

# bc_board_names <row> <branch> -> rc 0 when the md board shows <row> under In Progress with a Links cell that names
# <branch> in the canonical form the claim writes (branch `<name>`). The same by-column read as --board-already-moved.
bc_board_names() {
  [ -f "$BC_BOARD" ] || return 1
  _bn_line=$(bc_row_line "$BC_BOARD" "In Progress" "$1")
  [ -n "$_bn_line" ] || return 1
  _bn_bounds=$(bc_section_bounds "$BC_BOARD" "In Progress")
  _bn_hdr=$(awk -v n="${_bn_bounds% *}" 'NR==n' "$BC_BOARD")
  _bn_col=$(bc_col_index "$_bn_hdr" "Links")
  [ -n "$_bn_col" ] || return 1
  _bn_links=$(bc_cell "$(awk -v n="$_bn_line" 'NR==n' "$BC_BOARD")" "$_bn_col")
  case "$_bn_links" in
    *'branch `'"$2"'`'*) return 0 ;;
  esac
  return 1
}

# bc_remint <row> <claimant> <branch> <claimed-at> <session> <resumed-at or empty> -> echoes a fresh orphan claim
# commit built from these fixed fields alone, with the same hash-object, mktree and commit-tree as the local write.
bc_remint() {
  if [ -n "$6" ]; then
    _rm_blob=$(printf 'row: %s\nclaimant: %s\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\nresumed-at: %s\n' \
                 "$1" "$2" "$3" "$4" "$5" "$6" | git hash-object -w --stdin) || return 1
  else
    _rm_blob=$(printf 'row: %s\nclaimant: %s\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\n' \
                 "$1" "$2" "$3" "$4" "$5" | git hash-object -w --stdin) || return 1
  fi
  _rm_tree=$(printf '100644 blob %s\tCLAIM\n' "$_rm_blob" | git mktree) || return 1
  printf 'claim %s\n' "$1" | git commit-tree "$_rm_tree"
}

# bc_pub_drop — delete the local ref under a lease on the sha that was published.
bc_pub_drop() {
  KIT_CLAIM_FRONT_DOOR=1 git update-ref --no-deref -d "$_pr_ref" "$_pr_sha" >/dev/null 2>&1 || echo "publish: warning: the local ref $_pr_ref could not be deleted; the next publish will find the claim on origin and delete it." >&2   # MUT-LC26
}

# bc_ts_future <timestamp> -> rc 0 when it is later than now (a validated, fixed-width UTC stamp compares as text).
bc_ts_future() {
  _tf_now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  [ "$1" != "$_tf_now" ] && [ "$(printf '%s\n%s\n' "$1" "$_tf_now" | LC_ALL=C sort | tail -n 1)" = "$1" ]
}

# bc_pub_validate <row> <my-identity> — reads the local claim at _pr_ref and sets _pr_txt _pr_branch _pr_sess _pr_cat
# _pr_rat, plus _pr_bad: empty when every field passes its own grammar, else the name of the first that does not.
# The published timestamps and session come from the LOCAL record: they are checked for shape and for not being in the
# future, not proved.
bc_pub_validate() {
  _pr_txt=$(bc_read_local "$_pr_ref" || true)
  _pr_branch=$(bc_field "$_pr_txt" branch)
  _pr_sess=$(bc_field "$_pr_txt" session); _pr_sess=${_pr_sess%% *}
  _pr_cat=$(bc_field "$_pr_txt" claimed-at)
  _pr_rat=$(bc_field "$_pr_txt" resumed-at)
  _pr_bad=""
  if [ -z "$_pr_txt" ]; then _pr_bad=blob; fi
  if [ -z "$_pr_bad" ] && [ "$(bc_field "$_pr_txt" row)" != "$1" ]; then _pr_bad=row; fi   # MUT-LC8
  if [ -z "$_pr_bad" ] && [ "$(bc_field "$_pr_txt" claimant)" != "$2" ]; then _pr_bad=claimant; fi
  if [ -z "$_pr_bad" ] && ! bc_branch_ok "$_pr_branch"; then _pr_bad=branch; fi
  if [ -z "$_pr_bad" ] && ! bc_ts_ok "$_pr_cat"; then _pr_bad=claimed-at; fi
  if [ -z "$_pr_bad" ] && bc_ts_future "$_pr_cat"; then _pr_bad=claimed-at; fi   # MUT-LC21
  if [ -z "$_pr_bad" ] && ! bc_session_ok "$_pr_sess"; then _pr_bad=session; fi
  if [ -z "$_pr_bad" ] && [ -n "$_pr_rat" ] && ! bc_ts_ok "$_pr_rat"; then _pr_bad=resumed-at; fi
  if [ -z "$_pr_bad" ] && [ -n "$_pr_rat" ] && bc_ts_future "$_pr_rat"; then _pr_bad=resumed-at; fi
  return 0
}

# bc_have_identity -> rc 0 when user.name and user.email are both set (the published claimant comes from them).
bc_have_identity() {
  [ -n "$(git config user.name 2>/dev/null || true)" ] && [ -n "$(git config user.email 2>/dev/null || true)" ]
}

# bc_publish_row <row> <origin-url> <my-identity> -> rc 0 handled · 9 origin stopped answering
bc_publish_row() {
  _pr_row=$1; _pr_ref="$BC_LOCAL_NS/$1"
  if ! bc_row_ok "$_pr_row"; then
    echo "publish: not published: '$(printf '%s' "$_pr_row" | tr -d '[:cntrl:]' | cut -c1-80)' fails validation (row id)" >&2
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  if bc_local_symref "$_pr_ref"; then
    bc_local_symref_refuse "$_pr_ref"
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  _pr_sha=$(git rev-parse -q --verify "$_pr_ref" 2>/dev/null) || return 0
  bc_pub_validate "$_pr_row" "$3"
  if [ -n "$_pr_bad" ]; then
    echo "publish: not published: $_pr_row fails validation ($_pr_bad); it is left for the holder to release" >&2
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  if ! bc_board_names "$_pr_row" "$_pr_branch"; then   # MUT-LC18
    echo "publish: not published: $_pr_row has no matching In Progress row" >&2
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  if _pr_new=$(bc_remint "$_pr_row" "$3" "$_pr_branch" "$_pr_cat" "$_pr_sess" "$_pr_rat"); then :; else
    echo "publish: not published: $_pr_row could not be re-minted from its validated fields" >&2
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  if ! bc_km_recheck; then return 12; fi   # SWAS-1291 (S6b): steps 0-2 again, and the tested URL, right before the push
  if KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" "$_pr_new:refs/claims/$_pr_row" >/dev/null 2>&1; then   # MUT-LC17
    bc_pub_drop
    echo "publish: \`$_pr_row\` published to $BC_REMOTE as refs/claims/$_pr_row ($_pr_new); the local claim is gone."
    BC_PUB_DONE=$((BC_PUB_DONE + 1)); return 0
  fi
  if bc_probe "refs/claims/$_pr_row" >/dev/null; then
    _pr_otxt=$(bc_read_at "$2" "refs/claims/$_pr_row" || true)
    _pr_pub=0
    if [ -n "$_pr_otxt" ] && bc_same_claim "$_pr_otxt" "$_pr_txt"; then _pr_pub=1; fi   # MUT-LC7
    if [ "$_pr_pub" = 1 ]; then
      bc_pub_drop
      echo "publish: \`$_pr_row\` was already on $BC_REMOTE as the same claim; the local claim is gone."
      BC_PUB_DONE=$((BC_PUB_DONE + 1)); return 0
    fi
    _pr_holder=$(bc_field "$_pr_otxt" claimant)
    if [ -n "$_pr_holder" ]; then :; else _pr_holder="an unreadable claim"; fi
    echo "publish: warning: local claim on $_pr_row collides with $_pr_holder on origin; release it with 'board.sh release $_pr_row'" >&2
    BC_PUB_COLLIDED="$BC_PUB_COLLIDED $_pr_row"; BC_PUB_BAD=$((BC_PUB_BAD + 1))
    return 0   # MUT-LC6
  else
    _pr_prc=$?
  fi
  if [ "$_pr_prc" = 2 ]; then
    echo "publish: not published: \`$_pr_row\` — the push to $BC_REMOTE was refused and origin holds no claim on it" >&2
    BC_PUB_BAD=$((BC_PUB_BAD + 1)); return 0
  fi
  return 9
}

bc_publish_local() { # <claim|release|publish> [<own row>] -> rc 0 handled · 2 over the ceiling (claim, publish)
  _pbverb=$1; _pbown=${2:-}
  BC_PUB_COLLIDED=""; BC_PUB_BAD=0; BC_PUB_DONE=0; BC_PUB_STOPPED=0
  _pbrows=$(bc_local_rows)
  [ -n "$_pbrows" ] || return 0
  if ! bc_have_identity; then   # MUT-LC22
    echo "$_pbverb: no git identity (user.name / user.email) — the claim's committer IS the claimant." >&2
    if [ "$_pbverb" = release ]; then
      echo "release: the local claims were not published; the release goes on." >&2
      return 0
    fi
    return 2
  fi
  if _pbrefs=$(bc_ls 'refs/claims/*' 2>/dev/null); then :; else
    BC_PUB_STOPPED=1
    echo "$_pbverb: origin stopped answering before the local claims were published; nothing was pushed." >&2
    return 0
  fi
  _pbtot=$( { printf '%s\n' "$_pbrefs" | awk '$2 != "" { sub(/^refs\/claims\//, "", $2); print $2 }'; printf '%s\n' "$_pbrows"; } \
              | awk 'NF == 1 && !seen[$1]++ { n++ } END { print n + 0 }')
  _pbwhat="origin (\`refs/claims/*\`) plus the local claims"
  if [ "$_pbtot" -gt 0 ]; then
    if [ "$_pbverb" = release ]; then   # MUT-LC16
      bc_wip_gate release $((_pbtot - 1)) "$_pbwhat" warning || {
        echo "release: the local claims were not published (the total is over the ceiling); the release goes on, because a release only lowers WIP." >&2
        return 0; }
    else
      bc_wip_gate "$_pbverb" $((_pbtot - 1)) "$_pbwhat" || return 2
    fi
  fi
  _pburl=$(git ls-remote --get-url "$BC_REMOTE" 2>/dev/null || printf '%s' "$BC_REMOTE")
  _pbme="$(git config user.name 2>/dev/null || true) <$(git config user.email 2>/dev/null || true)>"
  for _pbr in $_pbrows; do
    # a release of a still-local row deletes it locally (bc_release_local); it is never published first
    if [ "$_pbverb" = release ] && [ "$_pbr" = "$_pbown" ]; then continue; fi   # MUT-LC20
    if bc_publish_row "$_pbr" "$_pburl" "$_pbme"; then :; else
      _pbrc=$?
      if [ "$_pbrc" = 12 ]; then return 12; fi   # SWAS-1291 (S6b): the re-check refused; nothing further is pushed
      BC_PUB_STOPPED=1
      echo "$_pbverb: origin stopped answering; no further local claim was pushed." >&2
      break
    fi
  done
  return 0
}

# do_publish — the handover on its own. rc 0 every claim handled (or none to publish) · 1 a claim collided,
# failed validation or was refused · 2 usage / no origin yet / unreachable / over the ceiling / origin stopped.
do_publish() {
  if [ $# -gt 0 ]; then echo "publish: takes no arguments" >&2; bc_usage; return 2; fi
  bc_km_enter publish "it pushes claims" "none needed" 1 || return $?
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  _pn=$(bc_local_rows | awk 'END { print NR }')
  if [ "$_bcst" = none ]; then
    if [ "$_pn" = 0 ]; then echo "publish: no local claims to publish (and no git remote yet)."; return 0; fi
    echo "publish: this repository has no git remote yet; $_pn local claim(s) stay local until origin exists. Create the remote and push main once (START-HERE.md, The first push), then run publish again." >&2
    return 2
  fi
  if [ "$_bcst" = unreachable ]; then bc_unreachable 'refs/claims/*'; return 2; fi
  if [ "$_pn" = 0 ]; then echo "publish: no local claims to publish."; return 0; fi
  if ! bc_have_identity; then
    echo "publish: no git identity (user.name / user.email) — the claim's committer IS the claimant." >&2
    return 2
  fi
  bc_publish_local publish || return $?
  if [ "$BC_PUB_STOPPED" = 1 ]; then return 2; fi
  if [ "$BC_PUB_BAD" != 0 ]; then
    echo "publish: $BC_PUB_DONE published, $BC_PUB_BAD not (see above)." >&2
    return 1
  fi
  echo "publish: $BC_PUB_DONE local claim(s) handled."
  return 0
}

# bc_release_local — release <ROW> where the holder's ref is in the local namespace (reads _row and _stale).
# A plain release deletes the local ref under a lease and writes no claims-log entry, as a plain release writes
# none today. It also clears a colliding local claim, so a collision can always be resolved.
bc_release_local() {
  _lref="$BC_LOCAL_NS/$_row"
  if bc_local_symref "$_lref"; then bc_local_symref_refuse "$_lref"; return 1; fi
  if [ "$_stale" = 1 ]; then
    echo "board-claim: a stale release needs origin to prove the claim is stale; release it as the holder, or publish first" >&2
    return 1
  fi
  _lsha=$(git rev-parse -q --verify "$_lref" 2>/dev/null || true)
  _txt=$(bc_read_local "$_lref" || true)
  _name=$(git config user.name 2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  _me="$_name <$_email>"
  if [ -z "$_txt" ]; then
    echo "release: $_lref exists but its CLAIM is unreadable or malformed, so it cannot be shown to be yours ('$_me')." >&2
    echo "         It is a ref in your own repository: remove it, in a plain terminal, with \`git update-ref --no-deref -d $_lref\` if it is yours to remove." >&2
    return 1
  fi
  echo "release: $(bc_holder_line "$_txt") (a local claim)"
  if [ "$(bc_field "$_txt" claimant)" != "$_me" ]; then
    echo "release: REFUSED — \`$_row\` is held by '$(bc_field "$_txt" claimant)', not by you ('$_me')." >&2
    return 1
  fi
  if KIT_CLAIM_FRONT_DOOR=1 git update-ref --no-deref -d "$_lref" "$_lsha" >/dev/null 2>&1; then   # MUT-LC27
    echo "release: OK — $_lref deleted (was $_lsha)"
    return 0
  fi
  echo "release: FAILED — could not delete $_lref (it moved since it was read)." >&2
  return 1
}

# bc_check_local_one <row> — `check <ROW>` with no remote. rc 0 ONLY when this branch holds a local claim on the
# row; anything else is rc 2, never 1: without origin nothing can prove a claim absent, and `backlog-presence
# --claims` reads rc 1 as "no claim".
bc_check_local_one() {
  _lref="$BC_LOCAL_NS/$1"
  if git rev-parse -q --verify "$_lref" >/dev/null 2>&1; then
    _txt=$(bc_read_local "$_lref" || true)
    _curbr=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '(detached)')
    if [ -n "$_txt" ] && [ "$(bc_field "$_txt" branch)" = "$_curbr" ]; then
      echo "check: $(bc_holder_line "$_txt") (a local claim; no git remote yet; local claims only)"
      printf 'claim-holder: %s\n' "$(bc_field "$_txt" claimant)"
      printf 'claim-branch: %s\n' "$(bc_field "$_txt" branch)"
      printf 'claim-at: %s\n'     "$(bc_field "$_txt" claimed-at)"
      printf 'claim-session: %s\n' "$(bc_claim_session "$_txt")"
      return 0
    fi
  fi
  echo "check: no local claim on \`$1\` held by this branch — no git remote yet; local claims only, so nothing can prove a claim absent (rc 2)." >&2
  return 2
}
# bc_check_local_all — `check --all` with no remote: the local claims. rc 0 some · 1 none.
bc_check_local_all() {
  _cla=$(bc_local_rows)
  if [ -z "$_cla" ]; then echo "check: no local claims (no git remote yet; local claims only)"; return 1; fi
  _cln=0
  for _clr in $_cla; do
    _cln=$((_cln + 1))
    _clt=$(bc_read_local "$BC_LOCAL_NS/$_clr" 2>/dev/null || true)
    if [ -n "$_clt" ]; then
      printf 'check: %s/%s — %s\n' "$BC_LOCAL_NS" "$_clr" "$(bc_holder_line "$_clt")"
    else
      printf 'check: %s/%s — (claim present; CLAIM unreadable)\n' "$BC_LOCAL_NS" "$_clr"
    fi
  done
  echo "check: $_cln local claim(s); no git remote yet; local claims only"
  return 0
}
# bc_status_local — `status` with no remote: each local claim, labelled as not yet visible to anyone else.
bc_status_local() {
  _sla=$(bc_local_rows)
  if [ -z "$_sla" ]; then echo "status: no local claims (no git remote yet; local claims only)"; return 1; fi
  _sln=0
  for _slr in $_sla; do
    _sln=$((_sln + 1))
    _slt=$(bc_read_local "$BC_LOCAL_NS/$_slr" 2>/dev/null || true)
    echo ""
    echo "claim: \`$_slr\` ($BC_LOCAL_NS/$_slr)"
    if [ -z "$_slt" ]; then echo "  holder:        (CLAIM unreadable or malformed — refused at read)"; continue; fi
    echo "  holder:        $(bc_field "$_slt" claimant)"
    echo "  branch:        $(bc_field "$_slt" branch)"
    echo "  claimed-at:    $(bc_field "$_slt" claimed-at)"
    echo "  session:       $(bc_claim_session "$_slt") (declared, never authenticated)"
    echo "  reading:       LOCAL (not on origin; invisible to every other clone until it is published)"
  done
  echo ""
  echo "status: $_sln local claim(s); no git remote yet; local claims only"
  return 0
}

# bc_read_claim <ref> -> print the CLAIM blob. The ref is fetched into an ISOLATED THROWAWAY git dir
# (fix round 2 — never the caller's clone, whose `.git/shallow` would then have the operator's next
# push rejected; see the isolated-reads block above) and the dir is removed immediately.
# ⚠️ BOUNDED, BECAUSE THE BLOB IS WRITTEN BY WHOEVER HELD THE REF (S-L4). `--depth=1` fetches the one
# orphan commit and nothing behind it, and the blob is SIZED BEFORE IT IS READ so a multi-megabyte
# `CLAIM` cannot be slurped into a shell variable by anyone with push rights. A blob that carries no
# `claimant:` field inside that bound is MALFORMED and is refused out loud — never parsed into a
# holder sentence, because "CLAIMED by  at  on " is a worse answer than a named refusal.
# ⚠️ AND THE SIZING IS ALSO THE EXISTENCE TEST, WHICH IS WHY IT IS `git cat-file -s` AND NOT A PIPE.
# Reviewer R-10 at fix round 2: this used to be `if _bc_txt=$(git show …:CLAIM | head -c N)`, whose
# status is HEAD's and never git's — `head` succeeds on an empty stream, so a claim ref carrying no
# CLAIM file at all took the `then` arm with an empty variable, the `else` arm was unreachable code,
# and the caller was told the blob was MALFORMED when the truth was that there was no blob at all.
# Two different broken states must not print the same sentence: the MISSING case now returns quietly
# (the caller says "unreadable") and only a PRESENT, fieldless blob is called MALFORMED.
# ⚠️ AND EVERY CALL SITE LETS THAT REFUSAL THROUGH: they used to read `$(bc_read_claim … 2>/dev/null)`,
# which swallowed the MALFORMED line and made "refused out loud" false. Leg (l) caught it.
BC_CLAIM_MAX_BYTES=4096
bc_read_claim() {
  _rc_gd=$(bc_iso_dir) || return 1
  if ! bc_fetch_in "$_rc_gd" "$1" refs/scratch >/dev/null 2>&1; then
    { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :; return 1
  fi
  if _bc_size=$(git -C "$_rc_gd" cat-file -s refs/scratch:CLAIM 2>/dev/null); then
    :
  else
    { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :; return 1
  fi
  case "$_bc_size" in
    ''|*[!0-9]*) { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :; return 1 ;;
  esac
  if [ "$_bc_size" -gt "$BC_CLAIM_MAX_BYTES" ]; then
    { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :
    echo "board-claim: the CLAIM blob at $1 is $_bc_size bytes, past the $BC_CLAIM_MAX_BYTES-byte" >&2
    echo "             bound. Refusing to read a holder out of it." >&2
    return 1
  fi
  _bc_txt=$(git -C "$_rc_gd" show refs/scratch:CLAIM 2>/dev/null)
  { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :
  case "$_bc_txt" in
    *"claimant: "*) ;;
    *)
      echo "board-claim: the CLAIM blob at $1 is MALFORMED — no 'claimant:' field in its first" >&2
      echo "             $BC_CLAIM_MAX_BYTES bytes. Refusing to read a holder out of it." >&2
      return 1 ;;
  esac
  # ⚠️ THE BRANCH IS VALIDATED HERE, AT THE READ, FOR EVERY CALLER (B2 decision 2, sec-2). The CLAIM
  # blob is written by whoever holds the ref; a `branch:` that is an option string would otherwise be
  # handed to `git`/`gh` by `status`, `release --stale` and `resume`. A blob carrying one is MALFORMED
  # and is refused out loud, exactly like a fieldless one — never parsed into a holder sentence.
  _bc_br=$(printf '%s\n' "$_bc_txt" | grep '^branch: ' | head -1 | cut -d' ' -f2- | tr -d '[:cntrl:]')
  if [ -n "$_bc_br" ] && ! bc_branch_ok "$_bc_br"; then
    echo "board-claim: the CLAIM blob at $1 is MALFORMED — its 'branch:' field is not a valid branch" >&2
    echo "             name. Refusing to read a holder out of it (the value would reach git as an" >&2
    echo "             argument on this machine)." >&2
    return 1
  fi
  printf '%s\n' "$_bc_txt"
  return 0
}

# bc_field <claim-text> <name> — read ONE field by FIXED NAME. The CLAIM file is untrusted text from
# a ref anyone with push rights can write, so it is never `eval`'d, never sourced, and every value is
# stripped of control bytes before it can reach a terminal.
bc_field() {
  printf '%s\n' "$1" | grep "^$2: " | head -1 | cut -d' ' -f2- | tr -d '[:cntrl:]'
}

# bc_claim_session <claim-text> — the DECLARED session id off a CLAIM, or `unknown`. The blob writes
# `session: <id> (declared)`, so the annotation is cut and only the id itself is returned; a value
# that is not in the read grammar reads `unknown` rather than reaching a terminal, because this field
# is DISPLAY ONLY and an unparseable one must not look like a fact.
bc_claim_session() {
  _bcs=$(bc_field "$1" session); _bcs=${_bcs%% *}
  case "$_bcs" in
    '')                  printf 'unknown\n'; return 0 ;;
    *[!A-Za-z0-9._-]*)   printf 'unknown\n'; return 0 ;;
  esac
  [ "${#_bcs}" -le 64 ] || { printf 'unknown\n'; return 0; }
  printf '%s\n' "$_bcs"
}

# bc_holder_line <claim-text> — the one-line holder sentence every refusal prints.
bc_holder_line() {
  printf 'CLAIMED by %s at %s on %s\n' \
    "$(bc_field "$1" claimant)" "$(bc_field "$1" claimed-at)" "$(bc_field "$1" branch)"
}

# ── BOARD READS — A SECOND COPY OF backlog-lib.sh's PARSER, AND THE DRIFT IS UNGATED ────────────
# Say it plainly (reviewer R-4 at fix round 1 struck the sentence that used to sit here, which
# claimed this file read the board "through backlog-lib.sh's parser, never a second one" while the
# next thirty lines inlined a copy of it). What is duplicated: the section/fence semantics of
# `section_rows`, `cell` and `col_index`. WHY, and it is a real reason rather than a shrug: this
# script must run BEFORE and INDEPENDENTLY of the conformance tree — its own selftest drives it
# inside throwaway clones that carry a BACKLOG.md and nothing else, so sourcing a library that lives
# under `conformance/` would make the verb untestable in the only fixture that proves it. The
# `bc_row_line` copy is additionally EXTENDED (it returns the file line number the edit needs, which
# `section_rows` does not expose), so it could not be a call even from the repo root.
# ⚠️ THE COST, STATED: nothing greps these two implementations against each other. A change to
# backlog-lib.sh's fence handling or cell trimming does NOT red anything here. `backlog-presence.sh`
# carries the same disclosure about its own reuse boundary at its `inprogress_hints` note — CROSS-CITE
# `conformance/backlog-presence.sh:248`. Folding the three parsers into one gated library is a
# follow-up on the board, not a thing this slice did.
# bc_row_section <board> <ROW-ID> -> the section heading the row sits under, or empty.
bc_row_section() {
  for _bs in "Ready" "In Progress" "In Review" "Blocked" "Released" "Done"; do
    if [ -n "$(bc_row_line "$1" "$_bs" "$2")" ]; then printf '%s\n' "$_bs"; return 0; fi
  done
  return 0
}

# bc_row_line <board> <section> <ROW-ID> -> the 1-based FILE line number of that row, or empty.
# Same section/fence semantics as backlog-lib.sh's section_rows (fenced examples are documentation,
# not live rows), extended only with the line number the edit needs. The Item cell (field 1) is read
# with the SAME odd-backslash-run join rule as bc_cell/bc_col_index (BOARD-PIPE-ESCAPE T4), so an
# escaped pipe ahead of the row's id inside the Item cell does not truncate it against a naive `$2`.
# A row whose escaping is malformed enough to still hide its id from this join is fail-CLOSED — claim
# refuses rather than acting on a row it cannot see — which is acceptable (design §6.5).
bc_row_line() {
  # SWAS-905: a 4th argument `count` switches this to COUNT mode: it prints how many rows of the section carry the id (bc_row_hits),
  # instead of the first matching line number. One parser, so `move` adds no second raw splitter.
  awk -F'|' -v sec="$2" -v want="$3" -v cnt="${4:-}" '
    /^[[:space:]]*```/ { infence = !infence; next }
    infence { next }
    $0 ~ "^## " sec "[[:space:]]*$" { inseg = 1; next }
    inseg && /^## / { inseg = 0 }
    inseg && /^[[:space:]]*\|/ {
      c = ""
      for (j = 2; j <= NF; j++) {
        c = (c == "") ? $j : c "|" $j
        t = c; run = 0
        while ((L = length(t)) > 0 && substr(t, L, 1) == "\\") { run++; t = substr(t, 1, L - 1) }
        if (run % 2 == 1) continue
        break
      }
      gsub(/^[ \t]+|[ \t]+$/, "", c)
      if (match(c, /`[^`]+`/)) {
        id = substr(c, RSTART + 1, RLENGTH - 2)
        if (id == want) { if (cnt == "count") n++; else { print NR; exit } }
      }
    }
    END { if (cnt == "count") print n + 0 }
  ' "$1"
}

# bc_section_bounds <board> <section> -> "<header-line> <last-row-line>" (0 0 when the table is absent).
bc_section_bounds() {
  awk -F'|' -v sec="$2" '
    /^[[:space:]]*```/ { infence = !infence; next }
    infence { next }
    $0 ~ "^## " sec "[[:space:]]*$" { inseg = 1; next }
    inseg && /^## / { inseg = 0 }
    inseg && /^[[:space:]]*\|/ { if (hdr == 0) hdr = NR; last = NR }
    END { print hdr + 0, last + 0 }
  ' "$1"
}

# bc_cell <row> <1-based index> — backlog-lib.sh's cell(), inlined so this script stays runnable from
# any cwd without sourcing a library that expects the repo root (see the block comment above). Same
# GFM-exact odd-backslash-run join rule as the library's cell() (BOARD-PIPE-ESCAPE T4): a `|` delimits
# a cell iff it is NOT preceded by an odd-length run of `\` — so `\|` keeps joining (an escaped pipe)
# while `\\|` (an even run — a literal trailing backslash, THEN a real delimiter) does not. RAW value
# returned, backslashes preserved (§6.7 of the design).
bc_cell() {
  printf '%s' "$1" | awk -F'|' -v i="$2" '
    {
      n=0; s=""
      for (j=2; j<=NF; j++) {
        s = (s=="") ? $j : s "|" $j
        t=s; run=0
        while ((L=length(t)) > 0 && substr(t,L,1)=="\\") { run++; t=substr(t,1,L-1) }
        if (run % 2 == 1) continue                        # odd backslash run -> the pipe was escaped, keep joining
        if (j==NF && s ~ /^[ \t]*$/) break                 # the trailing artifact after a closing "|" is not a column
        n++
        if (n==i) { v=s; gsub(/^[ \t]+|[ \t]+$/,"",v); print v; exit }
        s=""
      }
    }'
}

# bc_col_index <header-row> <column-name> -> the 1-based column index, or EMPTY when the table has no
# such column. backlog-lib.sh's col_index, inlined for the reason stated at the top of this block, and
# reconciled to the SAME odd-backslash-run rule as bc_cell (BOARD-PIPE-ESCAPE T4): an escaped pipe in
# a header cell must not shift every later column's resolved index by one.
# This exists so nothing here ever greps a WHOLE ROW LINE for a value that belongs to one cell: an
# Item cell that happens to mention a branch name is not a Links cell that names it (reviewer R-2).
bc_col_index() {
  printf '%s' "$1" | awk -F'|' -v want="$2" '
    {
      n=0; s=""
      for (j=2; j<=NF; j++) {
        s = (s=="") ? $j : s "|" $j
        t=s; run=0
        while ((L=length(t)) > 0 && substr(t,L,1)=="\\") { run++; t=substr(t,1,L-1) }
        if (run % 2 == 1) continue
        if (j==NF && s ~ /^[ \t]*$/) break
        n++
        v=s; gsub(/^[ \t]+|[ \t]+$/,"",v)
        if (v==want) { print n; exit }
        s=""
      }
    }'
}

# ── THE DECLARED BACKEND — RETIRED (TBG-SEAM-CONSUMERS-DERIVED T3, F5) ────────────────────────────
# `bc_backend` used to be a THIRD parse site duplicating conformance/backlog-lib.sh's `resolve_backend`
# (field-leading line, cut the annotation, lowercase, canonical token), so `claim` could refuse on a
# declared non-md backend (S-L5: a stray BACKLOG.md beside a `jira` declaration was a leftover nobody
# reads). It is retired: `claim-ref`/`release-ref` below are backend-agnostic (the git ref is the lock
# on EVERY backend), so the claim path no longer resolves a backend to refuse non-md at all. `claim`'s
# own board-move half still refuses when NO `BACKLOG.md` is present (`[ -f "$BC_BOARD" ]`, unchanged) —
# that is a real-file check, not a backend parse, so a stray board on a hosted-tracker project is no
# longer caught by a declaration read here. This is a disclosed behavioural narrowing, not an
# oversight: the row's own text names it ("the claim path no longer resolves a backend to refuse
# non-md"), and it trades a rare stray-file edge case for one fewer duplicated backend parser.

# bc_new_row <target-header-row> <item-cell> <owner> <started> <links> — compose the In Progress row
# BY COLUMN NAME from the target table's own header, never by hardcoded position: a board whose
# schema gains a column must not silently shift every value one cell to the left.
# BOARD-PIPE-ESCAPE T5 (C1): the four cell-derived values are passed via ENVIRON, NEVER `awk -v`.
# `-v` runs awk's OWN escape-sequence processing on the assigned string, so a source `\|` (an escaped
# pipe under the GFM-exact rule bc_cell/bc_col_index implement) is silently rewritten to a bare `|`
# before it ever reaches the `out` string — a byte the caller never asked to change, and one that adds
# a phantom column to the board the moment it is written. `ENVIRON[...]` reads the process environment
# verbatim; no escape processing happens on the way in.
bc_new_row() {
  printf '%s' "$1" | env BC_NR_ITEM="$2" BC_NR_OWNER="$3" BC_NR_STARTED="$4" BC_NR_LINKS="$5" \
    awk -F'|' '
    {
      out = "|"
      for (i = 2; i < NF; i++) {
        h = $i; gsub(/^[ \t]+|[ \t]+$/, "", h)
        v = "—"
        if (h == "Item")    v = ENVIRON["BC_NR_ITEM"]
        if (h == "Owner")   v = ENVIRON["BC_NR_OWNER"]
        if (h == "Started") v = ENVIRON["BC_NR_STARTED"]
        if (h == "Links")   v = ENVIRON["BC_NR_LINKS"]
        out = out " " v " |"
      }
      print out
    }'
}

# ── THE CHECKOUT LEASE (SWAS-192 slice A; scripts/checkout-lease.sh) ─────────────────────────────
# In a checkout that opted in (`kit.checkoutLease`), claim, release, claim-ref and release-ref each need the
# holder's `--lease-token`. A checkout that never opted in runs exactly as before. The check runs after the
# verb's own usage and grammar checks and before its first read of state or write. The key fails closed: with
# a lease ref present and the key gone, the gate refuses (rc 5). It is a DRIFT CONTROL between cooperating
# clients, not a boundary: the token is a ref's sha, so a same-user process can read and replay it.
# bc_lease_gate <verb> <token> -> rc 0 proceed · rc 5 refused (the sentence is printed by the lease verb)
bc_lease_gate() {
  _lsh=$(dirname -- "$BC_SELF")/checkout-lease.sh
  if [ ! -f "$_lsh" ]; then
    _lkey=$(git config --local --get kit.checkoutLease 2>/dev/null || true)
    [ -n "$_lkey" ] || return 0
    echo "$1: REFUSED — kit.checkoutLease is set but scripts/checkout-lease.sh is missing; restore it, or a human removes the key." >&2
    return 5
  fi
  if [ -n "$2" ]; then
    sh "$_lsh" gate --verb "$1" --lease-token "$2" || return $?
  else
    sh "$_lsh" gate --verb "$1" || return $?
  fi
}

# ── claim ───────────────────────────────────────────────────────────────────────────────────────
do_claim() {
  _row=""; _branch=""; _links=""; _dry=0; _moved=0; _ltok=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --lease-token)         [ $# -ge 2 ] || { echo "claim: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      --branch)              [ $# -ge 2 ] || { echo "claim: --branch needs a value" >&2; return 2; }; _branch=$2; shift 2 ;;
      --links)               [ $# -ge 2 ] || { echo "claim: --links needs a value" >&2; return 2; }; _links=$2; shift 2 ;;
      --dry-run)             _dry=1; shift ;;
      --board-already-moved) _moved=1; shift ;;
      -*)                    echo "claim: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)                     [ -z "$_row" ] || { echo "claim: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  bc_require_row "$_row" || return 2
  _ref="refs/claims/$_row"

  [ -n "$_branch" ] || _branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "(detached)")
  # THE BRANCH GRAMMAR RUNS HERE — before the board read, before the WIP count, before any network,
  # for the same reason the row grammar does: a refusal that has already pushed is not a refusal.
  # `(detached)` is the one non-ref value this verb mints itself and it is not a branch; it is held
  # to the same grammar as everything else (parentheses are refused), so a detached HEAD must name
  # its branch explicitly rather than have an unusable value written into the CLAIM.
  bc_require_branch "$_branch" "claim --branch" || return 2

  # SWAS-1291: step 0, then the contributor judgement, before the lease, the session mint and every other write. The board
  # file is judged on its own too (it can sit in another repository).
  bc_km_enter claim "it pushes $_ref and writes .kit-run/session.id" "assign yourself on the team's tracker" 1 || return $?
  bc_km_board claim "it rewrites the board file" "assign yourself on the team's tracker" || return $?

  bc_lease_gate claim "$_ltok" || return $?

  # THE DECLARED SESSION — minted here, offline, before the board read and before any network, for
  # the same reason the two grammars above run here: a hygiene refusal that has already pushed a ref
  # or rewritten the board is not a refusal. `claim` is the ONE verb that mints; every other reads.
  if _session=$(bc_session_id --mint); then :; else return 2; fi

  # BOARD PRECONDITION — refuse before touching the network. `claim` is the act of ENTERING In
  # Progress, so the row must exist and sit in Ready. `--board-already-moved` is the ONE exception
  # and it is not a bypass: the row must ALREADY sit In Progress AND its Links cell must name this
  # exact branch. It exists because this mechanism's own first live claim is made from a branch whose
  # design commit moved the row before the verb existed to do it.
  if [ ! -f "$BC_BOARD" ]; then
    echo "claim: no board at $BC_BOARD (run from the project root, or set BOARD_CLAIM_BOARD;" >&2
    echo "       or, on a hosted tracker, use \`claim-ref\` / \`sparkwright board claim\`)." >&2
    return 2
  fi
  # SWAS-905: a symlinked or hard-linked board is refused HERE, before the claim ref is pushed (the swap refuses it too, but only after
  # the push would have taken the claim).
  bc_board_safe "$BC_BOARD" claim || return 2
  # RETIRED (T3, F5): the declared-backend refusal (S-L5, `bc_backend`) used to sit here. A real
  # BACKLOG.md at $BC_BOARD is now the only precondition, regardless of any declared backend — see
  # the retirement note above `bc_backend`'s old definition.
  _sec=$(bc_row_section "$BC_BOARD" "$_row")
  if [ "$_moved" = 1 ]; then
    if [ "$_sec" != "In Progress" ]; then
      echo "claim: --board-already-moved was given but \`$_row\` sits in '${_sec:-no section}', not In Progress." >&2
      return 2
    fi
    # R-1/R-2 — THE LINKS CELL, PARSED BY COLUMN. This was a whole-line `grep -Fq` with NO leg: the
    # reviewer's `if false` mutant left the suite 68/68 green, and an Item cell that merely MENTIONED
    # the branch satisfied it. The column index comes from the In Progress table's OWN header, so a
    # board whose schema gains a column does not shift the check onto a neighbouring cell.
    _ipline=$(bc_row_line "$BC_BOARD" "In Progress" "$_row")
    _ipbounds=$(bc_section_bounds "$BC_BOARD" "In Progress")
    _iphdrline=${_ipbounds% *}
    _iphdrtxt=$(awk -v n="$_iphdrline" 'NR==n' "$BC_BOARD")
    _iplinkcol=$(bc_col_index "$_iphdrtxt" "Links")
    if [ -z "$_iplinkcol" ]; then
      echo "claim: --board-already-moved was given but the In Progress table on $BC_BOARD has no \`Links\` column to read the branch out of." >&2
      return 2
    fi
    _iprowtxt=$(awk -v n="$_ipline" 'NR==n' "$BC_BOARD")
    _iplinks=$(bc_cell "$_iprowtxt" "$_iplinkcol")
    # R-11 — ANCHORED ON THE CANONICAL FORM THE VERB ITSELF WRITES, `` branch `<name>` ``, and not on
    # a bare substring. A substring match makes every branch a prefix-match of its own descendants:
    # a Links cell naming `feat/x-2` satisfied `--branch feat/x`, so the flag bound the claim to a
    # DIFFERENT branch than the one the board records. The backticks are the delimiters, so the match
    # is exact at both ends without the check having to know the rest of the cell's punctuation.
    case "$_iplinks" in
      *'branch `'"$_branch"'`'*) ;;
      *)
        echo "claim: --board-already-moved was given but the In Progress \`Links\` cell for \`$_row\` does not name branch \`$_branch\` in the canonical form (branch \`<name>\`) (Links = [$(printf '%s' "$_iplinks" | tr -d '[:cntrl:]' | cut -c1-200)])." >&2
        echo "       Only the Links cell counts: a branch named in the Item cell is prose, not a binding." >&2
        return 2 ;;
    esac
  else
    if [ -z "$_sec" ]; then
      echo "claim: no row \`$_row\` on $BC_BOARD — a claim binds to a board row, and there is none." >&2
      return 2
    fi
    if [ "$_sec" != "Ready" ]; then
      echo "claim: row \`$_row\` sits in '$_sec', not Ready — only a Ready row can be claimed into In Progress." >&2
      return 2
    fi
  fi

  # IDENTITY IS RESOLVED BEFORE THE PROBE, not after it. It is an offline precondition (a missing
  # git identity refuses without a network round-trip), and — the reason it MOVED here at fix round 1
  # — the refusal branch below cannot tell "held by someone else" from "held by ME" without it.
  _name=$(git config user.name  2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  if [ -z "$_name" ] || [ -z "$_email" ]; then
    echo "claim: no git identity (user.name / user.email) — the claim's committer IS the claimant." >&2
    return 2
  fi
  _me="$_name <$_email>"
  _when=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # ── THE REMOTE'S STATE (SWAS-783) — the first remote touch. `none` (no remote at all) records the claim in
  # THIS repository (bc_claim_local); `reachable` first hands any local claims to origin, and only the colliding
  # row itself is refused for a collision; `unreachable` falls through to the refusal points below, which print
  # "cannot reach" — now only when a remote could exist.
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = none ]; then bc_claim_local; return $?; fi
  if [ "$_bcst" = reachable ]; then
    bc_publish_local claim "$_row" || return $?   # MUT-LC5
    if bc_pub_collided "$_row"; then
      echo "claim: REFUSED — the local claim on \`$_row\` collides with an existing claim on $BC_REMOTE (see above)." >&2
      echo "       Release the local one with \`board.sh release $_row\`, or take another row." >&2
      return 3
    fi
  fi

  # ── WIP — COUNTED FROM THE ORIGIN CLAIM REFS, NEVER FROM THE LOCAL BOARD (B4-CROSS-SESSION-BUDGET)
  # A parallel session's In Progress row lives on ITS branch and is invisible on the local board (the
  # header block records exactly this), and the local board is agent-writable besides — so a local
  # count would let three sessions each see one row and all claim under MAX_WIP=2, failing OPEN
  # against the very sessions it bounds. `refs/claims/*` on origin is the machine-truthful count.
  # ⚠️ IT RUNS BEFORE THE PROBE, and EXCLUDES the row being claimed. Both halves are load-bearing:
  # counted after the probe, the resume path would never reach it; counting the row's own ref, a
  # resume would be refused by the ceiling its own claim contributes to.
  # ⚠️ AND AN UNREACHABLE REMOTE REFUSES: a count of zero read off a remote this process cannot see is
  # the same blind decision the probe refuses to make.
  # A stale claim overcounts, conservatively; `release --stale` is the remedy.
  if [ -f "$BC_GUARD" ]; then
    if _bc_refs=$(bc_ls 'refs/claims/*' 2>/dev/null); then :; else
      bc_unreachable 'refs/claims/*'; return 2
    fi
    _wipn=$(printf '%s\n' "$_bc_refs" | awk -v me="$_ref" '$2 != "" && $2 != me { n++ } END { print n + 0 }')
    if _wipout=$(sh "$BC_GUARD" wip --count "$_wipn" 2>&1); then :; else
      # ANY non-zero refuses — rc 1 (over the ceiling) and rc 2 (a malformed MAX_WIP, a missing
      # value) are both answers that say "do not start a second slice", and neither is a green.
      echo "claim: REFUSED — this machine is at its work-in-progress ceiling." >&2
      printf '%s\n' "$_wipout" | sed 's/^/       /' >&2
      echo "       WIP is counted from \`refs/claims/*\` on $BC_REMOTE (excluding \`$_row\`), against" >&2
      echo "       MAX_WIP in .kit/budget.conf. Finish or release a slice (\`board-claim.sh release\`)," >&2
      echo "       or raise MAX_WIP — which is a ratified act, like every other ceiling in that file." >&2
      echo "       — if this row is held by another session, board-claim.sh check $_row will say so." >&2
      return 2
    fi
  fi

  # THE FORGE PROBE. Present -> someone holds it; absent -> proceed; no answer -> refuse.
  if _held=$(bc_probe "$_ref"); then
    _txt=$(bc_read_claim "$_ref" || true)
    # ── SELF-CLAIM IS A RESUME, NOT A COLLISION (reviewer R-5) ──────────────────────────────────
    # Re-running `claim` for a row THIS identity already holds ON THIS BRANCH used to be refused as
    # foreign — so the documented recovery from a partial failure (ref pushed, board edit lost) was
    # to release your own live claim and re-take it, which is the one operation this mechanism exists
    # to make dangerous. Both halves must match: a different branch under the same name is a second
    # session belonging to the same human, and that IS the double-claim.
    if [ -n "$_txt" ] \
       && [ "$(bc_field "$_txt" claimant)" = "$_me" ] \
       && [ "$(bc_field "$_txt" branch)" = "$_branch" ]; then
      _wassess=$(bc_claim_session "$_txt")
      if [ "$_wassess" = "$_session" ]; then
        echo "claim: held by you since $(bc_field "$_txt" claimed-at) — \`$_row\` on branch '$_branch' ($_held)."
        echo "       Nothing pushed, board NOT edited. This is the resume path, not a new claim."
        return 0
      fi
      # ── A COLD RESUME: SAME CLAIMANT, SAME BRANCH, A NEW SESSION (B2 decision 2) ───────────────
      # The claim ref becomes a small CHAIN — a CHILD commit of the claim that was read, oldest
      # first — so `status` and `resume` can say which sessions have held the row. A child IS a
      # fast-forward (the header's measured face), so NO leading `+`; and the push carries
      # `--force-with-lease=<ref>:<observed>` [sec-8] so it can only ever extend the claim this
      # process actually read. A claim that moved in between is LEFT ALONE.
      # ⚠️ STATED CEILING: two LIVE sessions of one human on one branch look exactly like a resume.
      # Nothing here proves the previous session is dead — it is named, and that is all.
      if [ "$_dry" = 1 ]; then
        echo "claim: DRY RUN — would extend the claim on $_ref with a child commit for session '$_session' (was '$_wassess'); nothing pushed."
        return 0
      fi
      # THE CHILD IS BUILT AND PUSHED FROM AN ISOLATED THROWAWAY DIR (fix round 2), never the
      # caller's clone: the `--depth=1` fetch of the parent would otherwise leave the operator's
      # clone shallow and get their next push rejected. Building the child here needs the parent
      # object present, which the fetch brings in; pushing a child whose parent the remote already
      # has is accepted even from a shallow dir (MEASURED on ubuntu). The dir carries the caller's
      # identity (bc_iso_dir), so `commit-tree` has a committer.
      _rc_gd=$(bc_iso_dir) || {
        _rcr=$?
        if [ "$_rcr" = 12 ]; then bc_km_refuse config; return 12; fi
        echo "claim: could not create a scratch area to extend the claim." >&2; return 2; }
      if ! bc_fetch_in "$_rc_gd" "$_ref" refs/scratch >/dev/null 2>&1; then
        { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :
        echo "claim: could not fetch the claim at $_ref to extend it; the existing claim is left untouched." >&2
        return 2
      fi
      _rblob=$(printf 'row: %s\nclaimant: %s <%s>\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\nresumed-at: %s\n' \
                 "$_row" "$_name" "$_email" "$_branch" "$(bc_field "$_txt" claimed-at)" \
                 "$_session" "$_when" | git -C "$_rc_gd" hash-object -w --stdin)
      _rtree=$(printf '100644 blob %s\tCLAIM\n' "$_rblob" | git -C "$_rc_gd" mktree)
      _rcommit=$(printf 'claim %s resumed by session %s\n' "$_row" "$_session" | git -C "$_rc_gd" commit-tree "$_rtree" -p "$_held")
      if ! bc_f2_gate "$_rc_gd"; then return 12; fi   # SWAS-1291 (S6b): no rewrite of the tested URL, then the re-check
      if bc_f2_push "$_rc_gd" --force-with-lease="$_ref:$_held" "$_rcommit:$_ref" >/dev/null 2>&1; then
        { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :
        echo "claim: OK — \`$_row\` RESUMED on $BC_REMOTE; session '$_wassess' -> '$_session' ($_rcommit)."
        echo "       The claim ref now carries both sessions as a chain; the board is NOT edited."
        echo "       Nothing here proves the previous session is gone — it is named, not judged."
        return 0
      fi
      { rm -rf "$_rc_gd" >/dev/null 2>&1; } || :
      echo "claim: REFUSED — the resume push on $_ref was rejected (the lease on $_held did not hold," >&2
      echo "       or the forge refused the update). The existing claim is left untouched." >&2
      echo "       Re-run: this verb re-reads the claim and will extend whatever is there now." >&2
      return 2
    fi
    if [ -n "$_txt" ]; then
      echo "claim: $(bc_holder_line "$_txt")" >&2
    else
      echo "claim: $_ref exists on $BC_REMOTE at $_held but its CLAIM could not be read." >&2
    fi
    echo "       Row \`$_row\` is ALREADY CLAIMED. Release it (\`board-claim.sh release $_row --stale\`) or take another row." >&2
    return 3
  else
    _prc=$?
    if [ "$_prc" != 2 ]; then bc_unreachable "$_ref"; return 2; fi
  fi

  if [ "$_dry" = 1 ]; then
    echo "claim: DRY RUN — would push a claim on $_ref as '$_name <$_email>' from branch '$_branch' at $_when; board untouched."
    return 0
  fi

  # THE ORPHAN CLAIM COMMIT — built with plumbing, so no checkout, no index and no working tree is
  # disturbed. hash-object -> mktree -> commit-tree, exactly three objects.
  # `session:` is DECLARED, never authenticated — the field says so in the blob itself, so a reader
  # of the raw ref cannot mistake it for an identity assertion (B2 decision 1).
  _blob=$(printf 'row: %s\nclaimant: %s <%s>\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\n' \
            "$_row" "$_name" "$_email" "$_branch" "$_when" "$_session" | git hash-object -w --stdin)
  _tree=$(printf '100644 blob %s\tCLAIM\n' "$_blob" | git mktree)
  _commit=$(printf 'claim %s\n' "$_row" | git commit-tree "$_tree")

  # NO LEADING '+'. The forge's non-fast-forward rejection is the SERVER-SIDE COMPARE-AND-SWAP that
  # makes this a claim rather than a note; a forced refspec would overwrite the very thing being
  # checked and turn the last writer into the winner.
  # KIT_CLAIM_FRONT_DOOR=1 — THE FRONT-DOOR SENTINEL, ON EVERY PUSH THIS SCRIPT MAKES (B2 decision
  # 5). The guard arm denies any push whose refspec destination is `refs/claims/` or
  # `refs/claims-log/`; under `kit-guard install-shims` every child `git` is graded, so without this
  # the arm would deny the exact door its own deny message points at. It is honoured ONLY from the
  # guard's PROCESS environment (typed into a command's text it is refused), and it is a DRIFT
  # CONTROL, not a boundary — an actor who can set the guard's environment can set this too.
  if ! bc_km_recheck; then return 12; fi   # SWAS-1291 (S6b): steps 0-2 again, and the tested URL, right before the push
  if ! KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" "$_commit:$_ref" >/dev/null 2>&1; then
    # Rejected. Either someone claimed it between the probe and the push (the race this exists for),
    # or the push itself failed. Read the ref and say which.
    _txt=$(bc_read_claim "$_ref" || true)
    if [ -n "$_txt" ]; then
      echo "claim: $(bc_holder_line "$_txt")" >&2
      echo "       The push was REJECTED (non-fast-forward): row \`$_row\` was claimed between this" >&2
      echo "       process's probe and its push. That rejection is the mechanism working." >&2
      return 3
    fi
    echo "claim: pushing $_ref to $BC_REMOTE failed and no claim could be read back. Nothing was moved." >&2
    return 2
  fi
  echo "claim: OK — \`$_row\` claimed on $BC_REMOTE as $_ref ($_commit)"
  echo "       claimant '$_name <$_email>' · branch '$_branch' · at $_when"
  bc_board_move
  return $?
}

# bc_table_swap <board> <del-line> <ins-after-line> <new-text> [<replace-line>] — the ONE delete-and-insert that
# `claim` and `move` share (SWAS-905): line <del-line> is dropped and <new-text> is written after line <ins-after-line>.
# With a <replace-line> the new text instead takes that line's place (a `None.` section rebuilt as a table); pass
# <ins-after-line> 0 then. Line numbers are 1-based FILE lines (0 matches nothing).
# BOARD-PIPE-ESCAPE T5 (C1): `del`/`ins`/`rep` are line NUMBERS (safe through `-v`); the new text is the
# COMPOSED ROW TEXT and goes through `ENVIRON` instead, for the same byte-preservation reason as
# `bc_new_row` below — `-v` would re-run awk's escape processing on the row and turn a source `\|`
# into a raw `|`, adding a phantom column to the board on every write.
# SWAS-905 hardening, both from the security read:
#   * The board is never rewritten through a symlink or a hard link (a planted `BACKLOG.md -> hooks/pre-push` would turn
#     the rename into a write onto the control plane, and a hard-linked board would be a second name for another file):
#     `bc_board_safe` (`[ -L ]` and a link count of 1) runs in `claim` BEFORE its claim ref is pushed, in `move` before the
#     board is read, and again here before anything is written.
#   * The temp file is `mktemp "<board>.XXXXXX"` made under umask 077, so its name cannot be predicted (a planted symlink at
#     a fixed name was followed by the old `> <board>.board-claim.$$`). It is made a copy of the board first (`cp -p`), so
#     it carries the board's OWN mode bits (nothing is forced to 644 or 755), and it is removed on any failure. It and the
#     pre-image copy are registered in BC_TMP_A / BC_TMP_B, which the EXIT/INT/TERM trap removes, so an interrupted run
#     leaves no `<board>.XXXXXX`.
#   * <expect-del-text> (6th argument) is the text the caller READ on line <del-line>. The awk aborts, and nothing is
#     renamed, when that line now differs: a board edited between the caller's read and this write is refused, not
#     rewritten by line number. An empty value skips the check.
#   * <expect-cksum> (7th argument) is the `cksum` of the WHOLE board when the caller began to read it: an edit anywhere else in
#     the board (not only on the deleted line) between the read and the write is refused before the rename. An EMPTY value is a refusal (rc 4), never a skip.
#   * On success the PRE-IMAGE (a `cp -p` copy of the board as it was) stays in BC_TMP_B, so a caller whose post-read fails can
#     put the board back (`bc_swap_restore`); a caller that is done calls `bc_swap_done`.
bc_board_safe() { # <board> <verb> -> rc 0 when the board is a regular file, not a symlink, with link count 1
  if [ -L "$1" ]; then echo "$2: $1 is a symlink — the board is never rewritten through one; nothing was changed." >&2; return 1; fi
  _bs_n=$(ls -ld -- "$1" 2>/dev/null | awk '{print $2}')
  if [ "$_bs_n" != 1 ]; then echo "$2: $1 has link count ${_bs_n:-unknown}, not 1 — a hard-linked board is never rewritten; nothing was changed." >&2; return 1; fi
  return 0
}
bc_board_cksum() { cksum < "$1" 2>/dev/null | awk '{print $1 "-" $2}'; }   # <board> -> the whole-file checksum and size
bc_swap_done() { rm -f "${BC_TMP_B:-}" 2>/dev/null || true; BC_TMP_B=""; }
BC_RESTORE_WHY=""
bc_swap_restore() { # <board> -> put the pre-image back, ONLY while the board is still exactly what the swap wrote (rc 0 when restored)
  BC_RESTORE_WHY=""
  [ -n "${BC_TMP_B:-}" ] && [ -f "$BC_TMP_B" ] || { BC_RESTORE_WHY="there is no pre-image"; return 1; }
  if [ -z "${BC_WROTE:-}" ] || [ "$(bc_board_cksum "$1")" != "$BC_WROTE" ]; then
    BC_RESTORE_WHY="the board changed again after the swap wrote it"; return 1
  fi
  if mv "$BC_TMP_B" "$1"; then BC_TMP_B=""; return 0; fi
  BC_RESTORE_WHY="the pre-image could not be moved back"; return 1
}
bc_table_swap() {
  bc_board_safe "$1" board-claim || return 1
  # an EMPTY read-time cksum (the 7th argument: a cksum that printed nothing, or a caller that took none) is a refusal, never a skip
  if [ -z "${7:-}" ]; then echo "board-claim: no read-time checksum of $1 (cksum gave nothing) — refusing to write blind; nothing was changed." >&2; return 4; fi
  bc_swap_done
  BC_TMP_A=$( umask 077; mktemp "$1.XXXXXX" ) || { BC_TMP_A=""; echo "board-claim: could not create a temporary file beside $1; nothing was changed." >&2; return 1; }
  BC_TMP_B=$( umask 077; mktemp "$1.XXXXXX" ) || { BC_TMP_B=""; rm -f "$BC_TMP_A" 2>/dev/null || true; BC_TMP_A=""; echo "board-claim: could not create a temporary file beside $1; nothing was changed." >&2; return 1; }
  _ts_rc=0
  # ONE copy of the board is taken (the pre-image, in BC_TMP_B); its checksum must equal the read-time one, and awk runs on THAT copy, so
  # what is compared is exactly what is edited. The board is re-checked just before the rename.
  cp -p "$1" "$BC_TMP_B" || _ts_rc=1
  if [ "$_ts_rc" -eq 0 ] && [ "$(bc_board_cksum "$BC_TMP_B")" != "$7" ]; then
    echo "board-claim: $1 changed between the read and the write (its checksum differs) — nothing was changed." >&2; _ts_rc=4
  fi
  if [ "$_ts_rc" -eq 0 ]; then cp -p "$BC_TMP_B" "$BC_TMP_A" || _ts_rc=1; fi
  if [ "$_ts_rc" -eq 0 ]; then
    env BC_NEWROW="$4" BC_EXPECT="${6:-}" awk -v del="$2" -v ins="$3" -v rep="${5:-0}" '
      NR == del { if (ENVIRON["BC_EXPECT"] != "" && $0 != ENVIRON["BC_EXPECT"]) exit 3; next }
      NR == rep { print ENVIRON["BC_NEWROW"]; next }
      { print }
      NR == ins { print ENVIRON["BC_NEWROW"] }
    ' "$BC_TMP_B" > "$BC_TMP_A" || _ts_rc=$?
  fi
  if [ "$_ts_rc" -eq 0 ]; then
    BC_WROTE=$(bc_board_cksum "$BC_TMP_A")
    # just before the rename: the board must be the file that was copied (cksum), still safe, and (move only) still the contained board.
    # STATED RESIDUAL: what remains is the gap between this check and the rename itself (see the move header's honest ceilings).
    if [ "$(bc_board_cksum "$1")" != "$7" ]; then
      echo "board-claim: $1 changed just before the write (its checksum differs) — nothing was changed." >&2; _ts_rc=4
    elif ! bc_board_safe "$1" board-claim; then _ts_rc=1
    elif [ "${BC_SWAP_RECHECK:-}" = 1 ] && { ! bc_board_contained || [ "$BC_BOARD" != "$1" ]; }; then
      echo "board-claim: $1 is no longer the contained board just before the write — nothing was changed." >&2; _ts_rc=1
    fi
  fi
  if [ "$_ts_rc" -eq 0 ]; then
    if mv "$BC_TMP_A" "$1"; then BC_TMP_A=""; else _ts_rc=$?; fi
  fi
  if [ "$_ts_rc" -ne 0 ]; then
    rm -f "$BC_TMP_A" 2>/dev/null || true; BC_TMP_A=""
    bc_swap_done
    if [ "$_ts_rc" -eq 3 ]; then echo "board-claim: line $2 of $1 is no longer the row that was read — the board changed under this move; nothing was changed." >&2; fi
  fi
  return "$_ts_rc"
}

# bc_board_move — the board half of a claim (remote or local): the row moves Ready -> In Progress, uncommitted.
# It reads do_claim's variables (_row _branch _links _name _moved) and runs only after the claim is recorded.
bc_board_move() {
  if [ "$_moved" = 1 ]; then
    echo "claim: board NOT edited — --board-already-moved: \`$_row\` already sits In Progress naming '$_branch'."
    return 0
  fi

  # ── THE ROW MOVE (design fold 1: claim and row move are ONE act, never two that can diverge) ──
  _bcck=$(bc_board_cksum "$BC_BOARD")
  _rline=$(bc_row_line "$BC_BOARD" "Ready" "$_row")
  _rowtxt=$(awk -v n="$_rline" 'NR==n' "$BC_BOARD")
  _item=$(bc_cell "$_rowtxt" 1)
  _bounds=$(bc_section_bounds "$BC_BOARD" "In Progress")
  _iphdr=${_bounds% *}; _iplast=${_bounds#* }
  if [ "$_iphdr" = 0 ]; then
    echo "claim: the claim ref is ${1:-PUSHED}, but $BC_BOARD has no In Progress table to move the row into." >&2
    echo "       Move the row by hand, or release the claim (\`board-claim.sh release $_row\`)." >&2
    return 2
  fi
  _hdrtxt=$(awk -v n="$_iphdr" 'NR==n' "$BC_BOARD")
  # ── THE LINKS CELL NAMES THE BRANCH, ALWAYS (reviewer R-5) ─────────────────────────────────────
  # As first built this wrote `N/A — claimed; design link follows` and nothing else, so the verb's own
  # output FAILED its own `--board-already-moved` precondition: re-running claim on a row this verb had
  # just moved was refused because the Links cell named no branch. The branch is now written first and
  # unconditionally, and any `--links` value is appended after it rather than replacing it.
  if [ -n "$_links" ]; then
    _links="branch \`$_branch\` · $_links"
  else
    _links="branch \`$_branch\` · N/A — claimed; design link follows"
  fi
  _new=$(bc_new_row "$_hdrtxt" "$_item" "$_name" "$(date -u +%Y-%m-%d)" "$_links")

  bc_table_swap "$BC_BOARD" "$_rline" "$_iplast" "$_new" 0 "$_rowtxt" "$_bcck" || {
    echo "claim: the claim ref is ${1:-PUSHED}, but the board could not be edited (see above). Move the row by hand, or release the claim (\`board-claim.sh release $_row\`)." >&2
    return 2
  }
  bc_swap_done

  # C3 (§6.3): sanitize what is ECHOED here, never what was WRITTEN above — `_rowtxt`/`_new` already
  # reached the board with their exact bytes; this is display only.
  echo "claim: board edited (UNCOMMITTED — the slice's first commit carries it):"
  echo "-$(printf '%s' "$_rowtxt" | tr -d '[:cntrl:]' | cut -c1-200)"
  echo "+$(printf '%s' "$_new" | tr -d '[:cntrl:]' | cut -c1-200)"
  echo "board: $BC_BOARD"
  return 0
}

# ── move — THE REST OF THE MD FLOW AFTER claim (SWAS-905) ────────────────────────────────────────
# `move <ROW> in-review|done|blocked [--cell-text <text>] [--branch <name>]` moves a row that sits In Progress, In
# Review or Blocked to the named section, uncommitted, so the slice's own commit (and its Kit-* trailers) carries it
# and the Done row rides the PR. board.sh move is the front door: it owns the file rule for the cell text (a regular
# file under the repo or $TMPDIR, valid UTF-8, the secret-shape screen) and hands the one line over as --cell-text; this
# verb re-checks the line's own shape, because it can be called directly.
#   * Ownership is claim's resume test (claimant AND branch): the claim ref must be ABSENT, or held by this claimant on
#     this branch. Another holder is refused and named; an unreachable remote refuses (the holder cannot be read, so it
#     does not guess); with no remote yet the local claim namespace is read the same way.
#   * The new row is built from the TARGET table's own header, by column name: Item is kept whole, every cell whose
#     column name exists in both tables is carried (an escaped `\|` included), the target's own columns are set (done:
#     Closed = today UTC and Retro/outcome; blocked: Since = today and Blocked on), and any other column is `—`.
#   * A refusal moves nothing and names the row and section: not found, in two places, a source or target table that
#     will not parse. A target section written as a bare `None.` is rebuilt from the template's header and the move says so.
#   * `in-progress` is refused (use `claim`), `ready` (hand-edit the row back and run `release`) and `released` (it is a
#     post-merge, on-deploy edit): they have no md move.
#   * The edit is proved by a post-read (the row sits in the target section exactly once and nowhere else) and the verb
#     prints `board: <absolute path>`.
#   * A move is never made on the default branch, and never on a detached HEAD: the edit rides the CHECKED-OUT slice branch and its PR,
#     and a `--branch` that differs from it is refused. The default branch is the one `refs/remotes/<remote>/HEAD` names; with no
#     such ref, `main` and `master` are refused by name and the sentence says to run `git remote set-head <remote> -a` or to move
#     from a slice branch. `init.defaultBranch` is not read (a preference for new repositories: it would make the verdict depend
#     on ambient git config).
#   * The board must be a file named BACKLOG.md under the repository's physical toplevel, with no path component below it starting with
#     a dot and no symlinked directory out of it (an absolute BOARD_CLAIM_BOARD elsewhere, `../x` and `.claude/BACKLOG.md` are refused);
#     the resolved physical path is the one read and written. It must not be a symlink and must have link count 1; the temp file is
#     unpredictable (mktemp, umask 077), keeps the board's own mode bits and is removed by the trap on an interrupt; the row line read is
#     re-checked at write time AND the whole board's cksum is compared with the one taken at the read, so a board edited anywhere between
#     the read and the write is refused; and a failed post-read puts the pre-image back, so a refused move leaves the board as it was.
#     The ownership test runs BEFORE the board is read, and the checkout lease gate (bc_lease_gate move) before that. `claim` refuses a
#     symlinked or hard-linked board before it pushes its claim ref.
#   * `in-review` REQUIRES `--pr <number>` ([1-9][0-9]{0,8}) and writes the PR cell as `#<number>` (host-neutral, no URL, no remote read);
#     `--pr` is refused on `done` and `blocked`. The kit's review-mode gate fails an In Review row with no real PR value, so a `—` cell would
#     fail the board once committed (erratum E1 of the 905 design).
# HONEST CEILINGS, read before relying on a move:
#   * THE WRITE IS CHECKED, NOT LOCKED. The swap copies the board once, compares that copy's cksum with the read-time one, edits the copy,
#     re-takes the board's cksum and re-checks containment (move) just before the rename. A same-user process that swaps the path, or
#     edits the board, in the gap between that last check and the `mv` itself is not stopped: a rename cannot be made conditional in POSIX sh.
#     The guarded restore (`bc_swap_restore`) has the same check-then-rename gap: it compares the board's cksum with the one the swap
#     wrote and then renames the pre-image back, and an edit between those two steps is overwritten.
#     INT and TERM run the cleanup and exit (130, 143), so an interrupted move leaves no temp file and does not carry on to its rename.
#   * THE PR NUMBER IS DECLARED, NOT PROVEN: this verb does not check that the pull request exists (that needs a forge call, which md mode avoids),
#     exactly as every other value an agent types on the board.
#   * THE HOLDER TEST IS DECLARED, NEVER AUTHENTICATED, exactly as claim's is: the claimant is the git identity this
#     process reads and the branch is a name; both are self-set. It stops a cooperating session closing another's row by
#     mistake. It is not a boundary against an actor who sets user.name, user.email and the branch to match.
#   * A DIRECT `--cell-text` CALL gets the shape checks above (one line, 1-300 bytes, no control, backslash, backtick, C1,
#     bidi or separator character, valid UTF-8) but NOT board.sh's file checks (regular, non-symlink, link count 1, under the
#     repo or $TMPDIR) and NOT its secret-shape screen: those belong to the file read, which only board.sh does. The guard
#     admits only the root's board.sh for an agent, so the direct path is the owner's own.
#   * `--lease-token` is taken here. board.sh move does NOT pass one (the guard's G4 spec admits only --retro-file,
#     --blocked-on-file and --pr for move), so in a checkout that opted in to the lease, `board.sh move` is refused by the gate
#     until that spec admits the flag. Handed back as a residual; the guard is outside this slice.
#   * Containment and the default-branch refusal are on `move` only; `claim` keeps its older, wider behaviour.

# bc_row_hits <board> <section> <ROW-ID> -> how many rows of that section carry the id (bc_row_line without the exit)
bc_row_hits() {
  bc_row_line "$1" "$2" "$3" count
}

# bc_row_homes <board> <ROW-ID> — sets _bh_total (rows carrying the id across the six sections) and _bh_where (where).
bc_row_homes() {
  _bh_total=0; _bh_where=""
  for _bh_s in "Ready" "In Progress" "In Review" "Blocked" "Released" "Done"; do
    _bh_n=$(bc_row_hits "$1" "$_bh_s" "$2")
    [ "$_bh_n" -gt 0 ] || continue
    _bh_total=$((_bh_total + _bh_n))
    if [ "$_bh_n" -gt 1 ]; then _bh_s="$_bh_s x$_bh_n"; fi
    _bh_where="${_bh_where:+$_bh_where, }$_bh_s"
  done
}

# bc_section_none <board> <section> -> the file line of a bare `None.` under that section (outside fences), or empty.
bc_section_none() {
  awk -v sec="$2" '
    /^[[:space:]]*```/ { infence = !infence; next }
    infence { next }
    $0 ~ "^## " sec "[[:space:]]*$" { inseg = 1; next }
    inseg && /^## / { inseg = 0 }
    inseg && /^[[:space:]]*None\.[[:space:]]*$/ { print NR; exit }
  ' "$1"
}

# bc_section_blank <board> <section> -> the file line of the section's heading when the section exists and its whole body
# (outside fences) is blank lines, else empty. A blank body is rebuilt like a bare `None.` (SWAS-905 review R8).
bc_section_blank() {
  awk -v sec="$2" '
    /^[[:space:]]*```/ { infence = !infence; if (inseg) bad = 1; next }
    infence { next }
    $0 ~ "^## " sec "[[:space:]]*$" && !h { inseg = 1; h = NR; next }
    inseg && /^## / { inseg = 0 }
    inseg && $0 !~ /^[[:space:]]*$/ { bad = 1 }
    END { if (h && !bad) print h }
  ' "$1"
}

# bc_sep_after <board> <header-line> -> rc 0 when the next line is a markdown separator row.
bc_sep_after() {
  awk -v n="$2" 'NR == n + 1 && /^[[:space:]]*\|[[:space:]|:]*-[[:space:]|:-]*\|[[:space:]]*$/ { f = 1 } END { exit !f }' "$1"
}

# bc_template_table <section> -> the template's header row, then its separator row (templates/BACKLOG-TEMPLATE.md).
bc_template_table() {
  case "$1" in
    "In Review") printf '%s\n%s\n' '| Item | Reviewer | PR |' '|------|----------|----|' ;;
    "Done")      printf '%s\n%s\n' '| Item | Closed | Retro/outcome |' '|------|--------|---------------|' ;;
    "Blocked")   printf '%s\n%s\n' '| Item | Blocked on | Since | Event-retro link |' '|------|-----------|-------|------------------|' ;;
  esac
}

# bc_move_newrow <target-header> <source-header> <source-row> <col1> <val1> <col2> <val2> -> the new row, by the
# TARGET's columns. A cell whose column name is in both headers is carried raw; <col1>/<col2> take their values;
# anything else is `—`. Every value rides ENVIRON, never `awk -v` (see bc_table_swap): `-v` would turn a `\|` into `|`.
bc_move_newrow() {
  env BC_MV_T="$1" BC_MV_S="$2" BC_MV_R="$3" BC_MV_C1="$4" BC_MV_V1="$5" BC_MV_C2="$6" BC_MV_V2="$7" awk '
    function gfm(line, arr,   np, parts, j, s, t, run, L, n, v) {
      np = split(line, parts, "|"); n = 0; s = ""
      for (j = 2; j <= np; j++) {
        s = (s == "") ? parts[j] : s "|" parts[j]
        t = s; run = 0
        while ((L = length(t)) > 0 && substr(t, L, 1) == "\\") { run++; t = substr(t, 1, L - 1) }
        if (run % 2 == 1) continue
        if (j == np && s ~ /^[ \t]*$/) break
        n++; v = s; gsub(/^[ \t]+|[ \t]+$/, "", v); arr[n] = v; s = ""
      }
      return n
    }
    BEGIN {
      nt = gfm(ENVIRON["BC_MV_T"], th); ns = gfm(ENVIRON["BC_MV_S"], sh); nr = gfm(ENVIRON["BC_MV_R"], sr)
      c1 = ENVIRON["BC_MV_C1"]; c2 = ENVIRON["BC_MV_C2"]
      out = "|"
      for (i = 1; i <= nt; i++) {
        h = th[i]; v = ""
        for (k = 1; k <= ns; k++) if (sh[k] == h) { v = sr[k]; break }
        if (c1 != "" && h == c1) v = ENVIRON["BC_MV_V1"]
        if (c2 != "" && h == c2) v = ENVIRON["BC_MV_V2"]
        if (v == "") v = "—"
        out = out " " v " |"
      }
      print out
    }'
}

# bc_cell_text_ok <text> -> rc 0 when it is a cell this verb will write: one line, no control byte, 1-300 bytes, no
# backslash (so the `\|` escape has one reading), no backtick (so no cell can look like a row id), not blank.
# It must also be valid UTF-8 (iconv), and hold none of: a C1 control (U+0080-U+009F), a bidirectional override or isolate
# (U+202A-U+202E, U+2066-U+2069) or a line or paragraph separator (U+2028, U+2029). Each is a way to make a cell read
# differently from what it is, and none survives the `[:cntrl:]` strips the verbs print through. A failed check (a grep
# or an iconv that cannot run) is a refusal, never a pass.
bc_cell_text_ok() {
  [ -n "$1" ] || return 1
  [ -n "$(printf '%s' "$1" | tr -d ' ')" ] || return 1
  [ "$(printf '%s' "$1" | wc -c | tr -d ' ')" -le 300 ] || return 1
  [ "$(printf '%s' "$1" | LC_ALL=C tr -d '\040-\176\200-\377' | wc -c | tr -d ' ')" = 0 ] || return 1
  case "$1" in
    *'\'*|*'`'*) return 1 ;;
  esac
  printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || return 1
  # ...and none of the direction marks U+200E, U+200F and U+061C (zero-width characters stay allowed)
  _ct_c1=$(printf '\302[\200-\237]'); _ct_ls=$(printf '\342\200[\250-\256]'); _ct_iso=$(printf '\342\201[\246-\251]')
  _ct_dm=$(printf '\342\200[\216\217]'); _ct_al=$(printf '\330\234')
  _ct_rc=0
  printf '%s' "$1" | LC_ALL=C grep -Eq -e "$_ct_c1" -e "$_ct_ls" -e "$_ct_iso" -e "$_ct_dm" -e "$_ct_al" || _ct_rc=$?
  [ "$_ct_rc" = 1 ] || return 1
  return 0
}

# bc_pr_ok <value> -> rc 0 when it is [1-9][0-9]{0,8}: 1-9 ASCII digits, no leading zero (errata E1 of the 905 design).
bc_pr_ok() {
  case "$1" in
    ''|0*|*[!0123456789]*) return 1 ;;
  esac
  [ "${#1}" -le 9 ]
}

# bc_move_owner — claim's resume test, for a move (reads _row _branch _me): the claim ref must be absent, or held by this
# claimant on this branch. rc 0 proceed · 2 refuse (unreachable, unreadable) · 3 held by someone else (named).
bc_move_owner() {
  _mo_ref="refs/claims/$_row"; _mo_txt=""
  if _mo_st=$(bc_remote_state); then :; else return 2; fi
  case "$_mo_st" in
    unreachable) bc_unreachable "$_mo_ref"; return 2 ;;
    none)
      _mo_lref="$BC_LOCAL_NS/$_row"
      bc_local_exists "$_mo_lref" || return 0
      _mo_txt=$(bc_read_local "$_mo_lref" || true) ;;
    *)
      if _mo_held=$(bc_probe "$_mo_ref"); then
        _mo_txt=$(bc_read_claim "$_mo_ref" || true)
      else
        _mo_rc=$?
        [ "$_mo_rc" != 2 ] || return 0
        bc_unreachable "$_mo_ref"; return 2
      fi ;;
  esac
  if [ -z "$_mo_txt" ]; then
    echo "move: a claim on \`$_row\` exists but its CLAIM could not be read, so it cannot be shown to be yours — nothing was moved." >&2
    return 2
  fi
  if [ "$(bc_field "$_mo_txt" claimant)" = "$_me" ] && [ "$(bc_field "$_mo_txt" branch)" = "$_branch" ]; then return 0; fi
  echo "move: $(bc_holder_line "$_mo_txt")" >&2
  echo "      Row \`$_row\` is held by another claimant or on another branch, not by '$_me' on '$_branch' — nothing was moved." >&2
  return 3
}

# bc_move_target — sets _tsec _colA _valA _colB _valB for the target state, or refuses (rc 2). Reads _target _text.
bc_move_target() {
  _colA=""; _valA=""; _colB=""; _valB=""
  case "$_target" in
    in-review)
      [ -z "$_text" ] || { echo "move: \`in-review\` takes no cell text." >&2; return 2; }
      [ -n "$_pr" ] || { echo "move: In Review needs the PR: add --pr <number> (the PR cell is written as #<number>; the kit's own gate fails an In Review row with no real PR value) — nothing was moved." >&2; return 2; }
      bc_pr_ok "$_pr" || { echo "move: --pr must be 1 to 9 digits with no leading zero ([1-9][0-9]{0,8}) — nothing was moved." >&2; return 2; }
      _tsec="In Review"; _colA="PR"; _valA="#$_pr" ;;
    done|blocked)
      [ -z "$_pr" ] || { echo "move: --pr belongs to \`in-review\`; \`$_target\` takes no PR number — nothing was moved." >&2; return 2; }
      bc_cell_text_ok "$_text" || { echo "move: \`$_target\` needs one line of 1-300 bytes with no control byte, backslash or backtick, valid UTF-8 with no C1 control, bidi or line-separator character (--cell-text; board.sh move reads it from a file) — nothing was moved." >&2; return 2; }
      _valA=$(date -u +%Y-%m-%d)
      _valB=$(printf '%s' "$_text" | sed 's/|/\\|/g') || { echo "move: the cell text could not be escaped — nothing was moved." >&2; return 2; }
      [ -n "$_valB" ] || { echo "move: the cell text could not be escaped — nothing was moved." >&2; return 2; }
      if [ "$_target" = 'done' ]; then _tsec="Done"; _colA="Closed"; _colB="Retro/outcome"
      else _tsec="Blocked"; _colA="Since"; _colB="Blocked on"; fi ;;
    in-progress) echo "move: \`in-progress\` is claim's act — use \`claim\`, so no row reaches In Progress without the claim lock." >&2; return 2 ;;
    ready)       echo "move: \`ready\` is not an md move — hand-edit the row back to Ready and run \`release\` (a rebuilt Ready row would carry no success metric, and claim has already dropped the Ready fields)." >&2; return 2 ;;
    released)    echo "move: \`released\` is not an md move — a row reaches Released after the merge, on deploy, so the edit would sit uncommitted on main; hand-edit it in the release PR." >&2; return 2 ;;
    *)           echo "move: '$(printf '%s' "$_target" | tr -d '[:cntrl:]' | cut -c1-40)' is not an md move target (in-review, done, blocked)." >&2; return 2 ;;
  esac
}

# bc_move_find — sets _src _rline _srow _shdrtxt for the row, or refuses (rc 2) naming the row and the section.
bc_move_find() {
  if [ ! -f "$BC_BOARD" ]; then
    echo "move: no board at $BC_BOARD (run from the project root, or set BOARD_CLAIM_BOARD) — nothing was moved." >&2
    return 2
  fi
  bc_row_homes "$BC_BOARD" "$_row"
  if [ "$_bh_total" -eq 0 ]; then echo "move: no row \`$_row\` on $BC_BOARD — nothing was moved." >&2; return 2; fi
  if [ "$_bh_total" -gt 1 ]; then
    echo "move: row \`$_row\` is in more than one place on $BC_BOARD ($_bh_where); it must sit in exactly one — nothing was moved." >&2
    return 2
  fi
  _src=$(bc_row_section "$BC_BOARD" "$_row")
  case "$_src" in
    "In Progress"|"In Review"|"Blocked") : ;;
    Ready) echo "move: row \`$_row\` sits in Ready, not claimed — claim it first (\`board.sh claim $_row\`); nothing was moved." >&2; return 2 ;;
    *)     echo "move: row \`$_row\` sits in $_src, past the states a move leaves; nothing was moved." >&2; return 2 ;;
  esac
  if [ "$_src" = "$_tsec" ]; then echo "move: row \`$_row\` already sits in $_tsec — nothing was moved." >&2; return 2; fi
  _rline=$(bc_row_line "$BC_BOARD" "$_src" "$_row")
  _srow=$(awk -v n="$_rline" 'NR==n' "$BC_BOARD")
  _sb=$(bc_section_bounds "$BC_BOARD" "$_src")
  _shdrtxt=$(awk -v n="${_sb% *}" 'NR==n' "$BC_BOARD")
  if [ -z "$(bc_col_index "$_shdrtxt" Item)" ] || ! bc_sep_after "$BC_BOARD" "${_sb% *}"; then
    echo "move: the $_src table on $BC_BOARD will not parse (no Item column, or no separator row under its header) — nothing was moved." >&2
    return 2
  fi
  return 0
}

# bc_move_table — sets _thdrtxt _tsep _tlast _none (the `None.` line to replace, else empty) for the target section's
# table, or refuses (rc 2). Reads _tsec _colA _colB.
bc_move_table() {
  _tb=$(bc_section_bounds "$BC_BOARD" "$_tsec"); _thdr=${_tb% *}; _tlast=${_tb#* }; _none=""; _blank=""; _rebuilt=""
  if [ "$_thdr" = 0 ]; then
    _none=$(bc_section_none "$BC_BOARD" "$_tsec")
    if [ -n "$_none" ]; then _rebuilt="a bare \`None.\`"
    else
      _blank=$(bc_section_blank "$BC_BOARD" "$_tsec")
      if [ -n "$_blank" ]; then _rebuilt="blank"; fi
    fi
    if [ -z "$_rebuilt" ]; then
      echo "move: the $_tsec section on $BC_BOARD will not parse (no table under it, and no bare \`None.\` or blank body) — nothing was moved." >&2
      return 2
    fi
    _thdrtxt=$(bc_template_table "$_tsec" | sed -n 1p); _tsep=$(bc_template_table "$_tsec" | sed -n 2p)
  else
    _thdrtxt=$(awk -v n="$_thdr" 'NR==n' "$BC_BOARD")
    if ! bc_sep_after "$BC_BOARD" "$_thdr"; then
      echo "move: the $_tsec table on $BC_BOARD will not parse (no separator row under its header) — nothing was moved." >&2
      return 2
    fi
  fi
  _bad=""
  [ -n "$(bc_col_index "$_thdrtxt" Item)" ] || _bad="Item"
  if [ -z "$_bad" ] && [ -n "$_colA" ] && [ -z "$(bc_col_index "$_thdrtxt" "$_colA")" ]; then _bad="$_colA"; fi
  if [ -z "$_bad" ] && [ -n "$_colB" ] && [ -z "$(bc_col_index "$_thdrtxt" "$_colB")" ]; then _bad="$_colB"; fi
  if [ -n "$_bad" ]; then
    echo "move: the $_tsec table on $BC_BOARD will not parse (it has no \`$_bad\` column) — nothing was moved." >&2
    return 2
  fi
  return 0
}

# bc_board_contained -> rc 0 when the board's PHYSICAL path (its directory resolved, symlinks followed) is under the
# repository's physical toplevel. `../x` and an absolute path elsewhere are refused: a move writes only the repository's own board.
# It must also be a file NAMED `BACKLOG.md`, and no path component below the toplevel may start with a dot (`.claude`, `.git`, ...).
# On success BC_BOARD is replaced by that resolved physical path, so every later read and write uses it, not the spelling that was given.
bc_board_contained() {
  case "$(basename -- "$BC_BOARD")" in
    BACKLOG.md) : ;;
    *) return 1 ;;
  esac
  _bt_top=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  _bt_top=$(CDPATH='' cd -- "$_bt_top" 2>/dev/null && pwd -P) || return 1
  _bt_dir=$(CDPATH='' cd -- "$(dirname -- "$BC_BOARD")" 2>/dev/null && pwd -P) || return 1
  _bt_full="$_bt_dir/BACKLOG.md"
  case "$_bt_full" in
    "$_bt_top"/*) : ;;
    *) return 1 ;;
  esac
  case "/${_bt_full#"$_bt_top"/}" in
    */.*) return 1 ;;
  esac
  BC_BOARD=$_bt_full
  return 0
}

# bc_move_branch — sets _head (the checked-out branch) and _branch (the branch the claim is read for), or refuses (rc 2). A detached HEAD
# is refused; a `--branch` that differs from the checked-out branch is refused (the edit rides the checked-out branch); and that branch
# must not be the default branch. The default is `<remote>/HEAD`; with none, main and master are refused by name; init.defaultBranch is not read.
bc_move_branch() {
  _head=$(git symbolic-ref -q --short HEAD 2>/dev/null || true)
  if [ -z "$_head" ]; then
    echo "move: HEAD is detached (or this is not a repository) — a board move rides a slice branch, so check the slice branch out first — nothing was moved." >&2
    return 2
  fi
  [ -n "$_branch" ] || _branch=$_head
  if [ "$_branch" != "$_head" ]; then
    echo "move: --branch '$(printf '%s' "$_branch" | tr -d '[:cntrl:]' | cut -c1-80)' is not the checked-out branch '$_head' — the edit rides the checked-out branch, so the claim is read for that one — nothing was moved." >&2
    return 2
  fi
  bc_require_branch "$_branch" "move --branch" || return 2
  # the default branch is the one <remote>/HEAD names; with no <remote>/HEAD, `main` and `master` are refused by name. init.defaultBranch is NOT
  # read: it is the user's preference for NEW repositories and would make the verdict depend on ambient git config.
  _bd_def=$(git symbolic-ref -q --short "refs/remotes/$BC_REMOTE/HEAD" 2>/dev/null || true)
  _bd_def=${_bd_def#"$BC_REMOTE"/}
  if [ -n "$_bd_def" ]; then
    if [ "$_head" = "$_bd_def" ]; then
      echo "move: '$_head' is the default branch ($BC_REMOTE/HEAD) — a board move rides a slice branch and its PR, so it is never made on the default branch. Switch to the slice branch (the one that holds the claim) and run it there — nothing was moved." >&2
      return 2
    fi
    return 0
  fi
  case "$_head" in
    main|master)
      echo "move: '$_head' looks like the default branch and there is no $BC_REMOTE/HEAD to say otherwise: run \`git remote set-head $BC_REMOTE -a\`, or move from a slice branch (the slice branch is the one that holds the claim) — nothing was moved." >&2
      return 2 ;;
  esac
  return 0
}

do_move() {
  _row=""; _target=""; _text=""; _branch=""; _ltok=""; _pr=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --pr)        [ $# -ge 2 ] || { echo "move: --pr needs a value" >&2; return 2; }; [ -z "$_pr" ] || { echo "move: --pr is given twice" >&2; return 2; }; _pr=$2; shift 2 ;;
      --lease-token) [ $# -ge 2 ] || { echo "move: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      --cell-text) [ $# -ge 2 ] || { echo "move: --cell-text needs a value" >&2; return 2; }; _text=$2; shift 2 ;;
      --branch)    [ $# -ge 2 ] || { echo "move: --branch needs a value" >&2; return 2; }; _branch=$2; shift 2 ;;
      -*)          echo "move: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]' | cut -c1-40)'" >&2; bc_usage; return 2 ;;
      *)           if [ -z "$_row" ]; then _row=$1
                   elif [ -z "$_target" ]; then _target=$1
                   else echo "move: one row id and one state, nothing more" >&2; return 2; fi
                   shift ;;
    esac
  done
  [ -n "$_row" ] && [ -n "$_target" ] || { echo "move: a row id and a state are required" >&2; bc_usage; return 2; }
  bc_require_row "$_row" || return 2
  bc_move_target || return 2
  bc_move_branch || return 2
  # SWAS-1291: step 0 and the contributor judgement (the claim and claims-log refs, and the BACKLOG.md rewrite), before the lease.
  bc_km_enter move "it reads the claim refs and rewrites BACKLOG.md" "move the card on the team's tracker" 2 || return $?
  bc_km_board move "it rewrites the board file" "move the card on the team's tracker" || return $?
  _name=$(git config user.name  2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  if [ -z "$_name" ] || [ -z "$_email" ]; then
    echo "move: no git identity (user.name / user.email) — the claim's holder is read as that identity." >&2
    return 2
  fi
  _me="$_name <$_email>"
  # THE LEASE AND THE OWNER TEST COME BEFORE THE FIRST READ OF THE BOARD: what is read after the holder is known to be
  # this claimant is what gets written, so a board read before the test could be stale by the time it passes.
  bc_lease_gate move "$_ltok" || return $?
  if bc_move_owner; then :; else return $?; fi
  if ! bc_board_contained; then
    echo "move: the board $BC_BOARD is not a board this move writes: it must be a file named BACKLOG.md under this repository's toplevel, with no path component starting with a dot, and no symlinked directory out of it — nothing was moved." >&2
    return 2
  fi
  bc_board_safe "$BC_BOARD" move || return 2
  _mvck=$(bc_board_cksum "$BC_BOARD")
  [ -n "$_mvck" ] || { echo "move: no checksum of $BC_BOARD could be taken (cksum gave nothing) — refusing to read it blind; nothing was moved." >&2; return 2; }
  BC_SWAP_RECHECK=1   # the swap re-checks containment just before its rename (move only)
  bc_move_find || return 2
  bc_move_table || return 2
  _new=$(bc_move_newrow "$_thdrtxt" "$_shdrtxt" "$_srow" "$_colA" "$_valA" "$_colB" "$_valB")
  if [ -n "$_none" ]; then
    _blk=$(printf '%s\n%s\n%s' "$_thdrtxt" "$_tsep" "$_new")
    bc_table_swap "$BC_BOARD" "$_rline" 0 "$_blk" "$_none" "$_srow" "$_mvck" || { echo "move: the board could not be written; nothing was moved." >&2; return 1; }
  elif [ -n "$_blank" ]; then
    _blk=$(printf '\n%s\n%s\n%s' "$_thdrtxt" "$_tsep" "$_new")
    bc_table_swap "$BC_BOARD" "$_rline" "$_blank" "$_blk" 0 "$_srow" "$_mvck" || { echo "move: the board could not be written; nothing was moved." >&2; return 1; }
  else
    bc_table_swap "$BC_BOARD" "$_rline" "$_tlast" "$_new" 0 "$_srow" "$_mvck" || { echo "move: the board could not be written; nothing was moved." >&2; return 1; }
  fi
  bc_row_homes "$BC_BOARD" "$_row"
  if [ "$_bh_total" -ne 1 ] || [ "$(bc_row_hits "$BC_BOARD" "$_tsec" "$_row")" != 1 ]; then
    # the post-read failed: the pre-image the swap kept is put back, so a refused move leaves the board as it was
    if bc_swap_restore "$BC_BOARD"; then _mvrest="the board was restored to what it was"; else _mvrest="the board was NOT restored ($BC_RESTORE_WHY) — check $BC_BOARD before committing"; fi
    echo "move: the edit ran but the post-read did NOT show \`$_row\` once in $_tsec (it reads: ${_bh_where:-nowhere}) — $_mvrest." >&2
    return 1
  fi
  bc_swap_done
  echo "move: OK — \`$_row\` $_src -> $_tsec (UNCOMMITTED — the slice's own commit carries it):"
  echo "-$(printf '%s' "$_srow" | tr -d '[:cntrl:]' | cut -c1-200)"
  echo "+$(printf '%s' "$_new" | tr -d '[:cntrl:]' | cut -c1-200)"
  if [ -n "$_rebuilt" ]; then echo "move: the $_tsec section was $_rebuilt; its table was rebuilt from the template's header."; fi
  echo "board: $BC_BOARD"
  return 0
}

# ── STALENESS IS PROVEN, OR IT IS NOT CLAIMED (B2 decision 4) ───────────────────────────────────
# TWO forge-visible proofs, plus one line of EVIDENCE that used to be a third and is not:
#   P1  ⚠️ WITHDRAWN AT FIX ROUND 1 (2026-09-16), BY MEASUREMENT. "The claim's branch is ABSENT on
#       origin" was a proof in the first build. Live acceptance falsified it: under `ONE-PUSH-PER-PR`
#       a slice pushes ONCE, at the end, so from `claim` until that push the branch is absent for
#       EVERY HEALTHY IN-BUILD SLICE — `status` rated this kit's own live claim STALE-PROVABLE (P1)
#       and `resume` printed the `--stale` remedy for a slice that was being built at that moment.
#       A test that is true of the healthy case proves nothing. (It was ALSO manufacturable: pushing
#       a branch deletion is an allowed agent call, `D-240819-4` makes deletion a human act by
#       RULING, and the guard face is boarded as `GUARD-PUSH-DELETE-BRANCH-UNCOVERED`.) It is now an
#       EVIDENCE LINE, printed with the sentence that says it is not a verdict. A dead session whose
#       work never reached origin is the human dial's case — by design, not by accident.
#   P2  a PR from that head is MERGED, is NOT cross-repository, and NO PR from that head is OPEN
#       [sec-3]. CLOSED-unmerged is NOT a proof: the branch still exists and one allowed
#       `gh pr close` mints it.
#   P3  the row sits in `## Done` on the DEFAULT BRANCH's board. An agent can push to neither, so a
#       Done row gets there only through a merged, approved PR.
# "No commits since" is NOT a proof — a parked slice is silent and alive — and is never printed as one.
BC_LOG_NS="refs/claims-log"

# The DEFAULT BRANCH is learned from the remote's own HEAD symref, never from `origin/HEAD` — a
# dev-clone's local `origin/HEAD` can mis-point (measured), and every proof below would then be read
# off the wrong branch.
bc_default_branch() {
  _dbo=$(bc_ls --symref HEAD 2>/dev/null) || return 1
  printf '%s\n' "$_dbo" \
    | awk '$1 == "ref:" && $3 == "HEAD" { sub(/^refs\/heads\//, "", $2); print $2; exit }'
}

# EVIDENCE 1 — is the claim's branch on origin? yes | no | unknown (unreachable).
# ⚠️ EVIDENCE ONLY, AND IT DECIDES NOTHING (fix round 1, H2). It was P1 until live acceptance showed
# that `no` is the NORMAL state of a healthy in-build slice under one-push-per-PR. Printed, never
# proved on.
# The branch reaches git as a FULL REF, never as a bare argument: `refs/heads/` cannot be an option.
bc_ev_branch() {
  bc_branch_ok "$1" || { printf 'unknown\n'; return 0; }
  # ⚠️ THE rc IS CAPTURED IN THE `else` BRANCH, NEVER AFTER `fi` — the R-1 class this file already
  # carries a warning about at bc_probe, and it bit again here while this leg was RED: POSIX gives an
  # `if` with no else-clause status 0 when its condition FAILS, so `_evrc=$?` after `fi` read 0 and
  # every ABSENT branch was reported `unknown` — which silently disabled what was then the P1 proof
  # and is now this evidence line.
  if git ls-remote --exit-code "$BC_REMOTE" "refs/heads/$1" >/dev/null 2>&1; then
    printf 'yes\n'; return 0
  else
    _evrc=$?
  fi
  [ "$_evrc" = 2 ] && { printf 'no\n'; return 0; }
  printf 'unknown\n'
}

# EVIDENCE 2 — the PR state for that head. `gh` absent or failing reads `unknown`, NEVER `none`:
# "there is no PR" and "I could not ask" are different facts and only one of them is evidence.
# `--head=<b>` is one token, so the branch can never be read as an option. No `--limit`: a capped
# list could hide the OPEN PR that must refuse.
# bc_gh_repo -> OWNER/REPO for $BC_REMOTE, or empty when it cannot be derived. [fix round 1, L7]
# WITHOUT THIS, `gh pr list` RESOLVES THE REPOSITORY FROM THE CWD's OWN REMOTES — which is not
# necessarily the remote these verbs are reading. A claim read from `$BOARD_CLAIM_REMOTE` could then
# be "proved" stale by a MERGED PR in a DIFFERENT repository (a fork, or whatever `origin` happens
# to be in the directory the verb was run from). Unparseable or non-GitHub reads EMPTY and the
# caller degrades to `unknown` — never a guess, because a guessed repository is how P2 becomes a
# proof about somebody else's work.
bc_gh_repo() {
  _ghu=$(git remote get-url "$BC_REMOTE" 2>/dev/null || printf '%s' "$BC_REMOTE")
  [ -n "$_ghu" ] || return 0
  printf '%s' "$_ghu" \
    | sed -n 's|^.*github\.com[:/]\([A-Za-z0-9._-][A-Za-z0-9._-]*\)/\([A-Za-z0-9._-][A-Za-z0-9._-]*\)$|\1/\2|p' \
    | sed 's/\.git$//' | head -1
}

bc_ev_pr() { # <branch> -> "<display> <p2:yes|no>"
  bc_branch_ok "$1" || { printf 'unknown no\n'; return 0; }
  command -v gh >/dev/null 2>&1 || { printf 'unknown no\n'; return 0; }
  _ghrepo=$(bc_gh_repo)
  [ -n "$_ghrepo" ] || { printf 'unknown no\n'; return 0; }
  if _prf=$(gh pr list --repo "$_ghrepo" --head="$1" --state all --json state,isCrossRepository \
              --jq '.[] | "\(.state) \(.isCrossRepository)"' 2>/dev/null); then :; else
    printf 'unknown no\n'; return 0
  fi
  _prf=$(printf '%s\n' "$_prf" | grep -E '^(OPEN|CLOSED|MERGED) (true|false)$' || true)
  [ -n "$_prf" ] || { printf 'none no\n'; return 0; }
  if printf '%s\n' "$_prf" | grep -q '^OPEN '; then printf 'OPEN no\n'; return 0; fi
  if printf '%s\n' "$_prf" | grep -q '^MERGED false$'; then printf 'MERGED yes\n'; return 0; fi
  if printf '%s\n' "$_prf" | grep -q '^MERGED '; then printf 'MERGED-CROSSREPO no\n'; return 0; fi
  printf 'CLOSED no\n'
}

# EVIDENCE 3 — the row's section on the DEFAULT BRANCH's board. RETIRED the `bc_backend` early-out
# (T3, F5): a project with no real board blob on the default branch already reads `unknown` via the
# `cat-file -s` miss below (the fetch/read degrades naturally), so the backend parse was an
# optimization, never a behavioural requirement — removing it costs one extra fetch on a genuinely
# board-less tree and nothing else. The board blob is fetched into a PID-scoped scratch ref,
# `--depth=1 --no-tags`, and read through a byte bound like every other untrusted blob.
bc_ev_row() { # <row> -> Ready|In Progress|In Review|Blocked|Released|Done|absent|unknown
  _evdb=$(bc_default_branch) || { printf 'unknown\n'; return 0; }
  [ -n "$_evdb" ] || { printf 'unknown\n'; return 0; }
  bc_branch_ok "$_evdb" || { printf 'unknown\n'; return 0; }
  # ISOLATED (fix round 2): the default-branch board is fetched `--depth=1` into a throwaway dir, not
  # the caller's clone, so this read never leaves the operator shallow.
  _ev_gd=$(bc_iso_dir) || { printf 'unknown\n'; return 0; }
  if ! bc_fetch_in "$_ev_gd" "refs/heads/$_evdb" refs/scratch >/dev/null 2>&1; then
    { rm -rf "$_ev_gd" >/dev/null 2>&1; } || :; printf 'unknown\n'; return 0
  fi
  _evbn=$(basename -- "$BC_BOARD")
  if _evsz=$(git -C "$_ev_gd" cat-file -s refs/scratch:"$_evbn" 2>/dev/null); then :; else
    { rm -rf "$_ev_gd" >/dev/null 2>&1; } || :; printf 'unknown\n'; return 0
  fi
  case "$_evsz" in ''|*[!0-9]*) { rm -rf "$_ev_gd" >/dev/null 2>&1; } || :; printf 'unknown\n'; return 0 ;; esac
  if [ "$_evsz" -gt 1048576 ]; then
    { rm -rf "$_ev_gd" >/dev/null 2>&1; } || :; printf 'unknown\n'; return 0
  fi
  _evtmp=$(mktemp)
  git -C "$_ev_gd" show refs/scratch:"$_evbn" > "$_evtmp" 2>/dev/null || true
  { rm -rf "$_ev_gd" >/dev/null 2>&1; } || :
  _evsec=$(bc_row_section "$_evtmp" "$1")
  rm -f "$_evtmp"
  printf '%s\n' "${_evsec:-absent}"
}

# THE DURABLE TRACE. Every NON-HOLDER release — proof-backed or forced — pushes an entry to
# `refs/claims-log/<ROW>` BEFORE the delete, as a child of the previous entry when one exists, so
# the namespace reads as a chain per row. It exists because the terminal banner is NOT the control:
# the in-line `KIT_CLAIM_FORCE_RELEASE=` prefix is denied to an agent, but `export` as its own call,
# a copied script and a `make` wrapper are MEASURED-UNCOVERED (pinned as such in
# conformance/agent-autonomy.sh), so a forced release must leave something behind that a human reads
# later. ⚠️ STATED CEILING: `refs/claims-log/*` is one more UNPROTECTED ref. It is a TRACE, NOT
# TAMPER-EVIDENCE — anyone with push rights can delete it, exactly as they can the claim itself.
# The glob B4's WIP count reads (`refs/claims/*`) does not match this namespace (legged).
bc_log_release() { # <row> <proof> <reason> <released-sha> -> rc 0 logged · 1 could not log
  _lgref="$BC_LOG_NS/$1"
  _lgwho="$(git config user.name 2>/dev/null || true) <$(git config user.email 2>/dev/null || true)>"
  _lgreason=$(printf '%s' "$3" | tr -d '[:cntrl:]' | cut -c1-200)
  # ISOLATED (fix round 2): built and pushed from a throwaway dir. When a previous entry exists it is
  # fetched `--depth=1` (the parent, so the log stays a chain) — which leaves THAT dir shallow, but
  # the child's parent is already on the remote, so the push is accepted (MEASURED on ubuntu). The
  # first entry does no fetch, so its dir is not shallow and the orphan push is accepted. Either way
  # the caller's clone is never touched.
  _lg_gd=$(bc_iso_dir) || {
    _lgr=$?
    if [ "$_lgr" = 12 ]; then bc_km_refuse config; return 12; fi
    return 1; }
  _lgblob=$(printf 'row: %s\nreleased-by: %s\nat: %s\nproof: %s\nreason: %s\nreleased-sha: %s\n' \
              "$1" "$_lgwho" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$_lgreason" "$4" \
            | git -C "$_lg_gd" hash-object -w --stdin) || { { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :; return 1; }
  _lgtree=$(printf '100644 blob %s\tLOG\n' "$_lgblob" | git -C "$_lg_gd" mktree) || { { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :; return 1; }
  if bc_fetch_in "$_lg_gd" "$_lgref" refs/scratch >/dev/null 2>&1; then
    _lgparent=$(git -C "$_lg_gd" rev-parse refs/scratch 2>/dev/null || true)
  else
    _lgparent=""
  fi
  if [ -n "$_lgparent" ]; then
    _lgcommit=$(printf 'release %s (%s)\n' "$1" "$2" | git -C "$_lg_gd" commit-tree "$_lgtree" -p "$_lgparent") || { { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :; return 1; }
  else
    _lgcommit=$(printf 'release %s (%s)\n' "$1" "$2" | git -C "$_lg_gd" commit-tree "$_lgtree") || { { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :; return 1; }
  fi
  if ! bc_f2_gate "$_lg_gd"; then return 12; fi   # SWAS-1291 (S6b): no rewrite of the tested URL, then the re-check
  if bc_f2_push "$_lg_gd" "$_lgcommit:$_lgref" >/dev/null 2>&1; then
    { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :   # quiet: under install-shims a blocked rm must neither print nor change the status
    return 0
  fi
  { rm -rf "$_lg_gd" >/dev/null 2>&1; } || :
  return 1
}

# ── release ─────────────────────────────────────────────────────────────────────────────────────
do_release() {
  _row=""; _stale=0; _ltok=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --stale) _stale=1; shift ;;
      --lease-token) [ $# -ge 2 ] || { echo "release: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      -*)      echo "release: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)       [ -z "$_row" ] || { echo "release: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  bc_require_row "$_row" || return 2
  _ref="refs/claims/$_row"

  # SWAS-1291: step 0 and the contributor judgement (release and release --stale), before the lease and any write.
  if [ "$_stale" = 1 ]; then _kv="release --stale"; else _kv=release; fi
  bc_km_enter "$_kv" "it deletes the claim and writes the claims-log refs, and on a markdown board rewrites BACKLOG.md" "move the card on the team's tracker" 1 || return $?

  bc_lease_gate release "$_ltok" || return $?

  # THE REMOTE'S STATE (SWAS-783). With origin reachable, local claims are handed over first (over the ceiling
  # that is a warning here, never a refusal: a release only lowers WIP). A claim held in the local namespace is
  # released there — which also clears a colliding one. With no remote and no local claim there is nothing to release.
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = reachable ]; then bc_publish_local release "$_row" || return $?; fi
  if bc_local_exists "$BC_LOCAL_NS/$_row"; then bc_release_local; return $?; fi
  if [ "$_bcst" = none ]; then
    echo "release: no claim on \`$_row\` (this repository has no git remote yet; local claims only) — nothing to release." >&2
    return 1
  fi

  if _sha=$(bc_probe "$_ref"); then
    :
  else
    _prc=$?
    if [ "$_prc" = 2 ]; then
      echo "release: no claim on \`$_row\` at $BC_REMOTE ($_ref does not exist) — nothing to release." >&2
      return 1
    fi
    bc_unreachable "$_ref"; return 2
  fi

  _txt=$(bc_read_claim "$_ref" || true)
  _holder=$(bc_field "$_txt" claimant)
  _name=$(git config user.name 2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  _me="$_name <$_email>"
  # THE SAME SPLIT do_claim MAKES (reviewer R-12). An unreadable or malformed CLAIM yields an EMPTY
  # `_holder`, and an empty holder must never be dressed up as one: "is held by ''" is a pair of
  # quotes standing in for a fact nobody has. Unreadable is its own refusal, named as such — and it
  # is still a refusal, because a claim that cannot be proven to be yours is not yours.
  if [ -n "$_txt" ]; then
    echo "release: $(bc_holder_line "$_txt")"
    if [ "$_holder" != "$_me" ] && [ "$_stale" != 1 ]; then
      echo "release: REFUSED — \`$_row\` is held by '$_holder', not by you ('$_me')." >&2
      echo "         Releasing another session's live claim is a deliberate act: pass --stale, and say why." >&2
      return 1
    fi
  else
    echo "release: $_ref exists on $BC_REMOTE at $_sha but its CLAIM is unreadable or malformed."
    if [ "$_stale" != 1 ]; then
      echo "release: REFUSED — \`$_row\` carries a claim whose holder cannot be read, so it cannot be" >&2
      echo "         shown to be yours ('$_me'). Deleting it is a deliberate act: pass --stale, and say why." >&2
      return 1
    fi
  fi

  # ── --stale IS A PROOF OBLIGATION, NOT A WORD (B2 decision 4) ─────────────────────────────────
  # A `--stale` release is the one route that removes SOMEONE ELSE's claim, so it must show its work.
  # The proofs are gathered and PRINTED whether they hold or not: a refusal that does not say what it
  # looked at cannot be argued with, and the human dial below has to be an informed act.
  _proof=""
  if [ "$_stale" = 1 ]; then
    _sbranch=$(bc_field "$_txt" branch)
    _evb=$(bc_ev_branch "$_sbranch")
    _evp=$(bc_ev_pr "$_sbranch"); _evpdisp=${_evp% *}; _evp2=${_evp##* }
    _evr=$(bc_ev_row "$_row")
    echo "release: evidence for \`$_row\` (branch '$_sbranch'):"
    echo "         branch on origin: $_evb"
    echo "         pr: $_evpdisp"
    echo "         board: $_evr"
    # `if`, not `[ … ] && …`: under `set -e` a false test is a failing simple command and the verb
    # would exit mid-decision (measured in `status`, fixed in both places).
    # ⚠️ "BRANCH ABSENT" IS EVIDENCE, NOT A PROOF (fix round 1, H2 — falsified by live acceptance).
    # Under `ONE-PUSH-PER-PR` a slice pushes ONCE, at the end, so from `claim` until that push the
    # branch is absent from origin for EVERY HEALTHY IN-BUILD SLICE — and this verb duly rated this
    # kit's own live claim releasable while the builder was mid-build. A test that is true of the
    # healthy case cannot be a proof of death. It stays printed, because it is the fact a human
    # needs; it no longer decides anything. The proofs are exactly P2 and P3.
    if [ "$_evp2" = yes ];                       then _proof=P2; fi
    if [ -z "$_proof" ] && [ "$_evr" = Done ];   then _proof=P3; fi
    if [ "$_evb" = no ]; then
      echo "         (an absent branch is NOT a proof: under one-push-per-PR every in-build slice's"
      echo "          branch is absent from origin until its final push. Evidence, not a verdict.)"
    fi
    _force="${KIT_CLAIM_FORCE_RELEASE:-}"
    if [ -z "$_proof" ] && [ -n "$_force" ]; then
      if [ "${#_force}" -lt 10 ]; then
        echo "release: REFUSED — KIT_CLAIM_FORCE_RELEASE must carry a reason of at least 10 characters." >&2
        echo "         The reason is written to $BC_LOG_NS/$_row and read by a human later; 'x' is not one." >&2
        return 2
      fi
      _proof=FORCED
    fi
    if [ -z "$_proof" ]; then
      echo "release: REFUSED — nothing here PROVES \`$_row\` is stale, and a claim that cannot be" >&2
      echo "         shown to be dead is treated as alive. ('No commits since' is not a proof: a" >&2
      echo "         parked slice is silent and alive.)" >&2
      echo "         If you know the holder is gone, say so and it is recorded:" >&2
      echo "           KIT_CLAIM_FORCE_RELEASE=\"<reason, 10+ chars>\" sh scripts/board-claim.sh release $_row --stale" >&2
      return 1
    fi
    if [ "$_proof" = FORCED ]; then
      echo "release: ⚠️  FORCED — released with NO proof of staleness, on the stated reason:"
      echo "         \"$(printf '%s' "$_force" | tr -d '[:cntrl:]' | cut -c1-200)\""
      echo "         This is recorded in $BC_LOG_NS/$_row, because a terminal banner is not a control."
    else
      echo "release: proof $_proof — proceeding."
    fi
    # THE LOG IS WRITTEN BEFORE THE DELETE, and a log that cannot be written REFUSES the release: an
    # untraceable removal of someone else's claim is exactly the act this entry exists to make loud.
    if bc_log_release "$_row" "$_proof" "${_force:-stale claim released on proof $_proof}" "$_sha"; then
      echo "release: logged to $BC_LOG_NS/$_row (proof $_proof)."
    else
      _lgrc=$?
      if [ "$_lgrc" = 12 ]; then echo "release: nothing was pushed; $_ref is UNCHANGED." >&2; return 12; fi   # SWAS-1291 (S6b)
      echo "release: REFUSED — could not write the release record to $BC_LOG_NS/$_row, so the claim is" >&2
      echo "         left alone. A non-holder release that leaves no trace is the thing this record exists" >&2
      echo "         to prevent; fix the push (or release by hand and say so on the board)." >&2
      return 2
    fi
  fi

  # COMPARE-AND-SWAP ON THE DELETE. The lease's old-value is the sha this process OBSERVED, so a
  # claim that moved between the read and the delete is left ALONE — the delete can only ever remove
  # the exact claim that was inspected, never a newer one someone else has since taken.
  if ! bc_km_recheck; then   # SWAS-1291 (S6b): steps 0-2 again, and the tested URL, right before the delete
    if [ "$_stale" = 1 ] && [ -n "${_proof:-}" ]; then echo "release: the release record on $BC_LOG_NS/$_row was already written; $_ref is UNCHANGED." >&2; fi
    return 12
  fi
  if KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" --force-with-lease="$_ref:$_sha" ":$_ref" >/dev/null 2>&1; then
    echo "release: OK — $_ref deleted on $BC_REMOTE (was $_sha)"
    return 0
  fi
  # ⚠️ THE RECORD WAS ALREADY PUSHED, SO A FAILED DELETE MUST BE COMPENSATED (fix round 1, M3).
  # The log is written BEFORE the delete on purpose — a release that leaves no trace is what the
  # record exists to prevent — but that ordering means a delete which then FAILS leaves
  # `refs/claims-log/<ROW>` asserting a release that never happened. MEASURED REAL, not theoretical:
  # the delete was refused under `install-shims` by the force-push rule, so the first build produced
  # exactly that false record on a real run. SWAS-842 cured that refusal (`shim-coverage.sh` case 5
  # now asserts the release succeeds); a delete refused for any other reason still lands here. The log is
  # append-only by design, so the cure is a COMPENSATING ENTRY rather than an edit: `<proof>-FAILED`
  # with `released-sha: (not deleted)`. A reader who sees only the first entry is wrong; a reader
  # who reads the last one is right, which is the property `status` and `resume` rely on.
  if [ "$_stale" = 1 ] && [ -n "${_proof:-}" ]; then
    if bc_log_release "$_row" "$_proof-FAILED" "delete refused after the record was written: $_ref left in place" "(not deleted)"; then
      echo "release: a compensating $_proof-FAILED entry was appended to $BC_LOG_NS/$_row." >&2
    else
      echo "release: ⚠️  AND the compensating record could not be written either — $BC_LOG_NS/$_row" >&2
      echo "         still claims a release that did NOT happen. Correct it by hand." >&2
    fi
  fi
  echo "release: FAILED — could not delete $_ref at $BC_REMOTE (the lease on $_sha did not hold, or the push was refused)." >&2
  echo "         ⚠️  A release record was already written to $BC_LOG_NS/$_row BEFORE this delete was" >&2
  echo "         attempted (that ordering is deliberate); the claim ref is UNCHANGED." >&2
  return 1
}

# ── check ───────────────────────────────────────────────────────────────────────────────────────
do_check() {
  _all=0; _row=""; _def=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --all) _all=1; shift ;;
      --default) _def=1; shift ;;
      -*)    echo "check: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)     [ -z "$_row" ] || { echo "check: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  if [ "$_all" = 1 ] && [ "$_def" = 1 ]; then
    echo "check: --default is for one row id, not --all" >&2; bc_usage; return 2
  fi
  # SWAS-1291: a read-only verb. Step 0 runs (it also makes the scratch root); it judges nothing and refuses nothing else.
  bc_km_step0 check || return $?
  if [ "$_all" = 1 ]; then
    if _bcst=$(bc_remote_state); then :; else return 2; fi
    if [ "$_bcst" = none ]; then bc_check_local_all; return $?; fi
    if _out=$(git ls-remote "$BC_REMOTE" 'refs/claims/*' 2>/dev/null); then :; else
      bc_unreachable 'refs/claims/*'; return 2
    fi
    if [ -z "$_out" ]; then echo "check: no claims on $BC_REMOTE"; return 1; fi
    _n=0
    # A TEMP FILE, NOT A PIPE: POSIX runs a pipeline's `while` body in a SUBSHELL, so the counter
    # would come back zero. mktemp, NOT a predictable /tmp/<name>.$$ — a guessable path in a
    # world-writable directory is a symlink-swap surface, and this tool is control-plane.
    # `IFS= read` is command-scoped — never a global IFS assignment (semgrep: ifs-tampering).
    _reflist=$(mktemp)
    printf '%s\n' "$_out" | awk '{print $2}' > "$_reflist"
    while IFS= read -r _r; do
      [ -n "$_r" ] || continue
      _n=$((_n + 1))
      _t=$(bc_read_claim "$_r" || true)
      if [ -n "$_t" ]; then
        printf 'check: %s — %s\n' "$_r" "$(bc_holder_line "$_t")"
      else
        printf 'check: %s — (claim present; CLAIM unreadable)\n' "$_r"
      fi
    done < "$_reflist"
    rm -f "$_reflist"
    echo "check: $_n claim(s) on $BC_REMOTE"
    return 0
  fi
  [ -n "$_row" ] || { echo "check: a row id or --all is required" >&2; bc_usage; return 2; }
  bc_require_row "$_row" || return 2
  _ref="refs/claims/$_row"
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = none ]; then bc_check_local_one "$_row"; return $?; fi
  # Same `else`-branch rc capture as bc_probe — see the R-1 note there.
  if _sha=$(bc_probe "$_ref"); then
    _txt=$(bc_read_claim "$_ref" || true)
    if [ -n "$_txt" ]; then
      echo "check: $(bc_holder_line "$_txt") ($_sha)"
      # ── THE MACHINE-READABLE FACE, and it exists for exactly one consumer.
      # conformance/backlog-presence.sh's `--claims` arm has to compare the claim's BRANCH with the
      # PR's head branch. Parsing the human sentence for it would make a prose line a contract; these
      # three fixed-name lines are the contract instead. Values are already control-byte-stripped by
      # bc_field. ⚠️ CROSS-CITE: backlog-presence.sh greps `^claim-branch: ` — change one, read the other.
      printf 'claim-holder: %s\n' "$(bc_field "$_txt" claimant)"
      printf 'claim-branch: %s\n' "$(bc_field "$_txt" branch)"
      printf 'claim-at: %s\n'     "$(bc_field "$_txt" claimed-at)"
      # B2: the DECLARED session that holds the row. Additive — a claim written before this field
      # existed reads `unknown`, and `backlog-presence.sh --claims` reads `^claim-branch: ` only, so
      # the extra line is inert to it (proven by running that arm, not by reading it).
      printf 'claim-session: %s\n' "$(bc_claim_session "$_txt")"
      # `claim-sha:` is read by board.sh's re-point route (SWAS-1146); like `claim-session:` it is additive.
      printf 'claim-sha: %s\n' "$_sha"
      # `claim-default:` is opt-in (`--default`): one network read, paid only by board.sh's In-Progress refusal.
      if [ "$_def" = 1 ]; then printf 'claim-default: %s\n' "$(bc_default_branch || true)"; fi
    else
      echo "check: $_ref exists at $_sha (CLAIM unreadable)"
    fi
    return 0
  else
    _prc=$?
  fi
  if [ "$_prc" = 2 ]; then echo "check: no claim on \`$_row\` ($_ref absent from $BC_REMOTE)"; return 1; fi
  bc_unreachable "$_ref"; return 2
}

# ── status — WHO HOLDS WHAT, RIGHT NOW, WITH ITS EVIDENCE (B2 decision 3) ───────────────────────
# One block per claim on origin. `check --all` stays the terse view; this is the one a conductor
# runs at a cold start, so every fact NAMES ITS SOURCE or reads `unknown`, and the reading is LIVE
# unless one of decision 4's proofs fires. It is READ-ONLY: no ref, no board, no file is written.
# ⚠️ THE CHAIN WALK IS BOUNDED (`-n 32`). A claim ref is unprotected — anyone with push rights can
# extend it — so an unbounded walk would make the cold-start verb the cheapest denial of service in
# the kit. 32 sessions of one row is already far past anything real.
BC_CHAIN_MAX=32
# ⚠️ AND IT MUST BE DEFINED BEFORE `bc_session_chain` AND `bc_last_log` USE IT AS A FETCH DEPTH —
# the walk bound and the transfer bound are now the same number on purpose (M4).
bc_session_chain() { # <ref> -> "s1 -> s2 -> s3" (oldest first), or unknown
  # ⚠️ `--depth=$BC_CHAIN_MAX` DOES TWO JOBS (fix round 1, M4), and the fetch is now ISOLATED into a
  # throwaway dir (fix round 2) so it never leaves the caller's clone shallow.
  #   (a) IT BOUNDS THE TRANSFER — anyone with push rights could otherwise make the cold-start verb
  #       download an arbitrarily long history to print 32 lines.
  #   (b) IT DEEPENS relative to the depth=1 reads: with the fetch isolated, this dir is fresh and
  #       the depth-32 fetch simply brings the top 32 commits — no interaction with any earlier
  #       shallow boundary (fix round 1 fought that in the shared clone; there is no shared clone
  #       now). The walk is bounded to `$BC_CHAIN_MAX` for the same reason as the fetch.
  _sc_gd=$(bc_iso_dir) || { printf 'unknown\n'; return 0; }
  if ! git -C "$_sc_gd" fetch --no-tags --depth="$BC_CHAIN_MAX" "$(bc_remote_url)" "$1:refs/scratch" >/dev/null 2>&1; then
    rm -rf "$_sc_gd"; printf 'unknown\n'; return 0
  fi
  _chain=""
  for _cc in $(git -C "$_sc_gd" log -n "$BC_CHAIN_MAX" --format=%H refs/scratch 2>/dev/null); do
    _cct=$(git -C "$_sc_gd" show "$_cc:CLAIM" 2>/dev/null | head -c "$BC_CLAIM_MAX_BYTES" || true)
    _ccs=$(bc_claim_session "$_cct")
    if [ -z "$_chain" ]; then _chain="$_ccs"; else _chain="$_ccs -> $_chain"; fi
  done
  rm -rf "$_sc_gd"
  printf '%s\n' "${_chain:-unknown}"
}

# bc_last_log <row> -> the last claims-log entry for the row as one line, or empty.
bc_last_log() {
  _ll_gd=$(bc_iso_dir) || return 0
  if ! git -C "$_ll_gd" fetch --no-tags --depth=1 "$(bc_remote_url)" "$BC_LOG_NS/$1:refs/scratch" >/dev/null 2>&1; then
    rm -rf "$_ll_gd"; return 0
  fi
  _lltxt=$(git -C "$_ll_gd" show refs/scratch:LOG 2>/dev/null | head -c "$BC_CLAIM_MAX_BYTES" || true)
  rm -rf "$_ll_gd"
  [ -n "$_lltxt" ] || return 0
  printf 'released by %s at %s, proof %s — %s\n' \
    "$(bc_field "$_lltxt" released-by)" "$(bc_field "$_lltxt" at)" \
    "$(bc_field "$_lltxt" proof)" "$(bc_field "$_lltxt" reason)"
}

do_status() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) echo "status: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)  echo "status: takes no arguments (it renders every claim on $BC_REMOTE)" >&2; return 2 ;;
    esac
  done
  # SWAS-1291: a read-only verb. Step 0 runs (it also makes the scratch root); it judges nothing and refuses nothing else.
  bc_km_step0 status || return $?
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = none ]; then bc_status_local; return $?; fi
  if _stout=$(git ls-remote "$BC_REMOTE" 'refs/claims/*' 2>/dev/null); then :; else
    bc_unreachable 'refs/claims/*'; return 2
  fi
  if [ -z "$_stout" ]; then echo "status: no claims on $BC_REMOTE"; return 1; fi
  # A TEMP FILE, NOT A PIPE — POSIX runs a pipeline's `while` body in a subshell, so the counter
  # would come back zero (the same shape `check --all` uses, for the same reason).
  _streflist=$(mktemp)
  printf '%s\n' "$_stout" | awk '{print $2}' > "$_streflist"
  _stn=0
  while IFS= read -r _stref; do
    [ -n "$_stref" ] || continue
    _strow=${_stref#refs/claims/}
    bc_row_ok "$_strow" || continue
    _stn=$((_stn + 1))
    _sttxt=$(bc_read_claim "$_stref" 2>/dev/null || true)
    echo ""
    echo "claim: \`$_strow\` ($_stref)"
    if [ -z "$_sttxt" ]; then
      echo "  holder:        (CLAIM unreadable or malformed — refused at read)"
      echo "  reading:       unknown (nothing here can be read, so nothing is judged)"
      continue
    fi
    _stbranch=$(bc_field "$_sttxt" branch)
    echo "  holder:        $(bc_field "$_sttxt" claimant)"
    echo "  session chain: $(bc_session_chain "$_stref")  (declared, never authenticated)"
    echo "  branch:        $_stbranch"
    echo "  claimed-at:    $(bc_field "$_sttxt" claimed-at)"
    _stresumed=$(bc_field "$_sttxt" resumed-at)
    # ⚠️ `if`, NOT `[ … ] && echo`: under `set -e` a false test IS a failing simple command and the
    # whole verb exits mid-block. Measured — it truncated every rendering at this line.
    if [ -n "$_stresumed" ]; then echo "  resumed-at:    $_stresumed"; fi
    _stevb=$(bc_ev_branch "$_stbranch")
    _stevp=$(bc_ev_pr "$_stbranch"); _stevpd=${_stevp% *}; _stevp2=${_stevp##* }
    _stevr=$(bc_ev_row "$_strow")
    echo "  branch on origin: $_stevb"
    echo "  pr: $_stevpd"
    echo "  board: $_stevr"
    # `if`, not `[ … ] && …`, for the same `set -e` reason as the resumed-at line above.
    # ⚠️ P1 IS GONE FROM THIS DECISION (fix round 1, H2). This rendering is the one a conductor reads
    # at a cold start, and with "branch absent" as a proof it rated every mid-build slice — including
    # this kit's own, measured at live acceptance — `STALE-PROVABLE`, beside an instruction to delete
    # its claim. A reading that names a release command is a suggestion; it must never be made about
    # a healthy slice. Branch-absent now reads LIVE, *with its reason*, and prints no instruction.
    _stproof=""
    if [ "$_stevp2" = yes ];                         then _stproof=P2; fi
    if [ -z "$_stproof" ] && [ "$_stevr" = Done ];   then _stproof=P3; fi
    if [ -n "$_stproof" ]; then
      echo "  reading:       STALE-PROVABLE ($_stproof) — \`board-claim.sh release $_strow --stale\` will release it"
    elif [ "$_stevb" = no ]; then
      echo "  reading:       LIVE (branch not on origin — normal before the slice's push; not a proof)"
    else
      echo "  reading:       LIVE (nothing on the forge proves the holder is gone)"
    fi
    _stlog=$(bc_last_log "$_strow")
    if [ -n "$_stlog" ]; then echo "  last release:  $_stlog"; fi
  done < "$_streflist"
  rm -f "$_streflist"
  echo ""
  echo "status: $_stn claim(s) on $BC_REMOTE"
  return 0
}

# ── claim-ref ───────────────────────────────────────────────────────────────────────────────────
# Backend-agnostic ref-only claim (T4, §6a S-5): takes `refs/claims/<ROW-ID>` and NEVER reads or
# writes a board — no BC_BOARD check, no row-section precondition, no board-move. The non-fast-
# forward rejection on the push IS the atomic lock, on every backend, because a git ref is the one
# thing every backend equally has none of an opinion about. Deliberately SIMPLER than `claim`'s own
# probe: it has no resume. An existing ref refuses (rc 3), even one this identity already holds, with
# ONE exception (SWAS-1146): the holder of a claim recorded on the remote's default branch may re-point
# it to another branch with an explicit `--branch` that names the row. That writes a CHILD commit (new
# `branch:`, a `rebound-from:` line, `claimed-at` kept) under `--force-with-lease` on the sha it read, so
# a claim deleted or moved in between is never re-created or overwritten (rc 2). `--expect-claim <sha>`
# is internal: `board.sh` passes the sha it read, and a claim that is gone or has moved refuses rc 2.
# Otherwise the ref is the lock, and re-claiming is `release-ref` then `claim-ref` again.

# bc_rp_refuse <sentence> — a re-point refusal's text (SWAS-1146). Reads do_claim_ref's _txt, _held,
# _ref, _row. Prints the holder line (or today's unreadable line), the sentence when non-empty, then
# today's ALREADY CLAIMED line, all to stderr, and returns 0; the caller returns 3.
bc_rp_refuse() {
  if [ -n "$_txt" ]; then
    echo "claim-ref: $(bc_holder_line "$_txt")" >&2
  else
    echo "claim-ref: $_ref exists on $BC_REMOTE at $_held but its CLAIM could not be read." >&2
  fi
  [ -z "$1" ] || echo "$1" >&2
  echo "           Row \`$_row\` is ALREADY CLAIMED (ref-only). Release it (\`release-ref $_row --stale\`) or take another row." >&2
  return 0
}

# bc_rp_names_row <branch> <row> — 0 when the branch name holds the row id, case-folded, followed by a
# non-digit or the end of the name (so SWAS-114 does not match swas-1146-...). SWAS-1146 Q2.
bc_rp_names_row() {
  _rnb=$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  _rnr=$(printf '%s' "$2" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  case "$_rnb" in
    *"$_rnr")
      return 0 ;;
    *"$_rnr"[!0-9]*)
      return 0 ;;
  esac
  return 1
}

# bc_claim_ref_held — claim-ref's answer when the ref EXISTS (SWAS-1146). Reads do_claim_ref's _row,
# _ref, _branch, _bgiven, _expect, _held, _txt, _me. Returns 3 (refused, today's code), 2 (the claim
# moved) or the re-point's own rc. Each refusal is one line so a mutant that deletes it stays valid sh.
bc_claim_ref_held() {
  [ -z "$_expect" ] || [ "$_held" = "$_expect" ] || { echo "claim-ref: REFUSED — $_ref moved on $BC_REMOTE since board.sh read it ($_expect, now $_held); nothing was re-pointed." >&2; return 2; }
  [ -n "$_txt" ] || { bc_rp_refuse ''; return 3; }
  [ "$(bc_field "$_txt" claimant)" = "$_me" ] || { bc_rp_refuse ''; return 3; }   # MUT-RP1
  [ -z "$_then" ] || { bc_rp_refuse ''; return 3; }
  [ "$_bgiven" = 1 ] || { bc_rp_refuse "           If this claim records the default branch, re-point it to the branch whose PR finishes the row: sh scripts/board.sh claim $_row --branch <that PR's branch>"; return 3; }
  _rpdflt=$(bc_default_branch) || _rpdflt=""
  [ -n "$_rpdflt" ] || { bc_rp_refuse "claim-ref: REFUSED — the remote's default branch could not be read, so the claim is not re-pointed (fail closed)."; return 3; }   # MUT-RPDB
  _rpold=$(bc_field "$_txt" branch)
  [ "$_rpold" = "$_rpdflt" ] || { bc_rp_refuse "claim-ref: REFUSED — this claim records '$_rpold', not the default branch '$_rpdflt'; only a claim recorded on the default branch is re-pointed."; return 3; }   # MUT-RP2
  [ "$_branch" != "$_rpdflt" ] || { bc_rp_refuse "claim-ref: REFUSED — --branch '$_branch' is the default branch; re-point to the branch whose PR finishes the row."; return 3; }
  _rplow=$(printf '%s' "$_row" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  bc_rp_names_row "$_branch" "$_row" || { bc_rp_refuse "claim-ref: REFUSED — --branch '$_branch' does not name the row: it must hold '$_rplow' followed by a non-digit or the end of the name."; return 3; }
  bc_rp_push
  return $?
}

# bc_rp_push — the re-point write: condition 4 (the lease) and the child commit, copied from the
# resume's shape (SWAS-1146). Reads do_claim_ref's _row, _ref, _branch, _held, _txt, _me, _session and
# bc_claim_ref_held's _rpold. The blob is built from FIXED fields only, so no unknown line of an
# untrusted blob is copied forward. Returns 0 (re-pointed) or 2 (nothing written).
bc_rp_push() {
  _rp_gd=$(bc_iso_dir) || {
    _rpr=$?
    if [ "$_rpr" = 12 ]; then bc_km_refuse config; return 12; fi
    echo "claim-ref: could not create a scratch area to re-point the claim." >&2; return 2; }
  if ! bc_fetch_in "$_rp_gd" "$_ref" refs/scratch >/dev/null 2>&1; then
    rm -rf "$_rp_gd"
    echo "claim-ref: could not fetch the claim at $_ref to re-point it; the existing claim is left untouched." >&2
    return 2
  fi
  _rpres=$(bc_field "$_txt" resumed-at)
  _rpblob=$({
    printf 'row: %s\nclaimant: %s\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\n' \
      "$_row" "$_me" "$_branch" "$(bc_field "$_txt" claimed-at)" "$_session"
    [ -z "$_rpres" ] || printf 'resumed-at: %s\n' "$_rpres"
    printf 'rebound-from: %s\n' "$_rpold"
  } | git -C "$_rp_gd" hash-object -w --stdin)
  _rptree=$(printf '100644 blob %s\tCLAIM\n' "$_rpblob" | git -C "$_rp_gd" mktree)
  _rpc=$(printf 'claim-ref %s re-pointed from %s to %s by session %s\n' "$_row" "$_rpold" "$_branch" "$_session" | git -C "$_rp_gd" commit-tree "$_rptree" -p "$_held")
  [ -n "$_rpc" ] || { rm -rf "$_rp_gd"; echo "claim-ref: REFUSED — the re-point commit for $_ref could not be built (the claim may have moved since it was read); nothing was re-pointed." >&2; return 2; }
  if ! bc_f2_gate "$_rp_gd"; then return 12; fi   # SWAS-1291 (S6b): no rewrite of the tested URL, then the re-check
  if bc_f2_push "$_rp_gd" --force-with-lease="$_ref:$_held" "$_rpc:$_ref" >/dev/null 2>&1; then   # MUT-RPLEASE
    rm -rf "$_rp_gd"
    echo "claim-ref: OK — \`$_row\` re-pointed on $BC_REMOTE from '$_rpold' to '$_branch' ($_rpc)"
    echo "           claimed-at kept · session '$_session' · rebound-from: $_rpold"
    return 0
  fi
  rm -rf "$_rp_gd"
  echo "claim-ref: REFUSED — the re-point push on $_ref was rejected: the lease on $_held did not hold (the claim was deleted or moved since it was read) or the forge refused the update. Nothing was re-created or overwritten." >&2
  return 2
}

# bc_rp_warn <row> <branch> — SWAS-1146: one WARN line when a freshly written claim records the remote's
# default branch (land's P2 can never prove such a claim). Silent when the default branch cannot be read.
bc_rp_warn() {
  _rwd=$(bc_default_branch 2>/dev/null) || _rwd=""
  [ -z "$_rwd" ] || [ "$2" != "$_rwd" ] || echo "claim-ref: WARN — this claim records the default branch ($_rwd); land proves a tracker claim done only by a merged PR from its branch. Before the PR that finishes this row lands, re-point it: sh scripts/board.sh claim $1 --branch <that PR's branch>" >&2   # MUT-RPWARN
  return 0
}

do_claim_ref() {
  _row=""; _branch=""; _then=""; _ltok=""; _bgiven=0; _expect=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --lease-token) [ $# -ge 2 ] || { echo "claim-ref: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      --branch) [ $# -ge 2 ] || { echo "claim-ref: --branch needs a value" >&2; return 2; }; _branch=$2; _bgiven=1; shift 2 ;;
      --expect-claim) [ $# -ge 2 ] || { echo "claim-ref: --expect-claim needs a value" >&2; return 2; }; _expect=$2; shift 2 ;;
      --then)   [ $# -ge 2 ] || { echo "claim-ref: --then needs a value" >&2; return 2; }; _then=$2; shift 2 ;;
      -*)       echo "claim-ref: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)        [ -z "$_row" ] || { echo "claim-ref: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  bc_require_row "$_row" || return 2
  _ref="refs/claims/$_row"

  [ -n "$_branch" ] || _branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "(detached)")
  bc_require_branch "$_branch" "claim-ref --branch" || return 2

  # --expect-claim <sha> is internal (board.sh's re-point route): offline shape check, and it never rides with --then.
  if [ -n "$_expect" ]; then
    case "${#_expect}" in
      40|64)
        ;;
      *)
        echo "claim-ref: --expect-claim needs a 40- or 64-character hex sha" >&2
        return 2 ;;
    esac
    case "$_expect" in
      *[!0-9a-f]*)
        echo "claim-ref: --expect-claim needs a lower-case hex sha" >&2
        return 2 ;;
    esac
    [ -z "$_then" ] || { echo "claim-ref: --expect-claim is the re-point route's argument and takes no --then" >&2; return 2; }
  fi

  # SWAS-1291: step 0 and the contributor judgement, before the lease, the session mint and the push.
  bc_km_enter claim-ref "it pushes $_ref and writes .kit-run/session.id" "assign yourself on the team's tracker" 0 || return $?

  bc_lease_gate claim-ref "$_ltok" || return $?

  if _session=$(bc_session_id --mint); then :; else return 2; fi

  _name=$(git config user.name  2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  if [ -z "$_name" ] || [ -z "$_email" ]; then
    echo "claim-ref: no git identity (user.name / user.email) — the claim's committer IS the claimant." >&2
    return 2
  fi
  _me="$_name <$_email>"
  _when=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # THE REMOTE'S STATE (SWAS-783). A tracker-backed claim (`--then`) writes the tracker too, so it gets no local
  # mode; run directly on md, claim-ref works on origin only. Both are rc 2 with their own sentence.
  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = none ]; then
    if [ -n "$_then" ]; then
      echo "board-claim: this repository has no git remote yet; a tracker-backed claim needs origin. Create the empty repository and push main once (START-HERE.md, The first push), then run start again." >&2
    else
      echo "board-claim: this repository has no git remote yet; claim-ref works on origin only" >&2
    fi
    return 2
  fi

  # THE FORGE PROBE (same else-branch rc capture as bc_probe's own R-1 note — see that function).
  if _held=$(bc_probe "$_ref"); then
    _txt=$(bc_read_claim "$_ref" || true)
    bc_claim_ref_held
    return $?
  else
    _prc=$?
    if [ "$_prc" != 2 ]; then bc_unreachable "$_ref"; return 2; fi
    [ -z "$_expect" ] || { echo "claim-ref: REFUSED — $_ref is gone from $BC_REMOTE since board.sh read it at $_expect; nothing was created." >&2; return 2; }
  fi

  _blob=$(printf 'row: %s\nclaimant: %s <%s>\nbranch: %s\nclaimed-at: %s\nsession: %s (declared)\n' \
            "$_row" "$_name" "$_email" "$_branch" "$_when" "$_session" | git hash-object -w --stdin)
  _tree=$(printf '100644 blob %s\tCLAIM\n' "$_blob" | git mktree)
  _commit=$(printf 'claim-ref %s\n' "$_row" | git commit-tree "$_tree")

  if ! bc_km_recheck; then return 12; fi   # SWAS-1291 (S6b): steps 0-2 again, and the tested URL, right before the push
  if ! KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" "$_commit:$_ref" >/dev/null 2>&1; then
    _txt=$(bc_read_claim "$_ref" || true)
    if [ -n "$_txt" ]; then
      echo "claim-ref: $(bc_holder_line "$_txt")" >&2
      echo "           The push was REJECTED (non-fast-forward): row \`$_row\` was claimed between this" >&2
      echo "           process's probe and its push. That rejection is the mechanism working." >&2
      return 3
    fi
    echo "claim-ref: pushing $_ref to $BC_REMOTE failed and no claim could be read back. Nothing was moved." >&2
    return 2
  fi
  echo "claim-ref: OK — \`$_row\` claimed on $BC_REMOTE as $_ref ($_commit)"
  echo "           claimant '$_name <$_email>' · branch '$_branch' · at $_when"

  [ -n "$_then" ] || { bc_rp_warn "$_row" "$_branch"; return 0; }

  # ── ORDER + COMPENSATION (§6a S-5): the ref is taken FIRST; a FAILURE of the FOLLOWING step
  # (the tracker-side write lane 2's `board.sh` runs) is compensated by deleting the ref we just
  # pushed, under a lease on the EXACT sha we pushed, so a failed tracker write never leaves an
  # orphaned claim ref behind that nothing else will ever clean up.
  # SECURITY: `--then`'s value is `sh -c`'d, exactly like board-drift.sh's `BOARD_DRIFT_PR_STATE`
  # probe and release-tag.sh's `RELEASE_TAG_CI_PROBE` — set it only from a trusted CALLER (lane 2's
  # `board.sh`, a script, not board/PR-sourced text), never from repo/PR input.
  if sh -c "$_then"; then
    echo "claim-ref: OK — the following step succeeded; \`$_row\` stays claimed."
    bc_rp_warn "$_row" "$_branch"
    return 0
  else
    _then_rc=$?
  fi
  echo "claim-ref: the following step FAILED (rc=$_then_rc) — compensating by deleting $_ref." >&2
  if ! bc_km_recheck; then   # SWAS-1291 (S6b): the claim was pushed, the following step failed, and the compensating delete is refused
    echo "claim-ref: $_ref is LEFT IN PLACE at $_commit (the claim was pushed; the delete was not). Run \`board-claim.sh release-ref $_row\` by hand to finish the compensation." >&2
    return 12
  fi
  if KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" --force-with-lease="$_ref:$_commit" ":$_ref" >/dev/null 2>&1; then
    echo "claim-ref: compensated — $_ref deleted (was $_commit). The claim is fully undone." >&2
    return 1
  fi
  echo "claim-ref: FAILED — the following step failed AND the compensating delete of $_ref also failed." >&2
  echo "           The claim ref is LEFT IN PLACE at $_commit. Run \`board-claim.sh release-ref $_row\` by" >&2
  echo "           hand to finish the compensation." >&2
  return 1
}

# ── release-ref ─────────────────────────────────────────────────────────────────────────────────
# Backend-agnostic ref-only release (T4, §6a S-5): the reverse of claim-ref, and reversed ORDER too
# when `--then` is given — see the header note. Reuses `release`'s holder-check and `--stale`
# machinery verbatim in shape, but its PROOF SET is narrower than `release --stale`'s: P2 (a merged,
# non-cross-repo, non-open PR) only. `release --stale`'s P3 (the md board's Done section) is
# deliberately NOT reused here — it is an md-specific fact, and this verb's whole contract is
# backend-agnosticism; leaning on a board read here would smuggle an md assumption back into the one
# primitive that is supposed to have none.
do_release_ref() {
  _row=""; _stale=0; _then=""; _ltok=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --stale) _stale=1; shift ;;
      --lease-token) [ $# -ge 2 ] || { echo "release-ref: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      --then)  [ $# -ge 2 ] || { echo "release-ref: --then needs a value" >&2; return 2; }; _then=$2; shift 2 ;;
      -*)      echo "release-ref: unknown option '$1'" >&2; bc_usage; return 2 ;;
      *)       [ -z "$_row" ] || { echo "release-ref: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  bc_require_row "$_row" || return 2
  _ref="refs/claims/$_row"

  # SWAS-1291: step 0 and the contributor judgement (release-ref and release-ref --stale), before the lease and any push.
  if [ "$_stale" = 1 ]; then _kv="release-ref --stale"; else _kv=release-ref; fi
  bc_km_enter "$_kv" "it deletes the claim and writes the claims-log refs" "move the card on the team's tracker" 0 || return $?

  bc_lease_gate release-ref "$_ltok" || return $?

  if _bcst=$(bc_remote_state); then :; else return 2; fi
  if [ "$_bcst" = none ]; then
    echo "board-claim: this repository has no git remote yet; release-ref works on origin only" >&2
    return 2
  fi

  if _sha=$(bc_probe "$_ref"); then
    :
  else
    _prc=$?
    if [ "$_prc" = 2 ]; then
      echo "release-ref: no claim on \`$_row\` at $BC_REMOTE ($_ref does not exist) — nothing to release." >&2
      return 1
    fi
    bc_unreachable "$_ref"; return 2
  fi

  _txt=$(bc_read_claim "$_ref" || true)
  _holder=$(bc_field "$_txt" claimant)
  _name=$(git config user.name 2>/dev/null || true)
  _email=$(git config user.email 2>/dev/null || true)
  _me="$_name <$_email>"
  if [ -n "$_txt" ]; then
    echo "release-ref: $(bc_holder_line "$_txt")"
    if [ "$_holder" != "$_me" ] && [ "$_stale" != 1 ]; then
      echo "release-ref: REFUSED — \`$_row\` is held by '$_holder', not by you ('$_me')." >&2
      echo "             Releasing another session's live claim is a deliberate act: pass --stale, and say why." >&2
      return 1
    fi
  else
    echo "release-ref: $_ref exists on $BC_REMOTE at $_sha but its CLAIM is unreadable or malformed."
    if [ "$_stale" != 1 ]; then
      echo "release-ref: REFUSED — \`$_row\` carries a claim whose holder cannot be read, so it cannot be" >&2
      echo "             shown to be yours ('$_me'). Deleting it is a deliberate act: pass --stale, and say why." >&2
      return 1
    fi
  fi

  # ⚠️ PROOF IS EVALUATED HERE (a pure read, no side effect), BUT NOT YET LOGGED (security fix round,
  # M-2). Logging used to happen in THIS block, before `--then` ran below — so a `--then` failure
  # (the tracker-side step) still returned refused, but `refs/claims-log/<ROW>` already carried an
  # entry ASSERTING a release that never happened, with no `-FAILED` compensation (the exact class
  # `bc_log_release`'s own header exists to prevent, just reached via a NEW ordering bug). The write
  # is moved to AFTER `--then` succeeds, below; refusing here (no proof, or a too-short force reason)
  # still happens BEFORE `--then` ever runs, so a doomed release never touches the tracker either.
  _proof=""
  if [ "$_stale" = 1 ]; then
    _sbranch=$(bc_field "$_txt" branch)
    _evb=$(bc_ev_branch "$_sbranch")
    _evp=$(bc_ev_pr "$_sbranch"); _evpdisp=${_evp% *}; _evp2=${_evp##* }
    echo "release-ref: evidence for \`$_row\` (branch '$_sbranch'):"
    echo "             branch on origin: $_evb"
    echo "             pr: $_evpdisp"
    if [ "$_evp2" = yes ]; then _proof=P2; fi
    if [ "$_evb" = no ]; then
      echo "             (an absent branch is NOT a proof — evidence, not a verdict, same as \`release --stale\`.)"
    fi
    _force="${KIT_CLAIM_FORCE_RELEASE:-}"
    if [ -z "$_proof" ] && [ -n "$_force" ]; then
      if [ "${#_force}" -lt 10 ]; then
        echo "release-ref: REFUSED — KIT_CLAIM_FORCE_RELEASE must carry a reason of at least 10 characters." >&2
        echo "             The reason is written to $BC_LOG_NS/$_row and read by a human later; 'x' is not one." >&2
        return 2
      fi
      _proof=FORCED
    fi
    if [ -z "$_proof" ]; then
      echo "release-ref: REFUSED — nothing here PROVES \`$_row\` is stale (the ref-only proof set is P2 only)." >&2
      echo "             If you know the holder is gone, say so and it is recorded:" >&2
      echo "               KIT_CLAIM_FORCE_RELEASE=\"<reason, 10+ chars>\" sh scripts/board-claim.sh release-ref $_row --stale" >&2
      return 1
    fi
    if [ "$_proof" = FORCED ]; then
      echo "release-ref: ⚠️  FORCED — released with NO proof of staleness, on the stated reason:"
      echo "             \"$(printf '%s' "$_force" | tr -d '[:cntrl:]' | cut -c1-200)\""
    else
      echo "release-ref: proof $_proof — proceeding."
    fi
  fi

  # ── ORDER + COMPENSATION, REVERSED (§6a S-5): unlike claim-ref, the FOLLOWING step here (the
  # tracker-side release lane 2's `board.sh` runs) goes FIRST — this ref is the LOCK and must only be
  # dropped once that release has actually happened. A `--then` failure leaves the ref UNTOUCHED
  # (nothing was released yet, so nothing to compensate, and NOTHING IS LOGGED -- M-2); a `--then`
  # SUCCESS followed by a FAILED ref-delete is a failed compensation and exits non-zero naming the
  # recovery verb.
  if [ -n "$_then" ]; then
    if sh -c "$_then"; then
      :
    else
      _then_rc=$?
      echo "release-ref: the following (tracker-side) step FAILED (rc=$_then_rc) — $_ref is left UNTOUCHED (nothing was released, nothing was logged)." >&2
      return 1
    fi
  fi

  # THE LOG IS WRITTEN HERE, ONLY NOW (M-2): AFTER any `--then` step has already succeeded, and
  # BEFORE the delete below -- the "log precedes the delete" invariant `bc_log_release`'s own header
  # states still holds; what moved is "log precedes a `--then` that might still fail", which is gone.
  if [ "$_stale" = 1 ]; then
    if bc_log_release "$_row" "$_proof" "${_force:-stale claim released on proof $_proof}" "$_sha"; then
      echo "release-ref: logged to $BC_LOG_NS/$_row (proof $_proof)."
    else
      _lgrc=$?
      if [ "$_lgrc" = 12 ]; then echo "release-ref: nothing was pushed; $_ref is UNCHANGED." >&2; return 12; fi   # SWAS-1291 (S6b)
      echo "release-ref: REFUSED — could not write the release record to $BC_LOG_NS/$_row, so the claim is" >&2
      echo "             left alone." >&2
      return 2
    fi
  fi

  if ! bc_km_recheck; then   # SWAS-1291 (S6b): steps 0-2 again, and the tested URL, right before the delete
    if [ "$_stale" = 1 ]; then echo "release-ref: the release record on $BC_LOG_NS/$_row was already written; $_ref is UNCHANGED." >&2; fi
    return 12
  fi
  if KIT_CLAIM_FRONT_DOOR=1 git push "$BC_REMOTE" --force-with-lease="$_ref:$_sha" ":$_ref" >/dev/null 2>&1; then
    echo "release-ref: OK — $_ref deleted on $BC_REMOTE (was $_sha)"
    return 0
  fi
  if [ -n "$_then" ]; then
    echo "release-ref: FAILED — the tracker-side step SUCCEEDED but deleting $_ref then failed (the lease" >&2
    echo "             on $_sha did not hold, or the push was refused). This is a FAILED COMPENSATION:" >&2
    echo "             the tracker already shows the release; run \`board-claim.sh release-ref $_row\` by" >&2
    echo "             hand (no --then) to retry just the ref delete." >&2
    return 1
  fi
  if [ "$_stale" = 1 ] && [ -n "${_proof:-}" ]; then
    if bc_log_release "$_row" "$_proof-FAILED" "delete refused after the record was written: $_ref left in place" "(not deleted)"; then
      echo "release-ref: a compensating $_proof-FAILED entry was appended to $BC_LOG_NS/$_row." >&2
    else
      echo "release-ref: ⚠️  AND the compensating record could not be written either — $BC_LOG_NS/$_row" >&2
      echo "             still claims a release that did NOT happen. Correct it by hand." >&2
    fi
  fi
  echo "release-ref: FAILED — could not delete $_ref at $BC_REMOTE (the lease on $_sha did not hold, or the push was refused)." >&2
  return 1
}

# ── ORACLE MARKER: selftest() and everything below is the non-vacuity oracle region. ─────────────
selftest() {
  bc_st_fail=0

  # ---- leg (parser): bc_cell/bc_col_index/bc_row_line are GFM-exact on the odd-backslash-run rule
  # (BOARD-PIPE-ESCAPE T4) — no fixture clone needed, these are pure text functions. Expected values
  # are hand-derived from the SAME rule backlog-lib.sh's cell()/col_index() implement (GFM spec: a `|`
  # delimits a cell iff it is NOT preceded by an odd-length run of `\`); the behavioural bc_cell≡cell()
  # drift gate is a separate task (T6) — this leg only proves bc_cell is correct in isolation.
  if [ "$(bc_cell '| x | a\|b | y |' 2)" = 'a\|b' ]; then
    bc_pass "leg parser/bc_cell: a single escaped pipe (odd run) keeps joining the cell"
  else
    bc_fail "leg parser/bc_cell: a single escaped pipe wrongly split the cell — got [$(bc_cell '| x | a\|b | y |' 2)]"
  fi
  if [ "$(bc_cell '| x | a\\|b | y |' 2)" = 'a\\' ] && [ "$(bc_cell '| x | a\\|b | y |' 3)" = 'b' ]; then
    bc_pass "leg parser/bc_cell: a doubled backslash (even run) before a pipe is a REAL delimiter"
  else
    bc_fail "leg parser/bc_cell: a doubled backslash before a pipe was wrongly treated as escaping the pipe"
  fi
  if [ "$(bc_cell '| x | a\\\|b | y |' 2)" = 'a\\\|b' ]; then
    bc_pass "leg parser/bc_cell: a triple backslash (odd run) before a pipe escapes it again"
  else
    bc_fail "leg parser/bc_cell: a triple backslash run was not recognized as escaping the pipe — got [$(bc_cell '| x | a\\\|b | y |' 2)]"
  fi
  if [ "$(bc_cell '| x | y\\ |' 2)" = 'y\\' ]; then
    bc_pass "leg parser/bc_cell: a trailing backslash at the end of the LAST cell is preserved, not dropped"
  else
    bc_fail "leg parser/bc_cell: a trailing backslash in the last cell was mishandled — got [$(bc_cell '| x | y\\ |' 2)]"
  fi
  if [ "$(bc_cell '| x | y\|z |' 2)" = 'y\|z' ]; then
    bc_pass "leg parser/bc_cell: an escaped pipe inside the LAST cell does not spill into a phantom column"
  else
    bc_fail "leg parser/bc_cell: an escaped pipe in the last cell was mis-split — got [$(bc_cell '| x | y\|z |' 2)]"
  fi
  if [ "$(bc_col_index '| Item | A\|B | Owner |' Owner)" = 3 ]; then
    bc_pass "leg parser/bc_col_index: an escaped pipe in a HEADER cell does not shift a later column's index"
  else
    bc_fail "leg parser/bc_col_index: header escaping shifted the resolved index — got [$(bc_col_index '| Item | A\|B | Owner |' Owner)] (want 3)"
  fi
  bc_ptmp=$(mktemp -d)
  printf '## Ready\n| Item | Owner |\n|---|---|\n| \\|early`ROW-9`text | — |\n' > "$bc_ptmp/BACKLOG.md"
  if [ "$(bc_row_line "$bc_ptmp/BACKLOG.md" Ready ROW-9)" = 4 ]; then
    bc_pass "leg parser/bc_row_line: an escaped pipe ahead of the id in the Item cell does not hide the row"
  else
    bc_fail "leg parser/bc_row_line: a row with an escaped pipe before its id was not found (fail-closed miss) — got [$(bc_row_line "$bc_ptmp/BACKLOG.md" Ready ROW-9)]"
  fi
  rm -rf "$bc_ptmp"

  bc_base=$(mktemp -d)
  # SWAS-1291 (S6a): the legs run THIS script from an adopted copy (BC_RUN); BC_SELF stays the real path, which the guard,
  # kit-guard and mutant lookups below resolve from.
  bc_mkcopy run adopted
  BC_RUN=$bc_copy_script
  # Every leg, mutant and fixture below that names BC_SELF (the direct runs, the shim and rbgit helpers, the mutant sed source and
  # tree A's script copy) means "this script, answering as an adopted clone", so BC_SELF is the copy from here on. The copy is the
  # whole scripts directory beside its own .kit/ and conformance/, so the guard, kit-guard and budget lookups resolve inside it.
  BC_REAL_SELF=$BC_SELF   # the real script path, kept for the lookups that need the real scripts directory (kit-guard install-shims)
  BC_SELF=$BC_RUN
  # HERMETIC BY CONSTRUCTION (conformance/selftest-hermetic.sh face (a)): no global/system git config
  # is read, HOME is inside the workdir, and every identity is set locally per clone. Real pushes to a
  # real bare remote — no simulation.
  # ⚠️ NO INITIAL-BRANCH PIN, AND NONE IS NEEDED — the prose here used to claim one and there was no
  # `-b` anywhere (security S-L2). Nothing below reads or asserts a branch NAME: the fixtures push and
  # read `refs/claims/*` only, and the `branch:` field in a CLAIM is whatever `--branch` was given.
  # `init.defaultBranch` therefore cannot change a verdict, and a claim that it is pinned would be the
  # kind of unearned hermeticity assertion this comment block exists to make checkable.
  HOME="$bc_base/home"; mkdir -p "$HOME"
  export HOME
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL 2>/dev/null || true

  # ⚠️ THE BARE REMOTE'S PATH IS GITHUB-SHAPED ON PURPOSE (fix round 1, L7). `bc_gh_repo` derives
  # `OWNER/REPO` from the remote's URL so `gh pr list` is pinned with `--repo` instead of resolving
  # whatever repository the CWD happens to point at. A fixture remote at `$bc_base/remote.git` would
  # make that derivation return EMPTY, and every P2 leg would then be exercising the
  # `unknown`-degradation path while appearing to test the proof. Putting the bare repo under a real
  # `github.com/<owner>/<repo>.git` directory path exercises the REAL derivation on a REAL url
  # string, with real pushes — no stubbing of the thing under test.
  bc_remote_dir="$bc_base/github.com/fixture-owner/fixture-repo.git"
  mkdir -p "$(dirname -- "$bc_remote_dir")"
  git init -q --bare "$bc_remote_dir"
  bc_mkclone A "Session A" a@example.com
  bc_mkclone B "Session B" b@example.com

  # ---- leg (a): A claims a Ready row -> ref exists AND the board row moved with Owner/Started ----
  bc_run "$bc_base/A" claim ROW-1 --branch feat/a --links 'design docs/x.md'
  bc_expect_rc 0 "leg a/claim: A claims a Ready row -> rc 0"
  bc_has "leg a/claim: the OK line names the ref" "refs/claims/ROW-1"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg a/ref: refs/claims/ROW-1 EXISTS on the bare remote (a real push, not a simulation)"
  else
    bc_fail "leg a/ref: refs/claims/ROW-1 absent from the remote after a claimed rc 0"
  fi
  bc_board="$bc_base/A/BACKLOG.md"
  if bc_ip_row=$(awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/`ROW-1`/{print}' "$bc_board") \
     && [ -n "$bc_ip_row" ]; then
    bc_pass "leg a/row-moved: \`ROW-1\` now sits under ## In Progress"
  else
    bc_fail "leg a/row-moved: \`ROW-1\` is not under ## In Progress after a successful claim"
  fi
  case "$bc_ip_row" in
    *"Session A"*) bc_pass "leg a/owner: the moved row's Owner cell names the claimant" ;;
    *) bc_fail "leg a/owner: Owner cell does not name the claimant; row=[$bc_ip_row]" ;;
  esac
  case "$bc_ip_row" in
    *"$(date -u +%Y-%m-%d)"*) bc_pass "leg a/started: the moved row's Started cell carries today's date" ;;
    *) bc_fail "leg a/started: Started cell carries no date; row=[$bc_ip_row]" ;;
  esac
  case "$bc_ip_row" in
    *"design docs/x.md"*) bc_pass "leg a/links: the moved row's Links cell carries --links verbatim" ;;
    *) bc_fail "leg a/links: Links cell lost the --links value; row=[$bc_ip_row]" ;;
  esac
  # R-5 — THE VERB'S OWN OUTPUT MUST SATISFY THE VERB'S OWN RESUME PRECONDITION. Without the branch
  # in Links, re-running claim with --board-already-moved on a row this verb had just moved is refused.
  case "$bc_ip_row" in
    *"feat/a"*) bc_pass "leg a/links-branch: the moved row's Links cell NAMES the claiming branch" ;;
    *) bc_fail "leg a/links-branch: Links cell does not name branch feat/a; row=[$bc_ip_row]" ;;
  esac
  if awk '/^## Ready/{s=1;next} s&&/^## /{exit} s&&/`ROW-1`/{f=1} END{exit !f}' "$bc_board"; then
    bc_fail "leg a/ready-cleared: \`ROW-1\` is STILL under ## Ready — the move duplicated the row"
  else
    bc_pass "leg a/ready-cleared: \`ROW-1\` is gone from ## Ready (moved, not copied)"
  fi

  # ---- leg (a2): A READ MUST NOT SHALLOW-POISON THE CALLER'S CLONE (fix round 2, the CI red) -----
  # THE NON-VACUITY ANCHOR THE OTHER LEGS LACKED. Every read (`check`/`status`/`release`/`claim`)
  # bounds its fetch with `--depth`, and a `--depth` fetch writes `.git/shallow` into the repo it
  # fetches INTO. When that repo was the caller's own clone, its NEXT push was rejected by a remote
  # that enforces `receive.shallowUpdate` ("shallow update not allowed") — ubuntu git DOES; macOS
  # git 2.48 does NOT, which is the whole reason this shipped green twice and only died on CI. So:
  # after A has read a claim (leg a already ran `check`-shaped reads through the claim path), A's
  # clone must NOT be shallow, and A's NEXT push must SUCCEED. Both halves — a `.git/shallow`
  # absence check a mutant could satisfy vacuously, and a real push that a mutant cannot.
  bc_run "$bc_base/A" check ROW-1
  bc_expect_rc 0 "leg a2/shallow: a check reads the claim -> rc 0"
  if [ "$(git -C "$bc_base/A" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
     && [ ! -f "$bc_base/A/.git/shallow" ]; then
    bc_pass "leg a2/shallow: the caller's clone is NOT shallow after a read (no .git/shallow)"
  else
    bc_fail "leg a2/shallow: the read left the caller's clone SHALLOW — its next push will be rejected on a strict remote"
  fi
  # THE REAL ANCHOR: an ORPHAN-commit push from A after the reads — the EXACT shape `claim` uses and
  # the exact op that the CI red died on. The selftest clones carry no branch commits (they push
  # plumbing orphans), so HEAD is unborn; a fresh orphan built with mktree/commit-tree is the honest
  # equivalent. On a shallow-poisoned clone against a bare remote this push is rejected on ubuntu.
  _probe_ci=$( cd "$bc_base/A" && printf 'probe after read\n' | git commit-tree "$(printf '' | git mktree)" )
  if ( cd "$bc_base/A" && git push origin "$_probe_ci:refs/heads/probe-after-read" >/dev/null 2>&1 ); then
    bc_pass "leg a2/push-after-read: A's clone can still push an orphan after reading a claim (shallow-poison is gone)"
  else
    bc_fail "leg a2/push-after-read: A's push was REJECTED after a read — the shallow-poison bug is live"
  fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/heads/probe-after-read 2>/dev/null || true

  # ---- leg (b): a SECOND claimant is refused, rc 3, NAMING the holder's identity and time -------
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 3 "leg b/second-claimant: B claims a held row -> rc 3 (ALREADY CLAIMED)"
  bc_has "leg b/second-claimant: the refusal NAMES the first claimant" "Session A <a@example.com>"
  bc_has "leg b/second-claimant: the refusal carries the claim TIME" "at 20"
  bc_has "leg b/second-claimant: the refusal names A's BRANCH" "on feat/a"
  if awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/`ROW-1`/{f=1} END{exit !f}' "$bc_base/B/BACKLOG.md"; then
    bc_fail "leg b/no-board-edit: B's board was edited despite the refusal"
  else
    bc_pass "leg b/no-board-edit: B's board is UNTOUCHED by the refused claim"
  fi

  # ---- leg (c): release refuses a non-holder; the holder releases; B can then claim -------------
  bc_run "$bc_base/B" release ROW-1
  bc_expect_rc 1 "leg c/non-holder: B releases A's claim without --stale -> rc 1 (refused)"
  bc_has "leg c/non-holder: the refusal NAMES the holder" "held by 'Session A <a@example.com>'"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg c/non-holder-noop: the refused release did NOT delete the ref"
  else
    bc_fail "leg c/non-holder-noop: the refused release deleted the ref anyway"
  fi
  bc_run "$bc_base/A" release ROW-1
  bc_expect_rc 0 "leg c/holder: A (the holder) releases -> rc 0"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg c/holder-deleted: refs/claims/ROW-1 survived the holder's release"
  else
    bc_pass "leg c/holder-deleted: refs/claims/ROW-1 is GONE from the remote"
  fi
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 0 "leg c/reclaim: B claims the released row -> rc 0"
  # ⚠️ BEHAVIOUR CHANGED BY B2-SESSION-IDENTITY-LEDGER (decision 4), and this leg is where it shows:
  # `--stale` no longer deletes a claim on the word "stale". It refuses unless staleness is PROVEN
  # (legs s/* below), and the human dial is the one command that overrides — which is what this leg
  # now drives, so the fixture reaches the same state by the route a human would actually take.
  # ⚠️ RE-TAKEN AT FIX ROUND 1 (H2). This leg used to release on "the branch is absent from origin",
  # which was P1 — and P1 IS NO LONGER A PROOF. Under ONE-PUSH-PER-PR every in-build slice's branch
  # is absent from origin until its FINAL push, so "branch absent" describes a healthy mid-build
  # claim, and this very slice's own live claim was rated stale by it (measured at live acceptance).
  # B's `feat/b` has never been pushed, so the refusal is what must happen here; the human dial is
  # how the fixture reaches the next state, which is also the honest route for a dead session whose
  # work never left the machine.
  bc_run "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg c/stale: a branch-absent claim with no P2/P3 is REFUSED -> rc 1"
  bc_has "leg c/stale: the refusal still NAMES the holder" "Session B <b@example.com>"
  bc_run_force "$bc_base/A" 'fixture teardown by the selftest' release ROW-1 --stale
  bc_expect_rc 0 "leg c/stale: the human dial releases the same claim -> rc 0"
  bc_has "leg c/stale: the forced release names the holder it removed" "Session B <b@example.com>"

  # ---- leg (d): check --all lists holders; an UNREACHABLE remote is rc 2, never a silent 0 ------
  bc_run "$bc_base/A" claim ROW-2 --branch feat/a
  bc_expect_rc 0 "leg d/setup: A claims ROW-2 for the check legs"
  bc_run "$bc_base/A" check --all
  bc_expect_rc 0 "leg d/all: check --all with one live claim -> rc 0"
  bc_has "leg d/all: check --all names the ref" "refs/claims/ROW-2"
  bc_has "leg d/all: check --all names the holder" "Session A <a@example.com>"
  bc_run "$bc_base/A" check ROW-2
  bc_expect_rc 0 "leg d/one-present: check <ROW> on a held row -> rc 0"
  bc_run "$bc_base/A" check ROW-9
  bc_expect_rc 1 "leg d/one-absent: check <ROW> with no claim -> rc 1 (absent), never 0"
  bc_has "leg d/one-absent: the absent verdict says so plainly" "no claim on"
  # THE LOAD-BEARING NEGATIVE: origin points at a path that does not exist. A gate that reads
  # "unreachable" as "absent" would hand out a claim on a remote it cannot see — the exact race this
  # mechanism exists to end. Every verb must refuse, and none may return 0.
  bc_run_badremote "$bc_base/A" check ROW-2
  bc_expect_rc 2 "leg d/unreachable-check: an unreachable remote -> rc 2 (NOT 0, NOT 1/absent)"
  bc_has "leg d/unreachable-check: the refusal names the unreachable remote" "cannot reach"
  bc_run_badremote "$bc_base/A" check --all
  bc_expect_rc 2 "leg d/unreachable-all: check --all on an unreachable remote -> rc 2"
  # …from clone B, whose board still carries ROW-2 in Ready: the board precondition PASSES there, so
  # the refusal that follows is unambiguously the REMOTE one and not the board one.
  bc_run_badremote "$bc_base/B" claim ROW-2 --branch feat/b
  bc_expect_rc 2 "leg d/unreachable-claim: claim on an unreachable remote -> rc 2 (refuses blind)"
  bc_has "leg d/unreachable-claim: the claim refusal says proceeding blind is refused" "proceeding blind is REFUSED"
  bc_run_badremote "$bc_base/A" release ROW-2
  bc_expect_rc 2 "leg d/unreachable-release: release on an unreachable remote -> rc 2, never 'nothing to release'"

  # ---- leg (e): the row-id grammar refuses BEFORE any network -----------------------------------
  # Each of these runs against the BAD remote. If the grammar ran after the probe the verdict would
  # be the unreachable refusal; asserting the GRAMMAR token proves the order.
  # `-ROW` is refused one step EARLIER, by the option parser, and that is the correct refusal for an
  # option-injection shape — so it asserts ITS OWN token rather than being folded into the grammar
  # message. Both refusals are offline; neither reaches a refspec.
  for bc_pair in 'refs/heads/x|GRAMMAR' '../evil|GRAMMAR' 'ROW 1|GRAMMAR' 'row-1|GRAMMAR' \
                 'ROW~1|GRAMMAR' 'ROW:1|GRAMMAR' 'ROW*|GRAMMAR' '|GRAMMAR' '-ROW|OPTION' ; do
    bc_bad=${bc_pair%|*}; bc_kind=${bc_pair##*|}
    bc_run_badremote "$bc_base/A" claim "$bc_bad"
    bc_expect_rc 2 "leg e/grammar: claim '$bc_bad' -> rc 2"
    if [ "$bc_kind" = GRAMMAR ]; then
      bc_has "leg e/grammar: '$bc_bad' is refused BY GRAMMAR, before any network" "must match [A-Z0-9][A-Z0-9-]*"
    else
      bc_has "leg e/grammar: '$bc_bad' is refused as an OPTION, before any network" "unknown option"
    fi
    bc_hasnt "leg e/grammar: '$bc_bad' never reached the remote (no unreachable message)" "cannot reach"
  done

  # ---- leg (f): a row that is not in Ready cannot be claimed ------------------------------------
  bc_run "$bc_base/B" claim ROW-DONE --branch feat/b
  bc_expect_rc 2 "leg f/not-ready: a row sitting in Done -> rc 2 (refused)"
  bc_has "leg f/not-ready: the refusal names the section the row actually sits in" "sits in 'Done', not Ready"
  bc_run "$bc_base/B" claim ROW-NOPE --branch feat/b
  bc_expect_rc 2 "leg f/no-row: a row id that is on no board row at all -> rc 2"
  bc_has "leg f/no-row: the refusal says the claim binds to a board row" "a claim binds to a board row"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-DONE >/dev/null; then
    bc_fail "leg f/no-push: a board-refused claim PUSHED a ref anyway"
  else
    bc_pass "leg f/no-push: a board-refused claim pushed NOTHING (the board check precedes the network)"
  fi
  # --board-already-moved: allowed ONLY when the row already sits In Progress naming this branch.
  bc_run "$bc_base/B" claim ROW-DONE --branch feat/b --board-already-moved
  bc_expect_rc 2 "leg f/already-moved-wrong-section: --board-already-moved on a Done row -> rc 2"
  bc_has "leg f/already-moved-wrong-section: the refusal names the section" "not In Progress"

  # ---- leg (h): --board-already-moved READS THE LINKS CELL, BY COLUMN (reviewer R-1 + R-2) -------
  # R-1: as first built this branch check had NO leg at all — the reviewer's `if false` mutant left
  # the suite 68/68 green, which is to say the flag's whole safety property was unasserted.
  # R-2: and the check greped the WHOLE ROW LINE, so a branch name that happened to appear in the
  # ITEM cell satisfied a precondition that is about the LINKS cell. h1 is exactly that shape: the
  # Item cell says `feat/x`, the Links cell says `—`. It must be REFUSED.
  bc_fixture_board_moved "$bc_base/B/BACKLOG.md" '(picked up on feat/x)' '—'
  bc_run "$bc_base/B" claim ROW-MOVED --branch feat/x --board-already-moved
  bc_expect_rc 2 "leg h/links-not-item: Item cell mentions 'feat/x', Links is '—' -> rc 2 (refused)"
  bc_has "leg h/links-not-item: the refusal says the LINKS cell does not name the branch" "does not name branch"
  bc_has "leg h/links-not-item: the refusal prints the Links cell it actually read" "Links = [—]"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-MOVED >/dev/null; then
    bc_fail "leg h/no-push: a Links-refused --board-already-moved claim PUSHED a ref anyway"
  else
    bc_pass "leg h/no-push: the Links refusal precedes the network — nothing was pushed"
  fi
  # h2 — THE LIVENESS ANCHOR. Without it every leg above passes on a flag that always refuses.
  bc_fixture_board_moved "$bc_base/B/BACKLOG.md" '' 'branch `feat/x` · design docs/y.md'
  bc_run "$bc_base/B" claim ROW-MOVED --branch feat/x --board-already-moved
  bc_expect_rc 0 "leg h/links-names-branch: the Links cell names 'feat/x' -> rc 0 (claimed)"
  bc_has "leg h/links-names-branch: the board is explicitly NOT edited" "board NOT edited"

  # ---- leg (i): RE-CLAIMING A ROW YOU ALREADY HOLD IS A RESUME, NOT A COLLISION (R-5) ------------
  # B holds ROW-MOVED on feat/x from h2. The same identity on the same branch must be told so and
  # get rc 0; the same identity on a DIFFERENT branch is a second session and is still rc 3.
  bc_run "$bc_base/B" claim ROW-MOVED --branch feat/x --board-already-moved
  bc_expect_rc 0 "leg i/self-resume: re-claiming your own row on your own branch -> rc 0, not refused"
  bc_has "leg i/self-resume: the verdict says the claim is already yours" "held by you since"
  bc_has "leg i/self-resume: it says plainly that nothing was pushed" "Nothing pushed"
  # ⚠️ THIS LEG GRADES THE LINKS PRECONDITION, NOT THE SELF-CLAIM DISCRIMINATION — reviewer R-9 at
  # fix round 2. It used to be named `leg i/self-other-branch` and was read as the assertion that a
  # different branch under the same identity is refused; it is not. `--board-already-moved` with
  # `--branch feat/other` is refused at the Links-cell precondition ABOVE, before the probe ever
  # runs, which is why its rc is 2 and not 3. The rc and the sentence now agree. The discrimination
  # itself is graded by leg (k) below, which reaches the probe.
  bc_run "$bc_base/B" claim ROW-MOVED --branch feat/other --board-already-moved
  bc_expect_rc 2 "leg i/other-branch-links-precondition: --board-already-moved naming a branch the Links cell does not carry -> rc 2, at the board precondition"
  bc_has "leg i/other-branch-links-precondition: it is the LINKS refusal that fires, not a claim verdict" "does not name branch"
  # R-11 — and the Links match is ANCHORED: a cell naming a DESCENDANT branch (`feat/x-2`) must not
  # satisfy `--branch feat/x`. Under the old substring match this claimed rc 0 against the wrong row.
  bc_fixture_board_moved "$bc_base/B/BACKLOG.md" '' 'branch `feat/x-2` · design docs/y.md'
  bc_run "$bc_base/B" claim ROW-MOVED --branch feat/x --board-already-moved
  bc_expect_rc 2 "leg i/links-prefix: a Links cell naming branch \`feat/x-2\` does NOT satisfy --branch feat/x -> rc 2"
  bc_has "leg i/links-prefix: the refusal names the canonical form it wanted" "in the canonical form"
  bc_run "$bc_base/B" release ROW-MOVED
  bc_expect_rc 0 "leg i/cleanup: the holder releases ROW-MOVED"

  # ---- leg (j): RETIRED S-L5 (TBG-SEAM-CONSUMERS-DERIVED T3, F5) — `claim` no longer resolves a
  # backend to refuse non-md. This used to assert the OPPOSITE (a foreign-backend refusal); it now
  # proves the retirement directly: a project declaring `jira`, with a real BACKLOG.md present and
  # the row sitting in Ready, is accepted exactly like an md-declared project. `--dry-run` so it
  # never mutates the board this fixture needs clean for leg (k).
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  printf '# Fixture project\n\n- **Backlog backend**: Jira (project KIT)\n' > "$bc_base/B/CLAUDE.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b --dry-run
  bc_expect_rc 0 "leg j/backend-retired: a declared jira backend no longer refuses claim -> rc 0 (dry run)"
  bc_hasnt "leg j/backend-retired: no backend-declaration refusal is printed" "declares backlog backend"
  rm -f "$bc_base/B/CLAUDE.md"

  # ---- leg (k): THE SELF-CLAIM DISCRIMINATION, REACHED AT THE PROBE (reviewer R-9) ---------------
  # The self-claim resume has TWO halves — same claimant AND same branch — and until this leg the
  # branch half was unasserted: mutating it to `&& true` left the whole suite green, because the only
  # leg that looked like it graded it (leg i) was refused earlier, by the board precondition. This
  # leg reaches the probe: the row sits in READY on the claimant's own board (so no precondition
  # fires) while the remote already carries THAT SAME IDENTITY's claim from ANOTHER branch. That is a
  # second session belonging to one human, which is precisely the double-claim the mechanism exists
  # to refuse — so it must be rc 3 and the FOREIGN sentence, never the resume.
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 0 "leg k/setup: B claims Ready row ROW-1 on feat/b -> rc 0"
  # Put ROW-1 back in Ready on B's own board: the claim above moved it, and this leg must be graded
  # by the PROBE, not by the Ready precondition. The remote's claim is untouched by this.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b2
  bc_expect_rc 3 "leg k/same-identity-other-branch: the SAME identity claiming from another branch -> rc 3 (ALREADY CLAIMED)"
  bc_has "leg k/same-identity-other-branch: the verdict is the FOREIGN holder sentence" "CLAIMED by"
  bc_has "leg k/same-identity-other-branch: it names the holding BRANCH, which is not this one" "on feat/b"
  bc_hasnt "leg k/same-identity-other-branch: it is NOT reported as a resume" "held by you"
  if awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/`ROW-1`/{f=1} END{exit !f}' "$bc_base/B/BACKLOG.md"; then
    bc_fail "leg k/no-board-edit: the refused cross-branch claim edited the board anyway"
  else
    bc_pass "leg k/no-board-edit: the refused cross-branch claim left the board alone"
  fi
  # …and the LIVENESS anchor for the same site: the same identity on the SAME branch, reached at the
  # same probe, IS the resume. Without this the discrimination above could be an unconditional rc 3.
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 0 "leg k/same-identity-same-branch: the same identity on the holding branch -> rc 0 (resume)"
  bc_has "leg k/same-identity-same-branch: the verdict says the claim is already yours" "held by you since"
  bc_run "$bc_base/B" release ROW-1
  bc_expect_rc 0 "leg k/cleanup: the holder releases ROW-1"

  # ---- leg (l): a claim ref whose CLAIM cannot be read is NOT the same as a MALFORMED one (R-10) --
  # `git show <ref>:CLAIM | head -c N` reports HEAD's status, never git's, so a ref carrying no CLAIM
  # file at all used to reach the fieldless-blob arm and be announced as MALFORMED. Two distinct
  # broken states, one sentence. These two legs are the discriminator: one ref with NO CLAIM, one
  # with a CLAIM that is present but carries no `claimant:`.
  bc_mkclaimref ROW-NOBLOB NOTACLAIM 'this orphan commit carries no CLAIM file at all'
  bc_run "$bc_base/A" check ROW-NOBLOB
  bc_expect_rc 0 "leg l/no-blob: check on a claim ref with no CLAIM file -> rc 0 (the ref IS there)"
  bc_has "leg l/no-blob: the verdict says the CLAIM could not be read" "CLAIM unreadable"
  bc_hasnt "leg l/no-blob: a MISSING blob is never announced as a malformed one" "MALFORMED"
  bc_mkclaimref ROW-BADCLAIM CLAIM 'row: ROW-BADCLAIM'
  bc_run "$bc_base/A" check ROW-BADCLAIM
  bc_expect_rc 0 "leg l/fieldless: check on a CLAIM with no claimant: field -> rc 0"
  bc_has "leg l/fieldless: a PRESENT but fieldless blob IS announced as MALFORMED" "MALFORMED"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-NOBLOB
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-BADCLAIM

  # ---- leg (m): THE SIZE BOUND IS A CONTROL, SO IT GETS A LEG (reviewer R-13) -------------------
  # BC_CLAIM_MAX_BYTES exists because the CLAIM blob is written by whoever holds the ref: an attacker
  # with push rights could otherwise make every reader slurp a multi-megabyte blob into a shell
  # variable. Until this leg the refusal was unlegged — `if false` in front of it left the suite
  # 102/102 green. The fixture's oversize CLAIM carries a WELL-FORMED `claimant:` on its first line,
  # so the only thing that can refuse it is the bound; and because that name would print if the blob
  # were read, the `hasnt` below is the assertion that it was NOT read, not merely that it was
  # complained about.
  bc_mkclaimref ROW-HUGE CLAIM "claimant: OVERSIZE HOLDER <over@size.example>
$(awk 'BEGIN{p="";while(length(p)<5000)p=p "x";print p}')"
  bc_run "$bc_base/A" check ROW-HUGE
  bc_expect_rc 0 "leg m/oversize: check on an oversize CLAIM -> rc 0 (the ref IS there)"
  bc_has "leg m/oversize: the refusal names the byte bound" "past the $BC_CLAIM_MAX_BYTES-byte"
  bc_hasnt "leg m/oversize: the blob was NOT read — no holder is printed from it" "OVERSIZE HOLDER"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-HUGE

  # ---- leg (n): release on an UNREADABLE claim names it, and never prints empty fields (R-12) ----
  # `_holder` is empty when the CLAIM cannot be read, so the non-holder refusal used to read
  # "is held by '', not by you" — an empty pair of quotes standing in for a fact nobody has. Same
  # split as do_claim's: readable -> the holder sentence; unreadable -> a NAMED refusal.
  bc_mkclaimref ROW-UNREADABLE NOTACLAIM 'no CLAIM file here either'
  bc_run "$bc_base/A" release ROW-UNREADABLE
  bc_expect_rc 1 "leg n/unreadable-release: release on an unreadable claim is refused, rc 1"
  bc_has "leg n/unreadable-release: the refusal NAMES the unreadable claim" "unreadable or malformed"
  bc_hasnt "leg n/unreadable-release: no empty-quoted holder is ever printed" "held by ''"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-UNREADABLE

  # ---- leg (o): WIP IS COUNTED AT CLAIM, FROM THE ORIGIN CLAIM REFS (B4-CROSS-SESSION-BUDGET) ----
  # A parallel session's In Progress row lives on ITS branch and is invisible on the local board
  # (the header block above says so), and the local board is agent-writable besides — so a
  # local-board WIP count would fail OPEN against exactly the sessions it bounds. The machine-
  # truthful count is `refs/claims/*` on origin, which this verb already reads. The ceiling is
  # MAX_WIP in .kit/budget.conf, compared by `runaway-guard.sh wip --count <n>` (control-plane,
  # ratified). ⚠️ The count EXCLUDES the row being claimed, so a RESUME of your own claim is never
  # refused by the ceiling your own claim contributes to — legs o3/o4 are that pair.
  bc_run "$bc_base/A" release ROW-2
  bc_expect_rc 0 "leg o/setup: A releases ROW-2 so the WIP count starts from a known state"
  # ⚠️ THE CEILING IS READ FROM THE CONFIG THIS VERB'S GUARD ACTUALLY USES — NEVER HARD-CODED (R1/H4).
  # MAX_WIP is a RATIFIABLY RAISABLE ceiling and this selftest is a required CI step for adopters, so
  # a leg asserting the literal `wip(2/2)` turns a governed raise into a red build: the test would
  # forbid the act it exists to support. The legs below scale to whatever value is declared.
  bc_wipcfg=$(dirname -- "$BC_GUARD")/../.kit/budget.conf
  # ⚠️ THE GUARD'S OWN GRAMMAR (R2/1): `cfg()` tolerates whitespace around `=`, so `MAX_WIP = 3` is a
  # valid ratified ceiling. Parsed with a stricter key this leg silently degraded to N/A — the worst
  # failure a leg has, since it keeps the suite green while measuring nothing.
  bc_maxwip=$(sed -n 's/^[[:space:]]*MAX_WIP[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$bc_wipcfg" 2>/dev/null | head -1)
  case "$bc_maxwip" in ''|*[!0-9]*) bc_maxwip=0 ;; esac
  if [ "$bc_maxwip" -lt 1 ]; then
    bc_pass "leg o/over-wip: N/A — $bc_wipcfg declares no positive MAX_WIP, so there is no ceiling to breach"
  else
  bc_i=1
  while [ "$bc_i" -le "$bc_maxwip" ]; do
    bc_mkclaimref "ROW-W$bc_i" CLAIM "row: ROW-W$bc_i
claimant: Foreign $bc_i <f$bc_i@example.com>
branch: feat/f$bc_i
claimed-at: 2026-09-15T00:00:00Z"
    bc_i=$((bc_i + 1))
  done
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 2 "leg o/over-wip: $bc_maxwip foreign claims on origin at MAX_WIP=$bc_maxwip -> rc 2 (refused)"
  bc_has "leg o/over-wip: the refusal carries the guard's own wip verdict" "wip($bc_maxwip/$bc_maxwip)"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg o/over-wip: a WIP-refused claim PUSHED a ref anyway"
  else
    bc_pass "leg o/over-wip: the WIP refusal precedes the network — nothing was pushed"
  fi
  if awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/`ROW-1`/{f=1} END{exit !f}' "$bc_base/B/BACKLOG.md"; then
    bc_fail "leg o/over-wip: the WIP-refused claim edited the board anyway"
  else
    bc_pass "leg o/over-wip: the WIP-refused claim left the board UNTOUCHED"
  fi
  # o2 — THE LIVENESS ANCHOR: one fewer foreign claim is under the ceiling, so the claim proceeds.
  git --git-dir="$bc_remote_dir" update-ref -d "refs/claims/ROW-W$bc_maxwip"
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b
  bc_expect_rc 0 "leg o/under-wip: $((bc_maxwip - 1)) foreign claim(s) against MAX_WIP=$bc_maxwip -> rc 0, the claim proceeds"
  # o3 — OWN-REF EXCLUSION: B now holds ROW-1, so origin carries exactly MAX_WIP refs (the remaining
  # foreign ones plus ROW-1). Re-claiming ROW-1 is a RESUME, and the row's own ref must not count
  # toward the ceiling it is measured against — without the exclusion this is refused at the ceiling.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/b --dry-run
  bc_expect_rc 0 "leg o/own-ref-excluded: the row's OWN claim ref is excluded from the WIP count -> rc 0"
  bc_hasnt "leg o/own-ref-excluded: the resume is not refused as over-WIP" "wip("
  # o4 — and an UNREACHABLE origin refuses (rc 2) rather than counting zero claims and sailing on.
  bc_run_badremote "$bc_base/B" claim ROW-2 --branch feat/b
  bc_expect_rc 2 "leg o/unreachable: a WIP count against an unreachable origin -> rc 2, never 0 claims"
  bc_has "leg o/unreachable: the refusal names the unreachable remote" "cannot reach"
  bc_run "$bc_base/B" release ROW-1
  bc_expect_rc 0 "leg o/cleanup: B releases ROW-1"
  bc_i=1
  while [ "$bc_i" -le "$bc_maxwip" ]; do
    git --git-dir="$bc_remote_dir" update-ref -d "refs/claims/ROW-W$bc_i" 2>/dev/null || true
    bc_i=$((bc_i + 1))
  done
  fi

  # ---- leg (p): ANY non-zero from the guard REFUSES — including rc 2 (R1/L2) ---------------------
  # `wip` fail-closes on a malformed MAX_WIP, and `claim` must treat that as "do not start a second
  # slice" exactly like rc 1. The guard's config is pointed at a fixture through the SANDBOX DIAL —
  # the same human-vouched route the guard requires of everybody, which is why the fixture has to
  # declare it rather than quietly redirecting the ceiling.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  printf 'MAX_TOKENS=0\nMAX_STEPS=0\nMAX_AGENTS=0\nMAX_WIP=two\n' > "$bc_base/badwip.conf"
  bc_run_wipcfg "$bc_base/B" "$bc_base/badwip.conf" claim ROW-1 --branch feat/b
  bc_expect_rc 2 "leg p/malformed-ceiling: a MALFORMED MAX_WIP -> claim refuses (rc 2), never proceeds"
  bc_has "leg p/malformed-ceiling: the refusal names the work-in-progress ceiling" "work-in-progress ceiling"
  bc_has "leg p/malformed-ceiling: it carries the guard's own fail-closed line" "MAX_WIP not a non-negative integer"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg p/malformed-ceiling: a guard-refused claim PUSHED a ref anyway"
  else
    bc_pass "leg p/malformed-ceiling: nothing was pushed"
  fi
  # …liveness anchor for the same route: a WELL-FORMED fixture ceiling with room still claims.
  printf 'MAX_TOKENS=0\nMAX_STEPS=0\nMAX_AGENTS=0\nMAX_WIP=9\n' > "$bc_base/okwip.conf"
  bc_run_wipcfg "$bc_base/B" "$bc_base/okwip.conf" claim ROW-1 --branch feat/b --dry-run
  bc_expect_rc 0 "leg p/liveness: a well-formed fixture ceiling with room -> rc 0 (the refusal is not unconditional)"

  # ---- leg (q/branch-grammar): THE BRANCH IS A REF NAME AT WRITE **AND** AT READ (B2 D2, sec-2) ---
  # `do_claim` used to write `branch:` unvalidated, and `bc_field` strips control bytes only. A
  # front-door claim with `--branch '--upload-pack=<cmd>'` is a LEGITIMATE claim, and any later verb
  # that hands that value to `git fetch`/`ls-remote`/`gh` as a BARE argument executes it on the next
  # reader's machine — the owner's included. Two faces, both graded here: refused at write, before
  # any network (asserted against the BAD remote, so the grammar's PRECEDENCE is what is measured),
  # and refused at READ, so a claim ref planted by anyone with push rights cannot arm a later verb.
  bc_fixture_board "$bc_base/A/BACKLOG.md"
  for bc_badbr in '--upload-pack=touch /tmp/pwned' '-o' 'feat/..' 'feat/x y' 'feat/x~1'; do
    bc_run_badremote "$bc_base/A" claim ROW-1 --branch "$bc_badbr"
    bc_expect_rc 2 "leg q/branch-grammar: claim --branch '$bc_badbr' -> rc 2"
    bc_has "leg q/branch-grammar: '$bc_badbr' is refused BY GRAMMAR" "is not a valid branch name"
    bc_hasnt "leg q/branch-grammar: '$bc_badbr' never reached the remote" "cannot reach"
  done
  # …the liveness anchor: an ordinary branch name is NOT refused by the same gate.
  bc_run "$bc_base/A" claim ROW-1 --branch feat/ok-1.2 --dry-run
  bc_expect_rc 0 "leg q/branch-grammar: a well-formed branch name is accepted (the refusal is not unconditional)"
  # …and at READ: a planted CLAIM whose `branch:` is an option string is MALFORMED, out loud, for
  # every reader — never parsed into a holder sentence that a later verb would act on.
  bc_mkclaimref ROW-BADBRANCH CLAIM 'row: ROW-BADBRANCH
claimant: Planter <p@example.com>
branch: --upload-pack=touch /tmp/pwned
claimed-at: 2026-09-16T00:00:00Z'
  bc_run "$bc_base/A" check ROW-BADBRANCH
  bc_expect_rc 0 "leg q/branch-grammar: check on a planted bad-branch CLAIM -> rc 0 (the ref IS there)"
  bc_has "leg q/branch-grammar: the planted branch is announced MALFORMED at read" "MALFORMED"
  bc_hasnt "leg q/branch-grammar: the option string never reaches a holder sentence" "upload-pack"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-BADBRANCH

  # ---- leg (q/session-minted): THE SESSION IS MINTED BY `claim`, CARRIED, AND PRINTED (B2 D1) ----
  # `.kit-run/session.id` is the per-worktree declared session token. `claim` mints it when absent;
  # everything else reads it. It is an input to NOTHING that authorizes — it is how `status` and
  # `resume` can say WHICH session holds a row, and the CLAIM file labels it declared.
  bc_mkclone C "Session C" c@example.com
  rm -rf "$bc_base/C/.kit-run"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 0 "leg q/session-minted: a claim from a worktree with no session file -> rc 0"
  bc_sid=$(cat "$bc_base/C/.kit-run/session.id" 2>/dev/null || echo '')
  case "$bc_sid" in
    s-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
      bc_pass "leg q/session-minted: the minted id matches s-<YYYYMMDD>-<8 hex> ($bc_sid)" ;;
    *) bc_fail "leg q/session-minted: minted id is not in the mint grammar; got [$bc_sid]" ;;
  esac
  # mktemp + mv under umask 077 — the file is never world-readable and never written THROUGH a link.
  case "$(ls -l "$bc_base/C/.kit-run/session.id" | cut -c1-10)" in
    -rw-------) bc_pass "leg q/session-minted: the minted file is mode 0600 (umask 077 at the mint)" ;;
    *) bc_fail "leg q/session-minted: minted file is not 0600; got [$(ls -l "$bc_base/C/.kit-run/session.id" | cut -c1-10)]" ;;
  esac
  bc_run "$bc_base/C" check ROW-1
  bc_expect_rc 0 "leg q/session-minted: check on the row C just claimed -> rc 0"
  bc_has "leg q/session-minted: the machine face carries claim-session:" "claim-session: $bc_sid"
  # …and a LEGACY claim, written before this field existed, reads `unknown` — never an empty value
  # dressed up as one, and never a refusal (the field is additive).
  bc_run "$bc_base/C" release ROW-1
  bc_expect_rc 0 "leg q/session-minted: C releases ROW-1"
  bc_mkclaimref ROW-LEGACY CLAIM 'row: ROW-LEGACY
claimant: Old Session <old@example.com>
branch: feat/old
claimed-at: 2026-09-01T00:00:00Z'
  bc_run "$bc_base/C" check ROW-LEGACY
  bc_expect_rc 0 "leg q/session-minted: check on a legacy CLAIM with no session: -> rc 0"
  bc_has "leg q/session-minted: a legacy CLAIM reads claim-session: unknown" "claim-session: unknown"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-LEGACY

  # ---- leg (q/session-hygiene): THE STATE FILE IS A PLANT SURFACE, SO IT GETS THE TALLY'S RULES ---
  # [sec-1, HIGH] Writes under `.kit-run/` are NOT control-plane to the guard, so a planted
  # `.kit-run/session.id -> hooks/pre-push` would turn the next `claim` — the OWNER'S own, from `!` —
  # into a truncating write onto the control plane, and `-> /dev/zero` would hang the read side.
  # So the mint and the read follow `scripts/runaway-guard.sh`'s state-dir hygiene exactly: refuse
  # (rc 2, NAMING the path) unless `.kit-run` is a real non-symlink uid-owned directory and the file
  # is absent or a regular, non-symlink, LINK-COUNT-1, uid-owned file whose content is one line of
  # [A-Za-z0-9._-]{1,64}. Each face gets its own fixture, and each asserts the TARGET IS UNTOUCHED.
  bc_kitrun="$bc_base/C/.kit-run"
  bc_victim="$bc_base/victim.txt"
  # (i) a SYMLINKED session.id — the truncating-write plant
  printf 'DO NOT TRUNCATE ME\n' > "$bc_victim"
  rm -rf "$bc_kitrun"; mkdir -p "$bc_kitrun"; ln -s "$bc_victim" "$bc_kitrun/session.id"
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 2 "leg q/session-hygiene: a SYMLINKED session.id -> rc 2 (refused)"
  bc_has "leg q/session-hygiene: the refusal NAMES the path it refused" ".kit-run/session.id"
  bc_has "leg q/session-hygiene: the refusal says it is a symlink" "symlink"
  if [ "$(cat "$bc_victim")" = "DO NOT TRUNCATE ME" ]; then
    bc_pass "leg q/session-hygiene: the symlink TARGET is untouched (nothing was written through it)"
  else
    bc_fail "leg q/session-hygiene: the symlink target was written through — the plant worked"
  fi
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg q/session-hygiene: a hygiene-refused claim PUSHED a ref anyway"
  else
    bc_pass "leg q/session-hygiene: the hygiene refusal is OFFLINE — nothing was pushed"
  fi
  # (ii) a HARD-LINKED session.id (link count 2) — the same plant without a symlink to spot
  rm -rf "$bc_kitrun"; mkdir -p "$bc_kitrun"
  if ln "$bc_victim" "$bc_kitrun/session.id" 2>/dev/null; then
    bc_run "$bc_base/C" claim ROW-1 --branch feat/c
    bc_expect_rc 2 "leg q/session-hygiene: a HARD-LINKED session.id (link count 2) -> rc 2"
    bc_has "leg q/session-hygiene: the hardlink refusal names the path" ".kit-run/session.id"
    bc_has "leg q/session-hygiene: the hardlink refusal names the link count" "link count"
  else
    bc_fail "leg q/session-hygiene: could not build the hard-link fixture (the leg measured nothing)"
  fi
  # (iii) a SYMLINKED .kit-run directory
  rm -rf "$bc_kitrun"; mkdir -p "$bc_base/elsewhere"; ln -s "$bc_base/elsewhere" "$bc_kitrun"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 2 "leg q/session-hygiene: a SYMLINKED .kit-run directory -> rc 2"
  bc_has "leg q/session-hygiene: the directory refusal names the directory" ".kit-run"
  # (iv) a TWO-LINE file and (v) an OUT-OF-GRAMMAR file — refused, never sanitized into a value
  rm -rf "$bc_kitrun"; mkdir -p "$bc_kitrun"
  printf 's-20260916-deadbeef\nsecond line\n' > "$bc_kitrun/session.id"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 2 "leg q/session-hygiene: a TWO-LINE session.id -> rc 2"
  bc_has "leg q/session-hygiene: the two-line refusal names the path" ".kit-run/session.id"
  printf 'evil; rm -rf /\n' > "$bc_kitrun/session.id"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 2 "leg q/session-hygiene: an OUT-OF-GRAMMAR session.id -> rc 2"
  bc_has "leg q/session-hygiene: the grammar refusal names the path" ".kit-run/session.id"
  bc_hasnt "leg q/session-hygiene: the malformed value is never echoed back as a session" "session: evil"
  # …the liveness anchor: an ADOPTER-WRITTEN well-formed id (the file is the seam — the read grammar
  # is deliberately wider than the mint grammar) is accepted and carried verbatim onto the CLAIM.
  printf 'harness.run_42-B\n' > "$bc_kitrun/session.id"
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 0 "leg q/session-hygiene: a well-formed adopter-written id is accepted -> rc 0"
  bc_run "$bc_base/C" check ROW-1
  bc_has "leg q/session-hygiene: the adopter's own id is carried onto the CLAIM verbatim" "claim-session: harness.run_42-B"
  bc_run "$bc_base/C" release ROW-1
  bc_expect_rc 0 "leg q/session-hygiene: cleanup — C releases ROW-1"

  # ---- leg (r/resume-child): A NEW SESSION ON THE SAME ROW EXTENDS THE CLAIM, UNDER A LEASE ------
  # Same claimant, same branch, DIFFERENT session = a cold resume of a parked slice. The claim ref
  # becomes a small CHAIN: a CHILD claim commit whose parent is the claim that was read, pushed
  # WITHOUT a leading `+` (a child is a fast-forward — the face the mechanism's own header measured,
  # used here for its honest purpose) and under `--force-with-lease=<ref>:<observed>` so it can only
  # ever extend the claim this process actually read [sec-8]. Same session = nothing is pushed at all.
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  rm -rf "$bc_base/C/.kit-run"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 0 "leg r/resume-child: setup — C claims ROW-1 under a freshly minted session"
  bc_sha1=$(git --git-dir="$bc_remote_dir" rev-parse refs/claims/ROW-1)
  bc_sid1=$(cat "$bc_base/C/.kit-run/session.id")
  # same session, same branch -> the pre-existing resume path: NOTHING is pushed.
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 0 "leg r/resume-child: the SAME session re-claiming its own row -> rc 0"
  bc_has "leg r/resume-child: the same-session verdict is the unchanged resume sentence" "held by you since"
  if [ "$(git --git-dir="$bc_remote_dir" rev-parse refs/claims/ROW-1)" = "$bc_sha1" ]; then
    bc_pass "leg r/resume-child: the SAME session pushed NOTHING (the ref is byte-identical)"
  else
    bc_fail "leg r/resume-child: the same session moved the claim ref — a no-op became a write"
  fi
  # a DIFFERENT session, same claimant and branch -> a CHILD commit, and the chain records both.
  printf 's-20260916-cafebabe\n' > "$bc_base/C/.kit-run/session.id"
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 0 "leg r/resume-child: a DIFFERENT session on the same claimant+branch -> rc 0"
  bc_has "leg r/resume-child: the verdict says the claim was RESUMED by a new session" "RESUMED"
  bc_has "leg r/resume-child: the verdict names the session that held it before" "$bc_sid1"
  bc_sha2=$(git --git-dir="$bc_remote_dir" rev-parse refs/claims/ROW-1)
  if [ "$bc_sha2" != "$bc_sha1" ]; then
    bc_pass "leg r/resume-child: the claim ref MOVED to a new commit"
  else
    bc_fail "leg r/resume-child: the claim ref did not move — the resume pushed nothing"
  fi
  if [ "$(git --git-dir="$bc_remote_dir" rev-parse "$bc_sha2^" 2>/dev/null)" = "$bc_sha1" ]; then
    bc_pass "leg r/resume-child: the new claim commit is a CHILD of the one that was read (a chain, not a replacement)"
  else
    bc_fail "leg r/resume-child: the new claim commit is not a child of the observed claim"
  fi
  bc_run "$bc_base/C" check ROW-1
  bc_has "leg r/resume-child: the CLAIM now carries the NEW session" "claim-session: s-20260916-cafebabe"
  if git --git-dir="$bc_remote_dir" show "$bc_sha2:CLAIM" | grep -q '^resumed-at: '; then
    bc_pass "leg r/resume-child: the resumed CLAIM carries a resumed-at: field"
  else
    bc_fail "leg r/resume-child: the resumed CLAIM has no resumed-at: field"
  fi
  # …AND THE REFUSAL HALF. A claim that moved between the read and the push must NOT be replaced.
  # The forge's rejection is the same event in both shapes (a non-fast-forward child, or a lease that
  # no longer holds), so the fixture makes the remote reject the update outright — what the verb owes
  # is a refusal that leaves the existing claim exactly as it found it.
  printf '#!/bin/sh\nexit 1\n' > "$bc_remote_dir/hooks/pre-receive"
  chmod +x "$bc_remote_dir/hooks/pre-receive"
  printf 's-20260916-0badf00d\n' > "$bc_base/C/.kit-run/session.id"
  bc_fixture_board "$bc_base/C/BACKLOG.md"
  bc_run "$bc_base/C" claim ROW-1 --branch feat/c
  bc_expect_rc 2 "leg r/resume-child: a REJECTED resume push -> rc 2 (refused), never a silent 0"
  bc_has "leg r/resume-child: the refusal says the existing claim was left alone" "left untouched"
  if [ "$(git --git-dir="$bc_remote_dir" rev-parse refs/claims/ROW-1)" = "$bc_sha2" ]; then
    bc_pass "leg r/resume-child: the rejected resume replaced NOTHING — the claim is still the one it read"
  else
    bc_fail "leg r/resume-child: a rejected resume changed the claim ref anyway"
  fi
  rm -f "$bc_remote_dir/hooks/pre-receive"
  bc_run "$bc_base/C" release ROW-1
  bc_expect_rc 0 "leg r/resume-child: cleanup — C releases ROW-1"

  # ---- legs (s/*) + (t/force-dial): --stale RELEASES ON PROOF, OR NOT AT ALL (B2 decision 4) -----
  # `release --stale` used to delete any claim on the word "stale". The eight stale refs of
  # 2026-09-15 say what that cost; the risk it carries is the opposite one — deleting a LIVE claim.
  # So it now refuses unless staleness is PROVEN by one of TWO forge-visible facts:
  #   P2 a non-cross-repo PR from that head is MERGED and no PR from it is OPEN · P3 the row sits in
  #   `## Done` on the DEFAULT BRANCH's board.
  # "No commits since" is NOT a proof — a parked slice is silent and alive — and NEITHER IS "the
  # branch is absent from origin" (the old P1, withdrawn at fix round 1: it is the normal state of
  # every in-build slice under one-push-per-PR). Both are printed as evidence and decide nothing.
  # The fixture below gives the bare remote a real default branch carrying a real board, because P3
  # is read off the forge, not off the local tree.
  bc_fixture_board "$bc_base/A/BACKLOG.md"
  ( cd "$bc_base/A" && git add BACKLOG.md >/dev/null 2>&1 \
      && git commit -q -m 'fixture board' >/dev/null 2>&1 \
      && git push -q origin HEAD:refs/heads/main >/dev/null 2>&1 )
  git --git-dir="$bc_remote_dir" symbolic-ref HEAD refs/heads/main
  # a real branch for the claim to point at, so the branch evidence line is PRESENT-by-fact
  ( cd "$bc_base/A" && git push -q origin HEAD:refs/heads/feat/live >/dev/null 2>&1 )

  # (s/stale-refused) — branch present, no MERGED PR, row not Done: REFUSED, and the ref survives.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/live
  bc_expect_rc 0 "leg s/stale-refused: setup — B claims ROW-1 on a branch that EXISTS on origin"
  # a clean slate for the claims-log assertion: leg (c) already exercised the dial on this row.
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims-log/ROW-1 2>/dev/null || true
  bc_run "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-refused: --stale with no proof of staleness -> rc 1 (refused)"
  bc_has "leg s/stale-refused: evidence line 1 — the branch is on origin" "branch on origin: yes"
  bc_has "leg s/stale-refused: evidence line 2 — the PR state is reported" "pr: "
  bc_has "leg s/stale-refused: evidence line 3 — the row's section on the default board" "board:"
  bc_has "leg s/stale-refused: the refusal prints the exact human dial sentence" "KIT_CLAIM_FORCE_RELEASE="
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg s/stale-refused: the unproven --stale deleted NOTHING"
  else
    bc_fail "leg s/stale-refused: the unproven --stale deleted the claim anyway"
  fi
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims-log/ROW-1 >/dev/null 2>&1; then
    bc_fail "leg s/stale-refused: a REFUSED release wrote a claims-log entry (a refusal is not an event)"
  else
    bc_pass "leg s/stale-refused: a refused release writes NO claims-log entry"
  fi

  # (s/stale-p2-merged) — P2 through a STUB gh on PATH. Never the real forge, and the stub is the
  # only way to drive the three shapes the seat's condition [sec-3] cares about:
  #   MERGED + not cross-repo -> a proof · any OPEN PR -> REFUSE (a newer agent-opened-and-closed PR
  #   must not shadow a live one) · CLOSED-unmerged -> NOT a proof (the branch still exists and one
  #   allowed `gh pr close` mints it).
  mkdir -p "$bc_base/ghstub"
  bc_ghstub 'CLOSED false'
  bc_run_gh "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-p2-merged: a CLOSED-unmerged PR is NOT a proof -> rc 1"
  bc_has "leg s/stale-p2-merged: the evidence names the CLOSED state" "pr: CLOSED"
  bc_ghstub 'MERGED false
OPEN false'
  bc_run_gh "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-p2-merged: an OPEN PR on the same head REFUSES even beside a MERGED one"
  bc_has "leg s/stale-p2-merged: the evidence names the OPEN state" "pr: OPEN"
  bc_ghstub 'MERGED true'
  bc_run_gh "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-p2-merged: a CROSS-REPOSITORY MERGED PR is not a proof -> rc 1"
  bc_ghstub 'MERGED false'
  bc_run_gh "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 0 "leg s/stale-p2-merged: a same-repo MERGED PR with no OPEN sibling IS a proof -> rc 0"
  # ⚠️ AND THE QUERY NAMES THE REPOSITORY (fix round 1, L7). `gh pr list` without `--repo` resolves
  # from the CWD's own git remotes, which is NOT necessarily `$BOARD_CLAIM_REMOTE` — so a claim read
  # against one remote could be "proved" stale by a MERGED PR in a DIFFERENT repository (a fork, or
  # whatever `origin` happens to be in the directory the verb was run from). The repo is now derived
  # from the remote URL this verb is actually talking to. The stub records its argv, so this asserts
  # the flag REACHED gh rather than that the code contains it.
  case "$(cat "$bc_base/ghstub/argv" 2>/dev/null || echo '')" in
    *"--repo fixture-owner/fixture-repo"*) bc_pass "leg s/stale-p2-merged: the PR query passes --repo with the OWNER/REPO derived from the remote URL" ;;
    *) bc_fail "leg s/stale-p2-merged: gh pr list was called with NO --repo; argv=[$(cat "$bc_base/ghstub/argv" 2>/dev/null)]" ;;
  esac
  bc_has "leg s/stale-p2-merged: the release names the proof it acted on" "proof P2"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg s/stale-p2-merged: the proven release did not delete the claim"
  else
    bc_pass "leg s/stale-p2-merged: the proven release deleted the claim ref"
  fi
  bc_logtxt=$(git --git-dir="$bc_remote_dir" show refs/claims-log/ROW-1:LOG 2>/dev/null || echo '')
  case "$bc_logtxt" in
    *"proof: P2"*) bc_pass "leg s/stale-p2-merged: the claims-log entry names the proof" ;;
    *) bc_fail "leg s/stale-p2-merged: no claims-log entry naming P2; got [$bc_logtxt]" ;;
  esac
  case "$bc_logtxt" in
    *"released-by: Session A <a@example.com>"*) bc_pass "leg s/stale-p2-merged: the log entry names WHO released it" ;;
    *) bc_fail "leg s/stale-p2-merged: the log entry does not name the releasing committer; got [$bc_logtxt]" ;;
  esac

  # (s/stale-branch-absent-not-proof) — ⚠️ THE LEG THAT CHANGED SIDES AT FIX ROUND 1 (H2). It used
  # to be `s/stale-p1-branch-gone` and asserted that an absent branch RELEASES. Live acceptance
  # falsified that: under `ONE-PUSH-PER-PR` a slice pushes ONCE, at the end, so from `claim` until
  # that push the branch is absent from origin for every healthy in-build slice — and `status` duly
  # rated THIS slice's own live claim `STALE-PROVABLE (P1)` while the builder was working on it.
  # An "evidence line that is true of the healthy case" is not a proof. P1 is demoted to evidence;
  # the proofs are P2 and P3 only, and a dead session whose work never left the machine is the human
  # dial's case, by design rather than by accident.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/vanished
  bc_expect_rc 0 "leg s/stale-branch-absent-not-proof: setup — B claims on a branch origin has never seen"
  bc_run "$bc_base/A" release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-branch-absent-not-proof: an absent branch is NOT a proof -> rc 1 (refused)"
  bc_has "leg s/stale-branch-absent-not-proof: the evidence line still reports the branch" "branch on origin: no"
  bc_has "leg s/stale-branch-absent-not-proof: …and says in words that it is not a proof" "not a proof"
  bc_hasnt "leg s/stale-branch-absent-not-proof: no P1 proof is ever claimed" "proof P1"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg s/stale-branch-absent-not-proof: the claim ref is INTACT — a mid-build slice is not released"
  else
    bc_fail "leg s/stale-branch-absent-not-proof: the claim was released on an absent branch alone"
  fi
  # …the dial is the route out, and its entry CHAINS onto the P2 entry from the leg above.
  bc_run_force "$bc_base/A" 'holder machine confirmed gone' release ROW-1 --stale
  bc_expect_rc 0 "leg s/stale-branch-absent-not-proof: the dial releases it -> rc 0"
  if [ -n "$(git --git-dir="$bc_remote_dir" rev-parse -q --verify 'refs/claims-log/ROW-1^' 2>/dev/null)" ]; then
    bc_pass "leg s/stale-branch-absent-not-proof: the second claims-log entry is a CHILD of the first (a chain, not a replacement)"
  else
    bc_fail "leg s/stale-branch-absent-not-proof: the claims-log entry replaced the previous one instead of extending it"
  fi

  # (s/stale-p3-row-done) — the row sits in `## Done` on the DEFAULT BRANCH's board. An agent cannot
  # push to that branch nor change which branch is default, so a Done row reaches it only through a
  # merged, approved PR — which is why every `land`/`actuate` release is P3-provable by construction.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-DONE --branch feat/live --board-already-moved
  bc_expect_rc 2 "leg s/stale-p3-row-done: (a Done row cannot be claimed through the front door)"
  bc_mkclaimref ROW-DONE CLAIM "row: ROW-DONE
claimant: Gone Session <gone@example.com>
branch: feat/live
claimed-at: 2026-09-01T00:00:00Z
session: s-20260901-11112222 (declared)"
  bc_run "$bc_base/A" release ROW-DONE --stale
  bc_expect_rc 0 "leg s/stale-p3-row-done: a row in ## Done on the default board IS a proof -> rc 0"
  bc_has "leg s/stale-p3-row-done: the release names P3" "proof P3"
  bc_has "leg s/stale-p3-row-done: the evidence names the row's section on the default board" "board: Done"
  case "$(git --git-dir="$bc_remote_dir" show refs/claims-log/ROW-DONE:LOG 2>/dev/null || echo '')" in
    *"proof: P3"*) bc_pass "leg s/stale-p3-row-done: the claims-log entry names P3" ;;
    *) bc_fail "leg s/stale-p3-row-done: no claims-log entry naming P3" ;;
  esac

  # (s/stale-delete-failed) — ⚠️ A FAILED DELETE MUST NOT LEAVE A LOG ENTRY SAYING IT SUCCEEDED
  # (fix round 1, M3). The record is pushed BEFORE the delete, on purpose — a release that leaves no
  # trace is the thing the record exists to prevent — but that ordering means a delete which then
  # FAILS leaves `refs/claims-log/<ROW>` asserting a release that never happened. This is not
  # theoretical: `shim-coverage.sh` case 5 MEASURES the delete being refused under `install-shims`
  # (the force-push rule), so the first build produced exactly that false record on a real run. The
  # cure is a compensating entry, because the log is append-only by design: `<proof>-FAILED`, with
  # `released-sha: (not deleted)`. The fixture rejects pushes to `refs/claims/*` ONLY, so the log
  # push still lands and the leg measures the delete, not the log.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/live
  bc_expect_rc 0 "leg s/stale-delete-failed: setup — B holds ROW-1 on a branch that is on origin"
  printf '#!/bin/sh\nwhile read -r o n r; do case "$r" in refs/claims/*) exit 1 ;; esac; done\nexit 0\n' \
    > "$bc_remote_dir/hooks/pre-receive"
  chmod +x "$bc_remote_dir/hooks/pre-receive"
  bc_run_force "$bc_base/A" 'holder is gone, delete will fail' release ROW-1 --stale
  bc_expect_rc 1 "leg s/stale-delete-failed: a delete the forge refuses -> rc 1, never a silent 0"
  bc_has "leg s/stale-delete-failed: the failure says a record was ALREADY written" "record was already written"
  bc_logtxt=$(git --git-dir="$bc_remote_dir" show refs/claims-log/ROW-1:LOG 2>/dev/null || echo '')
  case "$bc_logtxt" in
    *"proof: FORCED-FAILED"*) bc_pass "leg s/stale-delete-failed: the log's LAST entry records the FAILURE, not a release" ;;
    *) bc_fail "leg s/stale-delete-failed: the log still claims a successful release; got [$bc_logtxt]" ;;
  esac
  case "$bc_logtxt" in
    *"released-sha: (not deleted)"*) bc_pass "leg s/stale-delete-failed: …and says plainly that nothing was deleted" ;;
    *) bc_fail "leg s/stale-delete-failed: the compensating entry does not say the ref survived; got [$bc_logtxt]" ;;
  esac
  rm -f "$bc_remote_dir/hooks/pre-receive"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg s/stale-delete-failed: the claim ref really did survive (the leg measured a real failure)"
  else
    bc_fail "leg s/stale-delete-failed: the ref is gone — the fixture did not refuse the delete"
  fi
  bc_run_force "$bc_base/A" 'fixture teardown after the failed delete' release ROW-1 --stale
  bc_expect_rc 0 "leg s/stale-delete-failed: cleanup — the same release succeeds once the forge allows it"

  # (s/stale-unreachable) — a remote this process cannot read is rc 2. Nothing deleted, nothing
  # logged: a proof nobody could look up is not a proof, and neither is its absence.
  bc_run_badremote "$bc_base/A" release ROW-2 --stale
  bc_expect_rc 2 "leg s/stale-unreachable: --stale against an unreachable remote -> rc 2"
  bc_has "leg s/stale-unreachable: the refusal names the unreachable remote" "cannot reach"

  # (s/wip-glob-excludes-log) — B4 counts WIP from `refs/claims/*`. A claims-log entry must NOT
  # count toward that ceiling, or every released row would keep consuming a slot forever.
  bc_globn=$(git ls-remote "$bc_remote_dir" 'refs/claims/*' 2>/dev/null | grep -c 'refs/claims-log/' || true)
  if [ "$bc_globn" = 0 ]; then
    bc_pass "leg s/wip-glob-excludes-log: the glob \`refs/claims/*\` matches NO refs/claims-log/* ref"
  else
    bc_fail "leg s/wip-glob-excludes-log: \`refs/claims/*\` matched $bc_globn claims-log refs — released rows would consume WIP forever"
  fi
  if [ -n "$(git ls-remote "$bc_remote_dir" 'refs/claims-log/*' 2>/dev/null)" ]; then
    bc_pass "leg s/wip-glob-excludes-log: (the fixture really does carry claims-log refs, so the check above measured something)"
  else
    bc_fail "leg s/wip-glob-excludes-log: no claims-log refs exist — the glob assertion was vacuous"
  fi

  # (t/force-dial) — the human dial. The in-line `KIT_CLAIM_FORCE_RELEASE=` prefix over the in-tree
  # script is DENIED to an agent under the guard (the unvetted-prefix rule); `export` as its own
  # call, a copied script and a `make` wrapper are MEASURED-UNCOVERED and pinned as such in
  # conformance/agent-autonomy.sh. Because the terminal banner is therefore not the control, every
  # forced release is made loud somewhere durable: a FORCED claims-log entry carrying the reason.
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/live
  bc_expect_rc 0 "leg t/force-dial: setup — B holds a LIVE, unprovably-stale claim"
  bc_run_force "$bc_base/A" short release ROW-1 --stale
  bc_expect_rc 2 "leg t/force-dial: a reason under 10 characters -> rc 2 (refused)"
  bc_has "leg t/force-dial: the refusal says why the reason was rejected" "at least 10 characters"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg t/force-dial: the short-reason refusal deleted nothing"
  else
    bc_fail "leg t/force-dial: a refused forced release deleted the claim anyway"
  fi
  bc_run_force "$bc_base/A" 'holder confirmed gone by the owner' release ROW-1 --stale
  bc_expect_rc 0 "leg t/force-dial: a reason of 10+ characters releases -> rc 0"
  bc_has "leg t/force-dial: the forced release prints a BANNER, not a quiet ok" "FORCED"
  bc_logtxt=$(git --git-dir="$bc_remote_dir" show refs/claims-log/ROW-1:LOG 2>/dev/null || echo '')
  case "$bc_logtxt" in
    *"proof: FORCED"*) bc_pass "leg t/force-dial: the claims-log entry records the release as FORCED" ;;
    *) bc_fail "leg t/force-dial: the forced release left no FORCED log entry; got [$bc_logtxt]" ;;
  esac
  case "$bc_logtxt" in
    *"reason: holder confirmed gone by the owner"*) bc_pass "leg t/force-dial: the log entry carries the human's REASON verbatim" ;;
    *) bc_fail "leg t/force-dial: the log entry lost the reason; got [$bc_logtxt]" ;;
  esac

  # ---- leg (u/status): WHO HOLDS WHAT, RIGHT NOW, WITH EVIDENCE (B2 decision 3) ------------------
  # `check --all` is the terse view and is unchanged. `status` is the one that answers the question a
  # conductor actually asks at a cold start: for every claim on origin, WHO holds it, which SESSIONS
  # have held it, and whether anything on the forge says it is dead. Every fact names its source or
  # reads `unknown`; the reading is LIVE unless a proof from decision 4 fires.
  bc_run "$bc_base/A" status
  bc_expect_rc 1 "leg u/status: status with NO claims on origin -> rc 1, never a silent 0"
  bc_has "leg u/status: the empty verdict says so plainly" "no claims"
  bc_fixture_board "$bc_base/B/BACKLOG.md"
  bc_run "$bc_base/B" claim ROW-1 --branch feat/live
  bc_expect_rc 0 "leg u/status: setup — B holds ROW-1 on a branch that exists on origin"
  bc_run "$bc_base/B" status
  bc_expect_rc 0 "leg u/status: status with a live claim -> rc 0"
  bc_has "leg u/status: the block names the row" "ROW-1"
  bc_has "leg u/status: the block names the holder" "Session B <b@example.com>"
  bc_has "leg u/status: the block names the branch" "feat/live"
  bc_has "leg u/status: the block carries the branch evidence line" "branch on origin: yes"
  bc_has "leg u/status: the block carries the pr evidence line" "pr:"
  bc_has "leg u/status: the block carries the board evidence line" "board:"
  bc_has "leg u/status: an unprovable claim READS AS LIVE" "reading:       LIVE"
  bc_has "leg u/status: the block names the session chain" "session chain:"
  # …a STALE-PROVABLE claim reads as such AND names the proof — the discrimination, not a constant.
  # ⚠️ THE FIXTURE IS P3, NOT P1, SINCE FIX ROUND 1 (H2): "branch absent from origin" is true of
  # every healthy mid-build slice under ONE-PUSH-PER-PR, so it can no longer produce this reading.
  bc_mkclaimref ROW-DONE CLAIM "row: ROW-DONE
claimant: Gone Session <gone@example.com>
branch: feat/live
claimed-at: 2026-09-01T00:00:00Z
session: s-20260901-33334444 (declared)"
  bc_run "$bc_base/B" status
  bc_has "leg u/status: a claim whose ROW IS DONE on the default board reads STALE-PROVABLE, naming the proof" "reading:       STALE-PROVABLE (P3)"
  # …and the branch-absent claim reads LIVE, WITH the reason, and offers NO release instruction:
  # naming `--stale` beside a mid-build slice is how a conductor gets talked into deleting live work.
  bc_mkclaimref ROW-2 CLAIM "row: ROW-2
claimant: Mid Build <mid@example.com>
branch: feat/vanished
claimed-at: 2026-09-01T00:00:00Z
session: s-20260901-55556666 (declared)"
  bc_run "$bc_base/B" status
  bc_has "leg u/status: a branch-absent claim reads LIVE, naming why" "branch not on origin"
  bc_hasnt "leg u/status: a branch-absent claim is NEVER rated stale" "STALE-PROVABLE (P1)"
  if printf '%s\n' "$bc_out" | awk '/`ROW-2`/{f=1} f && /release ROW-2 --stale/{found=1} /`ROW-DONE`/{f=0} END{exit !found}'; then
    bc_fail "leg u/status: the branch-absent block printed a --stale instruction beside a LIVE claim"
  else
    bc_pass "leg u/status: no release instruction is printed for a branch-absent (mid-build) claim"
  fi
  # …a LEGACY claim (no session: field) renders `unknown`, never an empty value dressed as a fact.
  bc_mkclaimref ROW-LEGACY2 CLAIM 'row: ROW-LEGACY2
claimant: Old Session <old@example.com>
branch: feat/vanished
claimed-at: 2026-09-01T00:00:00Z'
  bc_run "$bc_base/B" status
  bc_has "leg u/status: a legacy CLAIM with no session: renders unknown" "session chain: unknown"
  # …the last claims-log entry for a row is printed beside it (the durable trace of decision 4).
  bc_has "leg u/status: the last claims-log entry is printed for a row that has one" "last release:"
  # …AND THE CHAIN WALK IS BOUNDED. A claim ref is an unprotected ref anyone with push rights can
  # extend, so an unbounded walk is a denial-of-service on the one verb a conductor runs at a cold
  # start. The fixture builds a 40-deep chain by plumbing; `status` must read at most 32 of it.
  bc_deepsha=''; bc_deep1=''
  bc_i=1
  while [ "$bc_i" -le 40 ]; do
    bc_deepsha=$(bc_mkchainlink ROW-DEEP "$bc_i" "$bc_deepsha")
    [ "$bc_i" = 1 ] && bc_deep1=$bc_deepsha
    bc_i=$((bc_i + 1))
  done
  ( cd "$bc_base/A" && git push -q origin "$bc_deepsha:refs/claims/ROW-DEEP" )
  bc_run "$bc_base/B" status
  bc_chaincount=$(printf '%s\n' "$bc_out" | grep 'session chain:' | grep -c 's-19700101-00000001' || true)
  if [ "$bc_chaincount" = 0 ]; then
    bc_pass "leg u/status: the chain walk is BOUNDED — the 40th-oldest session is not in the rendering"
  else
    bc_fail "leg u/status: the chain walk reached a 40-deep claim's oldest link (unbounded)"
  fi
  bc_has "leg u/status: …and the bounded walk still renders the NEWEST session of that chain" "s-19700101-00000040"
  # …AND THE *FETCH* IS BOUNDED TOO, not just the walk (fix round 1, M4). Bounding `log -n 32` while
  # fetching the whole chain moves the cost rather than removing it: the objects still cross the
  # network and land in the caller's odb, so an attacker with push rights makes the cold-start verb
  # download an arbitrarily long history to print 32 lines. The fetch now carries
  # `--depth=$BC_CHAIN_MAX`, and this asserts it where it shows — the 40th-oldest OBJECT must not be
  # in the clone at all after a full `status`.
  # ⚠️ NON-VACUITY FIRST, AND IT CAUGHT A REAL BUG (fix round 1, M4). The bound-assertion below
  # PASSED against the unfixed code — for the wrong reason. MEASURED: `bc_read_claim` fetches the
  # claim `--depth=1`, which marks the ref SHALLOW in the caller's clone, and a later fetch WITHOUT
  # `--depth` does NOT deepen a shallow ref. So the chain walk saw exactly ONE commit no matter how
  # long the chain was: `status` rendered a single session and called it the chain. `--depth=32`
  # both DEEPENS past the shallow boundary and bounds the transfer. This leg asserts the chain
  # really does render more than its tip, so the bound can never again be satisfied by a walk that
  # fetches nothing.
  bc_chainout=$bc_out
  bc_chainn=$(printf '%s\n' "$bc_chainout" | grep 'session chain:' | grep -c 's-19700101-' || true)
  if [ "$bc_chainn" -ge 1 ]; then
    bc_pass "leg u/status: the chain walk really reaches BEYOND the tip (the bound is not vacuous)"
  else
    bc_fail "leg u/status: the rendered chain carries no chained session at all — the walk fetched nothing"
  fi
  bc_has "leg u/status: …and it renders a session from the MIDDLE of the chain, not only its head" "s-19700101-00000039"
  if git -C "$bc_base/B" cat-file -e "$bc_deep1" 2>/dev/null; then
    bc_fail "leg u/status: the whole 40-deep chain was FETCHED (the oldest object is in the clone) — the walk is bounded, the fetch is not"
  else
    bc_pass "leg u/status: the fetch is BOUNDED — the 40th-oldest claim object never reached the clone"
  fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-DEEP
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-LEGACY2
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-2
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-DONE
  bc_run "$bc_base/B" release ROW-1
  bc_expect_rc 0 "leg u/status: cleanup — B releases ROW-1"
  bc_run_badremote "$bc_base/B" status
  bc_expect_rc 2 "leg u/status: status against an unreachable remote -> rc 2, never 'no claims'"

  # ---- leg (v): BOARD-PIPE-ESCAPE T5 — the WRITE path preserves cell bytes byte-for-byte ---------
  # C1 (§5/§6.3 of the design): `bc_new_row`/the compose-write `awk` used to pass cell-derived text
  # through `awk -v`, which processes ITS OWN escape grammar on the assigned value — a source `\|`
  # is written back as a raw `|` (platform-dependently). A Ready row's Item cell carrying an escaped
  # pipe therefore came out of `claim` with an EXTRA column, corrupting the board and misaligning
  # every later column-by-name read (including the presence gate's Links read). This leg claims three
  # Ready rows whose Item cells carry `\|`, `\\|` and `\\\|`, and asserts the In-Progress Item cell is
  # BYTE-EQUAL to the original and the written row's column count matches the header's.
  bc_vboard() {
    cat > "$1" <<'V_BOARD_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-V1` — has a\|b escaped pipe | because | it is claimed | S | low | feature | agent | — | ok |
| `ROW-V2` — has a\\|b doubled backslash | because | it is claimed | S | low | feature | agent | — | ok |
| `ROW-V3` — has a\\\|b tripled backslash | because | it is claimed | S | low | feature | agent | — | ok |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
V_BOARD_EOF
  }
  bc_mkclone V "Session V" v@example.com
  bc_vboard "$bc_base/V/BACKLOG.md"
  for bc_vrow in ROW-V1 ROW-V2 ROW-V3; do
    bc_vrline=$(bc_row_line "$bc_base/V/BACKLOG.md" Ready "$bc_vrow")
    bc_vrawrow=$(awk -v n="$bc_vrline" 'NR==n' "$bc_base/V/BACKLOG.md")
    bc_vbefore=$(bc_cell "$bc_vrawrow" 1)
    # the reference column count is the IN PROGRESS header's (the table the row is written INTO —
    # `bc_new_row` composes by that header's own columns), not the Ready table's.
    bc_vipbounds=$(bc_section_bounds "$bc_base/V/BACKLOG.md" "In Progress")
    bc_vhdrline=${bc_vipbounds% *}
    bc_vhdrtxt=$(awk -v n="$bc_vhdrline" 'NR==n' "$bc_base/V/BACKLOG.md")
    bc_vhdrn=$(bc_v_ncols "$bc_vhdrtxt")
    bc_run "$bc_base/V" claim "$bc_vrow" --branch "feat/$bc_vrow"
    bc_vip_line=$(bc_row_line "$bc_base/V/BACKLOG.md" "In Progress" "$bc_vrow")
    bc_vip_raw=$(awk -v n="$bc_vip_line" 'NR==n' "$bc_base/V/BACKLOG.md")
    bc_vafter=$(bc_cell "$bc_vip_raw" 1)
    bc_vafter_n=$(bc_v_ncols "$bc_vip_raw")
    if [ "$bc_vbefore" = "$bc_vafter" ]; then
      bc_pass "leg v/$bc_vrow: the In-Progress Item cell is BYTE-EQUAL to the original Ready Item cell"
    else
      bc_fail "leg v/$bc_vrow: byte mismatch — before=[$bc_vbefore] after=[$bc_vafter]"
    fi
    if [ "$bc_vafter_n" = "$bc_vhdrn" ]; then
      bc_pass "leg v/$bc_vrow: the written In-Progress row's column count equals the header's ($bc_vhdrn)"
    else
      bc_fail "leg v/$bc_vrow: the written row has $bc_vafter_n columns, not the header's $bc_vhdrn — row=[$bc_vip_raw]"
    fi
    # release immediately — MAX_WIP is 2, and three rows are claimed on the SAME clone in this loop.
    bc_run "$bc_base/V" release "$bc_vrow"
  done

  # ---- legs (w)-(z2): claim-ref / release-ref (T4, §6a S-5) --------------------------------------
  # bc_mk_race_script <out-file> <ref> — writes a small script that, when run, pushes a CHILD commit
  # onto <ref> (a genuine fast-forward, no lease needed) using clone R's own git. Used to force a
  # REAL lease mismatch between claim-ref's/release-ref's own push and its later compensating
  # delete — a stand-in for a real concurrent update landing in that narrow window, not a simulation
  # of the lease check itself (the delete below is the SAME --force-with-lease call the verb makes).
  bc_mk_race_script() {
    cat > "$1" <<RACE_EOF
#!/bin/sh
set -e
git -C "$bc_base/R" fetch -q "$bc_remote_dir" "$2:refs/kit/race-parent" || exit 1
_zp=\$(git -C "$bc_base/R" rev-parse refs/kit/race-parent)
_zt=\$(git -C "$bc_base/R" mktree </dev/null)
_zc=\$(printf 'racing child\n' | git -C "$bc_base/R" commit-tree "\$_zt" -p "\$_zp")
git -C "$bc_base/R" push -q "$bc_remote_dir" "\$_zc:$2"
git -C "$bc_base/R" update-ref -d refs/kit/race-parent >/dev/null 2>&1 || true
RACE_EOF
  }

  bc_mkclone R "Session R" r@example.com

  # leg (w): the basics — claim-ref never touches a board; the ref is real; a second claimant is
  # refused (no self-resume discrimination); the holder's own release-ref deletes the ref.
  bc_run "$bc_base/R" claim-ref ROW-CR1 --branch feat/cr1
  bc_expect_rc 0 "leg w/claim-ref: claim-ref on a fresh row -> rc 0"
  bc_has "leg w/claim-ref: the OK line names the ref" "refs/claims/ROW-CR1"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR1 >/dev/null; then
    bc_pass "leg w/claim-ref: refs/claims/ROW-CR1 EXISTS on the bare remote (a real push)"
  else
    bc_fail "leg w/claim-ref: refs/claims/ROW-CR1 absent from the remote after a claimed rc 0"
  fi
  if awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/ROW-CR1/{f=1} END{exit !f}' "$bc_base/R/BACKLOG.md"; then
    bc_fail "leg w/no-board: claim-ref edited the board — it must never read or write one"
  else
    bc_pass "leg w/no-board: claim-ref never touches a board"
  fi
  bc_run "$bc_base/R" claim-ref ROW-CR1 --branch feat/other
  bc_expect_rc 3 "leg w/second-claimant: claim-ref on an already-claimed row -> rc 3"
  bc_has "leg w/second-claimant: the refusal names the holder" "Session R <r@example.com>"
  bc_run "$bc_base/R" release-ref ROW-CR1
  bc_expect_rc 0 "leg w/release-ref: the holder releases -> rc 0"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR1 >/dev/null; then
    bc_fail "leg w/release-ref-deleted: refs/claims/ROW-CR1 survived release-ref"
  else
    bc_pass "leg w/release-ref-deleted: refs/claims/ROW-CR1 is GONE from the remote"
  fi

  # leg (x): release-ref's holder check and its narrower (P2-only) --stale proof set + the human dial.
  bc_run "$bc_base/R" claim-ref ROW-CR2 --branch feat/cr2
  bc_expect_rc 0 "leg x/setup: R claims ROW-CR2 via claim-ref"
  bc_mkclone S "Session S" s@example.com
  bc_run "$bc_base/S" release-ref ROW-CR2
  bc_expect_rc 1 "leg x/non-holder: S releases R's ref without --stale -> rc 1"
  bc_has "leg x/non-holder: the refusal names the holder" "Session R <r@example.com>"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR2 >/dev/null; then
    bc_pass "leg x/non-holder-noop: the refused release-ref did NOT delete the ref"
  else
    bc_fail "leg x/non-holder-noop: the refused release-ref deleted the ref anyway"
  fi
  bc_run "$bc_base/S" release-ref ROW-CR2 --stale
  bc_expect_rc 1 "leg x/stale-no-proof: no P2 proof and no force -> rc 1 (the ref-only proof set is P2 only)"
  bc_run_force "$bc_base/S" 'fixture teardown for claim-ref legs' release-ref ROW-CR2 --stale
  bc_expect_rc 0 "leg x/forced: the human dial releases the same ref -> rc 0"
  bc_has "leg x/forced: the forced release names the holder it removed" "Session R <r@example.com>"

  # leg (y): claim-ref --then, both directions — a succeeding step leaves the claim; a failing step
  # is COMPENSATED (the just-pushed ref is deleted) and the verb exits non-zero.
  bc_run "$bc_base/R" claim-ref ROW-CR3 --branch feat/cr3 --then "true"
  bc_expect_rc 0 "leg y/then-ok: claim-ref --then a succeeding step -> rc 0"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR3 >/dev/null; then
    bc_pass "leg y/then-ok: the ref survives a successful --then step"
  else
    bc_fail "leg y/then-ok: the ref vanished despite --then succeeding"
  fi
  bc_run "$bc_base/R" release-ref ROW-CR3
  bc_expect_rc 0 "leg y/then-ok-cleanup: release the row"
  bc_run "$bc_base/R" claim-ref ROW-CR4 --branch feat/cr4 --then "false"
  bc_expect_rc 1 "leg y/then-fail: claim-ref --then a FAILING step -> rc 1 (compensated)"
  bc_has "leg y/then-fail: the output says it compensated" "compensated"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR4 >/dev/null; then
    bc_fail "leg y/then-fail: the ref SURVIVED a failed --then step — compensation did not run"
  else
    bc_pass "leg y/then-fail: the ref was deleted (compensated) after --then failed"
  fi

  # leg (z): a FAILED COMPENSATION on claim-ref — the --then step (which also fails, forcing
  # compensation) first races a REAL child commit onto the same ref, so the lease claim-ref captured
  # from its OWN push no longer matches by the time it tries to delete. The compensating delete must
  # then fail loudly, name release-ref as the recovery verb, and leave the (now-raced) ref in place —
  # never silently drop the caller's problem.
  bc_mk_race_script "$bc_base/z-race.sh" refs/claims/ROW-CR5
  bc_run "$bc_base/R" claim-ref ROW-CR5 --branch feat/cr5 --then "sh $bc_base/z-race.sh && exit 1"
  bc_expect_rc 1 "leg z/failed-compensation: --then fails after racing the ref -> rc 1"
  bc_has "leg z/failed-compensation: the output NAMES the recovery verb" "release-ref ROW-CR5"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR5 >/dev/null; then
    bc_pass "leg z/failed-compensation: the ref (now the racing child) is STILL there — the compensation really failed"
  else
    bc_fail "leg z/failed-compensation: the ref vanished despite the compensating delete supposedly failing"
  fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-CR5 >/dev/null 2>&1 || true

  # leg (z2): a FAILED COMPENSATION on release-ref — the reverse shape. `--then` (standing in for the
  # caller's tracker-side release) SUCCEEDS, but the ref it races out from under release-ref means the
  # compensating delete (the actual ref release) then fails; release-ref must exit non-zero naming
  # itself as the recovery verb, and the ref must SURVIVE.
  bc_run "$bc_base/R" claim-ref ROW-CR6 --branch feat/cr6
  bc_expect_rc 0 "leg z2/setup: claim ROW-CR6 via claim-ref"
  bc_mk_race_script "$bc_base/z2-race.sh" refs/claims/ROW-CR6
  bc_run "$bc_base/R" release-ref ROW-CR6 --then "sh $bc_base/z2-race.sh"
  bc_expect_rc 1 "leg z2/failed-compensation: --then succeeds but the delete then fails -> rc 1"
  bc_has "leg z2/failed-compensation: the output NAMES release-ref as the recovery verb" "release-ref ROW-CR6"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR6 >/dev/null; then
    bc_pass "leg z2/failed-compensation: the ref (now the racing child) SURVIVES — nothing silently dropped"
  else
    bc_fail "leg z2/failed-compensation: the ref vanished despite the delete supposedly failing"
  fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/ROW-CR6 >/dev/null 2>&1 || true

  # leg (z3), M-2 (security fix round): `release-ref --stale --then false`, forced. Before the fix the
  # release record was written BEFORE `--then` ran, so a `--then` failure still left
  # `refs/claims-log/ROW-CR7` asserting a release that never happened, with no `-FAILED` compensation
  # (there was nothing TO compensate — the log write itself was the premature act). Now: the ref
  # SURVIVES (R still holds it) and the log carries NO entry at all for this row.
  bc_run "$bc_base/R" claim-ref ROW-CR7 --branch feat/cr7
  bc_expect_rc 0 "leg z3/setup: R claims ROW-CR7 via claim-ref"
  bc_run_force "$bc_base/S" 'fixture leg z3 — proving the log no longer precedes a failing --then' release-ref ROW-CR7 --stale --then false
  bc_expect_rc 1 "leg z3/then-fails-before-log: release-ref --stale --then false, forced -> rc 1"
  bc_has "leg z3/then-fails-before-log: the refusal says nothing was logged" "nothing was logged"
  if git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-CR7 >/dev/null; then
    bc_pass "leg z3/then-fails-before-log: the ref SURVIVES — release-ref never reached the delete"
  else
    bc_fail "leg z3/then-fails-before-log: the ref vanished despite --then having failed"
  fi
  _z3log=$(
    _ll_gd2=$(bc_iso_dir) || true
    if [ -n "${_ll_gd2:-}" ] && git -C "$_ll_gd2" fetch --no-tags --depth=1 "$bc_remote_dir" "$BC_LOG_NS/ROW-CR7:refs/scratch" >/dev/null 2>&1; then
      git -C "$_ll_gd2" show refs/scratch:LOG 2>/dev/null
    fi
    [ -n "${_ll_gd2:-}" ] && rm -rf "$_ll_gd2"
  )
  if [ -z "$_z3log" ]; then
    bc_pass "leg z3/then-fails-before-log: refs/claims-log/ROW-CR7 carries NO entry (M-2 — the log never preceded the failing --then)"
  else
    bc_fail "leg z3/then-fails-before-log: a log entry exists for ROW-CR7 despite --then having failed first; entry=[$_z3log]"
  fi
  bc_run "$bc_base/R" release-ref ROW-CR7
  bc_expect_rc 0 "leg z3/cleanup: R releases ROW-CR7"

  # ---- legs C1146-* (SWAS-1146): claim-ref RE-POINTS a claim recorded on the default branch, for its holder only ----
  # What they prove: the holder alone re-points a default-branch claim, only to an explicit, non-default branch that names the
  # row, as a CHILD commit under a lease on the sha it read (RB-1..RB-4, RB-8, RB-9); land's P2 then proves the re-pointed claim
  # (RB-5); a claim deleted or moved in the window is never re-created or overwritten (RB-6, by a git shim that acts at the push);
  # an unreadable default branch refuses (RB-7); a claim written on the default branch warns, and nothing else does (WN-1, WN-2).
  # Five mutants (each a marked line deleted or rewritten in a temp copy) must each red the cell that grades it. Every ref this
  # block makes is deleted at its end, and the bare remote's HEAD (RB-7 breaks it) is restored, so the WIP-counting legs below see
  # none of it. Re-point targets name their row (erratum E1): Q2 refuses a branch that does not.
  bc_rb_sha() { # <row> -> the sha refs/claims/<row> holds on the bare remote, or the word absent
    git --git-dir="$bc_remote_dir" rev-parse --verify -q "refs/claims/$1" 2>/dev/null || echo absent
  }
  bc_rb_keep() { # <label> <row> <sha> -> a refused re-point wrote nothing: the ref still holds <sha>
    if [ "$(bc_rb_sha "$2")" = "$3" ]; then bc_pass "$1"; else bc_fail "$1 (the ref is now $(bc_rb_sha "$2"), was $3)"; fi
  }
  bc_rb_blob() { # <row> -> the CLAIM blob the bare remote holds for the row
    git --git-dir="$bc_remote_dir" show "refs/claims/$1:CLAIM" 2>/dev/null || echo ''
  }
  # RB-6's git shim: acts only on a push whose argv names $SHIM_REF, deleting that ref (SHIM_TO empty) or moving it to SHIM_TO
  # just before the real push runs; every other git call (probe, read, fetch) passes straight through.
  bc_realgit=$(command -v git)
  mkdir -p "$bc_base/rbgit"
  cat > "$bc_base/rbgit/git" <<RBGIT_EOF
#!/bin/sh
case " \$* " in
  *" push "*"\$SHIM_REF"*)
    if [ -n "\${SHIM_TO:-}" ]; then
      "$bc_realgit" --git-dir="$bc_remote_dir" update-ref "\$SHIM_REF" "\$SHIM_TO"
    else
      "$bc_realgit" --git-dir="$bc_remote_dir" update-ref -d "\$SHIM_REF"
    fi
    ;;
esac
exec "$bc_realgit" "\$@"
RBGIT_EOF
  chmod +x "$bc_base/rbgit/git"
  bc_run_rbgit() { # <ref> <to-sha-or-empty> <script> <args...> — clone R runs <script> with the shim first on PATH
    _rbref=$1; _rbto=$2; _rbscript=$3; shift 3
    if bc_out=$( cd "$bc_base/R" && SHIM_REF="$_rbref" SHIM_TO="$_rbto" PATH="$bc_base/rbgit:$PATH" sh "$_rbscript" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  }

  # C1146-RB-1: the holder re-points its default-branch claim; a CHILD commit; claimed-at kept; rebound-from names the old branch.
  bc_run "$bc_base/R" claim-ref RB-1 --branch main
  bc_expect_rc 0 "leg C1146-RB-1/setup: R claims RB-1 on the default branch -> rc 0"
  bc_rb1_sha0=$(bc_rb_sha RB-1)
  bc_rb1_ca=$(bc_rb_blob RB-1 | grep '^claimed-at: ' || true)
  bc_rb1_sid=$(cat "$bc_base/R/.kit-run/session.id" 2>/dev/null || echo none)
  bc_run "$bc_base/R" claim-ref RB-1 --branch fix/rb-1-x
  bc_expect_rc 0 "leg C1146-RB-1/repoint: the holder re-points its default-branch claim -> rc 0"
  bc_has "leg C1146-RB-1/repoint: the OK line says re-pointed" "re-pointed"
  bc_rb1_blob=$(bc_rb_blob RB-1)
  if printf '%s\n' "$bc_rb1_blob" | grep -qxF 'branch: fix/rb-1-x'; then
    bc_pass "leg C1146-RB-1/branch: the CLAIM now reads branch: fix/rb-1-x"
  else
    bc_fail "leg C1146-RB-1/branch: the CLAIM does not read branch: fix/rb-1-x; got [$bc_rb1_blob]"
  fi
  if printf '%s\n' "$bc_rb1_blob" | grep -qxF 'rebound-from: main'; then
    bc_pass "leg C1146-RB-1/rebound-from: the CLAIM carries rebound-from: main"
  else
    bc_fail "leg C1146-RB-1/rebound-from: the CLAIM has no rebound-from: main line; got [$bc_rb1_blob]"
  fi
  if [ -n "$bc_rb1_ca" ] && printf '%s\n' "$bc_rb1_blob" | grep -qxF "$bc_rb1_ca"; then
    bc_pass "leg C1146-RB-1/claimed-at: claimed-at is unchanged ($bc_rb1_ca)"
  else
    bc_fail "leg C1146-RB-1/claimed-at: claimed-at changed or was not read (was [$bc_rb1_ca]); got [$bc_rb1_blob]"
  fi
  if [ "$bc_rb1_sid" != none ] && printf '%s\n' "$bc_rb1_blob" | grep -qxF "session: $bc_rb1_sid (declared)"; then
    bc_pass "leg C1146-RB-1/session: the CLAIM carries the caller's current session ($bc_rb1_sid)"
  else
    bc_fail "leg C1146-RB-1/session: the CLAIM does not carry session $bc_rb1_sid; got [$bc_rb1_blob]"
  fi
  if [ "$(git --git-dir="$bc_remote_dir" rev-parse "refs/claims/RB-1^" 2>/dev/null || echo none)" = "$bc_rb1_sha0" ]; then
    bc_pass "leg C1146-RB-1/child: the new claim commit is a CHILD of the one that was read"
  else
    bc_fail "leg C1146-RB-1/child: the new claim commit is not a child of $bc_rb1_sha0"
  fi

  # C1146-RB-2: another identity is refused, and the refusal names the claimant. Mutant C1146M1 drops that test.
  bc_run "$bc_base/R" claim-ref RB-2 --branch main
  bc_expect_rc 0 "leg C1146-RB-2/setup: R claims RB-2 on the default branch -> rc 0"
  bc_rb2_sha0=$(bc_rb_sha RB-2)
  bc_run "$bc_base/S" claim-ref RB-2 --branch fix/rb-2-x
  bc_expect_rc 3 "leg C1146-RB-2/other-identity: S re-pointing R's claim -> rc 3"
  bc_has "leg C1146-RB-2/other-identity: the refusal names the claimant" "Session R <r@example.com>"
  bc_rb_keep "leg C1146-RB-2/ref-unchanged: the refused re-point wrote nothing" RB-2 "$bc_rb2_sha0"
  if bc_mutant C1146M1 RP1 d; then
    bc_run "$bc_base/R" claim-ref RB-2M --branch main
    bc_expect_rc 0 "leg C1146-RB-2/mutant-setup: R claims RB-2M on the default branch -> rc 0"
    bc_rb2m_sha0=$(bc_rb_sha RB-2M)
    bc_run_mut "$bc_base/S" claim-ref RB-2M --branch fix/rb-2m-x
    if [ "$bc_rc" -eq 0 ] || [ "$(bc_rb_sha RB-2M)" != "$bc_rb2m_sha0" ]; then
      bc_pass "leg C1146-RB-2/mutant: claimant-test-dropped is KILLED (another identity re-pointed the claim: rc $bc_rc, ref moved)"
    else
      bc_fail "leg C1146-RB-2/mutant: claimant-test-dropped SURVIVED or the mutant run crashed (rc $bc_rc, ref unchanged); out=[$bc_out]"
    fi
  fi

  # C1146-RB-3: a claim already on a feature branch is not re-pointed. Mutant C1146M2 drops the default-branch test.
  bc_run "$bc_base/R" claim-ref RB-3 --branch feat/rb-3-a
  bc_expect_rc 0 "leg C1146-RB-3/setup: R claims RB-3 on a feature branch -> rc 0"
  bc_rb3_sha0=$(bc_rb_sha RB-3)
  bc_run "$bc_base/R" claim-ref RB-3 --branch fix/rb-3-x
  bc_expect_rc 3 "leg C1146-RB-3/feature-branch: re-pointing a feature-branch claim -> rc 3"
  bc_has "leg C1146-RB-3/feature-branch: the refusal names the case" "not the default branch"
  bc_rb_keep "leg C1146-RB-3/ref-unchanged: the refused re-point wrote nothing" RB-3 "$bc_rb3_sha0"
  if bc_mutant C1146M2 RP2 d; then
    bc_run "$bc_base/R" claim-ref RB-3M --branch feat/rb-3m-a
    bc_expect_rc 0 "leg C1146-RB-3/mutant-setup: R claims RB-3M on a feature branch -> rc 0"
    bc_run_mut "$bc_base/R" claim-ref RB-3M --branch fix/rb-3m-x
    if [ "$bc_rc" -eq 0 ] && bc_rb_blob RB-3M | grep -qxF 'branch: fix/rb-3m-x'; then
      bc_pass "leg C1146-RB-3/mutant: default-branch-test-dropped is KILLED (a feature-branch claim was re-pointed: rc 0, branch: fix/rb-3m-x)"
    else
      bc_fail "leg C1146-RB-3/mutant: default-branch-test-dropped SURVIVED or the mutant run crashed (rc $bc_rc); out=[$bc_out]"
    fi
  fi

  # C1146-RB-4: --branch naming the default branch is refused.
  bc_run "$bc_base/R" claim-ref RB-4 --branch main
  bc_expect_rc 0 "leg C1146-RB-4/setup: R claims RB-4 on the default branch -> rc 0"
  bc_rb4_sha0=$(bc_rb_sha RB-4)
  bc_run "$bc_base/R" claim-ref RB-4 --branch main
  bc_expect_rc 3 "leg C1146-RB-4/to-default: re-pointing onto the default branch -> rc 3"
  bc_has "leg C1146-RB-4/to-default: the refusal names the case" "is the default branch"
  bc_rb_keep "leg C1146-RB-4/ref-unchanged: the refused re-point wrote nothing" RB-4 "$bc_rb4_sha0"

  # C1146-RB-5: after RB-1, land's P2 (a merged PR from the re-pointed branch, by the gh stub) proves and releases the claim.
  bc_ghstub 'MERGED false'
  bc_run_gh "$bc_base/R" release-ref RB-1 --stale
  bc_expect_rc 0 "leg C1146-RB-5/p2: release-ref --stale on the re-pointed claim, a merged PR from its branch -> rc 0"
  bc_has "leg C1146-RB-5/p2: the release names the proof it acted on" "proof P2"
  case "$(cat "$bc_base/ghstub/argv" 2>/dev/null || echo '')" in
    *"--head=fix/rb-1-x"*) bc_pass "leg C1146-RB-5/head: the PR query names the re-pointed branch (--head=fix/rb-1-x)" ;;
    *) bc_fail "leg C1146-RB-5/head: gh was not asked about fix/rb-1-x; argv=[$(cat "$bc_base/ghstub/argv" 2>/dev/null)]" ;;
  esac
  if [ "$(bc_rb_sha RB-1)" = absent ]; then
    bc_pass "leg C1146-RB-5/released: refs/claims/RB-1 is gone"
  else
    bc_fail "leg C1146-RB-5/released: refs/claims/RB-1 survived the proven release"
  fi

  # C1146-RB-6: the claim deleted or moved between the read and the push is never re-created or overwritten (rc 2).
  # Mutant C1146M3 drops the lease from the push.
  bc_run "$bc_base/R" claim-ref RB-6 --branch main
  bc_expect_rc 0 "leg C1146-RB-6/setup-deleted: R claims RB-6 on the default branch -> rc 0"
  # The keeper ref keeps the old claim reachable on the remote, so git's shallow-push refusal cannot stand in for the lease: only the lease can refuse.
  git --git-dir="$bc_remote_dir" update-ref refs/fixture/keep-RB-6 "$(bc_rb_sha RB-6)"
  bc_run_rbgit refs/claims/RB-6 '' "$BC_SELF" claim-ref RB-6 --branch fix/rb-6-x
  bc_expect_rc 2 "leg C1146-RB-6/deleted: the claim deleted just before the push -> rc 2"
  bc_has "leg C1146-RB-6/deleted: the refusal names the lease" "lease"
  if [ "$(bc_rb_sha RB-6)" = absent ]; then
    bc_pass "leg C1146-RB-6/deleted-not-recreated: refs/claims/RB-6 is still absent (nothing re-created)"
  else
    bc_fail "leg C1146-RB-6/deleted-not-recreated: refs/claims/RB-6 was re-created: $(bc_rb_sha RB-6)"
  fi
  bc_run "$bc_base/R" claim-ref RB-6M --branch main
  bc_expect_rc 0 "leg C1146-RB-6/setup-moved: R claims RB-6M on the default branch -> rc 0"
  bc_rb6_parent=$(bc_rb_sha RB-6M)
  bc_origin_claim "$bc_remote_dir" RB-6R 'Racer <race@example.com>' feat/race "$bc_rb6_parent"
  bc_rb6_racing=$(bc_rb_sha RB-6R)
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/RB-6R >/dev/null 2>&1 || true
  bc_run_rbgit refs/claims/RB-6M "$bc_rb6_racing" "$BC_SELF" claim-ref RB-6M --branch fix/rb-6m-x
  bc_expect_rc 2 "leg C1146-RB-6/moved: the claim moved by another writer just before the push -> rc 2"
  bc_rb_keep "leg C1146-RB-6/moved-not-overwritten: refs/claims/RB-6M still holds the racing child" RB-6M "$bc_rb6_racing"
  if bc_mutant C1146M3 RPLEASE 's/--force-with-lease=[^ ]* //'; then
    bc_run "$bc_base/R" claim-ref RB-6L --branch main
    bc_expect_rc 0 "leg C1146-RB-6/mutant-setup: R claims RB-6L on the default branch -> rc 0"
    # Same keeper as RB-6: the old claim stays reachable, so the unleased push is not refused as a shallow update and only the lease can stop it.
    git --git-dir="$bc_remote_dir" update-ref refs/fixture/keep-RB-6L "$(bc_rb_sha RB-6L)"
    bc_run_rbgit refs/claims/RB-6L '' "$bc_mut_script" claim-ref RB-6L --branch fix/rb-6l-x
    if [ "$bc_rc" -eq 0 ] && bc_rb_blob RB-6L | grep -qxF 'branch: fix/rb-6l-x'; then
      bc_pass "leg C1146-RB-6/mutant: lease-dropped is KILLED (the unleased push re-created the deleted claim: rc $bc_rc)"
    else
      bc_fail "leg C1146-RB-6/mutant: lease-dropped SURVIVED or the mutant run crashed (rc $bc_rc, ref still absent); out=[$bc_out]"
    fi
  fi
  # The keeper refs live outside refs/claims/; delete them here so nothing of RB-6 outlives its cell.
  git --git-dir="$bc_remote_dir" update-ref -d refs/fixture/keep-RB-6 2>/dev/null || true
  git --git-dir="$bc_remote_dir" update-ref -d refs/fixture/keep-RB-6L 2>/dev/null || true

  # C1146-RB-8: a plain claim-ref (no --branch) from a feature branch does not re-point, and the refusal names --branch.
  bc_mkclone R8 "Session R" r@example.com
  git -C "$bc_base/R8" checkout -q -b feat/rb-8-work >/dev/null 2>&1 || true
  if [ "$(git -C "$bc_base/R8" rev-parse --abbrev-ref HEAD 2>/dev/null || echo none)" = feat/rb-8-work ]; then
    bc_pass "leg C1146-RB-8/non-vacuity: clone R8 is on feat/rb-8-work"
  else
    bc_fail "leg C1146-RB-8/non-vacuity: clone R8 is not on feat/rb-8-work, so the fixture measures nothing"
  fi
  bc_run "$bc_base/R8" claim-ref RB-8 --branch main
  bc_expect_rc 0 "leg C1146-RB-8/setup: R8 claims RB-8 on the default branch -> rc 0"
  bc_rb8_sha0=$(bc_rb_sha RB-8)
  bc_run "$bc_base/R8" claim-ref RB-8
  bc_expect_rc 3 "leg C1146-RB-8/plain: a plain claim-ref from a feature branch -> rc 3, no re-point"
  bc_has "leg C1146-RB-8/plain: the refusal names --branch" "--branch"
  bc_rb_keep "leg C1146-RB-8/ref-unchanged: the refused re-point wrote nothing" RB-8 "$bc_rb8_sha0"
  if bc_rb_blob RB-8 | grep -qxF 'branch: main'; then
    bc_pass "leg C1146-RB-8/still-default: the claim still reads branch: main"
  else
    bc_fail "leg C1146-RB-8/still-default: the claim no longer reads branch: main; got [$(bc_rb_blob RB-8)]"
  fi

  # C1146-RB-9: the row id must be followed by a non-digit, so a branch for SWAS-1146 does not re-point row SWAS-114.
  bc_run "$bc_base/R" claim-ref SWAS-114 --branch main
  bc_expect_rc 0 "leg C1146-RB-9/setup: R claims SWAS-114 on the default branch -> rc 0"
  bc_rb9_sha0=$(bc_rb_sha SWAS-114)
  bc_run "$bc_base/R" claim-ref SWAS-114 --branch docs/swas-1146-x
  bc_expect_rc 3 "leg C1146-RB-9/digit-follows: a branch naming swas-1146 for row SWAS-114 -> rc 3"
  bc_has "leg C1146-RB-9/digit-follows: the refusal names the rule" "does not name the row"
  bc_rb_keep "leg C1146-RB-9/ref-unchanged: the refused re-point wrote nothing" SWAS-114 "$bc_rb9_sha0"
  bc_run "$bc_base/R" claim-ref SWAS-114 --branch docs/swas-114-x
  bc_expect_rc 0 "leg C1146-RB-9/control: a branch naming swas-114 then a non-digit -> rc 0 (the boundary does not over-refuse)"

  # C1146-RB-10: a re-point never carries --then; a --then caller on a held ref keeps today's rc 3, the ref unchanged, the step never run.
  bc_run "$bc_base/R" claim-ref RB-10 --branch main
  bc_expect_rc 0 "leg C1146-RB-10/setup: R claims RB-10 on the default branch -> rc 0"
  bc_rb10_sha0=$(bc_rb_sha RB-10)
  rm -f "$bc_base/rb10.marker"
  bc_run "$bc_base/R" claim-ref RB-10 --branch fix/rb-10-x --then "touch $bc_base/rb10.marker"
  bc_expect_rc 3 "leg C1146-RB-10/then: a held ref with --then is refused, not re-pointed -> rc 3"
  bc_rb_keep "leg C1146-RB-10/ref-unchanged: the refused --then call wrote nothing" RB-10 "$bc_rb10_sha0"
  if [ -e "$bc_base/rb10.marker" ]; then
    bc_fail "leg C1146-RB-10/step-not-run: the --then step ran ($bc_base/rb10.marker exists)"
  else
    bc_pass "leg C1146-RB-10/step-not-run: the --then step did not run (marker absent)"
  fi

  # C1146-WN-1 / C1146-WN-2: a claim written on the default branch warns, once, after its --then step succeeded; no other claim warns.
  bc_wn1_warn="claim-ref: WARN — this claim records the default branch (main); land proves a tracker claim done only by a merged PR from its branch. Before the PR that finishes this row lands, re-point it: sh scripts/board.sh claim WN-1 --branch <that PR's branch>"
  bc_run "$bc_base/R" claim-ref WN-1 --branch main
  bc_expect_rc 0 "leg C1146-WN-1/default-branch: a claim on the default branch -> rc 0"
  bc_has "leg C1146-WN-1/default-branch: the whole WARN line, naming the default branch and the re-point command" "$bc_wn1_warn"
  bc_run "$bc_base/R" claim-ref WN-1T --branch main --then true
  bc_expect_rc 0 "leg C1146-WN-1/then-ok: a default-branch claim whose --then step succeeds -> rc 0"
  case "$bc_out" in
    *"following step succeeded"*"claim-ref: WARN"*) bc_pass "leg C1146-WN-1/then-ok: the WARN comes AFTER the following step succeeded" ;;
    *) bc_fail "leg C1146-WN-1/then-ok: no WARN after the succeeded step; out=[$bc_out]" ;;
  esac
  bc_run "$bc_base/R" claim-ref WN-1F --branch main --then false
  bc_expect_rc 1 "leg C1146-WN-1/then-fail: a default-branch claim whose --then step fails -> rc 1 (compensated)"
  bc_hasnt "leg C1146-WN-1/then-fail: no WARN for a claim that was deleted again" "claim-ref: WARN"
  bc_run "$bc_base/R" claim-ref WN-2 --branch fix/x
  bc_expect_rc 0 "leg C1146-WN-2/feature-branch: a claim on a feature branch -> rc 0"
  bc_hasnt "leg C1146-WN-2/feature-branch: no WARN" "claim-ref: WARN"
  if bc_mutant C1146M5 RPWARN d; then
    bc_run_mut "$bc_base/R" claim-ref WN-1M --branch main
    case "$bc_out" in
      *"claim-ref: WARN"*) bc_fail "leg C1146-WN-1/mutant: warn-dropped SURVIVED (the WARN still printed)" ;;
      *) if [ "$bc_rc" -eq 0 ]; then bc_pass "leg C1146-WN-1/mutant: warn-dropped is KILLED (rc 0 and no WARN line)"; else bc_fail "leg C1146-WN-1/mutant: warn-dropped gave no WARN but rc $bc_rc, so the mutant run may have crashed; out=[$bc_out]"; fi ;;
    esac
  fi

  # C1146-RB-7: the remote's default branch cannot be read (its HEAD names a branch that does not exist): the re-point refuses,
  # fail closed, and no WARN prints. Mutant C1146M4 drops the gate; fixture (a), a claim with NO branch: line, is what lets it
  # show, because with the gate gone an empty old branch equals an empty default branch. HEAD is restored at the end of the window.
  git --git-dir="$bc_remote_dir" symbolic-ref HEAD refs/heads/nonesuch-swas
  if git ls-remote --symref "$bc_remote_dir" HEAD 2>/dev/null | grep -q '^ref:'; then
    bc_fail "leg C1146-RB-7/non-vacuity: the remote's HEAD still resolves, so the fixture measures nothing"
  else
    bc_pass "leg C1146-RB-7/non-vacuity: the remote's HEAD resolves to no branch (no ref: line)"
  fi
  bc_mkclaimref RB-7 CLAIM "row: RB-7
claimant: Session R <r@example.com>
claimed-at: 2026-11-29T00:00:00Z
session: s-20261129-aaaabbbb (declared)"
  bc_rb7_sha0=$(bc_rb_sha RB-7)
  bc_run "$bc_base/R" claim-ref RB-7 --branch fix/rb-7-x
  bc_expect_rc 3 "leg C1146-RB-7/no-branch-line: a branchless claim, the default branch unreadable -> rc 3 (fail closed)"
  bc_has "leg C1146-RB-7/no-branch-line: the refusal says the default branch could not be read" "default branch could not be read"
  bc_rb_keep "leg C1146-RB-7/no-branch-line-unchanged: the refused re-point wrote nothing" RB-7 "$bc_rb7_sha0"
  bc_run "$bc_base/R" claim-ref RB-7B --branch main
  bc_expect_rc 0 "leg C1146-RB-7/setup-claim: R claims RB-7B while the default branch is unreadable -> rc 0"
  bc_hasnt "leg C1146-WN-1/unreadable: no WARN when the default branch cannot be read" "claim-ref: WARN"
  bc_rb7b_sha0=$(bc_rb_sha RB-7B)
  bc_run "$bc_base/R" claim-ref RB-7B --branch fix/rb-7b-x
  bc_expect_rc 3 "leg C1146-RB-7/claim-on-main: a claim on main, the default branch unreadable -> rc 3 (fail closed)"
  bc_has "leg C1146-RB-7/claim-on-main: the refusal says the default branch could not be read" "default branch could not be read"
  bc_rb_keep "leg C1146-RB-7/claim-on-main-unchanged: the refused re-point wrote nothing" RB-7B "$bc_rb7b_sha0"
  bc_mkclaimref RB-7M CLAIM "row: RB-7M
claimant: Session R <r@example.com>
claimed-at: 2026-11-29T00:00:00Z
session: s-20261129-aaaabbbb (declared)"
  if bc_mutant C1146M4 RPDB d; then
    bc_run_mut "$bc_base/R" claim-ref RB-7M --branch fix/rb-7m-x
    if [ "$bc_rc" -eq 0 ]; then
      bc_pass "leg C1146-RB-7/mutant: fail-closed-dropped is KILLED (an unreadable default branch re-pointed the claim: rc 0)"
    else
      bc_fail "leg C1146-RB-7/mutant: fail-closed-dropped SURVIVED or the mutant run crashed (rc $bc_rc); out=[$bc_out]"
    fi
  fi
  git --git-dir="$bc_remote_dir" symbolic-ref HEAD refs/heads/main

  # Clean-up: every ref the block made, so the WIP-counting legs below see none of them. Clones R and S keep their .kit-run.
  for bc_rb_row in RB-1 RB-2 RB-3 RB-4 RB-6 RB-6M RB-6L RB-6R RB-7 RB-7B RB-10 RB-7M RB-8 SWAS-114 WN-1 WN-1T WN-1F WN-2 RB-2M RB-3M WN-1M; do
    git --git-dir="$bc_remote_dir" update-ref -d "refs/claims/$bc_rb_row" >/dev/null 2>&1 || true
  done
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims-log/RB-1 >/dev/null 2>&1 || true

  # ---- legs LC1-LC22 (SWAS-783): a repository with NO remote can claim, and hands its claims to origin later ----
  # Every cell asserts an rc AND a sentence or a ref state, on a fixture that is `git init`, one commit holding the
  # board, and no remote at all (bc_mklocal). Each named mutant is a temp COPY of this script with one marked line
  # changed (bc_mutant); a copy equal to the original is a FAIL, so a mutant that did not apply cannot pass quietly.
  bc_wip1="$bc_base/lc-wip1.conf"; bc_wip9="$bc_base/lc-wip9.conf"
  printf 'MAX_TOKENS=0\nMAX_STEPS=0\nMAX_AGENTS=0\nMAX_WIP=1\n' > "$bc_wip1"
  printf 'MAX_TOKENS=0\nMAX_STEPS=0\nMAX_AGENTS=0\nMAX_WIP=9\n' > "$bc_wip9"
  bc_idl='Session L <l@example.com>'

  # LC1 — a claim with no remote is recorded in this repository, not refused as unreachable.
  bc_mklocal L1 "Session L" l@example.com
  bc_run "$bc_base/L1" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC1/claim: a claim in a repository with NO remote -> rc 0"
  bc_has "leg LC1/claim: the sentence says the claim is recorded in this repository" "the claim on ROW-1 is recorded in this repository"
  bc_has "leg LC1/claim: …and names the act that hands it to origin" "board.sh publish"
  bc_hasnt "leg LC1/claim: it is NOT the unreachable sentence (there is no remote to reach)" "cannot reach"
  bc_lc_blob=$(git -C "$bc_base/L1" show refs/local-claims/ROW-1:CLAIM 2>/dev/null || echo '')
  case "$bc_lc_blob" in
    *"row: ROW-1"*"claimant: $bc_idl"*"branch: feat/l"*) bc_pass "leg LC1/ref: refs/local-claims/ROW-1 holds the CLAIM blob fields" ;;
    *) bc_fail "leg LC1/ref: the local claim ref does not hold the blob fields; got [$bc_lc_blob]" ;;
  esac
  if [ -z "$(git -C "$bc_base/L1" for-each-ref refs/claims 2>/dev/null)" ]; then
    bc_pass "leg LC1/no-claims-ref: no refs/claims/* exists (the local record has its own namespace)"
  else
    bc_fail "leg LC1/no-claims-ref: a refs/claims/* ref was written in a repository with no remote"
  fi
  if bc_lc_ip "$bc_base/L1" ROW-1; then
    bc_pass "leg LC1/row-moved: ROW-1 now sits under ## In Progress"
  else
    bc_fail "leg LC1/row-moved: ROW-1 is not under ## In Progress after a local claim"
  fi
  # (The mutant's sed must keep the quote balanced: the first build replaced `printf 'none` by `printf unreachable`, which
  # left `\n'` as a stray quote, so the mutant was a SYNTAX-BROKEN script, not "none read as unreachable"; it ran rc 0 and the
  # leg logged KILLED for the wrong reason. The positive marker below is the cure: rc 2 AND the unreachable sentence.)
  if bc_mutant LC1 LC1 's/none\\n/unreachable\\n/'; then
    bc_mklocal L1m "Session L" l@example.com
    bc_run_mut "$bc_base/L1m" claim ROW-1 --branch feat/l
    case "$bc_out" in
      *"recorded in this repository"*) bc_fail "leg LC1/mutant: none-read-as-unreachable SURVIVED (the claim was still recorded locally)" ;;
      *"cannot reach"*) if [ "$bc_rc" -eq 2 ]; then bc_pass "leg LC1/mutant: none-read-as-unreachable is KILLED (rc 2 and the unreachable sentence, no local record)"; else bc_fail "leg LC1/mutant: none-read-as-unreachable gave the unreachable sentence but rc $bc_rc, not 2"; fi ;;
      *) bc_fail "leg LC1/mutant: none-read-as-unreachable died some other way (rc $bc_rc, no 'cannot reach'); out=[$bc_out]" ;;
    esac
  fi

  # LC2 — a second claim on the same row from another branch, in a LINKED WORKTREE (the refs are shared), is rc 3.
  bc_lc_wt_setup() { # <name> — a local claim of ROW-1 on feat/l, and a linked worktree on branch feat/other
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    git -C "$bc_base/$1" worktree add -q -b feat/other "$bc_base/$1wt" >/dev/null 2>&1
  }
  bc_lc_wt_setup L2
  bc_lc2_before=$(git -C "$bc_base/L2" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
  bc_run "$bc_base/L2wt" claim ROW-1 --branch feat/other
  bc_expect_rc 3 "leg LC2/second-claim: another branch, from a linked worktree -> rc 3 (ALREADY CLAIMED)"
  bc_has "leg LC2/second-claim: the refusal names the holder" "$bc_idl"
  bc_has "leg LC2/second-claim: …and the holder's branch" "on feat/l"
  if [ "$(git -C "$bc_base/L2" rev-parse refs/local-claims/ROW-1 2>/dev/null)" = "$bc_lc2_before" ]; then
    bc_pass "leg LC2/ref-unchanged: the local claim ref is byte-identical after the refusal"
  else
    bc_fail "leg LC2/ref-unchanged: the refused claim moved the local ref"
  fi
  if bc_mutant LC2 LC2 's|_lz=.*|_lz=$(git rev-parse --verify "$1")|'; then
    bc_lc_wt_setup L2m
    bc_lc2m_before=$(git -C "$bc_base/L2m" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
    bc_run_mut "$bc_base/L2mwt" claim ROW-1 --branch feat/other
    bc_lc2m_after=$(git -C "$bc_base/L2m" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
    if [ "$bc_rc" -eq 0 ] && [ "$bc_lc2m_after" != "$bc_lc2m_before" ] && [ "$bc_lc2m_after" != none ]; then
      bc_pass "leg LC2/mutant: create-only-dropped is KILLED (rc 0 and the write clobbered the holder: ref moved)"
    else
      bc_fail "leg LC2/mutant: create-only-dropped SURVIVED or the mutant run crashed (rc $bc_rc, ref before=$bc_lc2m_before after=$bc_lc2m_after)"
    fi
  fi

  # LC3 — the same claimant and branch resumes (a child commit); the same session short-circuits.
  bc_mklocal L3 "Session L" l@example.com
  bc_run "$bc_base/L3" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC3/setup: a local claim"
  bc_lc3_sha1=$(git -C "$bc_base/L3" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
  bc_lc3_sid1=$(cat "$bc_base/L3/.kit-run/session.id" 2>/dev/null || echo none)
  bc_fixture_board4 "$bc_base/L3/BACKLOG.md"
  bc_run "$bc_base/L3" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC3/same-session: the same session claiming again -> rc 0"
  bc_has "leg LC3/same-session: the verdict is the resume sentence" "held by you since"
  if [ "$(git -C "$bc_base/L3" rev-parse refs/local-claims/ROW-1 2>/dev/null)" = "$bc_lc3_sha1" ]; then
    bc_pass "leg LC3/same-session: nothing was written (the ref is byte-identical)"
  else
    bc_fail "leg LC3/same-session: the same session moved the local ref"
  fi
  printf 's-20261108-cafebabe\n' > "$bc_base/L3/.kit-run/session.id"
  bc_fixture_board4 "$bc_base/L3/BACKLOG.md"
  bc_run "$bc_base/L3" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC3/resume: a new session on the same claimant and branch -> rc 0"
  bc_has "leg LC3/resume: the verdict says RESUMED" "RESUMED"
  bc_has "leg LC3/resume: …and names the session that held it before" "$bc_lc3_sid1"
  bc_lc3_sha2=$(git -C "$bc_base/L3" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
  if [ "$bc_lc3_sha2" != "$bc_lc3_sha1" ] && [ "$(git -C "$bc_base/L3" rev-parse "$bc_lc3_sha2^" 2>/dev/null)" = "$bc_lc3_sha1" ]; then
    bc_pass "leg LC3/resume: the local ref moved to a CHILD of the claim that was read"
  else
    bc_fail "leg LC3/resume: the new local claim is not a child of the observed claim"
  fi

  # LC4 — the WIP count counts the local claims.
  bc_mklocal L4 "Session L" l@example.com
  bc_run "$bc_base/L4" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC4/setup: one local claim"
  bc_run_wipcfg "$bc_base/L4" "$bc_wip1" claim ROW-2 --branch feat/l
  bc_expect_rc 2 "leg LC4/over-wip: one local claim at MAX_WIP=1 -> a second claim is refused, rc 2"
  bc_has "leg LC4/over-wip: the refusal carries the guard's own verdict" "wip(1/1)"
  bc_has "leg LC4/over-wip: …and names the work-in-progress ceiling" "work-in-progress ceiling"
  if git -C "$bc_base/L4" rev-parse --verify -q refs/local-claims/ROW-2 >/dev/null; then
    bc_fail "leg LC4/over-wip: the refused claim wrote a local ref anyway"
  else
    bc_pass "leg LC4/over-wip: nothing was written for the refused claim"
  fi
  bc_run_wipcfg "$bc_base/L4" "$bc_wip9" claim ROW-2 --branch feat/l
  bc_expect_rc 0 "leg LC4/under-wip: the same claim under MAX_WIP=9 -> rc 0 (the refusal is not unconditional)"

  # LC5 — the handover: once origin exists the next claim publishes the local claim first.
  bc_mklocal L5 "Session L" l@example.com
  bc_run "$bc_base/L5" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC5/setup: a local claim of ROW-1"
  bc_lc5_blob=$(git -C "$bc_base/L5" show refs/local-claims/ROW-1:CLAIM 2>/dev/null || echo none)
  bc_lc5_origin="$bc_base/lc5-origin.git"
  git init -q --bare "$bc_lc5_origin"
  git -C "$bc_base/L5" remote add origin "$bc_lc5_origin"
  bc_run "$bc_base/L5" claim ROW-2 --branch feat/l
  bc_expect_rc 0 "leg LC5/handover: the next claim, with origin now present -> rc 0"
  if [ "$(git --git-dir="$bc_lc5_origin" show refs/claims/ROW-1:CLAIM 2>/dev/null || echo missing)" = "$bc_lc5_blob" ]; then
    bc_pass "leg LC5/published: origin holds refs/claims/ROW-1 with the same CLAIM fields the local claim had"
  else
    bc_fail "leg LC5/published: origin does not hold the local claim's fields at refs/claims/ROW-1"
  fi
  if git -C "$bc_base/L5" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC5/local-gone: the local ref survived a successful publish"
  else
    bc_pass "leg LC5/local-gone: the local ref is deleted once origin holds the claim"
  fi
  if git --git-dir="$bc_lc5_origin" rev-parse --verify -q refs/claims/ROW-2 >/dev/null; then
    bc_pass "leg LC5/own-claim: ROW-2 is claimed on origin by the same run"
  else
    bc_fail "leg LC5/own-claim: ROW-2 is not on origin"
  fi
  if bc_mutant LC5 LC5 's/^\( *\).*/\1:/'; then
    bc_mklocal L5m "Session L" l@example.com
    bc_run "$bc_base/L5m" claim ROW-1 --branch feat/l
    bc_lc5m_origin="$bc_base/lc5m-origin.git"
    git init -q --bare "$bc_lc5m_origin"
    git -C "$bc_base/L5m" remote add origin "$bc_lc5m_origin"
    bc_run_mut "$bc_base/L5m" claim ROW-2 --branch feat/l
    if git --git-dir="$bc_lc5m_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
      bc_fail "leg LC5/mutant: publish-call-dropped SURVIVED (origin still received ROW-1)"
    elif [ "$bc_rc" -eq 0 ] && git --git-dir="$bc_lc5m_origin" rev-parse --verify -q refs/claims/ROW-2 >/dev/null; then
      bc_pass "leg LC5/mutant: publish-call-dropped is KILLED (the run still claimed ROW-2 on origin; origin never received ROW-1)"
    else
      bc_fail "leg LC5/mutant: the mutant run did not complete its own claim (rc $bc_rc, no ROW-2 on origin), so ROW-1's absence proves nothing"
    fi
  fi

  # LC6 — a partial publish: one collision warns and is kept, the other row is published, no other row is blocked.
  bc_lc6_setup() { # <name> — two local claims, then an origin that already holds ROW-1 for someone else
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_run "$bc_base/$1" claim ROW-2 --branch feat/l
    bc_lc6_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc6_origin"
    git --git-dir="$bc_lc6_origin" config user.name Other
    git --git-dir="$bc_lc6_origin" config user.email o@example.com
    bc_origin_claim "$bc_lc6_origin" ROW-1 'Other Person <o@example.com>' feat/o
    git -C "$bc_base/$1" remote add origin "$bc_lc6_origin"
  }
  bc_lc6_setup L6
  bc_lc6_blob2=$(git -C "$bc_base/L6" show refs/local-claims/ROW-2:CLAIM 2>/dev/null || echo none)
  bc_run_wipcfg "$bc_base/L6" "$bc_wip9" claim ROW-3 --branch feat/l
  bc_expect_rc 0 "leg LC6/other-row: a claim of ROW-3 proceeds although ROW-1 collides -> rc 0"
  bc_has "leg LC6/warning: the collision is a warning that names the row" "local claim on ROW-1 collides with"
  bc_has "leg LC6/warning: …and the remedy" "board.sh release ROW-1"
  if [ "$(git --git-dir="$bc_lc6_origin" show refs/claims/ROW-2:CLAIM 2>/dev/null || echo missing)" = "$bc_lc6_blob2" ]; then
    bc_pass "leg LC6/published: ROW-2 reached origin with its local CLAIM fields"
  else
    bc_fail "leg LC6/published: ROW-2 was not published past the ROW-1 collision"
  fi
  if git -C "$bc_base/L6" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_pass "leg LC6/kept: the colliding local claim is KEPT"
  else
    bc_fail "leg LC6/kept: the colliding local claim was deleted"
  fi
  case "$(git --git-dir="$bc_lc6_origin" show refs/claims/ROW-1:CLAIM 2>/dev/null || echo '')" in
    *"Other Person"*) bc_pass "leg LC6/origin-untouched: origin's ROW-1 is still the other claimant's" ;;
    *) bc_fail "leg LC6/origin-untouched: origin's ROW-1 changed" ;;
  esac
  if git --git-dir="$bc_lc6_origin" rev-parse --verify -q refs/claims/ROW-3 >/dev/null; then
    bc_pass "leg LC6/own-claim: ROW-3 is claimed on origin"
  else
    bc_fail "leg LC6/own-claim: ROW-3 is not on origin"
  fi
  bc_run_wipcfg "$bc_base/L6" "$bc_wip9" claim ROW-1 --branch feat/l --board-already-moved
  bc_expect_rc 3 "leg LC6/colliding-row: a claim of the colliding row itself -> rc 3"
  bc_has "leg LC6/colliding-row: the refusal says it collides" "collides with"
  bc_run_wipcfg "$bc_base/L6" "$bc_wip9" release ROW-1
  bc_expect_rc 0 "leg LC6/release: releasing the colliding row -> rc 0"
  if git -C "$bc_base/L6" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC6/release: the colliding local ref survived the release"
  else
    bc_pass "leg LC6/release: the local ref is deleted, so a collision can always be cleared"
  fi
  case "$(git --git-dir="$bc_lc6_origin" show refs/claims/ROW-1:CLAIM 2>/dev/null || echo '')" in
    *"Other Person"*) bc_pass "leg LC6/release: the release left the other claimant's origin claim alone" ;;
    *) bc_fail "leg LC6/release: origin's ROW-1 changed on a local release" ;;
  esac
  if bc_mutant LC6 LC6 's/return 0/return 9/'; then
    bc_lc6_setup L6m
    bc_run_wipcfg_mut "$bc_base/L6m" "$bc_wip9" claim ROW-3 --branch feat/l
    if git --git-dir="$bc_lc6_origin" rev-parse --verify -q refs/claims/ROW-2 >/dev/null; then
      bc_fail "leg LC6/mutant: collision-made-fatal SURVIVED (ROW-2 was still published)"
    else
      case "$bc_out" in
        *"no further local claim was pushed"*) bc_pass "leg LC6/mutant: collision-made-fatal is KILLED (the collision stopped the handover: no further local claim was pushed, ROW-2 absent)" ;;
        *) bc_fail "leg LC6/mutant: ROW-2 is absent but the handover did not report stopping, so the mutant run may have crashed (rc $bc_rc); out=[$bc_out]" ;;
      esac
    fi
  fi

  # LC7 — origin already holds the same claim (row, claimant, branch): published already, no collision.
  bc_lc7_setup() { # <name> — a local ROW-1 claim and an origin that already holds ROW-1 by the same claimant on the same branch
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_lc7_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc7_origin"
    git --git-dir="$bc_lc7_origin" config user.name Other
    git --git-dir="$bc_lc7_origin" config user.email o@example.com
    bc_origin_claim "$bc_lc7_origin" ROW-1 "$bc_idl" feat/l
    git -C "$bc_base/$1" remote add origin "$bc_lc7_origin"
  }
  bc_lc7_setup L7
  bc_run "$bc_base/L7" claim ROW-2 --branch feat/l
  bc_expect_rc 0 "leg LC7/already-published: the next claim, with origin already holding the same claim -> rc 0"
  bc_hasnt "leg LC7/already-published: it is NOT reported as a collision" "collides with"
  if git -C "$bc_base/L7" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC7/already-published: the local ref survived although origin already holds it"
  else
    bc_pass "leg LC7/already-published: the local ref is deleted (origin is the only record)"
  fi
  if bc_mutant LC7 LC7 's/_pr_pub=1/_pr_pub=0/'; then
    bc_lc7_setup L7m
    bc_run_mut "$bc_base/L7m" claim ROW-2 --branch feat/l
    case "$bc_out" in
      *"collides with"*) bc_pass "leg LC7/mutant: field-equality-dropped is KILLED (the same claim is read as a collision)" ;;
      *) bc_fail "leg LC7/mutant: field-equality-dropped SURVIVED (no collision was reported)" ;;
    esac
  fi

  # LC8 — a hand-written local ref whose row field differs from its name is not published.
  bc_lc8_setup() { # <name> — the board shows X In Progress on feat/l, so only the validation can hold the claim back
    bc_mklocal "$1" "Session L" l@example.com
    bc_fixture_board_ip "$bc_base/$1/BACKLOG.md" X feat/l
    bc_lc8_blob=$(printf 'row: Y\nclaimant: %s\nbranch: feat/l\nclaimed-at: 2026-11-08T00:00:00Z\nsession: s-20261108-aaaabbbb (declared)\n' "$bc_idl" | git -C "$bc_base/$1" hash-object -w --stdin)
    bc_lc8_tree=$(printf '100644 blob %s\tCLAIM\n' "$bc_lc8_blob" | git -C "$bc_base/$1" mktree)
    bc_lc8_commit=$(printf 'planted\n' | git -C "$bc_base/$1" commit-tree "$bc_lc8_tree")
    git -C "$bc_base/$1" update-ref refs/local-claims/X "$bc_lc8_commit"
    bc_lc8_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc8_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc8_origin"
  }
  bc_lc8_setup L8
  bc_run "$bc_base/L8" publish
  bc_expect_rc 1 "leg LC8/validation: a local ref whose row field is not its name -> publish rc 1"
  bc_has "leg LC8/validation: the sentence names the field" "fails validation (row)"
  if git --git-dir="$bc_lc8_origin" rev-parse --verify -q refs/claims/X >/dev/null; then
    bc_fail "leg LC8/not-pushed: the invalid claim reached origin"
  else
    bc_pass "leg LC8/not-pushed: the invalid claim was not pushed"
  fi
  if git -C "$bc_base/L8" rev-parse --verify -q refs/local-claims/X >/dev/null; then
    bc_pass "leg LC8/kept: the invalid local ref is left for the holder"
  else
    bc_fail "leg LC8/kept: the invalid local ref was deleted"
  fi
  if bc_mutant LC8 LC8 's/if \[ .*\]; then/if false; then/'; then
    bc_lc8_setup L8m
    bc_run_mut "$bc_base/L8m" publish
    if git --git-dir="$bc_lc8_origin" rev-parse --verify -q refs/claims/X >/dev/null; then
      bc_pass "leg LC8/mutant: validation-dropped is KILLED (the invalid claim reached origin)"
    else
      bc_fail "leg LC8/mutant: validation-dropped SURVIVED (the invalid claim was still held back)"
    fi
  fi

  # LC9 — BOARD_CLAIM_REMOTE stays a selftest-only seam: a set value (even an empty one) is never "no remote".
  bc_mklocal L9 "Session L" l@example.com
  bc_run_badremote "$bc_base/L9" claim ROW-1 --branch feat/l
  bc_expect_rc 2 "leg LC9/seam: a missing BOARD_CLAIM_REMOTE path in a no-remote repository -> rc 2"
  bc_has "leg LC9/seam: it is the unreachable sentence" "cannot reach"
  if git -C "$bc_base/L9" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC9/seam: a local claim was written through the seam"
  else
    bc_pass "leg LC9/seam: no local ref was written"
  fi
  if bc_lc_ip "$bc_base/L9" ROW-1; then
    bc_fail "leg LC9/seam: the row moved although the claim was refused"
  else
    bc_pass "leg LC9/seam: the row did not move"
  fi
  if bc_out=$( cd "$bc_base/L9" && BOARD_CLAIM_REMOTE='' sh "$BC_SELF" claim ROW-1 --branch feat/l 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 2 "leg LC9/empty-seam: an EMPTY BOARD_CLAIM_REMOTE is a set value, not an absent one -> rc 2"
  bc_has "leg LC9/empty-seam: it is the unreachable sentence" "cannot reach"
  if bc_mutant LC9 LC9 's/^\( *\).*/\1:/'; then
    bc_mklocal L9m "Session L" l@example.com
    bc_run_badremote_mut "$bc_base/L9m" claim ROW-1 --branch feat/l
    if [ "$bc_rc" -eq 2 ]; then
      bc_fail "leg LC9/mutant: remote-condition-dropped SURVIVED (still rc 2)"
    else
      bc_pass "leg LC9/mutant: remote-condition-dropped is KILLED (rc $bc_rc: the seam fell into local mode)"
    fi
  fi

  # LC10 — an insteadOf rule with no `git remote` entry is a reachable remote, but no remote is NAMED: the library answers local (errata E8;
  # P3a GO ruling, Q3 / N8), and the claim's push is refused with status 12 and the way out (add the remote by name). The refusal does not
  # say "contributor mode". A clone with a NAMED origin claims as before. The refusal is the REAL library's answer (local, then the reachable
  # alias), so it runs from a real-library copy; the named-origin cell and the mutant below run from the adopted copy, as every bare-remote
  # fixture does.
  bc_lc10_setup() { # <name>
    bc_mklocal "$1" "Session L" l@example.com
    bc_lc10_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc10_origin"
    git -C "$bc_base/$1" config "url.$bc_lc10_origin.insteadOf" origin
  }
  bc_lc10_setup L10
  bc_mkcopy lc10real real; bc_lc10_real=$bc_copy_script
  bc_run_copy "$bc_lc10_real" "$bc_base/L10" claim ROW-1 --branch feat/l
  bc_expect_rc 12 "leg LC10/insteadOf: a claim through an insteadOf rule, with no git remote named -> rc 12"
  bc_has "leg LC10/insteadOf: the refusal says no remote is named" "claim: no git remote is named here — claim refused: "
  bc_has "leg LC10/insteadOf: the refusal names the recovery" "Instead: add the remote by name: git remote add origin <url>."
  case "$bc_out" in
    *"contributor mode"*|*"could not be read"*) bc_fail "leg LC10/insteadOf: the refusal claims contributor mode or an unreadable url, but the answer is local" ;;
    *) bc_pass "leg LC10/insteadOf: the refusal does not claim contributor mode or an unreadable url" ;;
  esac
  bc_lc10_ans=$(cd "$bc_base/L10" && env -u BOARD_CLAIM_REMOTE -u GIT_DIR -u GIT_COMMON_DIR -u GIT_WORK_TREE -u GIT_EXEC_PATH -u GIT_SSH -u GIT_CONFIG \
                  "KM_LIB=$(dirname -- "$BC_REAL_SELF")/kit-mode-lib.sh" sh -c '. "$KM_LIB"; kit_mode "$(pwd)" origin' 2>/dev/null) || :
  if [ "$bc_lc10_ans" = local ]; then
    bc_pass "leg LC10/insteadOf: the library's answer for this clone is local"
  else
    bc_fail "leg LC10/insteadOf: the library answered [$bc_lc10_ans] for a clone with no git remote and an insteadOf alias; wanted local"
  fi
  if ! git --git-dir="$bc_lc10_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
     && ! git -C "$bc_base/L10" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null \
     && ! bc_lc_ip "$bc_base/L10" ROW-1; then
    bc_pass "leg LC10/insteadOf: nothing was written (no claim on the bare repository, no local ref, the row did not move)"
  else
    bc_fail "leg LC10/insteadOf: the refused claim wrote a claim ref, a local ref or moved the row"
  fi
  # the same clone with a NAMED origin claims, rc 0, onto the bare repository
  bc_lc10_setup L10n
  git -C "$bc_base/L10n" remote add origin "$bc_lc10_origin"
  bc_run "$bc_base/L10n" claim ROW-1 --branch feat/l
  bc_expect_rc 0 "leg LC10/named-origin: the same clone with a NAMED origin claims -> rc 0"
  if git --git-dir="$bc_lc10_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
     && ! git -C "$bc_base/L10n" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_pass "leg LC10/named-origin: the claim went to the bare repository, not to a local ref"
  else
    bc_fail "leg LC10/named-origin: the claim did not land on the named remote"
  fi
  if bc_mutant LC10 LC10 's/^\( *\).*/\1:/'; then
    bc_lc10_setup L10m
    bc_run_mut "$bc_base/L10m" claim ROW-1 --branch feat/l
    if git --git-dir="$bc_lc10_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
      bc_fail "leg LC10/mutant: ls-remote-first-dropped SURVIVED (the claim still reached the bare repository)"
    elif [ "$bc_rc" -eq 0 ] && git -C "$bc_base/L10m" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
      bc_pass "leg LC10/mutant: ls-remote-first-dropped is KILLED (rc 0 and the claim fell into local mode: refs/local-claims/ROW-1)"
    else
      bc_fail "leg LC10/mutant: nothing reached the bare repository but no local claim was recorded either, so the mutant run may have crashed (rc $bc_rc)"
    fi
  fi

  # LC11 — a git environment variable that redirects the repository never reaches local mode.
  bc_mklocal L11 "Session L" l@example.com
  if bc_out=$( cd "$bc_base/L11" && GIT_DIR="$bc_base/L11/.git" sh "$BC_SELF" claim ROW-1 --branch feat/l 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 2 "leg LC11/redirect: GIT_DIR set, with no remote -> rc 2"
  bc_has "leg LC11/redirect: the refusal names the cause" "a git environment variable redirects this repository"
  if git -C "$bc_base/L11" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC11/redirect: a local ref was written under a redirect"
  else
    bc_pass "leg LC11/redirect: no local ref was written"
  fi
  if bc_out=$( cd "$bc_base/L11" && GIT_COMMON_DIR="$bc_base/L11/.git" sh "$BC_SELF" claim ROW-1 --branch feat/l 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 2 "leg LC11/common-dir: GIT_COMMON_DIR set, with no remote -> rc 2"
  bc_has "leg LC11/common-dir: the refusal names the cause" "a git environment variable redirects this repository"
  if git -C "$bc_base/L11" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC11/common-dir: a local ref was written under a redirect"
  else
    bc_pass "leg LC11/common-dir: no local ref was written"
  fi

  # LC12 — every other verb says "no git remote yet" and keeps check's return codes.
  bc_mklocal L12 "Session L" l@example.com
  bc_run "$bc_base/L12" claim ROW-1
  bc_expect_rc 0 "leg LC12/setup: a local claim on the current branch"
  git -C "$bc_base/L12" worktree add -q -b feat/other "$bc_base/L12wt" >/dev/null 2>&1
  bc_run "$bc_base/L12" check ROW-1
  bc_expect_rc 0 "leg LC12/check-held: check on this branch's local claim -> rc 0"
  bc_has "leg LC12/check-held: the machine-readable branch line is present" "claim-branch: "
  bc_has "leg LC12/check-held: it says the claim is local" "local claims only"
  bc_run "$bc_base/L12" check ROW-2
  bc_expect_rc 2 "leg LC12/check-none: check with no local claim -> rc 2, NEVER 1"
  bc_has "leg LC12/check-none: the no-remote sentence" "no git remote yet; local claims only"
  bc_run "$bc_base/L12wt" check ROW-1
  bc_expect_rc 2 "leg LC12/check-other-branch: another branch's local claim -> rc 2"
  bc_run "$bc_base/L12" check --all
  bc_expect_rc 0 "leg LC12/check-all: check --all lists the local claim -> rc 0"
  bc_has "leg LC12/check-all: it names the row" "ROW-1"
  bc_run "$bc_base/L12" status
  bc_expect_rc 0 "leg LC12/status: status lists the local claim -> rc 0"
  bc_has "leg LC12/status: it names the row" "ROW-1"
  bc_has "leg LC12/status: it says local claims only" "local claims only"
  bc_run "$bc_base/L12" release-ref ROW-1
  bc_expect_rc 2 "leg LC12/release-ref: release-ref with no remote -> rc 2"
  bc_has "leg LC12/release-ref: its own sentence" "release-ref works on origin only"
  bc_run "$bc_base/L12" claim-ref ROW-9
  bc_expect_rc 2 "leg LC12/claim-ref: claim-ref run directly, with no remote -> rc 2"
  bc_has "leg LC12/claim-ref: its own sentence" "claim-ref works on origin only"
  if git -C "$bc_base/L12" rev-parse --verify -q refs/local-claims/ROW-9 >/dev/null; then
    bc_fail "leg LC12/claim-ref: claim-ref wrote a local ref"
  else
    bc_pass "leg LC12/claim-ref: claim-ref wrote nothing"
  fi

  # LC13 — a tracker-backed claim (claim-ref --then) needs origin, and its tracker step never runs.
  bc_mklocal L13 "Session L" l@example.com
  bc_run "$bc_base/L13" claim-ref ROW-1 --then "touch $bc_base/lc13.marker"
  bc_expect_rc 2 "leg LC13/tracker: claim-ref --then with no remote -> rc 2"
  bc_has "leg LC13/tracker: the sentence says a tracker-backed claim needs origin" "a tracker-backed claim needs origin"
  bc_has "leg LC13/tracker: …and names the first push" "The first push"
  if [ -e "$bc_base/lc13.marker" ] || git -C "$bc_base/L13" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC13/tracker: the tracker step ran, or a local ref was written"
  else
    bc_pass "leg LC13/tracker: no tracker step ran and no ref was written"
  fi

  # LC14 — the publish verb.
  bc_mklocal L14 "Session L" l@example.com
  bc_run "$bc_base/L14" publish
  bc_expect_rc 0 "leg LC14/none: publish with no remote and no local claim -> rc 0"
  bc_has "leg LC14/none: it says there is nothing to publish" "no local claims to publish"
  bc_run "$bc_base/L14" claim ROW-1 --branch feat/l
  bc_run "$bc_base/L14" publish
  bc_expect_rc 2 "leg LC14/no-origin: publish with a local claim but no remote yet -> rc 2"
  bc_has "leg LC14/no-origin: it says the claim stays local" "stay local until origin exists"
  bc_lc14_blob=$(git -C "$bc_base/L14" show refs/local-claims/ROW-1:CLAIM 2>/dev/null || echo none)
  bc_lc14_origin="$bc_base/lc14-origin.git"
  git init -q --bare "$bc_lc14_origin"
  git -C "$bc_base/L14" remote add origin "$bc_lc14_origin"
  bc_run "$bc_base/L14" publish
  bc_expect_rc 0 "leg LC14/publish: publish with a local claim and a reachable origin -> rc 0"
  bc_has "leg LC14/publish: one line for the row" "ROW-1"
  if [ "$(git --git-dir="$bc_lc14_origin" show refs/claims/ROW-1:CLAIM 2>/dev/null || echo missing)" = "$bc_lc14_blob" ] \
     && ! git -C "$bc_base/L14" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_pass "leg LC14/publish: origin holds the claim's fields and the local ref is gone"
  else
    bc_fail "leg LC14/publish: the claim was not handed over"
  fi
  bc_run "$bc_base/L14" publish
  bc_expect_rc 0 "leg LC14/again: publish again, nothing left -> rc 0"
  bc_has "leg LC14/again: it says there is nothing to publish" "no local claims to publish"
  bc_run "$bc_base/L14" publish extra
  bc_expect_rc 2 "leg LC14/args: publish takes no arguments -> rc 2"

  # LC15 — every local write and read is admitted under `kit-guard install-shims`: the create-only write, the resume
  # (an update with the real old value), the leased delete, the `cat-file` read at refs/local-claims/*, and the
  # publish push to a bare origin whose directory has NO `.git` suffix (the guard denies a `.git` URL segment).
  bc_run_shim() { # <clone-dir> <args…> — the verb with the shims first on PATH
    _bd=$1; shift
    # SWAS-1295 errata P3b-E4: CI sets no CLAUDE_PROJECT_DIR, so the shimmed git's `kit-guard cmd` placed the mode at
    # this fixture clone and read contributor (the publish push was refused). Claude Code sets it to the kit root.
    if bc_out=$( cd "$_bd" && CLAUDE_PROJECT_DIR=$bc_kgroot PATH="$bc_base/lcshims:$PATH" sh "$BC_SELF" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  }
  bc_kg=$(dirname -- "$BC_REAL_SELF")/kit-guard   # the REAL scripts directory: the adopted copy lacks what install-shims needs
  bc_kgroot=$(CDPATH='' cd "$(dirname -- "$BC_REAL_SELF")/.." 2>/dev/null && pwd -P)   # the real kit root, as Claude Code would set it
  if [ -f "$bc_kg" ] && mkdir -p "$bc_base/lcshims" && sh "$bc_kg" install-shims --dir "$bc_base/lcshims" >/dev/null 2>&1; then
    bc_mklocal L15 "Session L" l@example.com
    bc_run_shim "$bc_base/L15" claim ROW-1 --branch feat/l
    bc_expect_rc 0 "leg LC15/create: the create-only local write under install-shims -> rc 0 (the claim succeeds)"
    if git -C "$bc_base/L15" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
      bc_pass "leg LC15/create: refs/local-claims/ROW-1 exists (the create-only write was admitted)"
    else
      bc_fail "leg LC15/create: the local ref is missing under shims"
    fi
    bc_lc15_sha1=$(git -C "$bc_base/L15" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
    printf 's-20261108-feedface\n' > "$bc_base/L15/.kit-run/session.id"
    bc_run_shim "$bc_base/L15" claim ROW-1 --branch feat/l --board-already-moved
    bc_expect_rc 0 "leg LC15/resume: a new session on the same claim (cat-file read, then update-ref old new) -> rc 0"
    bc_has "leg LC15/resume: the verdict says RESUMED" "RESUMED"
    if [ "$(git -C "$bc_base/L15" rev-parse "refs/local-claims/ROW-1^" 2>/dev/null)" = "$bc_lc15_sha1" ]; then
      bc_pass "leg LC15/resume: the resume write was admitted (the ref is a child of the first claim)"
    else
      bc_fail "leg LC15/resume: the resume write did not land under shims"
    fi
    bc_run_shim "$bc_base/L15" claim ROW-2 --branch feat/l
    bc_expect_rc 0 "leg LC15/second: a second local claim under install-shims -> rc 0"
    bc_run_shim "$bc_base/L15" release ROW-2
    bc_expect_rc 0 "leg LC15/release: the leased delete under install-shims -> rc 0"
    if git -C "$bc_base/L15" rev-parse --verify -q refs/local-claims/ROW-2 >/dev/null; then
      bc_fail "leg LC15/release: the leased delete was not admitted (refs/local-claims/ROW-2 survived)"
    else
      bc_pass "leg LC15/release: refs/local-claims/ROW-2 is gone (the leased delete was admitted)"
    fi
    bc_lc15_origin="$bc_base/lc15-origin"
    git init -q --bare "$bc_lc15_origin"
    git -C "$bc_base/L15" remote add origin "$bc_lc15_origin"
    bc_run_shim "$bc_base/L15" publish
    bc_expect_rc 0 "leg LC15/publish: the publish push and the leased delete, to an origin with no .git suffix -> rc 0"
    if git --git-dir="$bc_lc15_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
       && ! git -C "$bc_base/L15" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
      bc_pass "leg LC15/publish: origin holds the claim and the local ref is gone (push and delete were admitted)"
    else
      bc_fail "leg LC15/publish: the handover did not complete under shims"
    fi
  else
    bc_fail "leg LC15/shims: kit-guard install-shims is unavailable here, so the cell measured nothing"
  fi

  # LC23 (SWAS-795) — under `install-shims` the guard refuses a RAW write to refs/local-claims/* (with the escape-card sentence)
  # while board-claim's own claim, resume, release and publish succeed, because each of its four write sites carries the sentinel
  # inline. Four mutants each drop the prefix at one site (MUT-LC19 create, MUT-LC24 resume, MUT-LC26 publish's leased delete,
  # MUT-LC27 release); each must leave that write refused under the shims. The delete in publish only WARNS on failure, so its
  # mutant is graded on the local ref SURVIVING the publish, never on the rc.
  bc_run_shim_mut() { # <clone-dir> <args…> — the mutant copy of this script, shims first on PATH
    _bd=$1; shift
    # SWAS-1295 errata P3b-E4: same launch directory as bc_run_shim, so a mutant is refused by the sentinel rule and not by the mode.
    if bc_out=$( cd "$_bd" && CLAUDE_PROJECT_DIR=$bc_kgroot PATH="$bc_base/lcshims:$PATH" sh "$bc_mut_script" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  }
  if [ -d "$bc_base/lcshims" ]; then
    bc_mklocal L23 "Session L" l@example.com
    bc_run_shim "$bc_base/L23" claim ROW-1 --branch feat/l
    bc_expect_rc 0 "leg LC23/claim: board-claim's own claim in the same fixture succeeds under shims"
    bc_lc23_head=$(git -C "$bc_base/L23" rev-parse HEAD 2>/dev/null || echo none)
    if bc_lc23_out=$( cd "$bc_base/L23" && KIT_GUARD_LOG=0 PATH="$bc_base/lcshims:$PATH" git update-ref refs/local-claims/X "$bc_lc23_head" 2>&1 ); then
      bc_fail "leg LC23/raw: a raw update-ref of refs/local-claims/X was admitted under shims"
    else
      case "$bc_lc23_out" in
        *"escape card R37 local-claims"*) bc_pass "leg LC23/raw: a raw update-ref is refused under shims, with the escape-card sentence" ;;
        *) bc_fail "leg LC23/raw: refused, but not by the local-claims sentence; out=[$bc_lc23_out]" ;;
      esac
    fi
    if git -C "$bc_base/L23" rev-parse --verify -q refs/local-claims/X >/dev/null; then
      bc_fail "leg LC23/raw-ref: the refused write left refs/local-claims/X behind"
    else
      bc_pass "leg LC23/raw-ref: nothing was written"
    fi
    bc_lc23_origin="$bc_base/lc23-origin"
    git init -q --bare "$bc_lc23_origin"
    git -C "$bc_base/L23" remote add origin "$bc_lc23_origin"
    bc_run_shim "$bc_base/L23" publish
    bc_expect_rc 0 "leg LC23/publish: board-claim's own publish succeeds under shims"
    if git --git-dir="$bc_lc23_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
       && ! git -C "$bc_base/L23" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
      bc_pass "leg LC23/publish-ref: origin holds the claim and the local ref is GONE (the leased delete was admitted)"
    else
      bc_fail "leg LC23/publish-ref: the handover did not complete, or the local ref survived the publish"
    fi
    if bc_mutant LC25 LC19 's/KIT_CLAIM_FRONT_DOOR=1 //'; then
      bc_mklocal L25 "Session L" l@example.com
      bc_run_shim_mut "$bc_base/L25" claim ROW-1 --branch feat/l
      if git -C "$bc_base/L25" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
        bc_fail "leg LC23/mutant: create-without-sentinel SURVIVED (the create-only write was admitted)"
      else
        bc_pass "leg LC23/mutant: create-without-sentinel is KILLED (the write was refused under shims)"
      fi
    fi
    if bc_mutant LC24 LC24 's/KIT_CLAIM_FRONT_DOOR=1 //'; then
      bc_mklocal L24 "Session L" l@example.com
      bc_run_shim "$bc_base/L24" claim ROW-1 --branch feat/l
      bc_lc24_sha=$(git -C "$bc_base/L24" rev-parse refs/local-claims/ROW-1 2>/dev/null || echo none)
      printf 's-20261108-feedface\n' > "$bc_base/L24/.kit-run/session.id"
      bc_run_shim_mut "$bc_base/L24" claim ROW-1 --branch feat/l --board-already-moved
      if [ "$(git -C "$bc_base/L24" rev-parse refs/local-claims/ROW-1 2>/dev/null)" = "$bc_lc24_sha" ]; then
        bc_pass "leg LC23/mutant: resume-without-sentinel is KILLED (the resume write was refused; the ref did not move)"
      else
        bc_fail "leg LC23/mutant: resume-without-sentinel SURVIVED (the ref moved under shims)"
      fi
    fi
    if bc_mutant LC26 LC26 's/KIT_CLAIM_FRONT_DOOR=1 //'; then
      bc_mklocal L26 "Session L" l@example.com
      bc_run_shim "$bc_base/L26" claim ROW-1 --branch feat/l
      bc_lc26_origin="$bc_base/lc26-origin"
      git init -q --bare "$bc_lc26_origin"
      git -C "$bc_base/L26" remote add origin "$bc_lc26_origin"
      bc_run_shim_mut "$bc_base/L26" publish
      if git -C "$bc_base/L26" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
        bc_pass "leg LC23/mutant: publish-delete-without-sentinel is KILLED (the local ref survived the publish)"
      else
        bc_fail "leg LC23/mutant: publish-delete-without-sentinel SURVIVED (the local ref is gone)"
      fi
    fi
    if bc_mutant LC27 LC27 's/KIT_CLAIM_FRONT_DOOR=1 //'; then
      bc_mklocal L27 "Session L" l@example.com
      bc_run_shim "$bc_base/L27" claim ROW-1 --branch feat/l
      bc_run_shim_mut "$bc_base/L27" release ROW-1
      if git -C "$bc_base/L27" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
        bc_pass "leg LC23/mutant: release-without-sentinel is KILLED (the local ref survived the release)"
      else
        bc_fail "leg LC23/mutant: release-without-sentinel SURVIVED (the leased delete was admitted)"
      fi
    fi
  else
    bc_fail "leg LC23/shims: the shim directory is unavailable here, so the cells measured nothing"
  fi

  # LC16 — a failed write is rc 2 (never 3); over the ceiling nothing is pushed; a release is never blocked by it.
  bc_mklocal L16 "Session L" l@example.com
  bc_lc16_gd=$(git -C "$bc_base/L16" rev-parse --absolute-git-dir)
  mkdir -p "$bc_lc16_gd/refs/local-claims"
  : > "$bc_lc16_gd/refs/local-claims/ROW-1.lock"
  bc_run "$bc_base/L16" claim ROW-1 --branch feat/l
  bc_expect_rc 2 "leg LC16/lock: a planted .lock makes the create-only write fail -> rc 2"
  bc_has "leg LC16/lock: the sentence says it could not write" "could not write the local claim"
  bc_hasnt "leg LC16/lock: it is never reported as ALREADY CLAIMED" "ALREADY CLAIMED"
  rm -f "$bc_lc16_gd/refs/local-claims/ROW-1.lock"
  bc_lc16_setup() { # <name> — a local ROW-1 claim and an origin that already holds a foreign claim (total 2)
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_lc16_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc16_origin"
    git --git-dir="$bc_lc16_origin" config user.name Other
    git --git-dir="$bc_lc16_origin" config user.email o@example.com
    bc_origin_claim "$bc_lc16_origin" ROW-F 'Other Person <o@example.com>' feat/o
    git -C "$bc_base/$1" remote add origin "$bc_lc16_origin"
  }
  bc_lc16_setup L16b
  bc_run_wipcfg "$bc_base/L16b" "$bc_wip1" publish
  bc_expect_rc 2 "leg LC16/ceiling: publish with origin plus local over the ceiling -> rc 2"
  bc_has "leg LC16/ceiling: the existing ceiling sentence" "work-in-progress ceiling"
  if git --git-dir="$bc_lc16_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg LC16/ceiling: something was pushed over the ceiling"
  else
    bc_pass "leg LC16/ceiling: nothing was pushed"
  fi
  bc_run_wipcfg "$bc_base/L16b" "$bc_wip1" release ROW-1
  bc_expect_rc 0 "leg LC16/release: releasing the local claim in the same state -> rc 0 (a release is never blocked)"
  bc_has "leg LC16/release: the ceiling is printed as a warning" "work-in-progress ceiling"
  if git -C "$bc_base/L16b" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC16/release: the local ref survived the release"
  else
    bc_pass "leg LC16/release: the local ref is gone"
  fi
  if bc_mutant LC16 LC16 's/= release/= nonesuch/'; then
    bc_lc16_setup L16m
    bc_run_wipcfg_mut "$bc_base/L16m" "$bc_wip1" release ROW-1
    if [ "$bc_rc" -eq 0 ]; then
      bc_fail "leg LC16/mutant: release-warning-made-fatal SURVIVED (the release still succeeded)"
    else
      case "$bc_out" in
        *"release: REFUSED"*"work-in-progress ceiling"*) bc_pass "leg LC16/mutant: release-warning-made-fatal is KILLED (rc $bc_rc: the ceiling REFUSED the release)" ;;
        *) bc_fail "leg LC16/mutant: the release failed (rc $bc_rc) but not by the ceiling refusal, so the mutant run may have crashed; out=[$bc_out]" ;;
      esac
    fi
  fi

  # LC17 — publish RE-MINTS. A planted local ref whose commit has a valid CLAIM plus an extra tree entry, a parent and
  # an extra blob line reaches origin only as a single-entry orphan holding the fixed fields; the planted sha never
  # reaches origin. (The board shows the row In Progress, so only the re-mint stands between the payload and origin.)
  bc_lc17_setup() { # <name>
    bc_mklocal "$1" "Session L" l@example.com
    bc_fixture_board_ip "$bc_base/$1/BACKLOG.md" ROW9 feat/l
    bc_lc17_extra=$(printf 'an extra file\n' | git -C "$bc_base/$1" hash-object -w --stdin)
    bc_lc17_blob=$(printf 'row: ROW9\nclaimant: %s\nbranch: feat/l\nclaimed-at: 2026-11-08T00:00:00Z\nsession: s-20261108-aaaabbbb (declared)\nevil: planted-extra-line\n' "$bc_idl" | git -C "$bc_base/$1" hash-object -w --stdin)
    bc_lc17_tree=$(printf '100644 blob %s\tCLAIM\n100644 blob %s\tEXTRA\n' "$bc_lc17_blob" "$bc_lc17_extra" | git -C "$bc_base/$1" mktree)
    bc_lc17_planted=$(printf 'planted\n' | git -C "$bc_base/$1" commit-tree "$bc_lc17_tree" -p "$(git -C "$bc_base/$1" rev-parse HEAD)")
    git -C "$bc_base/$1" update-ref refs/local-claims/ROW9 "$bc_lc17_planted"
    bc_lc17_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc17_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc17_origin"
  }
  bc_lc17_setup L17
  bc_run "$bc_base/L17" publish
  bc_expect_rc 0 "leg LC17/payload: publish of a planted ref with a valid CLAIM -> rc 0"
  bc_has "leg LC17/payload: it was published" "published to origin as refs/claims/ROW9"
  bc_lc17_n=$(git --git-dir="$bc_lc17_origin" rev-list --count refs/claims/ROW9 2>/dev/null || echo none)
  bc_lc17_files=$(git --git-dir="$bc_lc17_origin" ls-tree --name-only refs/claims/ROW9 2>/dev/null || echo none)
  if [ "$bc_lc17_n" = 1 ] && [ "$bc_lc17_files" = CLAIM ]; then
    bc_pass "leg LC17/orphan: origin's refs/claims/ROW9 is a single-entry orphan (one commit, one file, CLAIM)"
  else
    bc_fail "leg LC17/orphan: origin's claim is not a single-entry orphan (commits=$bc_lc17_n, files=[$bc_lc17_files])"
  fi
  case "$(git --git-dir="$bc_lc17_origin" show refs/claims/ROW9:CLAIM 2>/dev/null || echo none)" in
    *evil*|none) bc_fail "leg LC17/fields: the planted blob line reached origin, or the CLAIM is missing" ;;
    *"row: ROW9"*"claimant: $bc_idl"*"branch: feat/l"*) bc_pass "leg LC17/fields: origin's CLAIM holds the fixed fields and not the planted line" ;;
    *) bc_fail "leg LC17/fields: origin's CLAIM does not hold the fixed fields" ;;
  esac
  if git --git-dir="$bc_lc17_origin" cat-file -e "$bc_lc17_planted" 2>/dev/null; then
    bc_fail "leg LC17/planted-sha: the planted commit is on origin"
  else
    bc_pass "leg LC17/planted-sha: the planted commit never reached origin"
  fi
  if bc_mutant LC17 LC17 's/_pr_new:/_pr_sha:/'; then
    bc_lc17_setup L17m
    bc_run_mut "$bc_base/L17m" publish
    if git --git-dir="$bc_lc17_origin" cat-file -e "$bc_lc17_planted" 2>/dev/null; then
      bc_pass "leg LC17/mutant: push-the-local-sha is KILLED (the planted commit reached origin)"
    else
      bc_fail "leg LC17/mutant: push-the-local-sha SURVIVED (the planted commit still stayed off origin)"
    fi
  fi

  # LC18 — a valid local claim is published only while the md board shows its row In Progress on the same branch.
  bc_lc18_setup() { # <name> — a local ROW-1 claim, then a board that no longer shows it In Progress, and a bare origin
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_fixture_board4 "$bc_base/$1/BACKLOG.md"
    bc_lc18_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc18_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc18_origin"
  }
  bc_lc18_setup L18
  bc_run "$bc_base/L18" publish
  bc_expect_rc 1 "leg LC18/no-row: a valid local claim whose row is not In Progress -> publish rc 1"
  bc_has "leg LC18/no-row: the sentence" "not published: ROW-1 has no matching In Progress row"
  if git --git-dir="$bc_lc18_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg LC18/no-row: the claim reached origin without a matching board row"
  else
    bc_pass "leg LC18/no-row: nothing was pushed"
  fi
  if git -C "$bc_base/L18" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_pass "leg LC18/no-row: the local ref is left for release"
  else
    bc_fail "leg LC18/no-row: the local ref was deleted"
  fi
  bc_fixture_board_ip "$bc_base/L18/BACKLOG.md" ROW-1 feat/other
  bc_run "$bc_base/L18" publish
  bc_expect_rc 1 "leg LC18/other-branch: the row In Progress on a DIFFERENT branch -> publish rc 1"
  bc_has "leg LC18/other-branch: the same sentence" "not published: ROW-1 has no matching In Progress row"
  bc_fixture_board_ip "$bc_base/L18/BACKLOG.md" ROW-1 feat/l
  bc_run "$bc_base/L18" publish
  bc_expect_rc 0 "leg LC18/matching: the row In Progress on the claim's branch -> publish rc 0 (the check is not unconditional)"
  if bc_mutant LC18 LC18 's/if ! .*; then/if false; then/'; then
    bc_lc18_setup L18m
    bc_run_mut "$bc_base/L18m" publish
    if git --git-dir="$bc_lc18_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
      bc_pass "leg LC18/mutant: row-check-dropped is KILLED (the claim reached origin with no board row)"
    else
      bc_fail "leg LC18/mutant: row-check-dropped SURVIVED (the claim was still held back)"
    fi
  fi

  # LC19 — a symbolic ref in the local namespace is refused, and never followed onto the branch it names. ROW-2 is a
  # symref to an existing branch: release and publish must refuse it and leave the branch alone. ROW-1 is a symref to a
  # branch that does not exist yet: a create-only write that followed it would CREATE that branch.
  bc_lc19_setup() { # <name>
    bc_mklocal "$1" "Session L" l@example.com
    git -C "$bc_base/$1" branch keep >/dev/null 2>&1
    git -C "$bc_base/$1" symbolic-ref refs/local-claims/ROW-2 refs/heads/keep
    git -C "$bc_base/$1" symbolic-ref refs/local-claims/ROW-1 refs/heads/ghost
  }
  bc_lc19_setup L19
  bc_lc19_keep=$(git -C "$bc_base/L19" rev-parse refs/heads/keep 2>/dev/null || echo none)
  bc_run "$bc_base/L19" claim ROW-1 --branch feat/l
  if git -C "$bc_base/L19" rev-parse --verify -q refs/heads/ghost >/dev/null; then
    bc_fail "leg LC19/create: the create-only write followed the symbolic ref and created refs/heads/ghost"
  else
    bc_pass "leg LC19/create: the create-only write did not follow the symbolic ref (no refs/heads/ghost)"
  fi
  bc_run "$bc_base/L19" release ROW-2
  bc_expect_rc 1 "leg LC19/release: release of a symbolic-ref entry -> rc 1 (refused)"
  bc_has "leg LC19/release: the sentence names the symbolic ref" "is a symbolic ref"
  bc_has "leg LC19/release: …and the manual way out" "git update-ref --no-deref -d refs/local-claims/ROW-2"
  if [ "$(git -C "$bc_base/L19" rev-parse refs/heads/keep 2>/dev/null)" = "$bc_lc19_keep" ] \
     && [ "$(git -C "$bc_base/L19" symbolic-ref -q refs/local-claims/ROW-2 2>/dev/null)" = refs/heads/keep ]; then
    bc_pass "leg LC19/release: the branch survives and the symbolic ref is left alone"
  else
    bc_fail "leg LC19/release: the release deleted the branch or the symbolic ref"
  fi
  bc_lc19_origin="$bc_base/lc19-origin.git"
  git init -q --bare "$bc_lc19_origin"
  git -C "$bc_base/L19" remote add origin "$bc_lc19_origin"
  bc_run_wipcfg "$bc_base/L19" "$bc_wip9" publish
  bc_expect_rc 1 "leg LC19/publish: publish with a symbolic-ref entry -> rc 1"
  bc_has "leg LC19/publish: the sentence names the symbolic ref" "is a symbolic ref"
  if [ "$(git -C "$bc_base/L19" rev-parse refs/heads/keep 2>/dev/null)" = "$bc_lc19_keep" ] \
     && ! git --git-dir="$bc_lc19_origin" rev-parse --verify -q refs/claims/ROW-2 >/dev/null \
     && ! git -C "$bc_base/L19" rev-parse --verify -q refs/heads/ghost >/dev/null; then
    bc_pass "leg LC19/publish: the branch survives, nothing was published for the symbolic ref, no ghost branch"
  else
    bc_fail "leg LC19/publish: the branch moved, the symbolic ref was published, or a ghost branch appeared"
  fi
  if bc_mutant LC19 LC19 's/--no-deref //'; then
    bc_lc19_setup L19m
    bc_run_mut "$bc_base/L19m" claim ROW-1 --branch feat/l
    if git -C "$bc_base/L19m" rev-parse --verify -q refs/heads/ghost >/dev/null; then
      bc_pass "leg LC19/mutant: no-deref-dropped is KILLED (the write followed the symbolic ref and created refs/heads/ghost)"
    else
      bc_fail "leg LC19/mutant: no-deref-dropped SURVIVED (no branch was created through the symbolic ref)"
    fi
  fi

  # LC20 — release of a still-local row, with origin reachable, deletes it locally and never publishes it first.
  bc_lc20_setup() { # <name> — a local ROW-1 claim and a reachable bare origin
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_lc20_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc20_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc20_origin"
  }
  bc_lc20_setup L20
  bc_run "$bc_base/L20" release ROW-1
  bc_expect_rc 0 "leg LC20/release: release of a still-local row with origin reachable -> rc 0"
  if git --git-dir="$bc_lc20_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg LC20/not-published: the released row was published to origin first"
  else
    bc_pass "leg LC20/not-published: origin holds no refs/claims/ROW-1 after the release"
  fi
  if git -C "$bc_base/L20" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_fail "leg LC20/local-gone: the local ref survived the release"
  else
    bc_pass "leg LC20/local-gone: the local ref is deleted"
  fi
  if bc_mutant LC20 LC20 's/continue;/:;/'; then
    bc_lc20_setup L20m
    bc_run_mut "$bc_base/L20m" release ROW-1
    case "$bc_out" in
      *"published to origin as refs/claims/ROW-1"*) bc_lc20_pubd=1 ;;
      *) bc_lc20_pubd=0 ;;
    esac
    if [ "$bc_rc" -eq 0 ] && [ "$bc_lc20_pubd" = 1 ]; then
      bc_pass "leg LC20/mutant: own-row-skip-dropped is KILLED (rc 0 and the released row was published to origin first, then released there)"
    else
      bc_fail "leg LC20/mutant: own-row-skip-dropped SURVIVED or the mutant run crashed (rc $bc_rc)"
    fi
  fi

  # LC21 — publish refuses a claimed-at or resumed-at later than now (they come from the local record).
  bc_lc21_setup() { # <name> <claimed-at> <extra blob line or empty> — a planted ROW9 whose board row is In Progress
    bc_mklocal "$1" "Session L" l@example.com
    bc_fixture_board_ip "$bc_base/$1/BACKLOG.md" ROW9 feat/l
    bc_lc21_blob=$(printf 'row: ROW9\nclaimant: %s\nbranch: feat/l\nclaimed-at: %s\nsession: s-20261108-aaaabbbb (declared)\n%s\n' "$bc_idl" "$2" "$3" | git -C "$bc_base/$1" hash-object -w --stdin)
    bc_lc21_tree=$(printf '100644 blob %s\tCLAIM\n' "$bc_lc21_blob" | git -C "$bc_base/$1" mktree)
    bc_lc21_commit=$(printf 'planted\n' | git -C "$bc_base/$1" commit-tree "$bc_lc21_tree")
    git -C "$bc_base/$1" update-ref refs/local-claims/ROW9 "$bc_lc21_commit"
    bc_lc21_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc21_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc21_origin"
  }
  bc_lc21_setup L21a 2999-01-01T00:00:00Z ''
  bc_run "$bc_base/L21a" publish
  bc_expect_rc 1 "leg LC21/claimed-at: a claimed-at in the future -> publish rc 1"
  bc_has "leg LC21/claimed-at: the sentence names the field" "ROW9 fails validation (claimed-at)"
  if git --git-dir="$bc_lc21_origin" rev-parse --verify -q refs/claims/ROW9 >/dev/null; then
    bc_fail "leg LC21/claimed-at: the future-dated claim reached origin"
  else
    bc_pass "leg LC21/claimed-at: nothing was pushed"
  fi
  bc_lc21_setup L21b 2026-01-01T00:00:00Z 'resumed-at: 2999-01-01T00:00:00Z'
  bc_run "$bc_base/L21b" publish
  bc_expect_rc 1 "leg LC21/resumed-at: a resumed-at in the future -> publish rc 1"
  bc_has "leg LC21/resumed-at: the sentence names the field" "ROW9 fails validation (resumed-at)"
  bc_lc21_setup L21c 2026-01-01T00:00:00Z 'resumed-at: 2026-01-02T00:00:00Z'
  bc_run "$bc_base/L21c" publish
  bc_expect_rc 0 "leg LC21/past: past timestamps, resumed-at included, publish rc 0 (the check is not unconditional)"
  if bc_mutant LC21 LC21 's/\[ -z "$_pr_bad" \] && bc_ts_future/false \&\& bc_ts_future/'; then
    bc_lc21_setup L21m 2999-01-01T00:00:00Z ''
    bc_run_mut "$bc_base/L21m" publish
    if [ "$bc_rc" -eq 0 ] && git --git-dir="$bc_lc21_origin" rev-parse --verify -q refs/claims/ROW9 >/dev/null; then
      bc_pass "leg LC21/mutant: future-check-dropped is KILLED (rc 0 and the future-dated claim reached origin)"
    else
      bc_fail "leg LC21/mutant: future-check-dropped SURVIVED or the mutant run crashed (rc $bc_rc)"
    fi
  fi

  # LC22 — publish needs a git identity: the published claimant comes from user.name and user.email.
  bc_mklocal L22 "Session L" l@example.com
  bc_run "$bc_base/L22" claim ROW-1 --branch feat/l
  bc_lc22_origin="$bc_base/lc22-origin.git"
  git init -q --bare "$bc_lc22_origin"
  git -C "$bc_base/L22" remote add origin "$bc_lc22_origin"
  git -C "$bc_base/L22" config --unset user.email
  bc_run "$bc_base/L22" publish
  bc_expect_rc 2 "leg LC22/identity: publish with no user.email -> rc 2"
  bc_has "leg LC22/identity: the claim's no-identity sentence" "no git identity (user.name / user.email)"
  if git --git-dir="$bc_lc22_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_fail "leg LC22/identity: something was pushed without an identity"
  else
    bc_pass "leg LC22/identity: nothing was pushed"
  fi
  if git -C "$bc_base/L22" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then
    bc_pass "leg LC22/identity: the local claim is kept"
  else
    bc_fail "leg LC22/identity: the local claim was deleted"
  fi
  # The release side: with no identity the handover warns and publishes nothing, then the local release itself refuses
  # (rc 1): the claim names 'Session L <l@example.com>', and with no email the releaser reads as 'Session L <>'.
  bc_lc22_setup() { # <name> — local ROW-1 and ROW-2, a reachable origin, then no user.email
    bc_mklocal "$1" "Session L" l@example.com
    bc_run "$bc_base/$1" claim ROW-1 --branch feat/l
    bc_run "$bc_base/$1" claim ROW-2 --branch feat/l
    bc_lc22r_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_lc22r_origin"
    git -C "$bc_base/$1" remote add origin "$bc_lc22r_origin"
    git -C "$bc_base/$1" config --unset user.email
  }
  bc_lc22_setup L22r
  bc_run "$bc_base/L22r" release ROW-1
  bc_expect_rc 1 "leg LC22/release: release with no user.email -> rc 1 (the handover warns and publishes nothing, then the local release is REFUSED)"
  bc_has "leg LC22/release: the no-identity warning" "release: no git identity (user.name / user.email)"
  bc_has "leg LC22/release: …and that the release goes on without publishing" "the local claims were not published; the release goes on"
  bc_has "leg LC22/release: the outcome is the holder refusal" "release: REFUSED"
  if git --git-dir="$bc_lc22r_origin" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
     || git --git-dir="$bc_lc22r_origin" rev-parse --verify -q refs/claims/ROW-2 >/dev/null; then
    bc_fail "leg LC22/release: something reached origin's refs/claims/* without an identity"
  else
    bc_pass "leg LC22/release: nothing reached origin's refs/claims/ROW-1 or ROW-2"
  fi
  if git -C "$bc_base/L22r" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null \
     && git -C "$bc_base/L22r" rev-parse --verify -q refs/local-claims/ROW-2 >/dev/null; then
    bc_pass "leg LC22/release: both local claims are kept (rc 1, outcome: refused, nothing published or deleted)"
  else
    bc_fail "leg LC22/release: a local claim was deleted"
  fi
  if bc_mutant LC22 LC22 's/if ! bc_have_identity/if false/'; then
    bc_lc22_setup L22m
    bc_run_mut "$bc_base/L22m" release ROW-1
    case "$bc_out" in
      *"ROW-2 fails validation (claimant)"*) bc_pass "leg LC22/mutant: identity-check-dropped is KILLED (the handover went on with no identity and tried to publish ROW-2; the claimant check alone held it back)" ;;
      *) bc_fail "leg LC22/mutant: identity-check-dropped SURVIVED or the mutant run crashed (rc $bc_rc); out=[$bc_out]" ;;
    esac
  fi

  # ---- legs (SWAS-905): the board path is the repository's, and `move` is the rest of the md flow ----------------------
  bc_today=$(date -u +%Y-%m-%d)
  # BB — the default board is <toplevel>/BACKLOG.md, whatever directory the verb is run from
  bc_mklocal BB "Session BB" bb@example.com
  mkdir -p "$bc_base/BB/sub"
  bc_btop=$(git -C "$bc_base/BB" rev-parse --show-toplevel)
  bc_run "$bc_base/BB/sub" claim ROW-1 --branch feat/bb
  bc_expect_rc 0 "leg BB/subdir: a claim run from a subdirectory -> rc 0"
  bc_has "leg BB/subdir: the verb names the repository's board by absolute path" "board: $bc_btop/BACKLOG.md"
  if [ "$(bc_in_sec "$bc_base/BB/BACKLOG.md" 'In Progress' ROW-1)" = 1 ] && [ ! -e "$bc_base/BB/sub/BACKLOG.md" ]; then
    bc_pass "leg BB/subdir: the row moved on the toplevel board and no board was made in the subdirectory"
  else bc_fail "leg BB/subdir: the claim did not edit <toplevel>/BACKLOG.md (or made a stray board)"; fi
  bc_fixture_board4 "$bc_base/BB/alt.md"
  if bc_out=$( cd "$bc_base/BB/sub" && BOARD_CLAIM_BOARD=alt.md sh "$BC_SELF" claim ROW-2 --branch feat/bb 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 0 "leg BB/relative: a relative BOARD_CLAIM_BOARD, run from a subdirectory -> rc 0"
  bc_has "leg BB/relative: it resolves against the toplevel and the verb prints that path" "board: $bc_btop/alt.md"
  if [ "$(bc_in_sec "$bc_base/BB/alt.md" 'In Progress' ROW-2)" = 1 ] && [ "$(bc_in_sec "$bc_base/BB/BACKLOG.md" 'In Progress' ROW-2)" = 0 ]; then
    bc_pass "leg BB/relative: the row moved on alt.md at the toplevel, and BACKLOG.md was left alone"
  else bc_fail "leg BB/relative: the relative board was not the one edited"; fi

  # ---- legs BC01-BC08 (SWAS-1291 P3a, S6a): contributor mode. Two more copies: one whose library answers contributor-definite, and
  # one with the REAL library (a clone with no remote answers `local`; a remote that is a path answers `contributor unverified url`).
  bc_mkcopy cdef contributor-definite; bc_cdef=$bc_copy_script
  bc_mkcopy real real; bc_real=$bc_copy_script
  bc_ck_state() { # <clone> -> every ref in the clone and on the shared remote, the board's cksum and the session dir listing
    { git -C "$1" for-each-ref; git --git-dir="$bc_remote_dir" for-each-ref; cksum < "$1/BACKLOG.md"; ls -A "$1/.kit-run" 2>/dev/null || echo no-kit-run; } 2>/dev/null
  }
  bc_ck_refuse() { # <label> <script> <clone> <args…> -> rc 12 and nothing changed
    _ckl=$1; _cks=$2; _ckc=$3; shift 3
    _ckb=$(bc_ck_state "$_ckc")
    bc_run_copy "$_cks" "$_ckc" "$@"
    _cka=$(bc_ck_state "$_ckc")
    if [ "$bc_rc" -eq 12 ] && [ "$_ckb" = "$_cka" ]; then bc_pass "leg $_ckl: refused rc 12, and no ref, board or session file changed"
    else bc_fail "leg $_ckl: rc=$bc_rc (wanted 12) or the state changed; out=[$bc_out]"; fi
  }
  bc_ck_run2() { # <script> <clone> <VAR=val> <VAR=val> <args…> -> bc_run with two environment settings
    _crs=$1; _crd=$2; _cr1=$3; _cr2=$4; shift 4
    if bc_out=$( cd "$_crd" && env "$_cr1" "$_cr2" sh "$_crs" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  }
  # BC01 — every writing verb is refused in a contributor-definite copy, rc 12, refs / board / session file unchanged
  bc_mkclone BC1 "Con Trib" c@example.com feat/bc1
  bc_ck_refuse "BC01/claim" "$bc_cdef" "$bc_base/BC1" claim ROW-1 --branch feat/bc1
  bc_has "leg BC02/message: the exact sentence (claim)" "claim: contributor mode (origin's default branch does not carry the kit) — claim refused: it pushes refs/claims/ROW-1 and writes .kit-run/session.id. Instead: assign yourself on the team's tracker."
  case "$bc_out" in
    *'!'*|*"dev clone"*|*"parent Q"*|*"KIT_"*) bc_fail "leg BC02/message: the sentence carries a forbidden word or an escape; out=[$bc_out]" ;;
    *) bc_pass "leg BC02/message: no exclamation mark, no dev-clone wording, no kit-only escape" ;;
  esac
  bc_ck_refuse "BC01/claim-ref" "$bc_cdef" "$bc_base/BC1" claim-ref ROW-1 --branch feat/bc1
  bc_ck_refuse "BC01/release" "$bc_cdef" "$bc_base/BC1" release ROW-1
  bc_ck_refuse "BC01/release-stale" "$bc_cdef" "$bc_base/BC1" release ROW-1 --stale
  bc_has "leg BC02/message: release --stale names itself" "release --stale: contributor mode"
  bc_ck_refuse "BC01/release-ref" "$bc_cdef" "$bc_base/BC1" release-ref ROW-1
  bc_ck_refuse "BC01/release-ref-stale" "$bc_cdef" "$bc_base/BC1" release-ref ROW-1 --stale
  bc_ck_refuse "BC01/move" "$bc_cdef" "$bc_base/BC1" move ROW-1 in-review --pr 1 --branch feat/bc1
  bc_ck_refuse "BC01/publish" "$bc_cdef" "$bc_base/BC1" publish
  # BC08 — the read-only verbs are not refused in that copy
  _ckb=$(bc_ck_state "$bc_base/BC1")
  bc_run_copy "$bc_cdef" "$bc_base/BC1" status
  if [ "$bc_rc" -ne 12 ] && [ "$_ckb" = "$(bc_ck_state "$bc_base/BC1")" ]; then bc_pass "leg BC08/status: status is not refused in a contributor copy (rc $bc_rc), state unchanged"
  else bc_fail "leg BC08/status: rc=$bc_rc or the state changed; out=[$bc_out]"; fi
  bc_run_copy "$bc_cdef" "$bc_base/BC1" check --all
  if [ "$bc_rc" -ne 12 ] && [ "$_ckb" = "$(bc_ck_state "$bc_base/BC1")" ]; then bc_pass "leg BC08/check: check is not refused in a contributor copy (rc $bc_rc), state unchanged"
  else bc_fail "leg BC08/check: rc=$bc_rc or the state changed; out=[$bc_out]"; fi
  if bc_mutant BC1m BC-GATE 's/return 12/return 0/' contributor-definite; then
    bc_run_mut "$bc_base/BC1" publish
    if [ "$bc_rc" -ne 12 ]; then bc_pass "leg BC01/mutant: judgement-dropped is KILLED (the contributor answer no longer refused: rc $bc_rc)"
    else bc_fail "leg BC01/mutant: judgement-dropped SURVIVED (still rc 12)"; fi
  fi

  # BC03 / BC04 — a board file that sits in ANOTHER repository (an absolute BOARD_CLAIM_BOARD) is judged on its own: the clone itself
  # answers `local` (no remote), the board's repository answers contributor (its remote is a path), so the claim is refused, the file untouched.
  bc_ck3_state() { { git -C "$bc_base/$1" for-each-ref; cksum < "$bc_base/$1X/BACKLOG.md"; cksum < "$bc_base/$1/BACKLOG.md"; ls -A "$bc_base/$1/.kit-run" 2>/dev/null || echo no-kit-run; } 2>/dev/null; }
  bc_ck3_setup() { # <name> — a no-remote clone <name> and a remote-backed repository <name>X holding the board
    bc_mklocal "$1" "Con Trib" c@example.com
    bc_mkclone "$1X" "Other Repo" o@example.com feat/bc3x
  }
  bc_ck3_setup BC3
  _ckb=$(bc_ck3_state BC3)
  bc_ck_run2 "$bc_real" "$bc_base/BC3" "BOARD_CLAIM_BOARD=$bc_base/BC3X/BACKLOG.md" BC_CK_NOP=1 claim ROW-1 --branch feat/bc3
  if [ "$bc_rc" -eq 12 ] && [ "$_ckb" = "$(bc_ck3_state BC3)" ]; then bc_pass "leg BC03/board-elsewhere: a board in a contributor repository is refused rc 12, the file and the clone unchanged"
  else bc_fail "leg BC03/board-elsewhere: rc=$bc_rc (wanted 12) or something changed; out=[$bc_out]"; fi
  bc_ck3_setup BC4
  _ckb=$(bc_ck3_state BC4)
  bc_ck_run2 "$bc_real" "$bc_base/BC4" "BOARD_CLAIM_BOARD=$bc_base/BC4X/BACKLOG.md" "GIT_CEILING_DIRECTORIES=$bc_base/BC4X" claim ROW-1 --branch feat/bc4
  if [ "$bc_rc" -eq 12 ] && [ "$_ckb" = "$(bc_ck3_state BC4)" ]; then bc_pass "leg BC04/ceiling: the same with GIT_CEILING_DIRECTORIES naming the board's repository: refused rc 12, the file unchanged"
  else bc_fail "leg BC04/ceiling: rc=$bc_rc (wanted 12) or something changed; out=[$bc_out]"; fi
  if bc_mutant BC3m BC-BOARD 's/return 12/return 0/' real; then
    bc_ck3_setup BC3m
    bc_ck_run2 "$bc_mut_script" "$bc_base/BC3m" "BOARD_CLAIM_BOARD=$bc_base/BC3mX/BACKLOG.md" BC_CK_NOP=1 claim ROW-1 --branch feat/bc3
    if [ "$bc_rc" -ne 12 ]; then bc_pass "leg BC03/mutant: board-judgement-dropped is KILLED (rc $bc_rc, not 12)"
    else bc_fail "leg BC03/mutant: board-judgement-dropped SURVIVED (still rc 12)"; fi
  fi

  # BC05 — `local` keeps SWAS-783's local claims; a reachable remote that git does not name (an insteadOf alias) is not a licence to push
  bc_ck5_setup() { # <name> — a no-remote clone holding a local ROW-1 claim, then an alias that makes `origin` reachable
    bc_mklocal "$1" "Con Trib" c@example.com
    bc_run_copy "$2" "$bc_base/$1" claim ROW-1 --branch feat/bc5
    bc_ck5_origin="$bc_base/$1-origin.git"
    git init -q --bare "$bc_ck5_origin"
    git -C "$bc_base/$1" config "url.$bc_ck5_origin.insteadOf" origin
  }
  bc_mklocal BC5 "Con Trib" c@example.com
  bc_run_copy "$bc_real" "$bc_base/BC5" claim ROW-1 --branch feat/bc5
  bc_expect_rc 0 "leg BC05/local-claim: a claim in a clone with no remote works under the real library -> rc 0"
  if git -C "$bc_base/BC5" rev-parse --verify -q refs/local-claims/ROW-1 >/dev/null; then bc_pass "leg BC05/local-claim: the local ref exists"
  else bc_fail "leg BC05/local-claim: no local ref"; fi
  bc_ck5_setup BC5b "$bc_real"
  _ckb="$(git -C "$bc_base/BC5b" for-each-ref; git --git-dir="$bc_ck5_origin" for-each-ref)"
  bc_run_copy "$bc_real" "$bc_base/BC5b" publish
  if [ "$bc_rc" -eq 12 ] && [ "$_ckb" = "$(git -C "$bc_base/BC5b" for-each-ref; git --git-dir="$bc_ck5_origin" for-each-ref)" ]; then
    bc_pass "leg BC05/push-refused: publish through an alias remote is refused rc 12, the local claim kept, nothing reached the remote"
  else bc_fail "leg BC05/push-refused: rc=$bc_rc (wanted 12) or a ref changed; out=[$bc_out]"; fi
  if bc_mutant BC5m BC-LOCALPUSH 's/\[ "$_ks" = reachable \] || return 0/return 0/' real; then
    bc_ck5_setup BC5m "$bc_mut_script"
    bc_run_mut "$bc_base/BC5m" publish
    if [ "$bc_rc" -ne 12 ]; then bc_pass "leg BC05/mutant: reachable-test-dropped is KILLED (rc $bc_rc, not 12)"
    else bc_fail "leg BC05/mutant: reachable-test-dropped SURVIVED (still rc 12)"; fi
  fi

  # BC06 — a TMPDIR inside a repository is refused by step 0 before anything is made there
  bc_mklocal BC6 "Con Trib" c@example.com
  mkdir -p "$bc_base/BC6/tmpd"
  bc_ck_run2 "$bc_real" "$bc_base/BC6" "TMPDIR=$bc_base/BC6/tmpd" BC_CK_NOP=1 check ROW-1
  if [ "$bc_rc" -eq 12 ] && [ -z "$(ls -A "$bc_base/BC6/tmpd" 2>/dev/null)" ]; then bc_pass "leg BC06/tmpdir: TMPDIR inside the repository -> rc 12 and board-claim.sh made no directory there"
  else bc_fail "leg BC06/tmpdir: rc=$bc_rc (wanted 12) or tmpd is not empty: [$(ls -A "$bc_base/BC6/tmpd" 2>/dev/null)]; out=[$bc_out]"; fi
  if bc_mutant BC6m BC-STEP0 's/.*/  if true; then :; else/' real; then
    bc_ck_run2 "$bc_mut_script" "$bc_base/BC6" "TMPDIR=$bc_base/BC6/tmpd" BC_CK_NOP=1 check ROW-1
    if [ "$bc_rc" -ne 12 ]; then bc_pass "leg BC06/mutant: step0-dropped is KILLED (rc $bc_rc, not 12)"
    else bc_fail "leg BC06/mutant: step0-dropped SURVIVED (still rc 12)"; fi
  fi

  # BC07 — BOARD_CLAIM_REMOTE given as a path or a URL answers `unverified url`, so the write is refused
  bc_mklocal BC7 "Con Trib" c@example.com
  bc_ck7_origin="$bc_base/bc7-origin.git"
  git init -q --bare "$bc_ck7_origin"
  _ckb=$(git -C "$bc_base/BC7" for-each-ref; git --git-dir="$bc_ck7_origin" for-each-ref)
  bc_ck_run2 "$bc_real" "$bc_base/BC7" "BOARD_CLAIM_REMOTE=$bc_ck7_origin" BC_CK_NOP=1 claim ROW-1 --branch feat/bc7
  if [ "$bc_rc" -eq 12 ] && [ "$_ckb" = "$(git -C "$bc_base/BC7" for-each-ref; git --git-dir="$bc_ck7_origin" for-each-ref)" ]; then bc_pass "leg BC07/remote-path: BOARD_CLAIM_REMOTE as a path -> rc 12, nothing changed"
  else bc_fail "leg BC07/remote-path: rc=$bc_rc (wanted 12) or a ref changed; out=[$bc_out]"; fi
  bc_has "leg BC07/remote-path: the sentence names the unread step" "could not be read: url"

  # BC09-BC13 (SWAS-1291 P3a, S6b): the pushes and the deciding reads run on the URL the probe tested; a push is re-checked right before it.
  # Fixture: a clone whose fetch URL (url) and push URL (pushurl) are two different bare repositories, both holding ROW-1's claim.
  bc_k9_setup() { # <name> <branch> [<claimant line>]
    bc_mkclone "$1" "Con Trib" c@example.com "$2"
    bc_k9_url="$bc_base/$1-url.git"; bc_k9_push="$bc_base/$1-push.git"
    git init -q --bare "$bc_k9_url"; git init -q --bare "$bc_k9_push"
    bc_origin_claim "$bc_k9_push" ROW-1 "${3:-Con Trib <c@example.com>}" "$2"
    git --git-dir="$bc_k9_url" fetch -q "$bc_k9_push" refs/claims/ROW-1:refs/claims/ROW-1
    git -C "$bc_base/$1" remote set-url origin "$bc_k9_url"
    git -C "$bc_base/$1" config remote.origin.pushurl "$bc_k9_push"
  }
  bc_k9_urefs() { git --git-dir="$bc_k9_url" for-each-ref; }
  bc_k9_prefs() { git --git-dir="$bc_k9_push" for-each-ref; }
  # BC09 — a cold resume reads and pushes on the push URL (the tested one); the fetch URL receives nothing
  bc_k9_setup BC9 feat/bc9
  bc_k9_u0=$(bc_k9_urefs); bc_k9_old=$(git --git-dir="$bc_k9_push" rev-parse refs/claims/ROW-1)
  bc_run "$bc_base/BC9" claim ROW-1 --branch feat/bc9
  bc_expect_rc 0 "leg BC09/resume: a cold resume with url and pushurl apart -> rc 0"
  bc_has "leg BC09/resume: it says it resumed" "RESUMED on"
  if [ "$(git --git-dir="$bc_k9_push" rev-parse refs/claims/ROW-1^ 2>/dev/null)" = "$bc_k9_old" ] && [ "$bc_k9_u0" = "$(bc_k9_urefs)" ]; then
    bc_pass "leg BC09/resume: the child commit landed on the push URL and the fetch URL's refs are unchanged"
  else bc_fail "leg BC09/resume: the push did not land on the push URL only; url refs=[$(bc_k9_urefs)]"; fi
  if bc_mutant BC9m BC-F2URL 's/kit_mode_git "$_fd" push origin/git -C "$_fd" push "$(bc_remote_url)"/'; then
    bc_k9_setup BC9m feat/bc9m
    bc_k9_u0=$(bc_k9_urefs)
    bc_run_mut "$bc_base/BC9m" claim ROW-1 --branch feat/bc9m
    if [ "$bc_k9_u0" != "$(bc_k9_urefs)" ]; then bc_pass "leg BC09/mutant: push-to-the-fetch-URL is KILLED (the fetch URL's refs moved)"
    else bc_fail "leg BC09/mutant: push-to-the-fetch-URL SURVIVED (the fetch URL's refs are unchanged, rc $bc_rc)"; fi
  fi
  # BC10 — the resume commit is unsigned in a clone that signs every commit (the probe's config copy drops gpgsign and gpg.*)
  bc_k9_setup BC10 feat/bc10
  printf '#!/bin/sh\n: > "%s"\nexit 1\n' "$bc_base/gpg-called" > "$bc_base/fakegpg.sh"; chmod +x "$bc_base/fakegpg.sh"
  git -C "$bc_base/BC10" config commit.gpgsign true
  git -C "$bc_base/BC10" config gpg.program "$bc_base/fakegpg.sh"
  bc_run "$bc_base/BC10" claim ROW-1 --branch feat/bc10
  bc_expect_rc 0 "leg BC10/unsigned: a cold resume in a commit.gpgsign=true clone -> rc 0"
  if ! git --git-dir="$bc_k9_push" cat-file commit refs/claims/ROW-1 | grep -q '^gpgsig' && [ ! -e "$bc_base/gpg-called" ]; then
    bc_pass "leg BC10/unsigned: the resume commit carries no signature and the signing program never ran"
  else bc_fail "leg BC10/unsigned: the resume commit was signed or the signing program ran"; fi
  # BC11 — release --stale (forced): the claims-log entry is pushed on the push URL too, and the claim is deleted there
  bc_k9_setup BC11 feat/bc11 'Other One <o@example.com>'
  bc_k9_u0=$(bc_k9_urefs)
  bc_run_force "$bc_base/BC11" 'cell BC11 forced release' release ROW-1 --stale
  bc_expect_rc 0 "leg BC11/release-stale: a forced release --stale with url and pushurl apart -> rc 0"
  if git --git-dir="$bc_k9_push" rev-parse --verify -q refs/claims-log/ROW-1 >/dev/null && ! git --git-dir="$bc_k9_push" rev-parse --verify -q refs/claims/ROW-1 >/dev/null \
     && [ "$bc_k9_u0" = "$(bc_k9_urefs)" ]; then
    bc_pass "leg BC11/release-stale: the record is on the push URL, the claim is gone there, and the fetch URL's refs are unchanged"
  else bc_fail "leg BC11/release-stale: push refs=[$(bc_k9_prefs)] url refs=[$(bc_k9_urefs)]; out=[$bc_out]"; fi
  # BC12 / BC13 — the re-check. A copy whose SECOND kit_mode_load first changes the clone: between the judgement and the push, origin's URL changes (BC12),
  # or a receivepack is added to origin (BC13). Each refuses rc 12 with the sentence and moves nothing.
  bc_k12_swap() { # <lib path> <counter file> <mutation command>
    sed 's/^kit_mode_load() {$/_km_load_orig() {/' "$1" > "$1.2"
    printf '%s\n' 'kit_mode_load() {' "  if [ -f '$2' ]; then $3; else : > '$2'; fi" '  _km_load_orig "$@"' '}' >> "$1.2"
    mv "$1.2" "$1"
  }
  bc_k12_setup() { # <name> — a clone of an empty bare remote (url only), a second empty bare to move origin to, and this copy's counter
    bc_mkclone "$1" "Con Trib" c@example.com "feat/$1"
    bc_k12_url="$bc_base/$1-url.git"; bc_k12_other="$bc_base/$1-other.git"
    git init -q --bare "$bc_k12_url"; git init -q --bare "$bc_k12_other"
    git -C "$bc_base/$1" remote set-url origin "$bc_k12_url"
  }
  bc_k12_state() { # <name> -> the clone's refs, both bares' refs, the board
    { git -C "$bc_base/$1" for-each-ref; git --git-dir="$bc_k12_url" for-each-ref; git --git-dir="$bc_k12_other" for-each-ref; cksum < "$bc_base/$1/BACKLOG.md"; } 2>/dev/null
  }
  bc_k12_check() { # <label> <step> — rc 12, the sentence, nothing moved (<before> in bc_k12_b)
    bc_expect_rc 12 "leg $1: refused rc 12"
    bc_has "leg $1: the sentence names the step" "contributor mode (origin's default branch does not carry the kit, or: could not be read: $2) — "
    if [ "$bc_k12_b" = "$(bc_k12_state "$3")" ]; then bc_pass "leg $1: no ref, clone ref or board changed"
    else bc_fail "leg $1: something changed"; fi
  }
  bc_mkcopy c12 adopted
  bc_k12_setup BC12
  bc_k12_swap "$(dirname -- "$bc_copy_script")/kit-mode-lib.sh" "$bc_base/BC12.cnt" "git -C '$bc_base/BC12' config remote.origin.url '$bc_k12_other'"
  bc_k12_b=$(bc_k12_state BC12)
  bc_run_copy "$bc_copy_script" "$bc_base/BC12" claim ROW-1 --branch feat/BC12
  bc_k12_check "BC12/url-changed" url BC12
  # the mutant keeps the call (the clone still changes under it) and drops its verdict
  if bc_mutant BC12m BC-RECHECK 's#if \(kit_mode_recheck .*\); then return 0; fi#\1 >/dev/null; return 0#'; then
    bc_k12_setup BC12m
    bc_k12_swap "$(dirname -- "$bc_mut_script")/kit-mode-lib.sh" "$bc_base/BC12m.cnt" "git -C '$bc_base/BC12m' config remote.origin.url '$bc_k12_other'"
    bc_run_mut "$bc_base/BC12m" claim ROW-1 --branch feat/BC12m
    if [ "$bc_rc" -ne 12 ] && git --git-dir="$bc_k12_other" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then bc_pass "leg BC12/mutant: recheck-dropped is KILLED (the claim reached the URL origin was moved to, rc $bc_rc)"
    else bc_fail "leg BC12/mutant: recheck-dropped SURVIVED (rc $bc_rc)"; fi
  fi
  bc_mkcopy c13 adopted
  bc_k9_setup BC13 feat/BC13
  bc_k12_url=$bc_k9_url; bc_k12_other=$bc_k9_push
  bc_k12_swap "$(dirname -- "$bc_copy_script")/kit-mode-lib.sh" "$bc_base/BC13.cnt" "git -C '$bc_base/BC13' config remote.origin.receivepack /bin/true"
  bc_k12_b=$(bc_k12_state BC13)
  bc_run_copy "$bc_copy_script" "$bc_base/BC13" claim ROW-1 --branch feat/BC13
  bc_k12_check "BC13/receivepack-added" config BC13
  if bc_mutant BC13m BC-RECHECK 's#if \(kit_mode_recheck .*\); then return 0; fi#\1 >/dev/null; return 0#'; then
    bc_k9_setup BC13m feat/BC13m
    bc_k9_old=$(git --git-dir="$bc_k9_push" rev-parse refs/claims/ROW-1)
    bc_k12_swap "$(dirname -- "$bc_mut_script")/kit-mode-lib.sh" "$bc_base/BC13m.cnt" "git -C '$bc_base/BC13m' config remote.origin.receivepack /bin/true"
    bc_run_mut "$bc_base/BC13m" claim ROW-1 --branch feat/BC13m
    if [ "$bc_rc" -ne 12 ] && [ "$(git --git-dir="$bc_k9_push" rev-parse refs/claims/ROW-1)" != "$bc_k9_old" ]; then bc_pass "leg BC13/mutant: recheck-dropped is KILLED (the resume pushed past the added receivepack, rc $bc_rc)"
    else bc_fail "leg BC13/mutant: recheck-dropped SURVIVED (rc $bc_rc)"; fi
  fi

  # M — `move` on a remote-backed clone. MV-2/3/4 carry claim refs on the bare remote; MV-2 is Move One's on feat/m1.
  bc_mkclone M "Move One" m1@example.com feat/m1
  bc_mv_rev=$(printf '%s\n%s' '| Item | Reviewer | PR |' '|------|----------|----|')
  bc_mv_done=$(printf '%s\n%s\n%s' '| Item | Closed | Retro/outcome |' '|------|--------|---------------|' '| `MV-7` — in two places | 2026-11-01 | dup |')
  bc_fixture_board_mv "$bc_base/M/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  bc_mtop=$(git -C "$bc_base/M" rev-parse --show-toplevel)
  bc_origin_claim "$bc_remote_dir" MV-2 'Move One <m1@example.com>' feat/m1
  bc_origin_claim "$bc_remote_dir" MV-3 'Other One <o@example.com>' feat/o
  bc_origin_claim "$bc_remote_dir" MV-4 'Move One <m1@example.com>' feat/other
  bc_mv_refuse() { # <label> <rc> <needle> <args…>: refused with that rc, the sentence carries <needle>, the board is byte-unchanged
    _mrl=$1; _mrr=$2; _mrn=$3; shift 3
    cp "$bc_base/M/BACKLOG.md" "$bc_base/M.snap"
    bc_run "$bc_base/M" move "$@"
    if [ "$bc_rc" -eq "$_mrr" ] && cmp -s "$bc_base/M/BACKLOG.md" "$bc_base/M.snap"; then bc_pass "leg MV/$_mrl: refused rc $_mrr, the board is byte-unchanged"
    else bc_fail "leg MV/$_mrl: rc=$bc_rc (wanted $_mrr) or the board changed; out=[$bc_out]"; fi
    bc_has "leg MV/$_mrl: the sentence names the cause" "$_mrn"
  }
  # the states that are not md moves
  bc_mv_refuse in-progress 2 'use `claim`' MV-1 in-progress --branch feat/m1
  bc_mv_refuse ready 2 'hand-edit the row back to Ready and run `release`' MV-1 ready --branch feat/m1
  bc_mv_refuse released 2 'hand-edit it in the release PR' MV-1 released --branch feat/m1
  bc_mv_refuse backlog 2 'not an md move target' MV-1 backlog --branch feat/m1
  # the board's own refusals name the row and the section
  bc_mv_refuse not-found 2 'no row `NOPE-1`' NOPE-1 in-review --pr 1087 --branch feat/m1
  bc_mv_refuse two-places 2 'more than one place' MV-7 in-review --pr 1087 --branch feat/m1
  bc_has "leg MV/two-places: it names both sections" "In Progress, Done"
  bc_mv_refuse source-ready 2 'sits in Ready' MV-9 in-review --pr 1087 --branch feat/m1
  bc_mv_refuse in-review-text 2 'takes no cell text' MV-1 in-review --cell-text 'x' --branch feat/m1
  # the cell text rule, on a direct call (board.sh's file rule runs first on the front door)
  bc_mv_refuse text-missing 2 'one line of 1-300 bytes' MV-1 'done' --branch feat/m1
  bc_mv_refuse text-two-lines 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'one\ntwo')" --branch feat/m1
  bc_mv_refuse text-backtick 2 'one line of 1-300 bytes' MV-1 'done' --cell-text 'a`b' --branch feat/m1
  bc_mv_refuse text-backslash 2 'one line of 1-300 bytes' MV-1 'done' --cell-text 'a\b' --branch feat/m1
  bc_mv_refuse text-control 2 'one line of 1-300 bytes' MV-1 blocked --cell-text "$(printf 'a\033b')" --branch feat/m1
  bc_mv_refuse text-301 2 'one line of 1-300 bytes' MV-1 blocked --cell-text "$(awk 'BEGIN { for (i = 0; i < 301; i++) printf "T" }')" --branch feat/m1
  # ownership: another holder is named, the same claimant on ANOTHER branch is refused, an unreachable remote refuses
  bc_mv_refuse holder 3 'Other One' MV-3 in-review --pr 1087 --branch feat/m1
  bc_mv_refuse holder-other-branch 3 'feat/other' MV-4 in-review --pr 1087 --branch feat/m1
  cp "$bc_base/M/BACKLOG.md" "$bc_base/M.snap"
  bc_run_badremote "$bc_base/M" move MV-5 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 2 "leg MV/unreachable: an unreachable remote refuses (the holder cannot be read) -> rc 2"
  bc_has "leg MV/unreachable: the refusal says so" "cannot reach"
  if cmp -s "$bc_base/M/BACKLOG.md" "$bc_base/M.snap"; then bc_pass "leg MV/unreachable: the board is byte-unchanged"
  else bc_fail "leg MV/unreachable: the board changed"; fi
  # the moves themselves: an absent claim moves; a claim held by this claimant on this branch moves
  bc_run "$bc_base/M" move MV-1 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 0 "leg MV/absent-claim: a row with no claim ref moves to In Review -> rc 0"
  bc_has "leg MV/absent-claim: the verb prints the absolute board path" "board: $bc_mtop/BACKLOG.md"
  if [ "$(bc_in_sec "$bc_base/M/BACKLOG.md" 'In Review' MV-1)" = 1 ] && [ "$(bc_in_sec "$bc_base/M/BACKLOG.md" 'In Progress' MV-1)" = 0 ] \
     && grep -qF '| `MV-1` — carry me | — | #1087 |' "$bc_base/M/BACKLOG.md"; then
    bc_pass "leg MV/absent-claim: MV-1 is in In Review once, out of In Progress, Item kept whole, Reviewer is — and the PR cell is #1087"
  else bc_fail "leg MV/absent-claim: the new row is wrong; board=[$(cat "$bc_base/M/BACKLOG.md")]"; fi
  bc_run "$bc_base/M" move MV-2 'done' --cell-text 'ships a|b' --branch feat/m1
  bc_expect_rc 0 "leg MV/own-claim: a claim held by this claimant on this branch moves -> rc 0"
  bc_mvline=$(grep -F '`MV-2`' "$bc_base/M/BACKLOG.md" | head -1)
  if [ "$bc_mvline" = "| \`MV-2\` — carry \\| pipe | $bc_today | ships a\\|b |" ] && [ "$(bc_v_ncols "$bc_mvline")" = 3 ]; then
    bc_pass "leg MV/done: Closed is today (UTC), Retro/outcome is the text with its pipe escaped, the escaped-pipe Item is carried whole, three columns"
  else bc_fail "leg MV/done: the Done row is wrong: [$bc_mvline]"; fi
  bc_run "$bc_base/M" move MV-6 blocked --cell-text 'waiting on the vendor' --branch feat/m1
  bc_expect_rc 0 "leg MV/blocked: a row moves to Blocked -> rc 0"
  if grep -qF "| \`MV-6\` — to be blocked | waiting on the vendor | $bc_today | — |" "$bc_base/M/BACKLOG.md"; then
    bc_pass "leg MV/blocked: Blocked on is the text, Since is today, Event-retro link is —"
  else bc_fail "leg MV/blocked: the Blocked row is wrong; board=[$(cat "$bc_base/M/BACKLOG.md")]"; fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/MV-2 2>/dev/null || true
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/MV-3 2>/dev/null || true
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/MV-4 2>/dev/null || true

  # M2 — target tables: a `None.` section is rebuilt from the template's header; a target that will not parse refuses
  bc_mkclone M2 "Move One" m1@example.com feat/m1
  bc_mv2_refuse() { # <label> <needle> <review-body> <done-body> <state>: the target will not parse -> rc 2, board byte-unchanged
    bc_fixture_board_mv "$bc_base/M2/BACKLOG.md" "$3" "$4"
    cp "$bc_base/M2/BACKLOG.md" "$bc_base/M2.snap"
    if [ "$5" = in-review ]; then bc_run "$bc_base/M2" move MV-1 in-review --pr 1087 --branch feat/m1
    else bc_run "$bc_base/M2" move MV-1 "$5" --cell-text 'x' --branch feat/m1; fi
    if [ "$bc_rc" -eq 2 ] && cmp -s "$bc_base/M2/BACKLOG.md" "$bc_base/M2.snap"; then bc_pass "leg MV/parse-$1: refused rc 2, the board is byte-unchanged"
    else bc_fail "leg MV/parse-$1: rc=$bc_rc or the board changed; out=[$bc_out]"; fi
    bc_has "leg MV/parse-$1: the sentence names the section" "$2"
  }
  bc_mv2_refuse no-table 'In Review section on' 'Nothing here, prose only.' "$bc_mv_done" in-review
  bc_mv2_refuse no-separator 'In Review table on' '| Item | Reviewer | PR |' "$bc_mv_done" in-review
  bc_mv2_refuse no-column 'no `Retro/outcome` column' "$bc_mv_rev" "$(printf '%s\n%s' '| Item | Closed |' '|------|--------|')" 'done'
  bc_fixture_board_mv "$bc_base/M2/BACKLOG.md" "$bc_mv_rev" 'None.'
  bc_run "$bc_base/M2" move MV-1 'done' --cell-text 'closed from None' --branch feat/m1
  bc_expect_rc 0 "leg MV/none: a Done section written as None. takes the move -> rc 0"
  bc_has "leg MV/none: the move says it rebuilt the table" "rebuilt from the template's header"
  if [ "$(bc_in_sec "$bc_base/M2/BACKLOG.md" Done MV-1)" = 1 ] && grep -qxF '| Item | Closed | Retro/outcome |' "$bc_base/M2/BACKLOG.md" \
     && ! grep -qxF 'None.' "$bc_base/M2/BACKLOG.md"; then
    bc_pass "leg MV/none: Done now has the template's header, a separator and the row, and the None. line is gone"
  else bc_fail "leg MV/none: the rebuilt Done is wrong; board=[$(cat "$bc_base/M2/BACKLOG.md")]"; fi

  # ML — no remote yet: the local claim namespace is read the same way
  bc_mklocal ML "Move One" m1@example.com
  git -C "$bc_base/ML" symbolic-ref HEAD refs/heads/feat/m1
  bc_fixture_board_mv "$bc_base/ML/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  bc_plantlocal ML MV-3 'Other One <o@example.com>' feat/o
  bc_plantlocal ML MV-2 'Move One <m1@example.com>' feat/m1
  cp "$bc_base/ML/BACKLOG.md" "$bc_base/ML.snap"
  bc_run "$bc_base/ML" move MV-3 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 3 "leg MV/local-holder: a local claim held by someone else refuses -> rc 3"
  bc_has "leg MV/local-holder: it names the holder" "Other One"
  if cmp -s "$bc_base/ML/BACKLOG.md" "$bc_base/ML.snap"; then bc_pass "leg MV/local-holder: the board is byte-unchanged"
  else bc_fail "leg MV/local-holder: the board changed"; fi
  bc_run "$bc_base/ML" move MV-2 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 0 "leg MV/local-own: a local claim held by this claimant on this branch moves -> rc 0"

  # ---- legs (SWAS-905 review round 1) --------------------------------------------------------------------------------------
  # S4 — the cell text, one class each, on a direct call: a C1 control, a bidi override, a bidi isolate, U+2028, U+2029, invalid UTF-8
  bc_mv_refuse text-c1 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\302\205b')" --branch feat/m1
  bc_mv_refuse text-bidi-override 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\200\256b')" --branch feat/m1
  bc_mv_refuse text-bidi-isolate 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\201\247b')" --branch feat/m1
  bc_mv_refuse text-line-separator 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\200\250b')" --branch feat/m1
  bc_mv_refuse text-paragraph-separator 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\200\251b')" --branch feat/m1
  bc_mv_refuse text-invalid-utf8 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\377\376b')" --branch feat/m1
  # ...and a failed sed is a refusal: a `sed` that exits 1 comes first on PATH, and the row must not be written with a blank cell
  mkdir -p "$bc_base/sedfail"
  printf '#!/bin/sh\nexit 1\n' > "$bc_base/sedfail/sed"; chmod +x "$bc_base/sedfail/sed"
  bc_mkclone H "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/H/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  cp "$bc_base/H/BACKLOG.md" "$bc_base/H.snap"
  if bc_out=$( cd "$bc_base/H" && PATH="$bc_base/sedfail:$PATH" sh "$BC_SELF" move MV-1 'done' --cell-text 'closed' --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  if [ "$bc_rc" -ne 0 ] && cmp -s "$bc_base/H/BACKLOG.md" "$bc_base/H.snap"; then bc_pass "leg MV/sed-failed: a sed that fails is a refusal (rc $bc_rc) and the board is byte-unchanged"
  else bc_fail "leg MV/sed-failed: rc=$bc_rc or the board changed; out=[$bc_out]"; fi
  # a non-ASCII text that IS valid UTF-8 passes (the UTF-8 and bidi checks are not unconditional)
  bc_run "$bc_base/H" move MV-6 blocked --cell-text 'waiting on café ✓' --branch feat/m1
  bc_expect_rc 0 "leg MV/text-utf8-ok: valid non-ASCII UTF-8 is admitted -> rc 0"
  if grep -qF '| waiting on café ✓ |' "$bc_base/H/BACKLOG.md"; then bc_pass "leg MV/text-utf8-ok: the non-ASCII text is written as given"
  else bc_fail "leg MV/text-utf8-ok: the text was not written; board=[$(cat "$bc_base/H/BACKLOG.md")]"; fi
  # S1 — a symlinked board and a hard-linked board are refused and nothing moves; no temp file is left beside the board
  bc_mkclone HS "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HS/real.md" "$bc_mv_rev" "$bc_mv_done"
  ln -sf real.md "$bc_base/HS/BACKLOG.md"
  cp "$bc_base/HS/real.md" "$bc_base/HS.snap"
  bc_run "$bc_base/HS" move MV-1 in-review --pr 1087 --branch feat/m1
  if [ "$bc_rc" -ne 0 ] && [ -L "$bc_base/HS/BACKLOG.md" ] && cmp -s "$bc_base/HS/real.md" "$bc_base/HS.snap" \
     && [ -z "$(ls "$bc_base"/HS/BACKLOG.md.* 2>/dev/null)" ]; then
    bc_pass "leg MV/symlink-board: a symlinked board is refused (rc $bc_rc), stays a symlink, its target is byte-unchanged, no temp file is left"
  else bc_fail "leg MV/symlink-board: rc=$bc_rc out=[$bc_out]"; fi
  bc_has "leg MV/symlink-board: the sentence says symlink" "symlink"
  bc_mkclone HL "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HL/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  ln "$bc_base/HL/BACKLOG.md" "$bc_base/HL-second-name.md"
  cp "$bc_base/HL/BACKLOG.md" "$bc_base/HL.snap"
  bc_run "$bc_base/HL" move MV-1 in-review --pr 1087 --branch feat/m1
  if [ "$bc_rc" -ne 0 ] && cmp -s "$bc_base/HL/BACKLOG.md" "$bc_base/HL.snap" && cmp -s "$bc_base/HL-second-name.md" "$bc_base/HL.snap" \
     && [ -z "$(ls "$bc_base"/HL/BACKLOG.md.* 2>/dev/null)" ]; then
    bc_pass "leg MV/hardlink-board: a hard-linked board is refused (rc $bc_rc), both names are byte-unchanged, no temp file is left"
  else bc_fail "leg MV/hardlink-board: rc=$bc_rc out=[$bc_out]"; fi
  bc_has "leg MV/hardlink-board: the sentence says link count" "link count"
  # S2 — the lease: a checkout that opted in refuses a move with no holder's token (and with a made-up one), before it reads the board
  bc_mkclone HK "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HK/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  git -C "$bc_base/HK" config kit.checkoutLease true
  cp "$bc_base/HK/BACKLOG.md" "$bc_base/HK.snap"
  bc_run "$bc_base/HK" move MV-1 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 5 "leg MV/lease: a checkout that opted in to the lease refuses a move with no token -> rc 5"
  bc_has "leg MV/lease: the gate's sentence names the move" "move: REFUSED"
  bc_run "$bc_base/HK" move MV-1 in-review --pr 1087 --branch feat/m1 --lease-token 0123456789abcdef0123456789abcdef01234567
  bc_expect_rc 5 "leg MV/lease: a made-up token is refused too -> rc 5"
  if cmp -s "$bc_base/HK/BACKLOG.md" "$bc_base/HK.snap"; then bc_pass "leg MV/lease: the board is byte-unchanged"
  else bc_fail "leg MV/lease: the board changed"; fi
  # S3 — the row line read is re-checked at the write: a board that changed between the read and the write is refused
  bc_fixture_board_mv "$bc_base/swap.md" "$bc_mv_rev" "$bc_mv_done"
  bc_sl=$(bc_row_line "$bc_base/swap.md" 'In Progress' MV-1)
  bc_srow=$(awk -v n="$bc_sl" 'NR==n' "$bc_base/swap.md")
  bc_sb=$(bc_section_bounds "$bc_base/swap.md" 'In Review')
  { printf '<!-- a line added after the read -->\n'; cat "$bc_base/swap.md"; } > "$bc_base/swap2.md"
  mv "$bc_base/swap2.md" "$bc_base/swap.md"
  cp "$bc_base/swap.md" "$bc_base/swap.snap"
  bc_ck=$(bc_board_cksum "$bc_base/swap.md")   # taken AFTER the shift, so only the row-text check can refuse this one
  if bc_table_swap "$bc_base/swap.md" "$bc_sl" "${bc_sb#* }" '| `MV-1` — carry me | — | — |' 0 "$bc_srow" "$bc_ck" 2>/dev/null; then bc_swrc=0; else bc_swrc=$?; fi
  if [ "$bc_swrc" -ne 0 ] && cmp -s "$bc_base/swap.md" "$bc_base/swap.snap" && [ -z "$(ls "$bc_base"/swap.md.* 2>/dev/null)" ]; then
    bc_pass "leg MV/stale-read: the row line moved after the read -> the swap is refused (rc $bc_swrc), the board is byte-unchanged, no temp file is left"
  else bc_fail "leg MV/stale-read: rc=$bc_swrc, or the board changed, or a temp file is left"; fi
  # ...and the same swap with the board as it was read goes through (the refusal above is not unconditional)
  bc_fixture_board_mv "$bc_base/swap.md" "$bc_mv_rev" "$bc_mv_done"
  bc_ck=$(bc_board_cksum "$bc_base/swap.md")
  if bc_table_swap "$bc_base/swap.md" "$bc_sl" "${bc_sb#* }" '| `MV-1` — carry me | — | — |' 0 "$bc_srow" "$bc_ck" 2>/dev/null; then bc_swrc=0; else bc_swrc=$?; fi
  if [ "$bc_swrc" -eq 0 ] && [ "$(bc_in_sec "$bc_base/swap.md" 'In Review' MV-1)" = 1 ] && [ "$(bc_in_sec "$bc_base/swap.md" 'In Progress' MV-1)" = 0 ]; then
    bc_pass "leg MV/stale-read: with the board as it was read, the swap writes (control)"
  else bc_fail "leg MV/stale-read: the control swap failed (rc $bc_swrc)"; fi
  # S5 — containment: an absolute board outside the toplevel and a `../x` board are refused, and the outside file is untouched
  bc_mkclone HC "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/outside.md" "$bc_mv_rev" "$bc_mv_done"
  bc_fixture_board_mv "$bc_base/x.md" "$bc_mv_rev" "$bc_mv_done"
  cp "$bc_base/outside.md" "$bc_base/outside.snap"
  if bc_out=$( cd "$bc_base/HC" && BOARD_CLAIM_BOARD="$bc_base/outside.md" sh "$BC_SELF" move MV-1 in-review --pr 1087 --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  if [ "$bc_rc" -eq 2 ] && cmp -s "$bc_base/outside.md" "$bc_base/outside.snap"; then bc_pass "leg MV/contain-absolute: an absolute BOARD_CLAIM_BOARD outside the toplevel is refused (rc 2), the file is untouched"
  else bc_fail "leg MV/contain-absolute: rc=$bc_rc out=[$bc_out]"; fi
  bc_has "leg MV/contain-absolute: the sentence says toplevel" "toplevel"
  cp "$bc_base/x.md" "$bc_base/x.snap"
  if bc_out=$( cd "$bc_base/HC" && BOARD_CLAIM_BOARD="../x.md" sh "$BC_SELF" move MV-1 in-review --pr 1087 --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  if [ "$bc_rc" -eq 2 ] && cmp -s "$bc_base/x.md" "$bc_base/x.snap"; then bc_pass "leg MV/contain-dotdot: BOARD_CLAIM_BOARD=../x.md is refused (rc 2), the file is untouched"
  else bc_fail "leg MV/contain-dotdot: rc=$bc_rc out=[$bc_out]"; fi
  # S8 — never on the default branch: main and master with no <remote>/HEAD, and whatever <remote>/HEAD names when it is set
  # R2-1 / S2-3: the branch is the CHECKED-OUT one. Each clone below has its own HEAD, and the default branch is `<remote>/HEAD`; with none,
  # main and master are refused by name; init.defaultBranch is not read.
  bc_dflt() { # <name> <HEAD branch> <expected rc> <needle> <args…>: a clone on that branch with the fixture board; run move; rc, sentence, board unchanged on a refusal
    _dn=$1; _dh=$2; _dr=$3; _dd=$4; shift 4
    bc_mkclone "$_dn" "Move One" m1@example.com "$_dh"
    bc_fixture_board_mv "$bc_base/$_dn/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
    # the clone of the (by now non-empty) fixture remote may carry origin/HEAD; each leg states its own, so start with none
    git -C "$bc_base/$_dn" symbolic-ref --delete refs/remotes/origin/HEAD >/dev/null 2>&1 || true
    if [ -n "${bc_dcfg:-}" ]; then git -C "$bc_base/$_dn" config $bc_dcfg; fi
    if [ -n "${bc_dref:-}" ]; then git -C "$bc_base/$_dn" symbolic-ref refs/remotes/origin/HEAD "$bc_dref"; fi
    cp "$bc_base/$_dn/BACKLOG.md" "$bc_base/$_dn.snap"
    # independent of the user's global and system git config (the selftest already sets GIT_CONFIG_GLOBAL and GIT_CONFIG_SYSTEM to /dev/null)
    GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
    bc_run "$bc_base/$_dn" move MV-1 in-review --pr 1087 "$@"
    unset GIT_CONFIG_NOSYSTEM
    bc_expect_rc "$_dr" "leg MV/default-$_dn: HEAD $_dh, $* -> rc $_dr"
    [ -z "$_dd" ] || bc_has "leg MV/default-$_dn: the sentence names the cause" "$_dd"
    if [ "$_dr" != 0 ]; then
      if cmp -s "$bc_base/$_dn/BACKLOG.md" "$bc_base/$_dn.snap"; then bc_pass "leg MV/default-$_dn: the board is byte-unchanged"
      else bc_fail "leg MV/default-$_dn: the board changed"; fi
    fi
  }
  bc_dcfg=''; bc_dref=''
  bc_dflt HDa main 2 'default branch' --branch main
  bc_has "leg MV/default-HDa: the sentence points at the slice branch" "slice branch"
  bc_dflt HDb main 2 'is not the checked-out branch' --branch feat/x
  bc_dflt HDc main 2 'default branch'
  bc_dref=refs/remotes/origin/trunk
  bc_dflt HDd trunk 2 'default branch' --branch trunk
  bc_dflt HDe main 0 '' --branch main
  # no <remote>/HEAD: master and main are refused by name (the sentence tells how to set the head), a slice branch is admitted, and
  # init.defaultBranch is NOT read (here it names the slice branch itself, which must still be admitted)
  bc_dref=''; bc_dcfg=''
  bc_dflt HDf master 2 'git remote set-head' --branch master
  bc_dflt HDi feat/x 0 '' --branch feat/x
  bc_dcfg='init.defaultBranch feat/y'
  bc_dflt HDg feat/y 0 '' --branch feat/y
  bc_dcfg=''
  # a detached HEAD is refused (a real commit is needed to detach)
  bc_mklocal HDh "Move One" m1@example.com
  bc_fixture_board_mv "$bc_base/HDh/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  git -C "$bc_base/HDh" checkout -q --detach
  cp "$bc_base/HDh/BACKLOG.md" "$bc_base/HDh.snap"
  bc_run "$bc_base/HDh" move MV-1 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 2 "leg MV/default-HDh: a detached HEAD is refused -> rc 2"
  bc_has "leg MV/default-HDh: the sentence says detached" "detached"
  if cmp -s "$bc_base/HDh/BACKLOG.md" "$bc_base/HDh.snap"; then bc_pass "leg MV/default-HDh: the board is byte-unchanged"
  else bc_fail "leg MV/default-HDh: the board changed"; fi
  # R5 — the post-read fires: a target table whose Item column is not the first column takes the row where the reader cannot see it
  bc_mkclone HP "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HP/BACKLOG.md" "$(printf '%s\n%s' '| Reviewer | Item | PR |' '|----------|------|----|')" "$bc_mv_done"
  cp "$bc_base/HP/BACKLOG.md" "$bc_base/HP.snap"
  bc_run "$bc_base/HP" move MV-1 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 1 "leg MV/post-read: a row written where the reader cannot see it -> rc 1"
  bc_has "leg MV/post-read: the post-read says it did not show the row" "post-read did NOT show"
  bc_has "leg MV/post-read: and that the board was restored" "the board was restored"
  if cmp -s "$bc_base/HP/BACKLOG.md" "$bc_base/HP.snap" && [ -z "$(ls "$bc_base"/HP/BACKLOG.md.* 2>/dev/null)" ]; then bc_pass "leg MV/post-read: the refused move left the board byte-unchanged (the pre-image was put back) and no temp file"
  else bc_fail "leg MV/post-read: the board changed or a temp file is left"; fi
  # R8 — a blank target section is rebuilt like a None. one
  bc_mkclone HB "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HB/BACKLOG.md" "$bc_mv_rev" ''
  bc_run "$bc_base/HB" move MV-1 'done' --cell-text 'closed from blank' --branch feat/m1
  bc_expect_rc 0 "leg MV/blank: a Done section with a blank body takes the move -> rc 0"
  bc_has "leg MV/blank: the move says it rebuilt the table" "was blank"
  bc_afterhead=$(awk '/^## Done/ { getline a; getline b; print b }' "$bc_base/HB/BACKLOG.md")
  if [ "$bc_afterhead" = '| Item | Closed | Retro/outcome |' ] && [ "$(bc_in_sec "$bc_base/HB/BACKLOG.md" Done MV-1)" = 1 ]; then
    bc_pass "leg MV/blank: Done now has a blank line, the template's header and the row"
  else bc_fail "leg MV/blank: the rebuilt Done is wrong; board=[$(cat "$bc_base/HB/BACKLOG.md")]"; fi

  # ---- legs (SWAS-905 review round 2) ---------------------------------------------------------------------------------------------
  bc_swap_done
  # R2-2 / S2-2: a claim on a symlinked board is refused BEFORE the claim ref is pushed
  bc_mkclone HY "Move One" m1@example.com
  bc_fixture_board_mv "$bc_base/HY/real.md" "$bc_mv_rev" "$bc_mv_done"
  ln -sf real.md "$bc_base/HY/BACKLOG.md"
  cp "$bc_base/HY/real.md" "$bc_base/HY.snap"
  bc_run "$bc_base/HY" claim MV-9 --branch feat/y
  bc_expect_rc 2 "leg CL/symlink-board: a claim on a symlinked board is refused -> rc 2"
  bc_has "leg CL/symlink-board: the sentence says symlink" "symlink"
  if [ -z "$(git --git-dir="$bc_remote_dir" for-each-ref refs/claims/MV-9)" ] && cmp -s "$bc_base/HY/real.md" "$bc_base/HY.snap"; then
    bc_pass "leg CL/symlink-board: no claim ref was pushed and the board's target is byte-unchanged"
  else bc_fail "leg CL/symlink-board: a claim ref for MV-9 exists on the remote, or the board changed"; fi
  # S2-1: an edit ELSEWHERE in the board (not on the deleted line) between the read and the write is refused by the cksum
  bc_fixture_board_mv "$bc_base/swap3.md" "$bc_mv_rev" "$bc_mv_done"
  bc_sl3=$(bc_row_line "$bc_base/swap3.md" 'In Progress' MV-1)
  bc_srow3=$(awk -v n="$bc_sl3" 'NR==n' "$bc_base/swap3.md")
  bc_sb3=$(bc_section_bounds "$bc_base/swap3.md" 'In Review')
  bc_ck3=$(bc_board_cksum "$bc_base/swap3.md")
  printf '<!-- an edit made elsewhere, after the read -->\n' >> "$bc_base/swap3.md"
  cp "$bc_base/swap3.md" "$bc_base/swap3.snap"
  if bc_table_swap "$bc_base/swap3.md" "$bc_sl3" "${bc_sb3#* }" '| `MV-1` — carry me | — | #1087 |' 0 "$bc_srow3" "$bc_ck3" 2>/dev/null; then bc_swrc=0; else bc_swrc=$?; fi
  if [ "$bc_swrc" -ne 0 ] && cmp -s "$bc_base/swap3.md" "$bc_base/swap3.snap" && [ -z "$(ls "$bc_base"/swap3.md.* 2>/dev/null)" ]; then
    bc_pass "leg MV/cksum: an edit elsewhere in the board after the read is refused (rc $bc_swrc), the board is byte-unchanged, no temp file is left"
  else bc_fail "leg MV/cksum: rc=$bc_swrc, or the board changed, or a temp file is left"; fi
  bc_fixture_board_mv "$bc_base/swap3.md" "$bc_mv_rev" "$bc_mv_done"
  bc_ck3=$(bc_board_cksum "$bc_base/swap3.md")
  if bc_table_swap "$bc_base/swap3.md" "$bc_sl3" "${bc_sb3#* }" '| `MV-1` — carry me | — | #1087 |' 0 "$bc_srow3" "$bc_ck3" 2>/dev/null; then bc_swrc=0; else bc_swrc=$?; fi
  if [ "$bc_swrc" -eq 0 ] && [ "$(bc_in_sec "$bc_base/swap3.md" 'In Review' MV-1)" = 1 ]; then bc_pass "leg MV/cksum: with the board unchanged since the read, the swap writes (control)"
  else bc_fail "leg MV/cksum: the control swap failed (rc $bc_swrc)"; fi
  bc_swap_done
  # S2-4: the two temp paths are removed by the cleanup trap (made deterministic by calling the cleanup directly, with the fixture base unset so it cannot remove it)
  bc_tmpa="$bc_base/trapA.txt"; bc_tmpb="$bc_base/trapB.txt"; : > "$bc_tmpa"; : > "$bc_tmpb"
  ( bc_base=''; BC_ISO_ROOT=''; BC_TMP_A=$bc_tmpa; BC_TMP_B=$bc_tmpb; bc_cleanup )
  if [ ! -e "$bc_tmpa" ] && [ ! -e "$bc_tmpb" ]; then bc_pass "leg MV/trap-cleanup: the cleanup the INT/TERM/EXIT trap runs removes both registered temp files (a signal itself is not driven; the INT/TERM handler runs this cleanup and then exits)"
  else bc_fail "leg MV/trap-cleanup: a registered temp file survived the cleanup"; fi
  # S3-2: an EMPTY read-time cksum is a refusal on both paths (a `cksum` shim that prints nothing and exits 1)
  mkdir -p "$bc_base/ckfail"
  printf '#!/bin/sh\nexit 1\n' > "$bc_base/ckfail/cksum"; chmod +x "$bc_base/ckfail/cksum"
  bc_mkclone HQ "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HQ/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  cp "$bc_base/HQ/BACKLOG.md" "$bc_base/HQ.snap"
  if bc_out=$( cd "$bc_base/HQ" && PATH="$bc_base/ckfail:$PATH" sh "$BC_SELF" move MV-1 in-review --pr 1087 --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  if [ "$bc_rc" -eq 2 ] && cmp -s "$bc_base/HQ/BACKLOG.md" "$bc_base/HQ.snap"; then bc_pass "leg MV/cksum-empty: move with a cksum that prints nothing is refused (rc 2), the board is byte-unchanged"
  else bc_fail "leg MV/cksum-empty: rc=$bc_rc out=[$bc_out]"; fi
  bc_has "leg MV/cksum-empty: the sentence says no checksum" "no checksum"
  bc_mkclone HQ2 "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HQ2/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  cp "$bc_base/HQ2/BACKLOG.md" "$bc_base/HQ2.snap"
  if bc_out=$( cd "$bc_base/HQ2" && PATH="$bc_base/ckfail:$PATH" sh "$BC_SELF" claim MV-9 --branch feat/q 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  if [ "$bc_rc" -eq 2 ] && cmp -s "$bc_base/HQ2/BACKLOG.md" "$bc_base/HQ2.snap"; then bc_pass "leg CL/cksum-empty: a claim whose board cksum prints nothing does not edit the board (rc 2)"
  else bc_fail "leg CL/cksum-empty: rc=$bc_rc out=[$bc_out]"; fi
  bc_has "leg CL/cksum-empty: the sentence says no read-time checksum" "no read-time checksum"
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/MV-9 2>/dev/null || true
  # S3-1: the restore moves the pre-image back ONLY while the board is still what the swap wrote
  bc_fixture_board_mv "$bc_base/swap4.md" "$bc_mv_rev" "$bc_mv_done"
  bc_sl4=$(bc_row_line "$bc_base/swap4.md" 'In Progress' MV-1)
  bc_srow4=$(awk -v n="$bc_sl4" 'NR==n' "$bc_base/swap4.md")
  bc_sb4=$(bc_section_bounds "$bc_base/swap4.md" 'In Review')
  bc_ck4=$(bc_board_cksum "$bc_base/swap4.md")
  bc_table_swap "$bc_base/swap4.md" "$bc_sl4" "${bc_sb4#* }" '| `MV-1` — carry me | — | #1087 |' 0 "$bc_srow4" "$bc_ck4" 2>/dev/null || bc_fail "leg MV/restore-guard: the setup swap failed"
  printf '<!-- changed again after the swap -->\n' >> "$bc_base/swap4.md"
  cp "$bc_base/swap4.md" "$bc_base/swap4.snap"
  if bc_swap_restore "$bc_base/swap4.md"; then bc_rr=0; else bc_rr=$?; fi
  if [ "$bc_rr" -ne 0 ] && cmp -s "$bc_base/swap4.md" "$bc_base/swap4.snap" && [ -n "$BC_RESTORE_WHY" ]; then
    bc_pass "leg MV/restore-guard: a board that changed again after the swap is NOT overwritten by the pre-image ($BC_RESTORE_WHY)"
  else bc_fail "leg MV/restore-guard: rc=$bc_rr, or the board was overwritten"; fi
  bc_swap_done
  # S2-5 / S2-6: the board is a file named BACKLOG.md under the toplevel, with no dot component and no symlinked directory out of it
  bc_mkclone HC3 "Move One" m1@example.com feat/m1
  mkdir -p "$bc_base/HC3/.claude" "$bc_base/HC3/docs" "$bc_base/outside-dir"
  bc_fixture_board_mv "$bc_base/HC3/.claude/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  bc_fixture_board_mv "$bc_base/HC3/OTHER.md" "$bc_mv_rev" "$bc_mv_done"
  bc_fixture_board_mv "$bc_base/outside-dir/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  bc_fixture_board_mv "$bc_base/HC3/docs/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  ln -sf "$bc_base/outside-dir" "$bc_base/HC3/sub"
  bc_cont() { # <label> <BOARD_CLAIM_BOARD> <watched file>: refused rc 2 and that file byte-unchanged
    cp "$3" "$bc_base/cont.snap"
    if bc_out=$( cd "$bc_base/HC3" && BOARD_CLAIM_BOARD="$2" sh "$BC_SELF" move MV-1 in-review --pr 1087 --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
    if [ "$bc_rc" -eq 2 ] && cmp -s "$3" "$bc_base/cont.snap"; then bc_pass "leg MV/contain-$1: refused (rc 2), the file is untouched"
    else bc_fail "leg MV/contain-$1: rc=$bc_rc out=[$bc_out]"; fi
  }
  bc_cont dot-dir '.claude/BACKLOG.md' "$bc_base/HC3/.claude/BACKLOG.md"
  bc_cont basename 'OTHER.md' "$bc_base/HC3/OTHER.md"
  bc_cont symlinked-dir 'sub/BACKLOG.md' "$bc_base/outside-dir/BACKLOG.md"
  if bc_out=$( cd "$bc_base/HC3" && BOARD_CLAIM_BOARD=docs/BACKLOG.md sh "$BC_SELF" move MV-1 in-review --pr 1087 --branch feat/m1 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_hc3top=$(git -C "$bc_base/HC3" rev-parse --show-toplevel)
  if [ "$bc_rc" -eq 0 ] && printf '%s\n' "$bc_out" | grep -qxF "board: $bc_hc3top/docs/BACKLOG.md" && [ "$(bc_in_sec "$bc_base/HC3/docs/BACKLOG.md" 'In Review' MV-1)" = 1 ]; then
    bc_pass "leg MV/contain-ok: docs/BACKLOG.md under the toplevel is admitted, and the verb prints and writes the resolved physical path (control)"
  else bc_fail "leg MV/contain-ok: rc=$bc_rc out=[$bc_out]"; fi
  # S2-7: the board keeps its OWN mode bits (nothing is forced to 644 or 755)
  bc_mkclone HM "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HM/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  chmod 640 "$bc_base/HM/BACKLOG.md"
  bc_run "$bc_base/HM" move MV-1 in-review --pr 1087 --branch feat/m1
  bc_expect_rc 0 "leg MV/mode: a board with mode 640 is moved -> rc 0"
  bc_hmmode=$(ls -l "$bc_base/HM/BACKLOG.md" | cut -c1-10)
  if [ "$bc_hmmode" = '-rw-r-----' ]; then bc_pass "leg MV/mode: the board is still -rw-r----- afterwards (its own mode bits, not 644)"
  else bc_fail "leg MV/mode: the mode is [$bc_hmmode], wanted -rw-r-----"; fi
  # S2-7: the direction marks U+200E, U+200F and U+061C are refused, one leg each; a zero-width space stays allowed
  bc_mv_refuse text-lrm 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\200\216b')" --branch feat/m1
  bc_mv_refuse text-rlm 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\342\200\217b')" --branch feat/m1
  bc_mv_refuse text-alm 2 'one line of 1-300 bytes' MV-1 'done' --cell-text "$(printf 'a\330\234b')" --branch feat/m1
  bc_run "$bc_base/H" move MV-5 blocked --cell-text "$(printf 'zero\342\200\213width')" --branch feat/m1
  bc_expect_rc 0 "leg MV/text-zwsp-ok: a zero-width space (U+200B) stays allowed -> rc 0"

  # ---- legs (SWAS-905 erratum E1): `in-review` takes the PR number, and nothing else does --------------------------------------------
  bc_mv_refuse pr-missing 2 'add --pr <number>' MV-1 in-review --branch feat/m1
  bc_mv_refuse pr-zero 2 '[1-9][0-9]{0,8}' MV-1 in-review --pr 0 --branch feat/m1
  bc_mv_refuse pr-leading-zero 2 '[1-9][0-9]{0,8}' MV-1 in-review --pr 012 --branch feat/m1
  bc_mv_refuse pr-ten-digits 2 '[1-9][0-9]{0,8}' MV-1 in-review --pr 1234567890 --branch feat/m1
  bc_mv_refuse pr-non-digit 2 '[1-9][0-9]{0,8}' MV-1 in-review --pr 12a --branch feat/m1
  bc_mv_refuse pr-hash 2 '[1-9][0-9]{0,8}' MV-1 in-review --pr '#12' --branch feat/m1
  bc_mv_refuse pr-on-done 2 'belongs to `in-review`' MV-1 'done' --cell-text 'closed' --pr 12 --branch feat/m1
  bc_mv_refuse pr-on-blocked 2 'belongs to `in-review`' MV-1 blocked --cell-text 'waiting' --pr 12 --branch feat/m1
  bc_mv_refuse pr-twice 2 'given twice' MV-1 in-review --pr 12 --pr 13 --branch feat/m1
  bc_mkclone HR "Move One" m1@example.com feat/m1
  bc_fixture_board_mv "$bc_base/HR/BACKLOG.md" "$bc_mv_rev" "$bc_mv_done"
  bc_run "$bc_base/HR" move MV-1 in-review --pr 123456789 --branch feat/m1
  bc_expect_rc 0 "leg MV/pr-nine-digits: a nine-digit PR number is admitted -> rc 0"
  if grep -qF '| `MV-1` — carry me | — | #123456789 |' "$bc_base/HR/BACKLOG.md"; then bc_pass "leg MV/pr-cell: the PR cell is # and the number, nothing else"
  else bc_fail "leg MV/pr-cell: the PR cell is wrong; board=[$(cat "$bc_base/HR/BACKLOG.md")]"; fi

  # the column carry, on the builder itself: a header that has the column, one that lacks it, an escaped-pipe cell, and the set cells
  bc_src='| Item | Owner | Started | Links |'
  bc_got=$(bc_move_newrow '| Item | Owner | PR |' "$bc_src" '| `X-1` — t | Ann | 2026-11-01 | l |' '' '' '' '')
  if [ "$bc_got" = '| `X-1` — t | Ann | — |' ]; then bc_pass "leg MV/carry-has: a target header that has the column carries the source cell (Owner), and the one it lacks is —"
  else bc_fail "leg MV/carry-has: got [$bc_got]"; fi
  bc_got=$(bc_move_newrow '| Item | Reviewer | PR |' "$bc_src" '| `X-1` — t | Ann | 2026-11-01 | l |' '' '' '' '')
  if [ "$bc_got" = '| `X-1` — t | — | — |' ]; then bc_pass "leg MV/carry-lacks: a target header that lacks the source's columns carries only Item, and the rest are —"
  else bc_fail "leg MV/carry-lacks: got [$bc_got]"; fi
  bc_got=$(bc_move_newrow '| Item | Closed | Retro/outcome |' "$bc_src" '| `X-1` — a\|b | Ann | 2026-11-01 | l\|m |' Closed 2026-11-18 Retro/outcome 'x\|y')
  if [ "$bc_got" = '| `X-1` — a\|b | 2026-11-18 | x\|y |' ] && [ "$(bc_v_ncols "$bc_got")" = 3 ]; then
    bc_pass "leg MV/carry-escaped-pipe: an escaped-pipe Item is carried whole, the set cells win, and the row keeps its column count"
  else bc_fail "leg MV/carry-escaped-pipe: got [$bc_got]"; fi
  bc_got=$(bc_move_newrow '| Item | Links |' "$bc_src" '| `X-1` — t | Ann | 2026-11-01 | a\|b |' '' '' '' '')
  if [ "$bc_got" = '| `X-1` — t | a\|b |' ]; then bc_pass "leg MV/carry-escaped-cell: an escaped-pipe cell in a carried column is kept raw"
  else bc_fail "leg MV/carry-escaped-cell: got [$bc_got]"; fi

  # ---- legs (SWAS-1096): TWO TREES — the board and the backend are the CWD's repository's, not the script's tree's ----
  # An md claim on a control-plane slice is run as the root's script with the dev clone as cwd (G4). It must read and
  # rewrite the CLONE's board, push the claim ref through the clone's origin, and leave the script's own tree untouched.
  # two-tree/claim-reads-cwd: row TT-1 is Ready on B only; A's board must stay byte-identical and A's status empty.
  bc_mktree_a TA1 TT-1
  bc_mkclone TB1 "Session TB" tb@example.com
  bc_fixture_board_tt "$bc_base/TB1/BACKLOG.md" TT-1
  printf '.kit-run/\n' > "$bc_base/TB1/.gitignore"
  cp "$bc_base/TA1/BACKLOG.md" "$bc_base/TA1.snap"
  bc_run_tree "$bc_base/TB1" "$bc_base/TA1" claim TT-1 --branch feat/tt-b
  bc_expect_rc 0 "leg two-tree/claim-reads-cwd: tree A's board.sh claim, run with cwd = tree B -> rc 0"
  if bc_tt_claim=$(git --git-dir="$bc_remote_dir" show refs/claims/TT-1:CLAIM 2>/dev/null) \
     && case "$bc_tt_claim" in *"branch: feat/tt-b"*) true ;; *) false ;; esac; then
    bc_pass "leg two-tree/claim-reads-cwd: the remote holds refs/claims/TT-1 naming B's branch"
  else
    bc_fail "leg two-tree/claim-reads-cwd: refs/claims/TT-1 is absent from the remote or does not name B's branch; claim=[${bc_tt_claim:-none}]"
  fi
  bc_tt_ip=$(awk '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&/`TT-1`/{print}' "$bc_base/TB1/BACKLOG.md")
  case "$bc_tt_ip" in
    *'branch `feat/tt-b`'*) bc_pass "leg two-tree/claim-reads-cwd: B's board shows TT-1 In Progress, its Links cell naming B's branch" ;;
    *) bc_fail "leg two-tree/claim-reads-cwd: B's board does not show TT-1 In Progress naming feat/tt-b; row=[$bc_tt_ip]" ;;
  esac
  if cmp -s "$bc_base/TA1/BACKLOG.md" "$bc_base/TA1.snap"; then
    bc_pass "leg two-tree/claim-reads-cwd: A's BACKLOG.md is byte-identical to before"
  else
    bc_fail "leg two-tree/claim-reads-cwd: A's BACKLOG.md changed (the claim rewrote the script's own tree)"
  fi
  if [ -z "$(git -C "$bc_base/TA1" status --porcelain 2>/dev/null)" ]; then
    bc_pass "leg two-tree/claim-reads-cwd: A's git status is empty"
  else
    bc_fail "leg two-tree/claim-reads-cwd: A's git status is not empty: [$(git -C "$bc_base/TA1" status --porcelain 2>&1)]"
  fi

  # two-tree/backend-from-cwd: tree A DECLARES an unsupported backend and tree B declares none, so only a backend read from the
  # cwd's repository admits the claim. `seam_backend` passes an unknown name through (`unrecognized:<name>`), so A's own
  # declaration is the unsupported-backend refusal; a backend read from the script's tree would refuse B's claim with it.
  bc_mktree_a TA2 TT-3 zzz-unknown
  bc_mkclone TB2 "Session TB" tb@example.com
  bc_fixture_board_tt "$bc_base/TB2/BACKLOG.md" TT-3
  printf '.kit-run/\n' > "$bc_base/TB2/.gitignore"
  bc_run_tree "$bc_base/TA2" "$bc_base/TA2" claim TT-3 --branch feat/tt-b
  bc_expect_rc 2 "leg two-tree/backend-from-cwd: control, run with cwd = tree A, tree A's declaration is refused -> rc 2"
  bc_has "leg two-tree/backend-from-cwd: control, the refusal names the unsupported backend" "undeclared or unsupported backend"
  bc_run_tree "$bc_base/TB2" "$bc_base/TA2" claim TT-3 --branch feat/tt-b
  bc_expect_rc 0 "leg two-tree/backend-from-cwd: tree A's board.sh claim, run with cwd = tree B, reads B's backend (none) -> rc 0"
  if [ "$(bc_in_sec "$bc_base/TB2/BACKLOG.md" 'In Progress' TT-3)" = 1 ] && [ "$(bc_in_sec "$bc_base/TB2/BACKLOG.md" Ready TT-3)" = 0 ]; then
    bc_pass "leg two-tree/backend-from-cwd: B's board moved TT-3 from Ready to In Progress"
  else
    bc_fail "leg two-tree/backend-from-cwd: B's board did not move TT-3 from Ready to In Progress"
  fi

  # two-tree/no-row-in-cwd: row TT-2 is Ready in A and absent from B. The claim must refuse on B's board, not fall back to A's.
  bc_mktree_a TA3 TT-2
  bc_mkclone TB3 "Session TB" tb@example.com
  printf '.kit-run/\n' > "$bc_base/TB3/.gitignore"
  cp "$bc_base/TA3/BACKLOG.md" "$bc_base/TA3.snap"
  cp "$bc_base/TB3/BACKLOG.md" "$bc_base/TB3.snap"
  bc_run_tree "$bc_base/TB3" "$bc_base/TA3" claim TT-2 --branch feat/tt-b
  bc_expect_rc 2 "leg two-tree/no-row-in-cwd: a row Ready only in tree A, claimed with cwd = tree B -> rc 2"
  bc_has "leg two-tree/no-row-in-cwd: the refusal says there is no row" "claim: no row"
  if [ -z "$(git --git-dir="$bc_remote_dir" for-each-ref refs/claims/TT-2)" ]; then
    bc_pass "leg two-tree/no-row-in-cwd: no claim ref was pushed"
  else
    bc_fail "leg two-tree/no-row-in-cwd: a claim ref for TT-2 exists on the remote"
  fi
  if cmp -s "$bc_base/TA3/BACKLOG.md" "$bc_base/TA3.snap" && cmp -s "$bc_base/TB3/BACKLOG.md" "$bc_base/TB3.snap" \
     && [ -z "$(git -C "$bc_base/TA3" status --porcelain 2>/dev/null)" ]; then
    bc_pass "leg two-tree/no-row-in-cwd: both boards are byte-identical and A's git status is empty"
  else
    bc_fail "leg two-tree/no-row-in-cwd: a board changed or A's git status is not empty"
  fi

  # SWAS-1291 PU — a BOARD_CLAIM_REMOTE that is a PATH, not a remote name. The real library answers `contributor unverified url`
  # (design 2026-12-05-contributor-mode-p3-design.md:120), so a real copy refuses 12 and writes nothing; an adopted-stub copy takes the
  # path itself as the push URL (kit_mode_load), so its recheck and gate see the tested URL and the claim goes through.
  bc_pu_remote="$bc_base/pu-remote.git"
  git init -q --bare "$bc_pu_remote"
  bc_mkclone PUR "Session PUR" pur@example.com
  bc_mkclone PUA "Session PUA" pua@example.com
  bc_mkcopy pu-real real
  cp "$bc_base/PUR/BACKLOG.md" "$bc_base/PUR.snap"
  if bc_out=$( cd "$bc_base/PUR" && BOARD_CLAIM_REMOTE="$bc_pu_remote" sh "$bc_copy_script" claim ROW-1 --branch feat/pur 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 12 "leg PU/real: a path as BOARD_CLAIM_REMOTE under the real library -> rc 12"
  bc_has "leg PU/real: the refusal says the URL could not be read" "could not be read: url"
  if [ -z "$(git --git-dir="$bc_pu_remote" for-each-ref refs/claims)" ] && cmp -s "$bc_base/PUR/BACKLOG.md" "$bc_base/PUR.snap"; then
    bc_pass "leg PU/real: nothing was written (no claim ref, the board is byte-identical)"
  else
    bc_fail "leg PU/real: a claim ref exists or the board changed"
  fi
  if bc_out=$( cd "$bc_base/PUA" && BOARD_CLAIM_REMOTE="$bc_pu_remote" sh "$BC_RUN" claim ROW-1 --branch feat/pua 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
  bc_expect_rc 0 "leg PU/adopted: the same path under the adopted stub library claims -> rc 0"
  if git --git-dir="$bc_pu_remote" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg PU/adopted: refs/claims/ROW-1 exists on the path remote"
  else
    bc_fail "leg PU/adopted: the claim ref is absent from the path remote"
  fi

  # BC2-1..BC2-5 (SWAS-1292 P4a-2, Q4): BOARD_CLAIM_REMOTE is deprecated and says so, once per run, on stderr only. Each run keeps stdout,
  # stderr and the exit code apart. Four mutants (marked lines in a temp copy) each red the cell that grades them.
  bc2_line="board-claim: BOARD_CLAIM_REMOTE is deprecated: it still names the claim remote in this release; a later release reads origin only (SWAS-1292 Q4)."
  bc2_run() { # <script> <clone> <VAR=val | -> <args…> -> stdout in bc_out, stderr in bc_err, rc in bc_rc ("-" runs with the variable unset)
    _b2s=$1; _b2d=$2; _b2e=$3; shift 3
    if [ "$_b2e" = - ]; then
      if bc_out=$( ( unset BOARD_CLAIM_REMOTE; cd "$_b2d" && sh "$_b2s" "$@" 2>"$bc_base/bc2.err" ) ); then bc_rc=0; else bc_rc=$?; fi
    else
      if bc_out=$( cd "$_b2d" && env "$_b2e" sh "$_b2s" "$@" 2>"$bc_base/bc2.err" ); then bc_rc=0; else bc_rc=$?; fi
    fi
    bc_err=$(cat "$bc_base/bc2.err" 2>/dev/null || true)
  }
  bc2_count() { printf '%s\n' "$bc_err" | grep -cxF -e "$bc2_line" || true; }   # how many whole stderr lines are the deprecation line
  bc2_r="$bc_base/bc2-remote.git"
  git init -q --bare "$bc2_r"
  bc_mkclone BC2A "Session B2" b2@example.com
  # BC2-1 — set to a path: the one line on stderr, and the claim goes to that path, as before
  bc2_run "$BC_RUN" "$bc_base/BC2A" "BOARD_CLAIM_REMOTE=$bc2_r" claim ROW-1 --branch feat/bc2
  bc_expect_rc 0 "leg BC2-1/claim: a claim with BOARD_CLAIM_REMOTE set to a path -> rc 0"
  case "$bc_err" in
    *"$bc2_line"*) bc_pass "leg BC2-1/line: the deprecation line is on stderr" ;;
    *) bc_fail "leg BC2-1/line: the deprecation line is absent from stderr; err=[$bc_err]" ;;
  esac
  if git --git-dir="$bc2_r" rev-parse --verify -q refs/claims/ROW-1 >/dev/null; then
    bc_pass "leg BC2-1/path: the claim went to the path the variable names"
  else
    bc_fail "leg BC2-1/path: refs/claims/ROW-1 is absent from the path remote"
  fi
  # BC2-4 — one line per run, though a claim reads the remote several times
  if [ "$(bc2_count)" = 1 ]; then bc_pass "leg BC2-4/once: the claim run carries the line exactly once"
  else bc_fail "leg BC2-4/once: the line count is [$(bc2_count)], wanted 1; err=[$bc_err]"; fi
  # the planted claim comes after the claim run above, so it never counts toward that run's work-in-progress ceiling
  bc_origin_claim "$bc2_r" BC2-P 'Planter <p@example.com>' feat/p
  bc2_run "$BC_RUN" "$bc_base/BC2A" "BOARD_CLAIM_REMOTE=$bc2_r" check BC2-P
  bc_expect_rc 0 "leg BC2-1/read: a read through the variable finds the claim planted on that path -> rc 0"
  bc_has "leg BC2-1/read: it names the planted holder" "Planter"
  # BC2-1 mutant: the line dropped
  if bc_mutant BC2a BC2-WARN 's/^\( *\).*/\1:/'; then
    bc2_run "$bc_mut_script" "$bc_base/BC2A" "BOARD_CLAIM_REMOTE=$bc2_r" check BC2-P
    case "$bc_err" in
      *"$bc2_line"*) bc_fail "leg BC2-1/mutant: warning-dropped SURVIVED (the line still printed)" ;;
      *) if [ "$bc_rc" -eq 0 ]; then bc_pass "leg BC2-1/mutant: warning-dropped is KILLED (rc 0 and no line)"; else bc_fail "leg BC2-1/mutant: warning-dropped gave no line but rc $bc_rc, so the run may have crashed; err=[$bc_err]"; fi ;;
    esac
  fi
  # BC2-2 — unset: no line. Mutant: the line printed always
  bc2_run "$BC_RUN" "$bc_base/BC2A" - check BC2-P
  if [ "$(bc2_count)" = 0 ]; then bc_pass "leg BC2-2/unset: no deprecation line with the variable unset"
  else bc_fail "leg BC2-2/unset: the line printed with the variable unset; err=[$bc_err]"; fi
  if bc_mutant BC2b BC2-SET 's/if \[ .* \]; then/if true; then/'; then
    bc2_run "$bc_mut_script" "$bc_base/BC2A" - check BC2-P
    if [ "$(bc2_count)" = 1 ]; then bc_pass "leg BC2-2/mutant: warning-always is KILLED (the line printed with the variable unset)"
    else bc_fail "leg BC2-2/mutant: warning-always SURVIVED (count [$(bc2_count)]); err=[$bc_err]"; fi
  fi
  # BC2-3 — set but empty: the line (empty is set)
  bc2_run "$BC_RUN" "$bc_base/BC2A" "BOARD_CLAIM_REMOTE=" check ROW-9
  if [ "$(bc2_count)" = 1 ]; then bc_pass "leg BC2-3/empty: an EMPTY BOARD_CLAIM_REMOTE is set, so the line prints once"
  else bc_fail "leg BC2-3/empty: the line count is [$(bc2_count)], wanted 1; err=[$bc_err]"; fi
  # BC2-5 — stdout and the exit code are identical with and without the line (the remote word is the same, origin)
  bc_origin_claim "$bc_remote_dir" BC2-K 'Planter <p@example.com>' feat/k
  bc2_run "$BC_RUN" "$bc_base/BC2A" - check BC2-K
  bc2_o1=$bc_out; bc2_r1=$bc_rc
  bc2_run "$BC_RUN" "$bc_base/BC2A" BOARD_CLAIM_REMOTE=origin check BC2-K
  if [ "$bc_rc" -eq 0 ] && [ "$bc2_r1" -eq 0 ] && [ -n "$bc2_o1" ] && [ "$bc_out" = "$bc2_o1" ] && [ "$(bc2_count)" = 1 ]; then
    bc_pass "leg BC2-5/same: stdout and the exit code are identical with and without the line, which is on stderr"
  else bc_fail "leg BC2-5/same: rc=$bc2_r1/$bc_rc out1=[$bc2_o1] out2=[$bc_out] err=[$bc_err]"; fi
  # BC2-5 mutant: the line on stdout
  if bc_mutant BC2c BC2-WARN 's/ >&2 #/ #/'; then
    bc2_run "$bc_mut_script" "$bc_base/BC2A" BOARD_CLAIM_REMOTE=origin check BC2-K
    if [ "$bc_out" != "$bc2_o1" ]; then bc_pass "leg BC2-5/mutant: warning-on-stdout is KILLED (stdout differs from the run without the line)"
    else bc_fail "leg BC2-5/mutant: warning-on-stdout SURVIVED (stdout unchanged); out=[$bc_out]"; fi
  fi
  git --git-dir="$bc_remote_dir" update-ref -d refs/claims/BC2-K 2>/dev/null || true
  # BC2-5 mutant: the line changes BC_REMOTE (the read goes to origin, which holds no BC2-P claim)
  if bc_mutant BC2d BC2-WARN 's/ >&2 #/ >\&2; BC_REMOTE=origin #/'; then
    bc2_run "$bc_mut_script" "$bc_base/BC2A" "BOARD_CLAIM_REMOTE=$bc2_r" check BC2-P
    if [ "$bc_rc" -ne 0 ]; then bc_pass "leg BC2-5/mutant: warning-changes-remote is KILLED (rc $bc_rc: the read left the path the variable names)"
    else bc_fail "leg BC2-5/mutant: warning-changes-remote SURVIVED (the read still found the planted claim)"; fi
  fi
  # SWAS-1291 TL (review item 2) — release-ref run from INSIDE <clone>/.git, where there is no work tree: the git dir is judged instead of the
  # judgement being skipped, so a contributor clone still refuses 12 and deletes and pushes nothing. The mutant restores `|| return 0`.
  # The claim is held by PUR's own identity, so an UNJUDGED release-ref (the mutant) really deletes it: the mutant is killed only when that deletion is observed.
  bc_origin_claim "$bc_remote_dir" ROW-KT "Session PUR <pur@example.com>" feat/kt
  bc_mkcopy kt contributor-definite
  bc_kt_pre=$(git --git-dir="$bc_remote_dir" for-each-ref refs/claims)
  bc_run_copy "$bc_copy_script" "$bc_base/PUR/.git" release-ref ROW-KT
  bc_expect_rc 12 "leg TL/definite: release-ref from inside .git in a contributor clone -> rc 12"
  bc_has "leg TL/definite: the refusal is the contributor sentence" "contributor mode"
  if [ "$(git --git-dir="$bc_remote_dir" for-each-ref refs/claims)" = "$bc_kt_pre" ] && git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-KT >/dev/null; then
    bc_pass "leg TL/definite: no ref was deleted or pushed (the claim list on the remote is unchanged)"
  else
    bc_fail "leg TL/definite: the claim list on the remote changed"
  fi
  if bc_mutant TL TOPLEVEL 's#.*#  _kt=$(git rev-parse --show-toplevel 2>/dev/null) || return 0#' contributor-definite; then
    bc_run_mut "$bc_base/PUR/.git" release-ref ROW-KT
    if [ "$bc_rc" -ne 12 ] && ! git --git-dir="$bc_remote_dir" rev-parse --verify -q refs/claims/ROW-KT >/dev/null; then
      bc_pass "leg TL/mutant: restoring '|| return 0' skips the judgement (rc $bc_rc, not 12) and refs/claims/ROW-KT is deleted on the remote: the mutant is killed"
    else
      bc_fail "leg TL/mutant: the mutant refused 12 or refs/claims/ROW-KT survived on the remote (rc $bc_rc) — the .git case is not graded by this cell; out=[$bc_out]"
    fi
  fi

  if [ "$bc_st_fail" -ne 0 ]; then
    echo "board-claim --selftest: FAIL" >&2
    return 1
  fi
  echo "board-claim --selftest: OK (fixtures under $bc_base, removed by the EXIT trap — S-L3)"
  return 0
}

# --- selftest-only helpers, BELOW the marker so the mutation harness cannot neuter the oracle ----
bc_pass() { echo "selftest PASS: $1"; }
bc_fail() { echo "selftest FAIL: $1"; bc_st_fail=1; }
# bc_v_ncols <row-line> -> the number of columns a GFM-exact split (SAME odd-backslash-run rule as
# bc_cell/bc_col_index) produces for that raw row line. Test-only: leg (v) uses it to prove the
# WRITE path never changes a row's column count (BOARD-PIPE-ESCAPE T5, §6.1 leg 5).
bc_v_ncols() {
  printf '%s' "$1" | awk -F'|' '
    {
      n=0; s=""
      for (j=2; j<=NF; j++) {
        s = (s=="") ? $j : s "|" $j
        t=s; run=0
        while ((L=length(t)) > 0 && substr(t,L,1)=="\\") { run++; t=substr(t,1,L-1) }
        if (run % 2 == 1) continue
        if (j==NF && s ~ /^[ \t]*$/) break
        n++
        s=""
      }
      print n
    }'
}

# bc_mkclone <name> <user.name> <user.email> — a clone of the bare remote with a fixture board.
bc_mkclone() {
  git clone -q "$bc_remote_dir" "$bc_base/$1" 2>/dev/null
  (
    cd "$bc_base/$1"
    git config user.name "$2"
    git config user.email "$3"
    git config commit.gpgsign false
    # SWAS-905: an optional 4th argument names the (unborn) branch HEAD points at, for the `move` legs (a move reads the checked-out branch)
    if [ -n "${4:-}" ]; then git symbolic-ref HEAD "refs/heads/$4"; fi
  )
  bc_fixture_board "$bc_base/$1/BACKLOG.md"
}

# bc_fixture_board <path> — a board in the SHIPPED schema: a nine-column Ready table, a four-column
# In Progress table, and a Done row (so leg (f) has a real not-Ready row to be refused on).
bc_fixture_board() {
  cat > "$1" <<'BOARD_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-1` — the claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |
| `ROW-2` — a second claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
| `ROW-DONE` — already shipped | 2026-09-03 | L1 retro. Disposition: none — fixture. |
BOARD_EOF
}

# bc_fixture_board_moved <path> <item-suffix> <links-cell> — a board whose ONLY row ALREADY sits In
# Progress, with the Item suffix and the Links cell chosen SEPARATELY by the caller. That separation
# is the whole point: reviewer R-2's defect was a whole-line grep, under which a branch named in the
# ITEM cell satisfied a precondition that is about the LINKS cell. A fixture that put the branch in
# both cells could not tell the two implementations apart.
bc_fixture_board_moved() {
  cat > "$1" <<BOARD_MOVED_EOF
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
| \`ROW-MOVED\` — moved by hand $2 | agent | 2026-09-04 | $3 |
BOARD_MOVED_EOF
}

# bc_in_sec <board> <section> <ROW-ID> -> how many rows under that section carry the backticked id (SWAS-905 legs).
bc_in_sec() {
  awk -v s="## $2" -v r="\`$3\`" '$0 == s { f = 1; next } /^## / { f = 0 } f && index($0, r) { n++ } END { print n + 0 }' "$1"
}

# bc_fixture_board_mv <path> <In Review body> <Done body> — SWAS-905: In Progress rows for the move legs. MV-1 has no
# claim; MV-2 is claimed by Move One on feat/m1; MV-3 by another claimant; MV-4 by Move One on another branch; MV-5 is for
# the unreachable-remote leg; MV-6 is moved to Blocked; MV-7 is also in the default Done body (a row in two places).
bc_fixture_board_mv() {
  cat > "$1" <<BOARD_MV_EOF
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| \`MV-9\` — still Ready | because | x | S | low | feature | agent | — | m |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
| \`MV-1\` — carry me | Move One | 2026-11-01 | branch \`feat/m1\` · x |
| \`MV-2\` — carry \\| pipe | Move One | 2026-11-01 | branch \`feat/m1\` · x |
| \`MV-3\` — held by another | Move One | 2026-11-01 | branch \`feat/o\` · x |
| \`MV-4\` — held on another branch | Move One | 2026-11-01 | branch \`feat/m1\` · x |
| \`MV-5\` — remote unreachable | Move One | 2026-11-01 | branch \`feat/m1\` · x |
| \`MV-6\` — to be blocked | Move One | 2026-11-01 | branch \`feat/m1\` · x |
| \`MV-7\` — in two places | Move One | 2026-11-01 | branch \`feat/m1\` · x |

## In Review

$2

## Blocked

| Item | Blocked on | Since | Event-retro link |
|------|-----------|-------|------------------|

## Done

$3
BOARD_MV_EOF
}

# bc_plantlocal <name> <row> <claimant-line> <branch> — a local claim (refs/local-claims/<row>) planted by hand in that repository.
bc_plantlocal() {
  (
    cd "$bc_base/$1" || exit 1
    _pl_blob=$(printf 'row: %s\nclaimant: %s\nbranch: %s\nclaimed-at: 2026-11-01T00:00:00Z\nsession: s-20261101-aaaabbbb (declared)\n' "$2" "$3" "$4" | git hash-object -w --stdin)
    _pl_tree=$(printf '100644 blob %s\tCLAIM\n' "$_pl_blob" | git mktree)
    _pl_commit=$(printf 'claim\n' | git commit-tree "$_pl_tree")
    git update-ref "$BC_LOCAL_NS/$2" "$_pl_commit"
  )
}

# bc_mkclaimref <row> <filename> <content> — push a HAND-BUILT claim ref carrying <filename> instead
# of a well-formed CLAIM. It exists so leg (l) can tell "no CLAIM blob" from "a CLAIM blob with no
# claimant:" — two states the verb must not describe with one sentence. Built with the same plumbing
# the verb uses, so the fixture is a real ref on the real bare remote, not a simulation.
bc_mkclaimref() {
  (
    cd "$bc_base/A" || exit 1
    _mk_blob=$(printf '%s\n' "$3" | git hash-object -w --stdin)
    _mk_tree=$(printf '100644 blob %s\t%s\n' "$_mk_blob" "$2" | git mktree)
    _mk_commit=$(printf 'hand-built claim %s\n' "$1" | git commit-tree "$_mk_tree")
    git push -q origin "$_mk_commit:refs/claims/$1"
  )
}

# bc_mkchainlink <row> <n> <parent-sha> -> echo a claim commit for session s-19700101-<8-digit n>,
# chained onto <parent-sha> when one is given. Built with the same plumbing the verb uses, so the
# 40-deep fixture leg (u/status) drives is a REAL chain of real claim commits.
bc_mkchainlink() {
  (
    cd "$bc_base/A" || exit 1
    _cl_sess=$(printf 's-19700101-%08d' "$2")
    _cl_blob=$(printf 'row: %s\nclaimant: Deep Session <deep@example.com>\nbranch: feat/vanished\nclaimed-at: 2026-09-01T00:00:00Z\nsession: %s (declared)\n' \
                 "$1" "$_cl_sess" | git hash-object -w --stdin)
    _cl_tree=$(printf '100644 blob %s\tCLAIM\n' "$_cl_blob" | git mktree)
    if [ -n "$3" ]; then
      printf 'chain %s\n' "$2" | git commit-tree "$_cl_tree" -p "$3"
    else
      printf 'chain %s\n' "$2" | git commit-tree "$_cl_tree"
    fi
  )
}

# bc_mkcopy <name> <adopted|contributor-definite|real> — SWAS-1291 (S6a): a whole copy of this script's directory (the guard, the
# lease, the TLS probe and the rest beside it), its .kit/budget.conf and conformance/backlog-lib.sh, with kit-mode-lib.sh replaced by a
# stub that answers adopted or contributor-definite (kit_mode_stub_lib; step 0 and the probe's prep stay real) or left real. Sets
# bc_copy_script. The 19 bare-remote fixtures run from the adopted copy: their remote is a PATH, which the real library answers
# `contributor unverified url`.
#
# SWAS-1291 (S6b): bc_fixture_lib <dest> <adopted|contributor-definite> — kit_mode_stub_lib plus the library's own FIXTURE-ONLY
# relaxation of its path-URL refusal (the sed its K cells use on the line tagged MUT-PATHURL-FIXTURE). The selftest remotes are paths;
# every push now runs kit_mode_recheck, which refuses a path URL in the real library. The relaxed copy never leaves the selftest.
bc_fixture_lib() {
  kit_mode_stub_lib "$BC_KMLIB" "$1.stub" "$2" || return 1
  sed '/# MUT-PATHURL-FIXTURE$/s/.*/  return 0   # fixture only: a path URL is never admitted in the real library/' "$1.stub" > "$1"
  rm -f "$1.stub"
}
bc_mkcopy() {
  _mc_src=$(dirname -- "$BC_SELF")
  _mc_dir="$bc_base/copy-$1"
  mkdir -p "$_mc_dir"
  cp -R "$_mc_src" "$_mc_dir/scripts"
  # the copy sits where the real script does: .kit/ (the budget config) and conformance/ (the backlog library) beside scripts/
  if [ -d "$_mc_src/../.kit" ]; then cp -R "$_mc_src/../.kit" "$_mc_dir/.kit" 2>/dev/null || true; else mkdir -p "$_mc_dir/.kit"; fi
  if [ -d "$_mc_src/../conformance" ]; then cp -R "$_mc_src/../conformance" "$_mc_dir/conformance" 2>/dev/null || true; else mkdir -p "$_mc_dir/conformance"; fi
  case "$2" in
    real) cp "$BC_KMLIB" "$_mc_dir/scripts/kit-mode-lib.sh" ;;
    *)    bc_fixture_lib "$_mc_dir/scripts/kit-mode-lib.sh" "$2" ;;
  esac
  bc_copy_script="$_mc_dir/scripts/board-claim.sh"
}
# bc_run <clone-dir> <args...> — run THIS script (the adopted copy, BC_RUN) inside the clone, capturing rc + merged output.
bc_run() {
  _bd=$1; shift
  if bc_out=$( cd "$_bd" && sh "$BC_RUN" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_run_copy <script> <clone-dir> <args...> — the same, against any copy bc_mkcopy made (a contributor-definite or a real one).
bc_run_copy() {
  _bcs=$1; _bd=$2; shift 2
  if bc_out=$( cd "$_bd" && sh "$_bcs" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_run_badremote — the same, with origin pointed at a path that does not exist. THE honest way to
# make a remote unreachable: no stub pretending to fail, a genuinely absent remote.
# bc_run_wipcfg <clone-dir> <budget-conf> <args…> — run the verb with the runaway guard's ceiling
# config pointed at a fixture. The guard REFUSES a redirected config unless KIT_RUNAWAY_SANDBOX
# vouches for it, so the dial is declared here (pointing at the selftest's own fixture root) exactly
# as a human would have to declare it. The verb itself is unchanged; only the ceiling it reads moves.
bc_run_wipcfg() {
  _bd=$1; _bcfg=$2; shift 2
  if bc_out=$( cd "$_bd" && KIT_RUNAWAY_SANDBOX="$bc_base" RUNAWAY_BUDGET_CONFIG="$_bcfg" \
                 sh "$BC_RUN" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_ghstub <lines> — write a STUB `gh` whose `pr list` prints the given "<state> <isCross>" lines.
# The P2 proof is the one evidence line that needs a forge, and a selftest must never touch the real
# one: the stub is the honest fixture, and it is the ONLY way to drive the CLOSED / OPEN-shadow /
# cross-repository shapes the security seat's condition [sec-3] is about.
bc_ghstub() {
  printf '%s\n' "$1" > "$bc_base/ghstub/prlist"
  # The stub RECORDS ITS ARGV as well as answering, so a leg can assert what actually reached `gh`
  # (the `--repo` derivation, L7) instead of asserting that the script contains a flag.
  cat > "$bc_base/ghstub/gh" <<'GHSTUB_EOF'
#!/bin/sh
printf '%s\n' "$*" > "$(dirname "$0")/argv"
case "$1" in
  pr) cat "$(dirname "$0")/prlist" ;;
  *)  exit 1 ;;
esac
GHSTUB_EOF
  chmod +x "$bc_base/ghstub/gh"
}
# bc_run_gh — the verb with the stub `gh` FIRST on PATH.
bc_run_gh() {
  _bd=$1; shift
  if bc_out=$( cd "$_bd" && PATH="$bc_base/ghstub:$PATH" sh "$BC_RUN" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_run_force <clone> <reason> <args…> — the human dial, declared exactly as a human declares it.
bc_run_force() {
  _bd=$1; _breason=$2; shift 2
  if bc_out=$( cd "$_bd" && KIT_CLAIM_FORCE_RELEASE="$_breason" sh "$BC_RUN" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
bc_run_badremote() {
  _bd=$1; shift
  if bc_out=$( cd "$_bd" && BOARD_CLAIM_REMOTE="$bc_base/no-such-remote.git" sh "$BC_RUN" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
bc_expect_rc() { # <want> <label>
  if [ "$bc_rc" -eq "$1" ]; then bc_pass "$2"
  else bc_fail "$2 (rc=$bc_rc, wanted $1); out=[$bc_out]"; fi
}
bc_has() { # <label> <needle>
  case "$bc_out" in
    *"$2"*) bc_pass "$1" ;;
    *) bc_fail "$1 (output does not carry '$2'); out=[$bc_out]" ;;
  esac
}
bc_hasnt() { # <label> <needle> — graded on what a refusal does NOT say as much as what it does
  case "$bc_out" in
    *"$2"*) bc_fail "$1 (output wrongly carries '$2'); out=[$bc_out]" ;;
    *) bc_pass "$1" ;;
  esac
}

# ── SWAS-783 fixtures: a repository with NO remote, and the mutants that grade its cells ────────────
# bc_fixture_board4 <path> — the fixture board with four Ready rows, so one run can claim several.
bc_fixture_board4() {
  cat > "$1" <<'BOARD4_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-1` — the first claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |
| `ROW-2` — a second claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |
| `ROW-3` — a third claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |
| `ROW-4` — a fourth claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
| `ROW-DONE` — already shipped | 2026-09-03 | L1 retro. Disposition: none — fixture. |
BOARD4_EOF
}

# bc_mklocal <name> <user.name> <user.email> — `git init`, a first commit holding the board, NO remote. An
# unborn HEAD is refused by the verb (it needs a branch name), so the first commit is part of the fixture.
bc_mklocal() {
  mkdir -p "$bc_base/$1"
  (
    cd "$bc_base/$1"
    git init -q .
    git config user.name "$2"
    git config user.email "$3"
    git config commit.gpgsign false
    bc_fixture_board4 "$bc_base/$1/BACKLOG.md"
    git add BACKLOG.md
    git commit -q -m 'fixture board'
  ) >/dev/null 2>&1
}

# bc_fixture_board_ip <path> <row> <branch> — the fixture board with <row> already In Progress, its Links cell naming
# <branch> in the canonical form the claim writes. For the cells that plant a local ref by hand: publish needs the row.
bc_fixture_board_ip() {
  cat > "$1" <<BOARDIP_EOF
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
| \`$2\` — planted by hand | Session L | 2026-11-08 | branch \`$3\` · N/A — claimed; design link follows |

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
| \`ROW-DONE\` — already shipped | 2026-09-03 | L1 retro. Disposition: none — fixture. |
BOARDIP_EOF
}

# bc_lc_ip <repo> <row> — rc 0 when the row sits under ## In Progress on that repository's board.
bc_lc_ip() {
  awk -v r="\`$2\`" '/^## In Progress/{s=1;next} s&&/^## /{exit} s&&index($0,r){f=1} END{exit !f}' "$1/BACKLOG.md"
}

# bc_origin_claim <bare-dir> <row> <claimant-line> <branch> [<parent-sha>] — a claim ref built straight in a bare
# repository, as a claim by someone else (or, with a parent, a child of an existing claim commit).
bc_origin_claim() {
  _oc_blob=$(printf 'row: %s\nclaimant: %s\nbranch: %s\nclaimed-at: 2026-11-01T00:00:00Z\nsession: s-20261101-aaaabbbb (declared)\n' \
               "$2" "$3" "$4" | git --git-dir="$1" hash-object -w --stdin)
  _oc_tree=$(printf '100644 blob %s\tCLAIM\n' "$_oc_blob" | git --git-dir="$1" mktree)
  if [ -n "${5:-}" ]; then
    _oc_commit=$(printf 'child claim\n' | git --git-dir="$1" -c user.name=Planter -c user.email=planter@example.com commit-tree "$_oc_tree" -p "$5")
  else
    # an explicit identity: commit-tree needs one, and a runner (or the core's stripped env) has no ambient one
    _oc_commit=$(printf 'claim\n' | git --git-dir="$1" -c user.name=Planter -c user.email=planter@example.com commit-tree "$_oc_tree")
  fi
  git --git-dir="$1" update-ref "refs/claims/$2" "$_oc_commit"
}

# bc_mutant <cell> <marker> <sed-command> — a temp COPY of this script in which the line(s) ending `# MUT-<marker>`
# take <sed-command>; it sets bc_mut_script. The copy sits beside a copy of the runaway guard and its config, so
# the WIP ceiling reads as it does for the real script. rc 1, with a FAIL, when the copy equals the original.
# SWAS-1291 (S6a): the copy sits beside a STUB kit-mode-lib.sh (adopted, unless a 4th argument names contributor-definite
# or real), so the mutant's verbs answer as an adopted clone does and every existing leg runs as it did.
bc_mutant() {
  bc_mut_dir="$bc_base/mut-$1"
  mkdir -p "$bc_mut_dir/scripts" "$bc_mut_dir/.kit"
  sed "/# MUT-$2\$/$3" "$BC_SELF" > "$bc_mut_dir/scripts/board-claim.sh"
  case "${4:-adopted}" in
    real) cp "$BC_KMLIB" "$bc_mut_dir/scripts/kit-mode-lib.sh" ;;
    *)    bc_fixture_lib "$bc_mut_dir/scripts/kit-mode-lib.sh" "${4:-adopted}" ;;
  esac
  cp "$(dirname -- "$BC_GUARD")/runaway-guard.sh" "$bc_mut_dir/scripts/" 2>/dev/null || true
  cp "$(dirname -- "$BC_GUARD")/../.kit/budget.conf" "$bc_mut_dir/.kit/" 2>/dev/null || true
  if cmp -s "$BC_SELF" "$bc_mut_dir/scripts/board-claim.sh"; then
    bc_fail "leg $1/mutant: the mutant did not apply (no line ends with # MUT-$2, or the sed matched nothing)"
    return 1
  fi
  bc_mut_script="$bc_mut_dir/scripts/board-claim.sh"
  return 0
}
# bc_run_mut <dir> <args…> — bc_run, against the mutant copy.
bc_run_mut() {
  _bd=$1; shift
  if bc_out=$( cd "$_bd" && sh "$bc_mut_script" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_run_wipcfg_mut <dir> <conf> <args…> — bc_run_wipcfg, against the mutant copy.
bc_run_wipcfg_mut() {
  _bd=$1; _bcfg=$2; shift 2
  if bc_out=$( cd "$_bd" && KIT_RUNAWAY_SANDBOX="$bc_base" RUNAWAY_BUDGET_CONFIG="$_bcfg" \
                 sh "$bc_mut_script" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}
# bc_run_badremote_mut <dir> <args…> — bc_run_badremote, against the mutant copy.
bc_run_badremote_mut() {
  _bd=$1; shift
  if bc_out=$( cd "$_bd" && BOARD_CLAIM_REMOTE="$bc_base/no-such-remote.git" sh "$bc_mut_script" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}

# ── SWAS-1096 fixtures: TWO TREES. Tree A holds the scripts (copied from the tree under test at leg time, never from a
# stored fixture); tree B is a clone of the fixture remote that holds the board the claim must read. The verb is A's
# `scripts/board.sh` run with cwd = B, which is the G4 form (the root's script, the clone as cwd).
# bc_fixture_board_tt <path> <ROW-ID> — a board whose only Ready row is <ROW-ID>.
bc_fixture_board_tt() {
  cat > "$1" <<BOARDTT_EOF
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| \`$2\` — the claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
| \`ROW-DONE\` — already shipped | 2026-09-03 | L1 retro. Disposition: none — fixture. |
BOARDTT_EOF
}

# bc_mktree_a <name> <ROW-ID> [<backend-declaration>] — tree A: its own git repository (so its status can be read), the
# claim and board scripts and the backlog library copied from the tree under test, a board holding <ROW-ID> in Ready, and
# `.kit-run/` ignored. A declaration, when given, is written to CLAUDE.md as the `Backlog backend:` field.
bc_mktree_a() {
  _ta="$bc_base/$1"
  _tsrc=$(dirname -- "$BC_SELF")
  mkdir -p "$_ta/scripts" "$_ta/conformance"
  cp "$_tsrc/board.sh" "$_tsrc/board-claim.sh" "$_ta/scripts/"
  # SWAS-1291 (S6a): tree A's board-claim.sh answers as an adopted clone (its remote is a path), through a stub library beside it
  bc_fixture_lib "$_ta/scripts/kit-mode-lib.sh" adopted
  cp "$_tsrc/../conformance/backlog-lib.sh" "$_ta/conformance/"
  printf '.kit-run/\n' > "$_ta/.gitignore"
  if [ -n "${3:-}" ]; then printf 'Backlog backend: %s\n' "$3" > "$_ta/CLAUDE.md"; fi
  bc_fixture_board_tt "$_ta/BACKLOG.md" "$2"
  (
    cd "$_ta"
    git init -q .
    git config user.name "Tree A"
    git config user.email "ta@example.com"
    git config commit.gpgsign false
    git add -A
    git commit -q -m 'fixture tree A'
  ) >/dev/null 2>&1
}

# bc_run_tree <cwd> <script-tree> <args…> — the verb is <script-tree>'s `scripts/board.sh`, run with cwd = <cwd>, with
# BOARD_CLAIM_BOARD and BOARD_CLAIM_REMOTE unset so an inherited value cannot point the claim at another board or remote.
bc_run_tree() {
  _bd=$1; _bt=$2; shift 2
  if bc_out=$( cd "$_bd" && unset BOARD_CLAIM_BOARD BOARD_CLAIM_REMOTE && sh "$_bt/scripts/board.sh" "$@" 2>&1 ); then bc_rc=0; else bc_rc=$?; fi
}

BC_SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0")
# The WIP ceiling is the runaway guard's to enforce (it owns .kit/budget.conf). Resolved from THIS
# script's own directory, never $PWD. A tree without the guard simply has no WIP ceiling — `claim`
# keeps working, which is the upgrade path for an adopter who has not taken the guard.
BC_GUARD=$(dirname -- "$BC_SELF")/runaway-guard.sh

# SWAS-945: the PR-state evidence (bc_ev_pr) reaches gh, and it is read inside command substitutions, so a pin set there would die with the subshell. The
# trust-store probe (scripts/gh-tls.sh) runs ONCE here, in the parent shell, before the verbs that read that evidence: release and release-ref (the --stale proof)
# and status. claim, check and claim-ref never reach gh and are not probed. A missing library means no probe.
BC_GHTLS=$(dirname -- "$BC_SELF")/gh-tls.sh
# shellcheck source=scripts/gh-tls.sh
if [ -f "$BC_GHTLS" ]; then . "$BC_GHTLS"; fi

# SWAS-1292 (P4a-2, Q4): BOARD_CLAIM_REMOTE is deprecated. One line on stderr, once per run, before any verb runs, in every mode;
# it changes nothing else (not BC_REMOTE, not an exit code, not stdout). An empty value is set (the rule at the top of this file).
bc_deprecation() {
  if [ -n "${BOARD_CLAIM_REMOTE+x}" ]; then # MUT-BC2-SET
    printf '%s\n' "board-claim: BOARD_CLAIM_REMOTE is deprecated: it still names the claim remote in this release; a later release reads origin only (SWAS-1292 Q4)." >&2 # MUT-BC2-WARN
  fi
  return 0
}

bc_cmd="${1:-}"
[ $# -gt 0 ] && shift || true
case "$bc_cmd" in
  claim|release|move|check|status|claim-ref|release-ref|publish) bc_deprecation ;;
esac
case "$bc_cmd" in
  release|status|release-ref)
    if command -v kit_gh_tls_pin >/dev/null 2>&1; then kit_gh_tls_pin; fi ;;
esac
case "$bc_cmd" in
  claim)       if do_claim       "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  release)     if do_release     "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  move)        if do_move        "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  check)       if do_check       "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  status)      if do_status      "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  claim-ref)   if do_claim_ref   "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  release-ref) if do_release_ref "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  publish)     if do_publish     "$@"; then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  --selftest)  BC_ISO_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX" 2>/dev/null || echo '')
               if selftest;            then bc_rc_main=0; else bc_rc_main=$?; fi ;;
  -h|--help) bc_usage; bc_rc_main=2 ;;
  *)         bc_usage; bc_rc_main=2 ;;
esac
exit "$bc_rc_main"
