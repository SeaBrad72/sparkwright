#!/bin/sh
# contribute.sh — `sparkwright contribute init <team-clone>`: set a team's clone up for contributor mode (SWAS-1291, P3a slice S13;
# design docs/architecture/2026-12-05-contributor-mode-p3-design.md §5, errata E6 beside it; SWAS-1295 task T3 adds the pin writer,
# design docs/architecture/2026-12-05-contributor-mode-p3b-design.md §0.1, errata E5 and E8).
#
# Usage:
#   sh scripts/contribute.sh init <team-clone>
#   sh scripts/contribute.sh --help
#   sh scripts/contribute.sh --selftest
#
# Notes:
#   init: a PERSON runs it, in their own terminal (it asks questions on /dev/tty). In order:
#         1. refuses, writing nothing, when the clone's toplevel carries the kit's principles marker, when the clone or its git common dir
#            is the kit's own checkout (or inside it), or when HEAD or any refs/remotes/*/HEAD tree carries BOTH adoption markers;
#         2. asks kit_remote for the write remote (refuses when it does; the recovery is `git config remote.pushDefault <team remote>`),
#            then needs that remote's URL to be ONE agreed URL (its url, its push url and any rewrite equal) of a host shape: https
#            with no userinfo, ssh://, or scp-like; a path, file:// or helper remote is refused;
#         3. acts only when kit_mode answers `contributor` for that remote (definite or unverified): it appends `.claude/settings.local.json`
#            and `.kit-run/`, each only if absent, to the file `git rev-parse --git-path info/exclude` names (a linked worktree works);
#         4. only when the answer is `contributor definite`, it reads the default branch from the forge (`git ls-remote --symref`), shows
#            the remote and its URL, asks the person to confirm, asks for the agent account login and for the repo brief's source
#            (init never picks either on its own), and writes the clone's pin ~/.sparkwright/clones/<key>/pin (<key> = sha256 of the
#            realpath of `git rev-parse --git-common-dir`) with `remote:`, `default-branch:`, `agent-login:`, `brief-source:` and
#            `pre-push:`, `lfs:`, `hooks-dir:`, `sign-in-helper:` and `written-at:`, plus the outbox directory <repo-root>/outbox/<key>/;
#            (T4, SWAS-1295, design p3b §0.1 and §3: init detects a pre-push hook in every scope's hooks directory, `.git/hooks`, any
#            `hook.<name>.event=pre-push` and the tracked hook sources, and asks the one opt-in question only when it finds one; detects LFS;
#            records the one core.hooksPath directory that lies in an agent-writable place, with a hash of its file names and contents, and refuses one that is not plain or is spelled with .. (SWAS-1582); and
#            lists the user-scope sign-in helper commands, one confirmation each. No `launchers:` field: errata E10 retired it.)
#         5. prints what it wrote, the settings text, the recipe path, the per-repo root and the C12 notice.
#         An adopted repo or a repo whose mode is not contributor writes nothing and says so. Every refusal writes no pin.
# POSIX sh; dash-clean.
# What it changes: `init` appends up to two lines (`.claude/settings.local.json`, `.kit-run/`) to the clone's git exclude file, in contributor mode only; in `contributor definite` mode, after the person confirms, it also writes the pin file ~/.sparkwright/clones/<key>/pin and creates the directory ~/.sparkwright/repos/<host>/<path>/outbox/<key>/ (mode 700, the pin 600); it then runs the repo brief generator (`scripts/contrib-brief.sh <clone>`, SWAS-1339), which writes only under ~/.sparkwright/repos/<host>/<path>/brief/ and fetches objects into the clone (a failure there is printed with the retry line and init still exits 0); it touches no tracked file, ref, remote or git config of its own. `--help` and `--selftest` write nothing outside the selftest's own mktemp dir.
# Guardrails: acts only after kit_mode answers contributor (anything else, and a failed read of the answer, writes nothing); the pin is written last, only after every refusal test, every question and every path is settled, so a refusal or a declined question leaves no pin; each exclude line is added only if absent; the exclude path is the one git names, never a guessed .git/info/exclude; the questions are read from /dev/tty only; the network is kit_mode's own read-only probe and one `git ls-remote --symref` of the agreed URL from a throwaway dir under kit_mode_git's environment (never the clone's own config); no other file is written. The T4 detections only read: git config and tree reads, `find` and a sha256 over the one recorded hooks directory, and `jq` over the person's own ~/.claude/settings.json (read by this script, in the person's terminal, never by an agent).
set -eu
CT_SCRIPTS=$(CDPATH='' cd "$(dirname "$0")" && pwd)
CT_SELF="$CT_SCRIPTS/$(basename "$0")"
KM_LIB="$CT_SCRIPTS/kit-mode-lib.sh"
# shellcheck source=/dev/null
. "$KM_LIB"

CT_LINES='.claude/settings.local.json
.kit-run/'
CT_TTY=/dev/tty   # CT-TTY
CT_C12='while an agent works in this clone, do not open it in an IDE with language servers or tasks on, and do not `cd` into it in a shell whose prompt activates mise, asdf or direnv; open a fresh clone for your own editing'

usage() {
  cat >&2 <<'EOF'
usage:
  sh scripts/contribute.sh init <team-clone>
  sh scripts/contribute.sh --help
  sh scripts/contribute.sh --selftest
EOF
  exit 2
}

die() { printf 'contribute: %s\n' "$*" >&2; exit 1; }

# ct_git <args> — git with the guard's read hardening: no replace objects, fsmonitor and hooks off
ct_git() { git --no-replace-objects -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }

# ct_lsremote <clone> <remote> — the forge's HEAD symref (the one network read init makes itself; the selftest copy swaps this line for a fixture file).
# It reads the agreed URL CT_P_URL (set by ct_remote_url first) from a fresh throwaway git dir under kit_mode_git's environment (no global or system config,
# no prompt, batch ssh), the same environment kit_mode's own probe uses. It never runs in the clone, so no clone-local config (sshCommand, insteadOf,
# a credential helper, uploadpack), which an agent may have written, reaches this network call in the person's terminal.
ct_lsremote() ( _ct_ld=$(mktemp -d "${TMPDIR:-/tmp}/kit-ct.XXXXXX") || exit 1; trap 'rm -rf "$_ct_ld"' EXIT; GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q "$_ct_ld" > /dev/null 2>&1 || exit 1; [ -n "${CT_P_URL-}" ] || exit 1; kit_mode_git "$_ct_ld" ls-remote --symref "$CT_P_URL" HEAD )   # CT-LSREMOTE

# ct_vis <text> — the text with every control character removed (newlines included), for printing agent-reachable values (config, remote names,
# paths, settings) in the person's terminal: an escape sequence in such a value cannot rewrite the screen or fake a prompt. ct_visblock keeps newlines.
# Both keep printable ASCII only (an allow-list), so C1 controls, raw or UTF-8 encoded, are dropped too. ct_ascii tests that a value is printable ASCII.
ct_vis() { printf '%s' "$1" | LC_ALL=C tr -cd '\040-\176'; }
ct_visblock() { LC_ALL=C tr -cd '\012\040-\176'; }
ct_ascii() { [ -z "$(printf '%s' "$1" | LC_ALL=C tr -d '\040-\176')" ]; }
ct_refuse() { printf 'contribute init: refused, nothing written: %s\n' "$(ct_vis "$*")" >&2; return 1; }

ct_sha256() {  # stdin -> the hex digest
  if command -v sha256sum > /dev/null 2>&1; then sha256sum | cut -d ' ' -f 1; return 0; fi
  if command -v shasum > /dev/null 2>&1; then shasum -a 256 | cut -d ' ' -f 1; return 0; fi
  return 1
}

# ct_append <file> <line> — adds the line unless a whole line already equals it; prints `wrote` or `present`
ct_append() {
  if grep -qxF -- "$2" "$1" 2>/dev/null; then printf 'present'; return 0; fi
  if [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ]; then printf '\n' >> "$1"; fi
  printf '%s\n' "$2" >> "$1"
  printf 'wrote'
}

# ct_root <push url> — prints ~/.sparkwright/repos/<host>/<path...>/<repo>/ for an https, ssh:// or scp-like url; fails on any shape it does not know
ct_root() {
  case "$1" in
    *://*) _cu=${1#*://}; _ca=${_cu%%/*}; _cp=${_cu#*/}; _ch=${_ca#*@} ;;
    *:*) _cu=${1#*@}; _ch=${_cu%%:*}; _cp=${_cu#*:} ;;
    *) return 1 ;;
  esac
  _ch=${_ch%%:*}; _cp=${_cp%/}; _cp=${_cp%.git}
  case "$_ch" in ''|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  case "$_cp" in ''|/*|-*|*[!A-Za-z0-9._/-]*|..|../*|*/..|*/../*) return 1 ;; esac
  # display text: the literal "~/" is the printed hint, never expanded as a path
  # shellcheck disable=SC2088
  printf '~/.sparkwright/repos/%s/%s/\n' "$_ch" "$_cp"
}

ct_nothing() {  # <answer> — the clone is not in contributor mode: say so, write nothing
  printf 'contribute init: nothing written. This clone answers "%s", and contributor setup applies only to a clone whose default branch does not carry the kit.\n' "$1"
}

# ---------------------------------------------------------------------------
# the local refusals (nothing is written before they pass)
# ---------------------------------------------------------------------------
# ct_cdir <abs clone> — prints the physical path of `git rev-parse --git-common-dir`
ct_cdir() {
  _ct_cd=$(ct_git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$_ct_cd" in /*) ;; *) _ct_cd="$1/$_ct_cd" ;; esac
  CDPATH='' cd "$_ct_cd" 2>/dev/null && pwd -P
}

# ct_inside_kit <physical dir> — succeeds when the dir is the kit's own root or inside it (KM_KIT_ROOT, set by kit_mode_kit_root)
ct_inside_kit() {
  case "$1/" in "$KM_KIT_ROOT/"*) return 0 ;; esac
  return 1
}

# ct_has_markers <clone> <rev> — succeeds when the rev's tree holds BOTH adoption markers (the pair kit_mode's tree judgement reads)
ct_has_markers() {
  _ct_hm=$(ct_git -C "$1" ls-tree "$2" -- .claude/hooks/guard-core.sh REQUIRED-CHECKS.md 2>/dev/null) || return 1
  case "$_ct_hm" in *guard-core.sh*) ;; *) return 1 ;; esac
  case "$_ct_hm" in *REQUIRED-CHECKS.md*) return 0 ;; esac
  return 1
}

# ct_markers_any <clone> — succeeds when HEAD, or any refs/remotes/*/HEAD, carries both markers
ct_markers_any() {
  if ct_has_markers "$1" HEAD; then return 0; fi
  _ct_mr=$(ct_git -C "$1" for-each-ref --format='%(refname)' refs/remotes 2>/dev/null) || _ct_mr=
  _ct_old=$IFS; IFS='
'
  for _ct_mn in $_ct_mr; do
    case "$_ct_mn" in
      refs/remotes/*/HEAD) if ct_has_markers "$1" "$_ct_mn"; then IFS=$_ct_old; return 0; fi ;;
    esac
  done
  IFS=$_ct_old
  return 1
}

# ct_guards <abs clone> — the refusals that need no network and no question; returns 1 (the reason said) on the first that holds
ct_guards() {
  _ct_t=$(ct_git -C "$1" rev-parse --show-toplevel 2>/dev/null) || { ct_refuse "this repository has no work tree, so there is nothing to pin"; return 1; }
  _ct_t=$(CDPATH='' cd "$_ct_t" && pwd -P) || return 1
  _ct_g=$(ct_cdir "$1") || { ct_refuse "the git common dir could not be read"; return 1; }
  if [ -z "${KM_KIT_ROOT-}" ]; then ct_refuse "the kit's own root could not be resolved, so the kit's checkout cannot be told apart"; return 1; fi
  if ct_inside_kit "$_ct_t" || ct_inside_kit "$_ct_g"; then ct_refuse "this is the kit's own checkout (the guard's protected root)"; return 1; fi   # MUT-CTKIT
  if _km_marker "$_ct_t"; then ct_refuse "the toplevel carries the kit's principles marker, so this repo is the kit or has adopted it"; return 1; fi
  if ct_markers_any "$1"; then ct_refuse "HEAD or a remote-tracking HEAD carries both adoption markers, so this repo has adopted the kit"; return 1; fi
  return 0
}

# ---------------------------------------------------------------------------
# the remote and its URL
# ---------------------------------------------------------------------------
# ct_agreed <clone> <remote> — prints the remote's agreed URL: its raw url, its effective url and its one effective push url byte-equal
ct_agreed() {
  _ct_ar=$(ct_git -C "$1" config --get-all "remote.$2.url" 2>/dev/null) || return 1
  _ct_ae=$(ct_git -C "$1" remote get-url "$2" 2>/dev/null) || return 1
  _ct_ap=$(ct_git -C "$1" remote get-url --push --all "$2" 2>/dev/null) || return 1
  if [ -z "$_ct_ar" ] || [ "$_ct_ar" != "$_ct_ae" ] || [ "$_ct_ae" != "$_ct_ap" ]; then return 1; fi
  printf '%s\n' "$_ct_ar"
}

# ct_url_check <url> <what> — succeeds for a URL init may record; else says why (never printing userinfo) and returns 1
ct_url_check() {
  case "$1" in
    https://*) _ct_ua=${1#https://}; _ct_ua=${_ct_ua%%/*}
      case "$_ct_ua" in *@*) ct_refuse "the URL of $2 carries a username before the host (https://<username>@${_ct_ua#*@}/...). That is a username, not necessarily a token, and it is refused either way: remove it from the URL and let a credential helper or 'gh auth login' supply it"; return 1 ;; esac   # MUT-CTUSER
      ;;
  esac
  if ! kit_mode_url_ok "$1"; then ct_refuse "the URL of $2 is not a host URL of a shape the pin records (https:// with no userinfo, ssh://, or scp-like git@host:path); a path, file:// or helper remote is refused"; return 1; fi
  return 0
}

# ct_remote_url <clone> <remote> — sets CT_P_URL to the remote's agreed, acceptable URL, or refuses
ct_remote_url() {
  CT_P_URL=$(ct_agreed "$1" "$2") || { ct_refuse "remote $2 has no single agreed URL (its url, its push url and any insteadOf or pushInsteadOf rewrite must all agree); fix the remote and rerun"; return 1; }
  ct_url_check "$CT_P_URL" "remote $2"
}

# ct_default_branch <clone> <remote> — prints the forge's default branch name from `ls-remote --symref`
ct_default_branch() {
  _ct_ds=$(ct_lsremote "$1" "$2") || return 1
  _ct_dn=$(kit_mode_head_branch "$_ct_ds") || return 1
  ct_branch_ok "$_ct_dn" || return 1
  printf '%s\n' "$_ct_dn"
}

# ct_branch_ok <name> — a branch name `git check-ref-format --branch` accepts, never leading with -
ct_branch_ok() {
  case "$1" in ''|-*|*[[:space:]]*|*[[:cntrl:]]*) return 1 ;; esac
  git check-ref-format --branch "$1" > /dev/null 2>&1
}

# ---------------------------------------------------------------------------
# the questions (read from the person's terminal only, through fd 3)
# ---------------------------------------------------------------------------
ct_open_tty() {
  if ! ( : < "$CT_TTY" ) 2> /dev/null; then ct_refuse "init asks the person questions and needs a terminal ($CT_TTY); run it in your own terminal"; return 1; fi
  exec 3< "$CT_TTY"
}
ct_ask() {  # <prompt> — prints it, reads one line into _ct_reply; fails at the end of input
  printf '%s ' "$(ct_vis "$1")"
  _ct_reply=
  IFS= read -r _ct_reply <&3 || { printf '\n'; return 1; }
  return 0
}
ct_yes() { case "$_ct_reply" in y|Y|yes|Yes|YES) return 0 ;; esac; return 1; }

ct_login_ok() {  # a forge login: letters, digits, . _ -, starting with a letter or digit, at most 64 characters
  case "$1" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  [ "${#1}" -le 64 ]
}

# the brief seam (SWAS-1339 O9): the function init calls after the pin is committed; only the selftest copy swaps this line (no env seam)
CT_BRIEF_FN=ct_brief_run   # CT-BRIEF
# ct_brief_run <clone> — the repo brief generator, in this terminal, from the kit this script lives in
ct_brief_run() { sh "$CT_SCRIPTS/contrib-brief.sh" "$1"; }
# ct_brief_retry — the brief failed (it printed its own refusal): the pin stays, init still exits 0
ct_brief_retry() { printf 'contribute init: the pin is written, but the repo brief was not (see the refusal above); run `sh %s/sparkwright contrib brief %s` in a terminal to retry\n' "$(ct_vis "$CT_SCRIPTS")" "$(ct_vis "$_clone")"; }

# ct_url_norewrite <url> — a URL the person typed must come back byte-equal from `git ls-remote --get-url` in the clone (no insteadOf rewrite)
ct_url_norewrite() {
  _ct_gu=$(ct_git -C "$CT_P_CLONE" ls-remote --get-url "$1" 2>/dev/null) || _ct_gu=
  [ "$_ct_gu" = "$1" ] || { ct_refuse "git rewrites that brief source URL through an insteadOf setting in this clone's configuration, so the brief would be read from a different place than the one you typed; type the URL git will use, or remove the rewrite"; return 1; }   # MUT-CTNOREWRITE
}

# ct_brief_others <clone> <remote> — prints one `<name> <url>` line per OTHER remote whose agreed URL init may record
ct_brief_others() {
  for _ct_bx in $(ct_git -C "$1" remote 2>/dev/null); do
    if [ "$_ct_bx" = "$2" ]; then continue; fi
    _ct_bu=$(ct_agreed "$1" "$_ct_bx") || continue
    if ct_url_check "$_ct_bu" "remote $_ct_bx" 2> /dev/null; then printf '%s %s\n' "$_ct_bx" "$_ct_bu"; fi
  done
}

# ct_brief_branch <url> — asks for the brief's branch (typed, never defaulted) and sets CT_P_BRIEF
ct_brief_branch() {
  ct_ask "Branch of that repo to read the brief from:" || { ct_refuse "no answer for the brief branch"; return 1; }
  if ! ct_branch_ok "$_ct_reply"; then ct_refuse "that is not a valid branch name"; return 1; fi
  CT_P_BRIEF="$1 $_ct_reply"
}

# ct_brief_typed — asks for a URL, checks it, then asks the branch
ct_brief_typed() {
  ct_ask "Type the team repo URL to read the brief from (https with no userinfo, ssh:// or scp-like):" || { ct_refuse "no answer for the brief source"; return 1; }
  _ct_bt=$_ct_reply
  ct_url_check "$_ct_bt" "the brief source" || return 1
  ct_url_norewrite "$_ct_bt" || return 1
  ct_brief_branch "$_ct_bt"
}

# ct_brief_choose <others> — lists the pinned remote and the others, asks a number or a typed URL
ct_brief_choose() {
  printf 'brief-source candidates:\n  1) %s %s (the pinned remote; default branch %s)\n' "$(ct_vis "$CT_P_REMOTE")" "$(ct_vis "$CT_P_URL")" "$(ct_vis "$CT_P_BRANCH")"
  _ct_bi=1
  while IFS= read -r _ct_bl; do _ct_bi=$((_ct_bi+1)); printf '  %s) %s\n' "$_ct_bi" "$(ct_vis "$_ct_bl")"; done <<CTEOF
$1
CTEOF
  ct_ask "Choose a number, or type a team repo URL:" || { ct_refuse "no answer for the brief source"; return 1; }
  case "$_ct_reply" in
    ''|*[!0-9]*) ct_url_check "$_ct_reply" "the brief source" || return 1; ct_url_norewrite "$_ct_reply" || return 1; ct_brief_branch "$_ct_reply"; return ;;
  esac
  if [ "$_ct_reply" = 1 ]; then ct_brief_branch "$CT_P_URL"; return; fi
  _ct_bi=1; _ct_bn=$_ct_reply
  while IFS= read -r _ct_bl; do
    _ct_bi=$((_ct_bi+1))
    if [ "$_ct_bi" = "$_ct_bn" ]; then ct_brief_branch "${_ct_bl#* }"; return; fi
  done <<CTEOF
$1
CTEOF
  ct_refuse "that number is not on the list"
}

# ct_brief_pick <clone> — sets CT_P_BRIEF "<URL> <branch>" from the person's answers; with no other remote it proposes the pinned URL and branch
ct_brief_pick() {
  CT_P_CLONE=$1
  _ct_bo=$(ct_brief_others "$1" "$CT_P_REMOTE")
  if [ -n "$_ct_bo" ]; then ct_brief_choose "$_ct_bo"; return; fi
  ct_ask "Read the repo brief from $CT_P_URL, branch $CT_P_BRANCH? [y/N]" || { ct_refuse "no answer for the brief source"; return 1; }
  if ct_yes; then CT_P_BRIEF="$CT_P_URL $CT_P_BRANCH"; return 0; fi
  ct_brief_typed
}

# ---------------------------------------------------------------------------
# the pin's detections (SWAS-1295 T4; design p3b §0.1 and §3): pre-push, LFS, the pinned hooks directory, the sign-in helper. They only read.
# ---------------------------------------------------------------------------
CT_NL='
'
CT_HELPER_KEYS='apiKeyHelper awsAuthRefresh awsCredentialExport'
# the temp roots of the guard's _T13_TEMPS; keep the two lists the same
CT_TEMPS='/tmp /private/tmp /var/tmp /private/var/tmp /var/folders /private/var/folders'   # MUT-CTHDTEMPS

ct_head_ok() { ct_git -C "$1" rev-parse --verify -q HEAD > /dev/null 2>&1; }

# ct_top <clone> — the physical toplevel of the work tree
ct_top() {
  _ct_tp=$(ct_git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
  CDPATH='' cd "$_ct_tp" 2>/dev/null && pwd -P
}

# ct_hooks_paths <clone> — one line per core.hooksPath value of every scope (system, global, local, worktree, with includes), ~ expanded, made
# absolute against the toplevel. Not ct_git: its own -c core.hooksPath would add a value. Nothing set prints nothing.
ct_hooks_paths() {
  _ct_hv=$(git --no-replace-objects -c core.fsmonitor=false -C "$1" config --type=path --get-all core.hooksPath 2>/dev/null) || { _ct_hr=$?; [ "$_ct_hr" = 1 ] || return 1; _ct_hv=; }
  _ct_hw=$(ct_top "$1") || return 1
  while IFS= read -r _ct_hl; do
    [ -n "$_ct_hl" ] || continue
    case "$_ct_hl" in /*) printf '%s\n' "$_ct_hl" ;; *) printf '%s/%s\n' "$_ct_hw" "$_ct_hl" ;; esac
  done <<CTEOF
$_ct_hv
CTEOF
}

# ct_prepush_sources <clone> — one line per pre-push source: an executable pre-push in any scope's hooks dir or in .git/hooks, any
# hook.<name>.event=pre-push, a tracked .husky/pre-push or pre-push under a tracked core.hooksPath directory of HEAD. Empty when none.
ct_prepush_sources() {
  _ct_pt=$(ct_top "$1") || return 1
  _ct_pc=$(ct_cdir "$1") || return 1
  _ct_pp=$(ct_hooks_paths "$1") || return 1
  _ct_pd="$_ct_pp${_ct_pp:+$CT_NL}$_ct_pc/hooks"
  while IFS= read -r _ct_pl; do
    if [ -f "$_ct_pl/pre-push" ] && [ -x "$_ct_pl/pre-push" ]; then printf 'hooks directory: %s\n' "$_ct_pl"; fi
  done <<CTEOF
$_ct_pd
CTEOF
  _ct_pe=$(ct_git -C "$1" config --get-regexp '^hook\..*\.event$' 2>/dev/null) || _ct_pe=
  while IFS= read -r _ct_pl; do
    case "$_ct_pl" in *' pre-push') printf 'config hook: %s\n' "${_ct_pl%% *}" ;; esac
  done <<CTEOF
$_ct_pe
CTEOF
  ct_head_ok "$1" || return 0
  _ct_cand=.husky/pre-push
  while IFS= read -r _ct_pl; do
    case "$_ct_pl" in "$_ct_pt/"*) _ct_cand="$_ct_cand$CT_NL${_ct_pl#"$_ct_pt/"}/pre-push" ;; esac
  done <<CTEOF
$_ct_pp
CTEOF
  while IFS= read -r _ct_pl; do
    _ct_pf=$(ct_git -C "$1" ls-tree --full-tree --name-only HEAD -- "$_ct_pl") || return 1
    if [ -n "$_ct_pf" ]; then printf 'tracked source: %s\n' "$_ct_pl"; fi
  done <<CTEOF
$_ct_cand
CTEOF
}

# ct_prepush_ask <clone> — sets CT_P_PREPUSH (none | present-opted-in | present-not-opted-in); asks the one question only when a pre-push hook is found
ct_prepush_ask() {
  CT_P_PREPUSH=none
  _ct_ps=$(ct_prepush_sources "$1") || { ct_refuse "this clone's pre-push hooks could not be read"; return 1; }
  [ -n "$_ct_ps" ] || return 0   # MUT-CTPPDET
  printf 'This clone has a pre-push hook. An agent push runs with hooks off, so it would not run for the agent:\n'
  printf '%s\n' "$_ct_ps" | ct_visblock | sed 's/^/  /'
  ct_ask "May agent pushes skip this repo's pre-push hook? [y/N]" || { ct_refuse "no answer for the pre-push question"; return 1; }
  if ct_yes; then CT_P_PREPUSH=present-opted-in; else CT_P_PREPUSH=present-not-opted-in; fi   # MUT-CTPPANS
}

# ct_lfs <clone> — succeeds (LFS in use) when any of: a .gitattributes in HEAD's tree names filter=lfs (one ls-tree of HEAD's names, filtered to .gitattributes in the shell, because
# ls-tree refuses :(glob) pathspec magic; then one cat-file per match), info/attributes names it, lfs.repositoryformatversion is set locally, or .git/lfs exists. A read that fails counts as LFS (fail closed).
ct_lfs() {
  _ct_lc=$(ct_cdir "$1") || return 0
  if [ -d "$_ct_lc/lfs" ]; then return 0; fi
  if ct_git -C "$1" config --local --get lfs.repositoryformatversion > /dev/null 2>&1; then return 0; fi
  _ct_la=$(ct_git -C "$1" rev-parse --git-path info/attributes 2>/dev/null) || return 0
  case "$_ct_la" in /*) ;; *) _ct_la="$1/$_ct_la" ;; esac
  if [ -f "$_ct_la" ] && grep -q 'filter=lfs' "$_ct_la"; then return 0; fi
  ct_head_ok "$1" || return 1
  _ct_ll=$(ct_git -c core.quotepath=false -C "$1" ls-tree -r --full-tree --name-only HEAD 2>/dev/null) || return 0   # MUT-CTLFSTREE
  while IFS= read -r _ct_lp; do
    case "$_ct_lp" in .gitattributes|*/.gitattributes) ;; *) continue ;; esac
    _ct_lb=$(ct_git -C "$1" cat-file blob "HEAD:$_ct_lp" 2>/dev/null) || return 0
    case "$_ct_lb" in *filter=lfs*) return 0 ;; esac
  done <<CTEOF
$_ct_ll
CTEOF
  return 1
}

ct_lfs_record() { if ct_lfs "$1"; then CT_P_LFS=yes; else CT_P_LFS=no; fi; }

# ct_phys <abs path> — the physical path of its longest existing directory prefix, followed by the rest as written, so a hooksPath that does not exist
# yet (or holds a symlink or .. above its missing part) is judged where it would land. Fails on a relative path, or a . or .. word in the missing rest.
ct_phys() {
  case "$1" in /*) ;; *) return 1 ;; esac
  _ct_yp=${1%/}; _ct_yr=
  while [ -n "$_ct_yp" ] && [ ! -d "$_ct_yp" ]; do _ct_yr="/${_ct_yp##*/}$_ct_yr"; _ct_yp=${_ct_yp%/*}; done
  case "$_ct_yr/" in */./*|*/../*) return 1 ;; esac
  _ct_yp=$(CDPATH='' cd -P -- "${_ct_yp:-/}" && pwd -P) || return 1   # -P: a .. after a symlink resolves where git would land, not lexically
  printf '%s%s\n' "${_ct_yp%/}" "$_ct_yr"
}

# ct_dangling <abs path> — succeeds when a part of the path is a link that leads nowhere. The guard follows such a link and ct_phys does not, so
# the two would name different folders.
ct_dangling() {
  _ct_gp=${1%/}
  while [ -n "$_ct_gp" ] && [ ! -e "$_ct_gp" ]; do
    [ ! -L "$_ct_gp" ] || return 0
    _ct_gp=${_ct_gp%/*}
  done
  return 1
}

# ct_norm <abs path> — prints the path read as text, as the guard's _t15_norm does: // and . dropped, .. removes the word before it
ct_norm() {
  _ct_nr=${1#/}; _ct_no=
  while [ -n "$_ct_nr" ]; do
    case $_ct_nr in
      */*) _ct_nc=${_ct_nr%%/*}; _ct_nr=${_ct_nr#*/} ;;
      *) _ct_nc=$_ct_nr; _ct_nr= ;;
    esac
    case $_ct_nc in
      ''|.) ;;
      ..) _ct_no=${_ct_no%/*} ;;
      *) _ct_no=$_ct_no/$_ct_nc ;;
    esac
  done
  printf '%s\n' "${_ct_no:-/}"
}

# ct_under <path> <dir> — succeeds when the path is the dir or lies under it; an empty dir (or /) holds nothing
ct_under() {
  _ct_ud=${2%/}
  [ -n "$_ct_ud" ] || return 1
  case "$1/" in "$_ct_ud/"*) return 0 ;; esac
  return 1
}

# ct_under_home <path> — succeeds when the path lies under HOME, as written or physical
ct_under_home() {
  ct_under "$1" "${HOME-}" && return 0
  [ -n "${HOME-}" ] || return 1
  _ct_wh=$(CDPATH='' cd -P -- "$HOME" 2>/dev/null && pwd -P) || return 1
  ct_under "$1" "$_ct_wh"
}

# ct_writable <abs path> <toplevel> <common git dir> — succeeds when the path lies in an agent-writable place: the work tree, a git dir, or a
# temp root. The same answers as the guard's _t17_inplace: a path under HOME is never a temp path.
ct_writable() {
  case "$1/" in "$2/"*|"$3/"*) return 0 ;; esac
  ct_under_home "$1" && return 1
  for _ct_wt in $CT_TEMPS "${TMPDIR-}"; do
    ct_under "$1" "$_ct_wt" && return 0
  done
  return 1
}

# ct_dir_none <dir> <reason> <find test...> — succeeds when nothing in the dir matches; else CT_DP_WHY names the reason
ct_dir_none() {
  _ct_qd=$1; _ct_qr=$2; shift 2
  _ct_qo=$(CDPATH='' cd "$_ct_qd" 2>/dev/null && LC_ALL=C find . "$@" 2>/dev/null) || { CT_DP_WHY='a part of it cannot be read'; return 1; }
  [ -z "$_ct_qo" ] || { CT_DP_WHY=$_ct_qr; return 1; }
}

# ct_dir_top <path that is no folder> — succeeds when nothing is there
ct_dir_top() {
  if [ -L "$1" ]; then CT_DP_WHY='it is a link'; return 1; fi
  [ -e "$1" ] || return 0
  if [ -f "$1" ]; then CT_DP_WHY='it is a plain file where a folder should be'; return 1; fi
  CT_DP_WHY='it is a pipe, socket or device'
  return 1
}

# ct_dir_plain <dir> — the guard's _t17_plain: succeeds when nothing is there, or a folder of at most 100 plain files and folders, none over
# 256 KiB, no newline in a name, all of it readable. Else CT_DP_WHY says why. It opens no file.
ct_dir_plain() {
  CT_DP_WHY=
  if [ ! -d "$1" ]; then ct_dir_top "$1"; return; fi
  _ct_qn=$(CDPATH='' cd "$1" 2>/dev/null && find . 2>/dev/null | head -n 102 | wc -l) || { CT_DP_WHY='a part of it cannot be read'; return 1; }
  [ "$_ct_qn" -le 101 ] || { CT_DP_WHY='it holds more than 100 entries'; return 1; }
  ct_dir_none "$1" 'it holds a link' -type l || return 1
  ct_dir_none "$1" 'it holds a pipe, socket or device' ! -type f ! -type d || return 1
  ct_dir_none "$1" 'it holds a name with a line break' -name "*$CT_NL*" || return 1
  ct_dir_none "$1" 'it holds a file over 256 KiB' -type f -size +512
}

# ct_dir_hash <dir> — sha256 of the text: one `<sha256 of the file> <name relative to the dir>` line per file or link, names sorted bytewise (LC_ALL=C),
# lines joined by a newline, no trailing newline. A directory that does not exist hashes as the empty text.
ct_dir_hash() {
  if [ ! -d "$1" ]; then ct_sha256 < /dev/null; return; fi
  _ct_dl=$(cd "$1" && find . \( -type f -o -type l \) | LC_ALL=C sort) || return 1
  _ct_dd=$(
    while IFS= read -r _ct_df; do
      [ -n "$_ct_df" ] || continue
      _ct_dh=$(ct_sha256 < "$1/$_ct_df") || exit 1   # MUT-CTHDHASH
      printf '%s %s\n' "$_ct_dh" "${_ct_df#./}"
    done <<CTEOF
$_ct_dl
CTEOF
  ) || return 1
  printf '%s' "$_ct_dd" | ct_sha256
}

# ct_phys_why <value> — the refusal for a core.hooksPath value ct_phys cannot place
ct_phys_why() {
  case "$1/" in
    */../*) ct_refuse "hooks-dir: core.hooksPath $1 contains .. and cannot be placed; write the path without it and rerun" ;;
    *) ct_refuse "hooks-dir: core.hooksPath $1 cannot be judged (a . or .. word past its last existing directory); fix it and rerun" ;;
  esac
}

# ct_hooks_dir <clone> — sets CT_P_HOOKSDIR: none, or "<abs dir> <sha256>" for the one core.hooksPath directory (any scope) that lies in an
# agent-writable place, read as text or by where it leads. The recorded path is the physical one.
ct_hooks_dir() {
  CT_P_HOOKSDIR=none
  _ct_hl=$(ct_hooks_paths "$1") || { ct_refuse "hooks-dir: core.hooksPath could not be read"; return 1; }
  _ct_ht=$(ct_top "$1") || { ct_refuse "hooks-dir: the toplevel could not be read"; return 1; }
  _ct_hg=$(ct_cdir "$1") || { ct_refuse "hooks-dir: the git common dir could not be read"; return 1; }
  _ct_hf=
  while IFS= read -r _ct_hq; do
    [ -n "$_ct_hq" ] || continue
    _ct_raw=$_ct_hq
    if ct_dangling "$_ct_raw"; then ct_refuse "hooks-dir: core.hooksPath $_ct_raw goes through a link that leads nowhere; fix or remove the link and rerun"; return 1; fi   # MUT-CTHDDANGLE
    _ct_hx=$(ct_norm "$_ct_raw")   # MUT-CTHDTEXT
    _ct_hq=$(ct_phys "$_ct_raw") || { ct_phys_why "$_ct_raw"; return 1; }   # MUT-CTHDPHYS
    ct_writable "$_ct_hx" "$_ct_ht" "$_ct_hg" || ct_writable "$_ct_hq" "$_ct_ht" "$_ct_hg" || continue
    case "$_ct_raw/" in */../*) ct_refuse "hooks-dir: core.hooksPath $_ct_raw contains .. and the guard never accepts such a path; write it without .. and rerun"; return 1 ;; esac   # MUT-CTHDDOTS
    if [ ! -e "$_ct_hq" ] && [ "$_ct_hx" != "$_ct_hq" ]; then ct_refuse "hooks-dir: core.hooksPath $_ct_raw goes through a link to a folder that does not exist; create the folder (for example, install the project's packages) and rerun"; return 1; fi   # MUT-CTHDLINKMISS
    ct_ascii "$_ct_hq" || { ct_refuse "hooks-dir: the path $_ct_hq holds a byte outside printable ASCII, which the pin does not record; rename it"; return 1; }
    case "$_ct_hq" in *[[:space:]]*) ct_refuse "hooks-dir: the path $_ct_hq contains whitespace, which the pin cannot record; rename it"; return 1 ;; esac   # MUT-CTHDSPACE
    if [ -n "$_ct_hf" ] && [ "$_ct_hf" != "$_ct_hq" ]; then ct_refuse "hooks-dir: core.hooksPath names more than one directory in a place an agent can write ($_ct_hf and $_ct_hq); the pin records one"; return 1; fi   # MUT-CTHDMANY
    _ct_hf=$_ct_hq
  done <<CTEOF
$_ct_hl
CTEOF
  [ -n "$_ct_hf" ] || return 0
  ct_dir_plain "$_ct_hf" || { ct_refuse "hooks-dir: the guard does not check the folder $_ct_hf: $CT_DP_WHY; remove that, or stop using the folder in this clone, and rerun"; return 1; }   # MUT-CTHDPLAIN
  _ct_hh=$(ct_dir_hash "$_ct_hf") || { ct_refuse "hooks-dir: the folder $_ct_hf could not be hashed: a file in it cannot be read, or no sha256 tool works; fix that and rerun"; return 1; }
  CT_P_HOOKSDIR="$_ct_hf $_ct_hh"
}

# ct_helper_ask — lists the user-scope sign-in helper commands in ~/.claude/settings.json (CT_HELPER_KEYS) and asks about each; CT_P_HELPERS gets the
# confirmed `sign-in-helper: <key> <command>` lines. A helper not confirmed stays off (the person signs in another way for contributor sessions).
ct_helper_ask() {
  CT_P_HELPERS=
  _ct_sf="$HOME/.claude/settings.json"
  [ -e "$_ct_sf" ] || return 0
  if ! command -v jq > /dev/null 2>&1; then ct_refuse "sign-in helpers: $_ct_sf exists and jq is not installed, so its helpers cannot be listed; install jq and rerun"; return 1; fi
  _ct_hs=
  for _ct_hk in $CT_HELPER_KEYS; do
    _ct_hv=$(jq -r --arg k "$_ct_hk" '.[$k] | if type == "string" then . else empty end' "$_ct_sf" 2>/dev/null) || { ct_refuse "sign-in helpers: $_ct_sf is not JSON that jq can read, so its helpers cannot be listed"; return 1; }
    case "$_ct_hv" in
      '') continue ;;
      *"$CT_NL"*) ct_refuse "sign-in helpers: the $_ct_hk command spans more than one line, which the pin cannot record"; return 1 ;;
    esac
    ct_ascii "$_ct_hv" || { ct_refuse "sign-in helpers: the $_ct_hk command holds a byte outside printable ASCII, which the pin does not record"; return 1; }
    _ct_hs="$_ct_hs${_ct_hs:+$CT_NL}$_ct_hk $_ct_hv"
  done
  [ -n "$_ct_hs" ] || return 0
  printf 'Sign-in helpers in your user settings. A confirmed helper keeps running in contributor sessions, outside the sandbox, with your credentials; what it runs beyond the guard'"'"'s checks is your declaration:\n'
  while IFS= read -r _ct_hl; do
    printf '  %s\n' "$(ct_vis "$_ct_hl")"
    ct_ask "Keep this helper on for contributor sessions? [y/N]" || { ct_refuse "no answer for the sign-in helper"; return 1; }
    if ct_yes; then CT_P_HELPERS="$CT_P_HELPERS${CT_P_HELPERS:+$CT_NL}sign-in-helper: $_ct_hl"; fi   # MUT-CTHELPER
  done <<CTEOF
$_ct_hs
CTEOF
}

# ---------------------------------------------------------------------------
# the pin
# ---------------------------------------------------------------------------
# ct_pin_keypath <physical common dir> — prints the canonical key path (design G16; the guard's _gm6_key follows the same recipe): L = the path lowercased;
# L = path -> the path; else L exists and is the same directory (a case-insensitive filesystem) -> L; else L exists and is another directory -> rc 2, AMBIGUOUS, no key; else the path.
ct_pin_keypath() {
  _ct_kl=$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z') || return 1
  [ -n "$_ct_kl" ] || return 1
  if [ "$_ct_kl" = "$1" ]; then printf '%s' "$1"; return 0; fi
  if [ -e "$_ct_kl" ] || [ -L "$_ct_kl" ]; then
    if [ "$1" -ef "$_ct_kl" ]; then printf '%s' "$_ct_kl"; return 0; fi   # MUT-CTCASE
    return 2   # MUT-CTAMBIG
  fi
  printf '%s' "$1"
}

# ct_pin_paths <clone> — sets CT_P_KEY, CT_P_PIN and CT_P_OUTBOX, or refuses
ct_pin_paths() {
  case "${HOME-}" in /*) ;; *) ct_refuse "HOME is not an absolute path, so the pin has nowhere to live"; return 1 ;; esac
  _ct_kd=$(ct_cdir "$1") || { ct_refuse "the git common dir could not be read"; return 1; }
  _ct_kr=0; _ct_kp=$(ct_pin_keypath "$_ct_kd") || _ct_kr=$?
  if [ "$_ct_kr" = 2 ]; then ct_refuse "two directories differ only in letter case, so the pin's key is ambiguous; contributor setup refuses an ambiguous path"; return 1; fi
  [ "$_ct_kr" = 0 ] || { ct_refuse "the pin's key path could not be derived"; return 1; }
  CT_P_KEY=$(printf '%s' "$_ct_kp" | ct_sha256) || { ct_refuse "no sha256 tool (sha256sum or shasum) is available"; return 1; }
  CT_P_PIN="$HOME/.sparkwright/clones/$CT_P_KEY/pin"
  _ct_rt=$(ct_root "$CT_P_URL") || { ct_refuse "the per-repo root could not be derived from the remote's URL"; return 1; }
  _ct_rr=${_ct_rt#'~/'}
  CT_P_OUTBOX="$HOME/${_ct_rr}outbox/$CT_P_KEY"
}

# ct_pin_collect <clone> <remote> — every read and question; sets CT_P_*; writes nothing
ct_pin_collect() {
  CT_P_REMOTE=$2
  CT_P_BRANCH=$(ct_default_branch "$1" "$2") || { ct_refuse "the default branch could not be read from $2 (git ls-remote --symref of its agreed URL, HEAD); check access and rerun"; return 1; }
  ct_pin_paths "$1" || return 1
  ct_open_tty || return 1
  printf 'remote: %s %s\ndefault-branch: %s\n' "$2" "$CT_P_URL" "$CT_P_BRANCH"
  ct_ask "Pin remote $2 as the one agent pushes go to? [y/N]" && ct_yes || { ct_refuse "the remote was not confirmed (to pin another, set it first: git config remote.pushDefault <team remote>)"; return 1; }   # MUT-CTCONF
  ct_ask "Login of the agent's own forge account (it needs to push branches and open PRs, nothing more):" || { ct_refuse "no answer for the agent login"; return 1; }
  if ! ct_login_ok "$_ct_reply"; then ct_refuse "that is not a forge login (letters, digits, . _ - only)"; return 1; fi
  CT_P_LOGIN=$_ct_reply
  ct_brief_pick "$1" || return 1
  ct_prepush_ask "$1" || return 1
  ct_lfs_record "$1"
  ct_hooks_dir "$1" || return 1
  ct_helper_ask || return 1
}

# ct_pin_body — the pin's text, from CT_P_*
ct_pin_body() {
  printf 'remote: %s %s\n' "$CT_P_REMOTE" "$CT_P_URL"
  printf 'default-branch: %s\n' "$CT_P_BRANCH"
  printf 'agent-login: %s\n' "$CT_P_LOGIN"
  printf 'brief-source: %s\n' "$CT_P_BRIEF"
  printf 'pre-push: %s\n' "$CT_P_PREPUSH"
  printf 'lfs: %s\n' "$CT_P_LFS"
  printf 'hooks-dir: %s\n' "$CT_P_HOOKSDIR"
  if [ -n "$CT_P_HELPERS" ]; then printf '%s\n' "$CT_P_HELPERS"; else printf 'sign-in-helper: none\n'; fi
  printf 'written-at: %s\n' "$(date +%s)"
}

# ct_pin_commit — creates the outbox, then writes the pin last (a temp file in the pin's directory, then a rename)
ct_pin_commit() {
  ( umask 077; mkdir -p "$CT_P_OUTBOX" "$(dirname "$CT_P_PIN")" ) || { ct_refuse "the pin or outbox directory could not be made"; return 1; }
  _ct_pt="$(dirname "$CT_P_PIN")/.pin.$$"
  ( umask 077; ct_pin_body > "$_ct_pt" ) || { ct_refuse "the pin could not be written"; return 1; }
  mv -f "$_ct_pt" "$CT_P_PIN" || { ct_refuse "the pin could not be put in place"; return 1; }
}

# ---------------------------------------------------------------------------
# init
# ---------------------------------------------------------------------------
ct_exclude_write() {  # <clone> <answer> — appends the two lines to the exclude file git names, prints what it did
  _ex=$(git -C "$1" rev-parse --git-path info/exclude)   # MUT-CTEXPATH
  case "$_ex" in /*) ;; *) _ex="$1/$_ex" ;; esac
  # a symlinked exclude file or exclude directory is refused: an append would write through the link to a file git did not name
  if [ -L "$_ex" ]; then ct_refuse "the exclude file is a symbolic link: $_ex"; return 1; fi   # MUT-CTSYMLINK
  if [ -L "$(dirname "$_ex")" ]; then ct_refuse "the exclude file's directory is a symbolic link: $(dirname "$_ex")"; return 1; fi   # MUT-CTDIRLINK
  mkdir -p "$(dirname "$_ex")"
  [ -e "$_ex" ] || : > "$_ex"
  printf 'contribute init: contributor mode (%s)\n' "$2"
  printf 'exclude file: %s\n' "$_ex"
  _old=$IFS; IFS='
'
  for _l in $CT_LINES; do
    _st=$(ct_append "$_ex" "$_l")
    case "$_st" in wrote) printf '  wrote: %s\n' "$_l" ;; *) printf '  already present: %s\n' "$_l" ;; esac
  done
  IFS=$_old
}

ct_report() {  # <answer> — the settings text, the recipe, the per-repo root, and the pin summary or why there is none
  printf 'settings text: .claude/settings.local.json is yours alone. It is ignored through the exclude file above, so nothing you put there is committed.\n'
  printf 'recipe: RUNBOOK.md in the kit checkout, the contributor-mode section\n'
  _root=$(ct_root "$CT_P_URL") || _root=
  if [ -n "$_root" ]; then printf 'per-repo root: %s\n' "$_root"; else printf 'per-repo root: not derived (the remote has no URL of a known shape)\n'; fi
  if [ "$1" != "contributor definite" ]; then
    printf 'No pin is written: a pin needs the answer "contributor definite" and this clone answers "%s". Nothing else was changed.\n' "$1"
    return 0
  fi
  printf 'pin: %s\n' "$CT_P_PIN"
  ct_visblock < "$CT_P_PIN" | sed 's/^/  /'
  printf 'outbox: %s\n' "$CT_P_OUTBOX"
  printf 'notice (C12): %s\n' "$CT_C12"
}

cmd_init() {
  [ $# -eq 1 ] || usage
  _clone=$1
  [ -d "$_clone" ] || die "not a directory: $_clone"
  _clone=$(CDPATH='' cd "$_clone" && pwd -P)
  git -C "$_clone" rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository: $_clone"
  kit_mode_kit_root "$CT_SELF"
  ct_guards "$_clone" || return 1
  _rem=$(kit_remote "$_clone") || { ct_refuse "no write remote could be chosen (reason above); name the team remote with: git config remote.pushDefault <team remote>"; return 1; }
  ct_remote_url "$_clone" "$_rem" || return 1
  _rc=0; _ans=$(kit_mode_step0) || _rc=$?
  # a step 0 refusal (GIT_DIR, GIT_COMMON_DIR, an exported function ...) writes NOTHING: --git-path could name another repo's exclude file
  if [ "$_rc" -ne 0 ]; then kit_mode_valid_answer "$_ans" || _ans="contributor unverified env"; ct_nothing "$_ans"; return 0; fi   # MUT-CTSTEP0
  _ans=$(kit_mode "$_clone" "$_rem") || :
  kit_mode_valid_answer "$_ans" || _ans="contributor unverified file"
  case "$_ans" in contributor*) ;; *) ct_nothing "$_ans"; return 0 ;; esac   # MUT-CTGATE
  if [ "$_ans" = "contributor definite" ]; then ct_pin_collect "$_clone" "$_rem" || return 1; fi
  ct_exclude_write "$_clone" "$_ans" || return 1
  if [ "$_ans" = "contributor definite" ]; then ct_pin_commit || return 1; fi
  ct_report "$_ans"
  if [ "$_ans" = "contributor definite" ]; then "$CT_BRIEF_FN" "$_clone" || ct_brief_retry; fi   # MUT-CTBRIEFRUN
}

# ---------------------------------------------------------------------------
# selftest: CT01-CT26 by copy: a stub library answers the mode (kit_mode_stub_lib), the script runs from its own copy with its terminal and
# its forge read swapped for fixture files (ct_stub_copy), HOME is a mktemp dir per cell
# ---------------------------------------------------------------------------
CT_ANS_OK='y
agent-bot
y'
ct_fail() { echo "contribute --selftest: FAIL ($1)" >&2; _fail=1; }
ct_stub_copy() {  # <src> <dest>: the copy reads its answers from <kit>/answers and the forge's HEAD symref from <kit>/symref
  sed -e '/# CT-TTY$/s,.*,CT_TTY="$CT_SCRIPTS/../answers"   # CT-TTY,' \
      -e '/# CT-LSREMOTE$/s,.*,ct_lsremote() { cat "$CT_SCRIPTS/../symref"; }   # CT-LSREMOTE,' \
      -e '/# CT-BRIEF$/s,.*,CT_BRIEF_FN=ct_brief_stub; . "$CT_SCRIPTS/../briefstub"   # CT-BRIEF,' "$1" > "$2"
}
ct_mkkit() {  # <dir> <adopted|contributor-definite>: a kit copy; kit_mode_file records any judgement of it (init must never call it)
  mkdir -p "$1/scripts"
  ct_stub_copy "$CT_SELF" "$1/scripts/contribute.sh"
  printf 'ref: refs/heads/main\tHEAD\n0000000000000000000000000000000000000001\tHEAD\n' > "$1/symref"
  kit_mode_stub_lib "$KM_LIB" "$1/scripts/kit-mode-lib.sh" "$2"
  # the brief seam's stand-in (the copy's CT-BRIEF line sources it): it logs each call's argument to ${KM_REC}-brief, notes in ${KM_REC}-brief-pin
  # whether a pin file already existed, and refuses (rc 2, one line) when the cell has made ${KM_REC}-briefrc
  cat > "$1/briefstub" <<'BSEOF'
ct_brief_stub() {
  printf '%s\n' "$1" >> "${KM_REC}-brief"
  for _bsp in "$HOME"/.sparkwright/clones/*/pin; do [ ! -f "$_bsp" ] || : > "${KM_REC}-brief-pin"; done
  if [ -e "${KM_REC}-briefrc" ]; then echo "contrib brief: refused: stub forge unreachable" >&2; return 2; fi
  return 0
}
BSEOF
  cat >> "$1/scripts/kit-mode-lib.sh" <<'RECEOF'

kit_mode_step0() { if [ -n "${KM_STEP0_REFUSE-}" ]; then printf 'contributor unverified env\n'; return 3; fi; return 0; }
kit_mode_file() { printf '%s\n' "$1" >> "$KM_REC"; printf 'contributor definite\n'; return 1; }
RECEOF
}
ct_repo() {  # <dir>: a repo with a named origin (never contacted: the stub answers the mode)
  git init -q "$1" > /dev/null 2>&1 || return 1
  git -C "$1" remote add origin https://example.invalid/team/repo.git
}
ct_abs() {  # <clone> — the exclude file git names for it, made absolute
  _ea=$(git -C "$1" rev-parse --git-path info/exclude)
  case "$_ea" in /*) printf '%s' "$_ea" ;; *) printf '%s/%s' "$1" "$_ea" ;; esac
}
ct_run() {  # <kit> <target>: init with HOME=<cell>/home and the answers in $_cans (default CT_ANS_OK); output in <cell>/out
  mkdir -p "$_cw/home"
  printf '%s\n' "${_cans:-$CT_ANS_OK}" > "$1/answers"
  (cd "$_cw" && HOME="$_cw/home" KM_REC="$_cw/rec" sh "$1/scripts/contribute.sh" init "$2") > "$_cw/out" 2>&1
}
ct_once() {  # <file> <line> — succeeds when exactly one whole line equals it
  [ "$(grep -cxF -- "$2" "$1" 2>/dev/null || :)" = 1 ]
}
ct_pinpath() {  # <repo> <home> — the pin path, computed here by hand (sha256 of the realpath of the git common dir)
  _pp=$(git -C "$1" rev-parse --git-common-dir)
  case "$_pp" in /*) ;; *) _pp="$1/$_pp" ;; esac
  _pp=$(CDPATH='' cd "$_pp" && pwd -P)
  _pl=$(printf '%s' "$_pp" | LC_ALL=C tr 'A-Z' 'a-z')   # the canonical-key recipe, by hand (the ambiguous case is CT24's, never reached here)
  if [ "$_pl" != "$_pp" ] && { [ -e "$_pl" ] || [ -L "$_pl" ]; } && [ "$_pp" -ef "$_pl" ]; then _pp=$_pl; fi
  printf '%s/.sparkwright/clones/%s/pin' "$2" "$(printf '%s' "$_pp" | ct_sha256)"
}
ct_nopin() {  # <label> — init created no clone directory under this cell's HOME, so no pin
  [ ! -e "$_cw/home/.sparkwright/clones" ] || ct_fail "$_cn $1 a pin directory was created"
}
ct_noexcl() {  # <label> <repo> — the exclude file holds no init line
  _nx=$(ct_abs "$2")
  if [ -e "$_nx" ] && grep -qxF -- '.kit-run/' "$_nx"; then ct_fail "$_cn $1 the exclude file was written"; fi
}
ct_outhas() {  # <label> <text>
  grep -qF -- "$2" "$_cw/out" || ct_fail "$_cn $1 the output lacks: $2"
}
ct_sub() { _cb=$_cw; _cw="$_cb/$1"; mkdir -p "$_cw"; _cans=; }   # a sub-cell directory
ct_unsub() { _cw=$_cb; _cans=; }
ct_refused() {  # <label> <repo> <text> — the last run was refused (status in _rc), said <text>, wrote no pin and no exclude line
  [ "$_rc" != 0 ] || ct_fail "$_cn $1 expected a refusal, got 0"
  ct_outhas "$1" "$3"
  ct_nopin "$1"
  ct_noexcl "$1" "$2"
}
ct_decl() {  # <tag> <answers, | for a newline> — a fresh repo; init must refuse and write nothing
  ct_sub "$1"
  ct_repo "$_cw/r" || { ct_fail "$_cn $1 no git for the fixture"; ct_unsub; return 0; }
  _cans=$(printf '%s' "$2" | tr '|' '\n'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused "$1" "$_cw/r" "refused, nothing written"
  ct_unsub
}
ct_urlcase() {  # <tag> <url> <text> [rewrite]: a clone whose origin URL init must refuse, naming <text>, never echoing userinfo
  ct_sub "$1"
  ct_repo "$_cw/r" || { ct_fail "$_cn $1 no git for the fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" remote set-url origin "$2"
  if [ -n "${4-}" ]; then git -C "$_cw/r" config url."https://rewritten.invalid/".insteadOf "https://example.invalid/"; fi
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused "$1" "$_cw/r" "$3"
  if grep -qE 'user@|user:|pw@|tok@' "$_cw/out"; then ct_fail "$_cn $1 the refusal echoed userinfo"; fi
  ct_unsub
}
ct_mktree() {  # <repo> <both|one> — prints a commit that holds the adoption markers (plumbing: the work tree is untouched)
  _ci="$_cw/idx"
  _cbl=$(printf x | git -C "$1" hash-object -w --stdin)
  GIT_INDEX_FILE=$_ci git -C "$1" update-index --add --cacheinfo "100644,$_cbl,REQUIRED-CHECKS.md" || return 1
  if [ "$2" = both ]; then GIT_INDEX_FILE=$_ci git -C "$1" update-index --add --cacheinfo "100644,$_cbl,.claude/hooks/guard-core.sh" || return 1; fi
  _ctr=$(GIT_INDEX_FILE=$_ci git -C "$1" write-tree) || return 1
  git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit-tree -m m "$_ctr"
}
ct_t01() {  # a contributor fixture: both lines written past the file rule; a second run adds nothing
  ct_repo "$_cw/r" || { ct_fail "CT01 no git for the fixture"; return 0; }
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT01 expected 0, got $_rc"
  _ex=$(ct_abs "$_cw/r")
  ct_once "$_ex" ".claude/settings.local.json" || ct_fail "CT01 settings line is not in the exclude file exactly once"
  ct_once "$_ex" ".kit-run/" || ct_fail "CT01 .kit-run/ line is not in the exclude file exactly once"
  [ ! -e "$_cw/rec" ] || ct_fail "CT01 init judged a file write (it must not: the exclude file is its one exemption)"
  grep -qF "per-repo root: ~/.sparkwright/repos/example.invalid/team/repo/" "$_cw/out" || ct_fail "CT01 the per-repo root is missing"
  grep -qF "recipe:" "$_cw/out" && grep -qF "settings text:" "$_cw/out" || ct_fail "CT01 the recipe or the settings text is missing"
  [ ! -e "$_cw/r/.claude" ] && [ ! -e "$_cw/r/.kit-run" ] && [ -z "$(git -C "$_cw/r" status --porcelain)" ] || ct_fail "CT01 init changed the work tree"
  cp "$_ex" "$_cw/snap"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT01 second run: expected 0, got $_rc"
  cmp -s "$_cw/snap" "$_ex" || ct_fail "CT01 a second run changed the exclude file (not idempotent)"
  grep -qF "already present" "$_cw/out" || ct_fail "CT01 the second run does not say the lines were already there"
}
ct_t02() {  # a linked worktree: the lines land where --git-path says, not at <wt>/.git/info/exclude; the pin is keyed on the common dir
  ct_repo "$_cw/r" || { ct_fail "CT02 no git for the fixture"; return 0; }
  git -C "$_cw/r" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m i > /dev/null 2>&1 || { ct_fail "CT02 no commit for the fixture"; return 0; }
  git -C "$_cw/r" worktree add -q "$_cw/wt" -b ctwt > /dev/null 2>&1 || { ct_fail "CT02 no worktree for the fixture"; return 0; }
  [ -f "$_cw/wt/.git" ] || { ct_fail "CT02 the fixture worktree has no .git file"; return 0; }
  ct_run "$_ck" "$_cw/wt" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT02 expected 0, got $_rc"
  _ex=$(ct_abs "$_cw/wt")
  case "$_ex" in "$_cw/wt/.git/"*) ct_fail "CT02 the fixture's git-path is the guessed location" ;; esac
  ct_once "$_ex" ".claude/settings.local.json" || ct_fail "CT02 settings line is not at the --git-path location"
  ct_once "$_ex" ".kit-run/" || ct_fail "CT02 .kit-run/ line is not at the --git-path location"
  [ -f "$_cw/wt/.git" ] || ct_fail "CT02 the worktree's .git file was replaced"
  [ -f "$(ct_pinpath "$_cw/r" "$_cw/home")" ] || ct_fail "CT02 the pin is not at the key of the shared common dir"
  [ -f "$(ct_pinpath "$_cw/wt" "$_cw/home")" ] || ct_fail "CT02 the worktree and the main clone key differently"
}
ct_t03() {  # adopted: nothing written (no exclude line, no pin), and it says so
  ct_repo "$_cw/r" || { ct_fail "CT03 no git for the fixture"; return 0; }
  _ex=$(ct_abs "$_cw/r"); mkdir -p "$(dirname "$_ex")"; [ -e "$_ex" ] || : > "$_ex"
  cp "$_ex" "$_cw/snap"
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT03 adopted: expected 0, got $_rc"
  cmp -s "$_cw/snap" "$_ex" || ct_fail "CT03 the exclude file changed in adopted mode"
  grep -qF "nothing written" "$_cw/out" || ct_fail "CT03 adopted mode does not say nothing was written"
  [ ! -e "$_cw/r/.claude" ] && [ ! -e "$_cw/r/.kit-run" ] || ct_fail "CT03 adopted mode created a path in the clone"
  ct_nopin adopted
}
ct_t04() {  # a written pin: its fields, its keyed path, its mode, the outbox, the C12 notice
  ct_repo "$_cw/r" || { ct_fail "CT04 no git for the fixture"; return 0; }
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT04 expected 0, got $_rc"
  _pn=$(ct_pinpath "$_cw/r" "$_cw/home")
  [ -f "$_pn" ] || { ct_fail "CT04 no pin at the key path $_pn"; return 0; }
  ct_once "$_pn" "remote: origin https://example.invalid/team/repo.git" || ct_fail "CT04 the remote line is wrong or missing"
  ct_once "$_pn" "default-branch: main" || ct_fail "CT04 the default-branch line is wrong or missing"
  ct_once "$_pn" "agent-login: agent-bot" || ct_fail "CT04 the agent-login line is wrong or missing"
  ct_once "$_pn" "brief-source: https://example.invalid/team/repo.git main" || ct_fail "CT04 the brief-source line is wrong or missing"
  _wa=$(sed -n 's/^written-at: //p' "$_pn")
  case "$_wa" in ''|*[!0-9]*) ct_fail "CT04 written-at is not an epoch" ;; esac
  [ "$(ls -ld "$_pn" | cut -c1-10)" = "-rw-------" ] || ct_fail "CT04 the pin is not mode 600"
  _ob="$_cw/home/.sparkwright/repos/example.invalid/team/repo/outbox/$(basename "$(dirname "$_pn")")"
  [ -d "$_ob" ] || ct_fail "CT04 no outbox directory at $_ob"
  ct_outhas CT04 "do not open it in an IDE with language servers or tasks on"
  ct_outhas CT04 "outbox: $_ob"
  ct_once "$(ct_abs "$_cw/r")" ".kit-run/" || ct_fail "CT04 the exclude line was not written beside the pin"
}
ct_t05() {  # URL rules: userinfo (a plain username too), file://, a path, a rewrite; each refused, none echoing userinfo
  ct_urlcase u1 'https://user@example.invalid/team/repo.git' "a username"
  ct_urlcase u2 'https://user:pw@example.invalid/team/repo.git' "a username"
  ct_urlcase u3 'https://tok@example.invalid/team/repo.git' "credential helper"
  ct_urlcase u4 'file:///private/tmp/nowhere.git' "shape the pin records"
  ct_urlcase u5 '/private/tmp/nowhere.git' "shape the pin records"
  ct_urlcase u6 'https://example.invalid/team/repo.git' "single agreed URL" rewrite
}
ct_t06() {  # kit_remote refusals: two remotes and no origin, and a pushDefault that is no remote's name; each names the recovery
  ct_sub ambig
  git init -q "$_cw/r" > /dev/null 2>&1 && git -C "$_cw/r" remote add a https://example.invalid/a/r.git && git -C "$_cw/r" remote add b https://example.invalid/b/r.git || { ct_fail "CT06 no git for the fixture"; ct_unsub; return 0; }
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused ambig "$_cw/r" "git config remote.pushDefault <team remote>"
  ct_unsub
  ct_sub badpd
  ct_repo "$_cw/r" || { ct_fail "CT06 no git for the fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" config remote.pushDefault nonesuch
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused badpd "$_cw/r" "git config remote.pushDefault <team remote>"
  ct_unsub
}
ct_t07() {  # a fork: pushDefault pins the team remote; with no pushDefault the pin names origin, the fork; a second run replaces the pin
  ct_repo "$_cw/r" || { ct_fail "CT07 no git for the fixture"; return 0; }
  git -C "$_cw/r" remote set-url origin https://example.invalid/me/repo.git
  git -C "$_cw/r" remote add upstream https://example.invalid/team/repo.git
  git -C "$_cw/r" config remote.pushDefault upstream
  _cans=$(printf 'y\nagent-bot\n1\nmain'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT07 pushDefault run: expected 0, got $_rc"
  _pn=$(ct_pinpath "$_cw/r" "$_cw/home")
  ct_once "$_pn" "remote: upstream https://example.invalid/team/repo.git" || ct_fail "CT07 the pin does not name the pushDefault remote"
  ct_once "$_pn" "brief-source: https://example.invalid/team/repo.git main" || ct_fail "CT07 the brief-source is not the chosen candidate"
  ct_outhas CT07 "2) origin https://example.invalid/me/repo.git"
  git -C "$_cw/r" config --unset remote.pushDefault
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT07 no-pushDefault run: expected 0, got $_rc"
  ct_once "$_pn" "remote: origin https://example.invalid/me/repo.git" || ct_fail "CT07 with no pushDefault the pin does not name origin"
  ! grep -q '^remote: upstream' "$_pn" || ct_fail "CT07 the second run left the old remote line"
}
ct_t08() {  # a typed brief source: no fork, the proposal declined, a URL and a branch typed
  ct_repo "$_cw/r" || { ct_fail "CT08 no git for the fixture"; return 0; }
  _cans=$(printf 'y\nagent-bot\nn\nhttps://example.invalid/other/brief.git\ntrunk'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT08 expected 0, got $_rc"
  ct_once "$(ct_pinpath "$_cw/r" "$_cw/home")" "brief-source: https://example.invalid/other/brief.git trunk" || ct_fail "CT08 the typed brief-source is not in the pin"
}
ct_t09() {  # the person's answers: a decline, a bad or missing login, a bad brief URL or branch, the end of input; each leaves no pin and no exclude line
  ct_decl d1 'n|y'
  ct_decl d2 'y||y'
  ct_decl d3 'y|bad login!|y'
  ct_decl d4 'y|-dash|y'
  ct_decl d5 'y|agent-bot|n|https://tok@example.invalid/x.git|main'
  ct_decl d6 'y|agent-bot|n|file:///private/tmp/x.git|main'
  ct_decl d7 'y|agent-bot|n|https://example.invalid/x.git|bad..branch'
  ct_decl d8 'y|agent-bot|n|https://example.invalid/x.git|-main'
  ct_decl d9 'y'
  ct_decl d10 'y|agent-bot'
}
ct_t10() {  # mode contributor but unverified: the exclude lines only, no pin, and it says so
  ct_mkkit "$_cw/kit-unv" contributor-definite
  sed 's/_km_say "contributor definite"/_km_say "contributor unverified fetch"/' "$_cw/kit-unv/scripts/kit-mode-lib.sh" > "$_cw/lib.new"
  cat "$_cw/lib.new" > "$_cw/kit-unv/scripts/kit-mode-lib.sh"
  ct_repo "$_cw/r" || { ct_fail "CT10 no git for the fixture"; return 0; }
  ct_run "$_cw/kit-unv" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT10 expected 0, got $_rc"
  ct_once "$(ct_abs "$_cw/r")" ".kit-run/" || ct_fail "CT10 the exclude line was not written"
  ct_outhas CT10 "No pin is written"
  ct_nopin unverified
}
ct_t11() {  # the principles marker in the toplevel
  ct_repo "$_cw/r" || { ct_fail "CT11 no git for the fixture"; return 0; }
  printf '# Engineering Principles & Definition of Done\n' > "$_cw/r/CLAUDE.md"
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused marker "$_cw/r" "principles marker"
}
ct_t12() {  # the kit's own checkout: a target that is the kit root is refused
  mkdir -p "$_cw/kitx"
  cp -R "$_ck/." "$_cw/kitx/"
  ct_repo "$_cw/kitx" || { ct_fail "CT12 no git for the fixture"; return 0; }
  ct_run "$_cw/kitx" "$_cw/kitx" || _rc=$?
  ct_refused kitroot "$_cw/kitx" "the kit's own checkout"
}
ct_t13() {  # both adoption markers: in HEAD refused; one alone passes; in a remote-tracking HEAD refused
  ct_sub both
  ct_repo "$_cw/r" || { ct_fail "CT13 no git for the fixture"; ct_unsub; return 0; }
  _mc=$(ct_mktree "$_cw/r" both) && git -C "$_cw/r" update-ref "$(git -C "$_cw/r" symbolic-ref HEAD)" "$_mc" || { ct_fail "CT13 no plumbing for the fixture"; ct_unsub; return 0; }
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused head "$_cw/r" "adoption markers"
  ct_unsub
  ct_sub one
  ct_repo "$_cw/r" || { ct_fail "CT13 no git for the fixture"; ct_unsub; return 0; }
  _mc=$(ct_mktree "$_cw/r" one) && git -C "$_cw/r" update-ref "$(git -C "$_cw/r" symbolic-ref HEAD)" "$_mc" || { ct_fail "CT13 no plumbing for the fixture"; ct_unsub; return 0; }
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT13 one marker alone: expected 0, got $_rc"
  [ -f "$(ct_pinpath "$_cw/r" "$_cw/home")" ] || ct_fail "CT13 one marker alone: no pin (both are required to refuse)"
  ct_unsub
  ct_sub track
  ct_repo "$_cw/r" || { ct_fail "CT13 no git for the fixture"; ct_unsub; return 0; }
  _mc=$(ct_mktree "$_cw/r" both) && git -C "$_cw/r" update-ref refs/remotes/origin/m "$_mc" && git -C "$_cw/r" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/m || { ct_fail "CT13 no plumbing for the fixture"; ct_unsub; return 0; }
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused tracking "$_cw/r" "adoption markers"
  ct_unsub
}
ct_t14() {  # the forge's default branch cannot be read: no pin
  ct_mkkit "$_cw/kit-nosym" contributor-definite
  : > "$_cw/kit-nosym/symref"
  ct_repo "$_cw/r" || { ct_fail "CT14 no git for the fixture"; return 0; }
  ct_run "$_cw/kit-nosym" "$_cw/r" || _rc=$?
  ct_refused nosymref "$_cw/r" "default branch could not be read"
}
ct_t15() {  # a remote that is not a host shape is refused before any question (no answers are needed)
  ct_urlcase p1 'ssh://git@/team/repo.git' "shape the pin records"
  ct_urlcase p2 'git@:team/repo.git' "shape the pin records"
}
ct_pp_repo() {  # <tag> — a sub-cell with a fresh repo (the caller runs ct_unsub); fails when git cannot make one
  ct_sub "$1"
  ct_repo "$_cw/r" || { ct_fail "$_cn $1 no git for the fixture"; return 1; }
}
ct_pinline() {  # <label> <line> — this cell's pin holds the line exactly once
  ct_once "$(ct_pinpath "$_cw/r" "$_cw/home")" "$2" || ct_fail "$_cn $1 the pin lacks the line: $2"
}
ct_ppcell() {  # <label> <answers after the brief one, | for a newline> <pin line>: init in $_cw/r answers y, agent-bot, y and these; it must exit 0 and write the line
  _cans=$(printf '%s' "y|agent-bot|y${2:+|$2}" | tr '|' '\n'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "$_cn $1 expected 0, got $_rc"
  ct_pinline "$1" "$3"
}
ct_mkhook() {  # <dir> [x]: a pre-push in <dir>, executable (mode 644 when a second argument is given)
  mkdir -p "$1" && printf '#!/bin/sh\nexit 0\n' > "$1/pre-push" || return 1
  if [ -n "${2-}" ]; then chmod 644 "$1/pre-push"; else chmod 755 "$1/pre-push"; fi
}
ct_commit_all() {  # <repo>: commit everything in the work tree (hooks off)
  git -C "$1" add -A > /dev/null 2>&1 && git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m i > /dev/null 2>&1
}
ct_t16() {  # pre-push: the plain sources and the none cases; the base pin's new field names; no launchers field (E10)
  ct_pp_repo base || { ct_unsub; return 0; }
  ct_ppcell base '' "pre-push: none"
  ct_pinline base "lfs: no"; ct_pinline base "hooks-dir: none"; ct_pinline base "sign-in-helper: none"
  if grep -q '^launchers:' "$(ct_pinpath "$_cw/r" "$_cw/home")" 2>/dev/null; then ct_fail "$_cn base the pin carries a launchers field (errata E10 retired it)"; fi
  ct_unsub
  ct_pp_repo ghooks || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.git/hooks" || ct_fail "$_cn ghooks no fixture hook"
  ct_ppcell ghooks 'n' "pre-push: present-not-opted-in"
  ct_outhas ghooks "hooks directory:"
  ct_unsub
  ct_pp_repo lpath || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath .husky/_ && ct_mkhook "$_cw/r/.husky/_" || ct_fail "$_cn lpath no fixture hook"
  ct_ppcell lpath 'y' "pre-push: present-opted-in"
  ct_unsub
  ct_pp_repo nonexec || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.git/hooks" x || ct_fail "$_cn nonexec no fixture hook"
  ct_ppcell nonexec '' "pre-push: none"
  ct_unsub
  ct_pp_repo otherev || { ct_unsub; return 0; }
  git -C "$_cw/r" config hook.fmt.event pre-commit || ct_fail "$_cn otherev no fixture config"
  ct_ppcell otherev '' "pre-push: none"
  ct_unsub
}
ct_t17() {  # pre-push: a global scope shadowed by a local path, an include, hook.<name>.event, tracked sources; each answer; no answer
  ct_pp_repo glob || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath /usr/share/ct-nohooks-none && ct_mkhook "$_cw/ghooks" && git config --file "$_cw/gcfg" core.hooksPath "$_cw/ghooks" || ct_fail "$_cn glob no fixture"
  GIT_CONFIG_GLOBAL="$_cw/gcfg"; export GIT_CONFIG_GLOBAL
  ct_ppcell glob 'y' "pre-push: present-opted-in"
  GIT_CONFIG_GLOBAL=/dev/null; export GIT_CONFIG_GLOBAL
  ct_unsub
  ct_pp_repo incl || { ct_unsub; return 0; }
  ct_mkhook "$_cw/inchooks" && printf '[core]\n\thooksPath = %s\n' "$_cw/inchooks" > "$_cw/inc.cfg" && git -C "$_cw/r" config include.path "$_cw/inc.cfg" || ct_fail "$_cn incl no fixture"
  ct_ppcell incl 'n' "pre-push: present-not-opted-in"
  ct_unsub
  ct_pp_repo cfghook || { ct_unsub; return 0; }
  git -C "$_cw/r" config hook.gitleaks.event pre-push || ct_fail "$_cn cfghook no fixture config"
  ct_ppcell cfghook 'y' "pre-push: present-opted-in"
  ct_outhas cfghook "config hook: hook.gitleaks.event"
  ct_unsub
  ct_pp_repo husky || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.husky" x && ct_commit_all "$_cw/r" || ct_fail "$_cn husky no fixture commit"
  ct_ppcell husky 'n' "pre-push: present-not-opted-in"
  ct_outhas husky "tracked source: .husky/pre-push"
  ct_unsub
  ct_pp_repo trkdir || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.githooks" x && ct_commit_all "$_cw/r" && git -C "$_cw/r" config core.hooksPath .githooks || ct_fail "$_cn trkdir no fixture commit"
  ct_ppcell trkdir 'n' "pre-push: present-not-opted-in"
  ct_outhas trkdir "tracked source: .githooks/pre-push"
  ct_unsub
  ct_pp_repo ansyes || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.git/hooks" || ct_fail "$_cn ansyes no fixture hook"
  ct_ppcell ansyes 'yes' "pre-push: present-opted-in"
  ct_unsub
  ct_pp_repo ansother || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.git/hooks" || ct_fail "$_cn ansother no fixture hook"
  ct_ppcell ansother 'maybe' "pre-push: present-not-opted-in"
  ct_unsub
  ct_pp_repo eof || { ct_unsub; return 0; }
  ct_mkhook "$_cw/r/.git/hooks" || ct_fail "$_cn eof no fixture hook"
  _cans=$(printf 'y\nagent-bot\ny'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused eof "$_cw/r" "no answer for the pre-push question"
  ct_unsub
}
ct_t18() {  # lfs: each detection source gives yes; a .gitattributes that does not name filter=lfs gives no
  ct_pp_repo root || { ct_unsub; return 0; }
  printf '%s\n' '*.bin filter=lfs diff=lfs merge=lfs -text' > "$_cw/r/.gitattributes" && ct_commit_all "$_cw/r" || ct_fail "$_cn root no fixture"
  ct_ppcell root '' "lfs: yes"
  ct_unsub
  ct_pp_repo nested || { ct_unsub; return 0; }
  mkdir -p "$_cw/r/sub/dir" && printf '%s\n' '*.bin filter=lfs diff=lfs merge=lfs -text' > "$_cw/r/sub/dir/.gitattributes" && ct_commit_all "$_cw/r" || ct_fail "$_cn nested no fixture"
  ct_ppcell nested '' "lfs: yes"
  ct_unsub
  ct_pp_repo info || { ct_unsub; return 0; }
  mkdir -p "$_cw/r/.git/info" && printf '%s\n' '*.bin filter=lfs diff=lfs merge=lfs -text' > "$_cw/r/.git/info/attributes" || ct_fail "$_cn info no fixture"
  ct_ppcell info '' "lfs: yes"
  ct_unsub
  ct_pp_repo cfg || { ct_unsub; return 0; }
  git -C "$_cw/r" config lfs.repositoryformatversion 0 || ct_fail "$_cn cfg no fixture"
  ct_ppcell cfg '' "lfs: yes"
  ct_unsub
  ct_pp_repo dir || { ct_unsub; return 0; }
  mkdir -p "$_cw/r/.git/lfs" || ct_fail "$_cn dir no fixture"
  ct_ppcell dir '' "lfs: yes"
  ct_unsub
  ct_pp_repo plain || { ct_unsub; return 0; }
  printf '%s\n' '*.txt text' > "$_cw/r/.gitattributes" && ct_commit_all "$_cw/r" || ct_fail "$_cn plain no fixture"
  ct_ppcell plain '' "lfs: no"
  ct_unsub
}
ct_t19() {  # hooks-dir: the one hooks directory in an agent-writable place, hashed over names and contents; none; more than one, whitespace, .. and a folder that is not plain refused
  ct_pp_repo hd || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath .husky/_ && mkdir -p "$_cw/r/.husky/_" && printf x > "$_cw/r/.husky/_/a" && printf y > "$_cw/r/.husky/_/b" || ct_fail "$_cn hd no fixture"
  _hp=$(CDPATH='' cd "$_cw/r/.husky/_" && pwd -P)
  _hx=$(printf x | ct_sha256); _hy=$(printf y | ct_sha256)
  _hh=$(printf '%s a\n%s b' "$_hx" "$_hy" | ct_sha256)
  ct_ppcell hd '' "hooks-dir: $_hp $_hh"
  ct_unsub
  ct_pp_repo away || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath /usr/share/ct-nohooks-none || ct_fail "$_cn away no fixture"
  ct_ppcell away '' "hooks-dir: none"
  ct_unsub
  ct_pp_repo many || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath .a && git -C "$_cw/r" config --add core.hooksPath .b || ct_fail "$_cn many no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused many "$_cw/r" "more than one directory"
  ct_unsub
  ct_pp_repo space || { ct_unsub; return 0; }
  mkdir -p "$_cw/r/a b" && git -C "$_cw/r" config core.hooksPath 'a b' || ct_fail "$_cn space no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused space "$_cw/r" "contains whitespace"
  ct_unsub
  ct_pp_repo missing || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath nothere/hooks || ct_fail "$_cn missing no fixture"
  _hp=$(CDPATH='' cd "$_cw/r" && pwd -P); _he=$(ct_sha256 < /dev/null)
  ct_ppcell missing '' "hooks-dir: $_hp/nothere/hooks $_he"
  ct_unsub
  ct_pp_repo dotdot || { ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath gone/../x || ct_fail "$_cn dotdot no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused dotdot "$_cw/r" "contains .."
  ct_unsub
  ct_pp_repo lnkdot || { ct_unsub; return 0; }
  ln -s /usr/share "$_cw/r/lnk" && git -C "$_cw/r" config core.hooksPath lnk/../ct-nohooks || ct_fail "$_cn lnkdot no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused lnkdot "$_cw/r" "contains .."
  ct_unsub
  ct_t19_refused
  ct_t19_recorded
}
ct_hdrepo() {  # <tag> — a sub-cell whose core.hooksPath is the empty folder $_hd inside a fresh repo (the caller runs ct_unsub)
  ct_pp_repo "$1" || return 1
  _hd="$_cw/r/.h"
  mkdir -p "$_hd" && git -C "$_cw/r" config core.hooksPath .h || ct_fail "$_cn $1 no fixture"
}
ct_hdrefused() {  # <tag> <reason>: init refuses the sub-cell's repo, naming the reason; ends the sub-cell
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused "$1" "$_cw/r" "$2"
  ct_unsub
}
ct_hdrecorded() {  # <tag> <folder>: init accepts the sub-cell's repo and records that folder's physical path with a hash
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "$_cn $1 expected 0, got $_rc"
  _hp=$(CDPATH='' cd "$2" && pwd -P)
  _hl=$(sed -n 's/^hooks-dir: //p' "$(ct_pinpath "$_cw/r" "$_cw/home")" 2>/dev/null) || _hl=
  [ "${_hl% *}" = "$_hp" ] || ct_fail "$_cn $1 the pin does not record the folder $_hp"
  _hh=${_hl##* }
  [ "${#_hh}" = 64 ] || ct_fail "$_cn $1 the pin records no hash"
}
ct_files_sum() {  # <dir>...: every path under the folders, then a checksum of every plain file
  find "$@" -print | LC_ALL=C sort && find "$@" -type f -exec cksum {} + | LC_ALL=C sort
}
ct_fill() {  # <dir> <n>: n empty files
  _fi=0
  while [ "$_fi" -lt "$2" ]; do _fi=$((_fi+1)); : > "$1/f$_fi" || return 1; done
}
ct_run_capped() {  # <kit> <target> <pipe>: ct_run that is stopped after 10 seconds (no timeout program on macOS); sets _rc
  mkdir -p "$_cw/home"
  printf '%s\n' "$CT_ANS_OK" > "$1/answers"
  (cd "$_cw" && HOME="$_cw/home" KM_REC="$_cw/rec" exec sh "$1/scripts/contribute.sh" init "$2") > "$_cw/out" 2>&1 &
  _rp=$!
  # opening the pipe read-write never blocks, and it releases a reader left waiting on it
  ( sleep 10; kill "$_rp"; : <> "$3" ) > /dev/null 2>&1 &
  _wp=$!
  _rc=0; wait "$_rp" || _rc=$?
  kill "$_wp" 2> /dev/null || :
  wait "$_wp" 2> /dev/null || :
}
ct_t19_refused() {  # each shape the guard does not check is refused, naming its reason
  ct_hdrepo plink || { ct_unsub; return 0; }
  printf x > "$_cw/target" && ln -s "$_cw/target" "$_hd/pre-commit" || ct_fail "$_cn plink no fixture"
  ct_hdrefused plink "it holds a link"
  ct_hdrepo ppipe || { ct_unsub; return 0; }
  mkfifo "$_hd/p" || ct_fail "$_cn ppipe no fixture"
  ct_run_capped "$_ck" "$_cw/r" "$_hd/p"
  ct_refused ppipe "$_cw/r" "it holds a pipe, socket or device"
  ct_unsub
  ct_hdrepo pnl || { ct_unsub; return 0; }
  : > "$_hd/a${CT_NL}b" || ct_fail "$_cn pnl no fixture"
  ct_hdrefused pnl "it holds a name with a line break"
  ct_hdrepo pmany || { ct_unsub; return 0; }
  ct_fill "$_hd" 101 || ct_fail "$_cn pmany no fixture"
  ct_hdrefused pmany "it holds more than 100 entries"
  ct_hdrepo pbig || { ct_unsub; return 0; }
  head -c 262145 /dev/zero > "$_hd/big" || ct_fail "$_cn pbig no fixture"
  ct_hdrefused pbig "it holds a file over 256 KiB"
  ct_hdrepo pfile || { ct_unsub; return 0; }
  rmdir "$_hd" && printf x > "$_hd" || ct_fail "$_cn pfile no fixture"
  ct_hdrefused pfile "it is a plain file where a folder should be"
  ct_hdrepo dangle || { ct_unsub; return 0; }
  ln -s gone "$_cw/r/.dl" && git -C "$_cw/r" config core.hooksPath .dl/hooks || ct_fail "$_cn dangle no fixture"
  ct_hdrefused dangle "a link that leads nowhere"
  ct_pp_repo lnkmiss || { ct_unsub; return 0; }
  mkdir "$_cw/r/.hk" && ln -s .hk "$_cw/r/.pl" && git -C "$_cw/r" config core.hooksPath .pl/_ || ct_fail "$_cn lnkmiss no fixture"
  mkdir -p "$_cw/home"
  _s1=$(ct_files_sum "$_cw/r" "$_cw/home") || ct_fail "$_cn lnkmiss the files could not be listed"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused lnkmiss "$_cw/r" "a link to a folder that does not exist"
  _s2=$(ct_files_sum "$_cw/r" "$_cw/home") || ct_fail "$_cn lnkmiss the files could not be listed again"
  [ -n "$_s1" ] && [ "$_s1" = "$_s2" ] || ct_fail "$_cn lnkmiss the refused init changed a file"
  mkdir "$_cw/r/.hk/_" || ct_fail "$_cn lnkmiss the folder could not be made"
  ct_hdrecorded lnkmiss "$_cw/r/.hk/_"   # the rerun, now that the folder exists
  ct_unsub
  ct_t19_unread
}
ct_t19_unread() {  # an unreadable, empty subfolder, and an unreadable file; root reads both anyway, so the cell is skipped there
  if [ "$(id -u)" = 0 ]; then echo "N/A CT19 unreadable subfolder (running as root): its mode does not stop a read"; return 0; fi
  ct_hdrepo punread || { ct_unsub; return 0; }
  mkdir "$_hd/sub" && chmod 000 "$_hd/sub" || ct_fail "$_cn punread no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  chmod 755 "$_hd/sub" || ct_fail "$_cn punread the mode was not restored"
  ct_refused punread "$_cw/r" "a part of it cannot be read"
  ct_unsub
  ct_hdrepo pfunread || { ct_unsub; return 0; }
  printf x > "$_hd/f" && chmod 000 "$_hd/f" || ct_fail "$_cn pfunread no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  chmod 644 "$_hd/f" || ct_fail "$_cn pfunread the mode was not restored"
  ct_refused pfunread "$_cw/r" "a file in it cannot be read"
  ct_unsub
}
ct_t19_recorded() {  # the limits themselves, a folder reached through a link, and a folder in /var/tmp are recorded
  ct_hdrepo ok100 || { ct_unsub; return 0; }
  ct_fill "$_hd" 100 || ct_fail "$_cn ok100 no fixture"
  ct_hdrecorded ok100 "$_hd"
  ct_unsub
  ct_hdrepo ok256 || { ct_unsub; return 0; }
  head -c 262144 /dev/zero > "$_hd/big" || ct_fail "$_cn ok256 no fixture"
  ct_hdrecorded ok256 "$_hd"
  ct_unsub
  ct_pp_repo vialink || { ct_unsub; return 0; }
  mkdir -p "$_cw/real-hooks" && ln -s "$_cw/real-hooks" "$_cw/r/.ln" && git -C "$_cw/r" config core.hooksPath .ln || ct_fail "$_cn vialink no fixture"
  ct_hdrecorded vialink "$_cw/real-hooks"
  ct_unsub
  ct_pp_repo vartmp || { ct_unsub; return 0; }
  _vt=$(mktemp -d /var/tmp/kit-ct.XXXXXX) || { ct_fail "$_cn vartmp no fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" config core.hooksPath "$_vt" || ct_fail "$_cn vartmp no fixture"
  ct_hdrecorded vartmp "$_vt"
  rmdir "$_vt" || ct_fail "$_cn vartmp the fixture folder was not removed"
  ct_unsub
}
ct_t20() {  # sign-in helper: listed from the user settings, confirmed or not; no answer, unreadable settings refused (needs jq)
  command -v jq > /dev/null 2>&1 || return 0
  ct_pp_repo hy || { ct_unsub; return 0; }
  mkdir -p "$_cw/home/.claude" && printf '{"apiKeyHelper":"/opt/x/get-key --flag","model":"m"}\n' > "$_cw/home/.claude/settings.json" || ct_fail "$_cn hy no fixture"
  ct_ppcell hy 'y' "sign-in-helper: apiKeyHelper /opt/x/get-key --flag"
  ct_outhas hy "/opt/x/get-key --flag"
  ct_unsub
  ct_pp_repo hn || { ct_unsub; return 0; }
  mkdir -p "$_cw/home/.claude" && printf '{"apiKeyHelper":"/opt/x/get-key --flag"}\n' > "$_cw/home/.claude/settings.json" || ct_fail "$_cn hn no fixture"
  ct_ppcell hn 'n' "sign-in-helper: none"
  ct_unsub
  ct_pp_repo hs || { ct_unsub; return 0; }
  mkdir -p "$_cw/home/.claude" && printf '{"apiKeyHelper":"/opt/x/get-key","awsAuthRefresh":"aws sso login"}\n' > "$_cw/home/.claude/settings.json" || ct_fail "$_cn hs no fixture"
  ct_ppcell hs 'y|n' "sign-in-helper: apiKeyHelper /opt/x/get-key"
  _pn=$(ct_pinpath "$_cw/r" "$_cw/home")
  ! grep -q 'awsAuthRefresh' "$_pn" || ct_fail "$_cn hs a declined helper was recorded"
  ! grep -qx 'sign-in-helper: none' "$_pn" || ct_fail "$_cn hs a none line sits beside a confirmed helper"
  ct_unsub
  ct_pp_repo heof || { ct_unsub; return 0; }
  mkdir -p "$_cw/home/.claude" && printf '{"apiKeyHelper":"/opt/x/get-key"}\n' > "$_cw/home/.claude/settings.json" || ct_fail "$_cn heof no fixture"
  _cans=$(printf 'y\nagent-bot\ny'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused heof "$_cw/r" "no answer for the sign-in helper"
  ct_unsub
  ct_pp_repo hbad || { ct_unsub; return 0; }
  mkdir -p "$_cw/home/.claude" && printf '{not json\n' > "$_cw/home/.claude/settings.json" || ct_fail "$_cn hbad no fixture"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused hbad "$_cw/r" "not JSON that jq can read"
  ct_unsub
}
ct_t21() {  # step 0 refuses (the stub answers `contributor unverified env`): nothing is written, though the answer starts with `contributor`
  ct_repo "$_cw/r" || { ct_fail "CT21 no git for the fixture"; return 0; }
  _ex=$(ct_abs "$_cw/r"); mkdir -p "$(dirname "$_ex")"; [ -e "$_ex" ] || : > "$_ex"
  cp "$_ex" "$_cw/snap"
  KM_STEP0_REFUSE=1; export KM_STEP0_REFUSE
  ct_run "$_ck" "$_cw/r" || _rc=$?
  unset KM_STEP0_REFUSE
  [ "$_rc" = 0 ] || ct_fail "CT21 step 0 refusal: expected 0, got $_rc"
  cmp -s "$_cw/snap" "$_ex" || ct_fail "CT21 the exclude file changed after a step 0 refusal"
  ct_outhas CT21 "nothing written"
  ct_nopin step0
}
ct_t22() {  # a symlinked exclude file: refused, and the link's target is never appended to
  ct_repo "$_cw/r" || { ct_fail "CT22 no git for the fixture"; return 0; }
  _ex=$(ct_abs "$_cw/r"); mkdir -p "$(dirname "$_ex")"; rm -f "$_ex"
  printf '# the target\n' > "$_cw/real"; cp "$_cw/real" "$_cw/snap"; ln -s "$_cw/real" "$_ex"
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" != 0 ] || ct_fail "CT22 a symlinked exclude file was accepted (rc 0)"
  cmp -s "$_cw/snap" "$_cw/real" || ct_fail "CT22 the symlink's target was written through"
  ct_outhas CT22 "symbolic link"
  ct_outhas CT22 "nothing written"
  ct_nopin symlink
}
ct_t23() {  # the exclude file's directory (.git/info) is a symlink: refused, and the file behind it is never appended to
  ct_repo "$_cw/r" || { ct_fail "CT23 no git for the fixture"; return 0; }
  _ex=$(ct_abs "$_cw/r"); _ed=$(dirname "$_ex"); rm -rf "$_ed"
  mkdir -p "$_cw/realdir"; printf '# the target\n' > "$_cw/realdir/exclude"; cp "$_cw/realdir/exclude" "$_cw/snap"; ln -s "$_cw/realdir" "$_ed"
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" != 0 ] || ct_fail "CT23 a symlinked exclude directory was accepted (rc 0)"
  cmp -s "$_cw/snap" "$_cw/realdir/exclude" || ct_fail "CT23 the file behind the symlinked directory was written through"
  ct_outhas CT23 "symbolic link"
  ct_outhas CT23 "nothing written"
  ct_nopin dirlink
}
ct_t24() {  # two repos R and r side by side: R's lower-cased common dir is another directory, so the pin's key is ambiguous: refused, nothing written (case-SENSITIVE filesystem and a lower-case fixture root only)
  _ct24_ran=0
  mkdir -p "$_cw/home"
  # its own lower-case root /tmp/kitct24.<pid>: made once (the mutant run reuses it); _ct24_root is set only after this mkdir succeeds, and the EXIT trap removes it
  if [ -z "${_ct24_root:-}" ]; then
    _ct24_p=/tmp/kitct24.$$
    if [ -e "$_ct24_p" ] || [ -L "$_ct24_p" ]; then ct_fail "CT24 the fixture root $_ct24_p already exists (failing closed)"; return 0; fi
    mkdir "$_ct24_p" 2> /dev/null || { ct_fail "CT24 the fixture root $_ct24_p could not be made"; return 0; }
    _ct24_root=$_ct24_p
    ct_repo "$_ct24_root/R" || { ct_fail "CT24 no git for the fixture"; return 0; }
    mkdir -p "$_ct24_root/r"
    if [ -d "$_ct24_root/r/.git" ] || [ "$_ct24_root/r" -ef "$_ct24_root/R" ]; then _ct24_ci=1
    else _ct24_ci=0; ct_repo "$_ct24_root/r" || { ct_fail "CT24 no git for the fixture"; return 0; }; fi
  fi
  if [ "${_ct24_ci:-1}" = 1 ]; then
    echo "N/A CT24 ambiguous path (case-INSENSITIVE filesystem): two directories cannot differ only in case here"; return 0
  fi
  _ct24_ran=1
  _rc=0; ct_run "$_ck" "$_ct24_root/R" || _rc=$?
  ct_refused CT24 "$_ct24_root/R" "two directories differ only in letter case"
}
ct_t25() {  # B14-e: a typed brief URL that a planted local url.<x>.insteadOf rewrites is refused (no pin, no exclude line); B14-e-ok: one with no rewrite is accepted
  ct_sub rw
  ct_repo "$_cw/r" || { ct_fail "CT25 no git for the fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" config url."https://rewritten.invalid/".insteadOf "https://example.invalid/other/"
  _cans=$(printf 'y\nagent-bot\nn\nhttps://example.invalid/other/brief.git\ntrunk'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused rw "$_cw/r" "insteadOf"
  ct_unsub
  ct_sub rwfork
  ct_repo "$_cw/r" || { ct_fail "CT25 no git for the fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" remote set-url origin https://example.invalid/me/repo.git
  git -C "$_cw/r" remote add upstream https://example.invalid/team/repo.git
  git -C "$_cw/r" config remote.pushDefault upstream
  git -C "$_cw/r" config url."https://rewritten.invalid/".insteadOf "https://example.invalid/other/"
  _cans=$(printf 'y\nagent-bot\nhttps://example.invalid/other/brief.git\ntrunk'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  ct_refused rwfork "$_cw/r" "insteadOf"
  ct_unsub
  ct_sub rwok
  ct_repo "$_cw/r" || { ct_fail "CT25 no git for the fixture"; ct_unsub; return 0; }
  git -C "$_cw/r" config url."https://rewritten.invalid/".insteadOf "https://unrelated.invalid/"
  _cans=$(printf 'y\nagent-bot\nn\nhttps://example.invalid/other/brief.git\ntrunk'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT25 rwok expected 0, got $_rc"
  ct_pinline rwok "brief-source: https://example.invalid/other/brief.git trunk"
  ct_unsub
  # rwglob: the rewrite sits in the PERSON'S GLOBAL config (planted through GIT_CONFIG_GLOBAL, the fixture mechanism CT17 uses), not in the clone
  ct_sub rwglob
  ct_repo "$_cw/r" || { ct_fail "CT25 no git for the fixture"; ct_unsub; return 0; }
  git config --file "$_cw/gcfg" url."https://rewritten.invalid/".insteadOf "https://example.invalid/other/" || ct_fail "CT25 rwglob no fixture"
  GIT_CONFIG_GLOBAL="$_cw/gcfg"; export GIT_CONFIG_GLOBAL
  _cans=$(printf 'y\nagent-bot\nn\nhttps://example.invalid/other/brief.git\ntrunk'); _rc=0
  ct_run "$_ck" "$_cw/r" || _rc=$?
  GIT_CONFIG_GLOBAL=/dev/null; export GIT_CONFIG_GLOBAL
  ct_refused rwglob "$_cw/r" "insteadOf"
  ct_unsub
}
ct_t26() {  # O9: after the pin is committed init runs the brief seam once with the clone path; a failing brief prints its refusal and the retry line, and init still exits 0 with the pin
  ct_sub bfail
  ct_repo "$_cw/r" || { ct_fail "CT26 no git for the fixture"; ct_unsub; return 0; }
  : > "$_cw/rec-briefrc"
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT26 bfail: a failing brief must not fail init, got $_rc"
  [ -f "$(ct_pinpath "$_cw/r" "$_cw/home")" ] || ct_fail "CT26 bfail: the pin was not kept"
  ct_pinline bfail "brief-source: https://example.invalid/team/repo.git main"
  ct_outhas bfail "contrib brief: refused: stub forge unreachable"
  ct_outhas bfail "sparkwright contrib brief"
  ct_outhas bfail "in a terminal to retry"
  # the kit path's spelling (TMPDIR raw or physical) is not asserted: the line starts `sh /`, names an absolute path ending in /scripts/sparkwright, and ends with the clone's path
  ct_outhas bfail "/scripts/sparkwright contrib brief $(CDPATH='' cd "$_cw/r" && pwd -P)\` in a terminal"
  grep -qE 'run `sh /[^` ]*/scripts/sparkwright contrib brief /' "$_cw/out" || ct_fail "CT26 bfail: the retry line is not sh <absolute kit path>/scripts/sparkwright contrib brief <clone>"
  [ -f "$_cw/rec-brief" ] && [ "$(wc -l < "$_cw/rec-brief" | tr -d ' ')" = 1 ] || ct_fail "CT26 bfail: the brief seam did not run exactly once"
  ct_unsub
  ct_sub bok
  ct_repo "$_cw/r" || { ct_fail "CT26 no git for the fixture"; ct_unsub; return 0; }
  _rc=0; ct_run "$_ck" "$_cw/r" || _rc=$?
  [ "$_rc" = 0 ] || ct_fail "CT26 bok: expected 0, got $_rc"
  [ -f "$(ct_pinpath "$_cw/r" "$_cw/home")" ] || ct_fail "CT26 bok: no pin"
  _bp=$(CDPATH='' cd "$_cw/r" && pwd -P)
  ct_once "$_cw/rec-brief" "$_bp" || ct_fail "CT26 bok: the brief seam was not run exactly once with the clone path $_bp"
  [ "$(wc -l < "$_cw/rec-brief" 2> /dev/null | tr -d ' ')" = 1 ] || ct_fail "CT26 bok: the brief seam ran more or fewer than once"
  [ -f "$_cw/rec-brief-pin" ] || ct_fail "CT26 bok: the brief ran before the pin was committed"
  ! grep -qF "to retry" "$_cw/out" || ct_fail "CT26 bok: a retry line was printed for a brief that succeeded"
  ct_unsub
}
ct_cleanup() {  # the selftest's one EXIT trap: the temp dir, and CT24's own root only when it is exactly /tmp/kitct24.<digits>
  rm -rf "$_tmpdir"
  case ${_ct24_root:-} in /tmp/kitct24.?*) case ${_ct24_root#/tmp/kitct24.} in ''|*[!0-9]*) : ;; *) rm -rf -- "$_ct24_root" ;; esac ;; esac
}
ct_cell() {  # <kit dir> <CT01..CT26>
  _cw="$_tmpdir/cell-$2"; rm -rf "$_cw"; mkdir -p "$_cw"; _rc=0; _ck=$1; _cn=$2; _cans=
  case "$2" in
    CT01) ct_t01 ;; CT02) ct_t02 ;; CT03) ct_t03 ;; CT04) ct_t04 ;; CT05) ct_t05 ;;
    CT06) ct_t06 ;; CT07) ct_t07 ;; CT08) ct_t08 ;; CT09) ct_t09 ;; CT10) ct_t10 ;;
    CT11) ct_t11 ;; CT12) ct_t12 ;; CT13) ct_t13 ;; CT14) ct_t14 ;; CT15) ct_t15 ;;
    CT16) ct_t16 ;; CT17) ct_t17 ;; CT18) ct_t18 ;; CT19) ct_t19 ;; CT20) ct_t20 ;;
    CT21) ct_t21 ;; CT22) ct_t22 ;; CT23) ct_t23 ;; CT24) ct_t24 ;; CT25) ct_t25 ;; CT26) ct_t26 ;;
  esac
}
ct_mut() {  # <tag> <mode> <sed expr> <cell>: a one-line mutant of a copy of this script, which the named cell must red
  _cm="$_tmpdir/mut-$1"; rm -rf "$_cm"; ct_mkkit "$_cm" "$2"
  sed "$3" "$CT_SELF" > "$_cm/mutant.sh"
  ct_stub_copy "$_cm/mutant.sh" "$_cm/scripts/contribute.sh"
  if cmp -s "$CT_SELF" "$_cm/mutant.sh"; then ct_fail "mutant $1 changed nothing"; return 0; fi
  _sv=$_fail; _fail=0; ct_cell "$_cm" "$4" 2> /dev/null; _red=$_fail; _fail=$_sv
  [ "$_red" -ne 0 ] || ct_fail "mutant $1 survived $4"
}

selftest() {
  _fail=0
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH GIT_INDEX_FILE
  GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
  _tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")"
  trap ct_cleanup EXIT
  ct_mkkit "$_tmpdir/kit-con" contributor-definite
  ct_mkkit "$_tmpdir/kit-ado" adopted
  for _cn in CT01 CT02 CT04 CT05 CT06 CT07 CT08 CT09 CT10 CT11 CT12 CT13 CT14 CT15 CT16 CT17 CT18 CT19 CT20 CT21 CT22 CT23 CT24 CT25 CT26; do ct_cell "$_tmpdir/kit-con" "$_cn"; done
  ct_cell "$_tmpdir/kit-ado" CT03
  ct_mut "follows-a-symlinked-exclude-dir" contributor-definite '/# MUT-CTDIRLINK$/s/.*/  :/' CT23
  ct_mut "writes-after-step0-refusal" contributor-definite '/# MUT-CTSTEP0$/s/.*/  :/' CT21
  ct_mut "follows-a-symlinked-exclude" contributor-definite '/# MUT-CTSYMLINK$/s/.*/  :/' CT22
  ct_mut "writes-in-adopted-mode" adopted '/# MUT-CTGATE$/s/.*/  :/' CT03
  ct_mut "exclude-path-hardcoded" contributor-definite '/# MUT-CTEXPATH$/s,.*,  _ex="$1/.git/info/exclude",' CT02
  ct_mut "userinfo-message-dropped" contributor-definite '/# MUT-CTUSER$/s/.*/  :/' CT05
  ct_mut "kit-checkout-admitted" contributor-definite '/# MUT-CTKIT$/s/.*/  :/' CT12
  ct_mut "remote-not-confirmed" contributor-definite '/# MUT-CTCONF$/s/.*/  :/' CT09
  ct_mut "prepush-not-detected" contributor-definite '/# MUT-CTPPDET$/s/.*/  return 0/' CT16
  ct_mut "prepush-answer-ignored" contributor-definite '/# MUT-CTPPANS$/s/.*/  CT_P_PREPUSH=present-opted-in/' CT17
  ct_mut "lfs-tree-not-read" contributor-definite '/# MUT-CTLFSTREE$/s/.*/  _ct_ll=/' CT18
  ct_mut "hooks-dir-hash-ignores-contents" contributor-definite '/# MUT-CTHDHASH$/s/.*/      _ct_dh=none/' CT19
  ct_mut "hooks-dir-many-admitted" contributor-definite '/# MUT-CTHDMANY$/s/.*/  :/' CT19
  ct_mut "hooks-dir-whitespace-admitted" contributor-definite '/# MUT-CTHDSPACE$/s/.*/  :/' CT19
  ct_mut "hooks-dir-literal-path" contributor-definite '/# MUT-CTHDPHYS$/s/.*/  :/' CT19
  # killed, in order, by the CT19 sub-cells dangle, plink, lnkdot, lnkdot and vartmp
  ct_mut "hooks-dir-dangling-link-admitted" contributor-definite '/# MUT-CTHDDANGLE$/s/.*/  :/' CT19
  ct_mut "hooks-dir-missing-through-link-admitted" contributor-definite '/# MUT-CTHDLINKMISS$/s/.*/  :/' CT19   # killed by lnkmiss
  ct_mut "hooks-dir-plain-test-dropped" contributor-definite '/# MUT-CTHDPLAIN$/s/.*/  :/' CT19
  ct_mut "hooks-dir-dotdot-admitted" contributor-definite '/# MUT-CTHDDOTS$/s/.*/  :/' CT19
  ct_mut "hooks-dir-text-reading-dropped" contributor-definite '/# MUT-CTHDTEXT$/s,.*,  _ct_hx=/ct-no-text-reading,' CT19
  ct_mut "hooks-dir-temp-list-shortened" contributor-definite "/# MUT-CTHDTEMPS\$/s,.*,CT_TEMPS='/tmp /private/tmp'," CT19
  ct_mut "typed-url-rewrite-admitted" contributor-definite '/# MUT-CTNOREWRITE$/s/.*/  :/' CT25
  ct_mut "brief-not-run" contributor-definite '/# MUT-CTBRIEFRUN$/s/.*/  :/' CT26
  if [ "${_ct24_ran-0}" = 1 ]; then ct_mut "ambiguous-key-admitted" contributor-definite '/# MUT-CTAMBIG$/s/.*/  :/' CT24; fi
  if command -v jq > /dev/null 2>&1; then ct_mut "helper-recorded-unconfirmed" contributor-definite '/# MUT-CTHELPER$/s/if ct_yes; then \(.*\); fi/\1/' CT20; fi
  [ "$_fail" -eq 0 ] && { echo "contribute --selftest: OK"; exit 0; } || exit 1
}

case "${1:-}" in
  --selftest) selftest ;;
  --help|-h)  usage_out=$(usage 2>&1 || :); printf '%s\n' "$usage_out"; exit 0 ;;
  init)       shift; cmd_init "$@" ;;
  *)          usage ;;
esac
