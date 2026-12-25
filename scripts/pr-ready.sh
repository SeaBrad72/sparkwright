#!/bin/sh
# pr-ready.sh - the draft-ready verb (SWAS-1299; design docs/architecture/2026-12-05-draft-ready-verb-1299-design.md).
#
#   sh scripts/pr-ready.sh <PR> --head <40-hex> [--verify]     (dispatched as: sh scripts/sparkwright ready ...)
#   sh scripts/pr-ready.sh --selftest | --help
#
# PHASE 1 (no --verify): marks the session's OWN open Draft PR ready, only when the head's checks are green (design section 2): at least one check succeeded, none is
# pending, failing or cancelled, every required context the forge reports is present. In a repo whose BASE ci.yml defines a `gate` job the green is the cheap set, and the
# line says so. PHASE 2 (--verify): read-only, ONE read, no wait loop: rc 0 only when a completed non-draft run on that head is green (design section 2). Send the merge ask
# (NEEDS GO) only after phase 2 returns 0, quoting its line. The dial READY_CI_SKIPS_DRAFTS=yes in .kit/dials.conf on the DEFAULT branch (read with gh api, never a fetch,
# never the PR tree) lets phase 1 flip on positive evidence that CI skips Drafts (design section 6).
#
# Exit: 0 done (flipped, already ready, or verified) · 1 not green, nothing changed · 2 refused or usage (another author, closed, merged, malformed PR or sha, or a contributor-mode clone: a P3b pin, E8) ·
#       3 UNVERIFIED (the forge's answer could not be read; nothing changed) · 4 N/A (no forge adapter for this host). Every output line starts `ready:` or `ready --verify:`.
#
# What it changes: phase 1 runs `gh pr ready` (the forge's draft flag on one PR) and nothing else; phase 2 and every refusal write nothing. It writes no git ref, tree or ledger
# note, fetches nothing, and a direct run's only local write is a mktemp scratch directory, which it removes. Before any network call it only READS whether a P3b pin file exists
# for this clone (~/.sparkwright/clones/<key>/pin, <key> by P3b's recipe, the home from the account database and never $HOME); a pin means contributor mode: rc 2, use `sparkwright ready <PR>` (E8).
# Guardrails: the PR must be authored by the session's own `gh` login; <PR> is digits and --head is 40 lowercase hex, both checked before any network call; the gate decision is
# read from the BASE branch's ci.yml (a 404 is not gated, any other read error is rc 3); every unreadable answer is rc 3 except the required-contexts read, which is the one
# unreadable answer that is REPORTED, not refused (only an HTTP 404 means none; any other error skips that leg and the line says "required contexts not readable"); kit_gh_tls_pin runs once.
# Names that come from the forge are printed through prr_clean (control characters removed, 80 characters at most).
# POSIX sh, dash-clean, no `local`. Run `sh scripts/pr-ready.sh --selftest` (hermetic: a fake gh on a scratch PATH).
set -u
set -f

PRR_TAB=$(printf '\t')
PRR_PFX='ready:'
PRR_NOT='NOT marked ready'
PRR_TMP=''
PRR_REQUNREAD=0
# The account home the pin test reads. A file-scope value with NO environment or argument seam: an exported PRR_HOME is overwritten by this line, so it can neither hide a real
# pin nor inject one. '' means the account database (prr_home). Only the selftest's sed-edited COPY of this file changes it (prr_st_mkcopy).
PRR_HOME=''   # MUT-PRRHOME

# prr_clean <text>: a forge-derived name made safe to print (control characters removed, 80 characters at most).
prr_clean() {
  printf '%s' "$1" | tr -d '[:cntrl:]' | cut -c1-80
}

# SWAS-903: the gh-reaching verbs set their own trust store inside the macOS agent sandbox (scripts/gh-tls.sh); a missing library means no probe.
_prr_ghtls=$(dirname -- "$0")/gh-tls.sh
# shellcheck source=scripts/gh-tls.sh
if [ -f "$_prr_ghtls" ]; then . "$_prr_ghtls"; fi

prr_usage_text() {
  echo "usage: sparkwright ready <PR> --head <40-hex> [--verify]"
  echo "       sparkwright ready --selftest"
}
prr_usage() { prr_usage_text >&2; }

prr_cleanup() {
  { [ -n "${PRR_TMP:-}" ] && rm -rf "$PRR_TMP" 2>/dev/null; } || true
  return 0
}

# prr_end <rc> <text...>: print one line and exit. Call it only in the main shell (never inside $( )).
prr_end() {
  _e=$1; shift
  printf '%s PR %s %s\n' "$PRR_PFX" "$PRR_PR" "$*"
  exit "$_e"
}

# prr_gh <gh args...>: stdout in PRR_OUT, stderr in PRR_ERR, rc in PRR_RC.
prr_gh() {
  PRR_OUT=$(gh "$@" 2>"$PRR_TMP/err" </dev/null); PRR_RC=$?
  PRR_ERR=$(cat "$PRR_TMP/err" 2>/dev/null)
}

prr_parse() {
  PRR_PR=''; PRR_HEAD=''; PRR_VERIFY=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --head) [ $# -ge 2 ] || return 1; PRR_HEAD=$2; shift 2 ;;
      --verify) PRR_VERIFY=1; shift ;;
      -*) return 1 ;;
      *) [ -z "$PRR_PR" ] || return 1; PRR_PR=$1; shift ;;
    esac
  done
  case "$PRR_PR" in ''|*[!0-9]*) return 1 ;; esac
  case "$PRR_HEAD" in ''|*[!0-9a-f]*) return 1 ;; esac
  [ "${#PRR_HEAD}" -eq 40 ] || return 1
  return 0
}

prr_host() {
  _u=$(git remote get-url origin 2>/dev/null) || _u=''
  case "$_u" in
    *://*) _u=${_u#*://}; _u=${_u##*@}; _u=${_u%%[/:]*} ;;
    *@*:*) _u=${_u#*@}; _u=${_u%%:*} ;;
    *) _u='' ;;
  esac
  printf '%s' "${_u:-this host}"
}

prr_na() {
  printf '%s N/A - no forge adapter for %s\n' "$PRR_PFX" "$(prr_host)"
  exit 4
}

# ---- E8: a contributor clone (a P3b pin) refuses this kit-mode form, before any network call -------------------------------------------------------------------
# prr_home: the account's home directory from the account database (id, then getent, then macOS dscl), never $HOME and never an argument; a non-empty file-scope PRR_HOME
# (a selftest copy only) wins. Prints an absolute path; any other answer fails (and the caller refuses).
prr_home() {
  if [ -n "$PRR_HOME" ]; then
    case "$PRR_HOME" in /*) printf '%s' "$PRR_HOME"; return 0 ;; esac
    return 1
  fi
  _ph_u=$(id -u 2>/dev/null) || return 1
  _ph_r=$(getent passwd "$_ph_u" 2>/dev/null | cut -d: -f6)
  if [ -z "$_ph_r" ]; then
    _ph_n=$(id -un 2>/dev/null) || return 1
    _ph_r=$(dscl . -read "/Users/$_ph_n" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p')
  fi
  case "$_ph_r" in /*) printf '%s' "$_ph_r"; return 0 ;; esac
  return 1
}

# prr_sha256: stdin to the hex digest (P3b's ct_sha256: sha256sum, else shasum -a 256).
prr_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d ' ' -f 1; return 0; fi
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d ' ' -f 1; return 0; fi
  return 1
}

# prr_cdir: the physical path of this clone's git common dir, run from the working directory (P3b's ct_cdir). GIT_DIR, GIT_COMMON_DIR and GIT_WORK_TREE are dropped for the git call.
prr_cdir() (
  unset GIT_DIR GIT_COMMON_DIR GIT_WORK_TREE
  _pc_c=$(git --no-replace-objects -c core.fsmonitor=false -c core.hooksPath=/dev/null rev-parse --git-common-dir 2>/dev/null) || exit 1
  case "$_pc_c" in /*) ;; *) _pc_c="$(pwd -P)/$_pc_c" ;; esac
  CDPATH='' cd "$_pc_c" 2>/dev/null && pwd -P
)

# prr_keypath <physical common dir>: P3b's ct_pin_keypath (contribute.sh): L = the path lower-cased; L = path -> the path; L exists and is the same directory (a case-insensitive
# filesystem) -> L; L exists and is another directory -> rc 2, ambiguous, no key; else the path. printf '%s', so no newline reaches the hash.
prr_keypath() {
  _pk_l=$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z') || return 1
  [ -n "$_pk_l" ] || return 1
  if [ "$_pk_l" = "$1" ]; then printf '%s' "$1"; return 0; fi
  if [ -e "$_pk_l" ] || [ -L "$_pk_l" ]; then
    if [ "$1" -ef "$_pk_l" ]; then printf '%s' "$_pk_l"; return 0; fi
    return 2
  fi
  printf '%s' "$1"
}

# prr_pin_state: rc 0 this clone has a P3b pin (a symlink, even a dangling one, or anything that exists at the pin path); rc 1 no pin; rc 2 the home or the key could not be read (fail closed).
prr_pin_state() {
  _pp_h=$(prr_home) || return 2
  _pp_d=$(prr_cdir) || return 2
  _pp_k=$(prr_keypath "$_pp_d") || return 2
  _pp_s=$(printf '%s' "$_pp_k" | prr_sha256) || return 2
  case "$_pp_s" in ''|*[!0-9a-f]*) return 2 ;; esac
  [ "${#_pp_s}" -eq 64 ] || return 2
  _pp_f=$_pp_h/.sparkwright/clones/$_pp_s/pin
  if [ -L "$_pp_f" ]; then return 0; fi   # MUT-PIN-SYMLINK
  if [ -e "$_pp_f" ]; then return 0; fi   # MUT-PIN-TEST
  return 1
}

# prr_refuse_pinned: rc 2 for a pinned clone, and for a clone whose pin state could not be read; returns only when there is no pin.
prr_refuse_pinned() {
  prr_pin_state; _pr_s=$?
  if [ "$_pr_s" -eq 1 ]; then return 0; fi
  if [ "$_pr_s" -eq 0 ]; then prr_end 2 "refused: contributor mode: use sparkwright ready $PRR_PR"; fi
  prr_end 2 "refused: could not tell whether this clone is in contributor mode (home or key unreadable) - nothing changed"   # MUT-PIN-OPEN
}

# prr_repo: the repository's name and default branch, and the adapter check (gh must know this host).
prr_repo() {
  if ! command -v gh >/dev/null 2>&1; then prr_end 3 "gh not installed - UNVERIFIED, nothing changed"; fi
  prr_gh repo view --json nameWithOwner,defaultBranchRef --jq '[.nameWithOwner,.defaultBranchRef.name]|join(" ")'
  if [ "$PRR_RC" -ne 0 ]; then
    case "$PRR_ERR" in *'known GitHub host'*) prr_na ;; esac
    prr_end 3 "could not read the repository from the forge - UNVERIFIED, nothing changed"
  fi
  set -- $PRR_OUT
  [ $# -eq 2 ] || prr_end 3 "the repository answer is unreadable - UNVERIFIED, nothing changed"
  case "$1$2" in *[!A-Za-z0-9._/-]*) prr_end 3 "the repository answer is unreadable - UNVERIFIED, nothing changed" ;; esac
  PRR_REPO=$1; PRR_DEF=$2
}

prr_view() {
  prr_gh pr view "$PRR_PR" --json state,isDraft,author,headRefOid,baseRefName \
    --jq '[.state,(.isDraft|tostring),.author.login,.headRefOid,.baseRefName]|join(" ")'
  [ "$PRR_RC" -eq 0 ] || prr_end 3 "could not read the PR from the forge - UNVERIFIED, nothing changed"
  set -- $PRR_OUT
  [ $# -eq 5 ] || prr_end 3 "the PR answer is unreadable - UNVERIFIED, nothing changed"
  PRR_STATE=$1; PRR_DRAFT=$2; PRR_AUTHOR=$3; PRR_CUR=$4; PRR_BASE=$5
  case "$PRR_BASE" in *[!A-Za-z0-9._/-]*) prr_end 3 "the base branch name is unreadable - UNVERIFIED, nothing changed" ;; esac
}

prr_me() {
  prr_gh api user --jq .login
  if [ "$PRR_RC" -ne 0 ] || [ -z "$PRR_OUT" ]; then prr_end 3 "could not read the session login - UNVERIFIED, nothing changed"; fi
  PRR_ME=$PRR_OUT
}

# prr_state: legs 1 of the design: open, authored by the session, at --head. Draft or not is the caller's.
prr_state() {
  case "$PRR_STATE" in
    OPEN) : ;;
    MERGED) prr_end 2 "is merged - refused" ;;
    CLOSED) prr_end 2 "is closed - refused" ;;
    *) prr_end 3 "state is unreadable ($(prr_clean "$PRR_STATE")) - UNVERIFIED, nothing changed" ;;
  esac
  case "$PRR_DRAFT" in true|false) : ;; *) prr_end 3 "draft state is unreadable - UNVERIFIED, nothing changed" ;; esac
  if [ "$PRR_AUTHOR" != "$PRR_ME" ]; then prr_end 2 "is authored by $(prr_clean "$PRR_AUTHOR"), not $(prr_clean "$PRR_ME") - refused"; fi
  if [ "$PRR_CUR" != "$PRR_HEAD" ]; then prr_headmoved; fi
}

prr_headmoved() {
  prr_end 1 "head $PRR_S7: head moved: the PR is at $(printf '%.7s' "$(prr_clean "$PRR_CUR")"), not $PRR_S7 - nothing changed"
}

# prr_recheck: read the PR again just before the verdict that acts (the flip, phase 2's rc 0); a head that moved since the first read is refused.
prr_recheck() {
  prr_view
  prr_state
}

# prr_gated: does the BASE branch's ci.yml define a `gate` job (the 382 gate)? A 404 is not gated; any other read error is rc 3.
prr_gated() {
  prr_gh api "repos/$PRR_REPO/contents/.github/workflows/ci.yml?ref=$PRR_BASE" -H 'Accept: application/vnd.github.raw+json'
  if [ "$PRR_RC" -ne 0 ]; then
    case "$PRR_ERR" in *'HTTP 404'*) PRR_GATED=0; return 0 ;; esac
    prr_end 3 "could not read the base ci.yml - UNVERIFIED, nothing changed"
  fi
  PRR_GATED=0
  if prr_gate_grep <<PRR_EOF
$PRR_OUT
PRR_EOF
  then PRR_GATED=1; fi
}

# prr_gate_grep: the gate detector, on stdin; one function so the selftest runs the very grep the verb runs.
prr_gate_grep() {
  grep -Eq '^  gate:[[:space:]]*(#.*)?$'
}

# prr_checks: PRR_CHK = one "<bucket><TAB><name>" line per check on the head. gh exits non-zero for failing or pending checks, so output decides.
prr_checks() {
  prr_gh pr checks "$PRR_PR" --json bucket,name --jq '.[]|"\(.bucket)\t\(.name)"'
  if [ "$PRR_RC" -ne 0 ] && [ -z "$PRR_OUT" ]; then
    case "$PRR_ERR" in
      *'no checks reported'*) : ;;
      *) prr_end 3 "could not read the checks from the forge - UNVERIFIED, nothing changed" ;;
    esac
  fi
  PRR_CHK=$PRR_OUT
}

# prr_classify: counts and named lists from PRR_CHK.
prr_classify() {
  PRR_NTOT=0; PRR_NPASS=0; PRR_FAILS=''; PRR_PENDS=''
  while IFS="$PRR_TAB" read -r _b _n; do
    [ -n "$_b" ] || continue
    PRR_NTOT=$((PRR_NTOT + 1))
    _n=$(prr_clean "$_n")
    case "$_b" in
      pass) PRR_NPASS=$((PRR_NPASS + 1)) ;;
      skipping) : ;;
      pending) PRR_PENDS="$PRR_PENDS$_n pending, " ;;
      fail) PRR_FAILS="$PRR_FAILS$_n failing, " ;;
      cancel) PRR_FAILS="$PRR_FAILS$_n cancelled, " ;;
      *) PRR_FAILS="$PRR_FAILS$_n ($(prr_clean "$_b")), " ;;
    esac
  done <<EOF
$PRR_CHK
EOF
}

prr_refuse_bad() {
  if [ -n "$PRR_FAILS" ]; then prr_end 1 "head $PRR_S7: $PRR_NOT: ${PRR_FAILS%, } - nothing changed"; fi
  if [ -z "$PRR_PENDS" ]; then return 0; fi
  if [ "$PRR_VERIFY" -eq 1 ]; then prr_end 1 "full run not finished on $PRR_S7 - wait (${PRR_PENDS%, })"; fi
  prr_end 1 "head $PRR_S7: $PRR_NOT: ${PRR_PENDS%, } - nothing changed"
}

prr_haschk() {
  printf '%s\n' "$PRR_CHK" | awk -F'\t' -v c="$1" '$2 == c { f = 1 } END { if (f) exit 0; exit 1 }'
}

# prr_required: the required contexts the forge reports for the base, each must be present in the checks. Only an HTTP 404 means none; any other error sets PRR_REQUNREAD and
# the leg is skipped (not failed), and every printed count says so (a write-access account often cannot read branch protection).
prr_required() {
  PRR_REQN=0; PRR_REQMISS=''; PRR_REQUNREAD=0
  prr_gh api "repos/$PRR_REPO/branches/$PRR_BASE/protection/required_status_checks" --jq '.contexts[]'
  if [ "$PRR_RC" -ne 0 ]; then
    case "$PRR_ERR" in *'HTTP 404'*) : ;; *) PRR_REQUNREAD=1 ;; esac
    return 0
  fi
  while IFS= read -r _c; do
    [ -n "$_c" ] || continue
    PRR_REQN=$((PRR_REQN + 1))
    if ! prr_haschk "$_c"; then PRR_REQMISS="$PRR_REQMISS$(prr_clean "$_c"), "; fi
  done <<EOF
$PRR_OUT
EOF
}

# prr_reqtxt: the required-contexts count as printed, or the plain statement that it could not be read.
prr_reqtxt() {
  if [ "$PRR_REQUNREAD" -eq 1 ]; then printf '(required contexts not readable)'; else printf '(%s required)' "$PRR_REQN"; fi
}

prr_req_leg() {
  prr_required
  if [ -n "$PRR_REQMISS" ]; then
    prr_end 1 "head $PRR_S7: $PRR_NOT: required context ${PRR_REQMISS%, } missing - nothing changed"
  fi
}

# prr_run: the latest ci.yml run for the head (by path and head_sha, newest created_at). PRR_RUNKIND = ok | none | bad | err; never exits.
prr_run() {
  PRR_RUNKIND=err; PRR_RUNID=''; PRR_RUNST=''
  prr_gh api "repos/$PRR_REPO/actions/workflows/ci.yml/runs?head_sha=$PRR_HEAD&per_page=100" \
    --jq '.workflow_runs|sort_by(.created_at)|reverse|.[0]|if . == null then "" else "\(.id) \(.status) \(.conclusion // "none")" end'
  [ "$PRR_RC" -eq 0 ] || return 0
  set -- $PRR_OUT
  case $# in
    0) PRR_RUNKIND=none ;;
    3) case "$1" in
         *[!0-9]*) PRR_RUNKIND=bad ;;
         *) PRR_RUNKIND=ok; PRR_RUNID=$1; PRR_RUNST=$2 ;;
       esac ;;
    *) PRR_RUNKIND=bad ;;
  esac
  return 0
}

# prr_jobs <run id>: PRR_JOBS = "<conclusion-or-status><TAB><name>" per job, every page (a kit run has about 95 jobs; the default page is 30, and a 100-job page drew an HTTP 502).
prr_jobs() {
  PRR_JOBS=''
  case "$1" in ''|*[!0-9]*) PRR_RC=1; return 0 ;; esac
  prr_gh api "repos/$PRR_REPO/actions/runs/$1/jobs?per_page=50" --paginate --jq '.jobs[]|"\(.conclusion // .status)\t\(.name)"'
  PRR_JOBS=$PRR_OUT
}

prr_jobconc() {
  awk -F'\t' -v n="$1" '$2 == n { print $1; exit }' <<PRR_EOF
$PRR_JOBS
PRR_EOF
}

prr_alljobs_skipped() {
  printf '%s\n' "$PRR_JOBS" | awk -F'\t' 'NF >= 2 { n++ } NF >= 2 && $1 != "skipped" { bad = 1 } END { if (n > 0 && !bad) exit 0; exit 1 }'
}

# prr_label_gated: in a gated base the Draft run is the cheap set unless its `changes` job succeeded (a wrong label is the worst a missed read can do).
prr_label_gated() {
  PRR_LABEL=cheap
  prr_run
  [ "$PRR_RUNKIND" = ok ] || return 0
  if [ "$PRR_RUNST" != completed ]; then
    prr_end 1 "head $PRR_S7: $PRR_NOT: the Draft run is $(prr_clean "$PRR_RUNST") - nothing changed"
  fi
  prr_jobs "$PRR_RUNID"
  [ "$PRR_RC" -eq 0 ] || return 0
  if [ "$(prr_jobconc changes)" = success ]; then PRR_LABEL=checks; fi
  return 0
}

# ---- the dial (design section 6): read from the DEFAULT branch with gh api; unreadable, absent or anything but `yes` is off ---------------------------------------
prr_dial_on() {
  prr_gh api "repos/$PRR_REPO/contents/.kit/dials.conf?ref=$PRR_DEF" -H 'Accept: application/vnd.github.raw+json'
  [ "$PRR_RC" -eq 0 ] || return 1
  _v=$(printf '%s\n' "$PRR_OUT" | grep '^READY_CI_SKIPS_DRAFTS=' | tail -1 | sed 's/^READY_CI_SKIPS_DRAFTS=//; s/[[:space:]]*$//')
  [ "$_v" = yes ]
}

# prr_dial_runs <"id status" lines>: every run on the head completed with every job skipped; PRR_WHY names the first reason it is not.
prr_dial_runs() {
  while read -r _id _st; do
    [ -n "$_id" ] || continue
    case "$_id" in *[!0-9]*) prr_end 3 "a CI run id is unreadable - UNVERIFIED, nothing changed" ;; esac
    if [ "$_st" != completed ]; then PRR_WHY="a CI run on the head is $(prr_clean "$_st")"; return 1; fi
    prr_jobs "$_id"
    [ "$PRR_RC" -eq 0 ] || prr_end 3 "could not read a CI run's jobs - UNVERIFIED, nothing changed"
    if ! printf '%s\n' "$PRR_JOBS" | awk -F'\t' 'NF >= 2 { n++ } END { if (n > 0) exit 0; exit 1 }'; then PRR_WHY="a CI run on the head has no jobs"; return 1; fi
    if ! prr_alljobs_skipped; then PRR_WHY="a CI run on the head has jobs that ran"; return 1; fi
  done <<EOF
$1
EOF
  return 0
}

# prr_dial_evidence: rc 0 when no run exists (workflow-level filtering) or every run is completed and all-skipped, and no commit status is pending.
prr_dial_evidence() {
  PRR_WHY=''
  prr_gh api "repos/$PRR_REPO/actions/runs?head_sha=$PRR_HEAD&per_page=100" --paginate --jq '.workflow_runs[]|"\(.id) \(.status)"'
  [ "$PRR_RC" -eq 0 ] || prr_end 3 "could not read the CI runs - UNVERIFIED, nothing changed"
  prr_dial_runs "$PRR_OUT" || return 1
  prr_gh api "repos/$PRR_REPO/commits/$PRR_HEAD/status" --jq '[.statuses[]|select(.state=="pending")]|length'
  if [ "$PRR_RC" -ne 0 ]; then prr_end 3 "could not read the commit statuses - UNVERIFIED, nothing changed"; fi
  case "$PRR_OUT" in ''|*[!0-9]*) prr_end 3 "the commit status answer is unreadable - UNVERIFIED, nothing changed" ;; esac
  if [ "$PRR_OUT" -ne 0 ]; then PRR_WHY="a commit status is pending"; return 1; fi
  return 0
}

# ---- phase 1: the flip ----------------------------------------------------------------------------------------------------------------------------------------
prr_nopass() {
  if prr_dial_on && prr_dial_evidence; then PRR_LABEL=dial; return 0; fi
  prr_end 1 "head $PRR_S7: $PRR_NOT: no check has succeeded (none ran, or all skipped)${PRR_WHY:+; $PRR_WHY} - nothing changed"
}

prr_flip() {
  prr_recheck
  prr_gh pr ready "$PRR_PR"
  [ "$PRR_RC" -eq 0 ] || prr_end 3 "head $PRR_S7: gh could not mark the PR ready - UNVERIFIED, look at the forge"
  case "$PRR_LABEL" in
    cheap) prr_end 0 "head $PRR_S7: cheap set green; the full run starts on ready - marked ready" ;;
    dial) prr_end 0 "head $PRR_S7: no check ran on the Draft (READY_CI_SKIPS_DRAFTS=yes declared) - marked ready; code owners are now requested" ;;
    *) prr_end 0 "head $PRR_S7: $PRR_NTOT checks green $(prr_reqtxt) - marked ready; code owners are now requested" ;;
  esac
}

prr_phase1() {
  if [ "$PRR_DRAFT" = false ]; then prr_end 0 "head $PRR_S7: already ready - nothing changed"; fi
  PRR_WHY=''; PRR_LABEL=checks
  prr_gated
  prr_checks
  prr_classify
  prr_refuse_bad
  if [ "$PRR_NPASS" -eq 0 ]; then prr_nopass; fi
  prr_req_leg
  if [ "$PRR_LABEL" = checks ] && [ "$PRR_GATED" -eq 1 ]; then prr_label_gated; fi
  prr_flip
}

# ---- phase 2: --verify, read-only ---------------------------------------------------------------------------------------------------------------------------
# prr_v_run: a gated base needs the latest ci.yml run completed, with `gate` AND `changes` both success. A skipped `changes` is the cheap set: never final.
prr_v_run() {
  prr_run
  case "$PRR_RUNKIND" in
    none) prr_end 1 "head $PRR_S7: no non-draft run on $PRR_S7 - ask a person to re-run CI" ;;
    ok) : ;;
    *) prr_end 3 "the CI run is unreadable - UNVERIFIED, nothing changed" ;;
  esac
  [ "$PRR_RUNST" = completed ] || prr_end 1 "full run not finished on $PRR_S7 - wait"
  prr_jobs "$PRR_RUNID"
  [ "$PRR_RC" -eq 0 ] || prr_end 3 "could not read the run's jobs - UNVERIFIED, nothing changed"
  _gc=$(prr_jobconc gate); _cc=$(prr_jobconc changes)
  [ -n "$_gc" ] || prr_end 1 "head $PRR_S7: gated base, but this run shows no gate - not green"
  [ "$_gc" = success ] || prr_end 1 "head $PRR_S7: gate $(prr_clean "$_gc") - not green"
  case "$_cc" in
    success) : ;;
    skipped) prr_end 1 "full run not finished on $PRR_S7 - only the cheap set has run; wait" ;;
    '') prr_end 1 "head $PRR_S7: gated base, but this run shows no changes job - not green" ;;
    *) prr_end 1 "head $PRR_S7: changes $(prr_clean "$_cc") - not green" ;;
  esac
}

prr_phase2() {
  if [ "$PRR_DRAFT" = true ]; then prr_end 1 "head $PRR_S7: still a Draft - run the flip first"; fi
  prr_gated
  if [ "$PRR_GATED" -eq 1 ]; then prr_v_run; fi
  prr_checks
  prr_classify
  prr_refuse_bad
  if [ "$PRR_NPASS" -eq 0 ]; then prr_end 1 "head $PRR_S7: no check has succeeded on the head - not green"; fi
  prr_req_leg
  prr_recheck
  if [ "$PRR_REQUNREAD" -eq 1 ]; then prr_end 0 "full run green on $PRR_S7 $(prr_reqtxt) - send the ask"; fi
  prr_end 0 "full run green on $PRR_S7 - send the ask"
}

prr_main() {
  prr_parse "$@" || { prr_usage; exit 2; }
  if [ "$PRR_VERIFY" -eq 1 ]; then PRR_PFX='ready --verify:'; PRR_NOT='not green'; fi
  PRR_S7=$(printf '%.7s' "$PRR_HEAD")
  prr_refuse_pinned
  PRR_TMP=$(mktemp -d "${TMPDIR:-/tmp}/pr-ready.XXXXXX") || { echo "$PRR_PFX cannot make a scratch directory"; exit 3; }
  trap 'prr_cleanup' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if command -v kit_gh_tls_pin >/dev/null 2>&1; then kit_gh_tls_pin; fi
  prr_repo
  prr_view
  prr_me
  prr_state
  if [ "$PRR_VERIFY" -eq 1 ]; then prr_phase2; else prr_phase1; fi
}

# ---- the selftest: hermetic, a fake gh first on a scratch PATH ----------------------------------------------------------------------------------------------
# The fake gh answers from files in $PRR_FX, keyed by the call (view, checks, repo, login, ciyml, dials, req, runs, runsall, jobs, status): <key>.out is stdout AFTER gh's own
# --jq (so the selftest pins the shapes this script reads, not the jq programs), <key>.err stderr, <key>.rc the exit code. `pr ready` logs to ready.called. A jobs call
# with per_page=100 gets rc 1 and an HTTP 502 line (as the forge did on a run of about 95 jobs, SWAS-1350); a jobs call missing --paginate or per_page=50 gets
# jobs.p1.out (page one) when that fixture exists, else jobs.<id>; a fixture may carry .out and .rc together (a page failing after page one printed, prr_st_partial); the dials file is served only for ref=main (the default branch), never for the PR tree (dialspr).
prr_st_fakegh() {
  mkdir -p "$T/bin"
  cat > "$T/bin/gh" <<'FAKE'
#!/bin/sh
fx=${PRR_FX:?}
all="$*"
printf '%s\n' "$all" >> "$fx/gh.called"
k=''
case "$1 ${2-}" in
  "pr view") k=view ;;
  "pr checks") k=checks ;;
  "pr ready") k=ready; printf '%s\n' "$all" >> "$fx/ready.called" ;;
  "repo view") k=repo ;;
  "api user") k=login ;;
  "api rate_limit") exit 0 ;;
  *)
    case "$all" in
      *contents/.github/workflows/ci.yml*) k=ciyml ;;
      *contents/.kit/dials.conf*) k=dials ;;
      *required_status_checks*) k=req ;;
      *actions/workflows/ci.yml/runs*) k=runs ;;
      *actions/runs/*/jobs*) k=jobs ;;
      *actions/runs\?head_sha*) k=runsall ;;
      *commits/*/status*) k=status ;;
    esac ;;
esac
if [ -z "$k" ]; then echo "fake gh: unscripted call: $all" >&2; exit 99; fi
if [ "$k" = dials ]; then
  case "$all" in *ref=main*) : ;; *) k=dialspr ;; esac
fi
f=$fx/$k
if [ "$k" = view ]; then
  n=0
  if [ -f "$fx/view.n" ]; then n=$(cat "$fx/view.n"); fi
  n=$((n + 1)); printf '%s\n' "$n" > "$fx/view.n"
  if [ -f "$fx/view.$n.out" ]; then f=$fx/view.$n; fi
fi
if [ "$k" = jobs ]; then
  id=$(printf '%s' "$all" | sed -n 's|.*actions/runs/\([0-9]*\)/jobs.*|\1|p')
  case "$all" in *per_page=100*) echo 'gh: HTTP 502 (the forge timed out a 100-job page)' >&2; exit 1 ;; esac
  full=0
  case "$all" in *--paginate*) case "$all" in *per_page=50*) full=1 ;; esac ;; esac
  if [ "$full" = 0 ] && [ -f "$fx/jobs.p1.out" ]; then f=$fx/jobs.p1
  elif [ -f "$fx/jobs.$id.out" ] || [ -f "$fx/jobs.$id.rc" ]; then f=$fx/jobs.$id
  fi
fi
if [ -f "$f.err" ]; then cat "$f.err" >&2; fi
if [ -f "$f.out" ]; then cat "$f.out"; fi
rc=0
if [ -f "$f.rc" ]; then rc=$(cat "$f.rc"); fi
exit "$rc"
FAKE
  chmod 755 "$T/bin/gh"
}

prr_st_fail() { printf '%s\n' "$2" > "$FX/$1.rc"; printf '%s\n' "$3" > "$FX/$1.err"; rm -f "$FX/$1.out"; }
prr_st_partial() { printf '%s\n' "$2" > "$FX/$1.rc"; printf '%s\n' "$3" > "$FX/$1.err"; printf "$4" > "$FX/$1.out"; }
prr_st_ok() { rm -f "$FX/$1.rc" "$FX/$1.err"; }
prr_st_set() { prr_st_ok "$1"; printf "$2" > "$FX/$1.out"; }
prr_st_view() { printf '%s %s %s %s main\n' "$1" "$2" "$3" "$4" > "$FX/view.out"; }
# prr_st_view2: what the SECOND pr view call answers (the late re-read before the flip or the phase 2 verdict); the fake counts view calls in view.n.
prr_st_view2() { printf '%s %s %s %s main\n' "$1" "$2" "$3" "$4" > "$FX/view.2.out"; }

# prr_st_new: a green, ungated (no ci.yml on the base), open Draft authored by the session login.
prr_st_new() {
  FX=$T/fx; rm -rf "$FX"; mkdir -p "$FX"
  printf 'o/r main\n' > "$FX/repo.out"
  prr_st_view OPEN true me "$H"
  printf 'me\n' > "$FX/login.out"
  prr_st_fail ciyml 1 'gh: Not Found (HTTP 404)'
  prr_st_fail req 1 'gh: Not Found (HTTP 404)'
  prr_st_fail dials 1 'gh: Not Found (HTTP 404)'
  prr_st_set checks 'pass\tbuild\npass\ttest\n'
}
# prr_st_gated: the base ci.yml defines a gate job; the latest run is 101, completed.
prr_st_gated() {
  prr_st_set ciyml 'jobs:\n  changes:\n    runs-on: x\n  gate:\n    runs-on: x\n'
  prr_st_set runs '101 completed success\n'
}
prr_st_nondraft() { prr_st_view OPEN false me "$H"; }
prr_st_dial() { prr_st_new; prr_st_set dials 'READY_CI_SKIPS_DRAFTS=yes\n'; prr_st_set checks ''; prr_st_set status '0\n'; }

prr_st_pass() { echo "PASS: $1"; PRR_N=$((PRR_N + 1)); }
prr_st_nope() { echo "FAIL: $1"; PRR_N=$((PRR_N + 1)); PRR_NFAIL=$((PRR_NFAIL + 1)); }

# prr_verdict <name> <want rc> <want ready-called yes|no> <want first token> <needle> [forbidden]: judges $_out and $_rc.
prr_verdict() {
  _vn=$1; _vcalled=no
  if [ -f "$FX/ready.called" ]; then _vcalled=yes; fi
  _vfirst=$(printf '%s\n' "$_out" | awk 'NR == 1 { print $1 }')
  _vok=1
  [ "$_rc" = "$2" ] || _vok=0
  [ "$_vcalled" = "$3" ] || _vok=0
  [ "$_vfirst" = "$4" ] || _vok=0
  grep -qF -- "$5" <<PRR_EOF || _vok=0
$_out
PRR_EOF
  if [ -n "${6-}" ] && grep -qF -- "$6" <<PRR_EOF
$_out
PRR_EOF
  then _vok=0; fi
  if [ "$_vok" = 1 ]; then prr_st_pass "$_vn"; return 0; fi
  prr_st_nope "$_vn (rc $_rc want $2, pr-ready-called $_vcalled want $3, first token '$_vfirst' want '$4', needle '$5'): $_out"
}

# prr_cell <name> <phase 1|2> <want rc> <want ready-called yes|no> <needle> [forbidden]: one run of the verb against the current fixture.
prr_cell() {
  rm -f "$FX/ready.called" "$FX/view.n" "$FX/gh.called"
  _arg=''; _ft='ready:'
  if [ "$2" = 2 ]; then _arg=--verify; _ft=ready; fi
  _out=$(cd "$T" && PATH="$T/bin:$PATH" PRR_FX="$FX" sh "$PRR_SELF" 12 --head "$H" $_arg 2>&1); _rc=$?
  prr_verdict "$1" "$3" "$4" "$_ft" "$5" "${6-}"
}

# prr_argcell <name> <want rc> <needle> <args...>: a call with the given raw arguments; the first token is always `usage:` or `ready:`.
prr_argcell() {
  _an=$1; _awant=$2; _aneedle=$3; shift 3
  rm -f "$FX/ready.called" "$FX/view.n" "$FX/gh.called"
  _out=$(cd "$T" && PATH="$T/bin:$PATH" PRR_FX="$FX" sh "$PRR_SELF" "$@" 2>&1); _rc=$?
  _aft=$(printf '%s\n' "$_out" | awk 'NR == 1 { print $1 }')
  prr_verdict "$_an" "$_awant" no "$_aft" "$_aneedle"
}

prr_cells_p1a() {
  prr_st_new
  prr_cell GREEN-DRAFT 1 0 yes '2 checks green (0 required) - marked ready' 'cheap set'
  prr_st_set checks 'fail\tbuild\npass\ttest\n'
  prr_cell RED 1 1 no 'build failing'
  prr_st_set checks 'pending\tbuild\npass\ttest\n'
  prr_cell PENDING 1 1 no 'build pending'
  prr_st_set checks 'cancel\tbuild\npass\ttest\n'
  prr_cell CANCELLED 1 1 no 'build cancelled'
  prr_st_set checks ''
  prr_cell JOBLESS 1 1 no 'no check has succeeded'
  prr_st_set checks 'skipping\tbuild\nskipping\ttest\n'
  prr_cell ALL-SKIPPED 1 1 no 'no check has succeeded'
  prr_st_new; prr_st_view OPEN true me "$O"
  prr_cell HEAD-MOVED 1 1 no 'head moved'
  prr_st_new; prr_st_view2 OPEN true me "$O"
  prr_cell HEAD-MOVED-LATE 1 1 no 'head moved'
  prr_st_new; prr_st_view2 CLOSED true me "$H"
  prr_cell CLOSED-LATE 1 2 no 'is closed'
  prr_st_new; printf 'fail\tbuild%sRED\npass\ttest\n' "$(printf '\033')" > "$FX/checks.out"
  prr_cell SANITISE 1 1 no 'buildRED failing' "$(printf '\033')"
}

prr_cells_p1b() {
  prr_st_new; prr_st_set req 'build\nlint-extra\n'
  prr_cell REQ-MISSING 1 1 no 'required context lint-extra missing'
  prr_st_set req 'build\n'
  prr_cell REQ-OK 1 0 yes '(1 required)'
  prr_st_new; prr_st_fail req 1 'gh: Resource not accessible (HTTP 403)'
  prr_cell REQ-403 1 0 yes '(required contexts not readable)' '(0 required)'
  prr_st_new; prr_st_fail req 1 'gh: Not Found (HTTP 404)'
  prr_cell REQ-404 1 0 yes '(0 required)'
  prr_st_new; prr_st_fail checks 1 'HTTP 500'
  prr_cell UNREADABLE 1 3 no 'could not read the checks'
  prr_st_new; prr_st_nondraft
  prr_cell ALREADY 1 0 no 'already ready'
  prr_st_new; prr_st_view OPEN true other "$H"
  prr_cell NOT-MINE 1 2 no 'authored by other, not me'
  prr_st_view CLOSED true me "$H"
  prr_cell CLOSED 1 2 no 'is closed'
  prr_st_view MERGED false me "$H"
  prr_cell MERGED 1 2 no 'is merged'
}

prr_cells_p1c() {
  prr_st_new
  prr_argcell ARGS-PR-NOT-DIGITS 2 usage x1 --head "$H"
  prr_argcell ARGS-SHORT-HEAD 2 usage 12 --head abc1234
  prr_argcell ARGS-UPPER-HEAD 2 usage 12 --head AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
  prr_argcell ARGS-NO-HEAD 2 usage 12
  prr_argcell ARGS-UNKNOWN-FLAG 2 usage 12 --head "$H" --force
  prr_argcell NOARGS 2 usage
  prr_argcell HELP 0 usage --help
  prr_st_fail repo 1 'none of the git remotes configured for this repository point to a known GitHub host.'
  prr_cell NO-ADAPTER 1 4 no 'N/A - no forge adapter for'
  prr_st_new; prr_st_gated
  prr_st_set jobs.101 'success\tgate\nskipped\tchanges\nskipped\tbuild\n'
  prr_cell CHEAP-LABEL 1 0 yes 'cheap set green; the full run starts on ready' 'every check green'
  prr_st_new; prr_st_gated; prr_st_partial jobs.101 1 'gh: HTTP 502' 'success\tchanges\nsuccess\tbuild\n'
  prr_cell P1-JOBS-PARTIAL 1 0 yes 'cheap set green' 'checks green'
  prr_st_new; prr_st_gated; prr_st_fail jobs.101 1 'gh: HTTP 502'
  prr_cell P1-JOBS-UNREADABLE 1 0 yes 'cheap set green' 'checks green'
  prr_st_new; prr_st_gated; prr_st_set runs '103 in_progress none\n'
  prr_cell P1-GATED-RUNNING 1 1 no 'the Draft run is in_progress'
  prr_cell_gh_missing
  prr_cell_gate_shape
  prr_st_new; prr_st_fail ciyml 1 'gh: HTTP 500'
  prr_cell BASE-UNREADABLE 1 3 no 'could not read the base ci.yml'
}

prr_cells_p2a() {
  prr_st_new; prr_st_nondraft; prr_st_gated
  prr_st_set jobs.101 'success\tgate\nsuccess\tchanges\nsuccess\tbuild\n'
  prr_cell V-LIGHT-GREEN 2 0 no 'full run green on aaaaaaa - send the ask'
  prr_st_set jobs.101 'success\tgate\nskipped\tchanges\nskipped\tbuild\n'
  prr_cell V-CHEAP-NOT-FINAL 2 1 no 'full run not finished'
  prr_st_set runs '103 in_progress none\n'
  prr_cell V-RUN-INPROGRESS 2 1 no 'full run not finished'
  prr_st_new; prr_st_nondraft; prr_st_set checks 'pending\tbuild\npass\ttest\n'
  prr_cell V-RUNNING 2 1 no 'full run not finished'
  prr_st_new; prr_st_nondraft; prr_st_set ciyml 'jobs:\n  build:\n    runs-on: x\n'
  prr_cell V-NOGATE 2 0 no 'full run green'
  prr_st_new; prr_st_nondraft
  prr_cell NO-CI-YML 2 0 no 'full run green'
  prr_st_new; prr_st_nondraft; prr_st_view2 OPEN false me "$O"
  prr_cell V-HEAD-MOVED-LATE 2 1 no 'head moved'
  prr_st_new; prr_st_nondraft; prr_st_fail req 1 'gh: Resource not accessible (HTTP 403)'
  prr_cell V-REQ-403 2 0 no '(required contexts not readable) - send the ask'
}

# prr_st_bigrun <run id>: a run of 60 jobs whose only failed job is the gate, job 60. jobs.p1 is page one (jobs 1-50, the changes job and no gate); jobs.<id> is the full list.
prr_st_bigrun() {
  prr_st_ok "jobs.$1"; prr_st_ok jobs.p1
  printf 'success\tchanges\n' > "$FX/jobs.p1.out"
  _bi=2
  while [ "$_bi" -le 50 ]; do printf 'success\tjob-%s\n' "$_bi" >> "$FX/jobs.p1.out"; _bi=$((_bi + 1)); done
  cat "$FX/jobs.p1.out" > "$FX/jobs.$1.out"
  while [ "$_bi" -le 59 ]; do printf 'success\tjob-%s\n' "$_bi" >> "$FX/jobs.$1.out"; _bi=$((_bi + 1)); done
  printf 'failure\tgate\n' >> "$FX/jobs.$1.out"
}

prr_cells_p2b() {
  prr_st_new; prr_st_nondraft; prr_st_gated
  prr_st_set jobs.p1 'success\tbuild\n'
  prr_st_set jobs.101 'success\tbuild\nsuccess\tgate\nsuccess\tchanges\n'
  prr_cell GATE-ON-PAGE-2 2 0 no 'full run green'
  prr_st_new; prr_st_nondraft; prr_st_gated
  prr_st_set jobs.101 'success\tbuild\n'
  prr_cell HEAD-DROPPED-GATE 2 1 no 'gated base, but this run shows no gate'
  prr_st_set jobs.101 'success\tgate\nfailure\tchanges\n'
  prr_cell CHANGES-FAILED 2 1 no 'changes failure'
  prr_st_set jobs.101 'success\tgate\ncancelled\tchanges\n'
  prr_cell CHANGES-CANCELLED 2 1 no 'changes cancelled'
  prr_st_fail jobs.101 1 'gh: HTTP 500'
  prr_cell V-GATE-UNREADABLE 2 3 no 'could not read the run'
  prr_st_new; prr_st_nondraft; prr_st_gated; prr_st_partial jobs.101 1 'gh: HTTP 502' 'success\tgate\nsuccess\tchanges\n'
  prr_cell V-JOBS-PARTIAL 2 3 no "could not read the run's jobs"
  prr_st_set runs ''
  prr_cell V-NO-RUN 2 1 no 'no non-draft run'
  prr_st_new; prr_st_nondraft; prr_st_gated; prr_st_bigrun 101
  prr_cell V1-GATE-PAST-JOB-50 2 1 no 'gate failure - not green' 'shows no gate'
}

prr_cells_p2c() {
  prr_st_new; prr_st_nondraft; prr_st_fail ciyml 1 'gh: HTTP 500'
  prr_cell V-BASE-UNREADABLE 2 3 no 'could not read the base ci.yml'
  prr_st_new; prr_st_view OPEN false other "$H"
  prr_cell V-NOT-MINE 2 2 no 'authored by other, not me'
  prr_st_new
  prr_cell V-STILL-DRAFT 2 1 no 'still a Draft'
  prr_st_new; prr_st_nondraft; prr_st_set checks 'fail\tbuild\npass\ttest\n'
  prr_cell V-RED 2 1 no 'build failing'
  prr_st_set checks ''
  prr_cell V-JOBLESS 2 1 no 'no check has succeeded'
  prr_st_new; prr_st_nondraft; prr_st_set req 'build\nlint-extra\n'
  prr_cell V-REQ-MISSING 2 1 no 'required context lint-extra missing'
}

prr_cells_dial() {
  prr_st_dial; prr_st_set checks 'skipping\tbuild\n'; prr_st_set runsall '201 completed\n'; prr_st_set jobs.201 'skipped\tbuild\n'
  prr_cell D-ALL-SKIPPED-RUN 1 0 yes 'READY_CI_SKIPS_DRAFTS=yes declared'
  prr_st_dial
  prr_cell D-EMPTY-NO-RUN 1 0 yes 'READY_CI_SKIPS_DRAFTS=yes declared'
  prr_st_fail dials 1 'gh: HTTP 500'
  prr_cell D-DIAL-UNREADABLE 1 1 no 'no check has succeeded'
  prr_st_set dials 'READY_CI_SKIPS_DRAFTS=maybe\n'
  prr_cell D-DIAL-JUNK 1 1 no 'no check has succeeded'
  prr_st_dial; prr_st_set runsall '202 queued\n'
  prr_cell D-RUN-QUEUED 1 1 no 'queued'
  prr_st_set runsall '203 completed\n'; prr_st_set jobs.203 'success\tbuild\n'
  prr_cell D-JOBS-RAN 1 1 no 'jobs that ran'
  prr_st_dial; prr_st_set runsall '204 completed\n'; prr_st_set jobs.204 ''
  prr_cell D-RUN-NO-JOBS 1 1 no 'a CI run on the head has no jobs' 'jobs that ran'
  prr_st_dial; prr_st_set req 'build\n'
  prr_cell D-EMPTY-NO-RUN-REQ 1 1 no 'required context build missing'
}

prr_cells_dial2() {
  prr_st_dial; prr_st_set status '1\n'
  prr_cell D-STATUS-PENDING 1 1 no 'a commit status is pending'
  prr_st_dial; prr_st_set checks 'pass\tbuild\n'; prr_st_set runsall '202 queued\n'
  prr_cell D-ANY-SUCCESS 1 0 yes '1 checks green' 'READY_CI_SKIPS_DRAFTS'
  prr_st_dial; prr_st_set checks 'fail\tbuild\n'
  prr_cell D-ANY-FAIL 1 1 no 'build failing'
  prr_st_dial; prr_st_fail dials 1 'gh: Not Found (HTTP 404)'; prr_st_set dialspr 'READY_CI_SKIPS_DRAFTS=yes\n'
  prr_cell D-PR-TREE-DIAL 1 1 no 'no check has succeeded'
}

# GATE-SHAPE-KIT: the kit's own ci.yml must read as gated by the very detector the verb runs (a misread here fails open in phase 2); an adopter tree has no ci-gate-state.sh and prints N/A.
prr_cell_gate_shape() {
  _root=$(cd "$(dirname "$PRR_REAL")/.." && pwd)
  if [ ! -f "$_root/conformance/ci-gate-state.sh" ] || [ ! -f "$_root/.github/workflows/ci.yml" ]; then
    prr_st_pass "GATE-SHAPE-KIT (N/A: not the kit tree)"; return 0
  fi
  if prr_gate_grep < "$_root/.github/workflows/ci.yml"; then prr_st_pass GATE-SHAPE-KIT; else prr_st_nope "GATE-SHAPE-KIT (the kit's ci.yml does not read as gated)"; fi
}

# GH-MISSING: a PATH holding only symlinks to the tools the verb uses, no gh: rc 3 "gh not installed", not the no-adapter rc 4.
prr_cell_gh_missing() {
  mkdir -p "$T/nogh"
  for _tool in sh mktemp cat rm dirname basename awk grep sed tr cut git head tail sort uname id getent dscl sha256sum shasum; do
    _tp=$(command -v "$_tool" 2>/dev/null) && case "$_tp" in /*) ln -sf "$_tp" "$T/nogh/$_tool" ;; esac
  done
  rm -f "$FX/ready.called" "$FX/view.n" "$FX/gh.called"
  _out=$(cd "$T" && PATH="$T/nogh" PRR_FX="$FX" "$T/nogh/sh" "$PRR_SELF" 12 --head "$H" 2>&1); _rc=$?
  prr_verdict GH-MISSING 3 no 'ready:' 'gh not installed' 'N/A'
}

# prr_st_bigci <1 gated | 0 ungated>: a base ci.yml of over 256 KB; the gate job (when gated) sits on an early line, so the detector's grep exits long before the text ends.
prr_st_bigci() {
  rm -f "$FX/ciyml.rc" "$FX/ciyml.err"
  {
    printf 'jobs:\n  changes:\n    runs-on: x\n'
    if [ "$1" = 1 ]; then printf '  gate:\n    runs-on: x\n'; fi
    _bi=0
    while [ "$_bi" -lt 6000 ]; do
      printf '  # filler line %s: padding padding padding padding padding padding\n' "$_bi"
      _bi=$((_bi + 1))
    done
  } > "$FX/ciyml.out"
}

# EPIPE-GATED (E1) and EPIPE-UNGATED (E2): a large base ci.yml; every line of the verb's output, stderr included (prr_cell runs 2>&1), starts `ready:`, so a stray
# `printf: write error: Broken pipe` line fails the cell. SWAS-1343. E1 runs with SIGPIPE ignored, the precondition of the defect.
prr_cells_epipe() {
  prr_st_new; prr_st_bigci 1; prr_st_set runs '101 completed success\n'
  prr_st_set jobs.101 'success\tgate\nskipped\tchanges\nskipped\tbuild\n'
  trap '' PIPE   # SWAS-1343: the defect shows only with SIGPIPE ignored (as in an agent harness); pin that precondition so the cell reds on the old pipe everywhere
  prr_cell EPIPE-GATED 1 0 yes 'cheap set green; the full run starts on ready'
  if grep -qv '^ready:' <<PRR_EOF
$_out
PRR_EOF
  then prr_st_nope "EPIPE-GATED-OUTPUT (a line does not start ready:): $_out"; else prr_st_pass EPIPE-GATED-OUTPUT; fi
  trap - PIPE
  prr_st_new; prr_st_bigci 0
  prr_cell EPIPE-UNGATED 1 0 yes '2 checks green (0 required) - marked ready' 'cheap set'
  if grep -qv '^ready:' <<PRR_EOF
$_out
PRR_EOF
  then prr_st_nope "EPIPE-UNGATED-OUTPUT (a line does not start ready:): $_out"; else prr_st_pass EPIPE-UNGATED-OUTPUT; fi
}

# ---- E8 cells: the pin test (a P3b pin for this clone refuses before any gh call) -----------------------------------------------------------------------------
# prr_st_mkcopy <dest> <home>: a copy of THIS file whose file-scope PRR_HOME line (the only line with MUT-PRRHOME) names <home>. rc 1, and no usable copy, when the edit changed nothing.
prr_st_mkcopy() {
  case "$2" in *'|'*|*'&'*|*'\'*|*"'"*) return 1 ;; esac
  sed "s|^PRR_HOME=.*MUT-PRRHOME|PRR_HOME='$2'   # MUT-PRRHOME|" "$PRR_REAL" > "$1" || return 1
  if cmp -s "$PRR_REAL" "$1"; then return 1; fi
  return 0
}

# prr_st_key: the pin key of the scratch clone $T by P3b's recipe, written out here (physical common dir, lower-case fold when it is the same directory, printf '%s', sha256).
prr_st_key() {
  _sk_c=$(cd "$T" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
  _sk_l=$(printf '%s' "$_sk_c" | LC_ALL=C tr 'A-Z' 'a-z')
  _sk_p=$_sk_c
  if [ "$_sk_l" != "$_sk_c" ] && [ -e "$_sk_l" ] && [ "$_sk_c" -ef "$_sk_l" ]; then _sk_p=$_sk_l; fi
  if command -v sha256sum >/dev/null 2>&1; then printf '%s' "$_sk_p" | sha256sum | cut -d ' ' -f 1; else printf '%s' "$_sk_p" | shasum -a 256 | cut -d ' ' -f 1; fi
}

# prr_st_nogh <name>: the cell passes when the fake gh was never called in the last run.
prr_st_nogh() {
  if [ -e "$FX/gh.called" ]; then prr_st_nope "$1 (gh was called: $(head -n 1 "$FX/gh.called"))"; else prr_st_pass "$1"; fi
}

# prr_hcell <name> <script> <exported PRR_HOME or -> <want rc> <want ready-called> <needle>: one run of <script> with PRR_HOME exported to <value> (nothing exported for -).
prr_hcell() {
  rm -f "$FX/ready.called" "$FX/view.n" "$FX/gh.called"
  _out=$(cd "$T" && if [ "$3" != - ]; then PRR_HOME=$3; export PRR_HOME; fi; PATH="$T/bin:$PATH" PRR_FX="$FX" sh "$2" 12 --head "$H" 2>&1); _rc=$?
  prr_verdict "$1" "$4" "$5" 'ready:' "$6"
}

prr_cells_pin() {
  _pk=$(prr_st_key)
  _pd=$T/home/.sparkwright/clones/$_pk
  _pm='refused: contributor mode: use sparkwright ready 12'
  prr_st_pass "PIN-KEY $(printf '%.12s' "$_pk")"
  if [ "$(printf '%s' abc | prr_sha256)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ]; then prr_st_pass PIN-SHA-VECTOR; else prr_st_nope "PIN-SHA-VECTOR (the sha256 recipe did not give the known digest of abc)"; fi
  # no pin: the kit's own clone is unchanged
  rm -rf "$T/home/.sparkwright"
  prr_st_new
  prr_cell PIN-ABSENT-KIT 1 0 yes '2 checks green (0 required) - marked ready' refused
  # a pin: refused, rc 2, in both phases, and no forge read at all
  mkdir -p "$_pd"; printf 'remote: origin\n' > "$_pd/pin"
  prr_st_new
  prr_cell PIN-REFUSES 1 2 no "$_pm"
  prr_st_nogh PIN-NO-FORGE-READ
  prr_cell PIN-REFUSES-VERIFY 2 2 no "$_pm"
  prr_st_nogh PIN-NO-FORGE-READ-VERIFY
  # a dangling symlink at the pin path counts (a plain -f test would miss it)
  rm -f "$_pd/pin"; ln -s "$T/no-such-target" "$_pd/pin"
  prr_cell PIN-SYMLINK 1 2 no "$_pm"
  prr_st_nogh PIN-SYMLINK-NO-FORGE-READ
  rm -f "$_pd/pin"
  prr_cell PIN-GONE-KIT 1 0 yes '2 checks green (0 required) - marked ready' refused
  # the key's case fold (P3b's rule): the pin sits at the fold key, and the verb finds it
  printf 'remote: origin\n' > "$_pd/pin"
  prr_cell PIN-CASEFOLD 1 2 no "$_pm"
  _sf=$(cd "$T" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
  if [ "$(printf '%s' "$_sf" | LC_ALL=C tr 'A-Z' 'a-z')" = "$_sf" ] || [ ! -e "$(printf '%s' "$_sf" | LC_ALL=C tr 'A-Z' 'a-z')" ]; then
    prr_st_pass "PIN-CASEFOLD-NOTE (the fold is a no-op on this path or filesystem, so the cell above does not exercise it)"
  fi
  # an unreadable home refuses (a copy whose home is relative), pin or no pin, and reads nothing
  prr_st_mkcopy "$T/pr-ready-relhome.sh" relative/home || { prr_st_nope "PIN-HOME-UNREADABLE (the copy step changed nothing)"; return 0; }
  prr_st_new
  prr_hcell PIN-HOME-UNREADABLE "$T/pr-ready-relhome.sh" - 2 no 'could not tell whether this clone is in contributor mode'
  prr_st_nogh PIN-HOME-UNREADABLE-NO-FORGE-READ
  # no argument seam: a --home argument is a usage error even with the pin present
  prr_argcell PIN-NO-ARG-SEAM 2 usage 12 --head "$H" --home "$T/empty"
  prr_st_nogh PIN-NO-ARG-SEAM-NO-FORGE-READ
  # no environment seam, both directions. (a) cannot inject: the REAL file with PRR_HOME exported to the home that holds the pin still reaches the forge (this clone has no pin in the account's home).
  prr_st_new
  prr_hcell PIN-HOME-ENV-IGNORED-INJECT "$PRR_REAL" "$T/home" 0 yes '2 checks green (0 required) - marked ready'
  # (b) cannot hide: the copy whose file-scope home holds the pin, with PRR_HOME exported to an empty home, still refuses
  mkdir -p "$T/emptyhome"
  prr_st_new
  prr_hcell PIN-HOME-ENV-IGNORED-HIDE "$PRR_SELF" "$T/emptyhome" 2 no "$_pm"
  prr_st_nogh PIN-HOME-ENV-IGNORED-HIDE-NO-FORGE-READ
  rm -rf "$T/home/.sparkwright"
}

# ---- the mutants (R-1): each tagged control is broken in a sed copy, and the pin cells (or, for the home line, the copy step) must go red ------------------------------------
# prr_st_mut1 <tag> <sed expression>: the expression is applied only on the line tagged MUT-<tag>, in a copy of the real file. For the pin tags the copy becomes PRR_REAL, a fresh
# scratch copy is made from it (prr_st_mkcopy) and prr_cells_pin runs against both; the mutant dies when any of those cells fails. For PRRHOME the mutation moves the line
# off the file-scope anchor, so prr_st_mkcopy must refuse (the selftest then reports "cannot make the scratch copy"). The cells' own counts are put back; the mutant adds one cell.
prr_st_mut1() {
  _mu_t=$1
  _mu_f=$T/mut-$_mu_t.sh
  sed -e "/MUT-$_mu_t/$2" "$_mu_real" > "$_mu_f" || { prr_st_nope "MUT-$_mu_t: the sed failed"; return 0; }
  if cmp -s "$_mu_real" "$_mu_f"; then prr_st_nope "MUT-$_mu_t: the sed changed nothing"; return 0; fi
  PRR_REAL=$_mu_f
  _mu_killed=0
  if [ "$_mu_t" = PRRHOME ]; then
    if prr_st_mkcopy "$T/mut-copy.sh" "$T/home"; then _mu_killed=0; else _mu_killed=1; fi
  else
    PRR_SELF=$T/mut-self.sh
    if prr_st_mkcopy "$PRR_SELF" "$T/home"; then
      _mu_n=$PRR_N; _mu_nf=$PRR_NFAIL; PRR_NFAIL=0
      prr_cells_pin > /dev/null 2>&1
      if [ "$PRR_NFAIL" -gt 0 ]; then _mu_killed=1; fi
      PRR_N=$_mu_n; PRR_NFAIL=$_mu_nf
      rm -rf "$T/home/.sparkwright"
    fi
  fi
  PRR_REAL=$_mu_real; PRR_SELF=$_mu_self
  if [ "$_mu_killed" -eq 1 ]; then echo "ok   MUT-$_mu_t"; PRR_N=$((PRR_N + 1)); return 0; fi
  prr_st_nope "MUT-$_mu_t: survived"
}

prr_st_mutants() {
  _mu_real=$PRR_REAL; _mu_self=$PRR_SELF
  prr_st_mut1 PRRHOME 's/^PRR_HOME=/ PRR_HOME=/'
  prr_st_mut1 PIN-TEST 's/return 0; fi/return 1; fi/'
  prr_st_mut1 PIN-SYMLINK 's/return 0; fi/return 1; fi/'
  prr_st_mut1 PIN-OPEN 's/prr_end 2 "[^"]*"/return 0/'
}

prr_selftest() {
  PRR_REAL=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
  T=$(mktemp -d "${TMPDIR:-/tmp}/pr-ready-st.XXXXXX") || { echo "selftest: cannot make a scratch directory"; return 1; }
  PRR_TMP=$T
  trap 'prr_cleanup' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  git init -q "$T" >/dev/null 2>&1 || { echo "selftest: cannot make a scratch git clone"; return 1; }
  mkdir -p "$T/home"
  PRR_SELF=$T/pr-ready-copy.sh
  prr_st_mkcopy "$PRR_SELF" "$T/home" || { echo "selftest: cannot make the scratch copy (its file-scope PRR_HOME line was not edited)"; return 1; }
  prr_st_fakegh
  H=aaaaaaaaaa; H=$H$H$H$H
  O=bbbbbbbbbb; O=$O$O$O$O
  PRR_N=0; PRR_NFAIL=0
  prr_cells_p1a; prr_cells_p1b; prr_cells_p1c
  prr_cells_p2a; prr_cells_p2b; prr_cells_p2c
  prr_cells_dial; prr_cells_dial2; prr_cells_epipe
  prr_cells_pin
  prr_st_mutants
  # No ALLOW-ENTRY cell: slice 1 ships no harness allow entry for this verb (security FAIL held on the measured $(...) admission; the entry waits for M1's harness check).
  printf 'pr-ready selftest: %s cells, %s failed\n' "$PRR_N" "$PRR_NFAIL"
  [ "$PRR_NFAIL" -eq 0 ]
}

case "${1-}" in
  --selftest) prr_selftest; exit $? ;;
  --help|-h) prr_usage_text; exit 0 ;;
esac
prr_main "$@"
