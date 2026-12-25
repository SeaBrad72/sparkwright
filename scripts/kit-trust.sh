#!/bin/sh
# What it changes: init, off and refresh write only under ~/.sparkwright/trust/<repo key>/ (the pin, the accepted record, the sets, the accepted copies); match and status are read-only; it never writes the work tree.
# Guardrails: the accepted record is anchored on the agreed remote's protected main; an unreadable or unmatched input fails closed (non-zero exit); the guard refuses agent writes under ~/.sparkwright/trust/.
# kit-trust.sh — the trust anchor library for SWAS-1488 (docs/architecture/2026-12-20-branch-switch-cp-1488-design.md
# D1-D5; errata E1, E4). POSIX sh: it runs under dash and bash.
#
#   sh scripts/kit-trust.sh init --url U [--branch B] --helper <abs-path|none> [--protection yes|no|unread] [--top DIR]
#   sh scripts/kit-trust.sh off [--top DIR]
#   sh scripts/kit-trust.sh refresh [--top DIR] [--hook-timeout SECONDS]
#   sh scripts/kit-trust.sh match <hook|prepush|credential> <work-tree-top>
#   sh scripts/kit-trust.sh status [--top DIR]
#   sh scripts/kit-trust.sh --selftest
#   sh scripts/kit-trust.sh --help
#
# WHAT IT DOES. The forge's default branch is the only anchor (D3). `refresh` asks the pinned URL for exactly
# one ref, fetches it into a private bare cache, checks that the new head descends from the last recorded one,
# and writes `accepted.<sha>/` under the trust directory: the newest copy of each scope-B file (D4), every
# `.kit/*.conf` blob (C4), the trust list itself, and `sets` (per group, one digest per first-parent commit of
# a 200-commit window). `match` answers whether a work tree's files for a group, taken together, equal ONE
# accepted tuple (F5-B1): a lagging tree matches, a mix of two commits' files does not, new bytes do not.
#
# EXIT CODES of match: 0 the group matches one accepted tuple · 1 it does not (stderr names the first
# unaccepted file) · 2 a pin exists but the accepted record is missing, or the pin is not a regular file (L2) · 3 no pin, or a dev clone: nothing
# changes (R7, 4.1) · 64 usage.
# EXIT CODES of refresh (the internal functions return the same numbers): 0 refreshed or unchanged · 10 rate
# limited (F4-M4) · 11 another refresh holds the lock · 12 history rewound or diverged, old record kept (D3) ·
# 13 the accepted commit has no usable .kit/trust-files, or a build step failed · 14 remote unreachable or
# the 10 s budget ran out, old record kept · 15 the cache or the trust directory is not private · 16 the pin
# holds a URL or branch this reader will not use · 17 no usable git.
#
# HARD RULES (D2, D3):
#   * Home comes from the passwd entry (kt_home), never $HOME. No root or path is read from the environment;
#     KIT_GUARD_CORE is never read. The trust root is derived from the home plus the repository key.
#   * Every git call runs through kt_git_exec: `env -i` with a fixed HOME and PATH, SSH_AUTH_SOCK passed
#     through (F4-M6), an absolute git, no system or global config, no replace objects, no prompts, the pinned
#     credential helper only, and a protocol allow-list. A cache is a real private directory whose config is
#     rewritten to fixed bytes before each use; alternates and hooks are deleted (F4-B4).
#
# THE TEST SEAM. The selftest must never touch the real ~/.sparkwright and must not need the network. So the
# internals take the trust root, the remote and the clock as ARGUMENTS (kt_refresh, kt_match_core, kt_prune),
# and the environment of git comes from kt_ctx <home> <helper> <allow-file>. The `file` protocol is allowed
# ONLY when that third argument is 1, and only the in-process selftest ever passes 1: the verbs below pass the
# literal 0, and there is no flag, variable or pin field that can raise it. KT_GIT (the git binary) is a shell
# variable assigned unconditionally at startup, so an environment value cannot reach it; the selftest swaps it
# in-process for stubs that record the environment or hang.

# THE CLEAN ENVIRONMENT (SWAS-1488 T1 round 2). Run as itself, the script first re-executes under an empty
# environment (only a fixed PATH, LC_ALL=C and, when set, SSH_AUTH_SOCK), so GREP_OPTIONS, exported shell
# functions, LC_*, IFS, CDPATH, ENV and BASH_ENV in the caller's environment cannot change a verdict or a digest.
# The marker is a leading ARGUMENT (--kt-clean), stripped on entry; there is no environment marker. This runs
# before any other line and only when the file is started as itself: a caller that SOURCES the file (scripts/
# kit-launch.sh) has its own $0 and is not re-executed. The interpreter stays /bin/sh (dash on Linux).
case ${0##*/} in
  kit-trust.sh)
    if [ "${1-}" = --kt-clean ]; then
      shift
    else
      case $0 in
        */*) _kt_d=${0%/*} ;;
        *) _kt_d=. ;;
      esac
      _kt_d=$(command cd "${_kt_d:-/}" 2>/dev/null && command pwd -P) || exit 126
      if [ -n "${SSH_AUTH_SOCK-}" ]; then
        exec /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C SSH_AUTH_SOCK="$SSH_AUTH_SOCK" /bin/sh "$_kt_d/${0##*/}" --kt-clean "$@"
      fi
      exec /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /bin/sh "$_kt_d/${0##*/}" --kt-clean "$@"
    fi
    ;;
esac

set -u
# The caller's PATH is never trusted: every external tool this script calls (sort, cut, tar, mv, mktemp, find,
# stat, ls, awk, sed, date, ...) is resolved from this fixed PATH, so a planted stub earlier in the caller's PATH
# cannot change a digest or a verdict. git and the hash tool are also called by absolute path.
PATH=/usr/bin:/bin
KT_TAB=$(printf '\t')
# nosemgrep: bash.lang.security.ifs-tampering.ifs-tampering
IFS=" $KT_TAB
"
umask 077
KT_GIT=/usr/bin/git
KT_SELF=$0
KT_HOME=""
KT_HELPER=""
KT_ALLOWFILE=0
KT_WORK=""
KT_RE=""
KT_PS=""
KT_WINDOW=200
KT_RATE=600
KT_LOCK_STALE=40
KT_FAILS=0

kt_say() { printf '%s\n' "$*"; }
kt_refuse() { printf 'REFUSED — %s\n' "$*" >&2; }

# ---------------------------------------------------------------- small validators

kt_num_ok() {
  case $1 in
    ''|*[!0-9]*) return 1 ;;
  esac
  return 0
}

# A branch name this reader will pass to git: no leading dash, no "..", a plain charset.
kt_branch_ok() {
  case $1 in
    ''|-*|*..*|*//*|/*|*/) return 1 ;;
    *[!A-Za-z0-9._/-]*) return 1 ;;
  esac
  return 0
}

# D3: the URL must be a hosted form (https, ssh, scp-like host:path). A local path, file:, ext:: or any other
# scheme is refused unless the in-process test seam (allow-file = 1) says otherwise. git's own
# protocol.allow=never (kt_git_exec) is the second layer.
kt_url_ok() { # url allow-file
  case $1 in
    ''|-*|*::*) return 1 ;;
  esac
  if [ "$2" = 1 ]; then
    return 0
  fi
  case $1 in
    https://*|ssh://*) return 0 ;;
    *://*|file:*|http:*) return 1 ;;
    *:*) ;;
    *) return 1 ;;
  esac
  case ${1%%:*} in
    */*) return 1 ;;
  esac
  return 0
}

# The hash tool is run by absolute path under a clean environment; the output must be exactly 64 lowercase hex
# characters, else the call fails (never an empty or odd digest that two inputs could share).
kt_sha256() {
  _sh_o=""
  if [ -x /usr/bin/shasum ]; then
    _sh_o=$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/shasum -a 256 2>/dev/null)
  elif [ -x /usr/bin/sha256sum ]; then
    _sh_o=$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/sha256sum 2>/dev/null)
  elif [ -x /sbin/sha256 ]; then
    _sh_o=$(/usr/bin/env -i PATH=/usr/bin:/bin /sbin/sha256 -q 2>/dev/null)
  else
    return 1
  fi
  # the first word of the tool's line, by parameter expansion (no cut, so no external tool or function can touch it)
  _sh_o=${_sh_o%% *}
  case $_sh_o in
    *[!0-9a-f]*) return 1 ;;
  esac
  [ "${#_sh_o}" -eq 64 ] || return 1
  printf '%s\n' "$_sh_o"
}

# ---------------------------------------------------------------- home, key, dev clone (D1, D2, 4.1)

# D2 and E4: the home directory is the passwd entry's, never $HOME. getent on Linux, dscl on macOS, then
# /etc/passwd as the last resort.
kt_home() {
  _hm_u=$(id -un) || return 1
  _hm_h=""
  if command -v getent >/dev/null 2>&1; then
    _hm_h=$(getent passwd "$_hm_u" 2>/dev/null | cut -d: -f6)
  fi
  if [ -z "$_hm_h" ] && command -v dscl >/dev/null 2>&1; then
    _hm_h=$(dscl . -read "/Users/$_hm_u" NFSHomeDirectory 2>/dev/null | tail -n 1 | sed 's/^NFSHomeDirectory:[[:space:]]*//; s/^[[:space:]]*//')
  fi
  if [ -z "$_hm_h" ] && [ -r /etc/passwd ]; then
    _hm_h=$(grep "^$_hm_u:" /etc/passwd | head -n 1 | cut -d: -f6)
  fi
  case $_hm_h in
    /*) ;;
    *) return 1 ;;
  esac
  [ -d "$_hm_h" ] || return 1
  printf '%s\n' "$_hm_h"
}

# D1: <key> is the SHA-256 of the physical path of <top>. Never from a remote URL (F4-B4).
kt_key() {
  _ky_p=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  printf '%s' "$_ky_p" | kt_sha256
}

kt_under_temp() {
  case $1 in
    /tmp|/tmp/*|/private/tmp|/private/tmp/*) return 0 ;;
    /var/folders/*/T|/var/folders/*/T/*) return 0 ;;
    /private/var/folders/*/T|/private/var/folders/*/T/*) return 0 ;;
  esac
  return 1
}

# 4.1: a dev clone needs all three: a temp-rooted physical path, a real .git directory with no commondir, and
# a .git/config that cannot redirect the work tree. Fail closed, no parsing of git's config grammar: the path is
# "not a dev clone" if .git/config holds the text `worktree` ANYWHERE (case-insensitive: a same-line
# `[core] worktree = /x` included), or any `[include` / `[includeIf` header, or cannot be read. Stricter than
# the design on commondir: ANY commondir makes it "not a dev clone".
kt_is_devclone() {
  _dc_p=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  kt_under_temp "$_dc_p" || return 1
  [ -d "$_dc_p/.git" ] || return 1
  [ ! -L "$_dc_p/.git" ] || return 1
  [ ! -e "$_dc_p/.git/commondir" ] || return 1
  if [ -e "$_dc_p/.git/config" ]; then
    [ -f "$_dc_p/.git/config" ] || return 1
    grep -Eiq 'worktree|\[[[:space:]]*include' "$_dc_p/.git/config"
    # only grep's "no match" (1) lets it through; a match (0) or a read error (2) is not a dev clone
    [ "$?" -eq 1 ] || return 1
  fi
  return 0
}

kt_find_top() { # start-dir -> physical dir that holds .git
  _ft_d=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  while [ "$_ft_d" != / ]; do
    if [ -e "$_ft_d/.git" ]; then
      printf '%s\n' "$_ft_d"
      return 0
    fi
    _ft_d=$(dirname "$_ft_d")
  done
  return 1
}

# ---------------------------------------------------------------- git under a clean environment (D3)

kt_ctx() { # home helper allow-file   (allow-file = 1 only in-process, by the selftest)
  KT_HOME=$1
  KT_HELPER=$2
  KT_ALLOWFILE=$3
}

# The ONLY way git is started. Must run in a subshell (kt_git_fg, a background job under kt_timeout, or a
# command substitution): it ends in `exec`. Runs from `/` so no repository is discovered (ls-remote runs
# outside any repo); a cache is addressed by an explicit --git-dir. -c credential.helper= first clears every
# helper, then the pin's helper (F4-M6, E-brief). hooksPath /dev/null: a planted hook cannot run on fetch.
kt_git_exec() {
  cd / || exit 126
  if [ -n "$KT_HELPER" ]; then
    set -- -c "credential.helper=$KT_HELPER" "$@"
  fi
  set -- -c credential.helper= "$@"
  if [ "$KT_ALLOWFILE" = 1 ]; then
    set -- -c protocol.file.allow=always "$@"
  fi
  set -- -c protocol.allow=never -c protocol.https.allow=always -c protocol.ssh.allow=always -c core.hooksPath=/dev/null "$@"
  if [ -n "${SSH_AUTH_SOCK-}" ]; then
    exec env -i HOME="$KT_HOME" PATH=/usr/bin:/bin SSH_AUTH_SOCK="$SSH_AUTH_SOCK" \
      GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0 \
      "$KT_GIT" "$@"
  fi
  exec env -i HOME="$KT_HOME" PATH=/usr/bin:/bin \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0 \
    "$KT_GIT" "$@"
}

kt_git_fg() { ( kt_git_exec "$@" ); }

# The D3 budget: run a command, kill it after N seconds. Rc 124 on a timeout. The watcher's stdio is detached
# so a lingering sleep cannot hold a command substitution open.
kt_timeout() { # seconds cmd...
  _to_s=$1
  shift
  "$@" &
  _to_p=$!
  ( sleep "$_to_s"; kill "$_to_p" ) >/dev/null 2>&1 &
  _to_w=$!
  wait "$_to_p"
  _to_rc=$?
  kill "$_to_w" >/dev/null 2>&1
  wait "$_to_w" >/dev/null 2>&1
  if [ "$_to_rc" -gt 128 ]; then
    return 124
  fi
  return "$_to_rc"
}

kt_git_to() { # outfile seconds git-args...
  _gt_f=$1
  _gt_s=$2
  shift 2
  kt_timeout "$_gt_s" kt_git_exec "$@" >"$_gt_f" 2>/dev/null
}

# ---------------------------------------------------------------- the pin (D1)

kt_pin_get() { sed -n "s/^$2=//p" "$1" | head -n 1; }

# L2: what sits at a pin path. rc 0 a regular file, 1 nothing at all, 2 something that is not a regular file (a directory,
# a fifo, a symlink, a dangling link): a pin that exists but cannot be read is never "no pin".
kt_pin_kind() { # pin-path
  if [ -L "$1" ]; then
    return 2   # MUT-1488-PINKIND
  fi
  if [ -f "$1" ]; then
    return 0
  fi
  if [ -e "$1" ]; then
    return 2
  fi
  return 1
}

kt_oneline_ok() {
  case $1 in
    *"
"*) return 1 ;;
  esac
  return 0
}

kt_pin_write() { # file url branch helper protection protection_at
  for _pw_v in "$2" "$3" "$4" "$5" "$6"; do
    kt_oneline_ok "$_pw_v" || return 1
  done
  {
    printf '# kit-trust pin v1\n'
    printf 'url=%s\nbranch=%s\nhelper=%s\nprotection=%s\nprotection_at=%s\n' "$2" "$3" "$4" "$5" "$6"
  } > "$1.tmp" || return 1
  mv -f "$1.tmp" "$1"
}

# ---------------------------------------------------------------- the cache (D3 "safe to use")

kt_dir_safe() { # a real directory, owned by the user, mode 0700
  [ -d "$1" ] || return 1
  [ ! -L "$1" ] || return 1
  # shellcheck disable=SC3067  # reason: -O is the owner test; dash and bash both support it, and the check must fail closed on a foreign owner
  [ -O "$1" ] || return 1
  _ds_m=$(ls -ld "$1" | cut -c1-10)
  [ "$_ds_m" = "drwx------" ]
}

# F4-B4: before each use the config is rewritten to fixed bytes and alternates, hooks, grafts and shallow
# state are deleted. A symlinked cache is replaced (rm -f removes only the link). A cache whose objects or
# refs is a symlink, or whose mode or owner is wrong, is refused, never repaired in place.
kt_cache_prepare() { # cache-dir
  _cp_c=$1
  if [ -L "$_cp_c" ]; then
    rm -f "$_cp_c" || return 1
  fi
  if [ ! -e "$_cp_c" ]; then
    mkdir "$_cp_c" || return 1
    chmod 700 "$_cp_c" || return 1
    kt_timeout 10 kt_git_exec init --bare -q "$_cp_c" >/dev/null 2>&1 || return 1
  fi
  kt_dir_safe "$_cp_c" || return 1
  for _cp_d in objects refs; do
    [ -d "$_cp_c/$_cp_d" ] || return 1
    [ ! -L "$_cp_c/$_cp_d" ] || return 1
  done
  rm -rf "$_cp_c/hooks" "$_cp_c/info" "$_cp_c/objects/info" || return 1
  rm -f "$_cp_c/config" "$_cp_c/HEAD" "$_cp_c/shallow" "$_cp_c/commondir" "$_cp_c/gitdir" || return 1
  printf '[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = true\n' > "$_cp_c/config" || return 1
  printf 'ref: refs/heads/main\n' > "$_cp_c/HEAD" || return 1
  return 0
}

# ---------------------------------------------------------------- the trust list (D4)

# Reads .kit/trust-files text into `group<TAB>entry` lines. The charset is fixed so the regex built from an
# entry needs no escaping beyond the dot. A glob may use * and ? in the last component only (so a match is
# one directory deep and the pathspec is that directory).
kt_parse_tf() { # infile outfile
  _pt_g=""
  : > "$2" || return 1
  while IFS= read -r _pt_l || [ -n "$_pt_l" ]; do
    case $_pt_l in
      ''|'#'*) continue ;;
      '['*']')
        _pt_g=${_pt_l#\[}
        _pt_g=${_pt_g%\]}
        case $_pt_g in
          hook|prepush|credential) ;;
          *) return 1 ;;
        esac
        continue ;;
    esac
    [ -n "$_pt_g" ] || return 1
    case $_pt_l in
      /*|*..*|*[!A-Za-z0-9._/*?-]*) return 1 ;;
    esac
    case $_pt_l in
      *[*?]*)
        case $_pt_l in
          */*) ;;
          *) return 1 ;;
        esac
        case ${_pt_l%/*} in
          *[*?]*) return 1 ;;
        esac ;;
    esac
    printf '%s\t%s\n' "$_pt_g" "$_pt_l" >> "$2" || return 1
  done < "$1"
  [ -s "$2" ]
}

# Sets KT_RE (an ERE over full paths) and KT_PS (git pathspecs: literal paths, or the directory of a glob).
kt_group_prep() { # groups-file group
  KT_RE=""
  KT_LRE=""
  KT_GRP=$2
  KT_PS=""
  while IFS=$KT_TAB read -r _gp_g _gp_e; do
    [ "$_gp_g" = "$2" ] || continue
    case $_gp_e in
      *[*?]*)
        _gp_x=$(printf '%s' "$_gp_e" | sed -e 's/[.]/[.]/g' -e 's/[*]/[^\/]*/g' -e 's/[?]/[^\/]/g')
        KT_PS="$KT_PS ${_gp_e%/*}/" ;;
      *)
        _gp_x=$(printf '%s' "$_gp_e" | sed -e 's/[.]/[.]/g')
        KT_LRE=${KT_LRE:+$KT_LRE|}$_gp_x
        KT_PS="$KT_PS $_gp_e" ;;
    esac
    KT_RE=${KT_RE:+$KT_RE|}$_gp_x
  done < "$1"
  KT_RE="^($KT_RE)\$"
  KT_LRE="^($KT_LRE)\$"
}

# R1-2: the accepted commit's manifest (KT_MANIFEST, one kit-shipped path per line; empty = no manifest, no
# filter). A glob entry of prepush or credential counts a path only when it is a line of the manifest; a literal
# entry always counts; the hook group has no globs and is never filtered. The same filter runs on the commit side
# (kt_commit_tuple) and on the work tree side (kt_expand). A manifest that exists but cannot be read is a failure.
kt_man_keep() { # stdin: path lines -> stdout: the lines that are manifest paths (all of them with no manifest)
  if [ -z "${KT_MANIFEST-}" ]; then
    cat
    return $?
  fi
  awk -v m="$KT_MANIFEST" 'FILENAME == m { s[$0] = 1; next } ($0 in s)' "$KT_MANIFEST" -
}

# Writes the accepted commit's manifest to <dir>/manifest (valid lines only) and sets KT_MANIFEST and KT_MANBLOB.
# No .kit-manifest in the commit: no file, KT_MANIFEST empty, KT_MANBLOB none. Never reads the work tree.
kt_put_manifest() { # cache commit dir
  KT_MANIFEST=""
  KT_MANBLOB=none
  kt_git_to "$KT_WORK/km" 20 --git-dir="$1" ls-tree --full-tree "$2" -- .kit-manifest || return 1
  awk -F'\t' '$1 ~ / blob / && $2 == ".kit-manifest" { split($1, a, " "); print a[3] }' "$KT_WORK/km" > "$KT_WORK/kmid" || return 1
  _pm_id=$(head -n 1 "$KT_WORK/kmid")
  [ -n "$_pm_id" ] || return 0
  kt_git_to "$KT_WORK/kmraw" 20 --git-dir="$1" cat-file blob "$_pm_id" || return 1
  LC_ALL=C awk '$0 != "" && $0 !~ /^\// && $0 !~ /(^|\/)[.][.](\/|$)/ && $0 !~ /[[:cntrl:]]/ { print }' "$KT_WORK/kmraw" > "$3/manifest" || return 1
  KT_MANIFEST=$3/manifest
  KT_MANBLOB=$_pm_id
  return 0
}

# Prints `path blob mode` lines of one commit for the group last prepared by kt_group_prep. A git failure is
# a failure (rc 1), never an empty tuple (an empty tuple would equal a tree that has none of the files).
kt_commit_tuple() { # cache commit
  _ct_cache=$1
  _ct_c=$2
  set -f
  set -- $KT_PS
  set +f
  [ "$#" -gt 0 ] || return 0
  kt_git_to "$KT_WORK/lt" 20 --git-dir="$_ct_cache" ls-tree --full-tree "$_ct_c" -- "$@" || return 1
  awk -F'\t' -v re="$KT_RE" '$1 ~ / blob / && $2 ~ re { split($1, a, " "); print $2, a[3], a[1] }' "$KT_WORK/lt" > "$KT_WORK/lt2" || return 1
  if [ -z "${KT_MANIFEST-}" ] || [ "$KT_GRP" = hook ]; then
    cat "$KT_WORK/lt2"
    return $?
  fi
  # a glob-only match counts only when the manifest lists it; a literal entry always counts (R1-2)
  awk -v m="$KT_MANIFEST" -v lre="$KT_LRE" 'FILENAME == m { s[$0] = 1; next } ($1 ~ lre) || ($1 in s)' "$KT_MANIFEST" "$KT_WORK/lt2"
}

# An empty or partial tuple must never count (an empty one would equal a work tree that has none of the
# files). Every LITERAL (non-glob) entry of the group must appear as the first word of some line of the tuple
# text. On a miss it returns 1 and names the first missing entry in KT_MISS.
kt_tuple_complete() { # groups-file group tuple-text
  KT_MISS=""
  if [ -z "$3" ]; then
    KT_MISS="(no file of the group)"
    return 1
  fi
  while IFS=$KT_TAB read -r _tc_g _tc_e; do
    [ "$_tc_g" = "$2" ] || continue
    case $_tc_e in
      *[*?]*)
        continue ;;
    esac
    if ! printf '%s\n' "$3" | awk -v p="$_tc_e" '$1 == p { f = 1 } END { exit !f }'; then
      KT_MISS=$_tc_e
      return 1
    fi
  done < "$1"
  return 0
}

# ---------------------------------------------------------------- the work tree side (D3 sets, F5-B1)

# Prints the relative paths that exist (file or symlink) for the group under <base>, by shell expansion. The
# match runs on the glob's expansion in the work tree, so an extra file fails and so does a missing one (m-d).
kt_expand() { # base groups-file group
  while IFS=$KT_TAB read -r _ex_g _ex_e; do
    [ "$_ex_g" = "$3" ] || continue
    case $_ex_e in
      *[*?]*)
        # R1-2: a glob's expansion keeps only the manifest's kit-shipped paths (not for the hook group)
        _ex_k=kt_man_keep
        if [ "$3" = hook ]; then
          _ex_k='cat'
        fi
        for _ex_f in "$1"/$_ex_e; do
          if [ -e "$_ex_f" ] || [ -L "$_ex_f" ]; then
            printf '%s\n' "${_ex_f#"$1"/}"
          fi
        done | $_ex_k ;;
      *)
        if [ -e "$1/$_ex_e" ] || [ -L "$1/$_ex_e" ]; then
          printf '%s\n' "$_ex_e"
        fi ;;
    esac
  done < "$2"
}

kt_dirs_plain() { # top relpath: no symlink among the parent directories
  _dp_p=$1
  case $2 in
    */*) ;;
    *) return 0 ;;
  esac
  _dp_old=$IFS
  # nosemgrep: bash.lang.security.ifs-tampering.ifs-tampering
  IFS=/
  set -f
  set -- ${2%/*}
  set +f
  # nosemgrep: bash.lang.security.ifs-tampering.ifs-tampering
  IFS=$_dp_old
  for _dp_c in "$@"; do
    _dp_p=$_dp_p/$_dp_c
    [ ! -L "$_dp_p" ] || return 1
  done
  return 0
}

# `path blob` lines of the work tree. A symlink, a non-regular file or a symlinked parent directory prints
# `path !irregular`, which equals no accepted tuple (F4-m1, F5-m3).
#
# R1-6: every regular file of the group is hashed by ONE git process (`hash-object --stdin-paths`, the absolute paths one
# per line, answers in the same order), not one process per file. A short or malformed answer marks the unanswered files
# `!hashfail`, which equals no accepted tuple.
kt_wt_tuple() { # top groups-file group
  _wt_top=$1
  _wt_all=$(kt_expand "$1" "$2" "$3")
  _wt_in=""
  _wt_reg=""
  while IFS= read -r _wt_r; do
    [ -n "$_wt_r" ] || continue
    _wt_f=$_wt_top/$_wt_r
    if [ -L "$_wt_f" ] || [ ! -f "$_wt_f" ] || ! kt_dirs_plain "$_wt_top" "$_wt_r"; then
      printf '%s !irregular\n' "$_wt_r"
    else
      _wt_in="$_wt_in$_wt_f
"
      _wt_reg="$_wt_reg$_wt_r
"
    fi
  done <<EOF
$_wt_all
EOF
  [ -n "$_wt_reg" ] || return 0
  _wt_h=$(printf '%s' "$_wt_in" | kt_git_fg hash-object --no-filters --stdin-paths) || _wt_h=""
  set -f
  set -- $_wt_h
  set +f
  while IFS= read -r _wt_r; do
    [ -n "$_wt_r" ] || continue
    case ${1-} in
      ''|*[!0-9a-f]*) printf '%s !hashfail\n' "$_wt_r" ;;   # MUT-1488-HASHFAIL
      *) printf '%s %s\n' "$_wt_r" "$1" ;;
    esac
    if [ "$#" -gt 0 ]; then
      shift
    fi
  done <<EOF
$_wt_reg
EOF
}

kt_first_diff() { # accepted-dir top groups-file group
  for _fd_r in $( { kt_expand "$2" "$3" "$4"; kt_expand "$1" "$3" "$4"; } | LC_ALL=C sort -u ); do
    if [ -L "$2/$_fd_r" ] || [ ! -f "$2/$_fd_r" ] || ! cmp -s "$2/$_fd_r" "$1/$_fd_r"; then
      printf '%s\n' "$_fd_r"
      return 0
    fi
  done
  printf '(files that never landed together)\n'
}

# The refusal line of a failed match (errata 2). The hook group keeps its short line (the launcher prints it as a
# drift note); prepush and credential name the cause and the two ways out.
kt_unaccepted() { # group first-differing-file
  case $1 in
    hook) printf 'unaccepted: %s\n' "$2" >&2 ;;
    *) printf 'an unlanded kit-script edit under a trust pin: %s. Land it, or lift the pin with `sparkwright trust off` (a person, in their own terminal).\n' "$2" >&2 ;;
  esac
}

# The matcher. The accepted symlink is resolved ONCE. For `hook` only the newest accepted commit counts (the
# launcher always runs the newest accepted guard, C1 step 4); for `prepush` and `credential` any commit in the
# window counts, as one set (D3, F5-B1). The list of files comes from accepted/groups, never the work tree.
kt_match_core() { # trust-root group work-tree-top
  case $2 in
    hook|prepush|credential) ;;
    *) return 64 ;;
  esac
  kt_pin_kind "$1/pin"
  case $? in
    0) : ;;
    1) return 3 ;;
    *) return 2 ;;   # MUT-1488-PINNOTFILE
  esac
  _mc_a=$(cd "$1/accepted" 2>/dev/null && pwd -P) || return 2
  [ -f "$_mc_a/sets" ] || return 2
  [ -f "$_mc_a/groups" ] || return 2
  [ -f "$_mc_a/.sha" ] || return 2
  KT_MANIFEST=""
  if [ -e "$_mc_a/manifest" ] || [ -L "$_mc_a/manifest" ]; then
    cat "$_mc_a/manifest" > /dev/null 2>&1 || return 1   # a manifest that cannot be read is a failure, never "no filter"
    KT_MANIFEST=$_mc_a/manifest
  fi
  _mc_w=$(kt_wt_tuple "$3" "$_mc_a/groups" "$2")
  if ! kt_tuple_complete "$_mc_a/groups" "$2" "$_mc_w"; then
    kt_unaccepted "$2" "missing $KT_MISS"
    return 1
  fi
  _mc_d=$(printf '%s\n' "$_mc_w" | LC_ALL=C sort -u | kt_sha256) || return 1
  _mc_n='[0-9a-f]*'
  if [ "$2" = hook ]; then
    _mc_n=$(cat "$_mc_a/.sha")
  fi
  if grep -q "^$2 $_mc_n $_mc_d\$" "$_mc_a/sets"; then
    return 0
  fi
  _mc_w=$(kt_first_diff "$_mc_a" "$3" "$_mc_a/groups" "$2")
  kt_unaccepted "$2" "$_mc_w"
  return 1
}

# ---------------------------------------------------------------- building accepted.<sha>/ and sets

kt_put_blob() { # cache dir path blob mode
  case $5 in
    100644|100755) ;;
    *) return 1 ;;
  esac
  case $3 in
    */*) mkdir -p "$2/${3%/*}" || return 1 ;;
  esac
  kt_git_fg --git-dir="$1" cat-file blob "$4" > "$2/$3" || return 1
  if [ "$5" = 100755 ]; then
    chmod 755 "$2/$3" || return 1
  fi
  return 0
}

# C4 and D3: each .kit/*.conf blob of the accepted commit, so the guard can take the stricter value.
kt_put_confs() { # cache commit dir
  kt_git_to "$KT_WORK/kit" 20 --git-dir="$1" ls-tree --full-tree "$2" -- .kit/ || return 1
  awk -F'\t' '$1 ~ / blob / && $2 ~ "^[.]kit/[A-Za-z0-9._-]*[.]conf$" { split($1, a, " "); print $2, a[3], a[1] }' "$KT_WORK/kit" > "$KT_WORK/confs" || return 1
  while IFS=" $KT_TAB" read -r _pc_p _pc_s _pc_m; do
    kt_put_blob "$1" "$3" "$_pc_p" "$_pc_s" "$_pc_m" || return 1
  done < "$KT_WORK/confs"
  return 0
}

kt_build_accepted() { # cache commit dir groups-file
  kt_put_manifest "$1" "$2" "$3" || return 1
  for _ba_g in $(cut -f1 "$4" | LC_ALL=C sort -u); do
    kt_group_prep "$4" "$_ba_g"
    kt_commit_tuple "$1" "$2" > "$KT_WORK/newest" || return 1
    kt_tuple_complete "$4" "$_ba_g" "$(cut -d' ' -f1 "$KT_WORK/newest")" || { kt_refuse "the accepted commit lacks $KT_MISS of group $_ba_g"; return 1; }
    while IFS=" $KT_TAB" read -r _ba_p _ba_s _ba_m; do
      kt_put_blob "$1" "$3" "$_ba_p" "$_ba_s" "$_ba_m" || return 1
    done < "$KT_WORK/newest"
  done
  kt_put_confs "$1" "$2" "$3" || return 1
  cp "$KT_WORK/tf" "$3/.kit/trust-files" || return 1
  cp "$4" "$3/groups"
}

# `sets` lines: `<group> <commit> <digest>`, one per first-parent commit of the window. A commit's lines are
# reused from the previous sets when the trust list has not changed (a commit is immutable): the header line
# names the trust list's blob. grep without -q prints the reused line into the output.
kt_build_sets() { # cache groups-file commits-file old-sets list-blob
  _bs_h="# list $5"
  _bs_reuse=0
  if [ -f "$4" ] && [ "$(head -n 1 "$4")" = "$_bs_h" ]; then
    _bs_reuse=1
  fi
  printf '%s\n' "$_bs_h"
  for _bs_g in $(cut -f1 "$2" | LC_ALL=C sort -u); do
    kt_group_prep "$2" "$_bs_g"
    while IFS= read -r _bs_c; do
      if [ "$_bs_reuse" = 1 ] && grep "^$_bs_g $_bs_c " "$4"; then
        continue
      fi
      kt_commit_tuple "$1" "$_bs_c" > "$KT_WORK/tuple" || return 1
      # an empty tuple, or one missing a literal entry, is not an accepted tuple: no `sets` line for it
      kt_tuple_complete "$2" "$_bs_g" "$(cut -d' ' -f1 "$KT_WORK/tuple")" || continue
      _bs_d=$(cut -d' ' -f1,2 "$KT_WORK/tuple" | LC_ALL=C sort -u | kt_sha256) || return 1
      printf '%s %s %s\n' "$_bs_g" "$_bs_c" "$_bs_d"
    done < "$3"
  done
}

# D3 atomic refresh: swap the `accepted` symlink in one rename. A plain `mv new accepted` would move the link
# INTO the directory it points at on GNU mv, so use -T (GNU) or -h (BSD/macOS); only if neither works fall
# back to remove-then-rename (not atomic; see hand-back).
kt_swap_link() { # target-name link-path
  _sl_n=${2%/*}/accepted-new.$$
  rm -f "$_sl_n"
  ln -s "$1" "$_sl_n" || return 1
  if mv -fT "$_sl_n" "$2" 2>/dev/null; then
    return 0
  fi
  if mv -fh "$_sl_n" "$2" 2>/dev/null; then
    return 0
  fi
  rm -f "$2"
  mv "$_sl_n" "$2"
}

kt_build_all() { # troot cache sha now
  _bl_new=$1/accepted.$3
  _bl_tmp=$_bl_new.tmp
  rm -rf "$_bl_tmp"
  kt_git_to "$KT_WORK/tf" 20 --git-dir="$2" cat-file blob "$3:.kit/trust-files" || { kt_refuse "the accepted commit has no .kit/trust-files"; return 1; }
  kt_parse_tf "$KT_WORK/tf" "$KT_WORK/groups" || { kt_refuse "the accepted .kit/trust-files does not parse"; return 1; }
  kt_git_to "$KT_WORK/tfblob" 20 --git-dir="$2" rev-parse "$3:.kit/trust-files" || return 1
  kt_git_to "$KT_WORK/commits" 20 --git-dir="$2" rev-list --first-parent -n "$KT_WINDOW" "$3" || return 1
  mkdir -p "$_bl_tmp/.kit" || return 1
  if ! kt_build_accepted "$2" "$3" "$_bl_tmp" "$KT_WORK/groups"; then
    rm -rf "$_bl_tmp"
    return 1
  fi
  # the manifest of the NEWEST accepted commit filters every window commit; reused `sets` lines are valid only for the same manifest
  if ! kt_build_sets "$2" "$KT_WORK/groups" "$KT_WORK/commits" "$1/accepted/sets" "$(cat "$KT_WORK/tfblob") manifest $KT_MANBLOB" > "$_bl_tmp/sets"; then
    rm -rf "$_bl_tmp"
    return 1
  fi
  printf '%s\n' "$3" > "$_bl_tmp/.sha"
  printf '%s\n' "$4" > "$_bl_tmp/.created"
  if [ -d "$_bl_new" ]; then
    rm -rf "$_bl_tmp"
  else
    mv "$_bl_tmp" "$_bl_new" || return 1
  fi
  kt_swap_link "accepted.$3" "$1/accepted" || return 1
  printf '%s\n' "$3" > "$1/record.tmp" && mv -f "$1/record.tmp" "$1/record"
}

# D3 prune: a leftover .tmp is removed (the lock is held); an old accepted.<sha> only when it is older than
# the hook timeout plus 60 s, and never the current symlink's target.
kt_prune() { # troot now hook-timeout
  _pr_cur=$(cat "$1/accepted/.sha" 2>/dev/null)
  _pr_max=$(($3 + 60))
  for _pr_d in "$1"/accepted.*; do
    [ -d "$_pr_d" ] || continue
    [ ! -L "$_pr_d" ] || continue
    case $_pr_d in
      *.tmp)
        rm -rf "$_pr_d"
        continue ;;
    esac
    _pr_s=${_pr_d##*/accepted.}
    [ "$_pr_s" != "$_pr_cur" ] || continue
    _pr_c=$(cat "$_pr_d/.created" 2>/dev/null)
    kt_num_ok "$_pr_c" || continue
    if [ $(($2 - _pr_c)) -gt "$_pr_max" ]; then
      rm -rf "$_pr_d"
    fi
  done
  return 0
}

# ---------------------------------------------------------------- the refresh (D3)

# D3: ask for exactly one ref. `--refs` plus the exact name; more than one line, or a line that is not
# `<hex><TAB>refs/heads/<branch>`, is a refusal (ls-remote matches patterns by tail, so a second ref can match).
kt_ls_remote_one() { # url branch seconds
  kt_timeout "$3" kt_git_exec ls-remote --refs -- "$1" "refs/heads/$2" >"$KT_WORK/lsr" 2>"$KT_WORK/lsr.err" || return 1
  _lr_n=$(wc -l < "$KT_WORK/lsr" | tr -d ' ')
  [ "$_lr_n" = 1 ] || return 1
  _lr_sha=$(cut -f1 "$KT_WORK/lsr")
  _lr_ref=$(cut -f2 "$KT_WORK/lsr")
  [ "$_lr_ref" = "refs/heads/$2" ] || return 1
  printf '%s\n' "$_lr_sha" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' || return 1
  printf '%s\n' "$_lr_sha" > "$KT_WORK/sha"
}

# F4-M4's lock: mkdir is the atomic take; a lock older than the 10 s budget plus 30 s (40 s) is broken (n-2).
kt_lock_take() { # troot now
  _lk_d=$1/lock
  if mkdir "$_lk_d" 2>/dev/null; then
    printf '%s\n' "$2" > "$_lk_d/t"
    return 0
  fi
  _lk_t=$(cat "$_lk_d/t" 2>/dev/null)
  if kt_num_ok "$_lk_t"; then
    [ $(($2 - _lk_t)) -gt "$KT_LOCK_STALE" ] || return 1
  else
    [ -n "$(find "$_lk_d" -prune -mmin +1 2>/dev/null)" ] || return 1
  fi
  rm -rf "$_lk_d"
  mkdir "$_lk_d" 2>/dev/null || return 1
  printf '%s\n' "$2" > "$_lk_d/t"
}

kt_refresh_locked() { # troot url branch budget now hook-timeout
  _rl_t=$1
  _rl_cache=$1/cache.git
  kt_cache_prepare "$_rl_cache" || { kt_refuse "cache.git is not a private real directory"; return 15; }
  _rl_t0=$(date +%s)
  kt_ls_remote_one "$2" "$3" "$4" || { kt_refuse "the remote did not answer with exactly one ref in time"; return 14; }
  _rl_sha=$(cat "$KT_WORK/sha")
  _rl_rec=$(cat "$_rl_t/record" 2>/dev/null)
  if [ "$_rl_sha" = "$_rl_rec" ] && [ -f "$_rl_t/accepted/.sha" ]; then
    rm -f "$_rl_t/warn"
    kt_prune "$_rl_t" "$5" "$6"
    return 0
  fi
  _rl_t1=$(date +%s)
  _rl_left=$(($4 - (_rl_t1 - _rl_t0)))
  [ "$_rl_left" -ge 1 ] || return 14
  kt_timeout "$_rl_left" kt_git_exec --git-dir="$_rl_cache" fetch -q --no-tags -- "$2" "+refs/heads/$3:refs/kt/head" >"$KT_WORK/fetch.out" 2>&1 || return 14
  kt_git_to "$KT_WORK/head" 10 --git-dir="$_rl_cache" rev-parse --verify -q "refs/kt/head^{commit}" || return 14
  [ "$(cat "$KT_WORK/head")" = "$_rl_sha" ] || return 14
  if [ -n "$_rl_rec" ] && [ "$_rl_rec" != "$_rl_sha" ]; then
    if ! kt_git_to /dev/null 10 --git-dir="$_rl_cache" merge-base --is-ancestor "$_rl_rec" "$_rl_sha"; then
      printf 'history rewound or diverged: %s -> %s\n' "$_rl_rec" "$_rl_sha" > "$_rl_t/warn"
      kt_refuse "the fetched history does not descend from the last record; the old record stands (run trust init to re-anchor)"
      return 12
    fi
  fi
  kt_build_all "$_rl_t" "$_rl_cache" "$_rl_sha" "$5" || return 13
  kt_prune "$_rl_t" "$5" "$6"
  return 0
}

# The entry point of a refresh. Everything it needs is an argument; the git environment comes from kt_ctx.
kt_refresh() { # troot url branch budget now hook-timeout force
  [ -x "$KT_GIT" ] || { kt_refuse "no usable git at $KT_GIT"; return 17; }
  kt_url_ok "$2" "$KT_ALLOWFILE" || { kt_refuse "the pinned URL is not an https or ssh form"; return 16; }
  kt_branch_ok "$3" || { kt_refuse "the pinned branch name is not usable"; return 16; }
  kt_num_ok "$4" || return 16
  kt_num_ok "$5" || return 16
  kt_num_ok "$6" || return 16
  kt_dir_safe "$1" || { kt_refuse "the trust directory is not a private real directory"; return 15; }
  _rf_last=$(cat "$1/last-attempt" 2>/dev/null)
  if [ "$7" != 1 ] && kt_num_ok "$_rf_last"; then
    if [ $(($5 - _rf_last)) -lt "$KT_RATE" ]; then
      return 10
    fi
  fi
  printf '%s\n' "$5" > "$1/last-attempt"
  kt_lock_take "$1" "$5" || return 11
  KT_WORK=$1/work.$$
  rm -rf "$KT_WORK"
  mkdir "$KT_WORK" || { rm -rf "$1/lock"; return 15; }
  kt_refresh_locked "$1" "$2" "$3" "$4" "$5" "$6"
  _rf_rc=$?
  rm -rf "$KT_WORK" "$1/lock"
  return "$_rf_rc"
}

# ---------------------------------------------------------------- verbs

kt_usage() {
  cat <<'EOF'
kit-trust.sh: the trust anchor library (SWAS-1488).
  init --url U --helper <abs-path|none> [--branch B] [--protection yes|no|unread] [--top DIR]
       --url is required (typed by the person, never read from a remote). A person at a terminal confirms the
       pin with one yes. No tty, or an agent among the ancestors: refused (a speed bump; the guard is the control).
  off [--top DIR]            remove the pin (a person, at a terminal)
  refresh [--top DIR] [--hook-timeout S]
  match <hook|prepush|credential> <work-tree-top>
       0 matches one accepted tuple, 1 does not, 2 no accepted record, 3 no pin or a dev clone
  status [--top DIR]
  --selftest | --help
EOF
}

# Derives home, top, key and trust root for a verb. Rc 2 unusable, 3 a dev clone (nothing changes).
kt_verb_ctx() { # top-or-empty
  KT_V_HOME=$(kt_home) || { kt_refuse "cannot read the home directory from the passwd entry"; return 2; }
  KT_V_TOP=$(kt_find_top "${1:-.}") || { kt_refuse "no repository found"; return 2; }
  if kt_is_devclone "$KT_V_TOP"; then
    kt_say "kit-trust: a dev clone; nothing changes" >&2
    return 3
  fi
  _vc_k=$(kt_key "$KT_V_TOP") || return 2
  KT_V_TROOT=$KT_V_HOME/.sparkwright/trust/$_vc_k
  return 0
}

# BEST-EFFORT, a speed bump and NOT proof of a person: an agent harness can hold a pty, and a process name can
# be anything. D1's control is that the GUARD refuses `trust init` and `trust off` as agent commands (T3), and
# tier 2 makes the pin root-owned. These two checks only stop the plain mistake.

# The command names of this shell's ancestors (nearest first), by ps, walking ppid up to 1.
kt_ancestor_comms() {
  _an_p=$$
  _an_n=0
  while [ "$_an_n" -lt 64 ]; do
    _an_p=$(ps -o ppid= -p "$_an_p" 2>/dev/null | tr -d ' ')
    kt_num_ok "$_an_p" || break
    [ "$_an_p" -gt 1 ] || break
    ps -o comm= -p "$_an_p" 2>/dev/null
    _an_n=$((_an_n + 1))
  done
}

# Prints the first name in the list (one per line) that looks like an agent harness. Rc 1 when none does.
kt_agent_in_list() { # newline-separated command names
  _al_hit=$(printf '%s\n' "$1" | while IFS= read -r _al_c; do
    case ${_al_c##*/} in
      (claude*|node|codex*|cursor*|aider|gemini*)
        printf '%s\n' "$_al_c"
        break ;;
    esac
  done)
  if [ -z "$_al_hit" ]; then
    return 1
  fi
  printf '%s\n' "$_al_hit"
}

kt_need_tty() { # verb [ancestor-list]   (the list is a test seam; by default it is read with ps)
  if [ "$#" -ge 2 ]; then
    _nt_l=$2
  else
    _nt_l=$(kt_ancestor_comms)
  fi
  if kt_agent_in_list "$_nt_l" >/dev/null; then
    kt_refuse "$1: run this in your own terminal, not through an agent"
    return 1
  fi
  if [ -t 0 ] && [ -t 2 ]; then
    return 0
  fi
  kt_refuse "$1 needs a terminal (no tty). A tty is only a speed bump, not proof of a person; the guard refuses trust init and trust off as agent commands (SWAS-1488 T3)"
  return 1
}

kt_ask_yes() { # prompt
  printf '%s [type yes] ' "$1" >&2
  IFS= read -r _ay_a || return 1
  [ "$_ay_a" = yes ]
}

kt_arg_val() { # name remaining-count
  [ "$2" -ge 2 ] || { kt_refuse "$1 needs a value"; return 1; }
}

kt_cmd_init() {
  _in_url=""; _in_br=""; _in_helper=""; _in_prot=unread; _in_top=""
  while [ $# -gt 0 ]; do
    case $1 in
      --url) kt_arg_val "$1" $# || return 64; _in_url=$2; shift 2 ;;
      --branch) kt_arg_val "$1" $# || return 64; _in_br=$2; shift 2 ;;
      --helper) kt_arg_val "$1" $# || return 64; _in_helper=$2; shift 2 ;;
      --protection) kt_arg_val "$1" $# || return 64; _in_prot=$2; shift 2 ;;
      --top) kt_arg_val "$1" $# || return 64; _in_top=$2; shift 2 ;;
      *) kt_refuse "unknown argument $1"; return 64 ;;
    esac
  done
  # D1: the URL is typed by the person. It is never read from a remote URL (remote.origin.url) or any
  # other file an agent can change, so there is no default. (Comparing it with the SWAS-1295 pin at the kit
  # root is not built: I could not find that pin's format in the files I could read.) This check runs before
  # every other check, and before kt_need_tty (rc 2), so a missing --url is rc 64 whatever the tty.
  if [ -z "$_in_url" ]; then
    kt_refuse "init needs --url <url>, typed by you; it is never read from a remote or a default"
    return 64
  fi
  case $_in_prot in
    yes|no|unread) ;;
    *) kt_refuse "--protection is yes, no or unread"; return 64 ;;
  esac
  case $_in_helper in
    none) _in_helper="" ;;
    /*) [ -f "$_in_helper" ] && [ -x "$_in_helper" ] || { kt_refuse "the credential helper is not an executable file"; return 64; } ;;
    *) kt_refuse "--helper is an absolute path or the word none"; return 64 ;;
  esac
  kt_need_tty "trust init" || return 2
  kt_verb_ctx "$_in_top" || return $?
  kt_ctx "$KT_V_HOME" "$_in_helper" 0
  [ -n "$_in_br" ] || _in_br=main
  kt_url_ok "$_in_url" 0 || { kt_refuse "the URL must be an https or ssh form: $_in_url"; return 64; }
  kt_branch_ok "$_in_br" || { kt_refuse "the branch name is not usable"; return 64; }
  kt_say "pin for $KT_V_TOP" >&2
  kt_say "  url=$_in_url branch=$_in_br helper=${_in_helper:-none} protection=$_in_prot" >&2
  kt_ask_yes "Trust this remote and branch as the accepted history?" || { kt_refuse "not confirmed"; return 2; }
  mkdir -p "$KT_V_TROOT" || return 2
  chmod 700 "$KT_V_HOME/.sparkwright" "$KT_V_HOME/.sparkwright/trust" "$KT_V_TROOT" || return 2
  kt_refresh "$KT_V_TROOT" "$_in_url" "$_in_br" 10 "$(date +%s)" 600 1 || { kt_refuse "the first fetch failed; no pin written"; return 1; }
  kt_pin_write "$KT_V_TROOT/pin" "$_in_url" "$_in_br" "$_in_helper" "$_in_prot" "$(date +%s)" || return 1
  kt_say "pinned; accepted $(cat "$KT_V_TROOT/record")"
}

kt_cmd_off() {
  kt_need_tty "trust off" || return 2
  _of_top=""
  if [ "${1-}" = --top ]; then
    kt_arg_val "$1" $# || return 64
    _of_top=$2
  fi
  kt_verb_ctx "$_of_top" || return $?
  [ -f "$KT_V_TROOT/pin" ] || { kt_say "no pin" >&2; return 3; }
  kt_ask_yes "Remove the trust pin for $KT_V_TOP?" || { kt_refuse "not confirmed"; return 2; }
  rm -f "$KT_V_TROOT/pin" "$KT_V_TROOT/record"
  kt_say "pin removed"
}

kt_cmd_refresh() {
  _rc_top=""; _rc_hto=600
  while [ $# -gt 0 ]; do
    case $1 in
      --top) kt_arg_val "$1" $# || return 64; _rc_top=$2; shift 2 ;;
      --hook-timeout) kt_arg_val "$1" $# || return 64; _rc_hto=$2; shift 2 ;;
      *) kt_refuse "unknown argument $1"; return 64 ;;
    esac
  done
  kt_verb_ctx "$_rc_top" || return $?
  [ -f "$KT_V_TROOT/pin" ] || { kt_say "no pin" >&2; return 3; }
  kt_ctx "$KT_V_HOME" "$(kt_pin_get "$KT_V_TROOT/pin" helper)" 0
  kt_refresh "$KT_V_TROOT" "$(kt_pin_get "$KT_V_TROOT/pin" url)" "$(kt_pin_get "$KT_V_TROOT/pin" branch)" 10 "$(date +%s)" "$_rc_hto" 0
}

kt_cmd_match() {
  [ "$#" -eq 2 ] || { kt_usage >&2; return 64; }
  kt_verb_ctx "$2" || return $?
  kt_pin_kind "$KT_V_TROOT/pin"
  case $? in
    0) : ;;
    1) return 3 ;;
    *) return 2 ;;   # MUT-1488-PINNOTFILE2
  esac
  kt_ctx "$KT_V_HOME" "" 0
  kt_match_core "$KT_V_TROOT" "$1" "$KT_V_TOP"
}

kt_cmd_status() {
  _st_top=""
  if [ "${1-}" = --top ]; then
    kt_arg_val "$1" $# || return 64
    _st_top=$2
  fi
  kt_verb_ctx "$_st_top" || return $?
  [ -f "$KT_V_TROOT/pin" ] || { kt_say "no pin"; return 3; }
  kt_say "top: $KT_V_TOP"
  kt_say "trust root: $KT_V_TROOT"
  sed 1d "$KT_V_TROOT/pin"
  kt_say "record: $(cat "$KT_V_TROOT/record" 2>/dev/null)"
  kt_say "accepted: $(cat "$KT_V_TROOT/accepted/.sha" 2>/dev/null)"
  kt_say "last attempt: $(cat "$KT_V_TROOT/last-attempt" 2>/dev/null)"
  if [ -f "$KT_V_TROOT/warn" ]; then
    kt_say "WARNING: $(cat "$KT_V_TROOT/warn")"
  fi
  return 0
}

# ---------------------------------------------------------------- selftest

kt_st_eq() { # label want got
  if [ "$2" = "$3" ]; then
    printf 'OK: %s\n' "$1"
  else
    printf 'FAIL: %s (want %s, got %s)\n' "$1" "$2" "$3"
    KT_FAILS=$((KT_FAILS + 1))
  fi
}

kt_st_run() { # label want-rc cmd...
  _sr_l=$1
  _sr_w=$2
  shift 2
  "$@" >/dev/null 2>&1
  kt_st_eq "$_sr_l" "$_sr_w" "$?"
}

kt_st_nz() { # label cmd...   (any nonzero rc)
  _sn_l=$1
  shift
  "$@" >/dev/null 2>&1
  _sn_rc=$?
  if [ "$_sn_rc" -ne 0 ]; then
    printf 'OK: %s\n' "$_sn_l"
  else
    printf 'FAIL: %s (rc 0)\n' "$_sn_l"
    KT_FAILS=$((KT_FAILS + 1))
  fi
}

kt_st_has() { # label file text
  if grep -Fxq "$3" "$2" 2>/dev/null; then
    printf 'OK: %s\n' "$1"
  else
    printf 'FAIL: %s (no line %s in %s)\n' "$1" "$3" "$2"
    KT_FAILS=$((KT_FAILS + 1))
  fi
}

kt_st_lacks() { # label file regex
  if grep -Eq "$3" "$2" 2>/dev/null; then
    printf 'FAIL: %s (found %s in %s)\n' "$1" "$3" "$2"
    KT_FAILS=$((KT_FAILS + 1))
  else
    printf 'OK: %s\n' "$1"
  fi
}

kt_st_git() {
  env -i HOME="$ST_HOME" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid \
    GIT_TERMINAL_PROMPT=0 /usr/bin/git "$@"
}

kt_st_put() { # repo path content
  case $2 in
    */*) mkdir -p "$1/${2%/*}" ;;
  esac
  printf '%s\n' "$3" > "$1/$2"
}

kt_st_commit() { # repo message
  kt_st_git -C "$1" add -A && kt_st_git -C "$1" commit -q -m "$2"
}

kt_st_tree() { # repo rev dir
  mkdir -p "$3" && kt_st_git -C "$1" archive "$2" | tar -xf - -C "$3"
}

kt_st_stub() { # name body
  printf '#!/bin/sh\n%s\n' "$2" > "$ST_STUBS/$1"
  chmod 755 "$ST_STUBS/$1"
}

# The remote: a bare repository on disk, three commits. c1 seeds every file; c2 changes board.sh; c3 changes
# only kit-mode-lib.sh. The fixture trust list is a smaller twin of .kit/trust-files.
kt_st_fixture() {
  W=$ST/work
  R=$ST/remote.git
  kt_st_git init -q "$W" && kt_st_git -C "$W" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R"
  kt_st_put "$W" .kit/dials.conf 'mode=a'
  printf '%s\n' '[hook]' '.claude/hooks/guard.sh' '.claude/hooks/guard-core.sh' '[prepush]' \
    '.claude/hooks/guard-core.sh' 'hooks/pre-push' 'conformance/backlog-lib.sh' 'scripts/tracker-*.sh' 'scripts/sparkwright' \
    '[credential]' 'scripts/board.sh' 'scripts/tracker-*.sh' 'scripts/kit-mode-lib.sh' 'conformance/backlog-lib.sh' 'scripts/sparkwright' \
    > "$W/.kit/trust-files"
  kt_st_put "$W" .claude/hooks/guard.sh g1
  kt_st_put "$W" .claude/hooks/guard-core.sh core1
  kt_st_put "$W" hooks/pre-push pp1
  chmod 755 "$W/hooks/pre-push"
  kt_st_put "$W" conformance/backlog-lib.sh bl1
  kt_st_put "$W" scripts/board.sh b1
  kt_st_put "$W" scripts/tracker-jira.sh tj1
  kt_st_put "$W" scripts/kit-mode-lib.sh k1
  kt_st_put "$W" scripts/sparkwright sw1
  kt_st_commit "$W" c1
  SHA1=$(kt_st_git -C "$W" rev-parse HEAD)
  kt_st_put "$W" scripts/board.sh b2
  kt_st_commit "$W" c2
  kt_st_put "$W" scripts/kit-mode-lib.sh k3
  kt_st_commit "$W" c3
  SHA3=$(kt_st_git -C "$W" rev-parse HEAD)
  kt_st_git -C "$W" push -q "$R" main:main
  kt_st_tree "$W" "$SHA3" "$ST/t-head"
  kt_st_tree "$W" "$SHA1" "$ST/t-c1"
  T=$ST/troot
  mkdir -p "$T"
  chmod 700 "$T"
  kt_ctx "$ST_HOME" "" 1
  kt_pin_write "$T/pin" "$R" main "" unread 0
}

kt_st_match_cells() {
  kt_st_run "match: the head tree matches the credential group" 0 kt_match_core "$T" credential "$ST/t-head"
  kt_st_run "match: a lagging tree (an earlier accepted commit's set) matches" 0 kt_match_core "$T" credential "$ST/t-c1"
  kt_st_run "match: the prepush group of the head tree matches" 0 kt_match_core "$T" prepush "$ST/t-head"
  kt_st_run "match: hook matches the newest commit's files" 0 kt_match_core "$T" hook "$ST/t-head"
  cp -R "$ST/t-c1" "$ST/t-mix"
  cp "$ST/t-head/scripts/kit-mode-lib.sh" "$ST/t-mix/scripts/kit-mode-lib.sh"
  kt_st_run "match: a mixed group (files of two accepted commits) fails" 1 kt_match_core "$T" credential "$ST/t-mix"
  cp -R "$ST/t-head" "$ST/t-new"
  printf 'evil\n' > "$ST/t-new/scripts/board.sh"
  kt_st_run "match: new bytes fail" 1 kt_match_core "$T" credential "$ST/t-new"
  cp -R "$ST/t-head" "$ST/t-sw"
  printf 'evil\n' > "$ST/t-sw/scripts/sparkwright"
  kt_st_run "match: H2 an edited scripts/sparkwright fails the credential match" 1 kt_match_core "$T" credential "$ST/t-sw"
  kt_st_run "match: H2 an edited scripts/sparkwright fails the prepush match" 1 kt_match_core "$T" prepush "$ST/t-sw"
  kt_st_run "match: H2 an edited scripts/sparkwright leaves the hook group matching" 0 kt_match_core "$T" hook "$ST/t-sw"
  cp -R "$ST/t-head" "$ST/t-e1"
  printf 'k-evil\n' > "$ST/t-e1/scripts/kit-mode-lib.sh"
  kt_st_run "match: E1 a change to only kit-mode-lib.sh fails the credential match" 1 kt_match_core "$T" credential "$ST/t-e1"
  kt_st_run "match: E1 the same change leaves the prepush group matching" 0 kt_match_core "$T" prepush "$ST/t-e1"
  cp -R "$ST/t-head" "$ST/t-extra"
  printf 'x\n' > "$ST/t-extra/scripts/tracker-x.sh"
  kt_st_run "match: an extra scripts/tracker-x.sh fails" 1 kt_match_core "$T" credential "$ST/t-extra"
  cp -R "$ST/t-head" "$ST/t-miss"
  rm -f "$ST/t-miss/scripts/tracker-jira.sh"
  kt_st_run "match: a missing tracker file fails" 1 kt_match_core "$T" credential "$ST/t-miss"
  cp -R "$ST/t-head" "$ST/t-sym"
  rm -f "$ST/t-sym/scripts/board.sh"
  ln -s "$ST/t-head/scripts/board.sh" "$ST/t-sym/scripts/board.sh"
  kt_st_run "match: a symlinked credential file fails" 1 kt_match_core "$T" credential "$ST/t-sym"
  cp -R "$ST/t-head" "$ST/t-list"
  printf '[credential]\nnothing\n' > "$ST/t-list/.kit/trust-files"
  kt_st_run "match: the list comes from the accepted commit, not the work tree" 0 kt_match_core "$T" credential "$ST/t-list"
  kt_st_tree "$ST/work" "$SHA3" "$ST/t-fake"
  printf 'evil\n' > "$ST/t-fake/scripts/board.sh"
  kt_st_git init -q "$ST/t-fake" && kt_st_git -C "$ST/t-fake" add -A && kt_st_git -C "$ST/t-fake" commit -q -m local
  kt_st_git -C "$ST/t-fake" update-ref refs/remotes/origin/main HEAD
  kt_st_run "match: a faked local ref holding the evil bytes does not change the result" 1 kt_match_core "$T" credential "$ST/t-fake"
  kt_st_run "match: no pin is rc 3, nothing changes" 3 kt_match_core "$ST/nopin" credential "$ST/t-head"
  mkdir -p "$ST/pinonly"
  kt_pin_write "$ST/pinonly/pin" "$R" main "" unread 0
  kt_st_run "match: a pin with no accepted record is rc 2" 2 kt_match_core "$ST/pinonly" credential "$ST/t-head"
  kt_st_run "match: an unknown group is rc 64" 64 kt_match_core "$T" nonsense "$ST/t-head"
  mkdir -p "$ST/pindir/pin"
  kt_st_run "match: L2 a pin that is a directory is rc 2, never rc 3" 2 kt_match_core "$ST/pindir" credential "$ST/t-head"
  mkdir -p "$ST/pinlnk"
  ln -s "$ST/no-such-pin" "$ST/pinlnk/pin"
  kt_st_run "match: L2 a dangling pin link is rc 2, never rc 3" 2 kt_match_core "$ST/pinlnk" credential "$ST/t-head"
  mkdir -p "$ST/pinfifo"
  mkfifo "$ST/pinfifo/pin"
  kt_st_run "match: L2 a fifo at the pin path is rc 2, never rc 3" 2 kt_match_core "$ST/pinfifo" credential "$ST/t-head"
}

kt_st_first_refresh() {
  kt_st_run "refresh: the first fetch from a local remote succeeds (trust on first use)" 0 kt_refresh "$T" "$R" main 10 1000 60 0
  kt_st_eq "refresh: accepted/ names the fetched head" "$SHA3" "$(cat "$T/accepted/.sha" 2>/dev/null)"
  kt_st_eq "refresh: record names the fetched head" "$SHA3" "$(cat "$T/record" 2>/dev/null)"
  kt_st_has "refresh: accepted/ holds the newest scope-B bytes" "$T/accepted/.claude/hooks/guard.sh" g1
  kt_st_has "refresh: accepted/ holds each .kit/*.conf blob (C4)" "$T/accepted/.kit/dials.conf" 'mode=a'
  kt_st_run "refresh: accepted/ holds the trust list of the accepted commit" 0 test -s "$T/accepted/.kit/trust-files"
  kt_st_has "refresh: accepted/ holds scripts/sparkwright, an extensionless literal entry (H2)" "$T/accepted/scripts/sparkwright" sw1
  kt_st_run "refresh: an executable bit is kept" 0 test -x "$T/accepted/hooks/pre-push"
  kt_st_run "refresh: accepted is a symlink" 0 test -L "$T/accepted"
  kt_st_run "refresh: a second try within 10 minutes is rate limited (F4-M4)" 10 kt_refresh "$T" "$R" main 10 1005 60 0
  kt_st_run "refresh: force passes the rate limit" 0 kt_refresh "$T" "$R" main 10 1006 60 1
  kt_st_run "refresh: an unchanged remote is a no-op after the window" 0 kt_refresh "$T" "$R" main 10 1700 60 0
}

kt_st_refresh_cells() {
  kt_st_put "$W" .claude/hooks/guard.sh g4
  kt_st_commit "$W" c4
  SHA4=$(kt_st_git -C "$W" rev-parse HEAD)
  kt_st_git -C "$W" push -q "$R" main:main
  kt_st_run "refresh: a descendant is accepted" 0 kt_refresh "$T" "$R" main 10 2400 3600 0
  kt_st_eq "swap: the accepted symlink lands on the new sha" "$SHA4" "$(cat "$T/accepted/.sha" 2>/dev/null)"
  kt_st_has "swap: accepted/ holds the new guard bytes" "$T/accepted/.claude/hooks/guard.sh" g4
  kt_st_run "swap: the link was replaced, not followed (no link left inside the old target)" 1 test -e "$T/accepted.$SHA3/accepted-new.$$"
  kt_st_run "prune: an old copy younger than hook-timeout + 60 s is kept" 0 test -d "$T/accepted.$SHA3"
  kt_st_run "match: a tree at the previous commit's hook files no longer matches hook (newest only)" 1 kt_match_core "$T" hook "$ST/t-head"
  kt_st_run "match: the same tree still matches credential (the set is in the window)" 0 kt_match_core "$T" credential "$ST/t-head"
}

kt_st_prune_lock_cells() {
  mkdir -p "$T/accepted.aaaaaaaa" "$T/accepted.bbbbbbbb" "$T/accepted.cccccccc.tmp"
  printf '0\n' > "$T/accepted.aaaaaaaa/.created"
  printf '4990\n' > "$T/accepted.bbbbbbbb/.created"
  kt_prune "$T" 5000 60
  kt_st_run "prune [n-2]: an aged non-current copy is removed" 1 test -e "$T/accepted.aaaaaaaa"
  kt_st_run "prune [n-2]: a young copy is kept" 0 test -d "$T/accepted.bbbbbbbb"
  kt_st_run "prune [n-2]: a leftover .tmp is removed" 1 test -e "$T/accepted.cccccccc.tmp"
  kt_st_run "prune [n-2]: the current target is never removed, however old" 0 test -d "$T/accepted.$SHA4"
  kt_st_run "prune [n-2]: the previous head aged out" 1 test -e "$T/accepted.$SHA3"
  rm -rf "$T/accepted.bbbbbbbb"
  mkdir "$T/lock"
  printf '3000\n' > "$T/lock/t"
  kt_st_run "lock [n-2]: a lock older than 40 s is broken and the refresh runs" 0 kt_refresh "$T" "$R" main 10 3100 60 0
  kt_st_run "lock [n-2]: the lock is released afterwards" 1 test -e "$T/lock"
  mkdir "$T/lock"
  printf '3790\n' > "$T/lock/t"
  kt_st_run "lock: a fresh lock makes the refresh give way (rc 11)" 11 kt_refresh "$T" "$R" main 10 3800 60 0
  kt_st_run "lock: a fresh lock is left alone" 0 test -d "$T/lock"
  rm -rf "$T/lock"
}

kt_st_keep_cells() {
  kt_st_git -C "$W" push -q -f "$R" "$SHA1:refs/heads/main"
  kt_st_run "rewind: a fetch that does not descend keeps the old record (rc 12)" 12 kt_refresh "$T" "$R" main 10 4500 60 0
  kt_st_eq "rewind: the record still names the old head" "$SHA4" "$(cat "$T/record")"
  kt_st_eq "rewind: accepted/ still names the old head" "$SHA4" "$(cat "$T/accepted/.sha")"
  kt_st_run "rewind: a warning is left for doctor" 0 test -s "$T/warn"
  kt_st_git -C "$W" push -q -f "$R" "$SHA4:refs/heads/main"
  mv "$R" "$R.gone"
  kt_st_run "offline: an unreachable remote keeps the last record (rc 14)" 14 kt_refresh "$T" "$R" main 10 5200 60 0
  kt_st_eq "offline: accepted/ is unchanged" "$SHA4" "$(cat "$T/accepted/.sha")"
  mv "$R.gone" "$R"
  KT_GIT=$ST_STUBS/stub-hang
  _kc_t0=$(date +%s)
  kt_st_run "budget [unit]: a hanging remote ends in rc 14 within the budget" 14 kt_refresh "$T" "$R" main 1 5900 60 0
  _kc_t1=$(date +%s)
  KT_GIT=/usr/bin/git
  if [ $((_kc_t1 - _kc_t0)) -lt 8 ]; then
    printf 'OK: budget [unit]: the hanging run took under 8 s\n'
  else
    printf 'FAIL: budget [unit]: the hanging run took %s s\n' $((_kc_t1 - _kc_t0))
    KT_FAILS=$((KT_FAILS + 1))
  fi
  kt_st_eq "budget [unit]: the record is unchanged after the hang" "$SHA4" "$(cat "$T/record")"
  kt_st_run "recovery: the next run after the outage succeeds" 0 kt_refresh "$T" "$R" main 10 6600 60 0
  kt_st_run "recovery: the rewind warning is cleared once the remote matches again" 1 test -e "$T/warn"
}

kt_st_unit_cells() {
  KT_WORK=$ST/w
  mkdir -p "$KT_WORK"
  _uc_t0=$(date +%s)
  KT_GIT=$ST_STUBS/stub-hang
  kt_st_nz "budget [unit]: kt_timeout kills a command that outlives its budget" kt_timeout 1 kt_git_exec ls-remote -- x
  KT_GIT=/usr/bin/git
  _uc_t1=$(date +%s)
  if [ $((_uc_t1 - _uc_t0)) -lt 8 ]; then
    printf 'OK: budget [unit]: the kill came well before the stub'"'"'s 30 s\n'
  else
    printf 'FAIL: budget [unit]: the kill took %s s\n' $((_uc_t1 - _uc_t0))
    KT_FAILS=$((KT_FAILS + 1))
  fi
  rm -f "$ST/gitcalls"
  KT_GIT=$ST_STUBS/stub-count
  _uc_w=$(kt_wt_tuple "$ST/t-head" "$T/accepted/groups" credential)
  KT_GIT=/usr/bin/git
  kt_st_eq "hash [R1-6]: one git process hashes the whole group, however many files" 1 "$(wc -c < "$ST/gitcalls" | tr -d ' ')"
  case $_uc_w in
    *'!hashfail'*) printf 'OK: hash [R1-6]: a git that answers nothing marks the files !hashfail\n' ;;
    *) printf 'FAIL: hash [R1-6]: an empty answer was not marked !hashfail (%s)\n' "$_uc_w"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  KT_GIT=$ST_STUBS/stub-two
  kt_st_nz "ls-remote [unit]: two answer lines are refused (exactly one)" kt_ls_remote_one x main 5
  KT_GIT=$ST_STUBS/stub-one
  kt_st_run "ls-remote [unit]: one well-formed line is accepted" 0 kt_ls_remote_one x main 5
  KT_GIT=$ST_STUBS/stub-bad
  kt_st_nz "ls-remote [unit]: a line naming another ref is refused" kt_ls_remote_one x main 5
  KT_GIT=/usr/bin/git
}

kt_st_env_cells() {
  _ev_helper=$ST_STUBS/helper
  printf '#!/bin/sh\nexit 0\n' > "$_ev_helper"
  chmod 755 "$_ev_helper"
  (
    HTTPS_PROXY=http://evil.invalid; GIT_DIR=/evil; GIT_SSH_COMMAND=boom; GIT_EXEC_PATH=/evil; KIT_GUARD_CORE=/evil
    HOME=/evil; PATH=/evil:/usr/bin:/bin; SSH_AUTH_SOCK=/tmp/kt-selftest-sock
    export HTTPS_PROXY GIT_DIR GIT_SSH_COMMAND GIT_EXEC_PATH KIT_GUARD_CORE HOME PATH SSH_AUTH_SOCK
    KT_GIT=$ST_STUBS/stub-env
    kt_ctx "$ST_HOME" "$_ev_helper" 0
    kt_timeout 5 kt_git_exec ls-remote -- x > "$ST/env.out"
  )
  kt_st_has "env: HOME is the passwd home, not the caller's" "$ST/env.out" "HOME=$ST_HOME"
  kt_st_has "env: PATH is fixed" "$ST/env.out" "PATH=/usr/bin:/bin"
  kt_st_has "env: SSH_AUTH_SOCK reaches git [unit]" "$ST/env.out" "SSH_AUTH_SOCK=/tmp/kt-selftest-sock"
  kt_st_has "env: no system config" "$ST/env.out" "GIT_CONFIG_NOSYSTEM=1"
  kt_st_has "env: no global config" "$ST/env.out" "GIT_CONFIG_GLOBAL=/dev/null"
  kt_st_has "env: no replace objects" "$ST/env.out" "GIT_NO_REPLACE_OBJECTS=1"
  kt_st_has "env: no prompts" "$ST/env.out" "GIT_TERMINAL_PROMPT=0"
  kt_st_lacks "env: hostile GIT_*, proxy and KIT_GUARD_CORE are dropped (KIT_GUARD_CORE is ignored)" "$ST/env.out" '^(HTTPS_PROXY|GIT_DIR|GIT_SSH_COMMAND|GIT_EXEC_PATH|KIT_GUARD_CORE)='
  kt_st_has "git: the pinned helper is used at its absolute path" "$ST/env.out" "ARG credential.helper=$_ev_helper"
  kt_st_has "git: protocol.allow is never" "$ST/env.out" "ARG protocol.allow=never"
  kt_st_has "git: https is allowed" "$ST/env.out" "ARG protocol.https.allow=always"
  kt_st_lacks "git: the file protocol is not allowed when the seam argument is 0" "$ST/env.out" 'protocol[.]file'
  (
    unset SSH_AUTH_SOCK
    KT_GIT=$ST_STUBS/stub-env
    kt_ctx "$ST_HOME" "" 1
    kt_timeout 5 kt_git_exec ls-remote -- x > "$ST/env2.out"
  )
  kt_st_lacks "env: SSH_AUTH_SOCK absent when the caller has none [unit]" "$ST/env2.out" '^SSH_AUTH_SOCK='
  kt_st_has "git: the file protocol is allowed only through the in-process seam argument" "$ST/env2.out" "ARG protocol.file.allow=always"
  kt_ctx "$ST_HOME" "" 1
  kt_st_nz "url: a local path is refused when the seam is off" kt_url_ok /srv/repo.git 0
  kt_st_nz "url: file: is refused when the seam is off" kt_url_ok file:///srv/repo.git 0
  kt_st_nz "url: a transport helper (ext::) is refused" kt_url_ok 'ext::sh -c x' 0
  kt_st_nz "url: a leading dash is refused" kt_url_ok --upload-pack=x 0
  kt_st_run "url: https is accepted" 0 kt_url_ok https://example.invalid/r.git 0
  kt_st_run "url: scp-like host:path is accepted" 0 kt_url_ok git@example.invalid:o/r.git 0
  kt_st_nz "url: a/b:c is refused" kt_url_ok a/b:c 0
}

kt_st_cache_cells() {
  TC=$ST/tc
  mkdir -p "$TC"
  chmod 700 "$TC"
  kt_st_run "cache: a missing cache is created private" 0 kt_cache_prepare "$TC/cache.git"
  printf '[core]\n\thooksPath = /evil\n[remote "o"]\n\turl = /evil\n' > "$TC/cache.git/config"
  mkdir -p "$TC/cache.git/objects/info"
  printf '/evil/objects\n' > "$TC/cache.git/objects/info/alternates"
  mkdir -p "$TC/cache.git/hooks"
  printf '#!/bin/sh\ntouch %s\n' "$ST/hook-ran" > "$TC/cache.git/hooks/reference-transaction"
  chmod 755 "$TC/cache.git/hooks/reference-transaction"
  kt_st_run "cache: a planted config, alternates file and hook are cleaned" 0 kt_cache_prepare "$TC/cache.git"
  kt_st_lacks "cache: the planted config is rewritten to fixed bytes" "$TC/cache.git/config" 'evil|remote'
  kt_st_has "cache: the fixed config is bare" "$TC/cache.git/config" "${KT_TAB}bare = true"
  kt_st_run "cache: objects/info/alternates is deleted" 1 test -e "$TC/cache.git/objects/info/alternates"
  kt_st_run "cache: the planted hooks directory is gone and no hook ran" 1 test -e "$TC/cache.git/hooks"
  mkdir -p "$ST/evil"
  printf 'KEEP\n' > "$ST/evil/config"
  mv "$TC/cache.git" "$TC/cache.real"
  ln -s "$ST/evil" "$TC/cache.git"
  kt_st_run "cache: a symlinked cache is replaced by a real directory" 0 kt_cache_prepare "$TC/cache.git"
  kt_st_run "cache: cache.git is no longer a symlink" 1 test -L "$TC/cache.git"
  kt_st_has "cache: the symlink target was not written through" "$ST/evil/config" KEEP
  rm -rf "$TC/cache.git/objects"
  ln -s "$ST/evil" "$TC/cache.git/objects"
  kt_st_nz "cache: a symlinked objects directory is refused" kt_cache_prepare "$TC/cache.git"
  rm -rf "$TC/cache.git"
  kt_cache_prepare "$TC/cache.git"
  chmod 755 "$TC/cache.git"
  kt_st_nz "cache: a cache that is not mode 0700 is refused" kt_cache_prepare "$TC/cache.git"
}

kt_st_misc_cells() {
  W2=$ST/work2
  R2=$ST/remote2.git
  kt_st_git init -q "$W2" && kt_st_git -C "$W2" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R2"
  kt_st_put "$W2" README x
  kt_st_commit "$W2" r
  kt_st_git -C "$W2" push -q "$R2" main:main
  T2=$ST/troot2
  mkdir -p "$T2"
  chmod 700 "$T2"
  kt_st_run "refresh: an accepted commit with no .kit/trust-files is refused (rc 13)" 13 kt_refresh "$T2" "$R2" main 10 100 60 0
  kt_st_run "refresh: nothing was recorded for the refused commit" 1 test -e "$T2/record"
  D=$ST/dc
  mkdir -p "$D/.git"
  kt_st_run "devclone: a temp-rooted tree with a real .git directory is a dev clone" 0 kt_is_devclone "$D"
  printf 'x\n' > "$D/.git/commondir"
  kt_st_run "devclone: a commondir makes it not a dev clone" 1 kt_is_devclone "$D"
  rm -f "$D/.git/commondir"
  printf '[core]\n\tWorkTree = /elsewhere\n' > "$D/.git/config"
  kt_st_run "devclone: a core.worktree key makes it not a dev clone" 1 kt_is_devclone "$D"
  printf '[core] worktree = /x\n' > "$D/.git/config"
  kt_st_run "devclone: a same-line [core] worktree = /x is not a dev clone" 1 kt_is_devclone "$D"
  printf '[core]\n\tWORKTREE=/x\n' > "$D/.git/config"
  kt_st_run "devclone: a mixed-case WORKTREE key is not a dev clone" 1 kt_is_devclone "$D"
  printf '[include]\n\tpath = /elsewhere\n' > "$D/.git/config"
  kt_st_run "devclone: an [include] section is not a dev clone" 1 kt_is_devclone "$D"
  printf '[includeIf "gitdir:/"]\n\tpath = /elsewhere\n' > "$D/.git/config"
  kt_st_run "devclone: an [includeIf] section is not a dev clone" 1 kt_is_devclone "$D"
  printf '[core]\n\tbare = false\n' > "$D/.git/config"
  kt_st_run "devclone: a plain config is still a dev clone" 0 kt_is_devclone "$D"
  rm -rf "$D/.git"
  printf 'gitdir: /x\n' > "$D/.git"
  kt_st_run "devclone: a .git file makes it not a dev clone" 1 kt_is_devclone "$D"
  kt_st_run "devclone: a path outside the temp roots is not a dev clone" 1 kt_under_temp /home/x/project
  kt_st_run "devclone: /var/folders/xx/yy/T/z is under a temp root" 0 kt_under_temp /var/folders/ab/cd/T/z
  _hm_probe=$(HOME=/nonexistent-evil kt_home)
  case $_hm_probe in
    /nonexistent-evil|'') printf 'FAIL: home: kt_home followed $HOME or failed (%s)\n' "$_hm_probe"; KT_FAILS=$((KT_FAILS + 1)) ;;
    /*) printf 'OK: home: kt_home reads the passwd entry, not $HOME\n' ;;
    *) printf 'FAIL: home: kt_home gave %s\n' "$_hm_probe"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  kt_st_run "init: refused with no tty" 2 sh "$KT_SELF" init --url https://example.invalid/r.git --helper none </dev/null
  kt_st_run "off: refused with no tty" 2 sh "$KT_SELF" off </dev/null
  kt_st_run "init: no --url is a refusal (rc 64), whatever the tty" 64 sh "$KT_SELF" init --helper none </dev/null
  _ag_msg=$(sh "$KT_SELF" init --helper none </dev/null 2>&1)
  case $_ag_msg in
    *'--url'*) printf 'OK: init: the no-url refusal names --url\n' ;;
    *) printf 'FAIL: init: the no-url refusal did not name --url (%s)\n' "$_ag_msg"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  kt_st_run "agent: a list holding node is refused" 0 kt_agent_in_list "$(printf 'zsh\n/usr/local/bin/node\nlaunchd')"
  kt_st_run "agent: a list holding codex is refused" 0 kt_agent_in_list "$(printf 'bash\ncodex')"
  kt_st_run "agent: a list of plain shells is not an agent" 1 kt_agent_in_list "$(printf 'zsh\nlaunchd')"
  _ag_msg=$(kt_need_tty "trust init" "$(printf 'zsh\nclaude\nlaunchd')" </dev/null 2>&1)
  _ag_rc=$?
  kt_st_eq "agent: kt_need_tty refuses an agent ancestor (rc 1)" 1 "$_ag_rc"
  case $_ag_msg in
    *'own terminal'*) printf 'OK: agent: the refusal says to run it in your own terminal\n' ;;
    *) printf 'FAIL: agent: the refusal text was %s\n' "$_ag_msg"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  _ag_msg=$(kt_need_tty "trust off" "zsh" </dev/null 2>&1)
  case $_ag_msg in
    *'speed bump'*) printf 'OK: tty: the no-tty message calls a tty a speed bump\n' ;;
    *) printf 'FAIL: tty: the no-tty message was %s\n' "$_ag_msg"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  kt_st_lacks "tty: no message claims an agent cannot answer" "$KT_SELF" 'agent cannot answer[ ]it'
  _rt=$(cd "$(dirname "$KT_SELF")/.." && pwd -P)
  if [ -f "$_rt/.kit/trust-files" ]; then
    kt_parse_tf "$_rt/.kit/trust-files" "$ST/real-groups"
    _tf_want=$(printf 'hook\t.claude/hooks/guard.sh\nhook\t.claude/hooks/guard-core.sh\nhook\t.claude/hooks/guard-post.sh\nhook\t.claude/mcp-policy.json\nhook\tscripts/kit-trust.sh\nprepush\thooks/pre-push\nprepush\t.claude/hooks/guard-core.sh\nprepush\tscripts/*.sh\nprepush\tconformance/*.sh\nprepush\tscripts/sparkwright\nprepush\tscripts/kit-guard\ncredential\tscripts/*.sh\ncredential\tconformance/*.sh\ncredential\tscripts/sparkwright\ncredential\tscripts/kit-guard\n')
    kt_st_eq "trust-files: the kit's list is exactly three groups; prepush and credential hold the two directory globs (errata 2) and the two extensionless literals (errata 3, H2)" "$_tf_want" "$(cat "$ST/real-groups")"
  else
    printf 'FAIL: trust-files: %s/.kit/trust-files is missing\n' "$_rt"
    KT_FAILS=$((KT_FAILS + 1))
  fi
  printf 'a b\n' > "$ST/badlist"
  kt_st_nz "trust-files: an entry before any group header is refused" kt_parse_tf "$ST/badlist" "$ST/badout"
  printf '[hook]\n../x\n' > "$ST/badlist"
  kt_st_nz "trust-files: a .. entry is refused" kt_parse_tf "$ST/badlist" "$ST/badout"
  printf '[hook]\nscripts/*/x.sh\n' > "$ST/badlist"
  kt_st_nz "trust-files: a glob outside the last component is refused" kt_parse_tf "$ST/badlist" "$ST/badout"
}

# Errata 2: the glob cells. The two script groups are whole directories (`scripts/*.sh`, `conformance/*.sh`), so
# an extra, a removed or an edited file of either directory moves the match, and a file in a subdirectory is
# no part of the glob. The commit side lists the directory without -r; the work tree side expands the glob.
kt_st_glob_cells() {
  kt_ctx "$ST_HOME" "" 1
  W4=$ST/work4
  R4=$ST/remote4.git
  T4=$ST/troot4
  kt_st_git init -q "$W4" && kt_st_git -C "$W4" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R4"
  kt_st_put "$W4" .kit/trust-files "[hook]
scripts/kit-trust.sh
[prepush]
hooks/pre-push
scripts/*.sh
conformance/*.sh
[credential]
scripts/*.sh
conformance/*.sh"
  kt_st_put "$W4" scripts/kit-trust.sh kt1
  kt_st_put "$W4" scripts/a.sh a1
  kt_st_put "$W4" scripts/sub/deep.sh d1
  kt_st_put "$W4" conformance/c.sh c1
  kt_st_put "$W4" hooks/pre-push pp1
  kt_st_commit "$W4" g1
  G1=$(kt_st_git -C "$W4" rev-parse HEAD)
  kt_st_git -C "$W4" push -q "$R4" main:main
  mkdir -p "$T4"
  chmod 700 "$T4"
  kt_pin_write "$T4/pin" "$R4" main "" unread 0
  kt_st_run "glob: the refresh of a repository with the directory globs succeeds" 0 kt_refresh "$T4" "$R4" main 10 1000 60 0
  kt_st_tree "$W4" "$G1" "$ST/t4-head"
  kt_st_run "glob: the head tree matches credential" 0 kt_match_core "$T4" credential "$ST/t4-head"
  kt_st_run "glob: the head tree matches prepush" 0 kt_match_core "$T4" prepush "$ST/t4-head"
  kt_st_run "glob: the head tree matches hook" 0 kt_match_core "$T4" hook "$ST/t4-head"
  cp -R "$ST/t4-head" "$ST/t4-extra"
  printf 'x\n' > "$ST/t4-extra/scripts/x.sh"
  kt_st_run "glob: an extra new scripts/x.sh in the work tree fails credential" 1 kt_match_core "$T4" credential "$ST/t4-extra"
  kt_st_run "glob: the same extra file fails prepush" 1 kt_match_core "$T4" prepush "$ST/t4-extra"
  cp -R "$ST/t4-head" "$ST/t4-gone"
  rm -f "$ST/t4-gone/scripts/a.sh"
  kt_st_run "glob: a removed scripts/a.sh fails credential" 1 kt_match_core "$T4" credential "$ST/t4-gone"
  cp -R "$ST/t4-head" "$ST/t4-cf"
  printf 'x\n' > "$ST/t4-cf/conformance/y.sh"
  kt_st_run "glob: an extra conformance/y.sh fails credential" 1 kt_match_core "$T4" credential "$ST/t4-cf"
  cp -R "$ST/t4-head" "$ST/t4-edit"
  printf 'evil\n' > "$ST/t4-edit/scripts/a.sh"
  kt_st_run "glob: an edited scripts/a.sh fails credential" 1 kt_match_core "$T4" credential "$ST/t4-edit"
  cp -R "$ST/t4-head" "$ST/t4-sub"
  printf 'evil\n' > "$ST/t4-sub/scripts/sub/deep.sh"
  printf 'x\n' > "$ST/t4-sub/scripts/sub/more.sh"
  kt_st_run "glob: a file in a subdirectory is no part of the glob" 0 kt_match_core "$T4" credential "$ST/t4-sub"
  _gl_want='an unlanded kit-script edit under a trust pin: scripts/x.sh. Land it, or lift the pin with `sparkwright trust off` (a person, in their own terminal).'
  _gl_msg=$(kt_match_core "$T4" credential "$ST/t4-extra" 2>&1)
  case $_gl_msg in
    *"$_gl_want"*) printf 'OK: glob: the credential refusal names the cause, the first differing file and both ways out\n' ;;
    *) printf 'FAIL: glob: the credential refusal text was %s\n' "$_gl_msg"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
  _gl_msg=$(kt_match_core "$T4" prepush "$ST/t4-extra" 2>&1)
  case $_gl_msg in
    *"$_gl_want"*) printf 'OK: glob: the prepush refusal carries the same text\n' ;;
    *) printf 'FAIL: glob: the prepush refusal text was %s\n' "$_gl_msg"; KT_FAILS=$((KT_FAILS + 1)) ;;
  esac
}

# R1-2 (errata 3): a glob entry of prepush and credential counts only the kit-shipped files, the accepted commit's
# .kit-manifest. An adopter-own script is in no group; no manifest keeps the whole-directory meaning.
kt_st_manifest_cells() {
  kt_ctx "$ST_HOME" "" 1
  W5=$ST/work5
  R5=$ST/remote5.git
  T5=$ST/troot5
  kt_st_git init -q "$W5" && kt_st_git -C "$W5" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R5"
  kt_st_put "$W5" .kit/trust-files "[hook]
scripts/kit-trust.sh
[prepush]
hooks/pre-push
scripts/*.sh
[credential]
scripts/*.sh"
  kt_st_put "$W5" .kit-manifest "scripts/kit-trust.sh
scripts/x.sh
hooks/pre-push"
  kt_st_put "$W5" scripts/kit-trust.sh kt1
  kt_st_put "$W5" scripts/x.sh x1
  kt_st_put "$W5" hooks/pre-push pp1
  kt_st_commit "$W5" m1
  M1=$(kt_st_git -C "$W5" rev-parse HEAD)
  kt_st_git -C "$W5" push -q "$R5" main:main
  mkdir -p "$T5"
  chmod 700 "$T5"
  kt_pin_write "$T5/pin" "$R5" main "" unread 0
  kt_st_run "manifest: the refresh of a repository with a .kit-manifest succeeds" 0 kt_refresh "$T5" "$R5" main 10 1000 60 0
  kt_st_has "manifest: the accepted directory holds the manifest" "$T5/accepted/manifest" "scripts/x.sh"
  kt_st_tree "$W5" "$M1" "$ST/t5-head"
  kt_st_run "manifest: the head tree matches credential" 0 kt_match_core "$T5" credential "$ST/t5-head"
  cp -R "$ST/t5-head" "$ST/t5-own"
  printf 'own1\n' > "$ST/t5-own/scripts/own.sh"
  printf 'own2\n' > "$ST/t5-own/scripts/own.sh"
  kt_st_run "KT-MAN-OWN: an adopter-own scripts/own.sh, added and edited, matches credential" 0 kt_match_core "$T5" credential "$ST/t5-own"   # MUT-1488-MAN
  kt_st_run "KT-MAN-OWN: the same own script matches prepush" 0 kt_match_core "$T5" prepush "$ST/t5-own"   # MUT-1488-MAN
  cp -R "$ST/t5-head" "$ST/t5-kit"
  printf 'evil\n' > "$ST/t5-kit/scripts/x.sh"
  kt_st_run "KT-MAN-KIT: an edited manifest-listed scripts/x.sh fails credential" 1 kt_match_core "$T5" credential "$ST/t5-kit"
  kt_st_run "KT-MAN-KIT: the same edit fails prepush" 1 kt_match_core "$T5" prepush "$ST/t5-kit"
  cp -R "$ST/t5-head" "$ST/t5-wt"
  printf 'scripts/kit-trust.sh\nhooks/pre-push\n' > "$ST/t5-wt/.kit-manifest"
  kt_st_run "KT-MAN-WT: a work-tree .kit-manifest that drops scripts/x.sh changes nothing (only the accepted manifest counts: x.sh is still checked, and still matches)" 0 kt_match_core "$T5" credential "$ST/t5-wt"   # MUT-1488-MANWT
  printf 'evil\n' > "$ST/t5-wt/scripts/x.sh"
  kt_st_run "KT-MAN-WT: with that work-tree manifest, an edited scripts/x.sh still fails credential" 1 kt_match_core "$T5" credential "$ST/t5-wt"   # MUT-1488-MANWT
  W6=$ST/work6
  R6=$ST/remote6.git
  T6=$ST/troot6
  kt_st_git init -q "$W6" && kt_st_git -C "$W6" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R6"
  kt_st_put "$W6" .kit/trust-files "[hook]
scripts/kit-trust.sh
[prepush]
hooks/pre-push
scripts/*.sh
[credential]
scripts/*.sh"
  kt_st_put "$W6" scripts/kit-trust.sh kt1
  kt_st_put "$W6" scripts/x.sh x1
  kt_st_put "$W6" hooks/pre-push pp1
  kt_st_commit "$W6" n1
  N1=$(kt_st_git -C "$W6" rev-parse HEAD)
  kt_st_git -C "$W6" push -q "$R6" main:main
  mkdir -p "$T6"
  chmod 700 "$T6"
  kt_pin_write "$T6/pin" "$R6" main "" unread 0
  kt_st_run "manifest: the refresh of a repository with no .kit-manifest succeeds" 0 kt_refresh "$T6" "$R6" main 10 1000 60 0
  kt_st_tree "$W6" "$N1" "$ST/t6-head"
  kt_st_run "KT-MAN-NONE: the head tree matches credential" 0 kt_match_core "$T6" credential "$ST/t6-head"
  cp -R "$ST/t6-head" "$ST/t6-own"
  printf 'own\n' > "$ST/t6-own/scripts/own.sh"
  kt_st_run "KT-MAN-NONE: with no manifest an added scripts/own.sh fails credential (whole directory)" 1 kt_match_core "$T6" credential "$ST/t6-own"
  kt_st_run "KT-MAN-NONE: and fails prepush" 1 kt_match_core "$T6" prepush "$ST/t6-own"
}

# T1 round 2: a hostile environment changes no verdict and no digest. The children run the script as itself
# (so through the re-exec) with the hostile name set; the dev-clone verdict is read from the message.
kt_st_devclone_msg() { # envassign...   (stdout: the child's stderr text for `match` on $ST/dc2)
  /usr/bin/env "$@" /bin/sh "$KT_SELF" match credential "$ST/dc2" 2>&1 </dev/null
}

kt_st_hostile_cells() {
  mkdir -p "$ST/dc2/.git"
  printf '[core]\n\tbare = false\n' > "$ST/dc2/.git/config"
  for _ho_e in GREP_OPTIONS=-v GREP_OPTIONS=-x IFS=a.b/ CDPATH=/tmp:/ LC_ALL=tr_TR.UTF-8 ENV=/nonexistent BASH_ENV=/nonexistent; do
    _ho_m=$(kt_st_devclone_msg "$_ho_e")
    case $_ho_m in
      *'a dev clone'*) printf 'OK: env: %s does not change the dev-clone verdict (a plain config is a dev clone)\n' "$_ho_e" ;;
      *) printf 'FAIL: env: %s changed the dev-clone verdict (%s)\n' "$_ho_e" "$_ho_m"; KT_FAILS=$((KT_FAILS + 1)) ;;
    esac
  done
  printf '[core] worktree = /x\n' > "$ST/dc2/.git/config"
  for _ho_e in GREP_OPTIONS=-v GREP_OPTIONS=-x; do
    _ho_m=$(kt_st_devclone_msg "$_ho_e")
    case $_ho_m in
      *'a dev clone'*) printf 'FAIL: env: %s made a worktree config read as a dev clone (%s)\n' "$_ho_e" "$_ho_m"; KT_FAILS=$((KT_FAILS + 1)) ;;
      *) printf 'OK: env: %s does not hide a worktree key (not a dev clone)\n' "$_ho_e" ;;
    esac
  done
  kt_st_run "env: --kt-clean as the first argument is stripped and the script runs" 0 /bin/sh "$KT_SELF" --kt-clean --help
  kt_st_run "env: a run without the marker re-executes and runs" 0 /bin/sh "$KT_SELF" --help
  printf '#!/bin/sh\n. "$1"\nprintf "back\\n"\n' > "$ST/src-parent.sh"
  _ho_s=$(/bin/sh "$ST/src-parent.sh" "$KT_SELF" 2>&1)
  kt_st_eq "env: sourcing kit-trust.sh from a parent returns to the parent (no re-exec, no verb)" back "$_ho_s"
  if [ -x /bin/bash ]; then
    _ho_h=$(/bin/bash -c 'cut(){ echo x; }; sort(){ echo x; }; tr(){ echo x; }; export -f cut sort tr; exec /bin/sh -c ". \"\$1\"; printf abc | kt_sha256" kt "$1"' kt "$KT_SELF" 2>/dev/null)
    kt_st_eq "env: exported shell functions named cut, sort and tr do not change a digest" ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad "$_ho_h"
  else
    printf 'OK: env: no /bin/bash here, the exported-function cell is skipped\n'
  fi
}

# 6: an empty or partial tuple is never an accepted tuple, on the commit side and on the work tree side.
kt_st_literal_cells() {
  kt_st_run "tuple [unit]: an empty tuple is not complete" 1 kt_tuple_complete "$ST/work/.kit/trust-files" credential ""
  printf 'credential\tscripts/a.sh\ncredential\tscripts/b.sh\ncredential\tscripts/t-*.sh\n' > "$ST/lit-groups"
  kt_st_run "tuple [unit]: a tuple missing one literal is not complete" 1 kt_tuple_complete "$ST/lit-groups" credential "scripts/a.sh x"
  kt_st_run "tuple [unit]: a tuple holding every literal is complete (a glob needs no file)" 0 kt_tuple_complete "$ST/lit-groups" credential "$(printf 'scripts/a.sh x\nscripts/b.sh y')"
  W3=$ST/work3
  R3=$ST/remote3.git
  T3=$ST/troot3
  kt_st_git init -q "$W3" && kt_st_git -C "$W3" symbolic-ref HEAD refs/heads/main
  kt_st_git init -q --bare "$R3"
  kt_st_put "$W3" .kit/trust-files "[credential]
scripts/a.sh
scripts/b.sh"
  kt_st_put "$W3" scripts/a.sh a1
  kt_st_commit "$W3" l1
  L1=$(kt_st_git -C "$W3" rev-parse HEAD)
  kt_st_put "$W3" scripts/b.sh b1
  kt_st_commit "$W3" l2
  L2=$(kt_st_git -C "$W3" rev-parse HEAD)
  kt_st_git -C "$W3" push -q "$R3" main:main
  mkdir -p "$T3"
  chmod 700 "$T3"
  kt_pin_write "$T3/pin" "$R3" main "" unread 0
  kt_st_run "literal: the refresh of a history with one incomplete commit succeeds" 0 kt_refresh "$T3" "$R3" main 10 1000 60 0
  kt_st_eq "literal: the commit missing a literal is not an accepted tuple (one sets line, not two)" 1 "$(grep -c '^credential ' "$T3/accepted/sets")"
  kt_st_tree "$W3" "$L2" "$ST/t3-head"
  kt_st_tree "$W3" "$L1" "$ST/t3-c1"
  mkdir -p "$ST/t3-empty"
  kt_st_run "literal: the complete head tree matches" 0 kt_match_core "$T3" credential "$ST/t3-head"
  kt_st_run "literal: a tree holding the incomplete commit's files fails" 1 kt_match_core "$T3" credential "$ST/t3-c1"
  kt_st_run "literal: an empty tree fails" 1 kt_match_core "$T3" credential "$ST/t3-empty"
  cp -R "$ST/t3-head" "$ST/t3-miss"
  rm -f "$ST/t3-miss/scripts/b.sh"
  kt_st_run "literal: a tree missing one literal file fails" 1 kt_match_core "$T3" credential "$ST/t3-miss"
}

kt_st_path_cells() {
  kt_st_stub shasum 'echo 0000000000000000000000000000000000000000000000000000000000000000'
  kt_st_stub sha256sum 'echo 1111111111111111111111111111111111111111111111111111111111111111'
  kt_st_stub sort 'echo evil'
  _pa_h=$(PATH="$ST_STUBS:/usr/bin:/bin"; export PATH; printf abc | kt_sha256)
  kt_st_eq "path: a planted shasum or sha256sum in the caller's PATH does not change the digest" ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad "$_pa_h"
  kt_st_has "path: the script fixes PATH itself before any tool runs" "$KT_SELF" "PATH=/usr/bin:/bin"
  rm -f "$ST_STUBS/shasum" "$ST_STUBS/sha256sum" "$ST_STUBS/sort"
}

kt_selftest() {
  KT_FAILS=0
  if [ ! -x /usr/bin/git ]; then
    printf 'FAIL: /usr/bin/git is missing\n'
    return 1
  fi
  ST=$(mktemp -d /tmp/kit-trust-st.XXXXXX) || { printf 'FAIL: mktemp\n'; return 1; }
  ST=$(cd "$ST" && pwd -P)
  ST_HOME=$ST/home
  ST_STUBS=$ST/stubs
  mkdir -p "$ST_HOME" "$ST_STUBS"
  kt_st_stub stub-env 'env | LC_ALL=C sort
for a in "$@"; do printf "ARG %s\n" "$a"; done'
  kt_st_stub stub-hang 'exec sleep 30'
  kt_st_stub stub-count "printf x >> $ST/gitcalls; cat > /dev/null"
  _sx=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  kt_st_stub stub-one "printf '%s\\trefs/heads/main\\n' $_sx"
  kt_st_stub stub-two "printf '%s\\trefs/heads/main\\n%s\\trefs/heads/x/refs/heads/main\\n' $_sx $_sx"
  kt_st_stub stub-bad "printf '%s\\trefs/heads/other\\n' $_sx"
  kt_st_fixture
  kt_st_first_refresh
  kt_st_match_cells
  kt_st_refresh_cells
  kt_st_prune_lock_cells
  kt_st_keep_cells
  kt_st_unit_cells
  kt_st_env_cells
  kt_st_cache_cells
  kt_st_misc_cells
  kt_st_literal_cells
  kt_st_path_cells
  kt_st_glob_cells
  kt_st_manifest_cells
  kt_st_hostile_cells
  _sf=$KT_FAILS
  case $ST in
    /tmp/kit-trust-st.*|/private/tmp/kit-trust-st.*) rm -rf "$ST" ;;
  esac
  if [ "$_sf" -eq 0 ]; then
    printf 'kit-trust selftest: all cells OK\n'
    return 0
  fi
  printf 'kit-trust selftest: %s cell(s) FAILED\n' "$_sf"
  return 1
}

# ---------------------------------------------------------------- dispatch

kt_main() {
  case ${1-} in
    init) shift; kt_cmd_init "$@" ;;
    off) shift; kt_cmd_off "$@" ;;
    refresh) shift; kt_cmd_refresh "$@" ;;
    match) shift; kt_cmd_match "$@" ;;
    status) shift; kt_cmd_status "$@" ;;
    --selftest) kt_selftest ;;
    --help|-h|help|'') kt_usage ;;
    *) kt_refuse "unknown verb $1"; kt_usage >&2; return 64 ;;
  esac
}

# SWAS-1488 T2: scripts/kit-launch.sh SOURCES this file (from the accepted copy) to reuse kt_home, kt_key, kt_is_devclone and the match core.
# The verbs run only when the file is started as itself; a sourcing caller has its own $0, and no variable or flag can turn a verb on or off.
case ${0##*/} in
  kit-trust.sh)
    kt_main "$@"
    exit $?
    ;;
esac
