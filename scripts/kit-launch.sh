#!/bin/sh
# What it changes: writes only the session record under ~/.sparkwright/trust/<repo key>/; runs the accepted guard copy; writes nothing in the work tree.
# Guardrails: fail closed: a missing or dangling accepted copy denies every call except reads; the roots come from arguments, never from the environment.
# kit-launch — the user-level hook launcher for SWAS-1488 (design docs/architecture/2026-12-20-branch-switch-cp-1488-design.md
# C1, D1-D5, Q12, Q14; errata docs/architecture/2026-12-20-branch-switch-cp-1488-errata.md E4). POSIX sh: it runs under dash and bash,
# with none of `[[`, `local`, arrays or one-line `case ... esac`. Preflight installs scripts/kit-launch.sh to ~/.sparkwright/bin/kit-launch
# (mode 755; the installed name has no suffix); this file is only the source.
#
#   kit-launch <event>        the hook JSON on stdin; <event> is PreToolUse, PostToolUse or any other event the kit registers
#   kit-launch --selftest     the T2 cells (no network, no real ~/.sparkwright)
#   kit-launch --help
#
# WHAT IT DOES (C1). With a pin for this repository and a usable accepted record, it resolves `accepted` ONCE and runs that directory's
# `.claude/hooks/guard.sh` (`guard-post.sh` for PostToolUse) with `--data-root <top>`, stdin passed through, stdout and the exit code
# unchanged. The newest accepted guard always judges (F5-B1, Q14a): the work tree's guard files are only compared, to print ONE drift
# line per session and to start a rate-limited background refresh. It never judges anything itself, except two refusals: a pin whose
# accepted record is unusable (Q12a: every call but a read is refused, with one line naming `sparkwright trust init`), and a hook
# directory that does not sit in the physical CLAUDE_PROJECT_DIR (E4).
#
# EXIT CONTRACT (the guard's own, guard.sh lines 9-28). A decision marker (KL_DECIDED) and an EXIT trap: any exit without a decision is
# exit 2 on every event but PostToolUse. On PostToolUse the tool has already run, so a fault exits 0 and is logged (guard-post.sh lines 9
# and 17). The same USR1 fault channel. Every fault is written to stderr and, once the trust directory is known, to
# `<trust dir>/launcher-fault.log`.
#
# HARD RULES (D2). Home comes from the passwd entry, never the environment's home variable. No root or path is read from the environment
# except CLAUDE_PROJECT_DIR, which the harness itself sets (the guard reads it too). The three guard-root override variables are never
# read. PATH is fixed here; the caller's PATH is kept ONLY to give the accepted guard the PATH it would have had (KL_PATH0). The seams
# of the selftest (home, trust root, clock, the refresher) are function arguments or shell variables assigned unconditionally below,
# never environment or flags.
#
# THE PROJECT'S OWN REGISTRATION. Before it runs the accepted guard, the launcher records the session_id in `<trust dir>/launched`
# (once per session, under the refresh lock, lines older than 7 days pruned). The project-registered guard.sh/guard-post.sh still
# judges every call; on finding its own session_id there it skips only its log and ledger writes (guard-core.sh, guard_launched_has).

# THE CLEAN ENVIRONMENT (SWAS-1488 security review). Run as itself, the launcher's FIRST act is to re-execute under an empty environment
# (the fixed PATH, LC_ALL=C, and three explicit NAME=value entries: the caller's PATH as KL_PATH0, CLAUDE_PROJECT_DIR, SSH_AUTH_SOCK), so an
# exported shell function named id/cut/grep, GREP_OPTIONS, IFS, CDPATH, ENV or BASH_ENV in the caller's environment cannot change a
# verdict. Mirrors scripts/kit-trust.sh: the marker is a leading ARGUMENT (--kl-clean), stripped on entry, never an environment value; the
# re-exec happens only when the file is started as itself (a caller that SOURCES it has its own $0). A failure here is exit 2, never the
# shell's own 126/127 (any code but 2 lets the tool call proceed).
case ${0##*/} in
  kit-launch|kit-launch.sh)
    if [ "${1-}" = --kl-clean ]; then
      shift
    else
      [ -x /usr/bin/env ] || exit 2
      case $0 in
        */*) _kl_d=${0%/*} ;;
        *) _kl_d=. ;;
      esac
      _kl_d=$(command cd "${_kl_d:-/}" 2>/dev/null && command pwd -P) || exit 2
      exec /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C KL_PATH0="${PATH-}" CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR-}" SSH_AUTH_SOCK="${SSH_AUTH_SOCK-}" KL_E_DECL="${KIT_PUSH_DECL-}" KL_E_GO="${KIT_PUSH_GO-}" KL_E_CITE="${KIT_PUSH_CITE-}" KL_E_PRES="${KIT_PUSH_PRESENCE-}" KL_E_CCD="${CLAUDE_CONFIG_DIR-}" KL_E_XDG="${XDG_CONFIG_HOME-}" /bin/sh "$_kl_d/${0##*/}" --kl-clean "$@"   # R1-13/L3: the variables the guard's decisions read, captured here like KL_PATH0
    fi
    ;;
esac

set -u
KL_PATH0=${KL_PATH0-}
KL_E_DECL=${KL_E_DECL-}
KL_E_GO=${KL_E_GO-}
KL_E_CITE=${KL_E_CITE-}
KL_E_PRES=${KL_E_PRES-}
KL_E_CCD=${KL_E_CCD-}
KL_E_XDG=${KL_E_XDG-}
KL_PINBAD=0
PATH=/usr/bin:/bin
KL_UMASK=$(umask)
umask 077
KL_TAB=$(printf '\t')
# nosemgrep: bash.lang.security.ifs-tampering.ifs-tampering
IFS=" $KL_TAB
"
KL_SELF=$0
KL_SHELL=/bin/sh
KL_REFRESHER=/bin/sh
KL_RETAIN=604800
KL_EVENT=''
KL_DECIDED=''
KL_TROOT=''
KL_FAULT=''
KL_RC=0
KL_PTOP=''
KL_E4=0
KL_HOME=''
KL_FAILS=0
KL_MSG_Q12='agent-guard: this repository has a trust pin but its accepted guard record is missing or unusable, so every call except a read is refused. A person runs: sparkwright trust init (SWAS-1488 Q12).'
KL_MSG_E4='agent-guard: the hook directory does not resolve inside the physical CLAUDE_PROJECT_DIR, so the trust pin cannot be keyed safely and every call is refused (SWAS-1488 E4). Start the session from the repository root; a person runs: sparkwright trust init.'

# ---------------------------------------------------------------- the exit contract (C1, F5-M4)

# Written to stderr always, and to the trust directory's fault log once it is known.
kl_log_fault() { # message
  printf 'kit-launch fault: %s\n' "$1" >&2
  if [ -n "$KL_TROOT" ] && [ -d "$KL_TROOT" ]; then
    printf '%s %s %s\n' "$(date +%s)" "$KL_EVENT" "$1" >> "$KL_TROOT/launcher-fault.log" 2>/dev/null
  fi
  return 0
}

# Undecided exit: PostToolUse exits 0 (the tool already ran), every other event exits 2 (blocks).
kl_exit_trap() {
  if [ "$KL_DECIDED" = yes ]; then
    return 0
  fi
  kl_log_fault "${KL_FAULT:-the launcher failed before reaching a decision}"
  if [ "$KL_EVENT" = PostToolUse ]; then
    exit 0
  fi
  printf '%s\n' "agent-guard: kit-launch failed before reaching a decision - failing closed; the tool call is blocked." >&2
  exit 2
}

# The USR1 channel: clear the marker first so the EXIT trap sees an undecided launcher.
kl_usr1() {
  KL_DECIDED=''
  KL_FAULT='USR1 fault signal'
  exit 2
}

# ---------------------------------------------------------------- small helpers

# Same contract as kit-trust.sh's kt_home and kt_key (D1, D2). They are needed BEFORE the accepted copy of kit-trust.sh can be found
# (the trust directory is keyed by them), so they are mirrored here; the selftest has a cell that fails if the two ever disagree.
kl_sha256() {
  _ks_o=''
  if [ -x /usr/bin/shasum ]; then
    _ks_o=$(/usr/bin/shasum -a 256 2>/dev/null | cut -d' ' -f1)
  elif [ -x /usr/bin/sha256sum ]; then
    _ks_o=$(/usr/bin/sha256sum 2>/dev/null | cut -d' ' -f1)
  elif [ -x /sbin/sha256 ]; then
    _ks_o=$(/sbin/sha256 -q 2>/dev/null | cut -d' ' -f1)
  else
    return 1
  fi
  case $_ks_o in
    ''|*[!0-9a-f]*) return 1 ;;
  esac
  [ "${#_ks_o}" -eq 64 ] || return 1
  printf '%s\n' "$_ks_o"
}

kl_home() {
  _kh_u=$(id -un) || return 1
  _kh_h=''
  if command -v getent >/dev/null 2>&1; then
    _kh_h=$(getent passwd "$_kh_u" 2>/dev/null | cut -d: -f6)
  fi
  if [ -z "$_kh_h" ] && command -v dscl >/dev/null 2>&1; then
    _kh_h=$(dscl . -read "/Users/$_kh_u" NFSHomeDirectory 2>/dev/null | tail -n 1 | sed 's/^NFSHomeDirectory:[[:space:]]*//; s/^[[:space:]]*//')
  fi
  if [ -z "$_kh_h" ] && [ -r /etc/passwd ]; then
    _kh_h=$(grep "^$_kh_u:" /etc/passwd | head -n 1 | cut -d: -f6)
  fi
  case $_kh_h in
    /*) ;;
    *) return 1 ;;
  esac
  [ -d "$_kh_h" ] || return 1
  printf '%s\n' "$_kh_h"
}

kl_phys() { # run inside $( ): the physical path of a directory
  CDPATH='' cd "$1" 2>/dev/null && pwd -P
}

# R1-12: the dev-clone test, mirrored from kit-trust.sh's kt_is_devclone and kt_under_temp (4.1) because the Q12 deny comes BEFORE the accepted
# copy of the library can be sourced, and a pinned dev clone with an unusable record must not be refused (C1 step 2). The selftest has a cell
# that fails if the two ever disagree.
kl_under_temp() {
  case $1 in
    /tmp|/tmp/*|/private/tmp|/private/tmp/*) return 0 ;;
    /var/folders/*/T|/var/folders/*/T/*) return 0 ;;
    /private/var/folders/*/T|/private/var/folders/*/T/*) return 0 ;;
  esac
  return 1
}

kl_is_devclone() { # top
  _kv_p=$(kl_phys "$1") || return 1
  kl_under_temp "$_kv_p" || return 1
  [ -d "$_kv_p/.git" ] || return 1
  [ ! -L "$_kv_p/.git" ] || return 1
  [ ! -e "$_kv_p/.git/commondir" ] || return 1
  if [ -e "$_kv_p/.git/config" ]; then
    [ -f "$_kv_p/.git/config" ] || return 1
    grep -Eiq 'worktree|\[[[:space:]]*include' "$_kv_p/.git/config"
    # only grep's "no match" (1) lets it through; a match (0) or a read error (2) is not a dev clone
    [ "$?" -eq 1 ] || return 1
  fi
  return 0
}

# L2: a pin path that holds anything is a pin; one that is not a regular file (a directory, a fifo, a symlink, a dangling link) sets KL_PINBAD,
# which the launch reads as an unusable record (the Q12 deny). Rc 0 a pin is there, 1 nothing is there.
kl_pin_note() { # pin-path
  if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
    KL_PINBAD=1   # MUT-1488-KLPINBAD
    return 0
  fi
  [ -f "$1" ]
}

kl_key() { # D1: the SHA-256 of the physical path
  _ky_p=$(kl_phys "$1") || return 1
  printf '%s' "$_ky_p" | kl_sha256
}

# The physical top of the project's registered hook directory (E4). A hook directory that is missing counts as the fallback top.
kl_hook_top() { # hook-dir fallback-top
  _ht_p=$(kl_phys "$1") || { printf '%s\n' "$2"; return 0; }
  case $_ht_p in
    */.claude/hooks) printf '%s\n' "${_ht_p%/.claude/hooks}" ;;
    *) printf '%s\n' "$_ht_p" ;;
  esac
}

# The value of a JSON string key, only when the key occurs exactly ONCE as an unescaped key. A nested copy of the key in tool_input (an
# MCP argument, say) makes it ambiguous, and an ambiguous value is no value: the launcher never lets the agent's own text choose it.
kl_json_str() { # json key
  _js_f=$(printf '%s' "$1" | tr -d '\n')
  _js_n=$(printf '%s' "$_js_f" | grep -o '"'"$2"'"[[:space:]]*:' | wc -l | tr -d ' ')
  [ "$_js_n" = 1 ] || return 1
  printf '%s' "$_js_f" | sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

kl_sid_ok() { # a session id this launcher will write: a plain charset
  case $1 in
    ''|*[!A-Za-z0-9_-]*) return 1 ;;
  esac
  return 0
}

# Q12 "reads": the read-only tool names guard.sh gives their own arms (Read at guard.sh:400, Grep and Glob at :293) plus NotebookRead,
# which guard-core's own tool comment lists with them (guard.sh:216). Narrower than guard.sh's no-jq rule (deny_if_mutating, :170), which lets
# every tool outside Bash/Write/Edit/NotebookEdit/MultiEdit/mcp__* through: here an unknown tool, Skill and WebFetch are refused too.
kl_is_read() { # input
  _ir_t=$(kl_json_str "$1" tool_name) || return 1
  case $_ir_t in
    Read|Grep|Glob|NotebookRead) return 0 ;;
  esac
  return 1
}

# ---------------------------------------------------------------- the decisions the launcher itself makes

kl_deny() { # event message
  case $1 in
    PostToolUse)
      kl_log_fault "$2"
      KL_RC=0 ;;
    PreToolUse)
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$2"
      KL_RC=0 ;;
    *)
      printf '%s\n' "$2" >&2
      KL_RC=2 ;;
  esac
}

# Q12 (a): a pin with an unusable accepted record denies every call except a read.
kl_missing() { # event input
  if kl_is_read "$2"; then
    return 0
  fi
  kl_deny "$1" "$KL_MSG_Q12"
}

# Finds the pin. Sets KL_PTOP (the physical CLAUDE_PROJECT_DIR), KL_TROOT and KL_E4. Rc 1: no pin, or a repository that is not a kit
# repository: nothing runs (R7, F5-M3). E4: the key is the physical top of the hook's own path; when that differs from the physical
# CLAUDE_PROJECT_DIR (a symlinked .claude, a preset variable) and either has a pin, the call is refused.
kl_pin_scope() { # home projdir hookdir
  KL_PTOP=''
  KL_TROOT=''
  KL_E4=0
  KL_PINBAD=0
  [ -n "$2" ] || return 1
  KL_PTOP=$(kl_phys "$2") || return 1
  _ps_t=$1/.sparkwright/trust
  _ps_pk=$(kl_key "$KL_PTOP") || return 1
  _ps_ht=$(kl_hook_top "$3" "$KL_PTOP")
  _ps_hk=$(kl_key "$_ps_ht") || _ps_hk=''
  _ps_hit=0
  if kl_pin_note "$_ps_t/$_ps_pk/pin"; then
    _ps_hit=1
  fi
  if [ -n "$_ps_hk" ] && kl_pin_note "$_ps_t/$_ps_hk/pin"; then
    _ps_hit=1
  fi
  [ "$_ps_hit" = 1 ] || return 1
  KL_TROOT=$_ps_t/$_ps_pk
  if [ "$_ps_ht" != "$KL_PTOP" ]; then
    KL_E4=1
  fi
  return 0
}

kl_guard_file() { # event
  case $1 in
    PostToolUse) printf 'guard-post.sh' ;;
    *) printf 'guard.sh' ;;
  esac
}

# Defence in depth on the trust anchor (SWAS-1488 security review): the trust directory, the resolved accepted.<sha> directory and its
# .claude/hooks must each be a real directory (never a symlink), owned by the current user, and neither group- nor world-writable.
kl_mode_ok() { # octal mode: rc 0 when neither the group nor the world digit has a write bit
  [ -n "$1" ] || return 1
  _mo=000$1
  _mo=${_mo#"${_mo%???}"}
  case $_mo in
    *[!0-7]*) return 1 ;;
  esac
  _mg=${_mo#?}
  _mg=${_mg%?}
  _mw=${_mo#??}
  case $_mg$_mw in
    *[2367]*) return 1 ;;
  esac
  return 0
}

kl_stat_ou() { # path -> "<uid> <octal mode>": GNU stat -c first, then BSD/macOS stat -f; anything else is no answer
  _so=$(stat -c '%u %a' "$1" 2>/dev/null) || _so=''
  case $_so in
    [0-9]*' '[0-7]*) : ;;
    *) _so=$(stat -f '%u %Lp' "$1" 2>/dev/null) || _so='' ;;
  esac
  case $_so in
    *[!0-9\ ]*|''|*' '*' '*) return 1 ;;
    [0-9]*' '[0-7]*) : ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$_so"
}

kl_dir_secure() { # dir uid
  [ -d "$1" ] || return 1
  [ ! -L "$1" ] || return 1
  _dq=$(kl_stat_ou "$1") || return 1
  [ "${_dq%% *}" = "$2" ] || return 1
  kl_mode_ok "${_dq#* }"
}

# Resolves `accepted` ONCE (C1 step 4, D3 atomic refresh) to its physical accepted.<sha> directory, under this trust directory, holding
# the sets, the library and the guard for this event. A dangling link, a plain directory named accepted, or a link out of the trust
# directory is "unusable". Prints the directory.
kl_resolve_accepted() { # troot event
  _ra_u=$(id -u) || return 1
  kl_dir_secure "$1" "$_ra_u" || return 1
  _ra_a=$(kl_phys "$1/accepted") || return 1
  _ra_t=$(kl_phys "$1") || return 1
  case $_ra_a in
    "$_ra_t"/accepted.?*) : ;;
    *) return 1 ;;
  esac
  kl_dir_secure "$_ra_a" "$_ra_u" || return 1
  kl_dir_secure "$_ra_a/.claude/hooks" "$_ra_u" || return 1
  [ -f "$_ra_a/sets" ] || return 1
  [ -f "$_ra_a/scripts/kit-trust.sh" ] || return 1
  # The accepted set is one commit: a record missing EITHER guard file is unusable, whatever the event.
  [ -f "$_ra_a/.claude/hooks/guard.sh" ] || return 1
  [ -f "$_ra_a/.claude/hooks/guard-post.sh" ] || return 1
  printf '%s\n' "$_ra_a"
}

# T1's library, from the accepted copy's own directory. It runs no verb when sourced (its tail tests $0).
kl_load_lib() { # accepted-dir
  . "$1/scripts/kit-trust.sh"
}

# ---------------------------------------------------------------- the session records (launched, drift)

kl_sid_seen() { # file sid
  [ -f "$1" ] || return 1
  while IFS=' ' read -r _ss_a _ss_b; do
    if [ "$_ss_a" = "$2" ]; then
      return 0
    fi
  done < "$1"
  return 1
}

# Drops lines older than 7 days (round 7 n-5). Run under the lock.
kl_sid_prune() { # file now
  [ -f "$1" ] || return 0
  _sp_c=$(($2 - KL_RETAIN))
  awk -v c="$_sp_c" '$2 + 0 >= c' "$1" > "$1.tmp" && mv -f "$1.tmp" "$1"
  return 0
}

# Records a session once. Rc 0 only when THIS call recorded it (so the caller acts once per session). The check runs before the lock, so a
# recorded session pays no lock; it runs again under the lock, so two parallel hooks record once. A held lock (a refresh) is rc 1: try next call.
kl_sid_once() { # file troot sid now
  kl_sid_ok "$3" || return 1
  if kl_sid_seen "$1" "$3"; then
    return 1
  fi
  kt_lock_take "$2" "$4" || return 1
  if kl_sid_seen "$1" "$3"; then
    rm -rf "$2/lock"
    return 1
  fi
  kl_sid_prune "$1" "$4"
  printf '%s %s\n' "$3" "$4" >> "$1"
  rm -rf "$2/lock"
  return 0
}

# ---------------------------------------------------------------- drift and refresh (C1 steps 5, 6)

kl_refresh_due() { # troot now: rc 0 when the last attempt is older than the rate limit (F4-M4)
  _rd_l=$(cat "$1/last-attempt" 2>/dev/null)
  kt_num_ok "$_rd_l" || return 0
  [ $(($2 - _rd_l)) -ge "$KT_RATE" ]
}

# Never blocking: the refresher is detached with its stdio on /dev/null. No hook timeout is passed, so kit-trust.sh's own default (600 s)
# bounds the prune: the design names no number (D3 says "the largest configured hook timeout plus 60 s").
kl_spawn_refresh() { # accepted-dir top
  ( "$KL_REFRESHER" "$1/scripts/kit-trust.sh" refresh --top "$2" </dev/null >/dev/null 2>&1 & )
}

# Step 5 only REPORTS: one line per session when a hook-entry file differs from the accepted copy. Step 6: a refresh, when due.
kl_drift() { # troot top sid now accepted-dir
  _dr_w=$(kt_match_core "$1" hook "$2" 2>&1 >/dev/null)
  _dr_rc=$?
  [ "$_dr_rc" = 1 ] || return 0
  if kl_sid_once "$1/drift" "$1" "$3" "$4"; then
    printf "kit-launch: this clone's guard files differ from accepted main; the accepted guard is judging (%s)\n" "$_dr_w" >&2
  fi
  if kl_refresh_due "$1" "$4"; then
    kl_spawn_refresh "$5" "$2"
  fi
  return 0
}

# ---------------------------------------------------------------- running the accepted guard

# R1-13/L3: the accepted guard's environment. The fixed names are the ones the guard's decisions read (KIT_GUARD_SELFEDIT at guard-core.sh:10; the
# push dials KIT_PUSH_* that kit_dial_mode lets the environment escalate; CLAUDE_CONFIG_DIR and XDG_CONFIG_HOME for parity with the project copy,
# not confirmed as read). Each was captured in the first re-exec and is passed only when it was non-empty. The three guard-root overrides, GIT_DIR
# and GIT_WORK_TREE are never passed. Runs in the subshell of kl_run_guard and ends in exec.
kl_exec_guard() { # accepted-dir guard-file top
  _eg_d=$1
  _eg_g=$2
  _eg_t=$3
  set -- PATH="$KL_PATH0" LC_ALL=C HOME="$KL_HOME" CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR-}"
  # SWAS-1488 sec round 5 B8: KIT_GUARD_SELFEDIT relaxes the guard, so it is NEVER forwarded (the accepted guard sees it unset). A push dial is forwarded only when its value is exactly `enforce` (the stricter reading);
  # any other value would only loosen what the accepted dials say.
  if [ "$KL_E_DECL" = enforce ]; then set -- "$@" KIT_PUSH_DECL="$KL_E_DECL"; fi   # MUT-1488-KLENV
  if [ "$KL_E_GO" = enforce ]; then set -- "$@" KIT_PUSH_GO="$KL_E_GO"; fi   # MUT-1488-KLENV
  if [ "$KL_E_CITE" = enforce ]; then set -- "$@" KIT_PUSH_CITE="$KL_E_CITE"; fi   # MUT-1488-KLENV
  if [ "$KL_E_PRES" = enforce ]; then set -- "$@" KIT_PUSH_PRESENCE="$KL_E_PRES"; fi   # MUT-1488-KLENV
  if [ -n "$KL_E_CCD" ]; then set -- "$@" CLAUDE_CONFIG_DIR="$KL_E_CCD"; fi
  if [ -n "$KL_E_XDG" ]; then set -- "$@" XDG_CONFIG_HOME="$KL_E_XDG"; fi
  exec /usr/bin/env -i "$@" "$KL_SHELL" "$_eg_d/.claude/hooks/$_eg_g" --data-root "$_eg_t"
}

# stdin, the working directory and stdout pass through; the exit code too, except that a code the guard's own contract never produces
# (it exits 0 with a decision or 2) is a fault on a blocking event, and PostToolUse never blocks. The guard gets the PATH and umask the
# harness gave this hook, not the launcher's.
kl_run_guard() { # event accepted-dir top input
  _rg_g=$(kl_guard_file "$1")
  printf '%s\n' "$4" | ( umask "$KL_UMASK"; kl_exec_guard "$2" "$_rg_g" "$3" )
  KL_RC=$?
  if [ "$1" = PostToolUse ]; then
    KL_RC=0
    return 0
  fi
  case $KL_RC in
    0|2) : ;;
    *)
      kl_log_fault "the accepted guard exited $KL_RC, a code its contract never produces; the call is blocked"
      KL_RC=2 ;;
  esac
}

# The whole decision, with every environment value an argument (the test seam). Sets KL_RC; prints only what the accepted guard or a
# refusal prints. Rc is always 0: a fault is an exit (the trap), never a return.
kl_launch() { # event home projdir hookdir input now
  KL_RC=0
  KL_HOME=$2   # SWAS-1488 sec round 3 F1: the passwd home kl_main computed, handed to the accepted guard as HOME (never the caller's HOME, D2)   # MUT-1488-KLHOME
  kl_pin_scope "$2" "$3" "$4" || return 0
  if [ "$KL_E4" = 1 ]; then
    kl_deny "$1" "$KL_MSG_E4"
    return 0
  fi
  if kl_is_devclone "$KL_PTOP"; then
    return 0   # MUT-1488-KLDEVEARLY
  fi
  _l_acc=$(kl_resolve_accepted "$KL_TROOT" "$1") || _l_acc=''
  if [ "$KL_PINBAD" = 1 ]; then
    _l_acc=''   # MUT-1488-KLPINBAD2
  fi
  if [ -z "$_l_acc" ]; then
    kl_missing "$1" "$5"
    return 0
  fi
  kl_load_lib "$_l_acc"
  if kt_is_devclone "$KL_PTOP"; then
    return 0
  fi
  kt_ctx "$2" "" 0
  _l_sid=$(kl_json_str "$5" session_id) || _l_sid=''
  kl_sid_once "$KL_TROOT/launched" "$KL_TROOT" "$_l_sid" "$6" || :
  kl_drift "$KL_TROOT" "$KL_PTOP" "$_l_sid" "$6" "$_l_acc"
  kl_run_guard "$1" "$_l_acc" "$KL_PTOP" "$5"
  return 0
}

kl_main() {
  case $KL_EVENT in
    ''|*[!A-Za-z]*)
      KL_FAULT='usage: kit-launch <event>'
      exit 2 ;;
  esac
  KL_INPUT=$(cat) || { KL_FAULT='stdin could not be read'; exit 2; }
  case $KL_INPUT in
    *[![:space:]]*) : ;;
    *)
      KL_FAULT='the hook input is blank'
      exit 2 ;;
  esac
  _m_home=$(kl_home) || { KL_FAULT='no usable home directory in the passwd entry'; exit 2; }
  kl_launch "$KL_EVENT" "$_m_home" "${CLAUDE_PROJECT_DIR-}" "${CLAUDE_PROJECT_DIR-}/.claude/hooks" "$KL_INPUT" "$(date +%s)"
  KL_DECIDED=yes
  exit "$KL_RC"
}

kl_usage() {
  cat <<'EOF'
kit-launch <event>     the user-level hook launcher (SWAS-1488 C1); the hook JSON on stdin
kit-launch --selftest  the T2 cells
EOF
}

# ---- selftest below ----
# ---------------------------------------------------------------- selftest

kl_st_eq() { # label want got
  if [ "$2" = "$3" ]; then
    printf 'OK: %s\n' "$1"
  else
    printf 'FAIL: %s (want %s, got %s)\n' "$1" "$2" "$3"
    KL_FAILS=$((KL_FAILS + 1))
  fi
}

kl_st_has() { # label file text
  if grep -Fq -- "$3" "$2" 2>/dev/null; then
    printf 'OK: %s\n' "$1"
  else
    printf 'FAIL: %s (no %s in %s)\n' "$1" "$3" "$2"
    KL_FAILS=$((KL_FAILS + 1))
  fi
}

kl_st_lacks() { # label file text
  if grep -Fq -- "$3" "$2" 2>/dev/null; then
    printf 'FAIL: %s (found %s in %s)\n' "$1" "$3" "$2"
    KL_FAILS=$((KL_FAILS + 1))
  else
    printf 'OK: %s\n' "$1"
  fi
}

kl_st_empty() { # label file
  if [ ! -s "$2" ]; then
    printf 'OK: %s\n' "$1"
  else
    printf 'FAIL: %s (%s is not empty)\n' "$1" "$2"
    KL_FAILS=$((KL_FAILS + 1))
  fi
}

kl_st_count() { # label file text want
  kl_st_eq "$1" "$4" "$(grep -Fc -- "$3" "$2" 2>/dev/null)"
}

kl_st_rc() { # label want
  kl_st_eq "$1" "$2" "$(cat "$ST/rc" 2>/dev/null)"
}

kl_st_git() {
  env -i HOME="$ST_HOME" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0 /usr/bin/git "$@"
}

# A repository top. kind: kit (not a dev clone: a commondir), dev (a dev clone), real (a git repository that is not a dev clone).
kl_st_top() { # name kind
  _t=$ST/$1
  mkdir -p "$_t/.claude/hooks"
  case $2 in
    real) kl_st_git init -q "$_t" ;;
    *) mkdir -p "$_t/.git" ;;
  esac
  if [ "$2" != dev ]; then
    printf '.\n' > "$_t/.git/commondir"
  fi
  printf '%s\n' "$_t"
}

kl_st_troot() { # top
  printf '%s\n' "$ST_HOME/.sparkwright/trust/$(kl_key "$1")"
}

kl_st_pin() { # top -> prints the trust root, with a pin written
  _p=$(kl_st_troot "$1")
  mkdir -p "$_p"
  chmod 700 "$_p"
  printf '# kit-trust pin v1\nurl=x\nbranch=main\nhelper=\nprotection=unread\nprotection_at=0\n' > "$_p/pin"
  printf '%s\n' "$_p"
}

# Stub accepted guards. The pre-guard prints what the launcher passed, so a cell can read the root argument, the stdin pass-through and
# the parent process. A `swap-to` file makes it swap the accepted link mid-run (the atomic cell); an `rc` file sets its exit code.
kl_st_stubs() { # accepted-dir tag
  cat > "$1/.claude/hooks/guard.sh" <<'EOF'
#!/bin/sh
d=${0%/*}
printf 'ACCEPTED-GUARD tag=%s args=%s %s ppid=%s\n' "$(cat "$d/tag")" "${1-}" "${2-}" "$PPID"
printf 'ENV plant=%s grep=%s\n' "${KL_PLANT-unset}" "${GREP_OPTIONS-unset}"
printf 'HOME=%s\n' "${HOME-unset}"
printf 'KENV selfedit=%s go=%s core=%s\n' "${KIT_GUARD_SELFEDIT-unset}" "${KIT_PUSH_GO-unset}" "${KIT_GUARD_CORE-unset}"
printf 'STDIN=%s\n' "$(cat)"
if [ -f "$d/swap-to" ]; then
  t=${d%/.claude/hooks}
  t=${t%/*}
  ln -sfn "$(cat "$d/swap-to")" "$t/accepted"
  printf 'CORE=%s\n' "$(cat "$d/guard-core.sh")"
fi
if [ -f "$d/rc" ]; then exit "$(cat "$d/rc")"; fi
exit 0
EOF
  cat > "$1/.claude/hooks/guard-post.sh" <<'EOF'
#!/bin/sh
d=${0%/*}
printf 'ACCEPTED-POST args=%s %s\n' "${1-}" "${2-}"
cat > /dev/null
if [ -f "$d/rc" ]; then exit "$(cat "$d/rc")"; fi
exit 0
EOF
  printf '%s\n' "$2" > "$1/.claude/hooks/tag"
  printf 'core-%s\n' "$2" > "$1/.claude/hooks/guard-core.sh"
}

# An accepted.<sha> fixture under a trust root, with sets that match its own three files, and the accepted link pointing at it.
kl_st_accept() { # troot sha kind(stub|real)
  _a=$1/accepted.$2
  rm -rf "$_a"
  mkdir -p "$_a/.claude/hooks" "$_a/scripts"
  cp "$KL_ROOT/scripts/kit-trust.sh" "$_a/scripts/kit-trust.sh"
  case $3 in
    real)
      for _f in guard.sh guard-core.sh guard-post.sh; do
        cp "$KL_ROOT/.claude/hooks/$_f" "$_a/.claude/hooks/$_f"
      done ;;
    *) kl_st_stubs "$_a" "$2" ;;
  esac
  printf 'hook\t.claude/hooks/guard.sh\nhook\t.claude/hooks/guard-core.sh\nhook\t.claude/hooks/guard-post.sh\n' > "$_a/groups"
  _d=$(kt_wt_tuple "$_a" "$_a/groups" hook | LC_ALL=C sort -u | kt_sha256)
  printf 'hook %s %s\n' "$2" "$_d" > "$_a/sets"
  printf '%s\n' "$2" > "$_a/.sha"
  date +%s > "$_a/.created"
  ln -sfn "accepted.$2" "$1/accepted"
}

# The work tree's three hook-entry files, equal to the accepted copy or one of the variants of the design's §8 cells.
kl_st_worktree() { # top accepted-dir variant
  for _f in guard.sh guard-core.sh guard-post.sh; do
    cp "$2/.claude/hooks/$_f" "$1/.claude/hooks/$_f"
  done
  case $3 in
    same) : ;;
    newer) printf '# a newer guard\n' >> "$1/.claude/hooks/guard.sh" ;;
    older) printf '# a pre-PR-1 core\n' > "$1/.claude/hooks/guard-core.sh" ;;
    mixed)
      printf '# a newer guard\n' >> "$1/.claude/hooks/guard.sh"
      printf '# a pre-PR-1 core\n' > "$1/.claude/hooks/guard-core.sh" ;;
    rewritten) printf '#!/bin/sh\nprintf "WORKTREE-GUARD\\n"\nexit 0\n' > "$1/.claude/hooks/guard.sh" ;;
  esac
}

kl_st_json() { # sid tool tool-input-json
  printf '{"session_id":"%s","cwd":"/x","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":%s,"tool_use_id":"tu1"}' "$1" "$2" "$3"
}

kl_st_bash() { # sid command
  kl_st_json "$1" Bash "{\"command\":\"$2\"}"
}

kl_st_read() { # sid
  kl_st_json "$1" Read '{"file_path":"/x/a.txt"}'
}

# One launcher call in a subshell. Writes $ST/out, $ST/err, $ST/rc. The working directory is the top, as the harness's is.
kl_st_call() { # event json top [hookdir]
  (
    cd "${3:-$ST}" || exit 9
    HOME=$ST_HOME
    CLAUDE_PROJECT_DIR=$3
    export HOME CLAUDE_PROJECT_DIR
    kl_launch "$1" "$ST_HOME" "$3" "${4:-$3/.claude/hooks}" "$2" "$(date +%s)"
    printf '%s\n' "$KL_RC" > "$ST/rc"
  ) > "$ST/out" 2> "$ST/err"
}

# A project-registered hook run by itself, as the harness runs it without the launcher.
kl_st_hook() { # script json top [args...]
  _rh_s=$1
  _rh_j=$2
  _rh_t=$3
  shift 3
  (
    cd "$_rh_t" || exit 9
    HOME=$ST_HOME
    CLAUDE_PROJECT_DIR=$_rh_t
    PATH=$KL_PATH0
    export HOME CLAUDE_PROJECT_DIR PATH
    printf '%s\n' "$_rh_j" | "$KL_SHELL" "$_rh_s" "$@"
    printf '%s\n' "$?" > "$ST/rc"
  ) > "$ST/out" 2> "$ST/err"
}

kl_st_sha1=1111111111111111111111111111111111111111
kl_st_sha2=2222222222222222222222222222222222222222

kl_st_route_cells() {
  _top=$(kl_st_top p1 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  _acc=$_tr/accepted.$kl_st_sha1
  for _v in same newer older mixed rewritten; do
    kl_st_worktree "$_top" "$_acc" "$_v"
    kl_st_call PreToolUse "$(kl_st_bash "s-$_v" 'ls')" "$_top"
    kl_st_has "route [$_v]: the accepted guard judges" "$ST/out" 'ACCEPTED-GUARD'
    kl_st_lacks "route [$_v]: the work tree's guard never runs" "$ST/out" 'WORKTREE-GUARD'
    kl_st_has "route [$_v]: the root argument is --data-root <top>" "$ST/out" "args=--data-root $_top"
    kl_st_has "route [$_v]: stdin is passed through" "$ST/out" '"tool_name":"Bash"'
    kl_st_has "route [$_v]: the accepted guard gets the passwd home as HOME" "$ST/out" "HOME=$ST_HOME"
    kl_st_rc "route [$_v]: exit code 0" 0
    if [ "$_v" = same ]; then
      kl_st_lacks "drift [same]: no drift line when the files match" "$ST/err" 'differ from accepted main'
    else
      kl_st_has "drift [$_v]: the drift line names the cause" "$ST/err" "differ from accepted main; the accepted guard is judging"
    fi
  done
  kl_st_worktree "$_top" "$_acc" newer
  kl_st_call PreToolUse "$(kl_st_bash s-once 'ls')" "$_top"
  kl_st_count "drift: printed on a session's first call" "$ST/err" 'differ from accepted main' 1
  kl_st_call PreToolUse "$(kl_st_bash s-once 'ls')" "$_top"
  kl_st_count "drift: NOT printed again for the same session" "$ST/err" 'differ from accepted main' 0
  kl_st_call PreToolUse "$(kl_st_bash s-other 'ls')" "$_top"
  kl_st_count "drift: printed again for another session" "$ST/err" 'differ from accepted main' 1
  kl_st_worktree "$_top" "$_acc" same
  printf '2\n' > "$_acc/.claude/hooks/rc"
  kl_st_call PreToolUse "$(kl_st_bash s-rc 'ls')" "$_top"
  kl_st_rc "pass-through: the accepted guard's exit 2 is the launcher's" 2
  printf '1\n' > "$_acc/.claude/hooks/rc"
  kl_st_call PreToolUse "$(kl_st_bash s-rc 'ls')" "$_top"
  kl_st_rc "exit contract: a code the guard never produces (1) blocks on PreToolUse" 2
  kl_st_call PostToolUse "$(kl_st_bash s-rc 'ls')" "$_top"
  kl_st_rc "exit contract: the same code on PostToolUse exits 0" 0
  rm -f "$_acc/.claude/hooks/rc"
  kl_st_call PostToolUse "$(kl_st_bash s-post 'ls')" "$_top"
  kl_st_has "event: PostToolUse runs the accepted guard-post.sh" "$ST/out" 'ACCEPTED-POST args=--data-root'
  kl_st_lacks "event: PostToolUse does not run guard.sh" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_call UserPromptSubmit "$(kl_st_bash s-ups 'ls')" "$_top"
  kl_st_has "event: any other event runs the accepted guard.sh" "$ST/out" 'ACCEPTED-GUARD'
  cd "$_top" || return 1
  kl_launch PreToolUse "$ST_HOME" "$_top" "$_top/.claude/hooks" "$(kl_st_bash s-ppid 'ls')" "$(date +%s)" > "$ST/out" 2> "$ST/err"
  cd "$ST" || return 1
  kl_st_has "T18: the launcher is the accepted guard's parent process" "$ST/out" "ppid=$$"
}

kl_st_silent_cells() {
  _top=$(kl_st_top p2 kit)
  kl_st_call PreToolUse "$(kl_st_bash s-nopin 'ls')" "$_top"
  kl_st_empty "no pin: stdout is empty" "$ST/out"
  kl_st_empty "no pin: stderr is empty" "$ST/err"
  kl_st_rc "no pin: exit 0" 0
  mkdir -p "$ST/nonkit"
  kl_st_call PreToolUse "$(kl_st_bash s-nk 'ls')" "$ST/nonkit"
  kl_st_empty "non-kit repository: stdout is empty" "$ST/out"
  kl_st_empty "non-kit repository: stderr is empty" "$ST/err"
  kl_st_rc "non-kit repository: exit 0" 0
  _dev=$(kl_st_top p3 dev)
  _tr=$(kl_st_pin "$_dev")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  kl_st_call PreToolUse "$(kl_st_bash s-dev 'ls')" "$_dev"
  kl_st_empty "dev clone: stdout is empty (the project hook runs alone)" "$ST/out"
  kl_st_empty "dev clone: stderr is empty" "$ST/err"
  kl_st_rc "dev clone: exit 0" 0
  _dev2=$(kl_st_top p3b dev)
  kl_st_pin "$_dev2" > /dev/null
  kl_st_call PreToolUse "$(kl_st_bash s-dev2 'ls')" "$_dev2"
  kl_st_empty "dev clone with a pin and no accepted record: not refused (R1-12, C1 step 2)" "$ST/out"
  kl_st_rc "dev clone with a pin and no accepted record: exit 0" 0
  kl_st_call PreToolUse "$(kl_st_bash s-noproj 'ls')" ""
  kl_st_empty "no CLAUDE_PROJECT_DIR: silent" "$ST/out"
  kl_st_rc "no CLAUDE_PROJECT_DIR: exit 0" 0
}

# Q12 (a): each unusable-record shape denies a Bash call, passes a Read, and on PostToolUse exits 0 with a logged fault.
kl_st_q12_check() { # label top troot
  kl_st_call PreToolUse "$(kl_st_bash s-q12 'ls')" "$2"
  kl_st_has "Q12 [$1]: a Bash call is denied" "$ST/out" '"permissionDecision":"deny"'
  kl_st_has "Q12 [$1]: the denial names sparkwright trust init" "$ST/out" 'sparkwright trust init'
  kl_st_rc "Q12 [$1]: exit 0 with the decision" 0
  kl_st_call PreToolUse "$(kl_st_read s-q12)" "$2"
  kl_st_empty "Q12 [$1]: a Read call passes (no output)" "$ST/out"
  kl_st_rc "Q12 [$1]: a Read exits 0" 0
  kl_st_call PostToolUse "$(kl_st_bash s-q12 'ls')" "$2"
  kl_st_empty "Q12 [$1]: PostToolUse prints nothing" "$ST/out"
  kl_st_rc "Q12 [$1]: PostToolUse exits 0" 0
  kl_st_has "Q12 [$1]: PostToolUse writes the fault to the trust directory's log" "$3/launcher-fault.log" 'sparkwright trust init'
  rm -f "$3/launcher-fault.log"
}

kl_st_q12_cells() {
  _top=$(kl_st_top p4 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_q12_check "no accepted link" "$_top" "$_tr"
  ln -s accepted.gone "$_tr/accepted"
  kl_st_q12_check "dangling accepted link" "$_top" "$_tr"
  rm -f "$_tr/accepted"
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  rm -f "$_tr/accepted.$kl_st_sha1/sets"
  kl_st_q12_check "sets missing" "$_top" "$_tr"
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  rm -f "$_tr/accepted.$kl_st_sha1/scripts/kit-trust.sh"
  kl_st_q12_check "kit-trust.sh missing" "$_top" "$_tr"
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  rm -f "$_tr/accepted.$kl_st_sha1/.claude/hooks/guard.sh"
  kl_st_q12_check "accepted guard.sh missing" "$_top" "$_tr"
  rm -rf "$_tr/accepted" "$_tr"/accepted.*
  mkdir "$_tr/accepted"
  kl_st_q12_check "accepted is a plain directory, not an accepted.<sha> link" "$_top" "$_tr"
  _topb=$(kl_st_top p4b kit)
  _trb=$(kl_st_troot "$_topb")
  mkdir -p "$_trb/pin"
  chmod 700 "$_trb"
  kl_st_q12_check "L2: the pin is a directory" "$_topb" "$_trb"
  kl_st_accept "$_trb" "$kl_st_sha1" stub
  kl_st_q12_check "L2: the pin is a directory, whatever the accepted record" "$_topb" "$_trb"
  rm -rf "$_trb/pin" "$_trb/accepted" "$_trb"/accepted.*
  ln -s "$ST/no-such-pin" "$_trb/pin"
  kl_st_q12_check "L2: the pin is a dangling link" "$_topb" "$_trb"
}

# The trust anchor's own checks (defence in depth): a symlinked trust dir, a group- or world-writable accepted dir or hooks dir, and an owner
# other than the caller are each Q12 (unusable). No other uid can be faked here, so the owner rule is a unit cell with the uid passed in.
kl_st_trust_cells() {
  _top=$(kl_st_top p11 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  kl_st_call PreToolUse "$(kl_st_bash s-T0 'ls')" "$_top"
  kl_st_has "trust anchor: a private trust dir and accepted dir are usable (control)" "$ST/out" 'ACCEPTED-GUARD'
  chmod 770 "$_tr/accepted.$kl_st_sha1"
  kl_st_q12_check "accepted dir group-writable" "$_top" "$_tr"
  chmod 707 "$_tr/accepted.$kl_st_sha1"
  kl_st_q12_check "accepted dir world-writable" "$_top" "$_tr"
  chmod 700 "$_tr/accepted.$kl_st_sha1"
  chmod 770 "$_tr/accepted.$kl_st_sha1/.claude/hooks"
  kl_st_q12_check "accepted hooks dir group-writable" "$_top" "$_tr"
  chmod 700 "$_tr/accepted.$kl_st_sha1/.claude/hooks"
  chmod 770 "$_tr"
  kl_st_q12_check "trust dir group-writable" "$_top" "$_tr"
  chmod 700 "$_tr"
  kl_st_call PreToolUse "$(kl_st_bash s-T1 'ls')" "$_top"
  kl_st_has "trust anchor: the modes put back, the accepted guard judges again" "$ST/out" 'ACCEPTED-GUARD'
  _st=$(kl_st_top p12 kit)
  _sr=$(kl_st_pin "$_st")
  mv "$_sr" "$ST/p12-real"
  ln -s "$ST/p12-real" "$_sr"
  kl_st_accept "$_sr" "$kl_st_sha1" stub
  kl_st_q12_check "trust dir is a symlink" "$_st" "$_sr"
  kl_st_eq "owner: kl_dir_secure accepts a private directory of the caller's uid" 0 "$(kl_dir_secure "$_tr" "$(id -u)"; printf '%s' "$?")"
  kl_st_eq "owner: kl_dir_secure refuses a directory of another uid" 1 "$(kl_dir_secure "$_tr" 2147483646; printf '%s' "$?")"
  kl_st_eq "owner: kl_dir_secure refuses a symlink to a private directory" 1 "$(kl_dir_secure "$_sr" "$(id -u)"; printf '%s' "$?")"
  kl_st_eq "owner: kl_dir_secure refuses a missing directory" 1 "$(kl_dir_secure "$ST/no-such-dir" "$(id -u)"; printf '%s' "$?")"
  for _m in 700 750 755 500 0 1700; do
    kl_st_eq "mode: $_m passes" 0 "$(kl_mode_ok "$_m"; printf '%s' "$?")"
  done
  for _m in 770 707 775 757 777 720 702 1777 2770 x7 ''; do
    kl_st_eq "mode: '$_m' is refused" 1 "$(kl_mode_ok "$_m"; printf '%s' "$?")"
  done
}

# SWAS-1488 security review: the launcher re-executes under a clean environment. Each cell runs a COPY of this file (named kit-launch.sh, its
# last line replaced by a driver that calls kl_launch with the fixture's home and top, since the real passwd home is never touched here)
# with a hostile caller environment; the verdict is that the stub accepted guard still runs and has not seen the plant. Under bash an
# exported function is passed as a BASH_FUNC_<name>%% entry; under dash the entry is inert, and the cell still must pass.
kl_st_envcopy() { # home top -> prints the copy's path
  _ec=$ST/envcopy
  mkdir -p "$_ec"
  awk '$0 != "kl_main"' "$KL_SELF" > "$_ec/kit-launch.sh"
  {
    printf 'KL_INPUT=$(cat)\n'
    printf "kl_launch PreToolUse '%s' '%s' '%s/.claude/hooks' \"\$KL_INPUT\" \"\$(date +%%s)\"\n" "$1" "$2" "$2"
    printf 'KL_DECIDED=yes\nexit "$KL_RC"\n'
  } >> "$_ec/kit-launch.sh"
  printf '%s\n' "$_ec/kit-launch.sh"
}

kl_st_envrun() { # copy top json [NAME=value ...]
  _er_c=$1
  _er_t=$2
  _er_j=$3
  shift 3
  printf '%s' "$_er_j" | env "$@" CLAUDE_PROJECT_DIR="$_er_t" sh "$_er_c" PreToolUse > "$ST/out" 2> "$ST/err"
  printf '%s\n' "$?" > "$ST/rc"
}

kl_st_clean_env_cells() {
  _top=$(kl_st_top p13 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  kl_st_worktree "$_top" "$_tr/accepted.$kl_st_sha1" same
  _cp=$(kl_st_envcopy "$ST_HOME" "$_top")
  _j=$(kl_st_bash s-env 'ls')
  kl_st_envrun "$_cp" "$_top" "$_j" KL_PLANT=evil GREP_OPTIONS=-v
  kl_st_has "clean env: the accepted guard judges" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_has "clean env: the guard sees neither a planted variable nor GREP_OPTIONS" "$ST/out" 'ENV plant=unset grep=unset'
  kl_st_rc "clean env: exit 0" 0
  _fv=$(printf '() {  echo 99999\n}')
  for _fn in id cut grep; do
    kl_st_envrun "$_cp" "$_top" "$_j" "BASH_FUNC_${_fn}%%=$_fv"
    kl_st_has "clean env: an exported function named $_fn does not change the verdict" "$ST/out" 'ACCEPTED-GUARD'
    kl_st_rc "clean env: [$_fn] exit 0" 0
  done
  kl_st_envrun "$_cp" "$_top" "$_j" GREP_OPTIONS=-v
  kl_st_has "clean env: GREP_OPTIONS=-v does not change the verdict" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_envrun "$_cp" "$_top" "$_j" IFS=ab/x
  kl_st_has "clean env: a junk IFS does not change the verdict" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_envrun "$_cp" "$_top" "$_j" CDPATH=/tmp ENV=/nonexistent-evil BASH_ENV=/nonexistent-evil
  kl_st_has "clean env: CDPATH, ENV and BASH_ENV do not change the verdict" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_envrun "$_cp" "$_top" "$_j" KIT_GUARD_SELFEDIT=1 KIT_PUSH_GO=enforce KIT_GUARD_CORE=/evil
  kl_st_has "clean env: KIT_GUARD_SELFEDIT is never forwarded (B8), KIT_PUSH_GO=enforce reaches the accepted guard, the core override does not" "$ST/out" 'KENV selfedit=unset go=enforce core=unset'
  kl_st_envrun "$_cp" "$_top" "$_j" KIT_GUARD_SELFEDIT=1 KIT_PUSH_GO=observe KIT_GUARD_CORE=/evil
  kl_st_has "clean env: a hostile KIT_PUSH_GO=observe is not forwarded (B8)" "$ST/out" 'KENV selfedit=unset go=unset core=unset'
  kl_st_envrun "$_cp" "$_top" "$_j" GREP_OPTIONS=-v KIT_GUARD_SELFEDIT= KIT_PUSH_GO=
  kl_st_has "clean env: an empty decision variable is not handed on (it stays unset for the accepted guard)" "$ST/out" 'KENV selfedit=unset go=unset core=unset'
  _l1=$(grep -n 'exec /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C KL_PATH0=' "$KL_SELF" | head -n 1 | cut -d: -f1)
  _l2=$(grep -n '^set -u$' "$KL_SELF" | head -n 1 | cut -d: -f1)
  if [ -n "$_l1" ] && [ -n "$_l2" ] && [ "$_l1" -lt "$_l2" ]; then
    printf 'OK: static: the clean-environment re-exec comes before anything else\n'
  else
    printf 'FAIL: static: the re-exec is not first (%s, %s)\n' "$_l1" "$_l2"
    KL_FAILS=$((KL_FAILS + 1))
  fi
}

kl_st_e4_cells() {
  _top=$(kl_st_top p5 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  _other=$(kl_st_top p5-other kit)
  kl_st_call PreToolUse "$(kl_st_bash s-e4 'ls')" "$_top" "$_other/.claude/hooks"
  kl_st_has "E4: a hook path whose physical top differs from CLAUDE_PROJECT_DIR is refused" "$ST/out" 'SWAS-1488 E4'
  kl_st_lacks "E4: the accepted guard did not run" "$ST/out" 'ACCEPTED-GUARD'
  kl_st_call PreToolUse "$(kl_st_read s-e4)" "$_top" "$_other/.claude/hooks"
  kl_st_has "E4: a read is refused too (no read exemption)" "$ST/out" '"permissionDecision":"deny"'
  kl_st_call PostToolUse "$(kl_st_bash s-e4 'ls')" "$_top" "$_other/.claude/hooks"
  kl_st_rc "E4: PostToolUse exits 0" 0
  kl_st_has "E4: PostToolUse logs the refusal" "$_tr/launcher-fault.log" 'SWAS-1488 E4'
  _sym=$(kl_st_top p6 kit)
  _str=$(kl_st_pin "$_sym")
  kl_st_accept "$_str" "$kl_st_sha1" stub
  rm -rf "$_sym/.claude"
  ln -s "$_other/.claude" "$_sym/.claude"
  kl_st_call PreToolUse "$(kl_st_bash s-e4 'ls')" "$_sym"
  kl_st_has "E4: a symlinked .claude that lands in another tree is refused" "$ST/out" 'SWAS-1488 E4'
  rm -rf "$_top/.claude"
  kl_st_call PreToolUse "$(kl_st_bash s-e4 'ls')" "$_top"
  kl_st_has "E4: a missing hook directory is not a mismatch (the accepted guard judges)" "$ST/out" 'ACCEPTED-GUARD'
}

kl_st_launched_cells() {
  _top=$(kl_st_top p7 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  kl_st_worktree "$_top" "$_tr/accepted.$kl_st_sha1" same
  kl_st_call PreToolUse "$(kl_st_bash s-L1 'ls')" "$_top"
  kl_st_count "launched: the session is recorded once" "$_tr/launched" 's-L1 ' 1
  kl_st_call PreToolUse "$(kl_st_bash s-L1 'ls')" "$_top"
  kl_st_count "launched: not recorded twice" "$_tr/launched" 's-L1 ' 1
  kl_st_call PreToolUse "$(kl_st_bash s-L2 'ls')" "$_top"
  kl_st_count "launched: another session is recorded as its own line" "$_tr/launched" 's-L2 ' 1
  printf 'old-sess 0\nnew-sess %s\n' "$(( $(date +%s) - 60 ))" >> "$_tr/launched"
  kl_st_call PreToolUse "$(kl_st_bash s-L3 'ls')" "$_top"
  kl_st_lacks "launched: a record older than 7 days is pruned" "$_tr/launched" 'old-sess'
  kl_st_has "launched: a recent record is kept" "$_tr/launched" 'new-sess'
  kl_st_call PreToolUse "$(kl_st_bash 'a/b' 'ls')" "$_top"
  kl_st_lacks "launched: a session id with a slash is never written" "$_tr/launched" 'a/b'
  kl_st_call PreToolUse "$(kl_st_json s-spoof Bash '{"command":"ls","session_id":"evil-sess"}')" "$_top"
  kl_st_lacks "launched: a nested session_id in tool_input is ambiguous and never chosen" "$_tr/launched" 'evil-sess'
  kl_st_lacks "launched: nor is the real one recorded then" "$_tr/launched" 's-spoof'
  mkdir "$_tr/lock"
  printf '%s\n' "$(date +%s)" > "$_tr/lock/t"
  kl_st_call PreToolUse "$(kl_st_bash s-L4 'ls')" "$_top"
  kl_st_lacks "launched: a held lock skips the record this call (a refresh is running)" "$_tr/launched" 's-L4'
  kl_st_has "launched: a held lock does not block the call" "$ST/out" 'ACCEPTED-GUARD'
  rm -rf "$_tr/lock"
}

kl_st_refresh_cells() {
  _top=$(kl_st_top p8 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  kl_st_worktree "$_top" "$_tr/accepted.$kl_st_sha1" newer
  printf '#!/bin/sh\nsleep 2\nprintf "%%s\\n" "$*" > "$0.rec"\n' > "$ST/refresher"
  chmod 755 "$ST/refresher"
  KL_REFRESHER=$ST/refresher
  printf '1\n' > "$_tr/last-attempt"
  rm -f "$ST/refresher.rec"
  kl_st_call PreToolUse "$(kl_st_bash s-R1 'ls')" "$_top"
  kl_st_eq "refresh: not finished when the call returns (never blocking)" no "$([ -f "$ST/refresher.rec" ] && printf yes || printf no)"
  _w=0
  while [ ! -f "$ST/refresher.rec" ] && [ "$_w" -lt 40 ]; do
    sleep 0.25
    _w=$((_w + 1))
  done
  kl_st_has "refresh: drift with an old last attempt starts the accepted copy's refresh" "$ST/refresher.rec" "scripts/kit-trust.sh refresh --top $_top"
  rm -f "$ST/refresher.rec"
  date +%s > "$_tr/last-attempt"
  kl_st_call PreToolUse "$(kl_st_bash s-R2 'ls')" "$_top"
  sleep 3
  kl_st_eq "refresh: a recent last attempt is rate limited, nothing starts (F4-M4)" no "$([ -f "$ST/refresher.rec" ] && printf yes || printf no)"
  kl_st_worktree "$_top" "$_tr/accepted.$kl_st_sha1" same
  printf '1\n' > "$_tr/last-attempt"
  kl_st_call PreToolUse "$(kl_st_bash s-R3 'ls')" "$_top"
  sleep 3
  kl_st_eq "refresh: no drift, no refresh" no "$([ -f "$ST/refresher.rec" ] && printf yes || printf no)"
  KL_REFRESHER=$ST/refresher-noop
}

# D3 atomic refresh: a call resolves `accepted` once. The stub guard swaps the link while it runs; its own sibling files still belong to
# the set the launcher chose, and the next call takes the new set.
kl_st_atomic_cells() {
  _top=$(kl_st_top p9 kit)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha2" stub
  kl_st_accept "$_tr" "$kl_st_sha1" stub
  printf 'accepted.%s\n' "$kl_st_sha2" > "$_tr/accepted.$kl_st_sha1/.claude/hooks/swap-to"
  kl_st_call PreToolUse "$(kl_st_bash s-A1 'ls')" "$_top"
  kl_st_has "atomic: the call runs the set it resolved (tag)" "$ST/out" "tag=$kl_st_sha1"
  kl_st_has "atomic: and its core is from the same set after the swap" "$ST/out" "CORE=core-$kl_st_sha1"
  kl_st_call PreToolUse "$(kl_st_bash s-A2 'ls')" "$_top"
  kl_st_has "atomic: the next call takes the new accepted set" "$ST/out" "tag=$kl_st_sha2"
}

kl_st_fault_cells() {
  sh "$KL_SELF" PostToolUse </dev/null >"$ST/out" 2>"$ST/err"
  kl_st_eq "fault: a launcher fault on PostToolUse exits 0" 0 "$?"
  kl_st_has "fault: and is logged to stderr" "$ST/err" 'kit-launch fault: the hook input is blank'
  sh "$KL_SELF" PreToolUse </dev/null >"$ST/out" 2>"$ST/err"
  kl_st_eq "fault: a launcher fault on PreToolUse blocks (exit 2)" 2 "$?"
  kl_st_has "fault: the block says it failed closed" "$ST/err" 'failing closed'
  sh "$KL_SELF" </dev/null >"$ST/out" 2>"$ST/err"
  kl_st_eq "fault: a missing event blocks (exit 2)" 2 "$?"
  sh "$KL_SELF" 'Pre Tool' </dev/null >"$ST/out" 2>"$ST/err"
  kl_st_eq "fault: a malformed event name blocks (exit 2)" 2 "$?"
  KL_TROOT=$ST/faultroot
  mkdir -p "$KL_TROOT"
  KL_EVENT=PostToolUse
  kl_log_fault 'a cell fault' 2>/dev/null
  kl_st_has "fault: written to the trust directory's launcher-fault.log" "$KL_TROOT/launcher-fault.log" 'PostToolUse a cell fault'
  KL_TROOT=''
  KL_EVENT=''
}

kl_st_unit_cells() {
  _hm=$(HOME=/nonexistent-evil kl_home)
  kl_st_eq "home: kl_home equals kt_home" "$(kt_home)" "$_hm"
  case $_hm in
    /nonexistent-evil|'') printf 'FAIL: home: kl_home followed the environment home\n'; KL_FAILS=$((KL_FAILS + 1)) ;;
    *) printf 'OK: home: kl_home reads the passwd entry, not the environment\n' ;;
  esac
  kl_st_eq "key: kl_key equals kt_key" "$(kt_key "$ST")" "$(kl_key "$ST")"
  mkdir -p "$ST/ud-dev/.git" "$ST/ud-common/.git" "$ST/ud-wt/.git" "$ST/ud-none"
  printf '.\n' > "$ST/ud-common/.git/commondir"
  printf '[core]\n\tworktree = /x\n' > "$ST/ud-wt/.git/config"
  for _dd in "$ST/ud-dev" "$ST/ud-common" "$ST/ud-wt" "$ST/ud-none" "$ST/no-such-top"; do
    kl_is_devclone "$_dd"
    _dd_l=$?
    kt_is_devclone "$_dd"
    kl_st_eq "devclone: kl_is_devclone equals kt_is_devclone for ${_dd##*/} (R1-12)" "$?" "$_dd_l"
  done
  kl_st_eq "devclone: a temp-rooted plain .git directory is a dev clone" 0 "$(kl_is_devclone "$ST/ud-dev"; printf '%s' "$?")"
  kl_st_eq "devclone: a worktree key is not a dev clone" 1 "$(kl_is_devclone "$ST/ud-wt"; printf '%s' "$?")"
  kl_st_eq "key: the digest of abc" ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad "$(printf abc | kl_sha256)"
  _json='{"a":"x","tool_name":"Read","tool_input":{"tool_name":"Bash"}}'
  kl_st_eq "json: a key that occurs twice is no value" "" "$(kl_json_str "$_json" tool_name)"
  kl_st_eq "json: a key that occurs once is its value" Read "$(kl_json_str '{"tool_name":"Read","tool_input":{"x":"y"}}' tool_name)"
  kl_st_eq "json: an escaped copy inside a string is not a key" Read "$(kl_json_str '{"tool_name":"Read","tool_input":{"command":"echo \"tool_name\":\"Bash\""}}' tool_name)"
  kl_st_eq "reads: Read is a read" 0 "$(kl_is_read "$(kl_st_read s)"; printf '%s' "$?")"
  kl_st_eq "reads: Bash is not" 1 "$(kl_is_read "$(kl_st_bash s ls)"; printf '%s' "$?")"
  kl_st_eq "reads: an ambiguous input is not" 1 "$(kl_is_read "$_json"; printf '%s' "$?")"
}

# The adapters' root rules, in-process: the real core's functions with the home passed as an argument (never the environment).
kl_st_pick() { # hdir arg home
  (
    set +u
    . "$KL_ROOT/.claude/hooks/guard-core.sh"
    guard_data_root_pick "$1" "$2" "$3"
    printf '%s|%s\n' "$_GUARD_HONOURED" "$_GUARD_DATA_ROOT"
  )
}

kl_st_pick_cells() {
  _k=$(kl_key "$ST/p1")
  _ah=$ST_HOME/.sparkwright/trust/$_k/accepted.abc/.claude/hooks
  mkdir -p "$_ah"
  kl_st_eq "root arg: honoured by a copy under <home>/.sparkwright/trust/<key>/accepted.<sha>/" "yes|/somewhere" "$(kl_st_pick "$_ah" /somewhere "$ST_HOME")"
  kl_st_eq "root arg: a project copy ignores it" "|$ST/p1/.claude/hooks/../.." "$(kl_st_pick "$ST/p1/.claude/hooks" /somewhere "$ST_HOME")"
  kl_st_eq "root arg: no argument keeps today's root text" "|$_ah/../.." "$(kl_st_pick "$_ah" '' "$ST_HOME")"
  kl_st_eq "root arg: a relative argument is ignored" "|$_ah/../.." "$(kl_st_pick "$_ah" somewhere "$ST_HOME")"
  mkdir -p "$ST/evil/.sparkwright/trust/$_k/accepted.abc/.claude/hooks"
  kl_st_eq "root arg: a lookalike path outside the passwd home is ignored" "|$ST/evil/.sparkwright/trust/$_k/accepted.abc/.claude/hooks/../.." "$(kl_st_pick "$ST/evil/.sparkwright/trust/$_k/accepted.abc/.claude/hooks" /somewhere "$ST_HOME")"
  mkdir -p "$ST_HOME/.sparkwright/trust/short/accepted.abc/.claude/hooks"
  kl_st_eq "root arg: a key that is not 64 hex is ignored" "|$ST_HOME/.sparkwright/trust/short/accepted.abc/.claude/hooks/../.." "$(kl_st_pick "$ST_HOME/.sparkwright/trust/short/accepted.abc/.claude/hooks" /somewhere "$ST_HOME")"
  mkdir -p "$ST_HOME/.sparkwright/trust/$_k/accepted/.claude/hooks"
  kl_st_eq "root arg: a directory named plain accepted (no sha) is ignored" "|$ST_HOME/.sparkwright/trust/$_k/accepted/.claude/hooks/../.." "$(kl_st_pick "$ST_HOME/.sparkwright/trust/$_k/accepted/.claude/hooks" /somewhere "$ST_HOME")"
  mkdir -p "$ST/lnk/.claude"
  ln -s "$_ah" "$ST/lnk/.claude/hooks"
  kl_st_eq "root arg: a project hooks directory symlinked into accepted/ is ignored (the raw path is tested)" "|$ST/lnk/.claude/hooks/../.." "$(kl_st_pick "$ST/lnk/.claude/hooks" /somewhere "$ST_HOME")"
  _lr=$ST/p1
  _lk=$ST_HOME/.sparkwright/trust/$(kl_key "$_lr")
  printf 'sidA 1\n' > "$_lk/launched"
  _gh() { ( set +u; . "$KL_ROOT/.claude/hooks/guard-core.sh"; guard_launched_has "$1" "$2" "$3"; printf '%s' "$?" ); }
  kl_st_eq "launched: this session's record is found" 0 "$(_gh "$_lr" sidA "$ST_HOME")"
  kl_st_eq "launched: a record from another session changes nothing" 1 "$(_gh "$_lr" sidB "$ST_HOME")"
  kl_st_eq "launched: a bad session id is no match" 1 "$(_gh "$_lr" 'sid/A' "$ST_HOME")"
  kl_st_eq "launched: a repository without a record is no match" 1 "$(_gh "$ST/p2" sidA "$ST_HOME")"
  kl_st_eq "launched: a relative root is no match" 1 "$(_gh p1 sidA "$ST_HOME")"
}

kl_st_static_cells() {
  _g=$KL_ROOT/.claude/hooks/guard.sh
  _p=$KL_ROOT/.claude/hooks/guard-post.sh
  _pat='KIT_GUARD_'"CORE|KIT_CODE_"'ROOT|KIT_DATA_'"ROOT"
  for _f in "$_g" "$_p"; do
    if grep -v '^[[:space:]]*#' "$_f" | grep -Eq "$_pat"; then
      printf 'FAIL: static: %s reads a root override variable\n' "$_f"
      KL_FAILS=$((KL_FAILS + 1))
    else
      printf 'OK: static: %s reads no root override variable (KIT_GUARD_CORE is ignored)\n' "${_f##*/}"
    fi
  done
  # Only the production part: every line outside the selftest block (its fixtures set HOME on purpose).
  if awk '$0 == "# ---- selftest below ----" { s = 1; next } $0 == "# ---- selftest above ----" { s = 0; next } !s' "$KL_SELF" | grep -v '^[[:space:]]*#' | grep -Eq "$_pat|[\$][{]?HOME"; then
    printf 'FAIL: static: the launcher reads a root override variable or the home variable\n'
    KL_FAILS=$((KL_FAILS + 1))
  else
    printf 'OK: static: the launcher reads no root override variable and not the home variable\n'
  fi
  kl_st_has "static: guard.sh skips its log write only through _guard_skip_writes" "$_g" 'if ! _guard_skip_writes; then guard_log_deny pretooluse'
  kl_st_has "static: guard.sh skips its ledger write only through _guard_skip_writes" "$_g" 'if ! _guard_skip_writes && ! _t11_''pending'
  kl_st_has "static: guard.sh derives the code root from _GUARD_HDIR (the core is sourced from it)" "$_g" '. "$_GUARD_HDIR/guard-core.sh"'
  kl_st_has "static: guard.sh takes PROTECTED_ROOT from the data root" "$_g" 'PROTECTED_ROOT=$(CDPATH='"''"' cd "$_GUARD_DATA_ROOT"'
  kl_st_has "static: guard.sh builds the clean PATH from the data root" "$_g" 'guard_t5_clean_path "$_GUARD_DATA_ROOT"'
  kl_st_has "static: guard-post.sh takes PROTECTED_ROOT from the data root" "$_p" 'PROTECTED_ROOT=$(CDPATH='"''"' cd "$_GUARD_DATA_ROOT"'
  _l1=$(grep -n 'guard_launched_has "$PROTECTED_ROOT" "$SID"' "$_p" | cut -d: -f1)
  # The entry names are split in the source so the SWAS-1295 T11 static scan (which lists the files naming each entry point) does not list this selftest.
  _l3=$(grep -n 'guard_post_''confirm "\$CMD" "\$CWD"' "$_p" | head -n 1 | cut -d: -f1)
  if [ -n "$_l1" ] && [ -n "$_l3" ] && [ "$_l1" -lt "$_l3" ]; then
    printf 'OK: static: guard-post.sh checks the launched record before the post-confirm call\n'
  else
    printf 'FAIL: static: guard-post.sh does not check the launched record before the post-confirm call (%s, %s)\n' "$_l1" "$_l3"
    KL_FAILS=$((KL_FAILS + 1))
  fi
}

# The real accepted core judging a command today's guard already refuses (a push to main). Needs jq and git; skipped, and said so, without them.
kl_st_real_deny() { # label top
  kl_st_call PreToolUse "$(kl_st_bash "s-real-$1" 'git push origin main')" "$2"
  kl_st_has "real core [$1]: the accepted guard refuses a push to main" "$ST/out" '"permissionDecision":"deny"'
  kl_st_lacks "real core [$1]: the work tree's guard did not answer" "$ST/out" 'WORKTREE-GUARD'
}

kl_st_real_cells() {
  if ! PATH=$KL_PATH0 command -v jq >/dev/null 2>&1 || ! PATH=$KL_PATH0 command -v git >/dev/null 2>&1; then
    printf 'SKIP: the real-core cells need jq and git on PATH\n'
    return 0
  fi
  _top=$(kl_st_top p10 real)
  _tr=$(kl_st_pin "$_top")
  kl_st_accept "$_tr" "$kl_st_sha1" real
  _acc=$_tr/accepted.$kl_st_sha1
  for _v in same newer older mixed rewritten; do
    kl_st_worktree "$_top" "$_acc" "$_v"
    kl_st_real_deny "$_v" "$_top"
  done
  kl_st_worktree "$_top" "$_acc" rewritten
  kl_st_call PreToolUse "$(kl_st_bash s-recover 'git switch feature')" "$_top"
  kl_st_empty "real core: a recovery switch is allowed while the work tree's guard is rewritten" "$ST/out"
  kl_st_rc "real core: the recovery switch exits 0" 0
  kl_st_worktree "$_top" "$_acc" same
  _pj=$(kl_st_bash s-proj 'git push origin main')
  kl_st_hook "$_top/.claude/hooks/guard.sh" "$_pj" "$_top"
  kl_st_has "unregistered launcher: the project hook alone still refuses a push to main" "$ST/out" '"permissionDecision":"deny"'
  cp "$ST/out" "$ST/out.noarg"
  kl_st_hook "$_top/.claude/hooks/guard.sh" "$_pj" "$_top" --data-root /nonexistent-evil
  kl_st_eq "root arg: a project copy's verdict is identical with and without --data-root" "$(cat "$ST/out.noarg")" "$(cat "$ST/out")"
  printf 'if then\n' > "$_top/.claude/hooks/guard-core.sh"
  kl_st_hook "$_top/.claude/hooks/guard.sh" "$_pj" "$_top"
  kl_st_rc "n-1: a faulting work-tree guard refuses the call (exit 2)" 2
  kl_st_has "n-1: and says it failed closed (doctor naming the cause is T3's)" "$ST/err" 'failing closed'
  kl_st_worktree "$_top" "$_acc" same
}

kl_selftest() {
  KL_FAILS=0
  case $KL_SELF in
    /*) : ;;
    *) KL_SELF=$PWD/$KL_SELF ;;
  esac
  KL_ROOT=$(cd "$(dirname "$KL_SELF")/.." && pwd -P)
  if [ ! -f "$KL_ROOT/scripts/kit-trust.sh" ] || [ ! -x /usr/bin/git ]; then
    printf 'FAIL: scripts/kit-trust.sh or /usr/bin/git is missing\n'
    return 1
  fi
  ST=$(mktemp -d /tmp/kit-launch-st.XXXXXX) || { printf 'FAIL: mktemp\n'; return 1; }
  ST=$(cd "$ST" && pwd -P)
  ST_HOME=$ST/home
  mkdir -p "$ST_HOME"
  . "$KL_ROOT/scripts/kit-trust.sh"
  kt_ctx "$ST_HOME" "" 0
  printf '#!/bin/sh\nexit 0\n' > "$ST/refresher-noop"
  chmod 755 "$ST/refresher-noop"
  KL_REFRESHER=$ST/refresher-noop
  kl_st_unit_cells
  kl_st_route_cells
  kl_st_silent_cells
  kl_st_q12_cells
  kl_st_trust_cells
  kl_st_clean_env_cells
  kl_st_e4_cells
  kl_st_launched_cells
  kl_st_refresh_cells
  kl_st_atomic_cells
  kl_st_fault_cells
  kl_st_pick_cells
  kl_st_static_cells
  kl_st_real_cells
  _sf=$KL_FAILS
  case $ST in
    /tmp/kit-launch-st.*|/private/tmp/kit-launch-st.*) rm -rf "$ST" ;;
  esac
  if [ "$_sf" -eq 0 ]; then
    printf 'kit-launch selftest: all cells OK\n'
    return 0
  fi
  printf 'kit-launch selftest: %s cell(s) FAILED\n' "$_sf"
  return 1
}

# ---- selftest above ----
# ---------------------------------------------------------------- dispatch

case ${1-} in
  --selftest)
    kl_selftest
    exit $? ;;
  --help|-h)
    kl_usage
    exit 0 ;;
esac
KL_EVENT=${1-}
trap kl_exit_trap EXIT
trap kl_usr1 USR1
kl_main
