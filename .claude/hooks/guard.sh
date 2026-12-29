#!/bin/sh
# guard.sh — Claude Code PreToolUse adapter over guard-core.sh (the deny-matrix).
# Intentionally THIN: parse the Claude tool-call JSON, call the shared core, emit a
# Claude permission decision. ALL deny logic lives in guard-core.sh (single source of
# truth), reused by hooks/pre-push and scripts/kit-guard. Requires jq; jq-absent or
# non-JSON input denies mutating tools (fail closed). See docs/operations/runtime-guards.md.
set -eu

# ⚠️ EXIT CONTRACT (GUARD-RUNTIME-ERROR-FAIL-OPEN): this hook exits 0 WITH a decision or 2. Claude Code
# blocks only on 2; any other code is a NON-blocking error and the tool call PROCEEDS. A fault in the
# core under bash-as-sh exits 1, so an undecided exit must be turned into 2. The trap is keyed on a
# completion sentinel, NOT `$?`: under bash 3.2 `$?` in an EXIT trap after a fatal shell error is not
# the failure status, and a `$?` trap was measured turning those faults into a silent rc 0 ALLOW.
# The variable is assigned BEFORE the trap so an exported value cannot pre-arm it. The `|| :` keeps a
# failed stderr write from exiting non-2 under `set -e`.
_GUARD_DECIDED=''
trap '[ "$_GUARD_DECIDED" = yes ] || { printf "%s\n" "agent-guard: the guard failed before reaching a decision - failing closed; the tool call is blocked (see docs/operations/runtime-guards.md, exit contract)." >&2 || :; exit 2; }' EXIT

# GUARD-QUOTED-EXEC-INTERMITTENT: the fault channel from inside a subshell (see `_guard_fault` in guard-core.sh).
# The handler clears the sentinel FIRST, so even if `allow()` already set `_GUARD_DECIDED=yes` the EXIT trap
# above sees an undecided hook and exits 2; then it exits 2 itself. `_GUARD_FAULTED` is the belt: `allow()`
# refuses while it is set. Armed BEFORE the core is sourced and before any check runs; `_GUARD_USR1` tells the
# core the trap exists. CEILING: if the hook was started with USR1 ignored, or blocked in the inherited signal
# mask, `trap` cannot take it (POSIX) and this channel is silently absent; the other layers still stand.
_GUARD_FAULTED=''
_guard_usr1() { _GUARD_FAULTED=yes; _GUARD_DECIDED=''; exit 2; }
trap '_guard_usr1' USR1
_GUARD_USR1=1

# === SWAS-1295 T5 — THE ADAPTER'S FIRST ACT (design 2026-12-05-contributor-mode-p3b section 1 "the binary rule" and "the adapter's first act"; read 15 Major 1, read 16 minor a) ===
# The rule itself (the walk, the drop set, the shim judgement, _T5_GIT/_T5_JQ) lives in ONE function, guard_t5_clean_path in guard-core.sh (the Architect's ruling (a), 2026-12-10), called by this adapter AND by
# `scripts/kit-guard cmd`; see the comment block above that function for the full contract. This adapter keeps its own policy: the T5-FAULT check, the jq() wrapper, the _U_* pins, _T18_PPID and _t5_path_deny.
# (SWAS-1616: the call itself may start one git, to ask its version, when that git stands in a kit-guard shim folder.)
# NO PROGRAM RUNS ABOVE THE CALL BELOW: not `dirname` (the hook's own directory is the parameter expansion below), not `cat`, not `jq`.
_T5_PWD0=${PWD-}
_T5_IPATH=${PATH-}   # the INHERITED PATH, saved before the clean PATH is built (a plain assignment, no program): the host-has-jq test below reads it
case $_T5_PWD0 in /*) : ;; *) exit 2 ;; esac   # no absolute working directory to come back to: fail closed (the EXIT trap turns this exit into 2)
case $0 in */*) _GUARD_HDIR=${0%/*} ;; *) _GUARD_HDIR=. ;; esac   # the dirname of $0, with no program (was `dirname "$0"`)
_GUARD_DR_ARG=''; case ${1-} in --data-root) _GUARD_DR_ARG=${2-} ;; esac   # SWAS-1488 C1: the one root argument (a path, never from the environment); read here, judged by guard_data_root_pick below
# The core is sourced HERE, before the clean PATH is built, because the function lives in it. The core's top level runs no external program (function definitions, assignments and the builtin printf only), so sourcing it first keeps the "no program before the clean PATH" contract.
. "$_GUARD_HDIR/guard-core.sh"   # CODE root: always this copy's own `_GUARD_HDIR/../..`, derived and never passed (SWAS-1488 C1)
# SWAS-1488 C1, E4: DATA root. The launcher runs the ACCEPTED copy with `--data-root <top>`; guard_data_root_pick honours it only when this copy's own physical path is under `<passwd home>/.sparkwright/trust/<key>/accepted.<sha>/` (any other copy ignores it), and with no argument it is `_GUARD_HDIR/../..` as before. Only absolute-path programs run inside it, and only on the honouring path.
guard_data_root_pick "$_GUARD_HDIR" "$_GUARD_DR_ARG"
guard_t5_clean_path "$_GUARD_DATA_ROOT" || { [ -z "${_T5_KITFAULT-}" ] || printf 'agent-guard: %s\n' "$_T5_KITFAULT" >&2 || :; exit 2; }   # the EXIT trap turns this exit into 2; a shim-folder fault names the folder (SWAS-1616)
KIT_GUARD_IN_SHIM=guard-read; export KIT_GUARD_IN_SHIM   # SWAS-1616: every program the guard starts from here carries the mark, so a kit-guard shim among them refuses
PROTECTED_ROOT=$(CDPATH='' cd "$_GUARD_DATA_ROOT" 2>/dev/null && pwd -P || printf ''); guard_t5_mode_path "$_T5_PWD0" || :   # SWAS-1295 P3b-E31: the mode decides the guard's own PATH (guard_t5_mode_path, guard-core.sh); the mode read needs PROTECTED_ROOT, so it is set here (builtins in a subshell, no program). Adopted/full appends the inherited PATH after the clean one; contributor or unreadable keeps the clean PATH; with no clean git, a git-free pin probe decides.
# The no-jq rule (ruling (b), SWAS-1295): a program missing from the clean PATH is a FAULT when the HOST has it, because the clean PATH is built from files the agent may write (the gitfile attack, conformance/agent-autonomy.sh T5) and a dropped entry is not evidence the host lacks the program. But when the host truly has NO jq (the inherited PATH has none either), main's read-allowing no-jq path below applies (tool_name_grep + deny_if_mutating). Why host-absent cannot be agent-caused: an agent can only ADD a jq to the inherited PATH (which leads to the fault, fail-closed), never remove the host's; a jq dropped from the clean PATH by an agent-writable fact keeps the fault. The host check is the builtin `command -v` only, in a subshell with PATH set to the saved inherited PATH: no program runs, nothing is read from files.
# Narrowed deviation from main: a host with jq but without git faults (rc 2) where main ran the full rules. Git is not required on the host-no-jq path.
# Mode condition (Architect ruling 2026-12-10): the host-no-jq path is taken ONLY when the session's mode reads adopted/full; contributor mode, or a mode that cannot be read, exits 2 at the T5-HOSTMODE check after PROTECTED_ROOT is set (guard_mode needs it). Full mode keeps main's risk unchanged.
_T5_HOSTNOJQ=''
if [ -z "$_T5_JQ" ] && ! ( PATH=$_T5_IPATH; command -v jq ) >/dev/null 2>&1; then _T5_HOSTNOJQ=yes; fi   # T5-HOSTJQ
if [ -z "$_T5_HOSTNOJQ" ] && { [ -z "$_T5_JQ" ] || { [ -z "$_T5_GIT" ] && [ "$_T5_MODEPATH" != append ]; }; }; then   # T5-FAULT (P3b-E31: an appended PATH with no git anywhere runs as main did)
  printf '%s\n' "agent-guard: jq or git is missing from the clean PATH - failing closed (SWAS-1295 T5)." >&2 || :
  exit 2
fi
# jq is run by the absolute path resolved above, once per call (a function, so the core's own `jq` calls in subshells take it too).
if [ -n "$_T5_JQ" ]; then jq() { "$_T5_JQ" "$@"; }; fi
# The adapter's small utilities by ABSOLUTE path [E per platform: the build pins each path; when a path is not executable the program is resolved ONCE from the clean PATH, never the inherited one].
# dirname is not run at all (parameter expansion above). ps and date are for T6's restart rule (design section 3, read 18 minor b, read 19 minor e); the adapter itself does not call them.
_U_CAT=/bin/cat; _U_TR=/usr/bin/tr; _U_SED=/usr/bin/sed; _U_PS=/bin/ps; _U_DATE=/bin/date
[ -x "$_U_CAT" ] || _U_CAT=$(command -v cat 2>/dev/null) || _U_CAT=''
[ -x "$_U_TR" ] || _U_TR=$(command -v tr 2>/dev/null) || _U_TR=''
[ -x "$_U_SED" ] || _U_SED=$(command -v sed 2>/dev/null) || _U_SED=''
[ -x "$_U_PS" ] || _U_PS=$(command -v ps 2>/dev/null) || _U_PS=''
[ -x "$_U_DATE" ] || _U_DATE=$(command -v date 2>/dev/null) || _U_DATE=''
# SWAS-1295 T18: the adapter's parent (the process that ran this hook): the restart rule walks the ancestors from here (guard_check_t18, guard-core.sh). Taken once, before anything runs.
_T18_PPID=${PPID-}
# (_t5_b_resolve, which T6 uses for the sign-in helper's words, moved to guard-core.sh with the rest of the clean-PATH rule.)
# _t5_path_deny <helper-on: yes|no> — the PATH half of the contributor-mode deny rule (design section 1: deny every contributor call on a dropped entry, a B program in a shim dir, or ANY
# shim dir while a sign-in helper is kept on). rc 0 with the plain reason on stdout = deny; rc 1 = nothing to deny. INERT UNTIL T6: it is called only once the mode is known to be contributor
# and the pin says whether a sign-in helper is on; nothing in this adapter calls it yet. The caller appends $(_guard_stop_pointer adapter).
_t5_path_deny() {
  if [ -n "$_T5_DROPPED" ]; then
    printf '%s' "agent-guard: PATH holds an entry the agent could write to, or one that depends on the current directory ($_T5_DROPPED). Remove it from PATH for contributor sessions, then relaunch (DEVELOPMENT-PROCESS.md 13)."
    return 0
  fi
  if [ -n "$_T5_B_SHIM" ]; then
    printf '%s' "agent-guard: $_T5_B_SHIM resolves through a version-manager shim directory, which picks the program from files in the work tree. Put a non-shim $_T5_B_SHIM first on PATH for contributor sessions, then relaunch (DEVELOPMENT-PROCESS.md 13)."
    return 0
  fi
  if [ "${1-}" = yes ] && [ -n "$_T5_SHIM_ON_PATH" ]; then
    printf '%s' "agent-guard: a version-manager shim directory ($_T5_SHIM_ON_PATH) is on PATH while a sign-in helper is kept on, and the helper may call shimmed tools by bare name. Take the shim directory off PATH for contributor sessions (use the version manager's activation in place of shims), or sign in another way, then relaunch (DEVELOPMENT-PROCESS.md 13)."
    return 0
  fi
  return 1
}
# === end SWAS-1295 T5 first act ==============================================================================================================================================

# (guard-core.sh is sourced above, before the clean PATH is built.)

# CP-8c: the protected repo root = the tree holding this hook (<root>/.claude/hooks/guard.sh).
# Physically resolved to match guard_dev_clone_relaxable. Empty if unresolvable => no
# relaxation (fail-safe). Unforgeable: the agent cannot move the live repo, and $0 comes
# from control-plane config. (PROTECTED_ROOT is set above, before guard_t5_mode_path: SWAS-1295 P3b-E31.)
# The host-no-jq path is taken only when the session's mode reads adopted/full (security review, Architect ruling 2026-12-10): a host's only jq in a user-owned directory could be removed by the agent, so contributor mode, or a mode that cannot be read, fails closed. The payload cwd cannot be read without jq, so the fallback directory is the hook's own working directory.
if [ -n "$_T5_HOSTNOJQ" ] && [ "$_T5_MODEPATH" != append ] && _t10_mode_contrib "$_T5_PWD0"; then   # T5-HOSTMODE
  printf '%s\n' "agent-guard: jq is missing on this host and the session is in contributor mode, or its mode cannot be read - failing closed (SWAS-1295 T5)." >&2 || :
  exit 2
fi

# SWAS-1488 C1 (round 7 revision): the project-registered copy ALWAYS judges. When the launcher recorded this session_id for this repository, this copy skips ONLY its log and ledger writes (the accepted guard writes them). An honoured --data-root means this IS the accepted copy: it never skips. Any doubt keeps the writes.
_guard_skip_writes() { [ -z "${_GUARD_HONOURED-}" ] && [ -n "${_GUARD_SID-}" ] && guard_launched_has "$PROTECTED_ROOT" "$_GUARD_SID"; }

INPUT=$("$_U_CAT") || _guard_fault input-read
# A harness call is never blank; a blank INPUT is a failed read (the `cat` fork), and every later read of it
# would then come back empty and look like "nothing to judge". Fork-free test.
case $INPUT in *[![:space:]]*) : ;; *) _guard_fault input-read ;; esac

# escape for a JSON double-quoted value (backslash + quote; reasons have no control chars, and any that a clone-controlled name smuggles in become a space)
json_escape() { printf '%s' "$1" | LC_ALL=C "$_U_TR" '\000-\037\177' ' ' | "$_U_SED" 's/\\/\\\\/g; s/"/\\"/g'; }   # G-JSON-CTRL
emit_deny() {
  # ⚠️⚠️ ORDER IS A SECURITY PROPERTY (C1b, review round 1) — THE DECISION IS PRINTED FIRST.
  # The first cut logged BEFORE this printf, which meant a logging pathology could preempt the
  # verdict entirely: with a FIFO planted at the log path the `>>` blocked forever and the deny JSON
  # was NEVER EMITTED — the hook hung instead of denying. Logging is an observation and must never
  # sit on the critical path of a decision, so it runs after the verdict is on stdout and before the
  # exit. `guard_log_deny` swallows every failure and always returns 0. $TOOL is unset only on the
  # jq-absent / non-JSON paths that run before it is assigned — `${TOOL:--}` logs those as tool `-`.
  # SWAS-1295 T21b (design section 3b.3): the one place every refusal of this adapter passes. In CONTRIBUTOR mode a text that names a kit-only escape (a dev clone, the R29 grammar, an owner keystroke) is swapped for its contributor variant BEFORE it is printed and logged; the mode is read only for such a text, and an adopted clone's text leaves byte for byte. The ids stay, so the log still classifies it.
  _T21B_OUT=$1
  guard_t21b_text "$1" "${CLAUDE_PROJECT_DIR:-${CWD:-${_T18_CWD:-$PWD}}}"   # T21B-CALL # MUT-T21BCALL
  set -- "$_T21B_OUT"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$(json_escape "$1")"
  if ! _guard_skip_writes; then guard_log_deny pretooluse "$1" "${TOOL:--}" || :; fi   # SWAS-1488 C1: skipped only for a session the launcher recorded; the decision above is never skipped
  # The flag is set AFTER the logger, so a logger fault blocks (exit 2) rather than proceeds.
  _GUARD_DECIDED=yes; exit 0
}
emit_ask() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$(json_escape "$1")"
  _GUARD_DECIDED=yes; exit 0
}

# GUARD-QUOTED-EXEC-INTERMITTENT §3b — EVERY allow passes through this one function, and each begins with a
# known-answer fork: if `$(printf k)` does not come back `k`, forks are failing RIGHT NOW and whatever "safe"
# verdict was just reached may have been computed from empty substitutions, so fault instead of allowing.
# Defence in depth behind the chokepoint faults (`_guard_fault` in guard-core.sh); it cannot see a failure that
# had already cleared by this point. A fault here exits 2 with `_GUARD_DECIDED` unset, so the trap also yields 2.
allow() {
  [ -z "$_GUARD_FAULTED" ] || _guard_fault allow-after-fault
  [ "$(printf k)" = k ] || _guard_fault allow-probe
  # The matcher answers a known question both ways before any verdict is allowed (a fault inside `_gmqn` faults on its own).
  _gmqn allow-probe k -q k || _guard_fault allow-grep-probe
  if _gmqn allow-probe k -q z; then _guard_fault allow-grep-probe; fi
  # A USR1 that arrived during the probe's own fork is handled at the next command boundary, i.e. here:
  [ -z "$_GUARD_FAULTED" ] || _guard_fault allow-after-fault
  _GUARD_DECIDED=yes; exit 0
}

# _guard_read <site> <jq-expr>: read one jq expression over $INPUT into $_GR (trailing newlines stripped, as
# `$(…)` always did). A failed read FAULTS instead of becoming "" — an empty value is indistinguishable from
# "nothing dangerous". The expression is wrapped to emit a trailing `x`, so a read that ran and found an empty
# value (`""`, `"\n"`, an absent field) is told apart from one that never ran (no output at all, e.g. the
# producer fork failed and jq read an empty stdin). $_GR_RAW keeps the value exactly (newlines included).
# TYPE: only a string, or null/absent (read as ""), is a value the guard can judge. Any other JSON type (an array
# `["rm","-rf","conformance"]`, a number, an object) FAULTS at site `input-type` — `tostring` used to turn an array
# into compact JSON text that no deny rule matched, an allow where main denied. jq's runtime error is rc 5.
# ONE jq read per field, with its own rc check and `x` sentinel. The trailing-newline strip is NOT a shell loop
# (O(n^2) in agent-controlled newlines: 64k newlines took 117 s on bash 3.2); see `_guard_read`.
_GR_NORM='if type == "string" then . elif . == null then "" else error("type") end'
_guard_read_one() {   # <site> <full-jq-program>  -> sets $_gr_x (value + trailing x)
  _gr_rc=0; _gr_x=$(printf '%s' "$INPUT" | jq -r "$2" 2>/dev/null) || _gr_rc=$?
  [ "$_gr_rc" != 5 ] || _guard_fault input-type
  [ "$_gr_rc" = 0 ] || _guard_fault "$1"
  [ -n "$_gr_x" ] || _guard_fault "$1"
}
_guard_read() {
  _guard_read_one "$1" "($2) | $_GR_NORM | . + \"x\""
  _GR_RAW=${_gr_x%x}
  # ONE jq per field. The stripped form comes from the shell: a command substitution removes trailing newlines
  # exactly as main's `$(jq …)` did, in linear time (printf is a builtin; the substitution is the only fork, and
  # its failure is a non-zero rc). Empty here is legitimate for a whitespace-only value, so rc is the test.
  _GR=$(printf '%s' "$_GR_RAW") || _guard_fault "$1"
}

tool_name_grep() {
  printf '%s' "$INPUT" | "$_U_TR" -d '\n' | "$_U_SED" -n 's/.*"tool_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}
deny_if_mutating() {
  case "$1" in
    Bash|Write|Edit|NotebookEdit|MultiEdit|mcp__*)
      emit_deny "agent-guard: $2 (DEVELOPMENT-PROCESS.md 13). Mutating tools are denied until resolved.$(_guard_stop_pointer adapter)" ;;
    *) allow ;;
  esac
}

_gs_unesc() {   # SWAS-1206: no deny logic; text only. Result in _gs_u.
  _gs_u=''; _gs_ut=$1
  while :; do
    case $_gs_ut in
      *\\*) _gs_u=$_gs_u${_gs_ut%%\\*}; _gs_ut=${_gs_ut#*\\}
            _gs_uc=${_gs_ut%"${_gs_ut#?}"}; _gs_u=$_gs_u$_gs_uc; _gs_ut=${_gs_ut#?} ;;
      *) _gs_u=$_gs_u$_gs_ut; return 0 ;;
    esac
  done
}

if [ -n "$_T5_HOSTNOJQ" ]; then   # the host has no jq (the T5-HOSTJQ test above), main's read-allowing path
  # GUARD-QUOTED-EXEC-INTERMITTENT: a failed (or empty) tool-name read used to fall into deny_if_mutating's
  # `*) allow`. A real call always names its tool, so an empty read here is a fault, never "not mutating".
  _gq_name=$(tool_name_grep) || _guard_fault tool-name-read
  [ -n "$_gq_name" ] || _guard_fault tool-name-read
  deny_if_mutating "$_gq_name" "jq is required to evaluate tool safety; install jq"
fi
if ! TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null); then
  emit_deny "agent-guard: tool input is not valid JSON — cannot verify safety; denying (DEVELOPMENT-PROCESS.md 13).$(_guard_stop_pointer adapter)"
fi
# The jq read above exits 0 with "" when its producer fork failed (jq saw an empty stdin) — and "" reaches
# the `*) allow` arm. A harness event always names its tool: an empty name is a fault.
[ -n "$TOOL" ] || _guard_fault tool-name-read

# SWAS-1390 the launch record (design 2026-12-12-contributor-mode-1390-launch-record-design.md): the session id comes from the harness payload (the agent cannot set it), and the record is written
# on the session's FIRST call, ahead of every mode-reading decision arm and so before any agent command has run (only the no-jq, bad-JSON and tool-name faults above come first, and they deny);
# later calls find it and write nothing. A failure writes nothing (no record: no no-repo route). A session_id that is not a string reads as empty (no record, fail-safe), never as a fault.
# The mode read above that sets the guard's own PATH (guard_t5_mode_path) runs before the payload is read, so it never sees the record: a no-repo session keeps the clean PATH (fail-safe).
_GUARD_SID=''
_guard_read sid-read '(.session_id | if type == "string" then . else "" end)'; _GUARD_SID=$_GR
guard_launch_record || :   # LR-CALL

# SWAS-1295 T18 (design section 3, the restart rule): EVERY tool in CONTRIBUTOR mode (the core reads the mode from the launch directory): a harness that started before the pin's latest write, or a gitlink-seen mark, refuses the call. The hook's cwd only places the mode when CLAUDE_PROJECT_DIR is unset. ADD-ONLY: a pass falls through to the arms below unchanged.
_T18_CWD=''
if [ -z "${CLAUDE_PROJECT_DIR-}" ]; then _guard_read t18-cwd-read '.cwd // ""'; _T18_CWD=$_GR; fi
if ! guard_check_t18 "$_T18_CWD" "${_T18_PPID-}"; then emit_deny "$_T18_MSG$(_guard_stop_pointer adapter)"; fi   # T18-CALL # MUT-T18CALL

# SWAS-1295 T15 (design section 3, "every tool and the credential locations"): every tool but Bash and the writers (which keep their arms below) is judged by the core's guard_check_tool, in CONTRIBUTOR mode only: Read, Grep, Glob, NotebookRead, WebFetch, Skill, every mcp__ tool and any tool the guard
# does not know. ADD-ONLY: a pass (rc 0, and always in adopted mode) falls through to the older arms unchanged. The adapter passes the tool name, the tool_input as one line of JSON and the tool's cwd (else "."), which only places a relative path; the core reads the MODE from the launch directory (CLAUDE_PROJECT_DIR, else that cwd), so a Bash cd cannot change it, and an unreadable fact reads as contributor there.
# _T15_ROW names the row of docs/operations/harness-adapters.md this adapter implements (E10 S6): a caller with another row is denied every tool in contributor mode.
case "$TOOL" in
  Bash|Write|Edit|NotebookEdit|MultiEdit) : ;;
  *)
    _guard_read_one t15-input-read '(.tool_input // {}) | tojson | . + "x"'
    _T15_TI=${_gr_x%x}
    _guard_read t15-cwd-read '.cwd // ""'
    _T15_ROW=claude-code
    if ! reason=$(guard_check_tool "$TOOL" "$_T15_TI" "${_GR:-.}"); then emit_deny "$reason"; fi ;;
esac

# SWAS-1295 T16 (design section 3, worktrees and the background): in CONTRIBUTOR mode a worktree tool, the Monitor tool, a run_in_background input and a worktree-isolated subagent are refused by the core's guard_check_t16_tool. The adapter forwards only after a CHEAP STRING TEST of the event (a tool name or an input that can hold the key; a JSON \u escape can spell the key, so a call holding one is read too), so an ordinary call pays no extra jq read. The core reads the mode.
_T16_GO=0
case "$TOOL" in *[Ww][Oo][Rr][Kk][Tt][Rr][Ee][Ee]*|Monitor) _T16_GO=1 ;; esac
case $INPUT in *run_in_background*|*isolation*|*'\u'*) _T16_GO=1 ;; esac
if [ "$_T16_GO" = 1 ]; then
  _guard_read_one t16-input-read '(.tool_input // {}) | tojson | . + "x"'
  _T16_TI=${_gr_x%x}
  _guard_read t16-cwd-read '.cwd // ""'
  if ! reason=$(guard_check_t16_tool "$TOOL" "$_T16_TI" "${_GR:-.}"); then emit_deny "$reason"; fi
fi

# SWAS-1295 T19 (design C10, the belt): in CONTRIBUTOR mode a credential-shaped token or a private key that the call ADDS is refused: a Write, Edit, MultiEdit or NotebookEdit (the shapes the file holds after the call and not before), and the string inputs of WebFetch, an MCP tool and every other tool but Bash (whose scan rides guard_check_command). The adapter forwards only after the core's fork-free string test of the event (_t19_pre), so an ordinary call pays no extra jq read; the core reads the mode. ADD-ONLY: a pass falls through to the arms below unchanged.
# An Edit or MultiEdit that completes a token the file already half holds carries no marker in the call itself, so those two tools are always forwarded; the core reads the mode first and tests the text after the edit.
_T19_GO=0
if _t19_pre "$INPUT"; then _T19_GO=1; fi
case "$TOOL" in Edit|MultiEdit) _T19_GO=1 ;; esac   # MUT-T19AGO
if [ "$_T19_GO" = 1 ]; then
  case "$TOOL" in
    Bash) : ;;
    *)
      _guard_read_one t19-input-read '(.tool_input // {}) | tojson | . + "x"'
      _T19_TI=${_gr_x%x}
      _guard_read t19-cwd-read '.cwd // ""'
      if ! reason=$(guard_check_t19_tool "$TOOL" "$_T19_TI" "${_GR:-.}"); then emit_deny "$reason"; fi   # T19-CALL # MUT-T19CALL
      ;;
  esac
fi

case "$TOOL" in
  Bash)
    _guard_read command-read '.tool_input.command // ""'
    # An EMPTY command is a fault, not an allow: Claude Code never sends one, so an empty value is only ever a
    # failed read (it cannot be told apart from "" by value). A whitespace-only command ("\n", " ", "\t") is a
    # real, non-empty value and is judged as before — the guard allows it, and $_GR already holds it trimmed.
    [ -n "$_GR_RAW" ] || _guard_fault command-read-empty
    CMD=$_GR
    # GUARD-CWD-CONFIDENCE-UNKNOWN Face C. `cwd` is a TOP-LEVEL PreToolUse field (a sibling of
    # `tool_name`), not part of `tool_input` — which is the whole reason it is trustworthy here: the
    # model authors `tool_input` and the harness authors this. Still no deny logic in the adapter:
    # it forwards a string and the core decides. Absent ⇒ empty ⇒ the core's pre-slice behaviour.
    _guard_read cwd-read '.cwd // ""'
    CWD=$_GR
    if reason=$(guard_check_command "$CMD" "$CWD"); then
      # SWAS-1295 T11 (design section 1, "the ledger"): at admission of a T10-admitted PUSH form the adapter appends the `pending` ledger line BEFORE the push runs; the write is fail-closed (a failed append denies the push). The call's own id is read only for a
      # push-shaped command (a cheap prefix test), so no other Bash call pays for the extra read. The adapter passes nothing from the environment: the core computes the key, the URL and the call-key from the clone and the call.
      case $CMD in
        'git -c core.hooksPath=/dev/null -c core.fsmonitor=false push '*)
          _guard_read tuid-read '.tool_use_id // ""'
          if ! _guard_skip_writes && ! _t11_pending "$CMD" "$CWD" "$_GR"; then   # SWAS-1488 C1: the launcher's accepted guard writes this line for a recorded session
            emit_deny "agent-guard: the push ledger could not be written, so the push is refused: the ledger records that this person's push was admitted, and a later update push may lease only an object it confirmed (SWAS-1295 T11).$(_guard_stop_pointer adapter)"
          fi ;;
      esac
      allow
    else emit_deny "$reason"; fi ;;
  Write|Edit|NotebookEdit|MultiEdit)
    # MultiEdit folded in (C5 GUARD-TOOL-COVERAGE, design §2 Part A / vet Q2): its write surface is a
    # single .tool_input.file_path (+ an edits[] array, no multi-target), the same field Edit writes,
    # so guard_check_path covers it completely — a DIFFERENT tool name reaching the SAME write route.
    _guard_read file-path-read '.tool_input.file_path // .tool_input.notebook_path // ""'
    FP=$_GR
    # SWAS-1295 T16 (design section 3, writes outside the launch toplevel, the git dir by content, the harness configuration, a hard link): the core judges the target in CONTRIBUTOR mode only; the cwd places a relative path, the launch directory (CLAUDE_PROJECT_DIR) decides the mode and the toplevel. ADD-ONLY: a pass falls through to guard_check_path.
    _guard_read t16w-cwd-read '.cwd // ""'
    if ! reason=$(guard_check_t16_path "$FP" "${_GR:-.}"); then emit_deny "$reason"; fi
    if reason=$(guard_check_path "$FP" "$PROTECTED_ROOT"); then allow; else emit_deny "$reason"; fi ;;
  Grep|Glob)
    # C5 GUARD-TOOL-COVERAGE-GREP-GLOB — the content-search family. Route the secret-TARGETING
    # spellings through guard_check_read (the same read-half-of-exfil deny the Read arm uses): a
    # path OR glob NAMING a secret file/pattern (.env, *.env, *.pem, …) is denied. HONEST RESIDUAL
    # (design §4 ★): guard_check_read matches secret FILENAMES, while Grep's `path` is a search ROOT —
    # so a directory-rooted content Grep (a path naming no secret) is NOT backstopped for SECRETS here; it is
    # a DISCLOSED residual, marked residual-family in sanctioned-commands.tsv and handed off to the
    # platform egress/FS boundary (docs/operations/runtime-guards.md). An empty field is SKIPPED so an
    # ordinary directory/cwd search stays ALLOW — only a NAMED secret target denies. Glob returns
    # filenames not content, so guarding its path/glob is defense-in-depth, not a content-exfil fix.
    # SWAS-1175 errata 8 and 9: the cwd gap is CLOSED for the SESSION STORE (not for secrets). `cwd` is a top-level
    # field of every file-tool hook input too; it is read below and forwarded, and the core judges the effective root
    # (the path, or the cwd when the path is empty), joins a relative path to the cwd as text, and refuses when the cwd is unknown.
    # SWAS-1175 task 5: the tool kind (grep or glob) is guard_check_read's third argument; Glob's `pattern` is read (Grep's is a regex and stays
    # unread); the joined path-and-glob form goes through ONE core entry, guard_check_search_join, only when the glob or pattern is non-empty. A
    # keep (the memory-root keep) is decided inside the core and only skips the store refusal: nothing here allows because of one (E2).
    case $TOOL in
      Glob) _gs_kind=glob ;;
      *) _gs_kind=grep ;;
    esac
    _guard_read grep-path-read '.tool_input.path // ""'
    RGPATH=$_GR
    _guard_read grep-glob-read '.tool_input.glob // ""'
    RGGLOB=$_GR
    RGPAT=''
    if [ "$_gs_kind" = glob ]; then
      _guard_read glob-pattern-read '.tool_input.pattern // ""'; RGPAT=$_GR   # 1175-MG3p
    fi
    # The hook input's top-level cwd, read as the Bash arm reads it (no deny logic here: the core decides). Absent => empty => the core refuses a relative input.
    _guard_read grep-cwd-read '.cwd // ""'
    _gs_cwd=$_GR   # 1175-MN4a
    # An EMPTY path searches the cwd: the effective root is judged as a given path is (a Glob whose pattern is absolute or ~-led ignores the cwd: the core says so).
    if [ -z "$RGPATH" ] && ! reason=$(guard_check_search_root "$_gs_cwd" "$PROTECTED_ROOT" "$_gs_kind" "$RGPAT"); then emit_deny "$reason"; fi   # 1175-MN4c
    if [ -n "$RGPATH" ] && ! reason=$(guard_check_read "$RGPATH" "$PROTECTED_ROOT" "$_gs_kind" "$_gs_cwd"); then emit_deny "$reason"; fi   # 1175-MN4d
    # Erratum 11 S8: a core call with no --caller gets the hook rules, so the lone glob call carries the cwd too (a relative glob is joined to it as text; an empty cwd refuses, as the root call above already did).
    if [ -n "$RGGLOB" ] && ! reason=$(guard_check_read "$RGGLOB" "$PROTECTED_ROOT" "$_gs_kind" "$_gs_cwd"); then emit_deny "$reason"; fi   # 1175-MS8e
    case $RGGLOB in
      ''|/*|'~'|'~'/*) : ;;
      *)
        _gs_gpre=${RGGLOB%%[*?[{!]*}
        _gs_gpre=${_gs_gpre%%[@+]'('*}   # 1206-RXg
        case $_gs_gpre in
          */*) _gs_graw=${_gs_gpre%/*} ;;
          *) _gs_graw='' ;;   # 1206-GN
        esac
        _gs_unesc "$_gs_graw"; _gs_graw=$_gs_u   # 1206-GB
        _gs_gin=$RGPATH/$_gs_graw   # 1206-GJ
        if [ -n "$RGPATH" ] && [ -n "$_gs_graw" ] && ! reason=$(guard_check_read "$_gs_gin" "$PROTECTED_ROOT" "$_gs_kind" "$_gs_cwd"); then emit_deny "$reason"; fi   # 1206-GP
        case $_gs_graw in
          /*|'~'|'~'/*)
            if ! reason=$(guard_check_read "$_gs_graw" "$PROTECTED_ROOT" "$_gs_kind" "$_gs_cwd"); then emit_deny "$reason"; fi ;;   # 1206-GR
        esac ;;
    esac
    # An absolute or ~-led Glob pattern: its root is the text up to the last "/" before the first glob character (trailing "/" stripped by the
    # core), judged by guard_check_read with kind glob; the rest is the remainder joined to that root. A relative pattern joins path + "/" + pattern.
    # SWAS-1206: a relative Glob pattern's literal prefix has its own call (the relative arm below), so has a relative Grep glob's (the case above); every prefix call also judges the prefix with its escapes removed.
    _gs_jroot=$RGPATH; _gs_jpat=$RGPAT; _gs_soft=''
    case $RGPAT in
      /*|'~'|'~'/*)
        _gs_pre=${RGPAT%%[*?[{!]*}
        case $_gs_pre in
          */*) _gs_praw=${_gs_pre%/*} ;;
          *) _gs_praw=$_gs_pre ;;
        esac
        _gs_prem=${RGPAT#"$_gs_praw"}
        _gs_prem=${_gs_prem#/}
        case $_gs_praw in
          '') _gs_proot=/ ;;
          *) _gs_proot=$_gs_praw ;;
        esac
        _gs_soft=soft   # the tool ignores the cwd for this pattern: a cwd that is not absolute is not a refusal here (the core reads the fifth argument)
        if ! reason=$(guard_check_read "$_gs_proot" "$PROTECTED_ROOT" glob "$_gs_cwd" "$_gs_soft"); then emit_deny "$reason"; fi   # 1175-MG3r
        _gs_unesc "$_gs_praw"
        if [ "$_gs_u" != "$_gs_praw" ] && ! reason=$(guard_check_read "$_gs_u" "$PROTECTED_ROOT" glob "$_gs_cwd" "$_gs_soft"); then emit_deny "$reason"; fi   # 1206-AB
        _gs_xpre=${_gs_pre%%[@+]'('*}
        if [ "$_gs_xpre" != "$_gs_pre" ]; then
          case $_gs_xpre in
            */*) _gs_xraw=${_gs_xpre%/*} ;;
            *) _gs_xraw=$_gs_xpre ;;
          esac
          _gs_unesc "$_gs_xraw"; _gs_xdir=$_gs_u
          case $_gs_xdir in
            '') _gs_xdir=/ ;;
          esac
          if ! reason=$(guard_check_read "$_gs_xdir" "$PROTECTED_ROOT" glob "$_gs_cwd" "$_gs_soft"); then emit_deny "$reason"; fi   # 1206-RXa
        fi
        _gs_jroot=$_gs_proot; _gs_jpat=$_gs_prem ;;
      ?*)
        _gs_rpre=${RGPAT%%[*?[{!]*}
        _gs_rpre=${_gs_rpre%%[@+]'('*}   # 1206-RXr
        case $_gs_rpre in
          */*) _gs_rraw=${_gs_rpre%/*} ;;
          *) _gs_rraw='' ;;   # 1206-RN
        esac
        if ! _ss_cap "$_gs_rraw" && ! reason=$(_ss_refuse "$_ss_r"); then emit_deny "$reason"; fi   # 1206-RC
        _gs_unesc "$_gs_rraw"; _gs_rraw=$_gs_u   # 1206-RB
        _gs_rin=$_gs_rraw
        if [ -n "$RGPATH" ]; then _gs_rin=$RGPATH/$_gs_rraw; fi   # 1206-RJ
        if [ -n "$_gs_rraw" ] && ! reason=$(guard_check_read "$_gs_rin" "$PROTECTED_ROOT" glob "$_gs_cwd"); then emit_deny "$reason"; fi   # 1206-RP
        case $_gs_rraw in
          /*|'~'|'~'/*)
            if [ -n "$RGPATH" ] && ! reason=$(guard_check_read "$_gs_rraw" "$PROTECTED_ROOT" glob "$_gs_cwd"); then emit_deny "$reason"; fi ;;   # 1206-RR
        esac ;;
    esac
    if [ -n "$_gs_jpat" ] && ! reason=$(guard_check_search_join "$_gs_jroot" "$_gs_jpat" "$_gs_kind" "$_gs_cwd" "$_gs_soft"); then emit_deny "$reason"; fi   # 1175-MJ2
    if [ -n "$RGGLOB" ] && ! reason=$(guard_check_search_join "$RGPATH" "$RGGLOB" "$_gs_kind" "$_gs_cwd"); then emit_deny "$reason"; fi   # 1175-MJ1
    allow ;;
  Read)
    _guard_read file-path-read '.tool_input.file_path // ""'
    FP=$_GR
    # SWAS-1175 errata 8 and 9: the hook input's top-level cwd, forwarded as the fourth argument (a relative or ~-led file_path is joined to it as text).
    _guard_read read-cwd-read '.cwd // ""'
    # MEDIUM-1: pass PROTECTED_ROOT so the read-side hardlink-alias check uses the authoritative root.
    if reason=$(guard_check_read "$FP" "$PROTECTED_ROOT" read "$_GR"); then allow; else emit_deny "$reason"; fi ;;   # 1175-MN4b
  mcp__*)
    POL="$_GUARD_HDIR/../mcp-policy.json"
    AL=""; OV=""
    if [ -f "$POL" ]; then
      # A policy that cannot be read is a fault, never "no allowlist / no overrides".
      AL=$(jq -r '.allow[]? // empty' "$POL" 2>/dev/null) || _guard_fault mcp-policy
      OV=$(jq -r '(.classOverride // {}) | to_entries[] | "\(.key)=\(.value)"' "$POL" 2>/dev/null) || _guard_fault mcp-policy
    fi
    if reason=$(guard_check_mcp "$TOOL" "$AL" "$OV"); then allow; else emit_deny "$reason"; fi ;;
  Skill)
    _guard_read skill-read '.tool_input.skill // .tool_input.name // ""'
    SK=$_GR
    # guard_check_skill ALWAYS prints a token first (`allow`, `ask` or `deny`), so an empty token is a failed fork.
    v=$(guard_check_skill "$SK") || _guard_fault skill-check
    tok=${v%%"$_T5_NL"*}   # the first line (was `head -n1`: no program runs for it)
    [ -n "$tok" ] || _guard_fault skill-token
    reason=$(printf '%s' "$v" | "$_U_SED" -n '2,$p')
    case "$tok" in
      ask)  emit_ask "$reason" ;;
      deny) emit_deny "$reason" ;;
      *)    allow ;;
    esac ;;
  *)
    allow ;;
esac
