#!/bin/sh
# kit-mode-lib.sh — contributor-mode detection, slice S1: the PURE decision function (SWAS-1291, P3a; design
# docs/architecture/2026-12-05-contributor-mode-p3-design.md §1-§2, §6; errata beside it). A LIBRARY. A verb sources it:
#   . "$(dirname "$0")/kit-mode-lib.sh"       and the file is run only as:  sh scripts/kit-mode-lib.sh --selftest
# THE ANSWER. kit_mode_decide prints exactly ONE line and returns its status:
#   adopted 0 · contributor definite 1 · contributor unverified <step> 3 · local 4 · own 5
#   <step> is one of: env version url config fetch tree deadline gh file. A missing or garbled line counts as unverified.
# INPUTS are shell variables holding TEXT (an unset one reads as empty); the function does no I/O, no git, no network, no file read:
#   KM_ENV_NAMES   newline-separated NAMES of the step 0 variables that are set: GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH
#                  GIT_SSH, and each exported function as BASH_FUNC_<cmd>%% or BASH_FUNC_<cmd>()
#   KM_SSH_CMD     the value of GIT_SSH_COMMAND (empty when unset)
#   KM_GIT_VERSION `git --version` text. THE FLOOR IS 2.32, for GIT_CONFIG_GLOBAL and config --show-scope [E: S15 confirms it from the release notes]
#   KM_REMOTE      the write remote's name <w>
#   KM_PUSH_URLS   the output of `git remote get-url --push --all <w>`
#   KM_CONFIG      the listing of `git config -z --show-scope --list --includes`, NUL-SAFE: a shell variable cannot hold NUL, so the caller
#                  translates each NUL to ASCII 0x1e (`tr '\000' '\036'`), after REFUSING a listing that already holds a raw 0x1e (S3's duty).
#                  The records alternate `<scope>` and `<key>[<LF><value>]`; a value's own newlines stay inside its record, so a value
#                  that forges `remote.origin.receivepack` on a line of its own is a value, never a key. [E: the -z shape; S3 confirms it]
#   KM_SYMREF      the output of `git ls-remote --symref origin HEAD`
#   KM_REFFMT      `ok` when the shell ran `git check-ref-format --branch <x>` on the HEAD branch and it passed (anything else fails)
#   KM_TREE        the output of `git ls-tree FETCH_HEAD -- .claude/hooks/guard-core.sh REQUIRED-CHECKS.md`
#   KM_HAS_REMOTE  `no` only when the clone has no remote at all; any other value means a remote exists, so `local` is never returned
# STUBS. The one line that prints the final answer ends with the comment KIT-MODE-ANSWER (the marker is the sed target for S3's stubs).
# Helpers also for S3 and the verbs: kit_mode_valid_answer, kit_mode_status, kit_mode_url_ok, kit_mode_ssh_ok, kit_mode_head_branch.
# S2: kit_mode_scratch_config <push-url> prints the probe's scratch config text from KM_CONFIG + KM_REMOTE (pure; rc 1 and no output on any refusal).
# S3a (the I/O shell, below the decision): kit_mode_step0 (once per verb call, after argument parsing: prints the answer and returns 3 when it
#   refuses, prints nothing and returns 0 when it passes) and kit_mode <clone> <remote> (one answer line + status). A verb sets KM_LIB to this file's
#   path before calling them (else $0 is used when it is this file, else $(dirname "$0")/kit-mode-lib.sh). The probe is /bin/sh <lib> probe <dir> <format>.
#   S3b: _km_probe_stop (the EXIT trap's hook) and _km_probe_run (the watchdog, KM_BUDGET) are filled; expiry answers `contributor unverified deadline`.
#   A form-2 push site (design §2): kit_mode_load, kit_mode_prep <dir>, kit_mode_norewrite <dir> <url>, kit_mode_git <dir> <args>, kit_mode_recheck before the push.
#   The -z --show-scope record shape [E, git builtin/config.c: with -z the scope is followed by NUL, then key<LF>value NUL, or key NUL when valueless].
# S4 (design §2 files): kit_mode_kit_root [<script>] (a verb calls it ONCE at its start, before any cd), kit_mode_file <path> (one answer line + status; a path in
#   no repo answers `local`, a write into the kit's own checkout or the clone's ignored .kit-run/ answers `own`, anything else is kit_mode on the repo's origin),
#   kit_mode_kitrun_ok <toplevel> <realpath> (the .kit-run/ exemption: local, no network, first in every mode).
# S5 (design §2 `gh` writes): kit_mode_gh [--strip "<NAME> ..."] [<host>] <owner>/<repo> (one answer line + status). It reads the target through gh, GET only: the repo's
#   default_branch, that branch's tip commit (the ref name unencoded in the path), then the trees API by SHA (root, .claude, hooks). <host> is given exactly when the write
#   passes --hostname. --strip names the env variables the calling writer unsets for its own gh calls (bpa passes its four); they are unset for every read here too.
#   The blob-and-mode rule is S1's own (_km_s_tree, fed ls-tree-shaped lines). A gh failure, a shape it does not know or a truncated tree is `unverified gh`; the KM_BUDGET watchdog, `unverified deadline`.
# E7 (errata): kit_remote <clone> prints the repo's write remote (remote.pushDefault when it is exactly a remote's name, else the only remote, else origin, else refuses as ambiguous;
#   a pushDefault that is no remote's exact name refuses at once) and kit_remote_url <clone> <remote> prints the one push URL kit_mode would judge. Both: stdout only on success, status 3 on a refusal.
# POSIX sh, dash-clean. A function that reaches a verb's `set -e` guards every test; the body runs in $( ) so IFS and `set -f` never leak.
# What it changes: sourced, it defines functions and the constants KM_BUDGET and KM_BUDGET_CAP, nothing else. The selftest writes only inside its own mktemp dir (removed on exit).
# Guardrails: pure text in, one line out; never `local` with a remote; every parse failure is `unverified <step>`; the selftest needs no network and
#   reads no config of yours; the K/F copy cells and the MS cells (the --measure arm) use git, on fixture repos inside the selftest's own mktemp dir, with a fixture global config and no system config; each mutant is a sed over a copy at a line tagged MUT-<name>, and the run fails unless it is killed.

KM_BUDGET=15   # KM-BUDGET
KM_BUDGET_CAP=30   # the ceiling _km_budget_rule may reach (owner ruling, SWAS-1352 Q1): a hung remote refuses after at most this many seconds
# SWAS-1352: `sh scripts/kit-mode-lib.sh --measure` (no operand) times kit_mode 20 times on the current directory's repo, each run under a 60 s budget raised inside
#   that arm only, prints one line per run, a min/median/p90/max summary and the budget _km_budget_rule gives for that max; it writes nothing to the repo.
# S3b adds the constant KM_BUDGET (the one budget; a selftest copy shortens it by a copy-only sed), kit_mode_load, kit_mode_prep, kit_mode_git,
#   kit_mode_norewrite, kit_mode_recheck <clone> <remote> <tested-url> <probe-answer> and kit_mode_stub_lib <src> <dest> <adopted|contributor-definite>.
_km_ch() { _nl='
'; _tab=$(printf '\t'); _rs=$(printf '\036'); _bs=$(printf '\\'); }
_km_u() { printf 'contributor %s %s\n' unverified "$1"; }   # MUT-UNVER
kit_mode_status() { case "$1" in adopted) return 0 ;; "contributor definite") return 1 ;; local) return 4 ;; own) return 5 ;; esac; return 3; }
_km_say() { printf '%s\n' "$1"; kit_mode_status "$1"; }

# kit_mode_valid_answer <whole capture> — succeeds only when it is exactly one of the five shapes: one line, a known <step> word.
kit_mode_valid_answer() {
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  case "$1" in
    adopted|"contributor definite"|local|own) return 0 ;;
    "contributor unverified "*) ;;
    *) return 1 ;;
  esac
  case "${1#contributor unverified }" in env|version|url|config|fetch|tree|deadline|gh|file) return 0 ;; esac
  return 1
}

# ---- step 2 judgements: pure text, reused by S3 -------------------------------------------------------------------------------------
# kit_mode_url_ok <url> — https with no userinfo; ssh://; scp-like (no / before the first :, host [A-Za-z0-9._-]+ not starting with -).
kit_mode_url_ok() {
  case "$1" in
    ''|-*|*[[:space:]]*|*[[:cntrl:]]*) return 1 ;;
    https://*) _ku=${1#https://}; _ku=${_ku%%/*}
      case "$_ku" in ''|-*) return 1 ;; esac
      case "$_ku" in *@*) return 1 ;; esac   # MUT-USERINFO
      return 0 ;;
    ssh://*) _ku=${1#ssh://}; _ku=${_ku%%/*}; _ku=${_ku##*@}; _ku=${_ku%%:*}
      case "$_ku" in ''|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac
      return 0 ;;
    *://*) return 1 ;;   # MUT-SCHEME
  esac
  case "$1" in *:*) ;; *) return 1 ;; esac   # MUT-PATHURL-FIXTURE
  _ku=${1%%:*}
  case "$_ku" in */*) return 1 ;; esac
  case "${1#*:}" in :*|'') return 1 ;; esac   # MUT-HELPER
  _ku=${_ku##*@}
  case "$_ku" in ''|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  return 0
}
_km_path_ok() { case "$1" in ''|-*|*[!A-Za-z0-9._/~-]*) return 1 ;; esac; return 0; }
# kit_mode_ssh_ok <command> — empty, or `ssh` then any of `-i <path>`, `-o IdentitiesOnly=yes`, `-F <path>`; nothing else.
kit_mode_ssh_ok() (
  IFS=' '; set -f
  if [ -z "$1" ]; then exit 0; fi
  set -- $1
  if [ "$1" != ssh ]; then exit 1; fi
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      -i|-F) if [ $# -lt 2 ] || ! _km_path_ok "$2"; then exit 1; fi; shift 2 ;;
      -o) if [ "${2-}" != IdentitiesOnly=yes ]; then exit 1; fi; shift 2 ;;
      *) exit 1 ;;
    esac
  done
  exit 0
)
_km_ssh_gate() { kit_mode_ssh_ok "$1"; }   # MUT-SSH
# E12 (round 2): macOS TMPDIR ends in a slash, so "${TMPDIR}/kit.XXXXXX" gave .../T//kit.abc and the guard's $TMPDIR/kit.?*/r check refused the probe. Every scratch path is built from this base.
# _km_tmpbase — prints TMPDIR (or /tmp) with every trailing slash removed (a lone / stays)
_km_tmpbase() { _tb=${TMPDIR:-/tmp}; while :; do case "$_tb" in ?*/) _tb=${_tb%/} ;; *) break ;; esac; done; printf '%s\n' "$_tb"; }   # MUT-TMPSLASH
# shellcheck disable=SC2194  # the constant word is the list itself; the pattern carries the argument
_km_fn_allowed() { case " module ml which " in *" $1 "*) return 0 ;; esac; return 1; }   # MUT-FNLIST
# E12 (M1): step 0 refuses EVERY exported function (BASH_FUNC_*) except module, ml and which. The allowance stands only while the SW-FNCALL cell proves this library never calls those three (it uses `command -v`).
# _km_fn_hint — on stderr, names each refused exported function and the fix; reads KM_ENV_NAMES, prints nothing else
_km_fn_hint() (
  _km_ch; IFS=$_nl; set -f
  for _n in ${KM_ENV_NAMES-}; do
    case "$_n" in
      BASH_FUNC_*%%|BASH_FUNC_*'()')
        _c=${_n#BASH_FUNC_}; _c=${_c%??}
        if _km_fn_allowed "$_c"; then continue; fi
        case "$_c" in ''|*[!A-Za-z0-9_.:-]*) _c='<a name with unusual characters>' ;; esac
        printf 'kit-mode: the exported shell function %s is refused; remove it with: unset -f %s\n' "$_c" "$_c" >&2   # MUT-FNHINT
        ;;
    esac
  done
  return 0
)
# kit_mode_head_branch <ls-remote --symref text> — prints <x> of the ONE `ref: refs/heads/<x>	HEAD` line; fails on none, two, or any other kind of line.
kit_mode_head_branch() (
  _km_ch; IFS=$_nl; set -f; _n=0; _x=
  for _l in ${1-}; do
    case "$_l" in
      "ref: refs/heads/"?*"${_tab}HEAD") _x=${_l#ref: refs/heads/}; _x=${_x%"${_tab}HEAD"}; _n=$((_n+1)) ;;
      *"${_tab}HEAD") _h=${_l%"${_tab}HEAD"}; case "$_h" in ''|*[!0-9a-f]*) exit 1 ;; esac ;;
      *) exit 1 ;;
    esac
  done
  if [ "$_n" -ne 1 ]; then exit 1; fi   # MUT-HEADAMB
  if [ -z "$_x" ]; then exit 1; fi
  printf '%s\n' "$_x"
)
_km_blob_ok() {
  if [ "$2" != blob ]; then return 1; fi
  case "$1" in 100644|100755) return 0 ;; esac   # MUT-SYMLINK
  return 1
}

# ---- S2: the scratch-config writer (design §2 step 3): pure text, printf only, no git, no file ----------------------------------------
# _km_esc <text> <v|s> — sets _e to the text with \ and " backslash-escaped; v (a value) also writes newline as \n and tab as \t; any other
# control character (and, for s, a newline or tab) cannot be written, so it fails.
_km_esc() {
  _e=; _er=$1
  while [ -n "$_er" ]; do
    _c=${_er%"${_er#?}"}; _er=${_er#?}
    case "$_c" in
      '\'|'"') _e=$_e$_bs$_c ;;   # MUT-SCQUOTE
      "$_nl") if [ "$2" != v ]; then return 1; fi; _e=$_e${_bs}n ;;
      "$_tab") if [ "$2" != v ]; then return 1; fi; _e=$_e${_bs}t ;;
      *[[:cntrl:]]*) return 1 ;;
      *) _e=$_e$_c ;;
    esac
  done
  return 0
}
# _km_sc_skip <key> — succeeds for a listing key the scratch config must NOT copy (keys are lowercase in the listing)
_km_sc_skip() {
  case "$1" in
    url.*|remote.*|branch.*) return 0 ;;   # MUT-SCURL
    include.*|includeif.*) return 0 ;;   # MUT-SCINCL
    core.bare|core.worktree|core.repositoryformatversion|extensions.*) return 0 ;;
    core.fsmonitor|core.hookspath|core.hooksPath|alias.*|core.sshcommand|core.sshCommand) return 0 ;;
    commit.gpgsign|gpg.*) if [ "${_km_dropgpg-}" = 1 ]; then return 0; fi ;;   # MUT-GPG
  esac
  return 1
}
# _km_sc_put <key> <hasvalue 0|1> <value> — appends the header (when it changed) and the line to _out; the key splits at its first and last dot
_km_sc_put() {
  _pk=$1; _ph=$2; _pv=$3
  case "$_pk" in *.*) ;; *) return 1 ;; esac
  _ps=${_pk%%.*}; _pr=${_pk#*.}; _pb=; _pbis=0; _pn=$_pr
  case "$_pr" in *.*) _pn=${_pr##*.}; _pb=${_pr%.*}; _pbis=1 ;; esac
  case "$_ps" in ''|*[!A-Za-z0-9-]*) return 1 ;; esac
  case "$_pn" in ''|*[!A-Za-z0-9-]*) return 1 ;; esac
  _ht="[$_ps]"
  if [ "$_pbis" = 1 ]; then
    if [ -z "$_pb" ]; then return 1; fi
    _km_esc "$_pb" s || return 1
    _ht="[$_ps \"$_e\"]"
  fi
  if [ "$_ht" != "$_hl" ]; then _out=$_out$_ht$_nl; _hl=$_ht; fi
  if [ "$_ph" = 0 ]; then   # MUT-SCVLESS
    _out=$_out$_tab$_pn$_nl
    return 0
  fi
  _km_esc "$_pv" v || return 1
  _ln=$_tab$_pn' ='
  if [ -n "$_pv" ]; then
    case "$_pv" in " "*|*" "|*'#'*|*';'*) _ln="$_ln \"$_e\"" ;; *) _ln="$_ln $_e" ;; esac
  fi
  _out=$_out$_ln$_nl
}
# _km_sc_pass <p|o> — walks the listing: p picks the write remote's proxy keys (renamed to origin), o picks every other key not excluded
_km_sc_pass() {
  _pass=$1; IFS=$_rs; set -f
  set -- ${KM_CONFIG-}
  while [ $# -gt 0 ]; do
    if [ $# -lt 2 ]; then return 1; fi
    case "$1" in system|global|local|worktree|command) ;; *) return 1 ;; esac
    _k=${2%%"$_nl"*}; _v=; _hv=0
    case "$2" in *"$_nl"*) _hv=1; _v=${2#*"$_nl"} ;; esac
    shift 2
    _p=0
    case "$_k" in "remote.${KM_REMOTE}.proxy") _k=remote.origin.proxy; _p=1 ;; "remote.${KM_REMOTE}.proxyauthmethod") _k=remote.origin.proxyAuthMethod; _p=1 ;; esac   # MUT-SCPROXY
    if [ "$_pass" = p ]; then
      if [ "$_p" = 1 ]; then _km_sc_put "$_k" "$_hv" "$_v" || return 1; fi
    elif [ "$_p" = 0 ]; then
      if ! _km_sc_skip "$_k"; then _km_sc_put "$_k" "$_hv" "$_v" || return 1; fi
    fi
  done
  return 0
}
# kit_mode_scratch_config <resolved push url> — prints the config text; on any refusal prints nothing and returns 1 (the probe is then `unverified`)
kit_mode_scratch_config() (
  _km_ch; _out=; _hl=
  if [ -z "${KM_REMOTE-}" ] || [ -z "${1-}" ]; then exit 1; fi
  _km_sc_put remote.origin.url 1 "$1" || exit 1
  _km_sc_pass p || exit 1
  _km_sc_pass o || exit 1
  printf '%s' "$_out"
)

# ---- the stages: each prints its answer and returns 0 when it DECIDES, returns 1 when the input passes ------------------------------
_km_s_env() (
  _km_ch; IFS=$_nl; set -f
  for _n in ${KM_ENV_NAMES-}; do
    case "$_n" in
      GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR|GIT_EXEC_PATH|GIT_SSH) _km_u env; exit 0 ;;
      BASH_FUNC_*%%|BASH_FUNC_*'()') _c=${_n#BASH_FUNC_}; if ! _km_fn_allowed "${_c%??}"; then _km_u env; exit 0; fi ;;
    esac
  done
  exit 1
)
_km_s_local() {
  if [ "${KM_HAS_REMOTE-}" = no ]; then printf 'local\n'; return 0; fi   # MUT-LOCAL
  return 1
}
_km_s_version() {
  _kv=${KM_GIT_VERSION-}; _kv=${_kv#git version }
  _kmaj=${_kv%%.*}; _kmin=${_kv#*.}; _kmin=${_kmin%%.*}; _kmin=${_kmin%% *}
  case "$_kmaj.$_kmin" in .*|*.|*[!0-9.]*) _km_u version; return 0 ;; esac
  if [ "$_kmaj" -lt 2 ] || { [ "$_kmaj" -eq 2 ] && [ "$_kmin" -lt 32 ]; }; then _km_u version; return 0; fi   # MUT-FLOOR
  return 1
}
_km_s_url() (
  _km_ch; _u=${KM_PUSH_URLS-}; _u=${_u%"$_nl"}
  if [ -z "$_u" ]; then _km_u url; exit 0; fi
  case "$_u" in *"$_nl"*) _km_u url; exit 0 ;; esac   # MUT-2URL
  case "$_u" in *[[:cntrl:]]*) _km_u url; exit 0 ;; esac
  if ! kit_mode_url_ok "$_u"; then _km_u url; exit 0; fi
  exit 1
)
_km_s_config() (
  _km_ch; IFS=$_rs; set -f   # MUT-LINEPARSE
  set -- ${KM_CONFIG-}
  while [ $# -gt 0 ]; do
    if [ $# -lt 2 ]; then _km_u config; exit 0; fi
    case "$1" in system|global|local|worktree|command) ;; *) _km_u config; exit 0 ;; esac
    _k=${2%%"$_nl"*}; _v=
    case "$2" in *"$_nl"*) _v=${2#*"$_nl"} ;; esac
    case "$_k" in
      "remote.${KM_REMOTE-}.receivepack"|"remote.${KM_REMOTE-}.vcs") _km_u config; exit 0 ;;   # MUT-PUSHDIV
      "remote.${KM_REMOTE-}.url"|"remote.${KM_REMOTE-}.pushurl") case "$_v" in *[[:cntrl:]]*) _km_u url; exit 0 ;; esac ;;
      core.sshcommand|core.sshCommand) if ! _km_ssh_gate "$_v"; then _km_u config; exit 0; fi ;;
    esac
    shift 2
  done
  if ! _km_ssh_gate "${KM_SSH_CMD-}"; then _km_u config; exit 0; fi
  exit 1
)
_km_s_fetch() {
  if ! _kx=$(kit_mode_head_branch "${KM_SYMREF-}"); then _km_u fetch; return 0; fi
  if [ "${KM_REFFMT-}" != ok ]; then _km_u fetch; return 0; fi   # MUT-REFFMT
  return 1
}
_km_s_tree() (
  _km_ch; IFS=$_nl; set -f; _kg=0; _kr=0; _kgm=; _kgt=; _krm=; _krt=
  for _l in ${KM_TREE-}; do
    _pa=${_l#*"$_tab"}; _me=${_l%%"$_tab"*}; _mo=${_me%% *}; _ty=${_me#* }; _ty=${_ty%% *}
    case "$_pa" in
      .claude/hooks/guard-core.sh) _kg=$((_kg+1)); _kgm=$_mo; _kgt=$_ty ;;
      REQUIRED-CHECKS.md) _kr=$((_kr+1)); _krm=$_mo; _krt=$_ty ;;
      *) _km_u tree; exit 0 ;;
    esac
  done
  if [ "$_kg" -gt 1 ] || [ "$_kr" -gt 1 ]; then _km_u tree; exit 0; fi
  if _km_blob_ok "$_kgm" "$_kgt" && _km_blob_ok "$_krm" "$_krt"; then printf 'adopted\n'; else printf 'contributor definite\n'; fi   # MUT-OR
  exit 0
)
_km_judge() {
  _km_s_env && return 0
  _km_s_local && return 0
  _km_s_version && return 0
  _km_s_url && return 0
  _km_s_config && return 0
  _km_s_fetch && return 0
  _km_s_tree
}
# kit_mode_decide — the whole decision, from the KM_* variables above. Prints one answer line; its status maps the answer.
kit_mode_decide() {
  _km_ans=$(_km_judge) || _km_ans=
  if ! kit_mode_valid_answer "$_km_ans"; then _km_ans="contributor unverified env"; fi
  _km_say "$_km_ans"   # KIT-MODE-ANSWER
}

# ---- S3a: the I/O shell: step 0, kit_mode, the probe (design §2 steps 0, 1, 3, 4) ----------------------------------------------------
_km_libpath() {
  if [ -n "${KM_LIB-}" ]; then printf '%s' "$KM_LIB"; return 0; fi
  case "$0" in */kit-mode-lib.sh|kit-mode-lib.sh) printf '%s' "$0" ;; *) printf '%s/kit-mode-lib.sh' "$(dirname "$0")" ;; esac
}
# _km_envnames — prints the step 0 names that are set, and every exported BASH_FUNC_* name, one per line
_km_envnames() (
  _km_ch; _nm=
  for _n in GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH; do
    eval "_s=\${$_n+set}"
    if [ -n "$_s" ]; then _nm=$_nm$_n$_nl; fi
  done
  printf '%s' "$_nm"
  env | LC_ALL=C sed -n 's/^\(BASH_FUNC_[^=]*\)=.*/\1/p'
)
# _km_tmp_in_repo — succeeds when the directory the scratch dirs are made in (TMPDIR, else /tmp) is inside any repo (the discovery read; S4 adds the file rule)
_km_tmp_in_repo() (
  unset GIT_CEILING_DIRECTORIES GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  GIT_DISCOVERY_ACROSS_FILESYSTEM=1; LC_ALL=C; export GIT_DISCOVERY_ACROSS_FILESYSTEM LC_ALL
  git -C "${TMPDIR:-/tmp}" rev-parse --absolute-git-dir >/dev/null 2>&1   # MUT-TMPCHK
)
# kit_mode_step0 — step 0, once per verb call: prints the answer line and returns 3 when it refuses; prints nothing and returns 0 on a pass
kit_mode_step0() {
  KM_ENV_NAMES=$(_km_envnames); KM_SSH_CMD=${GIT_SSH_COMMAND-}
  if _km_s_env; then _km_fn_hint; return 3; fi   # MUT-STEP0
  if _km_tmp_in_repo; then _km_u env; return 3; fi
  return 0
}
# _km_pre — the stages before the probe (steps 0-2): prints the answer and returns 0 when one decides, returns 1 when the input passes
_km_pre() {
  _km_s_env && return 0
  _km_s_local && return 0
  _km_s_version && return 0
  _km_s_url && return 0
  _km_s_config
}
# _km_ssh_effective — the ssh command git would use: GIT_SSH_COMMAND, else the listing's last core.sshcommand, else plain ssh
_km_ssh_effective() (
  _km_ch
  if [ -n "${KM_SSH_CMD-}" ]; then printf '%s' "$KM_SSH_CMD"; exit 0; fi
  IFS=$_rs; set -f; _s=ssh; set -- ${KM_CONFIG-}
  while [ $# -ge 2 ]; do
    case "${2%%"$_nl"*}" in core.sshcommand|core.sshCommand) case "$2" in *"$_nl"*) _s=${2#*"$_nl"} ;; esac ;; esac
    shift 2
  done
  if [ -z "$_s" ]; then _s=ssh; fi
  printf '%s' "$_s"
)
# _km_gather <clone> <cfg file> — reads steps 0-1 into the KM_* variables of the CALLING shell (KM_REMOTE and KM_ENV_NAMES/KM_SSH_CMD set before); safe under a verb's set -e
_km_gather() {
  KM_GIT_VERSION=$(git --version 2>/dev/null) || KM_GIT_VERSION=; KM_HAS_REMOTE=yes
  if [ -z "${BOARD_CLAIM_REMOTE+x}" ] && [ -z "${GIT_DIR+x}" ] && [ -z "${GIT_COMMON_DIR+x}" ]; then
    if _kp=$(git -C "$1" remote 2>/dev/null) && [ -z "$_kp" ]; then KM_HAS_REMOTE=no; fi
  fi
  if _kt=$(git -C "$1" remote get-url --push --all "$KM_REMOTE" 2>/dev/null; _kq=$?; printf x; exit "$_kq"); then KM_PUSH_URLS=${_kt%x}; else KM_PUSH_URLS=; fi   # MUT-GETURL
  _kq=1
  if ( unset GIT_CONFIG; KIT_MODE_FRONT_DOOR=1 git -C "$1" -c core.fsmonitor=false -c core.hooksPath=/dev/null config -z --show-scope --list --includes ) > "$2" 2>/dev/null; then _kq=0; fi   # MUT-NEUTRAL
  KM_CONFIG=x
  if [ "$_kq" -eq 0 ] && [ -z "$(tr -cd '\036' < "$2")" ]; then KM_CONFIG=$(tr '\000' '\036' < "$2"); fi
}
# kit_mode_load <clone> <remote> — for a verb, after kit_mode: sets KM_REMOTE, KM_ENV_NAMES, KM_SSH_CMD, KM_PUSH_URLS, KM_CONFIG ... in the caller's shell (no network)
kit_mode_load() {
  _km_ch; KM_REMOTE=${2-}
  KM_ENV_NAMES=$(_km_envnames); KM_SSH_CMD=${GIT_SSH_COMMAND-}
  _klf=$(mktemp "$(_km_tmpbase)/kit.XXXXXX") || return 1
  _km_gather "${1-}" "$_klf"
  rm -f "$_klf" >/dev/null 2>&1 || :   # best-effort and silent: under guard shims a blocked rm must not print or change the status
  # SWAS-1291 (design 2026-12-05-contributor-mode-p3-design.md:120): a <remote> that is no configured remote NAME (a literal URL or
  # path, as the kit's own selftests give BOARD_CLAIM_REMOTE) is itself the push URL. kit_mode answers "contributor unverified url"
  # for it before any verb loads, so this only runs under a copy whose answer lines are stubbed; kit_mode_recheck reaches it too,
  # through this function, so the recheck sees the URL the verb recorded. A named remote is read exactly as before.
  if [ -z "${KM_PUSH_URLS-}" ] && [ -n "$KM_REMOTE" ]; then
    _klr=$(git -C "${1-}" remote 2>/dev/null) || _klr=
    case "$_nl$_klr$_nl" in *"$_nl$KM_REMOTE$_nl"*) ;; *) KM_PUSH_URLS=$KM_REMOTE$_nl ;; esac
  fi
}
# _km_env_adjust — the probe's environment adjustments, in the CURRENT shell (call it in a subshell): the probe launch and kit_mode_git both use this one function
_km_env_adjust() {
  for _n in $(env | LC_ALL=C sed -n -e 's/^\(GIT_CONFIG_KEY_[0-9]*\)=.*/\1/p' -e 's/^\(GIT_CONFIG_VALUE_[0-9]*\)=.*/\1/p'); do unset "$_n"; done
  unset GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
  GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; GIT_TERMINAL_PROMPT=0; GCM_INTERACTIVE=never
  GIT_SSH_COMMAND="$(_km_ssh_effective) -o BatchMode=yes -o ConnectTimeout=5"
  export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_TERMINAL_PROMPT GCM_INTERACTIVE GIT_SSH_COMMAND
}
# kit_mode_git <dir> <git args...> — git in <dir> under the probe's environment (after kit_mode_load; a form-2 push site uses this and nothing else)
kit_mode_git() (
  _km_ch; _kgd=${1-}
  if [ -z "$_kgd" ]; then exit 2; fi
  shift
  _km_env_adjust   # MUT-KMGIT
  exec git -C "$_kgd" "$@"
)
# kit_mode_prep <dir> — writes the probe's scratch config into the throwaway git dir <dir>, minus commit.gpgsign and every gpg.* key (bc_iso_dir writes its own on top)
kit_mode_prep() {
  _km_ch; _pdir=${1-}
  if [ -z "$_pdir" ]; then return 1; fi
  _ppc=$( _km_dropgpg=1; kit_mode_scratch_config "${KM_PUSH_URLS%"$_nl"}" ) || return 1
  _ppg=$(kit_mode_git "$_pdir" rev-parse --absolute-git-dir) || return 1
  printf '%s\n' "$_ppc" >> "$_ppg/config" || return 1
  :   # KM-PREPFAULT
  return 0
}
# kit_mode_norewrite <dir> <url> — writes nothing (E10): ls-remote --get-url origin (by NAME, in the prepped <dir> whose origin is <url>) gives <url> after insteadOf expansion, and the url.*.pushinsteadof keys are read; a difference or a prefix hit fails (the verb refuses with 12)
kit_mode_norewrite() {
  _nwd=${1-}; _nwu=${2-}
  _nw=$(kit_mode_git "$_nwd" ls-remote --get-url origin 2>/dev/null) || return 1
  if [ "$_nw" != "$_nwu" ]; then return 1; fi   # MUT-NOREWRITE
  _nwp=$(kit_mode_git "$_nwd" config --get-regexp '^url\..*\.pushinsteadof$' 2>/dev/null) || _nwp=
  while IFS= read -r _nwl; do
    if [ -z "$_nwl" ]; then continue; fi
    _nwv=${_nwl#* }
    case "$_nwu" in "$_nwv"*) return 1 ;; esac   # MUT-PUSHINSTEADOF
  done <<NWEOF
$_nwp
NWEOF
  return 0
}
# kit_mode_recheck <clone> <remote> <tested url> <probe answer> — steps 0-2 again, locally: fails when any answer differs from the probe's or the URL is not the tested one
kit_mode_recheck() {
  kit_mode_load "${1-}" "${2-}" || return 1   # MUT-RECHECK
  if _rcp=$(_km_pre); then
    if [ "$_rcp" != "${4-}" ]; then return 1; fi
  else
    case "${4-}" in adopted|"contributor definite") ;; *) return 1 ;; esac
  fi
  if [ "${KM_PUSH_URLS%"$_nl"}" != "${3-}" ]; then return 1; fi
  return 0
}
# kit_mode_stub_lib <src lib> <dest> <adopted|contributor-definite> — a copy whose answer lines (those ending KIT-MODE-ANSWER) print the fixed answer; everything else stays real
kit_mode_stub_lib() {
  case "${3-}" in adopted) _sta=adopted ;; contributor-definite) _sta='contributor definite' ;; *) return 1 ;; esac
  sed "/# KIT-MODE-ANSWER\$/s/.*/  _km_say \"$_sta\"   # KIT-MODE-ANSWER/" "$1" > "$2"
}

# ---- S3b: the deadline (design §2 step 5): one budget (KM_BUDGET), a watchdog, and a kill that reaches every descendant -------------------------
# _km_budget_rule <max seconds> — prints the budget the rule gives for a measured max: the larger of 2 x max and 15, never above KM_BUDGET_CAP (whole seconds, POSIX arithmetic)
_km_budget_rule() {
  _kbr=$(( 2 * ${1:-0} ))
  if [ "$_kbr" -lt 15 ]; then _kbr=15; fi   # the floor
  if [ "$_kbr" -gt "$KM_BUDGET_CAP" ]; then _kbr=$KM_BUDGET_CAP; fi   # the cap
  printf '%s\n' "$_kbr"
}
# _km_wait_dead <pid> — waits at most ~3 s for the pid to go; a pid that is still there gets KILL
_km_wait_dead() {
  _kwn=0
  while kill -0 "$1" 2>/dev/null && [ "$_kwn" -lt 30 ]; do _kwn=$((_kwn+1)); sleep 0.1 2>/dev/null || sleep 1; done
  if kill -0 "$1" 2>/dev/null; then kill -s KILL "$1" 2>/dev/null; fi
  return 0
}
# _km_desc <pid> — prints every descendant pid, deepest first, found by repeating pgrep -P until no new pid appears
_km_desc() (
  _fr=$1; _ord=
  while [ -n "$_fr" ]; do
    _nx=
    for _p in $_fr; do _nx="$_nx $(pgrep -P "$_p" 2>/dev/null | tr '\n' ' ')"; done
    _nx=$(echo $_nx)
    for _p in $_nx; do _ord="$_p $_ord"; done
    _fr=$_nx   # MUT-CHILDREN
  done
  echo $_ord
)
# _km_kill_tree <pid> [nowait] — TERM to the pid's group when it LEADS one (ps -o pgid= equals the pid: checked, not assumed), else to every descendant (leaves first), then the pid
_km_kill_tree() (
  _kk=$1
  if ! kill -0 "$_kk" 2>/dev/null; then exit 0; fi
  _kg=$(ps -o pgid= -p "$_kk" 2>/dev/null | tr -d ' \t')
  if [ "$_kg" = "$_kk" ]; then   # MUT-PGID
    kill -s TERM -- "-$_kk" 2>/dev/null
  else
    for _kq2 in $(_km_desc "$_kk"); do kill -s TERM "$_kq2" 2>/dev/null; done
    kill -s TERM "$_kk" 2>/dev/null
  fi
  if [ -z "${2-}" ]; then _km_wait_dead "$_kk"; fi
  exit 0
)
# _km_probe_stop — the EXIT trap's hook: kills the probe and the watchdog (pids in the scratch dir) and waits, before the scratch dir is removed
_km_probe_stop() {
  for _kf2 in pid wd; do
    _ksp=$(cat "$_ksd/$_kf2" 2>/dev/null) || _ksp=
    if [ -n "$_ksp" ]; then _km_kill_tree "$_ksp"; fi
  done
  return 0
}
# The parent writes <dir>/reaped once the probe is waited for, before it stops the watchdog. Without job control the stop is TERM to the sleep, then to this
# shell, so this shell can wake between the two; it then finds reaped and returns, so a probe that finished is never read as a deadline.
_km_watchdog() {
  sleep "$KM_BUDGET"
  if [ -f "$1/reaped" ]; then return 0; fi   # MUT-WDREAPED
  : > "$1/deadline"
  _km_kill_tree "$2"
}
_km_probe_child() {
  _km_env_adjust
  exec /bin/sh "$(_km_libpath)" probe "$1" "$2"   # MUT-ENVI
}
# _km_probe_run <scratch dir> <object format> — the probe as a background job (own group when job control works), the scratch config from <dir>/scratch.cfg, under the watchdog;
# on expiry <dir>/deadline exists. Returns once the probe is gone, so the caller may remove the dir.
_km_probe_run() {
  (
    set -m   # KM-SETM
    _km_probe_child "$1" "$2" < "$1/scratch.cfg" > /dev/null 2>&1 &
    _kpp=$!; printf '%s' "$_kpp" > "$1/pid"
    _km_watchdog "$1" "$_kpp" > /dev/null 2>&1 &
    _kwd=$!; printf '%s' "$_kwd" > "$1/wd"
    wait "$_kpp" 2>/dev/null
    : > "$1/reaped"   # MUT-REAPED
    _km_kill_tree "$_kwd" nowait
    wait "$_kwd" 2>/dev/null
  ) 2>/dev/null
  return 0
}
# _km_core <clone> <remote> — gathers the inputs (steps 0-1), judges steps 0-2, then probes (steps 3-4); prints one answer line; the scratch dir is $_ksd
_km_core() {
  _km_ch; _kc=${1-}; KM_REMOTE=${2-}   # MUT-UPSTREAM
  KM_ENV_NAMES=$(_km_envnames); KM_SSH_CMD=${GIT_SSH_COMMAND-}
  if _kp=$(_km_s_env); then printf '%s\n' "$_kp"; return 0; fi
  _km_gather "$_kc" "$_ksd/cfg"
  if _kp=$(_km_pre); then printf '%s\n' "$_kp"; return 0; fi
  _kf=$(git -C "$_kc" rev-parse --show-object-format 2>/dev/null)
  case "$_kf" in sha1|sha256) ;; *) _kf=$(git -C "$_kc" config --get extensions.objectformat 2>/dev/null) ;; esac
  case "$_kf" in sha256) ;; *) _kf=sha1 ;; esac
  if ! kit_mode_scratch_config "${KM_PUSH_URLS%"$_nl"}" > "$_ksd/scratch.cfg"; then printf 'contributor unverified config\n'; return 0; fi
  _km_probe_run "$_ksd" "$_kf"
  if [ -f "$_ksd/deadline" ]; then printf 'contributor unverified deadline\n'; return 0; fi   # MUT-DLFAIL
  if [ ! -f "$_ksd/done" ]; then printf 'contributor unverified fetch\n'; return 0; fi
  KM_SYMREF=$(cat "$_ksd/symref" 2>/dev/null); KM_REFFMT=$(cat "$_ksd/reffmt" 2>/dev/null); KM_TREE=$(cat "$_ksd/tree" 2>/dev/null)
  _kp=$(kit_mode_decide); printf '%s\n' "$_kp"
}
_km_body() {
  set +e; _km_ch; _krc=3
  _ksd=$(mktemp -d "$(_km_tmpbase)/kit.XXXXXX") || { _km_u env; return 3; }
  trap '_km_probe_stop; rm -rf "$_ksd" >/dev/null 2>&1 || :; exit "$_krc"' EXIT   # MUT-SCRATCHRM
  trap 'exit 3' HUP INT TERM
  chmod 700 "$_ksd" 2>/dev/null
  _ka=$(_km_core "${1-}" "${2-}")
  if ! kit_mode_valid_answer "$_ka"; then _ka="contributor unverified env"; fi
  _km_say "$_ka"   # KIT-MODE-ANSWER
  _krc=$?
  return "$_krc"
}
# kit_mode <clone> <write remote> — prints exactly one answer line and returns its status; the body runs in a subshell, so the verb's traps and options stay
kit_mode() ( _km_body "$@" )

# ---- E7: the repo-level write-remote rule (errata E7): kit_remote and kit_remote_url, read-only, no network ---------------------------------
# Both read git the way kit_mode does (GIT_CONFIG unset, LC_ALL=C), in a subshell, and print on stdout only an answer. A refusal prints nothing on stdout and returns 3.
# _km_listed <newline list> <name> — succeeds when <name> is exactly one line of the list
_km_listed() {
  _km_ch
  case "${2-}" in ''|*"$_nl"*) return 1 ;; esac
  case "$_nl${1-}$_nl" in *"$_nl$2$_nl"*) return 0 ;; esac
  return 1
}
# _km_rmsg <pushdefault|ambiguous|none|read> — the refusal sentence of kit_remote, on stderr
_km_rmsg() {
  case "$1" in
    pushdefault) printf '%s\n' 'kit_remote: remote.pushDefault is not the exact name of a remote here; set it to the team remote: git config remote.pushDefault <team remote>' >&2 ;;
    ambiguous) printf '%s\n' 'kit_remote: more than one remote is named here and none is origin; set the team remote: git config remote.pushDefault <team remote>' >&2 ;;
    none) printf '%s\n' 'kit_remote: no git remote is named here; add the team remote by name: git remote add origin <url>' >&2 ;;
    *) printf '%s\n' 'kit_remote: the remotes could not be read' >&2 ;;
  esac
}
# kit_remote <clone> — prints the one write remote's name and returns 0, or prints nothing and returns 3 (the reason on stderr). In order:
#   remote.pushDefault (every scope, includes followed) when it is exactly a name `git remote` lists; else the only remote; else origin when it exists; else ambiguous.
#   A pushDefault that is not an existing remote's exact name (a URL, a path, a missing name) refuses at once and never falls through. @{upstream} and branch.*.pushRemote are never read.
kit_remote() (
  _km_ch; unset GIT_CONFIG; LC_ALL=C; export LC_ALL; _krc=${1-}
  if [ -z "$_krc" ]; then _km_rmsg read; exit 3; fi
  if ! _krn=$(git -C "$_krc" remote 2>/dev/null); then _km_rmsg read; exit 3; fi
  if _krd=$(git -C "$_krc" config --includes --get remote.pushDefault 2>/dev/null); then
    if _km_listed "$_krn" "$_krd"; then printf '%s\n' "$_krd"; exit 0; fi
    _km_rmsg pushdefault; exit 3   # MUT-PDFALL
  else
    _krq=$?
    if [ "$_krq" != 1 ]; then _km_rmsg read; exit 3; fi
  fi
  IFS=$_nl; set -f; set -- $_krn
  if [ $# -eq 0 ]; then _km_rmsg none; exit 3; fi
  if [ $# -eq 1 ]; then printf '%s\n' "$1"; exit 0; fi
  if _km_listed "$_krn" origin; then printf '%s\n' origin; exit 0; fi
  _km_rmsg ambiguous; exit 3
)
# kit_remote_url <clone> <remote> — prints the ONE push URL kit_mode would judge (`remote get-url --push --all`, unique, scheme-checked by kit_mode_url_ok) and returns 0; else prints nothing and returns 3
kit_remote_url() (
  _km_ch; unset GIT_CONFIG; LC_ALL=C; export LC_ALL; _kuc=${1-}; _kur=${2-}
  case "$_kuc" in '') exit 3 ;; esac
  case "$_kur" in ''|-*) exit 3 ;; esac
  if _kut=$(git -C "$_kuc" remote get-url --push --all "$_kur" 2>/dev/null; _kuq=$?; printf x; exit "$_kuq"); then _kuv=${_kut%x}; else exit 3; fi
  _kuv=${_kuv%"$_nl"}
  case "$_kuv" in '') exit 3 ;; esac
  case "$_kuv" in *"$_nl"*) exit 3 ;; esac   # MUT-URL2
  case "$_kuv" in *[[:cntrl:]]*) exit 3 ;; esac
  if ! kit_mode_url_ok "$_kuv"; then exit 3; fi
  printf '%s\n' "$_kuv"
)
# The probe (step 4), run as `/bin/sh <lib> probe <scratch dir> <format>` with the scratch config on stdin. It writes symref, reffmt, tree and, last, done into
# the scratch dir; a missing `done` means the fetch could not be read.
_kmp() { KIT_MODE_FRONT_DOOR=1 git -C "$_pd/r" -c core.hooksPath=/dev/null -c http.lowSpeedLimit=1000 -c "http.lowSpeedTime=$KM_BUDGET" -c remote.origin.promisor=true -c remote.origin.partialclonefilter=blob:none "$@"; }
_km_probe() {
  _km_ch; _pd=${1-}; _pf=${2-}
  case "$_pf" in sha1|sha256) ;; *) return 1 ;; esac
  git init -q --bare --object-format="$_pf" "$_pd/r" > /dev/null 2>&1 || return 1
  cat >> "$_pd/r/config" || return 1
  _kmp ls-remote --symref origin HEAD > "$_pd/symref" 2>/dev/null || return 1
  if _x=$(kit_mode_head_branch "$(cat "$_pd/symref")") && git check-ref-format --branch "$_x" > /dev/null 2>&1; then
    printf ok > "$_pd/reffmt"
    _kmp fetch --depth=1 --filter=blob:none --no-tags origin "refs/heads/$_x" > /dev/null 2>&1 || return 1
    _kmp ls-tree FETCH_HEAD -- .claude/hooks/guard-core.sh REQUIRED-CHECKS.md > "$_pd/tree" 2>/dev/null || return 1
  fi
  : > "$_pd/done"
}

# ---- S4: kit_mode_file (design §2 files steps 1-3): discovery, `own`, the .kit-run/ exemption, then kit_mode on the repo's origin ----------
# _km_rp <path> — sets _rp to the physical absolute path: every symlink on the way is followed (the `-L` test comes before anything else; a dangling link's target
# included); a component that does not exist stays as written. Fails on an unreadable link or a loop of more than 40 links.
_km_rp() {
  _rr=${1-}; _rh=0; _rcur=
  if [ -z "$_rr" ]; then return 1; fi
  case "$_rr" in /*) ;; *) _rw=$(pwd -P) || return 1; _rr=$_rw/$_rr ;; esac
  while :; do
    case "$_rr" in /*) _rr=${_rr#/}; continue ;; esac
    if [ -z "$_rr" ]; then break; fi
    case "$_rr" in */*) _rc=${_rr%%/*}; _rr=${_rr#*/} ;; *) _rc=$_rr; _rr= ;; esac
    case "$_rc" in .) continue ;; ..) _rcur=${_rcur%/*}; continue ;; esac
    if [ -L "$_rcur/$_rc" ]; then   # MUT-RPLINK
      _rh=$((_rh+1)); if [ "$_rh" -gt 40 ]; then return 1; fi
      _rt=$(readlink "$_rcur/$_rc") || return 1
      if [ -z "$_rt" ]; then return 1; fi
      case "$_rt" in /*) _rcur= ;; esac
      _rr=$_rt/$_rr
      continue
    fi
    _rcur=$_rcur/$_rc
  done
  _rp=${_rcur:-/}
  return 0
}
# _km_ancestor <physical path> — sets _ra to the nearest existing directory at or above it, one path component at a time
_km_ancestor() {
  _ra=${1-}
  while [ ! -d "$_ra" ]; do case "$_ra" in ''|/) return 1 ;; esac; _ra=${_ra%/*}; if [ -z "$_ra" ]; then _ra=/; fi; done   # MUT-ANCWALK
  return 0
}
# _km_disc_env — the environment of every discovery read, set in the CURRENT shell (call it in a subshell): no ceiling, no step 0 repo variables, across filesystems, one language
_km_disc_env() {
  unset GIT_CEILING_DIRECTORIES   # MUT-CEIL
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  GIT_DISCOVERY_ACROSS_FILESYSTEM=1   # MUT-ACROSSFS
  LC_ALL=C
  export GIT_DISCOVERY_ACROSS_FILESYSTEM LC_ALL
}
# _km_discover <dir> — the two discovery reads; sets _dk (tree | gitdir | none), _dt (toplevel, tree only), _dg (absolute git dir). Any other outcome fails.
_km_discover() {
  _dk=; _dt=; _dg=; _dd=${1-}
  _dgo=$( _km_disc_env; git -C "$_dd" rev-parse --absolute-git-dir 2>&1 ); _dgrc=$?
  if [ "$_dgrc" -ne 0 ]; then
    if [ "$_dgrc" -ne 128 ]; then return 1; fi   # MUT-DISCFAIL
    case "$_dgo" in *"not a git repository"*) ;; *) return 1 ;; esac   # MUT-DISCFAIL
    case "$_dgo" in *"filesystem boundary"*) return 1 ;; esac   # MUT-BOUNDARY
    _dk=none
    return 0
  fi
  case "$_dgo" in /*) ;; *) return 1 ;; esac
  case "$_dgo" in *"$_nl"*) return 1 ;; esac
  _dg=$_dgo
  _dit=$( _km_disc_env; git -C "$_dd" rev-parse --is-inside-work-tree 2>/dev/null ) || return 1
  if [ "$_dit" != true ]; then _dk=gitdir; return 0; fi   # MUT-GITDIR
  _dt=$( _km_disc_env; git -C "$_dd" rev-parse --show-toplevel 2>/dev/null ) || return 1
  case "$_dt" in /*) ;; *) return 1 ;; esac
  _dk=tree
  return 0
}
# kit_mode_kit_root [<script path>] — a verb calls it ONCE at its start, before any cd: sets KM_KIT_ROOT to the realpath of <the script's dir>/.. (empty when it cannot be resolved)
kit_mode_kit_root() {
  KM_KIT_ROOT=
  if _km_rp "$(dirname "${1-$0}")/.."; then KM_KIT_ROOT=$_rp; fi
  return 0
}
# _km_marker <dir> — the kit's principles marker: an ENGINEERING-PRINCIPLES.md, or a CLAUDE.md carrying the principles heading
_km_marker() {
  if [ -f "$1/ENGINEERING-PRINCIPLES.md" ]; then return 0; fi
  if [ -f "$1/CLAUDE.md" ] && grep -q -F 'Engineering Principles & Definition of Done' "$1/CLAUDE.md" 2>/dev/null; then return 0; fi
  return 1
}
# _km_same_repo — the file's repo (_fk _ft _fg) is the kit root's repo (_ko _kot _kog)
_km_same_repo() {
  case "$_fk" in
    tree) if [ "$_ko" = tree ] && [ "$_ft" = "$_kot" ]; then return 0; fi ;;
    none) if [ "$_ko" = none ]; then return 0; fi ;;
    gitdir) if [ "$_ko" = tree ] && [ "$_fg" = "$_kog" ]; then return 0; fi ;;
  esac
  return 1
}
# _km_own <realpath> — succeeds when the file is inside the kit's own checkout (marker, component containment, the kit root its own repo or none, the same repo)
_km_own() {
  _ok=${KM_KIT_ROOT-}   # MUT-KITROOTCD
  if [ -z "$_ok" ]; then return 1; fi
  _km_marker "$_ok" || return 1   # MUT-OWNMARK
  case "$1/" in "$_ok/"*) ;; *) return 1 ;; esac   # MUT-OWNPFX
  _km_discover "$_ok" || return 1
  _ko=$_dk; _kot=$_dt; _kog=$_dg
  case "$_ko" in tree) if [ "$_kot" != "$_ok" ]; then return 1; fi ;; none) ;; *) return 1 ;; esac   # MUT-OWNKIT
  _km_same_repo || return 1   # MUT-OWNSAME
  return 0
}
# kit_mode_kitrun_ok <toplevel> <realpath> — the .kit-run/ exemption: <toplevel>/.kit-run is a real directory (not a link), the path's realpath is inside it, and git reports it ignored.
# Local, no network, the same in every mode; the caller runs it before any judgement.
kit_mode_kitrun_ok() {
  _kk1=${1-}; _kk2=${2-}
  if [ -z "$_kk1" ] || [ -z "$_kk2" ]; then return 1; fi
  if [ -L "$_kk1/.kit-run" ] || [ ! -d "$_kk1/.kit-run" ]; then return 1; fi   # MUT-KRLINK
  _km_rp "$_kk1/.kit-run" || return 1
  _kkd=$_rp
  case "$_kk2/" in "$_kkd/"*) ;; *) return 1 ;; esac
  ( _km_disc_env; git -C "$_kk1" check-ignore -q -- "$_kk2" ) > /dev/null 2>&1 || return 1   # MUT-KRIGN
  return 0
}
# _km_file <path> — prints one answer line: steps 1-3 of the file rule
_km_file() {
  set +e; _km_ch
  if [ -z "${1-}" ]; then _km_u file; return 0; fi
  _km_rp "$1" || { _km_u file; return 0; }
  _kfp=$_rp
  _km_ancestor "$_kfp" || { _km_u file; return 0; }
  _km_discover "$_ra" || { _km_u file; return 0; }
  _fk=$_dk; _ft=$_dt; _fg=$_dg
  if [ "$_fk" = tree ] && kit_mode_kitrun_ok "$_ft" "$_kfp"; then printf 'own\n'; return 0; fi   # MUT-KRFIRST
  if _km_own "$_kfp"; then printf 'own\n'; return 0; fi
  case "$_fk" in
    none) printf 'local\n' ;;
    tree) kit_mode "$_ft" origin ;;
    gitdir) kit_mode "$_fg" origin ;;
  esac
  return 0
}
# kit_mode_file <path> — the shell for a file write: prints exactly one answer line and returns its status (a failure of any read is `contributor unverified file`)
kit_mode_file() (
  set +e; _km_ch
  _kfa=$(_km_file "${1-}")
  if ! kit_mode_valid_answer "$_kfa"; then _kfa="contributor unverified file"; fi
  _km_say "$_kfa"   # KIT-MODE-ANSWER
)

# ---- S5: kit_mode_gh (design §2 `gh` writes): the shell for a `gh` write target; reads only, one probe under the S3b watchdog ------------------------------
# _km_valid_repo <OWNER/REPO> — a copy of branch-protection-apply.sh's valid_repo (same body): one slash, [A-Za-z0-9._-] only, neither half `.` or `..`
_km_valid_repo() {
  case "$1" in */*/*|*/|/*|"") return 1 ;; */*) : ;; *) return 1 ;; esac
  case "$1" in *[!A-Za-z0-9._/-]*) return 1 ;; esac
  case "/$1/" in */./*|*/../*) return 1 ;; esac
  return 0
}
# _km_gh_host_ok <host> — [A-Za-z0-9.-]+ with an optional :<digits> port; never empty, never a leading `-`
_km_gh_host_ok() {
  case "$1" in ''|-*|:*|*[!A-Za-z0-9.:-]*) return 1 ;; esac
  case "$1" in *:*) case "${1#*:}" in ''|*[!0-9]*) return 1 ;; esac ;; esac
  return 0
}
# _km_gh_get <api path> [gh api args...] — one GET through gh (`command` skips a shell function named gh); a non-zero gh fails
_km_gh_get() {
  _kgp=$1; shift
  if [ -n "$_kgph" ]; then command gh api --hostname "$_kgph" "$_kgp" "$@"; else command gh api "$_kgp" "$@"; fi
}
# _km_gh_tree <tree or commit sha> — prints the entry lines (one `{"path":...` per line) of that tree; fails on a gh failure, an answer of a shape it does not know, or truncation.
# Every entry must read path, mode, type, sha in the forge's compact order, and the count of `"path":` must equal the count of such entries, so a reshaped answer is `unverified`, never an empty tree.
_km_gh_tree() {
  _gj=$(_km_gh_get "repos/$_kgpr/git/trees/$1") || return 1   # MUT-GHCONTENTS
  _gj=$(printf '%s' "$_gj" | tr -d '\n\r')
  case "$_gj" in '{'*'}') ;; *) return 1 ;; esac
  case "$_gj" in *'"tree":['*) ;; *) return 1 ;; esac
  case "$_gj" in *'"truncated":false'*) ;; *) return 1 ;; esac   # MUT-GHTRUNC
  _gn=$(printf '%s' "$_gj" | sed 's/"truncated":/\
&/g' | grep -c '^"truncated":')
  if [ "$_gn" != 1 ]; then return 1; fi
  _gl=$(printf '%s' "$_gj" | sed 's/{"path":/\
&/g' | grep '^{"path":')
  _gs=$(printf '%s' "$_gj" | sed 's/"path":/\
&/g' | grep -c '^"path":')
  _ge=$(printf '%s\n' "$_gl" | grep -c -E '^\{"path":"(([^"\\]|\\.)*)","mode":"[0-7]{6}","type":"(blob|tree|commit)","sha":"([0-9a-f]{40}|[0-9a-f]{64})"')
  if [ "$_gs" != "$_ge" ]; then return 1; fi
  printf '%s\n' "$_gl"
}
# _km_gh_find <entry lines> <name as a sed pattern> — prints `mode type sha` of the one entry with that name; prints nothing when it is absent; fails on two
_km_gh_find() {
  _gf=$(printf '%s\n' "$1" | sed -n -E 's/^\{"path":"'"$2"'","mode":"([0-7]{6})","type":"(blob|tree|commit)","sha":"([0-9a-f]{40}|[0-9a-f]{64})".*/\1 \2 \3/p')
  case "$_gf" in *"$_nl"*) return 1 ;; esac
  printf '%s' "$_gf"
}
# _km_gh_ls <`mode type sha`> <path> — one ls-tree-shaped line, so S1's _km_s_tree judges it
_km_gh_ls() { _gls=$2; set -- $1; printf '%s %s %s\t%s\n' "$1" "$2" "$3" "$_gls"; }
# _km_gh_probe <scratch dir> <strip names> <host> <owner/repo> — the one probe, run as a background job: it writes <dir>/tree and, last, <dir>/done; any failure leaves done unwritten
_km_gh_probe() {
  set +e; _km_ch; _gpd=$1; _kgph=$3; _kgpr=$4
  for _gn2 in $2; do unset "$_gn2"; done
  _gb=$(_km_gh_get "repos/$_kgpr" --jq .default_branch) || return 1
  case "$_gb" in ''|-*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  git check-ref-format --branch "$_gb" > /dev/null 2>&1 || return 1
  _gj=$(_km_gh_get "repos/$_kgpr/git/ref/heads/$_gb") || return 1
  _gj=$(printf '%s' "$_gj" | tr -d '\n\r')
  case "$_gj" in '{"ref":"refs/heads/'"$_gb"'",'*) ;; *) return 1 ;; esac
  _gsha=$(printf '%s' "$_gj" | sed -n -E 's/.*"object":\{"sha":"([0-9a-f]{40}|[0-9a-f]{64})","type":"commit".*/\1/p')
  case "$_gsha" in ''|*[!0-9a-f]*) return 1 ;; esac
  _gr0=$(_km_gh_tree "$_gsha") || return 1   # MUT-GHBRANCH
  _gm=$(_km_gh_find "$_gr0" 'REQUIRED-CHECKS[.]md') || return 1
  _gc=$(_km_gh_find "$_gr0" '[.]claude') || return 1
  _gg=
  case "$_gc" in "040000 tree "*)
    _gt=$(_km_gh_tree "${_gc#040000 tree }") || return 1
    _gh2=$(_km_gh_find "$_gt" hooks) || return 1
    case "$_gh2" in "040000 tree "*)
      _gt=$(_km_gh_tree "${_gh2#040000 tree }") || return 1
      _gg=$(_km_gh_find "$_gt" 'guard-core[.]sh') || return 1 ;;
    esac ;;
  esac
  { if [ -n "$_gg" ]; then _km_gh_ls "$_gg" .claude/hooks/guard-core.sh; fi; if [ -n "$_gm" ]; then _km_gh_ls "$_gm" REQUIRED-CHECKS.md; fi; } > "$_gpd/tree" || return 1
  : > "$_gpd/done"
}
# _km_gh_run <scratch dir> <strip names> <host> <owner/repo> — the probe as a background job (own group when job control works) under the S3b watchdog; on expiry <dir>/deadline exists
_km_gh_run() {
  (
    set -m   # KM-GHSETM
    _km_gh_probe "$1" "$2" "$3" "$4" < /dev/null > /dev/null 2>&1 &
    _kpp=$!; printf '%s' "$_kpp" > "$1/pid"
    _km_watchdog "$1" "$_kpp" > /dev/null 2>&1 &
    _kwd=$!; printf '%s' "$_kwd" > "$1/wd"
    wait "$_kpp" 2>/dev/null
    : > "$1/reaped"   # MUT-GHREAPED
    _km_kill_tree "$_kwd" nowait
    wait "$_kwd" 2>/dev/null
  ) 2>/dev/null
  return 0
}
# _km_gh_core <args of kit_mode_gh> — checks the inputs, runs the probe, judges with S1's tree rule; prints one answer line; the scratch dir is $_ksd
_km_gh_core() {
  _km_ch; set -f; IFS=" $_tab$_nl"; _kgs=; _kgh=
  if [ "${1-}" = --strip ]; then
    if [ $# -lt 2 ]; then _km_u gh; return 0; fi
    _kgs=$2; shift 2
  fi
  case $# in
    1) _kgr=$1 ;;
    2) _kgh=$1; _kgr=$2; _km_gh_host_ok "$_kgh" || { _km_u gh; return 0; } ;;
    *) _km_u gh; return 0 ;;
  esac
  _km_valid_repo "$_kgr" || { _km_u gh; return 0; }
  for _kn in $_kgs; do
    case "$_kn" in [A-Za-z_]*) ;; *) _km_u gh; return 0 ;; esac
    case "$_kn" in *[!A-Za-z0-9_]*) _km_u gh; return 0 ;; esac
  done
  _km_gh_run "$_ksd" "$_kgs" "$_kgh" "$_kgr"
  if [ -f "$_ksd/deadline" ]; then printf 'contributor unverified deadline\n'; return 0; fi   # MUT-GHDL
  if [ ! -f "$_ksd/done" ]; then _km_u gh; return 0; fi   # MUT-GHFAIL
  _kgt=$(cat "$_ksd/tree" 2>/dev/null)
  _kp=$(KM_TREE=$_kgt; _km_s_tree); printf '%s\n' "$_kp"
}
_km_gh_body() {
  set +e; _km_ch; _krc=3
  _ksd=$(mktemp -d "$(_km_tmpbase)/kit.XXXXXX") || { _km_u gh; return 3; }
  trap '_km_probe_stop; rm -rf "$_ksd" >/dev/null 2>&1 || :; exit "$_krc"' EXIT
  trap 'exit 3' HUP INT TERM
  chmod 700 "$_ksd" 2>/dev/null
  _ka=$(_km_gh_core "$@")
  if ! kit_mode_valid_answer "$_ka"; then _ka="contributor unverified gh"; fi
  _km_say "$_ka"   # KIT-MODE-ANSWER
  _krc=$?
  return "$_krc"
}
# kit_mode_gh [--strip "<NAME> ..."] [<host>] <owner>/<repo> — prints exactly one answer line and returns its status; the body runs in a subshell, so the verb's traps, options and env stay
kit_mode_gh() ( _km_gh_body "$@" )

# ---- selftest: in-process, text fixtures; the K cells (S3a) run local git against fixture repos ----------------------------------------
_kmt_ok() { _kmt_pass=$((_kmt_pass+1)); echo "selftest PASS: $1"; }
_kmt_bad() { _kmt_fail=$((_kmt_fail+1)); echo "selftest FAIL: $1"; }
_kmt_u() { _kmt_want="contributor unverified $1"; }
_kmt_d() { _kmt_want="contributor definite"; }
_kmt_env() { KM_ENV_NAMES="PATH${_nl}$1"; }
_kmt_ssh() { KM_SSH_CMD=$(printf '%s' "$1" | tr , ' '); }
_kmt_cfg() { KM_CONFIG=$KM_CONFIG$1$_rs$2${3+$_nl$3}$_rs; }   # <scope> <key> [<value>]: a record pair, as -z --show-scope prints it
_kmt_ent() { case "$1" in -) return 0 ;; 040000) _ty=tree ;; 160000) _ty=commit ;; *) _ty=blob ;; esac; printf '%s %s abc123\t%s\n' "$1" "$_ty" "$2"; }
_kmt_t() { KM_TREE=$(_kmt_ent "$1" .claude/hooks/guard-core.sh; _kmt_ent "$2" REQUIRED-CHECKS.md); }   # <mode|-> <mode|->
_kmt_base() {
  _km_ch; KM_ENV_NAMES="PATH${_nl}HOME${_nl}BASH_FUNC_module%%"; KM_SSH_CMD=; KM_GIT_VERSION="git version 2.39.2"; KM_REMOTE=origin
  KM_PUSH_URLS=https://example.com/o/r.git; KM_CONFIG=; KM_REFFMT=ok; KM_HAS_REMOTE=yes; _kmt_t 100644 100644; _kmt_want=adopted
  KM_SYMREF="ref: refs/heads/main${_tab}HEAD${_nl}0123456789abcdef0123456789abcdef01234567${_tab}HEAD"
}
# _kmt_fx <cell> — sets the KM_* inputs and _kmt_want for one cell (the base fixture is `adopted`)
_kmt_fx() {
  _kmt_base
  case "$1" in
    D01) ;;
    D02a) _kmt_t 100644 -; _kmt_d ;;
    D02b) _kmt_t - 100644; _kmt_d ;;
    D02c) _kmt_t - -; _kmt_d ;;
    D03a) _kmt_t 120000 100644; _kmt_d ;;
    D03b) _kmt_t 100644 160000; _kmt_d ;;
    D03c) _kmt_t 040000 100644; _kmt_d ;;
    D03d) _kmt_t 100755 100755 ;;
    D03e) KM_TREE="$KM_TREE${_nl}$(_kmt_ent 100644 REQUIRED-CHECKS.md)"; _kmt_u tree ;;
    D03f) KM_TREE="$KM_TREE${_nl}$(_kmt_ent 100644 other.txt)"; _kmt_u tree ;;
    D04:*|D05:*) _kmt_env "${1#*:}"; _kmt_u env ;;
    D04ok:*|D05ok:*) _kmt_env "${1#*:}" ;;
    D06a) KM_GIT_VERSION="git version 2.31.1"; _kmt_u version ;;
    D06b) KM_GIT_VERSION="git version 2.32.0" ;;
    D06c) KM_GIT_VERSION="git version 2.39.3 (Apple Git-145)" ;;
    D06d) KM_GIT_VERSION="git version 1.9.0"; _kmt_u version ;;
    D06e) KM_GIT_VERSION="banana"; _kmt_u version ;;
    D06f) KM_GIT_VERSION="git version 3.0.0" ;;
    D07a) KM_PUSH_URLS=; _kmt_u url ;;
    D07b) KM_PUSH_URLS="https://a.example/r${_nl}https://b.example/r"; _kmt_u url ;;
    D07c) KM_PUSH_URLS="https://a.example/r${_tab}x"; _kmt_u url ;;
    D07d) KM_PUSH_URLS="https://a.example/r${_nl}" ;;
    D08a) _kmt_cfg local alias.x "v${_nl}remote.origin.receivepack${_nl}true" ;;
    D08b) KM_CONFIG="local${_rs}"; _kmt_u config ;;
    D08c) _kmt_cfg bogus core.x v; _kmt_u config ;;
    D08d) _kmt_cfg local remote.origin.pushurl "https://h/r$(printf '\033')x"; _kmt_u url ;;
    D09ok:*|D10ok:*) KM_PUSH_URLS=${1#*:} ;;
    D09no:*|D10no:*) KM_PUSH_URLS=${1#*:}; _kmt_u url ;;
    D11:*) _kmt_cfg "${1#*:}" remote.origin.receivepack true; _kmt_u config ;;
    D11v:*) _kmt_cfg "${1#*:}" remote.origin.vcs svn; _kmt_u config ;;
    D11ok) _kmt_cfg local remote.upstream.receivepack x ;;
    D12ok:*) _kmt_ssh "${1#*:}" ;;
    D12no:*) _kmt_ssh "${1#*:}"; _kmt_u config ;;
    D12cfg:*) _kmt_cfg local core.sshcommand "$(printf '%s' "${1#*:}" | tr , ' ')"; _kmt_u config ;;
    D13) _kmt_cfg global http.proxy http://p:3128; _kmt_cfg global credential.helper store; _kmt_cfg local remote.pushdefault origin
         _kmt_cfg local remote.origin.push refs/heads/x; _kmt_cfg global core.gitproxy x; _kmt_cfg local url.x.insteadof y; _kmt_cfg local foo.bar ;;
    D14a) KM_SYMREF="ref: refs/heads/a${_tab}HEAD${_nl}ref: refs/heads/b${_tab}HEAD"; _kmt_u fetch ;;
    D14b) KM_SYMREF="0123456789abcdef${_tab}HEAD"; _kmt_u fetch ;;
    D14c) KM_SYMREF="$KM_SYMREF${_nl}garbage"; _kmt_u fetch ;;
    D15a) KM_REFFMT=fail; _kmt_u fetch ;;
    D15b) KM_REFFMT=; _kmt_u fetch ;;
    D20a) KM_HAS_REMOTE=no; KM_PUSH_URLS=; KM_TREE=; _kmt_want=local ;;
    D20b) ;;
    D20c) KM_HAS_REMOTE=; KM_PUSH_URLS=; _kmt_u url ;;
    D20d) KM_HAS_REMOTE=no; _kmt_env GIT_DIR; _kmt_u env ;;
    *) _kmt_want="NO SUCH CELL $1" ;;
  esac
}
_kmt_expect() ( _kmt_fx "$1"; printf '%s' "$_kmt_want" )
_kmt_got() ( _kmt_fx "$1"; kit_mode_decide )
_kmt_cell() {
  _kw=$(_kmt_expect "$1"); _kg=$(_kmt_got "$1")
  if [ "$_kg" = "$_kw" ]; then _kmt_ok "$1 -> $_kw"; else _kmt_bad "$1 (want [$_kw] got [$_kg])"; fi
}
# _kmt_v <cell> <text> <want: 0 valid | 1 invalid> — the whole-capture validator
_kmt_v() {
  if kit_mode_valid_answer "$2"; then _kv=0; else _kv=1; fi
  if [ "$_kv" = "$3" ]; then _kmt_ok "$1: validator on [$2] -> $3"; else _kmt_bad "$1: validator on [$2] gave $_kv, wanted $3"; fi
}
_kmt_valcells() {
  _km_ch
  for _a in adopted "contributor definite" local own; do _kmt_v D16 "$_a" 0; done
  for _a in env version url config fetch tree deadline gh file; do _kmt_v D16 "contributor unverified $_a" 0; done
  _kmt_v D17 "contributor definately" 1; _kmt_v D17 "" 1; _kmt_v D17 "adopted " 1; _kmt_v D17 "contributor unverified" 1
  _kmt_v D18 "adopted${_nl}adopted" 1; _kmt_v D18 "adopted${_nl}" 1; _kmt_v D18 "adopted$(printf '\r')" 1
  _kmt_v D19 "contributor unverified bogus" 1; _kmt_v D19 "contributor unverified env gh" 1
}
# _kmt_mut <label> <tag> <sed-command> <cell>... — a copy of this file with the line(s) ending `# MUT-<tag>` changed; killed when a cell's answer
# differs from the fixture's, and every cell still ran to a valid verdict (a crash is not a kill)
_kmt_mut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/mut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  _mk=0
  for _mc in "$@"; do
    _mg=$(sh -c '. "$1"; _kmt_fx "$2"; kit_mode_decide' sh "$_md/kit-mode-lib.sh" "$_mc" 2>/dev/null) || :
    if ! kit_mode_valid_answer "$_mg"; then _kmt_bad "M-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0; fi
    if [ "$_mg" != "$(_kmt_expect "$_mc")" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
_kmt_mutants() {
  _kmt_mut AND-TO-OR OR 's/&&/||/' D02a D02b
  _kmt_mut SYMLINK-ADMITTED SYMLINK 's/100644|100755/100644|100755|120000/' D03a
  _kmt_mut SECOND-URL-ADMITTED 2URL 's/.*/_u=${_u%%"$_nl"*}/' D07b
  _kmt_mut LINE-PARSE LINEPARSE 's/\$_rs/$_nl/' D08a
  _kmt_mut SCHEME-ADMITTED SCHEME 's/return 1/return 0/' 'D09no:file:///srv/r.git' 'D09no:http://h/r' 'D09no:git://h/r'
  _kmt_mut HELPER-ADMITTED HELPER 's/return 1/:/' 'D09no:fd::5'
  _kmt_mut USERINFO-ADMITTED USERINFO 's/.*/:/' 'D10no:https://tok@h/r' 'D10no:https://u:p@h/r'
  _kmt_mut RECEIVEPACK-VCS-ADMITTED PUSHDIV 's/_km_u config; exit 0/:/' 'D11:local' 'D11:system' 'D11v:global'
  _kmt_mut SSH-FORM-SKIPPED SSH 's/{.*}/{ return 0; }/' 'D12no:ssh,-o,ProxyCommand=x' 'D12cfg:ssh,-o,ProxyCommand=x'
  # E12: the list is now the ALLOWED names (module ml which), so the two mutants swap their cells: emptying it refuses module, widening it lets every function through
  _kmt_mut FN-LIST-EMPTIED FNLIST 's/case ".*" in/case " " in/' 'D05ok:BASH_FUNC_module%%' 'D05ok:BASH_FUNC_ml%%' 'D05ok:BASH_FUNC_which%%'
  _kmt_mut FN-LIST-WIDENED FNLIST 's/in \*" \$1 "\*)/in *)/' 'D05:BASH_FUNC_git%%' 'D05:BASH_FUNC_foo%%' 'D05:BASH_FUNC_pwd%%'
  _kmt_mut FLOOR-SKIPPED FLOOR 's/.*/:/' D06a D06d
  _kmt_mut AMBIGUOUS-HEAD-ADMITTED HEADAMB 's/.*/:/' D14a
  _kmt_mut CHECK-REF-FORMAT-SKIPPED REFFMT 's/.*/:/' D15a
  _kmt_mut UNVERIFIED-TO-DEFINITE UNVER 's/unverified/definite/' D06a
  _kmt_mut LOCAL-WITH-A-REMOTE LOCAL 's/= no/!= no/' D20b
}
# ---- S2 cells W01-W07: a listing in, the exact config text out (each ends `rc=<n>`; a refusal prints nothing and returns 1) -------------
# _kmt_wfx <cell> — sets KM_CONFIG, KM_REMOTE, _wurl, and _wwant/_wrc (the base expectation is the url block alone)
_kmt_wfx() {
  _km_ch; KM_CONFIG=; KM_REMOTE=origin; _wurl=https://example.com/o/r.git; _wrc=0
  _wb="[remote \"origin\"]${_nl}${_tab}url = https://example.com/o/r.git${_nl}"; _wwant=$_wb
  case "$1" in
    W01) KM_REMOTE=fork
         _kmt_cfg local remote.fork.url https://fetch.example/r; _kmt_cfg local remote.fork.pushurl https://push.example/r
         _kmt_cfg local remote.fork.proxy http://p:3128; _kmt_cfg local remote.fork.proxyauthmethod basic
         _kmt_cfg local remote.origin.url https://o/r; _kmt_cfg local remote.origin.proxy http://other:1
         _kmt_cfg global url.https://x/.insteadof y; _kmt_cfg global remote.pushdefault fork; _kmt_cfg local branch.main.remote fork
         _wwant="$_wb${_tab}proxy = http://p:3128${_nl}${_tab}proxyAuthMethod = basic${_nl}" ;;
    W02) _kmt_cfg global credential.helper ''; _kmt_cfg global credential.helper store; _kmt_cfg local core.editor vi
         _kmt_cfg local credential.helper cache
         _wwant="${_wb}[credential]${_nl}${_tab}helper =${_nl}${_tab}helper = store${_nl}[core]${_nl}${_tab}editor = vi${_nl}[credential]${_nl}${_tab}helper = cache${_nl}" ;;
    W03) _kmt_cfg local include.path /x; _kmt_cfg local includeif.gitdir:/x/.path /y; _kmt_cfg local core.bare false
         _kmt_cfg local core.worktree /w; _kmt_cfg local core.repositoryformatversion 1; _kmt_cfg local extensions.objectformat sha256
         _kmt_cfg local core.fsmonitor true; _kmt_cfg local core.hookspath /h; _kmt_cfg local alias.x '!id'
         _kmt_cfg global core.sshcommand 'ssh -x'; _kmt_cfg global http.sslcainfo /etc/ca; _kmt_cfg local core.editor vi
         _wwant="${_wb}[http]${_nl}${_tab}sslcainfo = /etc/ca${_nl}[core]${_nl}${_tab}editor = vi${_nl}" ;;
    W04) _kmt_cfg local 'credential.https://h.ex"x\y.username' alice
         _wwant="$_wb"'[credential "https://h.ex\"x\\y"]'"${_nl}${_tab}username = alice${_nl}" ;;
    W05) _kmt_cfg local feature.flag; _kmt_cfg local feature.empty ''
         _wwant="${_wb}[feature]${_nl}${_tab}flag${_nl}${_tab}empty =${_nl}" ;;
    W06) _kmt_cfg local core.x "a${_nl}b${_tab}c${_bs}d\"e"
         _wwant="${_wb}[core]${_nl}${_tab}x = "'a\nb\tc\\d\"e'"${_nl}" ;;
    W06b) _kmt_cfg local core.x "a$(printf '\033')b"; _wwant=; _wrc=1 ;;
    W07) _kmt_cfg local core.x " a "; _kmt_cfg local core.y 'p#q'
         _wwant="${_wb}[core]${_nl}${_tab}x = \" a \"${_nl}${_tab}y = \"p#q\"${_nl}" ;;
    *) _wwant="NO SUCH CELL $1" ;;
  esac
}
_kmt_wcell() {
  _ww=$( _kmt_wfx "$1"; printf '%s' "$_wwant"; echo "rc=$_wrc" )
  _wg=$( _kmt_wfx "$1"; kit_mode_scratch_config "$_wurl"; echo "rc=$?" )
  if [ "$_wg" = "$_ww" ]; then _kmt_ok "$1 -> the exact scratch text"; else _kmt_bad "$1 (want [$_ww] got [$_wg])"; fi
}
# _kmt_wmut <label> <tag> <sed-command> <cell>... — the writer's mutant runner: killed when a cell's output differs and every cell still ran to an `rc=` verdict
_kmt_wmut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/wmut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  _mk=0
  for _mc in "$@"; do
    _mg=$(sh -c '. "$1"; _kmt_wfx "$2"; kit_mode_scratch_config "$_wurl"; echo "rc=$?"' sh "$_md/kit-mode-lib.sh" "$_mc" 2>/dev/null) || :
    case "$_mg" in *rc=[01]) ;; *) _kmt_bad "M-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0 ;; esac
    _mw=$( _kmt_wfx "$_mc"; printf '%s' "$_wwant"; echo "rc=$_wrc" )
    if [ "$_mg" != "$_mw" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
_kmt_wmutants() {
  _kmt_wmut URL-STAR-COPIED SCURL 's/url\.\*|//' W01
  _kmt_wmut INCLUDE-COPIED SCINCL 's/return 0/return 1/' W03
  _kmt_wmut QUOTING-DROPPED SCQUOTE 's/\$_bs//' W04 W06
  _kmt_wmut VALUELESS-COLLAPSED SCVLESS 's/= 0/= 9/' W05
  _kmt_wmut PROXY-NOT-COPIED SCPROXY 's/_p=1/_p=0/g' W01
}
# ---- S3a copy cells K01-K11: the I/O shell against local git fixtures --------------------------------------------------------------------
# The real library refuses path URLs, so every K cell runs a COPY of it whose scheme check is relaxed by a sed at the line tagged MUT-PATHURL-FIXTURE.
# That copy is FIXTURE-ONLY. Each fixture lives in its own dir under the selftest's mktemp dir, with a fixture GIT_CONFIG_GLOBAL and no ambient identity.
_kmt_kg() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
# _kmt_kbare <dir> <y|n> [format] — a bare remote on branch main: y holds both markers, n lacks REQUIRED-CHECKS.md
_kmt_kbare() {
  _kb=$1; _kf0=${3:-sha1}
  _kmt_kg init -q --bare --object-format="$_kf0" "$_kb" && _kmt_kg init -q --object-format="$_kf0" "$_kb.w" || return 1
  mkdir -p "$_kb.w/.claude/hooks" && echo g > "$_kb.w/.claude/hooks/guard-core.sh" || return 1
  if [ "$2" = y ]; then echo r > "$_kb.w/REQUIRED-CHECKS.md"; else echo x > "$_kb.w/other.md"; fi
  _kmt_kg -C "$_kb.w" add -A && _kmt_kg -C "$_kb.w" commit -q -m m && _kmt_kg -C "$_kb.w" push -q "$_kb" HEAD:refs/heads/main || return 1
  _kmt_kg -C "$_kb" config uploadpack.allowFilter true
}
_kmt_kclone() { _kmt_kg init -q --object-format="${3:-sha1}" "$1" && _kmt_kg -C "$1" remote add origin "$2"; }
# _kmt_ksetup <cell> — in the caller's subshell: builds the fixture, exports the cell's environment, sets _kc (clone) _kr (write remote) _kx (extra env) _kw (want)
_kmt_ksetup() {
  _kd=$_kmt_tmp/k-$_kmt_kn; mkdir -p "$_kd/t" "$_kd/m" "$_kd/np" || return 1
  _kd=$(cd "$_kd" && pwd -P) || return 1; _kc=$_kd/c; _kr=origin; _kx=; _kdrv=; : > "$_kd/global"
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH GIT_SSH_COMMAND GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_INDEX_FILE GIT_TRACE GIT_CEILING_DIRECTORIES BOARD_CLAIM_REMOTE
  GIT_CONFIG_GLOBAL=$_kd/global; GIT_CONFIG_NOSYSTEM=1; TMPDIR=$_kd/t; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM TMPDIR
  _kok="pass|adopted|left=0"; _kdf="pass|contributor definite|left=0"; _kw=$_kok
  _kmt_kbare "$_kd/y.git" y && _kmt_kbare "$_kd/n.git" n || return 1
  case "$1" in
    K01a) _kmt_kclone "$_kc" "$_kd/y.git" ;;
    K01b) _kmt_kclone "$_kc" "$_kd/n.git"; _kw=$_kdf ;;
    K02) _kmt_kg init -q "$_kc"; _kw="pass|local|left=0" ;;
    K02b) _kmt_kg init -q "$_kc"; _kmt_kg -C "$_kc" config "url.$_kd/y.git.insteadOf" origin; _kw="pass|local|left=0" ;;   # no git remote entry, an insteadOf alias of origin: local (errata E8), decided before get-url
    K03:BASH_FUNC*) _kmt_kclone "$_kc" "$_kd/y.git"; _kx="${1#K03:}=() { :; }"; _kw="contributor unverified env|-|left=0" ;;
    K03:*) _kmt_kclone "$_kc" "$_kd/y.git"; _kx="${1#K03:}=/nonexistent"; _kw="contributor unverified env|-|left=0" ;;
    K04) _kmt_kclone "$_kc" "$_kd/y.git"; printf '[remote "origin"]\n\treceivepack = x\n' > "$_kd/fake"; _kx=GIT_CONFIG=$_kd/fake ;;
    K05) _kmt_kclone "$_kc" "$_kd/y.git"; _kmt_kg -C "$_kc" config remote.origin.pushurl "$_kd/n.git"; _kw=$_kdf ;;
    K05b) _kmt_kclone "$_kc" "$_kd/y.git"; _kmt_kg -C "$_kc" remote add fork "$_kd/n.git"; _kmt_kg -C "$_kc" config branch.main.remote origin; _kr=fork; _kw=$_kdf ;;
    K06) _kmt_kclone "$_kc" "$_kd/y.git"; printf '[remote "origin"]\n\tpushurl = %s\n' "$_kd/n.git" > "$_kd/inc"
         printf '[includeIf "gitdir:%s/"]\n\tpath = %s\n' "$_kc" "$_kd/inc" > "$_kd/global"; _kw=$_kdf ;;
    K07) _kmt_kbare "$_kd/m/r.git" y && _kmt_kbare "$_kd/np/r.git" n && _kmt_kclone "$_kc" pre/r.git || return 1
         _kmt_kg -C "$_kc" config "url.$_kd/m/.insteadOf" pre/; _kmt_kg -C "$_kc" config "url.$_kd/np/.pushInsteadOf" pre/; _kw=$_kdf ;;
    K08) _kmt_kclone "$_kc" "$_kd/y.git"; GIT_TRACE=$_kd/trace; export GIT_TRACE; _kw="$_kok|trace=1" ;;
    K09) _kmt_kclone "$_kc" "$_kd/y.git"; mkdir "$_kc/tdir"; TMPDIR=$_kc/tdir; _kw="contributor unverified env|-|left=0" ;;
    K11) _kmt_kbare "$_kd/s.git" y sha256 && _kmt_kclone "$_kc" "$_kd/s.git" sha256 || return 1 ;;
    K10|K10n) _kmt_kclone "$_kc" ssh://fixture.invalid/r.git; mkdir "$_kd/bin"; _ks=4$$   # a fake ssh that hangs: the hanging remote
         printf '#!/bin/sh\nsleep %s\n' "$_ks" > "$_kd/bin/ssh"; chmod +x "$_kd/bin/ssh"; printf '%s' "$_ks" > "$_kd/slp"
         PATH=$_kd/bin:$PATH; export PATH; _kdrv=_kmt_drv_k10; _kw="pass|contributor unverified deadline|left=0|alive=0" ;;
    K12) _kmt_kclone "$_kc" ssh://fixture.invalid/r.git; mkdir "$_kd/bin"; : > "$_kd/sshrec"
         _kmt_kg -C "$_kc" config core.sshCommand "ssh -F /dev/null"; printf '[core]\n\tsshCommand = ssh -o IdentitiesOnly=yes\n' > "$_kd/global"
         printf '%s\n' '#!/bin/sh' 'n=$#; i=0; o=' 'for a in "$@"; do i=$((i+1)); if [ "$i" -lt "$n" ]; then o="$o [$a]"; fi; done' "echo \"\$o\" >> \"$_kd/sshrec\"" 'exit 1' > "$_kd/bin/ssh"
         chmod +x "$_kd/bin/ssh"; PATH=$_kd/bin:$PATH; export PATH; _kdrv=_kmt_drv_k12; _kw="pass|-|left=0|argv=same" ;;
    K13) _kmt_kclone "$_kc" https://example.test/o/r.git; _kdrv=_kmt_drv_k13; _kw="pass|-|left=0|norewrite=ok" ;;
    K13f) _kmt_kclone "$_kc" https://example.test/o/r.git; _kdrv=_kmt_drv_k13; _kw="pass|-|left=0|norewrite=fail" ;;
    K13p) _kmt_kclone "$_kc" https://example.test/o/r.git; _kdrv=_kmt_drv_k13; _kw="pass|-|left=0|norewrite=fail" ;;
    K14) _kmt_kclone "$_kc" "$_kd/y.git"; _kdrv=_kmt_drv_k14; _kw="pass|adopted|left=0|recheck=0,1,1" ;;
    K15a) _kmt_kclone "$_kc" "$_kd/y.git"; _kw="pass|contributor definite|left=0" ;;
    K15b) _kmt_kclone "$_kc" "$_kd/n.git"; _kw="pass|adopted|left=0" ;;
    K17) _kmt_kclone "$_kc" "$_kd/y.git"; mkdir "$_kd/bin"   # a refused rm (the guard shim's text on both streams, rc 1): the answer and status are unchanged, the scratch dir leaks (left=1)
         printf '%s\n' '#!/bin/sh' 'echo "13: recursive rm is irreversible - human-gated"' 'echo "13: recursive rm is irreversible - human-gated" >&2' 'exit 1' > "$_kd/bin/rm"; chmod +x "$_kd/bin/rm"
         PATH=$_kd/bin:$PATH; export PATH; _kdrv=_kmt_drv_k17; _kw="pass|adopted|left=1|noise=0,rc=0" ;;
    K16) _kmt_kclone "$_kc" "$_kd/y.git"; _kmt_kg -C "$_kc" config commit.gpgsign true; _kmt_kg -C "$_kc" config gpg.program /nonexistent/gpg
         _kdrv=_kmt_drv_k16; _kw="pass|-|left=0|gpg=none,unsigned" ;;
    F*) _kmt_fsetup "$1" || return 1 ;;
    *) _kw="NO SUCH CELL $1" ;;
  esac
}
# _kmt_kres <lib> <cell> — prints the got line, then the want line. The driver is what a verb does: step 0 first, then kit_mode only when step 0 passed.
_kmt_kres() (
  _kmt_ksetup "$2" || { echo "fixture failed"; echo "-"; exit 0; }
  _kx=${_kx:-KM_NOOP=1}
  if [ -n "$_kdrv" ]; then   # a driver function runs with no tty (setsid -w when there is one, stdin from /dev/null always); it may leave extra facts in $KD/extra
    _kns=; if command -v setsid > /dev/null 2>&1 && setsid -w true > /dev/null 2>&1; then _kns="setsid -w"; fi
    _kg=$(env "$_kx" "KD=$_kd" $_kns sh -c 'KM_LIB=$1; . "$1"; "$2" "$3" "$4"' sh "$1" "$_kdrv" "$_kc" "$_kr" < /dev/null 2>/dev/null)
  else
    _kg=$(env "$_kx" sh -c 'KM_LIB=$1; . "$1"; a=$(kit_mode_step0); if [ $? -eq 0 ]; then a=pass; b=$(kit_mode "$2" "$3"); else b=-; fi; printf "%s|%s" "$a" "$b"' sh "$1" "$_kc" "$_kr" 2>/dev/null)
  fi
  _kl=0; if [ -n "$(ls -A "$TMPDIR" 2>/dev/null)" ]; then _kl=1; fi
  _kt=; if [ -n "${GIT_TRACE-}" ]; then _kt=0; if grep -q ls-remote "$GIT_TRACE" 2>/dev/null; then _kt=1; fi; _kt="|trace=$_kt"; fi
  if [ -f "$_kd/extra" ]; then _kt="$_kt|$(cat "$_kd/extra")"; fi
  printf '%s|left=%s%s\n%s\n' "$_kg" "$_kl" "$_kt" "$_kw"
)
_kmt_kcell() {   # <cell> [lib copy]
  _kmt_kn=$((_kmt_kn+1)); _kr=$(_kmt_kres "${2:-$_kmt_klib}" "$1")
  _kg=${_kr%%"$_nl"*}; _kw=${_kr#*"$_nl"}
  if [ "$_kg" = "$_kw" ]; then _kmt_ok "$1 -> $_kw"; else _kmt_bad "$1 (want [$_kw] got [$_kg])"; fi
}
# _kmt_kmut <label> <tag> <sed-command> <cell>... — the copy-cell mutant runner: killed when a cell's result differs from its want and the answer is still valid
_kmt_kmut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/kmut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/m.sh"
  if cmp -s "$_kmt_self" "$_md/m.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  sed -e '/# MUT-PATHURL-FIXTURE$/s/.*/return 0   # fixture only/' -e "${_kmt_kxs:-s/x/x/}" "$_md/m.sh" > "$_md/kit-mode-lib.sh"   # _kmt_kxs: copy-only seds a group of mutants shares
  _mk=0
  for _mc in "$@"; do
    _kmt_kn=$((_kmt_kn+1)); _mr=$(_kmt_kres "$_md/kit-mode-lib.sh" "$_mc")
    _mg=${_mr%%"$_nl"*}; _mw=${_mr#*"$_nl"}
    _mx=${_mg#*"|"}; _mx=${_mx%%"|"*}
    case "$_mg" in *"|"*"|left="*) ;; *) _kmt_bad "M-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0 ;; esac
    if [ "$_mx" != - ] && [ "$_mx" != pass ] && ! kit_mode_valid_answer "$_mx"; then _kmt_bad "M-$_ml: the mutant gave no valid answer on $_mc"; return 0; fi
    if [ "$_mg" != "$_mw" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
_kmt_kmutants() {
  _kmt_kmut STEP0-REMOVED STEP0 's/.*/:/' K03:GIT_DIR K03:GIT_SSH
  _kmt_kmut GIT_CONFIG-NOT-NEUTRALISED NEUTRAL 's/unset GIT_CONFIG;/:;/' K04
  _kmt_kmut FETCH-URL-PROBED GETURL 's/ --push//' K05 K07
  _kmt_kmut UPSTREAM-PROBED UPSTREAM 's#KM_REMOTE=\${2-}#KM_REMOTE=$(git -C "${1-}" config branch.main.remote)#' K05b
  _kmt_kmut ENV-I ENVI 's#/bin/sh#env -i /bin/sh#' K08
  _kmt_kmut SCRATCH-NOT-REMOVED SCRATCHRM 's/rm -rf/:/' K01a
  _kmt_kmut RMQUIET SCRATCHRM 's# >/dev/null 2>&1 || :;#;#' K17   # MUT-RMQUIET: the trap's rm is loud again (its redirect dropped)
  _kmt_kmut TMPDIR-CHECK-REMOVED TMPCHK 's/.*/false/' K09
}
# ---- S3b copy cells K10-K16: drivers run in a child sh that sourced the copy; each leaves its facts in $KD/extra and prints `pass|<answer or ->` ----------
_kmt_drv_s0() { kit_mode_step0 > /dev/null || { printf 's0|-'; return 1; }; }
# K10: a hanging remote (a fake ssh that sleeps) under a budget shortened in the copy: the answer, and no probe process or descendant left (pgrep on two unique markers)
_kmt_drv_k10() {
  _kmt_drv_s0 || return 0
  _ps=$(cat "$KD/slp"); _a=$(kit_mode "$1" "$2"); _al=0
  if ! command -v pgrep > /dev/null 2>&1; then _al=nopgrep; else
    _w=0
    while [ "$_w" -lt 30 ]; do
      if [ -z "$(pgrep -f "sleep $_ps" 2>/dev/null)$(pgrep -f "$KD/bin/ssh" 2>/dev/null)" ]; then break; fi
      _w=$((_w+1)); sleep 0.1 2>/dev/null || sleep 1
    done
    if [ -n "$(pgrep -f "sleep $_ps" 2>/dev/null)$(pgrep -f "$KD/bin/ssh" 2>/dev/null)" ]; then _al=1; fi
  fi
  pkill -f "sleep $_ps" 2>/dev/null; pkill -f "$KD/bin/ssh" 2>/dev/null
  echo "alive=$_al" > "$KD/extra"; printf 'pass|%s' "$_a"
}
# K12: the ssh shim recorded every ssh argv (all but the remote command); the probe's and a kit_mode_git push's must be identical (git's -o SendEnv=GIT_PROTOCOL pair is dropped: only v2 asks for it)
_kmt_drv_k12() {
  _kmt_drv_s0 || return 0
  kit_mode "$1" "$2" > /dev/null; kit_mode_load "$1" "$2" || { printf 'load|-'; return 0; }
  _td=$KD/td; if ! { git init -q "$_td" && kit_mode_prep "$_td"; }; then printf 'prep|-'; return 0; fi
  kit_mode_git "$_td" push ssh://fixture.invalid/r.git :refs/heads/x > /dev/null 2>&1
  _nr=$(sed 's/ \[-o\] \[SendEnv=GIT_PROTOCOL\]//' "$KD/sshrec"); _l1=$(printf '%s\n' "$_nr" | sed -n 1p); _l2=$(printf '%s\n' "$_nr" | sed -n 2p); _ar='diff'
  case "$_l1" in *"[-F]"*) if [ -n "$_l2" ] && [ "$_l1" = "$_l2" ]; then _ar=same; fi ;; esac
  echo "argv=$_ar" > "$KD/extra"; printf 'pass|-'
}
# K13: the no-rewrite helper on a clean prep passes; the faulted copy (a url.<x>.insteadOf written by the prep) makes it fail
_kmt_drv_k13() {
  _kmt_drv_s0 || return 0
  kit_mode_load "$1" "$2" || { printf 'load|-'; return 0; }
  _td=$KD/td; if ! { git init -q "$_td" && kit_mode_prep "$_td"; }; then printf 'prep|-'; return 0; fi
  _nr=fail; if kit_mode_norewrite "$_td" "${KM_PUSH_URLS%"$_nl"}"; then _nr=ok; fi
  echo "norewrite=$_nr" > "$KD/extra"; printf 'pass|-'
}
# K14: recheck passes unchanged; fails after origin's push URL changes; fails after remote.origin.receivepack is added
_kmt_drv_k14() {
  _kmt_drv_s0 || return 0
  _a=$(kit_mode "$1" "$2"); kit_mode_load "$1" "$2" || { printf 'load|-'; return 0; }; _u=${KM_PUSH_URLS%"$_nl"}
  kit_mode_recheck "$1" "$2" "$_u" "$_a"; _r1=$?
  git -C "$1" config remote.origin.pushurl "$KD/n.git"; kit_mode_recheck "$1" "$2" "$_u" "$_a"; _r2=$?
  git -C "$1" config --unset remote.origin.pushurl; git -C "$1" config remote.origin.receivepack x; kit_mode_recheck "$1" "$2" "$_u" "$_a"; _r3=$?
  echo "recheck=$_r1,$_r2,$_r3" > "$KD/extra"; printf 'pass|%s' "$_a"
}
# K16: a prep from a clone with commit.gpgsign true and gpg.program leaves neither key; a bc_iso_dir-like commit.gpgsign false written after it gives an unsigned commit-tree
_kmt_drv_k16() {
  _kmt_drv_s0 || return 0
  kit_mode_load "$1" "$2" || { printf 'load|-'; return 0; }
  _td=$KD/td; if ! { git init -q "$_td" && kit_mode_prep "$_td"; }; then printf 'prep|-'; return 0; fi
  _gk=none; if [ -n "$(kit_mode_git "$_td" config --get-regexp '^(commit\.gpgsign|gpg\.)' 2>/dev/null)" ]; then _gk=present; fi
  kit_mode_git "$_td" config commit.gpgsign false
  _tr=$(kit_mode_git "$_td" hash-object -t tree -w --stdin < /dev/null); _cm=$(kit_mode_git "$_td" -c user.name=t -c user.email=t@t commit-tree -m m "$_tr")
  _sg=unsigned; if kit_mode_git "$_td" cat-file -p "$_cm" 2>/dev/null | grep -q '^gpgsig'; then _sg=signed; fi
  echo "gpg=$_gk,$_sg" > "$KD/extra"; printf 'pass|-'
}
# K17: kit_mode with a fake rm first on PATH that prints the guard's block text on BOTH streams and exits 1. Both streams are captured together: the capture must be exactly
# the answer line (noise=0) and the status must stay the answer's (rc=0 for adopted). The refused rm leaks the scratch dir, so left=1 is the wanted value for this cell.
_kmt_drv_k17() {
  _kmt_drv_s0 || return 0
  _km_ch; _a=$(kit_mode "$1" "$2" 2>&1; printf '\nrc=%s' "$?")
  _rc=${_a##*"$_nl"rc=}; _a=${_a%"$_nl"rc=*}; _nz=0
  # the capture is the answer line plus its own one newline; strip exactly that one, so anything else (a blank line, a second line) stays and fails the validator
  case "$_a" in *"$_nl") _a=${_a%"$_nl"} ;; *) _nz=1 ;; esac
  if ! kit_mode_valid_answer "$_a"; then _nz=1; _a=$(printf '%s\n' "$_a" | sed -n 1p); fi
  echo "noise=$_nz,rc=$_rc" > "$KD/extra"; printf 'pass|%s' "$_a"
}
# _kmt_kcopy <name> <sed script> — a lib copy (named kit-mode-lib.sh in its own dir: the probe is run by that name) of the fixture copy, with the copy-only sed; sets _kcp
_kmt_kcopy() {
  _kcp=$_kmt_tmp/$1/kit-mode-lib.sh; mkdir -p "$_kmt_tmp/$1"; sed "$2" "$_kmt_klib" > "$_kcp"
  if cmp -s "$_kmt_klib" "$_kcp"; then _kmt_bad "K00:$1: the copy-only sed did not apply"; else _kmt_ok "K00:$1: the copy differs from the fixture copy"; fi
}
_kmt_kmutants2() {
  _kmt_kxs=$_kmt_xb
  _kmt_kmut DEADLINE-FAIL-OPEN DLFAIL 's/contributor unverified deadline/adopted/' K10
  _kmt_kxs=$_kmt_xb$_nl$_kmt_xs
  _kmt_kmut PGID-ON-NON-LEADER PGID 's/"\$_kg" = "\$_kk"/1 = 1/' K10n
  _kmt_kmut CHILDREN-ONLY CHILDREN 's/_fr=\$_nx/_fr=/' K10n
  _kmt_kxs=
  _kmt_kmut PUSH-WITHOUT-KIT-MODE-GIT KMGIT 's/.*/:/' K12
  _kmt_kmut RECHECK-REMOVED RECHECK 's/.*/return 0/' K14
  _kmt_kmut GPG-NOT-DROPPED GPG 's/ = 1 / = 9 /' K16
  _kmt_kxs=$_kmt_xf
  _kmt_kmut NOREWRITE-SKIPPED NOREWRITE 's/return 1/return 0/' K13f
  _kmt_kxs=$_kmt_xp
  _kmt_kmut PUSHINSTEADOF-DROPPED PUSHINSTEADOF 's/return 1/return 0/' K13p
  _kmt_kxs=
}
_kmt_kcells() {
  _km_ch; _kmt_kn=0; _kmt_klib=$_kmt_tmp/klib/kit-mode-lib.sh; mkdir -p "$_kmt_tmp/klib"
  # the fixture copy also gets a 60 s budget: these cells judge answers, not time, and a loaded CI runner hit the shipped deadline (K06, F01). The shipped KM_BUDGET stays pinned by BUD00/BUD01, and 60 stays above it (the cap is KM_BUDGET_CAP).
  sed -e '/# MUT-PATHURL-FIXTURE$/s/.*/return 0   # fixture only: a path URL is never admitted in the real library/' -e '/# KM-BUDGET$/s/=[0-9][0-9]* /=60 /' "$_kmt_self" > "$_kmt_klib"
  if cmp -s "$_kmt_self" "$_kmt_klib"; then _kmt_bad "K00: the fixture-only URL relaxation did not apply"; else _kmt_ok "K00: the fixture copy differs from the real library"; fi
  if grep -q '^KM_BUDGET=60 .*# KM-BUDGET$' "$_kmt_klib"; then _kmt_ok "K00b: the fixture copy carries the 60 s budget"; else _kmt_bad "K00b: the fixture budget sed did not apply (the copy keeps the shipped budget)"; fi
  _kv=$(env 'BASH_FUNC_x%%=() { :; }' sh -c 'env' 2>/dev/null | grep -c '^BASH_FUNC_x%%=')
  for _i in K01a K01b K02 K02b K03:GIT_DIR K03:GIT_WORK_TREE K03:GIT_COMMON_DIR K03:GIT_EXEC_PATH K03:GIT_SSH K04 K05 K05b K06 K07 K08 K09 K11; do _kmt_kcell "$_i"; done
  if [ "$_kv" = 1 ]; then _kmt_kcell 'K03:BASH_FUNC_git%%'; else _kmt_ok "K03:BASH_FUNC_git%%: skipped, this sh drops variable names that are not identifiers (it cannot see the function)"; fi
  _kmt_kmutants
  _kmt_xb='/# KM-BUDGET$/s/=[0-9][0-9]* /=2 /'; _kmt_xs='/# KM-SETM$/s/.*/:/'   # copy-only seds: the 2 s budget, and no job control (so the probe leads no group)
  _kmt_xf='/# KM-PREPFAULT$/s#.*#git -C "$_pdir" config "url.https://rewritten.invalid/.insteadOf" "https://example.test/"#'
  _kmt_kcopy klib-a "$_kmt_xb"; _kla=$_kcp
  _kmt_kcopy klib-n "$_kmt_xb
$_kmt_xs"; _kln=$_kcp
  _kmt_xp='/# KM-PREPFAULT$/s#.*#git -C "$_pdir" config "url.https://pushrewritten.invalid/.pushInsteadOf" "https://example.test/"#'   # copy-only sed: the prep writes a pushInsteadOf rewrite (E10)
  _kmt_kcopy klib-f "$_kmt_xf"; _klf2=$_kcp
  _kmt_kcopy klib-p "$_kmt_xp"; _klp=$_kcp
  mkdir -p "$_kmt_tmp/stub-d" "$_kmt_tmp/stub-a"; _kld=$_kmt_tmp/stub-d/kit-mode-lib.sh; _kla2=$_kmt_tmp/stub-a/kit-mode-lib.sh
  kit_mode_stub_lib "$_kmt_klib" "$_kld" contributor-definite; kit_mode_stub_lib "$_kmt_klib" "$_kla2" adopted
  for _i in "$_kld" "$_kla2"; do
    if cmp -s "$_kmt_klib" "$_i"; then _kmt_bad "K15: the stub copy $_i equals the original"; else _kmt_ok "K15: the stub copy differs from the original"; fi
  done
  if kit_mode_stub_lib "$_kmt_klib" "$_kmt_tmp/stub-x" bogus; then _kmt_bad "K15: the stub writer took an unknown answer"; else _kmt_ok "K15: the stub writer refuses an unknown answer"; fi
  _kmt_kcell K10 "$_kla"; _kmt_kcell K10n "$_kln"; _kmt_kcell K12; _kmt_kcell K13; _kmt_kcell K13f "$_klf2"; _kmt_kcell K13p "$_klp"; _kmt_kcell K14
  _kmt_kcell K15a "$_kld"; _kmt_kcell K15b "$_kla2"; _kmt_kcell K16; _kmt_kcell K17
  _kmt_kmutants2
}
# ---- S4 copy cells F01-F16: kit_mode_file against local git fixtures. _kc is the PATH being judged; the driver reads its extras from $KD ----------
_kmt_fcc() { _kmt_kclone "$1" "$_kd/n.git"; }   # a contributor clone: its origin lacks a marker
_kmt_fca() { _kmt_kclone "$1" "$_kd/y.git"; }   # an adopted clone
_kmt_fkit() { mkdir -p "$1/scripts" && printf '# Engineering Principles & Definition of Done\n' > "$1/CLAUDE.md" && : > "$1/scripts/verb.sh"; }
_kmt_fks() { printf '%s' "$1" > "$_kd/kitscript"; }   # the script the driver passes to kit_mode_kit_root
# _kmt_fshim <rec|boundary|other> — a PATH shim named git in $_kd/bin (the real git's path is baked in)
_kmt_fshim() {
  _rg=$(command -v git); mkdir -p "$_kd/bin"
  case "$1" in
    rec) _fb='case " $* " in *" rev-parse "*) printf "%s|%s|%s\n" "${GIT_DISCOVERY_ACROSS_FILESYSTEM-unset}" "${LC_ALL-unset}" "${GIT_CEILING_DIRECTORIES-unset}" >> "$KD/gitrec" ;; esac' ;;
    boundary) _fb='case " $* " in *" rev-parse --absolute-git-dir "*) echo "fatal: not a git repository (or any parent up to mount point /)" >&2; echo "Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set)." >&2; exit 128 ;; esac' ;;
    other) _fb='case " $* " in *" rev-parse --absolute-git-dir "*) echo "fatal: detected dubious ownership in repository" >&2; exit 128 ;; esac' ;;
  esac
  printf '%s\n' '#!/bin/sh' "$_fb" "exec \"$_rg\" \"\$@\"" > "$_kd/bin/git"; chmod +x "$_kd/bin/git"
}
_kmt_fsetup() {
  _kdrv=_kmt_drv_f; _kfd="pass|contributor definite|left=0"; _kfo="pass|own|left=0"; _kfl="pass|local|left=0"; _kfu="pass|contributor unverified file|left=0"
  case "$1" in
    F01) _kmt_fcc "$_kd/cc" && ln -s "$_kd/cc/newdir/x.md" "$_kd/lnk" && _kc=$_kd/lnk && _kw=$_kfd ;;
    F02) _kmt_fcc "$_kd/cc" && echo x > "$_kd/cc/real.txt" && ln -s "$_kd/cc/real.txt" "$_kd/lnk2" && _kc=$_kd/lnk2 && _kw=$_kfd ;;
    F03) _kmt_fcc "$_kd/cc" && mkdir -p "$_kd/cc/sub" && _kc=$_kd/cc/sub/x && _kx=GIT_CEILING_DIRECTORIES=$_kd/cc && _kw=$_kfd ;;
    F04) _kmt_fca "$_kd/ca" && _kc=$_kd/ca/.git/xfile && _kw=$_kok ;;
    F05) _kmt_fcc "$_kd/cc" && _kc=$_kd/cc/.git/xfile && _kw=$_kfd ;;
    F06) mkdir "$_kd/ur" && chmod 000 "$_kd/ur" && _kc=$_kd/ur/x && if ls "$_kd/ur" > /dev/null 2>&1; then _kw=$_kfl; else _kw=$_kfu; fi ;;   # root can read it: then the path is in no repo
    F07) mkdir -p "$_kd/plain" && _kmt_fshim rec && _kc=$_kd/plain/x && GIT_DISCOVERY_ACROSS_FILESYSTEM=0 && GIT_CEILING_DIRECTORIES=$_kd/plain && export GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_CEILING_DIRECTORIES \
           && PATH=$_kd/bin:$PATH && export PATH && _kw="$_kfl|rec=1|C|unset," ;;
    F08a) mkdir -p "$_kd/plain" && _kmt_fshim boundary && PATH=$_kd/bin:$PATH && export PATH && _kc=$_kd/plain/x && _kw=$_kfu ;;
    F08b) mkdir -p "$_kd/plain" && _kmt_fshim other && PATH=$_kd/bin:$PATH && export PATH && _kc=$_kd/plain/x && _kw=$_kfu ;;
    F09a) _kmt_fkit "$_kd/kit" && mkdir -p "$_kd/kit/work" && _kmt_fcc "$_kd/kit/work/cc2" && _kmt_fks "$_kd/kit/scripts/verb.sh" && _kc=$_kd/kit/work/cc2/x.md && _kw=$_kfd ;;
    F09b) _kmt_fkit "$_kd/kit" && _kmt_fcc "$_kd/kit-work" && _kmt_fks "$_kd/kit/scripts/verb.sh" && _kc=$_kd/kit-work/x.md && _kw=$_kfd ;;
    F09c) _kmt_fkit "$_kd/kit" && mkdir "$_kd/kit-work" && _kmt_fks "$_kd/kit/scripts/verb.sh" && _kc=$_kd/kit-work/x.md && _kw=$_kfl ;;
    F10) _kmt_fcc "$_kd/cc" && mkdir -p "$_kd/cc/scripts" && : > "$_kd/cc/scripts/verb.sh" && _kmt_fks "$_kd/cc/scripts/verb.sh" && _kc=$_kd/cc/x.md && _kw=$_kfd ;;
    F11) _kmt_fcc "$_kd/cc" && _kmt_fkit "$_kd/cc/tools/kit" && _kmt_fks "$_kd/cc/tools/kit/scripts/verb.sh" && _kc=$_kd/cc/tools/kit/x.md && _kw=$_kfd ;;
    F12a) mkdir -p "$_kd/inc/scripts" && : > "$_kd/inc/ENGINEERING-PRINCIPLES.md" && : > "$_kd/inc/scripts/verb.sh" && _kmt_fks "$_kd/inc/scripts/verb.sh" && _kc=$_kd/inc/postmortems/INC-1.md && _kw=$_kfo ;;
    F12b) _kmt_fkit "$_kd/exp" && _kmt_fcc "$_kd/cc" && _kmt_fks "$_kd/exp/scripts/verb.sh" && _kc=$_kd/exp/postmortems/INC-1.md && _kw=$_kfo ;;
    F12c) _kmt_fkit "$_kd/dev" && _kmt_kclone "$_kd/dev" "$_kd/nope.git" && _kmt_fks "$_kd/dev/scripts/verb.sh" && _kc=$_kd/dev/postmortems/x.md && _kw=$_kfo ;;
    F12d) _kmt_fkit "$_kd/dev" && _kmt_kclone "$_kd/dev" "$_kd/nope.git" && _kmt_fks "$_kd/dev/scripts/verb.sh" && _kc=$_kd/dev/.git/hello && _kw=$_kfo ;;
    F13) _kmt_kclone "$_kd/cr" "$_kd/nope.git" && mkdir -p "$_kd/cr/.kit-run" "$_kd/cr/.git/info" && printf '.kit-run/\n' >> "$_kd/cr/.git/info/exclude" && _kc=$_kd/cr/.kit-run/session.id && _kw=$_kfo ;;
    F14) _kmt_fcc "$_kd/cc" && mkdir -p "$_kd/cc/.kit-run" && _kc=$_kd/cc/.kit-run/session.id && _kw=$_kfd ;;
    F15) _kmt_fcc "$_kd/cc" && mkdir -p "$_kd/cc/kr-real" "$_kd/cc/.git/info" && ln -s kr-real "$_kd/cc/.kit-run" && printf 'kr-real/\n' >> "$_kd/cc/.git/info/exclude" \
           && _kc=$_kd/cc/.kit-run/session.id && _kw=$_kfd ;;
    F16) _kmt_fkit "$_kd/kit" && mkdir "$_kd/else" && _kmt_fks "$_kd/kit/scripts/verb.sh" && printf '%s' "$_kd/else" > "$_kd/cwd" && _kc=$_kd/kit/x.md && _kw=$_kfo ;;
    *) _kw="NO SUCH CELL $1" ;;
  esac
}
# the F driver: step 0, then the verb's start (kit root captured before any cd), then kit_mode_file; extras into $KD/extra
_kmt_drv_f() {
  kit_mode_step0 > /dev/null || { printf 's0|-'; return 0; }
  if [ -f "$KD/kitscript" ]; then kit_mode_kit_root "$(cat "$KD/kitscript")"; fi
  if [ -f "$KD/cwd" ]; then cd "$(cat "$KD/cwd")" || return 0; fi
  _a=$(kit_mode_file "$1")
  if [ -f "$KD/gitrec" ]; then echo "rec=$(sort -u "$KD/gitrec" | tr '\n' ,)" > "$KD/extra"; fi
  if [ -d "$KD/ur" ]; then chmod 755 "$KD/ur"; fi
  printf 'pass|%s' "$_a"
}
_kmt_fmutants() {
  _kmt_kmut NO-LINK-RESOLVE RPLINK 's#.*#if false; then#' F01 F02
  _kmt_kmut NO-ANCESTOR-WALK ANCWALK 's#.*#_ra=${_ra%/*}#' F01
  _kmt_kmut CEILING-NOT-UNSET CEIL 's/.*/:/' F03
  _kmt_kmut NO-ACROSS-FILESYSTEM ACROSSFS 's/.*/:/' F07
  _kmt_kmut DISCOVERY-FAILURE-NO-REPO DISCFAIL 's/return 1/_dk=none; return 0/' F06 F08b
  _kmt_kmut BOUNDARY-NO-REPO BOUNDARY 's/return 1/:/' F08a
  _kmt_kmut GITDIR-BRANCH-REMOVED GITDIR 's/_dk=gitdir/_dk=none/' F04 F05
  _kmt_kmut OWN-BY-STRING-PREFIX OWNPFX 's#.*#case "$1" in "$_ok"*) ;; *) return 1 ;; esac#' F09c
  _kmt_kmut OWN-WITHOUT-SAME-TOPLEVEL OWNSAME 's/.*/:/' F09a
  _kmt_kmut OWN-WITHOUT-MARKER OWNMARK 's/.*/:/' F10
  _kmt_kmut KIT-ROOT-TOPLEVEL-NOT-REQUIRED OWNKIT 's/.*/:/' F11
  _kmt_kmut KIT-ROOT-AFTER-CD KITROOTCD 's#.*#kit_mode_kit_root "$0"; _ok=$KM_KIT_ROOT#' F16
  _kmt_kmut KITRUN-WITHOUT-CHECK-IGNORE KRIGN 's/.*/:/' F14
  _kmt_kmut KITRUN-WITHOUT-NOT-LINK KRLINK 's#.*#if [ ! -d "$_kk1/.kit-run" ]; then return 1; fi#' F15
  _kmt_kmut KITRUN-AFTER-THE-PROBE KRFIRST 's#.*#kit_mode "$_ft" origin; return 0#' F13
}
_kmt_fcells() {
  for _i in F01 F02 F03 F04 F05 F06 F07 F08a F08b F09a F09b F09c F10 F11 F12a F12b F12c F12d F13 F14 F15 F16; do _kmt_kcell "$_i"; done
  _kmt_fmutants
}
# ---- S5 copy cells G01-G11: kit_mode_gh against a stubbed gh on PATH (a shell shim that serves canned answers from the cell dir and records every call) ----
# The shim answers only the repo read (the text gh's --jq would print), the ref read and the trees by SHA; any other path (the contents API, a branch in a trees path) fails and is recorded.
_kmt_gs() { printf '%040d' "$1"; }   # a 40-hex sha from a small number
_kmt_gw() { printf '%s' "$2" > "$_gd/resp/$1"; }   # <answer file> <text>
_kmt_gref() {   # <branch>
  _gzc=$(_kmt_gs 1)
  _kmt_gw ref "{\"ref\":\"refs/heads/$1\",\"node_id\":\"MDM6UmVm\",\"url\":\"https://api.github.com/repos/o/r/git/refs/heads/$1\",\"object\":{\"sha\":\"$_gzc\",\"type\":\"commit\",\"url\":\"https://api.github.com/repos/o/r/git/commits/$_gzc\"}}"
}
_kmt_gtree() (   # <file> <truncated true|false> <entries, one path|mode|type|sha per line> — a trees answer in the forge's compact shape
  _gzf=$1; _gzt=$2; _gzj=; IFS=$_nl; set -f
  for _gzx in $3; do
    _gzp=${_gzx%%|*}; _gzy=${_gzx#*|}; _gzm=${_gzy%%|*}; _gzy=${_gzy#*|}; _gzk=${_gzy%%|*}; _gzs=${_gzy#*|}
    _gzz=; if [ "$_gzk" = blob ]; then _gzz='"size":3,'; fi
    _gzj=${_gzj:+$_gzj,}"{\"path\":\"$_gzp\",\"mode\":\"$_gzm\",\"type\":\"$_gzk\",\"sha\":\"$_gzs\",${_gzz}\"url\":\"https://api.github.com/repos/o/r/git/${_gzk}s/$_gzs\"}"
  done
  printf '{"sha":"%s","url":"https://api.github.com/repos/o/r/git/trees/x","tree":[%s],"truncated":%s}' "$(_kmt_gs 9)" "$_gzj" "$_gzt" > "$_gzf"
)
_kmt_groot() {   # <REQUIRED-CHECKS mode|-> <its type> <truncated> <.claude present y|n>
  _gze="README.md|100644|blob|$(_kmt_gs 6)${_nl}a b.txt|100644|blob|$(_kmt_gs 7)"
  if [ "$1" != - ]; then _gze="$_gze${_nl}REQUIRED-CHECKS.md|$1|$2|$(_kmt_gs 4)"; fi
  if [ "$4" = y ]; then _gze="$_gze${_nl}.claude|040000|tree|$(_kmt_gs 2)"; fi
  _kmt_gtree "$_gd/resp/tree-$(_kmt_gs 1)" "$3" "$_gze"
}
_kmt_gcl() {   # <hooks present y|n> <truncated>
  _gze="settings.json|100644|blob|$(_kmt_gs 8)"
  if [ "$1" = y ]; then _gze="$_gze${_nl}hooks|040000|tree|$(_kmt_gs 3)"; fi
  _kmt_gtree "$_gd/resp/tree-$(_kmt_gs 2)" "$2" "$_gze"
}
_kmt_ghk() {   # <guard-core.sh mode|-> <its type> <truncated>
  _gze="x.sh|100644|blob|$(_kmt_gs 9)"
  if [ "$1" != - ]; then _gze="$_gze${_nl}guard-core.sh|$1|$2|$(_kmt_gs 5)"; fi
  _kmt_gtree "$_gd/resp/tree-$(_kmt_gs 3)" "$3" "$_gze"
}
# _kmt_gfx <cell> — in _kmt_gres's subshell: writes the cell's answers into $_gd/resp and sets _gzw (the answer), _gzn (the gh calls expected), _gzargs, _gzstrip, _gzfx (facts name=want), _gzhang
_kmt_gfx() {
  _gzu="contributor unverified gh"; _gzr1=$(_kmt_gs 1)
  _kmt_gw repo main; _kmt_gref main; _kmt_groot 100644 blob false y; _kmt_gcl y false; _kmt_ghk 100755 blob false
  _gzw=adopted; _gzn=5
  case "$1" in
    G01) _gzw=$(_kmt_got D01); _gzfx="hostn=0 envu=0" ;;
    G02a) _kmt_ghk - - false; _gzw=$(_kmt_got D02b) ;;
    G02b) _kmt_groot - - false y; _gzw=$(_kmt_got D02a) ;;
    G02c) _kmt_groot 100644 blob false n; _gzw=$(_kmt_got D02b); _gzn=3 ;;
    G03a) _kmt_ghk 120000 blob false; _gzw=$(_kmt_got D03a) ;;
    G03b) _kmt_groot 160000 commit false y; _gzw=$(_kmt_got D03b) ;;
    G03c) _kmt_ghk 040000 tree false; _gzw=$(_kmt_got D03c) ;;
    G03d) _kmt_groot 120000 blob false y; _gzw=$(_kmt_got D03b) ;;
    G04a) _kmt_groot 100644 blob true y; _gzw=$_gzu; _gzn=3 ;;
    G04b) _kmt_ghk 100755 blob true; _gzw=$_gzu ;;
    G05a) printf 1 > "$_gd/resp/tree-$_gzr1.rc"; _gzw=$_gzu; _gzn=3 ;;
    G05b) printf 1 > "$_gd/resp/ref.rc"; _gzw=$_gzu; _gzn=2 ;;
    G05c) rm -f "$_gd/resp/repo"; _gzw=$_gzu; _gzn=1 ;;
    G05d) _kmt_gw "tree-$_gzr1" 'not json'; _gzw=$_gzu; _gzn=3 ;;
    G05e) _kmt_gw ref 'not json'; _gzw=$_gzu; _gzn=2 ;;
    G05f) _kmt_gw repo ''; _gzw=$_gzu; _gzn=1 ;;
    G05g) printf '{\n  "tree": [\n    {"path": "REQUIRED-CHECKS.md", "mode": "100644", "type": "blob", "sha": "%s"}\n  ],\n  "truncated": false\n}\n' "$(_kmt_gs 4)" > "$_gd/resp/tree-$_gzr1"; _gzw=$_gzu; _gzn=3 ;;
    G05h) printf 1 > "$_gd/resp/tree-$(_kmt_gs 2).rc"; _gzw=$_gzu; _gzn=4 ;;
    G05i) _kmt_gref other; _gzw=$_gzu; _gzn=2 ;;
    G05j) _kmt_gw "tree-$_gzr1" '{"tree":[],"x":1}'; _gzw=$_gzu; _gzn=3 ;;
    G06a) _kmt_gw repo 'a#b'; _gzw=$_gzu; _gzn=1 ;;
    G06b) _kmt_gw repo 'a%b'; _gzw=$_gzu; _gzn=1 ;;
    G06c) _kmt_gw repo 'a&b'; _gzw=$_gzu; _gzn=1 ;;
    G06d) _kmt_gw repo 'a..b'; _gzw=$_gzu; _gzn=1 ;;
    G06e) _kmt_gw repo '-x'; _gzw=$_gzu; _gzn=1 ;;
    G07) _kmt_gw repo release/main; _kmt_gref release/main; _gzfx="refpath=1 brtree=0" ;;
    G08a) _gzargs=o/../r; _gzw=$_gzu; _gzn=0 ;;
    G08b) _gzargs=a/b/c; _gzw=$_gzu; _gzn=0 ;;
    G08c) _gzargs=o; _gzw=$_gzu; _gzn=0 ;;
    G08d) _gzargs='-x o/r'; _gzw=$_gzu; _gzn=0 ;;
    G08e) _gzargs='a_b o/r'; _gzw=$_gzu; _gzn=0 ;;
    G08f) _gzargs='h:80:81 o/r'; _gzw=$_gzu; _gzn=0 ;;
    G08g) _gzargs=':80 o/r'; _gzw=$_gzu; _gzn=0 ;;
    G08h) _gzargs='h: o/r'; _gzw=$_gzu; _gzn=0 ;;
    G08i) _gzargs='ghe.example.com:8443 o/r'; _gzfx="hostn=5" ;;
    G09) _gzhang=4$$; _gzw="contributor unverified deadline"; _gzn=1; _gzfx="alive=0" ;;
    G10a) _gzstrip="GH_HOST GH_ENTERPRISE_TOKEN"; _gzfx="envu=5" ;;
    G10b) _gzstrip='GH_HOST A;B'; _gzw=$_gzu; _gzn=0 ;;
    G11a) _kmt_ghk - - false; _gzw=adopted ;;
    G11b) _gzw="contributor definite" ;;
    *) _gzw="NO SUCH CELL $1" ;;
  esac
}
_kmt_gshim() {   # the gh shim: records its argv and the three env names the strips care about, then serves $_gd/resp/<repo|ref|tree-SHA> (and exits with <name>.rc when there is one)
  printf '%s\n' '#!/bin/sh' "GD='$_gd'" \
    'printf "%s\n" "$*" >> "$GD/calls"' \
    'printf "env:GH_HOST=%s,GH_ENTERPRISE_TOKEN=%s,GH_TOKEN=%s\n" "${GH_HOST-unset}" "${GH_ENTERPRISE_TOKEN-unset}" "${GH_TOKEN-unset}" >> "$GD/envrec"' \
    'p=; for a in "$@"; do case "$a" in repos/*) p=$a ;; esac; done' \
    'case "$p" in repos/*/*/git/trees/*) f=tree-${p##*/} ;; repos/*/*/git/ref/heads/*) f=ref ;; repos/*/*/*) exit 1 ;; repos/*/*) f=repo ;; *) exit 1 ;; esac' \
    'if [ -f "$GD/hang" ]; then sleep "$(cat "$GD/hang")"; exit 1; fi' \
    'if [ ! -f "$GD/resp/$f" ]; then exit 1; fi' \
    'cat "$GD/resp/$f"' \
    'if [ -f "$GD/resp/$f.rc" ]; then exit "$(cat "$GD/resp/$f.rc")"; fi' \
    'exit 0' > "$_gd/bin/gh"
  chmod +x "$_gd/bin/gh"
}
# _kmt_gfact <name> — one fact about the cell's run, printed as name=value
_kmt_gfact() {
  case "$1" in
    hostn) _gzv=$(grep -c -- '--hostname ghe.example.com:8443' "$_gd/calls" 2>/dev/null); printf 'hostn=%s' "${_gzv:-0}" ;;
    envu) _gzv=$(grep -cx 'env:GH_HOST=unset,GH_ENTERPRISE_TOKEN=unset,GH_TOKEN=tok' "$_gd/envrec" 2>/dev/null); printf 'envu=%s' "${_gzv:-0}" ;;
    refpath) _gzv=$(grep -cx 'api repos/o/r/git/ref/heads/release/main' "$_gd/calls" 2>/dev/null); printf 'refpath=%s' "${_gzv:-0}" ;;
    brtree) _gzv=$(grep 'git/trees/' "$_gd/calls" 2>/dev/null | grep -c -e main -e release); printf 'brtree=%s' "${_gzv:-0}" ;;
    alive)   # the hanging gh and its shim must be gone (K10's own check)
      if ! command -v pgrep > /dev/null 2>&1; then printf 'alive=nopgrep'; return 0; fi
      _gzi=0
      while [ "$_gzi" -lt 30 ]; do
        if [ -z "$(pgrep -f "sleep $_gzhang" 2>/dev/null)$(pgrep -f "$_gd/bin/gh" 2>/dev/null)" ]; then break; fi
        _gzi=$((_gzi+1)); sleep 0.1 2>/dev/null || sleep 1
      done
      _gzv=0; if [ -n "$(pgrep -f "sleep $_gzhang" 2>/dev/null)$(pgrep -f "$_gd/bin/gh" 2>/dev/null)" ]; then _gzv=1; fi
      pkill -f "sleep $_gzhang" 2>/dev/null; pkill -f "$_gd/bin/gh" 2>/dev/null
      printf 'alive=%s' "$_gzv" ;;
  esac
}
# _kmt_gres <lib> <cell> — prints the got line, then the want line; the child sh sourced the lib and called kit_mode_gh with the shim first on PATH and no tty
_kmt_gres() (
  _gd=$_kmt_tmp/g-$_kmt_gn; mkdir -p "$_gd/t" "$_gd/bin" "$_gd/resp" || exit 1; _gd=$(cd "$_gd" && pwd -P) || exit 1
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH GIT_SSH_COMMAND GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_CEILING_DIRECTORIES
  _gzargs=o/r; _gzstrip=; _gzfx=; _gzhang=
  _kmt_gfx "$2"; _kmt_gshim
  if [ -n "$_gzhang" ]; then printf '%s' "$_gzhang" > "$_gd/hang"; fi
  _gzg=$(env "PATH=$_gd/bin:$PATH" "TMPDIR=$_gd/t" GH_HOST=evil GH_ENTERPRISE_TOKEN=x GH_TOKEN=tok GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "GZ_ARGS=$_gzargs" "GZ_STRIP=$_gzstrip" \
    sh -c 'KM_LIB=$1; . "$1"; set -f; if [ -n "$GZ_STRIP" ]; then kit_mode_gh --strip "$GZ_STRIP" $GZ_ARGS; else kit_mode_gh $GZ_ARGS; fi' sh "$1" < /dev/null 2>/dev/null)
  _gzl=$(grep -c . "$_gd/calls" 2>/dev/null); _gzx=0; if [ -n "$(ls -A "$_gd/t" 2>/dev/null)" ]; then _gzx=1; fi
  _gzgot="$_gzg|left=$_gzx|calls=${_gzl:-0}"; _gzwant="$_gzw|left=0|calls=$_gzn"
  for _gzp in $_gzfx; do _gzgot="$_gzgot|$(_kmt_gfact "${_gzp%%=*}")"; _gzwant="$_gzwant|$_gzp"; done
  printf '%s\n%s\n' "$_gzgot" "$_gzwant"
)
_kmt_gcell() {   # <cell> <lib>
  _kmt_gn=$((_kmt_gn+1)); _kr=$(_kmt_gres "$2" "$1")
  _kg=${_kr%%"$_nl"*}; _kw=${_kr#*"$_nl"}
  if [ "$_kg" = "$_kw" ]; then _kmt_ok "$1 -> $_kw"; else _kmt_bad "$1 (want [$_kw] got [$_kg])"; fi
}
# _kmt_gmut <label> <tag> <sed-command> <cell>... — killed when a cell's result differs from its want and the answer is still a valid line (the copy also gets the 2 s budget)
_kmt_gmut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/gmut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/m.sh"
  if cmp -s "$_kmt_self" "$_md/m.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  sed "$_kmt_gxb" "$_md/m.sh" > "$_md/kit-mode-lib.sh"
  _mk=0
  for _mc in "$@"; do
    _kmt_gn=$((_kmt_gn+1)); _mr=$(_kmt_gres "$_md/kit-mode-lib.sh" "$_mc")
    _mg=${_mr%%"$_nl"*}; _mw=${_mr#*"$_nl"}
    if ! kit_mode_valid_answer "${_mg%%"|"*}"; then _kmt_bad "M-$_ml: the mutant gave no valid answer on $_mc, so a crash is not a kill"; return 0; fi
    if [ "$_mg" != "$_mw" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
_kmt_gcells() {
  _km_ch; _kmt_gn=0; _kmt_gxb='/# KM-BUDGET$/s/=[0-9][0-9]* /=2 /'
  _kgl=$_kmt_tmp/glib/kit-mode-lib.sh; mkdir -p "$_kmt_tmp/glib" "$_kmt_tmp/gb" "$_kmt_tmp/gstub-a" "$_kmt_tmp/gstub-d"; cp "$_kmt_self" "$_kgl"
  _kgb=$_kmt_tmp/gb/kit-mode-lib.sh; sed "$_kmt_gxb" "$_kmt_self" > "$_kgb"
  if cmp -s "$_kmt_self" "$_kgb"; then _kmt_bad "G00: the copy-only 2 s budget sed did not apply"; else _kmt_ok "G00: the budget copy differs from the real library"; fi
  _kgsa=$_kmt_tmp/gstub-a/kit-mode-lib.sh; _kgsd=$_kmt_tmp/gstub-d/kit-mode-lib.sh
  kit_mode_stub_lib "$_kmt_self" "$_kgsa" adopted; kit_mode_stub_lib "$_kmt_self" "$_kgsd" contributor-definite
  for _i in "$_kgsa" "$_kgsd"; do
    if cmp -s "$_kmt_self" "$_i"; then _kmt_bad "G00: the stub copy $_i equals the original"; else _kmt_ok "G00: the stub copy differs from the original"; fi
  done
  for _i in G01 G02a G02b G02c G03a G03b G03c G03d G04a G04b G05a G05b G05c G05d G05e G05f G05g G05h G05i G05j G06a G06b G06c G06d G06e G07 \
            G08a G08b G08c G08d G08e G08f G08g G08h G08i G10a G10b; do _kmt_gcell "$_i" "$_kgl"; done
  _kmt_gcell G09 "$_kgb"; _kmt_gcell G11a "$_kgsa"; _kmt_gcell G11b "$_kgsd"
  _kmt_gmut MODE-CHECK-DROPPED SYMLINK 's/100644|100755/*/' G03a
  _kmt_gmut FAILURE-TO-ADOPTED GHFAIL 's/_km_u gh;/echo adopted;/' G05a G05b G05c G05d
  _kmt_gmut CONTENTS-API-USED GHCONTENTS 's#git/trees/#contents/#' G01
  _kmt_gmut BRANCH-IN-TREES-PATH GHBRANCH 's/"\$_gsha"/"$_gb"/' G01 G07
  _kmt_gmut NO-DEADLINE GHDL 's/.*/:/' G09
  _kmt_gmut TRUNCATION-IGNORED GHTRUNC 's/.*/:/' G04a
}
# ---- P4a-1 (SWAS-1292): the gates grade a target clone — lane A's sections (S1-S5, E7 and its cells) are not edited ----
# Design errata E1, E2 (docs/architecture/2026-12-05-contributor-mode-p4a-target-root-1292-design-errata.md); plan I6 (docs/plans/2026-12-05-contributor-mode-p4a-1-1292-plan.md).
# THE SEAMS. Three plain file-level assignments, made unconditionally: the environment never supplies them (no gate takes a mode from its caller or its environment);
#   only a selftest reassigns them, in-process. KIT_MODE_FN is the mode call, KIT_REMOTE_URL_FN is the push-URL read (P3a erratum E7 adds kit_remote_url; a missing
#   function counts as "no URL"), KIT_HOME_FN is the account-database home read.
# Functions: kit_target_ok <path> · kit_gate_mode <tgt> · kit_target_has_kit <tgt> · kit_contrib_cp_path <path> · kit_repo_key <url> ·
#   kit_sensitive_globs <tgt> (runs in the CALLER's shell and sets KIT_SENS_STATE, KIT_SENS_KEY, KIT_SENS_GLOBS: call it with a redirect, never inside $( )) ·
#   kit_identity_lines <tgt> <sha> <mode> (prints the team-file line from KIT_SENS_STATE and KIT_SENS_KEY, so run kit_sensitive_globs first).
# REVISED (Designer, 2026-12-05): the write remote comes from P3a erratum E7's kit_remote <clone> (KIT_REMOTE_FN), not the literal origin; kit_gate_mode,
#   kit_sensitive_globs and kit_identity_lines take that remote as an argument. kit_gate_remote <tgt> passes kit_remote's stdout and stderr through.
KIT_MODE_FN=kit_mode
KIT_REMOTE_FN=kit_remote
KIT_REMOTE_URL_FN=kit_remote_url
KIT_HOME_FN=_p4_home
KIT_MODE_LOCAL_FN=kit_mode_local   # P4a-2: the local reading's seam, a plain assignment like the others
KIT_COPY_FN=_p4b_cp   # SWAS-1297: the fifth seam, the copy a records lookup makes of each candidate; only a selftest reassigns it

# kit_remote_name_ok <name> — the shared remote-name validator: succeeds only for a non-empty name that does not start with - or ., holds only [A-Za-z0-9._/-],
# has no .., and that `git check-ref-format refs/remotes/<name>/x` accepts
kit_remote_name_ok() (
  LC_ALL=C; export LC_ALL
  _p4rn=${1-}
  case "$_p4rn" in ''|-*|.*) exit 1 ;; esac
  case "$_p4rn" in *[!A-Za-z0-9._/-]*) exit 1 ;; esac
  case "$_p4rn" in *..*) exit 1 ;; esac
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  git check-ref-format "refs/remotes/$_p4rn/x" > /dev/null 2>&1
)

# kit_gate_remote <tgt> — the write remote through "$KIT_REMOTE_FN <tgt>"; the function's stderr passes through; a missing function returns 1;
# a name kit_remote_name_ok refuses prints one stderr line naming the rule (never the value) and returns 1 (the caller reads union)
kit_gate_remote() {
  _p4gf=${KIT_REMOTE_FN-kit_remote}
  if ! command -v "$_p4gf" > /dev/null 2>&1; then return 1; fi
  _p4gr=$("$_p4gf" "${1-}") || return 1
  if ! kit_remote_name_ok "$_p4gr"; then
    echo "kit: the write remote's name is refused (it must be non-empty, use only letters, digits, . _ / -, not start with - or ., hold no .., and be a valid ref name): the kit defaults apply" >&2
    return 1
  fi
  printf '%s\n' "$_p4gr"
}

# _p4_safe <text> — the text with every byte that is not printable ASCII replaced by ?
_p4_safe() { printf '%s' "${1-}" | LC_ALL=C tr -c '[:print:]' '?'; }

# kit_target_ok <path> — prints the canonical toplevel and returns 0, or one stderr line and returns 2: absolute, enterable with cd -P, and equal to its own git toplevel
kit_target_ok() (
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  _t=${1-}
  case "$_t" in /*) ;; *) echo "kit: --target must be an absolute path" >&2; exit 2 ;; esac
  _p=$(CDPATH='' cd -P -- "$_t" 2>/dev/null && pwd -P) || { echo "kit: --target is not an existing directory" >&2; exit 2; }
  _top=$(git -C "$_p" rev-parse --show-toplevel 2>/dev/null) || { echo "kit: --target is not a git work tree" >&2; exit 2; }
  if [ "$_p" != "$_top" ]; then echo "kit: --target is not the top level of its repository" >&2; exit 2; fi
  printf '%s\n' "$_p"
)

# _p4_mode_map <captured stdout> <status> — the E1 map, shared by kit_gate_mode and kit_gate_mode_local: the first line and the status must agree
# (adopted with 0, contributor definite with 1) or the answer is union
_p4_mode_map() {
  _km_ch; _p4ml=${1-}; _p4ml=${_p4ml%%"$_nl"*}
  case "$_p4ml:${2-}" in
    adopted:0) printf 'adopted\n' ;;
    "contributor definite:1") printf 'contributor\n' ;;
    *) printf 'union\n' ;;   # MUT-GATEMAP
  esac
}

# kit_gate_mode <tgt> <remote> — one "$KIT_MODE_FN <tgt> <remote>" call (none when the remote is empty: union); prints adopted, contributor or union (errata E1);
# always returns 0, so a nonzero code never aborts a set -e caller
kit_gate_mode() {
  if [ -z "${2-}" ]; then printf 'union\n'; return 0; fi
  _km_ch; _p4mo=; _p4mr=0
  _p4mo=$("${KIT_MODE_FN-kit_mode}" "${1-}" "$2" 2>/dev/null) || _p4mr=$?
  _p4_mode_map "$_p4mo" "$_p4mr"
  return 0
}

# kit_target_has_kit <tgt> — succeeds when the tracked tree carries both kit markers
kit_target_has_kit() (
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  case "${1-}" in '') exit 1 ;; esac
  if git -c core.fsmonitor=false -C "$1" ls-files --error-unmatch -- .claude/hooks/guard-core.sh REQUIRED-CHECKS.md > /dev/null 2>&1; then exit 0; fi
  exit 1
)

# kit_contrib_cp_path <path> — succeeds when the path, lower-cased, is a contributor-mode control-plane name (plan I4). .claude/ and .cursor/ at the root only;
# claude.md, agents.md and gemini.md at any depth. The kit's Tier-2 names (scripts/ conformance/ skills/ adapters/ agents/ profiles/) never match.
kit_contrib_cp_path() {
  _p4cp=$(printf '%s' "${1-}" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  case "$_p4cp" in
    .github/*) return 0 ;;
    codeowners|docs/codeowners) return 0 ;;
    claude.md|*/claude.md|agents.md|*/agents.md|gemini.md|*/gemini.md) return 0 ;;
    .claude/*|.cursor/*|.cursorrules) return 0 ;;
    required-checks.md|.kit/*) return 0 ;;
    .gitlab-ci.yml|.circleci/*|jenkinsfile|azure-pipelines.yml|bitbucket-pipelines.yml|.buildkite/*) return 0 ;;
    .gitlab/*|.gitmodules|.husky/*|.pre-commit-config.yaml) return 0 ;;
  esac
  return 1
}

# kit_repo_key <url> — prints host/path (host lower-cased, a trailing .git and one trailing / stripped); returns 1 on any refusal. Every segment is [A-Za-z0-9._-]+, never
# starts with a dot. https, ssh:// and scp forms; a user@ is dropped from ssh forms and refused in https.
kit_repo_key() (
  _u=${1-}
  case "$_u" in ''|*[[:cntrl:]]*|*[[:space:]]*) exit 1 ;; esac
  case "$_u" in
    https://*) _r=${_u#https://} ;;
    ssh://*) _r=${_u#ssh://}
      case "$_r" in */*) ;; *) exit 1 ;; esac
      _h=${_r%%/*}; _r=${_h##*@}/${_r#*/} ;;
    *://*) exit 1 ;;
    *:*) _h=${_u%%:*}
      case "$_h" in */*) exit 1 ;; esac
      _r=${_h##*@}/${_u#*:} ;;
    *) exit 1 ;;
  esac
  case "$_r" in */*) ;; *) exit 1 ;; esac
  _h=$(printf '%s' "${_r%%/*}" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  _p=${_r#*/}; _p=${_p%/}; _p=${_p%.git}
  _k=$_h/$_p
  case "$_k" in */|*//*) exit 1 ;; esac
  IFS=/; set -f
  for _s in $_k; do
    case "$_s" in ''|.*|*[!A-Za-z0-9._-]*) exit 1 ;; esac
  done
  printf '%s\n' "$_k"
)

# _p4_home — the account database's home for this user (never $HOME): getent passwd field 6, else dscl NFSHomeDirectory; fails when neither gives an absolute path
_p4_home() (
  _u=$(id -un 2>/dev/null) || exit 1
  if [ -z "$_u" ]; then exit 1; fi
  _g=; _h=
  if command -v getent > /dev/null 2>&1; then _g=$(getent passwd "$_u" 2>/dev/null) || _g=; fi
  if [ -n "$_g" ]; then _h=$(printf '%s\n' "$_g" | sed -n 1p | cut -d: -f6); fi
  if [ -z "$_h" ] && command -v dscl > /dev/null 2>&1; then
    _h=$(dscl . -read "/Users/$_u" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p' | sed -n 1p) || _h=
  fi
  case "$_h" in /*) printf '%s\n' "$_h" ;; *) exit 1 ;; esac
)

# _p4_sha256 <file> — the 64-hex sha256 of the file's bytes (sha256sum, else shasum, else openssl); fails when none is there
_p4_sha256() (
  _h=
  if command -v sha256sum > /dev/null 2>&1; then _h=$(sha256sum < "$1" 2>/dev/null) || _h=
  elif command -v shasum > /dev/null 2>&1; then _h=$(shasum -a 256 < "$1" 2>/dev/null) || _h=
  elif command -v openssl > /dev/null 2>&1; then _h=$(openssl dgst -sha256 < "$1" 2>/dev/null) || _h=
  fi
  _h=${_h##*= }; _h=${_h%% *}
  case "$_h" in ''|*[!0-9a-f]*) exit 1 ;; esac
  if [ "${#_h}" -ne 64 ]; then exit 1; fi
  printf '%s\n' "$_h"
)

# _p4_remote_url <tgt> <remote> — the push URL of the remote through KIT_REMOTE_URL_FN; fails (no URL) when the remote is empty, the function is missing, it exits nonzero (3) or prints nothing
_p4_remote_url() {
  if [ -z "${2-}" ]; then return 1; fi
  _p4rf=${KIT_REMOTE_URL_FN-kit_remote_url}
  if ! command -v "$_p4rf" > /dev/null 2>&1; then return 1; fi
  _p4ru=$("$_p4rf" "${1-}" "$2" 2>/dev/null) || return 1
  _km_ch; _p4ru=${_p4ru%%"$_nl"*}
  if [ -z "$_p4ru" ]; then return 1; fi
  printf '%s\n' "$_p4ru"
}

# _p4_ign <reason> — the one stderr line when a team sensitive file is set aside (no path in it)
_p4_ign() { printf 'kit: team sensitive file ignored (%s): the kit defaults apply\n' "$1" >&2; }

# _p4_sens_parse <file> — prints the globs one per line; one malformed line (a control byte, a leading /, a .. segment, a byte outside [A-Za-z0-9._*?/-]) prints nothing and returns 1
_p4_sens_parse() (
  LC_ALL=C; export LC_ALL; IFS=; _n=0
  while read -r _l || [ -n "$_l" ]; do
    _n=$((_n+1))
    case "$_l" in *[[:cntrl:]]*) _p4_ign "line $_n holds a control byte"; exit 1 ;; esac
    case "$_l" in ''|'#'*) continue ;; esac
    case "$_l" in /*) _p4_ign "line $_n starts with a slash"; exit 1 ;; esac
    case "/$_l/" in */../*) _p4_ign "line $_n has a .. segment"; exit 1 ;; esac
    case "$_l" in *[!A-Za-z0-9._*?/-]*) _p4_ign "line $_n has a byte outside the allowed set"; exit 1 ;; esac
    printf '%s\n' "$_l"
  done < "$1"
)

# _p4_keydir_check <tgt> <key> <reporter> — the one set of key-directory checks (SWAS-1297 OQ7: shared by the team file and the records dir). Sets _p4sd to the key
# directory. Returns 0 when it is usable, 2 when it is simply absent (silent), 1 when it is unusable: each refusal calls "<reporter> <reason>" (a reason names the rule, never a path)
_p4_keydir_check() {
  _p4sh=$("${KIT_HOME_FN-_p4_home}" 2>/dev/null) || { "$3" "no home directory"; return 1; }
  case "$_p4sh" in /*) ;; *) "$3" "no home directory"; return 1 ;; esac
  _p4sd=$_p4sh/.sparkwright/repos/$2
  if [ ! -e "$_p4sd" ] && [ ! -L "$_p4sd" ]; then return 2; fi
  if [ -L "$_p4sd" ] || [ ! -d "$_p4sd" ]; then "$3" "its directory is not a real directory"; return 1; fi
  _p4sm=$(ls -ld "$_p4sd" 2>/dev/null | { IFS=' ' read -r _p4x _p4y; printf '%s' "$_p4x"; })
  case "$_p4sm" in 'drwx------'|'drwx------'[@+.]) ;; *) "$3" "its directory is not mode 0700"; return 1 ;; esac
  _p4sp=$(CDPATH='' cd -P -- "$_p4sd" 2>/dev/null && pwd -P) || { "$3" "its directory cannot be entered"; return 1; }
  _p4st=$(CDPATH='' cd -P -- "${1-}" 2>/dev/null && pwd -P) || { "$3" "the target cannot be entered"; return 1; }
  case "$_p4sp/" in "$_p4st/"*) "$3" "its directory is inside the clone"; return 1 ;; esac
  return 0
}

# _p4_sens_dir <tgt> <key> — sets _p4sd to the key directory. Returns 0 when it is usable, 2 when it is simply absent (silent), 1 when it is unusable (stderr says why)
_p4_sens_dir() { _p4_keydir_check "${1-}" "$2" _p4_ign; }

# _p4_sens_load <tgt> <key> — reads the team file into KIT_SENS_STATE (its sha256) and KIT_SENS_GLOBS; any problem leaves both at their defaults and returns 1
_p4_sens_load() {
  _p4lr=0; _p4_sens_dir "$1" "$2" || _p4lr=$?
  if [ "$_p4lr" -ne 0 ]; then return 1; fi
  _p4sf=$_p4sd/sensitive-paths.conf
  if [ ! -e "$_p4sf" ] && [ ! -L "$_p4sf" ]; then return 1; fi
  if [ -L "$_p4sf" ] || [ ! -f "$_p4sf" ]; then _p4_ign "it is not a regular file"; return 1; fi
  if [ "$(wc -c < "$_p4sf" | tr -d ' ')" != "$(tr -d '\000' < "$_p4sf" | wc -c | tr -d ' ')" ]; then _p4_ign "it holds a NUL byte"; return 1; fi
  _p4sg=$(_p4_sens_parse "$_p4sf") || return 1
  _p4sx=$(_p4_sha256 "$_p4sf") || { _p4_ign "no sha256 tool"; return 1; }
  KIT_SENS_STATE=$_p4sx; KIT_SENS_GLOBS=$_p4sg
  return 0
}

# kit_sensitive_globs <tgt> <remote> — prints the usable team globs, one per line, and sets KIT_SENS_STATE (<sha256> or ABSENT), KIT_SENS_KEY (the repo key, or <invalid>) and
# KIT_SENS_GLOBS (the same globs). Reads <home>/.sparkwright/repos/<key>/sensitive-paths.conf; additive only, and never fails its caller. Runs in the caller's shell.
kit_sensitive_globs() {
  KIT_SENS_STATE=ABSENT; KIT_SENS_KEY='<invalid>'; KIT_SENS_GLOBS=; _p4sk=
  if _p4su=$(_p4_remote_url "${1-}" "${2-}") && _p4sk=$(kit_repo_key "$_p4su"); then
    KIT_SENS_KEY=$_p4sk
    _p4_sens_load "${1-}" "$_p4sk" || :
  fi
  if [ -n "$KIT_SENS_GLOBS" ]; then printf '%s\n' "$KIT_SENS_GLOBS"; fi
  return 0
}

# kit_identity_lines <tgt> <sha> <mode> [<remote>] — the five verdict-identity lines (plan I7); every value is safe-rendered. The remote is the gate's G_REMOTE (empty: none)
kit_identity_lines() {
  _p4in=${4-}
  _p4il=$(_p4_remote_url "${1-}" "$_p4in") || _p4il='<none>'
  if [ -z "$_p4in" ]; then _p4in='<none>'; fi
  _p4ik=${KIT_SENS_KEY-}; if [ -z "$_p4ik" ]; then _p4ik='<invalid>'; fi
  _p4is=${KIT_SENS_STATE-}; if [ -z "$_p4is" ]; then _p4is=ABSENT; fi
  printf 'target: %s\n' "$(_p4_safe "${1-}")"
  printf 'graded sha: %s\n' "$(_p4_safe "${2-}")"
  printf 'remote: %s (%s)\n' "$(_p4_safe "$_p4il")" "$(_p4_safe "$_p4in")"
  printf 'mode: %s\n' "$(_p4_safe "${3-}")"
  printf 'team sensitive file: %s (key %s)\n' "$(_p4_safe "$_p4is")" "$(_p4_safe "$_p4ik")"
}

# ---- P4a-2 (SWAS-1292): the local reading, kit_mode_local and kit_gate_mode_local (plan I3; Designer O1) ----------------------------------
# An ADDITION: kit_mode_decide is called unchanged, and only its input source differs. No network: steps 0-2 are kit_mode_load's local reads,
# and the default branch, its tip and the two markers are read from the clone's own refs/remotes/<remote>/ (the last fetch), by full ref name.
# FAIL CLOSED (Designer O1): no fetched default-branch ref, or a marker that cannot be read, answers `contributor definite` (status 1), the same as
# P3's rule "contributor unless the fetched default branch carries the marker". Steps 0-2 keep their own `contributor unverified <step>` answers.
# The reading is as fresh as the clone's last fetch. A consumer that prints it says so: kit_mode_local_note <remote>.
# _km_lgit <clone> <git args...> — a local read: no fsmonitor, no hooks (the local reading never runs a clone's own program)
_km_lgit() { _klgd=$1; shift; git -C "$_klgd" -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }
# _km_partial <clone> <remote> — succeeds for a partial clone (extensions.partialClone set, or the remote marked promisor): a tree read there can lazy-fetch over the
# network, so the local reading never reads refs or trees of one (SWAS-1292 F1; it answers `contributor definite` by the fail-closed rule)
_km_partial() {
  _kpa=$(_km_lgit "$1" config --get extensions.partialClone 2>/dev/null) || _kpa=
  _kpb=$(_km_lgit "$1" config --type=bool --get "remote.$2.promisor" 2>/dev/null) || _kpb=
  if [ -n "$_kpa" ] || [ "$_kpb" = true ]; then return 0; fi   # MUT-PARTIAL
  return 1
}
# _km_local_inputs <clone> <remote> — sets KM_SYMREF, KM_REFFMT and KM_TREE in the ls-remote and ls-tree shapes S1 parses; any problem leaves them empty
_km_local_inputs() {
  KM_SYMREF=; KM_REFFMT=; KM_TREE=
  if ! kit_remote_name_ok "${2-}"; then return 0; fi
  if _km_partial "$1" "$2"; then return 0; fi
  _kmh=$(_km_lgit "$1" symbolic-ref -q "refs/remotes/$2/HEAD" 2>/dev/null) || return 0
  case "$_kmh" in
    "refs/remotes/$2/"?*) ;;
    *) return 0 ;;
  esac
  _kmb=${_kmh#"refs/remotes/$2/"}
  _kmf="refs/remotes/$2/$_kmb"   # MUT-LOCALREF
  _kmq=$(_km_lgit "$1" rev-parse --verify -q "$_kmf^{commit}" 2>/dev/null) || return 0
  case "$_kmq" in
    ''|*[!0-9a-f]*) return 0 ;;
  esac
  KM_SYMREF="ref: refs/heads/$_kmb${_tab}HEAD${_nl}$_kmq${_tab}HEAD"
  if _km_lgit "$1" check-ref-format --branch "$_kmb" > /dev/null 2>&1; then KM_REFFMT=ok; fi
  KM_TREE=$(_km_lgit "$1" ls-tree "$_kmf" -- .claude/hooks/guard-core.sh REQUIRED-CHECKS.md 2>/dev/null) || KM_TREE=
  return 0
}
# the body runs in kit_mode_local's subshell, so these exports never leak: no lazy fetch (SWAS-1292 F1) and no replace objects (F2: a refs/replace/* ref in the
# clone must not swap the tracking commit or its trees). A local `adopted` reading never authorises a write (D-241208-2).
_km_local_body() {
  _km_ch; _kmc=${1-}; _kmr=${2-}
  GIT_NO_REPLACE_OBJECTS=1; export GIT_NO_REPLACE_OBJECTS   # MUT-NOREPLACE
  GIT_NO_LAZY_FETCH=1; export GIT_NO_LAZY_FETCH
  if ! kit_mode_load "$_kmc" "$_kmr"; then _km_say "$(_km_u env)"; return $?; fi
  unset GIT_CONFIG GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; LC_ALL=C; export LC_ALL
  _km_local_inputs "$_kmc" "$_kmr"
  _kma=$(kit_mode_decide) || :   # MUT-LOCALLIVE
  case "$_kma" in
    "contributor unverified fetch"|"contributor unverified tree") _kma="contributor definite" ;;   # MUT-LOCALFC
  esac
  if ! kit_mode_valid_answer "$_kma"; then _kma="contributor unverified env"; fi
  _km_say "$_kma"
}
# kit_mode_local <clone> <remote> — prints exactly one answer line and returns its status, like kit_mode, with no network (the body runs in a subshell)
kit_mode_local() ( _km_local_body "$@" )
# kit_mode_local_note <remote> — the provenance line a consumer prints beside a local reading (the remote is safe-rendered); a consumer that names the remote prints this; the ledger remedy names none (I4), so it prints its own text
kit_mode_local_note() { printf '(local reading: from the last fetch of %s)\n' "$(_p4_safe "${1-}")"; }
# kit_gate_mode_local <tgt> <remote> — the E1 map of kit_gate_mode over "$KIT_MODE_LOCAL_FN <tgt> <remote>" (none when the remote is empty: union); always returns 0
kit_gate_mode_local() {
  if [ -z "${2-}" ]; then printf 'union\n'; return 0; fi
  _km_ch; _p4lo=; _p4lr=0
  _p4lo=$("${KIT_MODE_LOCAL_FN-kit_mode_local}" "${1-}" "$2" 2>/dev/null) || _p4lr=$?
  _p4_mode_map "$_p4lo" "$_p4lr"
  return 0
}

# ---- P4b-1 (SWAS-1297): the records dir, and the lookups that bind an out-of-repo artifact by sha256 — P4a-1's section above is edited only as plan OQ7 allows ----
# Plan docs/plans/2026-12-06-contributor-mode-p4b-1-1297-plan.md I1 and its errata PE2 and PE4; design docs/architecture/2026-12-05-contributor-mode-p4b-1297-design.md §2, §3.5.
# THE FIFTH SEAM. KIT_COPY_FN is the copy a lookup makes of each candidate: a plain unconditional assignment; only a selftest reassigns it, in-process.
# Functions: kit_records_dir <tgt> <remote> · kit_sha256 <file> · kit_hash_value_ok <value> · kit_record_name_ok <name> · kit_basis_parse <value> (sets KB_P KB_HEX KB_NAME) ·
#   kit_errata_parse <value> · kit_record_by_hash <dir> <hex> <cap> <tmp> · kit_record_named <dir> <name> <hex> <cap> <tmp> (each prints the path of a COPY under <tmp>).
_p4b_cp() { cp -P -- "$1" "$2"; }

# _p4b_rd_err <reason> — the one stderr line when the records dir is refused (the rule, never a path)
_p4b_rd_err() { printf 'kit: records dir refused (%s)\n' "$1" >&2; }

# kit_records_dir <tgt> <remote> — prints <home>/.sparkwright/repos/<key>/records and returns 0, or one stderr line and returns 1 (no key, no home, the per-repo root or records/ not a real
# dir, the root not 0700, either one inside the clone, or records/ absent). The key checks are P4a-1's, shared through _p4_keydir_check.
kit_records_dir() {
  _p4bu=$(_p4_remote_url "${1-}" "${2-}") || { _p4b_rd_err "no key: the write remote has no push URL"; return 1; }
  _p4bk=$(kit_repo_key "$_p4bu") || { _p4b_rd_err "no key: the write URL is refused"; return 1; }
  _p4bc=0; _p4_keydir_check "${1-}" "$_p4bk" _p4b_rd_err || _p4bc=$?
  if [ "$_p4bc" -eq 2 ]; then printf "kit: no records dir for this repo's key\n" >&2; return 1; fi
  if [ "$_p4bc" -ne 0 ]; then return 1; fi
  _p4br=$_p4sd/records
  if [ ! -e "$_p4br" ] && [ ! -L "$_p4br" ]; then printf "kit: no records dir for this repo's key\n" >&2; return 1; fi
  if [ -L "$_p4br" ] || [ ! -d "$_p4br" ]; then _p4b_rd_err "records is not a real directory"; return 1; fi
  _p4bp=$(CDPATH='' cd -P -- "$_p4br" 2>/dev/null && pwd -P) || { _p4b_rd_err "records cannot be entered"; return 1; }
  _p4bg=$(CDPATH='' cd -P -- "${1-}" 2>/dev/null && pwd -P) || { _p4b_rd_err "the target cannot be entered"; return 1; }
  case "$_p4bp/" in "$_p4bg/"*) _p4b_rd_err "records is inside the clone"; return 1 ;; esac
  printf '%s\n' "$_p4br"
}

# kit_sha256 <file> — the public name of _p4_sha256: 64 lower-case hex, or rc 1
kit_sha256() { _p4_sha256 "${1-}"; }

# kit_hash_value_ok <value> — rc 0 only for sha256: followed by exactly 64 characters of [0-9a-f]
kit_hash_value_ok() (
  LC_ALL=C; export LC_ALL
  case "${1-}" in sha256:*) ;; *) exit 1 ;; esac
  _hv=${1#sha256:}
  if [ "${#_hv}" -ne 64 ]; then exit 1; fi
  case "$_hv" in *[!0-9a-f]*) exit 1 ;; esac
  exit 0
)

# kit_record_name_ok <name> — [A-Za-z0-9._-]+, ends in .md, does not start with a dot
kit_record_name_ok() (
  LC_ALL=C; export LC_ALL
  _rn=${1-}
  case "$_rn" in ''|.*) exit 1 ;; esac
  case "$_rn" in *[!A-Za-z0-9._-]*) exit 1 ;; esac
  case "$_rn" in *.md) exit 0 ;; esac
  exit 1
)

# _p4b_hexlen_ok <text> <min> <max> — rc 0 when the text is hex of that length range
_p4b_hexlen_ok() (
  LC_ALL=C; export LC_ALL
  case "${1-}" in ''|*[!0-9a-fA-F]*) exit 1 ;; esac
  if [ "${#1}" -ge "$2" ] && [ "${#1}" -le "$3" ]; then exit 0; fi
  exit 1
)

# kit_basis_parse <value> — parses [<P>:]sha256:<64 hex> design/<name> (one space; <name> keeps its .md). Sets KB_P (empty, or 7-40 hex), KB_HEX, KB_NAME; all three empty and rc 1 on any other shape.
# Runs in the caller's shell.
kit_basis_parse() {
  KB_P=; KB_HEX=; KB_NAME=
  _kbv=${1-}
  case "$_kbv" in ''|*[[:cntrl:]]*) return 1 ;; esac
  case "$_kbv" in *' design/'*) ;; *) return 1 ;; esac
  _kbh=${_kbv%% design/*}
  _kbn=${_kbv#"$_kbh design/"}
  kit_record_name_ok "$_kbn" || return 1
  _kbp=
  case "$_kbh" in
    sha256:*) _kbx=$_kbh ;;
    *:sha256:*) _kbp=${_kbh%%:sha256:*}; _kbx=sha256:${_kbh#*:sha256:}
      _p4b_hexlen_ok "$_kbp" 7 40 || return 1 ;;
    *) return 1 ;;
  esac
  kit_hash_value_ok "$_kbx" || return 1
  KB_P=$_kbp; KB_HEX=${_kbx#sha256:}; KB_NAME=$_kbn
  return 0
}

# kit_errata_parse <value> — the errata line (plan errata PE2): <entry>[,<entry>]..., each exactly sha256:<64 lower-case hex> design/<name>.md (no <P>: form), comma with no spaces around it,
# at most 16, no duplicate. Prints the entries one per line and returns 0; any bad entry prints nothing and returns 1 (the record is DEFECTIVE).
kit_errata_parse() (
  LC_ALL=C; export LC_ALL
  _ev=${1-}
  case "$_ev" in ''|,*|*,|*,,*) exit 1 ;; esac
  _el=; _en=0
  IFS=,; set -f
  for _ee in $_ev; do
    _en=$((_en+1))
    if [ "$_en" -gt 16 ]; then exit 1; fi
    kit_basis_parse "$_ee" || exit 1
    if [ -n "$KB_P" ]; then exit 1; fi
    case "
$_el
" in *"
$_ee
"*) exit 1 ;; esac
    _el=${_el:+$_el
}$_ee
  done
  printf '%s\n' "$_el"
)

# _p4b_stage <src> <cap> <tmp> — prints the path of a checked COPY of the source: the source is a regular file (not a symlink) within the cap, it is copied with "$KIT_COPY_FN" into a
# fresh mktemp -d under <tmp>, and the copy is again a regular file within the cap. Exit 1: source not a regular file · 2: over the cap · 3: the copy failed · 4: the copy is not a regular file within the cap
_p4b_stage() (
  LC_ALL=C; export LC_ALL
  _ss=$1; _scap=$2; _st=$3
  if [ -L "$_ss" ] || [ ! -f "$_ss" ]; then exit 1; fi
  _sz=$(wc -c < "$_ss" 2>/dev/null | tr -d ' ')
  case "$_sz" in ''|*[!0-9]*) exit 3 ;; esac
  if [ "$_sz" -gt "$_scap" ]; then exit 2; fi
  _sd=$(mktemp -d "$_st/rec.XXXXXX" 2>/dev/null) || exit 3
  _sc=$_sd/f
  "${KIT_COPY_FN-_p4b_cp}" "$_ss" "$_sc" > /dev/null 2>&1 || exit 3
  if [ -L "$_sc" ] || [ ! -f "$_sc" ]; then exit 4; fi
  _sz=$(wc -c < "$_sc" 2>/dev/null | tr -d ' ')
  case "$_sz" in ''|*[!0-9]*) exit 4 ;; esac
  if [ "$_sz" -gt "$_scap" ]; then exit 4; fi
  printf '%s\n' "$_sc"
)

# _p4b_dir_ok <dir> — rc 0 for a real directory (not a symlink) holding at most 200 entries of any type, a badly named one included (OQ6); else one stderr line and rc 1
_p4b_dir_ok() (
  LC_ALL=C; export LC_ALL; set +f
  _od=${1-}; _ol=${_od##*/}
  if [ -L "$_od" ] || [ ! -d "$_od" ]; then echo "kit: records/$_ol is not a real directory" >&2; exit 1; fi
  _on=0
  for _oe in "$_od"/* "$_od"/.[!.]* "$_od"/..?*; do
    if [ -e "$_oe" ] || [ -L "$_oe" ]; then _on=$((_on+1)); fi
  done
  if [ "$_on" -gt 200 ]; then echo "kit: records/$_ol holds more than 200 files; move old ones out" >&2; exit 1; fi
  exit 0
)

# _p4b_args_ok <hex> <cap> <tmp> — the shared argument checks of both lookups
_p4b_args_ok() {
  kit_hash_value_ok "sha256:${1-}" || { echo "kit: the lookup hash is not 64 lower-case hex" >&2; return 1; }
  case "${2-}" in ''|*[!0-9]*) echo "kit: the size cap is not a number" >&2; return 1 ;; esac
  if [ ! -d "${3-}" ]; then echo "kit: the scratch directory for the copies is missing" >&2; return 1; fi
  return 0
}

# kit_record_by_hash <dir> <hex> <cap> <tmp> — prints the path of the ONE copy (under <tmp>) whose sha256 is <hex>. Every entry counts toward the 200 cap; a name that fails
# kit_record_name_ok, a symlink, a non-regular file or one over <cap> is skipped; each candidate is copied once and the COPY is hashed. rc 1 with one stderr line on zero or many matches.
kit_record_by_hash() (
  LC_ALL=C; export LC_ALL; set +f
  _bd=${1-}; _bx=${2-}; _bl=${_bd##*/}
  _p4b_args_ok "$_bx" "${3-}" "${4-}" || exit 1
  _p4b_dir_ok "$_bd" || exit 1
  _bm=0; _bfirst=; _bnames=
  for _be in "$_bd"/* "$_bd"/.[!.]* "$_bd"/..?*; do
    if [ ! -e "$_be" ] && [ ! -L "$_be" ]; then continue; fi
    _bb=${_be##*/}
    kit_record_name_ok "$_bb" || continue
    _bc=$(_p4b_stage "$_be" "$3" "$4") || continue
    _bh=$(kit_sha256 "$_bc") || continue
    if [ "$_bh" = "$_bx" ]; then
      _bm=$((_bm+1))
      if [ -z "$_bfirst" ]; then _bfirst=$_bc; fi
      _bnames=${_bnames:+$_bnames, }$_bb
    fi
  done
  case "$_bm" in
    1) printf '%s\n' "$_bfirst" ;;
    0) echo "kit: no file in records/$_bl hashes to sha256:$_bx" >&2; exit 1 ;;
    *) echo "kit: more than one file in records/$_bl hashes to sha256:$_bx: $_bnames" >&2; exit 1 ;;
  esac
)

# kit_record_named <dir> <name> <hex> <cap> <tmp> — the same checks on the one named file; prints the path of its COPY when the copy hashes to <hex>. rc 1 names the rule.
kit_record_named() (
  LC_ALL=C; export LC_ALL; set +f
  _nd=${1-}; _nn=${2-}; _nx=${3-}; _nl=${_nd##*/}
  kit_record_name_ok "$_nn" || { echo "kit: the record name is refused (it must be [A-Za-z0-9._-]+, end in .md and not start with a dot)" >&2; exit 1; }
  _p4b_args_ok "$_nx" "${4-}" "${5-}" || exit 1
  _p4b_dir_ok "$_nd" || exit 1
  _ns=$_nd/$_nn
  if [ ! -e "$_ns" ] && [ ! -L "$_ns" ]; then echo "kit: records/$_nl holds no file $_nn" >&2; exit 1; fi
  _nr=0; _nc=$(_p4b_stage "$_ns" "$4" "$5") || _nr=$?
  case "$_nr" in
    0) ;;
    1) echo "kit: records/$_nl/$_nn is not a regular file (a symlink or a special file is refused)" >&2; exit 1 ;;
    2) echo "kit: records/$_nl/$_nn is over the size cap" >&2; exit 1 ;;
    *) echo "kit: records/$_nl/$_nn could not be copied as a regular file within the cap" >&2; exit 1 ;;
  esac
  _nh=$(kit_sha256 "$_nc") || { echo "kit: no sha256 tool" >&2; exit 1; }
  if [ "$_nh" != "$_nx" ]; then echo "kit: records/$_nl/$_nn does not hash to sha256:$_nx" >&2; exit 1; fi
  printf '%s\n' "$_nc"
)

# ---- P4a-1 selftest cells (called from _kmt_run by one line): stubs for the three seams, fixtures under the run's scratch dir ----
_p4t_eq() { if [ "$2" = "$3" ]; then _kmt_ok "$1 -> $2"; else _kmt_bad "$1 (want [$2] got [$3])"; fi; }
_p4t_git() ( unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM; git "$@" )
# _p4t_repo <dir> [<tracked file>...] — a repo whose index holds the files
_p4t_repo() {
  _p4rd=$1; shift
  mkdir -p "$_p4rd" && _p4t_git init -q "$_p4rd" > /dev/null 2>&1 || return 1
  for _p4rf in "$@"; do
    mkdir -p "$_p4rd/$(dirname "$_p4rf")" && : > "$_p4rd/$_p4rf" && _p4t_git -C "$_p4rd" add -- "$_p4rf" > /dev/null 2>&1 || return 1
  done
  return 0
}
_p4t_stub_mode() { printf '%s %s\n' "${1-}" "${2-}" >> "$_p4t_cnt"; printf '%s\n' "$_p4t_ans"; return "$_p4t_rc"; }
_p4t_stub_url() { printf '%s\n' "${2-}" >> "$_p4t_d/url.args"; printf '%s\n' "$_p4t_url"; return "$_p4t_urlrc"; }
_p4t_stub_remote() { printf '%s\n' "$_p4t_remote"; return "$_p4t_remoterc"; }
_p4t_stub_remote_err() { echo "git config remote.pushDefault <team remote>" >&2; return 1; }
_p4t_stub_home() { printf '%s\n' "$_p4t_home"; }
_p4t_stub_nohome() { return 1; }
# _p4t_gm <label> <answer> <code> <want> — the stub is called exactly once, with <tgt> origin, and kit_gate_mode returns 0
_p4t_gm() {
  _p4t_ans=$2; _p4t_rc=$3; _p4t_cnt=$_p4t_d/gm.cnt; : > "$_p4t_cnt"
  KIT_MODE_FN=_p4t_stub_mode
  kit_gate_mode /tgt team > "$_p4t_d/gm.out"; _p4t_r=$?
  _p4t_eq "$1: the mode" "$4" "$(cat "$_p4t_d/gm.out")"
  _p4t_eq "$1: rc 0, the stub called once with the target and the remote" "0|1|/tgt team" "$_p4t_r|$(grep -c . "$_p4t_cnt")|$(cat "$_p4t_cnt")"
}
_p4t_gm_cells() {
  _p4t_gm GM01 adopted 0 adopted
  _p4t_gm GM02 'contributor definite' 1 contributor
  _p4t_gm GM03 local 4 union
  _p4t_gm GM04 own 5 union
  _p4t_gm GM05 'contributor unverified fetch' 3 union
  _p4t_gm GM06 banana 0 union
  _p4t_gm GM07 '' 0 union
  _p4t_gm GM08 adopted 1 union
  _p4t_gm GM09 'contributor definite' 0 union
  _p4t_gm GM10 adopted 3 union
  _p4t_gm GM11 'adopted x' 0 union
  _p4t_ans='contributor unverified env'; _p4t_rc=3; _p4t_cnt=$_p4t_d/gm.cnt; KIT_MODE_FN=_p4t_stub_mode
  _p4t_eq "GM12: a nonzero kit_mode does not abort a set -eu caller" "union${_nl}survived" "$( set -eu; kit_gate_mode /tgt team; echo survived )"
  KIT_MODE_FN=_p4t_no_such_command
  _p4t_eq "GM13: a missing mode command reads union" union "$(kit_gate_mode /tgt team)"
  KIT_MODE_FN=_p4t_stub_mode; _p4t_ans=adopted; _p4t_rc=0; : > "$_p4t_cnt"
  _p4t_eq "GM15: an empty remote reads union" union "$(kit_gate_mode /tgt '')"
  _p4t_eq "GM15: ... and a missing remote argument too" union "$(kit_gate_mode /tgt)"
  _p4t_eq "GM15: ... without calling the mode stub" 0 "$(grep -c . "$_p4t_cnt")"
  cp "$_kmt_self" "$_p4t_d/lib.sh"
  _p4t_eq "GM14: the environment cannot set a seam" "kit_mode|kit_remote|kit_remote_url|_p4_home" \
    "$(KIT_MODE_FN=evil KIT_REMOTE_FN=evil KIT_REMOTE_URL_FN=evil KIT_HOME_FN=evil sh -c '. "$1"; printf "%s|%s|%s|%s" "$KIT_MODE_FN" "$KIT_REMOTE_FN" "$KIT_REMOTE_URL_FN" "$KIT_HOME_FN"' sh "$_p4t_d/lib.sh")"
  KIT_MODE_FN=kit_mode
  KIT_REMOTE_FN=_p4t_stub_remote; _p4t_remote=team; _p4t_remoterc=0
  _p4t_eq "RM01: the stub's remote passes through" "team|0" "$(kit_gate_remote /tgt 2>/dev/null)|$(kit_gate_remote /tgt > /dev/null 2>&1; echo $?)"
  KIT_REMOTE_FN=_p4t_stub_remote_err
  _p4t_eq "RM02: a failing stub fails, stdout empty" "|1" "$(kit_gate_remote /tgt 2>/dev/null)|$(kit_gate_remote /tgt > /dev/null 2>&1; echo $?)"
  _p4t_eq "RM02: its stderr recovery line passes through" "git config remote.pushDefault <team remote>" "$(kit_gate_remote /tgt 2>&1 > /dev/null)"
  KIT_REMOTE_FN=_p4t_no_such_remote_fn
  _p4t_eq "RM03: a missing function is rc 1" "|1" "$(kit_gate_remote /tgt 2>/dev/null)|$(kit_gate_remote /tgt > /dev/null 2>&1; echo $?)"
  _p4t_eq "RM04: the usage in the gate shape, with set -eu" "up|" "$( set -eu; KIT_REMOTE_FN=_p4t_stub_remote; _p4t_remote=up; G_REMOTE=$(kit_gate_remote /tgt) || G_REMOTE=; printf '%s|' "$G_REMOTE" )"
  _p4t_eq "RM05: the gate shape on a failure leaves an empty remote and survives" "|survived" "$( set -eu; KIT_REMOTE_FN=_p4t_stub_remote_err; G_REMOTE=$(kit_gate_remote /tgt 2>/dev/null) || G_REMOTE=; printf '%s|survived' "$G_REMOTE" )"
  KIT_REMOTE_FN=_p4t_stub_remote; _p4t_remoterc=0; _p4t_remote=team/up
  _p4t_eq "RM06: team/up passes" "team/up|0" "$(kit_gate_remote /tgt 2>/dev/null)|$(kit_gate_remote /tgt > /dev/null 2>&1; echo $?)"
  for _p4i in '..' 'a..b' '-x' '.x' 'a b' 'a*' 'a.lock' 'a//b' ''; do
    _p4t_remote=$_p4i
    _p4t_eq "RM07: [$_p4i] gates to an empty remote, rc 1, one stderr line" "|1|1" \
      "$(kit_gate_remote /tgt 2>/dev/null)|$(kit_gate_remote /tgt > /dev/null 2>&1; echo $?)|$(kit_gate_remote /tgt 2>&1 > /dev/null | grep -c .)"
    kit_remote_name_ok "$_p4i"; _p4t_r=$?
    _p4t_eq "RM08: kit_remote_name_ok refuses [$_p4i]" 1 "$_p4t_r"
  done
  kit_remote_name_ok team/up; _p4t_r=$?
  _p4t_eq "RM08: kit_remote_name_ok passes team/up" 0 "$_p4t_r"
  _p4t_remote='zz9*q'
  kit_gate_remote /tgt > /dev/null 2> "$_p4t_d/rm09.err"; _p4t_r=$?
  _p4t_o=$(cat "$_p4t_d/rm09.err")
  case "$_p4t_o" in *'zz9*q'*) _p4t_raw=raw-name-printed ;; *) _p4t_raw=name-withheld ;; esac
  _p4t_eq "RM09: a refused name returns 1 and its stderr never holds the raw name" "1|name-withheld" "$_p4t_r|$_p4t_raw"
  KIT_REMOTE_FN=kit_remote
}
# _p4t_cp <label> <path> <want rc> — the literal form, then the upper-case form
_p4t_cp() {
  kit_contrib_cp_path "$2"; _p4t_r=$?
  _p4t_eq "$1 [$2]" "$3" "$_p4t_r"
  _p4t_up=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')
  kit_contrib_cp_path "$_p4t_up"; _p4t_r=$?
  _p4t_eq "$1 upper [$_p4t_up]" "$3" "$_p4t_r"
}
_p4t_cp_cells() {
  while IFS= read -r _p4i; do _p4t_cp CP-IN "$_p4i" 0; done <<'EOF'
.github/workflows/ci.yml
.github/CODEOWNERS
CODEOWNERS
docs/CODEOWNERS
CLAUDE.md
sub/dir/CLAUDE.md
AGENTS.md
pkg/AGENTS.md
GEMINI.md
pkg/GEMINI.md
.claude/settings.json
.claude/hooks/x.sh
.cursor/rules/x.mdc
.cursorrules
REQUIRED-CHECKS.md
.kit/dials.conf
.gitlab-ci.yml
.circleci/config.yml
Jenkinsfile
azure-pipelines.yml
bitbucket-pipelines.yml
.buildkite/pipeline.yml
.gitlab/x.yml
.gitmodules
.husky/pre-commit
.pre-commit-config.yaml
EOF
  while IFS= read -r _p4i; do _p4t_cp CP-OUT "$_p4i" 1; done <<'EOF'
scripts/deploy.sh
conformance/x.sh
skills/a/SKILL.md
adapters/x
agents/x.agent.md
profiles/x.md
.gemini/x
src/app.js
README.md
sub/.claude/x
sub/.cursor/x
sub/.cursorrules
docs/REQUIRED-CHECKS.md
sub/Jenkinsfile
.github-x/y
EOF
}
# _p4t_key <label> <url> <want key|REFUSE>
_p4t_key() {
  if _p4t_k=$(kit_repo_key "$2"); then _p4t_r=0; else _p4t_r=1; fi
  if [ "$3" = REFUSE ]; then _p4t_eq "$1 refuses [$2]" "1|" "$_p4t_r|$_p4t_k"; else _p4t_eq "$1 [$2]" "0|$3" "$_p4t_r|$_p4t_k"; fi
}
_p4t_key_cells() {
  _p4t_key KEY01 https://github.com/o/r.git github.com/o/r
  _p4t_key KEY02 https://github.com/o/r github.com/o/r
  _p4t_key KEY03 git@github.com:o/r.git github.com/o/r
  _p4t_key KEY04 ssh://git@github.com/o/r.git github.com/o/r
  _p4t_key KEY05 https://GitHub.COM/Org/Repo.git github.com/Org/Repo
  _p4t_key KEY06 https://h.example/g/sub/r.git h.example/g/sub/r
  _p4t_key KEY07 https://h/o/r/ h/o/r
  for _p4i in 'https://h/o/../r' 'https://h/o/./r' 'https://h/.hid/r' 'https://h/o/.r' 'https://h/o/r%20x' 'https://h/o/r x' 'https://h/o/r;id' 'https://h/o//r' \
              'https://h/' 'https://h' '' 'git@h:/abs/r' 'git@h:o/../r' 'https://u@h/o/r' 'file:///srv/r' 'h:o/..' 'https://h/o/r|x' 'https://h/o/.git' 'https:///o/r'; do
    _p4t_key KEY-BAD "$_p4i" REFUSE
  done
  _p4t_key KEY-BAD 'https://h/o/r$x' REFUSE
}
# fixtures for kit_sensitive_globs: a target dir, a home, a 0700 key directory, and the stubs
_p4t_sgfix() {
  _p4t_tgt=$_p4t_d/$1/tgt; _p4t_home=$_p4t_d/$1/home
  _p4t_kd=$_p4t_home/.sparkwright/repos/github.com/o/r
  mkdir -p "$_p4t_tgt" "$_p4t_kd" && chmod 700 "$_p4t_kd"
  _p4t_url=https://github.com/o/r.git; _p4t_urlrc=0
  KIT_HOME_FN=_p4t_stub_home; KIT_REMOTE_URL_FN=_p4t_stub_url
}
# shellcheck disable=SC2059
_p4t_sgfile() { printf "$1" > "$_p4t_kd/sensitive-paths.conf"; }
# _p4t_sg <label> <want state|HEX> <want key> <want globs>
_p4t_sg() {
  kit_sensitive_globs "$_p4t_tgt" team > "$_p4t_d/sg.out" 2> "$_p4t_d/sg.err"; _p4t_r=$?
  _p4t_st=$KIT_SENS_STATE
  if [ "$2" = HEX ] && [ "${#_p4t_st}" -eq 64 ]; then case "$_p4t_st" in *[!0-9a-f]*) ;; *) _p4t_st=HEX ;; esac; fi
  _p4t_eq "$1" "0|$2|$3|$4" "$_p4t_r|$_p4t_st|$KIT_SENS_KEY|$(cat "$_p4t_d/sg.out")"
}
_p4t_sgerr() {
  if [ -s "$_p4t_d/sg.err" ] && ! grep -F -q "$_p4t_home" "$_p4t_d/sg.err"; then _kmt_ok "$1: stderr says the file is ignored, and names no path"; else _kmt_bad "$1: stderr empty or names a path"; fi
}
_p4t_sgquiet() { if [ ! -s "$_p4t_d/sg.err" ]; then _kmt_ok "$1: silent"; else _kmt_bad "$1: stderr not empty"; fi; }
# _p4t_sgbad <label> <printf format> — a file that must be set aside whole
_p4t_sgbad() { _p4t_sgfix "$1"; _p4t_sgfile "$2"; _p4t_sg "$1" ABSENT github.com/o/r ""; _p4t_sgerr "$1"; }
_p4t_sg_cells() {
  _p4t_sgfix SG01; _p4t_sg SG01-absent-file ABSENT github.com/o/r ""; _p4t_sgquiet SG01
  _p4t_sgfix SG02; rm -rf "$_p4t_d/SG02/home/.sparkwright"; _p4t_sg SG02-absent-dir ABSENT github.com/o/r ""; _p4t_sgquiet SG02
  _p4t_sgfix SG03; _p4t_sgfile '# team list\n\nbilling/*\n*.secret\ndocs/**/x\n'
  _p4t_sg SG03-present HEX github.com/o/r "billing/*${_nl}*.secret${_nl}docs/**/x"; _p4t_sgquiet SG03
  _p4t_eq "SG03: KIT_SENS_GLOBS is the same list" "billing/*${_nl}*.secret${_nl}docs/**/x" "$KIT_SENS_GLOBS"
  _p4t_eq "SG03: the state is the file's sha256" "$(_p4_sha256 "$_p4t_kd/sensitive-paths.conf")" "$KIT_SENS_STATE"
  _p4t_sgfix SG04; _p4t_sgfile 'abc'
  _p4t_sg SG04-sha256-of-abc ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad github.com/o/r abc
  _p4t_sgfix SG05; _p4t_sgfile ''
  _p4t_sg SG05-empty-file-sha256 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 github.com/o/r ""
  _p4t_sgbad SG06 'billing/*\nb\001c\n'
  _p4t_sgbad SG07 '# fine\n\t# tab\n'
  _p4t_sgbad SG08 'billing/*\na\000b\n'
  _p4t_sgbad SG09 'billing/*\n/abs/x\n'
  _p4t_sgbad SG10 'billing/*\na/../b\n'
  _p4t_sgbad SG11 'billing/*\n..\n'
  _p4t_sgbad SG12 'billing/*\na b\n'
  _p4t_sgbad SG13 'billing/*\na[1]\n'
  _p4t_sgbad SG14 'billing/*\n$x\n'
  _p4t_sgbad SG15 'billing/*\na;b\n'
  _p4t_sgbad SG16 'billing/*\r\n'
  _p4t_sgbad SG17 'billing/*\na\\b\n'
  _p4t_sgfix SG18; _p4t_sgfile 'billing/*\n'; chmod 755 "$_p4t_kd"
  _p4t_sg SG18-dir-mode-755 ABSENT github.com/o/r ""; _p4t_sgerr SG18
  _p4t_sgfix SG19; _p4t_sgfile 'billing/*\n'; chmod 750 "$_p4t_kd"
  _p4t_sg SG19-dir-mode-750 ABSENT github.com/o/r ""; _p4t_sgerr SG19
  _p4t_sgfix SG20; _p4t_home=$_p4t_tgt/h; _p4t_kd=$_p4t_home/.sparkwright/repos/github.com/o/r
  mkdir -p "$_p4t_kd" && chmod 700 "$_p4t_kd"; _p4t_sgfile 'billing/*\n'
  _p4t_sg SG20-dir-under-the-clone ABSENT github.com/o/r ""; _p4t_sgerr SG20
  _p4t_sgfix SG21; rm -rf "$_p4t_kd"; mkdir -p "$_p4t_d/SG21/real"; chmod 700 "$_p4t_d/SG21/real"; printf 'a/*\n' > "$_p4t_d/SG21/real/sensitive-paths.conf"
  ln -s "$_p4t_d/SG21/real" "$_p4t_kd"
  _p4t_sg SG21-dir-is-a-symlink ABSENT github.com/o/r ""; _p4t_sgerr SG21
  _p4t_sgfix SG22; printf 'a/*\n' > "$_p4t_d/SG22/file.conf"; ln -s "$_p4t_d/SG22/file.conf" "$_p4t_kd/sensitive-paths.conf"
  _p4t_sg SG22-file-is-a-symlink ABSENT github.com/o/r ""; _p4t_sgerr SG22
  _p4t_sgfix SG23; _p4t_sgfile 'billing/*\n'; _p4t_urlrc=3; _p4t_url=
  _p4t_sg SG23-no-url-exit-3 ABSENT '<invalid>' ""
  _p4t_sgfix SG24; _p4t_sgfile 'billing/*\n'; KIT_REMOTE_URL_FN=_p4t_no_such_function
  _p4t_sg SG24-no-remote-url-function ABSENT '<invalid>' ""
  _p4t_sgfix SG25; _p4t_sgfile 'billing/*\n'; _p4t_url=https://h/o/../r
  _p4t_sg SG25-a-refused-key ABSENT '<invalid>' ""
  _p4t_sgfix SG26; _p4t_sgfile 'billing/*\n'; KIT_HOME_FN=_p4t_stub_nohome
  _p4t_sg SG26-no-home ABSENT github.com/o/r ""; _p4t_sgerr SG26
  _p4t_sgfix SG27; _p4t_sgfile 'billing/*\n'; : > "$_p4t_d/url.args"
  _p4t_sg SG27-present HEX github.com/o/r "billing/*"
  _p4t_eq "SG27: the URL is read for the given remote" team "$(cat "$_p4t_d/url.args")"
  : > "$_p4t_d/url.args"; kit_sensitive_globs "$_p4t_tgt" '' > "$_p4t_d/sg.out" 2>&1
  _p4t_eq "SG28: an empty remote is no key, and no URL read" "ABSENT|<invalid>|0|" "$KIT_SENS_STATE|$KIT_SENS_KEY|$(grep -c . "$_p4t_d/url.args")|$(cat "$_p4t_d/sg.out")"
}
# _p4t_to <label> <path> <want rc> <want stdout>
_p4t_to() {
  kit_target_ok "$2" > "$_p4t_d/to.out" 2> "$_p4t_d/to.err"; _p4t_r=$?
  _p4t_eq "$1" "$3|$4" "$_p4t_r|$(cat "$_p4t_d/to.out")"
  if [ "$3" -eq 2 ]; then _p4t_eq "$1: one stderr line" 1 "$(grep -c . "$_p4t_d/to.err")"; fi
}
_p4t_to_cells() {
  _p4t_repo "$_p4t_d/to/repo" a.txt; mkdir -p "$_p4t_d/to/repo/sub" "$_p4t_d/to/plain"
  ln -s "$_p4t_d/to/repo/sub" "$_p4t_d/to/lnk-sub"; ln -s "$_p4t_d/to/repo" "$_p4t_d/to/lnk-top"
  _p4t_to TO01-good-toplevel "$_p4t_d/to/repo" 0 "$_p4t_d/to/repo"
  _p4t_to TO02-relative repo 2 ""
  _p4t_to TO03-dot-relative ./repo 2 ""
  _p4t_to TO04-empty "" 2 ""
  _p4t_to TO05-not-a-repo "$_p4t_d/to/plain" 2 ""
  _p4t_to TO06-subdirectory "$_p4t_d/to/repo/sub" 2 ""
  _p4t_to TO07-symlink-to-a-subdirectory "$_p4t_d/to/lnk-sub" 2 ""
  _p4t_to TO08-symlink-to-the-toplevel "$_p4t_d/to/lnk-top" 0 "$_p4t_d/to/repo"
  _p4t_to TO09-missing "$_p4t_d/to/nope" 2 ""
  _p4t_to TO10-a-file "$_p4t_d/to/repo/a.txt" 2 ""
}
# _p4t_hk <label> <dir> <want rc>
_p4t_hk() { kit_target_has_kit "$2"; _p4t_r=$?; _p4t_eq "$1" "$3" "$_p4t_r"; }
_p4t_hk_cells() {
  _p4t_repo "$_p4t_d/hk/both" .claude/hooks/guard-core.sh REQUIRED-CHECKS.md; _p4t_hk HK01-both-markers "$_p4t_d/hk/both" 0
  _p4t_repo "$_p4t_d/hk/g" .claude/hooks/guard-core.sh; _p4t_hk HK02-guard-core-only "$_p4t_d/hk/g" 1
  _p4t_repo "$_p4t_d/hk/r" REQUIRED-CHECKS.md; _p4t_hk HK03-required-checks-only "$_p4t_d/hk/r" 1
  _p4t_repo "$_p4t_d/hk/u" a.txt; mkdir -p "$_p4t_d/hk/u/.claude/hooks"; : > "$_p4t_d/hk/u/.claude/hooks/guard-core.sh"; : > "$_p4t_d/hk/u/REQUIRED-CHECKS.md"
  _p4t_hk HK04-untracked-markers "$_p4t_d/hk/u" 1
  _p4t_repo "$_p4t_d/hk/n" a.txt; _p4t_hk HK05-no-markers "$_p4t_d/hk/n" 1
  _p4t_hk HK06-empty-argument "" 1
  mkdir -p "$_p4t_d/hk/plain"; _p4t_hk HK07-not-a-repo "$_p4t_d/hk/plain" 1
}
_p4t_id_cells() {
  _p4t_sha=0123456789abcdef0123456789abcdef01234567; _p4t_abc=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
  KIT_REMOTE_URL_FN=_p4t_stub_url; _p4t_url=https://github.com/o/r.git; _p4t_urlrc=0
  KIT_SENS_STATE=$_p4t_abc; KIT_SENS_KEY=github.com/o/r
  _p4t_eq ID01-the-five-lines "target: /t${_nl}graded sha: $_p4t_sha${_nl}remote: https://github.com/o/r.git (team)${_nl}mode: contributor${_nl}team sensitive file: $_p4t_abc (key github.com/o/r)" \
    "$(kit_identity_lines /t "$_p4t_sha" contributor team)"
  KIT_SENS_STATE=ABSENT; KIT_SENS_KEY='<invalid>'
  _p4t_eq ID02-absent-no-key "team sensitive file: ABSENT (key <invalid>)" "$(kit_identity_lines /t "$_p4t_sha" union team | tail -n 1)"
  _p4t_urlrc=3
  _p4t_eq ID03-no-url "remote: <none> (team)" "$(kit_identity_lines /t "$_p4t_sha" union team | sed -n 3p)"
  _p4t_urlrc=0
  _p4t_eq ID06-no-remote "remote: <none> (<none>)" "$(kit_identity_lines /t "$_p4t_sha" union '' | sed -n 3p)"
  _p4t_eq ID04-control-bytes-are-rendered "target: /t?x" "$(kit_identity_lines "/t$(printf '\001')x" "$_p4t_sha" adopted team | sed -n 1p)"
  _p4t_eq ID05-a-newline-cannot-add-a-line 5 "$(kit_identity_lines /t "$_p4t_sha" "contributor${_nl}mode: adopted" team | grep -c .)"
}
_kmt_p4a_cells() {
  _km_ch
  _p4t_d=$_kmt_tmp/p4a
  if ! mkdir -p "$_p4t_d"; then _kmt_bad "P4A00: no scratch dir"; return 0; fi
  _p4t_d=$(cd "$_p4t_d" && pwd -P)
  _p4t_gm_cells; _p4t_cp_cells; _p4t_key_cells; _p4t_sg_cells; _p4t_to_cells; _p4t_hk_cells; _p4t_id_cells
  KIT_MODE_FN=kit_mode; KIT_REMOTE_FN=kit_remote; KIT_REMOTE_URL_FN=kit_remote_url; KIT_HOME_FN=_p4_home
  rm -rf "$_p4t_d"
}
# ---- P4b-1 (SWAS-1297) selftest cells (called from _kmt_run by one line): they reuse P4a-1's stubs and _p4t_sgfix; fixtures under their own scratch dir ----
_p4bt_abc=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
_p4bt_empty=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
_p4bt_cp_append() { cp -P -- "$1" "$2" && printf 'x' >> "$2"; }
# _p4bt_has <label> <file> <text> / _p4bt_lacks — the file holds (or lacks) the text
_p4bt_has() { if grep -F -q -- "$3" "$2"; then _kmt_ok "$1"; else _kmt_bad "$1 (missing [$3])"; fi; }
_p4bt_lacks() { if grep -F -q -- "$3" "$2"; then _kmt_bad "$1 (found [$3])"; else _kmt_ok "$1"; fi; }
# _p4bt_rc <label> <want rc> <command...>
_p4bt_rc() { _p4bl=$1; _p4bw=$2; shift 2; "$@" > /dev/null 2>&1; _p4t_r=$?; _p4t_eq "$_p4bl" "$_p4bw" "$_p4t_r"; }
_p4bt_rdcall() { kit_records_dir "$_p4t_tgt" "$1" > "$_p4t_d/rd.out" 2> "$_p4t_d/rd.err"; _p4t_r=$?; }
# _p4bt_rdbad <label> — rc 1, stdout empty, one stderr line, and no path in it
_p4bt_rdbad() {
  _p4t_eq "$1: rc 1, no stdout, one stderr line" "1||1" "$_p4t_r|$(cat "$_p4t_d/rd.out")|$(grep -c . "$_p4t_d/rd.err")"
  _p4bt_lacks "$1: the stderr line names no path" "$_p4t_d/rd.err" "$_p4t_d"
}
_p4bt_rd_cells() {
  _p4t_sgfix RD01; mkdir "$_p4t_kd/records"; _p4bt_rdcall team
  _p4t_eq "RD01-good: rc 0, the records path, silent" "0|$_p4t_kd/records|0" "$_p4t_r|$(cat "$_p4t_d/rd.out")|$(grep -c . "$_p4t_d/rd.err")"
  _p4t_sgfix RD02; mkdir "$_p4t_kd/records"; _p4t_urlrc=3; _p4t_url=; _p4bt_rdcall team; _p4bt_rdbad RD02-no-key
  _p4t_sgfix RD03; mkdir "$_p4t_kd/records"; chmod 755 "$_p4t_kd"; _p4bt_rdcall team; _p4bt_rdbad RD03-root-not-0700
  _p4t_sgfix RD04; mkdir -p "$_p4t_d/RD04/real"; chmod 700 "$_p4t_d/RD04/real"; ln -s "$_p4t_d/RD04/real" "$_p4t_kd/records"; _p4bt_rdcall team; _p4bt_rdbad RD04-records-symlink
  _p4t_sgfix RD05; _p4t_home=$_p4t_tgt/h; _p4t_kd=$_p4t_home/.sparkwright/repos/github.com/o/r; mkdir -p "$_p4t_kd/records"; chmod 700 "$_p4t_kd"
  _p4bt_rdcall team; _p4bt_rdbad RD05-under-target
  _p4t_sgfix RD06; mkdir "$_p4t_kd/records"; KIT_HOME_FN=_p4t_stub_nohome; _p4bt_rdcall team; _p4bt_rdbad RD06-no-home
  _p4t_sgfix RD07; mkdir "$_p4t_kd/records"; : > "$_p4t_d/url.args"; _p4bt_rdcall ''; _p4bt_rdbad RD07-no-remote
  _p4t_eq "RD07: no URL was read" 0 "$(grep -c . "$_p4t_d/url.args")"
  _p4t_sgfix RD08; mkdir "$_p4t_kd/records"; _p4t_url=https://github.com/o/other.git; _p4bt_rdcall team; _p4bt_rdbad RD08-rewritten-remote
  _p4bt_has "RD08: another URL is another key, so an empty dir" "$_p4t_d/rd.err" "no records dir"
  _p4t_sgfix RD09; _p4bt_rdcall team; _p4bt_rdbad RD09-absent-records; _p4bt_has "RD09: says no records dir" "$_p4t_d/rd.err" "no records dir"
}
_p4bt_sh_cells() {
  mkdir -p "$_p4t_d/SH"; printf 'abc' > "$_p4t_d/SH/abc"; : > "$_p4t_d/SH/empty"
  _p4t_eq SH01-abc "$_p4bt_abc" "$(kit_sha256 "$_p4t_d/SH/abc")"
  _p4t_eq SH02-empty "$_p4bt_empty" "$(kit_sha256 "$_p4t_d/SH/empty")"
}
_p4bt_hv_cells() {
  _p4bt_rc HV01-lower-64-hex 0 kit_hash_value_ok "sha256:$_p4bt_abc"
  _p4bt_rc HV02-upper-case 1 kit_hash_value_ok "sha256:$(printf '%s' "$_p4bt_abc" | tr 'a-f' 'A-F')"
  _p4bt_rc HV03-63-hex 1 kit_hash_value_ok "sha256:${_p4bt_abc#?}"
  _p4bt_rc HV04-trailing-space 1 kit_hash_value_ok "sha256:$_p4bt_abc "
  _p4bt_rc HV05-sha512 1 kit_hash_value_ok "sha512:$_p4bt_abc"
  _p4bt_rc HV06-tree-path 1 kit_hash_value_ok docs/plans/x.md
  _p4bt_rc HV07-65-hex 1 kit_hash_value_ok "sha256:${_p4bt_abc}a"
  _p4bt_rc HV08-empty 1 kit_hash_value_ok ''
}
# _p4bt_bp <label> <want rc> <want P> <want hex> <want name> <value>
_p4bt_bp() { kit_basis_parse "$6"; _p4t_r=$?; _p4t_eq "$1" "$2|$3|$4|$5" "$_p4t_r|$KB_P|$KB_HEX|$KB_NAME"; }
_p4bt_bp_cells() {
  _p4bt_bp BP01-plain 0 '' "$_p4bt_abc" a.md "sha256:$_p4bt_abc design/a.md"
  _p4bt_bp BP02-inherited 0 abc1234 "$_p4bt_abc" b-1.md "abc1234:sha256:$_p4bt_abc design/b-1.md"
  _p4bt_bp BP03-plans-dir 1 '' '' '' "sha256:$_p4bt_abc plans/a.md"
  _p4bt_bp BP04-dotdot 1 '' '' '' "sha256:$_p4bt_abc design/../a.md"
  _p4bt_bp BP05-two-spaces 1 '' '' '' "sha256:$_p4bt_abc  design/a.md"
  _p4bt_bp BP06-dot-name 1 '' '' '' "sha256:$_p4bt_abc design/.a.md"
  _p4bt_bp BP07-no-md 1 '' '' '' "sha256:$_p4bt_abc design/a.txt"
  _p4bt_bp BP08-P-too-short 1 '' '' '' "abc123:sha256:$_p4bt_abc design/a.md"
  _p4bt_bp BP09-P-not-hex 1 '' '' '' "xyz1234:sha256:$_p4bt_abc design/a.md"
  _p4bt_bp BP10-upper-hash 1 '' '' '' "sha256:$(printf '%s' "$_p4bt_abc" | tr 'a-f' 'A-F') design/a.md"
}
# _p4bt_er <label> <want rc> <want line count> <value> — kit_errata_parse (plan errata PE2)
_p4bt_er() { _p4bv=$(kit_errata_parse "$4"); _p4t_r=$?; _p4t_eq "$1" "$2|$3" "$_p4t_r|$(printf '%s' "$_p4bv" | grep -c .)"; }
_p4bt_er_cells() {
  _p4bt_e1="sha256:$_p4bt_abc design/a.md"; _p4bt_e2="sha256:$_p4bt_empty design/b.md"
  _p4bt_er ER01-one 0 1 "$_p4bt_e1"
  _p4bt_er ER02-two 0 2 "$_p4bt_e1,$_p4bt_e2"
  _p4bt_er ER03-duplicate 1 0 "$_p4bt_e1,$_p4bt_e1"
  _p4bt_er ER04-space-after-comma 1 0 "$_p4bt_e1, $_p4bt_e2"
  _p4bt_er ER05-bad-entry 1 0 "$_p4bt_e1,sha256:xyz design/b.md"
  _p4bt_er ER06-inherited-form 1 0 "abc1234:$_p4bt_e1"
  _p4bt_er ER07-empty-entry 1 0 "$_p4bt_e1,,$_p4bt_e2"
  _p4bt_er ER08-trailing-comma 1 0 "$_p4bt_e1,"
  _p4bt_er ER09-empty 1 0 ''
  _p4bt_n=1; _p4bt_l=
  while [ "$_p4bt_n" -le 16 ]; do _p4bt_l=${_p4bt_l:+$_p4bt_l,}"sha256:$_p4bt_abc design/e$_p4bt_n.md"; _p4bt_n=$((_p4bt_n+1)); done
  _p4bt_er ER10-sixteen 0 16 "$_p4bt_l"
  _p4bt_er ER11-seventeen 1 0 "$_p4bt_l,sha256:$_p4bt_abc design/e17.md"
}
# fixtures for the lookups: <dir>/<label>/design (the records dir under test) and <dir>/<label>/tmp
_p4bt_fx() { _p4bt_dir=$_p4t_d/$1/design; _p4bt_tmp=$_p4t_d/$1/tmp; _p4bt_cap=1048576; mkdir -p "$_p4bt_dir" "$_p4bt_tmp"; }
_p4bt_put() { printf '%s' "$2" > "$_p4bt_dir/$1"; }
_p4bt_many() { _p4bt_i=1; while [ "$_p4bt_i" -le "$1" ]; do _p4bt_put "f$_p4bt_i.md" "n$_p4bt_i"; _p4bt_i=$((_p4bt_i+1)); done; }
_p4bt_lk() { kit_record_by_hash "$_p4bt_dir" "$_p4bt_abc" "$_p4bt_cap" "$_p4bt_tmp" > "$_p4t_d/lk.out" 2> "$_p4t_d/lk.err"; _p4t_r=$?; }
_p4bt_nm() { kit_record_named "$_p4bt_dir" "$1" "$2" "$_p4bt_cap" "$_p4bt_tmp" > "$_p4t_d/lk.out" 2> "$_p4t_d/lk.err"; _p4t_r=$?; }
# _p4bt_hit <label> <source file> — rc 0, one line, a path under <tmp> whose bytes equal the source's
_p4bt_hit() {
  _p4t_eq "$1: rc 0, one stdout line" "0|1" "$_p4t_r|$(grep -c . "$_p4t_d/lk.out")"
  _p4bt_o=$(cat "$_p4t_d/lk.out")
  case "$_p4bt_o" in "$_p4bt_tmp"/*) _kmt_ok "$1: the path is under the scratch dir" ;; *) _kmt_bad "$1: the path [$_p4bt_o] is not under the scratch dir" ;; esac
  if cmp -s "$_p4bt_o" "$2"; then _kmt_ok "$1: the copy's bytes equal the source's"; else _kmt_bad "$1: the copy differs from the source"; fi
}
# _p4bt_miss <label> — rc 1, no stdout
_p4bt_miss() { _p4t_eq "$1: rc 1, no stdout" "1|0" "$_p4t_r|$(grep -c . "$_p4t_d/lk.out")"; }
_p4bt_rbh_cells() {
  _p4bt_fx RBH01; _p4bt_put a.md abc; _p4bt_put b.md xyz; _p4bt_lk; _p4bt_hit RBH01-one-match "$_p4bt_dir/a.md"
  _p4bt_fx RBH02; _p4bt_put b.md xyz; _p4bt_lk; _p4bt_miss RBH02-zero; _p4bt_has "RBH02: the stderr names the hash" "$_p4t_d/lk.err" "$_p4bt_abc"
  _p4bt_fx RBH03; _p4bt_put a.md abc; _p4bt_put b.md abc; _p4bt_lk; _p4bt_miss RBH03-duplicate
  _p4bt_has "RBH03: names the first file" "$_p4t_d/lk.err" "a.md"; _p4bt_has "RBH03: names the second file" "$_p4t_d/lk.err" "b.md"
  _p4bt_fx RBH04; printf 'abc' > "$_p4t_d/RBH04/ext.md"; ln -s "$_p4t_d/RBH04/ext.md" "$_p4bt_dir/l.md"; _p4bt_lk; _p4bt_miss RBH04-symlink
  _p4bt_fx RBH05; mkdir "$_p4bt_dir/x.md"; _p4bt_lk; _p4bt_miss RBH05-subdir
  _p4bt_put ok.md abc; _p4bt_lk; _p4bt_hit RBH05-control-subdir-skipped-file-found "$_p4bt_dir/ok.md"
  _p4bt_fx RBH06; _p4bt_put .h.md abc; _p4bt_put 'a b.md' abc; _p4bt_put x.txt abc; _p4bt_lk; _p4bt_miss RBH06-bad-names
  _p4bt_put ok.md abc; _p4bt_lk; _p4bt_hit RBH06-control-ok-name-matches-alone "$_p4bt_dir/ok.md"
  _p4bt_fx RBH07; _p4bt_put a.md abc; _p4bt_cap=2; _p4bt_lk; _p4bt_miss RBH07-over-cap
  _p4bt_cap=3; _p4bt_lk; _p4bt_hit RBH07-control-at-cap "$_p4bt_dir/a.md"
  _p4bt_fx RBH08; _p4bt_many 200; _p4bt_put m.md abc; _p4bt_lk; _p4bt_miss RBH08-201
  _p4bt_has "RBH08: the prune sentence" "$_p4t_d/lk.err" "holds more than 200 files; move old ones out"
  _p4bt_fx RBH08b; _p4bt_many 198; _p4bt_put m.md abc; _p4bt_put x.txt q; _p4bt_put y.txt q; _p4bt_lk; _p4bt_miss RBH08b-bad-names-count-toward-200
  _p4bt_fx RBH09; _p4bt_many 199; _p4bt_put m.md abc; _p4bt_lk; _p4bt_hit RBH09-200 "$_p4bt_dir/m.md"
  _p4bt_fx RBH10; _p4bt_put a.md abc; KIT_COPY_FN=_p4bt_cp_append; _p4bt_lk; _p4bt_miss RBH10-copy-hashed
  KIT_COPY_FN=_p4b_cp; _p4bt_lk; _p4bt_hit RBH10-control-default-copy "$_p4bt_dir/a.md"
  _p4bt_fx RBH11; rm -rf "$_p4bt_dir"; mkdir "$_p4t_d/RBH11/real"; printf 'abc' > "$_p4t_d/RBH11/real/a.md"; ln -s "$_p4t_d/RBH11/real" "$_p4bt_dir"
  _p4bt_lk; _p4bt_miss RBH11-dir-symlink; _p4bt_has "RBH11: names the rule" "$_p4t_d/lk.err" "not a real directory"
  _p4bt_fx RBH12
  if command -v mkfifo > /dev/null 2>&1 && mkfifo "$_p4bt_dir/f.md" 2> /dev/null; then
    _p4bt_put ok.md abc; _p4bt_lk; _p4bt_hit RBH12-fifo-skipped-lookup-returns "$_p4bt_dir/ok.md"
  else _kmt_ok "RBH12-fifo: mkfifo is absent here, so the cell is skipped (disclosed)"; fi
  _p4bt_fx RBH13; _p4bt_put a.md abc; kit_record_by_hash "$_p4bt_dir" "${_p4bt_abc}A" "$_p4bt_cap" "$_p4bt_tmp" > "$_p4t_d/lk.out" 2> /dev/null; _p4t_r=$?
  _p4bt_miss RBH13-malformed-hash
}
_p4bt_rbn_cells() {
  _p4bt_fx RBN01; _p4bt_put a.md abc; _p4bt_nm a.md "$_p4bt_abc"; _p4bt_hit RBN01-good "$_p4bt_dir/a.md"
  _p4bt_fx RBN02; printf 'abc' > "$_p4t_d/RBN02/x.md"; _p4bt_nm ../x.md "$_p4bt_abc"; _p4bt_miss RBN02-dotdot-name
  _p4bt_fx RBN03; _p4bt_put a.md abc; _p4bt_nm a.md "$_p4bt_empty"; _p4bt_miss RBN03-hash-differs; _p4bt_has "RBN03: names the rule" "$_p4t_d/lk.err" "does not hash"
  _p4bt_fx RBN04; printf 'abc' > "$_p4t_d/RBN04/ext.md"; ln -s "$_p4t_d/RBN04/ext.md" "$_p4bt_dir/l.md"; _p4bt_nm l.md "$_p4bt_abc"; _p4bt_miss RBN04-symlink
  _p4bt_fx RBN05; _p4bt_nm a.md "$_p4bt_abc"; _p4bt_miss RBN05-absent
  _p4bt_fx RBN06; _p4bt_put a.md abc; _p4bt_cap=2; _p4bt_nm a.md "$_p4bt_abc"; _p4bt_miss RBN06-over-cap
  _p4bt_fx RBN07; _p4bt_put .a.md abc; _p4bt_nm .a.md "$_p4bt_abc"; _p4bt_miss RBN07-dot-name
}
_p4bt_seam_cells() {
  cp "$_kmt_self" "$_p4t_d/lib.sh"
  _p4t_eq "SEAM05: the environment cannot set KIT_COPY_FN" "_p4b_cp" \
    "$(KIT_COPY_FN=evil sh -c '. "$1"; printf "%s" "$KIT_COPY_FN"' sh "$_p4t_d/lib.sh")"
}
_kmt_p4b_cells() {
  _km_ch
  _p4t_d=$_kmt_tmp/p4b
  if ! mkdir -p "$_p4t_d"; then _kmt_bad "P4B00: no scratch dir"; return 0; fi
  _p4t_d=$(cd "$_p4t_d" && pwd -P)
  _p4bt_rd_cells; _p4bt_sh_cells; _p4bt_hv_cells; _p4bt_bp_cells; _p4bt_er_cells; _p4bt_rbh_cells; _p4bt_rbn_cells; _p4bt_seam_cells
  KIT_HOME_FN=_p4_home; KIT_REMOTE_URL_FN=kit_remote_url; KIT_COPY_FN=_p4b_cp
  rm -rf "$_p4t_d"
}
# ---- E7 cells R01-R07 (kit_remote) and U01-U04 (kit_remote_url): local git fixtures, no network. Each cell runs in a child sh that sourced the library under test ----
_kmt_ra() { _kmt_kg -C "$_kmt_rcl" remote add "$1" "$2"; }   # <name> <url>
_kmt_rc() { _kmt_kg -C "$_kmt_rcl" config "$@"; }
# _kmt_rrun <cell> <dir> — builds the cell's clone in <dir>/c and prints `out=[<stdout>] rc=<n> err=[<stderr>]` for the function under test
_kmt_rrun() {
  _km_ch; _kmt_rd=$2; _kmt_rcl=$_kmt_rd/c; _kmt_u1=https://example.test/o/r.git; _kmt_u2=https://example.test/o/f.git; : > "$_kmt_rd/global"
  GIT_CONFIG_GLOBAL=$_kmt_rd/global; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
  if ! _kmt_kg init -q "$_kmt_rcl"; then echo "fixture failed"; return 0; fi
  _kmt_rfn=kit_remote; _kmt_rar=
  case "$1" in
    R01) _kmt_ra origin "$_kmt_u1"; _kmt_ra fork "$_kmt_u2"; _kmt_rc remote.pushDefault fork ;;
    R02) _kmt_ra origin "$_kmt_u1"; _kmt_rc remote.pushDefault ghost ;;
    R03) _kmt_ra origin "$_kmt_u1"; _kmt_rc remote.pushDefault "$_kmt_u2" ;;
    R04) _kmt_ra upstream "$_kmt_u1" ;;
    R05) _kmt_ra origin "$_kmt_u1"; _kmt_ra upstream "$_kmt_u2"; _kmt_rc branch.main.remote upstream; _kmt_rc branch.main.pushRemote upstream ;;
    R06) _kmt_ra a "$_kmt_u1"; _kmt_ra b "$_kmt_u2" ;;
    R07) ;;
    U01) _kmt_rfn=kit_remote_url; _kmt_rar=origin; _kmt_ra origin "$_kmt_u1" ;;
    U02) _kmt_rfn=kit_remote_url; _kmt_rar=ghost; _kmt_ra origin "$_kmt_u1" ;;
    U03) _kmt_rfn=kit_remote_url; _kmt_rar=origin; _kmt_ra origin "$_kmt_u1"; _kmt_rc --add remote.origin.pushurl "$_kmt_u1"; _kmt_rc --add remote.origin.pushurl "$_kmt_u2" ;;
    U04) _kmt_rfn=kit_remote_url; _kmt_rar=origin; _kmt_ra origin http://example.test/o/r.git ;;
    *) echo "NO SUCH CELL $1"; return 0 ;;
  esac
  _kmt_ro=$("$_kmt_rfn" "$_kmt_rcl" $_kmt_rar 2> "$_kmt_rd/err"); _kmt_rq=$?
  printf 'out=[%s] rc=%s err=[%s]\n' "$_kmt_ro" "$_kmt_rq" "$(cat "$_kmt_rd/err")"
}
# _kmt_rwant <cell> — the wanted line, with the refusal sentences spelled out here (not read from the library)
_kmt_rwant() {
  case "$1" in
    R01) echo 'out=[fork] rc=0 err=[]' ;;
    R02|R03) echo 'out=[] rc=3 err=[kit_remote: remote.pushDefault is not the exact name of a remote here; set it to the team remote: git config remote.pushDefault <team remote>]' ;;
    R04) echo 'out=[upstream] rc=0 err=[]' ;;
    R05) echo 'out=[origin] rc=0 err=[]' ;;
    R06) echo 'out=[] rc=3 err=[kit_remote: more than one remote is named here and none is origin; set the team remote: git config remote.pushDefault <team remote>]' ;;
    R07) echo 'out=[] rc=3 err=[kit_remote: no git remote is named here; add the team remote by name: git remote add origin <url>]' ;;
    U01) echo 'out=[https://example.test/o/r.git] rc=0 err=[]' ;;
    U02|U03|U04) echo 'out=[] rc=3 err=[]' ;;
    *) echo "NO SUCH CELL $1" ;;
  esac
}
# _kmt_rres <lib> <cell> <n> — prints the got line; the child sourced <lib> with no repository variable set
_kmt_rres() {
  _kmt_rdir=$_kmt_tmp/r-$3; mkdir -p "$_kmt_rdir" || { echo "fixture failed"; return 0; }
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_EXEC_PATH -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS -u GIT_CEILING_DIRECTORIES \
    sh -c '. "$1"; _kmt_rrun "$2" "$3"' sh "$1" "$2" "$_kmt_rdir" 2>/dev/null
}
_kmt_rcell() {   # <cell>
  _kmt_rn=$((_kmt_rn+1)); _kmt_rg=$(_kmt_rres "$_kmt_rlib" "$1" "$_kmt_rn"); _kmt_rw=$(_kmt_rwant "$1")
  if [ "$_kmt_rg" = "$_kmt_rw" ]; then _kmt_ok "$1 -> $_kmt_rw"; else _kmt_bad "$1 (want [$_kmt_rw] got [$_kmt_rg])"; fi
}
# _kmt_rmut <label> <tag> <sed-command> <cell>... — killed when a cell's line differs from its want and every cell still ran to an `out= rc= err=` line
_kmt_rmut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/rmut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  _mk=0
  for _mc in "$@"; do
    _kmt_rn=$((_kmt_rn+1)); _mg=$(_kmt_rres "$_md/kit-mode-lib.sh" "$_mc" "$_kmt_rn")
    case "$_mg" in "out=["*"] rc="[0-9]*" err=["*"]") ;; *) _kmt_bad "M-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0 ;; esac
    if [ "$_mg" != "$(_kmt_rwant "$_mc")" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
_kmt_rcells() {
  _km_ch; _kmt_rn=0; _kmt_rlib=$_kmt_tmp/rlib/kit-mode-lib.sh; mkdir -p "$_kmt_tmp/rlib"; cp "$_kmt_self" "$_kmt_rlib"
  for _i in R01 R02 R03 R04 R05 R06 R07 U01 U02 U03 U04; do _kmt_rcell "$_i"; done
  _kmt_rmut PUSHDEFAULT-FALLS-THROUGH PDFALL 's/exit 3/:/' R02 R03
  _kmt_rmut SECOND-PUSH-URL-ACCEPTED URL2 's/.*/_kuv=${_kuv%%"$_nl"*}/' U03
}
# ---- P4a-2 cells KL-1..KL-12: the local reading against local git fixtures (no network). Like the K cells, they run a COPY of the library whose URL scheme
# check is relaxed at the line tagged MUT-PATHURL-FIXTURE (fixture-only; KL-9 uses the real library, KL-9b pins the copy to it). Each cell builds its own fixture dir.
# _kmt_lclone <src bare repo> <set|noset> — a clone of <src> fetched once; set also makes refs/remotes/origin/HEAD (git remote set-head), noset leaves it absent
_kmt_lclone() {
  _kmt_kclone "$_lc" "$1" && _kmt_kg -C "$_lc" fetch -q origin || return 1
  if [ "$2" = set ]; then _kmt_kg -C "$_lc" remote set-head origin main > /dev/null || return 1; fi
  # noset: a clone makes refs/remotes/origin/HEAD by itself, so the fixture deletes it (and checks it is gone)
  if [ "$2" = noset ]; then
    _kmt_kg -C "$_lc" remote set-head origin -d > /dev/null 2>&1 || :
    if _kmt_kg -C "$_lc" symbolic-ref -q refs/remotes/origin/HEAD > /dev/null 2>&1; then return 1; fi
  fi
  return 0
}
# _kmt_lsym — the source's REQUIRED-CHECKS.md becomes a symlink (S1's blob rule)
_kmt_lsym() {
  _lsw=$_ld/y.git.w
  rm -f "$_lsw/REQUIRED-CHECKS.md" && ln -s other.md "$_lsw/REQUIRED-CHECKS.md" && _kmt_kg -C "$_lsw" add -A \
    && _kmt_kg -C "$_lsw" commit -q -m s && _kmt_kg -C "$_lsw" push -q "$_ld/y.git" HEAD:refs/heads/main
}
# _kmt_lsetup <cell> — in the caller's subshell: builds the fixture and sets _ld _lc (clone) _lr (remote) _lfn (function) _lx (extra env) _lw (want)
_kmt_lsetup() {
  _ld=$_kmt_tmp/l-$_kmt_ln; mkdir -p "$_ld/t" || return 1
  _ld=$(cd "$_ld" && pwd -P) || return 1
  _lc=$_ld/c; _lr=origin; _lx=KM_NOOP=1; _lfn=kit_mode_local; _lw="adopted|0"; : > "$_ld/global"
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH GIT_SSH_COMMAND GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_INDEX_FILE GIT_TRACE GIT_CEILING_DIRECTORIES BOARD_CLAIM_REMOTE
  GIT_CONFIG_GLOBAL=$_ld/global; GIT_CONFIG_NOSYSTEM=1; TMPDIR=$_ld/t; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM TMPDIR
  _kmt_kbare "$_ld/y.git" y && _kmt_kbare "$_ld/n.git" n || return 1
  case "$1" in
    KL-1) _kmt_lclone "$_ld/y.git" set ;;
    KL-2) _kmt_lclone "$_ld/n.git" set; _lw="contributor definite|1" ;;
    KL-3) _kmt_lclone "$_ld/y.git" noset; _lw="contributor definite|1" ;;
    KL-4) _kmt_lsym && _kmt_lclone "$_ld/y.git" set; _lw="contributor definite|1" ;;
    KL-5) _kmt_lclone "$_ld/y.git" set && _kmt_kg -C "$_lc" remote set-url origin ssh://fixture.invalid/r.git || return 1
          mkdir "$_ld/bin"; : > "$_ld/sshrec"; printf '%s\n' '#!/bin/sh' "echo ssh >> \"$_ld/sshrec\"" 'exit 1' > "$_ld/bin/ssh"; chmod +x "$_ld/bin/ssh"
          PATH=$_ld/bin:$PATH; export PATH; _lw="adopted|0|ssh=0" ;;
    KL-6) _kmt_lclone "$_ld/y.git" set; _lx=GIT_DIR=/nonexistent; _lw="contributor unverified env|3" ;;
    KL-8) _kmt_lclone "$_ld/y.git" set && _kmt_kg -C "$_lc" fetch -q "$_ld/n.git" main:refs/heads/nm && _kmt_kg -C "$_lc" tag origin/main nm ;;   # a tag shaped like the tracking ref
    KL-9) _kmt_lclone "$_ld/y.git" set; _lw="contributor unverified url|3" ;;
    KL-10) _kmt_lclone "$_ld/y.git" set && printf '%s\n' 1111111111111111111111111111111111111111 > "$_lc/.git/refs/remotes/origin/main"; _lw="contributor definite|1" ;;   # a tracking ref whose commit is missing
    KL-14) _kmt_kg clone -q --filter=tree:0 "file://$_ld/y.git" "$_lc" > /dev/null 2>&1 \
             || { _kmt_lclone "$_ld/y.git" set && _kmt_kg -C "$_lc" config remote.origin.promisor true && _kmt_kg -C "$_lc" config extensions.partialClone origin; } || return 1
           _kmt_kg -C "$_lc" remote set-url origin ssh://fixture.invalid/r.git || return 1   # a partial clone: the answer is contributor definite and nothing reaches the network
           mkdir "$_ld/bin"; : > "$_ld/sshrec"; printf '%s\n' '#!/bin/sh' "echo ssh >> \"$_ld/sshrec\"" 'exit 1' > "$_ld/bin/ssh"; chmod +x "$_ld/bin/ssh"
           PATH=$_ld/bin:$PATH; export PATH; _lw="contributor definite|1|ssh=0" ;;
    KL-15) _kmt_lclone "$_ld/n.git" set && _kmt_kg -C "$_lc" fetch -q "$_ld/y.git" main:refs/heads/ym || return 1   # a replace ref swaps the contributor tracking commit for the marker-carrying one
           _kmt_kg -C "$_lc" replace "$(_kmt_kg -C "$_lc" rev-parse refs/remotes/origin/main)" "$(_kmt_kg -C "$_lc" rev-parse refs/heads/ym)" || return 1
           _lw="contributor definite|1" ;;
    KL-12a) _kmt_lclone "$_ld/y.git" set; _lfn=kit_gate_mode_local; _lw="adopted|0" ;;
    KL-12b) _kmt_lclone "$_ld/y.git" noset; _lfn=kit_gate_mode_local; _lw="contributor|0" ;;
    KL-12c) _kmt_lclone "$_ld/y.git" set; _lfn=kit_gate_mode_local; _lw="union|0" ;;
    *) _lw="NO SUCH CELL $1" ;;
  esac
}
# _kmt_lres <lib> <cell> — prints the got line, then the want line
_kmt_lres() (
  _kmt_lsetup "$2" || { echo "fixture failed"; echo "-"; exit 0; }
  _lg=$(env "$_lx" sh -c 'KM_LIB=$1; . "$1"; a=$($2 "$3" "$4"); r=$?; printf "%s|%s" "$a" "$r"' sh "$1" "$_lfn" "$_lc" "$_lr" < /dev/null 2>/dev/null)
  _lt=; if [ -f "$_ld/sshrec" ]; then _lt="|ssh=$(wc -l < "$_ld/sshrec" | tr -d ' ')"; fi
  printf '%s%s\n%s\n' "$_lg" "$_lt" "$_lw"
)
_kmt_lcell() {   # <cell> [lib]
  _kmt_ln=$((_kmt_ln+1)); _lres=$(_kmt_lres "${2:-$_kmt_llib}" "$1")
  _lgot=${_lres%%"$_nl"*}; _lwant=${_lres#*"$_nl"}
  if [ "$_lgot" = "$_lwant" ]; then _kmt_ok "$1 -> $_lwant"; else _kmt_bad "$1 (want [$_lwant] got [$_lgot])"; fi
}
# _kmt_lmut <label> <tag> <sed-command> <cell>... — killed when a cell's result differs from its want and the mutant still gave a valid answer
_kmt_lmut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/lmut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/m.sh"
  if cmp -s "$_kmt_self" "$_md/m.sh"; then _kmt_bad "M-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  sed '/# MUT-PATHURL-FIXTURE$/s/.*/return 0   # fixture only/' "$_md/m.sh" > "$_md/kit-mode-lib.sh"
  _mk=0
  for _mc in "$@"; do
    _kmt_ln=$((_kmt_ln+1)); _mr=$(_kmt_lres "$_md/kit-mode-lib.sh" "$_mc")
    _mg=${_mr%%"$_nl"*}; _mw=${_mr#*"$_nl"}; _mx=${_mg%%"|"*}
    case "$_mx" in
      adopted|contributor|union|'') ;;
      *) if ! kit_mode_valid_answer "$_mx"; then _kmt_bad "M-$_ml: the mutant gave no valid answer on $_mc"; return 0; fi ;;
    esac
    case "$_mg" in
      *"|"[0-9]*) ;;
      *) _kmt_bad "M-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0 ;;
    esac
    if [ "$_mg" != "$_mw" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-$_ml: the mutant is killed"; else _kmt_bad "M-$_ml: the mutant SURVIVED (cells $*)"; fi
}
# KL-7: the E1 map over a stubbed local reading: every row, then an empty remote (the stub is never reached). _kmt_lgm_got <lib> prints the joined results
_kmt_lgm_rows() { printf '%s\n' 'adopted|0' 'contributor definite|1' 'local|4' 'own|5' 'contributor unverified fetch|3' 'adopted|1' 'contributor definite|0' 'banana|0' '|0'; }
_kmt_lgm_got() {
  _kmt_lgm_rows | while IFS='|' read -r _la _lq; do
    env "KL_ANS=$_la" "KL_RC=$_lq" sh -c '. "$1"; _s() { printf "%s\n" "$KL_ANS"; return "$KL_RC"; }; KIT_MODE_LOCAL_FN=_s; kit_gate_mode_local /tgt team' sh "$1" < /dev/null 2>/dev/null
  done | tr '\n' ','
  env KL_ANS=adopted KL_RC=0 sh -c '. "$1"; _s() { printf "%s\n" "$KL_ANS"; return "$KL_RC"; }; KIT_MODE_LOCAL_FN=_s; kit_gate_mode_local /tgt ""' sh "$1" < /dev/null 2>/dev/null
}
_kmt_lcells() {
  _km_ch; _kmt_ln=0; _kmt_llib=$_kmt_tmp/llib/kit-mode-lib.sh; mkdir -p "$_kmt_tmp/llib"
  sed '/# MUT-PATHURL-FIXTURE$/s/.*/return 0   # fixture only/' "$_kmt_self" > "$_kmt_llib"
  for _i in KL-1 KL-2 KL-3 KL-4 KL-5 KL-6 KL-8 KL-10 KL-12a KL-12b KL-14 KL-15; do _kmt_lcell "$_i"; done
  _kmt_lcell KL-9 "$_kmt_self"
  _kmt_lcell KL-12c "$_kmt_self"
  if [ "$(grep -v '# MUT-PATHURL-FIXTURE$' "$_kmt_self" | cksum)" = "$(grep -v '# fixture only$' "$_kmt_llib" | cksum)" ]; then
    _kmt_ok "KL-9b: the fixture copy differs from the real library only at the one URL line"
  else _kmt_bad "KL-9b: the fixture copy differs from the real library beyond the URL line"; fi
  _lgw="adopted,contributor,union,union,union,union,union,union,union,union"
  _lgg=$(_kmt_lgm_got "$_kmt_self")
  if [ "$_lgg" = "$_lgw" ]; then _kmt_ok "KL-7: the E1 map, every row, and an empty remote reads union"; else _kmt_bad "KL-7 (want [$_lgw] got [$_lgg])"; fi
  _lgn=$(kit_mode_local_note 'te'"$(printf '\001')"'am')
  if [ "$_lgn" = "(local reading: from the last fetch of te?am)" ]; then _kmt_ok "KL-13: the note says from the last fetch, safe-rendered"; else _kmt_bad "KL-13 (got [$_lgn])"; fi
  _kmt_lmut LIVE-PROBE-CALLED LOCALLIVE 's/kit_mode_decide/kit_mode "$_kmc" "$_kmr"/' KL-5
  _kmt_lmut NO-FETCHED-REF-NOT-CONTRIBUTOR LOCALFC 's/_kma="contributor definite"/_kma=$_kma/' KL-3 KL-10 KL-12b
  _kmt_lmut SHORT-REF-NAME LOCALREF 's#refs/remotes/##' KL-8
  _kmt_lmut PARTIAL-CLONE-READ PARTIAL 's/return 0/return 1/' KL-14
  _kmt_lmut REPLACE-OBJECTS-HONOURED NOREPLACE 's/.*/:/' KL-15
  _md=$_kmt_tmp/lmut-MISMATCH-READ-AS-ADOPTED; mkdir -p "$_md"
  sed '/# MUT-GATEMAP$/s/union/adopted/' "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-MISMATCH-READ-AS-ADOPTED: the mutant did not apply"
  else
    _lgm=$(_kmt_lgm_got "$_md/kit-mode-lib.sh")
    case "$_lgm" in
      adopted,contributor,*)
        if [ "$_lgm" != "$_lgw" ]; then _kmt_ok "M-MISMATCH-READ-AS-ADOPTED: the mutant is killed"; else _kmt_bad "M-MISMATCH-READ-AS-ADOPTED: the mutant SURVIVED"; fi ;;
      *) _kmt_bad "M-MISMATCH-READ-AS-ADOPTED: the mutant did not run to a verdict" ;;
    esac
  fi
}
# ---- S15 sweeps SW (design §2/§3, errata E3): the push-site, gh-write, status-12 and no-kit-escape (X01) sweeps over the verbs beside this library ----
# Each sweep reads a script's production code and ignores comment lines. It skips the selftest region (from its marker to the dispatcher that follows it) and ASSERTS where it stopped and resumed (_kmt_swstop_for): any other stop is a scan error.
#   push : a `git [-C x] push` line or a `<x>_f2_push` call must carry km_recheck, f2_gate, `_ku_kmjudge 1` (kit-update's in-subshell re-check, which covers adv_push) or kit_mode_git on its own line or within 5 code lines above, never across a `name()` line (docs/plans/2026-12-05-contributor-mode-p3a-inventory.md §1a).
#   gh   : E3, reject by default: every `gh` / `gh_quiet` call is a hit unless it is view|list|status|checks|diff or a GET-only `gh api` (no -f -F --field --raw-field --input, no -X/--method write);
#          a hit is judged only when its line carries a per-script allowlisted text (inventory §2); any other hit is a failure.
#   s12  : FILE-LEVEL (the owner's ruling): status 12 (exit/return 12, rc=12, status=12, code=12) may appear only in a script that loads kit-mode-lib.sh; the SW-loads cells confirm the loaders.
#   x01  : a printed line that mentions contributor / kit_mode / kit_remote / team repo must carry no "dev clone", no "!", no P<number>, no "parent Q".
# Every sweep has mutants: a one-line insert into a synthetic script must move the count (or, for a control line, leave it).
_kmt_swk_stop='function strip(s,   o, i, ch, q) { o = ""; q = ""
  for (i = 1; i <= length(s); i++) { ch = substr(s, i, 1)
    if (q == "") { if (ch == "\"" || ch == sprintf("%c", 39)) { q = ch; o = o "Q" } else o = o ch } else if (ch == q) q = "" }
  return o }
!done && !skp && /ORACLE MARKER|^# --- the selftest|^selftest\(\)|^_kmt_/ { st = ($0 ~ /ORACLE MARKER/) ? "oracle" : ($0 ~ /^# --- the selftest/) ? "sthdr" : ($0 ~ /^selftest\(\)/) ? "selftest" : "kmt"; sl = FNR; skp = 1; next }
skp { if (resume != "" && $0 ~ resume) { skp = 0; done = 1; rs = FNR } else next }
{ t = $0; sub(/^[ \t]+/, "", t); u = strip(t); if ($0 ~ /^[A-Za-z_][A-Za-z_0-9]*\(\)/) { fn = $0; sub(/\(\).*/, "", fn) } else if ($0 ~ /^[})]/) fn = ""
  if (t !~ /^#/) { c++; code[c] = t; hd[c] = ($0 ~ /^[A-Za-z_][A-Za-z_0-9]*\(\)/) } }
'
_kmt_swk_cm='t ~ /^#/ { next }
'
_kmt_swk_say='t ~ /^(echo|printf|say|die|warn|hint|note|refuse)[ \t]/ { next }
'
_kmt_swk_push='match(u, /git( -C [^ \t]+)? push[ \t]|(^|[^A-Za-z0-9_])[a-z]+_f2_push[ \t]/) {
  if (fn ~ /_f2_push$/) next
  ok = (t ~ /km_recheck|f2_gate|_ku_kmjudge 1|kit_mode_git/)
  for (j = c - 1; j >= 1 && j >= c - 5 && !ok; j--) { if (code[j] ~ /km_recheck|f2_gate|_ku_kmjudge 1|kit_mode_git/) ok = 1; if (hd[j]) break }
  if (ok) next
  m = split(al, A, "#SEP#"); for (i = 1; i <= m; i++) if (A[i] != "" && index(t, A[i]) > 0) next
  n++; print FILENAME ":" FNR ": " t }
'
_kmt_swk_gh='match(u, /(^|[|;&({]|\$\(|(if|then|do|else|while|until|!)[ \t]+|[A-Za-z_][A-Za-z_0-9]*=[^ \t]*[ \t]+)[ \t]*gh(_quiet)?[ \t]/) {
  rest = substr(u, RSTART + RLENGTH); split(rest, a, /[ \t]+/)
  if (a[1] == "api") ok = (rest !~ /(^|[ \t])(-f|-F|--field|--raw-field|--input)([ \t=]|$)/ && rest !~ /(-X|--method)[ \t=]*(POST|PUT|PATCH|DELETE)/)
  else ok = (a[2] ~ /^(view|list|status|checks|diff)$/)
  if (ok) next
  m = split(al, A, "#SEP#"); for (i = 1; i <= m; i++) if (A[i] != "" && index(t, A[i]) > 0) next
  n++; print FILENAME ":" FNR ": " t }
'
_kmt_swk_s12='t !~ /^#/ { if (index(t, "kit-mode-lib") > 0) ld = 1
  if (u ~ /(exit|return)[ \t]+12([^0-9]|$)|(rc|status|code)=12([^0-9]|$)/) { h++; hit[h] = FILENAME ":" FNR ": " t } }
'
_kmt_swk_s12end='END { if (!ld) { for (i = 1; i <= h; i++) print hit[i]; n = h }; print "#" n + 0 "@" c + 0 "@" (st == "" ? "EOF" : st) "@" rs + 0 "@" sl + 0 }'
_kmt_swk_loads='t !~ /^#/ && index(t, "kit-mode-lib") > 0 { n = 1 }
'
_kmt_swk_fn='{ v = u; gsub(/command -v [A-Za-z_]+/, "", v)
  if (v ~ /(^|[^A-Za-z0-9_.$-])(module|ml|which)([ \t;|&)]|$)/) { n++; print FILENAME ":" FNR ": " t } }
'
_kmt_swk_x01='t ~ /(^|[ \t])(echo|printf|say|die|warn|hint|note|refuse)[ \t]|>&2/ {
  lt = tolower(t)
  if (lt !~ /contributor|kit_mode|kit_remote|team repo/) next
  s = t; sub(/^.*(echo|printf|say|die|warn|hint|note|refuse)[ \t]+/, "", s); gsub(/!=/, "", s); gsub(/\$!/, "", s)
  if (index(lt, "dev clone") > 0 || index(lt, "parent q") > 0 || index(s, "!") > 0 || t ~ /(^|[^A-Za-z0-9_])P[0-9]+([^0-9]|$)/) { n++; print FILENAME ":" FNR ": " t } }
'
_kmt_swk_end='END { print "#" n + 0 "@" c + 0 "@" (st == "" ? "EOF" : st) "@" rs + 0 "@" sl + 0 }'
_kmt_swfiles="board-claim.sh checkout-lease.sh promotion-verify.sh start.sh kit-update.sh branch-protection-apply.sh board.sh solo-to-team.sh incept.sh postmortem.sh adopter-export.sh new.sh adopt.sh"
_kmt_swal_for() {   # <script basename> — the judged gh write sites' texts (inventory §2), one per line; every script may define the wrapper `gh "$@"`
  case "$1" in
    promotion-verify.sh) printf '%s#SEP#%s#SEP#%s' 'gh "$@"' rerun-failed-jobs 'gh pr merge' ;;
    branch-protection-apply.sh) printf '%s#SEP#%s#SEP#%s#SEP#%s' 'gh "$@"' '-X PUT "repos/' '-X PATCH "repos/' '-X POST "repos/' ;;
    *) printf '%s' 'gh "$@"' ;;
  esac
}
# _kmt_swstop_for <script basename> — "<where the scan must stop>|<the column-0 pattern where it must resume>": the stop kinds are oracle (an ORACLE MARKER comment), sthdr (# --- the selftest),
#   selftest (a column-0 selftest()), kmt (this library's first _kmt_ line) and EOF (no selftest in the file). The resume pattern is the dispatcher that follows the selftest: it is production code and is scanned.
#   Confirmed by reading: board-claim (marker :3164, dispatcher from BC_SELF= :6814), checkout-lease (marker :1134, dispatcher from CL_SELF= :2657), branch-protection-apply (selftest() :761),
#   adopt (:1200), this library (:853, straight after kit_mode_gh). EOF for promotion-verify is the coordinator's ruling. start.sh's oracle marker is from the inventory [E]. `any` = not yet recorded.
_kmt_swstop_for() {
  case "$1" in
    board-claim.sh) printf 'oracle|^BC_SELF=' ;;
    checkout-lease.sh) printf 'oracle|^CL_SELF=' ;;
    promotion-verify.sh) printf 'EOF|' ;;
    start.sh) printf 'oracle|' ;;
    branch-protection-apply.sh) printf 'selftest|' ;;
    adopt.sh) printf 'sthdr|' ;;
    kit-mode-lib.sh) printf 'kmt|' ;;
    *) printf 'any|' ;;
  esac
}
# _kmt_swn <push|gh|s12|x01|loads> <file> [min code lines, default 20] — the offending lines, then #<count>.
#   A scan error (awk failed, or fewer than <min> code lines were read before the boundary) prints its reason, then #SCANERR: never a silent empty pass.
_kmt_swn() {
  _swend=$_kmt_swk_end; _swb=${2##*/}; _swa=$(_kmt_swal_for "$_swb")
  case "$1" in
    push) _swp=$_kmt_swk_stop$_kmt_swk_cm$_kmt_swk_say$_kmt_swk_push; _swa= ;;
    gh) _swp=$_kmt_swk_stop$_kmt_swk_cm$_kmt_swk_say$_kmt_swk_gh ;;
    s12) _swp=$_kmt_swk_stop$_kmt_swk_s12; _swend=$_kmt_swk_s12end ;;
    loads) _swp=$_kmt_swk_stop$_kmt_swk_loads ;;
    fncall) _swp=$_kmt_swk_stop$_kmt_swk_cm$_kmt_swk_fn ;;
    x01) _swp=$_kmt_swk_stop$_kmt_swk_cm$_kmt_swk_x01 ;;
    *) printf 'scan error: no such sweep %s\n#SCANERR\n' "$1"; return 0 ;;
  esac
  _swx=$(_kmt_swstop_for "$_swb"); _swek=${_swx%%|*}; _swre=${_swx#*|}
  _swo=$(awk -v al="$_swa" -v resume="$_swre" "$_swp$_swend" "$2" 2>&1)
  _swt=${_swo##*#}; _swc=${_swt%%@*}; _swr=${_swt#*@}; _swlc=${_swr%%@*}; _swr=${_swr#*@}
  _swst=${_swr%%@*}; _swr=${_swr#*@}; _swrs=${_swr%%@*}; _swsl=${_swr#*@}
  case "$_swc$_swlc$_swrs$_swsl" in ''|*[!0-9]*) printf 'scan error: %s\n#SCANERR\n' "$_swo"; return 0 ;; esac
  if [ "$_swlc" -lt "${3:-20}" ]; then printf 'scan error: only %s code lines were read from %s before its boundary\n#SCANERR\n' "$_swlc" "$2"; return 0; fi
  if [ "$_swek" != any ] && [ "$_swst" != "$_swek" ]; then printf 'scan error: %s stopped at [%s] (line %s), expected [%s]\n#SCANERR\n' "$2" "$_swst" "$_swsl" "$_swek"; return 0; fi
  if [ -n "$_swre" ] && [ "$_swrs" = 0 ]; then printf 'scan error: %s: the code after its selftest (pattern %s) was never reached\n#SCANERR\n' "$2" "$_swre"; return 0; fi
  case "$_swo" in *"$_nl"#*) printf '%s\n' "${_swo%"$_nl"#*}" ;; esac
  printf '#%s\n' "$_swc"
}
_kmt_swins() { awk -v ins="$3" 'NR==1 { print; print ins; next } { print }' "$1" > "$2"; }   # <in> <out> <line> — a copy with <line> as its second line
# _kmt_swmut <label> <sweep> <inserted line> <delta> — on a synthetic script: the count must move by <delta> (1 = the mutant is killed, 0 = a control line the sweep must leave alone)
_kmt_swmut() {
  _swd=$_kmt_tmp/swm; mkdir -p "$_swd"; printf '%s\n' '#!/bin/sh' ':' > "$_swd/synth.sh"
  _swo=$(_kmt_swn "$2" "$_swd/synth.sh" 1); _swn0=${_swo##*#}
  _kmt_swins "$_swd/synth.sh" "$_swd/mut.sh" "$3"
  _swo=$(_kmt_swn "$2" "$_swd/mut.sh" 1); _swn1=${_swo##*#}
  case "$_swn0$_swn1" in ''|*[!0-9]*) _kmt_bad "SW-M-$1: the $2 sweep gave a scan error: $_swo"; return 0 ;; esac
  if [ "$_swn1" = "$((_swn0+$4))" ]; then _kmt_ok "SW-M-$1: the $2 sweep count moves by $4"; else _kmt_bad "SW-M-$1: the $2 sweep count went $_swn0 -> $_swn1, wanted a move of $4"; fi
}
# ---- E12 cells (M1): step 0 refuses every exported function but module, ml and which; the refusal names it and gives `unset -f <name>`; the library never calls those three ----
_kmt_e12got() {   # <lib> <function name> -> rc=<kit_mode_step0's status>|hint=<1 when stderr carries `unset -f <name>`>
  _eo=$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_EXEC_PATH -u GIT_SSH "BASH_FUNC_$2%%=() { :; }" "TMPDIR=$_kmt_tmp" \
    sh -c 'KM_LIB=$1; . "$1"; kit_mode_step0 2>&1 > /dev/null; echo "rc=$?"' sh "$1" < /dev/null 2>/dev/null)
  _eh=0; case "$_eo" in *"unset -f $2"*) _eh=1 ;; esac
  printf 'rc=%s|hint=%s' "${_eo##*rc=}" "$_eh"
}
_kmt_e12want() { case "$1" in module|ml|which) printf 'rc=0|hint=0' ;; *) printf 'rc=3|hint=1' ;; esac; }
# _kmt_e12mut <label> <tag> <sed-command> <function name>... — killed when a name's result differs from its want and the result is still `rc=<n>|hint=<0|1>`
_kmt_e12mut() {
  _ml=$1; _mtag=$2; _msed=$3; shift 3
  _md=$_kmt_tmp/e12mut-$_ml; mkdir -p "$_md"
  sed "/# MUT-$_mtag\$/$_msed" "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-E12-$_ml: the mutant did not apply (no line ends with # MUT-$_mtag, or the sed matched nothing)"; return 0; fi
  _mk=0
  for _mc in "$@"; do
    _mg=$(_kmt_e12got "$_md/kit-mode-lib.sh" "$_mc")
    case "$_mg" in rc=[0-9]*"|hint="[01]) ;; *) _kmt_bad "M-E12-$_ml: the mutant did not run to a verdict on $_mc, so a crash is not a kill"; return 0 ;; esac
    if [ "$_mg" != "$(_kmt_e12want "$_mc")" ]; then _mk=1; fi
  done
  if [ "$_mk" = 1 ]; then _kmt_ok "M-E12-$_ml: the mutant is killed"; else _kmt_bad "M-E12-$_ml: the mutant SURVIVED (names $*)"; fi
}
_kmt_e12cells() {
  _km_ch
  # As K03: a sh that drops variable names that are not identifiers neither sees nor imports BASH_FUNC_*, so the refusal cells and their mutants cannot run there (face (a) on some hosts); the pass cells still run.
  _kv=$(env 'BASH_FUNC_x%%=() { :; }' sh -c 'env' 2>/dev/null | grep -c '^BASH_FUNC_x%%=')
  if [ "$_kv" = 1 ]; then _ens='foo read modulex module ml which'; else _ens='module ml which'; _kmt_ok "E12 refusal cells and mutants: skipped, this sh drops variable names that are not identifiers (it cannot see or import the function)"; fi
  for _en in $_ens; do
    _eg=$(_kmt_e12got "$_kmt_self" "$_en"); _ew=$(_kmt_e12want "$_en")
    if [ "$_eg" = "$_ew" ]; then _kmt_ok "E12 BASH_FUNC_$_en -> $_ew"; else _kmt_bad "E12 BASH_FUNC_$_en (want [$_ew] got [$_eg])"; fi
  done
  if [ "$_kv" = 1 ]; then
    _kmt_e12mut ALLOW-WIDENED FNLIST 's/in \*" \$1 "\*)/in *)/' foo read modulex
    _kmt_e12mut ALLOW-EMPTIED FNLIST 's/case ".*" in/case " " in/' module ml which
    _kmt_e12mut NO-HINT FNHINT 's/unset -f/remove it/' foo read
    _kmt_e12mut STEP0-NOT-REFUSING STEP0 's/.*/:/' foo
  fi
  _swo=$(_kmt_swn fncall "$_kmt_self"); _swr=${_swo##*#}
  if [ "$_swr" = 0 ]; then _kmt_ok "SW-FNCALL: this library never calls module, ml or which (it uses command -v)"; else _kmt_bad "SW-FNCALL: kit-mode-lib.sh: $(printf '%s' "$_swo" | tr '\n' ' ')"; fi
  _kmt_swmut FNCALL-WHICH fncall 'x=$(which git)' 1
  _kmt_swmut FNCALL-MODULE fncall 'module load x' 1
  _kmt_swmut FNCALL-ML fncall 'ml x' 1
  _kmt_swmut FNCALL-COMMAND-V fncall 'command -v which >/dev/null 2>&1' 0
  _kmt_swmut FNCALL-IN-STRING fncall 'x="which one"' 0
  _kmt_swmut FNCALL-IDENTIFIER fncall '_kwhich=1' 0
  _kmt_tbcells
}
# ---- E12 round 2 cells TB: the scratch base drops every trailing slash of TMPDIR (macOS gives .../T/), at every mktemp site, so the guard's $TMPDIR/kit.?*/r check admits the probe ----
_kmt_tbgot() {   # <lib> <TMPDIR value | -> -> what _km_tmpbase prints
  if [ "$2" = - ]; then env -u TMPDIR sh -c '. "$1"; _km_tmpbase' sh "$1" < /dev/null 2>/dev/null
  else env "TMPDIR=$2" sh -c '. "$1"; _km_tmpbase' sh "$1" < /dev/null 2>/dev/null; fi
}
_kmt_tbwant() { case "$1" in -) printf '/tmp' ;; /) printf '/' ;; /tmp/) printf '/tmp' ;; /tmp//) printf '/tmp' ;; /var/folders/ab/T/) printf '/var/folders/ab/T' ;; *) printf '%s' "$1" ;; esac; }
_kmt_tbsweep() { awk '{ t = $0; sub(/^[ \t]+/, "", t) } t !~ /^#/ && t ~ /mktemp/ && index(t, "$" "{TMPDIR") > 0 { n++ } END { print n + 0 }' "$1"; }   # code lines that build a mktemp template from TMPDIR directly
_kmt_tbcells() {
  _km_ch
  for _tv in /tmp/ /tmp// /tmp / - /var/folders/ab/T/; do
    _tg=$(_kmt_tbgot "$_kmt_self" "$_tv"); _tw=$(_kmt_tbwant "$_tv")
    if [ "$_tg" = "$_tw" ]; then _kmt_ok "TB TMPDIR=$_tv -> $_tw"; else _kmt_bad "TB TMPDIR=$_tv (want [$_tw] got [$_tg])"; fi
  done
  _tp=$(env "TMPDIR=$_kmt_tmp/" sh -c '. "$1"; mktemp -d "$(_km_tmpbase)/kit.XXXXXX"' sh "$_kmt_self" < /dev/null 2>/dev/null)
  case "$_tp" in
    "$_kmt_tmp"/kit.*) case "$_tp" in *//*) _kmt_bad "TB the scratch path under TMPDIR with a trailing slash holds //: $_tp" ;; *) _kmt_ok "TB the scratch path under TMPDIR with a trailing slash has no //" ;; esac ;;
    *) _kmt_bad "TB the scratch path was not made under TMPDIR: [$_tp]" ;;
  esac
  _tn=$(_kmt_tbsweep "$_kmt_self")
  if [ "$_tn" = 0 ]; then _kmt_ok "TB-SWEEP: no mktemp site in this library builds its template from TMPDIR directly"; else _kmt_bad "TB-SWEEP: $_tn mktemp site(s) use TMPDIR without _km_tmpbase"; fi
  _td=$_kmt_tmp/tbs; mkdir -p "$_td"
  printf '%s\n' 'x=$(mktemp -d "$''{TMPDIR:-/tmp}/kit.XXXXXX")' > "$_td/raw.sh"; printf '%s\n' 'x=$(mktemp -d "$(_km_tmpbase)/kit.XXXXXX")' > "$_td/ok.sh"
  if [ "$(_kmt_tbsweep "$_td/raw.sh")" = 1 ] && [ "$(_kmt_tbsweep "$_td/ok.sh")" = 0 ]; then _kmt_ok "TB-SWEEP-M: the sweep counts a raw TMPDIR template and leaves the _km_tmpbase one"; else _kmt_bad "TB-SWEEP-M: the sweep does not tell a raw TMPDIR template from the base"; fi
  _md=$_kmt_tmp/tbmut; mkdir -p "$_md"; sed '/# MUT-TMPSLASH$/s/?\*\/)/NEVER)/' "$_kmt_self" > "$_md/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_md/kit-mode-lib.sh"; then _kmt_bad "M-TMPSLASH: the mutant did not apply (no line ends with # MUT-TMPSLASH, or the sed matched nothing)"; return 0; fi
  _tg=$(_kmt_tbgot "$_md/kit-mode-lib.sh" /tmp/)
  case "$_tg" in
    /tmp/) _kmt_ok "M-TMPSLASH: the mutant without the strip is killed (it prints /tmp/)" ;;
    /tmp) _kmt_bad "M-TMPSLASH: the mutant SURVIVED (it still prints /tmp)" ;;
    *) _kmt_bad "M-TMPSLASH: the mutant did not run to a verdict ([$_tg]), so a crash is not a kill" ;;
  esac
}
# SW-STOP cells: the stop and resume assertions, on synthetic scripts named like the real ones (the table keys on the basename)
_kmt_swstopcells() {
  _sd=$_kmt_tmp/sws; mkdir -p "$_sd"; _sb=; _si=0
  while [ "$_si" -lt 25 ]; do _sb="$_sb:$_nl"; _si=$((_si+1)); done
  printf '%s# -- ORACLE MARKER: selftest below\n:\nBC_SELF=x\ngit push origin extra\n' "$_sb" > "$_sd/board-claim.sh"
  _swo=$(_kmt_swn push "$_sd/board-claim.sh"); _swr=${_swo##*#}
  if [ "$_swr" = 1 ]; then _kmt_ok "SW-STOP-RESUME: the dispatcher after the oracle marker is scanned (its unmarked push is found)"; else _kmt_bad "SW-STOP-RESUME: wanted 1, got [$_swr]: $_swo"; fi
  printf '%s# -- ORACLE MARKER: selftest below\n:\ngit push origin extra\n' "$_sb" > "$_sd/board-claim.sh"
  _swo=$(_kmt_swn push "$_sd/board-claim.sh"); _swr=${_swo##*#}
  if [ "$_swr" = SCANERR ]; then _kmt_ok "SW-STOP-NO-DISPATCHER: a marker with no dispatcher after it is a scan error"; else _kmt_bad "SW-STOP-NO-DISPATCHER: wanted SCANERR, got [$_swr]"; fi
  printf '%s# -- ORACLE MARKER: selftest below\n:\n' "$_sb" > "$_sd/promotion-verify.sh"
  _swo=$(_kmt_swn push "$_sd/promotion-verify.sh"); _swr=${_swo##*#}
  if [ "$_swr" = SCANERR ]; then _kmt_ok "SW-STOP-EARLY: a stop in a script that must scan to EOF is a scan error"; else _kmt_bad "SW-STOP-EARLY: wanted SCANERR, got [$_swr]"; fi
  printf '%sgit push origin extra\n' "$_sb" > "$_sd/promotion-verify.sh"
  _swo=$(_kmt_swn push "$_sd/promotion-verify.sh"); _swr=${_swo##*#}
  if [ "$_swr" = 1 ]; then _kmt_ok "SW-STOP-EOF: a script with no marker is scanned to EOF"; else _kmt_bad "SW-STOP-EOF: wanted 1, got [$_swr]: $_swo"; fi
  printf '%sselftest() {\n:\n' "$_sb" > "$_sd/checkout-lease.sh"
  _swo=$(_kmt_swn push "$_sd/checkout-lease.sh"); _swr=${_swo##*#}
  if [ "$_swr" = SCANERR ]; then _kmt_ok "SW-STOP-WRONG-KIND: a stop of another kind than recorded is a scan error"; else _kmt_bad "SW-STOP-WRONG-KIND: wanted SCANERR, got [$_swr]"; fi
}
_kmt_swcells() {
  _km_ch; _kmt_sdir=${_kmt_self%/*}; if [ "$_kmt_sdir" = "$_kmt_self" ]; then _kmt_sdir=.; fi
  for _swf in board-claim.sh checkout-lease.sh promotion-verify.sh board.sh kit-update.sh solo-to-team.sh incept.sh postmortem.sh adopter-export.sh; do
    if [ ! -f "$_kmt_sdir/$_swf" ]; then continue; fi
    _swo=$(_kmt_swn loads "$_kmt_sdir/$_swf")
    if [ "${_swo##*#}" = 1 ]; then _kmt_ok "SW-loads: $_swf loads kit-mode-lib.sh (so it may use status 12)"; else _kmt_bad "SW-loads: $_swf does not load kit-mode-lib.sh: $(printf '%s' "$_swo" | tr '\n' ' ')"; fi
  done
  for _swf in $_kmt_swfiles; do
    if [ ! -f "$_kmt_sdir/$_swf" ]; then continue; fi
    for _swmode in push gh s12 x01; do
      _swo=$(_kmt_swn "$_swmode" "$_kmt_sdir/$_swf")
      if [ "${_swo##*#}" = 0 ]; then _kmt_ok "SW-$_swmode: $_swf has no unjudged site"; else _kmt_bad "SW-$_swmode: $_swf: $(printf '%s' "$_swo" | tr '\n' ' ')"; fi
    done
  done
  _swo=$(_kmt_swn x01 "$_kmt_self"); if [ "${_swo##*#}" = 0 ]; then _kmt_ok "SW-x01: this library has no kit-only escape in a message"; else _kmt_bad "SW-x01: kit-mode-lib.sh: $(printf '%s' "$_swo" | tr '\n' ' ')"; fi
  _kmt_swmut PUSH-ADDED push 'git push origin extra' 1
  _kmt_swmut PUSH-C-ADDED push 'git -C "$d" push -q origin extra' 1
  _kmt_swmut PUSH-COMMENT push '# git push origin extra' 0
  _kmt_swmut PUSH-FRONT-DOOR push 'KIT_CLAIM_FRONT_DOOR=1 git push origin extra' 1
  _kmt_swmut PUSH-AFTER-RECHECK push 'bc_km_recheck && git push origin extra' 0
  _kmt_swmut PUSH-RECHECK-2-ABOVE push 'bc_km_recheck\n:\ngit push origin extra' 0
  _kmt_swmut PUSH-RECHECK-5-ABOVE push 'bc_km_recheck\n:\n:\n:\n:\ngit push origin extra' 0
  _kmt_swmut PUSH-RECHECK-6-ABOVE push 'bc_km_recheck\n:\n:\n:\n:\n:\ngit push origin extra' 1
  _kmt_swmut PUSH-IN-F2-PUSH-BODY push 'bc_f2_push() {\n  git push origin extra' 0
  _kmt_swmut PUSH-IN-OTHER-FUNCTION push 'g() {\n  git push origin extra' 1
  _kmt_swmut PUSH-IN-F2-LOOKALIKE push 'f2_pusher() {\n  git push origin extra' 1
  _kmt_swmut PUSH-RECHECK-OTHER-FUNCTION push 'bc_km_recheck\ng() {\n  git push origin extra' 1
  _kmt_swmut PUSH-F2-CALL-UNGATED push 'bc_f2_push "$d" origin extra' 1
  _kmt_swmut PUSH-F2-CALL-GATED push 'bc_f2_gate "$d"\nbc_f2_push "$d" origin extra' 0
  _kmt_swstopcells
  _kmt_swmut GH-QUOTED gh '[ -n "$w" ] || { W="gh answered with something"; }' 0
  _kmt_swmut GH-IN-STRING gh 'x="run it; gh pr merge 5"' 0
  _kmt_swmut GH-IN-SQ-STRING gh "x='a; gh pr merge 5'" 0
  _kmt_swmut PUSH-IN-STRING push 'x="git push origin main"' 0
  _kmt_swmut GH-COMMAND-V gh 'command -v gh >/dev/null 2>&1' 0
  _kmt_swmut GH-SUBST gh 'x=$(gh pr close 5)' 1
  _kmt_swmut GH-IF gh 'if gh pr close 5; then :; fi' 1
  _kmt_swmut S12-LOADED s12 '. "$d/kit-mode-lib.sh"; exit 12' 0
  _kmt_swmut LOADS-ADDED loads '. "$d/kit-mode-lib.sh"' 1
  _kmt_swmut LOADS-COMMENT loads '# kit-mode-lib.sh' 0
  _kmt_swmut GH-POST gh 'gh api -X POST repos/o/r/x' 1
  _kmt_swmut GH-FIELD gh 'gh api repos/o/r/x -f a=b' 1
  _kmt_swmut GH-INPUT gh 'gh api repos/o/r/x --input -' 1
  _kmt_swmut GH-QUIET-PUT gh 'gh_quiet api -X PUT repos/o/r/x' 1
  _kmt_swmut GH-MERGE gh 'gh pr merge 5 --squash' 1
  _kmt_swmut GH-CLOSE gh 'gh pr close 5' 1
  _kmt_swmut GH-GET gh 'gh api repos/o/r/x' 0
  _kmt_swmut GH-LIST gh 'gh pr list --json number' 0
  _kmt_swmut GH-RUN-VIEW gh 'gh run view 1' 0
  _kmt_swmut S12-EXIT s12 'exit 12' 1
  _kmt_swmut S12-RC s12 'rc=12' 1
  _kmt_swmut X01-DEVCLONE x01 "printf 'contributor refusal: use your dev clone' >&2" 1
  _kmt_swmut X01-BANG x01 "printf 'contributor refusal: not allowed!' >&2" 1
  _kmt_swmut X01-PNUM x01 "printf 'contributor refusal: see P3a' >&2" 1
  _kmt_swmut X01-PARENTQ x01 "printf 'contributor refusal: ask parent Q' >&2" 1
  _kmt_swmut X01-PLAIN x01 "printf 'contributor refusal: set the team remote' >&2" 0
}
# ---- S15 the KM_BUDGET budget measured on the real library, and the live-marker cells ----
# BUD: the hanging gh cell G09 on the real library must end near KM_BUDGET s wall (date +%s, so one second of slack below and four above); the 2 s copy must fail the same window.
_kmt_budget_ok() { [ "$1" -ge $((KM_BUDGET-1)) ] && [ "$1" -le $((KM_BUDGET+4)) ]; }   # <wall seconds>
_kmt_budget_wall() {   # <lib> — prints "<wall seconds> <got==want 1|0>"
  _kmt_gn=$((_kmt_gn+1)); _bt0=$(date +%s); _bo=$(_kmt_gres "$1" G09); _bt1=$(date +%s)
  _bg=${_bo%%"$_nl"*}; _bw=${_bo#*"$_nl"}; _bm=0; if [ "$_bg" = "$_bw" ]; then _bm=1; fi
  printf '%s %s' "$((_bt1-_bt0))" "$_bm"
}
_kmt_budgetcells() {
  _km_ch; _kmt_gn=${_kmt_gn:-0}; _kmt_gxb='/# KM-BUDGET$/s/=[0-9][0-9]* /=2 /'
  if [ "$KM_BUDGET" = 15 ]; then _kmt_ok "BUD00: KM_BUDGET is 15"; else _kmt_bad "BUD00: KM_BUDGET is $KM_BUDGET, the measurement (SWAS-1354) says 15"; fi
  if [ "$KM_BUDGET" -le "$KM_BUDGET_CAP" ]; then _kmt_ok "BUD00c: KM_BUDGET ($KM_BUDGET s) is within KM_BUDGET_CAP ($KM_BUDGET_CAP s)"; else _kmt_bad "BUD00c: KM_BUDGET is $KM_BUDGET s, above KM_BUDGET_CAP $KM_BUDGET_CAP s"; fi
  _bwr=$(_kmt_budget_wall "$_kmt_self"); _bws=${_bwr% *}; _bwm=${_bwr#* }
  if [ "$_bwm" = 1 ] && _kmt_budget_ok "$_bws"; then _kmt_ok "BUD01: the hanging gh answers 'deadline' after $_bws s wall [measured]"; else _kmt_bad "BUD01: wall $_bws s, answer-match $_bwm (want $((KM_BUDGET-1))-$((KM_BUDGET+4)) s, matching)"; fi
  mkdir -p "$_kmt_tmp/bud"; sed "$_kmt_gxb" "$_kmt_self" > "$_kmt_tmp/bud/kit-mode-lib.sh"
  _bwr=$(_kmt_budget_wall "$_kmt_tmp/bud/kit-mode-lib.sh"); _bws=${_bwr% *}
  if _kmt_budget_ok "$_bws"; then _kmt_bad "BUD-M: the 2 s copy passed the KM_BUDGET window ($_bws s): the budget cell cannot tell the budgets apart"; else _kmt_ok "BUD-M: the 2 s copy fails the window ($_bws s): the mutant is killed"; fi
  _kmt_wdcells
}
# _kmt_wd <lib> <reaped 0|1> — runs that lib's watchdog with a 0 s budget on a disposable target (an orphaned sleep this cell started, so init reaps it);
# prints <deadline written 0|1><target dead 0|1>, and kills a target that is still alive
_kmt_wd() (
  _wdd=$(mktemp -d "$_kmt_tmp/wd.XXXXXX") || { echo xx; exit 0; }
  if [ "$2" = 1 ]; then : > "$_wdd/reaped"; fi
  _wdt=$(sh -c 'sleep 60 < /dev/null > /dev/null 2>&1 & echo $!')
  case "$_wdt" in ''|*[!0-9]*) echo xx; exit 0 ;; esac
  sh -c 'KM_LIB=$1; . "$1"; KM_BUDGET=0; _km_watchdog "$2" "$3"' sh "$1" "$_wdd" "$_wdt" < /dev/null > /dev/null 2>&1
  _wdl=0; if [ -f "$_wdd/deadline" ]; then _wdl=1; fi
  _wdk=1; if kill -0 "$_wdt" 2>/dev/null; then _wdk=0; kill "$_wdt" 2>/dev/null; fi
  echo "$_wdl$_wdk"
)
# _kmt_rp <lib> <probe_run|gh_run> — runs that lib's run function with a probe that ends at once; prints 1 when the reaped marker was written
_kmt_rp() (
  _rpd=$(mktemp -d "$_kmt_tmp/rp.XXXXXX") || { echo x; exit 0; }
  : > "$_rpd/scratch.cfg"
  sh -c 'KM_LIB=$1; . "$1"; _km_probe_child() { :; }; _km_gh_probe() { :; }
    if [ "$3" = gh_run ]; then _km_gh_run "$2" "" "" o/r; else _km_probe_run "$2" sha1; fi' sh "$1" "$_rpd" "$2" < /dev/null > /dev/null 2>&1
  if [ -f "$_rpd/reaped" ] && [ ! -f "$_rpd/deadline" ]; then echo 1; else echo 0; fi
)
# _kmt_wdmut <label> <tag> <cell function> <args> — a copy with the tagged line made a no-op; killed when the cell's result differs from the real lib's
_kmt_wdmut() {
  _wml=$1; _wmt=$2; shift 2; mkdir -p "$_kmt_tmp/wdm-$_wml"
  sed "/# MUT-$_wmt\$/s/.*/:/" "$_kmt_self" > "$_kmt_tmp/wdm-$_wml/kit-mode-lib.sh"
  if cmp -s "$_kmt_self" "$_kmt_tmp/wdm-$_wml/kit-mode-lib.sh"; then _kmt_bad "M-$_wml: the mutant did not apply"; return 0; fi
  _wmf=$1; shift
  if [ "$("$_wmf" "$_kmt_self" "$@")" != "$("$_wmf" "$_kmt_tmp/wdm-$_wml/kit-mode-lib.sh" "$@")" ]; then _kmt_ok "M-$_wml: the mutant is killed"; else _kmt_bad "M-$_wml: the mutant SURVIVED"; fi
}
# WD: a watchdog that wakes after the parent reaped the probe writes no deadline and leaves the target alone (the race seen on loaded CI runners);
# one that wakes first writes the deadline and kills the target. RP: both run functions write the reaped marker when the probe ends.
_kmt_wdcells() {
  _wr=$(_kmt_wd "$_kmt_self" 1)
  if [ "$_wr" = 00 ]; then _kmt_ok "WD01: reaped before the watchdog woke: no deadline, target untouched"; else _kmt_bad "WD01: want 00 (no deadline, target alive) got $_wr"; fi
  _wr=$(_kmt_wd "$_kmt_self" 0)
  if [ "$_wr" = 11 ]; then _kmt_ok "WD02: not reaped when the watchdog woke: deadline, target killed"; else _kmt_bad "WD02: want 11 (deadline, target dead) got $_wr"; fi
  for _rf in probe_run gh_run; do
    if [ "$(_kmt_rp "$_kmt_self" "$_rf")" = 1 ]; then _kmt_ok "RP-$_rf: the probe ended at once: reaped written, no deadline"; else _kmt_bad "RP-$_rf: no reaped marker (or a deadline) after a probe that ended at once"; fi
  done
  _kmt_wdmut WDREAPED WDREAPED _kmt_wd 1
  _kmt_wdmut REAPED REAPED _kmt_rp probe_run
  _kmt_wdmut GHREAPED GHREAPED _kmt_rp gh_run
}
# LIVE: set KIT_MODE_LIVE=1 with KIT_MODE_LIVE_DIRS (space-separated clones: the dev repo main checkout, a dev clone, each live trial repo; each must answer adopted)
#   and KIT_MODE_LIVE_GH (owner/repo of the dev repo: kit_mode_gh must answer adopted). Unset: only the judge's own controls run (no network, no repo).
_kmt_live_judge() { [ "$1" = adopted ]; }   # <answer line>
_kmt_live_one() { sh -c 'KM_LIB=$1; . "$1"; _r=$(kit_remote "$2" 2>/dev/null) || _r=origin; kit_mode "$2" "$_r"' sh "$1" "$2" < /dev/null 2>/dev/null; }   # <lib> <dir>
_kmt_livecells() {
  _kmt_live_judge adopted && _kmt_ok "LIVE-J: the judge accepts adopted" || _kmt_bad "LIVE-J: the judge refused adopted"
  _kmk=0
  for _la in 'contributor definite' 'contributor unverified gh' 'contributor unverified fetch' local own ''; do
    if _kmt_live_judge "$_la"; then _kmk=1; fi
  done
  if [ "$_kmk" = 0 ]; then _kmt_ok "LIVE-M: the judge refuses every answer but adopted (a contributor or unverified answer on the dev repo would red)"; else _kmt_bad "LIVE-M: the judge let a non-adopted answer through"; fi
  if [ -z "${KIT_MODE_LIVE-}" ]; then echo "note: LIVE cells skipped (KIT_MODE_LIVE unset)"; return 0; fi
  for _ld in ${KIT_MODE_LIVE_DIRS-}; do
    _la=$(_kmt_live_one "$_kmt_self" "$_ld")
    if _kmt_live_judge "$_la"; then _kmt_ok "LIVE: $_ld -> adopted"; else _kmt_bad "LIVE: $_ld answered [$_la], wanted adopted"; fi
  done
  if [ -n "${KIT_MODE_LIVE_GH-}" ]; then
    _la=$(sh -c 'KM_LIB=$1; . "$1"; kit_mode_gh "$2"' sh "$_kmt_self" "$KIT_MODE_LIVE_GH" < /dev/null 2>/dev/null)
    if _kmt_live_judge "$_la"; then _kmt_ok "LIVE: kit_mode_gh $KIT_MODE_LIVE_GH -> adopted"; else _kmt_bad "LIVE: kit_mode_gh $KIT_MODE_LIVE_GH answered [$_la], wanted adopted"; fi
  fi
}
# ---- MS: the --measure arm and its budget rule (SWAS-1352) ----
# _kmt_ms_repo <dir> [<remote url>] — a scratch repo; with a url, one remote named origin
_kmt_ms_repo() { mkdir -p "$1"; git -C "$1" init -q > /dev/null 2>&1; if [ -n "${2-}" ]; then git -C "$1" remote add origin "$2" > /dev/null 2>&1; fi; }
# _kmt_msenv — in the caller's SUBSHELL only: the K cells' git environment (the unset list of _kmt_ksetup, an empty fixture global config, no system config), so nothing leaks
_kmt_msenv() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH GIT_SSH_COMMAND GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_INDEX_FILE GIT_TRACE GIT_CEILING_DIRECTORIES BOARD_CLAIM_REMOTE
  GIT_CONFIG_GLOBAL=$_msd/global; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
}
_kmt_measurecells() {
  _km_ch; _msd=$_kmt_tmp/ms; mkdir -p "$_msd/tmp"; : > "$_msd/global"
  case "$_kmt_self" in /*) _msl=$_kmt_self ;; *) _msl=$(pwd)/$_kmt_self ;; esac
  (_kmt_msenv; _kmt_ms_repo "$_msd/r1" "$_msd/remote.git"; _kmt_ms_repo "$_msd/r2")
  (_kmt_msenv; cd "$_msd/r1" && TMPDIR="$_msd/tmp" sh "$_msl" --measure) > "$_msd/o1" 2> "$_msd/e1"; _msrc=$?
  _msn=$(grep -c '^measure: run [0-9][0-9]* [0-9][0-9]* s contributor unverified url$' "$_msd/o1")
  _mss=$(grep -c '^measure: min [0-9][0-9]* median [0-9][0-9]* p90 [0-9][0-9]* max [0-9][0-9]* s (20 runs, whole seconds)$' "$_msd/o1")
  _msr=$(grep -c '^measure: budget by the rule = [0-9][0-9]* s$' "$_msd/o1")
  _msleft=$(ls -A "$_msd/tmp")
  if [ "$_msrc" = 0 ] && [ "$_msn" = 20 ] && [ "$_mss" = 1 ] && [ "$_msr" = 1 ] && [ -z "$_msleft" ]; then
    _kmt_ok "MS1: --measure printed 20 run lines, the summary and the rule line, rc 0, and left its TMPDIR empty"
  else _kmt_bad "MS1: rc $_msrc, run lines $_msn (want 20), summary lines $_mss (want 1), rule lines $_msr (want 1), TMPDIR left [$_msleft] (want empty)"; fi
  _msmax=$(sed -n 's/^measure: min .* max \([0-9][0-9]*\) s (20 runs, whole seconds)$/\1/p' "$_msd/o1")
  _msrule=$(sed -n 's/^measure: budget by the rule = \([0-9][0-9]*\) s$/\1/p' "$_msd/o1")
  if [ -n "$_msmax" ] && [ "$_msrule" = "$(_km_budget_rule "$_msmax")" ]; then _kmt_ok "MS1b: the printed rule line is the rule applied to the printed max ($_msmax -> $_msrule)"
  else _kmt_bad "MS1b: rule line [$_msrule] is not the rule of the printed max [$_msmax]"; fi
  _ms2a=$(_km_budget_rule 2); _ms2b=$(_km_budget_rule 9); _ms2c=$(_km_budget_rule 40)
  if [ "$_ms2a" = 15 ] && [ "$_ms2b" = 18 ] && [ "$_ms2c" = 30 ]; then _kmt_ok "MS2: the rule gives 2 -> 15 (floor), 9 -> 18, 40 -> 30 (cap)"
  else _kmt_bad "MS2: the rule gave 2 -> $_ms2a (want 15), 9 -> $_ms2b (want 18), 40 -> $_ms2c (want 30)"; fi
  (_kmt_msenv; cd "$_msd/r2" && TMPDIR="$_msd/tmp" sh "$_msl" --measure) > "$_msd/o3" 2> "$_msd/e3"; _msrc3=$?
  if [ "$_msrc3" = 2 ] && grep -q 'no git remote is named here' "$_msd/e3"; then _kmt_ok "MS3: a repo with no remote gives rc 2 and the kit_remote sentence"
  else _kmt_bad "MS3: no-remote repo gave rc $_msrc3 (want 2); stderr [$(cat "$_msd/e3")]"; fi
  _msb=$(grep -c '^measure: budget per run 60 s$' "$_msd/o1")
  if [ "$_msb" = 1 ]; then _kmt_ok "MS4: the arm PRINTS the line 'budget per run 60 s' (the printed line only; it does not measure the watchdog's own budget)"; else _kmt_bad "MS4: the arm's output carries the line 'measure: budget per run 60 s' $_msb times (want 1)"; fi
  (_kmt_msenv; cd "$_msd/r1" && TMPDIR="$_msd/tmp" sh "$_msl" --measure extra) > "$_msd/o5" 2> "$_msd/e5"; _msrc5=$?
  if [ "$_msrc5" = 2 ] && grep -q '^usage: kit-mode-lib.sh .*--measure' "$_msd/e5" && [ ! -s "$_msd/o5" ]; then _kmt_ok "MS5: --measure with an operand gives the usage line, rc 2, no output"
  else _kmt_bad "MS5: operand run gave rc $_msrc5 (want 2), stderr [$(cat "$_msd/e5")], stdout bytes $(wc -c < "$_msd/o5")"; fi
}
_kmt_run() {
  _kmt_self=$0; _kmt_pass=0; _kmt_fail=0
  _kmt_tmp=$(mktemp -d "$(_km_tmpbase)/kit.XXXXXX") || { echo "selftest FAIL: no scratch dir"; return 1; }
  trap 'rm -rf "$_kmt_tmp"' EXIT
  trap 'exit 1' HUP INT TERM
  _ids="D01 D02a D02b D02c D03a D03b D03c D03d D03e D03f
    D04:GIT_DIR D04:GIT_WORK_TREE D04:GIT_COMMON_DIR D04:GIT_EXEC_PATH D04:GIT_SSH D04ok:GIT_CONFIG
    D05:BASH_FUNC_git%% D05:BASH_FUNC_git() D05:BASH_FUNC_gh%% D05:BASH_FUNC_printf%% D05ok:BASH_FUNC_module%%
    D05:BASH_FUNC_pwd%% D05:BASH_FUNC_read%% D05:BASH_FUNC_foo%% D05:BASH_FUNC_modulex%% D05ok:BASH_FUNC_ml%% D05ok:BASH_FUNC_which%% D05ok:BASH_FUNC_module()
    D06a D06b D06c D06d D06e D06f D07a D07b D07c D07d D08a D08b D08c D08d
    D09ok:https://h/o/r D09ok:ssh://git@h/o/r D09ok:git@github.com:o/r.git D09ok:alias:org/repo
    D09no:file:///srv/r.git D09no:http://h/r D09no:git://h/r D09no:fd::5 D09no:/srv/r.git D09no:../r
    D10no:https://tok@h/r D10no:https://u:p@h/r D10no:-h:path D10no:a/b:c D10no:git@-host:r D10no:ssh://-host/r
    D11:system D11:global D11:local D11:worktree D11:command D11v:local D11v:global D11ok
    D12ok:ssh D12ok:ssh,-i,~/.ssh/k,-o,IdentitiesOnly=yes,-F,/etc/ssh/c D12no:ssh,-o,ProxyCommand=x D12no:ssh,-oIdentitiesOnly=yes
    D12no:ssh,-i,-x D12no:ssh,-i,k,host D12no:/usr/bin/ssh D12no:ssh;id D12cfg:ssh,-o,ProxyCommand=x
    D13 D14a D14b D14c D15a D15b D20a D20b D20c D20d"
  for _i in $_ids; do _kmt_cell "$_i"; done
  _kmt_valcells
  for _i in W01 W02 W03 W04 W05 W06 W06b W07; do _kmt_wcell "$_i"; done
  _kmt_mutants
  _kmt_wmutants
  _kmt_kcells
  _kmt_fcells
  _kmt_gcells
  _kmt_rcells
  _kmt_swcells
  _kmt_e12cells
  _kmt_budgetcells
  _kmt_measurecells
  _kmt_livecells
  _kmt_p4a_cells
  _kmt_lcells
  _kmt_p4b_cells
  echo "selftest: $_kmt_pass passed, $_kmt_fail failed"
  [ "$_kmt_fail" -eq 0 ]
}
_kmt_usage() { echo "usage: kit-mode-lib.sh --selftest | --measure   (a library: source it from a verb, do not run it; --measure takes no operand and times the probe 20 times on the current repo)" >&2; }
# _kmt_measure — the --measure arm (SWAS-1352): 20 timed kit_mode runs on the current directory's repo, each under a 60 s watchdog raised here only,
# then min, median, p90 and max in whole seconds (date +%s) and the budget the rule gives for the max. Reads only; writes nothing to the repo (the probe's own EXIT trap removes its scratch dirs).
# The 60 s raise reaches ONLY the watchdog of this process: the probe child re-sources the library (the shipped KM_BUDGET again), so git's low-speed abort (http.lowSpeedTime)
#   stays at the shipped budget, and a run that answers `unverified fetch` may be that low-speed abort, not a finished probe. The arm prints a line saying so.
# date +%s differences carry up to 1 s of error (a 7.9 s run can read 7); the rule's 2x headroom absorbs it.
_kmt_measure() {
  _km_ch
  if [ "$#" -gt 0 ]; then _kmt_usage; return 2; fi
  kit_mode_step0 || return 2   # as a verb does: it prints the answer line itself and returns 3 on a refusal; the arm maps that to 2
  _kmr=$(kit_remote .) || return 2   # its sentence is already on stderr
  _kmship=$KM_BUDGET   # the shipped value, captured before the raise
  KM_BUDGET=60   # the arm only; the shipped constant is untouched
  printf 'measure: budget per run %s s\n' "$KM_BUDGET"
  printf "measure: git's low-speed abort stays at the shipped budget (%s s); an 'unverified fetch' run may be cut off by it\n" "$_kmship"
  _kmi=0; _kmall=
  while [ "$_kmi" -lt 20 ]; do
    _kmi=$((_kmi+1)); _kmt0=$(date +%s)
    _kma=$(kit_mode . "$_kmr") || :   # a non-zero status is still a valid run: its answer is the record
    _kmt1=$(date +%s); _kms=$((_kmt1-_kmt0))
    printf 'measure: run %s %s s %s\n' "$_kmi" "$_kms" "$_kma"
    _kmall=$_kmall$_kms$_nl
  done
  _kmsorted=$(printf '%s' "$_kmall" | sort -n)
  # of 20 sorted values: median = the 10th (the lower median), p90 = the 18th (ceil(0.9 x 20)), min = the 1st, max = the 20th
  _kmmin=$(printf '%s\n' "$_kmsorted" | sed -n 1p); _kmmed=$(printf '%s\n' "$_kmsorted" | sed -n 10p)
  _kmp90=$(printf '%s\n' "$_kmsorted" | sed -n 18p); _kmmax=$(printf '%s\n' "$_kmsorted" | sed -n 20p)
  printf 'measure: min %s median %s p90 %s max %s s (20 runs, whole seconds)\n' "$_kmmin" "$_kmmed" "$_kmp90" "$_kmmax"
  printf 'measure: budget by the rule = %s s\n' "$(_km_budget_rule "$_kmmax")"
  return 0
}
_kmt_main() {
  case "${1-}" in
    --selftest) _kmt_run; exit $? ;;
    --measure) shift; _kmt_measure "$@"; exit $? ;;
    probe) _km_probe "${2-}" "${3-}"; exit $? ;;
    *) _kmt_usage; exit 2 ;;
  esac
}
case "$0" in kit-mode-lib.sh|*/kit-mode-lib.sh) _kmt_main "$@" ;; esac
