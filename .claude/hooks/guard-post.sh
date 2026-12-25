#!/bin/sh
# guard-post.sh — Claude PostToolUse adapter over guard-core.sh (SWAS-1295 T11): the push ledger's CONFIRMATION.
# What it changes: appends ONE `confirmed` line to the push ledger (~/.sparkwright/clones/<key>/pushed, the file the PreToolUse adapter guard.sh writes `pending` lines to) when, and only when, the Bash call that just ran is the exact
#   T10-admitted push the PreToolUse adapter recorded as pending (same call-key: the tool_use_id and the command) and its stdout, read from the PostToolUse event, is the confirming `git push --porcelain` shape: a `To` line equal to
#   the agreed remote URL (userinfo stripped on both sides), exactly ONE ref line `<flag><TAB><from>:refs/heads/<B><TAB><summary>` (flag `*` and `[new branch]` for a create; flag space or `+` and a summary whose new abbreviated object
#   name is a prefix of the pending object for an update; <from> is HEAD or refs/heads/<src>), and a closing `Done` line with nothing after it. Of two pending lines that share a call-key the NEWEST is the one confirmed. It reads
#   no reflog and no remote-tracking ref. On a `To` URL that is not the agreed one it also prints a PostToolUse alert (a block decision whose reason starts `agent-guard ALERT`) and confirms nothing. It writes nothing else: no
#   repository file, no setting, no deny.
# Guardrails: it never denies and never blocks (the tool already ran): every path exits 0, and a fault, a missing jq or git, an unreadable input or an unfamiliar output leaves the line PENDING, which only ever withholds a
#   later update-push admission (fail closed on the side that can only refuse). It runs on a FIXED PATH of system directories (no inherited entry), resolves jq and git from it, and takes nothing from the environment: the
#   ledger key, the agreed URL and the call-key are computed here from the clone and the event. The appends go through the core's one ledger writer (guard-core.sh, the T11 block; named there alone, which the battery's T11 static cell checks): validated positional arguments, a symlinked or non-regular ledger
#   refused, umask 077, a mkdir lock with a stale break. Only this adapter and guard.sh reach the writer; G26 in the core denies any agent command that names either adapter or the core. It is registered by the person in
#   the project's settings (PostToolUse, matcher Bash); this repository's settings are not edited by the task that added it (SWAS-1295 T28 registers it, additively). A harness with no PostToolUse event that carries the
#   stdout never confirms, so it never gets an update form.
# SWAS-1295 T18 adds one more write, for EVERY tool the registration sends it: in contributor mode a planted gitlink (T17's test) appends a gitlink-seen line to the clone's marks file (the ledger's own lock and writer) and prints the alert; the next PreToolUse refuses every call while the mark stands.
set -u
trap 'exit 0' EXIT
unset CDPATH IFS ENV BASH_ENV GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_NAMESPACE GIT_CEILING_DIRECTORIES
# A fixed PATH [E: the build pins the platform's system directories; guard.sh's T5 block derives its clean PATH from the inherited one, and T18 may share it]. A jq or git outside these directories means no confirmation.
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin; export PATH
_GUARD_FAULTED=''
_guard_usr1() { _GUARD_FAULTED=yes; exit 0; }
trap '_guard_usr1' USR1
_GUARD_USR1=1
case $0 in */*) _GUARD_HDIR=${0%/*} ;; *) _GUARD_HDIR=. ;; esac
_GUARD_DR_ARG=''; case ${1-} in --data-root) _GUARD_DR_ARG=${2-} ;; esac   # SWAS-1488 C1: the one root argument (a path, never from the environment); guard_data_root_pick honours it only for a copy under accepted.<sha>/
_T5_GIT=$(command -v git 2>/dev/null) || _T5_GIT=''
_T5_JQ=$(command -v jq 2>/dev/null) || _T5_JQ=''
case $_T5_GIT in /*) : ;; *) exit 0 ;; esac
case $_T5_JQ in /*) : ;; *) exit 0 ;; esac
jq() { "$_T5_JQ" "$@"; }
_U_DATE=/bin/date
[ -x "$_U_DATE" ] || _U_DATE=$(command -v date 2>/dev/null) || exit 0
. "$_GUARD_HDIR/guard-core.sh" || exit 0   # CODE root: this copy's own `_GUARD_HDIR/../..`, derived (SWAS-1488 C1)
guard_data_root_pick "$_GUARD_HDIR" "$_GUARD_DR_ARG"   # SWAS-1488 C1, E4: the DATA root; with no honoured argument it is `_GUARD_HDIR/../..` as before
PROTECTED_ROOT=$(CDPATH='' cd "$_GUARD_DATA_ROOT" 2>/dev/null && pwd -P || printf '')

INPUT=$(cat) || exit 0
# _gp_read <jq expression>: one read of the event into $_gp_v; any failure ends the run (the line stays pending).
_gp_read() { _gp_v=$(printf '%s' "$INPUT" | jq -r "$1" 2>/dev/null) || exit 0; }
_gp_read '.tool_name // ""'
TOOLN=$_gp_v
_gp_read '.cwd // ""'
CWD=$_gp_v
# SWAS-1295 T18 (design section 3, PostToolUse gitlink surfacing): after EVERY tool call in CONTRIBUTOR mode, T17's gitlink test runs with the same hardened git; a hit surfaces the fixed alert as a block decision and writes the gitlink-seen mark (the next PreToolUse refuses every call while it stands). Only the registration's matcher decides which tools reach this adapter (T28, additive).
if guard_post_gitlink "$CWD"; then   # T18-CALL # MUT-T18PCALL
  printf '{"decision":"block","reason":"%s"}\n' "$_T18_ALERT"
  printf '%s\n' "$_T18_ALERT" >&2 || :
  exit 0
fi
[ "$TOOLN" = Bash ] || exit 0
_gp_read '.tool_input.command // ""'
CMD=$_gp_v
case $CMD in 'git -c core.hooksPath=/dev/null -c core.fsmonitor=false push '*) : ;; *) exit 0 ;; esac
_gp_read '.tool_use_id // ""'
TUID=$_gp_v
# The stdout: tool_response.stdout, else .output, or the response itself when it is a bare string [E: the harness's field names are read from its documented PostToolUse shape; the battery cannot run a live harness].
_gp_read '.tool_response | if type == "string" then . elif type == "object" then (.stdout // .output // "") | if type == "string" then . else "" end else "" end'
OUT=$_gp_v

# SWAS-1488 C1: the project-registered copy ALWAYS judges (the gitlink alert above stays); when the launcher recorded this session, the accepted copy writes the `confirmed` line, so this copy skips ONLY that write. A missing line withholds a later update push, the safe direction.
_gp_read '(.session_id // "") | if type == "string" then . else "" end'
SID=$_gp_v
if [ -z "$_GUARD_HONOURED" ] && guard_launched_has "$PROTECTED_ROOT" "$SID"; then exit 0; fi
_gp_rc=0
guard_post_confirm "$CMD" "$CWD" "$TUID" "$OUT" || _gp_rc=$?
if [ "$_gp_rc" = 2 ]; then
  printf '{"decision":"block","reason":"%s"}\n' "$_T11_ALERT"
  printf '%s\n' "$_T11_ALERT" >&2 || :
fi
exit 0
