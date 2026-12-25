#!/bin/sh
# contrib-ready.sh — the contributor-mode `ready` verb's library (SWAS-1331, P8: B1 + B2; plan docs/plans/2026-12-08-contributor-mode-p8-1331-plan.md,
# errata docs/architecture/2026-12-05-contributor-mode-p8-1331-design-errata.md E1, E3-E6, E8-E13; E13 and E12 override the plan where they differ).
# BOTH a sourced library and an executable. Sourced (after `. scripts/contrib-evidence.sh` and `contrib_fnscrub "$@"`, which is the sourcing verb's job) it only defines
# functions and the CR_* seam variables. Executed (basename contrib-ready.sh) it sources contrib-evidence.sh from its own directory, scrubs, and runs contrib_ready_main.
# USAGE (executed):
#   sh scripts/contrib-ready.sh --selftest           the stubbed, network-free cells and the mutants (needs git, jq, awk, sed)
#   sh scripts/contrib-ready.sh <PR number>          the verb: marks the agent's own Draft PR ready (C1 checks, C2 acts); exit codes below
#   sh scripts/contrib-ready.sh --scan-selftest      RD-11r through the real verb with real gitleaks (GITLEAKS_BIN, else PATH; rc 2 UNVERIFIED unless v8.24.3)
#   (`--selftest-cells [group]` is the selftest's internal arm: the cells only, no mutants.)
# EXIT (the verb): 0 marked ready | 2 refused or usage, nothing written or marked | 3 team CI still running | 4 already ready | 5 the head moved after the mark, the PR is back to Draft
#   | 6 the same and the undo failed | 7 the evidence block could not be written. Never: merge, --admin, a review, a label, a reviewer, a base edit, a push, a tree write, a credential read.
# B1 builds: contrib_ready_go_always <repo-root>        rc 0 always (a closed set of lines; anything else, a symlink, an unreadable file reads as always), rc 1 not always
#            contrib_pr_owned <owner/repo> <pr> <branch> the PR is the account's own, same-repo, and its head is in the push ledger (rc 0 owned, 1 not, 2 unreadable)
#            contrib_branch_owned <owner/repo> <pr> <branch>  the same checks with the head leg dropped; CPO_LEDGER_SHA is the newest matching confirmed line (SWAS-1335 D3)
#            contrib_conf_read <repo-root>               sets CCF_GO (always|class) and CCF_REPLIES (on|off); contrib_ready_go_always calls it (SWAS-1335 D2)
#            contrib_clone_key <clone>, contrib_ledger_path <clone>, contrib_repo_root <push url>  the public key recipes (SWAS-1335 D1)
#            contrib_ready_record <tgt> <pr> <sha> <class> a read-only parse of the local promotion notes (rc 0 one match, 1 none, 2 many, 3 class differs)
# B2 builds: contrib_ready_facts <tgt> <owner/repo> <pr> <head> <base> <branch>  gathers the facts into CRF_* globals (rc 0 gathered, 2 could not)
#            contrib_block_compose <status> <go-line> <out file>  the evidence block with the E11 extra lines (rc 0, 2)
# C builds:  contrib_ready_verb <n>                      I3 steps 1-7 (mode, forge, own Draft PR, one head, facts, GO), then the acts (re-read, write, mark, re-read, undo)
#            contrib_ready_main                          argv, hardening (contrib_harden, then kit_gh_tls_pin when gh-tls.sh is present), the work dir, the verb
# What it changes: sourced, nothing but function definitions and the CR_* seam variables. Executed with --selftest, it writes only inside its own mktemp work dir
#   (removed on exit; the fixture clones, the pinned HOME and the real `record` run all live there). It never fetches, pushes, or writes a ledger, a note or a PR;
#   contrib_pr_owned and contrib_ready_facts only GET through the forge seam, and the gates and the scan are read-only.
# Guardrails: no seam is read from the environment (file-scope assignments, redefined only inside the selftest; cell SM-1 proves an env var of a seam's name is ignored);
#   every forge-supplied name goes through contrib_safe before it reaches CRF_WHY or stderr; the base branch is checked against the forge BEFORE any gate reads it (E12 item 7);
#   the ledger match needs state confirmed AND the agreed push URL's hash AND the pushed ref AND the head sha (E12 item 4); the `ready-go: always` file is read from the
#   home's repo root, never from the clone (E12 item 6); a gate's result is a FACT here, the verb decides the refusal; each mutant is a sed over a copy at a line
#   tagged with its MUT- name, and the run fails unless it is killed.
# HONEST CEILING: the ledger and the notes are local files the person controls; the selftest proves this code's shape against stubs, not that a gate or the forge told the truth.
# POSIX sh, dash-clean (no `local`, no bashisms).

CR_SELF=$0
case "${0##*/}" in
  contrib-ready.sh)
    case $0 in */*) _cr_d=${0%/*} ;; *) _cr_d=. ;; esac
    . "$_cr_d/contrib-evidence.sh"
    contrib_fnscrub "$@"
    ;;
esac

# ---- test seams (plain assignments, reassigned only inside the selftest; nothing is read from the environment) ----
CR_GH_FN=gh                   # MUT-SEED  the forge reader; GET-only
CR_GATE_FN=_ce_gate_real      # runs the real gate scripts: `<gate> <args...>`
CR_SCAN_FN=contrib_scan       # the secret scan
CR_CI_FN=contrib_ci_state     # the team-CI reader
CR_NOW_FN=_ce_now             # epoch seconds
CR_DIR=''                     # this file's directory, set by contrib_ready_main for the selftest
_rd_np=0
_rd_nf=0

_rd_usage() { printf 'usage: contrib-ready.sh <PR number> | --selftest | --scan-selftest\n' >&2; }

# ---- small helpers ----
_rd_lc() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
_rd_nameok() { case "$1" in ''|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac; }
_rd_refok() { case "$1" in ''|-*|/*|*/|*..*|*//*|*[!A-Za-z0-9._/+-]*) return 1 ;; esac; }
_rd_sha() { if command -v sha256sum > /dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
_rd_home() { if [ -n "$CE_HOME" ]; then printf '%s' "$CE_HOME"; else _ce_home; fi; }
# _rd_url_path <push url>: <host>/<path> exactly as P3b's ct_root (contribute.sh) parses it: an https, ssh:// or scp-like url, host and path as the url spells them
#   (no case folding), a trailing / and .git cut, bad characters refused. rc 1 when the url does not parse (E13 item 7, round 2 N-1).
_rd_url_path() {
  case "$1" in
    *://*)
      _up_u=${1#*://}
      _up_a=${_up_u%%/*}
      _up_p=${_up_u#*/}
      _up_h=${_up_a#*@}
      ;;
    *:*)
      _up_u=${1#*@}
      _up_h=${_up_u%%:*}
      _up_p=${_up_u#*:}
      ;;
    *)
      return 1
      ;;
  esac
  _up_h=${_up_h%%:*}
  _up_p=${_up_p%/}
  _up_p=${_up_p%.git}
  case "$_up_h" in
    ''|-*|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  case "$_up_p" in
    ''|/*|-*|*[!A-Za-z0-9._/-]*|..|../*|*/..|*/../*) return 1 ;;
  esac
  printf '%s/%s' "$_up_h" "$_up_p"
}
# _rd_repo_root <push url>: <home>/.sparkwright/repos/<host>/<path>, the directory P3b's ct_root names for the same url (no trailing slash); CE_REPO_ROOT when set
#   (the P7 seam). rc 1 when the home is unknown or the url does not parse: the caller refuses. The clone is never consulted.
#   Public as contrib_repo_root (SWAS-1335 D1); _rd_repo_root stays as the one-line caller.
_rd_repo_root() { contrib_repo_root "$1"; }
contrib_repo_root() {
  if [ -n "$CE_REPO_ROOT" ]; then printf '%s' "$CE_REPO_ROOT"; return 0; fi
  _rr_h=$(_rd_home) || return 1
  [ -n "$_rr_h" ] || return 1
  _rr_s=$(_rd_url_path "$1") || return 1   # MUT-ROOTLC
  printf '%s/.sparkwright/repos/%s' "$_rr_h" "$_rr_s"
}
# _rd_ckey <clone>: P3b's key recipe (ct_pin_keypath, E13 item R-2): sha256 of the realpath of the git common dir, case-folded as it does. rc 2 when it cannot be made.
#   Public as contrib_clone_key (SWAS-1335 D1); _rd_ckey stays as the one-line caller.
_rd_ckey() { contrib_clone_key "$1"; }
contrib_clone_key() {
  _ck_c=$(git -C "$1" rev-parse --git-common-dir 2> /dev/null) || return 2
  case $_ck_c in /*) ;; *) _ck_c=$1/$_ck_c ;; esac
  _ck_c=$(CDPATH='' cd "$_ck_c" 2> /dev/null && pwd -P) || return 2
  _ck_l=$(printf '%s' "$_ck_c" | LC_ALL=C tr 'A-Z' 'a-z') || return 2
  [ -n "$_ck_l" ] || return 2
  if [ "$_ck_l" = "$_ck_c" ]; then _ck_p=$_ck_c
  elif [ -e "$_ck_l" ] || [ -L "$_ck_l" ]; then
    if [ "$_ck_c" -ef "$_ck_l" ]; then _ck_p=$_ck_l; else return 2; fi
  else _ck_p=$_ck_c; fi
  printf '%s' "$_ck_p" | _rd_sha
}
# contrib_ledger_path <clone>: CE_LEDGER when set, else <home>/.sparkwright/clones/<key>/pushed. The clone is the argument, never read from _vb_t (SWAS-1335 D1).
# _rd_ledger_path: the one-line caller for P8's own code, which holds its clone in _vb_t.
_rd_ledger_path() { contrib_ledger_path "$_vb_t"; }   # MUT-VBT
contrib_ledger_path() {
  if [ -n "$CE_LEDGER" ]; then printf '%s' "$CE_LEDGER"; return 0; fi
  _lp_h=$(_rd_home) || return 2
  [ -n "$_lp_h" ] || return 2
  _lp_k=$(contrib_clone_key "$1") || return 2
  _ce_ishex "$_lp_k" 64 64 || return 2
  printf '%s/.sparkwright/clones/%s/pushed' "$_lp_h" "$_lp_k"
}
_rd_no() { printf 'ready: not owned: %s\n' "$(contrib_safe "$1")" >&2; }

# ---- B1: contrib_ready_go_always ----
# The file is <repo-root>/contrib.conf. A closed set of lines is understood (blank, `#` comments, `ready-go: always`, `replies: off`); any other line reads as always.
# contrib_conf_read <repo-root> (SWAS-1335 D2): the one reader. Sets CCF_GO (always|class) and CCF_REPLIES (on|off). Any line outside the closed set (`replies: on` included),
#   a symlink or an unreadable file gives always + off; an absent file gives class + on. Both ends fail toward the safe answer.
_rd_cc_safe() { CCF_GO=always; CCF_REPLIES=off; }
_rd_cc_scan() {   # <file>: sets _cc_a (ready-go: always), _cc_o (replies: off), _cc_x (a line outside the closed set)
  _cc_a=0; _cc_o=0; _cc_x=0
  while IFS= read -r _cc_l || [ -n "$_cc_l" ]; do
    _cc_l=$(printf '%s' "$_cc_l" | tr -d '\r')
    _cc_s=$(printf '%s' "$_cc_l" | tr -d ' \t')
    [ -n "$_cc_s" ] || continue
    case $_cc_l in
      '#'*) ;;
      'ready-go: always') _cc_a=1 ;;   # MUT-ALWAYS
      'replies: off') _cc_o=1 ;;
      'replies: on') _cc_x=1 ;;   # MUT-CONFON
      *) _cc_x=1 ;;   # MUT-MALFORMED
    esac
  done < "$1"
}
contrib_conf_read() {
  _rd_cc_safe
  _cc_root=${1:-}
  [ -n "$_cc_root" ] || return 0
  _cc_f=$_cc_root/contrib.conf
  if [ -L "$_cc_root" ] || [ -L "$_cc_f" ]; then return 0; fi   # MUT-CONFLINK
  if [ ! -e "$_cc_f" ]; then CCF_GO=class; CCF_REPLIES=on; return 0; fi
  [ -f "$_cc_f" ] && [ -r "$_cc_f" ] || { _rd_cc_safe; return 0; }   # MUT-UNREAD
  _rd_cc_scan "$_cc_f"
  [ "$_cc_x" = 0 ] || return 0
  CCF_GO=class; CCF_REPLIES=on
  [ "$_cc_a" = 0 ] || CCF_GO=always
  [ "$_cc_o" = 0 ] || CCF_REPLIES=off
  return 0
}
# contrib_ready_go_always <repo-root>: rc 0 when CCF_GO is always, rc 1 when class.
contrib_ready_go_always() { contrib_conf_read "${1:-}"; [ "$CCF_GO" = always ]; }

# ---- B1: contrib_pr_owned ----
_rd_po_get() { printf '%s' "$_po_j" | jq -r "$1" 2> /dev/null; }
# SWAS-1335 D3: one shared body with a mode word. head = the push ledger must hold a confirmed line at the PR's head (contrib_pr_owned);
#   branch = the head leg is dropped, and CPO_LEDGER_SHA is the sha of the newest matching confirmed line (contrib_branch_owned). rc 0 owned, 1 not, 2 unreadable.
contrib_pr_owned() { _rd_po_run head "$@"; }
contrib_branch_owned() { _rd_po_run branch "$@"; }
_rd_po_run() {
  _po_m=$1; shift
  CPO_HEAD=''; CPO_BASE=''; CPO_STATE=''; CPO_DRAFT=''; CPO_BRANCH=''; CPO_LEDGER_SHA=''
  _po_or=${1:-}; _po_pr=${2:-}; _po_br=${3:-}
  _po_o=${_po_or%%/*}; _po_r=${_po_or#*/}
  case $_po_or in */*) ;; *) _po_o='' ;; esac
  case $_po_or in */*/*) _po_o='' ;; esac
  _rd_nameok "$_po_o" && _rd_nameok "$_po_r" && _ce_isint "$_po_pr" && _rd_refok "$_po_br" || { printf 'ready: bad argument\n' >&2; return 2; }
  command -v jq > /dev/null 2>&1 || { printf 'ready: jq is not available\n' >&2; return 2; }
  [ -n "${_vb_t-}" ] || { printf 'ready: no clone is set\n' >&2; return 2; }
  _po_me=$($CR_GH_FN api user --jq .login 2> /dev/null) || _po_me=''   # MUT-LOGINFAIL
  case $_po_me in ''|*[!A-Za-z0-9-]*) printf "ready: cannot read the account's login\n" >&2; return 2 ;; esac
  _po_j=$($CR_GH_FN pr view "$_po_pr" -R "$_po_or" --json state,isDraft,author,headRefOid,headRefName,baseRefName,isCrossRepository,headRepository,headRepositoryOwner,url 2> /dev/null) \
    || { printf 'ready: cannot read the PR\n' >&2; return 2; }
  _po_au=$(_rd_po_get '.author.login // empty'); _po_x=$(_rd_po_get '.isCrossRepository')
  _po_hn=$(_rd_po_get '.headRepository.name // empty'); _po_ho=$(_rd_po_get '.headRepositoryOwner.login // empty')
  _po_oid=$(_rd_po_get '.headRefOid // empty'); _po_hb=$(_rd_po_get '.headRefName // empty')
  _po_bb=$(_rd_po_get '.baseRefName // empty'); _po_u=$(_rd_po_get '.url // empty')
  _po_st=$(_rd_po_get '.state // empty'); _po_dr=$(_rd_po_get '.isDraft')
  _ce_ishex "$_po_oid" 40 40 && _rd_refok "$_po_bb" || { printf 'ready: the PR read is not usable\n' >&2; return 2; }
  _po_u=${_po_u#https://github.com/}; _po_ur=${_po_u%%/pull/*}
  [ "$(_rd_lc "$_po_au")" = "$(_rd_lc "$_po_me")" ] || { _rd_no "the PR's author is not this account"; return 1; }   # MUT-AUTHOR
  [ "$_po_x" = false ] || { _rd_no "the PR comes from a fork"; return 1; }   # MUT-CROSS
  [ "$(_rd_lc "$_po_hn")" = "$(_rd_lc "$_po_r")" ] || { _rd_no "the head repo is not the pinned repo"; return 1; }   # MUT-HEADREPO
  [ "$(_rd_lc "$_po_ho")" = "$(_rd_lc "$_po_o")" ] || { _rd_no "the head repo's owner is not the pinned owner"; return 1; }   # MUT-HEADREPO
  [ "$(_rd_lc "$_po_ur")" = "$(_rd_lc "$_po_or")" ] || { _rd_no "the base repo is not the pinned repo"; return 1; }
  [ "$_po_hb" = "$_po_br" ] || { _rd_no "the PR's head branch is not $_po_br"; return 1; }
  CPO_HEAD=$_po_oid; CPO_BASE=$_po_bb; CPO_STATE=$_po_st; CPO_DRAFT=$_po_dr; CPO_BRANCH=$_po_hb
  _rd_po_check "$_po_m" || return $?
  return 0
}
# _rd_po_check <head|branch>: the ledger leg: the push URL's hash, then a confirmed line for this ref (and, in head mode, this head).
_rd_po_check() {
  _pc_m=$1; _pc_hit=0
  _ce_kmload || { printf 'ready: kit-mode-lib.sh was not found\n' >&2; return 2; }
  _pc_rem=$(kit_remote "$_vb_t" 2> /dev/null) || { printf 'ready: no team remote is known\n' >&2; return 2; }
  _pc_url=$(kit_remote_url "$_vb_t" "$_pc_rem" 2> /dev/null) || { printf 'ready: the push URL is not known\n' >&2; return 2; }
  _pc_url=$(printf '%s' "$_pc_url" | tr -d '\n')
  _pc_rid=$(printf '%s' "$_pc_url" | _rd_sha)
  _pc_f=$(_rd_ledger_path) || { printf 'ready: the push ledger path is not known\n' >&2; return 2; }
  if [ -L "$_pc_f" ] || { [ -e "$_pc_f" ] && [ ! -f "$_pc_f" ]; }; then _rd_no "the push ledger is not a plain file"; return 1; fi
  [ -r "$_pc_f" ] || { _rd_no "no confirmed push of this head is on record"; return 1; }
  while read -r _pl_st _pl_rid _pl_ref _pl_obj _pl_rest; do
    [ "$_pl_st" = confirmed ] || continue   # MUT-STATE
    [ "$_pl_rid" = "$_pc_rid" ] || continue   # MUT-RID
    [ "$_pl_ref" = "refs/heads/$_po_br" ] || continue   # MUT-REF
    [ "$_pc_m" = head ] && { [ "$_pl_obj" = "$CPO_HEAD" ] || continue; }   # MUT-LEDGER MUT-BOHEAD
    [ "$_pc_m" = head ] || _ce_ishex "$_pl_obj" 40 40 || continue
    CPO_LEDGER_SHA=$_pl_obj; _pc_hit=1
  done < "$_pc_f"
  [ "$_pc_hit" = 1 ] && return 0
  _rd_no "no confirmed push of this ${_pc_m} is on record"
  return 1
}

# ---- B1: contrib_ready_record ----
# The record splitter, byte for byte from promotion-verify.sh's kit_note_records (the block between its BEGIN and END markers).
_rd_nr() {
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
_rd_rf() { printf '%s\n' "$1" | sed -n "s/^$2: //p" | head -1; }
# contrib_ready_record <tgt> <pr> <sha> <class>: prints the go-by line of the one `ready` GO for PR <pr> whose approved-sha resolves to <sha>.
contrib_ready_record() {
  _rr_t=${1:-}; _rr_pr=${2:-}; _rr_sha=${3:-}; _rr_cl=$(_rd_lc "${4:-}")
  [ -d "$_rr_t" ] && _ce_isint "$_rr_pr" && _ce_ishex "$_rr_sha" 7 40 || return 2
  case $_rr_cl in ordinary|sensitive|control-plane) ;; *) return 2 ;; esac
  _rr_full=$(git -C "$_rr_t" rev-parse -q --verify "$_rr_sha^{commit}" 2> /dev/null) || return 1
  _rr_note=$(git -C "$_rr_t" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.pager=cat notes --ref=refs/notes/promotions show "$_rr_full" 2> /dev/null) || return 1
  _rr_n=$(printf '%s\n' "$_rr_note" | _rd_nr n)
  _rr_i=0; _rr_eq=0; _rr_ne=0; _rr_gb=''
  while [ "$_rr_i" -lt "$_rr_n" ]; do
    _rr_i=$((_rr_i + 1))
    [ "$(printf '%s\n' "$_rr_note" | _rd_nr type "$_rr_i")" = record ] || continue
    _rr_b=$(printf '%s\n' "$_rr_note" | _rd_nr body "$_rr_i")
    [ "$(_rd_rf "$_rr_b" gate)" = ready ] || continue
    [ "$(_rd_rf "$_rr_b" scope)" = "PR-$_rr_pr" ] || continue   # MUT-SCOPEDROP
    _rr_a=$(_rd_lc "$(_rd_rf "$_rr_b" approved-sha)")
    _ce_ishex "$_rr_a" 7 40 || continue
    _rr_ar=$(git -C "$_rr_t" rev-parse -q --verify "$_rr_a^{commit}" 2> /dev/null)   # MUT-ABBREV
    [ "$_rr_ar" = "$_rr_full" ] || continue
    _rr_c=$(_rd_lc "$(_rd_rf "$_rr_b" change-class)")
    if [ "$_rr_c" = "$_rr_cl" ]; then _rr_eq=$((_rr_eq + 1)); _rr_gb=$(_rd_rf "$_rr_b" go-by); else _rr_ne=$((_rr_ne + 1)); fi   # MUT-CLASSDROP
  done
  if [ $((_rr_eq + _rr_ne)) -gt 1 ]; then return 2; fi   # MUT-RECMANY
  if [ "$_rr_eq" -eq 1 ]; then contrib_safe "$_rr_gb"; return 0; fi
  if [ "$_rr_ne" -gt 0 ]; then return 3; fi
  return 1
}

# ---- B2: contrib_ready_facts ----
_rd_f_reset() {
  CRF_WHY=''; CRF_CLASS=''; CRF_CLASS_BASE=''; CRF_CLASS_DEF=''; CRF_CLASS_RC=''
  CRF_LS=''; CRF_RL=''; CRF_CB=''; CRF_SCAN=''; CRF_ALLOW=''; CRF_WF=''
  CRF_CI=''; CRF_CI_NAMES=''; CRF_CI_UTC=''; CRF_CI_RAW=''; CRF_RUN_UTC=''; CRF_KIT=''
  CRF_MB=''; CRF_HEAD=''; CRF_BASE=''; CRF_DEF=''; CRF_REPO=''; CRF_PR=''
}
_rd_why() { CRF_WHY=$(contrib_safe "$1"); }   # MUT-SAFEWHY
_rd_stale() { _rd_why "the clone's copy of $1 is not the forge's; fetch, then rerun"; }
_rd_higher() {
  for _hg_x in "$1" "$2"; do case $_hg_x in control-plane) printf 'control-plane'; return 0 ;; esac; done
  for _hg_x in "$1" "$2"; do case $_hg_x in sensitive) printf 'sensitive'; return 0 ;; esac; done
  printf 'ordinary'
}
_rd_jq() { jq -r "$2" "$1" 2> /dev/null; }
# _rd_f_tip <branch>: the local tip of refs/remotes/<rem>/<branch> and the forge's, which must be equal and non-empty.
_rd_f_tip() {
  _ft_l=$(git -C "$_cf_t" rev-parse -q --verify "refs/remotes/$_vb_rem/$1^{commit}" 2> /dev/null) || _ft_l=''
  $CR_GH_FN api "repos/$_cf_or/branches/$1" > "$_ce_d/rd.br" 2> /dev/null || return 1
  _ft_f=$(_rd_jq "$_ce_d/rd.br" '.commit.sha // empty')
  [ -n "$_ft_l" ] && [ "$_ft_l" = "$_ft_f" ]
}
# _rd_f_forge: E12 item 7: three GETs, before any gate reads a base ref.
_rd_f_forge() {
  _rd_f_tip "$_cf_b" || { _rd_stale "$_cf_b"; return 1; }   # MUT-TIPEQ
  _cf_tipb=$_ft_l
  $CR_GH_FN api "repos/$_cf_or" > "$_ce_d/rd.repo" 2> /dev/null || { _rd_stale "$_cf_b"; return 1; }
  _ff_def=$(_rd_jq "$_ce_d/rd.repo" '.default_branch // empty')
  _ff_sym=$(git -C "$_cf_t" symbolic-ref -q "refs/remotes/$_vb_rem/HEAD" 2> /dev/null) || _ff_sym=''
  case $_ff_sym in "refs/remotes/$_vb_rem/"?*) _ff_loc=${_ff_sym#"refs/remotes/$_vb_rem/"} ;; *) _ff_loc='' ;; esac
  _rd_refok "$_ff_def" || { _rd_stale "$_cf_b"; return 1; }
  [ -n "$_ff_loc" ] && [ "$_ff_def" = "$_ff_loc" ] || { _rd_stale "$_ff_def"; return 1; }   # MUT-DEFEQ
  _rd_f_tip "$_ff_def" || { _rd_stale "$_ff_def"; return 1; }   # MUT-TIPEQ
  _cf_tipd=$_ft_l
  CRF_DEF=$_ff_def
}
# _rd_f_read_class <base>: prints the class the gate reads for mb..head against <base>; rc 1 when it cannot.
_rd_f_read_class() {
  _rc_mb=$(contrib_merge_base "$_cf_t" "$1" "$_cf_h") || return 1
  [ -n "$_rc_mb" ] || return 1
  git -C "$_cf_t" -c core.quotePath=false diff --name-only --no-renames -z --no-textconv --no-ext-diff "$_rc_mb..$_cf_h" > "$_ce_d/rd.listz" 2> /dev/null || return 1
  tr '\000' '\n' < "$_ce_d/rd.listz" > "$_ce_d/rd.list"
  $CR_GATE_FN promotion-readiness --class --target "$_cf_t" --trunk "$1" --mode contributor --remote "$_vb_rem" --changed "$_ce_d/rd.list" > "$_ce_d/rd.g" 2>&1 < /dev/null || return 1
  _rc_l=$(LC_ALL=C grep -ax -e ordinary -e sensitive -e control-plane "$_ce_d/rd.g")
  case $_rc_l in ordinary|sensitive|control-plane) printf '%s' "$_rc_l" ;; *) return 1 ;; esac
}
# _rd_f_class: E11 item 3: the class read twice (the PR's base, the remote's HEAD branch); the higher counts.
_rd_f_class() {
  _cf_ca=$(_rd_f_read_class "$_cf_b") || { _rd_why "the class could not be read against $_cf_b"; return 1; }
  _cf_cb=$(_rd_f_read_class "$CRF_DEF") || { _rd_why "the class could not be read against $CRF_DEF"; return 1; }
  CRF_CLASS_BASE=$_cf_ca; CRF_CLASS_DEF=$_cf_cb; CRF_CLASS_RC=0
  CRF_CLASS=$(_rd_higher "$_cf_ca" "$_cf_cb")   # MUT-RTBASE
}
# _rd_f_gate <gate> <args...>: sets _fg_tok to pass:0:<K> (K = output lines holding `not run (`) or fail:<rc>.
_rd_f_gate() {
  $CR_GATE_FN "$@" > "$_ce_d/rd.g" 2>&1 < /dev/null
  _fg_rc=$?
  if [ "$_fg_rc" -ne 0 ]; then _fg_tok="fail:$_fg_rc"; return 0; fi   # MUT-GATEFAIL
  _fg_k=$(LC_ALL=C grep -ac 'not run (' "$_ce_d/rd.g")
  _ce_isint "$_fg_k" || _fg_k=0
  _fg_tok="pass:0:$_fg_k"
}
_rd_f_gates() {
  _rd_f_gate loop-state --target "$_cf_t" --trunk "$_cf_b" --head "$_cf_h"; CRF_LS=$_fg_tok
  _rd_f_gate review-lane --target "$_cf_t" --trunk "$_cf_b" --head "$_cf_h"; CRF_RL=$_fg_tok
  _rd_f_gate ceremony-binding --target "$_cf_t" --trunk "$_cf_b"; CRF_CB=$_fg_tok
  _fg_h=$(git -C "$_cf_t" rev-parse HEAD 2> /dev/null)
  [ "$_fg_h" = "$_cf_h" ] || { _rd_why "the clone's head moved during the run; rerun"; return 1; }
  # E13 item S-2: the two tips the forge check accepted are re-read locally (no forge call); a gate or a hook that moved either one gives rc 2
  _fg_tb=$(git -C "$_cf_t" rev-parse -q --verify "refs/remotes/$_vb_rem/$_cf_b^{commit}" 2> /dev/null)
  _fg_td=$(git -C "$_cf_t" rev-parse -q --verify "refs/remotes/$_vb_rem/$CRF_DEF^{commit}" 2> /dev/null)
  { [ -n "$_fg_tb" ] && [ "$_fg_tb" = "$_cf_tipb" ] && [ -n "$_fg_td" ] && [ "$_fg_td" = "$_cf_tipd" ]; } || { _rd_why "the base or default branch moved during the run; fetch, then rerun"; return 1; }   # MUT-TIPRECHK
}
_rd_f_ci() {
  _fc_sg=$CE_GH_FN; _fc_sn=$CE_NOW_FN; _fc_sl=$CE_LEDGER
  CE_GH_FN=$CR_GH_FN; CE_NOW_FN=$CR_NOW_FN
  CE_LEDGER=$(_rd_ledger_path) || CE_LEDGER=$_fc_sl
  $CR_CI_FN "$_cf_or" "$_cf_pr" "$_cf_h" > "$_ce_d/rd.ci" 2> /dev/null
  _fc_rc=$?
  CE_GH_FN=$_fc_sg; CE_NOW_FN=$_fc_sn; CE_LEDGER=$_fc_sl
  CRF_CI_NAMES=''
  _fc_v=$(tail -n 1 "$_ce_d/rd.ci")
  CRF_CI_RAW=$(contrib_safe "$_fc_v")
  CRF_CI_UTC=$(_rd_utc)
  if [ "$_fc_rc" -ne 0 ]; then CRF_CI=error; return 0; fi
  case "${_fc_v%% *}" in
    green) CRF_CI=green ;;
    notrun|refuse|pending) CRF_CI=${_fc_v%% *}; case "$_fc_v" in *' '*) CRF_CI_NAMES=$(contrib_safe "${_fc_v#* }") ;; esac ;;
    none) CRF_CI=nocheck; CRF_CI_UTC=${_fc_v#* } ;;
    unknown) CRF_CI=unknown ;;
    *) CRF_CI=error ;;
  esac
}
_rd_utc() {
  _ut_n=$($CR_NOW_FN 2> /dev/null)
  case $_ut_n in ''|*[!0-9]*) return 0 ;; esac
  _ce_epoch_utc "$_ut_n"
}
_rd_f_rest() {
  $CR_SCAN_FN "$_cf_t" "$_cf_b" "$_cf_h" > "$_ce_d/rd.scan" 2> "$_ce_d/rd.scanerr"
  _fr_rc=$?
  cat "$_ce_d/rd.scanerr" >&2
  CRF_ALLOW=''
  if [ "$_fr_rc" -ne 0 ]; then CRF_SCAN="notrun:scan error rc $_fr_rc"
  else
    CRF_SCAN=$(sed -n 1p "$_ce_d/rd.scan"); CRF_ALLOW=$(sed -n 2p "$_ce_d/rd.scan")
    if _ce_hd_dropped gitleaks && [ "$CRF_SCAN" = 'notrun:gitleaks missing' ]; then CRF_SCAN='notrun:tool missing'; fi
  fi
  CRF_WF=$(contrib_workflow_count "$_cf_t" "$CRF_MB" "$_cf_h" 2> /dev/null) || CRF_WF='notrun:error rc 2'
  _rd_f_ci
  CRF_RUN_UTC=$(_rd_utc)
  CRF_KIT=$(_ce_vb_kit)
}
_rd_f_args() {
  _rd_refok "$_cf_b" || { _rd_why "the base branch name is not usable: $_cf_b"; return 1; }
  _rd_refok "$_cf_br" || { _rd_why "the branch name is not usable: $_cf_br"; return 1; }
  _rd_nameok "${_cf_or%%/*}" && _rd_nameok "${_cf_or#*/}" && _ce_isint "$_cf_pr" && _ce_ishex "$_cf_h" 40 40 || { _rd_why "a bad argument"; return 1; }
  [ -d "$_cf_t" ] && [ -n "${_ce_d-}" ] || { _rd_why "no clone or no work dir"; return 1; }
  command -v jq > /dev/null 2>&1 || { _rd_why "jq is not available"; return 1; }
}
# _rd_f_grafts: E13 item S-1: a grafts file in the git common dir rewrites the history the gates and the class read; refuse before any forge read, gate, write or mark.
_rd_f_grafts() {
  _fgr_c=$(git -C "$_cf_t" rev-parse --git-common-dir 2> /dev/null) || { _rd_why "the git directory could not be read"; return 1; }
  if [ "${_fgr_c#/}" = "$_fgr_c" ]; then _fgr_c=$_cf_t/$_fgr_c; fi
  if [ -e "$_fgr_c/info/grafts" ] || [ -L "$_fgr_c/info/grafts" ]; then _rd_why "the clone has a grafts file, which rewrites history; remove it, then rerun"; return 1; fi   # MUT-GRAFTS
  return 0
}
# contrib_ready_facts <tgt> <owner/repo> <pr> <head> <base> <branch>: rc 0 gathered (the facts are CRF_*; a failing gate or a scan finding is a FACT), rc 2 could not (CRF_WHY).
contrib_ready_facts() {
  _rd_f_reset
  _cf_t=${1:-}; _cf_or=${2:-}; _cf_pr=${3:-}; _cf_h=${4:-}; _cf_b=${5:-}; _cf_br=${6:-}
  _rd_f_args || return 2
  _vb_t=$_cf_t
  _ce_kmload || { _rd_why "kit-mode-lib.sh was not found"; return 2; }
  _vb_rem=$(kit_remote "$_cf_t" 2> /dev/null) || { _rd_why "no team remote is known"; return 2; }
  [ "$(git -C "$_cf_t" rev-parse HEAD 2> /dev/null)" = "$_cf_h" ] || { _rd_why "the clone's head is not the PR's head"; return 2; }
  _rd_f_grafts || return 2
  _rd_f_forge || return 2
  CRF_MB=$(contrib_merge_base "$_cf_t" "$_cf_b" "$_cf_h") || CRF_MB=''
  [ -n "$CRF_MB" ] || { _rd_why "no merge base with $_cf_b"; return 2; }
  [ "$CRF_MB" != "$_cf_h" ] || { _rd_why "the range is empty: nothing to ready"; return 2; }   # MUT-RANGE
  _rd_f_class || return 2
  _rd_f_gates || return 2
  CRF_HEAD=$_cf_h; CRF_BASE=$_cf_b
  # shellcheck disable=SC2034 # CRF_REPO and CRF_PR complete the facts record for a caller that sources this file
  CRF_REPO=$_cf_or CRF_PR=$_cf_pr
  _rd_f_rest
  return 0
}

# ---- B2: contrib_block_compose ----
# contrib_block_compose <status> <go-line> <out file>: renders the block from the CRF_* facts through contrib_render_block, then inserts the two E11 lines.
# shellcheck disable=SC2034 # the CE_B_* fields are read by P7's contrib_render_block (contrib-evidence.sh)
contrib_block_compose() {
  _bc_s=${1:-}; _bc_g=${2:-}; _bc_o=${3:-}
  case $_bc_s in 'written by ready') _bc_s=ready ;; esac
  case $_bc_g in 'not required (ordinary)') _bc_g=notreq ;; esac
  case $_bc_s in ready|draft|rerender) ;; *) return 2 ;; esac
  case $_bc_g in
    on:*|older:*) _ce_ishex "${_bc_g#*:}" 7 40 || return 2 ;;
    notreq|nonedraft|needed) ;;
    *) return 2 ;;
  esac
  [ -n "$_bc_o" ] && [ -n "${_ce_d-}" ] && [ -n "${CRF_HEAD-}" ] || return 2
  CE_B_STATUS=$_bc_s; CE_B_STATUS_UTC=$CRF_RUN_UTC; CE_B_RUN_UTC=$CRF_RUN_UTC
  CE_B_HEAD=$CRF_HEAD; CE_B_PRHEAD=same; CE_B_KIT=$CRF_KIT
  CE_B_CLASS=$CRF_CLASS; CE_B_CLASS_RC=$CRF_CLASS_RC
  CE_B_LS=$CRF_LS; CE_B_RL=$CRF_RL; CE_B_CB=$CRF_CB
  CE_B_SCAN=$CRF_SCAN; CE_B_ALLOW=$CRF_ALLOW; CE_B_WF=$CRF_WF
  CE_B_CI=$CRF_CI; CE_B_CI_NAMES=$CRF_CI_NAMES; CE_B_CI_UTC=$CRF_CI_UTC
  CE_B_REC_DESIGN=none; CE_B_REC_PLAN=none; CE_B_REC_REVIEW=none; CE_B_GO_DESIGN=none
  CE_B_GO_READY=$_bc_g; CE_B_EOL=lf
  contrib_render_block > "$_ce_d/bc.out" || return 2
  _bc_rd=''
  if [ "$CRF_CLASS_BASE" != "$CRF_CLASS_DEF" ]; then _bc_rd="    class readings: base $CRF_CLASS_BASE, default branch $CRF_CLASS_DEF"; fi   # MUT-COMPCLASS
  case $_bc_g in
    on:*) _bc_so="    sign-off: the person's ready GO on $(printf '%s' "${_bc_g#on:}" | cut -c1-12)" ;;
    older:*) _bc_so="    sign-off: an older ready GO on $(printf '%s' "${_bc_g#older:}" | cut -c1-12); not current" ;;
    notreq) _bc_so='    sign-off: not required (ordinary)' ;;
    needed) _bc_so='    sign-off: needed, not yet given' ;;
    *) _bc_so='    sign-off: none (draft)' ;;
  esac
  awk -v rd="$_bc_rd" -v so="$_bc_so" '
    { print }
    index($0, "    class: ") == 1 && rd != "" { print rd }
    index($0, "    workflow files: ") == 1 { print so }
  ' "$_ce_d/bc.out" > "$_bc_o" 2> /dev/null || return 2
  rm -f "$_ce_d/bc.out"
  return 0
}

# ==== C1: the verb's entry and its checks (I3 steps 1-7); the acts are C2's ====
# _rd_args <argv...>: exactly one decimal number with no leading zero; sets _rv_n. Anything else: the usage line, rc 2.
_rd_args() {
  _rv_n=''
  if [ $# -eq 1 ] && _ce_isint "$1"; then   # MUT-ARGS
    case $1 in 0*) ;; *) _rv_n=$1; return 0 ;; esac
  fi
  _rd_usage
  return 2
}
_rd_nc() { printf 'ready: not a contributor clone\n' >&2; }
# Step 1: the mode, read live through $KIT_MODE_FN (kit_mode), never kit_mode_local (E9). Sets _vb_t (the clone's realpath), _vb_rem.
_rv_mode() {
  command -v git > /dev/null 2>&1 || { printf 'ready: git is not on PATH\n' >&2; return 2; }   # MUT-GITPATH
  _ce_kmload || { printf 'ready: kit-mode-lib.sh was not found\n' >&2; return 2; }
  _vb_t=$_ce_hd_t
  [ -n "$_vb_t" ] || { _rd_nc; return 2; }
  _vb_rem=$(kit_remote "$_vb_t" 2> /dev/null) || { _rd_nc; return 2; }
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  _vb_ans=$($KIT_MODE_FN "$_vb_t" "$_vb_rem" 2> /dev/null)   # MUT-MODELOCAL
  case $_vb_ans in
    'contributor definite') return 0 ;;
    adopted) printf "ready: adopted: the team's own flow marks ready; this repo's form is \`sparkwright ready <PR> --head <sha>\`\n" >&2; return 2 ;;   # MUT-ADOPTED
    'contributor unverified '*) printf 'ready: mode unverified; rerun when the remote answers\n' >&2; return 2 ;;
  esac
  _rd_nc
  return 2
}
# Step 2: the forge: github.com only. Sets _vb_url and _vb_repo (owner/repo).
_rv_forge() {
  _vb_url=$(kit_remote_url "$_vb_t" "$_vb_rem" 2> /dev/null) || _vb_url=''
  _ce_vb_repo "$_vb_url" || { printf 'ready: this forge is not supported yet; mark it ready by hand\n' >&2; return 2; }   # MUT-FORGE
}
# Step 3: the own PR on the clone's branch; closed or merged is rc 2, not a Draft is rc 4 and nothing else is done.
# shellcheck disable=SC2154 # _vb_repo is set in step 2 by P7's _ce_vb_repo (contrib-evidence.sh)
_rv_pr() {
  _vb_br=$(git -C "$_vb_t" symbolic-ref -q HEAD 2> /dev/null) || _vb_br=''
  case $_vb_br in refs/heads/?*) _vb_br=${_vb_br#refs/heads/} ;; *) printf 'ready: the clone is on a detached head; check out the PR branch\n' >&2; return 2 ;; esac
  contrib_pr_owned "$_vb_repo" "$_rv_n" "$_vb_br" || return 2
  [ "$CPO_STATE" = OPEN ] || { printf 'ready: the PR is %s\n' "$(_rd_lc "$(contrib_safe "$CPO_STATE")")" >&2; return 2; }   # MUT-CLOSED
  [ "$CPO_DRAFT" = true ] || { printf 'ready: the PR is not a Draft; nothing was done\n' >&2; return 4; }   # MUT-NOTDRAFT
  return 0
}
# Step 4: one head: the PR's headRefOid (= the ledger's sha, checked by contrib_pr_owned), the remote tip of the branch, and the clone's HEAD.
_rv_head() {
  $CR_GH_FN api "repos/$_vb_repo/branches/$_vb_br" > "$_ce_d/rv.br" 2> /dev/null || { printf 'ready: cannot read the remote branch\n' >&2; return 2; }
  _rv_tip=$(_rd_jq "$_ce_d/rv.br" '.commit.sha // empty')
  [ -n "$_rv_tip" ] && [ "$_rv_tip" = "$CPO_HEAD" ] || { printf "ready: the remote branch is not at the PR's head; wait for the forge, then rerun\n" >&2; return 2; }   # MUT-HEADTIP
  _rv_loc=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)
  [ -n "$_rv_loc" ] && [ "$_rv_loc" = "$CPO_HEAD" ] || { printf "ready: the clone is not at the PR's head; check out the pushed head, then rerun\n" >&2; return 2; }   # MUT-LOCALHEAD
  return 0
}
# Step 5: a gate's token is pass:0:<K> or fail:<rc>; anything but a pass refuses and names the gate.
_rv_gate1() {   # <name> <token>
  case $2 in pass:*) return 0 ;; esac
  printf 'ready: the gate %s did not pass (rc %s)\n' "$1" "$(contrib_safe "${2#fail:}")" >&2; return 2   # MUT-GATEREFUSE
}
_rv_gates() { _rv_gate1 loop-state "$CRF_LS" && _rv_gate1 review-lane "$CRF_RL" && _rv_gate1 ceremony-binding "$CRF_CB"; }
_rv_scan() {
  case $CRF_SCAN in
    clean) return 0 ;;
    findings:*) printf 'ready: the secret scan found %s items; see the local report\n' "$(contrib_safe "${CRF_SCAN#findings:}")" >&2; return 2 ;;   # MUT-FINDINGS
    notrun:*) printf 'ready: the secret scan did not run (%s)\n' "$(contrib_safe "${CRF_SCAN#notrun:}")" >&2; return 2 ;;   # MUT-SCANNOTRUN
  esac
  printf 'ready: the secret scan gave no usable answer\n' >&2
  return 2
}
_rv_facts() {
  contrib_ready_facts "$_vb_t" "$_vb_repo" "$_rv_n" "$CPO_HEAD" "$CPO_BASE" "$_vb_br" || { printf 'ready: %s\n' "$CRF_WHY" >&2; return 2; }
  _rv_gates && _rv_scan
}
# Step 6: team CI: green, notrun and none proceed; pending is rc 3 (rerun later); refuse and unknown are rc 2.
_rv_ci() {
  case $CRF_CI in
    green|notrun|nocheck) return 0 ;;
    pending) printf 'ready: team CI is still running%s; rerun later\n' "${CRF_CI_NAMES:+ ($CRF_CI_NAMES)}" >&2; return 3 ;;   # MUT-PENDING
    refuse) printf 'ready: team CI refuses: %s\n' "$CRF_CI_NAMES" >&2; return 2 ;;   # MUT-CIREFUSE
    unknown) printf 'ready: unknown check state %s\n' "${CRF_CI_RAW#unknown }" >&2; return 2 ;;
  esac
  printf 'ready: the team CI could not be read\n' >&2
  return 2
}
# Step 7: the person's GO: required for a sensitive or control-plane head, or when the per-repo file says always. Sets _rv_go_line for C2.
_rv_go() {
  _rv_gorq=0
  case $CRF_CLASS in sensitive|control-plane) _rv_gorq=1 ;; esac   # MUT-GOCLASS
  _rv_root=$(_rd_repo_root "$_vb_url") || { printf 'ready: the repo root for contrib.conf could not be derived from the remote URL\n' >&2; return 2; }
  if contrib_ready_go_always "$_rv_root"; then _rv_gorq=1; fi   # MUT-GOALWAYS
  _rv_go_line='not required (ordinary)'
  [ "$_rv_gorq" = 1 ] || return 0
  contrib_ready_record "$_vb_t" "$_rv_n" "$CPO_HEAD" "$CRF_CLASS" > /dev/null
  _rv_grc=$?
  case $_rv_grc in
    0) _rv_go_line="on:$CPO_HEAD"; return 0 ;;
    1) printf "ready: record the person's GO on %s\n" "$CPO_HEAD" >&2 ;;
    2) printf 'ready: more than one ready record on %s; record it again\n' "$CPO_HEAD" >&2 ;;
    3) printf 'ready: the class changed since the GO; record it again\n' >&2 ;;
    *) printf 'ready: the GO record could not be read\n' >&2 ;;
  esac
  return 2
}
# ==== C2: the acts (I3 acts a-d): re-read, compose and write, mark, re-read and undo ====
# _rv_light: one re-read of the PR and of the branch tip, for acts (a) and (d). Sets _rl_head _rl_base _rl_st _rl_dr _rl_tip _rl_loc; rc 1 when any of them is unreadable.
_rv_light() {
  _rl_j=$($CR_GH_FN pr view "$_rv_n" -R "$_vb_repo" --json headRefOid,state,isDraft,baseRefName 2> /dev/null) || return 1
  _rl_head=$(printf '%s' "$_rl_j" | jq -r '.headRefOid // empty' 2> /dev/null)
  _rl_base=$(printf '%s' "$_rl_j" | jq -r '.baseRefName // empty' 2> /dev/null)
  _rl_st=$(printf '%s' "$_rl_j" | jq -r '.state // empty' 2> /dev/null)
  _rl_dr=$(printf '%s' "$_rl_j" | jq -r '.isDraft' 2> /dev/null)
  $CR_GH_FN api "repos/$_vb_repo/branches/$_vb_br" > "$_ce_d/rv.br2" 2> /dev/null || return 1
  _rl_tip=$(_rd_jq "$_ce_d/rv.br2" '.commit.sha // empty')
  _rl_loc=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)
  [ -n "$_rl_head" ] && [ -n "$_rl_base" ] && [ -n "$_rl_tip" ] && [ -n "$_rl_loc" ]
}
# _rv_pre_same: act (a): still an open Draft, at the head of step 4, on the base the facts read.
_rv_pre_same() {
  [ "$_rl_st" = OPEN ] && [ "$_rl_dr" = true ] || return 1
  [ "$_rl_head" = "$CPO_HEAD" ] || return 1   # MUT-REREAD
  [ "$_rl_tip" = "$CPO_HEAD" ] && [ "$_rl_loc" = "$CPO_HEAD" ] || return 1
  [ "$_rl_base" = "$CRF_BASE" ] || return 1   # MUT-BASERECHK
}
# _rv_post_same: act (d): the head and the base are still the ones the facts were read on (the mark itself changes the Draft flag).
_rv_post_same() {
  [ "$_rl_head" = "$CPO_HEAD" ] && [ "$_rl_tip" = "$CPO_HEAD" ] || return 1
  [ "$_rl_base" = "$CRF_BASE" ] || return 1   # MUT-BASEPOST
}
_rv_act_a() {
  if ! _rv_light; then printf 'ready: the PR could not be re-read; nothing was written; rerun\n' >&2; return 2; fi
  _rv_pre_same || { printf 'ready: the PR changed since the checks; nothing was written; rerun\n' >&2; return 2; }
  return 0
}
# The writer's own reason, minus its function prefix, goes through contrib_safe.
_rv_wfail() {
  _ac_w=$(head -n 1 "$_ce_d/rv.wr.err" 2> /dev/null)
  _ac_w=${_ac_w#contrib-evidence: contrib_evidence_write: }
  [ -n "$_ac_w" ] || _ac_w='no reason was given'
  printf 'ready: the evidence block could not be written: %s\n' "$(contrib_safe "$_ac_w")" >&2
}
# Act (b): compose, then write. The writer reads the forge through CE_GH_FN, which is the verb's forge seam for the call.
_rv_act_b() {
  _ac_f=$_ce_d/rv.blk
  contrib_block_compose ready "$_rv_go_line" "$_ac_f" || { printf 'ready: the evidence block could not be composed; nothing was written\n' >&2; return 2; }
  _ac_g=$CE_GH_FN
  CE_GH_FN=$CR_GH_FN
  contrib_evidence_write "$_vb_repo" "$_rv_n" "$_ac_f" > /dev/null 2> "$_ce_d/rv.wr.err"
  _ac_rc=$?
  CE_GH_FN=$_ac_g
  [ "$_ac_rc" -eq 0 ] || { _rv_wfail; return 7; }   # MUT-WRC
  return 0
}
_rv_act_c() {
  $CR_GH_FN pr ready "$_rv_n" -R "$_vb_repo" > /dev/null 2> "$_ce_d/rv.mk.err"   # MUT-REPOFLAG
  _ac_rc=$?
  [ "$_ac_rc" -eq 0 ] || { printf 'ready: the block is written; the mark failed; rerun ready\n' >&2; return 2; }   # MUT-MARKFAIL
  return 0
}
# Act (d): a head or base that moved, or that cannot be read, puts the PR back to Draft.
_rv_act_d() {
  if _rv_light && _rv_post_same; then return 0; fi
  $CR_GH_FN pr ready "$_rv_n" --undo -R "$_vb_repo" > /dev/null 2>&1   # MUT-REVERT
  _ac_rc=$?
  [ "$_ac_rc" -eq 0 ] || { printf 'ready: marked on a moved head and the undo failed: mark it Draft by hand\n' >&2; return 6; }   # MUT-RC6
  printf 'ready: the head moved or could not be re-read; the PR is back to Draft; rerun\n' >&2
  return 5
}
_rv_acts() {
  _rv_act_a || return $?
  _rv_act_b || return $?
  _rv_act_c || return $?
  _rv_act_d || return $?
  printf 'ready: PR %s is marked ready\n' "$_rv_n"
  return 0
}
_rv_pipeline() {
  _rv_mode || return $?
  _rv_forge || return $?
  _rv_pr || return $?
  _rv_head || return $?
  _rv_facts || return $?
  _rv_ci || return $?
  _rv_go || return $?
  _rv_acts
}
# contrib_ready_verb <n>: needs a work dir (_ce_d) and the hardening done (_ce_hd_t is the clone). Its own temp files are $_ce_d/rv.*.
contrib_ready_verb() {
  _rv_n=${1:-}
  _rv_pipeline
  _rv_rc=$?
  if [ -n "${_ce_d-}" ]; then rm -f "$_ce_d"/rv.* 2> /dev/null; fi
  return "$_rv_rc"
}

# ==== the selftest ====
_rd_t() {   # <id> <rc> [detail]
  if [ "$2" -eq 0 ]; then _rd_np=$((_rd_np + 1)); printf 'ok   %s\n' "$1"
  else
    _rd_nf=$((_rd_nf + 1)); printf 'FAIL %s: %s\n' "$1" "${3-}"
    if [ -n "${_rd_errf-}" ] && [ -s "$_rd_errf" ]; then printf '     stderr: %s\n' "$(contrib_safe "$(head -c 200 "$_rd_errf")")"; fi
  fi
}
_rd_ck() { _rk_id=$1; _rk_d=$2; shift 2; "$@" > /dev/null 2>&1; _rd_t "$_rk_id" "$?" "$_rk_d"; }
_rd_eq() { [ "$1" = "$2" ]; }
_rd_fhas() { grep -qF -e "$2" "$1" 2> /dev/null; }
_rd_fnot() { ! grep -qF -e "$2" "$1" 2> /dev/null; }
_rd_empty() { [ ! -s "$1" ]; }
_rd_has() { printf '%s' "$1" | grep -qF -e "$2"; }   # <text> <fragment>: the text holds the fragment

_rd_fx() {   # a clone with origin, base on refs/remotes/origin/{main,dev}, origin/HEAD -> main, one commit on `work`; sets _fx_t _fx_mb _fx_h and _vb_t
  _fx_t=$_ce_d/clone
  rm -rf "$_fx_t"; mkdir -p "$_fx_t"
  git init -q "$_fx_t" || return 1
  git -C "$_fx_t" config user.email t@example.invalid
  git -C "$_fx_t" config user.name t
  git -C "$_fx_t" config commit.gpgsign false
  git -C "$_fx_t" remote add origin https://github.com/o/r.git
  printf 'a\n' > "$_fx_t/a.txt"
  git -C "$_fx_t" add a.txt
  git -C "$_fx_t" commit -q -m base || return 1
  _fx_mb=$(git -C "$_fx_t" rev-parse HEAD)
  git -C "$_fx_t" update-ref refs/remotes/origin/main "$_fx_mb"
  git -C "$_fx_t" update-ref refs/remotes/origin/dev "$_fx_mb"
  git -C "$_fx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  git -C "$_fx_t" checkout -q -b work
  printf 'b\n' > "$_fx_t/b.txt"
  git -C "$_fx_t" add b.txt
  git -C "$_fx_t" commit -q -m work || return 1
  _fx_h=$(git -C "$_fx_t" rev-parse HEAD)
  _vb_t=$_fx_t
}
_rd_gh() {   # the forge stub: the account, the PR, the branch and repo reads; everything else goes to P7's stub
  printf '%s\n' "$*" >> "$_ce_d/rd.gh.log"
  case "$1 $2" in
    'api user') [ -n "${_rd_login-}" ] || return 1; printf '%s\n' "$_rd_login"; return 0 ;;
    'pr view') [ -r "$_ce_d/rd.pr.json" ] || return 1; _rd_pv_serve; return $? ;;
    'pr ready') _rd_pr_ready "$@"; return $? ;;
  esac
  case "$1 $2" in
    'api repos/o/r/branches/'*)
      _gh_f=$_ce_d/rd.br.$(printf '%s' "${2#repos/o/r/branches/}" | tr '/' '_')
      [ -r "$_gh_f" ] || return 1
      cat "$_gh_f"; return 0 ;;
    'api repos/o/r') [ -r "$_ce_d/rd.repo.json" ] || return 1; cat "$_ce_d/rd.repo.json"; return 0 ;;
  esac
  _ce_gh_stub "$@"
}
# The stateful parts of the forge stub, all in files so a call inside a command substitution still counts. The Draft flag is the file rd.draft: absent until the first
#   mark or undo (the PR file's own isDraft then stands), true is a Draft, false is ready. rd.nview counts the `pr view` reads; after read N the hook $_rd_vhook <N> runs,
#   and it may change the head or the base for the reads that follow. rd.mark.fail and rd.undo.fail make the mark and the undo fail.
_rd_pv_serve() {
  _rg_n=$(cat "$_ce_d/rd.nview" 2> /dev/null)
  _rg_n=$((${_rg_n:-0} + 1))
  printf '%s\n' "$_rg_n" > "$_ce_d/rd.nview"
  if [ -r "$_ce_d/rd.draft" ]; then jq -c --argjson d "$(cat "$_ce_d/rd.draft")" '.isDraft = $d' "$_ce_d/rd.pr.json"; else cat "$_ce_d/rd.pr.json"; fi
  _rg_rc=$?
  if [ -n "${_rd_vhook-}" ]; then "$_rd_vhook" "$_rg_n"; fi
  return "$_rg_rc"
}
_rd_pr_ready() {   # the whole argv of `pr ready <n> [--undo] -R <o>/<r>`
  case " $* " in
    *' --undo '*) [ ! -e "$_ce_d/rd.undo.fail" ] || return 1; printf 'true\n' > "$_ce_d/rd.draft"; return 0 ;;
  esac
  [ ! -e "$_ce_d/rd.mark.fail" ] || return 1
  printf 'false\n' > "$_ce_d/rd.draft"
}
_rd_pv_set() { jq -c "$1" "$_ce_d/rd.pr.json" > "$_ce_d/rd.pr.tmp" && mv "$_ce_d/rd.pr.tmp" "$_ce_d/rd.pr.json"; }
_rd_hk_head() { if [ "$1" = "$_rd_hk_at" ]; then _rd_pv_set '.headRefOid = "1111111111111111111111111111111111111111"'; fi; }
_rd_hk_base() { if [ "$1" = "$_rd_hk_at" ]; then _rd_pv_set '.baseRefName = "dev"'; fi; }
_rd_hk_race() { printf 'x' >> "$_ce_d/pr.body"; }   # the PR body changes after every GET of it: the writer sees a second change
_rd_pr_write() {   # uses _pj_au _pj_cross _pj_hr _pj_ho _pj_oid _pj_br _pj_url, and _pj_st _pj_dr _pj_base (defaults OPEN, false, main)
  printf '{"state":"%s","isDraft":%s,"author":{"login":"%s"},"headRefOid":"%s","headRefName":"%s","baseRefName":"%s","isCrossRepository":%s,"headRepository":{"name":"%s"},"headRepositoryOwner":{"login":"%s"},"url":"%s"}\n' \
    "${_pj_st:-OPEN}" "${_pj_dr:-false}" "$_pj_au" "$_pj_oid" "$_pj_br" "${_pj_base:-main}" "$_pj_cross" "$_pj_hr" "$_pj_ho" "$_pj_url" > "$_ce_d/rd.pr.json"
}
_rd_pr_def() { _pj_au=alice; _pj_cross=false; _pj_hr=r; _pj_ho=o; _pj_oid=$_fx_h; _pj_br=work; _pj_url=https://github.com/o/r/pull/7; _pj_st=OPEN; _pj_dr=false; _pj_base=main; _rd_login=alice; _rd_pr_write; }
_rd_rid() { _ce_kmload; kit_remote_url "$_fx_t" origin | tr -d '\n' | _rd_sha; }
_rd_led() { printf '%s %s %s %s ck 1796724000\n' "$1" "$2" "$3" "$4" >> "$CE_LEDGER"; }
_rd_led_ok() { : > "$CE_LEDGER"; _rd_led confirmed "$(_rd_rid)" refs/heads/work "$_fx_h"; }
_rd_own() { contrib_pr_owned o/r 7 work > "$_ce_d/rd.out" 2> "$_ce_d/rd.err"; _ro_rc=$?; }
_rd_own_is() { _rd_own; _rd_ck "$1" "rc $_ro_rc, wanted $2" _rd_eq "$_ro_rc" "$2"; }

_rd_cells_own() {
  _rd_errf=$_ce_d/rd.err
  CR_GH_FN=_rd_gh
  _rd_fx; _rd_pr_def; CE_LEDGER=$_ce_d/led; _rd_led_ok
  _rd_own_is RD-4 0
  _rd_ck RD-4b "CPO_ globals wrong: $CPO_HEAD $CPO_BASE $CPO_STATE $CPO_DRAFT" _rd_eq "$CPO_BASE/$CPO_STATE/$CPO_DRAFT/$CPO_BRANCH" main/OPEN/false/work
  _pj_au=bob; _rd_pr_write; _rd_own_is RD-5a 1
  _pj_au=Alice; _rd_pr_write; _rd_own_is RD-5b 0
  _pj_au=alice; _pj_cross=true; _rd_pr_write; _rd_own_is RD-6a 1
  _pj_cross=false; _pj_hr=other; _rd_pr_write; _rd_own_is RD-6b 1
  _pj_hr=r; _pj_ho=mallory; _rd_pr_write; _rd_own_is RD-6c 1
  _rd_pr_def
  : > "$CE_LEDGER"; _rd_led confirmed "$(printf 'x' | _rd_sha)" refs/heads/work "$_fx_h"; _rd_own_is RD-6d 1
  : > "$CE_LEDGER"; _rd_led confirmed "$(_rd_rid)" refs/heads/other "$_fx_h"; _rd_own_is RD-6e 1
  : > "$CE_LEDGER"; _rd_led pending "$(_rd_rid)" refs/heads/work "$_fx_h"; _rd_own_is RD-6f 1
  : > "$CE_LEDGER"; _rd_led confirmed "$(_rd_rid)" refs/heads/work "$_fx_mb"; _rd_own_is RD-6g 1
  _rd_led_ok
  _rd_login=''; _rd_own_is RD-7 2
  _rd_ck RD-7b "no reason on stderr" _rd_fhas "$_ce_d/rd.err" "cannot read the account's login"
  _rd_login=alice
  # RD-F3: no CE_LEDGER: the path is derived from the clone (not the cwd) under the home; the cwd is outside the clone
  CE_LEDGER=''; CE_HOME=$_ce_d/home
  _rf_k=$(_rd_ckey "$_fx_t"); mkdir -p "$CE_HOME/.sparkwright/clones/$_rf_k"
  printf 'confirmed %s refs/heads/work %s ck 1796724000\n' "$(_rd_rid)" "$_fx_h" > "$CE_HOME/.sparkwright/clones/$_rf_k/pushed"
  _rf_here=$(pwd); cd "$_ce_d" || return 1
  _rd_own_is RD-F3 0
  cd "$_rf_here" || return 1
  CE_LEDGER=$_ce_d/led
  _rd_cells_key
}
# RD-R2 (E13 R-2): _rd_ckey and P3b's own ct_pin_keypath (cut out of contribute.sh by sed and sourced) make one key for a path with capital letters. A skip is a FAIL.
_rd_cells_key() {
  if [ ! -r "$CR_DIR/contribute.sh" ]; then _rd_t RD-R2 1 "contribute.sh was not found beside this script (a skip is a FAIL)"; return 0; fi
  sed -n '/^ct_pin_keypath() {/,/^}/p' "$CR_DIR/contribute.sh" > "$_ce_d/rd.ctkp"
  if [ ! -s "$_ce_d/rd.ctkp" ]; then _rd_t RD-R2 1 "ct_pin_keypath was not found in contribute.sh"; return 0; fi
  # shellcheck source=/dev/null
  . "$_ce_d/rd.ctkp"
  _ky_c=$_ce_d/KeyCase/Clone
  rm -rf "$_ce_d/KeyCase"; mkdir -p "$_ky_c"
  git init -q "$_ky_c" || { _rd_t RD-R2 1 "git init failed"; return 0; }
  _ky_d=$(cd "$_ky_c/.git" && pwd -P)
  _ky_a=$(ct_pin_keypath "$_ky_d" | _rd_sha)
  _ky_b=$(_rd_ckey "$_ky_c")
  _rd_ck RD-R2 "the keys differ: ct_pin_keypath [$_ky_a], _rd_ckey [$_ky_b]" _rd_eq "$_ky_a" "$_ky_b"
}
_rd_cells_ga() {
  _g=$_ce_d/ga; rm -rf "$_g"; mkdir -p "$_g/r"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14a "$([ $? -eq 1 ] && echo 0 || echo 1)" "an absent file did not give rc 1"
  printf 'ready-go: always\n' > "$_g/r/contrib.conf"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14b "$?" "always was not read as always"
  printf '# a comment\n\n   \nreplies: off\r\n' > "$_g/r/contrib.conf"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14c "$([ $? -eq 1 ] && echo 0 || echo 1)" "comments, blanks and replies: off are not always"
  printf '# x\nready-go: class\n' > "$_g/r/contrib.conf"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14d "$?" "a line outside the closed set did not read as always"
  rm -f "$_g/r/contrib.conf"; printf 'ready-go: always\n' > "$_g/real.conf"; ln -s "$_g/real.conf" "$_g/r/contrib.conf"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14e "$?" "a symlinked file did not read as always"
  rm -f "$_g/r/contrib.conf"; mkdir -p "$_g/real"; ln -s "$_g/real" "$_g/rl"
  contrib_ready_go_always "$_g/rl"; _rd_t RD-14f "$?" "a symlinked root did not read as always"
  mkdir -p "$_g/r/contrib.conf"
  contrib_ready_go_always "$_g/r"; _rd_t RD-14g "$?" "a directory in place of the file did not read as always"
  rmdir "$_g/r/contrib.conf"
  contrib_ready_go_always ''; _rd_t RD-14h "$?" "an empty root argument did not read as always"
  # RD-14i: a contrib.conf planted in the clone is never read: the root comes from the home
  _rd_fx; CE_HOME=$_ce_d/home; CE_REPO_ROOT=''; mkdir -p "$CE_HOME/.sparkwright/repos/github.com/o/r"
  printf 'ready-go: always\n' > "$_fx_t/contrib.conf"
  _gr=$(_rd_repo_root https://github.com/o/r.git)
  contrib_ready_go_always "$_gr"; _rd_t RD-14i "$([ $? -eq 1 ] && [ "$_gr" = "$CE_HOME/.sparkwright/repos/github.com/o/r" ] && echo 0 || echo 1)" "the clone's contrib.conf counted, or the root is [$_gr]"
  # RD-14j (E13 item 7, round 2 N-1): a mixed-case host and owner/repo in the url: the root is the path ct_root prints (case as spelled), and its `ready-go: always` is read
  _gp=$CE_HOME/.sparkwright/repos/GitHub.com/SeaBrad72/Repo
  mkdir -p "$_gp"; printf 'ready-go: always\n' > "$_gp/contrib.conf"
  _gr=$(_rd_repo_root https://GitHub.com/SeaBrad72/Repo.git)
  contrib_ready_go_always "$_gr"; _rd_t RD-14j "$([ $? -eq 0 ] && [ "$_gr" = "$_gp" ] && echo 0 || echo 1)" "a mixed-case url did not give the root as spelled: [$_gr], wanted [$_gp]"
  _rd_cells_root
}
# RD-14k: for three url shapes, the root P8 derives is ct_root's (cut out of contribute.sh by sed and sourced in a subshell) with its ~/ prefix replaced by the real root; a skip is a FAIL.
# RD-14l: a url that does not parse gives rc 1 (the verb then refuses with rc 2, never reads "no contrib.conf").
_rd_cells_root() {
  if [ ! -r "$CR_DIR/contribute.sh" ]; then _rd_t RD-14k 1 "contribute.sh was not found beside this script (a skip is a FAIL)"; return 0; fi
  sed -n '/^ct_root() {/,/^}/p' "$CR_DIR/contribute.sh" > "$_ce_d/rd.ctroot"
  if [ ! -s "$_ce_d/rd.ctroot" ]; then _rd_t RD-14k 1 "ct_root was not found in contribute.sh"; return 0; fi
  _pk_bad=$(
    # shellcheck source=/dev/null
    . "$_ce_d/rd.ctroot"
    for _pk_u in 'https://me@GitHub.com:8443/SeaBrad72/Repo.git' 'git@GitHub.com:SeaBrad72/Repo.git' 'https://github.com/SeaBrad72/Repo.git'; do
      _pk_a=$(ct_root "$_pk_u") || { printf ' [ct_root refused %s]' "$_pk_u"; continue; }
      _pk_a=${_pk_a#'~/.sparkwright/repos/'}
      _pk_a=${_pk_a%/}
      _pk_b=$(_rd_repo_root "$_pk_u") || _pk_b=''
      if [ "$_pk_b" != "$CE_HOME/.sparkwright/repos/$_pk_a" ]; then printf ' [%s: P8 [%s], ct_root [%s]]' "$_pk_u" "$_pk_b" "$_pk_a"; fi
    done
  )
  _rd_t RD-14k "$([ -z "$_pk_bad" ] && echo 0 || echo 1)" "the roots differ:$_pk_bad"
  _pk_bad=''
  for _pk_u in '' nonsense 'https://github.com/../x' 'https://-h.com/o/r' 'https://github.com/o/r name'; do
    if _rd_repo_root "$_pk_u" > /dev/null 2>&1; then _pk_bad="$_pk_bad [$_pk_u]"; fi
  done
  _rd_t RD-14l "$([ -z "$_pk_bad" ] && echo 0 || echo 1)" "a url that does not parse gave a root:$_pk_bad"
}
# ---- SWAS-1335 A1 cells: PK (the public key, ledger path and root), CF (the one conf reader), BO (the branch-level ownership test) ----
_rd_pk1ok() { [ -n "$_pk_a" ] && [ "$_pk_a" = "$_pk_b" ] && [ "$_pk_p" = "$CE_HOME/.sparkwright/clones/$_pk_a/pushed" ]; }
_rd_cells_pk() {
  _rd_fx; _pk_sl=$CE_LEDGER; _pk_sv=$_vb_t
  CE_HOME=$_ce_d/home; CE_REPO_ROOT=''; CE_LEDGER=''
  _pk_a=$(contrib_clone_key "$_fx_t"); _pk_b=$(_rd_ckey "$_fx_t")
  _vb_t=$_ce_d/no-such-clone   # a stale _vb_t: contrib_ledger_path must use its argument
  _pk_p=$(contrib_ledger_path "$_fx_t")
  _vb_t=$_pk_sv; CE_LEDGER=$_pk_sl
  _rd_ck PK-1 "key [$_pk_a] vs _rd_ckey [$_pk_b], ledger path [$_pk_p]" _rd_pk1ok
  _pk_bad=''
  for _pk_u in https://github.com/o/r.git ssh://git@github.com/o/r.git git@github.com:o/r.git; do
    _pk_x=$(contrib_repo_root "$_pk_u"); _pk_y=$(_rd_repo_root "$_pk_u")
    if [ "$_pk_x" != "$_pk_y" ] || [ "$_pk_x" != "$CE_HOME/.sparkwright/repos/github.com/o/r" ]; then _pk_bad="$_pk_bad [$_pk_u: $_pk_x / $_pk_y]"; fi
  done
  _rd_ck PK-2 "the roots differ from _rd_repo_root or from <home>/.sparkwright/repos/github.com/o/r:$_pk_bad" _rd_eq "$_pk_bad" ''
}
_rd_cf_is() {   # <id> <CCF_GO> <CCF_REPLIES>: the reader has just run
  _rd_ck "$1" "read [$CCF_GO/$CCF_REPLIES], wanted $2/$3" _rd_eq "$CCF_GO/$CCF_REPLIES" "$2/$3"
}
_rd_cells_cf() {
  _g=$_ce_d/cf; rm -rf "$_g"; mkdir -p "$_g/r"
  printf 'replies: on\n' > "$_g/r/contrib.conf"
  contrib_conf_read "$_g/r"; _rd_cf_is CF-1 always off
  printf 'replies: off\r\n' > "$_g/r/contrib.conf"
  contrib_conf_read "$_g/r"; _cf_a="$CCF_GO/$CCF_REPLIES"
  contrib_ready_go_always "$_g/r"; _cf_rc=$?
  printf 'ready-go: always\r\n' > "$_g/r/contrib.conf"
  contrib_conf_read "$_g/r"
  _rd_ck CF-2 "CR file: [$_cf_a] ready-go rc $_cf_rc (wanted class/off and 1); always file: [$CCF_GO/$CCF_REPLIES] (wanted always/on)" _rd_cf2ok
  rm -f "$_g/r/contrib.conf"; printf 'replies: off\n' > "$_g/real.conf"; ln -s "$_g/real.conf" "$_g/r/contrib.conf"
  contrib_conf_read "$_g/r"; _rd_cf_is CF-3 always off
  rm -f "$_g/r/contrib.conf"; printf '# x\n' > "$_g/r/contrib.conf"; chmod 000 "$_g/r/contrib.conf"
  if [ -r "$_g/r/contrib.conf" ]; then rm -f "$_g/r/contrib.conf"; mkdir "$_g/r/contrib.conf"; fi   # a reader that ignores modes (root): a directory is the unreadable file
  contrib_conf_read "$_g/r"; _rd_cf_is CF-3b always off
  chmod 600 "$_g/r/contrib.conf" 2> /dev/null; rm -rf "$_g/r/contrib.conf"
  contrib_conf_read "$_g/r"; _rd_cf_is CF-4 class on
}
_rd_cf2ok() { [ "$_cf_a" = class/off ] && [ "$_cf_rc" = 1 ] && [ "$CCF_GO/$CCF_REPLIES" = always/on ]; }
_rd_bown() { contrib_branch_owned o/r 7 work > "$_ce_d/rd.out" 2> "$_ce_d/rd.err"; _bo_rc=$?; }
_rd_bo_is() { _rd_bown; _rd_ck "$1" "branch rc $_bo_rc, wanted $2" _rd_eq "$_bo_rc" "$2"; }   # <id> <rc>
_rd_bo1ok() { [ "$_bo_rc" = 0 ] && [ "$_bo_sha" = "$_fx_mb" ] && [ "$_bo_hrc" = 1 ]; }
_rd_cells_bo() {
  _rd_errf=$_ce_d/rd.err
  CR_GH_FN=_rd_gh
  _rd_fx; _rd_pr_def; CE_LEDGER=$_ce_d/led
  # BO-1: the ledger holds an older sha, then a newer one, neither the PR's head: branch rc 0 with the newest sha; head mode rc 1
  : > "$CE_LEDGER"; _rd_led confirmed "$(_rd_rid)" refs/heads/work 1111111111111111111111111111111111111111; _rd_led confirmed "$(_rd_rid)" refs/heads/work "$_fx_mb"
  _rd_bown; _bo_sha=$CPO_LEDGER_SHA; _rd_own; _bo_hrc=$_ro_rc
  _rd_ck BO-1 "branch rc $_bo_rc, CPO_LEDGER_SHA [$_bo_sha] (wanted rc 0 and $_fx_mb), head-mode rc $_bo_hrc (wanted 1)" _rd_bo1ok
  # BO-2: no confirmed line for the branch, or another remote id
  : > "$CE_LEDGER"; _rd_led confirmed "$(_rd_rid)" refs/heads/other "$_fx_mb"; _rd_bo_is BO-2 1
  : > "$CE_LEDGER"; _rd_led confirmed "$(printf 'x' | _rd_sha)" refs/heads/work "$_fx_mb"; _rd_bo_is BO-2b 1
  : > "$CE_LEDGER"; _rd_led pending "$(_rd_rid)" refs/heads/work "$_fx_mb"; _rd_bo_is BO-2c 1
  # BO-3: another author, a fork, another head repo
  _rd_led_ok
  _pj_au=bob; _rd_pr_write; _rd_bo_is BO-3 1
  _pj_au=alice; _pj_cross=true; _rd_pr_write; _rd_bo_is BO-3b 1
  _pj_cross=false; _pj_hr=other; _rd_pr_write; _rd_bo_is BO-3c 1
  _rd_pr_def
  # BO-4: the forge read fails, the account is unreadable, or _vb_t is unset
  _rd_bo_is BO-4a 0
  rm -f "$_ce_d/rd.pr.json"; _rd_bo_is BO-4 2
  _rd_pr_def; _rd_login=''; _rd_bo_is BO-4b 2
  _rd_login=alice; _bo_sv=$_vb_t; unset _vb_t; _rd_bo_is BO-4c 2
  _vb_t=$_bo_sv
}
_rd_note() {   # <gate> <scope> <approved-sha> <class> <go-by>: one record body
  printf 'record: promotion GO (approve->execute->log)\napproved-sha: %s\napproved-tree: t\napproved-by: x [self-asserted]\ngo-by: %s [self-asserted]\ngate: %s\nrung: integration\nchange-class: %s\nkit-row: (none)\nscope: %s\napproval-token: "go"\nbasis: (none recorded)\nrecorded-at: 2026-12-12T00:00:00Z\n' "$3" "$5" "$1" "$4" "$2"
}
_rd_note_put() { git -C "$_fx_t" notes --ref=refs/notes/promotions add -f -F "$1" "$_fx_h" > /dev/null 2>&1; }
_rd_rec() { contrib_ready_record "$_fx_t" "$1" "$2" "$3" > "$_ce_d/rd.out" 2> /dev/null; _rc_rc=$?; }
_rd_cells_rec() {
  _rd_fx; _ab=$(printf '%s' "$_fx_h" | cut -c1-10)
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15a "no note: rc $_rc_rc, wanted 1" _rd_eq "$_rc_rc" 1
  _rd_note ready PR-7 "$_fx_h" ordinary alice > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15b "one match: rc $_rc_rc, wanted 0" _rd_eq "$_rc_rc" 0
  _rd_ck RD-15b2 "go-by line is [$(cat "$_ce_d/rd.out")]" _rd_eq "$(cat "$_ce_d/rd.out")" 'alice [self-asserted]'
  _rd_note ready PR-7 "$_ab" ordinary alice > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15c "an abbreviated approved-sha: rc $_rc_rc, wanted 0" _rd_eq "$_rc_rc" 0
  { _rd_note ready PR-7 "$_fx_h" ordinary alice; printf '\n'; _rd_note ready PR-7 "$_ab" ordinary bob; } > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15d "two matches: rc $_rc_rc, wanted 2" _rd_eq "$_rc_rc" 2
  _rd_note ready PR-7 "$_fx_h" sensitive alice > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15e "a class that differs: rc $_rc_rc, wanted 3" _rd_eq "$_rc_rc" 3
  _rd_note ready PR-8 "$_fx_h" ordinary alice > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15f "another PR's scope: rc $_rc_rc, wanted 1" _rd_eq "$_rc_rc" 1
  _rd_note design PR-7 "$_fx_h" ordinary alice > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15g "another gate: rc $_rc_rc, wanted 1" _rd_eq "$_rc_rc" 1
  # RD-15h (E13 R-6): one record of the asked class and one of another class are two records: rc 2, never the single match
  { _rd_note ready PR-7 "$_fx_h" ordinary alice; printf '\n'; _rd_note ready PR-7 "$_ab" sensitive bob; } > "$_ce_d/n1"; _rd_note_put "$_ce_d/n1"
  _rd_rec 7 "$_fx_h" ordinary; _rd_ck RD-15h "two records of two classes: rc $_rc_rc, wanted 2" _rd_eq "$_rc_rc" 2
}
_rd_cells_real() {   # RD-16: the real `record --gate ready --no-push` in a contributor fixture; a skip is a FAIL
  _r=$_ce_d/rd16; rm -rf "$_r"; mkdir -p "$_r/scripts" "$_r/home" "$_r/repo"
  if [ ! -r "$CR_DIR/promotion-verify.sh" ] || [ ! -r "$CR_DIR/kit-mode-lib.sh" ]; then _rd_t RD-16 1 "promotion-verify.sh or kit-mode-lib.sh not found beside this script (a skip is a FAIL)"; return 0; fi
  cp "$CR_DIR/promotion-verify.sh" "$_r/scripts/promotion-verify.sh"
  _ce_kmload
  kit_mode_stub_lib "$CR_DIR/kit-mode-lib.sh" "$_r/scripts/kit-mode-lib.sh" contributor-definite > /dev/null 2>&1 || { _rd_t RD-16 1 "kit_mode_stub_lib failed (a skip is a FAIL)"; return 0; }
  git init -q "$_r/repo" && git -C "$_r/repo" config user.email t@example.invalid && git -C "$_r/repo" config user.name t && git -C "$_r/repo" config commit.gpgsign false
  git -C "$_r/repo" remote add origin https://github.com/o/r.git
  git -C "$_r/repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main   # the remote's recorded default branch: without it pv_cm_mode reads "not contributor"
  _rd_errf=$_r/rec.out
  printf 'a\n' > "$_r/repo/a.txt"; git -C "$_r/repo" add a.txt; git -C "$_r/repo" commit -q -m c1
  _r_sha=$(git -C "$_r/repo" rev-parse HEAD)
  printf 'go\n' > "$_r/tok"
  ( cd "$_r/repo" && HOME=$_r/home sh ../scripts/promotion-verify.sh record --gate ready --rung integration --class ordinary --approved-sha "$_r_sha" --approved-by x --go-by alice --scope PR-7 --token-file "$_r/tok" --no-push ) > "$_r/rec.out" 2>&1
  _r_rc=$?
  _rd_t RD-16 "$_r_rc" "the real record exited $_r_rc: $(head -c 300 "$_r/rec.out" | tr '\n' ' ')"
  [ "$_r_rc" -eq 0 ] || return 0
  contrib_ready_record "$_r/repo" 7 "$_r_sha" ordinary > "$_r/g.out" 2> /dev/null; _r_g=$?
  _rd_t RD-16g "$_r_g" "contrib_ready_record read rc $_r_g on the real note"
  _rd_ck RD-16h "go-by [$(cat "$_r/g.out")]" _rd_eq "$(cat "$_r/g.out")" 'alice [self-asserted]'
  contrib_ready_record "$_r/repo" 7 "$_r_sha" sensitive > /dev/null 2>&1; _rd_ck RD-16i "a differing class on the real note" _rd_eq "$?" 3
}

# ---- the facts cells ----
_rd_now() { printf '1796724000\n'; }
_rd_gstub() {   # a gate stub: logs its argv; _rd_g_* choose the answers
  printf '%s\n' "$*" >> "$_ce_d/rd.gate.log"
  case $1 in
    promotion-readiness)
      _gs_tr=''; _gs_p=''
      for _gs_a in "$@"; do if [ "$_gs_p" = --trunk ]; then _gs_tr=$_gs_a; fi; _gs_p=$_gs_a; done
      case $_gs_tr in
        dev) [ "$_rd_g_cls_fail_b" = 1 ] && return 2; printf '%s\n' "$_rd_g_cls_b" ;;
        *) [ "$_rd_g_cls_fail_d" = 1 ] && return 2; printf '%s\n' "$_rd_g_cls_d" ;;
      esac
      return 0 ;;
    loop-state)
      if [ "$_rd_g_move" = 1 ]; then git -C "$_fx_t" commit -q --allow-empty -m moved; fi
      if [ "${_rd_g_tipmove-}" = 1 ]; then git -C "$_fx_t" update-ref refs/remotes/origin/dev "$_fx_h"; fi
      if [ "${_rd_g_tipmove-}" = 2 ]; then git -C "$_fx_t" update-ref refs/remotes/origin/main "$_fx_h"; fi
      [ "$_rd_g_notrun" -gt 0 ] && { _gs_i=0; while [ "$_gs_i" -lt "$_rd_g_notrun" ]; do printf 'leg %s: not run (x)\n' "$_gs_i"; _gs_i=$((_gs_i + 1)); done; }
      return "$_rd_g_ls" ;;
    review-lane) return "$_rd_g_rl" ;;
    ceremony-binding) return "$_rd_g_cb" ;;
  esac
  return 2
}
_rd_scan_stub() { printf '%s\n%s\n' "$_rd_scan_tok" "$_rd_scan_allow"; return "$_rd_scan_rc"; }
_rd_ci_stub() { printf 'run green x ci\n%s\n' "$_rd_ci_v"; return "$_rd_ci_rc"; }
_rd_forge_ok() {
  printf '{"commit":{"sha":"%s"}}\n' "$_fx_mb" > "$_ce_d/rd.br.main"
  printf '{"commit":{"sha":"%s"}}\n' "$_fx_mb" > "$_ce_d/rd.br.dev"
  printf '{"default_branch":"main"}\n' > "$_ce_d/rd.repo.json"
}
_rd_fdef() {
  _rd_fx || return 1
  rm -f "$_ce_d"/rd.br.* "$_ce_d/rd.repo.json" "$_ce_d/rd.gate.log" "$_ce_d/rd.gh.log"
  : > "$_ce_d/rd.gate.log"
  _rd_forge_ok
  _rd_g_cls_b=ordinary; _rd_g_cls_d=ordinary; _rd_g_cls_fail_b=0; _rd_g_cls_fail_d=0
  _rd_g_ls=0; _rd_g_rl=0; _rd_g_cb=0; _rd_g_notrun=0; _rd_g_move=0; _rd_g_tipmove=0
  _rd_scan_tok=clean; _rd_scan_allow=''; _rd_scan_rc=0
  _rd_ci_v=green; _rd_ci_rc=0; _rb=dev
  CR_GH_FN=_rd_gh; CR_GATE_FN=_rd_gstub; CR_SCAN_FN=_rd_scan_stub; CR_CI_FN=_rd_ci_stub; CR_NOW_FN=_rd_now
  CE_LEDGER=$_ce_d/led
}
_rd_frun() { : > "$_ce_d/rd.gate.log"; contrib_ready_facts "$_fx_t" o/r 7 "$_fx_h" "$_rb" work > /dev/null 2> "$_ce_d/rd.err"; _rf_rc=$?; }
_rd_cells_facts() {
  _rd_fdef
  _rd_frun
  _rd_ck RD-10a "gathered rc $_rf_rc [$CRF_WHY] tokens $CRF_LS $CRF_RL $CRF_CB" _rd_eq "$_rf_rc/$CRF_LS/$CRF_RL/$CRF_CB" '0/pass:0:0/pass:0:0/pass:0:0'
  _rd_g_rl=3; _rd_frun
  _rd_ck RD-10b "a failing review-lane: rc $_rf_rc, token $CRF_RL" _rd_eq "$_rf_rc/$CRF_RL" '0/fail:3'
  _rd_g_rl=0; _rd_g_notrun=2; _rd_frun
  _rd_ck RD-10c "not-run legs: $CRF_LS" _rd_eq "$CRF_LS" 'pass:0:2'
  _rd_g_notrun=0; _rd_frun
  _rd_ck RD-10d "the ceremony-binding argv carries --scope or --head" _rd_fnot "$_ce_d/rd.gate.log" 'ceremony-binding --target '"$_fx_t"' --trunk dev --'
  _rd_ck RD-10e "the loop-state argv is not P7's" _rd_fhas "$_ce_d/rd.gate.log" "loop-state --target $_fx_t --trunk dev --head $_fx_h"
  _rd_ck RD-10f "the class argv is not P7's" _rd_fhas "$_ce_d/rd.gate.log" "promotion-readiness --class --target $_fx_t --trunk dev --mode contributor --remote origin --changed "
  _rd_g_move=1; _rd_frun; _rd_g_move=0
  _rd_ck RD-F2 "a moved head: rc $_rf_rc" _rd_eq "$_rf_rc" 2
  # scan facts (stubbed scan)
  _rd_fdef; _rd_frun
  _rd_ck RD-11 "clean scan: $CRF_SCAN" _rd_eq "$CRF_SCAN" clean
  _rd_scan_tok=findings:2; _rd_scan_allow=1; _rd_frun
  _rd_ck RD-12 "findings are a fact, not a refusal: rc $_rf_rc $CRF_SCAN/$CRF_ALLOW" _rd_eq "$_rf_rc/$CRF_SCAN/$CRF_ALLOW" '0/findings:2/1'
  _rd_scan_rc=3; _rd_frun
  _rd_ck RD-12b "a scan error: $CRF_SCAN" _rd_eq "$CRF_SCAN" 'notrun:scan error rc 3'
  _rd_scan_rc=0; _rd_scan_tok='notrun:gitleaks version'; _rd_frun
  _rd_ck RD-12c "a not-run scan: rc $_rf_rc $CRF_SCAN" _rd_eq "$_rf_rc/$CRF_SCAN" '0/notrun:gitleaks version'
  _rd_cells_facts_ci
  _rd_cells_facts_class
  _rd_cells_facts_forge
  _rd_cells_facts_s
}
_rd_ci_is() { _rd_ci_v=$2; _rd_frun; _rd_ck "$1" "CI [$CRF_CI] names [$CRF_CI_NAMES], wanted $3" _rd_eq "$CRF_CI/$CRF_CI_NAMES" "$3"; }
_rd_cells_facts_ci() {
  _rd_fdef
  _rd_ci_is RD-13a green green/
  _rd_ci_is RD-13b 'notrun lint' 'notrun/lint'
  _rd_ci_is RD-13c 'refuse build test' 'refuse/build test'
  _rd_ci_is RD-13d 'pending' 'pending/'
  _rd_ci_is RD-13e 'none 2026-12-12T00:00:00Z' 'nocheck/'
  _rd_ci_is RD-13f 'unknown read-failed' 'unknown/'
}
_rd_cells_facts_class() {
  _rd_fdef
  _rd_g_cls_b=ordinary; _rd_g_cls_d=sensitive; _rd_frun
  _rd_ck RD-RT "the default branch reads higher: $CRF_CLASS ($CRF_CLASS_BASE/$CRF_CLASS_DEF)" _rd_eq "$CRF_CLASS/$CRF_CLASS_BASE/$CRF_CLASS_DEF" 'sensitive/ordinary/sensitive'
  _rd_g_cls_b=control-plane; _rd_g_cls_d=ordinary; _rd_frun
  _rd_ck RD-RTb "the base reads higher: $CRF_CLASS" _rd_eq "$CRF_CLASS" control-plane
  _rd_g_cls_fail_d=1; _rd_frun; _rd_g_cls_fail_d=0
  _rd_ck RD-RTc "one reading failing: rc $_rf_rc" _rd_eq "$_rf_rc" 2
}
_rd_f1() {   # <id>: a refusal with no gate run
  _rd_frun
  _rd_ck "$1" "rc $_rf_rc, why [$CRF_WHY], gate log not empty or the message is wrong" _rd_f1ok
}
_rd_f1ok() { [ "$_rf_rc" -eq 2 ] && [ ! -s "$_ce_d/rd.gate.log" ] && case $CRF_WHY in *"is not the forge's; fetch, then rerun"*) true ;; *) false ;; esac; }
_rd_cells_facts_forge() {
  _rd_fdef
  printf '{"commit":{"sha":"%s"}}\n' "$_fx_h" > "$_ce_d/rd.br.dev"; _rd_f1 RD-F1a
  _rd_forge_ok; printf '{"default_branch":"trunk"}\n' > "$_ce_d/rd.repo.json"; _rd_f1 RD-F1b
  _rd_forge_ok; printf '{"commit":{"sha":"%s"}}\n' "$_fx_h" > "$_ce_d/rd.br.main"; _rd_f1 RD-F1c
  _rd_forge_ok; rm -f "$_ce_d/rd.br.dev"; _rd_f1 RD-F1d
  _rd_forge_ok; git -C "$_fx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/dev; _rd_f1 RD-F1e
  git -C "$_fx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  # the empty range: the clone's head is the base commit
  _rd_fdef; git -C "$_fx_t" checkout -q --detach "$_fx_mb"; _fx_h=$_fx_mb
  : > "$_ce_d/rd.gate.log"; contrib_ready_facts "$_fx_t" o/r 7 "$_fx_h" dev work > /dev/null 2>&1; _rf_rc=$?
  _rd_ck RD-F1f "an empty range: rc $_rf_rc, gates run: $(wc -l < "$_ce_d/rd.gate.log")" _rd_eq "$_rf_rc/$(wc -c < "$_ce_d/rd.gate.log" | tr -d ' ')" 2/0
  # RD-F5: a bidi base name never reaches CRF_WHY raw
  _rd_fdef; _bd=$(printf 'ma\342\200\256in')
  : > "$_ce_d/rd.gate.log"; contrib_ready_facts "$_fx_t" o/r 7 "$_fx_h" "$_bd" work > /dev/null 2>&1; _rf_rc=$?
  _rd_ck RD-F5 "rc $_rf_rc, the bidi code point reached CRF_WHY [$CRF_WHY]" _rd_f5ok
}
# E13: S-1 (a grafts file refuses before any forge read or gate) and S-2 (a base or default tip that moves during the gates refuses)
_rd_s1ok() { [ "$_rf_rc" -eq 2 ] && [ ! -s "$_ce_d/rd.gate.log" ] && [ ! -s "$_ce_d/rd.gh.log" ] && _rd_has "$CRF_WHY" 'grafts file'; }
_rd_s2ok() { [ "$_rf_rc" -eq 2 ] && _rd_has "$CRF_WHY" 'moved during the run'; }
_rd_cells_facts_s() {
  _rd_fdef
  printf '%s %s\n' "$_fx_h" "$_fx_mb" > "$_fx_t/.git/info/grafts"
  _rd_frun
  _rd_ck RD-S1a "rc $_rf_rc, why [$CRF_WHY]: a grafts file did not refuse before a forge read or a gate" _rd_s1ok
  rm -f "$_fx_t/.git/info/grafts"
  _rd_fdef; _rd_g_tipmove=1; _rd_frun; _rd_g_tipmove=0
  _rd_ck RD-S2a "the base tip moved during the gates: rc $_rf_rc, why [$CRF_WHY]" _rd_s2ok
  _rd_fdef; _rd_g_tipmove=2; _rd_frun; _rd_g_tipmove=0
  _rd_ck RD-S2b "the default branch tip moved during the gates: rc $_rf_rc, why [$CRF_WHY]" _rd_s2ok
}
_rd_f5ok() { [ "$_rf_rc" -eq 2 ] && [ -n "$CRF_WHY" ] && [ "$(printf '%s' "$CRF_WHY" | LC_ALL=C grep -c "$(printf '\342\200\256')")" = 0 ]; }

# ---- the compose cells ----
_rd_cells_comp() {
  _rd_fdef; _rd_g_cls_b=ordinary; _rd_g_cls_d=ordinary; _rd_frun
  contrib_block_compose ready 'not required (ordinary)' "$_ce_d/cp1"; _rc1=$?
  _rd_ck CP-0 "compose rc $_rc1 (facts rc $_rf_rc [$CRF_WHY])" _rd_eq "$_rc1" 0
  _rd_ck CP-a "a class readings line with equal readings" _rd_fnot "$_ce_d/cp1" 'class readings:'
  _rd_ck CP-b "the sign-off line is not right after workflow files" _rd_cp_sign "$_ce_d/cp1"
  contrib_block_compose 'written by ready' 'not required (ordinary)' "$_ce_d/cp2"
  _rd_ck CP-c "a second compose is not byte-identical" cmp -s "$_ce_d/cp1" "$_ce_d/cp2"
  contrib_block_compose draft nonedraft "$_ce_d/cp3"; _rd_ck CP-d "a P7 token pair was refused" _rd_eq "$?" 0
  contrib_block_compose ready bogus "$_ce_d/cp4"; _rd_ck CP-e "a bad go token was accepted" _rd_eq "$?" 2
  _rd_g_cls_d=sensitive; _rd_frun
  contrib_block_compose ready "on:$_fx_h" "$_ce_d/cp5"
  _rd_ck CP-f "no class readings line when the readings differ" _rd_fhas "$_ce_d/cp5" '    class readings: base ordinary, default branch sensitive'
  _rd_ck CP-g "the sign-off line has no GO sha" _rd_fhas "$_ce_d/cp5" "    sign-off: the person's ready GO on $(printf '%s' "$_fx_h" | cut -c1-12)"
}
_rd_cp_sign() { grep -B1 '^    sign-off: ' "$1" | head -1 | grep -q '^    workflow files: '; }
_rd_pre() { _ce_gl_init; contrib_harden; _ce_hd_pre=1; }   # what the real verb does first: the gitleaks stub is resolved and admitted, as in P7's own run
# shellcheck disable=SC2154 # the _vx_* fixture variables are set by P7's _kx_start and _kx_go (contrib-evidence.sh)
_rd_cp_one() {   # <id> <main|dev>: the facts at P7's fixture, composed as a draft copy, put in the fake PR body, and read by P7's own --check path (_kx_go)
  _kx_start ordinary
  git -C "$_vx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  _cp_b=main
  if [ "$2" = dev ]; then
    git -C "$_vx_t" update-ref refs/remotes/origin/dev "$_vx_mb"
    _vx_base=dev; _vx_cdev=ordinary; _vx_class=sensitive; _cp_b=dev
  fi
  _cp_tip=$(git -C "$_vx_t" rev-parse refs/remotes/origin/main)
  rm -f "$_ce_d"/rd.br.*
  printf '{"commit":{"sha":"%s"}}\n' "$_cp_tip" > "$_ce_d/rd.br.main"
  printf '{"commit":{"sha":"%s"}}\n' "$_vx_mb" > "$_ce_d/rd.br.dev"
  printf '{"default_branch":"main"}\n' > "$_ce_d/rd.repo.json"
  CR_GH_FN=_rd_gh; CR_GATE_FN=_cx_gate; CR_SCAN_FN=contrib_scan; CR_CI_FN=contrib_ci_state; CR_NOW_FN=_ce_ci_now
  # the facts and the compose run hardened, in a subshell, as the verb runs them: unhardened, CE_GITLEAKS is empty and the block would say "not run (gitleaks missing)"
  ( cd "$_vx_t" && _rd_pre && { contrib_ready_facts "$_vx_t" o/r 7 "$_vx_h" "$_cp_b" work || { printf 'facts: %s\n' "$CRF_WHY" >&2; exit 2; }; } && contrib_block_compose draft nonedraft "$_ce_d/kx.body" ) > /dev/null 2> "$_ce_d/cx.err"
  _cp_rc=$?
  _kx_go
  _rd_ck "$1" "facts and compose rc $_cp_rc [$(head -n 2 "$_ce_d/cx.err" | tr '\n' ' ')], check rc $_vx_rc said [$(head -n 2 "$_ce_d/cx.out" | tr '\n' ' ')]" _kx_ans 0 matches
}
_rd_cells_cp() {   # CP-1, CP-2: P7's real contrib_check_block reads the composed block as `matches` (CP-2: with a class readings line)
  _rd_errf=$_ce_d/cx.err
  _cx_setup
  _rd_cp_one CP-1 main
  _rd_cp_one CP-2 dev
  _cx_teardown
}
_rd_cells_sm() {
  _sm=$(CR_GH_FN=evil CR_GATE_FN=evil CR_NOW_FN=evil sh -c '. "$1"; . "$2"; printf "%s/%s/%s" "$CR_GH_FN" "$CR_GATE_FN" "$CR_NOW_FN"' sh "$CR_DIR/contrib-evidence.sh" "$CR_SELF" 2> /dev/null)
  _rd_ck SM-1 "an environment variable reached a seam: [$_sm]" _rd_eq "$_sm" 'gh/_ce_gate_real/_ce_now'
}
# ---- the verb cells (C1): the mode, forge, PR and head checks (vm), the gate, scan and CI checks (vp), the GO check (vg) ----
# Through the stubs: the forge is _rd_gh, the gates _rd_gstub, the scan and CI stubs of the facts cells, the mode KIT_MODE_FN=_rd_km. The verb's own output files are vm.*.
_rd_km() { printf '%s\n' "$_rd_km_ans"; }
_rd_vdef() {   # a Draft PR of the account's own at the clone's head, the ledger and the remote tip agreeing, every gate, the scan and CI passing, an ordinary class, no contrib.conf
  _rd_fdef || return 1
  _rd_pr_def; _pj_dr=true; _rd_pr_write
  _rd_led_ok
  printf '{"commit":{"sha":"%s"}}\n' "$_fx_h" > "$_ce_d/rd.br.work"
  CE_REPO_ROOT=$_ce_d/vm.root; rm -rf "$CE_REPO_ROOT"; mkdir -p "$CE_REPO_ROOT"
  _ce_kmload > /dev/null 2>&1 || return 1   # load kit-mode-lib.sh first: its top level sets KIT_MODE_FN=kit_mode and would clobber the stub on a first load inside the verb (RD-11rc under --scan-selftest)
  _rd_km_ans='contributor definite'; KIT_MODE_FN=_rd_km
  _ce_hd_t=$(cd "$_fx_t" && pwd -P)
  # the stateful forge: a PR body with no kit block, no mark yet, no read counted, no hook, no failure asked for
  rm -f "$_ce_d"/pr.* "$_ce_d/rd.draft" "$_ce_d/rd.nview" "$_ce_d/rd.mark.fail" "$_ce_d/rd.undo.fail"
  printf 'intro\n\ntail\n' > "$_ce_d/pr.body"
  : > "$_ce_d/pr.edits"
  _rd_vhook=''; _ce_pr_hook=''
}
# _rd_vsync: after the fixture clone gained a commit, point the PR, the ledger and the remote tip at the new head.
_rd_vsync() {
  _rd_pr_def; _pj_dr=true; _rd_pr_write
  _rd_led_ok
  printf '{"commit":{"sha":"%s"}}\n' "$_fx_h" > "$_ce_d/rd.br.work"
}
_rd_vend() { KIT_MODE_FN=kit_mode; CE_REPO_ROOT=''; _rd_vhook=''; _ce_pr_hook=''; }
_rd_vrun() { contrib_ready_verb 7 > "$_ce_d/vm.out" 2> "$_ce_d/vm.err" < /dev/null; _vr_rc=$?; }
_rd_vref() { [ "$_vr_rc" = "$1" ] && _rd_fhas "$_ce_d/vm.err" "$2" && _rd_vnowrite; }   # <rc> <stderr fragment>: refused there, and the acts were not reached (no write, no mark)
_rd_vreach() { [ "$_vr_rc" = 0 ] && _rd_fhas "$_ce_d/vm.out" 'is marked ready'; }
_rd_vis() { _rd_vrun; _rd_ck "$1" "rc $_vr_rc, wanted $2 and [$3]; stderr [$(head -c 160 "$_ce_d/vm.err" | tr '\n' ' ')]" _rd_vref "$2" "$3"; }   # <id> <rc> <fragment>
_rd_vgo() { _rd_vrun; _rd_ck "$1" "rc $_vr_rc, the checks did not all pass; stderr [$(head -c 160 "$_ce_d/vm.err" | tr '\n' ' ')]" _rd_vreach; }
_rd_vnowrite() { _rd_fnot "$_ce_d/rd.gh.log" 'pr ready' && _rd_fnot "$_ce_d/rd.gh.log" 'pr edit'; }
_rd_argref() { [ "$1" = 2 ] && _rd_fhas "$_ce_d/vm.err" 'usage:'; }
_rd_arg_no() { _an_id=$1; shift; _rd_args "$@" > /dev/null 2> "$_ce_d/vm.err"; _an_rc=$?; _rd_ck "$_an_id" "rc $_an_rc, wanted 2 and the usage line" _rd_argref "$_an_rc"; }
_rd_cells_vm() {
  _rd_errf=$_ce_d/vm.err
  _rd_vdef; _rd_km_ans=adopted; _rd_vis RD-1 2 "the team's own flow marks ready"
  _rd_ck RD-1b "the pointer to the kit's form is missing" _rd_fhas "$_ce_d/vm.err" 'sparkwright ready <PR> --head <sha>'
  _rd_ck RD-1c "a forge call was made after an adopted answer" _rd_empty "$_ce_d/rd.gh.log"
  _rd_vdef; _rd_km_ans='contributor unverified fetch'; _rd_vis RD-2 2 'mode unverified; rerun when the remote answers'
  _vm_i=0
  for _vm_a in local own '' 'contributor unverified' bogus; do
    _vm_i=$((_vm_i + 1))
    _rd_vdef; _rd_km_ans=$_vm_a; _rd_vis "RD-2b.$_vm_i" 2 'not a contributor clone'
  done
  _rd_vdef; git -C "$_fx_t" remote remove origin; _rd_vis RD-2c 2 'not a contributor clone'
  _rd_vdef; git -C "$_fx_t" remote set-url origin https://gitlab.com/o/r.git; _rd_vis RD-3 2 'this forge is not supported yet'
  _rd_ck RD-3c "a forge call was made for a host that is not supported" _rd_empty "$_ce_d/rd.gh.log"
  _rd_vdef; git -C "$_fx_t" remote set-url origin https://ghe.example.com/o/r.git; _rd_vis RD-3b 2 'this forge is not supported yet'
  # RD-E9 (E9): kit_mode says adopted while kit_mode_local would say contributor: refused; the local reading is never asked
  _rd_vdef; _rd_km_ans=adopted
  kit_mode_local() { printf 'contributor definite\n'; }
  _rd_vis RD-E9 2 "the team's own flow marks ready"
  unset -f kit_mode_local
  # RD-R3 (E13 R-3): no git on PATH is a refusal of its own, before the mode is read
  _rd_vdef; _rv3_p=$PATH
  # shellcheck disable=SC2123 # PATH is emptied on purpose: RD-R3 proves the git-on-PATH refusal
  PATH=$_ce_d/rd.nopath
  _rd_vrun; PATH=$_rv3_p
  _rd_ck RD-R3 "rc $_vr_rc, stderr [$(head -c 160 "$_ce_d/vm.err" | tr '\n' ' ')]" _rd_vref 2 'git is not on PATH'
  _rd_cells_vm_args
  _rd_cells_vm_pr
  _rd_vend
}
_rd_cells_vm_args() {
  _rd_args 12 > /dev/null 2>&1; _rd_ck RD-24 "a plain number was refused or _rv_n is [$_rv_n]" _rd_eq "$?/$_rv_n" 0/12
  _rd_arg_no RD-24a ''
  _rd_arg_no RD-24b 0
  _rd_arg_no RD-24c 012
  _rd_arg_no RD-24d 12 --x
  _rd_arg_no RD-24e 7 8
  _rd_arg_no RD-24f --x
  _rd_arg_no RD-24g 7x
  _rd_arg_no RD-24h
}
_rd_cells_vm_pr() {
  _rd_vdef; _pj_dr=false; _rd_pr_write; _rd_vis RD-8 4 'not a Draft'
  _rd_ck RD-8w "a write or a mark was made for a PR that is not a Draft" _rd_vnowrite
  _rd_ck RD-8g "a gate ran for a PR that is not a Draft" _rd_empty "$_ce_d/rd.gate.log"
  _rd_vdef; _pj_st=CLOSED; _rd_pr_write; _rd_vis RD-8b 2 'the PR is closed'
  _rd_vdef; _pj_st=MERGED; _rd_pr_write; _rd_vis RD-8m 2 'the PR is merged'
  _rd_vdef; git -C "$_fx_t" commit -q --allow-empty -m extra; _rd_vis RD-9 2 "the clone is not at the PR's head"
  _rd_vdef; printf '{"commit":{"sha":"%s"}}\n' "$_fx_mb" > "$_ce_d/rd.br.work"; _rd_vis RD-9b 2 "the remote branch is not at the PR's head"
  _rd_vdef; rm -f "$_ce_d/rd.br.work"; _rd_vis RD-9d 2 'cannot read the remote branch'
  _rd_vdef; git -C "$_fx_t" checkout -q --detach; _rd_vis RD-9e 2 'detached head'
}
_rd_gate_head() { grep '^loop-state ' "$_ce_d/rd.gate.log" | grep -qF -e "--head $_fx_h" && grep '^review-lane ' "$_ce_d/rd.gate.log" | grep -qF -e "--head $_fx_h"; }
_rd_cells_vp() {
  _rd_errf=$_ce_d/vm.err
  _rd_vdef; _rd_vgo RD-V0
  _rd_ck RD-9c "a gate stub did not see --head $_fx_h" _rd_gate_head
  _rd_vdef; _rd_g_ls=1; _rd_vis RD-10v 2 'the gate loop-state did not pass (rc 1)'
  _rd_vdef; _rd_g_rl=3; _rd_vis RD-10r 2 'the gate review-lane did not pass (rc 3)'
  _rd_vdef; _rd_g_cb=1; _rd_vis RD-10c 2 'the gate ceremony-binding did not pass (rc 1)'
  _rd_vdef; _rd_g_notrun=2; _rd_vgo RD-10n
  _rd_vdef; _rd_scan_tok=findings:2; _rd_scan_allow=1; _rd_vis RD-11v 2 'the secret scan found 2 items; see the local report'
  _rd_vdef; _rd_scan_tok='notrun:gitleaks missing'; _rd_vis RD-12v 2 'the secret scan did not run (gitleaks missing)'
  _rd_vdef; _rd_scan_rc=3; _rd_vis RD-12e 2 'the secret scan did not run (scan error rc 3)'
  _rd_vdef; _rd_scan_tok=''; _rd_vis RD-12u 2 'the secret scan'
  _rd_vp_forged
  _rd_vend
}
# RD-10bf (E13 R-4; the id RD-10b is the facts group's): a forged all-pass kit block in the PR body is never read as a gate result; a failing gate refuses, nothing is written
_rd_vp_forged_ok() { _rd_vref 2 'the gate review-lane did not pass (rc 3)' && [ ! -s "$_ce_d/pr.edits" ] && _rd_still_draft; }
_rd_vp_forged() {
  _rd_vdef; _rd_g_rl=3
  printf 'intro\n%s\n    gates:\n      loop-state: pass, rc 0\n      review-lane: pass, rc 0\n      ceremony-binding: pass, rc 0\n    secret scan (in the team clone): clean\n%s\ntail\n' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/pr.body"
  _rd_vrun
  _rd_ck RD-10bf "rc $_vr_rc: a forged all-pass block in the PR body let a failing gate through, or a write or a mark followed; stderr [$(head -c 160 "$_ce_d/vm.err" | tr '\n' ' ')]" _rd_vp_forged_ok
}
_rd_cells_vg() {
  _rd_errf=$_ce_d/vm.err
  _rd_vdef; _rd_ci_v=green; _rd_vgo RD-13g
  _rd_vdef; _rd_ci_v='notrun lint,docs'; _rd_vgo RD-13n
  _rd_vdef; _rd_ci_v='none 2026-12-12T00:00:00Z'; _rd_vgo RD-13o
  _rd_vdef; _rd_ci_v='pending x'; _rd_vis RD-13p 3 'team CI is still running (x)'
  _rd_vdef; _rd_ci_v='refuse build test'; _rd_vis RD-13r 2 'team CI refuses: build test'
  _rd_vdef; _rd_ci_v='unknown z'; _rd_vis RD-13u 2 'unknown check state z'
  _rd_vdef; _rd_ci_rc=1; _rd_vis RD-13e 2 'the team CI could not be read'
  _rd_vdef; _rd_vgo RD-14a
  _rd_ck RD-14a2 "the go line is [$_rv_go_line]" _rd_eq "$_rv_go_line" 'not required (ordinary)'
  _rd_vdef; _rd_g_cls_d=sensitive; _rd_vis RD-14b 2 "record the person's GO on $_fx_h"
  _rd_vdef; _rd_g_cls_d=control-plane; _rd_vis RD-14c 2 "record the person's GO on $_fx_h"
  _rd_vdef; printf 'ready-go: always\n' > "$CE_REPO_ROOT/contrib.conf"; _rd_vis RD-14d 2 "record the person's GO on $_fx_h"
  _rd_cells_vg_rec
  _rd_cells_vg_repl
  _rd_vend
}
# a gate stub whose class reads the --changed list: any path under scripts/ is control-plane
_rd_gstub_cls() {
  if [ "$1" != promotion-readiness ]; then _rd_gstub "$@"; return $?; fi
  printf '%s\n' "$*" >> "$_ce_d/rd.gate.log"
  _rcs_f=''; _rcs_p=''
  for _rcs_a in "$@"; do if [ "$_rcs_p" = --changed ]; then _rcs_f=$_rcs_a; fi; _rcs_p=$_rcs_a; done
  if grep -q '^scripts/' "$_rcs_f" 2> /dev/null; then printf 'control-plane\n'; else printf 'ordinary\n'; fi
  return 0
}
# RD-S1b (E13 S-1): a replace ref planted on the head (a commit with the base tree) must not lower the class. RD-S1c is the control: with replacement honoured (this
#   unhardened shell) the class does read ordinary, so RD-S1b is not vacuous. RD-S1b runs the whole verb hardened, as the real entry does (GIT_NO_REPLACE_OBJECTS).
_rd_cells_vg_repl() {
  _rd_vdef
  mkdir -p "$_fx_t/scripts"; printf 'x\n' > "$_fx_t/scripts/s.sh"
  git -C "$_fx_t" add scripts/s.sh
  git -C "$_fx_t" commit -q -m cp || { _rd_t RD-S1b 1 "the fixture commit failed"; return 0; }
  _fx_h=$(git -C "$_fx_t" rev-parse HEAD)
  _rpl_t=$(git -C "$_fx_t" rev-parse "$_fx_mb^{tree}")
  _rpl_c=$(git -C "$_fx_t" commit-tree -p "$_fx_mb" -m fake "$_rpl_t")
  git -C "$_fx_t" update-ref "refs/replace/$_fx_h" "$_rpl_c"
  _rd_vsync
  CR_GATE_FN=_rd_gstub_cls
  _rd_frun
  _rd_ck RD-S1c "the control: facts rc $_rf_rc, class [$CRF_CLASS]; unhardened git did not honour the replace ref, so RD-S1b proves nothing" _rd_eq "$_rf_rc/$CRF_CLASS" 0/ordinary
  rm -f "$_ce_d/vm.err" "$_ce_d/vm.out" "$_ce_d/rd.s1rc"
  ( cd "$_fx_t" && _rd_pre && { contrib_ready_verb 7 > "$_ce_d/vm.out" 2> "$_ce_d/vm.err" < /dev/null; printf '%s\n' "$?" > "$_ce_d/rd.s1rc"; } )
  _vr_rc=$(cat "$_ce_d/rd.s1rc" 2> /dev/null)
  _rd_ck RD-S1b "rc [$_vr_rc]: a replace ref lowered the class, or the GO was not asked for; stderr [$(head -c 160 "$_ce_d/vm.err" 2> /dev/null | tr '\n' ' ')]" _rd_vref 2 "record the person's GO on $_fx_h"
}
_rd_cells_vg_rec() {   # a record on the head: the right class passes with its go line; another class, or two records, refuse
  _rd_vdef; _rd_g_cls_d=sensitive
  _rd_note ready PR-7 "$_fx_h" sensitive alice > "$_ce_d/vm.n1"; _rd_note_put "$_ce_d/vm.n1"
  _rd_vgo RD-14e
  _rd_ck RD-14e2 "the go line is [$_rv_go_line]" _rd_eq "$_rv_go_line" "on:$_fx_h"
  _rd_vdef; _rd_g_cls_d=sensitive
  _rd_note ready PR-7 "$_fx_h" ordinary alice > "$_ce_d/vm.n1"; _rd_note_put "$_ce_d/vm.n1"
  _rd_vis RD-14f 2 'the class changed since the GO; record it again'
  _rd_vdef; _rd_g_cls_d=sensitive
  { _rd_note ready PR-7 "$_fx_h" sensitive alice; printf '\n'; _rd_note ready PR-7 "$_fx_h" sensitive bob; } > "$_ce_d/vm.n1"; _rd_note_put "$_ce_d/vm.n1"
  _rd_vis RD-14g 2 "more than one ready record on $_fx_h"
  _rd_vdef; printf 'ready-go: always\n' > "$CE_REPO_ROOT/contrib.conf"
  _rd_note ready PR-7 "$_fx_h" ordinary alice > "$_ce_d/vm.n1"; _rd_note_put "$_ce_d/vm.n1"
  _rd_vgo RD-14h
}
# ---- the act cells (C2, group va): the stateful forge stub of _rd_vdef, the real writer, the real composer ----
_rd_lno() { grep -n -F -e "$2" "$1" | head -n 1 | cut -d: -f1; }
_rd_before() {   # <first fragment> <second fragment>: both are in the forge log, the first on an earlier line
  _bf_a=$(_rd_lno "$_ce_d/rd.gh.log" "$1")
  _bf_b=$(_rd_lno "$_ce_d/rd.gh.log" "$2")
  [ -n "$_bf_a" ] && [ -n "$_bf_b" ] && [ "$_bf_a" -lt "$_bf_b" ]
}
_rd_draftis() { [ "$(cat "$_ce_d/rd.draft" 2> /dev/null)" = "$1" ]; }   # <true|false>: the stub's Draft flag
_rd_still_draft() { [ ! -r "$_ce_d/rd.draft" ] || _rd_draftis true; }
_rd_gh_has() { _rd_fhas "$_ce_d/rd.gh.log" "$1"; }
_rd_gh_not() { _rd_fnot "$_ce_d/rd.gh.log" "$1"; }
_rd_va_body() { _rd_fhas "$_ce_d/pr.body" 'kit-evidence:begin' && _rd_fhas "$_ce_d/pr.body" "$1"; }
_rd_prflag() { [ -n "$(grep '^pr ' "$1")" ] && [ -z "$(grep '^pr ' "$1" | grep -vE ' -R o/r( |$)')" ]; }   # every gh pr call names the repo
_rd_apipath() {   # every gh api call is `user` or a literal repos/o/r path
  [ -n "$(grep '^api ' "$1")" ] || return 1
  if grep -qF -e '{owner}' -e '{repo}' "$1"; then return 1; fi
  grep '^api ' "$1" | awk '$2 != "user" && $2 !~ /^repos\/o\/r(\/|$)/ { bad = 1 } END { exit bad + 0 }'
}
_rd_fnever() { ! grep -qE -e '(^| )(merge|review|push)( |$)' -e '(^| )--(admin|add-label|add-reviewer|base)( |$)' "$1"; }
_rd_va_refused() { [ "$_vr_rc" = 2 ] && _rd_vnowrite && [ ! -s "$_ce_d/pr.edits" ] && _rd_still_draft && _rd_fhas "$_ce_d/vm.err" 'changed since the checks'; }
_rd_va_undone() { [ "$_vr_rc" = 5 ] && _rd_before 'pr ready 7 -R o/r' 'pr ready 7 --undo -R o/r' && _rd_draftis true; }
_rd_va_ok_stdout() { [ "$_vr_rc" = 0 ] && _rd_fhas "$_ce_d/vm.out" 'PR 7 is marked ready'; }
_rd_va_green() {
  _rd_vdef; _rd_vrun
  _rd_ck RD-21 "rc $_vr_rc, wanted 0; stderr [$(head -c 160 "$_ce_d/vm.err" | tr '\n' ' ')]" _rd_va_ok_stdout
  _rd_ck RD-21a "the write did not come before the mark in the forge log" _rd_before 'pr edit 7 -R o/r ' 'pr ready 7 -R o/r'
  _rd_ck RD-21b "the PR was not marked ready" _rd_draftis false
  _rd_ck RD-21c "the body lacks the block or the ordinary GO line" _rd_va_body 'ready GO: not required (ordinary)'
  _rd_ck RD-23 "a gh pr call without -R o/r" _rd_prflag "$_ce_d/rd.gh.log"
  _rd_ck RD-23a "a gh api path that is not user or a literal repos/o/r path, or an {owner} placeholder" _rd_apipath "$_ce_d/rd.gh.log"
  _rd_ck RD-26 "a merge, review, push, --admin, label, reviewer or base call in the forge log" _rd_fnever "$_ce_d/rd.gh.log"
  _rd_vdef; _rd_g_cls_d=sensitive
  _rd_note ready PR-7 "$_fx_h" sensitive alice > "$_ce_d/vm.n1"; _rd_note_put "$_ce_d/vm.n1"
  _rd_vrun
  _rd_ck RD-21s "rc $_vr_rc, wanted 0 for a sensitive head with its record" _rd_va_ok_stdout
  _rd_ck RD-21t "the block does not name the GO on the head" _rd_va_body "ready GO: on $(printf '%s' "$_fx_h" | cut -c1-12)"
  _rd_ck RD-21u "the sign-off line does not name the head" _rd_va_body "sign-off: the person's ready GO on $(printf '%s' "$_fx_h" | cut -c1-12)"
}
_rd_va_race() {
  _rd_vdef; _rd_vhook=_rd_hk_head; _rd_hk_at=1; _rd_vrun
  _rd_ck RD-17 "rc $_vr_rc: a head that moved before the act still got a write or a mark" _rd_va_refused
  _rd_vdef; _rd_vhook=_rd_hk_base; _rd_hk_at=1; _rd_vrun
  _rd_ck RD-17c "rc $_vr_rc: a base retargeted before the act still got a write or a mark" _rd_va_refused
  _rd_vdef; _rd_vhook=_rd_hk_head; _rd_hk_at=2; _rd_vrun
  _rd_ck RD-18 "rc $_vr_rc: a head that moved after the mark was not put back to Draft" _rd_va_undone
  _rd_ck RD-18m "the message for a moved head" _rd_fhas "$_ce_d/vm.err" 'the head moved or could not be re-read; the PR is back to Draft; rerun'
  _rd_ck RD-23u "a gh pr call without -R o/r, in a run that undid the mark" _rd_prflag "$_ce_d/rd.gh.log"
  _rd_vdef; _rd_vhook=_rd_hk_base; _rd_hk_at=2; _rd_vrun
  _rd_ck RD-18b "rc $_vr_rc: a base retargeted after the mark was not put back to Draft" _rd_va_undone
}
_rd_va_markfail() { [ "$_vr_rc" = 2 ] && _rd_fhas "$_ce_d/vm.err" 'the block is written; the mark failed; rerun ready' && _rd_va_body 'ready GO:' && _rd_gh_not '--undo' && _rd_still_draft; }
_rd_va_rc6() { [ "$_vr_rc" = 6 ] && _rd_fhas "$_ce_d/vm.err" 'mark it Draft by hand' && _rd_draftis false; }
_rd_va_w7() { [ "$_vr_rc" = 7 ] && _rd_fhas "$_ce_d/vm.err" "the evidence block could not be written: $1" && _rd_fnot "$_ce_d/vm.err" contrib_evidence_write && _rd_gh_not 'pr ready' && _rd_still_draft; }
_rd_va_fail() {
  _rd_vdef; : > "$_ce_d/rd.mark.fail"; _rd_vrun
  _rd_ck RD-18f "rc $_vr_rc: a failed mark" _rd_va_markfail
  _rd_vdef; _rd_vhook=_rd_hk_head; _rd_hk_at=2; : > "$_ce_d/rd.undo.fail"; _rd_vrun
  _rd_ck RD-19 "rc $_vr_rc: a failed undo" _rd_va_rc6
  _rd_vdef; printf 'x\n%s\ny\n' "$CE_WR_BEGIN" > "$_ce_d/pr.body"; _rd_vrun
  _rd_ck RD-20 "rc $_vr_rc: the writer's rc 2 (damaged markers) did not give rc 7 with its reason and no mark" _rd_va_w7 'the kit block markers in the PR body are damaged'
  _rd_vdef; _ce_pr_hook=_rd_hk_race; _rd_vrun
  _rd_ck RD-20b "rc $_vr_rc: the writer's rc 3 (body edited twice) did not give rc 7 with its reason and no mark" _rd_va_w7 'the PR body is being edited; rerun'
}
_rd_outside() { awk -v B="$CE_WR_BEGIN" -v E="$CE_WR_END" '$0 == B { inb = 1; next } $0 == E { inb = 0; next } !inb' "$1"; }   # the lines outside the kit region, markers included in the region
_rd_va_outsame() { [ "$_vr_rc" = 0 ] && cmp -s "$_ce_d/rd.o0" "$_ce_d/rd.o1"; }
_rd_va_second() { [ "$_vr_rc" = 0 ] && cmp -s "$_ce_d/rd.body1" "$_ce_d/pr.body" && [ "$(grep -c '^pr edit ' "$_ce_d/rd.gh.log")" = 1 ]; }
_rd_va_bytes() {
  _rd_vdef
  printf 'intro line\n%s\nOLD\n%s\nfooter line\n' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/pr.body"
  cp "$_ce_d/pr.body" "$_ce_d/rd.body0"
  _rd_vrun
  _rd_outside "$_ce_d/rd.body0" > "$_ce_d/rd.o0"
  _rd_outside "$_ce_d/pr.body" > "$_ce_d/rd.o1"
  _rd_ck RD-22 "rc $_vr_rc: the bytes outside the kit markers changed" _rd_va_outsame
  _rd_ck RD-22a "the old block text survived the write" _rd_fnot "$_ce_d/pr.body" OLD
  cp "$_ce_d/pr.body" "$_ce_d/rd.body1"
  printf 'true\n' > "$_ce_d/rd.draft"
  _rd_vrun
  _rd_ck RD-22b "rc $_vr_rc: a second run with the same facts changed the body or made a second pr edit" _rd_va_second
}
# RD-27: a `git` and a `mktemp` shim first on PATH, each writing one marker file. The control sources the library and makes the work dir the way the verb does, with nothing
#   resetting PATH: the marker must appear. The real script then runs outside any clone: through contrib_harden's PATH reset the marker must not appear.
_rd_va_harden() {
  _hd=$_ce_d/rd.shim; _hm=$_ce_d/rd.shim.marker
  rm -rf "$_hd" "$_hm"; mkdir -p "$_hd" "$_ce_d/rd.nogit"
  _hg=$(command -v git); _hk=$(command -v mktemp)
  printf '#!/bin/sh\n: > "%s"\nexec "%s" "$@"\n' "$_hm" "$_hg" > "$_hd/git"
  printf '#!/bin/sh\n: > "%s"\nexec "%s" "$@"\n' "$_hm" "$_hk" > "$_hd/mktemp"
  chmod +x "$_hd/git" "$_hd/mktemp"
  PATH=$_hd:$PATH sh -c '. "$1"; . "$2"; _ce_workdir' sh "$CR_DIR/contrib-evidence.sh" "$CR_SELF" > /dev/null 2>&1 < /dev/null
  _rd_ck RD-27c "the control: a PATH shim did not fire unhardened, so RD-27 proves nothing" [ -e "$_hm" ]
  rm -f "$_hm"
  ( cd "$_ce_d/rd.nogit" && PATH=$_hd:$PATH sh "$CR_SELF" 7 ) > "$_ce_d/vm.out" 2> "$_ce_d/vm.err" < /dev/null
  _hv_rc=$?
  _rd_ck RD-27 "a PATH shim ran through the hardened verb" [ ! -e "$_hm" ]
  _rd_ck RD-27r "the real script did not run and refuse: rc $_hv_rc" _rd_eq "$_hv_rc" 2
}
_rd_cells_va() {
  _rd_errf=$_ce_d/vm.err
  _rd_va_green
  _rd_va_race
  _rd_va_fail
  _rd_va_bytes
  _rd_va_harden
  _rd_vend
}
_rd_cells() {
  CE_HOME=$_ce_d/home; mkdir -p "$CE_HOME"; HOME=$CE_HOME; export HOME
  _rcg=${1:-all}
  case $_rcg in all|own) _rd_cells_own ;; esac
  case $_rcg in all|ga) _rd_cells_ga ;; esac
  case $_rcg in all|pk) _rd_cells_pk ;; esac
  case $_rcg in all|cf) _rd_cells_cf ;; esac
  case $_rcg in all|bo) _rd_cells_bo ;; esac
  case $_rcg in all|rec) _rd_cells_rec ;; esac
  case $_rcg in all|facts) _rd_cells_facts ;; esac
  case $_rcg in all|comp) _rd_cells_comp ;; esac
  case $_rcg in all|real) _rd_cells_real ;; esac
  case $_rcg in all|sm) _rd_cells_sm ;; esac
  case $_rcg in all|cp) _rd_cells_cp ;; esac
  case $_rcg in all|vm) _rd_cells_vm ;; esac
  case $_rcg in all|vp) _rd_cells_vp ;; esac
  case $_rcg in all|vg) _rd_cells_vg ;; esac
  case $_rcg in all|va) _rd_cells_va ;; esac
  case $_rcg in all) _rd_cells_herm ;; esac
}
# _rd_mut <NAME> <sed expression> [group]: the copy with the line tagged `MUT-<NAME>` changed must make the cells exit 1.
_rd_mut() {
  _rm_n=$1; _rm_x=$2; _rm_g=${3:-all}
  _rm_dir=$_ce_d/mut-$_rm_n
  mkdir -p "$_rm_dir" || { _rd_t "MUT-$_rm_n" 1 "no work dir"; return 0; }
  for _rm_f in contrib-evidence.sh contribute.sh kit-mode-lib.sh promotion-verify.sh sparkwright VERSION; do
    if [ -f "$CR_DIR/$_rm_f" ]; then cp "$CR_DIR/$_rm_f" "$_rm_dir/$_rm_f"; fi
  done
  sed -e "/MUT-$_rm_n/$_rm_x" "$CR_SELF" > "$_rm_dir/contrib-ready.sh"
  if cmp -s "$CR_SELF" "$_rm_dir/contrib-ready.sh"; then _rd_t "MUT-$_rm_n" 1 "the sed changed nothing"; return 0; fi
  sh "$_rm_dir/contrib-ready.sh" --selftest-cells "$_rm_g" > "$_rm_dir/out" 2>&1 < /dev/null
  _rm_rc=$?
  if [ "$_rm_rc" -eq 1 ]; then _rd_t "MUT-$_rm_n" 0; else _rd_t "MUT-$_rm_n" 1 "survived (rc $_rm_rc)"; fi
  rm -rf "$_rm_dir"
}
_rd_mutants() {
  _rd_mut AUTHOR 's/|| {.*/|| :/' own
  _rd_mut CROSS 's/|| {.*/|| :/' own
  _rd_mut HEADREPO 's/|| {.*/|| :/' own
  _rd_mut LEDGER 's/|| continue/|| :/' own
  _rd_mut RID 's/|| continue/|| :/' own
  _rd_mut REF 's/|| continue/|| :/' own
  _rd_mut STATE 's/|| continue/|| :/' own
  _rd_mut LOGINFAIL "s/_po_me=''/_po_me=nobody/" own
  _rd_mut VBT 's/contrib_ledger_path "$_vb_t"/contrib_ledger_path "."/' own
  _rd_mut BOHEAD 's/\[ "$_pc_m" = head \]/:/' bo
  _rd_mut ALWAYS 's/_cc_a=1/_cc_a=0/' ga
  _rd_mut MALFORMED 's/_cc_x=1/_cc_x=0/' ga
  _rd_mut CONFON 's/_cc_x=1/_cc_x=0/' cf
  _rd_mut CONFLINK 's/\[ -L "$_cc_root" \] || \[ -L "$_cc_f" \]/false/' ga
  _rd_mut UNREAD 's/|| {.*/|| :/' ga
  _rd_mut SCOPEDROP 's/|| continue/|| :/' rec
  _rd_mut ABBREV 's/_rr_ar=.*/_rr_ar=$_rr_a/' rec
  _rd_mut CLASSDROP 's/"$_rr_c" = "$_rr_cl"/-n "$_rr_c"/' rec
  _rd_mut GATEFAIL 's/-ne 0 /-ne 99 /' facts
  _rd_mut RTBASE 's/CRF_CLASS=.*/CRF_CLASS=$_cf_ca/' facts
  _rd_mut TIPEQ 's/|| {.*/|| :/' facts
  _rd_mut DEFEQ 's/|| {.*/|| :/' facts
  _rd_mut RANGE 's/|| {.*/|| :/' facts
  _rd_mut SAFEWHY 's/contrib_safe "$1"/printf "%s" "$1"/' facts
  _rd_mut COMPCLASS 's/!=/=/' comp
  _rd_mut SEED 's/CR_GH_FN=gh/CR_GH_FN=${CR_GH_FN:-gh}/' sm
  _rd_mut ARGS 's/_ce_isint "$1"/:/' vm
  _rd_mut ADOPTED 's/return 2/return 0/' vm
  _rd_mut MODELOCAL 's/\$KIT_MODE_FN/kit_mode_local/' vm
  _rd_mut FORGE 's/|| {.*/|| :/' vm
  _rd_mut CLOSED 's/|| {.*/|| :/' vm
  _rd_mut NOTDRAFT 's/|| {.*/|| :/' vm
  _rd_mut LOCALHEAD 's/|| {.*/|| :/' vm
  _rd_mut HEADTIP 's/|| {.*/|| :/' vm
  _rd_mut GATEREFUSE 's/return 2/return 0/' vp
  _rd_mut FINDINGS 's/return 2/return 0/' vp
  _rd_mut SCANNOTRUN 's/return 2/return 0/' vp
  _rd_mut PENDING 's/return 3/return 0/' vg
  _rd_mut CIREFUSE 's/return 2/return 0/' vg
  _rd_mut GOCLASS 's/_rv_gorq=1/:/' vg
  _rd_mut GOALWAYS 's/_rv_gorq=1/:/' vg
  _rd_mut REREAD 's/|| return 1/|| :/' va
  _rd_mut BASERECHK 's/|| return 1/|| :/' va
  _rd_mut BASEPOST 's/|| return 1/|| :/' va
  _rd_mut WRC 's/|| {.*/|| :/' va
  _rd_mut REPOFLAG 's/ -R "$_vb_repo"//' va
  _rd_mut MARKFAIL 's/|| {.*/|| :/' va
  _rd_mut REVERT 's/--undo/--noop/' va
  _rd_mut RC6 's/return 6/return 5/' va
  _rd_mut HARDEN 's/contrib_harden/:/' va
  _rd_mut GRAFTS 's/return 1; fi/:; fi/' facts
  _rd_mut TIPRECHK 's/|| {.*/|| :/' facts
  _rd_mut GITPATH 's/|| {.*/|| :/' vm
  _rd_mut RECMANY 's/-gt 1/-gt 9/' rec
  _rd_mut ROOTLC 's/_rd_url_path "$1"/_rd_url_path "$1" | tr "[:upper:]" "[:lower:]"/' ga
}
_rd_summary() { printf 'contrib-ready selftest: %s passed, %s failed\n' "$_rd_np" "$_rd_nf"; [ "$_rd_nf" -eq 0 ]; }
# _rd_herm: hermeticity: both forge seams deny, and a `gh` on PATH that logs and exits 97 (child processes included).
_rd_gh_deny() { printf '%s\n' "$*" >> "$_ce_d/realgh.log"; return 97; }
_rd_herm() {
  CR_GH_FN=_rd_gh_deny; CE_GH_FN=_rd_gh_deny
  mkdir -p "$_ce_d/nogh"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/realgh.log"\nexit 97\n' "$_ce_d" > "$_ce_d/nogh/gh"
  chmod +x "$_ce_d/nogh/gh"
  PATH=$_ce_d/nogh:$PATH; export PATH
}
_rd_cells_herm() {
  [ -s "$_ce_d/realgh.log" ] && { _rd_t HERM-1 1 "the real gh (or an unset forge seam) was reached: $(contrib_safe "$(head -n 1 "$_ce_d/realgh.log")")"; return 0; }
  _rd_t HERM-1 0
}
_rd_selftest() {
  _ce_workdir || return 2
  _rd_herm
  _rd_cells all
  _rd_mutants
  _rd_summary || return 1
}
_rd_selftest_cells() {
  _ce_workdir || return 2
  _rd_herm
  _rd_cells "${1:-all}"
  _rd_summary || return 1
}

# ---- --scan-selftest: RD-11r through the real verb with the real contrib_scan and real gitleaks (P7's scan_selftest pre-checks) ----
# Hand mutant, run by the conductor with an Edit in a copy and not part of --selftest (it needs real gitleaks): the findings arm of _rv_scan, the line carrying the
#   findings tag (its name is FINDINGS), with `return 2` changed to `:`. RD-11r, RD-11rw and RD-11rd must then fail.
_rd_leak_plant() {   # the leak checker's non-vacuity: files holding the value and only its prefix are both seen
  printf 'aws_key = %s\n' "$_sk" > "$_ce_d/rd.plant1"
  printf '%s\n' "$_skp" > "$_ce_d/rd.plant2"
  grep -Fq -e "$_sk" "$_ce_d/rd.plant1" && grep -Fq -e "$_skp" "$_ce_d/rd.plant1" && grep -Fq -e "$_skp" "$_ce_d/rd.plant2"
}
_rd_sc_ctl() { [ "$_vr_rc" = 0 ] && _rd_gh_has 'pr ready 7 -R o/r'; }
# _rd_sc_state: what the verb run left, for a failing scan cell's reason: the rc, the scan token, the class, the CI word, and the head of stdout (all passed through contrib_safe)
_rd_sc_state() { printf 'verb rc [%s], scan token [%s], class [%s], CI [%s], stdout [%s]' "$_vr_rc" "$CRF_SCAN" "$CRF_CLASS" "$CRF_CI" "$(contrib_safe "$(head -c 160 "$_ce_d/vm.out" 2> /dev/null)")"; }
_rd_sc_ctl_why() {   # which part of the control failed
  if [ "$_vr_rc" != 0 ]; then _sy_w="the verb exited $_vr_rc, wanted 0"
  elif ! _rd_gh_has 'pr ready 7 -R o/r'; then _sy_w='the verb exited 0 but the call pr ready 7 -R o/r was not reached'
  else _sy_w='the control held'; fi
  printf '%s; %s' "$_sy_w" "$(_rd_sc_state)"
}
_rd_sc_refused() { [ "$_vr_rc" = 2 ] && _rd_fhas "$_ce_d/vm.err" 'the secret scan found 1 items; see the local report'; }
_rd_scan_cells() {
  _rd_errf=''
  _rd_vdef; CR_SCAN_FN=contrib_scan
  _rd_vrun
  _rd_errf=$_ce_d/vm.err
  _rd_ck RD-11rc "the control, no secret: $(_rd_sc_ctl_why)" _rd_sc_ctl
  _rd_errf=''
  _rd_vdef; CR_SCAN_FN=contrib_scan
  _sk=$(_ce_akia)
  _skp=$(printf '%s' "$_sk" | cut -c1-8)
  _rd_ck RD-11rk "the generated key is ${#_sk} characters, wanted 20" _rd_eq "${#_sk}" 20
  printf 'aws_key = %s\n' "$_sk" > "$_fx_t/k.txt"
  _ce_fx_work
  _rd_vsync
  _rd_ck RD-11rp "the leak checker did not see a planted copy of the value or its prefix" _rd_leak_plant
  _rd_vrun
  _rd_errf=$_ce_d/vm.err
  _rd_ck RD-11r "wanted rc 2 and the scan line 'the secret scan found 1 items'; $(_rd_sc_state)" _rd_sc_refused
  _rd_ck RD-11rw "a write or a mark followed a scan finding; $(_rd_sc_state); forge log [$(grep -E '^pr (ready|edit)' "$_ce_d/rd.gh.log" 2> /dev/null | tr '\n' ' ')]" _rd_vnowrite
  _rd_ck RD-11rd "the PR is no longer a Draft; $(_rd_sc_state)" _rd_still_draft
  _rd_errf=''   # the two leak cells print neither the verb's stdout nor its stderr: a leaked value must not reach this log
  _rd_ck RD-11rn "the secret value reached stdout or stderr (not printed here); verb rc [$_vr_rc]" _rd_noleak "$_sk"
  _rd_ck RD-11rq "the 8-character prefix of the secret reached stdout or stderr (not printed here); verb rc [$_vr_rc]" _rd_noleak "$_skp"
  _rd_cells_herm
}
_rd_noleak() { ! grep -Fq -e "$1" "$_ce_d/vm.out" "$_ce_d/vm.err"; }
_rd_scan_selftest() {
  _ss_b=${GITLEAKS_BIN-}
  if [ -z "$_ss_b" ] || [ ! -x "$_ss_b" ]; then _ss_b=$(command -v gitleaks 2> /dev/null || true); fi
  case "$_ss_b" in ''|/*) ;; *) _ss_b=$(pwd)/$_ss_b ;; esac
  if [ -z "$_ss_b" ] || [ ! -f "$_ss_b" ] || [ ! -x "$_ss_b" ]; then
    printf 'UNVERIFIED: gitleaks is not available (set GITLEAKS_BIN or install gitleaks %s).\n' "$CE_GL_VER" >&2
    printf 'The real-gitleaks cells cannot run; refusing to report a pass they did not earn.\n' >&2
    return 2
  fi
  _ss_v=$("$_ss_b" version 2> /dev/null < /dev/null)
  if [ "$_ss_v" != "$CE_GL_VER" ]; then
    printf 'UNVERIFIED: gitleaks version is [%s], not %s; the cells are pinned to the kit-pinned rules.\n' "$_ss_v" "$CE_GL_VER" >&2
    return 2
  fi
  if ! command -v jq > /dev/null 2>&1 || ! command -v git > /dev/null 2>&1; then
    printf 'UNVERIFIED: jq and git are needed.\n' >&2
    return 2
  fi
  _ce_workdir || return 2
  _rd_herm
  _ce_sc_env
  CE_HOME=$_ce_d/home; mkdir -p "$CE_HOME"; HOME=$CE_HOME; export HOME
  CE_GITLEAKS=$_ss_b
  _rd_scan_cells
  # shellcheck disable=SC2034 # CE_GITLEAKS is P7's seam, read by contrib_scan (contrib-evidence.sh)
  CE_GITLEAKS=''
  printf 'contrib-ready scan-selftest: %s passed, %s failed\n' "$_rd_np" "$_rd_nf"
  [ "$_rd_nf" -eq 0 ]
}

# ---- entry ----
contrib_ready_main() {
  case $CR_SELF in */*) CR_DIR=${CR_SELF%/*} ;; *) CR_DIR=. ;; esac
  CR_DIR=$(CDPATH='' cd "$CR_DIR" 2> /dev/null && pwd -P) || { _rd_usage; return 2; }
  CR_SELF=$CR_DIR/${CR_SELF##*/}
  # shellcheck disable=SC2034 # CE_SELF is P7's seam, read by contrib-evidence.sh
  CE_SELF=$CR_SELF
  case ${1-} in
    --selftest) [ $# -eq 1 ] || { _rd_usage; return 2; }; _rd_selftest; return $? ;;
    --selftest-cells) [ $# -le 2 ] || { _rd_usage; return 2; }; _rd_selftest_cells "${2-}"; return $? ;;
    --scan-selftest) [ $# -eq 1 ] || { _rd_usage; return 2; }; _rd_scan_selftest; return $? ;;
  esac
  _rd_args "$@" || return 2
  # the entry: the hardening first (PATH reset, GIT_* gone, the clone's realpath), then the TLS pin where the kit has one, then the work dir; no external command runs before the reset
  _ce_gl_init
  contrib_harden   # MUT-HARDEN
  _ce_hd_pre=1
  if [ -f "$CR_DIR/gh-tls.sh" ]; then . "$CR_DIR/gh-tls.sh"; fi
  if command -v kit_gh_tls_pin > /dev/null 2>&1; then kit_gh_tls_pin; fi
  _ce_workdir || return 2
  contrib_ready_verb "$_rv_n"
}
case "${0##*/}" in contrib-ready.sh) contrib_ready_main "$@"; exit $? ;; esac
