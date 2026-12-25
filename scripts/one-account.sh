#!/bin/sh
# one-account.sh: `sparkwright one-account`, the human-only declaration of the one-account fallback (SWAS-1084 PR 5a).
#   sh scripts/one-account.sh --agent-login <owner-login> [--selftest]
# A person runs it in their own terminal, in the project's checkout, on a branch (never the default branch), on a clean tree. It refuses every
# unsafe or ambiguous state before it writes, prints exactly what it will write, and asks for one typed word (ONE-ACCOUNT). It then makes the
# named edits, reads its own result back and undoes the run if it does not read as one-account. It leaves the change in the working tree for
# `git diff`; it never stages, commits, pushes, makes a forge write (no gh, no curl), or reads a token. Its only network read is the contributor-mode probe, which may run `git ls-remote` and a shallow fetch of origin's default branch when the verb runs from outside the project's own tree (it uses the caller's ssh-agent keys, as any git read does).
# Exit: 0 written, or already declared · 1 the read-back failed and the run was undone · 2 usage or a refusal (nothing was written) · 12 contributor mode: one of its files is in a team's clone that has not adopted the kit (nothing was written). POSIX sh; dash-clean.
# What it changes: In the work tree it writes only: .kit/dials.conf (created with MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=<login> when absent; otherwise the value token of each of those two lines is replaced, and a missing line is appended); and the one value token on the Governance line of CLAUDE.md when it reads team or the unfilled bracket (it becomes solo). It writes nothing else, in the work tree or outside it.
# Guardrails: Refuses an agent's shell (stdin and stdout must both be terminals), contributor mode, the default branch, a detached HEAD, a dirty tree, any target that is a symlink or resolves outside the work tree, a CRLF or ambiguous dial, any APPROVER line (the fallback has no approver), an AGENT login that fails the kit's login rule, and a typed word other than ONE-ACCOUNT; every write goes through mktemp in the resolved directory plus mv; it re-reads its result and undoes the run on any disagreement; it never runs eval, never sources a file from the repository, makes no forge write, never calls gh or curl and never reads a token (its one network read is the contributor-mode probe described above). HONEST CEILING: the terminal test is a seatbelt, not proof that a person typed. It binds the verb, not the dial file: an agent with push access can still write that file in a PR.
set -eu
LC_ALL=C; export LC_ALL
NL='
'
WK=""; TMPF=""; WRITING=0; W_DIAL=none; W_CLAUDE=0; DIAL_MKDIR=0
DIAL_PATH=""; DIAL_DIR=""; CL_PATH=""; CL_DIR=""; RDIR=""; F_DIR=""; F_PATH=""
AGENT=""; GOVV=undeclared; GOVN=0; _gv=""; NEED_GOV=0; CHANGED=""
OA_DIR=$(CDPATH='' cd -P "$(dirname "$0")" && pwd -P)   # absolute: the verb cds into the work tree
KM_LIB="$OA_DIR/kit-mode-lib.sh"
# shellcheck source=/dev/null
. "$KM_LIB"
kit_mode_kit_root "$0"   # before any cd
SL_LIB="$OA_DIR/stamp-lib.sh"
[ -f "$SL_LIB" ] || { echo "one-account: a broken kit distribution: $SL_LIB is missing. Nothing was written." >&2; exit 2; }
# shellcheck source=/dev/null
. "$SL_LIB"

km_refuse() {  # <verb> <destination> <answer> <reason> <instead>: contributor mode (SWAS-1291, design 3), status 12
  _kr_dst=$(printf '%s' "$2" | tr -d '[:cntrl:]'); _kr_why=
  case "$3" in "contributor unverified "*) _kr_why=", or: could not be read: ${3#contributor unverified }" ;; esac
  printf "%s: contributor mode (%s's default branch does not carry the kit%s); %s refused: %s. Instead: %s. Nothing was written.\n" "$1" "$_kr_dst" "$_kr_why" "$1" "$4" "$5" >&2
  exit 12
}
km_step0() {  # <verb> <destination> <reason> <instead>: step 0, once per call, after argument parsing
  _k0_rc=0; _k0_ans=$(kit_mode_step0) || _k0_rc=$?
  if [ "$_k0_rc" -eq 0 ]; then return 0; fi
  kit_mode_valid_answer "$_k0_ans" || _k0_ans="contributor unverified env"
  km_refuse "$1" "$2" "$_k0_ans" "$3" "$4"
}
km_judge() {  # <verb> <path> <destination> <reason> <instead>: only adopted, local and own go on
  _kj_rc=0; _kj_ans=$(kit_mode_file "$2") || _kj_rc=$?
  case "$_kj_rc" in 0|4|5) return 0 ;; esac
  kit_mode_valid_answer "$_kj_ans" || _kj_ans="contributor unverified file"
  km_refuse "$1" "$3" "$_kj_ans" "$4" "$5"
}

usage() { echo "usage: one-account.sh --agent-login <owner-login> [--selftest]" >&2; exit 2; }
die2() { printf '%s\n' "one-account: $1. Nothing was written." >&2; exit 2; }
safe() {  # a value echoed back never carries a control or format character, and is cut to 60
  printf '%s' "$1" | tr -cd '[:print:]' | cut -c1-60
}

# --- the physical-path checks: nothing is written through a symlink or outside the work tree ---
in_tree() {
  case "$1/" in
    "$TOP"/*) return 0 ;;
  esac
  return 1
}
resolve_dir() {  # <dir relative to the tree> -> RDIR (physical); rc 1 outside the tree, rc 2 not a directory
  [ -d "$1" ] || return 2
  RDIR=$(CDPATH='' cd -P "$1" 2>/dev/null && pwd -P) || return 1
  if in_tree "$RDIR"; then return 0; fi
  return 1
}
check_file() {  # <rel path> -> rc 0 a regular file inside the tree (F_DIR, F_PATH set); rc 3 absent (F_DIR set when its directory exists); refuses a symlink or an outside path
  F_DIR=""; F_PATH=""
  _cd=$(dirname "$1"); _cb=$(basename "$1")
  _crc=0; resolve_dir "$_cd" || _crc=$?
  case "$_crc" in
    1) die2 "'$1' resolves outside the work tree (a symlinked directory?): refusing to write through it" ;;
    2) return 3 ;;
  esac
  F_DIR=$RDIR; F_PATH="$RDIR/$_cb"
  if [ -L "$F_PATH" ]; then die2 "'$1' is a symlink: refusing to write through it"; fi
  if [ ! -e "$F_PATH" ]; then return 3; fi
  [ -f "$F_PATH" ] || die2 "'$1' is not a regular file"
  return 0
}

# --- the declarations, each read by the grammar the kit's own readers use (comments and quotes stripped, first word) ---
GOV_EXPR="s#^\\([-*+ ]*\\*\\*Governance\\*\\* (§ solo/team): \\)team#\\1solo#"   # FAULT-GOV
GOV_EXPR_PH="s#^\\([-*+ ]*\\*\\*Governance\\*\\* (§ solo/team): \\)\\[solo / team\\]#\\1solo#"
dial_val() {  # <KEY> -> the value of the last such line in the dial: comments and quotes stripped, first word
  grep -E "^[[:space:]]*$1[[:space:]]*=" "$DIAL_PATH" | tail -n 1 | sed -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//; s/#.*\$//; s/[\"']//g; s/[[:space:]].*\$//"
}
read_dial() {  # -> DIAL_MR (a value | absent), DIAL_MR_N, DIAL_AL (a value | empty), DIAL_AL_N, DIAL_AP_N: the line counts of MERGE_RELATIONSHIP, AGENT_LOGIN, APPROVER
  DIAL_MR=absent; DIAL_MR_N=0; DIAL_AL=""; DIAL_AL_N=0; DIAL_AP_N=0
  if [ -z "$DIAL_PATH" ] || [ ! -f "$DIAL_PATH" ]; then return 0; fi
  DIAL_MR_N=$(grep -c -E '^[[:space:]]*MERGE_RELATIONSHIP[[:space:]]*=' "$DIAL_PATH" || true)
  DIAL_AL_N=$(grep -c -E '^[[:space:]]*AGENT_LOGIN[[:space:]]*=' "$DIAL_PATH" || true)
  DIAL_AP_N=$(grep -c -E '^[[:space:]]*APPROVER[[:space:]]*=' "$DIAL_PATH" || true)
  if [ "$DIAL_MR_N" -ge 1 ]; then
    DIAL_MR=$(dial_val MERGE_RELATIONSHIP)
    if [ -z "$DIAL_MR" ]; then DIAL_MR=absent; fi
  fi
  if [ "$DIAL_AL_N" -ge 1 ]; then DIAL_AL=$(dial_val AGENT_LOGIN); fi
}
read_gov() {  # -> GOVV (solo | team | placeholder | other | undeclared | loose | ambiguous), GOVN the line count, _gv the first word
  GOVV=other; _gv=""
  _gn=$(grep -c -e '^[-*+ ]*\*\*Governance\*\* (§ solo/team):' "$CL_PATH" || true)
  _gl=$(grep -c -e '^[-*+[:space:]]*\*\*Governance\*\* (§ solo/team):' "$CL_PATH" || true)
  GOVN=$_gn
  if [ "$_gl" -gt "$_gn" ]; then GOVV=loose; return 0; fi
  if [ "$_gn" -eq 0 ]; then GOVV=undeclared; return 0; fi
  if [ "$_gn" -gt 1 ]; then GOVV=ambiguous; return 0; fi
  _gv=$(sed -n 's#^[-*+ ]*\*\*Governance\*\* (§ solo/team): \([^ ]*\).*$#\1#p' "$CL_PATH")
  _gt=$(sed -n 's#^[-*+ ]*\*\*Governance\*\* (§ solo/team): \(.*\)$#\1#p' "$CL_PATH")
  case "$_gv" in
    solo) GOVV=solo ;;
    team) GOVV=team ;;
    *)
      case "$_gt" in
        "[solo / team]"*) GOVV=placeholder ;;
      esac
      ;;
  esac
}
is_default_branch() {  # <branch> -> 0 iff it is the default branch by name (local reads only)
  _oh=$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -n "$_oh" ]; then
    [ "$1" = "${_oh#refs/remotes/origin/}" ]
    return
  fi
  case "$1" in
    main|master|trunk) return 0 ;;
  esac
  _id=$(git config --get init.defaultBranch 2>/dev/null || true)
  if [ -z "$_id" ]; then return 1; fi
  [ "$1" = "$_id" ]
}

# --- the writes: a mktemp file in the resolved directory, then mv; every edited file is kept in one mktemp -d outside the tree for the undo ---
atomic_put() {  # <new content file> <resolved dir> <name> <file to copy the mode from, or empty>
  TMPF=$(mktemp "$2/.$3.XXXXXX") || return 1   # TMPF is global, so undo_all and the EXIT trap can remove it after a signal
  if [ -n "$4" ] && [ -f "$4" ]; then
    cp -p "$4" "$TMPF" || { rm -f "$TMPF"; return 1; }
  else
    chmod 644 "$TMPF" || { rm -f "$TMPF"; return 1; }
  fi
  cat "$1" > "$TMPF" || { rm -f "$TMPF"; return 1; }
  mv -f "$TMPF" "$2/$3" || { rm -f "$TMPF"; return 1; }
  TMPF=""
}
restore_one() {  # <backup> <resolved dir> <name>
  TMPF=$(mktemp "$2/.$3.XXXXXX") || return 1
  cp -p "$1" "$TMPF" || { rm -f "$TMPF"; return 1; }
  mv -f "$TMPF" "$2/$3" || { rm -f "$TMPF"; return 1; }
  TMPF=""
}
ensure_nl() {  # <file>: end it with a newline when it has content and does not
  [ -s "$1" ] || return 0
  _en=$(tail -c 1 "$1")
  if [ -n "$_en" ]; then printf '\n' >> "$1"; fi
}
undo_all() {  # <cause>
  trap '' INT TERM HUP
  WRITING=0
  if [ -n "$TMPF" ]; then rm -f "$TMPF"; TMPF=""; fi
  _bad=""
  if [ "$W_DIAL" = edited ]; then
    restore_one "$WK/dial" "$DIAL_DIR" dials.conf || _bad="$_bad .kit/dials.conf"
  elif [ "$W_DIAL" = created ]; then
    rm -f "$DIAL_DIR/dials.conf" || _bad="$_bad .kit/dials.conf"
    if [ "$DIAL_MKDIR" -eq 1 ] && [ -d "$DIAL_DIR" ]; then rmdir "$DIAL_DIR" || _bad="$_bad .kit/"; fi
  fi
  if [ "$W_CLAUDE" -eq 1 ]; then restore_one "$WK/claude" "$CL_DIR" CLAUDE.md || _bad="$_bad CLAUDE.md"; fi
  if [ -n "$WK" ]; then rm -rf "$WK"; fi
  printf 'one-account: %s; the run was undone.\n' "$1" >&2
  if [ -n "$_bad" ]; then printf 'one-account: could not restore:%s (check git status, then git checkout -- <path>)\n' "$_bad" >&2; fi
}
fail_write() { undo_all "could not write $1"; exit 1; }
build_dial_edit() {  # -> $WK/dial.new: the existing dial with the two value tokens replaced, a missing line appended
  _ag=$(esc "$AGENT")
  # the delimiter is / (esc escapes it); # cannot be the delimiter here because the value class excludes a literal #
  sed -E -e "s/^([[:space:]]*MERGE_RELATIONSHIP[[:space:]]*=[[:space:]]*[\"']?)[^[:space:]\"'#]*/\\1one-account/" \
    -e "s/^([[:space:]]*AGENT_LOGIN[[:space:]]*=[[:space:]]*[\"']?)[^[:space:]\"'#]*/\\1$_ag/" "$DIAL_PATH" > "$WK/dial.new" || return 1
  if [ "$DIAL_MR_N" -eq 0 ]; then
    ensure_nl "$WK/dial.new"
    printf '%s\n' "MERGE_RELATIONSHIP=one-account" >> "$WK/dial.new" || return 1
  fi
  if [ "$DIAL_AL_N" -eq 0 ]; then
    ensure_nl "$WK/dial.new"
    printf '%s\n' "AGENT_LOGIN=$AGENT" >> "$WK/dial.new" || return 1
  fi
}
write_dial() {
  if [ -n "$DIAL_PATH" ]; then
    cp -p "$DIAL_PATH" "$WK/dial" || fail_write ".kit/dials.conf"
    W_DIAL=edited
    build_dial_edit || fail_write ".kit/dials.conf"
    atomic_put "$WK/dial.new" "$DIAL_DIR" dials.conf "$DIAL_PATH" || fail_write ".kit/dials.conf"
    CHANGED="$CHANGED  .kit/dials.conf: MERGE_RELATIONSHIP and AGENT_LOGIN set to one-account and $(safe "$AGENT")$NL"
    return 0
  fi
  W_DIAL=created
  if [ "$DIAL_MKDIR" -eq 1 ]; then mkdir "$DIAL_DIR" || fail_write ".kit/dials.conf"; fi
  printf '%s\n' "MERGE_RELATIONSHIP=one-account" "AGENT_LOGIN=$AGENT" > "$WK/dial.new" || fail_write ".kit/dials.conf"
  atomic_put "$WK/dial.new" "$DIAL_DIR" dials.conf "" || fail_write ".kit/dials.conf"
  DIAL_PATH="$DIAL_DIR/dials.conf"
  CHANGED="$CHANGED  .kit/dials.conf: created, with MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=$(safe "$AGENT")$NL"
}
write_gov() {
  cp -p "$CL_PATH" "$WK/claude" || fail_write "CLAUDE.md"
  W_CLAUDE=1
  if [ "$GOVV" = team ]; then sed "$GOV_EXPR" "$CL_PATH" > "$WK/claude.new" || fail_write "CLAUDE.md"; fi
  if [ "$GOVV" = placeholder ]; then sed "$GOV_EXPR_PH" "$CL_PATH" > "$WK/claude.new" || fail_write "CLAUDE.md"; fi
  atomic_put "$WK/claude.new" "$CL_DIR" CLAUDE.md "$CL_PATH" || fail_write "CLAUDE.md"
  CHANGED="$CHANGED  CLAUDE.md: the Governance value $GOV_WAS -> solo$NL"
}
do_writes() {
  CHANGED=""
  WRITING=1
  trap 'undo_all "interrupted"; exit 1' INT TERM HUP
  write_dial
  if [ "$NEED_GOV" -eq 1 ]; then write_gov; fi
}
readback() {  # -> 0 iff the files now read as one-account; RB_WHY says which did not
  RB_WHY=""
  read_dial
  if [ "$DIAL_MR_N" -ne 1 ] || [ "$DIAL_MR" != one-account ]; then RB_WHY=".kit/dials.conf does not read MERGE_RELATIONSHIP=one-account"; return 1; fi
  if [ "$DIAL_AL_N" -ne 1 ] || [ "$DIAL_AL" != "$AGENT" ]; then RB_WHY=".kit/dials.conf does not read AGENT_LOGIN=$(safe "$AGENT")"; return 1; fi
  if [ "$DIAL_AP_N" -ne 0 ]; then RB_WHY=".kit/dials.conf holds an APPROVER line"; return 1; fi
  if [ -n "$CL_PATH" ]; then
    read_gov
    case "$GOVV" in
      team|placeholder|other|loose|ambiguous) RB_WHY="CLAUDE.md does not read as solo (it reads $GOVV)"; return 1 ;;
    esac
  fi
  return 0
}
print_plan() {
  printf '%s\n' "This declares the one-account fallback: one account holds both the agent's work and your approval, which is below the two-person minimum."
  printf '%s\n' "It will write, in this work tree only:"
  if [ -z "$DIAL_PATH" ]; then
    printf '%s\n' "  .kit/dials.conf: created, with MERGE_RELATIONSHIP=one-account and AGENT_LOGIN=$(safe "$AGENT")"
  else
    printf '%s\n' "  .kit/dials.conf: MERGE_RELATIONSHIP $(safe "$DIAL_MR") -> one-account; AGENT_LOGIN $(safe "${DIAL_AL:-absent}") -> $(safe "$AGENT")"
  fi
  if [ "$NEED_GOV" -eq 1 ]; then printf '%s\n' "  CLAUDE.md: the Governance value $GOV_WAS -> solo"; fi
  printf '%s\n' "It stages, commits and pushes nothing, makes no forge write and reads no token. Its only network read is the contributor-mode probe of origin's default branch, when it runs from outside this project's own tree."
}
print_next_steps() {
  printf '%s\n' "Next steps:"
  printf '%s\n' "1. Read the change (git diff), commit it on this branch and open a PR."
  printf '%s\n' "2. Record your GO on that PR's head: sh scripts/promotion-verify.sh record --gate merge --rung integration (class control-plane, your own words in --token, your name in --go-by)."
  printf '%s\n' "3. Merge that PR yourself, by hand. It is the one hand merge; from there the agent merges on your recorded GO."
}

# --- the selftest: six cells and four mutants, plus the write, its undo and the typed word through test-only copies ---
SELFTEST_BAD=0; SELFTEST_QUIET=0; SEQ=0; VIN=""; VPATH=""; VENV=""
chk() {  # <0 ok | 1 bad> <message>
  if [ "$1" -eq 0 ]; then
    if [ "$SELFTEST_QUIET" -eq 1 ]; then return 0; fi
    echo "PASS: $2"
  else
    SELFTEST_BAD=$((SELFTEST_BAD + 1))
    if [ "$SELFTEST_QUIET" -eq 1 ]; then return 0; fi
    echo "FAIL: $2"
  fi
}
has() {
  case "$OUT" in
    *"$1"*) chk 0 "$2" ;;
    *) chk 1 "$2 (missing: $1)" ;;
  esac
}
hasnt() {
  case "$OUT" in
    *"$1"*) chk 1 "$2 (found: $1)" ;;
    *) chk 0 "$2" ;;
  esac
}
show_out() {
  if [ "$SELFTEST_QUIET" -eq 1 ]; then return 0; fi
  printf '%s\n' "$OUT" | head -n 15 | tr -d '\000-\010\013-\037\177' | sed 's/^/    | /'
}
rc_is() { if [ "$RC" -eq "$1" ]; then chk 0 "$2"; else chk 1 "$2 (rc $RC, wanted $1)"; show_out; fi; }
g() { git -c core.fsmonitor=false -c user.name=oa-selftest -c user.email=oa-selftest@invalid -c commit.gpgsign=false -c init.defaultBranch=main -c core.hooksPath=/dev/null "$@"; }   # every selftest git call sets its own identity and config
vrun() {  # <repo> args... -> OUT, RC: the verb under test, run in the repo, in a scrubbed environment; stdin is $VIN or /dev/null, stdout is captured, so neither is a terminal
  _vr=$1; shift
  # shellcheck disable=SC2086
  OUT=$( cd "$_vr" && env -i PATH="${VPATH:-$PATH}" HOME="$W/home" TMPDIR="$W/tmp" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null $VENV sh "$SUT" "$@" 2>&1 < "${VIN:-/dev/null}" ) && RC=0 || RC=$?
}
mk_claude() {  # <Governance value text, or TWO>
  case "$1" in
    TWO) printf '%s\n' "# Fixture project" "**Governance** (§ solo/team): solo - a." "- **Governance** (§ solo/team): solo - b." ;;
    *) printf '%s\n' "# Fixture project" "**Governance** (§ solo/team): $1 - prose stays." "Notes: solo work is fine; the label (§ solo/team) stays." ;;
  esac
}
mk_repo() {  # <Governance value | TWO> <dial text | -> -> REPO: committed, clean, on branch feature/x
  SEQ=$((SEQ + 1)); REPO="$W/r$SEQ"; mkdir -p "$REPO"
  mk_claude "$1" > "$REPO/CLAUDE.md"
  if [ "$2" != - ]; then mkdir -p "$REPO/.kit"; printf '%s\n' "$2" > "$REPO/.kit/dials.conf"; fi
  ( g -C "$REPO" init -q && g -C "$REPO" add -A && g -C "$REPO" commit -q -m base && g -C "$REPO" checkout -q -b feature/x ) >/dev/null 2>&1 || { echo "FAIL: a fixture repo could not be built" >&2; exit 1; }
}
commit_all() { g -C "$REPO" add -A && g -C "$REPO" commit -q -m step; }
tree_is() {  # <expected git status --porcelain text in printf %b form> <message>
  printf '%b' "$1" > "$W/exp.st"
  g -C "$REPO" status --porcelain --untracked-files=all > "$W/got.st"
  if cmp -s "$W/exp.st" "$W/got.st"; then chk 0 "$2"; else chk 1 "$2 (tree is: $(tr '\n' ' ' < "$W/got.st"))"; fi
}
file_is() {  # <path> <expected bytes in printf %b form> <message>
  printf '%b' "$2" > "$W/exp"
  if cmp -s "$W/exp" "$1"; then chk 0 "$3"; else chk 1 "$3 (bytes differ in $1)"; fi
}
claude_is() {  # <repo> <Governance value> <message>: CLAUDE.md is the fixture with exactly that value
  mk_claude "$2" > "$W/exp"
  if cmp -s "$W/exp" "$1/CLAUDE.md"; then chk 0 "$3"; else chk 1 "$3 (CLAUDE.md differs)"; fi
}
clean_repos() { rm -rf "$W"/r[0-9]* "$W"/out[0-9]*; }

cell_notty() {  # one-account-no-tty-refused (C1b): an agent's shell has no terminal
  mk_repo team 'MERGE_RELATIONSHIP=team'
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-no-tty-refused: stdin and stdout are not terminals, exits 2"
  has "an agent's shell cannot declare the fallback; a person runs this in their own terminal" "one-account-no-tty-refused: the refusal says why"
  has "Nothing was written." "one-account-no-tty-refused: the refusal says nothing was written"
  tree_is '' "one-account-no-tty-refused: the tree is unchanged (dial present)"
  mk_repo team -
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-no-tty-refused: exits 2 with no dial file"
  tree_is '' "one-account-no-tty-refused: the tree is unchanged (no dial file)"
}
cell_contrib() {  # one-account-contributor-12 (C1b): a contributor answer on either file refuses 12 before a write
  for _sd in /dials.conf /CLAUDE.md; do
    mk_repo team 'MERGE_RELATIONSHIP=team'
    rm -f "$W/rec"; VENV="KM_REC=$W/rec KM_DENY=$_sd"
    vrun "$REPO" --agent-login owner-login
    rc_is 12 "one-account-contributor-12: a contributor answer on $_sd exits 12"
    has "contributor mode" "one-account-contributor-12 $_sd: the message names contributor mode"
    has "one-account refused" "one-account-contributor-12 $_sd: the message names the verb"
    has "Nothing was written." "one-account-contributor-12 $_sd: nothing was written"
    tree_is '' "one-account-contributor-12 $_sd: the tree is unchanged"
  done
  mk_repo team 'MERGE_RELATIONSHIP=team'
  rm -f "$W/rec"; VENV="KM_REC=$W/rec KM_DENY=/none-denied"
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-contributor-12: no contributor answer goes on to the terminal test"
  has "an agent's shell cannot declare the fallback" "one-account-contributor-12: the terminal test is what refused"
  if [ "$(grep -c '' "$W/rec" 2>/dev/null || true)" = 2 ]; then chk 0 "one-account-contributor-12: both files are judged"; else chk 1 "one-account-contributor-12: both files are judged"; fi
  VENV=""
}
cell_branch() {  # one-account-default-branch-refused
  mk_repo team 'MERGE_RELATIONSHIP=team'
  g -C "$REPO" checkout -q main
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-default-branch-refused: on main exits 2"
  has "default branch" "one-account-default-branch-refused: the refusal names the default branch"
  has "Nothing was written." "one-account-default-branch-refused: nothing was written"
  tree_is '' "one-account-default-branch-refused: the tree is unchanged"
  g -C "$REPO" checkout -q --detach
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-default-branch-refused: a detached HEAD exits 2"
  has "detached HEAD" "one-account-default-branch-refused: the refusal names the detached HEAD"
}
cell_dirty() {  # one-account-dirty-refused
  mk_repo team 'MERGE_RELATIONSHIP=team'
  : > "$REPO/stray.txt"
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-dirty-refused: an untracked file exits 2"
  has "not clean" "one-account-dirty-refused: the refusal says the tree is not clean"
  has "stray.txt" "one-account-dirty-refused: the refusal names the first path"
  has "Nothing was written." "one-account-dirty-refused: nothing was written"
  file_is "$REPO/.kit/dials.conf" 'MERGE_RELATIONSHIP=team\n' "one-account-dirty-refused: the dial is untouched"
  mk_repo team 'MERGE_RELATIONSHIP=team'
  printf 'x\n' >> "$REPO/CLAUDE.md"
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-dirty-refused: a modified file exits 2"
  has "not clean" "one-account-dirty-refused: the refusal says the tree is not clean (modified)"
}
_lg() {  # <login> <label>: a malformed login is refused before anything else, and writes nothing
  vrun "$REPO" --agent-login "$1"
  rc_is 2 "one-account-login-malformed-refused: $2 exits 2"
  has "is not a valid login" "one-account-login-malformed-refused: $2 names its own refusal"
  has "Nothing was written." "one-account-login-malformed-refused: $2 wrote nothing"
  tree_is '' "one-account-login-malformed-refused: $2 leaves the tree unchanged"
}
cell_login() {  # one-account-login-malformed-refused (C6)
  mk_repo team 'MERGE_RELATIONSHIP=team'
  _l10=aaaaaaaaaa; _l40=$_l10$_l10$_l10$_l10
  _lg "$_l40" "a 40 character login"
  _lg "a b" "a login with a space"
  _lg "a'b" "a login with a quote"
  _lg "a:b" "a login with a colon"
  _lg "" "an empty login"
}
cell_offline() {  # one-account-offline: a failing gh and curl first on PATH are never called, on a refusal or on a full run (the contributor judge is a stub here, so its origin probe is not measured)
  mk_repo team 'MERGE_RELATIONSHIP=team'
  mkdir -p "$W/shim"
  printf '#!/bin/sh\necho called >> "%s/calls"\nexit 1\n' "$W" > "$W/shim/gh"
  cp "$W/shim/gh" "$W/shim/curl"; chmod +x "$W/shim/gh" "$W/shim/curl"
  rm -f "$W/calls"
  VPATH="$W/shim:$PATH"; VENV="GH_TOKEN=ghp_placeholder_not_a_token"
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-offline: the refused run exits 2 with a failing gh on PATH"
  _sv=$SUT; SUT=$WSUT; VIN=$W/word
  vrun "$REPO" --agent-login owner-login
  SUT=$_sv; VIN=""; VPATH=""; VENV=""
  rc_is 0 "one-account-offline: a full run (terminal test removed in a test-only copy) succeeds with a failing gh and curl on PATH"
  if [ -e "$W/calls" ]; then chk 1 "one-account-offline: gh or curl was called"; else chk 0 "one-account-offline: neither gh nor curl was called"; fi
  hasnt "ghp_placeholder_not_a_token" "one-account-offline: the token placeholder is never printed"
}
cell_dials() {  # extra: every dial and Governance refusal comes before a write
  _dr() {  # <label> <expected text>
    vrun "$REPO" --agent-login owner-login
    rc_is 2 "one-account-dial-refusals: $1 exits 2"
    has "$2" "one-account-dial-refusals: $1 names its own refusal"
    has "Nothing was written." "one-account-dial-refusals: $1 wrote nothing"
    tree_is '' "one-account-dial-refusals: $1 leaves the tree unchanged"
  }
  mk_repo team "$(printf 'MERGE_RELATIONSHIP=team\r')"
  _dr "a CRLF dial" "carriage returns"
  mk_repo team "$(printf 'MERGE_RELATIONSHIP=team\nMERGE_RELATIONSHIP=one-account')"
  _dr "two MERGE_RELATIONSHIP lines" "more than one MERGE_RELATIONSHIP"
  mk_repo team "$(printf 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=a-one\nAGENT_LOGIN=a-two')"
  _dr "two AGENT_LOGIN lines" "more than one AGENT_LOGIN"
  mk_repo team "$(printf 'MERGE_RELATIONSHIP=team\nAPPROVER=approver-one')"
  _dr "an APPROVER line" "APPROVER"
  mk_repo TWO -
  _dr "two Governance lines" "more than one Governance"
  mk_repo team -
  _o="$W/out$SEQ"; mkdir -p "$_o"; printf 'MERGE_RELATIONSHIP=team\n' > "$_o/dials.conf"
  ln -s "$_o" "$REPO/.kit"
  commit_all
  _dr "a symlinked .kit pointing outside the tree" "outside the work tree"
  mk_repo team -
  mkdir -p "$REPO/.kit"; printf 'MERGE_RELATIONSHIP=team\n' > "$REPO/real-dial"
  ln -s ../real-dial "$REPO/.kit/dials.conf"
  commit_all
  _dr "a symlinked dial file" "is a symlink"
}
cell_write() {  # extra: the write, its read-back, the no-op and the undo, through test-only copies with the terminal test removed
  _sv=$SUT; SUT=$WSUT; VIN=$W/word
  mk_repo team -
  vrun "$REPO" --agent-login owner-login
  rc_is 0 "one-account-write: a team Governance and no dial file exits 0"
  file_is "$REPO/.kit/dials.conf" 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=owner-login\n' "one-account-write: the dial is created with the two lines"
  claude_is "$REPO" solo "one-account-write: the Governance value is solo, nothing else in CLAUDE.md changed"
  has "Next steps:" "one-account-write: the next steps are printed"
  has "ONE-ACCOUNT" "one-account-write: the plan names the typed word"
  commit_all
  vrun "$REPO" --agent-login owner-login
  rc_is 0 "one-account-write: a re-run on the committed result exits 0"
  has "already one-account" "one-account-write: the no-op line is printed"
  tree_is '' "one-account-write: a re-run writes nothing"
  mk_repo '[solo / team]' 'MERGE_RELATIONSHIP = "team" # x'
  vrun "$REPO" --agent-login owner-login
  rc_is 0 "one-account-write: a quoted, spaced, commented team dial and the bracket exit 0"
  file_is "$REPO/.kit/dials.conf" 'MERGE_RELATIONSHIP = "one-account" # x\nAGENT_LOGIN=owner-login\n' "one-account-write: the value token is replaced, spacing, quotes and comment kept, the login line appended"
  claude_is "$REPO" solo "one-account-write: the whole bracket becomes solo"
  mk_repo team "$(printf 'MERGE_RELATIONSHIP=team\nAGENT_LOGIN=old-login')"
  vrun "$REPO" --agent-login owner-login
  rc_is 0 "one-account-write: an existing AGENT_LOGIN exits 0"
  file_is "$REPO/.kit/dials.conf" 'MERGE_RELATIONSHIP=one-account\nAGENT_LOGIN=owner-login\n' "one-account-write: both value tokens are replaced"
  mk_repo solo -
  vrun "$REPO" --agent-login owner-login
  rc_is 0 "one-account-write: a solo Governance exits 0"
  claude_is "$REPO" solo "one-account-write: a solo Governance is left alone"
  SUT=$FSUT
  mk_repo team -
  vrun "$REPO" --agent-login owner-login
  rc_is 1 "one-account-undo: a write that reads back wrong exits 1 (created dial)"
  has "the run was undone" "one-account-undo: the run says it was undone"
  has "does not read as solo" "one-account-undo: the cause is named"
  tree_is '' "one-account-undo: the tree equals its starting state, untracked files included"
  if [ -d "$REPO/.kit" ]; then chk 1 "one-account-undo: the created directory was removed"; else chk 0 "one-account-undo: the created directory was removed"; fi
  if [ -z "$(ls -A "$W/tmp")" ]; then chk 0 "one-account-undo: no temp dir is left"; else chk 1 "one-account-undo: no temp dir is left"; fi
  mk_repo team 'MERGE_RELATIONSHIP=team'
  vrun "$REPO" --agent-login owner-login
  rc_is 1 "one-account-undo: a write that reads back wrong exits 1 (edited dial)"
  tree_is '' "one-account-undo: the edited dial and CLAUDE.md are restored"
  SUT=$_sv; VIN=""
}
cell_word() {  # extra: only the typed word ONE-ACCOUNT goes on
  _sv=$SUT; SUT=$WSUT; VIN=$W/badword
  mk_repo team 'MERGE_RELATIONSHIP=team'
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-word: another word exits 2"
  has "not confirmed" "one-account-word: the refusal says it was not confirmed"
  has "Nothing was written." "one-account-word: nothing was written"
  tree_is '' "one-account-word: the tree is unchanged"
  VIN=""
  vrun "$REPO" --agent-login owner-login
  rc_is 2 "one-account-word: end of input exits 2"
  tree_is '' "one-account-word: the tree is unchanged on end of input"
  SUT=$_sv
}

mutant() {  # <label> <sed script> <cell>...: applied to a COPY of this script; every named cell must go red
  _ml=$1; _msd=$2; shift 2
  SEQ=$((SEQ + 1)); _mf="$W/mut$SEQ.sh"
  printf '%s\n' "$_msd" > "$W/mut.sed"
  sed -f "$W/mut.sed" "$SELF" > "$_mf"
  if cmp -s "$SELF" "$_mf"; then chk 1 "mutant $_ml applied (the sed script matched nothing)"; return 0; fi
  if ! sh -n "$_mf" 2>/dev/null; then chk 1 "mutant $_ml parses (a mutant that cannot run would read as killed)"; return 0; fi
  for _mc in "$@"; do
    _sv=$SELFTEST_BAD; SELFTEST_BAD=0; SELFTEST_QUIET=1
    SUT=$_mf; "$_mc"; SUT=$BASESUT
    _red=$SELFTEST_BAD; SELFTEST_BAD=$_sv; SELFTEST_QUIET=0
    if [ "$_red" -gt 0 ]; then chk 0 "mutant $_ml reds ${_mc#cell_}"; else chk 1 "mutant $_ml survived ${_mc#cell_} (the cell did not red)"; fi
    clean_repos
  done
}

selftest() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GH_TOKEN GITHUB_TOKEN
  GIT_AUTHOR_NAME=selftest; GIT_AUTHOR_EMAIL=selftest@kit; GIT_COMMITTER_NAME=selftest; GIT_COMMITTER_EMAIL=selftest@kit
  export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  W=$(mktemp -d) || { echo "FAIL: no temp dir"; return 1; }
  trap 'rm -rf "$W"' EXIT
  trap 'rm -rf "$W"; exit 130' INT
  trap 'rm -rf "$W"; exit 143' TERM
  trap 'rm -rf "$W"; exit 129' HUP
  mkdir -p "$W/home" "$W/tmp"
  SELF=$(CDPATH='' cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
  # every run, mutant and fault copy lives in $W and sources $W/kit-mode-lib.sh (a stub: adopted, records each judged path, answers contributor for one suffix) and $W/stamp-lib.sh
  kit_mode_stub_lib "$(dirname "$SELF")/kit-mode-lib.sh" "$W/kit-mode-lib.sh" adopted
  cat >> "$W/kit-mode-lib.sh" <<'RECEOF'

kit_mode_step0() { return 0; }
kit_mode_file() { printf '%s\n' "$1" >> "${KM_REC:-/dev/null}"; case "$1" in *"${KM_DENY:-/no-such-suffix}") printf 'contributor definite\n'; return 1 ;; esac; printf 'adopted\n'; return 0; }
RECEOF
  cp "$(dirname "$SELF")/stamp-lib.sh" "$W/stamp-lib.sh"
  cp "$SELF" "$W/oa.sh"; SUT="$W/oa.sh"; BASESUT=$SUT
  # test-only copies: the terminal test removed (the typed word is then read from the file in $VIN), and one that also breaks the Governance write
  WSUT="$W/wsut.sh"; FSUT="$W/fsut.sh"
  sed '/# MUT-ONEACCT-NOTTY$/s|.*|:   # MUT-ONEACCT-NOTTY|' "$SELF" > "$WSUT"
  sed -e '/# MUT-ONEACCT-NOTTY$/s|.*|:   # MUT-ONEACCT-NOTTY|' -e '/# FAULT-GOV$/s|1solo#|1sulo#|' "$SELF" > "$FSUT"
  if cmp -s "$SELF" "$WSUT" || cmp -s "$WSUT" "$FSUT"; then echo "FAIL: the test-only copies were not made (a marker line is missing)" >&2; return 1; fi
  printf 'ONE-ACCOUNT\n' > "$W/word"; printf 'yes\n' > "$W/badword"
  for _c in cell_notty cell_contrib cell_branch cell_dirty cell_login cell_offline cell_dials cell_write cell_word; do
    "$_c"
    clean_repos
  done
  # Mutants: each must red the cell it names.
  mutant "terminal-test-skipped" '/# MUT-ONEACCT-NOTTY$/s|.*|:   # MUT-ONEACCT-NOTTY|' cell_notty
  mutant "file-judge-skipped" '/# MUT-ONEACCT-KM$/s|.*|:   # MUT-ONEACCT-KM|' cell_contrib
  mutant "default-branch-allowed" '/# MUT-ONEACCT-BRANCH$/s|.*|:   # MUT-ONEACCT-BRANCH|' cell_branch
  mutant "login-gate-skipped" '/# MUT-ONEACCT-LOGINGATE$/s|.*|:   # MUT-ONEACCT-LOGINGATE|' cell_login
  if [ "$SELFTEST_BAD" -eq 0 ]; then echo "one-account --selftest: OK"; return 0; fi
  echo "one-account --selftest: FAIL ($SELFTEST_BAD)" >&2; return 1
}

# --- main ---
if [ "${1:-}" = "--selftest" ]; then selftest; exit $?; fi

set -f
HAVE_LOGIN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --agent-login)
      [ $# -ge 2 ] || die2 "--agent-login requires a value"
      [ "$HAVE_LOGIN" -eq 0 ] || die2 "--agent-login was given twice"
      AGENT=$2; HAVE_LOGIN=1; shift 2 ;;
    -h|--help) usage ;;
    *) die2 "unknown argument '$(safe "$1")' (usage: one-account.sh --agent-login <owner-login>)" ;;
  esac
done
[ "$HAVE_LOGIN" -eq 1 ] || usage

# 1. a git work tree; contributor mode is judged before anything else is read or refused
TOP=$(git rev-parse --show-toplevel 2>/dev/null) || die2 "run this inside your project's git work tree"
TOP=$(CDPATH='' cd -P "$TOP" 2>/dev/null && pwd -P) || die2 "cannot resolve the work tree"
cd "$TOP"
KM_WHY="it would edit .kit/dials.conf and CLAUDE.md in that clone"
KM_INSTEAD="none: a contributor does not declare the fallback for a team's repository"
km_step0 one-account "$TOP" "$KM_WHY" "$KM_INSTEAD"
km_judge one-account "$TOP/CLAUDE.md" "$TOP" "$KM_WHY" "$KM_INSTEAD"   # MUT-ONEACCT-KM
km_judge one-account "$TOP/.kit/dials.conf" "$TOP" "$KM_WHY" "$KM_INSTEAD"   # MUT-ONEACCT-KM
# 2. on a branch, never the default branch (compared by name, locally; no network read)
BR=$(git symbolic-ref -q --short HEAD 2>/dev/null) || die2 "detached HEAD: check out a branch first (git switch -c <name>), then rerun"
if is_default_branch "$BR"; then die2 "refusing to run on the default branch '$(safe "$BR")': make a branch first (git switch -c <name>), then rerun"; fi   # MUT-ONEACCT-BRANCH
# 3. a clean tree, untracked files included
DIRTY=$(git -c core.fsmonitor=false status --porcelain --untracked-files=all 2>/dev/null | head -n 1)
[ -z "$DIRTY" ] || die2 "the working tree is not clean (first: '$(safe "${DIRTY#???}")'): commit or stash it, then rerun"
# 4. every path it may write resolves inside the work tree
_rc=0; check_file CLAUDE.md || _rc=$?
if [ "$_rc" -eq 0 ]; then CL_PATH=$F_PATH; CL_DIR=$F_DIR; fi
_rc=0; check_file .kit/dials.conf || _rc=$?
if [ "$_rc" -eq 0 ]; then
  DIAL_PATH=$F_PATH; DIAL_DIR=$F_DIR
elif [ -n "$F_DIR" ]; then
  DIAL_DIR=$F_DIR
else
  if [ -e .kit ] || [ -L .kit ]; then die2 "'.kit' exists but is not a usable directory"; fi
  DIAL_DIR="$TOP/.kit"; DIAL_MKDIR=1
fi
# 5. the dial: no CRLF, no ambiguity, no approver (the fallback has none)
if [ -n "$DIAL_PATH" ]; then
  CR=$(printf '\r')
  if grep -q "$CR" "$DIAL_PATH"; then die2 ".kit/dials.conf has carriage returns (CRLF): this verb does not edit it"; fi
fi
read_dial
[ "$DIAL_MR_N" -le 1 ] || die2 "more than one MERGE_RELATIONSHIP line in .kit/dials.conf: edit it by hand, then rerun"
[ "$DIAL_AL_N" -le 1 ] || die2 "more than one AGENT_LOGIN line in .kit/dials.conf: edit it by hand, then rerun"
[ "$DIAL_AP_N" -eq 0 ] || die2 ".kit/dials.conf has an APPROVER line, and the one-account fallback has no approver: remove it by hand, then rerun"
# 6. the Governance line of CLAUDE.md, when there is one: a team value overrides the fallback, so it is set to solo; an unreadable one refuses
if [ -n "$CL_PATH" ]; then
  read_gov
  case "$GOVV" in
    loose) die2 "a Governance line in CLAUDE.md is indented with something other than spaces: start it at the margin or after spaces, then rerun" ;;
    ambiguous) die2 "CLAUDE.md has more than one Governance field line ($GOVN): keep one, then rerun" ;;
    other) die2 "the Governance value '$(safe "$_gv")' in CLAUDE.md is not solo, team or the unfilled [solo / team]: edit it by hand, then rerun" ;;
  esac
fi
# 7. the login: the kit's one login rule (stamp-lib.sh), after a plain character-set check
case "$AGENT" in
  ''|*[!A-Za-z0-9._-]*) die2 "'$(safe "$AGENT")' is not a valid login (1 to 39 characters, letters, digits and hyphens only; a [bot] suffix is not accepted here)" ;;
esac
stamp_login_ok "$AGENT" || die2 "'$(safe "$AGENT")' is not a valid login (1 to 39 characters, letters, digits and hyphens only; a [bot] suffix is not accepted here)"   # MUT-ONEACCT-LOGINGATE
# 8. the terminal test: stdin and stdout must both be terminals
if [ ! -t 0 ] || [ ! -t 1 ]; then die2 "an agent's shell cannot declare the fallback; a person runs this in their own terminal"; fi   # MUT-ONEACCT-NOTTY
# 9. the plan, or the no-op
NEED_GOV=0; GOV_WAS=$GOVV
case "$GOVV" in
  team) NEED_GOV=1 ;;
  placeholder) NEED_GOV=1; GOV_WAS="[solo / team]" ;;
esac
if [ -n "$DIAL_PATH" ] && [ "$DIAL_MR_N" -eq 1 ] && [ "$DIAL_MR" = one-account ] && [ "$DIAL_AL_N" -eq 1 ] && [ "$DIAL_AL" = "$AGENT" ] && [ "$NEED_GOV" -eq 0 ]; then
  printf '%s\n' "already one-account: .kit/dials.conf declares one-account with AGENT_LOGIN $(safe "$AGENT") and the Governance value is not team; nothing to do. Nothing was written."
  exit 0
fi
print_plan
printf '%s' "Type ONE-ACCOUNT (all caps) to proceed, anything else aborts: "
_word=""
IFS= read -r _word || _word=""
printf '\n'
[ "$_word" = "ONE-ACCOUNT" ] || die2 "not confirmed (you typed '$(safe "$_word")'): the fallback was not declared"
# 10. the writes. The one temp directory (outside the tree) holds the backups for the undo; the EXIT trap is set before it exists and removes it on every exit.
trap 'if [ "$WRITING" -eq 1 ]; then undo_all "stopped unexpectedly"; fi; if [ -n "$TMPF" ]; then rm -f "$TMPF"; fi; if [ -n "$WK" ]; then rm -rf "$WK"; fi' EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
WK=$(mktemp -d) || die2 "cannot make a temp directory"
do_writes
if ! readback; then
  undo_all "$RB_WHY"
  exit 1
fi
trap - INT TERM HUP
WRITING=0
rm -rf "$WK"; WK=""
printf '%s\n' "Changed (nothing is staged or committed; read it with git diff):"
printf '%s' "$CHANGED"
print_next_steps
