#!/bin/sh
# new.sh — `sparkwright new`: one command, five questions, from a kit checkout to an incepted project.
#   sh scripts/new.sh <dest-dir> [--stack S] [--team team] [--agent-login L] [--approver L]... [--board md|jira] [--harness H[,H...]] [--name N] [--noninteractive] [--selftest]
# It wraps adopter-export and incept and never forks them: export, toolchain check, incept, preflight, in that order. Interactive by default
# (it asks only what the flags left open); with --noninteractive the five flags and --agent-login are required. Exit: 0 ok · 1 a step failed (its stop line is
# printed) · 2 usage or a refused answer (nothing was written). POSIX sh; dash-clean.
# What it changes: Creates <dest-dir> through adopter-export.sh, then incepts it in place through incept.sh (which stamps .kit/dials.conf from the --agent-login and --approver values new passes); appends an "Owed from Inception" section to <dest-dir>/CLAUDE.md; never writes inside the kit checkout, writes no dial itself, never asks for, reads or stores a tracker token.
# Guardrails: Every answer is checked against the registries incept uses (profiles/, adapters/, the board and team sets) before any step; each answer is passed to a step as one quoted argument (never a command string, never eval); never passes --allow-nested; the one-account fallback (--one-account, --team solo, or the answer 1, solo or one-account) is refused before step 1 because new has no terminal step, and the refusal names sh scripts/sparkwright one-account; a failed step prints its stop line and no later step runs; each step's own output is shown in full, never filtered.
set -eu

ROOT=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)

usage() { echo "usage: new.sh <dest-dir> [--stack S] [--team team] [--agent-login L] [--approver L]... [--board md|jira] [--harness H[,H...]] [--name N] [--noninteractive] [--selftest]" >&2; exit 2; }
die2() { printf '%s\n' "new: $1" >&2; exit 2; }
reqval() { [ "$1" -ge 2 ] || die2 "$2 requires a value"; }
safe() {  # an answer echoed back never carries a control, bidi or zero-width character
  if has_format_char "$1"; then printf '%s' "(an answer with bidi or zero-width characters)"; return 0; fi
  printf '%s' "$1" | tr -d '[:cntrl:]' | cut -c1-60
}

# The registries incept validates against: profiles/ (stacks) and adapters/ (harnesses), derived from the directories, never a second list.
known_stacks() { for _d in "$ROOT"/profiles/*/; do [ -d "$_d" ] && printf '%s ' "$(basename "$_d")" || true; done; }
known_harnesses() { for _d in "$ROOT"/adapters/*/; do [ -f "${_d}adapter.json" ] && printf '%s ' "$(basename "$_d")" || true; done; }
in_list() {  # <space-separated list> <item> -> 0 iff the item is a whole word of the list (an empty or spaced item never is)
  case "$2" in ''|*[[:space:]]*) return 1 ;; esac
  case " $1 " in *" $2 "*) return 0 ;; esac
  return 1
}
# new runs from an un-incepted kit tree (the dev repo or a public-mirror checkout; the mirror carries none of incept's kit-internal markers, so those are not the test):
# the root CLAUDE.md is the principles document, no ENGINEERING-PRINCIPLES.md exists yet, and the root is a git work tree (adopter-export archives HEAD).
is_kit_source() {
  [ ! -e "$ROOT/ENGINEERING-PRINCIPLES.md" ] || return 1
  [ -f "$ROOT/CLAUDE.md" ] && grep -q "Engineering Principles & Definition of Done" "$ROOT/CLAUDE.md" 2>/dev/null || return 1
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1
}
# Bidi and zero-width format characters (U+200B-200F, U+202A-202E, U+2066-2069), matched as UTF-8 byte sequences built at run time.
fmt_char() {  # <1-14> -> the UTF-8 bytes of one such character (a constant format per sequence)
  case "$1" in
    1) printf '\342\200\213' ;; 2) printf '\342\200\214' ;; 3) printf '\342\200\215' ;; 4) printf '\342\200\216' ;; 5) printf '\342\200\217' ;;
    6) printf '\342\200\252' ;; 7) printf '\342\200\253' ;; 8) printf '\342\200\254' ;; 9) printf '\342\200\255' ;; 10) printf '\342\200\256' ;;
    11) printf '\342\201\246' ;; 12) printf '\342\201\247' ;; 13) printf '\342\201\250' ;; 14) printf '\342\201\251' ;;
  esac
}
has_format_char() {  # <string> -> 0 iff it holds one
  for _hi in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do
    _hb=$(fmt_char "$_hi")
    [ -n "$_hb" ] || continue   # an empty needle would match everything
    case "$1" in *"$_hb"*) return 0 ;; esac
  done
  return 1
}
# The dest is refused when it resolves, physically, to the kit checkout or under it: the deepest existing parent is resolved (symlinks, a /tmp that is /private/tmp), and a parent whose
# git work tree root is the kit root is refused too (that covers a case-folding filesystem).
dest_inside_kit() {
  _dp=$DEST
  while [ ! -d "$_dp" ]; do _dp=$(dirname "$_dp"); done
  _dreal=$(CDPATH='' cd -P "$_dp" 2>/dev/null && pwd -P) || return 0   # cannot resolve: refuse
  _kreal=$(CDPATH='' cd -P "$ROOT" 2>/dev/null && pwd -P) || return 0
  case "$_dreal/" in "$_kreal"/*) return 0 ;; esac
  _dtop=$(git -C "$_dreal" rev-parse --show-toplevel 2>/dev/null) || _dtop=""
  if [ -n "$_dtop" ]; then
    _dtop=$(CDPATH='' cd -P "$_dtop" 2>/dev/null && pwd -P) || return 0
    [ "$_dtop" != "$_kreal" ] || return 0
  fi
  return 1
}

check_stack() { in_list "$(known_stacks)" "$STACK" || die2 "unknown stack '$(safe "$STACK")' (one of: $(known_stacks))"; }
refuse_one_account() {  # the fallback needs a person at a terminal; new has none, so it is refused before any step
  die2 "the one-account fallback is not available in new (new has no terminal step). Run new with --agent-login <login>, then, as the step after new finishes, run sh scripts/sparkwright one-account --agent-login <your login> at a terminal. Nothing was written."
}
check_team() { case "$TEAM" in team) : ;; solo) refuse_one_account ;; *) die2 "--team is team (got '$(safe "$TEAM")')" ;; esac; }
check_login_arg() {  # <what> <value>: one login travels to incept as one argument, so it has no space, control, bidi or zero-width character; incept judges the login itself
  case "$2" in ''|*[[:space:][:cntrl:]]*) die2 "$1 needs a login with no spaces or control characters (got '$(safe "$2")')" ;; esac
  if has_format_char "$2"; then die2 "$1 has a bidi or zero-width character"; fi
}
add_approver() {  # <login>: the approvers are kept one per line
  check_login_arg "--approver" "$1"
  if [ -n "$APPROVERS" ]; then APPROVERS="$APPROVERS
$1"; else APPROVERS=$1; fi
}
check_board() { case "$BOARD" in md|jira) : ;; *) die2 "the board is md or jira (got '$(safe "$BOARD")'); other boards stay on incept" ;; esac; }
check_harness() {
  _kh=$(known_harnesses)   # read once, before set -f: its glob must expand
  case "$HARNESS" in ''|*[[:space:]]*) die2 "the harness is a comma list, no spaces, of: $_kh" ;; esac
  _hl=$(printf '%s' "$HARNESS" | tr ',' ' '); _hn=0
  set -f
  for _h in $_hl; do
    in_list "$_kh" "$_h" || die2 "unknown harness '$(safe "$_h")' (one of: $_kh)"
    _hn=$((_hn + 1))
  done
  set +f
  [ "$_hn" -gt 0 ] || die2 "the harness is a comma list of: $_kh"
}
check_name() {
  case "$NAME" in
    *[[:cntrl:]]*) die2 "the project name has control characters (newline or control bytes)" ;;
    *[![:space:]]*) has_format_char "$NAME" && die2 "the project name has a bidi or zero-width character"; : ;;
    *) die2 "the project name is required" ;;
  esac
}
check_given() {  # every value a flag already supplied
  [ -z "$STACK" ] || check_stack
  [ -z "$TEAM" ] || check_team
  [ -z "$BOARD" ] || check_board
  [ -z "$HARNESS" ] || check_harness
  [ -z "$NAME" ] || check_name
}
require_flags() {  # --noninteractive: all five and the agent login, or exit 2 naming the one that is missing
  [ -n "$STACK" ] || die2 "--noninteractive requires --stack"
  [ -n "$TEAM" ] || die2 "--noninteractive requires --team"
  [ -n "$BOARD" ] || die2 "--noninteractive requires --board"
  [ -n "$HARNESS" ] || die2 "--noninteractive requires --harness"
  [ -n "$NAME" ] || die2 "--noninteractive requires a non-empty --name"
  [ -n "$AGENT_LOGIN" ] || die2 "--noninteractive requires --agent-login"
}

# The agent-account question (docs/adoption/vc-hosts.md, Solo or team): the answer is the agent's own forge login. The answers 1, solo and one-account
# ask for the fallback, which needs a person at a terminal, so they are refused here and the verb is named.
agent_login_from_answer() {  # <typed answer> -> AGENT_LOGIN, or exit 2
  _al=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
  case "$_al" in 1|solo|one-account) refuse_one_account ;; esac
  check_login_arg "the agent login" "$1"
  AGENT_LOGIN=$1
}
ask() {  # <question> <default> -> ANS. Prints "Question [default]: "; Enter or end of input takes the default
  if [ -n "$2" ]; then printf '%s [%s]: ' "$1" "$2"; else printf '%s: ' "$1"; fi
  ANS=""; read -r ANS || :
  [ -n "$ANS" ] || ANS=$2
}
prompt_answers() {  # the five questions of the design, in order, the account question now asking the agent's login and then the approvers; a flag that is already set is not asked again
  if [ -z "$STACK" ]; then ask "Which stack? ($(known_stacks))" typescript-node; STACK=$ANS; check_stack; fi
  [ -n "$TEAM" ] || TEAM=team
  if [ -z "$AGENT_LOGIN" ]; then
    ask "What is the agent account's forge login (the account the agent works under)" ""
    agent_login_from_answer "$ANS"
    if [ -z "$APPROVERS" ]; then
      ask "Approver logins, space-separated (Enter for none)" ""
      set -f
      for _ap in $ANS; do add_approver "$_ap"; done
      set +f
    fi
  fi
  if [ -z "$BOARD" ]; then ask "Board: markdown or Jira? (md/jira)" md; BOARD=$ANS; check_board; fi
  if [ -z "$HARNESS" ]; then ask "Which harness(es)? (comma-separated, one or more of $(known_harnesses))" claude-code; HARNESS=$ANS; check_harness; fi
  [ -n "$NAME" ] || { ask "Project name?" ""; NAME=$ANS; }   # MUT-SIXTH
  check_name
}

# --- the four steps (design section 4) ---
stop_line() {  # <n> -> the one line printed when step n fails
  case "$1" in
    1) printf '%s\n' "Stopped at step 1 of 4 (export). Nothing was written to $DEST." ;;
    2) printf '%s\n' "Stopped at step 2 of 4 (toolchain). $DEST holds only the export; delete it, install what preflight lists above, then run new again." ;;
    3) printf '%s\n' "Stopped at step 3 of 4 (incept). $DEST holds the export but is not incepted. Fix the line above, then delete $DEST and run new again." ;;
    4) if [ "$OWED_APPENDED" -eq 1 ]; then printf '%s\n' "What is still owed is listed in $DEST/CLAUDE.md under \"## Owed from Inception\"."; fi
       printf '%s\n' "Stopped at step 4 of 4 (preflight). The project is incepted at $DEST. Fix what preflight lists above, then run it there again." ;;
  esac
}
run_step() {  # <n> <label> <function>: banner, run, and on failure the stop line and exit 1
  printf '%s\n' "Step $1 of 4: $2"
  if "$3"; then return 0; fi
  stop_line "$1" >&2
  exit 1   # MUT-CONTINUE
}
need_dest() { [ -d "$DEST" ] || { printf '%s\n' "new: $DEST does not exist (the earlier step wrote nothing)" >&2; return 1; }; }
run_export() { ( cd "$ROOT" && sh scripts/adopter-export.sh "$DEST" --profile "$STACK" ); }
# The pre-push guard is installed by incept, so before incept preflight may refuse on the guard alone: that is expected and does not stop new.
# Any other refusal (a MISS line for a tool, the runtime floor) stops it. The refusal is read from the output, so the output is captured and shown first.
guard_only() {  # <preflight output> -> 0 iff the only refusal is the pre-push guard's
  printf '%s\n' "$1" | grep -q '^  MISS pre-push guard' || return 1
  if printf '%s\n' "$1" | grep -v '^  MISS pre-push guard' | grep -q '^  MISS '; then return 1; fi
  if printf '%s\n' "$1" | grep -q 'ERROR: unsupported runtime'; then return 1; fi
  return 0
}
run_toolchain() {
  need_dest || return 1
  _tc_rc=0
  _tc_out=$( cd "$DEST" && sh scripts/preflight.sh --stack "$STACK" --boundary-advisory 2>&1 ) || _tc_rc=$?
  printf '%s\n' "$_tc_out"
  [ "$_tc_rc" -ne 0 ] || return 0
  if guard_only "$_tc_out"; then return 0; fi   # MUT-GUARDONLY
  return 1
}
run_incept() {
  need_dest || return 1
  # Every value is one quoted argument: the login and each approver are added to the argv one at a time (never a command string, never eval).
  set -- --noninteractive --name "$NAME" --intent-owner "[owed]" --stack "$STACK" --team "$TEAM" --backlog "$BOARD" --harness "$HARNESS" --agent-login "$AGENT_LOGIN"   # MUT-NEWDROPLOGIN
  _oldifs=$IFS; IFS='
'
  set -f
  for _ap in $APPROVERS; do set -- "$@" --approver "$_ap"; done
  set +f
  IFS=$_oldifs
  ( cd "$DEST" && sh scripts/incept.sh "$@" )   # MUT-DIAL
}
# A boundary or egress FAIL is owed, not a stop (SWAS-881); a MISS, the runtime floor and any other refusal still exit 1.
run_final_preflight() {
  need_dest || return 1
  ( cd "$DEST" && sh scripts/preflight.sh --stack "$STACK" --boundary-advisory ) || return 1   # MUT-STEP4ADV MUT-STEP4RC
}

# --- the owed list (design section 5): printed at the end and appended to the project's CLAUDE.md ---
owed_items() {
  printf '%s\n' "- Intent owner: stamped as [owed] in README.md and CLAUDE.md (it seeds no CODEOWNERS rule); a person names the real owner."
  printf '%s\n' "- CI platform: github, the default; change it only on purpose."
  printf '%s\n' "- Mode: lean, the default (incept --mode)."   # not incept's stamped field name: this list is appended to CLAUDE.md, and only incept may name that field (mode-enforcement-blind)
  printf '%s\n' "- Operator fluency: undeclared; the agent drafts it in docs/inception-draft/PROJECT-CLAUDE.md (CLAUDE.md §3) once the owner states it; a person pastes it into CLAUDE.md."   # MUT-OWED
  printf '%s\n' "- Database archetype: the stack's default; strip or keep the database to match the project."
  printf '%s\n' "- Deploy target: choose one (docs/adoption/DEPLOYMENT-ENVIRONMENT.md)."
  printf '%s\n' "- Charter: the agent writes docs/inception-draft/PROJECT-CLAUDE.md from the owner's words (problem, vision, success metrics, scope); a person pastes what is right into CLAUDE.md §1 and deletes docs/inception-draft/. The guard refuses the agent's own write to CLAUDE.md; later edits go through a dev clone and a PR."
  printf '%s\n' "- ADR-000: record the real stack decision and its fit rationale in docs/architecture/ADR-000-stack.md."
  printf '%s\n' "- Harness fit: record why the chosen harness fits."
  printf '%s\n' "- Roles: the agent drafts them in docs/inception-draft/PROJECT-CLAUDE.md (CLAUDE.md §4); a person pastes them into CLAUDE.md."
  printf '%s\n' "- Autonomy tiers: the agent drafts them in docs/inception-draft/PROJECT-CLAUDE.md (CLAUDE.md §3); a person pastes them into CLAUDE.md."
  printf '%s\n' "- SLO: the agent drafts the SLO and error-budget posture in docs/inception-draft/PROJECT-CLAUDE.md (CLAUDE.md §3); a person pastes it into CLAUDE.md."
  case "$NEW_ORIGIN$NEW_SECSTATE" in   # origin and the stamped file decide the line (SWAS-1094); the URL is never printed
    presentb) printf '%s\n' "- SECURITY.md: names your origin's GitHub repository as its channel; enable private vulnerability reporting on it (Settings -> Code security)." ;;
    presenta) printf '%s\n' "- SECURITY.md: origin is set but is not a GitHub repository incept could read; put a real contact in SECURITY.md (a security mailbox, or your forge's private reporting)." ;;
    presentc) printf '%s\n' "- SECURITY.md: check that SECURITY.md names your project's own disclosure channel; incept left it alone (its LEFT ALONE note says why)." ;;
    *) printf '%s\n' "- SECURITY.md: add the real disclosure channel once the repository exists (there is no origin yet)." ;;
  esac
  # new always incepts a team project now (the one-account fallback is refused before step 1), so the protection line is always the team line.
  printf '%s\n' "- Branch protection: once the repository and its first CI run exist, a person runs sh scripts/branch-protection-apply.sh --replace --team on an unprotected main, in a real terminal, with an admin credential (docs/operations/forge-identity-switch.md, step 5). Without --team a team repository gets the solo profile."   # MUT-TEAMPROT
  printf '%s\n' "- Relaunch: start the agent session with the line incept printed above (\"Start your agent session here\")."
  printf '%s\n' "- Agent forge account: give the agent its own limited forge account (docs/operations/forge-identity-switch.md)."
  # SWAS-1089: when a name on the guard's first-push environment list is set in this run (incept's own seam answers, from the one list it holds), the guard declines the agent's push and a person makes it.
  _fp_rc=0
  _fp_names=$(sh "$DEST/scripts/incept.sh" __listed-names 2>/dev/null) || _fp_rc=$?   # a failed seam must not end new part-way (set -e); it reads as "could not be read"
  if [ "$_fp_rc" -ne 0 ]; then
    _fp_mid="the agent commits the baseline after the person's paste; whether the guard admits the agent's first push could not be read, so if the push is declined with \"the environment check failed\", a person pushes it from their own terminal with git push origin main, and the agent reads it back with git ls-remote --heads origin main."
  elif [ -n "$_fp_names" ]; then   # MUT-FIRSTPUSHCOND
    _fp_mid="the agent commits the baseline after the person's paste; then a person pushes it from their own terminal, from a shell without ${_fp_names} set, with git push origin main (the guard declines the agent's first push when this session carries a name on its environment list; see the line under \"Start your agent session here\" above), and the agent reads it back with git ls-remote --heads origin main."
  else
    _fp_mid="the agent commits the baseline after the person's paste, pushes it with git push origin main and reads it back with git ls-remote --heads origin main (the guard admits this first push)."
  fi
  case "$NEW_ORIGIN" in
    present) printf '%s\n' "- First push: origin is set; $_fp_mid Until then, while any agent-boundary part is off, preflight cannot read the declaration on origin's default branch and reports it UNVERIFIED." ;;
    *) printf '%s\n' "- First push: a person creates the project's empty repository on your forge and adds it as origin; $_fp_mid Until then, while any agent-boundary part is off, preflight reports the declaration UNTRUSTED (no origin remote)." ;;   # MUT-FIRSTPUSH
  esac
  printf '%s\n' "- Agent boundary: if sh scripts/preflight.sh prints any FAIL boundary or FAIL egress line, follow its Fix or Remedy line (a person acts, for example merging the user-level block into ~/.claude/settings.json, or declares an opt-out in .kit/boundary-optout.conf), then re-run it to confirm. From the agent's shell, run it with no cd from the project root, or as cd <absolute project root> && sh scripts/preflight.sh; never cd ~/... or a variable, which the guard does not follow."   # MUT-BOUNDARYOWED
  if [ "$BOARD" = jira ]; then
    printf '%s\n' "- Tracker conf: set base_url and project in .kit/tracker.conf, and fill the minimum day-one rows of JIRA-SETUP.md."
    printf '%s\n' "- Tracker secrets: A person sets KIT_TRACKER_USER and KIT_TRACKER_TOKEN as repository Actions secrets (and in their own shell, if they use one). See JIRA-SETUP.md, minimum day-one rows. The agent does not set them."
    printf '%s\n' "- Waiver row: once tracker-board-gates is bound as a required check, backlog-presence and loop-state step aside and no row is owed. Where branch protection cannot be set (for example a free-plan private repository) a person fills [owner] and [security-owner] on the board-governance row of WAIVER-REGISTER.md instead (the agent may propose the text; the guard refuses its write to that file)."
    printf '%s\n' "- Required check: bind tracker-board-gates to branch protection before the first PR; that bind is what lets the board gates step aside."
  fi
}
read_origin_state() {  # SWAS-1094: offline, once, after incept. Sets NEW_ORIGIN (absent|present) and, with origin present, NEW_SECSTATE (a|b|c) from the SECURITY.md incept wrote. Exit status and grep -q/cmp -s only: the origin URL and the file's content are never printed.
  NEW_ORIGIN=absent; NEW_SECSTATE=a
  if git -C "$DEST" remote get-url origin >/dev/null 2>&1; then NEW_ORIGIN=present; fi   # MUT-ORIGIN
  [ "$NEW_ORIGIN" = present ] || return 0
  _sf="$DEST/SECURITY.md"
  if grep -qF '**Channel repo:** `[owner/repo]`' "$_sf" 2>/dev/null; then NEW_SECSTATE=a   # MUT-SECSTATE
  elif grep -qF '**Channel repo:**' "$_sf" 2>/dev/null && ! cmp -s "$_sf" "$ROOT/SECURITY.md"; then NEW_SECSTATE=b   # MUT-SECCMP
  else NEW_SECSTATE=c
  fi
}
append_owed() {  # the owed list into <dest>/CLAUDE.md; never through a symlink
  _ao="$DEST/CLAUDE.md"
  [ -f "$_ao" ] && [ ! -L "$_ao" ] || return 1
  { printf '\n## Owed from Inception\n\n'; printf '%s\n' "Written by sparkwright new: what it chose for you, and what a person still owes."; owed_items; } >> "$_ao"
}
print_owed() {
  if [ "$OWED_APPENDED" -eq 1 ]; then
    printf '\n%s\n' "Owed from Inception (also in $DEST/CLAUDE.md under \"## Owed from Inception\"):"
  else
    printf '\n%s\n' "Owed from Inception:"
  fi
  owed_items
}

# --- the selftest: cells N1-N11 of the design and their mutants ---
SELFTEST_BAD=0; SELFTEST_QUIET=0; SEQ=0
chk() {  # <0 ok | 1 bad> <message>
  if [ "$1" -eq 0 ]; then
    [ "$SELFTEST_QUIET" -eq 1 ] || echo "PASS: $2"
  else
    SELFTEST_BAD=$((SELFTEST_BAD + 1))
    [ "$SELFTEST_QUIET" -eq 1 ] || echo "FAIL: $2"
  fi
}
has() { case "$OUT" in *"$1"*) chk 0 "$2" ;; *) chk 1 "$2 (missing: $1)" ;; esac; }
hasnt() { case "$OUT" in *"$1"*) chk 1 "$2 (found: $1)" ;; *) chk 0 "$2" ;; esac; }
show_out() {  # the first 15 lines of the last run, indented, control characters stripped (kept bounded)
  [ "$SELFTEST_QUIET" -eq 1 ] || printf '%s\n' "$OUT" | head -n 15 | tr -d '\000-\010\013-\037\177' | sed 's/^/    | /'
}
rc_is() { if [ "$RC" -eq "$1" ]; then chk 0 "$2"; else chk 1 "$2 (rc $RC, wanted $1)"; show_out; fi; }
g() { git -c user.name=new-selftest -c user.email=new-selftest@invalid -c commit.gpgsign=false -c init.defaultBranch=main -c core.hooksPath=/dev/null "$@"; }   # every selftest git call sets its own identity and config
file_has() { if grep -qF -- "$2" "$1" 2>/dev/null; then chk 0 "$3"; else chk 1 "$3 (missing: $2)"; fi; }
exists() { if [ -e "$1" ]; then chk 0 "$2"; else chk 1 "$2 (absent: $1)"; fi; }
absent() { if [ -e "$1" ]; then chk 1 "$2 (present: $1)"; else chk 0 "$2"; fi; }
has_line() { if printf '%s\n' "$OUT" | grep -qxF -- "$1"; then chk 0 "$2"; else chk 1 "$2 (missing line: $1)"; fi; }   # <exact line> <msg>: a whole-line test of OUT
file_has_line() { if grep -qxF -- "$2" "$1" 2>/dev/null; then chk 0 "$3"; else chk 1 "$3 (missing line: $2)"; fi; }   # <file> <exact line> <msg>
file_hasnt() { if [ -f "$1" ] && ! grep -qF -- "$2" "$1" 2>/dev/null; then chk 0 "$3"; else chk 1 "$3 (found: $2, or no file: $1)"; fi; }   # <file> <needle> <msg>: a missing file fails
line_of() { LINE=$(printf '%s\n' "$OUT" | grep -F -- "$1" | head -n 1); }   # <label> -> LINE: the first OUT line holding the label
line_has() { case "$LINE" in *"$1"*) chk 0 "$2" ;; *) chk 1 "$2 (got: $LINE)" ;; esac; }   # <needle> <msg>: tests LINE
line_hasnt() { case "$LINE" in *"$1"*) chk 1 "$2 (got: $LINE)" ;; *) chk 0 "$2" ;; esac; }
ordered() {  # <message> <needle>... each in OUT, on strictly rising lines (first occurrence)
  _om=$1; shift; _prev=0; _ob=0
  for _n in "$@"; do
    _l=$(printf '%s\n' "$OUT" | grep -n -F -- "$_n" | head -n 1 | cut -d: -f1)
    if [ -z "$_l" ] || [ "$_l" -le "$_prev" ]; then _ob=1; break; fi
    _prev=$_l
  done
  chk "$_ob" "$_om"
}
after_has() {  # <marker> <needle> <message>: needle appears in OUT after the marker line
  _ah=$(printf '%s\n' "$OUT" | sed -n "/$1/,\$p")
  case "$_ah" in *"$2"*) chk 0 "$3" ;; *) chk 1 "$3 (missing after '$1': $2)" ;; esac
}
mk_kit() {  # -> KITDIR: a fresh clone of the fixture kit
  SEQ=$((SEQ + 1)); KITDIR="$W/kit$SEQ"
  g clone -q "$KIT0" "$KITDIR"
}
mk_dir() { SEQ=$((SEQ + 1)); MKD="$W/d$SEQ"; mkdir -p "$MKD"; }
nrun() {  # <kit> <home> <ci|human> <stdin-file> args... -> OUT, RC. The env is the cell's: a settled HOME, CI mode or not, no tracker variable
  _nk=$1; _nh=$2; _nm=$3; _ni=$4; shift 4
  # A child's git reads no ambient config: no XDG or global file, no system file.
  # SWAS-1089: the 14 names the guard's first-push seatbelt reads are all unset first (a runner's own must not decide the owed first-push line); GIT_CONFIG_NOSYSTEM=1 is then set unless the cell asks for a plain run (NRUN_NOSYS=0).
  _nsys="GIT_CONFIG_NOSYSTEM=1"; [ "${NRUN_NOSYS:-1}" != 0 ] || _nsys=""
  if [ "$_nm" = ci ]; then
    # shellcheck disable=SC2086  # $_nsys is one fixed assignment or nothing
    OUT=$(env -u SANDBOX_RUNTIME -u XDG_CONFIG_HOME -u KIT_GUARD_CORE -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_EXEC_PATH -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_NOSYSTEM -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_ASKPASS -u SSH_ASKPASS $_nsys HOME="$_nh" CI=true PATH="${NPATH:-$PATH}" sh "$_nk/scripts/new.sh" "$@" < "$_ni" 2>&1) && RC=0 || RC=$?
  else
    # shellcheck disable=SC2086
    OUT=$(env -u SANDBOX_RUNTIME -u CI -u GITHUB_ACTIONS -u XDG_CONFIG_HOME -u KIT_GUARD_CORE -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_EXEC_PATH -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_NOSYSTEM -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_ASKPASS -u SSH_ASKPASS $_nsys HOME="$_nh" PATH="${NPATH:-$PATH}" sh "$_nk/scripts/new.sh" "$@" < "$_ni" 2>&1) && RC=0 || RC=$?
  fi
}
# The cells that must reach a green preflight must not depend on the runner's toolchain: a shim dir first on PATH holds fake node (at the
# stack's declared floor) and fake npm, the two tools preflight's stack_tools lists for typescript-node. N8 builds its own below-floor node instead.
shim_on() { NPATH="$SHIM:$PATH"; }
shim_off() { NPATH=""; }

cell_n1() {  # team / md, flags form, with the agent login incept stamps
  mk_dir; _d=$MKD/proj
  shim_on
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --agent-login agent-login --board md --harness claude-code --name "Team One" --noninteractive
  shim_off
  rc_is 0 "N1 team/md flags run exits 0"
  ordered "N1 steps 1-4 run in order" "Step 1 of 4" "Step 2 of 4" "Step 3 of 4" "Step 4 of 4"
  after_has "Step 4 of 4" "All prerequisites present." "N1 the final preflight is green"
  hasnt "Stopped at step" "N1 no step stopped"
  hasnt "Declare solo" "N1 no declaring-PR step is owed (new never incepts the fallback)"
  hasnt "KIT_TRACKER" "N1 an md board prints no tracker text"
  _o=$OUT
  if grep -E 'Governance' "$_d/CLAUDE.md" 2>/dev/null | grep -Eq '\): team( |$)'; then chk 0 "N1 incept stamped Governance: team"; else chk 1 "N1 incept stamped Governance: team"; fi
  file_has_line "$_d/.kit/dials.conf" "MERGE_RELATIONSHIP=team" "N1 incept stamped the team dial"
  file_has_line "$_d/.kit/dials.conf" "AGENT_LOGIN=agent-login" "N1 incept stamped the agent login"
  file_hasnt "$_d/.kit/dials.conf" "solo" "N1 the dial never reads solo"
  exists "$_d/BACKLOG.md" "N1 BACKLOG.md exists (md board)"
  for _lb in "- Intent owner:" "- CI platform:" "- Mode:" "- Operator fluency:" "- Database archetype:" "- Deploy target:" "- Charter:" "- ADR-000:" "- Harness fit:" "- Roles:" "- Autonomy tiers:" "- SLO:" "- SECURITY.md:" "- Branch protection:" "- Agent forge account:" "- First push:" "- Agent boundary:"; do
    OUT=$_o; has "$_lb" "N1 printed owed item $_lb"
    file_has "$_d/CLAUDE.md" "$_lb" "N1 CLAUDE.md holds owed item $_lb"
  done
  file_has "$_d/CLAUDE.md" "## Owed from Inception" "N1 CLAUDE.md carries the Owed from Inception heading"
  OUT=$( cd "$_d" && env -u SANDBOX_RUNTIME HOME="$HOME_OK" CI=true sh conformance/inception-done.sh --surface < /dev/null 2>&1 ) || :
  has "FAIL: project CLAUDE.md key fields not filled" "N1 the check that reads the intent owner reads [owed] as unfilled"
}
cell_n2() {  # team / jira, tracker variables unset, no network
  mk_dir; _d=$MKD/proj
  shim_on
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board jira --harness claude-code --name "Team Two" --agent-login agent-login --noninteractive
  shim_off
  rc_is 0 "N2 team/jira flags run exits 0 with no tracker variable set"
  ordered "N2 steps 1-4 run in order" "Step 1 of 4" "Step 2 of 4" "Step 3 of 4" "Step 4 of 4"
  after_has "Step 4 of 4" "All prerequisites present." "N2 the final preflight is green"
  has "A person sets KIT_TRACKER_USER and KIT_TRACKER_TOKEN as repository Actions secrets (and in their own shell, if they use one). See JIRA-SETUP.md, minimum day-one rows. The agent does not set them." "N2 the credential sentence is printed verbatim"
  has "- Tracker conf:" "N2 the tracker conf item is owed"
  has "- Waiver row:" "N2 the waiver-row item is owed"
  has "board-governance" "N2 the board-governance row is named"
  has "tracker-board-gates" "N2 the tracker-board-gates bind is owed"
  has "once tracker-board-gates is bound as a required check, backlog-presence and loop-state step aside and no row is owed" "N2 the waiver row is the way out only where protection cannot be set (SWAS-907 F8)"
  hasnt "the first PR is red" "N2 the owed list no longer says the first PR is red"
  hasnt "- Declare solo:" "N2 a team answer owes no declaring PR"
  hasnt "Token:" "N2 no token prompt"
  if grep -E 'Governance' "$_d/CLAUDE.md" 2>/dev/null | grep -Eq '\): team( |$)'; then chk 0 "N2 incept stamped Governance: team"; else chk 1 "N2 incept stamped Governance: team"; fi
  exists "$_d/.kit/tracker.conf" "N2 tracker.conf exists"
  if find "$_d" -name JIRA-SETUP.md 2>/dev/null | grep -q .; then chk 0 "N2 JIRA-SETUP.md exists"; else chk 1 "N2 JIRA-SETUP.md exists"; fi
  file_has_line "$_d/.kit/dials.conf" "MERGE_RELATIONSHIP=team" "N2 incept stamped the team dial"
  file_has_line "$_d/.kit/dials.conf" "AGENT_LOGIN=agent-login" "N2 incept stamped the agent login"
}
cell_n3() {  # interactive: the five questions, the account question asking the login and then the approvers
  mk_dir; _d=$MKD/proj; printf '\nagent-login\napprover-one\n\n\nThree Name\n' > "$MKD/in"
  shim_on
  nrun "$1" "$HOME_OK" ci "$MKD/in" "$_d"
  shim_off
  rc_is 0 "N3 interactive run exits 0"
  # The prompts end without a newline and stdin is a file, so they share one line with the first banner: cut at the banner. Six prompts (the five and the
  # approvers question) hold seven ": ", because the board prompt ("Board: markdown or Jira? (md/jira) [md]: ") carries one more; a seventh prompt makes eight.
  _pre=${OUT%%Step 1 of 4*}
  _np=$(printf '%s' "$_pre" | awk '{ n += gsub(/: /, "&") } END { print n + 0 }')
  if [ "$_np" -eq 7 ]; then chk 0 "N3 exactly six prompts"; else chk 1 "N3 exactly six prompts (saw $_np colon-spaces, wanted 7)"; fi
  case "$_pre" in *"Which stack?"*"forge login"*"Approver logins"*"Board"*"harness"*"Project name"*) chk 0 "N3 the prompts come in the designed order" ;; *) chk 1 "N3 the prompts come in the designed order" ;; esac
  if grep -E 'Governance' "$_d/CLAUDE.md" 2>/dev/null | grep -Eq '\): team( |$)'; then chk 0 "N3 a login answer reads team"; else chk 1 "N3 a login answer reads team"; fi
  file_has_line "$_d/.kit/dials.conf" "AGENT_LOGIN=agent-login" "N3 the typed login is stamped"
  file_has_line "$_d/.kit/dials.conf" "APPROVER=approver-one" "N3 the typed approver is stamped"
  exists "$_d/BACKLOG.md" "N3 an empty board answer takes md"
}
cell_n4() {  # every bad or empty answer exits 2 before any step
  mk_dir; _w=$MKD
  _n4() {  # <label> <stdin> <dest-name> args...
    _l4=$1; _s4=$2; _x4=$3; shift 3; printf '%s' "$_s4" > "$_w/in.$_x4"
    nrun "$K4" "$HOME_OK" ci "$_w/in.$_x4" "$_w/$_x4" "$@"
    rc_is 2 "N4 $_l4 exits 2"
    hasnt "Step 1 of 4" "N4 $_l4 ran no step"
    absent "$_w/$_x4" "N4 $_l4 left no dest"
  }
  K4=$1
  _n4 "an unknown stack" "" a --stack nope --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  _n4 "a team answer of 3 in the flags form" "" b --stack typescript-node --team 3 --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  _n4 "the board github" "" c --stack typescript-node --team team --board github --harness claude-code --name P --agent-login agent-login --noninteractive
  _n4 "an unknown harness" "" d --stack typescript-node --team team --board md --harness nope --name P --agent-login agent-login --noninteractive
  _n4 "a name with a newline" "" e --stack typescript-node --team team --board md --harness claude-code --name "$(printf 'a\nb')" --agent-login agent-login --noninteractive
  _n4 "an empty name" "" f --stack typescript-node --team team --board md --harness claude-code --name "" --agent-login agent-login --noninteractive
  _n4 "a missing flag (--board)" "" g --stack typescript-node --team team --harness claude-code --name P --agent-login agent-login --noninteractive
  _n4 "an interactive unknown stack" "nope
" h
  _n4 "an interactive agent login with a space" "
agent login
" i
  _n4 "an interactive board answer of github" "
agent-login

github
" j
  _n4 "an interactive unknown harness" "
agent-login


nope
" k
  _n4 "an interactive empty name (every default taken)" "
agent-login



" l
  has "[md]" "N4 the board question shows its default md"
  _n4 "a name with a bidi override" "" m --stack typescript-node --team team --board md --harness claude-code --name "a$(printf '\342\200\256')b" --agent-login agent-login --noninteractive
  nrun "$K4" "$HOME_OK" ci /dev/null ".//x" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 2 "N4 a dest of .//x exits 2 (it is not read as /x)"
  nrun "$K4" "$HOME_OK" ci /dev/null "$_w/x/../y" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 2 "N4 a dest with a .. component exits 2"
  absent "$_w/y" "N4 a dest with a .. component was not written"
  nrun "$K4" "$HOME_OK" ci /dev/null "$K4/inside" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 2 "N4 a dest inside the kit checkout exits 2"
  absent "$K4/inside" "N4 a dest inside the kit checkout was not written"
  ln -s "$K4" "$_w/lnk"
  nrun "$K4" "$HOME_OK" ci /dev/null "$_w/lnk/sub/proj" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 2 "N4 a dest under a symlink into the kit exits 2"
  absent "$K4/sub" "N4 nothing was written in the kit through the symlink"
  nrun "$K4" "$HOME_OK" ci /dev/null
  rc_is 2 "N4 no dest-dir exits 2"
  # A public-mirror checkout carries none of incept's kit-internal markers: new must still reach step 1 (a non-empty dest stops it there, cheaply).
  # The marker list is read from incept.sh's KIT_INTERNAL_MARKERS line, the way adopter-export.sh does; an empty list fails the cell.
  _mrks=$(sed -n "s/^KIT_INTERNAL_MARKERS='\\(.*\\)'.*/\\1/p" "$K4/scripts/incept.sh" 2>/dev/null)
  if [ -z "$_mrks" ]; then
    chk 1 "N4 the kit-internal marker list was read from incept.sh (it came back empty)"
  else
    for _mrk in $_mrks; do rm -rf "${K4:?}/$_mrk"; done
    mkdir -p "$_w/mirror"; : > "$_w/mirror/keep.txt"
    nrun "$K4" "$HOME_OK" ci /dev/null "$_w/mirror" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
    has "Step 1 of 4: export" "N4 a tree without the kit-internal markers still reaches step 1"
    hasnt "run this from" "N4 a tree without the kit-internal markers is not refused as non-kit"
  fi
}
cell_n5() {  # a non-empty dest stops at step 1; incept never runs
  mk_dir; _d=$MKD/proj; mkdir -p "$_d"; : > "$_d/keep.txt"
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 1 "N5 a non-empty dest exits 1"
  has "Stopped at step 1 of 4 (export). Nothing was written to $_d." "N5 the step-1 stop line"
  has "refusing to clobber" "N5 adopter-export's own refusal is shown"
  hasnt "Step 2 of 4" "N5 no later step ran"
  absent "$_d/ENGINEERING-PRINCIPLES.md" "N5 incept did not run"
  exists "$_d/keep.txt" "N5 the dest's own file is untouched"
  if [ "$(ls -A "$_d")" = "keep.txt" ]; then chk 0 "N5 nothing else was written"; else chk 1 "N5 nothing else was written"; fi
}
cell_n6() {  # a dest inside a foreign git repo: step 2's preflight refuses it (nesting, preflight.sh) before incept runs; new never passes --allow-nested
  mk_dir; _f=$MKD/foreign; mkdir -p "$_f"; g -C "$_f" init -q; _d=$_f/proj
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 1 "N6 a dest inside a foreign repo exits 1"
  has "Stopped at step 2 of 4 (toolchain). $_d holds only the export; delete it, install what preflight lists above, then run new again." "N6 the step-2 stop line"
  has "ERROR: this directory" "N6 preflight's own nesting refusal is shown"
  hasnt "Step 3 of 4" "N6 incept did not run after the stop"
  absent "$_d/ENGINEERING-PRINCIPLES.md" "N6 the dest is not incepted"
}
cell_n7() {  # no user-level egress step: a boundary gap is owed, not a stop (SWAS-881)
  mk_dir; _d=$MKD/proj
  shim_on
  nrun "$1" "$HOME_NONE" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  rc_is 0 "N7 a HOME without the egress step exits 0"
  hasnt "Stopped at step" "N7 no step stopped"
  has "- Agent boundary:" "N7 the boundary gap is owed"
  exists "$_d/ENGINEERING-PRINCIPLES.md" "N7 the project is incepted"
}
cell_n8() {  # a runtime below the stack's floor stops at step 2, with only the export written
  mk_dir; _d=$MKD/proj; mkdir -p "$MKD/fake"
  printf '#!/bin/sh\necho v18.0.0\n' > "$MKD/fake/node"; chmod +x "$MKD/fake/node"
  NPATH="$MKD/fake:$PATH"
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  NPATH=""
  rc_is 1 "N8 a runtime below the floor exits 1"
  has "Stopped at step 2 of 4 (toolchain). $_d holds only the export; delete it, install what preflight lists above, then run new again." "N8 the step-2 stop line"
  has "unsupported runtime" "N8 preflight's own floor refusal is shown"
  hasnt "Step 3 of 4" "N8 incept did not run"
  exists "$_d/scripts/incept.sh" "N8 the dest holds the export"
  absent "$_d/ENGINEERING-PRINCIPLES.md" "N8 the dest is not incepted"
}
cell_n9() {  # a guard-only refusal before incept is not a stop; a guard plus a tool miss is
  mk_dir; _w=$MKD
  # A stub preflight for this cell's kit: its first call (new's step 2) refuses, every later call (incept's own, step 4) passes.
  printf '%s\n' '#!/bin/sh' \
    'if [ ! -e "$N9_STATE" ]; then' \
    '  : > "$N9_STATE"' \
    '  echo "  MISS pre-push guard - fixture"' \
    '  [ "${N9_MODE:-}" = both ] && echo "  MISS jq - fixture"' \
    '  exit 1' \
    'fi' \
    'echo "All prerequisites present."' \
    'exit 0' > "$1/scripts/preflight.sh"
  ( cd "$1" && g add -A && g commit -qm stub-preflight )
  shim_on   # the stub preflight needs no tools, but incept's other steps may call node or npm
  N9_STATE="$_w/s1"; N9_MODE=guard; export N9_STATE N9_MODE
  nrun "$1" "$HOME_OK" ci /dev/null "$_w/p1" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 0 "N9 a guard-only refusal at step 2 lets new continue"
  has "Step 3 of 4" "N9 incept ran"
  hasnt "Stopped at step 2" "N9 the toolchain stop line is not printed"
  exists "$_w/p1/ENGINEERING-PRINCIPLES.md" "N9 the dest is incepted"
  N9_STATE="$_w/s2"; N9_MODE=both; export N9_STATE N9_MODE
  nrun "$1" "$HOME_OK" ci /dev/null "$_w/p2" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 1 "N9 a guard refusal plus a missing tool stops at step 2"
  has "Stopped at step 2 of 4 (toolchain)." "N9 the toolchain stop line is printed for a tool miss"
  shim_off
  absent "$_w/p2/ENGINEERING-PRINCIPLES.md" "N9 the dest is not incepted after a tool miss"
}
cell_n10() {  # a human-mode first run with the egress block set and no origin: exits 0 and owes both acts (SWAS-881). Where every boundary part is ON, preflight reads no declaration and prints no no-origin line; where a part is OFF (a sandbox that cannot start) it prints a FAIL that --boundary-advisory keeps from stopping step 4. N7 grades the exit path.
  mk_dir; _d=$MKD/proj
  shim_on
  NRUN_NOSYS=0   # a plain run: none of the 14 first-push names is set (SWAS-1089), so the first-push line keeps main's form
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  NRUN_NOSYS=1
  shim_off
  rc_is 0 "N10 a human-mode first run with no origin exits 0"
  ordered "N10 steps 1-4 run in order" "Step 1 of 4" "Step 2 of 4" "Step 3 of 4" "Step 4 of 4"
  hasnt "Stopped at step" "N10 no step stopped"
  after_has "Step 4 of 4" "All prerequisites present." "N10 step 4's preflight ends green"
  has "- First push:" "N10 the first push is owed"
  has "- Agent boundary:" "N10 the boundary act is owed"
  has "cd <absolute project root> && sh scripts/preflight.sh" "N10 the boundary line names the absolute-path form"
  file_has "$_d/CLAUDE.md" "- First push:" "N10 CLAUDE.md holds the first-push item"
  file_has "$_d/CLAUDE.md" "- Agent boundary:" "N10 CLAUDE.md holds the boundary item"
  # SWAS-1094: with no origin both lines are today's lines, whole, in the output and in CLAUDE.md; incept's step 3 still owes the create-and-add
  _fp="- First push: a person creates the project's empty repository on your forge and adds it as origin; the agent commits the baseline after the person's paste, pushes it with git push origin main and reads it back with git ls-remote --heads origin main (the guard admits this first push). Until then, while any agent-boundary part is off, preflight reports the declaration UNTRUSTED (no origin remote)."
  _sc="- SECURITY.md: add the real disclosure channel once the repository exists (there is no origin yet)."
  has_line "$_fp" "N10 the first-push line is today's line, whole"
  has_line "$_sc" "N10 the SECURITY.md line is today's line, whole"
  file_has_line "$_d/CLAUDE.md" "$_fp" "N10 CLAUDE.md holds today's first-push line, whole"
  file_has_line "$_d/CLAUDE.md" "$_sc" "N10 CLAUDE.md holds today's SECURITY.md line, whole"
  has "a person creates the empty repository and adds it as origin" "N10 incept's step 3 still owes the create-and-add"
}
mk_origin_dir() {  # <origin url> -> _d: a dest holding only .git with origin set (a clone-first project); the url is a fixture, never printed
  mk_dir; _d=$MKD/proj; mkdir -p "$_d"; g init -q "$_d"; g -C "$_d" remote add origin "$1"
}
cell_n13a() {  # SWAS-1094: origin set to a plain GitHub url: both lines drop the done half (state b), and incept's step 3 follows (the credential checks are N13d's, erratum E1)
  mk_origin_dir "https://github.com/example/p.git"
  GIT_ALLOW_PROTOCOL='file'; export GIT_ALLOW_PROTOCOL
  shim_on
  NRUN_NOSYS=0   # a plain run: none of the 14 first-push names is set (SWAS-1089), so the first-push line keeps main's form
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  NRUN_NOSYS=1
  shim_off
  unset GIT_ALLOW_PROTOCOL
  rc_is 0 "N13a a run with origin set exits 0"
  line_of "- First push:"
  line_has "the agent commits the baseline after the person's paste, pushes it with git push origin main and reads it back with git ls-remote --heads origin main" "N13a the first-push line keeps the agent, the push and the read-back"
  line_hasnt "creates the project's empty repository" "N13a the first-push line does not owe the create"
  line_hasnt "no origin remote" "N13a the first-push line does not say there is no origin"
  line_of "- SECURITY.md:"
  line_has "enable private vulnerability reporting" "N13a the SECURITY.md line owes the reporting switch"
  hasnt "there is no origin yet" "N13a no line says there is no origin yet"
  file_has_line "$_d/CLAUDE.md" "- SECURITY.md: names your origin's GitHub repository as its channel; enable private vulnerability reporting on it (Settings -> Code security)." "N13a CLAUDE.md holds the SECURITY.md line, whole"
  file_has_line "$_d/CLAUDE.md" "- First push: origin is set; the agent commits the baseline after the person's paste, pushes it with git push origin main and reads it back with git ls-remote --heads origin main (the guard admits this first push). Until then, while any agent-boundary part is off, preflight cannot read the declaration on origin's default branch and reports it UNVERIFIED." "N13a CLAUDE.md holds the first-push line, whole"
  hasnt "a person creates the empty repository" "N13a incept's step 3 does not owe the create-and-add"
  has "Commit the incepted baseline — the FIRST commit" "N13a incept's step 3 still names the first commit"
}
cell_n13b() {  # SWAS-1094: origin set but not a GitHub url incept can read: incept leaves the placeholder, and the line owes a real contact
  mk_origin_dir "https://forge.example/grp/p.git"
  GIT_ALLOW_PROTOCOL='file'; export GIT_ALLOW_PROTOCOL
  shim_on
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  unset GIT_ALLOW_PROTOCOL
  rc_is 0 "N13b a run with a non-GitHub origin exits 0"
  line_of "- SECURITY.md:"
  line_has "not a GitHub repository incept could read" "N13b the SECURITY.md line says a real contact is owed"
  hasnt "there is no origin yet" "N13b no line says there is no origin yet"
}
cell_n13c() {  # SWAS-1094: a kit with no SECURITY template keeps the kit's own SECURITY.md; that file never reads as a stamped channel
  ( cd "$1" && g rm -q templates/SECURITY-TEMPLATE.md && g commit -qm no-template )
  mk_origin_dir "https://u:SENTINELTOK@github.com/example/p.git"
  GIT_ALLOW_PROTOCOL='file'; export GIT_ALLOW_PROTOCOL
  shim_on
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  unset GIT_ALLOW_PROTOCOL
  has "MISSING the template" "N13c incept took the no-template route"
  line_of "- SECURITY.md:"
  line_has "check that SECURITY.md names your project's own disclosure channel" "N13c the SECURITY.md line is the neutral check"
  line_hasnt "enable private vulnerability reporting on it" "N13c the SECURITY.md line does not read as a stamped channel"
  hasnt "there is no origin yet" "N13c no line says there is no origin yet"
}
cell_n13d() {  # SWAS-1094: an origin url carrying a credential is not a url incept stamps (state a), and it is never printed or written
  mk_origin_dir "https://u:SENTINELTOK@github.com/example/p.git"
  GIT_ALLOW_PROTOCOL='file'; export GIT_ALLOW_PROTOCOL
  shim_on
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  unset GIT_ALLOW_PROTOCOL
  rc_is 0 "N13d a run with a credential-bearing origin exits 0"
  line_of "- SECURITY.md:"
  line_has "not a GitHub repository incept could read" "N13d the SECURITY.md line owes a real contact (state a)"
  hasnt "SENTINELTOK" "N13d the origin credential is not in the output"
  file_hasnt "$_d/CLAUDE.md" "SENTINELTOK" "N13d the origin credential is not in CLAUDE.md"
}
cell_n13e() {  # SWAS-1089: origin set and a listed name set (nrun's default GIT_CONFIG_NOSYSTEM=1): CLAUDE.md holds the person form of the first-push line, whole, naming the set variable
  mk_origin_dir "https://github.com/example/p.git"
  GIT_ALLOW_PROTOCOL='file'; export GIT_ALLOW_PROTOCOL
  shim_on
  nrun "$1" "$HOME_OK" human /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  unset GIT_ALLOW_PROTOCOL
  rc_is 0 "N13e a run with origin set and a listed name set exits 0"
  file_has_line "$_d/CLAUDE.md" "- First push: origin is set; the agent commits the baseline after the person's paste; then a person pushes it from their own terminal, from a shell without GIT_CONFIG_NOSYSTEM set, with git push origin main (the guard declines the agent's first push when this session carries a name on its environment list; see the line under \"Start your agent session here\" above), and the agent reads it back with git ls-remote --heads origin main. Until then, while any agent-boundary part is off, preflight cannot read the declaration on origin's default branch and reports it UNVERIFIED." "N13e CLAUDE.md holds the person-form first-push line, whole"
}
cell_n13f() {  # SWAS-1089: incept's __listed-names seam fails in the dest (the fixture kit's incept answers it with exit 3; every other incept path is untouched, so steps 1-4 run): new still exits 0, and the first-push line says the admission could not be read
  mk_dir; _d=$MKD/proj; _ni="$1/scripts/incept.sh"
  sed 's/then relaunch_listed_names; exit 0; fi/then exit 3; fi/' "$_ni" > "$_ni.seam"
  if cmp -s "$_ni" "$_ni.seam"; then rm -f "$_ni.seam"; chk 1 "N13f the seam-failing incept was built (the sed script matched nothing)"; return 0; fi
  cat "$_ni.seam" > "$_ni"; rm -f "$_ni.seam"
  ( cd "$1" && g add -A && g commit -qm seam-fails )
  shim_on
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  rc_is 0 "N13f a failing seam does not end the run"
  ordered "N13f steps 1-4 run in order" "Step 1 of 4" "Step 2 of 4" "Step 3 of 4" "Step 4 of 4"
  _fpn="- First push: a person creates the project's empty repository on your forge and adds it as origin; the agent commits the baseline after the person's paste; whether the guard admits the agent's first push could not be read, so if the push is declined with \"the environment check failed\", a person pushes it from their own terminal with git push origin main, and the agent reads it back with git ls-remote --heads origin main. Until then, while any agent-boundary part is off, preflight reports the declaration UNTRUSTED (no origin remote)."
  has_line "$_fpn" "N13f the output holds the neutral first-push line, whole"
  file_has_line "$_d/CLAUDE.md" "$_fpn" "N13f CLAUDE.md holds the neutral first-push line, whole"
  hasnt "the guard admits this first push" "N13f the output does not claim the guard admits the push"
  file_hasnt "$_d/CLAUDE.md" "the guard admits this first push" "N13f CLAUDE.md does not claim the guard admits the push"
}
cell_n11() {  # a real step-4 refusal still stops new: the stub refuses only once incept has written ENGINEERING-PRINCIPLES.md (SWAS-881)
  mk_dir; _w=$MKD
  # A stub preflight for this cell's kit, run with the dest as its cwd: steps 2 and incept's own calls pass, step 4 is the one call that sees the file.
  printf '%s\n' '#!/bin/sh' \
    'if [ -e ENGINEERING-PRINCIPLES.md ]; then echo "  MISS jq - fixture"; exit 1; fi' \
    'echo "All prerequisites present."' \
    'exit 0' > "$1/scripts/preflight.sh"
  ( cd "$1" && g add -A && g commit -qm stub-preflight )
  _d=$_w/p1
  shim_on
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  shim_off
  rc_is 1 "N11 a step-4 refusal exits 1"
  has "Stopped at step 4 of 4 (preflight). The project is incepted at $_d. Fix what preflight lists above, then run it there again." "N11 the step-4 stop line"
  has "Step 3 of 4" "N11 incept ran"
  hasnt "Stopped at step 2" "N11 the toolchain step passed"
  hasnt "Stopped at step 3" "N11 incept passed"
  exists "$_d/ENGINEERING-PRINCIPLES.md" "N11 the project is incepted"
}

cell_n12() {  # SWAS-907 C1: the protection line names --replace --team for a team repository (new incepts no other kind); the CLAUDE.md lines name the draft
  mk_dir; _dt=$MKD/proj-team
  shim_on
  NRUN_NOSYS=0   # a plain run: none of the 14 first-push names is set (SWAS-1089), so the first-push line keeps main's form
  nrun "$1" "$HOME_OK" ci /dev/null "$_dt" --stack typescript-node --team team --board md --harness claude-code --name "Team Twelve" --agent-login agent-login --noninteractive
  NRUN_NOSYS=1
  rc_is 0 "N12 team run exits 0"
  has "sh scripts/branch-protection-apply.sh --replace --team on an unprotected main" "N12 a team owed list names --replace --team"
  has "with an admin credential (docs/operations/forge-identity-switch.md, step 5)" "N12 the protection line names an admin credential and step 5"
  for _lb in "- Charter:" "- Roles:" "- Autonomy tiers:" "- SLO:" "- Operator fluency:"; do
    _ln=$(printf '%s\n' "$OUT" | grep -F -- "$_lb" | head -n 1)
    case "$_ln" in *"docs/inception-draft/PROJECT-CLAUDE.md"*"a person pastes"*) chk 0 "N12 the $_lb line names the draft and the person's paste" ;; *) chk 1 "N12 the $_lb line names the draft and the person's paste (got: $_ln)" ;; esac
  done
  has "the agent commits the baseline after the person's paste, pushes it with git push origin main and reads it back with git ls-remote --heads origin main" "N12 the first-push line names the agent, the push and the read-back"
  hasnt "a person pushes it from their own terminal" "N12 a plain run's first-push line is not the person form"
  # N12 twin (SWAS-1089): the redirected form. GIT_CONFIG_NOSYSTEM is set (nrun's default), so the guard will not admit the agent's first push and the owed line says a person pushes.
  mk_dir; _dn=$MKD/proj-nosys
  nrun "$1" "$HOME_OK" ci /dev/null "$_dn" --stack typescript-node --team team --board md --harness claude-code --name "Nosys Twelve" --agent-login agent-login --noninteractive
  rc_is 0 "N12 twin redirected run exits 0"
  has "the agent commits the baseline after the person's paste; then a person pushes it from their own terminal, from a shell without GIT_CONFIG_NOSYSTEM set, with git push origin main (the guard declines the agent's first push when this session carries a name on its environment list; see the line under \"Start your agent session here\" above), and the agent reads it back with git ls-remote --heads origin main." "N12 twin: the first-push line names the person's push and points at the line under the relaunch label"
  hasnt "pushes it with git push origin main and reads it back" "N12 twin: the agent-push wording is gone"
  shim_off
}
cell_sx03() {  # SX03 (SWAS-1291 S12b): a dest inside a contributor tree is refused by the exporter new calls; new stops at step 1 and nothing is written
  mk_dir; _w=$MKD; _d=$_w/team/proj; mkdir -p "$_w/team"
  kit_mode_stub_lib "$ROOT/scripts/kit-mode-lib.sh" "$1/scripts/kit-mode-lib.sh" contributor-definite
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  rc_is 1 "SX03 new stops when the exporter refuses a contributor dest"
  has "adopter-export refused: it would write the kit's files into that clone" "SX03 the exporter's refusal is shown"
  has "Instead: export into a directory outside the team's clone." "SX03 the refusal names the team-side action"
  has "Stopped at step 1 of 4 (export). Nothing was written to $_d." "SX03 new's own stop line says nothing was written"
  hasnt "Step 2 of 4" "SX03 no later step ran"
  absent "$_d" "SX03 the dest was not created"
  if [ -z "$(ls -A "$_w/team")" ]; then chk 0 "SX03 no staging dir is left beside the dest"; else chk 1 "SX03 no staging dir is left beside the dest"; fi
}

# SWAS-1084 PR 5a: the agent login, the approvers and the refused one-account fallback
nx_refused() {  # <kit> <label> <stdin> <dest-name> <needle> args...: rc 2, the needle printed, no step run, no dest written
  _xk=$1; _xl=$2; _xs=$3; _xd=$4; _xn=$5; shift 5
  mk_dir; _xw=$MKD; printf '%s' "$_xs" > "$_xw/in"
  nrun "$_xk" "$HOME_OK" ci "$_xw/in" "$_xw/$_xd" "$@"
  rc_is 2 "$_xl exits 2"
  has "$_xn" "$_xl prints: $_xn"
  hasnt "Step 1 of 4" "$_xl ran no step"
  absent "$_xw/$_xd" "$_xl left no dest"
}
cell_nx1() {  # new-one-account-refused: the flag and each interactive spelling are rc 2 before step 1, and the verb is named
  _vb="sh scripts/sparkwright one-account --agent-login <your login>"
  nx_refused "$1" "NX1 the --one-account flag" "" a "$_vb" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --one-account --noninteractive
  nx_refused "$1" "NX1 the answer 1" "
1
" b "$_vb"
  nx_refused "$1" "NX1 the answer solo" "
solo
" c "$_vb"
  nx_refused "$1" "NX1 the answer one-account" "
one-account
" d "$_vb"
  nx_refused "$1" "NX1 the answer One-Account (any case)" "
One-Account
" e "$_vb"
}
cell_nx2() {  # new-team-solo-refused: --team solo is the alias of the fallback, so it is refused the same way
  _vb="sh scripts/sparkwright one-account --agent-login <your login>"
  nx_refused "$1" "NX2 --team solo with an agent login" "" a "$_vb" --stack typescript-node --team solo --board md --harness claude-code --name P --agent-login agent-login --noninteractive
  nx_refused "$1" "NX2 --team solo without an agent login" "" b "$_vb" --stack typescript-node --team solo --board md --harness claude-code --name P --noninteractive
}
cell_nx3() {  # new-noninteractive-needs-agent-login: all five flags and no --agent-login is rc 2 before step 1
  nx_refused "$1" "NX3 a noninteractive run without --agent-login" "" a "--noninteractive requires --agent-login" --stack typescript-node --team team --board md --harness claude-code --name P --noninteractive
}
cell_nx4() {  # new-passes-agent-login: incept's argv carries --agent-login and each --approver as separate single arguments, and never solo
  mk_dir; _d=$MKD/proj; _ni="$1/scripts/incept.sh"
  # The kit's incept logs its own argv, one bracketed argument per line, before it runs as it is.
  { printf '%s\n' '#!/bin/sh' 'if [ -n "${NX_ARGS:-}" ] && [ "${1:-}" != __listed-names ]; then : > "$NX_ARGS"; for _xa in "$@"; do printf "[%s]\n" "$_xa" >> "$NX_ARGS"; done; fi'; sed 1d "$_ni"; } > "$_ni.nx"
  cat "$_ni.nx" > "$_ni"; rm -f "$_ni.nx"
  ( cd "$1" && g add -A && g commit -qm log-incept-argv )
  NX_ARGS="$MKD/args"; export NX_ARGS
  shim_on
  nrun "$1" "$HOME_OK" ci /dev/null "$_d" --stack typescript-node --team team --board md --harness claude-code --name P --agent-login agent-login --approver approver-one --approver approver-two --noninteractive
  shim_off
  rc_is 0 "NX4 a team run with an agent login and two approvers exits 0"
  file_has_line "$NX_ARGS" "[--agent-login]" "NX4 incept got --agent-login"
  file_has_line "$NX_ARGS" "[agent-login]" "NX4 the login is its own argument"
  file_has_line "$NX_ARGS" "[--approver]" "NX4 incept got --approver"
  file_has_line "$NX_ARGS" "[approver-one]" "NX4 the first approver is its own argument"
  file_has_line "$NX_ARGS" "[approver-two]" "NX4 the second approver is its own argument"
  file_has_line "$NX_ARGS" "[--team]" "NX4 incept got --team"
  file_has_line "$NX_ARGS" "[team]" "NX4 the team value is team"
  file_hasnt "$NX_ARGS" "[solo]" "NX4 incept never got solo"
  unset NX_ARGS
}

mutant() {  # <label> <file in the kit> <sed script> <cell>...: the script is applied to a COPY in a fresh kit clone; every named cell must go red
  _ml=$1; _mfl=$2; _msd=$3; shift 3
  mk_kit; _mk=$KITDIR
  printf '%s\n' "$_msd" > "$_mk/.mut.sed"
  sed -f "$_mk/.mut.sed" "$_mk/$_mfl" > "$_mk/$_mfl.mut"
  if cmp -s "$_mk/$_mfl" "$_mk/$_mfl.mut"; then chk 1 "mutant $_ml applied (the sed script matched nothing)"; return 0; fi
  cat "$_mk/$_mfl.mut" > "$_mk/$_mfl"; rm -f "$_mk/$_mfl.mut" "$_mk/.mut.sed"
  if ! sh -n "$_mk/$_mfl" 2>/dev/null; then chk 1 "mutant $_ml parses (a mutant that cannot run would read as killed)"; return 0; fi
  ( cd "$_mk" && g add -A && g commit -qm "mutant $_ml" )
  for _mc in "$@"; do
    _sv=$SELFTEST_BAD; SELFTEST_BAD=0; SELFTEST_QUIET=1
    "$_mc" "$_mk"
    rm -rf "$W"/d[0-9]*
    _red=$SELFTEST_BAD; SELFTEST_BAD=$_sv; SELFTEST_QUIET=0
    if [ "$_red" -gt 0 ]; then chk 0 "mutant $_ml reds ${_mc#cell_}"; else chk 1 "mutant $_ml survived ${_mc#cell_} (the cell did not red)"; fi
  done
  rm -rf "$_mk"
}

selftest() {
  if ! is_kit_source; then
    # Only an adopter export (it carries .kit-manifest) has no kit to run from; anywhere else, not being a kit tree is a failure of this check.
    if [ -f "$ROOT/.kit-manifest" ]; then echo "selftest n/a: $ROOT is an adopter export (new runs from the kit)"; return 0; fi
    echo "FAIL: $ROOT is not an un-incepted kit tree and not an adopter export; new --selftest cannot build its fixture"; return 1
  fi
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  unset KIT_TRACKER_USER KIT_TRACKER_TOKEN KIT_TRACKER_BASE_URL KIT_TRACKER_PROJECT JIRA_EMAIL JIRA_TOKEN   # N2 runs with no tracker credential in the environment (a fixed list, nothing is read)
  GIT_AUTHOR_NAME=selftest; GIT_AUTHOR_EMAIL=selftest@kit; GIT_COMMITTER_NAME=selftest; GIT_COMMITTER_EMAIL=selftest@kit
  export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  W=$(mktemp -d) || { echo "FAIL: no temp dir"; return 1; }
  trap 'rm -rf "$W"' EXIT
  trap 'rm -rf "$W"; exit 130' INT
  trap 'rm -rf "$W"; exit 143' TERM
  HOME_OK="$W/home-ok"; HOME_NONE="$W/home-none"; NPATH=""
  # The shim dir: node prints the stack's declared floor as a version, npm any version; only existence and the floor are read by preflight.
  SHIM="$W/shim"; mkdir -p "$SHIM"
  _floor=$(sed -n '1p' "$ROOT/profiles/typescript-node/scaffold/.nvmrc" 2>/dev/null | tr -cd '0-9')
  [ -n "$_floor" ] || { echo "FAIL: the typescript-node floor could not be read from profiles/typescript-node/scaffold/.nvmrc"; return 1; }
  printf '#!/bin/sh\necho v%s.0.0\n' "$_floor" > "$SHIM/node"
  printf '#!/bin/sh\necho 10.0.0\n' > "$SHIM/npm"
  chmod +x "$SHIM/node" "$SHIM/npm"
  mkdir -p "$HOME_OK/.claude" "$HOME_NONE"
  printf '%s\n' '{"sandbox":{"network":{"strictAllowlist":true,"allowedDomains":[]}}}' > "$HOME_OK/.claude/settings.json"
  # The fixture kit: the tracked files of this checkout as they are now (worktree state), plus new.sh, committed in a throwaway repo.
  KIT0="$W/kit0"; mkdir -p "$KIT0"
  git -c core.quotepath=false -C "$ROOT" ls-files | while IFS= read -r _f; do if [ -f "$ROOT/$_f" ]; then printf '%s\n' "$_f"; fi; done > "$W/list"
  ( cd "$ROOT" && tar -cf - -T "$W/list" ) | ( cd "$KIT0" && tar -xf - )
  cp "$ROOT/scripts/new.sh" "$KIT0/scripts/new.sh"
  # The exporter new calls judges its dest with the lib beside it (SWAS-1291 S12b). The fixture dests carry fixture remotes, so the fixture kit holds a stub
  # (adopted) copy: no real probe ever runs against a fixture remote; SX03 swaps in the contributor stub for its own kit clone.
  . "$ROOT/scripts/kit-mode-lib.sh"
  kit_mode_stub_lib "$ROOT/scripts/kit-mode-lib.sh" "$KIT0/scripts/kit-mode-lib.sh" adopted
  if ! ( cd "$KIT0" && g init -q && g add -A -f && g commit -qm base ) >/dev/null 2>&1; then
    echo "FAIL: the fixture kit could not be built"; return 1
  fi
  _cells="cell_n1 cell_n2 cell_n3 cell_n4 cell_n5 cell_n6 cell_n7 cell_n8 cell_n9 cell_n10 cell_n11 cell_n12 cell_n13a cell_n13b cell_n13c cell_n13d cell_n13e cell_n13f cell_sx03 cell_nx1 cell_nx2 cell_nx3 cell_nx4"
  for _c in $_cells; do
    mk_kit; "$_c" "$KITDIR"
    rm -rf "$KITDIR" "$W"/d[0-9]*   # each cell's dirs go when it ends
  done
  # Mutants: each must red the cell it names.
  mutant "drop-step-2" scripts/new.sh '/# MUT-NOSTEP2$/s/.*/:/' cell_n8
  mutant "any-rc1-is-a-stop" scripts/new.sh '/# MUT-GUARDONLY$/s/guard_only "\$_tc_out"/false/' cell_n9
  mutant "drop-step-4" scripts/new.sh '/# MUT-NOSTEP4$/s/.*/:/' cell_n1
  mutant "drop-step4-advisory" scripts/new.sh '/# MUT-STEP4ADV/s/ --boundary-advisory//' cell_n7
  mutant "drop-first-push" scripts/new.sh '/# MUT-FIRSTPUSH$/d' cell_n10
  mutant "first-push-condition-inverted" scripts/new.sh '/# MUT-FIRSTPUSHCOND$/s/ -n / -z /' cell_n12 cell_n13e
  mutant "drop-boundary-owed" scripts/new.sh '/# MUT-BOUNDARYOWED$/d' cell_n7 cell_n10
  mutant "boundary-owed-drops-abs-path" scripts/new.sh '/# MUT-BOUNDARYOWED$/s/ From the agent.s shell[^"]*//' cell_n10
  mutant "step4-rc1-reads-green" scripts/new.sh '/MUT-STEP4RC$/s/|| return 1/|| :/' cell_n11
  mutant "swap-export-and-incept" scripts/new.sh '/# MUT-S1$/s/run_export/run_incept/
/# MUT-S3$/s/run_incept/run_export/' cell_n1 cell_n5
  mutant "continue-after-a-failed-step" scripts/new.sh '/# MUT-CONTINUE$/s/exit 1/:/' cell_n5 cell_n6
  mutant "drop-one-owed-item" scripts/new.sh '/# MUT-OWED$/d' cell_n1
  mutant "seventh-prompt" scripts/new.sh 's| # MUT-SIXTH$|; ask "Anything else?" ""  # MUT-SIXTH|' cell_n3
  mutant "overwrite-the-dial" scripts/new.sh '/# MUT-DIAL$/s|)   # MUT-DIAL$|) \&\& { mkdir -p "$DEST/.kit"; echo MERGE_RELATIONSHIP=solo > "$DEST/.kit/dials.conf"; }   # MUT-DIAL|' cell_n1
  mutant "new-accepts-one-account" scripts/new.sh '/# MUT-NEWONEACCT$/s/refuse_one_account ;;/shift ;;/' cell_nx1
  mutant "new-drops-agent-login" scripts/new.sh '/# MUT-NEWDROPLOGIN$/s/ --agent-login "\$AGENT_LOGIN"//' cell_nx4
  mutant "team-owed-drops-team-flag" scripts/new.sh '/# MUT-TEAMPROT$/s/--replace --team/--replace/' cell_n12
  mutant "owed-reads-as-filled-owner" conformance/inception-done.sh 's/(who owns|owed)/who owns/' cell_n1
  mutant "origin-always-absent" scripts/new.sh '/# MUT-ORIGIN$/s/if git [^;]*; then/if false; then/' cell_n13a
  mutant "origin-always-present" scripts/new.sh '/# MUT-ORIGIN$/s/if git [^;]*; then/if :; then/' cell_n10
  mutant "security-reads-origin-not-file" scripts/new.sh '/# MUT-SECSTATE$/s/if grep -qF [^;]*; then/if false; then/' cell_n13b
  mutant "security-value-without-cmp" scripts/new.sh '/# MUT-SECCMP$/s/ && ! cmp -s [^;]*;/;/' cell_n13c
  mutant "origin-url-printed" scripts/new.sh '/# MUT-ORIGIN$/s| >/dev/null 2>&1||' cell_n13d
  mutant "incept-origin-never-set" scripts/incept.sh '/# MUT-ORIGINSET$/s/.*/:/' cell_n13a
  mutant "export-dest-not-judged" scripts/adopter-export.sh '/# MUT-AEJUDGE$/s/.*/  :/' cell_sx03
  if [ "$SELFTEST_BAD" -eq 0 ]; then echo "new --selftest: OK"; return 0; fi
  echo "new --selftest: FAIL ($SELFTEST_BAD)" >&2; return 1
}

# --- main ---
if [ "${1:-}" = "--selftest" ]; then selftest; exit $?; fi

DEST=""; STACK=""; TEAM=""; BOARD=""; HARNESS=""; NAME=""; NONINT=0; ANS=""; OWED_APPENDED=0; NEW_ORIGIN=absent; NEW_SECSTATE=a; AGENT_LOGIN=""; APPROVERS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --stack) reqval $# --stack; STACK=$2; shift 2 ;;
    --team) reqval $# --team; TEAM=$2; shift 2 ;;
    --agent-login) reqval $# --agent-login; check_login_arg "--agent-login" "$2"; AGENT_LOGIN=$2; shift 2 ;;
    --approver) reqval $# --approver; add_approver "$2"; shift 2 ;;
    --one-account) refuse_one_account ;;   # MUT-NEWONEACCT
    --board) reqval $# --board; BOARD=$2; shift 2 ;;
    --harness) reqval $# --harness; HARNESS=$2; shift 2 ;;
    --name) reqval $# --name; NAME=$2; shift 2 ;;
    --noninteractive) NONINT=1; shift ;;
    -h|--help) usage ;;
    -*) die2 "unknown flag '$(safe "$1")'" ;;
    *) [ -z "$DEST" ] || die2 "one <dest-dir> only"; DEST=$1; shift ;;
  esac
done

[ -n "$DEST" ] || usage
is_kit_source || die2 "run this from an un-incepted kit tree (sh scripts/sparkwright new <dest-dir>); an incepted project has nothing to export"
case "$DEST" in *[[:cntrl:]]*) die2 "the dest-dir has control characters" ;; esac
case "$DEST" in *\\*) die2 "the dest-dir has a backslash" ;; esac
case "$DEST" in ./[!/]*) DEST=${DEST#./} ;; esac   # one leading ./ is just "here": new ./proj works
case "/$DEST/" in */./*|*/../*) die2 "the dest-dir must not have a . or .. component" ;; esac
case "$DEST" in /*) : ;; *) DEST="$PWD/$DEST" ;; esac
[ "$DEST" = "/" ] || DEST=${DEST%/}
if dest_inside_kit; then die2 "the dest-dir is inside the kit checkout (resolved physically); choose a directory outside it"; fi

check_given
if [ "$NONINT" -eq 1 ]; then require_flags; else prompt_answers; fi

run_step 1 export run_export   # MUT-S1
run_step 2 toolchain run_toolchain   # MUT-NOSTEP2
run_step 3 incept run_incept   # MUT-S3
read_origin_state
if append_owed; then OWED_APPENDED=1; else printf '%s\n' "new: could not append the owed list to $DEST/CLAUDE.md (it is not a regular file); the list below is the only copy" >&2; fi
run_step 4 preflight run_final_preflight   # MUT-NOSTEP4
print_owed
