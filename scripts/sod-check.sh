#!/bin/sh
# sod-check.sh — neutral separation-of-duties gate (the FLOOR; forge-agnostic).
# PASS iff at least one approver identity is distinct from the PR/MR author AND from
# every commit-author — i.e. a ratifier exists who did not author the work. Pure
# identity-set comparison; NO forge-specific code. A per-forge adapter (e.g.
# docs/operations/sod-gate.github.yml, or GitLab native approval rules) supplies inputs.
#   Inputs (env; identities space/newline-separated; normalized: trimmed + case-folded;
#           each token is ONE identity — embedded spaces are reinterpreted as separators):
#     SOD_AUTHOR          the PR/MR author identity (required)
#     SOD_APPROVERS       approving-reviewer identities
#     SOD_COMMIT_AUTHORS  commit-author identities on the branch
#   exit 0 — PASS (a distinct ratifier exists)
#   exit 1 — FAIL (no distinct ratifier) OR unverifiable under CI/--require (fail-closed)
#   exit 2 — UNVERIFIED (inputs absent) when NOT under CI/--require — NOT a pass.
# Honest ceiling: this proves the IDENTITY logic. Server-side enforcement is the adopter's
# branch-protection / forge approval rules; the ratifying identity must be one the building
# agent cannot assume. See docs/operations/separation-of-duties.md.
#   usage: sh scripts/sod-check.sh [--require] | --seat-approvals | --owner | --selftest
# THIRD MODE — `--owner` (SWAS-1084 PR 4): the trunk legs T1-T5 and TF, a pure comparison of the
# declaration states and the forge identities passed in as env; see owner_legs() below.
# SECOND MODE — `--seat-approvals` (A5, `D-240825-1`; the SENTENCE RULE was RETIRED 2026-08-28):
# DETECT whether a declared RATIFICATION SEAT is among the approvers, BY LOGIN. Same file because it
# is the same question one level down — who ratified, and on what standing. It reports; it does not
# grade. The approval BODY is never read (see the retirement note above seat_approvals() below).
# What it changes: Read-only — pure identity-set comparison (author vs approvers vs commit-authors), plus seat DETECTION by login; mutates nothing.
# Guardrails: exit 0 only when a distinct ratifier exists; fail-closed (exit 1) when unverifiable under CI/--require; exit 2 (UNVERIFIED, NOT a pass) when inputs are absent off-CI; proves the logic only — server-side enforcement is the adopter's branch protection.
set -eu

REQUIRE="${REQUIRE:-0}"
[ -n "${CI:-}" ] && REQUIRE=1
for a in "$@"; do
  case "$a" in
    --require) REQUIRE=1 ;;
    --selftest) ;;    # dispatched below
    --seat-approvals) ;; # dispatched below
    --seat-bodies) ;;    # DEPRECATED ALIAS of --seat-approvals; dispatched below
    --owner) ;;          # dispatched below
    -*) echo "usage: sod-check.sh [--require] | --seat-approvals | --owner | --selftest" >&2; exit 2 ;;
  esac
done

# normalize a blob of identities -> one lowercased, trimmed, de-duped identity per line.
norm() {
  printf '%s' "$1" | tr ' \t' '\n' | tr '[:upper:]' '[:lower:]' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | sort -u || true
}

# decide: prints the verdict and EXITS with the status (mirrors branch-protection.sh's
# classify() — exit-in-function so the run path terminates; selftest calls it in a subshell).
decide() {
  author=$(norm "${SOD_AUTHOR:-}")
  approvers=$(norm "${SOD_APPROVERS:-}")
  commit_authors=$(norm "${SOD_COMMIT_AUTHORS:-}")
  if [ -z "$author" ] || [ -z "$approvers" ]; then
    if [ "$REQUIRE" = "1" ]; then
      echo "FAIL: separation-of-duties unverifiable (missing author or approvers) and verification is required (CI/--require)."
      exit 1
    fi
    echo "UNVERIFIED: supply SOD_AUTHOR + SOD_APPROVERS. (NOT a pass.)"
    exit 2
  fi
  # excluded = the author plus everyone who committed (a code author cannot be the sole ratifier).
  excluded=$(printf '%s\n%s\n' "$author" "$commit_authors" | grep -v '^$' | sort -u || true)
  # A distinct ratifier = an approver in NONE of the excluded identities. Compared with grep -x -F
  # (whole-line, FIXED strings): identities match LITERALLY — never as a glob or regex, never
  # word-split — so a token like '*' or 'a.b' is a literal identity and the verdict can NEVER depend
  # on the working directory. -F takes the newline-separated excluded set as multiple fixed patterns.
  ratifier=$(printf '%s\n' "$approvers" | grep -vxF -- "$excluded" | head -n 1 || true)
  if [ -n "$ratifier" ]; then
    echo "OK: separation-of-duties satisfied — '$ratifier' ratified work it did not author."
    exit 0
  fi
  echo "FAIL: no approver is distinct from the author and all commit-authors — author cannot ratify own work."
  exit 1
}

# ── --seat-approvals: the RATIFICATION-SEAT mode (A5, `D-240825-1`) ─────────────────────────────────
# A DIFFERENT question from decide()'s. decide() asks whether a distinct ratifier EXISTS. This mode
# asks WHICH of the approvers is a declared ratification SEAT — an account that is the maintainer's
# own second identity, declared in .kit/ratification-seats.conf.
#
# WHY IT EXISTS. On a solo repo the second identity satisfies decide() perfectly while providing no
# second person. That is not a fake control: the seat keeps `agent ≠ ratifier` while no agent
# session can act as the seat's login or bypass the review requirement, because the building agent
# then cannot mint that approval, and that property is friction-test-real. What it is NOT is
# two-person review. The 2026-08-25 evaluation found 8/8 recent merged PRs with author = merger and
# the seat as sole approver, against docs saying that does not satisfy SoD. The ruling reclassified
# the seat rather than retiring it, and this mode is how the reclassification travels with each PR.
#
# ── THE SENTENCE RULE IS RETIRED (owner ruling, 2026-08-28). This mode used to read the approval BODY
# and require the phrase "Ratification seat" in it, failing the check when it was absent. That graded
# a human's typing, not the change: the disclosure is derivable from the LOGIN, which the forge
# supplies and which no body text can make truer, so demanding it be retyped added a way to be wrong
# and no way to be safer. The caller now DERIVES the disclosure from this mode's output and prints it
# as a ::notice. The body is not read at all — there is no phrase to match, and no FAIL path for a
# missing sentence.
#
# ── HONEST CEILING, STATED FIRST. THIS DETECTS AN IDENTITY. It does not prove a human read the diff.
# Its whole value is that the PR page cannot silently read as an independent second approval — the
# disclosure is emitted beside the approval instead of living in a doc nobody opens. Do not quote a
# zero exit here as "separation of duties satisfied"; it is the opposite claim, recorded.
#
# EXIT 1 MEANS "NO SEAT APPROVED", NOT "SOMETHING IS WRONG". A PR with no approvals at all, or
# approvals only from non-seat accounts, is the ordinary case and exits 1 — the caller's cue to print
# nothing. Grading presence is decide()'s job and the forge's; this mode has no opinion on it.
#   Inputs (env): SOD_SEATS      space/newline-separated seat logins (case-folded)
#                 SOD_APPROVALS  one approval per line: <login>[<TAB><body>]  (the body is IGNORED)
#   stdout — the declared seat login(s) that approved, one per line
#   exit 0 — at least one declared seat approved · 1 — none did.
SOD_TAB=$(printf '\t')

seat_approvals() {
  _seats=$(norm "${SOD_SEATS:-}")
  if [ -z "$_seats" ]; then
    echo "none: seat-approvals — no ratification seats declared (SOD_SEATS empty)."
    return 1
  fi
  _seen=0
  while IFS= read -r _ln || [ -n "$_ln" ]; do
    [ -n "$_ln" ] || continue
    # The BODY is deliberately not extracted: since the sentence rule was retired there is nothing in
    # it this mode reads. The <TAB><body> shape stays in the input contract so the caller's jq
    # projection is unchanged (and so a future mode can use it without a caller change).
    _login=${_ln%%"$SOD_TAB"*}
    _login=$(printf '%s' "$_login" | tr '[:upper:]' '[:lower:]' \
      | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$_login" ] || continue
    # -xF: a seat login is a LITERAL whole-line identity, never a glob or a regex — the same rule
    # decide() applies, for the same reason (a login is data, and data must not become a pattern).
    printf '%s\n' "$_seats" | grep -qxF -- "$_login" || continue
    _seen=$((_seen + 1))
    # THE OUTPUT IS THE LOGIN, BARE, one per line — the caller renders the disclosure prose around it.
    printf '%s\n' "$_login"
  done <<SOD_APPROVALS_EOF
${SOD_APPROVALS:-}
SOD_APPROVALS_EOF
  if [ "$_seen" = 0 ]; then
    echo "none: seat-approvals — no approval from a declared seat on this change."
    return 1
  fi
  return 0
}

# ── --owner: the TRUNK-LEGS mode (SWAS-1084 PR 4; E5 G2.1, G2.2, G3, G5; N4) ────────────────────────
# A THIRD question, same file: given the declaration read at the pushed tip and at `before`, and the
# forge's identities for the push, which of the legs T1, T2, T3, T4, T5 and TF fire? Pure comparison:
# NO git, NO gh, NO file read. The caller (the judge step of profiles/adopter-trunk-trace.yml) reads
# the declaration through `promotion-verify.sh rel-read` and the identities through `trunk-read`.
#   Inputs (env; every STATE is required, and an empty value is never read as "undeclared"):
#     SOD_MODE observe|enforce · SOD_OWNER (login) · SOD_OWNER_TYPE User|Organization
#     SOD_TIP_REL, SOD_BEFORE_REL         fallback|team|error (before also none, only on a first push)
#     SOD_TIP_AGENT, SOD_TIP_AGENT_ST     a login; undeclared|ok|malformed (and the same at BEFORE)
#     SOD_TIP_DECL_APPROVERS, ..._ST      the set; undeclared|ok|malformed|malformed-agent (and BEFORE)
#     SOD_READ ok|bot-no-pr|failed <word> (api, gate, multi-match, merged-by, outputs, ...)
#     SOD_KIND pr|direct · SOD_PR_AUTHOR, SOD_MERGER, SOD_ACTOR (logins) · SOD_FIRST_PUSH 0|1
#     SOD_T3_TOUCH 0|1 (a commit in the range touched .kit/dials.conf or CLAUDE.md) · SOD_T5_TOUCH 0|1
#   Output: one line per leg (T1 T2 T3 T4 T5 TF), then one `owner:` verdict line. A leg line is
#     `<leg>: PASS|FAIL|NOTICE|MISSING|na: <fixed reason>`. A raw value is never echoed: a login or a
#     state outside its closed set is refused by NAME, so no line can start with "::" (C4b).
#   exit 0 — no leg is red · 1 — a leg is red, or an input is missing under CI/--require (C8)
#   exit 2 — an input is missing and NOT under CI/--require (UNVERIFIED, not a pass).
#   T1, T2 red in either mode · T3 and TF follow SOD_MODE (red under enforce, a notice under observe)
#   · T4 and T5 never red. "Declared" means an agent reads `ok` at the tip or at before.
_ow_bad() {  # name: an input is missing or not a known state (C8)
  if [ "$REQUIRE" = "1" ]; then
    echo "owner: FAIL - input $1 missing or not a known state"
    return 1
  fi
  echo "owner: UNVERIFIED - input $1 missing or not a known state (NOT a pass)"
  return 2
}

_ow_need() {  # name value 'a|b|c': the whole value must be one member (a value holding '|' is refused)
  case "$2" in ''|*'|'*) _ow_badname=$1; return 1 ;; esac
  case "|$3|" in *"|$2|"*) return 0 ;; esac
  _ow_badname=$1
  return 1
}

# The login rule, as pv_rel_login_ok: 1-39 bytes of the spelled-out alphabet, plus an optional [bot].
_ow_login_ok() {
  _ow_lv=${1%'[bot]'}
  [ -n "$_ow_lv" ] || return 1
  case "$_ow_lv" in *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac
  [ "${#_ow_lv}" -le 39 ]
}

_ow_agentst() {  # state login: an `ok` agent needs a gated login; the other states carry none
  case "$1" in
    undeclared|malformed) return 0 ;;
    ok) _ow_login_ok "$2" ;; # MUT-OWNERSTATE
    *) return 1 ;;
  esac
}

_ow_appset_ok() {  # a non-empty set of gated logins, single-space separated
  [ -n "$1" ] || return 1
  printf '%s\n' "$1" | tr ' ' '\n' | while IFS= read -r _ow_tok; do
    _ow_login_ok "$_ow_tok" || exit 1
  done
}

_ow_appset() {  # state set
  [ "$1" = ok ] || return 0
  _ow_appset_ok "$2"
}

# Two logins are one identity: through norm, whole-line grep -xF, never a pattern. Empty is never equal.
_ow_same() {
  _ow_a=$(norm "$1")
  [ -n "$_ow_a" ] || return 1
  printf '%s\n' "$(norm "$2")" | grep -qxF -- "$_ow_a"
}

_ow_load() {
  _ow_mode=${SOD_MODE:-}; _ow_owner=${SOD_OWNER:-}; _ow_otype=${SOD_OWNER_TYPE:-}
  _ow_trel=${SOD_TIP_REL:-}; _ow_brel=${SOD_BEFORE_REL:-}
  _ow_tag=${SOD_TIP_AGENT:-}; _ow_tagst=${SOD_TIP_AGENT_ST:-}
  _ow_bag=${SOD_BEFORE_AGENT:-}; _ow_bagst=${SOD_BEFORE_AGENT_ST:-}
  _ow_tapp=${SOD_TIP_DECL_APPROVERS:-}; _ow_tappst=${SOD_TIP_DECL_APPROVERS_ST:-}
  _ow_bapp=${SOD_BEFORE_DECL_APPROVERS:-}; _ow_bappst=${SOD_BEFORE_DECL_APPROVERS_ST:-}
  _ow_read=${SOD_READ:-}; _ow_kind=${SOD_KIND:-}; _ow_pra=${SOD_PR_AUTHOR:-}
  _ow_merger=${SOD_MERGER:-}; _ow_actor=${SOD_ACTOR:-}
  _ow_first=${SOD_FIRST_PUSH:-}; _ow_t3t=${SOD_T3_TOUCH:-}; _ow_t5t=${SOD_T5_TOUCH:-}
  return 0
}

_ow_val_flags() {
  _ow_need SOD_MODE "$_ow_mode" 'observe|enforce' || return 1
  _ow_need SOD_FIRST_PUSH "$_ow_first" '0|1' || return 1
  _ow_need SOD_T3_TOUCH "$_ow_t3t" '0|1' || return 1
  _ow_need SOD_T5_TOUCH "$_ow_t5t" '0|1' || return 1
  return 0
}

_ow_val_tip() {
  _ow_need SOD_TIP_REL "$_ow_trel" 'fallback|team|error' || return 1
  _ow_need SOD_TIP_AGENT_ST "$_ow_tagst" 'undeclared|ok|malformed' || return 1
  _ow_agentst "$_ow_tagst" "$_ow_tag" || { _ow_badname=SOD_TIP_AGENT; return 1; }
  _ow_need SOD_TIP_DECL_APPROVERS_ST "$_ow_tappst" 'undeclared|ok|malformed|malformed-agent' || return 1
  _ow_appset "$_ow_tappst" "$_ow_tapp" || { _ow_badname=SOD_TIP_DECL_APPROVERS; return 1; }
  [ "$_ow_tagst" = ok ] || _ow_tag=
  [ "$_ow_tappst" = ok ] || _ow_tapp=
  return 0
}

_ow_val_before() {
  if [ "$_ow_first" = 1 ]; then  # a first push has no parent declaration: before is not read
    _ow_brel=none; _ow_bagst=undeclared; _ow_bag=; _ow_bappst=undeclared; _ow_bapp=
    return 0
  fi
  _ow_need SOD_BEFORE_REL "$_ow_brel" 'fallback|team|error' || return 1
  _ow_need SOD_BEFORE_AGENT_ST "$_ow_bagst" 'undeclared|ok|malformed' || return 1
  _ow_agentst "$_ow_bagst" "$_ow_bag" || { _ow_badname=SOD_BEFORE_AGENT; return 1; }
  _ow_need SOD_BEFORE_DECL_APPROVERS_ST "$_ow_bappst" 'undeclared|ok|malformed|malformed-agent' || return 1
  _ow_appset "$_ow_bappst" "$_ow_bapp" || { _ow_badname=SOD_BEFORE_DECL_APPROVERS; return 1; }
  [ "$_ow_bagst" = ok ] || _ow_bag=
  [ "$_ow_bappst" = ok ] || _ow_bapp=
  return 0
}

_ow_readok() {  # ok, bot-no-pr, or "failed <word>" (lowercase word, hyphen allowed); nothing else
  case "$1" in
    ok|bot-no-pr) return 0 ;;
    "failed "*)
      _ow_w=${1#failed }
      [ -n "$_ow_w" ] || return 1
      case "$_ow_w" in *[!abcdefghijklmnopqrstuvwxyz-]*) return 1 ;; esac
      return 0 ;;
  esac
  return 1
}

_ow_val_read() {
  _ow_readok "$_ow_read" || { _ow_badname=SOD_READ; return 1; }
  if [ "$_ow_read" != ok ]; then  # no identity to judge: nothing from the failed read is kept
    _ow_kind=; _ow_pra=; _ow_merger=; _ow_actor=
    return 0
  fi
  _ow_need SOD_KIND "$_ow_kind" 'pr|direct' || return 1
  if [ "$_ow_kind" = pr ]; then
    _ow_login_ok "$_ow_pra" || { _ow_badname=SOD_PR_AUTHOR; return 1; }
    _ow_login_ok "$_ow_merger" || { _ow_badname=SOD_MERGER; return 1; }
  else
    _ow_login_ok "$_ow_actor" || { _ow_badname=SOD_ACTOR; return 1; }
  fi
  return 0
}

# The owner pair is judged only where a leg can use it: a declared tree, or one whose declaration is
# unknown (a force push). On an undeclared tree every leg is na and an empty owner is not an input error.
_ow_val_owner() {
  _ow_declared || _ow_declunk || return 0
  _ow_need SOD_OWNER_TYPE "$_ow_otype" 'User|Organization' || return 1
  _ow_login_ok "$_ow_owner" || { _ow_badname=SOD_OWNER; return 1; }
  return 0
}

_ow_validate() {
  _ow_val_flags || return 1
  _ow_val_tip || return 1
  _ow_val_before || return 1
  _ow_val_owner || return 1
  _ow_val_read || return 1
  return 0
}

_ow_declared() { [ "$_ow_tagst" = ok ] || [ "$_ow_bagst" = ok ]; }
# On a non-first push whose before reading is unreadable (a force push), "declared" is UNKNOWN, not false.
_ow_declunk() { [ "$_ow_first" != 1 ] && [ "$_ow_brel" = error ]; } # MUT-FORCEUNDECL
_ow_idok() { [ "$_ow_read" = ok ]; } # MUT-TRUNKBOTOPEN
_ow_anyfb() { [ "$_ow_trel" = fallback ] || [ "$_ow_brel" = fallback ]; } # MUT-TFTIPONLY

# "The identity" is the merger of a PR merge, the pusher of a direct push (E5 G2.2).
_ow_ident() {
  if [ "$_ow_kind" = pr ]; then _ow_id=$_ow_merger; else _ow_id=$_ow_actor; fi
  return 0
}

# A finding in the leg's mode (T3, TF): FAIL under enforce, a NOTICE under observe.
_ow_find() {  # leg reason
  if [ "$_ow_mode" = enforce ]; then # MUT-FINDEITHER
    printf '%s: FAIL: %s\n' "$1" "$2"
    _ow_rc=1
  else
    printf '%s: NOTICE: %s (observe: not red)\n' "$1" "$2"
  fi
  return 0
}

# A missing input follows its leg's mode (E5 G2.1, revision 3): MISSING and red under enforce.
_ow_miss() {  # leg reason
  if [ "$_ow_mode" = enforce ]; then # MUT-MISSINGEITHER
    printf '%s: MISSING: %s\n' "$1" "$2"
    _ow_rc=1
  else
    printf '%s: NOTICE: %s (observe: not red)\n' "$1" "$2"
  fi
  return 0
}

_ow_t1() {
  [ "$_ow_trel" != error ] || { echo 'T1: MISSING: the tip reading is unavailable'; _ow_rc=1; return 0; }
  [ "$_ow_tagst" = ok ] || { echo 'T1: na: no agent declared at the tip'; return 0; }
  [ "$_ow_trel" != fallback ] || { echo 'T1: na: the one-account fallback lets the agent be the owner'; return 0; }
  if _ow_same "$_ow_tag" "$_ow_owner"; then # MUT-T1
    echo 'T1: FAIL: the declared agent is the repository owner'
    _ow_rc=1
    return 0
  fi
  echo 'T1: PASS: the declared agent is not the repository owner'
  return 0
}

_ow_t2() {
  [ "$_ow_trel" != error ] || { echo 'T2: MISSING: the tip reading is unavailable'; _ow_rc=1; return 0; }
  if [ "$_ow_tappst" = malformed-agent ]; then # MUT-T2
    echo 'T2: FAIL: a declared approver is the declared agent'
    _ow_rc=1
    return 0
  fi
  [ "$_ow_tagst" = ok ] || { echo 'T2: na: no agent declared at the tip'; return 0; }
  echo 'T2: PASS: no declared approver is the declared agent'
  return 0
}

# T3 fires when the reading differs between before and the tip, or a governed file was touched (G5).
_ow_differs() {
  [ "$_ow_trel" = "$_ow_brel" ] || return 0
  [ "$_ow_tagst" = "$_ow_bagst" ] || return 0
  [ "$_ow_tappst" = "$_ow_bappst" ] || return 0
  [ "$(norm "$_ow_tag")" = "$(norm "$_ow_bag")" ] || return 0
  [ "$(norm "$_ow_tapp")" = "$(norm "$_ow_bapp")" ] || return 0
  return 1
}

_ow_t3trigger() {
  [ "$_ow_t3t" = 1 ] && return 0
  [ "$_ow_brel" = error ] && return 0
  _ow_differs && return 0 # MUT-T3NODIFF
  return 1
}

_ow_t3() {
  _ow_declared || _ow_declunk || { echo 'T3: na: no agent declared at the tip or before'; return 0; }
  [ "$_ow_first" != 1 ] || { echo 'T3: na: first push, no parent declaration'; return 0; }
  _ow_t3trigger || { echo 'T3: PASS: the declaration is unchanged and no governed file was touched'; return 0; }
  [ "$_ow_brel" != error ] || { _ow_miss T3 'the parent reading is unavailable'; return 0; }
  [ "$_ow_trel" != error ] || { _ow_miss T3 'the tip reading is unavailable'; return 0; }
  if [ "$_ow_bagst" = ok ] && [ "$_ow_tagst" != ok ]; then
    _ow_find T3 'the declared agent was removed by this push'
    return 0
  fi
  _ow_idok || { _ow_miss T3 'the pusher identity could not be read'; return 0; }
  if [ "$_ow_bagst" = ok ] && _ow_same "$_ow_id" "$_ow_bag"; then # MUT-T3SELF
    _ow_find T3 'the pusher is the agent declared before this push'
    return 0
  fi
  if [ "$_ow_brel" = fallback ] && ! _ow_same "$_ow_id" "$_ow_owner"; then
    _ow_find T3 'the one-account fallback held before this push and the pusher is not the owner'
    return 0
  fi
  echo 'T3: PASS: the pusher is neither the parent agent nor a non-owner under the fallback'
  return 0
}

# T4 reads before: advisory. A person may legitimately open the PR, so it is never red (G3).
_ow_t4() {
  _ow_declared || { echo 'T4: na: no agent declared at the tip or before'; return 0; }
  { [ "$_ow_bagst" = ok ] && [ "$_ow_read" = ok ] && [ "$_ow_kind" = pr ]; } \
    || { echo 'T4: na: needs an agent declared before this push and a matched PR'; return 0; }
  if _ow_same "$_ow_pra" "$_ow_bag"; then
    echo 'T4: PASS: the PR author is the agent declared before this push'
    return 0
  fi
  echo 'T4: NOTICE: the PR author is not the agent declared before this push (advisory, never red)'; return 0 # MUT-T4ENFORCE
}

# T5 flags a change to the judge or its scripts: advisory, never red (G3).
_ow_t5() {
  _ow_declared || { echo 'T5: na: no agent declared at the tip or before'; return 0; }
  [ "$_ow_first" != 1 ] || { echo 'T5: na: first push, the baseline touches every path'; return 0; }
  [ "$_ow_t5t" = 1 ] || { echo 'T5: PASS: the push does not touch the trunk judge or its scripts'; return 0; }
  echo 'T5: NOTICE: the push touches the trunk judge or its scripts (advisory, never red)'; return 0 # MUT-T5ENFORCE
}

# TF: author, merger and a User owner are one login under a fallback reading, at either reading.
_ow_tfsame() {
  if [ "$_ow_kind" = direct ]; then _ow_fa=$_ow_actor; _ow_fm=$_ow_actor; else _ow_fa=$_ow_pra; _ow_fm=$_ow_merger; fi
  _ow_same "$_ow_fa" "$_ow_fm" && _ow_same "$_ow_fa" "$_ow_owner"
}

_ow_tf() {
  _ow_declared || { echo 'TF: na: no agent declared at the tip or before'; return 0; }
  _ow_anyfb || { echo 'TF: na: no one-account fallback reading'; return 0; }
  _ow_idok || { _ow_miss TF 'the author and merger identities could not be read'; return 0; }
  [ "$_ow_otype" = User ] || { echo 'TF: PASS: the owner is an organization'; return 0; }
  _ow_tfsame || { echo 'TF: PASS: the author, merger and owner are not one login'; return 0; }
  _ow_find TF 'the author, merger and owner are one login: below the minimum'
  return 0
}

_ow_verdict() {
  if [ "$_ow_rc" != 0 ]; then
    echo 'owner: FAIL - at least one leg is red'
    return 1
  fi
  _ow_declared || { _ow_declunk && { echo 'owner: NOTICE - the declaration could not be read at the parent (observe: not red)'; return 0; }; }
  _ow_declared || { echo 'owner: NOTICE - no agent declared at the tip or before; every leg is na'; return 0; }
  echo 'owner: PASS - no leg is red'
  return 0
}

owner_legs() {
  [ -n "${SOD_MODE:-}" ] || { _ow_bad SOD_MODE || return $?; } # MUT-OWNERVACUOUS
  _ow_load
  _ow_validate || { _ow_bad "$_ow_badname" || return $?; }
  _ow_ident
  _ow_rc=0
  _ow_t1; _ow_t2; _ow_t3; _ow_t4; _ow_t5; _ow_tf
  _ow_verdict || return $?
  return 0
}

selftest() {
  st=0
  chk() {  # expect author approvers commit_authors require label
    e=$1; a=$2; ap=$3; ca=$4; req=$5; lbl=$6
    ( SOD_AUTHOR="$a"; SOD_APPROVERS="$ap"; SOD_COMMIT_AUTHORS="$ca"; REQUIRE="$req"; decide ) >/dev/null 2>&1 && g=0 || g=$?
    if [ "$g" = "$e" ]; then echo "selftest PASS: $lbl -> exit $g"; else echo "selftest FAIL: $lbl want $e got $g"; st=1; fi
  }
  chk 0 'agent-bot' 'alice'             'agent-bot'      0 "distinct approver"
  chk 1 'alice'     'alice'             'alice'          0 "author-only approves"
  chk 1 'agent-bot' 'bob'               'agent-bot bob'  0 "approver also committed"
  chk 2 'agent-bot' ''                  'agent-bot'      0 "no approvals (no CI) -> UNVERIFIED"
  chk 1 'agent-bot' ''                  'agent-bot'      1 "no approvals + require -> FAIL"
  chk 0 'agent-bot' 'agent-bot alice'   'agent-bot'      0 "distinct + author also approved"
  chk 1 'Agent-Bot' 'agent-bot'         'Agent-Bot'      0 "casing normalized -> same identity FAIL"
  chk 1 '*'         '*'                 ''               0 "metachar identity compared literally (no glob)"
  chk 0 'a.ice'     'alice'             ''               0 "regex metachar in author is literal (grep -F), not a pattern"

  # ── --seat-approvals (A5, `D-240825-1`; sentence rule RETIRED 2026-08-28). A DIFFERENT question
  # from decide()'s: not "does a distinct ratifier exist" but "WHICH approver is a declared seat".
  # 0 = a seat approved (the caller prints the disclosure); 1 = none did (the caller prints nothing).
  # Neither is a verdict on the change — this mode reports, it does not grade.
  seat_chk() {  # expect seats approvals label
    e=$1; s=$2; ap=$3; lbl=$4
    ( SOD_SEATS="$s"; SOD_APPROVALS="$ap"; seat_approvals ) >/dev/null 2>&1 && g=0 || g=$?
    if [ "$g" = "$e" ]; then echo "selftest PASS: $lbl -> exit $g"; else echo "selftest FAIL: $lbl want $e got $g"; st=1; fi
  }
  _TAB=$(printf '\t')
  seat_chk 0 'octocat' "octocat${_TAB}Ratification seat — same human as the author." \
    "seat approval WITH the old sentence -> still DETECTED (the alias case)"
  # ★ THE RETIREMENT, ASSERTED. Under the old rule this exact input was the FAIL leg. It is now the
  # ordinary, expected shape of a seat approval: GitHub's approve button submits an empty body.
  seat_chk 0 'octocat' "octocat${_TAB}" \
    "seat approval with an EMPTY body -> DETECTED (the sentence rule is retired)"
  seat_chk 0 'octocat' "octocat" \
    "…and with NO tab at all (a bare login line) -> DETECTED"
  seat_chk 1 'octocat' "alice${_TAB}" \
    "NON-seat approval -> NOT a seat (exit 1: the caller prints nothing)"
  seat_chk 1 'octocat' "" \
    "no approvals at all -> no seat detected"
  seat_chk 1 '' "octocat${_TAB}lgtm" \
    "no seats DECLARED -> nothing can be a seat (an adopter with no seats file)"
  seat_chk 0 'Octocat' "octocat${_TAB}lgtm" \
    "seat login is case-folded, so a cased declaration still binds"
  seat_chk 1 'octocat' "octoca${_TAB}lgtm" \
    "a login that merely PREFIXES a seat is not that seat (whole-line -xF match)"
  ( SOD_SEATS='octocat'; SOD_APPROVALS="octocat${_TAB}"; seat_approvals ) 2>/dev/null \
    | grep -qxF "octocat" \
    && echo "selftest PASS: the detected seat LOGIN is printed bare, for the caller's disclosure" \
    || { echo "selftest FAIL: seat_approvals did not print the detected login"; st=1; }
  # THE BODY IS NOT READ, ASSERTED: a body that is itself a rival seat login must not be detected.
  ( SOD_SEATS='octocat'; SOD_APPROVALS="alice${_TAB}octocat"; seat_approvals ) >/dev/null 2>&1 \
    && { echo "selftest FAIL: a seat login appearing in the BODY was treated as a seat approval"; st=1; } \
    || echo "selftest PASS: the approval BODY is not read (a seat login in the body is not a seat approval)"

  # ── --owner (SWAS-1084 PR 4). Pure env cells. owner_base is a declared tree where no leg fires;
  # each cell edits it with an override string. "@empty" in front skips the base (no inputs at all).
  # Every cell also fails if any output line starts with "::" (C4b: no workflow command from data).
  owner_base() {
    SOD_MODE=enforce; SOD_OWNER=owner-login; SOD_OWNER_TYPE=User
    SOD_TIP_REL=team; SOD_BEFORE_REL=team
    SOD_TIP_AGENT=agent-login; SOD_TIP_AGENT_ST=ok
    SOD_BEFORE_AGENT=agent-login; SOD_BEFORE_AGENT_ST=ok
    SOD_TIP_DECL_APPROVERS=owner-login; SOD_TIP_DECL_APPROVERS_ST=ok
    SOD_BEFORE_DECL_APPROVERS=owner-login; SOD_BEFORE_DECL_APPROVERS_ST=ok
    SOD_READ='ok'; SOD_KIND='pr'; SOD_PR_AUTHOR='agent-login'; SOD_MERGER='owner-login'; SOD_ACTOR='owner-login'
    SOD_FIRST_PUSH=0; SOD_T3_TOUCH=0; SOD_T5_TOUCH=0
  }
  owner_chk() {  # expect label overrides [text the output must hold] [text it must not hold]
    e=$1; lbl=$2; ov=$3; want=${4:-}; nope=${5:-}; ob=1
    case "$ov" in "@empty"*) ob=0; ov=${ov#@empty} ;; esac
    out=$( ( REQUIRE=1; [ "$ob" = 0 ] || owner_base; eval "$ov"; owner_legs ) 2>&1 ) && g=0 || g=$?
    ok=1
    [ "$g" = "$e" ] || ok=0
    if [ -n "$want" ] && ! printf '%s\n' "$out" | grep -qF -- "$want"; then ok=0; fi
    if [ -n "$nope" ] && printf '%s\n' "$out" | grep -qF -- "$nope"; then ok=0; fi
    if printf '%s\n' "$out" | grep -q '^::'; then ok=0; fi
    if [ "$ok" = 1 ]; then echo "selftest PASS: $lbl -> exit $g"; else echo "selftest FAIL: $lbl want $e got $g"; st=1; fi
  }
  # C7: T1 (the declared agent is the owner) and T2 (an approver is the agent) red in EITHER mode.
  owner_chk 1 "sod-owner-t1-agent-is-owner" "SOD_MODE=observe; SOD_TIP_AGENT=owner-login" "T1: FAIL"
  owner_chk 1 "sod-owner-t1-case" "SOD_TIP_AGENT=Agent-Login; SOD_OWNER=agent-login" "T1: FAIL"
  owner_chk 0 "sod-owner-t1-fallback-na" \
    "SOD_TIP_AGENT=owner-login; SOD_TIP_REL=fallback; SOD_BEFORE_REL=fallback" "T1: na" "T1: FAIL"
  owner_chk 1 "sod-owner-t2-malformed-agent" \
    "SOD_MODE=observe; SOD_TIP_DECL_APPROVERS=; SOD_TIP_DECL_APPROVERS_ST=malformed-agent" "T2: FAIL"
  # C8, N4: no inputs under CI fails closed; a state is required and never read as undeclared.
  owner_chk 1 "sod-owner-empty-ci" "@empty" "owner: FAIL - input"
  owner_chk 1 "sod-owner-state-required (a login with no state)" "SOD_TIP_AGENT_ST=" \
    "owner: FAIL - input SOD_TIP_AGENT_ST"
  owner_chk 1 "sod-owner-state-required (an empty login with state ok)" "SOD_TIP_AGENT=" \
    "owner: FAIL - input SOD_TIP_AGENT"
  # C4c: T3 reads the parent's declaration; the removal of the agent is a finding.
  owner_chk 1 "t3-parent-declaration" \
    "SOD_TIP_AGENT=other-login; SOD_MERGER=agent-login; SOD_T3_TOUCH=1" "T3: FAIL"
  owner_chk 1 "t3-agent-login-removed" "SOD_TIP_AGENT_ST=undeclared; SOD_TIP_AGENT=" "T3: FAIL"
  # G5: the readings differ with no touched file: fires. Unchanged readings, no touch: silent.
  owner_chk 1 "trunk-t3-reading-differs-no-touch" \
    "SOD_TIP_AGENT=other-login; SOD_MERGER=agent-login; SOD_T3_TOUCH=0" "T3: FAIL"
  owner_chk 0 "trunk-t3-reading-unchanged-no-touch" "SOD_MERGER=agent-login; SOD_T3_TOUCH=0" \
    "T3: PASS" "T3: FAIL"
  # G2.2: TF reads either reading (before fallback and tip team, then the reverse); the first push.
  owner_chk 1 "trunk-tf-either-reading (before is the fallback)" \
    "SOD_BEFORE_REL=fallback; SOD_PR_AUTHOR=owner-login; SOD_MERGER=owner-login" "below the minimum"
  owner_chk 1 "trunk-tf-either-reading (tip is the fallback)" \
    "SOD_TIP_REL=fallback; SOD_PR_AUTHOR=owner-login; SOD_MERGER=owner-login" "TF: FAIL"
  owner_chk 0 "sod-owner-first-push-t3-na" \
    "SOD_FIRST_PUSH=1; SOD_BEFORE_REL=none; SOD_T3_TOUCH=1" "T3: na: first push, no parent declaration"
  # G2.1: a bad read on a declared tree is a missing input in the leg's mode; undeclared is na.
  owner_chk 1 "sod-owner-missing-declared-enforce (read failed)" \
    "SOD_READ='failed api'; SOD_T3_TOUCH=1" "T3: MISSING"
  owner_chk 1 "sod-owner-missing-declared-enforce (bot with no PR)" \
    "SOD_READ=bot-no-pr; SOD_T3_TOUCH=1" "T3: MISSING"
  owner_chk 0 "sod-owner-missing-declared-observe" \
    "SOD_MODE=observe; SOD_READ='failed api'; SOD_T3_TOUCH=1" "T3: NOTICE"
  owner_chk 0 "sod-owner-missing-undeclared-na" \
    "SOD_TIP_AGENT_ST=undeclared; SOD_BEFORE_AGENT_ST=undeclared; SOD_READ='failed api'; SOD_T3_TOUCH=1" \
    "owner: NOTICE"
  # G3: T4 and T5 are advisory, even under enforce.
  owner_chk 0 "trunk-t4-advisory-under-enforce" "SOD_PR_AUTHOR=owner-login" "T4: NOTICE"
  owner_chk 0 "trunk-t5-advisory-under-enforce" "SOD_T5_TOUCH=1" "T5: NOTICE"
  # C4b: a login that is a workflow command is refused, never echoed, and no line starts with "::".
  owner_chk 1 "trunk-no-workflow-command" "SOD_TIP_AGENT='::error::x'" "owner: FAIL - input" "::error::x"
  # S-1: a force push (before unreadable) leaves "declared" unknown; an undeclared tip is never na.
  _ow_force="SOD_BEFORE_REL=error; SOD_TIP_AGENT_ST=undeclared; SOD_TIP_AGENT=; SOD_BEFORE_AGENT_ST=undeclared; SOD_BEFORE_AGENT=; SOD_TIP_DECL_APPROVERS_ST=undeclared; SOD_TIP_DECL_APPROVERS=; SOD_BEFORE_DECL_APPROVERS_ST=undeclared; SOD_BEFORE_DECL_APPROVERS="
  owner_chk 1 "trunk-force-push-tip-undeclared (enforce)" "$_ow_force" "T3: MISSING" "T3: na"
  owner_chk 0 "trunk-force-push-tip-undeclared (observe)" "SOD_MODE=observe; $_ow_force" "T3: NOTICE" "T3: na"
  # R-2: a T3 finding and a TF finding are notices under observe, never FAIL.
  owner_chk 0 "trunk-find-observe-notice (T3)" \
    "SOD_MODE=observe; SOD_TIP_AGENT=other-login; SOD_MERGER=agent-login; SOD_T3_TOUCH=1" "T3: NOTICE" "FAIL"
  owner_chk 0 "trunk-find-observe-notice (TF)" \
    "SOD_MODE=observe; SOD_BEFORE_REL=fallback; SOD_PR_AUTHOR=owner-login; SOD_MERGER=owner-login" "TF: NOTICE" "FAIL"
  # R-3, S-5: the owner pair is judged only on a declared tree (or a declared-unknown one).
  _ow_undecl="SOD_TIP_AGENT_ST=undeclared; SOD_TIP_AGENT=; SOD_BEFORE_AGENT_ST=undeclared; SOD_BEFORE_AGENT="
  owner_chk 0 "sod-owner-undeclared-empty-owner-type" "$_ow_undecl; SOD_OWNER_TYPE=" "owner: NOTICE" "FAIL"
  owner_chk 0 "sod-owner-undeclared-empty-owner" "$_ow_undecl; SOD_OWNER=" "owner: NOTICE" "FAIL"
  owner_chk 1 "sod-owner-declared-empty-owner-type" "SOD_OWNER_TYPE=" "owner: FAIL - input SOD_OWNER_TYPE"
  owner_chk 1 "sod-owner-declared-empty-owner" "SOD_OWNER=" "owner: FAIL - input SOD_OWNER"
  # R-4: an unreadable tip is never blamed on the push as a removal.
  owner_chk 1 "trunk-t3-tip-unavailable-not-removal" \
    "SOD_TIP_REL=error; SOD_TIP_AGENT_ST=undeclared; SOD_TIP_AGENT=; SOD_TIP_DECL_APPROVERS_ST=undeclared; SOD_TIP_DECL_APPROVERS=" \
    "T3: MISSING: the tip reading is unavailable" "removed by this push"

  [ "$st" = "0" ] && echo "sod-check --selftest: OK"
  return "$st"
}

case "${1:-}" in
  --selftest)       selftest;       exit $? ;;
  --seat-approvals) seat_approvals; exit $? ;;
  # KIT-MODE: owner
  --owner)          owner_legs;     exit $? ;;
  # DEPRECATED ALIAS (2026-08-28). `--seat-bodies` named the retired sentence rule. Kept so an
  # in-flight caller — notably a checked-out BASE tree whose workflow is newer than its scripts, the
  # version-skew case the ratification job is built around — does not fail on an unknown flag. It is
  # the SAME mode: detection by login, no body read.
  --seat-bodies)    echo "sod-check.sh: --seat-bodies is DEPRECATED — it is an alias of --seat-approvals (the seat SENTENCE rule was retired 2026-08-28; the body is not read)." >&2
                    seat_approvals; exit $? ;;
  *) decide ;;
esac
