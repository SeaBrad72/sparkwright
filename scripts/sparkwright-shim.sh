#!/bin/sh
# What it changes: nothing itself; it runs the accepted scripts/sparkwright with --data-root <top>, so the verb's own effects apply.
# Guardrails: exit 2 with nothing run when there is no pin, no accepted scripts/sparkwright, or a caller-supplied --data-root or --code-root.
# sparkwright-shim — the out-of-tree `sparkwright` for SWAS-1488 C3 (docs/architecture/2026-12-20-branch-switch-cp-1488-design.md C3, Q11a, D1, D2).
# POSIX sh: dash and bash, with none of `[[`, `local`, arrays or one-line `case ... esac`. Preflight installs this file as ~/.sparkwright/bin/sparkwright (mode 755;
# the installed name has no suffix); this file is only the source.
#
#   sparkwright <verb> [args...]     runs <trust dir>/accepted/scripts/sparkwright --data-root <top> <verb> [args...]
#   sparkwright-shim.sh --selftest   the cells below (no network, no real ~/.sparkwright)
#
# WHY. Under a pin the guard refuses an agent command that runs a kit script while the credential-path files are not one accepted set (C3). This shim is the way
# through: it never runs the work tree's bytes, only the ACCEPTED copy, and it gives that copy the repository as DATA (`--data-root <top>`), never as code.
#
# WHAT IT REFUSES (exit 2, one line, nothing run): no pin for this repository; a pin whose accepted record has no scripts/sparkwright; a caller-supplied --data-root or
# --code-root (the roots are this shim's to set, never the caller's); a top that cannot be found. The top is the physical CLAUDE_PROJECT_DIR when the harness set it, else the
# nearest ancestor of the working directory that holds .git.
#
# HARD RULES (D2). Home comes from the passwd entry, never the environment's home variable. PATH is fixed here. No root or path is read from the environment except
# CLAUDE_PROJECT_DIR. The selftest seam is FUNCTION ARGUMENTS only (ss_run takes the home, the top and the exec mode): no variable, flag or environment value reaches it.

set -u
PATH=/usr/bin:/bin
SS_TAB=$(printf '\t')
# nosemgrep: bash.lang.security.ifs-tampering.ifs-tampering
IFS=" $SS_TAB
"

ss_say() { printf '%s\n' "$*" >&2; }
ss_refuse() { printf 'sparkwright shim: REFUSED - %s\n' "$*" >&2; }

ss_sha256() {   # stdin -> 64 lowercase hex, rc 1 on any doubt
  _ss_o=''
  if [ -x /usr/bin/shasum ]; then
    _ss_o=$(/usr/bin/shasum -a 256 2>/dev/null) || return 1
  elif [ -x /usr/bin/sha256sum ]; then
    _ss_o=$(/usr/bin/sha256sum 2>/dev/null) || return 1
  elif [ -x /sbin/sha256 ]; then
    _ss_o=$(/sbin/sha256 -q 2>/dev/null) || return 1
  else
    return 1
  fi
  _ss_o=${_ss_o%% *}
  case $_ss_o in
    ''|*[!0-9a-f]*) return 1 ;;
  esac
  [ "${#_ss_o}" -eq 64 ] || return 1
  printf '%s\n' "$_ss_o"
}

ss_home() {   # the passwd entry's home (same contract as kit-launch.sh kl_home and kit-trust.sh kt_home)
  _sh_u=$(id -un) || return 1
  _sh_h=''
  if command -v getent >/dev/null 2>&1; then
    _sh_h=$(getent passwd "$_sh_u" 2>/dev/null | cut -d: -f6)
  fi
  if [ -z "$_sh_h" ] && command -v dscl >/dev/null 2>&1; then
    _sh_h=$(dscl . -read "/Users/$_sh_u" NFSHomeDirectory 2>/dev/null | tail -n 1 | sed 's/^NFSHomeDirectory:[[:space:]]*//; s/^[[:space:]]*//')
  fi
  if [ -z "$_sh_h" ] && [ -r /etc/passwd ]; then
    _sh_h=$(grep "^$_sh_u:" /etc/passwd | head -n 1 | cut -d: -f6)
  fi
  case $_sh_h in
    /*) ;;
    *) return 1 ;;
  esac
  [ -d "$_sh_h" ] || return 1
  printf '%s\n' "$_sh_h"
}

ss_top() {   # prints the physical top: CLAUDE_PROJECT_DIR, else the nearest ancestor of the working directory with a .git
  _st_d=${CLAUDE_PROJECT_DIR-}
  case $_st_d in
    /?*) ;;
    *) _st_d=$(pwd -P) || return 1 ;;
  esac
  _st_d=$(cd "$_st_d" 2>/dev/null && pwd -P) || return 1
  case ${CLAUDE_PROJECT_DIR-} in
    /?*) printf '%s\n' "$_st_d"; return 0 ;;
  esac
  while [ "$_st_d" != / ]; do
    if [ -e "$_st_d/.git" ]; then
      printf '%s\n' "$_st_d"
      return 0
    fi
    _st_d=$(dirname "$_st_d")
  done
  return 1
}

ss_has_root_arg() {   # rc 0 when any argument is a root flag
  for _sa_w in "$@"; do
    case $_sa_w in
      --data-root|--data-root=*|--code-root|--code-root=*) return 0 ;;
    esac
  done
  return 1
}

# ss_run <home> <top> <exec 1|0> <verb and args...>: the whole shim. With exec 1 it replaces itself with the accepted sparkwright; with 0 (the selftest only) it runs it
# as a child and returns its exit code. The seam is these three arguments.
ss_run() {
  _sr_home=$1; _sr_top=$2; _sr_exec=$3
  shift 3
  if ss_has_root_arg "$@"; then
    ss_refuse 'the roots are set by this shim, not by the caller: drop --data-root and --code-root.'
    return 2
  fi
  _sr_key=$(printf '%s' "$_sr_top" | ss_sha256) || { ss_refuse 'no SHA-256 tool, so the trust directory cannot be named.'; return 2; }
  _sr_tdir=$_sr_home/.sparkwright/trust/$_sr_key
  if [ ! -e "$_sr_tdir/pin" ]; then
    ss_refuse 'this repository has no trust pin. A person runs: sparkwright trust init'
    return 2
  fi
  _sr_acc=$_sr_tdir/accepted
  if [ ! -f "$_sr_acc/scripts/sparkwright" ]; then
    ss_refuse 'the accepted record has no scripts/sparkwright. A person runs: sparkwright trust init'
    return 2
  fi
  if [ "$_sr_exec" = 1 ]; then
    exec /bin/sh "$_sr_acc/scripts/sparkwright" --data-root "$_sr_top" "$@"
  fi
  /bin/sh "$_sr_acc/scripts/sparkwright" --data-root "$_sr_top" "$@"
}

ss_main() {
  _sm_h=$(ss_home) || { ss_refuse 'the passwd home could not be read.'; return 2; }
  _sm_t=$(ss_top) || { ss_refuse 'no repository top could be found from here.'; return 2; }
  ss_run "$_sm_h" "$_sm_t" 1 "$@"
}

# ---------------------------------------------------------------- selftest (no network, no real ~/.sparkwright)
SS_FAILS=0
SS_CELLS=0
ss_ok() {   # <label> <want> <got>
  SS_CELLS=$((SS_CELLS + 1))
  if [ "$2" = "$3" ]; then printf 'PASS %s\n' "$1"; else printf 'FAIL %s (want [%s], got [%s])\n' "$1" "$2" "$3"; SS_FAILS=$((SS_FAILS + 1)); fi
}

ss_fixture() {   # <dir>: a fake home, a fake top, and (when asked) a pin with an accepted record whose sparkwright prints its arguments
  mkdir -p "$1/home/.sparkwright/trust" "$1/top/.git" || return 1
  _sf_top=$(cd "$1/top" && pwd -P) || return 1
  _sf_key=$(printf '%s' "$_sf_top" | ss_sha256) || return 1
  SS_F_TOP=$_sf_top
  SS_F_TDIR=$1/home/.sparkwright/trust/$_sf_key
  return 0
}

ss_selftest() {
  _t_d=$(mktemp -d "${TMPDIR:-/tmp}/ss-selftest.XXXXXX") || { echo 'FAIL: no temporary directory'; return 1; }
  ss_fixture "$_t_d" || { echo 'FAIL: fixture'; return 1; }
  _t_home=$_t_d/home
  # cell 1: no pin
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 start X 2>&1); _t_r=$?
  ss_ok 'no pin refuses with exit 2' 2 "$_t_r"
  case $_t_o in *'no trust pin'*) _t_n=yes ;; *) _t_n=no ;; esac
  ss_ok 'no pin names trust init' yes "$_t_n"
  # cell 3: a pin but no accepted record
  mkdir -p "$SS_F_TDIR" && : > "$SS_F_TDIR/pin"
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 start X 2>&1); _t_r=$?
  ss_ok 'a pin with no accepted record refuses with exit 2' 2 "$_t_r"
  # cell 4: an accepted record: the accepted copy runs with --data-root <top> first
  mkdir -p "$SS_F_TDIR/accepted/scripts"
  printf '%s\n' '#!/bin/sh' 'printf "%s|" "$@"; exit 7' > "$SS_F_TDIR/accepted/scripts/sparkwright"
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 start X 2>&1); _t_r=$?
  ss_ok 'the accepted copy runs and its exit code passes through' 7 "$_t_r"
  ss_ok 'the arguments are --data-root <top> then the verb' "--data-root|$SS_F_TOP|start|X|" "$_t_o"
  # cell 6: a caller-supplied root is refused, before anything runs
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 --data-root /x start 2>&1); _t_r=$?
  ss_ok 'a caller --data-root refuses with exit 2' 2 "$_t_r"
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 start --code-root=/x 2>&1); _t_r=$?
  ss_ok 'a caller --code-root refuses with exit 2' 2 "$_t_r"
  # cell 8: another top has another key, so it has no pin
  mkdir -p "$_t_d/other/.git"
  _t_ot=$(cd "$_t_d/other" && pwd -P)
  _t_o=$(ss_run "$_t_home" "$_t_ot" 0 start X 2>&1); _t_r=$?
  ss_ok 'another top is a different key and refuses' 2 "$_t_r"
  # cell 9: the work tree's own scripts/sparkwright is never run
  mkdir -p "$SS_F_TOP/scripts"
  printf '%s\n' '#!/bin/sh' 'echo WORKTREE; exit 9' > "$SS_F_TOP/scripts/sparkwright"
  _t_o=$(ss_run "$_t_home" "$SS_F_TOP" 0 start X 2>&1); _t_r=$?
  ss_ok 'the work tree copy is never run' 7 "$_t_r"
  # cell 10: the passwd home is what main reads, whatever HOME says (cell: ss_home agrees with id -un's home when one is readable)
  _t_ph=$(ss_home) || _t_ph=''
  _t_oh=$(HOME=/nonexistent-home ss_home) || _t_oh=''
  ss_ok 'the home does not follow the environment HOME' "$_t_ph" "$_t_oh"
  rm -rf "$_t_d"
  if [ "$SS_FAILS" -ne 0 ]; then printf 'FAIL: sparkwright-shim selftest (%s failed of %s)\n' "$SS_FAILS" "$SS_CELLS"; return 1; fi
  printf 'OK: sparkwright-shim selftest (%s cells)\n' "$SS_CELLS"
  return 0
}

case ${0##*/} in
  sparkwright-shim.sh|sparkwright)
    if [ "${0##*/}" = sparkwright-shim.sh ]; then   # the installed name `sparkwright` passes every argument to the accepted copy, --help included
      case ${1-} in
        --selftest) ss_selftest; exit $? ;;
        --help|-h) sed -n '2,12p' "$0" 2>/dev/null; exit 0 ;;
      esac
    fi
    ss_main "$@"
    exit $?
    ;;
esac
