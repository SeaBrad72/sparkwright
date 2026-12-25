#!/bin/sh
# contrib-reply.sh — `sparkwright contrib reply <PR> <name> [--in-reply-to <id>]`: the agent's one way to post a reply on its own PR (SWAS-1335, Gap 4, PR B, task B2, plan docs/plans/2026-12-17-contributor-mode-gap4-1335-plan.md §2 D1, D2, D4, D6, D7, D8 and §4 B2; ported from the old branch's contrib-reply.sh).
# The file holds the verb contrib_reply_run (the code region, above the SELFTEST BEGINS line), then the selftest (the framework, the forge stub and the cells).
#
# Usage:
#   sh scripts/contrib-reply.sh <PR> <name> [--in-reply-to <digits>]   post one reply; <name> is a bare file name in <repo-root>/outbox/<clone key>/ (D4)
#   sh scripts/contrib-reply.sh --selftest                              run the cells; one PASS, SKIP or FAIL line per cell; exit 0 when none fails, 1 when any fails
#   sh scripts/contrib-reply.sh --help
# Exit codes: 0 posted and read back · 1 the read-back did not match (nothing deleted or edited) · 2 a refusal or a usage error (nothing posted; ONE stderr line `contrib reply: <text>`) · 3 sent, result unknown ("unknown, check the PR").
#
# What it changes: the verb appends to <repo-root>/replies/<clone key>/log (the `post` line before the send, the `result` line after), holds <repo-root>/replies/.lock while it does, and makes ONE forge write: a single POST of one comment on the agent's own PR, from the agent account; it works in a private mktemp dir that it removes. It posts no review and resolves, edits, deletes or reacts to nothing. `--selftest` writes only inside its own mktemp dir (removed on exit) and starts no network call.
# Forge calls (the list cell GH-3 pins; every one carries `--hostname github.com` right after `api`, with GH_HOST, GH_REPO and GH_ENTERPRISE_TOKEN unset first): `api --hostname github.com user` · GET `repos/<o>/<r>/pulls/<n>` · GET `repos/<o>/<r>/pulls/comments/<id>` (only with --in-reply-to)
#   · POST `repos/<o>/<r>/pulls/<n>/comments/<id>/replies` or `repos/<o>/<r>/issues/<n>/comments` (one `--input` file holding {"body": ...}) · the read-back GET `repos/<o>/<r>/pulls/comments/<id>` or `repos/<o>/<r>/issues/comments/<id>` of the id the POST returned.
#   Calls made INSIDE P8's contrib_pr_owned (its `api user` and `pr view <n> -R <o/r> --json ...`) are not this file's own: P8's cells cover them.
# Guardrails: contrib_fnscrub "$@" is the first act, in an executed-only head before any library is sourced (P7's contract; cells EN-4, EN-5); no seam is read from the environment (file-scope assignments, functions redefined only inside --selftest, and cell SM-1 proves an environment value has no effect); every refusal is rc 2 with ONE stderr line and posts nothing; the checks run in errata E1.1's order and read ONE private copy of the file; the body never goes on argv (a --input file); there is no retry after a send; ownership is P8's full contrib_pr_owned (it refuses after a teammate pushes: Designer ruling), never contrib_branch_owned; the forge calls are exactly the list above (cell GH-3 reads this file's own text); this file assigns no variable in a namespace contrib-ready.sh or contrib-evidence.sh assigns (cell NS-1); guard-core is never sourced.
#
# POSIX sh, dash-clean, no `local`. No `set -e` or `set -u` at file scope: the cells call functions in subshells and read their rc.
#
# NAMESPACE RULE (plan D7). Every variable the verb assigns is `_rp_*` (run-wide) or `_rp<two letters>_*` (one function: `_rpmd_*` the mode, `_rplg_*` the login, and so on), or an RP_* seam; never CR_*, _cr_*, _rr_*, or any prefix contrib-ready.sh or contrib-evidence.sh assigns.
# The selftest's own names are `_rt_*` and `_t_*` (outside the scanned code region). The old file's CI_CORE and every guard-core cell are gone (plan D1: no guard_ledger_path, no kit_repo_key).

# THE EXECUTED-ONLY HEAD (P7's contract, contrib-evidence.sh: a verb that sources it makes `. contrib-evidence.sh` its first command and `contrib_fnscrub "$@"` the next, before it sources anything else and before any other command; the same head as contrib-ready.sh and contrib-inbox.sh).
# P7's rule (contrib-evidence.sh:69): before the scrub only special builtins, `case`, parameter expansion and absolute paths are used, and the regular builtins this head still needs (command, printf, test, [) are unset as functions FIRST (`unset` is special, so an imported BASH_FUNC_ function cannot stand in for it);
# no dirname, no cd, no $(...) runs before the scrub. It fires only when this file is EXECUTED as the verb, never when it is sourced (the selftest cells source it) and never for --selftest, --help or no argument.
# An absent function (not defined) or a failure is a refusal, rc 2, ONE stderr line in this verb's format (IF-1): the presence test comes first, so the shell never adds its own "not found" line. cells EN-4 and EN-5 pin this order.
case "${0##*/}" in
  contrib-reply.sh)   # MUT-RP-FNSCRUBLATE (the scrub no longer runs ahead of the libraries: the label renamed, sed 's/contrib-reply\.sh)/contrib-reply-late.sh)/')
    case "${1:-}" in
      --selftest|--help|-h|'') ;;
      *)
        unset -f command printf test '[' 2> /dev/null   # MUT-RP-HEADNOUNSET (the unset dropped: an imported function can stand in for command or printf)
        case $0 in */*) _rp_hd=${0%/*} ;; *) _rp_hd=. ;; esac
        # shellcheck source=/dev/null
        [ ! -r "$_rp_hd/contrib-evidence.sh" ] || . "$_rp_hd/contrib-evidence.sh"
        { command -v contrib_fnscrub > /dev/null 2>&1 && contrib_fnscrub "$@"; } || { printf 'contrib reply: %s\n' 'a required function is not defined or failed: contrib_fnscrub' >&2; exit 2; }   # MUT-RP-FNSCRUBRC (its rc ignored) MUT-RP-FNSCRUBARGS (called without "$@") MUT-RP-FNSCRUBNOGUARD (the presence test dropped: two stderr lines)
        ;;
    esac
    ;;
esac

RP_SCRIPTS=$(CDPATH='' cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$RP_SCRIPTS/kit-mode-lib.sh"
# shellcheck source=/dev/null
. "$RP_SCRIPTS/contrib-screen.sh"
# P7 (contrib_fnscrub, _ce_gl_init, contrib_harden, KIT_MODE_FN) and P8 (contrib_pr_owned, contrib_conf_read, contrib_clone_key, contrib_repo_root) are sourced only when their files exist; IF-1 refuses when a consumed function is still missing.
# shellcheck source=/dev/null
[ ! -r "$RP_SCRIPTS/contrib-evidence.sh" ] || . "$RP_SCRIPTS/contrib-evidence.sh"
# shellcheck source=/dev/null
[ ! -r "$RP_SCRIPTS/contrib-ready.sh" ] || . "$RP_SCRIPTS/contrib-ready.sh"

# ---- seams (file-scope assignments; never ${X:-...} from the environment). ----
RP_GH_FN=gh                 # the forge client; the selftest points it at a stub that serves JSON fixtures by path, records POSTs and can fail after a send
# KIT_MODE_FN                called as `$KIT_MODE_FN <clone> <remote>`; the verb judges the ONE printed answer line, not the rc. P7 (contrib-evidence.sh) assigns it, so this file does not (NS-1); IF-1 refuses when it names no function.
# _ci_now                    the clock, epoch seconds (defined by contrib-screen.sh; the selftest redefines it)

# ======================================================================================================================
# CONTRACT (errata E1.1 and E10, plan I3, I4, I8, I9 and D1-D8; every line marked [pa] is a phase-(a) choice the cells code to)
#
# ENTRY FUNCTION (the cells call it in a subshell; `_rp_main` maps `<PR> <name> ...` to it with the toplevel of the current directory; contrib_fnscrub "$@" ran earlier, in the executed-only head)
#   contrib_reply_run <clone> <PR> <name> [--in-reply-to <digits>]
#   rc 0 posted and read back · 1 the read-back did not match (nothing deleted) · 2 a refusal, nothing posted · 3 sent, result unknown ("unknown, check the PR").
#   Every refusal is ONE stderr line `contrib reply: <text>`; the cells pin one keyword of each text (the KEYWORD column below).
#
# ORDER OF ACTS [pa]
#   0. IF-1: every consumed function defined (list in cell IF-1), else rc 2, ONE line "a required function is not defined: <name>", before any forge call or write.
#   1. `_ce_gl_init`, then `contrib_harden <clone>`, then GIT_NO_REPLACE_OBJECTS=1 and GIT_NO_LAZY_FETCH=1 exported (EN-1), then `_vb_t` set to the clone (every P8 call reads it, plan D8).
#   REFUSALS, E1.1's order (RP-23 pins it), each rc 2, nothing posted:                                                   KEYWORD in the stderr line
#   1. kit_mode answers `contributor definite`; the push host is github.com; the repo root is contrib_repo_root <push url> and the pin key is contrib_clone_key <clone> (plan D1)     `definite contributor`, `github.com`, `pin key`, `symlink`   (RP-1)
#   2. contrib_conf_read <repo-root> (plan D2): CCF_REPLIES is `on`. Absent file: on. `replies: off`, ANY other line (`replies: on` included), a symlink or an unreadable file: off.   `replies are off`                          (RP-2, RP-2b, RP-2c)
#   3. the PR (GET repos/<o>/<r>/pulls/<PR>) is readable, `state` is open, and contrib_pr_owned <o/r> <PR> <head.ref> is rc 0 (P8's full test, never contrib_branch_owned)   `cannot read PR`, `not open`, `not one of this agent's PRs`, `cannot read whether`   (RP-3)
#   4. `api --hostname github.com user` .login equals the pin's `agent-login:` value (a missing pin, key or value refuses)   exactly `replies post from the agent account only`   (RP-4)
#   5. with --in-reply-to <id> (^[1-9][0-9]{0,19}$): GET repos/<o>/<r>/pulls/comments/<id>: pull_request_url ends /pulls/<PR>, contrib_trusted "<author_association>" "<user.type>" is rc 0, and the comment is not itself a reply
#                                                                                                                        `--in-reply-to`, `belongs to another PR`, `cannot read the reply target`, `not trusted`, `itself a reply`   (RP-5, RP-6)
#   6. the NAME (plan D4): not empty, no `/` or `..`, not starting with `-` or `.`, only A-Za-z0-9._-, at most 128 bytes; the file is <repo-root>/outbox/<clone key>/<name>, no symlink in any component, a regular file, link count 1; not empty; at most 4096 bytes; contrib_utf8_ok; sha256 not in contrib_sha_posted
#      The file is read ONCE into the private copy; the sha256 and every later check read the copy.                      `outbox name`, `symlink`, `regular file`, `link count`, `empty`, `4096`, `UTF-8`, `already posted`   (RP-7, RP-8, RP-9, RP-32, RP-33)
#   7. body checks on the copy, in this order: contrib_strip_changes · contrib_has_mention · contrib_has_xref · contrib_has_link (NO flag, E10) · contrib_scan_reply <copy> <clone> refs/remotes/<kit_remote>/<base> must print `clean` (the kit's default rules; no team allowlist applies)
#                                                                                                                        `control or format`, `mention`, `cross-reference`, `link`, `secret scan`   (RP-10..RP-13)
#   8. rates: contrib_posts_since <repo-root> <now-3600> <PR> >= 5, then contrib_posts_since <repo-root> <now-86400> >= 20   `per hour`, `per day`   (RP-14, RP-15)
#   THEN, under contrib_lock_take <repo-root>/replies/.lock 600 (rc 1 = "another reply is running"; every path drops it): rule 8 and the sha256 again (RP-30); append the `post` line; build the body; POST once; read back; append the `result` line.
#
# BODY (ruled): the copy's bytes; then ONE LF if the copy does not already end in LF; then LF, `---`, LF, `_Posted by an AI agent (sparkwright contributor mode) on behalf of this PR's contributor._`, and NO trailing LF. So exactly one blank line always separates the text from `---`.
# A read-back GET that fails after a good POST (or a POST answer with no usable id) is rc 3, "unknown, check the PR", log `result <sha> <id|-> unknown`, no retry (RP-18, RP-31).
# LOG, <repo-root>/replies/<clone key>/log, mode 0600 [pa]:
#   `post <epoch> <UTC ISO> <PR> <in-reply-to|-> <sha256 of the copy>`  written under the lock BEFORE the send (O10)
#   `result <sha256> <comment id|-> posted|unknown|mismatch`            after (the sha256 is the copy's, not the body's)
# ======================================================================================================================

_rp_usage() {
  cat <<'EOF'
usage:
  sh scripts/contrib-reply.sh <PR> <outbox file name> [--in-reply-to <digits>]
  sh scripts/contrib-reply.sh --selftest
  sh scripts/contrib-reply.sh --help
EOF
}

# ======================================================================================================================
# THE VERB. Variables: _rp_* are the run's; _rp<xx>_* belong to one function. No `local`. The CONTRACT block above is the spec; each `# MUT-RP-<name>` marks the line a cell kills.
# ======================================================================================================================
_rp_foot="_Posted by an AI agent (sparkwright contributor mode) on behalf of this PR's contributor._"
_rp_chg='the file changed while it was read (or its identity could not be checked)'
_rp_lock=0   # 1 while this run holds <repo-root>/replies/.lock (the trap drops it)
_rp_leaf=''  # the file as ./<leaf>, opened and compared from the pinned directory
_rp_derive_top=0   # set to 1 by _rp_main only: the entry passes $PWD and the toplevel is read after harden
_rp_clone=''; _rp_pr=''; _rp_name=''; _rp_file=''; _rp_irt=''; _rp_remote=''; _rp_url=''; _rp_slug=''; _rp_root=''; _rp_home=''
_rp_ck=''; _rp_key=''; _rp_d=''; _rp_sha=''; _rp_head=''; _rp_base=''; _rp_log=''; _rp_now=''; _rp_path=''; _rp_kind=''; _rp_pre=''

_rp_refuse() { printf 'contrib reply: %s\n' "$1" >&2; return 2; }
_rp_utc() {   # <epoch>: YYYY-MM-DDTHH:MM:SSZ (GNU date -d @, then BSD date -r)
  _rpu_v=$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null < /dev/null) || _rpu_v=$(date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null < /dev/null) || return 1
  case "$_rpu_v" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) printf '%s\n' "$_rpu_v" ;; *) return 1 ;; esac
}
_rp_sha256() {   # <file>: sha256, lower-case hex
  if command -v sha256sum > /dev/null 2>&1; then sha256sum < "$1" | cut -d' ' -f1
  elif command -v shasum > /dev/null 2>&1; then shasum -a 256 < "$1" | cut -d' ' -f1
  else openssl dgst -sha256 < "$1" | sed 's/^.* //'
  fi
}
_rp_host_of() {   # <push url>: its host, lower case
  case "$1" in
    *://*) _rphh_v=${1#*://}; _rphh_v=${_rphh_v%%/*}; _rphh_v=${_rphh_v##*@}; _rphh_v=${_rphh_v%%:*} ;;
    *) _rphh_v=${1%%:*}; _rphh_v=${_rphh_v##*@} ;;
  esac
  printf '%s\n' "$_rphh_v" | tr 'A-Z' 'a-z'
}
# _rp_args <PR> <name> [--in-reply-to <id>]: the argument check (no forge call). The NAME is judged later, in refusal step 6 (plan D4), so RP-23's order holds.
_rp_args() {
  [ "$#" -ge 2 ] || { _rp_refuse 'usage: reply <PR> <outbox file name> [--in-reply-to <digits>]'; return 2; }
  _rp_pr=$1; _rp_name=$2; _rp_irt=''
  shift 2
  case "$_rp_pr" in ''|0*|*[!0-9]*) _rp_refuse 'the PR is a decimal number'; return 2 ;; esac
  [ "${#_rp_pr}" -le 9 ] || { _rp_refuse 'the PR number is too long'; return 2; }
  [ "$#" -gt 0 ] || return 0
  { [ "$1" = --in-reply-to ] && [ "$#" -eq 2 ]; } || { _rp_refuse '--in-reply-to takes one comment id, and nothing may follow it'; return 2; }
  case "$2" in ''|0*|*[!0-9]*) _rp_refuse '--in-reply-to needs a comment id of digits, not starting with 0'; return 2 ;; esac   # MUT-RP-IDNOCHECK
  [ "${#2}" -le 20 ] || { _rp_refuse '--in-reply-to id is longer than 20 digits'; return 2; }
  _rp_irt=$2
}
# _rp_ifcheck: IF-1, every consumed function defined, else rc 2 and ONE line naming the first missing one
_rp_ifcheck() {
  for _rpif_f in contrib_fnscrub _ce_gl_init contrib_harden contrib_pr_owned contrib_conf_read contrib_clone_key contrib_repo_root kit_remote kit_remote_url "$KIT_MODE_FN" contrib_trusted contrib_utf8_ok contrib_strip_changes contrib_has_mention contrib_has_xref contrib_has_link contrib_scan_reply contrib_posts_since contrib_sha_posted contrib_lock_take contrib_lock_drop; do
    command -v "$_rpif_f" > /dev/null 2>&1 || { _rp_refuse "a required function is not defined: $_rpif_f"; return 2; }   # MUT-RP-NOIFCHECK MUT-RP-IFAFTERGH
  done
}
# _rp_pin: the pin key (contrib_clone_key, plan D1), the clone's key directory and the pin path; no symlink on the way to the pin
_rp_pin() {
  _rp_key=$(contrib_clone_key "$_rp_clone" 2> /dev/null < /dev/null) || { _rp_refuse 'cannot derive the pin key (the clone key could not be made)'; return 2; }   # MUT-RP-KEYRC
  case "$_rp_key" in ''|.*|*[!A-Za-z0-9._-]*) _rp_refuse 'the pin key is not usable'; return 2 ;; esac   # MUT-RP-DOTKEY (a key that starts with a dot admitted)
  _rp_ck="$_rp_home/.sparkwright/clones/$_rp_key"
  _rp_walk "$_rp_ck/pin" || { _rp_refuse 'the pin path holds a symlink'; return 2; }   # MUT-RP-PINLINK
  return 0
}
# _rp_mode: the mode answer, the host, the repo root, the repo key and the pin key (refusal 1; no forge call)
_rp_mode() {
  _rp_remote=$(kit_remote "$_rp_clone" 2> /dev/null) || { _rp_refuse 'cannot tell the team remote'; return 2; }
  case "$_rp_remote" in ''|-*|*[!A-Za-z0-9._-]*) _rp_refuse 'the team remote name is not usable'; return 2 ;; esac
  _rpmd_a=$($KIT_MODE_FN "$_rp_clone" "$_rp_remote" 2> /dev/null < /dev/null)
  [ "$_rpmd_a" = 'contributor definite' ] || { _rp_refuse 'this clone is not a definite contributor clone'; return 2; }   # MUT-RP-NOMODE MUT-RP-MODELATE
  _rp_url=$(kit_remote_url "$_rp_clone" "$_rp_remote" 2> /dev/null) || { _rp_refuse 'cannot read the push url'; return 2; }
  [ "$(_rp_host_of "$_rp_url")" = github.com ] || { _rp_refuse 'the push host is not github.com'; return 2; }   # MUT-RP-NOHOST
  _rp_root=$(contrib_repo_root "$_rp_url" 2> /dev/null) || { _rp_refuse 'cannot derive the repo root'; return 2; }
  case "$_rp_root" in /?*) ;; *) _rp_refuse 'the repo root is not an absolute path'; return 2 ;; esac
  _rp_home=${_rp_root%%/.sparkwright/repos/github.com/*}   # the account home: what is left once the root's own tail is cut
  { [ -n "$_rp_home" ] && [ "$_rp_home" != "$_rp_root" ]; } || { _rp_refuse 'the repo root is not <home>/.sparkwright/repos/github.com/<owner>/<repo>'; return 2; }
  _rpmd_k=github.com/${_rp_root#"$_rp_home/.sparkwright/repos/github.com/"}
  _rp_slug=${_rpmd_k#github.com/}
  case "$_rp_slug" in
    "$_rpmd_k"|''|/*|*/|*/*/*|*[!A-Za-z0-9._/-]*) _rp_refuse 'the repo key is not github.com/<owner>/<repo>'; return 2 ;;
    */*) ;;
    *) _rp_refuse 'the repo key is not github.com/<owner>/<repo>'; return 2 ;;
  esac
  case "${_rp_slug%%/*}:${_rp_slug#*/}" in .:*|..:*|*:.|*:..) _rp_refuse 'the repo key has a . or .. segment'; return 2 ;; esac   # MUT-RP-DOTSEG
  _rp_pin
}
# _rp_gate <clone>: IF-1, hardening, the mode, the host and the roots; no forge call, nothing written
_rp_gate() {
  _rpg_c=$1
  unset GH_HOST GH_REPO GH_ENTERPRISE_TOKEN   # MUT-RP-GHENV (the forge host is never taken from the environment; every call also passes --hostname github.com)
  _rp_ifcheck || return 2
  _ce_gl_init   # MUT-RP-GLINITLATE
  _ce_hd_t=''; _ce_hd_drop=''
  if [ -n "$_rpg_c" ]; then contrib_harden "$_rpg_c"; else contrib_harden; fi   # MUT-RP-HARDENLATE
  [ -n "${_ce_hd_t-}" ] || { _rp_refuse 'this is not a git clone'; return 2; }
  for _rpg_t in jq git gh; do   # MUT-RP-NOGHDROP (the forge client left out of this list: a hardening that dropped it reads as "cannot read PR")
    case " ${_ce_hd_drop-} " in *" $_rpg_t "*) _rp_refuse "$_rpg_t is not available here"; return 2 ;; esac
    case "$_rpg_t" in gh) _rpg_x=${RP_GH_FN} ;; *) _rpg_x=$_rpg_t ;; esac   # the forge client is the seam (a function in the selftest), not the bare word
    command -v "$_rpg_x" > /dev/null 2>&1 || { _rp_refuse "$_rpg_t is not available here"; return 2; }
  done
  GIT_NO_REPLACE_OBJECTS=1; GIT_NO_LAZY_FETCH=1   # MUT-RP-NOENV15
  export GIT_NO_REPLACE_OBJECTS GIT_NO_LAZY_FETCH
  _rp_clone=$_rpg_c
  if [ "$_rp_derive_top" = 1 ]; then
    _rp_clone=$(git -C "$_rpg_c" rev-parse --show-toplevel 2> /dev/null < /dev/null) || _rp_clone=''
    [ -n "$_rp_clone" ] || { _rp_refuse 'this is not a git clone'; return 2; }
  fi
  _vb_t=$_rp_clone   # P8's contract (plan D8): contrib_pr_owned reads the clone from _vb_t. MUT-RP-VBTUNSET
  _rp_mode
}
# _rp_conf: refusal 2. contrib_conf_read (plan D2) sets CCF_REPLIES: absent is on; `replies: off`, any other line (`replies: on` included), a symlink or an unreadable file is off
_rp_conf() {
  contrib_conf_read "$_rp_root"   # MUT-RP-NOCONF MUT-RP-CONFAFTERGH
  [ "$CCF_REPLIES" = on ] || { _rp_refuse 'replies are off for this repo (contrib.conf says off, or holds a line this kit does not read)'; return 2; }   # MUT-RP-CONFOFF (the answer ignored)
  return 0
}
# _rp_pull: refusal 3. The PR is readable, owned (P8's full test: it refuses after a teammate push), and open
_rp_pull() {
  $RP_GH_FN api --hostname github.com "repos/$_rp_slug/pulls/$_rp_pr" > "$_rp_d/pull" 2> /dev/null < /dev/null || { _rp_refuse "cannot read PR $_rp_pr"; return 2; }   # MUT-RP-NOPULLREAD
  _rp_head=$(jq -r '.head.ref // empty' "$_rp_d/pull" 2> /dev/null)
  _rp_base=$(jq -r '.base.ref // empty' "$_rp_d/pull" 2> /dev/null)
  _rppl_s=$(jq -r '.state // empty' "$_rp_d/pull" 2> /dev/null)
  case "$_rp_head" in ''|-*|*[!A-Za-z0-9._/-]*) _rp_refuse "cannot read PR $_rp_pr (no usable branch name)"; return 2 ;; esac
  case "$_rp_base" in ''|-*|*[!A-Za-z0-9._/-]*) _rp_refuse "cannot read PR $_rp_pr (no usable base name)"; return 2 ;; esac
  _rp_owned || return 2
  [ "$_rppl_s" = open ] || { _rp_refuse "PR $_rp_pr is not open"; return 2; }   # MUT-RP-CLOSEDOK
  return 0
}
# _rp_owned: P8's full ownership test (it refuses after a teammate pushes). Run once in _rp_pull and again under the lock just before the post line (security L1: a push in the scan, rate and lock window)
_rp_owned() {
  contrib_pr_owned "$_rp_slug" "$_rp_pr" "$_rp_head" > /dev/null 2>&1 < /dev/null   # MUT-RP-BRANCHOWNED (contrib_branch_owned here: a PR a teammate pushed to would be answered)
  case "$?" in
    0) ;;
    1) _rp_refuse "PR $_rp_pr is not one of this agent's PRs"; return 2 ;;   # MUT-RP-NOOWNED
    *) _rp_refuse "cannot read whether PR $_rp_pr is yours"; return 2 ;;   # MUT-RP-OWNEDRC2
  esac
  return 0
}
# _rp_login: refusal 4. The signed-in login equals the pin's agent-login (exact, case-sensitive); an empty value never matches
_rp_login() {
  _rplg_u=$($RP_GH_FN api --hostname github.com user 2> /dev/null < /dev/null) || { _rp_refuse 'cannot tell which account is signed in'; return 2; }   # MUT-RP-USERFAILOK
  _rplg_l=$(printf '%s' "$_rplg_u" | jq -r '.login // empty' 2> /dev/null)
  _rplg_p=''
  if [ -f "$_rp_ck/pin" ] && [ ! -L "$_rp_ck/pin" ]; then _rplg_p=$(sed -n 's/^agent-login:[[:space:]]*//p' "$_rp_ck/pin" 2> /dev/null | sed -n 1p | sed 's/[[:space:]]*$//'); fi
  { [ -n "$_rplg_l" ] && [ "$_rplg_l" = "$_rplg_p" ]; } || { _rp_refuse 'replies post from the agent account only'; return 2; }   # MUT-RP-NOLOGIN MUT-RP-EMPTYLOGIN MUT-RP-NOPINOK
  return 0
}
# _rp_target: refusal 5, only with --in-reply-to. The comment is on this PR (the exact url), its author is one the inbox prints bodies for, and it is not itself a reply
_rp_target() {
  [ -n "$_rp_irt" ] || return 0
  $RP_GH_FN api --hostname github.com "repos/$_rp_slug/pulls/comments/$_rp_irt" > "$_rp_d/cmt" 2> /dev/null < /dev/null || { _rp_refuse 'cannot read the reply target'; return 2; }   # MUT-RP-TARGETUNREAD
  _rptg_u=$(jq -r '.pull_request_url // empty' "$_rp_d/cmt" 2> /dev/null)
  case "$_rptg_u" in */repos/"$_rp_slug"/pulls/"$_rp_pr") ;; *) _rp_refuse 'the reply target belongs to another PR'; return 2 ;; esac   # MUT-RP-TARGETANYPR MUT-RP-TARGETSUFFIX
  _rptg_a=$(jq -r '.author_association // "NONE"' "$_rp_d/cmt" 2> /dev/null)
  _rptg_t=$(jq -r '.user.type // "-"' "$_rp_d/cmt" 2> /dev/null)
  contrib_trusted "$_rptg_a" "$_rptg_t" > /dev/null 2>&1 < /dev/null || { _rp_refuse 'the reply target author is not trusted (only an owner, member or collaborator; a bot follows the same rule)'; return 2; }   # MUT-RP-TRUSTDROP MUT-RP-TRUSTCASE MUT-RP-BOTUNTRUSTED MUT-RP-BOTBYPASS MUT-RP-TRUSTOWNER
  _rptg_p=$(jq -r '.in_reply_to_id // empty' "$_rp_d/cmt" 2> /dev/null)
  [ -z "$_rptg_p" ] || { _rp_refuse 'the reply target is itself a reply; reply to the first comment of the thread'; return 2; }   # MUT-RP-REPLYTOREPLY
  return 0
}
# _rp_walk [<path>]: rc 0 when no component of the path (default: the file) is a symlink, from <home>/.sparkwright down to its last component; rc 1 on a link or a path outside that chain
_rp_walk() {
  _rpwk_p="$_rp_home/.sparkwright"
  _rpwk_t=${1-$_rp_file}
  _rpwk_r=${_rpwk_t#"$_rpwk_p"/}   # MUT-RP-WALKFROMROOT (starting at "$_rp_root" instead: a link above the repo root is never seen)
  [ "$_rpwk_r" != "$_rpwk_t" ] || return 1
  [ ! -L "$_rpwk_p" ] || return 1
  while [ -n "$_rpwk_r" ]; do
    _rpwk_c=${_rpwk_r%%/*}
    case "$_rpwk_r" in */*) _rpwk_r=${_rpwk_r#*/} ;; *) _rpwk_r='' ;; esac
    _rpwk_p="$_rpwk_p/$_rpwk_c"
    [ ! -L "$_rpwk_p" ] || return 1
  done
  return 0
}
# _rp_st3 [-L] <path>: "<device> <inode> <links>" (GNU stat -c, then BSD stat -f); rc 1 unless three numbers came back (fail closed)
_rp_st3() {
  _rps3_f=''
  if [ "${1-}" = -L ]; then _rps3_f=-L; shift; fi
  # shellcheck disable=SC2086 # _rps3_f is empty or the one word -L
  _rps3_o=$(stat $_rps3_f -c '%d %i %h' -- "$1" 2> /dev/null || stat $_rps3_f -f '%d %i %l' -- "$1" 2> /dev/null)
  case "$_rps3_o" in ''|*[!0-9' ']*) return 1 ;; esac
  set -- $_rps3_o
  [ "$#" -eq 3 ] || return 1
  printf '%s %s %s\n' "$1" "$2" "$3"
}
# _rp_fdcopy: copy descriptor 3 (opened by the caller) into the private body, then prove the path still names that very file
_rp_fdcopy() {
  head -c 4097 <&3 > "$_rp_d/body" 2> /dev/null || { rm -f "$_rp_d/body"; _rp_refuse 'cannot read the file'; return 2; }   # MUT-RP-READPATH (cat "$_rp_file": the copy reads the path) MUT-RP-UNBOUNDEDCOPY (cat <&3: a /dev/zero swap fills the disk before any check; the 4097th byte is what the size check refuses)
  _rp_fdok && return 0   # MUT-RP-NOFDCMP (this test dropped)
  rm -f "$_rp_d/body"
  _rp_refuse 'the file changed while it was read (or its identity could not be checked)'
}
# _rp_fdok: rc 0 when descriptor 3, the path's identity taken BEFORE the open (_rp_pre: "<dev> <inode> <links>", lstat) and the path's identity now all agree. Any stat that gives no three numbers is rc 1.
# macOS /dev/fd/3 reports the device of /dev (fdesc) with the true inode: then the device test is waived and the inode, the lstat after the copy and the chain carry the check.
_rp_fdok() {
  [ -n "${_rp_pre-}" ] || return 1   # MUT-RP-NOPREID (no identity taken before the open)
  _rpfd_a=$(_rp_st3 -L /dev/fd/3) || return 1
  _rpfd_b=$(_rp_st3 "$_rp_leaf") || return 1   # MUT-RP-FDCMPLINK (-L here AND the -L and walk tests below dropped: no cell; the link cell is redundant with those tests)
  _rpfd_v=$(_rp_st3 -L /dev) || return 1
  set -- $_rp_pre; _rpfd_pd=$1; _rpfd_pi=$2
  set -- $_rpfd_a; _rpfd_ad=$1; _rpfd_ai=$2
  set -- $_rpfd_b; _rpfd_bd=$1; _rpfd_bi=$2; _rpfd_bl=$3
  set -- $_rpfd_v; _rpfd_vd=$1
  [ "$_rpfd_ai" = "$_rpfd_pi" ] || return 1   # MUT-RP-NOPREID (fd 3 compared with the path AFTER the open only)
  if [ "$_rpfd_ad" != "$_rpfd_vd" ]; then [ "$_rpfd_ad" = "$_rpfd_pd" ] || return 1; fi   # MUT-RP-FDEVSKIPALWAYS (the device test skipped even when fd 3's device is not /dev's): no cell; a cross-device inode match needs a mount
  { [ "$_rpfd_bd" = "$_rpfd_pd" ] && [ "$_rpfd_bi" = "$_rpfd_pi" ] && [ "$_rpfd_bl" = 1 ]; } || return 1
  [ -f "$_rp_leaf" ] && [ ! -L "$_rp_leaf" ] && _rp_walk
}
# _rp_readonce: take the path's identity, open the file ONCE on descriptor 3 by a redirection on a group (never exec), copy from it, compare; descriptor 3 closes when the group ends
# The whole read runs in a SUBSHELL (so no fd, cwd or variable of it leaks: MUT-RP-FDLEAK is equivalent now, its cell stays as a guard) that first cd -P's into the file's directory and requires the physical path to be the expected one (S2).
# The group's own stderr is /dev/null (the shell's "cannot open" text); fd 4 keeps the subshell's stderr for _rp_fdcopy's one refusal line. _rpro_ran tells an open that failed (the group body never ran) from a refusal.
_rp_pinned() {
  cd -P "$_rpro_dir" 2> /dev/null || { _rp_refuse 'cannot read the file'; return 2; }
  [ "$(pwd -P)" = "$_rpro_exp" ] || { _rp_refuse "$_rp_chg"; return 2; }   # MUT-RP-NOCWDPIN (no cd -P and pin: the leaf is opened by its absolute path, a directory swapped to a symlink is followed)
  _rp_leaf=./$_rpro_leaf
  _rp_pre=$(_rp_st3 "$_rp_leaf") || { [ -e "$_rp_leaf" ] || { _rp_refuse 'cannot read the file'; return 2; }; _rp_refuse "$_rp_chg"; return 2; }
  _rpro_ran=0
  { _rpro_ran=1; _rp_fdcopy 2>&4; } 4>&2 2> /dev/null 3< "$_rp_leaf"   # MUT-RP-FDLEAK (fd 3 opened with a bare exec 3< and never closed)
  _rpro_rc=$?
  [ "$_rpro_ran" = 1 ] || { _rp_refuse 'cannot read the file'; return 2; }
  [ "$_rpro_rc" = 0 ] || return "$_rpro_rc"
  [ "$(pwd -P)" = "$_rpro_exp" ] && return 0
  rm -f "$_rp_d/body"
  _rp_refuse "$_rp_chg"
}
_rp_readonce() {
  _rpro_hd=$(cd -P "$_rp_home" 2> /dev/null && pwd -P) || { _rp_refuse 'cannot read the account home'; return 2; }
  _rpro_dir=${_rp_file%/*}; _rpro_leaf=${_rp_file##*/}
  _rpro_exp="$_rpro_hd/${_rp_root#"$_rp_home"/}/outbox/$_rp_key"
  ( _rp_pinned ) 2> "$_rp_d/ro.err"
  _rpro_rc=$?
  [ ! -s "$_rp_d/ro.err" ] || cat "$_rp_d/ro.err" >&2
  rm -f "$_rp_d/ro.err"
  return "$_rpro_rc"
}
# _rp_namechk: refusal 6, the name half (plan D4). Not empty, no / and no .., not starting with - or ., only A-Za-z0-9._-, at most 128 bytes (the charset is ASCII, so bytes and characters are the same count)
_rp_namechk() {
  case "$_rp_name" in
    ''|-*|.*|*/*|*..*|*[!A-Za-z0-9._-]*) _rp_refuse 'the outbox name is not usable (a bare file name of letters, digits, dot, dash and underscore: no / and no .., not starting with - or .)'; return 2 ;;   # MUT-RP-NAMEOK
  esac
  [ "${#_rp_name}" -le 128 ] || { _rp_refuse 'the outbox name is longer than 128 bytes'; return 2; }   # MUT-RP-NAMELEN
  return 0
}
# _rp_pathchk: refusal 6, the path half. The name, then <repo-root>/outbox/<clone key>/<name>, no symlink in any component from <home>/.sparkwright down, a regular file, link count 1
_rp_pathchk() {
  _rp_namechk || return 2
  _rp_file="$_rp_root/outbox/$_rp_key/$_rp_name"   # MUT-RP-NOKEYDIR (the clone key left out of the path: another clone's outbox)
  _rp_walk || { _rp_refuse 'the file path holds a symlink'; return 2; }   # MUT-RP-FOLLOWLINK
  [ -f "$_rp_file" ] || { _rp_refuse 'the file is not a regular file'; return 2; }   # MUT-RP-NOTREG
  _rppc_n=$(stat -c %h -- "$_rp_file" 2> /dev/null || stat -f %l -- "$_rp_file" 2> /dev/null)
  [ "$_rppc_n" = 1 ] || { _rp_refuse 'the file link count is not 1'; return 2; }   # MUT-RP-NOLINKCOUNT
  return 0
}
# _rp_copychk: refusal 6, the content half, on the ONE private copy (every later check reads the copy, never the outbox path)
_rp_copychk() {
  _rp_readonce || return 2
  [ -s "$_rp_d/body" ] || { _rp_refuse 'the file is empty'; return 2; }   # MUT-RP-EMPTYOK
  _rpcc_n=$(wc -c < "$_rp_d/body" | tr -d ' ')
  [ "$_rpcc_n" -le 4096 ] || { _rp_refuse 'the file is over 4096 bytes'; return 2; }   # MUT-RP-SIZEOFF1
  contrib_utf8_ok "$_rp_d/body" || { _rp_refuse 'the file is not valid UTF-8'; return 2; }   # MUT-RP-NOUTF8
  _rp_sha=$(_rp_sha256 "$_rp_d/body")
  case "$_rp_sha" in *[!0-9a-f]*|'') _rp_refuse 'cannot compute the sha256'; return 2 ;; esac
  [ "${#_rp_sha}" -eq 64 ] || { _rp_refuse 'cannot compute the sha256'; return 2; }
  _rp_posted_chk
}
_rp_posted_chk() {   # the sha256 is not in any reply log (also run again under the lock)
  contrib_sha_posted "$_rp_root" "$_rp_sha" > /dev/null 2>&1 < /dev/null
  case "$?" in
    0) _rp_refuse 'this file was already posted (its sha256 is in the reply log)'; return 2 ;;   # MUT-RP-NOSHAPOSTED MUT-RP-SHAONEKEY MUT-RP-NORECHECK
    1) return 0 ;;
    *) _rp_refuse 'cannot read the reply log'; return 2 ;;
  esac
}
# _rp_bodychk: refusal 7, on the copy, in order: strip, mention, cross-reference, link (no flag, E10), secret scan
_rp_bodychk() {
  _rpbc_b=$_rp_d/body
  contrib_strip_changes "$_rpbc_b" > /dev/null 2>&1; _rpbc_r=$?
  [ "$_rpbc_r" = 1 ] || { _rp_refuse 'the text holds control or format characters that stripping would change'; return 2; }   # MUT-RP-NOSTRIPCHK
  contrib_has_mention "$_rpbc_b" > /dev/null 2>&1; _rpbc_r=$?
  [ "$_rpbc_r" = 1 ] || { _rp_refuse 'the text holds a mention (an @ or [~)'; return 2; }   # MUT-RP-NOMENTION MUT-RP-MENTIONWORD
  contrib_has_xref "$_rpbc_b" > /dev/null 2>&1; _rpbc_r=$?
  [ "$_rpbc_r" = 1 ] || { _rp_refuse 'the text holds a cross-reference to an issue or PR'; return 2; }   # MUT-RP-NOXREF MUT-RP-HASHANY
  contrib_has_link "$_rpbc_b" > /dev/null 2>&1; _rpbc_r=$?
  [ "$_rpbc_r" = 1 ] || { _rp_refuse 'the text holds a link'; return 2; }   # MUT-RP-NOLINK MUT-RP-ALLOWPR
  _rpbc_o=$(contrib_scan_reply "$_rpbc_b" "$_rp_clone" "refs/remotes/$_rp_remote/$_rp_base" 2> /dev/null < /dev/null); _rpbc_r=$?
  { [ "$_rpbc_r" = 0 ] && [ "$_rpbc_o" = clean ]; } && return 0   # MUT-RP-SCANFINDOK MUT-RP-SCANNOTRUNOK MUT-RP-SCANRCIGNORED MUT-RP-SCANOUTBOX
  _rpbc_o=$(printf '%s' "$_rpbc_o" | head -n 1 | LC_ALL=C tr -cd '\040-\176' | cut -c1-80)
  case "$_rpbc_o" in
    'not run'*) _rp_refuse "the secret scan did not run (${_rpbc_o}, rc $_rpbc_r); replies are off for this repo until the scan can run" ;;   # MUT-RP-NOTRUNTEXT (the reword remedy given for a scan that did not run)
    *) _rp_refuse "the secret scan did not come back clean (${_rpbc_o:-no answer}, rc $_rpbc_r); reply scans use the kit's default rules, so a team allowlist does not apply: reword the reply" ;;
  esac
}
# _rp_rates: refusal 8 (also run again under the lock): at most 5 per PR in the last hour, 20 in the last day; sets _rp_now
_rp_rates() {
  _rp_now=$(_ci_now)
  case "$_rp_now" in ''|*[!0-9]*) _rp_refuse 'cannot read the clock'; return 2 ;; esac
  _rprt_h=$(contrib_posts_since "$_rp_root" $((_rp_now - 3600)) "$_rp_pr" 2> /dev/null) || _rprt_h=x
  case "$_rprt_h" in ''|*[!0-9]*) _rp_refuse 'cannot count the replies in the last hour'; return 2 ;; esac
  [ "$_rprt_h" -lt 5 ] || { _rp_refuse 'at most 5 replies per hour on one PR; wait'; return 2; }   # MUT-RP-NOHOURLIMIT MUT-RP-HOURONEKEY MUT-RP-HOURALLPR MUT-RP-HOUREDGE
  _rprt_d=$(contrib_posts_since "$_rp_root" $((_rp_now - 86400)) 2> /dev/null) || _rprt_d=x
  case "$_rprt_d" in ''|*[!0-9]*) _rp_refuse 'cannot count the replies in the last day'; return 2 ;; esac
  [ "$_rprt_d" -lt 20 ] || { _rp_refuse 'at most 20 replies per day across all PRs; wait'; return 2; }   # MUT-RP-NODAYLIMIT MUT-RP-DAYEDGE
  return 0
}
# _rp_build: the body is the copy's bytes, one LF if the copy lacks a final LF, then LF, ---, LF, the footer line, no final LF; {"body": ...} by jq into the private dir (never on argv)
_rp_build() {
  { cat "$_rp_d/body" 2> /dev/null; [ -z "$(tail -c 1 "$_rp_d/body" 2> /dev/null)" ] || printf '\n'; printf '\n---\n%s' "$_rp_foot"; } 2> /dev/null > "$_rp_d/full" || { _rp_refuse 'cannot build the request'; return 2; }   # MUT-RP-NOFOOTER MUT-RP-FOOTERTEXT MUT-RP-FOOTERSEP MUT-RP-BODYTRIM
  jq -Rs '{body: .}' "$_rp_d/full" > "$_rp_d/req.json" 2> /dev/null || { _rp_refuse 'cannot build the request'; return 2; }
  if [ -n "$_rp_irt" ]; then _rp_path="repos/$_rp_slug/pulls/$_rp_pr/comments/$_rp_irt/replies"; _rp_kind=pulls
  else _rp_path="repos/$_rp_slug/issues/$_rp_pr/comments"; _rp_kind=issues
  fi   # MUT-RP-ENDPOINT
  return 0
}
_rp_unknown() {   # <comment id|->: the result is not known; one line in the log and one on stdout
  printf 'result %s %s unknown\n' "$_rp_sha" "$1" 2> /dev/null >> "$_rp_log" || :   # MUT-RP-UNKNOWNAPPEND (a failed append unsilenced or its rc returned: the line below still prints and the caller's rc stays 3)
  printf 'unknown, check the PR\n'
}
# _rp_readback <id>: GET the comment by its id and compare sha256 of its body with the body sent
_rp_readback() {
  $RP_GH_FN api --hostname github.com "repos/$_rp_slug/$_rp_kind/comments/$1" > "$_rp_d/rb.json" 2> /dev/null < /dev/null || { _rp_unknown "$1"; return 3; }   # MUT-RP-READBACKFAILOK MUT-RP-READBACKKIND
  jq -j '.body // empty' "$_rp_d/rb.json" > "$_rp_d/rb.body" 2> /dev/null || { _rp_unknown "$1"; return 3; }
  if [ "$(_rp_sha256 "$_rp_d/rb.body")" = "$(_rp_sha256 "$_rp_d/full")" ]; then
    printf 'result %s %s posted\n' "$_rp_sha" "$1" 2> /dev/null >> "$_rp_log" || :
    printf 'posted: comment %s\n' "$1"
    return 0
  fi
  printf 'result %s %s mismatch\n' "$_rp_sha" "$1" 2> /dev/null >> "$_rp_log" || :   # MUT-RP-MISMATCHOK (rc 1; nothing is deleted or edited: MUT-RP-DELETEONMISMATCH)
  printf 'read-back mismatch: comment %s differs from what was sent; nothing was deleted\n' "$1"
  return 1
}
# _rp_send_once: POST once (no retry), then read back
_rp_send_once() {
  _rpso_o=$($RP_GH_FN api --hostname github.com --method POST "$_rp_path" --input "$_rp_d/req.json" 2> /dev/null < /dev/null); _rpso_r=$?   # MUT-RP-BODYARGV
  [ "$_rpso_r" = 0 ] || { _rp_unknown -; return 3; }   # MUT-RP-UNKNOWNRC MUT-RP-RETRY (a second POST after a failed send)
  _rpso_i=$(printf '%s' "$_rpso_o" | jq -r '.id // empty' 2> /dev/null)
  case "$_rpso_i" in ''|0*|*[!0-9]*) _rp_unknown -; return 3 ;; esac
  _rp_readback "$_rpso_i"
}
# _rp_under_lock: the checks again (rates, sha256, ownership, the log path), the post line BEFORE the send (O10), then the send
_rp_under_lock() {
  _rp_rates || return 2   # MUT-RP-NORECHECK
  _rp_posted_chk || return 2
  _rp_owned || return 2   # MUT-RP-NOOWNEDRECHECK (security L1: the ownership read once, before the lock: a push in the window is answered)
  _rp_log="$_rp_root/replies/$_rp_key/log"
  _rpul_t=$(_rp_utc "$_rp_now") || { _rp_refuse 'cannot read the clock'; return 2; }
  _rp_build || return 2
  _rp_logchk || return 2   # MUT-RP-NOLOGRECHECK (security L2: the log path walked once, before the lock: a link put there in the window is appended through)
  ( umask 077; : >> "$_rp_log" ) 2> /dev/null || { _rp_refuse 'cannot write the reply log'; return 2; }   # MUT-RP-LOG0644 (equivalent while contrib_reply_run's own umask 077 holds: the log is made 0600 and an existing log's mode is never changed, no chmod, which would follow a link)
  printf 'post %s %s %s %s %s\n' "$_rp_now" "$_rpul_t" "$_rp_pr" "${_rp_irt:--}" "$_rp_sha" 2> /dev/null >> "$_rp_log" || { _rp_refuse 'cannot write the reply log'; return 2; }   # MUT-RP-LOGAFTER MUT-RP-LOGSHAPE MUT-RP-NOPOSTLINE
  _rp_send_once
}
_rp_send_locked() {
  mkdir -p "$_rp_root/replies/$_rp_key" 2> /dev/null || { _rp_refuse 'cannot make the reply log directory'; return 2; }
  contrib_lock_take "$_rp_root/replies/.lock" 600 || { _rp_refuse 'another reply is running'; return 2; }   # MUT-RP-NOLOCK MUT-RP-LOCKSTOLEN MUT-RP-LOCK60 (the default 60 s window: a slow POST and read-back lets a second reply break the lock)
  _rp_lock=1
  _rp_under_lock
  _rpsl_rc=$?
  contrib_lock_drop "$_rp_root/replies/.lock"
  _rp_lock=0
  return "$_rpsl_rc"
}
# _rp_logchk: refusal 6b (before the lock): no symlink in the chain down to <repo-root>/replies/<clone key>/log, and an existing log is a regular file with one link (a log that is a link to /dev/null would switch off the once-only rule and both rates)
_rp_logchk() {
  _rplc_f="$_rp_root/replies/$_rp_key/log"
  _rp_walk "$_rplc_f" || { _rp_refuse 'the reply log path holds a symlink'; return 2; }   # MUT-RP-LOGLINK
  [ -e "$_rplc_f" ] || return 0
  _rplc_n=$(stat -c %h -- "$_rplc_f" 2> /dev/null || stat -f %l -- "$_rplc_f" 2> /dev/null)
  { [ -f "$_rplc_f" ] && [ "$_rplc_n" = 1 ]; } || { _rp_refuse 'the reply log is not a regular file with one link'; return 2; }   # MUT-RP-LOGNOTREG
  return 0
}
# _rp_cleanup: the scratch dir goes and the lock is dropped when this run took it (the INT, TERM and EXIT trap; it never changes the rc)
_rp_cleanup() {
  [ -z "$_rp_d" ] || rm -rf "$_rp_d"
  [ "$_rp_lock" != 1 ] || contrib_lock_drop "$_rp_root/replies/.lock"
  _rp_lock=0
}
# _rp_flow: refusals 2 to 8 in E1.1's order, then the locked send   # MUT-RP-ORDER
_rp_flow() {
  _rp_conf || return 2
  _rp_pull || return 2
  _rp_login || return 2
  _rp_target || return 2
  _rp_pathchk || return 2
  _rp_logchk || return 2
  _rp_copychk || return 2
  _rp_bodychk || return 2
  _rp_rates || return 2
  _rp_send_locked
}
# contrib_reply_run <clone> <PR> <name> [--in-reply-to <digits>]: rc 0 posted and read back, 1 mismatch, 2 a refusal, 3 sent and unknown
contrib_reply_run() {
  [ "$#" -ge 1 ] || { _rp_refuse 'no clone given'; return 2; }
  _rprn_c=$1
  shift
  LC_ALL=C; export LC_ALL   # MUT-RP-NOLCALL (security I4: the digit and name case patterns and the length count are byte-wise in every locale; set before _rp_args, so before any check)
  _rp_args "$@" || return 2
  _rp_gate "$_rprn_c" || return 2
  umask 077
  _rp_d=$(mktemp -d "${TMPDIR:-/tmp}/contrib-reply.XXXXXX") || { _rp_refuse 'no temp dir'; return 2; }
  _rprn_t=$(cd -P "$_rp_d" 2> /dev/null && pwd -P) || { rm -rf "$_rp_d"; _rp_refuse 'cannot resolve the temp dir'; return 2; }   # MUT-RP-RELTMP (a relative TMPDIR leaves _rp_d relative: the pinned subshell, which changes directory, then loses the body copy)
  _rp_d=$_rprn_t
  # The three traps below ASSUME the verb runs in its own process (_rp_main, or a subshell): a library caller that runs contrib_reply_run in-process would lose its own EXIT, INT and TERM traps.
  trap '_rp_cleanup' EXIT   # MUT-RP-NOTRAP
  trap '_rp_cleanup; trap - EXIT; exit 130' INT
  trap '_rp_cleanup; trap - EXIT; exit 143' TERM
  _rp_flow
  _rprn_rc=$?
  _rp_cleanup
  trap - EXIT INT TERM
  return "$_rprn_rc"
}

_rp_main() {
  case "${1:-}" in
    --selftest) _rp_selftest ;;
    --help|-h) _rp_usage; exit 0 ;;
    '') _rp_usage >&2; exit 2 ;;
  esac
  # `<PR> <name> [--in-reply-to <digits>]`: contrib_fnscrub "$@" already ran, in the executed-only head at the top of this file (before any library is sourced); _rp_main does not call it again (cell EN-4 pins that, EN-5 pins the order).
  _rp_derive_top=1   # $PWD goes in; the toplevel is read after harden
  contrib_reply_run "$PWD" "$@"
  exit $?
}

# ==== SELFTEST BEGINS (everything above is the code region that cells GH-3 and NS-1 read; the cells' own names are _rt_* and _t_*)
# ======================================================================================================================
# SELFTEST (task B2 cells). Each cell prints `PASS: <label>` or `FAIL: <label> (<first reason>)`. The label names the cell id, SWAS-1335 B2 and the hand mutant of the verb it must red ("kills:").
# Fixtures: a real git clone with an https origin, a fixture home, JSON by jq. No live forge, no real scan: the forge, the scan and the P7 and P8 functions the verb consumes (except contrib_conf_read, which is the real one) are stubs.
# ======================================================================================================================
_rt_n=0
_rt_red=0
_rt_k=0           # SKIP lines printed (never counted as passes)
_rt_why=''
_rt_tmp=''
_rt_dn=0
_rt_d=''
_rt_w=''          # the cell's directory
_rt_rr=''         # <repo-root> of the fixture
_rt_ck=''         # the clone's key directory (the pin)
_rt_ob=''         # <repo-root>/outbox/KEY1
_rt_name=''       # the outbox name the cell asks the verb to post
_rt_file=''       # that file's path in the outbox (the cells read and edit it)
_rt_pr=7
_rt_rc=0
_rt_p0=0          # the POST count before the run
_rt_km_ans='contributor definite'
_rt_unset=''      # a function name unset inside the verb's subshell (IF-1)
_rt_prefn=''      # a function run inside the verb's subshell before the verb (a cell's override)
_rt_cl=''         # a cell's clone argument for the verb (empty: the scene's clone)
_rt_fn=0
_rt_foot="_Posted by an AI agent (sparkwright contributor mode) on behalf of this PR's contributor._"

_rt_bad() { [ -n "$_rt_why" ] || _rt_why=$1; }
_rt_need() {   # <fn>: the function is defined, else the cell is red for that reason
  command -v "$1" > /dev/null 2>&1 && return 0
  _rt_bad "$1 is not defined (rc 127: missing function)"
  return 1
}
_rt_cell() {   # <label> <function> [args]
  _rt_label=$1; shift
  _rt_why=''
  "$@"
  _rt_n=$((_rt_n + 1))
  if [ -z "$_rt_why" ]; then
    printf 'PASS: %s\n' "$_rt_label"
  else
    printf 'FAIL: %s (%s)\n' "$_rt_label" "$_rt_why"
    _rt_red=$((_rt_red + 1))
  fi
}
_rt_dir() { _rt_dn=$((_rt_dn + 1)); _rt_d="$_rt_tmp/w$_rt_dn"; rm -rf "$_rt_d"; mkdir -p "$_rt_d"; }
_rt_clean() { [ -z "$_rt_tmp" ] || rm -rf "$_rt_tmp"; }

# ---- helpers ----
_rt_sha() {   # <file>: sha256, lower-case hex
  if command -v sha256sum > /dev/null 2>&1; then sha256sum < "$1" | cut -d' ' -f1
  elif command -v shasum > /dev/null 2>&1; then shasum -a 256 < "$1" | cut -d' ' -f1
  else openssl dgst -sha256 < "$1" | sed 's/^.* //'
  fi
}
_rt_expect() { { cat "$1"; [ -z "$(tail -c 1 "$1")" ] || printf '\n'; printf '\n---\n%s' "$_rt_foot"; } > "$2"; }   # <file> <out>: the file's bytes, one LF if it lacks a final LF, then LF, ---, LF, the footer line, no final LF
_rt_fakesha() { printf '%064d\n' "$1"; }
_rt_logs() { cat "$_rt_rr"/replies/*/log 2> /dev/null; return 0; }
_rt_posts() { wc -l < "$_rt_w/post.log" | tr -d ' '; }
_rt_seed() {   # <key> <epoch> <pr> <sha>: one `post` line in that key's log
  mkdir -p "$_rt_rr/replies/$1"
  printf 'post %s 2027-01-15T07:00:00Z %s - %s\n' "$2" "$3" "$4" >> "$_rt_rr/replies/$1/log"
}
_rt_seedn() {   # <key> <count> <epoch> <pr>: <count> post lines with distinct shas
  _rtsn_i=0
  while [ "$_rtsn_i" -lt "$2" ]; do
    _rtsn_i=$((_rtsn_i + 1)); _rt_fn=$((_rt_fn + 1))
    _rt_seed "$1" "$3" "$4" "$(_rt_fakesha "$_rt_fn")"
  done
}
_rt_pull() {   # <state> <merged true|false>: the PR 7 fixture
  jq -n --arg st "$1" --argjson m "$2" '{number:7,state:$st,draft:false,merged:$m,head:{sha:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",ref:"feature/x"},base:{ref:"main"}}' > "$_rt_w/f/pulls_7"
}
_rt_cmt() {   # <id> <PR number in the url> <association> <user type>: a review comment fixture
  jq -n --argjson id "$1" --arg u "https://api.github.com/repos/team/repo/pulls/$2" --arg a "$3" --arg t "$4" '{id:$id,pull_request_url:$u,user:{login:"alice",type:$t},author_association:$a,body:"please fix"}' > "$_rt_w/f/pulls_comments_$1"
}
_rt_rxclone() { [ "$(cd "$1" 2> /dev/null && pwd -P)" = "$(cd "$_rt_w/clone" && pwd -P)" ]; }   # <path>: it is the scene's clone
_rt_inclone() { case "$(cd "$1" 2> /dev/null && pwd -P)" in "$(cd "$_rt_w/clone" && pwd -P)"/*) return 0 ;; esac; return 1; }   # <path>: a directory inside the scene's clone

# _rt_scene: a clone whose origin is github.com/team/repo, a fixture home holding the pin (agent-login: agent-bot) under clones/KEY1, the outbox with one reply file, an open owned PR 7 and a trusted comment 55 on it. No contrib.conf (replies on).
_rt_scene() {
  _rt_dir; _rt_w=$_rt_d
  _rt_rr="$_rt_w/home/.sparkwright/repos/github.com/team/repo"
  _rt_ck="$_rt_w/home/.sparkwright/clones/KEY1"
  _rt_ob="$_rt_rr/outbox/KEY1"
  mkdir -p "$_rt_w/f" "$_rt_w/tmp" "$_rt_ob" "$_rt_ck" "$_rt_rr/replies/KEY1" || { _rt_bad "fixture: mkdir failed"; return 1; }
  for _rt_l in gh.log gh.env order bad post.log post.args post.input scan.args scan.env log.at-send; do : > "$_rt_w/$_rt_l"; done
  git init -q "$_rt_w/clone" > /dev/null 2>&1 || { _rt_bad "fixture: no git"; return 1; }
  git -C "$_rt_w/clone" remote add origin https://github.com/team/repo.git > /dev/null 2>&1
  printf 'agent-login: agent-bot\n' > "$_rt_ck/pin"
  printf '{"login":"agent-bot"}\n' > "$_rt_w/f/user"
  _rt_pull open false
  _rt_cmt 55 7 MEMBER User
  printf 'Thanks, fixed in the next push.\n' > "$_rt_ob/r.md"
  _rt_name=r.md
  _rt_file=$_rt_ob/r.md
  printf '0' > "$_rt_w/owned.7"
  printf 'clean\n' > "$_rt_w/scan.out"; printf '0' > "$_rt_w/scan.rc"
  _rt_km_ans='contributor definite'; _rt_unset=''; _rt_prefn=''; _rt_pr=7; _rt_cl=''
  return 0
}
_rt_go() { _rt_need contrib_reply_run || return 1; _rt_scene || return 1; }

# ---- stubs. The forge stub logs every argv, serves fixture JSON by path, records each POST (path, argv, the --input file's body) and can fail after a send. ----
_rt_gh() {
  printf '%s\n' "$*" >> "$_rt_w/gh.log"
  printf 'gh\n' >> "$_rt_w/order"
  printf '%s\n' "${LC_ALL-unset}" >> "$_rt_w/gh.lc"
  printf 'GH_HOST=%s GH_REPO=%s GH_ENTERPRISE_TOKEN=%s\n' "${GH_HOST-}" "${GH_REPO-}" "${GH_ENTERPRISE_TOKEN-}" >> "$_rt_w/gh.env"
  [ "${1-}" = api ] || { printf 'gh called with verb %s\n' "${1-}" >> "$_rt_w/bad"; return 1; }
  if [ "${2-}" != --hostname ] || [ "${3-}" != github.com ]; then printf 'gh api lacks --hostname github.com: %s\n' "$*" >> "$_rt_w/bad"; return 1; fi
  shift 3; set -- api "$@"   # the grammar below is the one without the host pair
  case "$#:${2-}" in
    2:user) cat "$_rt_w/f/user" 2> /dev/null; [ ! -e "$_rt_w/f/fail.user" ] || { printf 'gh: HTTP 401\n' >&2; return 1; }; return 0 ;;
    2:repos/team/repo/*) _rt_gh_get "$2"; return $? ;;
    6:--method) _rt_gh_post "$@"; return $? ;;
  esac
  printf 'gh api argv is not: api --hostname github.com user | <path> | --method POST <path> --input <file>: %s\n' "$*" >> "$_rt_w/bad"
  return 1
}
_rt_gh_get() {   # <repos/team/repo/...>: the fixture named by the path with / turned into _
  _rtg_n=$(printf '%s' "${1#repos/team/repo/}" | tr '/' '_')
  case "$1" in *'$'*|*'{'*|*'}'*|*' '*|*\?*) printf 'gh api path is not literal: %s\n' "$1" >> "$_rt_w/bad" ;; esac
  if [ -e "$_rt_w/f/fail.$_rtg_n" ]; then cat "$_rt_w/f/fail.$_rtg_n" >&2; return 1; fi
  if [ ! -f "$_rt_w/f/$_rtg_n" ]; then printf 'gh: HTTP 404 Not Found\n' >&2; return 1; fi
  cat "$_rt_w/f/$_rtg_n"
}
_rt_gh_post() {   # api --method POST <path> --input <file>
  if [ "$3" != POST ] || [ "$5" != --input ] || [ ! -r "$6" ]; then printf 'gh api POST argv is not: api --method POST <path> --input <readable file>: %s\n' "$*" >> "$_rt_w/bad"; return 1; fi
  case "$4" in
    repos/team/repo/pulls/7/comments/*/replies) _rtg_k=pulls ;;
    repos/team/repo/issues/7/comments) _rtg_k=issues ;;
    *) printf 'gh api POST path is not a reply endpoint of PR 7: %s\n' "$4" >> "$_rt_w/bad"; return 1 ;;
  esac
  jq -e 'keys == ["body"]' "$6" > /dev/null 2>&1 || printf 'the --input file is not {"body": ...}\n' >> "$_rt_w/bad"
  jq -j '.body' "$6" > "$_rt_w/post.body" 2> /dev/null
  printf '%s\n' "$4" >> "$_rt_w/post.log"
  printf '%s\n' "$*" >> "$_rt_w/post.args"
  printf '%s\n' "$6" >> "$_rt_w/post.input"
  _rt_logs > "$_rt_w/log.at-send"
  [ ! -e "$_rt_w/send.ro" ] || chmod 400 "$_rt_rr/replies/KEY1/log"   # UN-1: the log cannot be appended to after the send
  if [ -e "$_rt_w/send.fail" ]; then printf 'gh: timeout\n' >&2; return 1; fi
  jq -n --rawfile b "$_rt_w/post.body" '{id:900,body:$b}' > "$_rt_w/f/${_rtg_k}_comments_900"
  if [ -e "$_rt_w/rb.mismatch" ]; then jq -n --rawfile b "$_rt_w/post.body" '{id:900,body:($b + "X")}' > "$_rt_w/f/${_rtg_k}_comments_900"; fi
  printf '{"id":900}\n'
}
# CR_GH_FN and CE_GH_FN (P8's and P7's forge seams) point here: the owned function is stubbed, so nothing in the reply's path may reach them; a call is a bad line and fails the cell.
_rt_crgh() { printf '%s\n' "$*" >> "$_rt_w/crgh.log"; printf 'a P7 or P8 forge seam was called: %s\n' "$*" >> "$_rt_w/bad"; return 1; }
_rt_km() {   # KIT_MODE_FN: <clone> <remote>
  printf 'km\n' >> "$_rt_w/order"
  if [ "$#" -ne 2 ] || [ "$2" != origin ] || ! _rt_rxclone "$1"; then printf 'kit_mode argv is not: <clone> origin: %s\n' "$*" >> "$_rt_w/bad"; fi
  printf '%s\n' "$_rt_km_ans"
  kit_mode_status "$_rt_km_ans"
}
# the P7/P8 stubs and the _ci_now seam, defined ONLY by the selftest, so a sourced or executed verb never sees them
_rt_defstubs() {
  _ci_now() { printf '%s\n' 1800000000; }
  contrib_fnscrub() { printf 'fnscrub\n' >> "$_rt_w/order"; return 0; }
  # shellcheck disable=SC2120 # the verb calls it with no argument; the stub checks that "$#" is 0
  _ce_gl_init() { printf 'gl_init\n' >> "$_rt_w/order"; [ "$#" -eq 0 ] || printf '_ce_gl_init takes no argument: %s\n' "$*" >> "$_rt_w/bad"; return 0; }
  contrib_harden() {   # [<clone>]
    printf 'harden\n' >> "$_rt_w/order"
    [ "$#" -le 1 ] || printf 'contrib_harden takes at most one argument: %s\n' "$*" >> "$_rt_w/bad"
    if [ "$#" -eq 1 ] && ! _rt_rxclone "$1" && ! _rt_inclone "$1"; then printf 'contrib_harden argument is not the clone or a directory in it: %s\n' "$1" >> "$_rt_w/bad"; fi   # P7's harden derives the toplevel itself, so a run from a subdirectory passes that directory
    GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_NOSYSTEM
    _ce_hd_t=${1:-$_rt_w/clone}; _ce_hd_drop=''
    return 0
  }
  contrib_repo_root() {   # <https push url>: plan D1; the real one needs the account home, the stub names the scene's home
    case "$#:${1-}" in 1:https://?*) ;; *) printf 'contrib_repo_root argv is not: <https push url>: %s\n' "$*" >> "$_rt_w/bad" ;; esac
    _rtk_u=${1#https://}; printf '%s/.sparkwright/repos/%s' "$_rt_w/home" "${_rtk_u%.git}"
  }
  contrib_clone_key() {   # <clone>: plan D1; the real one prints a sha256, the stub names the scene's key
    if [ "$#" -ne 1 ] || ! _rt_rxclone "$1"; then printf 'contrib_clone_key argv is not: <clone>: %s\n' "$*" >> "$_rt_w/bad"; fi
    printf '%s' KEY1
  }
  contrib_pr_owned() {   # <owner/repo> <pr> <branch>: P8's full test (head leg included)
    printf 'owned\n' >> "$_rt_w/order"
    if [ "$#" -ne 3 ] || [ "$1" != team/repo ] || [ "$2" != 7 ] || [ "$3" != feature/x ]; then printf 'contrib_pr_owned argv is not: team/repo 7 feature/x: %s\n' "$*" >> "$_rt_w/bad"; return 2; fi
    if [ -z "${_vb_t-}" ] || ! _rt_rxclone "$_vb_t"; then printf 'contrib_pr_owned was called with _vb_t unset or not the clone: %s\n' "${_vb_t-}" >> "$_rt_w/bad"; return 2; fi   # plan D8
    return "$(cat "$_rt_w/owned.7")"
  }
  contrib_branch_owned() { printf 'reply called contrib_branch_owned: only the full contrib_pr_owned is its test: %s\n' "$*" >> "$_rt_w/bad"; return 0; }
  contrib_scan_reply() {   # <file> <clone> <base ref>: prints $_rt_w/scan.out and returns $_rt_w/scan.rc; never a real scan
    printf 'scan\n' >> "$_rt_w/order"
    printf '%s\n' "$*" >> "$_rt_w/scan.args"
    printf 'NOREPLACE=%s LAZY=%s\n' "${GIT_NO_REPLACE_OBJECTS-}" "${GIT_NO_LAZY_FETCH-}" >> "$_rt_w/scan.env"
    if [ "$#" -ne 3 ] || [ ! -r "$1" ] || ! _rt_rxclone "$2" || [ "$3" != refs/remotes/origin/main ]; then printf 'contrib_scan_reply argv is not: <readable file> <clone> refs/remotes/origin/main: %s\n' "$*" >> "$_rt_w/bad"; fi
    [ "$1" != "$_rt_file" ] || printf 'contrib_scan_reply was given the outbox path, not the private copy\n' >> "$_rt_w/bad"   # MUT-RP-SCANOUTBOX
    printf '%s\n' "$1" > "$_rt_w/scan.file"; cat "$1" > "$_rt_w/scan.copy" 2> /dev/null
    [ ! -e "$_rt_w/scan.touch" ] || printf '@late' >> "$_rt_file"   # the outbox file changes while the scan runs (RP-28)
    cat "$_rt_w/scan.out"
    return "$(cat "$_rt_w/scan.rc")"
  }
}

_rt_run() {   # [verb args after the PR and the name]: the verb in a subshell, cwd outside any clone, stdin /dev/null, TMPDIR in the cell; out, err, _rt_rc, _rt_p0
  _rt_logs > "$_rt_w/logs.before"
  _rt_p0=$(_rt_posts)
  (
    cd "$_rt_w" || exit 99
    TMPDIR="$_rt_w/tmp"; export TMPDIR
    # shellcheck disable=SC2086 # one function name
    [ -z "$_rt_unset" ] || unset -f $_rt_unset
    [ -z "$_rt_prefn" ] || "$_rt_prefn"
    contrib_reply_run "${_rt_cl:-$_rt_w/clone}" "$_rt_pr" "$_rt_name" "$@"
  ) > "$_rt_w/out" 2> "$_rt_w/err" < /dev/null
  _rt_rc=$?
}
_rt_rc_is() { [ "$_rt_rc" = "$1" ] || _rt_bad "rc $_rt_rc, wanted $1"; }
_rt_nogh() { [ ! -s "$_rt_w/gh.log" ] || _rt_bad "a forge call was made before the refusal: $(head -n 1 "$_rt_w/gh.log")"; }
_rt_post() {   # the checks every cell ends with: no wrong stub call, no scratch file left under TMPDIR, no lock left
  [ ! -s "$_rt_w/bad" ] || _rt_bad "a stub was called wrongly: $(head -n 1 "$_rt_w/bad")"
  [ -z "$(ls -A "$_rt_w/tmp" 2> /dev/null)" ] || _rt_bad "a scratch file or dir was left under TMPDIR"
  [ ! -e "$_rt_rr/replies/.lock" ] || _rt_bad "the replies lock was not dropped"
}
_rt_refused_core() {   # <keyword>: rc 2, ONE stderr line holding the keyword, no new POST
  _rt_rc_is 2
  _rt_ne=$(wc -l < "$_rt_w/err" | tr -d ' ')
  [ "$_rt_ne" = 1 ] || _rt_bad "stderr holds $_rt_ne lines, wanted one"
  grep -qF -- "$1" "$_rt_w/err" || _rt_bad "stderr lacks: $1 (first stderr line: $(head -n 1 "$_rt_w/err"))"
  [ "$(_rt_posts)" = "$_rt_p0" ] || _rt_bad "a refused run sent a POST"
  _rt_post
}
_rt_refused() {   # <keyword>: as above, and no line was added to any reply log
  _rt_refused_core "$1"
  _rt_logs | cmp -s - "$_rt_w/logs.before" || _rt_bad "a refused run wrote a reply log line"
}
_rt_posted() {   # rc 0 and exactly one POST
  _rt_rc_is 0
  [ "$(_rt_posts)" = 1 ] || _rt_bad "wanted exactly one POST, saw $(_rt_posts)"
  _rt_post
}

# ---- RP-1, RP-2: the mode, the host and contrib.conf (no forge call yet) ----
# RP-1. KILLS: MUT-RP-NOMODE (the kit_mode answer is not read), MUT-RP-MODELATE (a forge call before the mode check)
_t_rp1_mode() {   # <answer>
  _rt_go || return 0
  _rt_km_ans=$1
  _rt_run
  _rt_refused 'definite contributor'
  _rt_nogh
}
# RP-1. KILLS: MUT-RP-NOHOST (the host test dropped)
_t_rp1_host() {
  _rt_go || return 0
  git -C "$_rt_w/clone" remote set-url origin https://gitlab.com/team/repo.git > /dev/null 2>&1
  _rt_run
  _rt_refused 'github.com'
  _rt_nogh
}
# RP-2, RP-2b. The REAL contrib_conf_read (plan D2). KILLS: MUT-RP-NOCONF (contrib.conf never read), MUT-RP-CONFAFTERGH (read after the first forge call), MUT-RP-CONFOFF (the reader's answer ignored). `replies: on` and every other line outside the closed set read as off (library mutant MUT-CONFON)
_t_rp2() {   # <contrib.conf text>
  _rt_go || return 0
  printf '%s\n' "$1" > "$_rt_rr/contrib.conf"
  _rt_run
  _rt_refused 'replies are off'
  _rt_nogh
}
# RP-2d. KILLS: MUT-RP-CONFOFF (a symlinked contrib.conf read as absent: replies on)
_t_rp2_link() {
  _rt_go || return 0
  : > "$_rt_w/real.conf"
  ln -s "$_rt_w/real.conf" "$_rt_rr/contrib.conf" || { _rt_bad "fixture: ln failed"; return 0; }
  _rt_run
  _rt_refused 'replies are off'
  _rt_nogh
}
# RP-2c. KILLS: a conf reader that reads any present contrib.conf as off (MUT-RP-CONFOFF the other way), and the ready-go line read as a replies switch. Absence posts (every other posting cell); a file that holds only comments, blanks and `ready-go: always` (CR stripped) posts
_t_rp2c() {   # <contrib.conf text, with printf escapes and no %>
  _rt_go || return 0
  # shellcheck disable=SC2059 # the cell's own format, with no %
  printf "$1" > "$_rt_rr/contrib.conf"
  _rt_run
  _rt_posted
}

# ---- RP-3, RP-4: the PR and the account ----
# RP-3. KILLS: MUT-RP-NOOWNED (the ownership test dropped), MUT-RP-OWNEDRC2 (an unreadable ownership read as owned), MUT-RP-BRANCHOWNED (contrib_branch_owned asked instead: the stub files a bad line)
_t_rp3_owned() {   # <owned rc> <keyword>
  _rt_go || return 0
  printf '%s' "$1" > "$_rt_w/owned.7"
  _rt_run
  _rt_refused "$2"
}
# RP-3. KILLS: MUT-RP-CLOSEDOK (a closed or merged PR admitted)
_t_rp3_state() {   # <state> <merged>
  _rt_go || return 0
  _rt_pull "$1" "$2"
  _rt_run
  _rt_refused 'not open'
}
# RP-3. KILLS: MUT-RP-NOPULLREAD (a failed PR read taken as open and owned)
_t_rp3_noread() {
  _rt_go || return 0
  rm -f "$_rt_w/f/pulls_7"
  _rt_run
  _rt_refused 'cannot read PR'
}
# RP-4. KILLS: MUT-RP-NOLOGIN (the login check dropped), MUT-RP-EMPTYLOGIN (an empty login equals an empty pin value), MUT-RP-NOPINOK (a missing pin or key taken as a match)
_t_rp4() {   # <gh api user json> <pin text, or NOPIN>
  _rt_go || return 0
  printf '%s\n' "$1" > "$_rt_w/f/user"
  case "$2" in NOPIN) rm -f "$_rt_ck/pin" ;; *) printf '%s\n' "$2" > "$_rt_ck/pin" ;; esac
  _rt_run
  _rt_refused 'replies post from the agent account only'
}
# RP-4. KILLS: MUT-RP-USERFAILOK (a failed `gh api user` taken as a match)
_t_rp4_fail() {
  _rt_go || return 0
  : > "$_rt_w/f/fail.user"
  _rt_run
  _rt_refused 'cannot tell which account'
}

# ---- RP-5, RP-6: the reply target ----
# RP-5. KILLS: MUT-RP-TARGETANYPR (the comment's PR not compared), MUT-RP-TARGETSUFFIX (a substring or prefix match: pulls/17 taken for pulls/7)
_t_rp5_pr() {   # <PR number in the comment's pull_request_url>
  _rt_go || return 0
  _rt_cmt 55 "$1" MEMBER User
  _rt_run --in-reply-to 55
  _rt_refused 'belongs to another PR'
}
# RP-5. KILLS: MUT-RP-TARGETUNREAD (a comment that cannot be read taken as one on this PR)
_t_rp5_missing() {
  _rt_go || return 0
  rm -f "$_rt_w/f/pulls_comments_55"
  _rt_run --in-reply-to 55
  _rt_refused 'cannot read the reply target'
}
# RP-5. KILLS: MUT-RP-IDNOCHECK (the id is not held to ^[1-9][0-9]{0,19}$)
_t_rp5_id() {
  _rt_go || return 0
  for _rt_i in abc 0 012 1x -1 1.5 '' 123456789012345678901 '5 6' '../x'; do
    _rt_run --in-reply-to "$_rt_i"
    _rt_refused '--in-reply-to'
  done
  _rt_run --in-reply-to
  _rt_refused '--in-reply-to'
}
# RP-6. A bot follows the association rule like a person (Architect ruling M2, PR A: no Bot bypass). KILLS: MUT-RP-TRUSTDROP (the association filter dropped), MUT-RP-TRUSTCASE (the association matched case-insensitively), MUT-RP-BOTBYPASS (a Bot answered whatever its association: the NONE Bot and CONTRIBUTOR Bot rows)
_t_rp6() {   # <association> <user type>
  _rt_go || return 0
  _rt_cmt 55 7 "$1" "$2"
  _rt_run --in-reply-to 55
  _rt_refused 'not trusted'
}
# RP-6b. A bot or a person with a trusted association is answered. KILLS: MUT-RP-BOTUNTRUSTED (a Bot with a trusted association refused: every bot treated as untrusted), MUT-RP-TRUSTOWNER (OWNER, COLLABORATOR refused)
_t_rp6_ok() {   # <association> <user type>
  _rt_go || return 0
  _rt_cmt 55 7 "$1" "$2"
  _rt_run --in-reply-to 55
  _rt_posted
}
# TG-1. KILLS: MUT-RP-REPLYTOREPLY (a target that is itself a reply admitted: the forge would 422 and the file's sha256 would be burned)
_t_toreply() {
  _rt_go || return 0
  jq '. + {in_reply_to_id: 40}' "$_rt_w/f/pulls_comments_55" > "$_rt_w/f/x" && mv "$_rt_w/f/x" "$_rt_w/f/pulls_comments_55"
  _rt_run --in-reply-to 55
  _rt_refused 'itself a reply'
}

# ---- RP-7, RP-8, RP-9: the file ----
# RP-7. KILLS: MUT-RP-FOLLOWLINK (a symlink in the path followed: the file itself, or the outbox directory)
_t_rp7_link() {   # file | outbox
  _rt_go || return 0
  case "$1" in
    file) ln -s "$_rt_ob/r.md" "$_rt_ob/l.md"; _rt_name=l.md ;;
    outbox) mv "$_rt_ob" "$_rt_w/real_ob" && ln -s "$_rt_w/real_ob" "$_rt_ob" ;;
  esac
  _rt_run
  _rt_refused 'symlink'
}
# RP-7. KILLS: MUT-RP-NOLINKCOUNT (a file with two links admitted)
_t_rp7_nlink() {
  _rt_go || return 0
  ln "$_rt_ob/r.md" "$_rt_w/hardlink.md" || { _rt_bad "fixture: ln failed"; return 0; }
  _rt_run
  _rt_refused 'link count'
}
# RP-7. KILLS: MUT-RP-NOTREG (a directory taken as a file)
_t_rp7_reg() {
  _rt_go || return 0
  mkdir "$_rt_ob/d"; _rt_name=d
  _rt_run
  _rt_refused 'regular file'
}
# RP-7. KILLS: MUT-RP-NOKEYDIR (a file in another clone key's outbox read: the name resolves under outbox/<this key>/ only), MUT-RP-FOLLOWLINK for the missing file
_t_rp7_missing() {
  _rt_go || return 0
  mkdir -p "$_rt_rr/outbox/KEY2"; printf 'x\n' > "$_rt_rr/outbox/KEY2/other.md"
  _rt_name=other.md
  _rt_run
  _rt_refused 'regular file'
}
# RP-7. KILLS: MUT-RP-WALKFROMROOT (the symlink walk starts at <repo-root>: a link above it is never seen)
_t_rp7_above() {   # sparkwright | owner
  _rt_go || return 0
  case "$1" in
    sparkwright) mv "$_rt_w/home/.sparkwright" "$_rt_w/real_sw" && ln -s "$_rt_w/real_sw" "$_rt_w/home/.sparkwright" ;;
    owner) mv "$_rt_w/home/.sparkwright/repos/github.com/team" "$_rt_w/real_team" && ln -s "$_rt_w/real_team" "$_rt_w/home/.sparkwright/repos/github.com/team" ;;
  esac
  _rt_run
  _rt_refused 'symlink'
}
# the direct-call fixture for _rp_fdcopy and _rp_readonce: the run variables the verb would hold at that point
_rt_fdset() { _rp_d=$_rt_w/rd; mkdir -p "$_rp_d"; _rp_root=$_rt_rr; _rp_key=KEY1; _rp_home=$_rt_w/home; _rp_file=$_rt_ob/r.md; _rp_leaf=$_rp_file; _rp_pre=$(_rp_st3 "$_rp_file"); }   # _rp_pre: the path's identity before the open; _rp_leaf: the path the direct calls compare (the verb sets ./<leaf> inside the pinned directory)
_rt_fdrefused() {   # the direct call refused: rc 2, ONE stderr line holding 'changed while it was read', nothing left in the body copy
  _rt_rc_is 2
  [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "stderr does not hold exactly one line"
  grep -qF 'changed while it was read' "$_rt_w/err" || _rt_bad "stderr lacks: changed while it was read"
  [ ! -s "$_rp_d/body" ] || _rt_bad "the body copy was left holding bytes after the refusal"
}
# RP-29. KILLS: MUT-RP-NOFDCMP (the descriptor and the path not compared)
_t_rp29_differ() {
  _rt_need _rp_fdcopy || return 0
  _rt_scene || return 0; _rt_fdset
  printf 'other file\n' > "$_rt_ob/b.md"
  ( _rp_file=$_rt_ob/b.md; _rp_leaf=$_rp_file; _rp_fdcopy ) 3< "$_rt_ob/r.md" > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_fdrefused
}
# RP-29. KILLS: MUT-RP-NOPREID (the identity taken before the open is not compared: the path is replaced by a different regular file between that lstat and the open)
_t_rp29_preswap() {
  _rt_need _rp_fdcopy || return 0
  _rt_scene || return 0; _rt_fdset
  printf 'replacement\n' > "$_rt_w/new.md"; mv "$_rt_w/new.md" "$_rt_ob/r.md"
  ( _rp_fdcopy ) 3< "$_rt_ob/r.md" > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_fdrefused
}
# RP-29. KILLS: nothing alone. A link to the opened file is refused by the lstat compare, the -L test and the walk together; this cell is redundant with the -L and walk tests (MUT-RP-FDCMPLINK needs all three dropped), kept as a guard of the link case
_t_rp29_link() {
  _rt_need _rp_fdcopy || return 0
  _rt_scene || return 0; _rt_fdset
  ( mv "$_rt_ob/r.md" "$_rt_w/real.md"; ln -s "$_rt_w/real.md" "$_rt_ob/r.md"; _rp_fdcopy ) 3< "$_rt_ob/r.md" > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_fdrefused
}
# RP-29. KILLS: MUT-RP-READPATH (the copy reads the path: cat "$_rp_file")
_t_rp29_swap() {
  _rt_need _rp_fdcopy || return 0
  _rt_scene || return 0; _rt_fdset
  : > "$_rt_w/cat.log"
  ( printf 'NEWBYTES\n' > "$_rt_w/new.md"; mv "$_rt_w/new.md" "$_rt_ob/r.md"
    cat() { printf '%s\n' "$*" >> "$_rt_w/cat.log"; command cat "$@"; }
    _rp_fdcopy ) 3< "$_rt_ob/r.md" > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_fdrefused
  ! grep -qF NEWBYTES "$_rp_d/body" 2> /dev/null || _rt_bad "the copy holds the new bytes"
  ! grep -qF 'r.md' "$_rt_w/cat.log" || _rt_bad "the copy was read from the path, not from descriptor 3"
}
# RP-29. Guard of descriptor 3 after a refusal (MUT-RP-FDLEAK is equivalent now: the read runs in a subshell, so no mutant of the open can leak a descriptor to the caller)
_t_rp29_leak() {
  _rt_need _rp_readonce || return 0
  _rt_scene || return 0; _rt_fdset
  ln "$_rt_ob/r.md" "$_rt_w/hard.md" || { _rt_bad "fixture: ln failed"; return 0; }
  _rp_readonce 2> /dev/null
  _rt_rc=$?
  _rt_rc_is 2
  ( : <&3 ) 2> /dev/null && _rt_bad "descriptor 3 is still open in the calling shell after a refusal"
  [ ! -s "$_rp_d/body" ] || _rt_bad "the body copy was left holding bytes after the refusal"
}
# RP-29b. KILLS: MUT-RP-NOCWDPIN (the directory is not pinned: the file's directory swapped for a symlink to another directory holding a same-named file is read). _rp_walk is stubbed to rc 0 in the cell: it stands for the race where the link is gone again when the late walk runs, so only the cd -P pin can refuse
_t_rp29_cwd() {
  _rt_need _rp_readonce || return 0
  _rt_scene || return 0; _rt_fdset
  mv "$_rt_ob" "$_rt_w/real_ob" && mkdir "$_rt_w/other" && printf 'other dir bytes\n' > "$_rt_w/other/r.md" && ln -s "$_rt_w/other" "$_rt_ob" || { _rt_bad "fixture: swap failed"; return 0; }
  ( _rp_walk() { return 0; }; _rp_readonce ) > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_fdrefused
  ! grep -qF 'other dir bytes' "$_rp_d/body" 2> /dev/null || _rt_bad "the copy holds the bytes of the other directory's file"
}
# RP-29c. KILLS: MUT-RP-OPENFAILOK (the open-failure arm: the file deleted after the checks): rc 2, ONE line 'cannot read the file'
_t_rp29_gone() {
  _rt_need _rp_readonce || return 0
  _rt_scene || return 0; _rt_fdset
  rm -f "$_rt_ob/r.md"
  ( _rp_readonce ) > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_rc_is 2
  [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "stderr does not hold exactly one line"
  grep -qF 'cannot read the file' "$_rt_w/err" || _rt_bad "stderr lacks: cannot read the file"
}
# RP-8b. KILLS: MUT-RP-UNBOUNDEDCOPY (the copy reads the whole descriptor: a 5000-byte file is copied whole)
_t_rp8_bound() {
  _rt_need _rp_readonce || return 0
  _rt_scene || return 0; _rt_fdset
  awk 'BEGIN { for (i = 0; i < 5000; i++) printf "a" }' > "$_rt_ob/r.md"
  _rp_pre=$(_rp_st3 "$_rp_file")
  ( _rp_readonce ) > /dev/null 2> "$_rt_w/err"; _rt_rc=$?
  _rt_rc_is 0
  [ "$(wc -c < "$_rp_d/body" | tr -d ' ')" = 4097 ] || _rt_bad "the copy of a 5000-byte file holds $(wc -c < "$_rp_d/body" | tr -d ' ') bytes, wanted 4097"
}
# RP-8. KILLS: MUT-RP-EMPTYOK (an empty file posted), MUT-RP-SIZEOFF1 (the cap at 4097), MUT-RP-NOUTF8 (the UTF-8 test dropped), MUT-RP-UNBOUNDEDCOPY (a 5000-byte file is not refused as over 4096)
_t_rp8() {   # empty | big | big5000 | latin1
  _rt_go || return 0
  case "$1" in
    empty) : > "$_rt_file"; _rt_kw=empty ;;
    big) awk 'BEGIN { for (i = 0; i < 4097; i++) printf "a" }' > "$_rt_file"; _rt_kw=4096 ;;
    big5000) awk 'BEGIN { for (i = 0; i < 5000; i++) printf "a" }' > "$_rt_file"; _rt_kw=4096 ;;
    latin1) printf 'caf\351\n' > "$_rt_file"; _rt_kw='UTF-8' ;;
  esac
  _rt_run
  _rt_refused "$_rt_kw"
}
# RP-8. KILLS: MUT-RP-SIZEOFF1 (the cap at 4095: a file of exactly 4096 bytes refused)
_t_rp8_edge() {
  _rt_go || return 0
  awk 'BEGIN { for (i = 0; i < 4096; i++) printf "a" }' > "$_rt_file"
  _rt_run
  _rt_posted
}
# RP-9. KILLS: MUT-RP-NOSHAPOSTED (a posted sha256 not refused), MUT-RP-SHAONEKEY (only this clone key's log read)
_t_rp9() {   # <clone key whose log holds the post line>
  _rt_go || return 0
  _rt_seed "$1" 1799990000 5 "$(_rt_sha "$_rt_file")"
  _rt_run
  _rt_refused 'already posted'
}

# ---- RP-32, RP-33: the name (plan D4) ----
# RP-32. KILLS: MUT-RP-NAMEOK (a bad name form admitted), MUT-RP-NAMELEN (the 128 byte cap dropped). Nothing is posted, no log line is written, and the name is judged in refusal step 6 (after the forge reads: RP-23 pins the order)
_t_rp32_bad() {   # <the name, verbatim>
  _rt_go || return 0
  _rt_name=$1
  _rt_run
  _rt_refused 'outbox name'
}
# RP-32. KILLS: MUT-RP-NAMELEN (a 129-byte name admitted)
_t_rp32_long() {
  _rt_go || return 0
  _rt_name=$(awk 'BEGIN { for (i = 0; i < 129; i++) printf "a" }')
  _rt_run
  _rt_refused 'outbox name'
}
# RP-32. KILLS: MUT-RP-NAMEOK (a good name refused), MUT-RP-NOKEYDIR (the file is not read from <repo-root>/outbox/<clone key>/<name>): the posted body is that very file plus the footer
_t_rp32_good() {   # <name> [<name length filler>]
  _rt_go || return 0
  _rt_name=$1; _rt_file=$_rt_ob/$1
  printf 'A good name, resolved inside the outbox.\n' > "$_rt_file"
  cp "$_rt_file" "$_rt_w/orig"
  _rt_run
  _rt_posted
  _rt_expect "$_rt_w/orig" "$_rt_w/expect"
  cmp -s "$_rt_w/expect" "$_rt_w/post.body" || _rt_bad "the posted body is not the named outbox file plus the footer"
  cmp -s "$_rt_w/orig" "$_rt_w/scan.copy" || _rt_bad "the scan did not read the named outbox file's copy"
}
# RP-32. KILLS: MUT-RP-NAMELEN (the 128 byte edge off by one: exactly 128 bytes posts)
_t_rp32_edge() {
  _rt_go || return 0
  _rt_name=$(awk 'BEGIN { for (i = 0; i < 124; i++) printf "a"; printf ".md" }')
  [ "${#_rt_name}" = 127 ] && _rt_name="${_rt_name}x"
  _rt_file=$_rt_ob/$_rt_name
  printf 'A 128 byte name.\n' > "$_rt_file"
  _rt_run
  _rt_posted
}
# RP-33. KILLS: MUT-RP-NAMEOK (an outbox subdirectory reachable by name): a real subdirectory and a symlinked one are both refused by the name, and the directory itself is no file
_t_rp33() {
  _rt_go || return 0
  mkdir "$_rt_ob/sub" && printf 'x\n' > "$_rt_ob/sub/r.md" && ln -s "$_rt_ob/sub" "$_rt_ob/lnk" || { _rt_bad "fixture: sub failed"; return 0; }
  for _rt_nm in sub/r.md lnk/r.md ./sub/r.md sub/../r.md; do
    _rt_name=$_rt_nm
    _rt_run
    _rt_refused 'outbox name'
  done
  _rt_name=sub
  _rt_run
  _rt_refused 'regular file'
}

# ---- RP-10 .. RP-13: the body checks ----
# <printf format>: the outbox file's bytes (no % in any format)
_rt_body() {
  # shellcheck disable=SC2059 # the cell's own format (escapes, no %)
  printf "$1" > "$_rt_file"
}
# RP-10. KILLS: MUT-RP-NOSTRIPCHK (a body that stripping would change is posted)
_t_rp10() {   # <printf format>
  _rt_go || return 0
  _rt_body "$1"
  _rt_run
  _rt_refused 'control or format'
}
# RP-11. KILLS: MUT-RP-NOMENTION (the mention test dropped), MUT-RP-MENTIONWORD (only @word caught)
_t_rp11() {   # <printf format>
  _rt_go || return 0
  _rt_body "$1"
  _rt_run
  _rt_refused 'mention'
}
# RP-12. KILLS: MUT-RP-NOXREF (the cross-reference test dropped), MUT-RP-NOLINK (the link test dropped), MUT-RP-ALLOWPR (a link allowance passed: the PR's own URL admitted, E10)
_t_rp12() {   # <printf format> <keyword>
  _rt_go || return 0
  _rt_body "$1"
  _rt_run
  _rt_refused "$2"
}
# RP-12 source check. KILLS: MUT-RP-ALLOWPR (--allow-pr or any flag passed to contrib_has_link: the cross-reference screen hides it from every body cell)
_t_src_link() {
  _rtsl_f=$RP_SCRIPTS/contrib-reply.sh
  [ "$(grep -cE '^[[:space:]]+contrib_has_link ' "$_rtsl_f")" = 1 ] || _rt_bad "the verb does not hold exactly one contrib_has_link call line"
  [ "$(grep -cE '^[[:space:]]+contrib_has_link "[$]_rpbc_b" >' "$_rtsl_f")" = 1 ] || _rt_bad "the contrib_has_link call is not: contrib_has_link <copy> (one argument)"
}
# RP-12 positive. KILLS: MUT-RP-HASHANY (a # with no digit refused)
_t_rp12_ok() {
  _rt_go || return 0
  _rt_body 'C# and F# are fine, and so is 100%% of the plan.\n'
  _rt_run
  _rt_posted
}
# RP-13. KILLS: MUT-RP-SCANFINDOK (a finding posted), MUT-RP-SCANNOTRUNOK (a scan that did not run posted), MUT-RP-SCANRCIGNORED (the scan's rc ignored)
_t_rp13() {   # <scan output> <scan rc> [notrun]
  _rt_go || return 0
  printf '%s' "$1" > "$_rt_w/scan.out"; printf '%s' "$2" > "$_rt_w/scan.rc"
  _rt_run
  _rt_refused 'secret scan'
  if [ "${3-reword}" = notrun ]; then
    grep -qF 'the secret scan did not run' "$_rt_w/err" || _rt_bad "the refusal lacks: the secret scan did not run"
    grep -qF 'replies are off for this repo until the scan can run' "$_rt_w/err" || _rt_bad "the refusal lacks the not-run text: replies are off for this repo until the scan can run"
    ! grep -qF 'reword the reply' "$_rt_w/err" || _rt_bad "a scan that did not run was told to reword the reply"
  else
    grep -qF 'a team allowlist does not apply: reword the reply' "$_rt_w/err" || _rt_bad "the refusal lacks the remedy: reply scans use the kit's default rules, so a team allowlist does not apply: reword the reply"
  fi
}

# ---- RP-14, RP-15: the rates (the clock is 1800000000: the hour starts at 1799996400, the day at 1799913600) ----
# RP-14. KILLS: MUT-RP-NOHOURLIMIT (no per-PR hourly limit), MUT-RP-HOURONEKEY (one clone key's log only), MUT-RP-HOURALLPR (the count not per PR), MUT-RP-HOUREDGE (the window edge not counted, or a post just outside it counted)
_t_rp14() {   # <PR 7 posts in KEY1> <PR 7 posts in KEY2> <PR 8 posts in KEY1> <epoch of every seeded post> <refuse|post>
  _rt_go || return 0
  _rt_seedn KEY1 "$1" "$4" 7; _rt_seedn KEY2 "$2" "$4" 7; _rt_seedn KEY1 "$3" "$4" 8
  _rt_run
  if [ "$5" = refuse ]; then _rt_refused 'per hour'; else _rt_posted; fi
}
# RP-15. KILLS: MUT-RP-NODAYLIMIT (no daily limit), MUT-RP-DAYEDGE (the window edge off by one)
_t_rp15() {   # <posts across PRs 101 and 102, both keys> <epoch of every seeded post> <refuse|post>
  _rt_go || return 0
  _rt_seedn KEY1 $(($1 - $1 / 2)) "$2" 101; _rt_seedn KEY2 $(($1 / 2)) "$2" 102
  _rt_run
  if [ "$3" = refuse ]; then _rt_refused 'per day'; else _rt_posted; fi
}
# RP-29. KILLS: MUT-RP-NOLOCK (no lock taken), MUT-RP-LOCKSTOLEN (a fresh live lock broken)
_t_rp29() {
  _rt_go || return 0
  contrib_lock_take "$_rt_rr/replies/.lock" || { _rt_bad "fixture: cannot take the lock"; return 0; }
  _rt_run
  [ -d "$_rt_rr/replies/.lock" ] || _rt_bad "the held lock was removed by the refused run"
  contrib_lock_drop "$_rt_rr/replies/.lock"
  _rt_refused 'another reply is running'
}
_rt_ov_lockargs() {   # records the lock's argv, then takes it as the library does (pid and epoch files)
  contrib_lock_take() {
    printf '%s\n' "$*" >> "$_rt_w/lock.args"
    mkdir "$1" || return 1
    printf '%s\n' "$$" > "$1/pid"; printf '%s\n' 1800000000 > "$1/epoch"
  }
}
# LK-1. KILLS: MUT-RP-LOCK60 (the reply takes the lock with the default stale window)
_t_lock600() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_lockargs
  _rt_run
  _rt_posted
  [ "$(cat "$_rt_w/lock.args" 2> /dev/null)" = "$_rt_rr/replies/.lock 600" ] || _rt_bad "contrib_lock_take argv is not: <repo-root>/replies/.lock 600 (got: $(cat "$_rt_w/lock.args" 2> /dev/null))"
}
_rt_ov_race() {   # a racing reply lands between the first checks and the lock: it takes the lock for the verb and seeds the log
  contrib_lock_take() {
    [ "${2-}" = 600 ] || printf 'contrib_lock_take was not given the 600 s window: %s\n' "$*" >> "$_rt_w/bad"
    mkdir "$1" || return 1
    printf '%s\n' "$$" > "$1/pid"; printf '%s\n' 1800000000 > "$1/epoch"
    case "$_rt_race" in
      rate) _rt_seedn KEY2 5 1799999000 7 ;;
      sha) _rt_seed KEY2 1799999000 9 "$(_rt_sha "$_rt_file")" ;;
    esac
    return 0
  }
}
# RP-30. KILLS: MUT-RP-NORECHECK (the rate and the sha256 not checked again under the lock)
_t_rp30() {   # rate | sha
  _rt_go || return 0
  _rt_race=$1; _rt_prefn=_rt_ov_race
  _rt_run
  if [ "$1" = rate ]; then _rt_refused_core 'per hour'; else _rt_refused_core 'already posted'; fi
  _rt_logs | grep -v '^post [0-9]* [^ ]* [0-9]* - [0-9a-f]*$' | grep -q . && _rt_bad "the log holds a line that is not a seeded post"
  [ "$(_rt_logs | wc -l | tr -d ' ')" = "$([ "$1" = rate ] && echo 5 || echo 1)" ] || _rt_bad "the verb added a log line after the race"
}

# ---- RP-16 .. RP-19, RP-24 .. RP-28, EN-1: the post ----
# RP-16. KILLS: MUT-RP-NOFOOTER (the footer dropped), MUT-RP-FOOTERTEXT (a changed footer text), MUT-RP-FILECHANGED (the outbox file altered)
_t_rp16() {
  _rt_go || return 0
  cp "$_rt_file" "$_rt_w/orig"
  _rt_run
  _rt_posted
  _rt_expect "$_rt_w/orig" "$_rt_w/expect"
  cmp -s "$_rt_w/expect" "$_rt_w/post.body" || _rt_bad "the posted body is not the file plus the footer (LF, ---, LF, the footer line, no final LF), byte for byte"
  tail -n 1 "$_rt_w/post.body" | grep -qxF -- "$_rt_foot" || _rt_bad "the last line of the posted body is not the footer line"
  cmp -s "$_rt_w/orig" "$_rt_file" || _rt_bad "the outbox file was changed by the verb"
}
# RP-17. KILLS: MUT-RP-MISMATCHOK (a read-back mismatch answered rc 0), MUT-RP-DELETEONMISMATCH (a comment deleted or edited after a mismatch)
_t_rp17() {
  _rt_go || return 0
  : > "$_rt_w/rb.mismatch"
  _rt_run
  _rt_rc_is 1
  [ "$(_rt_posts)" = 1 ] || _rt_bad "wanted exactly one POST, saw $(_rt_posts)"
  grep -qiE 'DELETE|PATCH' "$_rt_w/gh.log" && _rt_bad "a comment was deleted or edited after the mismatch"
  grep -qxF "result $(_rt_sha "$_rt_file") 900 mismatch" "$_rt_rr/replies/KEY1/log" || _rt_bad "the log has no line: result <sha256> 900 mismatch"
  _rt_post
}
# RP-18. KILLS: MUT-RP-RETRY (a second POST after the send failed), MUT-RP-UNKNOWNRC (rc not 3, or no unknown line)
_t_rp18() {
  _rt_go || return 0
  : > "$_rt_w/send.fail"
  _rt_run
  _rt_rc_is 3
  [ "$(_rt_posts)" = 1 ] || _rt_bad "wanted exactly one POST after a failed send, saw $(_rt_posts)"
  cat "$_rt_w/out" "$_rt_w/err" | grep -qF 'unknown, check the PR' || _rt_bad "no line: unknown, check the PR"
  grep -qxF "result $(_rt_sha "$_rt_file") - unknown" "$_rt_rr/replies/KEY1/log" || _rt_bad "the log has no line: result <sha256> - unknown"
  grep -qF 'comments/900' "$_rt_w/gh.log" && _rt_bad "a read-back was attempted for a send whose result is unknown"
  _rt_post
}
# RP-19. KILLS: MUT-RP-LOGAFTER (the post line written after the send), MUT-RP-LOGSHAPE (another field order or shape), MUT-RP-LOG0644 (the log not mode 0600)
_t_rp19() {   # plain | reply
  _rt_go || return 0
  _rt_h=$(_rt_sha "$_rt_file")
  if [ "$1" = reply ]; then _rt_irt=55; _rt_run --in-reply-to 55; else _rt_irt=-; _rt_run; fi
  _rt_posted
  _rt_lf="$_rt_rr/replies/KEY1/log"
  _rt_l1="post 1800000000 2027-01-15T08:00:00Z 7 $_rt_irt $_rt_h"
  [ "$(sed -n 1p "$_rt_lf")" = "$_rt_l1" ] || _rt_bad "log line 1 is not: $_rt_l1"
  [ "$(sed -n 2p "$_rt_lf")" = "result $_rt_h 900 posted" ] || _rt_bad "log line 2 is not: result <sha256> 900 posted"
  [ "$(wc -l < "$_rt_lf" | tr -d ' ')" = 2 ] || _rt_bad "the log does not hold exactly two lines"
  [ "$(cat "$_rt_w/log.at-send")" = "$_rt_l1" ] || _rt_bad "at the send the log did not hold exactly the post line (O10: written before the send)"
  [ "$(ls -ld "$_rt_lf" | cut -c1-10)" = '-rw-------' ] || _rt_bad "the log is not mode 0600"
}
# RP-24. KILLS: MUT-RP-NOPOSTLINE (the post line written only after a good read-back, so a sent-unknown file posts twice)
_t_rp24() {
  _rt_go || return 0
  : > "$_rt_w/send.fail"
  _rt_run
  _rt_rc_is 3
  rm -f "$_rt_w/send.fail"
  _rt_run
  _rt_refused 'already posted'
  [ "$(_rt_posts)" = 1 ] || _rt_bad "the same file was POSTed again after an unknown result"
}
# RP-25. KILLS: MUT-RP-ENDPOINT (the wrong POST path), MUT-RP-READBACKKIND (the wrong read-back path)
_t_rp25() {   # with | without
  _rt_go || return 0
  if [ "$1" = with ]; then _rt_p=repos/team/repo/pulls/7/comments/55/replies; _rt_g=repos/team/repo/pulls/comments/900; _rt_run --in-reply-to 55
  else _rt_p=repos/team/repo/issues/7/comments; _rt_g=repos/team/repo/issues/comments/900; _rt_run
  fi
  _rt_posted
  [ "$(cat "$_rt_w/post.log")" = "$_rt_p" ] || _rt_bad "the POST path is not $_rt_p"
  grep -qxF "api --hostname github.com $_rt_g" "$_rt_w/gh.log" || _rt_bad "no read-back GET: api --hostname github.com $_rt_g"
}
# RP-26. KILLS: MUT-RP-BODYTRIM (the file's bytes changed), MUT-RP-BODYENC (multibyte text altered), MUT-RP-FOOTERSEP (no separating LF after a copy with no final LF, or a second blank line after a copy that ends in LF)
_t_rp26() {   # nolf | lf
  _rt_go || return 0
  if [ "$1" = lf ]; then printf 'caf\303\251 \342\200\224 two\nlast line\n' > "$_rt_file"
  else printf 'caf\303\251 \342\200\224 two\nlines, no final LF' > "$_rt_file"
  fi
  cp "$_rt_file" "$_rt_w/orig"
  _rt_run
  _rt_posted
  _rt_expect "$_rt_w/orig" "$_rt_w/expect"
  cmp -s "$_rt_w/expect" "$_rt_w/post.body" || _rt_bad "the posted body is not the file's bytes, one LF only if the file lacks a final LF, then LF, ---, LF, the footer line, byte for byte"
  _rt_ln=$(wc -l < "$_rt_w/post.body" | tr -d ' ')
  [ "$(sed -n "${_rt_ln}p" "$_rt_w/post.body")" = '---' ] || _rt_bad "the line before the footer line is not ---"
  [ -z "$(sed -n "$((_rt_ln - 1))p" "$_rt_w/post.body")" ] || _rt_bad "no blank line before ---"
  [ -n "$(sed -n "$((_rt_ln - 2))p" "$_rt_w/post.body")" ] || _rt_bad "more than one blank line before ---"
}
# RP-31. KILLS: MUT-RP-READBACKFAILOK (a failed read-back after a good POST answered rc 0 or 1)
_t_rp31() {
  _rt_go || return 0
  : > "$_rt_w/f/fail.issues_comments_900"
  _rt_run
  _rt_rc_is 3
  [ "$(_rt_posts)" = 1 ] || _rt_bad "wanted exactly one POST, saw $(_rt_posts)"
  cat "$_rt_w/out" "$_rt_w/err" | grep -qF 'unknown, check the PR' || _rt_bad "no line: unknown, check the PR"
  grep -qxF "result $(_rt_sha "$_rt_file") 900 unknown" "$_rt_rr/replies/KEY1/log" || _rt_bad "the log has no line: result <sha256> 900 unknown"
  _rt_post
}
# RP-27. KILLS: MUT-RP-BODYARGV (the body on argv: -f body=..., --field, -F)
_t_rp27() {
  _rt_go || return 0
  printf 'BODY-MARKER-27 hello\n' > "$_rt_file"
  _rt_run
  _rt_posted
  grep -qF 'BODY-MARKER-27' "$_rt_w/gh.log" && _rt_bad "the body is on a forge client argv"
  awk 'NF == 6 && $1 == "api" && $2 == "--method" && $3 == "POST" && $5 == "--input" { ok = 1 } END { exit ok ? 0 : 1 }' "$_rt_w/post.args" || _rt_bad "the POST argv is not: api --method POST <path> --input <file>"
  case "$(cat "$_rt_w/post.input")" in "$_rt_rr"/*) _rt_bad "the --input file is under the repo root, not a private scratch dir" ;; esac
}
# RP-28. KILLS: MUT-RP-READTWICE (a check or the post reads the outbox path again: the file changed after the copy)
_t_rp28() {
  _rt_go || return 0
  cp "$_rt_file" "$_rt_w/orig"
  : > "$_rt_w/scan.touch"
  _rt_run
  _rt_posted
  _rt_expect "$_rt_w/orig" "$_rt_w/expect"
  cmp -s "$_rt_w/expect" "$_rt_w/post.body" || _rt_bad "the posted body is not the copy the checks read (the outbox file changed during the scan)"
  cmp -s "$_rt_w/orig" "$_rt_w/scan.copy" || _rt_bad "the scan did not read the first copy"
  grep -qxF "post 1800000000 2027-01-15T08:00:00Z 7 - $(_rt_sha "$_rt_w/orig")" "$_rt_rr/replies/KEY1/log" || _rt_bad "the logged sha256 is not the copy's"
}
# EN-1. KILLS: MUT-RP-NOENV15 (GIT_NO_REPLACE_OBJECTS or GIT_NO_LAZY_FETCH not exported before the scan), MUT-RP-HARDENLATE (harden after the first forge call), MUT-RP-GLINITLATE (_ce_gl_init after harden)
_t_en1() {
  _rt_go || return 0
  _rt_run
  _rt_posted
  grep -qxF 'NOREPLACE=1 LAZY=1' "$_rt_w/scan.env" || _rt_bad "the scan did not see GIT_NO_REPLACE_OBJECTS=1 and GIT_NO_LAZY_FETCH=1"
  [ "$(sed -n 1p "$_rt_w/order")" = gl_init ] && [ "$(sed -n 2p "$_rt_w/order")" = harden ] || _rt_bad "the first acts are not _ce_gl_init then contrib_harden: $(head -n 2 "$_rt_w/order" | tr '\n' ' ')"
  awk '$1 == "km" && !k { k = NR } $1 == "gh" && !g { g = NR } END { exit (k && g && k < g) ? 0 : 1 }' "$_rt_w/order" || _rt_bad "the mode check did not come before the first forge call"
}

# ---- RP-23: the order of the refusals (two faults at once; the earlier check names itself) ----
# RP-23. KILLS: MUT-RP-ORDER for these neighbouring pairs: conf/file, mode/conf, owned/login, login/file, login/target, file/body, mention/xref, scan/rate, target/file, content/body (UTF-8 before the @), strip/mention, xref/link, link/scan
_t_rp23() {   # <variant>
  _rt_go || return 0
  case "$1" in
    conf) printf 'replies: off\n' > "$_rt_rr/contrib.conf"; _rt_name=bad/name; _rt_kw='replies are off' ;;
    mode) printf 'replies: off\n' > "$_rt_rr/contrib.conf"; _rt_km_ans=adopted; _rt_kw='definite contributor' ;;
    owned) printf '1' > "$_rt_w/owned.7"; printf '{"login":"alice-person"}\n' > "$_rt_w/f/user"; _rt_kw="not one of this agent's PRs" ;;
    login) printf '{"login":"alice-person"}\n' > "$_rt_w/f/user"; _rt_name=bad/name; _rt_kw='replies post from the agent account only' ;;
    target) printf '{"login":"alice-person"}\n' > "$_rt_w/f/user"; _rt_cmt 55 8 MEMBER User; _rt_kw='replies post from the agent account only' ;;
    file) printf '@x\n' > "$_rt_ob/bad.md"; _rt_name=bad/name; _rt_kw='outbox name' ;;
    mention) printf '@a #12\n' > "$_rt_file"; _rt_kw='mention' ;;
    scan) _rt_seedn KEY1 5 1799999000 7; printf '1 findings\n' > "$_rt_w/scan.out"; _rt_kw='secret scan' ;;
    target2) _rt_cmt 55 7 NONE User; _rt_name=bad/name; _rt_kw='not trusted' ;;
    copy) printf 'caf\351 @x\n' > "$_rt_file"; _rt_kw='UTF-8' ;;
    strip) printf 'a\342\200\213 @x\n' > "$_rt_file"; _rt_kw='control or format' ;;
    xref) printf '#12 http://x\n' > "$_rt_file"; _rt_kw='cross-reference' ;;
    link) printf 'http://x\n' > "$_rt_file"; printf '1 findings\n' > "$_rt_w/scan.out"; _rt_kw='link' ;;
  esac
  case "$1" in target|target2) _rt_run --in-reply-to 55 ;; *) _rt_run ;; esac
  _rt_refused "$_rt_kw"
}

# ---- IF-1, SM-1 ----
# IF-1. KILLS: MUT-RP-NOIFCHECK (a missing consumed function not noticed), MUT-RP-IFAFTERGH (the check after the first forge call)
_t_if1() {
  for _rt_f in contrib_fnscrub _ce_gl_init contrib_harden contrib_pr_owned contrib_conf_read contrib_clone_key contrib_repo_root kit_remote kit_remote_url _rt_km contrib_trusted contrib_utf8_ok contrib_strip_changes contrib_has_mention contrib_has_xref contrib_has_link contrib_scan_reply contrib_posts_since contrib_sha_posted contrib_lock_take contrib_lock_drop; do
    _rt_go || return 0
    find "$_rt_w/home" | LC_ALL=C sort > "$_rt_w/snap.before"
    _rt_unset=$_rt_f
    _rt_run
    _rt_refused "a required function is not defined: $_rt_f"
    _rt_nogh
    find "$_rt_w/home" | LC_ALL=C sort | cmp -s - "$_rt_w/snap.before" || _rt_bad "$_rt_f missing: a file or dir was written under the home"
    [ -z "$_rt_why" ] || { _rt_why="$_rt_f missing: $_rt_why"; return 0; }
  done
}
# SM-1. KILLS: MUT-RP-SEAMENV (a seam written ${RP_GH_FN:-gh}, read from the environment), MUT-RP-ENTRYMISSING (the entry or _ci_now not defined at file scope)
_t_sm1() {
  _rt_dir; _rt_w=$_rt_d
  mkdir "$_rt_w/s" && cp -R "$RP_SCRIPTS/." "$_rt_w/s/" || { _rt_bad "fixture: cannot copy the scripts"; return 0; }
  cat > "$_rt_w/s/probe.sh" <<'PROBE'
cd "$1" || exit 9
. ./contrib-reply.sh
r=''
[ "$RP_GH_FN" = gh ] || r="$r gh-var=$RP_GH_FN"
[ "$CR_GH_FN" = gh ] || r="$r cr-gh-var=$CR_GH_FN"
[ "$CE_GH_FN" = gh ] || r="$r ce-gh-var=$CE_GH_FN"
[ "$KIT_MODE_FN" = kit_mode ] || r="$r mode-var=$KIT_MODE_FN"
[ "$RP_SCRIPTS" = "$(cd "$1" && pwd)" ] || r="$r scripts-var=$RP_SCRIPTS"
for f in contrib_reply_run _rp_main _ci_now; do
  command -v "$f" > /dev/null 2>&1 || r="$r undefined:$f"
done
printf 'result:%s\n' "$r"
PROBE
  _rt_o=$(env RP_GH_FN=evil CR_GH_FN=evil CE_GH_FN=evil KIT_MODE_FN=evil RP_SCRIPTS=/nonexistent sh "$_rt_w/s/probe.sh" "$_rt_w/s" 2>&1 | tail -n 1)
  [ "$_rt_o" = 'result:' ] || _rt_bad "an environment seam took effect, or the entry or a seam function is not defined at file scope: $_rt_o"
}

# ---- the seat-fix cells (pin, reply log, host, target, trap, entry, IF-2) ----
_rt_ov_dotkey() { contrib_clone_key() { printf '%s' .hid; }; }
_rt_ov_keyfail() { contrib_clone_key() { return 2; }; }
# PIN-3. KILLS: MUT-RP-DOTKEY (a pin key that starts with a dot admitted)
_t_pin_dot() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_dotkey
  _rt_run
  _rt_refused 'pin key'
  _rt_nogh
}
# PIN-4. KILLS: MUT-RP-KEYRC (a clone key that could not be made taken as an empty key)
_t_pin_fail() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_keyfail
  _rt_run
  _rt_refused 'pin key'
  _rt_nogh
}
# PIN-2. KILLS: MUT-RP-PINLINK (no symlink walk over the pin's path)
_t_pin_link() {   # dir | pin
  _rt_go || return 0
  case "$1" in
    dir) mv "$_rt_w/home/.sparkwright/clones" "$_rt_w/real_clones" && ln -s "$_rt_w/real_clones" "$_rt_w/home/.sparkwright/clones" ;;
    pin) mv "$_rt_ck/pin" "$_rt_w/real.pin" && ln -s "$_rt_w/real.pin" "$_rt_ck/pin" ;;
  esac
  _rt_run
  _rt_refused 'symlink'
  _rt_nogh
}
_rt_ov_ky() { contrib_repo_root() { printf '%s' "$_rt_ky"; }; }
# KY-1 [pa]. KILLS: MUT-RP-DOTSEG (a . or .. segment in the repo key admitted), and a root that is not <home>/.sparkwright/repos/github.com/<owner>/<repo>. The root reaches the verb through contrib_repo_root's answer
_t_ky1() {   # <the root contrib_repo_root answers: a path after $_rt_w/home/.sparkwright/repos/github.com/, or an absolute path>
  _rt_go || return 0
  case "$1" in /*) _rt_ky=$1 ;; *) _rt_ky="$_rt_w/home/.sparkwright/repos/github.com/$1" ;; esac
  _rt_prefn=_rt_ov_ky
  _rt_run
  _rt_rc_is 2
  [ -s "$_rt_w/err" ] || _rt_bad "no refusal line on stderr"
  _rt_nogh
  _rt_post
}
# LG-1. KILLS: MUT-RP-LOGLINK (a link in replies, replies/<key> or the log followed), MUT-RP-LOGNOTREG (a log with two links admitted)
_t_log_link() {   # replies | key | log | devnull | hard
  _rt_go || return 0
  case "$1" in
    replies) mv "$_rt_rr/replies" "$_rt_w/real_replies" && ln -s "$_rt_w/real_replies" "$_rt_rr/replies" ;;
    key) mv "$_rt_rr/replies/KEY1" "$_rt_w/real_key" && ln -s "$_rt_w/real_key" "$_rt_rr/replies/KEY1" ;;
    log) : > "$_rt_w/real.log" && ln -s "$_rt_w/real.log" "$_rt_rr/replies/KEY1/log" ;;
    devnull) ln -s /dev/null "$_rt_rr/replies/KEY1/log" ;;
    hard) : > "$_rt_rr/replies/KEY1/log" && ln "$_rt_rr/replies/KEY1/log" "$_rt_w/hard.log" ;;
  esac
  _rt_run
  _rt_refused 'reply log'
}
# LG-2 (security L2, re-pinned: the verb no longer chmods, because a chmod follows a link). An existing 0644 log is LEFT ALONE: the post goes through, the log's mode stays 0644 (the verb makes a new log 0600, RP-19, and never changes an old one's mode).
# KILLS: MUT-RP-LOGCHMOD (a chmod 600 back after the append: it follows a link planted in the window, and rewrites a mode the person set)
_t_log_mode() {
  _rt_go || return 0
  : > "$_rt_rr/replies/KEY1/log"; chmod 644 "$_rt_rr/replies/KEY1/log"
  _rt_run
  _rt_posted
  [ "$(ls -ld "$_rt_rr/replies/KEY1/log" | cut -c1-10)" = '-rw-r--r--' ] || _rt_bad "an existing 0644 log's mode was changed (the verb never chmods)"
  [ "$(wc -l < "$_rt_rr/replies/KEY1/log" | tr -d ' ')" = 2 ] || _rt_bad "the existing log does not hold the post and result lines"
}
_rt_ov_flip() {   # the ownership flips to not-owned the moment the lock is taken (a teammate pushed in the scan, rate and lock window); the lock is taken as the library does
  contrib_lock_take() {
    mkdir "$1" || return 1
    printf '%s\n' "$$" > "$1/pid"; printf '%s\n' 1800000000 > "$1/epoch"
    printf '1' > "$_rt_w/owned.7"
    return 0
  }
}
# OW-2 (security L1). KILLS: MUT-RP-NOOWNEDRECHECK (the ownership read once, before the lock): nothing is posted, no log line, the lock is dropped, and the ownership test ran twice
_t_owned_flip() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_flip
  _rt_run
  _rt_refused "not one of this agent's PRs"
  [ "$(grep -c '^owned$' "$_rt_w/order")" = 2 ] || _rt_bad "the ownership test did not run twice (once before the lock, once under it)"
}
# A link planted when the lock is taken would be refused by _rp_rates first (contrib_posts_since reads the logs and refuses a link: "cannot count the replies"), so it is planted at the under-lock sha256 re-check, which comes after the rates and before the log re-check
_rt_ov_lnk() {
  contrib_sha_posted() {
    [ -d "$_rt_rr/replies/.lock" ] || return 1
    [ -L "$_rt_rr/replies/KEY1/log" ] || { : > "$_rt_w/real.log"; ln -s "$_rt_w/real.log" "$_rt_rr/replies/KEY1/log"; }
    return 1
  }
}
# LG-3 (security L2). KILLS: MUT-RP-NOLOGRECHECK (the log path walked once, before the lock): nothing is posted, the link's target is not appended to, the lock is dropped
_t_log_flip() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_lnk
  _rt_run
  _rt_refused 'reply log'
  [ ! -s "$_rt_w/real.log" ] || _rt_bad "the verb appended through a link planted after the first check"
}
_rt_ov_dropgh() {   # a hardening that drops the forge client from the tool list
  contrib_harden() {
    printf 'harden\n' >> "$_rt_w/order"
    _ce_hd_t=$_rt_w/clone; _ce_hd_drop=gh
    return 0
  }
}
# HD-1 (review m2, security I2). KILLS: MUT-RP-NOGHDROP (only jq and git checked against the drop list): rc 2, ONE line naming gh, no forge call
_t_gh_drop() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_dropgh
  _rt_run
  _rt_refused 'gh is not available here'
  _rt_nogh
}
_rt_ov_lcall() { LC_ALL=en_US.UTF-8; export LC_ALL; }
# LC-1 (security I4). KILLS: MUT-RP-NOLCALL (the verb leaves the caller's locale in force): every forge call sees LC_ALL=C. Static leg: the assignment comes before the first check
_t_lcall() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_lcall
  _rt_run
  _rt_posted
  [ -s "$_rt_w/gh.lc" ] || _rt_bad "no forge call was logged"
  [ "$(sort -u "$_rt_w/gh.lc")" = C ] || _rt_bad "a forge call saw LC_ALL=$(sort -u "$_rt_w/gh.lc" | head -n 1), wanted C"
  _rt_lc1=$(_rt_ln '^[[:space:]]*LC_ALL=C; export LC_ALL')
  _rt_lc2=$(_rt_ln '_rp_args "[$]@" [|][|] return 2')
  { [ -n "$_rt_lc1" ] && [ -n "$_rt_lc2" ] && [ "$_rt_lc1" -lt "$_rt_lc2" ]; } || _rt_bad "LC_ALL=C is not set before the first check (_rp_args)"
}
# GH-1. KILLS: MUT-RP-GHENV (GH_HOST, GH_REPO or GH_ENTERPRISE_TOKEN reach the forge client); a call without --hostname github.com is flagged by the stub (MUT-RP-NOHOSTNAME)
_t_gh_env() {
  _rt_go || return 0
  GH_HOST=evil.example; GH_REPO=evil/x; GH_ENTERPRISE_TOKEN=tok
  export GH_HOST GH_REPO GH_ENTERPRISE_TOKEN
  _rt_run
  unset GH_HOST GH_REPO GH_ENTERPRISE_TOKEN
  _rt_posted
  [ -s "$_rt_w/gh.env" ] || _rt_bad "no forge call was logged"
  ! grep -qvx 'GH_HOST= GH_REPO= GH_ENTERPRISE_TOKEN=' "$_rt_w/gh.env" || _rt_bad "the stub saw a GH_HOST, GH_REPO or GH_ENTERPRISE_TOKEN: $(grep -vx 'GH_HOST= GH_REPO= GH_ENTERPRISE_TOKEN=' "$_rt_w/gh.env" | head -n 1)"
}
# UN-1. KILLS: MUT-RP-UNKNOWNAPPEND (a failed `result ... unknown` append unsilenced, or its rc taken): the line on stdout still prints, rc stays 3, stderr stays empty
_t_unk_append() {
  _rt_go || return 0
  : > "$_rt_w/send.fail"; : > "$_rt_w/send.ro"
  _rt_run
  _rt_rc_is 3
  grep -qF 'unknown, check the PR' "$_rt_w/out" || _rt_bad "no stdout line: unknown, check the PR"
  [ ! -s "$_rt_w/err" ] || _rt_bad "stderr holds text after a failed log append: $(head -n 1 "$_rt_w/err")"
}
# TR-1. KILLS: MUT-RP-NOTRAP (a TERM leaves the scratch dir or the lock): the verb's own subshell is killed at the named stage
_rt_tstage=''
_rt_ov_term() {
  case "$_rt_tstage" in
    body) _rp_bodychk() { sh -c 'kill -TERM $PPID'; return 0; } ;;
    lock) _rp_build() { sh -c 'kill -TERM $PPID'; return 0; } ;;
  esac
}
_t_trap() {   # body (no lock yet) | lock (the lock is held)
  _rt_go || return 0
  _rt_tstage=$1; _rt_prefn=_rt_ov_term
  _rt_run
  _rt_rc_is 143
  [ "$(_rt_posts)" = "$_rt_p0" ] || _rt_bad "a POST was sent"
  _rt_post
}
# EN-2. A scripts copy with no contrib-evidence.sh: the HEAD refuses with its own line (not IF-1's different text), rc 2, ONE stderr line, nothing posted.
# KILLS: MUT-RP-FNSCRUBNOGUARD (the presence test dropped: the shell adds its own "not found" line, so two lines), and the head's absence (IF-1 words its own refusal "is not defined: contrib_fnscrub", so the exact line below reds). It does NOT pin the ORDER of the head against the libraries: EN-4 and EN-5 do
_t_en2() {
  _rt_go || return 0
  mkdir -p "$_rt_w/sx" || { _rt_bad "fixture: mkdir failed"; return 0; }
  for _rt_f2 in "$RP_SCRIPTS"/*.sh; do
    case "${_rt_f2##*/}" in contrib-evidence.sh|contrib-ready.sh) ;; *) cp "$_rt_f2" "$_rt_w/sx/" ;; esac
  done
  ( cd "$_rt_w" && sh "$_rt_w/sx/contrib-reply.sh" 7 "$_rt_name" ) > "$_rt_w/out" 2> "$_rt_w/err" < /dev/null; _rt_rc=$?
  _rt_rc_is 2
  [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "stderr does not hold exactly one line"
  grep -qxF 'contrib reply: a required function is not defined or failed: contrib_fnscrub' "$_rt_w/err" || _rt_bad "stderr is not the head's line: contrib reply: a required function is not defined or failed: contrib_fnscrub"
  [ ! -s "$_rt_w/post.log" ] || _rt_bad "a POST was sent"
}
_rt_ln() {   # <ERE>: the number of the first non-comment line of the code region (above SELFTEST BEGINS) that matches; prints nothing when none does
  awk -v re="$1" '/^# ==== SELFTEST BEGINS/ { exit } /^[[:space:]]*#/ { next } $0 ~ re { print NR; exit }' "$RP_SCRIPTS/contrib-reply.sh"
}
_rt_lnc() {   # <ERE>: how many non-comment lines of the code region match
  awk -v re="$1" '/^# ==== SELFTEST BEGINS/ { exit } /^[[:space:]]*#/ { next } $0 ~ re { n++ } END { print n + 0 }' "$RP_SCRIPTS/contrib-reply.sh"
}
_rt_ov_top() { _rp_derive_top=1; }
# EN-3. KILLS: MUT-RP-NOTOPLEVEL (a run from a subdirectory of the clone hands the subdirectory, not the toplevel, to kit_mode and the scan; the stubs flag it). contrib_harden is handed the directory it is run from: P7's function derives the toplevel itself
_t_top() {
  _rt_go || return 0
  mkdir -p "$_rt_w/clone/sub" || { _rt_bad "fixture: mkdir failed"; return 0; }
  _rt_cl=$_rt_w/clone/sub; _rt_prefn=_rt_ov_top
  _rt_run
  _rt_posted
}
# _rt_enbuild <dir>: a copy of the scripts whose contrib-evidence.sh ends with a recording contrib_fnscrub (one line to $EN_MARK; rc 1 when $EN_FAIL is set) and a KIT_MODE_FN that answers `adopted`
# (so the executed verb refuses at its mode check, with no network), the same copy for both sourcings of that file
_rt_enbuild() {
  mkdir -p "$1" || return 1
  for _rt_f4 in "$RP_SCRIPTS"/*.sh; do cp "$_rt_f4" "$1/" || return 1; done
  chmod u+w "$1/contrib-evidence.sh" || return 1
  { printf '%s\n' 'contrib_fnscrub() { printf "fnscrub %s\n" "$*" >> "$EN_MARK"; [ -z "${EN_FAIL-}" ]; }'; printf '%s\n' '_en_km() { printf "adopted\n"; return 0; }' 'KIT_MODE_FN=_en_km'; } >> "$1/contrib-evidence.sh"
}
# EN-4. contrib_fnscrub runs ONCE, in the executed-only head, and the run goes on past it; a failing scrub is the head's one refusal line. _rp_main holds no scrub call of its own.
# KILLS: MUT-RP-FNSCRUBLATE (the head's label renamed: no scrub at all, the mark stays empty), MUT-RP-FNSCRUBTWICE (a scrub call back in _rp_main: two marks), MUT-RP-FNSCRUBRC (its rc ignored: a failing scrub does not refuse), MUT-RP-FNSCRUBARGS (called without "$@": the mark records the arguments)
_t_fnscrub_first() {
  _rt_go || return 0
  _rt_enbuild "$_rt_w/sx4" || { _rt_bad "fixture: cannot build the scripts copy"; return 0; }
  : > "$_rt_w/mark4"
  ( cd "$_rt_w/clone" && HOME="$_rt_w/home" EN_MARK="$_rt_w/mark4" sh "$_rt_w/sx4/contrib-reply.sh" 7 "$_rt_name" ) > "$_rt_w/out" 2> "$_rt_w/err" < /dev/null; _rt_rc=$?
  [ "$(cat "$_rt_w/mark4")" = "fnscrub 7 $_rt_name" ] || _rt_bad "the scrub did not run exactly once with the verb's arguments (the mark holds: $(tr '\n' ' ' < "$_rt_w/mark4"))"
  _rt_rc_is 2
  [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "stderr does not hold exactly one line"
  grep -q '^contrib reply: ' "$_rt_w/err" || _rt_bad "the refusal line is not in this verb's format"
  ! grep -qF 'contrib_fnscrub' "$_rt_w/err" || _rt_bad "the run stopped at the scrub: it did not get past it"
  : > "$_rt_w/mark4"
  ( cd "$_rt_w/clone" && HOME="$_rt_w/home" EN_MARK="$_rt_w/mark4" EN_FAIL=1 sh "$_rt_w/sx4/contrib-reply.sh" 7 "$_rt_name" ) > "$_rt_w/out" 2> "$_rt_w/err" < /dev/null; _rt_rc=$?
  _rt_rc_is 2
  grep -qxF 'contrib reply: a required function is not defined or failed: contrib_fnscrub' "$_rt_w/err" || _rt_bad "a failing scrub did not give the head's one refusal line"
  [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "a failing scrub: stderr does not hold exactly one line"
  [ "$(_rt_lnc 'contrib_fnscrub "[$]@"')" = 1 ] || _rt_bad "the code region does not hold exactly one contrib_fnscrub \"\$@\" call"
  _rt_mn=$(awk '/^_rp_main[(][)] [{]/ { in_m = 1 } in_m && /contrib_fnscrub/ && !/^[[:space:]]*#/ { n++ } in_m && /^}/ { in_m = 0 } END { print n + 0 }' "$RP_SCRIPTS/contrib-reply.sh")
  [ "$_rt_mn" = 0 ] || _rt_bad "_rp_main calls contrib_fnscrub itself ($_rt_mn lines)"
}
# EN-5 (review M1, P7's contract at contrib-evidence.sh:76-80). The head comes BEFORE the file-scope dirname, cd and sourcing. Static: in the code region the lines run in this order: the head's gate label, `unset -f command printf test`, the head's source of contrib-evidence.sh,
# the scrub call, RP_SCRIPTS=, the first other library sourced. Dynamic: functions named dirname and command are put in the environment as BASH_FUNC_ imports (a shell that imports them: bash as sh); the verb runs with the REAL contrib_fnscrub and a clone with no remote
# (it refuses at its own mode step, with no network). The marker files must stay empty (the scrub cleared them before any later command), and the one stderr line must be the verb's own (the run got past the scrub). Under a shell that ignores BASH_FUNC_ (dash) the dynamic legs hold trivially; the static leg is the pin there.
# KILLS: MUT-RP-FNSCRUBLATE (the label renamed, or the head moved below RP_SCRIPTS=), MUT-RP-HEADNOUNSET (the unset dropped), MUT-RP-FNSCRUBAFTERSRC (the scrub after the other sourcing)
_t_en5() {
  _rt_go || return 0
  _rt_g5=$(_rt_ln 'contrib-reply[.]sh[)]'); _rt_u5=$(_rt_ln '^[[:space:]]*unset -f command printf test')
  _rt_h5=$(_rt_ln '[|][|] [.] "[$]_rp_hd/contrib-evidence[.]sh"'); _rt_s5=$(_rt_ln 'contrib_fnscrub "[$]@"')
  _rt_d5=$(_rt_ln '^RP_SCRIPTS='); _rt_l5=$(_rt_ln '^[.] "[$]RP_SCRIPTS/')
  _rt_p5=0
  for _rt_n5 in "$_rt_g5" "$_rt_u5" "$_rt_h5" "$_rt_s5" "$_rt_d5" "$_rt_l5"; do
    case "$_rt_n5" in ''|*[!0-9]*) _rt_bad "a line of the head or of the file-scope start was not found in the code region"; return 0 ;; esac
    [ "$_rt_n5" -gt "$_rt_p5" ] || { _rt_bad "the head is out of order: gate label, unset -f, source contrib-evidence.sh, contrib_fnscrub, RP_SCRIPTS=, the other libraries (lines $_rt_g5 $_rt_u5 $_rt_h5 $_rt_s5 $_rt_d5 $_rt_l5)"; return 0; }
    _rt_p5=$_rt_n5
  done
  [ -n "$(_rt_ln '--selftest[|]--help[|]-h')" ] || _rt_bad "the head does not skip --selftest, --help and -h"
  _rt_enbuild_real "$_rt_w/sx5" || { _rt_bad "fixture: cannot build the scripts copy"; return 0; }
  mkdir "$_rt_w/bare" && git init -q "$_rt_w/bare" > /dev/null 2>&1 || { _rt_bad "fixture: git init failed"; return 0; }
  for _rt_leg in dirname command; do
    : > "$_rt_w/mark5"
    case "$_rt_leg" in
      dirname) _rt_fb="() { printf dirname >> '$_rt_w/mark5'; command dirname \"\$@\"; }" ;;
      *) _rt_fb="() { printf command >> '$_rt_w/mark5'; builtin command \"\$@\"; }" ;;
    esac
    ( cd "$_rt_w/bare" && env "BASH_FUNC_${_rt_leg}%%=$_rt_fb" HOME="$_rt_w/home" sh "$_rt_w/sx5/contrib-reply.sh" 7 "$_rt_name" ) > "$_rt_w/out" 2> "$_rt_w/err" < /dev/null; _rt_rc=$?
    [ ! -s "$_rt_w/mark5" ] || _rt_bad "an imported $_rt_leg function ran before the scrub cleared it (mark: $(cat "$_rt_w/mark5"))"
    _rt_rc_is 2
    [ "$(wc -l < "$_rt_w/err" | tr -d ' ')" = 1 ] || _rt_bad "$_rt_leg leg: stderr does not hold exactly one line"
    grep -q '^contrib reply: ' "$_rt_w/err" || _rt_bad "$_rt_leg leg: the refusal line is not in this verb's format"
    ! grep -qF 'contrib_fnscrub' "$_rt_w/err" || _rt_bad "$_rt_leg leg: the run stopped at the scrub instead of getting past it"
  done
}
_rt_enbuild_real() {   # <dir>: an unmodified copy of the scripts (the real contrib_fnscrub)
  mkdir -p "$1" || return 1
  for _rt_f5 in "$RP_SCRIPTS"/*.sh; do cp "$_rt_f5" "$1/" || return 1; done
}
_rt_ov_reltmp() { TMPDIR=tmp; export TMPDIR; }   # the cell's cwd is $_rt_w, so tmp is $_rt_w/tmp
# TMP-1. KILLS: MUT-RP-RELTMP (a relative TMPDIR: the scratch dir stays relative and the pinned subshell, which changes directory, loses it). The verb WORKS with a relative TMPDIR: _rp_d is made absolute and canonical right after the mktemp
_t_reltmp() {
  _rt_go || return 0
  _rt_prefn=_rt_ov_reltmp
  _rt_run
  _rt_posted
}

# ---- GH-3 (plan D6): the forge calls this file makes are exactly its list ----
# The cell reads this file's own text above the SELFTEST BEGINS line. Every non-comment text that names the forge client (a $RP_GH_FN, $CR_GH_FN, $CE_GH_FN or CI_GH_FN call, or the word gh as a command) is cut to its client and the rest of the call (up to the first redirect), and each must be one of:
#   api --hostname github.com user · api --hostname github.com "repos/$_rp_slug/pulls/$_rp_pr" · api --hostname github.com "repos/$_rp_slug/pulls/comments/$_rp_irt"
#   · api --hostname github.com "repos/$_rp_slug/$_rp_kind/comments/$1" (the read-back) · api --hostname github.com --method POST "$_rp_path" --input "$_rp_d/req.json" (the one POST)
# and the two POST paths (_rp_path) and the two read-back kinds (_rp_kind) are exactly the ones listed. Calls made INSIDE P8's contrib_pr_owned (api user, pr view <n> -R <o/r> --json ...) are named in the header and covered by P8's own cells.
# KILLS: a planted `gh pr merge` line. THE MUTANT: add the line  $RP_GH_FN pr merge "$_rp_pr" -R "$_rp_slug" > /dev/null 2>&1  as the first line of _rp_pull (any forge-client word outside the list); also killed: the same line written with the bare word gh, CR_GH_FN or CE_GH_FN.
_rt_gh3_calls() {   # prints each forge-client call in the code region, normalised, one per line
  awk '
    /^# ==== SELFTEST BEGINS/ { exit }
    /^[[:space:]]*#/ { next }
    {
      s = $0
      while (match(s, /(\$[A-Z]+_GH_FN|(^|[^A-Za-z0-9_.\/$=-])gh)[[:space:]]+[^[:space:]]/)) {
        t = substr(s, RSTART)
        s = substr(s, RSTART + RLENGTH)
        sub(/^[^A-Za-z$]*/, "", t)
        sub(/^\$RP_GH_FN/, "GH", t)
        sub(/[[:space:]]+(>|2>|<|\|\||&&).*$/, "", t)
        print t
      }
    }' "$RP_SCRIPTS/contrib-reply.sh"
}
_rt_gh3_tokens() {   # <regex>: every match of the ERE in the code region's non-comment lines, one per line, sorted
  awk -v re="$1" '
    /^# ==== SELFTEST BEGINS/ { exit }
    /^[[:space:]]*#/ { next }
    { s = $0; while (match(s, re)) { print substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH) } }' "$RP_SCRIPTS/contrib-reply.sh" | sort
}
_t_gh3() {
  [ -r "$RP_SCRIPTS/contrib-reply.sh" ] || { _rt_bad "fixture: this file is not readable"; return 0; }
  _rt_gcalls=$(_rt_gh3_calls)
  [ -n "$_rt_gcalls" ] || { _rt_bad "no forge call was found in the code region (the cell would prove nothing)"; return 0; }
  _rt_gbad=$(printf '%s\n' "$_rt_gcalls" | while IFS= read -r _rt_gl; do
    case "$_rt_gl" in
      ('GH api --hostname github.com user'|'GH api --hostname github.com "repos/$_rp_slug/pulls/$_rp_pr"'|'GH api --hostname github.com "repos/$_rp_slug/pulls/comments/$_rp_irt"'|'GH api --hostname github.com "repos/$_rp_slug/$_rp_kind/comments/$1"'|'GH api --hostname github.com --method POST "$_rp_path" --input "$_rp_d/req.json"') ;;
      (*) printf '%s\n' "$_rt_gl"; break ;;
    esac
  done)
  [ -z "$_rt_gbad" ] || _rt_bad "a forge call outside the list: $_rt_gbad"
  for _rt_gw in 'GH api --hostname github.com user' 'GH api --hostname github.com "repos/$_rp_slug/pulls/$_rp_pr"' 'GH api --hostname github.com "repos/$_rp_slug/pulls/comments/$_rp_irt"' 'GH api --hostname github.com "repos/$_rp_slug/$_rp_kind/comments/$1"' 'GH api --hostname github.com --method POST "$_rp_path" --input "$_rp_d/req.json"'; do
    printf '%s\n' "$_rt_gcalls" | grep -qxF -- "$_rt_gw" || _rt_bad "the list's call is not in the code (the extraction found nothing): $_rt_gw"
  done
  [ "$(printf '%s\n' "$_rt_gcalls" | grep -c -e '--method')" = 1 ] || _rt_bad "the code makes a forge call with --method other than the one POST"
  _rt_gp=$(_rt_gh3_tokens '_rp_path="[^"]*"' | tr '\n' ' ')
  [ "$_rt_gp" = '_rp_path="repos/$_rp_slug/issues/$_rp_pr/comments" _rp_path="repos/$_rp_slug/pulls/$_rp_pr/comments/$_rp_irt/replies" ' ] || _rt_bad "the POST paths are not exactly the two listed: $_rt_gp"
  _rt_gk=$(_rt_gh3_tokens '_rp_kind=[^[:space:];]+' | grep -vxF "_rp_kind=''" | tr '\n' ' ')   # every value assigned to _rp_kind, bar the bare empty initialiser: a third kind (any word, a $var) is still listed
  [ "$_rt_gk" = '_rp_kind=issues _rp_kind=pulls ' ] || _rt_bad "the read-back kinds are not exactly pulls and issues: $_rt_gk"
}

# ---- NS-1 (plan D7): no assignment in a namespace contrib-ready.sh or contrib-evidence.sh assigns ----
# The names a file assigns are read from its text: NAME=value words, `read` names and `for` names (quoted strings are blanked first). A name's prefix is its first underscore-delimited token with both underscores (_ce_ of _ce_hd_t; _rp_ of _rp_tmp) or, for an upper-case name, its leading word with the underscore (CE_, CR_).
# The cell fails on any name this file's code region (above SELFTEST BEGINS) assigns whose prefix either library assigns, except _vb_t (the clone P8 reads, which must be set), _ce_hd_t and _ce_hd_drop (the pre-clear), GIT_NO_REPLACE_OBJECTS and GIT_NO_LAZY_FETCH
# (plan D8: the in-script exports, same values as contrib_harden's), and IFS, PATH, LC_ALL and CDPATH (shell variables, not namespaces). The selftest's own names (_rt_*, _t_*) are outside the scanned region.
# KILLS: a planted assignment in a library's namespace. THE MUTANT: add the line  _rd_np=1  (or _cr_x=1, _rr_n=1, _ce_x=1, or CR_X=1) anywhere in the code region above SELFTEST BEGINS, inside a function body.
_rt_ns_names() {   # <file> [stop]: every assigned name, one per line
  awk -v stop="${2-}" '
    stop != "" && index($0, stop) == 1 { exit }
    /^[[:space:]]*#/ { next }
    {
      s = $0
      gsub(/\047[^\047]*\047/, "", s)
      gsub(/"[^"]*"/, "", s)
      while (match(s, /(^|[[:space:];({&|!])[A-Za-z_][A-Za-z0-9_]*=/)) {
        t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        sub(/^[[:space:];({&|!]*/, "", t); sub(/=$/, "", t); print t
      }
      s = $0
      gsub(/\047[^\047]*\047/, "", s)
      gsub(/"[^"]*"/, "", s)
      if (match(s, /(^|[[:space:];({&|!])read[[:space:]]+(-r[[:space:]]+)?[A-Za-z_][A-Za-z0-9_ ]*/)) {
        t = substr(s, RSTART, RLENGTH)
        sub(/^.*read[[:space:]]+(-r[[:space:]]+)?/, "", t)
        n = split(t, a, " ")
        for (i = 1; i <= n; i++) if (a[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) print a[i]
      }
      if (match(s, /(^|[[:space:];({&|!])for[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]+in/)) {
        t = substr(s, RSTART, RLENGTH)
        sub(/^.*for[[:space:]]+/, "", t); sub(/[[:space:]]+in$/, "", t); print t
      }
    }' "$1"
}
_rt_ns_prefix() {   # stdin: names; stdout: each name's prefix, only for names starting with _ or an upper-case letter
  awk '
    /^_[A-Za-z0-9]+_/ { match($0, /^_[A-Za-z0-9]+_/); print substr($0, 1, RLENGTH); next }
    /^[A-Z][A-Z0-9]*_/ { match($0, /^[A-Z][A-Z0-9]*_/); print substr($0, 1, RLENGTH); next }
    /^_/ || /^[A-Z]/ { print }'
}
_t_ns1() {
  _rt_dir; _rt_w=$_rt_d
  for _rt_f in contrib-ready.sh contrib-evidence.sh contrib-reply.sh; do
    [ -r "$RP_SCRIPTS/$_rt_f" ] || { _rt_bad "fixture: $_rt_f is not readable"; return 0; }
  done
  { _rt_ns_names "$RP_SCRIPTS/contrib-ready.sh"; _rt_ns_names "$RP_SCRIPTS/contrib-evidence.sh"; } | _rt_ns_prefix | sort -u > "$_rt_w/lib.pfx"
  [ "$(grep -c . "$_rt_w/lib.pfx")" -gt 20 ] || { _rt_bad "the libraries' prefix list is too short to be real ($(grep -c . "$_rt_w/lib.pfx") prefixes)"; return 0; }
  grep -qxF '_rd_' "$_rt_w/lib.pfx" && grep -qxF '_ce_' "$_rt_w/lib.pfx" && grep -qxF 'CE_' "$_rt_w/lib.pfx" || { _rt_bad "the prefix list lacks _rd_, _ce_ or CE_ (the extraction is broken)"; return 0; }
  _rt_ns_names "$RP_SCRIPTS/contrib-reply.sh" '# ==== SELFTEST BEGINS' | sort -u > "$_rt_w/own.names"
  [ "$(grep -c . "$_rt_w/own.names")" -gt 20 ] || { _rt_bad "this file's assigned-name list is too short to be real"; return 0; }
  _rt_nsbad=''
  while IFS= read -r _rt_nm; do
    case "$_rt_nm" in _vb_t|_ce_hd_t|_ce_hd_drop|GIT_NO_REPLACE_OBJECTS|GIT_NO_LAZY_FETCH|IFS|PATH|LC_ALL|CDPATH) continue ;; esac
    _rt_np=$(printf '%s\n' "$_rt_nm" | _rt_ns_prefix)
    [ -n "$_rt_np" ] || continue
    if grep -qxF -- "$_rt_np" "$_rt_w/lib.pfx"; then _rt_nsbad="$_rt_nsbad $_rt_nm"; fi
  done < "$_rt_w/own.names"
  [ -z "$_rt_nsbad" ] || _rt_bad "this file assigns a name in a namespace contrib-ready.sh or contrib-evidence.sh assigns:$_rt_nsbad"
}

# IF-2 (the PR A pattern): a stub's assumption is checked against the REAL function, sourced fresh in a child shell with what the verb sources. contrib_conf_read is the real one in every cell, so it needs no probe.
_rt_if2_pre='. ./kit-mode-lib.sh; . ./contrib-screen.sh; . ./contrib-evidence.sh; . ./contrib-ready.sh'
# IF-2 root. KILLS: MUT-RP-STUBDRIFT (the stub's shape of contrib_repo_root drifts from the real one)
_t_if2_root() {
  _rt_scene || return 0
  _rt_o=$(cd "$RP_SCRIPTS" && sh -c "$_rt_if2_pre"'; CE_HOME=$2; contrib_repo_root "$1"' sh https://github.com/team/repo.git "$_rt_w/home" 2> /dev/null < /dev/null)
  [ "$_rt_o" = "$_rt_w/home/.sparkwright/repos/github.com/team/repo" ] || _rt_bad "the real contrib_repo_root printed: $_rt_o (the stub and the verb assume <home>/.sparkwright/repos/github.com/team/repo)"
}
# IF-2 key. KILLS: MUT-RP-STUBDRIFT (the real contrib_clone_key is not a 64-hex single path segment, or the real ledger path is not <home>/.sparkwright/clones/<that key>/pushed: the pin sits in the same clones/<key> directory)
_t_if2_key() {
  _rt_scene || return 0
  _rt_o=$(cd "$RP_SCRIPTS" && sh -c "$_rt_if2_pre"'; CE_HOME=$2; _k=$(contrib_clone_key "$1") || exit 3; _l=$(contrib_ledger_path "$1") || exit 4; printf "%s %s\n" "$_k" "$_l"' sh "$_rt_w/clone" "$_rt_w/home" 2> /dev/null < /dev/null)
  # shellcheck disable=SC2086 # two words: the key and the ledger path
  set -- $_rt_o
  [ "$#" -eq 2 ] || { _rt_bad "the real contrib_clone_key and contrib_ledger_path printed: $_rt_o"; return 0; }
  case "$1" in *[!0-9a-f]*|'') _rt_bad "the real contrib_clone_key printed: $1 (not hex)" ;; esac
  [ "${#1}" = 64 ] || _rt_bad "the real contrib_clone_key printed ${#1} characters, wanted 64"
  [ "$2" = "$_rt_w/home/.sparkwright/clones/$1/pushed" ] || _rt_bad "the real ledger path is not <home>/.sparkwright/clones/<key>/pushed: $2"
}
# IF-2 harden. KILLS: MUT-RP-STUBDRIFT (the stub's _ce_hd_t differs from the real harden's)
_t_if2_harden() {
  _rt_scene || return 0
  _rt_o=$(cd "$RP_SCRIPTS" && sh -c "$_rt_if2_pre"'; _ce_gl_init; contrib_harden "$1"; printf "%s" "${_ce_hd_t-}"' sh "$_rt_w/clone" 2> /dev/null < /dev/null)
  [ -n "$_rt_o" ] || _rt_bad "after _ce_gl_init and contrib_harden <clone>, _ce_hd_t is empty (the stub sets it to the clone)"
}

# ---- the cell lists, in groups of fewer than 50 lines ----
_rt_cells_gate() {
  B2='(SWAS-1335 B2)'
  _rt_cell "RP-1 an adopted clone is refused: rc 2, one line, no forge call, nothing posted; kills: MUT-RP-NOMODE, MUT-RP-MODELATE $B2" _t_rp1_mode adopted
  _rt_cell "RP-1 an unverified contributor answer is refused the same way; kills: unverified read as definite $B2" _t_rp1_mode 'contributor unverified fetch'
  _rt_cell "RP-1 another host (gitlab.com) is refused before any forge call; kills: MUT-RP-NOHOST $B2" _t_rp1_host
  _rt_cell "RP-2 a replies: off line refuses, before any forge call; kills: MUT-RP-NOCONF, MUT-RP-CONFAFTERGH $B2" _t_rp2 'replies: off'
  _rt_cell "RP-2 replies: off among comments, blank lines and ready-go refuses; kills: MUT-RP-NOCONF $B2" _t_rp2 "$(printf '# note\n\nready-go: always\nreplies: off\n')"
  _rt_cell "RP-2 [D2] replies: on is not a value in the closed grammar: it reads as off (the ready GO would read always too), replies are off; kills: MUT-RP-CONFOFF, library MUT-CONFON $B2" _t_rp2 'replies: on'
  _rt_cell "RP-2 [D2] replies: on among valid lines is still off; kills: MUT-RP-CONFOFF $B2" _t_rp2 "$(printf 'ready-go: always\nreplies: on\n')"
  _rt_cell "RP-2b a malformed contrib.conf (a line of prose) turns replies off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'this is not a key value line'
  _rt_cell "RP-2b an unknown key (foo: bar) is malformed, so replies are off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'foo: bar'
  _rt_cell "RP-2b a good line then a line with no colon is malformed; kills: MUT-RP-CONFOFF $B2" _t_rp2 "$(printf 'ready-go: always\nreplies off\n')"
  _rt_cell "RP-2b a trailing comment after the value (replies: off  # x) is malformed, so replies are off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'replies: off  # x'
  _rt_cell "RP-2b [D2] a CRLF file (replies: off, CR) refuses: the closed grammar strips the CR and reads off; kills: MUT-RP-CONFOFF $B2" _t_rp2 "$(printf 'replies: off\r')"
  _rt_cell "RP-2b replies: Off is not the closed value: malformed, replies off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'replies: Off'
  _rt_cell "RP-2b replies: no is malformed, replies off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'replies: no'
  _rt_cell "RP-2b replies: false is malformed, replies off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'replies: false'
  _rt_cell "RP-2b an empty value (replies:) is malformed, replies off; kills: MUT-RP-CONFOFF $B2" _t_rp2 'replies:'
  _rt_cell "RP-2d a contrib.conf that is a symlink reads as off; kills: MUT-RP-CONFOFF, library MUT-CONFLINK $B2" _t_rp2_link
  _rt_cell "RP-2c [D2] no contrib.conf at all posts (every posting cell runs without one); a file of comments, blanks and ready-go: always posts; kills: a reader that reads absence or the ready-go line as off $B2" _t_rp2c '# kept\n\nready-go: always\n'
  _rt_cell "RP-2c [D2] ready-go: always with a CR before the LF (the closed grammar strips CR) posts; kills: a reader that reads CR as malformed (the old reply parser) $B2" _t_rp2c 'ready-go: always\r\n'
  _rt_cell "RP-3 a PR the agent does not own (ownership rc 1) is refused, and contrib_branch_owned is never asked; kills: MUT-RP-NOOWNED, MUT-RP-BRANCHOWNED $B2" _t_rp3_owned 1 "not one of this agent's PRs"
  _rt_cell "RP-3 an unreadable ownership (rc 2) is refused; kills: MUT-RP-OWNEDRC2 $B2" _t_rp3_owned 2 'cannot read whether'
  _rt_cell "RP-3 a closed PR is refused; kills: MUT-RP-CLOSEDOK $B2" _t_rp3_state closed false
  _rt_cell "RP-3 a merged PR is refused; kills: MUT-RP-CLOSEDOK $B2" _t_rp3_state closed true
  _rt_cell "RP-3 a PR that cannot be read is refused; kills: MUT-RP-NOPULLREAD $B2" _t_rp3_noread
  _rt_cell "RP-4 a login that is not the pin's agent-login is refused with the exact words; kills: MUT-RP-NOLOGIN $B2" _t_rp4 '{"login":"alice-person"}' 'agent-login: agent-bot'
  _rt_cell "RP-4 an empty login against an empty pin value is refused; kills: MUT-RP-EMPTYLOGIN $B2" _t_rp4 '{"login":""}' 'agent-login:'
  _rt_cell "RP-4 no pin file is refused; kills: MUT-RP-NOPINOK $B2" _t_rp4 '{"login":"agent-bot"}' NOPIN
  _rt_cell "RP-4 a pin without an agent-login key is refused; kills: MUT-RP-NOPINOK $B2" _t_rp4 '{"login":"agent-bot"}' 'login: agent-bot'
  _rt_cell "RP-4 a failed forge user read is refused; kills: MUT-RP-USERFAILOK $B2" _t_rp4_fail
}
_rt_cells_target() {
  _rt_cell "RP-5 --in-reply-to a comment on PR 8 is refused; kills: MUT-RP-TARGETANYPR $B2" _t_rp5_pr 8
  _rt_cell "RP-5 a comment on PR 17 is not a comment on PR 7; kills: MUT-RP-TARGETSUFFIX $B2" _t_rp5_pr 17
  _rt_cell "RP-5 a comment that cannot be read is refused; kills: MUT-RP-TARGETUNREAD $B2" _t_rp5_missing
  _rt_cell "RP-5 a bad id (abc, 0, 012, 1x, -1, 1.5, empty, 21 digits, a space, ../x, no value) is refused; kills: MUT-RP-IDNOCHECK $B2" _t_rp5_id
  _rt_cell "RP-6 --in-reply-to a comment by an association NONE author is refused; kills: MUT-RP-TRUSTDROP $B2" _t_rp6 NONE User
  _rt_cell "RP-6 a CONTRIBUTOR is refused; kills: MUT-RP-TRUSTDROP $B2" _t_rp6 CONTRIBUTOR User
  _rt_cell "RP-6 a FIRST_TIME_CONTRIBUTOR is refused; kills: MUT-RP-TRUSTDROP $B2" _t_rp6 FIRST_TIME_CONTRIBUTOR User
  _rt_cell "RP-6 a lower-case member is refused; kills: MUT-RP-TRUSTCASE $B2" _t_rp6 member User
  _rt_cell "RP-6 a bot with association NONE is refused like a person (Architect ruling M2, no Bot bypass); kills: MUT-RP-BOTBYPASS $B2" _t_rp6 NONE Bot
  _rt_cell "RP-6 a bot with association CONTRIBUTOR is refused too; kills: MUT-RP-BOTBYPASS $B2" _t_rp6 CONTRIBUTOR Bot
  _rt_cell "RP-6b a bot with association MEMBER is answered, via the replies endpoint; kills: MUT-RP-BOTUNTRUSTED $B2" _t_rp6_ok MEMBER Bot
  _rt_cell "RP-6b a bot with association OWNER is answered; kills: MUT-RP-BOTUNTRUSTED $B2" _t_rp6_ok OWNER Bot
  _rt_cell "RP-6b a bot with association COLLABORATOR is answered; kills: MUT-RP-BOTUNTRUSTED $B2" _t_rp6_ok COLLABORATOR Bot
  _rt_cell "RP-6b an OWNER is answered; kills: MUT-RP-TRUSTOWNER $B2" _t_rp6_ok OWNER User
  _rt_cell "RP-6b a COLLABORATOR is answered; kills: MUT-RP-TRUSTOWNER $B2" _t_rp6_ok COLLABORATOR User
  _rt_cell "TG-1 a reply target that is itself a reply is refused; kills: MUT-RP-REPLYTOREPLY $B2" _t_toreply
}
_rt_cells_file() {
  _rt_cell "RP-7 a symlink to a file in the outbox is refused; kills: MUT-RP-FOLLOWLINK $B2" _t_rp7_link file
  _rt_cell "RP-7 a file reached through a symlinked outbox directory is refused; kills: MUT-RP-FOLLOWLINK $B2" _t_rp7_link outbox
  _rt_cell "RP-7 a symlinked .sparkwright directory (above the repo root) is refused; kills: MUT-RP-WALKFROMROOT $B2" _t_rp7_above sparkwright
  _rt_cell "RP-7 a symlinked <owner> directory (above the repo root) is refused; kills: MUT-RP-WALKFROMROOT $B2" _t_rp7_above owner
  _rt_cell "RP-7 a name that is only in another clone key's outbox is not found (a regular file is needed in this key's); kills: MUT-RP-NOKEYDIR $B2" _t_rp7_missing
  _rt_cell "RP-29 the descriptor and the path name different files: refused 'changed while it was read', nothing copied; kills: MUT-RP-NOFDCMP $B2" _t_rp29_differ
  _rt_cell "RP-29 the path was replaced by another regular file between the before-open identity and the open: refused; kills: MUT-RP-NOPREID $B2" _t_rp29_preswap
  _rt_cell "RP-29 the path became a symlink to the opened file: refused (redundant with the -L and walk tests; no mutant is killed by it alone) $B2" _t_rp29_link
  _rt_cell "RP-29b the file's directory was swapped for a symlink to another directory holding a same-named file, after the walk: refused, the other bytes are never copied; kills: MUT-RP-NOCWDPIN $B2" _t_rp29_cwd
  _rt_cell "RP-29c the file is gone before the open: rc 2, ONE line 'cannot read the file' (the stat-before-open arm; the group-open failure arm has no cell); kills: MUT-RP-OPENFAILOK $B2" _t_rp29_gone
  _rt_cell "RP-8b a 5000-byte file: the copy holds 4097 bytes, never more; kills: MUT-RP-UNBOUNDEDCOPY $B2" _t_rp8_bound
  _rt_cell "RP-8 a 5000-byte file is refused as over 4096; kills: MUT-RP-UNBOUNDEDCOPY $B2" _t_rp8 big5000
  _rt_cell "RP-29 the path was swapped for new bytes after the open: refused, the copy never read the path and never holds the new bytes; kills: MUT-RP-READPATH $B2" _t_rp29_swap
  _rt_cell "RP-29 after a refusal descriptor 3 is closed in the calling shell (a guard: MUT-RP-FDLEAK is equivalent, the read runs in a subshell) $B2" _t_rp29_leak
  _rt_cell "RP-7 a file with two links is refused; kills: MUT-RP-NOLINKCOUNT $B2" _t_rp7_nlink
  _rt_cell "RP-7 a directory is not a regular file; kills: MUT-RP-NOTREG $B2" _t_rp7_reg
  _rt_cell "RP-8 an empty file is refused; kills: MUT-RP-EMPTYOK $B2" _t_rp8 empty
  _rt_cell "RP-8 a 4097-byte file is refused; kills: MUT-RP-SIZEOFF1 $B2" _t_rp8 big
  _rt_cell "RP-8 a file that is not UTF-8 is refused; kills: MUT-RP-NOUTF8 $B2" _t_rp8 latin1
  _rt_cell "RP-8 a 4096-byte file posts; kills: MUT-RP-SIZEOFF1 $B2" _t_rp8_edge
  _rt_cell "RP-9 a file whose sha256 is in this key's log is refused; kills: MUT-RP-NOSHAPOSTED $B2" _t_rp9 KEY1
  _rt_cell "RP-9 a sha256 posted under another clone key is refused too; kills: MUT-RP-SHAONEKEY $B2" _t_rp9 KEY2
}
_rt_cells_name() {
  _rt_cell "RP-32 an empty name is refused (rc 2, 'outbox name', nothing posted); kills: MUT-RP-NAMEOK $B2" _t_rp32_bad ''
  _rt_cell "RP-32 a name with a / (a/b) is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad a/b
  _rt_cell "RP-32 an absolute path as the name is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad "/etc/passwd"
  _rt_cell "RP-32 the name .. is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad ..
  _rt_cell "RP-32 a name that holds .. (a..b) is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad a..b
  _rt_cell "RP-32 a name that starts with - is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad -x.md
  _rt_cell "RP-32 a name that starts with . is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad .hidden
  _rt_cell "RP-32 the name . is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad .
  _rt_cell "RP-32 a name with a space is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad 'a b.md'
  _rt_cell "RP-32 a name with a dollar sign is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad 'a$b.md'
  _rt_cell "RP-32 a name with a star is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad 'a*b.md'
  _rt_cell "RP-32 a name with a backslash is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad 'a\b.md'
  _rt_cell "RP-32 a name with a newline is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad "$(printf 'a\nb.md')"
  _rt_cell "RP-32 a name with a non-ASCII byte pair is refused; kills: MUT-RP-NAMEOK $B2" _t_rp32_bad "$(printf 'caf\303\251.md')"
  _rt_cell "RP-32 a 129-byte name is refused; kills: MUT-RP-NAMELEN $B2" _t_rp32_long
  _rt_cell "RP-32 a 128-byte name posts; kills: MUT-RP-NAMELEN $B2" _t_rp32_edge
  _rt_cell "RP-32 a good name (letters, digits, dot, dash, underscore) resolves inside <repo-root>/outbox/<clone key>/ and posts that file; kills: MUT-RP-NAMEOK, MUT-RP-NOKEYDIR $B2" _t_rp32_good note.v2-final_1.md
  _rt_cell "RP-33 a name into an outbox subdirectory (real or symlinked, sub/r.md, ./sub/r.md, sub/../r.md) is refused by the name, and the directory itself is no file; kills: MUT-RP-NAMEOK $B2" _t_rp33
}
_rt_cells_text() {
  _rt_cell "RP-10 a zero-width space (stripping would change the text) is refused; kills: MUT-RP-NOSTRIPCHK $B2" _t_rp10 'ok\342\200\213there\n'
  _rt_cell "RP-10 a bidi override (U+202E) is refused; kills: MUT-RP-NOSTRIPCHK $B2" _t_rp10 'ok\342\200\256there\n'
  _rt_cell "RP-10 a C1 control (U+0085) is refused; kills: MUT-RP-NOSTRIPCHK $B2" _t_rp10 'ok\302\205there\n'
  _rt_cell "RP-10 an ESC byte is refused; kills: MUT-RP-NOSTRIPCHK $B2" _t_rp10 'ok\033[31mthere\n'
  _rt_cell "RP-10 a CR (CRLF text) is refused; kills: MUT-RP-NOSTRIPCHK $B2" _t_rp10 'one\r\ntwo\r\n'
  _rt_cell "RP-11 an @name is refused; kills: MUT-RP-NOMENTION $B2" _t_rp11 'hi @alice, thanks\n'
  _rt_cell "RP-11 an @ inside an address is refused (any @ byte); kills: MUT-RP-MENTIONWORD $B2" _t_rp11 'write to a@b.example\n'
  _rt_cell "RP-11 a lone @ is refused; kills: MUT-RP-MENTIONWORD $B2" _t_rp11 'at @ sign\n'
  _rt_cell "RP-11 a Jira [~name] is refused; kills: MUT-RP-NOMENTION $B2" _t_rp11 'see [~alice]\n'
  _rt_cell "RP-12 #12 is refused; kills: MUT-RP-NOXREF $B2" _t_rp12 'fixed in #12\n' cross-reference
  _rt_cell "RP-12 o/r#12 is refused; kills: MUT-RP-NOXREF $B2" _t_rp12 'see team/repo#12\n' cross-reference
  _rt_cell "RP-12 a URL to another PR is refused; kills: MUT-RP-NOXREF $B2" _t_rp12 'see https://github.com/team/repo/pull/12\n' cross-reference
  _rt_cell "RP-12 a URL to an issue is refused; kills: MUT-RP-NOXREF $B2" _t_rp12 'see https://github.com/team/repo/issues/12\n' cross-reference
  _rt_cell "RP-12 the PR's own URL is refused too (reply passes no allowance, E10); MUT-RP-ALLOWPR is equivalent in this verb: the cross-reference screen runs first and catches /pull/7, so no body kills it (the source check below does) $B2" _t_rp12 'this PR: https://github.com/team/repo/pull/7\n' cross-reference
  _rt_cell "RP-12 source check: the verb's one contrib_has_link call has exactly one argument (the copy, no allowance flag); kills: MUT-RP-ALLOWPR $B2" _t_src_link
  _rt_cell "RP-12 a plain http link is refused; kills: MUT-RP-NOLINK $B2" _t_rp12 'docs at http://example.com\n' link
  _rt_cell "RP-12 a bare domain with a path is refused; kills: MUT-RP-NOLINK $B2" _t_rp12 'docs at example.com/guide\n' link
  _rt_cell "RP-12 a protocol-relative link is refused; kills: MUT-RP-NOLINK $B2" _t_rp12 'docs at //example.com\n' link
  _rt_cell "RP-12 a [text|target] link is refused; kills: MUT-RP-NOLINK $B2" _t_rp12 'see [docs|guide]\n' link
  _rt_cell "RP-12 an !image! is refused; kills: MUT-RP-NOLINK $B2" _t_rp12 'look !shot.png!\n' link
  _rt_cell "RP-12 C# and F# (a # with no digit) post; kills: MUT-RP-HASHANY $B2" _t_rp12_ok
  _rt_cell "RP-13 a scan that finds something (1 findings) refuses; kills: MUT-RP-SCANFINDOK $B2" _t_rp13 '1 findings' 0
  _rt_cell "RP-13 a scan that did not run (not run (gitleaks missing)) refuses with the not-run text (replies off until the scan can run, no reword advice); kills: MUT-RP-SCANNOTRUNOK, MUT-RP-NOTRUNTEXT $B2" _t_rp13 'not run (gitleaks missing)' 0 notrun
  _rt_cell "RP-13 a scan that prints nothing refuses; kills: MUT-RP-SCANNOTRUNOK $B2" _t_rp13 '' 0
  _rt_cell "RP-13 a scan that prints clean but returns rc 2 refuses; kills: MUT-RP-SCANRCIGNORED $B2" _t_rp13 'clean' 2
}
_rt_cells_rate() {
  _rt_cell "RP-14 5 posts in the last hour on PR 7 refuse the 6th; kills: MUT-RP-NOHOURLIMIT $B2" _t_rp14 5 0 0 1799999000 refuse
  _rt_cell "RP-14 4 posts in the hour on PR 7 allow one more; kills: MUT-RP-HOUREDGE $B2" _t_rp14 4 0 0 1799999000 post
  _rt_cell "RP-14 5 posts split across two clone keys on PR 7 refuse; kills: MUT-RP-HOURONEKEY $B2" _t_rp14 3 2 0 1799999000 refuse
  _rt_cell "RP-14 5 posts on PR 8 and 4 on PR 7 do not block PR 7; kills: MUT-RP-HOURALLPR $B2" _t_rp14 4 0 5 1799999000 post
  _rt_cell "RP-14 5 posts exactly at now-3600 count; kills: MUT-RP-HOUREDGE $B2" _t_rp14 5 0 0 1799996400 refuse
  _rt_cell "RP-14 5 posts one second older than the hour do not count; kills: MUT-RP-HOUREDGE $B2" _t_rp14 5 0 0 1799996399 post
  _rt_cell "RP-15 20 posts in the last day (other PRs, older than the hour) refuse the 21st; kills: MUT-RP-NODAYLIMIT $B2" _t_rp15 20 1799950000 refuse
  _rt_cell "RP-15 19 posts in the day allow one more; kills: MUT-RP-DAYEDGE $B2" _t_rp15 19 1799950000 post
  _rt_cell "RP-15 20 posts older than the day do not count; kills: MUT-RP-DAYEDGE $B2" _t_rp15 20 1799913599 post
  _rt_cell "RP-29 a fresh live lock held by another reply is refused and left untouched; kills: MUT-RP-NOLOCK, MUT-RP-LOCKSTOLEN $B2" _t_rp29
  _rt_cell "RP-30 a racing reply fills the hourly limit after the first checks: refused under the lock, nothing posted; kills: MUT-RP-NORECHECK $B2" _t_rp30 rate
  _rt_cell "RP-30 a racing reply posts this sha256 after the first checks: refused under the lock, nothing posted; kills: MUT-RP-NORECHECK $B2" _t_rp30 sha
}
_rt_cells_post() {
  _rt_cell "RP-16 the body is the file, a blank line, ---, the footer line exactly (no final LF), and the file is untouched; kills: MUT-RP-NOFOOTER, MUT-RP-FOOTERTEXT, MUT-RP-FILECHANGED $B2" _t_rp16
  _rt_cell "RP-26 multibyte text with no final LF: the body is those bytes, one LF, a blank line, ---, LF, the footer line, byte for byte; kills: MUT-RP-BODYTRIM, MUT-RP-BODYENC, MUT-RP-FOOTERSEP $B2" _t_rp26 nolf
  _rt_cell "RP-26 text that ends in LF: exactly one blank line before ---, not two; kills: MUT-RP-FOOTERSEP $B2" _t_rp26 lf
  _rt_cell "RP-31 a read-back GET that fails after a good POST: rc 3, 'unknown, check the PR', log result <sha> 900 unknown, one POST; kills: MUT-RP-READBACKFAILOK $B2" _t_rp31
  _rt_cell "RP-17 a read-back that differs: rc 1, one POST, the log says mismatch, nothing deleted or edited; kills: MUT-RP-MISMATCHOK, MUT-RP-DELETEONMISMATCH $B2" _t_rp17
  _rt_cell "RP-18 a send that fails after the POST: rc 3, 'unknown, check the PR', ONE POST, no retry, no read-back; kills: MUT-RP-RETRY, MUT-RP-UNKNOWNRC $B2" _t_rp18
  _rt_cell "RP-19 the log holds the post line (written before the send) and the result line, mode 0600; kills: MUT-RP-LOGAFTER, MUT-RP-LOGSHAPE, MUT-RP-LOG0644 $B2" _t_rp19 plain
  _rt_cell "RP-19 the same with --in-reply-to: the post line names the comment id; kills: MUT-RP-LOGSHAPE $B2" _t_rp19 reply
  _rt_cell "RP-24 [pa] after rc 3 the same file is refused as already posted and nothing is POSTed again; kills: MUT-RP-NOPOSTLINE $B2" _t_rp24
  _rt_cell "RP-25 [pa] with --in-reply-to: POST pulls/7/comments/55/replies and read back pulls/comments/900; kills: MUT-RP-ENDPOINT, MUT-RP-READBACKKIND $B2" _t_rp25 with
  _rt_cell "RP-25 [pa] without it: POST issues/7/comments and read back issues/comments/900; kills: MUT-RP-ENDPOINT, MUT-RP-READBACKKIND $B2" _t_rp25 without
  _rt_cell "RP-27 [pa] the body is never on argv: the POST is api --method POST <path> --input <file>, the file private; kills: MUT-RP-BODYARGV $B2" _t_rp27
  _rt_cell "RP-28 [pa] the outbox file changes while the scan runs: the checks, the log sha256 and the post all hold the first copy; kills: MUT-RP-READTWICE, MUT-RP-SCANOUTBOX (the scan stub flags an outbox path) $B2" _t_rp28
  _rt_cell "EN-1 the order is _ce_gl_init, contrib_harden, the mode check, then the first forge call, and the scan sees GIT_NO_REPLACE_OBJECTS=1 and GIT_NO_LAZY_FETCH=1; kills: MUT-RP-NOENV15, MUT-RP-HARDENLATE, MUT-RP-GLINITLATE $B2" _t_en1
}
_rt_cells_order() {
  _rt_cell "RP-23 [pa] replies: off beats a bad outbox name; kills: MUT-RP-ORDER $B2" _t_rp23 conf
  _rt_cell "RP-23 [pa] the mode beats replies: off; kills: MUT-RP-ORDER $B2" _t_rp23 mode
  _rt_cell "RP-23 [pa] the ownership beats the login; kills: MUT-RP-ORDER $B2" _t_rp23 owned
  _rt_cell "RP-23 [pa] the login beats a bad outbox name; kills: MUT-RP-ORDER $B2" _t_rp23 login
  _rt_cell "RP-23 [pa] the login beats a comment on another PR; kills: MUT-RP-ORDER $B2" _t_rp23 target
  _rt_cell "RP-23 [pa] a bad outbox name beats the body checks (an @ in the file of that name); kills: MUT-RP-ORDER $B2" _t_rp23 file
  _rt_cell "RP-23 [pa] the mention check beats the cross-reference check; kills: MUT-RP-ORDER $B2" _t_rp23 mention
  _rt_cell "RP-23 [pa] the secret scan beats the rate limit; kills: MUT-RP-ORDER $B2" _t_rp23 scan
  _rt_cell "RP-23 [pa] an untrusted target beats a bad outbox name; kills: MUT-RP-ORDER $B2" _t_rp23 target2
  _rt_cell "RP-23 [pa] a Latin-1 file with an @ is refused as UTF-8, before the mention check; kills: MUT-RP-ORDER $B2" _t_rp23 copy
  _rt_cell "RP-23 [pa] a ZWSP with an @ is refused as control or format, before the mention check; kills: MUT-RP-ORDER $B2" _t_rp23 strip
  _rt_cell "RP-23 [pa] #12 with a link is refused as a cross-reference, before the link check; kills: MUT-RP-ORDER $B2" _t_rp23 xref
  _rt_cell "RP-23 [pa] a link with a scan finding is refused as a link, before the scan; kills: MUT-RP-ORDER $B2" _t_rp23 link
  _rt_cell "IF-1 each consumed function missing (the twenty-one P3b/P7/P8/screen/kit functions and the KIT_MODE_FN target): rc 2, ONE line naming it, no forge call, no write, no POST; kills: MUT-RP-NOIFCHECK, MUT-RP-IFAFTERGH $B2" _t_if1
  _rt_cell "SM-1 an RP_GH_FN, CR_GH_FN, CE_GH_FN, KIT_MODE_FN or RP_SCRIPTS set in the caller environment has no effect; contrib_reply_run, _rp_main and _ci_now are defined at file scope; kills: MUT-RP-SEAMENV, MUT-RP-ENTRYMISSING $B2" _t_sm1
}
_rt_cells_fix() {
  _rt_cell "PIN-3 a clone key that starts with a dot is refused before any forge call; kills: MUT-RP-DOTKEY $B2" _t_pin_dot
  _rt_cell "PIN-4 a clone key that cannot be made is refused before any forge call; kills: MUT-RP-KEYRC $B2" _t_pin_fail
  _rt_cell "KY-1 [pa] a repo root with a .. segment (team/..) is rc 2, nothing called; kills: MUT-RP-DOTSEG $B2" _t_ky1 team/..
  _rt_cell "KY-1 [pa] a repo root with a .. owner segment (../repo) is rc 2, nothing called; kills: MUT-RP-DOTSEG $B2" _t_ky1 ../repo
  _rt_cell "KY-1 [pa] a repo root with a . repo segment (team/.) is rc 2, nothing called; kills: MUT-RP-DOTSEG $B2" _t_ky1 team/.
  _rt_cell "KY-1 [pa] a repo root outside <home>/.sparkwright/repos/github.com is rc 2, nothing called; kills: the root shape test dropped $B2" _t_ky1 /elsewhere/team/repo
  _rt_cell "TMP-1 a relative TMPDIR still works (the scratch dir is made absolute and canonical); kills: MUT-RP-RELTMP $B2" _t_reltmp
  _rt_cell "EN-4 the executed verb runs contrib_fnscrub once, with its arguments, in the head, and goes on past it; a failing scrub is the head's one line; _rp_main holds no scrub call; kills: MUT-RP-FNSCRUBLATE, MUT-RP-FNSCRUBTWICE, MUT-RP-FNSCRUBRC, MUT-RP-FNSCRUBARGS $B2" _t_fnscrub_first
  _rt_cell "PIN-2 a symlinked clones directory above the pin is refused before any forge call; kills: MUT-RP-PINLINK $B2" _t_pin_link dir
  _rt_cell "PIN-2 a symlinked pin file is refused before any forge call; kills: MUT-RP-PINLINK $B2" _t_pin_link pin
  _rt_cell "LG-1 a symlinked replies directory is refused (reply log), nothing posted; kills: MUT-RP-LOGLINK $B2" _t_log_link replies
  _rt_cell "LG-1 a symlinked replies/<key> directory is refused; kills: MUT-RP-LOGLINK $B2" _t_log_link key
  _rt_cell "LG-1 a log that is a symlink to a file is refused; kills: MUT-RP-LOGLINK $B2" _t_log_link log
  _rt_cell "LG-1 a log that is a symlink to /dev/null is refused; kills: MUT-RP-LOGLINK $B2" _t_log_link devnull
  _rt_cell "LG-1 a log with two links is refused; kills: MUT-RP-LOGNOTREG $B2" _t_log_link hard
  _rt_cell "LG-2 [re-pinned, security L2] an existing 0644 log is left alone: the post goes through and the mode stays 0644 (no chmod: it follows a link); kills: MUT-RP-LOGCHMOD $B2" _t_log_mode
  _rt_cell "LG-3 a link put in place of the log after the first check (the moment the lock is taken) is refused under the lock, nothing appended through it; kills: MUT-RP-NOLOGRECHECK $B2" _t_log_flip
  _rt_cell "OW-2 the PR stops being the agent's after the first check (a teammate push, the moment the lock is taken): refused under the lock, nothing posted, no log line, the ownership test ran twice; kills: MUT-RP-NOOWNEDRECHECK $B2" _t_owned_flip
  _rt_cell "HD-1 a hardening that drops the forge client from the tool list is refused with one line naming it, before any forge call; kills: MUT-RP-NOGHDROP $B2" _t_gh_drop
  _rt_cell "LC-1 a caller's LC_ALL=en_US.UTF-8 never reaches a forge call (the verb sets LC_ALL=C before its first check); kills: MUT-RP-NOLCALL $B2" _t_lcall
  _rt_cell "GH-1 GH_HOST, GH_REPO and GH_ENTERPRISE_TOKEN set by the caller never reach the forge client, and every call carries --hostname github.com; kills: MUT-RP-GHENV, MUT-RP-NOHOSTNAME $B2" _t_gh_env
  _rt_cell "UN-1 a failed log append after an unknown send: rc 3, the unknown line on stdout, stderr empty; kills: MUT-RP-UNKNOWNAPPEND $B2" _t_unk_append
  _rt_cell "LK-1 the lock is taken with the 600 s stale window; kills: MUT-RP-LOCK60 $B2" _t_lock600
  _rt_cell "TR-1 a TERM before the lock leaves no scratch dir and no lock, rc 143; kills: MUT-RP-NOTRAP $B2" _t_trap body
  _rt_cell "TR-1 a TERM under the lock drops the lock and removes the scratch dir, rc 143; kills: MUT-RP-NOTRAP $B2" _t_trap lock
  _rt_cell "EN-2 an absent contrib_fnscrub gives the head's one line (a scripts copy with no contrib-evidence.sh: rc 2, nothing posted); kills: MUT-RP-FNSCRUBNOGUARD, and the head's absence by its exact text; the order is EN-4 and EN-5's $B2" _t_en2
  _rt_cell "EN-5 the head (gate label, unset -f, source contrib-evidence.sh, the scrub) comes before the file-scope dirname, cd and sourcing, in the text and in a run with imported dirname and command functions whose markers never appear; kills: MUT-RP-FNSCRUBLATE, MUT-RP-HEADNOUNSET, MUT-RP-FNSCRUBAFTERSRC $B2" _t_en5
  _rt_cell "EN-3 a run from a subdirectory of the clone hands the toplevel to kit_mode and the scan; kills: MUT-RP-NOTOPLEVEL $B2" _t_top
}
_rt_cells_static() {
  _rt_cell "GH-3 (D6) the forge calls this file makes are exactly: api --hostname github.com user, the pulls/<n> and pulls/comments/<id> GETs, the two read-backs, and the one POST whose path is one of the two listed; kills: a planted gh pr merge line $B2" _t_gh3
  _rt_cell "NS-1 (D7) this file assigns no variable in a namespace contrib-ready.sh or contrib-evidence.sh assigns (exceptions: _vb_t, _ce_hd_t, _ce_hd_drop and the two git env names); kills: a planted _rd_np=1, _cr_x=1 or _rr_n=1 $B2" _t_ns1
  _rt_cell "IF-2 the real contrib_repo_root prints <home>/.sparkwright/repos/github.com/<o>/<r> for an https push url; kills: MUT-RP-STUBDRIFT $B2" _t_if2_root
  _rt_cell "IF-2 the real contrib_clone_key prints a 64-hex key and the real ledger path is <home>/.sparkwright/clones/<key>/pushed; kills: MUT-RP-STUBDRIFT $B2" _t_if2_key
  _rt_cell "IF-2 the real _ce_gl_init then contrib_harden <clone> sets _ce_hd_t; kills: MUT-RP-STUBDRIFT $B2" _t_if2_harden
  printf 'SKIP: IF-2 contrib_pr_owned is not probed: its answer needs a live forge read, so its stub (argv <o/r> <pr> <branch>, rc 0, 1 or 2, _vb_t set) stays unchecked here (a skip is not a pass)\n'
  _rt_k=$((_rt_k + 1))
  printf 'SKIP: IF-2 the pin path (<home>/.sparkwright/clones/<key>/pin) and its agent-login: line are not probed against the real writer, `contribute init` (scripts/contribute.sh): init asks its questions on /dev/tty and reads the default branch from the forge, so no hermetic cell can run it; the fixture pin is written by this file (a skip is not a pass)\n'
  _rt_k=$((_rt_k + 1))
}
_rp_selftest() {
  _rt_tmp=$(mktemp -d "${TMPDIR:-/tmp}/contrib-reply.XXXXXX") || { echo 'contrib-reply --selftest: no temp dir' >&2; exit 2; }
  _rt_tmp=$(cd "$_rt_tmp" && pwd -P) || { echo 'contrib-reply --selftest: no temp dir' >&2; exit 2; }   # canonical: no // from a TMPDIR ending in /, no symlinked /var
  trap '_rt_clean' EXIT
  trap '_rt_clean; exit 130' INT
  trap '_rt_clean; exit 143' TERM
  GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1
  export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_CONFIG_COUNT
  _rt_defstubs
  RP_GH_FN=_rt_gh
  # shellcheck disable=SC2034  # CR_GH_FN and CE_GH_FN are seams read by the sourced contrib-ready.sh and contrib-evidence.sh, not by this file
  CR_GH_FN=_rt_crgh   # P8's forge seam (contrib_pr_owned): the owned function is stubbed, so any call here is a bad line
  # shellcheck disable=SC2034  # see the line above
  CE_GH_FN=_rt_crgh   # P7's forge seam
  KIT_MODE_FN=_rt_km
  _rt_cells_gate
  _rt_cells_target
  _rt_cells_file
  _rt_cells_name
  _rt_cells_text
  _rt_cells_rate
  _rt_cells_post
  _rt_cells_order
  _rt_cells_fix
  _rt_cells_static
  if [ "$_rt_red" -eq 0 ]; then
    if [ "$_rt_k" -eq 0 ]; then echo "contrib-reply --selftest: OK ($_rt_n cells)"
    else echo "contrib-reply --selftest: OK ($_rt_n cells passed; $_rt_k skipped, NOT passes: see the SKIP lines)"
    fi
    exit 0
  fi
  echo "contrib-reply --selftest: FAILED ($_rt_red of $_rt_n cells red)"
  exit 1
}

case "${0##*/}" in
  contrib-reply.sh) _rp_main "$@" ;;
esac
