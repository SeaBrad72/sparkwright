#!/bin/sh
# contrib-inbox-wake.sh — the SessionStart wrapper P5 registers: runs `sparkwright contrib inbox --all` once at session start, under a 10 s watchdog, and ALWAYS exits 0 (SWAS-1335, Gap 4, plan docs/plans/2026-12-17-contributor-mode-gap4-1335-plan.md task A6, D7, D8, cells WK-1..WK-6; design §1.5).
#
# Usage:
#   sh scripts/contrib-inbox-wake.sh                 the SessionStart step: reads and ignores stdin; prints the inbox output, then `inbox rc <N>`; exit 0 always
#   sh scripts/contrib-inbox-wake.sh --selftest      run the cells; one PASS or FAIL or SKIP line per cell; exit 0 when none fails, 1 when any fails
#   sh scripts/contrib-inbox-wake.sh --help
#   Any other argument prints one usage line and exits 0 (the wrapper takes no argument).
#
# What it changes: nothing of its own. Per start it makes a scratch dir under TMPDIR (removed on exit) for the inbox's captured output and runs `sh scripts/sparkwright contrib inbox --all --deadline <now+10>`, whose router arm (sw_route_a_enter) hardens the git environment and whose only writes are its own fetch refs and seen-state. A router refusal (for example an inherited GIT_CONFIG_COUNT) prints its line and `inbox rc 1`; the wrapper still exits 0. A run the watchdog kills writes no seen-state (the inbox writes none within one second of the deadline). `--selftest` writes only inside its own mktemp dir (removed on exit) and kills the background sleeps it started.
# Guardrails: PATH is filtered once at entry (_wk_pathkeep, builtins only) to its absolute entries, so a relative or empty entry cannot run a file of the team clone as a command; the wrapper's own sh and env are absolute (/bin/sh, /usr/bin/env). G30 (the launch check) runs on EVERY start before any git call, as `sh <scripts dir>/kit-guard cmd 'git status'` with the working directory set to CLAUDE_PROJECT_DIR (the whole guard is asked, so any deny of `git status` also skips the inbox, the safe direction). rc 0 passes; ANY other rc (1 deny, 2, a crash, a missing or unreadable kit-guard) is a deny: kit-guard's stderr is printed as the message (one fixed line when it is empty), the inbox is skipped and the wrapper exits 0. A denied `cmd` makes kit-guard append one line to .kit-run/guard-denials.ndjson in the project dir (its own log). No seam is read from the environment (file-scope assignments and functions, redefined only inside --selftest; cell SM-1 proves an environment value has no effect). The watchdog kills the inbox's whole process tree, so no stray process outlives the budget. The wrapper reads CLAUDE_PROJECT_DIR as its one input and takes no secret. It assigns only WK_*, _wk_* and _wt_* names, none of the _rr_*, _cr_*, CR_*, _ce_* or _vb_* names of contrib-ready.sh and contrib-evidence.sh (D7).
#
# POSIX sh, dash-clean, no `local`. No `set -e` or `set -u` at file scope: the cells call functions and read their rc.

# ---- seams (file-scope assignments; never ${X:-...} from the environment) ----
WK_BUDGET=10                  # the watchdog budget, seconds; the inbox's --deadline is now + this
WK_INBOX_FN=_wk_inbox         # called as `$WK_INBOX_FN <deadline epoch>` from the project toplevel; its stdout+stderr are captured
WK_G30_FN=_wk_g30             # called as `$WK_G30_FN <project dir>`; rc 0 pass; non-zero fail, its stdout+stderr are the message
WK_TOP_FN=_wk_top             # called as `$WK_TOP_FN <project dir>`; prints the git toplevel, rc 0 (the wrapper's only git call)
WK_NOW_FN=_wk_now             # the clock, epoch seconds
WK_WORK=''                    # when non-empty, the (existing) dir for the captured output; else a mktemp dir that is removed (the cells set it)
WK_SCRIPTS=''                 # this file's directory, set by _wk_main
WK_SELF=''                    # this file's absolute path, set by _wk_main (the selftest's child run uses it)

_wk_usage1='usage: contrib-inbox-wake.sh (no argument; the SessionStart step reads CLAUDE_PROJECT_DIR; --selftest runs the cells)'

# ---- PATH filter ----
# _wk_pathkeep: keep only the absolute entries of PATH (drop empty and relative ones, which would resolve a command in the team clone the wrapper works in), then export it.
# Builtins only (parameter expansion and case on a quoted-by-position word: no external command, no globbing). No absolute entry left: /usr/bin:/bin. Run once at the wrapper's entry, before any child and any cd.
_wk_pathkeep() {
  _wk_pk_in=$PATH:
  _wk_pk_out=''
  while [ -n "$_wk_pk_in" ]; do
    _wk_pk_e=${_wk_pk_in%%:*}
    _wk_pk_in=${_wk_pk_in#*:}
    case $_wk_pk_e in /*) _wk_pk_out=${_wk_pk_out:+$_wk_pk_out:}$_wk_pk_e ;; esac   # MUT-WK-PATHKEEP (the case made to keep every entry: relative and empty ones are re-admitted)
  done
  PATH=${_wk_pk_out:-/usr/bin:/bin}
  export PATH
}

# ---- production seams ----
_wk_now() { date -u +%s; }

# _wk_top <dir>: the git toplevel of <dir>. The wrapper's only git call, so G30 runs before it. It runs under the same scrubbed environment as _wk_g30 (env -i; only PATH, HOME and TMPDIR pass),
# so an inherited GIT_DIR, GIT_WORK_TREE or GIT_CONFIG_* cannot steer it.
_wk_top() { /usr/bin/env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" git -C "$1" rev-parse --show-toplevel; }   # MUT-WK-TOPENV (the env -i dropped)

# _wk_g30 <dir>: the launch check. Runs `kit-guard cmd 'git status'` from <dir>, in a subshell; kit-guard's stderr is the message.
# rc 0 passes. Anything else (rc 1 deny, rc 2, a crash, kit-guard missing or unreadable, <dir> not enterable, <dir> empty) is a deny: the message on stdout, rc 1.
# No git call is made here (G30 runs before the wrapper's first git call).
_wk_g30() {
  if [ -z "$1" ]; then
    printf '%s\n' 'G30: CLAUDE_PROJECT_DIR is not set; inbox skipped.'
    return 1
  fi
  # The guard is asked from a clean environment (env -i; only PATH, HOME and TMPDIR pass), so no inherited variable can relax it: kit-guard and guard-core.sh read many KIT_*
  # names (KIT_GUARD_CORE, KIT_GUARD_SELFEDIT, KIT_ROSTER_CONF, the *_FRONT_DOOR ones and more) and a -u list would drift. A clean environment can only make the guard
  # stricter, which skips the inbox: the safe direction.
  _wk_ge=$( ( CDPATH='' cd -- "$1" && /usr/bin/env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" /bin/sh "$WK_SCRIPTS/kit-guard" cmd 'git status' > /dev/null ) 2>&1 )
  _wk_gc=$?
  [ "$_wk_gc" -ne 0 ] || return 0
  printf '%s\n' "${_wk_ge:-G30: the guard denied this session start (rc $_wk_gc, no reason given); inbox skipped.}"
  return 1
}

# _wk_inbox <deadline>: the inbox through the router, run from the toplevel (the caller has already changed into it). The router's arm (sw_route_a_enter) hardens the git environment
# and refuses an inherited GIT_CONFIG_COUNT; its refusal line and rc come back through the capture. --deadline is wrapper-only.
_wk_inbox() { /bin/sh "$WK_SCRIPTS/sparkwright" contrib inbox --all --deadline "$1"; }   # MUT-WK-ROUTERBYPASS (contrib-inbox.sh run directly: no hardening)

# ---- process-tree kill (the watchdog kills the child AND every descendant) ----
# _wk_children <pid>: the direct children of <pid>, one per line
_wk_children() {
  pgrep -P "$1" 2> /dev/null || ps -A -o pid= -o ppid= 2> /dev/null | awk -v p="$1" '$2 == p { print $1 }'
}

# _wk_kill_tree <pid>: stop <pid> first (so it cannot start another child), then its descendants, then <pid>
_wk_kill_tree() {
  [ -n "$1" ] || return 0
  kill -STOP "$1" 2> /dev/null || :   # MUT-WK-NOSTOP (the parent left running: it can fork the next call before it is killed)
  for _wk_k in $(_wk_children "$1"); do
    _wk_kill_tree "$_wk_k"            # MUT-WK-NOTREE (no recursion: the inbox's own child survives the budget)
  done
  kill -KILL "$1" 2> /dev/null || :
  return 0
}

# ---- stdin: read and ignore it without ever blocking on it ----
_wk_dp=''
_wk_drain_start() {
  _wk_dp=''
  [ -t 0 ] && return 0
  cat <&0 > /dev/null 2>&1 &
  _wk_dp=$!
}
_wk_drain_stop() {
  [ -z "$_wk_dp" ] || { kill "$_wk_dp" 2> /dev/null || :; wait "$_wk_dp" 2> /dev/null || :; }
  _wk_dp=''
  return 0
}

# _wk_run_inbox <toplevel> <outfile>: run the inbox seam under the watchdog. Sets _wk_rc (the child's status) and _wk_to (1 when the watchdog killed it).
# The watchdog's own sleep pid is written to <outfile>.dog (the cells read it). The child's stdout and stderr are captured in <outfile>.
_wk_run_inbox() {
  _wk_dl=$(( $("$WK_NOW_FN") + WK_BUDGET ))
  rm -f "$2.timeout" "$2.dog"
  ( cd "$1" 2> /dev/null || exit 2; "$WK_INBOX_FN" "$_wk_dl" ) < /dev/null > "$2" 2>&1 &
  _wk_child=$!
  (
    sleep "$WK_BUDGET" &
    _wk_sp=$!
    printf '%s\n' "$_wk_sp" > "$2.dog"
    wait "$_wk_sp"
    : > "$2.timeout"
    _wk_kill_tree "$_wk_child"        # MUT-WK-NOKILL (the watchdog only prints: the stalled inbox keeps running)
  ) < /dev/null > /dev/null 2>&1 &
  _wk_dog=$!
  wait "$_wk_child" 2> /dev/null
  _wk_rc=$?
  _wk_kill_tree "$_wk_dog"            # MUT-WK-DOGSTRAY (the watchdog left running: a stray sleep outlives the run)
  wait "$_wk_dog" 2> /dev/null || :
  _wk_to=0
  if [ -e "$2.timeout" ] && { [ "$_wk_rc" = 137 ] || [ "$_wk_rc" = 143 ]; }; then _wk_to=1; fi
  return 0
}

# _wk_report <outfile>: the captured output, then `inbox rc <N>`; on a timeout `inbox rc 124` and the unavailable line
_wk_report() {
  if [ -s "$1" ]; then
    cat "$1"
    [ -z "$(tail -c 1 "$1")" ] || printf '\n'
  fi
  if [ "$_wk_to" = 1 ]; then
    printf 'inbox rc 124\ninbox unavailable; run it again\n'
    return 0
  fi
  printf 'inbox rc %s\n' "$_wk_rc"
}

# _wk_wake_body: G30, then the toplevel, then the inbox. Prints; never fails.
_wk_wake_body() {
  _wk_gm=$("$WK_G30_FN" "${CLAUDE_PROJECT_DIR:-}" 2>&1)   # MUT-WK-NOG30 (this call removed: WK-3, WK-4 red)
  _wk_gr=$?
  if [ "$_wk_gr" -ne 0 ]; then
    printf '%s\n' "${_wk_gm:-G30 refused this session; inbox skipped}"
    return 0
  fi
  if [ -z "${CLAUDE_PROJECT_DIR:-}" ]; then
    printf '%s\n' 'inbox skipped: CLAUDE_PROJECT_DIR is not set'
    return 0
  fi
  _wk_tl=$("$WK_TOP_FN" "$CLAUDE_PROJECT_DIR" 2> /dev/null)
  if [ "$?" -ne 0 ] || [ -z "$_wk_tl" ]; then
    printf '%s\n' 'inbox skipped: CLAUDE_PROJECT_DIR is not a git work tree'
    return 0
  fi
  _wk_work_run "$_wk_tl"
}

# _wk_work_run <toplevel>: pick the output dir, run, report, clean up
_wk_work_run() {
  _wk_own=0
  _wk_wd=$WK_WORK
  if [ -z "$_wk_wd" ]; then
    _wk_wd=$(mktemp -d "${TMPDIR:-/tmp}/contrib-wake.XXXXXX") || { printf '%s\n' 'inbox skipped: no temp dir'; return 0; }
    _wk_own=1
  fi
  _wk_run_inbox "$1" "$_wk_wd/out"
  _wk_report "$_wk_wd/out"
  [ "$_wk_own" = 0 ] || rm -rf "$_wk_wd"
  return 0
}

# contrib_wake_run [args]: the wrapper. Always rc 0.
contrib_wake_run() {
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$_wk_usage1"
    return 0
  fi
  _wk_pathkeep
  _wk_drain_start
  _wk_wake_body
  _wk_drain_stop
  return 0
}

usage() {
  cat <<'EOF'
usage:
  sh scripts/contrib-inbox-wake.sh               SessionStart step: prints the inbox output and `inbox rc <N>`; always exits 0
  sh scripts/contrib-inbox-wake.sh --selftest
  sh scripts/contrib-inbox-wake.sh --help
EOF
}

# ======================================================================================================================
# SELFTEST. Each cell prints `PASS: <label>` or `FAIL: <label> (<first reason>)` or `SKIP: <label> (<reason>)`. A cell's KILLS comment names the hand mutant of the code it must red.
# The seams are redefined in process by selftest(); the cells never touch the network or a real git repo except WK-1h and WK-1j (a fixture repo in the cell dir).
# ======================================================================================================================
_wt_n=0
_wt_red=0
_wt_why=''
_wt_skipmsg=''
_wt_skipped=0
_wt_bg=''
_wt_tmp=''
_wt_d=''

_wt_bad() { [ -n "$_wt_why" ] || _wt_why=$1; }
_wt_need() {   # <fn>: the function is defined, else the cell is red for that reason
  command -v "$1" > /dev/null 2>&1 && return 0
  _wt_bad "$1 is not defined (rc 127: missing function)"
  return 1
}
_wt_cell() {   # <label> <function> [args]
  _wt_label=$1; shift
  _wt_why=''
  _wt_skipmsg=''
  "$@"
  if [ -z "$_wt_why" ] && [ -n "$_wt_skipmsg" ]; then
    # a skip is counted apart, never as a pass
    printf 'SKIP: %s (%s)\n' "$_wt_label" "$_wt_skipmsg"
    _wt_skipped=$((_wt_skipped + 1))
    return 0
  fi
  _wt_n=$((_wt_n + 1))
  if [ -z "$_wt_why" ]; then
    printf 'PASS: %s\n' "$_wt_label"
  else
    printf 'FAIL: %s (%s)\n' "$_wt_label" "$_wt_why"
    _wt_red=$((_wt_red + 1))
  fi
}
_wt_dir() { _wt_d="$_wt_tmp/c$_wt_n"; rm -rf "$_wt_d"; mkdir -p "$_wt_d"; }

_wt_clean() {
  for _wt_p in $_wt_bg; do kill -KILL "$_wt_p" 2> /dev/null || :; done
  [ -z "$_wt_tmp" ] || rm -rf "$_wt_tmp"
}

# a pid is alive when kill -0 answers and it is not a zombie
_wt_alive() {
  kill -0 "$1" 2> /dev/null || return 1
  case $(ps -o stat= -p "$1" 2> /dev/null) in Z*) return 1 ;; esac
  return 0
}
_wt_gone() {   # <pid>: rc 0 when it is gone within about 3 s
  _wt_i=0
  while _wt_alive "$1"; do
    _wt_i=$((_wt_i + 1))
    [ "$_wt_i" -le 30 ] || return 1
    sleep 0.1
  done
  return 0
}

# ---- the stubs. The per-cell knobs: _wt_mode (out|stall), _wt_rc, _wt_g30mode (pass|fail|flip). The logs go to "$_wt_d/log", one word per call. ----
_wt_now_stub() { echo 5000; }
_wt_g30_stub() {
  case "$_wt_g30mode" in
    fail) printf 'g30\n' >> "$_wt_d/log"; printf 'G30 test refusal: not a launched session\n'; return 1 ;;
    flip)
      if [ -f "$_wt_d/log" ] && [ "$(grep -c '^g30$' "$_wt_d/log")" -ge 1 ]; then
        printf 'g30\n' >> "$_wt_d/log"; printf 'G30 test refusal: second start\n'; return 1
      fi
      printf 'g30\n' >> "$_wt_d/log"; return 0 ;;
    *) printf 'g30\n' >> "$_wt_d/log"; return 0 ;;
  esac
}
_wt_top_stub() { printf 'git\n' >> "$_wt_d/log"; printf '%s\n' "$_wt_d/top"; }
_wt_inbox_stub() {   # <deadline>
  printf 'inbox\n' >> "$_wt_d/log"
  printf '%s\n' "$1" > "$_wt_d/arg"
  pwd -P > "$_wt_d/cwd"
  cat | wc -c | tr -d ' ' > "$_wt_d/stdin"
  case "$_wt_mode" in
    stall)
      printf 'partial line\n'
      sleep 30 &
      _wt_sp=$!
      printf '%s\n' "$_wt_sp" > "$_wt_d/sleeppid"
      wait "$_wt_sp"
      : > "$_wt_d/seen"
      return 0 ;;
    *) printf 'PR 7: open; reviews none; ci green\n'; return "$_wt_rc" ;;
  esac
}
# _wt_wire: a fresh cell dir with the stubs in place and a project dir
_wt_wire() {
  _wt_dir; _d=$_wt_d
  mkdir -p "$_d/top" "$_d/work"
  CLAUDE_PROJECT_DIR=$_d/proj
  export CLAUDE_PROJECT_DIR
  _wt_mode=out; _wt_rc=0; _wt_g30mode=pass
  WK_BUDGET=5
  WK_WORK=$_d/work
}
# _wt_run: run the wrapper with stdin from a junk file; output in out, rc in _r
_wt_run() {
  printf 'junk session json\n' > "$_d/in"
  contrib_wake_run < "$_d/in" > "$_d/out" 2> "$_d/err"; _r=$?
}

# ---- WK-1: the wrapper exits 0 whatever the inbox answered, prints its output and `inbox rc <N>`, and runs it from the toplevel with now+budget as the deadline.
# KILLS: MUT-WK-RCPASS (the inbox's rc becomes the wrapper's rc), MUT-WK-NORCLINE (the rc line dropped), MUT-WK-WRONGDIR (no cd into the toplevel), MUT-WK-NODEADLINE (the deadline not passed, or not now+budget)
_wk1_rc() {   # <inbox rc>
  _wt_need contrib_wake_run || return 0
  _wt_wire; _wt_rc=$1
  _wt_run
  [ "$_r" = 0 ] || _wt_bad "inbox rc $1: the wrapper exited $_r, wanted 0"
  [ "$(head -n 1 "$_d/out")" = 'PR 7: open; reviews none; ci green' ] || _wt_bad "inbox rc $1: the first line is not the inbox's output"
  [ "$(tail -n 1 "$_d/out")" = "inbox rc $1" ] || _wt_bad "inbox rc $1: the last line is not 'inbox rc $1' (got '$(tail -n 1 "$_d/out")')"
  [ "$(wc -l < "$_d/out" | tr -d ' ')" = 2 ] || _wt_bad "inbox rc $1: more than the output and the rc line was printed"
  [ "$(cat "$_d/arg" 2> /dev/null)" = 5005 ] || _wt_bad "the deadline passed to the inbox is '$(cat "$_d/arg" 2> /dev/null)', wanted the clock (5000) plus the budget (5)"
  [ "$(cat "$_d/cwd" 2> /dev/null)" = "$(cd "$_d/top" && pwd -P)" ] || _wt_bad "the inbox did not run from the toplevel of CLAUDE_PROJECT_DIR"
}

# WK-1d: stdin is read and ignored: the inbox sees none of it, and the wrapper does not hang on it. KILLS: MUT-WK-STDINPASS (the child inherits the wrapper's stdin)
_wk1_stdin() {
  _wt_need contrib_wake_run || return 0
  _wt_wire
  _wt_run
  [ "$_r" = 0 ] || _wt_bad "rc $_r, wanted 0"
  [ "$(cat "$_d/stdin" 2> /dev/null)" = 0 ] || _wt_bad "the inbox read $(cat "$_d/stdin" 2> /dev/null) bytes of the session's stdin, wanted 0"
}

# WK-1e: a normal run returns before the budget and leaves no watchdog sleep behind. KILLS: MUT-WK-DOGSTRAY, MUT-WK-WAITDOG (the wrapper waits for the watchdog)
_wk1_nostray() {
  _wt_need contrib_wake_run || return 0
  _wt_wire; WK_BUDGET=4
  _t0=$(date -u +%s)
  _wt_run
  _t1=$(date -u +%s)
  [ "$((_t1 - _t0))" -le 2 ] || _wt_bad "a normal run took $((_t1 - _t0)) s with a 4 s budget: it waited for the watchdog"
  if [ -s "$_d/work/out.dog" ]; then
    _dp=$(cat "$_d/work/out.dog")
    _wt_gone "$_dp" || { kill -KILL "$_dp" 2> /dev/null || :; _wt_bad "the watchdog's sleep (pid $_dp) was still alive after the run: a stray process"; }
  fi
}

# WK-1f: an argument prints one usage line, exit 0, no inbox. KILLS: MUT-WK-ARGRUN (an argument still runs the inbox)
_wk1_usage() {
  _wt_need contrib_wake_run || return 0
  _wt_wire
  contrib_wake_run --bogus > "$_d/out" 2> "$_d/err" < /dev/null; _r=$?
  [ "$_r" = 0 ] || _wt_bad "rc $_r, wanted 0"
  [ "$(wc -l < "$_d/out" | tr -d ' ')" = 1 ] || _wt_bad "an argument did not print exactly one line"
  case "$(cat "$_d/out")" in usage:*) ;; *) _wt_bad "the line does not start with 'usage:'" ;; esac
  [ ! -e "$_d/log" ] || _wt_bad "an argument still ran a seam ($(tr '\n' ' ' < "$_d/log"))"
}

# WK-1g: a project dir that is not a git work tree, or unset: one line, no inbox, rc 0. KILLS: MUT-WK-TOPIGNORE (a failed toplevel runs the inbox in the wrong dir)
_wk1_nogit() {
  _wt_need contrib_wake_run || return 0
  _wt_wire
  _wt_top_stub() { printf 'git\n' >> "$_wt_d/log"; return 128; }
  _wt_run
  _wt_top_stub() { printf 'git\n' >> "$_wt_d/log"; printf '%s\n' "$_wt_d/top"; }
  [ "$_r" = 0 ] || _wt_bad "not a work tree: rc $_r, wanted 0"
  grep -q '^inbox$' "$_d/log" 2> /dev/null && _wt_bad "not a work tree: the inbox still ran"
  grep -q '^inbox rc' "$_d/out" && _wt_bad "not a work tree: an 'inbox rc' line was printed"
  [ -s "$_d/out" ] || _wt_bad "not a work tree: nothing was printed (the agent would not know why)"
  _wt_wire
  unset CLAUDE_PROJECT_DIR
  _wt_run
  [ "$_r" = 0 ] || _wt_bad "CLAUDE_PROJECT_DIR unset: rc $_r, wanted 0"
  grep -q '^git$' "$_d/log" 2> /dev/null && _wt_bad "CLAUDE_PROJECT_DIR unset: a git call was made"
  grep -q '^inbox$' "$_d/log" 2> /dev/null && _wt_bad "CLAUDE_PROJECT_DIR unset: the inbox still ran"
  grep -q 'CLAUDE_PROJECT_DIR' "$_d/out" || _wt_bad "CLAUDE_PROJECT_DIR unset: the line does not name it"
}

# WK-1h: the real _wk_top answers the toplevel of a subdirectory of a fixture repo.
_wk1_top() {
  _wt_need _wk_top || return 0
  _wt_dir; _d=$_wt_d
  git init -q "$_d/repo" > /dev/null 2>&1 || { _wt_bad "git init failed in the fixture dir"; return 0; }
  mkdir -p "$_d/repo/a/b"
  _got=$(_wk_top "$_d/repo/a/b" 2> /dev/null)
  [ -n "$_got" ] && [ "$(cd "$_got" && pwd -P)" = "$(cd "$_d/repo" && pwd -P)" ] || _wt_bad "_wk_top of a subdirectory answered '$_got', wanted the repo's toplevel"
}

# WK-1j: an inherited hostile GIT_DIR and GIT_WORK_TREE (another repo) cannot steer the real _wk_top: it still answers the fixture's toplevel. KILLS: MUT-WK-TOPENV (the env -i dropped from _wk_top)
_wk1_topenv() {
  _wt_need _wk_top || return 0
  _wt_dir; _d=$_wt_d
  git init -q "$_d/repo" > /dev/null 2>&1 || { _wt_bad "git init failed in the fixture dir"; return 0; }
  git init -q "$_d/other" > /dev/null 2>&1 || { _wt_bad "git init failed in the fixture dir"; return 0; }
  mkdir -p "$_d/repo/a/b"
  _got=$( GIT_DIR="$_d/other/.git"; GIT_WORK_TREE="$_d/other"; export GIT_DIR GIT_WORK_TREE; _wk_top "$_d/repo/a/b" 2> /dev/null )
  [ -n "$_got" ] && [ "$(cd "$_got" 2> /dev/null && pwd -P)" = "$(cd "$_d/repo" && pwd -P)" ] || _wt_bad "with a hostile GIT_DIR in the environment _wk_top answered '$_got', wanted the fixture repo's toplevel"
}

# WK-1i: the real _wk_inbox runs `sh <scripts>/sparkwright contrib inbox --all --deadline <epoch>` and nothing else. A stub sparkwright in a temp scripts dir echoes its argv.
# KILLS: MUT-WK-ARGV (a flag dropped or added), MUT-WK-ROUTERBYPASS (contrib-inbox.sh run directly: the stub sparkwright is never reached)
_wk1_argv() {
  _wt_need _wk_inbox || return 0
  _wt_dir; _d=$_wt_d
  mkdir -p "$_d/s"
  printf 'printf "argv:%%s\\n" "$*"\n' > "$_d/s/sparkwright"
  _sv=$WK_SCRIPTS
  WK_SCRIPTS=$_d/s
  _got=$(_wk_inbox 1234 2> /dev/null)
  WK_SCRIPTS=$_sv
  [ "$_got" = 'argv:contrib inbox --all --deadline 1234' ] || _wt_bad "the real inbox command is '$_got', wanted 'argv:contrib inbox --all --deadline 1234'"
}

# ---- WK-2: a stalled forge. "inbox unavailable" within the budget plus 1 s, the inbox's whole tree killed, and no seen-state written.
# KILLS: MUT-WK-NOKILL, MUT-WK-NOTREE (the stalled child's sleep survives), MUT-WK-NOSTOP, MUT-WK-NOUNAVAIL (the line dropped), MUT-WK-SLOWBUDGET (the budget read as a longer wait)
_wk2_stall() {
  _wt_need contrib_wake_run || return 0
  _wt_wire; _wt_mode=stall; WK_BUDGET=2
  _t0=$(date -u +%s)
  _wt_run
  _t1=$(date -u +%s)
  [ "$_r" = 0 ] || _wt_bad "rc $_r, wanted 0"
  [ "$((_t1 - _t0))" -le "$((WK_BUDGET + 1))" ] || _wt_bad "the stalled run took $((_t1 - _t0)) s, wanted at most $((WK_BUDGET + 1)) s (the budget plus 1 s)"
  [ "$(tail -n 1 "$_d/out")" = 'inbox unavailable; run it again' ] || _wt_bad "the last line is not 'inbox unavailable; run it again' (got '$(tail -n 1 "$_d/out")')"
  grep -q '^inbox rc 124$' "$_d/out" || _wt_bad "no 'inbox rc 124' line on a timeout"
  grep -q '^partial line$' "$_d/out" || _wt_bad "the output the inbox had printed before it stalled was not shown"
  [ ! -e "$_d/seen" ] || _wt_bad "a seen-state was written by a killed run"
  if [ -s "$_d/sleeppid" ]; then
    _sp=$(cat "$_d/sleeppid")
    _wt_bg="$_wt_bg $_sp"
    _wt_gone "$_sp" || _wt_bad "the stalled inbox's child (pid $_sp) was still alive after the wrapper returned: a stray process"
  else
    _wt_bad "the stalled inbox never started (no sleep pid recorded)"
  fi
  sleep 1
  [ ! -e "$_d/seen" ] || _wt_bad "a seen-state appeared after the wrapper returned: the killed run kept going"
}

# ---- WK-3: G30 runs on every start before any git call; a G30 failure skips the inbox, prints G30's message, exits 0.
# KILLS: MUT-WK-NOG30 (G30 skipped), MUT-WK-G30AFTER (the toplevel read before G30), MUT-WK-G30CONT (the inbox still runs after a G30 failure), MUT-WK-G30SILENT (G30's message dropped)
_wk3_fail() {
  _wt_need contrib_wake_run || return 0
  _wt_wire; _wt_g30mode=fail
  _wt_run
  [ "$_r" = 0 ] || _wt_bad "rc $_r, wanted 0"
  [ "$(cat "$_d/out")" = 'G30 test refusal: not a launched session' ] || _wt_bad "the output is not exactly G30's message (got '$(cat "$_d/out")')"
  [ "$(cat "$_d/log" 2> /dev/null)" = g30 ] || _wt_bad "after a G30 failure the calls were '$(tr '\n' ' ' < "$_d/log" 2> /dev/null)', wanted G30 alone (no git call, no inbox)"
}
_wk3_order() {
  _wt_need contrib_wake_run || return 0
  _wt_wire
  _wt_run
  [ "$(tr '\n' ' ' < "$_d/log" 2> /dev/null)" = 'g30 git inbox ' ] || _wt_bad "the call order was '$(tr '\n' ' ' < "$_d/log" 2> /dev/null)', wanted 'g30 git inbox ' (G30 before any git call)"
}

# ---- WK-4 [pa]: a second start (after /clear) runs G30 again and is judged afresh. KILLS: MUT-WK-G30CACHE (G30's first answer remembered)
_wk4_again() {
  _wt_need contrib_wake_run || return 0
  _wt_wire; _wt_g30mode=flip
  _wt_run
  grep -q '^inbox rc 0$' "$_d/out" || _wt_bad "the first start (G30 passing) did not run the inbox"
  printf 'junk session json\n' > "$_d/in"
  contrib_wake_run < "$_d/in" > "$_d/out2" 2> "$_d/err2"; _r2=$?
  [ "$_r2" = 0 ] || _wt_bad "the second start: rc $_r2, wanted 0"
  [ "$(grep -c '^g30$' "$_d/log")" = 2 ] || _wt_bad "G30 ran $(grep -c '^g30$' "$_d/log") time(s) over two starts, wanted 2"
  grep -q '^inbox rc' "$_d/out2" && _wt_bad "the second start ran the inbox although G30 failed on it"
  [ "$(cat "$_d/out2")" = 'G30 test refusal: second start' ] || _wt_bad "the second start did not print G30's message"
}

# ---- WK-3g (was WK-5 on the old branch; WK-5 is now the router refusal below): the real _wk_g30 runs `kit-guard cmd 'git status'` from the project dir; rc 0 passes; any other rc, or no kit-guard, is a deny that shows kit-guard's stderr and skips the inbox.
# A stub kit-guard sits in a temp scripts dir (the WK_SCRIPTS seam, in process). It records its argv and cwd, prints the stderr text the cell chose and exits with the rc the cell chose.
# Each cell calls the real _wk_g30 directly, then runs the whole wrapper with WK_G30_FN=_wk_g30 (the seam file-scope, redefined here only).
# KILLS: MUT-WK-G30ARGV (another argv), MUT-WK-G30CWD (no cd into the project dir), MUT-WK-G30RC1ONLY (only rc 1 a deny), MUT-WK-G30NOMSG (stderr not shown), MUT-WK-G30MISSING (a missing kit-guard passes), MUT-WK-G30CONT (the inbox runs after a deny)
_wk3g_g30() {   # <rc | missing> <stderr text, empty for none>
  _wt_need _wk_g30 || return 0
  _wt_need contrib_wake_run || return 0
  _wt_wire
  mkdir -p "$_d/proj" "$_d/s"
  if [ "$1" != missing ]; then
    cat > "$_d/s/kit-guard" <<'STUB'
d=$(dirname "$0")
printf '%s\n' "$@" > "$d/argv"
pwd -P > "$d/cwd"
[ ! -f "$d/err" ] || cat "$d/err" >&2
exit "$(cat "$d/rc")"
STUB
    printf '%s' "$1" > "$_d/s/rc"
    [ -z "$2" ] || printf '%s\n' "$2" > "$_d/s/err"
  fi
  _sv=$WK_SCRIPTS
  WK_SCRIPTS=$_d/s
  _gm=$(_wk_g30 "$_d/proj" 2>&1); _gr=$?
  WK_G30_FN=_wk_g30
  _wt_run
  WK_G30_FN=_wt_g30_stub
  WK_SCRIPTS=$_sv
  if [ "$1" != missing ]; then
    [ "$(cat "$_d/s/argv" 2> /dev/null)" = "$(printf 'cmd\ngit status')" ] || _wt_bad "kit-guard was not called with exactly: cmd 'git status' (got '$(tr '\n' '|' < "$_d/s/argv" 2> /dev/null)')"
    [ "$(cat "$_d/s/cwd" 2> /dev/null)" = "$(cd "$_d/proj" && pwd -P)" ] || _wt_bad "kit-guard did not run with the project dir as its working directory"
  fi
  [ "$_r" = 0 ] || _wt_bad "the wrapper exited $_r, wanted 0"
  if [ "$1" = 0 ]; then
    [ "$_gr" = 0 ] || _wt_bad "kit-guard rc 0: _wk_g30 answered rc $_gr, wanted 0"
    [ -z "$_gm" ] || _wt_bad "kit-guard rc 0: _wk_g30 printed '$_gm', wanted nothing"
    [ "$(tr '\n' ' ' < "$_d/log" 2> /dev/null)" = 'git inbox ' ] || _wt_bad "kit-guard rc 0: the calls were '$(tr '\n' ' ' < "$_d/log" 2> /dev/null)', wanted 'git inbox '"
    return 0
  fi
  [ "$_gr" != 0 ] || _wt_bad "kit-guard '$1': _wk_g30 passed (rc 0), wanted a deny"
  [ -n "$_gm" ] || _wt_bad "kit-guard '$1': _wk_g30 printed no message"
  [ "$(cat "$_d/out")" = "$_gm" ] || _wt_bad "kit-guard '$1': the wrapper's output is not exactly the message (got '$(cat "$_d/out")')"
  [ ! -e "$_d/log" ] || _wt_bad "kit-guard '$1': after a deny the calls were '$(tr '\n' ' ' < "$_d/log")', wanted none (no git call, no inbox)"
  grep -q '^inbox rc' "$_d/out" && _wt_bad "kit-guard '$1': an 'inbox rc' line was printed after a deny"
  if [ "$1" = missing ]; then
    case "$_gm" in *kit-guard*) ;; *) _wt_bad "a missing kit-guard: the message does not name it ('$_gm')" ;; esac
  elif [ -n "$2" ]; then
    [ "$_gm" = "$2" ] || _wt_bad "kit-guard '$1': the message is '$_gm', wanted kit-guard's stderr '$2'"
  else
    case "$_gm" in G30*) ;; *) _wt_bad "an empty stderr: the message is not the fixed G30 line ('$_gm')" ;; esac
  fi
}
# WK-3g env: the guard is asked from a clean environment. Hostile KIT_GUARD_CORE, KIT_GUARD_SELFEDIT, KIT_ROSTER_CONF, KIT_PROMOTION_FRONT_DOOR and one non-KIT name exported by the caller never reach kit-guard; PATH and HOME do. KILLS: MUT-WK-G30ENV (the `env -i` dropped, or a variable let through)
_wk3g_env() {
  _wt_need _wk_g30 || return 0
  _wt_wire
  mkdir -p "$_d/proj" "$_d/s"
  cat > "$_d/s/kit-guard" <<'STUB'
d=$(dirname "$0")
printf '%s|%s|%s|%s\n' "${KIT_GUARD_CORE-unset}" "${KIT_GUARD_SELFEDIT-unset}" "${KIT_ROSTER_CONF-unset}" "${KIT_PROMOTION_FRONT_DOOR-unset}" > "$d/env"
printf '%s\n' "${WK_HOSTILE_X-unset}" > "$d/other"
printf '%s\n' "${PATH-unset}" > "$d/path"
printf '%s\n' "${HOME-unset}" > "$d/home"
exit 0
STUB
  _sv=$WK_SCRIPTS
  WK_SCRIPTS=$_d/s
  KIT_GUARD_CORE=/nonexistent/hostile-core.sh; KIT_GUARD_SELFEDIT=1; KIT_ROSTER_CONF=/nonexistent/roster.conf; KIT_PROMOTION_FRONT_DOOR=1; WK_HOSTILE_X=hostile
  export KIT_GUARD_CORE KIT_GUARD_SELFEDIT KIT_ROSTER_CONF KIT_PROMOTION_FRONT_DOOR WK_HOSTILE_X
  _gm=$(_wk_g30 "$_d/proj" 2>&1); _gr=$?
  unset KIT_GUARD_CORE KIT_GUARD_SELFEDIT KIT_ROSTER_CONF KIT_PROMOTION_FRONT_DOOR WK_HOSTILE_X
  WK_SCRIPTS=$_sv
  [ "$_gr" = 0 ] || _wt_bad "the stub kit-guard passed but _wk_g30 answered rc $_gr"
  [ "$(cat "$_d/s/env" 2> /dev/null)" = 'unset|unset|unset|unset' ] || _wt_bad "kit-guard saw KIT_GUARD_CORE|SELFEDIT|KIT_ROSTER_CONF|KIT_PROMOTION_FRONT_DOOR as '$(cat "$_d/s/env" 2> /dev/null)', wanted all unset"
  [ "$(cat "$_d/s/other" 2> /dev/null)" = unset ] || _wt_bad "kit-guard saw a non-KIT variable (WK_HOSTILE_X) from the caller: the environment is not clean"
  [ "$(cat "$_d/s/path" 2> /dev/null)" = "$PATH" ] || _wt_bad "PATH did not reach kit-guard unchanged"
  [ "$(cat "$_d/s/home" 2> /dev/null)" = "$HOME" ] || _wt_bad "HOME did not reach kit-guard unchanged"
}
# an empty project dir is a deny, never a pass. KILLS: MUT-WK-G30NODIR (an empty dir runs kit-guard in the caller's cwd)
_wk3g_nodir() {
  _wt_need _wk_g30 || return 0
  _wt_dir; _d=$_wt_d
  _gm=$(_wk_g30 '' 2>&1); _gr=$?
  [ "$_gr" != 0 ] || _wt_bad "an empty project dir passed G30"
  [ -n "$_gm" ] || _wt_bad "an empty project dir: no message"
}

# ---- WK-5: a router refusal. The real _wk_inbox runs through a STUB router (a temp scripts dir whose sparkwright refuses when GIT_CONFIG_COUNT is set, as sw_route_a_enter does;
# the real router cannot be used here because main's contrib arm is a parallel task, A7, and the real router's refusal text is its own cell). With an inherited GIT_CONFIG_COUNT the
# wrapper prints the router's line, then `inbox rc 1`, and exits 0; without it the stub answers and the rc is 0.
# KILLS: MUT-WK-ROUTERBYPASS (contrib-inbox.sh run directly: the stub router is never reached, so no refusal line), MUT-WK-RCPASS (the refusal's rc becomes the wrapper's rc), MUT-WK-NORCLINE
_wk5_router() {
  _wt_need _wk_inbox || return 0
  _wt_need contrib_wake_run || return 0
  _wt_wire
  mkdir -p "$_d/proj" "$_d/s"
  cat > "$_d/s/sparkwright" <<'STUB'
if [ "${GIT_CONFIG_COUNT+set}" = set ]; then
  echo "sparkwright: refused: GIT_CONFIG_COUNT or GIT_CONFIG_PARAMETERS is already set (stub router)" >&2
  exit 1
fi
echo "stub router ran: $*"
exit 0
STUB
  _sv=$WK_SCRIPTS
  WK_SCRIPTS=$_d/s
  WK_INBOX_FN=_wk_inbox
  GIT_CONFIG_COUNT=1
  export GIT_CONFIG_COUNT
  _wt_run
  unset GIT_CONFIG_COUNT
  WK_INBOX_FN=_wt_inbox_stub
  WK_SCRIPTS=$_sv
  [ "$_r" = 0 ] || _wt_bad "a router refusal: the wrapper exited $_r, wanted 0"
  [ "$(head -n 1 "$_d/out")" = 'sparkwright: refused: GIT_CONFIG_COUNT or GIT_CONFIG_PARAMETERS is already set (stub router)' ] || _wt_bad "a router refusal: the first line is not the router's refusal line (got '$(head -n 1 "$_d/out")')"
  [ "$(tail -n 1 "$_d/out")" = 'inbox rc 1' ] || _wt_bad "a router refusal: the last line is not 'inbox rc 1' (got '$(tail -n 1 "$_d/out")')"
  [ "$(wc -l < "$_d/out" | tr -d ' ')" = 2 ] || _wt_bad "a router refusal: more than the refusal line and the rc line was printed"
}

# ---- WK-6: the real-entry leg: the wrapper run as the registered SessionStart step. It SKIPS while the P5 SessionStart registration is not on main (errata E2): a skip is counted apart, never as a pass.
# _wt_p5_on_main is the ONE predicate that decides it. It cannot detect the registration by search, so it answers false by hand.
# TO FLIP: change its body to `return 0` once the registration is on main and this branch has caught up; the cell then runs for real. Settle any red it shows before PR A is marked ready.
_wt_p5_on_main() { return 1; }
_wk6_real() {
  _wt_need _wk_g30 || return 0
  _wt_need contrib_wake_run || return 0
  _wt_p5_on_main || { _wt_skipmsg='real-entry pending: the P5 SessionStart registration is not on main; skipped, not a pass'; return 0; }
  _wt_wire
  mkdir -p "$_d/proj"
  # the G30 deny condition: a project dir that is not a launched kit session (no guard loaded there). At flip, set this to the condition the real guard denies on.
  WK_G30_FN=_wk_g30
  _wt_run
  WK_G30_FN=_wt_g30_stub
  [ "$_r" = 0 ] || _wt_bad "the wrapper exited $_r, wanted 0"
  [ -s "$_d/out" ] || _wt_bad "the real kit-guard denied but nothing was printed"
  [ ! -e "$_d/log" ] || _wt_bad "the real kit-guard denied but the calls were '$(tr '\n' ' ' < "$_d/log")' (no git call, no inbox wanted)"
  grep -q '^inbox rc' "$_d/out" && _wt_bad "the real kit-guard denied but an 'inbox rc' line was printed"
}

# ---- WK-7: a hostile PATH (".:<real>:" : a relative first entry and an empty last one) with executable stubs named sh, env and git in the working dir, which write a marker if run.
# Part A (PATH unfiltered): the real _wk_inbox and _wk_g30 run from that dir; their interpreters are absolute, so no stub runs.
# Part B: _wk_pathkeep leaves no relative or empty entry and exports the result; the real _wk_top then runs from that dir and answers the real toplevel; no stub runs.
# KILLS: MUT-WK-PATHKEEP (the case keeps every entry: the filtered PATH holds "." and the git stub runs), MUT-WK-BARESH (_wk_inbox reverted to a bare `sh`: part A runs the sh stub)
_wk7_path() {
  _wt_need _wk_pathkeep || return 0
  _wt_need _wk_inbox || return 0
  _wt_need _wk_g30 || return 0
  _wt_need _wk_top || return 0
  _wt_dir; _d=$_wt_d
  mkdir -p "$_d/bad" "$_d/s"
  for _n in sh env git; do
    printf '#!/bin/sh\n: > "%s/mark"\n' "$_d" > "$_d/bad/$_n"
    chmod +x "$_d/bad/$_n"
  done
  printf 'echo "stub router ran: $*"\n' > "$_d/s/sparkwright"
  printf 'exit 0\n' > "$_d/s/kit-guard"
  git init -q "$_d/bad/repo" > /dev/null 2>&1 || { _wt_bad "git init failed in the fixture dir"; return 0; }
  _sv=$WK_SCRIPTS
  WK_SCRIPTS=$_d/s
  _hp=".:$PATH:"
  _got=$( cd "$_d/bad" && PATH=$_hp && _wk_inbox 7 2> /dev/null )
  [ "$_got" = 'stub router ran: contrib inbox --all --deadline 7' ] || _wt_bad "part A: _wk_inbox under a hostile PATH answered '$_got' (a planted sh may have run)"
  ( cd "$_d/bad" && PATH=$_hp && _wk_g30 "$_d/bad" > /dev/null 2>&1 )
  [ ! -e "$_d/mark" ] || _wt_bad "part A: a planted sh, env or git ran (marker written) under a hostile PATH"
  rm -f "$_d/mark"
  _got=$( cd "$_d/bad" && PATH=$_hp && _wk_pathkeep && printf '%s\n' "$PATH" && /bin/sh -c 'printf "%s\n" "$PATH"' && _wk_top "$_d/bad/repo" 2> /dev/null )
  WK_SCRIPTS=$_sv
  _fp=$(printf '%s\n' "$_got" | sed -n 1p)
  _ep=$(printf '%s\n' "$_got" | sed -n 2p)
  _tl=$(printf '%s\n' "$_got" | sed -n 3p)
  case ":$_fp:" in
    *::*|*:[!/:]*) _wt_bad "part B: the filtered PATH '$_fp' holds a relative or empty entry" ;;
  esac
  [ -n "$_fp" ] && [ "$_ep" = "$_fp" ] || _wt_bad "part B: the filtered PATH was not exported to children (child saw '$_ep', wanted '$_fp')"
  [ -n "$_tl" ] && [ "$(cd "$_tl" 2> /dev/null && pwd -P)" = "$(cd "$_d/bad/repo" && pwd -P)" ] || _wt_bad "part B: _wk_top answered '$_tl', wanted the fixture repo's toplevel"
  [ ! -e "$_d/mark" ] || _wt_bad "part B: a planted sh, env or git ran (marker written) after the filter"
}

# ---- SM-1: a seam variable set in the caller's environment has no effect. A child shell sources this file with hostile WK_* values in its environment and checks the defaults won.
# KILLS: MUT-WK-ENVSEAM (any seam written ${WK_X:-default})
_sm1_env() {
  _wt_need contrib_wake_run || return 0
  _wt_dir; _d=$_wt_d
  cat > "$_d/probe.sh" <<'PROBE'
. "$1"
r=''
[ "$WK_BUDGET" = 10 ] || r="$r budget=$WK_BUDGET"
[ "$WK_INBOX_FN" = _wk_inbox ] || r="$r inbox=$WK_INBOX_FN"
[ "$WK_G30_FN" = _wk_g30 ] || r="$r g30=$WK_G30_FN"
[ "$WK_TOP_FN" = _wk_top ] || r="$r top=$WK_TOP_FN"
[ "$WK_NOW_FN" = _wk_now ] || r="$r now=$WK_NOW_FN"
[ -z "$WK_WORK" ] || r="$r work=$WK_WORK"
printf 'result:%s\n' "$r"
PROBE
  _res=$(env WK_BUDGET=1 WK_INBOX_FN=false WK_G30_FN=true WK_TOP_FN=false WK_NOW_FN=false WK_WORK=/nonexistent sh "$_d/probe.sh" "$WK_SELF" 2>&1 | tail -n 1)
  [ "$_res" = 'result:' ] || _wt_bad "an environment seam took effect, or a seam variable is not defined at file scope: $_res"
}

selftest() {
  _wt_tmp=$(mktemp -d "${TMPDIR:-/tmp}/contrib-wake-st.XXXXXX") || { echo 'contrib-inbox-wake --selftest: no temp dir' >&2; exit 2; }
  trap '_wt_clean' EXIT
  trap '_wt_clean; exit 130' INT
  trap '_wt_clean; exit 143' TERM
  WK_INBOX_FN=_wt_inbox_stub
  WK_G30_FN=_wt_g30_stub
  WK_TOP_FN=_wt_top_stub
  WK_NOW_FN=_wt_now_stub
  _wt_cell 'WK-1 exits 0 on inbox rc 10, prints its output, then inbox rc 10, from the toplevel with deadline now+budget (SWAS-1335 A6)' _wk1_rc 10
  _wt_cell 'WK-1 exits 0 on inbox rc 3 and prints inbox rc 3 (SWAS-1335 A6)' _wk1_rc 3
  _wt_cell 'WK-1 exits 0 on inbox rc 0 and prints inbox rc 0 (SWAS-1335 A6)' _wk1_rc 0
  _wt_cell 'WK-1 exits 0 on inbox rc 2 (a refusal) and prints inbox rc 2 (SWAS-1335 A6)' _wk1_rc 2
  _wt_cell 'WK-1 stdin is read and ignored: the inbox sees none of it (SWAS-1335 A6)' _wk1_stdin
  _wt_cell 'WK-1 a normal run returns before the budget and leaves no watchdog process (SWAS-1335 A6)' _wk1_nostray
  _wt_cell 'WK-1 an argument prints one usage line, exits 0 and runs nothing (SWAS-1335 A6)' _wk1_usage
  _wt_cell 'WK-1 a non-git or unset CLAUDE_PROJECT_DIR prints one line, skips the inbox, exits 0 (SWAS-1335 A6)' _wk1_nogit
  _wt_cell 'WK-1 the real _wk_top answers the toplevel of a subdirectory (SWAS-1335 A6)' _wk1_top
  _wt_cell 'WK-1 a hostile inherited GIT_DIR and GIT_WORK_TREE cannot steer the real _wk_top (SWAS-1335 A6, MUT-WK-TOPENV)' _wk1_topenv
  _wt_cell 'WK-1 the real _wk_inbox runs sparkwright contrib inbox --all --deadline <epoch> (SWAS-1335 A6)' _wk1_argv
  _wt_cell 'WK-2 a stalled inbox: unavailable line within budget+1 s, tree killed, no seen-state written (SWAS-1335 A6)' _wk2_stall
  _wt_cell 'WK-3 a G30 failure prints its message, skips the inbox and every git call, exits 0 (SWAS-1335 A6)' _wk3_fail
  _wt_cell 'WK-3 G30 runs before the first git call, then the inbox (SWAS-1335 A6)' _wk3_order
  _wt_cell 'WK-4 a second start runs G30 again and is judged on its own answer (SWAS-1335 A6)' _wk4_again
  _wt_cell "WK-3g the real _wk_g30 runs 'kit-guard cmd git status' from the project dir; rc 0 passes and the inbox runs (SWAS-1335 A6)" _wk3g_g30 0 ''
  _wt_cell 'WK-3g kit-guard rc 1 is a deny: its stderr is the message, the inbox is skipped (SWAS-1335 A6)' _wk3g_g30 1 'kit-guard: denied: git status (stub reason)'
  _wt_cell 'WK-3g kit-guard rc 2 is a deny: its stderr is the message, the inbox is skipped (SWAS-1335 A6)' _wk3g_g30 2 'kit-guard: guard-core.sh not found (stub)'
  _wt_cell 'WK-3g kit-guard rc 1 with an empty stderr is a deny with the fixed G30 line (SWAS-1335 A6)' _wk3g_g30 1 ''
  _wt_cell 'WK-3g a missing kit-guard is a deny that names it, the inbox is skipped (SWAS-1335 A6)' _wk3g_g30 missing ''
  _wt_cell 'WK-3g kit-guard runs from a clean environment: hostile KIT_* and other caller variables never reach it, PATH and HOME do (SWAS-1335 A6)' _wk3g_env
  _wt_cell 'WK-3g an empty project dir is a deny (SWAS-1335 A6)' _wk3g_nodir
  _wt_cell 'WK-5 a router refusal (an inherited GIT_CONFIG_COUNT, stub router) prints its line and inbox rc 1; the wrapper exits 0 (SWAS-1335 A6)' _wk5_router
  _wt_cell 'WK-6 real-entry: the wrapper as the registered SessionStart step (SWAS-1335 A6, pending the P5 registration)' _wk6_real
  _wt_cell 'WK-7 a relative or empty PATH entry never runs a planted sh, env or git: the filter drops them and the interpreters are absolute (SWAS-1335 A6)' _wk7_path
  _wt_cell 'SM-1 a WK_* seam set in the caller environment has no effect (SWAS-1335 A6)' _sm1_env
  if [ "$_wt_red" -eq 0 ]; then
    if [ "$_wt_skipped" -gt 0 ]; then
      echo "contrib-inbox-wake --selftest: OK ($_wt_n cells passed; $_wt_skipped skipped, NOT passes: see the SKIP lines)"
    else
      echo "contrib-inbox-wake --selftest: OK ($_wt_n cells)"
    fi
    exit 0
  fi
  echo "contrib-inbox-wake --selftest: FAILED ($_wt_red of $_wt_n cells red)"
  exit 1
}

_wk_main() {
  _wk_pathkeep
  WK_SCRIPTS=$(CDPATH='' cd "$(dirname "$0")" && pwd)
  WK_SELF=$WK_SCRIPTS/$(basename "$0")
  case "${1:-}" in
    --selftest) selftest ;;
    --help|-h) usage; exit 0 ;;
    *) contrib_wake_run "$@"; exit 0 ;;
  esac
}

case "${0##*/}" in
  contrib-inbox-wake.sh) _wk_main "$@" ;;
esac
