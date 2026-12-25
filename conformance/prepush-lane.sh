#!/bin/sh
# prepush-lane.sh — the pre-push CI-parity lane (PREPUSH-CI-PARITY): the ci.yml SCANNER and
# CLASSIFIER, the TWO-STAGE CENSUS, the TWIN-TABLE READER, and the scrubbed serial RUNNER (the dash
# PATH shim, the work root, the ceiling/budget/floor, the listing, the heavy arms, the verdict).
#
# What it changes: NOTHING in the repo. It reads .github/workflows/ci.yml (or --ci-file / KIT_CI_FILE,
#   which must resolve under the repo root) and runs what it derived; its only writes are inside its own
#   mktemp work root, removed best-effort at exit (a leg asserts `git status --porcelain` and
#   `git for-each-ref refs/` are byte-identical across a run).
# Guardrails: the lane executes only what the closed grammar derived, and only as a FIXED argv built with
#   `set --` under `set -f` and an explicit IFS. It NEVER `eval`s or `sh -c`s text read from ci.yml, never
#   applies a job/step `env:` (design §3.1, security C15), and refuses a --ci-file outside the repo root
#   (rc 2); a malformed/unparseable ci.yml is UNVERIFIED, never a best-effort derivation. L4 DISCLOSURE:
#   the runtime guard judges the TOP-LEVEL command only — it never sees the invocations this lane would
#   spawn; the grammar below, not the guard, is what bounds them.
#
# DESIGN OF RECORD: docs/architecture/2026-09-17-prepush-ci-parity-design.md §3.1 (grammar,
# disqualifiers, buckets + precedence, KIT_CI_FILE), §3.7 (work root), §6 (controls), §7 (ceiling).
#
# BUCKETS, in precedence order: context -> heavy -> core-selftest -> untouched-selftest -> core-live.
#   `heavy` is CI JOB PLACEMENT (cf-*, non-vacuity, artifact-gate*, bootstrap, repo-ownership) PLUS any
#   invocation carrying a twin-table `heavy` row. `--derive` prints the SCANNER's answer, and the selftest
#   split is not one of its answers: "touched" is a property of the WORKING TREE, not of ci.yml, and making
#   --derive/--census depend on the tree would make the census verdict move with the listing. THE RUN
#   splits it — a run report prints `core-selftest` / `untouched-selftest`, never the merged label.
#
# JOB-CONDITIONAL — SETTLED: design §3.1 as amended by §10 on 2026-09-17 (the task-1 review round).
#   A job-level conditional `if:` DERIVES, carrying the over-run note. The ruling, as implemented:
#     · a STEP-level `if:` disqualifies the step — always (it gates THAT invocation);
#     · a JOB-level `if: false` disqualifies the job (CI never runs it, so deriving it would invent an
#       invocation CI does not have — the §3.1 `exclude`-twin clause);
#     · any OTHER job-level `if:` does NOT disqualify: it changes WHETHER CI reached the step, never WHAT
#       the step ran. The lane therefore OVER-runs a skipped job — the safe direction — and says so per
#       derived line (`CI-conditional job (if: …)`), which is §7's "says so per step".
#   Every other §3.1 disqualifier (`defaults:`, `container:`, `services:`, `strategy:`/matrix,
#   `continue-on-error:`, a sensitive or `${{ }}`-bearing `env:`) still disqualifies at BOTH levels,
#   because each changes what the invocation IS. MEASURED at this head: 229 derived (131 selftest · 86
#   core-live · 12 heavy) + 31 context — unchanged by the H1/M2/L5 fixes (`--derive` is byte-identical).
#
# WHAT IS PRINTED (tab-separated). FIVE fixed fields, then ZERO TO TWO optional NOTE fields:
#   1 bucket · 2 job · 3 step-line-no · 4 basename · 5 argv (space-joined, may be empty)
#   The notes are SELF-LABELLED and matched by their label PREFIX, never by field index — most derived
#   lines carry neither note, so field 6 is whichever note is present. Fixed RELATIVE order (env note
#   before conditional note) when both are present:
#   · `job env not applied: NAME[, NAME…]` — every literal, non-sensitive env name in scope, WORKFLOW,
#     job and step alike (env is never applied at ANY level, C15); the field keeps its `job env` label
#     whatever the scope of the name.
#   · `CI-conditional job (if: <expr>) — the lane may OVER-run it` — see JOB-CONDITIONAL above. <expr> is
#     the job `if:` value with any trailing YAML `#` comment and any tab stripped, so it cannot split a field.
#   A downstream reader splits on TAB, takes fields 1-5 positionally, and tests any further field against
#   those two prefixes.   context  <job> <line>  <basename|-> <reason>   (context lines carry no notes)
# Header lines start with `#`. A context line is printed only for a run: step (or block scalar) whose
# text MENTIONS `conformance/` — a `run: npm ci` is not the lane's business and is silently ignored.
#
# THREE PASSES over the workflow: the regular-file roster, then a PRE-SCAN for document-level keys
# (a top-level `defaults:`/`env:` binds the whole file wherever it sits — even after `jobs:`), then
# the emitting scan. A step key (`run:`/`if:`/`shell:`/`working-directory:`/`env:`) counts only at
# the step's own key indent: anything deeper is an action input under `with:`, not the step.
#
# THE TWO-STAGE CENSUS (--census; design §3.1/§3.2, security C6/C13/C19/C20). KIT-SELF ONLY — on a
# tree carrying neither kit marker (docs/ROADMAP-KIT.md, .github/workflows/golden-path.yml — the same
# detector green-on-clone.sh uses) it prints `N/A: census is kit-self (…)` and exits 0.
#   DENOMINATOR (tokenizer-INDEPENDENT, deliberately LOOSER than the grammar's basename charset): every
#     mention of conformance/[A-Za-z0-9._-]+\.sh on a non-comment, non-`name:` line, one entry per mention
#     with its line number — so an off-convention basename lands UNACCOUNTED (named), not invisible.
#   NUMERATOR: the derived invocations above.
#   ACCOUNTING: a mention is accounted only if (a) an invocation was DERIVED at that line with that
#     basename, or (b) a `twin`/`exclude`/`ci-copy` row of the SAME basename whose `ci-shape` is a SUBSTRING of that
#     physical line. Basename alone NEVER accounts (C19); a `heavy` row accounts NOTHING. A stale row
#     (ci-shape matching no denominator line), a malformed row, or a `heavy` row without an integer
#     budget-s is a census RED.
# THE TWIN TABLE: conformance/prepush-twins.tsv — its own header states the column contract.
#   THE `ci-copy` KIND (SWAS-1050 E5; design §3.2) accounts a CI mention of a script that exists ONLY as a copy CI makes of a real kit
#   script. Its nine rules, each a row error that reds the census: (1) the copy is absent from the tree (regular files, any entry, HEAD),
#   and with the listing unbuilt every ci-copy row errors; (2) the source (col 4, [a-z0-9-]+, not col 1) is a regular file; (3) the CI file
#   has exactly ONE line that makes the copy from the source (cp, or a redirect into it in the SAME command: no ; && || & between) and every
#   other occurrence of the copy is the script right after sh|bash|dash; (4) the CI file is readable (the census passes its CI file);
#   (5) cols 5 and 6 empty, col 7 set; (6) off a kit tree a row whose copy the CI file never names is carved; (7) never run locally;
#   (8) a row accounts only mentions of its own basename; (9) the summary prints `N ci-copy` beside `N exclude`.
#   `read_twins` grammar-checks EVERY row at read time and exposes the valid rows downstream (task 3's
#   runner) in the SAME seven tab-separated fields: basename·kind·ci-shape·local-argv·expect-rc·budget-s·
#   reason. A `twin` row's local-argv is judged by THE SCANNER'S OWN validator (the row is rendered as a
#   synthetic `sh conformance/<local-argv>` step and fed through the grammar above — there is no second
#   validator), after the closed placeholder set {listing} {branch} {base-board} {head} is neutralised;
#   any other `{`, or a `$`, backtick, quote or backslash, reds the census and the row is NEVER executed.
#   Placeholders are substituted into POSITIONAL PARAMETERS (`set --`), never into a string: see
#   subst_argv() — a branch named `x;$(touch …)` yields one literal token. ph_pass prints ONE TOKEN PER
#   LINE, so the contract assumes no substituted value contains a NEWLINE (git refnames forbid control
#   bytes; {listing}/{base-board} are lane-derived paths) — task 3's runner refuses one explicitly.
#
# Usage: sh conformance/prepush-lane.sh [--require | --best-effort]
#          [--green-on-clone | --exports | --non-vacuity <basename> | --slow | --warranted]
#          [--base <ref>] [--ci-file <path>] [--verbose]     # NO MODE FLAG = THE RUN
#        sh conformance/prepush-lane.sh --job <ci-job-id> [--base <ref>] [--verbose] [--best-effort]   # SWAS-1450: ONE CI job's derived steps; the last line is PARITY-JOB <id>: PASS | PARTIAL | RED | UNVERIFIED
#        sh conformance/prepush-lane.sh --derive | --census [--ci-file <path>] | --selftest | --selftest-group <name> | --help
#          --selftest-group <name> (SWAS-871): one of the committed groups of this lane's own selftest legs (the ST_GROUPS table below the marker), run in its own process; rc 2 for any other name. The pool runs each group as a unit.
#        sh conformance/prepush-lane.sh --plan [--base <ref>]                      # the touched-readers selection; executes nothing
#        sh conformance/prepush-lane.sh --refresh-times [--ci-file <path>]         # pull CI step/job times and 30-day reds with gh (read-only)
#        sh conformance/prepush-lane.sh --log-report [--base <ref>]                # read-only: the run log's wall times and the merged-PR share; executes nothing, no network
# THE RUN LOG (SWAS-568, docs/plans/2026-11-12-prepush-run-log-568-plan.md): every run appends a start and an end record to $HOME/.cache/sparkwright/prepush/<root-commit>/runs.log (SWAS-903: moved from ~/.local/state, which the agent sandbox does not let a session write)
#   (the live log plus three rotated files of about 1 MB each), so the wall time, the units, their peak RSS and each unit's process-id window (fk=, SWAS-1044) can be measured. A per-user measurement cache, never evidence: no switch turns it
#   off, it records no free text and no absolute path (core-selftest units carry their repo-relative target; floor_mb is a digits-only env bound), a write failure is dropped (never a verdict change), and the run never reads it. See the section `THE RUN LOG` below.
# THE TOUCHED-READERS ARM (SWAS-468 and its delta) closes the DEFAULT run: it fills PREPUSH_READERS_BUDGET_S (raise-only, default 300 s) with the
#   CI-derived checks, red-history checks first, then by measured time, and prints the rest as a `CI-ONLY (paste into the PR):` block with each
#   line's red cost and any TIMEOUT-RISK. SWAS-840 adds the NAMED readers (a derived check whose own script text, comment-stripped, names a touched path literally: it starts regardless of the fill
#   while it fits the cap) and the printed readers cap (TR_CAP, 600 s; the arm never runs past it). See the section `TOUCHED READERS` below for the tiers, the time table and its sources.
# THE TOUCHED SELFTESTS (SWAS-811, docs/architecture/2026-11-10-prepush-names-every-selftest-811-design.md): every listed top-level conformance/*.sh, scripts/*.sh or
#   hooks/pre-push whose comment-stripped text names --selftest is run by ONE call per target (`sh conformance/selftest-hermetic.sh <path>`, both faces): unmeasured targets first, then by
#   ascending measured time. SWAS-840 (docs/plans/2026-11-12-prepush-selftest-budget-840-plan.md): no budget cuts a target. PREPUSH_SELFTEST_BUDGET_S (raise-only, default 300 s) is only a printed
#   label (`over the 300 s budget: run anyway`); a call is bounded by ST_CEIL (3600 s of awake time, a plain constant; 2 x for a target in ST_CEIL_WIDE, SWAS-1374), and a kill at it reads UNVERIFIED, never OK and never CI-bound. A target already killed
#   at the ceiling on these bytes (a censored row of ST_CEIL + 1 s or more) is named UNVERIFIED with no call. The `# touched-selftest roster: N (run: K, CI-bound: M, named: X, unmeasured: U)`
#   line counts them. Measured face seconds are kept per BLOB sha in the times state (a cache, never evidence): edited bytes are unmeasured again. On an adopter tree a touched scripts/ or
#   hooks/pre-push selftest is named, not run (kit tree only).
#   When K is not 0 a `# core-selftest coverage:` line follows the over-budget line (SWAS-541): those K targets were run stripped (face a) and in a fresh clone (face b) on this machine (each row gives its result; a CORE_FACE_TARGETS entry ran only --selftest-core); their plain run on the CI runner is CI's to grade. With K = 0 it is not printed.
# THE DEFAULT RUN (no --warranted; PREPUSH-CORE-DEFAULT) proves the change's OWN surface, in this order:
#   the scoped lint of the listing's shell files (shellcheck.sh --listed; the full lock stays in CI) ->
#   the secret scan of <merge-base>..HEAD (`core-secretscan`: secret-scan-wired.sh --range, the PR-range scan
#   CI runs; gitleaks absent is UNVERIFIED and blocks, never a skip) -> the touched selftests (selftest-hermetic, one call per touched target) -> the board gates (when BACKLOG.md is touched) ->
#   the twins. It does NOT run the ~80 CI-derived core-live checks: it counts them in one `core-live: N …
#   NOT run` note. CI runs every one of them; `--warranted` runs them locally. Bucket derivation
#   (--derive, --census, the `buckets:` line) is unchanged — only which buckets EXECUTE differs. The OK
#   verdict STATES ITS SCOPE: `PARITY-CORE: OK (own surface — N CI-derived core-live check(s) not run; …)` on
#   a default run, `PARITY-CORE: OK (K arm(s) from cache, not executed this run)` when --warranted took arms
#   from the cache; FAIL/UNVERIFIED and an unqualified --warranted OK are unchanged.
# THE --warranted CACHE (PREPUSH-CORE-DEFAULT): an arm that PASSED is recorded under
#   $HOME/.local/state/sparkwright/prepush/<root-commit>/passed, keyed by a cksum of `git ls-tree -r HEAD`   (SWAS-903: this is the ONE file that stays under ~/.local/state: a pass cache an agent could forge must not sit in a directory the agent sandbox lets it write, so inside the sandbox --warranted runs every arm and says so)
#   minus the bookkeeping paths (BACKLOG.md, CHANGELOG.md, docs/reviews|plans|architecture/); the next
#   --warranted run on the same tree prints `SKIP … passed at <head> on this tree` for it. TWO KEYS: core-live
#   arms key on the FULL tree (whitespace-clean, owner-step-markers, check-links, roadmap-current,
#   decision-id-live and citation-* grade BACKLOG.md/CHANGELOG.md/docs/, so a bookkeeping-only commit re-runs
#   them); the heavy arms key on the tree minus those bookkeeping paths and say so on their SKIP line. A FAIL
#   (or a tool-absent `SKIP` output) is never recorded; any uncommitted/untracked change, an unusable/foreign/
#   world-writable state dir, or PREPUSH_NO_CACHE=1 means no cache (one note, every arm runs). Never the
#   default run, never the board gates. A LOCAL CONVENIENCE, NEVER EVIDENCE: per-user, forgeable, unread by CI.
# --warranted (PREPUSH-BATTERY-CHANGE-SCOPED, R-C11 condition 6): runs the CI-derived core-live checks (a
#   superset of the pre-PREPUSH-CORE-DEFAULT default) and then exactly the CLOSED,
#   listing-derived set of Tier-2 arms (warranted_derive) serially, in the fixed order
#   claims -> non-vacuity <b>.sh... -> green-on-clone. It takes NO operand, has NO environment
#   toggle, is rc 2 beside ANY single heavy-arm flag (in either order), and is unreachable from the
#   pre-push dial — the router forwards it as a fixed token, exactly like the other heavy flags.
#   Before each arm the memory floor is re-read (heavy_allowed) and a concurrency guard (heavy_busy)
#   refuses the arm if another heavy-shaped process (green-on-clone.sh, non-vacuity.sh,
#   adopter-export, claims-registry.sh, or `verify.sh --require`) is already running, excluding the
#   lane's own descendants. HONEST CEILINGS (R-C11 condition 5, disclosed not closed): (a) the
#   check-then-run is a RACE — another heavy process can start in the window between the check and
#   the exec; (b) a local user can cause a refusal (a denial of service) merely by running a process
#   whose command line contains one of the five listed strings; (c) the guard is NAME-BASED and
#   reads only what `ps` shows it — a restricted `ps` (another user's processes, a container
#   boundary) leaves it blind to heavy work it cannot see.
# THE HEAVY-ARM LOCK (SWAS-278b, design 2026-10-17-guard-dev-clone-prepush-design.md §6.2): the heavy phase of a run — core-selftest
#   (the default run too), core-live and every Tier-2 arm — holds ONE kernel flock on $HOME/.cache/sparkwright/heavy-arm.lock (SWAS-903: moved from ~/.local/state),
#   taken before the first heavy unit and released after the last. A second run WAITS (polls every 15 s, prints the holder every 5 min)
#   within one 5400 s budget per run, then every remaining heavy unit is UNVERIFIED, never OK. flock(1), else /usr/bin/perl; neither,
#   a symlinked or foreign-owned lock path or an unsafe state dir is UNVERIFIED too. The lock is never broken or deleted; children run
#   with descriptor 9 closed; there is no ancestor re-entry and no environment knob. heavy_busy stays as a second check.
#   The --warranted cache honours only records its OWN tree produced (field 4 = the physical root; the SKIP line names it) and is off
#   when `git ls-files -v` shows a tag other than H, core.sparseCheckout is on, or a configured clean/smudge/process filter is applied to a tracked path
#   (`git check-attr`; a filter configured but applied by no path — a host-wide git-lfs — leaves it on; a check-attr that fails or prints an unreadable stream turns it off).
# Board gates (PREPUSH-BOARD-GATES-PARITY): when the listing contains BACKLOG.md the core also runs the
#   live conformance/backlog-*.sh / board-*.sh / roadmap-current.sh `check control` rows of verify.sh (no
#   --selftest) as `core-board` rows, derived from the registry; a FAIL fails PARITY-CORE, and zero derived
#   rows, or a registry row naming a board script that was not derived, is a FAIL.
#   Otherwise: `skipped: board gates — BACKLOG.md not in the diff`.
# THE --job MODE (SWAS-1450, docs/architecture/2026-12-17-ci-local-map-1450-design.md and its errata E1-E4): `--job <ci-job-id>` runs exactly what the lane DERIVES from that one ci.yml job (conformance/ci-local-map.tsv says how far each job of
#   every PR-triggered workflow reaches), plain and in file order: core-live lines under CEIL, selftest lines under SELFCEIL (CI runs them plain, so all of them, touched or not), heavy lines behind the heavy-arm lock and the memory floor under
#   their row's budget-s, and each twin row that accounts a step of the job. A step the lane cannot run is NAMED, never skipped: `CI-ONLY: <what> — <reason>`. A matrix job runs the unsharded arm SHARD_ARMS names for it (--shard is never stripped), or is
#   CI-ONLY with the manual command; a join whose map word is aggregator runs each need named <id>-<digits> as a job of its own and names every other need CI-ONLY. A step that never names conformance/ is invisible to the scanner: the footer counts
#   those (`not a conformance step (not run, not graded here): K`). The last line is `PARITY-JOB <id>: PASS` (rc 0) · `PARTIAL (N run green; M CI-only: <reasons>)` · `RED (…)` · `UNVERIFIED (…)` (rc 1); a PARTIAL is never a PASS, and a job that
#   ran nothing is UNVERIFIED. --best-effort moves the rc to 0 and changes no word. Only a job of ci.yml is derived; every other workflow's job is CI-ONLY today. It takes no other mode, heavy arm, --warranted or --plan (rc 2).
# Exit: 0 = PARITY-CORE: OK (or any verdict under --best-effort) / derived / census clean / PARITY-JOB PASS · 1 = a
#       core FAIL or UNVERIFIED, a census red, or a --selftest failure · 2 = --help (the kit's usage
#       convention), two heavy arms (--warranted included), --job beside a mode, a heavy arm, --warranted or --plan, --job with no id or an id naming no job of a PR-triggered workflow (the job list is printed), --require with --best-effort, an unknown
#       flag (never forwarded), a --base outside the closed charset or naming no commit, a --ci-file
#       outside the repo root or
#       naming nothing, or any other usage error. POSIX sh; dash-clean.
set -eu

TAB=$(printf '\t')
CI_DEFAULT=".github/workflows/ci.yml"

usage() {
  sed -n '/^# Usage:/,/^#       naming nothing/p' "$0" | sed 's/^# \{0,1\}//'
  echo "See the header of $0 for the grammar, the buckets and the honest ceiling."
}

die2() { printf 'prepush-lane: %s\n' "$1" >&2; exit 2; }

# --------------------------------------------------------------- work root (design §3.7, minimal)
WORK=""
# SWAS-428: the live arm's process group dies with the lane (a terminal Ctrl-C reaches only the lane's own group now).
cleanup() {
  trap '' INT TERM HUP   # a second signal (a TERM storm) must not re-enter this body and abandon the kill half-done
  arm_trap_kill
  pool_interrupt_u       # SWAS-868: units finished but not yet printed are listed UNV
  rl_end INTERRUPTED -   # SWAS-568: a run that ends here without a verdict is logged INTERRUPTED (rc unknown); a no-op once the end record is written
  hl_release; [ -n "$WORK" ] && rm -rf "$WORK" 2>/dev/null; return 0   # best-effort: a trap that
}                                                                      # FAILS would override exit 0
trap 'cleanup' EXIT
# INT/TERM must EXIT (security L4): a handler that merely returns 0 resumes the script with its work
# root already deleted. 130/143 are the conventional signal rcs; EXIT then re-cleans harmlessly.
trap 'cleanup; exit 130' INT; trap 'cleanup; exit 143' TERM; trap 'cleanup; exit 129' HUP

# repo root, physical. Every path below is relative to it.
root_or_die() {
  _r=$(git rev-parse --show-toplevel 2>/dev/null) || die2 "not a git repository"
  ROOT=$(cd "$_r" && pwd -P) || die2 "cannot resolve the repo root"
}

# TWO RULES, deliberately SEPARATE (reviewer I-3). CONTAINMENT ("the file may not sit outside the
# root") binds in EVERY mode and runs before anything else. EXISTENCE ("the file is there") is a
# property of the tree being scanned, so it is deferred to the point of USE — --census applies its
# kit-self N/A first, and an adopter export with no .github/workflows/ci.yml is N/A rc 0, not rc 2.
#
# ci_path <path> -> the path RELATIVE to $ROOT, or rc 2 (CONTAINMENT only). Realpaths the directory
# (pwd -P) so a symlink or a `..` escape cannot leave the root (design §3.1 KIT_CI_FILE, security C8).
ci_path() {
  case $1 in
    /*) _a=$1 ;;
     *) _a=$ROOT/$1 ;;
  esac
  _d=$(dirname "$_a")
  _b=$(basename "$_a")
  _d=$(cd "$_d" 2>/dev/null && pwd -P) || die2 "--ci-file: no such directory: $(dirname "$_a")"
  _a=$_d/$_b
  case $_a in
    "$ROOT"/*) ;;
    *) die2 "--ci-file resolves outside the repo root: $_a" ;;
  esac
  printf '%s\n' "${_a#"$ROOT"/}"
}

# ci_exists_or_die <rel> — the EXISTENCE rule. A path that names NOTHING is a usage error (rc 2),
# like a missing directory; UNVERIFIED (rc 1) is reserved for a file that EXISTS but cannot be
# parsed (a symlink, a directory, a malformed body).
ci_exists_or_die() {
  [ -e "$ROOT/$1" ] || [ -L "$ROOT/$1" ] || die2 "--ci-file: no such file: $ROOT/$1"
}

# resolve_ci <path> -> rel, or rc 2 — both rules, for the modes that scan immediately (--derive).
resolve_ci() { _p=$(ci_path "$1") || exit $?; ci_exists_or_die "$_p"; printf '%s\n' "$_p"; }

# --------------------------------------------------------------------------------- the derivation
derive() {
  _ci=$1
  printf '# ci-file: %s\n' "$_ci"
  [ "$_ci" = "$CI_DEFAULT" ] || printf '# UNVERIFIED: derived from a non-CI file\n'
  if [ ! -f "$ROOT/$_ci" ] || [ -L "$ROOT/$_ci" ]; then
    printf '# UNVERIFIED: unparseable ci.yml (not a regular file)\n'; return 1
  fi
  if ! grep -q '^jobs:[ 	]*$' "$ROOT/$_ci"; then
    printf '# UNVERIFIED: unparseable ci.yml (no top-level jobs: block)\n'; return 1
  fi
  if grep -q "^[ ]*$TAB" "$ROOT/$_ci"; then
    printf '# UNVERIFIED: unparseable ci.yml (tab in indentation)\n'; return 1
  fi
  WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/prepush-XXXXXX")}
  # the existence oracle: REGULAR files only (-type f excludes symlinks), non-recursive.
  find conformance -maxdepth 1 -type f -name '*.sh' -print > "$WORK/scripts" 2>/dev/null || :
  # three passes: the file roster, then the pre-scan for document-level keys, then the emitting scan.
  LC_ALL=C awk "$SENSFN$AWKPROG" "$WORK/scripts" "$ROOT/$_ci" "$ROOT/$_ci"
}

# The §3.1 SENSITIVE-NAME oracle, factored out because BOTH awk programs below need it (the scanner
# judges a ci.yml `env:` name; read_twins judges an `env` ROW's NAME=value). One list, two readers.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
SENSFN='
function sens(n,  u) { u=toupper(n)
  return (index(u,"TOKEN") || index(u,"SECRET") || index(u,"PASSWORD") ||
    u ~ /^(PATH|IFS|HOME|TMPDIR|BASH_ENV|ENV|CDPATH|LANG|NODE_OPTIONS|PYTHONPATH|PERL5OPT|RUBYOPT|HERMETIC_BASE)$/ ||
    u ~ /^(LD_|DYLD_|GIT_|GH_|KIT_|LC_|XDG_|SSH_|BOARD_CLAIM_|PREPUSH_)/) }
'

# The scanner. Reads the regular-file roster first (FNR==NR), then the workflow.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
AWKPROG='
BEGIN { SEP=sprintf("%c",28); SQ=sprintf("%c",39); DQ=sprintf("%c",34); TB=sprintf("%c",9)
        jni=-1; jchild=-1; sdi=-1; skey=-1; envlvl=-1; insteps=0; instep=0; inblk=0 }
function trim(s) { sub(/^[ \t]+/,"",s); sub(/[ \t]+$/,"",s); return s }
function ind(s,  i) { if (s ~ /^[ \t]*$/) return -1; i=match(s,/[^ ]/); return i-1 }
function key(s,  p) { p=index(s,":"); return p ? substr(s,1,p) : s }
function val(v) {
  return (v ~ /^[A-Za-z0-9._\/=-]+$/ && v !~ /(^|\/)\.\.(\/|$)/ && substr(v,1,1) != "/" && substr(v,1,1) != "~") }
function tokok(t,  q,e,p) {
  q=substr(t,1,1); e=substr(t,length(t),1)
  if ((q==SQ || q==DQ) && length(t) >= 2 && e==q) { t=substr(t,2,length(t)-2); if (index(t,q)) return 0 }
  if (t ~ /^--[a-z0-9-]+$/) return 1
  if (t ~ /^--[a-z0-9-]+=/) { p=index(t,"="); return val(substr(t,p+1)) }
  if (substr(t,1,1)=="-") return 0   # a BARE operand may not start with `-`: only the two --flag
  return val(t) }                    # forms above are accepted (the --base rule shape of design 3.1)
# unq — strip the ONE balanced quote pair tokok admits (M2): tokok validates the INNER value, so the raw token would hand the check literal quote characters the shell would never have passed on.
function unq(t,  q,e) { q=substr(t,1,1); e=substr(t,length(t),1)
  return ((q==SQ || q==DQ) && length(t) >= 2 && e==q) ? substr(t,2,length(t)-2) : t }
# parse <run value> -> 1 and sets g_base/g_argv, or 0 and sets g_r. The closed grammar, design 3.1.
function parse(s,  n,i,a,q,e) {
  sub(/\r$/,"",s); s=trim(s)
  if (index(s,"${{")) { g_r="carries a ${{ }} expression"; return 0 }
  if (index(s,TB))    { g_r="tab inside the run value"; return 0 }
  q=substr(s,1,1); e=substr(s,length(s),1)
  if ((q==SQ || q==DQ) && length(s) >= 2 && e==q) s=trim(substr(s,2,length(s)-2))
  n=split(s,a," ")
  if (n < 2 || a[1] != "sh") { g_r="not a bare `sh conformance/<x>.sh` invocation"; return 0 }
  if (a[2] !~ /^conformance\/[a-z0-9-]+\.sh$/) { g_r="script path outside the closed charset: " a[2]; return 0 }
  if (!(a[2] in SCR)) { g_r="no such regular file: " a[2]; return 0 }
  g_base=substr(a[2],13); sub(/\.sh$/,"",g_base); g_argv=""
  for (i=3; i<=n; i++) {
    if (!tokok(a[i])) { g_r="operand outside the closed charset: " a[i]; return 0 }
    g_argv = g_argv (g_argv=="" ? "" : " ") unq(a[i]) }
  return 1 }
function heavy(j) {
  return (j ~ /^cf-/ || j ~ /^artifact-gate/ || j=="non-vacuity" || j=="bootstrap" || j=="repo-ownership") }
function srec(ok,ln,b,a,r,m) {   # a context record is kept only when the text MENTIONED conformance/
  if (!ok && !m) return
  sn++; sb[sn] = ok SEP ln SEP b SEP a SEP r }
function dset(sc,r) { if (sc=="job") { if (jdisq=="") jdisq=r }
                      else if (sc=="workflow") { if (wdisq=="") wdisq=r }
                      else { if (sdisq=="") sdisq=r } }
function addl(a,b) { return (b=="" ? a : (a=="" ? b : a ", " b)) }
function addenv(sc,n) { if (sc=="job") jenv=addl(jenv,n)
                        else if (sc=="workflow") wenvn=addl(wenvn,n)
                        else senv=addl(senv,n) }
# pscx — a MULTI-LINE PLAIN SCALAR `run:` (H1). YAML folds a deeper continuation line into the SAME
# scalar, so `run: sh conformance/x.sh` + `  --dir /etc` is ONE command: deriving the first physical line alone would run a TRUNCATED invocation and report it OK. The WHOLE step is context.
function pscx(  pf) { if (psi>0) { split(sb[psi],pf,SEP)
    sb[psi]="0" SEP pf[2] SEP "-" SEP "" SEP "multi-line plain scalar" }
  psi=0 }
# PRE-SCAN pass (the SECOND read of the workflow, before any emission): document-level keys bind the
# whole file wherever they sit, so `defaults:`/`env:` placed AFTER jobs: must still disqualify jobs
# that a single forward pass would already have flushed.
function prescan(  l,t2,i2,n2) {
  l=$0; sub(/\r$/,"",l)
  if (l ~ /^[ \t]*$/) return
  t2=trim(l); if (substr(t2,1,1)=="#") return
  i2=ind(l)
  if (i2==0) { wenv=0
    if (t2 ~ /^defaults:/) dset("workflow","workflow-level defaults:")
    else if (t2 ~ /^env:/) wenv=1
    return }
  if (!wenv) return
  n2=key(t2); sub(/:$/,"",n2)
  if (index(l,"${{")) dset("workflow","workflow env value carries a ${{ }} expression: " n2)
  else if (sens(n2)) dset("workflow","workflow env carries a sensitive name: " n2)
  else addenv("workflow",n2) }
function closeblk(  i,f) {
  if (blkbad != "") srec(0,blkline,"-","","block scalar is not all-conforming: " blkbad,blkm)
  else if (blkn==0) srec(0,blkline,"-","","empty block scalar",blkm)
  else for (i=1; i<=blkn; i++) { split(bb[i],f,SEP); srec(1,f[1],f[2],f[3],"",1) }
  inblk=0; blkn=0; blkbad="" }
function sflush(  i,f) {
  for (i=1; i<=sn; i++) { split(sb[i],f,SEP)
    if (f[1]=="1" && sdisq != "") { f[1]="0"; f[3]="-"; f[4]=""; f[5]=sdisq }
    jn++; jb[jn] = f[1] SEP f[2] SEP f[3] SEP f[4] SEP f[5] SEP senv }
  sn=0; sdisq=""; senv=""; instep=0 }
function jflush(  i,f,bk,nt,d) {
  if (inblk) closeblk()
  sflush()
  d = (wdisq != "" ? wdisq : jdisq)
  for (i=1; i<=jn; i++) { split(jb[i],f,SEP)
    if (f[1]=="1" && d != "") { f[1]="0"; f[3]="-"; f[4]=""; f[5]=d }
    if (f[1]=="0") { printf "context\t%s\t%s\t%s\t%s\n", job, f[2], f[3], f[5]; continue }
    bk = heavy(job) ? "heavy" : (f[4] ~ /(^| )--selftest( |$)/ ? "selftest" : "core-live")
    nt = addl(addl(wenvn,jenv),f[6])          # workflow, job, step names alike: env is NEVER applied
    nt = (nt=="" ? "" : "\tjob env not applied: " nt)
    if (jcond != "") nt = nt "\tCI-conditional job (if: " jcond ") — the lane may OVER-run it"
    printf "%s\t%s\t%s\t%s\t%s%s\n", bk, job, f[2], f[3], f[4], nt }
  jn=0; jdisq=""; jenv=""; jcond=""; envlvl=-1 }
FNR==1 { nfile++ }
nfile==1 { SCR[$0]=1; next }    # pass 1: the regular-file roster
nfile==2 { prescan(); next }    # pass 2: document-level keys
{                               # pass 3: the emitting scan
  line=$0; sub(/\r$/,"",line)
  if (inblk) {
    if (line ~ /^[ \t]*$/) next
    if (ind(line) > blkind) {
      t=trim(line)
      if (substr(t,1,1)=="#") next
      if (index(line,"conformance/")) blkm=1
      if (blkbad=="") { if (parse(line)) { blkn++; bb[blkn]=FNR SEP g_base SEP g_argv }
                        else blkbad=g_r }
      next }
    closeblk() }
  if (line ~ /^[ \t]*$/) next
  t=trim(line); if (substr(t,1,1)=="#") next
  i=ind(line)
  if (i==0 && t ~ /^jobs:[ \t]*$/) { jflush(); injobs=1; jni=-1; job=""; next }
  if (i==0) { if (injobs) { jflush(); injobs=0 } next }
  if (!injobs) next
  if (jni<0) jni=i
  if (i<jni) { jflush(); injobs=0; next }
  dash = (t ~ /^- / || t=="-")
  # H1, BEFORE any flush: ANY line after a plain-scalar `run:` that is deeper than the step key is the
  # SECOND LINE of that scalar — a `- `-led one included (Psych folds it); a sibling step or key never is.
  if (pscont) { pscont=0; if (i>skey) { pscx(); next } }
  if (i==jni && !dash) { jflush(); job=key(t); sub(/:$/,"",job)
                         jchild=-1; insteps=0; sdi=-1; envlvl=-1; next }
  if (jchild<0 && i>jni) jchild=i
  if (i==jchild && !dash) {
    sflush(); insteps=0; envlvl=-1
    if (t ~ /^steps:/) { insteps=1; sdi=-1 }
    # A JOB-level `if:` is NOT a blanket disqualifier — see the JOB-CONDITIONAL note in the header.
    # `if: false` (the enumerated never-runs token, normalised like verify-enforced-wired.sh::jobif)
    # IS: CI never runs it, so deriving it would invent an invocation CI does not have.
    else if (t ~ /^if:/) { v2=substr(t,4); gsub(/[ \t]/,"",v2); gsub(SQ,"",v2); gsub(DQ,"",v2)
                           if (tolower(v2)=="false") dset("job","job if: false")
                           else { jcond=trim(substr(t,4))          # strip a trailing YAML comment and
                                  sub(/[ \t]+#.*$/,"",jcond)       # any tab: the note is ONE field
                                  gsub(/\t/," ",jcond); jcond=trim(jcond) } }
    else if (t ~ /^(defaults|container|services|strategy|continue-on-error):/) dset("job","job key " key(t))
    else if (t ~ /^env:/) { envlvl=i; envscope="job" }
    next }
  if (envlvl>=0 && i>envlvl) {
    nm=key(t); sub(/:$/,"",nm)
    if (index(line,"${{")) dset(envscope, envscope " env value carries a ${{ }} expression: " nm)
    else if (sens(nm)) dset(envscope, envscope " env carries a sensitive name: " nm)
    else addenv(envscope, nm)
    next }
  if (envlvl>=0 && i<=envlvl) envlvl=-1
  if (!insteps) next
  if (dash && (sdi<0 || i<=sdi)) { sflush(); sdi=i; instep=1; skey = (t ~ /^- /) ? i+2 : -1 }
  if (!instep) next
  # A lone `-` OPENS the step but carries no key: leave skey unset so the FIRST real key line (at its
  # own, deeper indent) sets it — defaulting skey to the dash indent would drop that key silently.
  if (t=="-") next
  k=t; sub(/^- /,"",k); ki = (t ~ /^- /) ? i+2 : i
  # A FLOW-MAPPING step (`- {run: …}`) is outside the block-mapping grammar: it derives nothing, and
  # without this it would EMIT nothing either, vanishing silently on an adopter tree (no census) — L5.
  if (substr(k,1,1)=="{") { if (index(line,"conformance/")) srec(0,FNR,"-","","flow-mapping step",1)
                            next }
  # A step key is judged ONLY at the key indent of that step: a `run:`/`shell:` nested deeper is an
  # action input under `with:` (or any other mapping), never the command of the step (design §3.1).
  if (skey<0) skey=ki
  if (ki != skey) next
  if (k ~ /^env:/) { envlvl=ki; envscope="step"; next }
  if (k ~ /^(if|working-directory|shell|continue-on-error):/) { dset("step","step key " key(k)); next }
  if (k ~ /^run:/) {
    v=k; sub(/^run:[ \t]*/,"",v); m = index(line,"conformance/") ? 1 : 0
    if (v ~ /^[|>][-+]?[ \t]*$/) {
      inblk=1; blkind=ki; blkline=FNR; blkn=0; blkm=0
      blkbad = (substr(v,1,1)==">" ? "folded scalar" : "") }
    else { pn0=sn
           if (parse(v)) srec(1,FNR,g_base,g_argv,"",m); else srec(0,FNR,"-","",g_r,m)
           pscont=1; psi=(sn>pn0 ? sn : 0) }   # arm the continuation test for the NEXT line
    next }
}
END { jflush() }
'

# =========================================================== the twin table + the two-stage census
TWINS_REL="conformance/prepush-twins.tsv"

# read_twins: validates EVERY row of the twin table at read time. Valid rows land in $WORK/twins.ok
# in the SAME seven tab-separated fields the table carries (the shape task 3's runner consumes);
# every malformed row lands in $WORK/twins.err as `<line>: <reason>` and reds the census. Nothing is
# ever executed here. The `env` NAME is judged by the SAME sens() oracle the scanner uses.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
TWPROG='
BEGIN { FS="\t"; SQ=sprintf("%c",39); DQ=sprintf("%c",34); BT=sprintf("%c",96)
        split("listing branch base-board head",PH," ")
        # ENT: every conformance/*.sh entry of ANY kind. CIT: the CI file text. CIOK=0 (unreadable, or empty: the first getline reads no line) never carves.
        while ((getline ln < ENTRIES) > 0) ENT[ln]=1
        while ((getline ln < HEADLS) > 0) HD[ln]=1      # HD: what HEAD tracks under conformance/
        ln = ""; CIOK = (CIF != "" && (getline ln < CIF) > 0); CIT = ""
        if (CIOK) { CIT = ln; while ((getline ln < CIF) > 0) CIT = CIT "\n" ln }
        ncl = split(CIT, CL, "\n") }
# dupph — a token may carry a placeholder AT MOST ONCE. This is a CONSERVATIVE AUTHORING RESTRICTION,
# not a correctness guard: ph_pass re-scans the remainder after each substitution, so a repeat would in
# fact be substituted correctly. The restriction keeps the argv of a row READABLE AS WRITTEN — one
# occurrence per placeholder per token, so the token a reviewer sees in the table has the same shape
# as the token the runner executes. (No apostrophes in this awk program: it is a single-quoted string.)
# Widening the rule later is safe; narrowing it once rows exist is not.
function dupph(s,   n,i,j,tok,p,c,r) {
  n=split(s,tok," ")
  for (i=1;i<=n;i++) for (j=1;j<=4;j++) {
    p="{" PH[j] "}"; c=0; r=tok[i]
    while (index(r,p)) { c++; r=substr(r,index(r,p)+length(p)); if (c>1) return 1 }
  }
  return 0 }
# --- the ci-copy kind (SWAS-1050 E5; design §3.2, the nine rules in the header above) ---------------------------------
# ccskip: a comment or name: line is no command (the census denominator skips the same lines). ccbody strips a YAML run: key.
function ccskip(l,   t) { t=l; sub(/\r$/,"",t); sub(/^[ \t]+/,"",t); return (substr(t,1,1)=="#" || t ~ /^-[ ]*name:/ || t ~ /^name:/) }
function ccbody(l) { sub(/^[ \t]*(-[ \t]+)?run:[ \t]*/,"",l); return l }
function ccre(s) { gsub(/[.]/,"[.]",s); return s }
# ccprevok: may a shell command start right after the text p? (line start, or after if/then/else/!, a pipe, && || or ;)
function ccprevok(p) {
  sub(/[ \t]+$/,"",p)
  if (p == "") return 1
  if (p ~ /(^|[ \t;&|(])(if|then|else|!)$/) return 1
  if (p ~ /[;|]$/ || p ~ /&&$/) return 1
  return 0 }
# ccrun: pre is the text before an occurrence; it must end in sh, bash or dash at an allowed command start.
function ccrun(pre,   s) {
  if (!match(pre, /(^|[ \t;&|!(])(sh|bash|dash)[ \t]+$/)) return 0
  s = RSTART; if (substr(pre, s, 1) ~ /[ \t;&|!(]/) s++
  return ccprevok(substr(pre, 1, s - 1)) }
function ccnameend(c) { return (c == "" || c ~ /[ \t;&|)]/) }
# cclast: after the cp copy argument only the end of the command may follow, so the copy is the last argument of the cp.
function cclast(t) { return (t ~ /^[ \t\r]*($|[;&|)])/) }
# ccfind: the first position of the literal w in l that is a whole path (no path character on either side), else 0
function ccfind(l, w,   o, q, r, pc, nc) {
  o = 0; r = l
  while ((q = index(r, w)) > 0) {
    pc = (o + q > 1) ? substr(l, o + q - 1, 1) : ""; nc = substr(l, o + q + length(w), 1)
    if ((pc == "" || pc !~ /[A-Za-z0-9._\/-]/) && (nc == "" || nc !~ /[A-Za-z0-9._\/-]/)) return o + q
    o += q; r = substr(r, q + 1) }
  return 0 }
# cccreate: does this line make the copy from the source (rule 3 a)? cp src copy, or a redirect into the copy with the source read
# earlier in the SAME command (no ; && || & between them; a pipe is fine); an append (>>) makes nothing.
function cccreate(l, b, src,   cpp, srp, rs, re, ps, pr, seg) {
  cpp = "conformance/" b ".sh"; srp = "conformance/" src ".sh"
  if (match(l, "cp[ \t]+" ccre(srp) "[ \t]+" ccre(cpp))) { rs = RSTART; re = RSTART + RLENGTH
    if (ccprevok(substr(l, 1, rs - 1)) && ccnameend(substr(l, re, 1)) && cclast(substr(l, re))) return 1 }   # CC3CP
  pr = 0; if (match(l, ">[ \t]*" ccre(cpp)) && ccnameend(substr(l, RSTART + RLENGTH, 1))) pr = RSTART   # CC3R
  if (pr > 1 && substr(l, pr - 1, 1) == ">") pr = 0   # CC3APP
  ps = ccfind(l, srp)
  if (pr == 0 || ps == 0 || ps >= pr) return 0
  seg = substr(l, ps, pr - ps)
  if (seg ~ /[;&]/ || index(seg, "||") > 0) return 0   # CC3SEMI
  return 1 }
# ccrule3: exactly one CI line makes the copy from its source, and every other occurrence of the copy is a run: sh|bash|dash <copy>.
function ccrule3(b, src,   cpp, i, l, ncre, nbad, rest, off, q, pre, good) {
  cpp = "conformance/" b ".sh"; ncre = 0; nbad = 0
  for (i = 1; i <= ncl; i++) {
    l = CL[i]; if (index(l, cpp) == 0 || ccskip(l)) continue
    l = ccbody(l)
    if (cccreate(l, b, src)) { ncre++; if (ncre > 1) nbad = 1; continue }
    rest = l; off = 0
    while ((q = index(rest, cpp)) > 0) {   # CC3OCC
      pre = substr(l, 1, off + q - 1)
      good = (ccrun(pre) && ccnameend(substr(rest, q + length(cpp), 1)))   # CC3B
      if (!good) nbad = 1
      off += q + length(cpp) - 1; rest = substr(rest, q + length(cpp)) } }
  if (ncre == 0) return "no CI line makes this copy from its source"   # CC3A
  if (nbad) return "a second CI line writes this copy"
  return "" }
# ccerr: a ci-copy row, rules 5, 1, 2, 4, 6 and 3 in that order; "" is a pass. CCCARVE=1 is the off-kit carve (rule 6).
function ccerr(b, shp, la, xrc, bs, rsn,   cpp, srp) {
  cpp = "conformance/" b ".sh"; CCCARVE = 0
  if (shp == "") return "a ci-copy row needs a ci-shape"
  if (xrc != "" || bs != "") return "a ci-copy row leaves expect-rc and budget-s empty"
  if (rsn == "") return "a ci-copy row needs a reason"
  if (!LISTOK) return "the tree listing could not be built, so the copy cannot be proved absent"   # CC1L
  if ((cpp in SCR) || (cpp in ENT) || (cpp in HD)) return "a ci-copy names a script the tree carries: " cpp   # CC1
  if (la !~ /^[a-z0-9-]+$/ || la == b) return "a ci-copy needs a local-argv naming its source script ([a-z0-9-]+, never its own basename): " la
  srp = "conformance/" la ".sh"
  if (!(srp in SCR)) return "not a regular file under the repo root: " srp   # CC2
  if (!CIOK) return "the CI file is unreadable, so no copy can be proved"   # CC4
  if (OFFKIT && !index(CIT, cpp)) { CCCARVE = 1; return "" }   # CC6
  return ccrule3(b, la) }
NR==FNR { SCR[$0]=1; next }
/^[ \t]*$/ { next }
/^#/ { next }
{
  e=""; b=$1; k=$2; shp=$3; la=$4; xrc=$5; bs=$6; rsn=$7
  miss = (k != "ci-copy") && !(("conformance/" b ".sh") in SCR); cv = 0
  if (NF != 7) e="expected 7 tab-separated fields, got " NF
  else if (b !~ /^[a-z0-9-]+$/) e="basename outside [a-z0-9-]+: " b
  else if (k !~ /^(twin|exclude|heavy|env|ci-copy)$/) e="unknown kind: " k
  else if (xrc != "" && xrc !~ /^[0-9]+$/) e="expect-rc is not an integer: " xrc
  else if (k=="twin" && (shp=="" || la=="")) e="a twin row needs a ci-shape and a local-argv"
  else if (k=="exclude" && (shp=="" || rsn=="")) e="an exclude row needs a ci-shape and a reason"
  else if (k=="heavy" && bs !~ /^[0-9]+$/) e="a heavy row needs an integer budget-s: [" bs "]"
  else if (k=="env" && la !~ /^[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9._\/=-]+$/) e="an env row needs a local-argv NAME=value: [" la "]"
  else if (k=="env" && sens(substr(la,1,index(la,"=")-1))) e="an env row may not carry a sensitive name: " substr(la,1,index(la,"=")-1)
  else if (k=="twin" && dupph(la)) e="local-argv repeats a placeholder within one token (at most one occurrence per token): " la
  else if (k=="twin") { t=la
    gsub(/\{listing\}|\{branch\}|\{base-board\}|\{head\}/,"placeholder",t)
    if (index(t,"{") || index(t,"}") || index(t,"$") || index(t,SQ) || index(t,DQ) || index(t,BT) || index(t,"\\"))
      e="local-argv carries a forbidden character, or a placeholder outside {listing} {branch} {base-board} {head}: " la }
  else if (k=="ci-copy") { e=ccerr(b, shp, la, xrc, bs, rsn); cv=CCCARVE }
  # THE CARVE, decided LAST: only a row that passed EVERY test above, off the kit tree, whose script is truly
  # absent (no file, no symlink, no directory) and which the CI file of this tree never names. Anything else is an error.
  if (e == "" && miss) {
    if (OFFKIT && CIOK && !(("conformance/" b ".sh") in ENT) && !(("conformance/" b ".sh") in HD) && !index(CIT, "conformance/" b ".sh")) cv = 1
    else e="not a regular file under the repo root: conformance/" b ".sh"
  }
  if (e != "") print FNR ": " e > ERR; else if (cv) print $0 > CARVED; else print $0 > OK
}
'
# off_kit — THE one kit-marker test (census and the twin reader both call it): a tree carrying neither
# marker is not the kit. Both markers are control-plane and export-ignored, so an adopter tree lacks both.
off_kit() { [ ! -f docs/ROADMAP-KIT.md ] && [ ! -f .github/workflows/golden-path.yml ]; }
# read_twins also CARVES (off the kit tree only): a row whose ONLY defect is a script this tree does not
# carry goes to $WORK/twins.carved — counted and noted by the run, never to twins.ok, never executed.
# read_twins [ci-file] — the CI file the lane derives from is DATA for the carve test and for the ci-copy rules (E5 rule 4: the census passes its CI file too).
# The carve stays off in the census: census() returns N/A off the kit tree before it reads the table, so OFFKIT is always 0 there.
read_twins() {
  : > "$WORK/twins.ok"; : > "$WORK/twins.err"; : > "$WORK/twins.carved"
  [ -f "$TWINS_REL" ] || return 0
  _off=0; ! off_kit || _off=1; _lok=1
  # FAIL CLOSED: if the working-tree listing or HEAD listing cannot be built, nothing carves, and no ci-copy row passes (_lok, E5 rule 1).
  find conformance -maxdepth 1 -name '*.sh' > "$WORK/twins.entries" 2>/dev/null || { : > "$WORK/twins.entries"; _off=0; _lok=0; }
  git ls-tree --name-only HEAD conformance/ > "$WORK/twins.head" 2>/dev/null || { : > "$WORK/twins.head"; _off=0; _lok=0; }
  LC_ALL=C awk -v OK="$WORK/twins.ok" -v ERR="$WORK/twins.err" -v CARVED="$WORK/twins.carved" -v OFFKIT="$_off" -v LISTOK="$_lok" \
    -v ENTRIES="$WORK/twins.entries" -v HEADLS="$WORK/twins.head" -v CIF="${1:-}" "$SENSFN$TWPROG" "$WORK/scripts" "$TWINS_REL"
}
# carved_note — one honest line when rows were carved: the count, never the rows.
carved_note() {
  [ -s "$WORK/twins.carved" ] || return 0
  printf '# twin rows carved: %s (their scripts are kit-only and not in this tree)\n' \
    "$(wc -l < "$WORK/twins.carved" | tr -d ' ')"
}

fld() { printf '%s\n' "$2" | cut -f"$1"; }
neutralise() { printf '%s\n' "$1" | sed -e 's/{listing}/placeholder/g' -e 's/{branch}/placeholder/g' \
  -e 's/{base-board}/placeholder/g' -e 's/{head}/placeholder/g'; }

# twin_exec_check — a `twin` row's local-argv is judged by THE SCANNER'S OWN validator, not a second
# one: each row is rendered as a synthetic `sh conformance/<local-argv>` step of a throwaway workflow
# (placeholders neutralised first) and fed through the very awk program --derive uses. A row that does
# not come back DERIVED, with its own basename, is refused: reported, dropped from twins.ok, never run.
twin_exec_check() {
  { printf 'name: twin-grammar\njobs:\n  t:\n    steps:\n'
    while IFS= read -r _row; do
      if [ "$(fld 2 "$_row")" = twin ]
      then printf '      - run: sh conformance/%s\n' "$(neutralise "$(fld 4 "$_row")")"
      else printf '      - run: sh conformance/__not-a-twin-row__.sh\n'   # a filler: keeps the
      fi                                                                 # step line number = 4 + row
    done < "$WORK/twins.ok"
  } > "$WORK/tg.yml"
  LC_ALL=C awk "$SENSFN$AWKPROG" "$WORK/scripts" "$WORK/tg.yml" "$WORK/tg.yml" > "$WORK/tg.out" || :
  _i=0; : > "$WORK/twins.keep"
  while IFS= read -r _row; do
    _i=$((_i+1))
    if [ "$(fld 2 "$_row")" = twin ] &&
       ! grep -q "^[a-z-]*$TAB""t$TAB$((4+_i))$TAB$(fld 1 "$_row")$TAB" "$WORK/tg.out"; then
      printf '%s: twin row is NOT EXECUTABLE under the §3.1 grammar (refused, never run): %s\n' \
        "$(fld 1 "$_row")" "$(fld 4 "$_row")" >> "$WORK/twins.err"
      continue
    fi
    printf '%s\n' "$_row" >> "$WORK/twins.keep"
  done < "$WORK/twins.ok"
  cat "$WORK/twins.keep" > "$WORK/twins.ok"
}

# The accounting. THREE inputs: the seeded twin rows, the --derive output, the workflow itself.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
CENPROG='
BEGIN { FS="\t"; ns=0; nh=0; n=0; nd=0; nt=0; nx=0; ncc=0; nu=0; nst=0 }
FNR==1 { nfile++ }
nfile==1 { if ($0 ~ /^#/) next
           if ($2=="heavy") { nh++; HB[++nhb]=$1; next }
           if ($2=="twin" || $2=="exclude" || $2=="ci-copy") { ns++; SB[ns]=$1; SK[ns]=$2; SH[ns]=$3; SR[ns]=$7; U[ns]=0 }
           next }
nfile==2 { if ($0 ~ /^#/ || $1=="context") next; D[$3 SUBSEP $4]=1; DB[$4]=1; next }
{                                       # the DENOMINATOR: tokenizer-independent, by construction
  l=$0; sub(/\r$/,"",l); t=l; sub(/^[ \t]+/,"",t)
  if (substr(t,1,1)=="#") next
  if (t ~ /^-[ ]*name:/ || t ~ /^name:/) next
  s=l
  while (match(s,/conformance\/[A-Za-z0-9._-]+\.sh/)) {
    m=substr(s,RSTART,RLENGTH); s=substr(s,RSTART+RLENGTH)
    b=substr(m,13); sub(/\.sh$/,"",b); n++
    if ((FNR SUBSEP b) in D) { nd++; printf "%s\t%s\tderived\n", FNR, b; continue }
    hit=0
    for (i=1; i<=ns; i++) if (SB[i]==b && SH[i] != "" && index(l,SH[i])) { U[i]=1; hit=i; break }
    if (hit && SK[hit]=="twin")   { nt++; printf "%s\t%s\ttwin:%s\n", FNR, b, SB[hit]; continue }
    if (hit && SK[hit]=="ci-copy") { ncc++; printf "%s\t%s\tci-copy:%s\n", FNR, b, SR[hit]; continue }   # CC9
    if (hit)                      { nx++; printf "%s\t%s\texclude:%s\n", FNR, b, SR[hit]; continue }
    nu++; printf "%s\t%s\tUNACCOUNTED\n", FNR, b
  }
}
END {
  for (i=1; i<=ns; i++) if (!U[i])
    { nst++; printf "# STALE ROW: %s %s — its ci-shape matches no denominator line: %s\n", SB[i], SK[i], SH[i] }
  # A `heavy` row annotates an invocation IN THE NUMERATOR (design §3.2). A row whose basename no
  # longer derives from ci.yml annotates nothing — and would leave the --slow arm silently INERT.
  for (i=1; i<=nhb; i++) if (!(HB[i] in DB))
    { nst++; printf "# STALE HEAVY ROW: %s — its check no longer derives from ci.yml, so --slow would be inert\n", HB[i] }
  printf "# census: %d mentions · %d derived · %d twin · %d exclude · %d ci-copy · %d UNACCOUNTED · %d heavy rows · %d stale rows\n",
    n, nd, nt, nx, ncc, nu, nh, nst
  if (nu > 0 || nst > 0) exit 1
}
'
census() {
  # CONTAINMENT first, in EVERY mode: off-kit the N/A below would else swallow it (rc 0, not rc 2).
  # EXISTENCE is deferred past the N/A — an off-kit tree with no ci.yml at all is N/A, not an error.
  _rel=$(ci_path "$1") || exit $?
  # KIT-SELF ONLY (C13) — the SAME two markers green-on-clone.sh reads, same OR-of-markers shape;
  # golden-path.yml is control-plane + export-ignored, so it cannot be spoofed.
  if off_kit; then
    echo "N/A: census is kit-self (this tree carries neither kit marker: docs/ROADMAP-KIT.md, .github/workflows/golden-path.yml)"
    return 0
  fi
  ci_exists_or_die "$_rel"
  WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/prepush-XXXXXX")}
  derive "$_rel" > "$WORK/derive.out" || { cat "$WORK/derive.out"; return 1; }
  sed -n '/^#/p' "$WORK/derive.out"
  read_twins "$_rel"
  twin_exec_check
  # the seed line keeps the awk file counter honest when the table is absent or wholly malformed.
  { echo '# seeded'; cat "$WORK/twins.ok"; } > "$WORK/cen.twins"
  _crc=0
  LC_ALL=C awk "$CENPROG" "$WORK/cen.twins" "$WORK/derive.out" "$ROOT/$_rel" || _crc=$?
  if [ -s "$WORK/twins.err" ]; then
    sed 's/^/# TWIN-TABLE MALFORMED: /' "$WORK/twins.err"; _crc=1
  fi
  census_jobs || _crc=1   # JMCALL
  return "$_crc"
}

# =========================================================== SWAS-1450: the CI job map (conformance/ci-local-map.tsv) and its census arm
# One row per job of every PR-triggered workflow: how far `prepush --job <id>` reaches it. The arm below locks the table to the workflows both ways, to this lane's own derivation, and to its
# rendering in docs/operations/dev-inner-loop.md (design 2026-12-17-ci-local-map-1450-design.md §2.3; errata E1 the doc block, E3 the reason word not-derived).
# JOBPROG reads ONE workflow. Per job it prints `id<TAB>first-line<TAB>last-line` (the range runs to the line before the next job key), per need `@needs<TAB>id<TAB>need`, and per column-2 line of any
# other shape `!<TAB>text` (the callers red on it, never skip it). The job indent is the first non-comment line under `jobs:`, as the scanner reads it, and a key may carry a trailing comment
# (`cf-doctor:   # cost`): a reader anchored on `:$` misses those four ids. No id reaches awk through -v; the ids are data.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
JOBPROG='
BEGIN { SQ=sprintf("%c",39); DQ=sprintf("%c",34); jni=-1; inj=0; id="" }
function fin(e) { if (id != "") printf "%s\t%d\t%d\n", id, first, e; id="" }   # JIFIN
function needs(v,  n,a,k) { sub(/(^|[ \t]+)#.*$/,"",v); gsub(SQ,"",v); gsub(DQ,"",v); gsub(/[][]/,"",v)
  n=split(v,a,","); for (k=1; k<=n; k++) { gsub(/[ \t]/,"",a[k]); if (a[k] != "") printf "@needs\t%s\t%s\n", id, a[k] } }   # JINEED
{ l=$0; sub(/\r$/,"",l); if (l ~ /^[ \t]*$/) next
  t=l; sub(/^[ \t]+/,"",t); if (substr(t,1,1)=="#") next   # JICOMMENT
  i=match(l,/[^ ]/)-1
  if (i==0) { fin(NR-1); inj=(t ~ /^jobs:[ \t]*(#.*)?$/); jni=-1; next }   # JITOP
  if (!inj) next
  if (jni<0) jni=i
  if (i==jni && t !~ /^-/) { fin(NR-1); nb=0; jc=-1; k=t
    if (t ~ /^[A-Za-z0-9_-]+:[ \t]*(#.*)?$/) { sub(/:.*$/,"",k); id=k; first=NR }   # JIDCOMMENT
    else printf "!\t%s\n", t   # JIBAD
    next }
  if (id=="") next
  if (jc<0 && i>jni) jc=i
  if (nb && t ~ /^- /) { v=t; sub(/^- /,"",v); needs(v); next }   # JIBLOCK
  nb=0
  if (i==jc && t ~ /^strategy:/) printf "@matrix\t%s\t-\n", id   # JIMATRIX
  if (i==jc && t ~ /^needs:/) { v=t; sub(/^needs:[ \t]*/,"",v); sub(/(^|[ \t]+)#.*$/,"",v); if (v=="") nb=1; else needs(v) }   # JINEEDS
}
END { fin(NR) }
'
# PRWF — exit 0 when ONE workflow's top-level `on:` holds pull_request or pull_request_target: the scalar form, the flow form and the block form (a key or a `- ` item); the key may be quoted. Exit 1 when it does not; exit 2 when the key cannot be read (no on: key, or a flow value that runs past its line): the caller reds on it, never skips it.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
PRWF='
BEGIN { SQ=sprintf("%c",39); DQ=sprintf("%c",34); ONRE="^[" DQ SQ "]?on[" DQ SQ "]?:" }
function hit(s) { return (s ~ /(^|[^A-Za-z0-9_])pull_request(_target)?([^A-Za-z0-9_]|$)/) }   # PRHIT
$0 ~ ONRE { seen=1; inon=1; v=$0; sub(ONRE "[ \t]*", "", v); sub(/(^|[ \t]+)#.*$/,"",v); if (hit(v)) f=1; if (v ~ /^[[{]/ && v !~ /[]}]/) bad=1; next }   # PRON
inon && /^[^ \t#]/ { inon=0 }   # PREND
inon { t=$0; sub(/^[ \t]+/,"",t); sub(/^-[ \t]+/,"",t); if (t ~ /^pull_request(_target)?:?[ \t]*(#.*)?$/) f=1 }   # PRBLK
END { if (f) exit 0; if (bad || !seen) exit 2; exit 1 }   # PREXIT
'
# pr_workflows — the in-scope workflows, one path per line, relative to the root (the caller is there), *.yml and *.yaml. A symlink, an unreadable file or a file whose on: key cannot be read prints `!<path>`: the census reds on it, never skips it.
pr_workflows() {
  for _pw in .github/workflows/*.yml .github/workflows/*.yaml; do   # PRYAML
    [ -e "$_pw" ] || [ -L "$_pw" ] || continue   # PRGLOB
    if [ -L "$_pw" ] || [ ! -f "$_pw" ] || [ ! -r "$_pw" ]; then printf '!%s\n' "$_pw"; continue; fi   # PRUNREAD
    _pwr=0; LC_ALL=C awk "$PRWF" "$_pw" || _pwr=$?   # PRLIST
    case $_pwr in 0) printf '%s\n' "$_pw" ;; 1) ;; *) printf '!%s\n' "$_pw" ;; esac   # PRRC
  done
}
JM_MAP="conformance/ci-local-map.tsv"
JM_DOC="docs/operations/dev-inner-loop.md"
# jm_render <map> — the fixed rendering of the table that the doc block must equal byte for byte (errata E1): the begin marker, a header, one line per row, the end marker.
jm_render() {
  printf '%s\n' '<!-- ci-local-map:begin -->' '| workflow | job | local | reason |' '|---|---|---|---|'   # JMRENDB
  LC_ALL=C awk -F'\t' 'BEGIN { BT=sprintf("%c",96) } /^#/ || /^[ \t]*$/ { next } { print "| " $1 " | " BT $2 BT " | " $3 " | " $4 " |" }' "$1"   # JMRENDR
  printf '%s\n' '<!-- ci-local-map:end -->'   # JMRENDE
}
# JMPROG — three files: the jobs (workflow, id, first, last), the CENPROG mentions mapped to a workflow (workflow, line, basename, kind), then the map. A mention that is neither derived nor accounted by a twin row is a CI-only step.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
JMPROG='
BEGIN { FS="\t" }
function red(m) { printf "# MAP %s\n", m; nred++ }
FNR==1 { nfile++ }
nfile<3 && /^#/ { next }
nfile==1 {
  if ($2=="@needs") { if (index($4, $3 "-") == 1 && substr($4, length($3) + 2) ~ /^[0-9]+$/) LEG[$1,$3]=1; next }   # JMLEG
  if ($2=="@matrix") { MX[$1,$3]=1; next }   # JMMATRIX
  if ($2=="!") { red("MALFORMED job line in " $1 ": " $3); next }   # JMMAL
  if ($2 !~ /^[a-z0-9-]+$/) red("ID CHARSET: job " $2 " in " $1 " is outside [a-z0-9-]+, so --job cannot name it")   # JMIDCS
  nj++; JW[nj]=$1; JI[nj]=$2; JF[nj]=$3; JL[nj]=$4; LIVE[$1,$2]=1
  if (!($1 in WFS)) { WFS[$1]=1; nw++ }
  if (($2 in IDW) && IDW[$2] != $1) red("DUPLICATE ID: job " $2 " is in two workflows, " IDW[$2] " and " $1)   # JMIDDUP
  IDW[$2]=$1; next }
nfile==2 {
  for (n=1; n<=nj; n++) if (JW[n]==$1 && $2+0>=JF[n]+0 && $2+0<=JL[n]+0) {   # JMMENT
    if ($4=="derived") DER[$1,JI[n]]=1; else if ($4=="twin") TWN[$1,JI[n]]=1; else CX[$1,JI[n]]=1   # JMTWN
    break }
  next }
nfile==3 {
  if ($0 ~ /^#/ || $0 ~ /^[ \t]*$/) next
  w=$1; j=$2; l=$3; r=$4
  if (NF != 4) { red("row " FNR " has " NF " tab-separated fields, not 4"); next }   # JMNF
  if (l !~ /^(job|partial|ci-only)$/) { red("row " FNR " (" w " " j "): local is not job, partial or ci-only: " l); next }   # JMLOCAL
  if (r ~ /[^ -~]/ || r ~ /[$`|]/) red("row " FNR " (" w " " j "): the reason holds a control byte, a dollar sign, a backtick or a vertical bar")   # JMCHARS
  if (l == "job" && r != "-") red("row " FNR " (" w " " j "): a job row carries - as its reason, not " r)   # JMJOBREASON
  if (w != "ci.yml" && l != "ci-only") red("row " FNR " (" w " " j "): --job derives ci.yml only, so a job of " w " must be ci-only, not " l)   # JMNOTCI
  if (l != "job" && r == "") red("row " FNR " (" w " " j "): a " l " row needs a reason")   # JMNOREASON
  if (l != "job" && r != "" && r !~ /^((vendor-tool:[a-z0-9-]+)|forge-api|hosted-secret|linux-sandbox|cross-job-artifact|base-commit|schedule-only|aggregator|not-derived)([: ]|$)/) red("row " FNR " (" w " " j "): the reason word is outside the closed list: " r)   # JMWORD
  if ((w,j) in ROW) red("row " FNR ": a second row for " w " " j)   # JMDUP
  nrow++; ROW[w,j]=l; RW[nrow]=w; RJ[nrow]=j; RL[nrow]=l; NL[l]++; next }
END {
  for (n=1; n<=nj; n++) if (!((JW[n],JI[n]) in ROW)) red("MISSING: " JW[n] " " JI[n] " has no row")   # JMMISS
  for (n=1; n<=nrow; n++) if (!((RW[n],RJ[n]) in LIVE)) red("STALE: the row for " RW[n] " " RJ[n] " names no live job")   # JMSTALE
  for (n=1; n<=nrow; n++) if (RL[n]=="job" && ((RW[n],RJ[n]) in CX)) red("job-but-CI-only: " RW[n] " " RJ[n] " is labelled job but has a CI-only step")   # JMJOBCTX
  for (n=1; n<=nrow; n++) if (RL[n]=="ci-only" && RW[n]=="ci.yml" && ((RW[n],RJ[n]) in DER)) red("ci-only-but-derivable: " RW[n] " " RJ[n] " is labelled ci-only but has a derivable step")   # JMCIDER
  nsa=split(ENVIRON["JMSA"], SA, " ")   # JMSAREAD
  for (n=1; n<=nsa; n++) { k=SA[n]; v=k; sub(/=.*$/,"",k); sub(/^[^=]*=/,"",v)   # JMSALOOP
    if (v !~ /^manual:/) ARM["ci.yml",k]=1   # JMARMSET
    if (!(("ci.yml",k) in MX)) red("SHARD ARM STALE: " k " is not a live matrix job of ci.yml")   # JMSHARD
    if (v !~ /^(selftests|green-on-clone|agent-autonomy|manual:[a-z0-9.+-]+)$/) red("SHARD ARM BAD: the arm of " k " is outside the closed list: " v) }   # JMARM
  for (n=1; n<=nrow; n++) if (RL[n]=="partial" && !((RW[n],RJ[n]) in DER) && !((RW[n],RJ[n]) in TWN) && !((RW[n],RJ[n]) in LEG) && !((RW[n],RJ[n]) in ARM)) red("partial-but-nothing-runs: " RW[n] " " RJ[n] " is labelled partial but no step of it is derived, twin-accounted, a leg or run by a lane arm: label it ci-only")   # JMPARTIAL
  nred += ENVIRON["JMDR"] + 0   # JMDR
  printf "# census jobs: %d workflows · %d jobs · %d rows · %d job · %d partial · %d ci-only · %d red\n", nw, nj, nrow, NL["job"], NL["partial"], NL["ci-only"], nred
  if (nred > 0) exit 1 }
'
# census_jobs — the job arm of --census. Kit tree only (the caller is kit-self). An absent map is RED where golden-path.yml exists (the real kit) and N/A elsewhere; the doc block is RED when its markers are missing, never N/A (E1).
census_jobs() {
  _jm=$WORK/jm
  for _jx in "$JM_MAP" "$JM_DOC"; do
    if [ -L "$_jx" ] || { [ -e "$_jx" ] && [ ! -f "$_jx" ]; }; then echo "# MAP UNREADABLE: $_jx is a symlink or not a regular file"; return 1; fi   # JMSYM
  done
  if [ ! -f "$JM_MAP" ]; then   # JMHASMAP
    if [ -f .github/workflows/golden-path.yml ]; then echo "# MAP ABSENT: $JM_MAP is missing on a kit tree"; return 1; fi   # JMABSENT
    echo "N/A: no $JM_MAP"; return 0
  fi
  echo '# seeded' > "$_jm.jobs"; echo '# seeded' > "$_jm.ment"
  pr_workflows > "$_jm.wfs"   # JMSCOPE
  _jrc=0
  while IFS= read -r _jw; do
    case $_jw in '!'*) echo "# MAP UNREADABLE WORKFLOW: ${_jw#!} (a symlink, an unreadable file, or an on: key that cannot be read)"; _jrc=1; continue ;; esac   # JMUNREAD
    _jb=${_jw##*/}
    LC_ALL=C awk "$JOBPROG" "$_jw" | JMWF=$_jb awk '{ print ENVIRON["JMWF"] "\t" $0 }' >> "$_jm.jobs"   # JMJOBS
    { echo '# seeded'; LC_ALL=C awk "$SENSFN$AWKPROG" "$WORK/scripts" "$_jw" "$_jw" || :; } > "$_jm.d"   # JMDERIVE
    LC_ALL=C awk "$CENPROG" "$WORK/cen.twins" "$_jm.d" "$_jw" > "$_jm.c" || :   # JMCEN
    JMWF=$_jb awk -F'\t' '$1 ~ /^[0-9]+$/ { k=$3; sub(/:.*$/,"",k); print ENVIRON["JMWF"] "\t" $1 "\t" $2 "\t" k }' "$_jm.c" >> "$_jm.ment"   # JMKIND
  done < "$_jm.wfs"
  jm_render "$JM_MAP" > "$_jm.want"; sed -n '/^<!-- ci-local-map:begin -->$/,/^<!-- ci-local-map:end -->$/p' "$JM_DOC" > "$_jm.got" 2>/dev/null || :
  _jdr=0
  cmp -s "$_jm.want" "$_jm.got" || { echo "# MAP DOC DRIFT: the block between the ci-local-map markers in $JM_DOC is not the rendering of $JM_MAP (or a marker is missing)"; _jdr=1; }   # JMDOC
  JMDR=$_jdr JMSA=$SHARD_ARMS LC_ALL=C awk "$JMPROG" "$_jm.jobs" "$_jm.ment" "$JM_MAP" || _jrc=1   # JMRUN
  return "$_jrc"
}

# subst_argv <local-argv> — THE one code path that turns a twin row's argv into the argv task 3 will
# execute. It word-splits under `set -f` with an explicit IFS, substitutes the four closed placeholders
# into POSITIONAL PARAMETERS, and prints ONE TOKEN PER LINE. No eval, no re-splitting of a substituted
# value: a branch named `x;$(touch /tmp/pwned)` becomes ONE literal token and runs nothing (§3.2, C2).
PH_LISTING=""; PH_BRANCH=""; PH_BASE_BOARD=""; PH_HEAD=""
# ph_pass — ONE left-to-right pass: the EARLIEST placeholder in the UNSCANNED remainder is replaced and
# the cursor moves past the substituted text, never re-scanned. So a value that itself looks like a
# placeholder (PH_BRANCH='v{head}') stays literal — no second-order expansion (§3.2, C2).
ph_pass() { _r=$1; _o=""
  while :; do
    _bn=""; _bp=""
    for _ph in listing branch base-board head; do
      case $_r in *"{$_ph}"*) _pre=${_r%%"{$_ph}"*} ;; *) continue ;; esac
      if [ -z "$_bn" ] || [ "${#_pre}" -lt "${#_bp}" ]; then _bn=$_ph; _bp=$_pre; fi
    done
    [ -n "$_bn" ] || break
    case $_bn in
      listing) _v=$PH_LISTING ;; branch) _v=$PH_BRANCH ;;
      base-board) _v=$PH_BASE_BOARD ;; head) _v=$PH_HEAD ;;
    esac
    _o=$_o$_bp$_v; _r=${_r#*"{$_bn}"}
  done
  printf '%s\n' "$_o$_r"
}
subst_argv() {
  _sa=$1; _oifs=$IFS; set -f; IFS=' '
  # shellcheck disable=SC2086  # deliberate: the closed-charset argv is split into ARGV, never eval'd.
  set -- $_sa
  IFS=$_oifs; set +f
  for _t in "$@"; do ph_pass "$_t"; done
}

# ============================================================================= THE RUNNER (task 3)
# The DEFAULT mode (`sh conformance/prepush-lane.sh` — what `sparkwright prepush` invokes) runs the change's
# OWN surface (scoped shellcheck, touched selftests, board gates, twins; PREPUSH-CORE-DEFAULT) and the
# CI-derived core-live checks only under --warranted. Everything it EXECUTES comes from what the scanner
# derived, and nothing else: serially, under a dash PATH shim, in a scrubbed environment,
# inside one work root, a per-invocation wall-clock ceiling and a free-memory floor (design §3.3/§3.4/
# §3.7). The `selftest` bucket the SCANNER prints is a run-time question, so it is SPLIT HERE by the
# touched set and the merged label never appears in a run report: `core-selftest` (one call per touched target to
# selftest-hermetic.sh, SWAS-811 — both faces, never re-implemented) and `untouched-selftest` (listed,
# not run). The ONLY `&`s in this file are in run_bg (the scrubbed subshell, backgrounded so a trapped INT/TERM
# interrupts the `wait` at once) and inside run_timed (the arm, in its own process group, and its watchdog), plus, at J >= 2 only, in pool_start (a pooled unit's subshell, SWAS-868).
# Each `wait` keeps execution strictly serial at J = 1; selftest_bounded_fanout proves it by OBSERVATION.
# SWAS-868 (THE POOL, docs/plans/2026-11-13-prepush-parallel-pool-868-plan.md): at J >= 2 (J is DERIVED from this machine, never set; see pool_j) the core-selftest candidates and, under --warranted, the core-live checks run
#   at most J at a time, each in its own scratch dirs and control dir, from the `( ... ) &` in pool_start; each unit is decided at its reap and recorded in queue order; every rc FAIL and every ceiling kill that passes the
#   half-ceiling rule runs once more, serially, and a serial pass reads RACE, never a silent OK. The touched readers, the board gates, the twins and the heavy arms stay serial. J = 1 (cores, memory or perl unreadable) is today's lane.
# SWAS-1141 (THE CRASH RE-RUN, docs/architecture/2026-11-29-host-crash-rerun-1141-design.md): on macOS, in the kit's own tree only, a core-selftest, core-live, touched-reader or twin unit whose first run CRASHED (a crash signal, a whole crash line, or, for a
#   selftest, the harness's own face-crash line) is run ONCE more, alone and straight away, with the same argv; adopter-told, secret-scan-wired (the never-list), the heavy arms, the board gates, the secret scan and the lint arms are never re-run. At most 3 re-runs per run, once per name,
#   none of them cached or timed. A clean re-run reads OK and says so in three places: the row ends `(crash re-run: the first run crashed: <evidence>; first run <s> s)`; a re-run that is not clean reads the row the site prints for that outcome, with a re-run clause (a reader
#   killed on its re-run reads UNVERIFIED crashed); the first run's whole block is printed before it, and the final line names it (`N unit(s) crashed and passed on one serial re-run: <names>`; the UNVERIFIED lines take `; N crash re-run(s): <name> (<outcome>)`, the
#   FAIL line takes `PARITY-CORE: FAIL (N crash re-run(s): <name> (<outcome>)...)` and only when one fired). The run log records the first run as `CRT` and a clean re-run as `CRR`, and the end record carries `crt=` and `crr=`. CI grades these checks on Linux (for a twin, its CI-equivalent job).
#   It overrides SWAS-600's "no re-run for luck" for these four kinds only (D-241129-6, docs/governance/DECISIONS.md).
# THE CEILING KILL (SWAS-428, docs/architecture/2026-10-28-prepush-orphan-428-design.md): an arm runs in a process group of its own (a
#   perl setpgrp wrapper), and a ceiling hit snapshots the descendants, TERMs and CONTs the group, waits up to 5 s, re-snapshots, KILLs the
#   group and the pids still in the lineage, and CONFIRMS. A kill it cannot confirm reads UNVERIFIED. A terminal Ctrl-C or a TERM to the
#   lane kills the live arm's group too. HONEST CEILINGS, stated and not closed: (1) a descendant that double-forks into a NEW group after
#   the snapshot is not reached; (2) pid reuse is narrowed by the re-snapshot, not closed (milliseconds between it and the KILL);
#   (3) a signal in the first milliseconds, before the wrapper's setpgrp, finds no group; (4) SIGKILL cannot be trapped: the watchdog polls the
#   lane pid once a second and kills the arm if the lane alone died, but a SIGKILL to the lane's whole GROUP takes the watchdog with it (running
#   it in a group of its own would need a second wrapper per arm: judged too heavy for a case a person has to type), and the arm then runs on;
#   (4b) the kill state lives in $WORK/ctl and an arm's TMPDIR is $WORK/tmp, so an arm cannot forge it by convention, not by a sandbox;
#   (4c) the trap re-entry mutant is not graded; SWAS-467 owns it (K10 stays: a TERM storm still ends in the KILL);
#   (4d) a pgid is signalled only if it is not the lane's own group or its PARENT's group; a pgid read from a file only if its pid is a descendant of the lane;
#   (4e) SWAS-868: a co-running arm can write to another pooled unit's output and control files while that unit runs, up to its reap (for example append `TARGET: <path> (both faces)` or rewrite a kill note). The pool reads everything at the
#   unit's reap, which closes the window AFTER the reap, not before it. The rc value is read by the parent; what produces it is not contained: a co-runner can also reach another unit's scratch dirs (u<n>/tmp, empty, gh) and so
#   influence its exit status, and can plant a symlink at the next u<n> before pool_dirs makes it. A co-runner can also strip another core-live unit's SKIP line, so a skipped check is cached as a pass under --warranted. The local lane is a
#   fast pre-check; CI's per-job runners are the binding grade. Also disclosed: pid reuse is narrowed by the poll bound, not closed; in a Linux container /proc/meminfo and getconf
#   report the host, not the cgroup limit, so an OOM kill (rc 137 with no wd.fired) reads as an rc FAIL and goes to the serial confirm; U (POOL_U_MB) is an [estimate]; the lane's own selftest as a pooled unit nests its J = 2 cells under the outer pool; (5) an arm that opens /dev/tty itself is a background-group member and would stop on SIGTTIN: the kill sends
#   CONT right after TERM, so it wakes and dies, and a prompt never reaches the user; (6) with no /usr/bin/perl the arms are NOT
#   process-grouped: today's direct-child kill runs, the lane says so once per run, and every ceiling FAIL line reads "tree NOT
#   contained". The dash claims were probed on one machine's /bin/dash; CI grades the ubuntu dash.
#
# `conformance/ci-classify-changes.sh` (docs_classify, reco) is the LANE'S OWN helper, not a derived
# invocation (reviewer M-4): the lane calls it directly, so it runs OUTSIDE the scrub, the dash shim and
# the ceiling, by design — it is CI's own classifier (D-240903-3), asked the same question CI asks, and
# it must be answered BEFORE any bucket or work root exists to run it in. Likewise twin_na (SWAS-163) sources
# `conformance/backlog-lib.sh` (resolve_backend) in a subshell, outside the scrub: this tree's own code, which the
# twins already run, so it grants no new capability.
RUN_HB=""; RUN_SPLIT=0; RUN_RC=0; RUN_S=0; VERBOSE=0; BEST=0; HEAVY=""; HEAVY_ARG=""; WARRANTED=0; BASE="origin/main"
BASE_SHA=""; DOCS_ONLY=false; DASH=""; SHIMDIR=""; CEIL=120; FLOOR=6144; FREE=""
# SWAS-428: each arm runs in a process group of its own (the perl setpgrp wrapper), so a ceiling kill reaches the whole tree.
# Plain assignments (no environment knob); the selftest overrides them in a COPY of the lane. ARM_PERL is called by absolute path, never through PATH.
ARM_PERL=/usr/bin/perl
ARM_GRACE_S=5; ARM_CONFIRM_S=5; LANE_PGID=""; LANE_PPGID=""; SR_PID=""; ARM_NOTE=""; ARM_CEIL_TXT=""
# SWAS-1491: the watchdog rewrites <ctl>/wd.n (its pass count) every ARM_WDN_EVERY passes, for the pool's progress line; a plain constant, a selftest scales it in a lane COPY.
ARM_WDN_EVERY=30
ARGVLOG=""; UNV=""; MB=""; FAILS=0; RAN=0; HCEIL=3600; SELFCEIL=3600
# SWAS-1450 (--job): the id and its state. JOB is the typed id (empty = no --job); JOB_LIST is 1 for a bare --job; JOB_WF the workflow file name the job lives in; JB_CIO and JB_WHY count and list the CI-only items; JB_NC sums the steps that name no conformance script.
JOB=""; JOB_LIST=0; JOB_WF=""; JB_CIO=0; JB_WHY=""; JB_NC=0   # JOBVARS
# SHARD_ARMS (errata E2): matrix job -> the lane arm that stands for it unsharded, ONE committed literal (a change is a control-plane PR; --census reds a key that is no live matrix job of ci.yml, or an arm outside the list). selftests = the touched selftests (the lane's core-selftest
# arm); green-on-clone and agent-autonomy = those heavy arms; manual:<script>[+operand...] = no lane arm, the job is CI-ONLY and the output names `sh conformance/<script> <operands>` to run by hand. --shard is never stripped (that would be a new derivation grammar).
SHARD_ARMS='h2-face=selftests cf-goc-rows=green-on-clone cf-goc-battery=green-on-clone guard-battery-shard=agent-autonomy cf-verify-enforced-shard=manual:verify.sh+--require non-vacuity=manual:non-vacuity.sh artifact-gate-shard=manual:verify.sh+--require artifact-gate-gitlab-shard=manual:verify.sh+--require artifact-gate-brownfield-shard=manual:verify.sh+--require'   # SHARDARMS
# SWAS-868 (P2, the bounded pool): POOL_J is the final fan-out (1 = today's serial lane). It is DERIVED by pool_j from this machine and never set: no environment or argv name feeds it. POOL_IN is 1 while the pool phase
# decides and records; POOL_KILLED (SWAS-1491) is 1 for a unit the pool itself ended past its poll bound (its watchdog was gone): the decision reads a ceiling kill. POOL_SUSP sums the seconds the pool loop saw the host suspended. U_CTL, U_OUT, U_CRASH and UNIT_DIR name one unit's own control dir, output, crash-hit file and scratch dirs
# (empty = the single-unit defaults under $WORK); only the pool and its serial tail set them.
POOL_JF=1; POOL_J=1; POOL_C=""; POOL_F=""; POOL_WHY=""; POOL_IN=0; POOL_ON=0; POOL_KILLED=0; POOL_SUSP=0; POOL_USE=0; PQ=""; PQ_M=0; PQ_U=0; CL_Q=""; RACE_N=0; RI_OKV=OK; ST_KIND=""; ST_SS=""
U_CTL=""; U_OUT=""; U_CRASH=""; UNIT_DIR=""; CL_FEED=""
_st_lab=""; RI_KIND=""; RI_C=1; RI_NM=""; RI_RX=""; RI_CX=""; _st_tl=0   # read by the pool's save/restore before every decision has set them (set -u)
# POOL_U_MB: the memory one pooled unit is assumed to take [estimate]. A committed constant, never derived from the run log.
POOL_U_MB=1536
# SWAS-1491: the extra seconds, past ARM_GRACE_S + ARM_CONFIRM_S, that the pool waits after it first sees a unit's watchdog gone and the worker still alive (the arm's own leftover kill is still running). A plain constant; a selftest scales it in a lane COPY.
POOL_GONE_S=30
# SWAS-811: the touched-selftest budget (PREPUSH_SELFTEST_BUDGET_S may only raise it) and the counts the roster line prints.
# SWAS-840 (P1 of SWAS-858): the budget no longer selects. It is printed, and a target whose prior time passes it is run anyway and labelled. What bounds a call is ST_CEIL, the runaway ceiling per
# target: a plain assignment (no environment or argv name; a selftest scales it in a lane COPY), not coupled to SELFCEIL. A kill at it reads UNVERIFIED, never OK and never named CI-bound.
ST_BUDGET_DEFAULT=300
ST_CEIL=3600
# SWAS-1374: a per-target ceiling. A target named in ST_CEIL_WIDE (a fixed in-file list of kit paths, space-separated) gets 2 x ST_CEIL
# for the call, sized as one ST_CEIL per face (a: stripped env, b: a fresh clone; the reason for the doubling, not a per-face bound: one face may
# use most of it); every other target keeps ST_CEIL. Every reader of the ceiling asks st_ceil_for: the serial and pooled
# calls, the hung pre-check (STHUNG, st_hungp) and the UNVERIFIED text; st_decide's PSCEIL and crt_st_fin read the _st_cl they are passed. The cost,
# stated: a true hang in a listed target is caught after about 2 h locally (2 x ST_CEIL serially; on the pool path up to the poll bound,
# ceiling x 1.1 + 30 s, about 7950 s); CI is unchanged. Revisit: a wired face over 3000 s [M] -> split it.
ST_CEIL_WIDE='conformance/promotion-verify-wired.sh'
st_ceil_for() {   # <target path> -> _scf, that target's runaway ceiling in seconds (a case match, no fork)
  _scf=$ST_CEIL
  [ -n "$1" ] || return 0   # an empty path never matches the padded list (security seat)
  case " $ST_CEIL_WIDE " in
    *" $1 "*) _scf=$((ST_CEIL * 2)) ;;   # STWIDE
  esac
  return 0
}
# SWAS-871: the ceiling of the one static `selftest-hermetic.sh --groups <path>` call per touched target that carries a group table: a plain assignment (no environment or argv name; a selftest scales it in a lane COPY).
GRP_CEIL=30
STBUD=300; ST_N=0; ST_K=0; ST_U=0; ST_NM=0; ST_EX=0; ST_SC=""; ST_OB=0; ST_H=0
# SWAS-871: the group of the unit in hand (empty for a target run whole), its display name (<path>@<group>, the path alone when whole), the groups each split target was cut into and the group units that passed.
_st_g=""; _st_dn=""; ST_GL=""; ST_GP=""
CRASH=0; CRASH_LIST=""; CRASH_EV=""; CRASH_TXT=""; CRASH_LINE=""; CRASH_BYLINE=0   # SWAS-600: the crashed-unit counter, its names, and the evidence of the unit just run
# SWAS-1141 (design docs/architecture/2026-11-29-host-crash-rerun-1141-design.md): a crashed unit of one of four buckets gets ONE named, serial re-run on macOS, in the kit's own tree. The bucket list, the never-list and the cap are
# COMMITTED LITERALS: no environment, argv or file feeds them, and each has exactly one assignment (a change is a control-plane PR). CRT_OS is read once, in shim_init.
CRT_BUCKETS='core-selftest core-live touched-readers twin'   # CRTLIST
CRT_NEVER='adopter-told secret-scan-wired'   # CRTNEVER
CRT_MAX=3   # CRTMAX
CRT_OS=""; CRT_ON=0; CRT_N=0; CRR_N=0; CRT_SEEN=""; CRT_LIST=""; CRR_LIST=""; CRT_EV=""; CRT_CX=""; CRT_S0=0
_crt_rr=0; _crt_sg=0; _crt_cl=0; _crt_s2=0; _crt_key=""; _crt_nm=""; _crt_oc=""; _pt_crt=""; _pt_bk=""; _pt_nm=""
# SELFCEIL (reviewer I-1): the ceiling of the core arms that are not one hermetic call per target (shellcheck, parse-lint, secret-scan, the board gates). Since SWAS-811 each
# core-selftest call has its own ceiling (ST_CEIL since SWAS-840), not this one. The reasoning below is the original one: a face that runs BOTH hermeticity
# faces is not bounded by the 120 s per-check core
# ceiling; "add a heavy row" is the wrong remedy (it is the core, not a heavy invocation), so its overrun
# names PREPUSH_CEILING_S instead. It is the HEAVY default (3600 s) because its cost is not a constant:
# selftest-hermetic derives its OWN target set from its roster, and on this branch that was 4 targets /
# 2013 s measured unbounded — the 900 s and 1800 s constants before it were KILLS, censored measurements.

# LOCAL_DEFER_SELFTESTS (SWAS-442, design 2026-10-26-verify-selftest-wall-design.md §3.7, owner Q1): the aggregate-sized hermetic targets
# whose two faces the LOCAL pre-push does not run. ONE literal entry, matched whole against the listing (never a pattern): verify.sh's
# --selftest nests a full aggregate run (about 87 min a face on a plain run, [E] from a measured 5216 s), far past SELFCEIL, so running it
# here only turned PARITY-CORE into FAIL. CI's H2 step binds both faces; the verdict names it NOT ENFORCED locally and never claims it ran.
LOCAL_DEFER_SELFTESTS='conformance/verify.sh'
SELF_NE=0; SELF_NE_LIST=""
note() { printf '# %s\n' "$1"; }
unv()  { [ -n "$UNV" ] || UNV=$1; }      # the FIRST reason wins: it is the one that stopped the run

# raise_only <env-value> <default> <name> — the D-240811-2.1 asymmetry: the environment may only RAISE a
# bound, and only with digits. Anything else is IGNORED LOUDLY (stderr) and the default stands, so a typo
# can never quietly buy a run more rope than the design gave it.
raise_only() {
  case ${1-} in
    '') printf '%s\n' "$2"; return 0 ;;
    *[!0-9]*) printf 'prepush-lane: IGNORED: %s is not numeric: [%s] — using %s\n' "$3" "$1" "$2" >&2 ;;
    *) if [ "$1" -gt "$2" ]; then printf '%s\n' "$1"; return 0; fi
       printf 'prepush-lane: IGNORED: %s may only RAISE (%s <= %s) — using %s\n' "$3" "$1" "$2" "$2" >&2 ;;
  esac
  printf '%s\n' "$2"
}

# mem_free_mb — MemAvailable (Linux) or free+inactive+speculative pages (macOS: sysctl gives the
# total, vm_stat the page size and the reclaimable classes). Unreadable prints nothing, deliberately.
mem_free_mb() {
  if [ -r /proc/meminfo ]; then
    LC_ALL=C awk '/^MemAvailable:/ { print int($2/1024); exit }' /proc/meminfo
  elif command -v vm_stat >/dev/null 2>&1; then
    _ps=$(vm_stat | sed -n '1s/.*page size of \([0-9]*\) bytes.*/\1/p')
    vm_stat | LC_ALL=C awk -v ps="${_ps:-4096}" \
      '/^Pages (free|inactive|speculative)/ { gsub(/[.,]/,"",$NF); f += $NF } END { print int(f*ps/1048576) }'
  fi
}
# mem_guard <free-mb> <floor-mb> -> 0 met · 1 below the floor · 2 UNREADABLE — its own answer, because it must REFUSE a heavy arm (§3.7), never be read as "probably fine".
mem_guard() {
  case ${1-} in '' | *[!0-9]*) return 2 ;; esac
  [ "$1" -ge "$2" ] || return 1
}

# --------------------------------------------------------------- the work root, the shim, the base
work_init() {
  _par=${TMPDIR:-/tmp}; _par=${_par%/}
  WORK=${WORK:-$(mktemp -d "$_par/prepush-XXXXXX")}
  TMPDIR=$WORK; export TMPDIR                        # the LANE's own TMPDIR is the work root; an ARM gets $WORK/tmp (scrubbed_run)
  ARGVLOG=$WORK/argv.log; : > "$ARGVLOG"; mkdir -p "$WORK/empty" "$WORK/gh" "$WORK/tmp"
  # SWAS-428: the kill state (pgids, markers, notes) lives in $WORK/ctl, which no arm is handed: an arm that forged it could aim the lane's kill.
  ( umask 077; mkdir -p "$WORK/ctl" ); chmod 700 "$WORK/ctl"
  note "work root: $WORK (TMPDIR for every invocation; removed best-effort at exit)"
  _st=$(find "$_par" -maxdepth 1 -type d -name 'prepush-*' ! -name "${WORK##*/}" 2>/dev/null |
        sort | tr '\n' ' ') || _st=""
  [ -z "$_st" ] || note "stale work roots from earlier runs (remove when idle): $_st"
}

# --base (design §3.3, security C21): charset, no leading `-`, no `..`, and it must RESOLVE to a
# commit — validated BEFORE it reaches git as an operand, so `--base --output=x` is rc 2, not a write.
base_check() {
  case $BASE in
    -*) die2 "--base may not start with a dash: $BASE" ;;
    *..*) die2 "--base may not contain '..': $BASE" ;;
  esac
  base_ok "$BASE" || die2 "--base outside the closed charset [A-Za-z0-9._/-]+: $BASE"
  BASE_SHA=$(git rev-parse --verify --end-of-options "$BASE^{commit}" 2>/dev/null) ||
    die2 "--base does not resolve to a commit: $BASE"
  note "base: $BASE ($BASE_SHA)"
}

# The listing, verbatim from design §3.3: the committed delta against the merge-base PLUS untracked files
# (an untracked new check must not escape the docs-only classifier — the fail-safe direction). `-z`, so a
# path containing a NEWLINE cannot split into two: record count != line count, and the run is UNVERIFIED naming the offender (git quotes it safely).
listing_derive() {
  _mb=$(git merge-base "$BASE_SHA" HEAD 2>/dev/null) || { unv "no merge-base with $BASE"; return 0; }
  MB=$_mb                                          # carried out for the secret-scan range arm
  { git diff -z --name-only --no-renames "$_mb" HEAD; git ls-files -z --others --exclude-standard; } \
    > "$WORK/listing.z"
  tr '\0' '\n' < "$WORK/listing.z" | LC_ALL=C sort -u > "$WORK/listing"
  # The records are NUL-separated, so the stream carries NO newline at all unless a PATH does.
  if [ "$(tr -dc '\n' < "$WORK/listing.z" | wc -c | tr -d ' ')" -ne 0 ]; then
    _bad=$({ git diff --name-only --no-renames "$_mb" HEAD; git ls-files --others --exclude-standard; } |
           grep '\\n' | sed -n 1p) || _bad=""
    unv "newline in a listed path: ${_bad:-<unprintable>}"; return 0
  fi
  note "listing: $(grep -c '' < "$WORK/listing" || :) path(s) vs merge-base $_mb"
}

# docs-only by the SAME classifier CI uses (D-240903-3). Absent (an adopter export) => false, this predicate's own fail-safe: unknown means run everything.
docs_classify() {
  DOCS_ONLY=false
  [ -f conformance/ci-classify-changes.sh ] || return 0
  if sh conformance/ci-classify-changes.sh "$WORK/listing" 2>/dev/null | grep -qx 'docs_only=true'
  then DOCS_ONLY=true; fi
  note "docs-only: $DOCS_ONLY"
}

# The dash PATH shim (§3.4): a 0700 dir under the work root holding EXACTLY `sh`, which execs the resolved
# dash — so a child that re-invokes `sh` resolves dash too, not only the outermost process. kit-guard's SHIM_BINS carries no `sh`, so this shim can never shadow a guard shim.
shim_init() {
  CRT_OS=$(/usr/bin/uname -s 2>/dev/null) || CRT_OS=""   # CRTOSREAD
  DASH=$(command -v dash 2>/dev/null) || DASH=""
  if [ -z "$DASH" ]; then
    note "shell: UNVERIFIED (install dash: brew install dash)"
    unv "no dash: the lane never substitutes the operator's shell and calls the result parity"
    return 0
  fi
  SHIMDIR=$WORK/shim; mkdir -p "$SHIMDIR"; chmod 0700 "$SHIMDIR"
  printf '#!/bin/sh\nexec %s "$@"\n' "$DASH" > "$SHIMDIR/sh"; chmod 0755 "$SHIMDIR/sh"
  note "shell: dash $DASH (PATH shim $SHIMDIR, holding exactly \`sh\`)"
}

# ---- SWAS-868: J, the pool's fan-out, derived from this machine alone (cores and free memory by absolute path; no environment, argv or PATH feed) ----
pool_cores() { /usr/bin/getconf _NPROCESSORS_ONLN 2>/dev/null || :; }
pool_free_mb() {
  if [ -r /proc/meminfo ]; then
    LC_ALL=C /usr/bin/awk '/^MemAvailable:/ { print int($2/1024); exit }' /proc/meminfo
  elif [ -x /usr/bin/vm_stat ]; then
    /usr/bin/vm_stat 2>/dev/null | LC_ALL=C /usr/bin/awk '
      NR == 1 { if (match($0, /page size of [0-9]+ bytes/)) s = substr($0, RSTART + 13, RLENGTH - 19) + 0 }
      /^Pages (free|inactive|speculative)/ { v = $NF; gsub(/[.,]/, "", v); f += v }
      END { if (s == 0) s = 4096; print int(f * s / 1048576) }'
  fi
}
# pool_j — sets POOL_J (>= 1): J = min(C - 1, floor((F - FLOOR) / U)). J is 1, with a stated reason, when cores or free memory are unreadable or there is no perl (the arms are then not process-grouped).
pool_j() {
  _pj_j=1; POOL_WHY=""; POOL_C=""; POOL_F=""
  if ! arm_perl_ok; then POOL_WHY="no $ARM_PERL, so the arms are not process-grouped"   # PLPERL
  else
    POOL_C=$(pool_cores 2>/dev/null) || POOL_C=""
    POOL_F=$(pool_free_mb 2>/dev/null) || POOL_F=""
    case $POOL_C in ''|*[!0-9]*|0*) POOL_WHY="cores unreadable" ;; esac
    case $POOL_F in ''|*[!0-9]*|0[0-9]*) POOL_WHY="${POOL_WHY:+$POOL_WHY; }free memory unreadable" ;; esac
  fi
  if [ -z "$POOL_WHY" ]; then
    _pj_j=$((POOL_C - 1))   # PLJCLAMP
    _pj_m=$(( (POOL_F - FLOOR) / POOL_U_MB ))
    [ "$_pj_m" -ge "$_pj_j" ] || _pj_j=$_pj_m   # PLJMIN
    [ "$_pj_j" -ge 1 ] || _pj_j=1   # PLJONE
  fi
  POOL_J=$_pj_j   # PLJSET
}
pool_note() {
  if [ -n "$POOL_WHY" ]; then note "pool: J=$POOL_J ($POOL_WHY; derived, never set)"; return 0; fi
  note "pool: J=$POOL_J (cores $POOL_C, free $POOL_F MB, floor $FLOOR MB, U $POOL_U_MB MB [estimate]; derived, never set)"
}

bounds_init() {
  CEIL=$(raise_only "${PREPUSH_CEILING_S-}" 120 PREPUSH_CEILING_S)
  FLOOR=$(raise_only "${PREPUSH_MEM_FLOOR_MB-}" 6144 PREPUSH_MEM_FLOOR_MB)
  case ${PREPUSH_SELFTEST_BUDGET_S-} in
    0[0-9]*) printf 'prepush-lane: IGNORED: PREPUSH_SELFTEST_BUDGET_S has a leading zero: [%s] — using %s\n' "$PREPUSH_SELFTEST_BUDGET_S" "$ST_BUDGET_DEFAULT" >&2; STBUD=$ST_BUDGET_DEFAULT ;;   # STZERO
    *) STBUD=$(raise_only "${PREPUSH_SELFTEST_BUDGET_S-}" "$ST_BUDGET_DEFAULT" PREPUSH_SELFTEST_BUDGET_S) ;;   # STDIAL
  esac
  command -v sleep >/dev/null 2>&1 || unv "no timeout facility"
  LANE_PGID=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ') || LANE_PGID=""
  LANE_PPGID=$(ps -o pgid= -p "$PPID" 2>/dev/null | tr -d ' ') || LANE_PPGID=""   # the group of whoever launched the lane: never ours to signal
  _bi_mode="process-group watchdog"
  if ! arm_perl_ok; then
    _bi_mode="direct-child watchdog (no $ARM_PERL)"
    note "NOTE: no $ARM_PERL: arms are not process-grouped; a ceiling kill reaches the direct child only"
  fi
  FREE=$(mem_free_mb 2>/dev/null) || FREE=""
  [ "$CEIL" -le "$SELFCEIL" ] || SELFCEIL=$CEIL     # raise-only, and never BELOW the core ceiling
  note "ceiling: ${CEIL}s/invocation (core-selftest: budget ${STBUD} s, printed, not a cutoff; runaway ceiling ${ST_CEIL} s of awake time per target, $((ST_CEIL * 2)) s for ${ST_CEIL_WIDE} · other core arms ${SELFCEIL}s · heavy arms ${HCEIL}s or their budget-s) · memory floor: ${FLOOR} MB · free: ${FREE:-unreadable} MB · ceiling kill: ${_bi_mode}"
  mem_guard "${FREE-}" "$FLOOR" ||
    note "WARNING: free memory is not above the floor — the core is cheap and still runs; a heavy arm would be refused"
  pool_j; pool_note   # SWAS-868: the provisional J (no lock yet); the start record logs it
}
# heavy_allowed <arm> — the floor is re-read before EVERY heavy arm (§3.7); unreadable REFUSES.
heavy_allowed() {
  FREE=$(mem_free_mb 2>/dev/null) || FREE=""
  _mg=0; mem_guard "${FREE-}" "$FLOOR" || _mg=$?
  [ "$_mg" -ne 2 ] || { note "UNVERIFIED: cannot read free memory — the $1 arm is refused"
                        unv "cannot read free memory"; return 1; }
  [ "$_mg" -ne 1 ] || { note "REFUSED: free memory ${FREE} MB is below the ${FLOOR} MB floor — the $1 arm is refused"
                        unv "free memory below the floor"; return 1; }
}

# ---- SWAS-278b: the machine-wide heavy-arm lock (design docs/architecture/2026-10-17-guard-dev-clone-prepush-design.md §6.2) ----
# A kernel advisory lock (flock) on $HOME/.cache/sparkwright/heavy-arm.lock (SWAS-903: moved from $HOME/.local/state/sparkwright, which the agent sandbox does not let a session write; an old lock file there is left in place), held ONCE per run over the heavy phase:
# core-selftest (the default run too), core-live, claims, non-vacuity, green-on-clone and the single heavy flags. The kernel drops
# it when the last descriptor closes, a SIGKILLed holder included, so nothing is ever broken, aged or deleted. Back ends: flock(1)
# at /usr/bin/flock or /bin/flock (Linux; never through PATH) or `cd / && env -i /usr/bin/perl` (macOS; no PERL5OPT, PERL5LIB, PERLLIB,
# PERL_USE_UNSAFE_INC or cwd reaches it: true BY CONSTRUCTION of cd / and env -i, stated as a ceiling, not tested per route); neither -> UNVERIFIED. A symlinked or foreign-owned lock
# path, or an unsafe state dir -> UNVERIFIED, nothing deleted. ONE run-level wait budget; no environment knob (these are plain
# assignments, so an inherited HL_* name is overwritten; the selftest sets them inside its own subshells). NO ancestor re-entry
# (rev 2.2): a nested run waits, or is a selftest under its own HOME. The holder note is DISPLAY ONLY, sanitised on write and read.
# Not a security control: a forged or stuck lock costs a wait, then UNVERIFIED, never a false OK. Cooperative, per user.
HL_BUDGET=5400; HL_POLL=15; HL_NOTE_S=300; HL_PERL=/usr/bin/perl; HL_FLOCKS="/usr/bin/flock /bin/flock"
HL_STATE=none; HL_WHY=""; HL_TOOL=""; HL_FLOCK=""; HL_TRC=""; HL_DIR=""; HL_FILE=""; HL_HOLDER=""
# Post-open re-check ceiling (honest): after the open, only the PATH is re-tested (symlink, owner). Descriptor/path identity is not
# checkable portably (-ef /dev/fd/9 never matches on macOS, measured), so a same-uid process that swaps the path inside that window is
# not seen. The effect is a wait or an UNVERIFIED verdict, never a false OK: the lock is cooperative and per user.
# hl_clean <s> — only [A-Za-z0-9._/:-], at most 200 bytes, NO newline (GNU cut always appends one, BSD cut only when it truncates).
hl_clean() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._/:-' '_' | LC_ALL=C cut -c1-200 | LC_ALL=C tr -d '\n'; }
# numeric uid on both sides: a name compare can be fooled by a shadowing user name, and ls prints a number when a uid has no name
hl_owner() { ls -ldn "$1" 2>/dev/null | LC_ALL=C awk '{ print $3 }'; }
hl_owner_ok() { _hme=$(id -u 2>/dev/null) || _hme=""; _hown=$(hl_owner "$1"); [ -n "$_hme" ] && [ "$_hown" = "$_hme" ]; }
# flock(1) is looked for at fixed absolute paths ONLY, never through PATH (a planted `flock` on PATH is not run).
hl_tool() {
  HL_TOOL=""; HL_FLOCK=""
  for _hf in $HL_FLOCKS; do
    if [ -x "$_hf" ]; then HL_FLOCK=$_hf; HL_TOOL=flock; break; fi
  done
  [ -n "$HL_TOOL" ] && return 0
  if [ -x "$HL_PERL" ]; then HL_TOOL=perl
  else HL_WHY="neither flock(1) nor $HL_PERL is available"; return 1; fi
}
# hl_open — open descriptor 9 on the lock file after the safety checks; rc 0, or rc 1 with HL_WHY.
hl_open() {
  HL_WHY=""
  hl_tool || return 1
  case ${HOME-} in /?*) ;; *) HL_WHY="HOME is unset or not absolute"; return 1 ;; esac
  HL_DIR=$HOME/.cache/sparkwright; HL_FILE=$HL_DIR/heavy-arm.lock; HL_HOLDER=$HL_DIR/heavy-arm.holder   # SWAS-903: ~/.cache is writable inside the agent sandbox, ~/.local/state is not; the literal $HOME path, never $XDG_CACHE_HOME
  if [ ! -e "$HL_DIR" ] && [ ! -L "$HL_DIR" ]; then
    ( umask 077; mkdir -p "$HL_DIR" ) 2>/dev/null || { HL_WHY="the state dir cannot be created"; return 1; }
  fi
  _hls=$(ls -ld "$HL_DIR" 2>/dev/null) || { HL_WHY="the state dir cannot be inspected"; return 1; }
  case ${_hls%% *} in
    d????[!w]??[!w]*) ;;
    *) HL_WHY="the state dir is not a plain directory, or is group/world-writable"; return 1 ;;
  esac
  hl_owner_ok "$HL_DIR" || { HL_WHY="the state dir is not owned by the current user"; return 1; }
  [ ! -L "$HL_FILE" ] || { HL_WHY="the lock path is a symlink (never followed, never deleted)"; return 1; }
  if [ -e "$HL_FILE" ]; then
    [ -f "$HL_FILE" ] || { HL_WHY="the lock path is not a regular file"; return 1; }
    hl_owner_ok "$HL_FILE" || { HL_WHY="the lock file is owned by another user"; return 1; }
  fi
  ( umask 077; exec 9>>"$HL_FILE" ) 2>/dev/null || { HL_WHY="the lock file cannot be opened"; return 1; }
  _hum=$(umask); umask 077
  exec 9>>"$HL_FILE"
  umask "$_hum"
  # the same checks again on the path (the window is disclosed, design §11). `-ef /dev/fd/9` was MEASURED unusable: on macOS it never
  # equals the path, so descriptor/path identity is not a portable check and is not made.
  if [ -L "$HL_FILE" ] || ! hl_owner_ok "$HL_FILE"; then
    exec 9>&-
    HL_WHY="the lock path changed while it was being opened"; return 1
  fi
  return 0
}
# hl_try — ONE non-blocking attempt on descriptor 9: rc 0 got it · 1 busy · 2 the helper failed.
hl_try() {
  _htr=0
  case $HL_TOOL in
    flock) "$HL_FLOCK" -n 9 || _htr=$? ;;
    perl)  ( cd / && exec /usr/bin/env -i "$HL_PERL" -MFcntl=:flock -e 'open(my $f, ">&=", 9) or exit 3; flock($f, LOCK_EX|LOCK_NB) or exit 1' ) || _htr=$? ;;
    *) return 2 ;;
  esac
  case $_htr in 0) return 0 ;; 1) return 1 ;; *) HL_TRC=$_htr; return 2 ;; esac
}
# hl_holder_text — the holder note, one sanitised field per line in, one line out (display only).
hl_holder_text() {
  if [ ! -f "$HL_HOLDER" ] || [ -L "$HL_HOLDER" ]; then printf 'unknown (no holder note)'; return 0; fi
  _hp=$(hl_clean "$(LC_ALL=C sed -n 1p "$HL_HOLDER" 2>/dev/null)"); _ht=$(hl_clean "$(LC_ALL=C sed -n 2p "$HL_HOLDER" 2>/dev/null)")
  _hu=$(hl_clean "$(LC_ALL=C sed -n 3p "$HL_HOLDER" 2>/dev/null)"); _hs=$(hl_clean "$(LC_ALL=C sed -n 4p "$HL_HOLDER" 2>/dev/null)")
  printf 'pid %s tree %s unit %s since %s' "${_hp:--}" "${_ht:--}" "${_hu:--}" "${_hs:--}"
}
# hl_note_write <unit> — the display-only holder note (temp file + mv, noclobber, sanitised, LC_ALL=C TZ=UTC0).
hl_note_write() {
  _hnt=$HL_HOLDER.$$
  rm -f "$_hnt" 2>/dev/null || :
  if ( set -C; umask 077
       { hl_clean "$$"; echo; hl_clean "${ROOT-unknown}"; echo; hl_clean "$1"; echo; LC_ALL=C TZ=UTC0 date '+%Y-%m-%dT%H:%M:%SZ'; } > "$_hnt" ) 2>/dev/null
  then
    # a holder path that is a symlink, or exists and is not a regular file, is left alone (mv would write INTO a directory it names)
    if [ -L "$HL_HOLDER" ] || { [ -e "$HL_HOLDER" ] && [ ! -f "$HL_HOLDER" ]; }; then rm -f "$_hnt" 2>/dev/null || :
    else mv -f "$_hnt" "$HL_HOLDER" 2>/dev/null || rm -f "$_hnt" 2>/dev/null || :; fi
  else rm -f "$_hnt" 2>/dev/null || :; fi
  return 0
}
# hl_waited — the seconds since hl_acquire began, for the run log's lock_wait_s (SWAS-568); called only after _hat is set.
hl_waited() { HL_WAIT_S=$(( $(date +%s) - _hat )); return 0; }
hl_fail() {
  HL_STATE=failed; exec 9>&-
  note "UNVERIFIED: heavy-arm lock — $1; the heavy units are not run"
  unv "heavy-arm lock: $1"
  return 0
}
# hl_acquire <unit> — rc 0 held (idempotent), rc 1 not held (UNV set). The ONLY wait of the run: a failure is remembered, so every
# later unit fails fast instead of waiting again.
hl_acquire() {
  case $HL_STATE in held) return 0 ;; failed) return 1 ;; esac
  hl_open || { hl_fail "$HL_WHY"; return 1; }
  _hat=$(date +%s); _hatn=$_hat; _hafirst=1; _hawaited=0
  while :; do
    _har=0; hl_try || _har=$?
    [ "$_har" -ne 0 ] || break
    if [ "$_har" -ne 1 ]; then hl_waited; hl_fail "the lock helper failed (rc ${HL_TRC:-$_har})"; return 1; fi
    if [ $(( $(date +%s) - _hat )) -ge "$HL_BUDGET" ]; then
      hl_waited; hl_fail "the lock stayed busy for the ${HL_BUDGET}s run budget (holder: $(hl_holder_text))"; return 1
    fi
    if [ "$_hafirst" -eq 1 ] || [ $(( $(date +%s) - _hatn )) -ge "$HL_NOTE_S" ]; then
      note "heavy-arm lock: busy (held by $(hl_holder_text)) — waiting for the $1 unit, polling every ${HL_POLL}s, run budget ${HL_BUDGET}s"
      _hafirst=0; _hatn=$(date +%s)
    fi
    _hawaited=1; sleep "$HL_POLL"
  done
  hl_waited
  HL_STATE=held
  if [ "$_hawaited" -eq 1 ]; then
    note "heavy-arm lock: acquired after $(( $(date +%s) - _hat ))s for the $1 unit"
    FREE=$(mem_free_mb 2>/dev/null) || FREE=""     # the floor is re-read AFTER a wait: the reading from before it is stale
    _hamg=0; mem_guard "${FREE-}" "${FLOOR-6144}" || _hamg=$?
    [ "$_hamg" -eq 0 ] || note "WARNING: free memory ${FREE:-unreadable} MB is below the ${FLOOR-6144} MB floor after the wait — a Tier-2 arm would be refused"
  else
    note "heavy-arm lock: acquired for the $1 unit (held until the run's last heavy unit ends)"
  fi
  hl_note_write "$1"
  return 0
}
# hl_need <unit> — the call every heavy unit makes first: rc 0 the lock is held, rc 1 the unit must not run.
hl_need() {
  hl_acquire "$1" && return 0
  note "UNVERIFIED: heavy-arm lock not held — the $1 unit is not run"
  return 1
}
# hl_release — the holder note goes first (while the lock is still ours), then the descriptor closes. The lock file is never deleted.
hl_release() {
  [ "$HL_STATE" = held ] || return 0
  rm -f "$HL_HOLDER" 2>/dev/null || :
  exec 9>&-
  HL_STATE=released
  return 0
}

# ====================================================================== THE RUN LOG (SWAS-568)
# Plan: docs/plans/2026-11-12-prepush-run-log-568-plan.md; design 2026-11-12-ci-local-parity-nightly-design.md (P0, section 3.6, errata C1). A per-user MEASUREMENT CACHE, never evidence:
# one runs.log beside the times table, in $HOME/.cache/sparkwright/prepush/<root-commit>/ (SWAS-903), two records per run (start, end), one per line, ASCII, space-separated key=value. The keys
# are literal text in two fixed printf formats. NO free text: each value is a closed enum, a digit string, a sha or a capped token that passed rl_val (floor_mb is a digits-only env bound, the
# raise-only PREPUSH_MEM_FLOOR_MB), and the free-text sources the lane holds (UNV reasons, paths, the branch, the --base text, the ci-file path, output) have no field. There is NO switch:
# PREPUSH_NO_CACHE does not reach it (a selftest isolates it by HOME). It is written by ONE printf per record (rl_emit), a failure of which is dropped and never a verdict change, and the run
# path never reads it (only --log-report does). Rotation keeps the live log plus three rotated files of about 1 MB each (the card's own cap: the one place data is dropped, by mv overwrite).
# The 16 KB cap applies to the u= list only (units past it are counted in trunc=). A SIGKILLed run leaves a start with no end: --log-report counts it as incomplete.
# Grammar v1:
#   v1 start run=<R> ts=<E> head=<H40> base=<H40|-> row=<ROW|-> mode=<M> ci=<default|other> lane=<T> os=<darwin|linux|other> j=<N: the provisional J> free_mb=<N|-> floor_mb=<N> listing=<N|-> brule=<C>
#   v1 end   run=<R> ts=<E> verdict=<OK|FAIL|UNVERIFIED|PLAN|INTERRUPTED> rc=<N|-> wall_s=<N> lock=<held|failed|none> lock_wait_s=<N|-> ran=<N> fails=<N> crash=<N> u=<U>[,<U>...] [trunc=<N>] jf=<N: the final J> race=<N>
#   (SWAS-868: verdict RACE in U = a unit that failed in the pool and passed serially; jf= and race= are additive.)
#   (SWAS-1141: verdicts CRT and CRR in U = a unit whose first run crashed and was re-run once (CRT, the first run's entry) and whose re-run read clean (CRR; a re-run that did not clean-read carries its own verdict, CRASH, FAIL or UNV);
#   and, after fk=/fktrunc= and only when a re-run fired, crt=<N: the re-runs> crr=<N: of those, the clean ones>. Additive: an older lane's --log-report rejects such a record, as for fk=.)
#   (SWAS-1491: last, and only when the pool loop saw the host suspended, suspend_s=<N: the seconds its one-second pauses took beyond the pause, summed>. Additive, as above. Ceilings count awake time, so a run with suspend_s= is a run whose wall_s= includes a sleep.)
#   (SWAS-1044: after race=, fk=<F>[,<F>...]|- and, only when entries were dropped past FK_UMAX, fktrunc=<N>; F = <bucket>:<name>:<p0|->:<p1|->:<o|s>, one per unit that ran: the process ids just before and after its run, an upper bound
#   on the processes it created, `-` when an id is missing or out of order; o = it ran in the pool, so its window holds its neighbours' processes. Nothing is printed.)
#   R = <epoch>-<pid>; mode = default|warranted|green-on-clone|exports|slow|non-vacuity|plan|job (SWAS-1450: --job; its PASS is logged OK, RED FAIL and PARTIAL UNVERIFIED, no new verdict word); lane = a checksum of the checkout path, not the path itself (tells clones apart); row = HEAD's Kit-Row
#   trailer; brule = the clauses of the design's rule (3.3) that would fire (battery_rule): none, or a,b-partial,c,d,e joined; U = <bucket>:<name>:<verdict>:<secs>:<rss_kb> (a repeated name
#   gets #2, #3; verdict OK|FAIL|UNV|CRASH|SKIP|NA|CIB|RACE|CRT|CRR; no unit argv; rss_kb is `-` when unavailable); rc is `-` for INTERRUPTED (a trap does not know it).
#   (SWAS-871: a core-selftest unit of a split target is named <path>@<g>, the group in [a-z0-9]+, checked apart from the path's charset by rl_name; --log-report reads that name and prints one `# unit seconds` line per core-selftest unit.)
# HONEST LABEL for rss_kb [measured, sampled]: the arm group's summed RSS (ps -o rss, KB), sampled once a second by the watchdog; it misses spikes shorter than a tick and descendants that left
# the group; the arm can forge it (ctl is reachable), which is acceptable for a measurement. With no /usr/bin/perl there is no group, so `-`.
RL_ON=0; RL_FILE=""; RL_RUN=""; RL_T0=0; RL_U=""; RL_TRUNC=0; RL_ENDED=0; RL_SEEN=""; RL_UMAX=16384; FK_U=""; FK_TRUNC=0; FK_UMAX=16384; FK_P0=""; FK_P1=""; FK_OV=0
# the card's 1 MB cap: a plain assignment (no knob); a selftest scales it in a lane COPY
RL_CAP=1048576
RUN_RSS="-"; HL_WAIT_S="-"
# rl_val <class> <value> — the value when it holds only its class's bytes and fits the class's cap, else `-` (the basename_ok idiom: whole-string tr -cd, newline-safe).
rl_val() {
  case $1 in
    num) _rv_cs='0-9'; _rv_n=12 ;;
    sha) _rv_cs='0-9a-f'; _rv_n=40 ;;
    row) _rv_cs='A-Z0-9-'; _rv_n=32 ;;
    brule) _rv_cs='a-z,-'; _rv_n=40 ;;
    base) _rv_cs='a-z0-9.-'; _rv_n=64 ;;
    path) _rv_cs='A-Za-z0-9._/-'; _rv_n=128 ;;
    *) printf '%s' -; return 0 ;;
  esac
  if [ -z "$2" ] || [ "${#2}" -gt "$_rv_n" ]; then printf '%s' -; return 0; fi
  if [ "$1" = row ]; then   # a row id starts with a letter or a digit, never `-`
    case $2 in
      -*) printf '%s' -; return 0 ;;
    esac
  fi
  if [ "$(printf '%s' "$2" | LC_ALL=C tr -cd "$_rv_cs")" = "$2" ]; then printf '%s' "$2"; else printf '%s' -; fi
  return 0
}
# rl_name <bucket> <name> — a unit name: a repo-relative path for core-selftest, else a basename; anything else (a leading slash, a `..`) is `-`.
rl_name() {
  _rn_g=""
  case $1 in
    core-selftest) _rn_p=$2   # SWAS-871: a group unit is <path>@<g>; the path keeps its charset and the group is checked apart, against [a-z0-9]+
                   case $2 in *@*) _rn_p=${2%@*}; _rn_g=${2##*@}; case $_rn_g in ''|*[!a-z0-9]*) _rn_g=BAD ;; *) _rn_g=@$_rn_g ;; esac ;; esac
                   _rn_v=$(rl_val path "$_rn_p") ;;
    *) _rn_v=$(rl_val base "$2") ;;
  esac
  case $_rn_v in
    /*|*..*) _rn_v=- ;;
  esac
  if [ "$_rn_g" = BAD ]; then _rn_v=-; fi
  if [ "$_rn_v" != - ]; then _rn_v=$_rn_v$_rn_g; fi   # RLGRP
  printf '%s' "$_rn_v"
}
# rl_bucket <bucket> — the unit's bucket, from a closed list.
rl_bucket() {
  case $1 in
    core-live|core-selftest|core-shellcheck|core-parselint|core-secretscan|core-board|twin|heavy|touched-readers) printf '%s' "$1" ;;
    *) printf '%s' other ;;
  esac
}
rl_off() { RL_ON=0; note "run log: off — $1"; return 0; }
# rl_file_ok <path> — rc 0 when the path is absent, or is a regular, non-symlink file owned by the current user (numeric uid, as the lock's own check).
rl_file_ok() {
  [ -e "$1" ] || [ -L "$1" ] || return 0
  [ ! -L "$1" ] && [ -f "$1" ] && hl_owner_ok "$1"
}
# rl_init — find and check the state dir with the leaf rules of tr_state (HOME absolute, a plain dir, not group/world-writable, owned by the numeric uid, rwx), and the log and its three
# rotated files if present (regular, no symlink, ours). Anything else turns the log off with ONE note: unlike tr_refuse it NEVER calls unv.
rl_init() {
  RL_ON=0; RL_FILE=""
  case ${HOME-} in
    /?*) ;;
    *) rl_off "HOME is unset or not absolute"; return 0 ;;
  esac
  _ri_r=$(git rev-list --max-parents=0 HEAD 2>/dev/null | sed -n 1p) || _ri_r=""
  case $_ri_r in
    ''|*[!0-9a-f]*) rl_off "no root commit"; return 0 ;;
  esac
  _ri_d=$HOME/.cache/sparkwright/prepush/$_ri_r   # SWAS-903: the run log lives under ~/.cache (writable in the agent sandbox); the --warranted pass cache stays under ~/.local/state
  if [ ! -e "$_ri_d" ] && [ ! -L "$_ri_d" ]; then
    ( umask 077; mkdir -p "$_ri_d" ) 2>/dev/null || { rl_off "the state dir cannot be created"; return 0; }
  fi
  _ri_l=$(ls -ld "$_ri_d" 2>/dev/null) || { rl_off "the state dir cannot be inspected"; return 0; }
  case ${_ri_l%% *} in
    d????[!w]??[!w]*) ;;
    *) rl_off "the state dir is not a plain directory, or is group/world-writable"; return 0 ;;
  esac
  hl_owner_ok "$_ri_d" || { rl_off "the state dir is not owned by the current user"; return 0; }
  if [ ! -r "$_ri_d" ] || [ ! -w "$_ri_d" ] || [ ! -x "$_ri_d" ]; then rl_off "the state dir is unreadable"; return 0; fi
  for _ri_s in "" .1 .2 .3; do
    rl_file_ok "$_ri_d/runs.log$_ri_s" || { rl_off "runs.log$_ri_s is not a regular file of the current user"; return 0; }
  done
  RL_FILE=$_ri_d/runs.log; RL_ON=1
  return 0
}
# rl_emit <line> — ONE printf per record; a failure is dropped, never a verdict change (no unv: the log is a measurement, not evidence). The file is re-checked first (a link planted since rl_init).
rl_emit() {
  [ "$RL_ON" -eq 1 ] || return 0
  rl_file_ok "$RL_FILE" || return 0
  ( umask 077; printf '%s\n' "$1" >> "$RL_FILE" ) 2>/dev/null || :   # RLWRITE
  return 0
}
# rl_rotate — at the cap, runs.log.2 -> .3, .1 -> .2, runs.log -> .1: three files are kept and the oldest is dropped by mv overwrite (the card's own 1 MB cap; every mv best-effort).
# The cap is checked here, at the next rl_start, so one run's records can push runs.log past it: the end record can reach about 33 KB (16 KB of u= and 16 KB of fk=). Not fixed: the overshoot is bounded per run and existed before SWAS-1044; only its size grows.
rl_rotate() {
  [ -f "$RL_FILE" ] || return 0
  _rr_sz=$(wc -c < "$RL_FILE" 2>/dev/null | tr -d ' ') || _rr_sz=0
  case $_rr_sz in
    ''|*[!0-9]*) _rr_sz=0 ;;
  esac
  [ "$_rr_sz" -ge "$RL_CAP" ] || return 0
  mv -f "$RL_FILE.2" "$RL_FILE.3" 2>/dev/null || :   # RLROT
  mv -f "$RL_FILE.1" "$RL_FILE.2" 2>/dev/null || :   # RLROT
  mv -f "$RL_FILE" "$RL_FILE.1" 2>/dev/null || :   # RLROT
  return 0
}
# rl_mode — the mode from the parsed flags, never their operands.
rl_mode() {
  if [ "$PLAN" -eq 1 ]; then printf '%s' plan; return 0; fi
  if [ -n "$JOB" ]; then printf '%s' job; return 0; fi   # JOBMODE
  if [ "$WARRANTED" -eq 1 ]; then printf '%s' warranted; return 0; fi
  case $HEAVY in
    green-on-clone|exports|slow|non-vacuity) printf '%s' "$HEAVY" ;;
    *) printf '%s' default ;;
  esac
}
rl_os() {
  case $(uname -s 2>/dev/null) in
    Darwin) printf '%s' darwin ;;
    Linux) printf '%s' linux ;;
    *) printf '%s' other ;;
  esac
}
# br_norm — stdin: `git diff --raw -z` with its NULs turned into \001 (callers: tr '\0' '\001'), so a newline inside a record stays INSIDE it. The records are read BY POSITION, strictly in
# pairs (an odd one is the header `:mode mode sha sha S`, an even one the path), never by a leading `:`. Prints `<A|D|M|T><TAB><path>` (a mode change on M reads T). Anything it cannot
# trust (a record holding a newline, a header of another shape, an odd count) prints `E<TAB>-`, which battery_rule reads as clause e: unknown fires.
br_norm() {
  LC_ALL=C awk '
    BEGIN { RS = "\001" }
    index($0, "\n") { bad = 1; next }   # RLNL
    NR % 2 == 1 { if ($0 !~ /^:[0-7]+ [0-7]+ [0-9a-f]+ [0-9a-f]+ [A-Z]$/) { bad = 1; next }
                  split($0, f, " "); st = f[5]; if (st == "M" && substr(f[1], 2) != f[2]) st = "T"; next }
    { print st "\t" $0 }
    END { if (bad || NR % 2) print "E\t-" }'
}
# battery_rule — stdin: one `<A|D|M|T><TAB><path>` per line. Prints the clauses of the design's rule (section 3.3, as errata C1 gives it) that would fire, comma-joined in a fixed order, or
# `none`: (a) .claude/ or hooks/ touched; (b) conformance/agent-autonomy*.sh, labelled partial until P4 names the sourced and fixture paths; (c) an added, deleted or re-moded path under
# scripts/, conformance/, hooks/ or .claude/; (d) .github/workflows/ or .kit/; (e) an empty listing. It only RECORDS: P0 runs no battery. P4 reuses this one function.
battery_rule() {
  LC_ALL=C awk -F'\t' '
    { n++; st = $1; p = $2
      if (st == "E") e = 1
      if (p ~ /^(\.claude|hooks)\//) a = 1
      if (p ~ /^conformance\/agent-autonomy[a-z0-9._-]*\.sh$/) b = 1
      if ((st == "A" || st == "D" || st == "T") && p ~ /^(scripts|conformance|hooks|\.claude)\//) c = 1   # RLCC
      if (p ~ /^(\.github\/workflows|\.kit)\//) d = 1 }
    END {
      if (n == 0) e = 1
      o = ""
      if (a) o = o ",a"
      if (b) o = o ",b-partial"
      if (c) o = o ",c"
      if (d) o = o ",d"
      if (e) o = o ",e"
      print (o == "" ? "none" : substr(o, 2)) }'
}
# rl_brule — battery_rule over the run's own listing: the committed delta against the merge-base plus the untracked files (counted as added). No merge-base or listing is clause e.
rl_brule() {
  if [ -z "$MB" ] || [ ! -f "$WORK/listing" ]; then printf '%s' e; return 0; fi
  {
    git diff -z --raw --no-renames "$MB" HEAD 2>/dev/null | tr '\0' '\001' | br_norm
    git ls-files -z --others --exclude-standard 2>/dev/null | tr '\0' '\001' |
      LC_ALL=C awk 'BEGIN { RS = "\001" } index($0, "\n") { e = 1; next } { print "A\t" $0 } END { if (e) print "E\t-" }'
  } | battery_rule
}
# rl_start <ci-file> — the start record, once, after the listing is known. Every value passes rl_val or is a closed enum.
rl_start() {
  rl_init
  [ "$RL_ON" -eq 1 ] || return 0
  RL_T0=$(date +%s); RL_RUN=$(rl_val num "$RL_T0")-$(rl_val num "$$")
  RL_U=""; RL_TRUNC=0; RL_ENDED=0; RL_SEEN=""; FK_U=""; FK_TRUNC=0
  rl_rotate
  _rl_head=$(rl_val sha "$(git rev-parse HEAD 2>/dev/null || :)")
  _rl_base=$(rl_val sha "$BASE_SHA")   # RLBASE
  _rl_row0=$(git log -1 --format='%(trailers:key=Kit-Row,valueonly)' HEAD 2>/dev/null | sed -n 1p) || _rl_row0=""
  _rl_row=$(rl_val row "$_rl_row0")   # RLROW
  _rl_lane=$(rl_val num "$(printf '%s' "$ROOT" | cksum | cut -d' ' -f1)")   # RLLANE
  _rl_ci=other; [ "$1" != "$CI_DEFAULT" ] || _rl_ci=default
  _rl_n=$(rl_val num "$(grep -c '' "$WORK/listing" 2>/dev/null || :)")
  _rl_j=$(rl_val num "$POOL_J")   # RLJ
  rl_emit "$(printf 'v1 start run=%s ts=%s head=%s base=%s row=%s mode=%s ci=%s lane=%s os=%s j=%s free_mb=%s floor_mb=%s listing=%s brule=%s' \
    "$RL_RUN" "$(rl_val num "$RL_T0")" "$_rl_head" "$_rl_base" "$_rl_row" "$(rl_mode)" "$_rl_ci" "$_rl_lane" "$(rl_os)" "$_rl_j" "$(rl_val num "$FREE")" "$(rl_val num "$FLOOR")" "$_rl_n" "$(rl_val brule "$(rl_brule)")")"
  return 0
}
# fk_rec <bucket> <name> — SWAS-1044: one unit's process window (FK_P0 = the unit's job id, FK_P1 = the id of one short process started after it was reaped) as <bucket>:<name>:<p0|->:<p1|->:<o|s>
# on FK_U (o = ran in the pool, so its window holds its neighbours' processes). An id that is not 1 to 12 digits, or a p1 not above p0, reads `-:-`: missing data, never a wrong number. Builtins only; always rc 0.
# It clears FK_P0, FK_P1 and FK_OV on both its exits (# FKSTALE), so a later row whose unit took no probe reads -:-:s, never the previous unit's ids (pooled rows get theirs back from pool_load and # FKINTR just before rl_u).
# The probe (run_bg and pool_reap) runs in the lane's own, unscrubbed environment: on macOS bash 3.2 an exported function named printf would run in it. Not fixed: whoever sets the lane's environment can already run anything, the lane's unscrubbed git, awk and sed calls already trust it, and the probe's output is digit-checked here.
fk_rec() {
  _fk_a=$FK_P0; _fk_c=$FK_P1; _fk_bad=0
  for _fk_v in "$FK_P0" "$FK_P1"; do
    case $_fk_v in
      ''|*[!0-9]*|?????????????*) _fk_bad=1 ;;   # FKDIG
    esac
  done
  [ "$_fk_bad" -eq 1 ] || [ "$FK_P1" -gt "$FK_P0" ] || _fk_bad=1   # FKWRAP
  if [ "$_fk_bad" -eq 1 ]; then _fk_a=-; _fk_c=-; fi
  _fk_f=s; [ "$FK_OV" != 1 ] || _fk_f=o   # FKOV
  _fk_e=$1:$2:$_fk_a:$_fk_c:$_fk_f
  FK_P0=; FK_P1=; FK_OV=0   # FKSTALE
  if [ $(( ${#FK_U} + ${#_fk_e} + 1 )) -gt "$FK_UMAX" ]; then FK_TRUNC=$((FK_TRUNC + 1)); return 0; fi   # FKCAP
  FK_U=${FK_U:+$FK_U,}$_fk_e
  return 0
}
# rl_u <bucket> <name> <verdict> [run] — one unit, called wherever a verdict row is printed. With `run` its secs and sampled RSS are the unit just run's (RUN_S, RUN_RSS), else 0 and `-`.
# The units pile up in a shell VARIABLE (never a $WORK file: an arm can reach $WORK). A unit past the 16 KB cap is counted in trunc=, not written.
rl_u() {
  [ "$RL_ON" -eq 1 ] || return 0
  _ru_b=$(rl_bucket "$1"); _ru_n=$(rl_name "$1" "$2")
  case $3 in
    OK|FAIL|UNV|CRASH|SKIP|NA|CIB|RACE|CRT|CRR) _ru_v=$3 ;;
    *) _ru_v=- ;;
  esac
  _ru_s=0; _ru_r=-
  if [ "${4-}" = run ]; then _ru_s=$(rl_val num "$RUN_S"); _ru_r=$(rl_val num "$RUN_RSS"); fi
  _ru_k=$_ru_b:$_ru_n
  _ru_c=$(printf '%s' "$RL_SEEN" | grep -cxF -e "$_ru_k" || :)
  RL_SEEN="$RL_SEEN$_ru_k$NL"
  [ "${_ru_c:-0}" -eq 0 ] || _ru_n="$_ru_n#$((_ru_c + 1))"
  _ru_e=$_ru_b:$_ru_n:$_ru_v:$_ru_s:$_ru_r
  [ "${4-}" != run ] || fk_rec "$_ru_b" "$_ru_n" || :   # FKRUNG # FKCALL
  if [ $(( ${#RL_U} + ${#_ru_e} + 1 )) -gt "$RL_UMAX" ]; then RL_TRUNC=$((RL_TRUNC + 1)); return 0; fi
  RL_U=${RL_U:+$RL_U,}$_ru_e
  return 0
}
# rl_end <verdict> <rc|-> — the end record, once. verdict() writes it with the word and rc it prints and returns; cleanup writes INTERRUPTED.
rl_end() {
  [ "$RL_ON" -eq 1 ] && [ "$RL_ENDED" -eq 0 ] || return 0
  RL_ENDED=1
  case $1 in
    OK|FAIL|UNVERIFIED|PLAN|INTERRUPTED) _re_v=$1 ;;
    *) _re_v=UNVERIFIED ;;
  esac
  case $HL_STATE in
    held|released) _re_l=held ;;
    failed) _re_l=failed ;;
    *) _re_l=none ;;
  esac
  _re_now=$(date +%s)
  _re_t=""; [ "$RL_TRUNC" -eq 0 ] || _re_t=" trunc=$RL_TRUNC"
  _re_jf=$(rl_val num "$POOL_JF")   # RLJF: the J the run actually used (1 unless the pool ran); POOL_J stays what ri_wd reads
  _re_ft=""; [ "$FK_TRUNC" -eq 0 ] || _re_ft=" fktrunc=$FK_TRUNC"
  [ "$CRT_N" -eq 0 ] || _re_ft="$_re_ft crt=$(rl_val num "$CRT_N") crr=$(rl_val num "$CRR_N")"   # SWAS-1141: after fk=/fktrunc=, only when a crash re-run fired
  _re_su=""; [ "$POOL_SUSP" -eq 0 ] || _re_su=" suspend_s=$(rl_val num "$POOL_SUSP")"   # SWAS-1491: only when the pool loop saw a suspend
  rl_emit "$(printf 'v1 end run=%s ts=%s verdict=%s rc=%s wall_s=%s lock=%s lock_wait_s=%s ran=%s fails=%s crash=%s u=%s%s jf=%s race=%s fk=%s%s%s' \
    "$RL_RUN" "$(rl_val num "$_re_now")" "$_re_v" "$(rl_val num "$2")" "$(rl_val num "$((_re_now - RL_T0))")" "$_re_l" "$(rl_val num "$HL_WAIT_S")" \
    "$(rl_val num "$RAN")" "$(rl_val num "$FAILS")" "$(rl_val num "$CRASH")" "${RL_U:--}" "$_re_t" "$_re_jf" "$(rl_val num "$RACE_N")" "${FK_U:--}" "$_re_ft" "$_re_su")"
  return 0
}
# rl_rss_tick <pgid> — ONE sample of the arm group's summed RSS (`ps -o rss`, KB); the largest is kept in $WORK/ctl/rss.peak. Called by the watchdog's once-a-second tick; best-effort.
rl_rss_tick() {
  _rk_c=${U_CTL:-$WORK/ctl}   # SWAS-868: a pooled unit samples into its own control dir
  [ ! -L "$_rk_c/rss.peak" ] || return 0   # an arm that planted a link here is never read or written through
  _rk_t=$(ps -A -o pgid= -o rss= 2>/dev/null | LC_ALL=C awk -v g="$1" '$1 == g { s += $2 } END { print s + 0 }') || return 0
  case $_rk_t in
    ''|*[!0-9]*) return 0 ;;
  esac
  _rk_p=0
  [ ! -f "$_rk_c/rss.peak" ] || _rk_p=$(cat "$_rk_c/rss.peak" 2>/dev/null) || _rk_p=0
  case $_rk_p in
    ''|*[!0-9]*) _rk_p=0 ;;
  esac
  [ "$_rk_t" -le "$_rk_p" ] || printf '%s\n' "$_rk_t" > "$_rk_c/rss.peak" 2>/dev/null || :
  return 0
}
# rl_rss_read — sets RUN_RSS from the unit's sample file (digits only, at most 12), else `-` (no process group, no sample, or a unit shorter than one tick).
rl_rss_read() {
  RUN_RSS=-
  _rd_c=${U_CTL:-$WORK/ctl}
  [ -f "$_rd_c/rss.peak" ] && [ ! -L "$_rd_c/rss.peak" ] || return 0
  _rd_v=$(sed -n 1p "$_rd_c/rss.peak" 2>/dev/null) || _rd_v=""
  RUN_RSS=$(rl_val num "$_rd_v")
  return 0
}
# ---- --log-report: read-only; executes nothing and makes no network call (no gh, no fetch: local refs only; its git calls run with GIT_NO_LAZY_FETCH=1, which an older git ignores). It never
# prints a zero for missing data: it prints `unavailable: <why>`. It reads a log only from a state dir that passes rl_init's folder check, and accepts a record only if every value matches the v1 grammar.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
LRPROG='
function kv(line, a,  n, i, p, t) {
  split("", a); n = split(line, t, " ")
  for (i = 3; i <= n; i++) { p = index(t[i], "="); if (p > 1) a[substr(t[i], 1, p - 1)] = substr(t[i], p + 1) }
  return n }
function sortn(v, n,  i, j, x) {
  for (i = 2; i <= n; i++) { x = v[i]; for (j = i - 1; j >= 1 && v[j] > x; j--) v[j + 1] = v[j]; v[j + 1] = x } }
function pct(v, n, p) { return v[int((p * n + 99) / 100)] }
function gk(r, kind) { return (kind == 1 ? M[r] : B[r]) }
function okf(k, re) { return ((k in f) && f[k] ~ re) }
function oku(s,  m, j, y) {
  if (s == "-") return 1
  m = split(s, y, ",")
  for (j = 1; j <= m; j++) if (y[j] !~ "^[a-z-]+:[-A-Za-z0-9._/#@]+:(OK|FAIL|UNV|CRASH|SKIP|NA|CIB|RACE|CRT|CRR):[0-9]+:([0-9]+|-)$") return 0   # CRTGRAM
  return 1 }
function okmode() { return okf("mode", "^(default|warranted|green-on-clone|exports|slow|non-vacuity|plan|job)$") }   # JOBGRAM
function okstart(n) {
  return (n == 16 && okf("run", "^[0-9]+-[0-9]+$") && okf("ts", "^[0-9]+$") && okf("head", "^[0-9a-f]+$") && length(f["head"]) == 40 \
    && okf("base", "^([0-9a-f]+|-)$") && (f["base"] == "-" || length(f["base"]) == 40) && okf("row", "^([A-Z0-9][-A-Z0-9]*|-)$") \
    && okmode() && okf("ci", "^(default|other)$") && okf("lane", "^[0-9]+$") \
    && okf("os", "^(darwin|linux|other)$") && okf("j", "^[0-9]+$") && okf("free_mb", "^([0-9]+|-)$") && okf("floor_mb", "^[0-9]+$") \
    && okf("listing", "^([0-9]+|-)$") && okf("brule", "^[a-z,-]+$")) }
function okfk(s,  m, j, y) {
  if (s == "-") return 1
  m = split(s, y, ",")
  for (j = 1; j <= m; j++) if (y[j] !~ "^[a-z-]+:[-A-Za-z0-9._/#@]+:([0-9]+|-):([0-9]+|-):(o|s)$") return 0   # FKGRAM
  return 1 }
function okend(n,  e) {
  e = 13 + (("trunc" in f) ? 1 : 0) + (("race" in f) ? 1 : 0) + (("jf" in f) ? 1 : 0)   # RLOKEND
  e += (("fk" in f) ? 1 : 0) + (("fktrunc" in f) ? 1 : 0)   # FKREC
  e += (("crt" in f) ? 1 : 0) + (("crr" in f) ? 1 : 0)
  e += (("suspend_s" in f) ? 1 : 0)   # SWAS-1491
  if ((("crt" in f) && !okf("crt", "^[0-9]+$")) || (("crr" in f) && !okf("crr", "^[0-9]+$"))) return 0
  if (("suspend_s" in f) && !okf("suspend_s", "^[0-9]+$")) return 0
  if (("fk" in f) && !okfk(f["fk"])) return 0
  if (("fktrunc" in f) && !okf("fktrunc", "^[0-9]+$")) return 0   # FKGRAMT
  return (n == e && (!("trunc" in f) || okf("trunc", "^[0-9]+$")) && (!("race" in f) || okf("race", "^[0-9]+$")) && (!("jf" in f) || okf("jf", "^[0-9]+$")) && okf("run", "^[0-9]+-[0-9]+$") && okf("ts", "^[0-9]+$") \
    && okf("verdict", "^(OK|FAIL|UNVERIFIED|PLAN|INTERRUPTED)$") && okf("rc", "^([0-9]+|-)$") && okf("wall_s", "^([0-9]+|-)$") \
    && okf("lock", "^(held|failed|none)$") && okf("lock_wait_s", "^([0-9]+|-)$") && okf("ran", "^[0-9]+$") && okf("fails", "^[0-9]+$") \
    && okf("crash", "^[0-9]+$") && ("u" in f) && oku(f["u"])) }
function grp(label, kind,  r, g, n, G, tmp, any) {
  split("", G)
  for (r in E) if ((r in S) && (r in W)) G[gk(r, kind)] = 1
  any = 0
  for (g in G) { n = 0; split("", tmp)
    for (r in E) if ((r in S) && (r in W) && gk(r, kind) == g) tmp[++n] = W[r]
    sortn(tmp, n); any = 1
    printf "# wall_s by %s %s: n=%d p50=%d p90=%d [M]\n", label, (g == "" ? "?" : g), n, pct(tmp, n, 50), pct(tmp, n, 90) }
  if (!any) printf "# wall_s by %s: unavailable: no run has both a start and an end record\n", label }
{ if ($1 != "v1" || ($2 != "start" && $2 != "end")) { bad++; next }
  nt = kv($0, f); r = f["run"]
  if (($2 == "start" && !okstart(nt)) || ($2 == "end" && !okend(nt))) { bad++; next }
  if ($2 == "start") {
    if (r in S) { bad++; next }
    S[r] = 1; starts++; M[r] = f["mode"]; B[r] = (f["brule"] == "none" ? "none" : "any"); next }
  if (r in E) { bad++; next }
  E[r] = 1; ends++; V[f["verdict"]]++
  if (f["wall_s"] ~ /^[0-9]+$/) W[r] = f["wall_s"] + 0
  if (f["lock_wait_s"] ~ /^[0-9]+$/) { lw += f["lock_wait_s"]; lwn++ }
  if (f["lock"] == "failed") lf++
  if (("jf" in f) && f["jf"] + 0 >= 2) pj++
  if ("race" in f) rcn += f["race"] + 0
  if ("crash" in f) cs += f["crash"] + 0
  if ("crt" in f) ct += f["crt"] + 0
  if ("crr" in f) cr += f["crr"] + 0
  lk = ""
  nu = split(f["u"], U, ",")
  for (i = 1; i <= nu; i++) {
    if (split(U[i], x, ":") != 5) continue
    nm0 = x[2]; sub("#[0-9]+$", "", nm0)
    if (x[3] == "CRT") { fc++; lk = x[1] ":" nm0 } else { if (x[3] == "CRASH" && (x[1] ":" nm0) != lk) fc++; lk = "" }
    nm = x[2]; sub("#[0-9]+$", "", nm); k = x[1] ":" nm
    if (x[5] ~ /^[0-9]+$/ && (!(k in RM) || x[5] + 0 > RM[k])) RM[k] = x[5] + 0
    if (x[1] == "core-selftest" && x[4] ~ /^[0-9]+$/) { UQ[nm]++; US[nm, UQ[nm]] = x[4] + 0 }   # LRUNITC
  } }
END {
  if (starts == 0) { printf "# run log: unavailable: no start record could be read (%d malformed line(s) skipped)\n", bad + 0; exit }
  inc = 0; for (r in S) if (!(r in E)) inc++
  printf "# runs: %d started, %d ended, %d incomplete (no end record: killed, or still running); %d malformed line(s) skipped [M]\n", starts, ends + 0, inc, bad + 0
  vs = ""; for (v in V) vs = vs " " v "=" V[v]
  if (vs == "") print "# verdicts: unavailable: no run has ended"; else printf "# verdicts:%s\n", vs
  grp("mode", 1); grp("battery rule", 2)
  printf "# pool runs [M]: jf >= 2 in %d of %d ended run(s); RACE units %d (a unit that failed in parallel and passed serially)\n", pj + 0, ends + 0, rcn + 0
  if (ends == 0) print "# crash re-runs: unavailable: no run has ended"; else printf "# crash re-runs [M]: crash=%d crt=%d crr=%d over %d ended run(s); first-run crashes %d (a unit whose first run crashed, re-run or not)\n", cs + 0, ct + 0, cr + 0, ends + 0, fc + 0
  if (lwn == 0) print "# lock wait: unavailable: no run took the heavy-arm lock"
  else printf "# lock wait: %d s in total over %d run(s) that took the lock; the lock failed in %d run(s) [M]\n", lw, lwn, lf + 0
  mx = 0; mk = ""; nk = 0
  for (k in RM) { nk++; if (RM[k] > mx) { mx = RM[k]; mk = k } }
  if (nk == 0) print "# unit peak RSS: unavailable: no unit carried a sample (a - means no process group, or a unit shorter than one tick)"
  else {
    printf "# unit peak RSS [M, sampled]: the arm group summed RSS, sampled once a second; it misses spikes shorter than a tick and descendants that left the group. U = %d KB (%s) over %d unit(s)\n", mx, mk, nk
    for (t = 1; t <= 5; t++) { bk = ""; bv = -1
      for (k in RM) if (!(k in P) && RM[k] > bv) { bv = RM[k]; bk = k }
      if (bk == "") break
      P[bk] = 1; printf "#   %s %d KB\n", bk, bv } }
  uq = 0; for (un in UQ) UNM[++uq] = un; sortn(UNM, uq); for (ui = 1; ui <= uq; ui++) { un = UNM[ui]; split("", UT); for (uj = 1; uj <= UQ[un]; uj++) UT[uj] = US[un, uj]; sortn(UT, UQ[un]); printf "# unit seconds [M]: %s n=%d p50=%d max=%d\n", un, UQ[un], pct(UT, UQ[un], 50), UT[UQ[un]] }   # LRUNIT
}'
# shellcheck disable=SC2016
LSPROG='
{ n++
  if ($0 != "none") any++
  m = split($0, t, ",")
  for (i = 1; i <= m; i++) c[t[i]]++ }
END {
  printf "# merged-PR share as of local %s %s (n=%d first-parent commit(s) in the last 30 days; a squash merge is assumed to be one PR) [M]:\n", ref, sha, n
  printf "# guard-touching share (clause a: .claude/ or hooks/ changed): %d/%d [M]\n", c["a"] + 0, n
  printf "# battery-rule share (any of a-e; clause b is partial until P4 names the sourced and fixture paths): %d/%d [M]\n", any + 0, n
  printf "# per clause: a=%d b-partial=%d c=%d d=%d e=%d\n", c["a"] + 0, c["b-partial"] + 0, c["c"] + 0, c["d"] + 0, c["e"] + 0 }'
# lr_runs — the log's own numbers, from runs.log and its rotated files (oldest first). A malformed or repeated line is skipped and counted, never trusted.
lr_runs() {
  case ${HOME-} in
    /?*) ;;
    *) note "run log: unavailable: HOME is unset or not absolute"; return 0 ;;
  esac
  _lr_r=$(git rev-list --max-parents=0 HEAD 2>/dev/null | sed -n 1p) || _lr_r=""
  case $_lr_r in
    ''|*[!0-9a-f]*) note "run log: unavailable: no root commit"; return 0 ;;
  esac
  _lr_d=$HOME/.cache/sparkwright/prepush/$_lr_r
  if [ -L "$_lr_d" ] || [ ! -d "$_lr_d" ] || ! hl_owner_ok "$_lr_d"; then
    note "run log: unavailable: no run log yet for this repository (each pre-push run writes one)"; return 0
  fi
  _lr_l=$(ls -ld "$_lr_d" 2>/dev/null) || _lr_l=""
  case ${_lr_l%% *} in
    d????[!w]??[!w]*) ;;
    *) note "run log: unavailable: the state dir is not a plain directory, or is group/world-writable"; return 0 ;;
  esac
  set --
  for _lr_s in .3 .2 .1 ""; do
    if [ -f "$_lr_d/runs.log$_lr_s" ] && rl_file_ok "$_lr_d/runs.log$_lr_s"; then
      [ -r "$_lr_d/runs.log$_lr_s" ] || { note "run log: unavailable: a log file cannot be read"; return 0; }
      set -- "$@" "$_lr_d/runs.log$_lr_s"
    fi
  done
  if [ "$#" -eq 0 ]; then note "run log: unavailable: no readable runs.log in the state dir"; return 0; fi
  LC_ALL=C awk "$LRPROG" "$@"
}
# lr_poolk — SWAS-868: `@pool-k units: <N>`, the @pool-k rows in the times table (the units the pool has sent back to serial). Read only by --log-report, never by a run. A missing table, or one that fails tr_state's safety check, is
# `unavailable: <why>`, never 0; an existing table with no @pool-k row is 0. A row whose blob is not 40 or 64 hex digits is skipped, and a key counts once.
lr_poolk() {
  case ${HOME-} in
    /?*) ;;
    *) note "@pool-k units: unavailable: HOME is unset or not absolute"; return 0 ;;
  esac
  _lp_r=$(git rev-list --max-parents=0 HEAD 2>/dev/null | sed -n 1p) || _lp_r=""
  case $_lp_r in
    ''|*[!0-9a-f]*) note "@pool-k units: unavailable: no root commit"; return 0 ;;
  esac
  _lp_d=$HOME/.cache/sparkwright/prepush/$_lp_r
  if [ -L "$_lp_d" ] || [ ! -d "$_lp_d" ] || ! hl_owner_ok "$_lp_d"; then note "@pool-k units: unavailable: no state dir for this repository yet"; return 0; fi
  _lp_l=$(ls -ld "$_lp_d" 2>/dev/null) || _lp_l=""
  case ${_lp_l%% *} in
    d????[!w]??[!w]*) ;;
    *) note "@pool-k units: unavailable: the state dir is not a plain directory, or is group/world-writable"; return 0 ;;
  esac
  if [ ! -e "$_lp_d/times.tsv" ] && [ ! -L "$_lp_d/times.tsv" ]; then note "@pool-k units: unavailable: no times table yet"; return 0; fi
  if [ ! -f "$_lp_d/times.tsv" ] || [ -L "$_lp_d/times.tsv" ] || [ ! -r "$_lp_d/times.tsv" ]; then note "@pool-k units: unavailable: times.tsv is not a readable regular file"; return 0; fi
  _lp_n=$(LC_ALL=C awk -F'\t' '$1 == "@pool-k" && $2 != "" && $3 ~ /^[0-9a-f]+$/ && (length($3) == 40 || length($3) == 64) { k[$2] = 1 } END { n = 0; for (x in k) n++; print n }' "$_lp_d/times.tsv" 2>/dev/null) || _lp_n=""   # RLPKN
  case $_lp_n in
    ''|*[!0-9]*) note "@pool-k units: unavailable: the times table cannot be read"; return 0 ;;
  esac
  note "@pool-k units: $_lp_n"   # RLPK
}
# lr_share — the guard-touching and battery-rule shares over the first-parent history of the local base ref for the last 30 days (one squash merge is assumed to be one PR).
lr_share() {
  # no lazy fetch from a partial clone's promisor remote: this report makes no network call (an older git ignores GIT_NO_LAZY_FETCH, so there the guarantee is the report's own commands only)
  GIT_NO_LAZY_FETCH=1; export GIT_NO_LAZY_FETCH
  _ls_s=$(git rev-parse --verify --end-of-options "$BASE^{commit}" 2>/dev/null) || {
    note "merged-PR share: unavailable: $BASE does not resolve to a commit locally (this report fetches nothing)"
    return 0
  }
  _ls_l=$(git rev-list --first-parent --since='30 days ago' "$_ls_s" 2>/dev/null) || _ls_l=""
  if [ -z "$_ls_l" ]; then
    note "merged-PR share: unavailable: no first-parent commit in the last 30 days at local $BASE"
    return 0
  fi
  printf '%s\n' "$_ls_l" | while IFS= read -r _ls_c; do
    git diff-tree -r --raw --no-renames --no-commit-id --root -z -m "$_ls_c" 2>/dev/null | tr '\0' '\001' | br_norm | battery_rule
  done | LC_ALL=C awk -v ref="$BASE" -v sha="$(printf '%s' "$_ls_s" | cut -c1-12)" "$LSPROG"
}
log_report() {
  case $BASE in
    -*|*..*) die2 "--base may not start with a dash or contain '..': $BASE" ;;
  esac
  base_ok "$BASE" || die2 "--base outside the closed charset [A-Za-z0-9._/-]+: $BASE"
  note "prepush run log: a measurement cache, declared by the lane, never evidence (per-user and forgeable; a record proves nothing ran). This report executes nothing and makes no network call."
  lr_runs
  lr_poolk
  lr_share
  return 0
}

# ------------------------------------------------------------------- the scrubbed, bounded execution
# unset_pfx <PREFIX> — unset every EXPORTED name under it. A blanket, not a list: a list of names
# fails open on the first name nobody thought of (§3.4, security C16). DISCLOSURE (M-3): a name
# delivered as a TEMPORARY PREFIX on the call, not through the process environment, is absent from `env` and would survive this — immune as called (every scrubbed name is inherited), stated anyway.
unset_pfx() {
  for _v in $(env | LC_ALL=C awk -v p="$1" -F= 'index($1,p)==1 && $1 ~ /^[A-Za-z_][A-Za-z0-9_]*$/ {print $1}')
  do unset "$_v" 2>/dev/null || :; done
}
# SWAS-428 (design docs/architecture/2026-10-28-prepush-orphan-428-design.md): an arm runs in a PROCESS GROUP OF ITS OWN, and the ceiling kills the group.
# arm_perl_ok — the group wrapper is /usr/bin/perl (absolute path, a fixed `-e` program, no module, the PERL* library names scrubbed).
arm_perl_ok() { [ -x "$ARM_PERL" ]; }
# arm_nap — a short pause (fractional where sleep allows it).
arm_nap() { sleep 0.2 2>/dev/null || sleep 1; }
# arm_note_w <line> — the outcome of a kill, to the file the caller named in ARM_NOTE (a file: run_timed runs inside a subshell, a variable would not get out).
arm_note_w() { printf '%s\n' "$1" > "${ARM_NOTE:-/dev/null}"; }
# arm_pgid_ok <pgid> — the ONE gate before any group signal: refuses empty, not all digits, <= 1 (`kill -- -1` reaches every process the user owns) and the lane's OWN group.
arm_pgid_ok() {
  _ap=${1-}; _ap_why=""
  case $_ap in ''|*[!0-9]*) _ap_why="not a number" ;; esac
  case $_ap in 0?*) _ap_why="leading zero" ;; esac   # `017570` passes a digits test and a string compare, then names the lane's own group
  [ -n "$_ap_why" ] || [ "$_ap" -gt 1 ] || _ap_why="at most 1"
  [ -n "$LANE_PGID" ] || LANE_PGID=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ') || LANE_PGID=""
  [ -n "$_ap_why" ] || [ -n "$LANE_PGID" ] || _ap_why="the lane's own pgid is unreadable"
  [ -n "$_ap_why" ] || [ "$_ap" != "$LANE_PGID" ] || _ap_why="the lane's own group"
  [ -n "$LANE_PPGID" ] || LANE_PPGID=$(ps -o pgid= -p "$PPID" 2>/dev/null | tr -d ' ') || LANE_PPGID=""
  [ -n "$_ap_why" ] || [ -z "$LANE_PPGID" ] || [ "$_ap" != "$LANE_PPGID" ] || _ap_why="the lane's parent group"
  [ -n "$_ap_why" ] || return 0
  arm_note_w "REFUSED $(hl_clean "${_ap:--}") $(hl_clean "$_ap_why")"
  return 1
}
# arm_read_pgid <file> — prints the pgid in a file that holds exactly ONE line of digits; rc 1 (and nothing) otherwise.
arm_read_pgid() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  [ "$(grep -c '' < "$1")" = 1 ] || return 1
  _arp=$(sed -n 1p "$1")
  case $_arp in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$_arp"
}
# arm_ps <phase> — the process table, `pid ppid pgid` per line (POSIX -o fields only). The phase names WHICH reading it is, so the selftest can override one.
arm_ps() { ps -A -o pid= -o ppid= -o pgid= 2>/dev/null; }
# arm_desc <leader> — stdin is a table; prints `pid pgid` for every descendant of the leader (by ppid, transitively), the leader excluded.
arm_desc() {
  LC_ALL=C awk -v r="$1" '{ p[$1] = $2; g[$1] = $3 }
    END { m[r] = 1
          do { ch = 0; for (x in p) if (!(x in m) && (p[x] in m)) { m[x] = 1; ch = 1 } } while (ch)
          for (x in m) if (x != r && x + 0 > 1) print x, g[x] }'   # DESCGATE: no pid at most 1 ever enters a kill or confirm set
}
# arm_id_ok <id> — rc 0 only for a plain decimal pid or pgid above 1. The gate in front of every signal and every group test: an empty, signed, zero or one id can mean "every process the user owns" (`kill -- -1`) or init.
arm_id_ok() {
  case ${1-} in ''|*[!0-9]*) return 1 ;; esac
  [ "$1" -gt 1 ]
}
# arm_killset <pgid> <first-snapshot> <second-table> — the pids OUTSIDE the group that are still in the arm's lineage: descended from a first-snapshot
# pid (or the leader), or re-parented to pid 1 with the SAME pgid as in the first snapshot. A pid that died and was reused fails all three.
arm_killset() {
  printf '%s\n' "$3" | S1=$2 LC_ALL=C awk -v g="$1" '
    BEGIN { n = split(ENVIRON["S1"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, " "); if (f[1] != "") { in1[f[1]] = 1; pg1[f[1]] = f[2] } } }
    function lin(x) { return (p[x] in in1) || p[x] == g || (p[x] == 1 && (x in in1) && q[x] == pg1[x]) }
    { p[$1] = $2; q[$1] = $3 }
    END { for (x in p) if (x + 0 > 1 && q[x] != g && lin(x)) print x }'   # KSETGATE: a reparented zombie or a hostile table row for pid 1 (or 0) never enters the kill set
}
# arm_survivors <pgid> [pid…] — what of the group and the listed pids is still alive (one per line). The confirm calls THIS, and the selftest overrides it.
arm_survivors() {
  _as_g=$1; shift
  if arm_id_ok "$_as_g" && kill -s 0 -- "-$_as_g" 2>/dev/null; then   # SURVGATE
    _as_m=$(arm_ps members | LC_ALL=C awk -v g="$_as_g" '$3 == g { print $1 }')
    if [ -n "$_as_m" ]; then printf '%s\n' "$_as_m"; else printf '%s\n' "-$_as_g"; fi
  fi
  for _as_p in "$@"; do
    arm_id_ok "$_as_p" || continue   # SURVPGATE
    if kill -s 0 "$_as_p" 2>/dev/null; then printf '%s\n' "$_as_p"; fi
  done
  return 0
}
# arm_sig <signal> <pgid> / arm_sigp <signal> <pid> — the two signal acts (arm_kill calls them after arm_pgid_ok).
# Both refuse an id that is not a plain number above 1 (arm_id_ok): `kill -- -1` reaches every process the user owns, and pid 1 is init.
arm_sig() { arm_id_ok "$2" || return 0; kill -s "$1" -- "-$2" 2>/dev/null || :; }   # ARMSIGGATE
arm_sigp() { arm_id_ok "$2" || return 0; kill -s "$1" "$2" 2>/dev/null || :; }   # ARMSIGPGATE
# arm_wait_gone <seconds> <pgid> [pid…] — rc 0 as soon as nothing is left, rc 1 when the deadline passes first.
arm_wait_gone() {
  _aw_dl=$(( $(date +%s) + $1 )); shift
  while :; do
    arm_nap
    [ -n "$(arm_survivors "$@")" ] || return 0
    [ "$(date +%s)" -lt "$_aw_dl" ] || return 1
  done
}
# arm_kill <pgid> — the whole kill, for the ceiling, the post-exit leftovers and the INT/TERM trap: refuse a dangerous pgid; snapshot the descendants
# (they may have made groups of their own); TERM then CONT the group and those pids (CONT wakes a member stopped on /dev/tty); wait up to ARM_GRACE_S;
# re-snapshot and KILL the group plus the pids still in the lineage; confirm. rc 0 gone and confirmed · rc 1 refused or NOT confirmed.
# A second word `leader` (ceiling and trap only, where the leader is unreaped so its pid cannot be reused) also signals and confirms the LEADER by pid:
# an arm leader that moved itself into another group (setpgrp) is in no group of ours, and the group acts alone would call it gone.
# The outcome goes to $ARM_NOTE: `OK pgid ngroup nescaped kill-fired` · `NOTCONF pgid ngroup nescaped kill-fired pid…` · `REFUSED pgid why`.
arm_kill() {
  _ak_g=${1-}; _ak_ld=""
  arm_pgid_ok "$_ak_g" || return 1
  [ "${2-}" != leader ] || _ak_ld=$_ak_g
  _ak_t=$(arm_ps first)
  _ak_s1=$(printf '%s\n' "$_ak_t" | arm_desc "$_ak_g")
  _ak_ng=$(printf '%s\n' "$_ak_t" | LC_ALL=C awk -v g="$_ak_g" '$3 == g { n++ } END { print n + 0 }')
  _ak_pl=$(printf '%s\n' "$_ak_s1" | LC_ALL=C awk -v g="$_ak_g" 'NF && $2 != g { print $1 }')
  _ak_ne=$(printf '%s\n' "$_ak_pl" | LC_ALL=C awk 'NF { n++ } END { print n + 0 }')
  arm_sig TERM "$_ak_g"; for _ak_p in $_ak_pl $_ak_ld; do arm_sigp TERM "$_ak_p"; done
  arm_sig CONT "$_ak_g"; for _ak_p in $_ak_pl $_ak_ld; do arm_sigp CONT "$_ak_p"; done
  _ak_set=""; _ak_kf=0
  if ! arm_wait_gone "$ARM_GRACE_S" "$_ak_g" $_ak_pl $_ak_ld; then
    _ak_kf=1
    _ak_set=$(arm_killset "$_ak_g" "$_ak_s1" "$(arm_ps second)")
    arm_sig KILL "$_ak_g"
    for _ak_p in $_ak_set $_ak_ld; do arm_sigp KILL "$_ak_p"; done
    arm_wait_gone "$ARM_CONFIRM_S" "$_ak_g" $_ak_set $_ak_ld || :
  fi
  _ak_left=$(arm_survivors "$_ak_g" $_ak_set $_ak_ld | tr '\n' ' ' | sed 's/ *$//')
  if [ -z "$_ak_left" ]; then arm_note_w "OK $_ak_g $_ak_ng $_ak_ne $_ak_kf"; return 0; fi
  arm_note_w "NOTCONF $_ak_g $_ak_ng $_ak_ne $_ak_kf $_ak_left"
  return 1
}
# arm_group_alive <pgid> — a group with live members, after the leader has been reaped and no ceiling kill ran.
arm_group_alive() { [ ! -e "${U_CTL:-$WORK/ctl}/wd.fired" ] && kill -s 0 -- "-$1" 2>/dev/null; }
# arm_note_apply <ceiling|left> <label> — print and apply the note file run_timed wrote: a NOTE line, UNV on a refusal or an unconfirmed kill,
# and (ceiling) the text report_inv appends to the FAIL line in ARM_CEIL_TXT.
arm_note_apply() {
  _an_f=${U_CTL:-$WORK/ctl}/kill.note; [ "$1" != left ] || _an_f=${U_CTL:-$WORK/ctl}/left.note
  _an_lb=$2
  if [ -L "$_an_f" ]; then   # a state file that is a symlink is never read
    note "NOTE: $_an_lb: a kill-state file is a symlink and was not read; the arm's tree is NOT contained"
    unv "$_an_lb: kill-state file is a symlink"; return 0
  fi
  [ -s "$_an_f" ] || return 0
  _an_l=$(sed -n 1p "$_an_f"); _an_s=${_an_l%% *}; _an_r=${_an_l#"$_an_s"}; _an_r=${_an_r# }
  case $_an_s in
    NOGROUP) ARM_CEIL_TXT="tree NOT contained (no $ARM_PERL: direct child only)"; return 0 ;;
    REFUSED)
      _an_v=${_an_r%% *}; _an_w=$(printf '%s' "${_an_r#* }" | tr _ ' ')
      note "NOTE: arm pgid $_an_v refused ($_an_w); the arm's tree is NOT contained"
      ARM_CEIL_TXT="arm pgid $_an_v refused ($_an_w); tree NOT contained"
      unv "$_an_lb: arm pgid refused ($_an_w); its tree is NOT contained"; return 0 ;;
  esac
  set -f; set -- $_an_r; set +f
  _an_g=${1-}; _an_ng=${2-0}; _an_ne=${3-0}; _an_kf=${4-0}; if [ "$#" -ge 4 ]; then shift 4; else shift "$#"; fi
  _apl=$(printf '%s' "$*" | sed 's/ /, /g')
  _an_kt="TERM+CONT"; [ "$_an_kf" != 1 ] || _an_kt="TERM+CONT, KILL after $ARM_GRACE_S s"   # says KILL only if the KILL really fired
  case "$_an_s:$_an_f" in
    OK:*/kill.note) ARM_CEIL_TXT="process group $_an_g + $_an_ne escaped descendant(s): $_an_kt, confirmed gone" ;;
    NOTCONF:*/kill.note)
      ARM_CEIL_TXT="process group $_an_g + $_an_ne escaped descendant(s): $_an_kt, NOT confirmed gone: pid $_apl still alive"
      unv "$_an_lb: ceiling kill NOT confirmed gone: pid $_apl" ;;
    OK:*) note "NOTE: $_an_lb left $((_an_ng + _an_ne)) process(es) in its group after exit; killed (confirmed gone)" ;;
    NOTCONF:*)
      note "NOTE: $_an_lb left $((_an_ng + _an_ne)) process(es) in its group after exit; killed, NOT confirmed gone: pid $_apl"
      unv "$_an_lb: leftover kill NOT confirmed gone: pid $_apl" ;;
  esac
  return 0
}
# arm_trap_kill — the INT/TERM trap's half: kill the live arm's group (the pgid file run_timed wrote, read through the same gate), then the
# scrubbed_run subshell. Without perl the arms have no group of their own, so only the subshell is stopped, and it says so.
arm_trap_kill() {
  [ -n "$WORK" ] || return 0
  if [ -f "$WORK/ctl/arm.pgid" ]; then
    _at_g=$(arm_read_pgid "$WORK/ctl/arm.pgid") || _at_g=""
    # a pgid read from a FILE is signalled only if that pid is proven, in the current table, to be a descendant of this lane
    if arm_descends "$_at_g"; then ARM_NOTE=$WORK/ctl/trap.note arm_kill "$_at_g" leader || :
    else printf 'REFUSED %s not_a_proven_descendant\n' "$(hl_clean "${_at_g:--}")" > "$WORK/ctl/trap.note"; fi
    rm -f "$WORK/ctl/arm.pgid"   # only AFTER the kill: a re-entered trap must still find it
    [ ! -s "$WORK/ctl/trap.note" ] || printf '# interrupted: arm kill: %s\n' "$(sed -n 1p "$WORK/ctl/trap.note")" >&2
  elif [ -n "$SR_PID" ] && ! arm_perl_ok; then
    printf '# interrupted: no %s, so the running arm is NOT process-grouped and is not killed\n' "$ARM_PERL" >&2
  fi
  arm_pid_term "$(arm_read_pgid "$WORK/ctl/wd.pid" 2>/dev/null)"   # the watchdog, by the pid run_timed recorded
  arm_pid_term "$SR_PID"
  pool_trap_kill   # PLTRAP
  return 0
}
# arm_descends <pid> — rc 0 iff the pid is a descendant of the lane ($$) in the CURRENT process table (ppid chain, bounded).
arm_descends() {
  case ${1-} in ''|*[!0-9]*) return 1 ;; esac
  arm_ps desc | LC_ALL=C awk -v t="$1" -v r="$$" '{ p[$1] = $2 } END { x = t; n = 0; while ((x in p) && n++ < 4096) { if (p[x] == r) exit 0; x = p[x] } exit 1 }'
}
# arm_pid_term <pid> — TERM a pid that is all digits and > 1; anything else signals nothing.
arm_pid_term() { case ${1-} in ''|*[!0-9]*) return 0 ;; esac; [ "$1" -gt 1 ] || return 0; kill -s TERM "$1" 2>/dev/null || :; }
# arm_wd_n <ctl dir> <passes> — SWAS-1491: the watchdog's pass count, one number, rewritten in <ctl>/wd.n for the pool's progress line. A link there is never written through (an arm can reach the ctl dir by TMPDIR/.., as with rss.peak).
arm_wd_n() {
  [ ! -L "$1/wd.n" ] || return 0   # PLWDNL
  # a temp file in the same 0700 dir, then a rename: the check above and the write are not two steps an arm can slip a link between (the rename replaces a link, it never writes through one)
  _wn_t=$(mktemp "$1/wd.n.XXXXXX" 2>/dev/null) || return 0
  { printf '%s\n' "$2" > "$_wn_t" && mv -f "$_wn_t" "$1/wd.n"; } 2>/dev/null || :
  return 0
}
# run_timed <ceiling> <argv…> — runs the argv as an ARM in its own process group (perl setpgrp, then exec) under a watchdog. Two background jobs
# live here, and the header's "the only `&`" claim names them (reviewer M-1): the arm, and the watchdog. The `wait` keeps execution strictly serial.
# On expiry the watchdog writes $WORK/ctl/wd.fired and runs arm_kill (TERM+CONT, grace, re-snapshot, KILL, confirm); the parent then WAITS for it
# (a parent that cut the grace short would never let the KILL fire). After a NORMAL exit a group that still has members is killed the same way.
# No perl: today's direct-child watchdog (TERM, 5 s, KILL), the group acts disabled, and the FAIL line says "tree NOT contained".
run_timed() {
  _tc=$1; shift
  _rtc=${U_CTL:-$WORK/ctl}   # PLCTL
  rm -f "$_rtc/wd.fired" "$_rtc/kill.note" "$_rtc/left.note" "$_rtc/arm.pgid" "$_rtc/wd.pid"
  rm -f "$_rtc/rss.peak"
  _grp=0; ! arm_perl_ok || _grp=1; _lpid=$$
  # The program resets INT and QUIT (a background job starts with them IGNORED, and exec keeps that), then makes the group and execs the argv.
  if [ "$_grp" -eq 1 ]; then
    "$ARM_PERL" -e '$SIG{INT}=$SIG{QUIT}="DEFAULT"; setpgrp(0,0) or exit 125; exec {$ARGV[0]} @ARGV or exit 126' -- "$@" & _pid=$!
    printf '%s\n' "$_pid" > "$_rtc/arm.pgid"
  else "$@" & _pid=$!; fi
  ( _i=0
    while [ "$_i" -lt "$_tc" ]; do
      sleep 1; kill -0 "$_pid" 2>/dev/null || exit 0
      kill -0 "$_lpid" 2>/dev/null || { arm_orphaned "$_grp" "$_pid"; exit 0; }
      # SWAS-568: the ceiling counts loop passes, not wall time, so each sample (one ps) stretches every ceiling by about 1-5% [E]; the loop is not changed for it.
      [ "$_grp" -ne 1 ] || rl_rss_tick "$_pid"   # RLRSS
      _i=$((_i+1))
      [ $((_i % ARM_WDN_EVERY)) -ne 0 ] || arm_wd_n "$_rtc" "$_i"   # PLWDN
    done
    : > "$_rtc/wd.fired"
    if [ "$_grp" -eq 1 ]; then ARM_NOTE=$_rtc/kill.note arm_kill "$_pid" leader || :
    else printf 'NOGROUP\n' > "$_rtc/kill.note"; kill -TERM "$_pid" 2>/dev/null || :; sleep 5; kill -KILL "$_pid" 2>/dev/null || :; fi ) & _wd=$!
  printf '%s\n' "$_wd" > "$_rtc/wd.pid"
  _rc=0; wait "$_pid" || _rc=$?
  if [ -e "$_rtc/wd.fired" ]; then wait "$_wd" || :
  else kill -TERM "$_wd" 2>/dev/null || :; wait "$_wd" 2>/dev/null || :; fi   # reaped here: bash would otherwise print "Terminated" into the arm's output
  if [ "$_grp" -eq 1 ] && arm_group_alive "$_pid"; then ARM_NOTE=$_rtc/left.note arm_kill "$_pid" || :; fi
  rm -f "$_rtc/arm.pgid" "$_rtc/wd.pid"
  return "$_rc"
}
# arm_orphaned <grouped 0|1> <arm pid> — the lane died (SIGKILL cannot be trapped) while the arm ran: the watchdog, still alive, kills the arm.
arm_orphaned() {
  if [ "$1" -eq 1 ]; then ARM_NOTE=${U_CTL:-$WORK/ctl}/kill.note arm_kill "$2" leader || :; else kill -TERM "$2" 2>/dev/null || :; fi
}
# qtok <token> — the executed-argv log is an EVIDENCE artifact, so it must stay unambiguous even if
# the grammar's charset ever widens (reviewer M-6): a token outside the closed charset is printed in
# single quotes (an embedded `'` as `'\''`), so a token containing a space, a tab or a newline can
# never read as two tokens. With unq() in place (security M2) no derived token reaches the else arm —
# a quoted token DID before that fix, carrying its quote characters into both the log and the argv.
qtok() { case $1 in *[!A-Za-z0-9._/=-]*|'') printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
                    *) printf '%s' "$1" ;; esac; }
# run_inv <ceiling> <argv…> — the argv logged one QUOTED token per line-entry, then executed scrubbed
# subshell with the shim first on PATH and stdin closed. Sets RUN_RC / RUN_S; output in $WORK/out.
run_inv() {
  _cl=$1; shift
  inv_log "$@"
  _t0=$(date +%s); RUN_RC=0; ARM_CEIL_TXT=""
  if [ "$RUN_SPLIT" -eq 1 ]; then   # SWAS-163: a board-bound twin keeps stderr apart (hooks/pre-push's discriminant reads stderr alone)
    run_bg "$_cl" "$@" > "${U_OUT:-$WORK/out}" 2> "$WORK/err" < /dev/null || RUN_RC=$?
    cat "$WORK/err" >> "${U_OUT:-$WORK/out}"   # CRSPLIT
  else run_bg "$_cl" "$@" > "${U_OUT:-$WORK/out}" 2>&1 < /dev/null || RUN_RC=$?; fi
  RUN_S=$(( $(date +%s) - _t0 ))
  inv_finish
}
# inv_log <argv...> — sets _al (the argv, one quoted token each) and appends it to the executed-argv log (SWAS-868: split out of run_inv, the pool logs at dispatch).
inv_log() {
  _al=""; for _t in "$@"; do _al="$_al $(qtok "$_t")"; done
  printf '%s\n' "${_al# }" >> "$ARGVLOG"
}
# inv_finish — what follows a run: the sampled RSS and the kill notes (the pool calls it at the unit's reap, with _al, RUN_RC and RUN_S set).
inv_finish() {
  rl_rss_read   # SWAS-568: the sampled peak RSS of this unit's arm group, for the run log
  arm_note_apply ceiling "${_al# }"; arm_note_apply left "${_al# }"
}
# run_bg — scrubbed_run as the lane's one background job, and a `wait` on it (SWAS-428, design item B1): a shell runs a trap only BETWEEN foreground
# commands, but a trapped signal interrupts `wait` at once, so a TERM to the lane reaches cleanup (and the arm's group) while the arm is still running.
run_bg() {
  scrubbed_run "$@" & SR_PID=$!
  _rb=0; wait "$SR_PID" || _rb=$?
  FK_P0=$SR_PID; FK_OV=0   # FKCALL
  SR_PID=""
  # shellcheck disable=SC2016  # the single-quoted $$ is for the probe's own shell to expand
  { FK_P1=$(exec /bin/sh -c 'printf %s "$$"') || FK_P1=; } 2>/dev/null   # FKP1 # FKCALL
  return "$_rb"
}
# scrubbed_run <ceiling> <argv…> — the scrubbed subshell run_inv executes (the body, factored out so the split-stderr path shares it).
scrubbed_run() {
  _cl=$1; shift
  (
    _kgl=${KIT_GUARD_LOG-}; _hb=$RUN_HB
    unset_pfx GH_; unset_pfx GIT_; unset_pfx KIT_; unset_pfx BOARD_CLAIM_; unset_pfx PREPUSH_
    unset_pfx JIRA_   # SWAS-186: the tracker-contract twin's legacy credential pair (JIRA_EMAIL/JIRA_TOKEN); nothing else needs a JIRA_ name
    unset_pfx CLAUDE_   # SWAS-1415: the agent harness's CLAUDE_* (CLAUDE_PROJECT_DIR places the guard's launch); CI exports none
    # SWAS-1416 (errata E1): every session/credential prefix of the harnesses on SWAS-1411's command list (the `# harness-row:` markers in
    # .claude/hooks/guard-core.sh, beside its T22 list). One marker per harness below; PL-HARNESS-ROWS (selftest) reads this set, the guard's set,
    # and the PREFIXES line below. A new harness adapter updates BOTH lists, plus selftest-hermetic.sh face (a) and agent-autonomy.sh's top loop.
    # A prefix list, not an allowlist: a keep-only environment is SWAS-1418.
    # harness-row: claude   (CLAUDE_ above, ANTHROPIC_)
    # harness-row: codex   (OPENAI_, CODEX_)
    # harness-row: gemini   (GEMINI_, GOOGLE_GENAI_, and the one exact name GOOGLE_API_KEY)
    # harness-row: cursor-agent   (CURSOR_)
    # harness-row: copilot   (adds no prefix: its token is GH_* (stripped above) or GITHUB_TOKEN (left for CI))
    # harness-row: aider   (AIDER_)
    # harness-row: opencode   (OPENCODE_)
    # harness-row: goose   (GOOSE_)
    # harness-row: amp   (AMP_)
    # SCRUB-PREFIXES: CLAUDE_ ANTHROPIC_ OPENAI_ CODEX_ GEMINI_ GOOGLE_GENAI_ CURSOR_ AIDER_ OPENCODE_ GOOSE_ AMP_
    unset_pfx ANTHROPIC_; unset_pfx OPENAI_; unset_pfx CODEX_; unset_pfx GEMINI_; unset_pfx GOOGLE_GENAI_   # SCRUBPFX1
    unset_pfx CURSOR_; unset_pfx AIDER_; unset_pfx OPENCODE_; unset_pfx GOOSE_; unset_pfx AMP_   # SCRUBPFX2
    unset GOOGLE_API_KEY 2>/dev/null || :   # SCRUBEXACT: one exact name, not a prefix (unset_pfx would also take GOOGLE_API_KEY_*)
    unset SSH_AUTH_SOCK SSH_ASKPASS BASH_ENV ENV CDPATH NODE_OPTIONS PYTHONPATH PERL5OPT PERL5LIB PERLLIB PERL_USE_UNSAFE_INC RUBYOPT \
          HERMETIC_BASE IFS 2>/dev/null || :
    HOME=${UNIT_DIR:-$WORK}/empty; GH_CONFIG_DIR=${UNIT_DIR:-$WORK}/gh; TMPDIR=${UNIT_DIR:-$WORK}/tmp; LC_ALL=C   # SWAS-428: an arm's TMPDIR is not the work root itself; `$TMPDIR/..` still reaches `$WORK/ctl`, so nothing there is trusted alone (see STCEIL). SWAS-868: a pooled unit's dirs are its own
    GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_SYSTEM=/dev/null; GIT_OPTIONAL_LOCKS=0   # PL4: after unset_pfx GIT_, so it survives it; an optional index refresh never writes under a co-runner
    [ -z "$SHIMDIR" ] || PATH=$SHIMDIR:$PATH
    export HOME GH_CONFIG_DIR TMPDIR LC_ALL GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_OPTIONAL_LOCKS PATH
    [ -z "$_kgl" ] || { KIT_GUARD_LOG=$_kgl; export KIT_GUARD_LOG; }
    [ -z "$_hb" ] || { HERMETIC_BASE=$_hb; export HERMETIC_BASE; }
    run_timed "$_cl" "$@"
  ) 9>&-   # SWAS-278b: the heavy-arm lock's descriptor is closed for every child, so a child that outlives the lane cannot hold the lock
}
# crash_sig_of <rc> - SWAS-600: rc above 128 is a signal death. Prints the signal NAME and returns 0 when it is a crash (SEGV BUS ILL ABRT FPE SYS TRAP); returns 1 for any other status, for TERM INT HUP KILL, and when kill -l cannot name it. Names, never numbers: BUS is 10 on macOS and 7 on Linux.
crash_sig_of() {
  case ${1-} in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$1" -gt 128 ] || return 1
  _cs_n=$(kill -l $(($1 - 128)) 2>/dev/null) || return 1
  _cs_n=${_cs_n#SIG}
  case $_cs_n in
    SEGV|BUS|ILL|ABRT|FPE|SYS|TRAP) printf '%s\n' "$_cs_n"; return 0 ;;
  esac
  return 1
}
# crash_line_in <file> - SWAS-600: does a captured output hold a shell's crash line? WHOLE-LINE match under LC_ALL=C grep -E, two forms (dash: the bare line; bash 3.2: <file>: line N: <pid> <text>[ <cmd>]). Prose, a table row and a quoted source line do not match. rc 0 found (CRASH_LINE, CRASH_TXT set), 1 none, 2 the scan could not run (a grep rc other than 0 or 1, a signal, or a hit file that cannot be written) - never clean. CEILING, stated: the bash-form prefix is a bare token, so a crash line whose script path contains whitespace does not match; the exit-status evidence still covers a top-level crash.
crash_line_in() {
  CRASH_LINE=""; CRASH_TXT=""
  _cl_x1="'"   # CRX1
  _cl_x2='"'   # CRX2
  _cl_x3='|'   # CRX3
  _cl_s='(Segmentation fault|Bus error|Illegal instruction|Abort trap|Aborted|Floating point exception|Bad system call|Trace/BPT trap|Trace/breakpoint trap)'   # CRSET
  _cl_pre='[^[:space:]'$_cl_x1$_cl_x2'`'$_cl_x3']+'   # CRPRE
  _cl_d='^[[:space:]]*'$_cl_s'(: [0-9]+)?( \(core dumped\))?[[:space:]]*$'
  _cl_b='^'$_cl_pre': line [0-9]+: +[0-9]+ '$_cl_s'(: [0-9]+)?( +\(core dumped\))?( .*)?$'   # CRBASH
  # a failed redirect must never read as "no hit" (bash 3.2 gives rc 1 for it)
  ( : > "${U_CRASH:-$WORK/crash.hit}" ) 2>/dev/null || return 2   # CRHIT
  _cl_r=0
  LC_ALL=C grep -E -e "$_cl_d" -e "$_cl_b" "$1" > "${U_CRASH:-$WORK/crash.hit}" 2>/dev/null || _cl_r=$?   # CRLINE
  case $_cl_r in
    0) ;;
    1) return 1 ;;
    *) return 2 ;;   # CRFAIL
  esac
  CRASH_LINE=$(sed -n 1p "${U_CRASH:-$WORK/crash.hit}") || return 2
  for _cl_n in 'Segmentation fault' 'Bus error' 'Illegal instruction' 'Abort trap' 'Aborted' 'Floating point exception' 'Bad system call' 'Trace/BPT trap' 'Trace/breakpoint trap'; do
    case $CRASH_LINE in
      *"$_cl_n"*) CRASH_TXT=$_cl_n; break ;;
    esac
  done
  return 0
}
# crash_ev_run - SWAS-600: did the run just made (RUN_RC, $WORK/out) crash? rc 0: yes, CRASH_EV names the evidence (the rc form wins when both show); rc 1: no; rc 2: the output scan could not run.
crash_ev_run() {
  CRASH_EV=""; CRASH_BYLINE=0
  if _ce_s=$(crash_sig_of "$RUN_RC"); then CRASH_EV="$_ce_s, rc $RUN_RC"; return 0; fi   # CRRC
  _ce_r=0; crash_line_in "${U_OUT:-$WORK/out}" || _ce_r=$?   # CRLINE2
  case $_ce_r in
    0) CRASH_EV="$CRASH_TXT line"; CRASH_BYLINE=1; return 0 ;;
    1) return 1 ;;
  esac
  return 2
}
# ---- SWAS-1141: the crash re-run. A site decides its run with its own code; when the evidence is a crash (S1: ri_decide read RI_KIND=crash, scan failures excluded; S2, core-selftest only: the harness's own two-space face-crash line on a
# FAIL) and the unit is eligible (crt_eligible), the site runs the SAME argv once more, decides it again and records ONCE (the first run's row is never printed, its CRASH never counted). Only a clean re-run reads OK. The pair writes no cache
# or time row (CRT_ON, tags CRTNR1..CRTNR6). The first run's block is printed before the re-run, from its own file. Everything here is serial: the pool defers the unit to its tail (crt_pool, crt_tail_*).
crt_reset() { CRT_ON=0; CRT_CX=""; _crt_rr=0; RI_OKV=OK; return 0; }
# crt_norm <name> - the script's own name: the group, the directory and .sh stripped (the never-list is matched against it)
crt_norm() { _cn_x=${1%%@*}; _cn_x=${_cn_x##*/}; printf '%s' "${_cn_x%.sh}"; }
# crt_eligible <bucket> <name> - 0 when the first run (decided: RI_C, its output file) may be re-run: the bucket is listed, macOS, the kit's own tree, the script is not on the never-list, no SKIP line, the crash scan ran, this name has not been
# re-run, and fewer than CRT_MAX re-runs have fired. The cap note is printed here. The key is <bucket>:<name>, kept in CRT_SEEN (never RL_SEEN: the bound holds with the run log off).
crt_eligible() {
  case " $CRT_BUCKETS " in
    *" $1 "*) ;;
    *) return 1 ;;
  esac
  [ "$CRT_OS" = Darwin ] || return 1   # CRTOS
  ! off_kit || return 1   # CRTKIT
  _crt_nm=$(crt_norm "$2")   # CRTNORM
  case " $CRT_NEVER " in
    *" $_crt_nm "*) return 1 ;;
  esac
  ! grep -q '^SKIP' "${U_OUT:-$WORK/out}" 2>/dev/null || return 1   # CRTSKIP
  [ "$RI_C" -ne 2 ] || return 1   # CRTSCANF
  _crt_key=$1:$2
  _crt_s=${CRT_SEEN#*"$NL$_crt_key$NL"}; [ "$_crt_s" = "$CRT_SEEN" ] || return 1   # CRTONCE
  if [ "$CRT_N" -ge "$CRT_MAX" ]; then note "crash re-run limit reached ($CRT_MAX per run): $2 not re-run"; return 1; fi
  return 0
}
crt_s2pat() {   # the two face-crash line patterns, shared by crt_s2 (the test) and crt_s2ev (the evidence)
  _crt_sp='  '   # CRTS2A
  _crt_t='(Segmentation fault|Bus error|Illegal instruction|Abort trap|Aborted|Floating point exception|Bad system call|Trace/BPT trap|Trace/breakpoint trap)'
  _crt_p1="^${_crt_sp}UNVERIFIED \\(.* crashed: (SEGV|BUS|ILL|ABRT|FPE|SYS|TRAP), rc [0-9]+\\)\$"
  _crt_p2="^${_crt_sp}UNVERIFIED \\(.* crashed: $_crt_t line\\)\$"
  return 0
}
# crt_s2 - sets _crt_s2 to 1 when the output holds the selftest harness's own face-crash line (hf_crashed, selftest-hermetic.sh): a WHOLE line of one of its two forms, with exactly two leading spaces (a target's own echo is indented further).
# It is evidence for a re-run on a FAIL, never a verdict by itself, and a re-run whose block holds it is never clean. _crt_s2rc is grep's own rc (0 line found, 1 none, 2 the scan could not run): the first run's evidence side reads
# only 0 as a line (rc 2 reads as no S2 line); the re-run's clean test needs rc 1, so a scan that could not run is never clean (SWAS-600).
crt_s2() {
  _crt_s2=0; _crt_s2rc=1
  crt_s2pat
  _crt_s2rc=0; LC_ALL=C grep -E -q -e "$_crt_p1" -e "$_crt_p2" "${U_OUT:-$WORK/out}" 2>/dev/null || _crt_s2rc=$?   # CRTS2
  [ "$_crt_s2rc" -ne 0 ] || _crt_s2=1
  return 0
}
# crt_resv <bucket> <name> - take the re-run: count it, key it, keep the evidence and the first run's seconds (the pool takes it at the reap, the serial sites through crt_go)
crt_resv() {
  CRT_N=$((CRT_N + 1))
  CRT_SEEN="$CRT_SEEN$NL$_crt_key$NL"   # CRTKEY
  CRT_S0=$RUN_S; CRT_EV=${CRASH_EV:-}
  if [ "$RI_KIND" != crash ] || [ -z "$CRT_EV" ]; then CRT_EV=$(crt_s2ev); fi
  return 0
}
# crt_s2ev - the matched S2 line of the output, reduced to the lane's closed charset ("face (b) crashed: SEGV, rc 139"): the evidence a target's face-crash line gives when ri_decide named none; "a face-crash line" if nothing can be read
crt_s2ev() {
  crt_s2pat
  _cse=$(LC_ALL=C grep -E -m1 -e "$_crt_p1" -e "$_crt_p2" "${U_OUT:-$WORK/out}" 2>/dev/null | LC_ALL=C sed -n -e 's/^  UNVERIFIED (\(.* crashed: .*\))$/\1/p' | LC_ALL=C tr -cd 'A-Za-z0-9 ():,._/-' | LC_ALL=C cut -c1-80) || _cse=""
  printf '%s' "${_cse:-a face-crash line}"
  return 0
}
# crt_show <bucket> <name> <first run's output file> - the note, the first run's whole block (before the re-run can overwrite it), and the first run's own u= entry (its secs, RSS and fk window are the last the first run has)
crt_show() {
  note "CRASH RE-RUN: $2 crashed ($CRT_EV); its whole output follows, then it runs once more, alone"
  LC_ALL=C sed 's/^/        | /' "$3" 2>/dev/null || cat "$3" || :   # CRTFIRST
  rl_u "$1" "$2" CRT run
  return 0
}
crt_go() { crt_resv "$1" "$2" || :; CRT_ON=1; crt_show "$1" "$2" "${U_OUT:-$WORK/out}" || :; return 0; }
# crt_try <bucket> <name> - 0 when the site read crash evidence (_crt_sg) and the unit is eligible: the re-run is taken and the first run printed; the site then runs the same argv once more
crt_try() {
  [ "$_crt_sg" -eq 1 ] || return 1
  crt_eligible "$1" "$2" || return 1
  crt_go "$1" "$2" || :
  return 0
}
# crt_end <bucket> <name> - the re-run is decided (RI_KIND) and _crt_cl says whether it is clean: only a clean re-run reads OK (RI_OKV CRR); one that read ok without being clean reads FAIL; the clause, the counters and the verdict lists follow
crt_end() {
  if [ "$_crt_cl" -eq 1 ]; then
    RI_KIND=ok; RI_OKV=CRR; CRR_N=$((CRR_N + 1)); CRR_LIST="${CRR_LIST:+$CRR_LIST, }$2"
    CRT_CX=" (crash re-run: the first run crashed: $CRT_EV; first run $CRT_S0 s)"; _crt_oc=passed
  else
    [ "$RI_KIND" != ok ] || RI_KIND=fail
    CRT_CX=" (crash re-run: the first run crashed: $CRT_EV)"; _crt_oc=failed
    case $RI_KIND in
      crash)
        CRT_CX=" (crash re-run: crashed again; first: $CRT_EV)"; _crt_oc="crashed again"
        if [ "$RI_C" -ne 0 ]; then CRT_CX=" (crash re-run: the crash scan could not run; first: $CRT_EV)"; _crt_oc="crash scan could not run"; fi ;;
      ceil) _crt_oc="killed at its ceiling" ;;
    esac
  fi
  CRT_LIST="${CRT_LIST:+$CRT_LIST, }$2 ($_crt_oc)"
  _crt_rr=1
  return 0
}
# crt_rec <report_inv args> - ri_record, with the re-run's clause appended to the row's first line (no clause: ri_record as it is); the verdict word goes back to OK.
# The counter-changing ri_record call is never put behind a redirect that can fail (an arm can reach $WORK/ctl and plant a directory or a link at crt.row): the file is removed, then opened once; when it cannot be opened ri_record runs plain, so the row and the counters
# land and only the clause is lost (disclosure, not verdict).
crt_rec() {
  if [ -z "$CRT_CX" ]; then ri_record "$@"; RI_OKV=OK; return 0; fi
  _crf=${U_CTL:-$WORK/ctl}/crt.row
  rm -rf "$_crf" 2>/dev/null || :
  # the fallback below is untested: a plant that rm -rf cannot remove needs a permission that does not hold under root, so a cell would depend on the host
  if ! ( : > "$_crf" ) 2>/dev/null; then ri_record "$@"; RI_OKV=OK; return 0; fi
  ri_record "$@" > "$_crf"
  LC_ALL=C awk -v c="$CRT_CX" 'NR == 1 { print $0 c; next } { print }' "$_crf" || cat "$_crf" || :
  RI_OKV=OK
  return 0
}
# crt_rep <report_inv args> - report_inv, or, after a re-run, the record of the decision crt_end settled
crt_rep() {
  if [ "$_crt_rr" -eq 1 ]; then crt_rec "$@"; else report_inv "$@"; fi
  return 0
}
# crt_verdict - the UNVERIFIED and FAIL lines name the re-runs (the bare FAIL line stays byte for byte when none fired: the caller only calls this when CRT_N is above 0)
crt_verdict() {
  _vr="$CRT_N crash re-run(s): $CRT_LIST"
  case $_vw in
    FAIL) _v="PARITY-CORE: FAIL ($_vr)" ;;
    *) _v="${_v%)}; $_vr)" ;;
  esac
  return 0
}
# st_call <ceiling> <group> <path> - one hermetic call of a target (the same two argvs st_one and pool_tail_one run), for the re-run
st_call() {
  RUN_HB=$BASE
  if [ -n "$2" ]; then run_inv "$1" sh conformance/selftest-hermetic.sh --group "$2" "$3"; else run_inv "$1" sh conformance/selftest-hermetic.sh "$3"; fi
  RUN_HB=""
  return 0
}
# crt_st_chk - st_one's hook after the first run: decide it (st_decide, no output); a run that is neither a ceiling kill nor `neither run nor named` and holds crash evidence is re-run when eligible, decided again and settled (_crt_rr)
crt_st_chk() {
  st_decide "$_st_p" "$_st_cl" "$_st_p"
  [ "$ST_KIND" = run ] || return 0
  crt_s2 || :
  _crt_sg=0; if [ "$RI_KIND" = crash ] || { [ "$RI_KIND" = fail ] && [ "$_crt_s2" -eq 1 ]; }; then _crt_sg=1; fi   # CRTSIG2
  crt_try core-selftest "$_st_dn" || return 0
  st_call "$_st_cl" "$_st_g" "$_st_p"
  st_decide "$_st_p" "$_st_cl" "$_st_p"
  crt_s2 || :
  _crt_cl=0; if [ "$ST_KIND" = run ] && [ "$RI_KIND" = ok ]; then _crt_cl=1; fi   # CRTCLEAN2
  [ "$_crt_s2rc" -eq 1 ] || _crt_cl=0   # CRTS2B
  crt_stk || :
  crt_end core-selftest "$_st_dn" || :
  return 0
}
# crt_stk - a target's re-run is decided: a runaway-ceiling kill reads as a ceiling (its outcome word), anything else that is not a run reads FAIL
crt_stk() {
  case $ST_KIND in
    run) ;;
    ceil) RI_KIND=ceil ;;
    *) RI_KIND=fail ;;
  esac
  return 0
}
# crt_st_fin - after a target's re-run (or its pooled tail run): 0 when it read `neither run nor named`, settled here as a FAIL row with the clause (a neither run is never clean); 1 to carry on through the target's own lines
# This row is the third copy of the first run's neither row (st_one's inline one and st_apply's); change all three together.
crt_st_fin() {
  [ "$ST_KIND" = neither ] || return 1
  st_bump K; RAN=$((RAN+1)); FAILS=$((FAILS+1)); printf '  FAIL  %-18s %s%s\n' core-selftest "$_st_dn: neither run nor named" "$CRT_CX"; rl_u core-selftest "$_st_dn" FAIL run
  return 0
}
# crt_rd - tr_exec's hook after a reader's first run ("$@" is its argv after the script): an eligible crash is re-run once, its ceiling cut to the cap left; its wall is charged to the cap and not to the fill budget; never CI-bound
crt_rd() {
  crt_reset || :
  case $_rcv in
    124|137|143) return 0 ;;
  esac
  ri_decide touched-readers "$_lab" 0 "$_cl"
  _crt_sg=0; [ "$RI_KIND" != crash ] || _crt_sg=1   # CRTSIG3
  [ "$_crt_sg" -eq 1 ] || return 0
  crt_eligible touched-readers "$_b" || return 0
  if [ "$_caprem" -le 0 ]; then note "no readers cap left for a crash re-run: $_b not re-run"; return 0; fi
  [ "$_caprem" -ge "$_cl" ] || _cl=$_caprem   # CRTTRCAP
  crt_go touched-readers "$_b" || :
  run_inv "$_cl" sh "conformance/$_b.sh" "$@"
  _rcv=$RUN_RC; [ ! -e "${U_CTL:-$WORK/ctl}/wd.fired" ] || _rcv=143
  _caprem=$((_caprem - RUN_S)); if [ "$_caprem" -lt 0 ]; then _caprem=0; fi   # CRTTRFILL
  TR_USED=$((TR_USED + RUN_S))
  _tr_c=0; crash_ev_run || _tr_c=$?   # CRTTRCE
  ri_decide touched-readers "$_lab" 0 "$_cl"
  _crt_cl=0; if [ "$_rcv" -eq 0 ] && [ "$_tr_c" -eq 1 ]; then _crt_cl=1; fi   # CRTCLEAN3
  if crt_rd_ceil; then RI_KIND=ceil; fi
  crt_end touched-readers "$_b" || :
  return 0
}
# crt_rd_ceil - 0 when the reader's re-run was killed at its whole ceiling (it reads UNVERIFIED crashed, never CI-bound)
crt_rd_ceil() {
  case $_rcv in
    124|137|143) [ "$RUN_S" -ge "$_cl" ] || return 1 ;;
    *) return 1 ;;
  esac
  return 0
}
# crt_rd_row - the first run's crash row for a reader whose re-run was killed at its ceiling: UNVERIFIED crashed, with the kill named; it seeds no time and leaves no floor
crt_rd_row() {
  RI_KIND=crash; RI_C=0; CRASH_EV=$CRT_EV; CRASH_BYLINE=0; RI_RX=""; RI_NM=${_lab% }
  CRT_CX=" (crash re-run: killed at its ceiling)"
  crt_rec touched-readers "$_lab" 0 "$_cl"
  return 0
}
# crt_tw <script> <args...> - run_twins' hook after a twin's first run: an eligible crash is run once more with the same substituted argv (RUN_SPLIT again for the two split rows); a clean re-run still goes through twin_na
crt_tw() {
  crt_reset || :
  _crt_tw=$1; shift
  ri_decide twin "$_tb $(fld 4 "$_row")" "${_tx:-0}" "$CEIL"
  _crt_sg=0; [ "$RI_KIND" != crash ] || _crt_sg=1   # CRTSIG4
  # the credential-free conf is checked again before a re-run (the first run, or a descendant of an earlier unit, may have made it since the check before the first run): on a hit there is no re-run, the first run's crash row stands and the UNV refusal is added
  if [ "$_crt_sg" -eq 1 ]; then tw_conf_check rerun "$_tb" "$@" || :; [ "$_tcr" -eq 0 ] || return 0; fi   # CRTTWCONF
  crt_try twin "$_tb" || return 0
  case $_tb in
    loop-state|backlog-presence) RUN_SPLIT=1 ;;
  esac
  run_inv "$CEIL" sh "conformance/$_crt_tw" "$@"; RUN_SPLIT=0
  _tw_c=0; crash_ev_run || _tw_c=$?
  ri_decide twin "$_tb $(fld 4 "$_row")" "${_tx:-0}" "$CEIL"
  _crt_cl=0; if [ "$_tw_c" -eq 1 ] && { [ "$RI_KIND" = ok ] || twin_na "$_tb" "$RUN_RC"; }; then _crt_cl=1; fi   # CRTCLEAN4
  crt_end twin "$_tb" || :
  return 0
}
# crt_pool - pool_decide's crash arm (the unit's decision is made, pv fields are its own): an eligible crash, or a target's face-crash line on a FAIL, is DEFERRED to the serial tail with its evidence (pv crt); the tail is its one re-run.
# The re-run is counted (CRT_N, and the once-per-name key) HERE, at the reap, not when the tail runs it: an interrupted pool counts a reserved re-run that never ran (crt= can then exceed the re-runs that fired; disclosed, a count of reservations).
crt_pool() {
  pv_set "$_pd_n" crt ""
  _crt_bk=core-live; _crt_pn=$_pd_t; _crt_s2=0
  if [ "$_pd_k" = st ]; then
    [ "$ST_KIND" = run ] || return 0
    _crt_bk=core-selftest; _crt_pn=$_pd_t${_pd_g:+@$_pd_g}; crt_s2 || :
  fi
  _crt_sg=0; if [ "$RI_KIND" = crash ] || { [ "$RI_KIND" = fail ] && [ "$_crt_s2" -eq 1 ]; }; then _crt_sg=1; fi
  [ "$_crt_sg" -eq 1 ] || return 0
  crt_eligible "$_crt_bk" "$_crt_pn" || return 0
  crt_resv "$_crt_bk" "$_crt_pn" || :
  pv_set "$_pd_n" crt "$CRT_EV"; _pd_s=defer
  return 0
}
# crt_tail_id - the bucket and name of the tail unit in hand (_pt_bk, _pt_nm)
crt_tail_id() {
  _pt_bk=core-live; _pt_nm=$_pt_t
  if [ "$_pt_k" = st ]; then _pt_bk=core-selftest; _ctg=$(fld 15 "$_pt_l"); _pt_nm=$_pt_t${_ctg:+@$_ctg}; fi
  return 0
}
# crt_tail_first <n> - a crash-deferred unit's tail: restore the first run's values, print what the pool held back (its kill notes and UNV text), then the re-run's note, the first block and the first run's own u= entry
crt_tail_first() {
  pool_load "$1"
  _ctf=$(pv_get "$1" fin); [ -z "$_ctf" ] || printf '%s\n' "$_ctf"
  _ctf=$(pv_get "$1" unvn); [ -z "$_ctf" ] || unv "$_ctf"
  CRT_ON=1; CRT_EV=$_pt_crt; CRT_S0=$RUN_S
  crt_show "$_pt_bk" "$_pt_nm" "$WORK/u$1/out" || :
  return 0
}
# crt_tail_end <pass 0|1> - a crash-deferred unit's tail run is its one re-run: clean is the serial site's conjunction (a target: no face-crash line either)
crt_tail_end() {
  _crt_cl=$1
  if [ "$_pt_k" = st ]; then
    crt_s2 || :
    [ "$_crt_s2rc" -eq 1 ] || _crt_cl=0
    crt_stk || :
  fi
  crt_end "$_pt_bk" "$_pt_nm" || :
  return 0
}
# report_inv <bucket> <label> <expect-rc> <ceiling> — one line per invocation; a failing invocation's
# output is printed IN FULL (never tail'd), indented so it can never be mistaken for a report line.
report_inv() { ri_decide "$@"; ri_record "$@"; }
# SWAS-868: report_inv is split into the DECISION (ri_decide: no output, no counter, no log) and the RECORD (ri_record). The pool decides a unit at its reap and records in queue order; the serial paths call both in a row.
# ri_wd — at J >= 2 a ceiling reading also needs the watchdog's own marker (P-1): a fast rc 124 under a late clock is no kill. At J = 1 nothing is added.
ri_wd() { [ "$POOL_J" -lt 2 ] || [ -e "${U_CTL:-$WORK/ctl}/wd.fired" ]; }   # PLWD
# ri_decide <bucket> <label> <expect-rc> <ceiling> — sets RI_KIND (crash|ok|unvsec|ceil|fail) and what the row needs (RI_C, RI_NM, RI_RX, RI_CX, CRASH_EV, CRASH_BYLINE).
ri_decide() {
  RI_KIND=""; RI_C=1; RI_NM=${2% }; RI_RX=""; RI_CX=""
  # SWAS-600: a crashed process is not a verdict. The ceiling test is computed first (its row stays a FAIL); otherwise the crash branch runs BEFORE the early OK return and before FAILS++.
  _ri_ceil=0
  case $RUN_RC in
    124|137|143) [ "$RUN_S" -lt "$4" ] || ! ri_wd || _ri_ceil=1 ;;
  esac
  [ "$POOL_KILLED" -eq 0 ] || [ "$RUN_RC" -eq 0 ] || _ri_ceil=1   # SWAS-1491: a unit the pool ended past its bound reads a ceiling kill whatever its rc (143 included) # PLKILLED
  if [ "$_ri_ceil" -eq 0 ]; then
    RI_C=0; crash_ev_run || RI_C=$?
    if [ "$RI_C" -ne 1 ]; then
      RI_KIND=crash
      # line-only evidence does not name the unit's own exit status, so a status that is not the expected one is named beside it
      if [ "$RI_C" -eq 0 ] && [ "$CRASH_BYLINE" -eq 1 ] && [ "$RUN_RC" -ne "$3" ]; then RI_RX="; unit rc=$RUN_RC, expected $3"; RI_NM="$RI_NM [rc $RUN_RC]"; fi   # CRRCX
      [ "$RI_C" -eq 0 ] || RI_NM="$RI_NM [scan failed]"
      return 0
    fi
  fi
  if [ "$RUN_RC" -eq "$3" ]; then RI_KIND=ok; return 0; fi
  # UNVERIFIED (rc 2 from the secret-scan range arm = gitleaks absent): the scan did NOT run, which is not a
  # FAIL and never an OK. It sets the lane's UNV, so the verdict is UNVERIFIED and the rc non-zero.
  if [ "$RUN_RC" -eq 2 ] && [ "$1" = core-secretscan ]; then RI_KIND=unvsec; return 0; fi
  RI_KIND=fail
  if [ "$_ri_ceil" -eq 1 ]; then
    RI_KIND=ceil; _ri_cr=0; crash_line_in "${U_OUT:-$WORK/out}" || _ri_cr=$?
    [ "$_ri_cr" -ne 0 ] || RI_CX="; crash line also present ($CRASH_TXT)"   # SWAS-600: the row stays a FAIL (FAILS, not CRASH) and names the crash beside it
  fi
  return 0
}
# ri_record <bucket> <label> <expect-rc> <ceiling> — the row, the counters and the log line for the decision ri_decide just made (or the pool restored).
ri_record() {
  RAN=$((RAN+1))
  case $RI_KIND in
    crash)
      if [ "$RI_C" -eq 0 ]; then
        printf '  UNVERIFIED  %-12s %-46s crashed (%s): a crashed process is not a verdict%s\n' "$1" "$2" "$CRASH_EV" "$RI_RX"   # CRROW
      else
        printf '  UNVERIFIED  %-12s %-46s crash scan could not run: no verdict is claimed\n' "$1" "$2"
      fi
      CRASH=$((CRASH+1)); CRASH_LIST="${CRASH_LIST:+$CRASH_LIST, }$RI_NM"   # CRCOUNT
      rl_u "$1" "${2%% *}" CRASH run   # RLRI
      LC_ALL=C sed 's/^/        | /' "${U_OUT:-$WORK/out}" 2>/dev/null || cat "${U_OUT:-$WORK/out}" || :
      return 0 ;;
    ok)
      printf '  OK    %-18s %-46s %4ss\n' "$1" "$2" "$RUN_S"
      rl_u "$1" "${2%% *}" "$RI_OKV" run   # RLRI
      return 0 ;;
    unvsec)
      printf '  UNVERIFIED  %-12s %-46s\n' "$1" "$2"; unv "secret-scan did not run: gitleaks absent or the scan could not run (UNVERIFIED; install gitleaks, CI runs the pinned scan)"
      rl_u "$1" "${2%% *}" UNV run   # RLRI
      LC_ALL=C sed 's/^/        | /' "${U_OUT:-$WORK/out}" 2>/dev/null || :; return 0 ;;
    ceil)
      FAILS=$((FAILS+1))
      _rm='raise PREPUSH_CEILING_S'; [ "$1" != heavy ] || _rm='add a heavy row with the measured budget or raise the ceiling'
      rl_u "$1" "${2%% *}" FAIL run   # RLRI
      printf '  FAIL  %-18s %-46s %4ss  exceeded ceiling — %s%s%s\n' "$1" "$2" "$RUN_S" "$_rm" "${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}" "$RI_CX"; return 0 ;;
  esac
  FAILS=$((FAILS+1))
  printf '  FAIL  %-18s %-46s %4ss  rc=%s (expected %s)\n' "$1" "$2" "$RUN_S" "$RUN_RC" "$3"
  rl_u "$1" "${2%% *}" FAIL run   # RLRI
  # A check's output is ARBITRARY BYTES. Under a UTF-8 locale `sed` refuses (or, on macOS, ABORTS) on
  # an illegal sequence — found by the first live run, which died before its verdict. Byte semantics,
  # and a raw fallback: no report FORMATTING failure may ever cost the run its verdict line.
  LC_ALL=C sed 's/^/        | /' "${U_OUT:-$WORK/out}" 2>/dev/null || cat "${U_OUT:-$WORK/out}" || :
}
# exec_check <bucket> <basename> <argv-string> <expect-rc> <ceiling> — the ONE path that turns a
# derived line into an argv: word-split under `set -f` into POSITIONAL PARAMETERS, never a string.
exec_check() {
  _bk=$1; _b=$2; _as=$3; _x=$4; _cl=$5
  _oi=$IFS; set -f; IFS=' '
  # shellcheck disable=SC2086  # deliberate: the closed-charset argv becomes ARGV, never eval'd.
  set -- $_as
  IFS=$_oi; set +f
  crt_reset || :
  run_inv "$_cl" sh "conformance/$_b.sh" "$@"
  ri_decide "$_bk" "$_b $_as" "$_x" "$_cl"
  _crt_sg=0; [ "$RI_KIND" != crash ] || _crt_sg=1   # CRTSIG1
  if crt_try "$_bk" "$_b"; then
    run_inv "$_cl" sh "conformance/$_b.sh" "$@"
    ri_decide "$_bk" "$_b $_as" "$_x" "$_cl"
    _crt_cl=0; [ "$RI_KIND" != ok ] || _crt_cl=1   # CRTCLEAN1
    crt_end "$_bk" "$_b" || :
  fi
  crt_rec "$_bk" "$_b $_as" "$_x" "$_cl"
}

# touched_roster — the ONE roster rule within the lane (SWAS-811): selftest-hermetic's own (conformance/*.sh scripts/*.sh hooks/pre-push whose comment-stripped text
# names --selftest), applied to the LISTING and written to $WORK/q.troster, one path per line. A name that cannot become argv is kept: local_defer_scan names it.
touched_roster() {
  : > "$WORK/q.troster"
  while IFS= read -r _st_f; do
    case $_st_f in
      */*/*) continue ;;   # STNEST
      */.*) continue ;;   # the roster's own glob never matches a dot-file
      conformance/*.sh|scripts/*.sh|hooks/pre-push) ;;
      *) continue ;;
    esac
    [ -f "$_st_f" ] || continue
    sed 's/#.*//' "$_st_f" | grep -q -e '--selftest' || continue   # STCOMM
    printf '%s\n' "$_st_f" >> "$WORK/q.troster"
  done < "$WORK/listing"
}
# local_defer_scan — sets SELF_NE/SELF_NE_LIST from the LISTING (exact whole-line match per listed entry), and writes the OTHER touched roster targets (a closed path
# charset, so they can become argv) to $WORK/herm.targets.
local_defer_scan() {
  SELF_NE=0; SELF_NE_LIST=""; : > "$WORK/herm.targets"
  for _e in $LOCAL_DEFER_SELFTESTS; do
    grep -qxF -e "$_e" "$WORK/listing" 2>/dev/null || continue
    SELF_NE=$((SELF_NE+1)); SELF_NE_LIST="${SELF_NE_LIST:+$SELF_NE_LIST, }$_e"; rl_u core-selftest "$_e" CIB
  done
  touched_roster
  while IFS= read -r _st_f; do
    case " $LOCAL_DEFER_SELFTESTS " in *" $_st_f "*) continue ;; esac   # STDEFER
    # a roster target whose name cannot become argv is NOT dropped silently: the clause names it as CI-bound (never claimed as run)
    case $_st_f in *[!A-Za-z0-9._/-]*)   # STCHARSET
      SELF_NE=$((SELF_NE+1)); SELF_NE_LIST="${SELF_NE_LIST:+$SELF_NE_LIST, }$(printf '%s' "$_st_f" | LC_ALL=C tr -c '[:print:]' '?') (name outside the argv charset; CI binds it)"; rl_u core-selftest "$_st_f" CIB; continue ;; esac
    printf '%s\n' "$_st_f" >> "$WORK/herm.targets"
  done < "$WORK/q.troster"
}

# excl_check — selftest-hermetic validates conformance/hermetic-exclusions.txt on every call (reviewer 3: an exclusions-only diff must not
# widen the bypass unvalidated). When the listed target is the ONLY touched selftest no call is made, so a touched exclusions file is
# validated here by the same rule (every non-comment line is <name><TAB><reason>). Prints a FAIL line and counts it; rc 0 always.
excl_check() {
  grep -qxF -e 'conformance/hermetic-exclusions.txt' "$WORK/listing" 2>/dev/null || return 0
  [ -f conformance/hermetic-exclusions.txt ] || return 0
  while IFS= read -r _xl; do
    case $_xl in ''|\#*) continue ;; esac
    _xr=${_xl#*"$TAB"}
    if [ "$_xr" = "$_xl" ] || [ -z "$_xr" ]; then
      RAN=$((RAN+1)); FAILS=$((FAILS+1))
      printf '  FAIL  %-18s %s\n' core-selftest "conformance/hermetic-exclusions.txt entry '$_xl' carries no <TAB>reason — an unreasoned exclusion is a silent bypass"
      rl_u core-selftest conformance/hermetic-exclusions.txt FAIL
      return 0
    fi
  done < conformance/hermetic-exclusions.txt
}

# ---- SWAS-811: the touched selftests, one hermetic call per target, bounded by the runaway ceiling (ST_CEIL, SWAS-840), never silent -----------------------------------------------------------
# st_blob <path> — the blob sha of the target's bytes AS HEAD HAS THEM (face (b) grades HEAD): the key of its recorded time, never its path (an edited script is unmeasured
# again). Empty when HEAD has no such blob; the caller then treats the target as unmeasured and records nothing.
st_blob() { git rev-parse --verify -q "HEAD:$1" 2>/dev/null || :; }   # STBLOB
# st_okn <n> — rc 0 iff <n> is a plain number a time row may hold: 0, or 1-7 digits with no leading zero. Anything else is no time at all.
st_okn() { printf '%s\n' "$1" | grep -qxE '0|[1-9][0-9]{0,6}'; }   # STOKN
# st_look <blob> — sets _st_ms/_st_s/_st_kc from the times state: a measured row (`@selftest`) or a censored one (`@selftest-k`, a kill at the runaway ceiling (ST_CEIL): the time is a floor),
# whichever is the larger; a value that is no plain number is no time (unmeasured).
st_look() {
  _st_ms=0; _st_s=0; _st_kc=0
  tr_look @selftest "$1"; _st_m=$L_SEC; tr_look @selftest-k "$1"; _st_k=$L_SEC
  st_okn "$_st_m" || _st_m=""
  st_okn "$_st_k" || _st_k=""
  if [ -n "$_st_k" ] && { [ -z "$_st_m" ] || [ "$_st_k" -ge "$_st_m" ]; }; then _st_ms=1; _st_s=$_st_k; _st_kc=1
  elif [ -n "$_st_m" ]; then _st_ms=1; _st_s=$_st_m; fi
}
# st_secs <out-file> — the face seconds of a clean run, read from hermetic's own PASS lines, `(<n> s)`; the sum, or nothing unless exactly two faces printed one.
st_secs() {
  LC_ALL=C sed -n 's/^  PASS: face ([ab]) .* (\([0-9][0-9]*\) s) battery: .*$/\1/p' "$1" |
    LC_ALL=C awk '{ s += $1; n++ } END { if (n == 2) print s }'
}
# st_named <path> — rc 0 iff the run's OWN output names the target: its anchored TARGET line, or an anchored EXCLUDED disposition (ST_EX=1). A target's output reaches
# the lane only indented, on a red, so an anchored line is hermetic's own.
st_named() {
  _sn_t="TARGET: $1 (both faces)"; [ -z "${2-}" ] || _sn_t="TARGET: $1 group $2 (both faces)"   # SWAS-871: a group unit's own line names the group (st_named <path> [<group>])
  grep -qxF -e "$_sn_t" "${U_OUT:-$WORK/out}" 2>/dev/null && return 0   # STTARGET
  P="  EXCLUDED: ${1##*/} — " LC_ALL=C awk 'index($0, ENVIRON["P"]) == 1 { f = 1 } END { exit !f }' "${U_OUT:-$WORK/out}" 2>/dev/null && { ST_EX=1; return 0; }   # STEXCL
  return 1
}
# st_scan — classify the roster targets that can become argv; sets ST_SC to the candidates (`measured<TAB>seconds<TAB>path<TAB>blob<TAB>censored`: unmeasured first, then
# ascending seconds; censored is 1 when the time is a floor from a kill at the runaway ceiling (ST_CEIL), and the blob field may be empty, which `fld` keeps), ST_U and ST_NM (the entries
# named but neither run nor CI-bound). On an adopter tree a scripts/ or hooks/ target is named, not run; a target git cannot show in <merge-base>..HEAD is a FAIL (face (b) grades HEAD).
st_scan() {
  ST_SC=""; ST_U=0; ST_NM=0; _st_tl=0
  git diff --name-only --no-renames "$MB" HEAD > "$WORK/q.committed" 2>/dev/null || : > "$WORK/q.committed"
  while IFS= read -r _st_t; do
    if off_kit; then   # STOFF
      case $_st_t in
        scripts/*|hooks/*)
          note "core-selftest: $_st_t — NOT run locally (kit tree only); your CI grades it only if you wire selftest-hermetic --touched"; ST_NM=$((ST_NM+1)); continue ;;
      esac
      _st_b=${_st_t#conformance/}
      if ! grep -qxF -e "${_st_b%.sh}" "$WORK/q.sel" 2>/dev/null; then   # an adopter keeps today's set (the derived, listed conformance/ selftests), and NAMES the rest
        note "core-selftest: $_st_t — NOT run locally (not derived from your ci.yml)"; ST_NM=$((ST_NM+1)); continue   # STNOTDER
      fi
    fi
    if ! grep -qxF -e "$_st_t" "$WORK/q.committed"; then   # STCOMMIT
      RAN=$((RAN+1)); FAILS=$((FAILS+1)); ST_NM=$((ST_NM+1)); printf '  FAIL  %-18s %s\n' core-selftest "$_st_t: uncommitted — commit before the lane"; rl_u core-selftest "$_st_t" FAIL; continue
    fi
    [ "$_st_tl" -eq 1 ] || { tr_times_init || TR_TAB=""; _st_tl=1; }
    _st_bl=$(st_blob "$_st_t"); _st_ms=0; _st_s=0; _st_kc=0
    [ -z "$_st_bl" ] || st_look "$_st_bl"
    [ "$_st_ms" -eq 1 ] || ST_U=$((ST_U+1))
    ST_SC="$ST_SC$_st_ms$TAB$_st_s$TAB$_st_t$TAB$_st_bl$TAB$_st_kc$TAB$NL"   # STSC1
  done < "$WORK/herm.targets"
  ST_SC=$(printf '%s' "$ST_SC" | LC_ALL=C sort -t "$TAB" -k1,1n -k2,2n -k3,3)   # STSORT
  st_groups   # STGPASS2
}
# st_has_table <path> — rc 0 iff the bytes HEAD has for the path hold a column-0 `ST_GROUPS='` line (SWAS-871, errata E1): a presence test of one fixed line prefix, never a parse (selftest-hermetic.sh is the only parser of the table).
st_has_table() {
  git show "HEAD:$1" > "$WORK/stg.head" 2>/dev/null || return 1
  [ -n "$(sed -n "/^ST_GROUPS='/{p;q;}" "$WORK/stg.head")" ]
}
# st_groups — pass 2 of st_scan (SWAS-871). It runs after pass 1's loop has read $WORK/herm.targets to its end and walks the candidates in the VARIABLE ST_SC: a child (the --groups call below) can reach that file through its TMPDIR, and a loop still reading it would
# lose every target after the one that truncated it. A candidate whose HEAD bytes carry an ST_GROUPS line is asked for its groups (st_expand); every other candidate is kept as it is, with no call and no note. The list is sorted again by STSORT's keys, group last.
st_groups() {
  _gx_in=$ST_SC; ST_SC=""; ST_GL=""; ST_GP=""
  _gx_any=0
  while [ -n "$_gx_in" ]; do
    _gx_l=${_gx_in%%"$NL"*}
    case $_gx_in in
      *"$NL"*) _gx_in=${_gx_in#*"$NL"} ;;
      *) _gx_in="" ;;
    esac
    _gx_p=$(fld 3 "$_gx_l")
    if st_has_table "$_gx_p"; then _gx_any=1; st_expand "$_gx_l" "$_gx_p"; else ST_SC="$ST_SC$_gx_l$NL"; fi
  done
  # re-sorted only when a target was expanded: with none, pass 1's order (STSORT) stands untouched
  if [ "$_gx_any" -eq 1 ]; then ST_SC=$(printf '%s' "$ST_SC" | LC_ALL=C sort -t "$TAB" -k1,1n -k2,2n -k3,3 -k6,6); else ST_SC=${ST_SC%"$NL"}; fi   # STSORT2
}
# st_expand <candidate line> <path> — one `selftest-hermetic.sh --groups <path>` call (run_inv: the scrub and the GRP_CEIL ceiling apply; its output is copied at once, as the next call overwrites it). A group name outside [a-z0-9]+, an rc other than 0, or an
# unreadable answer runs the target as ONE whole unit and says so (D11: time, not coverage). An answer of nothing at rc 0 means the hermetic lane does not list the path: it runs whole, silently. Each group becomes a candidate timed by its own row (<blob>:<g>).
st_expand() {
  _gx_whole=$1; _gx_p=$2
  RUN_HB=""; run_inv "$GRP_CEIL" sh conformance/selftest-hermetic.sh --groups "$_gx_p"
  _gx_rc=$RUN_RC; _gx_o=$(cat "${U_OUT:-$WORK/out}" 2>/dev/null) || _gx_o=""
  _gx_ok=1; [ "$_gx_rc" -eq 0 ] || _gx_ok=0
  set -f; set -- $_gx_o; set +f
  _gx_seen=" "
  for _gx_g in "$@"; do
    case $_gx_g in ''|*[!a-z0-9]*) _gx_ok=0 ;; esac   # STGNAME
    case $_gx_seen in *" $_gx_g "*) _gx_ok=0 ;; esac   # STGDUP
    _gx_seen="$_gx_seen$_gx_g "
  done
  if [ "$_gx_ok" -eq 0 ]; then
    note "core-selftest: $_gx_p — groups unreadable: ran whole"
    ST_SC="$ST_SC$_gx_whole$NL"   # STGWHOLE
    return 0
  fi
  if [ "$#" -eq 0 ]; then ST_SC="$ST_SC$_gx_whole$NL"; return 0; fi
  _gx_bl=$(fld 4 "$_gx_whole"); _gx_n=$#
  _gx_ms=$(fld 1 "$_gx_whole"); [ "$_gx_ms" -eq 1 ] || ST_U=$((ST_U-1))   # pass 1 counted the whole target unmeasured; its groups are counted one by one
  ST_GL="$ST_GL$_gx_p$TAB$_gx_n$NL"
  for _gx_g in "$@"; do
    _st_ms=0; _st_s=0; _st_kc=0
    [ -z "$_gx_bl" ] || st_look "$_gx_bl:$_gx_g"
    [ "$_st_ms" -eq 1 ] || ST_U=$((ST_U+1))
    ST_SC="$ST_SC$_st_ms$TAB$_st_s$TAB$_gx_p$TAB$_gx_bl$TAB$_st_kc$TAB$_gx_g$NL"
  done
}
# st_tk <blob> <group> — the key of a unit's recorded time: the blob, or <blob>:<g> for a group unit; empty when the blob is unknown. (@pool-k uses <path>@<g> instead, pool_key.)
st_tk() { if [ -n "$1" ]; then printf '%s' "$1${2:+:$2}"; fi; }
# st_bump K|NM — a target's run or named count (one per target). A group unit never counts itself: st_gfin counts a split target once, when its units are in.
st_bump() {
  [ -z "$_st_g" ] || return 0
  case $1 in K) ST_K=$((ST_K+1)) ;; *) ST_NM=$((ST_NM+1)) ;; esac
}
# st_gnote o|x — a group unit that passed (o) or was excluded with a reason (x): the path and the word, one line.
st_gnote() { if [ -n "$_st_g" ]; then ST_GP="$ST_GP$_st_p$TAB$_st_g$TAB$1$NL"; fi; }
# st_gfin — count each split target once: run (K) when every group unit passed, named (NM) when any did not (a failed, killed or unrun group), or when its groups were excluded.
st_gfin() {
  _sf_in=$ST_GL
  while [ -n "$_sf_in" ]; do
    _sf_l=${_sf_in%%"$NL"*}
    case $_sf_in in
      *"$NL"*) _sf_in=${_sf_in#*"$NL"} ;;
      *) _sf_in="" ;;
    esac
    _sf_p=${_sf_l%%"$TAB"*}; _sf_n=${_sf_l#*"$TAB"}
    _sf_o=$(printf '%s' "$ST_GP" | LC_ALL=C sort -u | grep -c -e "^${_sf_p}${TAB}[a-z0-9]*${TAB}o\$" || :)   # STGDISTINCT
    _sf_x=$(printf '%s' "$ST_GP" | LC_ALL=C sort -u | grep -c -e "^${_sf_p}${TAB}[a-z0-9]*${TAB}x\$" || :)
    if [ $((_sf_o + _sf_x)) -ge "$_sf_n" ] && [ "$_sf_x" -eq 0 ]; then   # STGFIN
      ST_K=$((ST_K+1))
    else
      ST_NM=$((ST_NM+1))
    fi
  done
}
# st_one <candidate line> — run ONE target (both faces) and reconcile what came back: a clean run that neither printed its TARGET line nor an EXCLUDED disposition is a FAIL.
# SWAS-840: nothing is cut by a budget. Before each call the lane prints the target's prior time ([measured], a [measured floor: killed] row, or unmeasured), and when that time passes
# the 300 s budget it says `over the 300 s budget: run anyway` (a label, counted in ST_OB). What bounds a call is the target's ceiling (st_ceil_for, SWAS-1374: ST_CEIL, or 2 x for ST_CEIL_WIDE). A kill at it is read from the watchdog's own evidence and reads
# UNVERIFIED (never OK, never named CI-bound, never a FAIL); its time is recorded as a censored row (`@selftest-k`, max(ceiling + 1 s, the prior time)). A censored row of at least
# the target's ceiling + 1 s names the target UNVERIFIED on the same bytes with no call; a lower floor (every row the old 300 s budget left) is printed and the target runs. The heavy-arm lock is
# taken lazily, just before the first real call.
st_one() {
  _st_ms=$(fld 1 "$1"); _st_s=$(fld 2 "$1"); _st_p=$(fld 3 "$1"); _st_bl=$(fld 4 "$1"); _st_kc=$(fld 5 "$1"); _st_g=$(fld 6 "$1"); _st_dn=$_st_p${_st_g:+@$_st_g}
  _st_b12=$(printf '%s' "$_st_bl" | cut -c1-12)
  st_ceil_for "$_st_p"; _st_cx=$_scf   # SWAS-1374: this target's ceiling, read once
  crt_reset || :
  if [ "$_st_kc" -eq 1 ] && [ "$_st_s" -ge $((_st_cx + 1)) ]; then   # STHUNG
    RAN=$((RAN+1)); st_bump NM; ST_H=$((ST_H+1))
    printf '  UNVERIFIED  %-12s %s\n' core-selftest "$_st_dn: killed at >=$_st_s s at $_st_b12 on these bytes [measured floor]; to get out: edit the target, or delete its @selftest-k row in times.tsv, or defer it by a reviewed PR (PREPUSH_NO_CACHE=1 runs it for this run only)"
    unv "core-selftest $_st_dn: killed at >=$_st_s s on these bytes"   # STHUNGUNV
    rl_u core-selftest "$_st_dn" UNV
    return 0
  fi
  if [ "$_st_lk" -eq 0 ]; then
    _st_lk=1; hl_need core-selftest || _st_lk=2   # STLOCK
    [ "$_st_lk" -eq 1 ] || { RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' core-selftest "the heavy-arm lock is not held: the touched selftests are not run"; rl_u core-selftest "$_st_dn" UNV; }
  fi
  if [ "$_st_lk" -ne 1 ]; then st_bump NM; note "core-selftest: $_st_dn — NOT run (the heavy-arm lock is not held)"; return 0; fi
  _st_ov=""
  if [ "$_st_ms" -eq 1 ] && [ "$_st_s" -gt "$STBUD" ]; then _st_ov="; over the ${STBUD} s budget: run anyway"; ST_OB=$((ST_OB+1)); fi   # STOVER
  if [ "$_st_ms" -eq 0 ]; then _st_pr="unmeasured (no recorded time at $_st_b12)"
  elif [ "$_st_kc" -eq 1 ]; then _st_pr="prior $_st_s s at $_st_b12 [measured floor: killed]"
  else _st_pr="prior $_st_s s at $_st_b12 [measured]"; fi
  note "core-selftest: $_st_dn — $_st_pr$_st_ov"
  _st_cl=$_st_cx   # STCALL
  if [ -n "$_st_g" ]; then RUN_HB=$BASE; run_inv "$_st_cl" sh conformance/selftest-hermetic.sh --group "$_st_g" "$_st_p"; RUN_HB=""
  else RUN_HB=$BASE; run_inv "$_st_cl" sh conformance/selftest-hermetic.sh "$_st_p"; RUN_HB=""; fi
  ST_EX=0
  crt_st_chk || :   # SWAS-1141: an eligible crash is re-run here once (the lines below then read the re-run); a `neither run nor named` re-run is settled by crt_st_fin
  if [ "$_crt_rr" -eq 1 ] && crt_st_fin; then return 0; fi
  # The kill is read from the WATCHDOG's own evidence (run_timed leaves $WORK/ctl/wd.fired when the ceiling fired), not from an exit status: the hermetic harness traps TERM
  # and INT and exits 130 itself, so an rc test (124, 137, 143) misses the very run this exists for. The marker is reachable from a target (`$TMPDIR/../ctl`), so it is not
  # trusted alone: the run must also have lasted the whole ceiling, which the watchdog guarantees and which makes forging the marker pointless (a forger spends the ceiling).
  # twin: st_decide's PSCEIL line is the pool's copy of this decision (and PSNAMED of STNAMED below); change both together, and crt_st_fin, the third copy of the neither row
  if [ "$RUN_RC" -ne 0 ] && [ -e "${U_CTL:-$WORK/ctl}/wd.fired" ] && [ "$RUN_S" -ge "$_st_cl" ]; then   # STCEIL
    _st_n=$((_st_cl + 1)); [ "$_st_ms" -eq 0 ] || [ "$_st_s" -le "$_st_n" ] || _st_n=$_st_s
    [ "$CRT_ON" -eq 0 ] || _st_bl=""   # CRTNR4S
    [ -z "$_st_bl" ] || tr_record @selftest-k "$(st_tk "$_st_bl" "$_st_g")" "$_st_n"   # STREC
    RAN=$((RAN+1)); st_bump NM; ST_H=$((ST_H+1))
    printf '  UNVERIFIED  %-12s %s\n' core-selftest "$_st_dn: killed at the ${_st_cl} s runaway ceiling, not proven locally [measured $RUN_S s]${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}$CRT_CX"
    unv "core-selftest $_st_dn: killed at the ${_st_cl} s runaway ceiling"   # STUNV
    rl_u core-selftest "$_st_dn" UNV run   # RLUNV
    return 0
  fi
  if [ "$RUN_RC" -eq 0 ] && ! st_named "$_st_p" "$_st_g"; then   # STNAMED
    st_bump K; RAN=$((RAN+1)); FAILS=$((FAILS+1)); printf '  FAIL  %-18s %s\n' core-selftest "$_st_dn: neither run nor named"; rl_u core-selftest "$_st_dn" FAIL run; return 0   # FKRUNA
  fi
  if [ "$ST_EX" -eq 0 ]; then st_bump K; else st_bump NM; fi
  _st_f0=$FAILS; _st_c0=$CRASH; _st_lab="$_st_dn (both faces)"
  [ "$ST_EX" -eq 0 ] || _st_lab="$_st_dn (excluded with a reason: not run)"
  crt_rep core-selftest "$_st_lab" 0 "$_st_cl"
  { [ "$RUN_RC" -eq 0 ] && [ "$FAILS" -eq "$_st_f0" ] && [ "$CRASH" -eq "$_st_c0" ]; } || return 0
  if [ "$ST_EX" -eq 0 ]; then st_gnote o; else st_gnote x; fi
  [ "$CRT_ON" -eq 0 ] || _st_bl=""   # CRTNR3S
  _st_ss=$(st_secs "${U_OUT:-$WORK/out}"); { [ -z "$_st_ss" ] || [ -z "$_st_bl" ]; } || tr_record @selftest "$(st_tk "$_st_bl" "$_st_g")" "$_st_ss"
  note "core-selftest: $_st_dn took $RUN_S s [measured, this run]"
  return 0
}
# selftest_arm — the touched selftests of the default run: scan, run each candidate (the heavy-arm lock is taken lazily by the first), validate a touched exclusions file when
# no call completed, then print the roster line, the over-budget line and the CI-bound note. Every roster entry ends in one of three counts: run (K), CI-bound (M) or named (X: kit-tree-only,
# not derived from the adopter's ci.yml, excluded, uncommitted, a target UNVERIFIED at the runaway ceiling, or not run because the lock was not held). EDGE: a verify.sh listed without --selftest text is in M but not in N.
selftest_arm() {
  ST_N=$(grep -c '' < "$WORK/q.troster" || :); ST_K=0; ST_OB=0; ST_H=0
  st_scan
  _st_lk=0
  # SWAS-868: the pool site (J >= 2 only; pool_arm leaves ST_SC empty when it ran the queue)
  [ "$POOL_J" -lt 2 ] || pool_arm   # PLSITE
  while [ -n "$ST_SC" ]; do   # popped from a VARIABLE: no file or descriptor a child could reach
    _st_l=${ST_SC%%"$NL"*}
    case $ST_SC in
      *"$NL"*) ST_SC=${ST_SC#*"$NL"} ;;
      *) ST_SC="" ;;
    esac
    st_one "$_st_l"
  done
  st_gfin   # SWAS-871: a split target counts once, run when every group unit passed
  [ "$ST_K" -ne 0 ] || excl_check   # STEXCL2
  note "touched-selftest roster: $ST_N (run: $ST_K, CI-bound: $SELF_NE, named: $ST_NM, unmeasured: $ST_U)"
  note "touched-selftest over budget: $ST_OB run, $ST_H UNVERIFIED at the ceiling"
  [ "$ST_K" -eq 0 ] || { _st_cv="CI's own --selftest run grades"; ! off_kit || _st_cv="your CI step that runs them grades"; note "core-selftest coverage: the $ST_K touched selftest(s) counted as run were run stripped (face a) and in a fresh clone (face b) on this machine (each row above gives its result); a CORE_FACE_TARGETS entry ran only its --selftest-core cells there; not their plain run on the CI runner's git and OS, which $_st_cv"; }   # STCOVER
  _st_tail="CI's H2 lane grades the faces"; ! off_kit || _st_tail="your CI step that runs it grades them"
  [ "$SELF_NE" -eq 0 ] || note "core-selftest: $SELF_NE touched selftest(s) NOT ENFORCED locally — CI binds them: $SELF_NE_LIST ($_st_tail; this run never claims they ran; the other touched targets are graded explicitly, so an untracked touched selftest script fails here — commit before running the lane)"
}

# ================================================================================ SWAS-868: THE BOUNDED POOL (P2 of the local-parity design, PR 1)
# One pool at the selftest_arm site: the core-selftest candidates and, under --warranted, the core-live checks run at most POOL_J at a time, each in its own scratch dirs and control dir (u<n>); the lock is taken once
# (only when J >= 2 and at least two units are runnable) and J is recomputed after it. A unit is decided at its REAP (read into parent variables), recorded in QUEUE order. After the pool drains, each rc FAIL, each
# ceiling kill that passes the half-ceiling test, and each unit held by a live @pool-k row runs ONCE more, serially, with fresh dirs (t<n>): a serial pass after a pool FAIL reads RACE, a serial FAIL stays FAIL.
# The touched readers, the board gates, the twins and the heavy arms stay serial and untouched. J = 1 never enters this section (selftest_arm calls pool_arm only when POOL_J >= 2).
# Per-unit state lives in shell variables PV_<name>_<n> (pv_set/pv_get; n and name are lane constants, never input).
pv_set() { eval "PV_$2_$1=\$3"; }
pv_get() { eval "printf '%s' \"\${PV_$2_$1-}\""; }
# the globals a unit's decision sets, saved at its reap and restored at its record: short name and global
POOL_VARS='rc:RUN_RC s:RUN_S rss:RUN_RSS ctx:ARM_CEIL_TXT rik:RI_KIND ric:RI_C rinm:RI_NM rirx:RI_RX ricx:RI_CX cev:CRASH_EV cby:CRASH_BYLINE ctxt:CRASH_TXT stk:ST_KIND stex:ST_EX stss:ST_SS stlab:_st_lab fp0:FK_P0 fp1:FK_P1 fov:FK_OV'   # FKPVARS
pool_save() { for _pv in $POOL_VARS; do eval "pv_set \"\$1\" \"\${_pv%%:*}\" \"\${${_pv#*:}-}\""; done; }   # `-`: a global the unit's decision never set (a cl unit has no _st_lab, CRASH_EV may be unset) saves as empty, never a set -u death
pool_load() { for _pv in $POOL_VARS; do eval "${_pv#*:}=\$(pv_get \"\$1\" \"\${_pv%%:*}\")"; done; }
pool_t1() { date +%s; }   # PLT1
pool_half() { [ -n "$1" ] && [ $(( $1 * 2 )) -lt "$2" ]; }   # the half-ceiling rule: a MEASURED time (never a pool row) under half the ceiling
st_hungp() { st_ceil_for "$_st_p"; [ "$_st_kc" -eq 1 ] && [ "$_st_s" -ge $((_scf + 1)) ]; }   # STHUNGP: the twin of STHUNG, by the target's own ceiling
pq_line() { printf '%s\n' "$PQ" | sed -n "${1}p"; }
pq_f() { fld "$2" "$(pq_line "$1")"; }
cl_key() { printf '%s' "$1${2:+ $2}"; }
pool_key() { _pk_l=$(pq_line "$1"); if [ "$(fld 5 "$_pk_l")" = st ]; then _pk_g=$(fld 15 "$_pk_l"); printf '%s' "$(fld 6 "$_pk_l")${_pk_g:+@$_pk_g}"; else cl_key "$(fld 6 "$_pk_l")" "$(fld 8 "$_pk_l")"; fi; }   # PLKEY
pool_dirs() { ( umask 077; mkdir -p "$WORK/$1/tmp" "$WORK/$1/empty" "$WORK/$1/gh" "$WORK/ctl/$1" ); }   # <tag>: a unit's own scratch dirs and control dir (0700)
# pool_unit_row — appends the unit described by _pu_* to _pq_raw: ms os label kind target blob argv kc hsec held stale nms ns (the first three are the sort keys). A live @pool-k row for the SAME blob holds the unit for the tail;
# a row for another blob is stale (the unit was edited): the run retires it unless it kills the unit in the pool again.
pool_unit_row() {
  _pu_held=0; _pu_stale=0; _pu_key=$_pu_tgt${_pu_grp:+@$_pu_grp}; [ "$_pu_kind" = st ] || _pu_key=$(cl_key "$_pu_tgt" "$_pu_arg")   # SWAS-871: a group unit's key is <path>@<g>
  _pu_pk=$(tr_pk_blob "$_pu_key")   # PLPKLOOK
  if [ -n "$_pu_pk" ]; then
    if [ -n "$_pu_bl" ] && [ "$_pu_pk" = "$_pu_bl" ]; then _pu_held=1; else _pu_stale=1; fi
  fi
  _pq_raw="$_pq_raw$_pu_ms$TAB$_pu_os$TAB$_pu_lab$TAB$_pu_kind$TAB$_pu_tgt$TAB$_pu_bl$TAB$_pu_arg$TAB$_pu_kc$TAB$_pu_h$TAB$_pu_held$TAB$_pu_stale$TAB$_pu_nms$TAB$_pu_ns$TAB$_pu_grp$NL"
}
pool_unit_st() {   # <ST_SC candidate line>
  _st_ms=$(fld 1 "$1"); _st_s=$(fld 2 "$1"); _st_p=$(fld 3 "$1"); _st_bl=$(fld 4 "$1"); _st_kc=$(fld 5 "$1"); _st_g=$(fld 6 "$1"); _st_dn=$_st_p${_st_g:+@$_st_g}
  if st_hungp; then return 0; fi
  _pu_kind=st; _pu_lab=$_st_dn; _pu_tgt=$_st_p; _pu_bl=$_st_bl; _pu_arg=""; _pu_grp=$_st_g; _pu_kc=$_st_kc; _pu_nms=$_st_ms; _pu_ns=$_st_s
  _pu_ms=$_st_ms; _pu_os=0; _pu_h=""
  if [ "$_st_ms" -eq 1 ]; then _pu_os=$_st_s; [ "$_st_kc" -ne 0 ] || _pu_h=$_st_s
  elif [ -n "$_st_bl" ]; then tr_look @pool "$(st_tk "$_st_bl" "$_st_g")"; [ -z "$L_SEC" ] || { _pu_ms=1; _pu_os=$L_SEC; }; fi
  pool_unit_row
}
pool_unit_cl() {   # <basename> <argv>
  _pu_grp=""; _pu_key=$(cl_key "$1" "$2"); _pu_ms=0; _pu_os=0
  tr_look "$1" "$2"; _pu_h=$L_SEC
  tr_look @pool "$_pu_key"; _pu_pl=$L_SEC
  [ -z "$_pu_h$_pu_pl" ] || { _pu_ms=1; _pu_os=${_pu_h:-$_pu_pl}; }
  _pu_bl=$(st_blob "conformance/$1.sh")   # PLCLBLOB
  _pu_kind=cl; _pu_lab="$1 $2"; _pu_tgt=$1; _pu_arg=$2; _pu_kc=0; _pu_nms=0; _pu_ns=0
  pool_unit_row
}
# pool_queue — PQ (numbered lines: the unmeasured units first, then descending seconds, ties by label), PQ_M, PQ_U (the units not held for the tail) and CL_Q (the core-live units left after the --warranted cache skips, in q.order order).
pool_queue() {
  PQ=""; PQ_M=0; PQ_U=0; CL_Q=""; _pq_raw=""
  if [ "$_st_tl" -ne 1 ]; then _pq_u=$UNV; tr_times_init || TR_TAB=""; UNV=$_pq_u; _st_tl=1; fi   # a refused state dir stays what it is at J = 1: no UNV from a time table the serial core-live loop never reads
  if [ "$WARRANTED" -eq 1 ]; then
    while IFS= read -r _r <&3; do
      _rb=${_r%%"$TAB"*}; _ra=${_r#*"$TAB"}
      if cache_skip core-live "$_rb" "$_ra"; then continue; fi
      CL_Q="$CL_Q$_rb$TAB$_ra$NL"
      pool_unit_cl "$_rb" "$_ra"
    done 3< "$WORK/q.order"
  fi
  _pq_s=$ST_SC
  while [ -n "$_pq_s" ]; do
    _pq_l=${_pq_s%%"$NL"*}
    case $_pq_s in *"$NL"*) _pq_s=${_pq_s#*"$NL"} ;; *) _pq_s="" ;; esac
    pool_unit_st "$_pq_l"
  done
  PQ=$(printf '%s' "$_pq_raw" | LC_ALL=C sort -t "$TAB" -k1,1n -k2,2nr -k3,3 | LC_ALL=C awk '{ print NR "\t" $0 }')   # PLSORT
  PQ_M=$(printf '%s\n' "$PQ" | grep -c . || :)
  PQ_U=$(printf '%s\n' "$PQ" | LC_ALL=C awk -F'\t' 'NF >= 11 && $11 == 0 { n++ } END { print n + 0 }')
}
pool_arm() {
  pool_queue
  POOL_USE=0
  if [ "$POOL_J" -ge 2 ] && [ "$PQ_U" -ge 2 ]; then   # PLUSE
    if hl_need core-pool; then
      pool_j; POOL_USE=1; [ "$POOL_J" -ge 2 ] || POOL_USE=0   # PLUSE2
      pool_note
    fi
  fi
  if [ "$POOL_USE" -eq 1 ]; then POOL_JF=$POOL_J; pool_go; ST_SC=""; return 0; fi
  pool_serial
}
# pool_serial — the lane did not take the queue (fewer than two runnable units, a failed lock, or J = 1 after the lock): the core-live checks run serially here, as run_core's loop would have run them; the selftests stay in ST_SC for selftest_arm's own loop.
pool_serial() {
  [ "$WARRANTED" -eq 1 ] || return 0
  printf '%s' "$CL_Q" > "$WORK/cl.q"   # read from a file, as run_core's loop reads q.order (a heredoc-fed loop with break broke CI's semgrep parse)
  while IFS= read -r _r <&3; do
    [ -n "$_r" ] || continue
    _rb=${_r%%"$TAB"*}; _ra=${_r#*"$TAB"}
    hl_need core-live || { RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' core-live "the heavy-arm lock is not held: the remaining core-live checks are not run"; rl_u core-live lock UNV; break; }
    exec_cached core-live "$_rb" "$_ra" 0 "$CEIL"
  done 3< "$WORK/cl.q"
}
pool_go() {
  POOL_ON=1; crt_reset || :
  pool_hung_rows
  pool_loop
  pool_tail   # PLTAIL
  pool_times_end
}
pool_hung_rows() {   # the targets already killed at the ceiling on these bytes: named UNVERIFIED with no call (st_one's STHUNG rule), before the pool starts
  _ph_s=$ST_SC
  while [ -n "$_ph_s" ]; do
    _ph_l=${_ph_s%%"$NL"*}
    case $_ph_s in *"$NL"*) _ph_s=${_ph_s#*"$NL"} ;; *) _ph_s="" ;; esac
    _st_ms=$(fld 1 "$_ph_l"); _st_s=$(fld 2 "$_ph_l"); _st_p=$(fld 3 "$_ph_l"); _st_bl=$(fld 4 "$_ph_l"); _st_kc=$(fld 5 "$_ph_l"); _st_g=$(fld 6 "$_ph_l"); _st_dn=$_st_p${_st_g:+@$_st_g}
    st_hungp || continue
    _st_b12=$(printf '%s' "$_st_bl" | cut -c1-12)
    RAN=$((RAN+1)); st_bump NM; ST_H=$((ST_H+1))
    printf '  UNVERIFIED  %-12s %s\n' core-selftest "$_st_dn: killed at >=$_st_s s at $_st_b12 on these bytes [measured floor]; to get out: edit the target, or delete its @selftest-k row in times.tsv, or defer it by a reviewed PR (PREPUSH_NO_CACHE=1 runs it for this run only)"
    unv "core-selftest $_st_dn: killed at >=$_st_s s on these bytes"
    rl_u core-selftest "$_st_dn" UNV
  done
}
pool_loop() {
  POOL_IN=1; _pl_next=1; _pl_run=""; _pl_nrun=0; _pl_pr=1; _pl_done=0; _pl_note=$(date +%s)
  while [ "$_pl_pr" -le "$PQ_M" ]; do   # PLLAST
    while [ "$_pl_next" -le "$PQ_M" ] && [ "$_pl_nrun" -lt "$POOL_J" ]; do   # PLGUARD
      if [ "$(pq_f "$_pl_next" 11)" = 1 ]; then pv_set "$_pl_next" state held
      else pool_start "$_pl_next"; _pl_run="$_pl_run $_pl_next"; _pl_nrun=$((_pl_nrun+1)); fi
      _pl_next=$((_pl_next+1))
    done
    if [ -n "$_pl_run" ]; then
      _pl_s0=$(pool_t1); sleep 1; pool_suspend "$_pl_s0" "$(pool_t1)"   # SWAS-1491: only the pause is timed # PLSUSP
      _pl_left=""; _pl_now=$(date +%s)
      for _pl_n in $_pl_run; do
        if pool_done "$_pl_n" "$_pl_now"; then pool_reap "$_pl_n"; _pl_nrun=$((_pl_nrun-1)); _pl_done=$((_pl_done+1))
        else _pl_left="$_pl_left $_pl_n"; fi
      done
      _pl_run=$_pl_left
    fi
    pool_flush
    if [ $(( $(date +%s) - _pl_note )) -ge 60 ]; then pool_progress; _pl_note=$(date +%s); fi   # PLNOTE
  done
}
pool_flush() {   # record, in queue order, every unit up to the first one still running
  while [ "$_pl_pr" -le "$PQ_M" ]; do   # PLLAST
    case $(pv_get "$_pl_pr" state) in
      rec) pool_record "$_pl_pr" ;;
      defer|held) : ;;
      *) return 0 ;;
    esac
    _pl_pr=$((_pl_pr+1))
  done
}
pool_start() {   # <n> — dispatch queue unit n in its own dirs, descriptor 9 closed
  _ps_n=$1; _ps_l=$(pq_line "$_ps_n"); _ps_k=$(fld 5 "$_ps_l"); _ps_t=$(fld 6 "$_ps_l"); _ps_a=$(fld 8 "$_ps_l"); _ps_g=$(fld 15 "$_ps_l")
  pool_dirs "u$_ps_n"
  if [ "$_ps_k" = st ]; then
    set -- sh conformance/selftest-hermetic.sh; [ -z "$_ps_g" ] || set -- "$@" --group "$_ps_g"; set -- "$@" "$_ps_t"; st_ceil_for "$_ps_t"; _ps_cl=$_scf; _ps_hb=$BASE   # PSCALL
  else
    # the closed-charset argv, single-spaced, becomes ARGV one word at a time (no IFS assignment, no eval)
    set --; _ps_x=$_ps_a
    while [ -n "$_ps_x" ]; do
      _ps_w=${_ps_x%% *}; [ -z "$_ps_w" ] || set -- "$@" "$_ps_w"
      case $_ps_x in *" "*) _ps_x=${_ps_x#* } ;; *) _ps_x="" ;; esac
    done
    set -- sh "conformance/$_ps_t.sh" "$@"; _ps_cl=$CEIL; _ps_hb=""
  fi
  inv_log "$@"; pv_set "$_ps_n" al "${_al# }"; pv_set "$_ps_n" ceil "$_ps_cl"
  # the poll bound: ceiling x 1.1 + 30 s of WALL time (the watchdog counts passes, and its ps stretches wall time). SWAS-1491: past it the unit is not reaped blind; pool_done asks its watchdog.
  pv_set "$_ps_n" bound "$(( _ps_cl + _ps_cl / 10 + 30 ))"   # PLBOUND
  pv_set "$_ps_n" t0 "$(date +%s)"
  ( U_CTL=$WORK/ctl/u$_ps_n
    U_OUT=$WORK/u$_ps_n/out
    U_CRASH=$WORK/ctl/u$_ps_n/crash.hit
    UNIT_DIR=$WORK/u$_ps_n   # PLUDIR
    RUN_HB=$_ps_hb
    scrubbed_run "$_ps_cl" "$@" ) 9>&- > "$WORK/u$_ps_n/out" 2>&1 < /dev/null &
  pv_set "$_ps_n" pid "$!"
  pv_set "$_ps_n" state run
}
# pool_done <n> <now> — rc 0 when the unit's worker has exited: kill -0 fails, or ps shows a zombie (dash does not reap before `wait`, so kill -0 keeps succeeding on an exited child).
# SWAS-1491: past the poll bound (wall time) the unit is NOT reaped blind. Its watchdog counts awake time, which stops while the host sleeps, so a live watchdog still owns the unit: the pool keeps polling and the watchdog decides.
# A watchdog that is gone while the worker lives is given one grace window (the arm's own leftover kill takes up to ARM_GRACE_S + ARM_CONFIRM_S before it removes wd.pid), counted from when it was first seen gone and so
# in wall time that only lengthens after a sleep; past it pool_kill_unit ends the unit, and the unit is then reaped as a ceiling kill (POOL_KILLED). Disclosed: pid reuse is narrowed by the bound, not closed.
pool_done() {
  _pd_pid=$(pv_get "$1" pid)
  kill -0 "$_pd_pid" 2>/dev/null || return 0
  _pd_st=$(ps -o stat= -p "$_pd_pid" 2>/dev/null | tr -d ' ')
  case $_pd_st in
    Z*) return 0 ;;   # PLZ
  esac
  [ $(( $2 - $(pv_get "$1" t0) )) -gt "$(pv_get "$1" bound)" ] || return 1
  if pool_wd_alive "$1"; then pv_set "$1" gone ""; return 1; fi   # PLWDLIVE
  [ -n "$(pv_get "$1" gone)" ] || pv_set "$1" gone "$2"
  [ $(( $2 - $(pv_get "$1" gone) )) -gt $(( ARM_GRACE_S + ARM_CONFIRM_S + POOL_GONE_S )) ] || return 1   # PLGONE
  pool_kill_unit "$1"   # PLKILLUNIT
  return 0
}
# pool_wd_alive <n> — SWAS-1491, the S-3 gate (as pool_trap_kill): rc 0 when unit n's watchdog is a live process. Its pid is read from u<n>/wd.pid (arm_read_pgid: one line of digits, no link) and trusted only if arm_descends
# proves it a descendant of the lane. It counts as GONE (rc 1) when wd.fired exists, and when its ps state is Z: a fired watchdog whose arm_kill came back NOTCONF is a zombie that kill -0 still sees, and without this rule the pool would poll forever.
pool_wd_alive() {
  _wa_c=$WORK/ctl/u$1
  [ ! -e "$_wa_c/wd.fired" ] || return 1   # PLWDFIRED
  _wa_p=$(arm_read_pgid "$_wa_c/wd.pid" 2>/dev/null) || return 1
  arm_descends "$_wa_p" || return 1
  _wa_s=$(ps -o stat= -p "$_wa_p" 2>/dev/null | tr -d ' ')
  case $_wa_s in
    ''|Z*) return 1 ;;   # PLWDZ
  esac
  return 0
}
# pool_worker_alive <pid> — rc 0 when the pid is a live, unreaped-or-not process that is not a zombie (kill -0 alone sees a zombie).
pool_worker_alive() {
  kill -0 "$1" 2>/dev/null || return 1
  _wk_s=$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')
  case $_wk_s in
    ''|Z*) return 1 ;;
  esac
  return 0
}
# pool_mark_killed <ctl dir> — u<n>/pool.killed, written BEFORE any signal to the worker. A link planted there (an arm can reach the ctl dir by TMPDIR/..) is never written through (and never read: the unit then reads as an rc FAIL, which is the forger's own cost).
pool_mark_killed() {
  [ ! -L "$1/pool.killed" ] || return 0
  _pk_t=$(mktemp "$1/pool.killed.XXXXXX" 2>/dev/null) || return 0   # a temp file, then a rename (as arm_wd_n): no check-then-write window
  mv -f "$_pk_t" "$1/pool.killed" 2>/dev/null || :
  return 0
}
# pool_kill_unit <n> — SWAS-1491: end a unit whose watchdog is gone and whose worker outlived the grace window. The marker goes down first. Then: the arm's pgid, read through the gate (arm_read_pgid + arm_descends, then arm_pgid_ok inside arm_kill),
# is killed with the leader; no pgid file or a dead leader means the arm already exited, so nothing is killed and the row says so (not a refusal); a pgid that is present but not a proven descendant is NEVER signalled (the note says REFUSED and the
# unit goes UNV). The worker is then TERMed, and KILLed after ARM_GRACE_S. Disclosed: the worker is the outer subshell, so its own inner subshell (run_timed) may outlive a TERM until its arm is gone.
# The arm owns arm.pgid and can write any number there, a neighbour unit's arm included: that pgid then fails the descendant gate or is signalled only if it is a proven descendant of the lane, so it fails closed and is no escalation.
# An arm that blanks or forges arm.pgid (or names a dead pid) is NOT taken to have exited: the worker's descendants are snapshotted before the TERM, and one still alive after it (the pool signals no group it cannot prove) is a tree NOT contained and an UNV.
pool_kill_unit() {
  _pz_n=$1; _pz_c=$WORK/ctl/u$1; _pz_snap=""
  pool_mark_killed "$_pz_c"
  _pz_g=$(arm_read_pgid "$_pz_c/arm.pgid" 2>/dev/null) || _pz_g=""
  pv_set "$_pz_n" pkwhy gone
  if [ -z "$_pz_g" ] || { arm_id_ok "$_pz_g" && ! kill -s 0 "$_pz_g" 2>/dev/null; }; then   # PLNOPGID
    pv_set "$_pz_n" pkwhy outlived
    _pz_snap=$(pool_snap "$(pv_get "$_pz_n" pid)")
  elif arm_id_ok "$_pz_g" && arm_descends "$_pz_g"; then   # PLDESC
    ARM_NOTE=$_pz_c/kill.note arm_kill "$_pz_g" leader || :
  else
    pool_refuse "$_pz_c" "$_pz_g" not_a_proven_descendant
  fi
  pool_term_worker "$_pz_n"
  if [ -n "$_pz_snap" ] && [ -n "$(pool_alive_of $_pz_snap)" ]; then   # PLSNAP
    pool_refuse "$_pz_c" "" descendants_of_the_unit_survived
  fi
  return 0
}
# pool_refuse <ctl dir> <pgid|empty> <why_with_underscores> — a REFUSED kill note (arm_note_apply reads it: the row says the tree is NOT contained and the unit goes UNV). Never written through a link.
pool_refuse() {
  [ ! -L "$1/kill.note" ] || return 0
  { printf 'REFUSED %s %s\n' "$(hl_clean "${2:--}")" "$3" > "$1/kill.note"; } 2>/dev/null || :
  return 0
}
# pool_snap <pid> — the pids (above 1) of every descendant of pid in the current process table, one per line.
pool_snap() {
  arm_id_ok "${1-}" || return 0
  arm_ps snap | arm_desc "$1" | LC_ALL=C awk 'NF { print $1 }'
}
# pool_alive_of <pid…> — the listed pids that are still live and not zombies.
pool_alive_of() {
  for _av_p in "$@"; do
    arm_id_ok "$_av_p" || continue
    if pool_worker_alive "$_av_p"; then printf '%s\n' "$_av_p"; fi
  done
  return 0
}
# pool_term_worker <n> — TERM the unit's worker (a child of the lane: its pid is a lane variable, never read from a file), then KILL it if it is still there after ARM_GRACE_S.
pool_term_worker() {
  _wt_p=$(pv_get "$1" pid)
  arm_id_ok "$_wt_p" || return 0   # POOLWKID: never a pid at most 1, empty or signed
  arm_descends "$_wt_p" || return 0   # POOLWKGATE: only a proven descendant of the lane is signalled (a worker that is gone from the table is nothing to end)
  arm_pid_term "$_wt_p"
  _wt_dl=$(( $(date +%s) + ARM_GRACE_S ))
  while pool_worker_alive "$_wt_p"; do
    if [ "$(date +%s)" -ge "$_wt_dl" ]; then kill -s KILL "$_wt_p" 2>/dev/null || :; break; fi
    arm_nap
  done
  return 0
}
# pool_killed_read <ctl dir> <bound> — rc 0 when the unit was ended by the pool: u<n>/pool.killed is a regular file, not a link, and the unit's seconds (RUN_S) are past the poll bound (a forger spends the bound).
pool_killed_read() {
  [ -f "$1/pool.killed" ] && [ ! -L "$1/pool.killed" ] || return 1
  [ "$RUN_S" -gt "$2" ]
}
# pool_killed_txt <n> — the row text of a unit the pool ended: the kill text (ARM_CEIL_TXT, set by inv_finish from the kill note) follows the pool's own words; an arm that had already exited has no kill text to follow.
pool_killed_txt() {
  case $(pv_get "$1" pkwhy) in
    outlived) ARM_CEIL_TXT="the worker outlived its arm past the pool bound${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}" ;;
    *) ARM_CEIL_TXT="killed at the pool bound: its watchdog was gone${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}" ;;
  esac
}
# pool_wd_n <n> — the watchdog pass count of unit n from u<n>/wd.n: digits only, `0` when the file is absent, a link, or not a number (the file is the arm's to forge: it is a display, never a decision).
pool_wd_n() {
  _wn_f=$WORK/ctl/u$1/wd.n
  [ -f "$_wn_f" ] && [ ! -L "$_wn_f" ] || { printf '0'; return 0; }
  _wn_v=$(rl_val num "$(sed -n 1p "$_wn_f" 2>/dev/null)")
  case $_wn_v in
    -) _wn_v=0 ;;
  esac
  printf '%s' "$_wn_v"
}
# pool_progress — the 60 s line: how many units are done and which are still running, at most three names, each with its watchdog pass count (awake seconds, [watchdog passes]) and its ceiling.
pool_progress() {
  _gp_s=""; _gp_k=0
  for _gp_n in $_pl_run; do
    _gp_k=$((_gp_k+1))
    if [ "$_gp_k" -gt 3 ]; then continue; fi   # PLTHREE
    _gp_s="${_gp_s:+$_gp_s, }$(pool_key "$_gp_n") ($(pool_wd_n "$_gp_n") s awake [watchdog passes] / $(pv_get "$_gp_n" ceil))"
  done
  [ "$_gp_k" -le 3 ] || _gp_s="$_gp_s, +$((_gp_k - 3)) more"   # PLMORE
  note "pool: $_pl_done of $PQ_M done${_gp_s:+; running: $_gp_s}"
}
# pool_suspend <before> <after> — the loop's one `sleep 1` (and only it, so a slow pool_record or pool_decide never counts) took over 30 s of wall time: the host was suspended. Ceilings count awake time, so say so; the seconds go to the run log (suspend_s=).
pool_suspend() {
  case $1$2 in
    ''|*[!0-9]*) return 0 ;;
  esac
  _su_d=$(( $2 - $1 ))
  [ "$_su_d" -gt 30 ] || return 0
  POOL_SUSP=$((POOL_SUSP + _su_d))
  note "pool: the host was suspended about $_su_d s (ceilings count awake time)"
}
pool_reap() {   # <n> — take the worker's rc, read what it left into parent variables and decide, now (Q-3), then mark it reaped
  _pr_n=$1; _pr_rc=0; _pr_pid=$(pv_get "$_pr_n" pid)
  case $_pr_pid in ''|*[!0-9]*) return 0 ;; esac
  pv_set "$_pr_n" t1 "$(pool_t1)"
  wait "$_pr_pid" || _pr_rc=$?
  # shellcheck disable=SC2016  # the single-quoted $$ is for the probe's own shell to expand
  FK_P0=$_pr_pid; FK_OV=1; { FK_P1=$(exec /bin/sh -c 'printf %s "$$"') || FK_P1=; } 2>/dev/null   # FKP1P # FKCALL
  pool_decide "$_pr_n" "$_pr_rc"
  : > "$WORK/ctl/u$_pr_n/reaped"
}
# pool_decide <n> <rc> — everything that reads the unit's own files happens here, against its own OUT, CTL and CRASH_HIT, into parent variables; only the print, unv, the counters and rl_u wait for queue order.
pool_decide() {
  _pd_n=$1; _pd_l=$(pq_line "$_pd_n")
  _pd_k=$(fld 5 "$_pd_l"); _pd_t=$(fld 6 "$_pd_l"); _pd_a=$(fld 8 "$_pd_l"); _pd_b=$(fld 7 "$_pd_l"); _pd_h=$(fld 10 "$_pd_l"); _pd_lab=$(fld 4 "$_pd_l")
  _pd_c=$(pv_get "$_pd_n" ceil); _pd_g=$(fld 15 "$_pd_l")
  U_CTL=$WORK/ctl/u$_pd_n; U_OUT=$WORK/u$_pd_n/out; U_CRASH=$U_CTL/crash.hit; UNIT_DIR=$WORK/u$_pd_n
  RUN_RC=$2; ARM_CEIL_TXT=""; RUN_S=$(( $(pv_get "$_pd_n" t1) - $(pv_get "$_pd_n" t0) ))
  POOL_KILLED=0; if [ -n "$(pv_get "$_pd_n" pkwhy)" ]; then POOL_KILLED=1; fi   # SWAS-1491: the pool ended this unit past its bound: decided from the lane's own state (pkwhy, set inside pool_kill_unit), never from the arm-writable pool.killed # PLKMARK
  _al=$(pv_get "$_pd_n" al); _pd_u=$UNV; UNV=""
  inv_finish > "$UNIT_DIR/fin.out"
  [ "$POOL_KILLED" -eq 0 ] || { pool_killed_txt "$_pd_n"; _pd_h=""; }   # the pool's own words lead the kill text; the half test never re-runs a unit the pool ended (no PLHALF defer, no @pool-k)
  pv_set "$_pd_n" unvn "$UNV"; UNV=$_pd_u
  pv_set "$_pd_n" fin "$(cat "$UNIT_DIR/fin.out")"
  RI_KIND=""; ST_KIND=""; ST_EX=0; ST_SS=""; _pd_s=rec
  if [ "$_pd_k" = st ]; then
    _st_p=$_pd_t; _st_g=$_pd_g; _st_dn=$_pd_t${_pd_g:+@$_pd_g}; _st_bl=$_pd_b; _st_cl=$_pd_c
    st_decide "$_pd_t" "$_pd_c" "$_pd_t"
    case $ST_KIND in
      neither) _pd_s=defer ;;
      ceil) _pd_s=rec; pool_half "$_pd_h" "$_pd_c" && _pd_s=defer ;;   # PLHALF
      *) case $RI_KIND in fail) _pd_s=defer ;; esac ;;   # PLDEFER
    esac
  else
    ri_decide core-live "$_pd_lab" 0 "$_pd_c"
    case $RI_KIND in
      fail) _pd_s=defer ;;   # PLDEFER
      ceil) _pd_s=rec; pool_half "$_pd_h" "$_pd_c" && _pd_s=defer ;;   # PLHALF
    esac
    pv_set "$_pd_n" cskip 0; ! grep -q '^SKIP' "$U_OUT" 2>/dev/null || pv_set "$_pd_n" cskip 1
  fi
  crt_pool || :   # CRTPOOL
  # times at J >= 2: a clean run only orders the next queue (@pool); a kill the half test does not re-run leaves @pool-k. No @selftest-k and no @selftest row from the pool (P-6).
  if [ "$_pd_s" = rec ] && [ "$POOL_KILLED" -eq 0 ]; then   # SWAS-1491: a unit the pool ended writes no @pool-k row
    if [ "$ST_KIND" = ceil ] || [ "$RI_KIND" = ceil ]; then pool_pk_write "$_pd_n"; fi
  fi
  if [ "$RI_KIND" = ok ] && [ "$ST_KIND" != ceil ] && [ "$ST_KIND" != neither ]; then
    _pd_pk=$(st_tk "$_pd_b" "$_pd_g"); [ "$_pd_k" = st ] || _pd_pk=$(cl_key "$_pd_t" "$_pd_a")
    [ -z "$_pd_pk" ] || tr_record @pool "$_pd_pk" "$RUN_S"
  fi
  pv_set "$_pd_n" state "$_pd_s"   # PLSTATE
  pool_save "$_pd_n"
  U_CTL=""; U_OUT=""; U_CRASH=""; UNIT_DIR=""; POOL_KILLED=0
}
# st_decide <path> <ceiling> <label> — the DECISION half of a target's tail (st_one's, for the pool and PL14b): no output, no counter, no record. Sets ST_KIND (ceil | neither | run), ST_EX, ST_SS and, for run, ri_decide's answer.
st_decide() {
  ST_KIND=""; ST_EX=0; ST_SS=""; _st_cl=$2
  # twin: st_one's STCEIL and STNAMED lines are the serial copy of these two decisions; change both together, and crt_st_fin, the third copy of the neither row
  if [ "$POOL_KILLED" -eq 1 ] && [ "$RUN_RC" -ne 0 ]; then ST_KIND=ceil; return 0; fi   # SWAS-1491: a target the pool ended past its bound is a ceiling kill (pool_decide read the marker and the time past the bound); the serial site has no such marker # PSKILLED
  if [ "$RUN_RC" -ne 0 ] && [ -e "${U_CTL:-$WORK/ctl}/wd.fired" ] && [ "$RUN_S" -ge "$_st_cl" ]; then ST_KIND=ceil; return 0; fi   # PSCEIL
  if [ "$RUN_RC" -eq 0 ] && ! st_named "$1" "${_st_g-}"; then ST_KIND=neither; return 0; fi   # PSNAMED
  ST_KIND=run; _st_lab="$1${_st_g:+@$_st_g} (both faces)"
  [ "$ST_EX" -eq 0 ] || _st_lab="$1${_st_g:+@$_st_g} (excluded with a reason: not run)"
  ri_decide core-selftest "$_st_lab" 0 "$_st_cl"
  [ "$RI_KIND" != ok ] || ST_SS=$(st_secs "${U_OUT:-$WORK/out}")
  return 0
}
pool_st_prior() {   # the prior-time note a target prints before its row (st_one's note, in queue order)
  _st_b12=$(printf '%s' "$_st_bl" | cut -c1-12)
  _st_ov=""
  if [ "$_st_ms" -eq 1 ] && [ "$_st_s" -gt "$STBUD" ]; then _st_ov="; over the ${STBUD} s budget: run anyway"; ST_OB=$((ST_OB+1)); fi   # PSOVER
  if [ "$_st_ms" -eq 0 ]; then _st_pr="unmeasured (no recorded time at $_st_b12)"
  elif [ "$_st_kc" -eq 1 ]; then _st_pr="prior $_st_s s at $_st_b12 [measured floor: killed]"
  else _st_pr="prior $_st_s s at $_st_b12 [measured]"; fi
  note "core-selftest: $_st_dn — $_st_pr$_st_ov"
}
# st_apply — the effects of st_decide's verdict (the row, the counters, the log, the times): the pool's twin of st_one's tail. POOL_IN is 1 for the pool's own records (no time rows), 0 for the serial tail (today's rows).
st_apply() {
  case $ST_KIND in
    ceil)
      _st_n=$((_st_cl + 1)); [ "$_st_ms" -eq 0 ] || [ "$_st_s" -le "$_st_n" ] || _st_n=$_st_s
      [ -z "$_st_bl" ] || [ "$POOL_IN" -eq 1 ] || [ "$CRT_ON" -eq 1 ] || tr_record @selftest-k "$(st_tk "$_st_bl" "$_st_g")" "$_st_n"   # CRTNR4 # PSREC
      RAN=$((RAN+1)); st_bump NM; ST_H=$((ST_H+1))
      printf '  UNVERIFIED  %-12s %s\n' core-selftest "$_st_dn: killed at the ${_st_cl} s runaway ceiling, not proven locally [measured $RUN_S s]${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}$CRT_CX"
      unv "core-selftest $_st_dn: killed at the ${_st_cl} s runaway ceiling"   # PSUNV
      rl_u core-selftest "$_st_dn" UNV run   # PSRLUNV
      return 0 ;;
    neither)
      st_bump K; RAN=$((RAN+1)); FAILS=$((FAILS+1)); printf '  FAIL  %-18s %s\n' core-selftest "$_st_dn: neither run nor named"; rl_u core-selftest "$_st_dn" FAIL run; return 0 ;;   # FKRUNB
  esac
  if [ "$ST_EX" -eq 0 ]; then st_bump K; else st_bump NM; fi
  crt_rec core-selftest "$_st_lab" 0 "$_st_cl"
  [ "$RI_KIND" = ok ] || return 0
  if [ "$ST_EX" -eq 0 ]; then st_gnote o; else st_gnote x; fi
  [ -z "$ST_SS" ] || [ -z "$_st_bl" ] || [ "$POOL_IN" -eq 1 ] || [ "$CRT_ON" -eq 1 ] || tr_record @selftest "$(st_tk "$_st_bl" "$_st_g")" "$ST_SS"   # CRTNR3
  note "core-selftest: $_st_dn took $RUN_S s [measured, this run]"
  return 0
}
pool_cl_cache() {   # <basename> <argv> <skip-like 0|1> — exec_cached's tail: a PASS (not a tool-absent SKIP) is recorded in the --warranted cache
  [ "$CACHE_OK" -eq 1 ] && [ "$RI_KIND" = ok ] && [ "$3" != 1 ] && [ "$CRT_ON" -eq 0 ] || return 0   # CRTNR2
  cache_record core-live "core-live $1 $2"
  return 0
}
pool_record() {   # <n> — the unit's decision, in queue order: notes, UNV, row, counters, log
  _pc_n=$1; _pc_l=$(pq_line "$_pc_n")
  _pc_k=$(fld 5 "$_pc_l"); _pc_t=$(fld 6 "$_pc_l"); _pc_a=$(fld 8 "$_pc_l"); _pc_lab=$(fld 4 "$_pc_l"); _pc_c=$(pv_get "$_pc_n" ceil)
  pool_load "$_pc_n"
  U_CTL=$WORK/ctl/u$_pc_n; U_OUT=$WORK/u$_pc_n/out; U_CRASH=$U_CTL/crash.hit; UNIT_DIR=$WORK/u$_pc_n
  _pc_f=$(pv_get "$_pc_n" fin); [ -z "$_pc_f" ] || printf '%s\n' "$_pc_f"
  _pc_u=$(pv_get "$_pc_n" unvn); [ -z "$_pc_u" ] || unv "$_pc_u"
  if [ "$_pc_k" = st ]; then
    _st_p=$_pc_t; _st_g=$(fld 15 "$_pc_l"); _st_dn=$_pc_t${_st_g:+@$_st_g}; _st_bl=$(fld 7 "$_pc_l"); _st_kc=$(fld 9 "$_pc_l"); _st_ms=$(fld 13 "$_pc_l"); _st_s=$(fld 14 "$_pc_l"); _st_cl=$_pc_c
    pool_st_prior; st_apply   # PLREC
  else
    ri_record core-live "$_pc_lab" 0 "$_pc_c"
    pool_cl_cache "$_pc_t" "$_pc_a" "$(pv_get "$_pc_n" cskip)"
  fi
  pv_set "$_pc_n" pr 1
  U_CTL=""; U_OUT=""; U_CRASH=""; UNIT_DIR=""
}
pool_pk_write() {   # <n> — a pooled kill with no half-test re-run: @pool-k <key> <blob> (replacing that key's one row), so the next run holds the unit for the serial tail
  _pw_b=$(pq_f "$1" 7); [ -n "$_pw_b" ] || return 0
  tr_rewrite @pool-k "$(pool_key "$1")" "$_pw_b"; pv_set "$1" pkw 1
}
pool_tail() {   # after the pool drains: each deferred or held unit runs ONCE at J = 1, in queue order, with fresh dirs
  POOL_IN=0; _pt_i=0
  while [ "$_pt_i" -lt "$PQ_M" ]; do
    _pt_i=$((_pt_i+1))
    case $(pv_get "$_pt_i" state) in defer|held) pool_tail_one "$_pt_i" ;; esac
  done
}
pool_tail_one() {
  _pt_n=$1; _pt_l=$(pq_line "$_pt_n"); _pt_was=$(pv_get "$_pt_n" state)
  _pt_k=$(fld 5 "$_pt_l"); _pt_t=$(fld 6 "$_pt_l"); _pt_a=$(fld 8 "$_pt_l"); _pt_lab=$(fld 4 "$_pt_l")
  crt_reset || :; crt_tail_id || :; _pt_crt=$(pv_get "$_pt_n" crt)   # SWAS-1141: a crash-deferred unit's tail run IS its one re-run
  [ -z "$_pt_crt" ] || crt_tail_first "$_pt_n" || :
  pool_dirs "t$_pt_n"
  U_CTL=$WORK/ctl/t$_pt_n; U_OUT=$WORK/t$_pt_n/out; U_CRASH=$U_CTL/crash.hit; UNIT_DIR=$WORK/t$_pt_n
  POOL_IN=0; POOL_KILLED=0; ST_KIND=""; ST_EX=0; ST_SS=""; RI_KIND=""
  if [ "$_pt_k" = st ]; then
    _st_p=$_pt_t; _st_g=$(fld 15 "$_pt_l"); _st_dn=$_pt_t${_st_g:+@$_st_g}; _st_bl=$(fld 7 "$_pt_l"); _st_kc=$(fld 9 "$_pt_l"); _st_ms=$(fld 13 "$_pt_l"); _st_s=$(fld 14 "$_pt_l"); st_ceil_for "$_st_p"; _st_cl=$_scf
    if [ -n "$_st_g" ]; then RUN_HB=$BASE; run_inv "$_st_cl" sh conformance/selftest-hermetic.sh --group "$_st_g" "$_st_p"; RUN_HB=""
    else RUN_HB=$BASE; run_inv "$_st_cl" sh conformance/selftest-hermetic.sh "$_st_p"; RUN_HB=""; fi
    st_decide "$_st_p" "$_st_cl" "$_st_p"
  else
    set --; _pt_x=$_pt_a   # the same word-by-word split as pool_start (no IFS assignment)
    while [ -n "$_pt_x" ]; do
      _pt_w=${_pt_x%% *}; [ -z "$_pt_w" ] || set -- "$@" "$_pt_w"
      case $_pt_x in *" "*) _pt_x=${_pt_x#* } ;; *) _pt_x="" ;; esac
    done
    run_inv "$CEIL" sh "conformance/$_pt_t.sh" "$@"
    ST_KIND=run; ri_decide core-live "$_pt_lab" 0 "$CEIL"
  fi
  _pt_pass=0; [ "$ST_KIND" = run ] && [ "$RI_KIND" = ok ] && _pt_pass=1   # PLRACE
  if [ "$_pt_was" = defer ] && [ "$_pt_pass" -eq 1 ] && [ -z "$_pt_crt" ]; then   # CRTRACE
    RI_OKV=RACE; RACE_N=$((RACE_N+1)); note "RACE: ${_pt_lab% } failed in parallel, passed serially"
  fi
  [ -z "$_pt_crt" ] || crt_tail_end "$_pt_pass" || :
  _pt_kill=0; [ "$ST_KIND" = ceil ] && _pt_kill=1; [ "$ST_KIND" = run ] && [ "$RI_KIND" = ceil ] && _pt_kill=1
  if [ "$_pt_k" = st ]; then
    pool_st_prior
    if [ -n "$_pt_crt" ] && crt_st_fin; then :; else st_apply; fi
  else
    _pt_sk=0; ! grep -q '^SKIP' "$U_OUT" 2>/dev/null || _pt_sk=1
    crt_rec core-live "$_pt_lab" 0 "$CEIL"; pool_cl_cache "$_pt_t" "$_pt_a" "$_pt_sk"
  fi
  RI_OKV=OK
  [ "$_pt_kill" -eq 0 ] || [ "$CRT_ON" -eq 1 ] || pool_pk_write "$_pt_n"   # a unit killed by the serial run too is held for the tail next time # CRTNR5
  _pt_key=$(pool_key "$_pt_n"); pv_set "$_pt_n" pr 1   # PLTAILREC
  U_CTL=""; U_OUT=""; U_CRASH=""; UNIT_DIR=""
}
pool_times_end() {   # an edited unit's stale @pool-k row is retired unless this run killed the unit again (it was rewritten); rows of units this run did not touch are never swept
  _pe_i=0
  while [ "$_pe_i" -lt "$PQ_M" ]; do
    _pe_i=$((_pe_i+1))
    [ "$(pq_f "$_pe_i" 12)" = 1 ] && [ "$(pv_get "$_pe_i" pkw)" != 1 ] || continue
    tr_rewrite @pool-k "$(pool_key "$_pe_i")" -
  done
}
pool_interrupt_u() {   # called by cleanup before rl_end INTERRUPTED: a unit finished but not yet printed is listed UNV
  [ "$POOL_ON" -eq 1 ] || return 0
  _pi_n=0
  while [ "$_pi_n" -lt "$PQ_M" ]; do
    _pi_n=$((_pi_n+1))
    case $(pv_get "$_pi_n" state) in rec|defer) ;; *) continue ;; esac
    [ "$(pv_get "$_pi_n" pr)" != 1 ] || continue
    _pi_l=$(pq_line "$_pi_n"); RUN_S=$(pv_get "$_pi_n" s); RUN_RSS=$(pv_get "$_pi_n" rss); RUN_S=${RUN_S:-0}; RUN_RSS=${RUN_RSS:--}; FK_P0=$(pv_get "$_pi_n" fp0); FK_P1=$(pv_get "$_pi_n" fp1); FK_OV=$(pv_get "$_pi_n" fov);   # FKINTR
    if [ "$(fld 5 "$_pi_l")" = st ]; then rl_u core-selftest "$(pool_key "$_pi_n")" UNV run; else rl_u core-live "$(fld 6 "$_pi_l")" UNV run; fi
  done
}
# ---- the interrupt (P-17): every pooled unit's group, watchdog and worker, one shared grace and one confirm ----
pool_pgids() {   # one validated, proven-descendant arm pgid per line, for every pool and tail control dir that still holds one
  for _pg_d in "$WORK"/ctl/u* "$WORK"/ctl/t*; do
    [ -d "$_pg_d" ] || continue
    _pg_g=$(arm_read_pgid "$_pg_d/arm.pgid" 2>/dev/null) || continue
    arm_descends "$_pg_g" || continue
    ARM_NOTE=$_pg_d/trap.note arm_pgid_ok "$_pg_g" || continue
    printf '%s\n' "$_pg_g"
  done
}
pool_kill_all() {   # _pk_all (pool_pgids' answer, taken BEFORE any worker is signalled: a unit whose worker is gone is re-parented and no longer proves to descend from the lane)
  [ -n "$_pk_all" ] || return 0
  _pk_t=$(arm_ps first)
  for _pk_g in $_pk_all; do
    pv_set "$_pk_g" s1 "$(printf '%s\n' "$_pk_t" | arm_desc "$_pk_g")"
    pv_set "$_pk_g" pl "$(pv_get "$_pk_g" s1 | LC_ALL=C awk -v g="$_pk_g" 'NF && $2 != g { print $1 }')"
    arm_sig TERM "$_pk_g"; arm_sigp TERM "$_pk_g"
    for _pk_p in $(pv_get "$_pk_g" pl); do arm_sigp TERM "$_pk_p"; done
    arm_sig CONT "$_pk_g"; arm_sigp CONT "$_pk_g"
    for _pk_p in $(pv_get "$_pk_g" pl); do arm_sigp CONT "$_pk_p"; done
  done
  _pk_dl=$(( $(date +%s) + ARM_GRACE_S ))   # PLGRACE
  while :; do
    arm_nap; _pk_left=0
    # shellcheck disable=SC2046  # deliberate: the saved pid list is split into one argument per pid (digits only, from arm_desc)
    for _pk_g in $_pk_all; do [ -z "$(arm_survivors "$_pk_g" "$_pk_g" $(pv_get "$_pk_g" pl))" ] || _pk_left=1; done
    [ "$_pk_left" -eq 1 ] || break
    [ "$(date +%s)" -lt "$_pk_dl" ] || break
  done
  [ "$_pk_left" -eq 1 ] || return 0
  _pk_t=$(arm_ps second)
  for _pk_g in $_pk_all; do
    pv_set "$_pk_g" ks "$(arm_killset "$_pk_g" "$(pv_get "$_pk_g" s1)" "$_pk_t")"
    arm_sig KILL "$_pk_g"; arm_sigp KILL "$_pk_g"
    for _pk_p in $(pv_get "$_pk_g" ks); do arm_sigp KILL "$_pk_p"; done
  done
  _pk_dl=$(( $(date +%s) + ARM_CONFIRM_S ))
  while :; do
    arm_nap; _pk_left=0
    # shellcheck disable=SC2046  # deliberate: the saved pid list is split into one argument per pid (digits only, from arm_killset)
    for _pk_g in $_pk_all; do [ -z "$(arm_survivors "$_pk_g" "$_pk_g" $(pv_get "$_pk_g" ks))" ] || _pk_left=1; done
    [ "$_pk_left" -eq 1 ] || break
    [ "$(date +%s)" -lt "$_pk_dl" ] || break
  done
  return 0
}
pool_trap_kill() {
  [ "$POOL_ON" -eq 1 ] || return 0
  _pk_all=$(pool_pgids)
  for _pk_d in "$WORK"/ctl/u* "$WORK"/ctl/t*; do
    [ -d "$_pk_d" ] || continue
    _pk_w=$(arm_read_pgid "$_pk_d/wd.pid" 2>/dev/null) || continue   # the watchdog, by the pid run_timed recorded
    arm_descends "$_pk_w" || continue   # S-3: a pid read from a file is signalled only if it is a proven descendant of the lane, as pool_pgids does
    arm_pid_term "$_pk_w"
  done
  _pk_n=0
  while [ "$_pk_n" -lt "$PQ_M" ]; do _pk_n=$((_pk_n+1)); arm_pid_term "$(pv_get "$_pk_n" pid)"; done   # each unit's worker
  pool_kill_all   # PLKILL
  return 0
}

# -------------------------------------------------------------------------------- the bucket split
is_heavy_row() { grep -q "^$1$TAB""heavy$TAB" "$WORK/twins.ok" 2>/dev/null; }
# ORDERING ONLY, never membership: the cheap doc/board/governance locks first, so a typo-class red
# lands in seconds; everything else keeps ci.yml order. Adding or removing a name here changes WHEN
# a check runs, never WHETHER it runs.
FAST_FIRST='whitespace-clean doc-markers check-links citation-live citation-history decision-id-live roadmap-current runbook-current governing-docs-current doc-budget conformance-mass-budget'
split_buckets() {
  : > "$WORK/q.live"; : > "$WORK/q.sel"; : > "$WORK/q.unt"; : > "$WORK/q.heavy"
  while IFS= read -r _l; do
    case $_l in '#'*|"context$TAB"*) continue ;; esac
    _bk=${_l%%"$TAB"*}; _b=$(fld 4 "$_l"); _a=$(fld 5 "$_l")
    if [ "$_bk" = heavy ] || is_heavy_row "$_b"
    then printf '%s\t%s\n' "$_b" "$_a" >> "$WORK/q.heavy"; continue; fi
    if [ "$_bk" = selftest ]; then
      if grep -qx "conformance/$_b.sh" "$WORK/listing"
      then printf '%s\n' "$_b" >> "$WORK/q.sel"; else printf '%s\n' "$_b" >> "$WORK/q.unt"; fi
      continue
    fi
    printf '%s\t%s\n' "$_b" "$_a" >> "$WORK/q.live"
  done < "$WORK/derive.out"
  : > "$WORK/q.order"
  for _b in $FAST_FIRST; do grep "^$_b$TAB" "$WORK/q.live" >> "$WORK/q.order" 2>/dev/null || :; done
  while IFS= read -r _r; do
    case " $FAST_FIRST " in *" ${_r%%"$TAB"*} "*) continue ;; esac
    printf '%s\n' "$_r" >> "$WORK/q.order"
  done < "$WORK/q.live"
  note "buckets: $(grep -c '' < "$WORK/q.order" || :) core-live · $(grep -c '' < "$WORK/q.sel" || :) core-selftest · $(grep -c '' < "$WORK/q.unt" || :) untouched-selftest · $(grep -c '' < "$WORK/q.heavy" || :) heavy (not run without its flag) · $(grep -c "$TAB""twin$TAB" "$WORK/twins.ok" || :) twin"
}

# ph_newline_ok <values…> — ph_pass prints ONE TOKEN PER LINE, so a newline in a substituted value
# would split one token into two. Refused explicitly, never executed (task-2 reviewer note).
ph_newline_ok() {
  for _v in "$@"; do case $_v in *"
"*) return 1 ;; esac; done
}
# run_shellcheck_scoped — PREPUSH-CORE-DEFAULT: the default's stand-in for the full shellcheck lock (which
# stays in CI and in --warranted's core-live set): `shellcheck.sh --listed <listing>` lints only the
# listing's files that are in the lock's own scope. A FIXED argv through run_inv/report_inv — never eval,
# never `sh -c`. Runs only when the listing names shell (`*.sh`, scripts/kit-guard, hooks/pre-push — the
# lock's scope); a tree without conformance/shellcheck.sh is named, not failed. A SKIP (no shellcheck
# installed) is reported as a SKIP, never as a clean OK.
run_shellcheck_scoped() {
  _sc=0
  while IFS= read -r _p; do
    case $_p in *.sh|scripts/kit-guard|hooks/pre-push) _sc=1; break ;; esac
  done < "$WORK/listing"
  [ "$_sc" -eq 1 ] || { note "skipped: scoped shellcheck — the listing names no shell file"; return 0; }
  if ! grep -qxF 'conformance/shellcheck.sh' "$WORK/scripts" 2>/dev/null; then
    note "skipped: scoped shellcheck — conformance/shellcheck.sh is not a regular file in this tree"; return 0
  fi
  run_inv "$SELFCEIL" sh conformance/shellcheck.sh --listed "$WORK/listing"
  report_inv core-shellcheck "shellcheck --listed (scoped to the listing)" 0 "$SELFCEIL"
  if grep -q '^SKIP:' "$WORK/out" 2>/dev/null; then
    note "core-shellcheck: SKIPPED, not clean — shellcheck is not installed here (CI runs the full lock)"
  fi
}
# run_parselint_scoped — SWAS-236: CI's SAST-parse step reds on a parse error in any conformance/sast-parse-files.txt
# file; shell-parse-lint.sh is the local matcher for it. Lints only the listing ∩ that list (one POSIX awk, entries
# normalised: a CRLF or trailing-blank entry must not match nothing and fail OPEN). A FIXED argv, never eval.
run_parselint_scoped() {
  _pl=conformance/sast-parse-files.txt
  if [ -f "$_pl" ] && grep -qxF 'conformance/shell-parse-lint.sh' "$WORK/scripts" 2>/dev/null; then
    LC_ALL=C awk 'NR==FNR { sub(/[ \t\r]+$/, ""); sub(/^[ \t]+/, ""); sub(/^(\.\/)+/, ""); if ($0 == "" || $0 ~ /^[ \t]*#/) next; w[$0] = 1; next } ($0 in w)' "$_pl" "$WORK/listing" > "$WORK/parselint.list"
  else : > "$WORK/parselint.list"; fi
  [ -s "$WORK/parselint.list" ] || { note "skipped: SAST-parse lint — the listing names no $_pl file"; return 0; }
  run_inv "$SELFCEIL" sh conformance/shell-parse-lint.sh --list "$WORK/parselint.list"
  report_inv core-parselint "shell-parse-lint (touched sast-parse files)" 0 "$SELFCEIL"
  [ "$RUN_RC" -eq 0 ] || note "core-parselint: see the finding text for the fix; CI's semgrep SAST-parse step stays the net"
}
# run_secretscan_scoped — SWAS-175: the pre-push turn runs the SAME scan CI runs on a pull request, over the
# committed range <merge-base>..HEAD (`secret-scan-wired.sh --range`; a finding is reported BEFORE the push).
# A FIXED argv through run_inv/report_inv — never eval. Blocking: gitleaks absent is UNVERIFIED (report_inv),
# not a skip. No merge-base: the range cannot be derived, so nothing runs and the row is UNVERIFIED.
run_secretscan_scoped() {
  if [ -z "$MB" ]; then
    RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' core-secretscan "no merge-base: the PR range is underivable, no scan ran"
    unv "secret-scan range underivable (no merge-base)"; rl_u core-secretscan gitleaks UNV; return 0
  fi
  if ! grep -qxF 'conformance/secret-scan-wired.sh' "$WORK/scripts" 2>/dev/null; then
    RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' core-secretscan "conformance/secret-scan-wired.sh is not a regular file in this tree: the scan cannot run"
    unv "secret-scan checker absent (conformance/secret-scan-wired.sh)"; rl_u core-secretscan gitleaks UNV; return 0
  fi
  run_inv "$SELFCEIL" sh conformance/secret-scan-wired.sh --range "$MB"
  report_inv core-secretscan "gitleaks range scan ($MB..HEAD)" 0 "$SELFCEIL"
}
# ---- PREPUSH-CORE-DEFAULT: the --warranted tree-key cache (design §3 item 3, §5) ----------------------
# A CONVENIENCE FOR THE PERSON RUNNING THE LANE, NEVER EVIDENCE: it is local, per-user and forgeable (a
# 32-bit cksum key, a plain file under $HOME), CI never reads it, and a SKIP line is not a pass. It applies
# ONLY to --warranted's arms — each core-live check and each warranted heavy arm — never to the default
# run, never to the board gates (they are cheap). After an arm PASSES the lane
# records `<tree-key> TAB <arm label> TAB <head>` in $HOME/.local/state/sparkwright/prepush/<root-commit>/
# passed (outside the repo: the lane still writes nothing in it) as `key TAB label TAB head TAB <producer root>` (SWAS-278b: the
# physical tree that ran it; a run honours only its OWN. Field 4 is provenance, not authentication: any same-uid process can write it);
# a later --warranted run on the same tree
# prints `SKIP … passed at <head> on this tree` instead of running that arm. A FAIL is never recorded, and
# neither is an arm whose output has a line starting `SKIP` (a tool-absent SKIP-pass is not a pass).
# TWO KEYS, both a cksum of `git ls-tree -r HEAD`:
#   core-live arms   = the FULL tree. Several core-live checks GRADE the bookkeeping paths — whitespace-clean,
#               owner-step-markers, check-links, roadmap-current, decision-id-live, citation-* read BACKLOG.md,
#               CHANGELOG.md and docs/ — so a bookkeeping-only commit must re-run them.
#   heavy arms (claims, non-vacuity, green-on-clone) = the tree MINUS BACKLOG.md, CHANGELOG.md and
#               docs/reviews|plans|architecture/ — their cost is minutes-to-half-an-hour and they do not grade
#               those paths — and their SKIP line says so: "(bookkeeping paths not compared; CI grades them)".
#   dirty tree = the keys cover HEAD only, so ANY uncommitted or untracked change (`git status --porcelain
#               --untracked-files=all` prints anything) BYPASSES the cache for the run (one note).
#   no cache  = (one `cache: off` note, every arm runs) PREPUSH_NO_CACHE=1 · HOME unset/relative · the state
#               dir cannot be created, is not a directory, is a symlink, is group/world-writable, is not
#               owned by the current user, or is unreadable · the `passed` file is not a readable regular file.
# The file is never sourced or eval'd: lookups are exact field equality (awk, via ENVIRON — no -v decoding),
# and an arm label carrying a tab or newline is never cached.
CACHE_OK=0; CACHE_FILE=""; CACHE_KEY_FULL=""; CACHE_KEY_BK=""; CACHE_HEAD=""; CACHE_SKIPS=0; CORE_N=0; TN=0
cache_off() { CACHE_OK=0; note "cache: off — $1 (every --warranted arm runs)"; }
# cache_cksum — stdin -> `<crc>-<len>` on stdout (empty on failure).
cache_cksum() {
  _cc=$(cksum) || return 0
  _cc1=${_cc%% *}; _cc2=${_cc#* }; _cc2=${_cc2%% *}
  case $_cc1$_cc2 in ''|*[!0-9]*) return 0 ;; esac
  printf '%s-%s\n' "$_cc1" "$_cc2"
}
# cache_filter_applied — rc 0: no configured filter is applied to a tracked path (the cache may stay on); rc 1: cache_off was called.
# A filter.* key alone proves nothing (git-lfs installs a SYSTEM-level filter.lfs.* on many hosts and applies it to no path); the tree is
# changed only by a configured clean/smudge/process driver that a path's `filter` attribute NAMES, so that is what is looked for.
cache_filter_applied() {
  _fr=0; git config --get-regexp '^filter\.' > "$WORK/cache.fl" 2>/dev/null || _fr=$?
  if [ "$_fr" -gt 1 ]; then cache_off "the filter.* keys cannot be read"; return 1; fi
  [ "$_fr" -eq 0 ] || return 0
  # the configured driver NAMES: filter.<name>.(clean|smudge|process); a subsection name is case-sensitive, so it is kept as written
  LC_ALL=C awk '{ k = $1; sub(/^filter\./, "", k); if (sub(/\.(clean|smudge|process)$/, "", k)) print k }' "$WORK/cache.fl" > "$WORK/cache.fn" ||
    { cache_off "the configured filter names cannot be read"; return 1; }
  [ -s "$WORK/cache.fn" ] || return 0
  git ls-files -z > "$WORK/cache.lz" 2>/dev/null || { cache_off "git ls-files -z failed (check-attr cannot be run)"; return 1; }
  git check-attr --stdin -z filter < "$WORK/cache.lz" > "$WORK/cache.at" 2>/dev/null ||
    { cache_off "git check-attr failed (the filter attributes cannot be read)"; return 1; }
  # fail closed on a stream that is not exactly one `path NUL attr NUL value NUL` triple per tracked path
  _pn=$(tr -cd '\000' < "$WORK/cache.lz" | wc -c | tr -d ' '); _an=$(tr -cd '\000' < "$WORK/cache.at" | wc -c | tr -d ' ')
  case $_pn$_an in ''|*[!0-9]*) cache_off "git check-attr output cannot be counted"; return 1 ;; esac
  if [ "$_an" -ne $((_pn * 3)) ]; then cache_off "git check-attr output is not one path/attribute/value triple per tracked path"; return 1; fi
  # a value line equal to a configured name: a SUPERSET of the applied set (a path that spells a name, or contains a newline, only over-matches), so it fails closed
  tr '\000' '\n' < "$WORK/cache.at" > "$WORK/cache.av"
  _gr=0; grep -qxFf "$WORK/cache.fn" "$WORK/cache.av" 2>/dev/null || _gr=$?
  if [ "$_gr" -gt 1 ]; then cache_off "the filter attribute values cannot be compared"; return 1; fi
  if [ "$_gr" -eq 0 ]; then cache_off "a configured filter is applied to tracked paths (a clean/smudge filter changes what the tree contains)"; return 1; fi
  return 0
}
cache_init() {
  CACHE_OK=0
  [ "$WARRANTED" -eq 1 ] || return 0
  if [ "${PREPUSH_NO_CACHE-}" = 1 ]; then cache_off "PREPUSH_NO_CACHE=1"; return 0; fi
  case ${HOME-} in /?*) ;; *) cache_off "HOME is unset or not absolute"; return 0 ;; esac
  # SWAS-278b (design 6.3): three things hide tree content from the HEAD-only keys. Checked BEFORE `git status`, which they can distort.
  git --no-optional-locks ls-files -v > "$WORK/cache.lv" 2>/dev/null || { cache_off "git ls-files -v failed"; return 0; }
  if LC_ALL=C awk 'substr($0, 1, 2) != "H " { f = 1 } END { exit !f }' "$WORK/cache.lv"; then
    cache_off "git ls-files -v shows a tag other than H (skip-worktree or assume-unchanged entries hide tree content from the key)"; return 0
  fi
  _spr=0; _sp=$(git config --bool --get core.sparseCheckout 2>/dev/null) || _spr=$?
  if [ "$_spr" -gt 1 ]; then cache_off "core.sparseCheckout cannot be read"; return 0; fi
  if [ "$_sp" = true ]; then cache_off "core.sparseCheckout is on (the keys cover the committed tree, not the checked-out one)"; return 0; fi
  cache_filter_applied || return 0
  cache_label_ok "$ROOT" || { cache_off "the tree path holds a tab or newline (it is the producer column)"; return 0; }
  # ANY output at all (modified, staged, or untracked — every file, not collapsed dirs) means the HEAD-only
  # keys do not describe the tree under test. --no-optional-locks: a read must not write .git/index.
  git --no-optional-locks status --porcelain --untracked-files=all > "$WORK/cache.st" 2>/dev/null ||
    { cache_off "git status failed"; return 0; }
  [ ! -s "$WORK/cache.st" ] || { cache_off "uncommitted or untracked changes (the keys cover HEAD only)"; return 0; }
  git ls-tree -r HEAD > "$WORK/cache.lt" 2>/dev/null || { cache_off "no HEAD tree"; return 0; }
  CACHE_KEY_FULL=$(cache_cksum < "$WORK/cache.lt")
  CACHE_KEY_BK=$(LC_ALL=C awk -F'\t' '{ p = $2
    if (p == "BACKLOG.md" || p == "CHANGELOG.md" || index(p, "docs/reviews/") == 1 ||
        index(p, "docs/plans/") == 1 || index(p, "docs/architecture/") == 1 || index(p, "changelog.d/") == 1) next   # MUT-1031A-PL
    print }' "$WORK/cache.lt" | cache_cksum)
  if [ -z "$CACHE_KEY_FULL" ] || [ -z "$CACHE_KEY_BK" ]; then cache_off "no usable tree key"; return 0; fi
  _rc0=$(git rev-list --max-parents=0 HEAD 2>/dev/null | sed -n 1p)
  case $_rc0 in ''|*[!0-9a-f]*) cache_off "no root commit"; return 0 ;; esac
  CACHE_HEAD=$(git rev-parse HEAD 2>/dev/null | cut -c1-12)
  _sd=$HOME/.local/state/sparkwright/prepush/$_rc0
  if [ ! -e "$_sd" ] && [ ! -L "$_sd" ]; then
    ( umask 077; mkdir -p "$_sd" ) 2>/dev/null || { cache_off "the state dir cannot be created"; return 0; }
  fi
  # Only the leaf is checked: parent dirs and POSIX ACLs are NOT — acceptable, because the cache is a
  # convenience for the person running the lane, never evidence.
  _ls=$(ls -ld "$_sd" 2>/dev/null) || { cache_off "the state dir cannot be inspected"; return 0; }
  _perm=${_ls%% *}; _own=$(printf '%s\n' "$_ls" | awk '{ print $3 }'); _me=$(id -un 2>/dev/null) || _me=""
  # `d` first: a symlink (`l`) or a plain file (`-`) fails here; the 6th and 9th chars are group/world write.
  case $_perm in d????[!w]??[!w]*) ;; *) cache_off "the state dir is not a plain directory, or is group/world-writable"; return 0 ;; esac
  if [ -z "$_me" ] || [ "$_own" != "$_me" ]; then cache_off "the state dir is not owned by the current user"; return 0; fi
  if [ ! -r "$_sd" ] || [ ! -w "$_sd" ] || [ ! -x "$_sd" ]; then cache_off "the state dir is unreadable"; return 0; fi
  CACHE_FILE=$_sd/passed
  if [ -e "$CACHE_FILE" ] || [ -L "$CACHE_FILE" ]; then
    if [ ! -f "$CACHE_FILE" ] || [ -L "$CACHE_FILE" ] || [ ! -r "$CACHE_FILE" ]; then
      cache_off "the passed file is not a readable regular file"; return 0
    fi
  fi
  CACHE_OK=1
  note "cache: on — state $_sd (a local convenience, never evidence; PREPUSH_NO_CACHE=1 turns it off)"
}
# cache_label_ok <label> — a label with a tab or newline would corrupt the record: never cached.
cache_label_ok() { case $1 in *"$TAB"*|*"
"*) return 1 ;; esac; return 0; }
# cache_skip <bucket> <basename> <argv> — rc 0 and a SKIP line when this arm already passed on this tree.
cache_skip() {
  [ "$CACHE_OK" -eq 1 ] || return 1
  [ -f "$CACHE_FILE" ] || return 1
  _cs_l="$1 $2 $3"; cache_label_ok "$_cs_l" || return 1
  cache_key_for "$1"
  # SWAS-278b (design 6.3): a record is honoured only when its producer (field 4) is THIS tree's own physical root.
  _cs_s=$(K=$_ckey L=$_cs_l P=$ROOT awk -F'\t' '$1 == ENVIRON["K"] && $2 == ENVIRON["L"] && $4 == ENVIRON["P"] { print $3; exit }' "$CACHE_FILE" 2>/dev/null) || _cs_s=""
  case $_cs_s in ''|*[!0-9a-f]*) return 1 ;; esac
  _cs_x=""; [ "$1" = core-live ] || _cs_x=" (bookkeeping paths not compared; CI grades them)"
  printf '  SKIP  %-18s %-46s — passed at %s on this tree (producer %s)%s\n' "$1" "$2${3:+ $3}" "$_cs_s" "$ROOT" "$_cs_x"
  rl_u "$1" "$2" SKIP
  CACHE_SKIPS=$((CACHE_SKIPS+1))
  return 0
}
# cache_key_for <bucket> — sets _ckey: core-live arms key on the FULL tree, heavy arms on the bookkeeping-free one.
cache_key_for() { if [ "$1" = core-live ]; then _ckey=$CACHE_KEY_FULL; else _ckey=$CACHE_KEY_BK; fi; }
# cache_record <bucket> <label> — replace this arm's record with the bucket's current key (one record per
# arm), atomically.
cache_record() {
  cache_label_ok "$2" || return 0
  cache_key_for "$1"
  _cr_t=$CACHE_FILE.$$
  { if [ -f "$CACHE_FILE" ]; then L=$2 P=$ROOT awk -F'\t' '$2 != ENVIRON["L"] || $4 != ENVIRON["P"]' "$CACHE_FILE" || :; fi
    printf '%s\t%s\t%s\t%s\n' "$_ckey" "$2" "$CACHE_HEAD" "$ROOT"; } > "$_cr_t" 2>/dev/null &&
    mv -f "$_cr_t" "$CACHE_FILE" 2>/dev/null || rm -f "$_cr_t" 2>/dev/null
  return 0
}
# exec_cached <bucket> <basename> <argv> <expect-rc> <ceiling> — exec_check, then record the arm iff it
# PASSED (FAILS did not move) AND its output has no line starting `SKIP` (a tool-absent SKIP-pass is rc 0
# but proved nothing). A failing arm is never recorded.
exec_cached() {
  _ec_f=$FAILS; _ec_c=$CRASH
  exec_check "$@"
  [ "$CACHE_OK" -eq 1 ] && [ "$FAILS" -eq "$_ec_f" ] && [ "$CRASH" -eq "$_ec_c" ] && [ "$CRT_ON" -eq 0 ] || return 0   # CRTNR1 # CRCACHE
  if grep -q '^SKIP' "${U_OUT:-$WORK/out}" 2>/dev/null; then return 0; fi
  cache_record "$1" "$1 $2 $3"
  return 0
}
# run_core — the DEFAULT (no --warranted) runs the change's OWN surface: scoped shellcheck, the touched
# selftests, then (in run_lane) the board gates and the twins. The CI-derived core-live checks run only
# under --warranted (a superset of the old default); CI runs every one of them either way.
run_core() {
  CORE_N=$(grep -c '' < "$WORK/q.order" || :)    # read BEFORE any child runs: the verdict's scope text uses it
  if [ "$WARRANTED" -eq 1 ]; then
    cache_init
    [ "$POOL_J" -lt 2 ] || { : > "$WORK/q.none"; CL_FEED=$WORK/q.none; }   # SWAS-868: at J >= 2 the core-live checks join the pool at the selftest_arm site (pool_arm reads q.order itself)
    while IFS= read -r _r <&3; do
      _rb=${_r%%"$TAB"*}; _ra=${_r#*"$TAB"}
      if cache_skip core-live "$_rb" "$_ra"; then continue; fi
      hl_need core-live || { RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' core-live "the heavy-arm lock is not held: the remaining core-live checks are not run"; rl_u core-live lock UNV; break; }
      exec_cached core-live "$_rb" "$_ra" 0 "$CEIL"
    done 3< "${CL_FEED:-$WORK/q.order}"
  else
    note "core-live: $CORE_N CI-derived checks NOT run by default — --warranted runs them; CI runs every one"
    run_shellcheck_scoped
  fi
  run_parselint_scoped
  run_secretscan_scoped
  local_defer_scan
  selftest_arm   # STARM
  if [ -s "$WORK/q.unt" ]; then
    note "untouched-selftest: $(grep -c '' < "$WORK/q.unt" || :) derived --selftest invocations NOT run (--all is the scheduled sweep)"
    [ "$VERBOSE" -eq 0 ] || sed 's/^/#   /' "$WORK/q.unt"
  fi
}
# ---- PREPUSH-BOARD-GATES-PARITY (design docs/architecture/2026-09-29-prepush-board-gates-parity-design.md) ----
# board_derive — write $WORK/board.rows (`name<TAB>script-basename<TAB>args`, one row per line) from the
# `check control` rows of conformance/verify.sh whose script is conformance/backlog-*.sh or
# conformance/board-*.sh (or exactly conformance/roadmap-current.sh) and whose args carry no --selftest: the LIVE board gates CI reaches only through
# `verify.sh --require`. Derived, never hand-listed, so a new board gate joins by being registered.
# `--adopter` is METADATA-ONLY in verify.sh (it runs the command; it never skips), so it is dropped here
# and the command runs exactly as the registry states it. A row whose script or args leave the closed
# charset is written with script `!` and REFUSED at run time (FAIL, never executed). Only grep/read/case/tr.
board_derive() {
  : > "$WORK/board.rows"
  [ -f conformance/verify.sh ] || return 0
  grep -E '^check control [^ ]+ +(--adopter +)?sh conformance/((backlog|board)-|roadmap-current\.sh( |$))' conformance/verify.sh 2>/dev/null |
  while read -r _c _k _bn _rest; do
    set -f; set -- $_rest; set +f
    [ "${1-}" != --adopter ] || shift
    [ "${1-}" = sh ] || continue
    [ "$#" -ge 2 ] || continue
    _bs=$2; shift 2
    _live=1; _ok=1
    for _t in "$@"; do
      case $_t in --selftest*) _live=0 ;; esac
      case $_t in *..*|/*) _ok=0 ;; esac
      [ "$(printf '%s' "$_t" | LC_ALL=C tr -cd 'A-Za-z0-9._/=-')" = "$_t" ] || _ok=0
    done
    [ "$_live" -eq 1 ] || continue
    _bs=${_bs#conformance/}; _bs=${_bs%.sh}
    basename_ok "$_bs" || _bs='!'
    basename_ok "$_bn" || _bn='(unsafe-name)'
    [ "$_ok" -eq 1 ] || _bs='!'
    printf '%s\t%s\t%s\n' "$_bn" "$_bs" "$*"
  done > "$WORK/board.rows"
  # Underived-row detector (security L-1): every non-selftest `check` line naming a board script must have
  # become a row (derived or refused); a surplus is an off-shape registration, surfaced as one `!` row.
  _reg=$(grep -E '^check ' conformance/verify.sh | grep -E 'conformance/((backlog|board)-|roadmap-current\.sh( |$))' | grep -vcE '(^|[[:space:]])--selftest' || :)
  _got=$(wc -l < "$WORK/board.rows" | tr -d ' ')
  [ "$_reg" -le "$_got" ] || printf '(underived-registry-row)\t!\t\n' >> "$WORK/board.rows"
}
# run_board — the core board-gate arm. Triggered by the lane's OWN listing containing BACKLOG.md; each
# derived gate is a `core-board` table row, a FAIL fails PARITY-CORE (FAILS), and the gate's own output is
# printed by report_inv. Zero derived rows while BACKLOG.md is in the listing is a FAIL: a silently empty
# set is the vacuous green this arm exists to remove. Ceiling: SELFCEIL, not the 120 s core ceiling —
# backlog-current takes ~2 min locally and a kill would read as a red board.
run_board() {
  if ! grep -qxF 'BACKLOG.md' "$WORK/listing" 2>/dev/null; then
    note "skipped: board gates — BACKLOG.md not in the diff (expected $ET_BOARD)"; return 0
  fi
  board_derive
  if [ ! -s "$WORK/board.rows" ]; then
    RAN=$((RAN+1)); FAILS=$((FAILS+1))
    printf '  FAIL  %-18s %s\n' core-board "no board gate derived from conformance/verify.sh although BACKLOG.md is in the diff"
    rl_u core-board board-gates FAIL
    return 0
  fi
  while IFS="$TAB" read -r _bn _bb _ba <&3; do
    if [ "$_bn" = '(underived-registry-row)' ]; then
      RAN=$((RAN+1)); FAILS=$((FAILS+1))
      printf '  FAIL  %-18s %s\n' core-board "$_bn a board-gate registry row was not derived — check its shape"
      rl_u core-board underived-registry-row FAIL
      continue
    fi
    if [ "$_bb" = '!' ]; then
      RAN=$((RAN+1)); FAILS=$((FAILS+1))
      printf '  FAIL  %-18s %s\n' core-board "$_bn REFUSED: script or argv outside the closed charset (never executed)"
      rl_u core-board "$_bn" FAIL
      continue
    fi
    if ! grep -qxF "conformance/$_bb.sh" "$WORK/scripts" 2>/dev/null; then
      RAN=$((RAN+1)); FAILS=$((FAILS+1))
      printf '  FAIL  %-18s %s\n' core-board "$_bn ($_bb.sh) not a regular file in conformance/ (never executed)"
      rl_u core-board "$_bn" FAIL
      continue
    fi
    _oi=$IFS; set -f; IFS=' '
    # shellcheck disable=SC2086  # deliberate: the closed-charset argv becomes ARGV, never eval'd.
    set -- $_ba
    IFS=$_oi; set +f
    run_inv "$SELFCEIL" sh "conformance/$_bb.sh" "$@" 3<&-
    report_inv core-board "$_bn ($_bb.sh${_ba:+ $_ba})" 0 "$SELFCEIL"
  done 3< "$WORK/board.rows"
}
# twin_na <row> <rc> (SWAS-163) — 0 only for a board-bound twin whose ONLY failure is NOT ENFORCED on a
# hosted-tracker tree: a closed two-name list, the row's own NOT ENFORCED rc, a hosted backend read by the
# one resolver (sets TWIN_BE), and hooks/pre-push's M-1 discriminant over the captured output. rc 0 is never here.
twin_na() {
  case "$1:$2" in loop-state:1|backlog-presence:3) ;; *) return 1 ;; esac
  TWIN_BE=$( exec 2>/dev/null; . conformance/backlog-lib.sh; resolve_backend . ) || TWIN_BE=""
  case $TWIN_BE in ''|md|unrecognized:*) return 1 ;; esac
  # loop-state: STDERR alone, minus its epilogue (the hook's stream); backlog-presence prints its notice on stdout, so it reads both.
  _tp='/^$/d'; _tf=$WORK/out; [ "$1" != loop-state ] || { _tp='/^loop-state: FAIL /,$d'; _tf=$WORK/err; }
  _tn_all=$(LC_ALL=C sed "$_tp" "$_tf" | LC_ALL=C grep -v '^[[:space:]]*$') || :
  [ -n "$_tn_all" ] && [ -z "$(printf '%s\n' "$_tn_all" | LC_ALL=C grep -v 'NOT ENFORCED' || :)" ]
}
# tw_conf_check <mode> <twin> <argv...> - sets _tcr to 1 (and prints the UNV and the REFUSED note) when the twin's credential-free --conf names a file that EXISTS; 0 otherwise. Called before a twin's first run (mode first) and again before its crash re-run (mode rerun; its words say no crash re-run is made, whether or not one was due) (SWAS-1141).
tw_conf_check() {
  _tcr=0; _tcm=$1; _tcb=$2; shift 2
  _tcu="the row is refused and not run"; _tcn="the row stays unrun (UNVERIFIED)"
  if [ "$_tcm" = rerun ]; then _tcu="no crash re-run is made"; _tcn="no crash re-run is made (UNVERIFIED; the first run's crash row stands)"; fi
  _cfp=''; _cpv=''
  for _ca in "$@"; do if [ "$_cpv" = --conf ]; then _cfp=$_ca; fi; _cpv=$_ca; done
  case $_cfp in
    credential-free.conf|*/credential-free.conf)
      if [ -e "$_cfp" ] || [ -L "$_cfp" ]; then
        unv "twin $_tcb: its credential-free conf $_cfp EXISTS in this tree - $_tcu"
        note "REFUSED: twin $_tcb names $_cfp as its credential-free conf, and that file exists: a conf that exists is read, and could reach the credential library. Delete $_cfp; $_tcn"
        _tcr=1
      fi ;;
  esac
  return 0
}
# The twin rows: the local argv of a CI shape the grammar refuses. Each one prints its row's REASON,
# because a twin is a CLAIM about equivalence and the reader must be able to judge it.
# twin_ph_init — the four placeholder values a twin row's argv substitutes (run_twins and --job both call it before their first row); rc 1 when a value carries a newline: nothing is executed and the run is UNVERIFIED.
twin_ph_init() {
  PH_LISTING=$WORK/listing; PH_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo HEAD)
  # reviewer M-5: on a DETACHED HEAD `--abbrev-ref HEAD` is the literal string `HEAD`, which is what
  # {branch} then substitutes. Disclosed rather than guessed: a twin whose local argv asks a check
  # about "the branch" may legitimately red there, because in that state there is no branch to ask
  # about — the honest answer is the row's red, not a lane-invented refname.
  [ "$PH_BRANCH" != HEAD ] || note "detached HEAD: {branch} substitutes the literal \`HEAD\` — a twin row that asks a check about the branch may red for that reason alone"
  PH_HEAD=$(git rev-parse HEAD 2>/dev/null || echo HEAD); PH_BASE_BOARD=$WORK/base-board.md
  git show "$BASE_SHA:BACKLOG.md" > "$PH_BASE_BOARD" 2>/dev/null || : > "$PH_BASE_BOARD"
  if ! ph_newline_ok "$PH_LISTING" "$PH_BRANCH" "$PH_BASE_BOARD" "$PH_HEAD"; then
    unv "newline in a substituted value"
    note "REFUSED: a {listing}/{branch}/{base-board}/{head} value contains a newline — no twin row is executed"
    return 1
  fi
  return 0
}
run_twins() {
  twin_ph_init || return 0   # TWPHINIT
  while IFS= read -r _row <&4; do
    [ "$(fld 2 "$_row")" = twin ] || continue
    run_twin_row "$_row"   # TWROW
  done 4< "$WORK/twins.ok"
}
# run_twin_row <row> — ONE twin row (SWAS-1450: factored out of run_twins so --job runs just the rows that account a step of its job): its argv from subst_argv, the credential-free conf check, the run, the verdict row and its reason.
run_twin_row() {
  _row=$1
  _tb=$(fld 1 "$_row"); _tx=$(fld 5 "$_row")
  set --
  while IFS= read -r _tk; do set -- "$@" "$_tk"; done <<TWEOF
$(subst_argv "$(fld 4 "$_row")")
TWEOF
  _script=$1; shift
  # SWAS-278a R2 (and security L1): the tracker-contract twin is credential-free only because its --conf names a file that does NOT exist.
  # If that file exists at run time, in any tree the twin runs in, the row would read it as a conf and could reach the credential library:
  # refuse the row, named, UNVERIFIED, never run.
  tw_conf_check first "$_tb" "$@" || :
  [ "$_tcr" -eq 0 ] || return 0
  case $_tb in loop-state|backlog-presence) RUN_SPLIT=1 ;; esac
  run_inv "$CEIL" sh "conformance/$_script" "$@"; RUN_SPLIT=0
  # SWAS-600: a crash is never read as the NOT ENFORCED N/A
  _tw_c=0; crash_ev_run || _tw_c=$?   # CRTWIN
  crt_tw "$_script" "$@" || :   # CRTTWIN
  if [ "$_tw_c" -eq 1 ] && twin_na "$_tb" "$RUN_RC"; then
    _tw_u=NA; [ "$_crt_rr" -ne 1 ] || _tw_u=$RI_OKV
    RAN=$((RAN+1)); TN=$((TN+1)); rl_u twin "$_tb" "$_tw_u" run; basename_ok "$TWIN_BE" || TWIN_BE='(unsafe-name)'   # FKRUNC
    printf "  N/A   %s  NOT ENFORCED only (backend '%s') — CI binds the row leg through tracker-board-gates where that context is required on the base; not verifiable locally%s\n" "$_tb" "$TWIN_BE" "$CRT_CX"; RI_OKV=OK
  else crt_rep twin "$_tb $(fld 4 "$_row")" "${_tx:-0}" "$CEIL"; fi
  note "  twin reason: $(fld 7 "$_row")"
}
# Tier 2 — never without its flag (§3.3, ruling §4.2), always behind the memory floor, each arm
# calling only the check that already exists. `--slow` runs the `heavy` ROWS inside their budget-s;
# a job-placement heavy invocation with no row has no measured budget and is named, not run.
run_heavy() {
  [ -n "$HEAVY" ] || return 0
  hl_need "$HEAVY" || return 0
  heavy_allowed "$HEAVY" || return 0
  case $HEAVY in
    green-on-clone) exec_check heavy green-on-clone '' 0 "$HCEIL" ;;
    exports)        exec_check heavy adopter-export-claims '' 0 "$HCEIL" ;;
    non-vacuity)    exec_check heavy non-vacuity "--only $HEAVY_ARG" 0 "$HCEIL" ;;
    slow)
      while IFS= read -r _row <&5; do
        [ "$(fld 2 "$_row")" = heavy ] || continue
        _hb=$(fld 1 "$_row"); _hbud=$(fld 6 "$_row")
        while IFS= read -r _r <&6; do
          [ "${_r%%"$TAB"*}" = "$_hb" ] || continue
          exec_check heavy "$_hb" "${_r#*"$TAB"}" 0 "$_hbud"
        done 6< "$WORK/q.heavy"
      done 5< "$WORK/twins.ok" ;;
  esac
}

# ============================================================ SWAS-1450: --job <ci-job-id> (design 2026-12-17-ci-local-map-1450-design.md, errata E2; the header's THE --job MODE says what it runs and what it names)
# job_ok <id> — the byte-semantic charset test for the typed id ([a-z0-9-]+, never empty, never a leading dash: the basename_ok idiom, whole-string tr -cd so a newline cannot slip through).
job_ok() {
  case $1 in '' | -*) return 1 ;; esac   # JOBOK
  [ "$(printf '%s' "$1" | LC_ALL=C tr -cd 'a-z0-9-')" = "$1" ]   # JOBOK
}
# job_rows — one `<workflow file name><TAB><id><TAB><first line><TAB><last line>` per job of every in-scope (PR-triggered) workflow, read by the census's own JOBPROG. The caller is at the root.
job_rows() {
  pr_workflows | while IFS= read -r _jw; do
    case $_jw in '!'*) continue ;; esac   # JOBROWS
    LC_ALL=C awk "$JOBPROG" "$_jw" | JMWF=${_jw##*/} awk -F'\t' '$1 != "@needs" && $1 != "@matrix" && $1 != "!" { print ENVIRON["JMWF"] "\t" $0 }'   # JOBROWS
  done
}
# job_gate — the typed id must name a job of an in-scope workflow, else rc 2 and the job list (the map's rows, or the live jobs when there is no map). Sets JOB_WF. Runs in the main shell, never in a substitution (its exit must end the run).
job_gate() {
  JOB_WF=""
  [ "$JOB_LIST" -eq 1 ] || JOB_WF=$(job_rows | JBID=$JOB awk -F'\t' '$2 == ENVIRON["JBID"] { print $1; exit }')   # JOBGATE
  [ -z "$JOB_WF" ] || return 0   # JOBUNK
  _jg_why="no such job: $JOB"; [ "$JOB_LIST" -eq 0 ] || _jg_why="no job id given"   # JOBWHY
  printf 'prepush --job: %s; the jobs are:\n' "$_jg_why"
  if [ -f "$JM_MAP" ]; then LC_ALL=C awk -F'\t' '/^#/ || /^[ \t]*$/ { next } { print $1 " " $2 " " $3 }' "$JM_MAP"   # JOBLIST
  else job_rows | awk -F'\t' '{ print $1 " " $2 " -" }'; fi   # JOBLIST
  exit 2
}
# jb_ci <what> <reason> — one CI-only item: printed, counted and its reason kept for the verdict. A step the lane cannot run is NAMED, never dropped.
jb_ci() { JB_CIO=$((JB_CIO+1)); JB_WHY="${JB_WHY:+$JB_WHY; }$2"; printf 'CI-ONLY: %s — %s\n' "$1" "$2"; }   # JOBCIONLY
# jb_budget <basename> — the heavy row's budget-s, else HCEIL.
jb_budget() {
  _jb_bg=$(JBB=$1 awk -F'\t' '$1 == ENVIRON["JBB"] && $2 == "heavy" && $6 ~ /^[0-9]+$/ { print $6; exit }' "$WORK/twins.ok")   # JOBBUD
  printf '%s' "${_jb_bg:-$HCEIL}"
}
# jb_hasbud <basename> — 0 when a heavy row with a numeric budget-s names it (--slow runs only those; any other heavy line is named, not run).
jb_hasbud() { JBB=$1 awk -F'\t' '$1 == ENVIRON["JBB"] && $2 == "heavy" && $6 ~ /^[0-9]+$/ { f = 1 } END { exit !f }' "$WORK/twins.ok"; }   # JOBHASBUD
# jb_heavy <basename> <argv> <ceiling> — one heavy-bucket invocation, as --slow runs it: behind the heavy-arm lock and the memory floor.
jb_heavy() {
  hl_need heavy || return 0   # JOBHEAVY
  heavy_allowed "$1" || return 0   # JOBHEAVY
  exec_check heavy "$1" "$2" 0 "$3"   # JOBHEAVY
}
# jb_exec <bucket> <basename> <argv> — one derived line of the job, run plain (CI runs it plain): a heavy line behind the lock under its budget, a selftest line under SELFCEIL, the rest under CEIL.
jb_exec() {
  if [ "$1" = heavy ] || is_heavy_row "$2"; then
    if jb_hasbud "$2"; then jb_heavy "$2" "$3" "$(jb_budget "$2")"   # JOBHEAVYX
    else jb_ci "$2" "a heavy invocation with no heavy row and no measured budget: --slow names it and never runs it"; fi   # JOBNOBUD
  elif [ "$1" = selftest ]; then hl_need core-live || return 0; exec_check core-live "$2" "$3" 0 "$SELFCEIL"   # JOBSELFC
  else hl_need core-live || return 0; exec_check core-live "$2" "$3" 0 "$CEIL"; fi   # JOBLIVE
}
# jb_ctx <line> — the grammar reason of the nearest context line of the job at or before <line> (a block scalar's context line is its first line).
jb_ctx() {
  _jb_cr=$(JBID=$_jb_id LN=$1 awk -F'\t' '$1 == "context" && $2 == ENVIRON["JBID"] && $3 + 0 <= ENVIRON["LN"] + 0 { r = $5 } END { print r }' "$WORK/derive.out")   # JOBCTX
  printf '%s' "${_jb_cr:-outside the lane grammar}"
}
# jb_twin <line> <basename> — run the FIRST twin row whose ci-shape is on that line of ci.yml (the census accounts the mention by the same shape test, and only its first matching row).
jb_twin() {
  [ "$_jb_ph" -eq 0 ] || return 0   # JOBPH
  _jb_tl=$(sed -n "${1}p" "$ROOT/$_jb_ci")
  while IFS= read -r _jb_tr <&5; do
    [ "$(fld 2 "$_jb_tr")" = twin ] && [ "$(fld 1 "$_jb_tr")" = "$2" ] || continue
    case $_jb_tl in *"$(fld 3 "$_jb_tr")"*) run_twin_row "$_jb_tr"; return 0 ;; esac   # JOBTWIN
  done 5< "$WORK/twins.ok"
}
# JBKPROG — two files: the job's mention lines, then the workflow. Prints how many of the job's steps carry no conformance/ mention (the steps the scanner cannot see: a gh call, a uses: action, a scripts/ call). A step starts at a `- ` at the first step indent under `steps:`.
# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
JBKPROG='
FNR==NR { M[$1]=1; next }
{ l=$0; sub(/\r$/,"",l); t=l; sub(/^[ \t]+/,"",t)
  if (FNR < ENVIRON["JBF"] + 0 || FNR > ENVIRON["JBL"] + 0 || t == "" || substr(t,1,1) == "#") next
  i=length(l)-length(t)
  if (t ~ /^steps:/) { ins=1; sd=-1; next }   # JKSTEPS
  if (!ins) next
  if (sd >= 0 && i <= sd && t !~ /^-/) { ins=0; next }   # JKEND
  if (t ~ /^-/ && (sd < 0 || i == sd)) { sd=i; n++; cur=n }   # JKSTEP
  if ((FNR in M) && cur && !(cur in H)) { H[cur]=1; hit++ } }   # JKHIT
END { print n - hit }
'
# jb_foot — add this job's count of steps that name no conformance script to JB_NC (printed once, at the end of the run).
jb_foot() {
  _jb_kc=$(JBF=$_jf JBL=$_jl LC_ALL=C awk "$JBKPROG" "$WORK/jb.m" "$ROOT/$_jb_ci")   # JOBFOOT
  case $_jb_kc in ''|*[!0-9]*) _jb_kc=0; unv "step count unreadable" ;; esac   # JOBFOOTNUM
  JB_NC=$(( ${JB_NC:-0} + _jb_kc ))
}
# jb_mapchk — the map row just read for <_jb_id> (label _jb_lab). A map that is a symlink or not a regular file is never read as a map (UNVERIFIED). On a kit tree (golden-path.yml present) a missing or unreadable map, no row for the job, or a label outside job|partial|ci-only is UNVERIFIED too, never a silent no-label; off a kit tree there is no map to hold the job to.
jb_mapchk() {
  if [ -L "$JM_MAP" ] || { [ -e "$JM_MAP" ] && [ ! -f "$JM_MAP" ]; }; then unv "the job map $JM_MAP is a symlink or not a regular file"; return 0; fi   # JOBMAPSYM
  [ -f .github/workflows/golden-path.yml ] || return 0   # JOBKIT
  if [ ! -f "$JM_MAP" ] || [ ! -r "$JM_MAP" ]; then unv "the job map $JM_MAP is missing or unreadable on a kit tree"; return 0; fi   # JOBMAPGONE
  case $_jb_lab in job|partial|ci-only) ;; *) unv "the job map has no usable row for $_jb_id (no row, or a label outside job, partial, ci-only)" ;; esac   # JOBMAPLAB
  return 0
}
# jb_aa — the guard-battery shard's unsharded arm: the derived agent-autonomy invocation(s), each under the heavy row's budget; none derived is named, never a silent pass.
jb_aa() {
  _jb_an=0
  while IFS="$TAB" read -r _jb_hb _jb_ha <&6; do
    [ "$_jb_hb" = agent-autonomy ] || continue
    _jb_an=$((_jb_an+1)); jb_heavy agent-autonomy "$_jb_ha" "$(jb_budget agent-autonomy)"
  done 6< "$WORK/q.heavy"
  [ "$_jb_an" -gt 0 ] || jb_ci "$_jb_id" "no derived agent-autonomy invocation in this tree, so the guard-battery arm has nothing to run"   # JOBAA
}
# jb_join — a join runs each need named <id>-<digits> as a job of its own (its legs) and names every other need CI-ONLY.
jb_join() {
  LC_ALL=C awk "$JOBPROG" "$ROOT/$_jb_ci" | JBID=$_jb_id awk -F'\t' '$1 == "@needs" && $2 == ENVIRON["JBID"] { print $3 }' > "$WORK/jb.n"   # JOBNEEDS
  _jb_jid=$_jb_id
  while IFS= read -r _jb_nd <&6; do
    case $_jb_nd in ''|*[!A-Za-z0-9_-]*) jb_ci "(a need with an unreadable name)" "a need of the join $_jb_jid is outside [A-Za-z0-9_-]+, so it is neither named nor run"; continue ;; esac   # JOBNEEDCS
    _jb_sx=${_jb_nd#"$_jb_jid"-}
    if [ "$_jb_sx" != "$_jb_nd" ] && [ -n "$_jb_sx" ] && [ -z "$(printf '%s' "$_jb_sx" | tr -d '0-9')" ]; then   # JOBLEG
      note "join $_jb_jid: its leg $_jb_nd"; job_one "$_jb_nd" leg
    else jb_ci "$_jb_nd" "a need of the join $_jb_jid that is not one of its legs (it is a job of its own: --job $_jb_nd)"; fi
  done 6< "$WORK/jb.n"
}
# job_one <id> <root|leg> — one job of ci.yml: its map label, its derived lines, the CI-only mentions in its line range, and (a matrix job) its unsharded arm or (a join) its legs.
job_one() {
  _jb_id=$1; _jb_leg=$2
  _jb_m=$(JBID=$_jb_id LC_ALL=C awk -F'\t' '$1 !~ /^#/ && $2 == ENVIRON["JBID"] { print $3 "\t" $4; exit }' "$JM_MAP" 2>/dev/null) || _jb_m=""   # JOBMAPROW
  _jb_lab=${_jb_m%%"$TAB"*}; _jb_why=${_jb_m#*"$TAB"}
  jb_mapchk   # JOBMAPCHK
  if [ "$_jb_leg" = root ] && [ "$JOB_WF" != "${CI_DEFAULT##*/}" ]; then   # JOBNOTCI
    jb_ci "$_jb_id" "${_jb_why:-a job of $JOB_WF, which the lane does not derive}"; return 0
  fi
  _jb_r=$(LC_ALL=C awk "$JOBPROG" "$ROOT/$_jb_ci" | JBID=$_jb_id awk -F'\t' '$1 == ENVIRON["JBID"] { print $2 "\t" $3; exit }')   # JOBRANGE
  _jf=${_jb_r%%"$TAB"*}; _jl=${_jb_r#*"$TAB"}
  { echo '# seeded'; cat "$WORK/twins.ok"; } > "$WORK/jb.twins"
  LC_ALL=C awk "$CENPROG" "$WORK/jb.twins" "$WORK/derive.out" "$ROOT/$_jb_ci" > "$WORK/jb.c" || :   # JOBCEN
  { printf '0\t-\tseed\n'; JBF=$_jf JBL=$_jl awk -F'\t' '$1 ~ /^[0-9]+$/ && $1 + 0 >= ENVIRON["JBF"] + 0 && $1 + 0 <= ENVIRON["JBL"] + 0' "$WORK/jb.c"; } > "$WORK/jb.m"   # JOBMENT
  jb_foot
  _jb_sa=""
  for _jb_p in $SHARD_ARMS; do [ "${_jb_p%%=*}" != "$_jb_id" ] || _jb_sa=${_jb_p#*=}; done   # JOBARM
  if [ -z "$_jb_sa" ] && LC_ALL=C awk "$JOBPROG" "$ROOT/$_jb_ci" | JBID=$_jb_id awk -F'\t' '$1 == "@matrix" && $2 == ENVIRON["JBID"] { f = 1 } END { exit !f }'; then _jb_sa=none; fi   # JOBMATRIX
  case $_jb_lab in partial|ci-only) [ -z "$_jb_sa" ] || jb_ci "$_jb_id" "$_jb_why" ;; esac   # JOBSHLAB
  if [ -n "$_jb_sa" ]; then
    case $_jb_sa in
      selftests) local_defer_scan; selftest_arm; jb_ci "$_jb_id" "the untouched selftests and both hermetic faces are CI-only; only the touched selftests ran" ;;   # JOBSELFCI
      green-on-clone) jb_heavy green-on-clone '' "$HCEIL" ;;
      agent-autonomy) jb_aa ;;
      manual:*) jb_ci "$_jb_id" "a matrix shard with no lane arm; run the whole check by hand, with no --shard operand: sh conformance/$(printf '%s' "${_jb_sa#manual:}" | tr + ' ') (a person, or CI; refused for agents in a dev clone)" ;;
      *) jb_ci "$_jb_id" "a matrix shard with no unsharded arm in SHARD_ARMS" ;;
    esac   # JOBSHARD
    return 0
  fi
  case $_jb_lab in partial|ci-only) jb_ci "$_jb_id" "$_jb_why" ;; esac   # JOBMAPCI
  while IFS= read -r _jb_l <&3; do
    case $_jb_l in '#'*|"context$TAB"*) continue ;; esac
    [ "$(fld 2 "$_jb_l")" = "$_jb_id" ] || continue   # JOBFILTER
    jb_exec "${_jb_l%%"$TAB"*}" "$(fld 4 "$_jb_l")" "$(fld 5 "$_jb_l")"
  done 3< "$WORK/derive.out"
  while IFS="$TAB" read -r _jb_n _jb_bn _jb_k <&4; do
    case $_jb_k in
      twin:*) jb_twin "$_jb_n" "$_jb_bn" ;;
      exclude:*|ci-copy:*) jb_ci "$_jb_bn (line $_jb_n)" "${_jb_k#*:}" ;;
      UNACCOUNTED) jb_ci "$_jb_bn (line $_jb_n)" "$(jb_ctx "$_jb_n")" ;;
    esac   # JOBMENTS
  done 4< "$WORK/jb.m"
  case $_jb_why in aggregator*) if [ "$_jb_leg" = root ]; then jb_join; fi ;; esac   # JOBJOIN
  return 0
}
# run_job <ci-file> — --job: run_lane calls it after split_buckets (so derive.out, twins.ok and q.heavy are read), then releases the heavy lock and prints the verdict.
run_job() {
  _jb_ci=$1; JB_CIO=0; JB_WHY=""; JB_NC=""; _jb_ph=0
  twin_ph_init || _jb_ph=1   # JOBPH
  note "job: $JOB ($JOB_WF)"   # JOBHEAD
  job_one "$JOB" root
  [ -z "$JB_NC" ] || note "not a conformance step (not run, not graded here): $JB_NC"   # JOBNC
}
# job_verdict — the last line of a --job run, never PARITY-CORE: UNVERIFIED (a precondition or a crash) · RED (a failing unit) · UNVERIFIED (nothing ran) · PARTIAL (something is CI-only; never a PASS) · PASS. --best-effort moves the rc, never the word.
job_verdict() {
  _jv_rc=1; _jv_w=UNVERIFIED
  [ "$TN" -eq 0 ] || jb_ci "twin" "$TN board-bound twin(s) NOT ENFORCED locally — CI binds them"   # JOBVTN
  [ "$SELF_NE" -eq 0 ] || jb_ci "touched selftest" "$SELF_NE touched selftest(s) NOT ENFORCED locally — CI binds them: $SELF_NE_LIST"   # JOBVSNE
  if [ -n "$UNV" ] || [ "$CRASH" -gt 0 ]; then
    _jv_r=$UNV; [ "$CRASH" -eq 0 ] || _jv_r="${UNV:+$UNV; plus }$CRASH unit(s) crashed: $CRASH_LIST"   # JOBVCRASH
    _jv="PARITY-JOB $JOB: UNVERIFIED ($_jv_r)"   # JOBVUNV
  elif [ "$FAILS" -gt 0 ]; then _jv="PARITY-JOB $JOB: RED ($FAILS failing unit(s))"; _jv_w=FAIL   # JOBVRED
  elif [ "$RAN" -eq 0 ] && [ "$JB_CIO" -eq 0 ]; then _jv="PARITY-JOB $JOB: UNVERIFIED (nothing ran: no step of the job is derived)"   # JOBVNONE
  elif [ "$JB_CIO" -gt 0 ]; then _jv="PARITY-JOB $JOB: PARTIAL ($((RAN - TN)) run green; $JB_CIO CI-only: $JB_WHY)"   # JOBVPART
  else _jv="PARITY-JOB $JOB: PASS"; _jv_rc=0; _jv_w=OK; fi   # JOBVPASS
  if [ "$_jv_w" = OK ]; then
    _jv_q=""; [ "${JB_NC:-0}" -eq 0 ] || _jv_q="$JB_NC step(s) name no conformance script: not run here"   # JOBVCEIL
    [ "$CRR_N" -eq 0 ] || _jv_q="${_jv_q:+$_jv_q; }$CRR_N unit(s) crashed and passed on one serial re-run: $CRR_LIST"   # JOBVCRR
    [ -z "$_jv_q" ] || _jv="$_jv ($_jv_q)"
  elif [ "$CRT_N" -gt 0 ]; then _jv="${_jv%)}; $CRT_N crash re-run(s): $CRT_LIST)"; fi   # JOBVCRT
  printf '%s\n' "$_jv"
  [ "$BEST" -eq 0 ] || _jv_rc=0   # JOBVBEST
  rl_end "$_jv_w" "$_jv_rc"
  return "$_jv_rc"
}

# ---- PREPUSH-BATTERY-CHANGE-SCOPED (design §3.1/§3.2; amends C11 per R-C11) --------------------
# expected times — MEASURED 2026-09-27 on the owner's dev machine (TRACKER-DRIFT-SCHEDULED-WIRING);
# estimates, never a budget or gate.
ET_CLAIMS="~29m (local; ~1m in CI)"; ET_NONVAC="~1m"; ET_GOC="~27m"; ET_BOARD="~2m"

# printable_safe <s> — true if <s> is safe to echo verbatim (printable ASCII, no control bytes).
# Used ONLY to decide whether a REJECTED non-vacuity basename may be named in a skip line — R-C11
# condition 1 forbids ever forwarding it, but naming it in a note is not forwarding it.
printable_safe() { printf '%s' "$1" | LC_ALL=C grep -qx '[ -~]*'; }

# basename_ok <s> — the ONE byte-semantic charset predicate for a conformance/*.sh basename (S1,
# security fix), used at EVERY site that judges it: the derivation, the run-time re-check, and the
# typed --non-vacuity flag. A shell `case` glob class like `[!a-z0-9.-]*` is LOCALE-DEPENDENT — under
# a UTF-8 locale (e.g. LANG=en_US.UTF-8 on macOS /bin/sh, bash 3.2) it passes multi-byte characters
# (é, ß, a curly-quote) that a byte-semantic reader (dash, or the same check under LC_ALL=C) would
# reject, so the run-time behaviour of the derivation and the flag disagreed with each other on
# exactly those inputs. `LC_ALL=C grep -qxE` is byte-semantic regardless of the caller's locale. The
# leading-dash and empty refusals are preserved: the first character class already excludes both.
# Both twins use the whole-string `tr -cd` form rather than `grep -qxE` because `grep -x` matches
# PER LINE — a value with an embedded newline (e.g. `printf 'ok\n;id x'`) would pass if any one of
# its lines matched the charset, letting a newline-smuggled payload reach a caller downstream
# (R-C11 c1 regression, security). `tr -cd` strips everything outside the charset from the WHOLE
# string (newline included, since it is not in either charset), so comparing the result back to the
# original `$1` refuses any input containing a byte the charset doesn't allow, anywhere in the
# string — including a newline. The leading-dash and empty refusals are preserved explicitly since
# `tr -cd` alone would accept a lone "-" or leading "-something" that's otherwise in-charset.
basename_ok() {
	case $1 in '' | -*) return 1 ;; esac
	[ "$(printf '%s' "$1" | LC_ALL=C tr -cd 'a-z0-9.-')" = "$1" ]
}
# base_ok <s> — the TWIN of basename_ok for --base's charset ([A-Za-z0-9._/-]+): same locale class,
# same byte-semantic fix, same rationale. Unlike basename_ok, base_ok's charset itself includes
# `-` with no first-character restriction, so only the empty refusal is added explicitly here.
base_ok() {
	[ -n "$1" ] || return 1
	[ "$(printf '%s' "$1" | LC_ALL=C tr -cd 'A-Za-z0-9._/-')" = "$1" ]
}

# warranted_derive — the CLOSED derivation of which Tier-2 arms THIS listing warrants (design §3.1).
# Writes $WORK/warranted (one `warranted: <arm>` line per arm, in the FIXED run order
# claims -> non-vacuity <b>.sh... (deduped, sorted) -> green-on-clone) and $WORK/skipped (one
# `skipped: <arm> — <reason> (expected ~<t>)` line per non-warranted arm). `exports`/`slow`/the
# container arm are NEVER derived here (R-C11 condition 6) — they keep their own recommendation
# lines below, unchanged, because they are CI's arms, never `--warranted`'s.
#
# Rules (design §3.1):
#   · non-vacuity <b>: an edited/untracked `conformance/<b>.sh` whose basename passes EXACTLY the
#     `--non-vacuity` flag's closed charset ([a-z0-9.-]+, non-empty, no leading dash — R-C11 cond.1)
#     AND is a `^check ` row's script target in conformance/verify.sh. A charset failure is skipped
#     and NEVER enters the registered-check test; a charset pass that is not a check row is skipped
#     naming the exit-2 the flag would hit today.
#   · green-on-clone: the listing touches conformance/ or scripts/, OR is not export-ignored-only
#     (the identical ci-classify-changes.sh --export-ignored-only test used below for --exports).
#   · claims: the listing touches conformance/claims.tsv, or an edited conformance/<x>.sh appears in
#     claims.tsv's field-3 verifier column (read for MATCHING only — never executed, R-C11 cond.2).
#   · docs-only ($DOCS_ONLY = true): nothing warranted; claims and green-on-clone are skipped
#     `— docs-only delta`.
#
# HONEST CEILING (design §6): this is a PATH heuristic, not a guarantee. A diff can red a check it
# never touches (the #705 cross-slice N-3 collision was exactly that; CI is the backstop, not this
# derivation). The claims trigger follows edits to a VERIFIER, not a file a verifier merely reads
# (README, VERSION…) — CI's cf-claims covers those. The expected-time table is one machine's
# measurement, dated, and is never a budget or a gate.
warranted_derive() {
  : > "$WORK/warranted"; : > "$WORK/skipped"
  if [ "$DOCS_ONLY" = true ]; then
    printf 'skipped: claims — docs-only delta (expected %s)\n' "$ET_CLAIMS" >> "$WORK/skipped"
    printf 'skipped: green-on-clone — docs-only delta (expected %s)\n' "$ET_GOC" >> "$WORK/skipped"
    return 0
  fi

  # claims
  _cw=0
  rm -f "$WORK/.claims_matched"
  if grep -qx 'conformance/claims.tsv' "$WORK/listing"; then _cw=1
  else
    if [ -f conformance/claims.tsv ]; then
      # R-C11 c2 (matching only, never forwarded): the basename reaches awk through the ENVIRONMENT,
      # not `-v` — `-v name=value` backslash-DECODES its value (so a committed
      # `conformance/agent\055autonomy.sh` decoded to `conformance/agent-autonomy.sh` and false-matched
      # the real verifier). ENVIRON carries the raw string, no escape processing.
      sed -n 's|^conformance/\(.*\)\.sh$|\1|p' "$WORK/listing" | while IFS= read -r _cb; do
        if t="conformance/$_cb.sh" awk -F'\t' \
             'BEGIN{t=ENVIRON["t"]} !/^#/{n=split($3,a,/[ \t]+/); for(i=1;i<=n;i++) if(a[i]==t) f=1} END{exit !f}' \
             conformance/claims.tsv
        then : > "$WORK/.claims_matched"
        fi
      done
    fi
    if [ -f "$WORK/.claims_matched" ]; then _cw=1; fi
  fi
  if [ "$_cw" -eq 1 ]; then printf 'warranted: claims\n' >> "$WORK/warranted"
  else printf 'skipped: claims — the listing touches neither conformance/claims.tsv nor a verifier it names (expected %s)\n' "$ET_CLAIMS" >> "$WORK/skipped"
  fi

  # non-vacuity, one per edited/untracked conformance/*.sh basename, deduped + sorted
  sed -n 's|^conformance/\(.*\)\.sh$|\1|p' "$WORK/listing" | LC_ALL=C sort -u | while IFS= read -r _b; do
    if ! basename_ok "$_b"; then
      if printable_safe "$_b"; then _pb=$_b; else _pb='(unprintable)'; fi
      printf 'skipped: non-vacuity %s — basename outside the closed charset (expected %s)\n' "$_pb" "$ET_NONVAC" >> "$WORK/skipped"
      continue
    fi
    _vkrows=conformance/verify.sh   # SWAS-607: the kit-self rows live in verify-kitself.rows on a kit tree; both are the registry
    if [ -f conformance/verify-kitself.rows ]; then _vkrows="conformance/verify.sh conformance/verify-kitself.rows"; fi
    # shellcheck disable=SC2086
    if awk -v t="conformance/$_b.sh" \
         '$1=="check"{for(i=2;i<=NF;i++) if($i==t) f=1} END{exit !f}' \
         $_vkrows 2>/dev/null
    then printf 'warranted: non-vacuity %s.sh\n' "$_b" >> "$WORK/warranted"
    else printf 'skipped: non-vacuity %s — not a verify.sh check row (non-vacuity --only would exit 2) (expected %s)\n' "$_b" "$ET_NONVAC" >> "$WORK/skipped"
    fi
  done

  # green-on-clone
  if grep -qE '^(conformance/|scripts/)' "$WORK/listing"; then
    printf 'warranted: green-on-clone\n' >> "$WORK/warranted"
  elif [ -f conformance/ci-classify-changes.sh ] &&
       ! sh conformance/ci-classify-changes.sh --export-ignored-only "$WORK/listing" 2>/dev/null |
         grep -qx 'export_ignored_only=true'; then
    printf 'warranted: green-on-clone\n' >> "$WORK/warranted"
  else
    printf 'skipped: green-on-clone — the listing touches neither conformance/ nor scripts/, and is export-ignored-only (expected %s)\n' "$ET_GOC" >> "$WORK/skipped"
  fi
}

# print_warranted — the warranted-set announcement (R-C11 c3: printed ONCE, before the first arm
# runs). `reco()` and `run_warranted()` both need it; a shared, idempotent printer means neither
# duplicates the other's lines (design: "T1's reco lines already print it, so reuse them").
_WARRANTED_PRINTED=0
print_warranted() {
  [ "$_WARRANTED_PRINTED" -eq 0 ] || return 0
  _WARRANTED_PRINTED=1
  warranted_derive
  note "warranted (--warranted runs exactly this set, serially, in this order):"
  if [ -s "$WORK/warranted" ]; then
    while IFS= read -r _w; do note "  $_w"; done < "$WORK/warranted"
  else
    note "  none warranted by this listing"
  fi
  if [ -s "$WORK/skipped" ]; then
    while IFS= read -r _s; do note "  $_s"; done < "$WORK/skipped"
  fi
}

# heavy_busy <arm-note-name> — R-C11 c4, the concurrency guard. Refuses (over-denies) when `ps`
# cannot be read at all, and refuses when a process matching the CLOSED, fixed-string list below is
# found running and is NOT the lane itself or one of its own descendants (walked by ppid up to 1).
# An ANCESTOR of the lane that matches the closed list (e.g. `sh conformance/verify.sh --require`,
# which is exactly how CI's `check control` row runs this very selftest) is NOT a descendant, so it
# counts as busy and the arm is REFUSED — deliberately: an enclosing heavy arm really does hold
# memory the concurrency guard exists to protect, so ancestor-busy is over-deny BY DESIGN, not a bug.
# Prints only the PID and the lane's OWN literal for the matched name — never the raw command line —
# and never signals anything it finds (no `kill`, ever).
heavy_busy() {
  _hb_arm=$1
  _hb_lane=$$
  : > "$WORK/ps.raw"
  if ! ps -Ao pid=,ppid=,args= > "$WORK/ps.raw" 2>/dev/null || [ ! -s "$WORK/ps.raw" ]; then
    note "UNVERIFIED: cannot enumerate processes (ps) — the $_hb_arm arm is refused"
    unv "cannot enumerate processes for the concurrency guard"
    return 1
  fi
  while read -r _hb_pid _hb_ppid _hb_cmd; do
    case $_hb_pid in ''|*[!0-9]*) continue ;; esac
    case $_hb_ppid in ''|*[!0-9]*) continue ;; esac
    _hb_name=""
    case $_hb_cmd in
      *green-on-clone.sh*)  _hb_name="green-on-clone.sh" ;;
      *non-vacuity.sh*)     _hb_name="non-vacuity.sh" ;;
      *adopter-export*)     _hb_name="adopter-export" ;;
      *claims-registry.sh*) _hb_name="claims-registry.sh" ;;
    esac
    # R6: a fixed-string test, not a quoted-glob `case` pattern (`*"verify.sh --require"*`) — grep -qF
    # matches the two-word literal without relying on case's quote-inside-glob idiom. LC_ALL=C so a
    # locale-invalid byte elsewhere in a `ps` row (e.g. a stray non-UTF-8 byte in an unrelated
    # process's argv) cannot make grep fail to match the literal (security: under-deny).
    if [ -z "$_hb_name" ] && printf '%s' "$_hb_cmd" | LC_ALL=C grep -qF -- 'verify.sh --require'; then
      _hb_name="verify.sh --require"
    fi
    [ -n "$_hb_name" ] || continue
    # exclude the lane itself and its own descendants: walk the ppid chain up to pid 1.
    _hb_p=$_hb_pid; _hb_desc=0; _hb_hops=0
    while :; do
      [ "$_hb_p" != "$_hb_lane" ] || { _hb_desc=1; break; }
      [ "$_hb_p" != 1 ] || break
      _hb_hops=$((_hb_hops+1)); [ "$_hb_hops" -le 4096 ] || break   # a cycle-defence bound, never real
      _hb_np=$(LC_ALL=C awk -v p="$_hb_p" '$1==p{print $2; exit}' "$WORK/ps.raw")
      case $_hb_np in ''|*[!0-9]*) break ;; esac
      [ "$_hb_np" != "$_hb_p" ] || break
      _hb_p=$_hb_np
    done
    [ "$_hb_desc" -eq 0 ] || continue
    note "REFUSED: another heavy arm is running (pid $_hb_pid, $_hb_name) — the $_hb_arm arm is refused; re-run when it finishes"
    unv "another heavy arm is running"
    return 1
  done < "$WORK/ps.raw"
  return 0
}

# run_warranted — R-C11 c6/c3: with --warranted, run EXACTLY the derived set, serially, in the fixed
# order the derivation wrote it, each arm through exec_check/run_inv only (no new exec path). A red
# arm counts in FAILS and the next arm still runs (never `&`, never concurrent).
run_warranted() {
  [ "$WARRANTED" -eq 1 ] || return 0
  print_warranted
  # S2 (security fix, the one fail-open path): arms run with TMPDIR=$WORK, so an arm could APPEND to
  # $WORK/warranted mid-loop — a `while read … < file` loop that kept reading the live file would then
  # run MORE than print_warranted just printed. Snapshot the set into a shell variable BEFORE the first
  # arm runs, and iterate the SNAPSHOT via a heredoc (no subshell, so FAILS/UNV set inside the loop
  # still survive): never read a TMPDIR-exposed file again once a child has run. (Disclosure:
  # `run_heavy slow`'s `twins.ok`/`q.heavy` reads, and `$WORK/argv.log`'s post-arms display-only read
  # (~:1136 area), are the pre-existing same class — unchanged here.)
  [ -s "$WORK/warranted" ] || return 0
  _rw_snapshot=$(cat "$WORK/warranted")
  while IFS= read -r _w; do
    _arm=${_w#warranted: }
    case $_arm in
      claims)
        if cache_skip heavy claims-registry ''; then continue; fi
        hl_need warranted-claims || continue
        heavy_allowed warranted-claims || continue
        heavy_busy warranted-claims || continue
        exec_cached heavy claims-registry '' 0 "$HCEIL"
        ;;
      "non-vacuity "*)
        _nb=${_arm#non-vacuity }; _nb=${_nb%.sh}
        # defence in depth (T1 already filtered at derivation time): re-check the closed charset.
        if ! basename_ok "$_nb"; then
          note "UNVERIFIED: a warranted non-vacuity basename failed the closed charset on re-check — never forwarded: $_nb"
          unv "warranted non-vacuity basename outside the closed charset"
          continue
        fi
        if cache_skip heavy non-vacuity "--only $_nb.sh"; then continue; fi
        hl_need warranted-non-vacuity || continue
        heavy_allowed warranted-non-vacuity || continue
        heavy_busy warranted-non-vacuity || continue
        exec_cached heavy non-vacuity "--only $_nb.sh" 0 "$HCEIL"
        ;;
      green-on-clone)
        if cache_skip heavy green-on-clone ''; then continue; fi
        hl_need warranted-green-on-clone || continue
        heavy_allowed warranted-green-on-clone || continue
        heavy_busy warranted-green-on-clone || continue
        exec_cached heavy green-on-clone '' 0 "$HCEIL"
        ;;
      *)
        note "UNVERIFIED: an unrecognised warranted line is never executed: $_w"
        unv "unrecognised warranted line"
        ;;
    esac
  done <<RWEOF
$_rw_snapshot
RWEOF
}

# ===================================================================== TOUCHED READERS (SWAS-468)
# Design of record: docs/architecture/2026-10-28-prepush-touched-readers-468-design.md as amended by ...-468-delta.md (the reader scan is dropped:
# 232 of 232 checks read dynamically [M]). A new arm of the DEFAULT run, `touched-readers`: it fills a 300 s budget with the CI-derived checks,
# those with a RED HISTORY first, then the rest by measured time, and prints what did not run as a pasteable CI-ONLY block with each check's red
# cost. `--plan` prints the same selection and executes nothing. It adds NO capability: it only runs derived argv, through
# run_inv (the scrub, the dash shim, the ceiling). Everything below is its own section; run_timed, the orphan code and the heavy arms are untouched.
#   Fail-closed: no --derive output, an unreadable listing or a refused state dir makes the ARM UNVERIFIED. A check over its limit (max(120 s, 1.5 x its
#   measured time)) is LISTED CI-GRADED, never a FAIL. The red history LEARNS: `--refresh-times` ingests the recent failed CI steps (gh, read-only).
#   THE TIME TABLE: $HOME/.cache/sparkwright/prepush/<root-commit>/times.tsv (SWAS-903: moved from ~/.local/state), a cache and never evidence, six tab fields:
#   basename · argv · seconds · reds · source (local|ci|red) · epoch. A `red` row carries a failed-step count and the last-red epoch (counted for 30 days).
#   `@job` rows (name · wall s · timeout-minutes) and one `@green` row (job-seconds of the last green PR run) ride in the same columns.
#   A local row beats a CI row beats a built-in SEED row for the time; the red count is the max over all sources.
#   Children run with TMPDIR=$WORK, so everything the run loop reads AFTER its first child (the order, the table, the lists) lives in shell variables.
TR_BUDGET_DEFAULT=300
TR_CEIL_MIN=120
TR_UNKNOWN_S=30
TR_RED_S=2592000
# SWAS-840 (errata C1 of the local-parity design): a higher, printed cap on the arm. TR_CAP is a plain assignment (no environment or argv name; a selftest scales it in a lane COPY). The arm's effective
# cap (TR_CAPE) is max(TR_CAP, the fill budget), so a raised fill is never clipped. A NAMED reader (a derived check whose own script text, comment-stripped, names a listed path literally) starts
# regardless of the fill and of its measured time while its prediction fits the cap left; every unit is charged against the cap with the measured wall, and no unit starts past it.
TR_CAP=600
TR_TIMES=""; TR_BUDGET=300; TR_CAPE=600; TR_TAB=""; TR_ORD=""; TR_HV=""; TR_CX=""; TR_CXJ=""; TR_TJ=""; TR_CIL=""
TS_T=0; TR_RUNN=0; TR_USED=0; TR_CIN=0
L_SEC=""; L_RED=0; L_SRC=""
PLAN=0
NL='
'

# shellcheck disable=SC2016  # the awk program is DATA: nothing in it may expand in the shell.
TRTAB='
BEGIN { OFS = "\t" }
FILENAME == SEEDF { k = $1 SUBSEP $2; keys[k] = 1; kb[k] = $1; ka[k] = $2; ssec[k] = $3; sred[k] = $4; next }
$1 ~ /^@/ { if ($1 == "@reader-k" && NOW - $6 > REDS) next; mk = $1 SUBSEP $2; mrow[mk] = $3 OFS $4 OFS $5; mb[mk] = $1; mn[mk] = $2; next }
{ k = $1 SUBSEP $2; keys[k] = 1; kb[k] = $1; ka[k] = $2
  if ($5 == "local") { if (!(k in lsec) || $3 + 0 > lsec[k]) lsec[k] = $3 + 0; if ($4 + 0 > lred[k]) lred[k] = $4 + 0 }
  else if ($5 == "ci") { csec[k] = $3 + 0; cred[k] = $4 + 0 }
  else if ($5 == "red") { if (NOW - $6 <= REDS && $4 + 0 > rrd[k]) rrd[k] = $4 + 0 } }
END {
  for (k in keys) {
    if (k in lsec) { sec = lsec[k]; src = "local" }
    else if (k in csec) { sec = csec[k]; src = "ci" }
    else if (k in ssec) { sec = ssec[k]; src = "seed" }
    else { sec = ""; src = "red" }
    red = 0; if ((k in cred) && cred[k] > red) red = cred[k]; if ((k in sred) && sred[k] + 0 > red) red = sred[k] + 0; if ((k in lred) && lred[k] > red) red = lred[k]; if ((k in rrd) && rrd[k] > red) red = rrd[k]
    print kb[k], ka[k], (sec == "" ? "" : int(sec)), red, src }
  for (mk in mrow) print mb[mk], mn[mk], mrow[mk] }
'
# shellcheck disable=SC2016
TRNAMES='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function unq(s) { gsub(/^["\047]|["\047]$/, "", s); return s }
function ind(s) { match(s, /[^ ]/); return RSTART - 1 }
/^jobs:/ { injobs = 1; next }
!injobs { next }
{ i = ind($0); t = trim($0) }
inb && (t == "" || i > rind) { if (t != "") print "S\t" NR "\t" cur; next }
{ inb = 0 }
i == 2 && t ~ /^[A-Za-z0-9_-]+:$/ { job = substr(t, 1, length(t) - 1); jd[job] = job; next }
i == 4 && t ~ /^name:/ { v = trim(substr(t, 6)); jd[job] = unq(v); next }
i == 4 && t ~ /^timeout-minutes:/ { jt[job] = trim(substr(t, 17)) + 0; next }
t ~ /^-( |$)/ { cur = ""; sind = i + 2 }
{ u = t; sub(/^- /, "", u) }
u ~ /^name:/ && (t ~ /^- / ? i + 2 : i) == sind { cur = unq(trim(substr(u, 6))) }
u ~ /^run:/ { print "S\t" NR "\t" cur; if (trim(substr(u, 5)) ~ /^[|>][-+]?$/) { inb = 1; rind = (t ~ /^- / ? i + 2 : i) } }
END { for (j in jd) print "J\t" j "\t" jd[j] "\t" jt[j] + 0 }
'
# the built-in SEED rows: a first cut from the design's measured table (basename, argv, seconds, reds30). A local or CI row replaces them.
tr_seed() {
  printf 'agent-autonomy\t--selftest\t129\t2\n'
  printf 'prepush-lane\t--census\t21\t2\n'
  printf 'citation-live\t\t10\t0\n'
  printf 'conformance-mass-budget\t\t48\t0\n'
  # SWAS-930: ci-gates --selftest, ~124 s standalone [M, n=1, idle Mac, SWAS-903] so its ceiling is 1.5x (186 s) and it runs to its end marker; reds30 0 (a CI red row raises it by the max rule).
  # Revisit: re-measure when ci-gates' _ST_SECTIONS change, or when a CI-GRADED ceiling row for it appears on any core (a killed run records no local row).
  printf 'ci-gates\t--selftest\t124\t0\n'
}

# ---- the time table --------------------------------------------------------------------------------
tr_refuse() { note "times: refused — $1"; unv "touched-readers: the state dir is refused ($1)"; return 1; }
# tr_state — sets TR_TIMES (a path, or empty = no persisted table); rc 1 = the state dir was refused (UNV set). The --warranted cache's leaf rules.
tr_state() {
  TR_TIMES=""
  if [ "${PREPUSH_NO_CACHE-}" = 1 ]; then note "times: no persisted table (PREPUSH_NO_CACHE=1); seed rows only"; return 0; fi
  case ${HOME-} in /?*) ;; *) tr_refuse "HOME is unset or not absolute"; return 1 ;; esac
  _r0=$(git rev-list --max-parents=0 HEAD 2>/dev/null | sed -n 1p)
  case $_r0 in ''|*[!0-9a-f]*) tr_refuse "no root commit"; return 1 ;; esac
  _sd=$HOME/.cache/sparkwright/prepush/$_r0   # SWAS-903: the times table is a cache and never evidence, so it lives under ~/.cache (writable in the agent sandbox)
  if [ ! -e "$_sd" ] && [ ! -L "$_sd" ]; then ( umask 077; mkdir -p "$_sd" ) 2>/dev/null || { tr_refuse "the state dir cannot be created"; return 1; }; fi
  _ls=$(ls -ld "$_sd" 2>/dev/null) || { tr_refuse "the state dir cannot be inspected"; return 1; }
  case ${_ls%% *} in d????[!w]??[!w]*) ;; *) tr_refuse "the state dir is not a plain directory, or is group/world-writable"; return 1 ;; esac
  _own=$(ls -ldn "$_sd" 2>/dev/null | LC_ALL=C awk '{ print $3 }'); _me=$(id -u 2>/dev/null) || _me=""
  if [ -z "$_me" ] || [ "$_own" != "$_me" ]; then tr_refuse "the state dir is not owned by the current user"; return 1; fi
  if [ ! -r "$_sd" ] || [ ! -w "$_sd" ] || [ ! -x "$_sd" ]; then tr_refuse "the state dir is unreadable"; return 1; fi
  if [ -e "$_sd/times.tsv" ] || [ -L "$_sd/times.tsv" ]; then
    if [ ! -f "$_sd/times.tsv" ] || [ -L "$_sd/times.tsv" ] || [ ! -r "$_sd/times.tsv" ]; then tr_refuse "times.tsv is not a readable regular file"; return 1; fi
  fi
  TR_TIMES=$_sd/times.tsv
  note "times: state $_sd (a cache, never evidence)"
}
# tr_times_init — merge the seed rows with the persisted table into $WORK/tr.tab: basename argv seconds reds30 source stale.
tr_times_init() {
  tr_state || return 1
  tr_seed > "$WORK/tr.seed"
  _tf=/dev/null; if [ -n "$TR_TIMES" ] && [ -f "$TR_TIMES" ]; then _tf=$TR_TIMES; fi
  TR_TAB=$(LC_ALL=C awk -F'\t' -v SEEDF="$WORK/tr.seed" -v NOW="$(date +%s)" -v REDS="$TR_RED_S" "$TRTAB" "$WORK/tr.seed" "$_tf" 2>/dev/null) ||
    { unv "touched-readers: the time table cannot be read"; return 1; }
}
# tr_look <basename> <argv> — sets L_SEC (empty = unknown) L_RED L_SRC from the merged table (a variable, see the section header).
tr_look() {
  _lk=$(B=$1 A=$2 LC_ALL=C awk -F'\t' '$1 == ENVIRON["B"] && $2 == ENVIRON["A"] { print $3 "\t" $4 "\t" $5; exit }' <<EOF
$TR_TAB
EOF
  ) || _lk=""
  L_SEC=""; L_RED=0; L_SRC=""
  [ -n "$_lk" ] || return 0
  L_SEC=$(fld 1 "$_lk"); L_RED=$(fld 2 "$_lk"); L_SRC=$(fld 3 "$_lk")
  case $L_SEC in ''|*[!0-9]*) L_SEC="" ;; esac
  case $L_RED in ''|*[!0-9]*) L_RED=0 ;; esac
}
# tr_record <basename> <argv> <seconds> — append a local row, keep the last 3 local rows per check (the max of them is the time used).
tr_record() {
  [ -n "$TR_TIMES" ] || return 0
  _rt=$(mktemp "$TR_TIMES.XXXXXX") || return 0
  { if [ -f "$TR_TIMES" ]; then cat "$TR_TIMES"; fi; printf '%s\t%s\t%s\t0\tlocal\t%s\n' "$1" "$2" "$3" "$(date +%s)"; } |
    LC_ALL=C awk -F'\t' '{ row[NR] = $0; k = $1 SUBSEP $2; if ($5 == "local") tot[k]++ }
      END { for (r = 1; r <= NR; r++) { split(row[r], f, "\t"); k = f[1] SUBSEP f[2]
              if (f[5] == "local") { idx[k]++; if (tot[k] - idx[k] >= 3) continue }
              print row[r] } }' > "$_rt" 2>/dev/null
  if [ -s "$_rt" ] && mv -f "$_rt" "$TR_TIMES" 2>/dev/null; then :; else rm -f "$_rt" 2>/dev/null; fi
  return 0
}
# tr_rewrite <tag> <key> <blob|-> — SWAS-868: replace (blob) or remove (`-`) the ONE local row for a tag and key; every other row is kept (mktemp + mv, as tr_record). The @pool-k lifecycle needs it: tr_record only appends.
tr_rewrite() {
  [ -n "$TR_TIMES" ] || return 0
  _rw=$(mktemp "$TR_TIMES.XXXXXX") || return 0
  if ! { if [ -f "$TR_TIMES" ]; then cat "$TR_TIMES"; fi; } | T=$1 K=$2 LC_ALL=C awk -F'\t' '!($1 == ENVIRON["T"] && $2 == ENVIRON["K"])' > "$_rw" 2>/dev/null; then rm -f "$_rw" 2>/dev/null; return 0; fi
  [ "$3" = - ] || printf '%s\t%s\t%s\t0\tlocal\t%s\n' "$1" "$2" "$3" "$(date +%s)" >> "$_rw"
  if mv -f "$_rw" "$TR_TIMES" 2>/dev/null; then :; else rm -f "$_rw" 2>/dev/null; fi
  return 0
}
# tr_pk_blob <key> — the blob of the @pool-k row for a key, from the merged table; a value that is not 40 or 64 hex digits (the blob sits in the seconds field, which tr_look would drop as a non-number) reads as no row.
tr_pk_blob() {
  _pk=$(K=$1 LC_ALL=C awk -F'\t' '$1 == "@pool-k" && $2 == ENVIRON["K"] { print $3; exit }' <<EOF
$TR_TAB
EOF
  ) || _pk=""
  case $_pk in
    *[!0-9a-f]*) _pk="" ;;
  esac
  case ${#_pk} in 40|64) ;; *) _pk="" ;; esac
  printf '%s' "$_pk"
}
# tr_cost <job> — the red cost, from the table: the job's measured wall until it reds and the job-minutes of the last green full PR run.
tr_cost() {
  _cs=""; tr_look @job "$1"; _jw=$L_SEC; tr_look @green all; _gs=$L_SEC
  [ -z "$_jw" ] || _cs="~$(( (_jw + 30) / 60 )) min to red"
  [ -z "$_gs" ] || _cs="${_cs:+$_cs · }~$(( (_gs + 30) / 60 )) job-min per red"
  if [ -z "$_cs" ]; then printf 'cost unmeasured'; else printf '%s [M]' "$_cs"; fi
}
tr_ci() {   # tr_ci <label> <job> <why> — one CI-GRADED line for the paste block
  TR_CIL="$TR_CIL$(printf 'CI-GRADED: %s (%s · %s)' "$1" "$3" "$(tr_cost "$2")")$NL"; TR_CIN=$((TR_CIN+1))
}

# ---- selection, order, run -------------------------------------------------------------------------
# tr_select <listing> — walk $WORK/derive.out: the runnable candidates become TR_ORD (11 tab fields: tier · key · label · basename · argv · job ·
# seconds · reds · source · named-reader flag · floor flag, sorted), the heavy ones TR_HV, one row per context job TR_CX, every candidate's job TR_TJ. All variables: see the section header.
tr_select() {
  _sl=$1; _rec=""; TR_HV=""; TR_CX=""; TR_CXJ=""; TR_TJ=""; _seen=$NL
  TS_T=0
  # the literal names a NAMED reader may mention (SWAS-840): each listed path, and the basename of a listed conformance/ or scripts/ path. Kept in a shell VARIABLE and matched through the
  # environment (the st_named idiom): nothing read after the first child lives in $WORK. DISCLOSED ceilings of the rule: a name reached through a variable is not found, and a name that sits
  # after a `#` inside an expansion or a string (`${x#…}`, "a # b") is comment-stripped and under-matches; CI grades both.
  _pat=""
  while IFS= read -r _tp; do
    [ -n "$_tp" ] || continue
    _pat="$_pat$_tp$NL"
    case $_tp in conformance/*|scripts/*) _pat="$_pat${_tp##*/}$NL" ;; esac
  done < "$_sl"
  while IFS= read -r _l <&8; do
    case $_l in '#'*|'') continue ;; esac
    _bk=${_l%%"$TAB"*}; _job=$(fld 2 "$_l")
    if [ "$_bk" = context ]; then
      case $TR_CXJ in *"$NL$_job$NL"*) ;; *) TR_CXJ="$TR_CXJ$NL$_job$NL"; TR_CX="$TR_CX$_job$TAB$(fld 3 "$_l")$TAB$(fld 5 "$_l")$NL" ;; esac
      TR_TJ="$TR_TJ$_job$NL"
      continue
    fi
    _b=$(fld 4 "$_l"); _a=$(fld 5 "$_l"); _lab="$_b${_a:+ $_a}"
    case $_seen in *"$NL$_lab$NL"*) continue ;; esac
    _seen="$_seen$_lab$NL"
    tr_look "$_b" "$_a"
    # a named reader killed at the cap leaves a floor (`@reader-k`, clamped to the cap, dropped by tr_times_init after 30 days): when it is above the time on record the next run predicts from it
    # and prints it as a floor (>=N s)
    _fl=0; _xs=$L_SEC; _xr=$L_RED; _xo=$L_SRC; tr_look @reader-k "$_lab"
    if [ -n "$L_SEC" ] && { [ -z "$_xs" ] || [ "$L_SEC" -gt "$_xs" ]; }; then _xs=$L_SEC; _fl=1; _xo=local; fi
    L_SEC=$_xs; L_RED=$_xr; L_SRC=$_xo
    # a basename-wide heavy twin row prices the bare battery, not this invocation: an EXACT-invocation time row within the budget lifts it (S7, design 3a)
    _hv=0; if [ "$_bk" = heavy ]; then _hv=1; elif is_heavy_row "$_b" && { [ -z "$L_SEC" ] || [ "$L_SEC" -gt "$TR_BUDGET" ]; }; then _hv=1; fi
    if [ "$_hv" -eq 1 ]; then TR_HV="$TR_HV$_lab$TAB$_job$NL"; continue; fi
    if [ "$_bk" = selftest ] && grep -qxF -e "conformance/$_b.sh" "$_sl"; then continue; fi
    if [ "$_b" = prepush-lane ] && [ "$_a" = --selftest ]; then tr_ci "$_lab" "$_job" "the lane's own selftest is long; it runs here when the lane is touched"; continue; fi
    [ -s "$_sl" ] || continue     # nothing listed: nothing to push, nothing to run
    TR_TJ="$TR_TJ$_job$NL"
    _nm=0
    if [ -f "conformance/$_b.sh" ] && sed 's/#.*//' "conformance/$_b.sh" | PAT=$_pat LC_ALL=C awk 'BEGIN { n = split(ENVIRON["PAT"], p, "\n") } { for (i = 1; i <= n; i++) if (p[i] != "" && index($0, p[i])) { f = 1; exit } } END { exit !f }'; then _nm=1; fi   # TRNAMED
    if [ "$L_RED" -ge 1 ]; then _tier=1; _key=$((100000 - L_RED))
    else _tier=2; _key=${L_SEC:-$TR_UNKNOWN_S}; fi
    TS_T=$((TS_T+1))
    _rec="$_rec$_tier$TAB$_key$TAB$_lab$TAB$_b$TAB$_a$TAB$_job$TAB$L_SEC$TAB$L_RED$TAB$L_SRC$TAB$_nm$TAB$_fl$NL"
  done 8< "$WORK/derive.out"
  TR_ORD=$(printf '%s' "$_rec" | LC_ALL=C sort -t "$TAB" -k1,1n -k2,2n -k3,3)
}
# tr_srcw <source> — the source of a time, in the words the over-cap line prints: measured (local, CI or a red row), seed or unmeasured.
tr_srcw() { case ${1-} in local|ci|red) printf measured ;; seed) printf seed ;; *) printf unmeasured ;; esac; }
# tr_exec — walk the order under the budget. A tier-1 (red history) check starts whatever its recorded time says (a forged row cannot push it out);
# any other starts only if its prediction fits what is left. The budget is charged with MEASURED wall, never with predictions.
# SWAS-840: every NAMED reader (field 10; not a red-history one, which keeps the tier-1 rule) takes the CAP path, never the fill: it starts while its prediction fits the cap left, its ceiling is cut to the
# cap left, and it is charged against the cap and not the fill, so it only ADDS units. Named readers keep their tier-2 ORDER (there is no tier ahead of red history). Tier 1 is exempt from the
# cap's prediction test (a forged time row must not push a red check out) and is cut only by its ceiling. Every unit is charged against the cap with the measured wall, no unit starts past it
# (or with a 0 s ceiling), and a unit's ceiling is cut to the cap left: the arm never runs past the cap.
# P2 WARNING: a longest-first reorder or a pool must not let named readers drain the cap ahead of the fill units; charge them in a separate pass or keep the named share bounded.
# A named reader killed at its ceiling leaves a floor (`@reader-k`: ceiling + 1 s, clamped to the cap + 1 s so a reader killed at the full cap is listed over it next time, expiring after 30 days), so the next run predicts from it and lists it over the cap as `measured >=N s`.
tr_exec() {
  _rem=$TR_BUDGET; _caprem=$TR_CAPE; _lk=0; _ordl=$TR_ORD     # popped line by line from a VARIABLE: no descriptor or file a child could reach
  while [ -n "$_ordl" ]; do
    _l=${_ordl%%"$NL"*}
    case $_ordl in *"$NL"*) _ordl=${_ordl#*"$NL"} ;; *) _ordl="" ;; esac
    _tier=$(fld 1 "$_l"); _lab=$(fld 3 "$_l"); _b=$(fld 4 "$_l"); _a=$(fld 5 "$_l"); _job=$(fld 6 "$_l")
    _sec=$(fld 7 "$_l"); _src=$(fld 9 "$_l"); _nm=$(fld 10 "$_l"); _fl=$(fld 11 "$_l")
    _pf=""; _pw=""; if [ "$_fl" = 1 ]; then _pf='>='; _pw="; a kill left this floor: re-run with PREPUSH_NO_CACHE=1 for one run, or delete the @reader-k row for it in times.tsv"; fi
    case $_tier in 1) _tn=red-history ;; *) _tn=measured ;; esac
    if [ "$_tier" != 1 ] && [ "$_nm" = 1 ]; then _tn='named reader'; fi   # TRTAG
    _pred=${_sec:-$TR_UNKNOWN_S}
    _go=0; _ncf=0
    if [ "$_tier" = 1 ]; then _go=0; [ "$_rem" -le 0 ] || _go=1
    else [ "$_rem" -le 0 ] || [ "$_pred" -gt "$_rem" ] || _go=1; fi
    if [ "$_nm" = 1 ] && [ "$_tier" != 1 ]; then   # TRNAMEGO
      if [ "$_caprem" -gt 0 ] && [ "$_pred" -le "$_caprem" ]; then _go=1; _ncf=1   # TRCAP
      else tr_ci "$_lab" "$_job" "over the ${TR_CAPE} s readers cap: measured ${_pf}${_pred} s, ${_caprem} s left [$(tr_srcw "$_src")]$_pw"; continue; fi
    fi
    if [ "$_go" -eq 0 ]; then tr_ci "$_lab" "$_job" "budget spent: predicted ${_pred} s [${_src:-unknown}]"; continue; fi
    if [ "$_ncf" -eq 0 ] && { [ "$_caprem" -le 0 ] || { [ "$_tier" != 1 ] && [ "$_pred" -gt "$_caprem" ]; }; }; then
      tr_ci "$_lab" "$_job" "over the ${TR_CAPE} s readers cap: measured ${_pf}${_pred} s, ${_caprem} s left [$(tr_srcw "$_src")]$_pw"; continue
    fi
    _cl=$TR_CEIL_MIN
    if [ -n "$_sec" ] && [ $((_sec * 3 / 2)) -gt "$_cl" ]; then _cl=$((_sec * 3 / 2)); fi
    _lim=$_rem; if [ "$_ncf" -eq 1 ] || [ "$_caprem" -lt "$_lim" ]; then _lim=$_caprem; fi
    _cap=0; if [ "$_cl" -gt "$_lim" ]; then _cl=$_lim; _cap=1; fi
    if [ "$PLAN" -eq 1 ]; then
      _cut=""; if [ "$_ncf" -eq 0 ] && [ "$_rem" -lt "$_pred" ]; then _cut=" CUT: only ${_rem} s of the budget is left"; fi
      printf '  PLAN  %-18s %-46s ~%4ss  [%s]%s%s\n' touched-readers "$_lab" "$_pred" "$_tn" "" "$_cut"
      TR_RUNN=$((TR_RUNN+1)); TR_USED=$((TR_USED + _pred))
      if [ "$_ncf" -eq 0 ]; then _rem=$((_rem - _pred)); if [ "$_rem" -lt 0 ]; then _rem=0; fi; fi
      _caprem=$((_caprem - _pred)); if [ "$_caprem" -lt 0 ]; then _caprem=0; fi
      continue
    fi
    if [ "$_lk" -eq 0 ]; then
      hl_need touched-readers || { RAN=$((RAN+1)); printf '  UNVERIFIED  %-12s %s\n' touched-readers "the heavy-arm lock is not held: the touched readers are not run"; rl_u touched-readers lock UNV; return 0; }
      _lk=1
    fi
    _oi=$IFS; set -f; IFS=' '
    # shellcheck disable=SC2086  # deliberate: the closed-charset argv becomes ARGV, never eval'd.
    set -- $_a
    IFS=$_oi; set +f
    run_inv "$_cl" sh "conformance/$_b.sh" "$@"
    _rcv=$RUN_RC; [ ! -e "${U_CTL:-$WORK/ctl}/wd.fired" ] || _rcv=143   # SWAS-930: the arm's own kill decides the verdict, whatever the killed unit's rc (a TERM trap exits 1 or even 0); report_inv still sees the real RUN_RC
    if [ "$_ncf" -eq 0 ]; then _rem=$((_rem - RUN_S)); if [ "$_rem" -lt 0 ]; then _rem=0; fi; fi
    _caprem=$((_caprem - RUN_S)); if [ "$_caprem" -lt 0 ]; then _caprem=0; fi
    TR_USED=$((TR_USED + RUN_S)); TR_RUNN=$((TR_RUNN+1))
    _ra="sh $(qtok "conformance/$_b.sh")"; for _t in "$@"; do _ra="$_ra $(qtok "$_t")"; done   # SWAS-930: the standalone command, one quoted token each (as inv_log prints the argv)
    crt_rd "$@" || :   # SWAS-1141: an eligible crash is re-run here once (cut to the cap left, charged to the cap alone); the lines below then read the re-run
    [ "$_crt_rr" -eq 0 ] || ! crt_rd_ceil || { crt_rd_row; continue; }   # CRTTRCI
    case $_rcv in
      0) [ "$_crt_rr" -eq 1 ] || { _tr_c=0; crash_ev_run || _tr_c=$?; }
         if [ "$_tr_c" -ne 1 ]; then crt_rep touched-readers "$_lab" 0 "$_cl"   # SWAS-600: a crash-demoted reader reads UNVERIFIED, takes no OK row and seeds no time
         else RAN=$((RAN+1)); printf '  OK    %-18s %-46s %4ss  [%s]%s\n' touched-readers "$_lab" "$RUN_S" "$_tn" "$CRT_CX"; rl_u touched-readers "$_b" "$RI_OKV" run; RI_OKV=OK
           [ "$CRT_ON" -eq 1 ] || tr_record "$_b" "$_a" "$RUN_S"   # CRTNR6
         fi ;;
      124|137|143)
        if [ "$_cap" -eq 1 ] && [ "$_ncf" -eq 0 ] && [ "$RUN_S" -ge "$_cl" ]; then tr_ci "$_lab" "$_job" "budget spent: only ${_cl} s of the budget was left (killed at ${RUN_S} s); run it alone: ${_ra}"   # TRBS
        elif [ "$RUN_S" -ge "$_cl" ]; then tr_ci "$_lab" "$_job" "local ceiling hit at ${RUN_S} s${ARM_CEIL_TXT:+; $ARM_CEIL_TXT}; run it alone: ${_ra}"; [ "$_ncf" -eq 0 ] || { _fv=$((_cl + 1)); [ "$_fv" -le $((TR_CAPE + 1)) ] || _fv=$((TR_CAPE + 1)); tr_record @reader-k "$_lab" "$_fv"; }   # TRREC
        else crt_rep touched-readers "$_lab" 0 "$_cl"; fi ;;
      *) crt_rep touched-readers "$_lab" 0 "$_cl" ;;
    esac
  done
}
# tr_list_rest — the heavy-bucket candidates and the context mentions are always listed (never run here); a context row is one per job (L2).
tr_list_rest() {
  while IFS= read -r _hv; do [ -z "$_hv" ] || tr_ci "$(fld 1 "$_hv")" "$(fld 2 "$_hv")" "heavy bucket: CI job placement, never run in the default"; done <<EOF
$TR_HV
EOF
  while IFS= read -r _cx; do
    [ -z "$_cx" ] || tr_ci "$(fld 1 "$_cx") — context step" "$(fld 1 "$_cx")" "context at line $(fld 2 "$_cx"): $(fld 3 "$_cx") — not runnable here"
  done <<EOF
$TR_CX
EOF
}
# tr_timeout_risk — TIMEOUT-RISK for a touched job whose last measured wall is at least 80% of its timeout-minutes (L2). Run in $( ), prints only.
tr_timeout_risk() {
  printf '%s' "$TR_TJ" | LC_ALL=C sort -u | while IFS= read -r _j; do
    tr_look @job "$_j"
    [ -n "$L_SEC" ] && [ "$L_RED" -gt 0 ] || continue
    if [ $((L_SEC * 100)) -ge $((L_RED * 60 * 80)) ]; then
      printf 'TIMEOUT-RISK: %s — last wall %s of %s min [M, %s]\n' "$_j" "$(LC_ALL=C awk -v s="$L_SEC" 'BEGIN { printf "%.1f", s / 60 }')" "$L_RED" "${L_SRC:-table}"
    fi
  done
}
# tr_arm <ci-file> — the arm. rc 0 always; a failing check sets FAILS, a refused precondition sets UNV.
tr_arm() {
  if [ "$PLAN" -eq 0 ] && { [ "$WARRANTED" -eq 1 ] || [ -n "$HEAVY" ]; }; then
    note "touched-readers: not run beside --warranted or a heavy arm (they run the core-live checks themselves)"; return 0
  fi
  [ -z "$UNV" ] || { note "touched-readers: not run — the run is already UNVERIFIED"; return 0; }
  if ! grep -q '^# ci-file:' "$WORK/derive.out" 2>/dev/null || [ ! -f "$WORK/listing" ]; then
    note "touched-readers: UNVERIFIED — no --derive output, or no readable listing"
    unv "touched-readers: no --derive output, or an unreadable listing"; return 0
  fi
  tr_times_init || return 0
  TR_BUDGET=$(raise_only "${PREPUSH_READERS_BUDGET_S-}" "$TR_BUDGET_DEFAULT" PREPUSH_READERS_BUDGET_S)
  TR_CAPE=$TR_CAP; [ "$TR_BUDGET" -le "$TR_CAPE" ] || TR_CAPE=$TR_BUDGET   # the cap is never below the fill: a raised fill is not clipped
  TR_CIL=""; TR_RUNN=0; TR_USED=0; TR_CIN=0
  tr_select "$WORK/listing"
  note "touched-readers: $TS_T candidate(s), red history first, then by measured time · budget ${TR_BUDGET}s (the fill) · cap ${TR_CAPE}s [printed]$([ "$PLAN" -eq 0 ] || printf ' · PLAN, nothing is executed')"
  tr_exec
  tr_list_rest
  _trl=$(tr_timeout_risk)
  if [ "$PLAN" -eq 1 ]; then note "touched-readers: $TR_RUNN would run (~${TR_USED}s predicted) · $TR_CIN CI-graded"
  else note "touched-readers: $TR_RUNN run (${TR_USED} s [M local]) · $TR_CIN CI-graded"; fi
  if [ -n "$TR_CIL" ] || [ -n "$_trl" ]; then printf 'CI-ONLY (paste into the PR):\n%s' "$TR_CIL"; [ -z "$_trl" ] || printf '%s\n' "$_trl"
  else printf 'CI-ONLY: none — %s derived check(s) ran above\n' "$TR_RUNN"; fi
  return 0
}
# tr_refresh <ci-file> — `--refresh-times`: pull CI step walls, job walls (+ timeout-minutes), the last green PR run's job-seconds and, so the red history
# LEARNS, the recent FAILED runs' failed steps (gh, read-only, gh's own auth) into the CI and red rows of the time table. A failed step maps to its
# invocation by step NAME against the working-tree ci.yml; a red row holds the failure count and the last-red epoch (counted for 30 days).
tr_refresh() {
  command -v gh >/dev/null 2>&1 || { note "times: gh not found — local rows only"; return 0; }
  # SWAS-945: the CI-time reads below set their own trust store inside the macOS agent sandbox (scripts/gh-tls.sh; one probe, here in the parent shell, before the
  # first gh call). Only this --refresh-times route reaches gh. A missing library means no probe: today's behaviour.
  # Anchored to this script's own location, not $ROOT (the working tree it grades), as every other wired script does.
  # A failed cd leaves _tr_kit empty: no library is sourced and no probe runs (today's behaviour), never a /scripts fallback.
  _tr_kit=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd -P) || _tr_kit=''
  _tr_ghtls=${_tr_kit:+$_tr_kit/scripts/gh-tls.sh}
  # shellcheck source=scripts/gh-tls.sh
  if [ -n "$_tr_ghtls" ] && [ -f "$_tr_ghtls" ]; then . "$_tr_ghtls"; fi
  if command -v kit_gh_tls_pin >/dev/null 2>&1; then kit_gh_tls_pin; fi
  tr_state || return 1
  [ -n "$TR_TIMES" ] || { note "times: no persisted table (PREPUSH_NO_CACHE=1) — nothing to refresh"; return 0; }
  _rel=$(ci_path "$1") || exit $?; ci_exists_or_die "$_rel"
  WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/prepush-XXXXXX")}
  derive "$_rel" > "$WORK/derive.out" || { sed -n '/^#/p' "$WORK/derive.out"; return 1; }
  LC_ALL=C awk "$TRNAMES" "$ROOT/$_rel" > "$WORK/tr.names" 2>/dev/null || { note "times: ci.yml step names cannot be read"; return 1; }
  _jq_steps='.jobs[] | .name as $j | .steps[] | select(.started_at != null and .completed_at != null) | [$j, .name, ((.completed_at|fromdate) - (.started_at|fromdate))] | @tsv'
  _jq_jobs='.jobs[] | select(.started_at != null and .completed_at != null) | [.name, ((.completed_at|fromdate) - (.started_at|fromdate))] | @tsv'
  _jq_fail='.jobs[] | .steps[] | select(.conclusion == "failure") | .name'
  # only THIS repo's own runs count: a push to main, or a pull_request whose head repo is this repo (a fork PR's step names must not add red rows)
  _own='(.event == "push" and .head_branch == "main") or (.event == "pull_request" and .head_repository.full_name == .repository.full_name)'
  _runs='repos/{owner}/{repo}/actions/workflows/ci.yml/runs'
  _now=$(date +%s); _gf=0
  _d30=$(date -u -r "$((_now - TR_RED_S))" +%Y-%m-%d 2>/dev/null || date -u -d "@$((_now - TR_RED_S))" +%Y-%m-%d 2>/dev/null) || _d30=""
  _push=$(gh api "$_runs?status=success&event=push&branch=main&per_page=1" --jq '.workflow_runs[0].id' 2>/dev/null) || _gf=1
  _prr=$(gh api "$_runs?status=success&event=pull_request&per_page=30" --jq "[.workflow_runs[] | select($_own)][0].id" 2>/dev/null) || _gf=1
  case $_push$_prr$_d30 in *null*) _gf=1 ;; esac
  [ -n "$_push" ] && [ -n "$_prr" ] && [ -n "$_d30" ] || _gf=1
  gh api "$_runs?status=failure&created=%3E%3D$_d30&per_page=100" --paginate --jq ".workflow_runs[] | select($_own) | [.id, (.created_at|fromdate)] | @tsv" > "$WORK/tr.gh.bad" 2>/dev/null || _gf=1
  gh api "repos/{owner}/{repo}/actions/runs/$_push/jobs" --paginate --jq "$_jq_steps" > "$WORK/tr.gh.steps" 2>/dev/null || _gf=1
  gh api "repos/{owner}/{repo}/actions/runs/$_push/jobs" --paginate --jq "$_jq_jobs" > "$WORK/tr.gh.jobs" 2>/dev/null || _gf=1
  gh api "repos/{owner}/{repo}/actions/runs/$_prr/jobs" --paginate --jq "$_jq_jobs" > "$WORK/tr.gh.green" 2>/dev/null || _gf=1
  [ -s "$WORK/tr.gh.steps" ] && [ -s "$WORK/tr.gh.jobs" ] && [ -s "$WORK/tr.gh.green" ] || _gf=1
  : > "$WORK/tr.gh.fail"
  while IFS="$TAB" read -r _bid _bts <&7; do
    gh api "repos/{owner}/{repo}/actions/runs/$_bid/jobs" --paginate --jq "$_jq_fail" > "$WORK/tr.gh.one" 2>/dev/null || _gf=1
    while IFS= read -r _bn; do printf '%s\t%s\n' "$_bn" "$_bts"; done < "$WORK/tr.gh.one" >> "$WORK/tr.gh.fail"
  done 7< "$WORK/tr.gh.bad"
  # M1: any gh failure or empty/null answer KEEPS the old CI and red rows (a failure must not wipe the red history) and is rc 1
  [ "$_gf" -eq 0 ] || { note "times: gh failed or returned nothing — the old CI and red rows are KEPT, not refreshed"; return 1; }
  _derive=$WORK/derive.out
  {
    LC_ALL=C awk -F'\t' -v NOW="$_now" -v NAMES="$WORK/tr.names" -v STEPS="$WORK/tr.gh.steps" -v JOBS="$WORK/tr.gh.jobs" -v GREEN="$WORK/tr.gh.green" -v FAIL="$WORK/tr.gh.fail" -v UNM="$WORK/tr.unm" '
      BEGIN { OFS = "\t"
        while ((getline l < NAMES) > 0) { split(l, f, "\t"); if (f[1] == "S") sname[f[2]] = f[3]; else if (f[1] == "J") { jdisp[f[2]] = f[3]; jto[f[2]] = f[4] } }
        while ((getline l < STEPS) > 0) { split(l, f, "\t"); if (!(f[2] in ssec) || f[3] + 0 > ssec[f[2]]) ssec[f[2]] = f[3] + 0 }
        while ((getline l < JOBS) > 0) { split(l, f, "\t"); if (!(f[1] in jwall) || f[2] + 0 > jwall[f[1]]) jwall[f[1]] = f[2] + 0 }
        while ((getline l < GREEN) > 0) { split(l, f, "\t"); gsum += f[2] + 0; gseen = 1 }
        while ((getline l < FAIL) > 0) { split(l, f, "\t"); fails[f[1]]++; if (f[2] + 0 > lastred[f[1]]) lastred[f[1]] = f[2] + 0 } }
      $1 == "context" || /^#/ { next }
      { nm = sname[$3]; if (nm == "") next
        mapped[nm] = 1
        if (nm in ssec) print $4, $5, int(ssec[nm]), 0, "ci", NOW
        if (nm in fails) print $4, $5, 0, fails[nm], "red", lastred[nm] }
      END { for (nm in fails) if (!(nm in mapped)) un++
            print un + 0 > UNM
            for (j in jdisp) { w = (jdisp[j] in jwall) ? jwall[jdisp[j]] : ((j in jwall) ? jwall[j] : ""); if (w != "") print "@job", j, int(w), int(jto[j]), "ci", NOW }
            if (gseen) print "@green", "all", int(gsum), 0, "ci", NOW }' "$_derive"
  } > "$WORK/tr.newci"
  _rt=$(mktemp "$TR_TIMES.XXXXXX") || return 1
  { if [ -f "$TR_TIMES" ]; then LC_ALL=C awk -F'\t' '$5 != "ci" && $5 != "red"' "$TR_TIMES"; fi; cat "$WORK/tr.newci"; } > "$_rt"
  if ! mv -f "$_rt" "$TR_TIMES"; then rm -f "$_rt"; return 1; fi
  note "times: refreshed $(grep -c '' < "$WORK/tr.newci" || :) CI row(s) into $TR_TIMES (steps map by NAME against the working-tree ci.yml); $(cat "$WORK/tr.unm" 2>/dev/null || echo '?') failed step name(s) mapped to no invocation"
}

# The recommendation block: which Tier-2 arm THIS listing warrants. Recommend-only, by ruling §4.2 —
# the lane names the arm and the operator runs it (or `--warranted` runs exactly the derived set).
reco() {
  print_warranted
  note "recommendation (exports/slow/the container arm are CI's; never in --warranted, R-C11 condition 6):"
  if [ "$DOCS_ONLY" = true ]; then note "  none — the delta is docs-only (D-240903-3)"; return 0; fi
  _any=0
  if [ -f conformance/ci-classify-changes.sh ] &&
     ! sh conformance/ci-classify-changes.sh --export-ignored-only "$WORK/listing" 2>/dev/null |
       grep -qx 'export_ignored_only=true'; then
    note "  --exports — the delta is not export-ignored-only (a dev clone's guard refuses this flag; the arm runs conformance/adopter-export-claims.sh)"; _any=1; fi
  while IFS= read -r _row <&7; do
    [ "$(fld 2 "$_row")" = heavy ] || continue
    if grep -q "^conformance/$(fld 1 "$_row")" "$WORK/listing"; then
      note "  --slow — the listing touches the heavy-row check $(fld 1 "$_row") or its fixtures"; _any=1; fi
  done 7< "$WORK/twins.ok"
  if grep -qE '^(hooks/|\.git|scripts/kit-guard$|scripts/board-claim\.sh$)' "$WORK/listing"; then
    note "  PREPUSH-CONTAINER-ARM (a git-shaped delta) — NAMED, NOT RUN: the container arm is a separate row (design §3.5)"; _any=1; fi
  [ "$_any" -eq 1 ] || note "  none"
}

# ok_verdict — the OK line STATES ITS SCOPE (an agent reading a bare OK as "CI will pass" is the failure this
# prevents): a default run names how many CI-derived core-live checks it did not run; a --warranted run names
# how many arms it took from the cache instead of executing. FAIL/UNVERIFIED lines and an unqualified
# --warranted OK are unchanged. Never `RESULT:`; the caller prints it as the LAST line.
ok_verdict() {
  _tnc=""; [ "$TN" -eq 0 ] || _tnc="$TN board-bound twin(s) NOT ENFORCED locally — CI binds them"   # SWAS-163
  [ "$SELF_NE" -eq 0 ] || _tnc="${_tnc:+$_tnc; }$SELF_NE touched selftest(s) NOT ENFORCED locally — CI binds them: $SELF_NE_LIST"   # SWAS-442
  [ "$RACE_N" -eq 0 ] || _tnc="${_tnc:+$_tnc; }$RACE_N RACE"   # SWAS-868 S-4: a unit that failed in parallel and passed serially is named on the OK line (RACE_N is 0 at J = 1)
  [ "$CRR_N" -eq 0 ] || _tnc="${_tnc:+$_tnc; }$CRR_N unit(s) crashed and passed on one serial re-run: $CRR_LIST"   # CRTNAME
  if [ "$WARRANTED" -eq 0 ] && [ "$CORE_N" -gt 0 ]; then
    printf 'PARITY-CORE: OK (own surface — %s CI-derived core-live check(s) not run; --warranted and CI run them%s)\n' "$CORE_N" "${_tnc:+; $_tnc}"
  elif [ "$WARRANTED" -eq 1 ] && [ "$CACHE_SKIPS" -gt 0 ]; then
    printf 'PARITY-CORE: OK (%s arm(s) from cache, not executed this run%s)\n' "$CACHE_SKIPS" "${_tnc:+; $_tnc}"
  elif [ -n "$_tnc" ]; then printf 'PARITY-CORE: OK (%s)\n' "$_tnc"
  else printf 'PARITY-CORE: OK\n'; fi
}

verdict() {
  [ "$VERBOSE" -eq 0 ] || { note "executed argv ($RAN invocation(s), log $ARGVLOG):"
                            sed 's/^/#   /' "$ARGVLOG"; }
  note "work root: $WORK (removed best-effort at exit)"
  # SWAS-784: the git toplevel this run grades (the lane refuses nothing, but the tree it read is now visible)
  _tr=${ROOT:-unknown}; case $_tr in *[[:cntrl:]]*) _tr='<unprintable path>' ;; esac   # a control character in the path would forge a line
  note "tree: $_tr"   # TREELINE
  if [ -n "$JOB" ]; then job_verdict; return $?; fi   # JOBVERD
  _rc=0; _vw=OK
  # SWAS-600: the printed order is UNV, then CRASH, then FAILS
  if [ "$CRASH" -gt 0 ]; then   # CRVERD
    _vx=""; [ "$FAILS" -eq 0 ] || _vx="; plus $FAILS failing unit(s)"
    _v="PARITY-CORE: UNVERIFIED (${UNV:+$UNV; plus }$CRASH unit(s) crashed: $CRASH_LIST$_vx)"; _rc=1; _vw=UNVERIFIED
  elif [ -n "$UNV" ]; then _v="PARITY-CORE: UNVERIFIED ($UNV)"; _rc=1; _vw=UNVERIFIED
  elif [ "$FAILS" -gt 0 ]; then _v="PARITY-CORE: FAIL"; _rc=1; _vw=FAIL
  else _v=$(ok_verdict); fi
  [ "$_vw" = OK ] || [ "$CRT_N" -eq 0 ] || crt_verdict || :   # SWAS-1141: a run with no crash re-run keeps today's line byte for byte
  printf '%s\n' "$_v"                       # THE LAST LINE, always, and never `RESULT:`
  [ "$BEST" -eq 0 ] || _rc=0                # --best-effort moves the rc, never the verdict line
  rl_end "$_vw" "$_rc"                      # SWAS-568: the end record carries the word and rc just printed and returned
  return "$_rc"
}

# The run, in order: bounds, base, listing, classification, shell, derivation, table, buckets,
# execution, heavy arm, recommendation, verdict. An UNVERIFIED precondition STOPS execution — a lane
# that ran half its core under the wrong shell would be worse than one that says it did not run.
run_lane() {
  _ci=$1
  # M1: a non-default --ci-file / KIT_CI_FILE is NOT parity — CI does not run what it derives. `derive`
  # printed the UNVERIFIED header; the VERDICT owes the same answer, so it is the FIRST unv reason and
  # the lane does NOT run (an UNVERIFIED precondition stops execution, exactly like a missing dash).
  [ "$_ci" = "$CI_DEFAULT" ] || unv "derived from a non-CI file: $_ci"
  work_init; bounds_init; base_check; listing_derive; docs_classify; shim_init
  rl_start "$_ci"   # RLSTART
  derive "$_ci" > "$WORK/derive.out" 2>&1 || { sed -n '/^#/p' "$WORK/derive.out"
                                               unv "unparseable ci.yml"; verdict; return $?; }
  sed -n '/^#/p' "$WORK/derive.out"
  read_twins "$_ci"; twin_exec_check; carved_note
  [ ! -s "$WORK/twins.err" ] || { sed 's/^/# TWIN-TABLE MALFORMED: /' "$WORK/twins.err"
                                  unv "the twin table is malformed — run --census"; }
  split_buckets
  if [ -n "$UNV" ]; then note "NOT RUN: $UNV"; verdict; return $?; fi
  if [ -n "$JOB" ]; then run_job "$_ci"; hl_release; verdict; return $?; fi   # JOBRUN
  if [ "$PLAN" -eq 1 ]; then          # SWAS-468: the plan prints the touched-readers selection and executes nothing
    tr_arm "$_ci"; printf 'PLAN: nothing was executed\n'; [ -z "$UNV" ] || { note "UNVERIFIED: $UNV"; rl_end PLAN 1; return 1; }; rl_end PLAN 0; return 0
  fi
  run_core; run_board; run_twins; run_heavy; run_warranted; tr_arm "$_ci"; hl_release; reco
  verdict
}

# ------------------------------------------------------------------------------------ entry point
main() {
  # NO ARGUMENT is THE RUN (`sparkwright prepush`); --help is rc 2 — the kit's usage convention,
  # locked live by conformance/sparkwright-verbs.sh ("`prepush --help` exits 2 through the router").
  _mode=""; _ci=${KIT_CI_FILE:-$CI_DEFAULT}; _strict=0; _ci_given=0; _sgop=""
  [ -z "${KIT_CI_FILE:-}" ] || _ci_given=1
  while [ $# -gt 0 ]; do
    case $1 in
      --derive|--census|--selftest|--refresh-times|--log-report) [ -z "$_mode" ] || die2 "one mode per invocation"; _mode=$1 ;;
      # SWAS-871: one group of the lane's own selftest legs, by name. A closed grammar: ONE operand, matched whole against the committed ST_GROUPS table (never a pattern, a number, a path or a list), rc 2 otherwise and nothing runs.
      --selftest-group) [ -z "$_mode" ] || die2 "one mode per invocation"
                        [ $# -ge 2 ] || die2 "--selftest-group needs a group name"
                        case $2 in ''|*[!a-z0-9]*) die2 "--selftest-group takes one group name in [a-z0-9]+, never a list or a path: $2" ;; esac
                        case " $ST_GROUPS " in *" $2 "*) ;; *) die2 "--selftest-group: no such group: $2 (the committed groups are ST_GROUPS)" ;; esac
                        _mode=$1; _sgop=$2; shift ;;
      --plan) PLAN=1 ;;                           # SWAS-468: print the touched-readers selection, execute nothing
      --ci-file) [ $# -ge 2 ] || die2 "--ci-file needs a path"; _ci=$2; _ci_given=1; shift ;;
      --base) [ $# -ge 2 ] || die2 "--base needs a ref"; BASE=$2; shift ;;
      --require) _strict=1 ;;                     # the explicit spelling of the DEFAULT: a no-op
      --best-effort) BEST=1 ;;
      --verbose) VERBOSE=1 ;;
      # exactly ONE heavy arm per invocation (§3.3, security C11) — two is a usage error, not a guess.
      # --warranted is a heavy arm for this purpose too (R-C11 c6): it and any single-arm flag are
      # mutually exclusive, in EITHER order — the SAME die2 shape, checked from both sides below.
      --green-on-clone|--exports|--slow) [ -z "$HEAVY" ] || die2 "one heavy arm per invocation (already: --$HEAVY)"
                                         [ "$WARRANTED" -eq 0 ] || die2 "one heavy arm per invocation (already: --warranted)"
                                         HEAVY=${1#--} ;;
      --non-vacuity) [ -z "$HEAVY" ] || die2 "one heavy arm per invocation (already: --$HEAVY)"
                     [ "$WARRANTED" -eq 0 ] || die2 "one heavy arm per invocation (already: --warranted)"
                     [ $# -ge 2 ] || die2 "--non-vacuity needs a check basename"
                     # a LEADING dash is refused first (reviewer I-3): `-rf` is inside [a-z0-9.-]
                     # but would be forwarded to non-vacuity as a FLAG, not a basename.
                     basename_ok "$2" || die2 "--non-vacuity basename outside [a-z0-9.-]+, and never starting with a dash: $2"
                     HEAVY=non-vacuity; HEAVY_ARG=${2%.sh}.sh; shift ;;
      # --warranted takes NO operand (R-C11 c6) and has NO environment toggle — this flag is the
      # only way to set WARRANTED anywhere in this file.
      --warranted) [ -z "$HEAVY" ] || die2 "one heavy arm per invocation (already: --$HEAVY)"
                   [ "$WARRANTED" -eq 0 ] || die2 "one heavy arm per invocation (already: --warranted)"
                   WARRANTED=1 ;;
      # SWAS-1450: --job takes ONE id, checked whole against the charset, or none (a bare --job, or one followed by a flag, asks for the job list: rc 2). It is exclusive with every mode and heavy arm, checked once after the loop so the order never matters.
      --job) [ -z "$JOB" ] && [ "$JOB_LIST" -eq 0 ] || die2 "--job given twice"   # JOBARG
             if [ $# -ge 2 ]; then
               case $2 in
                 -*) JOB_LIST=1 ;;
                 *) job_ok "$2" || die2 "--job takes one job id in [a-z0-9-]+, never a list or a path: $2"
                    JOB=$2; shift ;;
               esac
             else JOB_LIST=1; fi ;;   # JOBARG
      --help|-h) usage; exit 2 ;;
      *) die2 "unknown argument: $1 (never forwarded)" ;;
    esac
    shift
  done
  [ "$_strict" -eq 0 ] || [ "$BEST" -eq 0 ] || die2 "--require and --best-effort are contradictory"
  [ -n "$_mode" ] || _mode=--run
  [ "$PLAN" -eq 0 ] || { [ "$_mode" = --run ] && [ -z "$HEAVY" ] && [ "$WARRANTED" -eq 0 ]; } || die2 "--plan takes no mode and no heavy arm"
  [ -z "$JOB" ] && [ "$JOB_LIST" -eq 0 ] || { [ "$_mode" = --run ] && [ -z "$HEAVY" ] && [ "$WARRANTED" -eq 0 ] && [ "$PLAN" -eq 0 ]; } || die2 "--job takes no mode, no heavy arm, no --warranted and no --plan"   # JOBEXCL
  case $_mode in
    --selftest) selftest; exit $? ;;
    --selftest-group) selftest "$_sgop"; exit $? ;;
    --run)      root_or_die; cd "$ROOT"
                [ "$_ci_given" -eq 1 ] || [ -e "$CI_DEFAULT" ] || [ -L "$CI_DEFAULT" ] ||
                  die2 "this tree has no GitHub Actions CI file ($CI_DEFAULT). The pre-push lane derives its checks from GitHub Actions only, so it checks nothing here; run sh conformance/verify.sh before you push."
                _rel=$(resolve_ci "$_ci") || exit $?
                if [ -n "$JOB" ] || [ "$JOB_LIST" -eq 1 ]; then job_gate; fi   # JOBGATEC
                run_lane "$_rel" ;;
    --census)   root_or_die; cd "$ROOT"
                off_kit || stg_check || exit 1   # STGCEN
                census "$_ci" ;;
    --refresh-times) root_or_die; cd "$ROOT"
                tr_refresh "$_ci" ;;
    --log-report) root_or_die; cd "$ROOT"
                log_report ;;
    # NOTE: resolve_ci runs in a command substitution, so its `exit 2` ends only that SUBSHELL —
    # the rc must be propagated explicitly here or a rejected --ci-file would fall through as rc 1.
    --derive)   root_or_die; cd "$ROOT"
                _rel=$(resolve_ci "$_ci") || exit $?
                derive "$_rel" ;;
  esac
}

# ============================================================================================
# --selftest — every leg BELOW this marker (the non-vacuity sweep mutates only lines ABOVE it).
selftest() {
  _stg_g=${1-}   # SWAS-871: empty runs every group, in table order, in this one process; a name runs that group alone (main has checked it against ST_GROUPS)
  stg_check || { echo "prepush-lane --selftest${_stg_g:+-group $_stg_g}: FAIL (the group table, above)"; return 1; }   # STGSELF
  SF=0
  LANE=$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
  KROOT=$(git rev-parse --show-toplevel 2>/dev/null && :) || KROOT=""
  # every fixture repo is born under ONE lane work root (design §3.7), removed by the EXIT trap.
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/prepush-XXXXXX"); export TMPDIR="$WORK"
  # PREPUSH-CORE-DEFAULT cache: NO leg may touch the real $HOME, and the --warranted legs of other
  # concerns must never SKIP off a record another fixture left (fixture root commits can collide within one
  # second). So HOME is a temp dir and the cache is OFF for every leg; the cache_* legs turn it back on
  # explicitly (PREPUSH_NO_CACHE=0) with their own HOME.
  HOME=$WORK/home; mkdir -p "$HOME"; export HOME; PREPUSH_NO_CACHE=1; export PREPUSH_NO_CACHE
  # SWAS-278b fix round (CI #880): a runner's SYSTEM git config (ubuntu ships git-lfs filter.lfs.* in /etc/gitconfig) must never reach a
  # fixture, and neither may its global config (HOME is scrubbed, but a runner exports XDG_CONFIG_HOME, whose git/config git also reads).
  # Both scopes are closed here for every fixture. The one cell that wants a system-like key supplies its own file (GIT_CONFIG_SYSTEM)
  # and unsets NOSYSTEM for that run only.
  GIT_CONFIG_NOSYSTEM=1; GIT_CONFIG_GLOBAL=/dev/null; export GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL
  # SWAS-868 (P-7): J is derived from the machine (pool_j), so a leg that runs the lane must not depend on the host. LANE_J1 and LANE_J2 are COPIES of the lane with two function overrides
  # (pool_cores and pool_free_mb, never an environment knob): J is 1 in the first and 2 in the second. LANE is LANE_J1 from here on, so every older leg (rn, rnl, rnh, cr, trmut, lane_mut, k5_run and the
  # lane copies they make) runs at J = 1 and never nests a pool. LANE_REAL is the lane itself, for the legs that read its text; the pool legs pass LANE_J2 (or TRSRC=$LANE_J2) explicitly.
  LANE_REAL=$LANE; LANE_J1=$WORK/lane-j1.sh; LANE_J2=$WORK/lane-j2.sh
  lane_mut "$LANE_J1" '' 'pool_cores() { echo 1; }; pool_free_mb() { echo 99999; }' > /dev/null
  lane_mut "$LANE_J2" '' 'pool_cores() { echo 3; }; pool_free_mb() { echo 99999; }' > /dev/null
  # SWAS-1141 (the same P-7 rule): the crash re-run is live on a Mac, and every fixture here is kit-shaped, so a leg whose fixture crashes would re-run on macOS and not on Linux. Both copies therefore read an empty OS (nothing is re-run in them); the positive
  # crash re-run cells make their own copy (crtc_pos) and C-CRT-OS leg 3 and its OSREAD mutant run LANE_RJ1, a J = 1 copy of the shipped lane (no OS edit; made here, while LANE is still the real lane), which keeps the shipped read and never nests a pool.
  LANE_RJ1=$WORK/lane-real-j1.sh
  lane_mut "$LANE_RJ1" '' 'pool_cores() { echo 1; }; pool_free_mb() { echo 99999; }' > /dev/null
  for _lj in "$LANE_J1" "$LANE_J2"; do
    sed -e '/# CRTOSREAD$/s/.*/  CRT_OS=   # CRTOSREAD/' "$_lj" > "$_lj.crt"; mv "$_lj.crt" "$_lj"
    if ! grep -q '^  CRT_OS=   # CRTOSREAD$' "$_lj"; then echo "FAIL: crt: the host-neutral lane copy $_lj still reads the OS"; SF=1; fi
  done
  LANE=$LANE_J1
  # THE LEGS, by group: the groups of the committed table (ST_GROUPS, below this function), each leg's function name verbatim (a missing one is a `not found`). --selftest runs every group in table order, in this process; a group name runs that group alone.
  # The same legs run either way, and stg_check (above) refused a table that drops one. A leg's result is its own: SF is cleared for it and folded back, so "<k> of <N> legs" counts the legs that passed.
  _stg_run=$ST_GROUPS; [ -z "$_stg_g" ] || _stg_run=$_stg_g
  _stg_n=0; _stg_k=0
  for _stg_x in $_stg_run; do _stg_l=''; eval "_stg_l=\$ST_G_$_stg_x"; set -f; set -- $_stg_l; set +f; _stg_n=$((_stg_n + $#)); done   # STGN
  for _stg_x in $_stg_run; do
    _stg_l=''; eval "_stg_l=\$ST_G_$_stg_x"; set -f; set -- $_stg_l; set +f
    for _leg in "$@"; do
      _leg_t0=$(date +%s); _stg_s0=$SF; SF=0; "selftest_$_leg"; _stg_lf=$SF; SF=$_stg_s0
      if [ "$_stg_lf" -eq 0 ]; then _stg_k=$((_stg_k + 1)); else SF=1; fi
      echo "# leg $_leg $(( $(date +%s) - _leg_t0 ))"
    done
  done
  if [ -n "$_stg_g" ]; then
    [ "$SF" -eq 0 ] && { echo "prepush-lane --selftest-group $_stg_g: OK ($_stg_k of $_stg_n legs)"; return 0; }
    echo "prepush-lane --selftest-group $_stg_g: FAIL ($_stg_k of $_stg_n legs)"; return 1
  fi
  [ "$SF" -eq 0 ] && { echo "prepush-lane --selftest: OK"; return 0; }
  echo "prepush-lane --selftest: FAIL"; return 1
}

# ---- SWAS-871: the committed group table and its partition lock (below selftest() on purpose: the non-vacuity sweep starts its oracle at the selftest() line, and stg_check is a test oracle) ----------------------------------------------
# ST_GROUPS is the ordered list of groups; ST_G_<g> is one single-quoted line of leg names (the legs' function names without the `selftest_` prefix), in the charset [a-z0-9_ ]. selftest-hermetic.sh parses ONLY the ST_GROUPS line, statically, to give the pool its units.
# The cut is measured (T0 of the plan: one full run, longest-processing-time into six groups of about 146 s each [measured]); a leg added later goes to the lightest group, and stg_check refuses a leg left out or listed twice.
ST_GROUPS='g1 g2 g3 g4 g5 g6 g7'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g1='grammar continuation block_scalar disqualifiers env_not_applied doc_level census_unbucketed census_denominator twin_stale twin_cishape heavy_rows twin_grammar injection rename newline_charset floor argv verdict shim cache_code_change cache_skip_output_never warranted_goc_scripts warranted_docs_only warranted_operand warranted_busy_ps_fail warranted_floor_refuses_all warranted_router_dial board_gate_zero_rows board_gate_derivation_pin board_gate_symlink board_gate_literal lock_acquire_release lock_acquire_e2e lock_phase_e2e lock_light_unlocked lock_wait lock_stale_note lock_floor_reread lock_foreign_owner lock_holder_sanitised lock_home_scoped lock_no_tool lock_race lock_owner_real lock_holder_symlink lock_kill_zero tripwire_positive tripwire_conf_exists orphan_reuse tr8_gate tr8_gitlab touched_budget crash runlog_lines runlog_fields runlog_interrupt runlog_brule pool_late fk_pid crt_fail crt_os crt_const'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g2='base twin_not_enforced cache_skip_same_tree cache_heavy_bookkeeping warranted_charset warranted_goc_export_ignored warranted_claims_exact_match board_gate_fails board_gate_underived lock_budget_end lock_symlink lock_child_fd tripwire_old_argv orphan_leftover orphan_leader runlog_secret runlog_rotate runlog_report pool_dirs pool_race pool_log pool_records pool_pk pool_readers fk_wrap crt_only crt_log harness_rows'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g3='ci_copy census_negative newline ceiling budget local_defer no_write shellcheck_scoped cache_bookkeeping warranted_nonvac_nowordsplit_noglob warranted_conflict warranted_busy_ancestor board_gate_passes lock_dir_unsafe cache_off_sparse_filter cache_filter_applied orphan_trap orphan_noperl runlog_unread pool_equal pool_fd pool_report fk_rec crt_reader crt_s2'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g4='ci_file scrub tbudget no_exec_of_context core_live_default twin_carve cache_dirty_bypass cache_fail_never warranted_nonvac_registered warranted_export_ignored_runs_nothing warranted_busy_hit board_gate_refused lock_flock_shim cache_producer_other_tree tripwire_lane orphan_parent touched_refresh runlog_unsafe runlog_rss pool_order pool_forge pool_half fk_pool crt_norec crt_offkit crt_st_neither'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g5='core_selftest troster tname dash bounded_fanout secretscan_scoped parselint_scoped cache_unusable_dir cache_opt_out warranted_nonvac_unregistered warranted_exports_never warranted_busy_numeric_ignored board_gate_selftest_prefix lock_kill9 lock_ancestor_note cache_off_index_tags tripwire_scrub_mutant orphan_ceiling orphan_perl_env touched_failclosed pool_unsettable pool_reap stg stg_log fk_runrows fk_cap crt_paths crt_ok crt_twin'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g6='docs_only heavy_needs_flag cache_state_dir_modes warranted_claims warranted_serial warranted_fail_continues warranted_busy_own_descendant board_gate_skipped lock_wait_e2e lock_budget_runlevel lock_perl_env cache_producer_skip_line orphan_unconfirmed orphan_guard touched_replay touched_output preflight_case_variant tree runlog_complete pool_ceiling pool_noperl stg_pool state_split fk_intr fk_verdict crt_nosig crt_again crt_bound'
# shellcheck disable=SC2034  # read through eval (stg_check, selftest)
ST_G_g7='jobmap_ids jobmap_census job_mode pool_to_alive pool_to_gone pool_to_grace pool_to_nopgid pool_to_refused pool_to_obs'
# stg_check — the partition lock (R1-R5): every selftest_<leg>() defined below the marker is in exactly one group, every group names only defined legs and has at least one, and the table is well formed. Prints one FAIL line per break and returns 1; run at the start of --selftest and
# --selftest-group, and by --census on a kit tree. It reads the lane's own text (STG_SELF, the absolute path made before any cd), so a copy with an edited table is judged on its own table.
STG_SELF=$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/$(basename "$0")
stg_check() {
  _gk_bad=0
  case $ST_GROUPS in ''|*[!a-z0-9' ']*) echo "FAIL: prepush-lane: bad group table: ST_GROUPS is empty or outside [a-z0-9 ]"; return 1 ;; esac
  _gk_lit=$(sed -n "s/^ST_GROUPS='\\([a-z0-9 ]*\\)'\$/\\1/p" "$STG_SELF")   # SWAS-871 review: the runtime variable must equal the ONE committed literal selftest-hermetic.sh parses, or a shadow assignment splits what H2 grades from what runs
  [ "$_gk_lit" = "$ST_GROUPS" ] || { echo "FAIL: prepush-lane: bad group table: ST_GROUPS differs from its one committed literal line (a shadow assignment?)"; return 1; }   # STGSTATIC
  _gk_defs=$(awk '/^selftest\(\) \{$/ { on = 1; next } on && /^selftest_[A-Za-z0-9_]+[ \t]*\([ \t]*\)[ \t]*\{/ { n = $0; sub(/^selftest_/, "", n); sub(/[ \t]*\(.*$/, "", n); print n }' "$STG_SELF") || _gk_defs=""   # STGDEF
  _gk_nl="$NL$_gk_defs$NL"; _gk_seen=" "; _gk_map=" "
  set -f
  for _gk_g in $ST_GROUPS; do
    case $_gk_seen in *" $_gk_g "*) echo "FAIL: prepush-lane: bad group table: group $_gk_g is listed twice in ST_GROUPS"; _gk_bad=1; continue ;; esac
    _gk_seen="$_gk_seen$_gk_g "
    _gk_l=''; eval "_gk_l=\${ST_G_$_gk_g-}"
    case $_gk_l in *[!a-z0-9_' ']*) echo "FAIL: prepush-lane: bad group table: the line of group $_gk_g is outside [a-z0-9_ ]"; _gk_bad=1; continue ;; esac
    _gk_sl=$(sed -n "s/^ST_G_${_gk_g}='\\([a-z0-9_ ]*\\)'\$/\\1/p" "$STG_SELF")
    [ "$_gk_sl" = "$_gk_l" ] || { echo "FAIL: prepush-lane: bad group table: group $_gk_g differs from its one committed literal line (a shadow assignment?)"; _gk_bad=1; continue; }   # STGSTATIC
    set -- $_gk_l
    if [ "$#" -eq 0 ]; then echo "FAIL: prepush-lane: group table: group $_gk_g has no legs"; _gk_bad=1; continue; fi
    for _gk_x in "$@"; do
      case $_gk_nl in *"$NL$_gk_x$NL"*) ;; *) echo "FAIL: prepush-lane: group table: group $_gk_g names an undefined leg $_gk_x"; _gk_bad=1; continue ;; esac
      case $_gk_map in
        *" $_gk_x="*) _gk_o=${_gk_map#*" $_gk_x="}; _gk_o=${_gk_o%% *}; echo "FAIL: prepush-lane: group table: leg $_gk_x is in groups $_gk_o and $_gk_g"; _gk_bad=1 ;;
        *) _gk_map="$_gk_map$_gk_x=$_gk_g " ;;
      esac
    done
  done
  for _gk_x in $_gk_defs; do
    case $_gk_map in *" $_gk_x="*) ;; *) echo "FAIL: prepush-lane: group table: leg $_gk_x is in no group"; _gk_bad=1 ;; esac
  done
  set +f
  [ "$_gk_bad" -eq 0 ] || return 1
  return 0
}

# --- selftest-only helpers (BELOW selftest() on purpose: see the marker above) ---------------
sfx() { if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 (want [$2] got [$3])"; SF=1; fi; }
dump() { printf '%s\n' "$DVOUT" | sed 's/^/      /'; }
want() { if printf '%s\n' "$DVOUT" | grep -q "$2"; then echo "PASS: $1"; else echo "FAIL: $1 — no line matching /$2/"; SF=1; dump; fi; }
wantnot() { if printf '%s\n' "$DVOUT" | grep -q "$2"; then echo "FAIL: $1 — matched /$2/"; SF=1; dump; else echo "PASS: $1"; fi; }
ctxcount() { printf '%s\n' "$DVOUT" | grep -c '^context'"$TAB" || :; }
mkrepo() {   # a self-contained fixture repo: the lane resolves ITS root, so KIT_CI_FILE stays honest
  _d=$(mktemp -d "${TMPDIR:-/tmp}/fx-XXXXXX"); mkdir -p "$_d/.github/workflows" "$_d/conformance"
  for _n in alpha beta verify secret-scan-wired; do printf '#!/bin/sh\nexit 0\n' > "$_d/conformance/$_n.sh"; done
  ln -s alpha.sh "$_d/conformance/link.sh"   # the existence oracle must refuse a SYMLINK
  # the kit marker (green-on-clone.sh's own OR-of-markers): --census is KIT-SELF only; --derive is not.
  mkdir -p "$_d/docs"; : > "$_d/docs/ROADMAP-KIT.md"
  ( cd "$_d" && git init -q ); printf '%s\n' "$_d"
}
# tw <basename> <kind> <ci-shape> <local-argv> <expect-rc> <budget-s> <reason> — append a twin row to the CURRENT fixture repo's table (tabs built here, so a leg never embeds one).
tw() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" >> "$d/conformance/prepush-twins.tsv"; }
# cs <repo> [args...] -> DVOUT/DVRC for a --census run
cs() { _r=$1; shift; DVOUT=$( cd "$_r" && sh "$LANE" --census "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
# mkci <<'YAML' … YAML -> $d, a fresh fixture repo whose ci.yml BODY starts at line 2 (`name: fx`).
mkci() { d=$(mkrepo); { printf 'name: fx\n'; cat; } > "$d/.github/workflows/ci.yml"; }
# mkcin <run-text…> — a one-job fixture with ONE STEP PER ARGUMENT, first step at body line 5, so
# every `${TAB}j1${TAB}5${TAB}` assertion reads the same as the equivalent mkci heredoc. mkci1 is the
# one-step case. Shared by the legs that differ only in those lines: a fixture is not an assertion.
mkcin() { d=$(mkrepo); { printf 'name: fx\njobs:\n  j1:\n    steps:\n'
  for _s in "$@"; do printf '      - run: %s\n' "$_s"; done; } > "$d/.github/workflows/ci.yml"; }
mkci1() { mkcin "$1"; }
# jd <job-name> <job-level-key> — APPEND a job carrying one key and one `sh conformance/alpha.sh` step.
jd() { printf '  %s:\n    %s\n    steps:\n      - run: sh conformance/alpha.sh\n' "$1" "$2" >> "$d/.github/workflows/ci.yml"; }
# dv <repo> [args...] -> DVOUT/DVRC
dv() { _r=$1; shift; DVOUT=$( cd "$_r" && sh "$LANE" --derive "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }

selftest_grammar() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh --selftest
      - run: 'sh conformance/beta.sh --dir . profiles/x'
      - run: sh conformance/alpha.sh --head ${{ github.sha }}
      - run: sh conformance/alpha.sh; echo done
      - run: sh conformance/alpha.sh --x `id`
      - run: sh conformance/alpha.sh /etc/passwd
      - run: sh conformance/alpha.sh ~/x
      - run: sh conformance/alpha.sh ../secrets
      - run: sh conformance/Alpha.sh
      - run: sh conformance/sub/alpha.sh
      - run: sh conformance/nosuch.sh
      - run: sh conformance/link.sh
      - run: sh conformance/alpha.sh -rf
      - uses: some/action@v1
        with:
          run: sh conformance/verify.sh
      - run: sh conformance/beta.sh
        with:
          shell: bash
      -
        run: sh conformance/alpha.sh
      - run: sh conformance/beta.sh --x
YAML
  dv "$d"
  sfx "grammar: rc 0" 0 "$DVRC"
  want "grammar: a plain --selftest invocation derives"    "^selftest${TAB}j1${TAB}5${TAB}alpha${TAB}--selftest$"
  want "grammar: a quoted whole value derives its argv"    "^core-live${TAB}j1${TAB}6${TAB}beta${TAB}--dir \. profiles/x$"
  want "grammar: \${{ }} is context"                        "context.*expression"
  # 8 `;` · 9 backtick · 10 absolute · 11 `~` · 12 `..` operand — each refused, none executed
  for _l in 8 9 10 11 12; do want "grammar: line $_l is context" "^context${TAB}j1${TAB}$_l${TAB}"; done
  want "grammar: an uppercase basename is context"          "^context${TAB}j1${TAB}13${TAB}.*closed charset"
  want "grammar: a slashed basename is context"             "^context${TAB}j1${TAB}14${TAB}.*closed charset"
  want "grammar: a missing script is context"               "^context${TAB}j1${TAB}15${TAB}.*no such regular file"
  want "grammar: a SYMLINK script is context (regular files only)" "^context${TAB}j1${TAB}16${TAB}.*no such regular file: conformance/link\.sh"
  want "grammar: a bare operand may not start with a dash" "^context${TAB}j1${TAB}17${TAB}.*closed charset: -rf"
  wantnot "grammar: a run: under with: is an action input, never a step run" "${TAB}verify${TAB}"
  wantnot "grammar: a shell: under with: does not disqualify the step"      "^context${TAB}j1${TAB}21"
  want "grammar: a step whose own run: sits at the step key indent derives" "^core-live${TAB}j1${TAB}21${TAB}beta${TAB}$"
  want "grammar: a lone \`-\` step opener does not swallow its run:" "^core-live${TAB}j1${TAB}25${TAB}alpha${TAB}$"
  want "grammar: the step AFTER a lone-\`-\` step still derives" "^core-live${TAB}j1${TAB}26${TAB}beta${TAB}--x$"
  sfx "grammar: exactly eleven context lines" 11 "$(ctxcount)"
}

# H1: a MULTI-LINE PLAIN SCALAR run:. YAML folds the continuation into ONE command, so deriving the
# first physical line alone runs a TRUNCATED invocation and reports it OK. Both shapes — an operand
# continuation and an `&&` continuation — are context, and the folded mention is UNACCOUNTED.
selftest_continuation() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh
          --dir /etc
      - run: sh conformance/beta.sh
          && sh conformance/alpha.sh
      - run: sh conformance/alpha.sh --selftest
      - {run: sh conformance/beta.sh, if: false}
      - run: sh conformance/beta.sh
          - --dir /etc
YAML
  dv "$d"
  want "continuation: a FLOW-MAPPING step is context, never silently dropped (L5)" "^context${TAB}j1${TAB}10${TAB}-${TAB}flow-mapping step$"
  want "continuation: an operand continuation makes the WHOLE step context" "^context${TAB}j1${TAB}5${TAB}-${TAB}multi-line plain scalar$"
  want "continuation: an \`&&\` continuation likewise"                       "^context${TAB}j1${TAB}7${TAB}-${TAB}multi-line plain scalar$"
  wantnot "continuation: no TRUNCATED invocation is derived"                "${TAB}alpha${TAB}$"
  want "continuation: a \`- \`-led DEEPER line folds too — Psych reads \`beta.sh - --dir /etc\` (I1)" "^context${TAB}j1${TAB}11${TAB}-${TAB}multi-line plain scalar$"
  wantnot "continuation: the dash-led fold derives no truncated argv"       "${TAB}beta${TAB}$"
  want "continuation: a one-line plain scalar is untouched (no over-trigger)" "^selftest${TAB}j1${TAB}9${TAB}alpha${TAB}--selftest$"
  cs "$d"; sfx "continuation: the census reds on the folded step" 1 "$DVRC"
  want "continuation: and the folded mention is UNACCOUNTED" "^5${TAB}alpha${TAB}UNACCOUNTED$"
  want "continuation: the dash-led fold is UNACCOUNTED too"  "^11${TAB}beta${TAB}UNACCOUNTED$"
}

selftest_block_scalar() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: |
          sh conformance/alpha.sh --selftest
          sh conformance/beta.sh
      - run: |
          cd sub
          sh conformance/alpha.sh
      - run: |
          sh conformance/alpha.sh --dir . \
            --extra
      - run: >
          sh conformance/alpha.sh
      - run: |
          echo "running conformance/alpha.sh"
          cat <<EOF
          EOF
      - run: |
          set +e
          sh conformance/alpha.sh
          rc=$?
YAML
  dv "$d"
  want "block: an all-conforming block derives every line (1/2)" "^selftest${TAB}j1${TAB}6${TAB}alpha${TAB}--selftest$"
  want "block: an all-conforming block derives every line (2/2)" "^core-live${TAB}j1${TAB}7${TAB}beta${TAB}$"
  want "block: a cd line makes the WHOLE step context"           "^context${TAB}j1${TAB}8${TAB}-${TAB}block scalar is not all-conforming"
  want "block: a trailing backslash makes the step context"      "^context${TAB}j1${TAB}11${TAB}-${TAB}block scalar"
  want "block: a folded scalar is always context"                "^context${TAB}j1${TAB}14${TAB}-${TAB}block scalar is not all-conforming: folded scalar"
  want "block: a heredoc/echo mention is context"                "^context${TAB}j1${TAB}16${TAB}-${TAB}block scalar"
  want "block: a set +e wrapper is context"                      "^context${TAB}j1${TAB}20${TAB}-${TAB}block scalar"
  wantnot "block: no line of a refused block is ever derived"    "${TAB}alpha${TAB}--dir"
  sfx "block: exactly five context lines" 5 "$(ctxcount)"
}

selftest_disqualifiers() {
  # The STEP-level disqualifiers need three steps in one job, so that job stays a heredoc; each JOB-level
  # one is the same four lines around a single key, so `jd` writes them — asserted by JOB NAME, never by line number, which is exactly why the shared builder is safe here.
  mkci <<'YAML'
jobs:
  j-steps:
    steps:
      - if: always()
        run: sh conformance/alpha.sh
      - working-directory: sub
        run: sh conformance/alpha.sh
      - shell: bash
        run: sh conformance/alpha.sh
YAML
  jd j-iffalse 'if: false'
  jd j-ifexpr "if: github.event_name == 'pull_request'  # only on PRs"
  jd j-defaults 'defaults: {run: {shell: bash}}'
  jd j-matrix 'strategy: {matrix: {shard: [1, 2]}}'
  jd j-services 'services: {postgres: {image: postgres:16}}'
  jd cf-heavy 'strategy: {matrix: {shard: [1]}}'
  dv "$d"
  want "disq: job if: false is context"          "^context${TAB}j-iffalse${TAB}.*job if: false"
  want "disq: a job if: EXPRESSION derives, disclosed as CI-conditional" "^core-live${TAB}j-ifexpr${TAB}.*${TAB}alpha${TAB}${TAB}CI-conditional job (if: github.event_name"
  wantnot "disq: a job if: expression is not silently dropped" "^context${TAB}j-ifexpr${TAB}"
  want "disq: a job defaults: block is context"  "^context${TAB}j-defaults${TAB}.*job key defaults:"
  want "disq: a matrix strategy is context"      "^context${TAB}j-matrix${TAB}.*job key strategy:"
  want "disq: a services: block is context"      "^context${TAB}j-services${TAB}.*job key services:"
  want "disq: a step if: is context"             "^context${TAB}j-steps${TAB}.*step key if:"
  want "disq: working-directory: is context"     "^context${TAB}j-steps${TAB}.*step key working-directory:"
  want "disq: shell: is context"                 "^context${TAB}j-steps${TAB}.*step key shell:"
  wantnot "disq: a trailing YAML comment is stripped from the disclosed if:" "only on PRs"
  want "disq: PRECEDENCE — matrix inside a cf-* job is context, not heavy" "^context${TAB}cf-heavy${TAB}"
  wantnot "disq: PRECEDENCE — the cf-* job yields no heavy row"            "^heavy${TAB}cf-heavy"
  # The shipped adopter profile: its verify.sh step sits in a job carrying `services:` — a §3.1 disqualifier — so the honest verdict is CONTEXT (judgment call, reported to the reviewer).
  if [ -n "$KROOT" ] && [ -f "$KROOT/profiles/typescript-node/ci.yml" ]; then
    dv "$KROOT" --ci-file profiles/typescript-node/ci.yml
    # The point of this leg is "the shipped profile's verify.sh step is CONTEXT, never a local twin" — NOT which disqualifier names it:
    # services: detection itself is proven on the j-services fixture above. Since ADOPTER-KIT-SELFTESTS-ON-CHANGE the step's
    # `${KIT_CHANGED:+…}` operand is refused earlier (closed charset), so either reason is the honest context verdict.
    if printf '%s\n' "$DVOUT" | grep -Eq "^context${TAB}ci${TAB}[0-9]+${TAB}.*(job key services:|operand outside the closed charset)"; then echo "PASS: disq: the adopter profile verify.sh step is context (services: or the closed-charset operand rule)"
    else echo "FAIL: disq: the adopter profile verify.sh step is not context — no job-ci context line citing services: or the closed charset"; SF=1; dump; fi
    wantnot "disq: the adopter profile verify.sh step is never derived as a core-live twin" "^core-live${TAB}ci${TAB}[0-9]*${TAB}verify${TAB}"
    # the premise the comment above states: the profile job still carries services:
    if grep -Eq '^[[:space:]]+services:' "$KROOT/profiles/typescript-node/ci.yml"; then echo "PASS: disq: the adopter profile job still carries services:"
    else echo "FAIL: disq: the adopter profile no longer carries services: — re-read this leg's premise"; SF=1; fi
  fi
}

# env is NEVER applied at ANY level (design §3.1, C15): a literal, non-sensitive workflow/job/step env leaves the step derivable and its names DISCLOSED, never exported.
selftest_env_not_applied() {
  mkci <<'YAML'
env:
  DOCKER_TAG: v1
jobs:
  j1:
    env:
      DATABASE_URL: postgres://localhost/app
    steps:
      - env:
          GH_TOKEN: abc
        run: sh conformance/alpha.sh
      - env:
          BUILD_ID: 7
        run: sh conformance/beta.sh
  j2:
    env:
      SOMETHING: ${{ github.ref }}
    steps:
      - run: sh conformance/alpha.sh
YAML
  dv "$d"
  want "env: a sensitive step env name is context"  "^context${TAB}j1${TAB}.*sensitive name: GH_TOKEN"
  want "env: literal workflow + job + step env names disclosed, none applied" "^core-live${TAB}j1${TAB}14${TAB}beta${TAB}${TAB}job env not applied: DOCKER_TAG, DATABASE_URL, BUILD_ID$"
  want "env: a \${{ }} job env value is context"     "^context${TAB}j2${TAB}.*expression: SOMETHING"
}

# Document-level keys bind the WHOLE file wherever they sit — hence the pre-scan pass.
selftest_doc_level() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh
  j2:
    steps:
      - run: sh conformance/beta.sh
defaults:
  run:
    shell: bash
YAML
  dv "$d"
  want "doc: a defaults: AFTER jobs: disqualifies an ALREADY-FLUSHED job" "^context${TAB}j1${TAB}.*workflow-level defaults:"
  wantnot "doc: a late defaults: leaves nothing derived" "^core-live${TAB}j"
  mkci <<'YAML'
env:
  GH_TOKEN: abc
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh
YAML
  dv "$d"
  want "doc: a sensitive WORKFLOW env disqualifies every step" "^context${TAB}j1${TAB}.*workflow env carries a sensitive name: GH_TOKEN"
  wantnot "doc: a sensitive workflow env leaves nothing derived" "^core-live${TAB}j"
}

selftest_ci_file() {
  one_step
  cp "$d/.github/workflows/ci.yml" "$d/.github/workflows/other.yml"
  dv "$d" --ci-file /etc/hosts; sfx "ci-file: a path outside the repo root is rc 2" 2 "$DVRC"
  dv "$d" --ci-file ../../../../etc/hosts; sfx "ci-file: a .. escape is rc 2" 2 "$DVRC"
  # the ROOT RULE holds in EVERY mode: --census off-kit must not let its N/A swallow an outside path.
  rm -f "$d/docs/ROADMAP-KIT.md"
  cs "$d" --ci-file /etc/hosts; sfx "ci-file: --census off-kit still refuses a path outside the root (rc 2)" 2 "$DVRC"
  cs "$d"; sfx "ci-file: --census off-kit is N/A rc 0 for a path INSIDE the root" 0 "$DVRC"
  want "ci-file: the off-kit census says N/A" "^N/A: census is kit-self"
  # An adopter export (or a GitLab adopter) has NO ci.yml at all: the kit-self N/A must land BEFORE the existence rule, so this is rc 0, not rc 2.
  rm -f "$d/.github/workflows/ci.yml"
  cs "$d"; sfx "ci-file: --census off-kit with NO default ci.yml is N/A rc 0" 0 "$DVRC"
  want "ci-file: the no-ci.yml off-kit census still says N/A" "^N/A: census is kit-self"
  cp "$d/.github/workflows/other.yml" "$d/.github/workflows/ci.yml"
  : > "$d/docs/ROADMAP-KIT.md"
  dv "$d" --ci-file .github/workflows/nope.yml; sfx "ci-file: a path naming NOTHING under the root is a usage error (rc 2)" 2 "$DVRC"
  dv "$d" --ci-file .github/workflows/other.yml; sfx "ci-file: a non-default file under the root still derives (rc 0)" 0 "$DVRC"
  want "ci-file: a non-default file is marked UNVERIFIED" "^# UNVERIFIED: derived from a non-CI file$"
  want "ci-file: the header names the file"               "^# ci-file: \.github/workflows/other\.yml$"
  DVOUT=$( cd "$d" && KIT_CI_FILE=.github/workflows/other.yml sh "$LANE" --derive 2>&1 ) && DVRC=0 || DVRC=$?
  want "ci-file: KIT_CI_FILE is honoured"                 "^# ci-file: \.github/workflows/other\.yml$"
  dv "$d"; wantnot "ci-file: the default file is NOT marked UNVERIFIED" "^# UNVERIFIED"
  printf 'name: fx\nsteps: []\n' > "$d/.github/workflows/bad.yml"
  dv "$d" --ci-file .github/workflows/bad.yml; sfx "ci-file: a workflow with no jobs: block is UNVERIFIED (rc 1)" 1 "$DVRC"
  want "ci-file: the UNVERIFIED reason is named" "unparseable ci.yml"
  # --help is rc 2 — the kit's usage convention (sparkwright-verbs.sh locks it live through the router). The usage block is SED-EXTRACTED from this file's header: its anchors bind.
  DVOUT=$(sh "$LANE" --help 2>&1) && DVRC=0 || DVRC=$?
  sfx "ci-file: --help exits 2 (the kit's usage convention)" 2 "$DVRC"
  wantnot "ci-file: --help prints the usage block, not the script body" "^set -eu$"
  want "ci-file: --help prints the usage line" "^Usage: sh conformance/prepush-lane\.sh"
  # NO ARGUMENT is THE RUN (task 3): `sparkwright prepush` takes no mode flag. Only --help is rc 2.
  commit_fx; rn "$d"; want "ci-file: no argument RUNS and ends on the verdict" "^PARITY-CORE: "
  # M1: in RUN mode the UNVERIFIED header owes a matching VERDICT — the LAST line, and nothing ran.
  rn "$d" --ci-file .github/workflows/other.yml
  sfx "ci-file: a non-default file in a RUN is UNVERIFIED on the LAST line" "PARITY-CORE: UNVERIFIED (derived from a non-CI file: .github/workflows/other.yml)" "$(lastline)"
  wantnot "ci-file: and the non-CI derivation is never executed" "^  OK  "
  # liveness anchor: the kit's own ci.yml. Kit-self only; N/A elsewhere.
  if [ -n "$KROOT" ] && grep -q '^# Kit-own CI' "$KROOT/$CI_DEFAULT" 2>/dev/null; then
    dv "$KROOT"
    sfx "ci-file: the kit's real ci.yml derives (rc 0)" 0 "$DVRC"
    _n=$(printf '%s\n' "$DVOUT" | grep -cv '^#' || :)
    if [ "$_n" -ge 200 ]; then echo "PASS: ci-file: the real ci.yml yields $_n lines (>= 200)"
    else echo "FAIL: ci-file: the real ci.yml yielded only $_n lines (< 200)"; SF=1; fi
  else
    echo "PASS: ci-file: N/A — not the kit tree (the >= 200 liveness anchor is kit-self only)"
  fi
}

# --- task 2: the two-stage census and the twin table ------------------------------------------
# A "new step in no bucket" is a mention the lane neither DERIVES nor has a row for: here a conforming
# invocation a step `if:` pushes into context. The same step WITHOUT it derives — both directions, one leg.
selftest_census_unbucketed() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh --selftest
      - if: always()
        run: sh conformance/beta.sh --new-flag
YAML
  cs "$d"; sfx "census: a conforming step in NO bucket, with no row, reds the census" 1 "$DVRC"
  want "census: the unbucketed mention is NAMED"    "^7${TAB}beta${TAB}UNACCOUNTED$"
  want "census: the derived mention is accounted"   "^5${TAB}alpha${TAB}derived$"
  want "census: the summary counts both directions" "^# census: 2 mentions · 1 derived .* 1 UNACCOUNTED"
  mkcin 'sh conformance/alpha.sh --selftest' 'sh conformance/beta.sh --new-flag'
  cs "$d"; sfx "census: the SAME step without the disqualifier derives and the census is clean" 0 "$DVRC"
  # liveness: the kit's own ci.yml against the SHIPPED table. Kit-self only.
  if [ -n "$KROOT" ] && grep -q '^# Kit-own CI' "$KROOT/$CI_DEFAULT" 2>/dev/null; then
    cs "$KROOT"; sfx "census: the kit's real ci.yml + the shipped table is clean (rc 0)" 0 "$DVRC"
    want "census: the live summary is printed" "^# census: [0-9]* mentions"
  else
    echo "PASS: census: N/A — not the kit tree (the live-census anchor is kit-self only)"
  fi
}

# The denominator does NOT depend on the tokenizer: an unparseable mention is still counted, and so is a basename outside [a-z0-9-]+ (for which no row can even be written).
selftest_census_denominator() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: |
          cd sub
          sh conformance/alpha.sh
YAML
  cs "$d"; sfx "census/denominator: an unparseable shape (cd-prefixed block) still reds" 1 "$DVRC"
  want "census/denominator: the unparseable mention is named" "^7${TAB}alpha${TAB}UNACCOUNTED$"
  mkci1 'sh conformance/Foo_bar.v2.sh'
  cs "$d"; sfx "census/denominator: an off-convention basename reds" 1 "$DVRC"
  want "census/denominator: the off-convention basename is named" "^5${TAB}Foo_bar\.v2${TAB}UNACCOUNTED$"
}

selftest_census_negative() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      # a comment mentioning conformance/beta.sh must not count
      - name: this step name mentions conformance/beta.sh too
        run: sh conformance/alpha.sh
YAML
  cs "$d"; sfx "census/negative: a comment-only and a name:-only mention are not counted (rc 0)" 0 "$DVRC"
  want "census/negative: exactly ONE mention is counted"  "^# census: 1 mentions · 1 derived"
  wantnot "census/negative: nothing is unaccounted"       "${TAB}UNACCOUNTED$"
}

selftest_twin_stale() {
  one_step
  tw alpha twin 'sh conformance/alpha.sh --gone-from-ci' 'alpha.sh --selftest' 0 '' ''
  cs "$d"; sfx "twin/stale: a row whose ci-shape matches no denominator line reds" 1 "$DVRC"
  want "twin/stale: the stale row is named" "^# STALE ROW: alpha twin"
}

# Accounting is by SHAPE (C19): a SECOND, differently-shaped invocation of a twinned check must surface rather than hide behind the first row's basename.
selftest_twin_cishape() {
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: 'if sh conformance/alpha.sh; then echo ok; fi'
      - run: |
          out=$(sh conformance/alpha.sh --x)
YAML
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --selftest' 0 '' ''
  cs "$d"; sfx "twin/ci-shape: a twinned basename in a SECOND shape reds" 1 "$DVRC"
  want "twin/ci-shape: the covered shape is accounted by the row" "^5${TAB}alpha${TAB}twin:alpha$"
  want "twin/ci-shape: the uncovered shape is UNACCOUNTED"        "^7${TAB}alpha${TAB}UNACCOUNTED$"
}

selftest_heavy_rows() {
  one_step
  tw alpha heavy '' '' '' '' 'slow, but nobody measured it'
  cs "$d"; sfx "heavy: a heavy row without budget-s reds" 1 "$DVRC"
  want "heavy: the malformed row is named" "TWIN-TABLE MALFORMED: .*needs an integer budget-s"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/alpha.sh; echo also-here'
  tw alpha heavy '' '' '' 600 'measured 300s x 2'
  cs "$d"; sfx "heavy: a heavy row NEVER accounts a mention" 1 "$DVRC"
  want "heavy: its derived invocation stays in the numerator" "^5${TAB}alpha${TAB}derived$"
  want "heavy: the context mention is still UNACCOUNTED"      "^6${TAB}alpha${TAB}UNACCOUNTED$"
  want "heavy: the row is counted as heavy, subtracting nothing" "· 1 heavy rows"
  # M-4: a heavy row annotates an invocation IN the numerator; one whose check no longer derives annotates nothing and would leave --slow inert — a census red, named.
  one_step
  tw beta heavy '' '' '' 60 'fixture: a heavy row for a check ci.yml no longer runs'
  cs "$d"; sfx "heavy: a heavy row whose check no longer derives reds the census" 1 "$DVRC"
  want "heavy: the stale heavy row is named" "^# STALE HEAVY ROW: beta"
}

selftest_twin_grammar() {
  mkci1 "'if sh conformance/alpha.sh; then echo ok; fi'"
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --x $(id)'   0 '' ''
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --x `id`'    0 '' ''
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh "--x"'       0 '' ''
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --b {nope}'  0 '' ''
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh /etc/passwd' 0 '' ''
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --a {branch}.{branch}' 0 '' ''
  cs "$d"; sfx "twin/grammar: a table of refused rows reds" 1 "$DVRC"
  want "twin/grammar: a \$( row is refused"        'MALFORMED.*forbidden character.*\$(id)'
  want "twin/grammar: a backtick row is refused"   'MALFORMED.*forbidden character.*`id`'
  want "twin/grammar: a quoted row is refused"     'MALFORMED.*forbidden character.*"--x"'
  # the MECHANISM'S OWN wording: a widened gsub is caught a layer later, in words this does NOT match.
  want "twin/grammar: a placeholder outside the closed set is refused" 'MALFORMED.*placeholder outside .*{nope}'
  want "twin/grammar: a row the SCANNER refuses is reported not executable" 'MALFORMED: alpha: twin row is NOT EXECUTABLE.*alpha\.sh /etc/passwd'
  # A repeated placeholder must be refused at READ time: neutralised, the row sails through the executable check and would then run with a literal `{branch}`.
  want "twin/grammar: a token repeating a placeholder is MALFORMED" 'MALFORMED.*repeats a placeholder within one token.*{branch}\.{branch}'
  wantnot "twin/grammar: the repeating row accounts nothing" "${TAB}alpha${TAB}twin:"
  mkci1 "'if sh conformance/alpha.sh --head x; then echo ok; fi'"
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --head {head}' 0 '' ''
  cs "$d"; sfx "twin/grammar: a row inside the grammar AND the closed placeholder set passes (rc 0)" 0 "$DVRC"
  want "twin/grammar: the valid row accounts its mention" "^5${TAB}alpha${TAB}twin:alpha$"
}

# The SAME code path task 3's runner uses: placeholders into POSITIONAL PARAMETERS, never a string.
selftest_injection() {
  PH_BRANCH="x;\$(touch $WORK/pwned)"; _inj=$(subst_argv 'alpha.sh --branch {branch}'); PH_BRANCH=""
  sfx "injection: the argv is exactly three tokens" 3 "$(printf '%s\n' "$_inj" | wc -l | tr -d ' ')"
  if printf '%s\n' "$_inj" | grep -qxF "x;\$(touch $WORK/pwned)"
  then echo "PASS: injection: the hostile branch is ONE LITERAL token"
  else echo "FAIL: injection: the hostile branch did not survive as one literal token"; SF=1
       printf '%s\n' "$_inj" | sed 's/^/      /'; fi
  if [ -e "$WORK/pwned" ]
  then echo "FAIL: injection: the substituted command RAN — $WORK/pwned exists"; SF=1
  else echo "PASS: injection: nothing executed (no pwned file)"; fi
  # SINGLE PASS: a value that itself looks like a placeholder is NOT expanded a second time.
  PH_BRANCH='v{head}'; PH_HEAD=HD
  _inj=$(subst_argv '{branch}'); PH_BRANCH=""; PH_HEAD=""
  sfx "injection: a value containing a placeholder is one literal token" 'v{head}' "$_inj"
  sfx "injection: and it is exactly ONE token" 1 "$(printf '%s\n' "$_inj" | wc -l | tr -d ' ')"
}

# --- task 3: the runner (scrub, shim, bounds, listing, flags, verdict) ------------------------
# Every run leg drives a FIXTURE repo with FIXTURE checks under the lane's work root, never the kit's real checks (the only live anchors are --derive/--census, above).
commit_fx() { ( cd "$d" && git add -A && git -c user.email=f@x -c user.name=f commit -qm fx ) >/dev/null; }
mkchk() { printf '#!/bin/sh\n%s\n' "$2" > "$d/conformance/$1.sh"; }
# rn <repo> [args…] -> DVOUT/DVRC for a RUN. `--base HEAD` keeps a fixture off origin/main; a later --base in [args…] wins, which is how the base legs drive the validator.
rn() { _r=$1; shift; DVOUT=$( cd "$_r" && sh "$LANE" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
env_rn() { _r=$1; _e=$2; _v=$3; shift 3
  DVOUT=$( cd "$_r" && export "$_e=$_v" && sh "$LANE" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
lastline() { printf '%s\n' "$DVOUT" | sed -n '$p'; }
workroot() { printf '%s\n' "$DVOUT" | sed -n 's/^# work root: \([^ ]*\) .*/\1/p' | sed -n 1p; }
one_step() { mkci1 'sh conformance/alpha.sh'; }

# need_cls <leg> — the docs-only legs must use CI'S OWN classifier (D-240903-3), so it is copied into the fixture; rc 1 (N/A, off the kit tree) stands the leg down rather than asserting nothing.
need_cls() { [ -n "$KROOT" ] && [ -f "$KROOT/conformance/ci-classify-changes.sh" ] ||
    { echo "PASS: $1: N/A — ci-classify-changes.sh is not in this tree"; return 1; }
  cp "$KROOT/conformance/ci-classify-changes.sh" "$d/conformance/"; }
# §3.4, and M-5: `adopter-told` twins only because every child's TMPDIR is this run's work root.
selftest_scrub() {
  # Every BLANKET unset_pfx is probed by a name NOTHING else in the lane assigns (reviewer I-2): GIT_*
  # through GIT_SSH_COMMAND/GIT_DIR, never through GIT_CONFIG_GLOBAL — the scrub ASSIGNS that one two
  # lines later, so it survives the prefix-unset being deleted outright and proves nothing.
  one_step; mkchk alpha 'printf "gh=[%s] ssh=[%s] kit=[%s] gsc=[%s] gdir=[%s] bc=[%s] pp=[%s] jira=[%s%s] gcg=[%s] lc=[%s] home=[%s] tmp=[%s] gol=[%s]\n" "${GH_TOKEN-}" "${SSH_AUTH_SOCK-}" "${KIT_NOSE-}" "${GIT_SSH_COMMAND-}" "${GIT_DIR-}" "${BOARD_CLAIM_X-}" "${PREPUSH_X-}" "${JIRA_EMAIL-}" "${JIRA_TOKEN-}" "${GIT_CONFIG_GLOBAL-}" "${LC_ALL-}" "$HOME" "$TMPDIR" "${GIT_OPTIONAL_LOCKS-}" > "$PWD/env.out"'
  commit_fx
  # GIT_DIR is paired with GIT_WORK_TREE so the LANE's own git still works: unpaired, it points the lane itself at another repo — a different question (rc 2, "not a git repository").
  DVOUT=$( cd "$d" && GH_TOKEN=tok SSH_AUTH_SOCK=/tmp/s KIT_NOSE=1 GIT_SSH_COMMAND='ssh -i /k' GIT_DIR=$d/.git GIT_WORK_TREE=$d BOARD_CLAIM_X=1 PREPUSH_X=1 JIRA_EMAIL=e@x JIRA_TOKEN=jt sh "$LANE" --base HEAD --warranted 2>&1 )  # --warranted: the probe is a core-live check
  _wr=$(workroot); _env=$(cat "$d/env.out" 2>/dev/null || echo MISSING)
  sfx "scrub: every scrubbed prefix is empty, HOME is under the work root, LC_ALL is C, and GIT_OPTIONAL_LOCKS is 0 (PL4: set after the GIT_ prefix is unset, so it survives it)" "gh=[] ssh=[] kit=[] gsc=[] gdir=[] bc=[] pp=[] jira=[] gcg=[/dev/null] lc=[C] home=[$_wr/empty] tmp=[$_wr/tmp] gol=[0]" "$_env"
  # PL4 mutant: the assignment deleted (the export then marks an unset name: the arm sees nothing)
  trmut pl4 -e '/^    GIT_CONFIG_GLOBAL=\/dev\/null; /s/; GIT_OPTIONAL_LOCKS=0//'
  [ -z "$TRM" ] || { rm -f "$d/env.out"; DVOUT=$( cd "$d" && sh "$TRM" --base HEAD --warranted 2>&1 ) || :
    sfx "PL4 mutant: with the assignment gone the arm reads gol=[] (the cell is RED)" "yes" "$(grep -q 'gol=\[\]$' "$d/env.out" 2>/dev/null && echo yes || echo no)"; }
}

selftest_docs_only() {
  one_step; mkchk alpha 'exit 0'; need_cls docs-only || return 0
  commit_fx; : > "$d/notes.md"; rn "$d"; sfx "docs-only: rc 0" 0 "$DVRC"
  want "docs-only: the classifier (D-240903-3) says docs-only" "^# docs-only: true$"
  want "docs-only: and nothing heavy is recommended" "none — the delta is docs-only"
  # PREPUSH-CORE-DEFAULT: core-live runs only under --warranted, so the "docs-only never skips the core"
  # half of this leg's intent is proven there (docs-only warrants nothing heavy, the core still runs).
  rn "$d" --warranted; sfx "docs-only: --warranted rc 0" 0 "$DVRC"
  want "docs-only: the core still runs (under --warranted)" "^  OK    core-live "
}

# --no-renames reproduces the SOURCE path, so a rename of a check to .md is not docs-only.
selftest_rename() {
  one_step; mkchk alpha 'exit 0'; need_cls rename || return 0
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD ); mkdir -p "$d/docs"
  ( cd "$d" && git mv conformance/beta.sh docs/x.md ); commit_fx; rn "$d" --base "$_b0"
  want "rename: a rename of a .sh to a .md is NOT docs-only" "^# docs-only: false$"
  want "rename: the source path is in the listing"           "^# listing: 2 path"
}

selftest_newline() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  # --warranted: the core-live set is what the UNVERIFIED stop must keep from running (the default no longer runs it).
  _nl=$(printf 'bad\nname'); : > "$d/$_nl.md"; rn "$d" --warranted; rm -f "$d/$_nl.md"; sfx "newline: a listed path with a newline is non-zero" 1 "$DVRC"
  want "newline: UNVERIFIED NAMING the offending path (git's own quoting prints it safely)" '^PARITY-CORE: UNVERIFIED (newline in a listed path: "bad.nname\.md")$'
  wantnot "newline: nothing was executed" "^  OK  "
  _r=0; ph_newline_ok "/a/b" "feat/x" || _r=$?; sfx "newline: clean substituted values pass" 0 "$_r"
  _r=0; ph_newline_ok "/a/b" "$_nl"   || _r=$?; sfx "newline: a substituted value with a newline is refused (ph_pass prints one token per line)" 1 "$_r"
}

# R-C11 c1 regression (security fix, this fix round): basename_ok/base_ok must refuse an embedded
# newline, not just match one LINE of a multi-line value (a per-line `grep -qx` would pass a value
# like `printf 'ok\n-rf'` if ANY one of its lines matched the charset). Locks the fix at three sites:
# the two typed flags that call the predicates through die2, and a direct call to each predicate
# itself (the same pattern selftest_newline uses above for ph_newline_ok).
selftest_newline_charset() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  _nlb=$(printf 'a\n-rf')
  rn "$d" --non-vacuity "$_nlb"
  sfx "newline-charset: --non-vacuity with an embedded newline is rc 2" 2 "$DVRC"
  want "newline-charset: --non-vacuity names the closed charset refusal" \
    '^prepush-lane: --non-vacuity basename outside \[a-z0-9\.-\]+, and never starting with a dash:'

  _nlr=$(printf 'HEAD\n-x')
  DVOUT=$( cd "$d" && sh "$LANE" --base "$_nlr" 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "newline-charset: --base with an embedded newline is rc 2" 2 "$DVRC"
  want "newline-charset: --base names the closed charset refusal" \
    '^prepush-lane: --base outside the closed charset \[A-Za-z0-9\._/-\]+:'

  _r=0; basename_ok "$(printf 'ok\n;id x')" || _r=$?
  sfx "newline-charset: basename_ok direct-call refuses an embedded newline" 1 "$_r"
  _r=0; base_ok "$(printf 'HEAD\nmain')" || _r=$?
  sfx "newline-charset: base_ok direct-call refuses an embedded newline" 1 "$_r"
}

selftest_base() {
  one_step; mkchk alpha 'exit 0'; commit_fx; rn "$d" --base --output=x; sfx "base: a leading dash is rc 2, never a git operand" 2 "$DVRC"
  rn "$d" --base 'a..b';     sfx "base: a '..' ref is rc 2" 2 "$DVRC"
  rn "$d" --base 'x;id';     sfx "base: a ref outside the closed charset is rc 2" 2 "$DVRC"
  rn "$d" --base nosuchref;  sfx "base: a ref that is no commit is rc 2" 2 "$DVRC"
  rn "$d"; want "base: a valid base is named with its commit" "^# base: HEAD ([0-9a-f]"
}

# The ceiling's detection half (§3.7): a heavy row's budget-s IS its ceiling, and exceeding it names the remedy rather than reporting an opaque rc.
selftest_ceiling() {
  one_step; mkchk alpha 'sleep 5'; tw alpha heavy '' '' '' 1 'fixture: a one-second budget'
  commit_fx; rn "$d" --slow; sfx "ceiling: an invocation over its budget is non-zero" 1 "$DVRC"
  want "ceiling: the FAIL names the remedy" "exceeded ceiling — add a heavy row with the measured budget or raise the ceiling"
  sfx "ceiling: the verdict is FAIL" "PARITY-CORE: FAIL" "$(lastline)"
}

selftest_budget() {
  one_step; mkchk alpha 'exit 0'; commit_fx; env_rn "$d" PREPUSH_CEILING_S 5; want "budget: a LOWER ceiling is ignored loudly, and the default stands" "IGNORED: PREPUSH_CEILING_S may only RAISE (5 <= 120) — using 120"
  env_rn "$d" PREPUSH_CEILING_S abc; want "budget: a non-numeric ceiling is ignored loudly" "IGNORED: PREPUSH_CEILING_S is not numeric"
  env_rn "$d" PREPUSH_CEILING_S 300; want "budget: a HIGHER ceiling is honoured" "^# ceiling: 300s/invocation"
}

selftest_floor() {
  _r=0; mem_guard '' 6144  || _r=$?; sfx "floor: an unreadable reading is its own answer" 2 "$_r"
  _r=0; mem_guard abc 6144 || _r=$?; sfx "floor: a non-numeric reading is unreadable, never 'fine'" 2 "$_r"
  _r=0; mem_guard 100 6144 || _r=$?; sfx "floor: below the floor" 1 "$_r"
  _r=0; mem_guard 9999 6144 || _r=$?; sfx "floor: met" 0 "$_r"
  one_step; mkchk alpha 'exit 0'; commit_fx; env_rn "$d" PREPUSH_MEM_FLOOR_MB 3
  want "floor: the env may only RAISE the floor" "IGNORED: PREPUSH_MEM_FLOOR_MB may only RAISE"
  env_rn "$d" PREPUSH_MEM_FLOOR_MB 99999999 --green-on-clone; want "floor: an unmet floor REFUSES the heavy arm" "the green-on-clone arm is refused"
  # PREPUSH-CORE-DEFAULT: core-live is --warranted-only, and --warranted cannot ride with a heavy flag, so
  # "a refused heavy arm does not stop the rest of the run" is proven on a remaining DEFAULT arm: the
  # touched-selftest face (a stub hermetic, as in selftest_core_selftest).
  mkcin 'sh conformance/gamma.sh --selftest'
  mkchk selftest-hermetic 'echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _flb=$(git -C "$d" rev-parse HEAD); mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx   # SWAS-811: committed and capable, so it is a roster target
  env_rn "$d" PREPUSH_MEM_FLOOR_MB 99999999 --base "$_flb" --green-on-clone
  want "floor: the arm is still refused on this fixture"      "the green-on-clone arm is refused"
  want "floor: and the rest of the default still runs (core-selftest)" "^  OK    core-selftest "
}

selftest_argv() {
  one_step; mkchk alpha 'exit 0'; commit_fx; rn "$d" --require; sfx "argv: --require is the explicit spelling of the default" 0 "$DVRC"
  rn "$d" --require --best-effort; sfx "argv: --require with --best-effort is rc 2" 2 "$DVRC"
  rn "$d" --green-on-clone --exports; sfx "argv: two heavy arms in one invocation is rc 2" 2 "$DVRC"
  want "argv: the reason is named" "one heavy arm per invocation"
  rn "$d" --bogus; sfx "argv: an unknown flag is rc 2" 2 "$DVRC"; want "argv: and it is never forwarded" "never forwarded"
  rn "$d" --non-vacuity 'a;id';    sfx "argv: a --non-vacuity operand outside the charset is rc 2" 2 "$DVRC"
  rn "$d" --non-vacuity -rf;       sfx "argv: a --non-vacuity operand with a LEADING DASH is rc 2, never a forwarded flag" 2 "$DVRC"
}

# I-1: the core-selftest FACE — one call to selftest-hermetic.sh --touched under HERMETIC_BASE, with the
# split labels actually EMITTED. The hermetic script is a FIXTURE STUB recording its argv and
# HERMETIC_BASE (the real one is far too heavy, and would make this a live anchor). `gamma` is written
# AFTER commit_fx, so it is UNTRACKED and in the listing = touched; `beta` is committed and untouched.
selftest_core_selftest() {
  mkcin 'sh conformance/gamma.sh --selftest' 'sh conformance/beta.sh --selftest'
  mkchk selftest-hermetic 'printf "base=[%s] argv=[%s]\n" "${HERMETIC_BASE-}" "$*" > "$PWD/herm.out"; echo "TARGET: $1 (both faces)"'
  commit_fx; _csb=$(git -C "$d" rev-parse HEAD); mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx   # SWAS-811: the roster needs the touched script committed and capable
  rn "$d" --base "$_csb" --verbose; sfx "core-selftest: rc 0" 0 "$DVRC"
  want "core-selftest: the touched face RUNS and is labelled core-selftest" "^  OK    core-selftest *conformance/gamma\.sh (both faces)"
  want "core-selftest: the untouched invocations are LISTED, not run" "^# untouched-selftest: 1 derived --selftest invocations NOT run"
  wantnot "core-selftest: the MERGED scanner label never appears in a run report" "^  OK    selftest "
  wantnot "core-selftest: and the core-selftest face does not run the untouched one (only the touched-readers arm may, by its measured budget; SWAS-468)" "^  OK    core-selftest .*beta"
  want "core-selftest: beta appears only under touched-readers (the arm's budget, not the core-selftest face)" "^  OK    touched-readers  *beta --selftest "
  sfx "core-selftest: the hermetic call got the ONE touched path under HERMETIC_BASE=the base" "base=[$_csb] argv=[conformance/gamma.sh]" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  want "core-selftest: the ceiling line prints the selftest budget (a label, not a cutoff, SWAS-840) and the runaway ceiling, not SELFCEIL" "^# ceiling: 120s/invocation (core-selftest: budget 300 s, printed, not a cutoff; runaway ceiling 3600 s of awake time per target, 7200 s for conformance/promotion-verify-wired.sh · other core arms 3600s · heavy arms 3600s"
}

# SWAS-442 (C6): verify.sh's hermetic faces are CI-bound locally, and the verdict never claims they ran. The hermetic script is again a
# recording stub. The fixture commits verify.sh (and gamma) AFTER the base commit, so both are in the listing (`--base <the sha between the commits>`; a later --base wins; the base charset has no `~`).
selftest_local_defer() {
  _ldclause='1 touched selftest(s) NOT ENFORCED locally — CI binds them: conformance/verify.sh'
  # LD1-LD3: verify.sh is the only touched selftest -> the stub is never called, the clause and the H2 note are printed
  mkcin 'sh conformance/verify.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" > "$PWD/herm.out"; echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk verify 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx; rn "$d" --base "$_ldb"; sfx "local-defer: a touched verify.sh alone is rc 0" 0 "$DVRC"
  sfx "local-defer: and the hermetic lane is NOT called for it (no faces run)" "MISSING" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  sfx "local-defer: the verdict is an OK that carries the NOT ENFORCED clause naming verify.sh" "yes" "$(lastline | grep -e '^PARITY-CORE: OK (' | grep -qF -e "${_ldclause})" && echo yes || echo no)"
  want "local-defer: the run says CI's H2 lane grades it" "^# core-selftest: .*NOT ENFORCED locally.*conformance/verify\.sh.*H2 lane"
  wantnot "local-defer: no core-selftest OK line claims a face ran" "^  OK    core-selftest "
  # LD4-LD5 (the load-bearing negative): a non-listed target touched beside verify.sh still runs its faces, and verify.sh is not among them
  mkcin 'sh conformance/verify.sh --selftest' 'sh conformance/gamma.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" > "$PWD/herm.out"; echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk verify 'case ${1-} in --selftest) exit 0 ;; esac'; mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx
  rn "$d" --base "$_ldb"; sfx "local-defer: verify.sh plus a non-listed target is rc 0" 0 "$DVRC"
  sfx "local-defer: the non-listed target's faces RUN, as the only explicit target" "argv=[conformance/gamma.sh]" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  want "local-defer: that run is labelled core-selftest" "^  OK    core-selftest "
  sfx "local-defer: and the clause is still printed" "yes" "$(lastline | grep -qF -e "$_ldclause" && echo yes || echo no)"
  # LD4b (fix round I-1; SWAS-811: one call per target): TWO other touched targets reach the hermetic lane as TWO calls, one path each, sorted — never one joined string
  mkcin 'sh conformance/verify.sh --selftest' 'sh conformance/gamma.sh --selftest' 'sh conformance/delta.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" >> "$PWD/herm.out"; echo "TARGET: $1 (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk verify 'case ${1-} in --selftest) exit 0 ;; esac'
  mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; mkchk delta 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: two other touched targets arrive as two calls, one path each" "argv=[conformance/delta.sh] argv=[conformance/gamma.sh]" "$(tr '\n' ' ' < "$d/herm.out" 2>/dev/null | sed 's/ $//' || echo MISSING)"
  # LD4c: the argv is counted, not just printed (a joined string would be ONE argument)
  mkchk selftest-hermetic 'printf "n=%s\n" "$#" >> "$PWD/herm.out"; echo "TARGET: $1 (both faces)"'
  rm -f "$d/herm.out"; rn "$d" --base "$_ldb"
  sfx "local-defer: and each call counts exactly 1 argument" "n=1 n=1" "$(tr '\n' ' ' < "$d/herm.out" 2>/dev/null | sed 's/ $//' || echo MISSING)"
  # LD6: only a non-listed target touched -> one call for it, by its own path, and no clause
  mkcin 'sh conformance/gamma.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" > "$PWD/herm.out"; echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: a non-listed target alone is called by its own path" "argv=[conformance/gamma.sh]" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  sfx "local-defer: and prints no clause" "no" "$(lastline | grep -qF -e 'NOT ENFORCED locally' && echo yes || echo no)"
  # LD8 (L2): a path that merely CONTAINS the listed name (a nested copy, a backup) is not the listed target: the other target is still called by its path, no clause
  mkcin 'sh conformance/gamma.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" > "$PWD/herm.out"; echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkdir -p "$d/docs/conformance"; printf '#!/bin/sh\n' > "$d/docs/conformance/verify.sh"
  printf '#!/bin/sh\n' > "$d/conformance/verify.sh.bak"; mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: a nested or suffixed verify.sh is not the listed target: the other target is still called by its path" "argv=[conformance/gamma.sh]" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  sfx "local-defer: and prints no clause (the match is the whole line)" "no" "$(lastline | grep -qF -e 'NOT ENFORCED locally' && echo yes || echo no)"
  # LD9 (L1): an other touched target whose name cannot be argv is NAMED in the clause, never silently dropped
  mkcin 'sh conformance/verify.sh --selftest'
  mkchk selftest-hermetic 'printf "argv=[%s]\n" "$*" > "$PWD/herm.out"; echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk verify 'case ${1-} in --selftest) exit 0 ;; esac'
  printf '#!/bin/sh\ncase ${1-} in --selftest) exit 0 ;; esac\n' > "$d/conformance/odd name.sh"; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: with only an out-of-charset other target, no hermetic call is made" "MISSING" "$(cat "$d/herm.out" 2>/dev/null || echo MISSING)"
  sfx "local-defer: the clause names that path as CI-bound" "yes" "$(lastline | grep -qF -e 'conformance/odd name.sh (name outside the argv charset; CI binds it)' && echo yes || echo no)"
  # LD10 (M-1): verify.sh alone must not let a reasonless hermetic-exclusions entry slip past (the lane's own validation is skipped with no call)
  mkcin 'sh conformance/verify.sh --selftest'
  mkchk selftest-hermetic 'echo "TARGET: conformance/gamma.sh (both faces)"'
  commit_fx; _ldb=$(git -C "$d" rev-parse HEAD); mkchk verify 'case ${1-} in --selftest) exit 0 ;; esac'
  printf 'anything.sh\n' > "$d/conformance/hermetic-exclusions.txt"; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: a reasonless exclusions entry beside a touched verify.sh is rc 1" 1 "$DVRC"
  want "local-defer: and the FAIL names the entry" "^  FAIL  core-selftest .*hermetic-exclusions.txt entry 'anything.sh'"
  printf 'anything.sh\tfixture: dispositioned\n' > "$d/conformance/hermetic-exclusions.txt"; commit_fx; rn "$d" --base "$_ldb"
  sfx "local-defer: the same file with a reason is rc 0" 0 "$DVRC"
  # LD7: the exemption is a literal one-entry list, never a pattern
  _ldn=$(grep -c -e "^LOCAL_DEFER_SELFTESTS='conformance/verify\.sh'" "$LANE" || :)
  sfx "local-defer: the exemption is the literal one-entry list" 1 "$_ldn"
}

# SWAS-811 (design docs/architecture/2026-11-10-prepush-names-every-selftest-811-design.md, controls R1-R6 and R8-R19): the touched selftests are run one call per target, inside a wall
# budget, or named — never silent. Every cell drives a kit-tree fixture whose hermetic script is a recording STUB (the real one is far too heavy) and carries ONE named mutant: a sed on a
# COPY of the lane (trmut) that must turn the same scenario RED. The mutation targets are the `# ST…` tags in the lane's own text. A budget small enough to test is a SCALED lane copy
# (the touched-budget cells' idiom: a sed on ST_BUDGET_DEFAULT), never an environment or argv knob.
# stfx <stub-body> [path…] -> $d, _stb: the stub runs <stub-body>; each capable <path> (its own bytes, so its own blob sha) is COMMITTED after the base commit _stb, so the listing is
# the delta against _stb and every path is committed.
stfx() {
  _sb=$1; shift
  one_step; mkchk selftest-hermetic "$_sb"; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
  for _sp in "$@"; do
    mkdir -p "$d/${_sp%/*}"; printf '#!/bin/sh\n# %s\ncase ${1-} in --selftest) exit 0 ;; esac\n' "$_sp" > "$d/$_sp"
  done
  # with no path there is nothing to commit, and `git commit` then exits 1: under `set -e` that ended the whole selftest silently (R8 and R19 call stfx with no path)
  [ "$#" -eq 0 ] || commit_fx
}
# hm — what the recording stub saw, one `argv=[…]` per call, or MISSING when it was never called.
hm() { if [ -f "$d/herm.out" ]; then tr '\n' ' ' < "$d/herm.out" | sed 's/ $//'; else echo MISSING; fi; }
# strun <home> <lane> [VAR=value…] — a RUN of $d against the delta _stb with the cache ON in <home> (the recorded times live there) -> DVOUT/DVRC.
strun() { _sh=$1; _sl=$2; shift 2; DVOUT=$( cd "$d" && env HOME="$_sh" PREPUSH_NO_CACHE=0 "$@" sh "$_sl" --base "$_stb" 2>&1 ) && DVRC=0 || DVRC=$?; }
# stt <home> <blob>=<seconds>… — the times state of <home>: one `@selftest` row per blob (or key) -> where the lane under test looks.
stt() {
  _sth=$1; shift; : > "$WORK/trtab.rows"
  for _stk in "$@"; do printf '@selftest\t%s\t%s\t0\tlocal\t%s\n' "${_stk%%=*}" "${_stk#*=}" "$(date +%s)" >> "$WORK/trtab.rows"; done
  trtab "$_sth"
}
STREC='printf "argv=[%s]\n" "$*" >> "$PWD/herm.out"; echo "TARGET: $1 (both faces)"'
STSLEEP='printf "argv=[%s]\n" "$*" >> "$PWD/herm.out"; sleep 6'
STTRAP='trap "exit 130" TERM INT; printf "argv=[%s]\n" "$*" >> "$PWD/herm.out"; sleep 6 & wait $!'
STFORGE=': > "$TMPDIR/../ctl/wd.fired"; exit 1'
# R1-R4, R6, R8, R11, R15: what is on the roster, and what happens to each entry.
selftest_troster() {
  # R1 — a scripts-only diff (the 192a shape): ONE core-selftest row, ONE call for the script, a roster line
  stfx "$STREC" scripts/x.sh; rn "$d" --base "$_stb"
  sfx "roster/R1: rc 0" 0 "$DVRC"
  want "roster/R1: a scripts-only diff gets ONE core-selftest row for the script" "^  OK    core-selftest *scripts/x\.sh (both faces)"
  sfx "roster/R1: the hermetic lane got the one path, as one call" "argv=[scripts/x.sh]" "$(hm)"
  want "roster/R1: the roster line counts it" "^# touched-selftest roster: 1 (run: 1, CI-bound: 0, named: 0, unmeasured: 1)"
  want "roster/B1: a core run that grades one touched selftest states what it covers (faces a and b; the plain face is CI's)" "^# core-selftest coverage: the 1 touched selftest(s) counted as run were run stripped (face a) and in a fresh clone (face b) on this machine (each row above gives its result); a CORE_FACE_TARGETS entry ran only its --selftest-core cells there; not their plain run on the CI runner's git and OS, which CI's own --selftest run grades"
  trmut r1 -e '/^  selftest_arm   # STARM$/s/.*/  if [ -s "$WORK\/q.sel" ]; then selftest_arm; fi/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; rnl "$TRM" "$d" --base "$_stb"
    sfx "roster/R1 mutant: gated on q.sel again, the script's selftest is neither run nor named (the cell is RED)" MISSING "$(hm)"; }
  # MB1 (SWAS-541) — the coverage statement dropped: B1 reds (the R1 fixture is still the active one)
  trmut mb1 -e '/# STCOVER$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    want "roster/MB1: the mutant still ran the target" "^# touched-selftest roster: 1 (run: 1"
    wantnot "roster/MB1 mutant: with the coverage line deleted the core no longer states what its touched-selftest pass covers (the cell is RED)" "^# core-selftest coverage:"; }
  # R2 — hooks/pre-push is on the roster too
  stfx "$STREC" hooks/pre-push; rn "$d" --base "$_stb"
  want "roster/R2: a hooks/pre-push selftest gets its own core-selftest row" "^  OK    core-selftest *hooks/pre-push (both faces)"
  sfx "roster/R2: and its own call" "argv=[hooks/pre-push]" "$(hm)"
  trmut r2 -e 's/|hooks\/pre-push) ;;$/) ;;/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; rnl "$TRM" "$d" --base "$_stb"
    sfx "roster/R2 mutant: with hooks/pre-push off the roster its selftest is neither run nor named (the cell is RED)" MISSING "$(hm)"; }
  # R3 — a --selftest named only in a comment is not a roster entry
  stfx "$STREC" scripts/y.sh; printf '#!/bin/sh\n# supports --selftest\nexit 0\n' > "$d/scripts/y.sh"; commit_fx; rn "$d" --base "$_stb"
  want "roster/R3: a comment-only --selftest is not on the roster" "^# touched-selftest roster: 0 (run: 0, CI-bound: 0, named: 0, unmeasured: 0)"
  wantnot "roster/B2: a core run that grades no touched selftest prints no coverage statement" "^# core-selftest coverage:"
  sfx "roster/R3: and no call is made" MISSING "$(hm)"
  trmut r3 -e '/# STCOMM$/s|sed [^ ]* |cat |'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R3 mutant: without the comment-strip the script is on the roster (the cell is RED)" "^# touched-selftest roster: 0 "; }
  # R4 — only the top level: scripts/sub/z.sh is off the roster
  stfx "$STREC" scripts/sub/z.sh; rn "$d" --base "$_stb"
  want "roster/R4: a nested script is not on the roster" "^# touched-selftest roster: 0 (run: 0"
  sfx "roster/R4: and no call is made" MISSING "$(hm)"
  trmut r4 -e '/^      \*\/\*\/\*) continue ;;   # STNEST$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R4 mutant: with the nesting arm gone the nested script is on the roster (the cell is RED)" "^# touched-selftest roster: 0 "; }
  # R6 — verify.sh is named CI-bound with its job and never called; the other target is run
  stfx "$STREC" scripts/x.sh conformance/verify.sh; rn "$d" --base "$_stb"
  want "roster/R6: verify.sh is named CI-bound, with its job" "^# core-selftest: .*NOT ENFORCED locally.*conformance/verify\.sh.*H2 lane"
  sfx "roster/R6: only the other target is called" "argv=[scripts/x.sh]" "$(hm)"
  want "roster/R6: the roster line counts both" "^# touched-selftest roster: 2 (run: 1, CI-bound: 1, named: 0, unmeasured: 1)"
  trmut r6 -e '/# STDEFER$/d'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; rnl "$TRM" "$d" --base "$_stb"
    sfx "roster/R6 mutant: without the defer exclusion verify.sh is called too (the cell is RED)" differs "$([ "$(hm)" = 'argv=[scripts/x.sh]' ] && echo same || echo differs)"; }
  # R8 — an untracked capable script is a FAIL, not a call (face (b) grades HEAD)
  stfx "$STREC"; mkdir -p "$d/scripts"; printf '#!/bin/sh\ncase ${1-} in --selftest) exit 0 ;; esac\n' > "$d/scripts/u.sh"
  rn "$d" --base "$_stb"
  sfx "roster/R8: an uncommitted target is rc 1" 1 "$DVRC"
  want "roster/R8: the row says commit before the lane" "^  FAIL  core-selftest *scripts/u\.sh: uncommitted — commit before the lane"
  sfx "roster/R8: and the stub was never called" MISSING "$(hm)"
  trmut r8 -e '/# STCOMMIT$/s/if .*; then/if false; then/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R8 mutant: every listed path read as committed, the untracked script is called (the cell is RED)" "uncommitted — commit before the lane"; }
  # R11 — a capable path outside the argv charset is named CI-bound, never run, never a FAIL
  stfx "$STREC" 'conformance/odd name.sh'; rn "$d" --base "$_stb"
  sfx "roster/R11: rc 0" 0 "$DVRC"
  want "roster/R11: the path is named CI-bound" "^# core-selftest: .*conformance/odd name\.sh (name outside the argv charset; CI binds it)"
  sfx "roster/R11: and never called" MISSING "$(hm)"
  wantnot "roster/R11: and no FAIL" "^  FAIL  "
  trmut r11 -e '/# STCHARSET$/s/\*\[!A-Za-z0-9._\/-]\*/__never__/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; rnl "$TRM" "$d" --base "$_stb"
    sfx "roster/R11 mutant: without the charset arm the odd path reaches the hermetic call (the cell is RED)" differs "$([ "$(hm)" = MISSING ] && echo same || echo differs)"; }
  # R15 — an adopter tree (no kit marker): a touched scripts/ selftest is named, not run
  stfx "$STREC" scripts/x.sh; ( cd "$d" && git rm -q docs/ROADMAP-KIT.md ); commit_fx; rn "$d" --base "$_stb"
  sfx "roster/R15: rc 0" 0 "$DVRC"
  want "roster/R15: the script is named as kit-tree-only" "^# core-selftest: scripts/x\.sh — NOT run locally (kit tree only); your CI grades it only if you wire selftest-hermetic --touched"
  sfx "roster/R15: and not run" MISSING "$(hm)"
  want "roster/R15: the roster line counts it as named (N = run + CI-bound + named)" "^# touched-selftest roster: 1 (run: 0, CI-bound: 0, named: 1, unmeasured: 0)"
  trmut r15 -e '/# STOFF$/s/if .*; then/if false; then/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; rnl "$TRM" "$d" --base "$_stb"
    sfx "roster/R15 mutant: without the off_kit gate an adopter run calls the script (the cell is RED)" differs "$([ "$(hm)" = MISSING ] && echo same || echo differs)"; }
  # R15b — an adopter tree: a touched, capable conformance/*.sh that ci.yml does not derive is NAMED, never dropped
  stfx "$STREC" conformance/foo.sh; ( cd "$d" && git rm -q docs/ROADMAP-KIT.md ); commit_fx; rn "$d" --base "$_stb"
  sfx "roster/R15b: rc 0" 0 "$DVRC"
  want "roster/R15b: the script is named as not derived from the adopter's ci.yml" "^# core-selftest: conformance/foo\.sh — NOT run locally (not derived from your ci.yml)"
  sfx "roster/R15b: and not run" MISSING "$(hm)"
  want "roster/R15b: the roster line counts it as named" "^# touched-selftest roster: 1 (run: 0, CI-bound: 0, named: 1, unmeasured: 0)"
  trmut r15b -e '/# STNOTDER$/s/^.*$/        continue/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R15b mutant: the bare continue drops it silently (the cell is RED)" "not derived from your ci.yml"; }
}
# R5, R9, R10, R12, R19: what comes back from a call, and the cases that make no call.
selftest_tname() {
  # R5 — a stub that exits 0 and prints no TARGET line: neither run nor named
  stfx 'exit 0' scripts/x.sh; rn "$d" --base "$_stb"
  sfx "roster/R5: a clean exit with no TARGET line is rc 1" 1 "$DVRC"
  want "roster/R5: and the row says neither run nor named" "^  FAIL  core-selftest *scripts/x\.sh: neither run nor named"
  wantnot "roster/B3: a failed target is never reported as passed" "^# core-selftest coverage: .*passed"
  trmut r5 -e '/# STNAMED$/s/if .*; then/if false; then/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R5 mutant: without the reconciliation the silent run reads OK (the cell is RED)" "neither run nor named"; }
  # R10 — an EXCLUDED disposition is accepted
  stfx 'printf "  EXCLUDED: x.sh — fixture\n"' scripts/x.sh; rn "$d" --base "$_stb"
  sfx "roster/R10: an excluded target is rc 0" 0 "$DVRC"
  want "roster/R10: the row says it was excluded, not run" "^  OK    core-selftest *scripts/x\.sh (excluded with a reason: not run)"
  wantnot "roster/R10: and it is no FAIL" "neither run nor named"
  trmut r10 -e '/# STEXCL$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    want "roster/R10 mutant: accepting TARGET alone fails the excluded target (the cell is RED)" "^  FAIL  core-selftest *scripts/x\.sh: neither run nor named"; }
  # R12 — a TARGET line indented (as a target's own output reaches the lane) does not count
  stfx 'echo "    TARGET: scripts/x.sh (both faces)"' scripts/x.sh; rn "$d" --base "$_stb"
  want "roster/R12: an indented TARGET line is not counted" "^  FAIL  core-selftest *scripts/x\.sh: neither run nor named"
  trmut r12 -e '/# STTARGET$/s/-qxF/-qF/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R12 mutant: an unanchored match counts the indented line (the cell is RED)" "neither run nor named"; }
  # R12b — an EXCLUDED line indented (a target's own output) does not count either
  stfx 'echo "    EXCLUDED: x.sh — r"' scripts/x.sh; rn "$d" --base "$_stb"
  want "roster/R12b: an indented EXCLUDED line is not counted" "^  FAIL  core-selftest *scripts/x\.sh: neither run nor named"
  trmut r12b -e '/# STEXCL$/s/== 1/> 0/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R12b mutant: index(...) > 0 counts the indented line (the cell is RED)" "neither run nor named"; }
  # R9 — the lock is not held: UNVERIFIED, and the stub is never called
  hlfx; chmod 777 "$_ld"; stfx "$STREC" scripts/x.sh; rnh "$_lh" "$d" --base "$_stb"
  sfx "roster/R9: an unheld lock is rc 1" 1 "$DVRC"
  want "roster/R9: the row is UNVERIFIED, naming the lock" "^  UNVERIFIED  core-selftest .*lock is not held"
  want "roster/R9: and the unrun target's path is listed" "^# core-selftest: scripts/x\.sh — NOT run (the heavy-arm lock is not held)"
  sfx "roster/R9: and the stub was never called" MISSING "$(hm)"
  want "roster/R9: the unrun target is counted as named" "^# touched-selftest roster: 1 (run: 0, CI-bound: 0, named: 1, unmeasured: 1)"
  trmut r9 -e '/# STLOCK$/s/hl_need core-selftest/true/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; DVOUT=$( cd "$d" && HOME=$_lh sh "$TRM" --base "$_stb" 2>&1 ) || :
    wantnot "roster/R9 mutant: with the lock never asked the unheld lock goes unnoticed (the cell is RED)" "^  UNVERIFIED  core-selftest "; }
  # R19 — a reasonless exclusions entry with no capable script: the lane's own validation still runs, and no call is made
  stfx "$STREC"; printf 'anything.sh\n' > "$d/conformance/hermetic-exclusions.txt"; commit_fx; rn "$d" --base "$_stb"
  sfx "roster/R19: a reasonless exclusions entry is rc 1" 1 "$DVRC"
  want "roster/R19: the FAIL names the entry" "^  FAIL  core-selftest .*hermetic-exclusions.txt entry 'anything.sh'"
  sfx "roster/R19: with no call made" MISSING "$(hm)"
  trmut r19 -e '/# STEXCL2$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --base "$_stb"
    wantnot "roster/R19 mutant: with zero targets the exclusions file goes unvalidated (the cell is RED)" "hermetic-exclusions.txt entry"; }
}
# SWAS-840 (P1 of SWAS-858): the touched-selftest wall budget no longer selects. R13 to R18 are rewritten as B1 to B7 and B10 (B8, B9, B11 and B12, the readers half, are in selftest_touched_budget).
# Every admitted target RUNS: a prior time over the 300 s budget only adds a printed label. A hang is bounded by ST_CEIL (3600 s, a plain constant: a cell scales it in a lane COPY, never through an
# environment or argv knob) and reads UNVERIFIED, never OK and never named CI-bound. The time state is keyed by blob (R13b, R16).
# sttk <home> <blob>=<seconds>… — like stt, but one censored `@selftest-k` row per blob (the floor a kill leaves).
sttk() {
  _sth=$1; shift; : > "$WORK/trtab.rows"
  for _stk in "$@"; do printf '@selftest-k\t%s\t%s\t0\tlocal\t%s\n' "${_stk%%=*}" "${_stk#*=}" "$(date +%s)" >> "$WORK/trtab.rows"; done
  trtab "$_sth"
}
selftest_tbudget() {
  # B1 (rewrites R13) — a measured time over the budget RUNS: the three card targets are all called, each line carrying its prior time and the over-budget label
  stfx "$STREC" conformance/inception-done.sh scripts/preflight.sh conformance/incept-first-run-green.sh
  _b1=$(git -C "$d" rev-parse HEAD:conformance/inception-done.sh); _b2=$(git -C "$d" rev-parse HEAD:scripts/preflight.sh); _b3=$(git -C "$d" rev-parse HEAD:conformance/incept-first-run-green.sh)
  _h=$WORK/st-h1; stt "$_h" "$_b1=400" "$_b2=400" "$_b3=400"; strun "$_h" "$LANE"
  sfx "B1: rc 0" 0 "$DVRC"
  sfx "B1: all three targets were called (measured time, then path)" "argv=[conformance/incept-first-run-green.sh] argv=[conformance/inception-done.sh] argv=[scripts/preflight.sh]" "$(hm)"
  want "B1: inception-done says its prior time and that it runs over the budget" "^# core-selftest: conformance/inception-done\.sh — prior 400 s at [0-9a-f]\{12\} \[measured\]; over the 300 s budget: run anyway"
  want "B1: so does preflight" "^# core-selftest: scripts/preflight\.sh — prior 400 s at [0-9a-f]\{12\} \[measured\]; over the 300 s budget: run anyway"
  want "B1: so does incept-first-run-green" "^# core-selftest: conformance/incept-first-run-green\.sh — prior 400 s at [0-9a-f]\{12\} \[measured\]; over the 300 s budget: run anyway"
  wantnot "B1: and nothing is named CI-bound for the budget" "budget reached"
  want "B1: the roster counts all three as run" "^# touched-selftest roster: 3 (run: 3, CI-bound: 0, named: 0, unmeasured: 0)"
  want "B1: and the over-budget line counts them" "^# touched-selftest over budget: 3 run, 0 UNVERIFIED at the ceiling"
  want "B1: each clean run prints the seconds it took" "^# core-selftest: scripts/preflight\.sh took [0-9]* s \[measured, this run\]"
  # B2 — the budget and the runaway ceiling are printed, and the over-budget label is the only thing the budget does
  want "B2: the ceiling note prints the budget (not a cutoff) and the runaway ceiling" "^# ceiling: 120s/invocation (core-selftest: budget 300 s, printed, not a cutoff; runaway ceiling 3600 s of awake time per target"
  trmut b1 -e '/# STOVER$/s/.*/  if [ "$_st_ms" -eq 1 ] \&\& [ "$_st_s" -gt "$STBUD" ]; then note "core-selftest: $_st_p named, not run (over budget)"; return 0; fi   # STOVER/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_b1=400" "$_b2=400" "$_b3=400"; strun "$_h" "$TRM"
    sfx "B1 mutant: with the budget skip restored the 400 s targets are named, not run (the cell is RED)" MISSING "$(hm)"; }
  trmut b2 -e '/# STOVER$/d'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_b1=400" "$_b2=400" "$_b3=400"; strun "$_h" "$TRM"
    wantnot "B2 mutant: with the over-budget line dropped the label is gone (the cell is RED)" "over the 300 s budget"; }
  # R13b — a time row that is no plain number (a leading zero) is no time: the script is unmeasured (and runs)
  stfx "$STREC" scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _h=$WORK/st-h13; stt "$_h" "$_bx=0400"; strun "$_h" "$LANE"
  sfx "roster/R13b: a 0400 row is unmeasured, so the script runs" "argv=[scripts/x.sh]" "$(hm)"
  want "roster/R13b: and the prior line says it is unmeasured" "^# core-selftest: scripts/x\.sh — unmeasured"
  trmut r13b -e '/^  st_okn "\$_st_m" || _st_m=""$/d'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_bx=0400"; strun "$_h" "$TRM"
    wantnot "roster/R13b mutant: without the number check 0400 reads as a measured time (the cell is RED)" "scripts/x\.sh — unmeasured"; }
  # B6 (rewrites R14) — a budget below the default is ignored, with one note, and a 280 s target carries no over-budget label (the budget only labels)
  rm -f "$d/herm.out"; stt "$_h" "$_bx=280"; strun "$_h" "$LANE" PREPUSH_SELFTEST_BUDGET_S=10
  want "B6: a lower budget is ignored loudly, and the default stands" "IGNORED: PREPUSH_SELFTEST_BUDGET_S may only RAISE (10 <= 300) — using 300"
  sfx "B6: one note" 1 "$(printf '%s\n' "$DVOUT" | grep -c 'IGNORED: PREPUSH_SELFTEST_BUDGET_S' || :)"
  sfx "B6: and the 280 s target ran" "argv=[scripts/x.sh]" "$(hm)"
  wantnot "B6: and it carries no over-budget label" "over the [0-9]* s budget"
  trmut b6 -e '/# STDIAL$/s/\$(raise_only .*)/${PREPUSH_SELFTEST_BUDGET_S:-300}/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_bx=280"; strun "$_h" "$TRM" PREPUSH_SELFTEST_BUDGET_S=10
    want "B6 mutant: accepting the lower budget labels the 280 s target over a 10 s budget (the cell is RED)" "over the 10 s budget: run anyway"; }
  # B6b (rewrites R14b) — a leading-zero budget is refused loudly too (the default applies): 0400 must not read as 400 here and as octal there
  rm -f "$d/herm.out"; stt "$_h" "$_bx=350"; strun "$_h" "$LANE" PREPUSH_SELFTEST_BUDGET_S=0400
  want "B6b: a leading-zero budget is ignored loudly" "IGNORED: PREPUSH_SELFTEST_BUDGET_S has a leading zero: \[0400\] — using 300"
  want "B6b: the default applies, so the 350 s target is labelled over the 300 s budget" "scripts/x\.sh — prior 350 s at [0-9a-f]\{12\} \[measured\]; over the 300 s budget: run anyway"
  sfx "B6b: and it ran" "argv=[scripts/x.sh]" "$(hm)"
  trmut b6b -e '/# STZERO$/d'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_bx=350"; strun "$_h" "$TRM" PREPUSH_SELFTEST_BUDGET_S=0400
    wantnot "B6b mutant: without the leading-zero arm 0400 is taken as 400 and the 350 s target carries no label (the cell is RED)" "over the [0-9]* s budget: run anyway"; }
  # R16 — a time recorded for another blob is ignored: an edited script is unmeasured again
  stfx "$STREC" scripts/x.sh; _ob=$(git -C "$d" rev-parse HEAD:scripts/x.sh); printf '# edit\n' >> "$d/scripts/x.sh"; commit_fx
  _h=$WORK/st-h16; stt "$_h" "$_ob=400" "scripts/x.sh=400"; strun "$_h" "$LANE"
  sfx "roster/R16: the stale time is ignored: the edited script runs" "argv=[scripts/x.sh]" "$(hm)"
  want "roster/R16: and it reads as unmeasured" "^# core-selftest: scripts/x\.sh — unmeasured"
  wantnot "roster/R16: and no stale time is shown" "prior 400 s"
  trmut r16 -e '/# STBLOB$/s|git rev-parse --verify -q "HEAD:$1"|printf %s "$1"|'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_ob=400" "scripts/x.sh=400"; strun "$_h" "$TRM"
    want "roster/R16 mutant: keyed by path alone the stale time applies (the cell is RED)" "^# core-selftest: scripts/x\.sh — prior 400 s"; }
  # B3 (rewrites R17) — a target killed at the runaway ceiling reads UNVERIFIED: never OK, never a FAIL, never named CI-bound, a censored time recorded against its blob, and the next target is still called
  # (a lane copy with ST_CEIL=2; the stub logs each call, then sleeps past it)
  _sc=$WORK/lane-st-ceil2.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=2/' "$LANE" > "$_sc"
  sfx "B3: the ST_CEIL=2 lane copy differs" differs "$(cmp -s "$LANE" "$_sc" && echo same || echo differs)"
  stfx "$STSLEEP" scripts/x.sh scripts/y.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _by=$(git -C "$d" rev-parse HEAD:scripts/y.sh)
  _rc0=$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)
  _h=$WORK/st-h3; stt "$_h"; strun "$_h" "$_sc"; _tt=$_h/.cache/sparkwright/prepush/$_rc0/times.tsv
  sfx "B3: rc 1" 1 "$DVRC"
  want "B3: the killed target reads UNVERIFIED, naming the runaway ceiling and the seconds it ran" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling, not proven locally \[measured [0-9]* s\]"
  wantnot "B3: and it is no FAIL" "^  FAIL  "
  wantnot "B3: and it is not named CI-bound" "budget reached"
  sfx "B3: the verdict is UNVERIFIED" "PARITY-CORE: UNVERIFIED" "$(lastline | cut -c1-23)"
  sfx "B3: the second target is still called (a kill spends nothing)" "argv=[scripts/x.sh] argv=[scripts/y.sh]" "$(hm)"
  want "B3: the roster counts both as named" "^# touched-selftest roster: 2 (run: 0, CI-bound: 0, named: 2, unmeasured: 2)"
  want "B3: and the over-budget line counts them as UNVERIFIED at the ceiling" "^# touched-selftest over budget: 0 run, 2 UNVERIFIED at the ceiling"
  sfx "B3: a censored time of at least ceiling + 1 s is recorded against the killed blob" yes "$([ "$(awk -F'\t' -v b="$_bx" '$1 == "@selftest-k" && $2 == b { print $3 }' "$_tt" 2>/dev/null | sed -n 1p)" -ge 3 ] 2>/dev/null && echo yes || echo no)"
  TRSRC=$_sc trmut b3a -e '/# STUNV$/d'
  [ -z "$TRM" ] || { _h=$WORK/st-h3a; stt "$_h"; strun "$_h" "$TRM"
    sfx "B3 mutant: with the kill read as no UNVERIFIED the run is rc 0 (the cell is RED)" 0 "$DVRC"; }
  TRSRC=$_sc trmut b3b -e '/# STUNV$/s/   # STUNV$/; _st_lk=2   # STUNV/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; _h=$WORK/st-h3b; stt "$_h"; strun "$_h" "$TRM"
    sfx "B3 mutant: with a kill spending the run the second target is not called (the cell is RED)" "argv=[scripts/x.sh]" "$(hm)"; }
  TRSRC=$_sc trmut b3c -e '/# STREC$/d'
  [ -z "$TRM" ] || { _h=$WORK/st-h3c; stt "$_h"; strun "$_h" "$TRM"
    sfx "B3 mutant: skipping the record leaves no time against the blob (the cell is RED)" "" "$(awk -F'\t' -v b="$_bx" '$1 == "@selftest-k" && $2 == b { print $3 }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null)"; }
  # B3m (rewrites R17d) — a MEASURED target killed at the ceiling reads the same way, never a FAIL whose remedy names PREPUSH_CEILING_S
  stfx "$STSLEEP" scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _rc0=$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)
  _h=$WORK/st-h3m; stt "$_h" "$_bx=1"; strun "$_h" "$_sc"
  want "B3m: a measured target killed at the ceiling reads UNVERIFIED" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"
  wantnot "B3m: and it is no FAIL" "^  FAIL  "
  sfx "B3m: the censored row is at least ceiling + 1 s" yes "$([ "$(awk -F'\t' -v b="$_bx" '$1 == "@selftest-k" && $2 == b { print $3 }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null | sed -n 1p)" -ge 3 ] 2>/dev/null && echo yes || echo no)"
  TRSRC=$_sc trmut b3m -e '/# STCEIL$/s/if \[ "\$RUN_RC" -ne 0 \]/if [ "$_st_ms" -eq 0 ] \&\& [ "$RUN_RC" -ne 0 ]/'
  [ -z "$TRM" ] || { _h=$WORK/st-h3n; stt "$_h" "$_bx=1"; strun "$_h" "$TRM"
    want "B3m mutant: unmeasured-only handling turns the measured kill into a FAIL (the cell is RED)" "^  FAIL  core-selftest "; }
  # B3e (rewrites R17e) — the real harness traps TERM and INT and exits 130 itself: the kill is still read from the watchdog's own evidence, not from an exit status
  stfx "$STTRAP" scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _rc0=$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)
  _h=$WORK/st-h3e; stt "$_h"; strun "$_h" "$_sc"
  want "B3e: a target that traps TERM and exits 130 reads UNVERIFIED at the ceiling" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"
  wantnot "B3e: and it is no FAIL" "^  FAIL  "
  sfx "B3e: and a censored time is recorded against its blob" yes "$([ "$(awk -F'\t' -v b="$_bx" '$1 == "@selftest-k" && $2 == b { print $3 }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null | sed -n 1p)" -ge 3 ] 2>/dev/null && echo yes || echo no)"
  TRSRC=$_sc trmut b3e -e '/# STCEIL$/s/if .*; then/if [ "$RUN_RC" -eq 143 ]; then/'
  [ -z "$TRM" ] || { _h=$WORK/st-h3f; stt "$_h"; strun "$_h" "$TRM"
    want "B3e mutant: keyed on rc 143 the exit-130 kill reads as a FAIL (the cell is RED)" "^  FAIL  core-selftest "; }
  # R17f — a target that forges the watchdog's marker at once (it can reach $TMPDIR/../ctl) and fails is still a FAIL, with no censored row: the run did not last the ceiling
  # (a 60 s lane copy: the forger waits for the watchdog's first one-second tick, so its wall time can read 2 s, which would equal a 2 s ceiling (the shared copy's 2 s ceiling))
  # SWAS-988: 60 s so a short stall on a loaded runner cannot reach the ceiling (docs/architecture/2026-11-20-tr10m-ceiling-988-design.md); the 5 in _s5 and lane-st-ceil5.sh is historical
  _s5=$WORK/lane-st-ceil5.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=60/' "$LANE" > "$_s5"
  sfx "roster/R17f: the 60 s lane copy differs" differs "$(cmp -s "$LANE" "$_s5" && echo same || echo differs)"
  stfx "$STFORGE" scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _rc0=$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)
  _h=$WORK/st-h17h; stt "$_h"; strun "$_h" "$_s5"
  want "roster/R17f: a forged marker on a fast failure still reads FAIL" "^  FAIL  core-selftest "
  sfx "roster/R17f: and no censored row is recorded" "" "$(awk -F'\t' -v b="$_bx" '$1 == "@selftest-k" && $2 == b { print $3 }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null)"
  TRSRC=$_s5 trmut r17f -e '/# STCEIL$/s/ \&\& \[ "\$RUN_S" -ge "\$_st_cl" \]//'
  [ -z "$TRM" ] || { _h=$WORK/st-h17i; stt "$_h"; strun "$_h" "$TRM"
    want "roster/R17f mutant: without the time conjunct the forged marker reads UNVERIFIED at the ceiling (the cell is RED)" "scripts/x\.sh: killed at the 60 s runaway ceiling"; }
  # B4 — a target already hung on these bytes (a censored row of at least ST_CEIL + 1 s for its blob) is named UNVERIFIED with no call; a lower floor (every row today's 300 s budget left) runs
  stfx "$STREC" scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh)
  _h=$WORK/st-h4; sttk "$_h" "$_bx=3601"; strun "$_h" "$LANE"
  sfx "B4: a 3601 s floor is rc 1" 1 "$DVRC"
  want "B4: the target is named UNVERIFIED, killed at a floor on these bytes, with the cure" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at >=3601 s at [0-9a-f]\{12\} on these bytes \[measured floor\]; to get out: edit the target, or delete its @selftest-k row in times.tsv, or defer it by a reviewed PR (PREPUSH_NO_CACHE=1 runs it for this run only)"
  sfx "B4: and it was not called" MISSING "$(hm)"
  sfx "B4: the verdict is UNVERIFIED" "PARITY-CORE: UNVERIFIED" "$(lastline | cut -c1-23)"
  rm -f "$d/herm.out"; sttk "$_h" "$_bx=301"; strun "$_h" "$LANE"
  sfx "B4: a 301 s floor (today's budget kill) is printed as a floor and the target runs" "argv=[scripts/x.sh]" "$(hm)"
  want "B4: the prior line says it is a floor" "^# core-selftest: scripts/x\.sh — prior 301 s at [0-9a-f]\{12\} \[measured floor: killed\]"
  sfx "B4: and the run is rc 0" 0 "$DVRC"
  trmut b4a -e '/# STHUNG$/s/ && \[ "\$_st_s" -ge \$((_st_cx + 1)) \]//'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; sttk "$_h" "$_bx=301"; strun "$_h" "$TRM"
    sfx "B4 mutant: with the threshold compare dropped the 301 s floor skips the target (the cell is RED)" MISSING "$(hm)"; }
  trmut b4b -e '/# STHUNGUNV$/d'
  [ -z "$TRM" ] || { sttk "$_h" "$_bx=3601"; strun "$_h" "$TRM"
    sfx "B4 mutant: with the skip read as no UNVERIFIED the run is rc 0 (the cell is RED)" 0 "$DVRC"; }
  # B7 — the run log is fed: the hung unit is an UNV unit with its seconds, and RL3's completeness holds (one unit per verdict row)
  stfx "$STSLEEP" scripts/preflight.sh; _h=$WORK/st-h7; stt "$_h"; strun "$_h" "$_sc"
  _rl=$(rlf "$_h" "$d")/runs.log; _e=$(grep '^v1 end ' "$_rl" | sed -n 1p); _rows=$(printf '%s\n' "$DVOUT" | grep -Ec '^  (OK|FAIL|UNVERIFIED|SKIP|N/A) ' || :)
  sfx "B7: the hung unit is in the log as an UNV unit with its seconds" 1 "$(rlk "$_e" u | tr ',' '\n' | grep -c '^core-selftest:scripts/preflight\.sh:UNV:[0-9]*:' || :)"
  sfx "B7: and the units listed equal the verdict rows printed" "$_rows" "$(rlk "$_e" u | tr ',' '\n' | grep -c . || :)"
  TRSRC=$_sc trmut b7 -e '/# RLUNV$/d'
  [ -z "$TRM" ] || { _h2=$WORK/st-h7m; stt "$_h2"; strun "$_h2" "$TRM"
    _e2=$(grep '^v1 end ' "$(rlf "$_h2" "$d")/runs.log" | sed -n 1p)
    sfx "B7 mutant: with rl_u gone from the hang branch the unit is not logged (the cell is RED)" 0 "$(rlk "$_e2" u | tr ',' '\n' | grep -c '^core-selftest:scripts/preflight\.sh:UNV:' || :)"; }
  # B5 (rewrites F1 and R18) — no sum cut: a 280 s and a 50 s target are both called, the quicker first
  stfx "$STREC" scripts/a.sh scripts/b.sh; _ba=$(git -C "$d" rev-parse HEAD:scripts/a.sh); _bb=$(git -C "$d" rev-parse HEAD:scripts/b.sh)
  _h=$WORK/st-h18; stt "$_h" "$_ba=280" "$_bb=50"; strun "$_h" "$LANE"
  sfx "B5: both targets are called, the quicker first (the 280 s one is no longer cut by the 250 s left)" "argv=[scripts/b.sh] argv=[scripts/a.sh]" "$(hm)"
  wantnot "B5: and nothing is named against a budget left" "s left"
  trmut b5 -e '/# STSORT$/s/-k1,1n -k2,2n -k3,3/-k3,3/'
  [ -z "$TRM" ] || { rm -f "$d/herm.out"; stt "$_h" "$_ba=280" "$_bb=50"; strun "$_h" "$TRM"
    sfx "B5 mutant: admitted in listing order, a.sh runs first (the cell is RED)" "argv=[scripts/a.sh] argv=[scripts/b.sh]" "$(hm)"; }
  # B10 — the two new bounds are plain constants: exactly one literal line each, and neither reads the environment (the LD7 idiom: a grep over this file)
  sfx "B10: exactly one ST_CEIL=3600 line" 1 "$(grep -c -e '^ST_CEIL=3600$' "$LANE" || :)"
  sfx "B10: exactly one TR_CAP=600 line" 1 "$(grep -c -e '^TR_CAP=600$' "$LANE" || :)"
  sfx "B10: and neither line reads a PREPUSH_ name" 0 "$(grep -c -e '^ST_CEIL=.*PREPUSH_' -e '^TR_CAP=.*PREPUSH_' "$LANE" || :)"
  sfx "B10: ST_CEIL is assigned on exactly one line start (it counts every line-start assignment, at any indent; one inside a longer line is not seen)" 1 "$(grep -cE '^[[:space:]]*ST_CEIL=' "$LANE" || :)"
  sfx "B10: TR_CAP is assigned on exactly one line start (the same count)" 1 "$(grep -cE '^[[:space:]]*TR_CAP=' "$LANE" || :)"
  # WC1-WC4 (SWAS-1374) — the per-target ceiling: the wired target gets 2 x ST_CEIL, every other target keeps ST_CEIL, and every reader asks st_ceil_for
  wc_lib() {   # <lane copy> <out> — the ceiling constants and the two helpers, extracted to a sourceable file
    { grep -e '^ST_CEIL=' -e '^ST_CEIL_WIDE=' "$1"; sed -n '/^st_ceil_for() {/,/^}/p' "$1"; grep -e '^st_hungp() {' "$1"; } > "$2"
  }
  # shellcheck source=/dev/null
  wc_ceil() { ( . "$1"; st_ceil_for "$2"; printf '%s' "$_scf" ); }   # <lib> <target>
  # shellcheck source=/dev/null
  wc_hung() { ( . "$1"; _st_kc=1; _st_s=$3; _st_p=$2; if st_hungp; then printf hung; else printf runs; fi ); }   # <lib> <target> <censored s>
  _wc=$WORK/wc-lib.sh; wc_lib "$LANE" "$_wc"
  sfx "WC1: the wired target's ceiling is 2 x ST_CEIL" 7200 "$(wc_ceil "$_wc" conformance/promotion-verify-wired.sh)"
  sfx "WC1: any other target keeps ST_CEIL" 3600 "$(wc_ceil "$_wc" conformance/prepush-lane.sh)"
  sfx "WC1: a path that only ends in the listed one keeps ST_CEIL (a whole-word match)" 3600 "$(wc_ceil "$_wc" x/conformance/promotion-verify-wired.sh)"
  _wcm=$WORK/wc-lane-m1.sh; sed '/# STWIDE$/d' "$LANE" > "$_wcm"; _wcml=$WORK/wc-lib-m1.sh; wc_lib "$_wcm" "$_wcml"
  sfx "WC1 mutant: with the wide arm dropped the wired target reads 3600 (the cell is RED)" 3600 "$(wc_ceil "$_wcml" conformance/promotion-verify-wired.sh)"
  sfx "WC2: a 3800 s censored row does not name the wired target hung (its floor is 7201 s)" runs "$(wc_hung "$_wc" conformance/promotion-verify-wired.sh 3800)"
  sfx "WC2: the same row names any other target hung" hung "$(wc_hung "$_wc" scripts/x.sh 3800)"
  sfx "WC2: a 7201 s row names the wired target hung" hung "$(wc_hung "$_wc" conformance/promotion-verify-wired.sh 7201)"
  _wcm=$WORK/wc-lane-m2.sh; sed '/# STHUNGP:/s/\$((_scf + 1))/$((ST_CEIL + 1))/' "$LANE" > "$_wcm"; _wcml=$WORK/wc-lib-m2.sh; wc_lib "$_wcm" "$_wcml"
  sfx "WC2 mutant: st_hungp on the bare ST_CEIL names the wired target hung at 3800 s (the cell is RED)" hung "$(wc_hung "$_wcml" conformance/promotion-verify-wired.sh 3800)"
  sfx "WC2: STHUNG compares with the target's own ceiling" 1 "$(grep -c -e '-ge \$((_st_cx + 1)) \]; then   # STHUNG$' "$LANE" || :)"
  sfx "WC3: no call site assigns the bare ST_CEIL as its ceiling (serial, pooled and tail calls ask st_ceil_for)" 0 "$(grep -c -e '_cl=\$ST_CEIL' "$LANE" || :)"
  sfx "WC3: the pooled call asks st_ceil_for" 1 "$(grep -c -e 'st_ceil_for "\$_ps_t"; _ps_cl=\$_scf' "$LANE" || :)"
  sfx "WC3: the tail call asks st_ceil_for" 1 "$(grep -c -e 'st_ceil_for "\$_st_p"; _st_cl=\$_scf$' "$LANE" || :)"
  sfx "WC3: the serial call takes the target's ceiling" 1 "$(grep -c -e '^  _st_cl=\$_st_cx   # STCALL$' "$LANE" || :)"
  sfx "WC4: no UNVERIFIED line prints the bare ST_CEIL (STUNV and PSUNV print the target's ceiling)" 0 "$(grep -c -e 'killed at the \${ST_CEIL} s' "$LANE" || :)"
  sfx "WC4: both kill lines print _st_cl" 4 "$(grep -c -e 'killed at the \${_st_cl} s runaway ceiling' "$LANE" || :)"
  sfx "WC3: no call bounds itself by the bare ST_CEIL" 0 "$(grep -c -e 'run_inv "\$ST_CEIL"' "$LANE" || :)"
  # WC6 (security seat) — ST_CEIL_WIDE is pinned like ST_CEIL (B10): one line-start assignment, a single-quoted literal, no expansion and no PREPUSH_ name
  sfx "WC6: ST_CEIL_WIDE is assigned on exactly one line start" 1 "$(grep -cE '^[[:space:]]*ST_CEIL_WIDE=' "$LANE" || :)"
  sfx "WC6: and that line is a single-quoted literal of kit paths" 1 "$(grep -cE "^ST_CEIL_WIDE='[a-z0-9/._ -]+'$" "$LANE" || :)"
  sfx "WC6: and it reads no PREPUSH_ name" 0 "$(grep -c -e '^ST_CEIL_WIDE=.*PREPUSH_' "$LANE" || :)"
  # WC5 (behaviour, the serial path) — a lane copy with ST_CEIL=2 and scripts/x.sh in ST_CEIL_WIDE: x.sh is killed at 4 s, y.sh at 2 s (the stub sleeps 6 s)
  _wc5=$WORK/lane-wc5.sh; sed -e 's/^ST_CEIL=3600$/ST_CEIL=2/' -e "s|^ST_CEIL_WIDE=.*|ST_CEIL_WIDE='scripts/x.sh'|" "$LANE" > "$_wc5"
  stfx "$STSLEEP" scripts/x.sh scripts/y.sh
  _h=$WORK/st-hwc5; stt "$_h"; strun "$_h" "$_wc5"
  want "WC5: the wide target is killed at 2 x the ceiling" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 4 s runaway ceiling, not proven locally"
  want "WC5: any other target is killed at the ceiling" "^  UNVERIFIED  core-selftest *scripts/y\.sh: killed at the 2 s runaway ceiling, not proven locally"
  TRSRC=$_wc5 trmut wc5 -e '/# STCALL$/s/_st_cx/ST_CEIL/'
  [ -z "$TRM" ] || { _h=$WORK/st-hwc5m; stt "$_h"; strun "$_h" "$TRM"
    want "WC5 mutant: the serial call on the bare ST_CEIL kills the wide target at 2 s (the cell is RED)" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"; }
  trmut b10b -e 's/^  TR_CAPE=\$TR_CAP; /  TR_CAP=$TR_CAPE; /'
  [ -z "$TRM" ] || sfx "B10 mutant: a second assignment of TR_CAP is counted (the cell is RED)" 2 "$(grep -cE '^[[:space:]]*TR_CAP=' "$TRM" || :)"
  trmut b10 -e 's/^TR_CAP=600$/TR_CAP=${PREPUSH_READERS_CAP_S:-600}/'
  [ -z "$TRM" ] || { sfx "B10 mutant: with an env read there is no literal TR_CAP=600 line (the cell is RED)" 0 "$(grep -c -e '^TR_CAP=600$' "$TRM" || :)"
    sfx "B10 mutant: and the env read is found" 1 "$(grep -c -e '^TR_CAP=.*PREPUSH_' "$TRM" || :)"; }
}

# M-3, the NEGATIVE half of "heavy is never run without its flag": both routes into the bucket (cf-* job placement AND a twin-table `heavy` row) yield no OK line and no executed-argv entry.
selftest_heavy_needs_flag() {
  mkci <<'YAML'
jobs:
  cf-x:
    steps:
      - run: sh conformance/alpha.sh
  j1:
    steps:
      - run: sh conformance/beta.sh
YAML
  mkchk alpha 'echo RAN-ALPHA'; mkchk beta 'echo RAN-BETA'
  tw beta heavy '' '' '' 60 'fixture: a heavy row for an otherwise core-live check'
  commit_fx; rn "$d" --verbose; sfx "heavy/flag: with no heavy arm the run is OK" 0 "$DVRC"
  want "heavy/flag: BOTH routes land in the heavy bucket"       "^# buckets: 0 core-live .* 2 heavy (not run without its flag)"
  wantnot "heavy/flag: no heavy invocation is reported OK"      "^  OK    heavy "
  wantnot "heavy/flag: the job-placement heavy check never ran" "^#   sh conformance/alpha\.sh"
  wantnot "heavy/flag: the heavy-ROW check never ran"           "^#   sh conformance/beta\.sh"
  sfx "heavy/flag: the executed-argv log is empty (the always-on secret-scan row aside)" "0" "$(printf '%s\n' "$DVOUT" | grep '^#   sh conformance/' | grep -vc 'secret-scan-wired' || :)"
}

# dash absent: UNVERIFIED, non-zero — the lane never substitutes the operator's shell and calls the result parity. The PATH here is the real one minus every directory holding a dash.
selftest_dash() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _nd=$WORK/nodash; mkdir -p "$_nd"
  for _f in /bin/* /usr/bin/*
  do case ${_f##*/} in dash) ;; *) ln -s "$_f" "$_nd/${_f##*/}" 2>/dev/null || : ;; esac; done
  # --warranted on both runs: core-live is what an UNVERIFIED stop must keep from running under the operator's
  # shell; the default no longer runs it, so a default run would prove "nothing ran" vacuously.
  DVOUT=$( cd "$d" && PATH=$_nd sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "dash: absent dash is non-zero by default" 1 "$DVRC"
  want "dash: the shell face is UNVERIFIED with the install hint" "^# shell: UNVERIFIED (install dash: brew install dash)$"
  wantnot "dash: and nothing ran under the operator's shell" "^  OK  "
  DVOUT=$( cd "$d" && PATH=$_nd sh "$LANE" --base HEAD --warranted --best-effort 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "dash: --best-effort moves the rc" 0 "$DVRC"
  sfx "dash: but never the verdict line" "PARITY-CORE: UNVERIFIED (no dash: the lane never substitutes the operator's shell and calls the result parity)" "$(lastline)"
}

selftest_verdict() {
  one_step; mkchk alpha 'exit 0'; commit_fx; rn "$d"
  sfx "verdict: the LAST line is the verdict, and a default OK states its scope" "PARITY-CORE: OK (own surface — 1 CI-derived core-live check(s) not run; --warranted and CI run them)" "$(lastline)"
  wantnot "verdict: the lane never imitates verify.sh's RESULT: line" "RESULT:"
  # PREPUSH-CORE-DEFAULT: the failing/garbled invocations are CORE-LIVE checks, which only --warranted runs.
  mkchk alpha 'exit 3'; commit_fx; rn "$d"
  sfx "verdict: the default run does NOT run the failing core-live check (it is CI's and --warranted's)" "PARITY-CORE: OK (own surface — 1 CI-derived core-live check(s) not run; --warranted and CI run them)" "$(lastline)"
  rn "$d" --warranted; sfx "verdict: a failing invocation is FAIL" "PARITY-CORE: FAIL" "$(lastline)"
  sfx "verdict: and rc 1" 1 "$DVRC"; want "verdict: the failing rc is named" "rc=3 (expected 0)"
  # REGRESSION (first live run): a failing check whose output is not valid UTF-8 made BSD sed abort mid-report and the run died BEFORE its verdict. The verdict must always print.
  mkchk alpha 'dd if=/dev/urandom bs=4096 count=32 2>/dev/null; printf "bad \303\050 byte\n"; exit 4'
  commit_fx; rn "$d" --warranted
  sfx "verdict: a failing check with non-UTF-8 output still reaches its verdict" "PARITY-CORE: FAIL" "$(lastline)"
}

# SWAS-163 — a board-bound twin whose ONLY failure is NOT ENFORCED reads N/A on a hosted-tracker tree, and nowhere else.
# twfx <backend> <loop-state-extra-line-or-empty> <loop-state-rc> <backlog-presence-rc> [<beta-rc>] — a fixture whose twin
# checks are STUBS printing a chosen output and exiting a chosen rc (a vacuous stub could not red a mutant). Three twins:
# loop-state, backlog-presence (the lane's closed list) and beta (not on it). The fixture carries the real resolver.
twfx() {
  mkcin 'if sh conformance/loop-state.sh; then echo ok; fi' 'if sh conformance/backlog-presence.sh; then echo ok; fi' \
        'if sh conformance/beta.sh; then echo ok; fi' 'sh conformance/alpha.sh'
  cp "$KROOT/conformance/backlog-lib.sh" "$d/conformance/backlog-lib.sh"; printf 'Backlog backend: %s\n' "$1" > "$d/CLAUDE.md"
  [ "$1" != none ] || printf 'no backend field here\n' > "$d/CLAUDE.md"
  tw loop-state twin 'if sh conformance/loop-state.sh' 'loop-state.sh' 0 '' 'fixture'
  tw backlog-presence twin 'if sh conformance/backlog-presence.sh' 'backlog-presence.sh' 0 '' 'fixture'
  tw beta twin 'if sh conformance/beta.sh' 'beta.sh' 0 '' 'fixture'
  # like the real check: the scope line (and any $6 stray line) on STDOUT; every refusal reason and the epilogue on STDERR
  mkchk loop-state 'echo "loop-state: scope check N/A (no scope declared)"; '"${6:+echo \"$6\"; }"'{ '"${2:+echo \"$2\"; }"'echo "loop-state: row check NOT ENFORCED: backend x — fixture"; echo "loop-state: FAIL — h does not carry a valid Entry Declaration."; echo "  boilerplate"; } >&2; exit '"$3"
  mkchk backlog-presence 'echo "backlog-presence: NOT ENFORCED: backend x — fixture"; exit '"$4"
  mkchk beta "exit ${5:-0}"
  commit_fx; rn "$d" ${TWARG-}
}
selftest_twin_not_enforced() {
  _two="PARITY-CORE: OK (own surface — 1 CI-derived core-live check(s) not run; --warranted and CI run them; 2 board-bound twin(s) NOT ENFORCED locally — CI binds them)"
  twfx jira '' 1 3   # L1 jira, pure
  want "twin-na/L1: loop-state reads N/A, naming the backend" "^  N/A   loop-state  NOT ENFORCED only (backend 'jira') — CI binds the row leg"
  want "twin-na/L1: backlog-presence reads N/A" "^  N/A   backlog-presence  NOT ENFORCED only (backend 'jira')"
  wantnot "twin-na/L1: neither is a FAIL" "FAIL  twin"
  sfx "twin-na/L1: the default OK states the scope, exactly" "$_two" "$(lastline)"; sfx "twin-na/L1: rc 0" 0 "$DVRC"
  twfx jira 'loop-state: no parseable Kit-Class trailer' 1 3   # L2 combined refusal
  want "twin-na/L2: a combined refusal keeps loop-state FAIL" "FAIL  twin  *loop-state"
  want "twin-na/L2: the pure backlog-presence row still reads N/A" "^  N/A   backlog-presence"
  sfx "twin-na/L2: FAIL" "PARITY-CORE: FAIL" "$(lastline)"; sfx "twin-na/L2: rc 1" 1 "$DVRC"
  twfx jira '' 1 3 5   # L3 another row fails
  want "twin-na/L3: the unrelated twin FAILs" "FAIL  twin  *beta"; want "twin-na/L3: the N/A rows are still N/A" "^  N/A   loop-state"
  sfx "twin-na/L3: N/A masks nothing" "PARITY-CORE: FAIL" "$(lastline)"
  for _be in md frobnitz; do   # L4 md, L5 unrecognized
    twfx "$_be" '' 1 3
    want "twin-na/$_be: loop-state stays FAIL" "FAIL  twin  *loop-state"; want "twin-na/$_be: backlog-presence stays FAIL" "FAIL  twin  *backlog-presence"
    wantnot "twin-na/$_be: no N/A" "^  N/A"; sfx "twin-na/$_be: FAIL" "PARITY-CORE: FAIL" "$(lastline)"
  done
  twfx jira '' 0 0   # L6 rc 0 with a waiver-style NOT ENFORCED line: a plain pass
  want "twin-na/L6: rc 0 is a plain OK" "OK    twin  *loop-state"; wantnot "twin-na/L6: never N/A" "^  N/A"
  sfx "twin-na/L6: no twin clause in the verdict" "PARITY-CORE: OK (own surface — 1 CI-derived core-live check(s) not run; --warranted and CI run them)" "$(lastline)"
  twfx jira '' 1 2   # L7 backlog-presence NOT ENFORCED text with rc 2 (not its NOT ENFORCED partition)
  want "twin-na/L7: the wrong rc stays FAIL" "FAIL  twin  *backlog-presence"; sfx "twin-na/L7: one N/A only" "1" "$(printf '%s\n' "$DVOUT" | grep -c '^  N/A')"
  # the discriminant reads loop-state's STDERR alone (the hook's stream): a stdout-only stray line blocks nothing, a stderr reason does
  twfx jira '' 1 3 0 'loop-state: Kit-Class does not equal the derived class (stdout only)'
  want "twin-na/stdout-stray: a stdout-only stray line does not block N/A" "^  N/A   loop-state"
  twfx jira 'loop-state: Kit-Class does not equal the derived class (stderr)' 1 3
  want "twin-na/stderr-reason: the same line on STDERR keeps loop-state FAIL" "FAIL  twin  *loop-state"
  wantnot "twin-na/stderr-reason: and loop-state is not N/A" "^  N/A   loop-state"
  twfx none '' 1 3   # a tree declaring NO backend: undeclared is not hosted
  want "twin-na/no-field: loop-state stays FAIL" "FAIL  twin  *loop-state"; wantnot "twin-na/no-field: no N/A" "^  N/A"
  TWARG=--warranted; twfx jira '' 1 3; TWARG=   # the --warranted variant with no cache skips
  sfx "twin-na/warranted: the OK carries the twin clause alone" "PARITY-CORE: OK (2 board-bound twin(s) NOT ENFORCED locally — CI binds them)" "$(lastline)"
}

# SWAS-714: off the kit tree a twin row whose script is absent is CARVED (counted, never run); every other defect, and the
# same absent script ON the kit tree, stays MALFORMED. cvfx <off|kit> — two absent-script exclude rows that ci.yml never
# names; `off` drops the kit marker. cvrow <name> <kind> — append one exclude-shaped row for conformance/<name>.sh.
cvfx() {
  one_step; cvrow ghost1 exclude; cvrow ghost2 exclude
  [ "$1" != off ] || rm -f "$d/docs/ROADMAP-KIT.md"
  commit_fx
}
cvrow() { tw "$1" "$2" "sh conformance/$1.sh" "$1.sh" '' '' 'fixture: kit-only'; }
# cvoff — a fresh off-kit one-step fixture (the caller adds rows, then commit_fx).
cvoff() { one_step; rm -f "$d/docs/ROADMAP-KIT.md"; }
# cvmut <dir> <mutant-lane> — the MUTANT lane run on a cell's fixture; DVOUT/DVRC as rn.
cvmut() { DVOUT=$( cd "$1" && sh "$2" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?; }
selftest_twin_carve() {
  # C1 — adopter shape: carved, noted once with the count, nothing run, no UNVERIFIED
  cvfx off; _c1=$d; rn "$d" --verbose
  sfx "carve/C1: the run is rc 0" 0 "$DVRC"
  want "carve/C1: the note counts the two carved rows" '^# twin rows carved: 2 (their scripts are kit-only and not in this tree)$'
  wantnot "carve/C1: the table is not malformed" "TWIN-TABLE MALFORMED"
  wantnot "carve/C1: and the verdict is not UNVERIFIED" "^PARITY-CORE: UNVERIFIED"
  wantnot "carve/C1: neither carved basename appears anywhere in the run output (argv log, buckets)" 'ghost[12]'
  # the work files are gone after a run, so read them from a direct call of the same two functions
  _w=$( _cw=""; cd "$_c1" && _cw=$(mktemp -d "${TMPDIR:-/tmp}/cv-XXXXXX") && WORK=$_cw && find conformance -maxdepth 1 -type f -name '*.sh' > "$WORK/scripts" &&
        read_twins "$CI_DEFAULT" && twin_exec_check && cat "$WORK/twins.ok" "$WORK/tg.yml" && printf 'carved=%s\n' "$(wc -l < "$WORK/twins.carved" | tr -d ' ')"
        [ -z "$_cw" ] || rm -rf "$_cw" )
  DVOUT=$_w
  want "carve/C1: the direct read carved two rows" '^carved=2$'
  wantnot "carve/C1: and neither reached twins.ok or the twin-exec synthetic workflow" 'ghost[12]'
  # C2 — kit shape: today's red, kept
  cvfx kit; _c2=$d; rn "$d"
  want "carve/C2: on the kit tree an absent script is MALFORMED" "TWIN-TABLE MALFORMED: .*not a regular file under the repo root: conformance/ghost1\\.sh"
  want "carve/C2: and the verdict is UNVERIFIED" '^PARITY-CORE: UNVERIFIED (the twin table is malformed'
  wantnot "carve/C2: nothing is carved on the kit tree" "twin rows carved"
  # C3 — off-kit, any other defect stays malformed (a 6-field row; a basename outside the charset)
  cvoff; _c3=$d
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' ghost1 exclude 'sh conformance/ghost1.sh' '' '' 'six fields' >> "$d/conformance/prepush-twins.tsv"
  tw Ghost_2 exclude 'sh conformance/ghost2.sh' '' '' '' 'bad basename'; commit_fx; rn "$d"
  want "carve/C3: a 6-field row off-kit is MALFORMED" "TWIN-TABLE MALFORMED: .*expected 7 tab-separated fields, got 6"
  want "carve/C3: a bad basename off-kit is MALFORMED" "TWIN-TABLE MALFORMED: .*basename outside"
  want "carve/C3: and the verdict is UNVERIFIED" '^PARITY-CORE: UNVERIFIED (the twin table is malformed'
  # C4 — carve ONLY the reason: an absent script AND an unknown kind is malformed, not carved
  cvoff; _c4=$d; cvrow ghost1 bogus; commit_fx; rn "$d"
  want "carve/C4: an absent script with an unknown kind is MALFORMED" "TWIN-TABLE MALFORMED: .*unknown kind: bogus"
  wantnot "carve/C4: and it is not carved" "twin rows carved"
  # C5 — a symlink is not absent: it stays MALFORMED
  cvoff; _c5=$d; cvrow ghost1 exclude; commit_fx; ln -s alpha.sh "$d/conformance/ghost1.sh"; rn "$d"   # uncommitted: HEAD does not track it
  want "carve/C5: a symlinked script off-kit is MALFORMED" "TWIN-TABLE MALFORMED: .*not a regular file under the repo root: conformance/ghost1\\.sh"
  wantnot "carve/C5: and it is not carved" "twin rows carved"
  # C6 — CI still runs it: an absent script this tree own ci.yml names stays MALFORMED
  mkci1 'sh conformance/ghost1.sh'; rm -f "$d/docs/ROADMAP-KIT.md"; _c6=$d; cvrow ghost1 exclude; commit_fx; rn "$d"
  want "carve/C6: an absent script the CI file names is MALFORMED" "TWIN-TABLE MALFORMED: .*not a regular file under the repo root: conformance/ghost1\\.sh"
  wantnot "carve/C6: and it is not carved" "twin rows carved"
  # C7 — committed in HEAD, then gone from the working tree (sparse checkout, skip-worktree, unstaged delete): NOT absent
  cvoff; _c7=$d; mkchk ghost1 'exit 0'; cvrow ghost1 exclude; commit_fx; rm -f "$d/conformance/ghost1.sh"; rn "$d"
  want "carve/C7: a script HEAD tracks but the working tree lacks is MALFORMED" "TWIN-TABLE MALFORMED: .*not a regular file under the repo root: conformance/ghost1\\.sh"
  wantnot "carve/C7: and it is not carved" "twin rows carved"
  # Each mutant must red its own cell AND still print the exact carved count, so a broken awk cannot pass as no-MALFORMED.
  # M1 — the marker test dropped: the carve applies on the kit tree too (C2 reds)
  trmut m1 -e 's/^off_kit() {.*/off_kit() { true; }/'
  [ -z "$TRM" ] || { cvmut "$_c2" "$TRM"
    wantnot "carve/M1 mutant: with the marker test dropped the kit tree no longer reads MALFORMED (C2 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M1 mutant: and it carved both rows" '^# twin rows carved: 2 (their'; }
  # M2 — the carve widened to every reason: C3's malformed rows are carved away (C3 reds)
  trmut m2 -e 's/^  if (e != "") print FNR ": " e > ERR; else if (cv) print/  if (e != "" \&\& !OFFKIT) print FNR ": " e > ERR; else if (cv || e != "") print/'
  [ -z "$TRM" ] || { cvmut "$_c3" "$TRM"
    wantnot "carve/M2 mutant: with the carve widened the malformed rows vanish (C3 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M2 mutant: and it carved both malformed rows" '^# twin rows carved: 2 (their'; }
  # M3 — the carve returns before the later tests (C4 reds)
  trmut m3 -e 's/^  if (e == "" && miss) {/  if (miss) {/' \
           -e 's/^  if (e != "") print FNR ": " e > ERR; else if (cv) print \$0 > CARVED;/  if (cv) print $0 > CARVED; else if (e != "") print FNR ": " e > ERR;/'
  [ -z "$TRM" ] || { cvmut "$_c4" "$TRM"
    wantnot "carve/M3 mutant: carving before the later tests lets the unknown kind through (C4 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M3 mutant: and it carved the row" '^# twin rows carved: 1 (their'; }
  # M4 — absence weakened to "not a regular file": the symlink is carved (C5 reds)
  trmut m4 -e 's/in ENT) &&/in SCR) \&\&/'
  [ -z "$TRM" ] || { cvmut "$_c5" "$TRM"
    wantnot "carve/M4 mutant: a symlink read as absent is carved (C5 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M4 mutant: and it carved the row" '^# twin rows carved: 1 (their'; }
  # M5 — the CI-mention test dropped: a script CI still names is carved (C6 reds)
  trmut m5 -e 's/ \&\& !index(CIT, "conformance\/" b "\.sh")//'
  [ -z "$TRM" ] || { cvmut "$_c6" "$TRM"
    wantnot "carve/M5 mutant: a script the CI file names is carved (C6 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M5 mutant: and it carved the row" '^# twin rows carved: 1 (their'; }
  # M6 — the HEAD test dropped: a script HEAD tracks but the working tree lacks is carved (C7 reds)
  trmut m6 -e 's/ && !(("conformance\/" b "\.sh") in HD)//'
  [ -z "$TRM" ] || { cvmut "$_c7" "$TRM"
    wantnot "carve/M6 mutant: a HEAD-tracked script missing from the tree is carved (C7 is RED)" "TWIN-TABLE MALFORMED"
    want "carve/M6 mutant: and it carved the row" '^# twin rows carved: 1 (their'; }
}

# SWAS-1050 E5: the ci-copy kind (design §3.2, the nine rules). cc_fx <ci-line…> — a kit-shaped fixture: conformance/src.sh is real, no copy file, one block-scalar step
# (its first line is ci.yml line 6); the caller adds rows, then commit_fx. cc_rows <src-shape> <copy-shape> adds the source's exclude row and the copy's ci-copy row.
# ccm <repo> <lane> — a --census run of a lane COPY (a mutant, or the harness copy that is never handed a CI file) -> DVOUT/DVRC.
# cc_direct <dir> <ci-file> — read_twins called DIRECTLY (carve cell C1's way, no census in front of it): prints the row errors, then the carved count.
cc_fx() {
  d=$(mkrepo); mkchk src 'exit 0'
  { printf 'name: fx\njobs:\n  j1:\n    steps:\n      - run: |\n'
    for _ccl in "$@"; do printf '          %s\n' "$_ccl"; done; } > "$d/.github/workflows/ci.yml"
}
cc_rows() { tw src exclude "$1" '' '' '' 'fixture: the source named on the creation line'; tw cp ci-copy "$2" src '' '' 'fixture: CI makes this copy from src'; }
ccm() { DVOUT=$( cd "$1" && sh "$2" --census 2>&1 ) && DVRC=0 || DVRC=$?; }
cc_direct() {
  ( _cw=$(mktemp -d "${TMPDIR:-/tmp}/cc-XXXXXX") && cd "$1" && WORK=$_cw && find conformance -maxdepth 1 -type f -name '*.sh' > "$WORK/scripts" &&
    read_twins "$2"; cat "$WORK/twins.err"; printf 'carved=%s\n' "$(wc -l < "$WORK/twins.carved" | tr -d ' ')" )
}
selftest_ci_copy() {
  _cp1='cp conformance/src.sh conformance/cp.sh'; _cp2="awk '{ print }' conformance/src.sh > conformance/cp.sh"
  # the harness copy: a lane that is never handed a CI file, so read_twins sees CIOK=0 (a copy cannot be driven directly)
  trmut cc4h -e 's|-v CIF="${1:-}"|-v CIF=""|'; _cch=$TRM
  # CC-OK — a cp line, then an awk redirect line plus the run line: accounted, green, tallied on its own
  cc_fx "$_cp1"; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; commit_fx; _cok=$d; cs "$d"
  sfx "ci-copy/CC-OK: a cp creation line, a real source and no copy file: the census is green (rc 0)" 0 "$DVRC"
  wantnot "ci-copy/CC-OK: no row error" "TWIN-TABLE MALFORMED"
  want "ci-copy/CC-OK: the copy mention is accounted as ci-copy" "^6${TAB}cp${TAB}ci-copy:"
  want "ci-copy/CC-OK: the tally reads 1 ci-copy beside the source's 1 exclude" "· 1 exclude · 1 ci-copy · 0 UNACCOUNTED"
  cc_fx "$_cp2" 'if sh conformance/cp.sh --selftest > out.txt 2>&1; then :; fi'; cc_rows "awk '{ print }' conformance/src.sh" '> conformance/cp.sh'
  tw cp ci-copy 'if sh conformance/cp.sh --selftest' src '' '' 'fixture: the run of the copy'; commit_fx; cs "$d"
  sfx "ci-copy/CC-OK: an awk redirect creation line plus a run line is green (rc 0)" 0 "$DVRC"
  want "ci-copy/CC-OK: the run line is accounted too (2 ci-copy)" "· 1 exclude · 2 ci-copy · 0 UNACCOUNTED"
  # CC-NOCI (M64) — the copy is only run, never made
  cc_fx 'sh conformance/cp.sh --selftest'; tw cp ci-copy 'sh conformance/cp.sh --selftest' src '' '' 'fixture: only run'; commit_fx; _cnoci=$d; cs "$d"
  sfx "ci-copy/CC-NOCI: rc 1" 1 "$DVRC"
  want "ci-copy/CC-NOCI: no CI line makes the copy" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  # CC-EXISTS (M65) — a real conformance/cp.sh in the tree
  cc_fx "$_cp1"; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; mkchk cp 'exit 0'; commit_fx; _cex=$d; cs "$d"
  sfx "ci-copy/CC-EXISTS: rc 1" 1 "$DVRC"
  want "ci-copy/CC-EXISTS: a ci-copy names a script the tree carries" "TWIN-TABLE MALFORMED: .*a ci-copy names a script the tree carries"
  # CC-NOSRC (M66) — the source script is absent
  cc_fx 'cp conformance/nosrc.sh conformance/cp.sh'; tw cp ci-copy 'conformance/nosrc.sh conformance/cp.sh' nosrc '' '' 'fixture: no source'; commit_fx; _cns=$d; cs "$d"
  sfx "ci-copy/CC-NOSRC: rc 1" 1 "$DVRC"
  want "ci-copy/CC-NOSRC: the regular-file message names the source" "TWIN-TABLE MALFORMED: .*not a regular file under the repo root: conformance/nosrc\\.sh"
  # CC-TALLY (M67) — its own tally, never folded into exclude, never carved on the kit tree
  _cw=$( cd "$_cok" && _cwd=$(mktemp -d "${TMPDIR:-/tmp}/cc-XXXXXX") && WORK=$_cwd && find conformance -maxdepth 1 -type f -name '*.sh' > "$WORK/scripts" &&
         read_twins "$CI_DEFAULT" && twin_exec_check && cat "$WORK/twins.ok" && printf 'carved=%s\n' "$(wc -l < "$WORK/twins.carved" | tr -d ' ')" )
  DVOUT=$_cw
  want "ci-copy/CC-TALLY: the ci-copy row reached twins.ok" "^cp${TAB}ci-copy${TAB}"
  want "ci-copy/CC-TALLY: and was never carved on the kit tree" '^carved=0$'
  cs "$_cok"; want "ci-copy/CC-TALLY: the summary counts it on its own, not as an exclude" "· 1 exclude · 1 ci-copy ·"
  # CC-REDIR (M68) — a source run, a > elsewhere, no write of the copy
  cc_fx 'sh conformance/src.sh > /dev/null; sh conformance/cp.sh'; tw src exclude 'sh conformance/src.sh > /dev/null' '' '' '' 'fixture'
  tw cp ci-copy 'sh conformance/cp.sh' src '' '' 'fixture'; commit_fx; _credir=$d; cs "$d"
  want "ci-copy/CC-REDIR: a > after the source that does not write the copy makes nothing" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  # CC-2ND (M69) — a correct creation line plus a second writer
  cc_fx "$_cp1" 'echo x > conformance/cp.sh'; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; commit_fx; _c2nd=$d; cs "$d"
  want "ci-copy/CC-2ND: a second CI line writes the copy" "TWIN-TABLE MALFORMED: .*a second CI line writes this copy"
  # CC-NOCIF (M70) — read_twins called directly with an unreadable CI file, and the harness copy that is never handed one
  _o=$(cc_direct "$_cok" .github/workflows/nonesuch.yml); DVOUT=$_o
  want "ci-copy/CC-NOCIF: an unreadable CI file is a row error, never a pass" "the CI file is unreadable, so no copy can be proved"
  ccm "$_cok" "$_cch"; want "ci-copy/CC-NOCIF: a lane handed no CI file reports the same (census, harness copy)" "TWIN-TABLE MALFORMED: .*the CI file is unreadable, so no copy can be proved"
  # an EMPTY CI file is unreadable too (E5 rule 4): the first getline reads no line. Direct, then the census through a lane copy handed an empty file.
  _cemp=$WORK/cc-empty; : > "$_cemp"
  _o=$(cc_direct "$_cok" "$_cemp"); DVOUT=$_o
  want "ci-copy/CC-NOCIF: an empty CI file is a row error, never a pass (direct)" "the CI file is unreadable, so no copy can be proved"
  trmut cc4e -e 's|-v CIF="${1:-}"|-v CIF="'"$_cemp"'"|'; _cce=$TRM
  [ -z "$_cce" ] || { ccm "$_cok" "$_cce"; want "ci-copy/CC-NOCIF: a lane handed an empty CI file reports the same (census)" "TWIN-TABLE MALFORMED: .*the CI file is unreadable, so no copy can be proved"; }
  # CC-NOLIST (M71) — read_twins called directly where git ls-tree fails: outside any git repository; and the census on an unborn HEAD
  _nd=$(mktemp -d "${TMPDIR:-/tmp}/cc-nl-XXXXXX"); mkdir -p "$_nd/conformance"; printf '#!/bin/sh\nexit 0\n' > "$_nd/conformance/src.sh"
  printf 'name: fx\njobs:\n  j1:\n    steps:\n      - run: %s\n' "$_cp1" > "$_nd/ci.yml"
  printf 'cp\tci-copy\t%s\tsrc\t\t\tfixture\n' 'conformance/src.sh conformance/cp.sh' > "$_nd/conformance/prepush-twins.tsv"
  _o=$( GIT_CEILING_DIRECTORIES=$(dirname "$_nd"); export GIT_CEILING_DIRECTORIES; cc_direct "$_nd" ci.yml ); DVOUT=$_o
  want "ci-copy/CC-NOLIST: with no tree listing the row errors: an empty listing is never read as absent" "the tree listing could not be built, so the copy cannot be proved absent"
  cc_fx "$_cp1"; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; _cnl=$d; cs "$d"
  want "ci-copy/CC-NOLIST: the census on an unborn HEAD says the same" "TWIN-TABLE MALFORMED: .*the tree listing could not be built"
  # CC-SEMI (M74) — the source and the redirect into the copy are not one command
  cc_fx 'cat conformance/src.sh > /dev/null; echo x > conformance/cp.sh'; tw src exclude 'cat conformance/src.sh' '' '' '' 'fixture'
  tw cp ci-copy 'echo x > conformance/cp.sh' src '' '' 'fixture'; commit_fx; _csemi=$d; cs "$d"
  want "ci-copy/CC-SEMI: a ; between the source and the redirect makes no copy" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  # CC-MV (M75, M77) — a mv onto the copy on its own line, then on a line that also runs it
  cc_fx "$_cp1" 'mv other.sh conformance/cp.sh'; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; commit_fx; _cmv1=$d; cs "$d"
  want "ci-copy/CC-MV: a mv onto the copy is a second writer" "TWIN-TABLE MALFORMED: .*a second CI line writes this copy"
  cc_fx "$_cp1" 'sh conformance/cp.sh --selftest; mv other.sh conformance/cp.sh'; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; commit_fx; _cmv2=$d; cs "$d"
  want "ci-copy/CC-MV: a mv after a run of the copy on the same line is a second writer too" "TWIN-TABLE MALFORMED: .*a second CI line writes this copy"
  # CC-OTHER (M72) — a row accounts its own basename only: the verify run joined to the creation line stays UNACCOUNTED
  cc_fx "$_cp1 && sh conformance/verify.sh"; cc_rows 'cp conformance/src.sh' 'conformance/cp.sh && '; commit_fx; _cot=$d; cs "$d"
  want "ci-copy/CC-OTHER: the copy is accounted" "^6${TAB}cp${TAB}ci-copy:"
  want "ci-copy/CC-OTHER: and verify, with no row of its own, is still UNACCOUNTED" "^6${TAB}verify${TAB}UNACCOUNTED$"
  # CC-BAK (M79) — a redirect into a longer name is no write of the copy; CC-CPLAST (M80) — the copy is the cp last argument
  cc_fx 'cat conformance/src.sh > conformance/cp.sh.bak'; tw src exclude 'cat conformance/src.sh' '' '' '' 'fixture'
  tw cp ci-copy '> conformance/cp.sh.bak' src '' '' 'fixture'; commit_fx; _cbak=$d; cs "$d"
  want "ci-copy/CC-BAK: a redirect into conformance/cp.sh.bak makes no copy" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  cc_fx 'cp conformance/src.sh conformance/cp.sh extra'; tw src exclude 'cp conformance/src.sh' '' '' '' 'fixture'
  tw cp ci-copy 'conformance/cp.sh extra' src '' '' 'fixture'; commit_fx; _ccpl=$d; cs "$d"
  want "ci-copy/CC-CPLAST: a cp whose last argument is not the copy makes no copy" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  # CC-APPEND (M81) — a >> into the copy is no creation line
  cc_fx 'cat conformance/src.sh >> conformance/cp.sh'; cc_rows 'cat conformance/src.sh' '>> conformance/cp.sh'; commit_fx; _capp=$d; cs "$d"
  want "ci-copy/CC-APPEND: an append into the copy makes no copy" "TWIN-TABLE MALFORMED: .*no CI line makes this copy from its source"
  # CC-ANDRUN — a run line joined by && after another command is a run (rule 3 b); CC-RUNSTRIP — a one-line run: step (no block scalar) is a run too
  cc_fx "$_cp1" 'true && sh conformance/cp.sh'; cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'
  tw cp ci-copy 'true && sh conformance/cp.sh' src '' '' 'fixture: the run of the copy'; commit_fx; cs "$d"
  sfx "ci-copy/CC-ANDRUN: a run line after && passes rule 3 (b) (rc 0)" 0 "$DVRC"
  wantnot "ci-copy/CC-ANDRUN: no row error" "TWIN-TABLE MALFORMED"
  want "ci-copy/CC-ANDRUN: the run line is accounted too (2 ci-copy)" "· 1 exclude · 2 ci-copy · 0 UNACCOUNTED"
  d=$(mkrepo); mkchk src 'exit 0'
  printf 'name: fx\njobs:\n  j1:\n    steps:\n      - run: |\n          %s\n      - run: sh conformance/cp.sh --selftest\n' "$_cp1" > "$d/.github/workflows/ci.yml"
  cc_rows 'cp conformance/src.sh' 'conformance/src.sh conformance/cp.sh'; tw cp ci-copy 'sh conformance/cp.sh --selftest' src '' '' 'fixture: the run of the copy'; commit_fx; _crs=$d; cs "$d"
  sfx "ci-copy/CC-RUNSTRIP: a one-line run: step that runs the copy passes (rc 0)" 0 "$DVRC"
  wantnot "ci-copy/CC-RUNSTRIP: no row error" "TWIN-TABLE MALFORMED"
  want "ci-copy/CC-RUNSTRIP: the run line is accounted too (2 ci-copy)" "· 1 exclude · 2 ci-copy · 0 UNACCOUNTED"
  # CC-COL4 — a row whose source (col 4) is its own basename
  cc_fx "$_cp1"; tw src exclude 'cp conformance/src.sh' '' '' '' 'fixture'; tw cp ci-copy 'conformance/src.sh conformance/cp.sh' cp '' '' 'fixture: source is its own copy'; commit_fx; cs "$d"
  want "ci-copy/CC-COL4: a local-argv equal to the basename errors with its message" "TWIN-TABLE MALFORMED: .*a ci-copy needs a local-argv naming its source script"
  # CC-OFFKIT (M73, M76) — an adopter tree whose CI file never names the copy: carved and counted, never run; and with no CI file it errors, never carves
  cvoff; tw cp ci-copy 'cp conformance/alpha.sh conformance/cp.sh' alpha '' '' 'fixture: CI-only copy'; commit_fx; _cof=$d; rn "$d" --verbose
  sfx "ci-copy/CC-OFFKIT: rc 0" 0 "$DVRC"
  want "ci-copy/CC-OFFKIT: the row is carved and counted" '^# twin rows carved: 1 (their'
  wantnot "ci-copy/CC-OFFKIT: and never malformed" "TWIN-TABLE MALFORMED"
  wantnot "ci-copy/CC-OFFKIT: and never run" 'conformance/cp\.sh'
  _o=$(cc_direct "$_cof" .github/workflows/nonesuch.yml); DVOUT=$_o
  want "ci-copy/CC-OFFKIT: with an unreadable CI file the row errors (direct)" "the CI file is unreadable, so no copy can be proved"
  want "ci-copy/CC-OFFKIT: and is not carved (direct)" '^carved=0$'
  cvmut "$_cof" "$_cch"
  want "ci-copy/CC-OFFKIT: a lane handed no CI file errors on the adopter tree too" "TWIN-TABLE MALFORMED: .*the CI file is unreadable"
  wantnot "ci-copy/CC-OFFKIT: and carves nothing" "twin rows carved"
  # ---- the mutants M64-M77: each lane COPY must turn its own cell RED (the cell's message is gone) ----
  trmut m64 -e '/# CC3A$/d'
  [ -z "$TRM" ] || { ccm "$_cnoci" "$TRM"; wantnot "ci-copy/M64 mutant: with rule 3 (a) dropped a run-only copy passes (CC-NOCI is RED)" "no CI line makes this copy"; want "ci-copy/M64 mutant: and the lane ran to its end" "^# census: "; }
  trmut m65 -e '/# CC1$/d'
  [ -z "$TRM" ] || { ccm "$_cex" "$TRM"; wantnot "ci-copy/M65 mutant: with rule 1 dropped a real copy file passes (CC-EXISTS is RED)" "a ci-copy names a script the tree carries"; want "ci-copy/M65 mutant: and the lane ran to its end" "^# census: "; }
  trmut m66 -e '/# CC2$/d'
  [ -z "$TRM" ] || { ccm "$_cns" "$TRM"; wantnot "ci-copy/M66 mutant: with rule 2 dropped a missing source passes (CC-NOSRC is RED)" "not a regular file under the repo root: conformance/nosrc"; want "ci-copy/M66 mutant: and the lane ran to its end" "^# census: "; }
  trmut m67 -e '/# CC9$/s/ncc++/nx++/'
  [ -z "$TRM" ] || { ccm "$_cok" "$TRM"; wantnot "ci-copy/M67 mutant: counted as an exclude the tally moves (CC-TALLY is RED)" "· 1 exclude · 1 ci-copy ·"; want "ci-copy/M67 mutant: and the lane ran to its end" "^# census: "; }
  trmut m68 -e '/# CC3R$/s/.*/  pr = index(l, ">")/'
  [ -z "$TRM" ] || { ccm "$_credir" "$TRM"; wantnot "ci-copy/M68 mutant: any > after the source makes the copy (CC-REDIR is RED)" "no CI line makes this copy"; want "ci-copy/M68 mutant: and the lane ran to its end" "^# census: "; }
  trmut m69 -e '/# CC3B$/s/.*/      good = 1/'
  [ -z "$TRM" ] || { ccm "$_c2nd" "$TRM"; wantnot "ci-copy/M69 mutant: with rule 3 (b) dropped a second writer passes (CC-2ND is RED)" "a second CI line writes this copy"; want "ci-copy/M69 mutant: and the lane ran to its end" "^# census: "; }
  trmut m70 -e 's|-v CIF="${1:-}"|-v CIF=""|' -e '/# CC4$/d'
  [ -z "$TRM" ] || { ccm "$_cok" "$TRM"; wantnot "ci-copy/M70 mutant: CIOK=0 read as a pass (CC-NOCIF is RED)" "the CI file is unreadable"; want "ci-copy/M70 mutant: and the lane ran to its end" "^# census: "; }
  trmut m71 -e '/# CC1L$/d'
  [ -z "$TRM" ] || { ccm "$_cnl" "$TRM"; wantnot "ci-copy/M71 mutant: with the listing-ok test dropped an unbuilt listing reads as absent (CC-NOLIST is RED)" "the tree listing could not be built"; want "ci-copy/M71 mutant: and the lane ran to its end" "^# census: "; }
  trmut m72 -e 's/SB\[i\]==b \&\& SH\[i\] != ""/(SB[i]==b || SK[i]=="ci-copy") \&\& SH[i] != ""/'
  [ -z "$TRM" ] || { ccm "$_cot" "$TRM"; wantnot "ci-copy/M72 mutant: a ci-copy row accounts every mention on its line (CC-OTHER is RED)" "^6${TAB}verify${TAB}UNACCOUNTED$"; want "ci-copy/M72 mutant: and the lane ran to its end" "^# census: "; }
  trmut m73 -e '/# CC6$/d'
  [ -z "$TRM" ] || { cvmut "$_cof" "$TRM"; want "ci-copy/M73 mutant: with rule 6 dropped the adopter tree errors instead of carving (CC-OFFKIT is RED)" "TWIN-TABLE MALFORMED"; }
  trmut m74 -e '/# CC3SEMI$/d'
  [ -z "$TRM" ] || { ccm "$_csemi" "$TRM"; wantnot "ci-copy/M74 mutant: with the same-command test dropped a ; between source and redirect passes (CC-SEMI is RED)" "no CI line makes this copy"; want "ci-copy/M74 mutant: and the lane ran to its end" "^# census: "; }
  trmut m75 -e '/# CC3B$/s|.*|      good = (pre !~ />[[:space:]]*$/ \&\& pre !~ /cp[[:space:]]+[^[:space:]]*[[:space:]]*$/)|'
  [ -z "$TRM" ] || { ccm "$_cmv1" "$TRM"; wantnot "ci-copy/M75 mutant: a deny-list without mv lets the mv through (CC-MV is RED)" "a second CI line writes this copy"; want "ci-copy/M75 mutant: and the lane ran to its end" "^# census: "; }
  trmut m76 -e 's|-v CIF="${1:-}"|-v CIF=""|' -e '/# CC4$/s/!CIOK/!CIOK \&\& !OFFKIT/'
  [ -z "$TRM" ] || { cvmut "$_cof" "$TRM"; want "ci-copy/M76 mutant: carving with no CI file (CC-OFFKIT second leg is RED)" '^# twin rows carved: 1 (their'; }
  trmut m77 -e '/# CC3OCC$/s/while (/if (/'
  [ -z "$TRM" ] || { ccm "$_cmv2" "$TRM"; wantnot "ci-copy/M77 mutant: a line judged by its first occurrence only lets the later mv through (CC-MV leg 2 is RED)" "a second CI line writes this copy"; want "ci-copy/M77 mutant: and the lane ran to its end" "^# census: "; }
  # M83 — an empty CI file read as readable (getline's 0 at end of file taken for a line): the empty-file leg of CC-NOCIF reds
  trmut m83 -e 's|-v CIF="${1:-}"|-v CIF="'"$_cemp"'"|' -e '/CIOK = (CIF/s/(getline ln < CIF) > 0)/(getline ln < CIF) >= 0)/'
  if [ -z "$TRM" ]; then echo "FAIL: ci-copy/M83 mutant: the sed did not apply, so the mutant proves nothing"; SF=1; else ccm "$_cok" "$TRM"; wantnot "ci-copy/M83 mutant: an empty CI file read as readable (CC-NOCIF empty leg is RED)" "the CI file is unreadable"; want "ci-copy/M83 mutant: and the lane ran to its end" "^# census: "; fi
  # M79 — the end-of-name test dropped from the redirect: > conformance/cp.sh.bak makes the copy (CC-BAK reds)
  trmut m79 -e '/# CC3R$/s/ && ccnameend(substr(l, RSTART + RLENGTH, 1))//'
  if [ -z "$TRM" ]; then echo "FAIL: ci-copy/M79 mutant: the sed did not apply, so the mutant proves nothing"; SF=1; else ccm "$_cbak" "$TRM"; wantnot "ci-copy/M79 mutant: a redirect into cp.sh.bak makes the copy (CC-BAK is RED)" "no CI line makes this copy"; want "ci-copy/M79 mutant: and the lane ran to its end" "^# census: "; fi
  # M80 — the cp last-argument test dropped: cp src copy extra makes the copy (CC-CPLAST reds)
  trmut m80 -e '/# CC3CP$/s/ && cclast(substr(l, re))//'
  if [ -z "$TRM" ]; then echo "FAIL: ci-copy/M80 mutant: the sed did not apply, so the mutant proves nothing"; SF=1; else ccm "$_ccpl" "$TRM"; wantnot "ci-copy/M80 mutant: a cp with a further argument makes the copy (CC-CPLAST is RED)" "no CI line makes this copy"; want "ci-copy/M80 mutant: and the lane ran to its end" "^# census: "; fi
  # M81 — the append test dropped: >> into the copy makes it (CC-APPEND reds)
  trmut m81 -e '/# CC3APP$/d'
  if [ -z "$TRM" ]; then echo "FAIL: ci-copy/M81 mutant: the sed did not apply, so the mutant proves nothing"; SF=1; else ccm "$_capp" "$TRM"; wantnot "ci-copy/M81 mutant: an append into the copy makes it (CC-APPEND is RED)" "no CI line makes this copy"; want "ci-copy/M81 mutant: and the lane ran to its end" "^# census: "; fi
  # M82 — the run: key not stripped: a one-line run step reads as a second writer (CC-RUNSTRIP reds)
  trmut m82 -e 's/l = ccbody(l)/l = l/'
  if [ -z "$TRM" ]; then echo "FAIL: ci-copy/M82 mutant: the sed did not apply, so the mutant proves nothing"; SF=1; else ccm "$_crs" "$TRM"; want "ci-copy/M82 mutant: a one-line run step is judged with its run: key and reads as a second writer (CC-RUNSTRIP is RED)" "a second CI line writes this copy"; want "ci-copy/M82 mutant: and the lane ran to its end" "^# census: "; fi
}

selftest_shim() {
  one_step; mkchk alpha '{ command -v sh; ls "$(dirname "$(command -v sh)")"; ls -ld "$(dirname "$(command -v sh)")"; cat "$(command -v sh)"; } > "$PWD/shim.out" 2>&1'
  commit_fx; rn "$d" --warranted; want "shim: the report header names the resolved dash" "^# shell: dash /"   # --warranted: the probe is a core-live check
  _wr=$(workroot); DVOUT=$(cat "$d/shim.out" 2>/dev/null || echo MISSING)
  sfx "shim: a child's \`sh\` resolves to the shim under the work root" "$_wr/shim/sh" "$(sed -n 1p "$d/shim.out")"
  sfx "shim: the shim dir holds EXACTLY sh" "sh" "$(sed -n 2p "$d/shim.out")"
  want "shim: the shim dir is 0700" "^drwx------"; want "shim: and its sh execs the resolved dash" "^exec .*dash "
}

# SERIAL at J = 1, BOUNDED at J >= 2, by OBSERVATION, not by grep: two invocations that log their own start and end must not interleave at J = 1. (M-1: run_timed backgrounds the invocation itself AND a watchdog, then `wait`s — the `wait` is the serialization, so only an observation can prove it.)
selftest_bounded_fanout() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  mkchk alpha 'echo a-start >> "$PWD/ser.out"; sleep 2; echo a-end >> "$PWD/ser.out"'
  mkchk beta  'echo b-start >> "$PWD/ser.out"; sleep 1; echo b-end >> "$PWD/ser.out"'
  commit_fx; rn "$d" --warranted   # the two probes are core-live checks: only --warranted runs them; rn is LANE_J1
  sfx "no-fanout: at J = 1 the invocations never overlap" "a-start a-end b-start b-end" "$(tr '\n' ' ' < "$d/ser.out" | sed 's/ $//')"
  # PL1 (SWAS-868): four probes each create live.<n>, hold 3 s, append the count of live.* to cnt, hold again, then remove the marker. 2 <= max(cnt) <= J on LANE_J2, and 1 on LANE_J1.
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh' 'sh conformance/gamma.sh'
  for _n in alpha beta gamma; do mkchk "$_n" 'touch "$PWD/live.$$"; sleep 2; ls "$PWD" | grep -c "^live\." >> "$PWD/cnt"; sleep 2; rm -f "$PWD/live.$$"'; done
  commit_fx
  pl_mx() { sort -n "$d/cnt" 2>/dev/null | tail -n 1; }
  rnl "$LANE_J1" "$d" --warranted
  sfx "PL1: at J = 1 the three probes never overlap (the highest live count is 1)" 1 "$(pl_mx)"
  rm -f "$d/cnt"; rnl "$LANE_J2" "$d" --warranted
  want "PL1: the J = 2 lane says so" "^# pool: J=2 "
  sfx "PL1: at J = 2 the probes overlap and never exceed J (2 <= the highest live count <= 2)" ok "$([ "$(pl_mx)" -ge 2 ] 2>/dev/null && [ "$(pl_mx)" -le 2 ] 2>/dev/null && echo ok || echo "highest=$(pl_mx)")"
  TRSRC=$LANE_J2 trmut pl1a -e '/# PLJCLAMP$/s/POOL_C - 1/POOL_C + 1/'
  [ -z "$TRM" ] || { rm -f "$d/cnt"; rnl "$TRM" "$d" --warranted
    sfx "PL1 mutant: with the cores clamp + 1 the lane runs more than J at once (the cell is RED)" yes "$([ "$(pl_mx)" -gt 2 ] 2>/dev/null && echo yes || echo no)"; }
  TRSRC=$LANE_J2 trmut pl1b -e '/# PLGUARD$/s/-lt "\$POOL_J"/-le "$POOL_J"/'
  [ -z "$TRM" ] || { rm -f "$d/cnt"; rnl "$TRM" "$d" --warranted
    sfx "PL1 mutant: with the dispatch guard -lt read as -le the lane runs J + 1 at once (the cell is RED)" yes "$([ "$(pl_mx)" -gt 2 ] 2>/dev/null && echo yes || echo no)"; }
}

selftest_no_write() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  _s1=$( cd "$d" && git status --porcelain && git for-each-ref refs/ ); rn "$d"
  _s2=$( cd "$d" && git status --porcelain && git for-each-ref refs/ )
  sfx "no-write: git status and refs/ are byte-identical across a default run" "$_s1" "$_s2"
  # PREPUSH-CORE-DEFAULT: the default no longer executes core-live, so the writer-capable path is --warranted.
  # The --warranted half runs with the CACHE ON (a temp HOME): the one place the lane records state, which
  # must land under HOME and nowhere in the repo.
  _h=$(mktemp -d "${TMPDIR:-/tmp}/fx-home-XXXXXX"); cr
  _s3=$( cd "$d" && git status --porcelain && git for-each-ref refs/ )
  sfx "no-write: and across a --warranted run with the cache ON (core-live executed, a pass recorded)" "$_s1" "$_s3"
  _pf=$(ls "$_h"/.local/state/sparkwright/prepush/*/passed 2>/dev/null | sed -n 1p)
  sfx "no-write: the record landed under the temp HOME, not in the repo" yes "$([ -n "$_pf" ] && [ -f "$_pf" ] && echo yes || echo no)"
  # SWAS-568 (RL11): the run log and the report write nothing in the repo either
  _rf=$(ls "$_h"/.cache/sparkwright/prepush/*/runs.log 2>/dev/null | sed -n 1p)
  sfx "no-write: the run log landed under the temp HOME too" yes "$([ -n "$_rf" ] && [ -f "$_rf" ] && echo yes || echo no)"
  DVOUT=$( cd "$d" && HOME=$_h sh "$LANE" --log-report --base HEAD 2>&1 ) || :
  _s4=$( cd "$d" && git status --porcelain && git for-each-ref refs/ )
  sfx "no-write: and across a --log-report run (status and refs byte-identical)" "$_s1" "$_s4"
}

selftest_no_exec_of_context() {
  mkcin 'sh conformance/alpha.sh; echo NEEDLE-NOT-RUN' 'sh conformance/beta.sh --ok'
  mkchk alpha 'exit 0'; mkchk beta 'exit 0'; commit_fx; rn "$d" --warranted --verbose   # core-live runs only under --warranted
  want "no-exec: --verbose echoes the executed-argv log" "^#   sh conformance/beta\.sh --ok$"; wantnot "no-exec: no token from a context line is ever executed" "NEEDLE-NOT-RUN"
  sfx "no-exec: exactly one invocation ran (the always-on secret-scan row aside)" "1" "$(printf '%s\n' "$DVOUT" | grep '^#   sh conformance/' | grep -vc 'secret-scan-wired' || :)"
  # M2: a QUOTED operand reaches the check UNQUOTED — shell-equivalent argv, not literal quote bytes.
  mkcin "sh conformance/beta.sh '--flag'"; commit_fx; rn "$d" --warranted --verbose
  want "no-exec/argv: a quoted operand is executed without its quotes" "^#   sh conformance/beta\.sh --flag$"
  # M-6: the log's honesty does not depend on today's charset. qtok is the quoting the log applies.
  sfx "no-exec/log: a closed-charset token is logged bare"        "--ok" "$(qtok '--ok')"
  sfx "no-exec/log: a token with a SPACE is logged quoted"        "'a b'" "$(qtok 'a b')"
  sfx "no-exec/log: an embedded quote cannot close the quoting"   "'a'\\''b'" "$(qtok "a'b")"
}

# PREPUSH-CORE-DEFAULT (design §8): the CI-derived core-live set is ABSENT from the default run and PRESENT
# under --warranted. The probe is a marker file the check writes: absence is observed, not inferred from a
# report line. Reverting run_core to run core-live unconditionally reds the default half; making --warranted
# skip it reds the second half.
selftest_core_live_default() {
  one_step; mkchk alpha 'echo RAN-ALPHA > "$PWD/live.out"'; commit_fx
  rn "$d" --verbose; sfx "core-live/default: rc 0" 0 "$DVRC"
  want "core-live/default: the NOT-run note says how many were left to --warranted and CI" "^# core-live: 1 CI-derived checks NOT run by default"
  want "core-live/default: the bucket derivation is unchanged (it is still counted as core-live)" "^# buckets: 1 core-live "
  wantnot "core-live/default: no core-live invocation is reported OK" "^  OK    core-live "
  wantnot "core-live/default: and the check is not in the executed-argv log" "^#   sh conformance/alpha\.sh$"
  sfx "core-live/default: the check never ran (its marker file is absent)" no "$([ -e "$d/live.out" ] && echo yes || echo no)"
  rn "$d" --warranted --verbose; sfx "core-live/warranted: rc 0" 0 "$DVRC"
  want "core-live/warranted: the SAME check runs and is reported OK" "^  OK    core-live *alpha "
  wantnot "core-live/warranted: and the NOT-run note is absent" "^# core-live: .* NOT run"
  sfx "core-live/warranted: its marker file exists" yes "$([ -e "$d/live.out" ] && echo yes || echo no)"
}

# PREPUSH-CORE-DEFAULT (design §8): the default's shellcheck sees ONLY the listing's shell files. A dirty file
# COMMITTED before the base is in collect()'s scope but not in the listing; a dirty file created after is both.
# Needs a real shellcheck: without one the leg says SKIP out loud (never a vacuous pass).
selftest_shellcheck_scoped() {
  if ! command -v shellcheck >/dev/null 2>&1; then
    echo "SKIP: shellcheck-scoped: shellcheck is not installed — the scoped-lint legs were NOT exercised here (CI exercises them)"; return 0
  fi
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/shellcheck.sh" ]; then
    echo "SKIP: shellcheck-scoped: conformance/shellcheck.sh is not in this tree — legs NOT exercised"; return 0
  fi
  one_step; cp "$KROOT/conformance/shellcheck.sh" "$d/conformance/"
  printf '#!/bin/sh\nx=$1\nif [ "$x" == "bad" ]; then echo bad; fi\n' > "$d/conformance/dirtyu.sh"   # SC3014, committed => UNLISTED
  commit_fx
  printf '#!/bin/sh\nx=$1\nif [ "$x" == "bad" ]; then echo bad; fi\n' > "$d/conformance/dirtyl.sh"   # SC3014, untracked => LISTED
  rn "$d"
  sfx "shellcheck-scoped: a LISTED dirty shell file FAILS the default run (rc 1)" 1 "$DVRC"
  want "shellcheck-scoped: the failing row is the scoped core-shellcheck arm" "^  FAIL  core-shellcheck "
  want "shellcheck-scoped: shellcheck's own finding names the listed file" "^        | In conformance/dirtyl\.sh line"
  wantnot "shellcheck-scoped: and never the unlisted dirty file" "dirtyu\.sh"
  rm -f "$d/conformance/dirtyl.sh"
  printf '#!/bin/sh\nx="hello"\nprintf "%%s\\n" "$x"\n' > "$d/conformance/cleanl.sh"                   # untracked => LISTED, clean
  rn "$d"
  sfx "shellcheck-scoped: an UNLISTED dirty file does not fail the default run (rc 0)" 0 "$DVRC"
  want "shellcheck-scoped: the scoped arm ran and is OK" "^  OK    core-shellcheck "
  rm -f "$d/conformance/cleanl.sh"; : > "$d/notes.txt"
  rn "$d"
  want "shellcheck-scoped: a listing with no shell file skips the arm, naming why" "^# skipped: scoped shellcheck — the listing names no shell file"
  wantnot "shellcheck-scoped: and no core-shellcheck row is reported" "core-shellcheck"
}

# SWAS-175: the default run scans <merge-base>..HEAD through `secret-scan-wired.sh --range`. The fixture carries
# the REAL checker and a STUB gitleaks (GITLEAKS_BIN) that records its argv, so the range reaches the scanner
# exactly as CI hands it over. A finding is a FAIL naming the arm; the checker's rc 2 (gitleaks absent) renders
# UNVERIFIED and BLOCKS (verdict UNVERIFIED, rc 1) -- never a skip, never an OK.
selftest_secretscan_scoped() {
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/secret-scan-wired.sh" ]; then
    echo "SKIP: secretscan-scoped: conformance/secret-scan-wired.sh is not in this tree — legs NOT exercised"; return 0
  fi
  one_step; cp "$KROOT/conformance/secret-scan-wired.sh" "$d/conformance/"; commit_fx
  _gb=$WORK/gl-stub; _ga=$WORK/gl-argv; _hd=$(git -C "$d" rev-parse HEAD)
  stub_gl() { printf '#!/bin/sh\nif [ "$1" = version ]; then echo 8.24.3; exit 0; fi\nprintf "%%s\\n" "$@" > %s\nexit %s\n' "$_ga" "$1" > "$_gb"; chmod +x "$_gb"; rm -f "$_ga"; }
  stub_gl 0; env_rn "$d" GITLEAKS_BIN "$_gb"
  sfx "secretscan-scoped: a clean range scan is OK (rc 0)" 0 "$DVRC"
  want "secretscan-scoped: the core-secretscan row is OK" "^  OK    core-secretscan "
  sfx "secretscan-scoped: the scanner got exactly --log-opts=<merge-base>..HEAD" "--log-opts=$_hd..HEAD" "$(grep -e '^--log-opts=' "$_ga" || :)"
  stub_gl 1; env_rn "$d" GITLEAKS_BIN "$_gb"
  sfx "secretscan-scoped: a finding FAILS the default run (rc 1)" 1 "$DVRC"
  want "secretscan-scoped: the failing row is core-secretscan" "^  FAIL  core-secretscan "
  mkchk secret-scan-wired 'exit 2'; commit_fx; rn "$d"
  sfx "secretscan-scoped: gitleaks absent (checker rc 2) BLOCKS the default run (rc 1)" 1 "$DVRC"
  want "secretscan-scoped: the row is UNVERIFIED, not FAIL and not OK" "^  UNVERIFIED  core-secretscan "
  wantnot "secretscan-scoped: and never an OK row" "^  OK    core-secretscan "
  sfx "secretscan-scoped: the verdict is UNVERIFIED naming the cause" "PARITY-CORE: UNVERIFIED (secret-scan did not run: gitleaks absent or the scan could not run (UNVERIFIED; install gitleaks, CI runs the pinned scan))" "$(lastline)"
  rm -f "$d/conformance/secret-scan-wired.sh"; commit_fx; rn "$d"
  sfx "secretscan-scoped: an ABSENT checker BLOCKS too (rc 1), never a skip note" 1 "$DVRC"
  want "secretscan-scoped: the absent-checker row is UNVERIFIED" "^  UNVERIFIED  core-secretscan .*not a regular file"
}

# SWAS-236: the default run lints the touched files that are ALSO on the sast-parse list through the real
# shell-parse-lint.sh (CI's SAST-parse net, caught before the push). The fixture carries the REAL lint at
# <fixture>/conformance/ (it derives its ROOT from its own directory) and its own list. The keywords are
# assembled from pieces so this file never carries a one-line case of its own.
selftest_parselint_scoped() {
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/shell-parse-lint.sh" ]; then
    echo "SKIP: parselint-scoped: conformance/shell-parse-lint.sh is not in this tree — legs NOT exercised"; return 0
  fi
  one_step; cp "$KROOT/conformance/shell-parse-lint.sh" "$d/conformance/"; mkdir -p "$d/scripts"
  _kc=ca; _ks=se; _ke=es; _kx=ac
  _one() { printf '#!/bin/sh\n%s%s "$1" in a) echo a ;; *) echo b ;; %s%s\n' "$_kc" "$_ks" "$_ke" "$_kx" > "$d/$1"; }
  printf '%s\n' "scripts/planted.sh" > "$d/conformance/sast-parse-files.txt"; commit_fx
  _one scripts/planted.sh; rn "$d"
  sfx "parselint-scoped: a LISTED touched file with a one-line case FAILS the default run (rc 1)" 1 "$DVRC"
  want "parselint-scoped: the failing row is core-parselint" "^  FAIL  core-parselint "
  want "parselint-scoped: the lint names the file:line" "scripts/planted\.sh:2: a one-line case statement"
  want "parselint-scoped: and the hint is printed" "see the finding text for the fix"
  printf '#!/bin/sh\n%s%s "$1" in\n  a) echo a ;;\n  *) echo b ;;\n%s%s\n' "$_kc" "$_ks" "$_ke" "$_kx" > "$d/scripts/planted.sh"; rn "$d"
  sfx "parselint-scoped: the same file split across lines passes (rc 0)" 0 "$DVRC"
  want "parselint-scoped: the row is OK" "^  OK    core-parselint "
  rm -f "$d/scripts/planted.sh"; _one scripts/unlisted.sh; rn "$d"
  sfx "parselint-scoped: a one-line case in an UNLISTED file does not fail (rc 0)" 0 "$DVRC"
  want "parselint-scoped: scope: the skip note names why" "^# skipped: SAST-parse lint — the listing names no conformance/sast-parse-files\.txt file"
  wantnot "parselint-scoped: scope: and no core-parselint row" "core-parselint"
  rm -f "$d/scripts/unlisted.sh"; : > "$d/notes.txt"; rn "$d"
  want "parselint-scoped: nothing touched: the skip note" "^# skipped: SAST-parse lint"
  wantnot "parselint-scoped: nothing touched: no core-parselint row" "core-parselint"
  rm -f "$d/notes.txt"
  # fail-open guard: a CRLF entry, a trailing-blank entry and an indented '#' line must each still lint the file
  printf 'scripts/planted.sh\r\n   # an indented comment\n\n' > "$d/conformance/sast-parse-files.txt"; commit_fx
  _one scripts/planted.sh; rn "$d"
  want "parselint-scoped: a CRLF list entry still FAILS the file" "^  FAIL  core-parselint "
  wantnot "parselint-scoped: and never skips as N/A" "skipped: SAST-parse lint"
  printf 'scripts/planted.sh  \t\n\n' > "$d/conformance/sast-parse-files.txt"; rn "$d"
  want "parselint-scoped: a trailing-blank list entry still FAILS the file" "^  FAIL  core-parselint "
  wantnot "parselint-scoped: and never skips as N/A (blanks)" "skipped: SAST-parse lint"
  printf './scripts/planted.sh\n' > "$d/conformance/sast-parse-files.txt"; rn "$d"
  want "parselint-scoped: a ./-prefixed list entry still FAILS the file" "^  FAIL  core-parselint "
  printf '  \tscripts/planted.sh\n' > "$d/conformance/sast-parse-files.txt"; rn "$d"
  want "parselint-scoped: a leading-blank list entry still FAILS the file" "^  FAIL  core-parselint "
}

# --- PREPUSH-CORE-DEFAULT: the --warranted tree-key cache -------------------------------------------
# cfx — a fixture whose core-live check `alpha` appends a line to $_m/count (OUTSIDE the repo, so the probe
# itself never dirties the tree) and a private HOME $_h. cr — a --warranted run with the cache ON
# (PREPUSH_NO_CACHE=${CRNC:-0}) against that HOME. nruns — how many times the check actually ran.
cfx() {
  one_step; _m=$(mktemp -d "${TMPDIR:-/tmp}/fx-mk-XXXXXX"); _h=$(mktemp -d "${TMPDIR:-/tmp}/fx-home-XXXXXX")
  mkchk alpha "echo ran >> $_m/count; ${1:-exit 0}"; commit_fx
}
cr() { DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=${CRNC:-0} sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
nruns() { if [ -f "$_m/count" ]; then wc -l < "$_m/count" | tr -d ' '; else echo 0; fi; }

# (a) a recorded pass SKIPs on the same tree. RED without the cache: the second run executes (count 2).
selftest_cache_skip_same_tree() {
  cfx; cr; sfx "cache/same-tree: first run rc 0" 0 "$DVRC"
  sfx "cache/same-tree: the first run executed the check" 1 "$(nruns)"
  want "cache/same-tree: it is reported OK, not skipped" "^  OK    core-live *alpha "
  want "cache/same-tree: the cache announces itself" "^# cache: on — state "
  cr; sfx "cache/same-tree: second run rc 0" 0 "$DVRC"
  sfx "cache/same-tree: the second run did NOT execute the check" 1 "$(nruns)"
  want "cache/same-tree: it is a SKIP naming the head it passed at" "^  SKIP  core-live *alpha .*passed at [0-9a-f][0-9a-f]* on this tree"
  wantnot "cache/same-tree: and no OK line for it" "^  OK    core-live "
  sfx "cache/same-tree: an all-SKIP run's verdict is OK and states the cache" "PARITY-CORE: OK (1 arm(s) from cache, not executed this run)" "$(lastline)"
  wantnot "cache/same-tree: a core-live SKIP line carries no bookkeeping caveat" "^  SKIP  core-live .*bookkeeping paths not compared"
}

# (b) a code change re-runs, then SKIPs again. RED if the key ignored code (count stays 1) or never
# re-recorded (the third run would re-execute: count 3).
selftest_cache_code_change() {
  cfx; cr; cr; sfx "cache/code: precondition — one execution across two runs" 1 "$(nruns)"
  printf '# edit\n' >> "$d/conformance/beta.sh"; commit_fx
  cr; sfx "cache/code: a commit touching a non-bookkeeping file re-runs the check" 2 "$(nruns)"
  want "cache/code: reported OK again" "^  OK    core-live *alpha "
  cr; sfx "cache/code: and the new tree SKIPs on the next run" 2 "$(nruns)"
}

# (c) TWO KEYS. A bookkeeping-only commit RE-RUNS a core-live arm (several core-live checks grade those
# paths) but still SKIPs a heavy arm, whose SKIP line says the bookkeeping paths were not compared. RED if
# core-live were keyed minus bookkeeping (the check would SKIP: count stays 1), or if the heavy arm were keyed
# on the full tree (it would re-run: hcount 4, no caveat text).
selftest_cache_bookkeeping() {
  cfx; cr; sfx "cache/bookkeeping: precondition — ran once" 1 "$(nruns)"
  mkdir -p "$d/docs/reviews" "$d/docs/plans" "$d/docs/architecture"
  printf 'b\n' > "$d/BACKLOG.md"; printf 'c\n' > "$d/CHANGELOG.md"
  printf 'r\n' > "$d/docs/reviews/x.md"; printf 'p\n' > "$d/docs/plans/x.md"; printf 'a\n' > "$d/docs/architecture/x.md"
  commit_fx
  cr; sfx "cache/bookkeeping: a bookkeeping-only COMMIT re-runs the core-live arm" 2 "$(nruns)"
  want "cache/bookkeeping: reported OK, not SKIP" "^  OK    core-live *alpha "
  wantnot "cache/bookkeeping: and no core-live SKIP" "^  SKIP  core-live "
  printf 'more\n' >> "$d/docs/plans/x.md"
  cr; sfx "cache/bookkeeping: uncommitted bookkeeping dirt now BYPASSES the cache (runs again)" 3 "$(nruns)"
  want "cache/bookkeeping: with the dirty-tree note" "^# cache: off — uncommitted or untracked changes"
}
# (c2) the heavy half, with claims-registry and green-on-clone STUBBED as the other --warranted legs do (a
# ps stub for the concurrency guard; the memory floor still needs >=6144 MB free on the host). The listing
# (vs _b0) warrants claims + green-on-clone; hcount counts their executions.
selftest_cache_heavy_bookkeeping() {
  cfx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry "echo c >> $_m/hcount"; mkchk green-on-clone "echo g >> $_m/hcount"
  : > "$d/conformance/claims.tsv"; commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX"); printf '#!/bin/sh\necho "1 0 init"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  _hr() { DVOUT=$( cd "$d" && PATH="$_pd:$PATH" HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base "$_b0" --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
  _hn() { if [ -f "$_m/hcount" ]; then wc -l < "$_m/hcount" | tr -d ' '; else echo 0; fi; }
  _hr; sfx "cache/heavy: first run rc 0" 0 "$DVRC"
  sfx "cache/heavy: both stubbed heavy arms executed" 2 "$(_hn)"
  # (CHANGELOG.md, not BACKLOG.md: a BACKLOG.md in the listing would trigger the board-gate arm, off topic here.)
  printf 'r\n' > "$d/CHANGELOG.md"; mkdir -p "$d/docs/reviews"; printf 'r\n' > "$d/docs/reviews/y.md"; commit_fx
  _hr; sfx "cache/heavy: second run rc 0" 0 "$DVRC"
  sfx "cache/heavy: a bookkeeping-only commit does NOT re-run the heavy arms" 2 "$(_hn)"
  want "cache/heavy: claims SKIPs, saying the bookkeeping paths were not compared" "^  SKIP  heavy  *claims-registry .*passed at [0-9a-f][0-9a-f]* on this tree (producer [^)]*) (bookkeeping paths not compared; CI grades them)$"
  want "cache/heavy: green-on-clone SKIPs the same way" "^  SKIP  heavy  *green-on-clone .*(bookkeeping paths not compared; CI grades them)$"
  sfx "cache/heavy: the core-live arm (full key) DID re-run" 2 "$(nruns)"
  sfx "cache/heavy: the verdict counts the two cached arms" "PARITY-CORE: OK (2 arm(s) from cache, not executed this run)" "$(lastline)"
  printf 'x\n' >> "$d/conformance/beta.sh"; commit_fx
  _hr; sfx "cache/heavy: a code change re-runs the heavy arms" 4 "$(_hn)"
  # PL-BOOK (SWAS-1031): a fragment-only commit is bookkeeping too, so it does NOT re-run the heavy arms.
  mkdir -p "$d/changelog.d"; printf '### Added\n- a fragment\n' > "$d/changelog.d/SWAS-1031.md"; commit_fx
  _hr; sfx "cache/heavy: PL-BOOK a changelog.d fragment-only commit does NOT re-run the heavy arms" 4 "$(_hn)"
  want "cache/heavy: PL-BOOK claims SKIPs, saying the bookkeeping paths were not compared" "^  SKIP  heavy  *claims-registry .*(bookkeeping paths not compared; CI grades them)$"
  # M-PL (MUT-1031A-PL): with the changelog.d/ prefix dropped from the bookkeeping key, the same fragment-only commit re-runs the heavy arms (hcount moves off 4: the cell is RED).
  trmut plbook -e '/# MUT-1031A-PL$/s/ || index(p, "changelog.d\/") == 1//'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && PATH="$_pd:$PATH" HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base "$_b0" --warranted 2>&1 ) || :
    sfx "cache/heavy: M-PL mutant: with the changelog.d/ prefix dropped the fragment-only commit re-runs the heavy arms (the PL-BOOK cell is RED)" moved "$([ "$(_hn)" = 4 ] && echo same || echo moved)"; }
  rm -rf "$_pd"
}

# (d) any uncommitted or untracked change bypasses the cache with one note. RED without the dirty test: the
# key (HEAD only) matches, the run SKIPs and never sees the stray file (count 1).
selftest_cache_dirty_bypass() {
  cfx; cr; sfx "cache/dirty: precondition — ran once" 1 "$(nruns)"
  printf 'x\n' > "$d/stray.txt"
  cr; sfx "cache/dirty: a dirty tree re-runs the check" 2 "$(nruns)"
  want "cache/dirty: with one note naming why" "^# cache: off — uncommitted or untracked changes"
  wantnot "cache/dirty: and nothing is skipped" "^  SKIP  "
  rm -f "$d/stray.txt"; mkdir -p "$d/newdir"; printf 'y\n' > "$d/newdir/f"
  cr; sfx "cache/dirty: a file inside a new untracked directory also bypasses" 3 "$(nruns)"
}

# (d2) a tool-absent SKIP-pass is rc 0 but proved nothing: never recorded. RED if recorded (count stays 1).
selftest_cache_skip_output_never() {
  cfx 'echo "SKIP: sometool not installed"'; cr; sfx "cache/skip-output: rc 0" 0 "$DVRC"
  cr; sfx "cache/skip-output: a check that printed SKIP runs again (it was not recorded)" 2 "$(nruns)"
  wantnot "cache/skip-output: never a cache SKIP line" "^  SKIP  "
}

# (e) a FAIL is never recorded. RED if a failing arm were recorded: the second run SKIPs (count 1).
selftest_cache_fail_never() {
  cfx 'exit 1'; cr; sfx "cache/fail: a failing check is FAIL, rc 1" 1 "$DVRC"
  cr; sfx "cache/fail: the next run runs it AGAIN (the fail was not recorded)" 2 "$(nruns)"
  wantnot "cache/fail: never a SKIP" "^  SKIP  "
  _rc1=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  sfx "cache/fail: no passed file was written for a failing arm" no "$([ -e "$_h/.local/state/sparkwright/prepush/$_rc1/passed" ] && echo yes || echo no)"
}

# (f) an unusable state dir -> run every arm with a note; a valid one still works. RED if the lane trusted a
# file / world-writable dir (the second run would SKIP: count stays) or died on mkdir failure (rc != 0).
selftest_cache_unusable_dir() {
  cfx; mkdir -p "$_h/.local/state/sparkwright"; : > "$_h/.local/state/sparkwright/prepush"
  cr; sfx "cache/unusable: a FILE where the state dir must go -> still rc 0" 0 "$DVRC"
  want "cache/unusable: the no-cache note" "^# cache: off — the state dir cannot be created"
  cr; sfx "cache/unusable: so every run executes the check" 2 "$(nruns)"
  rm -f "$_h/.local/state/sparkwright/prepush"
  _rc1=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  mkdir -p "$_h/.local/state/sparkwright/prepush/$_rc1"; chmod 777 "$_h/.local/state/sparkwright/prepush/$_rc1"
  cr; sfx "cache/unusable: a world-writable state dir is refused (the check ran)" 3 "$(nruns)"
  want "cache/unusable: the note names the permission rule" "^# cache: off — the state dir is not a plain directory, or is group/world-writable"
  chmod 700 "$_h/.local/state/sparkwright/prepush/$_rc1"
  cr; sfx "cache/unusable: the same dir at 0700 is accepted (runs and records)" 4 "$(nruns)"
  cr; sfx "cache/unusable: and then SKIPs" 4 "$(nruns)"
}

# (f2) a SYMLINKED state dir and a mode-000 state dir -> cache off with a note, the check runs. RED if the
# lane followed the symlink (it would write `passed` into the target and the second run would SKIP) or trusted
# an unreadable dir (it would die or silently skip).
selftest_cache_state_dir_modes() {
  cfx; _rc1=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  _sp=$_h/.local/state/sparkwright/prepush; mkdir -p "$_sp"
  _t=$(mktemp -d "${TMPDIR:-/tmp}/fx-tgt-XXXXXX"); ln -s "$_t" "$_sp/$_rc1"
  cr; sfx "cache/symlink: a symlinked state dir -> still rc 0" 0 "$DVRC"
  want "cache/symlink: the no-cache note" "^# cache: off — the state dir is not a plain directory"
  cr; sfx "cache/symlink: every run executes the check" 2 "$(nruns)"
  sfx "cache/symlink: nothing was written through the link" no "$([ -e "$_t/passed" ] && echo yes || echo no)"
  rm -f "$_sp/$_rc1"
  if [ "$(id -u)" = 0 ]; then
    echo "SKIP: cache/chmod000: running as root — mode 000 does not stop root, so the leg was NOT exercised"; return 0
  fi
  mkdir -p "$_sp/$_rc1"; chmod 000 "$_sp/$_rc1"
  cr; sfx "cache/chmod000: an unreadable state dir -> still rc 0" 0 "$DVRC"
  want "cache/chmod000: the no-cache note" "^# cache: off — the state dir is unreadable"
  sfx "cache/chmod000: and the check ran" 3 "$(nruns)"
  chmod 700 "$_sp/$_rc1"
}

# (g) PREPUSH_NO_CACHE=1 -> every arm runs, nothing is written. RED if the opt-out were ignored (count 1).
selftest_cache_opt_out() {
  cfx; CRNC=1; cr; cr; CRNC=0
  sfx "cache/opt-out: with PREPUSH_NO_CACHE=1 both runs execute the check" 2 "$(nruns)"
  want "cache/opt-out: with one note" "^# cache: off — PREPUSH_NO_CACHE=1"
  # (the heavy-arm lock and the run log (SWAS-568, no switch) legitimately create $HOME/.cache/sparkwright/ (SWAS-903); the cache's own `passed` file, under ~/.local/state, must be absent)
  sfx "cache/opt-out: and no cache state was written under HOME" no "$(ls "$_h"/.local/state/sparkwright/prepush/*/passed >/dev/null 2>&1 && echo yes || echo no)"
  _rc1=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  sfx "cache/opt-out: the root dir holds exactly the run log (no passed, no times.tsv)" "runs.log" "$(ls -A "$_h/.cache/sparkwright/prepush/$_rc1" | tr '\n' ' ' | sed 's/ $//')"
}

# --- PREPUSH-BATTERY-CHANGE-SCOPED (T1: the derivation + skip lines) -------------------------
selftest_warranted_nonvac_registered() {
  one_step; mkchk alpha 'exit 0'
  printf 'check control alpha-check   sh conformance/alpha.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  printf 'exit 1\n' >> "$d/conformance/alpha.sh"; commit_fx
  rn "$d" --base "$_b0"
  want "warranted: a REGISTERED edited check enters the warranted set (anchor)" "warranted: non-vacuity alpha\.sh$"
}

selftest_warranted_nonvac_unregistered() {
  one_step; mkchk foo 'exit 0'; commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  printf 'exit 1\n' >> "$d/conformance/foo.sh"; commit_fx
  rn "$d" --base "$_b0"
  wantnot "warranted: an UNREGISTERED edited check never enters the warranted set" "warranted: non-vacuity foo"
  want "warranted: it is skipped, naming the exit-2 the flag would hit" "skipped: non-vacuity foo — not a verify\.sh check row (non-vacuity --only would exit 2)"

  # a sibling REGISTERED row exists (foo-bar); a DOTTED basename must never false-match it via a
  # loose regex (R-C11 cond.1/2: fixed-string field comparison, never an ERE where "." is a wildcard).
  one_step; mkchk foo-bar 'exit 0'
  printf 'check control foo-bar-check   sh conformance/foo-bar.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b1=$( cd "$d" && git rev-parse HEAD )
  printf '#!/bin/sh\nexit 0\n' > "$d/conformance/foo.bar.sh"
  commit_fx
  rn "$d" --base "$_b1"
  wantnot "warranted: exact matching — a dotted basename never false-matches a dashed sibling row (R-C11 cond.2)" "warranted: non-vacuity foo\.bar\.sh$"
  want "warranted: it is skipped as unregistered, not falsely warranted" "skipped: non-vacuity foo\.bar — not a verify\.sh check row"
}

selftest_warranted_charset() {
  one_step
  # register a check row for the SAME basename the charset would reject, so the "not warranted"
  # assertion proves the charset test runs BEFORE the row test (never reaching it at all).
  printf 'check control rf-check   sh conformance/-rf.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  printf '#!/bin/sh\nexit 0\n' > "$d/conformance/-rf.sh"; commit_fx
  rn "$d" --base "$_b0"
  wantnot "warranted: a basename outside the closed charset never enters the warranted set (R-C11 cond.1)" "warranted: non-vacuity -rf"
  want "warranted: it is skipped, naming the closed charset (never forwarded)" "skipped: non-vacuity -rf — basename outside the closed charset"
  wantnot "warranted: the charset rejection never falls through to the row test, even when a row exists for it" "skipped: non-vacuity -rf — not a verify\.sh check row"
}

selftest_warranted_nonvac_nowordsplit_noglob() {
  one_step; mkchk agent-autonomy 'exit 0'
  printf 'check control agent-autonomy-check   sh conformance/agent-autonomy.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  # an edited basename with an embedded SPACE must stay ONE listing entry (never word-split into a
  # registered sibling name), and a LITERAL glob token must never pathname-expand against the repo
  # root (R-C11 cond.1: fixed contract "line-wise, never $(...) word-split/globbed").
  printf '#!/bin/sh\nexit 0\n' > "$d/conformance/zz agent-autonomy.sh"
  printf '#!/bin/sh\nexit 0\n' > "$d/conformance/*.sh"
  commit_fx
  rn "$d" --base "$_b0"
  wantnot "warranted: a space-bearing basename is never word-split into a registered sibling" "warranted: non-vacuity agent-autonomy\.sh$"
  sfx "warranted: exactly two non-vacuity lines total, one per literal listing entry (no split, no expansion)" \
    "2" "$(printf '%s\n' "$DVOUT" | grep -c 'non-vacuity' || :)"
}

selftest_warranted_goc_scripts() {
  one_step; commit_fx; mkdir -p "$d/scripts"; printf 'x\n' > "$d/scripts/x.sh"
  rn "$d"
  want "warranted: a scripts/-only listing warrants green-on-clone" "warranted: green-on-clone$"
}

selftest_warranted_goc_export_ignored() {
  one_step; commit_fx; need_cls goc-export-ignored || return 0
  printf 'extra.txt export-ignore\n' > "$d/.gitattributes"; commit_fx
  : > "$d/extra.txt"
  rn "$d"
  want "warranted: docs-only is false (extra.txt is not .md)" "^# docs-only: false$"
  wantnot "warranted: green-on-clone is NOT warranted for an export-ignored-only, non-conformance/scripts delta" "warranted: green-on-clone$"
  want "warranted: it is skipped, naming export-ignored-only" "skipped: green-on-clone — the listing touches neither conformance/ nor scripts/, and is export-ignored-only"
}

selftest_warranted_claims() {
  one_step; commit_fx
  : > "$d/conformance/claims.tsv"
  rn "$d"
  want "warranted: an edited claims.tsv warrants claims" "warranted: claims$"

  one_step
  printf 'id\tclaim\tverifier\tproof\nx\ty\tsh conformance/beta.sh\ttree\n' > "$d/conformance/claims.tsv"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  printf 'exit 1\n' >> "$d/conformance/beta.sh"; commit_fx
  rn "$d" --base "$_b0"
  want "warranted: an edited verifier named in claims.tsv's field 3 warrants claims (read for matching only)" "warranted: claims$"
}

selftest_warranted_docs_only() {
  one_step; need_cls warranted-docs-only || return 0
  commit_fx
  : > "$d/notes.md"
  rn "$d"
  want "warranted: a docs-only listing warrants nothing" "none warranted by this listing$"
  want "warranted: claims is skipped, docs-only, with an expected time" "skipped: claims — docs-only delta (expected"
  want "warranted: green-on-clone is skipped, docs-only, with an expected time" "skipped: green-on-clone — docs-only delta (expected"
}

selftest_warranted_exports_never() {
  one_step; commit_fx; need_cls warranted-exports-never || return 0
  : > "$d/random-code.txt"
  rn "$d"
  want "warranted: --exports is still recommended by name when its trigger fires" "^#   --exports — the delta is not export-ignored-only (a dev clone's guard refuses this flag; the arm runs conformance/adopter-export-claims\.sh)$"
  wantnot "warranted: but exports never enters the warranted set (R-C11 condition 6)" "^#   warranted: exports$"
}

# R2(iii): a listing that warrants NO arm — a non-doc, export-ignored-only path (not the docs-only
# case above) — must run ZERO heavy invocations under --warranted.
selftest_warranted_export_ignored_runs_nothing() {
  one_step; commit_fx; need_cls warranted-export-ignored-runs-nothing || return 0
  printf 'extra.txt export-ignore\n' > "$d/.gitattributes"; commit_fx
  : > "$d/extra.txt"
  # PREPUSH_MEM_FLOOR_MB is RAISE-ONLY (see FLOOR's raise_only above): setting it to 1 here was a
  # no-op that misleadingly implied the floor could be lowered for the test — this leg still depends
  # on >=6144 MB free on the host, same as the ceiling leg below.
  DVOUT=$( cd "$d" && sh "$LANE" --base HEAD --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  want "warranted/export-ignored: nothing warranted by this listing" "none warranted by this listing$"
  sfx "warranted/export-ignored: zero heavy invocations under --warranted" \
    "0" "$(printf '%s\n' "$DVOUT" | grep -cE '^#   sh conformance/(claims-registry|non-vacuity|green-on-clone)\.sh' || :)"
  sfx "warranted/export-ignored: rc 0" 0 "$DVRC"
}

# --- PREPUSH-BATTERY-CHANGE-SCOPED (T2: --warranted + the concurrency guard) -------------------

# Step 0 (ii): the claims-loop match must reach awk through the ENVIRONMENT, never `-v` (which
# backslash-DECODES its value) — a committed `conformance/agent\055autonomy.sh` must never
# false-match the registered verifier `conformance/agent-autonomy.sh`. Anchor first (the real,
# edited verifier DOES warrant claims), then four never-match siblings.
selftest_warranted_claims_exact_match() {
  one_step; mkchk agent-autonomy 'exit 0'
  printf 'id\tclaim\tverifier\tproof\nx\ty\tsh conformance/agent-autonomy.sh\ttree\n' > "$d/conformance/claims.tsv"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  printf 'exit 1\n' >> "$d/conformance/agent-autonomy.sh"
  commit_fx
  rn "$d" --base "$_b0"
  want "warranted/claims-exact: the real verifier, edited, warrants claims (anchor)" "warranted: claims$"

  for _sib in agent-autonomy-x.sh agent.autonomy.sh 'x|.*.sh' 'agent\055autonomy.sh'; do
    one_step; mkchk agent-autonomy 'exit 0'
    printf 'id\tclaim\tverifier\tproof\nx\ty\tsh conformance/agent-autonomy.sh\ttree\n' > "$d/conformance/claims.tsv"
    commit_fx; _b1=$( cd "$d" && git rev-parse HEAD )
    : > "$d/conformance/$_sib"
    commit_fx
    rn "$d" --base "$_b1"
    wantnot "warranted/claims-exact: conformance/$_sib never false-matches the registered verifier (R-C11 cond.2)" "warranted: claims$"
  done
}

selftest_warranted_conflict() {
  one_step; commit_fx
  rn "$d" --warranted --green-on-clone
  sfx "warranted/conflict: --warranted then a heavy flag is rc 2" 2 "$DVRC"
  rn "$d" --green-on-clone --warranted
  sfx "warranted/conflict: a heavy flag then --warranted is rc 2 (reverse order)" 2 "$DVRC"
  rn "$d" --warranted --exports
  sfx "warranted/conflict: --warranted + --exports is rc 2" 2 "$DVRC"
  rn "$d" --warranted --slow
  sfx "warranted/conflict: --warranted + --slow is rc 2" 2 "$DVRC"
  rn "$d" --warranted --non-vacuity alpha
  sfx "warranted/conflict: --warranted + --non-vacuity is rc 2" 2 "$DVRC"
}

selftest_warranted_operand() {
  one_step; commit_fx
  rn "$d" --warranted foo
  sfx "warranted/operand: --warranted takes no operand; a trailing token is rc 2" 2 "$DVRC"
  want "warranted/operand: never forwarded" "never forwarded"
}

# c: a fixture listing warranting two arms (claims + non-vacuity beta), both stubbed — both run,
# in the fixed order, through exec_check only.
selftest_warranted_serial() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'; mkchk non-vacuity 'exit 0'; mkchk green-on-clone 'exit 0'
  printf 'id\tclaim\tverifier\tproof\nx\ty\tsh conformance/nowhere.sh\ttree\n' > "$d/conformance/claims.tsv"
  printf 'exit 1\n' >> "$d/conformance/beta.sh"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  printf '#!/bin/sh\necho "1 0 init"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  # PREPUSH_MEM_FLOOR_MB is RAISE-ONLY: this leg still depends on >=6144 MB free on the host.
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  sfx "warranted/serial: rc 0 (both stubbed arms exit 0)" 0 "$DVRC"
  want "warranted/serial: claims runs, fixed empty argv" "^#   sh conformance/claims-registry\.sh$"
  want "warranted/serial: non-vacuity beta runs, exact argv" "^#   sh conformance/non-vacuity\.sh --only beta\.sh$"
  # R2(ii): assert the ENTIRE executed heavy argv sequence by EXACT EQUALITY (sfx), not a grep that
  # only samples two of the three warranted lines — a stray `exec_check heavy green-on-clone` added
  # AFTER the loop would append a fourth line here and this must red.
  sfx "warranted/serial: the exact executed heavy argv sequence, fixed order, no extra arm" \
    "$(printf '#   sh conformance/claims-registry.sh\n#   sh conformance/non-vacuity.sh --only beta.sh\n#   sh conformance/green-on-clone.sh')" \
    "$(printf '%s\n' "$DVOUT" | grep -E '^#   sh conformance/(claims-registry|non-vacuity|green-on-clone)\.sh')"
}

# d: a red stubbed arm -> verdict FAIL, and the next arm still runs.
selftest_warranted_fail_continues() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 1'; mkchk green-on-clone 'exit 0'
  printf 'exit 1\n' >> "$d/conformance/beta.sh"
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  printf '#!/bin/sh\necho "1 0 init"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  sfx "warranted/fail: rc 1" 1 "$DVRC"
  want "warranted/fail: the verdict line reads FAIL" "^PARITY-CORE: FAIL$"
  want "warranted/fail: the next arm still ran after a red arm" "^#   sh conformance/green-on-clone\.sh$"
}

# e: the guard HIT — a foreign process (not a descendant of the lane) whose command line contains
# `green-on-clone.sh` refuses that arm, UNVERIFIED, naming only the pid and the lane's own literal.
selftest_warranted_busy_hit() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  # S3: the shim row's command column carries a CANARY that is not one of the closed-list literals
  # ("RAWCMD-9f3e1"), so `wantnot "sleep 20"` (which nothing in this fixture ever prints, mutant or
  # not) is replaced by a real proof that the REFUSED note never echoes the raw command line.
  printf '#!/bin/sh\necho "4242424 1 sh conformance/green-on-clone.sh --x RAWCMD-9f3e1"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  # PREPUSH_MEM_FLOOR_MB is RAISE-ONLY: this leg still depends on >=6144 MB free on the host.
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  want "warranted/busy: the arm is REFUSED, naming the pid and the lane's own literal" \
    '^# REFUSED: another heavy arm is running (pid [0-9][0-9]*, green-on-clone\.sh)'
  wantnot "warranted/busy: never the raw command line" "RAWCMD-9f3e1"
  sfx "warranted/busy: verdict is UNVERIFIED" \
    "PARITY-CORE: UNVERIFIED (another heavy arm is running)" "$(printf '%s\n' "$DVOUT" | tail -1)"
  sfx "warranted/busy: rc 1" 1 "$DVRC"
}

# f: the negative of (e) — a run with NO foreign heavy-shaped process proceeds: each real stub arm's
# OWN invocation matches one of the five closed-list names (non-vacuity.sh in particular), and by
# construction (serial, waited) that never causes a later arm to see it as still "busy".
selftest_warranted_busy_own_descendant() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'; mkchk non-vacuity 'exit 0'; mkchk green-on-clone 'exit 0'
  printf 'exit 1\n' >> "$d/conformance/beta.sh"
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  printf '#!/bin/sh\necho "5555555 $PPID sh conformance/non-vacuity.sh"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  # PREPUSH_MEM_FLOOR_MB is RAISE-ONLY: this leg still depends on >=6144 MB free on the host.
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  wantnot "warranted/busy-own: no arm's own invocation is ever mistaken for a foreign busy process" "^# REFUSED: another heavy arm is running"
  want "warranted/busy-own: claims ran"       "^#   sh conformance/claims-registry\.sh$"
  want "warranted/busy-own: non-vacuity ran"  "^#   sh conformance/non-vacuity\.sh --only beta\.sh$"
  want "warranted/busy-own: green-on-clone ran" "^#   sh conformance/green-on-clone\.sh$"
  sfx "warranted/busy-own: rc 0 (all three stubbed arms exit 0, none refused)" 0 "$DVRC"
}

# f2: an ANCESTOR of the lane matching the closed list is busy — over-deny BY DESIGN (an enclosing
# heavy arm, e.g. CI's `check control` row running this very selftest under `verify.sh --require`,
# really does hold memory). The fixture row's ppid chain never reaches the lane's own pid, so the
# descendant-skip does not fire, and the arm is REFUSED exactly as a foreign, unrelated process is.
selftest_warranted_busy_ancestor() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  printf '#!/bin/sh\necho "4242425 1 sh conformance/verify.sh --require"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  # PREPUSH_MEM_FLOOR_MB is RAISE-ONLY: this leg still depends on >=6144 MB free on the host.
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  want "warranted/busy-ancestor: an ancestor matching the list is REFUSED (over-deny by design)" \
    '^# REFUSED: another heavy arm is running (pid 4242425, verify\.sh --require)'
  sfx "warranted/busy-ancestor: rc 1" 1 "$DVRC"
}

# f3: a non-numeric pid field is ignored, never refused — pins the `^[0-9]+$` validation.
selftest_warranted_busy_numeric_ignored() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'; mkchk green-on-clone 'exit 0'
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  printf '#!/bin/sh\necho "abc 1 sh conformance/green-on-clone.sh"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  wantnot "warranted/busy-numeric: a non-numeric pid row is never refused" "^# REFUSED: another heavy arm is running"
  want "warranted/busy-numeric: claims ran" "^#   sh conformance/claims-registry\.sh$"
  sfx "warranted/busy-numeric: rc 0" 0 "$DVRC"
}

# g: a `ps` failure over-denies — the arm is refused, UNVERIFIED.
selftest_warranted_busy_ps_fail() {
  one_step; commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkdir -p "$d/scripts"; printf 'x\n' > "$d/scripts/x.sh"; commit_fx
  _pf=$(mktemp -d "${TMPDIR:-/tmp}/fx-psfail-XXXXXX")
  printf '#!/bin/sh\nexit 1\n' > "$_pf/ps"; chmod +x "$_pf/ps"
  DVOUT=$( cd "$d" && PATH="$_pf:$PATH" sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pf"
  want "warranted/ps-fail: a ps failure refuses the arm, UNVERIFIED (over-deny)" \
    '^# UNVERIFIED: cannot enumerate processes (ps) — the .* arm is refused$'
  sfx "warranted/ps-fail: verdict is UNVERIFIED" \
    "PARITY-CORE: UNVERIFIED (cannot enumerate processes for the concurrency guard)" "$(printf '%s\n' "$DVOUT" | tail -1)"
}

# R2(i), SECURITY R-C11 (b): a `--warranted` leg with the memory floor set impossibly high must
# refuse EVERY arm — deleting the three `heavy_allowed warranted-*` calls (one per arm) must red
# this, since without them every stubbed arm would run despite the floor.
selftest_warranted_floor_refuses_all() {
  one_step; mkchk beta 'exit 0'
  printf 'check control beta-check   sh conformance/beta.sh\n' >> "$d/conformance/verify.sh"
  commit_fx; _b0=$( cd "$d" && git rev-parse HEAD )
  mkchk claims-registry 'exit 0'; mkchk non-vacuity 'exit 0'; mkchk green-on-clone 'exit 0'
  printf 'exit 1\n' >> "$d/conformance/beta.sh"
  : > "$d/conformance/claims.tsv"
  commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX")
  # same heavy-free `ps` shim as the serial leg: if a mutant drops the floor check, this leg must
  # not fall through to a busy check that reads the HOST's real process list.
  printf '#!/bin/sh\necho "1 0 init"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" PREPUSH_MEM_FLOOR_MB=99999999 sh "$LANE" --base "$_b0" --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  sfx "warranted/floor: zero heavy invocations when the floor refuses every arm" \
    "0" "$(printf '%s\n' "$DVOUT" | grep -cE '^#   sh conformance/(claims-registry|non-vacuity|green-on-clone)\.sh' || :)"
  sfx "warranted/floor: verdict is UNVERIFIED (free memory below the floor)" \
    "PARITY-CORE: UNVERIFIED (free memory below the floor)" "$(printf '%s\n' "$DVOUT" | tail -1)"
  sfx "warranted/floor: rc 1" 1 "$DVRC"
}

# h: no flag -> nothing heavy runs; hooks/pre-push carries no --warranted; the router forwards it as
# a fixed token (rc 2 beside a heavy flag, exactly as calling the lane directly).
selftest_warranted_router_dial() {
  one_step; commit_fx; mkdir -p "$d/scripts"; printf 'x\n' > "$d/scripts/x.sh"
  mkchk green-on-clone 'exit 0'
  commit_fx
  rn "$d" --verbose
  wantnot "warranted/router: with no flag, nothing heavy runs" "^#   sh conformance/green-on-clone\.sh$"
  if [ -n "$KROOT" ] && [ -f "$KROOT/hooks/pre-push" ]; then
    if grep -q -- '--warranted' "$KROOT/hooks/pre-push"
    then echo "FAIL: warranted/router: hooks/pre-push contains --warranted"; SF=1
    else echo "PASS: warranted/router: hooks/pre-push contains no --warranted"
    fi
  else
    echo "N/A: warranted/router: hooks/pre-push not present in this checkout"
  fi
  if [ -n "$KROOT" ] && [ -f "$KROOT/scripts/sparkwright" ]; then
    _rrout=$( cd "$KROOT" && sh scripts/sparkwright prepush --warranted --green-on-clone 2>&1 ) && _rrc=0 || _rrc=$?
    sfx "warranted/router: through the router, --warranted + a heavy flag is rc 2" 2 "$_rrc"
    if printf '%s\n' "$_rrout" | grep -q 'already: --warranted'
    then echo "PASS: warranted/router: the rc-2 text names already: --warranted"
    else echo "FAIL: warranted/router: the rc-2 text does not name already: --warranted"; SF=1
    fi
  else
    echo "N/A: warranted/router: scripts/sparkwright not present in this checkout"
  fi
}

# PREPUSH-BOARD-GATES-PARITY (design §4). The fixture's backlog-current.sh is a STUB standing in for the
# real gate (which needs the kit's own libs): it reds on a board carrying a dangling Disposition pointer
# (a SUBSTANCE failure the real gate still FAILs on; a missing `L1 retro` marker is now only a WARN there,
# so it no longer stands in for a red). The defect class of #718 is "a board defect the lane must catch". Every leg is a sandboxed fixture repo under the selftest's own TMPDIR; BACKLOG.md
# is written AFTER commit_fx so it is untracked and therefore IN the lane's listing.
bg_fixture() {   # bg_fixture <board-text> — a fixture whose registry has ONE live board row and one --selftest row
  one_step; commit_fx
  printf 'check control backlog-current  sh conformance/backlog-current.sh --selftest\ncheck control backlog-current-run  --adopter sh conformance/backlog-current.sh .\n' > "$d/conformance/verify.sh"
  mkchk backlog-current '[ "${1-}" = . ] || { echo "backlog-current FIXTURE: argv lost"; exit 1; }; ! grep -q "DANGLING-ROW" BACKLOG.md || { echo "backlog-current FIXTURE: a Done row carries a dangling Disposition pointer"; exit 1; }'
  printf '%s\n' "$1" > "$d/BACKLOG.md"
}
# LEG 1, the load-bearing negative: a failing board in the listing FAILS the lane, naming the gate.
selftest_board_gate_fails() {
  bg_fixture '| `X-1` | Done | Disposition: row `DANGLING-ROW` |'; rn "$d"
  sfx "board/fails: rc 1" 1 "$DVRC"
  want "board/fails: the row is in the core-board bucket and names the registry check" "^  FAIL  core-board *backlog-current-run "
  want "board/fails: the gate's own failure text is shown in the detail lines" "^        | backlog-current FIXTURE: a Done row carries a dangling Disposition pointer"
  sfx "board/fails: PARITY-CORE: FAIL" "PARITY-CORE: FAIL" "$(lastline)"
}
# LEG 2: the same fixture with a passing board is OK — and the --selftest row is NOT run.
selftest_board_gate_passes() {
  bg_fixture '| `X-1` | Done | **L1 retro.** kept |'; rn "$d"
  sfx "board/passes: rc 0" 0 "$DVRC"
  want "board/passes: the live board row is OK in core-board" "^  OK    core-board *backlog-current-run "
  sfx "board/passes: exactly one core-board row (the --selftest registry row is excluded)" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^  [A-Z]* *core-board ' || :)"
  sfx "board/passes: PARITY-CORE: OK (scope stated)" "PARITY-CORE: OK (own surface — 1 CI-derived core-live check(s) not run; --warranted and CI run them)" "$(lastline)"
}
# LEG 3: no BACKLOG.md in the listing -> the skipped line, and no board gate runs (even a failing one).
selftest_board_gate_skipped() {
  bg_fixture '| `X-1` | Done | no marker here |'; rm -f "$d/BACKLOG.md"; rn "$d"
  sfx "board/skipped: rc 0" 0 "$DVRC"
  want "board/skipped: the skipped line names the reason" "^# skipped: board gates — BACKLOG.md not in the diff (expected ~"
  wantnot "board/skipped: no board gate ran" "core-board"
}
# LEG 4, non-vacuity of the derivation: BACKLOG.md in the listing but a registry with NO live board row is a FAIL, never a silent green.
selftest_board_gate_zero_rows() {
  one_step; commit_fx
  printf 'check control backlog-presence  sh conformance/backlog-presence.sh --selftest\ncheck control other  sh conformance/alpha.sh\n' > "$d/conformance/verify.sh"
  printf '| `X-1` | Done | x |\n' > "$d/BACKLOG.md"; rn "$d"
  sfx "board/zero-rows: rc 1" 1 "$DVRC"
  want "board/zero-rows: a FAIL row in core-board says nothing was derived" "^  FAIL  core-board .*no board gate derived"
  sfx "board/zero-rows: PARITY-CORE: FAIL" "PARITY-CORE: FAIL" "$(lastline)"
}
# LEG 5, the pin: on the REAL verify.sh the derivation names exactly these rows, in registry order. It moves if a board gate is added or removed, which is the prompt to look.
selftest_board_gate_derivation_pin() {
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/verify.sh" ]; then echo "N/A: board/pin: no conformance/verify.sh in this checkout"; return 0; fi
  ( cd "$KROOT" && board_derive )
  sfx "board/pin: the derived board rows on the real registry" "roadmap-current backlog-adapters board-parser-drift-run backlog-current-run" "$(cut -f1 "$WORK/board.rows" | tr '\n' ' ' | sed 's/ $//')"
  sfx "board/pin: no underived-registry-row on the real registry" 0 "$(grep -c 'underived-registry-row' "$WORK/board.rows" || :)"
  sfx "board/pin: backlog-current-run keeps its registry argv (.), --adopter stripped" "backlog-current	." "$(grep '^backlog-current-run	' "$WORK/board.rows" | cut -f2,3)"
}
# LEG A (security L-1): a board script registered OFF-SHAPE (not `sh conformance/…`) is never silently dropped — the detector FAILS.
selftest_board_gate_underived() {
  bg_fixture '| `X-1` | Done | **L1 retro.** kept |'
  printf 'check control board-y  bash conformance/board-y.sh\n' >> "$d/conformance/verify.sh"; mkchk board-y 'exit 0'; rn "$d"
  sfx "board/underived: rc 1" 1 "$DVRC"
  want "board/underived: the extra row names (underived-registry-row) and says why" "^  FAIL  core-board *(underived-registry-row) a board-gate registry row was not derived"
  sfx "board/underived: PARITY-CORE: FAIL" "PARITY-CORE: FAIL" "$(lastline)"
}
# LEG B (reviewer M-2): a row whose argv leaves the closed charset is REFUSED and its stub is never executed.
selftest_board_gate_refused() {
  bg_fixture '| `X-1` | Done | **L1 retro.** kept |'
  printf 'check control backlog-x sh conformance/backlog-x.sh $(touch pwned)\n' >> "$d/conformance/verify.sh"
  mkchk backlog-x 'touch pwned-marker'; rn "$d"
  sfx "board/refused: rc 1" 1 "$DVRC"
  want "board/refused: FAIL core-board naming REFUSED" "^  FAIL  core-board *backlog-x REFUSED"
  sfx "board/refused: the stub never ran" no "$([ -e "$d/pwned-marker" ] && echo yes || echo no)"
  sfx "board/refused: the substitution never ran" no "$([ -e "$d/pwned" ] && echo yes || echo no)"
}
# LEG C (security L-2): a derived script that is a SYMLINK is off the lane's regular-file roster: FAIL, never executed.
selftest_board_gate_symlink() {
  bg_fixture '| `X-1` | Done | **L1 retro.** kept |'
  mkchk real 'touch symlink-ran'; rm -f "$d/conformance/backlog-current.sh"; ln -s real.sh "$d/conformance/backlog-current.sh"; rn "$d"
  sfx "board/symlink: rc 1" 1 "$DVRC"
  want "board/symlink: FAIL names the roster rule" "^  FAIL  core-board *backlog-current-run .*not a regular file in conformance/"
  sfx "board/symlink: the target never ran" no "$([ -e "$d/symlink-ran" ] && echo yes || echo no)"
}
# LEG D (reviewer M-1): the BACKLOG.md trigger is a LITERAL whole-line match — `BACKLOGxmd` must not trigger the arm.
selftest_board_gate_literal() {
  bg_fixture '| `X-1` | Done | no marker here |'; rm -f "$d/BACKLOG.md"; printf 'x\n' > "$d/BACKLOGxmd"; rn "$d"
  sfx "board/literal: rc 0" 0 "$DVRC"
  want "board/literal: the skipped line" "^# skipped: board gates — BACKLOG.md not in the diff"
  wantnot "board/literal: no board gate ran" "core-board"
}
# LEG E (security fix round 2): the derivation and the detector agree that `--selftest=1` is a selftest
# token. A `--selftest=1` row must neither run nor mask an off-shape sibling in the detector count.
selftest_board_gate_selftest_prefix() {
  one_step; commit_fx
  printf 'check control board-a  sh conformance/board-a.sh --selftest=1\ncheck control board-b  bash conformance/board-b.sh\n' > "$d/conformance/verify.sh"
  mkchk board-a 'touch board-a-ran'; mkchk board-b 'exit 0'
  printf '| `X-1` | Done | x |\n' > "$d/BACKLOG.md"; rn "$d"
  sfx "board/selftest-prefix: rc 1" 1 "$DVRC"
  want "board/selftest-prefix: the off-shape sibling is caught as (underived-registry-row)" "^  FAIL  core-board *(underived-registry-row) a board-gate registry row was not derived"
  sfx "board/selftest-prefix: the --selftest=1 row's stub never ran" no "$([ -e "$d/board-a-ran" ] && echo yes || echo no)"
}

# --- SWAS-278b: the machine-wide heavy-arm lock (design 6.2) and the cache producer rule (6.3) ---------
# The lock cells drive hl_acquire / hl_need / hl_try in SUBSHELLS with a short budget and poll (plain shell variables, no env knob), a fixture
# holder that `exec sleep`s on the lock (SIGKILL on its pid drops it), and shadowed hl_owner / mem_free_mb functions; the e2e cells run the lane.
now_s() { date +%s; }
# hlfx — a fresh HOME for one lock leg: sets _lh (HOME), _ld (the state dir), _ll (the lock file).
hlfx() {
  _lh=$(mktemp -d "${TMPDIR:-/tmp}/fx-lk-XXXXXX"); _ld=$_lh/.cache/sparkwright; _ll=$_ld/heavy-arm.lock
  mkdir -p "$_ld"; chmod 700 "$_ld"
}
# hl_run <home> <budget> <poll> <unit> — hl_acquire in a subshell; prints its notes, then rc/state/UNV/seconds waited and the holder note's first line.
hl_run() {
  ( set +e; HOME=$1; HL_BUDGET=$2; HL_POLL=$3; HL_STATE=none; UNV=""
    _s0=$(now_s); _r=0; hl_acquire "$4" || _r=$?
    printf 'rc=%s state=%s unv=[%s] waited=%s\n' "$_r" "${HL_STATE-}" "$UNV" "$(( $(now_s) - _s0 ))"
    [ ! -f "$1/.cache/sparkwright/heavy-arm.holder" ] || printf 'note1=%s\n' "$(sed -n 1p "$1/.cache/sparkwright/heavy-arm.holder")" ) 2>&1
}
# hl_holder <home> <seconds> [note-pid] — a process that HOLDS the lock for <seconds>; sets HPID. exec sleep: the pid IS the holder.
hl_holder() {
  _hrdy=$1/ready; rm -f "$_hrdy"
  ( set +e; HOME=$1; HL_WHY=""; hl_open || exit 7; hl_try || exit 8
    printf '%s\n/fixture/tree\nfixture-unit\n2026-01-01T00:00:00Z\n' "${3:-4242}" > "$1/.cache/sparkwright/heavy-arm.holder"
    : > "$_hrdy"; exec sleep "$2" ) 2>/dev/null &
  HPID=$!; _i=0
  while [ ! -e "$_hrdy" ] && [ "$_i" -lt 100 ]; do
    hl_kill "$HPID" -0 || break
    sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1))
  done
}
# hl_kill <pid> [signal] — the ONLY way a selftest cell signals a process. A pid that is empty, not all digits, or numerically 0 or 1 is
# REFUSED (rc 1, nothing signalled): `kill 0` TERMs the caller's whole process group and `kill -1` every process the user may signal.
# Otherwise it returns kill's own rc, so `hl_kill "$p" -0` is a liveness probe.
# One line on purpose: selftest_lock_kill_zero reads these three definitions out of this file by their first line.
hl_kill() { case ${1:-} in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -gt 1 ] 2>/dev/null || return 1; kill ${2:+"$2"} "$1" 2>/dev/null; }
# hl_wait <pid> — wait for a pid that is a real number; an empty or non-numeric one is skipped (a bare `wait` would wait for every child).
hl_wait() { case ${1:-} in ''|*[!0-9]*) return 0 ;; esac; wait "$1" 2>/dev/null || :; }
hl_holder_stop() { hl_kill "${HPID:-}" || :; hl_wait "${HPID:-}"; HPID=; }
# hl_free <home> — rc 0 when the lock is FREE (a fresh open file description can take it), 1 busy, 7 cannot open.
hl_free() { ( set +e; HOME=$1; HL_WHY=""; hl_open || exit 7; hl_try ) >/dev/null 2>&1; }
# nopath <cmd> — a directory of symlinks to /bin/* and /usr/bin/* minus <cmd> (selftest_dash's trick).
nopath() {
  _np=$(mktemp -d "${TMPDIR:-/tmp}/fx-np-XXXXXX")
  for _f in /bin/* /usr/bin/*; do case ${_f##*/} in "$1") ;; *) ln -s "$_f" "$_np/${_f##*/}" 2>/dev/null || : ;; esac; done
  printf '%s\n' "$_np"
}
# lkfx <stub-body> — a one-selftest fixture whose core-selftest stub runs <stub-body>; `gamma` is capable and committed after the base commit _lkb, so it is TOUCHED
# (SWAS-811: the roster grades committed paths; a run uses `--base "$_lkb"`).
lkfx() {
  mkcin 'sh conformance/gamma.sh --selftest'
  mkchk selftest-hermetic "$1; echo \"TARGET: conformance/gamma.sh (both faces)\""
  commit_fx; _lkb=$(git -C "$d" rev-parse HEAD); mkchk gamma 'case ${1-} in --selftest) exit 0 ;; esac'; commit_fx
}
# rnh <home> <repo> [args…] — a RUN with an explicit HOME -> DVOUT/DVRC.
rnh() { _hh=$1; _r=$2; shift 2; DVOUT=$( cd "$_r" && HOME=$_hh sh "$LANE" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }

# K1
selftest_lock_acquire_release() {
  hlfx
  _o=$( ( set +e; HOME=$_lh; HL_BUDGET=5; HL_POLL=1; HL_STATE=none; UNV=""
          _r=0; hl_acquire core-selftest || _r=$?
          printf 'rc=%s state=%s\n' "$_r" "${HL_STATE-}"
          if [ -f "$_ld/heavy-arm.holder" ]; then printf 'note-present unit=%s\n' "$(sed -n 3p "$_ld/heavy-arm.holder")"; else echo note-absent; fi
          if hl_free "$_lh"; then echo busy-check=FREE; else echo busy-check=held; fi
          hl_release || :
          printf 'after state=%s\n' "${HL_STATE-}"
          if [ -f "$_ld/heavy-arm.holder" ]; then echo note2-present; else echo note2-absent; fi
          if hl_free "$_lh"; then echo free-check=free; else echo free-check=BUSY; fi ) 2>&1 ) || :
  DVOUT=$_o
  want "lock/acquire: the first heavy unit takes the lock" "^rc=0 state=held$"
  want "lock/acquire: the holder note names the unit" "^note-present unit=core-selftest$"
  want "lock/acquire: while held, a second open file description cannot take it (the lock is real)" "^busy-check=held$"
  want "lock/release: the holder note is cleared" "^note2-absent$"
  want "lock/release: and the lock is free again" "^free-check=free$"
}
# K1, end to end: the stub sees the note and a closed descriptor 9 DURING the unit; the lock is free and the note gone AFTER the run.
selftest_lock_acquire_e2e() {
  hlfx
  lkfx 'cat "'"$_ld"'/heavy-arm.holder" > "$PWD/holder.seen" 2>&1; if ( : >&9 ) 2>/dev/null; then echo open > "$PWD/fd9.seen"; else echo closed > "$PWD/fd9.seen"; fi'
  rnh "$_lh" "$d" --base "$_lkb"; sfx "lock/e2e: rc 0" 0 "$DVRC"
  want "lock/e2e: the run says it took the lock" "^# heavy-arm lock: acquired for the core-selftest unit"
  sfx "lock/e2e: the holder note named the unit during the run" "core-selftest" "$(sed -n 3p "$d/holder.seen" 2>/dev/null || echo MISSING)"
  sfx "lock/e2e: the unit ran with descriptor 9 closed" closed "$(cat "$d/fd9.seen" 2>/dev/null || echo MISSING)"
  sfx "lock/e2e: the holder note is gone after the run" no "$([ -e "$_ld/heavy-arm.holder" ] && echo yes || echo no)"
  _r=0; hl_free "$_lh" || _r=$?; sfx "lock/e2e: and the lock is free after the run" 0 "$_r"
  sfx "lock/e2e: the state dir holds nothing but the lock file and the prepush dir (the run log lives there, SWAS-568; the lane's own other writes stay in its work root)" "heavy-arm.lock prepush" "$(ls -A "$_ld" | tr '\n' ' ' | sed 's/ $//')"
  sfx "lock/e2e: and the prepush root dir holds exactly the run log" "runs.log" "$(ls -A "$_ld/prepush/$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)" | tr '\n' ' ' | sed 's/ $//')"
  sfx "lock/e2e: the lock file is kept (never deleted)" yes "$([ -f "$_ll" ] && echo yes || echo no)"
}
# One acquisition per run, held across core-live and the Tier-2 arms.
selftest_lock_phase_e2e() {
  hlfx; one_step; mkchk beta 'exit 0'
  mkchk alpha 'cat "'"$_ld"'/heavy-arm.holder" > "$PWD/holder.seen" 2>&1'
  mkchk claims-registry 'exit 0'; mkchk green-on-clone 'exit 0'
  commit_fx; _b0=$(cd "$d" && git rev-parse HEAD)
  : > "$d/conformance/claims.tsv"; commit_fx
  _pd=$(mktemp -d "${TMPDIR:-/tmp}/fx-ps-XXXXXX"); printf '#!/bin/sh\necho "1 0 init"\n' > "$_pd/ps"; chmod +x "$_pd/ps"
  DVOUT=$( cd "$d" && PATH="$_pd:$PATH" HOME=$_lh sh "$LANE" --base "$_b0" --warranted 2>&1 ) && DVRC=0 || DVRC=$?
  rm -rf "$_pd"
  sfx "lock/phase: rc 0" 0 "$DVRC"
  sfx "lock/phase: the first heavy unit of a --warranted run is core-live" "core-live" "$(sed -n 3p "$d/holder.seen" 2>/dev/null || echo MISSING)"
  sfx "lock/phase: ONE acquisition per run, whatever the number of units" 1 "$(printf '%s\n' "$DVOUT" | grep -c 'heavy-arm lock: acquired' || :)"
  want "lock/phase: the Tier-2 arms ran under it" "OK    heavy  *green-on-clone"
}
# nothing heavy in the default run -> the lock is never touched.
selftest_lock_light_unlocked() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _h2=$(mktemp -d "${TMPDIR:-/tmp}/fx-home-XXXXXX")
  rnh "$_h2" "$d"; sfx "lock/light: rc 0" 0 "$DVRC"
  sfx "lock/light: a default run with no heavy unit takes no lock (no lock file)" no "$([ -e "$_h2/.cache/sparkwright/heavy-arm.lock" ] && echo yes || echo no)"
}
# --- SWAS-903: the state split (plan §4.2). The heavy-arm lock, the run log and the times table live under ~/.cache/sparkwright (a directory the agent sandbox lets
# a session write); the --warranted `passed` cache STAYS under ~/.local/state (a pass record is a forgeable skip, so it must sit where the sandbox refuses a write).
# Every cell binds to a MUTANT: a sed on a COPY of the lane (trmut); a mutation that changes nothing fails its leg. Legs that need a read-only directory stand
# down as root (mode 500 does not stop root).
st903_run() { DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "${1:-$LANE}" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
st903_ro() {   # ST-T1 and ST-T2: ~/.local/state unwritable (mode 500), ~/.cache writable
  cfx; mkdir -p "$_h/.local/state" "$_h/.cache"; chmod 500 "$_h/.local/state"
  st903_run
  sfx "state/T1: with ~/.local/state unwritable the run is rc 0" 0 "$DVRC"
  want "state/T1: the heavy-arm lock is taken (under ~/.cache)" "heavy-arm lock: acquired"
  sfx "state/T1: and the lock file is under ~/.cache/sparkwright" yes "$([ -f "$_h/.cache/sparkwright/heavy-arm.lock" ] && echo yes || echo no)"
  wantnot "state/T1: and the verdict is not UNVERIFIED" '^PARITY-CORE: UNVERIFIED'
  want "state/T2: the --warranted pass cache is off, with its note" '^# cache: off'
  sfx "state/T2: the arm ran" 1 "$(nruns)"
  st903_run; sfx "state/T2: a second run runs it again (nothing was cached)" 2 "$(nruns)"
  wantnot "state/T2: and never prints a SKIP" '^  SKIP  '
  sfx "state/T2: and no pass record sits under ~/.cache" no "$(ls "$_h"/.cache/sparkwright/prepush/*/passed >/dev/null 2>&1 && echo yes || echo no)"
  trmut st903a -e 's|^  HL_DIR=\$HOME/.cache/sparkwright;|  HL_DIR=$HOME/.local/state/sparkwright;|'
  [ -z "$TRM" ] || { st903_run "$TRM"; sfx "state/T1 mutant: the lock path reverted to ~/.local/state -> no lock is acquired (the cell is RED)" differs "$(printf '%s\n' "$DVOUT" | grep -q 'heavy-arm lock: acquired' && echo same || echo differs)"; }
  trmut st903b -e 's|^  _sd=\$HOME/.local/state/sparkwright/prepush/\$_rc0$|  _sd=$HOME/.cache/sparkwright/prepush/$_rc0|'
  [ -z "$TRM" ] || { st903_run "$TRM"; sfx "state/T2 mutant (a): the pass cache moved to ~/.cache -> a passed record appears (the cell is RED)" yes "$(ls "$_h"/.cache/sparkwright/prepush/*/passed >/dev/null 2>&1 && echo yes || echo no)"; }
  trmut st903c -e 's|^cache_off() { CACHE_OK=0;|cache_off() { CACHE_OK=0; unv "cache off";|'
  [ -z "$TRM" ] || { st903_run "$TRM"; sfx "state/T2 mutant (b): a cache that is off marks the run UNVERIFIED (the cell is RED)" yes "$(printf '%s\n' "$DVOUT" | grep -q '^PARITY-CORE: UNVERIFIED' && echo yes || echo no)"; }
  chmod 700 "$_h/.local/state"
}
st903_forge() {   # ST-T3: a pass record planted under ~/.cache is not trusted
  cfx; st903_run
  sfx "state/T3: setup: the first run executed the check and recorded a pass under ~/.local/state" 1 "$(nruns)"
  _rc1=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  mkdir -p "$_h/.cache/sparkwright/prepush/$_rc1"; chmod 700 "$_h/.cache/sparkwright/prepush/$_rc1"
  cp "$_h/.local/state/sparkwright/prepush/$_rc1/passed" "$_h/.cache/sparkwright/prepush/$_rc1/passed"
  rm -f "$_h/.local/state/sparkwright/prepush/$_rc1/passed"
  st903_run; sfx "state/T3: a pass record planted under ~/.cache is ignored: the check ran again" 2 "$(nruns)"
  wantnot "state/T3: and never prints a SKIP" '^  SKIP  '
  trmut st903d -e 's|^  _sd=\$HOME/.local/state/sparkwright/prepush/\$_rc0$|  _sd=$HOME/.cache/sparkwright/prepush/$_rc0|'
  [ -z "$TRM" ] || { st903_run "$TRM"; sfx "state/T3 mutant: the pass cache read from ~/.cache -> the planted record is trusted and the check is skipped (the cell is RED)" 2 "$(nruns)"; want "state/T3 mutant: and the run prints the SKIP line (the mutated lane really ran)" '^  SKIP  '; }
}
st903_xdg() {   # ST-T4: the lock path is the LITERAL $HOME/.cache, never $XDG_CACHE_HOME
  cfx; _x=$(mktemp -d "${TMPDIR:-/tmp}/fx-xdg-XXXXXX")
  DVOUT=$( cd "$d" && HOME=$_h XDG_CACHE_HOME=$_x PREPUSH_NO_CACHE=1 sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?   # no pass cache: every arm runs, so the lock is taken
  sfx "state/T4: nothing is written under XDG_CACHE_HOME" "" "$(ls -A "$_x")"
  sfx "state/T4: the lock is under HOME/.cache" yes "$([ -f "$_h/.cache/sparkwright/heavy-arm.lock" ] && echo yes || echo no)"
  trmut st903e -e 's|^  HL_DIR=\$HOME/.cache/sparkwright;|  HL_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/sparkwright;|'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h XDG_CACHE_HOME=$_x PREPUSH_NO_CACHE=1 sh "$TRM" --base HEAD --warranted 2>&1 ) || :
    sfx "state/T4 mutant: the lock path follows XDG_CACHE_HOME -> a file appears there (the cell is RED)" yes "$([ -n "$(ls -A "$_x")" ] && echo yes || echo no)"; }
}
st903_times() {   # ST-T5: the times table is not refused when ~/.local/state is unwritable (kit tree only: it plans the kit's own touched readers)
  [ -f "$KROOT/conformance/agent-autonomy.sh" ] && [ -f "$KROOT/conformance/citation-live.sh" ] && [ -f "$KROOT/conformance/prepush-lane.sh" ] ||
    { echo "PASS: state/T5: N/A - not the kit tree"; return 0; }
  _t5=$WORK/st5; { tr8_clone "$_t5" && tr8_commit "$_t5" .claude/hooks/guard-core.sh; } || { echo "FAIL: state/T5: the fixture clone of the real tree could not be built (a FAIL, never an N/A pass)"; SF=1; return 0; }
  _pb=$(git -C "$_t5" rev-parse HEAD~1)   # a sha of the fixture commit's parent: the plan reads the fixture commit's own diff, not the real tree's last commit
  if tr8_noci "$_t5"; then echo "PASS: state/T5: N/A - no GitHub CI file to plan from"; return 0; fi
  _h=$(mktemp -d "${TMPDIR:-/tmp}/fx-home-XXXXXX"); mkdir -p "$_h/.local/state" "$_h/.cache"; chmod 500 "$_h/.local/state"
  DVOUT=$( cd "$_t5" && unset KIT_CI_FILE && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base "$_pb" 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "state/T5: the plan is rc 0" 0 "$DVRC"
  wantnot "state/T5: with ~/.local/state unwritable the times table is not refused (it lives under ~/.cache)" 'times: refused'
  trmut st903f -e 's|^  _sd=\$HOME/.cache/sparkwright/prepush/\$_r0 |  _sd=$HOME/.local/state/sparkwright/prepush/$_r0 |'
  [ -z "$TRM" ] || { DVOUT=$( cd "$_t5" && unset KIT_CI_FILE && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --plan --base "$_pb" 2>&1 ) || :
    sfx "state/T5 mutant: the table reverted to ~/.local/state -> it is refused (the cell is RED)" yes "$(printf '%s\n' "$DVOUT" | grep -q 'times: refused' && echo yes || echo no)"; }
  chmod 700 "$_h/.local/state"
}
st903_logrep() {   # ST-T6: --log-report reads the run log under ~/.cache
  cfx; st903_run
  DVOUT=$( cd "$d" && HOME=$_h sh "$LANE" --log-report --base HEAD 2>&1 ) || :
  want "state/T6: --log-report reads the run log under ~/.cache" '^# runs: 1 started'
  trmut st903g -e 's|^  _lr_d=\$HOME/.cache/sparkwright/prepush/\$_lr_r$|  _lr_d=$HOME/.local/state/sparkwright/prepush/$_lr_r|'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h sh "$TRM" --log-report --base HEAD 2>&1 ) || :
    wantnot "state/T6 mutant: the reader reverted to ~/.local/state -> no run log is found (the cell is RED)" '^# runs: 1 started'; }
}
selftest_state_split() {
  if [ "$(id -u)" = 0 ]; then
    echo "SKIP: state/T1, T2, T5: running as root - mode 500 does not stop root, so those legs were NOT exercised"
  else
    st903_ro; st903_times
  fi
  st903_forge; st903_xdg; st903_logrep
}
# K2
selftest_lock_wait() {
  hlfx; hl_holder "$_lh" 3
  _o=$(hl_run "$_lh" 30 1 core-selftest) || :; hl_holder_stop; DVOUT=$_o
  want "lock/wait: the second run acquires once the holder lets go" "^rc=0 state=held "
  want "lock/wait: it printed who held it" "held by pid 4242 tree /fixture/tree unit fixture-unit since 2026-01-01T00:00:00Z"
  _w=$(printf '%s\n' "$_o" | sed -n 's/.*waited=\([0-9]*\)$/\1/p')
  sfx "lock/wait: and it really waited for the holder" yes "$([ "${_w:-0}" -ge 1 ] && echo yes || echo no)"
}
# K2, end to end (the poll is 15 s: this leg costs 15 s).
selftest_lock_wait_e2e() {
  hlfx; lkfx 'date +%s > "$PWD/ran.at"'
  _t0=$(now_s); hl_holder "$_lh" 12
  rnh "$_lh" "$d" --base "$_lkb"; hl_holder_stop
  sfx "lock/wait-e2e: rc 0" 0 "$DVRC"
  want "lock/wait-e2e: the run said it was waiting, naming the holder" "heavy-arm lock: busy (held by pid 4242"
  _ra=$(cat "$d/ran.at" 2>/dev/null || echo 0)
  sfx "lock/wait-e2e: the core-selftest unit ran only after the holder let go" yes "$([ $((_ra - _t0)) -ge 3 ] && echo yes || echo no)"
}
# K3
selftest_lock_kill9() {
  hlfx; hl_holder "$_lh" 60
  _o=$(hl_run "$_lh" 1 1 x) || :; DVOUT=$_o; want "lock/kill9: precondition — the live holder blocks" "^rc=1 "
  hl_kill "${HPID:-}" -KILL || :; hl_wait "${HPID:-}"; HPID=
  _o=$(hl_run "$_lh" 3 1 x) || :; DVOUT=$_o
  want "lock/kill9: the kernel dropped the lock with the holder, and the waiter acquires" "^rc=0 state=held "
}
# K4
selftest_lock_stale_note() {
  hlfx; printf '99999999\n/gone/tree\nold-unit\n2020-01-01T00:00:00Z\n' > "$_ld/heavy-arm.holder"
  _o=$(hl_run "$_lh" 5 1 core-selftest) || :; DVOUT=$_o
  want "lock/stale-note: a dead holder's note with the lock free acquires at once" "^rc=0 state=held unv=\[\] waited=[01]$"
  wantnot "lock/stale-note: and the note is replaced" "^note1=99999999$"
}
# K5
selftest_lock_budget_end() {
  hlfx; hl_holder "$_lh" 60
  _o=$(hl_run "$_lh" 2 1 core-selftest) || :; hl_holder_stop; DVOUT=$_o
  want "lock/budget: a live holder past the budget is UNVERIFIED, never OK" "^rc=1 state=failed unv=\[heavy-arm lock: "
  want "lock/budget: the notes say so" "UNVERIFIED: heavy-arm lock"
  wantnot "lock/budget: never an OK" "^rc=0 "
}
# K6
selftest_lock_budget_runlevel() {
  hlfx; hl_holder "$_lh" 60
  _o=$( ( set +e; HOME=$_lh; HL_BUDGET=3; HL_POLL=1; HL_STATE=none; UNV=""
          _a=$(now_s); hl_need core-live >/dev/null 2>&1 || :; _b=$(now_s)
          hl_need warranted-claims 2>&1 || :; hl_need warranted-green-on-clone >/dev/null 2>&1 || :; _c=$(now_s)
          echo "first=$((_b-_a)) rest=$((_c-_b))" ) 2>&1 ) || :; hl_holder_stop; DVOUT=$_o
  _f=$(printf '%s\n' "$_o" | sed -n 's/^first=\([0-9]*\) .*/\1/p'); _t=$(printf '%s\n' "$_o" | sed -n 's/.* rest=\([0-9]*\)$/\1/p')
  sfx "lock/runlevel: the first unit waits the whole budget" yes "$([ "${_f:-0}" -ge 3 ] && echo yes || echo no)"
  sfx "lock/runlevel: every later unit fails fast (one wait per run, not one per unit)" yes "$([ "${_t:-9}" -lt 2 ] && echo yes || echo no)"
  want "lock/runlevel: each skipped unit is named" "UNVERIFIED: heavy-arm lock not held — the warranted-claims unit is not run"
}
# K7
selftest_lock_dir_unsafe() {
  hlfx; chmod 777 "$_ld"
  _o=$(hl_run "$_lh" 1 1 x) || :; DVOUT=$_o
  want "lock/dir: a world-writable state dir is UNVERIFIED" "^rc=1 .*group/world-writable"
  hlfx
  _o=$( hl_owner() { echo some-other-user; }; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/dir: a foreign-owned state dir is UNVERIFIED" "^rc=1 .*not owned by the current user"
  hlfx; chmod 777 "$_ld"; lkfx 'touch "$PWD/unit-ran"'
  rnh "$_lh" "$d" --base "$_lkb"
  sfx "lock/dir-e2e: the run is rc 1" 1 "$DVRC"
  want "lock/dir-e2e: the verdict is UNVERIFIED naming the lock" "^PARITY-CORE: UNVERIFIED (heavy-arm lock: "
  sfx "lock/dir-e2e: and the heavy unit did not run" no "$([ -e "$d/unit-ran" ] && echo yes || echo no)"
}
# K8
selftest_lock_floor_reread() {
  hlfx; hl_holder "$_lh" 3
  _o=$( ( set +e; mem_free_mb() { echo 100; }; HOME=$_lh; HL_BUDGET=30; HL_POLL=1; HL_STATE=none; UNV=""; FLOOR=6144; FREE=99999
          hl_acquire core-selftest || :
          echo "free-after=$FREE" ) 2>&1 ) || :; hl_holder_stop; DVOUT=$_o
  want "lock/floor: after a wait the free-memory reading is taken again" "^free-after=100$"
  want "lock/floor: and a reading below the floor is named" "WARNING: free memory 100 MB is below the 6144 MB floor"
  hlfx
  _o=$( ( set +e; mem_free_mb() { echo 100; }; HOME=$_lh; HL_BUDGET=30; HL_POLL=1; HL_STATE=none; UNV=""; FLOOR=6144; FREE=99999
          hl_acquire core-selftest || :
          echo "free-after=$FREE" ) 2>&1 ) || :; DVOUT=$_o
  want "lock/floor: with no wait the earlier reading stands" "^free-after=99999$"
}
# K13
selftest_lock_symlink() {
  hlfx; _tg=$(mktemp -d "${TMPDIR:-/tmp}/fx-tg-XXXXXX"); printf 'keep\n' > "$_tg/target"; ln -s "$_tg/target" "$_ll"
  _o=$(hl_run "$_lh" 1 1 x) || :; DVOUT=$_o
  want "lock/symlink: a symlinked lock file is UNVERIFIED" "^rc=1 .*symlink"
  sfx "lock/symlink: the link is still there" yes "$([ -L "$_ll" ] && echo yes || echo no)"
  sfx "lock/symlink: and its target is untouched" keep "$(cat "$_tg/target")"
  lkfx 'touch "$PWD/unit-ran"'
  rnh "$_lh" "$d" --base "$_lkb"
  sfx "lock/symlink-e2e: the run is rc 1" 1 "$DVRC"
  want "lock/symlink-e2e: UNVERIFIED naming the lock" "^PARITY-CORE: UNVERIFIED (heavy-arm lock: "
  sfx "lock/symlink-e2e: the unit did not run" no "$([ -e "$d/unit-ran" ] && echo yes || echo no)"
  sfx "lock/symlink-e2e: and nothing was deleted" yes "$([ -L "$_ll" ] && [ -f "$_tg/target" ] && echo yes || echo no)"
}
# K14
selftest_lock_foreign_owner() {
  hlfx; : > "$_ll"
  _o=$( hl_owner() {
          if [ "${1##*/}" = heavy-arm.lock ]; then echo some-other-user; else ls -ldn "$1" | awk '{ print $3 }'; fi
        }
        hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/owner: a lock file owned by another user is UNVERIFIED" "^rc=1 .*owned by another user"
  sfx "lock/owner: and it is not deleted" yes "$([ -f "$_ll" ] && echo yes || echo no)"
}
# K15
selftest_lock_holder_sanitised() {
  hlfx; _x=$(awk 'BEGIN { for (i = 0; i < 400; i++) printf "x" }')
  printf '4242\n/t/a\033[31mb%s\nunit\n2026-01-01T00:00:00Z\n' "$_x" > "$_ld/heavy-arm.holder"
  _t=$( set +e; HOME=$_lh; HL_HOLDER=$_ld/heavy-arm.holder; hl_holder_text )
  sfx "lock/sanitised: a hostile note prints only [A-Za-z0-9._/:-] and spaces" 0 "$(printf '%s' "$_t" | LC_ALL=C grep -c '[^A-Za-z0-9._/: -]' || :)"
  sfx "lock/sanitised: no field exceeds 200 bytes" ok "$(printf '%s\n' "$_t" | awk '{ for (i = 1; i <= NF; i++) if (length($i) > 200) bad = 1 } END { print bad ? "long" : "ok" }')"
  rm -f "$_ld/heavy-arm.holder"
  _o=$( ( set +e; ROOT=$(printf '/t/a\nb\033[31m/c%s' "$_x"); HOME=$_lh; HL_BUDGET=1; HL_POLL=1; HL_STATE=none; UNV=""
          hl_acquire core-selftest >/dev/null 2>&1
          printf 'lines=%s\n' "$(grep -c '' "$_ld/heavy-arm.holder")"
          printf 'bad=%s\n' "$(LC_ALL=C grep -c '[^A-Za-z0-9._/:-]' "$_ld/heavy-arm.holder" || :)" ) 2>&1 ) || :; DVOUT=$_o
  want "lock/sanitised: the note the lane writes keeps four lines whatever the tree path holds" "^lines=4$"
  want "lock/sanitised: and carries no byte outside the charset" "^bad=0$"
}
# K16
selftest_lock_home_scoped() {
  hlfx; _la=$_lh; hl_holder "$_la" 30; hlfx
  _o=$(hl_run "$_lh" 0 1 x) || :; hl_holder_stop; DVOUT=$_o
  want "lock/home: a run under another HOME has its own lock file and does not contend" "^rc=0 state=held "
}
# K17
selftest_lock_no_tool() {
  hlfx
  _o=$( HL_FLOCKS=/nonexistent/flock; HL_PERL=/nonexistent/perl; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/no-tool: neither flock(1) nor perl -> UNVERIFIED, never an unlocked run" "^rc=1 .*neither flock(1) nor /nonexistent/perl"
  # Sec-L6: flock is looked for at fixed absolute paths only, never through PATH (a planted `flock` on PATH is not used)
  _fs=$(mktemp -d "${TMPDIR:-/tmp}/fx-fl-XXXXXX"); printf '#!/bin/sh\necho planted > "%s/planted"\nexit 0\n' "$_fs" > "$_fs/flock"; chmod +x "$_fs/flock"
  _o=$( PATH=$_fs:$PATH; HL_FLOCKS=/nonexistent/flock; HL_PERL=/nonexistent/perl; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/no-tool: a flock planted on PATH does not count" "^rc=1 .*neither flock(1) nor"
  sfx "lock/no-tool: and it was never run" no "$([ -e "$_fs/planted" ] && echo yes || echo no)"
}
# Sec-L4: the owner test is numeric and unshadowed — root's / is not ours unless we are root.
selftest_lock_owner_real() {
  if [ "$(id -u)" = 0 ]; then echo "SKIP: lock/owner-real: running as root — / IS ours; leg NOT exercised"; return 0; fi
  _r=0; hl_owner_ok / || _r=$?; sfx "lock/owner-real: a directory owned by root is not ours (no shadowing)" 1 "$_r"
  hlfx; _r=0; hl_owner_ok "$_ld" || _r=$?; sfx "lock/owner-real: and our own directory is" 0 "$_r"
}
# Sec-L3: a holder note path that is a symlink to a directory is never written through.
selftest_lock_holder_symlink() {
  hlfx; _tg=$(mktemp -d "${TMPDIR:-/tmp}/fx-tg-XXXXXX"); ln -s "$_tg" "$_ld/heavy-arm.holder"
  _o=$(hl_run "$_lh" 1 1 x) || :; DVOUT=$_o
  want "lock/holder-symlink: the lock is still taken" "^rc=0 state=held "
  sfx "lock/holder-symlink: nothing was written into the link's target directory" "" "$(ls -A "$_tg")"
  sfx "lock/holder-symlink: and the link itself is untouched" yes "$([ -L "$_ld/heavy-arm.holder" ] && echo yes || echo no)"
  sfx "lock/holder-symlink: no temp note is left behind" "heavy-arm.holder heavy-arm.lock" "$(ls -A "$_ld" | tr '\n' ' ' | sed 's/ $//')"
}
# K18
selftest_lock_race() {
  _bad=0; _round=0
  while [ "$_round" -lt 8 ]; do
    _round=$((_round+1)); hlfx; _go=$_lh/go; _pids=""
    for _n in 1 2 3 4; do
      ( set +e; HOME=$_lh; HL_WHY=""; hl_open || exit 7
        while [ ! -e "$_go" ]; do :; done
        if hl_try; then echo won > "$_lh/res.$_n"; exec sleep 5; else echo lost > "$_lh/res.$_n"; fi ) 2>/dev/null &
      _pids="$_pids $!"
    done
    sleep 0.5; : > "$_go"; _i=0
    while [ "$(ls "$_lh"/res.* 2>/dev/null | wc -l | tr -d ' ')" -lt 4 ] && [ "$_i" -lt 60 ]; do sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1)); done
    _w=$(cat "$_lh"/res.* 2>/dev/null | grep -c '^won$' || :)
    [ "$_w" = 1 ] || _bad=$((_bad+1))
    # the pids are collected from `$!`; each goes through the guard one at a time, so an empty list or a stray 0 signals nothing
    for _kp in $_pids; do hl_kill "$_kp" || :; done; wait 2>/dev/null || :
  done
  sfx "lock/race: in 8 rounds of four simultaneous acquirers exactly one holds the lock every time" 0 "$_bad"
}
# K19
selftest_lock_child_fd() {
  hlfx; lkfx 'sleep 25 & echo $! > "$PWD/daemon.pid"'
  rnh "$_lh" "$d" --base "$_lkb"; sfx "lock/child-fd: rc 0" 0 "$DVRC"
  _r=0; hl_free "$_lh" || _r=$?
  sfx "lock/child-fd: a child left running by a unit does not keep the lock held" 0 "$_r"
  hl_kill "$(cat "$d/daemon.pid" 2>/dev/null || :)" || :
}
# K20
selftest_lock_ancestor_note() {
  for _np in 1 "$PPID" "$$"; do
    hlfx; hl_holder "$_lh" 60 "$_np"
    _o=$(hl_run "$_lh" 2 1 x) || :; hl_holder_stop; DVOUT=$_o
    want "lock/ancestor: a note naming pid $_np does not let the run skip the wait" "^rc=1 state=failed "
  done
}
# K21
selftest_lock_perl_env() {
  [ -x /usr/bin/perl ] || { echo "SKIP: lock/perl-env: /usr/bin/perl is absent — leg NOT exercised"; return 0; }
  hlfx; _pl=$WORK/perllib-$$; mkdir -p "$_pl"; _mk=$_lh/loaded
  printf 'package fixture;\nopen(my $m, ">>", $ENV{FIXTURE_MARK}) or die;\nprint $m "loaded\\n";\nclose $m;\n1;\n' > "$_pl/fixture.pm"
  ( PERL5LIB=$_pl PERL5OPT=-Mfixture FIXTURE_MARK=$_mk /usr/bin/perl -e 1 ) >/dev/null 2>&1 || :
  sfx "lock/perl-env: control — the fixture module loads when PERL5OPT reaches perl" yes "$([ -s "$_mk" ] && echo yes || echo no)"
  rm -f "$_mk"
  _o=$( HL_FLOCKS=/nonexistent/flock; PERL5LIB=$_pl; PERL5OPT=-Mfixture; FIXTURE_MARK=$_mk; export PERL5LIB PERL5OPT FIXTURE_MARK; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/perl-env: the lock is still taken through perl" "^rc=0 state=held "
  sfx "lock/perl-env: and the fixture PERL5OPT module was NOT loaded" no "$([ -e "$_mk" ] && echo yes || echo no)"
  # Sec-L1: the helper runs from / under `env -i`: PERL_USE_UNSAFE_INC (a '.' in @INC) never reaches it. PERLIO's layer loading is not relied on either way; env -i drops every PERL* variable by construction.
  hlfx; _cw=$(mktemp -d "${TMPDIR:-/tmp}/fx-cw-XXXXXX"); mkdir -p "$_cw/PerlIO"; _mk2=$_lh/loaded2
  printf 'package PerlIO::fixture;\nopen(my $m, ">>", $ENV{FIXTURE_MARK}) or die;\nprint $m "loaded\\n";\nclose $m;\nsub PUSHED { -1 }\n1;\n' > "$_cw/PerlIO/fixture.pm"
  # POSITIVE control (the cell is not vacuous): the same environment and cwd, with a perl run that does NOT go through the helper,
  # loads the cwd module (PERL5OPT names it; PERL_USE_UNSAFE_INC puts '.' in @INC).
  # The second half below is a REGRESSION cell, not a negative for `cd /` or `env -i`: its only loader is PERL5OPT, which any
  # unset of PERL5OPT would also close. What tells `cd / && env -i` from an unset is the wrapper cell after it.
  # CEILING, stated and not tested: that `env -i` and `cd /` close PERL_USE_UNSAFE_INC, PERLIO and every other PERL* route is true
  # BY CONSTRUCTION (nothing is passed in, nothing is read from the cwd); no cell exercises each of those routes.
  ( cd "$_cw" && PERL_USE_UNSAFE_INC=1 PERL5OPT=-MPerlIO::fixture FIXTURE_MARK=$_mk2 /usr/bin/perl -e 1 ) >/dev/null 2>&1 || :
  sfx "lock/perl-env: control — without the helper's cd / and env -i the cwd module loads" yes "$([ -s "$_mk2" ] && echo yes || echo no)"
  rm -f "$_mk2"
  _o=$( cd "$_cw" && HL_FLOCKS=/nonexistent/flock; PERL_USE_UNSAFE_INC=1; PERL5OPT=-MPerlIO::fixture; FIXTURE_MARK=$_mk2; export PERL_USE_UNSAFE_INC PERL5OPT FIXTURE_MARK; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/perl-env: the lock is still taken with those set" "^rc=0 state=held "
  sfx "lock/perl-env: regression — and the cwd module was NOT loaded" no "$([ -e "$_mk2" ] && echo yes || echo no)"
  # What only `cd / && env -i` does: a wrapper standing in for perl records the cwd and environment the helper hands it, then runs the real perl.
  hlfx; _ww=$_lh/perlwrap; _wc=$_lh/wrap.cwd; _we=$_lh/wrap.env
  printf '#!/bin/sh\npwd -P > "%s"\nenv > "%s"\nexec /usr/bin/perl "$@"\n' "$_wc" "$_we" > "$_ww"; chmod +x "$_ww"
  _o=$( cd "$_cw" && HL_FLOCKS=/nonexistent/flock; HL_PERL=$_ww; PERL_USE_UNSAFE_INC=1; PERL5OPT=-MPerlIO::fixture; PERLIO=:crlf; FIXTURE_MARK=$_mk2; export PERL_USE_UNSAFE_INC PERL5OPT PERLIO FIXTURE_MARK; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/perl-env: the lock is taken through the wrapper" "^rc=0 state=held "
  sfx "lock/perl-env: the helper runs perl from /, not from the caller's cwd" "/" "$(cat "$_wc" 2>/dev/null || echo MISSING)"
  sfx "lock/perl-env: and hands it no PERL5OPT, PERL_USE_UNSAFE_INC, PERLIO or FIXTURE_MARK (env -i)" 0 "$(grep -c '^\(PERL5OPT\|PERL_USE_UNSAFE_INC\|PERLIO\|FIXTURE_MARK\)=' "$_we" 2>/dev/null || :)"
  sfx "lock/perl-env: the wrapper really ran (its env record exists)" yes "$([ -f "$_we" ] && echo yes || echo no)"
}
# The Linux back end: the lane calls flock(1) as `flock -n 9`; its rc 1 is busy, any other nonzero rc is a helper failure.
selftest_lock_flock_shim() {
  hlfx; _fs=$(mktemp -d "${TMPDIR:-/tmp}/fx-fl-XXXXXX")
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "%s/argv"\nexit "${FLOCK_RC:-0}"\n' "$_fs" > "$_fs/flock"; chmod +x "$_fs/flock"
  _o=$( HL_FLOCKS=$_fs/flock; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/flock: flock(1) rc 0 is the lock" "^rc=0 state=held "
  sfx "lock/flock: the lane calls it as 'flock -n 9'" "-n 9" "$(cat "$_fs/argv" 2>/dev/null || echo MISSING)"
  hlfx; _o=$( HL_FLOCKS=$_fs/flock; FLOCK_RC=1; export FLOCK_RC; hl_run "$_lh" 1 1 x ) || :; DVOUT=$_o
  want "lock/flock: flock(1) rc 1 is busy -> UNVERIFIED after the budget" "^rc=1 state=failed .*stayed busy"
  hlfx; _o=$( HL_FLOCKS=$_fs/flock; FLOCK_RC=64; export FLOCK_RC; hl_run "$_lh" 30 1 x ) || :; DVOUT=$_o
  want "lock/flock: any other rc is a helper failure at once, not a wait" "^rc=1 state=failed .*helper failed (rc 64)"
}
# K22 (SWAS-278b fix round 2, CI #880 non-vacuity): a pid that is empty, 0, 1, signed or not a number must never reach `kill`: `kill 0`
# TERMs the caller's WHOLE process group (the CI step's shell, an adopter's own pre-push). The helpers under test are read out of this file.
selftest_lock_kill_zero() {
  _kd=$(grep -E '^(hl_kill|hl_wait|hl_holder_stop)\(\)' "$LANE")
  # (a) SAFE: `kill` is shadowed by a function that only prints its argv, so no signal is ever sent, whatever the helpers do.
  _kb='kill() { echo "KILL-CALLED $*"; }
HPID=""; hl_holder_stop; HPID=; hl_holder_stop
for _p in "" 0 00 000 1 01 -1 abc "2 3" "4;5"; do hl_kill "$_p"; hl_kill "$_p" -KILL; done
hl_kill 4242 -0; echo done'
  DVOUT=$(sh -c "$_kd
$_kb" 2>&1) || :
  want "lock/kill-zero: a real pid still reaches kill, with its signal" "^KILL-CALLED -0 4242$"
  sfx "lock/kill-zero: and nothing else does (empty, 0, 00, 1, 01, -1, a word, a list)" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^KILL-CALLED' || :)"
  # (b) the real thing, in a process group of its own: a sentinel in the SAME group must survive the helpers with HPID empty.
  _pg=$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')
  _cp=$(perl -e 'setpgrp(0,0) or die "setpgrp: $!"; exec @ARGV or die "exec: $!"' sh -c 'ps -o pgid= -p $$' 2>/dev/null | tr -d ' ') || _cp=""
  if [ -z "$_cp" ] || [ -z "$_pg" ] || [ "$_cp" = "$_pg" ]; then
    echo "SKIP: lock/kill-zero: no perl setpgrp isolation here — the real-sentinel half NOT exercised (the shadowed-kill half above ran)"; return 0
  fi
  # a setpgrp that fails here dies BEFORE anything runs (its message is in DVOUT) and the two cells below FAIL loudly: never run un-isolated, never a silent pass
  DVOUT=$(perl -e 'setpgrp(0,0) or die "setpgrp: $!"; exec @ARGV or die "exec: $!"' sh -c "$_kd
sleep 30 & sp=\$!
HPID=; hl_holder_stop; echo stop-survived
if kill -0 \"\$sp\" 2>/dev/null; then echo sentinel-alive; else echo sentinel-dead; fi
kill \"\$sp\" 2>/dev/null; :" 2>&1) || :
  want "lock/kill-zero: the shell that stopped an empty HPID is still running" "^stop-survived$"
  want "lock/kill-zero: and a sentinel in its process group is still alive" "^sentinel-alive$"
}

# --- the cache producer rule and the new off switches (design 6.3) ---
# crd <dir> — a --warranted run with the cache ON in <dir>, against the leg's HOME.
crd() { DVOUT=$( cd "$1" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
# K9
selftest_cache_producer_skip_line() {
  cfx; cr; cr; _pp=$(cd "$d" && pwd -P)
  want "cache/producer: the SKIP line names the producer tree" "^  SKIP  core-live *alpha .*passed at [0-9a-f][0-9a-f]* on this tree (producer $_pp)$"
}
# K10
selftest_cache_producer_other_tree() {
  cfx; cr; sfx "cache/other: precondition — the producer ran it once" 1 "$(nruns)"
  _c=$(mktemp -d "${TMPDIR:-/tmp}/fx-clone-XXXXXX")/c; git clone -q "$d" "$_c" 2>/dev/null
  crd "$_c"; sfx "cache/other: a record produced in another tree is NOT honoured (the check runs)" 2 "$(nruns)"
  wantnot "cache/other: no SKIP off another tree's record" "^  SKIP  "
  crd "$_c"; sfx "cache/other: the clone then skips off its OWN record" 2 "$(nruns)"
  cr; sfx "cache/other: and the first tree still skips off its own (records are per producer)" 2 "$(nruns)"
}
# K11
selftest_cache_off_index_tags() {
  cfx; cr; sfx "cache/tags: precondition — ran once" 1 "$(nruns)"
  ( cd "$d" && git update-index --skip-worktree conformance/beta.sh ); printf '# hidden\n' >> "$d/conformance/beta.sh"
  cr; sfx "cache/tags: a skip-worktree entry turns the cache off (the check runs)" 2 "$(nruns)"
  want "cache/tags: with one note" "^# cache: off — git ls-files -v shows a tag other than H"
  ( cd "$d" && git update-index --no-skip-worktree conformance/beta.sh && git checkout -q -- conformance/beta.sh && git update-index --assume-unchanged conformance/beta.sh )
  printf '# hidden\n' >> "$d/conformance/beta.sh"
  cr; sfx "cache/tags: an assume-unchanged entry does too" 3 "$(nruns)"
  ( cd "$d" && git update-index --no-assume-unchanged conformance/beta.sh && git checkout -q -- conformance/beta.sh )
  cr; sfx "cache/tags: with the flags cleared the same tree skips again" 3 "$(nruns)"
}
# K12
selftest_cache_off_sparse_filter() {
  cfx; cr; sfx "cache/sparse: precondition — ran once" 1 "$(nruns)"
  ( cd "$d" && git config core.sparseCheckout true )
  cr; sfx "cache/sparse: core.sparseCheckout on turns the cache off" 2 "$(nruns)"
  want "cache/sparse: with one note" "^# cache: off — core.sparseCheckout is on"
  ( cd "$d" && git config --unset core.sparseCheckout && git config filter.fx.clean cat )
  cr; sfx "cache/filter: a configured but UNAPPLIED filter leaves the cache on (the same tree skips)" 2 "$(nruns)"
  printf '* filter=fx\n' > "$d/.git/info/attributes"   # info/attributes is untracked: it applies the filter without dirtying the tree
  cr; sfx "cache/filter: a filter APPLIED to tracked paths turns it off" 3 "$(nruns)"
  want "cache/filter: with one note" "^# cache: off — a configured filter is applied to tracked paths"
  rm -f "$d/.git/info/attributes"; ( cd "$d" && git config --unset filter.fx.clean )
  cr; sfx "cache/filter: with both cleared the same tree skips again" 3 "$(nruns)"
}

# --- the applied-filter rule (SWAS-278b fix round, CI #880) ---
# crs — a --warranted run with the cache ON whose git sees a SYSTEM config file ($_sys): the faithful reproduction of a runner's /etc/gitconfig
# (GIT_CONFIG_SYSTEM points git at the file; the selftest-wide GIT_CONFIG_NOSYSTEM is unset for this run only).
crs() { DVOUT=$( cd "$d" && unset GIT_CONFIG_NOSYSTEM && GIT_CONFIG_SYSTEM=$_sys && export GIT_CONFIG_SYSTEM && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
# crg — the same run with a `git` shim first on PATH ($_gs/git, from mkgitshim).
crg() { DVOUT=$( cd "$d" && PATH=$_gs:$PATH HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
# mkgitshim <dir> <what check-attr does> — a git wrapper that logs its argv and replaces ONLY `check-attr`; every other subcommand is the real git.
mkgitshim() {
  _rg=$(command -v git)
  { printf '#!/bin/sh\n'; printf 'echo "$*" >> "%s/log"\n' "$1"
    printf 'case $1 in check-attr) cat > /dev/null; %s ;; esac\n' "$2"
    printf 'exec "%s" "$@"\n' "$_rg"; } > "$1/git"; chmod +x "$1/git"
}
# K13
selftest_cache_filter_applied() {
  cfx; cr; sfx "cache/applied: precondition — ran once" 1 "$(nruns)"
  _sys=$(mktemp -d "${TMPDIR:-/tmp}/fx-sys-XXXXXX")/gitconfig
  printf '[filter "lfs"]\n\tclean = git-lfs clean -- %%f\n\tsmudge = git-lfs smudge -- %%f\n\tprocess = git-lfs filter-process\n\trequired = true\n' > "$_sys"
  _o=$( cd "$d" && unset GIT_CONFIG_NOSYSTEM && GIT_CONFIG_SYSTEM=$_sys && export GIT_CONFIG_SYSTEM && git config --get filter.lfs.process ) || _o=MISSING
  sfx "cache/applied: precondition — git reads the runner-like system filter key" "git-lfs filter-process" "$_o"
  crs; sfx "cache/applied: a SYSTEM-level filter no tracked path uses leaves the cache on (the check is skipped)" 1 "$(nruns)"
  want "cache/applied: and it is a SKIP line" "^  SKIP  core-live *alpha .*passed at "
  wantnot "cache/applied: with no cache-off note" "^# cache: off"
  printf '* filter=lfs\n' > "$d/.git/info/attributes"
  crs; sfx "cache/applied: the same system filter APPLIED to tracked paths turns it off" 2 "$(nruns)"
  want "cache/applied: with one note" "^# cache: off — a configured filter is applied to tracked paths"
  rm -f "$d/.git/info/attributes"
  ( cd "$d" && git config filter.fx.clean cat ); printf 'conformance/beta.sh filter=fx\n' > "$d/.gitattributes"; commit_fx
  cr; sfx "cache/applied: a COMMITTED .gitattributes applying a configured filter runs the check" 3 "$(nruns)"
  want "cache/applied: and turns the cache off" "^# cache: off — a configured filter is applied to tracked paths"
  printf 'conformance/beta.sh filter=ghost\n' > "$d/.gitattributes"; commit_fx
  cr; cr; sfx "cache/applied: an attribute naming a filter with NO configured driver is not applied (one run, then it skips)" 4 "$(nruns)"
  # fail closed: check-attr itself fails, or prints a stream that is not one path/attr/value triple per tracked path
  _gs=$(mktemp -d "${TMPDIR:-/tmp}/fx-gs-XXXXXX"); mkgitshim "$_gs" 'exit 128'
  crg; sfx "cache/applied: check-attr FAILING turns the cache off (the check runs)" 5 "$(nruns)"
  want "cache/applied: with a note naming check-attr" "^# cache: off — .*check-attr"
  _g=0; grep -q '^check-attr ' "$_gs/log" 2>/dev/null || _g=$?
  sfx "cache/applied: non-vacuity — the shim really saw check-attr" 0 "$_g"
  _gs=$(mktemp -d "${TMPDIR:-/tmp}/fx-gs-XXXXXX"); mkgitshim "$_gs" 'printf "p\\0filter\\0"; exit 0'
  crg; sfx "cache/applied: an unparseable check-attr stream turns the cache off (the check runs)" 6 "$(nruns)"
  want "cache/applied: with a note naming check-attr" "^# cache: off — .*check-attr"
}

# --- SWAS-278a plan task 0: the tracker-credential tripwire (design 3.6, "G1 and the credential: measured at plan task 0") ---
# The pre-push runs a clone's OWN code, so the lane must never reach a tracker credential. This fixture is a tree that declares
# the Jira backend, pins a host nobody owns, and carries RECORDERS for the credential library's store call and for the adapter,
# plus a recording shim on PATH for every secret-store or network binary the kit names. The canary credentials sit in the
# caller's environment. The lane (default, then --warranted) must leave every recorder log empty. The positive control proves
# the recorders CAN be hit; the mutant proves the scrub is what keeps the canaries out.
tw_fx() {   # sets d (the fixture tree) and _tw (the recorder dir); rc 1 = no kit tree to take the real twin row from
  [ -n "$KROOT" ] && [ -f "$KROOT/conformance/tracker-contract.sh" ] && [ -f "$KROOT/conformance/prepush-twins.tsv" ] &&
    [ -f "$KROOT/scripts/tracker-cred.sh" ] && [ -f "$KROOT/scripts/tracker-conf.sh" ] || return 1
  d=$(mkrepo); _tw=$(mktemp -d "${TMPDIR:-/tmp}/fx-tw-XXXXXX"); mkdir -p "$d/scripts" "$d/.kit" "$_tw/bin"
  cp "$KROOT/conformance/tracker-contract.sh" "$d/conformance/tracker-contract.sh"
  cp "$KROOT/scripts/tracker-conf.sh" "$d/scripts/tracker-conf.sh"
  # the REAL twin row, whatever its argv is today: cutting that row's reach is what turns this fixture green.
  grep "^tracker-contract${TAB}" "$KROOT/conformance/prepush-twins.tsv" > "$d/conformance/prepush-twins.tsv"
  # the credential library is the real one, with its store binary pointed at a recorder in FOUND mode (it answers like a stored item).
  cat > "$_tw/security-rec" <<'TWSEC'
#!/bin/sh
printf '%s\n' "$*" >> "$(dirname "$0")/sec.log"
printf '    "acct"\074blob\076="stored@example.com"\n'
exit 0
TWSEC
  chmod +x "$_tw/security-rec"
  sed -e "s|^_TCR_SEC_BIN=.*|_TCR_SEC_BIN=$_tw/security-rec|" "$KROOT/scripts/tracker-cred.sh" > "$d/scripts/tracker-cred.sh"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/jira.log"\nexit 1\n' "$_tw" > "$d/scripts/tracker-jira.sh"
  for _n in security op secret-tool gh git-credential-osxkeychain curl; do
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >> "%s/shim.log"\nexit 1\n' "$_n" "$_tw" > "$_tw/bin/$_n"; chmod +x "$_tw/bin/$_n"
  done
  # a check that records any canary credential it can see: the scrub's own witness (the twin, post-cut, never reads one).
  printf '#!/bin/sh\n[ -z "${KIT_TRACKER_USER-}${KIT_TRACKER_TOKEN-}${JIRA_EMAIL-}${JIRA_TOKEN-}" ] || echo seen >> "%s/env.log"\nexit 0\n' "$_tw" > "$d/conformance/envprobe.sh"
  printf 'Backlog backend: Jira (project TRIP, conf .kit/tracker.conf)\n' > "$d/CLAUDE.md"
  printf 'version=1\nbackend=jira\nbase_url=https://tripwire.invalid\nflavour=cloud\nauth=basic\nproject=TRIP\n' > "$d/.kit/tracker.conf"
  { printf 'name: fx\njobs:\n  j1:\n    steps:\n'
    printf '      - name: Tracker-contract UNVERIFIED without creds (honest non-pass)\n'
    printf "        run: 'if sh conformance/tracker-contract.sh; then echo \"ERROR: expected UNVERIFIED (exit 2), got a pass\"; exit 1; else test \$? -eq 2; fi'\n"
    printf '      - name: witness\n        run: sh conformance/envprobe.sh\n'
  } > "$d/.github/workflows/ci.yml"
  commit_fx
}
# tw_run <lane> [lane args…] -> DVOUT/DVRC, with the canary credentials in the environment and the shims first on PATH.
tw_run() {
  _tl=$1; shift
  DVOUT=$( cd "$d" && PATH="$_tw/bin:$PATH" KIT_TRACKER_USER=canary@example.com KIT_TRACKER_TOKEN=canary-token JIRA_EMAIL=canary@example.com JIRA_TOKEN=canary-token sh "$_tl" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?
}
# tw_logs -> one line per recorder that was hit; empty when none was.
tw_logs() { for _f in sec jira shim env; do [ -s "$_tw/$_f.log" ] && { printf '%s.log:' "$_f"; tr '\n' '|' < "$_tw/$_f.log"; echo; }; done; return 0; }
selftest_tripwire_lane() {
  tw_fx || { echo "PASS: tripwire/lane: N/A - no kit tree to take the real twin row from"; return 0; }
  _row=$(grep "^tracker-contract${TAB}" "$KROOT/conformance/prepush-twins.tsv" | cut -f4)
  _cf=$(printf '%s\n' "$_row" | sed -n 's/^.*--conf \([^ ]*\)$/\1/p')
  sfx "tripwire/lane: the twin row names a --conf path, and that path is not a file in the kit tree (an existing conf would end the credential-free argv)" "named-and-absent" \
    "$([ -n "$_cf" ] && [ ! -e "$KROOT/$_cf" ] && echo named-and-absent || echo "row=[$_row]")"
  tw_run "$LANE"
  sfx "tripwire/default: every recorder log is empty after the default run" "" "$(tw_logs)"
  tw_run "$LANE" --warranted
  want "tripwire/warranted: the tracker-contract twin ran, rc 2 as the row expects (the leg is not vacuous)" "^  OK    twin  *tracker-contract tracker-contract\\.sh --conf "
  want "tripwire/warranted: and so did the witness check" "^  OK    core-live  *envprobe"
  sfx "tripwire/warranted: every recorder log is empty after --warranted (no store call, no adapter call, no secret-store or network binary, no canary credential in a child)" "" "$(tw_logs)"
}
selftest_tripwire_positive() {
  tw_fx || { echo "PASS: tripwire/positive: N/A - no kit tree to take the real twin row from"; return 0; }
  # the same fixture tree, tracker-contract.sh run directly with the default conf: nothing scrubs and nothing is cut.
  ( cd "$d" && PATH="$_tw/bin:$PATH" sh conformance/tracker-contract.sh ) >/dev/null 2>&1 || :
  sfx "tripwire/positive: run unscrubbed on the fixture, tracker-contract.sh reaches the library's store call (the recorder is hit)" yes "$([ -s "$_tw/sec.log" ] && echo yes || echo no)"
  sfx "tripwire/positive: and then the adapter (the recorder is hit)" yes "$([ -s "$_tw/jira.log" ] && echo yes || echo no)"
  ( cd "$d" && KIT_TRACKER_TOKEN=canary-token sh conformance/envprobe.sh ) >/dev/null 2>&1 || :
  sfx "tripwire/positive: the witness records a canary credential when nothing scrubs it" yes "$([ -s "$_tw/env.log" ] && echo yes || echo no)"
  ( PATH="$_tw/bin:$PATH" curl --version ) >/dev/null 2>&1 || :
  sfx "tripwire/positive: a shimmed binary on PATH records its call" yes "$([ -s "$_tw/shim.log" ] && echo yes || echo no)"
}
# MUTANT: the lane without its KIT_ and JIRA_ unset must turn the tripwire red (the witness sees the canaries).
selftest_tripwire_scrub_mutant() {
  tw_fx || { echo "PASS: tripwire/mutant: N/A - no kit tree to take the real twin row from"; return 0; }
  _lm=$WORK/lane-no-kit-jira-scrub.sh
  sed -e 's/unset_pfx KIT_; //' -e '/^    unset_pfx JIRA_/d' "$LANE" > "$_lm"
  sfx "tripwire/mutant: the mutation changed the lane, kept the other unsets, and removed the JIRA_ line" "differs,1,0" \
    "$(cmp -s "$LANE" "$_lm" && echo same || echo differs),$(grep -c '^    unset_pfx GH_; unset_pfx GIT_; unset_pfx BOARD_CLAIM_; unset_pfx PREPUSH_$' "$_lm" || :),$(grep -c '^    unset_pfx JIRA_' "$_lm" || :)"
  tw_run "$_lm" --warranted
  sfx "tripwire/mutant: with the scrub dropped the witness records the canary, so the tripwire leg is RED" yes "$([ -s "$_tw/env.log" ] && echo yes || echo no)"
  : > "$_tw/env.log"; tw_run "$LANE" --warranted
  sfx "tripwire/mutant: and the real lane, run on the same fixture, leaves the witness silent (the canary was in the environment)" no "$([ -s "$_tw/env.log" ] && echo yes || echo no)"
}

# R2 (security L1): a credential-free conf that EXISTS at run time is read as a conf, so the twin is refused, named and UNVERIFIED, never run.
selftest_tripwire_conf_exists() {
  tw_fx || { echo "PASS: tripwire/conf-exists: N/A - no kit tree to take the real twin row from"; return 0; }
  # the planted conf points at the pinned host: if the twin ran, the library's store recorder and the adapter would be hit.
  cp "$d/.kit/tracker.conf" "$d/.kit/credential-free.conf"; commit_fx
  tw_run "$LANE" --warranted
  want "tripwire/conf-exists: the twin is refused by name" "^# REFUSED: twin tracker-contract names .kit/credential-free.conf as its credential-free conf, and that file exists"
  wantnot "tripwire/conf-exists: and it did not run" "^  OK    twin  *tracker-contract"
  sfx "tripwire/conf-exists: the verdict is UNVERIFIED, rc 1" "1" "$DVRC"
  want "tripwire/conf-exists: UNVERIFIED names the twin" "UNVERIFIED (twin tracker-contract: its credential-free conf"
  sfx "tripwire/conf-exists: and no recorder was hit" "" "$(tw_logs)"
  # MUTANT: the refusal removed from a lane copy -> the twin runs and the store recorder is hit, so the leg above is load-bearing.
  _lm=$WORK/lane-no-conf-refusal.sh
  sed -e '/^      if \[ -e "\$_cfp" \] || \[ -L "\$_cfp" \]; then$/s/.*/      if false; then/' "$LANE" > "$_lm"
  sfx "tripwire/conf-exists mutant: the mutation changed the lane" differs "$(cmp -s "$LANE" "$_lm" && echo same || echo differs)"
  tw_run "$_lm" --warranted
  sfx "tripwire/conf-exists mutant: without the refusal the planted conf reaches the store recorder (the leg is RED)" yes "$([ -s "$_tw/sec.log" ] && echo yes || echo no)"
}
# STANDING MUTANT: the old argv (no --conf) restored in the twin row must hit the store recorder, so the tripwire can see the regression.
selftest_tripwire_old_argv() {
  tw_fx || { echo "PASS: tripwire/old-argv: N/A - no kit tree to take the real twin row from"; return 0; }
  sed 's/tracker-contract\.sh --conf \.kit\/credential-free\.conf/tracker-contract.sh/' "$d/conformance/prepush-twins.tsv" > "$d/conformance/twins.new"
  mv "$d/conformance/twins.new" "$d/conformance/prepush-twins.tsv"; commit_fx
  tw_run "$LANE" --warranted
  sfx "tripwire/old-argv: with the old argv the twin reaches the library's store recorder" yes "$([ -s "$_tw/sec.log" ] && echo yes || echo no)"
  sfx "tripwire/old-argv: and then the adapter recorder" yes "$([ -s "$_tw/jira.log" ] && echo yes || echo no)"
}

# ===================================================================================================
# SWAS-468 — the touched-readers arm (design 2026-10-28-prepush-touched-readers-468-design.md as amended by the delta; cells TR8-TR13, TR15, LEARN).
# Every cell drives a FIXTURE repo through `--plan` (reads, never executes) or a real default run, and every cell is bound to a
# MUTANT: a sed on a COPY of the lane (the tripwire legs' idiom) that must turn the same scenario RED. A mutation that changes nothing fails its leg.
trmut() {   # trmut <name> <sed-arg…> -> TRM = a mutated copy of ${TRSRC:-$LANE}, or empty (with a FAIL) when the mutation changed nothing
  _mn=$1; shift; TRM=$WORK/lane-mut-$_mn.sh
  sed "$@" "${TRSRC:-$LANE}" > "$TRM"
  if cmp -s "${TRSRC:-$LANE}" "$TRM"; then echo "FAIL: $_mn: the mutation did not change the lane"; SF=1; TRM=""; fi
  TRSRC=""; return 0
}
selftest_touched_failclosed() {
  # the per-arm rule: no --derive output at all is UNVERIFIED (a lane copy whose derive step writes nothing)
  one_step; mkchk alpha 'exit 0'; commit_fx; mkchk gamma 'exit 0'
  _ed=$WORK/lane-emptyderive.sh
  sed 's#^  derive "\$_ci" > "\$WORK/derive.out" 2>&1 || { sed -n#  { find conformance -maxdepth 1 -type f -name "*.sh" -print > "$WORK/scripts"; : > "$WORK/derive.out"; } || { sed -n#' "$LANE" > "$_ed"
  sfx "TR9: the empty-derive lane copy differs" differs "$(cmp -s "$LANE" "$_ed" && echo same || echo differs)"
  DVOUT=$( cd "$d" && sh "$_ed" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "TR9: an empty --derive makes the arm UNVERIFIED, rc 1" 1 "$DVRC"
  want "TR9: and the verdict names it" '^PARITY-CORE: UNVERIFIED (touched-readers: no --derive output'
  TRSRC=$_ed trmut tr9c -e 's/^  if ! grep -q ..# ci-file:.* 2>\/dev\/null || \[ ! -f "\$WORK\/listing" \]; then$/  if false; then/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    wantnot "TR9 mutant: the empty-derive guard removed -> no UNVERIFIED (the cell is RED)" '^PARITY-CORE: UNVERIFIED (touched-readers'; }
}

# tr8_gate <root> — prints kit | offkit | spoofed. The marker test is off_kit (it reads the CURRENT directory, so cd);
# the anchor is the kit CI's own first line, the census liveness leg's test: no markers but the anchor present = spoofed.
tr8_gate() {
  _g=$1
  if ! ( cd "$_g" && off_kit ); then echo kit; return 0; fi
  if grep -q '^# Kit-own CI' "$_g/$CI_DEFAULT" 2>/dev/null; then echo spoofed; else echo offkit; fi
}
# tr8_noci <root> — rc 0 when the tree is off-kit AND has no default CI file (a GitLab adopter): TR8 then N/As.
# The existence test mirrors the lane's own (-e or -L), so a dangling symlink is not "no CI file".
tr8_noci() {
  _nr=$1
  [ "$(tr8_gate "$_nr")" = offkit ] || return 1
  [ -e "$_nr/$CI_DEFAULT" ] || [ -L "$_nr/$CI_DEFAULT" ] || return 0
  return 1
}
selftest_tr8_gitlab() {
  # cell 1: the refusal sentence, on a tree with .github/workflows but no ci.yml, and on a tree with no .github/ at all
  _g1=$(mkrepo); _g2=$(mkrepo); rm -r "$_g2/.github"
  for _t in "$_g1" "$_g2"; do
    DVOUT=$( cd "$_t" && unset KIT_CI_FILE && sh "$LANE" 2>&1 ) && DVRC=0 || DVRC=$?
    sfx "GL1: no default CI file and no --ci-file is rc 2" 2 "$DVRC"
    want "GL1: and it says plainly there is no GitHub Actions CI file" 'no GitHub Actions CI file'
  done
  DVOUT=$( cd "$_g1" && unset KIT_CI_FILE && sh "$LANE" --ci-file nope.yml 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "GL1: an explicit --ci-file naming nothing is rc 2" 2 "$DVRC"
  want "GL1: and it keeps today's message" 'ci-file: no such file'
  wantnot "GL1: without the new sentence" 'no GitHub Actions CI file'
  # cell 2: tr8_noci graded directly on three fixtures
  _n1=$(mktemp -d "${TMPDIR:-/tmp}/tr8n-XXXXXX"); _n2=$(mktemp -d "${TMPDIR:-/tmp}/tr8n-XXXXXX"); _n3=$(mktemp -d "${TMPDIR:-/tmp}/tr8n-XXXXXX")
  mkdir -p "$_n2/${CI_DEFAULT%/*}"; printf 'name: fx\n' > "$_n2/$CI_DEFAULT"
  mkdir -p "$_n3/docs"; : > "$_n3/docs/ROADMAP-KIT.md"
  sfx "GL2: off-kit with no CI file is yes" yes "$(tr8_noci "$_n1" && echo yes || echo no)"
  sfx "GL2: off-kit with a CI file is no" no "$(tr8_noci "$_n2" && echo yes || echo no)"
  sfx "GL2: a kit-marker tree with no CI file is no" no "$(tr8_noci "$_n3" && echo yes || echo no)"
  # MUTANTS GL1/GL3: the mutated helper's own text is extracted from a lane copy and run.
  trmut gl1 -e 's/^  \[ -e "\$_nr\/\$CI_DEFAULT" \].*$/  return 0/'
  [ -z "$TRM" ] || { sed -n '/^tr8_noci() {$/,/^}$/p' "$TRM" > "$WORK/tr8noci-a.sh"
    _res=$( . "$WORK/tr8noci-a.sh"; tr8_noci "$_n2" && echo yes || echo no )
    sfx "GL mutant M-GL1: the CI-file test removed -> off-kit with a CI file reads yes (the cell is RED)" yes "$_res"; }
  trmut gl3 -e 's/^  \[ "\$(tr8_gate "\$_nr")" = offkit \].*$/  :/'
  [ -z "$TRM" ] || { sed -n '/^tr8_noci() {$/,/^}$/p' "$TRM" > "$WORK/tr8noci-b.sh"
    _res=$( . "$WORK/tr8noci-b.sh"; tr8_noci "$_n3" && echo yes || echo no )
    sfx "GL mutant M-GL3: the off-kit test removed -> the kit-marker tree reads yes (the cell is RED)" yes "$_res"; }
  # MUTANTS GL2/GL2b: main is not selftest-only code, so the whole mutated copy runs in the fixture.
  trmut gl2 -e 's/^                \[ "\$_ci_given" -eq 1 \] || \[ -e "\$CI_DEFAULT" \].*$/                true ||/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$_g1" && unset KIT_CI_FILE && sh "$TRM" 2>&1 ) && DVRC=0 || DVRC=$?
    wantnot "GL mutant M-GL2: the default check removed -> no new sentence (the cell is RED)" 'no GitHub Actions CI file'
    sfx "GL mutant M-GL2: and it still stops with rc 2" 2 "$DVRC"
    want "GL mutant M-GL2: and it reaches resolve_ci's message" 'ci-file: no such file'; }
  trmut gl2b -e 's/_ci=\$2; _ci_given=1; shift/_ci=$2; shift/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$_g1" && unset KIT_CI_FILE && sh "$TRM" --ci-file nope.yml 2>&1 ) && DVRC=0 || DVRC=$?
    want "GL mutant M-GL2b: _ci_given never set by the flag -> the soft sentence (the cell is RED)" 'no GitHub Actions CI file'; }
}
selftest_tr8_gate() {
  _ga=$(mktemp -d "${TMPDIR:-/tmp}/tr8g-XXXXXX"); _gk=$(mktemp -d "${TMPDIR:-/tmp}/tr8g-XXXXXX"); _gs=$(mktemp -d "${TMPDIR:-/tmp}/tr8g-XXXXXX")
  for _r in "$_ga" "$_gk" "$_gs"; do mkdir -p "$_r/${CI_DEFAULT%/*}"; printf 'name: fx\n' > "$_r/$CI_DEFAULT"; done
  mkdir -p "$_gk/docs"; : > "$_gk/docs/ROADMAP-KIT.md"
  printf '# Kit-own CI - spoofed\nname: fx\n' > "$_gs/$CI_DEFAULT"
  sfx "TR8 gate: no marker and no anchor reads offkit" offkit "$(tr8_gate "$_ga")"
  sfx "TR8 gate: a kit marker reads kit" kit "$(tr8_gate "$_gk")"
  sfx "TR8 gate: no marker but the kit CI anchor reads spoofed" spoofed "$(tr8_gate "$_gs")"
  # MUTANTS: the mutated helper's own text is extracted from a lane copy and run.
  trmut tr8ga -e 's/^  if ! ( cd .* off_kit ); then echo kit; return 0; fi$/  if false; then echo kit; return 0; fi/'
  [ -z "$TRM" ] || { sed -n '/^tr8_gate() {$/,/^}$/p' "$TRM" > "$WORK/tr8gate-a.sh"
    _res=$( . "$WORK/tr8gate-a.sh"; tr8_gate "$_gk" )
    sfx "TR8 gate mutant M-TR8a: the marker test made false -> the kit fixture no longer reads kit (the cell is RED)" differs "$([ "$_res" = kit ] && echo same || echo differs)"; }
  trmut tr8gb -e "s/^  if grep -q '^# Kit-own CI'.*\$/  echo offkit/"
  [ -z "$TRM" ] || { sed -n '/^tr8_gate() {$/,/^}$/p' "$TRM" > "$WORK/tr8gate-b.sh"
    _res=$( . "$WORK/tr8gate-b.sh"; tr8_gate "$_gs" )
    sfx "TR8 gate mutant M-TR8b: the anchor test removed -> the spoofed fixture no longer reads spoofed (the cell is RED)" differs "$([ "$_res" = spoofed ] && echo same || echo differs)"; }
}

# SWAS-909 (narrow part, SWAS-903 round): the TR8 legs used to plan against the REAL repository's HEAD~1, so what the real tree's LAST commit touched decided the answer (a last commit that touches
# agent-autonomy.sh, as a PR's merge commit does in CI, made `agent-autonomy --selftest` a core-selftest and not a touched reader, so TR8 (a) read RED). They now plan against a FIXTURE: a shallow,
# hard-link-free clone of the real tree plus ONE fixture commit that touches guard-core.sh only (the file the readers read), planned with --base <sha of HEAD~1> (the fixture commit's own diff).
# tr8_clone <dir> -> a shallow clone of the real tree at <dir>; tr8_commit <dir> <path> -> one commit appending a comment line to <path> (a shell file).
# Callers: TR8 (below) and, since SWAS-909, state/T5 (st903_times). Both helpers sit in ci-gates' TR8P-8 pin, so an edit to either reds it.
tr8_clone() { git clone -q --no-hardlinks --depth 1 "file://$KROOT" "$1" >/dev/null 2>&1; }
tr8_commit() { ( cd "$1" && printf '# tr8 fixture\n' >> "$2" && git add "$2" && git -c user.email=f@x -c user.name=f -c commit.gpgsign=false commit -qm "tr8 $2" ) >/dev/null 2>&1; }
selftest_touched_replay() {
  [ -f "$KROOT/conformance/agent-autonomy.sh" ] && [ -f "$KROOT/conformance/citation-live.sh" ] && [ -f "$KROOT/conformance/prepush-lane.sh" ] ||
    { echo "PASS: TR8: N/A - not the kit tree"; return 0; }
  _tr=$WORK/tr8a
  { tr8_clone "$_tr" && tr8_commit "$_tr" .claude/hooks/guard-core.sh; } || { echo "FAIL: TR8: the fixture clone of the real tree could not be built (a FAIL, never an N/A pass: the derived proof must not gain a vacuous branch)"; SF=1; return 0; }
  _pb=$(git -C "$_tr" rev-parse HEAD~1)   # a SHA: --base takes a closed charset [A-Za-z0-9._/-]+ and refuses `HEAD~1` (rc 2, no plan)
  DVOUT=$( cd "$_tr" && unset KIT_CI_FILE && sh "$LANE" --plan --base "$_pb" 2>&1 ) && DVRC=0 || DVRC=$?
  if tr8_noci "$_tr"; then
    sfx "TR8: a tree with no GitHub CI file refuses the plan, rc 2" 2 "$DVRC"
    want "TR8: and says there is no GitHub Actions CI file" 'no GitHub Actions CI file'
    echo "PASS: TR8: N/A - no GitHub CI file to plan from (the lane derives from .github/workflows/ci.yml only)"
    return 0
  fi
  sfx "TR8: the plan on the real tree is rc 0" 0 "$DVRC"   # the plan runs in the fixture clone of the real tree; the label is the end marker ci-gates TR8P-8 pins, so it stays; a refused --base is rc 2, which this line turns RED, so no leg below is vacuous
  [ "$DVRC" -ne 0 ] || echo "PASS: TR8: measured on this tree [M] — $(printf '%s\n' "$DVOUT" | sed -n 's/^# touched-readers: \([0-9]* candidate.*\) · budget.*$/\1/p')"
  case $(tr8_gate "$_tr") in
    kit) ;;
    offkit)   # rc 0 above is the twin-table assertion (a MALFORMED row makes --plan return 1); the greps are a belt
      wantnot "TR8 off the kit tree: no malformed twin table" '^# TWIN-TABLE MALFORMED'
      wantnot "TR8 off the kit tree: no UNVERIFIED parity verdict" '^PARITY-CORE: UNVERIFIED'
      sfx "TR8 off the kit tree: the shipped twin table is present" yes "$([ -f "$KROOT/$TWINS_REL" ] && echo yes || echo no)"
      echo "PASS: TR8 (a)-(c) and its mutant: N/A - not the kit tree (they plan kit-only CI steps: agent-autonomy --selftest, prepush-lane --census, citation-live)"
      return 0 ;;
    *) echo "FAIL: TR8: the kit markers are gone but the CI file is the kit's own (# Kit-own CI)"; SF=1; return 0 ;;
  esac
  want "TR8 (a) under an EMPTY table: S7 in agent-autonomy --selftest runs" '^  PLAN  touched-readers  *agent-autonomy --selftest '
  want "TR8 (b) under an EMPTY table: the prepush-twins census runs" '^  PLAN  touched-readers  *prepush-lane --census '
  want "TR8 (c) under an EMPTY table: citation-live runs" '^  PLAN  touched-readers  *citation-live '
  _h=$WORK/tr8home; _rc0=$(git -C "$_tr" rev-list --max-parents=0 HEAD | sed -n 1p); _sd=$_h/.cache/sparkwright/prepush/$_rc0; ( umask 077; mkdir -p "$_sd" )
  _now=$(date +%s)
  { printf 'agent-autonomy\t--selftest\t97\t2\tci\t%s\n' "$_now"; printf 'prepush-lane\t--census\t21\t2\tci\t%s\n' "$_now"
    printf 'citation-live\t\t3\t0\tci\t%s\n' "$_now"; printf 'conformance-mass-budget\t\t62\t0\tci\t%s\n' "$_now"; } > "$_sd/times.tsv"
  DVOUT=$( cd "$_tr" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base "$_pb" 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR8 (a) under the #914 table with reds30: S7 runs, in the red-history tier" '^  PLAN  touched-readers  *agent-autonomy --selftest .*\[red-history\]'
  want "TR8 (b) under the #914 table: the census runs, in the red-history tier"     '^  PLAN  touched-readers  *prepush-lane --census .*\[red-history\]'
  want "TR8 (c) under the #914 table: citation-live runs" '^  PLAN  touched-readers  *citation-live '
  wantnot "TR8 (a): and S7 is not cut short of its time (the budget is not spent on 100 cheap checks first)" '^  PLAN  touched-readers  *agent-autonomy --selftest .*CUT:'
  sfx "TR8 (a): and S7, in the red-history tier, is the first plan line" same "$(printf '%s\n' "$DVOUT" | grep '^  PLAN  touched-readers' | sed -n 1p | grep -q 'agent-autonomy --selftest' && echo same || echo differs)"
  trmut tr8a -e 's/-k1,1n -k2,2n -k3,3/-k2,2n -k3,3/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$_tr" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --plan --base "$_pb" 2>&1 ) && DVRC=0 || DVRC=$?
    sfx "TR8 mutant: fastest-first ordering -> S7 is left behind the cheap checks, no longer the first plan line (the cell is RED)" differs "$(printf '%s\n' "$DVOUT" | grep '^  PLAN  touched-readers' | sed -n 1p | grep -q 'agent-autonomy --selftest' && echo same || echo differs)"; }
  # SWAS-909: the answer must not depend on what the real tree's last commit touched. The fixture below stands for a real tree whose LAST commit touches agent-autonomy.sh (the first
  # commit); TR8's own fixture commit (the second, guard-core.sh only) is planned with --base HEAD~1, so S7 still runs. The mutant restores the old read, the real tree's last commit
  # (--base HEAD~2, a listing that includes agent-autonomy.sh): S7 is then no longer a touched reader and the same want reads RED.
  _tr2=$WORK/tr8b
  if tr8_clone "$_tr2" && tr8_commit "$_tr2" conformance/agent-autonomy.sh && tr8_commit "$_tr2" .claude/hooks/guard-core.sh; then
    _b1=$(git -C "$_tr2" rev-parse HEAD~1); _b2=$(git -C "$_tr2" rev-parse HEAD~2)   # SHAs: --base refuses `HEAD~N` (closed charset)
    DVOUT=$( cd "$_tr2" && unset KIT_CI_FILE && sh "$LANE" --plan --base "$_b1" 2>&1 ) && DVRC=0 || DVRC=$?
    sfx "TR8/909: the plan against the fixture commit's own diff runs (rc 0)" 0 "$DVRC"
    want "TR8/909: with the real tree's last commit touching agent-autonomy.sh, S7 still runs as a touched reader" '^  PLAN  touched-readers  *agent-autonomy --selftest '
    DVOUT=$( cd "$_tr2" && unset KIT_CI_FILE && sh "$LANE" --plan --base "$_b2" 2>&1 ) && DVRC=0 || DVRC=$?
    sfx "TR8/909 mutant: the old-read plan itself runs (rc 0), so the mutant is not vacuous" 0 "$DVRC"
    wantnot "TR8/909 mutant: the old read (the real tree's last commit as the listing) lists agent-autonomy.sh, so S7 is no longer a touched reader (the cell is RED)" '^  PLAN  touched-readers  *agent-autonomy --selftest '
  else
    echo "FAIL: TR8/909: the second fixture clone could not be built (a FAIL, never an N/A pass)"; SF=1
  fi
}

trtab() {   # trtab <home> <printf-rows-file-content already written to $WORK/trtab.rows> — put the rows where the lane under test looks
  _rc0=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p ); _sd=$1/.cache/sparkwright/prepush/$_rc0
  ( umask 077; mkdir -p "$_sd" ); cp "$WORK/trtab.rows" "$_sd/times.tsv"
}
selftest_touched_budget() {
  _sc=$WORK/lane-scaled-a.sh; _sb=$WORK/lane-scaled-b.sh
  sed -e 's/^TR_CEIL_MIN=120$/TR_CEIL_MIN=2/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=4/' "$LANE" > "$_sc"
  sed -e 's/^TR_CEIL_MIN=120$/TR_CEIL_MIN=10/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=4/' "$LANE" > "$_sb"
  sfx "TR-scale: the scaled lane copies differ" differs "$(cmp -s "$LANE" "$_sc" || cmp -s "$LANE" "$_sb" && echo same || echo differs)"
  # TR10 — a check killed at the ceiling is LISTED, neither FAIL nor UNVERIFIED
  mkcin 'sh conformance/slow.sh'; commit_fx; mkchk slow 'sleep 8'
  _now=$(date +%s); printf 'slow\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbh0; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sc" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10: a check killed at the local ceiling is listed CI-GRADED with the ceiling" '^CI-GRADED: slow (local ceiling hit at [0-9]* s'
  wantnot "TR10: and it is not a FAIL" '^  FAIL  '
  sfx "TR10: and the verdict is not UNVERIFIED or FAIL (rc 0)" 0 "$DVRC"
  TRSRC=$_sc trmut tr10 -e 's/if \[ "\$RUN_S" -ge "\$_cl" \]; then tr_ci/if [ "$RUN_S" -lt 0 ]; then tr_ci/'
  [ -z "$TRM" ] || { _h=$WORK/trbh0b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10 mutant: the kill read as a FAIL (the cell is RED)" '^  FAIL  touched-readers'; }
  # SWAS-930 — the verdict follows the arm's own kill, not the killed unit's rc. TR10t: a unit that traps TERM and exits 1 is killed at the ceiling and reads CI-GRADED with the standalone command.
  mkcin 'sh conformance/trapx.sh'; commit_fx; mkchk trapx 'trap "exit 1" TERM; sleep 8 & wait'
  _now=$(date +%s); printf 'trapx\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbt1; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sc" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10t: a TERM-trapping unit that exits 1 under the kill is listed CI-GRADED with the ceiling and the standalone command" '^CI-GRADED: trapx (local ceiling hit at [0-9]* s.*run it alone: sh conformance/trapx.sh'
  wantnot "TR10t: and it is not a FAIL" '^  FAIL  '
  sfx "TR10t: and the verdict is rc 0" 0 "$DVRC"
  TRSRC=$_sc trmut tr10t -e 's/ \[ ! -e "\${U_CTL:-\$WORK\/ctl}\/wd.fired" \] || _rcv=143//'
  _m10t=$TRM   # kept: the TR10z and TR10bt legs run their fixtures against this marker-blind copy too
  [ -z "$TRM" ] || { _h=$WORK/trbt1b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10t mutant: the watchdog marker no longer read, the trap's rc 1 reads FAIL (the cell is RED)" '^  FAIL  touched-readers'; }
  # TR10f: a unit that exits 1 by itself, well under the ceiling, is still a FAIL (a non-kill rc is never mapped to a ceiling).
  mkcin 'sh conformance/selfx.sh'; commit_fx; mkchk selfx 'exit 1'
  printf 'selfx\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbt2; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sc" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10f: a unit that exits 1 by itself under the ceiling still reads FAIL" '^  FAIL  touched-readers'
  wantnot "TR10f: and it is not listed CI-GRADED" '^CI-GRADED: selfx'
  # Mutant: the status is forced to a kill AND the ceiling-time guard is dropped (that guard alone also keeps a fast self-exit a FAIL, so the status line on its own stays FAIL here); the self-exit then reads CI-GRADED.
  TRSRC=$_sc trmut tr10f -e '/# SWAS-930: the arm/s/_rcv=\$RUN_RC;/_rcv=143;/' -e 's/elif \[ "\$RUN_S" -ge "\$_cl" \]; then tr_ci/elif [ "$RUN_S" -ge 0 ]; then tr_ci/'
  [ -z "$TRM" ] || { _h=$WORK/trbt2b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10f mutant: a non-kill rc mapped to a kill reads CI-GRADED, no longer FAIL (the cell is RED)" '^CI-GRADED: selfx'; }
  # TR10m: a unit that forges the watchdog marker itself and exits 1 at once is still a FAIL (the marker only counts at or past the ceiling).
  # SWAS-982: its own lane copy (now 60 s and 120 s, SWAS-988 below; the R17f idiom). A forged marker makes run_timed wait for the watchdog's first
  # one-second tick (run_timed's wd.fired test), so the unit's wall can read 2 s, which would equal a 2 s ceiling (the shared copy's 2 s ceiling) and read CI-GRADED.
  # SWAS-988: 60 s, not 5 s, so a short stall on a loaded runner cannot reach the ceiling (docs/architecture/2026-11-20-tr10m-ceiling-988-design.md).
  _sm=$WORK/lane-scaled-m.sh; sed -e 's/^TR_CEIL_MIN=120$/TR_CEIL_MIN=60/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=120/' "$LANE" > "$_sm"
  sfx "TR10m: the 60 s lane copy differs" differs "$(cmp -s "$LANE" "$_sm" && echo same || echo differs)"
  sfx "TR10m: and its ceiling is 60 s" 1 "$(grep -c -e '^TR_CEIL_MIN=60$' "$_sm" || :)"
  mkcin 'sh conformance/mfx.sh'; commit_fx; mkchk mfx ': > "$TMPDIR/../ctl/wd.fired"; exit 1'
  printf 'mfx\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbt2c; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sm" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10m: a forged marker under the ceiling still reads FAIL" '^  FAIL  touched-readers  *mfx '
  wantnot "TR10m: and it is not listed CI-GRADED" '^CI-GRADED: mfx'
  TRSRC=$_sm trmut tr10m -e 's/elif \[ "\$RUN_S" -ge "\$_cl" \]; then tr_ci/elif [ "$RUN_S" -ge 0 ]; then tr_ci/'
  [ -z "$TRM" ] || { _h=$WORK/trbt2d; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10m mutant: without the time conjunct the forged marker reads CI-GRADED (the cell is RED)" '^CI-GRADED: mfx'; }
  # TR10z: a unit that traps TERM and exits 0 under the kill did not finish: never OK.
  mkcin 'sh conformance/trap0.sh'; commit_fx; mkchk trap0 'trap "exit 0" TERM; sleep 8 & wait'
  printf 'trap0\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbt3; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sc" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10z: a TERM-trapping unit that exits 0 under the kill is listed at the ceiling" '^CI-GRADED: trap0 (local ceiling hit at [0-9]* s'
  wantnot "TR10z: and it never reads OK" '^  OK    touched-readers  *trap0 '
  [ -z "$_m10t" ] || { _h=$WORK/trbt3b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_m10t" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10z mutant: with the marker line gone the same fixture reads OK (rc 0 really happened; the marker line is what blocks it) (the cell is RED)" '^  OK    touched-readers  *trap0 '; }
  # TR10bt: a red-history TERM-trapping unit cut by the shrunk budget reads "budget spent", not FAIL.
  mkcin 'sh conformance/bt.sh'; commit_fx; mkchk bt 'trap "exit 1" TERM; sleep 8 & wait'
  printf 'bt\t\t1\t1\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbt4; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10bt: a red-history TERM-trapping unit killed by the shrunk budget is listed as budget spent" '^CI-GRADED: bt (budget spent: only 4 s of the budget was left'
  wantnot "TR10bt: and it is not a FAIL" '^  FAIL  '
  TRSRC=$_sb trmut tr10bt -e 's/ \[ ! -e "\${U_CTL:-\$WORK\/ctl}\/wd.fired" \] || _rcv=143//'
  [ -z "$TRM" ] || { _h=$WORK/trbt4b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR10bt mutant: with the marker line gone the budget-clipped trap reads FAIL (the cell is RED)" '^  FAIL  touched-readers'; }
  # TRSEED: the ci-gates --selftest seed reaches the prediction (124 s, no table); the mutant removes the seed row and the prediction falls to the 30 s unknown default.
  # The fixture is built as B8 is: the script is COMMITTED and an untracked scripts/preflight.sh is the touched path, so ci-gates --selftest is a touched READER, not the touched selftest itself.
  mkcin 'sh conformance/ci-gates.sh --selftest'; mkchk ci-gates 'exit 0'
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  : > "$WORK/trtab.rows"; _h=$WORK/trbt5; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD --plan 2>&1 ) && DVRC=0 || DVRC=$?
  want "TRSEED: ci-gates --selftest under an empty table is predicted at its seeded 124 s" '^  PLAN  touched-readers  *ci-gates --selftest  *~ 124s'
  trmut trseed -e "/^  printf 'ci-gates/d"
  [ -z "$TRM" ] || { _h=$WORK/trbt5m; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD --plan 2>&1 ) && DVRC=0 || DVRC=$?
    want "TRSEED mutant: the seed row removed -> the prediction falls to the 30 s default (the cell is RED)" '^  PLAN  touched-readers  *ci-gates --selftest  *~  30s'; }
  # TR11 — the budget is charged with MEASURED wall: a check predicted at 1 s that takes 3 s leaves too little for the next, predicted at 2 s
  mkcin 'sh conformance/ba.sh' 'sh conformance/bb.sh'; commit_fx; mkchk ba 'sleep 3'; mkchk bb 'exit 0'
  _h=$WORK/trbh; _now=$(date +%s)
  { printf 'ba\t\t1\t0\tlocal\t%s\n' "$_now"; printf 'bb\t\t2\t0\tlocal\t%s\n' "$_now"; } > "$WORK/trtab.rows"; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR11: the first check ran" '^  OK    touched-readers  *ba '
  want "TR11: the second is listed, the budget spent by the first measured 3 s (not its predicted 1 s)" '^CI-GRADED: bb (budget spent'
  _rc0=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p )
  sfx "TR-record: the measured wall of the check that ran is appended as a local row (the next run's time)" "local" "$(awk -F'\t' '$1 == "ba" && $3 + 0 >= 3 { r = $5 } END { print r }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null)"
  TRSRC=$_sb trmut tr11 -e 's/_rem=\$((_rem - RUN_S))/_rem=$((_rem - _pred))/'
  [ -z "$TRM" ] || { _h=$WORK/trbh2; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    want "TR11 mutant: charging the prediction lets the second run (the cell is RED)" '^  OK    touched-readers  *bb '; }
  # TR15 — a forged 9999 s row: a red-history check still runs; any other is LISTED, visibly
  mkcin 'sh conformance/fa.sh' 'sh conformance/fc.sh'; commit_fx; mkchk fa 'exit 0'; mkchk fc 'exit 0'
  { printf 'fa\t\t9999\t1\tlocal\t%s\n' "$_now"; printf 'fc\t\t9999\t0\tlocal\t%s\n' "$_now"; } > "$WORK/trtab.rows"; _h=$WORK/trbh3; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR15: the red-history check with a forged 9999 s row still runs, in tier 1" '^  OK    touched-readers  *fa .*\[red-history\]'
  want "TR15: the other check with a forged row is listed, visibly, with the predicted time" '^CI-GRADED: fc (budget spent: predicted 9999 s'
  TRSRC=$_sb trmut tr15 -e 's/^    if \[ "\$_tier" = 1 \]; then _go=0;/    if false; then _go=0;/'
  [ -z "$TRM" ] || { _h=$WORK/trbh4; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
    wantnot "TR15 mutant: a forged row drops the red-history check silently (the cell is RED)" '^  OK    touched-readers  *fa '; }
  # a tier-1 check cut by the budget says "budget spent", not "ceiling hit"
  mkcin 'sh conformance/sl.sh'; commit_fx; mkchk sl 'sleep 8'
  printf 'sl\t\t1\t1\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trbh6; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "TR10b: a red-history check killed by the shrunk budget is listed as budget spent" '^CI-GRADED: sl (budget spent: only 4 s of the budget was left'
  # M3: a child that edits the lane's own scratch files cannot change the run order or the table
  mkcin 'sh conformance/ma.sh' 'sh conformance/mb.sh'; commit_fx
  mkchk ma 'printf junk > "$TMPDIR/tr.ord"; printf junk > "$TMPDIR/tr.tab"; rm -f "$TMPDIR"/tr.*; exit 0'; mkchk mb 'exit 0'
  { printf 'ma\t\t1\t0\tlocal\t%s\n' "$_now"; printf 'mb\t\t2\t0\tlocal\t%s\n' "$_now"; printf '@job\tj1\t3600\t0\tci\t%s\n' "$_now"; } > "$WORK/trtab.rows"; _h=$WORK/trbh7; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "M3: after a child edits the scratch files the run order is unchanged (ma then mb, both OK)" "ma mb" "$(printf '%s\n' "$DVOUT" | sed -n 's/^  OK    touched-readers  *\(m[ab]\) .*$/\1/p' | tr '\n' ' ' | sed 's/ $//')"
  # TR9b — a refused state dir is UNVERIFIED, never a silent fallback
  _h=$WORK/trbh5; trtab "$_h"; chmod 777 "$_sd"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  chmod 700 "$_sd"
  want "TR9b: a group/world-writable state dir makes the arm UNVERIFIED" '^PARITY-CORE: UNVERIFIED (touched-readers: the state dir is refused'
  # B8 (SWAS-840, P1 of SWAS-858) — a NAMED reader: a derived check whose own script text, comment-stripped, names a listed path literally runs regardless of the 300 s fill (and of its measured time),
  # while it fits the readers cap; a check with the same 400 s row that does not name it, or names it only in a comment, is CI-graded as before
  mkci <<'YAML'
jobs:
  j1:
    steps:
      - run: sh conformance/rdr.sh --selftest
      - run: sh conformance/plain.sh
      - run: sh conformance/rdc.sh
YAML
  mkchk rdr ': scripts/preflight.sh'; mkchk plain 'exit 0'; mkchk rdc '# only a comment names scripts/preflight.sh
exit 0'
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  _now=$(date +%s); _h=$WORK/trb8
  { printf 'rdr\t--selftest\t400\t0\tlocal\t%s\n' "$_now"; printf 'plain\t\t400\t0\tlocal\t%s\n' "$_now"; printf 'rdc\t\t400\t0\tlocal\t%s\n' "$_now"; } > "$WORK/trtab.rows"; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "B8: rc 0" 0 "$DVRC"
  want "B8: a check naming the touched path runs over the 300 s fill, tagged a named reader" '^  OK    touched-readers  *rdr --selftest .*\[named reader\]'
  want "B8: a non-naming check with the same 400 s row is CI-graded, budget spent" '^CI-GRADED: plain (budget spent: predicted 400 s'
  want "B8: a check that names the path only in a comment is not a named reader" '^CI-GRADED: rdc (budget spent: predicted 400 s'
  trmut b8a -e '/# TRNAMED$/s/then _nm=1;/then _nm=0;/'
  [ -z "$TRM" ] || { _h=$WORK/trb8a; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    want "B8 mutant: with the named-reader test off the naming check is CI-graded (the cell is RED)" '^CI-GRADED: rdr --selftest (budget spent'; }
  trmut b8b -e '/# TRNAMED$/s|sed [^ ]* |cat |'
  [ -z "$TRM" ] || { _h=$WORK/trb8b; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    want "B8 mutant: with the comment-strip gone the comment-only check runs (the cell is RED)" '^  OK    touched-readers  *rdc '; }
  # B12 — --plan prints the fill and the cap, and tags the named reader
  _h=$WORK/trb12; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD --plan 2>&1 ) && DVRC=0 || DVRC=$?
  want "B12: the readers note prints the fill and the cap" '^# touched-readers: .* · budget 300s (the fill) · cap 600s \[printed\]'
  want "B12: --plan tags the named reader" '^  PLAN  touched-readers  *rdr --selftest .*\[named reader\]'
  trmut b12 -e '/# TRTAG$/d'
  [ -z "$TRM" ] || { _h=$WORK/trb12m; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD --plan 2>&1 ) || :
    wantnot "B12 mutant: with the tag dropped the plan no longer names the reader (the cell is RED)" '\[named reader\]'; }
  # B9 (errata C1) — the readers cap: a lane copy with TR_CAP=5 and a 2 s fill; two named readers recorded at 4 s each: the first runs, the second does not fit the cap left and is CI-graded
  _s9=$WORK/lane-cap5.sh; sed -e 's/^TR_CAP=600$/TR_CAP=5/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=2/' "$LANE" > "$_s9"
  sfx "B9: the cap-scaled lane copy differs" differs "$(cmp -s "$LANE" "$_s9" && echo same || echo differs)"
  mkcin 'sh conformance/rd1.sh' 'sh conformance/rd2.sh'; mkchk rd1 'sleep 2; : scripts/preflight.sh'; mkchk rd2 'sleep 2; : scripts/preflight.sh'
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  { printf 'rd1\t\t4\t0\tlocal\t%s\n' "$_now"; printf 'rd2\t\t4\t0\tlocal\t%s\n' "$_now"; } > "$WORK/trtab.rows"; _h=$WORK/trb9; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_s9" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "B9: the first named reader runs inside the cap" '^  OK    touched-readers  *rd1 .*\[named reader\]'
  want "B9: the second does not fit the cap left and is CI-graded over the cap" '^CI-GRADED: rd2 (over the 5 s readers cap: measured 4 s, [0-9]* s left \[measured\]'
  _u=$(printf '%s\n' "$DVOUT" | sed -n 's/^# touched-readers: [0-9]* run (\([0-9]*\) s.*$/\1/p')
  sfx "B9: the seconds the arm charged stay within the cap" yes "$([ "${_u:-99}" -le 5 ] && echo yes || echo no)"
  TRSRC=$_s9 trmut b9 -e '/# TRCAP$/s/if .*; then/if true; then/'
  [ -z "$TRM" ] || { _h=$WORK/trb9m; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    wantnot "B9 mutant: with the cap check removed the second reader is not held to the cap (the cell is RED)" 'over the 5 s readers cap'; }
  # B13 (review M1) — EVERY named reader takes the cap path, never the fill: a copy with a 2 s fill and a 10 s cap; a named reader recorded at 1 s that runs 3 s reads OK, tagged a named reader
  _s1=$WORK/lane-cap10.sh; sed -e 's/^TR_CAP=600$/TR_CAP=10/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=2/' "$LANE" > "$_s1"
  sfx "B13: the cap-scaled lane copy differs" differs "$(cmp -s "$LANE" "$_s1" && echo same || echo differs)"
  mkcin 'sh conformance/rdk.sh'; mkchk rdk 'sleep 3; : scripts/preflight.sh'
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  printf 'rdk\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trb13; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_s1" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "B13: the named reader runs past the 2 s fill under the cap and reads OK, tagged a named reader" '^  OK    touched-readers  *rdk .*\[named reader\]'
  wantnot "B13: and it is never read as budget spent" 'budget spent: only'
  TRSRC=$_s1 trmut b13 -e '/# TRNAMEGO$/s/if .*; then/if [ "$_go" -eq 0 ] \&\& [ "$_nm" = 1 ]; then/'
  [ -z "$TRM" ] || { _h=$WORK/trb13m; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    want "B13 mutant: with the old branch the fill cuts the named reader's ceiling (the cell is RED)" '^CI-GRADED: rdk (budget spent: only'; }
  # B14 (review m1) — a named reader killed at its ceiling leaves a floor: the next run predicts it and lists it over the cap as a floor (a copy with a 2 s fill and a 4 s cap)
  _s2=$WORK/lane-cap4.sh; sed -e 's/^TR_CAP=600$/TR_CAP=4/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=2/' "$LANE" > "$_s2"
  sfx "B14: the 4 s cap copy differs" differs "$(cmp -s "$LANE" "$_s2" && echo same || echo differs)"
  mkcin 'sh conformance/rdf.sh'; mkchk rdf 'sleep 10; : scripts/preflight.sh'
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  printf 'rdf\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trb14; trtab "$_h"
  _rc0=$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_s2" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "B14: the first run kills it at the cap and lists it as a ceiling hit" '^CI-GRADED: rdf (local ceiling hit at'
  sfx "B14: the kill leaves a floor row of ceiling + 1 s = 5, which the clamp to cap + 1 s keeps (the full cap is 4)" 5 "$(awk -F'\t' '$1 == "@reader-k" && $2 == "rdf" { print $3 }' "$_h/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null | sed -n '$p')"
  TRSRC=$_s2 trmut b14a -e '/# TRREC$/s/\[ "\$_ncf" -eq 0 \] || { _fv=/[ 1 -eq 1 ] || { _fv=/'
  [ -z "$TRM" ] || { _h2=$WORK/trb14a; trtab "$_h2"; DVOUT=$( cd "$d" && HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    sfx "B14 mutant: with the recording off no floor row is left (the cell is RED)" "" "$(awk -F'\t' '$1 == "@reader-k" { print $3 }' "$_h2/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null)"; }
  TRSRC=$_s2 trmut b14b -e '/# TRREC$/s/-le \$((TR_CAPE + 1)) \] || _fv=\$((TR_CAPE + 1));/-le 0 ] || _fv=$TR_CAPE;/'
  [ -z "$TRM" ] || { _h2=$WORK/trb14b; trtab "$_h2"; DVOUT=$( cd "$d" && HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    sfx "B14 mutant: with the old clamp to the full cap the floor is 4 and the reader would run and be killed again (the cell is RED)" 4 "$(awk -F'\t' '$1 == "@reader-k" && $2 == "rdf" { print $3 }' "$_h2/.cache/sparkwright/prepush/$_rc0/times.tsv" 2>/dev/null | sed -n '$p')"; }
  # the next runs: a fast stub (uncommitted, so the listing is unchanged), the floor the first run actually wrote (home $_h), then a floor 31 days old
  mkchk rdf ': scripts/preflight.sh'
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_s2" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "B14: the floor the kill wrote lists the reader over the cap next time, as a local floor, naming the way out" '^CI-GRADED: rdf (over the 4 s readers cap: measured >=5 s, 4 s left \[measured\]; a kill left this floor: re-run with PREPUSH_NO_CACHE=1 for one run, or delete the @reader-k row for it in times.tsv'
  { printf 'rdf\t\t1\t0\tlocal\t%s\n' "$_now"; printf '@reader-k\trdf\t5\t0\tlocal\t%s\n' "$((_now - 31 * 86400))"; } > "$WORK/trtab.rows"; _h=$WORK/trb14d; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_s2" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  wantnot "B14: a floor 31 days old no longer lists the reader over the cap" 'over the 4 s readers cap'
  want "B14: and the reader runs again" '^  OK    touched-readers  *rdf '
  TRSRC=$_s2 trmut b14c -e 's/if (\$1 == "@reader-k" && NOW - \$6 > REDS) next; //'
  [ -z "$TRM" ] || { _h2=$WORK/trb14e; trtab "$_h2"; DVOUT=$( cd "$d" && HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    want "B14 mutant: with no expiry the 31-day-old floor still lists the reader over the cap (the cell is RED)" 'over the 4 s readers cap'; }
  # B15 (security) — a clipped, non-named reader that exits 143 by itself, early, is a FAIL, never "budget spent" (the kill is read from the time, as for the ceiling)
  mkcin 'sh conformance/ex.sh'; mkchk ex 'exit 143'; commit_fx; : > "$d/x.md"
  printf 'ex\t\t1\t0\tlocal\t%s\n' "$_now" > "$WORK/trtab.rows"; _h=$WORK/trb15; trtab "$_h"
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_sb" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "B15: an early exit 143 under a clipped ceiling reads FAIL" '^  FAIL  touched-readers'
  wantnot "B15: and it is not named budget spent" 'budget spent: only'
  TRSRC=$_sb trmut b15 -e '/# TRBS$/s/ \&\& \[ "\$RUN_S" -ge "\$_cl" \]//'
  [ -z "$TRM" ] || { _h=$WORK/trb15m; trtab "$_h"; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :
    want "B15 mutant: without the time conjunct the early exit reads budget spent (the cell is RED)" '^CI-GRADED: ex (budget spent: only'; }
  # B11 — the lane's own selftest as an UNTOUCHED reader stays CI-graded, and its reason says it is long
  mkcin 'sh conformance/prepush-lane.sh --selftest'; mkchk prepush-lane 'exit 0'; commit_fx; : > "$d/x.md"
  rn "$d"
  want "B11: the lane's own selftest stays CI-graded and its reason says it is long and runs when the lane is touched" "^CI-GRADED: prepush-lane --selftest (the lane.s own selftest is long; it runs here when the lane is touched"
  wantnot "B11: and no kit timing reaches the output" "852 s"
  wantnot "B11: and no CI run id reaches the output" "43228653287"
  trmut b11 -e 's/the lane.s own selftest is long; it runs here when the lane is touched/CI binds it/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d"; wantnot "B11 mutant: with the reason text gone the line is the old reason (the cell is RED)" 'selftest is long'; }
}

selftest_touched_output() {
  mkci <<'YAML'
jobs:
  guard-delta:
    steps:
      - run: |
          git fetch
          sh conformance/alpha.sh --grade-cells
      - run: sh conformance/beta.sh; echo done
  other:
    steps:
      - run: sh conformance/alpha.sh
  third:
    steps:
      - run: sh conformance/gamma.sh
YAML
  mkchk beta 'touch ran.marker'; commit_fx; mkchk gamma 'exit 0'
  _h=$WORK/trout; _now=$(date +%s)
  { printf '@job\tguard-delta\t6368\t0\tci\t%s\n' "$_now"; printf '@job\tother\t1140\t20\tci\t%s\n' "$_now"
    printf '@job\tthird\t600\t20\tci\t%s\n' "$_now"; printf '@green\tall\t21780\t0\tci\t%s\n' "$_now"; } > "$WORK/trtab.rows"; trtab "$_h"
  _o=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --base HEAD 2>&1 ) && _r=0 || _r=$?; DVOUT=$_o
  sfx "TR12: the run is rc 0" 0 "$_r"
  sfx "TR12: a context mention is never executed" "" "$(ls "$d/ran.marker" 2>/dev/null)"
  sfx "TR12: two basename-less context steps of one job are listed ONCE" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^CI-GRADED: guard-delta' || :)"
  want "TR13: a guard-delta-shaped context prints CI-GRADED with its cost (job wall to red, job-min per red)" '^CI-GRADED: guard-delta.*~106 min to red.*~363 job-min per red'
  want "TR13: a job at 19 of 20 min prints TIMEOUT-RISK" '^TIMEOUT-RISK: other .*19.0 of 20 min'
  wantnot "TR13: a job at 10 of 20 min does not" '^TIMEOUT-RISK: third '
  want "TR12: the paste block is headed" '^CI-ONLY (paste into the PR):'
  trmut tr12 -e 's/\*"\$NL\$_job\$NL"\*) ;;/__never__) ;;/'
  [ -z "$TRM" ] || { _o=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :; DVOUT=$_o
    sfx "TR12 mutant: duplicate rows per job (the cell is RED)" 2 "$(printf '%s\n' "$DVOUT" | grep -c '^CI-GRADED: guard-delta' || :)"; }
  trmut tr13a -e 's/\[ \$((L_SEC \* 100)) -ge /[ $((L_SEC * 100)) -lt /'
  [ -z "$TRM" ] || { _o=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :; DVOUT=$_o
    want "TR13 mutant: the threshold inverted -> the calm job is flagged (the cell is RED)" '^TIMEOUT-RISK: third '; }
  trmut tr13b -e 's/^  while IFS= read -r _cx; do$/  while false; do/'
  [ -z "$TRM" ] || { _o=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$TRM" --base HEAD 2>&1 ) || :; DVOUT=$_o
    wantnot "TR13 mutant: the context listing dropped (the cell is RED)" '^CI-GRADED: guard-delta'; }
}

selftest_touched_refresh() {
  mkci <<'YAML'
jobs:
  job-a:
    timeout-minutes: 20
    steps:
      - name: My step
        run: sh conformance/alpha.sh
      - name: Other step
        run: sh conformance/beta.sh
YAML
  commit_fx; _g=$WORK/fakegh; mkdir -p "$_g"
  cat > "$_g/gh" <<'GH'
#!/bin/sh
case "$*" in
  *status=failure*) printf '333\t%s\n' "$(date +%s)" ;;
  *event=push*) echo 111 ;;
  *event=pull_request*) echo 222 ;;
  *runs/333/*) printf 'Other step\n' ;;
  *runs/111/*'.steps[]'*) printf 'job-a\tMy step\t97\n' ;;
  *runs/111/*) printf 'job-a\t1140\n' ;;
  *runs/222/*) printf 'job-a\t21780\n' ;;
esac
GH
  chmod 755 "$_g/gh"; _h=$WORK/trref
  DVOUT=$( cd "$d" && PATH=$_g:$PATH HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --refresh-times 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "refresh: rc 0" 0 "$DVRC"
  _rc0=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p ); _t=$_h/.cache/sparkwright/prepush/$_rc0/times.tsv
  sfx "refresh: the step row carries the CI wall" "alpha		97	0	ci" "$(awk -F'\t' '$1=="alpha" { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$_t" 2>/dev/null)"
  sfx "refresh: a failed step becomes a RED row (count, source red) for its invocation, mapped by step name" "beta		0	1	red" "$(awk -F'\t' '$1=="beta" { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$_t" 2>/dev/null)"
  # the red history LEARNS: beta had no red row and no seed, and is now tier 1; alpha is not
  : > "$d/x.md"      # untracked = in the listing, so the plan has something to order
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "LEARN: a check with no prior red row that failed once in CI is in tier 1 (red-history)" '^  PLAN  touched-readers  *beta .*\[red-history\]'
  want "LEARN: and the check that never failed is not" '^  PLAN  touched-readers  *alpha .*\[measured\]'
  trmut learn -e 's/^  while IFS="\$TAB" read -r _bid _bts <&7; do$/  while false; do/'
  [ -z "$TRM" ] || { _h2=$WORK/trref2; DVOUT=$( cd "$d" && PATH=$_g:$PATH HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$TRM" --refresh-times 2>&1 ) || :
    DVOUT=$( cd "$d" && HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base HEAD 2>&1 ) || :
    wantnot "LEARN mutant: the failed-job ingestion dropped -> beta stays measured (the cell is RED)" '^  PLAN  touched-readers  *beta .*\[red-history\]'; }
  trmut learn2 -e 's/if (nm in fails) print/if (0) print/'
  [ -z "$TRM" ] || { _h2=$WORK/trref3; DVOUT=$( cd "$d" && PATH=$_g:$PATH HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$TRM" --refresh-times 2>&1 ) || :
    DVOUT=$( cd "$d" && HOME=$_h2 PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base HEAD 2>&1 ) || :
    wantnot "LEARN mutant 2: the failed step never becomes a red row -> beta stays measured (the cell is RED)" '^  PLAN  touched-readers  *beta .*\[red-history\]'; }
  # AGEING: a red row older than 30 days is not tier 1; a fresh one is
  _h3=$WORK/trage; _old=$(( $(date +%s) - 31 * 86400 )); _new=$(( $(date +%s) - 29 * 86400 ))
  printf 'beta\t\t0\t3\tred\t%s\n' "$_old" > "$WORK/trtab.rows"; trtab "$_h3"
  DVOUT=$( cd "$d" && HOME=$_h3 PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base HEAD 2>&1 ) || :
  want "AGE: a red row 31 days old is not tier 1" '^  PLAN  touched-readers  *beta .*\[measured\]'
  printf 'beta\t\t0\t3\tred\t%s\n' "$_new" > "$WORK/trtab.rows"; trtab "$_h3"
  DVOUT=$( cd "$d" && HOME=$_h3 PREPUSH_NO_CACHE=0 sh "$LANE" --plan --base HEAD 2>&1 ) || :
  want "AGE: and one 29 days old is" '^  PLAN  touched-readers  *beta .*\[red-history\]'
  printf 'beta\t\t0\t3\tred\t%s\n' "$_old" > "$WORK/trtab.rows"; trtab "$_h3"
  trmut age -e 's/NOW - \$6 <= REDS && //'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h3 PREPUSH_NO_CACHE=0 sh "$TRM" --plan --base HEAD 2>&1 ) || :
    want "AGE mutant: no age filter -> a 31-day-old red row is tier 1 (the cell is RED)" '^  PLAN  touched-readers  *beta .*\[red-history\]'; }
  # M1: a failing gh KEEPS the old rows and is rc 1 (a failure must not wipe the red history)
  _gb=$WORK/badgh; mkdir -p "$_gb"; printf '#!/bin/sh\nexit 1\n' > "$_gb/gh"; chmod 755 "$_gb/gh"
  printf 'beta\t\t0\t2\tred\t%s\n' "$(date +%s)" > "$WORK/trtab.rows"; _h4=$WORK/trkeep; trtab "$_h4"
  _t4=$_h4/.cache/sparkwright/prepush/$_rc0/times.tsv
  DVOUT=$( cd "$d" && PATH=$_gb:$PATH HOME=$_h4 PREPUSH_NO_CACHE=0 sh "$LANE" --refresh-times 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "M1: a failing gh is rc 1" 1 "$DVRC"
  sfx "M1: and the old red row is KEPT (count still 2)" "beta		0	2	red" "$(awk -F'\t' '$1=="beta" { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$_t4" 2>/dev/null)"
  want "M1: and says so" '^# times: gh failed or returned nothing'
  trmut m1 -e 's/^  \[ "\$_gf" -eq 0 \] || { note "times: gh failed.*$/  :/'
  [ -z "$TRM" ] || { trtab "$_h4"; DVOUT=$( cd "$d" && PATH=$_gb:$PATH HOME=$_h4 PREPUSH_NO_CACHE=0 sh "$TRM" --refresh-times 2>&1 ) && DVRC=0 || DVRC=$?
    sfx "M1 mutant: the guard dropped -> the failure wipes the red row and exits 0 (the cell is RED)" "0|" "$DVRC|$(awk -F'\t' '$1=="beta" { print $4 }' "$_t4" 2>/dev/null)"; }
  sfx "refresh: the job row carries the wall and the job's timeout-minutes" "@job	job-a	1140	20	ci" "$(awk -F'\t' '$1=="@job" { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$_t" 2>/dev/null)"
  sfx "refresh: the green row carries the job-seconds of the last green PR run" "@green	all	21780	0	ci" "$(awk -F'\t' '$1=="@green" { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$_t" 2>/dev/null)"
  DVOUT=$( cd "$d" && PATH=/usr/bin:/bin HOME=$_h PREPUSH_NO_CACHE=0 sh "$LANE" --refresh-times 2>&1 ) && DVRC=0 || DVRC=$?
  if command -v gh >/dev/null 2>&1 && [ -x /usr/bin/gh ] || [ -x /bin/gh ]; then echo "PASS: refresh: gh present at a fixed path; the no-gh note is not exercised here"
  else want "refresh: with no gh the run says so in one note" '^# times: gh not found'; fi
  # M2: a step's name applies to EVERY line inside its multi-line `run: |` block; a failed name that maps to no invocation is counted
  mkci <<'YAML'
jobs:
  job-b:
    steps:
      - name: Blk step
        run: |
          sh conformance/alpha.sh
          sh conformance/beta.sh
YAML
  commit_fx; _g2=$WORK/fakegh2; mkdir -p "$_g2"
  sed -e "s/Other step/Blk step\\\\nGhost step/" -e "s/job-a/job-b/g" -e "s/My step/Blk step/g" "$_g/gh" > "$_g2/gh"; chmod 755 "$_g2/gh"
  _h5=$WORK/trblk; DVOUT=$( cd "$d" && PATH=$_g2:$PATH HOME=$_h5 PREPUSH_NO_CACHE=0 sh "$LANE" --refresh-times 2>&1 ) && DVRC=0 || DVRC=$?
  _rc0=$( cd "$d" && git rev-list --max-parents=0 HEAD | sed -n 1p ); _t5=$_h5/.cache/sparkwright/prepush/$_rc0/times.tsv
  sfx "M2: BOTH lines of the block get the step's red row" "alpha beta" "$(awk -F'\t' '$5 == "red" { print $1 }' "$_t5" 2>/dev/null | sort | tr '\n' ' ' | sed 's/ $//')"
  want "M2: and the failed step name that maps to no invocation is counted" '1 failed step name(s) mapped to no invocation'
}

# --- SWAS-428: the ceiling kills the arm's WHOLE process group, and an interrupted lane kills its live arm ---------------------
# Every fixture arm spawns `sleep` grandchildren of a FINITE length (at most 120 s), so a cell that fails leaks for minutes at worst; each cell reaps what
# it recorded. The seams are FUNCTION OVERRIDES appended to a COPY of the lane (arm_survivors, arm_ps, kill), never environment knobs: a probe
# function below runs in that copy in place of main. A mutant is the same copy with ONE sed edit; it must turn its cell RED, for its named cause.
# lane_mut <out> <sed-script|''> [override-text] — writes the copy; prints `differs` if the sed edit changed the lane, else `same`.
lane_mut() {
  _lm_s=${LM_SRC:-$LANE}   # SWAS-868: the source is LANE (LANE_J1 inside the selftest); a pool cell sets LM_SRC=$LANE_J2 for one call, in a command substitution
  if [ -n "$2" ]; then sed -e "$2" "$_lm_s" > "$1.tmp"; else cp "$_lm_s" "$1.tmp"; fi
  if cmp -s "$_lm_s" "$1.tmp"; then _lm_r=same; else _lm_r=differs; fi
  sed '$d' "$1.tmp" > "$1"; rm -f "$1.tmp"
  [ -z "${3-}" ] || printf '%s\n' "$3" >> "$1"
  printf 'main "$@"\n' >> "$1"
  printf '%s\n' "$_lm_r"
}
# rnl <lane-copy> <repo> [args…] -> DVOUT/DVRC, like rn but through a lane copy.
rnl() { _l=$1; _r=$2; shift 2; DVOUT=$( cd "$_r" && sh "$_l" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
# has <regex> -> yes|no over DVOUT.
has() { if printf '%s\n' "$DVOUT" | grep -q -e "$1"; then echo yes; else echo no; fi; }
# k_alive <pid-file> -> how many recorded pids are still alive. k_reap <pid-file> — kill what a failed cell left (digits, > 1 only).
k_alive() {
  _ka=0; [ -f "$1" ] || { echo 0; return 0; }
  for _kq in $(cat "$1"); do
    case $_kq in ''|*[!0-9]*) continue ;; esac
    if kill -0 "$_kq" 2>/dev/null; then _ka=$((_ka+1)); fi
  done
  echo "$_ka"
}
k_reap() {   # the loop variable is NOT _kp: the cells keep their own survivor in _kp across a reap (the old K6b leak)
  [ -f "$1" ] || return 0
  for _kq in $(cat "$1"); do hl_kill "$_kq" -KILL || :; done
  return 0
}
# k_stop <pid> — kill and reap a cell's own background sleeper quietly (bash would print "Killed: 9" for it).
k_stop() { { hl_kill "$1" -KILL; wait "$1"; } 2>/dev/null || :; }
# orph_fx <arm body> <budget-s> -> $d: a --slow fixture whose heavy check `alpha` runs the body with that ceiling.
orph_fx() { one_step; mkchk alpha "$1"; tw alpha heavy '' '' '' "$2" 'fixture: a ceiling-hit arm'; commit_fx; }
# the three arm shapes: a grandchild, a TERM-ignoring grandchild, a grandchild in a group of its own (all record their pids in $PWD/k.pids)
K_BODY='( sleep 100 & echo $! >> "$PWD/k.pids"; wait ) &
echo $! >> "$PWD/k.pids"
wait'
K_BODY_IGN='( trap "" TERM; sleep 100 & echo $! >> "$PWD/k.pids"; wait ) &
echo $! >> "$PWD/k.pids"
wait'
K_BODY_ESC='/usr/bin/perl -e "setpgrp(0,0); exec @ARGV" sleep 100 &
echo $! >> "$PWD/k.pids"
sleep 1
ps -o pgid= -p $! | tr -d " " > "$PWD/esc.pgid"
ps -o pgid= -p $$ | tr -d " " > "$PWD/arm.pgid"
wait'

# K1/K2/K3 (C1-C3): a ceiling hit leaves no recorded descendant alive, however it hides. M-428a/b1/b2/c each turn their cell red.
selftest_orphan_ceiling() {
  _m=$WORK/lane-428.sh
  orph_fx "$K_BODY" 2; rn "$d" --slow
  want "orphan/K1: the ceiling FAIL says the group was killed, TERM+CONT then KILL, confirmed gone" "exceeded ceiling.*process group [0-9]* + [0-9]* escaped descendant(s): TERM+CONT, confirmed gone"
  wantnot "orphan/K1: and no KILL is claimed when none fired (TERM was enough)" "exceeded ceiling.*KILL after"
  sfx "orphan/K1: a grandchild and its subshell are dead after the ceiling" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  sfx "orphan/M-428a: the mutation (signal the direct child, not the group) changed the lane" differs "$(lane_mut "$_m" 's|kill -s "\$1" -- "-\$2"|kill -s "$1" "$2"|')"
  orph_fx "$K_BODY" 2; rnl "$_m" "$d" --slow
  sfx "orphan/M-428a: signalling the direct child only leaves the grandchild alive, so K1 is RED" yes "$([ "$(k_alive "$d/k.pids")" -gt 0 ] && echo yes || echo no)"; k_reap "$d/k.pids"
  # K2: a member that ignores TERM dies on the KILL
  orph_fx "$K_BODY_IGN" 2; rn "$d" --slow
  sfx "orphan/K2: a TERM-ignoring grandchild is dead after the KILL" 0 "$(k_alive "$d/k.pids")"
  want "orphan/K2: and the FAIL line says KILL fired and confirmed gone" "exceeded ceiling.*TERM+CONT, KILL after 5 s, confirmed gone"; k_reap "$d/k.pids"
  sfx "orphan/M-428b1: the mutation (no KILL step) changed the lane" differs "$(lane_mut "$_m" 's#^    arm_sig KILL "\$_ak_g"$#    :#;s#^    for _ak_p in \$_ak_set \$_ak_ld; do arm_sigp KILL "\$_ak_p"; done$#    :#')"
  orph_fx "$K_BODY_IGN" 2; rnl "$_m" "$d" --slow
  sfx "orphan/M-428b1: with no KILL the TERM-ignorer lives, so K2 is RED" yes "$([ "$(k_alive "$d/k.pids")" -gt 0 ] && echo yes || echo no)"; k_reap "$d/k.pids"
  sfx "orphan/M-428b2: the mutation (the parent does not wait for a fired watchdog) changed the lane" differs "$(lane_mut "$_m" 's#^  if \[ -e "\$_rtc/wd.fired" \]; then wait "\$_wd" || :$#  if false; then :#')"
  orph_fx "$K_BODY_IGN" 2; rnl "$_m" "$d" --slow
  sfx "orphan/M-428b2: the parent kills the watchdog mid-grace, so the TERM-ignorer lives and K2 is RED" yes "$([ "$(k_alive "$d/k.pids")" -gt 0 ] && echo yes || echo no)"; k_reap "$d/k.pids"
  # K3: a grandchild that made its OWN group (a nested lane does exactly this) is reached by the ppid snapshot
  if [ ! -x /usr/bin/perl ]; then echo "SKIP: orphan/K3: /usr/bin/perl is absent — the escaped-group cell NOT exercised"; return 0; fi
  orph_fx "$K_BODY_ESC" 2; rn "$d" --slow
  sfx "orphan/K3: the fixture grandchild really is in a group of its own" differ "$([ "$(cat "$d/esc.pgid" 2>/dev/null)" != "$(cat "$d/arm.pgid" 2>/dev/null)" ] && echo differ || echo same)"
  sfx "orphan/K3: the escaped grandchild is dead after the ceiling" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  sfx "orphan/M-428c: the mutation (no ppid snapshot) changed the lane" differs "$(lane_mut "$_m" 's#^  _ak_s1=.*$#  _ak_s1=""#')"
  orph_fx "$K_BODY_ESC" 2; rnl "$_m" "$d" --slow
  sfx "orphan/M-428c: without the snapshot the escaped grandchild lives, so K3 is RED" yes "$([ "$(k_alive "$d/k.pids")" -gt 0 ] && echo yes || echo no)"; k_reap "$d/k.pids"
}

# K4 (C4): a survivor the confirm can see is NEVER read as confirmed gone, and the verdict is UNVERIFIED (the override is a function appended to a lane copy).
selftest_orphan_unconfirmed() {
  sleep 110 & _kp=$!
  _m=$WORK/lane-428d.sh; _ov="arm_survivors() { echo $_kp; }; ARM_GRACE_S=1; ARM_CONFIRM_S=1"
  lane_mut "$_m" '' "$_ov" > /dev/null
  orph_fx 'sleep 60' 2; rnl "$_m" "$d" --slow
  want "orphan/K4: the ceiling FAIL names the survivor and says NOT confirmed gone" "exceeded ceiling.*NOT confirmed gone: pid $_kp still alive"
  sfx "orphan/K4: a ceiling hit with a survivor reads UNVERIFIED, not FAIL" "PARITY-CORE: UNVERIFIED" "$(lastline | cut -c1-23)"
  sfx "orphan/K4: rc 1" 1 "$DVRC"
  sfx "orphan/M-428d: the mutation (hard-code confirmed gone) changed the lane" differs "$(lane_mut "$_m" 's#, NOT confirmed gone: pid \$_apl still alive#, confirmed gone#' "$_ov")"
  rnl "$_m" "$d" --slow
  sfx "orphan/M-428d: the FAIL line no longer says NOT confirmed gone, so K4 is RED" no "$(has 'exceeded ceiling.*NOT confirmed gone')"
  k_stop "$_kp"
}

# K5 (C5, design item B1): a TERM to the LANE pid ONLY (never the group) while an arm runs. The ceiling is 300 s, so the watchdog cannot be what passes it:
# within about 8 s the lane must exit 143 and the arm's group and grandchild must be gone. k5_run sets K5R to `ok` or `red: <why>`.
# k5_run <lane> [term|storm|kill] — term: one TERM to the lane pid; storm: two TERMs 0.3 s apart over a TERM-ignoring grandchild (the KILL must still happen,
# S-M2); kill: SIGKILL to the lane pid (the watchdog notices and kills the arm, R-M2). A red run names its reasons in K5R.
k5_run() {
  _mode=${2:-term}; _sig=TERM; _rcw=143; _max=8; _ign=""
  [ "$_mode" != storm ] || { _ign='trap "" TERM; '; _max=14; }
  [ "$_mode" != kill ] || { _sig=KILL; _rcw=137; }
  one_step; mkchk alpha 'echo $$ > "$PWD/arm.pid"
( '"$_ign"'sleep 110 & echo $! > "$PWD/gc.pid"; wait ) &
wait'
  commit_fx; _own=$(ps -o pgid= -p "$$" | tr -d ' ')
  ( cd "$d" && PREPUSH_CEILING_S=300 && export PREPUSH_CEILING_S && exec sh "$1" --base HEAD --warranted ) > "$WORK/k5.out" 2>&1 &
  _lp=$!; _dl=$(( $(now_s) + 25 ))
  while [ ! -s "$d/gc.pid" ] && [ "$(now_s)" -lt "$_dl" ]; do sleep 1; done
  if [ ! -s "$d/gc.pid" ]; then K5R="red: the arm never started"; hl_kill "$_lp" -KILL || :; return 0; fi
  _ap=$(cat "$d/arm.pid"); _gc=$(cat "$d/gc.pid"); _pg=$(ps -o pgid= -p "$_ap" 2>/dev/null | tr -d ' ')
  sleep 1; kill -s "$_sig" "$_lp" 2>/dev/null || :; _t0=$(now_s); _dl=$(( _t0 + 12 + _max - 8 )); K5R=""
  if [ "$_mode" = storm ]; then sleep 0.3 2>/dev/null || sleep 1; kill -s TERM "$_lp" 2>/dev/null || :; fi
  while :; do
    _ls=$(ps -o stat= -p "$_lp" 2>/dev/null | tr -d ' '); _gs=$(ps -o stat= -p "$_gc" 2>/dev/null | tr -d ' ')
    _gm=$(ps -A -o pid= -o pgid= 2>/dev/null | awk -v g="$_pg" '$2 == g { n++ } END { print n + 0 }')
    case $_ls in ''|Z*) _lgone=1 ;; *) _lgone=0 ;; esac
    case $_gs in ''|Z*) _ggone=1 ;; *) _ggone=0 ;; esac
    if [ "$_lgone" -eq 1 ] && [ "$_ggone" -eq 1 ] && [ "$_gm" -eq 0 ]; then break; fi
    [ "$(now_s)" -lt "$_dl" ] || break
    sleep 1
  done
  _el=$(( $(now_s) - _t0 ))
  [ "$_lgone" -eq 1 ] || K5R="$K5R lane-alive"
  [ "$_ggone" -eq 1 ] || K5R="$K5R grandchild-alive"
  [ "$_gm" -eq 0 ] || K5R="$K5R group-alive($_gm member(s), pgid $_pg)"
  [ "$_pg" != "$_own" ] || K5R="$K5R arm-not-in-its-own-group"
  [ "$_el" -le "$_max" ] || K5R="$K5R took-${_el}s"
  # reap what a red run left (by PID: the arm's group may be the selftest's own, and must never be signalled)
  hl_kill "$_ap" -KILL || :; hl_kill "$_gc" -KILL || :
  _dl=$(( $(now_s) + 3 ))
  while [ "$(now_s)" -lt "$_dl" ]; do
    _ls=$(ps -o stat= -p "$_lp" 2>/dev/null | tr -d ' '); case $_ls in ''|Z*) break ;; esac; sleep 1
  done
  _lrc=0; case $_ls in ''|Z*) { wait "$_lp"; } 2>/dev/null || _lrc=$? ;; *) hl_kill "$_lp" -KILL || :; { wait "$_lp"; } 2>/dev/null || :; _lrc=killed ;; esac
  [ "$_lrc" = "$_rcw" ] || K5R="$K5R lane-rc=$_lrc"
  if [ -z "$K5R" ]; then K5R=ok; else K5R="red:$K5R"; fi
}
# k5_has <regex> -> yes|no over K5R: a mutant must be red for its NAMED cause, not merely red (a run whose arm never started is red for neither).
k5_has() { if printf '%s' "$K5R" | grep -q -e "$1"; then echo yes; else echo no; fi; }
selftest_orphan_trap() {
  _m=$WORK/lane-428e.sh
  k5_run "$LANE"; sfx "orphan/K5: TERM to the lane pid alone ends the lane (rc 143) and kills the arm's group and grandchild within 8 s" ok "$K5R"
  # e1 swaps the background run for a foreground one; `SR_PID=$$` is only there so the following `wait` has a (non-child) operand and returns 127 at once, as a no-op.
  sfx "orphan/M-428e1: the mutation (scrubbed_run in the foreground again) changed the lane" differs "$(lane_mut "$_m" 's#^  scrubbed_run "\$@" & SR_PID=\$!$#  scrubbed_run "$@" || :; SR_PID=$$#')"
  k5_run "$_m"; sfx "orphan/M-428e1: with the trap deferred behind the foreground run, the lane is still alive, so K5 is RED for lane-alive" yes "$(k5_has 'lane-alive')"
  # e2 and l also drop the watchdog's lane-pid poll: with it the watchdog would rescue the arm after a second, which is the point of R-M2 but masks the trap's own kill
  sfx "orphan/M-428e2: the mutation (cleanup skips the arm kill; no lane-pid poll) changed the lane" differs "$(lane_mut "$_m" 's#^  arm_trap_kill$#  :#;/^      kill -0 "\$_lpid" 2>\/dev\/null || { arm_orphaned/d')"
  k5_run "$_m"; sfx "orphan/M-428e2: with no arm kill in the trap, the arm lives, so K5 is RED for group-alive or grandchild-alive" yes "$(k5_has 'group-alive\|grandchild-alive')"
  # S-M2: a TERM storm over a TERM-ignoring grandchild. The first handler must finish its KILL; a nested one must not abandon it.
  k5_run "$LANE" storm; sfx "orphan/K10: two TERMs 0.3 s apart still end in a KILL: lane rc 143, TERM-ignoring grandchild and group gone" ok "$K5R"
  # The trap re-entry mutant is not graded; SWAS-467 owns it. K10 above stays: a TERM storm still ends in the KILL.
  # R-M2: SIGKILL cannot be trapped, but the watchdog polls the lane pid and kills the arm when the lane alone died
  k5_run "$LANE" kill; sfx "orphan/K11: SIGKILL to the lane pid alone: the watchdog kills the arm's group within 8 s" ok "$K5R"
  sfx "orphan/M-428m: the mutation (no lane-pid poll in the watchdog) changed the lane" differs "$(lane_mut "$_m" '/^      kill -0 "\$_lpid" 2>\/dev\/null || { arm_orphaned/d')"
  k5_run "$_m" kill; sfx "orphan/M-428m: with no poll the arm runs on with a 300 s ceiling, so K11 is RED for grandchild-alive" yes "$(k5_has 'grandchild-alive')"
}

# K6/K6b (C6): an arm that exits 0 and leaves a process behind: killed and NAMED (a NOTE, not a FAIL); an unconfirmed kill is UNVERIFIED.
selftest_orphan_leftover() {
  _lb='sleep 100 & echo $! > "$PWD/k.pids"
exit 0'
  _m=$WORK/lane-428f.sh
  orph_fx "$_lb" 30; rn "$d" --slow
  sfx "orphan/K6: an arm that exits 0 is still rc 0" 0 "$DVRC"
  want "orphan/K6: the lane names the leftover and says it was killed" "^# NOTE: .* left [0-9]* process(es) in its group after exit; killed (confirmed gone)"
  sfx "orphan/K6: the leftover is dead" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  sfx "orphan/M-428f: the mutation (no post-exit check) changed the lane" differs "$(lane_mut "$_m" 's#^  if \[ "\$_grp" -eq 1 \] && arm_group_alive "\$_pid"; then#  if false; then#')"
  orph_fx "$_lb" 30; rnl "$_m" "$d" --slow
  sfx "orphan/M-428f: with no post-exit check the leftover lives, so K6 is RED" yes "$([ "$(k_alive "$d/k.pids")" -gt 0 ] && echo yes || echo no)"; k_reap "$d/k.pids"
  # K6b: the same arm with an unconfirmable kill
  sleep 110 & _kp=$!
  _ov="arm_survivors() { echo $_kp; }; ARM_GRACE_S=1; ARM_CONFIRM_S=1"
  lane_mut "$WORK/lane-428g0.sh" '' "$_ov" > /dev/null
  orph_fx "$_lb" 30; rnl "$WORK/lane-428g0.sh" "$d" --slow
  want "orphan/K6b: the NOTE says NOT confirmed gone, naming the pid" "^# NOTE: .*NOT confirmed gone: pid $_kp"
  sfx "orphan/K6b: the verdict is UNVERIFIED" "PARITY-CORE: UNVERIFIED" "$(lastline | cut -c1-23)"
  k_reap "$d/k.pids"
  sfx "orphan/M-428g: the mutation (no UNV on an unconfirmed post-exit kill) changed the lane" differs "$(lane_mut "$_m" 's#unv "\$_an_lb: leftover kill NOT confirmed gone: pid \$_apl"#:#' "$_ov")"
  orph_fx "$_lb" 30; rnl "$_m" "$d" --slow
  sfx "orphan/M-428g: without the UNV the verdict is not UNVERIFIED, so K6b is RED" no "$([ "$(lastline | cut -c1-23)" = 'PARITY-CORE: UNVERIFIED' ] && echo yes || echo no)"
  k_reap "$d/k.pids"; k_stop "$_kp"
}

# K7 (C9): with no perl the arms are not process-grouped; the lane says so ONCE, every ceiling FAIL says the tree is NOT contained, and nothing over-claims.
selftest_orphan_noperl() {
  _m=$WORK/lane-428h.sh
  sfx "orphan/K7: the fixture override (a missing perl) changed the lane" differs "$(lane_mut "$_m" 's|^ARM_PERL=.*$|ARM_PERL=/nonexistent/perl|')"
  orph_fx 'sleep 6' 2; rnl "$_m" "$d" --slow
  want "orphan/K7: the ceiling FAIL says the tree is NOT contained" "exceeded ceiling.*tree NOT contained (no /nonexistent/perl: direct child only)"
  wantnot "orphan/K7: and never claims confirmed gone" "confirmed gone"
  sfx "orphan/K7: the lane says so exactly once per run" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^# NOTE: no /nonexistent/perl: arms are not process-grouped' || :)"
  orph_fx 'sleep 100 & echo $! > "$PWD/k.pids"
exit 0' 30; rnl "$_m" "$d" --slow
  wantnot "orphan/K7: the post-exit check does not run (no leftover NOTE)" "left [0-9]* process"; k_reap "$d/k.pids"
  sfx "orphan/M-428h: the mutation (group acts left on in the fallback) changed the lane" differs "$(lane_mut "$WORK/lane-428h2.sh" 's|^ARM_PERL=.*$|ARM_PERL=/nonexistent/perl|;s#^    if \[ "\$_grp" -eq 1 \]; then ARM_NOTE=#    if true; then ARM_NOTE=#')"
  orph_fx 'sleep 6' 2; rnl "$WORK/lane-428h2.sh" "$d" --slow
  sfx "orphan/M-428h: the fallback then claims confirmed gone for a group that never existed, so K7 is RED" yes "$(has 'exceeded ceiling.*confirmed gone')"
}

# K8 (C10): a pgid that is empty, not a number, <= 1 or the lane's OWN group never reaches `kill`. The probe runs in a lane copy, with `kill` recording its calls.
probe_k8() {
  set +e
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/fx-k8-XXXXXX"); mkdir -p "$WORK/ctl"; ARM_NOTE=$WORK/ctl/kill.note; : > "$WORK/kills"; ARM_GRACE_S=1; ARM_CONFIRM_S=1
  kill() { echo "$*" >> "$WORK/kills"; }
  _own=$(ps -o pgid= -p "$$" | tr -d ' ')
  for _v in '' abc 0 1 -5 "$_own" "0$_own"; do
    rm -f "$ARM_NOTE"; _r=0; arm_kill "$_v" || _r=$?
    printf 'v=[%s] rc=%s note=[%s]\n' "$_v" "$_r" "$(sed -n 1p "$ARM_NOTE" 2>/dev/null)"
  done
  UNV=""; arm_note_apply ceiling probe > /dev/null 2>&1; printf 'unv=[%s]\n' "$UNV"
  printf '1234\n5678\n' > "$WORK/arm.pgid"; printf 'multi=[%s]\n' "$(arm_read_pgid "$WORK/arm.pgid" || echo refused)"
  printf '4242\n' > "$WORK/arm.pgid"; printf 'single=[%s]\n' "$(arm_read_pgid "$WORK/arm.pgid" || echo refused)"
  ln -s "$WORK/arm.pgid" "$WORK/arm.lnk"; printf 'link=[%s]\n' "$(arm_read_pgid "$WORK/arm.lnk" || echo refused)"
  printf 'abc\n' > "$WORK/arm.nan"; printf 'nan=[%s]\n' "$(arm_read_pgid "$WORK/arm.nan" || echo refused)"
  printf 'kills=%s\n' "$(wc -l < "$WORK/kills" | tr -d ' ')"
}
k8_check() {   # <label-prefix> -> the K8 assertions over DVOUT
  _own=$(ps -o pgid= -p "$$" | tr -d ' ')
  for _v in "" abc 0 1 -5 "$_own" "0$_own"; do want "$1: pgid [$_v] is refused" "^v=\[$_v\] rc=1 note=\[REFUSED"; done
  want "$1: a refusal sets UNV" "^unv=\[.\+\]"
  want "$1: a two-line arm.pgid file is refused" "^multi=\[refused\]$"
  want "$1: a one-line arm.pgid file is read" "^single=\[4242\]$"
  want "$1: a SYMLINKED arm.pgid file is refused" "^link=\[refused\]$"
  want "$1: a file that is not a number is refused" "^nan=\[refused\]$"
  want "$1: no signal was sent for any refused pgid" "^kills=0$"
}
selftest_orphan_guard() {
  _m=$WORK/lane-428i.sh
  lane_mut "$_m" '' 'probe_k8; exit 0' > /dev/null; DVOUT=$(sh "$_m" 2>&1) || :; k8_check "orphan/K8"
  sfx "orphan/M-428i: the mutation (drop the <= 1 test) changed the lane" differs "$(lane_mut "$_m" '/_ap_why="at most 1"/d' 'probe_k8; exit 0')"
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428i: pgid 1 is no longer refused, so K8 is RED" no "$(has '^v=\[1\] rc=1 note=\[REFUSED')"
  sfx "orphan/M-428j: the mutation (drop the own-group test) changed the lane" differs "$(lane_mut "$_m" "/_ap_why=\"the lane's own group\"/d;/the lane.s parent group/d" 'probe_k8; exit 0')"   # the probe shares its parent's group, so the parent test would still refuse: both are dropped
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428j: the lane's own pgid is no longer refused, so K8 is RED" no "$(has "^v=\[$_own\] rc=1 note=\[REFUSED")"
  # S-L1 / S-L3: the leading-zero, symlink and not-a-number guards each have a mutant that reds
  sfx "orphan/M-428n: the mutation (drop the leading-zero test) changed the lane" differs "$(lane_mut "$_m" '/_ap_why="leading zero"/d' 'probe_k8; exit 0')"
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428n: 0<own pgid> is no longer refused, so K8 is RED" no "$(has "^v=\[0$_own\] rc=1 note=\[REFUSED")"
  sfx "orphan/M-428o: the mutation (drop the symlink test) changed the lane" differs "$(lane_mut "$_m" 's#^  \[ -f "\$1" \] && \[ ! -L "\$1" \] || return 1$#  [ -f "$1" ] || return 1#' 'probe_k8; exit 0')"
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428o: a symlinked arm.pgid is now read, so K8 is RED" no "$(has '^link=\[refused\]$')"
  sfx "orphan/M-428p: the mutation (drop the not-a-number test) changed the lane" differs "$(lane_mut "$_m" "s#^  case \\\$_arp in ''|\\*\\[!0-9\\]\\*) return 1 ;; esac\$#  :#" 'probe_k8; exit 0')"
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428p: a non-numeric arm.pgid is now read, so K8 is RED" no "$(has '^nan=\[refused\]$')"
}

# K14: the group of the lane's PARENT is never signalled. The probe runs in a group of its own (perl setpgrp, then exec), so its parent's group is not its own.
probe_k8b() {
  set +e
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/fx-k14-XXXXXX"); mkdir -p "$WORK/ctl"; ARM_NOTE=$WORK/ctl/kill.note; : > "$WORK/kills"; ARM_GRACE_S=1; ARM_CONFIRM_S=1
  kill() { echo "$*" >> "$WORK/kills"; }
  _pp=$(ps -o pgid= -p "$PPID" | tr -d ' '); _own=$(ps -o pgid= -p "$$" | tr -d ' ')
  printf 'pp=[%s] own=[%s]\n' "$_pp" "$_own"
  _r=0; arm_kill "$_pp" || _r=$?
  printf 'v=[%s] rc=%s note=[%s]\n' "$_pp" "$_r" "$(sed -n 1p "$ARM_NOTE" 2>/dev/null)"
  printf 'kills=%s\n' "$(wc -l < "$WORK/kills" | tr -d ' ')"
}
selftest_orphan_parent() {
  _m=$WORK/lane-428t.sh
  if [ ! -x /usr/bin/perl ]; then echo "SKIP: orphan/K14: /usr/bin/perl is absent — the parent-group cell NOT exercised"; return 0; fi
  lane_mut "$_m" '' 'probe_k8b; exit 0' > /dev/null
  DVOUT=$(/usr/bin/perl -e 'setpgrp(0,0); exec @ARGV or exit 126' sh "$_m" 2>&1) || :
  _pp=$(printf '%s\n' "$DVOUT" | sed -n 's/^pp=\[\([0-9]*\)\] .*/\1/p'); _po=$(printf '%s\n' "$DVOUT" | sed -n 's/^pp=\[[0-9]*\] own=\[\([0-9]*\)\]$/\1/p')
  sfx "orphan/K14: the probe's own group is not its parent's (the cell is not vacuous)" differ "$([ -n "$_pp" ] && [ -n "$_po" ] && [ "$_pp" != "$_po" ] && echo differ || echo same)"
  want "orphan/K14: the parent's pgid is refused" "^v=\[$_pp\] rc=1 note=\[REFUSED"
  want "orphan/K14: and no signal was sent" "^kills=0$"
  sfx "orphan/M-428t: the mutation (drop the parent-group test) changed the lane" differs "$(lane_mut "$_m" '/the lane.s parent group/d' 'probe_k8b; exit 0')"
  DVOUT=$(/usr/bin/perl -e 'setpgrp(0,0); exec @ARGV or exit 126' sh "$_m" 2>&1) || :
  sfx "orphan/M-428t: the parent's pgid is no longer refused, so K14 is RED" no "$(has "^v=\[$_pp\] rc=1 note=\[REFUSED")"
}

# S-M1: an arm LEADER that moves itself into another group (here: the lane's own) is in no group of ours; the leader is signalled and confirmed by pid.
# R-M1: a background job starts with INT ignored and exec keeps that; the wrapper resets it, so the arm can be interrupted.
selftest_orphan_leader() {
  _m=$WORK/lane-428q.sh
  if [ ! -x /usr/bin/perl ]; then echo "SKIP: orphan/K12: /usr/bin/perl is absent — the leader and INT cells NOT exercised"; return 0; fi
  _lb='echo $$ > "$PWD/k.pids"
exec /usr/bin/perl -e "setpgrp(0,getpgrp(getppid())); sleep 12"'
  orph_fx "$_lb" 2; _t0=$(now_s); rn "$d" --slow; _el=$(( $(now_s) - _t0 ))
  sfx "orphan/K12: a leader that joined another group is killed at the ceiling (the run took under 9 s, not the arm's 12)" yes "$([ "$_el" -lt 9 ] && echo yes || echo no)"
  want "orphan/K12: and the ceiling FAIL line is there" "exceeded ceiling"
  sfx "orphan/K12: the leader is dead" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  sfx "orphan/M-428r: the mutation (the leader is not signalled by pid) changed the lane" differs "$(lane_mut "$_m" 's#^  \[ "\${2-}" != leader \] || _ak_ld=\$_ak_g$#  :#')"
  orph_fx "$_lb" 2; _t0=$(now_s); rnl "$_m" "$d" --slow; _el=$(( $(now_s) - _t0 ))
  sfx "orphan/M-428r: the leader outside any group of ours runs its 12 s, so K12 is RED" yes "$([ "$_el" -ge 9 ] && echo yes || echo no)"; k_reap "$d/k.pids"
  # R-M1: INT must not be ignored in the arm (it sends itself INT: an ignored one survives and writes the marker)
  orph_fx 'kill -s INT $$
echo ignored > "$PWD/int.out"' 30; rn "$d" --slow
  sfx "orphan/K13: an INT to the arm is not ignored (the arm died before its marker)" no "$([ -e "$d/int.out" ] && echo yes || echo no)"
  sfx "orphan/M-428s: the mutation (INT and QUIT not reset in the wrapper) changed the lane" differs "$(lane_mut "$_m" 's#\$SIG{INT}=\$SIG{QUIT}="DEFAULT"; ##')"
  orph_fx 'kill -s INT $$
echo ignored > "$PWD/int.out"' 30; rnl "$_m" "$d" --slow
  sfx "orphan/M-428s: the inherited ignore survives the exec, so the marker is written and K13 is RED" yes "$([ -e "$d/int.out" ] && echo yes || echo no)"
}

# K9 (C11): the KILL goes only to a pid still in the lineage; a first-snapshot pid that is now somebody else's is not signalled.
probe_k9() {
  set +e
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/fx-k9-XXXXXX"); mkdir -p "$WORK/ctl"; ARM_NOTE=$WORK/ctl/kill.note; ARM_GRACE_S=1; ARM_CONFIRM_S=1
  kill() { echo "$*" >> "$WORK/kills"; }
  arm_survivors() { echo 5002; }
  arm_ps() { case $1 in first) printf '5000 1 5000\n5001 5000 5000\n5002 5000 5002\n' ;; second) printf '5002 %s %s\n' "$K9PP" "$K9PG" ;; esac; }
  : > "$WORK/kills"; K9PP=777; K9PG=777; arm_kill 5000 > /dev/null 2>&1; sed 's/^/F /' "$WORK/kills"
  : > "$WORK/kills"; K9PP=5000; K9PG=5002; arm_kill 5000 > /dev/null 2>&1; sed 's/^/L /' "$WORK/kills"
}
selftest_orphan_reuse() {
  _m=$WORK/lane-428k.sh
  lane_mut "$_m" '' 'probe_k9; exit 0' > /dev/null; DVOUT=$(sh "$_m" 2>&1) || :
  want "orphan/K9: the first-snapshot pid outside the group gets the TERM" "^F -s TERM 5002$"
  want "orphan/K9: the group still gets the KILL" "^F -s KILL -- -5000$"
  wantnot "orphan/K9: a pid that is now someone else's (foreign ppid and pgid) gets NO KILL" "^F -s KILL 5002$"
  want "orphan/K9: control — the same pid, still in the lineage, DOES get the KILL" "^L -s KILL 5002$"
  sfx "orphan/M-428k: the mutation (KILL the first snapshot as-is) changed the lane" differs "$(lane_mut "$_m" 's#return (p\[x\] in in1).*$#return 1 }#' 'probe_k9; exit 0')"
  DVOUT=$(sh "$_m" 2>&1) || :
  sfx "orphan/M-428k: the reused pid is now signalled, so K9 is RED" yes "$(has '^F -s KILL 5002$')"
}

# C7: the perl wrapper takes no code from the environment. An arm reports what it can see of the three perl library names; the lane scrubs them.
selftest_orphan_perl_env() {
  _m=$WORK/lane-428c7.sh
  one_step; mkchk alpha 'printf "[%s][%s][%s]\n" "${PERL5LIB-}" "${PERLLIB-}" "${PERL_USE_UNSAFE_INC-}" > "$PWD/penv.out"'; commit_fx
  DVOUT=$( cd "$d" && PERL5LIB=/x PERLLIB=/y PERL_USE_UNSAFE_INC=1 sh "$LANE" --base HEAD --warranted 2>&1 ) || :
  sfx "orphan/C7: an arm sees none of PERL5LIB, PERLLIB, PERL_USE_UNSAFE_INC" "[][][]" "$(cat "$d/penv.out" 2>/dev/null || echo MISSING)"
  sfx "orphan/C7: the mutation (PERLLIB left out of the unset list) changed the lane" differs "$(lane_mut "$_m" 's# PERLLIB PERL_USE_UNSAFE_INC# PERL_USE_UNSAFE_INC#')"
  rm -f "$d/penv.out"; DVOUT=$( cd "$d" && PERL5LIB=/x PERLLIB=/y PERL_USE_UNSAFE_INC=1 sh "$_m" --base HEAD --warranted 2>&1 ) || :
  sfx "orphan/C7: with PERLLIB left in, an arm sees it, so the cell is RED" "[][/y][]" "$(cat "$d/penv.out" 2>/dev/null || echo MISSING)"
}

# SWAS-468: scripts/preflight.sh's case-variant cell, run as a lane arm, must not depend on WHICH sh it runs under. The cell needs `pwd -P` to keep a
# case-variant spelling, which bash does and dash (the lane's PATH shim) does not: on a case-insensitive filesystem the string-compare mutant is then equivalent.
# The cell is N/A on a case-sensitive filesystem (preflight skips there too). SWAS-487: the arms run ONLY that cell (`--selftest --selftest-cell case-variant`), not the whole
# selftest five times; the full selftest stays graded by CI's own step and by selftest-hermetic. pf_arm <preflight root> runs the cell as a lane arm: $d/pf.out, $d/pf.rc.
pf_arm() {
  one_step; mkchk alpha "o=\$PWD; cd \"$1\" && sh scripts/preflight.sh --selftest --selftest-cell case-variant > \"\$o/pf.out\" 2>&1; echo \$? > \"\$o/pf.rc\""; commit_fx
  env_rn "$d" PREPUSH_CEILING_S 900 --warranted
}
# pf_live <label> <output file>: cell mode must have RUN the cell (exactly one owns_itself [case-variant-cd] line). Without it an arm that ran nothing would read as a mutant kill (no "survived" line).
pf_live() {
  sfx "preflight/CV/live: $1 runs the case-variant cell (one owns_itself line)" 1 "$(grep -c 'owns_itself \[case-variant-cd\]' "$2" 2>/dev/null || :)"
}
# pf_copy <dir> <sed expr> -> prints differs|same: a copy of scripts/ + the hook under <dir>, its preflight.sh mutated by the expression.
pf_copy() {
  mkdir -p "$1/hooks"; cp -R "$KROOT/scripts" "$1/scripts"; cp "$KROOT/hooks/pre-push" "$1/hooks/pre-push"
  sed "$2" "$KROOT/scripts/preflight.sh" > "$1/scripts/preflight.sh"
  if cmp -s "$KROOT/scripts/preflight.sh" "$1/scripts/preflight.sh"; then echo same; else echo differs; fi
}
pf_bash_half() {   # decided by the sh on PATH, which is what preflight's probe and mutant run use (not /bin/sh)
  if [ -z "$(sh -c 'echo ${BASH_VERSION:-}' 2>/dev/null)" ]; then echo "N/A: preflight/CV: the sh on PATH is not bash ($(command -v sh 2>/dev/null || echo none)), the bash-kill half does not apply"; return 0; fi
  _brc=0; ( cd "$KROOT" && /bin/sh scripts/preflight.sh --selftest --selftest-cell case-variant ) > "$WORK/pf-bash.out" 2>&1 || _brc=$?
  sfx "preflight/CV: the preflight case-variant cell exits 0 under /bin/sh (bash)" 0 "$_brc"
  pf_live "the bash half" "$WORK/pf-bash.out"
  sfx "preflight/CV: under /bin/sh (bash) the owns-itself-string-compare mutant is still KILLED" 1 "$(grep -c '^PASS: mutant owns-itself-string-compare is killed' "$WORK/pf-bash.out" 2>/dev/null || :)"
  sfx "preflight/CV: and under /bin/sh no SKIP line and no NOTE are printed" 0 "$(grep -cE '^(SKIP owns|NOTE: preflight selftest)' "$WORK/pf-bash.out" 2>/dev/null || :)"
}
selftest_preflight_case_variant() {
  _pc=$(mktemp -d); mkdir "$_pc/ab"
  [ -d "$_pc/AB" ] || { rm -rf "$_pc"; echo "N/A: preflight/CV — this filesystem is case-sensitive, where preflight's case-variant cell skips itself"; return 0; }
  rm -rf "$_pc"; _sk='SKIP owns-itself-string-compare: this sh canonicalises case-variant pwd -P (dash); coverage WEAK here'
  _w0=$(now_s); pf_arm "$KROOT"; echo "# preflight/CV: the dash lane arm took $(( $(now_s) - _w0 )) s"
  sfx "preflight/CV: the real preflight case-variant cell exits 0 as a lane arm under the dash shim" 0 "$(cat "$d/pf.rc" 2>/dev/null || echo none)"
  pf_live "the real arm" "$d/pf.out"
  grep '^FAIL' "$d/pf.out" 2>/dev/null | sed 's/^/      /' || :
  sfx "preflight/CV: under dash the case-variant mutant is a VISIBLE SKIP line, not a PASS" 1 "$(grep -cxF "$_sk" "$d/pf.out" 2>/dev/null || :)"
  sfx "preflight/CV: and the SKIP is counted in a NOTE line before the unchanged OK line" 1 "$(grep -cxF 'NOTE: preflight selftest: 1 SKIP (coverage WEAK)' "$d/pf.out" 2>/dev/null || :)"
  pf_bash_half
  # face (a): a PATH whose sh is dash -> the half prints N/A and runs no assert
  mkdir -p "$WORK/nobash"; printf '#!/bin/sh\nexec /bin/dash "$@"\n' > "$WORK/nobash/sh"; chmod +x "$WORK/nobash/sh"; _fa=$( PATH="$WORK/nobash:$PATH"; pf_bash_half 2>&1 )
  sfx "preflight/CV/face-a: a non-bash sh on PATH prints the N/A line and runs no bash-kill assert (no PASS or FAIL)" "1,0" "$(printf '%s\n' "$_fa" | grep -c '^N/A: preflight/CV: the sh on PATH is not bash'),$(printf '%s\n' "$_fa" | grep -c '^\(PASS\|FAIL\)')"
  sfx "preflight/CV/M-cvskip: the mutation (the probe deleted: the kill always runs) changed preflight" differs "$(pf_copy "$WORK/pfmut" '/MUT-CVSKIP/s/\[ "\$_cvp" = "\$_cvc" \]/false/')"
  pf_arm "$WORK/pfmut"
  sfx "preflight/CV/M-cvskip: without the probe the mutant survives under dash, so the preflight selftest is RED" 1 "$(grep -c '^FAIL: mutant owns-itself-string-compare survived' "$d/pf.out" 2>/dev/null || :)"
  # I1 (fail-open): a probe that answers NOTHING must run the kill, not SKIP on ""="". The first copy empties the probe; the second also drops the -n guard.
  sfx "preflight/CV/M-cvempty: the mutation (the probe prints nothing) changed preflight" differs "$(pf_copy "$WORK/pfmut2" "/MUT-CVPROBE/s/sh -c '[^']*'/sh -c :/")"
  pf_arm "$WORK/pfmut2"
  pf_live "the M-cvempty arm" "$d/pf.out"
  sfx "preflight/CV/I1: an empty probe runs the kill (no SKIP line)" 0 "$(grep -cxF "$_sk" "$d/pf.out" 2>/dev/null || :)"
  sfx "preflight/CV/M-cvnonempty: the mutation (the -n guard dropped, probe empty) changed preflight" differs "$(pf_copy "$WORK/pfmut3" "/MUT-CVPROBE/s/sh -c '[^']*'/sh -c :/;/MUT-CVSKIP/s/\[ -n \"\\\$_cvp\" \] && //")"
  pf_arm "$WORK/pfmut3"
  sfx "preflight/CV/M-cvnonempty: without the guard an empty probe SKIPs (fail-open), so I1 is RED" 1 "$(grep -cxF "$_sk" "$d/pf.out" 2>/dev/null || :)"
  # SWAS-487 M-cvsel: a dispatch that runs no cell prints no owns_itself line and exits 0 with no "survived" line; only the liveness assert (pf_live) can see it.
  sfx "preflight/CV/M-cvsel: the mutation (the dispatch runs no cell) changed preflight" differs "$(pf_copy "$WORK/pfmut4" '/MUT-CVSEL/s/st_case_variant/:/')"
  pf_arm "$WORK/pfmut4"
  sfx "preflight/CV/M-cvsel: a dispatch that runs nothing leaves no owns_itself line (exit 0, no survived line), so the liveness assert is RED" 0 "$(grep -c 'owns_itself \[case-variant-cd\]' "$d/pf.out" 2>/dev/null || :)"
  echo "# preflight/CV: the whole cell (five arms, three mutant copies, M-cvsel) took $(( $(now_s) - _w0 )) s"
}

# ===================================================================================================
# SWAS-600 - a check killed by a crash signal reads UNVERIFIED, never a verdict (design 2026-10-31-dash-segv-600-design.md, errata E2 and E3).
# Fixture crash lines are built with printf from parts (no whole-line literal in this file), and every crash cell runs inside crash_cells so the group's OWN printed output can be
# rescanned for a crash line (control 7). A mutant is a lane copy (lane_mut) with ONE tagged line rewritten; its crash functions are extracted to <copy>.fn and sourced in a subshell.
crash_fns() {   # <lane copy> — its crash functions (and the two that call them) to <copy>.fn
  sed -n -e '/^crash_sig_of() {/,/^}/p' -e '/^crash_line_in() {/,/^}/p' -e '/^crash_ev_run() {/,/^}/p' -e '/^report_inv() /p' -e '/^ri_wd() /p' -e '/^ri_decide() {/,/^}/p' -e '/^ri_record() {/,/^}/p' "$1" > "$1.fn"
}
crash_scan_with() {   # <fn-file> <data-file> — that copy's crash_line_in over the data file, in a subshell; prints its rc
  # shellcheck disable=SC1090  # sources a mutant copy's extracted crash functions (the path is built at run time)
  ( . "$1"; _sc_r=0; crash_line_in "$2" || _sc_r=$?; echo "$_sc_r" )
}
crash_scan_bash() {   # <fn-file> <data-file> — the same under bash (a failed redirect on an external command is rc 1 there and rc 2 under dash); prints its rc
  WORK=$WORK bash -c '. "$1"; _sc_r=0; crash_line_in "$2" || _sc_r=$?; echo "$_sc_r"' crash "$1" "$2" 2>/dev/null
}
crash_c1() {   # control 1 - the rc evidence wins
  one_step; mkchk alpha 'kill -s SEGV $$'; commit_fx
  rn "$d" --warranted
  want "crash/1: a unit killed by SEGV reads UNVERIFIED naming the rc evidence" "^  UNVERIFIED  core-live  *alpha .*crashed (SEGV, rc 139): a crashed process is not a verdict"
  wantnot "crash/1: and never a FAIL row" "^  FAIL  "
  sfx "crash/1: the final line names the crashed unit" "PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha)" "$(lastline)"
  sfx "crash/1: rc 1" 1 "$DVRC"
  _m=$WORK/lane-600a.sh
  sfx "crash/1m: the mutation (the rc test dropped) changed the lane" differs "$(lane_mut "$_m" '/# CRRC$/s/^\( *\).*/\1:/')"
  rnl "$_m" "$d" --warranted
  wantnot "crash/1m: without the rc test no row names the rc evidence, so crash/1 has teeth" "crashed (SEGV, rc 139)"
}
crash_c2() {   # control 2 - a crash line at rc 0
  one_step; mkchk alpha 'printf "%s %s\n" Segmentation "fault: 11"'; commit_fx; rn "$d" --warranted
  want "crash/2: a crash line in a unit that exits 0 reads UNVERIFIED naming the line" "^  UNVERIFIED  core-live  *alpha .*crashed (Segmentation fault line): a crashed process is not a verdict"
  wantnot "crash/2: and never an OK row" "^  OK    core-live "
  wantnot "crash/2: an expected status adds no rc note" "unit rc="
  sfx "crash/2: the final line names the crashed unit" "PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha)" "$(lastline)"
  _m=$WORK/lane-600b.sh
  sfx "crash/2m: the mutation (the line scan dropped) changed the lane" differs "$(lane_mut "$_m" '/# CRLINE2$/s/^\( *\).*/\1_ce_r=1/')"
  rnl "$_m" "$d" --warranted
  want "crash/2m: without the scan the unit reads OK, so crash/2 has teeth" "^  OK    core-live  *alpha "
}
crash_c2p() {   # control 2, the real shape: a crashed FIRST pipeline stage exits 0 and only the parent shell's line shows it
  _p=$WORK/crash.probe; : > "$_p"
  if command -v dash >/dev/null 2>&1; then dash -c "dash -c 'kill -s SEGV \$\$' | cat" > "$_p" 2>&1 || :; fi
  _r=0; crash_line_in "$_p" || _r=$?
  if [ "$_r" -ne 0 ]; then echo "SKIP: crash/2p: this dash prints no line for a crashed first pipeline stage - the pipeline variant was NOT exercised"; return 0; fi
  one_step; mkchk alpha "sh -c 'kill -s SEGV \$\$' | cat"; commit_fx; rn "$d" --warranted
  want "crash/2p: a crashed first pipeline stage (the unit exits 0) reads UNVERIFIED by the parent shell's line" "^  UNVERIFIED  core-live  *alpha .*crashed (Segmentation fault line)"
}
crash_c2r() {   # a failing unit with a planted crash line: line-only evidence must not hide the unit's own status
  one_step; mkchk alpha 'printf "%s %s\n" Segmentation "fault: 11"; exit 3'; commit_fx; rn "$d" --warranted
  want "crash/2r: the row names the unit's own status beside the line evidence" "^  UNVERIFIED  core-live  *alpha .*crashed (Segmentation fault line): a crashed process is not a verdict; unit rc=3, expected 0"
  sfx "crash/2r: the final line names the status too" "PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha [rc 3])" "$(lastline)"
  _m=$WORK/lane-600h.sh
  sfx "crash/2rm: the mutation (the status note dropped) changed the lane" differs "$(lane_mut "$_m" '/# CRRCX$/s/^\( *\).*/\1:/')"
  rnl "$_m" "$d" --warranted
  wantnot "crash/2rm: without the note the row hides the status, so crash/2r has teeth" "unit rc=3"
}
crash_c345() {   # controls 3, 4 and 5 - the two forms, what is not a crash, and the scan that fails closed
  _qd=$WORK/cq.dash; _qb=$WORK/cq.bash; _qc=$WORK/cq.clean
  printf '%s %s\n' Segmentation 'fault: 11' > "$_qd"   # CQ3
  printf '%s: line %s: %s %s %s  %s\n' x.sh 4 123 Segmentation 'fault: 11' cmd > "$_qb"
  { printf '%s: %s\n' Terminated 15; printf '%s: %s\n' Killed 9
    printf '%s %s %s\n' 'the lane reads' Segmentation 'fault: 11 in prose'
    printf '`%s: line %s: %s %s %s  %s`\n' x.sh 4 123 Segmentation 'fault: 11' cmd
    printf '| %s | %s %s |\n' row Segmentation 'fault: 11'
    printf '  printf "x" # %s %s\n' Segmentation 'fault: 11'
    printf "'%s: line %s: %s %s %s  %s\n" x.sh 4 123 Segmentation 'fault: 11' cmd
    printf '"%s: line %s: %s %s %s  %s\n' x.sh 4 123 Segmentation 'fault: 11' cmd
    printf '| %s: line %s: %s %s %s |\n' x.sh 4 123 Segmentation 'fault: 11'
    printf '|%s: line %s: %s %s %s |\n' x.sh 4 123 Segmentation 'fault: 11'; } > "$_qc"
  _r=0; crash_line_in "$_qd" || _r=$?; sfx "crash/3: the dash form is found" 0 "$_r"
  sfx "crash/3: and its phrase is named" "Segmentation fault" "$CRASH_TXT"
  _r=0; crash_line_in "$_qb" || _r=$?; sfx "crash/3: the bash-parent form is found" 0 "$_r"
  _r=0; crash_line_in "$_qc" || _r=$?
  sfx "crash/4: Terminated, Killed, prose, a backticked line, table rows, lines led by a quote or a pipe, and a quoted source line are not crashes" 1 "$_r"
  _m=$WORK/lane-600c.sh
  for _xc in 1 2 3; do
    sfx "crash/4x$_xc: the mutation (prefix exclusion $_xc dropped) changed the lane" differs "$(lane_mut "$_m" "/# CRX$_xc\$/s/^\\( *\\).*/\\1_cl_x$_xc=/")"
    crash_fns "$_m"; sfx "crash/4x$_xc: with that exclusion dropped a line led by it reads as a crash, so crash/4 has teeth" 0 "$(crash_scan_with "$_m.fn" "$_qc")"
  done
  # crash/R1: a hit file that cannot be written is rc 2, never clean (under bash 3.2 the failed redirect alone reads rc 1)
  cp "$LANE" "$WORK/lane-600r.sh"; crash_fns "$WORK/lane-600r.sh"
  rm -rf "$WORK/crash.hit"; mkdir "$WORK/crash.hit"
  sfx "crash/R1: a hit file that cannot be written is rc 2, never clean" 2 "$(_r=0; crash_line_in "$_qd" || _r=$?; echo "$_r")"
  if command -v bash >/dev/null 2>&1; then
    sfx "crash/R1: and the same under bash" 2 "$(crash_scan_bash "$WORK/lane-600r.sh.fn" "$_qd")"
    sfx "crash/R1m: the mutation (the hit-file test dropped) changed the lane" differs "$(lane_mut "$_m" '/# CRHIT$/s/^\( *\).*/\1:/')"
    crash_fns "$_m"; sfx "crash/R1m: without the test a failed redirect reads clean under bash, so crash/R1 has teeth" 1 "$(crash_scan_bash "$_m.fn" "$_qd")"
  else echo "SKIP: crash/R1 under bash - no bash here; the bash-only half was NOT exercised"; fi
  rmdir "$WORK/crash.hit"
  sfx "crash/3m: the mutation (the bash form dropped) changed the lane" differs "$(lane_mut "$_m" '/# CRBASH$/s/^\( *\).*/\1_cl_b=NOMATCHXQ/')"
  crash_fns "$_m"; sfx "crash/3m: with the bash form dropped the bash-parent line goes unseen, so crash/3 has teeth" 1 "$(crash_scan_with "$_m.fn" "$_qb")"
  sfx "crash/4a: the mutation (TERM added to the set) changed the lane" differs "$(lane_mut "$_m" '/# CRSET$/s/(Segmentation fault|/(Terminated|Segmentation fault|/')"
  crash_fns "$_m"; sfx "crash/4a: with TERM in the set a deliberate Terminated line reads as a crash, so crash/4 has teeth" 0 "$(crash_scan_with "$_m.fn" "$_qc")"
  sfx "crash/4b: the mutation (the bash-form prefix loosened to .+) changed the lane" differs "$(lane_mut "$_m" '/# CRPRE$/s/^\( *\).*/\1_cl_pre=.+/')"
  crash_fns "$_m"; sfx "crash/4b: with the prefix loosened a quoted line reads as a crash, so crash/4 has teeth" 0 "$(crash_scan_with "$_m.fn" "$_qc")"
  # control 5: a grep that exits 2 ONLY when its pattern holds the crash set; every other call reaches the real grep
  _qs=$WORK/cq.stub; mkdir -p "$_qs"; _qg=$(command -v grep)
  printf '#!/bin/sh\nfor _a in "$@"; do\n  case $_a in\n    *Segmentation*) exit 2 ;;\n  esac\ndone\nexec %s "$@"\n' "$_qg" > "$_qs/grep"; chmod +x "$_qs/grep"
  sfx "crash/5: liveness - the stub passes any other pattern through (rc 1, not 2)" 1 "$( PATH="$_qs:$PATH"; _sr=0; grep -q zzzzz "$_qd" || _sr=$?; echo "$_sr" )"
  sfx "crash/5: a crash scan whose grep cannot run is rc 2, never clean" 2 "$( PATH="$_qs:$PATH"; _sr=0; crash_line_in "$_qd" || _sr=$?; echo "$_sr" )"
  DVOUT=$( PATH="$_qs:$PATH"; cp "$_qd" "$WORK/out"; RUN_RC=0; RUN_S=0; RAN=0; FAILS=0; CRASH=0; CRASH_LIST=""; report_inv core-live "alpha " 0 120; echo "CRASH=$CRASH LIST=$CRASH_LIST" )
  want "crash/5: a unit whose scan cannot run reads UNVERIFIED, never OK" "^  UNVERIFIED  core-live  *alpha .*crash scan could not run: no verdict is claimed"
  want "crash/5: and it is counted as a crash, with the scan-failed suffix" "^CRASH=1 LIST=alpha \[scan failed\]$"
  sfx "crash/5m: the mutation (the scan's failure read as clean) changed the lane" differs "$(lane_mut "$_m" '/# CRFAIL$/s/^\( *\)\*.*/\1*) return 1 ;;/')"
  crash_fns "$_m"
  # shellcheck disable=SC1090  # sources a mutant copy's extracted crash functions (the path is built at run time)
  DVOUT=$( PATH="$_qs:$PATH"; . "$_m.fn"; cp "$_qd" "$WORK/out"; RUN_RC=0; RUN_S=0; RAN=0; FAILS=0; CRASH=0; CRASH_LIST=""; report_inv core-live "alpha " 0 120; echo "CRASH=$CRASH LIST=$CRASH_LIST" )
  wantnot "crash/5m: with the failure read as clean a forced scan failure no longer reads UNVERIFIED, so crash/5 has teeth" "crash scan could not run"
}
crash_c6() {   # controls 6a and 6b - the crash does not cut the run, and the final line orders UNV, CRASH, FAILS
  mkcin 'sh conformance/beta.sh'; mkchk beta 'exit 0'; mkchk secret-scan-wired 'kill -s SEGV $$'; commit_fx; : > "$d/notes.txt"
  rn "$d"
  want "crash/6a: the crashed secret-scan row reads UNVERIFIED by the rc" "^  UNVERIFIED  core-secretscan .*crashed (SEGV, rc 139)"
  want "crash/6a: and the run goes on - a passing touched reader still ran" "^  OK    touched-readers  *beta "
  want "crash/6a: the final line names the crashed unit" "^PARITY-CORE: UNVERIFIED (1 unit(s) crashed: gitleaks range scan ("
  _m=$WORK/lane-600d.sh
  sfx "crash/6am: the mutation (the crash routed through unv) changed the lane" differs "$(lane_mut "$_m" '/# CRCOUNT$/s/^\( *\).*/\1unv "crashed: $2"/')"
  rnl "$_m" "$d"
  wantnot "crash/6am: through unv() the touched-readers arm is cut, so crash/6a has teeth" "^  OK    touched-readers"
  # 6b: exact final lines. A crash beside a failing unit names both; a prior UNVERIFIED reason leads; --best-effort moves the rc only
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'kill -s SEGV $$'; mkchk beta 'exit 3'; commit_fx
  rn "$d" --warranted
  sfx "crash/6b: a crash beside a failing unit - the final line names both" "PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha; plus 1 failing unit(s))" "$(lastline)"
  sfx "crash/6b: rc 1" 1 "$DVRC"
  rn "$d" --warranted --best-effort
  sfx "crash/6b: --best-effort moves the rc only" "0|PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha; plus 1 failing unit(s))" "$DVRC|$(lastline)"
  DVOUT=$( UNV="no dash: fixture"; CRASH=1; CRASH_LIST=alpha; FAILS=0; VERBOSE=0; BEST=0; RAN=1; ARGVLOG=/dev/null; verdict 2>&1 ) || :
  sfx "crash/6b: a prior UNVERIFIED reason leads the line" "PARITY-CORE: UNVERIFIED (no dash: fixture; plus 1 unit(s) crashed: alpha)" "$(lastline)"
  sfx "crash/6bm: the mutation (a failing unit outranks a crash) changed the lane" differs "$(lane_mut "$_m" '/# CRVERD$/s/"\$CRASH" -gt 0 \]/"$CRASH" -gt 0 ] \&\& [ "$FAILS" -eq 0 ]/')"
  rnl "$_m" "$d" --warranted
  sfx "crash/6bm: with FAIL outranking the crash the line reads FAIL, so crash/6b has teeth" "PARITY-CORE: FAIL" "$(lastline)"
}
crash_c8() {   # control 8 - a crash-demoted PASS is never written to the --warranted pass cache
  cfx 'printf "%s %s\n" Segmentation "fault: 11"'; cr; cr
  sfx "crash/8: a crash-demoted pass is not cached - the second run executes the check again" 2 "$(nruns)"
  wantnot "crash/8: and no SKIP row stands in for it" "^  SKIP  core-live"
  want "crash/8: the row is the crash" "^  UNVERIFIED  core-live  *alpha .*crashed (Segmentation fault line)"
  _lm8=$WORK/lane-600e.sh   # not _m: cfx owns that name
  sfx "crash/8m: the mutation (the cache guard removed) changed the lane" differs "$(lane_mut "$_lm8" '/# CRCACHE$/s/ && \[ "\$CRASH" -eq "\$_ec_c" \]//')"
  cfx 'printf "%s %s\n" Segmentation "fault: 11"'
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_lm8" --base HEAD --warranted 2>&1 ) || :; DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$_lm8" --base HEAD --warranted 2>&1 ) || :
  sfx "crash/8m: with the guard removed the crash-demoted pass is cached and the second run SKIPs, so crash/8 has teeth" 1 "$(nruns)"
}
crash_c9() {   # control 9 (the split-stderr twin) and the N/A bypass
  [ -n "$KROOT" ] && [ -f "$KROOT/conformance/backlog-lib.sh" ] || { echo "SKIP: crash/9: no backlog-lib.sh to build the twin fixture from - the cell was NOT exercised"; return 0; }
  twfx jira '' 0 0
  mkchk loop-state 'printf "%s %s\n" Segmentation "fault: 11" >&2; exit 0'; commit_fx; rn "$d"
  want "crash/9: a split-stderr twin whose crash line is on stderr alone reads UNVERIFIED" "^  UNVERIFIED  twin  *loop-state .*crashed (Segmentation fault line)"
  wantnot "crash/9: and never an OK row" "^  OK    twin  *loop-state"
  _m=$WORK/lane-600f.sh
  sfx "crash/9m: the mutation (stderr dropped from the capture) changed the lane" differs "$(lane_mut "$_m" '/# CRSPLIT$/d')"
  rnl "$_m" "$d"
  want "crash/9m: with only stdout scanned the twin reads OK, so crash/9 has teeth" "^  OK    twin  *loop-state"
  # the N/A bypass: a hosted-tracker twin at rc 1 whose only stderr is NOT ENFORCED would read N/A beside a crash line on stdout
  twfx jira '' 1 0
  mkchk loop-state 'printf "%s %s\n" Segmentation "fault: 11"; { echo "loop-state: row check NOT ENFORCED: backend x - fixture"; echo "loop-state: FAIL - h does not carry a valid Entry Declaration."; } >&2; exit 1'; commit_fx; rn "$d"
  want "crash/9b: a NOT-ENFORCED twin with a crash line on stdout reads UNVERIFIED, never N/A" "^  UNVERIFIED  twin  *loop-state .*crashed (Segmentation fault line)"
  wantnot "crash/9b: and no N/A row" "^  N/A   loop-state"
  sfx "crash/9bm: the mutation (the crash check before the N/A test removed) changed the lane" differs "$(lane_mut "$_m" '/# CRTWIN$/s/^\( *\).*/\1_tw_c=1/')"
  rnl "$_m" "$d"
  want "crash/9bm: without the check the twin reads N/A, so crash/9b has teeth" "^  N/A   loop-state"
}
crash_c11() {   # control 11 and the ceiling case
  one_step; mkchk alpha 'echo plain failure; exit 1'; commit_fx; rn "$d" --warranted
  want "crash/11: a real failure with no crash line still reads FAIL" "^  FAIL  core-live "
  wantnot "crash/11: and never a crash row" "crashed ("
  sfx "crash/11: the final line is FAIL" "PARITY-CORE: FAIL" "$(lastline)"
  one_step; mkchk alpha 'printf "%s %s\n" Segmentation "fault: 11"; sleep 5'; tw alpha heavy '' '' '' 1 'fixture: a one-second budget'; commit_fx; rn "$d" --slow
  want "crash/12: a unit over its ceiling stays a FAIL and names the crash line beside it" "^  FAIL  heavy .*exceeded ceiling.*; crash line also present (Segmentation fault)"
  sfx "crash/12: the verdict is FAIL, counted in FAILS and not in CRASH" "PARITY-CORE: FAIL" "$(lastline)"
}
crash_cells() { crash_c1; crash_c2; crash_c2p; crash_c2r; crash_c345; crash_c6; crash_c8; crash_c9; crash_c11; }
selftest_crash() {   # control 7 (errata E3): the crash cells run into a file, the file is printed, and the SAME file is rescanned
  _cq=$WORK/crash.cells
  crash_cells > "$_cq" 2>&1 || :
  cat "$_cq"
  _r=0; crash_line_in "$_cq" || _r=$?
  sfx "crash/7: the crash cells' own printed output holds no crash line" 1 "$_r"
  _n=$(grep -c '^PASS' "$_cq" || :)
  if [ "$_n" -ge 45 ]; then echo "PASS: crash/7: the rescanned output is the real one ($_n PASS lines, at least 45)"
  else echo "FAIL: crash/7: the rescanned output holds only $_n PASS lines, want at least 45 (an empty capture would pass vacuously)"; SF=1; fi
  # crash/7m: one crash cell edited (in a lane copy) to print its built crash line on a PASS - the same rescan must find it
  _m=$WORK/lane-600g.sh
  sfx "crash/7m: the mutation (a cell prints its crash line) changed the lane" differs "$(lane_mut "$_m" '/# CQ3$/s/> "\$_qd"/| tee "$_qd"/')"
  _fn=$(sed -n '/^crash_c345() {/,/^}/p' "$_m")
  ( eval "$_fn"; crash_c345 ) > "$WORK/crash.cells.m" 2>&1 || :
  _r=0; crash_line_in "$WORK/crash.cells.m" || _r=$?
  sfx "crash/7m: with one cell printing its crash line the rescan finds it, so crash/7 has teeth" 0 "$_r"
}

# SWAS-784: the run prints `# tree: <root>` after `# work root:`, naming the git toplevel it grades (it refuses nothing: grading another repo's ci.yml is its job in an adopter's own repo).
selftest_tree() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  rn "$d" --warranted
  want "tree/1: the run prints the tree it grades (the fixture's physical root)" "^# tree: $(cd "$d" && pwd -P)\$"
  _m=$WORK/lane-784.sh
  sfx "tree/1m: the mutation (the tree line dropped) changed the lane" differs "$(lane_mut "$_m" '/# TREELINE$/d')"
  rnl "$_m" "$d" --warranted
  wantnot "tree/1m: without the line no tree is named, so tree/1 has teeth" "^# tree: "
}

# ===================================================================================================
# SWAS-568 - the pre-push run log (plan docs/plans/2026-11-12-prepush-run-log-568-plan.md section 5, cells RL1-RL12; design 2026-11-12-ci-local-parity-nightly-design.md P0, errata C1).
# Every cell drives a FIXTURE repo under a PRIVATE HOME (the log has no switch: a selftest isolates it by HOME, as every leg does) and every cell is bound to a MUTANT: a sed on a COPY of the
# lane (trmut) on the `# RL...` tags in the lane's own text, which must turn the same scenario RED. The log is a measurement cache, never evidence: no cell reads it as proof of a run.
RLS_RE='^v1 start run=[0-9]+-[0-9]+ ts=[0-9]+ head=[0-9a-f]{40} base=([0-9a-f]{40}|-) row=([A-Z0-9][A-Z0-9-]{0,31}|-) mode=(default|warranted|green-on-clone|exports|slow|non-vacuity|plan) ci=(default|other) lane=[0-9]+ os=(darwin|linux|other) j=[0-9]+ free_mb=([0-9]+|-) floor_mb=[0-9]+ listing=([0-9]+|-) brule=[a-z,-]+$'
RLE_RE='^v1 end run=[0-9]+-[0-9]+ ts=[0-9]+ verdict=(OK|FAIL|UNVERIFIED|PLAN|INTERRUPTED) rc=([0-9]+|-) wall_s=([0-9]+|-) lock=(held|failed|none) lock_wait_s=([0-9]+|-) ran=[0-9]+ fails=[0-9]+ crash=[0-9]+ u=[^ ]+( trunc=[0-9]+)? jf=[0-9]+ race=[0-9]+( fk=[^ ]+)?( fktrunc=[0-9]+)?( crt=[0-9]+)?( crr=[0-9]+)?$'
rlh() { _rlh_d=$(mktemp -d "${TMPDIR:-/tmp}/fx-rlh-XXXXXX"); printf '%s\n' "$_rlh_d"; }   # a private HOME
rlf() { _rlf_r=$(git -C "$2" rev-list --max-parents=0 HEAD | sed -n 1p); printf '%s\n' "$1/.cache/sparkwright/prepush/$_rlf_r"; }   # <home> <repo> -> the state dir of that repo
rlc() { _rlc_n=$(grep -Ec -e "$2" "$1" 2>/dev/null || :); printf '%s\n' "${_rlc_n:-0}"; }   # <file> <ERE> -> how many lines match (0 when the file is absent)
rlk() { printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p" | sed -n 1p; }   # <record line> <key> -> its value
rlw() { printf '%s\n' "$(lastline)" | sed -n 's/^PARITY-CORE: \([A-Z]*\).*$/\1/p'; }   # the verdict word of the last stdout line
# rnlh <home> <lane> <repo> [args...] -> DVOUT/DVRC, a RUN through <lane> under <home>
rnlh() { _rn_h=$1; _rn_l=$2; _rn_r=$3; shift 3; DVOUT=$( cd "$_rn_r" && HOME=$_rn_h sh "$_rn_l" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
# RL1 - exactly one start and one end record per run, matching the v1 grammar, sharing one run id.
selftest_runlog_lines() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _h=$(rlh); rnh "$_h" "$d" --warranted; _lg=$(rlf "$_h" "$d")/runs.log
  sfx "runlog/RL1: a run writes exactly one start record" 1 "$(rlc "$_lg" '^v1 start ')"
  sfx "runlog/RL1: and exactly one end record" 1 "$(rlc "$_lg" '^v1 end ')"
  sfx "runlog/RL1: the start record matches the v1 grammar" 1 "$(rlc "$_lg" "$RLS_RE")"
  sfx "runlog/RL1: and the end record does" 1 "$(rlc "$_lg" "$RLE_RE")"
  sfx "runlog/RL1: both carry the same run id" 1 "$(sed -n 's/^v1 [a-z]* run=\([^ ]*\) .*$/\1/p' "$_lg" | sort -u | grep -c . || :)"
  trmut rl1 -e '/# RLSTART$/d'
  [ -z "$TRM" ] || { _h=$(rlh); rnlh "$_h" "$TRM" "$d" --warranted
    sfx "runlog/RL1 mutant: with the start call gone no record is written (the cell is RED)" 0 "$(rlc "$(rlf "$_h" "$d")/runs.log" '^v1 ')"; }
}
# RL2 - the fields: head, row, mode, the resolved base sha (never the --base text), the verdict and rc the run printed and returned.
selftest_runlog_fields() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  ( cd "$d" && git -c user.email=f@x -c user.name=f commit -q --allow-empty -m rl -m 'Kit-Row: SWAS-568' && git branch rlbase HEAD ) >/dev/null
  _hd=$(git -C "$d" rev-parse HEAD); _h=$(rlh); rnh "$_h" "$d" --warranted --base rlbase; _lg=$(rlf "$_h" "$d")/runs.log
  _s=$(grep '^v1 start ' "$_lg" | sed -n 1p); _e=$(grep '^v1 end ' "$_lg" | sed -n 1p)
  sfx "runlog/RL2: head is the fixture's HEAD" "$_hd" "$(rlk "$_s" head)"
  sfx "runlog/RL2: row is HEAD's Kit-Row trailer" SWAS-568 "$(rlk "$_s" row)"
  sfx "runlog/RL2: mode is warranted under --warranted" warranted "$(rlk "$_s" mode)"
  sfx "runlog/RL2: base is the resolved sha even when --base names a branch" "$_hd" "$(rlk "$_s" base)"
  sfx "runlog/RL2: verdict and rc equal the last stdout line and the exit status" "$(rlw)|$DVRC" "$(rlk "$_e" verdict)|$(rlk "$_e" rc)"
  trmut rl2 -e '/# RLBASE$/s/^\( *_rl_base=\).*$/\1$BASE/'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted --base rlbase
    sfx "runlog/RL2 mutant: base= taken from the --base text is not the sha (the cell is RED)" differs "$([ "$(rlk "$(grep '^v1 start ' "$(rlf "$_h2" "$d")/runs.log" | sed -n 1p)" base)" = "$_hd" ] && echo same || echo differs)"; }
  mkchk alpha 'exit 3'; commit_fx; _h=$(rlh); rnh "$_h" "$d" --warranted; _e=$(grep '^v1 end ' "$(rlf "$_h" "$d")/runs.log" | sed -n 1p)
  sfx "runlog/RL2: a failing run logs FAIL, rc 1 and one failing unit" "FAIL|1|1" "$(rlk "$_e" verdict)|$(rlk "$_e" rc)|$(rlk "$_e" fails)"
  sfx "runlog/RL2: and the verdict word is the one the run printed" "FAIL" "$(rlw)"
}
# RL3 - one unit per verdict row, and `ran` counts them.
selftest_runlog_complete() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'exit 0'; mkchk beta 'exit 3'; commit_fx
  _h=$(rlh); rnh "$_h" "$d" --warranted; _lg=$(rlf "$_h" "$d")/runs.log; _e=$(grep '^v1 end ' "$_lg" | sed -n 1p)
  _rows=$(printf '%s\n' "$DVOUT" | grep -Ec '^  (OK|FAIL|UNVERIFIED|SKIP|N/A) ' || :)
  sfx "runlog/RL3: the units listed equal the verdict rows printed" "$_rows" "$(rlk "$_e" u | tr ',' '\n' | grep -c . || :)"
  sfx "runlog/RL3: and ran counts the same invocations" "$_rows" "$(rlk "$_e" ran)"
  trmut rl3 -e '/# RLRI$/d'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted
    _e2=$(grep '^v1 end ' "$(rlf "$_h2" "$d")/runs.log" | sed -n 1p)
    sfx "runlog/RL3 mutant: with rl_u gone from report_inv the units no longer match the rows (the cell is RED)" differs "$([ "$(rlk "$_e2" u | tr ',' '\n' | grep -c . || :)" = "$_rows" ] && echo same || echo differs)"; }
}
# RL4 - a planted secret (one [a-z0-9] token, so it passes every charset) in an env var, GH_TOKEN, KIT_CI_FILE, the --base branch, HOME, the root path and a Kit-Row is never in the log.
selftest_runlog_secret() {
  _pl=zq7x3k9plantv
  one_step; mkchk alpha 'exit 0'; commit_fx
  ( cd "$d" && git -c user.email=f@x -c user.name=f commit -q --allow-empty -m rl -m "Kit-Row: $_pl" && git branch "br-$_pl" HEAD ) >/dev/null
  mv "$d" "$WORK/root-$_pl"; d=$WORK/root-$_pl; cp "$d/.github/workflows/ci.yml" "$d/.github/workflows/ci-$_pl.yml"
  _h=$WORK/h-$_pl; mkdir -p "$_h"
  DVOUT=$( cd "$d" && RLPLANT_X=$_pl GH_TOKEN=$_pl HOME=$_h sh "$LANE" --base "br-$_pl" --warranted 2>&1 ) && DVRC=0 || DVRC=$?
  want "runlog/RL4 control: the plant is on stdout (the base and tree lines)" "^# base: br-$_pl "
  want "runlog/RL4 control: and the tree line" "^# tree: .*root-$_pl\$"
  DVOUT=$( cd "$d" && RLPLANT_X=$_pl GH_TOKEN=$_pl KIT_CI_FILE=.github/workflows/ci-$_pl.yml HOME=$_h sh "$LANE" --base "br-$_pl" 2>&1 ) && DVRC=0 || DVRC=$?
  want "runlog/RL4 control: and the ci-file line" "^# ci-file: .github/workflows/ci-$_pl.yml\$"
  _sd=$(rlf "$_h" "$d")
  sfx "runlog/RL4 control: both runs wrote their records (the log exists)" 4 "$(rlc "$_sd/runs.log" '^v1 ')"
  sfx "runlog/RL4: the plant is nowhere in the log" 0 "$(cat "$_sd"/runs.log* 2>/dev/null | grep -cF -e "$_pl" || :)"
  trmut rl4a -e '/# RLLANE$/s/^.*$/  _rl_lane=$ROOT/'
  [ -z "$TRM" ] || { _h2=$WORK/h2-$_pl; mkdir -p "$_h2"; rnlh "$_h2" "$TRM" "$d"
    sfx "runlog/RL4 mutant: lane= taken from the root path leaks the plant (the cell is RED)" yes "$([ "$(cat "$(rlf "$_h2" "$d")"/runs.log* 2>/dev/null | grep -cF -e "$_pl" || :)" -gt 0 ] && echo yes || echo no)"; }
  trmut rl4b -e '/# RLROW$/s/^.*$/  _rl_row=$_rl_row0/'
  [ -z "$TRM" ] || { _h3=$WORK/h3-$_pl; mkdir -p "$_h3"; rnlh "$_h3" "$TRM" "$d"
    sfx "runlog/RL4 mutant: row= without its charset check leaks a lowercase Kit-Row (the cell is RED)" yes "$([ "$(cat "$(rlf "$_h3" "$d")"/runs.log* 2>/dev/null | grep -cF -e "$_pl" || :)" -gt 0 ] && echo yes || echo no)"; }
}
# RL5 - rotation keeps three files (the card's own 1 MB cap, scaled in a lane COPY, never a knob).
selftest_runlog_rotate() {
  _sc=$WORK/lane-rl5.sh; sed 's/^RL_CAP=1048576$/RL_CAP=300/' "$LANE" > "$_sc"
  sfx "runlog/RL5: the scaled lane copy differs" differs "$(cmp -s "$LANE" "$_sc" && echo same || echo differs)"
  one_step; mkchk alpha 'exit 0'; commit_fx; _h=$(rlh); _i=0
  while [ "$_i" -lt 4 ]; do rnlh "$_h" "$_sc" "$d"; _i=$((_i+1)); done
  _sd=$(rlf "$_h" "$d")
  sfx "runlog/RL5: the first rotated file exists" yes "$([ -f "$_sd/runs.log.1" ] && echo yes || echo no)"
  sfx "runlog/RL5: and the third" yes "$([ -f "$_sd/runs.log.3" ] && echo yes || echo no)"
  sfx "runlog/RL5: no fourth is ever made" no "$([ -e "$_sd/runs.log.4" ] && echo yes || echo no)"
  sfx "runlog/RL5: the live log stays under twice the cap" yes "$([ "$(wc -c < "$_sd/runs.log" | tr -d ' ')" -lt 600 ] && echo yes || echo no)"
  TRSRC=$_sc trmut rl5 -e '/# RLROT$/d'
  [ -z "$TRM" ] || { _h2=$(rlh); _i=0; while [ "$_i" -lt 4 ]; do rnlh "$_h2" "$TRM" "$d"; _i=$((_i+1)); done
    sfx "runlog/RL5 mutant: with the rotation gone the live log grows past twice the cap (the cell is RED)" yes "$([ "$(wc -c < "$(rlf "$_h2" "$d")/runs.log" | tr -d ' ')" -ge 600 ] && echo yes || echo no)"; }
}
# RL6 - an unsafe state dir or log turns the log off with ONE note, writes nothing through a link, and never moves the verdict or the rc; a write failure is dropped, never an unv.
selftest_runlog_unsafe() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  _h0=$(rlh); rnh "$_h0" "$d"; _cl=$(lastline); _cr=$DVRC
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd"; chmod 777 "$_sd"; rnh "$_h" "$d"
  sfx "runlog/RL6: a group/world-writable state dir leaves the verdict and the rc as they were" "$_cl|$_cr" "$(lastline)|$DVRC"
  sfx "runlog/RL6: and says so once" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^# run log: off' || :)"
  sfx "runlog/RL6: and writes nothing into it" 0 "$(ls -A "$_sd" | wc -l | tr -d ' ')"
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd"; chmod 700 "$_sd"; _tg=$WORK/rl6-target; printf 'keep\n' > "$_tg"; ln -s "$_tg" "$_sd/runs.log"; rnh "$_h" "$d"
  sfx "runlog/RL6: a symlinked log leaves the verdict and the rc as they were" "$_cl|$_cr" "$(lastline)|$DVRC"
  sfx "runlog/RL6: and nothing is written through the link" keep "$(cat "$_tg")"
  sfx "runlog/RL6: with one note" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^# run log: off' || :)"
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd/runs.log"; chmod 700 "$_sd"; rnh "$_h" "$d"
  sfx "runlog/RL6: a log that is a directory leaves the verdict and the rc as they were" "$_cl|$_cr" "$(lastline)|$DVRC"
  sfx "runlog/RL6: with one note" 1 "$(printf '%s\n' "$DVOUT" | grep -c '^# run log: off' || :)"
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd"; chmod 700 "$_sd"
  _o=$( cd "$d"; hl_owner() { echo some-other-user; }; HOME=$_h; RL_ON=1; rl_init; printf 'on=%s\n' "$RL_ON" ) || :; DVOUT=$_o
  want "runlog/RL6: a foreign-owned state dir turns the log off" "^on=0$"
  want "runlog/RL6: with the note naming the owner" "^# run log: off — the state dir is not owned by the current user"
  if [ "$(id -u)" = 0 ]; then echo "SKIP: runlog/RL6: running as root - mode 444 does not stop root, so the write-failure cell was NOT exercised"; return 0; fi
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd"; chmod 700 "$_sd"; : > "$_sd/runs.log"; chmod 444 "$_sd/runs.log"; rnh "$_h" "$d"
  sfx "runlog/RL6: a log that cannot be written leaves the verdict and the rc as they were" "$_cl|$_cr" "$(lastline)|$DVRC"
  trmut rl6 -e '/# RLWRITE$/s/|| :/|| unv "run log write failed"/'
  [ -z "$TRM" ] || { rnlh "$_h" "$TRM" "$d"
    sfx "runlog/RL6 mutant: a write failure that calls unv moves the verdict (the cell is RED)" differs "$([ "$(lastline)|$DVRC" = "$_cl|$_cr" ] && echo same || echo differs)"; }
}
# RL7 - a TERM mid-unit ends the log with INTERRUPTED; a KILL to the lane alone leaves a start with no end, which --log-report counts as incomplete.
selftest_runlog_interrupt() {
  _oh=$HOME; _h=$(rlh); HOME=$_h; export HOME; k5_run "$LANE"; HOME=$_oh; export HOME
  sfx "runlog/RL7: a TERM to the lane ends it as the orphan cell expects" ok "$K5R"
  _lg=$(rlf "$_h" "$d")/runs.log
  sfx "runlog/RL7: the interrupted run left an end record with verdict INTERRUPTED" 1 "$(rlc "$_lg" '^v1 end .* verdict=INTERRUPTED ')"
  sfx "runlog/RL7: and the record matches the grammar" 1 "$(rlc "$_lg" "$RLE_RE")"
  _h2=$(rlh); HOME=$_h2; export HOME; k5_run "$LANE" kill; HOME=$_oh; export HOME
  DVOUT=$( cd "$d" && HOME=$_h2 sh "$LANE" --log-report --base HEAD 2>&1 ) || :
  want "runlog/RL7: a KILL to the lane alone is counted by --log-report as one incomplete run" "^# runs: 1 started, 0 ended, 1 incomplete"
}
# RL8 - the sampled peak RSS: a unit holding about 64 MB reads at least 40000 KB; no process group reads `-`; the sampler line deleted reads `-`.
selftest_runlog_rss() {
  [ -x /usr/bin/perl ] || { echo "SKIP: runlog/RL8: /usr/bin/perl is absent - there is no process group, so the sampler was NOT exercised here"; return 0; }
  one_step; mkchk alpha "/usr/bin/perl -e 'my \$x = q(a) x 67108864; sleep 3'"; commit_fx
  _h=$(rlh); rnh "$_h" "$d" --warranted; _e=$(grep '^v1 end ' "$(rlf "$_h" "$d")/runs.log" | sed -n 1p)
  _kb=$(rlk "$_e" u | tr ',' '\n' | sed -n 's/^core-live:alpha:OK:[0-9]*:\([0-9-]*\)$/\1/p')
  sfx "runlog/RL8: a unit holding about 64 MB reads at least 40000 KB" yes "$([ "${_kb:--}" != - ] && [ "${_kb:-0}" -ge 40000 ] && echo yes || echo no)"
  trmut rl8 -e '/# RLRSS$/d'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted; _e2=$(grep '^v1 end ' "$(rlf "$_h2" "$d")/runs.log" | sed -n 1p)
    _kb2=$(rlk "$_e2" u | tr ',' '\n' | sed -n 's/^core-live:alpha:OK:[0-9]*:\([0-9-]*\)$/\1/p')
    sfx "runlog/RL8 mutant: with the sampler line gone the unit reads - (the cell is RED)" no "$([ "${_kb2:--}" != - ] && [ "${_kb2:-0}" -ge 40000 ] && echo yes || echo no)"; }
  trmut rl8n -e 's|^ARM_PERL=.*$|ARM_PERL=/nonexistent/perl|'
  [ -z "$TRM" ] || { _h3=$(rlh); rnlh "$_h3" "$TRM" "$d" --warranted; _e3=$(grep '^v1 end ' "$(rlf "$_h3" "$d")/runs.log" | sed -n 1p)
    sfx "runlog/RL8: with no process group the unit reads - (unavailable: no process group)" "-" "$(rlk "$_e3" u | tr ',' '\n' | sed -n 's/^core-live:alpha:OK:[0-9]*:\([0-9-]*\)$/\1/p')"; }
}
# RL9 - the battery-rule probe: one listing per clause gives its letter, docs-only gives none; clause (b) is labelled partial until P4 names the sourced and fixture paths; a run logs it from the real listing.
selftest_runlog_brule() {
  brl() { printf '%b' "$1" | battery_rule; }
  sfx "runlog/RL9: .claude/ is clause a" a "$(brl 'M\t.claude/settings.json\n')"
  sfx "runlog/RL9: hooks/ is clause a" a "$(brl 'M\thooks/pre-push\n')"
  sfx "runlog/RL9: the battery's own script is clause b, labelled partial" b-partial "$(brl 'M\tconformance/agent-autonomy.sh\n')"
  sfx "runlog/RL9: an added scripts/ file is clause c" c "$(brl 'A\tscripts/new.sh\n')"
  sfx "runlog/RL9: a deleted conformance/ file is clause c" c "$(brl 'D\tconformance/old.sh\n')"
  sfx "runlog/RL9: a mode change under scripts/ is clause c" c "$(brl 'T\tscripts/x.sh\n')"
  sfx "runlog/RL9: an edit to an existing scripts/ file is none" none "$(brl 'M\tscripts/x.sh\n')"
  sfx "runlog/RL9: .github/workflows/ is clause d" d "$(brl 'M\t.github/workflows/ci.yml\n')"
  sfx "runlog/RL9: .kit/ is clause d" d "$(brl 'M\t.kit/tracker.conf\n')"
  sfx "runlog/RL9: an empty listing is clause e" e "$(brl '')"
  sfx "runlog/RL9: a docs-only listing is none" none "$(brl 'M\tdocs/x.md\n')"
  sfx "runlog/RL9: clauses join in a fixed order" "a,c" "$(brl 'A\thooks/x\n')"
  trmut rl9 -e '/# RLCC$/s/^.*$/    # RLCC/'
  [ -z "$TRM" ] || { sed -n '/^battery_rule() {$/,/^}$/p' "$TRM" > "$WORK/rl9.fn"
    _r=$( . "$WORK/rl9.fn"; printf 'A\tscripts/new.sh\n' | battery_rule )
    sfx "runlog/RL9 mutant: with clause c dropped an added scripts/ file reads none (the cell is RED)" differs "$([ "$_r" = c ] && echo same || echo differs)"; }
  # a path holding a newline and a fake header must not drop the next real path, and must fire e (unknown fires)
  _nlr=$( printf ':100644 100644 aaa bbb M\000x\n:100644 100644 aaa bbb D\000:000000 100644 aaa bbb A\000scripts/y.sh\000' | tr '\000' '\001' | br_norm | battery_rule )
  sfx "runlog/RL9: a newline in a path fires e and the next real path is still read (c)" "c,e" "$_nlr"
  trmut rl9n -e '/# RLNL$/d'
  [ -z "$TRM" ] || { sed -n '/^br_norm() {$/,/^}$/p' "$TRM" > "$WORK/rl9n.fn"; sed -n '/^battery_rule() {$/,/^}$/p' "$TRM" >> "$WORK/rl9n.fn"
    _r=$( . "$WORK/rl9n.fn"; printf ':100644 100644 aaa bbb M\000x\n:100644 100644 aaa bbb D\000:000000 100644 aaa bbb A\000scripts/y.sh\000' | tr '\000' '\001' | br_norm | battery_rule )
    sfx "runlog/RL9 mutant: with the newline test gone the newline path no longer fires e (the cell is RED)" differs "$([ "$_r" = "c,e" ] && echo same || echo differs)"; }
  one_step; mkchk alpha 'exit 0'; commit_fx; mkdir -p "$d/hooks"; : > "$d/hooks/x"
  _h=$(rlh); rnh "$_h" "$d"; _s=$(grep '^v1 start ' "$(rlf "$_h" "$d")/runs.log" | sed -n 1p)
  sfx "runlog/RL9: a run logs the clauses of its own listing (an untracked hooks/ file is a and c)" "a,c" "$(rlk "$_s" brule)"
}
# RL10 - --log-report: the guard-touching share over the first-parent history (here 3 of 10), from local refs only (a gh stub is never called), and an empty log prints unavailable.
selftest_runlog_report() {
  d=$(mkrepo); printf 'r\n' > "$d/README"
  ( cd "$d" && git add README && git -c user.email=f@x -c user.name=f commit -qm root ) >/dev/null
  _n=0
  for _k in docs hooks docs docs hooks docs docs hooks docs; do
    _n=$((_n+1))
    case $_k in
      hooks) mkdir -p "$d/hooks"; printf '%s\n' "$_n" > "$d/hooks/pre-push"; _f=hooks/pre-push ;;
      *) mkdir -p "$d/docs"; printf '%s\n' "$_n" > "$d/docs/n$_n.md"; _f=docs/n$_n.md ;;
    esac
    ( cd "$d" && git add "$_f" && git -c user.email=f@x -c user.name=f commit -qm "c$_n" ) >/dev/null
  done
  _h=$(rlh); _gd=$WORK/gh-stub; mkdir -p "$_gd"; printf '#!/bin/sh\n: > "%s/called"\nexit 1\n' "$_gd" > "$_gd/gh"; chmod +x "$_gd/gh"
  DVOUT=$( cd "$d" && PATH="$_gd:$PATH" HOME=$_h sh "$LANE" --log-report --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "runlog/RL10: the report is rc 0" 0 "$DVRC"
  want "runlog/RL10: the guard-touching share is 3 of 10" "^# guard-touching share .*: 3/10 "
  want "runlog/RL10: the battery-rule share is 3 of 10 too (every hooks/ change fires clause a)" "^# battery-rule share .*: 3/10 "
  want "runlog/RL10: it says as of which local ref and commit" "as of local HEAD [0-9a-f]\{12\}"
  want "runlog/RL10: an empty log prints unavailable, never a zero" "^# run log: unavailable"
  sfx "runlog/RL10: and no gh call was made" no "$([ -e "$_gd/called" ] && echo yes || echo no)"
  DVOUT=$( cd "$d" && HOME=$_h sh "$LANE" --log-report 2>&1 ) && DVRC=0 || DVRC=$?
  want "runlog/RL10: a base that does not resolve locally is unavailable, with no fetch" "^# merged-PR share: unavailable: origin/main does not resolve"
}
# RL11 (selftest_no_write, above, carries the repo-untouched assertions) and RL12 - the run path never reads runs.log: a garbage log changes neither the verdict nor the rc, and --log-report skips and counts what is malformed.
selftest_runlog_unread() {
  one_step; mkchk alpha 'exit 0'; commit_fx
  _h0=$(rlh); rnh "$_h0" "$d"; _cl=$(lastline); _cr=$DVRC
  _h=$(rlh); _sd=$(rlf "$_h" "$d"); mkdir -p "$_sd"; chmod 700 "$_sd"
  { printf 'v1 start run=1-1 verdict=OK \001 $(touch %s/pwned) ; PARITY-CORE: OK\n' "$WORK"; printf '%0100d\n' 0; printf 'v1 end run=zz u=\n'; } > "$_sd/runs.log"
  rnh "$_h" "$d"
  sfx "runlog/RL12: a garbage log changes neither the verdict nor the rc" "$_cl|$_cr" "$(lastline)|$DVRC"
  sfx "runlog/RL12: and nothing in it was run" no "$([ -e "$WORK/pwned" ] && echo yes || echo no)"
  DVOUT=$( cd "$d" && HOME=$_h sh "$LANE" --log-report --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "runlog/RL12: --log-report skips and counts the malformed lines" "; 3 malformed line(s) skipped"
}

# ===================================================================================================
# SWAS-868 (P2 of the local-parity design, PR 1) - the bounded pool. Plan docs/plans/2026-11-13-prepush-parallel-pool-868-plan.md section 2/T1: cells PL1 (selftest_bounded_fanout, above), PL2-PL21, PLR, RL13.
# Every pool cell runs a fixture through LANE_J2 (J is 2) and carries a MUTANT: a sed on a COPY of the lane (trmut with TRSRC=$LANE_J2, or lane_mut with LM_SRC) on the `# PL...` / `# PS...` tags in the lane's own text.
# plr <home> <lane> [args...] — a RUN of $d against the delta _stb with the cache ON in <home> -> DVOUT/DVRC.
plr() { _plh=$1; _pll=$2; shift 2; DVOUT=$( cd "$d" && env HOME="$_plh" PREPUSH_NO_CACHE=0 sh "$_pll" --base "$_stb" "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
pl_end() { grep '^v1 end ' "$(rlf "$1" "$d")/runs.log" | sed -n 1p; }   # <home> -> its first end record
pl_units() { rlk "$1" u | tr ',' '\n' | awk -F: '{ print $1 ":" $2 ":" $3 }' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'; }   # <end record> -> sorted bucket:name:verdict
pl_times() { printf '%s\n' "$1/.cache/sparkwright/prepush/$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)/times.tsv"; }   # <home> -> its times table
pl_pkrows() { awk -F'\t' '$1 == "@pool-k" { print $2 " " $3 }' "$(pl_times "$1")" 2>/dev/null || :; }   # <home> -> one "key blob" per @pool-k row
pl_ncount() { grep -c -e "$2" "$1" 2>/dev/null || :; }
pl_racefx() {   # alpha holds `busy` until beta has checked it; beta fails if it sees `busy`: in parallel beta fails, alone it passes
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  mkchk alpha ': > "$PWD/busy"; : > "$PWD/a.started"; _i=0; while [ ! -e "$PWD/b.checked" ] && [ "$_i" -lt 100 ]; do sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1)); done; rm -f "$PWD/busy"'
  mkchk beta '_i=0; while [ ! -e "$PWD/a.started" ] && [ "$_i" -lt 100 ]; do sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1)); done; : > "$PWD/b.checked"; [ ! -e "$PWD/busy" ] || exit 1'
  commit_fx
}
pl_racerm() { rm -f "$d/busy" "$d/a.started" "$d/b.checked"; }
# pl_eqrun <label> <lane-a> <lane-b> [args...] — the same fixture through two lanes under their own HOMEs: verdict line, rc and sorted units must be equal
pl_eqrun() {
  _pel=$1; _pla=$2; _plb=$3; shift 3
  _pha=$(rlh); plr "$_pha" "$_pla" "$@"; PL_DVA=$DVOUT; _pva=$(lastline); _pra=$DVRC; _pua=$(pl_units "$(pl_end "$_pha")")
  _phb=$(rlh); plr "$_phb" "$_plb" "$@"; _pvb=$(lastline); _prb=$DVRC; _pub=$(pl_units "$(pl_end "$_phb")")
  sfx "$_pel: the verdict line is the same at J = 1 and J = 2" "$_pva" "$_pvb"
  sfx "$_pel: and the rc" "$_pra" "$_prb"
  sfx "$_pel: and the sorted units" "$_pua" "$_pub"
  PL_EQU=$_pub
}
# PL2 - J is never settable
selftest_pool_unsettable() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _pp=PREPUSH_
  DVOUT=$( cd "$d" && env POOL_J=9 KIT_POOL_J=9 "${_pp}J=9" "${_pp}POOL_J=9" "${_pp}POOL_U_MB=1" sh "$LANE_J2" --base HEAD 2>&1 ) && DVRC=0 || DVRC=$?
  want "PL2a: J-shaped environment names leave the derived J alone" "^# pool: J=2 "
  DVOUT=$( cd "$d" && sh "$LANE_J2" --base HEAD --j 9 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "PL2a: --j 9 is a usage error, rc 2" 2 "$DVRC"
  _sub="  POOL_J=\${${_pp}J:-\$_pj_j}   # PLJSET"
  TRSRC=$LANE_J2 trmut pl2a -e "/# PLJSET\$/s/.*/$_sub/"
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && env "${_pp}J=9" sh "$TRM" --base HEAD 2>&1 ) || :
    wantnot "PL2a mutant: with J read from the environment the name moves it (the cell is RED)" "^# pool: J=2 "; }
  if [ "$(uname -s)" = Darwin ]; then
    _pb2=$WORK/pl2b-bin; mkdir -p "$_pb2"
    printf '#!/bin/sh\nprintf "Mach Virtual Memory Statistics: (page size of 4096 bytes)\\nPages free: 99999999999.\\n"\n' > "$_pb2/vm_stat"
    printf '#!/bin/sh\necho 99999999999\n' > "$_pb2/awk"; chmod +x "$_pb2/vm_stat" "$_pb2/awk"
    _jr=$( PATH="$_pb2:$PATH"; pool_cores() { echo 64; }; pool_j; echo "$POOL_J" ) || _jr=err
    sfx "PL2b: with 64 cores and a planted vm_stat/awk the J stays under 63 (the absolute-path memory read decides)" yes "$([ "$_jr" -lt 63 ] 2>/dev/null && echo yes || echo "J=$_jr")"
    _jm=$( PATH="$_pb2:$PATH"; pool_cores() { echo 64; }; pool_free_mb() { mem_free_mb; }; pool_j; echo "$POOL_J" ) || _jm=err
    sfx "PL2b mutant: with pool_free_mb reading through PATH the planted memory gives J = 63 (the cell is RED)" 63 "$_jm"
  else echo "PL2b: not graded on Linux (reads /proc/meminfo)"; fi
  sfx "PL2c: exactly one POOL_U_MB=1536 line" 1 "$(grep -c '^POOL_U_MB=1536$' "$LANE_REAL" || :)"
  _pf=$(sed -n '/^pool_cores() {/,/^}/p;/^pool_free_mb() {/,/^}/p' "$LANE_REAL")
  sfx "PL2c: getconf, vm_stat and awk are called by absolute path" yes "$([ "$(printf '%s\n' "$_pf" | grep -c '/usr/bin/getconf' || :)" -ge 1 ] && [ "$(printf '%s\n' "$_pf" | grep -c '/usr/bin/vm_stat' || :)" -ge 1 ] && [ "$(printf '%s\n' "$_pf" | grep -c '/usr/bin/awk' || :)" -ge 1 ] && echo yes || echo no)"
  sfx "PL2c: pool_j reads no environment name" 0 "$(sed -n '/^pool_j() {/,/^}/p' "$LANE_REAL" | grep -c -e 'PREPUSH_' -e 'KIT_' -e 'ENVIRON' || :)"
  trmut pl2c -e "s/^POOL_U_MB=1536\$/POOL_U_MB=\${${_pp}POOL_U_MB:-1536}/"
  [ -z "$TRM" ] || sfx "PL2c mutant: with an environment read there is no literal POOL_U_MB=1536 line (the cell is RED)" 0 "$(grep -c '^POOL_U_MB=1536$' "$TRM" || :)"
  echo "PASS: PL2d: the review read (J has no environment, argv or PATH feed) is the reviewer's, not a cell's"
}
# PL3 - per-unit dirs
selftest_pool_dirs() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  for _n in alpha beta; do mkchk "$_n" 'printf "%s\n%s\n%s\n" "$TMPDIR" "$HOME" "$GH_CONFIG_DIR" > "$PWD/dirs.'"$_n"'"; sleep 1'; done
  commit_fx; rnl "$LANE_J2" "$d" --warranted
  sfx "PL3: two pooled probes see six distinct dirs (TMPDIR, HOME, GH_CONFIG_DIR each)" 6 "$(cat "$d/dirs.alpha" "$d/dirs.beta" 2>/dev/null | sort -u | grep -c . || :)"
  TRSRC=$LANE_J2 trmut pl3 -e '/# PLUDIR$/d'
  [ -z "$TRM" ] || { rm -f "$d/dirs.alpha" "$d/dirs.beta"; rnl "$TRM" "$d" --warranted
    sfx "PL3 mutant: with the unit dir not handed over both probes share the work root's dirs (the cell is RED)" 3 "$(cat "$d/dirs.alpha" "$d/dirs.beta" 2>/dev/null | sort -u | grep -c . || :)"; }
  # PL-CLAUDE-SCRUB (SWAS-1415, widened by SWAS-1416 errata E1) - the scrubbed arm drops the agent harness's session and credential names: a probe run with one planted name per prefix of the `# SCRUB-PREFIXES:` list (plus the exact name GOOGLE_API_KEY, and CLAUDE_PROJECT_DIR) exported to an unrelated directory reads every one as unset, and a red names the leaked variable (a missing probe file reads empty, never unset)
  _clx=$WORK/pl-claude-x; mkdir -p "$_clx"
  _cl_names='CLAUDE_PROJECT_DIR CLAUDE_X_1415 ANTHROPIC_X_1416 OPENAI_X_1416 CODEX_X_1416 GEMINI_X_1416 GOOGLE_GENAI_X_1416 GOOGLE_API_KEY CURSOR_X_1416 AIDER_X_1416 OPENCODE_X_1416 GOOSE_X_1416 AMP_X_1416'
  mkcin 'sh conformance/alpha.sh'; mkchk alpha 'for _n in '"$_cl_names"'; do eval "_v=\${$_n-unset}"; printf "%s=%s\n" "$_n" "$_v"; done > "$PWD/claude.alpha"'; commit_fx
  plcs_run "$LANE_J2"
  for _cn in $_cl_names; do
    sfx "PL-CLAUDE-SCRUB: $_cn reads unset in a scrubbed probe" unset "$(sed -n "s/^$_cn=//p" "$d/claude.alpha" 2>/dev/null || :)"
  done
  # M1 (SWAS-1416): with OPENAI_ left out of scrubbed_run the planted OPENAI_X_1416 reaches the probe, so the leg above is RED for exactly that name
  TRSRC=$LANE_J2 trmut plcs1 -e '/# SCRUBPFX1$/s/unset_pfx OPENAI_; //'
  [ -z "$TRM" ] || { rm -f "$d/claude.alpha"; plcs_run "$TRM"
    sfx "PL-CLAUDE-SCRUB mutant M1: with OPENAI_ left out of the scrub OPENAI_X_1416 reaches the probe (the cell is RED)" "$_clx" "$(sed -n 's/^OPENAI_X_1416=//p' "$d/claude.alpha" 2>/dev/null || :)"; }
}
# plcs_run <lane> - PL-CLAUDE-SCRUB's launch: every name in _cl_names exported to the unrelated directory _clx, then a --warranted run of the fixture $d by <lane>
plcs_run() {
  ( for _pn in $_cl_names; do eval "$_pn=\$_clx"; export "${_pn?}"; done; rnl "$1" "$d" --warranted ) > /dev/null 2>&1 || :
}
# hr_rows <file> - PL-HARNESS-ROWS: the harness names the file's `# harness-row: <name>` marker lines carry (a marker is the whole line apart from leading blanks and a trailing note), sorted, one per line
hr_rows() { sed -n 's/^[[:space:]]*# harness-row: \([a-z][a-z-]*\).*$/\1/p' "$1" 2>/dev/null | LC_ALL=C sort -u; }
# hr_prefixes <lane file> - the prefixes on its one `# SCRUB-PREFIXES:` line (the single source of the prefix list)
hr_prefixes() { sed -n 's/^[[:space:]]*# SCRUB-PREFIXES: *//p' "$1" 2>/dev/null | sed -n 1p; }
# hr_tagged <file> <tag> - the file's line ending in `# <tag>`, its double quotes turned to blanks so a quoted word reads as a whole token
hr_tagged() { grep -e "# $2\$" "$1" 2>/dev/null | tr '"' ' '; }
# hr_awkprog <file> <tag> - the single-quoted awk program of the file's line ending in `# <tag>` (the code both scrub loops share; the loop's variable name is not part of it)
hr_awkprog() { grep -e "# $2\$" "$1" 2>/dev/null | sed -n "s/^.*awk -F= \\('[^']*'\\).*\$/\\1/p"; }
# hr_names <file> <ere> - the words on the file's lines matching <ere>, padded with one blank each side, quotes and semicolons read as blanks (so a name is found as ` NAME `)
hr_names() { printf ' %s ' "$(grep -E -e "$2" "$1" 2>/dev/null | tr '\042\047;\n' '    ')"; }
# hr_check <guard-core> <lane> <selftest-hermetic> <agent-autonomy> - one line per break, nothing when the lists agree: (a) a harness in one marker set and not the other; (b) a prefix of the lane's list with no unset_pfx in scrubbed_run (comments dropped, so a mutant's own text cannot satisfy it), or missing from face (a)'s awk test or the battery's top loop; GOOGLE_API_KEY (one exact name) in all three; (c) the battery's SCRUBAA line is live (not commented out) and its awk program is byte-identical to face (a)'s, which HF-CLAUDE-SCRUB tests by behaviour; (d) every prefix has a planted name in the lane's _cl_names, in HF-CLAUDE-SCRUB's list and in the st_fix claude list
# LIMIT, stated: harness rows are compared by NAME only. A row's parenthesised prefixes are not parsed, so a row whose note names a prefix the scrub does not strip is not caught by the rows; the prefix checks above read the one `# SCRUB-PREFIXES:` line, not the rows.
hr_check() {
  _hk_g=$(hr_rows "$1"); _hk_l=$(hr_rows "$2"); _hk_p=$(hr_prefixes "$2")
  [ -n "$_hk_g" ] || echo "harness rows: none found in $1"
  [ -n "$_hk_l" ] || echo "harness rows: none found in $2"
  [ -n "$_hk_p" ] || echo "prefix list: no SCRUB-PREFIXES line in $2"
  for _hk_n in $_hk_g; do printf '%s\n' "$_hk_l" | grep -qx -e "$_hk_n" || echo "harness $_hk_n: in the guard's list, missing from prepush-lane's"; done
  for _hk_n in $_hk_l; do printf '%s\n' "$_hk_g" | grep -qx -e "$_hk_n" || echo "harness $_hk_n: in prepush-lane's list, missing from the guard's"; done
  _hk_h=$(hr_tagged "$3" SCRUBFACEA); _hk_a=$(hr_tagged "$4" SCRUBAA)
  _hk_b=$(sed -n '/^scrubbed_run() {$/,/^}$/p' "$2" 2>/dev/null | sed 's/#.*//')
  [ -n "$_hk_b" ] || echo "scrubbed_run: no body found in $2"
  for _hk_x in $_hk_p; do
    printf '%s\n' "$_hk_b" | grep -Eq "unset_pfx $_hk_x([;[:space:]]|\$)" || echo "prefix $_hk_x: no unset_pfx in scrubbed_run of $2"
    case $_hk_h in *" $_hk_x "*) ;; *) echo "prefix $_hk_x: missing from $3" ;; esac
    case $_hk_a in *" $_hk_x "*) ;; *) echo "prefix $_hk_x: missing from $4" ;; esac
  done
  printf '%s\n' "$_hk_b" | grep -Eq '^[[:space:]]*unset GOOGLE_API_KEY([[:space:]]|$)' || echo "name GOOGLE_API_KEY: no exact unset in scrubbed_run of $2"
  case $_hk_h in *" GOOGLE_API_KEY "*) ;; *) echo "name GOOGLE_API_KEY: missing from $3" ;; esac
  case $_hk_a in *" GOOGLE_API_KEY "*) ;; *) echo "name GOOGLE_API_KEY: missing from $4" ;; esac
  _hk_pa=$(hr_awkprog "$3" SCRUBFACEA); _hk_pb=$(hr_awkprog "$4" SCRUBAA)
  [ -n "$_hk_pa" ] || echo "SCRUBAA: no awk program on the SCRUBFACEA line of $3"
  [ "$_hk_pb" = "$_hk_pa" ] || echo "SCRUBAA: awk program in $4 differs from face (a)'s in $3"
  if grep -e '# SCRUBAA$' "$4" 2>/dev/null | grep -Eq '^[[:space:]]*#'; then echo "SCRUBAA: the tagged line in $4 is commented out"; fi
  _hk_nl=$(hr_names "$2" '^[[:space:]]*_cl_names=')
  _hk_nh=$(hr_names "$3" '^[[:space:]]*for _cn in .*CLAUDE_PROJECT_DIR')
  _hk_nf=$(hr_names "$3" '^[[:space:]]*claude\)[[:space:]]*_b=')
  _hk_ne=$(hr_names "$3" 'CLAUDE_PROJECT_DIR=\$_clx')
  for _hk_x in $_hk_p GOOGLE_API_KEY; do
    case $_hk_x in CLAUDE_) _hk_pn=CLAUDE_X_1415 ;; GOOGLE_API_KEY) _hk_pn=GOOGLE_API_KEY ;; *) _hk_pn=${_hk_x}X_1416 ;; esac
    case $_hk_nl in *" $_hk_pn "*) ;; *) echo "planted $_hk_pn (for $_hk_x): missing from _cl_names in $2" ;; esac
    case $_hk_nh in *" $_hk_pn "*) ;; *) echo "planted $_hk_pn (for $_hk_x): missing from the HF-CLAUDE-SCRUB list in $3" ;; esac
    case $_hk_nf in *" $_hk_pn "*) ;; *) echo "planted $_hk_pn (for $_hk_x): missing from the st_fix claude list in $3" ;; esac
    case $_hk_ne in *" $_hk_pn=\$_clx "*) ;; *) echo "planted $_hk_pn (for $_hk_x): not set on the HF-CLAUDE-SCRUB env-assignment line in $3" ;; esac
  done
}
# PL-HARNESS-ROWS (SWAS-1416 errata E2, E3) - the guard's T22 harness list (SWAS-1411) and this lane's scrub list agree, and every prefix of this lane's list is stripped by face (a) of selftest-hermetic.sh and by agent-autonomy.sh's top loop. The files are read from the lane's own tree (STG_SELF, absolute).
selftest_harness_rows() {
  _hr_root=${STG_SELF%/conformance/*} # any file name under conformance/: non-vacuity.sh runs a copy as conformance/.nv-ctl-* (SWAS-1416 full-run fix)
  _hr_g=$_hr_root/.claude/hooks/guard-core.sh; _hr_h=$_hr_root/conformance/selftest-hermetic.sh; _hr_a=$_hr_root/conformance/agent-autonomy.sh
  sfx "PL-HARNESS-ROWS: the lane sits under <root>/conformance/ and the three other files are regular files" yes "$([ "$_hr_root" != "$STG_SELF" ] && [ -f "$_hr_g" ] && [ -f "$_hr_h" ] && [ -f "$_hr_a" ] && echo yes || echo no)"
  sfx "PL-HARNESS-ROWS: the harness rows and the scrub prefixes agree across the guard, the lane, face (a) and the battery" "" "$(hr_check "$_hr_g" "$STG_SELF" "$_hr_h" "$_hr_a")"
  # M3: the guard-side `amp` marker deleted - the cell reds naming amp
  TRSRC=$_hr_g trmut hr3 -e '/^# harness-row: amp$/d'
  [ -z "$TRM" ] || sfx "PL-HARNESS-ROWS mutant M3: with the guard's amp marker deleted the cell names amp (the cell is RED)" "harness amp: in prepush-lane's list, missing from the guard's" "$(hr_check "$TRM" "$STG_SELF" "$_hr_h" "$_hr_a")"
  # M4: CLAUDE_ dropped from the battery's top loop - the cell names CLAUDE_ and the file
  TRSRC=$_hr_a trmut hr4 -e '/# SCRUBAA$/s/"CLAUDE_ /"/'
  [ -z "$TRM" ] || sfx "PL-HARNESS-ROWS mutant M4: with CLAUDE_ dropped from agent-autonomy's loop the cell names CLAUDE_ (the cell is RED)" 1 "$(hr_check "$_hr_g" "$STG_SELF" "$_hr_h" "$TRM" | grep -c '^prefix CLAUDE_: missing from ' || :)"
  # M6: ` AMP_X_1416` deleted from the HF-CLAUDE-SCRUB `for _cn in` list - the cell names that planted name (the env-assignment line still sets it, so exactly one line)
  TRSRC=$_hr_h trmut hr6 -e '/for _cn in /s/ AMP_X_1416//'
  [ -z "$TRM" ] || sfx "PL-HARNESS-ROWS mutant M6: with AMP_X_1416 out of HF-CLAUDE-SCRUB's for list the cell names it (the cell is RED)" 1 "$(hr_check "$_hr_g" "$STG_SELF" "$TRM" "$_hr_a" | grep -c '^planted AMP_X_1416 (for AMP_): ' || :)"
  # M5 (security finding 1): `== 1` turned to `> 1` in the battery's loop - the loop would strip nothing, and only the awk-program identity with face (a)'s tested line can see it
  TRSRC=$_hr_a trmut hr5 -e '/# SCRUBAA$/s/== 1/> 1/'
  [ -z "$TRM" ] || sfx "PL-HARNESS-ROWS mutant M5: with == 1 turned to > 1 in agent-autonomy's loop the awk program differs from face (a)'s (the cell is RED)" 1 "$(hr_check "$_hr_g" "$STG_SELF" "$_hr_h" "$TRM" | grep -c '^SCRUBAA: awk program in .* differs from face' || :)"
}
# PL5 - longest first
selftest_pool_order() {
  stfx "$STREC" scripts/u.sh scripts/s5.sh scripts/s3.sh scripts/s1.sh
  _b5=$(git -C "$d" rev-parse HEAD:scripts/s5.sh); _b3=$(git -C "$d" rev-parse HEAD:scripts/s3.sh); _b1=$(git -C "$d" rev-parse HEAD:scripts/s1.sh)
  _h=$WORK/pl5-h
  pl_ord() { printf '%s\n' "$DVOUT" | sed -n 's/^#   sh conformance\/selftest-hermetic\.sh scripts\/\([a-z0-9]*\)\.sh$/\1/p' | tr '\n' ' ' | sed 's/ $//'; }
  stt "$_h" "$_b5=5" "$_b3=3" "$_b1=1"; plr "$_h" "$LANE_J2" --verbose
  sfx "PL5: the queue is the unmeasured unit first, then descending seconds" "u s5 s3 s1" "$(pl_ord)"
  TRSRC=$LANE_J2 trmut pl5a -e '/# PLSORT$/s/-k2,2nr/-k2,2n/'
  [ -z "$TRM" ] || { stt "$_h" "$_b5=5" "$_b3=3" "$_b1=1"; plr "$_h" "$TRM" --verbose; sfx "PL5 mutant: ascending seconds (the cell is RED)" differs "$([ "$(pl_ord)" = 'u s5 s3 s1' ] && echo same || echo differs)"; }
  TRSRC=$LANE_J2 trmut pl5b -e '/# PLSORT$/s/-k1,1n/-k1,1nr/'
  [ -z "$TRM" ] || { stt "$_h" "$_b5=5" "$_b3=3" "$_b1=1"; plr "$_h" "$TRM" --verbose; sfx "PL5 mutant: unmeasured last (the cell is RED)" differs "$([ "$(pl_ord)" = 'u s5 s3 s1' ] && echo same || echo differs)"; }
}
# PL6, PL7 - RACE never masks a real FAIL; a race reads RACE
selftest_pool_race() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'sleep 1; exit 1'; mkchk beta 'sleep 1; exit 0'; commit_fx
  rnl "$LANE_J2" "$d" --warranted
  want "PL6: an always-failing probe reads FAIL after the serial confirm" "^  FAIL  core-live *alpha .*rc=1 (expected 0)"
  wantnot "PL6: and no RACE is claimed" "RACE"
  sfx "PL6: the verdict is FAIL" "PARITY-CORE: FAIL" "$(lastline)"
  TRSRC=$LANE_J2 trmut pl6 -e '/# PLRACE$/s/.*/  _pt_pass=1   # PLRACE/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --warranted; want "PL6 mutant: with the confirm's result ignored the failure reads as a race (the cell is RED)" "RACE"; }
  pl_racefx; _h=$(rlh); rnlh "$_h" "$LANE_J2" "$d" --warranted
  want "PL7: a race reads RACE" "^# RACE: beta failed in parallel, passed serially"
  sfx "PL7: the verdict is OK and names the race (S-4)" "PARITY-CORE: OK (1 RACE)" "$(lastline)"
  PL_RH=$_h; PL_RD=$d; PL_RDV=$DVOUT   # PL10 and PL15 read this run (one J = 2 race run that really raced, asserted by three cells)
  sfx "PL7: u= holds RACE for it" 1 "$(rlk "$(pl_end "$_h")" u | tr ',' '\n' | grep -c '^core-live:beta:RACE:' || :)"
  TRSRC=$LANE_J2 trmut pl7 -e '/# PLTAIL$/s/.*/  :   # PLTAIL/'
  [ -z "$TRM" ] || { pl_racerm; rnl "$TRM" "$d" --warranted; wantnot "PL7 mutant: with the confirm skipped no RACE is found (the cell is RED)" "RACE"; }
}
# k5p_run <lane> — a TERM to the LANE pid only while two pooled arms run, each with a TERM-ignoring grandchild (only the KILL ends it): lane rc 143, every group and grandchild gone within 9 s. Sets K5R.
k5p_run() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  for _n in alpha beta; do mkchk "$_n" 'echo $$ > "$PWD/arm.'"$_n"'"
( trap "" TERM; sleep 110 & echo $! > "$PWD/gc.'"$_n"'"; wait ) &
wait'; done
  commit_fx; K5R=""
  ( cd "$d" && PREPUSH_CEILING_S=300 && export PREPUSH_CEILING_S && exec sh "$1" --base HEAD --warranted ) > "$WORK/k5p.out" 2>&1 &
  _lp=$!; _dl=$(( $(now_s) + 40 ))
  while { [ ! -s "$d/gc.alpha" ] || [ ! -s "$d/gc.beta" ]; } && [ "$(now_s)" -lt "$_dl" ]; do sleep 1; done
  if [ ! -s "$d/gc.alpha" ] || [ ! -s "$d/gc.beta" ]; then K5R="red: the arms never started"; hl_kill "$_lp" -KILL || :; return 0; fi
  _aa=$(cat "$d/arm.alpha"); _ab=$(cat "$d/arm.beta"); _ga=$(cat "$d/gc.alpha"); _gb=$(cat "$d/gc.beta")
  _pa=$(ps -o pgid= -p "$_aa" 2>/dev/null | tr -d ' '); _pb3=$(ps -o pgid= -p "$_ab" 2>/dev/null | tr -d ' ')
  sleep 1; kill -s TERM "$_lp" 2>/dev/null || :; _t0=$(now_s); _dl=$(( _t0 + 9 ))
  while :; do
    _na=0
    for _pp2 in "$_lp" "$_ga" "$_gb"; do _ps2=$(ps -o stat= -p "$_pp2" 2>/dev/null | tr -d ' '); case $_ps2 in ''|Z*) ;; *) _na=$((_na+1)) ;; esac; done
    _nm=$(ps -A -o pid= -o pgid= 2>/dev/null | awk -v a="$_pa" -v b="$_pb3" '($2 == a || $2 == b) { n++ } END { print n + 0 }')
    [ $((_na + _nm)) -gt 0 ] || break
    [ "$(now_s)" -lt "$_dl" ] || break
    sleep 1
  done
  _el=$(( $(now_s) - _t0 ))
  [ $((_na + _nm)) -eq 0 ] || K5R="$K5R alive($_na process(es), $_nm group member(s))"
  [ "$_el" -le 7 ] || K5R="$K5R took-${_el}s"   # the lane copies scale the kill grace to 4 s: one shared grace ends in about 5-6 s, a per-unit serial grace in about 9-10 s
  for _pp2 in "$_aa" "$_ab" "$_ga" "$_gb"; do hl_kill "$_pp2" -KILL || :; done
  _ls=$(ps -o stat= -p "$_lp" 2>/dev/null | tr -d ' '); _lrc=0
  case $_ls in ''|Z*) { wait "$_lp"; } 2>/dev/null || _lrc=$? ;; *) hl_kill "$_lp" -KILL || :; { wait "$_lp"; } 2>/dev/null || :; _lrc=killed ;; esac
  [ "$_lrc" = 143 ] || K5R="$K5R lane-rc=$_lrc"
  if [ -z "$K5R" ]; then K5R=ok; else K5R="red:$K5R"; fi
}
# PL8 - a ceiling kill under the pool; K5 under the pool
selftest_pool_ceiling() {
  _c2=$WORK/lane-j2-st2.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=2/' "$LANE_J2" > "$_c2"
  sfx "PL8: the ST_CEIL=2 J=2 lane copy differs" differs "$(cmp -s "$LANE_J2" "$_c2" && echo same || echo differs)"
  _g3=$WORK/lane-j2-g3.sh; sed 's/^ARM_GRACE_S=5; ARM_CONFIRM_S=5;/ARM_GRACE_S=4; ARM_CONFIRM_S=4;/' "$LANE_J2" > "$_g3"
  sfx "PL8: the grace-4 J=2 lane copy differs" differs "$(cmp -s "$LANE_J2" "$_g3" && echo same || echo differs)"
  _pb='case $1 in
scripts/x.sh)
'"$K_BODY"'
;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  stfx "$_pb" scripts/x.sh scripts/y.sh
  plr "$WORK/pl8-h" "$_c2"
  want "PL8: the hung pooled target reads UNVERIFIED at the runaway ceiling, its kill confirmed gone" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling.*confirmed gone"
  want "PL8: the other target reads OK" "^  OK    core-selftest *scripts/y\.sh"
  sfx "PL8: the hung target's grandchildren are gone" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  TRSRC=$_c2 trmut pl8a -e '/# PLCTL$/s/.*/  _rtc=$WORK\/ctl   # PLCTL/'
  [ -z "$TRM" ] || { stfx "$_pb" scripts/x.sh scripts/y.sh; plr "$WORK/pl8-h2" "$TRM"; k_reap "$d/k.pids"
    wantnot "PL8 mutant: with the kill state shared in the work root's ctl the pooled kill is not read as a ceiling kill (the cell is RED)" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"; }
  k5p_run "$_g3"; sfx "PL8 K5: a TERM to the lane pid alone ends it (rc 143) and kills both pooled groups and their TERM-ignoring grandchildren within one shared grace (7 s at a 4 s grace)" ok "$K5R"
  TRSRC=$_g3 trmut pl8b -e '/# PLTRAP$/s/.*/  :   # PLTRAP/' -e '/^      kill -0 "\$_lpid" 2>\/dev\/null || { arm_orphaned/d'
  [ -z "$TRM" ] || { k5p_run "$TRM"; sfx "PL8 K5 mutant: a trap that reads only the one legacy control dir leaves the pooled arms alive (the cell is RED)" yes "$(k5_has 'alive')"; }
  TRSRC=$_g3 trmut pl8c -e '/# PLKILL$/s/.*/  for _g in $_pk_all; do arm_kill "$_g" leader || :; done   # PLKILL/' -e '/^      kill -0 "\$_lpid" 2>\/dev\/null || { arm_orphaned/d'
  [ -z "$TRM" ] || { k5p_run "$TRM"; sfx "PL8 K5 mutant: a per-unit serial grace takes over 7 s at a 4 s grace (the cell is RED)" yes "$(k5_has 'took-')"; }
}
# PL9 - the verdict equals J = 1
selftest_pool_equal() {
  _pb='case $1 in
scripts/bad.sh) echo "TARGET: $1 (both faces)"; exit 1 ;;
scripts/crash.sh) kill -s SEGV $$ ;;
scripts/excl.sh) printf "  EXCLUDED: excl.sh — fixture\n" ;;
scripts/hang.sh) sleep 30 ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  # PL9b shares this run (Architect, route b): the J = 1 lane here is a copy whose pool entry points log their names to $PWD/pool.calls, so the same run proves PL9's equality AND that J = 1 never enters pool code.
  _j1=$WORK/lane-j1-st2.sh; _j2=$WORK/lane-j2-st2.sh
  pl_wrap "$LANE_J1" "$_j1"; sed 's/^ST_CEIL=3600$/ST_CEIL=2/' "$LANE_J2" > "$_j2"
  sfx "PL9b: the call-logging J = 1 copy differs from the lane" differs "$(cmp -s "$LANE_J1" "$_j1" && echo same || echo differs)"
  stfx "$_pb" scripts/bad.sh scripts/crash.sh scripts/excl.sh scripts/hang.sh scripts/ok.sh
  rm -f "$d/pool.calls"; pl_eqrun "PL9 default run" "$_j1" "$_j2"; _pu1=$PL_EQU
  sfx "PL9b: at J = 1 no pool function was called (the call log is empty)" "" "$(cat "$d/pool.calls" 2>/dev/null || :)"
  sfx "PL9b: and the J = 1 output has exactly one # pool: line" 1 "$(printf '%s\n' "$PL_DVA" | grep -c '^# pool: ' || :)"
  # control: the same logging on the J = 2 lane DOES log, so an empty log is not an unwired probe; the mutant routes J = 1 through the pool
  pl_wrap "$LANE_J2" "$WORK/lane-j2-calls.sh"; rm -f "$d/pool.calls"; plr "$(rlh)" "$WORK/lane-j2-calls.sh"
  sfx "PL9b: control - at J = 2 the pool functions are logged" yes "$([ -s "$d/pool.calls" ] && echo yes || echo no)"
  TRSRC=$_j1 trmut pl9b -e '/# PLSITE$/s/-lt 2/-lt 1/' -e '/# PLUSE$/s/-ge 2/-ge 1/' -e '/# PLUSE2$/s/.*/  :   # PLUSE2/'
  [ -z "$TRM" ] || { rm -f "$d/pool.calls"; plr "$(rlh)" "$TRM"
    sfx "PL9b mutant: with J = 1 routed through the pool the call log is not empty (the cell is RED)" yes "$([ -s "$d/pool.calls" ] && echo yes || echo no)"; }
  TRSRC=$_j2 trmut pl9 -e '/# PLLAST$/s/-le "\$PQ_M"/-lt "$PQ_M"/'
  [ -z "$TRM" ] || { _hm=$(rlh); plr "$_hm" "$TRM"
    sfx "PL9 mutant: with the last queued unit dropped the units differ from J = 1 (the cell is RED)" differs "$([ "$(pl_units "$(pl_end "$_hm")")" = "$_pu1" ] && echo same || echo differs)"; }
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'exit 0'; mkchk beta 'exit 3'; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
  pl_eqrun "PL9 --warranted run" "$LANE_J1" "$LANE_J2" --warranted
}
# PL9b - J = 1 is IDENTICAL to today's lane, proved STRUCTURALLY, not textually (Architect, route b): at J = 1 the lane never enters pool code. pl_wrap makes a copy (ST_CEIL=2) of a lane whose pool entry points
# (pool_arm, pool_loop, pool_start, pool_reap, pool_tail_one) each append their name to $PWD/pool.calls; the legs run inside selftest_pool_equal, on PL9's own run.
pl_wrap() {
  sed -e 's/^ST_CEIL=3600$/ST_CEIL=2/' -e 's/^pool_arm() {/pool_arm() { echo pool_arm >> "$PWD\/pool.calls";/' -e 's/^pool_loop() {/pool_loop() { echo pool_loop >> "$PWD\/pool.calls";/' \
      -e 's/^pool_start() {/pool_start() { echo pool_start >> "$PWD\/pool.calls";/' -e 's/^pool_reap() {/pool_reap() { echo pool_reap >> "$PWD\/pool.calls";/' \
      -e 's/^pool_tail_one() {/pool_tail_one() { echo pool_tail_one >> "$PWD\/pool.calls";/' "$1" > "$2"
}

# PL10 - the log
selftest_pool_log() {
  [ -x /usr/bin/perl ] || { echo "SKIP: PL10: /usr/bin/perl is absent - the pooled rss_kb was NOT exercised"; return 0; }
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  mkchk alpha "/usr/bin/perl -e 'my \$x = q(a) x 67108864; sleep 2'"; mkchk beta 'sleep 2'; commit_fx
  _h=$(rlh); rnlh "$_h" "$LANE_J2" "$d" --warranted; _lg=$(rlf "$_h" "$d")/runs.log
  _s=$(grep '^v1 start ' "$_lg" | sed -n 1p); _e=$(grep '^v1 end ' "$_lg" | sed -n 1p)
  sfx "PL10: the start record carries the provisional J" 2 "$(rlk "$_s" j)"
  sfx "PL10: the end record carries the final J and the race count" "2|0" "$(rlk "$_e" jf)|$(rlk "$_e" race)"
  sfx "PL10: the start record matches the v1 grammar" 1 "$(rlc "$_lg" "$RLS_RE")"
  sfx "PL10: and the end record" 1 "$(rlc "$_lg" "$RLE_RE")"
  _kb=$(rlk "$_e" u | tr ',' '\n' | sed -n 's/^core-live:alpha:OK:[0-9]*:\([0-9-]*\)$/\1/p'); _kc=$(rlk "$_e" u | tr ',' '\n' | sed -n 's/^core-live:beta:OK:[0-9]*:\([0-9-]*\)$/\1/p')
  sfx "PL10: every pooled unit's rss_kb is a number, at least 40000 for the 64 MB holder" yes "$([ "${_kb:--}" != - ] && [ "${_kb:-0}" -ge 40000 ] && [ "${_kc:--}" != - ] && echo yes || echo no)"
  _hr=$PL_RH   # the race run of PL7 (a J = 2 run that really raced); its log is read here
  DVOUT=$( cd "$PL_RD" && HOME=$_hr sh "$LANE_J2" --log-report --base HEAD 2>&1 ) || :
  want "PL10: --log-report counts the run as ended" "^# runs: 1 started, 1 ended, 0 incomplete"
  want "PL10: --log-report reads jf and RACE" "^# pool runs .*jf >= 2 in 1 of 1 ended run.*RACE units 1"
  TRSRC=$LANE_J2 trmut pl10a -e '/# RLJ$/s/.*/  _rl_j=1   # RLJ/'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted
    sfx "PL10 mutant: with j=1 restored the start record does not carry the provisional J (the cell is RED)" differs "$([ "$(rlk "$(grep '^v1 start ' "$(rlf "$_h2" "$d")/runs.log" | sed -n 1p)" j)" = 2 ] && echo same || echo differs)"; }
  TRSRC=$LANE_J2 trmut pl10b -e 's/okf("j", "^.0-9.+\$")/okf("j", "^1\$")/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$PL_RD" && HOME=$_hr sh "$TRM" --log-report --base HEAD 2>&1 ) || :; wantnot "PL10 mutant: with the ^1$ regex restored a J = 2 start record is malformed (the cell is RED)" "^# runs: 1 started, 1 ended"; }
  TRSRC=$LANE_J2 trmut pl10c -e '/# RLOKEND$/s/.*/  e = (("trunc" in f) ? 14 : 13)   # RLOKEND/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$PL_RD" && HOME=$_hr sh "$TRM" --log-report --base HEAD 2>&1 ) || :; wantnot "PL10 mutant: with race= and jf= refused without trunc= the end record is malformed (the cell is RED)" "^# runs: 1 started, 1 ended"; }
}
# PL11 - fd 9
selftest_pool_fd() {
  _pl=$LANE; LANE=$LANE_J2; selftest_lock_child_fd; LANE=$_pl
  hlfx
  stfx 'if ( : >&9 ) 2>/dev/null; then echo open > "$PWD/fd9.$(basename "$1")"; else echo closed > "$PWD/fd9.$(basename "$1")"; fi; echo "TARGET: $1 (both faces)"' scripts/p.sh scripts/q.sh
  plr "$_lh" "$LANE_J2"
  want "PL11: the pool took the lock" "^# heavy-arm lock: acquired for the core-pool unit"
  sfx "PL11: both pooled units ran with descriptor 9 closed" "closed closed" "$(cat "$d/fd9.p.sh" "$d/fd9.q.sh" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
  TRSRC=$LANE_J2 trmut pl11 -e 's/) 9>&-/)/'
  [ -z "$TRM" ] || { rm -f "$d/fd9.p.sh" "$d/fd9.q.sh"; hlfx; plr "$_lh" "$TRM"
    sfx "PL11 mutant: with 9>&- removed a pooled unit holds the lock's descriptor (the cell is RED)" yes "$(grep -q open "$d/fd9.p.sh" 2>/dev/null && echo yes || echo no)"; }
}
# PL14, PL14b - a fast rc 124 under a late clock; the wd.fired conjunct at function level. SWAS-1491: the `late` flag and its blocking wait are gone (PL-TO1 holds the pool to that); these cells still hold the clock and the conjunct, so the leg keeps its name.
selftest_pool_late() {
  _c5=$WORK/lane-j2-ceil5.sh; sed 's/ 120 PREPUSH_CEILING_S)/ 5 PREPUSH_CEILING_S)/' "$LANE_J2" > "$_c5"
  sfx "PL14: the CEIL=5 lane copy differs" differs "$(cmp -s "$LANE_J2" "$_c5" && echo same || echo differs)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'sleep 2'
  mkchk beta '_u=$(dirname "$TMPDIR"); : > "$_u/../ctl/${_u##*/}/wd.fired"; sleep 1; exit 124'; commit_fx
  rnl "$_c5" "$d" --warranted
  want "PL14: a fast rc 124 with a forged marker reads FAIL by its rc, not as a ceiling kill" "^  FAIL  core-live *beta .*rc=124 (expected 0)"
  wantnot "PL14: and never exceeded ceiling" "exceeded ceiling"
  TRSRC=$_c5 trmut pl14 -e '/# PLT1$/s/.*/pool_t1() { echo $(( $(date +%s) + 30 )); }   # PLT1/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --warranted; want "PL14 mutant: with a late clock the fast exit reads as a ceiling kill (the cell is RED)" "exceeded ceiling"; }
  # PL14c (R1-3): a unit's own seconds survive until its row is printed. `alpha` hangs and is killed at the 4 s ceiling (queued first); `zeta` exits at once but its row waits behind alpha. zeta's row must show its OWN
  # seconds, not alpha's (the lane copy's ceiling is 4 s); the mutant drops s:RUN_S from the saved variables, so zeta's row shows the last decided unit's seconds.
  _c4=$WORK/lane-j2-ceil4.sh; sed 's/ 120 PREPUSH_CEILING_S)/ 4 PREPUSH_CEILING_S)/' "$LANE_J2" > "$_c4"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/zeta.sh'; mkchk alpha 'sleep 100 & wait'; mkchk zeta 'exit 0'; commit_fx
  pl_zs() { printf '%s\n' "$DVOUT" | sed -n 's/^  OK    core-live .*zeta .* \([0-9][0-9]*\)s$/\1/p' | sed -n 1p; }
  rnl "$_c4" "$d" --warranted
  sfx "PL14c: the quick unit's row shows its own seconds (2 or fewer), though it waited behind a 4 s kill" yes "$([ "$(pl_zs)" -le 2 ] 2>/dev/null && echo yes || echo "zeta=$(pl_zs)")"
  TRSRC=$_c4 trmut pl14c -e 's/ s:RUN_S / /'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --warranted; sfx "PL14c mutant: without s:RUN_S saved the waiting row shows another unit's seconds (the cell is RED)" yes "$([ "$(pl_zs)" -ge 4 ] 2>/dev/null && echo yes || echo no)"; }
  # PL14b: ri_decide and st_decide at function level, J = 2, no wd.fired
  _m=$WORK/lane-pl14b.sh; lane_mut "$_m" '' '' > /dev/null
  pl14fn() { sed -n -e '/^ri_wd() /p' -e '/^ri_decide() {/,/^}/p' -e '/^crash_sig_of() {/,/^}/p' -e '/^crash_line_in() {/,/^}/p' -e '/^crash_ev_run() {/,/^}/p' -e '/^st_decide() {/,/^}/p' "$1" > "$1.fn"; }
  pl14run() {   # <fn-file> <touch wd.fired: 0|1> -> "<ri kind>/<st kind>"
    _ec=$(mktemp -d "${TMPDIR:-/tmp}/fx-ec-XXXXXX"); : > "$_ec/out"; [ "$2" -eq 0 ] || : > "$_ec/wd.fired"
    # shellcheck source=/dev/null  # sources a lane copy's extracted decide functions (the path is built at run time)
    ( . "$1"; POOL_J=2; POOL_KILLED=0; U_CTL=$_ec; U_OUT=$_ec/out; U_CRASH=$_ec/crash.hit; RUN_RC=124; RUN_S=10; _st_ms=1; _st_s=1; _st_kc=0; _st_bl=""
      ri_decide core-live "x " 0 5; _k1=$RI_KIND; st_decide scripts/x.sh 5 "scripts/x.sh (both faces)"; echo "$_k1/$ST_KIND" )
  }
  pl14fn "$_m"
  sfx "PL14b: at J = 2 with no wd.fired a rc 124 past the ceiling reads fail, and the target tail reads run (an rc FAIL), not the STCEIL UNV" "fail/run" "$(pl14run "$_m.fn" 0)"
  sfx "PL14b: control - with the marker present both read ceiling kills" "ceil/ceil" "$(pl14run "$_m.fn" 1)"
  trmut pl14b1 -e '/# PLWD$/s/.*/ri_wd() { :; }   # PLWD/'
  [ -z "$TRM" ] || { pl14fn "$TRM"; sfx "PL14b mutant: with the conjunct dropped from ri_decide it reads ceil (the cell is RED)" ceil "$(pl14run "$TRM.fn" 0 | cut -d/ -f1)"; }
  trmut pl14b2 -e '/# PSCEIL$/s| \&\& \[ -e "[^"]*wd\.fired" \]||'
  [ -z "$TRM" ] || { pl14fn "$TRM"; sfx "PL14b mutant: with the conjunct dropped from the target tail it reads ceil (the cell is RED)" ceil "$(pl14run "$TRM.fn" 0 | cut -d/ -f2)"; }
}
# ---- SWAS-1491 (design docs/architecture/2026-12-22-pool-unit-timeout-1491-design.md section 4, and its errata 1): the pool's poll bound defers to the unit's watchdog. Cells PL-TO1, PL-TO2, PL-TO2b, PL-TO3, PL-TO4 and PL-TO5, each with a MUTANT: a sed on a COPY of a scaled lane.
# The cells need the arm's own process group (/usr/bin/perl): without it J is 1 and the pool never runs, so each cell says SKIP and stands down.
pto_perl() { [ -x /usr/bin/perl ] || { echo "SKIP: $1: /usr/bin/perl is absent - the pool-bound cell was NOT exercised"; return 1; }; }
# pto_lane <out> <ceiling-s> <bound-s> <grace-s> [override-text] — a lane copy of LANE_J2 with every wait scaled down: the per-unit ceiling, the poll bound, ARM_GRACE_S = ARM_CONFIRM_S, the extra gone window (POOL_GONE_S = 1 s), the watchdog's pass-count interval (2 passes)
# and the progress line (every 2 s). Prints `differs` when the copy differs from the lane.
pto_lane() {
  _px_s="s/ 120 PREPUSH_CEILING_S)/ $2 PREPUSH_CEILING_S)/;s/^ARM_GRACE_S=5; ARM_CONFIRM_S=5;/ARM_GRACE_S=$4; ARM_CONFIRM_S=$4;/;s/^POOL_GONE_S=30\$/POOL_GONE_S=1/;s/^ARM_WDN_EVERY=30\$/ARM_WDN_EVERY=2/"
  _px_s="$_px_s;"'/# PLNOTE$/s/-ge 60/-ge 2/;/# PLBOUND$/s/.*/  pv_set "$_ps_n" bound '"$3"'   # PLBOUND/'
  LM_SRC=$LANE_J2 lane_mut "$1" "$_px_s" "${5-}"
}
# pto_run <lane> — the fixture $d through a lane copy, --warranted (the core-live units run in the pool), under a fresh HOME so the heavy-arm lock is this run's own (_lh) -> DVOUT/DVRC.
pto_run() { hlfx; DVOUT=$( cd "$d" && env HOME="$_lh" sh "$1" --base HEAD --warranted 2>&1 ) && DVRC=0 || DVRC=$?; }
pto_ran() { if [ -f "$d/ran.alpha" ]; then wc -l < "$d/ran.alpha" | tr -d ' '; else echo 0; fi; }   # how many times the stub unit alpha started
pto_live() {   # <pid> -> yes|no: a process that is there and is not a zombie (kill -0 sees a zombie)
  _pv2=$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')
  case $_pv2 in
    ''|Z*) echo no ;;
    *) echo yes ;;
  esac
}
# pto_alpha <gone|nopgid|victim> <sleep-s> — the stub arm of unit alpha: it kills its own watchdog (so the worker outlives a dead watchdog), then (nopgid) blanks its own arm.pgid or (victim) writes the cell's victim pid there, then holds a group of sleepers (their pids in $PWD/k.pids).
pto_alpha() {
  printf '%s\n' 'echo x >> "$PWD/ran.alpha"' '_u=$(dirname "$TMPDIR"); _c=$_u/../ctl/${_u##*/}' \
    '_i=0; while [ ! -s "$_c/wd.pid" ] && [ "$_i" -lt 50 ]; do sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1)); done' \
    'kill "$(cat "$_c/wd.pid")" 2>/dev/null'
  case $1 in
    nopgid) printf '%s\n' ': > "$_c/arm.pgid"' ;;
    victim) printf '%s\n' 'cat "$PWD/victim.pid" > "$_c/arm.pgid"' ;;
  esac
  printf '%s\n' "( sleep $2 & echo \$! >> \"\$PWD/k.pids\"; wait ) &" 'echo $! >> "$PWD/k.pids"' 'wait'
}
# PL-TO1 (C1, the watchdog is alive): a unit runs past the poll bound (2 s, below its 9 s ceiling) while its watchdog counts on. The pool keeps polling (the progress line, every 2 s, keeps naming the unit) and the unit ends at its
# watchdog's own ceiling-kill row, once. MUTANT: the old blocking path (the bound reaps the unit, and the pool sits in `wait`) prints nothing while it blocks.
selftest_pool_to_alive() {
  pto_perl PL-TO1 || return 0
  _m=$WORK/lane-to1.sh
  sfx "PL-TO1: the scaled lane copy differs" differs "$(pto_lane "$_m" 9 2 1)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'echo x >> "$PWD/ran.alpha"; sleep 100 & wait'; mkchk beta 'exit 0'; commit_fx
  pto_lane_n() { printf '%s\n' "$DVOUT" | grep -c '^# pool: .* running: ' || :; }
  pto_run "$_m"
  sfx "PL-TO1: past its bound the pool kept polling: the progress line named the running unit at least 3 times (not 'the pool printed nothing')" yes "$([ "$(pto_lane_n)" -ge 3 ] && echo yes || echo "n=$(pto_lane_n)")"
  want "PL-TO1: the unit ended at its watchdog's ceiling-kill row" "^  FAIL  core-live *alpha .*exceeded ceiling"
  wantnot "PL-TO1: and the pool did not end it" "killed at the pool bound"
  sfx "PL-TO1: the argv ran once (no tail re-run)" 1 "$(pto_ran)"
  TRSRC=$_m trmut pto1 -e '/# PLWDLIVE$/s/.*/  return 0   # PLWDLIVE/'
  [ -z "$TRM" ] || { : > "$d/ran.alpha"; pto_run "$TRM"
    sfx "PL-TO1 mutant: with the old blocking path (the bound reaps a unit whose watchdog is alive) the pool prints nothing while it waits (the cell is RED)" yes "$([ "$(pto_lane_n)" -lt 3 ] && echo yes || echo no)"; }
}
# PL-TO2 (C1, the watchdog is gone): the stub kills its own watchdog, so the worker outlives it. The pool waits out one grace window, kills the unit at the bound, writes pool.killed, and prints the ceiling-kill row naming the unit and `its watchdog was gone`;
# the process group is gone, the argv ran once, and the heavy-arm lock is free after the run. MUTANT: no kill at the bound leaves the unit running to its own end and the row never says the pool ended it.
selftest_pool_to_gone() {
  pto_perl PL-TO2 || return 0
  _m=$WORK/lane-to2.sh
  sfx "PL-TO2: the scaled lane copy differs" differs "$(pto_lane "$_m" 120 1 1)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha "$(pto_alpha gone 12)"; mkchk beta 'exit 0'; commit_fx
  pto_run "$_m"
  want "PL-TO2: the pool ended the unit at its bound: the ceiling-kill row names the unit and says its watchdog was gone" "^  FAIL  core-live *alpha .*exceeded ceiling.*killed at the pool bound: its watchdog was gone"
  sfx "PL-TO2: the unit's process group is gone" 0 "$(k_alive "$d/k.pids")"; k_reap "$d/k.pids"
  sfx "PL-TO2: the argv ran once (no tail re-run)" 1 "$(pto_ran)"
  sfx "PL-TO2: the heavy-arm lock is free after the run (hl_free)" yes "$(hl_free "$_lh" && echo yes || echo no)"
  TRSRC=$_m trmut pto2 -e '/# PLKILLUNIT$/s/.*/  :   # PLKILLUNIT/'
  [ -z "$TRM" ] || { : > "$d/ran.alpha"; : > "$d/k.pids"; pto_run "$TRM"
    wantnot "PL-TO2 mutant: with no kill at the bound the pool never ends the unit and the row never says so (the cell is RED)" "killed at the pool bound"; k_reap "$d/k.pids"; }
}
# PL-TO2b (C1, the arm just exited): the stub's arm exits at once and leaves a TERM-ignoring group, so the worker is still in its leftover cleanup (a 3 s grace) when the 1 s bound passes and its watchdog is already gone. The unit is reaped as an ordinary
# one inside the grace window, with no TERM. MUTANT: no grace window ends the worker at the bound ("the worker outlived its arm"). Second case: a fired watchdog whose arm_kill came back NOTCONF (the signals are stubbed away) is a zombie that kill -0 still sees;
# it counts as gone and the pool still ends. MUTANT: without the wd.fired and Z rules the pool keeps polling a watchdog that is not there until the arm ends on its own.
selftest_pool_to_grace() {
  pto_perl PL-TO2b || return 0
  _m=$WORK/lane-to2b.sh
  sfx "PL-TO2b: the scaled lane copy differs" differs "$(pto_lane "$_m" 9 1 3)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk beta 'exit 0'
  mkchk alpha 'echo x >> "$PWD/ran.alpha"
( trap "" TERM; sleep 8 & echo $! >> "$PWD/k.pids"; wait ) &
echo $! >> "$PWD/k.pids"
exit 0'; commit_fx
  pto_run "$_m"
  want "PL-TO2b: an arm that just exited is reaped as an ordinary unit inside the grace window" "^  OK    core-live *alpha"
  wantnot "PL-TO2b: and the pool did not end it" "killed at the pool bound"
  wantnot "PL-TO2b: nor call it an arm outlived" "outlived its arm"; k_reap "$d/k.pids"
  TRSRC=$_m trmut pto2b -e '/# PLGONE$/s/.*/  :   # PLGONE/'
  [ -z "$TRM" ] || { : > "$d/ran.alpha"; : > "$d/k.pids"; pto_run "$TRM"
    want "PL-TO2b mutant: with no grace window the worker is ended at the bound (the cell is RED)" "outlived its arm past the pool bound"; k_reap "$d/k.pids"; }
  _mz=$WORK/lane-to2z.sh; _ov='arm_sig() { :; }; arm_sigp() { :; }; arm_survivors() { echo $$; }'   # the stub reports the lane itself as a survivor (never pid 1): the kill is NOT confirmed
  sfx "PL-TO2b zombie: the scaled lane copy differs" differs "$(pto_lane "$_mz" 3 3 1 "$_ov")"
  mkchk alpha 'echo x >> "$PWD/ran.alpha"
( sleep 16 & echo $! >> "$PWD/k.pids"; wait ) &
echo $! >> "$PWD/k.pids"
wait'; commit_fx; : > "$d/k.pids"
  pto_run "$_mz"
  want "PL-TO2b zombie: a fired watchdog left as a zombie counts as gone, and the pool ends the unit" "^  FAIL  core-live *alpha .*exceeded ceiling.*killed at the pool bound"; k_reap "$d/k.pids"
  pto_wd_cells
}
# pto_wd — pool_wd_alive of a lane copy, alone: a live sleeper's pid in u1/wd.pid (arm_descends stubbed to accept it), wd.fired present when $1 = fired, and ps reading `Z` when $2 = zombie. Prints alive|gone.
# A real zombie is not made: the lane's shell reaps its own watchdog, so the Z and wd.fired rules cannot be reached by a process fixture that the pool's other tests (arm_descends, a missing pid) would not already call gone.
pto_wd() {   # <lane copy> <fired|-> <zombie|->
  _wdd=$(mktemp -d "$WORK/pto-wd.XXXXXX"); mkdir -p "$_wdd/ctl/u1"
  [ "$2" != fired ] || : > "$_wdd/ctl/u1/wd.fired"
  sed -n '/^pool_wd_alive() {/,/^}/p' "$1" > "$1.wd"; sleep 30 & _wdp=$!; printf '%s\n' "$_wdp" > "$_wdd/ctl/u1/wd.pid"
  # shellcheck source=/dev/null  # sources a lane copy's extracted pool_wd_alive (the path is built at run time)
  _wdr=$( . "$1.wd"; WORK=$_wdd
    arm_read_pgid() { sed -n 1p "$1"; }; arm_descends() { return 0; }
    if [ "$3" = zombie ]; then ps() { echo Z; }; fi
    if pool_wd_alive 1; then echo alive; else echo gone; fi ); k_stop "$_wdp"
  printf '%s\n' "$_wdr"
}
# PL-TO2b zombie rules, each alone. The cases: a live watchdog reads alive (control); wd.fired makes it gone; a Z state makes it gone. MUTANTS: each rule deleted alone reads alive.
pto_wd_cells() {
  _m=$WORK/lane-to2w.sh; LM_SRC=$LANE_J2 lane_mut "$_m" '' '' > /dev/null
  sfx "PL-TO2b rules: a live watchdog with no wd.fired and no Z state is alive (control)" alive "$(pto_wd "$_m" - -)"
  sfx "PL-TO2b rules: wd.fired makes the watchdog gone" gone "$(pto_wd "$_m" fired -)"
  sfx "PL-TO2b rules: a Z state makes the watchdog gone" gone "$(pto_wd "$_m" - zombie)"
  TRSRC=$_m trmut pto2f -e '/# PLWDFIRED$/d'
  [ -z "$TRM" ] || sfx "PL-TO2b mutant: without the wd.fired rule a fired watchdog still reads alive (the cell is RED)" alive "$(pto_wd "$TRM" fired -)"
  TRSRC=$_m trmut pto2z -e '/# PLWDZ$/d'
  [ -z "$TRM" ] || sfx "PL-TO2b mutant: without the Z rule a zombie watchdog still reads alive (the cell is RED)" alive "$(pto_wd "$TRM" - zombie)"
}
# PL-TO3 (C1, no arm pgid at the bound check): the stub blanks its own arm.pgid after killing its watchdog. The arm is taken to have exited: the worker is TERMed, the row reads `the worker outlived its arm past the pool bound`, and nothing says NOT contained.
# MUTANT: an absent pgid read as a refusal puts a NOT-contained UNV on the unit.
selftest_pool_to_nopgid() {
  pto_perl PL-TO3 || return 0
  _m=$WORK/lane-to3.sh
  sfx "PL-TO3: the scaled lane copy differs" differs "$(pto_lane "$_m" 120 1 1)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha "$(pto_alpha nopgid 12)"; mkchk beta 'exit 0'; commit_fx
  pto_run "$_m"
  want "PL-TO3: the row still says the worker outlived its arm" "^  FAIL  core-live *alpha .*exceeded ceiling.*the worker outlived its arm past the pool bound"
  want "PL-TO3: but the sleeper the arm left running survived the TERM, so the tree is NOT contained" "^  FAIL  core-live *alpha .*NOT contained"
  want "PL-TO3: and the unit is UNVERIFIED" "UNVERIFIED.*descendants of the unit survived"
  sfx "PL-TO3: the pool signalled no group it could not prove: the sleeper is still there" yes "$(pto_live "$(sed -n 1p "$d/k.pids")")"; k_reap "$d/k.pids"
  TRSRC=$_m trmut pto3 -e '/# PLSNAP$/s/if .*; then/if false; then/'
  [ -z "$TRM" ] || { : > "$d/ran.alpha"; : > "$d/k.pids"; pto_run "$TRM"
    wantnot "PL-TO3 mutant: with the old trust (a blank pgid is an exited arm) the row claims no NOT-contained tree (the cell is RED)" "NOT contained"; k_reap "$d/k.pids"; }
}
# PL-TO4 (C1, a refused pgid): the stub writes the pid of a process that is not a descendant of the lane into its own arm.pgid. It is never signalled; the worker is TERMed (then KILLed after the grace) and the row says the tree is NOT contained.
# MUTANT: with the arm_descends gate gone the pool signals the victim.
selftest_pool_to_refused() {
  pto_perl PL-TO4 || return 0
  _m=$WORK/lane-to4.sh
  sfx "PL-TO4: the scaled lane copy differs" differs "$(pto_lane "$_m" 120 1 1)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha "$(pto_alpha victim 12)"; mkchk beta 'exit 0'; commit_fx
  sleep 60 & _vp=$!; printf '%s\n' "$_vp" > "$d/victim.pid"
  pto_run "$_m"
  want "PL-TO4: the row says the tree was NOT contained" "^  FAIL  core-live *alpha .*exceeded ceiling.*killed at the pool bound.*NOT contained"
  sfx "PL-TO4: the process that is no descendant of the lane was never signalled" yes "$(pto_live "$_vp")"; k_reap "$d/k.pids"; k_stop "$_vp"
  TRSRC=$_m trmut pto4 -e '/# PLDESC$/s/arm_descends "\$_pz_g"/true/'
  [ -z "$TRM" ] || { sleep 60 & _vp=$!; printf '%s\n' "$_vp" > "$d/victim.pid"; : > "$d/ran.alpha"; : > "$d/k.pids"; pto_run "$TRM"
    sfx "PL-TO4 mutant: with the descendant gate gone the pool signals the victim (the cell is RED)" no "$(pto_live "$_vp")"; k_reap "$d/k.pids"; k_stop "$_vp"; }
  pto_deny_cells
}
# pto_deny <function file> <sig|surv|wk> <pid-for-wk|-> <descends-rc|-> — the kill calls a lane copy's gated functions make for the ids 1, 0, -1 and empty (and, for wk, the one pid given), `kill` itself stubbed to LOG instead of signalling. Prints the log, one call per line.
pto_deny() {
  _dl=$WORK/pto-deny.log; : > "$_dl"
  # shellcheck source=/dev/null  # sources a lane copy's extracted functions (the path is built at run time)
  ( . "$1"; kill() { printf '%s\n' "$*" >> "$_dl"; }; arm_ps() { :; }; arm_nap() { :; }; ARM_GRACE_S=0
    arm_descends() { return "$PTO_D"; }; pool_worker_alive() { return 0; }; pv_get() { printf '%s' "$PTO_P"; }
    PTO_D=${4:-0}
    case $2 in
      sig) for _b in 1 0 -1 ''; do arm_sig TERM "$_b"; arm_sigp KILL "$_b"; arm_pid_term "$_b"; done ;;
      surv) for _b in 1 0 -1 ''; do arm_survivors "$_b" "$_b" > /dev/null; done ;;
      wk) if [ "$3" = ids ]; then for _b in 1 0 -1 ''; do PTO_P=$_b; pool_term_worker 1; done; else PTO_P=$3; pool_term_worker 1; fi ;;
    esac )
  cat "$_dl"
}
# pto_deny_fn <lane copy> — the gated functions of a lane copy, extracted whole (a one-line function is its own line) into <lane copy>.dn.
pto_deny_fn() {
  LC_ALL=C awk '
    /^(arm_id_ok|arm_sig|arm_sigp|arm_pid_term|arm_survivors|pool_term_worker|arm_killset|arm_desc)\(\) \{/ {
      n = $0; sub(/\(.*/, "", n); multi = ($0 ~ /\{[ \t]*$/)
      if (n in seen) { skipb = multi; next }
      seen[n] = 1; print; inb = multi; next }
    inb { print; if ($0 ~ /^\}/) inb = 0; next }
    skipb { if ($0 ~ /^\}/) skipb = 0 }' "$1" > "$1.dn"
}
# pto_sets <function file> -> what arm_killset and arm_desc print for a table where pid 1 (and pid 0) is a child of the leader 500 in group 7, next to the real child 600.
pto_sets() {
  _tb=$(printf '1 500 7\n0 500 7\n600 500 7')
  # shellcheck source=/dev/null  # sources a lane copy's extracted functions (the path is built at run time)
  ( . "$1"; printf 'killset=[%s] desc=[%s]\n' "$(arm_killset 500 '' "$_tb" | tr '\n' ' ')" "$(printf '%s\n' "$_tb" | arm_desc 500 | tr '\n' ',')" )
}
# The deny cells (Architect ruling on SWAS-1491): (i) no kill ever names a pid at most 1; (ii) no group form can mean -1; (iii) the worker is signalled only if a proven descendant of the lane; and no pid at most 1 enters a kill or confirm set.
# MUTANTS: each guard deleted alone lets the call through.
pto_deny_cells() {
  _dm=$WORK/lane-deny.sh; LM_SRC=$LANE_J2 lane_mut "$_dm" '' '' > /dev/null; pto_deny_fn "$_dm"
  sfx "PL-DENY (i)(ii): arm_sig, arm_sigp and arm_pid_term make no kill call for 1, 0, -1 or an empty id" "" "$(pto_deny "$_dm.dn" sig - 0)"
  sfx "PL-DENY (ii): the confirm (arm_survivors) tests no group or pid for 1, 0, -1 or an empty id" "" "$(pto_deny "$_dm.dn" surv - 0)"
  sfx "PL-DENY (i): pool_term_worker signals no worker whose pid is 1, 0, -1 or empty" "" "$(pto_deny "$_dm.dn" wk ids 0)"
  sfx "PL-DENY (iii): pool_term_worker signals no worker that is not a proven descendant of the lane" "" "$(pto_deny "$_dm.dn" wk 4242 1)"
  sfx "PL-DENY control: a proven descendant above 1 is signalled (TERM, then KILL when it outlasts the grace)" "-s TERM 4242|-s KILL 4242" "$(pto_deny "$_dm.dn" wk 4242 0 | tr '\n' '|' | sed 's/|$//')"
  # shellcheck disable=SC1090  # sources the deny mutant copy's extracted functions (the path is built at run time)
  sfx "PL-DENY control: a group above 1 is signalled" "-s TERM -- -4242" "$(_dg=$(. "$_dm.dn"; kill() { printf '%s\n' "$*"; }; arm_sig TERM 4242); echo "$_dg")"
  sfx "PL-DENY sets: pid 1 and pid 0 never enter the kill set or the descendant set, the real child does" "killset=[600 ] desc=[600 7,]" "$(pto_sets "$_dm.dn")"
  TRSRC=$_dm trmut denya -e '/# ARMSIGGATE$/s/arm_id_ok "\$2" || return 0; //'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the arm_sig gate a group signal names -1 (the cell is RED)" yes "$(pto_deny "$TRM.dn" sig - 0 | grep -q -e '-- --1' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denyb -e '/# ARMSIGPGATE$/s/arm_id_ok "\$2" || return 0; //'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the arm_sigp gate pid 1 is signalled (the cell is RED)" yes "$(pto_deny "$TRM.dn" sig - 0 | grep -q -e 'KILL 1$' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denyc -e '/# SURVGATE$/s/arm_id_ok "\$_as_g" \&\& //'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the group gate the confirm tests group -1 (the cell is RED)" yes "$(pto_deny "$TRM.dn" surv - 0 | grep -q -e '-- --1' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denyd -e '/# POOLWKID/d'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the id gate the pool signals a worker whose pid is 1 (the cell is RED)" yes "$(pto_deny "$TRM.dn" wk ids 0 | grep -q -e 'KILL 1$' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denye -e '/# POOLWKGATE/d'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the descendant gate the pool signals a worker that is no descendant (the cell is RED)" yes "$(pto_deny "$TRM.dn" wk 4242 1 | grep -q -e 'TERM 4242' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denyf -e '/# KSETGATE/s/x + 0 > 1 \&\& //'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the set gate pid 1 enters the kill set (the cell is RED)" yes "$(pto_sets "$TRM.dn" | grep -q -e 'killset=\[[0-9 ]*1 ' && echo yes || echo no)"; }
  TRSRC=$_dm trmut denyg -e '/# DESCGATE/s/ \&\& x + 0 > 1//'
  [ -z "$TRM" ] || { pto_deny_fn "$TRM"; sfx "PL-DENY mutant: without the gate pid 1 enters the descendant set (the cell is RED)" yes "$(pto_sets "$TRM.dn" | grep -q -e 'desc=\[.*1 7' && echo yes || echo no)"; }
}
# pto_prog <function file> — pool_progress with its readers stubbed: five units running, each at 7 watchdog passes of a 100 s ceiling -> the line it prints.
pto_prog() {
  # shellcheck source=/dev/null  # sources a lane copy's extracted pool_progress (the path is built at run time)
  ( . "$1"; pool_key() { printf 'unit%s' "$1"; }; pool_wd_n() { printf 7; }; pv_get() { printf 100; }; note() { printf '%s\n' "$1"; }
    _pl_run="1 2 3 4 5"; _pl_done=0; PQ_M=5; pool_progress )
}
# PL-TO5 (C2, C3): the progress line names the running unit and its watchdog pass count (the unit's wd.n; a planted link there is never written through, and reads as 0), at most three units and then `+N more`; a stub clock that jumps while the loop's one-second pause runs
# (the measured case was a brownout that put the host to sleep, as a closed lid or idle sleep would: the loop reads no power state, errata 1 E2) prints the suspend line and puts suspend_s= in the end record, which --log-report accepts. MUTANTS: the write guard gone,
# no `+N more`, no three-name cap, no suspend line, and an end record --log-report no longer accepts.
selftest_pool_to_obs() {
  pto_perl PL-TO5 || return 0
  _m=$WORK/lane-to5.sh
  sfx "PL-TO5: the scaled lane copy differs" differs "$(pto_lane "$_m" 9 99 1)"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk beta 'sleep 6'
  mkchk alpha 'echo x >> "$PWD/ran.alpha"
_u=$(dirname "$TMPDIR"); ln -s "$PWD/wdn.target" "$_u/../ctl/${_u##*/}/wd.n"
sleep 6'; commit_fx
  pto_run "$_m"
  want "PL-TO5: the progress line names the running unit with its watchdog pass count and its ceiling" "^# pool: [0-9]* of 2 done; running: .*beta ([1-9][0-9]* s awake \[watchdog passes\] / 9)"
  want "PL-TO5: a link planted at wd.n reads as 0 passes" "running: .*alpha (0 s awake \[watchdog passes\] / 9)"
  sfx "PL-TO5: nothing was written through the planted link" no "$([ -e "$d/wdn.target" ] && echo yes || echo no)"
  TRSRC=$_m trmut pto5a -e '/# PLWDNL$/d'
  # the write is a temp file and a rename, so with the guard gone the planted link is REPLACED (never written through): alpha then reads its real pass count instead of 0
  [ -z "$TRM" ] || { pto_run "$TRM"; want "PL-TO5 mutant: with the link guard gone the watchdog replaces the planted link and alpha reads a real pass count (the cell is RED)" "running: .*alpha ([1-9][0-9]* s awake"; }
  sed -n '/^pool_progress() {/,/^}/p' "$LANE_J2" > "$WORK/pto-prog.fn"
  sfx "PL-TO5: at most three names, then +N more" "pool: 0 of 5 done; running: unit1 (7 s awake [watchdog passes] / 100), unit2 (7 s awake [watchdog passes] / 100), unit3 (7 s awake [watchdog passes] / 100), +2 more" "$(pto_prog "$WORK/pto-prog.fn")"
  TRSRC=$LANE_J2 trmut pto5p -e '/# PLMORE$/d'
  [ -z "$TRM" ] || { sed -n '/^pool_progress() {/,/^}/p' "$TRM" > "$TRM.fn"; sfx "PL-TO5 mutant: with no +N more the fourth and fifth units go unnamed (the cell is RED)" differs "$([ "$(pto_prog "$TRM.fn")" = "$(pto_prog "$WORK/pto-prog.fn")" ] && echo same || echo differs)"; }
  TRSRC=$LANE_J2 trmut pto5q -e '/# PLTHREE$/s/-gt 3/-gt 9/'
  [ -z "$TRM" ] || { sed -n '/^pool_progress() {/,/^}/p' "$TRM" > "$TRM.fn"; sfx "PL-TO5 mutant: with the three-name cap gone five names print (the cell is RED)" differs "$([ "$(pto_prog "$TRM.fn")" = "$(pto_prog "$WORK/pto-prog.fn")" ] && echo same || echo differs)"; }
  pto_clock
}
# pto_clock — PL-TO5's clock half: pool_t1 (the loop times only its `sleep 1` through it) is replaced in a lane copy by a stub that advances 40 s per call, so each pass reads as a suspended pause.
pto_clock() {
  _ov='pool_t1() { _c=$(cat "$PWD/t1.n" 2>/dev/null || echo 0); _c=$((_c + 1)); echo "$_c" > "$PWD/t1.n"; echo $(( $(date +%s) + _c * 40 )); }'
  _mc=$WORK/lane-to5c.sh
  sfx "PL-TO5 clock: the stub-clock lane copy differs" differs "$(pto_lane "$_mc" 9 99 1 "$_ov")"
  mkchk alpha 'sleep 3'; mkchk beta 'sleep 3'; commit_fx
  _h=$(rlh); rnlh "$_h" "$_mc" "$d" --warranted
  want "PL-TO5: the loop prints the suspend line" "^# pool: the host was suspended about [0-9][0-9]* s (ceilings count awake time)$"
  _sn=$(printf '%s\n' "$DVOUT" | sed -n 's/^# pool: the host was suspended about \([0-9]*\) s .*/\1/p' | sed -n 1p)
  sfx "PL-TO5: and the seconds it names are over the 30 s threshold" yes "$([ "${_sn:-0}" -gt 30 ] && echo yes || echo "n=${_sn:-none}")"
  _su=$(rlk "$(pl_end "$_h")" suspend_s)
  sfx "PL-TO5: the end record carries suspend_s=<digits>" yes "$(printf '%s\n' "$_su" | grep -Eq '^[0-9]+$' && echo yes || echo "got [$_su]")"
  DVOUT=$( cd "$d" && HOME=$_h sh "$LANE_J2" --log-report --base HEAD 2>&1 ) || :
  want "PL-TO5: --log-report accepts that end record" "^# runs: 1 started, 1 ended, 0 incomplete"
  TRSRC=$LANE_J2 trmut pto5g -e '/e += ((.suspend_s. in f) ? 1 : 0)/d'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h sh "$TRM" --log-report --base HEAD 2>&1 ) || :
    wantnot "PL-TO5 mutant: with suspend_s out of the grammar the end record is malformed (the cell is RED)" "^# runs: 1 started, 1 ended"; }
  TRSRC=$_mc trmut pto5c -e '/# PLSUSP$/s/pool_suspend "\$_pl_s0" "\$(pool_t1)"/:/'
  [ -z "$TRM" ] || { rnlh "$(rlh)" "$TRM" "$d" --warranted
    wantnot "PL-TO5 mutant: with the pause untimed no suspend line prints (the cell is RED)" "the host was suspended"; }
}
# PL15, PL16 - one record per unit; the first queued UNV reason wins
selftest_pool_records() {
  d=$PL_RD; _h=$PL_RH; _e=$(pl_end "$_h")   # PL7's race run (a FAIL in the pool, a pass serially)
  _rows=$(printf '%s\n' "$PL_RDV" | grep -Ec '^  (OK|FAIL|UNVERIFIED|SKIP|N/A) ' || :)
  sfx "PL15: after a FAIL, PASS sequence the rows, ran and the units are one each" "$_rows|$_rows" "$(rlk "$_e" ran)|$(rlk "$_e" u | tr ',' '\n' | grep -c . || :)"
  sfx "PL15: and no unit is numbered #2" 0 "$(rlk "$_e" u | grep -c '#2' || :)"
  TRSRC=$LANE_J2 trmut pl15a -e '/# PLDEFER$/s/_pd_s=defer/_pd_s=rec/'
  [ -z "$TRM" ] || { pl_racerm; rnl "$TRM" "$d" --warranted; want "PL15 mutant: with the pool FAIL recorded early no race is found (the cell is RED)" "^  FAIL  core-live *beta"; }
  _c2=$WORK/lane-j2-st2.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=2/' "$LANE_J2" > "$_c2"
  _pb='case $1 in
scripts/x.sh) m=$PWD/once.x; if [ ! -e "$m" ]; then : > "$m"; echo "TARGET: $1 (both faces)"; exit 1; fi; sleep 100 & wait ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  stfx "$_pb" scripts/p.sh scripts/x.sh; _h=$(rlh); plr "$_h" "$_c2"
  want "PL15: a pool FAIL then a serial hang stays UNVERIFIED" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"
  wantnot "PL15: and is never a RACE" "RACE"
  sfx "PL15: one UNV unit in the log" 1 "$(rlk "$(pl_end "$_h")" u | tr ',' '\n' | grep -c '^core-selftest:scripts/x\.sh:UNV:' || :)"
  TRSRC=$_c2 trmut pl15b -e '/# PLRACE$/s/.*/  _pt_pass=1   # PLRACE/'
  [ -z "$TRM" ] || { stfx "$_pb" scripts/p.sh scripts/x.sh; plr "$(rlh)" "$TRM"; want "PL15 mutant: a serial UNV mapped to a pass claims a RACE (the cell is RED)" "RACE"; }
  # PL16: x (queued first) ignores TERM and dies last; y (queued second) is reaped first; the verdict names x
  _pb='case $1 in
scripts/x.sh) trap "" TERM; sleep 100 & wait ;;
*) sleep 100 & wait ;;
esac'
  _c2g=$WORK/lane-j2-st2g.sh; sed 's/^ARM_GRACE_S=5; ARM_CONFIRM_S=5;/ARM_GRACE_S=2; ARM_CONFIRM_S=2;/' "$_c2" > "$_c2g"   # x (TERM ignored) then dies at about 4.5 s, y at about 2.3 s
  stfx "$_pb" scripts/x.sh scripts/y.sh; plr "$(rlh)" "$_c2g"
  sfx "PL16: the first-queued unit's UNV reason wins" "PARITY-CORE: UNVERIFIED (core-selftest scripts/x.sh: killed at the 2 s runaway ceiling)" "$(lastline)"
  TRSRC=$_c2g trmut pl16 -e '/# PLSTATE$/s/   # PLSTATE$/; [ "$ST_KIND" != ceil ] || unv "core-selftest $_pd_t: killed at reap"   # PLSTATE/'
  [ -z "$TRM" ] || { stfx "$_pb" scripts/x.sh scripts/y.sh; plr "$(rlh)" "$TRM"; wantnot "PL16 mutant: with unv called at reap the first-reaped reason leads (the cell is RED)" "UNVERIFIED (core-selftest scripts/x.sh: killed at the 2 s"; }
}
# PL17 - the @pool-k lifecycle
_pkb='case $1 in
scripts/x.sh) printf "%s\n" "$(basename "$(dirname "$TMPDIR")")" >> "$PWD/where.x"
  if [ ! -e "$PWD/once.x" ]; then : > "$PWD/once.x"; sleep 100 & wait; fi
  printf "  PASS: face (a) x (3 s) battery: ok\n  PASS: face (b) x (4 s) battery: ok\n"; echo "TARGET: $1 (both faces)" ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
pl17_seq() {   # <lane> <runs> <home>: runs 1-3 on the same bytes (run 1 kills x once), run 4 edits x and kills it again, run 5 edits it and runs clean
  stfx "$_pkb" scripts/p.sh scripts/q.sh scripts/x.sh
  _bx1=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _bx2=""; _bx3=""
  : > "$WORK/trtab.rows"; printf '@pool-k\tscripts/y.sh\t%040d\t0\tlocal\t%s\n' 7 "$(date +%s)" >> "$WORK/trtab.rows"
  # PL17_SEEDX=1: x already holds a live @pool-k row for these bytes (and its kill-once marker is set), so ONE run reaches the tail path a mutant must break
  [ "${PL17_SEEDX-}" != 1 ] || { printf '@pool-k\tscripts/x.sh\t%s\t0\tlocal\t%s\n' "$_bx1" "$(date +%s)" >> "$WORK/trtab.rows"; : > "$d/once.x"; }
  trtab "$3"
  _prn=0
  while [ "$_prn" -lt "$2" ]; do
    _prn=$((_prn+1))
    # the schedule PL17_S has one op per run: r = run again, e = edit x and re-arm its kill (it is killed again), c = edit x (it then runs clean)
    case $(printf '%s' "$PL17_S" | cut -c"$_prn") in
      e) rm -f "$d/once.x"; printf '# edit %s\n' "$_prn" >> "$d/scripts/x.sh"; commit_fx; _bx2=$(git -C "$d" rev-parse HEAD:scripts/x.sh) ;;
      c) printf '# edit %s\n' "$_prn" >> "$d/scripts/x.sh"; commit_fx; _bx3=$(git -C "$d" rev-parse HEAD:scripts/x.sh) ;;
    esac
    plr "$3" "$1"
    _plw=$(tail -n 1 "$d/where.x" | cut -c1); PL_WHERE="$PL_WHERE$_plw"
    [ -z "${PL17_HOOK-}" ] || "$PL17_HOOK" "$_prn" "$3"
  done
}
# the checks after each run of the main PL17 sequence (r r r e c): one sequence of five runs asserts runs 1, 2, 4 and 5
pl17_hook() {
  case $1 in
    1) want "PL17 run 1: the pooled kill reads UNVERIFIED at the runaway ceiling" "^  UNVERIFIED  core-selftest *scripts/x\.sh: killed at the 2 s runaway ceiling"
       sfx "PL17 run 1: exactly one @pool-k row for x, with its blob" "scripts/x.sh $_bx1" "$(pl_pkrows "$2" | grep '^scripts/x\.sh ')"
       sfx "PL17 run 1: and no @selftest-k floor" 0 "$(awk -F'\t' '$1 == "@selftest-k"' "$(pl_times "$2")" | grep -c . || :)"
       sfx "PL17 run 1: y's row (a unit this run does not touch) was kept" 1 "$(pl_pkrows "$2" | grep -c '^scripts/y\.sh ' || :)" ;;
    2) sfx "PL17 run 2: x runs in the serial tail (run 1 in the pool, run 2 in the tail), passes, writes today's @selftest row and keeps its @pool-k row" "ut|1|1" "$PL_WHERE|$(pl_pkrows "$2" | grep -c "^scripts/x\.sh $_bx1\$" || :)|$(awk -F'\t' -v b="$_bx1" '$1 == "@selftest" && $2 == b' "$(pl_times "$2")" | grep -c . || :)" ;;
    4) sfx "PL17 run 4: after an edit x is killed in the pool again and the table holds exactly one row for it, with the new blob" "1|scripts/x.sh $_bx2" "$(pl_pkrows "$2" | grep -c '^scripts/x\.sh ' || :)|$(pl_pkrows "$2" | grep '^scripts/x\.sh ')" ;;
    5) sfx "PL17 run 5: x's row is retired and y's row is untouched (no sweep)" "0|1" "$(pl_pkrows "$2" | grep -c '^scripts/x\.sh ' || :)|$(pl_pkrows "$2" | grep -c '^scripts/y\.sh ' || :)" ;;
  esac
}
selftest_pool_pk() {
  _c2=$WORK/lane-j2-pk.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=2/' "$LANE_J2" > "$_c2"
  # one sequence of five runs (r r r e c) with the checks after runs 1, 2, 4 and 5 (pl17_hook); the mutants below run only as many runs as they need
  _h=$WORK/pl17-h; PL_WHERE=""; PL17_S=rrrec; PL17_HOOK=pl17_hook; pl17_seq "$_c2" 5 "$_h"; PL17_HOOK=""
  sfx "PL17: x ran in the pool, then the tail twice, then the pool twice" "uttuu" "$PL_WHERE"
  TRSRC=$_c2 trmut pl17a -e '/# PSREC$/s/ || \[ "\$POOL_IN" -eq 1 \]//'
  [ -z "$TRM" ] || { _h=$WORK/pl17-ma; PL17_S=r; pl17_seq "$TRM" 1 "$_h"
    sfx "PL17 mutant: with STREC active at J >= 2 a pooled kill leaves a @selftest-k floor (the cell is RED)" yes "$([ "$(awk -F'\t' '$1 == "@selftest-k"' "$(pl_times "$_h")" | grep -c . || :)" -ge 1 ] && echo yes || echo no)"; }
  TRSRC=$_c2 trmut pl17b -e '/# PLTAILREC$/s/   # PLTAILREC$/; tr_rewrite @pool-k "$_pt_key" -   # PLTAILREC/'
  # control for the two seeded mutants below (pl17b, pl17e): on the CORRECT lane the seeded x is held, runs in the tail and keeps its row, so a seed that failed to take cannot pass them vacuously
  _h=$WORK/pl17-mc0; PL_WHERE=""; PL17_S=r; PL17_SEEDX=1; pl17_seq "$_c2" 1 "$_h"; PL17_SEEDX=0
  sfx "PL17 control: the seeded x runs in the tail and keeps its one row (the seed took)" "t|1" "$PL_WHERE|$(pl_pkrows "$_h" | grep -c '^scripts/x\.sh ' || :)"
  # x is seeded with a live row, so one run holds it for the tail (where it passes clean); the row must survive that clean tail run (the correct lane: 1 row, the mutant: 0)
  [ -z "$TRM" ] || { _h=$WORK/pl17-mb; PL_WHERE=""; PL17_S=r; PL17_SEEDX=1; pl17_seq "$TRM" 1 "$_h"; PL17_SEEDX=0
    sfx "PL17 mutant: with @pool-k cleared on a clean tail run the row is gone after it (the cell is RED)" 0 "$(pl_pkrows "$_h" | grep -c '^scripts/x\.sh ' || :)"; }
  _ov='tr_rewrite() { [ -n "$TR_TIMES" ] || return 0; [ "$3" = - ] || tr_record "$1" "$2" "$3"; return 0; }'
  _m=$WORK/lane-pl17c.sh; LM_SRC=$_c2 lane_mut "$_m" '' "$_ov" > /dev/null
  _h=$WORK/pl17-mc; PL_WHERE=""; PL17_S=re; pl17_seq "$_m" 2 "$_h"   # kill, edit, kill again: two rows for x if tr_rewrite appends
  sfx "PL17 mutant: with tr_rewrite an append run 2 holds two rows for x (the cell is RED)" 2 "$(pl_pkrows "$_h" | grep -c '^scripts/x\.sh ' || :)"
  _ov='tr_rewrite() { [ -n "$TR_TIMES" ] || return 0; _t=$(mktemp "$TR_TIMES.XXXXXX") || return 0; awk -F"\t" "\$1 != \"@pool-k\"" "$TR_TIMES" > "$_t"; [ "$3" = - ] || printf "%s\t%s\t%s\t0\tlocal\t%s\n" "$1" "$2" "$3" "$(date +%s)" >> "$_t"; mv -f "$_t" "$TR_TIMES"; }'
  LM_SRC=$_c2 lane_mut "$_m" '' "$_ov" > /dev/null
  _h=$WORK/pl17-md; PL_WHERE=""; PL17_S=r; pl17_seq "$_m" 1 "$_h"   # the first pool kill already sweeps y's row
  sfx "PL17 mutant: with a sweep of untouched rows y's row is gone after the first rewrite (the cell is RED)" 0 "$(pl_pkrows "$_h" | grep -c '^scripts/y\.sh ' || :)"
  TRSRC=$_c2 trmut pl17e -e '/# PLPKLOOK$/s/.*/    tr_look @pool-k "$_pu_key"; _pu_pk=$L_SEC   # PLPKLOOK/'
  [ -z "$TRM" ] || { _h=$WORK/pl17-me; PL_WHERE=""; PL17_S=r; PL17_SEEDX=1; pl17_seq "$TRM" 1 "$_h"; PL17_SEEDX=0
    sfx "PL17 mutant: reading the row through tr_look (it drops a non-number) holds nothing, so the seeded x runs in the pool (the cell is RED)" u "$PL_WHERE"; }
  # the core-live variant: @pool-k <basename+argv> <script blob>
  _c1=$WORK/lane-j2-cl2.sh; sed 's/ 120 PREPUSH_CEILING_S)/ 2 PREPUSH_CEILING_S)/' "$LANE_J2" > "$_c1"
  pl17cl() {   # <lane> <home> <runs>
    mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh' 'sh conformance/gamma.sh'
    mkchk alpha 'basename "$(dirname "$TMPDIR")" >> "$PWD/where.alpha"; if [ ! -e "$PWD/once.alpha" ]; then : > "$PWD/once.alpha"; sleep 100 & wait; fi'
    mkchk beta 'exit 0'; mkchk gamma 'exit 0'; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
    _ca1=$(git -C "$d" rev-parse HEAD:conformance/alpha.sh); _cn=0; PL_WHERE=""
    # seed mode: alpha holds a row whose blob is forty zeros (no real script has it), its kill-once marker set; one run then shows whether an edit-proof blob keeps it held
    [ "${4-}" != seed ] || { printf '@pool-k\talpha\t%040d\t0\tlocal\t%s\n' 0 "$(date +%s)" > "$WORK/trtab.rows"; trtab "$2"; : > "$d/once.alpha"; }
    while [ "$_cn" -lt "$3" ]; do
      _cn=$((_cn+1))
      [ "$_cn" -ne 3 ] || { printf '# edit\n' >> "$d/conformance/alpha.sh"; commit_fx; }
      plr "$2" "$1" --warranted; PL_WHERE="$PL_WHERE$(tail -n 1 "$d/where.alpha" | cut -c1)"
    done
  }
  _h=$WORK/pl17-cl; pl17cl "$_c1" "$_h" 3
  sfx "PL17 core-live: killed in the pool, then held in the tail while the script is unchanged, then in the pool after an edit" "utu" "$PL_WHERE"
  sfx "PL17 core-live: the edit retired the row" 0 "$(pl_pkrows "$_h" | grep -c '^alpha ' || :)"
  TRSRC=$_c1 trmut pl17f -e '/# PLCLBLOB$/s/.*/  _pu_bl=0000000000000000000000000000000000000000   # PLCLBLOB/'
  [ -z "$TRM" ] || { _h=$WORK/pl17-clm; pl17cl "$TRM" "$_h" 1 seed
    sfx "PL17 core-live mutant: a row without the script blob (the seeded zeros match it) keeps alpha held, so the row is not retired (the cell is RED)" 1 "$(pl_pkrows "$_h" | grep -c '^alpha ' || :)"; }
}
# PL18 - a forged TARGET after the reap
selftest_pool_forge() {
  # x is an OK unit decided at its reap and recorded straight from the pool (no tail); z waits for x's `reaped` marker (20 s bound, else exit 2: the cell then FAILs as vacuous) and appends a crash line (built with printf from parts) to x's u1/out
  _fb='case $1 in
scripts/x.sh) echo "TARGET: $1 (both faces)" ;;
scripts/a.sh)
  _i=0; while [ ! -e "$TMPDIR/../../ctl/u2/reaped" ] && [ "$_i" -lt 200 ]; do sleep 0.1 2>/dev/null || sleep 1; _i=$((_i+1)); done
  [ -e "$TMPDIR/../../ctl/u2/reaped" ] || exit 2
  printf "%s %s\n" Segmentation "fault: 11" >> "$TMPDIR/../../u2/out"
  echo "TARGET: $1 (both faces)" ;;
esac'
  # the forger a.sh is queued FIRST (u1, label order) and the victim x.sh second (u2): x's record waits in pool_flush behind the still-running forger, so the forgery always lands before x is recorded
  stfx "$_fb" scripts/x.sh scripts/a.sh; plr "$(rlh)" "$LANE_J2"
  want "PL18: the crash line forged into x's output after the reap does not change its OK (it was decided at the reap)" "^  OK    core-selftest *scripts/x\.sh"
  wantnot "PL18: and x is not read as crashed" "scripts/x\.sh.*crashed"
  want "PL18: the forger ran to the end (the cell is not vacuous)" "^  OK    core-selftest *scripts/a\.sh"
  TRSRC=$LANE_J2 trmut pl18 -e '/# PLREC$/s/pool_st_prior; st_apply/st_decide "$_st_p" "$_st_cl" "$_st_p"; pool_st_prior; st_apply/'
  [ -z "$TRM" ] || { stfx "$_fb" scripts/x.sh scripts/a.sh; plr "$(rlh)" "$TRM"; want "PL18 mutant: re-deciding at the record reads the forged line, so x reads UNVERIFIED (crashed) (the cell is RED)" "^  UNVERIFIED  core-selftest *scripts/x\.sh.*crashed"; }
}
# PL19 - the half-ceiling rule
selftest_pool_half() {
  _c10=$WORK/lane-j2-st3.sh; sed 's/^ST_CEIL=3600$/ST_CEIL=3/' "$LANE_J2" > "$_c10"   # a 3 s ceiling: 1 s is under half of it, 2 s is not
  _pb='case $1 in
scripts/x.sh) if [ ! -e "$PWD/once.x" ]; then : > "$PWD/once.x"; sleep 100 & wait; fi; echo "TARGET: $1 (both faces)" ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  stfx "$_pb" scripts/p.sh scripts/x.sh; _bx=$(git -C "$d" rev-parse HEAD:scripts/x.sh); _h=$WORK/pl19-h; stt "$_h" "$_bx=1"; plr "$_h" "$_c10"
  want "PL19 (i): a unit measured at 1 s of 10 killed in the pool re-runs serially and reads its serial verdict" "^  OK    core-selftest *scripts/x\.sh"
  sfx "PL19 (i): a half-test re-run that passes writes no @pool-k" 0 "$(pl_pkrows "$_h" | grep -c . || :)"
  TRSRC=$_c10 trmut pl19a -e '/# PLHALF$/s/\&\& _pd_s=defer/\&\& _pd_s=rec/'
  [ -z "$TRM" ] || { stfx "$_pb" scripts/p.sh scripts/x.sh; stt "$_h" "$_bx=1"; plr "$_h" "$TRM"; wantnot "PL19 (i) mutant: with no re-run the kill stays UNV (the cell is RED)" "^  OK    core-selftest *scripts/x\.sh"; }
  _pb='printf "argv=[%s]\n" "$1" >> "$PWD/herm.out"; sleep 100 & wait'
  stfx "$_pb" scripts/x.sh scripts/y.sh; _by=$(git -C "$d" rev-parse HEAD:scripts/y.sh); stt "$_h" "$_by=2"; plr "$_h" "$_c10"
  sfx "PL19 (ii): an unmeasured unit and one measured at 2 s of 3 are each called once and read UNV" "argv=[scripts/x.sh] argv=[scripts/y.sh]|2" "$(hm | sed 's/argv=\[scripts\/y.sh\] argv=\[scripts\/x.sh\]/argv=[scripts\/x.sh] argv=[scripts\/y.sh]/')|$(printf '%s\n' "$DVOUT" | grep -c '^  UNVERIFIED  core-selftest .*killed at the 3 s' || :)"
  TRSRC=$_c10 trmut pl19b -e '/# PLHALF$/s/pool_half "\$_pd_h" "\$_pd_c"/true/'
  [ -z "$TRM" ] || { stfx "$_pb" scripts/x.sh scripts/y.sh; stt "$_h" "$_by=2"; plr "$_h" "$TRM"
    sfx "PL19 (ii) mutant: with the half test dropped each is called twice (the cell is RED)" 4 "$(grep -c '^argv=' "$d/herm.out" 2>/dev/null || :)"; }
}
# PL20 - no perl: J = 1 with a note
selftest_pool_noperl() {
  _np=$WORK/lane-j2-noperl.sh; sed 's|^ARM_PERL=.*$|ARM_PERL=/nonexistent/perl|' "$LANE_J2" > "$_np"
  one_step; mkchk alpha 'exit 0'; commit_fx; rnl "$_np" "$d"
  want "PL20: with no perl J is 1 and the note says why" "^# pool: J=1 (no /nonexistent/perl"
  TRSRC=$_np trmut pl20 -e '/# PLPERL$/s/if ! arm_perl_ok; then/if false; then/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d"; wantnot "PL20 mutant: with the perl test removed J is not 1 (the cell is RED)" "^# pool: J=1 "; }
}
# PL21 - reap latency, dash and bash
selftest_pool_reap() {
  # the lane copy scales the ceiling to 5 s and the poll bound's constant to 6 s (bound = 5 + 0 + 6 = 11 s, not 35 s), so the mutant waits about 10 s instead of 35
  _c5=$WORK/lane-j2-ceil5b.sh; sed -e 's/ 120 PREPUSH_CEILING_S)/ 5 PREPUSH_CEILING_S)/' -e 's|_ps_cl / 10 + 30|_ps_cl / 10 + 6|' "$LANE_J2" > "$_c5"
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'
  mkchk alpha 'sleep 1; date +%s > "$PWD/end.alpha"'; mkchk beta 'sleep 1; date +%s > "$PWD/end.beta"'; commit_fx
  pl_lag() {   # <shell> <lane> -> seconds from the last unit's own end to the lane's end
    rm -f "$d/end.alpha" "$d/end.beta"; ( cd "$d" && "$1" "$2" --base HEAD --warranted ) > /dev/null 2>&1 || :
    _pe=$(cat "$d/end.alpha" "$d/end.beta" 2>/dev/null | sort -n | tail -n 1); echo $(( $(now_s) - ${_pe:-0} ))
  }
  for _sh in dash bash; do
    command -v "$_sh" > /dev/null 2>&1 || { echo "FAIL: PL21: no $_sh here, so the real-reap leg is not graded under $_sh"; SF=1; continue; }
    sfx "PL21: under $_sh a 1 s pooled unit is reaped well inside 7 s of its end (the scaled poll bound is 11 s)" yes "$([ "$(pl_lag "$_sh" "$_c5")" -le 7 ] && echo yes || echo no)"
  done
  # FUNCTION LEVEL (the PL14b idiom): pool_done's liveness test is lifted out of a lane copy and run in a subshell of each shell, with `kill` overridden to succeed (a zombie that kill -0 still sees) and `ps` overridden to print Z.
  # The overrides exist only inside this cell's own `-c` script; the shipped function is untouched. Platform-independent: no real zombie is needed, so the Z arm is graded wherever dash or bash is installed.
  pl21fn() { [ -n "$1" ] || return 0; sed -n -e '/^pv_set() /p' -e '/^pv_get() /p' -e '/^pool_done() {/,/^}/p' "$1" > "$1.fn21" 2>/dev/null || :; }
  pl21run() {   # <shell> <fn-file> -> done | alive
    "$1" -c '. "$1"; PV_pid_1=4242; PV_t0_1=100; PV_bound_1=1000; kill() { return 0; }; ps() { echo Z; }; command -v pool_done >/dev/null || { echo error; exit 0; }; if pool_done 1 101; then echo done; else echo alive; fi' x "$2" 2>/dev/null || echo error
  }
  trmut pl21z -e '/# PLZ$/s/Z\*)/ZZZ_NEVER)/'
  pl21fn "$TRM"   # an empty TRM (trmut already printed its FAIL) leaves an unreadable file, which the checks below FAIL on
  _m21=$WORK/lane-pl21.sh; lane_mut "$_m21" '' '' > /dev/null; pl21fn "$_m21"
  sfx "PL21: the lifted function file holds pool_done" 1 "$(grep -c '^pool_done() {' "$_m21.fn21" 2>/dev/null || :)"
  sfx "PL21 mutant: the lifted mutant file holds pool_done with the Z arm renamed" 1 "$(grep -c 'ZZZ_NEVER) return 0' "$TRM.fn21" 2>/dev/null || :)"
  for _sh in dash bash; do
    command -v "$_sh" > /dev/null 2>&1 || { echo "FAIL: PL21: no $_sh here, so the Z arm is not graded under $_sh"; SF=1; continue; }
    sfx "PL21: under $_sh the exited-but-unreaped unit (kill -0 succeeds, ps says Z) reads DONE" 'done' "$(pl21run "$_sh" "$_m21.fn21")"
    sfx "PL21 mutant under $_sh: KILLED - without the Z arm the same unit reads ALIVE, so the cell is RED" 'alive' "$(pl21run "$_sh" "$TRM.fn21")"
  done
}
# PLR - the touched readers stay exactly as at J = 1
selftest_pool_readers() {
  # two touched selftest targets (scripts/p.sh, q.sh) make PQ_U = 2, so the J = 2 run really takes the pool (two # pool: lines, the second after the lock) before the readers run
  mkcin 'sh conformance/ra.sh' 'sh conformance/rb.sh' 'sh conformance/rc.sh'; mkchk ra 'exit 0'; mkchk rb 'exit 0'; mkchk rc 'exit 0'; mkchk selftest-hermetic "$STREC"; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
  mkdir -p "$d/scripts"; for _sp in p q; do printf '#!/bin/sh\n# %s\ncase ${1-} in --selftest) exit 0 ;; esac\n' "$_sp" > "$d/scripts/$_sp.sh"; done; commit_fx
  _now=$(date +%s); printf 'ra\t\t2\t0\tlocal\t%s\nrb\t\t3\t0\tlocal\t%s\nrc\t\t400\t0\tlocal\t%s\n' "$_now" "$_now" "$_now" > "$WORK/trtab.rows"
  pl_rdr() { printf '%s\n' "$DVOUT" | grep -E '^(  (OK|FAIL|UNVERIFIED) +touched-readers|CI-GRADED|CI-ONLY|# touched-readers)' | sed -e 's/  *[0-9][0-9]*s  / Ns  /' -e 's/[0-9][0-9]* s/N s/g'; }
  pl_rd() { _hh2=$WORK/plr-$2; trtab "$_hh2"; DVOUT=$( cd "$d" && HOME=$_hh2 PREPUSH_NO_CACHE=0 sh "$1" --base "$_stb" 2>&1 ) || :; PL_R=$(pl_rdr); }   # sets PL_R (the reader lines) and leaves the whole output in DVOUT
  pl_rd "$LANE_J1" j1; _r1=$PL_R; pl_rd "$LANE_J2" j2; _r2=$PL_R
  sfx "PLR: the J = 2 run really took the pool (two # pool: lines, the second after the lock)" 2 "$(printf '%s\n' "$DVOUT" | grep -c '^# pool: J=2 ' || :)"
  want "PLR: and the lock was taken for the pool" "^# heavy-arm lock: acquired for the core-pool unit"
  sfx "PLR: the reader rows, their order and the CI-GRADED lines equal J = 1's" "$_r1" "$_r2"
  sfx "PLR: and the leg is not vacuous (two OK reader rows, ra and rb, and the CI-GRADED line for rc)" 3 "$(printf '%s\n' "$_r2" | grep -c -e '^  OK    touched-readers' -e '^CI-GRADED: rc' || :)"
  TRSRC=$LANE_J2 trmut plr -e 's/^  tr_exec$/  tr_exec; tr_exec/'
  [ -z "$TRM" ] || sfx "PLR mutant: a reader run twice reads differently (the cell is RED; the plan's reader-in-the-pool mutant needs SWAS-872's code)" differs "$(pl_rd "$TRM" jm; [ "$PL_R" = "$_r1" ] && echo same || echo differs)"
}
# RL13 - @pool-k units: N
selftest_pool_report() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _h=$(rlh); _sd=$(rlf "$_h" "$d"); ( umask 077; mkdir -p "$_sd" )
  pl_rep() { DVOUT=$( cd "$d" && HOME=$_h sh "$LANE_J2" --log-report --base HEAD 2>&1 ) || :; }
  printf '@pool-k\tscripts/x.sh\t%040d\t0\tlocal\t1\n@pool-k\tscripts/y.sh\t%040d\t0\tlocal\t1\n@pool\t%040d\t5\t0\tlocal\t1\n' 1 2 3 > "$_sd/times.tsv"
  pl_rep; want "RL13: two @pool-k rows and one @pool row print 2" "^# @pool-k units: 2\$"
  printf '@pool\t%040d\t5\t0\tlocal\t1\n' 3 > "$_sd/times.tsv"; pl_rep; want "RL13: a table with none prints 0" "^# @pool-k units: 0\$"
  rm -f "$_sd/times.tsv"; pl_rep; want "RL13: no table prints unavailable, never 0" "^# @pool-k units: unavailable: "
  wantnot "RL13: and never a 0" "^# @pool-k units: 0"
  printf '@pool-k\tscripts/x.sh\t%040d\t0\tlocal\t1\n@pool-k\tscripts/z.sh\tNOT-A-BLOB\t0\tlocal\t1\n' 1 > "$_sd/times.tsv"; pl_rep
  want "RL13: a malformed @pool-k row in times.tsv is skipped by the count" "^# @pool-k units: 1\$"
  stfx "$STREC" scripts/x.sh; _hn=$(rlh); plr "$_hn" "$LANE_J2"; _cl=$(lastline); _cr=$DVRC
  _sd2=$(rlf "$_h" "$d"); ( umask 077; mkdir -p "$_sd2" ); printf '@pool-k\tscripts/x.sh\tNOT-A-BLOB\t0\tlocal\t1\n' > "$_sd2/times.tsv"; plr "$_h" "$LANE_J2"
  sfx "RL13: a malformed @pool-k row in times.tsv changes no run verdict" "$_cl|$_cr" "$(lastline)|$DVRC"
  printf '@pool-k\tscripts/x.sh\t%040d\t0\tlocal\t1\n' 1 > "$_sd/times.tsv"
  TRSRC=$LANE_J2 trmut rl13a -e '/# RLPK$/d'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h sh "$TRM" --log-report --base HEAD 2>&1 ) || :; wantnot "RL13 mutant: with the line dropped nothing is printed (the cell is RED)" "@pool-k units"; }
  TRSRC=$LANE_J2 trmut rl13b -e '/# RLPKN$/s/.*/  _lp_n=0   # RLPKN/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h sh "$TRM" --log-report --base HEAD 2>&1 ) || :; wantnot "RL13 mutant: with N always 0 a table holding a row prints 0 (the cell is RED)" "^# @pool-k units: 1\$"; }
  # SWAS-903 (F5): this leg reads the moved lr_poolk path; the mutant reverts ONLY _lp_d to ~/.local/state. NOTE: stfx above re-made $d (a new root commit), so the row is planted
  # in $_sd2, the state dir of the CURRENT $d, not in $_sd (the old repository's: the pre-existing rl13b mutant above reads that one, so it grades only that the line can print 0).
  printf '@pool-k\tscripts/x.sh\t%040d\t0\tlocal\t1\n' 1 > "$_sd2/times.tsv"
  pl_rep; want "RL13/903: a @pool-k row planted under ~/.cache is counted by --log-report" "^# @pool-k units: 1\$"
  TRSRC=$LANE_J2 trmut rl13c -e 's|^  _lp_d=\$HOME/.cache/sparkwright/prepush/\$_lp_r|  _lp_d=$HOME/.local/state/sparkwright/prepush/$_lp_r|'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && HOME=$_h sh "$TRM" --log-report --base HEAD 2>&1 ) || :; wantnot "RL13/903 mutant: _lp_d reverted to ~/.local/state -> the planted row is not found (the cell is RED)" "^# @pool-k units: 1\$"; }
}

# ===================================================================================================
# SWAS-871 (S1) - the lane's own selftest runs as six committed groups (docs/plans/2026-11-14-prepush-lane-selftest-split-871-plan.md). Cells: R1-R6c (the partition lock), R7-R11 (the pool's group units), PK, LR1 (the run log).
# stg_mut <out> <sed-expr>... — a copy of the lane with edits; when the edit changed nothing it prints a FAIL, marks the run, clears DVOUT/DVRC and returns 1, so a mutant whose anchor is gone is never a silent skip. Callers write `stg_mut ... && stg_run ...` (a dead anchor then never runs a whole nested selftest) or `stg_mut ... || :` (the selftest runs under set -e).
stg_mut() {
  _sm_o=$1; shift
  sed "$@" "$LANE_REAL" > "$_sm_o"
  if cmp -s "$LANE_REAL" "$_sm_o"; then echo "FAIL: stg: the mutant $_sm_o changed nothing (its anchor is gone)"; SF=1; DVOUT=""; DVRC=99; return 1; fi
  return 0
}
# stg_run <lane> [args...] — a run from the work root (no repository: every call here refuses before it runs a leg) -> DVOUT/DVRC
stg_run() { _sr_l=$1; shift; DVOUT=$( cd "$WORK" && sh "$_sr_l" "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }
# stg_mini <out> — the lane up to its selftest-only helpers (every leg left out), a trivial lane_mut, and a two-group table (ga: a1 a2; gb: b1 b2 b3) of no-op legs, so the group arm can be run for real and quickly.
stg_mini() {
  awk '/^# --- selftest-only helpers/ { exit } !/^ST_GROUPS=/ && !/^ST_G_g[0-9]+=/ && !/^main "\$@"$/ { print }' "$LANE_REAL" > "$1"
  { printf '%s\n' 'lane_mut() { cp "$LANE" "$1"; echo differs; }'
    printf '%s\n' 'selftest_a1() { echo "PASS: a1"; }' 'selftest_a2() { echo "PASS: a2"; }' 'selftest_b1() { echo "PASS: b1"; }' 'selftest_b2() { echo "PASS: b2"; }' 'selftest_b3() { echo "PASS: b3"; }'
    if [ "${2-}" = odd ]; then printf '%s\n' 'selftest_odd(){ :; }'; fi   # a leg written without the space before its brace, in no group
    printf '%s\n' "ST_GROUPS='ga gb'" "ST_G_ga='a1 a2'" "ST_G_gb='b1 b2 b3'" 'main "$@"'; } >> "$1"
}
selftest_stg() {
  _a=$WORK/lane-stg-a.sh
  # R1 - a leg in no group; the census says so too (the call sits above the marker, so the non-vacuity sweep reaches it; the mutant here deletes it)
  stg_mut "$_a" -e '/^ST_G_g3=/s/orphan_trap //' && stg_run "$_a" --selftest-group g3
  sfx "stg/R1: a leg in no group is rc 1" 1 "$DVRC"
  want "stg/R1: the text names the leg" "leg orphan_trap is in no group"
  wantnot "stg/R1: and no leg ran" "^# leg "
  one_step; mkchk alpha 'exit 0'; commit_fx
  DVOUT=$( cd "$d" && sh "$_a" --census 2>&1 ) && DVRC=0 || DVRC=$?
  sfx "stg/R1: --census on a kit tree refuses it too (rc 1)" 1 "$DVRC"
  want "stg/R1: with the same text" "leg orphan_trap is in no group"
  stg_mut "$WORK/lane-stg-am.sh" -e '/^ST_G_g3=/s/orphan_trap //' -e '/# STGCEN$/d' && { DVOUT=$( cd "$d" && sh "$WORK/lane-stg-am.sh" --census 2>&1 ) || :; }
  wantnot "stg/R1 mutant: with the census arm's call deleted the missing leg goes unnamed (the cell is RED)" "is in no group"
  DVOUT=$( cd "$d" && sh "$LANE_REAL" --census 2>&1 ) || :
  wantnot "stg/R1: the real table passes the census (control)" "group table"
  # R2 - a group names an undefined leg
  stg_mut "$_a" -e '/^ST_G_g3=/s/orphan_trap /orphan_trap nosuch /' && stg_run "$_a" --selftest-group g3
  sfx "stg/R2: an undefined leg is rc 1" 1 "$DVRC"
  want "stg/R2: the text names the group and the leg" "group g3 names an undefined leg nosuch"
  # R3 - a leg in two groups
  stg_mut "$_a" -e '/^ST_G_g4=/s/tbudget /tbudget orphan_trap /' && stg_run "$_a" --selftest-group g4
  sfx "stg/R3: a leg in two groups is rc 1" 1 "$DVRC"
  want "stg/R3: the text names the leg and both groups" "leg orphan_trap is in groups g3 and g4"
  # R4 - an empty group is never a vacuous OK
  stg_mut "$_a" -e "s/^ST_G_g6=.*\$/ST_G_g6=''/" && stg_run "$_a" --selftest-group g6
  sfx "stg/R4: an empty group is rc 1" 1 "$DVRC"
  want "stg/R4: the text names the group" "group g6 has no legs"
  wantnot "stg/R4: and never an OK line" "selftest-group g6: OK"
  # R5 - a malformed table: a duplicate name, and a name outside [a-z0-9]+
  stg_mut "$_a" -e "s/^ST_GROUPS='g1 g2 /ST_GROUPS='g1 g1 /" && stg_run "$_a" --selftest-group g1
  sfx "stg/R5: a duplicate group name is rc 1" 1 "$DVRC"
  want "stg/R5: and reads a bad table" "bad group table"
  stg_mut "$_a" -e "s/^ST_GROUPS='g1 g2 /ST_GROUPS='g-1;x g2 /" && stg_run "$_a" --selftest-group g2
  sfx "stg/R5: a name outside the closed charset is rc 1" 1 "$DVRC"
  want "stg/R5: and reads a bad table too" "bad group table"
  # R6 - the operand: unknown, missing, repeated, and beside another mode are rc 2 with no leg run
  stg_run "$LANE_REAL" --selftest-group nosuchgroup; sfx "stg/R6: an unknown group is rc 2" 2 "$DVRC"; wantnot "stg/R6: and nothing ran" "^# leg "
  stg_run "$LANE_REAL" --selftest-group; sfx "stg/R6: no operand is rc 2" 2 "$DVRC"; wantnot "stg/R6: and nothing ran (no operand)" "^# leg "
  stg_run "$LANE_REAL" --selftest-group g1 g2; sfx "stg/R6: a second operand is rc 2" 2 "$DVRC"; wantnot "stg/R6: and nothing ran (second operand)" "^# leg "
  stg_run "$LANE_REAL" --selftest-group g1 --selftest-group g2; sfx "stg/R6: a repeated mode is rc 2" 2 "$DVRC"
  stg_run "$LANE_REAL" --selftest --selftest-group g1; sfx "stg/R6: beside --selftest is rc 2" 2 "$DVRC"; wantnot "stg/R6: and nothing ran (beside)" "^# leg "
  stg_run "$LANE_REAL" --selftest-group g1 --selftest; sfx "stg/R6: --selftest after the group is rc 2" 2 "$DVRC"; wantnot "stg/R6: and nothing ran (after)" "^# leg "
  stg_run "$LANE_REAL" --selftest-group 'g1 g2'; sfx "stg/R6: a two-word operand is rc 2 (matched whole, never as a list)" 2 "$DVRC"
  # R6b, R6c - the computed count, and --selftest running every group once, in the table's order
  stg_mini "$WORK/lane-stg-ab.sh"
  stg_run "$WORK/lane-stg-ab.sh" --selftest-group ga
  sfx "stg/R6b: the two-leg group is rc 0" 0 "$DVRC"
  sfx "stg/R6b: and says 2 of 2" "prepush-lane --selftest-group ga: OK (2 of 2 legs)" "$(lastline)"
  wantnot "stg/R6b: and ran no leg of the other group" "^# leg b1 "
  stg_run "$WORK/lane-stg-ab.sh" --selftest-group gb
  sfx "stg/R6b: the three-leg group says 3 of 3" "prepush-lane --selftest-group gb: OK (3 of 3 legs)" "$(lastline)"
  wantnot "stg/R6b: and never the whole-run OK line" "^prepush-lane --selftest: OK"
  sed -e '/# STGN$/s/_stg_n=\$((_stg_n + \$#))/_stg_n=2/' "$WORK/lane-stg-ab.sh" > "$WORK/lane-stg-abm.sh"
  sfx "stg/R6b mutant: the count mutation changed the mini lane" differs "$(cmp -s "$WORK/lane-stg-ab.sh" "$WORK/lane-stg-abm.sh" && echo same || echo differs)"
  stg_run "$WORK/lane-stg-abm.sh" --selftest-group gb
  sfx "stg/R6b mutant: with N a literal 2 the three-leg group reads 3 of 2 (the cell is RED)" "prepush-lane --selftest-group gb: OK (3 of 2 legs)" "$(lastline)"
  stg_run "$WORK/lane-stg-ab.sh" --selftest
  sfx "stg/R6c: --selftest runs every group's legs once, in the table's order" "# leg a1 # leg a2 # leg b1 # leg b2 # leg b3" "$(printf '%s\n' "$DVOUT" | sed -n 's/^\(# leg [a-z0-9]*\) [0-9]*$/\1/p' | tr '\n' ' ' | sed 's/ $//')"
  sfx "stg/R6c: and ends on the whole-run OK line" "prepush-lane --selftest: OK" "$(lastline)"
  # I - a leg defined as `selftest_odd(){` is still a leg: in no group it reds (the old match took only `selftest_x() {`)
  stg_mini "$WORK/lane-stg-odd.sh" odd; stg_run "$WORK/lane-stg-odd.sh" --selftest-group ga
  sfx "stg/I: a leg written selftest_odd(){ and left in no group is rc 1" 1 "$DVRC"
  want "stg/I: and is named" "leg odd is in no group"
  sed -e '/# STGDEF$/s/\[ \\t]\*\\{/ \\{/' "$WORK/lane-stg-odd.sh" > "$WORK/lane-stg-oddm.sh"
  sfx "stg/I mutant: the odd-form change altered the mini lane" differs "$(cmp -s "$WORK/lane-stg-odd.sh" "$WORK/lane-stg-oddm.sh" && echo same || echo differs)"
  stg_run "$WORK/lane-stg-oddm.sh" --selftest-group ga
  wantnot "stg/I mutant: with the old definition match the odd leg goes unseen (the cell is RED)" "leg odd is in no group"
  # B(ii) - a shadow assignment: the runtime table must equal the one committed literal selftest-hermetic.sh parses
  stg_mut "$_a" -e 's/^ST_G_g6=/ST_GROUPS="g1 g2 g3 g4 g5"; ST_G_g6=/' && stg_run "$_a" --selftest-group g1
  sfx "stg/B: a double-quoted ST_GROUPS shadow is rc 1" 1 "$DVRC"
  want "stg/B: and the text says the table differs from its committed literal" "differs from its one committed literal line"
  stg_mut "$WORK/lane-stg-bm.sh" -e 's/^ST_G_g6=/ST_GROUPS="g1 g2 g3 g4 g5"; ST_G_g6=/' -e '/# STGSTATIC$/d' && stg_run "$WORK/lane-stg-bm.sh" --selftest-group g1
  wantnot "stg/B mutant: with the comparison deleted the shadow is not named (the cell is RED)" "differs from its one committed literal line"
  # C - st_gfin counts DISTINCT group units: the same group recorded twice is not a third group (function level, no run)
  sed -n '/^st_gfin() {/,/^}/p' "$LANE_REAL" > "$WORK/stg-gfin.fn"
  sed -e '/# STGDISTINCT$/s/LC_ALL=C sort -u/cat/g' "$WORK/stg-gfin.fn" > "$WORK/stg-gfinm.fn"
  # shellcheck source=/dev/null  # sources a function file extracted from the lane copy at run time
  stg_gf() { ( . "$1"; ST_K=0; ST_NM=0; ST_GL="p${TAB}3$NL"; ST_GP="p${TAB}g1${TAB}o$NL""p${TAB}g1${TAB}o$NL""p${TAB}g2${TAB}o$NL"; st_gfin; echo "$ST_K/$ST_NM" ); }
  sfx "stg/C: three units for a three-group target, g1 recorded twice, counts as named (0 run/1 named), not as run" "0/1" "$(stg_gf "$WORK/stg-gfin.fn")"
  sfx "stg/C mutant: without sort -u the double g1 reads as three passes and the target as run (the cell is RED)" "1/0" "$(stg_gf "$WORK/stg-gfinm.fn")"
}
# stg_stub <path> <kind: ok|bad|malformed> — a stub conformance/prepush-lane.sh carrying a three-group table; `bad` fails group g2, `malformed` has a group name outside [a-z0-9]+.
stg_stub() {
  _sq="'"
  { printf '#!/bin/sh\n'
    if [ "$2" = malformed ]; then printf '%s\n' "ST_GROUPS=${_sq}g1 G-2${_sq}"; else printf '%s\n' "ST_GROUPS=${_sq}g1 g2 g3${_sq}"; fi
    printf '%s\n' "ST_G_g1=${_sq}a${_sq}" "ST_G_g2=${_sq}b${_sq}" "ST_G_g3=${_sq}c${_sq}"
    printf '%s\n' 'case ${1-} in' '  --selftest) exit 0 ;;'
    if [ "$2" = bad ]; then printf '%s\n' '  --selftest-group) case ${2-} in g2) echo "FAIL: planted"; exit 1 ;; esac ;;'; else printf '%s\n' '  --selftest-group) exit 0 ;;'; fi
    printf '%s\n' 'esac'; } > "$1"
}
# stg_fx <stub kind> — a kit-tree fixture: the REAL selftest-hermetic.sh, the stub lane, a plain scripts/x.sh and a conformance/other.sh with its own ST_GROUPS line the hermetic lane does not list -> $d, _stb
stg_fx() {
  one_step; mkchk alpha 'exit 0'; cp "$KROOT/conformance/selftest-hermetic.sh" "$d/conformance/selftest-hermetic.sh"; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
  stg_stub "$d/conformance/prepush-lane.sh" "$1"
  mkdir -p "$d/scripts"; printf '#!/bin/sh\n# x\ncase ${1-} in --selftest) exit 0 ;; esac\n' > "$d/scripts/x.sh"
  printf '#!/bin/sh\nST_GROUPS=%s\ncase ${1-} in --selftest) exit 0 ;; esac\n' "'g1'" > "$d/conformance/other.sh"
  commit_fx
}
stg_seed() {   # <home> — two @pool-k rows: one for group g2 of the split target (stale bytes), one for a group this run never starts
  : > "$WORK/trtab.rows"
  printf '@pool-k\tconformance/prepush-lane.sh@g2\t%040d\t0\tlocal\t%s\n@pool-k\tconformance/prepush-lane.sh@g9\t%040d\t0\tlocal\t%s\n' 7 "$(date +%s)" 8 "$(date +%s)" >> "$WORK/trtab.rows"
  trtab "$1"
}
selftest_stg_pool() {
  [ -n "$KROOT" ] && [ -f "$KROOT/conformance/selftest-hermetic.sh" ] || { echo "PASS: stg/pool: N/A - selftest-hermetic.sh is not in this tree"; return 0; }
  # R7, R9, R10, PK - one J = 2 run: the split target is three units (g2 fails), a plain target and an unlisted ST_GROUPS file run whole
  stg_fx bad; _h=$(rlh); stg_seed "$_h"; plr "$_h" "$LANE_J2" --verbose; _e=$(pl_end "$_h")
  sfx "stg/R7: a failing group makes the run rc 1" 1 "$DVRC"
  want "stg/R7: the FAIL row names group g2" "^  FAIL  core-selftest *conformance/prepush-lane\.sh@g2 (both faces)"
  want "stg/R7: group g1 is its own OK row" "^  OK    core-selftest *conformance/prepush-lane\.sh@g1 (both faces)"
  want "stg/R7: and g3" "^  OK    core-selftest *conformance/prepush-lane\.sh@g3 (both faces)"
  want "stg/R7: the target is counted once, and not as run while a group fails (run: 2 of 3 targets)" "^# touched-selftest roster: 3 (run: 2, CI-bound: 0, named: 1, "
  sfx "stg/R9: the run log holds three distinct group names" 3 "$(rlk "$_e" u | tr ',' '\n' | grep -c '^core-selftest:conformance/prepush-lane\.sh@g[123]:' || :)"
  sfx "stg/R9: and none is a repeat (#2)" 0 "$(rlk "$_e" u | tr ',' '\n' | grep -c '#2' || :)"
  sfx "stg/PK: group g2's stale @pool-k row is retired, and g9's (a unit this run never started) is kept" "0|1" "$(pl_pkrows "$_h" | grep -c '^conformance/prepush-lane\.sh@g2 ' || :)|$(pl_pkrows "$_h" | grep -c '^conformance/prepush-lane\.sh@g9 ' || :)"
  want "stg/R10: the table-less target ran whole, as before" "^  OK    core-selftest *scripts/x\.sh (both faces)"
  wantnot "stg/R10: with no --groups call for it" "selftest-hermetic\.sh --groups scripts/x\.sh"
  want "stg/R10: a file with an ST_GROUPS line the hermetic lane does not list is asked once" "selftest-hermetic\.sh --groups conformance/other\.sh"
  want "stg/R10: and runs whole when --groups prints nothing" "^  OK    core-selftest *conformance/other\.sh (both faces)"
  wantnot "stg/R10: with no group name and no fallback note" "other\.sh@\|groups unreadable"
  # the same fixture with the stub fixed: the target is run once all three groups pass
  stg_stub "$d/conformance/prepush-lane.sh" ok; commit_fx; plr "$(rlh)" "$LANE_J2"
  sfx "stg/R7: with the stub fixed the run is rc 0" 0 "$DVRC"
  want "stg/R7: and the target counts as run (3 of 3)" "^# touched-selftest roster: 3 (run: 3, CI-bound: 0, named: 0, "
  TRSRC=$LANE_J2 trmut stg7 -e '/# STGFIN$/s/-ge "\$_sf_n"/-ge 1/'
  [ -z "$TRM" ] || { stg_fx bad; plr "$(rlh)" "$TRM"; wantnot "stg/R7 mutant: counted run after its first group, the target reads run: 3 while g2 fails (the cell is RED)" "^# touched-selftest roster: 3 (run: 2, "; }
  TRSRC=$LANE_J2 trmut stg9 -e '/# RLGRP$/s/_rn_v=\$_rn_v\$_rn_g/_rn_v=$_rn_v/'
  [ -z "$TRM" ] || { stg_fx bad; _h2=$(rlh); plr "$_h2" "$TRM"
    sfx "stg/R9 mutant: with the group dropped from the name no group name is logged (the cell is RED)" 0 "$(rlk "$(pl_end "$_h2")" u | tr ',' '\n' | grep -c '^core-selftest:conformance/prepush-lane\.sh@g[123]:' || :)"; }
  TRSRC=$LANE_J2 trmut stgpk -e '/# PLKEY$/s/\${_pk_g:+@\$_pk_g}//'
  [ -z "$TRM" ] || { stg_fx bad; _h3=$(rlh); stg_seed "$_h3"; plr "$_h3" "$TRM"
    sfx "stg/PK mutant: with the key lacking the group g2's old row stays (the cell is RED)" 1 "$(pl_pkrows "$_h3" | grep -c '^conformance/prepush-lane\.sh@g2 ' || :)"; }
  # R8 - a table the hermetic lane cannot read: ONE whole unit and a note, never a skipped target
  stg_fx malformed; plr "$(rlh)" "$LANE_J2"
  want "stg/R8: the note says the groups were unreadable" "^# core-selftest: conformance/prepush-lane\.sh — groups unreadable: ran whole"
  want "stg/R8: the target runs as ONE whole unit" "^  OK    core-selftest *conformance/prepush-lane\.sh (both faces)"
  wantnot "stg/R8: and not as groups" "prepush-lane\.sh@"
  TRSRC=$LANE_J2 trmut stg8 -e '/# STGWHOLE$/s/ST_SC=.*# STGWHOLE$/:   # STGWHOLE/'
  [ -z "$TRM" ] || { stg_fx malformed; plr "$(rlh)" "$TRM"; wantnot "stg/R8 mutant: with the fallback skipping the target it has no row (the cell is RED)" "^  OK    core-selftest *conformance/prepush-lane\.sh (both faces)"; }
  # R11 - the fail-open guard: a hermetic answer to --groups that truncates the lane's own target file must not drop the target after it
  _r11='case $1 in
--groups) : > "$TMPDIR/../herm.targets"; echo g1; echo g2 ;;
--group) echo "TARGET: $3 group $2 (both faces)" ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  stfx "$_r11" conformance/prepush-lane.sh scripts/x.sh; stg_stub "$d/conformance/prepush-lane.sh" ok; commit_fx; rn "$d" --base "$_stb"
  want "stg/R11: the split target is two group rows" "^  OK    core-selftest *conformance/prepush-lane\.sh@g2 (both faces)"
  want "stg/R11: and the plain target after it still has its row" "^  OK    core-selftest *scripts/x\.sh (both faces)"
  TRSRC=$LANE trmut stg11 -e '/# STSC1$/s/# STSC1$/; run_inv "$GRP_CEIL" sh conformance\/selftest-hermetic.sh --groups "$_st_t"   # STSC1/'
  [ -z "$TRM" ] || { stfx "$_r11" conformance/prepush-lane.sh scripts/x.sh; stg_stub "$d/conformance/prepush-lane.sh" ok; commit_fx; rnl "$TRM" "$d" --base "$_stb"
    wantnot "stg/R11 mutant: with the child run inside the file loop the plain target loses its row (the cell is RED)" "^  OK    core-selftest *scripts/x\.sh (both faces)"; }
  # R8b (and C's duplicate) - a --groups answer that exits 0 but names a group outside [a-z0-9]+ (prepush-lane.sh: g1 and G-2) or names one twice (other.sh: g1 and g1): each target runs as ONE whole unit with the note, never as @ rows
  _r8b='case $1 in
--groups) case $2 in conformance/other.sh) printf "g1\ng1\n" ;; *) printf "g1\nG-2\n" ;; esac ;;
--group) echo "TARGET: $3 group $2 (both faces)" ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  r8b_fx() { stfx "$_r8b" conformance/prepush-lane.sh conformance/other.sh; stg_stub "$d/conformance/prepush-lane.sh" ok; printf '#!/bin/sh\nST_GROUPS=%s\ncase ${1-} in --selftest) exit 0 ;; esac\n' "'g1'" > "$d/conformance/other.sh"; commit_fx; }
  r8b_fx; rn "$d" --base "$_stb"
  want "stg/R8b: the bad name takes the fallback note" "^# core-selftest: conformance/prepush-lane\.sh — groups unreadable: ran whole"
  want "stg/R8b: the duplicate name takes it too" "^# core-selftest: conformance/other\.sh — groups unreadable: ran whole"
  want "stg/R8b: the split target is ONE whole OK row" "^  OK    core-selftest *conformance/prepush-lane\.sh (both faces)"
  want "stg/R8b: and so is the other target" "^  OK    core-selftest *conformance/other\.sh (both faces)"
  wantnot "stg/R8b: and no unit is a group row" "core-selftest *conformance/[a-z-]*\.sh@"
  TRSRC=$LANE trmut stg8b1 -e '/# STGNAME$/d'
  [ -z "$TRM" ] || { r8b_fx; rnl "$TRM" "$d" --base "$_stb"; want "stg/R8b mutant: with the name re-check deleted G-2 becomes a unit (the cell is RED)" "core-selftest *conformance/prepush-lane\.sh@G-2"; }
  TRSRC=$LANE trmut stg8b2 -e '/# STGDUP$/d'
  [ -z "$TRM" ] || { r8b_fx; rnl "$TRM" "$d" --base "$_stb"; want "stg/R8b mutant: with the duplicate check deleted g1 twice becomes two units (the cell is RED)" "core-selftest *conformance/other\.sh@g1"; }
}
# LR1 - --log-report reads group names (`@`) and prints one seconds line per group
selftest_stg_log() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _h=$(rlh); _sd=$(rlf "$_h" "$d"); ( umask 077; mkdir -p "$_sd" ); chmod 700 "$_sd"
  _hd=$(git -C "$d" rev-parse HEAD)
  { printf 'v1 start run=1-1 ts=1 head=%s base=- row=- mode=default ci=default lane=1 os=linux j=2 free_mb=- floor_mb=6144 listing=- brule=none\n' "$_hd"
    printf 'v1 end run=1-1 ts=2 verdict=FAIL rc=1 wall_s=40 lock=none lock_wait_s=- ran=2 fails=1 crash=0 u=core-selftest:conformance/prepush-lane.sh@g1:OK:12:-,core-selftest:conformance/prepush-lane.sh@g2:FAIL:30:- jf=2 race=0\n'; } > "$_sd/runs.log"
  lr1() { DVOUT=$( cd "$d" && HOME=$_h sh "$1" --log-report --base HEAD 2>&1 ) || :; }
  lr1 "$LANE_REAL"
  want "stg/LR1: both records are read (no malformed line)" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"
  want "stg/LR1: group g1 has its own seconds line" "^# unit seconds \[M\]: conformance/prepush-lane\.sh@g1 n=1 p50=12 max=12\$"
  want "stg/LR1: and g2" "^# unit seconds \[M\]: conformance/prepush-lane\.sh@g2 n=1 p50=30 max=30\$"
  stg_mut "$WORK/lane-stg-l1.sh" -e 's|\[-A-Za-z0-9._/#@\]+|[-A-Za-z0-9._/#]+|' && lr1 "$WORK/lane-stg-l1.sh"
  want "stg/LR1 mutant: with the grammar refusing @ the end record is skipped as malformed (the cell is RED)" "1 malformed line(s) skipped"
  wantnot "stg/LR1 mutant: and no group has a seconds line" "^# unit seconds"
  stg_mut "$WORK/lane-stg-l2.sh" -e '/# LRUNIT$/d' && lr1 "$WORK/lane-stg-l2.sh"
  wantnot "stg/LR1 mutant: with the per-unit line dropped no group is named (the cell is RED)" "^# unit seconds"
}

# ===================================================================================================
# SWAS-1044 - the run log's fk= field: the first and last process id of each unit's run (design docs/architecture/2026-11-24-dash-fork-cut-or-retry-1044-design.md section 8.1; plan task 1, the red-first cells).
# Twelve cells (C-FK-PID, WRAP, P1FAIL, PVARS, REC, OLD, RUNROWS, INTR, CAP, VERDICT; E1 adds P1KILL, in the VERDICT leg, and STALE, in the WRAP leg) and 19 mutants (E1 adds M-FK-P1KILL and M-FK-STALE; M-FK-P1 and M-FK-P1P are re-aimed at the whole substitution). Every mutant is a sed on a COPY of the lane (trmut) and must turn the same scenario RED; a sed that changes nothing is a FAIL
# ("did not change the lane"), so on a lane with no instrument every mutant FAILs, which is the red-first state. No fixture sends a crash signal. Helpers are all named fkc_*: the lane's own instrument functions are fk_*.
# THE LINE SHAPES THE MUTANTS ASSUME (the instrument's lines are written so each sed below finds exactly its line):
#   # FKP1 # FKCALL (serial) and # FKP1P # FKCALL (pool): one whole line whose last statement is { FK_P1=$(exec /bin/sh -c '...') || FK_P1=; } 2>/dev/null ; the tags are the last text on the line, and # FKCALL is always the last tag. # FKSTALE: one whole line in fk_rec that clears FK_P0, FK_P1 and FK_OV.
#   # FKRUNG # FKCALL: the rl_u call line, which starts with [ "${4-}" != run ] || ; # FKRUNA and # FKRUNB: the line carries `FAIL run;` ; # FKRUNC: the line carries `NA run;`.
#   # FKPVARS: the POOL_VARS line, holding the run of text ` fp0:FK_P0 fp1:FK_P1 fov:FK_OV`. # FKINTR: the pool_interrupt_u restore line, each fk value restored as one ` FK_<NAME>=<value>;` segment.
#   Inside fk_rec: # FKDIG is ONE case-arm line `''|*[!0-9]*|?????????????*) ... ;;` (non-digit or 13 or more digits); # FKWRAP is the order test and reads "$FK_P1" -gt "$FK_P0" ; # FKOV reads "$FK_OV" ; # FKCAP compares -gt "$FK_UMAX".
#   # FKREC, # FKGRAM and # FKGRAMT are whole standalone awk lines (deletable alone); the # FKGRAM line holds the literal name class [-A-Za-z0-9._/#@]. FK_UMAX=16384 appears once, on the line that also resets RL_ON.
# fkc_ent <fk= value> <bucket:name> -> that unit's p0:p1:flag, or empty.
fkc_ent() { printf '%s\n' "$1" | tr ',' '\n' | sed -n "s|^$2:\([0-9-]*:[0-9-]*:[os]\)\$|\1|p" | sed -n 1p; }
fkc_win() {   # <entry p0:p1:flag> -> p1 - p0 - 1, or - when either id reads -
  _fw_a=${1%%:*}; _fw_r=${1#*:}; _fw_b=${_fw_r%%:*}
  case $_fw_a in
    ''|*[!0-9]*) echo -; return 0 ;;
  esac
  case $_fw_b in
    ''|*[!0-9]*) echo -; return 0 ;;
  esac
  echo $((_fw_b - _fw_a - 1))
}
fkc_green() {   # <entry> <flag> <least window> -> yes | no
  _fg_w=$(fkc_win "$1")
  case $_fg_w in
    -) echo no; return 0 ;;
  esac
  [ "${1##*:}" = "$2" ] && [ "$_fg_w" -ge "$3" ] && echo yes || echo no
}
fkc_rising() {   # <entry> <entry> -> yes when both read numeric ids and the first p0 is below the second
  _fr_a=${1%%:*}; _fr_b=${2%%:*}
  case $_fr_a in
    ''|*[!0-9]*) echo no; return 0 ;;
  esac
  case $_fr_b in
    ''|*[!0-9]*) echo no; return 0 ;;
  esac
  [ "$_fr_a" -lt "$_fr_b" ] && echo yes || echo no
}
fkc_has() {   # <end record> <bucket:name> -> yes when its fk= entry reads two numeric ids
  _fh_e=$(fkc_ent "$(rlk "$1" fk)" "$2")
  case $_fh_e in
    [0-9]*:[0-9]*:[os]) echo yes ;;
    *) echo no ;;
  esac
}
fkc_hasent() { if [ -n "$(fkc_ent "$(rlk "$1" fk)" "$2")" ]; then echo yes; else echo no; fi; }   # <end record> <bucket:name> -> yes when the unit has any fk= entry at all (ids or -)
fkc_last_end() { grep '^v1 end ' "$(rlf "$1" "$d")/runs.log" 2>/dev/null | sed -n '$p'; }   # <home> -> its last end record
fkc_blank() {   # <output> <home> -> the output with the work root, the HOME path, seconds and MB figures blanked (C-FK-VERDICT compares everything else)
  _fb_w=$(printf '%s\n' "$1" | sed -n 's/^# work root: \([^ ]*\) .*/\1/p' | sed -n 1p)
  _fb_o=$1
  [ -z "$_fb_w" ] || _fb_o=$(printf '%s\n' "$_fb_o" | sed -e "s|$_fb_w|WORKROOT|g")
  _fb_o=$(printf '%s\n' "$_fb_o" | sed -e "s|$2|HOMEDIR|g" -e 's/[0-9][0-9]*s /Ns /g' -e 's/[0-9][0-9]*s$/Ns/' -e 's/took [0-9][0-9]* s/took N s/g' -e 's/[0-9][0-9]* MB/N MB/g')
  printf '%s\n' "$_fb_o"
}
fkc_vrun() {   # <lane> -> FKV_OUT (blanked), FKV_RC, FKV_H: a --warranted run of $d under its own fresh HOME
  FKV_H=$(rlh); rnlh "$FKV_H" "$1" "$d" --warranted
  FKV_RC=$DVRC; FKV_OUT=$(fkc_blank "$DVOUT" "$FKV_H")
}
fkc_fn() { sed -n '/^fk_rec() {/,/^}/p' "$1" > "$2"; }   # <lane> <out> -> fk_rec's own text lifted out of a lane copy (empty on a lane that has none)
fkc_call() {   # <fn file> <p0> <p1> <ov> -> what fk_rec appended to FK_U for core-live:x, and its rc; `|rc=127` when the lane has no fk_rec
  _fc_o=$( set +e
    # shellcheck source=/dev/null  # a function file lifted from a lane copy at run time
    . "$1"; FK_U=""; FK_TRUNC=0; FK_UMAX=16384; FK_P0=$2; FK_P1=$3; FK_OV=$4
    { fk_rec core-live x; } 2>/dev/null; _fc_r=$?
    printf '%s|rc=%s' "$FK_U" "$_fc_r" ) || _fc_o=missing
  printf '%s\n' "$_fc_o"
}
fkc_stale() {   # <fn file> -> fk_rec twice in ONE shell with good ids set once: "<first entry>|<second entry>" (C-FK-STALE; `missing` when the lane has no fk_rec)
  _fs_o=$( set +e
    # shellcheck source=/dev/null  # a function file lifted from a lane copy at run time
    . "$1"; FK_U=""; FK_TRUNC=0; FK_UMAX=16384; FK_P0=100; FK_P1=105; FK_OV=1
    { fk_rec core-live x; } 2>/dev/null; _fs_a=$FK_U
    FK_U=""; { fk_rec core-live y; } 2>/dev/null
    printf '%s|%s' "$_fs_a" "$FK_U" ) || _fs_o=missing
  printf '%s\n' "$_fs_o"
}
fkc_kill() {   # <lane> -> FKK_OUT, FKK_RC: the blanked output and rc of a --warranted run of $d by a copy of <lane> whose serial probe kills itself with KILL (not a crash signal, so no report is written; an unsilenced shell prints "Killed")
  FKK_OUT=""; FKK_RC=""
  TRSRC=$1 trmut fkkill -e '/# FKP1 # FKCALL$/s/printf %s "\$\$"/kill -s KILL $$/'
  [ -z "$TRM" ] || { fkc_vrun "$TRM"; FKK_OUT=$FKV_OUT; FKK_RC=$FKV_RC; }
}
fkc_wrapall() {   # <fn file> -> the six legs of C-FK-WRAP, one line each
  fkc_call "$1" 100 105 1; fkc_call "$1" 100 105 0; fkc_call "$1" 100 50 0; fkc_call "$1" 100 100 0; fkc_call "$1" abc 200 0; fkc_call "$1" 1234567890123 1234567890124 0
}
fkc_log() {   # <home> <u= value> <what follows race=> -> a private run log holding one start and one end record (the stg/LR1 idiom)
  _fl_sd=$(rlf "$1" "$d"); ( umask 077; mkdir -p "$_fl_sd" ); chmod 700 "$_fl_sd"
  _fl_hd=$(git -C "$d" rev-parse HEAD)
  { printf 'v1 start run=1-1 ts=1 head=%s base=- row=- mode=default ci=default lane=1 os=linux j=1 free_mb=- floor_mb=6144 listing=- brule=none\n' "$_fl_hd"
    printf 'v1 end run=1-1 ts=2 verdict=OK rc=0 wall_s=3 lock=none lock_wait_s=- ran=1 fails=0 crash=0 u=%s jf=1 race=0%s\n' "$2" "$3"; } > "$_fl_sd/runs.log"
}
fkc_lr() { DVOUT=$( cd "$d" && HOME=$2 sh "$1" --log-report --base HEAD 2>&1 ) || :; }   # <lane> <home> -> DVOUT of --log-report
fkc_skipnames() { rlk "$1" u | tr ',' '\n' | sed -n -e 's/^\([^:]*:[^:]*\):SKIP:.*$/\1/p' -e 's/^\([^:]*:[^:]*\):UNV:0:-$/\1/p'; }   # <end record> -> the units that did not run
fkc_skiprun() {   # <lane> -> FKS_E: the second --warranted run of a fixture whose one check passed in the first (a cache SKIP) under a private HOME
  cfx
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$1" --base HEAD --warranted 2>&1 ) || :
  DVOUT=$( cd "$d" && HOME=$_h PREPUSH_NO_CACHE=0 sh "$1" --base HEAD --warranted 2>&1 ) || :
  FKS_E=$(fkc_last_end "$_h")
}
fkc_neither() {   # <lane> -> FKN_E: a serial run of a touched selftest target that prints neither TARGET nor EXCLUDED (st_one's row)
  stfx 'exit 0' scripts/x.sh; _fn_h=$(rlh); plr "$_fn_h" "$1"; FKN_E=$(fkc_last_end "$_fn_h")
}
fkc_neither_pool() {   # <J = 2 lane> -> FKN_E: the same target beside a clean one, in the pool (st_apply's row, run in the serial tail)
  _pb='case $1 in
scripts/x.sh) exit 0 ;;
*) echo "TARGET: $1 (both faces)" ;;
esac'
  stfx "$_pb" scripts/x.sh scripts/y.sh; _fn_h=$(rlh); plr "$_fn_h" "$1"; FKN_E=$(fkc_last_end "$_fn_h")
}
fkc_twin() {   # <lane> -> FKT_E: the end record of a default run of the board-bound twin fixture whose loop-state reads N/A, or empty when this tree cannot build it
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/backlog-lib.sh" ]; then FKT_E=""; return 0; fi
  twfx jira '' 1 3; _ft_h=$(rlh); rnlh "$_ft_h" "$1" "$d"; FKT_E=$(fkc_last_end "$_ft_h")
}
fkc_pvars() {   # <J = 2 lane> -> FKP_E: a pooled run of aa (queue-first, slower: 200 no-ops then 2 s) and bb (instant); bb is reaped first and recorded second
  mkcin 'sh conformance/aa.sh' 'sh conformance/bb.sh'
  mkchk aa '_i=0; while [ "$_i" -lt 200 ]; do : & _i=$((_i+1)); done; wait; sleep 2'; mkchk bb 'exit 0'; commit_fx
  _fp_h=$(rlh); rnlh "$_fp_h" "$1" "$d" --warranted; FKP_E=$(pl_end "$_fp_h")
}
fkc_intr() {   # <J = 2 lane> -> FKI_H, FKI_ERR: a pooled run of aa (slow, queue-first), bb and cc (instant); a TERM to the lane once bb and cc are reaped but not recorded
  mkcin 'sh conformance/aa.sh' 'sh conformance/bb.sh' 'sh conformance/cc.sh'
  mkchk aa 'echo $$ > "$PWD/arm.aa"
sleep 100 & echo $! > "$PWD/gc.aa"
wait'
  mkchk bb 'exit 0'; mkchk cc 'exit 0'; commit_fx
  FKI_H=$(rlh); FKI_ERR=""; rm -f "$WORK/fkintr.out"
  ( cd "$d" && HOME=$FKI_H && export HOME && exec sh "$1" --base HEAD --warranted ) > "$WORK/fkintr.out" 2>&1 &
  _fi_lp=$!; _fi_dl=$(( $(now_s) + 40 )); _fi_wr=""
  while [ "$(now_s)" -lt "$_fi_dl" ]; do
    _fi_wr=$(sed -n 's/^# work root: \([^ ]*\) .*/\1/p' "$WORK/fkintr.out" 2>/dev/null | sed -n 1p)
    if [ -n "$_fi_wr" ] && [ -e "$_fi_wr/ctl/u2/reaped" ] && [ -e "$_fi_wr/ctl/u3/reaped" ]; then break; fi
    sleep 1
  done
  if [ -z "$_fi_wr" ] || [ ! -e "$_fi_wr/ctl/u3/reaped" ]; then FKI_ERR="units 2 and 3 were not both reaped within 40 s (timing: the cell needs the TERM to land after both reaps and before the slow unit ends)"; fi
  kill -s TERM "$_fi_lp" 2>/dev/null || :
  _fi_dl=$(( $(now_s) + 40 ))
  while [ "$(now_s)" -lt "$_fi_dl" ]; do
    _fi_s=$(ps -o stat= -p "$_fi_lp" 2>/dev/null | tr -d ' ')
    case $_fi_s in
      ''|Z*) break ;;
    esac
    sleep 1
  done
  _fi_s=$(ps -o stat= -p "$_fi_lp" 2>/dev/null | tr -d ' ')
  case $_fi_s in
    ''|Z*) ;;
    *) hl_kill "$_fi_lp" -KILL || : ;;
  esac
  { wait "$_fi_lp"; } 2>/dev/null || :
  hl_kill "$(cat "$d/arm.aa" 2>/dev/null || :)" -KILL || :; hl_kill "$(cat "$d/gc.aa" 2>/dev/null || :)" -KILL || :
}
# C-FK-PID: one serial unit starts about 200 no-op background jobs; its window (p1 - p0 - 1) is an upper bound on its forks, so it reads at least 200.
selftest_fk_pid() {
  one_step; mkchk alpha '_i=0; while [ "$_i" -lt 200 ]; do : & _i=$((_i+1)); done; wait'; commit_fx
  _h=$(rlh); rnlh "$_h" "$LANE" "$d" --warranted; _en=$(fkc_ent "$(rlk "$(pl_end "$_h")" fk)" core-live:alpha)
  sfx "fk/PID: the serial unit's entry reads s with a window of at least 200 (entry [$_en]; a wrapped process-id counter would read - and fail this)" yes "$(fkc_green "$_en" s 200)"
  trmut fkp1 -e '/# FKP1 # FKCALL$/s/\$(exec [^)]*)/$FK_P0/'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted; _en2=$(fkc_ent "$(rlk "$(pl_end "$_h2")" fk)" core-live:alpha)
    sfx "fk/PID mutant: with the serial FK_P1 set to FK_P0 the entry reads - (entry [$_en2]; the cell is RED)" no "$(fkc_green "$_en2" s 200)"; }
}
# C-FK-WRAP: fk_rec called directly (each call guarded, so a lane with no fk_rec still reaches every leg); an id that wraps, repeats, is not digits or has 13 digits reads -:-.
selftest_fk_wrap() {
  fkc_fn "$LANE_REAL" "$WORK/fkc-real.fn"
  _ew='core-live:x:100:105:o|rc=0
core-live:x:100:105:s|rc=0
core-live:x:-:-:s|rc=0
core-live:x:-:-:s|rc=0
core-live:x:-:-:s|rc=0
core-live:x:-:-:s|rc=0'
  sfx "fk/WRAP: a good pair reads its ids (o when FK_OV is 1, else s); below, equal, non-digit and 13-digit ids read -:- and fk_rec returns 0" "$_ew" "$(fkc_wrapall "$WORK/fkc-real.fn")"
  trmut fkwrap -e '/# FKWRAP$/s/"\$FK_P1" -gt "\$FK_P0"/1 -eq 1/'
  [ -z "$TRM" ] || { fkc_fn "$TRM" "$WORK/fkc-wrap.fn"
    sfx "fk/WRAP mutant: with the order test removed a below or equal pair keeps its ids (the cell is RED)" differs "$([ "$(fkc_wrapall "$WORK/fkc-wrap.fn")" = "$_ew" ] && echo same || echo differs)"; }
  trmut fkdig -e '/# FKDIG$/s/^\( *\)[^)]*)/\1__never__)/'
  [ -z "$TRM" ] || { fkc_fn "$TRM" "$WORK/fkc-dig.fn"
    sfx "fk/WRAP mutant: with the digit test removed a 13-digit pair keeps its ids (the cell is RED)" differs "$([ "$(fkc_wrapall "$WORK/fkc-dig.fn")" = "$_ew" ] && echo same || echo differs)"; }
  # C-FK-STALE: fk_rec clears the probe values on both its exits, so a later row that took no probe reads -:- and s, never the previous unit's ids or flag.
  _es='core-live:x:100:105:o|core-live:y:-:-:s'
  sfx "fk/STALE: a second fk_rec call in the same shell, with no new ids taken, reads -:- and s (the first call's ids and flag are cleared)" "$_es" "$(fkc_stale "$WORK/fkc-real.fn")"
  trmut fkstale -e '/# FKSTALE$/d'
  [ -z "$TRM" ] || { fkc_fn "$TRM" "$WORK/fkc-stale.fn"
    sfx "fk/STALE mutant: with the clear removed the second call carries the first unit's ids and flag (the cell is RED)" differs "$([ "$(fkc_stale "$WORK/fkc-stale.fn")" = "$_es" ] && echo same || echo differs)"; }
}
# C-FK-REC and C-FK-OLD: the end record's grammar (the live run, then fixture logs), and --log-report's check of the new keys.
selftest_fk_rec() {
  one_step; mkchk alpha 'exit 0'; commit_fx; _h=$(rlh); rnlh "$_h" "$LANE" "$d" --warranted
  _lg=$(rlf "$_h" "$d")/runs.log; _e=$(pl_end "$_h")
  sfx "fk/REC (a): the end record of a live run matches the extended grammar" 1 "$(rlc "$_lg" "$RLE_RE")"
  sfx "fk/REC (a): and carries an fk= entry for the unit that ran (fk=[$(rlk "$_e" fk)])" yes "$(fkc_has "$_e" core-live:alpha)"
  sfx "fk/REC (a): and no fktrunc= key (no entry was dropped, and fktrunc= is printed only when non-zero)" "" "$(rlk "$_e" fktrunc)"
  fkc_lr "$LANE_REAL" "$_h"
  want "fk/REC (a): --log-report counts the live run, with no malformed line" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"
  _hb=$(rlh); fkc_log "$_hb" 'core-live:alpha:OK:1:-,core-live:alpha#2:OK:1:-' ' fk=core-live:alpha:100:105:s,core-live:alpha#2:106:110:s'
  fkc_lr "$LANE_REAL" "$_hb"
  want "fk/REC (b): an fk= list with a #2-suffixed name is counted" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"
  _hc=$(rlh); fkc_log "$_hc" 'core-live:alpha:OK:1:-' ' fk=core-live:alpha:100:105:s fktrunc=x'
  fkc_lr "$LANE_REAL" "$_hc"
  want "fk/REC (c): fktrunc=x is skipped as malformed" "; 1 malformed line(s) skipped"
  wantnot "fk/REC (c): and the run is not counted as ended" "^# runs: 1 started, 1 ended"
  _hd=$(rlh); fkc_log "$_hd" 'core-live:alpha:OK:1:-' ' fk=bad'
  fkc_lr "$LANE_REAL" "$_hd"
  want "fk/REC (d): fk=bad is skipped as malformed" "; 1 malformed line(s) skipped"
  wantnot "fk/REC (d): and the run is not counted as ended" "^# runs: 1 started, 1 ended"
  _ho=$(rlh); fkc_log "$_ho" 'core-live:alpha:OK:1:-' ''
  fkc_lr "$LANE_REAL" "$_ho"
  want "fk/OLD: a v1 end record with no fk= is still read (a pin: no mutant applies, the old grammar is the one the new keys are added to)" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"
  trmut fkrec -e '/# FKREC$/d'
  [ -z "$TRM" ] || { fkc_lr "$TRM" "$_hb"
    wantnot "fk/REC mutant: with the fk and fktrunc count line gone a record holding fk= is skipped (the cell is RED)" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"; }
  trmut fkgram -e '/# FKGRAM$/d'
  [ -z "$TRM" ] || { fkc_lr "$TRM" "$_hd"
    want "fk/REC mutant: with the fk= check removed fk=bad is counted (the cell is RED)" "^# runs: 1 started, 1 ended"; }
  trmut fkhash -e '/# FKGRAM$/s|\[-A-Za-z0-9._/#@\]|[-A-Za-z0-9._/@]|'
  [ -z "$TRM" ] || { fkc_lr "$TRM" "$_hb"
    wantnot "fk/REC mutant: with # dropped from the name class a #2 name is skipped (the cell is RED)" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"; }
  trmut fktruncgram -e '/# FKGRAMT$/d'
  [ -z "$TRM" ] || { fkc_lr "$TRM" "$_hc"
    want "fk/REC mutant: with the fktrunc= check removed fktrunc=x is counted (the cell is RED)" "^# runs: 1 started, 1 ended"; }
}
# C-FK-P1FAIL and C-FK-PVARS: the pooled lines. A pooled probe that cannot exec changes no row, rc or verdict; a pooled entry carries its OWN unit's ids.
selftest_fk_pool() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; mkchk alpha 'sleep 1'; mkchk beta 'sleep 1'; commit_fx
  fkc_vrun "$LANE_J2"; _o1=$FKV_OUT; _r1=$FKV_RC
  TRSRC=$LANE_J2 trmut fkp1f -e '/# FKP1P # FKCALL$/s|/bin/sh|/no/such/sh|'
  _fkf=$TRM
  [ -z "$_fkf" ] || { fkc_vrun "$_fkf"
    sfx "fk/P1FAIL: with a pooled probe that cannot exec the rows and the verdict equal the shipped lane's (seconds and paths blanked)" same "$([ "$FKV_OUT" = "$_o1" ] && echo same || echo differs)"
    sfx "fk/P1FAIL: and so is the rc" "$_r1" "$FKV_RC"
    _e1=$(pl_end "$FKV_H"); sfx "fk/P1FAIL: and both pooled entries read -:-" "-:-:o|-:-:o" "$(fkc_ent "$(rlk "$_e1" fk)" core-live:alpha)|$(fkc_ent "$(rlk "$_e1" fk)" core-live:beta)"
    wantnot "fk/P1FAIL: and no line names /no/such/sh" "/no/such/sh"; }
  TRSRC=$_fkf trmut fkp1g -e '/# FKP1P # FKCALL$/s/ || FK_P1=//'
  [ -z "$TRM" ] || { fkc_vrun "$TRM"
    sfx "fk/P1FAIL mutant: with the guard removed from the pool line a failed probe ends the lane under set -e, so the output and rc differ (the cell is RED)" differs "$([ "$FKV_OUT|$FKV_RC" = "$_o1|$_r1" ] && echo same || echo differs)"; }
  fkc_pvars "$LANE_J2"; _ea=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:aa); _eb=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:bb)
  sfx "fk/PVARS: the queue-first slower unit reads o with a window of at least 200 (entry [$_ea])" yes "$(fkc_green "$_ea" o 200)"
  sfx "fk/PVARS: the instant unit, reaped first and recorded second, reads o with its own ids (entry [$_eb])" yes "$(fkc_green "$_eb" o 0)"
  sfx "fk/PVARS: the two p0 values are distinct and rise in start order" yes "$(fkc_rising "$_ea" "$_eb")"
  TRSRC=$LANE_J2 trmut fkpv -e '/# FKPVARS$/s/ fp0:FK_P0 fp1:FK_P1 fov:FK_OV//'
  [ -z "$TRM" ] || { fkc_pvars "$TRM"; _ea=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:aa); _eb=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:bb)
    sfx "fk/PVARS mutant: with the names dropped from POOL_VARS the later-recorded unit carries the last-reaped unit's ids (the cell is RED)" no "$(fkc_rising "$_ea" "$_eb")"; }
  TRSRC=$LANE_J2 trmut fkp1pm -e '/# FKP1P # FKCALL$/s/\$(exec [^)]*)/$FK_P0/'
  [ -z "$TRM" ] || { fkc_pvars "$TRM"; _ea=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:aa)
    sfx "fk/PVARS mutant: with the pool FK_P1 set to FK_P0 the entry reads - (entry [$_ea]; the cell is RED)" no "$(fkc_green "$_ea" o 200)"; }
  TRSRC=$LANE_J2 trmut fkov -e '/# FKOV$/s/"\$FK_OV"/0/'
  [ -z "$TRM" ] || { fkc_pvars "$TRM"; _ea=$(fkc_ent "$(rlk "$FKP_E" fk)" core-live:aa)
    sfx "fk/PVARS mutant: with the flag always written s a pooled unit no longer reads o (entry [$_ea]; the cell is RED)" no "$(fkc_green "$_ea" o 200)"; }
}
# C-FK-RUNROWS: the three rows that ran but called rl_u without `run`, and the rows that did not run (a cache SKIP, a lock-not-held UNV), which must have no fk= entry.
selftest_fk_runrows() {
  fkc_neither "$LANE"
  sfx "fk/RUNROWS (a): st_one's neither-run-nor-named row has numeric ids" yes "$(fkc_has "$FKN_E" core-selftest:scripts/x.sh)"
  fkc_neither_pool "$LANE_J2"
  sfx "fk/RUNROWS (a): st_apply's neither row (the pool's serial tail) has numeric ids" yes "$(fkc_has "$FKN_E" core-selftest:scripts/x.sh)"
  fkc_twin "$LANE"
  if [ -z "$FKT_E" ]; then echo "PASS: fk/RUNROWS (a): the twin N/A row - N/A, the board-bound twin fixture needs the kit tree"
  else
    _fn=$(rlk "$FKT_E" u | tr ',' '\n' | sed -n 's/^\([^:]*:[^:]*\):NA:.*$/\1/p' | sed -n 1p)
    sfx "fk/RUNROWS (a): the fixture really has a twin that reads N/A (the leg is not vacuous)" yes "$([ -n "$_fn" ] && echo yes || echo no)"
    sfx "fk/RUNROWS (a): and its N/A row ($_fn) has numeric ids" yes "$(fkc_has "$FKT_E" "$_fn")"
  fi
  fkc_skiprun "$LANE"
  _sn=$(fkc_skipnames "$FKS_E" | sed -n 1p)
  sfx "fk/RUNROWS (b): the second run has a cache SKIP row, and the run carries fk= entries for what ran (fk=[$(rlk "$FKS_E" fk)])" yes "$([ -n "$_sn" ] && [ -n "$(rlk "$FKS_E" fk)" ] && [ "$(rlk "$FKS_E" fk)" != - ] && echo yes || echo no)"
  sfx "fk/RUNROWS (b): and the SKIP row ($_sn) has no fk= entry" no "$(fkc_hasent "$FKS_E" "$_sn")"
  hlfx; chmod 777 "$_ld"; stfx "$STREC" scripts/x.sh; rnh "$_lh" "$d" --base "$_stb"; _eu=$(fkc_last_end "$_lh"); _un=$(fkc_skipnames "$_eu" | sed -n 1p)
  sfx "fk/RUNROWS (b): a lock-not-held UNV row did not run, and has no fk= entry (the row is [$_un])" "yes|no" "$([ -n "$_un" ] && echo yes || echo no)|$(fkc_hasent "$_eu" "$_un")"
  trmut fkruna -e '/# FKRUNA$/s/ FAIL run;/ FAIL;/'
  [ -z "$TRM" ] || { fkc_neither "$TRM"
    sfx "fk/RUNROWS mutant: with run removed from st_one's row it has no ids (the cell is RED)" no "$(fkc_has "$FKN_E" core-selftest:scripts/x.sh)"; }
  TRSRC=$LANE_J2 trmut fkrunb -e '/# FKRUNB$/s/ FAIL run;/ FAIL;/'
  [ -z "$TRM" ] || { fkc_neither_pool "$TRM"
    sfx "fk/RUNROWS mutant: with run removed from st_apply's row it has no ids (the cell is RED)" no "$(fkc_has "$FKN_E" core-selftest:scripts/x.sh)"; }
  trmut fkrunc -e '/# FKRUNC$/s/ "\$_tw_u" run;/ "$_tw_u";/'
  [ -z "$TRM" ] || { fkc_twin "$TRM"
    [ -z "$FKT_E" ] || sfx "fk/RUNROWS mutant: with run removed from the twin N/A row it has no ids (the cell is RED)" no "$(fkc_has "$FKT_E" "$_fn")"; }
  trmut fkrung -e '/# FKRUNG # FKCALL$/s/\[ "\${4-}" != run \] || //'
  [ -z "$TRM" ] || { fkc_skiprun "$TRM"
    sfx "fk/RUNROWS mutant: with the run gate removed the SKIP row gets an fk= entry (the cell is RED)" yes "$(fkc_hasent "$FKS_E" "$_sn")"; }
}
# C-FK-CAP: FK_UMAX scaled down in a lane copy (as the run-log legs scale RL_CAP); entries past it are counted in fktrunc=.
selftest_fk_cap() {
  mkcin 'sh conformance/a1.sh' 'sh conformance/a2.sh' 'sh conformance/a3.sh' 'sh conformance/a4.sh' 'sh conformance/a5.sh'
  for _n in a1 a2 a3 a4 a5; do mkchk "$_n" 'exit 0'; done; commit_fx
  _sc=$WORK/lane-fkcap.sh; sed 's/FK_UMAX=16384/FK_UMAX=60/' "$LANE" > "$_sc"
  sfx "fk/CAP: the scaled lane copy differs" differs "$(cmp -s "$LANE" "$_sc" && echo same || echo differs)"
  _h=$(rlh); rnlh "$_h" "$_sc" "$d" --warranted; _e=$(pl_end "$_h")
  sfx "fk/CAP: entries past the cap are counted in fktrunc= (fktrunc=[$(rlk "$_e" fktrunc)])" yes "$([ "$(rlk "$_e" fktrunc)" -ge 1 ] 2>/dev/null && echo yes || echo no)"
  sfx "fk/CAP: and the entries that fit are kept" yes "$([ -n "$(rlk "$_e" fk)" ] && [ "$(rlk "$_e" fk)" != - ] && echo yes || echo no)"
  TRSRC=$_sc trmut fkcap -e '/# FKCAP$/s/-gt "\$FK_UMAX"/-gt 99999999/'
  [ -z "$TRM" ] || { _h2=$(rlh); rnlh "$_h2" "$TRM" "$d" --warranted
    sfx "fk/CAP mutant: with the cap test removed nothing is counted in fktrunc= (the cell is RED)" "" "$(rlk "$(pl_end "$_h2")" fktrunc)"; }
}
# C-FK-INTR: a TERM while pooled units are reaped but not yet recorded; the interrupted rows keep their OWN ids. Timing flake, named: the TERM must land after both reaps and before the slow unit ends.
selftest_fk_intr() {
  fkc_intr "$LANE_J2"
  _e=$(pl_end "$FKI_H"); _fk=$(rlk "$_e" fk); _eb=$(fkc_ent "$_fk" core-live:bb); _ec=$(fkc_ent "$_fk" core-live:cc)
  [ -z "$FKI_ERR" ] || { echo "FAIL: fk/INTR: $FKI_ERR"; SF=1; }
  sfx "fk/INTR: the interrupted run ends INTERRUPTED" INTERRUPTED "$(rlk "$_e" verdict)"
  sfx "fk/INTR: the two reaped units are listed UNV" 2 "$(rlk "$_e" u | tr ',' '\n' | grep -c -e '^core-live:bb:UNV:' -e '^core-live:cc:UNV:' || :)"
  sfx "fk/INTR: each carries its own ids, and the two p0 values are distinct and rise in start order (bb [$_eb], cc [$_ec])" yes "$(fkc_rising "$_eb" "$_ec")"
  TRSRC=$LANE_J2 trmut fkintr -e '/# FKINTR$/s/ FK_[A-Z0-9]*=[^;]*;//g'
  [ -z "$TRM" ] || { fkc_intr "$TRM"; _e=$(pl_end "$FKI_H"); _fk=$(rlk "$_e" fk); _eb=$(fkc_ent "$_fk" core-live:bb); _ec=$(fkc_ent "$_fk" core-live:cc)
    sfx "fk/INTR mutant: with the restore removed the interrupted rows carry the last-reaped unit's ids (bb [$_eb], cc [$_ec]; the cell is RED)" no "$(fkc_rising "$_eb" "$_ec")"; }
}
# C-FK-VERDICT: a pin. The same fixture, run by the shipped lane and by a copy with every `# FKCALL` line deleted (each under its own fresh HOME), at J = 1 and J = 2: the whole output, seconds and paths blanked, and the rc are equal.
fkc_vpair() {   # <shipped lane> <baseline copy> <label>
  [ -n "$2" ] || return 0
  fkc_vrun "$1"; _vp_a=$FKV_OUT; _vp_ra=$FKV_RC
  fkc_vrun "$2"; _vp_b=$FKV_OUT; _vp_rb=$FKV_RC
  sfx "$3: the whole output equals the output of the lane copy without its FKCALL lines (the card changes no printed output)" same "$([ "$_vp_a" = "$_vp_b" ] && echo same || echo differs)"
  sfx "$3: and so is the rc" "$_vp_rb" "$_vp_ra"
  sfx "$3: and the runs are not vacuous (the verdict line is there and the failing unit failed)" yes "$(printf '%s\n' "$_vp_a" | grep -q '^PARITY-CORE: FAIL' && echo yes || echo no)"
}
selftest_fk_verdict() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh' 'sh conformance/gamma.sh'
  mkchk alpha 'sleep 1'; mkchk beta 'exit 3'; mkchk gamma 'sleep 1'; commit_fx
  TRSRC=$LANE_J1 trmut fkv1 -e '/# FKCALL$/d'; _b1=$TRM
  fkc_vpair "$LANE_J1" "$_b1" "fk/VERDICT (J = 1)"
  TRSRC=$LANE_J2 trmut fkv2 -e '/# FKCALL$/d'; _b2=$TRM
  fkc_vpair "$LANE_J2" "$_b2" "fk/VERDICT (J = 2)"
  # C-FK-P1KILL (SWAS-1044 E1): on this fixture at J = 1 (beta fails, so its output prints in full) a probe that kills itself with KILL must change neither the output nor the rc: the waiting shell's own status line ("Killed") is silenced.
  fkc_vrun "$LANE_J1"; _ko=$FKV_OUT; _kr=$FKV_RC
  fkc_kill "$LANE_J1"
  sfx "fk/P1KILL: with a probe killed by KILL the whole output equals the shipped lane's (no status line lands in the unit's output)" same "$([ -n "$FKK_OUT" ] && [ "$FKK_OUT" = "$_ko" ] && echo same || echo differs)"
  sfx "fk/P1KILL: and so is the rc" "$_kr" "$FKK_RC"
  TRSRC=$LANE_J1 trmut fkp1kill -e '/# FKP1 # FKCALL$/s|; } 2>/dev/null   # FKP1|; }   # FKP1|'
  if [ -n "$TRM" ]; then
    fkc_kill "$TRM"
    if printf '%s\n' "$FKK_OUT" | grep -q 'Killed'; then
      sfx "fk/P1KILL mutant: with the outer redirect removed the status line lands in the output, so it differs from the shipped lane's (the cell is RED)" differs "$([ "$FKK_OUT" = "$_ko" ] && echo same || echo differs)"
    else
      echo "PASS: fk/P1KILL: N/A — this sh prints no status line for a killed command substitution (the mutant leg is skipped)"
    fi
  fi
}

# ===================================================================================================
# SWAS-1141 - a host shell crash in the local core gets one named, serial re-run (design docs/architecture/2026-11-29-host-crash-rerun-1141-design.md section 8; plan task 1, the red-first cells).
# Sixteen cells (selftest_crt_*, one leg each) and 42 mutants (the design's 40, plus CRTNR3S, CRTNR4S and CRTTWCONF: st_one keeps its own @selftest and @selftest-k writes, so those two lines have their own guards, killed by the serial legs; CRTNR3 and CRTNR4, st_apply's, by the pooled ones; CRTTWCONF is crt_tw's re-run conf check, killed by C-CRT-TWIN's leg 3);
# minus THIRD (no code gives a tail run a further run: a structural pin, like the secret-scan, board and ceiling pins of C-CRT-ONLY and the @reader-k and @pool pins of the design's section 3.6 - C-CRT-PATHS's tail leg asserts the two runs): 40 + 3 - 1 = 42. (A CLEAN2n mutant existed in an earlier fold and was dropped; it was never in the design's 40, so it is not subtracted. CRTTRCE is the design's SIG2 single under its built name; CLEAN2 stays killed by C-CRT-FAIL's selftest leg.)) Every mutant is a sed on a COPY of the lane (trmut, TRSRC naming the test copy) and must turn the same scenario RED; a sed that changes nothing is a FAIL
# ("did not change the lane"), so on a lane with no mechanism every mutant FAILs, which is the red-first state. No fixture sends a crash signal: a unit crashes by exiting 139 or by printing a crash line built at run time. Helpers are all named crtc_*.
# THE TEST COPIES: the positive cells run a copy of the lane whose OS read says Darwin and whose kit-tree test passes (crtc_pos). C-CRT-OS leg 3 runs the OS read as shipped, C-CRT-OFFKIT the kit-tree test as shipped.
# THE TOGGLE: a stub's committed text names an absolute marker path (under the fixture repo; outside it for the cache cells, so the tree stays clean): the first run creates the marker and crashes, a later run does the second behaviour.
# THE STUB HARNESS: every core-selftest cell uses a recording stub for conformance/selftest-hermetic.sh (the roster legs' idiom, stfx); it prints the face-crash line itself where a cell needs it.
# THE LINE SHAPES THE MUTANTS ASSUME (the mechanism's lines are written so each sed below finds exactly its line; every tag is the LAST text of its own line, except CRTNR1 and CRTNR4, which share a line with an older tag and are found anywhere on it):
#   Whole statements, replaced by a lone colon in their mutant: CRTS2, CRTS2B, CRTSKIP, CRTSCANF, CRTONCE, CRTOS, CRTKIT, CRTTWIN, CRTTWCONF, CRTPOOL, CRTTRCI, CRTTRCAP. CRTNAME and CRTFIRST are whole statements and are deleted.
#   CRTLIST is exactly CRT_BUCKETS='core-selftest core-live touched-readers twin' then three spaces then the tag; CRTNEVER is CRT_NEVER='adopter-told secret-scan-wired' then three spaces then the tag; CRTMAX is CRT_MAX=3 then three spaces then the tag.
#   CRTNORM is the line holding the text $(crt_norm "$2"). CRTKEY is the one line that appends the key to CRT_SEEN (its only use of that name); CRTONCE is the test of that list.
#   CRTOSREAD is one whole assignment statement (CRT_OS=$(/usr/bin/uname -s ...) || CRT_OS=""); CRTOS is the one whole test of "$CRT_OS" = Darwin; CRTKIT is the one whole kit-tree test (! off_kit || return 1).
#   CRTS2A is the whole assignment of _crt_sp, two spaces between single quotes, which the S2 pattern uses as ^${_crt_sp}UNVERIFIED. CRTS2 sets _crt_s2=1 when the block holds the harness's face-crash line, CRTS2B clears _crt_cl for such a re-run.
#   CRTSIG1 to CRTSIG4 each set _crt_sg (1 = the site's first run holds crash evidence) at exec_check, st_one, tr_exec and run_twins in that order; CRTCLEAN1 to CRTCLEAN4 each set _crt_cl (1 = the re-run is clean) at the same four sites. (The design names one tag CRTCLEAN and puts SIG2 on tr_exec: renamed here so no two lines share a tag.)
#   CRTTRCE is the whole line that sets _tr_c from crash_ev_run for a reader's RE-RUN. CRTTRCI routes a reader's re-run kill to UNVERIFIED crashed (a guard on _crt_rr). CRTTRCAP cuts the re-run's ceiling _cl to the cap left _caprem.
#   CRTTRFILL is the whole line that charges the re-run's wall to the cap alone: _caprem=$((_caprem - RUN_S)); if [ "$_caprem" -lt 0 ]; then _caprem=0; fi. CRTRACE is the RACE guard line of pool_tail_one and carries the text && [ -z "$_pt_crt" ].
#   CRTGRAM is oku's enum line, which ends the enum as RACE|CRT|CRR) . CRTNR1 and CRTNR2 each carry the term && [ "$CRT_ON" -eq 0 ]; CRTNR3, CRTNR4 and CRTNR5 each carry the term || [ "$CRT_ON" -eq 1 ]; CRTNR6 carries the guard [ "$CRT_ON" -eq 1 ] || in front of its tr_record call. CRTNR3S and CRTNR4S are whole statements ([ "$CRT_ON" -eq 0 ] || _st_bl="", replaced by a lone colon in their mutant) just before st_one's own @selftest and @selftest-k writes.
#   (CRTNR1 exec_cached, CRTNR2 pool_cl_cache, CRTNR3 st_apply's @selftest, CRTNR4 st_apply's @selftest-k, CRTNR5 the @pool-k write, CRTNR6 the reader time, CRTNR3S st_one's @selftest, CRTNR4S st_one's @selftest-k.)
# WORDS THE CELLS READ: the note line CRASH RE-RUN; the row clauses (crash re-run: the first run crashed: <evidence>; first run <s> s), (crash re-run: crashed again; first: <evidence>), (crash re-run: killed at its ceiling), (crash re-run: the first run crashed: <evidence>) on a FAIL;
#   the OK-line clause N unit(s) crashed and passed on one serial re-run: <names>; the UNVERIFIED clause ; N crash re-run(s): <name> (<outcome>) and the FAIL form PARITY-CORE: FAIL (N crash re-run(s): <name> (<outcome>)...) only when one fired; the cap note crash re-run limit reached (3 per run): <name> not re-run;
#   the reader note no readers cap left for a crash re-run; run log u= verdicts CRT and CRR (the re-run's entry is <name>#2), end-record keys crt=<N> and crr=<N>, and a --log-report totals line naming crt= and crr=. The evidence of an rc is "SEGV, rc 139", of a printed line "Segmentation fault line".
crtc_pos() {   # <lane> <dest> -> a test copy whose OS read says Darwin and whose kit-tree test passes; FAIL when neither line exists yet
  sed -e '/# CRTOSREAD$/s/.*/  CRT_OS=Darwin   # CRTOSREAD/' -e '/# CRTKIT$/s/.*/  :   # CRTKIT/' "$1" > "$2"
  if cmp -s "$1" "$2"; then echo "FAIL: crt: the test copy of the lane changed nothing (no OS-read line and no kit-tree line to replace)"; SF=1; fi
  return 0
}
crtc_scale() {   # <lane> <dest> <sed arg...> -> a scaled copy of a lane; FAIL when it changed nothing
  _cs=$1; _cd=$2; shift 2
  sed "$@" "$_cs" > "$_cd"
  if cmp -s "$_cs" "$_cd"; then echo "FAIL: crt: the scaled lane copy $(basename "$_cd") changed nothing"; SF=1; fi
  return 0
}
crtc_unit() {   # <name> <first behaviour> <later behaviour> -> conformance/<name>.sh: the first run leaves a marker and does <first>, a later run does <later>
  mkchk "$1" "if [ ! -e \"${CRTC_M:-$d}/mk.$1\" ]; then : > \"${CRTC_M:-$d}/mk.$1\"; $2; fi; $3"
}
crtc_rst() { rm -f "${CRTC_M:-$d}"/mk.* "$d"/mk.* 2>/dev/null || :; }
crtc_cl() {   # <first> <later> -> $d: core-live alpha (first, then later) and beta (passes)
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; crtc_unit alpha "$1" "$2"; mkchk beta 'exit 0'; commit_fx
}
crtc_st() {   # <stub body, @M@ standing for the marker path> [path...] -> $d and _stb: the recording hermetic stub, then each capable path committed after the base commit
  _ctb=$1; shift
  one_step; _ctb=$(printf '%s\n' "$_ctb" | sed "s|@M@|${CRTC_M:-$d}/mk.st|g")
  mkchk selftest-hermetic "$_ctb"; commit_fx; _stb=$(git -C "$d" rev-parse HEAD)
  for _ctp in "$@"; do
    mkdir -p "$d/${_ctp%/*}"; printf '#!/bin/sh\n# %s\ncase ${1-} in\n  --selftest) exit 0 ;;\nesac\n' "$_ctp" > "$d/$_ctp"
  done
  [ "$#" -eq 0 ] || commit_fx
}
crtc_rr() { _crh=$1; _crl=$2; shift 2; DVOUT=$( cd "$d" && HOME=$_crh PREPUSH_NO_CACHE=0 sh "$_crl" --base HEAD "$@" 2>&1 ) && DVRC=0 || DVRC=$?; }   # <home> <lane> [args...] -> a run with the cache and the times table ON
crtc_rdfx() {   # <time row secs> <first> <later> -> $d and $_h: reader rdk (it names the touched path scripts/preflight.sh, so it is a named reader) with its recorded time, in a HOME that holds the times table
  mkcin 'sh conformance/rdk.sh'; crtc_unit rdk "$2" "$3"; printf ': scripts/preflight.sh\n' >> "$d/conformance/rdk.sh"
  commit_fx; mkdir -p "$d/scripts"; printf '#!/bin/sh\nexit 0\n' > "$d/scripts/preflight.sh"
  printf 'rdk\t\t%s\t0\tlocal\t%s\n' "$1" "$(date +%s)" > "$WORK/trtab.rows"; _h=$(rlh); trtab "$_h"
}
crtc_fillfx() {   # <name> <first> <later> -> $d: one fill reader (it names no touched path) and an untracked x.md that makes the listing non-empty
  mkcin "sh conformance/$1.sh"; crtc_unit "$1" "$2" "$3"; commit_fx; : > "$d/x.md"
}
crtc_twfx() {   # <first> <later> -> $d: one twin row, beta (first, then later)
  mkcin 'if sh conformance/beta.sh; then echo ok; fi' 'sh conformance/alpha.sh'; crtc_unit beta "$1" "$2"
  tw beta twin 'if sh conformance/beta.sh' 'beta.sh' 0 '' 'fixture'; commit_fx
}
crtc_argv() { printf '%s\n' "$DVOUT" | sed -n 's/^#   sh conformance\/\([a-z0-9-]*\)\.sh.*$/\1/p' | grep -v '^secret-scan-wired$' | tr '\n' ' ' | sed 's/ $//' || :; }   # the executed argv of a --verbose run, basenames in order
crtc_nrun() { printf '%s\n' "$DVOUT" | grep -c -e "^#   sh conformance/$1" || :; }   # <BRE after "sh conformance/"> -> how many executed-argv lines match
crtc_ln() { printf '%s\n' "$DVOUT" | grep -n -e "$1" | sed -n 1p | cut -d: -f1; }
crtc_inorder() {   # <BRE> <BRE> <BRE> -> yes when the first matches of the three patterns come in that order
  _o1=$(crtc_ln "$1"); _o2=$(crtc_ln "$2"); _o3=$(crtc_ln "$3")
  if [ -n "$_o1" ] && [ -n "$_o2" ] && [ -n "$_o3" ] && [ "$_o1" -lt "$_o2" ] && [ "$_o2" -lt "$_o3" ]; then echo yes; else echo no; fi
}
crtc_u() { rlk "$1" u | tr ',' '\n' | grep -e "^$2" | cut -d: -f1-3 | tr '\n' ' ' | sed 's/ $//' || :; }   # <end record> <bucket:name> -> that unit's entries as bucket:name:verdict, in order
crtc_cnt() { _cn=$(grep -c -F -e "$2" "$1" 2>/dev/null || :); echo "${_cn:-0}"; }   # <file> <fixed string> -> how many lines hold it (0 when the file is absent)
crtc_rows() { _cn=$(awk -F'\t' -v k="$2" '$1 == k' "$1" 2>/dev/null | grep -c . || :); echo "${_cn:-0}"; }   # <times file> <first field> -> how many rows
crtc_perl() { [ -x /usr/bin/perl ] || { echo "SKIP: crt: /usr/bin/perl is absent - the pooled legs were NOT exercised"; return 1; }; return 0; }
# C-CRT-OK: an eligible crashed unit that passes its one serial re-run reads OK with the clause (core-live, then core-selftest); the first block is printed before the re-run; the OK line names it; u= holds CRT then CRR.
crtc_ok_live() {
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --warranted --verbose; _e=$(pl_end "$_h" || :)
  sfx "crt/OK (core-live): rc 0" 0 "$DVRC"
  want "crt/OK (core-live): the row reads OK and names the crash and the first run's seconds" "^  OK    core-live  *alpha .*(crash re-run: the first run crashed: SEGV, rc 139; first run [0-9]* s)"
  want "crt/OK (core-live): the CRASH RE-RUN note names the unit" "CRASH RE-RUN.*alpha"
  want "crt/OK (core-live): the first run's block is printed" "^        | FIRSTRUN-OUT"
  sfx "crt/OK (core-live): the note, then the first block, then the OK row" yes "$(crtc_inorder 'CRASH RE-RUN' '^        | FIRSTRUN-OUT' '^  OK    core-live  *alpha ')"
  sfx "crt/OK (core-live): the verdict line names the re-run" "PARITY-CORE: OK (1 unit(s) crashed and passed on one serial re-run: alpha)" "$(lastline)"
  sfx "crt/OK (core-live): the executed argv holds alpha twice in a row, then beta" "alpha alpha beta" "$(crtc_argv)"
  sfx "crt/OK (core-live): u= holds CRT then CRR for alpha" "core-live:alpha:CRT core-live:alpha#2:CRR" "$(crtc_u "$_e" core-live:alpha)"
  TRSRC=$_p trmut crtname -e '/# CRTNAME$/d'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    wantnot "crt/OK mutant NAME: with the verdict clause gone the OK line no longer names the re-run (the cell is RED)" "one serial re-run"; }
  TRSRC=$_p trmut crtfirst -e '/# CRTFIRST$/d'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    wantnot "crt/OK mutant FIRST: with the print of the first block gone the block is not shown (the cell is RED)" "^        | FIRSTRUN-OUT"; }
}
crtc_ok_st() {
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; echo FIRSTRUN-OUT; exit 139; fi
printf "  PASS: face (a) x (3 s) battery: ok\n  PASS: face (b) x (4 s) battery: ok\n"; echo "TARGET: $1 (both faces)"' scripts/x.sh
  _h=$(rlh); crtc_rst; plr "$_h" "$_p" --verbose; _e=$(pl_end "$_h" || :)
  sfx "crt/OK (core-selftest): rc 0" 0 "$DVRC"
  want "crt/OK (core-selftest): the row reads OK and names the crash" "^  OK    core-selftest  *scripts/x\.sh (both faces).*(crash re-run: the first run crashed: SEGV, rc 139; first run [0-9]* s)"
  want "crt/OK (core-selftest): the CRASH RE-RUN note is printed" "CRASH RE-RUN"
  want "crt/OK (core-selftest): the first run's block is printed" "^        | FIRSTRUN-OUT"
  sfx "crt/OK (core-selftest): the note, then the first block, then the OK row" yes "$(crtc_inorder 'CRASH RE-RUN' '^        | FIRSTRUN-OUT' '^  OK    core-selftest ')"
  want "crt/OK (core-selftest): the verdict names the re-run" "^PARITY-CORE: OK (.*1 unit(s) crashed and passed on one serial re-run: .*x"
  sfx "crt/OK (core-selftest): u= holds CRT then CRR" "core-selftest:scripts/x.sh:CRT core-selftest:scripts/x.sh#2:CRR" "$(crtc_u "$_e" core-selftest:scripts/x.sh)"
  sfx "crt/OK (core-selftest): the target was called twice" 2 "$(crtc_nrun 'selftest-hermetic\.sh scripts/x\.sh')"
}
crtc_ok_dir() {   # the row file's path is made a directory by the crashed first run (an arm reaches $WORK/ctl through $TMPDIR/..): the row, its clause and the counters still land
  crtc_cl 'mkdir -p "$TMPDIR/../ctl/crt.row/d"; echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --warranted; _e=$(pl_end "$_h" || :)
  sfx "crt/OK (row file planted as a directory): rc 0" 0 "$DVRC"
  want "crt/OK (row file planted as a directory): the row still lands, with its clause" "^  OK    core-live  *alpha .*(crash re-run: the first run crashed: SEGV, rc 139; first run [0-9]* s)"
  sfx "crt/OK (row file planted as a directory): and the counters land (crt, crr)" "1 1" "$(rlk "$_e" crt) $(rlk "$_e" crr)"
}
selftest_crt_ok() {
  _p=$WORK/lane-crt-ok.sh; crtc_pos "$LANE" "$_p"
  crtc_ok_live
  crtc_ok_st
  crtc_ok_dir
}
# C-CRT-AGAIN: a re-run that crashes again reads UNVERIFIED crashed, naming both (a core-live leg, then a named reader whose re-run prints a crash line and exits 0).
selftest_crt_again() {
  _p=$WORK/lane-crt-again.sh; crtc_pos "$LANE" "$_p"
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 139'
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --warranted --verbose; _e=$(pl_end "$_h" || :)
  sfx "crt/AGAIN (core-live): rc 1" 1 "$DVRC"
  want "crt/AGAIN (core-live): the row reads UNVERIFIED crashed and names both runs" "^  UNVERIFIED  core-live  *alpha .*crashed (SEGV, rc 139).*(crash re-run: crashed again; first: SEGV, rc 139)"
  want "crt/AGAIN (core-live): the verdict names the re-run" "^PARITY-CORE: UNVERIFIED (1 unit(s) crashed: alpha.*; 1 crash re-run(s): alpha ("
  sfx "crt/AGAIN (core-live): u= holds CRT then CRASH" "core-live:alpha:CRT core-live:alpha#2:CRASH" "$(crtc_u "$_e" core-live:alpha)"
  sfx "crt/AGAIN (core-live): the end record counts the re-run" 1 "$(rlk "$_e" crt)"
  crtc_rdfx 1 'echo FIRSTRUN-OUT; exit 139' 'printf "%s %s\n" Segmentation "fault: 11"'
  crtc_rst; crtc_rr "$_h" "$_p" --verbose; _e=$(pl_end "$_h" || :)
  want "crt/AGAIN (reader): the row reads UNVERIFIED crashed by the re-run's own crash line and names the first run" "^  UNVERIFIED  touched-readers  *rdk .*crashed (Segmentation fault line).*(crash re-run: crashed again; first: SEGV, rc 139)"
  sfx "crt/AGAIN (reader): u= holds CRT then CRASH" "touched-readers:rdk:CRT touched-readers:rdk#2:CRASH" "$(crtc_u "$_e" touched-readers:rdk)"
  TRSRC=$_p trmut crttrce -e '/# CRTTRCE$/s/.*/  _tr_c=1   # CRTTRCE/'
  [ -z "$TRM" ] || { crtc_rst; crtc_rr "$_h" "$TRM" --verbose
    want "crt/AGAIN mutant TRCE: with the re-run's crash clause removed the crash-line re-run reads OK (the cell is RED)" "^  OK    touched-readers  *rdk "; }
}
# C-CRT-FAIL: a re-run that fails cleanly (rc 1, no crash text) reads FAIL with the first crash named, at every hooked site; clean is a conjunction, never "not a crash" (one mutant per site).
crtc_fail_live() {
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 1'
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --warranted; _e=$(pl_end "$_h" || :)
  sfx "crt/FAIL (core-live): rc 1" 1 "$DVRC"
  want "crt/FAIL (core-live): the row reads FAIL and names the first crash" "^  FAIL  core-live  *alpha .*rc=1 (expected 0).*(crash re-run: the first run crashed: SEGV, rc 139)"
  want "crt/FAIL (core-live): the first block is printed" "^        | FIRSTRUN-OUT"
  want "crt/FAIL (core-live): and the second" "^        | SECONDRUN-OUT"
  want "crt/FAIL (core-live): the FAIL line names the re-run" "^PARITY-CORE: FAIL (1 crash re-run(s): alpha ("
  sfx "crt/FAIL (core-live): u= holds CRT then FAIL" "core-live:alpha:CRT core-live:alpha#2:FAIL" "$(crtc_u "$_e" core-live:alpha)"
  TRSRC=$_p trmut crtclean1 -e '/# CRTCLEAN1$/s/.*/  _crt_cl=0; [ "$RI_KIND" != crash ] \&\& _crt_cl=1   # CRTCLEAN1/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted
    want "crt/FAIL mutant CLEAN1: with clean read as not-a-crash the failing re-run reads OK (the cell is RED)" "^  OK    core-live  *alpha "; }
}
crtc_fail_st() {
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; echo FIRSTRUN-OUT; exit 139; fi
echo SECONDRUN-OUT; echo "TARGET: $1 (both faces)"; exit 1' scripts/x.sh
  crtc_rst; plr "$(rlh)" "$_p"
  sfx "crt/FAIL (core-selftest): rc 1" 1 "$DVRC"
  want "crt/FAIL (core-selftest): the row reads FAIL and names the first crash" "^  FAIL  core-selftest  *scripts/x\.sh (both faces).*rc=1 (expected 0).*(crash re-run: the first run crashed: SEGV, rc 139)"
  want "crt/FAIL (core-selftest): both blocks are printed" "^        | SECONDRUN-OUT"
  TRSRC=$_p trmut crtclean2 -e '/# CRTCLEAN2$/s/.*/  _crt_cl=0; [ "$ST_KIND" = neither ] \&\& _crt_cl=1; [ "$ST_KIND" = run ] \&\& [ "$RI_KIND" != crash ] \&\& _crt_cl=1   # CRTCLEAN2/'
  [ -z "$TRM" ] || { crtc_rst; plr "$(rlh)" "$TRM"
    want "crt/FAIL mutant CLEAN2: with clean read as not-a-crash the failing re-run reads OK (the cell is RED)" "^  OK    core-selftest  *scripts/x"; }
}
crtc_fail_rd() {
  crtc_fillfx rdf 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 1'
  crtc_rst; rnlh "$(rlh)" "$_p" "$d"
  sfx "crt/FAIL (reader): rc 1" 1 "$DVRC"
  want "crt/FAIL (reader): the row reads FAIL and names the first crash" "^  FAIL  touched-readers  *rdf .*(crash re-run: the first run crashed: SEGV, rc 139)"
  want "crt/FAIL (reader): the second block is printed" "^        | SECONDRUN-OUT"
  TRSRC=$_p trmut crtclean3 -e '/# CRTCLEAN3$/s/.*/  _crt_cl=0; [ "$_tr_c" -eq 1 ] \&\& _crt_cl=1   # CRTCLEAN3/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d"
    want "crt/FAIL mutant CLEAN3: with clean read as not-a-crash the failing re-run reads OK (the cell is RED)" "^  OK    touched-readers  *rdf "; }
}
crtc_fail_tw() {
  crtc_twfx 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 1'
  crtc_rst; rnlh "$(rlh)" "$_p" "$d"
  sfx "crt/FAIL (twin): rc 1" 1 "$DVRC"
  want "crt/FAIL (twin): the row reads FAIL and names the first crash" "^  FAIL  twin  *beta beta\.sh .*rc=1 (expected 0).*(crash re-run: the first run crashed: SEGV, rc 139)"
  TRSRC=$_p trmut crtclean4 -e '/# CRTCLEAN4$/s/.*/  _crt_cl=0; [ "$_tw_c" -eq 1 ] \&\& _crt_cl=1   # CRTCLEAN4/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d"
    want "crt/FAIL mutant CLEAN4: with clean read as not-a-crash the failing re-run reads OK (the cell is RED)" "^  OK    twin  *beta beta\.sh"; }
}
selftest_crt_fail() {
  _p=$WORK/lane-crt-fail.sh; crtc_pos "$LANE" "$_p"
  crtc_fail_live; crtc_fail_st; crtc_fail_rd; crtc_fail_tw
}
# C-CRT-NOSIG: a unit that fails with no crash evidence is never re-run, at every hooked site (one mutant per site: the evidence test made always true).
crtc_nosig_live() {
  mkcin 'sh conformance/alpha.sh'; mkchk alpha 'echo PLAIN-OUT; exit 1'; commit_fx
  rnlh "$(rlh)" "$_p" "$d" --warranted --verbose
  want "crt/NOSIG (core-live): a plain failure is a FAIL row" "^  FAIL  core-live  *alpha .*rc=1 (expected 0)"
  wantnot "crt/NOSIG (core-live): with no re-run clause" "crash re-run"
  sfx "crt/NOSIG (core-live): the unit ran once" 1 "$(crtc_nrun 'alpha\.sh')"
  TRSRC=$_p trmut crtsig1 -e '/# CRTSIG1$/s/.*/  _crt_sg=1   # CRTSIG1/'
  [ -z "$TRM" ] || { rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/NOSIG mutant SIG1: with the evidence test always true the failing unit is run twice (the cell is RED)" 2 "$(crtc_nrun 'alpha\.sh')"; }
}
crtc_nosig_st() {
  crtc_st 'echo "TARGET: $1 (both faces)"; echo PLAIN-OUT; exit 1' scripts/x.sh
  plr "$(rlh)" "$_p" --verbose
  want "crt/NOSIG (core-selftest): a plain failure is a FAIL row" "^  FAIL  core-selftest  *scripts/x\.sh (both faces).*rc=1 (expected 0)"
  wantnot "crt/NOSIG (core-selftest): with no re-run clause" "crash re-run"
  sfx "crt/NOSIG (core-selftest): the target was called once" 1 "$(crtc_nrun 'selftest-hermetic\.sh scripts/x\.sh')"
  TRSRC=$_p trmut crtsig2 -e '/# CRTSIG2$/s/.*/  _crt_sg=1   # CRTSIG2/'
  [ -z "$TRM" ] || { plr "$(rlh)" "$TRM" --verbose
    sfx "crt/NOSIG mutant SIG2: with the evidence test always true the failing target is called twice (the cell is RED)" 2 "$(crtc_nrun 'selftest-hermetic\.sh scripts/x\.sh')"; }
}
crtc_nosig_rd() {
  crtc_fillfx rdf 'echo PLAIN-OUT; exit 1' 'echo PLAIN-OUT; exit 1'
  rnlh "$(rlh)" "$_p" "$d" --verbose
  want "crt/NOSIG (reader): a plain failure is a FAIL row" "^  FAIL  touched-readers  *rdf "
  wantnot "crt/NOSIG (reader): with no re-run clause" "crash re-run"
  sfx "crt/NOSIG (reader): the reader ran once" 1 "$(crtc_nrun 'rdf\.sh')"
  TRSRC=$_p trmut crtsig3 -e '/# CRTSIG3$/s/.*/  _crt_sg=1   # CRTSIG3/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --verbose
    sfx "crt/NOSIG mutant SIG3: with the evidence test always true the failing reader is run twice (the cell is RED)" 2 "$(crtc_nrun 'rdf\.sh')"; }
}
crtc_nosig_tw() {
  crtc_twfx 'echo PLAIN-OUT; exit 1' 'echo PLAIN-OUT; exit 1'
  rnlh "$(rlh)" "$_p" "$d" --verbose
  want "crt/NOSIG (twin): a plain failure is a FAIL row" "^  FAIL  twin  *beta beta\.sh .*rc=1 (expected 0)"
  wantnot "crt/NOSIG (twin): with no re-run clause" "crash re-run"
  sfx "crt/NOSIG (twin): the twin ran once" 1 "$(crtc_nrun 'beta\.sh')"
  TRSRC=$_p trmut crtsig4 -e '/# CRTSIG4$/s/.*/  _crt_sg=1   # CRTSIG4/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --verbose
    sfx "crt/NOSIG mutant SIG4: with the evidence test always true the failing twin is run twice (the cell is RED)" 2 "$(crtc_nrun 'beta\.sh')"; }
}
selftest_crt_nosig() {
  _p=$WORK/lane-crt-nosig.sh; crtc_pos "$LANE" "$_p"
  crtc_nosig_live; crtc_nosig_st; crtc_nosig_rd; crtc_nosig_tw
}
# C-CRT-S2: a core-selftest FAIL whose block holds the harness's own two-space face-crash line is re-run (leg 1); a target's own indented copy of that line is not (leg 2); a re-run that exits 0 with the line still in its block is never clean (leg 3).
crtc_s2_one() {
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; echo FIRSTRUN-OUT; printf "  UNVERIFIED (%s crashed: SEGV, rc 139)\n" "face (b)"; exit 1; fi
echo "TARGET: $1 (both faces)"' scripts/x.sh
  crtc_rst; plr "$(rlh)" "$_p" --verbose
  sfx "crt/S2 leg 1: rc 0" 0 "$DVRC"
  want "crt/S2 leg 1: the face-crash line buys a re-run, and the clean re-run reads OK with the clause" "^  OK    core-selftest  *scripts/x\.sh (both faces).*(crash re-run: the first run crashed: "
  want "crt/S2 leg 1: and the row names the matched S2 evidence" "^  OK    core-selftest  *scripts/x\.sh (both faces).*(crash re-run: the first run crashed: face (b) crashed: SEGV, rc 139;"
  TRSRC=$_p trmut crts2 -e '/# CRTS2$/s/.*/  :   # CRTS2/'
  [ -z "$TRM" ] || { crtc_rst; plr "$(rlh)" "$TRM"
    wantnot "crt/S2 mutant S2: with S2 removed the face-crash line buys no re-run, so the target is not OK (the cell is RED)" "^  OK    core-selftest  *scripts/x"; }
}
crtc_s2_two() {
  crtc_st 'printf "    UNVERIFIED (%s crashed: SEGV, rc 139)\n" "face (b)"; echo "TARGET: $1 (both faces)"; exit 1' scripts/x.sh
  plr "$(rlh)" "$_p" --verbose
  want "crt/S2 leg 2: a target's own indented copy of the line is a plain FAIL" "^  FAIL  core-selftest  *scripts/x\.sh (both faces)"
  wantnot "crt/S2 leg 2: with no re-run clause" "crash re-run"
  sfx "crt/S2 leg 2: the target was called once" 1 "$(crtc_nrun 'selftest-hermetic\.sh scripts/x\.sh')"
  TRSRC=$_p trmut crts2a -e '/# CRTS2A$/s/.*/  _crt_sp=" *"   # CRTS2A/'
  [ -z "$TRM" ] || { plr "$(rlh)" "$TRM" --verbose
    sfx "crt/S2 mutant S2ANCH: with the two-space anchor loosened the indented copy buys a re-run (the cell is RED)" 2 "$(crtc_nrun 'selftest-hermetic\.sh scripts/x\.sh')"; }
}
crtc_s2_three() {
  crtc_st 'printf "  UNVERIFIED (%s crashed: SEGV, rc 139)\n" "face (b)"
if [ ! -e "@M@" ]; then : > "@M@"; exit 1; fi
echo "TARGET: $1 (both faces)"; exit 0' scripts/x.sh
  crtc_rst; plr "$(rlh)" "$_p"
  sfx "crt/S2 leg 3: a re-run that exits 0 with the face-crash line still in its block is not clean: rc 1" 1 "$DVRC"
  wantnot "crt/S2 leg 3: it never reads OK" "^  OK    core-selftest  *scripts/x"
  want "crt/S2 leg 3: it reads FAIL" "^  FAIL  core-selftest  *scripts/x"
  TRSRC=$_p trmut crts2b -e '/# CRTS2B$/s/.*/  :   # CRTS2B/'
  [ -z "$TRM" ] || { crtc_rst; plr "$(rlh)" "$TRM"
    want "crt/S2 mutant S2B: with RR-S2-NOT-CLEAN removed the re-run reads OK (the cell is RED)" "^  OK    core-selftest  *scripts/x"; }
}
selftest_crt_s2() {
  _p=$WORK/lane-crt-s2.sh; crtc_pos "$LANE" "$_p"
  crtc_s2_one; crtc_s2_two; crtc_s2_three
}
# C-CRT-ST-NEITHER: a core-selftest re-run's own outcomes read as today's, plus the clause (leg 1: neither run nor named; leg 2: the runaway ceiling, with no @selftest-k row).
selftest_crt_st_neither() {
  _p=$WORK/lane-crt-stn.sh; crtc_pos "$LANE" "$_p"
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; echo FIRSTRUN-OUT; exit 139; fi
exit 0' scripts/x.sh
  _h=$(rlh); crtc_rst; plr "$_h" "$_p"; _e=$(pl_end "$_h" || :)
  want "crt/ST-NEITHER leg 1: the re-run that names no target reads FAIL, with the clause" "^  FAIL  core-selftest  *scripts/x\.sh: neither run nor named.*crash re-run: the first run crashed: "
  want "crt/ST-NEITHER leg 1: the FAIL line names the re-run" "^PARITY-CORE: FAIL (1 crash re-run(s): "
  sfx "crt/ST-NEITHER leg 1: u= holds CRT then FAIL" "core-selftest:scripts/x.sh:CRT core-selftest:scripts/x.sh#2:FAIL" "$(crtc_u "$_e" core-selftest:scripts/x.sh)"
  _pc=$WORK/lane-crt-stn2.sh; crtc_scale "$_p" "$_pc" -e 's/^ST_CEIL=3600$/ST_CEIL=2/'
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; exit 139; fi
sleep 6' scripts/x.sh
  _h=$(rlh); crtc_rst; plr "$_h" "$_pc"
  want "crt/ST-NEITHER leg 2: a re-run killed at the runaway ceiling reads UNVERIFIED, with the clause" "^  UNVERIFIED  core-selftest  *scripts/x\.sh: killed at the 2 s runaway ceiling.*crash re-run"
  sfx "crt/ST-NEITHER leg 2: the verdict is UNVERIFIED" "PARITY-CORE: UNVERIFIED" "$(lastline | cut -c1-23)"
  sfx "crt/ST-NEITHER leg 2: and no @selftest-k floor is left" 0 "$(crtc_rows "$(pl_times "$_h")" @selftest-k)"
}
# C-CRT-READER: the re-run of a touched reader is held to the readers cap and charged to the cap alone. Leg 1: a re-run killed at the cap left reads UNVERIFIED crashed, never CI-bound. Leg 2: no cap left, no re-run. Leg 3: a fill reader's re-run is not charged to the fill budget.
crtc_rd_one() {
  crtc_rdfx 1 'sleep 12; echo FIRSTRUN-OUT; exit 139' 'sleep 30'   # the cap is 20 s: the first run takes about 12 s, so about 8 s are left for the re-run (shipped: at most 11 s; capless mutant: it runs to the 20 s first ceiling)
  crtc_rst; crtc_rr "$_h" "$_pr" --verbose; _e=$(pl_end "$_h" || :)
  _rs=$(rlk "$_e" u | tr ',' '\n' | sed -n 's/^touched-readers:rdk#2:CRASH:\([0-9]*\):.*$/\1/p' | sed -n 1p)
  want "crt/READER leg 1: the re-run killed at its ceiling reads UNVERIFIED crashed and says so" "^  UNVERIFIED  touched-readers  *rdk .*(crash re-run: killed at its ceiling)"
  wantnot "crt/READER leg 1: and is never listed CI-bound" "^CI-GRADED: rdk"
  sfx "crt/READER leg 1: u= holds CRT then CRASH" "touched-readers:rdk:CRT touched-readers:rdk#2:CRASH" "$(crtc_u "$_e" touched-readers:rdk)"
  sfx "crt/READER leg 1: the re-run's wall is held to the cap left (about 8 s, at most 11 s; the first ceiling is 20 s) (seconds [${_rs:-none}])" yes "$([ -n "$_rs" ] && [ "$_rs" -le 11 ] && echo yes || echo no)"
  TRSRC=$_pr trmut crttrci -e '/# CRTTRCI$/s/.*/  :   # CRTTRCI/'
  [ -z "$TRM" ] || { crtc_rst; crtc_rr "$_h" "$TRM" --verbose
    want "crt/READER mutant TRCI: with the re-run's kill left to tr_ci the reader is listed CI-bound (the cell is RED)" "^CI-GRADED: rdk"; }
  TRSRC=$_pr trmut crttrcap -e '/# CRTTRCAP$/s/.*/  :   # CRTTRCAP/'
  [ -z "$TRM" ] || { crtc_rst; crtc_rr "$_h" "$TRM" --verbose
    _rs=$(rlk "$(fkc_last_end "$_h")" u | tr ',' '\n' | sed -n 's/^touched-readers:rdk#2:CRASH:\([0-9]*\):.*$/\1/p' | sed -n 1p)
    sfx "crt/READER mutant TRCAP: with the re-run's ceiling not cut to the cap left it runs to the first ceiling (the cell is RED) (seconds [${_rs:-none}])" yes "$([ -n "$_rs" ] && [ "$_rs" -ge 18 ] && echo yes || echo no)"; }
}
crtc_rd_two() {
  crtc_rdfx 1 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  crtc_rst; crtc_rr "$_h" "$_pn" --verbose
  want "crt/READER leg 2: with no cap left the first run's crash row stands" "^  UNVERIFIED  touched-readers  *rdk .*crashed (SEGV, rc 139)"
  want "crt/READER leg 2: and the note says why there was no re-run" "no readers cap left for a crash re-run"
  sfx "crt/READER leg 2: the reader ran once" 1 "$(crtc_nrun 'rdk\.sh')"
}
crtc_rd_three() {
  mkcin 'sh conformance/rda.sh' 'sh conformance/rdb.sh'
  crtc_unit rda 'sleep 1; exit 139' 'sleep 3'; mkchk rdb 'exit 0'; commit_fx; : > "$d/x.md"
  { printf 'rda\t\t1\t0\tlocal\t%s\n' "$(date +%s)"; printf 'rdb\t\t5\t0\tlocal\t%s\n' "$(date +%s)"; } > "$WORK/trtab.rows"; _h=$(rlh); trtab "$_h"
  crtc_rst; crtc_rr "$_h" "$_pb"
  want "crt/READER leg 3: the first fill reader crashes, passes its re-run and reads OK" "^  OK    touched-readers  *rda .*(crash re-run: "
  want "crt/READER leg 3: the second fill reader still fits the budget left, so it runs" "^  OK    touched-readers  *rdb "
  wantnot "crt/READER leg 3: and is not listed budget spent" "^CI-GRADED: rdb (budget spent"
  TRSRC=$_pb trmut crttrfill -e '/# CRTTRFILL$/s/   # CRTTRFILL$/; _rem=$((_rem - RUN_S)); if [ "$_rem" -lt 0 ]; then _rem=0; fi   # CRTTRFILL/'
  [ -z "$TRM" ] || { crtc_rst; crtc_rr "$_h" "$TRM"
    want "crt/READER mutant TRFILL: with the re-run charged to the fill budget the second fill reader is listed budget spent (the cell is RED)" "^CI-GRADED: rdb (budget spent"; }
}
selftest_crt_reader() {
  _p=$WORK/lane-crt-rd.sh; crtc_pos "$LANE" "$_p"
  _pr=$WORK/lane-crt-rd-cap.sh; crtc_scale "$_p" "$_pr" -e 's/^TR_CAP=600$/TR_CAP=20/' -e 's/^TR_CEIL_MIN=120$/TR_CEIL_MIN=20/' -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=2/'
  _pn=$WORK/lane-crt-rd-nocap.sh; crtc_scale "$_pr" "$_pn" -e 's/^\( *\)_caprem=\$((_caprem - RUN_S)); if/\1_caprem=$((_caprem - RUN_S - 100)); if/'
  _pb=$WORK/lane-crt-rd-fill.sh; crtc_scale "$_p" "$_pb" -e 's/^TR_BUDGET_DEFAULT=300$/TR_BUDGET_DEFAULT=8/'
  crtc_rd_one; crtc_rd_two; crtc_rd_three
}
# C-CRT-TWIN: a twin re-runs with its substituted argv (leg 1); a clean NOT ENFORCED re-run still reads N/A, with the clause (leg 2, hosted-tracker fixture); the re-run conf check refuses a re-run whose conf the first run made (leg 3; CRTTWCONF).
selftest_crt_twin() {
  _p=$WORK/lane-crt-tw.sh; crtc_pos "$LANE" "$_p"
  crtc_twfx 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --verbose
  sfx "crt/TWIN leg 1: rc 0" 0 "$DVRC"
  want "crt/TWIN leg 1: the twin row reads OK with the clause" "^  OK    twin  *beta beta\.sh .*(crash re-run: the first run crashed: SEGV, rc 139; first run [0-9]* s)"
  sfx "crt/TWIN leg 1: the twin was run twice" 2 "$(crtc_nrun 'beta\.sh')"
  TRSRC=$_p trmut crttwin -e '/# CRTTWIN$/s/.*/  :   # CRTTWIN/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d"
    wantnot "crt/TWIN mutant TWINSITE: with the twin hook removed the crashed twin is not re-run, so it reads no OK (the cell is RED)" "^  OK    twin  *beta beta"; }
  # leg 3 (before leg 2, whose N/A early return would skip it): the first run of a twin makes its credential-free conf and crashes; the re-run is refused by the conf check (the re-run's own words), the first run's crash row stands, and the twin ran once, with no CRT entry
  mkcin 'if sh conformance/beta.sh; then echo ok; fi' 'sh conformance/alpha.sh'; crtc_unit beta 'mkdir -p .kit; : > .kit/credential-free.conf; echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  tw beta twin 'if sh conformance/beta.sh' 'beta.sh --conf .kit/credential-free.conf' 0 '' 'fixture'; commit_fx
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --verbose; _e=$(pl_end "$_h" || :)
  want "crt/TWIN leg 3: the first run's crash row stands" "^  UNVERIFIED  twin  *beta beta\.sh .*crashed (SEGV, rc 139)"
  want "crt/TWIN leg 3: the conf check refuses the re-run, in the re-run's words (the UNV)" "twin beta: its credential-free conf .kit/credential-free.conf EXISTS in this tree - no crash re-run is made"
  want "crt/TWIN leg 3: and the REFUSED note names the conf and the re-run" "REFUSED: twin beta names .kit/credential-free.conf as its credential-free conf.*no crash re-run is made"
  wantnot "crt/TWIN leg 3: and no re-run clause is on the row" "crash re-run: "
  sfx "crt/TWIN leg 3: the twin was run once" 1 "$(crtc_nrun 'beta\.sh')"
  sfx "crt/TWIN leg 3: u= holds only the first run's CRASH" "twin:beta:CRASH" "$(crtc_u "$_e" twin:beta)"
  rm -f "$d/.kit/credential-free.conf"
  TRSRC=$_p trmut crttwconf -e '/# CRTTWCONF$/s/.*/  :   # CRTTWCONF/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --verbose
    sfx "crt/TWIN mutant TWCONF: with the re-run conf check removed the twin is run twice (the cell is RED)" 2 "$(crtc_nrun 'beta\.sh')"
    want "crt/TWIN mutant TWCONF: and the row reads OK with the re-run clause (the cell is RED)" "^  OK    twin  *beta beta\.sh .*(crash re-run: "; }
  rm -f "$d/.kit/credential-free.conf"
  if [ -z "$KROOT" ] || [ ! -f "$KROOT/conformance/backlog-lib.sh" ]; then echo "PASS: crt/TWIN leg 2: N/A - no backlog-lib.sh to build the hosted-tracker twin fixture from"; return 0; fi
  twfx jira '' 0 0
  mkchk loop-state 'if [ ! -e "'"$d"'/mk.loop-state" ]; then : > "'"$d"'/mk.loop-state"; echo FIRSTRUN-OUT; exit 139; fi
echo "loop-state: scope check N/A (no scope declared)"
{ echo "loop-state: row check NOT ENFORCED: backend x — fixture"; echo "loop-state: FAIL — h does not carry a valid Entry Declaration."; echo "  boilerplate"; } >&2
exit 1'
  commit_fx; _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d"; _e=$(pl_end "$_h" || :)
  want "crt/TWIN leg 2: a clean NOT ENFORCED re-run reads N/A with the clause" "^  N/A   loop-state  NOT ENFORCED only (backend 'jira').*crash re-run: the first run crashed: SEGV, rc 139"
  sfx "crt/TWIN leg 2: u= holds CRT then CRR for the twin (the N/A row logs the re-run's verdict)" "twin:loop-state:CRT twin:loop-state#2:CRR" "$(crtc_u "$_e" twin:loop-state)"
}
# C-CRT-ONLY: heavy, secret-scan and board units, adopter-told (core-live and as a core-selftest group), a SKIP block, a ceiling kill and a failed crash scan are never re-run. The secret-scan, board and ceiling legs are structural pins: their code never reaches the hook (no mutant).
crtc_o_heavy() {   # <lane> -> DVOUT of a --slow --verbose run of a fixture whose heavy-row check always crashes
  one_step; mkchk alpha 'echo HEAVY-OUT; exit 139'; tw alpha heavy '' '' '' 60 'fixture: a one-minute budget'; commit_fx
  rnl "$1" "$d" --slow --verbose
}
crtc_o_scan() {   # <lane> -> DVOUT of a default run whose secret-scan checker always crashes
  mkcin 'sh conformance/beta.sh'; mkchk beta 'exit 0'; mkchk secret-scan-wired 'echo SCAN-OUT; exit 139'; commit_fx; : > "$d/notes.txt"
  rnl "$1" "$d" --verbose
}
crtc_o_told() {   # <lane> -> DVOUT of a --warranted run of adopter-told as a core-live check that always crashes
  mkcin 'sh conformance/adopter-told.sh'; mkchk adopter-told 'echo TOLD-OUT; exit 139'; commit_fx
  rnl "$1" "$d" --warranted --verbose
}
crtc_o_wired() {   # <lane> -> DVOUT of a --warranted run of secret-scan-wired as a core-live check that always crashes
  mkcin 'sh conformance/secret-scan-wired.sh'; mkchk secret-scan-wired 'echo WIRED-OUT; exit 139'; commit_fx
  rnl "$1" "$d" --warranted --verbose
}
crtc_o_toldst() {   # <lane> -> DVOUT of a run of adopter-told as the core-selftest group conformance/adopter-told.sh@g1, which always crashes
  crtc_st 'case $1 in
--groups) echo g1 ;;
--group) echo TOLD-OUT; exit 139 ;;
*) echo "TARGET: $1 (both faces)" ;;
esac' conformance/adopter-told.sh
  printf '#!/bin/sh\nST_GROUPS=%s\ncase ${1-} in\n  --selftest) exit 0 ;;\nesac\n' "'g1'" > "$d/conformance/adopter-told.sh"; commit_fx
  plr "$(rlh)" "$1" --verbose
}
crtc_o_skip() {   # <lane> -> DVOUT of a --warranted run of a check whose block holds a SKIP line and a crash line
  mkcin 'sh conformance/alpha.sh'; mkchk alpha 'echo "SKIP: sometool absent"; printf "%s %s\n" Segmentation "fault: 11"; exit 0'; commit_fx
  rnl "$1" "$d" --warranted --verbose
}
crtc_o_scanf() {   # <lane> -> DVOUT of a --warranted run under a grep that fails on the crash pattern, so every crash scan could not run
  _sg=$WORK/crt.stub; mkdir -p "$_sg"
  printf '#!/bin/sh\nfor _a in "$@"; do\n  case $_a in\n    *Segmentation*) exit 2 ;;\n  esac\ndone\nexec %s "$@"\n' "$(command -v grep)" > "$_sg/grep"; chmod +x "$_sg/grep"
  mkcin 'sh conformance/alpha.sh'; mkchk alpha 'echo SCANF-OUT; exit 0'; commit_fx
  DVOUT=$( cd "$d" && PATH="$_sg:$PATH" sh "$1" --base HEAD --warranted --verbose 2>&1 ) && DVRC=0 || DVRC=$?
}
crtc_o_pins() {   # the board leg and the ceiling leg: each reads as today with one run
  bg_fixture '| `X-1` | Done | x |'; mkchk backlog-current 'echo BOARD-OUT; exit 139'
  rnl "$_p" "$d" --verbose
  want "crt/ONLY (board): a crashed board gate reads UNVERIFIED crashed" "^  UNVERIFIED  core-board .*crashed (SEGV, rc 139)"
  sfx "crt/ONLY (board): and ran once (a pin: board gates never reach the hook)" 1 "$(crtc_nrun 'backlog-current\.sh \.')"
  _cc=$WORK/lane-crt-only-ceil.sh; crtc_scale "$_p" "$_cc" -e 's/ 120 PREPUSH_CEILING_S)/ 2 PREPUSH_CEILING_S)/'
  one_step; mkchk alpha 'printf "%s %s\n" Segmentation "fault: 11"; sleep 6'; commit_fx
  rnl "$_cc" "$d" --warranted --verbose
  want "crt/ONLY (ceiling): a ceiling kill with a crash line stays a FAIL naming the crash line" "^  FAIL  core-live .*exceeded ceiling.*crash line also present"
  sfx "crt/ONLY (ceiling): and ran once (a pin: a ceiling kill is never crash evidence)" 1 "$(crtc_nrun 'alpha\.sh')"
}
selftest_crt_only() {
  _p=$WORK/lane-crt-only.sh; crtc_pos "$LANE" "$_p"
  crtc_o_heavy "$_p"
  want "crt/ONLY (heavy): a crashed heavy arm reads UNVERIFIED crashed" "^  UNVERIFIED  heavy .*crashed (SEGV, rc 139)"
  sfx "crt/ONLY (heavy): and ran once" 1 "$(crtc_nrun 'alpha\.sh')"
  # The secret-scan leg is a structural pin, like the board leg: run_secretscan_scoped records through report_inv and has no crash hook, so no bucket change can re-run it. The BUCKET mutant is killed by the heavy leg alone.
  TRSRC=$_p trmut crtbucket -e "/# CRTLIST\$/s/ twin'/ twin heavy core-secretscan core-board'/"
  [ -z "$TRM" ] || { crtc_o_heavy "$TRM"
    sfx "crt/ONLY mutant BUCKET: with the heavy bucket on the list the crashed heavy arm is run twice (the cell is RED)" 2 "$(crtc_nrun 'alpha\.sh')"; }
  crtc_o_scan "$_p"
  want "crt/ONLY (secret-scan): a crashed secret scan reads UNVERIFIED crashed" "^  UNVERIFIED  core-secretscan .*crashed (SEGV, rc 139)"
  sfx "crt/ONLY (secret-scan): and ran once" 1 "$(crtc_nrun 'secret-scan-wired\.sh')"
  crtc_o_pins
  crtc_o_told "$_p"
  sfx "crt/ONLY (adopter-told, core-live): ran once" 1 "$(crtc_nrun 'adopter-told\.sh')"
  crtc_o_wired "$_p"
  want "crt/ONLY (secret-scan-wired, core-live): a crashed secret-scan-wired check reads UNVERIFIED crashed" "^  UNVERIFIED  core-live  *secret-scan-wired .*crashed (SEGV, rc 139)"
  wantnot "crt/ONLY (secret-scan-wired, core-live): with no re-run clause" "crash re-run"
  TRSRC=$_p trmut crtnever -e "/# CRTNEVER\$/s/'adopter-told secret-scan-wired'/'x-none'/"
  [ -z "$TRM" ] || { crtc_o_told "$TRM"
    sfx "crt/ONLY mutant NEVER: with the never-list emptied adopter-told is run twice (the cell is RED)" 2 "$(crtc_nrun 'adopter-told\.sh')"
    crtc_o_wired "$TRM"
    want "crt/ONLY mutant NEVER: and secret-scan-wired is re-run and reads crashed again (the cell is RED)" "^  UNVERIFIED  core-live  *secret-scan-wired .*(crash re-run: crashed again"; }
  crtc_o_toldst "$_p"
  sfx "crt/ONLY (adopter-told, core-selftest group): the group unit was called once" 1 "$(crtc_nrun 'selftest-hermetic\.sh --group g1 conformance/adopter-told\.sh')"
  TRSRC=$_p trmut crtnorm -e '/# CRTNORM$/s/\$(crt_norm "\$2")/"$2"/'
  [ -z "$TRM" ] || { crtc_o_toldst "$TRM"
    sfx "crt/ONLY mutant NORM: with the target name not normalised the group unit slips past the never-list and is called twice (the cell is RED)" 2 "$(crtc_nrun 'selftest-hermetic\.sh --group g1 conformance/adopter-told\.sh')"; }
  crtc_o_skip "$_p"
  sfx "crt/ONLY (SKIP): a block with a SKIP line and a crash line is run once" 1 "$(crtc_nrun 'alpha\.sh')"
  TRSRC=$_p trmut crtskip -e '/# CRTSKIP$/s/.*/  :   # CRTSKIP/'
  [ -z "$TRM" ] || { crtc_o_skip "$TRM"
    sfx "crt/ONLY mutant SKIP: with the SKIP test removed the block is run twice (the cell is RED)" 2 "$(crtc_nrun 'alpha\.sh')"; }
  crtc_o_scanf "$_p"
  want "crt/ONLY (scan failed): a crash scan that could not run reads UNVERIFIED" "^  UNVERIFIED  core-live  *alpha .*crash scan could not run"
  sfx "crt/ONLY (scan failed): and the unit ran once" 1 "$(crtc_nrun 'alpha\.sh')"
  TRSRC=$_p trmut crtscanf -e '/# CRTSCANF$/s/.*/  :   # CRTSCANF/'
  [ -z "$TRM" ] || { crtc_o_scanf "$TRM"
    sfx "crt/ONLY mutant SCANF: with a failed scan made eligible the unit is run twice (the cell is RED)" 2 "$(crtc_nrun 'alpha\.sh')"; }
}
# C-CRT-BOUND: once per name (leg 1: two argvs of one script, both crashing, with the run log on and with it off) and at most 3 per run (leg 2: four crashing units).
crtc_bound_run() {   # <lane> <home> -> a --warranted --verbose run of the two-argv fixture under that HOME
  rnlh "$2" "$1" "$d" --warranted --verbose
}
crtc_bound_one() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/alpha.sh --again'; mkchk alpha 'echo BOUND-OUT; exit 139'; commit_fx
  crtc_bound_run "$_p" "$(rlh)"
  sfx "crt/BOUND leg 1 (run log on): the first invocation is re-run once and the second not (three runs of alpha)" 3 "$(crtc_nrun 'alpha\.sh')"
  _hf=$(rlh); _sd=$(rlf "$_hf" "$d"); mkdir -p "$_sd"; chmod 777 "$_sd"
  crtc_bound_run "$_p" "$_hf"
  want "crt/BOUND leg 1: the run log is off for this run (the leg is not vacuous)" "^# run log: off"
  sfx "crt/BOUND leg 1 (run log off): the same three runs" 3 "$(crtc_nrun 'alpha\.sh')"
  TRSRC=$_p trmut crtonce -e '/# CRTONCE$/s/.*/  :   # CRTONCE/'
  [ -z "$TRM" ] || { crtc_bound_run "$TRM" "$(rlh)"
    sfx "crt/BOUND mutant ONCE: with the seen test removed both invocations are re-run (the cell is RED)" 4 "$(crtc_nrun 'alpha\.sh')"; }
  # The crtkey mutant duplicates ONCE: it stops the key being written to CRT_SEEN, so the ONCE test never finds it (it would read the same with the log on). That CRT_SEEN is independent of the run log's RL_SEEN holds by construction (it is its own list, with its own
  # one writer, the CRTKEY line); this leg shows it by running the same fixture with the log on and with it off (the three runs of leg 1).
  TRSRC=$_p trmut crtkey -e '/# CRTKEY$/s/CRT_SEEN/RL_SEEN/g'
  [ -z "$TRM" ] || { crtc_bound_run "$TRM" "$_hf"
    sfx "crt/BOUND mutant RLSEEN: with the key kept in the run log's list and the run log off both invocations are re-run (the cell is RED)" 4 "$(crtc_nrun 'alpha\.sh')"; }
}
crtc_bound_two() {
  mkcin 'sh conformance/a1.sh' 'sh conformance/a2.sh' 'sh conformance/a3.sh' 'sh conformance/a4.sh'
  for _n in a1 a2 a3 a4; do mkchk "$_n" 'echo BOUND-OUT; exit 139'; done; commit_fx
  _h=$(rlh); rnlh "$_h" "$_p" "$d" --warranted --verbose; _e=$(pl_end "$_h" || :)
  sfx "crt/BOUND leg 2: three units are re-run and the fourth is not (seven runs)" 7 "$(crtc_nrun 'a[1-4]\.sh')"
  want "crt/BOUND leg 2: the fourth reads the cap note" "crash re-run limit reached (3 per run): a4 not re-run"
  want "crt/BOUND leg 2: and the verdict stays UNVERIFIED" "^PARITY-CORE: UNVERIFIED"
  sfx "crt/BOUND leg 2: the end record counts three re-runs" 3 "$(rlk "$_e" crt)"
  TRSRC=$_p trmut crtcap -e '/# CRTMAX$/s/CRT_MAX=3/CRT_MAX=99/'
  [ -z "$TRM" ] || { rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/BOUND mutant CAP: with the cap raised all four are re-run (the cell is RED)" 8 "$(crtc_nrun 'a[1-4]\.sh')"; }
}
selftest_crt_bound() {
  _p=$WORK/lane-crt-bound.sh; crtc_pos "$LANE" "$_p"
  crtc_bound_one; crtc_bound_two
}
# C-CRT-OS: off macOS nothing is re-run (legs 1 and 2: the OS read says Linux, then nothing), and the shipped OS read gives the host's own answer (leg 3).
crtc_os_run() {   # <lane> -> a --warranted --verbose run of a crash-then-pass fixture
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  rnlh "$(rlh)" "$1" "$d" --warranted --verbose
}
selftest_crt_os() {
  _o1=$WORK/lane-crt-os1.sh; crtc_scale "$LANE" "$_o1" -e '/# CRTOSREAD$/s/.*/  CRT_OS=Linux   # CRTOSREAD/' -e '/# CRTKIT$/s/.*/  :   # CRTKIT/'
  _o2=$WORK/lane-crt-os2.sh; crtc_scale "$LANE" "$_o2" -e '/# CRTOSREAD$/s/.*/  CRT_OS=   # CRTOSREAD/' -e '/# CRTKIT$/s/.*/  :   # CRTKIT/'
  _o3=$WORK/lane-crt-os3.sh; crtc_scale "$LANE_RJ1" "$_o3" -e '/# CRTKIT$/s/.*/  :   # CRTKIT/'   # from LANE_RJ1, not LANE: LANE reads an empty OS, and this leg runs the shipped read; LANE_RJ1 is the shipped lane at J = 1, so no pool nests (P-7)
  crtc_os_run "$_o1"
  want "crt/OS leg 1: on Linux the crashed unit reads UNVERIFIED crashed" "^  UNVERIFIED  core-live  *alpha .*crashed (SEGV, rc 139)"
  sfx "crt/OS leg 1: and is run once (alpha, then beta)" "alpha beta" "$(crtc_argv)"
  crtc_os_run "$_o2"
  sfx "crt/OS leg 2: with an empty OS read nothing is re-run (alpha, then beta)" "alpha beta" "$(crtc_argv)"
  _ho=$(/usr/bin/uname -s 2>/dev/null || :); _want=1; [ "$_ho" != Darwin ] || _want=2
  crtc_os_run "$_o3"
  sfx "crt/OS leg 3: the shipped OS read re-runs on a Darwin host and on no other (host [${_ho:-none}])" "$_want" "$(crtc_nrun 'alpha\.sh')"
  TRSRC=$_o1 trmut crtos -e '/# CRTOS$/s/.*/  :   # CRTOS/'
  [ -z "$TRM" ] || { crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/OS mutant OS: with the OS test removed a Linux read still re-runs (the cell is RED)" "alpha alpha beta" "$(crtc_argv)"; }
  if [ "$_ho" = Darwin ]; then _mv='  CRT_OS=   # CRTOSREAD'; _mw=1; else _mv='  CRT_OS=Darwin   # CRTOSREAD'; _mw=2; fi
  TRSRC=$_o3 trmut crtosread -e "/# CRTOSREAD\$/s/.*/$_mv/"
  [ -z "$TRM" ] || { crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/OS mutant OSREAD: with the read hard-coded to the other answer the host's own answer is lost (the cell is RED)" "$_mw" "$(crtc_nrun 'alpha\.sh')"; }
}
# C-CRT-OFFKIT: outside the kit tree nothing is re-run (the kit-tree test as shipped, on an adopter-shaped fixture).
selftest_crt_offkit() {
  _p=$WORK/lane-crt-offkit.sh; sed -e '/# CRTOSREAD$/s/.*/  CRT_OS=Darwin   # CRTOSREAD/' "$LANE" > "$_p"
  if cmp -s "$LANE" "$_p"; then echo "FAIL: crt/OFFKIT: the test copy of the lane changed nothing (no OS-read line yet)"; SF=1; fi
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; ( cd "$d" && git rm -q docs/ROADMAP-KIT.md ); commit_fx
  crtc_rst; rnlh "$(rlh)" "$_p" "$d" --warranted --verbose
  want "crt/OFFKIT: on an adopter-shaped tree the crashed unit reads UNVERIFIED crashed" "^  UNVERIFIED  core-live  *alpha .*crashed (SEGV, rc 139)"
  wantnot "crt/OFFKIT: with no re-run clause" "crash re-run"
  sfx "crt/OFFKIT: and is run once (alpha, then beta)" "alpha beta" "$(crtc_argv)"
  TRSRC=$_p trmut crtkit -e '/# CRTKIT$/s/.*/  :   # CRTKIT/'
  [ -z "$TRM" ] || { crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/OFFKIT mutant KIT: with the kit-tree test removed an adopter tree re-runs too (the cell is RED)" "alpha alpha beta" "$(crtc_argv)"; }
}
# C-CRT-NOREC: a re-run pair writes no cache line and no @selftest, @selftest-k, @pool-k or reader time row. The marker of these cells lives outside the repo, so the tree stays clean and the cache stays on.
crtc_norec_live() {   # <lane> -> CRTC_R = "<alpha lines> <beta lines>" in the --warranted pass cache after a run of alpha (crash, then pass) and beta (passes)
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; crtc_unit alpha 'exit 139' 'echo SECONDRUN-OUT'; mkchk beta 'exit 0'; commit_fx
  _nh=$(rlh); crtc_rr "$_nh" "$1" --warranted
  _nf=$_nh/.local/state/sparkwright/prepush/$(git -C "$d" rev-list --max-parents=0 HEAD | sed -n 1p)/passed
  CRTC_R="$(crtc_cnt "$_nf" 'core-live alpha') $(crtc_cnt "$_nf" 'core-live beta')"; CRTC_M=""
}
crtc_norec_st() {   # <lane> -> CRTC_R = "<@selftest rows after the absorbed run> <rows after a clean run on the same blob>" for scripts/x.sh
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; exit 139; fi
printf "  PASS: face (a) x (3 s) battery: ok\n  PASS: face (b) x (4 s) battery: ok\n"; echo "TARGET: $1 (both faces)"' scripts/x.sh
  _nh=$(rlh); : > "$WORK/trtab.rows"; trtab "$_nh"; plr "$_nh" "$1"; _nt=$(pl_times "$_nh"); _n1=$(crtc_rows "$_nt" @selftest)
  plr "$_nh" "$1"; CRTC_R="$_n1 $(crtc_rows "$_nt" @selftest)"; CRTC_M=""
}
crtc_norec_rd() {   # <lane> -> CRTC_R = "<rows of rdf in the times table after the absorbed run> <rows after a clean run>"
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  crtc_fillfx rdf 'exit 139' 'echo SECONDRUN-OUT'; _nh=$(rlh); : > "$WORK/trtab.rows"; trtab "$_nh"
  crtc_rr "$_nh" "$1"; _nt=$(pl_times "$_nh"); _n1=$(crtc_rows "$_nt" rdf)
  crtc_rr "$_nh" "$1"; CRTC_R="$_n1 $(crtc_rows "$_nt" rdf)"; CRTC_M=""
}
crtc_norec_stk() {   # <ST_CEIL=2 lane> -> CRTC_R = "<@selftest-k rows> <@pool-k rows>" after a run where x crashes and its re-run hangs past the ceiling (serial)
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  crtc_st 'if [ ! -e "@M@" ]; then : > "@M@"; exit 139; fi
sleep 6' scripts/x.sh
  _nh=$(rlh); : > "$WORK/trtab.rows"; trtab "$_nh"; plr "$_nh" "$1"; _nt=$(pl_times "$_nh"); CRTC_R="$(crtc_rows "$_nt" @selftest-k) $(crtc_rows "$_nt" @pool-k)"; CRTC_M=""
}
crtc_norec_pk() {   # <J = 2 ST_CEIL=2 lane> -> CRTC_R as above, pooled: x crashes in the pool and its tail run hangs
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  crtc_st 'if [ "$1" = scripts/x.sh ]; then
  if [ ! -e "@M@" ]; then : > "@M@"; exit 139; fi
  sleep 6
fi
echo "TARGET: $1 (both faces)"' scripts/p.sh scripts/x.sh
  _nh=$(rlh); : > "$WORK/trtab.rows"; trtab "$_nh"; plr "$_nh" "$1"; _nt=$(pl_times "$_nh"); CRTC_R="$(crtc_rows "$_nt" @selftest-k) $(crtc_rows "$_nt" @pool-k)"; CRTC_M=""
}
crtc_norec_pst() {   # <J = 2 lane> -> CRTC_R = "<@selftest rows>" after a pooled target crashes in the pool and passes its tail re-run (the pool writes no @selftest row itself)
  CRTC_M=$(mktemp -d "${TMPDIR:-/tmp}/fx-crtm-XXXXXX")
  crtc_st 'if [ "$1" = scripts/x.sh ] && [ ! -e "@M@" ]; then : > "@M@"; exit 139; fi
printf "  PASS: face (a) x (3 s) battery: ok\n  PASS: face (b) x (4 s) battery: ok\n"; echo "TARGET: $1 (both faces)"' scripts/p.sh scripts/x.sh
  _nh=$(rlh); : > "$WORK/trtab.rows"; trtab "$_nh"; plr "$_nh" "$1"; _nt=$(pl_times "$_nh"); CRTC_R=$(crtc_rows "$_nt" @selftest); CRTC_M=""
}
crtc_norec_mut() {   # <label> <lane> <function> <sed expr> <want> -> the mutant of one guard: with the guard removed the same run's rows are not the expected ones
  TRSRC=$2 trmut "crtnr$1" -e "$4"
  [ -z "$TRM" ] || { "$3" "$TRM"
    sfx "crt/NOREC mutant NR$1: with that guard removed the re-run pair writes its row (the cell is RED)" differs "$([ "$CRTC_R" = "$5" ] && echo same || echo differs)"; }
}
selftest_crt_norec() {
  _p=$WORK/lane-crt-nr.sh; crtc_pos "$LANE" "$_p"
  crtc_norec_live "$_p"; sfx "crt/NOREC (cache): an absorbed unit leaves no pass-cache line while an ordinary one does (alpha, beta)" "0 1" "$CRTC_R"
  crtc_norec_mut 1 "$_p" crtc_norec_live '/# CRTNR1/s/ && \[ "\$CRT_ON" -eq 0 \]//' "0 1"
  crtc_norec_st "$_p"; sfx "crt/NOREC (@selftest): an absorbed target leaves no time row, a clean run on the same blob does" "0 1" "$CRTC_R"
  crtc_norec_mut 3S "$_p" crtc_norec_st '/# CRTNR3S$/s/.*/  :   # CRTNR3S/' "0 1"
  crtc_norec_rd "$_p"; sfx "crt/NOREC (reader time): an absorbed reader leaves no time row, a clean run does" "0 1" "$CRTC_R"
  crtc_norec_mut 6 "$_p" crtc_norec_rd '/# CRTNR6$/s/\[ "\$CRT_ON" -eq 1 \] || //' "0 1"
  _pc=$WORK/lane-crt-nr-ceil.sh; crtc_scale "$_p" "$_pc" -e 's/^ST_CEIL=3600$/ST_CEIL=2/'
  crtc_norec_stk "$_pc"; sfx "crt/NOREC (@selftest-k): a re-run killed at the runaway ceiling leaves no floor" "0 0" "$CRTC_R"
  crtc_norec_mut 4S "$_pc" crtc_norec_stk '/# CRTNR4S$/s/.*/  :   # CRTNR4S/' "0 0"
  crtc_perl || return 0
  _p2=$WORK/lane-crt-nr2.sh; crtc_pos "$LANE_J2" "$_p2"
  crtc_norec_live "$_p2"; sfx "crt/NOREC (pooled cache): an absorbed pooled unit leaves no pass-cache line" "0 1" "$CRTC_R"
  crtc_norec_mut 2 "$_p2" crtc_norec_live '/# CRTNR2$/s/ && \[ "\$CRT_ON" -eq 0 \]//' "0 1"
  _p2c=$WORK/lane-crt-nr2-ceil.sh; crtc_scale "$_p2" "$_p2c" -e 's/^ST_CEIL=3600$/ST_CEIL=2/'
  crtc_norec_pk "$_p2c"; sfx "crt/NOREC (pool tail): a pooled re-run killed in the tail leaves no @selftest-k and no @pool-k row" "0 0" "$CRTC_R"
  crtc_norec_mut 5 "$_p2c" crtc_norec_pk '/# CRTNR5$/s/ || \[ "\$CRT_ON" -eq 1 \]//' "0 0"
  crtc_norec_mut 4 "$_p2c" crtc_norec_pk '/# CRTNR4 /s/ || \[ "\$CRT_ON" -eq 1 \]//' "0 0"
  crtc_norec_pst "$_p2"; sfx "crt/NOREC (pooled @selftest): a pooled target absorbed in the tail leaves no time row" "0" "$CRTC_R"
  crtc_norec_mut 3 "$_p2" crtc_norec_pst '/# CRTNR3$/s/ || \[ "\$CRT_ON" -eq 1 \]//' "0"
}
# C-CRT-PATHS: J = 1, J = 2 pooled and J = 2 with the pool not taken all re-run once; a pooled pass reads CRR, not RACE, for both S1 and S2; a fail-deferred pooled unit whose tail run crashes gets no third run.
crtc_paths_live() {   # <lane> <label> -> the asserts of a core-live crash, then pass, run once more
  _h=$(rlh); crtc_rst; rnlh "$_h" "$1" "$d" --warranted --verbose; _e=$(pl_end "$_h" || :)
  sfx "crt/PATHS $2: the unit ran twice" 2 "$(crtc_nrun 'alpha\.sh')"
  want "crt/PATHS $2: it reads OK and names the re-run" "^  OK    core-live  *alpha .*(crash re-run: "
  sfx "crt/PATHS $2: u= holds CRT then CRR" "core-live:alpha:CRT core-live:alpha#2:CRR" "$(crtc_u "$_e" core-live:alpha)"
  wantnot "crt/PATHS $2: and no RACE is claimed" "RACE"
}
crtc_paths_pool() {   # the pooled legs: the pool taken (two units), the pool not taken (one unit), a pooled S2 target, a fail-deferred unit
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; crtc_paths_live "$_p2" "J = 2 pooled"
  mkcin 'sh conformance/alpha.sh'; crtc_unit alpha 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; commit_fx; crtc_paths_live "$_p2" "J = 2, pool not taken"
  crtc_st 'if [ "$1" = scripts/x.sh ] && [ ! -e "@M@" ]; then : > "@M@"; printf "  UNVERIFIED (%s crashed: SEGV, rc 139)\n" "face (b)"; exit 1; fi
echo "TARGET: $1 (both faces)"' scripts/p.sh scripts/x.sh
  _h=$(rlh); crtc_rst; plr "$_h" "$_p2"; _e=$(pl_end "$_h" || :)
  want "crt/PATHS S2: a pooled target with the face-crash line passes its tail re-run and reads OK with the clause" "^  OK    core-selftest  *scripts/x\.sh (both faces).*(crash re-run: "
  sfx "crt/PATHS S2: u= holds CRT then CRR" "core-selftest:scripts/x.sh:CRT core-selftest:scripts/x.sh#2:CRR" "$(crtc_u "$_e" core-selftest:scripts/x.sh)"
  wantnot "crt/PATHS S2: and no RACE is claimed" "RACE"
  TRSRC=$_p2 trmut crtrace -e '/# CRTRACE$/s/ && \[ -z "\$_pt_crt" \]//'
  [ -z "$TRM" ] || { crtc_rst; plr "$(rlh)" "$TRM"
    want "crt/PATHS mutant RACE: with the tail labelling a crash-deferred pass RACE it reads RACE (the cell is RED)" "RACE"; }
  TRSRC=$_p2 trmut crtpool -e '/# CRTPOOL$/s/.*/  :   # CRTPOOL/'
  [ -z "$TRM" ] || { crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; crtc_rst; rnlh "$(rlh)" "$TRM" "$d" --warranted --verbose
    sfx "crt/PATHS mutant POOL: with the pool's crash arm removed a pooled crash is not re-run (the cell is RED)" 1 "$(crtc_nrun 'alpha\.sh')"; }
}
crtc_paths_tail() {
  mkcin 'sh conformance/alpha.sh' 'sh conformance/beta.sh'; crtc_unit alpha 'echo FAIL-OUT; exit 1' 'exit 139'; mkchk beta 'exit 0'; commit_fx
  crtc_rst; rnlh "$(rlh)" "$_p2" "$d" --warranted --verbose
  want "crt/PATHS tail: a pooled FAIL whose tail run crashes reads UNVERIFIED crashed" "^  UNVERIFIED  core-live  *alpha .*crashed (SEGV, rc 139)"
  wantnot "crt/PATHS tail: with no re-run clause" "crash re-run"
  sfx "crt/PATHS tail: alpha ran in the pool and in the tail, and no third time (a structural pin: no code gives a tail run a further run, so there is no mutant)" 2 "$(crtc_nrun 'alpha\.sh')"
}
selftest_crt_paths() {
  _p=$WORK/lane-crt-paths.sh; crtc_pos "$LANE" "$_p"
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'; crtc_paths_live "$_p" "J = 1"
  crtc_perl || return 0
  _p2=$WORK/lane-crt-paths2.sh; crtc_pos "$LANE_J2" "$_p2"
  crtc_paths_pool; crtc_paths_tail
}
# C-CRT-LOG: the run log records CRT and CRR in u=, crt= and crr= in the end record, and --log-report accepts the records and totals them.
crtc_log_run() {   # <fixture first> <fixture later> -> _h and _e: a --warranted run of the crash fixture under a fresh HOME
  crtc_cl "$1" "$2"; _h=$(rlh); crtc_rst; rnlh "$_h" "$_p" "$d" --warranted; _e=$(pl_end "$_h" || :)
}
selftest_crt_log() {
  _p=$WORK/lane-crt-log.sh; crtc_pos "$LANE" "$_p"
  crtc_log_run 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  _lg=$(rlf "$_h" "$d")/runs.log
  sfx "crt/LOG: the end record of a re-run run matches the extended grammar" 1 "$(rlc "$_lg" "$RLE_RE")"
  sfx "crt/LOG: it carries crt=1 and crr=1" "1 1" "$(rlk "$_e" crt) $(rlk "$_e" crr)"
  sfx "crt/LOG: and u= holds CRT then CRR" "core-live:alpha:CRT core-live:alpha#2:CRR" "$(crtc_u "$_e" core-live:alpha)"
  fkc_lr "$LANE_REAL" "$_h"
  want "crt/LOG: --log-report reads the run, with no malformed line" "^# runs: 1 started, 1 ended, 0 incomplete.*; 0 malformed line(s) skipped"
  want "crt/LOG: and totals crt= and crr=" "^# .*crt=[0-9][0-9]*.*crr=[0-9][0-9]*"
  TRSRC=$LANE_REAL trmut crtgram -e '/# CRTGRAM$/s/|CRT|CRR//'
  [ -z "$TRM" ] || { fkc_lr "$TRM" "$_h"
    wantnot "crt/LOG mutant GRAM: with CRT and CRR out of the u= enum the record is skipped as malformed (the cell is RED)" "^# runs: 1 started, 1 ended"; }
  crtc_log_run 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 139'
  sfx "crt/LOG: a re-run that crashed again also matches the grammar, with crt=1 and no clean one" "1|1|0" "$(rlc "$(rlf "$_h" "$d")/runs.log" "$RLE_RE")|$(rlk "$_e" crt)|$(rlk "$_e" crr | sed 's/^$/0/')"
}
# C-CRT-CONST: the bucket list, the never-list and the cap are literals with no other assignment (the pre-marker text only).
crtc_const() {   # <lane file> -> ok, or the first thing wrong with the three literals
  _cc_t=$(sed '/BELOW this marker/q' "$1")
  if [ "$(printf '%s\n' "$_cc_t" | wc -l | tr -d ' ')" -lt 3000 ]; then echo short-region; return 0; fi
  for _cc_n in CRT_BUCKETS CRT_NEVER CRT_MAX; do
    _cc_c=$(printf '%s\n' "$_cc_t" | grep -cE "(^|[^A-Za-z0-9_])${_cc_n}=" || :)
    if [ "${_cc_c:-0}" -ne 1 ]; then echo "$_cc_n:assigned-${_cc_c:-0}-times"; return 0; fi
    _cc_l=$(printf '%s\n' "$_cc_t" | grep -E "(^|[^A-Za-z0-9_])${_cc_n}=" || :)
    if printf '%s\n' "$_cc_l" | grep -q -e '[$]'; then echo "$_cc_n:not-a-literal"; return 0; fi
    case $_cc_n in
      CRT_BUCKETS) _cc_g='# CRTLIST' ;;
      CRT_NEVER) _cc_g='# CRTNEVER' ;;
      *) _cc_g='# CRTMAX' ;;
    esac
    if ! printf '%s\n' "$_cc_l" | grep -q -F -e "$_cc_g"; then echo "$_cc_n:untagged"; return 0; fi
  done
  echo ok
}
selftest_crt_const() {
  sfx "crt/CONST: each of CRT_BUCKETS, CRT_NEVER and CRT_MAX is assigned on exactly one tagged, \$-free line of the pre-marker text" ok "$(crtc_const "$LANE_REAL")"
  sfx "crt/CONST: the cap is 3" 1 "$(sed '/BELOW this marker/q' "$LANE_REAL" | grep -c -e '^CRT_MAX=3   ' || :)"
  TRSRC=$LANE_REAL trmut crtknob -e "/# CRTLIST\$/s/^CRT_BUCKETS=\\('.*'\\)   # CRTLIST\$/CRT_BUCKETS=\${PREPUSH_CRT_BUCKETS-\\1}   # CRTLIST/"
  [ -z "$TRM" ] || sfx "crt/CONST mutant KNOB: with the list fed by an environment name the literal test fails (the cell is RED)" differs "$([ "$(crtc_const "$TRM")" = ok ] && echo same || echo differs)"
}

# ---- SWAS-1450 (group g7): the job-map legs. The helpers are not named selftest_*, so stg_check does not read them as legs.
# jm_lib <lane file> <out> — the job-reader programs and functions of a lane file, extracted to a sourceable file (the wc_lib idiom), so a mutant copy is read without being run.
jm_lib() { { sed -n "/^JOBPROG=/,/^'\$/p" "$1"; sed -n "/^PRWF=/,/^'\$/p" "$1"; sed -n '/^pr_workflows() {/,/^}/p' "$1"; } > "$2"; }
# shellcheck disable=SC1090  # sources a lane copy's extracted job-reader library (the path is built at run time)
jmi_jobs() { ( cd "$d" && . "$1" && LC_ALL=C awk "$JOBPROG" .github/workflows/ci.yml ); }   # <lib> -> JOBPROG over the fixture's ci.yml
# shellcheck disable=SC1090  # sources a lane copy's extracted job-reader library (the path is built at run time)
jmi_pr() { ( cd "$d" && . "$1" && pr_workflows ); }   # <lib> -> pr_workflows over the fixture
jmrun() { _r=$1; _l=$2; DVOUT=$( cd "$_r" && sh "$_l" --census 2>&1 ) && DVRC=0 || DVRC=$?; }   # <repo> <lane> -> DVOUT/DVRC for a --census run
# jmrow <workflow> <job> <local> <reason> — append a row to the CURRENT fixture's map (tabs built here, as tw does).
jmrow() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$d/conformance/ci-local-map.tsv"; }
# jmdoc — write the doc block the lane itself renders from the fixture's map; jmgo [lane] — jmdoc, then a census run (the lane under test, else LANE).
jmdoc() { mkdir -p "$d/docs/operations"; jm_render "$d/conformance/ci-local-map.tsv" > "$d/docs/operations/dev-inner-loop.md"; }
jmgo() { jmdoc; jmrun "$d" "${1:-$LANE}"; }
jmplain() { printf '  %s:\n    steps:\n      - run: echo c\n' "$1" >> "$d/.github/workflows/ci.yml"; }   # <job> — a job with no conformance step
jmrows12() { jmrow ci.yml j1 job -; jmrow ci.yml j2 ci-only 'forge-api: x'; }
# jmbase — ci.yml (PR-triggered; j1 two derived steps, j2 none) and a golden-path.yml that is not PR-triggered but marks the tree as the real kit. No map, no doc yet.
jmbase() {
  mkci <<'YAML'
on: pull_request
jobs:
  j1:
    steps:
      - run: sh conformance/alpha.sh
      - run: sh conformance/beta.sh --selftest
  j2:
    steps:
      - run: echo hi
YAML
  printf 'name: gp\non: workflow_dispatch\njobs:\n  g:\n    steps:\n      - run: echo hi\n' > "$d/.github/workflows/golden-path.yml"
}
# jmgate <local> <reason> — jmbase, rows for j1 and j2, and j4: a step-level if: an exclude row accounts (a CI-only step), labelled <local>.
jmgate() {
  jmbase; jmrows12
  printf '  j4:\n    steps:\n      - run: sh conformance/beta.sh --j4\n      - if: always()\n        run: sh conformance/alpha.sh --gated\n' >> "$d/.github/workflows/ci.yml"
  tw alpha exclude 'sh conformance/alpha.sh --gated' '' '' '' 'fixture: needs a forge token'
  jmrow ci.yml j4 "$1" "$2"
}
# JI1-JI7: the job reader. The fixture ids are read with their ranges and needs; a comment is no id; a malformed key is named; the scope reads the three `on:` forms.
selftest_jobmap_ids() {
  _jl=$WORK/jm-lib.sh; jm_lib "$LANE" "$_jl"
  mkci <<'YAML'
on:
  pull_request:
jobs:
  cf-doctor:            # cost: a note
    needs: [j1, 'j2']
    steps:
      - run: echo a
  # a comment at the job indent
  j1:
    needs:
      - j2   # trailing
      - j3
    steps:
      - run: echo b
  j2:
    steps:
      - run: echo c
YAML
  _jo=$(jmi_jobs "$_jl")
  sfx "jobmap/JI1: a key with a trailing comment and a plain key are both read as ids" "cf-doctor j1 j2 " "$(printf '%s\n' "$_jo" | grep -v '^@needs' | cut -f1 | tr '\n' ' ')"
  sfx "jobmap/JI2: a comment line at the job indent is no id and no malformed line" 0 "$(printf '%s\n' "$_jo" | grep -c '^!' || :)"
  sfx "jobmap/JI5: needs are read in the inline form and the block form (a trailing comment and quotes stripped)" "@needs:cf-doctor:j1 @needs:cf-doctor:j2 @needs:j1:j2 @needs:j1:j3 " "$(printf '%s\n' "$_jo" | grep '^@needs' | tr '\t\n' ': ')"
  sfx "jobmap/JI6: each range runs to the line before the next job key, and the last to the end of the file" "5-9 10-15 16-18 " "$(printf '%s\n' "$_jo" | grep -v '^@needs' | cut -f2,3 | tr '\t\n' '- ')"
  TRSRC=$LANE trmut jmidcom -e '/# JIDCOMMENT$/s|.*|    if (t ~ /^[A-Za-z0-9_-]+:$/) { sub(/:.*$/,"",k); id=k; first=NR }   # JIDCOMMENT|'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m1.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI1 mutant: a key reader anchored on a bare colon misses cf-doctor (the cell is RED)" differs "$([ "$(jmi_jobs "$_jlm" | grep -v '^@needs' | cut -f1 | tr '\n' ' ')" = 'cf-doctor j1 j2 ' ] && echo same || echo differs)"; }
  mkci <<'YAML'
jobs:
  j.x:
    steps:
      - run: echo a
YAML
  sfx "jobmap/JI3: a key outside the id charset is named, never skipped" "!${TAB}j.x:" "$(jmi_jobs "$_jl" | grep '^!')"
  d=$(mkrepo)
  printf 'name: a\non: [push, pull_request]\njobs: {}\n' > "$d/.github/workflows/a.yml"
  printf 'name: b\non: pull_request\njobs: {}\n' > "$d/.github/workflows/b.yml"
  printf 'name: c\non:\n  pull_request_target:\n    types: [opened]\njobs: {}\n' > "$d/.github/workflows/c.yml"
  printf 'name: e\non:\n  schedule:\n    - cron: x\njobs: {}\n' > "$d/.github/workflows/e.yml"
  printf 'name: f\non: workflow_dispatch\njobs: {}\n' > "$d/.github/workflows/f.yml"
  ln -s a.yml "$d/.github/workflows/lnk.yml"
  _jp=".github/workflows/a.yml .github/workflows/b.yml .github/workflows/c.yml !.github/workflows/lnk.yml "
  sfx "jobmap/JI4: the flow, scalar and block forms are in scope, a schedule-only and a dispatch-only file are out, a symlink is named" "$_jp" "$(jmi_pr "$_jl" | tr '\n' ' ')"
  TRSRC=$LANE trmut jmprhit -e '/# PRHIT$/s|.*|function hit(s) { return 1 }   # PRHIT|'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m2.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI4 mutant: a scope test that always hits takes the dispatch-only file in (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp" ] && echo same || echo differs)"; }
  # JI8: the scope reads a .yaml file and a quoted on key, and names a workflow whose on key it cannot read (a flow value that runs past its line, or no on key at all).
  d=$(mkrepo)
  printf 'name: m\non: [push,\n  pull_request]\njobs: {}\n' > "$d/.github/workflows/m.yml"
  printf 'name: n\njobs: {}\n' > "$d/.github/workflows/n.yml"
  printf 'name: q\n"on": pull_request\njobs: {}\n' > "$d/.github/workflows/q.yml"
  printf "name: s\n'on':\n  pull_request:\njobs: {}\n" > "$d/.github/workflows/s.yaml"
  _jp2="!.github/workflows/m.yml !.github/workflows/n.yml .github/workflows/q.yml .github/workflows/s.yaml "
  sfx "jobmap/JI8: a quoted on key and a .yaml file are in scope; a flow value past its line and a file with no on key are named, never skipped" "$_jp2" "$(jmi_pr "$_jl" | tr '\n' ' ')"
  TRSRC=$LANE trmut jmpryaml -e '/# PRYAML$/s|.*|  for _pw in .github/workflows/*.yml; do   # PRYAML|'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m3.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI8 mutant: a glob of *.yml only never reads the .yaml workflow (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp2" ] && echo same || echo differs)"; }
  TRSRC=$LANE trmut jmprq -e '/# PRON$/s/ONRE/"^on:"/g'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m4.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI8 mutant: an on key read only unquoted misses the quoted key (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp2" ] && echo same || echo differs)"; }
  TRSRC=$LANE trmut jmprbad -e '/# PRON$/s/bad=1/bad=0/'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m5.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI8 mutant: with the unbalanced flow value not flagged the multi-line on key reads as out of scope (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp2" ] && echo same || echo differs)"; }
  TRSRC=$LANE trmut jmprseen -e '/# PREXIT$/s/ || !seen//'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m6.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI8 mutant: with a missing on key not flagged the workflow reads as out of scope (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp2" ] && echo same || echo differs)"; }
  TRSRC=$LANE trmut jmprrc -e '/# PRRC$/s/\*) printf .*;; esac/*) : ;; esac/'
  [ -z "$TRM" ] || { _jlm=$WORK/jm-lib-m7.sh; jm_lib "$TRM" "$_jlm"
    sfx "jobmap/JI8 mutant: with the unreadable-key branch dropped the file is skipped (the cell is RED)" differs "$([ "$(jmi_pr "$_jlm" | tr '\n' ' ')" = "$_jp2" ] && echo same || echo differs)"; }
}
# JM1-JM17: the census job arm, one lock per cell, each with its hand mutant.
selftest_jobmap_census() {
  # SHARD_ARMS names the real kit's matrix jobs, which no fixture has, so every cell below (and every mutant of it, made from LANE) reads a copy of the lane whose literal is empty; JM17 and JM18 make their own copies. LANE is put back at the end.
  _jm_l0=$LANE; LANE=$WORK/lane-jm.sh; sed '/# SHARDARMS$/s/.*/SHARD_ARMS=""   # SHARDARMS/' "$_jm_l0" > "$LANE"
  jmbase; jmrows12; jmgo
  sfx "jobmap/JM1: a fully mapped fixture, with its doc block rendered from the map, is clean (rc 0)" 0 "$DVRC"
  want "jobmap/JM1: and the summary counts workflows, jobs, rows and labels" "^# census jobs: 1 workflows · 2 jobs · 2 rows · 1 job · 0 partial · 1 ci-only · 0 red$"
  jmbase; jmrows12; jmplain j3; jmgo
  sfx "jobmap/JM2: a ci.yml job with no row reds" 1 "$DVRC"
  want "jobmap/JM2: and the job is named" "^# MAP MISSING: ci.yml j3 "
  trmut jmmiss -e '/# JMMISS$/s/.*/  nop=0   # JMMISS/'
  [ -z "$TRM" ] || { jmgo "$TRM"; wantnot "jobmap/JM2 mutant: with the missing-row check off the unmapped job reads clean (the cell is RED)" "^# MAP MISSING"; }
  jmbase; jmrows12; jmrow ci.yml gone ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM3: a row for a job that no longer exists reds" 1 "$DVRC"
  want "jobmap/JM3: and the stale row is named" "^# MAP STALE: the row for ci.yml gone "
  trmut jmstale -e '/# JMSTALE$/s/.*/  nop=0   # JMSTALE/'
  [ -z "$TRM" ] || { jmgo "$TRM"; wantnot "jobmap/JM3 mutant: with the stale-row check off the dead row reads clean (the cell is RED)" "^# MAP STALE"; }
  jmgate job -; jmgo
  sfx "jobmap/JM4: a job row on a job with a CI-only step reds" 1 "$DVRC"
  want "jobmap/JM4: and the job is named" "^# MAP job-but-CI-only: ci.yml j4 "
  trmut jmjobctx -e '/# JMJOBCTX$/s/.*/  nop=0   # JMJOBCTX/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM4 mutant: with the context check off the job row reads clean (the cell is RED)" 0 "$DVRC"; }
  jmgate partial 'forge-api: the gated step'; jmgo
  sfx "jobmap/JM4: the same job labelled partial is clean (the red is the label, not the fixture)" 0 "$DVRC"
  jmbase; jmrows12; jmplain j3; jmrow ci.yml j3 ci-only ''; jmgo
  sfx "jobmap/JM5: a ci-only row with no reason reds" 1 "$DVRC"
  want "jobmap/JM5: and the row is named" "a ci-only row needs a reason"
  trmut jmnoreason -e '/# JMNOREASON$/s/.*/  nop=0   # JMNOREASON/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM5 mutant: with the reason check off the empty reason reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrows12; jmplain j3; jmrow ci.yml j3 ci-only 'flaky: it sometimes fails'; jmgo
  sfx "jobmap/JM6: a reason word outside the closed list reds" 1 "$DVRC"
  want "jobmap/JM6: and the word is named" "the reason word is outside the closed list: flaky"
  trmut jmword -e '/# JMWORD$/s|.*|  if (l != "job" \&\& r != "" \&\& r !~ /^[a-z]/) red("row " FNR " (" w " " j "): the reason word is outside the closed list: " r)   # JMWORD|'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM6 mutant: with any lowercase word accepted the unknown word reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrow ci.yml j1 ci-only 'forge-api: x'; jmrow ci.yml j2 ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM7: a ci-only row on a job with a derivable step reds" 1 "$DVRC"
  want "jobmap/JM7: and the job is named" "^# MAP ci-only-but-derivable: ci.yml j1 "
  trmut jmcider -e '/# JMCIDER$/s/.*/  nop=0   # JMCIDER/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM7 mutant: with the derivable check off the ci-only row reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrows12; printf 'name: o\non: pull_request\njobs:\n  o1:\n    steps:\n      - run: echo hi\n' > "$d/.github/workflows/other.yml"; jmgo
  sfx "jobmap/JM8: a job of a second PR-triggered workflow with no row reds" 1 "$DVRC"
  want "jobmap/JM8: and the workflow and job are named" "^# MAP MISSING: other.yml o1 "
  trmut jmscope -e '/# JMSCOPE$/s|.*|  echo .github/workflows/ci.yml > "$_jm.wfs"   # JMSCOPE|'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM8 mutant: with the scope fixed at ci.yml the second workflow is never read (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrun "$d" "$LANE"
  sfx "jobmap/JM9: a kit-shaped tree (golden-path.yml present) with no map reds" 1 "$DVRC"
  want "jobmap/JM9: and the absence is named" "^# MAP ABSENT: conformance/ci-local-map.tsv "
  trmut jmabsent -e '/# JMABSENT$/s/return 1; fi/return 0; fi/'
  [ -z "$TRM" ] || { jmrun "$d" "$TRM"; sfx "jobmap/JM9 mutant: with the absence read as a pass the missing map is rc 0 (the cell is RED)" 0 "$DVRC"; }
  rm -f "$d/.github/workflows/golden-path.yml"; jmrun "$d" "$LANE"
  sfx "jobmap/JM9: without golden-path.yml (a fixture, not the kit) the same tree is N/A, rc 0" 0 "$DVRC"
  want "jobmap/JM9: and it says so" "^N/A: no conformance/ci-local-map.tsv"
  jmbase; jmrows12; jmdoc
  sed 's/forge-api: x/forge-api: y/' "$d/docs/operations/dev-inner-loop.md" > "$d/doc.tmp" && mv "$d/doc.tmp" "$d/docs/operations/dev-inner-loop.md"
  jmrun "$d" "$LANE"
  sfx "jobmap/JM10: a doc block that differs from the map by one cell reds" 1 "$DVRC"
  want "jobmap/JM10: and the drift is named" "^# MAP DOC DRIFT: "
  want "jobmap/JM10: and counted in the summary" "· 1 red$"
  trmut jmdoc -e '/# JMDOC$/s/.*/  :   # JMDOC/'
  [ -z "$TRM" ] || { jmrun "$d" "$TRM"; sfx "jobmap/JM10 mutant: with the doc comparison off the drifted block reads clean (the cell is RED)" 0 "$DVRC"; }
  printf 'no block here\n' > "$d/docs/operations/dev-inner-loop.md"; jmrun "$d" "$LANE"
  sfx "jobmap/JM10: a doc with no markers is RED on a kit-shaped tree, never N/A (errata E1)" 1 "$DVRC"
  rm -f "$d/docs/operations/dev-inner-loop.md"; jmrun "$d" "$LANE"
  sfx "jobmap/JM10: and so is a missing doc" 1 "$DVRC"
  jmbase; jmrows12; printf '  cf-doctor:            # cost: a note\n    steps:\n      - run: echo c\n' >> "$d/.github/workflows/ci.yml"
  jmrow ci.yml cf-doctor ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM11: a job key with a trailing comment is read and mapped (rc 0)" 0 "$DVRC"
  want "jobmap/JM11: and it is counted" "^# census jobs: 1 workflows · 3 jobs · 3 rows "
  TRSRC=$LANE trmut jmidcom2 -e '/# JIDCOMMENT$/s|.*|    if (t ~ /^[A-Za-z0-9_-]+:$/) { sub(/:.*$/,"",k); id=k; first=NR }   # JIDCOMMENT|'
  [ -z "$TRM" ] || { jmgo "$TRM"; want "jobmap/JM11 mutant: a reader that misses the commented key reds the census on it (the cell is RED)" "^# MAP MALFORMED job line in ci.yml: cf-doctor:"; }
  _jf=$WORK/jm-render.tsv; printf '# header\n\nci.yml\tj1\tjob\t-\n' > "$_jf"
  _jw=$(printf '%s\n' '<!-- ci-local-map:begin -->' '| workflow | job | local | reason |' '|---|---|---|---|' '| ci.yml | `j1` | job | - |' '<!-- ci-local-map:end -->')
  sfx "jobmap/JM12: the doc rendering is the fixed one (markers, header, a row with the job in backticks; comments and blanks dropped)" "$_jw" "$(jm_render "$_jf")"
  trmut jmrend -e '/# JMRENDR$/s/ BT \$2 BT / $2 /'
  [ -z "$TRM" ] || { _jm1=$WORK/jm-render-mut.sh; { sed -n '/^jm_render() {/,/^}/p' "$TRM"; } > "$_jm1"
    # shellcheck disable=SC1090  # sources a mutant copy's extracted jm_render (the path is built at run time)
    sfx "jobmap/JM12 mutant: a rendering without the backticks no longer equals the fixed one (the cell is RED)" differs "$([ "$( . "$_jm1"; jm_render "$_jf" )" = "$_jw" ] && echo same || echo differs)"; }
  jmbase; jmrows12; ln -s ci.yml "$d/.github/workflows/lnk.yml"; jmgo
  sfx "jobmap/JM13: a symlinked workflow reds, never skipped" 1 "$DVRC"
  want "jobmap/JM13: and it is named" "^# MAP UNREADABLE WORKFLOW: .github/workflows/lnk.yml"
  jmbase; jmrows12; printf 'name: o\non: pull_request\njobs:\n  j1:\n    steps:\n      - run: echo hi\n' > "$d/.github/workflows/other.yml"; jmrow other.yml j1 ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM14: one job id in two workflows reds (so --job stays unambiguous)" 1 "$DVRC"
  want "jobmap/JM14: and the id is named" "^# MAP DUPLICATE ID: job j1 is in two workflows"
  jmbase; jmrows12; jmrow ci.yml j2 ci-only 'forge-api: x'; printf 'ci.yml\tj9\tjob\n' >> "$d/conformance/ci-local-map.tsv"; jmrow ci.yml j8 maybe 'x'; jmgo
  sfx "jobmap/JM15: a second row for one job, a three-field row and a bad label all red" 1 "$DVRC"
  want "jobmap/JM15: the second row is named" "a second row for ci.yml j2"
  want "jobmap/JM15: the field count is named" "has 3 tab-separated fields, not 4"
  want "jobmap/JM15: the bad label is named" "local is not job, partial or ci-only: maybe"
  jmbase; jmrows12; printf '  j.x:\n    steps:\n      - run: echo c\n' >> "$d/.github/workflows/ci.yml"; jmgo
  sfx "jobmap/JM16: a job key outside the id charset reds the census, never skipped" 1 "$DVRC"
  want "jobmap/JM16: and the line is named" "^# MAP MALFORMED job line in ci.yml: j.x:"
  # JM17-JM18: SHARD_ARMS against the live matrix jobs (errata E2). A lane copy carries the literal under test.
  _jm_sa=$WORK/lane-jm-sa.sh; sed "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=green-on-clone'   # SHARDARMS/" "$_jm_l0" > "$_jm_sa"
  jmbase; jmrows12; printf '  jm:\n    strategy:\n      matrix:\n        shard: [1, 2]\n    steps:\n      - run: echo hi\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; jmgo "$_jm_sa"
  sfx "jobmap/JM17: an arm whose key is a live matrix job of ci.yml is clean (rc 0)" 0 "$DVRC"
  jmbase; jmrows12; jmgo "$_jm_sa"
  sfx "jobmap/JM17: an arm whose key is no live matrix job reds" 1 "$DVRC"
  want "jobmap/JM17: and the key is named" "^# MAP SHARD ARM STALE: jm is not a live matrix job of ci.yml"
  jmbase; jmrows12; printf '  jm:\n    strategy: {matrix: {shard: [1]}}\n    steps:\n      - run: echo hi\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; jmgo "$_jm_sa"
  sfx "jobmap/JM17: a job with a strategy key is a matrix job (the key is read at the job's child indent)" 0 "$DVRC"
  TRSRC=$_jm_sa trmut jmshard -e '/# JMSHARD$/s/.*/  nop=0   # JMSHARD/'
  [ -z "$TRM" ] || { jmbase; jmrows12; jmgo "$TRM"; sfx "jobmap/JM17 mutant: with the live-matrix check off the dead key reads clean (the cell is RED)" 0 "$DVRC"; }
  TRSRC=$_jm_sa trmut jmmatrix -e '/# JIMATRIX$/s/.*/  nop=0   # JIMATRIX/'
  [ -z "$TRM" ] || { jmbase; jmrows12; printf '  jm:\n    strategy:\n      matrix:\n        shard: [1, 2]\n    steps:\n      - run: echo hi\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; jmgo "$TRM"
    sfx "jobmap/JM17 mutant: with no matrix marker read the live matrix job reads as no matrix job (the cell is RED)" 1 "$DVRC"; }
  _jm_sb=$WORK/lane-jm-sb.sh; sed "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=rm-rf'   # SHARDARMS/" "$_jm_l0" > "$_jm_sb"
  jmbase; jmrows12; printf '  jm:\n    strategy:\n      matrix:\n        shard: [1, 2]\n    steps:\n      - run: echo hi\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; jmgo "$_jm_sb"
  sfx "jobmap/JM18: an arm outside the closed list reds" 1 "$DVRC"
  want "jobmap/JM18: and the arm is named" "^# MAP SHARD ARM BAD: the arm of jm is outside the closed list: rm-rf"
  TRSRC=$_jm_sb trmut jmarm -e '/# JMARM$/s/.*/  nop=0 }   # JMARM/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM18 mutant: with the arm check off the unknown arm reads clean (the cell is RED)" 0 "$DVRC"; }
  # JM19: --job derives ci.yml only, so a job of another workflow is ci-only, and its derivable step is no red.
  _jm_ow='name: o\non: pull_request\njobs:\n  o1:\n    steps:\n      - run: sh conformance/alpha.sh\n'
  jmbase; jmrows12; printf '%b' "$_jm_ow" > "$d/.github/workflows/other.yml"; jmrow other.yml o1 ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM19: a ci-only row on a job of another workflow that has a derivable step is clean (rc 0)" 0 "$DVRC"
  jmbase; jmrows12; printf '%b' "$_jm_ow" > "$d/.github/workflows/other.yml"; jmrow other.yml o1 partial 'forge-api: x'; jmgo
  sfx "jobmap/JM19: a partial row on a job of another workflow reds" 1 "$DVRC"
  want "jobmap/JM19: and the row is named" "(other.yml o1): --job derives ci.yml only, so a job of other.yml must be ci-only, not partial"
  TRSRC=$LANE trmut jmnotci -e '/# JMNOTCI$/s/.*/  nop=0   # JMNOTCI/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM19 mutant: with the other-workflow label check off the partial row reads clean (the cell is RED)" 0 "$DVRC"; }
  TRSRC=$LANE trmut jmcider2 -e '/# JMCIDER$/s/ && RW\[n\]=="ci.yml"//'
  [ -z "$TRM" ] || { jmbase; jmrows12; printf '%b' "$_jm_ow" > "$d/.github/workflows/other.yml"; jmrow other.yml o1 ci-only 'forge-api: x'; jmgo "$TRM"
    sfx "jobmap/JM19 mutant: with the ci.yml-only skip gone the other workflow's derivable step reds its ci-only row (the cell is RED)" 1 "$DVRC"; }
  # JM20: a partial row must have something --job runs: a derived step, a twin row, a leg of a join or a lane arm.
  jmbase; jmrows12; jmplain j3; jmrow ci.yml j3 partial 'forge-api: x'; jmgo
  sfx "jobmap/JM20: a partial row on a job with no derived step, no twin, no leg and no arm reds" 1 "$DVRC"
  want "jobmap/JM20: and the job is named" "^# MAP partial-but-nothing-runs: ci.yml j3 "
  TRSRC=$LANE trmut jmpartial -e '/# JMPARTIAL$/s/.*/  nop=0   # JMPARTIAL/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM20 mutant: with the partial check off the empty partial row reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrow ci.yml j1 partial 'forge-api: x'; jmrow ci.yml j2 ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM20: a partial row on a job with a derived step is clean" 0 "$DVRC"
  jmbase; jmrows12; printf '  j5:\n    steps:\n      - run: %s\n' "'if sh conformance/alpha.sh; then echo ok; fi'" >> "$d/.github/workflows/ci.yml"
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --twin' 0 '' 'fixture twin'; jmrow ci.yml j5 partial 'forge-api: x'; jmgo
  sfx "jobmap/JM20: a partial row on a job a twin row accounts is clean" 0 "$DVRC"
  TRSRC=$LANE trmut jmtwn -e '/# JMTWN$/s/.*/    if ($4=="derived") DER[$1,JI[n]]=1; else CX[$1,JI[n]]=1   # JMTWN/'
  [ -z "$TRM" ] || { jmbase; jmrows12; printf '  j5:\n    steps:\n      - run: %s\n' "'if sh conformance/alpha.sh; then echo ok; fi'" >> "$d/.github/workflows/ci.yml"
    tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --twin' 0 '' 'fixture twin'; jmrow ci.yml j5 partial 'forge-api: x'; jmgo "$TRM"
    sfx "jobmap/JM20 mutant: with a twin mention read as CI-only the twin-accounted partial row reds (the cell is RED)" 1 "$DVRC"; }
  jmbase; jmrows12; printf '  jj:\n    needs: [jj-1]\n    steps:\n      - run: echo join\n  jj-1:\n    steps:\n      - run: sh conformance/beta.sh --leg\n' >> "$d/.github/workflows/ci.yml"
  jmrow ci.yml jj partial 'aggregator: the join of its leg'; jmrow ci.yml jj-1 job -; jmgo
  sfx "jobmap/JM20: a partial join whose need is one of its legs (<id>-<n>) is clean" 0 "$DVRC"
  TRSRC=$LANE trmut jmleg -e '/# JMLEG$/s/.*/  if ($2=="@needs") next   # JMLEG/'
  [ -z "$TRM" ] || { jmbase; jmrows12; printf '  jj:\n    needs: [jj-1]\n    steps:\n      - run: echo join\n  jj-1:\n    steps:\n      - run: sh conformance/beta.sh --leg\n' >> "$d/.github/workflows/ci.yml"
    jmrow ci.yml jj partial 'aggregator: the join of its leg'; jmrow ci.yml jj-1 job -; jmgo "$TRM"
    sfx "jobmap/JM20 mutant: with the legs not read the partial join reds (the cell is RED)" 1 "$DVRC"; }
  TRSRC=$_jm_sa trmut jmarmset -e '/# JMARMSET$/s/.*/    nop=0   # JMARMSET/'
  [ -z "$TRM" ] || { jmbase; jmrows12; printf '  jm:\n    strategy:\n      matrix:\n        shard: [1, 2]\n    steps:\n      - run: echo hi\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; jmgo "$TRM"
    sfx "jobmap/JM20 mutant: with the lane arm not recorded the partial matrix job reds (the cell is RED)" 1 "$DVRC"; }
  # JM21: the row text and the ids. A reason with a vertical bar, a job row with a reason, a job id outside the --job charset.
  jmbase; jmrows12; jmplain j3; jmrow ci.yml j3 ci-only 'forge-api: a|b'; jmgo
  sfx "jobmap/JM21: a reason with a vertical bar reds" 1 "$DVRC"
  want "jobmap/JM21: and the row is named" "the reason holds a control byte, a dollar sign, a backtick or a vertical bar"
  TRSRC=$LANE trmut jmchars -e '/# JMCHARS$/s/.*/  nop=0   # JMCHARS/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM21 mutant: with the charset check off the barred reason reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrow ci.yml j1 job 'forge-api: x'; jmrow ci.yml j2 ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM21: a job row whose reason is not - reds" 1 "$DVRC"
  want "jobmap/JM21: and the row is named" "a job row carries - as its reason, not forge-api: x"
  TRSRC=$LANE trmut jmjobreason -e '/# JMJOBREASON$/s/.*/  nop=0   # JMJOBREASON/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM21 mutant: with the job-reason check off the row reads clean (the cell is RED)" 0 "$DVRC"; }
  jmbase; jmrows12; jmplain Jx; jmrow ci.yml Jx ci-only 'forge-api: x'; jmgo
  sfx "jobmap/JM21: a job id outside [a-z0-9-]+ reds (--job cannot name it)" 1 "$DVRC"
  want "jobmap/JM21: and the id is named" "^# MAP ID CHARSET: job Jx in ci.yml "
  TRSRC=$LANE trmut jmidcs -e '/# JMIDCS$/s/.*/  nop=0   # JMIDCS/'
  [ -z "$TRM" ] || { jmgo "$TRM"; sfx "jobmap/JM21 mutant: with the id charset check off the id reads clean (the cell is RED)" 0 "$DVRC"; }
  # JM22: a map or a doc that is a symlink is never read as one.
  jmbase; jmrows12; jmdoc; mv "$d/conformance/ci-local-map.tsv" "$d/conformance/ci-local-map.real"; ln -s ci-local-map.real "$d/conformance/ci-local-map.tsv"; jmrun "$d" "$LANE"
  sfx "jobmap/JM22: a symlinked map reds" 1 "$DVRC"
  want "jobmap/JM22: and it is named" "^# MAP UNREADABLE: conformance/ci-local-map.tsv is a symlink or not a regular file"
  jmbase; jmrows12; jmdoc; mv "$d/docs/operations/dev-inner-loop.md" "$d/docs/operations/dev-inner-loop.real"; ln -s dev-inner-loop.real "$d/docs/operations/dev-inner-loop.md"; jmrun "$d" "$LANE"
  sfx "jobmap/JM22: a symlinked doc reds" 1 "$DVRC"
  want "jobmap/JM22: and it is named" "^# MAP UNREADABLE: docs/operations/dev-inner-loop.md is a symlink or not a regular file"
  TRSRC=$LANE trmut jmsym -e '/# JMSYM$/s/.*/    :   # JMSYM/'
  [ -z "$TRM" ] || { jmrun "$d" "$TRM"; sfx "jobmap/JM22 mutant: with the symlink check off the symlinked doc reads clean (the cell is RED)" 0 "$DVRC"; }
  LANE=$_jm_l0
}

# ---- SWAS-1450 T4 (group g7): the --job leg. jbfx — a PR-triggered ci.yml (j1: two derived steps and a uses: step; jm: a matrix job; jj: a join over jj-1, jj-2 and jx; jp: a derived step and a gated one an exclude row accounts; cfx: an id written with a trailing comment; jn: no
# conformance step; ju: a gated step no row accounts; jt: a twin-accounted step; js: a --selftest line), the fixture checks alpha and beta (exit 0) and the two rows, committed. jbargv — the executed-argv log of the last --verbose run, one `sh …` entry each, `|`-joined.
jbfx() {
  mkci <<'YAML'
on: pull_request
jobs:
  j1:
    steps:
      - uses: actions/checkout@v1
      - run: sh conformance/alpha.sh --one
      - run: sh conformance/beta.sh --two
  jm:
    strategy:
      matrix:
        shard: [1, 2]
    steps:
      - run: sh conformance/alpha.sh --shard ${{ matrix.shard }}
  jj:
    needs: [jj-1, jj-2, jx]
    steps:
      - run: echo join
  jj-1:
    steps:
      - run: sh conformance/alpha.sh --leg1
  jj-2:
    steps:
      - run: sh conformance/beta.sh --leg2
  jx:
    steps:
      - run: echo x
  jp:
    steps:
      - run: sh conformance/alpha.sh --pone
      - if: always()
        run: sh conformance/beta.sh --gated
  cfx:            # a note
    steps:
      - run: sh conformance/alpha.sh --cfx
  jn:
    steps:
      - run: echo hi
  ju:
    steps:
      - if: always()
        run: sh conformance/alpha.sh --unacc
  jt:
    steps:
      - run: 'if sh conformance/alpha.sh; then echo ok; fi'
  js:
    steps:
      - run: sh conformance/beta.sh --selftest
YAML
  tw beta exclude 'sh conformance/beta.sh --gated' '' '' '' 'needs a forge token'
  tw alpha twin 'if sh conformance/alpha.sh' 'alpha.sh --twin' 0 '' 'fixture twin'
  commit_fx
}
jbargv() { printf '%s\n' "$DVOUT" | sed -n 's/^#   \(sh .*\)$/\1/p' | tr '\n' '|' | sed 's/|$//'; }
# JB1-JB17: --job, one behaviour per cell. A mutant either runs on the copy of the lane that cell reads (rnl) and must change what the cell asserts.
selftest_job_mode() {
  _jbx='sh conformance/alpha.sh --one|sh conformance/beta.sh --two'
  jbfx; rn "$d" --job j1 --verbose
  sfx "jobmode/JB1: a plain job exits 0" 0 "$DVRC"
  sfx "jobmode/JB1: exactly its two derived argv ran, in file order, and nothing else" "$_jbx" "$(jbargv)"
  sfx "jobmode/JB1: the verdict is PASS and states its ceiling (the one step that names no conformance script), on the last line" "PARITY-JOB j1: PASS (1 step(s) name no conformance script: not run here)" "$(lastline)"
  trmut jobvceil -e '/# JOBVCEIL$/s/.*/    _jv_q=""   # JOBVCEIL/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    sfx "jobmode/JB1 mutant: with the ceiling clause gone the PASS line claims more than it ran (the cell is RED)" "PARITY-JOB j1: PASS" "$(lastline)"; }
  want "jobmode/JB1: the header names the job and its workflow" "^# job: j1 (ci.yml)$"
  want "jobmode/JB1: the footer counts the one step that names no conformance script (R4)" "^# not a conformance step (not run, not graded here): 1$"
  trmut jobfilter -e '/# JOBFILTER$/s/.*/    :   # JOBFILTER/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1 --verbose
    sfx "jobmode/JB1 mutant: with the job filter off every job's argv runs (the cell is RED)" differs "$([ "$(jbargv)" = "$_jbx" ] && echo same || echo differs)"; }
  mkchk green-on-clone 'exit 0'
  trmut jbarm -e "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=green-on-clone'   # SHARDARMS/"
  sfx "jobmode/JB2: the fixture lane copy (jm -> the green-on-clone arm) was made" yes "$([ -n "$TRM" ] && echo yes || echo no)"
  _jbl=$TRM
  rnl "$_jbl" "$d" --job jm --verbose
  sfx "jobmode/JB2: a matrix job runs its unsharded arm once, with no --shard operand" "sh conformance/green-on-clone.sh" "$(jbargv)"
  sfx "jobmode/JB2: and reads PASS" "PARITY-JOB jm: PASS" "$(lastline)"
  rn "$d" --job jm
  want "jobmode/JB2: a matrix job no arm names is CI-ONLY, never run" "^CI-ONLY: jm — a matrix shard with no unsharded arm in SHARD_ARMS$"
  sfx "jobmode/JB2: and reads PARTIAL (rc 1)" 1 "$DVRC"
  trmut jbman -e "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=manual:verify.sh+--require'   # SHARDARMS/"
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jm
    want "jobmode/JB2: a manual arm names the command to run by hand, and who may" "^CI-ONLY: jm — a matrix shard with no lane arm; run the whole check by hand, with no --shard operand: sh conformance/verify.sh --require (a person, or CI; refused for agents in a dev clone)$"; }
  trmut jbself -e "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=selftests'   # SHARDARMS/"
  _jbs=$TRM
  [ -z "$_jbs" ] || { rnl "$_jbs" "$d" --job jm
    want "jobmode/JB2: the selftests arm is the touched-selftest arm: nothing touched, nothing ran, and the untouched selftests are named CI-only" "^PARITY-JOB jm: PARTIAL (0 run green; 1 CI-only: the untouched selftests and both hermetic faces are CI-only; only the touched selftests ran)$"; }
  [ -z "$_jbs" ] || { TRSRC=$_jbs trmut jobselfci -e '/# JOBSELFCI$/s/.*/      selftests) local_defer_scan; selftest_arm ;;   # JOBSELFCI/'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jm
      want "jobmode/JB2 mutant: with the selftests arm's CI-only item gone the arm reads as if it ran everything (the cell is RED)" "^PARITY-JOB jm: UNVERIFIED (nothing ran: no step of the job is derived)$"; }; }
  # JB2 (H1): a shard job's map label still applies, so a partial row reads PARTIAL even when its arm is green.
  jbfx; mkchk green-on-clone 'exit 0'; jmrow ci.yml jm partial 'cross-job-artifact: matrix shard'; rnl "$_jbl" "$d" --job jm
  sfx "jobmode/JB2: a matrix job whose map row is partial reads PARTIAL (rc 1) even when its arm is green" "PARITY-JOB jm: PARTIAL (1 run green; 1 CI-only: cross-job-artifact: matrix shard)|1" "$(lastline)|$DVRC"
  TRSRC=$_jbl trmut jobshlab -e '/# JOBSHLAB$/s/.*/  :   # JOBSHLAB/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jm
    sfx "jobmode/JB2 mutant: with the label check gone before the shard branch the green arm reads PASS (the cell is RED)" "PARITY-JOB jm: PASS" "$(lastline)"; }
  jbfx; jmrow ci.yml jj partial 'aggregator: the join of its two legs'
  rn "$d" --job jj --verbose
  sfx "jobmode/JB3: a join runs each of its legs" "sh conformance/alpha.sh --leg1|sh conformance/beta.sh --leg2" "$(jbargv)"
  want "jobmode/JB3: the join itself is CI-ONLY with its map reason" "^CI-ONLY: jj — aggregator: the join of its two legs$"
  want "jobmode/JB3: a need that is not a leg is named CI-ONLY" "^CI-ONLY: jx — a need of the join jj that is not one of its legs"
  want "jobmode/JB3: the verdict counts both" "^PARITY-JOB jj: PARTIAL (2 run green; 2 CI-only: "
  sfx "jobmode/JB3: and exits 1" 1 "$DVRC"
  trmut jobjoin -e '/# JOBJOIN$/s/.*/  :   # JOBJOIN/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jj --verbose
    sfx "jobmode/JB3 mutant: with the leg expansion off no leg runs (the cell is RED)" "" "$(jbargv)"; }
  jbfx; rn "$d" --job jp --verbose
  sfx "jobmode/JB4: the derived step ran and the gated one did not" "sh conformance/alpha.sh --pone" "$(jbargv)"
  want "jobmode/JB4: the gated step is named CI-ONLY with its row's reason" "^CI-ONLY: beta (line [0-9]*) — needs a forge token$"
  want "jobmode/JB4: the verdict is PARTIAL, never PASS" "^PARITY-JOB jp: PARTIAL (1 run green; 1 CI-only: needs a forge token)$"
  sfx "jobmode/JB4: and exits 1" 1 "$DVRC"
  rn "$d" --job jp --best-effort
  sfx "jobmode/JB4: --best-effort moves the rc to 0" 0 "$DVRC"
  sfx "jobmode/JB4: and changes no word" "PARITY-JOB jp: PARTIAL (1 run green; 1 CI-only: needs a forge token)" "$(lastline)"
  trmut jobcionly -e '/# JOBCIONLY$/s/.*/jb_ci() { :; }   # JOBCIONLY/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jp
    sfx "jobmode/JB4 mutant: with the CI-only print and its counter gone the gated job reads PASS (the cell is RED)" "PARITY-JOB jp: PASS" "$(lastline)"; }
  trmut jobvbest -e '/# JOBVBEST$/s/.*/  :   # JOBVBEST/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jp --best-effort
    sfx "jobmode/JB4 mutant: with --best-effort ignored the rc stays 1 (the cell is RED)" 1 "$DVRC"; }
  jbfx; rn "$d" --job nosuch
  sfx "jobmode/JB5: an id naming no job is rc 2" 2 "$DVRC"
  want "jobmode/JB5: the reason is named" "^prepush --job: no such job: nosuch; the jobs are:$"
  want "jobmode/JB5: the live jobs are listed when there is no map" "^ci.yml j1 -$"
  rn "$d" --job
  sfx "jobmode/JB5: a bare --job is rc 2" 2 "$DVRC"
  want "jobmode/JB5: and asks for an id" "^prepush --job: no job id given; the jobs are:$"
  jmrow ci.yml j1 job -; rn "$d" --job nosuch
  want "jobmode/JB5: with a map the list is its rows, workflow, job and label" "^ci.yml j1 job$"
  trmut jobunk -e '/# JOBUNK$/s/.*/  return 0   # JOBUNK/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job nosuch
    sfx "jobmode/JB5 mutant: with the unknown-id stop gone the run falls through and is not rc 2 (the cell is RED)" differs "$([ "$DVRC" -eq 2 ] && echo same || echo differs)"; }
  rn "$d" --job j1 --warranted
  sfx "jobmode/JB6: --job beside --warranted is rc 2" 2 "$DVRC"
  want "jobmode/JB6: and says so" "^prepush-lane: --job takes no mode, no heavy arm, no --warranted and no --plan"
  rn "$d" --slow --job j1
  sfx "jobmode/JB6: a heavy arm before --job is rc 2 too (either order)" 2 "$DVRC"
  rn "$d" --job j1 --plan
  sfx "jobmode/JB6: and --plan" 2 "$DVRC"
  trmut jobexcl -e '/# JOBEXCL$/s/.*/  :   # JOBEXCL/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1 --warranted
    sfx "jobmode/JB6 mutant: with the exclusivity check gone --job beside --warranted runs (the cell is RED)" 0 "$DVRC"; }
  rn "$d" --job 'j1;id'
  sfx "jobmode/JB7: an id outside the charset is rc 2" 2 "$DVRC"
  wantnot "jobmode/JB7: and nothing ran" "^PARITY-"
  want "jobmode/JB7: and the charset is named" "^prepush-lane: --job takes one job id in \[a-z0-9-\]+"
  jbfx; mkchk alpha 'echo boom; exit 1'; rn "$d" --job j1
  sfx "jobmode/JB8: a derived step that exits 1 makes the job RED (rc 1)" 1 "$DVRC"
  want "jobmode/JB8: the failing row is printed" "^  FAIL  core-live "
  want "jobmode/JB8: and its output with it" "boom"
  sfx "jobmode/JB8: the verdict is RED, on the last line" "PARITY-JOB j1: RED (1 failing unit(s))" "$(lastline)"
  jbfx; rn "$d" --job cfx --verbose
  sfx "jobmode/JB9: an id written with a trailing comment on its key line runs" "sh conformance/alpha.sh --cfx" "$(jbargv)"
  sfx "jobmode/JB9: and reads PASS" "PARITY-JOB cfx: PASS" "$(lastline)"
  rn "$d" --job jn
  sfx "jobmode/JB10: a job that ran nothing is UNVERIFIED, never PASS (rc 1)" "PARITY-JOB jn: UNVERIFIED (nothing ran: no step of the job is derived)|1" "$(lastline)|$DVRC"
  printf 'name: o\non: pull_request\njobs:\n  o1:\n    steps:\n      - run: echo hi\n' > "$d/.github/workflows/other.yml"; jmrow other.yml o1 ci-only 'forge-api: x'
  rn "$d" --job o1
  want "jobmode/JB11: a job of another workflow is CI-ONLY with its map reason" "^CI-ONLY: o1 — forge-api: x$"
  want "jobmode/JB11: and reads PARTIAL" "^PARITY-JOB o1: PARTIAL (0 run green; 1 CI-only: forge-api: x)$"
  mkci <<'YAML'
on: pull_request
jobs:
  cf-h:
    steps:
      - run: sh conformance/alpha.sh --slow1
YAML
  mkchk alpha 'sleep 5'; tw alpha heavy '' '' '' 1 'fixture: a one-second budget'; commit_fx
  rn "$d" --job cf-h
  sfx "jobmode/JB12: a heavy line runs under its row's budget: over it the job is RED" "PARITY-JOB cf-h: RED (1 failing unit(s))" "$(lastline)"
  want "jobmode/JB12: and the row names the remedy" "exceeded ceiling — add a heavy row with the measured budget or raise the ceiling"
  trmut jobbud -e '/# JOBBUD$/s/.*/  _jb_bg=   # JOBBUD/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job cf-h
    sfx "jobmode/JB12 mutant: with the budget lookup gone the line runs under the 3600 s default and passes (the cell is RED)" "PARITY-JOB cf-h: PASS" "$(lastline)"; }
  jbfx; rn "$d" --job j1
  DVOUT=$( cd "$d" && sh "$LANE" --log-report 2>&1 ) || :
  want "jobmode/JB13: the run log reads the --job run as mode job" "^# wall_s by mode job: n=[0-9]*"
  want "jobmode/JB13: with no malformed line" "; 0 malformed line(s) skipped"
  trmut jobgram -e '/# JOBGRAM$/s/|plan|job)/|plan)/'
  [ -z "$TRM" ] || { DVOUT=$( cd "$d" && sh "$TRM" --log-report 2>&1 ) || :
    wantnot "jobmode/JB13 mutant: with job out of the mode enum the start record is malformed and no mode-job group is read (the cell is RED)" "^# wall_s by mode job:"; }
  trmut jobmode -e '/# JOBMODE$/d'
  [ -z "$TRM" ] || { rm -rf "$HOME/.cache/sparkwright"; jbfx; rnl "$TRM" "$d" --job j1
    DVOUT=$( cd "$d" && sh "$LANE" --log-report 2>&1 ) || :
    wantnot "jobmode/JB13 mutant: with the mode word gone the run is logged as default (the cell is RED)" "^# wall_s by mode job:"; }
  jbfx; rn "$d" --job js --verbose
  sfx "jobmode/JB14: a --selftest line of the job runs, touched or not" "sh conformance/beta.sh --selftest" "$(jbargv)"
  rn "$d" --job ju
  want "jobmode/JB15: a gated step no row accounts is CI-ONLY with the grammar's reason" "^CI-ONLY: alpha (line [0-9]*) — step key if:$"
  rn "$d" --job jt --verbose
  sfx "jobmode/JB16: a twin row that accounts a step of the job runs, with the row's own argv" "sh conformance/alpha.sh --twin" "$(jbargv)"
  want "jobmode/JB16: and its reason is printed" "twin reason: fixture twin"
  sfx "jobmode/JB16: and reads PASS" "PARITY-JOB jt: PASS" "$(lastline)"
  trmut jobtwin -e '/# JOBTWIN$/s/.*/    :   # JOBTWIN/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jt --verbose
    sfx "jobmode/JB16 mutant: with the twin match off the twin row never runs (the cell is RED)" "" "$(jbargv)"; }
  jbfx; printf '  jaa:\n    steps:\n      - run: sh conformance/agent-autonomy.sh --x\n' >> "$d/.github/workflows/ci.yml"
  mkchk agent-autonomy 'exit 0'; tw agent-autonomy heavy '' '' '' 600 'fixture: the heavy row'; commit_fx
  trmut jbaa -e "/# SHARDARMS\$/s/.*/SHARD_ARMS='jm=agent-autonomy'   # SHARDARMS/"
  [ -z "$TRM" ] || { _jbl=$TRM; rnl "$_jbl" "$d" --job jm --verbose
    sfx "jobmode/JB17: the agent-autonomy arm runs the derived heavy invocation" "sh conformance/agent-autonomy.sh --x" "$(jbargv)"
    jbfx; rnl "$_jbl" "$d" --job jm
    want "jobmode/JB17: with none derived the arm names that, never a silent pass" "^CI-ONLY: jm — no derived agent-autonomy invocation"; }
  # JB18: the map row is held to the tree. On a kit tree (golden-path.yml present) a missing map, no row for the job or a label outside the three is UNVERIFIED; off a kit tree nothing changes; a symlinked map is never read.
  _jbgp='name: gp\non: workflow_dispatch\njobs:\n  g:\n    steps:\n      - run: echo hi\n'
  jbfx; printf '%b' "$_jbgp" > "$d/.github/workflows/golden-path.yml"; rn "$d" --job j1
  want "jobmode/JB18: on a kit tree a missing map is UNVERIFIED, never a silent no-label" "^PARITY-JOB j1: UNVERIFIED (the job map conformance/ci-local-map.tsv is missing or unreadable on a kit tree)$"
  trmut jobmapgone -e '/# JOBMAPGONE$/s/.*/  :   # JOBMAPGONE/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    wantnot "jobmode/JB18 mutant: with the missing-map check gone the message is not the missing-map one (the cell is RED)" "is missing or unreadable on a kit tree"; }
  trmut jobmapchk -e '/# JOBMAPCHK$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    wantnot "jobmode/JB18 mutant: with the map check never called the kit tree with no map is not UNVERIFIED on it (the cell is RED)" "^PARITY-JOB j1: UNVERIFIED (the job map"; }
  jmrow ci.yml j2 ci-only 'forge-api: x'; rn "$d" --job j1
  want "jobmode/JB18: on a kit tree a map with no row for the job is UNVERIFIED" "^PARITY-JOB j1: UNVERIFIED (the job map has no usable row for j1 "
  trmut jobmaplab -e '/# JOBMAPLAB$/s/.*/  :   # JOBMAPLAB/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    want "jobmode/JB18 mutant: with the row check gone the job reads PASS with no label (the cell is RED)" "^PARITY-JOB j1: PASS"; }
  jbfx; printf '%b' "$_jbgp" > "$d/.github/workflows/golden-path.yml"; jmrow ci.yml j1 maybe 'x'; rn "$d" --job j1
  want "jobmode/JB18: a label outside job, partial and ci-only is UNVERIFIED too" "^PARITY-JOB j1: UNVERIFIED (the job map has no usable row for j1 "
  jbfx; printf '%b' "$_jbgp" > "$d/.github/workflows/golden-path.yml"; jmrow ci.yml j1 job -; rn "$d" --job j1
  want "jobmode/JB18: with a row for the job a kit tree runs it (PASS)" "^PARITY-JOB j1: PASS"
  jbfx; trmut jobkit -e '/# JOBKIT$/s/.*/  :   # JOBKIT/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    want "jobmode/JB18 mutant: with the kit-tree test gone a tree with no map is UNVERIFIED (the cell is RED)" "^PARITY-JOB j1: UNVERIFIED (the job map conformance/ci-local-map.tsv is missing"; }
  jbfx; jmrow ci.yml j1 job -; mv "$d/conformance/ci-local-map.tsv" "$d/conformance/ci-local-map.real"; ln -s ci-local-map.real "$d/conformance/ci-local-map.tsv"; rn "$d" --job j1
  want "jobmode/JB18: a symlinked map is UNVERIFIED, never read" "^PARITY-JOB j1: UNVERIFIED (the job map conformance/ci-local-map.tsv is a symlink or not a regular file)$"
  trmut jobmapsym -e '/# JOBMAPSYM$/s/.*/  :   # JOBMAPSYM/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    want "jobmode/JB18 mutant: with the symlink check gone the linked map is read and the job reads PASS (the cell is RED)" "^PARITY-JOB j1: PASS"; }
  # JB19 (M3): core-live and selftest lines take the heavy-arm lock first. A lane copy that cannot take it must run neither.
  jbfx; trmut jbhl -e '/^HL_BUDGET=5400;/s|.*|HL_BUDGET=5400; HL_POLL=15; HL_NOTE_S=300; HL_PERL=/nonexistent; HL_FLOCKS=""|'
  _jbh=$TRM
  [ -z "$_jbh" ] || { rnl "$_jbh" "$d" --job j1 --verbose
    sfx "jobmode/JB19: with the heavy-arm lock refused no derived core-live line runs" "" "$(jbargv)"
    want "jobmode/JB19: and the verdict says why" "^PARITY-JOB j1: UNVERIFIED (heavy-arm lock: neither flock(1) nor /nonexistent is available)$"
    TRSRC=$_jbh trmut jobneed -e '/# JOBLIVE$/s/.*/  else exec_check core-live "$2" "$3" 0 "$CEIL"; fi   # JOBLIVE/'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1 --verbose
      sfx "jobmode/JB19 mutant: with the lock call gone from the core-live line the lines run unlocked (the cell is RED)" "$_jbx" "$(jbargv)"; }
    rnl "$_jbh" "$d" --job js --verbose
    sfx "jobmode/JB19: a --selftest line takes the lock too" "" "$(jbargv)"
    TRSRC=$_jbh trmut jobneeds -e '/# JOBSELFC$/s/.*/  elif [ "$1" = selftest ]; then exec_check core-live "$2" "$3" 0 "$SELFCEIL"   # JOBSELFC/'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job js --verbose
      sfx "jobmode/JB19 mutant: with the lock call gone from the selftest line it runs unlocked (the cell is RED)" "sh conformance/beta.sh --selftest" "$(jbargv)"; }; }
  # JB20 (M1): a twin that reads NOT ENFORCED and a touched selftest that reads NOT ENFORCED are CI-only items, never a PASS. The lane copies stand in for the hosted-tracker tree and the deferred selftest.
  jbfx; trmut jbtn -e '/^twin_na() {$/s/.*/twin_na() { TWIN_BE=jira; return 0; }; twin_na_unused() {/'
  _jbt=$TRM
  [ -z "$_jbt" ] || { rnl "$_jbt" "$d" --job jt --verbose
    want "jobmode/JB20: a twin that reads NOT ENFORCED is named CI-ONLY" "^CI-ONLY: twin — 1 board-bound twin(s) NOT ENFORCED locally — CI binds them$"
    sfx "jobmode/JB20: and the verdict is PARTIAL, with no green run counted for it" "PARITY-JOB jt: PARTIAL (0 run green; 1 CI-only: 1 board-bound twin(s) NOT ENFORCED locally — CI binds them)|1" "$(lastline)|$DVRC"
    TRSRC=$_jbt trmut jobvtn -e '/# JOBVTN$/d'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jt
      sfx "jobmode/JB20 mutant: with the twin count not read the NOT ENFORCED twin reads PASS (the cell is RED)" "PARITY-JOB jt: PASS" "$(lastline)"; }; }
  jbfx; trmut jbsne -e '/^SELF_NE=0; SELF_NE_LIST=""$/s|.*|SELF_NE=1; SELF_NE_LIST="conformance/verify.sh"|'
  _jbn=$TRM
  [ -z "$_jbn" ] || { rnl "$_jbn" "$d" --job j1
    sfx "jobmode/JB20: a touched selftest that reads NOT ENFORCED makes the job PARTIAL" "PARITY-JOB j1: PARTIAL (2 run green; 1 CI-only: 1 touched selftest(s) NOT ENFORCED locally — CI binds them: conformance/verify.sh)" "$(lastline)"
    TRSRC=$_jbn trmut jobvsne -e '/# JOBVSNE$/d'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
      want "jobmode/JB20 mutant: with the selftest count not read the job reads PASS (the cell is RED)" "^PARITY-JOB j1: PASS"; }; }
  # JB21 (L1): a heavy-bucket line with no heavy row has no measured budget; it is named CI-ONLY and not run.
  mkci <<'YAML'
on: pull_request
jobs:
  cf-n:
    steps:
      - run: sh conformance/alpha.sh --slow2
YAML
  mkchk alpha 'exit 0'; commit_fx; rn "$d" --job cf-n --verbose
  want "jobmode/JB21: a heavy line with no heavy row is named CI-ONLY" "^CI-ONLY: alpha — a heavy invocation with no heavy row and no measured budget: --slow names it and never runs it$"
  sfx "jobmode/JB21: and it is not run" "" "$(jbargv)"
  sfx "jobmode/JB21: so the job reads PARTIAL" "PARITY-JOB cf-n: PARTIAL (0 run green; 1 CI-only: a heavy invocation with no heavy row and no measured budget: --slow names it and never runs it)" "$(lastline)"
  trmut jobnobud -e '/# JOBNOBUD$/s/.*/    else jb_heavy "$2" "$3" "$HCEIL"; fi   # JOBNOBUD/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job cf-n --verbose
    sfx "jobmode/JB21 mutant: with the no-budget branch gone the unbudgeted heavy line runs (the cell is RED)" "sh conformance/alpha.sh --slow2" "$(jbargv)"; }
  trmut jobhasbud -e '/# JOBHASBUD$/s/.*/jb_hasbud() { return 0; }   # JOBHASBUD/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job cf-n --verbose
    sfx "jobmode/JB21 mutant: with every heavy line read as budgeted the unbudgeted line runs (the cell is RED)" "sh conformance/alpha.sh --slow2" "$(jbargv)"; }
  # JB22 (L5): an UNVERIFIED reason and a crashed unit are both named. The kit tree has no map, so the run is UNVERIFIED, and alpha crashes.
  jbfx; printf '%b' "$_jbgp" > "$d/.github/workflows/golden-path.yml"; mkchk alpha 'exit 139'; rn "$d" --job j1
  want "jobmode/JB22: the UNVERIFIED line names the reason and the crashed unit" "^PARITY-JOB j1: UNVERIFIED (the job map conformance/ci-local-map.tsv is missing or unreadable on a kit tree; plus 1 unit(s) crashed: "
  trmut jobvcrash -e '/# JOBVCRASH$/s/.*/    _jv_r=$UNV   # JOBVCRASH/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
    wantnot "jobmode/JB22 mutant: with the crash list dropped the UNVERIFIED line names no crashed unit (the cell is RED)" "unit(s) crashed"; }
  # JB23 (L6): an unreadable step count is UNVERIFIED, never an aborted run. The lane copy's counter prints nothing.
  jbfx; trmut jbkc -e '/^END { print n - hit }$/s/.*/END { }/'
  _jbk=$TRM
  [ -z "$_jbk" ] || { rnl "$_jbk" "$d" --job j1
    want "jobmode/JB23: a step count that prints nothing is UNVERIFIED with the reason" "^PARITY-JOB j1: UNVERIFIED (step count unreadable)$"
    TRSRC=$_jbk trmut jobfootnum -e '/# JOBFOOTNUM$/d'
    [ -z "$TRM" ] || { rnl "$TRM" "$d" --job j1
      wantnot "jobmode/JB23 mutant: with the count guard gone the unreadable count is not named (the cell is RED)" "step count unreadable"; }; }
  # JB24 (L7): two twin rows whose shape is on one line: only the first runs, as the census accounts it.
  jbfx; tw alpha twin 'sh conformance/alpha.sh' 'alpha.sh --twin2' 0 '' 'fixture twin 2'; commit_fx
  rn "$d" --job jt --verbose
  sfx "jobmode/JB24: of two twin rows that match one line only the first runs" "sh conformance/alpha.sh --twin" "$(jbargv)"
  trmut jobtwin1 -e '/# JOBTWIN$/s/; return 0 ;;/ ;;/'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jt --verbose
    sfx "jobmode/JB24 mutant: with the first-row stop gone both twin rows run (the cell is RED)" "sh conformance/alpha.sh --twin|sh conformance/alpha.sh --twin2" "$(jbargv)"; }
  # JB25 (L3): a need whose name is outside the id charset is named without its text and never recursed into.
  jbfx; printf '  jq:\n    needs: [jq-1, bad.name]\n    steps:\n      - run: echo q\n  jq-1:\n    steps:\n      - run: sh conformance/alpha.sh --q1\n' >> "$d/.github/workflows/ci.yml"; jmrow ci.yml jq partial 'aggregator: the join of its leg'
  rn "$d" --job jq
  want "jobmode/JB25: a need outside [A-Za-z0-9_-]+ is named by a fixed label, not by its text" "^CI-ONLY: (a need with an unreadable name) — a need of the join jq is outside "
  wantnot "jobmode/JB25: and its text is never printed" "bad\.name"
  trmut jobneedcs -e '/# JOBNEEDCS$/d'
  [ -z "$TRM" ] || { rnl "$TRM" "$d" --job jq
    want "jobmode/JB25 mutant: with the charset check gone the need's own text is printed (the cell is RED)" "^CI-ONLY: bad\.name — "; }
  # JB26-JB27: the crash re-run notes. A crashed unit that passed its one serial re-run is named on the PASS line; a re-run named on a RED line.
  _jbp=$WORK/lane-jb-crt.sh; crtc_pos "$LANE" "$_jbp"
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT'
  printf 'name: fx\non: pull_request\njobs:\n  j1:\n    steps:\n      - run: sh conformance/alpha.sh\n      - run: sh conformance/beta.sh\n' > "$d/.github/workflows/ci.yml"; commit_fx
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_jbp" "$d" --job j1
  want "jobmode/JB26: a crashed unit that passed its one serial re-run is named on the PASS line" "^PARITY-JOB j1: PASS (1 unit(s) crashed and passed on one serial re-run: alpha"
  TRSRC=$_jbp trmut jobvcrr -e '/# JOBVCRR$/d'
  [ -z "$TRM" ] || { _h=$(rlh); crtc_rst; rnlh "$_h" "$TRM" "$d" --job j1
    wantnot "jobmode/JB26 mutant: with the re-run clause gone the PASS line does not name the re-run (the cell is RED)" "one serial re-run"; }
  crtc_cl 'echo FIRSTRUN-OUT; exit 139' 'echo SECONDRUN-OUT; exit 1'
  printf 'name: fx\non: pull_request\njobs:\n  j1:\n    steps:\n      - run: sh conformance/alpha.sh\n      - run: sh conformance/beta.sh\n' > "$d/.github/workflows/ci.yml"; commit_fx
  _h=$(rlh); crtc_rst; rnlh "$_h" "$_jbp" "$d" --job j1
  want "jobmode/JB27: a crash re-run is named on the RED line" "^PARITY-JOB j1: RED (1 failing unit(s); 1 crash re-run(s): alpha ("
  TRSRC=$_jbp trmut jobvcrt -e '/# JOBVCRT$/s/.*/  elif :; then :; fi   # JOBVCRT/'
  [ -z "$TRM" ] || { _h=$(rlh); crtc_rst; rnlh "$_h" "$TRM" "$d" --job j1
    wantnot "jobmode/JB27 mutant: with the re-run clause gone the RED line does not name the re-run (the cell is RED)" "crash re-run(s)"; }
}

main "$@"
