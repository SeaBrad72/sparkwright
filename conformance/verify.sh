#!/bin/sh
# verify.sh — honest aggregate conformance runner. Classifies each check:
#   [control] — verifies a live/remote/structural WORKING control
#   [doc]     — verifies DOCUMENTATION / recorded evidence EXISTS (not that it was tested)
# Prints PASS/FAIL/UNVERIFIED/N-A per check + an honest summary footer. THREE non-FAIL outcomes, and
# they are NOT interchangeable: PASS = it ran and proved its claim · UNVERIFIED (rc 2) = it could not
# run, and is a FAIL under --require/CI · N-A = it declined to verify here and SAID SO (a --kitself row
# on an adopter tree, or a child that self-skipped on rc 0) — never blocking, never an OK. Exit policy:
#   non-zero if any [control] check FAILS, or (under --require / CI) any check is UNVERIFIED.
#   [doc] checks that are present-but-untested PASS — honestly labelled, not hidden.
# MISCONFIGURED splits rc 2: a row whose child answers with `usage: <that child's basename>` was
# INVOKED WRONG by this file's own registry — a wiring bug, not an environment one — so it FAILS
# ALWAYS, not only under --require (VERIFY-RC2-USAGE-OVERLOAD). ⚠️ SAFETY DIRECTION IS INVERTED HERE,
# and it is the first prose heuristic in this file that BLOCKS: everywhere else a false hit under-
# claims (a real proof renders N-A — visible, never green-while-dark), but a false hit HERE reds a
# legitimate row. The child-basename anchor is what carries that risk down: a bare `^usage:` key would
# also match a NESTED child's usage bubbling up through a wrapper (measured at ci-gates.sh:457). A
# check that prints its usage text in some other shape stays UNVERIFIED — the marker is a convention.
# A green run proves controls hold AND release/DR/resilience safety is DOCUMENTED — NOT
# that those procedures were tested. See conformance/README.md "What a green run means".
# SCOPE: this is a curated aggregate of the repo-runnable checks — NOT every conformance
# script. Checks needing project context or live creds (e.g. inception-done, tracker-contract,
# stack-selection — repo-admin creds it can't have in least-privilege CI; verified at the
# governance gate, see its header)
# run in their own CI steps / at the adopter's gate, not here. branch-protection.sh is now SPLIT at
# the credential seam (B4): its OFFLINE declaration-integrity leg (--declared-only — no gh, no
# network) IS registered below; its LIVE forge-comparison leg still needs repo-admin gh and runs
# operator-side, not here. "aggregate" means representative.
#   usage: sh conformance/verify.sh [--require] [--kit-selftests-on-change | --kit-selftests-by-manifest [--event <pull_request|push|schedule>] [--first-push]] [--kit-selftests] [--changed <listing-file>] [--summary-file <path>] [--timing-file <path>] [--output-file <path>] | --selftest [--from-output <path>]
#
# ADOPTER-KIT-SELFTESTS-ON-CHANGE — `--changed <listing>` (a newline-delimited changed-paths file) lets an
# ADOPTER's pull-request run, or its push to the default branch (the emitted pipeline builds the listing for
# both), skip the rows flagged `--kitselftest` (the kit's own selftests, whose subject
# cannot have changed) and render them N-A. A scheduled run never gets a listing, so it runs the full battery, unless the run
# passes --kit-selftests-on-change (an adopter's CI): then ONLY an absent --changed skips, and a given-but-unusable one runs everything.
# The skip fires ONLY when the listing is a readable, non-empty
# file AND `conformance/promotion-readiness.sh --class --changed <listing>` exits 0 and answers `ordinary` or
# `sensitive`. Everything else — no --changed, an empty/unreadable listing, a classifier failure or unknown
# answer, class `control-plane` — runs the FULL battery: every unknown costs time, never coverage. One notice
# line `kit selftests not re-run: …` precedes the Summary; `--summary-file <path>` also receives it. A run with no --changed and no
# --kit-selftests-on-change is byte-for-byte the old behaviour. Design: docs/architecture/2026-10-01-adopter-kit-selftests-on-change-design.md.
# A LITERAL FORCED-FULL FLOOR (below, _ks_floor_hit) sits in front of the classifier: any listed control-plane-shaped path
# (.claude/, conformance/, scripts/, hooks/, adapters/, profiles/, .github/, .kit/, a .gitattributes / .shellcheckrc basename,
# docs/roadmap-kit.md, case-folded, plus any CR byte) forces the full battery without consulting the classifier.
# TEST SEAMS (test affordances for a TRUSTED LOCAL shell, not a security boundary): VERIFY_SELFTEST_REGISTRY=<file>
# (sourced in place of the built-in registry) and VERIFY_CLASSIFIER=<script> (in place of the real classifier). The seams
# are REFUSED outright (error, exit 2) when CI or GITHUB_ACTIONS is set, and any run that uses one is tainted: a loud
# stderr banner and an UNVERIFIED exit 2 whatever the rows did. A sourced registry runs in-process, so this is not a sandbox.
set -eu
# SWAS-945 PR 2: under GITHUB_ACTIONS set to true and SW_ANNOTATE set to 1, this check's column-0 FAIL lines become annotations (problem matcher; scripts/fail-annotate.sh). No library, no change.
kit_annot_init() { return 0; }
_FA_LIB="$(dirname "$0")/../scripts/fail-annotate.sh"
# shellcheck source=scripts/fail-annotate.sh
if [ -f "$_FA_LIB" ]; then . "$_FA_LIB"; fi
kit_annot_init
_va_lib=0; _VA_ROWS=""; if [ -f "$_FA_LIB" ] && [ -r "$_FA_LIB" ]; then _va_lib=1; fi   # SWAS-945 E4: a regular readable library is one the source line loaded, so its init assigned _ka_on; the queue is reset (an inherited one is never read); after init, before any cd
# Refuse the test seams under CI BEFORE doing anything else (ADOPTER-KIT-SELFTESTS-ON-CHANGE fix round 1, S3).
if { [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; } && { [ -n "${VERIFY_SELFTEST_REGISTRY:-}" ] || [ -n "${VERIFY_CLASSIFIER:-}" ]; }; then
  echo "verify: REFUSED — VERIFY_SELFTEST_REGISTRY / VERIFY_CLASSIFIER are test seams and are not honoured when CI or GITHUB_ACTIONS is set" >&2
  exit 2
fi
# REVIEW R1: resolve THIS script's absolute path BEFORE the cd — `cd conformance && sh ./verify.sh`
# leaves $0 as a relative path that no longer resolves once we have moved up a directory.
_SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
# SWAS-607: the checksum a --from-output record carries as self= covers this file AND the kit-self rows file beside it when that exists,
# so a rows file edited after the record was written reads stale. With no rows file the value is the checksum of this file alone.
_self_sum() { cat "$_SELF" "$(dirname "$_SELF")/verify-kitself.rows" 2>/dev/null | cksum | tr ' ' '-'; }
_KS_ORIG_PWD=$(pwd)   # a relative --changed / --summary-file path means relative to the CALLER, not the repo root

# ── CI-DEDUP-VERIFY-SELFTEST-NESTED (SWAS-282) — grade the ENFORCED run's record instead of re-running it ───
# Two opt-in options, inert for a caller who never passes them (a run without them is today's run, byte for byte):
#   --output-file <path>            beside --require: run the aggregate once and ALSO write a provenance-stamped
#                                   record of it to <path> (header: head, verify.sh cksum, working-tree cksum,
#                                   require, changed · the run's combined output · trailer: rc, line count).
#   --selftest --from-output <path> grade that record in place of the nested aggregate run the selftest used to do.
# The path should sit OUTSIDE the working tree (CI: $RUNNER_TEMP): a record inside it is an untracked file the
# `dirty` checksum then sees. Design: docs/architecture/2026-10-16-ci-dedup-verify-selftest-nested-design.md.
# The functions below are PURE (their positional parameters and the named file only), so --selftest drives the
# shipped code on fixtures. SEMGREP: a one-line case-esac is rejected by the SAST parse step, so esac stays on its own line.

# _vs_from_mode <args...> -> `nested` | `file <path>` | `error`. The selection is an ARGUMENT, never the environment:
# the loop variables are assigned empty first, so an inherited variable of the same name is overwritten.
_vs_from_mode() {
  _vm_n=0; _vm_path=""; _vm_prev=""; _vm_a=""; _vm_first=${1:-}
  for _vm_a in "$@"; do
    if [ "$_vm_prev" = "--from-output" ]; then _vm_path=$_vm_a; fi
    if [ "$_vm_a" = "--from-output" ]; then _vm_n=$((_vm_n+1)); fi
    _vm_prev=$_vm_a
  done
  if [ "$_vm_n" = 0 ]; then echo nested; return 0; fi
  # (not one `if` line carrying the first-word test: the mass budget prices the selftest marker off such a line)
  if [ "$_vm_first" = "--selftest" ] && [ "$_vm_n" = 1 ] && [ -n "$_vm_path" ]; then printf 'file %s\n' "$_vm_path"; return 0; fi
  echo error   # a stray flag (no --selftest first), a doubled flag, or no value: never falls back to nested
}

# _vs_probe_line <rendered-output> -> the one line `renderer probe: agent-autonomy <PASS|N-A|FAIL|UNVERIFIED|MISCONFIGURED|absent>` (SWAS-376;
# `absent` also for two or more anchored rows; the lane reads everything but N-A and PASS as not run/unknown).
# The selftest's nested aggregate run (the renderer probe) grades RENDERING only, so its agent-autonomy row is paid for and never read; the
# hermetic lane reads this line instead, to say on green as well as red whether a face deferred the battery to `guard-battery` (N-A) or ran
# it (PASS). The match is the whole rendered row, anchored: a longer row name (`agent-autonomy-alias`) or a [doc] row never matches.
# Deferred or not, never why: a fallback's NOTE is discarded inside check() and does not reach the rendered output.
_vs_probe_line() {
  _pl_v=absent
  # exactly ONE anchored row, as the lane's one-line rule wants; two or more are not one battery, so `absent`
  _pl_n=$(printf '%s\n' "$1" | grep -Ec '^  \[control\] agent-autonomy +(PASS|N-A|FAIL|UNVERIFIED|MISCONFIGURED)$') || _pl_n=0
  if [ "$_pl_n" = 1 ]; then
    for _pl_t in PASS N-A FAIL UNVERIFIED MISCONFIGURED; do
      if printf '%s\n' "$1" | grep -Eq "^  \[control\] agent-autonomy +$_pl_t\$"; then _pl_v=$_pl_t; break; fi
    done
  fi
  printf 'renderer probe: agent-autonomy %s\n' "$_pl_v"
}

# _vs_record_field <header-or-trailer-line> <key> -> the value of ` key=value`
_vs_record_field() { printf '%s\n' "$1" | sed -n "s/.* $2=\\([^ ]*\\).*/\\1/p"; }

# _vs_record_check <path> <head> <self> <dirty> : 0 = the record is a complete, fresh, full enforced run;
# otherwise print the reason and return 1. Reads ONLY the file and its arguments (the caller supplies the live values).
_vs_record_check() {
  _rc_f=$1
  if [ ! -f "$_rc_f" ] || [ ! -r "$_rc_f" ]; then echo "not a readable file"; return 1; fi
  if [ ! -s "$_rc_f" ]; then echo "empty: the file has no bytes"; return 1; fi
  _rc_h=$(sed -n 1p "$_rc_f")
  case "$_rc_h" in
    "verify-output-file: v1 head="*" self="*" dirty="*" require="*" changed="*) ;;
    *) echo "foreign: not written by verify.sh --output-file"; return 1 ;;
  esac
  # SWAS-393 (S3): a fifth argument `shard` asks for a ROW-SHARD record (its header carries ` shard=i/N`); the default asks for a full
  # run, which a shard record is NOT (--selftest --from-output would otherwise grade a partial run as the whole aggregate).
  _rc_sh=$(_vs_record_field "$_rc_h" shard)
  if [ "${5:-full}" = shard ] && [ -z "$_rc_sh" ]; then echo "not a shard record (no shard= field)"; return 1; fi   # MG:shardmode
  if [ "${5:-full}" != shard ] && [ -n "$_rc_sh" ]; then echo "a shard record, not a full enforced run (grade it with --merge)"; return 1; fi   # MG:fullmode
  _rc_hd=$(_vs_record_field "$_rc_h" head)
  if [ -z "$_rc_hd" ] || [ "$_rc_hd" = none ] || [ "$2" = none ] || [ "$_rc_hd" != "$2" ]; then
    echo "stale: written at another commit"; return 1
  fi
  if [ "$(_vs_record_field "$_rc_h" self)" != "$3" ]; then echo "stale: written by another verify.sh"; return 1; fi
  if [ "$(_vs_record_field "$_rc_h" dirty)" != "$4" ]; then echo "stale: the working tree changed since the record"; return 1; fi
  if [ "$(_vs_record_field "$_rc_h" require)" != 1 ] || [ "$(_vs_record_field "$_rc_h" changed)" != 0 ]; then
    echo "not a full enforced run (require must be 1 and changed 0)"; return 1
  fi
  _rc_t=$(tail -n 1 "$_rc_f")
  case "$_rc_t" in
    "verify-output-end: v1 rc="*" lines="*) ;;
    *) echo "truncated: no end line"; return 1 ;;
  esac
  _rc_rc=$(_vs_record_field "$_rc_t" rc); _rc_ln=$(_vs_record_field "$_rc_t" lines)
  case "${_rc_rc}x${_rc_ln}" in
    x*|*x|*[!0-9x]*) echo "truncated: the end line carries no numeric rc and lines"; return 1 ;;
  esac
  if [ "$(( $(sed -n '$=' "$_rc_f") - 2 ))" != "$_rc_ln" ]; then echo "truncated or edited: lines= disagrees with the body"; return 1; fi
  _rc_body=$(sed '1d;$d' "$_rc_f")
  if printf '%s\n' "$_rc_body" | grep -q '^RESULT: FAIL (INCOMPLETE'; then echo "interrupted run: the body carries an INCOMPLETE verdict"; return 1; fi
  case "$(printf '%s\n' "$_rc_body" | tail -n 1)" in
    "RESULT: OK"*) _rc_v=ok ;;
    "RESULT: FAIL"*) _rc_v=fail ;;
    *) echo "no verdict: the body does not end in RESULT: OK or RESULT: FAIL (a crash, or a test-seam run)"; return 1 ;;
  esac
  if { [ "$_rc_rc" = 0 ] && [ "$_rc_v" = fail ]; } || { [ "$_rc_rc" != 0 ] && [ "$_rc_v" = ok ]; }; then
    echo "the exit status and the RESULT line disagree"; return 1
  fi
  return 0
}

# _vs_load_record <path> : the selftest's source switch for --from-output. Hands the LIVE head, this script's cksum and
# the working-tree cksum to the pure check; on success sets `out` (the body) and `_vs_src`; on ANY refusal prints
# `verify --selftest: FAIL (from-output: <reason> — <path>)` and returns 1. It never falls back to the nested run.
_vs_load_record() {
  _vl_p=$1
  if [ "${_vl_p#/}" = "$_vl_p" ]; then _vl_p="$_KS_ORIG_PWD/$_vl_p"; fi
  _vl_hd=$(git rev-parse HEAD 2>/dev/null) || _vl_hd=none
  if [ -z "$_vl_hd" ]; then _vl_hd=none; fi
  _vl_sf=$(_self_sum)
  _vl_dt=$(git status --porcelain --untracked-files=all 2>/dev/null | cksum | tr ' ' '-')
  # Copy the record ONCE into a private mktemp and check and read that copy only (review L3): the file that was
  # validated is then the file that is graded, whatever happens to <path> in between. A path that cannot be copied
  # is handed to the check as it is, which names the true reason (missing, unreadable, not a regular file).
  _vl_c=$(mktemp "${TMPDIR:-/tmp}/verify-rec-copy.XXXXXX" 2>/dev/null) || _vl_c=""
  _vl_u=$_vl_p
  if [ -f "$_vl_p" ] && [ -r "$_vl_p" ]; then
    if [ -z "$_vl_c" ] || ! cp "$_vl_p" "$_vl_c" 2>/dev/null; then
      if [ -n "$_vl_c" ]; then rm -f "$_vl_c"; fi
      echo "verify --selftest: FAIL (from-output: cannot take a private copy of the record — $_vl_p)"
      return 1
    fi
    _vl_u=$_vl_c
  fi
  if ! _vl_why=$(_vs_record_check "$_vl_u" "$_vl_hd" "$_vl_sf" "$_vl_dt"); then
    if [ -n "$_vl_c" ]; then rm -f "$_vl_c"; fi
    echo "verify --selftest: FAIL (from-output: $_vl_why — $_vl_p)"
    return 1
  fi
  out=$(sed '1d;$d' "$_vl_u")
  if [ -n "$_vl_c" ]; then rm -f "$_vl_c"; fi
  _vs_src="recorded run at $(printf '%s' "$_vl_hd" | cut -c1-8)"
  return 0
}

# _vs_ci_shape <workflow-file> : 0 when every job that records (--require --output-file P) also grades the SAME
# record in a --selftest --from-output P line, and no uncommented --selftest line lacks --from-output (a dropped flag
# silently re-nests the aggregate). The grading step must also be able to FAIL the job (review M1): no continue-on-error
# on it or its job, no step `if:` other than exactly the not-cancelled expression, and no shell tail (a pipe, a semicolon
# or an ampersand) after its command. SWAS-393: a job that runs `verify.sh --shard` writes a PARTIAL record, so it is not a recorder
# and is not graded here — but it must feed a job that runs `--merge`, which lists it in `needs:` (block list or inline), so a
# shard can never be the only verdict. Else print why and return 1. Comment lines never count.
# THE TWO EXCEPTIONS (SWAS-1050 E13 and E17, D-241127-8): jobs plant-proof and aa-undef-proof, whose first step carries id: scope,
# may grade with the pinned if: steps.scope.outputs.in_scope != 'false' when their single recorder of that path carries the same
# if: and the grade is the very next step. An exception and not a pattern: a third one needs its own owner ruling. Two recorders
# of the path are refused.
_vs_ci_shape() {
  if _sh_msg=$(LC_ALL=C awk '
    { l = $0; sub(/^[ \t]+/, "", l); ind = match($0, /[^ ]/) - 1 }
    $0 ~ /^  [A-Za-z0-9_-]+:/ { job = $1; sub(/:.*/, "", job); inst = 0; cur = 0 }
    substr(l, 1, 1) == "#" || l == "" { next }
    ind <= 4 && !(ind == 4 && l ~ /^needs:/) { innd = 0 }
    ind == 4 && l ~ /^needs:/ { innd = 1; v = l; sub(/^needs:[ \t]*/, "", v); sub(/[ \t]+#.*/, "", v); gsub(/[][,]/, " ", v); needs[job] = needs[job] " " v " "; next }
    innd && ind > 4 && l ~ /^- / { v = substr(l, 3); sub(/[ \t]+#.*/, "", v); needs[job] = needs[job] " " v " "; next }
    { isnew =(substr(l, 1, 2) == "- " && (!inst || ind <= sind)) }
    isnew { nst++; cur = nst; inst = 1; sind = ind; att = 1; l = substr(l, 3); sub(/^[ \t]+/, "", l) }
    !isnew && inst && ind <= sind { inst = 0; cur = 0 }
    !isnew && inst { att = (ind == sind + 2) }
    !inst && ind == 4 && l ~ /^continue-on-error:/ { v = l; sub(/^continue-on-error:[ \t]*/, "", v); if (v != "false") jobcoe[job] = 1 }
    isnew && ++jst[job] == 1 { first[job] = cur }   # E13: the step number of the job first step
    inst && att && l ~ /^id:/ { v = l; sub(/^id:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); sid[cur] = v }
    inst && att && l ~ /^if:/ { v = l; sub(/^if:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); hasif[cur] = 1; sif[cur] = v }
    inst && att && l ~ /^continue-on-error:/ { v = l; sub(/^continue-on-error:[ \t]*/, "", v); if (v != "false") scoe[cur] = 1 }
    index(l, "conformance/verify.sh") == 0 { next }
    {
      n = split(l, w, " "); rec = 0; sel = 0; op = ""; fo = ""; shd = 0; mrg = 0
      for (i = 1; i <= n; i++) {
        if (w[i] == "--require" || w[i] == "--merge") rec = 1
        if (w[i] == "--merge") mrg = 1
        if (w[i] == "--shard") shd = 1   # SWAS-393: a row-shard leg writes a PARTIAL record that only --merge grades; it is not graded here
        if (w[i] == "--selftest") sel = 1
        if (w[i] == "--output-file") op = w[i + 1]
        if (w[i] == "--from-output") fo = w[i + 1]
      }
      if (sel && fo == "") bare = bare " " job
      if (sel && fo != "") {
        k = job SUBSEP fo; grade[k] = 1; gstep[k] = gstep[k] " " cur
        tail = substr(l, index(l, "--from-output") + 13); sub(/^[ \t]+[^ \t]+/, "", tail); sub(/[ \t]#.*/, "", tail)
        if (tail ~ /[|;&]/) badtail[k] = 1
      }
      if (rec && op != "" && !shd) { rk = job SUBSEP op; recd[rk] = 1; nrec[rk]++; rstep[rk] = cur }   # E13: count the recorders per key and keep the last one step number
      if (shd) shardjob[job] = 1
      if (mrg) mergejob[job] = 1
    }
    END {
      pin = "steps.scope.outputs.in_scope != \047false\047"
      for (sj in shardjob) {   # SWAS-393: a shard job is a partial run, so it must feed a --merge job (never be a verdict on its own)
        ok = 0
        for (mj in mergejob) if (index(needs[mj], " " sj " ") > 0) ok = 1
        if (!ok) { print "job " sj " runs verify.sh --shard but no --merge job lists it in needs: (a shard is a partial run and may not be a verdict on its own)"; bad = 1 }
      }
      if (bare != "") { print "an uncommented verify.sh --selftest line in job" bare " has no --from-output (it would re-run the aggregate nested)"; bad = 1 }
      for (k in recd) if (!(k in grade)) { split(k, p, SUBSEP); print "job " p[1] " records " p[2] " with --output-file but never grades that record with --selftest --from-output"; bad = 1 }
      for (k in recd) if (k in grade) {
        split(k, p, SUBSEP)
        if (jobcoe[p[1]]) { print "job " p[1] " sets continue-on-error, so its grading step can never fail the job"; bad = 1 }
        if (badtail[k]) { print "job " p[1] ": the grading command is followed by a pipe, semicolon or ampersand that can mask its exit status"; bad = 1 }
        ns = split(gstep[k], sl, " ")
        for (i = 1; i <= ns; i++) {
          if (scoe[sl[i]]) { print "job " p[1] ": the grading step sets continue-on-error, so it can never fail the job"; bad = 1 }
          if (hasif[sl[i]] && sif[sl[i]] != "${{ !cancelled() }}") {
            # SWAS-1050 E13 and E17: the two exceptions, plant-proof and aa-undef-proof pinned scope pairs (six conditions; HP-SCOPE pins the only writer of in_scope=false)
            cand = ((p[1] == "plant-proof" || p[1] == "aa-undef-proof") && sif[sl[i]] == pin)   # M106 M107 M110 M158 M159 M160 M172
            cand = cand && sid[first[p[1]]] == "scope"   # M112
            recok = (hasif[rstep[k]] && sif[rstep[k]] == pin)   # M108 M111
            adj = (sl[i] == rstep[k] + 1)   # M109
            if (cand && nrec[k] > 1) { print "job " p[1] " records the same path twice (" p[2] "), so the pinned scope pair cannot tell which recorder its grade follows"; bad = 1 }   # M113
            else if (!(cand && recok && adj)) { print "job " p[1] ": the grading step has an if: other than exactly ${{ !cancelled() }}, so it may never run (the two exceptions: the pinned scope pairs of plant-proof and aa-undef-proof, SWAS-1050 E13 and E17)"; bad = 1 }
          }
        }
      }
      exit (bad ? 3 : 0)
    }' "$1"); then return 0; fi
  echo "$_sh_msg"; return 1
}

# ── ROW-SHARDS (SWAS-393, slice S3 of SWAS-314; design 2026-10-24-ci-shaping section 4.2; controls C6, C7, C8) ───────────────
# `--require --shard <i>/<N> --output-file F` runs the registry rows _vs_shard_of deals to shard i (SWAS-1371: the heavy rows named in VS_HEAVY
# are dealt first, in snake order across the N shards; every other row keeps its ORDINAL deal: the ordinal, the 1-based position of the `check`
# call, is dealt mod N), writes the rows' lines, then a `Shard-rows: i/N <ordinal>:<name>...` line and a `Shard-counts:` line, and records the run
# in SWAS-282's record, whose header gains ` shard=i/N tree=<git write-tree>` (the tree and the working-tree checksum are taken
# BEFORE the run: the join compares the tree a shard STARTED from). The agent-autonomy row is never run in a shard; it is written
# JOIN. `--merge [--battery <dir>] <records...>` refuses unless every record is fresh (_vs_record_check, shard mode), graded in
# this tree, and the coordinates, the rows and the union are exactly the registry's; it then grades the battery row through
# `agent-autonomy.sh --join`, rebuilds the rows in registry order, sums the counters and falls through to the SAME footer a plain
# run prints. The selection is an ARGUMENT, never the environment. Each refusal line below ends in a `# MG:<tag>` comment: the
# --selftest strips the refusal from the shipped text and requires its leg to fail (the mutant), so a tag is load-bearing.

# _rs_usage <args...> : the row-shard flags are valid only as `--shard <i>/<N>` (once, 1 <= i <= N, beside --require or CI, never with
# --merge, --selftest or --changed) or as the FIRST word `--merge` (once; never with --shard or --changed), and `--battery <dir>` only
# after --merge. Prints the refusal and returns 1 (the caller exits 2). Reads its arguments only.
_rs_usage() {
  _ru_first=${1:-}; _ru_prev=""; _ru_sh=0; _ru_shv=""; _ru_mg=0; _ru_bt=0; _ru_btv=""; _ru_req=0; _ru_chg=0; _ru_a=""
  for _ru_a in "$@"; do
    if [ "$_ru_prev" = "--shard" ]; then _ru_shv=$_ru_a; fi
    if [ "$_ru_prev" = "--battery" ]; then _ru_btv=$_ru_a; fi
    case "$_ru_a" in
      --shard) _ru_sh=$((_ru_sh+1)) ;;
      --merge) _ru_mg=$((_ru_mg+1)) ;;
      --battery) _ru_bt=$((_ru_bt+1)) ;;
      --require) _ru_req=1 ;;
      --changed) _ru_chg=1 ;;
    esac
    _ru_prev=$_ru_a
  done
  if [ "$_ru_mg" -gt 0 ] && [ "$_ru_first" != "--merge" ]; then echo "--merge must be the FIRST word"; return 1; fi   # MG:u-merge-first
  if [ "$_ru_mg" -gt 1 ]; then echo "--merge given twice"; return 1; fi   # MG:u-merge-twice
  if [ "$_ru_bt" -gt 0 ] && [ "$_ru_mg" = 0 ]; then echo "--battery is valid only with --merge"; return 1; fi   # MG:u-battery-alone
  if [ "$_ru_bt" -gt 1 ]; then echo "--battery given twice"; return 1; fi   # MG:u-battery-twice
  if [ "$_ru_bt" = 1 ] && { [ -z "$_ru_btv" ] || [ "${_ru_btv#--}" != "$_ru_btv" ]; }; then echo "--battery needs a directory"; return 1; fi   # MG:u-battery-value
  if [ "$_ru_sh" -gt 1 ]; then echo "--shard given twice"; return 1; fi   # MG:u-shard-twice
  if [ "$_ru_sh" = 1 ]; then
    _ru_ok=1
    case "$_ru_shv" in
      [1-9]*/[1-9]*) ;;
      *) _ru_ok=0 ;;
    esac
    case "${_ru_shv%/*}${_ru_shv#*/}" in
      *[!0-9]*) _ru_ok=0 ;;
    esac
    if [ "${#_ru_shv}" -gt 7 ]; then _ru_ok=0; fi
    if [ "$_ru_ok" = 1 ] && [ "${_ru_shv%/*}" -gt "${_ru_shv#*/}" ]; then _ru_ok=0; fi
    if [ "$_ru_ok" = 0 ]; then echo "--shard needs <i>/<N> with 1 <= i <= N (got '$_ru_shv')"; return 1; fi   # MG:u-shard-format
  fi
  if [ "$_ru_sh" = 1 ] && [ "$_ru_mg" -gt 0 ]; then echo "--shard and --merge are exclusive"; return 1; fi   # MG:u-shard-merge
  if [ "$_ru_sh" = 1 ] && [ "$_ru_first" = "--selftest" ]; then echo "--shard cannot be combined with --selftest"; return 1; fi   # MG:u-shard-selftest
  if [ "$_ru_sh" = 1 ] && [ "$_ru_chg" = 1 ]; then echo "--shard runs every row: it cannot be combined with --changed"; return 1; fi   # MG:u-shard-changed
  if [ "$_ru_mg" -gt 0 ] && [ "$_ru_chg" = 1 ]; then echo "--merge grades full-run records: it cannot be combined with --changed"; return 1; fi   # MG:u-merge-changed
  if [ "$_ru_sh" = 1 ] && [ "$_ru_req" = 0 ] && [ -z "${CI:-}" ]; then echo "--shard needs --require (a shard record is graded as an enforced run)"; return 1; fi   # MG:u-shard-require
  return 0
}

# SWAS-1371 — the heavy rows, heaviest first, dealt apart so no shard carries two of them. Measured row times [M] (main run 48465635688, the
# design's section 1): promotion-verify 782 s, inception-done-surface 474 s, shellcheck 422 s, promotion-actuate 240 s, ci-gates-selftest 234 s;
# prepush-lane has no measured full time (it was still running at the cancel). incept-first-run-green is listed with them [E, unmeasured].
# A FILE-SCOPE ASSIGNMENT: never `${VS_HEAVY:-...}`, never read from the environment (the deal is an argument-free constant of this file).
VS_HEAVY='prepush-lane promotion-verify inception-done-surface shellcheck promotion-actuate ci-gates-selftest incept-first-run-green'

# _vs_shard_of <ordinal> <name> <N> : prints the 1-based shard that owns the row. Pure: no file read, no environment. A name at 0-based
# position p of VS_HEAVY goes to shard o+1 when the round r = p / N is even, else to shard N-o (o = p % N): a snake, 1..N then N..1. Any
# other row keeps ((ordinal - 1) % N) + 1. The shard runner (check) and the merge check (_mg_validate) both call it, so they cannot disagree.
_vs_shard_of() {
  _vo_p=0
  for _vo_h in $VS_HEAVY; do
    if [ "$_vo_h" = "$2" ]; then if [ $(( (_vo_p / $3) % 2 )) = 0 ]; then echo $(( _vo_p % $3 + 1 )); else echo $(( $3 - _vo_p % $3 )); fi; return 0; fi   # MG:heavy
    _vo_p=$((_vo_p+1))
  done
  echo $(( ($1 - 1) % $3 + 1 ))
}

# _vs_heavy_check <registry-file> : refuses (rc 1, one line) when a VS_HEAVY name is not a `<n>:<name>` line of the registry, so a renamed
# row cannot drift silently back to its ordinal deal. The CALLERS run it on a kit tree only (conformance/verify-kitself.rows present), where
# the list can go stale: an adopter or fixture tree has no such file, so its registry lacks the kit-self heavy row and no sharded run happens there.
_vs_heavy_check() {
  for _hc_n in $VS_HEAVY; do
    if ! grep -Eq "^[0-9]+:$_hc_n\$" "$1"; then echo "VS_HEAVY names $_hc_n, which is not a registry row"; return 1; fi   # MG:heavy-stale
  done
  return 0
}

# _mg_registry <out> : this file's `^check` rows as `<ordinal>:<name>`, in file order (the census reads the same lines), then the kit-self
# rows file's (SWAS-607), one counter across both: the kit-self rows run last, so their ordinals follow.
_mg_registry() {
  _mg_kf=conformance/verify-kitself.rows; [ -f "$_mg_kf" ] || _mg_kf=""
  awk '/^check [a-z]+ / { n = $3; gsub(/"/, "", n); print ++i ":" n }' "$_SELF" ${_mg_kf:+"$_mg_kf"} > "$1"
}

# _mg_parse <record> <k> <wd> <display> : read ONE record (already past _vs_record_check) into <wd>/meta.<k> (tab-separated: shard,
# tree, counts, one `row ordinal listed-name rendered-name verdict` per listed row) and <wd>/rows.<k> (`ordinal<TAB>seq<TAB>line` for
# every body line; the battery row's line is replaced by the marker @@JOIN@@). Prints the reason and returns 1 when it is malformed.
_mg_parse() {
  : > "$3/meta.$2"; : > "$3/rows.$2"
  if ! _mp_why=$(awk -v meta="$3/meta.$2" -v rows="$3/rows.$2" '
    function bad(m) { print "malformed record (" m ")"; err = 1; exit 1 }
    NR == 1 {
      if (match($0, / shard=[0-9]+\/[0-9]+( |$)/)) { sh = substr($0, RSTART + 7, RLENGTH - 7); sub(/ $/, "", sh) } else bad("no shard=<i>/<N> in the header")
      if (match($0, / tree=[^ ]+/)) tr = substr($0, RSTART + 6, RLENGTH - 6); else bad("no tree= in the header")
      if (length(sh) > 13) bad("the coordinate is too long")
      next
    }
    NR == 2 { if ($0 != "Conformance verification (honest aggregate)") bad("line 2 is not the aggregate heading"); next }
    NR == 3 { if ($0 != "-------------------------------------------") bad("line 3 is not the heading rule"); next }
    tail {
      if ($0 ~ /^Shard-rows: /) bad("two Shard-rows lines")
      if ($0 ~ /^Shard-counts: /) { if (cnt != "") bad("two Shard-counts lines"); cnt = $0 }
      if ($0 ~ /^verify-output-end: v1 rc=/) { trc = $0; sub(/^verify-output-end: v1 rc=/, "", trc); sub(/ .*/, "", trc) }
      next
    }
    /^Shard-rows: / {
      n = split($0, t, " ")
      if (t[2] != sh) bad("Shard-rows names " t[2] " but the header " sh)
      for (i = 3; i <= n; i++) {
        if (t[i] !~ /^[0-9]+:[^ ]+$/) bad("a Shard-rows token is not ordinal:name")
        p = index(t[i], ":"); idx[i - 2] = substr(t[i], 1, p - 1) + 0; nm[i - 2] = substr(t[i], p + 1)
      }
      nt = n - 2; tail = 1; next
    }
    /^  \[(control|doc)\] / { rown++; rname[rown] = $2; rver[rown] = $3; rkind[rown] = $1; L[++nl] = $0; R[nl] = rown; next }
    { if (rown == 0) bad("a line before the first row"); L[++nl] = $0; R[nl] = rown }
    END {
      if (err) exit 1
      if (!tail) { print "malformed record (no Shard-rows line)"; exit 1 }
      if (cnt == "") { print "malformed record (no Shard-counts line)"; exit 1 }
      print "shard\t" sh > meta; print "tree\t" tr > meta
      m = split(cnt, c, " ")
      for (i = 2; i <= m; i++) { split(c[i], kv, "="); v = kv[2] + 0; print "count\t" kv[1] "\t" v > meta }
      nr = rown + 0; print "nrows\t" nr > meta; print "ntok\t" nt > meta
      for (r = 1; r <= rown; r++) {
        k = rkind[r]; v = rver[r]
        if (v == "JOIN" || v == "N-A") { if (v == "N-A") dn++; continue }
        if (k == "[control]") dc++; else dd++
        if (v == "FAIL") { df++; if (k == "[control]") dcf = 1 }
        if (v == "UNVERIFIED") { du++; df++ }
        if (v == "MISCONFIGURED") dm++
      }
      print "derived\tcontrols\t" dc + 0 > meta; print "derived\tdocs\t" dd + 0 > meta; print "derived\tunverified\t" du + 0 > meta
      print "derived\tnas\t" dn + 0 > meta; print "derived\tfailed\t" df + 0 > meta; print "derived\tmisconfigured\t" dm + 0 > meta
      print "derived\tctrl_fail\t" dcf + 0 > meta
      print "rc\t" ((dcf + 0 > 0 || du + 0 > 0 || dm + 0 > 0) ? 1 : 0) "\t" trc > meta
      for (r = 1; r <= nt; r++) { rn = (r <= rown) ? rname[r] : ""; rv = (r <= rown) ? rver[r] : ""; print "row\t" idx[r] "\t" nm[r] "\t" rn "\t" rv > meta }
      for (j = 1; j <= nl; j++) {
        r = R[j]; tx = L[j]; ix = 0
        if (r >= 1 && r <= nt) ix = idx[r]
        if (r >= 1 && r <= nt && rver[r] == "JOIN" && L[j] ~ /^  \[/) tx = "@@JOIN@@"
        print ix "\t" j "\t" tx > rows
      }
    }' "$1"); then echo "$_mp_why — $4"; return 1; fi   # MG:parse
  _mp_nr=$(awk -F'\t' '$1 == "nrows" { print $2 }' "$3/meta.$2"); _mp_nt=$(awk -F'\t' '$1 == "ntok" { print $2 }' "$3/meta.$2")
  if [ "$_mp_nr" != "$_mp_nt" ]; then echo "rendered rows disagree with the row list ($_mp_nr rendered, $_mp_nt listed) — $4"; return 1; fi   # MG:body
  _mp_nm=$(awk -F'\t' '$1 == "row" && $3 != $4 { print $3 " listed, " $4 " rendered"; exit }' "$3/meta.$2")
  if [ -n "$_mp_nm" ]; then echo "a rendered row name differs from its listed name ($_mp_nm) — $4"; return 1; fi   # MG:bodyname
  _mp_j=$(awk -F'\t' '$1 == "row" && $5 == "JOIN" && $3 != "agent-autonomy" { print $3; exit }' "$3/meta.$2")
  if [ -n "$_mp_j" ]; then echo "the row $_mp_j is written JOIN, and only the agent-autonomy row may be (a JOIN row is graded by the battery join, so any other would escape its grading) — $4"; return 1; fi   # MG:join
  _mp_a=$(awk -F'\t' '$1 == "row" && $5 != "JOIN" && $3 == "agent-autonomy" { print $5; exit }' "$3/meta.$2")
  if [ -n "$_mp_a" ]; then echo "the agent-autonomy row must be written JOIN, not $_mp_a (a shard may not run the battery) — $4"; return 1; fi   # MG:join2
  # the record's own counters and trailer must agree with the rows it renders (a record that hides a FAIL row behind zero counters
  # or an rc 0 would otherwise carry its lie into the merged Summary and exit)
  _mp_cd=$(awk -F'\t' '$1 == "count" { c[$2] = $3 } $1 == "derived" { if (c[$2] + 0 != $3 + 0) { print $2 ": the record says " c[$2] + 0 ", its rows show " $3 + 0; exit } }' "$3/meta.$2")
  if [ -n "$_mp_cd" ]; then echo "the record's Shard-counts disagree with its rows ($_mp_cd) — $4"; return 1; fi   # MG:counts
  _mp_rc=$(awk -F'\t' '$1 == "rc" && $2 != $3 { print "the rows need rc " $2 ", the trailer says rc " $3; exit }' "$3/meta.$2")
  if [ -n "$_mp_rc" ]; then echo "the record's trailer rc disagrees with its rows ($_mp_rc) — $4"; return 1; fi   # MG:trailerrc
  return 0
}

# _mg_foreign_row <meta-file> <j> <N> : prints the first `ordinal:name` row of the record's meta file that _vs_shard_of does not deal to shard j
# (nothing when every row is its own). The ordinals are digits only and the names hold no space (_mg_parse's token grammar).
_mg_foreign_row() {
  _fr_l=$(awk -F'\t' '$1 == "row" { print $2 ":" $3 }' "$1")
  while IFS= read -r _fr_t; do
    [ -n "$_fr_t" ] || continue
    if [ "$(_vs_shard_of "${_fr_t%%:*}" "${_fr_t#*:}" "$3")" != "$2" ]; then echo "$_fr_t"; return 0; fi
  done <<EOF
$_fr_l
EOF
  return 0
}

# _mg_validate <wd> <head> <self> <dirty> <tree> <registry> <record>... : rc 0 with <wd>/rows (the rebuilt rows, registry order, the
# battery row as @@JOIN@@) and <wd>/counts (`controls docs unverified nas failed misconfigured ctrl_fail`); else the reason and rc 1.
_mg_validate() {
  _mv_wd=$1; _mv_hd=$2; _mv_sf=$3; _mv_dt=$4; _mv_tr=$5; _mv_reg=$6; shift 6
  if [ "$#" = 0 ]; then echo "no shard record given"; return 1; fi   # MG:none
  _mv_k=0; _mv_m=""; _mv_js=" "
  for _mv_f in "$@"; do
    _mv_k=$((_mv_k+1)); _mv_u=$_mv_f
    # a private copy, checked and read once (the file validated is the file graded); an unreadable path goes on as it is, and the check names why
    if [ -f "$_mv_f" ] && [ -r "$_mv_f" ] && cp "$_mv_f" "$_mv_wd/r$_mv_k" 2>/dev/null; then _mv_u="$_mv_wd/r$_mv_k"; fi
    if ! _mv_why=$(_vs_record_check "$_mv_u" "$_mv_hd" "$_mv_sf" "$_mv_dt" shard); then echo "$_mv_why — $_mv_f"; return 1; fi   # MG:rec
    _mg_parse "$_mv_u" "$_mv_k" "$_mv_wd" "$_mv_f" || return 1
    _mv_t=$(awk -F'\t' '$1 == "tree" { print $2 }' "$_mv_wd/meta.$_mv_k")
    if [ "$_mv_t" != "$_mv_tr" ]; then echo "the record was graded in another tree ($_mv_t; this tree is $_mv_tr) — $_mv_f"; return 1; fi   # MG:tree
    _mv_c=$(awk -F'\t' '$1 == "shard" { print $2 }' "$_mv_wd/meta.$_mv_k"); _mv_j=${_mv_c%/*}; _mv_n=${_mv_c#*/}
    if [ "$_mv_j" -lt 1 ] || [ "$_mv_j" -gt "$_mv_n" ]; then echo "the coordinate $_mv_c is outside 1..N — $_mv_f"; return 1; fi   # MG:range
    if [ -z "$_mv_m" ]; then _mv_m=$_mv_n; fi
    if [ "$_mv_n" != "$_mv_m" ]; then echo "the records disagree on N ($_mv_m and $_mv_n) — $_mv_f"; return 1; fi   # MG:n
    case "$_mv_js" in
      *" $_mv_j "*) echo "the coordinate $_mv_j/$_mv_m appears twice — $_mv_f"; return 1 ;;   # MG:dup
    esac
    _mv_js="$_mv_js$_mv_j "
  done
  if [ "$_mv_k" != "$_mv_m" ]; then
    _mv_miss=""; _mv_i=1
    while [ "$_mv_i" -le "$_mv_m" ] && [ "$_mv_i" -le 64 ]; do
      case "$_mv_js" in
        *" $_mv_i "*) ;;
        *) _mv_miss="$_mv_miss $_mv_i/$_mv_m" ;;
      esac
      _mv_i=$((_mv_i+1))
    done
    echo "missing coordinate(s):${_mv_miss:- none listed} ($_mv_k record(s) given, M is $_mv_m)"; return 1   # MG:missing
  fi
  if [ "$(grep -c ':agent-autonomy$' "$_mv_reg")" != 1 ]; then echo "the registry has no agent-autonomy row (or has several): there is nothing to join the battery with"; return 1; fi   # MG:noaa
  : > "$_mv_wd/idxs"; : > "$_mv_wd/union"; : > "$_mv_wd/rows.all"; : > "$_mv_wd/cnt"
  _mv_i=1
  while [ "$_mv_i" -le "$_mv_k" ]; do
    awk -F'\t' '$1 == "row" { print $2 }' "$_mv_wd/meta.$_mv_i" >> "$_mv_wd/idxs"
    awk -F'\t' '$1 == "row" { print $2 ":" $3 }' "$_mv_wd/meta.$_mv_i" >> "$_mv_wd/union"
    awk -F'\t' '$1 == "count" { print $2 "\t" $3 }' "$_mv_wd/meta.$_mv_i" >> "$_mv_wd/cnt"
    cat "$_mv_wd/rows.$_mv_i" >> "$_mv_wd/rows.all"
    _mv_i=$((_mv_i+1))
  done
  _mv_d=$(LC_ALL=C sort "$_mv_wd/idxs" | LC_ALL=C uniq -d | sed -n 1p)
  if [ -n "$_mv_d" ]; then echo "the row $_mv_d ran in two shards (overlapping rows)"; return 1; fi   # MG:overlap
  _mv_i=1
  while [ "$_mv_i" -le "$_mv_k" ]; do
    _mv_c=$(awk -F'\t' '$1 == "shard" { print $2 }' "$_mv_wd/meta.$_mv_i"); _mv_j=${_mv_c%/*}
    _mv_fr=$(_mg_foreign_row "$_mv_wd/meta.$_mv_i" "$_mv_j" "$_mv_m")
    if [ -n "$_mv_fr" ]; then echo "the row $_mv_fr is owned by another shard than $_mv_c (_vs_shard_of deals it elsewhere)"; return 1; fi   # MG:foreign
    _mv_i=$((_mv_i+1))
  done
  LC_ALL=C sort "$_mv_wd/union" > "$_mv_wd/union.s"; LC_ALL=C sort "$_mv_reg" > "$_mv_wd/reg.s"
  if ! cmp -s "$_mv_wd/union.s" "$_mv_wd/reg.s"; then echo "the union of the records' rows is not the registry's rows (first difference: $(LC_ALL=C comm -3 "$_mv_wd/union.s" "$_mv_wd/reg.s" | sed -n 1p | tr -d '\t'))"; return 1; fi   # MG:union
  LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k2,2n "$_mv_wd/rows.all" | cut -f3- > "$_mv_wd/rows"
  awk -F'\t' '{ s[$1] += $2 } END { print s["controls"] + 0, s["docs"] + 0, s["unverified"] + 0, s["nas"] + 0, s["failed"] + 0, s["misconfigured"] + 0, (s["ctrl_fail"] > 0 ? 1 : 0) }' "$_mv_wd/cnt" > "$_mv_wd/counts"
  return 0
}

# _mg_battery_recs <dir> : the *.rec files of the battery directory, one per line; rc 1 when there are none.
_mg_battery_recs() {
  _br_n=0
  for _br_f in "$1"/*.rec; do
    if [ -f "$_br_f" ]; then printf '%s\n' "$_br_f"; _br_n=$((_br_n+1)); fi
  done
  if [ "$_br_n" = 0 ]; then return 1; fi   # MG:battery
  return 0
}

# _mg_aa_na <file> : 0 when the (captured) agent-autonomy row rendered N-A.
_mg_aa_na() {
  if grep -Eq '^  \[control\] +agent-autonomy +N-A$' "$1"; then return 0; fi   # MG:na
  return 1
}

# _mg_aa_row <battery-records-file> : the battery row, graded by the JOIN of the battery shard records (C8). Runs the REAL check().
_mg_aa_row() {
  _ar_l=$1
  set -- sh conformance/agent-autonomy.sh --join
  while IFS= read -r _ar_f; do
    set -- "$@" "$_ar_f"
  done < "$_ar_l"
  check control agent-autonomy --kitselftest "$@"   # mb:replay agent-autonomy
}

# _mg_timing <out> <record>... : append each record's `<record>.timing` sidecar (the shard's --timing-file) to <out>. Timing is
# telemetry, never a gate: a missing sidecar is skipped.
_mg_timing() {
  _mt_o=$1; shift
  for _mt_f in "$@"; do
    if [ -f "$_mt_f.timing" ]; then cat "$_mt_f.timing" >> "$_mt_o" 2>/dev/null || true; fi   # MG:timing
  done
  return 0
}

# _mg_split_recs <list> : print the newline-separated record paths one per line, an empty line dropped, a path kept whole (spaces and `*`
# stay literal). No IFS is ever assigned; _mg_main reads this into its positional parameters.
_mg_split_recs() {
  printf '%s\n' "$1" | while IFS= read -r _ms_r; do
    [ -n "$_ms_r" ] || continue   # MG:splitskip
    printf '%s\n' "$_ms_r"
  done
}

# _mg_main : the --merge run (the record paths are in $MERGE_RECS, newline-separated). On success sets the counters from the records
# and the battery row, and MERGE_FINAL to the file holding the rebuilt rows; the caller prints it where the registry's rows would be.
_mg_main() {
  if [ -n "$SEAM_ACTIVE" ]; then echo "verify --merge: REFUSED (a test seam is active: $SEAM_ACTIVE — a merge is a verdict, never a test)"; return 2; fi   # MG:seam
  set --
  while IFS= read -r _mm_r; do
    [ -n "$_mm_r" ] || continue
    set -- "$@" "$_mm_r"
  done <<EOF
$(_mg_split_recs "$MERGE_RECS")
EOF
  _mm_wd=$(mktemp -d "${TMPDIR:-/tmp}/verify-merge.XXXXXX") || { echo "verify --merge: REFUSED (no scratch directory)"; return 1; }
  _mm_hd=$(git rev-parse HEAD 2>/dev/null) || _mm_hd=none
  if [ -z "$_mm_hd" ]; then _mm_hd=none; fi
  _mm_sf=$(_self_sum)
  _mm_dt=$(git status --porcelain --untracked-files=all 2>/dev/null | cksum | tr ' ' '-')
  _mm_tr=$(git write-tree 2>/dev/null) || _mm_tr=none
  if [ -z "$_mm_tr" ]; then _mm_tr=none; fi
  _mg_registry "$_mm_wd/registry"
  if [ -f conformance/verify-kitself.rows ]; then   # SWAS-1371 E1: the stale-name guard runs on a kit tree only
    if ! _mm_hv=$(_vs_heavy_check "$_mm_wd/registry"); then echo "verify --merge: REFUSED ($_mm_hv)"; rm -rf "$_mm_wd"; return 2; fi   # MG:heavy-merge
  fi
  if ! _mm_why=$(_mg_validate "$_mm_wd" "$_mm_hd" "$_mm_sf" "$_mm_dt" "$_mm_tr" "$_mm_wd/registry" "$@"); then
    echo "verify --merge: REFUSED ($_mm_why)"; rm -rf "$_mm_wd"; return 1
  fi
  read -r controls docs unverified nas failed misconfigured ctrl_fail < "$_mm_wd/counts"
  if [ -n "$BATTERY" ]; then
    if ! _mg_battery_recs "$BATTERY" > "$_mm_wd/brecs"; then echo "verify --merge: REFUSED ($BATTERY holds no *.rec battery record to join)"; rm -rf "$_mm_wd"; return 1; fi
    _mg_aa_row "$_mm_wd/brecs" > "$_mm_wd/aa"
    # C8: a joined battery row is PASS or FAIL, never N-A (adopter-census forbids an unclassified N-A control row on the export, and a
    # deferral is not a join). Without --battery the row runs as it always did, and a deferral stays the N-A it is today.
    if _mg_aa_na "$_mm_wd/aa"; then
      nas=$((nas-1)); controls=$((controls+1)); failed=$((failed+1)); ctrl_fail=1
      # E4: this hand-made N-A FAIL row is not noted: a plain --merge does not list it in the summary; the recorded path does, from the capture.
      { line "[control]" agent-autonomy FAIL; emit_diag agent-autonomy "the joined battery rendered N-A. In a merge the agent-autonomy row is PASS or FAIL, never N-A"; } > "$_mm_wd/aa"
    fi
  else
    check control agent-autonomy --kitselftest sh conformance/agent-autonomy.sh > "$_mm_wd/aa"   # mb:replay agent-autonomy
  fi
  if [ -n "$KS_TIMING" ]; then _mg_timing "$KS_TIMING" "$@"; fi
  awk 'FNR == NR { a[++n] = $0; next } $0 == "@@JOIN@@" { for (i = 1; i <= n; i++) print a[i]; next } { print }' "$_mm_wd/aa" "$_mm_wd/rows" > "$_mm_wd/final"
  MERGE_FINAL=$_mm_wd/final
  return 0
}

# ── SWAS-945 erratum E4 — a column-0 summary of the failed rows, ONLY under the opt-in, only on a red run ─────────────────────────────────
# Every row and its diagnostic print indented, so the problem matcher (scripts/fail-annotate.sh) takes nothing from verify's own output. Under
# GITHUB_ACTIONS=true and SW_ANNOTATE=1 this prints `FAIL: verify row <name> (<VERDICT>): <reason>` lines at the END of a red run: at most 8, then
# `FAIL: +K more failed verify rows (see the log above)` (GitHub keeps about 10 annotations per step). Without the opt-in nothing changes, byte for byte.
# THE GATE is the library's own unexported flag _ka_on (kit_annot_init always assigns it, 0 or 1) read together with _va_lib, which the top of this file sets
# once the library has loaded: with the library absent an inherited _ka_on is never read. A nested process starts with _ka_on unset, so a recorded child
# (`sh "$_SELF"` under --output-file), a fixture and green-on-clone's inner run are silent; the PARENT prints, from the capture (_vs_write_record).
# _va_note <row> <VERDICT> <output> : check()'s three failing arms (the plain run). _va_scan <capture> : the same rows, read back from a recorded run
# (line()'s own shape, emit_diag's header, then the row's first output line; a --merge's rebuilt rows have that shape too). _va_print : the summary.
# All three return 0 and print nothing when the gate is off. POSIX sh: no array, no local, no heredoc in a function.
_va_note() {
  if [ "${_va_lib:-0}" = 1 ] && [ "${_ka_on:-0}" = 1 ]; then :; else return 0; fi
  _vn_tab=$(printf '\t')
  _vn_nl='
'
  _vn_r=$(printf '%s\n' "$3" | tr -d '\r' | tr '\t' ' ' | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;s/^FAIL[: ][[:space:]]*//;s/^[[:space:]]*//;p;q;}' | cut -c1-300) || _vn_r=""
  if [ -z "$_vn_r" ]; then _vn_r="(no output)"; fi
  _VA_ROWS="${_VA_ROWS:-}$1$_vn_tab$2$_vn_tab$_vn_r$_vn_nl"
  return 0
}
_va_scan() {
  if [ "${_va_lib:-0}" = 1 ] && [ "${_ka_on:-0}" = 1 ]; then :; else return 0; fi
  [ -r "$1" ] || return 0
  _vx_tab=$(printf '\t')
  _vx_nl='
'
  _vx_rows=$(awk '
    /^  \[(control|doc)\] +[^ ]+ +(FAIL|UNVERIFIED|MISCONFIGURED)$/ { nm = $2; vd = $3; st = 1; next }
    /^  \[(control|doc)\] / { st = 0; next }
    st == 1 && /^      ── .* output ─/ { st = 2; next }
    st == 1 && /^      \(.* produced no output/ { print nm "\t" vd "\t"; st = 0; next }
    st == 2 && /^      (─)+$/ { print nm "\t" vd "\t"; st = 0; next }
    st == 2 { r = $0; sub(/^      /, "", r); if (r ~ /[^ \t\r]/) { print nm "\t" vd "\t" r; st = 0 } }
  ' "$1") || return 0
  _vx_rest=$_vx_rows
  while [ -n "$_vx_rest" ]; do
    _vx_line=${_vx_rest%%"$_vx_nl"*}
    case "$_vx_rest" in
      *"$_vx_nl"*) _vx_rest=${_vx_rest#*"$_vx_nl"} ;;
      *) _vx_rest="" ;;
    esac
    _vx_n=${_vx_line%%"$_vx_tab"*}
    _vx_t=${_vx_line#*"$_vx_tab"}
    _vx_v=${_vx_t%%"$_vx_tab"*}
    _vx_r=${_vx_t#*"$_vx_tab"}
    _va_note "$_vx_n" "$_vx_v" "$_vx_r"
  done
  return 0
}
_va_print() {
  if [ "${_va_lib:-0}" = 1 ] && [ "${_ka_on:-0}" = 1 ]; then :; else return 0; fi
  [ -n "${_VA_ROWS:-}" ] || return 0
  printf '%s' "$_VA_ROWS" | awk -F '\t' -v cap=8 '
    NF >= 3 { n++; if (n <= cap) printf "FAIL: verify row %s (%s): %s\n", $1, $2, $3 }
    END { if (n > cap) printf "FAIL: +%d more failed verify rows (see the log above)\n", n - cap }
  ' || :
  return 0
}

# The writer's signal path: on INT or TERM print what the child captured, write NO record (the reader then refuses
# the missing file), and exit 128 plus the signal.
_vs_wr_signal() {
  trap - INT TERM
  kill -TERM "$_wr_pid" 2>/dev/null || true
  wait "$_wr_pid" 2>/dev/null || true
  if [ -f "$_wr_cap" ]; then cat "$_wr_cap"; fi
  rm -f "$_wr_cap"
  exit "$1"
}

# _vs_write_record <path> <child-args...> : re-execute this script with the SAME arguments minus the --output-file
# pair, from the caller's directory, combined output captured WITHOUT a pipe so the exit status is the child's exactly;
# then write the record, print the captured body, and exit with the child's status. Stderr is folded into stdout
# (disclosed, design O6). A record that cannot be written warns and leaves the verdict untouched.
_vs_write_record() {
  _wr_path=$1; shift
  if [ "${_wr_path#/}" = "$_wr_path" ]; then _wr_path="$_KS_ORIG_PWD/$_wr_path"; fi
  _wr_root=$(cd "$(dirname "$_SELF")/.." && pwd)
  # The capture and the staging file are mktemp-created in the record's directory (unpredictable names, 0600, never a
  # pre-existing path an attacker could point a symlink at), then moved into place; both are removed on every exit.
  _wr_dir=$(dirname "$_wr_path")
  _wr_cap=$(mktemp "$_wr_dir/.verify-rec.XXXXXX" 2>/dev/null) || _wr_cap=""
  _wr_req=0; _wr_chg=0; _wr_shard=""; _wr_prev=""
  if [ -n "${CI:-}" ]; then _wr_req=1; fi
  for _wr_a in "$@"; do
    if [ "$_wr_a" = "--require" ]; then _wr_req=1; fi
    if [ "$_wr_a" = "--merge" ]; then _wr_req=1; fi   # a merge is an enforced run (SWAS-393)
    if [ "$_wr_a" = "--changed" ]; then _wr_chg=1; fi
    if [ "$_wr_prev" = "--shard" ]; then _wr_shard=$_wr_a; fi
    _wr_prev=$_wr_a
  done
  if [ -z "$_wr_cap" ]; then
    echo "verify: WARNING — cannot create a capture file next to $_wr_path; running WITHOUT recording" >&2
    exec sh "$_SELF" "$@"
  fi
  # SWAS-393 (S3): a ROW-SHARD record also carries the tree id and the working-tree checksum of the tree the shard STARTED from, taken
  # BEFORE the run (a row may leave untracked residue, and the join runs in a pristine tree of the same content). A plain record is unchanged.
  _wr_extra=""; _wr_dirty0=""
  if [ -n "$_wr_shard" ]; then
    _wr_tree=$(git -C "$_wr_root" write-tree 2>/dev/null) || _wr_tree=none
    if [ -z "$_wr_tree" ]; then _wr_tree=none; fi
    _wr_dirty0=$(git -C "$_wr_root" status --porcelain --untracked-files=all 2>/dev/null | cksum | tr ' ' '-')
    _wr_extra=" shard=$_wr_shard tree=$_wr_tree"
  fi
  # fd 3 is the writer's own stderr (SWAS-1215): a shard's row-start line reaches the job log live and stays out of the record. Order matters: redirections apply left to right, so 3>&2 must copy the writer's stderr BEFORE 2>&1 points stderr at the capture.
  _VS_ROWFD=3 sh "$_SELF" "$@" 3>&2 > "$_wr_cap" 2>&1 &
  _wr_pid=$!
  # LOCAL-TERMINAL GAP (review m1): the async child starts with SIGINT ignored (POSIX), so on Ctrl-C only the PARENT's
  # trap fires and it TERMs the child alone; a check the child is running finishes (or is orphaned) before the child
  # prints INCOMPLETE. CI sends TERM/cancel to the job, which is the path this handles. No record is written either way.
  trap '_vs_wr_signal 130' INT
  trap '_vs_wr_signal 143' TERM
  if wait "$_wr_pid"; then _wr_rc=0; else _wr_rc=$?; fi
  trap - INT TERM
  _wr_head=$(git -C "$_wr_root" rev-parse HEAD 2>/dev/null) || _wr_head=none
  if [ -z "$_wr_head" ]; then _wr_head=none; fi
  _wr_self=$(_self_sum)
  _wr_dirty=$(git -C "$_wr_root" status --porcelain --untracked-files=all 2>/dev/null | cksum | tr ' ' '-')
  if [ -n "$_wr_shard" ]; then _wr_dirty=$_wr_dirty0; fi
  _wr_lines=$(sed -n '$=' "$_wr_cap")
  _wr_nl=0
  if [ -s "$_wr_cap" ] && [ -n "$(tail -c 1 "$_wr_cap")" ]; then _wr_nl=1; fi
  _wr_tmp=$(mktemp "$_wr_dir/.verify-rec.XXXXXX" 2>/dev/null) || _wr_tmp=""
  if [ -n "$_wr_tmp" ] && {
    printf 'verify-output-file: v1 head=%s self=%s dirty=%s require=%s changed=%s%s\n' "$_wr_head" "$_wr_self" "$_wr_dirty" "$_wr_req" "$_wr_chg" "$_wr_extra"
    cat "$_wr_cap"
    if [ "$_wr_nl" = 1 ]; then printf '\n'; fi
    printf 'verify-output-end: v1 rc=%s lines=%s\n' "$_wr_rc" "${_wr_lines:-0}"
  } > "$_wr_tmp" 2>/dev/null && mv -f "$_wr_tmp" "$_wr_path" 2>/dev/null; then
    :
  else
    if [ -n "$_wr_tmp" ]; then rm -f "$_wr_tmp"; fi
    echo "verify: WARNING — could not write the record to $_wr_path (the enforced verdict is unchanged)" >&2
  fi
  cat "$_wr_cap"
  # SWAS-945 E4: the recorded child ran with the opt-in flag at 0, so THIS parent prints the failed-row summary, from the capture, before it is removed
  # and only on a red run (the record above is already written and is not touched). `|| :` keeps a fault here from replacing the child's status.
  if [ "$_wr_rc" != 0 ]; then _va_scan "$_wr_cap" || :; _va_print || :; fi
  rm -f "$_wr_cap"
  exit "$_wr_rc"
}

# A stray, doubled or valueless --from-output is a usage error BEFORE anything runs (never a silent green).
if [ "$(_vs_from_mode "$@")" = error ]; then
  echo "verify: usage error — --from-output <path> is valid only as: --selftest --from-output <path>, once, with a path (it never falls back to the nested run)" >&2
  exit 2
fi
# --output-file <path>: strip the pair (rotating "$@"), then re-execute as the recorded run. The placement is fixed:
# after the CI seam refusal above, before the traps and the cd below, from the caller's directory.
_of_n=$#; _of_path=""; _of_cnt=0; _of_take=0
while [ "$_of_n" -gt 0 ]; do
  _of_a=$1; shift; _of_n=$((_of_n-1))
  if [ "$_of_take" = 1 ]; then _of_take=0; _of_path=$_of_a; continue; fi
  if [ "$_of_a" = "--output-file" ]; then _of_cnt=$((_of_cnt+1)); _of_take=1; continue; fi
  set -- "$@" "$_of_a"
done
_of_first=${1:-}   # the first word LEFT after the pair is stripped: --output-file F --selftest is refused like --selftest --output-file F
# SWAS-393: the row-shard flags are validated BEFORE anything runs (and again by the recorded child, with the same answer).
if _rs_why=$(_rs_usage "$@"); then :; else echo "verify: usage error — $_rs_why" >&2; exit 2; fi
if [ "$_of_cnt" -gt 0 ]; then
  if [ "$_of_cnt" -gt 1 ]; then echo "verify: usage error — --output-file given twice" >&2; exit 2; fi
  if [ "$_of_take" = 1 ] || [ -z "$_of_path" ]; then echo "verify: usage error — --output-file needs a path" >&2; exit 2; fi
  if [ "$_of_first" = "--selftest" ]; then echo "verify: usage error — --output-file cannot be combined with --selftest" >&2; exit 2; fi
  for _of_f in "$@"; do if [ "$_of_f" = "--kit-selftests-on-change" ]; then echo "verify: usage error — --kit-selftests-on-change cannot be combined with --output-file (the record would claim a full enforced run)" >&2; exit 2; fi; done   # E2:of
  for _of_f in "$@"; do if [ "$_of_f" = "--kit-selftests-by-manifest" ]; then echo "verify: usage error — --kit-selftests-by-manifest cannot be combined with --output-file (the record would claim a full enforced run)" >&2; exit 2; fi; done   # SM:of
  for _of_seam in VERIFY_SELFTEST_REGISTRY VERIFY_CLASSIFIER VERIFY_SKIP_PREFLIGHT; do
    eval "_of_sv=\${$_of_seam:-}"
    if [ -n "$_of_sv" ]; then
      echo "verify: REFUSED — --output-file will not record a run under $_of_seam (a test seam or a skipped pre-flight can forge a green, and its record would be a plausible file that proves nothing)" >&2
      exit 2
    fi
  done
  _vs_write_record "$_of_path" "$@"
fi

cd "$(dirname "$0")/.."

# SWAS-393 (S3): `--merge` is the FIRST word (validated by _rs_usage above). The flags it understands are taken out of "$@" here: the
# record paths go to MERGE_RECS (newline-separated, absolute), --battery's directory to BATTERY, and --require / --timing-file /
# --summary-file stay in "$@" for the option loop below. Any other flag is a usage error.
MERGE=0; BATTERY=""; MERGE_RECS=""; MERGE_FINAL=""
if [ "${1:-}" = "--merge" ]; then
  MERGE=1; shift
  _mg_n=$#; _mg_take=""
  while [ "$_mg_n" -gt 0 ]; do
    _mg_a=$1; shift; _mg_n=$((_mg_n-1))
    if [ "$_mg_take" = battery ]; then
      case "$_mg_a" in
        /*) BATTERY=$_mg_a ;;
        *) BATTERY="$_KS_ORIG_PWD/$_mg_a" ;;
      esac
      _mg_take=""; continue
    fi
    if [ "$_mg_take" = keep ]; then set -- "$@" "$_mg_a"; _mg_take=""; continue; fi
    case "$_mg_a" in
      --battery) _mg_take=battery ;;
      --require) set -- "$@" "$_mg_a" ;;
      --timing-file|--summary-file) set -- "$@" "$_mg_a"; _mg_take=keep ;;
      --*) echo "verify: usage error — $_mg_a is not valid with --merge" >&2; exit 2 ;;
      /*) MERGE_RECS="$MERGE_RECS$_mg_a
" ;;
      *) MERGE_RECS="$MERGE_RECS$_KS_ORIG_PWD/$_mg_a
" ;;
    esac
  done
fi

REQUIRE=0
[ -n "${CI:-}" ] && REQUIRE=1
[ "${1:-}" = "--require" ] && REQUIRE=1
if [ "$MERGE" = 1 ]; then REQUIRE=1; fi
# --changed / --summary-file may sit anywhere after the first word; a missing value leaves them empty.
# An empty or unusable listing never skips: a run without --kit-selftests-on-change runs the full battery, and under that flag
# only an ABSENT --changed skips (a given-but-unusable one runs everything, errata 2). Values are made absolute BEFORE use.
KS_CHANGED=""; KS_SUMMARY=""; KS_TIMING=""; _ks_prev=""; RS_SPEC=""
KS_ON_CHANGE=0; KS_ALL=0; KS_NOLIST=0; KS_GIVEN=0   # E2:init
KS_BYMAN=0; KS_EVENT=""; KS_FIRSTPUSH=0; SM_ON=0; SM_SKIP=" "; SM_SKIPPED=""; SM_DEFER=" "; SM_DEFERRED=""; SM_REASON=""; SM_ACCEPT=""; SM_RUNROWS=""; SM_EDITED=""; SM_VER=""; SM_SHA=""; SM_BODY=""; SM_PRESENT=""   # SWAS-1008 slice 4 (manifest mode)
for _ks_a in "$@"; do
  [ "$_ks_a" = "--kit-selftests-by-manifest" ] && KS_BYMAN=1
  [ "$_ks_a" = "--first-push" ] && KS_FIRSTPUSH=1
  [ "$_ks_a" = "--kit-selftests-on-change" ] && KS_ON_CHANGE=1
  [ "$_ks_a" = "--kit-selftests" ] && KS_ALL=1
  [ "$_ks_a" = "--changed" ] && KS_GIVEN=1
  case "$_ks_prev" in
    --changed) KS_CHANGED=$_ks_a ;;
    --event) KS_EVENT=$_ks_a ;;
    --summary-file) KS_SUMMARY=$_ks_a ;;
    --timing-file) KS_TIMING=$_ks_a ;;
    --shard) RS_SPEC=$_ks_a ;;
  esac
  [ "$_ks_a" = "--require" ] && REQUIRE=1
  _ks_prev=$_ks_a
done
# SWAS-393: the row shard is an ARGUMENT only (validated by _rs_usage); SHARD_I/SHARD_N stay 0 for a run without --shard.
SHARD_I=0; SHARD_N=0
_vs_rowfd=${_VS_ROWFD:-}; unset _VS_ROWFD   # SWAS-1215: set only by the recording parent (_vs_write_record); read once here, never inherited further
if [ -n "$RS_SPEC" ]; then SHARD_I=${RS_SPEC%/*}; SHARD_N=${RS_SPEC#*/}; fi
case "$KS_CHANGED" in ''|/*) ;; *) KS_CHANGED="$_KS_ORIG_PWD/$KS_CHANGED" ;; esac
case "$KS_SUMMARY" in ''|/*) ;; *) KS_SUMMARY="$_KS_ORIG_PWD/$KS_SUMMARY" ;; esac
case "$KS_TIMING" in ''|/*) ;; *) KS_TIMING="$_KS_ORIG_PWD/$KS_TIMING" ;; esac
[ -z "$KS_TIMING" ] || : > "$KS_TIMING" 2>/dev/null || true   # truncate ONCE per run: a reused path never mixes runs
# SWAS-1008 slice 4 (errata E35): --first-push says "no listing, because this is the first push of the default branch", so a listing beside it is a contradiction.
if [ "$KS_FIRSTPUSH" = 1 ] && [ "$KS_GIVEN" = 1 ]; then echo "verify: usage error — --first-push cannot be combined with --changed (a first push has no listing)" >&2; exit 2; fi   # SM:fp

ctrl_fail=0; unverified=0; controls=0; docs=0; failed=0; nas=0; misconfigured=0
_rs_idx=0; _rs_rows=""   # SWAS-393: the ordinal of the current `check` call, and this shard's rows (` ordinal:name`)
SKIP_KS=0; SKIPPED_KS=""   # --kitselftest skip mode (decided once, after the selftest block) and the rows it skipped
line() { printf '  %-9s %-18s %s\n' "$1" "$2" "$3"; }

# ── K3 — a failing gate must not hide WHY ───────────────────────────────────────────────────────────
# check() already captures the child's combined output in $out and, until v3.173.0, threw it away: the
# aggregate printed `whitespace-clean FAIL` in an otherwise 101-pass run and nothing else, so the
# operator had to RE-RUN the individual gate to learn which file was at fault. That is a diagnostic
# round trip on every failure, paid at exactly the moment the operator is least oriented — and on a
# COLD field test (where nobody may assist) it is the difference between a self-explaining failure and
# a dead end. The output was always in hand; it was simply never printed.
#
# Indented and clearly delimited so the aggregate stays SCANNABLE: only failures expand, passes stay
# one line each. A child that prints nothing still shows nothing — this surfaces existing output, it
# does not invent any.
emit_diag() {  # <check-name> <captured-output>
  [ -n "$2" ] || { printf '      (%s produced no output — re-run it directly)\n' "$1"; return 0; }
  printf '      ── %s output ──────────────────────────────\n' "$1"
  printf '%s\n' "$2" | sed 's/^/      /'
  printf '      ──────────────────────────────────────────\n'
}

# ── C6 — a check that DID NOT VERIFY must not render PASS ───────────────────────────────────────────
# THE DEFECT: check() runs the child, and on rc 0 it threw the child's own words away and printed PASS.
# But dozens of checks are CONDITIONAL — "no Dockerfile", "no data surface", "not an AI feature", "not
# the kit repo" — and they say so on stdout and exit 0. The aggregate rendered that self-declared
# NON-verification with the same token as an executed proof, so a green run over-claimed by however
# many rows had quietly skipped (MEASURED: ≥14 on the kit tree, whose Summary simultaneously reported
# `0 n/a` — the bug's own signature; ≥39 on a raw adopter export).
#
# THE PREDICATE IS MEASURED, NOT INVENTED — and the measurement CORRECTED it twice. It has two
# conjuncts, and both were forced by evidence rather than chosen.
#
# CONJUNCT 1 — the child declares a skip. Enumerated over every rc-0 self-skip branch reachable from
# the `check` rows below, the shipped idiom has exactly three shapes, all printed as a WHOLE LINE:
#   `N/A: …` / `N/A (no Dockerfile): …` / `N/A — …`        (the conditional-surface skips)
#   `<check-name>: N/A — kit-self check (…)`                (the ~20 *-wired.sh kit-self skips)
#   `SKIP: …`                                               (conformance/shellcheck.sh, tool absent)
# LINE-ANCHORING IS LOAD-BEARING, not tidiness. A check that is genuinely RUNNING prints `N/A` mid-line
# all the time — incept-first-run-green.sh renders `  [N/A]   db-postgres — …` per sub-gate and a
# `… $NAS N/A, …` summary; selftests narrate `selftest PASS: no CLAUDE.md -> N/A`. MEASURED over a full
# instrumented aggregate: 36 of the 135 rc-0 rows mention n/a or skip prose somewhere in their output
# and every one of them had really run. An unanchored match would demote all 36. The anchor takes none.
#
# CONJUNCT 2 — and the child claims NO verdict. This one is a BUILD-TIME FALSIFICATION of the design's
# assumed predicate (design §6.2 expected conjunct 1 alone). Measured on the same aggregate: conjunct 1
# on its own captured `image-supply` and `runtime-floor`, which iterate the ten profiles, skip the three
# or four that have no Dockerfile / no declared floor, and VERIFY THE REST — `image-supply` proved seven
# real supply chains and then signed off `container-supply-chain: OK (7 profile(s) … checked; others
# N/A)`. Calling that N-A under-claims: the run DID verify something. So a PARTIAL skip beside a real
# verdict stays PASS, and N-A means what it says — this check verified NOTHING here. The verdict idiom
# is uppercase `OK`/`PASS` at line start (bare or `<name>: OK`), deliberately case-SENSITIVE so ordinary
# prose ("ok, so…") cannot suppress a real skip. Measured effect: 17 rows classified → 15, and the two
# it drops are exactly the two that had proved something.
#
# FAIL DIRECTION IS SAFE BY CONSTRUCTION: this is a render-honesty change, never an authorization one.
# A false positive under-claims (a real proof shows as N-A — visible, non-blocking, never green-when-
# dark); a false negative is exactly today's status quo. HONEST CEILING: it is a prose heuristic. A
# future check that self-skips in NON-conforming prose renders PASS until its idiom is added here —
# the class is narrowed, not closed (boarded: VERIFY-SKIP-IDIOM-RESIDUAL).
is_self_skip() {  # <captured-output> — 0 when the child DECLARED it verified nothing here
  printf '%s\n' "$1" | grep -Eqi '^(N/A([^A-Za-z0-9]|$)|SKIP:|[A-Za-z0-9_.-]+:[[:space:]]*N/A([^A-Za-z0-9]|$))' || return 1
  # ZERO-COUNT REFINEMENT (VERIFY-SKIP-IDIOM-RESIDUAL, face ii): a verdict line that SELF-REPORTS zero
  # verified items suppresses nothing — `OK (0 profile(s) … checked)` is a skip wearing a verdict, and
  # C6's own rule ("N-A means this check verified NOTHING here") says so. Dropped BEFORE the verdict
  # test, so a run with a zero-count line AND a real one still passes on the real one.
  # THE KEY IS THE WHOLE SENTENCE SHAPE, not a bare `(0 `: MEASURED, conformance/*.sh emits `(0 ` on 37
  # lines — `(0 rows)`, `(0 find spawns…)`, `(0 foreign lines…)`, `(0 files)`, `(0 occurrence(s))` — and
  # a loose key would demote every row that prints one. ZERO of the 37 match this key. That tightness is
  # also what protects mechanism 3: a false N-A here would inflate the very `na` the CI walks' floor reads.
  ! printf '%s\n' "$1" | grep -Ev '\(0 [A-Za-z-]+\(s\)[^)]*checked' \
    | grep -Eq '^(OK|PASS)([^A-Za-z0-9]|$)|^[A-Za-z0-9_.-]+:[[:space:]]*(OK|PASS)([^A-Za-z0-9]|$)'
}

# is_usage_marked <captured-output> <child-basename> — 0 when a line STARTS with `usage: <basename>`
#
# ⚠️ LITERAL MATCH, DELIBERATELY NOT A REGEX. The first draft interpolated the basename into a BRE
# (`grep -q "^usage: $_base"`), where `foo.sh`'s `.` matches ANY character — so `usage: foo-sh …` was
# blamed on a row invoking `foo.sh`. Elsewhere in this file a false hit under-claims; HERE the safety
# direction is inverted (see the header) and it BLOCKS a legitimate row. The quoted `case` pattern is
# exact. The `while` reads a heredoc, not a pipe, so the assignment survives the loop.
is_usage_marked() {
  [ -n "$2" ] || return 1
  _um=1
  while IFS= read -r _uml; do
    case "$_uml" in "usage: $2"*) _um=0; break ;; esac
  done <<EOF
$1
EOF
  return "$_um"
}

# ── INCOMPLETE (K16) — an interrupted run must SAY so, in its own output ────────────────────────────
# The aggregate is WELL OVER A HUNDRED checks and takes MINUTES (every row except the guard battery took about
# 20 min on a CI runner on an incepted TypeScript project [measured 2026-11-01]; the full set and a run with a
# kit-free listing, which skips the kit's own selftests, are not re-measured on the current rows, SWAS-640). The authoritative count is the run's own `Summary:` line — no figure is repeated here,
# because every hard-coded one in this file had gone stale by ~30 rows before C6 corrected them. That
# runtime is LONGER than the default foreground command cap of the agent harnesses this kit is driven
# with. When one of those caps fires, the run is killed mid-flight.
#
# THE EXIT CODE WAS NEVER THE GAP. A signalled run already exits non-zero (143 for TERM, 130 for INT),
# so a caller that inspects the status is not fooled. What was missing is any STATEMENT: the output
# simply stopped, leaving a partial transcript indistinguishable from a run still in progress. A human
# or agent READING that transcript had to infer completion from an ABSENCE — the weakest possible
# signal, and how a truncated run gets mistaken for a green one (CP-7 run 4, finding K16).
#
# So this trap adds the sentence, and keeps the conventional 128+signal status. `INCOMPLETE is not a
# pass` is the sibling of `UNVERIFIED is not a pass` — a second way output can look green without being
# one. HONEST CEILING: cannot fire on SIGKILL, and cannot help a consumer that simply stops reading.
_incomplete() {
  echo ""
  printf 'RESULT: FAIL (INCOMPLETE — interrupted after %d check(s); this is NOT a pass)\n' "$((controls+docs+nas))"
  echo "An interrupted run proves nothing about the checks that never ran."
  echo "The full aggregate is well over a hundred checks / several minutes — re-run WITHOUT a command timeout"
  echo "(background it, or capture output to a file). See conformance/README.md \"What a green run means\"."
  exit "${1:-1}"
}
trap '_incomplete 130' INT
trap '_incomplete 143' TERM

# SWAS-372 (SWAS-314 S0) — optional per-row timing, selected by ARGUMENT only: `--timing-file <path>` makes check()
# append one line per row, `<name>\t<seconds>\t<verdict>` (whole seconds of the row's command; 0 for a row skipped
# before it ran). Absent = no file, no extra work: the default output is byte-identical.
_rt_log() {  # <name> <seconds> <verdict>
  [ -n "$KS_TIMING" ] || return 0
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$KS_TIMING" 2>/dev/null || true
}

# check KIND NAME [--kitself | --adopter] COMMAND...
check() {
  kind=$1; name=$2; shift 2
  # CP7R5-VERIFY-NONTS — a --kitself check validates the kit's OWN internals (a reference profile, a
  # dev selftest) and is meaningless on an already-incepted ADOPTER tree, where incept has pruned the
  # fixtures it reads. On an adopter tree it renders N-A (not a pass, not a fail); in the kit repo it runs.
  # The tree is classified by the un-spoofable kit-marker set: an adopter export strips BOTH
  # docs/ROADMAP-KIT.md (export-ignored) AND .github/workflows/golden-path.yml (control-plane +
  # export-ignored), so their joint absence == an adopter tree. Same set incept-first-run-green.sh keys on.
  # Paths are repo-root-relative (this script cd's to the root at startup).
  #
  # ADOPTER-GATES-INERT (A3) — --adopter is the SIBLING classification, METADATA-ONLY: it never skips
  # the command (unlike --kitself, which short-circuits before invocation). It exists purely so
  # conformance/adopter-census.sh can read the classification off this REGISTRY LINE — the census's
  # single source of truth — for a row whose subject is the ADOPTER'S OWN artifact (their ci.yml, ADR,
  # RUNBOOK, VERSION tag, board): such a row correctly N/As on a pre-inception export (nothing authored
  # yet) and ARMS once the adopter incepts/authors, so silencing it with --kitself would be a lie — the
  # exact error A3 found and corrected (see verify.sh's registry rows below for the 9 --adopter cases).
  # The two flags are mutually exclusive: a row is either a KIT fact or an ADOPTER fact, never both.
  if [ "${1:-}" = "--kitself" ] && [ "${2:-}" = "--adopter" ]; then
    echo "verify.sh: registry error — check '$name' declares BOTH --kitself and --adopter (mutually exclusive)" >&2
    exit 2
  fi
  if [ "${1:-}" = "--adopter" ] && [ "${2:-}" = "--kitself" ]; then
    echo "verify.sh: registry error — check '$name' declares BOTH --adopter and --kitself (mutually exclusive)" >&2
    exit 2
  fi
  # --kitselftest (ADOPTER-KIT-SELFTESTS-ON-CHANGE) is the THIRD sibling, exclusive with both others in either order.
  case "${1:-}:${2:-}" in
    --kitselftest:--kitself|--kitselftest:--adopter|--kitself:--kitselftest|--adopter:--kitselftest)
      echo "verify.sh: registry error — check '$name' declares --kitselftest together with --kitself/--adopter (mutually exclusive)" >&2
      exit 2 ;;
  esac
  # SWAS-393 (S3) — ROW SHARDS. Every call counts, so the ordinal is the row's position in the registry. A shard runs only the rows that
  # _vs_shard_of deals to it (the heavy rows first, in snake order; every other row by its ordinal mod N) and prints nothing for the others; the battery row (agent-autonomy) is never run here — it is written JOIN and
  # graded by `--merge` through agent-autonomy.sh --join. With no --shard (SHARD_N 0) this block changes nothing.
  _rs_idx=$((_rs_idx+1))
  if [ "$SHARD_N" -gt 0 ]; then
    if [ "$(_vs_shard_of "$_rs_idx" "$name" "$SHARD_N")" -ne "$SHARD_I" ]; then return 0; fi   # MG:select
    _rs_rows="$_rs_rows $_rs_idx:$name"
    if [ "$name" = agent-autonomy ]; then line "[$kind]" "$name" "JOIN"; return 0; fi   # MG:joinrow
  fi
  if [ "${1:-}" = "--kitselftest" ]; then
    shift
    # Skip mode is decided ONCE (below the selftest block) from a readable non-empty non-control-plane
    # listing; it renders through the SAME N-A path and counters as --kitself — no new verdict kind.
    if [ "$SKIP_KS" = "1" ]; then
      line "[$kind]" "$name" "N-A"; nas=$((nas+1)); SKIPPED_KS="$SKIPPED_KS $name"; _rt_log "$name" 0 "N-A"; return 0
    fi
    # SWAS-1008 slice 4: the manifest mode decided once (above the registry) which rows are proven; the same N-A path and counters, its own list and notice.
    if [ "$SM_ON" = 1 ]; then
      case "$SM_SKIP" in
        *" $name "*) line "[$kind]" "$name" "N-A"; nas=$((nas+1)); SM_SKIPPED="$SM_SKIPPED $name"; _rt_log "$name" 0 "N-A"; return 0 ;;
      esac
      # SWAS-1152: a row the map defers to the scheduled run renders N-A through the same path, but joins its own list, never SM_SKIPPED (which alone feeds the proven count)
      case "$SM_DEFER" in
        *" $name "*) line "[$kind]" "$name" "N-A"; nas=$((nas+1)); SM_DEFERRED="$SM_DEFERRED $name"; _rt_log "$name" 0 "N-A"; return 0 ;;
      esac
    fi
  elif [ "${1:-}" = "--kitself" ]; then
    shift
    if [ ! -f docs/ROADMAP-KIT.md ] && [ ! -f .github/workflows/golden-path.yml ]; then
      line "[$kind]" "$name" "N-A"; nas=$((nas+1)); _rt_log "$name" 0 "N-A"; return 0
    fi
  elif [ "${1:-}" = "--adopter" ]; then
    shift   # metadata-only: fall through and run the command like any unflagged row
  fi
  # The child's own basename, for the MISCONFIGURED key below. Taken from the ROW, not from $out.
  _base=""; for _a in "$@"; do case "$_a" in conformance/*.sh) _base=${_a##*/}; break ;; esac; done
  # In a row shard, name each row before its command starts, so a runner killed mid-row leaves the row's name as the job log's last such line: on the recording parent's stderr (fd 3) when recording, else on stderr; never into stdout or the record. A run without --shard prints nothing new.
  if [ "$SHARD_N" -gt 0 ]; then
    if [ "$_vs_rowfd" = 3 ]; then { printf 'row starting: %s\n' "$name" >&3; } 2>/dev/null || printf 'row starting: %s\n' "$name" >&2
    else printf 'row starting: %s\n' "$name" >&2; fi
  fi   # SWAS-1215
  _rt0=""; [ -z "$KS_TIMING" ] || _rt0=$(date +%s)
  # fd 3 (the writer's stderr, see _vs_write_record) is closed for the row: a leftover background process must not hold the job's stderr pipe open, and a nested verify must not print into the outer log.
  if out=$("$@" 2>&1 3>&-); then rc=0; else rc=$?; fi
  _rt_secs=0; [ -z "$_rt0" ] || _rt_secs=$(( $(date +%s) - _rt0 ))
  # C6 — a child that self-declared it verified NOTHING here renders N-A, not PASS. Gated on rc = 0
  # EXACTLY, so this branch is structurally unreachable from the FAIL and rc-2/UNVERIFIED arms below:
  # no failing or unverified check can be reclassified by prose, and --require semantics are untouched.
  # Placed BEFORE the kind-increment so an N-A row leaves BOTH denominators — byte-consistent with the
  # --kitself precedent above, so N-A means one thing everywhere: this check did not verify anything
  # here, and said so. Not blocking, not OK; the reason stays in $out and is deliberately not surfaced
  # (the token + the count IS the honesty claim; one line per check, per the selftest's own pin).
  if [ "$rc" = "0" ] && is_self_skip "$out"; then
    line "[$kind]" "$name" "N-A"; nas=$((nas+1)); _rt_log "$name" "$_rt_secs" "N-A"; return 0
  fi
  case "$kind" in control) controls=$((controls+1)) ;; doc) docs=$((docs+1)) ;; esac
  if [ "$rc" = "0" ]; then
    line "[$kind]" "$name" "PASS"; _rt_log "$name" "$_rt_secs" "PASS"
  elif [ "$rc" = "2" ] && is_usage_marked "$out" "$_base"; then
    _rt_log "$name" "$_rt_secs" "MISCONFIGURED"
    # The registry invoked this child WRONG. Blocking without --require, on purpose: a broken row is
    # invisible to a local run otherwise, and a row that never runs proves nothing while looking green.
    # Its OWN counter, and it does NOT touch $failed (the doc-check advisory tally): borrowing that
    # gave the class two blocking paths, one of which no leg could kill (a mutant dropping the
    # $failed increment survived the whole battery).
    line "[$kind]" "$name" "MISCONFIGURED"; misconfigured=$((misconfigured+1))
    emit_diag "$name" "$out"
    _va_note "$name" MISCONFIGURED "$out"
  elif [ "$rc" = "2" ]; then
    line "[$kind]" "$name" "UNVERIFIED"; unverified=$((unverified+1)); _rt_log "$name" "$_rt_secs" "UNVERIFIED"
    # Under --require/CI an UNVERIFIED IS a failure, so it earns its diagnostic too — otherwise the
    # one state most likely to be environmental ("no gh, no remote") is the hardest to act on.
    [ "$REQUIRE" = "1" ] && { failed=$((failed+1)); emit_diag "$name" "$out"; _va_note "$name" UNVERIFIED "$out"; } || true
  else
    line "[$kind]" "$name" "FAIL"; failed=$((failed+1)); _rt_log "$name" "$_rt_secs" "FAIL"
    [ "$kind" = "control" ] && ctrl_fail=1 || true
    emit_diag "$name" "$out"
    _va_note "$name" FAIL "$out"
  fi
}

# CP7R5-VERIFY-SUMMARY — the RESULT sentence must not claim "docs present" over FAILING doc-checks.
# Emitted via a function so --selftest drives it with synthetic counters (non-vacuous, no full aggregate).
# Reads globals $ctrl_fail/$unverified/$misconfigured/$failed/$REQUIRE; echoes RESULT; 1 on FAIL, 0 on OK.
# When this is reached with $failed != 0, ctrl_fail is 0 and (under --require) unverified is 0, so every
# remaining failure is a doc-check — hence "$failed doc-check(s)" is exact, not an over-count.
result_sentence() {
  if [ "$ctrl_fail" != "0" ]; then echo "RESULT: FAIL (a control check failed)"; return 1; fi
  if [ "$REQUIRE" = "1" ] && [ "$unverified" != "0" ]; then echo "RESULT: FAIL (unverified under --require/CI)"; return 1; fi
  # BEFORE the $failed branch, and that ORDER is the whole mechanism. ⚠️ NOT because MISCONFIGURED
  # increments $failed — it does NOT. The reason is CO-OCCURRENCE: with a MISCONFIGURED row AND any
  # failing doc-check, a $failed-first ordering prints "advisory, non-blocking" and returns 0 — a
  # FAIL-always class downgraded by an unrelated advisory failure. The selftest drives exactly that
  # pair (misconfigured=1, failed=1); a failed=0 fixture cannot tell the two orderings apart.
  if [ "$misconfigured" != "0" ]; then
    echo "RESULT: FAIL ($misconfigured check row(s) MISCONFIGURED — a child answered with its own usage text, so verify.sh's registry invoked it wrong. The row proved nothing; fix the row.)"; return 1
  fi
  if [ "$failed" != "0" ]; then
    echo "RESULT: OK (controls verified; $failed doc-check(s) FAILED, shown above — advisory, non-blocking)"; return 0
  fi
  echo "RESULT: OK (controls verified; docs present)"; return 0
}

if [ "${1:-}" = "--selftest" ]; then
  # deterministic: the aggregate renders its classification + honesty footer, and a
  # control failure is surfaced. We exercise the renderer, not live infra.
  # The source of $out is chosen FIRST: with --from-output the enforced run's RECORD is loaded before any fixture leg,
  # so a missing, stale, foreign or truncated record reds in seconds (exit 1, naming the path and the reason) and NEVER
  # falls back to the nested run. The live head, this script's cksum and the working-tree cksum go to the PURE check.
  _vs_fm=$(_vs_from_mode "$@")
  _vs_src="nested run"
  if [ "${_vs_fm#file }" != "$_vs_fm" ]; then
    _vs_load_record "${_vs_fm#file }" || exit 1
  fi
  # ── CI-DEDUP-VERIFY-SELFTEST-NESTED (SWAS-282) legs — FIRST, because they are fixtures that cost seconds ──
  # Design: docs/architecture/2026-10-16-ci-dedup-verify-selftest-nested-design.md section 5. They grade the
  # record grammar (FROM-OUTPUT), the selection function (MODE), the writer's refusals (WRITER-REFUSAL) and the
  # ci.yml shape (CI-SHAPE) with the SHIPPED functions, never a copy. They sit ahead of the nested aggregate so a
  # broken mechanism fails in seconds rather than after the aggregate's minutes.
  _vsd=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the record legs)"; exit 1; }
  _vs_die() { rm -rf "$_vsd"; echo "verify --selftest: FAIL ($1)"; shift; for _vsl in "$@"; do echo "  $_vsl"; done; exit 1; }

  # -- FROM-OUTPUT: one positive anchor, then one single-change negative per refusal reason ----------------
  # The record is built from the _fo_* variables; a negative changes exactly ONE of them (in a subshell) or one
  # ARGUMENT of the pure check. Without the anchor every negative below could pass on a check that refuses all.
  _fo_hd=0123456789abcdef0123456789abcdef01234567; _fo_sf=111-222; _fo_dt=333-444
  _fo_rq=1; _fo_ch=0; _fo_rc=0; _fo_ln=4
  _fo_b1='Conformance verification (honest aggregate)'
  _fo_b2='  [control] stub                   PASS'
  _fo_b3='Summary: 1 control-checks'
  _fo_b4='RESULT: OK (controls verified; docs present)'
  _fo_write() {  # <path> : a record from the _fo_* variables
    {
      printf 'verify-output-file: v1 head=%s self=%s dirty=%s require=%s changed=%s\n' "$_fo_hd" "$_fo_sf" "$_fo_dt" "$_fo_rq" "$_fo_ch"
      printf '%s\n' "$_fo_b1" "$_fo_b2" "$_fo_b3" "$_fo_b4"
      printf 'verify-output-end: v1 rc=%s lines=%s\n' "$_fo_rc" "$_fo_ln"
    } > "$1"
  }
  _fo_expect() {  # <label> <file> <reason-substring> [head self dirty] : the pure check must REFUSE with that reason
    if _fo_r=$(_vs_record_check "$2" "${4:-$_fo_hd}" "${5:-$_fo_sf}" "${6:-$_fo_dt}"); then
      _vs_die "FROM-OUTPUT($1): the malformed record was ACCEPTED — a stale, foreign or truncated file would be graded green"
    fi
    case "$_fo_r" in
      *"$3"*) ;;
      *) _vs_die "FROM-OUTPUT($1): refused with the wrong reason" "want: $3" "got: $_fo_r" ;;
    esac
  }
  _fo_write "$_vsd/good"
  _vs_record_check "$_vsd/good" "$_fo_hd" "$_fo_sf" "$_fo_dt" >/dev/null || _vs_die "FROM-OUTPUT(anchor): the well-formed record was REFUSED — every negative below would pass vacuously"
  _fo_expect missing "$_vsd/none" 'not a readable file'
  mkdir "$_vsd/adir"; _fo_expect not-regular "$_vsd/adir" 'not a readable file'
  : > "$_vsd/empty"; _fo_expect empty "$_vsd/empty" 'empty: the file has no bytes'
  sed '1s/.*/something else entirely/' "$_vsd/good" > "$_vsd/foreign"; _fo_expect foreign "$_vsd/foreign" 'foreign: not written by verify.sh --output-file'
  _fo_expect head "$_vsd/good" 'stale: written at another commit' fedcba9876543210fedcba9876543210fedcba98
  ( _fo_hd=none; _fo_write "$_vsd/headnone" ); _fo_expect head-none "$_vsd/headnone" 'stale: written at another commit' "$_fo_hd"
  _fo_expect self "$_vsd/good" 'stale: written by another verify.sh' "$_fo_hd" 999-999
  _fo_expect dirty "$_vsd/good" 'stale: the working tree changed since the record' "$_fo_hd" "$_fo_sf" 555-666
  ( _fo_rq=0; _fo_write "$_vsd/req0" ); _fo_expect require "$_vsd/req0" 'not a full enforced run'
  ( _fo_ch=1; _fo_write "$_vsd/chg1" ); _fo_expect changed "$_vsd/chg1" 'not a full enforced run'
  sed '$d' "$_vsd/good" > "$_vsd/noend"; _fo_expect no-end "$_vsd/noend" 'truncated: no end line'
  ( _fo_ln=5; _fo_write "$_vsd/lines" ); _fo_expect lines "$_vsd/lines" 'truncated or edited'
  ( _fo_b2='RESULT: FAIL (INCOMPLETE — interrupted after 3 check(s); this is NOT a pass)'; _fo_write "$_vsd/incomplete" ); _fo_expect incomplete "$_vsd/incomplete" 'interrupted run'
  ( _fo_b4='RESULT: UNVERIFIED (TEST SEAM ACTIVE: VERIFY_CLASSIFIER)'; _fo_write "$_vsd/seam" ); _fo_expect seam-run "$_vsd/seam" 'no verdict'
  ( _fo_b4='sh: conformance/x.sh: Terminated'; _fo_write "$_vsd/crash" ); _fo_expect crash "$_vsd/crash" 'no verdict'
  ( _fo_b4='RESULT: FAIL (a control check failed)'; _fo_write "$_vsd/rc0fail" ); _fo_expect rc0-fail "$_vsd/rc0fail" 'the exit status and the RESULT line disagree'
  ( _fo_rc=1; _fo_write "$_vsd/rc1ok" ); _fo_expect rc1-ok "$_vsd/rc1ok" 'the exit status and the RESULT line disagree'

  # -- MODE: the selection is an ARGUMENT, never the environment ---------------------------------------------
  # Decoys are exported first (the option's would-be variable names and the function's own loop variables); an
  # env-reading mutant answers `file /decoy` on the first case. A stray or doubled --from-output is an error.
  _mo_is() {  # <want> args... : _vs_from_mode must answer exactly <want>
    _mo_want=$1; shift
    _mo_got=$(_vs_from_mode "$@")
    [ "$_mo_got" = "$_mo_want" ] || _vs_die "MODE: _vs_from_mode $* answered '$_mo_got', want '$_mo_want'"
  }
  (
    export VERIFY_FROM_OUTPUT=/decoy FROM_OUTPUT=/decoy _vm_n=1 _vm_path=/decoy _vm_prev=--from-output _vm_a=--from-output
    _mo_is nested --selftest
    _mo_is 'file /p' --selftest --from-output /p
    _mo_is error --selftest --from-output
    _mo_is error --require --from-output /p
    _mo_is error --selftest --from-output /p --from-output /q
  ) || exit 1
  # The script maps `error` to exit 2 BEFORE the aggregate: one cheap child run, in a one-commit temp repo with no
  # conformance/ directory, so even a mutant that ignored the flag fails every row at once instead of running minutes.
  mkdir -p "$_vsd/repo/conformance"; cp "$_SELF" "$_vsd/repo/conformance/verify.sh"
  ( cd "$_vsd/repo" && git init -q . && git -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m t ) >/dev/null 2>&1 || _vs_die "MODE: no fixture repo for the child runs"
  _vs_child() {  # <env-assignment-or-empty> args... : the temp repo's copy, a scrubbed environment; sets _vc_rc and _vc_out
    _vc_env=$1; shift
    if [ -n "$_vc_env" ]; then
      _vc_out=$(cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS -u VERIFY_SELFTEST_REGISTRY -u VERIFY_CLASSIFIER -u VERIFY_SKIP_PREFLIGHT "$_vc_env" sh "$_vsd/repo/conformance/verify.sh" "$@" 2>&1) && _vc_rc=0 || _vc_rc=$?
    else
      _vc_out=$(cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS -u VERIFY_SELFTEST_REGISTRY -u VERIFY_CLASSIFIER -u VERIFY_SKIP_PREFLIGHT sh "$_vsd/repo/conformance/verify.sh" "$@" 2>&1) && _vc_rc=0 || _vc_rc=$?
    fi
  }
  _vs_child '' --require --from-output /p
  [ "$_vc_rc" = 2 ] || _vs_die "MODE: a stray --from-output (no --selftest as the first word) exited $_vc_rc, not 2 — verify.sh --require --from-output F would run the aggregate and grade nothing"
  _vs_child '' --selftest --from-output
  [ "$_vc_rc" = 2 ] || _vs_die "MODE: --selftest --from-output with no value exited $_vc_rc, not 2 — it must never fall back to the nested run"
  _vs_child '' --require --output-file
  [ "$_vc_rc" = 2 ] || _vs_die "WRITER: --output-file with no value exited $_vc_rc, not 2"
  _vs_child '' --require --output-file "$_vsd/a" --output-file "$_vsd/b"
  [ "$_vc_rc" = 2 ] || _vs_die "WRITER: --output-file given twice exited $_vc_rc, not 2"
  _vs_child '' --selftest --output-file "$_vsd/a"
  [ "$_vc_rc" = 2 ] || _vs_die "WRITER: --output-file together with --selftest exited $_vc_rc, not 2"
  # The first word LEFT after the pair is stripped decides it (review L2/m2), so the pair may come first. A mutant that
  # reads the original first word would run a recorded SELFTEST here: this leg then recurses or exits non-2 and dies.
  # The child is a copy whose --selftest block is replaced by `exit 0`: a mutant that lets the recorded selftest
  # through then exits 0 here and dies on this assertion, instead of recursing into these very legs.
  awk '{ print } $0 == "if [ \"${1:-}\" = \"--selftest\" ]; then" { print "  echo SELFTEST-STUB; exit 0" }' "$_SELF" > "$_vsd/repo/conformance/verify-stub.sh"
  _vc_out=$(cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS sh "$_vsd/repo/conformance/verify-stub.sh" --output-file "$_vsd/a" --selftest 2>&1) && _vc_rc=0 || _vc_rc=$?
  [ "$_vc_rc" = 2 ] || _vs_die "WRITER: --output-file F --selftest (pair first) exited $_vc_rc, not 2 — a recorded selftest must be refused whichever order the words come in"

  # -- WRITER-REFUSAL: the writer will not record a run it cannot vouch for ----------------------------------------
  # A sourced replacement registry runs in-process and can print RESULT: OK and exit 0 before the footer's taint,
  # so the record's grammar alone cannot refuse it: the WRITER does, before anything runs, one leg per variable.
  printf '%s\n' 'check control stub true' > "$_vsd/registry.sh"
  printf '#!/bin/sh\necho ordinary\n' > "$_vsd/classifier.sh"
  for _wr_var in VERIFY_SELFTEST_REGISTRY VERIFY_CLASSIFIER VERIFY_SKIP_PREFLIGHT; do
    case "$_wr_var" in
      VERIFY_SELFTEST_REGISTRY) _wr_val="$_vsd/registry.sh" ;;
      VERIFY_CLASSIFIER) _wr_val="$_vsd/classifier.sh" ;;
      *) _wr_val=1 ;;
    esac
    _vs_child "$_wr_var=$_wr_val" --require --output-file "$_vsd/rec-$_wr_var"
    [ "$_vc_rc" = 2 ] || _vs_die "WRITER-REFUSAL($_wr_var): exited $_vc_rc, not 2"
    printf '%s\n' "$_vc_out" | grep -q "^verify: REFUSED.*--output-file.*$_wr_var" || _vs_die "WRITER-REFUSAL($_wr_var): no 'verify: REFUSED' line naming --output-file and the variable" "output was:" "$_vc_out"
    if printf '%s\n' "$_vc_out" | grep -q 'Conformance verification'; then _vs_die "WRITER-REFUSAL($_wr_var): the aggregate STARTED — the refusal must come before anything runs"; fi
    [ -z "$(find "$_vsd" -name "rec-$_wr_var*" -o -name '.verify-rec.*')" ] || _vs_die "WRITER-REFUSAL($_wr_var): a file was written at the record path (or a staging file left) although the writer refused"
  done

  # -- LOAD-RECORD: a refused record reds with the reason and NEVER falls back to the nested run ----------------
  # (The glue is a function so this leg can drive it; a child `--selftest --from-output` run would recurse into
  # these very legs.) A missing path and an empty file, then the well-formed record from the FROM-OUTPUT leg
  # accepted only when the live values match: here it is refused as stale, which proves the live values are handed over.
  # TMPDIR points at an empty directory, so the reader's private copy of the record (review L3) is observable: it
  # must be gone again after the call, on the refusal path too.
  mkdir "$_vsd/tmp"
  for _lr_p in "$_vsd/none" "$_vsd/empty" "$_vsd/good"; do
    if _lr_o=$( TMPDIR="$_vsd/tmp"; export TMPDIR; _vs_load_record "$_lr_p" ); then _vs_die "LOAD-RECORD: $_lr_p was accepted"; fi
    case "$_lr_o" in
      "verify --selftest: FAIL (from-output: "*) ;;
      *) _vs_die "LOAD-RECORD: the refusal of $_lr_p did not print the FAIL line" "got: $_lr_o" ;;
    esac
    [ -z "$(ls -A "$_vsd/tmp")" ] || _vs_die "LOAD-RECORD: the reader left its private copy of the record behind after refusing $_lr_p"
  done
  # And the copy is what is graded: a refused record from the good file proves a copy WAS taken and then checked.
  ( TMPDIR="$_vsd/tmp"; export TMPDIR; _vs_load_record "$_vsd/good" ) | grep -q 'stale: written at another commit' || _vs_die "LOAD-RECORD: the good fixture was not refused as stale against the live head"

  # -- WRITER-RECORD: the recording run keeps the child's exit status and writes a record the reader ACCEPTS ----
  # In the temp repo (no conformance/ directory) the aggregate fails every row at once, so the child's status is
  # non-zero and known: the recorded run must exit with EXACTLY that status, and its record must pass the pure
  # check against the live values. Without this leg a writer that swallowed the status, or wrote a record the
  # reader refuses, would be caught only by CI's first live run.
  _vs_child '' --require
  _wp_rc=$_vc_rc
  _vs_child '' --require --output-file "$_vsd/rec-live"
  [ "$_vc_rc" = "$_wp_rc" ] || _vs_die "WRITER-RECORD: the recorded run exited $_vc_rc, the plain run $_wp_rc — the writer must pass the child's status through exactly"
  [ -f "$_vsd/rec-live" ] || _vs_die "WRITER-RECORD: no record was written"
  _wp_hd=$(git -C "$_vsd/repo" rev-parse HEAD)
  _wp_sf=$(cksum < "$_vsd/repo/conformance/verify.sh" | tr ' ' '-')
  _wp_dt=$(git -C "$_vsd/repo" status --porcelain --untracked-files=all | cksum | tr ' ' '-')
  _wp_why=$(_vs_record_check "$_vsd/rec-live" "$_wp_hd" "$_wp_sf" "$_wp_dt") || _vs_die "WRITER-RECORD: the writer's own record was REFUSED by the reader ($_wp_why)"
  grep -q "^verify-output-end: v1 rc=$_wp_rc " "$_vsd/rec-live" || _vs_die "WRITER-RECORD: the trailer does not carry the child's status ($_wp_rc)"
  [ -z "$(find "$_vsd" -name '.verify-rec.*')" ] || _vs_die "WRITER-RECORD: the writer left a .verify-rec.* capture or staging file behind"
  if sed -n 1p "$_vsd/rec-live" | grep -q ' shard='; then _vs_die "WRITER-RECORD: a plain recorded run carries a shard= field — a full run would read as a shard record"; fi

  # ── SM (SWAS-1008 slice 4) — `--kit-selftests-by-manifest`: design 3.3 and 5, errata E5 E6 E7 E19 E27 E35 E37 E43; controls C6-C9, B1, M1, M2 ──────────
  # Each cell is a function over a SOURCE script that builds a fresh git work tree around a COPY of it, a stub map, a stub release manifest and a
  # stub registry (the existing VERIFY_SELFTEST_REGISTRY seam), and runs the copy. The same cell runs on the shipped file (must pass) and on a MUTANT
  # of it (must fail): a cell no mutant can redden is vacuous. Mutants select their line by its `# SM:<tag>` end-of-line tag. The legs sit here, before
  # the nested aggregate, so a red cell shows in seconds. Nothing in the real map carries an `@hermetic` line yet, so the fixture map does.
  _sm_hash() {  # <file> -> its sha256 (the hasher the mode itself would pick), or nothing
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1" 2>/dev/null | cut -d' ' -f1
    elif command -v sha256sum >/dev/null 2>&1; then sha256sum -- "$1" 2>/dev/null | cut -d' ' -f1
    fi
  }
  _sm_c=0123456789abcdef0123456789abcdef01234567
  _sm_c2=fedcba9876543210fedcba9876543210fedcba98
  _sm_paths='a/one.txt a/two.txt b/x.txt b/y.txt c/one.txt d/real.conf d/stamp.conf conformance/selftest-inputs.tsv conformance/verify.sh'
  _sm_nl='
'
  _sm_tab=$(printf '\t')
  _sm_why=""; _sm_o=""; _sm_rc=0
  _sm_git() { _smg=$1; shift; git -C "$_smg" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
  _sm_mfst() {  # <dir> <header-commit> : the release manifest of the mapped files as they are on disk NOW (the release's bytes)
    {
      printf '# kit-release v1.2.3 %s\n' "$2"
      for _smp in $_sm_paths; do printf '%s  %s\n' "$(_sm_hash "$1/$_smp")" "$_smp"; done
    } > "$1/conformance/kit-release.sha256"
  }
  _sm_mk() {  # <verify-source> <dir> [kit] : a committed work tree around a copy of <verify-source>; rowa, rowb are @hermetic, rowc is mapped WITHOUT @hermetic
    _smd=$2
    rm -rf "$_smd"; mkdir -p "$_smd/conformance" "$_smd/a" "$_smd/b" "$_smd/c" "$_smd/d" || return 1
    cp "$1" "$_smd/conformance/verify.sh" || return 1
    printf 'one\n' > "$_smd/a/one.txt"; printf 'two\n' > "$_smd/a/two.txt"; printf 'x\n' > "$_smd/b/x.txt"; printf 'y\n' > "$_smd/b/y.txt"; printf 'c1\n' > "$_smd/c/one.txt"
    printf 'r\n' > "$_smd/d/real.conf"; printf 's\n' > "$_smd/d/stamp.conf"
    # rowd is agent-autonomy's shape (E9): a glob and one exact `!` exclusion (an incept-stamped file); rowa names that very file, so the exclusion must stay rowd's alone
    printf '%s\n' '# stub map' "@all${_sm_tab}conformance/selftest-inputs.tsv" "@all${_sm_tab}conformance/verify.sh" \
      "rowa${_sm_tab}a/one.txt" "rowa${_sm_tab}a/two.txt" "rowa${_sm_tab}d/stamp.conf" "rowa${_sm_tab}@hermetic${_sm_tab}docs/reviews/stub.md" \
      "rowb${_sm_tab}b/*.txt" "rowb${_sm_tab}@hermetic${_sm_tab}docs/reviews/stub.md" \
      "rowc${_sm_tab}c/one.txt" \
      "rowd${_sm_tab}d/*.conf" "rowd${_sm_tab}!d/stamp.conf" "rowd${_sm_tab}@hermetic${_sm_tab}docs/reviews/stub.md" > "$_smd/conformance/selftest-inputs.tsv"
    printf 'commit %s\nversion 1.2.3\n' "$_sm_c" > "$_smd/.kit-source"
    _sm_mfst "$_smd" "$_sm_c"
    if [ "${3:-}" = kit ]; then mkdir -p "$_smd/docs" && : > "$_smd/docs/ROADMAP-KIT.md" || return 1; fi
    _sm_git "$_smd" init -q && _sm_git "$_smd" add -A && _sm_git "$_smd" commit -q -m t
  }
  printf '#!/bin/sh\necho "OK: stub verified"\nexit 0\n' > "$_vsd/sm-pass.sh"
  printf '%s\n' "check control rowa --kitselftest sh $_vsd/sm-pass.sh" "check control rowb --kitselftest sh $_vsd/sm-pass.sh" \
    "check control rowc --kitselftest sh $_vsd/sm-pass.sh" "check control rowd --kitselftest sh $_vsd/sm-pass.sh" "check control plain sh $_vsd/sm-pass.sh" > "$_vsd/sm.registry"
  _sm_sh=$(command -v sh)
  _sm_run() {  # <dir> [args...] : the fixture's verify.sh under the stub registry (rc and the output are kept)
    _smr=$1; shift
    _sm_o=$( cd "$_smr" && env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_vsd/sm.registry" "$_sm_sh" "$_smr/conformance/verify.sh" "$@" 2>&1 ) && _sm_rc=0 || _sm_rc=$?
  }
  _sm_is() { printf '%s\n' "$_sm_o" | grep -Eq "\\[control\\] +$1 +$2\$"; }
  _sm_exp() {  # <rowa> <rowb> <rowc> [rowd] : each row's verdict (PASS = it ran, N-A = shown proven); the plain row always runs. rowd defaults to PASS when rowa and rowb both ran, else N-A
    _sme_d=${4:-N-A}; if [ -z "${4:-}" ] && [ "$1" = PASS ] && [ "$2" = PASS ]; then _sme_d=PASS; fi
    _sm_is rowa "$1" || { _sm_why="rowa is not $1"; return 1; }
    _sm_is rowb "$2" || { _sm_why="rowb is not $2"; return 1; }
    _sm_is rowc "$3" || { _sm_why="rowc is not $3"; return 1; }
    _sm_is rowd "$_sme_d" || { _sm_why="rowd is not $_sme_d"; return 1; }
    _sm_is plain PASS || { _sm_why="the plain row stopped running"; return 1; }
    if printf '%s\n' "$_sm_o" | grep -e '^kit selftests ' -e '^edited kit files: ' | grep -qi 'passed'; then _sm_why="a notice says 'passed'"; return 1; fi
  }
  _sm_note() { printf '%s\n' "$_sm_o" | grep -e '^kit selftests ' -e '^edited kit files: ' | grep -qF -e "$1" || { _sm_why="the notice lacks: $1"; return 1; }; }
  _sm_lst() { printf '%s\n' "$2" > "$_vsd/sm-$1.lst"; }   # <name> <content>
  _sm_all_run() { _sm_exp PASS PASS PASS; }   # every eligible row ran
  _sm_nohash_bin() {  # <dir> : links the first runnable regular file of each command name on PATH, except the two hashers (E20)
    mkdir -p "$1" || return 1
    printf '%s\n' "$PATH" | tr ':' '\n' | while read -r _smb_d; do
      [ -d "$_smb_d" ] || continue
      for _smb_f in "$_smb_d"/*; do
        _smb_n=${_smb_f##*/}
        case "$_smb_n" in shasum|sha256sum) continue ;; esac
        { [ -f "$_smb_f" ] && [ -x "$_smb_f" ]; } || continue   # E20: link only what PATH lookup would run # SM:nh
        [ -e "$1/$_smb_n" ] || ln -s "$_smb_f" "$1/$_smb_n" 2>/dev/null || true
      done
    done
  }
  _sm_c0() {  # the anchor: a pristine tree on a scheduled run. rowa and rowb are N-A by manifest; rowc has map lines but NO @hermetic line, so it runs (E5, B1)
    _sm_mk "$1" "$_vsd/sm0" || { _sm_why="no tree"; return 1; }
    rm -f "$_vsd/sm0.sum"
    _sm_run "$_vsd/sm0" --kit-selftests-by-manifest --event schedule --summary-file "$_vsd/sm0.sum"
    _sm_exp N-A N-A PASS || return 1
    _sm_note "kit selftests proven by release v1.2.3 (manifest sha256 $(_sm_hash "$_vsd/sm0/conformance/kit-release.sha256")): 3 rows proven, not re-run." || return 1
    grep -qF 'proven by release v1.2.3' "$_vsd/sm0.sum" 2>/dev/null || { _sm_why="--summary-file did not get the notice"; return 1; }
  }
  _sm_c6() {  # one changed byte in one mapped file runs exactly the rows that map it, and the notice names the file
    _sm_mk "$1" "$_vsd/sm6" || { _sm_why="no tree"; return 1; }
    printf 'one!\n' > "$_vsd/sm6/a/one.txt"
    _sm_run "$_vsd/sm6" --kit-selftests-by-manifest --event schedule
    _sm_exp PASS N-A PASS || return 1
    _sm_note 'edited kit files: a/one.txt — these rows run: rowa' || return 1
  }
  _sm_hdr() {  # C7: a header that disagrees with .kit-source runs every eligible row
    _sm_mk "$1" "$_vsd/sm7h" || { _sm_why="no tree"; return 1; }
    _sm_mfst "$_vsd/sm7h" "$_sm_c2"
    _sm_run "$_vsd/sm7h" --kit-selftests-by-manifest --event schedule
    _sm_all_run || return 1
    _sm_note 'disagrees with .kit-source' || return 1
  }
  _sm_lnk() {  # C7 (E19): a symlink at a mapped path to an identical copy is never a match
    _sm_mk "$1" "$_vsd/sm7l" || { _sm_why="no tree"; return 1; }
    cp "$_vsd/sm7l/a/two.txt" "$_vsd/sm7l/a/two.copy"; rm "$_vsd/sm7l/a/two.txt"; ln -s two.copy "$_vsd/sm7l/a/two.txt"
    _sm_git "$_vsd/sm7l" add -A
    _sm_run "$_vsd/sm7l" --kit-selftests-by-manifest --event schedule
    _sm_exp PASS N-A PASS || return 1
    _sm_note 'edited kit files: a/two.txt' || return 1
  }
  _sm_all() {  # C7: an @all path edited runs every eligible row
    _sm_mk "$1" "$_vsd/sm7a" || { _sm_why="no tree"; return 1; }
    printf '# an edit\n' >> "$_vsd/sm7a/conformance/verify.sh"
    _sm_run "$_vsd/sm7a" --kit-selftests-by-manifest --event schedule
    _sm_all_run || return 1
    _sm_note 'conformance/verify.sh' || return 1
  }
  _sm_m2() {  # M2 (E7): the map is digest-checked: a map edited to drop one row's line, the manifest unchanged, runs every eligible row
    _sm_mk "$1" "$_vsd/sm7m" || { _sm_why="no tree"; return 1; }
    grep -v "^rowa${_sm_tab}a/one.txt\$" "$_vsd/sm7m/conformance/selftest-inputs.tsv" > "$_vsd/sm7m.map"
    cp "$_vsd/sm7m.map" "$_vsd/sm7m/conformance/selftest-inputs.tsv"
    _sm_run "$_vsd/sm7m" --kit-selftests-by-manifest --event schedule
    _sm_all_run || return 1
  }
  _sm_c7() {  # C7: no manifest · no hasher · a malformed header · a missing mapped file · an extra tracked file under a mapped glob
    _sm_mk "$1" "$_vsd/sm7a1" || { _sm_why="no tree"; return 1; }
    rm "$_vsd/sm7a1/conformance/kit-release.sha256"
    _sm_run "$_vsd/sm7a1" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="no manifest: $_sm_why"; return 1; }
    _sm_mk "$1" "$_vsd/sm7a2" || { _sm_why="no tree"; return 1; }
    _sm_nohash_bin "$_vsd/sm7a2.bin" || { _sm_why="no PATH copy"; return 1; }
    _sm_o=$( cd "$_vsd/sm7a2" && env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_vsd/sm.registry" PATH="$_vsd/sm7a2.bin" "$_sm_sh" "$_vsd/sm7a2/conformance/verify.sh" --kit-selftests-by-manifest --event schedule 2>&1 ) || true
    _sm_all_run || { _sm_why="no hasher: $_sm_why"; return 1; }
    _sm_note 'no shasum or sha256sum' || { _sm_why="$_sm_why; child notice: $(printf '%s\n' "$_sm_o" | grep -e '^kit selftests ' -e '^edited kit files: ' | tr '\n' '|' | tr -d '[:cntrl:]' | cut -c1-300); child tail: $(printf '%s\n' "$_sm_o" | tail -n 8 | tr '\n' '|' | tr -d '[:cntrl:]' | cut -c1-600); link dir: $(for _smd_n in mktemp tr awk sed grep cut cat sort rm; do if [ -f "$_vsd/sm7a2.bin/$_smd_n" ] && [ -x "$_vsd/sm7a2.bin/$_smd_n" ]; then printf '%s=ok ' "$_smd_n"; else printf '%s=BAD ' "$_smd_n"; fi; done)"; return 1; }   # E20-a: FAIL-branch text only
    _sm_mk "$1" "$_vsd/sm7a3" || { _sm_why="no tree"; return 1; }
    { printf '# kit-release vX\n'; sed 1d "$_vsd/sm7a3/conformance/kit-release.sha256"; } > "$_vsd/sm7a3.mf"
    cp "$_vsd/sm7a3.mf" "$_vsd/sm7a3/conformance/kit-release.sha256"
    _sm_run "$_vsd/sm7a3" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="malformed header: $_sm_why"; return 1; }
    _sm_mk "$1" "$_vsd/sm7a4" || { _sm_why="no tree"; return 1; }
    _sm_git "$_vsd/sm7a4" rm -q a/two.txt
    _sm_run "$_vsd/sm7a4" --kit-selftests-by-manifest --event schedule
    _sm_exp PASS N-A PASS || { _sm_why="a missing mapped file: $_sm_why"; return 1; }
    _sm_mk "$1" "$_vsd/sm7a5" || { _sm_why="no tree"; return 1; }
    printf 'z\n' > "$_vsd/sm7a5/b/z.txt"; _sm_git "$_vsd/sm7a5" add -A
    _sm_run "$_vsd/sm7a5" --kit-selftests-by-manifest --event schedule
    _sm_exp N-A PASS PASS || { _sm_why="an extra tracked file: $_sm_why"; return 1; }
    _sm_note 'edited kit files: b/z.txt' || return 1
  }
  _sm_nh() {  # E20: the no-hasher link dir skips what PATH lookup skips: a dangling link, a directory and a non-executable file earlier on PATH
    mkdir -p "$_vsd/smnh-a" || { _sm_why="no dir"; return 1; }
    ln -s "$_vsd/smnh-a/no-such-target" "$_vsd/smnh-a/mktemp" 2>/dev/null || true
    mkdir -p "$_vsd/smnh-a/sort"
    printf 'x\n' > "$_vsd/smnh-a/cut"; chmod 644 "$_vsd/smnh-a/cut"
    _smh_fn=$(sed -n '/^  _sm_nohash_bin() {/,/^  }$/p' "$1"); [ -n "$_smh_fn" ] || { _sm_why="no _sm_nohash_bin in $1"; return 1; }
    case "$_smh_fn" in *"$_sm_nl  }") ;; *) _sm_why="the extracted _sm_nohash_bin does not end at its closing brace"; return 1 ;; esac
    _smh_b=$(mktemp -d "$_vsd/smnh-bin.XXXXXX") || { _sm_why="no temporary directory"; return 1; }
    ( unset -f _sm_nohash_bin; eval "$_smh_fn" || exit 1; command -v _sm_nohash_bin >/dev/null || exit 1; PATH="$_vsd/smnh-a:$PATH"; _sm_nohash_bin "$_smh_b" ) || { _sm_why="no PATH copy (or the extracted _sm_nohash_bin did not load)"; return 1; }
    for _smh_n in mktemp sort cut; do
      { [ -f "$_smh_b/$_smh_n" ] && [ -x "$_smh_b/$_smh_n" ]; } || { _sm_why="the link dir's $_smh_n does not resolve to a runnable file"; return 1; }
    done
  }
  _sm_c8() {  # C8: the manifest-change rule
    _sm_mk "$1" "$_vsd/sm8" || { _sm_why="no tree"; return 1; }
    _sm_lst 8a 'conformance/kit-release.sha256'
    _sm_run "$_vsd/sm8" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-8a.lst"
    _sm_all_run || { _sm_why="the manifest named, .kit-source not: $_sm_why"; return 1; }
    _sm_note 'manifest changed without a kit update (.kit-source unchanged)' || return 1
    _sm_lst 8b 'conformance/kit-release.sha256
.kit-source'
    _sm_run "$_vsd/sm8" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-8b.lst"
    _sm_exp N-A N-A PASS || { _sm_why="both named: $_sm_why"; return 1; }
    _sm_note 'the manifest and .kit-source both changed' || return 1
    _sm_note 'release v1.2.3' || return 1
    _sm_lst 8c 'src/app.ts'
    _sm_run "$_vsd/sm8" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-8c.lst"
    _sm_exp N-A N-A PASS || { _sm_why="neither named: $_sm_why"; return 1; }
  }
  _sm_nolist() {  # E6: a pull request with no listing (a non-default base) runs everything
    _sm_mk "$1" "$_vsd/sm9a" || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm9a" --kit-selftests-by-manifest --event pull_request
    _sm_all_run || return 1
  }
  _sm_refused() {  # E6: the refused-diff sentinel runs everything
    _sm_mk "$1" "$_vsd/sm9b" || { _sm_why="no tree"; return 1; }
    _sm_lst 9b '.github/kit-listing-refused'
    _sm_run "$_vsd/sm9b" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-9b.lst"
    _sm_all_run || return 1
  }
  # SM-M1e (SWAS-1050 E19): an empty --changed listing: the manifest refuses it with its reason and every flagged row runs
  _sm_m1e() {
    _sm_mk "$1" "$_vsd/sm-m1e" || { _sm_why="no tree"; return 1; }
    : > "$_vsd/sm-m1e.lst"
    _sm_run "$_vsd/sm-m1e" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-m1e.lst"
    _sm_all_run || return 1
    _sm_note 'missing, empty or unreadable' || return 1
  }
  # SM-M1b (SWAS-1050 E19): a --changed listing holding a byte outside printable ASCII (a CR): refused with its reason, every flagged row runs
  _sm_m1b() {
    _sm_mk "$1" "$_vsd/sm-m1b" || { _sm_why="no tree"; return 1; }
    printf 'src/app.ts\r\n' > "$_vsd/sm-m1b.lst"
    _sm_run "$_vsd/sm-m1b" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-m1b.lst"
    _sm_all_run || return 1
    _sm_note 'a byte outside printable ASCII' || return 1
  }
  _sm_ev() {  # E6: a missing --event, and any event outside the table, run everything
    _sm_mk "$1" "$_vsd/sm9c" || { _sm_why="no tree"; return 1; }
    _sm_lst 9c 'src/app.ts'
    _sm_run "$_vsd/sm9c" --kit-selftests-by-manifest --changed "$_vsd/sm-9c.lst"
    _sm_all_run || { _sm_why="no --event, a listing: $_sm_why"; return 1; }
    _sm_run "$_vsd/sm9c" --kit-selftests-by-manifest
    _sm_all_run || { _sm_why="no --event, no listing: $_sm_why"; return 1; }
    _sm_run "$_vsd/sm9c" --kit-selftests-by-manifest --event workflow_dispatch --changed "$_vsd/sm-9c.lst"
    _sm_all_run || { _sm_why="another event: $_sm_why"; return 1; }
    _sm_run "$_vsd/sm9c" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-9c.none"
    _sm_all_run || { _sm_why="a listing that is given but missing: $_sm_why"; return 1; }
  }
  _sm_push() {  # E27, E35: a push with no listing runs everything unless --first-push says it is the first push of the default branch
    _sm_mk "$1" "$_vsd/sm9d" || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm9d" --kit-selftests-by-manifest --event push
    _sm_all_run || { _sm_why="a push with no listing and no --first-push: $_sm_why"; return 1; }
    _sm_run "$_vsd/sm9d" --kit-selftests-by-manifest --event push --first-push
    _sm_exp N-A N-A PASS || { _sm_why="a first push: $_sm_why"; return 1; }
    _sm_run "$_vsd/sm9d" --kit-selftests-by-manifest --event pull_request --first-push
    _sm_all_run || { _sm_why="--first-push on a pull request: $_sm_why"; return 1; }
  }
  _sm_fpath() {  # E35: a listing that holds the old marker path plus the manifest, and no .kit-source, is judged by the manifest-change rule: everything runs
    _sm_mk "$1" "$_vsd/sm9e" || { _sm_why="no tree"; return 1; }
    _sm_lst 9e 'conformance/kit-release.sha256
.github/kit-listing-first-push'
    _sm_run "$_vsd/sm9e" --kit-selftests-by-manifest --event push --changed "$_vsd/sm-9e.lst"
    _sm_all_run || return 1
  }
  _sm_fp2() {  # E35: --first-push together with a listing is a usage error (exit 2), before any row
    _sm_mk "$1" "$_vsd/sm9f" || { _sm_why="no tree"; return 1; }
    _sm_lst 9f 'src/app.ts'
    _sm_run "$_vsd/sm9f" --kit-selftests-by-manifest --event push --first-push --changed "$_vsd/sm-9f.lst"
    [ "$_sm_rc" = 2 ] || { _sm_why="exit $_sm_rc, not 2"; return 1; }
    printf '%s\n' "$_sm_o" | grep -q '^verify: usage error — --first-push cannot be combined with --changed' || { _sm_why="no usage-error line"; return 1; }
    if printf '%s\n' "$_sm_o" | grep -q '\[control\]'; then _sm_why="a row ran"; return 1; fi
  }
  _sm_kit() {  # C9: the flag on a kit tree is refused (exit 2) and not one row runs
    _sm_mk "$1" "$_vsd/sm10" kit || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm10" --kit-selftests-by-manifest --event schedule
    [ "$_sm_rc" = 2 ] || { _sm_why="exit $_sm_rc, not 2"; return 1; }
    printf '%s\n' "$_sm_o" | grep -q '^verify: --kit-selftests-by-manifest is refused on a kit tree' || { _sm_why="no refusal line"; return 1; }
    if printf '%s\n' "$_sm_o" | grep -q '\[control\]'; then _sm_why="a row ran on a kit tree under the flag"; return 1; fi
  }
  _sm_of() {  # C9: the flag with --output-file is a usage error (exit 2) and no record is written
    _sm_mk "$1" "$_vsd/sm11" || { _sm_why="no tree"; return 1; }
    rm -f "$_vsd/sm11.rec"
    _sm_run "$_vsd/sm11" --kit-selftests-by-manifest --event schedule --output-file "$_vsd/sm11.rec"
    [ "$_sm_rc" = 2 ] || { _sm_why="exit $_sm_rc, not 2"; return 1; }
    printf '%s\n' "$_sm_o" | grep -q '^verify: usage error — --kit-selftests-by-manifest cannot be combined with --output-file' || { _sm_why="no usage-error line"; return 1; }
    if [ -e "$_vsd/sm11.rec" ]; then _sm_why="a record was written"; return 1; fi
  }
  _sm_ovr() {  # --kit-selftests overrides the mode: every row runs and no by-manifest notice is printed
    _sm_mk "$1" "$_vsd/sm12" || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm12" --kit-selftests-by-manifest --event schedule --kit-selftests
    _sm_all_run || return 1
    if printf '%s\n' "$_sm_o" | grep -q '^kit selftests '; then _sm_why="a notice was printed although --kit-selftests overrode the mode"; return 1; fi
  }
  _sm_wins() {  # the mode wins over --kit-selftests-on-change: the old no-listing skip would N-A rowc, the mode keeps it running (no @hermetic line)
    _sm_mk "$1" "$_vsd/sm13" || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm13" --kit-selftests-on-change --kit-selftests-by-manifest --event schedule
    _sm_exp N-A N-A PASS || return 1
  }
  _sm_ex1() {  # E9: an edited file one row EXCLUDES (rowd's `!d/stamp.conf`) leaves rowd N-A, and still runs rowa, which maps that very file: the exclusion is rowd's alone
    _sm_mk "$1" "$_vsd/sm14a" || { _sm_why="no tree"; return 1; }
    printf 's!\n' > "$_vsd/sm14a/d/stamp.conf"
    _sm_run "$_vsd/sm14a" --kit-selftests-by-manifest --event schedule
    _sm_exp PASS N-A PASS N-A || return 1
    _sm_note 'edited kit files: d/stamp.conf — these rows run: rowa' || return 1
  }
  _sm_ex2() {  # E9: an extra tracked file under rowd's glob (d/foo.conf) runs rowd, and the notice names it
    _sm_mk "$1" "$_vsd/sm14b" || { _sm_why="no tree"; return 1; }
    printf 'f\n' > "$_vsd/sm14b/d/foo.conf"; _sm_git "$_vsd/sm14b" add -A
    _sm_run "$_vsd/sm14b" --kit-selftests-by-manifest --event schedule
    _sm_exp N-A N-A PASS PASS || return 1
    _sm_note 'edited kit files: d/foo.conf — these rows run: rowd' || return 1
  }
  _sm_nlname() {  # R1: a tracked path holding a newline is two lines to a text list, so the extra input under rowb's glob would go unseen: every eligible row runs
    _sm_mk "$1" "$_vsd/sm15" || { _sm_why="no tree"; return 1; }
    : > "$_vsd/sm15/b/z${_sm_nl}.txt"; _sm_git "$_vsd/sm15" add -A
    _sm_run "$_vsd/sm15" --kit-selftests-by-manifest --event schedule
    _sm_all_run || return 1
    _sm_note 'newline' || return 1
  }
  _sm_self() {  # S1: a map without the @all lines for itself and for verify.sh, the manifest unchanged, cannot be trusted to say what to check: every eligible row runs
    _sm_mk "$1" "$_vsd/sm16" || { _sm_why="no tree"; return 1; }
    grep -v "^@all${_sm_tab}conformance/selftest-inputs.tsv\$" "$_vsd/sm16/conformance/selftest-inputs.tsv" > "$_vsd/sm16.map"
    cp "$_vsd/sm16.map" "$_vsd/sm16/conformance/selftest-inputs.tsv"
    _sm_run "$_vsd/sm16" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="no self line for the map: $_sm_why"; return 1; }
    _sm_mk "$1" "$_vsd/sm16b" || { _sm_why="no tree"; return 1; }
    grep -v "^@all${_sm_tab}conformance/verify.sh\$" "$_vsd/sm16b/conformance/selftest-inputs.tsv" > "$_vsd/sm16b.map"
    cp "$_vsd/sm16b.map" "$_vsd/sm16b/conformance/selftest-inputs.tsv"
    _sm_mfst "$_vsd/sm16b" "$_sm_c"   # the manifest agrees with the edited map, so the map's own @all digest holds and only the verify.sh half of SM:self can force the run
    _sm_run "$_vsd/sm16b" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="no @all line for verify.sh: $_sm_why"; return 1; }
    _sm_note "has no '@all' line" || return 1
  }
  _sm_c8n() {  # R3: no row is eligible (no @hermetic line), the manifest valid, a kit update in the listing: it never says "proven by release"; it says 0 rows and prints the accept line
    _sm_mk "$1" "$_vsd/sm17" || { _sm_why="no tree"; return 1; }
    grep -v "@hermetic" "$_vsd/sm17/conformance/selftest-inputs.tsv" > "$_vsd/sm17.map"
    cp "$_vsd/sm17.map" "$_vsd/sm17/conformance/selftest-inputs.tsv"; _sm_mfst "$_vsd/sm17" "$_sm_c"
    _sm_lst 17 'conformance/kit-release.sha256
.kit-source'
    _sm_run "$_vsd/sm17" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-17.lst"
    _sm_all_run || return 1
    if printf '%s\n' "$_sm_o" | grep -q '^kit selftests proven by release'; then _sm_why="the notice says 'proven by release' for 0 rows"; return 1; fi
    _sm_note 'kit selftests by manifest: 0 rows not re-run' || return 1
    _sm_note 'the manifest and .kit-source both changed' || return 1
  }
  # SWAS-1050 S2 (design 5, E48 verify side): the `?<path>` required-absent line and the body sha256 of the manifest. A map edit re-derives the manifest (the map is an @all input).
  _sm_rqmk() {  # <verify-source> <dir> <row> <path> : a tree whose map also carries '<row><TAB>?<path>'
    _sm_mk "$1" "$2" || return 1
    printf '%s\n' "$3${_sm_tab}?$4" >> "$2/conformance/selftest-inputs.tsv" || return 1
    _sm_mfst "$2" "$_sm_c"
  }
  _sm_refusal() {  # <label> : the last _sm_run met the by-manifest kit-tree refusal (SM:kit, not the shorter E2:kit one): before the aggregate, so no header, no row, no notice (E1)
    printf '%s\n' "$_sm_o" | grep -qF -e '--kit-selftests-by-manifest is refused on a kit tree' || { _sm_why="$1: no by-manifest kit-tree refusal"; return 1; }
    if printf '%s\n' "$_sm_o" | grep -q 'Conformance verification'; then _sm_why="$1: the aggregate started"; return 1; fi
    if printf '%s\n' "$_sm_o" | grep -q -e '\[control\]' -e '^kit selftests '; then _sm_why="$1: a row or a notice appeared"; return 1; fi
    [ "$_sm_rc" = 2 ] || { _sm_why="$1: exit $_sm_rc, not 2"; return 1; }
  }
  _sm_ra1() {  # RA1: a required-absent path planted as a regular file runs the row that names it, and the notice names the row and the path
    for _smq in conformance/ci-gate-state.sh conformance/adopter-census.sh docs/ROADMAP-KIT.md; do
      _sm_rqmk "$1" "$_vsd/sm20" rowb "$_smq" || { _sm_why="no tree"; return 1; }
      mkdir -p "$_vsd/sm20/${_smq%/*}"; printf 'x\n' > "$_vsd/sm20/$_smq"; _sm_git "$_vsd/sm20" add -A
      _sm_run "$_vsd/sm20" --kit-selftests-by-manifest --event schedule
      if [ "$_smq" = docs/ROADMAP-KIT.md ]; then _sm_refusal "$_smq planted" || return 1; continue; fi   # E1: a regular file here is the kit-tree marker
      _sm_exp N-A PASS PASS N-A || { _sm_why="$_smq planted: $_sm_why"; return 1; }
      _sm_note 'present: required absent for rowb' || return 1
      _sm_note "$_smq" || return 1
    done
  }
  _sm_ra2() {  # RA2: each of RA1's three paths as a dangling symlink, a directory and an untracked file also runs the row (any type, tracked or not); a regular-file docs/ROADMAP-KIT.md meets the refusal (E1 item 3)
    for _smq in conformance/ci-gate-state.sh conformance/adopter-census.sh docs/ROADMAP-KIT.md; do
      for _smv in link dir file; do
        _sm_rqmk "$1" "$_vsd/sm21" rowb "$_smq" || { _sm_why="no tree"; return 1; }
        mkdir -p "$_vsd/sm21/${_smq%/*}"
        case "$_smv" in
          link) ln -s no-such-target "$_vsd/sm21/$_smq" ;;
          dir) mkdir "$_vsd/sm21/$_smq" ;;
          *) printf 'x\n' > "$_vsd/sm21/$_smq" ;;
        esac
        _sm_run "$_vsd/sm21" --kit-selftests-by-manifest --event schedule
        if [ "$_smq" = docs/ROADMAP-KIT.md ] && [ "$_smv" = file ]; then _sm_refusal "$_smq as a $_smv" || return 1; continue; fi
        _sm_exp N-A PASS PASS N-A || { _sm_why="$_smq as a $_smv: $_sm_why"; return 1; }
        _sm_note 'present: required absent for rowb' || return 1
        _sm_note "$_smq" || return 1
      done
    done
  }
  _sm_ra3() {  # RA3: the liveness anchor: the path absent and the inputs matching, the row stays N-A and the notice names no required-absent path
    _sm_rqmk "$1" "$_vsd/sm22" rowb conformance/ci-gate-state.sh || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm22" --kit-selftests-by-manifest --event schedule
    _sm_exp N-A N-A PASS || return 1
    if printf '%s\n' "$_sm_o" | grep -q 'required absent'; then _sm_why="the notice names a required-absent path although none is present"; return 1; fi
  }
  _sm_ra4() {  # RA4: a `?` glob and a `?` on @all are lines this mode does not read (every row runs); a `?` path that is also a manifest line runs its row
    _sm_rqmk "$1" "$_vsd/sm23a" rowd 'd/*.conf' || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm23a" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="a ? glob: $_sm_why"; return 1; }
    _sm_note 'holds a line this mode does not read' || return 1
    _sm_rqmk "$1" "$_vsd/sm23b" @all conformance/ci-gate-state.sh || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/sm23b" --kit-selftests-by-manifest --event schedule
    _sm_all_run || { _sm_why="a ? on @all: $_sm_why"; return 1; }
    _sm_note 'holds a line this mode does not read' || return 1
    _sm_rqmk "$1" "$_vsd/sm23c" rowb a/one.txt || { _sm_why="no tree"; return 1; }
    _sm_git "$_vsd/sm23c" rm -q a/one.txt   # a/one.txt is absent from disk but is a manifest line: rowb must run all the same
    _sm_run "$_vsd/sm23c" --kit-selftests-by-manifest --event schedule
    _sm_exp PASS PASS PASS N-A || { _sm_why="a ? path that is a manifest line: $_sm_why"; return 1; }
    _sm_note 'present: required absent for rowb' || return 1
  }
  _sm_body() {  # BODY: the notice carries the sha256 of the manifest from line 2 on (the same in a mirror's re-export), and the whole-file sha256 is unchanged
    _sm_mk "$1" "$_vsd/sm24" || { _sm_why="no tree"; return 1; }
    _smy_f="$_vsd/sm24/conformance/kit-release.sha256"
    sed 1d "$_smy_f" > "$_vsd/sm24.body"
    _smy_b=$(_sm_hash "$_vsd/sm24.body"); _smy_w=$(_sm_hash "$_smy_f")
    if [ -z "$_smy_b" ] || [ "$_smy_b" = "$_smy_w" ]; then _sm_why="the fixture's body sha256 is empty or equals the whole-file sha256 (the cell would be vacuous)"; return 1; fi
    _sm_run "$_vsd/sm24" --kit-selftests-by-manifest --event schedule
    _sm_exp N-A N-A PASS || return 1
    _sm_note "(manifest sha256 $_smy_w): 3 rows proven, not re-run." || return 1
    _sm_note "manifest body sha256 $_smy_b" || return 1
  }
  # the sourced-file census (E37, E43): every file verify.sh sources carries an `@all` map line; `. "$VAR"` is resolved or fails closed
  _sm_census() {  # <verify-file> <map-file> : every reason it finds, one per line; rc 0 when none
    _smc_f=$1; _smc_m=$2; _smc_w=""
    sed '/^if \[ "\${1:-}" = "--selftest" \]/,/^fi$/d' "$_smc_f" | awk '/^[ \t]*#/ { next } { print }' > "$_vsd/smc.text" || { echo "the text of $_smc_f could not be read"; return 1; }
    awk '
      { s = $0
        while (match(s, /(^|[;&|({]|then|do|else)[ \t]*(\.|source)[ \t]+[^ \t;&|)]+/)) {
          t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
          sub(/^(then|do|else)/, "", t); sub(/^[;&|({ \t]+/, "", t); sub(/^(\.|source)[ \t]+/, "", t); gsub(/"/, "", t)
          if (t ~ /^[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?$/) { gsub(/[${}]/, "", t); print "VAR\t" t }
          else if (t ~ /^[A-Za-z0-9._\/-]+$/) print "LIT\t" t
          else print "ODD\t" t
        } }' "$_vsd/smc.text" > "$_vsd/smc.src" || { echo "the sourced-file scan failed"; return 1; }
    [ -s "$_vsd/smc.src" ] || _smc_w="$_smc_w
no source line was found in $_smc_f (the scan is vacuous)"
    while IFS="$_sm_tab" read -r _smc_k _smc_v; do
      _smc_p=""
      case "$_smc_k" in
        LIT) _smc_p=${_smc_v#./} ;;
        VAR)
          if [ "$_smc_v" = VERIFY_SELFTEST_REGISTRY ]; then continue; fi   # the test seam: refused outright under CI, so no adopter run reads it
          _smc_r=$(awk -v n="$_smc_v" '
            { l = $0; sub(/^[ \t]+/, "", l) }
            index(l, n "=") == 1 || index(l, "; " n "=") > 0 || index(l, " " n "=") > 0 { cnt++; lit = l }
            END { pre = n "=\"$(dirname \"$0\")/"
                  if (cnt == 1 && index(lit, pre) == 1) { r = substr(lit, length(pre) + 1); if (r ~ /^[A-Za-z0-9._\/-]+"([ \t]*(#.*)?)$/) { sub(/".*$/, "", r); print r } } }' "$_vsd/smc.text") || _smc_r=""
          case "$_smc_r" in
            '') _smc_w="$_smc_w
a source line reads \$$_smc_v, which is not assigned once as $_smc_v=\"\$(dirname \"\$0\")/<path>\": it cannot be resolved" ;;
            *)
              _smc_q=${_smc_r#../}
              case "$_smc_q" in
                *..*) _smc_w="$_smc_w
\$$_smc_v resolves through a '..' that is not the leading one: $_smc_r" ;;
                *) if [ "$_smc_q" != "$_smc_r" ]; then _smc_p=$_smc_q; else _smc_p=conformance/$_smc_r; fi ;;
              esac ;;
          esac ;;
        *) _smc_w="$_smc_w
a source line this census cannot resolve: $_smc_v" ;;
      esac
      [ -z "$_smc_p" ] || grep -Fqx "@all${_sm_tab}$_smc_p" "$_smc_m" || _smc_w="$_smc_w
$_smc_p is sourced by $_smc_f and has no '@all' map line"
    done < "$_vsd/smc.src"
    [ -z "$_smc_w" ] && return 0
    printf '%s\n' "$_smc_w" | sed 1d
    return 1
  }
  _sm_cen() {  # the real file and the real map hold; <verify-source> <map-source>
    _sm_why=$(_sm_census "$1" "$2") || { _sm_why="red on the real file: $_sm_why"; return 1; }
  }
  _sm_cenmap() {  # E37 mutant target: the map without the @all line for scripts/fail-annotate.sh must red, and name it
    grep -v "^@all${_sm_tab}scripts/fail-annotate.sh\$" "$2" > "$_vsd/smc.map"
    cmp -s "$2" "$_vsd/smc.map" && { _sm_why="the map has no @all line for scripts/fail-annotate.sh to drop"; return 0; }
    if _sm_why=$(_sm_census "$1" "$_vsd/smc.map"); then _sm_why="the census stayed green without the @all line"; return 0; fi
    case "$_sm_why" in *'scripts/fail-annotate.sh is sourced'*) return 1 ;; esac
    _sm_why="red, but not for its reason: $_sm_why"; return 0
  }
  _sm_cenvar() {  # E43 mutant target: a source of a variable that is never assigned must red
    cp "$1" "$_vsd/smc.verify"; printf '. "$_SM_UNASSIGNED"\n' >> "$_vsd/smc.verify"
    if _sm_why=$(_sm_census "$_vsd/smc.verify" "$2"); then _sm_why="an unresolvable source line was accepted"; return 0; fi
    case "$_sm_why" in *'cannot be resolved'*) return 1 ;; esac
    _sm_why="red, but not for its reason: $_sm_why"; return 0
  }
  # R3-m1: the four kit-only markers the SI census keys on are still in scripts/incept.sh's KIT_INTERNAL_MARKERS, so that list stays the single source
  _sm_mark() {  # <incept-file> : the four names this file's SI census loops over are each in that one line's value
    _smk_l=$(awk -F"'" '/^KIT_INTERNAL_MARKERS=/ { n++; v = $2 } END { if (n == 1) print v }' "$1")
    [ -n "$_smk_l" ] || { _sm_why="$1 has no single KIT_INTERNAL_MARKERS line"; return 1; }
    _smk_n=$(awk 'index($0, "for _si" "_mk in ") { s = $0; sub(/^.*_mk in /, "", s); sub(/; do.*$/, "", s); print s }' "$_SELF")
    [ "$(printf '%s\n' "$_smk_n" | grep -c .)" = 1 ] || { _sm_why="this file has not exactly one census marker loop"; return 1; }
    [ "$(printf '%s\n' "$_smk_n" | tr ' ' '\n' | grep -c .)" = 4 ] || { _sm_why="the census marker loop does not name four markers"; return 1; }
    for _smk_m in $_smk_n; do
      case " $_smk_l " in *" $_smk_m "*) ;; *) _sm_why="$_smk_m is no longer in KIT_INTERNAL_MARKERS"; return 1 ;; esac
    done
  }
  _sm_markmut() {  # mutant target: incept's list without docs/ROADMAP-KIT.md must red
    sed 's# docs/ROADMAP-KIT.md##' "$1" > "$_vsd/sm-incept.mut"
    cmp -s "$1" "$_vsd/sm-incept.mut" && { _sm_why="the mutant changed nothing"; return 0; }
    if _sm_mark "$_vsd/sm-incept.mut"; then _sm_why="a dropped marker was not noticed"; return 0; fi
    return 1
  }
  # SWAS-1050 E11 (a)-(c): the HYBRID precedence, cells SM-HY1 to SM-HY7 and SM-HY4b with M94 to M102 (E11's M63 to M69b, renumbered by E12); E18 adds SM-HY8 (the map guard fails closed) with M290 to M293; E19 adds SM-M1e and SM-M1b (the empty and odd-byte listing legs) with M296 and M297. A stub classifier is the existing
  # VERIFY_CLASSIFIER seam, so every run here ends UNVERIFIED by the seam rule: each cell asserts the notice text and the N-A or run rows, never a 0 exit code.
  printf '#!/bin/sh\necho ordinary\nexit 0\n' > "$_vsd/sm-cls-ord.sh"
  printf '#!/bin/sh\necho sensitive\nexit 0\n' > "$_vsd/sm-cls-sens.sh"
  printf '#!/bin/sh\necho control-plane\nexit 0\n' > "$_vsd/sm-cls-cp.sh"
  printf '#!/bin/sh\necho ordinary\nexit 3\n' > "$_vsd/sm-cls-fail.sh"
  _sm_hyrun() {  # <dir> <stub name: ord|sens|cp|fail> [args...] : the fixture's verify.sh under the stub registry and that stub classifier (rc and the output are kept)
    _smh_d=$1; _smh_c="$_vsd/sm-cls-$2.sh"; shift 2
    _sm_o=$( cd "$_smh_d" && env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_vsd/sm.registry" VERIFY_CLASSIFIER="$_smh_c" "$_sm_sh" "$_smh_d/conformance/verify.sh" "$@" 2>&1 ) && _sm_rc=0 || _sm_rc=$?
  }
  _sm_hyskip() {  # <class word> <summary file> : the on-change branch decided: every --kitselftest row N-A, its notice on stdout and in the summary file, and none of the manifest's
    _sm_exp N-A N-A N-A N-A || return 1
    _sm_note "kit selftests skipped: the change touches no kit path and the classifier reads it $1 (the on-change rule)" || return 1
    if printf '%s\n' "$_sm_o" | grep -qe '^kit selftests proven by release' -e '^kit selftests by manifest' -e 'manifest body sha256'; then _sm_why="the manifest's notice printed beside the on-change skip"; return 1; fi
    grep -qF "the classifier reads it $1 (the on-change rule)" "$2" 2>/dev/null || { _sm_why="--summary-file did not get the on-change notice"; return 1; }
  }
  _sm_hyman() {  # the manifest branch decided: its notice shows, and the on-change one does not
    if printf '%s\n' "$_sm_o" | grep -q '^kit selftests skipped:'; then _sm_why="the on-change notice printed where the manifest should decide"; return 1; fi
    printf '%s\n' "$_sm_o" | grep -qe '^kit selftests proven by release' -e '^kit selftests by manifest' || { _sm_why="the manifest's notice did not print"; return 1; }
  }
  _sm_hy1() {  # SM-HY1: an app-only listing, the stub answering ordinary (and sensitive): every row is N-A by the on-change rule, and the manifest does not decide
    _sm_mk "$1" "$_vsd/smh1" || { _sm_why="no tree"; return 1; }
    _sm_lst h1 'src/app.ts'
    for _smh_w in ord:ordinary sens:sensitive; do
      rm -f "$_vsd/smh1.sum"
      _sm_hyrun "$_vsd/smh1" "${_smh_w%%:*}" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-h1.lst" --summary-file "$_vsd/smh1.sum"
      _sm_hyskip "${_smh_w#*:}" "$_vsd/smh1.sum" || return 1
    done
  }
  _sm_hy2() {  # SM-HY2: a floor path (.kit/dials.conf) in the listing, the stub answering ordinary: the manifest decides
    _sm_mk "$1" "$_vsd/smh2" || { _sm_why="no tree"; return 1; }
    _sm_lst h2 '.kit/dials.conf'
    _sm_hyrun "$_vsd/smh2" ord --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-h2.lst"
    _sm_exp N-A N-A PASS || return 1
    _sm_hyman || return 1
  }
  _sm_hy3() {  # SM-HY3: an ordinary-looking listing, the stub answering control-plane, and again exiting non-zero: the manifest decides
    _sm_mk "$1" "$_vsd/smh3" || { _sm_why="no tree"; return 1; }
    _sm_lst h3 'src/app.ts'
    for _smh_s in cp fail; do
      _sm_hyrun "$_vsd/smh3" "$_smh_s" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-h3.lst"
      _sm_exp N-A N-A PASS || { _sm_why="classifier stub $_smh_s: $_sm_why"; return 1; }
      _sm_hyman || { _sm_why="classifier stub $_smh_s: $_sm_why"; return 1; }
    done
  }
  _sm_hy4() {  # SM-HY4: a schedule with no listing, and a first push, each with the manifest flag alone and with both flags: the manifest decides, no no-listing rule skips a row
    _sm_mk "$1" "$_vsd/smh4" || { _sm_why="no tree"; return 1; }
    # shellcheck disable=SC2086  # $_smh_f is empty or one fixed flag, split on purpose
    for _smh_f in '' '--kit-selftests-on-change'; do
      _sm_hyrun "$_vsd/smh4" ord --kit-selftests-by-manifest $_smh_f --event schedule
      _sm_exp N-A N-A PASS || { _sm_why="schedule, flags '$_smh_f': $_sm_why"; return 1; }
      _sm_hyman || { _sm_why="schedule, flags '$_smh_f': $_sm_why"; return 1; }
      _sm_hyrun "$_vsd/smh4" ord --kit-selftests-by-manifest $_smh_f --event push --first-push
      _sm_exp N-A N-A PASS || { _sm_why="first push, flags '$_smh_f': $_sm_why"; return 1; }
      _sm_hyman || { _sm_why="first push, flags '$_smh_f': $_sm_why"; return 1; }
    done
  }
  _sm_hy4b() {  # SM-HY4b: both flags and an ordinary listing on a pull request: the on-change branch's skip holds
    _sm_mk "$1" "$_vsd/smh4b" || { _sm_why="no tree"; return 1; }
    _sm_lst h4b 'src/app.ts'
    rm -f "$_vsd/smh4b.sum"
    _sm_hyrun "$_vsd/smh4b" ord --kit-selftests-by-manifest --kit-selftests-on-change --event pull_request --changed "$_vsd/sm-h4b.lst" --summary-file "$_vsd/smh4b.sum"
    _sm_hyskip ordinary "$_vsd/smh4b.sum" || return 1
  }
  _sm_hy5() {  # SM-HY5 (a pin): --kit-selftests beside the manifest flag and an ordinary listing: every row runs, and no notice prints
    _sm_mk "$1" "$_vsd/smh5" || { _sm_why="no tree"; return 1; }
    _sm_lst h5 'src/app.ts'
    _sm_hyrun "$_vsd/smh5" ord --kit-selftests-by-manifest --kit-selftests --event pull_request --changed "$_vsd/sm-h5.lst"
    _sm_all_run || return 1
    if printf '%s\n' "$_sm_o" | grep -q '^kit selftests '; then _sm_why="a notice was printed although --kit-selftests overrode the mode"; return 1; fi
  }
  _sm_hy6() {  # SM-HY6: an ordinary listing, the stub answering ordinary, under a schedule and under a workflow_dispatch: the manifest's rule decides, so every row runs
    _sm_mk "$1" "$_vsd/smh6" || { _sm_why="no tree"; return 1; }
    _sm_lst h6 'src/app.ts'
    for _smh_e in schedule workflow_dispatch; do
      _sm_hyrun "$_vsd/smh6" ord --kit-selftests-by-manifest --event "$_smh_e" --changed "$_vsd/sm-h6.lst"
      _sm_all_run || { _sm_why="event $_smh_e: $_sm_why"; return 1; }
      if printf '%s\n' "$_sm_o" | grep -q '^kit selftests skipped:'; then _sm_why="event $_smh_e: the on-change notice printed"; return 1; fi
    done
  }
  _sm_hy7() {  # SM-HY7: the map guard. A map path outside the floor (templates/A11Y-SIGNOFF-TEMPLATE.md), the same prefixed and upper-case, and .kit-source: the manifest decides each time
    _sm_mk "$1" "$_vsd/smh7" || { _sm_why="no tree"; return 1; }
    printf '%s\n' "rowc${_sm_tab}templates/A11Y-SIGNOFF-TEMPLATE.md" >> "$_vsd/smh7/conformance/selftest-inputs.tsv" || { _sm_why="no map"; return 1; }
    _sm_mfst "$_vsd/smh7" "$_sm_c"
    for _smh_p in 'templates/A11Y-SIGNOFF-TEMPLATE.md' './TEMPLATES/A11Y-SIGNOFF-TEMPLATE.md' '.kit-source'; do
      _sm_lst h7 "$_smh_p"
      _sm_hyrun "$_vsd/smh7" ord --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-h7.lst"
      _sm_exp N-A N-A PASS || { _sm_why="listing $_smh_p: $_sm_why"; return 1; }
      _sm_hyman || { _sm_why="listing $_smh_p: $_sm_why"; return 1; }
    done
  }
  # SM-HY8 (SWAS-1050 E18): the map guard fails closed. A CRLF map, a symlinked map and a map that names no path, each with an app-only listing and the stub answering ordinary: the on-change notice never prints.
  # No directory leg: on mawk a directory makes awk exit 2 (already fail-closed), so a mutant on it would survive on one awk and die on another. The cell does not assert which rows run: the manifest branch may run them for its own reasons.
  _sm_hy8() {
    for _smh_l in a b c; do
      _smh_d="$_vsd/smh8$_smh_l"; _smh_m="$_smh_d/conformance/selftest-inputs.tsv"
      _sm_mk "$1" "$_smh_d" || { _sm_why="leg $_smh_l: no tree"; return 1; }
      case "$_smh_l" in
        a) awk '{ printf "%s\r\n", $0 }' "$_smh_m" > "$_smh_m.crlf" && mv "$_smh_m.crlf" "$_smh_m" || { _sm_why="leg a: the CRLF map was not written"; return 1; } ;;
        b) mv "$_smh_m" "$_smh_d/conformance/selftest-inputs.real" && ln -s selftest-inputs.real "$_smh_m" || { _sm_why="leg b: the symlinked map was not made"; return 1; } ;;
        c) printf '# no path\n' > "$_smh_m" || { _sm_why="leg c: the path-less map was not written"; return 1; } ;;
      esac
      _sm_mfst "$_smh_d" "$_sm_c"
      _sm_lst h8 'src/app.ts'
      _sm_hyrun "$_smh_d" ord --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-h8.lst"
      if printf '%s\n' "$_sm_o" | grep -q '^kit selftests skipped:'; then _sm_why="leg $_smh_l: the on-change notice printed: the guard did not fail closed"; return 1; fi
    done
  }
  # SWAS-1152 slice A: the `@scheduled` line. Cells SM-SC1 to SM-SC8 with mutants X1-X5, X35, X39, X43 and X61 (the census and map-reader cells are in the SI leg). In these trees rowc carries the @scheduled
  # line and the others keep their @hermetic lines; the manifest is rebuilt to the edited map, so only a cell's own edit differs from it. A deferred row renders N-A like a proven one, but is named by its own line.
  _sm_scmk() {  # <verify-source> <dir> [strip] : _sm_mk's tree with rowc also carrying an @scheduled line; with `strip` every @hermetic line is dropped first, so no row can be proven
    _sm_mk "$1" "$2" || return 1
    if [ "${3:-}" = strip ]; then
      grep -v "@hermetic" "$2/conformance/selftest-inputs.tsv" > "$2.map" || return 1
      cp "$2.map" "$2/conformance/selftest-inputs.tsv" || return 1
    fi
    printf '%s\n' "rowc${_sm_tab}@scheduled${_sm_tab}docs/reviews/stub.md" >> "$2/conformance/selftest-inputs.tsv" || return 1
    _sm_mfst "$2" "$_sm_c"
  }
  _sm_nodfl() { if printf '%s\n' "$_sm_o" | grep -qF -e 'kit selftests deferred to the scheduled run:'; then _sm_why="a deferred line printed"; return 1; fi; }
  _sm_sc1() {  # SM-SC1: a pull request whose listing names a floor path, digests equal: rowc is N-A and named by the deferred line (stdout and --summary-file), and is not in the proven count
    _sm_scmk "$1" "$_vsd/smsc1" || { _sm_why="no tree"; return 1; }
    _sm_lst sc1 '.kit/dials.conf'
    rm -f "$_vsd/smsc1.sum"
    _sm_run "$_vsd/smsc1" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc1.lst" --summary-file "$_vsd/smsc1.sum"
    _sm_exp N-A N-A N-A || return 1
    _sm_note 'kit selftests deferred to the scheduled run: rowc — they read this repository' || return 1
    _sm_note ': 3 rows proven, not re-run.' || return 1
    grep -qF 'kit selftests deferred to the scheduled run: rowc' "$_vsd/smsc1.sum" 2>/dev/null || { _sm_why="--summary-file did not get the deferred line"; return 1; }
    # with no @hermetic row skipped, the zero-skip line is the deferred-case text and never says every kit selftest runs
    _sm_scmk "$1" "$_vsd/smsc1z" strip || { _sm_why="no tree"; return 1; }
    _sm_run "$_vsd/smsc1z" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc1.lst"
    _sm_exp PASS PASS N-A || { _sm_why="no @hermetic row: $_sm_why"; return 1; }
    _sm_note 'kit selftests by manifest: 0 rows proven by release — no row is both marked @hermetic' || return 1
    _sm_note 'kit selftests deferred to the scheduled run: rowc' || return 1
    if printf '%s\n' "$_sm_o" | grep -qF -e 'so every kit selftest runs'; then _sm_why="the zero-skip line says every kit selftest runs while a row is deferred"; return 1; fi
  }
  _sm_sc2() {  # SM-SC2: one byte appended to rowc's mapped file runs it, and the notice names the file
    _sm_scmk "$1" "$_vsd/smsc2" || { _sm_why="no tree"; return 1; }
    printf 'c1!\n' > "$_vsd/smsc2/c/one.txt"
    _sm_lst sc2 '.kit/dials.conf'
    _sm_run "$_vsd/smsc2" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc2.lst"
    _sm_exp N-A N-A PASS || return 1
    _sm_note 'edited kit files: c/one.txt — these rows run: rowc' || return 1
    _sm_nodfl || return 1
  }
  _sm_sc3() {  # SM-SC3: a schedule, a first push, a push or pull request with no listing, and another event: rowc runs in each
    _sm_scmk "$1" "$_vsd/smsc3" || { _sm_why="no tree"; return 1; }
    _sm_lst sc3 '.kit/dials.conf'
    _sm_run "$_vsd/smsc3" --kit-selftests-by-manifest --event schedule
    _sm_exp N-A N-A PASS || { _sm_why="schedule: $_sm_why"; return 1; }
    _sm_nodfl || return 1
    _sm_run "$_vsd/smsc3" --kit-selftests-by-manifest --event push --first-push
    _sm_exp N-A N-A PASS || { _sm_why="a first push: $_sm_why"; return 1; }
    _sm_nodfl || return 1
    _sm_run "$_vsd/smsc3" --kit-selftests-by-manifest --event push
    _sm_all_run || { _sm_why="a push with no listing: $_sm_why"; return 1; }
    _sm_nodfl || return 1
    _sm_run "$_vsd/smsc3" --kit-selftests-by-manifest --event pull_request
    _sm_all_run || { _sm_why="a pull request with no listing: $_sm_why"; return 1; }
    _sm_nodfl || return 1
    _sm_run "$_vsd/smsc3" --kit-selftests-by-manifest --event workflow_dispatch --changed "$_vsd/sm-sc3.lst"
    _sm_all_run || { _sm_why="workflow_dispatch: $_sm_why"; return 1; }
    _sm_nodfl || return 1
  }
  _sm_sc4() {  # SM-SC4: the control defers rowc; then an @all file differs (the map, and separately verify.sh) while rowc's mapped file matches: every row runs, rowc too, and no deferred line prints
    _sm_scmk "$1" "$_vsd/smsc4c" || { _sm_why="no tree"; return 1; }
    _sm_lst sc4 '.kit/dials.conf'
    _sm_run "$_vsd/smsc4c" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc4.lst"
    _sm_exp N-A N-A N-A || { _sm_why="the control, nothing differing: $_sm_why"; return 1; }
    _sm_note 'kit selftests deferred to the scheduled run: rowc' || { _sm_why="the control: $_sm_why"; return 1; }
    _sm_scmk "$1" "$_vsd/smsc4a" || { _sm_why="no tree"; return 1; }
    printf '# an edit\n' >> "$_vsd/smsc4a/conformance/selftest-inputs.tsv"
    _sm_run "$_vsd/smsc4a" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc4.lst"
    _sm_all_run || { _sm_why="the map differing: $_sm_why"; return 1; }
    _sm_nodfl || return 1
    _sm_scmk "$1" "$_vsd/smsc4b" || { _sm_why="no tree"; return 1; }
    printf '# an edit\n' >> "$_vsd/smsc4b/conformance/verify.sh"
    _sm_run "$_vsd/smsc4b" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc4.lst"
    _sm_all_run || { _sm_why="verify.sh differing: $_sm_why"; return 1; }
    _sm_nodfl || return 1
  }
  _sm_sc5() {  # SM-SC5 (a pin): --kit-selftests beside the manifest flag runs every row, rowc too, and prints no notice
    _sm_scmk "$1" "$_vsd/smsc5" || { _sm_why="no tree"; return 1; }
    _sm_lst sc5 '.kit/dials.conf'
    _sm_run "$_vsd/smsc5" --kit-selftests-by-manifest --kit-selftests --event pull_request --changed "$_vsd/sm-sc5.lst"
    _sm_all_run || return 1
    if printf '%s\n' "$_sm_o" | grep -q '^kit selftests '; then _sm_why="a notice was printed although --kit-selftests overrode the mode"; return 1; fi
  }
  _sm_sc6() {  # SM-SC6: a row with both markers, and a row with two @scheduled lines (the manifest rebuilt to each map): the reason names the row and every row runs
    _sm_scmk "$1" "$_vsd/smsc6a" || { _sm_why="no tree"; return 1; }
    printf '%s\n' "rowa${_sm_tab}@scheduled${_sm_tab}docs/reviews/stub.md" >> "$_vsd/smsc6a/conformance/selftest-inputs.tsv" || { _sm_why="no map"; return 1; }
    _sm_mfst "$_vsd/smsc6a" "$_sm_c"
    _sm_lst sc6 '.kit/dials.conf'
    _sm_run "$_vsd/smsc6a" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc6.lst"
    _sm_all_run || { _sm_why="both kinds on rowa: $_sm_why"; return 1; }
    _sm_note 'the map gives row rowa more than one marker line' || return 1
    _sm_scmk "$1" "$_vsd/smsc6b" || { _sm_why="no tree"; return 1; }
    printf '%s\n' "rowc${_sm_tab}@scheduled${_sm_tab}docs/reviews/stub.md" >> "$_vsd/smsc6b/conformance/selftest-inputs.tsv" || { _sm_why="no map"; return 1; }
    _sm_mfst "$_vsd/smsc6b" "$_sm_c"
    _sm_run "$_vsd/smsc6b" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc6.lst"
    _sm_all_run || { _sm_why="two @scheduled lines on rowc: $_sm_why"; return 1; }
    _sm_note 'the map gives row rowc more than one marker line' || return 1
  }
  _sm_sc7() {  # SM-SC7 (a pin): an app-only listing and the stub classifier answering ordinary, then sensitive: every row is N-A by the on-change rule, and no deferred line prints
    _sm_scmk "$1" "$_vsd/smsc7" || { _sm_why="no tree"; return 1; }
    _sm_lst sc7 'src/app.ts'
    for _smh_w in ord:ordinary sens:sensitive; do
      rm -f "$_vsd/smsc7.sum"
      _sm_hyrun "$_vsd/smsc7" "${_smh_w%%:*}" --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc7.lst" --summary-file "$_vsd/smsc7.sum"
      _sm_hyskip "${_smh_w#*:}" "$_vsd/smsc7.sum" || return 1
      _sm_nodfl || return 1
    done
  }
  _sm_sc8() {  # SM-SC8: an app-only listing, a map carrying an @scheduled line, the stub answering ordinary: the on-change notice prints (the map guard does not read the line as a bad path)
    _sm_scmk "$1" "$_vsd/smsc8" || { _sm_why="no tree"; return 1; }
    _sm_lst sc8 'src/app.ts'
    rm -f "$_vsd/smsc8.sum"
    _sm_hyrun "$_vsd/smsc8" ord --kit-selftests-by-manifest --event pull_request --changed "$_vsd/sm-sc8.lst" --summary-file "$_vsd/smsc8.sum"
    _sm_hyskip ordinary "$_vsd/smsc8.sum" || return 1
  }
  _sm_mut() {  # <label> <cell> <sed-script> : the cell must FAIL on a copy of this file edited by the script
    sed "$3" "$_SELF" > "$_vsd/sm-mut.sh" || _vs_die "SM $1: sed failed"
    if cmp -s "$_SELF" "$_vsd/sm-mut.sh"; then _vs_die "SM $1: the mutant changed nothing - its tag moved; retarget the sed"; fi
    if "$2" "$_vsd/sm-mut.sh"; then _vs_die "SM $1: the mutant SURVIVED - the cell passed on a file with the behaviour removed (vacuous)"; fi
    return 0
  }
  if [ -z "$(_sm_hash "$_SELF")" ]; then
    echo "verify --selftest: SM (manifest mode) N-A — no shasum or sha256sum on this machine"
  else
    for _smx in c0:C6-anchor c6:C6 hdr:C7-header lnk:C7-symlink all:C7-@all m2:M2-map c7:C7 nh:E20-nohash c8:C8 nolist:E6-nolist refused:E6-refused m1e:M1e-empty-listing m1b:M1b-odd-byte-listing ev:E6-event push:E27-push fpath:E35-path fp2:E35-usage kit:C9-kit of:C9-output-file ovr:override wins:wins-over-on-change ex1:E9-exclusion ex2:E9-extra nlname:R1-newline-name self:S1-self-lines c8n:R3-no-eligible-rows ra1:RA1-required-absent-file ra2:RA2-required-absent-any-type ra3:RA3-required-absent-anchor ra4:RA4-required-absent-grammar body:BODY-manifest-body-sha hy1:HY1-on-change-skip hy2:HY2-floor hy3:HY3-classifier hy4:HY4-no-listing hy4b:HY4b-both-flags hy5:HY5-override hy6:HY6-event hy7:HY7-map-guard hy8:HY8-map-guard-fails-closed sc1:SC1-deferred sc2:SC2-deferred-digest sc3:SC3-deferred-event sc4:SC4-deferred-all-reset sc5:SC5-override sc6:SC6-two-markers sc7:SC7-on-change-pin sc8:SC8-map-guard-scheduled; do
      "_sm_${_smx%%:*}" "$_SELF" || _vs_die "SM ${_smx#*:}: $_sm_why"
    done
    _sm_mut C6 _sm_c6 '/# SM:cmp$/s/st\[t\] != man\[t\]/st[t] != st[t]/'
    _sm_mut B1 _sm_c0 '/# SM:herm$/s/herm\[r\] == 1 && //'
    _sm_mut C7-header _sm_hdr '/# SM:hdr$/s/.*/:/'
    _sm_mut C7-symlink _sm_lnk '/# SM:lnk$/s/\[ -L "\$_sc_p" \] || //'
    _sm_mut C7-all _sm_all '/# SM:all$/s/if (.*) { bad = /if (0) { bad = /'
    _sm_mut M2-map _sm_m2 '/# SM:all$/s/if (.*) { bad = /if (0) { bad = /'
    _sm_mut C8 _sm_c8 '/# SM:mrule$/s/.*/:/'
    _sm_mut E6-nolist _sm_nolist '/# SM:nolist$/s/SM_REASON="[^"]*"; //'
    _sm_mut E6-refused _sm_refused '/# SM:refused$/s/.*/:/'
    _sm_mut E27 _sm_push '/# SM:push$/s/.*/      push) return 0 ;;/'
    _sm_mut E35 _sm_fpath '/# SM:lst$/s/m = 1;/m = 1; if (q == ".github\/kit-listing-first-push") m = 0;/'
    _sm_mut C9-kit _sm_kit '/# SM:kit$/s/.*/:/'
    _sm_mut C9-output-file _sm_of '/# SM:of$/s/.*/:/'
    _sm_mut wins _sm_wins '/# SM:wins$/s/.*/:/'
    _sm_mut E9-ignore-exclusion _sm_ex1 '/# SM:ex$/s/ex\[\$1, substr(\$2, 2)\] = 1;//'
    _sm_mut E9-exclusion-on-every-row _sm_ex1 '/# SM:ex$/s/ex\[\$1, substr(\$2, 2)\] = 1;/for (q = 1; q <= nrows; q++) ex[rows[q], substr($2, 2)] = 1;/'
    _sm_mut R1 _sm_nlname '/# SM:nl$/s/.*/:/'
    _sm_mut S1 _sm_self '/# SM:self$/s/.*/:/'
    _sm_mut S1-verify-half _sm_self '/# SM:self$/s/ || ! grep -Fqx "@all\${_sc_t}conformance\/verify\.sh" conformance\/selftest-inputs\.tsv//'
    _sm_mut R3 _sm_c8n '/# SM:n0$/s/-gt 0/-ge 0/'
    _sm_mut M15 _sm_ra1 '/# SM:rqd$/s/if ((p in pr) || (p in man))/if (0)/'
    _sm_mut M16 _sm_ra2 '/# SM:rqt$/s/\[ -e "\$_sc_p" \] || \[ -L "\$_sc_p" \]/grep -Fqx -- "$_sc_p" "$_sc_d\/trk.txt"/'
    _sm_mut M17 _sm_ra3 '/# SM:rqg$/s/{ next }/{ print NR; exit }/'
    _sm_mut M18 _sm_ra4 '/# SM:rqg$/s/9\._\/+-\]+/9._\/*+-]+/'
    _sm_mut M19 _sm_body '/# SM:body$/s/SM_BODY=\${_sc_o%% \*}/SM_BODY=$SM_SHA/'
    _sm_mut E20 _sm_nh '/# SM:nh$/s/.*/:/'
    # E11's M63 to M69b, numbered M94 to M102 by E12 (E11's own numbers clash with E4's and E5's)
    _sm_mut M94 _sm_hy1 '/# SM:hybrid$/s/.*/:/'
    _sm_mut M95 _sm_hy2 '/# SM:hyfloor$/s/.*/:/'
    _sm_mut M96 _sm_hy3 '/# SM:hycls$/s/\*) return 0/*) KS_HYBCLS=ordinary/;/# SM:hyfail$/s/else return 0/else :/'
    _sm_mut M97 _sm_hy4 '/# SM:wins$/s/.*/:/'
    _sm_mut M98 _sm_hy4b '/# SM:hyset$/s/SKIP_KS=1;/SKIP_KS=1; SKIP_KS=0;/'
    _sm_mut M99 _sm_hy5 '/# SM:hyall$/s/ && \[ "\$KS_ALL" = 0 \]//'
    _sm_mut M100 _sm_hy6 '/# SM:hyev$/s/.*/:/'
    _sm_mut M101 _sm_hy7 '/# SM:hyguard$/s/.*/:/'
    _sm_mut M102 _sm_hy7 '/# SM:hynorm$/s/; sub.*tolower(q)//'
    _sm_mut M290 _sm_hy8 '/# SM:hyend$/s/hit || bad || n == 0/hit || n == 0/'
    _sm_mut M291 _sm_hy8 '/# SM:hymap$/s/\[ ! -L conformance\/selftest-inputs\.tsv \] && //'
    _sm_mut M292 _sm_hy8 '/# SM:hyend$/s/ || n == 0//'
    _sm_mut M293 _sm_hy8 '/# SM:hybad$/s/bad = 1/bad = 0/'
    _sm_mut M296 _sm_m1e '/# SM:empty$/s/ || \[ ! -s "\$KS_CHANGED" \]//'
    _sm_mut M297 _sm_m1b '/# SM:odd$/s/if \[ -n "\$_sr_odd" \]/if [ -n "" ]/'
    # SWAS-1152 slice A: X1 to X5, X35, X39, X43 and X61 (SM-SC5 and SM-SC7 are pins and carry none)
    _sm_mut X1 _sm_sc1 '/# SM:defer$/s/SM_DEFER="\$SM_DEFER\$_sc_r "/SM_SKIP="$SM_SKIP$_sc_r "/'
    _sm_mut X2 _sm_sc1 '/# SM:herm$/s/ || (sched\[r\] == 1 && herm\[r\] == 0 && schedok == 1)//'
    _sm_mut X3 _sm_sc2 '/# SM:cmp$/s/{ b = 1; note(t) }/{ if (sched[r] == 0) { b = 1; note(t) } }/'
    _sm_mut X4 _sm_sc3 '/# SM:schedok$/s/if \[ "\$KS_GIVEN" = 1 \] && \[ "\$KS_FIRSTPUSH" = 0 \]; then _sc_sok=1; fi/_sc_sok=1/'
    _sm_mut X5 _sm_sc6 '/# SM:two$/s/m\[r\] > 1/m[r] > 9/'
    # X35's sed is unanchored on purpose: the hysched tag is mid-line on _sm_gawk's skip, not at its end, and this _sm_mut line's own `\$2` spelling does not match the pattern, so only that one source line changes.
    _sm_mut X35 _sm_sc8 '/# SM:hysched/s/ || \$2 == "@scheduled"//'
    _sm_mut X39 _sm_sc1 '/# SM:schedg$/s/ || \$2 == "@scheduled"//'
    _sm_mut X43 _sm_sc1 '/# SM:zdef$/s/-n "\$SM_DEFERRED"/-n ""/'
    _sm_mut X61 _sm_sc4 '/# SM:allreset$/s/ SM_DEFER=" ";//'
    _sm_cen "$_SELF" conformance/selftest-inputs.tsv || _vs_die "SM E37: $_sm_why"
    if ! _sm_cenmap "$_SELF" conformance/selftest-inputs.tsv; then :; else _vs_die "SM E37 mutant: $_sm_why"; fi
    if ! _sm_cenvar "$_SELF" conformance/selftest-inputs.tsv; then :; else _vs_die "SM E43 mutant: $_sm_why"; fi
    if [ -f scripts/incept.sh ]; then
      _sm_mark scripts/incept.sh || _vs_die "SM R3-m1: $_sm_why"
      if ! _sm_markmut scripts/incept.sh; then :; else _vs_die "SM R3-m1 mutant: $_sm_why"; fi
    fi
    echo "verify --selftest: SM manifest mode holds (48 cells, 50 mutants, the sourced-file census with 2, the marker cell with 1)"
  fi

  # -- ROW-SHARDS (SWAS-393, slice S3 of SWAS-314; design 2026-10-24-ci-shaping section 4.2; controls C6, C7, C8) -----------
  # `--require --shard i/N --output-file F` runs the rows _vs_shard_of deals to shard i (it deals the VS_HEAVY rows by name first, as a
  # snake over the shards, and the rest by ordinal mod N, ordinal mod N being i-1) and records them; `--merge --battery <dir>
  # <records...>` refuses unless the records partition the registry exactly, and rebuilds ONE run. Every refusal below has a leg
  # AND a mutant: _mg_mut neutralises the line the SHIPPED function tags `# MG:<tag>`, and the same leg must then fail to prove
  # that line (the bad input is accepted, or refused for another reason). The functions are pure over files and arguments, so
  # they are driven directly; the flags are driven end to end in the fixture repo of the legs above.
  _mg_mut() {  # <function> <tag> [sed-expr] : the function's text with its tagged line neutralised; rc 1 when nothing changed
    _mu_o=$(sed -n "/^$1() {\$/,/^}\$/p" "$_SELF")
    if [ -z "$_mu_o" ]; then _mu_o=$(sed -n "/^  $1() {\$/,/^  }\$/p" "$_SELF"); fi   # a helper this selftest defines (two-space indent)
    _mu_m=$(printf '%s\n' "$_mu_o" | sed "/# MG:$2\$/{${3:-s/echo /: /;s/return [0-9]/:/};}")
    if [ -z "$_mu_o" ] || [ "$_mu_o" = "$_mu_m" ]; then return 1; fi
    printf '%s\n' "$_mu_m"
  }
  _mg_neg() {  # <label> <function> <tag> <sed|-> <reason> <call...> : REAL refuses with <reason>; the MUTANT does not
    _ng_l=$1; _ng_f=$2; _ng_t=$3; _ng_x=$4; _ng_r=$5; shift 5
    if _ng_o=$("$@"); then _vs_die "ROW-SHARDS($_ng_l): the bad input was ACCEPTED"; fi
    case "$_ng_o" in
      *"$_ng_r"*) ;;
      *) _vs_die "ROW-SHARDS($_ng_l): refused for the wrong reason" "want: $_ng_r" "got: $_ng_o" ;;
    esac
    if [ "$_ng_x" = - ]; then _ng_m=$(_mg_mut "$_ng_f" "$_ng_t") || _ng_m=""; else _ng_m=$(_mg_mut "$_ng_f" "$_ng_t" "$_ng_x") || _ng_m=""; fi
    if [ -z "$_ng_m" ]; then _vs_die "ROW-SHARDS($_ng_l): no mutant — $_ng_f has no line tagged MG:$_ng_t that the edit changes, so the leg proves nothing"; fi
    if _ng_mo=$( eval "$_ng_m"; "$@" 2>/dev/null ); then return 0; fi
    case "$_ng_mo" in
      *"$_ng_r"*) _vs_die "ROW-SHARDS($_ng_l): the MUTANT ($_ng_f without MG:$_ng_t) was still refused with the same reason — the leg does not prove that line" ;;
    esac
    return 0
  }
  # A hand-built shard record: header, the two heading lines, the rows, Shard-rows, Shard-counts, a footer, the trailer.
  # Knobs (set in a subshell): _sr_drop=<idx> omits that row's rendered line; _sr_rename=<idx>:<name> renders another name;
  # _sr_noshard=1 omits the Shard-rows line; _sr_counts=<text> replaces the Shard-counts values; _sr_result=OK|FAIL forces the
  # RESULT line and the trailer rc (the default follows the rows, as the real footer does).
  _sr_drop=""; _sr_rename=""; _sr_noshard=0; _sr_counts=""; _sr_result=""
  _sr_rec() {  # <out> <j/N> <tree> <idx:name[=VERDICT]>...
    _sr_o=$1; _sr_c=$2; _sr_t=$3; shift 3
    _sr_cc=0; _sr_nn=0; _sr_ff=0; _sr_uu=0; _sr_mm=0; _sr_cf=0; _sr_tok=""
    {
      printf '%s\n' 'Conformance verification (honest aggregate)' '-------------------------------------------'
      for _sr_x in "$@"; do
        _sr_i=${_sr_x%%:*}; _sr_r=${_sr_x#*:}; _sr_v=PASS
        if [ "${_sr_r%%=*}" = agent-autonomy ]; then _sr_v=JOIN; fi
        if [ "${_sr_r#*=}" != "$_sr_r" ]; then _sr_v=${_sr_r#*=}; _sr_r=${_sr_r%%=*}; fi
        _sr_tok="$_sr_tok $_sr_i:$_sr_r"
        if [ "$_sr_drop" = "$_sr_i" ]; then continue; fi
        _sr_shown=$_sr_r
        if [ "${_sr_rename%%:*}" = "$_sr_i" ]; then _sr_shown=${_sr_rename#*:}; fi
        printf '  %-9s %-18s %s\n' '[control]' "$_sr_shown" "$_sr_v"
        case "$_sr_v" in
          PASS) _sr_cc=$((_sr_cc+1)) ;;
          N-A) _sr_nn=$((_sr_nn+1)) ;;
          FAIL) _sr_cc=$((_sr_cc+1)); _sr_ff=$((_sr_ff+1)); _sr_cf=1 ;;
          UNVERIFIED) _sr_cc=$((_sr_cc+1)); _sr_uu=$((_sr_uu+1)); _sr_ff=$((_sr_ff+1)) ;;
          MISCONFIGURED) _sr_cc=$((_sr_cc+1)); _sr_mm=$((_sr_mm+1)) ;;
        esac
      done
      _sr_res=OK
      if [ "$_sr_cf" = 1 ] || [ "$_sr_uu" != 0 ] || [ "$_sr_mm" != 0 ]; then _sr_res=FAIL; fi
      if [ -n "$_sr_result" ]; then _sr_res=$_sr_result; fi
      if [ "$_sr_noshard" = 0 ]; then printf 'Shard-rows: %s%s\n' "$_sr_c" "$_sr_tok"; fi
      if [ -n "$_sr_counts" ]; then printf 'Shard-counts: %s\n' "$_sr_counts"
      else printf 'Shard-counts: controls=%s docs=0 unverified=%s nas=%s failed=%s misconfigured=%s ctrl_fail=%s\n' "$_sr_cc" "$_sr_uu" "$_sr_nn" "$_sr_ff" "$_sr_mm" "$_sr_cf"; fi
      printf '\n%s\n' 'Summary: stub'
      if [ "$_sr_res" = OK ]; then printf '%s\n' 'RESULT: OK (controls verified; docs present)'; else printf '%s\n' 'RESULT: FAIL (a control check failed)'; fi
    } > "$_sr_o.body"
    _sr_n=$(sed -n '$=' "$_sr_o.body")
    _sr_trc=0; if [ "$_sr_res" != OK ]; then _sr_trc=1; fi
    {
      printf 'verify-output-file: v1 head=%s self=%s dirty=%s require=1 changed=0 shard=%s tree=%s\n' "$_fo_hd" "$_fo_sf" "$_fo_dt" "$_sr_c" "$_sr_t"
      cat "$_sr_o.body"
      printf 'verify-output-end: v1 rc=%s lines=%s\n' "$_sr_trc" "$_sr_n"
    } > "$_sr_o"
  }
  _sr_t1=0123456789012345678901234567890123456789
  _sr_t2=9876543210987654321098765432109876543210
  _sr_reg="$_vsd/sr.reg"
  printf '%s\n' 1:alpha 2:beta 3:gamma 4:agent-autonomy 5:delta 6:eps > "$_sr_reg"
  _sr_wd="$_vsd/wd"
  _sr_v() {  # <records...> : _mg_validate against the fixture's live values, in a fresh scratch directory
    rm -rf "$_sr_wd"; mkdir "$_sr_wd"
    _mg_validate "$_sr_wd" "$_fo_hd" "$_fo_sf" "$_fo_dt" "$_sr_t1" "$_sr_reg" "$@"
  }
  # -- the registry, and the anchor: a well-formed pair is accepted and rebuilt in registry order ------------------
  _mg_registry "$_vsd/live.reg" || _vs_die "ROW-SHARDS(registry): _mg_registry failed"
  _sr_kf=conformance/verify-kitself.rows; [ -f "$_sr_kf" ] || _sr_kf=""
  [ "$(grep -c '' "$_vsd/live.reg")" = "$(cat "$_SELF" ${_sr_kf:+"$_sr_kf"} | grep -c '^check ')" ] || _vs_die "ROW-SHARDS(registry): the registry listing does not hold one entry per ^check row"
  [ "$(grep -c ':agent-autonomy$' "$_vsd/live.reg")" = 1 ] || _vs_die "ROW-SHARDS(registry): the agent-autonomy row is not listed exactly once"
  [ "$(sed -n 1p "$_vsd/live.reg")" = "1:branch-protection-declared" ] || _vs_die "ROW-SHARDS(registry): the first row is not 1:branch-protection-declared"
  # The fixture repo below is an ADOPTER tree (no kit marker, no rows file), so what its runs render is this file's own rows: the same real
  # function, run in the fixture with this copy as _SELF (SWAS-607: live.reg above also lists the kit-self rows file, which the fixture lacks).
  ( cd "$_vsd/repo" && _SELF="$_vsd/repo/conformance/verify.sh" && _mg_registry "$_vsd/fx.reg" ) || _vs_die "ROW-SHARDS(registry): _mg_registry failed on the fixture repo"
  _sr_rec "$_vsd/s1.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma 5:delta=N-A
  _sr_rec "$_vsd/s2.rec" 2/2 "$_sr_t1" 2:beta 4:agent-autonomy 6:eps
  _sr_why=$(_sr_v "$_vsd/s1.rec" "$_vsd/s2.rec") || _vs_die "ROW-SHARDS(anchor): the well-formed pair was REFUSED — every negative below would pass vacuously" "$_sr_why"
  {
    printf '  %-9s %-18s %s\n' '[control]' alpha PASS; printf '  %-9s %-18s %s\n' '[control]' beta PASS
    printf '  %-9s %-18s %s\n' '[control]' gamma PASS; printf '%s\n' '@@JOIN@@'
    printf '  %-9s %-18s %s\n' '[control]' delta N-A; printf '  %-9s %-18s %s\n' '[control]' eps PASS
  } > "$_vsd/sr.expect"
  cmp -s "$_vsd/sr.expect" "$_sr_wd/rows" || _vs_die "ROW-SHARDS(anchor): the rebuilt rows are not the registry order with the JOIN marker in place" "got:" "$(cat "$_sr_wd/rows")"
  [ "$(cat "$_sr_wd/counts")" = "4 0 0 1 0 0 0" ] || _vs_die "ROW-SHARDS(anchor): the summed counters are wrong (want '4 0 0 1 0 0 0')" "got: $(cat "$_sr_wd/counts")"
  # records may be given in any order
  _sr_v "$_vsd/s2.rec" "$_vsd/s1.rec" >/dev/null || _vs_die "ROW-SHARDS(anchor): the pair in the other order was refused"
  cmp -s "$_vsd/sr.expect" "$_sr_wd/rows" || _vs_die "ROW-SHARDS(anchor): the order of the records changed the rebuilt rows"

  # -- C6: every --merge refusal, each with its mutant -------------------------------------------------------------
  _mg_neg none _mg_validate none - 'no shard record given' _sr_v
  ( _fo_hd=fedcba9876543210fedcba9876543210fedcba98; _sr_rec "$_vsd/x-head.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma 5:delta )
  _mg_neg stale-record _mg_validate rec - 'stale: written at another commit' _sr_v "$_vsd/x-head.rec" "$_vsd/s2.rec"
  _mg_neg not-a-shard-record _vs_record_check shardmode - 'not a shard record' _sr_v "$_vsd/good" "$_vsd/s2.rec"
  _mg_neg full-mode-refuses-shard _vs_record_check fullmode - 'a shard record, not a full enforced run' _vs_record_check "$_vsd/s1.rec" "$_fo_hd" "$_fo_sf" "$_fo_dt"
  _sr_rec "$_vsd/x-tree.rec" 1/2 "$_sr_t2" 1:alpha 3:gamma 5:delta
  _mg_neg foreign-tree _mg_validate tree - 'graded in another tree' _sr_v "$_vsd/x-tree.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-range.rec" 3/2 "$_sr_t1" 3:gamma
  _mg_neg coordinate-range _mg_validate range - 'outside 1..N' _sr_v "$_vsd/x-range.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-n3.rec" 2/3 "$_sr_t1" 2:beta
  _mg_neg disagree-on-N _mg_validate n - 'disagree on N' _sr_v "$_vsd/s1.rec" "$_vsd/x-n3.rec"
  _mg_neg duplicate-coordinate _mg_validate dup - 'appears twice' _sr_v "$_vsd/s1.rec" "$_vsd/s1.rec"
  _mg_neg missing-coordinate _mg_validate missing - 'missing coordinate' _sr_v "$_vsd/s1.rec"
  _sr_rec "$_vsd/x-foreign.rec" 1/2 "$_sr_t1" 1:alpha 2:beta 5:delta
  _sr_rec "$_vsd/x-s2nob.rec" 2/2 "$_sr_t1" 4:agent-autonomy 6:eps
  _mg_neg foreign-row _mg_validate foreign - 'owned by another shard' _sr_v "$_vsd/x-foreign.rec" "$_vsd/x-s2nob.rec"
  _sr_rec "$_vsd/x-overlap.rec" 2/2 "$_sr_t1" 2:beta 3:gamma 4:agent-autonomy 6:eps
  _mg_neg overlapping-rows _mg_validate overlap - 'ran in two shards' _sr_v "$_vsd/s1.rec" "$_vsd/x-overlap.rec"
  _sr_rec "$_vsd/x-short.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma
  _mg_neg union-row-missing _mg_validate union - 'not the registry' _sr_v "$_vsd/x-short.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-zeta.rec" 2/2 "$_sr_t1" 2:beta 4:agent-autonomy 6:zeta
  _mg_neg union-unknown-row _mg_validate union - 'not the registry' _sr_v "$_vsd/s1.rec" "$_vsd/x-zeta.rec"
  ( _sr_drop=3; _sr_rec "$_vsd/x-drop.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma 5:delta )
  _mg_neg rendered-fewer-than-listed _mg_parse body - 'rendered rows disagree' _sr_v "$_vsd/x-drop.rec" "$_vsd/s2.rec"
  ( _sr_rename=3:other; _sr_rec "$_vsd/x-rename.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma 5:delta )
  _mg_neg rendered-name-differs _mg_parse bodyname - 'row name differs' _sr_v "$_vsd/x-rename.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-join.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma=JOIN 5:delta
  _mg_neg join-on-another-row _mg_parse join - 'only the agent-autonomy row may be' _sr_v "$_vsd/x-join.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-aa.rec" 2/2 "$_sr_t1" 2:beta 4:agent-autonomy=PASS 6:eps
  _mg_neg battery-row-not-join _mg_parse join2 - 'must be written JOIN' _sr_v "$_vsd/s1.rec" "$_vsd/x-aa.rec"
  ( _sr_noshard=1; _sr_rec "$_vsd/x-nosr.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma 5:delta )
  _mg_neg malformed-record _mg_parse parse - 'malformed record' _sr_v "$_vsd/x-nosr.rec" "$_vsd/s2.rec"
  # a record that shows a FAIL row is accepted when its counters and trailer say so (the anchor), and refused when either lies
  _sr_rec "$_vsd/x-fail.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma=FAIL 5:delta
  _sr_why=$(_sr_v "$_vsd/x-fail.rec" "$_vsd/s2.rec") || _vs_die "ROW-SHARDS(counts anchor): an honest record with a FAIL row was REFUSED ($_sr_why)"
  [ "$(cat "$_sr_wd/counts")" = "5 0 0 0 1 0 1" ] || _vs_die "ROW-SHARDS(counts anchor): the merged counters of an honest FAIL record are wrong" "got: $(cat "$_sr_wd/counts")"
  ( _sr_counts='controls=5 docs=0 unverified=0 nas=0 failed=0 misconfigured=0 ctrl_fail=0'; _sr_rec "$_vsd/x-lie-counts.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma=FAIL 5:delta )
  _mg_neg counts-hide-a-fail _mg_parse counts - 'Shard-counts disagree with its rows' _sr_v "$_vsd/x-lie-counts.rec" "$_vsd/s2.rec"
  ( _sr_result=OK; _sr_rec "$_vsd/x-lie-rc.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma=FAIL 5:delta )
  _mg_neg trailer-rc-hides-a-fail _mg_parse trailerrc - 'trailer rc disagrees with its rows' _sr_v "$_vsd/x-lie-rc.rec" "$_vsd/s2.rec"
  _sr_rec "$_vsd/x-unv.rec" 1/2 "$_sr_t1" 1:alpha 3:gamma=UNVERIFIED 5:delta
  _sr_why=$(_sr_v "$_vsd/x-unv.rec" "$_vsd/s2.rec") || _vs_die "ROW-SHARDS(counts anchor): an honest record with an UNVERIFIED row was REFUSED ($_sr_why)"
  [ "$(cat "$_sr_wd/counts")" = "5 0 1 0 1 0 0" ] || _vs_die "ROW-SHARDS(counts anchor): the merged counters of an honest UNVERIFIED record are wrong" "got: $(cat "$_sr_wd/counts")"
  printf '%s\n' 1:alpha 2:beta 3:gamma 5:delta 6:eps > "$_vsd/sr-noaa.reg"
  _sr_v_noaa() { rm -rf "$_sr_wd"; mkdir "$_sr_wd"; _mg_validate "$_sr_wd" "$_fo_hd" "$_fo_sf" "$_fo_dt" "$_sr_t1" "$_vsd/sr-noaa.reg" "$@"; }
  _mg_neg registry-without-battery-row _mg_validate noaa - 'no agent-autonomy row' _sr_v_noaa "$_vsd/s1.rec" "$_vsd/s2.rec"
  mkdir "$_vsd/emptybat"
  _mg_neg battery-dir-without-records _mg_battery_recs battery - '' _mg_battery_recs "$_vsd/emptybat"
  mkdir "$_vsd/bat"; : > "$_vsd/bat/b2.rec"; : > "$_vsd/bat/b1.rec"; : > "$_vsd/bat/notes.txt"
  [ "$(_mg_battery_recs "$_vsd/bat")" = "$(printf '%s\n%s' "$_vsd/bat/b1.rec" "$_vsd/bat/b2.rec")" ] || _vs_die "ROW-SHARDS(battery): the battery directory's *.rec files were not listed (sorted, records only)"

  # -- C8: the joined battery row is PASS or FAIL, never N-A -------------------------------------------------------
  printf '%s\n' '  [control] agent-autonomy      N-A' > "$_vsd/aa-na.txt"
  printf '%s\n' '  [control] agent-autonomy      PASS' > "$_vsd/aa-pass.txt"
  _mg_aa_na "$_vsd/aa-na.txt" || _vs_die "ROW-SHARDS(C8): an N-A battery row was not recognised"
  if _mg_aa_na "$_vsd/aa-pass.txt"; then _vs_die "ROW-SHARDS(C8): a PASS battery row was read as N-A"; fi
  _ng_m=$(_mg_mut _mg_aa_na na) || _vs_die "ROW-SHARDS(C8): no mutant — _mg_aa_na has no line tagged MG:na"
  if ( eval "$_ng_m"; _mg_aa_na "$_vsd/aa-na.txt" ); then _vs_die "ROW-SHARDS(C8): the MUTANT (_mg_aa_na without MG:na) still recognised N-A — the leg does not prove that line"; fi

  # -- section 7: --merge concatenates the shards' timing files ----------------------------------------------------
  printf 'alpha\t3\tPASS\ngamma\t4\tPASS\n' > "$_vsd/s1.rec.timing"; printf 'beta\t5\tPASS\n' > "$_vsd/s2.rec.timing"
  rm -f "$_vsd/t.tsv"; printf 'aa-join\t1\tPASS\n' > "$_vsd/t.tsv"
  _mg_timing "$_vsd/t.tsv" "$_vsd/s1.rec" "$_vsd/s2.rec" "$_vsd/x-none.rec"
  [ "$(grep -c '' "$_vsd/t.tsv")" = 4 ] || _vs_die "ROW-SHARDS(timing): the shards' timing files were not appended after the existing lines (want 4 lines)" "$(cat "$_vsd/t.tsv")"
  grep -q "^gamma$(printf '\t')4$(printf '\t')PASS\$" "$_vsd/t.tsv" || _vs_die "ROW-SHARDS(timing): a shard's timing line is missing"
  _ng_m=$(_mg_mut _mg_timing timing 's/cat /: /') || _vs_die "ROW-SHARDS(timing): no mutant — _mg_timing has no line tagged MG:timing"
  printf 'aa-join\t1\tPASS\n' > "$_vsd/t2.tsv"; ( eval "$_ng_m"; _mg_timing "$_vsd/t2.tsv" "$_vsd/s1.rec" "$_vsd/s2.rec" )
  [ "$(grep -c '' "$_vsd/t2.tsv")" = 1 ] || _vs_die "ROW-SHARDS(timing): the MUTANT (_mg_timing without its cat) still concatenated — the leg does not prove that line"

  # -- the record split (SWAS-1050): _mg_split_recs sets no IFS, and still drops an empty line, keeps a spaced path whole, keeps `*` literal --
  _sp_in="a/one.rec

b/two words.rec
c/*.rec
d/three.rec
"
  _sp_want=$(printf '%s\n' 'a/one.rec' 'b/two words.rec' 'c/*.rec' 'd/three.rec')
  _sp_ifs0=$IFS; _sp_ifsset0=${IFS+set}
  _mg_split_recs "$_sp_in" > "$_vsd/split.out"   # the CURRENT shell (a redirect, not a substitution), so a changed IFS would show
  [ "$IFS" = "$_sp_ifs0" ] && [ "${IFS+set}" = "$_sp_ifsset0" ] || _vs_die "ROW-SHARDS(split): _mg_split_recs changed IFS"
  _sp_out=$(cat "$_vsd/split.out")
  [ "$(printf '%s\n' "$_sp_out" | grep -c '')" = 4 ] || _vs_die "ROW-SHARDS(split): the record list did not split into exactly 4 parameters" "$_sp_out"
  [ "$_sp_out" = "$_sp_want" ] || _vs_die "ROW-SHARDS(split): the parameters are not the 4 paths in order, spaced path whole, * literal" "$_sp_out"
  _ng_m=$(_mg_mut _mg_split_recs splitskip 's/\[ -n "\$_ms_r" \] || continue/:/') || _vs_die "ROW-SHARDS(split): no mutant — _mg_split_recs has no line tagged MG:splitskip"
  _sp_mout=$( eval "$_ng_m"; _mg_split_recs "$_sp_in" )
  [ "$(printf '%s\n' "$_sp_mout" | grep -c '')" = 5 ] || _vs_die "ROW-SHARDS(split): the MUTANT (no empty-line skip) did not yield 5 parameters — the leg does not prove that line" "$_sp_mout"

  # -- the usage refusals (exit 2 before anything runs), each with its mutant ----------------------------------------
  _ru_ci() { ( unset CI; _rs_usage "$@" ); }
  _ru_ok() { _ru_ci "$@" >/dev/null || _vs_die "ROW-SHARDS(usage anchor): _rs_usage refused a valid line: $*"; }
  _ru_ok --require
  _ru_ok --require --shard 2/3
  _ru_ok --require --shard 3/3 --timing-file t
  _ru_ok --merge --battery d a b
  _ru_ok --merge a
  _ru_ok --selftest
  _mg_neg usage-merge-first _rs_usage u-merge-first - 'FIRST word' _ru_ci --require --merge a
  _mg_neg usage-merge-twice _rs_usage u-merge-twice - 'given twice' _ru_ci --merge --merge a
  _mg_neg usage-battery-alone _rs_usage u-battery-alone - 'only with --merge' _ru_ci --require --battery d
  _mg_neg usage-battery-twice _rs_usage u-battery-twice - 'given twice' _ru_ci --merge --battery d --battery e a
  _mg_neg usage-battery-no-value _rs_usage u-battery-value - 'needs a directory' _ru_ci --merge --battery
  _mg_neg usage-battery-flag-as-value _rs_usage u-battery-value - 'needs a directory' _ru_ci --merge --battery --require a
  _mg_neg usage-shard-twice _rs_usage u-shard-twice - 'given twice' _ru_ci --require --shard 1/2 --shard 2/2
  _mg_neg usage-shard-no-value _rs_usage u-shard-format - '<i>/<N>' _ru_ci --require --shard
  _mg_neg usage-shard-out-of-range _rs_usage u-shard-format - '<i>/<N>' _ru_ci --require --shard 3/2
  _mg_neg usage-shard-zero _rs_usage u-shard-format - '<i>/<N>' _ru_ci --require --shard 0/2
  _mg_neg usage-shard-not-numeric _rs_usage u-shard-format - '<i>/<N>' _ru_ci --require --shard 1/x
  _mg_neg usage-shard-two-slashes _rs_usage u-shard-format - '<i>/<N>' _ru_ci --require --shard 1/2/3
  _mg_neg usage-shard-and-merge _rs_usage u-shard-merge - 'exclusive' _ru_ci --merge --shard 1/2 a
  _mg_neg usage-shard-with-selftest _rs_usage u-shard-selftest - 'with --selftest' _ru_ci --selftest --shard 1/2
  _mg_neg usage-shard-with-changed _rs_usage u-shard-changed - 'cannot be combined with --changed' _ru_ci --require --shard 1/2 --changed f
  _mg_neg usage-merge-with-changed _rs_usage u-merge-changed - 'cannot be combined with --changed' _ru_ci --merge --changed f a
  _mg_neg usage-shard-without-require _rs_usage u-shard-require - 'needs --require' _ru_ci --shard 1/2

  # -- the selection: an argument, never the environment; the battery row is never run in a shard ----------------------
  printf '#!/bin/sh\necho "OK: stub verified"\nexit 0\n' > "$_vsd/ok.sh"
  printf '#!/bin/sh\ntouch "%s/aa-ran"\necho "OK: stub battery"\nexit 0\n' "$_vsd" > "$_vsd/aa-ran.sh"
  printf '%s\n' "check control r1 sh $_vsd/ok.sh" "check control r2 sh $_vsd/ok.sh" "check doc r3 sh $_vsd/ok.sh" \
    "check control agent-autonomy --kitselftest sh $_vsd/aa-ran.sh" "check control r5 sh $_vsd/ok.sh" "check control r6 sh $_vsd/ok.sh" \
    "check control r7 sh $_vsd/ok.sh" > "$_vsd/sel-registry.sh"
  # (the decoys are the option's would-be variable names and the internals: all must be overwritten or ignored)
  _sr_run() {  # <script> <args...> : a stub-registry run (a test seam, so it ends UNVERIFIED), decoy environment
    _sr_s=$1; shift
    ( cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS -u _VS_ROWFD VERIFY_SELFTEST_REGISTRY="$_vsd/sel-registry.sh" VERIFY_SHARD=3/3 SHARD=1/1 SHARDS=3 \
        SHARD_N=9 SHARD_I=9 _rs_idx=7 _rs_rows=" 9:decoy" sh "$_sr_s" "$@" 2>&1 ) || true
  }
  _sr_run_quiet() {  # <script> <args...> : _sr_run with stderr discarded (the row-start line must not be on stdout)
    _sr_s=$1; shift
    ( cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS -u _VS_ROWFD VERIFY_SELFTEST_REGISTRY="$_vsd/sel-registry.sh" VERIFY_SHARD=3/3 SHARD=1/1 SHARDS=3 \
        SHARD_N=9 SHARD_I=9 _rs_idx=7 _rs_rows=" 9:decoy" sh "$_sr_s" "$@" 2>/dev/null ) || true
  }
  _sr_rows() { printf '%s\n' "$1" | grep -E '^  \[(control|doc)\] ' | sed 's/  */ /g'; }
  _sr_sc=$_vsd/repo/conformance/verify.sh
  rm -f "$_vsd/aa-ran"
  _sr_all=$(_sr_run "$_sr_sc" --require)
  [ -f "$_vsd/aa-ran" ] || _vs_die "ROW-SHARDS(selection): the plain stub run never ran the battery row (the marker leg is vacuous)"
  [ "$(_sr_rows "$_sr_all" | grep -c '')" = 7 ] || _vs_die "ROW-SHARDS(selection): a plain run under decoy variables did not print all 7 rows" "$_sr_all"
  if printf '%s\n' "$_sr_all" | grep -Eq 'JOIN|^Shard-'; then _vs_die "ROW-SHARDS(selection): a plain run printed a JOIN or Shard- line — it is no longer today's output"; fi
  rm -f "$_vsd/aa-ran"
  _sr_s1=$(_sr_run "$_sr_sc" --require --shard 1/3); _sr_s2=$(_sr_run "$_sr_sc" --require --shard 2/3); _sr_s3=$(_sr_run "$_sr_sc" --require --shard 3/3)
  [ ! -f "$_vsd/aa-ran" ] || _vs_die "ROW-SHARDS(selection): a row shard RAN the battery row — it is graded by the join, never in a shard"
  [ "$(_sr_rows "$_sr_s1")" = "$(printf '%s\n' ' [control] r1 PASS' ' [control] agent-autonomy JOIN' ' [control] r7 PASS')" ] || _vs_die "ROW-SHARDS(selection): shard 1/3 did not render rows 1, 4 (JOIN) and 7" "$(_sr_rows "$_sr_s1")"
  [ "$(_sr_rows "$_sr_s2")" = "$(printf '%s\n' ' [control] r2 PASS' ' [control] r5 PASS')" ] || _vs_die "ROW-SHARDS(selection): shard 2/3 did not render rows 2 and 5" "$(_sr_rows "$_sr_s2")"
  [ "$(_sr_rows "$_sr_s3")" = "$(printf '%s\n' ' [doc] r3 PASS' ' [control] r6 PASS')" ] || _vs_die "ROW-SHARDS(selection): shard 3/3 did not render rows 3 and 6" "$(_sr_rows "$_sr_s3")"
  printf '%s\n' "$_sr_s1" | grep -qx 'Shard-rows: 1/3 1:r1 4:agent-autonomy 7:r7' || _vs_die "ROW-SHARDS(selection): shard 1/3's Shard-rows line is wrong" "$_sr_s1"
  printf '%s\n' "$_sr_s2" | grep -qx 'Shard-rows: 2/3 2:r2 5:r5' || _vs_die "ROW-SHARDS(selection): shard 2/3's Shard-rows line is wrong" "$_sr_s2"
  printf '%s\n' "$_sr_s1" | grep -qx 'Shard-counts: controls=2 docs=0 unverified=0 nas=0 failed=0 misconfigured=0 ctrl_fail=0' || _vs_die "ROW-SHARDS(selection): shard 1/3's counters are wrong (the battery row is counted by the join, not here)" "$_sr_s1"
  # SWAS-1215: a shard names each row it runs on stderr (not the JOIN row); a plain run and stdout carry no such line
  [ "$(printf '%s\n' "$_sr_s1" | grep '^row starting: ')" = "$(printf '%s\n' 'row starting: r1' 'row starting: r7')" ] || _vs_die "ROW-SHARDS(RS-START-1): shard 1/3 did not name exactly rows r1 then r7 (and not the JOIN row)" "$_sr_s1"
  if printf '%s\n' "$_sr_all" | grep -q '^row starting:'; then _vs_die "ROW-SHARDS(RS-START-2): a plain run printed a row-starting line" "$_sr_all"; fi
  _sr_q=$(_sr_run_quiet "$_sr_sc" --require --shard 1/3)
  if printf '%s\n' "$_sr_q" | grep -q '^row starting:'; then _vs_die "ROW-SHARDS(RS-START-3): the row-starting line is on stdout, not stderr" "$_sr_q"; fi
  [ "$(_sr_rows "$_sr_q")" = "$(printf '%s\n' ' [control] r1 PASS' ' [control] agent-autonomy JOIN' ' [control] r7 PASS')" ] || _vs_die "ROW-SHARDS(RS-START-3): shard 1/3 with stderr discarded did not still render its rows" "$(_sr_rows "$_sr_q")"
  # the mutants of the two selection lines are process-level: a mutated COPY of this script runs the same shards
  _sr_mutmk() {  # <tag> <sed-expr> : write the copy of this script with MG:<tag> edited (it must differ)
    sed "/# MG:$1\$/$2" "$_SELF" > "$_vsd/repo/conformance/verify-mut.sh"
    if cmp -s "$_SELF" "$_vsd/repo/conformance/verify-mut.sh"; then _vs_die "ROW-SHARDS($1): no mutant — no line tagged MG:$1 is changed by the edit"; fi
  }
  rm -f "$_vsd/aa-ran"; _sr_mutmk joinrow 's/return 0/:/'
  _sr_m=$(_sr_run "$_vsd/repo/conformance/verify-mut.sh" --require --shard 1/3)
  [ -f "$_vsd/aa-ran" ] || _vs_die "ROW-SHARDS(joinrow): the MUTANT (a shard that runs the battery row) did not run it — the leg does not prove the JOIN line"
  _sr_mutmk select 's/-ne/-eq/'
  _sr_m=$(_sr_run "$_vsd/repo/conformance/verify-mut.sh" --require --shard 2/3)
  [ "$(_sr_rows "$_sr_m")" != "$(_sr_rows "$_sr_s2")" ] || _vs_die "ROW-SHARDS(select): the MUTANT (the wrong rows) rendered shard 2/3's rows — the leg does not prove the selection line"
  rm -f "$_vsd/repo/conformance/verify-mut.sh" "$_vsd/aa-ran"

  # -- SWAS-1371 SB1-SB4: the heavy rows are dealt apart by _vs_shard_of, the one function the runner and the merge share ----------
  # SB1: for N = 1..4, every row of a registry maps to exactly one shard in 1..N (so the shards partition it). The positive legs run on the REAL
  # registry and on sb3.ok.reg (every VS_HEAVY name, so the heavy branch is exercised on any tree); the mutant leg runs on sb3.ok.reg alone.
  : > "$_vsd/sb3.ok.reg"; _sb_k=0
  for _sb_h in $VS_HEAVY; do _sb_k=$((_sb_k+1)); printf '%s:%s\n' "$_sb_k" "$_sb_h" >> "$_vsd/sb3.ok.reg"; done
  _sb1() {  # <registry-file> : rc 0 when every row maps into 1..N for N = 1..4; else rc 1 with the reason in _sb1_why
    for _sb_n in 1 2 3 4; do
      while IFS=: read -r _sb_o _sb_nm; do
        _sb_s=$(_vs_shard_of "$_sb_o" "$_sb_nm" "$_sb_n")
        case "$_sb_s" in
          ''|*[!0-9]*) _sb1_why="_vs_shard_of printed '$_sb_s' for $_sb_o:$_sb_nm at N=$_sb_n, not one shard number"; return 1 ;;
        esac
        if [ "$_sb_s" -lt 1 ] || [ "$_sb_s" -gt "$_sb_n" ]; then _sb1_why="the row $_sb_o:$_sb_nm maps to shard $_sb_s, outside 1..$_sb_n"; return 1; fi
      done < "$1"
    done
    return 0
  }
  _sb1 "$_vsd/live.reg" || _vs_die "ROW-SHARDS(SB1): $_sb1_why"
  _sb1 "$_vsd/sb3.ok.reg" || _vs_die "ROW-SHARDS(SB1): $_sb1_why"
  # the mutant: the snake's reverse leg is off by one, so a heavy row in an odd round falls to shard N+1 (at N = 1: promotion-verify, shard 2)
  _ng_m=$(_mg_mut _vs_shard_of heavy 's/\$3 - _vo_p % \$3/$3 - _vo_p % $3 + 1/') || _vs_die "ROW-SHARDS(SB1): no mutant — _vs_shard_of has no line tagged MG:heavy that the edit changes"
  if ( eval "$_ng_m"; _sb1 "$_vsd/sb3.ok.reg" ); then _vs_die "ROW-SHARDS(SB1): the MUTANT (a shard outside 1..N) still passed — the leg does not prove the range"; fi
  # SB2: on the real registry, promotion-verify and prepush-lane land on different shards for N = 3 and N = 4 (their ordinals collide mod 3).
  _sb2() {  # <promotion-verify-ordinal> <prepush-lane-ordinal> : rc 0 when both heavy rows get different shards at N = 3 and N = 4
    for _sb2_n in 3 4; do
      if [ "$(_vs_shard_of "$1" promotion-verify "$_sb2_n")" = "$(_vs_shard_of "$2" prepush-lane "$_sb2_n")" ]; then return 1; fi
    done
    return 0
  }
  # the live leg runs on a kit tree only (as SB3's anchor): an adopter tree's registry need not hold either row
  if [ -f conformance/verify-kitself.rows ]; then
    _sb_pv=$(sed -n 's/^\([0-9][0-9]*\):promotion-verify$/\1/p' "$_vsd/live.reg"); _sb_pl=$(sed -n 's/^\([0-9][0-9]*\):prepush-lane$/\1/p' "$_vsd/live.reg")
    [ -n "$_sb_pv" ] && [ -n "$_sb_pl" ] || _vs_die "ROW-SHARDS(SB2): the kit registry lists no promotion-verify or no prepush-lane row"
    _sb2 "$_sb_pv" "$_sb_pl" || _vs_die "ROW-SHARDS(SB2): promotion-verify and prepush-lane share a shard at N=3 or N=4"
  fi
  # the mutant: the heavy branch's name test never matches, so every row falls to the ordinal deal. It runs on FIXED ordinals that collide under
  # that deal at both N (1 and 13 are both 1 mod 3 and 1 mod 4), so a live row added or removed elsewhere never moves it.
  _sb2 1 13 || _vs_die "ROW-SHARDS(SB2): the real _vs_shard_of did not separate ordinals 1 and 13 at N=3 and N=4"
  _ng_m=$(_mg_mut _vs_shard_of heavy 's/"\$_vo_h" = "\$2"/-z x/') || _vs_die "ROW-SHARDS(SB2): no mutant — _vs_shard_of has no line tagged MG:heavy that the edit changes"
  if ( eval "$_ng_m"; _sb2 1 13 ); then _vs_die "ROW-SHARDS(SB2): the MUTANT (the heavy deal dropped) still separated the two rows — the leg does not prove that line"; fi
  # SB3: a VS_HEAVY name that is not a registry row is refused (the fixture lists every VS_HEAVY name but shellcheck)
  grep -v ':shellcheck$' "$_vsd/sb3.ok.reg" > "$_vsd/sb3.reg"
  _sb_why=$(_vs_heavy_check "$_vsd/sb3.ok.reg") || _vs_die "ROW-SHARDS(SB3 anchor): a registry holding every VS_HEAVY name was REFUSED ($_sb_why)"
  if [ -f conformance/verify-kitself.rows ]; then _sb_why=$(_vs_heavy_check "$_vsd/live.reg") || _vs_die "ROW-SHARDS(SB3 anchor): the kit tree's registry lacks a VS_HEAVY name ($_sb_why)"; fi
  _mg_neg SB3 _vs_heavy_check heavy-stale - 'VS_HEAVY names shellcheck, which is not a registry row' _vs_heavy_check "$_vsd/sb3.reg"
  # SB4: --merge accepts records dealt by _vs_shard_of and refuses one whose heavy row follows the ordinal deal (MG:foreign)
  printf '%s\n' 1:alpha 2:prepush-lane 3:promotion-verify 4:agent-autonomy 5:beta > "$_vsd/sb4.reg"
  _sb4_v() {  # <records...> : _mg_validate against the SB4 registry
    rm -rf "$_sr_wd"; mkdir "$_sr_wd"
    _mg_validate "$_sr_wd" "$_fo_hd" "$_fo_sf" "$_fo_dt" "$_sr_t1" "$_vsd/sb4.reg" "$@"
  }
  _sr_rec "$_vsd/sb4-a1.rec" 1/2 "$_sr_t1" 1:alpha 2:prepush-lane 5:beta
  _sr_rec "$_vsd/sb4-a2.rec" 2/2 "$_sr_t1" 3:promotion-verify 4:agent-autonomy
  _sr_why=$(_sb4_v "$_vsd/sb4-a1.rec" "$_vsd/sb4-a2.rec") || _vs_die "ROW-SHARDS(SB4 anchor): the records dealt by _vs_shard_of were REFUSED" "$_sr_why"
  _sr_rec "$_vsd/sb4-b1.rec" 1/2 "$_sr_t1" 1:alpha 3:promotion-verify 5:beta
  _sr_rec "$_vsd/sb4-b2.rec" 2/2 "$_sr_t1" 2:prepush-lane 4:agent-autonomy
  _mg_neg SB4 _mg_validate foreign - 'owned by another shard' _sb4_v "$_vsd/sb4-b1.rec" "$_vsd/sb4-b2.rec"

  # -- end to end in the fixture repo: the writer's shard header, the merge equals one run (C6), the join row (C8) -----
  # The battery stub exists BEFORE the records are written (an untracked file is in the working-tree checksum).
  # The battery stub is the DELIBERATELY FAILING row of the fixture: it exits 1, so a FAIL-class row (with its diagnostic block and a
  # non-zero rc) is exercised end to end whichever shell runs the other rows (bash: a missing script is rc 127 = FAIL; dash: rc 2 =
  # UNVERIFIED under --require). It is replaced by a passing stub before the legs that need a PASS.
  printf '%s\n' '#!/bin/sh' "echo \"\$*\" > $_vsd/aa-args" 'echo "FAIL: planted battery row"' 'exit 1' > "$_vsd/repo/conformance/agent-autonomy.sh"
  # The fixture is an adopter tree and verify.sh no longer carries any --kitself row (they N-A'd here by flag), so the N-A rendering the
  # parity leg must cover comes from a self-declared skip: two rows run this stub, which prints the skip idiom and exits 0 (C6 renders N-A).
  printf '%s\n' '#!/bin/sh' 'echo "N/A: fixture self-skip"' 'exit 0' > "$_vsd/repo/conformance/hardlink-integrity.sh"
  # What the parity leg compares must cover every rendering: the whole registry, an N-A row, a FAIL-class row, its diagnostic block, rc != 0.
  # _sr_anchor <plain-output> <rc> <registry-rows>
  _sr_anchor() {
    [ "$(printf '%s\n' "$1" | grep -Ec '^  \[(control|doc)\] ')" = "$3" ] || { echo "the plain fixture run did not render one line per registry row"; return 1; }   # MG:anchor-rows
    [ "$(printf '%s\n' "$1" | grep -Ec '^  \[(control|doc)\] .* N-A$')" -gt 0 ] || { echo "the plain fixture run has no N-A row"; return 1; }   # MG:anchor-na
    [ "$(printf '%s\n' "$1" | grep -Ec '^  \[(control|doc)\] .* (FAIL|UNVERIFIED|MISCONFIGURED)$')" -gt 0 ] || { echo "the plain fixture run has no FAIL, UNVERIFIED or MISCONFIGURED row"; return 1; }   # MG:anchor-fail
    printf '%s\n' "$1" | grep -q '^      ── ' || { echo "the plain fixture run printed no diagnostic block"; return 1; }   # MG:anchor-diag
    [ "$2" != 0 ] || { echo "the plain fixture run exited 0"; return 1; }   # MG:anchor-rc
    return 0
  }
  _sr_ao=$(printf '%s\n' '  [control] a    PASS' '  [control] b    N-A' '  [control] c    FAIL' '      ── c output ──────')
  _sr_an=$(printf '%s\n' '  [control] a    PASS' '  [control] c    FAIL' '      ── c output ──────')
  _sr_af=$(printf '%s\n' '  [control] a    PASS' '  [control] b    N-A' '      ── c output ──────')
  _sr_ad=$(printf '%s\n' '  [control] a    PASS' '  [control] b    N-A' '  [control] c    FAIL')
  _sr_why=$(_sr_anchor "$_sr_ao" 1 3) || _vs_die "ROW-SHARDS(parity anchor): a complete plain output was refused ($_sr_why)"
  _mg_neg anchor-rows _sr_anchor anchor-rows - 'one line per registry row' _sr_anchor "$_sr_ao" 1 4
  _mg_neg anchor-no-na _sr_anchor anchor-na - 'no N-A row' _sr_anchor "$_sr_an" 1 2
  _mg_neg anchor-no-fail-class _sr_anchor anchor-fail - 'no FAIL, UNVERIFIED or MISCONFIGURED row' _sr_anchor "$_sr_af" 1 2
  _mg_neg anchor-no-diagnostic _sr_anchor anchor-diag - 'no diagnostic block' _sr_anchor "$_sr_ad" 1 3
  _mg_neg anchor-rc-zero _sr_anchor anchor-rc - 'exited 0' _sr_anchor "$_sr_ao" 0 3
  mkdir "$_vsd/shards"
  _vs_child '' --require
  _sr_plain=$_vc_out; _sr_plain_rc=$_vc_rc
  _sr_why=$(_sr_anchor "$_sr_plain" "$_sr_plain_rc" "$(grep -c '' "$_vsd/fx.reg")") || _vs_die "ROW-SHARDS(parity): $_sr_why (the parity leg would not cover every rendering)" "rc $_sr_plain_rc" "$(printf '%s\n' "$_sr_plain" | sed -n '1,8p')"
  printf '%s\n' "$_sr_plain" | grep -Eq '^  \[control\] +agent-autonomy +FAIL$' || _vs_die "ROW-SHARDS(parity): the planted battery row did not render FAIL in the plain run" "$(printf '%s\n' "$_sr_plain" | grep agent-autonomy)"
  rm -f "$_vsd/aa-args"
  _vs_child '' --require --shard 1/2 --output-file "$_vsd/shards/a.rec" --timing-file "$_vsd/shards/a.rec.timing"
  printf '%s\n' "$_vc_out" | grep -q '^row starting:' || _vs_die "ROW-SHARDS(RS-START-5): a recorded shard printed no row-starting line"
  _vs_child '' --require --shard 2/2 --output-file "$_vsd/shards/b.rec" --timing-file "$_vsd/shards/b.rec.timing"
  [ -f "$_vsd/shards/a.rec" ] && [ -f "$_vsd/shards/b.rec" ] || _vs_die "ROW-SHARDS(writer): a shard run wrote no record"
  _sr_hd=$(git -C "$_vsd/repo" rev-parse HEAD); _sr_tr=$(git -C "$_vsd/repo" write-tree)
  _sr_sf=$(cksum < "$_vsd/repo/conformance/verify.sh" | tr ' ' '-')
  _sr_dt=$(git -C "$_vsd/repo" status --porcelain --untracked-files=all | cksum | tr ' ' '-')
  sed -n 1p "$_vsd/shards/a.rec" | grep -q " shard=1/2 tree=$_sr_tr\$" || _vs_die "ROW-SHARDS(writer): the shard record's header does not end in ' shard=1/2 tree=<this tree>'" "$(sed -n 1p "$_vsd/shards/a.rec")"
  _sr_why=$(_vs_record_check "$_vsd/shards/a.rec" "$_sr_hd" "$_sr_sf" "$_sr_dt" shard) || _vs_die "ROW-SHARDS(writer): the writer's own shard record was REFUSED by the reader ($_sr_why)"
  _sr_why=$(_vs_record_check "$_vsd/shards/a.rec" "$_sr_hd" "$_sr_sf" "$_sr_dt") && _vs_die "ROW-SHARDS(writer): --selftest --from-output would grade a SHARD record as a full run"
  [ "$(cat "$_vsd/shards/a.rec" "$_vsd/shards/b.rec" | grep -Ec '^  \[control\] +agent-autonomy +JOIN$')" = 1 ] || _vs_die "ROW-SHARDS(writer): the battery row is not written JOIN in exactly one record"
  [ ! -f "$_vsd/aa-args" ] || _vs_die "ROW-SHARDS(writer): a shard run executed the battery row (the stub recorded its arguments)"
  if cat "$_vsd/shards/a.rec" "$_vsd/shards/b.rec" | grep -q '^row starting:'; then _vs_die "ROW-SHARDS(RS-START-4): a shard record holds a row-starting line (it must go to the writer's stderr, outside the record)"; fi
  _vs_child '' --merge "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  [ "$_vc_rc" = "$_sr_plain_rc" ] || _vs_die "ROW-SHARDS(parity): the merge exited $_vc_rc, the plain run $_sr_plain_rc"
  if [ "$_vc_out" != "$_sr_plain" ]; then
    printf '%s\n' "$_sr_plain" > "$_vsd/parity.plain"; printf '%s\n' "$_vc_out" > "$_vsd/parity.merge"
    _vs_die "ROW-SHARDS(parity): the merged output is not the plain run's output, byte for byte" "$(diff "$_vsd/parity.plain" "$_vsd/parity.merge" | head -n 12)"
  fi
  [ "$(cat "$_vsd/aa-args")" = "" ] || _vs_die "ROW-SHARDS(parity): without --battery the battery row did not run as today's bare row (arguments: $(cat "$_vsd/aa-args"))"
  # the flags are refused with exit 2 before anything runs, by the real argument path
  _vs_child '' --require --shard 3/2
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(usage): --shard 3/2 exited $_vc_rc, not 2"
  printf '%s\n' "$_vc_out" | grep -q '^verify: usage error' || _vs_die "ROW-SHARDS(usage): the refusal is not a 'verify: usage error' line" "$_vc_out"
  if printf '%s\n' "$_vc_out" | grep -q 'Conformance verification'; then _vs_die "ROW-SHARDS(usage): a refused --shard started the aggregate"; fi
  _vs_child '' --merge --bogus "$_vsd/shards/a.rec"
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(usage): --merge with an unknown flag exited $_vc_rc, not 2"
  _vs_child '' --require --output-file "$_vsd/never.rec" --merge "$_vsd/shards/a.rec"
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(usage): --merge after another word exited $_vc_rc, not 2"
  # nothing is printed by a refused merge (not even the heading), and the refusals are exit 1 (a seam: 2)
  _vs_child '' --merge "$_vsd/shards/a.rec"
  [ "$_vc_rc" = 1 ] || _vs_die "ROW-SHARDS(refusal): a merge of one of two records exited $_vc_rc, not 1"
  printf '%s\n' "$_vc_out" | grep -q 'missing coordinate' || _vs_die "ROW-SHARDS(refusal): the refusal does not name the missing coordinate" "$_vc_out"
  if printf '%s\n' "$_vc_out" | grep -q 'Conformance verification'; then _vs_die "ROW-SHARDS(refusal): a refused merge printed rows"; fi
  _vs_child "VERIFY_SELFTEST_REGISTRY=$_vsd/sel-registry.sh" --merge "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(refusal): a merge under a test seam exited $_vc_rc, not 2"
  printf '%s\n' "$_vc_out" | grep -q 'REFUSED (a test seam is active' || _vs_die "ROW-SHARDS(refusal): a merge under a test seam was not refused by name" "$_vc_out"
  _ng_m=$(_mg_mut _mg_main seam) || _vs_die "ROW-SHARDS(seam): no mutant — _mg_main has no line tagged MG:seam"
  SEAM_ACTIVE=x; _sr_sm=$( eval "$_ng_m"; MERGE_RECS=""; _mg_main 2>&1 ) || true; SEAM_ACTIVE=
  case "$_sr_sm" in
    *'REFUSED (a test seam is active'*) _vs_die "ROW-SHARDS(seam): the MUTANT (_mg_main without MG:seam) still refused the seam — the leg does not prove that line" ;;
  esac
  # C8 end to end: the battery directory's records go to `agent-autonomy.sh --join`, and N-A can never stand
  mkdir -p "$_vsd/bat2"; : > "$_vsd/bat2/x.rec"
  printf '%s\n' '#!/bin/sh' "echo \"\$*\" > $_vsd/aa-args" 'echo "OK: stub joined"' 'exit 0' > "$_vsd/repo/conformance/agent-autonomy.sh"
  _vs_child '' --merge --battery "$_vsd/bat2" "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  printf '%s\n' "$_vc_out" | grep -Eq '^  \[control\] +agent-autonomy +PASS$' || _vs_die "ROW-SHARDS(C8): a passing joined battery did not render PASS" "$(printf '%s\n' "$_vc_out" | grep agent-autonomy)"
  [ "$(cat "$_vsd/aa-args")" = "--join $_vsd/bat2/x.rec" ] || _vs_die "ROW-SHARDS(C8): the battery row was not run as 'agent-autonomy.sh --join <the *.rec files>'" "got: $(cat "$_vsd/aa-args")"
  printf '%s\n' '#!/bin/sh' 'echo "N/A: deferred to a CI job"' 'exit 0' > "$_vsd/repo/conformance/agent-autonomy.sh"
  _vs_child '' --merge --battery "$_vsd/bat2" "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  printf '%s\n' "$_vc_out" | grep -Eq '^  \[control\] +agent-autonomy +FAIL$' || _vs_die "ROW-SHARDS(C8): a joined battery that answered N/A did not render FAIL" "$(printf '%s\n' "$_vc_out" | grep agent-autonomy)"
  if printf '%s\n' "$_vc_out" | grep -Eq '^  \[control\] +agent-autonomy +N-A$'; then _vs_die "ROW-SHARDS(C8): the joined battery row rendered N-A — adopter-census would need an exemption"; fi
  _c8na=$(printf '%s\n' "$_vc_out" | grep -Ec '^  \[(control|doc)\] .* N-A$') || true
  printf '%s\n' "$_vc_out" | grep '^Summary:' | grep -q "· $_c8na n/a ·" || _vs_die "ROW-SHARDS(C8): the Summary's n/a count and the N-A rows differ after the rewrite"
  # ...but WITHOUT --battery (the kit tree's merge, whose battery defers to guard-battery) a deferral stays the N-A it is today
  _vs_child '' --merge "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  printf '%s\n' "$_vc_out" | grep -Eq '^  \[control\] +agent-autonomy +N-A$' || _vs_die "ROW-SHARDS(C8): without --battery a deferred battery row no longer renders N-A (the kit tree's merge would turn red)"
  printf '%s\n' '#!/bin/sh' 'echo "FAIL: stub"' 'exit 1' > "$_vsd/repo/conformance/agent-autonomy.sh"
  _vs_child '' --merge --battery "$_vsd/bat2" "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  printf '%s\n' "$_vc_out" | grep -Eq '^  \[control\] +agent-autonomy +FAIL$' || _vs_die "ROW-SHARDS(C8): a failing joined battery did not render FAIL" "$(printf '%s\n' "$_vc_out" | grep agent-autonomy)"
  _vs_child '' --merge --battery "$_vsd/emptybat" "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  [ "$_vc_rc" = 1 ] || _vs_die "ROW-SHARDS(refusal): a --battery directory with no record exited $_vc_rc, not 1"
  printf '%s\n' "$_vc_out" | grep -q 'holds no \*.rec' || _vs_die "ROW-SHARDS(refusal): the empty battery directory was not named" "$_vc_out"
  printf '%s\n' '#!/bin/sh' 'echo "OK: stub joined"' 'exit 0' > "$_vsd/repo/conformance/agent-autonomy.sh"
  # section 7 end to end: every registry row is timed exactly once across the shards' files and the merge's own join row
  rm -f "$_vsd/t-all.tsv"
  _vs_child '' --merge --timing-file "$_vsd/t-all.tsv" "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  [ "$(cut -f1 "$_vsd/t-all.tsv" | LC_ALL=C sort)" = "$(sed 's/^[0-9]*://' "$_vsd/fx.reg" | LC_ALL=C sort)" ] || _vs_die "ROW-SHARDS(timing): the merged timing file does not hold each registry row exactly once"
  # SB5 (SWAS-1371 E1, end to end): the two CALLERS of _vs_heavy_check. An empty conformance/verify-kitself.rows makes the fixture a kit tree
  # whose registry lacks every VS_HEAVY name, so a shard and a merge must each refuse (exit 2, one VS_HEAVY line) before any row runs.
  # Each caller line has a process-level mutant (MG:heavy-shard, MG:heavy-merge): its test is flipped, so the refusal never fires.
  : > "$_vsd/repo/conformance/verify-kitself.rows"
  _vs_child '' --require --shard 1/2
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(SB5): a shard on a kit tree with a stale VS_HEAVY name exited $_vc_rc, not 2" "$_vc_out"
  printf '%s\n' "$_vc_out" | grep -q 'VS_HEAVY names' || _vs_die "ROW-SHARDS(SB5): the shard refusal does not name VS_HEAVY" "$_vc_out"
  if printf '%s\n' "$_vc_out" | grep -q 'Conformance verification'; then _vs_die "ROW-SHARDS(SB5): a refused shard started the aggregate"; fi
  _vs_child '' --merge "$_vsd/shards/a.rec" "$_vsd/shards/b.rec"
  [ "$_vc_rc" = 2 ] || _vs_die "ROW-SHARDS(SB5): a merge on a kit tree with a stale VS_HEAVY name exited $_vc_rc, not 2" "$_vc_out"
  printf '%s\n' "$_vc_out" | grep -q 'VS_HEAVY names' || _vs_die "ROW-SHARDS(SB5): the merge refusal does not name VS_HEAVY" "$_vc_out"
  _sr_mutmk heavy-shard 's/if ! _vh_why=/if _vh_why=/'
  _sr_m=$(_sr_run "$_vsd/repo/conformance/verify-mut.sh" --require --shard 1/2)
  if printf '%s\n' "$_sr_m" | grep -q 'VS_HEAVY names'; then _vs_die "ROW-SHARDS(SB5): the MUTANT (the shard's stale check flipped) still refused — the leg does not prove that line"; fi
  _sr_mutmk heavy-merge 's/if ! _mm_hv=/if _mm_hv=/'
  _sr_m=$( cd "$_vsd/repo" && env -u CI -u GITHUB_ACTIONS -u VERIFY_SELFTEST_REGISTRY sh "$_vsd/repo/conformance/verify-mut.sh" --merge "$_vsd/shards/a.rec" "$_vsd/shards/b.rec" 2>&1 ) || true
  if printf '%s\n' "$_sr_m" | grep -q 'VS_HEAVY names'; then _vs_die "ROW-SHARDS(SB5): the MUTANT (the merge's stale check flipped) still refused — the leg does not prove that line"; fi
  rm -f "$_vsd/repo/conformance/verify-kitself.rows" "$_vsd/repo/conformance/verify-mut.sh"
  rm -rf "$_vsd/shards" "$_vsd/bat" "$_vsd/bat2" "$_vsd/emptybat" "$_sr_wd"

  # -- CI-SHAPE: the merged job keeps BOTH steps and they name the SAME record --------------------------------------
  # Kit tree only (disclosed N/A elsewhere, as the --kitself rows). Three fixtures, then the live ci.yml.
  _cs_good='    steps:
      - run: sh conformance/verify.sh --require --output-file "$RUNNER_TEMP/v.out"
      - name: grade
        if: ${{ !cancelled() }}
        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/v.out"
      # sh conformance/verify.sh --selftest   (a COMMENTED bare line must not count)'
  _cs_expect() {  # <label> <yaml-body> <ok|bad>
    printf 'jobs:\n  cf-x:\n%s\n' "$2" > "$_vsd/ci-fixture.yml"
    if _cs_r=$(_vs_ci_shape "$_vsd/ci-fixture.yml"); then _cs_ok=ok; else _cs_ok=bad; fi
    [ "$_cs_ok" = "$3" ] || _vs_die "CI-SHAPE($1): graded '$_cs_ok', want '$3'" "reason: $_cs_r"
    case "$_cs_r" in
      *"${4:-}"*) ;;
      *) _vs_die "CI-SHAPE($1): refused for the wrong reason" "want: $4" "got: $_cs_r" ;;
    esac
  }
  _cs_expect 'flag present' "$_cs_good" ok
  _cs_expect 'flag dropped' '    steps:
      - run: sh conformance/verify.sh --require --output-file "$RUNNER_TEMP/v.out"
      - run: sh conformance/verify.sh --selftest' bad
  _cs_expect 'grading step deleted' '    steps:
      - run: sh conformance/verify.sh --require --output-file "$RUNNER_TEMP/v.out"' bad
  _cs_expect 'extra bare selftest line' "$_cs_good
      - run: sh conformance/verify.sh --selftest" bad
  _cs_expect 'different record path' '    steps:
      - run: sh conformance/verify.sh --require --output-file "$RUNNER_TEMP/v.out"
      - run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/other.out"' bad
  # A NEUTRALISED grading step is as dark as a deleted one (review M1): each fixture changes ONE thing in the good
  # pair, and the reason must name the disqualifier. continue-on-error and a step `if:` other than the exact
  # !cancelled() expression stop the step from ever failing the job; a shell tail after the command masks its status.
  _cs_req='      - run: sh conformance/verify.sh --require --output-file "$RUNNER_TEMP/v.out"'
  _cs_gr='        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/v.out"'
  _cs_expect 'continue-on-error on the step' "    steps:
$_cs_req
      - name: grade
        if: \${{ !cancelled() }}
        continue-on-error: true
$_cs_gr" bad 'the grading step sets continue-on-error'
  _cs_expect 'continue-on-error on the job' "    continue-on-error: true
    steps:
$_cs_req
      - name: grade
        if: \${{ !cancelled() }}
$_cs_gr" bad 'job cf-x sets continue-on-error'
  _cs_expect 'step if: false' "    steps:
$_cs_req
      - name: grade
        if: false
$_cs_gr" bad 'an if: other than exactly'
  _cs_expect 'command || true' "    steps:
$_cs_req
      - name: grade
        if: \${{ !cancelled() }}
$_cs_gr || true" bad 'can mask its exit status'
  _cs_expect 'continue-on-error: false is allowed' "    steps:
$_cs_req
      - name: grade
        if: \${{ !cancelled() }}
        continue-on-error: false
$_cs_gr" ok
  # SWAS-1050 E13: the ONE exception, plant-proof's pinned scope pair. Each cell changes one thing in the good pair; the kill list is
  # in the design of record (hermetic-manifest-1050-errata E13), the awk lines carry their mutant ids (M106 to M113), and the mutants run below.
  _cs_ppjob() {  # <job-id> <first-step extra line> <recorder if line> <steps between> <grade if line> ; an argument may be empty
    printf '  %s:\n    steps:\n      - name: PP scope\n%s\n      - name: record\n%s\n        run: sh conformance/verify.sh --merge --output-file "$RUNNER_TEMP/pp.out" "$RUNNER_TEMP"/r/*.rec\n%s\n      - name: grade\n%s\n        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/pp.out"' "$1" "$2" "$3" "$4" "$5"
  }
  _cs_ppid='        id: scope'
  _cs_ppin="        if: steps.scope.outputs.in_scope != 'false'"
  _cs_ppx='an if: other than exactly'
  _cs_b_ok=$(_cs_ppjob plant-proof "$_cs_ppid" "$_cs_ppin" '' "$_cs_ppin")
  _cs_b_job=$(_cs_ppjob cf-pp "$_cs_ppid" "$_cs_ppin" '' "$_cs_ppin")
  _cs_b_if=$(_cs_ppjob plant-proof "$_cs_ppid" "$_cs_ppin" '' "        if: steps.scope.outputs.in_scope == 'true'")
  _cs_b_rec=$(_cs_ppjob plant-proof "$_cs_ppid" '' '' "$_cs_ppin")
  _cs_b_recif=$(_cs_ppjob plant-proof "$_cs_ppid" '        if: always()' '' "$_cs_ppin")
  _cs_b_gap=$(_cs_ppjob plant-proof "$_cs_ppid" "$_cs_ppin" '      - name: gap
        run: echo gap' "$_cs_ppin")
  _cs_b_false=$(_cs_ppjob plant-proof "$_cs_ppid" '        if: false' '' '        if: false')
  _cs_b_noscope=$(_cs_ppjob plant-proof '        run: echo noscope' "$_cs_ppin" '' "$_cs_ppin")
  _cs_b_2rec=$(_cs_ppjob plant-proof "$_cs_ppid" "$_cs_ppin" "      - name: record again
$_cs_ppin
        run: sh conformance/verify.sh --merge --output-file \"\$RUNNER_TEMP/pp.out\" \"\$RUNNER_TEMP\"/r/*.rec" "$_cs_ppin")
  _cs_expect 'CS-PP-OK' "$_cs_b_ok" ok
  _cs_expect 'CS-PP-JOB' "$_cs_b_job" bad "$_cs_ppx"
  _cs_expect 'CS-PP-IF' "$_cs_b_if" bad "$_cs_ppx"
  _cs_expect 'CS-PP-REC' "$_cs_b_rec" bad "$_cs_ppx"
  _cs_expect 'CS-PP-RECIF' "$_cs_b_recif" bad "$_cs_ppx"
  _cs_expect 'CS-PP-GAP' "$_cs_b_gap" bad "$_cs_ppx"
  _cs_expect 'CS-PP-FALSE' "$_cs_b_false" bad "$_cs_ppx"
  _cs_expect 'CS-PP-NOSCOPE' "$_cs_b_noscope" bad "$_cs_ppx"
  _cs_expect 'CS-PP-2REC' "$_cs_b_2rec" bad 'records the same path twice'
  # SWAS-1050 E17: the SECOND exception, aa-undef-proof, held by the same six conditions (shared awk code). Same fixture builder, the job id first.
  _cs_a_ok=$(_cs_ppjob aa-undef-proof "$_cs_ppid" "$_cs_ppin" '' "$_cs_ppin")
  _cs_a_suf=$(_cs_ppjob aa-undef-proof-x "$_cs_ppid" "$_cs_ppin" '' "$_cs_ppin")
  _cs_a_sib=$(_cs_ppjob shape-c-proof "$_cs_ppid" "$_cs_ppin" '' "$_cs_ppin")
  _cs_a_rec=$(_cs_ppjob aa-undef-proof "$_cs_ppid" '' '' "$_cs_ppin")
  _cs_a_gap=$(_cs_ppjob aa-undef-proof "$_cs_ppid" "$_cs_ppin" '      - name: gap
        run: echo gap' "$_cs_ppin")
  _cs_a_noscope=$(_cs_ppjob aa-undef-proof '        run: echo noscope' "$_cs_ppin" '' "$_cs_ppin")
  _cs_a_2rec=$(_cs_ppjob aa-undef-proof "$_cs_ppid" "$_cs_ppin" "      - name: record again
$_cs_ppin
        run: sh conformance/verify.sh --merge --output-file \"\$RUNNER_TEMP/pp.out\" \"\$RUNNER_TEMP\"/r/*.rec" "$_cs_ppin")
  _cs_a_if=$(_cs_ppjob aa-undef-proof "$_cs_ppid" "$_cs_ppin" '' "        if: steps.scope.outputs.in_scope == 'true'")
  _cs_a_recif=$(_cs_ppjob aa-undef-proof "$_cs_ppid" '        if: always()' '' "$_cs_ppin")
  _cs_a_false=$(_cs_ppjob aa-undef-proof "$_cs_ppid" '        if: false' '' '        if: false')
  _cs_expect 'CS-AA-OK' "$_cs_a_ok" ok
  _cs_expect 'CS-AA-SUF' "$_cs_a_suf" bad "$_cs_ppx"
  _cs_expect 'CS-AA-SIB' "$_cs_a_sib" bad "$_cs_ppx"
  _cs_expect 'CS-AA-REC' "$_cs_a_rec" bad "$_cs_ppx"
  _cs_expect 'CS-AA-GAP' "$_cs_a_gap" bad "$_cs_ppx"
  _cs_expect 'CS-AA-NOSCOPE' "$_cs_a_noscope" bad "$_cs_ppx"
  _cs_expect 'CS-AA-2REC' "$_cs_a_2rec" bad 'records the same path twice'
  _cs_expect 'CS-AA-IF' "$_cs_a_if" bad "$_cs_ppx"
  _cs_expect 'CS-AA-RECIF' "$_cs_a_recif" bad "$_cs_ppx"
  _cs_expect 'CS-AA-FALSE' "$_cs_a_false" bad "$_cs_ppx"
  # The mutants (M106 to M113), the file's own idiom (the E2 mutants above): each is one sed edit of a COPY of this file, the copy's
  # _vs_ci_shape is taken out by its own boundaries, and its CELL must now grade ok (a bad fixture turned green), else the cell is vacuous.
  _cs_mut() {  # <label> <sed-script> <fixture body>
    sed "$2" "$_SELF" > "$_vsd/cs-mut.sh" || _vs_die "CI-SHAPE $1: sed failed"
    if cmp -s "$_SELF" "$_vsd/cs-mut.sh"; then _vs_die "CI-SHAPE $1: the mutant changed nothing - its target moved; retarget the sed"; fi
    sed -n '/^_vs_ci_shape() {$/,/^}$/p' "$_vsd/cs-mut.sh" > "$_vsd/cs-mut.fn"
    [ -s "$_vsd/cs-mut.fn" ] || _vs_die "CI-SHAPE $1: _vs_ci_shape could not be taken out of the mutated copy"
    printf 'jobs:\n  cf-x:\n%s\n' "$3" > "$_vsd/cs-mut.yml"
    if ( . "$_vsd/cs-mut.fn"; _vs_ci_shape "$_vsd/cs-mut.yml" ) > /dev/null 2>&1; then :; else
      _vs_die "CI-SHAPE $1: the mutant SURVIVED or broke the function - its cell still grades bad on a copy with the behaviour removed (vacuous), or the mutated function did not source"
    fi
  }
  _cs_mut 'M106 (the whole id test dropped; CS-PP-JOB)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s/(p\[1\] == "plant-proof" || p\[1\] == "aa-undef-proof") && //' "$_cs_b_job"
  _cs_mut 'M107 (the pin test dropped from cand; CS-PP-IF)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s/ && sif\[sl\[i\]\] == pin)   # M106/)   # M106/' "$_cs_b_if"
  _cs_mut 'M108 (the recorder if: not compared; CS-PP-REC)' 's/recok = (hasif\[rstep\[k\]\] && sif\[rstep\[k\]\] == pin)/recok = 1/' "$_cs_b_rec"
  _cs_mut 'M109 (the adjacency test dropped; CS-PP-GAP)' 's/adj = (sl\[i\] == rstep\[k\] + 1)/adj = 1/' "$_cs_b_gap"
  _cs_mut 'M110 (same if: as the recorder in place of the pin; CS-PP-FALSE)' 's/ == pin)/ == sif[rstep[k]])/g' "$_cs_b_false"
  _cs_mut 'M111 (only whether the recorder has an if:; CS-PP-RECIF)' 's/ && sif\[rstep\[k\]\] == pin)/)/' "$_cs_b_recif"
  _cs_mut 'M112 (the id: scope test dropped; CS-PP-NOSCOPE)' 's/cand = cand && sid\[first\[p\[1\]\]\] == "scope"/cand = cand/' "$_cs_b_noscope"
  _cs_mut 'M113 (the last recorder wins; CS-PP-2REC)' 's/cand && nrec\[k\] > 1/0/' "$_cs_b_2rec"
  # SWAS-1050 E17: the mutants of the second exception. Every edit of the :cand line is addressed to the code line (its own text), so a
  # call line below, which begins with two spaces and _cs_mut, can never satisfy the changed-nothing guard.
  # _cs_mut_ok: the inverse of _cs_mut. The mutant must turn an OK cell BAD, and the refusal must hold the needle (a mutated copy that
  # did not even source would also read non-zero, so the needle is the proof it ran).
  _cs_mut_ok() {  # <label> <sed-script> <fixture body> <needle>
    sed "$2" "$_SELF" > "$_vsd/cs-mut.sh" || _vs_die "CI-SHAPE $1: sed failed"
    if cmp -s "$_SELF" "$_vsd/cs-mut.sh"; then _vs_die "CI-SHAPE $1: the mutant changed nothing - its target moved; retarget the sed"; fi
    sed -n '/^_vs_ci_shape() {$/,/^}$/p' "$_vsd/cs-mut.sh" > "$_vsd/cs-mut.fn"
    [ -s "$_vsd/cs-mut.fn" ] || _vs_die "CI-SHAPE $1: _vs_ci_shape could not be taken out of the mutated copy"
    printf 'jobs:\n  cf-x:\n%s\n' "$3" > "$_vsd/cs-mut.yml"
    if _cs_o=$( ( . "$_vsd/cs-mut.fn"; _vs_ci_shape "$_vsd/cs-mut.yml" ) 2>&1 ); then
      _vs_die "CI-SHAPE $1: the mutant SURVIVED - its OK cell still grades ok on a copy with the behaviour removed (vacuous)"
    fi
    case $_cs_o in *"$4"*) ;; *) _vs_die "CI-SHAPE $1: the mutated copy graded bad but without the expected refusal ($4) - it may not have sourced" ;; esac
  }
  _cs_mut_ok 'M158 (the aa-undef-proof id dropped; CS-AA-OK)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s/ || p\[1\] == "aa-undef-proof"//' "$_cs_a_ok" "$_cs_ppx"
  _cs_mut 'M159 (the id test a prefix match; CS-AA-SUF)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s,(p\[1\] == "plant-proof" || p\[1\] == "aa-undef-proof"),(p[1] ~ /^(plant-proof|aa-undef-proof)/),' "$_cs_a_suf"
  _cs_mut 'M160 (the admitted ids widened to the sibling; CS-AA-SIB)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s/ || p\[1\] == "aa-undef-proof")/ || p[1] == "aa-undef-proof" || p[1] == "shape-c-proof")/' "$_cs_a_sib"
  _cs_mut 'M161 (recorder and adjacency waived for aa-undef-proof; CS-AA-REC)' 's/else if (!(cand && recok && adj))/else if (!(cand \&\& (p[1] == "aa-undef-proof" || (recok \&\& adj))))/' "$_cs_a_rec"
  _cs_mut 'M161 (recorder and adjacency waived for aa-undef-proof; CS-AA-GAP)' 's/else if (!(cand && recok && adj))/else if (!(cand \&\& (p[1] == "aa-undef-proof" || (recok \&\& adj))))/' "$_cs_a_gap"
  _cs_mut 'M162 (the id: scope test waived for aa-undef-proof; CS-AA-NOSCOPE)' 's/cand = cand && sid\[first\[p\[1\]\]\] == "scope"/cand = cand \&\& (p[1] == "aa-undef-proof" || sid[first[p[1]]] == "scope")/' "$_cs_a_noscope"
  _cs_mut 'M163 (two recorders admitted for aa-undef-proof; CS-AA-2REC)' 's/if (cand && nrec\[k\] > 1)/if (cand \&\& nrec[k] > 1 \&\& p[1] != "aa-undef-proof")/' "$_cs_a_2rec"
  _cs_mut 'M172 (the grade pin test waived for aa-undef-proof; CS-AA-IF)' '/^ *cand = ((p\[1\] == "plant-proof" ||/s/cand = ((p\[1\] == "plant-proof" || p\[1\] == "aa-undef-proof") && sif\[sl\[i\]\] == pin)/cand = ((p[1] == "plant-proof" \&\& sif[sl[i]] == pin) || p[1] == "aa-undef-proof")/' "$_cs_a_if"
  _cs_mut 'M173 (the recorder if: text waived for aa-undef-proof; CS-AA-RECIF)' 's/recok = (hasif\[rstep\[k\]\] && sif\[rstep\[k\]\] == pin)/recok = (hasif[rstep[k]] \&\& (p[1] == "aa-undef-proof" || sif[rstep[k]] == pin))/' "$_cs_a_recif"
  _cs_mut 'M174 (same if: as the recorder in place of the pin for aa-undef-proof; CS-AA-FALSE)' 's/recok = (hasif\[rstep\[k\]\] && sif\[rstep\[k\]\] == pin)/recok = (hasif[rstep[k]] \&\& (p[1] == "aa-undef-proof" || sif[rstep[k]] == pin))/;/^ *cand = ((p\[1\] == "plant-proof" ||/s/cand = ((p\[1\] == "plant-proof" || p\[1\] == "aa-undef-proof") && sif\[sl\[i\]\] == pin)/cand = ((p[1] == "plant-proof" \&\& sif[sl[i]] == pin) || (p[1] == "aa-undef-proof" \&\& sif[sl[i]] == sif[rstep[k]]))/' "$_cs_a_false"
  echo "verify --selftest: CI-SHAPE plant-proof exception holds (9 cells, 8 mutants M106-M113 killed); aa-undef-proof exception holds (10 cells, 9 mutants M158-M163, M172-M174 killed)"
  # SWAS-393: a row-shard leg writes a PARTIAL record that only --merge grades, so it owes no grading step; the merge job is the
  # recorder (it writes the full record), so it owes exactly the one --selftest --from-output of the SAME path.
  _cs_mj='  cf-m:
    needs:
      - changes
      - cf-x
    steps:
      - run: sh conformance/verify.sh --merge --output-file "$RUNNER_TEMP/v.out" "$RUNNER_TEMP"/r/*.rec
      - name: grade
        if: ${{ !cancelled() }}
        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/v.out"'
  _cs_expect 'a row-shard leg is not a recorder when a merge job lists it' "    steps:
      - run: sh conformance/verify.sh --require --shard \"\$S/2\" --output-file \"\$RUNNER_TEMP/s.rec\"
$_cs_mj" ok
  _cs_expect 'a row-shard job no merge job lists is a sole verdict' '    steps:
      - run: sh conformance/verify.sh --require --shard "$S/2" --output-file "$RUNNER_TEMP/s.rec"' bad 'no --merge job lists it'
  _cs_expect 'a row-shard job a merge job does not list' "    steps:
      - run: sh conformance/verify.sh --require --shard \"\$S/2\" --output-file \"\$RUNNER_TEMP/s.rec\"
$(printf '%s\n' "$_cs_mj" | sed 's/      - cf-x/      - cf-y/')" bad 'no --merge job lists it'
  _cs_expect 'a merge job listing the shard job inline' '    steps:
      - run: sh conformance/verify.sh --require --shard "$S/2" --output-file "$RUNNER_TEMP/s.rec"
  cf-m:
    needs: [changes, cf-x]
    steps:
      - run: sh conformance/verify.sh --merge --output-file "$RUNNER_TEMP/v.out" "$RUNNER_TEMP"/r/*.rec
      - name: grade
        if: ${{ !cancelled() }}
        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/v.out"' ok
  _cs_expect 'a merge that is never graded' '    steps:
      - run: sh conformance/verify.sh --merge --output-file "$RUNNER_TEMP/v.out" "$RUNNER_TEMP"/r/*.rec' bad 'records'
  _cs_expect 'a merge graded by the same record' '    steps:
      - run: sh conformance/verify.sh --merge --output-file "$RUNNER_TEMP/v.out" "$RUNNER_TEMP"/r/*.rec
      - name: grade
        if: ${{ !cancelled() }}
        run: sh conformance/verify.sh --selftest --from-output "$RUNNER_TEMP/v.out"' ok
  if [ -f docs/ROADMAP-KIT.md ] || [ -f .github/workflows/golden-path.yml ]; then
    [ -f .github/workflows/ci.yml ] || _vs_die "CI-SHAPE: the kit tree has no .github/workflows/ci.yml to grade"
    _cs_live=$(_vs_ci_shape .github/workflows/ci.yml) || _vs_die "CI-SHAPE: the live ci.yml is mis-shaped" "$_cs_live"
  else
    echo "verify --selftest: CI-SHAPE leg N/A — not the kit tree (no kit markers), so there is no ci.yml of the kit to grade"
  fi
  rm -rf "$_vsd"

  # -- the source of $out: the record loaded at the top of this block, or, without --from-output, the nested run as ever --
  if [ "$_vs_src" = "nested run" ]; then
    # $_SELF, not $0: after the top-level cd, a relative $0 no longer resolves. VERIFY_SKIP_PREFLIGHT
    # because THIS nested run is the renderer probe — on a HEAD-less checkout the pre-flight would
    # refuse it in a second and every leg below would grade an empty string (review R2). The pre-flight
    # LANE stays proven: its dedicated leg further down runs a real --require WITHOUT this variable.
    out=$(VERIFY_SKIP_PREFLIGHT=1 sh "$_SELF" 2>&1) || true
    # SWAS-376: the ONE place the agent-autonomy row's rendered verdict is printed (the hermetic lane classifies it as deferred or not).
    _vs_probe_line "$out"
  fi
  printf '%s\n' "$out" | grep -q "control-checks" || { echo "verify --selftest: FAIL (no summary)"; exit 1; }
  printf '%s\n' "$out" | grep -q "UNVERIFIED is NOT a pass" || { echo "verify --selftest: FAIL (no honesty footer)"; exit 1; }
  printf '%s\n' "$out" | grep -Eq '\[control\]|\[doc\]' || { echo "verify --selftest: FAIL (no classification)"; exit 1; }
  # non-vacuous: at least one [control] must actually PASS — a render of only FAILs (green-while-dark)
  # must NOT satisfy --selftest. The synthetic line below proves the control-PASS grep is load-bearing.
  printf '%s\n' "$out" | grep -q '\[control\] .* PASS' || { echo "verify --selftest: FAIL (no [control] PASS — vacuous render)"; exit 1; }
  if printf '  [control] x                FAIL\n' | grep -q '\[control\] .* PASS'; then echo "verify --selftest: FAIL (vacuous fixture wrongly matched control-PASS)"; exit 1; fi

  # -- C6 COUNT leg: the Summary's `n/a` field must EQUAL the N-A rows the run actually rendered -------
  # "Rendered AND COUNTED" is half the C6 claim, and until now NOTHING in this file asserted a count —
  # every leg graded tokens. Reuses the aggregate already captured above (no extra run). Both directions
  # are load-bearing: a mutant that renders N-A without `nas++` under-counts and dies here; one that
  # increments without rendering over-counts and dies here; and the >0 floor stops the equality going
  # vacuous on a hypothetical tree where nothing skips (the kit tree measured ≥14 at C6).
  _c6rows=$(printf '%s\n' "$out" | grep -Ec '^  \[(control|doc)\] .* N-A$') || true
  _c6na=$(printf '%s\n' "$out" | grep '^Summary:' | sed -n 's/.*· \([0-9][0-9]*\) n\/a ·.*/\1/p')
  case "${_c6na:-x}" in ''|*[!0-9]*)
    echo "verify --selftest: FAIL (the Summary line carries no parseable n/a field — the third outcome is"
    echo "  rendered but not counted, which is the half of the C6 claim nothing used to assert)"; exit 1 ;;
  esac
  if [ "$_c6rows" -eq 0 ]; then
    echo "verify --selftest: FAIL (the aggregate rendered ZERO N-A rows — either every check really executed"
    echo "  (then this leg is vacuous and the floor must be re-measured) or the skip classifier is dead)"; exit 1
  fi
  if [ "$_c6na" != "$_c6rows" ]; then
    echo "verify --selftest: FAIL (Summary says $_c6na n/a but $_c6rows N-A row(s) were rendered — the count and"
    echo "  the render disagree, so one of them is lying about how much the run actually verified)"; exit 1
  fi

  # -- SIBLING-LINE leg (PR 10, VERIFY-HEADLINE-TRUTH): the census reconciliation-of-record ------------
  # The `Summary:` scalar is parsed by the C6 leg above AND by three ci.yml walk steps, verify.sh:255 and
  # promotion-readiness.sh:407 — every one of them anchors `^Summary:` and reads the match as ONE line.
  # So the census sibling must NOT begin with that token: a second `^Summary:` match turns those scalars
  # multi-line and their sed reads garbage. BOTH halves are pinned, and both were watched RED: exactly
  # one `^Summary:` line exists, and the `Scripts:` sibling is present with all four populations.
  _sibn=$(printf '%s\n' "$out" | grep -c '^Summary:') || true
  if [ "$_sibn" != 1 ]; then
    echo "verify --selftest: FAIL (the run emitted $_sibn line(s) beginning 'Summary:', want exactly 1 —"
    echo "  every consumer of that scalar anchors ^Summary: and reads one line; a second match makes"
    echo "  their sed parse a multi-line string, which is how the n/a walk goes silently wrong)"; exit 1
  fi
  printf '%s\n' "$out" | grep -qE '^Scripts: [0-9]+ unique conformance scripts across [0-9]+ rows \([0-9]+ conformance/\*\.sh on disk; [0-9]+ registered by no row' || {
    echo "verify --selftest: FAIL (no 'Scripts:' census sibling line — the run states how many ROWS it"
    echo "  holds but not how many SCRIPTS they invoke, which is the unreconciled count verify.sh:579"
    echo "  used to answer with 'three methods, three answers')"; exit 1; }

  # ── INCOMPLETE leg (K16) — an INTERRUPTED run must SAY it was interrupted and exit non-zero ──────────
  # WHY THIS EXISTS. The aggregate takes minutes over well over a hundred checks (see the header: the
  # authoritative count is the run's own Summary line, never a figure copied into prose) — longer than the default foreground
  # command cap of the agent harnesses people drive this kit with. In CP-7 run 4 a wrapper stopped
  # reading at ~43s of output and the run was read as an unexplained stall; with no trap, a killed run's
  # partial output is INDISTINGUISHABLE from a run still in progress, so the consumer must notice an
  # ABSENCE. That is the weakest possible signal, and it is how a truncated run gets mistaken for a
  # green one. `INCOMPLETE is not a pass` is the second honesty class beside `UNVERIFIED is not a pass`.
  #
  # BEHAVIOURAL, never a text grep for `trap` — presence is not effect. This launches a REAL run, kills
  # it mid-flight with SIGTERM, and asserts on what the process actually emitted and returned.
  _kout=$(mktemp) || { echo "verify --selftest: FAIL (no tmpdir for the INCOMPLETE leg)"; exit 1; }
  VERIFY_SKIP_PREFLIGHT=1 sh "$_SELF" > "$_kout" 2>&1 &   # same reason as the renderer probe above:
                                                          # this leg needs a LONG run to kill mid-flight
  _kpid=$!
  sleep 2                      # let it start and clear at least one check; the trap fires regardless
  kill -TERM "$_kpid" 2>/dev/null || true
  if wait "$_kpid"; then _krc=0; else _krc=$?; fi
  if ! grep -q 'RESULT: FAIL (INCOMPLETE' "$_kout"; then
    echo "verify --selftest: FAIL (a SIGTERM-killed run did not announce INCOMPLETE — a truncated run is"
    echo "  indistinguishable from a passing one; the consumer would have to notice an ABSENCE)"
    rm -f "$_kout"; exit 1
  fi
  # Load-bearing: announcing INCOMPLETE while exiting 0 would be worse than silence — a caller checking
  # only the exit status would score a truncated run as GREEN.
  if [ "$_krc" = 0 ]; then
    echo "verify --selftest: FAIL (interrupted run exited 0 — a truncated run must never score as a pass)"
    rm -f "$_kout"; exit 1
  fi
  rm -f "$_kout"


  # -- K3 leg: a FAILING gate must print WHY, not just FAIL -----------------------------------------
  # This block now sits AFTER the function definitions precisely so it can drive the REAL check() and
  # emit_diag(), not a replica. Testing a copy of the logic is the classic way a green proves nothing
  # about the shipped path.
  _d=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the K3 leg)"; exit 1; }
  printf '#!/bin/sh\necho "K3-DIAGNOSTIC-MARKER: /some/path:42"\nexit 1\n' > "$_d/failing.sh"
  _k3=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0
         check control k3demo sh "$_d/failing.sh" 2>&1 )
  rm -f "$_d/failing.sh"; rmdir "$_d" 2>/dev/null || true
  printf '%s\n' "$_k3" | grep -q 'K3-DIAGNOSTIC-MARKER' || {
    echo "verify --selftest: FAIL (a failing check hid its diagnostic -- the operator must re-run the"
    echo "  individual gate to learn what broke, which is the K3 round trip this gate exists to remove)"
    exit 1; }
  # Load-bearing the other way: a PASSING check must stay ONE line, or every green run drowns in output.
  _k3p=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0
          check control k3ok true 2>&1 )
  [ "$(printf '%s\n' "$_k3p" | grep -c .)" = 1 ] || {
    echo "verify --selftest: FAIL (a PASSING check emitted more than one line -- the aggregate must stay scannable)"
    exit 1; }

  # -- CP7R5-VERIFY-NONTS leg: a --kitself check N/As on an adopter tree, RUNS on the kit tree ----------
  # A kit-self check (validates the kit's OWN reference profiles / dev selftests) has no meaning on an
  # already-incepted ADOPTER tree, where incept has pruned the fixtures it needs (e.g. ci-gates hardcodes
  # profiles/typescript-node/ci.yml; adopter-preflight's selftest reads the pruned .nvmrc). The --kitself
  # flag renders N-A there -- keyed on the un-spoofable kit-marker set (BOTH docs/ROADMAP-KIT.md AND
  # .github/workflows/golden-path.yml absent == an adopter export) -- and must ACTUALLY RUN in the kit repo.
  # Both halves are load-bearing: without N-A a non-ts adopter's first verify.sh --require is red; without
  # RUN an always-N-A mutant masks a genuinely-broken kit-self reference on the kit tree. Drives the REAL
  # check() in a counter-reset subshell (mirrors the K3 leg), never a replica.
  _kna=$( cd "$(mktemp -d)" || exit 1        # a marker-less cwd == an adopter export
          controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
          check control kitdemo --kitself false 2>&1 )
  printf '%s\n' "$_kna" | grep -q 'kitdemo .* N-A' || {
    echo "verify --selftest: FAIL (a --kitself check did not render N-A on a marker-less adopter tree --"
    echo "  a non-ts adopter's first verify.sh --require would be red on a kit-self check)"; exit 1; }
  if printf '%s\n' "$_kna" | grep -q 'FAIL'; then
    echo "verify --selftest: FAIL (a --kitself check RAN its command on a marker-less tree instead of N-A)"; exit 1
  fi
  # Load-bearing negative: in the kit repo (markers present) --kitself must NOT suppress the check -- a
  # `false` command FAILs. An always-N-A mutant renders N-A here and dies on this assertion.
  _krun=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
           check control kitdemo --kitself false 2>&1 )
  printf '%s\n' "$_krun" | grep -q 'kitdemo .* FAIL' || {
    echo "verify --selftest: FAIL (a --kitself check did not RUN on the kit tree -- an always-N-A guard would"
    echo "  mask a genuinely-broken kit-self reference; markers present must mean the check executes)"; exit 1; }

  # -- ADOPTER-GATES-INERT (A3) leg: --adopter is METADATA-ONLY -- it RUNS the command, never skips it,
  # even on a marker-less (adopter) tree, and it is mutually exclusive with --kitself ------------------
  # The whole point of the new flag is that a row whose SUBJECT is the adopter's own artifact must keep
  # RUNNING post-inception -- --kitself's registry-level skip would silence it forever, which is exactly
  # the A3 defect (roadmap-current et al.). So the load-bearing assertion is the NEGATIVE: on a
  # marker-less cwd, --kitself would render N-A without invoking the command at all; --adopter must NOT.
  _adna=$( cd "$(mktemp -d)" || exit 1       # a marker-less cwd == an adopter export
           controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
           check control addemo --adopter false 2>&1 )
  printf '%s\n' "$_adna" | grep -q 'addemo .* FAIL' || {
    echo "verify --selftest: FAIL (a --adopter check did NOT run its command on a marker-less (adopter) tree --"
    echo "  --adopter must be metadata-only, never a --kitself-style skip, or a real adopter-subject gate goes"
    echo "  permanently silent)"; exit 1; }
  # And it must run in the kit repo too (no accidental new skip path on the kit tree either).
  _adkit=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control addemo2 --adopter true 2>&1 )
  printf '%s\n' "$_adkit" | grep -q 'addemo2 .* PASS' || {
    echo "verify --selftest: FAIL (a --adopter check did not run+PASS on the kit tree)"; exit 1; }
  # MUTUAL EXCLUSION: a row declaring BOTH flags is a registry error, either order, and must not silently
  # pick one.
  if ( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
       check control admix --kitself --adopter true ) >/dev/null 2>&1; then
    echo "verify --selftest: FAIL (a check registering BOTH --kitself and --adopter did not error -- they"
    echo "  must be mutually exclusive)"; exit 1
  fi
  if ( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
       check control admix2 --adopter --kitself true ) >/dev/null 2>&1; then
    echo "verify --selftest: FAIL (a check registering --adopter then --kitself did not error -- the"
    echo "  mutual-exclusion check must not depend on flag order)"; exit 1
  fi

  # -- CP7R5-VERIFY-SUMMARY leg: the RESULT sentence must be honest about failing doc-checks -----------
  # A run with a failing doc-check must NOT print "docs present"; a fully-green run must keep it. Drives
  # the REAL result_sentence() with synthetic counters -- no full aggregate. Both halves are load-bearing:
  # the first kills a mutant that keeps "docs present" over a failure; the second kills one that always
  # cries "FAILED". Exit semantics are UNCHANGED (a doc-only failure still returns 0) -- this is wording.
  _rsf=$( ctrl_fail=0; unverified=0; failed=1; REQUIRE=0; result_sentence )
  printf '%s\n' "$_rsf" | grep -q 'doc-check(s) FAILED' || {
    echo "verify --selftest: FAIL (a failing doc-check did not surface in the RESULT sentence)"; exit 1; }
  if printf '%s\n' "$_rsf" | grep -q 'docs present'; then
    echo "verify --selftest: FAIL (RESULT claimed 'docs present' while a doc-check FAILED -- the summary lied)"; exit 1
  fi
  _rsok=$( ctrl_fail=0; unverified=0; failed=0; REQUIRE=0; result_sentence )
  printf '%s\n' "$_rsok" | grep -q 'docs present' || {
    echo "verify --selftest: FAIL (a fully-green run lost its 'docs present' summary)"; exit 1; }
  # Pins the JOINT predicate: N-A requires BOTH markers absent (`&&`). A MIXED tree (exactly one marker
  # present) must RUN -- so an `&&`->`||` mutation, which would N-A a mixed tree, dies here. This is the only
  # leg that constructs a one-marker tree; without it the conjunction is untested (both other legs use
  # all-absent / all-present trees, on which `&&` and `||` agree).
  _kmix=$( _md=$(mktemp -d) && mkdir -p "$_md/docs" && : > "$_md/docs/ROADMAP-KIT.md" && cd "$_md" || exit 1
           controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
           check control kitdemo --kitself false 2>&1 )
  printf '%s\n' "$_kmix" | grep -q 'kitdemo .* FAIL' || {
    echo "verify --selftest: FAIL (a --kitself check N-A'd a MIXED-marker tree -- N-A must require BOTH kit"
    echo "  markers absent; one present means run. An && -> || regression would mis-N-A here)"; exit 1; }

  # -- C6 NEVER-OK leg: a check that DID NOT VERIFY must render N-A, never PASS ------------------------
  # The row's own acceptance criterion. Fixture-driven against the REAL check() (a counter-reset subshell,
  # mirroring the K3/--kitself legs), never a replica — a copy of the logic is the classic way a green
  # proves nothing about the shipped path. Zero additional full aggregates.
  _d6=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the C6 leg)"; exit 1; }
  printf '#!/bin/sh\necho "N/A: no data surface here — skipping"\nexit 0\n' > "$_d6/skipper.sh"
  _c6skip=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
             check control c6skip sh "$_d6/skipper.sh" 2>&1 )
  rm -f "$_d6/skipper.sh"; rmdir "$_d6" 2>/dev/null || true
  printf '%s\n' "$_c6skip" | grep -q 'c6skip .* N-A' || {
    echo "verify --selftest: FAIL (a check that exited 0 saying it verified NOTHING did not render N-A —"
    echo "  a self-declared skip is being reported with the same token as an executed proof, which is"
    echo "  exactly how a green aggregate over-claims: it counts non-verification as verification)"; exit 1; }
  # LOAD-BEARING NEGATIVE (the anti-vacuity pair's second half): the skipped row must not satisfy the
  # control-PASS grep this file's own non-vacuity leg (above) relies on. Without this, a render that
  # printed BOTH tokens, or an N-A that still read as PASS to every downstream grep, would pass silently.
  if printf '%s\n' "$_c6skip" | grep -q '\[control\] .* PASS'; then
    echo "verify --selftest: FAIL (a self-skipped check still matched the control-PASS grep — the N-A token"
    echo "  must REPLACE PASS, not accompany it, or every consumer still reads the skip as a proof)"; exit 1
  fi
  # POSITIVE ANCHOR: an executed proof must still render PASS. Kills the opposite mutant — an
  # always-N-A classifier, which would make the whole aggregate honest-looking and worthless.
  _c6ran=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control c6ran sh -c 'echo "OK: really verified something"; exit 0' 2>&1 )
  printf '%s\n' "$_c6ran" | grep -q 'c6ran .* PASS' || {
    echo "verify --selftest: FAIL (an EXECUTED, passing check no longer renders PASS — an over-broad skip"
    echo "  classifier demotes real proofs to N-A, emptying the aggregate of every claim it makes)"; exit 1; }
  # ANCHOR leg: the skip idiom is matched at LINE START only. A check that is genuinely RUNNING prints
  # `N/A` mid-line as a matter of course — incept-first-run-green.sh renders `  [N/A]   <id>` per sub-gate
  # and a `… $NAS N/A, …` summary line while proving every gate. An unanchored classifier demotes those
  # real proofs; this fixture reproduces that exact shipped output shape and must still render PASS.
  _c6mid=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control c6midline sh -c 'echo "  [N/A]   db-postgres — stateless fixture"; echo "  summary: 12 GREEN, 1 N/A, 0 MISCONFIGURED-RED"; exit 0' 2>&1 )
  printf '%s\n' "$_c6mid" | grep -q 'c6midline .* PASS' || {
    echo "verify --selftest: FAIL (a RUNNING check that merely mentions N/A mid-line was demoted to N-A —"
    echo "  the classifier lost its line anchor and now under-claims real proofs, e.g."
    echo "  incept-first-run-green's per-profile run, whose per-gate render legitimately prints '  [N/A]  <id>')"; exit 1; }
  # PARTIAL-SKIP leg: a check that skips SOME items and VERIFIES the rest has verified something, so it
  # is a PASS. This fixture reproduces the two rows that falsified the design's one-conjunct predicate
  # at build time (image-supply and runtime-floor iterate the ten profiles, skip the few with no
  # Dockerfile / no declared floor, prove the rest, and sign off `… OK (7 profile(s) … checked; others
  # N/A)`). A one-conjunct mutant renders this N-A and dies here — which is the point: N-A must mean
  # NOTHING was verified, or the count stops meaning anything.
  _c6part=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
             check control c6partial sh -c 'echo "N/A (no Dockerfile): profiles/ml"; echo "OK profiles/go: supply chain present"; echo "container-supply-chain: OK (1 profile(s) checked; others N/A)"; exit 0' 2>&1 )
  printf '%s\n' "$_c6part" | grep -q 'c6partial .* PASS' || {
    echo "verify --selftest: FAIL (a check that skipped SOME items but PROVED others was rendered N-A —"
    echo "  it verified something, so N-A under-claims its own run. N-A is for a check that verified"
    echo "  NOTHING here; a partial skip beside a real verdict is a PASS)"; exit 1; }
  # AMENDED (VERIFY-SKIP-IDIOM-RESIDUAL, face ii) — the leg above pins "a partial skip beside a REAL
  # verdict stays PASS"; its unstated other half is that a ZERO-checked verdict is not a real one.
  # Same fixture, count 0: it must render N-A. Without the pair the ruling reads "any OK suppresses".
  _c6zero=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
             check control c6zero sh -c 'echo "N/A (no Dockerfile): profiles/ml"; echo "container-supply-chain: OK (0 profile(s) with a Dockerfile checked; others N/A)"; exit 0' 2>&1 )
  printf '%s\n' "$_c6zero" | grep -q 'c6zero .* N-A' || {
    echo "verify --selftest: FAIL (a verdict line self-reporting ZERO checked items still suppressed the"
    echo "  skip — 0-checked is being rendered with the same token as N-checked, so a check that iterated"
    echo "  an empty set signs off as a proof. That is face (ii) of VERIFY-SKIP-IDIOM-RESIDUAL)"; exit 1; }
  # THE KEY'S LOAD-BEARING NEGATIVE: `(0 ` appears on 37 conformance/*.sh lines that are NOT zero-count
  # verdicts. A loose key demotes each, and inflates the `na` the CI floor reads. Measured shapes, PASS.
  _c6col=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control c6collide sh -c 'echo "N/A: one sub-surface skipped"; echo "OK: reconciled (0 foreign lines, 12 kept); In Review→PR (0 rows, empty); 0 SUPERSEDED-CITATION site(s) (0 occurrence(s))"; exit 0' 2>&1 )
  printf '%s\n' "$_c6col" | grep -q 'c6collide .* PASS' || {
    echo "verify --selftest: FAIL (a REAL verdict that merely contains '(0 ' was demoted to N-A — the"
    echo "  zero-count key lost its sentence shape and now under-claims every row reporting a zero of"
    echo "  something else, which also silently inflates the n/a the CI walks' floor is derived from)"; exit 1; }
  # THE SHIPPED IDIOMS, PINNED (canaries): a narrowed classifier reds here, not in the wild.
  for _idm in 'N/A: no data surface' 'N/A (no Dockerfile): profiles/ml' 'doc-markers: N/A — kit-self check (no marker)' 'SKIP: shellcheck not installed'; do
    _c6i=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control c6idiom sh -c "echo \"$_idm\"; exit 0" 2>&1 )
    printf '%s\n' "$_c6i" | grep -q 'c6idiom .* N-A' || {
      echo "verify --selftest: FAIL (the shipped skip idiom \"$_idm\" no longer renders N-A — the"
      echo "  classifier narrowed, and every check using that idiom now signs off as an executed proof)"; exit 1; }
  done
  # AND THE DISCLOSED MISS, PINNED AS A MISS (conjunct 1's `^` anchor). An INDENTED skip renders PASS.
  # The anchor is load-bearing (36 rc-0 rows mention n/a mid-line and every one had really run), so
  # this is a CEILING, not a bug to widen — pinned so a future loosening is a deliberate, reviewed act.
  # The cure is the authoring rule in conformance/README.md, "Writing a check that skips".
  _c6ind=$( controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0
            check control c6indent sh -c 'echo "   N/A: indented skip — outside the column-0 idiom"; exit 0' 2>&1 )
  printf '%s\n' "$_c6ind" | grep -q 'c6indent .* PASS' || {
    echo "verify --selftest: FAIL (an INDENTED skip was classified — the line anchor was loosened. That"
    echo "  anchor keeps 36 genuinely-running rows from being demoted; widening it here is a decision"
    echo "  for a design gate, not a regex tweak. Authoring rule: conformance/README.md)"; exit 1; }

  # ── MISCONFIGURED legs (VERIFY-RC2-USAGE-OVERLOAD) — a wrong INVOCATION is not a missing CREDENTIAL —
  # Both fixtures exit 2. Only the one answering with ITS OWN basename's usage text is a registry bug,
  # and it must block WITHOUT --require; the other is the protected UNVERIFIED lane (the 15 genuine
  # cannot-verify paths), which must keep failing ONLY under --require. Run in $_d6's parent-style tmp
  # so the row names a real `conformance/<name>.sh` path — the key is taken from the ROW, not from $out.
  _dm=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the MISCONFIGURED legs)"; exit 1; }
  mkdir -p "$_dm/conformance"
  printf '#!/bin/sh\necho "usage: mcchild.sh [--flag]" >&2\nexit 2\n' > "$_dm/conformance/mcchild.sh"
  printf '#!/bin/sh\necho "cannot verify: no gh credentials here" >&2\nexit 2\n' > "$_dm/conformance/cvchild.sh"
  # THE ANCHOR'S LOAD-BEARING NEGATIVE: a row that correctly invokes ITS child, whose child in turn
  # shells out to a helper it mis-calls, BUBBLES the helper's usage text up. The registry row is fine;
  # a bare `^usage:` key would red it. Measured shape: ci-gates.sh:457.
  printf '#!/bin/sh\necho "usage: helper.sh <arg>" >&2\necho "nestchild: could not verify" >&2\nexit 2\n' > "$_dm/conformance/nestchild.sh"
  _mcu=$( cd "$_dm" || exit 1; controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0; misconfigured=0; REQUIRE=0
          check control mcusage sh conformance/mcchild.sh 2>&1; result_sentence || true )
  _mccv=$( cd "$_dm" || exit 1; controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0; misconfigured=0; REQUIRE=0
           check control mccv sh conformance/cvchild.sh 2>&1; result_sentence || true )
  _mcnest=$( cd "$_dm" || exit 1; controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0; misconfigured=0; REQUIRE=0
             check control mcnest sh conformance/nestchild.sh 2>&1 )
  rm -rf "$_dm"
  printf '%s\n' "$_mcnest" | grep -q 'mcnest .* UNVERIFIED' || {
    echo "verify --selftest: FAIL (a NESTED child's usage text, bubbled up through a correctly-invoked"
    echo "  row, was blamed on the row — the key lost its child-basename anchor and now reds honest rows)"; exit 1; }
  printf '%s\n' "$_mcu" | grep -q 'mcusage .* MISCONFIGURED' || {
    echo "verify --selftest: FAIL (a child answering with its OWN usage text rendered as an ordinary"
    echo "  UNVERIFIED — a row this file INVOKED WRONG is indistinguishable from one that could not run)"; exit 1; }
  printf '%s\n' "$_mcu" | grep -q 'RESULT: FAIL (1 check row(s) MISCONFIGURED' || {
    echo "verify --selftest: FAIL (a MISCONFIGURED row did not FAIL the run WITHOUT --require — the"
    echo "  result_sentence branch must sit BEFORE the \$failed one, or a FAIL-always class renders"
    echo "  'advisory, non-blocking' and returns 0, which is a broken row wearing a green)"; exit 1; }
  printf '%s\n' "$_mccv" | grep -q 'mccv .* UNVERIFIED' || {
    echo "verify --selftest: FAIL (a GENUINE cannot-verify rc-2 was reclassified — the usage key must be"
    echo "  anchored to the child's own basename, or the 15 credential-blocked rows all turn into FAILs)"; exit 1; }
  printf '%s\n' "$_mccv" | grep -q 'RESULT: OK' || {
    echo "verify --selftest: FAIL (an UNVERIFIED row blocked WITHOUT --require — the rc-2 lane's"
    echo "  --require-only semantics are the regression pin here, and they moved)"; exit 1; }
  # ── THE ORDERING LEG, and it needs failed >= 1 to mean anything ────────────────────────────────
  # The $_mcu fixture leaves failed=0, so both orderings agree on it and a reorder mutant SURVIVES
  # (measured, by both review seats). The discriminating input is the co-occurrence: one MISCONFIGURED
  # row beside one failing doc-check, which a $failed-first ordering renders "advisory, non-blocking"
  # at rc 0. Real result_sentence, synthetic counters; both the wording AND the rc are asserted.
  _mcord=$( ctrl_fail=0; unverified=0; failed=1; misconfigured=1; REQUIRE=0; result_sentence || true )
  ( ctrl_fail=0; unverified=0; failed=1; misconfigured=1; REQUIRE=0; result_sentence >/dev/null ) && _mcordrc=0 || _mcordrc=$?
  printf '%s\n' "$_mcord" | grep -q 'RESULT: FAIL (1 check row(s) MISCONFIGURED' || {
    echo "verify --selftest: FAIL (a MISCONFIGURED row BESIDE a failing doc-check did not FAIL — the"
    echo "  \$failed branch ran first and rendered 'advisory, non-blocking'. A FAIL-always class must"
    echo "  not be downgradable by an unrelated advisory failure; the MISCONFIGURED branch has to sit"
    echo "  BEFORE the \$failed one, and only a failed>=1 fixture can tell the two orderings apart)"; exit 1; }
  [ "$_mcordrc" = 1 ] || {
    echo "verify --selftest: FAIL (a MISCONFIGURED row beside a failing doc-check returned rc"
    echo "  $_mcordrc, not 1 — the wording said FAIL while the exit status said pass, which is the"
    echo "  worst of both: a run that reads red and grades green)"; exit 1; }

  # ── ADOPTER-KIT-SELFTESTS-ON-CHANGE legs K1-K4, K6, K7 — the --kitselftest skip is diff-gated and fails SAFE ──
  # Design: docs/architecture/2026-10-01-adopter-kit-selftests-on-change-design.md §3/§4/§7. A row flagged
  # `--kitselftest` (position 3) is skipped (renders N-A) ONLY when `--changed <listing>` names a readable,
  # NON-EMPTY listing whose class (the gates' own `promotion-readiness.sh --class --changed`) is not
  # control-plane. Everything else — no --changed, empty/unreadable listing, classifier failure, control-plane
  # class — runs the full battery. Time is spent, never coverage (D-240903-3).
  #
  # INTERFACE THE MECHANISM MUST HONOUR (test seams, both read from the environment):
  #   VERIFY_SELFTEST_REGISTRY=<file>  a file of `check ...` lines that verify.sh `.`-sources IN PLACE OF its
  #                                    built-in registry (everything else — option parse, classify-once, notice,
  #                                    --summary-file, footer — runs for real). Unset/empty = built-in registry.
  #   VERIFY_CLASSIFIER=<script>       run as `sh "$VERIFY_CLASSIFIER" --class --changed <listing>` instead of
  #                                    `sh conformance/promotion-readiness.sh --class --changed <listing>`; the
  #                                    answer is the LAST stdout line, and a NON-ZERO exit means "unknown" =>
  #                                    full run (even if it printed a class first). Unset/empty = the real one.
  # These drive the REAL option path end to end (a throwaway registry of two stub rows), never a replica.
  # Without the mechanism each leg would run the WHOLE real battery (minutes) once per leg, so the first
  # assertion checks the seams exist outside this selftest and names every leg it is withholding.
  _ksd=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the --kitselftest legs)"; exit 1; }
  _ks_die() { rm -rf "$_ksd"; echo "verify --selftest: FAIL ($1)"; shift; for _ksl in "$@"; do echo "  $_ksl"; done; exit 1; }
  _ks_out_of_selftest=$(sed '/^if \[ "\${1:-}" = "--selftest" \]/,/^fi$/d' "$_SELF")
  for _kst in VERIFY_SELFTEST_REGISTRY VERIFY_CLASSIFIER -- --kitselftest --changed --summary-file; do
    case "$_kst" in --) continue ;; esac
    printf '%s\n' "$_ks_out_of_selftest" | grep -qe "$_kst" || _ks_die "K1-K4/K7: the mechanism is absent — '$_kst' does not appear outside --selftest" \
      "legs K1 (guard-only runs everything), K2 (app-only skips as N-A + notice with 'kit v'), K3 (no --changed /" \
      "empty / unreadable listing / classifier exit!=0 => full run), K4 (renamed-away control-plane path => full run)" \
      "and K7 (--summary-file notice only on a skip) cannot run: ADOPTER-KIT-SELFTESTS-ON-CHANGE task 2 is unbuilt"
  done
  # stub check (prints a real verdict, so is_self_skip never reclassifies it) + the two-row throwaway registry
  printf '#!/bin/sh\necho "OK: stub verified"\nexit 0\n' > "$_ksd/pass.sh"
  printf '%s\n' "check control kst-marked --kitselftest sh $_ksd/pass.sh" "check control kst-plain sh $_ksd/pass.sh" > "$_ksd/registry.sh"
  # classifier stubs: `ordinary` + exit 3 (a mechanism that ignores the exit status would SKIP — the leg must catch it)
  printf '#!/bin/sh\necho ordinary\nexit 3\n' > "$_ksd/failclass.sh"
  # _ks_run <classifier-or-empty> [verify.sh args...] -> the run's combined output (rc deliberately ignored:
  # the footer of a two-row registry is not under test). Classifier passed positionally, not as a prefix
  # assignment, so nothing persists after a function call on any shell.
  _ks_run() {
    _ksc=$1; shift
    # `env -u CI -u GITHUB_ACTIONS`: the seams are REFUSED under CI, and this selftest itself runs in CI.
    env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" VERIFY_CLASSIFIER="$_ksc" sh "$_SELF" "$@" 2>&1 || true
  }
  # _ks_row <output> <row> <token> : 0 when the row line carries that token (PASS or N-A)
  _ks_row() { printf '%s\n' "$1" | grep -Eq "\\[control\\] +$2 +$3\$"; }
  _ks_noticelines() { printf '%s\n' "$1" | grep -c '^kit selftests not re-run:' || true; }
  # the REAL classifier, run from the repo root (this script cd'd there) against an absolute listing path
  _ks_class() { sh conformance/promotion-readiness.sh --class --changed "$1" 2>/dev/null | tail -1; }
  # _ks_full <label> <output> : the marked row RAN (PASS), no N-A on it, no skip notice — a FULL battery
  _ks_full() {
    _ks_row "$2" kst-marked PASS || _ks_die "$1: the --kitselftest row did not RUN to PASS — a skip fired where the full battery was required" "output was:" "$2"
    if _ks_row "$2" kst-marked 'N-A'; then _ks_die "$1: the --kitselftest row rendered N-A where the full battery was required"; fi
    _ks_row "$2" kst-plain PASS || _ks_die "$1: the plain row did not run to PASS" "output was:" "$2"
    [ "$(_ks_noticelines "$2")" = 0 ] || _ks_die "$1: a skip notice was printed although nothing was skipped"
  }

  # K1 — THE SECURITY PROPERTY: a listing naming only the guard (.claude/hooks/guard.sh) is control-plane by the
  # REAL classifier, so every --kitselftest row RUNS. Two-part: the classifier answer is pinned first, so the
  # leg cannot go green by a classifier drifting to `ordinary` AND the mechanism skipping together.
  printf '.claude/hooks/guard.sh\n' > "$_ksd/k1.list"
  [ "$(_ks_class "$_ksd/k1.list")" = control-plane ] || _ks_die "K1: the REAL classifier no longer calls .claude/hooks/guard.sh control-plane — the skip's whole safety premise (design §6) is gone"
  _ks_k1=$(_ks_run "" --changed "$_ksd/k1.list" --summary-file "$_ksd/k1.summary")
  _ks_full K1 "$_ks_k1"

  # K2 — an ordinary listing skips the marked row as N-A, leaves the plain row running, prints ONE notice
  # naming the skipped row and carrying the kit version. The REAL classifier again (pinned not control-plane).
  printf 'src/app.ts\n' > "$_ksd/k2.list"
  _ks_c2=$(_ks_class "$_ksd/k2.list")
  case "$_ks_c2" in ordinary|sensitive) ;; *) _ks_die "K2: the REAL classifier answered '$_ks_c2' for src/app.ts, not ordinary/sensitive — the leg would be vacuous" ;; esac
  _ks_k2=$(_ks_run "" --changed "$_ksd/k2.list" --summary-file "$_ksd/k2.summary")
  _ks_row "$_ks_k2" kst-marked 'N-A' || _ks_die "K2: an app-only listing did not render the --kitselftest row N-A" "output was:" "$_ks_k2"
  if _ks_row "$_ks_k2" kst-marked PASS; then _ks_die "K2: the skipped row ALSO rendered PASS — N-A must replace PASS, never accompany it"; fi
  _ks_row "$_ks_k2" kst-plain PASS || _ks_die "K2: a plain row in the same registry stopped running when a --kitselftest row was skipped" "output was:" "$_ks_k2"
  [ "$(_ks_noticelines "$_ks_k2")" = 1 ] || _ks_die "K2: want exactly ONE 'kit selftests not re-run:' notice line, got $(_ks_noticelines "$_ks_k2")" "output was:" "$_ks_k2"
  printf '%s\n' "$_ks_k2" | grep '^kit selftests not re-run:' | grep -q 'kit v' || _ks_die "K2: the notice does not carry the kit version ('kit v<ver>')"
  printf '%s\n' "$_ks_k2" | grep '^kit selftests not re-run:' | grep -q 'kst-marked' || _ks_die "K2: the notice does not name the skipped row (kst-marked)"

  # K3 — EVERY unknown costs time, never coverage: four legs, each must run the marked row in full.
  _ks_k3a=$(_ks_run "")                                              # (a) no --changed at all (the hand run)
  _ks_full "K3a (no --changed)" "$_ks_k3a"
  : > "$_ksd/k3.empty"                                               # (b) an EMPTY listing
  _ks_k3b=$(_ks_run "" --changed "$_ksd/k3.empty")
  _ks_full "K3b (empty listing)" "$_ks_k3b"
  _ks_k3c=$(_ks_run "" --changed "$_ksd/no-such-listing")            # (c) a NONEXISTENT listing path
  _ks_full "K3c (nonexistent listing)" "$_ks_k3c"
  _ks_k3d=$(_ks_run "$_ksd/failclass.sh" --changed "$_ksd/k2.list")  # (d) classifier exits non-zero (after printing `ordinary`)
  _ks_full "K3d (classifier exits non-zero)" "$_ks_k3d"
  # and the stub seam is itself live: the same stub class WITHOUT a failing exit must be able to skip (else K3d is vacuous)
  printf '#!/bin/sh\necho ordinary\nexit 0\n' > "$_ksd/okclass.sh"
  _ks_k3e=$(_ks_run "$_ksd/okclass.sh" --changed "$_ksd/k2.list")
  _ks_row "$_ks_k3e" kst-marked 'N-A' || _ks_die "K3: VERIFY_CLASSIFIER is not honoured (a stub answering 'ordinary', exit 0 did not skip) — leg K3d would be vacuous" "output was:" "$_ks_k3e"

  # SEAM leg (security) — the two test seams must NEVER produce a verdict. A seam run whose rows all PASS must
  # still print the loud stderr banner, end with an UNVERIFIED RESULT, and exit 2; both seams are checked.
  # The registry seam is always on (the real registry would run for minutes); pass 1 adds nothing, pass 2 also
  # sets the classifier seam, whose banner must then be named too.
  printf '#!/bin/sh\necho control-plane\nexit 0\n' > "$_ksd/cpclass.sh"
  for _kss in VERIFY_SELFTEST_REGISTRY VERIFY_CLASSIFIER; do
    if [ "$_kss" = VERIFY_CLASSIFIER ]; then _ks_sv_cls="$_ksd/cpclass.sh"; else _ks_sv_cls=""; fi
    if _ks_sout=$(env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" VERIFY_CLASSIFIER="$_ks_sv_cls" sh "$_SELF" --changed "$_ksd/k1.list" 2>&1); then _ks_srcode=0; else _ks_srcode=$?; fi
    _ks_row "$_ks_sout" kst-marked PASS || _ks_die "SEAM($_kss): the all-PASS stub registry did not run (leg vacuous)" "output was:" "$_ks_sout"
    [ "$_ks_srcode" = 2 ] || _ks_die "SEAM($_kss): a test-seam run that would otherwise be all-PASS exited $_ks_srcode, not 2 — an env var could forge a green"
    printf '%s\n' "$_ks_sout" | grep -q "verify: TEST SEAM ACTIVE ($_kss) — this run is NOT a verdict" || _ks_die "SEAM($_kss): no loud 'TEST SEAM ACTIVE ($_kss)' banner"
    printf '%s\n' "$_ks_sout" | grep -q '^RESULT: UNVERIFIED (TEST SEAM ACTIVE' || _ks_die "SEAM($_kss): the summary does not say UNVERIFIED / TEST SEAM ACTIVE"
  done

  # SEAM-UNDER-CI leg — a seam under CI=true (or GITHUB_ACTIONS) is REFUSED: exit 2, the refusal, and NO row output.
  for _kci in CI GITHUB_ACTIONS; do
    if _ks_cout=$(env -u CI -u GITHUB_ACTIONS "$_kci=true" VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" sh "$_SELF" --changed "$_ksd/k2.list" 2>&1); then _ks_crc=0; else _ks_crc=$?; fi
    [ "$_ks_crc" = 2 ] || _ks_die "SEAM-CI($_kci): a seam under $_kci=true exited $_ks_crc, not 2 (refused)"
    printf '%s\n' "$_ks_cout" | grep -q '^verify: REFUSED' || _ks_die "SEAM-CI($_kci): no 'verify: REFUSED' message" "output was:" "$_ks_cout"
    if _ks_row "$_ks_cout" kst-marked PASS || _ks_row "$_ks_cout" kst-marked 'N-A'; then _ks_die "SEAM-CI($_kci): rows ran although the seam must be refused before anything else"; fi
  done

  # K1b / K1c / floor legs — the LITERAL FORCED-FULL FLOOR (S1/R2/R5/R7). Each listing is paired with a classifier
  # stub answering `ordinary`, exit 0, so ONLY the floor can force the full run (the stub's skip power is proven by
  # K3e above). K1b: an unnamed .kit/ conf (agent-autonomy's on-disk leg). K1c: the guard itself, with the classifier
  # declassifying it (a PR that broke _cpp_match). Then a .shellcheckrc, a case-folded .GITHUB/ path, and a CRLF listing.
  _ks_floor() {  # <label> <listing-bytes-printf-format>
    printf "$2" > "$_ksd/floor.list"
    _ks_full "$1" "$(_ks_run "$_ksd/okclass.sh" --changed "$_ksd/floor.list")"
  }
  _ks_floor K1b '.kit/newthing.conf\n'
  _ks_floor K1c '.claude/hooks/guard-core.sh\n'
  _ks_floor 'floor(.shellcheckrc)' 'src/.shellcheckrc\n'
  _ks_floor 'floor(.GITHUB case-fold)' '.GITHUB/x\n'
  _ks_floor 'floor(CRLF listing)' 'src/app.ts\r\n'
  # S7: a non-ASCII byte forces the full battery (Unicode fold evasion: long-s U+017F = UTF-8 \305\277 aliasing `scripts/`).
  _ks_floor 'floor(S7 non-ASCII long-s)' '\305\277cripts/x.sh\n'
  # S6: a floor ERROR is a full run, not "no hit". There is no awk seam, so a stub `awk` that fails is put FIRST on PATH for the
  # child only; with the classifier stubbed `ordinary` a fail-open floor would skip, a fail-closed one runs the full battery.
  mkdir -p "$_ksd/failbin"; printf '#!/bin/sh\nexit 2\n' > "$_ksd/failbin/awk"; chmod +x "$_ksd/failbin/awk"
  printf 'src/app.ts\n' > "$_ksd/floor.list"
  _ks_oldpath=$PATH; PATH="$_ksd/failbin:$PATH"
  _ks_s6=$(_ks_run "$_ksd/okclass.sh" --changed "$_ksd/floor.list")
  PATH=$_ks_oldpath
  _ks_full "S6 (floor awk fails => full run)" "$_ks_s6"

  # K4 — a control-plane path RENAMED AWAY (git diff --no-renames lists old AND new): the old path alone
  # keeps the class control-plane, so the full battery runs. REAL classifier, two-line listing.
  printf 'scripts/old-name.sh\nsrc/new-name.ts\n' > "$_ksd/k4.list"
  [ "$(_ks_class "$_ksd/k4.list")" = control-plane ] || _ks_die "K4: the REAL classifier did not call a listing containing scripts/old-name.sh control-plane"
  _ks_k4=$(_ks_run "" --changed "$_ksd/k4.list")
  _ks_full "K4 (renamed-away control-plane path)" "$_ks_k4"

  # K7 — --summary-file receives the notice when rows were skipped (K2's run), and NOTHING when none were (K1's).
  [ -s "$_ksd/k2.summary" ] || _ks_die "K7: --summary-file stayed empty although a row was skipped — the notice never reached the run page"
  grep -q '^kit selftests not re-run:' "$_ksd/k2.summary" || _ks_die "K7: the --summary-file content is not the skip notice"
  grep -q 'kit v' "$_ksd/k2.summary" || _ks_die "K7: the --summary-file notice lacks the kit version"
  [ ! -s "$_ksd/k1.summary" ] || _ks_die "K7: --summary-file was written although NO row was skipped (guard-only listing)"

  # ── E-C1..E-C5 (SWAS-720, errata 2026-11-04-adopter-ci-kit-tests-out-errata.md E2/E5) — `--kit-selftests-on-change` ──
  # An adopter's CI passes the flag; with no usable listing (a first push, the weekly run, a non-default branch) the --kitselftest rows
  # render N-A. A kit-touching listing still runs everything, `--kit-selftests` overrides, a kit tree refuses the flag, and a run
  # WITHOUT the flag is unchanged. Each cell is a function over a SOURCE script that builds a fresh temp tree around a COPY of it
  # (an adopter tree has no kit marker; the kit tree gets docs/ROADMAP-KIT.md), so the SAME cell runs on the shipped file (must pass)
  # and on a MUTANT of it (must fail): a cell no mutant can redden is vacuous. Mutants select their line by its `# E2:<tag>` end-of-line tag.
  _ke_mk() {  # <src-script> <dir> [kit] -> a tree whose conformance/verify.sh is a copy of <src-script>
    rm -rf "$2"; mkdir -p "$2/conformance" || return 1
    cp "$1" "$2/conformance/verify.sh" || return 1
    if [ "${3:-}" = kit ]; then mkdir -p "$2/docs" && : > "$2/docs/ROADMAP-KIT.md" || return 1; fi
  }
  _ke_run() {  # <tree> <classifier-or-empty> [verify args...] -> the combined output (rc ignored: the stub registry is a seam run)
    _ke_t=$1; _ke_c=$2; shift 2
    env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" VERIFY_CLASSIFIER="$_ke_c" sh "$_ke_t/conformance/verify.sh" "$@" 2>&1 || true
  }
  _ke_full() {  # <output> : both stub rows PASS and no skip notice (the full battery ran); sets _ke_why on failure
    _ks_row "$1" kst-marked PASS || { _ke_why="the --kitselftest row did not RUN to PASS"; return 1; }
    _ks_row "$1" kst-plain PASS || { _ke_why="the plain row did not run to PASS"; return 1; }
    [ "$(_ks_noticelines "$1")" = 0 ] || { _ke_why="a skip notice was printed although everything ran"; return 1; }
  }
  _ke_na() {  # <output> : the marked row is N-A, the plain row still runs, ONE notice names the cause and never says "passed"
    _ks_row "$1" kst-marked 'N-A' || { _ke_why="the --kitselftest row did not render N-A"; return 1; }
    _ks_row "$1" kst-plain PASS || { _ke_why="the plain row stopped running"; return 1; }
    [ "$(_ks_noticelines "$1")" = 1 ] || { _ke_why="want exactly ONE skip notice"; return 1; }
    _ke_n=$(printf '%s\n' "$1" | grep '^kit selftests not re-run:')
    printf '%s\n' "$_ke_n" | grep -q 'kit selftests not re-run: 1 rows .* no changed-path listing' || { _ke_why="the notice does not name the count and the cause (no changed-path listing)"; return 1; }
    if printf '%s\n' "$_ke_n" | grep -qi 'passed'; then _ke_why="the notice says 'passed'"; return 1; fi
  }
  _ke_c1() {  # E-C1 (re-cut by errata 2): flag + NO --changed at all => N-A + notice
    _ke_mk "$1" "$_ksd/ke1" || { _ke_why="no tree"; return 1; }
    _ke_na "$(_ke_run "$_ksd/ke1" "" --kit-selftests-on-change)" || return 1
  }
  _ke_c6() {  # R-C4 (errata 2): flag + a --changed that is GIVEN but empty, missing or valueless => everything runs; only an absent one skips
    _ke_mk "$1" "$_ksd/ke6" || { _ke_why="no tree"; return 1; }
    : > "$_ksd/ke6.empty"
    _ke_full "$(_ke_run "$_ksd/ke6" "" --kit-selftests-on-change --changed "$_ksd/ke6.empty")" || { _ke_why="empty listing: $_ke_why"; return 1; }
    _ke_full "$(_ke_run "$_ksd/ke6" "" --kit-selftests-on-change --changed "$_ksd/ke6.none")" || { _ke_why="missing listing: $_ke_why"; return 1; }
    _ke_full "$(_ke_run "$_ksd/ke6" "" --kit-selftests-on-change --changed)" || { _ke_why="valueless --changed: $_ke_why"; return 1; }
  }
  _ke_c7() {  # F9: the flag with --output-file is a usage error (exit 2) before anything runs; the registry seam makes a missing refusal a DIFFERENT exit-2 message, never a long recorded run
    _ke_mk "$1" "$_ksd/ke7" || { _ke_why="no tree"; return 1; }
    if _ke_o=$(env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" sh "$_ksd/ke7/conformance/verify.sh" --kit-selftests-on-change --output-file "$_ksd/ke7.rec" 2>&1); then _ke_rc=0; else _ke_rc=$?; fi
    [ "$_ke_rc" = 2 ] || { _ke_why="exit $_ke_rc, not 2"; return 1; }
    printf '%s\n' "$_ke_o" | grep -q '^verify: usage error — --kit-selftests-on-change cannot be combined with --output-file' || { _ke_why="no usage-error line"; return 1; }
    if [ -e "$_ksd/ke7.rec" ]; then _ke_why="a record was written"; return 1; fi
  }
  _ke_c2() {  # E-C2: flag + a floor listing, or a listing the classifier calls control-plane => everything runs
    _ke_mk "$1" "$_ksd/ke2" || { _ke_why="no tree"; return 1; }
    printf '.github/workflows/ci.yml\n' > "$_ksd/ke2.floor"
    _ke_full "$(_ke_run "$_ksd/ke2" "$_ksd/okclass.sh" --kit-selftests-on-change --changed "$_ksd/ke2.floor")" || return 1
    printf 'src/app.ts\n' > "$_ksd/ke2.app"
    _ke_full "$(_ke_run "$_ksd/ke2" "$_ksd/cpclass.sh" --kit-selftests-on-change --changed "$_ksd/ke2.app")" || return 1
  }
  _ke_c3() {  # E-C3: flag + --kit-selftests => everything runs, with no listing and with an app-only one
    _ke_mk "$1" "$_ksd/ke3" || { _ke_why="no tree"; return 1; }
    _ke_full "$(_ke_run "$_ksd/ke3" "" --kit-selftests-on-change --kit-selftests)" || return 1
    printf 'src/app.ts\n' > "$_ksd/ke3.app"
    _ke_full "$(_ke_run "$_ksd/ke3" "$_ksd/okclass.sh" --kit-selftests-on-change --kit-selftests --changed "$_ksd/ke3.app")" || return 1
  }
  _ke_c4() {  # E-C4: flag on a KIT tree => exit 2, the refusal, and not one row (the stub registry's own seam exit is 2 too, so rows are the tell)
    _ke_mk "$1" "$_ksd/ke4" kit || { _ke_why="no tree"; return 1; }
    if _ke_o=$(env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 VERIFY_SELFTEST_REGISTRY="$_ksd/registry.sh" sh "$_ksd/ke4/conformance/verify.sh" --kit-selftests-on-change 2>&1); then _ke_rc=0; else _ke_rc=$?; fi
    [ "$_ke_rc" = 2 ] || { _ke_why="exit $_ke_rc, not 2"; return 1; }
    printf '%s\n' "$_ke_o" | grep -q '^verify: --kit-selftests-on-change is refused on a kit tree' || { _ke_why="no refusal line"; return 1; }
    if printf '%s\n' "$_ke_o" | grep -q '\[control\]'; then _ke_why="a row ran on a kit tree under the flag"; return 1; fi
  }
  _ke_c5() {  # E-C5: WITHOUT the flag an adopter tree with no listing runs everything (the kit's own artifact-gate run)
    _ke_mk "$1" "$_ksd/ke5" || { _ke_why="no tree"; return 1; }
    _ke_full "$(_ke_run "$_ksd/ke5" "")" || return 1
  }
  _ke_mut() {  # <label> <cell> <sed-script> : the cell must FAIL on the mutant
    sed "$3" "$_SELF" > "$_ksd/ke-mut.sh" || _ks_die "$1: sed failed"
    if cmp -s "$_SELF" "$_ksd/ke-mut.sh"; then _ks_die "$1: the mutant changed nothing — its tag moved; retarget the sed"; fi
    if "$2" "$_ksd/ke-mut.sh"; then _ks_die "$1: the mutant SURVIVED — the cell passed on a file with the behaviour removed (vacuous)"; fi
  }
  for _kec in c1:E-C1 c2:E-C2 c3:E-C3 c4:E-C4 c5:E-C5 c6:R-C4 c7:F9; do
    "_ke_${_kec%%:*}" "$_SELF" || _ks_die "${_kec#*:}: $_ke_why"
  done
  _ke_mut E-C1 _ke_c1 '/# E2:nolist$/s/.*/:/'
  _ke_mut E-C2 _ke_c2 '/# E2:nolist$/s/ && \[ "\$KS_GIVEN" = 0 \]//'
  _ke_mut E-C3 _ke_c3 '/# E2:all$/s/.*/:/'
  _ke_mut E-C4 _ke_c4 '/# E2:kit$/s/.*/:/'
  _ke_mut E-C5 _ke_c5 '/# E2:init$/s/KS_ON_CHANGE=0/KS_ON_CHANGE=1/'
  _ke_mut R-C4 _ke_c6 '/# E2:nolist$/s/\[ "\$KS_GIVEN" = 0 \]/[ ! -s "$KS_CHANGED" ]/'
  _ke_mut F9 _ke_c7 '/# E2:of$/s/.*/:/'

  # ── R-C1 / R-C5 (SWAS-720 errata 2, R1) — a refused listing runs everything ──
  # The listing step's OWN script text (taken from each shipped GitHub profile) is run against a fixture repository: a diff that names a
  # path holding a newline, an empty diff, and a non-hex or too-short sha must each leave KIT_CHANGED pointing at the one-line listing
  # `.github/kit-listing-refused`, and verify's literal floor then runs every row; a normal diff lists its path; the all-zero first-push
  # before writes nothing. The cell runs on the shipped text (must pass) and on mutants of it (must fail).
  _rc_ext() {  # <profile-ci.yml> <out-script> : the listing step's run: block, de-indented by 10
    awk '
      /^      - name: Changed-path listing/ { st = 1; next }
      st == 1 && /^        run: \|[[:space:]]*$/ { st = 2; next }
      st == 2 { if ($0 ~ /^[[:space:]]*$/) { print ""; next } if (substr($0, 1, 10) == "          ") { print substr($0, 11); next } exit }
    ' "$1" > "$2" && [ -s "$2" ]
  }
  _rc_fix() {  # a fixture repository: c0, c1 (adds a path holding a newline), c2 (adds src/app.ts)
    rm -rf "$_ksd/rc"; mkdir -p "$_ksd/rc/repo" "$_ksd/rc/tmp" || return 1
    _rcr="$_ksd/rc/repo"
    git -C "$_rcr" init -q || return 1
    printf 'a\n' > "$_rcr/app.txt"; git -C "$_rcr" add app.txt || return 1
    git -C "$_rcr" -c commit.gpgsign=false -c user.email=t@example.invalid -c user.name=t commit -q -m c0 || return 1
    _rc_c0=$(git -C "$_rcr" rev-parse HEAD) || return 1
    : > "$_rcr/$(printf 'x\ny')"; git -C "$_rcr" add -A || return 1
    git -C "$_rcr" -c commit.gpgsign=false -c user.email=t@example.invalid -c user.name=t commit -q -m c1 || return 1
    _rc_c1=$(git -C "$_rcr" rev-parse HEAD) || return 1
    mkdir -p "$_rcr/src"; printf 'b\n' > "$_rcr/src/app.ts"; git -C "$_rcr" add -A || return 1
    git -C "$_rcr" -c commit.gpgsign=false -c user.email=t@example.invalid -c user.name=t commit -q -m c2 || return 1
    _rc_c2=$(git -C "$_rcr" rev-parse HEAD) || return 1
    _ke_mk "$_SELF" "$_ksd/rctree"
  }
  _rc_go() {  # <script> <pull_request|push> <base-or-before-sha> : run the step in the fixture repo; _rc_kc = the KIT_CHANGED it wrote ('' if none)
    : > "$_ksd/rc/env"; rm -f "$_ksd/rc/tmp/kit-changed.txt" "$_ksd/rc/tmp/kit-changed.z"
    if [ "$2" = push ]; then _rcb=""; _rca="$3"; else _rcb="$3"; _rca=""; fi
    ( cd "$_ksd/rc/repo" && env -i PATH="$PATH" HOME="$_ksd/rc" GITHUB_EVENT_NAME="$2" BASE_SHA="$_rcb" BEFORE_SHA="$_rca" GITHUB_SHA="$_rc_c2" RUNNER_TEMP="$_ksd/rc/tmp" GITHUB_ENV="$_ksd/rc/env" sh -e "$1" ) > /dev/null 2>&1 || true
    _rc_kc=$(sed -n 's/^KIT_CHANGED=//p' "$_ksd/rc/env")
  }
  _rc_refused() {  # <label> : the last _rc_go wrote the floor-hitting listing, and verify then runs every row off it
    [ -n "$_rc_kc" ] || { _ke_why="$1: no KIT_CHANGED was assigned, so verify would skip"; return 1; }
    [ "$(cat "$_rc_kc" 2>/dev/null)" = ".github/kit-listing-refused" ] || { _ke_why="$1: the listing is not the refusal line"; return 1; }
    _ke_full "$(_ke_run "$_ksd/rctree" "$_ksd/okclass.sh" --kit-selftests-on-change --changed "$_rc_kc")" || { _ke_why="$1: $_ke_why"; return 1; }
  }
  _rc_cell() {  # <listing-step-script>
    _rc_fix || { _ke_why="no fixture repository"; return 1; }
    _rc_go "$1" pull_request "$_rc_c0"; _rc_refused "newline path" || return 1
    _rc_go "$1" pull_request "$_rc_c2"; _rc_refused "empty diff" || return 1
    _rc_go "$1" pull_request "zzzzzzzz"; _rc_refused "non-hex sha" || return 1
    _rc_go "$1" pull_request "abc123"; _rc_refused "short sha" || return 1
    _rc_go "$1" pull_request "$_rc_c1"
    [ "$(cat "${_rc_kc:-/nonexistent}" 2>/dev/null)" = "src/app.ts" ] || { _ke_why="a normal diff did not list its path"; return 1; }
    _rc_go "$1" push "0000000000000000000000000000000000000000"
    if [ -n "$_rc_kc" ] || [ -e "$_ksd/rc/tmp/kit-changed.txt" ]; then _ke_why="the all-zero first-push before wrote a listing"; return 1; fi
  }
  _rc_n=0
  for _rcp in profiles/*/ci.yml; do
    [ -f "$_rcp" ] || continue
    _rc_ext "$_rcp" "$_ksd/rc-step.sh" || _ks_die "R-C1: $_rcp has no extractable 'Changed-path listing' run: block"
    _rc_cell "$_ksd/rc-step.sh" || _ks_die "R-C1 ($_rcp): $_ke_why"
    _rc_n=$((_rc_n+1))
  done
  if [ -f docs/ROADMAP-KIT.md ] && [ "$_rc_n" -lt 1 ]; then _ks_die "R-C1: no profile ci.yml was exercised on the kit tree"; fi
  if [ "$_rc_n" -ge 1 ]; then
    _rc_ext profiles/typescript-node/ci.yml "$_ksd/rc-good.sh" || _ks_die "R-C1: the typescript-node profile has no extractable listing step"
    _rc_mut() {  # <label> <sed-script> : the cell must FAIL on the mutated step text
      sed "$2" "$_ksd/rc-good.sh" > "$_ksd/rc-mut.sh" || _ks_die "$1: sed failed"
      if cmp -s "$_ksd/rc-good.sh" "$_ksd/rc-mut.sh"; then _ks_die "$1: the mutant changed nothing — retarget the sed"; fi
      if _rc_cell "$_ksd/rc-mut.sh"; then _ks_die "$1: the mutant SURVIVED — the cell passed on a step text with the behaviour removed (vacuous)"; fi
    }
    _rc_mut R-C1 '/^ *else$/,/^ *fi$/{/^ *fi$/!d;}'
    _rc_mut R-C5 "s/|'') refuse ;; esac/|'') exit 0 ;; esac/"
    _rc_mut R-C5-length 's/-eq 64 \] || refuse/-eq 64 ] || exit 0/'
  fi

  # ROWTIMES (SWAS-372) — `--timing-file <file>` appends one `<name>\t<seconds>\t<verdict>` line per row; absent = no file,
  # and the printed rows are byte-identical either way. Stub registry (the two rows plus one that sleeps 2 s), so it costs
  # ~2 s. The sleeper is the non-vacuity row (design 2026-10-24-ci-shaping §7): it must record >= 2, so a constant-0
  # timer reds here; the line count must equal the rendered rows. Nothing after this leg reads registry.sh but K6 (a grep).
  printf '#!/bin/sh\nsleep 2\necho "OK: slept"\nexit 0\n' > "$_ksd/sleep.sh"
  printf '%s\n' "check control kst-marked --kitselftest sh $_ksd/pass.sh" "check control kst-plain sh $_ksd/pass.sh" "check control kst-sleep sh $_ksd/sleep.sh" > "$_ksd/registry.sh"
  _ks_rt="$_ksd/rowtimes.tsv"
  printf 'stale-row\t99\tPASS\n' > "$_ks_rt"   # a pre-existing file is REPLACED, never appended to
  _ks_rt_on=$(_ks_run "" --timing-file "$_ks_rt")
  if grep -q '^stale-row' "$_ks_rt"; then _ks_die "ROWTIMES: a pre-existing --timing-file was appended to, not replaced" "file was:" "$(cat "$_ks_rt")"; fi
  _ks_rt_rows=$(printf '%s\n' "$_ks_rt_on" | grep -Ec '^  \[control\] ')
  [ "$_ks_rt_rows" = 3 ] || _ks_die "ROWTIMES: the stub run rendered $_ks_rt_rows rows, not 3 (leg vacuous)" "output was:" "$_ks_rt_on"
  [ "$(grep -c '' "$_ks_rt" 2>/dev/null)" = "$_ks_rt_rows" ] || _ks_die "ROWTIMES: --timing-file did not get exactly one line per rendered row (want $_ks_rt_rows)" "file was:" "$(cat "$_ks_rt" 2>/dev/null)"
  _ks_rt_sl=$(awk -F '\t' '$1 == "kst-sleep" { print $2 }' "$_ks_rt")
  case "$_ks_rt_sl" in ''|*[!0-9]*) _ks_die "ROWTIMES: the kst-sleep line has no whole-seconds field" "file was:" "$(cat "$_ks_rt")" ;; esac
  [ "$_ks_rt_sl" -ge 2 ] || _ks_die "ROWTIMES: a row that sleeps 2 s recorded $_ks_rt_sl s (a constant-0 timer?)" "file was:" "$(cat "$_ks_rt")"
  grep -Eq "^kst-marked$(printf '\t')[0-9]+$(printf '\t')PASS\$" "$_ks_rt" || _ks_die "ROWTIMES: no 'kst-marked<TAB>secs<TAB>PASS' line" "file was:" "$(cat "$_ks_rt")"
  grep -Eq "^kst-plain$(printf '\t')[0-9]+$(printf '\t')PASS\$" "$_ks_rt" || _ks_die "ROWTIMES: no 'kst-plain<TAB>secs<TAB>PASS' line" "file was:" "$(cat "$_ks_rt")"
  rm -f "$_ks_rt"
  _ks_rt_off=$(_ks_run "")
  [ ! -e "$_ks_rt" ] || _ks_die "ROWTIMES: a file appeared although --timing-file was absent"
  [ "$_ks_rt_on" = "$_ks_rt_off" ] || _ks_die "ROWTIMES: the printed output differs with --timing-file present vs absent (must be byte-identical)"

  # VP (SWAS-376, C1(ii)) — the renderer-probe line the hermetic lane classifies. The shipped probe path is `out=$(... sh "$_SELF" ...) || true`
  # followed by ONE print of the agent-autonomy row's rendered verdict; here the SAME capture shape (the seam run, `_ks_run`) feeds the
  # SHIPPED function over stub registries, and the computed line is held in a variable, never printed (a printed stub line would make the
  # lane see two probe lines and read `not run/unknown`). The match is anchored and whole-name: a longer `agent-autonomy-alias` row, or a
  # [doc] row of the same name, must never be read as the battery.
  printf '#!/bin/sh\necho "N/A: agent-autonomy deferred to CI job guard-battery (stub)"\nexit 0\n' > "$_ksd/vp-na.sh"
  printf '#!/bin/sh\necho "FAIL: stub"\nexit 1\n' > "$_ksd/vp-fail.sh"
  printf '#!/bin/sh\necho "cannot verify: stub has no credentials"\nexit 2\n' > "$_ksd/vp-unv.sh"
  _vp_fn=_vs_probe_; _vp_fn="${_vp_fn}line"   # the name is assembled from parts so the VP-site scan below does not count its own text
  command -v "$_vp_fn" >/dev/null 2>&1 || _ks_die "VP: the probe-line function ($_vp_fn) is not defined — the renderer probe prints no agent-autonomy line, so the hermetic lane cannot tell a deferred battery from a full run"
  _vp_is() {  # <label> <want-verdict> <registry-row>... : the probe line over a stub registry run
    _vpl=$1; _vpw=$2; shift 2
    printf '%s\n' "$@" > "$_ksd/registry.sh"
    _vpo=$(_ks_run "")
    _vpg=$(_vs_probe_line "$_vpo")
    [ "$_vpg" = "renderer probe: agent-autonomy $_vpw" ] || _ks_die "VP($_vpl): the probe line read '$_vpg', want 'renderer probe: agent-autonomy $_vpw'" "output was:" "$_vpo"
  }
  _vp_is N-A N-A "check control agent-autonomy sh $_ksd/vp-na.sh"
  _vp_is PASS PASS "check control agent-autonomy sh $_ksd/pass.sh"
  _vp_is FAIL FAIL "check control agent-autonomy sh $_ksd/vp-fail.sh"
  _vp_is UNVERIFIED UNVERIFIED "check control agent-autonomy sh $_ksd/vp-unv.sh"
  _vp_is absent absent "check control kst-plain sh $_ksd/pass.sh"
  _vp_is doc-row absent "check doc agent-autonomy sh $_ksd/pass.sh"
  _vp_is alias-first PASS "check control agent-autonomy-alias sh $_ksd/vp-na.sh" "check control agent-autonomy sh $_ksd/pass.sh"
  _vp_is alias-only absent "check control agent-autonomy-alias sh $_ksd/vp-na.sh"
  # fix round: two anchored rows are not one battery (the lane's one-line rule), and a MISCONFIGURED row is a recognised verdict, not `absent`
  _vp_is two-rows absent "check control agent-autonomy sh $_ksd/vp-na.sh" "check control agent-autonomy sh $_ksd/pass.sh"
  _vp_is MISCONFIGURED MISCONFIGURED "check control agent-autonomy sh -c 'echo \"usage: vpmc.sh [x]\" >&2; exit 2' conformance/vpmc.sh"
  # VP-site: the shipped file prints the line ONCE — one bare call, directly after the probe's `out=$(... "$_SELF" ...) || true` line, on `$out`.
  # Every other use (these legs) is inside a command substitution.
  _vp_want="$_vp_fn \"\$out\""
  _vp_sites=$(awk -v fn="$_vp_fn" '
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    index($0, fn "()") { prev = $0; next }
    index($0, "$(" fn) { prev = $0; next }
    index($0, fn) { n++; s = $0; p = prev }
    { prev = $0 }
    END { print n + 0; sub(/^ +/, "", s); print s; sub(/^ +/, "", p); print p }' "$_SELF")
  _vp_n=$(printf '%s\n' "$_vp_sites" | sed -n 1p); _vp_s=$(printf '%s\n' "$_vp_sites" | sed -n 2p); _vp_p=$(printf '%s\n' "$_vp_sites" | sed -n 3p)
  [ "$_vp_n" = 1 ] || _ks_die "VP-site: the file prints the renderer probe line $_vp_n time(s), want exactly 1 (a stub leg that prints its line, or a dropped print, breaks the lane's one-line rule)"
  [ "$_vp_s" = "$_vp_want" ] || _ks_die "VP-site: the one print is '$_vp_s', want '$_vp_want' (the probe's own output)"
  case "$_vp_p" in
    'out=$(VERIFY_SKIP_PREFLIGHT=1 '*'sh "$_SELF" 2>&1) || true') ;;
    *) _ks_die "VP-site: the print does not directly follow the renderer probe command (previous line: '$_vp_p')" ;;
  esac

  # K6 — LAST: the REAL registry carries exactly the
  # counted --kitselftest rows (SWAS-605, below), and agent-autonomy's is one of them. Read off this file's own `^check` rows, the same
  # single source the census reads; the fixtures above are printf strings, so they cannot satisfy these greps.
  # SWAS-605: the count is EXACT (22 = the 8 earlier rows + the 12 read in Task 0, less eval-harness, which SWAS-625 removed, and escalation-seam, whose row SWAS-626 removed, + the 4 read in SWAS-420B), so a marker dropped by accident and a
  # marker added to a row that never had its inputs read both red; changing the set on purpose changes this number in the diff.
  _ks_count() { grep -Ec '^check +[a-z]+ +("[^"]*"|[A-Za-z0-9_.-]+) +--kitselftest( |$)' "$1" || true; }
  _ks_nrows=$(_ks_count "$_SELF")
  [ "${_ks_nrows:-0}" -eq 22 ] || _ks_die "K6: the registry has ${_ks_nrows:-0} --kitselftest rows, not exactly 22 — a marker was dropped or added; change this number in the same diff only after the row's inputs were read"
  sed 's/^\(check control runaway-killswitch\) --kitselftest/\1/' "$_SELF" > "$_ksd/k6-dropped.sh"
  cmp -s "$_SELF" "$_ksd/k6-dropped.sh" && _ks_die "K6: mutant (i) changed nothing - its target row (runaway-killswitch) moved; retarget the sed"
  [ "$(_ks_count "$_ksd/k6-dropped.sh")" -ne 22 ] || _ks_die "K6: mutant (i) — one marker removed — still counts 22, so the exact count would not catch a dropped marker"
  sed 's/^\(check control selftest-hermetic\) /\1 --kitselftest /' "$_SELF" > "$_ksd/k6-added.sh"
  cmp -s "$_SELF" "$_ksd/k6-added.sh" && _ks_die "K6: mutant (ii) changed nothing - its target row (selftest-hermetic) moved or is already marked; retarget the sed"
  [ "$(_ks_count "$_ksd/k6-added.sh")" -ne 22 ] || _ks_die "K6: mutant (ii) — one marker added to an unmarked row — still counts 22, so the exact count would not catch an unread row"
  grep -Eq '^check +control +agent-autonomy +--kitselftest( |$)' "$_SELF" || _ks_die "K6: the agent-autonomy row does not carry --kitselftest — the 532 s row the whole change exists to skip"
  # K7 (SWAS-420B) — the four moved rows carry the marker, release-tag (its static half) does not and its unflagged row still runs release-tag-wired.sh, and release-tag-wired.sh no longer runs the selftest
  # (that call is graded by release-tag-selftest). <verify-copy> <wired-copy>; rc 0 holds, 1 broken.
  _k7_holds() {
    for _k7n in harness-adapter-selftest ci-gates-selftest inception-done-surface release-tag-selftest; do
      grep -Eq "^check +control +$_k7n +--kitselftest( |\$)" "$1" || return 1
    done
    ! grep -Eq '^check +control +release-tag +--kitselftest( |$)' "$1" || return 1
    grep -Eq '^check +control +release-tag +sh conformance/release-tag-wired\.sh' "$1" || return 1
    ! grep -Ev '^[[:space:]]*#' "$2" | grep -Eq '(sh +)?"?\$(_core|\{_core\})"? +--selftest|release-tag\.sh"? +--selftest' || return 1
  }
  _k7_wired="$(dirname "$_SELF")/release-tag-wired.sh"
  _k7_holds "$_SELF" "$_k7_wired" || _ks_die "K7: a moved row lost --kitselftest, release-tag gained it, or release-tag-wired.sh runs the release-tag selftest again (it is graded by release-tag-selftest)"
  sed 's/^\(check control ci-gates-selftest\) --kitselftest/\1/' "$_SELF" > "$_ksd/k7-dropped.sh"
  cmp -s "$_SELF" "$_ksd/k7-dropped.sh" && _ks_die "K7: mutant (i) changed nothing - its target row (ci-gates-selftest) moved; retarget the sed"
  ! _k7_holds "$_ksd/k7-dropped.sh" "$_k7_wired" || _ks_die "K7: mutant (i) — a moved row's marker dropped — still holds, so the cell would not catch it"
  sed '/^  \[ -f "\$_core" \]/a\
  sh "$_core" --selftest >/dev/null 2>&1 || rc=1' "$_k7_wired" > "$_ksd/k7-wired.sh"
  cmp -s "$_k7_wired" "$_ksd/k7-wired.sh" && _ks_die "K7: mutant (ii) changed nothing - the presence-check line of release-tag-wired.sh moved; retarget the sed"
  ! _k7_holds "$_SELF" "$_ksd/k7-wired.sh" || _ks_die "K7: mutant (ii) — the selftest call put back into release-tag-wired.sh — still holds, so the cell would not catch it"

  # ── SI (SWAS-1008 slice 3) — the selftest-input map census: design 3.1 legs 1-3, errata E1.2, E7, E8, E9, E26, E29 ──
  # conformance/selftest-inputs.tsv says which kit files each --kitselftest row reads (the slice-4 verify mode reads it;
  # nothing in this slice skips a row). Judged HERE, in kit CI, on the kit tree and on a DEFAULT export (SWAS-1011 design 8 (b)):
  #   leg 1  every map row is a registry row; every --kitselftest row has map lines OR is named in the ledger below
  #   leg 2  a row's own script is one of its inputs; every glob matches a file the default export ships
  #   leg 3  agent-autonomy's resolved inputs equal aa_input_list on this tree, tracked files only (E9, E26)
  #   plus   no profiles/ line (E8) · scripts/ lines are exact paths (E1.2) · `!` is exact and agent-autonomy's alone (E29)
  #          · the map is its own @all input (E7) · the manifest names no line for itself
  # What it cannot see: a selftest that starts reading a file its map omits (SWAS-1014).
  # SWAS-1050 S4 adds the @hermetic legs (HC1-HC3: a row with input lines carries exactly one `@hermetic` line (SWAS-1152, HC1s: or exactly one `@scheduled` line), the record lists it HERMETIC with
  # a <row>-plant cell and a run link, and a row the record grades otherwise has no lines (SWAS-1152, HC3s: unless it carries an `@scheduled` line; HC-S judges that line against the closed list `_si_sched`)) and the required-absent legs (RA-C1-RA-C3: the `?` lines of
  # each of promotion-verify, promotion-actuate and ci-gates-selftest that is off the ledger below; no `?` path in the export's manifest scope; a `?` line
  # only on a row with @hermetic). Two reader-failure checks (a map reader that exits non-zero reds the unmatched leg and RA-C2) are marked SI:rcum and SI:rcra.
  # The record is export-ignored, so those legs run only here, behind the kit-tree latch below.
  # LEDGER of --kitselftest rows with NO map line yet, and why (a row leaves it in the PR that maps it; one on it with lines reds):
  #   row shellcheck           P3 by nature: lints the adopter's own scripts, which no manifest covers (E5, E8)
  #   promotion-actuate        ungraded: no doc answers what guard-core.sh reads in its GUARD fixtures (1050 errata E2 item 1), so no map line and no `?` line
  #   row harness-adapter-selftest  no green PLANT-PROOF on the gating run 46326557900 (SWAS-1050 S4b): its map lines are dropped
  #   row promotion-verify     no green PLANT-PROOF on the gating run 46326557900 (SWAS-1050 S4b): its shape-(c) compare read DIFFER, so its map lines and `?` lines are dropped
  #   row ci-gates-selftest    no green PLANT-PROOF on the gating run 46326557900 (SWAS-1050 S4b): its map lines and `?` line are dropped
  # (promotion-verify and ci-gates-selftest left the ledger in SWAS-1050 S4 and came back in S4b; each leaves it again in the PR that maps it with a green proof. prepush-lane and inception-done-surface
  # left it in SWAS-1152: each carries map lines and an @scheduled line, and the reason it is not @hermetic (HEAD-SEEDED, E8, E51, E50) is on its record row.)
  # A ledger row is never skipped through the map: the manifest branch runs it on any run it decides; the hybrid's on-change branch (E11 (a)) can still skip it on an app-only change.
  _si_ledger='shellcheck promotion-actuate harness-adapter-selftest promotion-verify ci-gates-selftest'
  # SWAS-1152 HC-S: the closed list of rows that may carry an @scheduled line, one per line: <row> <DECISIONS id that deferred it> <known unmappable inputs, comma-separated, or - for none>.
  # A third row needs an entry here and a DECISIONS entry, both reviewed in a kit PR.
  _si_sched='prepush-lane D-241129-1 profiles/typescript-node/ci.yml
inception-done-surface D-241129-1 -'
  _si_dec=docs/governance/DECISIONS.md
  _si_t=$(printf '\t')
  _si_map=conformance/selftest-inputs.tsv
  # one awk program, two modes. scope: the paths of the list file that a (named) row's lines match, `!` paths removed.
  # unmatched: the map lines that match nothing on the list. `*` is any run of characters, `/` included; the census
  # admits only letters, digits and `. _ / * + -` in a path, so the glob-to-regex conversion below is exact.
  _si_awk='
    function rx(g,  i, c, o) {
      o = "^"
      for (i = 1; i <= length(g); i++) {
        c = substr(g, i, 1)
        if (c == "*") o = o ".*"
        else if (c == ".") o = o "\\."
        else if (c == "+") o = o "\\+"
        else o = o c
      }
      return o "$"
    }
    BEGIN { FS = "\t" }
    FNR == NR {
      if ($0 ~ /^#/ || NF < 2) next
      if ($2 == "@hermetic") next   # SI:herm  the HC legs read this line, it is no path
      if ($2 == "@scheduled") next   # SI:sched  the HC legs read this line, it is no path
      if (substr($2, 1, 1) == "?") next   # SI:rq  the RA legs read this line, it is a path that must be ABSENT
      n++; r[n] = $1; v[n] = $2
      if (substr($2, 1, 1) == "!") { ex[$1 SUBSEP substr($2, 2)] = 1; re[n] = ""; next }
      re[n] = rx($2); next
    }
    {
      for (i = 1; i <= n; i++) {
        if (re[i] == "" || $0 !~ re[i]) continue
        if (mode == "unmatched") { hit[i] = 1; continue }
        if ((row == "" || r[i] == row) && !((r[i] SUBSEP $0) in ex)) { print; next }
      }
    }
    END { if (mode == "unmatched") for (i = 1; i <= n; i++) if (re[i] != "" && !hit[i]) print r[i] "\t" v[i] }'
  _si_run() { awk -v mode="$1" -v row="$2" "$_si_awk" "$3" "$4"; }   # <scope|unmatched> <row or empty> <map> <list>
  # the registry's rows from THIS file's own `^check` lines (the single source K6 reads): name, flagged, own script
  awk '/^check / { nm = $3; gsub(/"/, "", nm); fl = ($4 == "--kitselftest") ? "1" : "0"; sc = ""; if (fl == "1" && $5 == "sh") sc = $6; print nm "\t" fl "\t" sc }' "$_SELF" > "$_ksd/si-reg"
  _si_regf="$_ksd/si-reg"   # the census reads the registry facts from here (a cell points it at an edited copy)
  # _si_aa_cmp <tree> <map> <1|0> : rc 0 when the map's agent-autonomy inputs equal aa_input_list's on <tree>. aa_input_list lists
  # untracked files (find under .claude/), which the manifest cannot state; the 1 form compares against the tracked files only (E26).
  _si_aa_cmp() {
    awk '/^aa_input_list[(][)] [{]/,/^}/' conformance/agent-autonomy.sh > "$_ksd/si-aa.fn"
    [ -s "$_ksd/si-aa.fn" ] || return 2
    ( cd "$1" && git ls-files ) | LC_ALL=C sort > "$_ksd/si-tracked"
    _si_run scope agent-autonomy "$2" "$_ksd/si-tracked" | LC_ALL=C sort -u > "$_ksd/si-res"
    ( . "$_ksd/si-aa.fn"; aa_input_list "$1" ) | LC_ALL=C sort -u > "$_ksd/si-aa"
    if [ "$3" = 1 ]; then LC_ALL=C comm -12 "$_ksd/si-aa" "$_ksd/si-tracked" > "$_ksd/si-aa2"; else cp "$_ksd/si-aa" "$_ksd/si-aa2"; fi
    cmp -s "$_ksd/si-res" "$_ksd/si-aa2"
  }
  # SWAS-1050 S4: the record HC2 and HC3 judge (export-ignored, so only a kit tree has it; a cell points _si_rec at an edited copy), and
  # _si_rec_rows <record> : one line per row of every table headed `Row ... Grade`: the row's name (the first backticked token of its first
  # cell), TAB, the first backticked token of its Grade cell ("not graded" when it has none), TAB, 1 when the line holds the token `<row>-plant` (the
  # row's own name, compared as a string and never as a regex, since row names hold ( ) and .; conduct, not enforced: it reads the token's text only),
  # TAB, 1 when the line cites https://github.com/<o>/<r>/actions/runs/<digits>. The leg reads the whole line, so the column is the record's choice.
  _si_rec=docs/reviews/2026-11-23-selftest-hermetic-inventory-1008.md
  _si_rec_rows() {
    awk -F'|' '
      !/^\|/ { gi = 0; next }
      { gsub(/\\\|/, "\001") }
      $2 ~ /^ *Row/ { gi = 0; for (i = 2; i < NF; i++) { c = $i; gsub(/^ +| +$/, "", c); if (c == "Grade") gi = i }; next }
      gi == 0 { next }
      {
        if (!match($2, /`[^`]+`/)) next
        nm = substr($2, RSTART + 1, RLENGTH - 2)
        g = "not graded"
        if (match($gi, /`[^`]+`/)) g = substr($gi, RSTART + 1, RLENGTH - 2)
        pl = (index($0, "`" nm "-plant`") > 0) ? 1 : 0
        lk = ($0 ~ "https://github[.]com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/actions/runs/[0-9]+") ? 1 : 0
        print nm "\t" g "\t" pl "\t" lk
      }' "$1"
  }
  # SWAS-1152 HC-S: _si_rec_sched <record> <row> <known unmappable inputs, comma-separated, or -> : one finding per line for the row's first record line, selected as _si_rec_rows selects it
  # (the first backticked token of the first cell of a `Row ... Grade` table). By string compare (index()), never a regex: NOROW (no such row), NOBECAUSE (no `scheduled because` text), INPUT <path> (a
  # listed input not named as a backticked path). The grade is read by HC-S from _si_rec_rows' own output, as HC2 reads it.
  _si_rec_sched() {
    awk -F'|' -v want="$2" -v ins="$3" '
      !/^\|/ { gi = 0; next }
      { gsub(/\\\|/, "\001") }
      $2 ~ /^ *Row/ { gi = 0; for (i = 2; i < NF; i++) { c = $i; gsub(/^ +| +$/, "", c); if (c == "Grade") gi = i }; next }
      gi == 0 || done { next }
      {
        if (!match($2, /`[^`]+`/)) next
        if (substr($2, RSTART + 1, RLENGTH - 2) != want) next
        done = 1
        if (index($0, "scheduled because") == 0) print "NOBECAUSE"
        n = split(ins, a, ",")
        for (k = 1; k <= n; k++) if (a[k] != "" && a[k] != "-" && index($0, "`" a[k] "`") == 0) print "INPUT " a[k]
      }
      END { if (!done) print "NOROW" }' "$1"
  }
  # _si_hc <map> <export file list> : the @hermetic legs (E5, E30, E54) and the required-absent legs (E48, E55), one reason per finding, none when all hold.
  #   HC1  a row with any input line carries exactly one marker line, @hermetic or @scheduled
  #   HC2  an @hermetic line names the record, which lists the row graded HERMETIC, names its -plant cell and cites an actions/runs link
  #   HC3  a row the record grades as anything else has no map line at all, unless it carries an @scheduled line (SWAS-1152)
  #   HC-S an @scheduled line names the record; its row is in the closed list _si_sched, whose entry cites a DECISIONS id that DECISIONS.md holds as an entry heading; the record grades
  #        the row HEAD-SEEDED or LIVE-TREE, with a `scheduled because` reason and each of the entry's known unmappable inputs named as a backticked path
  #   RA-C1  each of promotion-verify, promotion-actuate and ci-gates-selftest that is OFF the ledger carries its `?` lines: three for each promotion
  #          row, one for ci-gates-selftest. A ledger row has no map lines, so it is skipped and the requirement returns when it leaves the ledger (E12)
  #   RA-C2  no `?` path is in the default export's manifest scope (a path in the export's manifest scope can never be required absent)
  #   RA-C3  a `?` line is only on a row that carries an @hermetic line
  _si_hc() {
    _hc_m=$1; _hc_x=$2
    if [ -f "$_si_rec" ]; then _si_rec_rows "$_si_rec" > "$_ksd/si-rec"; else
      : > "$_ksd/si-rec"; echo "HC2: the record $_si_rec is absent, so HC2 and HC3 judge nothing"
    fi
    awk -F'\t' '/^#/ || NF < 2 || $1 == "@all" { next } $2 == "@hermetic" || $2 == "@scheduled" { h[$1]++; next } substr($2, 1, 1) == "?" { next } { i[$1] = 1 } END { for (r in i) if (h[r] != 1) print r }' "$_hc_m" | LC_ALL=C sort | while IFS= read -r _hc_r; do
      echo "HC1: $_hc_r has input lines but not exactly one marker line (@hermetic or @scheduled)"
    done
    awk -F'\t' '/^#/ || NF != 3 || $2 != "@hermetic" { next } { print $1 "\t" $3 }' "$_hc_m" | while IFS="$_si_t" read -r _hc_r _hc_p; do
      if [ "$_hc_p" != "$_si_rec" ]; then echo "HC2: $_hc_r is marked @hermetic but names $_hc_p, not the record $_si_rec"; continue; fi
      awk -F'\t' -v r="$_hc_r" '$1 == r && $2 == "HERMETIC" && $3 == 1 && $4 == 1 { f = 1 } END { exit !f }' "$_ksd/si-rec" || echo "HC2: $_hc_r is marked @hermetic but its record row is not graded HERMETIC with a -plant cell and an actions/runs link"
    done
    awk -F'\t' '/^#/ || NF < 2 || $1 == "@all" { next } { print $1 }' "$_hc_m" | LC_ALL=C sort -u > "$_ksd/si-hc-rows"
    awk -F'\t' '/^#/ || NF < 2 { next } $2 == "@scheduled" { print $1 }' "$_hc_m" | LC_ALL=C sort -u > "$_ksd/si-hc-sched"
    awk -F'\t' '$2 != "HERMETIC" { print $1 }' "$_ksd/si-rec" | LC_ALL=C sort -u | LC_ALL=C comm -12 - "$_ksd/si-hc-rows" | LC_ALL=C comm -23 - "$_ksd/si-hc-sched" | while IFS= read -r _hc_r; do
      echo "HC3: $_hc_r is graded other than HERMETIC in the record, yet the map has lines for it"
    done
    awk -F'\t' '/^#/ || NF != 3 || $2 != "@scheduled" { next } { print $1 "\t" $3 }' "$_hc_m" | while IFS="$_si_t" read -r _hs_r _hs_p; do
      if [ "$_hs_p" != "$_si_rec" ]; then echo "HC-S: $_hs_r is marked @scheduled but names $_hs_p, not the record $_si_rec"; continue; fi
      _hs_e=$(printf '%s\n' "$_si_sched" | awk -v r="$_hs_r" '$1 == r { print; exit }')
      if [ -z "$_hs_e" ]; then echo "HC-S: $_hs_r is marked @scheduled but is not in the closed list _si_sched"; continue; fi
      _hs_id=$(printf '%s\n' "$_hs_e" | awk '{ print $2 }'); _hs_in=$(printf '%s\n' "$_hs_e" | awk '{ print $3 }')
      if [ ! -f "$_si_dec" ]; then echo "HC-S: $_si_dec is absent, so the DECISIONS id $_hs_id cannot be read"; else
        awk -v id="$_hs_id" 'index($0, "**`" id "`") == 1 { f = 1 } END { exit !f }' "$_si_dec" || echo "HC-S: the closed-list entry for $_hs_r cites $_hs_id, which $_si_dec does not hold as an entry heading"
      fi
      awk -F'\t' -v r="$_hs_r" '$1 == r && ($2 == "HEAD-SEEDED" || $2 == "LIVE-TREE") { f = 1 } END { exit !f }' "$_ksd/si-rec" || echo "HC-S: $_hs_r is marked @scheduled but its record row is not graded HEAD-SEEDED or LIVE-TREE"
      [ -f "$_si_rec" ] || continue
      _si_rec_sched "$_si_rec" "$_hs_r" "$_hs_in" | while IFS= read -r _hs_f; do
        case "$_hs_f" in
          NOROW) echo "HC-S: $_hs_r has no row in the record $_si_rec" ;;
          NOBECAUSE) echo "HC-S: the record row of $_hs_r has no 'scheduled because' reason" ;;
          INPUT*) echo "HC-S: the record row of $_hs_r does not name its known unmappable input ${_hs_f#INPUT }" ;;
        esac
      done
    done
    for _ra_r in promotion-verify promotion-actuate ci-gates-selftest; do
      case " $_si_ledger " in *" $_ra_r "*) continue ;; esac   # SI:rqled
      _ra_ps='docs/ROADMAP-KIT.md conformance/ci-gate-state.sh conformance/adopter-census.sh'
      [ "$_ra_r" != ci-gates-selftest ] || _ra_ps='docs/ROADMAP-KIT.md'
      # shellcheck disable=SC2086  # a space-separated list of fixed paths, split on purpose
      for _ra_p in $_ra_ps; do
        grep -Fqx "$_ra_r${_si_t}?$_ra_p" "$_hc_m" || echo "RA-C1: $_ra_r lacks its required-absent line ?$_ra_p"
      done
    done
    awk -F'\t' '/^#/ || NF != 2 || substr($2, 1, 1) != "?" { next } { print substr($2, 2) }' "$_hc_m" > "$_ksd/si-q"
    _ra_rc=0; _si_run scope "" "$_hc_m" "$_ksd/si-q" > "$_ksd/si-qs" || _ra_rc=$?
    [ "$_ra_rc" = 0 ] || echo "the map reader failed (awk exit $_ra_rc), so RA-C2 judges nothing"   # SI:rcra
    LC_ALL=C sort -u "$_ksd/si-qs" | grep -Fx -f "$_hc_x" | while IFS= read -r _ra_p; do
      echo "RA-C2: ?$_ra_p is in the default export's manifest scope (a path in the export's manifest scope can never be required absent)"
    done
    awk -F'\t' '/^#/ || NF < 2 { next } $2 == "@hermetic" { h[$1] = 1; next } substr($2, 1, 1) == "?" { q[$1] = 1 } END { for (r in q) if (!(r in h)) print r }' "$_hc_m" | LC_ALL=C sort | while IFS= read -r _ra_r; do
      echo "RA-C3: $_ra_r has ? lines but no @hermetic line"
    done
  }
  # _si_census <map> <export file list> : prints every reason it finds (one per line); rc 0 when none
  _si_census() {
    _sc_m=$1; _sc_x=$2; _sc_why=""
    if [ ! -s "$_sc_m" ]; then echo "the map is absent or empty"; return 1; fi
    # the line grammar is the one the verify mode reads (SM:rqg): two fields with an optional `!`, `<row> @hermetic <record>`, `<row> @scheduled <record>` (SWAS-1152), and `<row> ?<exact path>`; the mode alone also refuses an `@all` line with `!` or `*`
    _sc_bad=$(awk -F'\t' '/^#/ || NF == 0 { next } NF == 3 && ($2 == "@hermetic" || $2 == "@scheduled") && $1 ~ "^[A-Za-z0-9_.()-]+$" && $3 ~ "^[A-Za-z0-9._/-]+$" { next } NF == 2 && $1 ~ "^[A-Za-z0-9_.()-]+$" && $2 ~ "^[?][A-Za-z0-9._/+-]+$" { next } NF != 2 || $1 !~ "^(@all|[A-Za-z0-9_.()-]+)$" || $2 !~ "^!?[A-Za-z0-9._/*+-]+$" { print NR ": " $0 }' "$_sc_m")
    [ -z "$_sc_bad" ] || _sc_why="$_sc_why
malformed map line (a row name and one path of letters, digits and . _ / * + -, or '<row> @hermetic <record>', or '<row> @scheduled <record>', or '<row> ?<exact path>'): $(printf '%s' "$_sc_bad" | head -3 | tr '\n' ' ')"
    awk -F'\t' '/^#/ || NF < 2 { next } { p = $2; sub(/^!/, "", p) } p ~ /^profiles\// { print }' "$_sc_m" | grep -q . && _sc_why="$_sc_why
a map line reaches profiles/ (E8: the manifest is profile-independent)"
    awk -F'\t' '/^#/ || NF < 2 { next } { p = $2; sub(/^!/, "", p) } p ~ /^scripts\// && p ~ /[*]/ { print }' "$_sc_m" | grep -q . && _sc_why="$_sc_why
a scripts/ line is a glob (E1.2: exact paths only, incept adds files there)"
    awk -F'\t' '/^#/ || NF < 2 { next } substr($2, 1, 1) == "!" && ($1 != "agent-autonomy" || $2 ~ /[*]/) { print }' "$_sc_m" | grep -q . && _sc_why="$_sc_why
a ! line that is a glob or is not agent-autonomy's (E29)"
    grep -qx "@all${_si_t}conformance/selftest-inputs.tsv" "$_sc_m" || _sc_why="$_sc_why
no '@all conformance/selftest-inputs.tsv' line (E7: the map is its own input, or an edit that drops a line is unseen)"
    grep -q "${_si_t}conformance/kit-release.sha256\$" "$_sc_m" && _sc_why="$_sc_why
a map line names conformance/kit-release.sha256 (the manifest holds no line for itself)"
    awk -F'\t' '/^#/ || NF < 2 || $1 == "@all" { next } { print $1 }' "$_sc_m" | LC_ALL=C sort -u > "$_ksd/si-mapnames"
    awk -F'\t' '{ print $1 }' "$_si_regf" | LC_ALL=C sort -u > "$_ksd/si-regnames"
    awk -F'\t' '$2 == "1" { print $1 }' "$_si_regf" | LC_ALL=C sort -u > "$_ksd/si-flagged"
    # shellcheck disable=SC2086  # the ledger is a space-separated list of row names, split on purpose
    printf '%s\n' $_si_ledger | LC_ALL=C sort -u > "$_ksd/si-ledger"
    _sc_x1=$(LC_ALL=C comm -23 "$_ksd/si-mapnames" "$_ksd/si-regnames" | tr '\n' ' ')
    [ -z "$_sc_x1" ] || _sc_why="$_sc_why
a map row is not in the registry: $_sc_x1"
    _sc_x2=$(LC_ALL=C comm -23 "$_ksd/si-flagged" "$_ksd/si-mapnames" | LC_ALL=C comm -23 - "$_ksd/si-ledger" | tr '\n' ' ')
    [ -z "$_sc_x2" ] || _sc_why="$_sc_why
a --kitselftest row has no map line and is not in the ledger: $_sc_x2"
    _sc_x3=$(LC_ALL=C comm -12 "$_ksd/si-mapnames" "$_ksd/si-ledger" | tr '\n' ' ')
    [ -z "$_sc_x3" ] || _sc_why="$_sc_why
a ledger row (no map line yet) has map lines: $_sc_x3"
    _sc_x4=$(LC_ALL=C comm -23 "$_ksd/si-ledger" "$_ksd/si-flagged" | tr '\n' ' ')
    [ -z "$_sc_x4" ] || _sc_why="$_sc_why
a ledger row is not a --kitselftest row: $_sc_x4"
    awk -F'\t' '/^#/ || NF < 2 { next } { print $1 "\t" $2 }' "$_sc_m" > "$_ksd/si-lines"
    while IFS="$_si_t" read -r _sc_n _sc_f _sc_s; do
      [ "$_sc_f" = 1 ] || continue
      awk -F'\t' -v n="$_sc_n" '$1 == n { f = 1 } END { exit !f }' "$_ksd/si-lines" || continue   # no lines at all is leg 1's finding
      if [ -z "$_sc_s" ]; then
        _sc_why="$_sc_why
a mapped row's check line is not 'sh <script>', so its own script cannot be judged: $_sc_n"
        continue
      fi
      grep -Fqx "$_sc_n${_si_t}$_sc_s" "$_ksd/si-lines" || grep -Fqx "@all${_si_t}$_sc_s" "$_ksd/si-lines" || _sc_why="$_sc_why
a mapped row's own script is not one of its inputs: $_sc_n ($_sc_s)"
    done < "$_si_regf"
    _sc_rc=0; _si_run unmatched "" "$_sc_m" "$_sc_x" > "$_ksd/si-unm" || _sc_rc=$?
    [ "$_sc_rc" = 0 ] || _sc_why=$(printf '%s\nthe map reader failed (awk exit %s), so the unmatched leg judges nothing' "$_sc_why" "$_sc_rc")   # SI:rcum
    _sc_x5=$(tr '\t\n' ' ;' < "$_ksd/si-unm")
    [ -z "$_sc_x5" ] || _sc_why="$_sc_why
a map line matches no file in the default export: $_sc_x5"
    _sc_hc=$(_si_hc "$_sc_m" "$_sc_x")
    [ -z "$_sc_hc" ] || _sc_why="$_sc_why
$_sc_hc"
    _si_aa_cmp . "$_sc_m" 1 || _sc_why="$_sc_why
agent-autonomy's resolved inputs differ from aa_input_list on this tree (tracked files)"
    [ -z "$_sc_why" ] && return 0
    printf '%s\n' "$_sc_why" | sed 1d
    return 1
  }
  # a kit tree: ANY of the KIT-ONLY markers is present, so one deletion cannot silence the census. The set is four of the six
  # in KIT_INTERNAL_MARKERS (scripts/incept.sh): the kit's backlog table, its roadmap, its publish-identifiers file and its
  # meta-control log, all export-ignored and files no adopter has. docs/superpowers and .superpowers are left out: a plugin
  # creates them in ADOPTER repos, and the census would then switch on there and red falsely.
  _si_kit=0
  for _si_mk in SPARKWRIGHT-CONSOLIDATED-BACKLOG.md docs/ROADMAP-KIT.md .publish-identifiers docs/governance/meta-control-log.md; do
    if [ -e "$_si_mk" ]; then _si_kit=1; break; fi
  done
  if [ "$_si_kit" = 0 ] || ! git rev-parse --git-dir >/dev/null 2>&1; then
    echo "verify --selftest: SI (selftest-input map census) N-A — not a kit tree in a git repo"
  else
    [ -f "$_si_map" ] || _ks_die "SI: $_si_map is absent (the map of which kit file each --kitselftest row reads)"
    _si_exp="$_ksd/si-exp"
    sh scripts/adopter-export.sh "$_si_exp" >/dev/null 2>&1 || _ks_die "SI: a default export did not build, so the map's globs cannot be judged on it"
    ( cd "$_si_exp" && find . -type f | sed 's|^\./||' | LC_ALL=C sort ) > "$_ksd/si-exp.list"
    # each mutant is one edit of a COPY of the map, and must red for ITS reason (a substring of the census output)
    _si_kill() {  # <label> <reason substring> <sed script>
      sed -e "$3" "$_si_map" > "$_ksd/si-mut"
      if cmp -s "$_si_map" "$_ksd/si-mut"; then _ks_die "SI mutant $1 changed nothing - its target line moved; retarget the sed"; fi
      _sk_out=$(_si_census "$_ksd/si-mut" "$_ksd/si-exp.list") && _ks_die "SI mutant $1: the census stayed green on an edited map"
      printf '%s\n' "$_sk_out" | grep -qF -e "$2" || _ks_die "SI mutant $1: red, but not for its reason ('$2')" "census said:" "$_sk_out"
    }
    # SWAS-1050 S4 cells (design 5 S4: HC1-HC3 with M23-M26, RA-C1-RA-C3 with M27-M29, the widened grammar and _si_awk with M48-M49). Each edits a copy
    # of the map or of the record, so none depends on a row's @hermetic line on the real map and all run BEFORE the live-map
    # line below, which held the red-first for HC1, HC3 and RA-C3 until the data landed (S4b). The cells for RA-C1 (M27, RA-C1b, M27b) run on a fixture map:
    # the live map's promotion-verify and ci-gates-selftest are on the ledger with no lines (S4b), so the fixture adds back their `?` lines. The census cells after M49 (RA-C1b, the readers'
    # skips, RC-EXIT, RX-PIN) are SWAS-1050 E12's; E18 adds RX-PIN's fifth copy (_sm_gawk) with M294 and the M295 plant cell. The appended row is shellcheck (P3 by nature: a row that never carries
    # @hermetic), so the cells hold after the data PR too. SWAS-1152: prepush-lane and inception-done-surface carry @scheduled lines, so X9 (M26) deletes prepush-lane's line instead of appending one.
    _si_kill "HC1 (M23): an input line on a row with no @hermetic line" "HC1: shellcheck has input lines" "\$a\\
shellcheck${_si_t}conformance/shellcheck.sh"
    _si_kill "HC2 (M24): an @hermetic line on a row the record grades P3" "HC2: shellcheck is marked @hermetic" "\$a\\
shellcheck${_si_t}@hermetic${_si_t}$_si_rec"
    _si_kill "HC3 (X9, S4's M26 retargeted): prepush-lane's @scheduled line deleted" "HC3: prepush-lane is graded other than HERMETIC" "/^prepush-lane${_si_t}@scheduled${_si_t}/d"
    # RA-C1 (M27) and RA-C1b run on a fixture: the live map plus the `?` lines of promotion-verify (E48) and ci-gates-selftest (E55), with both rows OFF the ledger
    _rb_keep=$_si_ledger
    _rf_map="$_ksd/si-rf-map"
    { cat "$_si_map"; printf 'promotion-verify\t?docs/ROADMAP-KIT.md\npromotion-verify\t?conformance/ci-gate-state.sh\npromotion-verify\t?conformance/adopter-census.sh\nci-gates-selftest\t?docs/ROADMAP-KIT.md\n'; } > "$_rf_map"
    _rf_ledger='shellcheck promotion-actuate harness-adapter-selftest'
    sed "/^promotion-verify${_si_t}?conformance\\/ci-gate-state\\.sh\$/d" "$_rf_map" > "$_ksd/si-rf-m27"
    if cmp -s "$_rf_map" "$_ksd/si-rf-m27"; then _ks_die "SI mutant M27 changed nothing - its target line moved; retarget the sed"; fi
    _si_ledger=$_rf_ledger
    _rb_o=$(_si_hc "$_rf_map" "$_ksd/si-exp.list")
    _rb_m=$(_si_hc "$_ksd/si-rf-m27" "$_ksd/si-exp.list")
    _si_ledger=$_rb_keep
    if printf '%s\n' "$_rb_o" | grep -qF -e "RA-C1: promotion-verify"; then _ks_die "SI RA-C1 (M27): the pristine fixture was refused" "legs said:" "$_rb_o"; fi
    printf '%s\n' "$_rb_m" | grep -qF -e "RA-C1: promotion-verify lacks its required-absent line ?conformance/ci-gate-state.sh" || _ks_die "SI mutant RA-C1 (M27): one ? line dropped, but not reported for its reason" "legs said:" "$_rb_m"
    _si_kill "RA-C2 (M28): a ? path in the manifest scope" "RA-C2: ?conformance/verify.sh is in the default export's manifest scope" "\$a\\
promotion-verify${_si_t}?conformance/verify.sh"
    _si_kill "RA-C3 (M29): a ? line on a row without @hermetic" "RA-C3: shellcheck has ? lines but no @hermetic line" "\$a\\
shellcheck${_si_t}?docs/ROADMAP-KIT.md"
    _si_kill "a ? line holding a glob (exact paths only)" "malformed map line" "\$a\\
promotion-verify${_si_t}?conformance/*.sh"
    # HC2 (M25): the record's ci-classify row with a run link of the form is accepted, and the same link with no digits is refused (a row with no link)
    _hc_rp="$_ksd/si-rec-link.md"; _hc_rn="$_ksd/si-rec-nolink.md"
    sed 's#^\(| `ci-classify` .*\) |$#\1 https://github.com/o/r/actions/runs/1 |#' "$_si_rec" > "$_hc_rp"
    if cmp -s "$_si_rec" "$_hc_rp"; then _ks_die "SI mutant M25 changed nothing - the ci-classify row of the record moved; retarget the sed"; fi
    sed 's#/actions/runs/[0-9][0-9]*#/actions/runs/none#g' "$_hc_rp" > "$_hc_rn"
    printf 'ci-classify\tconformance/ci-classify-changes.sh\nci-classify\t@hermetic\t%s\n' "$_hc_rp" > "$_ksd/si-hc-p.tsv"
    printf 'ci-classify\tconformance/ci-classify-changes.sh\nci-classify\t@hermetic\t%s\n' "$_hc_rn" > "$_ksd/si-hc-n.tsv"
    _hc_keep=$_si_rec
    _si_rec=$_hc_rp; _hc_o=$(_si_hc "$_ksd/si-hc-p.tsv" "$_ksd/si-exp.list")
    ! printf '%s\n' "$_hc_o" | grep -qF -e "HC2: ci-classify" || _ks_die "SI HC2: a record row graded HERMETIC with a -plant cell and a run link of the form was refused" "legs said:" "$_hc_o"
    _si_rec=$_hc_rn; _hc_o=$(_si_hc "$_ksd/si-hc-n.tsv" "$_ksd/si-exp.list")
    printf '%s\n' "$_hc_o" | grep -qF -e "HC2: ci-classify" || _ks_die "SI mutant M25: a record row with no run link of the form was accepted" "legs said:" "$_hc_o"
    _si_rec=$_hc_keep
    # HC2 (M295, SWAS-1050 E18): a record row naming another row's -plant cell is refused: HC2 binds the <row>-plant token by string compare, not any -plant token
    grep -qF -e '`ci-classify-plant`' "$_hc_rp" || _ks_die "SI M295: the ci-classify row names no ci-classify-plant cell - retarget"
    sed 's#`ci-classify-plant`#`other-plant`#' "$_hc_rp" > "$_ksd/si-rec-plant.md"
    if cmp -s "$_hc_rp" "$_ksd/si-rec-plant.md"; then _ks_die "SI mutant M295 changed nothing - the ci-classify-plant token of the record moved; retarget the sed"; fi
    printf 'ci-classify\tconformance/ci-classify-changes.sh\nci-classify\t@hermetic\t%s\n' "$_ksd/si-rec-plant.md" > "$_ksd/si-hc-pp.tsv"
    _si_rec="$_ksd/si-rec-plant.md"; _hc_o=$(_si_hc "$_ksd/si-hc-pp.tsv" "$_ksd/si-exp.list")
    _si_rec=$_hc_keep
    printf '%s\n' "$_hc_o" | grep -qF -e "HC2: ci-classify" || _ks_die "SI M295: a record row naming another row's -plant cell was accepted" "legs said:" "$_hc_o"
    # M48, M49: _si_awk must set the `?` line and the @hermetic line aside before rx(). The fixture map is the real map plus one of each, and the census
    # must not call either unmatched; with the marked skip cut out of the awk program it must (the cell names the substring it looks for).
    { cat "$_si_map"; printf 'promotion-verify\t?docs/ROADMAP-KIT.md\nci-classify\t@hermetic\t%s\n' "$_si_rec"; } > "$_ksd/si-fxam"
    _si_am() {  # <label> <marker in _si_awk> <reason substring>
      _am_keep=$_si_awk
      _am_ok=$(_si_census "$_ksd/si-fxam" "$_ksd/si-exp.list" || true)
      if printf '%s\n' "$_am_ok" | grep -qF -e "$3"; then _ks_die "SI mutant $1: the unmutated census already says '$3' (a skip that is in place hides nothing)" "census said:" "$_am_ok"; fi
      _si_awk=$(printf '%s\n' "$_si_awk" | sed "/# SI:$2 /d")
      if [ "$_si_awk" = "$_am_keep" ]; then _ks_die "SI mutant $1 changed nothing - its marker moved; retarget the sed"; fi
      _am_out=$(_si_census "$_ksd/si-fxam" "$_ksd/si-exp.list" || true)
      _si_awk=$_am_keep
      printf '%s\n' "$_am_out" | grep -qF -e "$3" || _ks_die "SI mutant $1: red, but not for its reason ('$3')" "census said:" "$_am_out"
    }
    _si_am "M48: the ? skip dropped from _si_awk" rq "promotion-verify ?docs/ROADMAP-KIT.md;"
    _si_am "M49: the @hermetic skip dropped from _si_awk" herm "ci-classify @hermetic;"
    # SWAS-1152 slice A (design 9): HC1s, HC-S, HC3s, SL1, SA-S and SG-S with X6-X8, X10, X11, X38, X40-X42, X62 and X63 (X9 is the HC3 line above, S4's M26 retargeted; MR-S is below). Each edits a COPY of the map, the record, the closed
    # list or the ledger and never the live map (risk 9: the live-map line below dies on any red, so it cannot tell a mutant from the background); all run BEFORE that line.
    [ -f "$_si_dec" ] || _ks_die "SI HC-S: $_si_dec is absent in a kit tree, so the closed list's DECISIONS id cannot be read"
    # the positive cell: against the real DECISIONS.md, which holds the D-241129-1 entry, the live map and the live record are refused by none of HC1s, HC3s and HC-S, and the two rows are off the ledger and on the map (SL1); a lost or renamed heading reds this cell
    _sw_out=$(_si_hc "$_si_map" "$_ksd/si-exp.list")
    for _sw_r in 'HC1: prepush-lane' 'HC1: inception-done-surface' 'HC3: prepush-lane' 'HC3: inception-done-surface' 'HC-S:'; do
      if printf '%s\n' "$_sw_out" | grep -qF -e "$_sw_r"; then _ks_die "SI HC1s/HC3s/HC-S: the live map and record were refused on a good tree ('$_sw_r')" "legs said:" "$_sw_out"; fi
    done
    case " $_si_ledger " in *" prepush-lane "*|*" inception-done-surface "*) _ks_die "SI SL1: prepush-lane or inception-done-surface is still on the ledger" ;; esac
    for _sw_r in prepush-lane inception-done-surface; do
      grep -q "^${_sw_r}${_si_t}" "$_si_map" || _ks_die "SI SL1: $_sw_r has no map line"
    done
    _sw_rec() {  # <label> <reason substring> <sed script on the record> : the record edited by the script (the map's record names pointed at the copy) must red the census for its reason
      sed "$3" "$_si_rec" > "$_ksd/si-swrec.md"
      if cmp -s "$_si_rec" "$_ksd/si-swrec.md"; then _ks_die "SI mutant $1 changed nothing - its target text of the record moved; retarget the sed"; fi
      sed "s#${_si_t}$_si_rec\$#${_si_t}$_ksd/si-swrec.md#" "$_si_map" > "$_ksd/si-swmap"
      _sw_keep=$_si_rec; _si_rec="$_ksd/si-swrec.md"
      _sw_out=$(_si_census "$_ksd/si-swmap" "$_ksd/si-exp.list") && _ks_die "SI mutant $1: the census stayed green on an edited record"
      _si_rec=$_sw_keep
      printf '%s\n' "$_sw_out" | grep -qF -e "$2" || _ks_die "SI mutant $1: red, but not for its reason ('$2')" "census said:" "$_sw_out"
    }
    _sw_run() {  # <label> <reason substring> : the census on the live map, with the variable the cell edited (_si_sched or _si_ledger), must red for its reason
      _sw_out=$(_si_census "$_si_map" "$_ksd/si-exp.list") && _ks_die "SI mutant $1: the census stayed green on an edited list"
      printf '%s\n' "$_sw_out" | grep -qF -e "$2" || _ks_die "SI mutant $1: red, but not for its reason ('$2')" "census said:" "$_sw_out"
    }
    _si_kill "HC1s (X6): inception-done-surface's @scheduled line deleted, its input line left" "HC1: inception-done-surface has input lines but not exactly one marker line (@hermetic or @scheduled)" "/^inception-done-surface${_si_t}@scheduled${_si_t}/d"
    _sw_rec "HC-S (X7): prepush-lane's record row graded P3 by nature" "HC-S: prepush-lane is marked @scheduled but its record row is not graded HEAD-SEEDED or LIVE-TREE" '/^| `prepush-lane` /s#| `HEAD-SEEDED`#| `P3 by nature`#'
    _sw_rec "HC-S (X8): inception-done-surface's record row graded NOT-VERDICT-MOVING" "HC-S: inception-done-surface is marked @scheduled but its record row is not graded HEAD-SEEDED or LIVE-TREE" '/^| `inception-done-surface` /s#| `HEAD-SEEDED`#| `NOT-VERDICT-MOVING`#'
    _sw_keep=$_si_ledger; _si_ledger="$_sw_keep prepush-lane"
    _sw_run "SL1 (X10): prepush-lane kept on the ledger with its lines" "ledger row (no map line yet) has map lines: prepush-lane"
    _si_ledger=$_sw_keep
    _si_kill "HC-S (X40): an @scheduled line on a row outside the closed list" "HC-S: ci-classify is marked @scheduled but is not in the closed list _si_sched" "\$a\\
ci-classify${_si_t}@scheduled${_si_t}$_si_rec"
    _sw_keep=$_si_sched; _si_sched=$(printf '%s\n' "$_sw_keep" | sed 's/D-241129-1/D-000000-0/')
    if [ "$_si_sched" = "$_sw_keep" ]; then _ks_die "SI mutant X41 changed nothing - the closed list no longer cites D-241129-1; retarget the sed"; fi
    _sw_run "HC-S (X41): a closed-list entry citing an id DECISIONS.md lacks" "HC-S: the closed-list entry for prepush-lane cites D-000000-0, which"
    _si_sched=$_sw_keep
    _sw_rec "HC-S (X42): prepush-lane's record row without its unmappable input as a backticked path" "HC-S: the record row of prepush-lane does not name its known unmappable input profiles/typescript-node/ci.yml" '/^| `prepush-lane` /s#`profiles/typescript-node/ci.yml`#profiles/typescript-node/ci.yml#g'
    _sw_rec "HC-S (X62): prepush-lane's record row without 'scheduled because'" "HC-S: the record row of prepush-lane has no 'scheduled because' reason" '/^| `prepush-lane` /s#scheduled because#scheduled for#g'
    _si_kill "HC-S (X63): an @scheduled line naming another record" "HC-S: prepush-lane is marked @scheduled but names docs/reviews/other.md" "/^prepush-lane${_si_t}@scheduled${_si_t}/s#[^/]*\$#other.md#"
    # SA-S (X11): _si_awk sets an @scheduled line aside before rx(); the fixture is S4's si-fxam plus an @scheduled line, so with the marked skip cut the census calls the line unmatched
    printf 'prepush-lane\t@scheduled\t%s\n' "$_si_rec" >> "$_ksd/si-fxam"
    _si_am "X11: the @scheduled skip dropped from _si_awk" sched "prepush-lane @scheduled;"
    # SG-S (X38): the census grammar admits '<row> @scheduled <record>' and nothing looser: a copy of the map with such a line on ci-classify is not called malformed, and with the admit cut out of an extracted _si_census it is
    { cat "$_si_map"; printf 'ci-classify\t@scheduled\t%s\n' "$_si_rec"; } > "$_ksd/si-sgmap"
    _sg_ok=$(_si_census "$_ksd/si-sgmap" "$_ksd/si-exp.list" || true)
    if printf '%s\n' "$_sg_ok" | grep -qF -e "malformed map line"; then _ks_die "SI SG-S: the census grammar refused a '<row> @scheduled <record>' line as malformed" "census said:" "$_sg_ok"; fi
    awk '/^  _si_census[(][)] [{]$/,/^  [}]$/' "$_SELF" > "$_ksd/si-sg.fn"
    [ -s "$_ksd/si-sg.fn" ] || _ks_die "SI mutant X38: no _si_census function could be extracted from this file"
    sed 's/ || \$2 == "@scheduled"//' "$_ksd/si-sg.fn" > "$_ksd/si-sg-m.fn"
    if cmp -s "$_ksd/si-sg.fn" "$_ksd/si-sg-m.fn"; then _ks_die "SI mutant X38 changed nothing - the @scheduled admit of the census grammar moved; retarget the sed"; fi
    _sg_mo=$( . "$_ksd/si-sg-m.fn"; _si_census "$_ksd/si-sgmap" "$_ksd/si-exp.list" || true )
    printf '%s\n' "$_sg_mo" | grep -qF -e "malformed map line" || _ks_die "SI mutant X38: with the @scheduled admit cut the census still did not call the line malformed, so the cell would not catch it" "census said:" "$_sg_mo"
    # RA-C1b (M27b, E12): RA-C1 counts a row's ? lines only when the row is off the ledger. _si_hc is called directly, _si_ledger is saved and restored.
    # Leg (i): promotion-actuate off the ledger, on a map copy with its ? lines deleted, is reported. Leg (ii): ci-gates-selftest ON the ledger, on a copy
    # with its ? line deleted, is not. M27b cuts the marked case line from an extracted copy of _si_hc; leg (ii) then reds.
    sed "/^promotion-actuate${_si_t}?/d" "$_si_map" > "$_ksd/si-rb1"
    sed "/^ci-gates-selftest${_si_t}?/d" "$_rf_map" > "$_ksd/si-rb2"
    if cmp -s "$_rf_map" "$_ksd/si-rb2"; then _ks_die "SI RA-C1b: the map has no ci-gates-selftest ? line to delete - its line moved; retarget the sed"; fi
    _si_ledger='shellcheck'
    _rb_o=$(_si_hc "$_ksd/si-rb1" "$_ksd/si-exp.list")
    _si_ledger=$_rb_keep
    printf '%s\n' "$_rb_o" | grep -qF -e "RA-C1: promotion-actuate lacks its required-absent line ?docs/ROADMAP-KIT.md" || _ks_die "SI RA-C1b (i): a row off the ledger with no ? lines was not reported" "legs said:" "$_rb_o"
    _si_ledger="$_rf_ledger ci-gates-selftest"
    _rb_o=$(_si_hc "$_ksd/si-rb2" "$_ksd/si-exp.list")
    _si_ledger=$_rb_keep
    if printf '%s\n' "$_rb_o" | grep -qF -e "RA-C1: ci-gates-selftest"; then _ks_die "SI RA-C1b (ii): a row on the ledger was held to its ? lines" "legs said:" "$_rb_o"; fi
    awk '/^  _si_hc[(][)] [{]$/,/^  [}]$/' "$_SELF" > "$_ksd/si-hcf"
    [ -s "$_ksd/si-hcf" ] || _ks_die "SI M27b: no _si_hc function could be extracted from this file"
    sed '/# SI:rqled/d' "$_ksd/si-hcf" > "$_ksd/si-hcf-m"
    if cmp -s "$_ksd/si-hcf" "$_ksd/si-hcf-m"; then _ks_die "SI mutant M27b changed nothing - its marker moved; retarget the sed"; fi
    _rb_o=$( . "$_ksd/si-hcf-m"; _si_ledger="$_rf_ledger ci-gates-selftest"; _si_hc "$_ksd/si-rb2" "$_ksd/si-exp.list" )
    printf '%s\n' "$_rb_o" | grep -qF -e "RA-C1: ci-gates-selftest" || _ks_die "SI mutant M27b: with the ledger condition cut, a ledger row was still not held to its ? lines, so the cell would not catch it" "legs said:" "$_rb_o"
    # MR-SCOPE, MR-FX, RX-PIN (E12): the two other map readers, _rm_scope_awk (scripts/adopter-export.sh) and _km_scope (conformance/kit-manifest.sh),
    # set the ? line and the @hermetic line aside before rx(). Each is extracted by range and sourced in a subshell, so the real files are untouched.
    awk '/^_rm_scope_awk[(][)] [{]/,/^}/' scripts/adopter-export.sh > "$_ksd/si-rm.fn"
    [ -s "$_ksd/si-rm.fn" ] || _ks_die "SI MR-FX: no _rm_scope_awk function could be extracted from scripts/adopter-export.sh"
    awk '/^_km_scope[(][)] [{]/,/^}/' conformance/kit-manifest.sh > "$_ksd/si-km.fn"
    [ -s "$_ksd/si-km.fn" ] || _ks_die "SI MR-FX: no _km_scope function could be extracted from conformance/kit-manifest.sh"
    # MR-SCOPE (a pin): the default export's manifest scope is the same with and without the ?, @hermetic and @scheduled lines, in both readers and in the export's own manifest
    awk -F'\t' '/^#/ { print; next } NF >= 2 && ($2 == "@hermetic" || $2 == "@scheduled" || substr($2, 1, 1) == "?") { next } { print }' "$_si_map" > "$_ksd/si-ms-map"
    ( . "$_ksd/si-rm.fn"; _rm_scope_awk "$_si_map" "$_ksd/si-exp.list" ) > "$_ksd/si-ms1.raw" || _ks_die "SI MR-SCOPE: _rm_scope_awk failed on the live map"
    ( . "$_ksd/si-rm.fn"; _rm_scope_awk "$_ksd/si-ms-map" "$_ksd/si-exp.list" ) > "$_ksd/si-ms2.raw" || _ks_die "SI MR-SCOPE: _rm_scope_awk failed on the map without ?, @hermetic and @scheduled lines"
    ( . "$_ksd/si-km.fn"; _km_scope "$_si_exp" ) > "$_ksd/si-ms3.raw" || _ks_die "SI MR-SCOPE: _km_scope failed on the default export"
    [ -s "$_si_exp/conformance/kit-release.sha256" ] || _ks_die "SI MR-SCOPE: the default export has no conformance/kit-release.sha256"
    sed '1d; s/^[0-9a-f]*  //' "$_si_exp/conformance/kit-release.sha256" > "$_ksd/si-ms4.raw"
    for _ms_n in 1 2 3 4; do LC_ALL=C sort -u "$_ksd/si-ms$_ms_n.raw" > "$_ksd/si-ms$_ms_n"; done
    [ -s "$_ksd/si-ms1" ] || _ks_die "SI MR-SCOPE: the default export's manifest scope is empty"
    for _ms_n in 2 3 4; do
      cmp -s "$_ksd/si-ms1" "$_ksd/si-ms$_ms_n" || _ks_die "SI MR-SCOPE: the manifest scope differs (list $_ms_n against the live map's _rm_scope_awk list)" "diff:" "$(diff "$_ksd/si-ms1" "$_ksd/si-ms$_ms_n" | head -5)"
    done
    echo "verify --selftest: SI MR-SCOPE: the default export's manifest scope is $(wc -l < "$_ksd/si-ms1" | tr -d ' ') paths, the same with and without the ?, @hermetic and @scheduled lines, in _rm_scope_awk, _km_scope and the export's own kit-release.sha256"
    # MR-FX (M90-M93, and X36-X37 for MR-S): a fixture tree with q.txt planted (it kills reading 4 of an awk that takes the ? as an ignored anchor), ?q.txt, an @hermetic file and an @scheduled file
    _fx="$_ksd/si-mrfx"; mkdir -p "$_fx/conformance"
    printf 'r\treal.txt\nr\t?q.txt\nr\t@hermetic\trec.md\nr\t@scheduled\trec.md\n' > "$_fx/conformance/selftest-inputs.tsv"
    : > "$_fx/real.txt"; : > "$_fx/q.txt"; : > "$_fx/?q.txt"; : > "$_fx/@hermetic"; : > "$_fx/@scheduled"
    ( cd "$_fx" && find . -type f | sed 's|^\./||' | LC_ALL=C sort ) > "$_ksd/si-mrfx.list"
    _mf_ok() {  # <function file> <rm|km> : 0 when the reader gives exactly real.txt and exits 0 (_km_scope's rc is always 0, so its list decides)
      # shellcheck disable=SC1090  # $1 is an extracted temp copy of the reader (MR-FX), resolved at runtime
      case "$2" in
        rm) _mf_o=$( . "$1"; _rm_scope_awk "$_fx/conformance/selftest-inputs.tsv" "$_ksd/si-mrfx.list" 2>/dev/null ) || return 1 ;;
        *) _mf_o=$( . "$1"; _km_scope "$_fx" 2>/dev/null ) || return 1 ;;
      esac
      [ "$_mf_o" = real.txt ]
    }
    _mf_cut() {  # <label> <rm|km> <function file> <marker> : the reader with its marked skip line cut must NOT give exactly real.txt
      sed "/# $4/d" "$3" > "$3.mut"
      if cmp -s "$3" "$3.mut"; then _ks_die "SI mutant $1 changed nothing - its marker moved; retarget the sed"; fi
      if _mf_ok "$3.mut" "$2"; then _ks_die "SI mutant $1: the reader still gives exactly real.txt with the skip cut, so the cell would not catch it"; fi
    }
    _mf_ok "$_ksd/si-rm.fn" rm || _ks_die "SI MR-FX: _rm_scope_awk on the fixture did not give exactly real.txt (got: $_mf_o)"
    _mf_ok "$_ksd/si-km.fn" km || _ks_die "SI MR-FX: _km_scope on the fixture did not give exactly real.txt (got: $_mf_o)"
    _mf_cut "M90: the ? skip cut from _rm_scope_awk" rm "$_ksd/si-rm.fn" "RM:rq"
    _mf_cut "M91: the @hermetic skip cut from _rm_scope_awk" rm "$_ksd/si-rm.fn" "RM:herm"
    _mf_cut "M92: the ? skip cut from _km_scope" km "$_ksd/si-km.fn" "KM:rq"
    _mf_cut "M93: the @hermetic skip cut from _km_scope" km "$_ksd/si-km.fn" "KM:herm"
    _mf_cut "X36: the @scheduled skip cut from _rm_scope_awk" rm "$_ksd/si-rm.fn" "RM:sched"
    _mf_cut "X37: the @scheduled skip cut from _km_scope" km "$_ksd/si-km.fn" "KM:sched"
    echo "verify --selftest: SI MR-FX: both readers give exactly real.txt on the fixture (real.txt, q.txt, ?q.txt, @hermetic, @scheduled); M90-M93 and X36-X37 killed"
    # RC-EXIT (M103, M104): a map reader that exits non-zero must red the unmatched leg and RA-C2 (the census failed open before). The cell sets _si_awk to
    # `BEGIN { exit 2 }`, runs the census on the live map and requires both reasons; each mutant cuts one marked line from an extracted copy.
    _rc_why1="the map reader failed (awk exit 2), so the unmatched leg judges nothing"
    _rc_why2="the map reader failed (awk exit 2), so RA-C2 judges nothing"
    _rc_keep=$_si_awk
    _si_awk='BEGIN { exit 2 }'
    _rc_o=$(_si_census "$_si_map" "$_ksd/si-exp.list" || true)
    _si_awk=$_rc_keep
    printf '%s\n' "$_rc_o" | grep -qF -e "$_rc_why1" || _ks_die "SI RC-EXIT: a failing map reader did not red the unmatched leg" "census said:" "$_rc_o"
    printf '%s\n' "$_rc_o" | grep -qF -e "$_rc_why2" || _ks_die "SI RC-EXIT: a failing map reader did not red RA-C2" "census said:" "$_rc_o"
    _rc_cut() {  # <label> <census|hc> <marker> <reason> : the function with its marked line cut, run on the same failing reader, must lose its reason
      case "$2" in
        census) awk '/^  _si_census[(][)] [{]$/,/^  [}]$/' "$_SELF" > "$_ksd/si-rc.fn" ;;
        *) awk '/^  _si_hc[(][)] [{]$/,/^  [}]$/' "$_SELF" > "$_ksd/si-rc.fn" ;;
      esac
      [ -s "$_ksd/si-rc.fn" ] || _ks_die "SI mutant $1: no function could be extracted from this file"
      sed "/# SI:$3/d" "$_ksd/si-rc.fn" > "$_ksd/si-rc-m.fn"
      if cmp -s "$_ksd/si-rc.fn" "$_ksd/si-rc-m.fn"; then _ks_die "SI mutant $1 changed nothing - its marker moved; retarget the sed"; fi
      _rc_mo=$( . "$_ksd/si-rc-m.fn"; _si_awk='BEGIN { exit 2 }'; _si_census "$_si_map" "$_ksd/si-exp.list" || true )
      if printf '%s\n' "$_rc_mo" | grep -qF -e "$4"; then _ks_die "SI mutant $1: the reason is still said with its check cut, so the cell would not catch it" "census said:" "$_rc_mo"; fi
    }
    _rc_cut "M103: the unmatched leg's exit check cut" census rcum "$_rc_why1"
    _rc_cut "M104: RA-C2's exit check cut" hc rcra "$_rc_why2"
    # RX-PIN (M105 and M294, kit-only; M294 and the fifth copy, _sm_gawk, are E18's): the five rx() bodies are byte-identical once each line's leading blanks are stripped. A body runs from the line holding
    # `function rx(` to the first line that is only `}` after the line holding `return o "$"`, the end test reading the blank-stripped line too.
    _px_body() {  # <file> <regex of the line the program text starts at> : the rx() body, blanks stripped
      awk -v st="$2" -v q="'" '
        $0 ~ st { on = 1 }
        !on { next }
        { l = $0; sub(/^[ \t]+/, "", l) }
        !inb && index(l, "function rx(") == 1 { inb = 1 }
        !inb && $0 ~ ("[}]" q "$") { exit }
        !inb { next }
        l == "}" && seenret { print l; exit }
        { print l }
        index(l, "return o \"$\"") > 0 { seenret = 1 }' "$1"
    }
    _px_body "$_SELF" '^  _si_awk=' > "$_ksd/si-px1"
    _px_body "$_SELF" '^_sm_awk=' > "$_ksd/si-px2"
    _px_body "$_ksd/si-rm.fn" '^' > "$_ksd/si-px3"
    _px_body "$_ksd/si-km.fn" '^' > "$_ksd/si-px4"
    _px_body "$_SELF" '^_sm_gawk=' > "$_ksd/si-px6"
    for _px_n in 1 2 3 4 6; do [ -s "$_ksd/si-px$_px_n" ] || _ks_die "SI RX-PIN: no rx() body could be extracted (copy $_px_n: 1 _si_awk, 2 _sm_awk, 3 _rm_scope_awk, 4 _km_scope, 6 _sm_gawk)"; done
    for _px_n in 2 3 4 6; do
      cmp -s "$_ksd/si-px1" "$_ksd/si-px$_px_n" || _ks_die "SI RX-PIN: the rx() bodies differ (copy $_px_n against _si_awk's)" "diff:" "$(diff "$_ksd/si-px1" "$_ksd/si-px$_px_n" | head -5)"
    done
    sed 's/"\\\\+"/"+"/' "$_ksd/si-km.fn" > "$_ksd/si-km-m105.fn"
    if cmp -s "$_ksd/si-km.fn" "$_ksd/si-km-m105.fn"; then _ks_die "SI mutant M105 changed nothing - the + line of _km_scope's rx() moved; retarget the sed"; fi
    _px_body "$_ksd/si-km-m105.fn" '^' > "$_ksd/si-px5"
    if cmp -s "$_ksd/si-px1" "$_ksd/si-px5"; then _ks_die "SI mutant M105: the pin still holds with one rx() changed, so the cell would not catch it"; fi
    sed '/^_sm_gawk=/,/^  }/s/o = o "\\\\+"/o = o "+"/' "$_SELF" > "$_ksd/si-gawk-m294.sh"
    if cmp -s "$_SELF" "$_ksd/si-gawk-m294.sh"; then _ks_die "SI mutant M294 changed nothing - the + line of _sm_gawk's rx() moved; retarget the sed"; fi
    _px_body "$_ksd/si-gawk-m294.sh" '^_sm_gawk=' > "$_ksd/si-px7"
    if cmp -s "$_ksd/si-px1" "$_ksd/si-px7"; then _ks_die "SI mutant M294: the pin still holds with _sm_gawk's rx() changed, so the cell would not catch it"; fi
    echo "verify --selftest: SI RX-PIN: the five rx() bodies are equal; M105 and M294 killed"
    _si_out=$(_si_census "$_si_map" "$_ksd/si-exp.list") || _ks_die "SI: the map census is red on the real map" "$_si_out"
    _si_kill "drop one row's lines" "no map line and is not in the ledger: ci-classify" "/^ci-classify${_si_t}/d"
    _si_kill "drop agent-autonomy's scripts/kit-guard line" "agent-autonomy's resolved inputs differ" "/^agent-autonomy${_si_t}scripts\\/kit-guard\$/d"
    _si_kill "drop agent-autonomy's dials.conf exclusion (the ! form is read)" "agent-autonomy's resolved inputs differ" "/^agent-autonomy${_si_t}!\\.kit\\/dials\\.conf\$/d"
    _si_kill "a row name not in the registry" "not in the registry: no-such-row" "\$a\\
no-such-row${_si_t}conformance/verify.sh"
    _si_kill "a profiles/ line" "reaches profiles/" "\$a\\
ci-classify${_si_t}profiles/typescript-node/ci.yml"
    _si_kill "a scripts/ glob" "a scripts/ line is a glob" "\$a\\
ci-classify${_si_t}scripts/*"
    _si_kill "drop the map's own @all line" "no '@all conformance/selftest-inputs.tsv' line" "/^@all${_si_t}conformance\\/selftest-inputs\\.tsv\$/d"
    _si_kill "a ! line on a row that is not agent-autonomy's" "E29" "\$a\\
ci-classify${_si_t}!conformance/verify.sh"
    _si_kill "a glob that matches nothing" "matches no file in the default export" "\$a\\
ci-classify${_si_t}conformance/no-such-input-*.xyz"
    _si_kill "a row's own script dropped from its lines" "own script is not one of its inputs: license-check(selftest)" "/^license-check(selftest)${_si_t}scripts\\/license-check\\.sh\$/d"
    _si_kill "a line for the manifest itself" "names conformance/kit-release.sha256" "\$a\\
ci-classify${_si_t}conformance/kit-release.sha256"
    _si_kill "a ledger row given map lines" "ledger row (no map line yet) has map lines: shellcheck" "\$a\\
shellcheck${_si_t}conformance/shellcheck.sh"
    _si_kill "a ! GLOB on agent-autonomy (E29: exact paths only)" "E29" "\$a\\
agent-autonomy${_si_t}!.kit/*.conf"
    # B3: a flagged, mapped row whose check line is not `sh <script>` is reported, not skipped without a word
    awk -F'\t' -v OFS='\t' '$1 == "license-check(selftest)" { $3 = "" } { print }' "$_si_regf" > "$_ksd/si-reg-b3"
    _si_regf="$_ksd/si-reg-b3"
    _sb3=$(_si_census "$_si_map" "$_ksd/si-exp.list") && _ks_die "SI B3: a mapped row with no 'sh <script>' check line passed the census"
    printf '%s\n' "$_sb3" | grep -qF "is not 'sh <script>'" || _ks_die "SI B3: red, but not for its reason" "$_sb3"
    _si_regf="$_ksd/si-reg"
    # E26: a developer's untracked .claude/settings.local.json is a battery input the manifest can never state. The compare is made
    # on tracked files, so it stays green with the file present; the same compare without that intersection reds (the mutant).
    _si_fx="$_ksd/si-fx"; mkdir -p "$_si_fx/.claude" "$_si_fx/scripts"
    printf 'x\n' > "$_si_fx/.claude/tracked.txt"; printf 'x\n' > "$_si_fx/scripts/kit-guard"
    ( cd "$_si_fx" && git init -q && git add -A )
    printf 'x\n' > "$_si_fx/.claude/settings.local.json"
    _si_aa_cmp "$_si_fx" "$_si_map" 1 || _ks_die "SI E26: an untracked .claude/ file made the agent-autonomy compare red (the compare must read tracked files only)"
    if _si_aa_cmp "$_si_fx" "$_si_map" 0; then _ks_die "SI E26 mutant: without the tracked-files intersection the compare still holds, so the cell cannot see an untracked input"; fi
    echo "verify --selftest: SI selftest-input map census holds (20 map mutants, the M25 record cell, the M295 plant cell, M48 and M49 on the awk, M27b, M90-M93, M103-M105 and M294 on the ledger condition, the two other readers, the exit checks and the rx() pin, the B3 cell and the E26 cell killed; SWAS-1152: HC1s, HC-S, HC3s (X9), SL1, SA-S, SG-S and MR-S, X6-X11, X36-X38, X40-X42, X62 and X63 killed)"
  fi
  rm -rf "$_ksd"

  # ── KR (SWAS-607) — the kit-self rows file is data, judged before anything runs ─────────────────────────────
  # Every leg runs a throwaway COPY of this file with its inline `^check ` rows stripped (what is left of the registry branch is the rows-file
  # logic) in a fixture root, so a refusal exits 2 before any row and a clean run executes only the fixture's own rows. KR1: a kit tree runs
  # every row of the file, a kit tree without it exits 2, seam mode never reads it. KR2: an adopter tree carrying the file exits 2 unread, and
  # each forbidden shape on a kit tree is refused at its line number with NOTHING run (the good row before it must not have fired).
  # KR-BEGIN
  _kr_d=$(mktemp -d) || _ks_die "KR: no tmpdir"
  _kr_root() {  # <name> <kit|adopter> : a fixture root holding the stripped copy and a row script that leaves a canary behind
    mkdir -p "$_kr_d/$1/conformance" "$_kr_d/$1/docs"
    grep -v '^check ' "$_SELF" > "$_kr_d/$1/conformance/verify.sh"
    printf '#!/bin/sh\necho "OK: ran"\n: > ran\n' > "$_kr_d/$1/conformance/ok.sh"
    if [ "$2" = kit ]; then : > "$_kr_d/$1/docs/ROADMAP-KIT.md"; fi
  }
  _kr_go() {  # <name> [VAR=value ...] : run that fixture's copy; CI scrubbed because the seams are refused there, and this runs in CI
    _kg=$1; shift
    _kr_o=$( cd "$_kr_d/$_kg" && env -u CI -u GITHUB_ACTIONS VERIFY_SKIP_PREFLIGHT=1 "$@" sh "$_kr_d/$_kg/conformance/verify.sh" 2>&1 ) && _kr_rc=0 || _kr_rc=$?
  }
  _kr_row() { printf '%s\n' "$_kr_o" | grep -Eq "\\[$1\\] +$2 +PASS\$"; }
  _kr_root kit kit
  printf '%s\n' '# a comment' '' 'check control kr-one --kitself sh conformance/ok.sh' 'check doc kr-two --kitself sh conformance/ok.sh --flag' > "$_kr_d/kit/conformance/verify-kitself.rows"
  _kr_go kit
  [ "$_kr_rc" = 0 ] || _ks_die "KR1: a kit tree with a valid rows file exited $_kr_rc, not 0" "$_kr_o"
  _kr_row control kr-one && _kr_row doc kr-two || _ks_die "KR1: the rows file's rows did not both run to PASS on a kit tree (the kit-self rows would silently stop running)" "$_kr_o"
  printf '%s\n' "$_kr_o" | grep -q 'Summary: 1 control-checks · 1 doc-checks ·' || _ks_die "KR1: the Summary does not count exactly the two rows of the file" "$_kr_o"
  _kr_root nofile kit
  _kr_go nofile
  [ "$_kr_rc" = 2 ] || _ks_die "KR1: a kit tree WITHOUT the rows file exited $_kr_rc, not 2 — the kit-self rows would vanish silently" "$_kr_o"
  printf '%s\n' "$_kr_o" | grep -q 'verify-kitself.rows is missing on a kit tree' || _ks_die "KR1: the missing-file exit does not name its cause" "$_kr_o"
  _kr_root seam kit
  printf '%s\n' 'check control kr-seam --kitself sh conformance/ok.sh' > "$_kr_d/seam/conformance/verify-kitself.rows"
  printf '%s\n' 'check control kr-stub true' > "$_kr_d/seam/stub.sh"
  _kr_go seam VERIFY_SELFTEST_REGISTRY="$_kr_d/seam/stub.sh"
  if printf '%s\n' "$_kr_o" | grep -q 'kr-seam' || [ -e "$_kr_d/seam/ran" ]; then _ks_die "KR1: seam mode read the rows file (the stub registry must stay exact)" "$_kr_o"; fi
  printf '%s\n' "$_kr_o" | grep -q 'kr-stub' || _ks_die "KR1: the seam leg did not run its stub registry (the leg is vacuous)" "$_kr_o"
  _kr_root adopt adopter
  printf '%s\n' 'check control kr-adopt --kitself sh conformance/ok.sh' > "$_kr_d/adopt/conformance/verify-kitself.rows"
  _kr_go adopt
  [ "$_kr_rc" = 2 ] || _ks_die "KR2: an adopter tree carrying the rows file exited $_kr_rc, not 2" "$_kr_o"
  printf '%s\n' "$_kr_o" | grep -q 'exists on an adopter tree' || _ks_die "KR2: the adopter-tree exit does not name its cause" "$_kr_o"
  if [ -e "$_kr_d/adopt/ran" ] || printf '%s\n' "$_kr_o" | grep -q 'kr-adopt'; then _ks_die "KR2: the rows file was READ on an adopter tree" "$_kr_o"; fi
  _kr_shape() {  # <label> <bad line> : the good row first (line 1), the forbidden shape second (line 2): exit 2 at line 2, nothing ran
    _kr_root "shape-$1" kit
    printf '%s\n' 'check control kr-good --kitself sh conformance/ok.sh' "$2" > "$_kr_d/shape-$1/conformance/verify-kitself.rows"
    _kr_go "shape-$1"
    [ "$_kr_rc" = 2 ] || _ks_die "KR2/$1: the forbidden shape exited $_kr_rc, not 2" "$_kr_o"
    printf '%s\n' "$_kr_o" | grep -q 'verify-kitself.rows line 2 ' || _ks_die "KR2/$1: the refusal does not name line 2" "$_kr_o"
    if [ -e "$_kr_d/shape-$1/ran" ] || printf '%s\n' "$_kr_o" | grep -q 'kr-good'; then _ks_die "KR2/$1: a row ran before the file was judged" "$_kr_o"; fi
  }
  # shellcheck disable=SC2016  # the forbidden shapes are literal text
  {
    _kr_shape semicolon 'check control kr-bad --kitself sh conformance/ok.sh; touch evil'
    _kr_shape substitution 'check control kr-bad --kitself sh conformance/ok.sh $(touch evil)'
    _kr_shape dollar 'check control kr-bad --kitself sh conformance/ok.sh $HOME'
    _kr_shape backtick 'check control kr-bad --kitself sh conformance/ok.sh `touch evil`'
    _kr_shape redirect 'check control kr-bad --kitself sh conformance/ok.sh > evil'
    _kr_shape pipe 'check control kr-bad --kitself sh conformance/ok.sh | cat'
    _kr_shape and 'check control kr-bad --kitself sh conformance/ok.sh && touch evil'
    _kr_shape noflag 'check control kr-bad sh conformance/ok.sh'
    _kr_shape script 'check control kr-bad --kitself sh scripts/evil.sh'
    _kr_shape function 'check() { :; }'
    _kr_shape prepush-arg 'check control kr-bad --kitself sh hooks/pre-push --other'
    _kr_shape prepush-bare 'check control kr-bad --kitself sh hooks/pre-push'
    _kr_shape check-spaces 'check  control kr-bad --kitself sh conformance/ok.sh'
  }
  rm -rf "$_kr_d"
  # KR-END

  # ── VA (SWAS-945 erratum E4) — verify prints a column-0 summary of its failed rows, only under the opt-in and only on a red run ─────────────────────────
  # Cells VA-1 .. VA-11 and VA-G drive the SHIPPED _va_note / _va_scan / _va_print, check(), _vs_write_record and the real script end to end on fixtures. The
  # stub-registry seam is refused under GITHUB_ACTIONS and ends its run at its own exit before the summary site, so the end-to-end cells run a stripped copy of
  # this file (no inline rows) on a kit-marked fixture root whose rows come from verify-kitself.rows, as the KR legs do. Each cell names the mutant that must turn
  # it red; the mutant runs are the conductor's, not this file's.
  _vz_d=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the VA legs)"; exit 1; }
  _vz_die() { rm -rf "$_vz_d"; echo "verify --selftest: FAIL ($1)"; shift; for _vzl in "$@"; do echo "  $_vzl"; done; exit 1; }
  _vz_lib_f="$(dirname "$_SELF")/../scripts/fail-annotate.sh"; _vz_json_f="$(dirname "$_SELF")/../scripts/fail-annotate.json"
  [ -r "$_vz_lib_f" ] && [ -r "$_vz_json_f" ] || _vz_die "VA: scripts/fail-annotate.sh or its matcher JSON is not readable beside this file (the library ships in the export, so the E4 cells cannot run)"

  # VA-G: the library still assigns _ka_on on its FA-GATE line, and always (0 first). Mutant: _ka_on renamed in the library.
  [ "$(sed -n 's/^ *if .*\(_ka_on=1\); fi *# FA-GATE$/\1/p' "$_vz_lib_f")" = '_ka_on=1' ] || _vz_die "VA-G: the library's FA-GATE line no longer sets _ka_on=1 — verify's summary gate reads that unexported flag"
  grep -q '^  _ka_on=0$' "$_vz_lib_f" || _vz_die "VA-G: the library no longer assigns _ka_on=0 first — an inherited value would survive an init that does not reach the gate line"

  # VA-1: flag 1, a capture rendered by the REAL line() and emit_diag() with two failed rows (gamma: a leading blank line, leading spaces, a CR and a leading
  # `FAIL `): exactly two lines in the format, reasons stripped. A second capture holds a 400-byte reason (cut to 300) and an empty output ((no output)).
  # Two decoys pin the row pattern's indent: alpha's output starts with an 8-space `[control] inner FAIL`, which the real pattern reads as alpha's reason,
  # and an unindented `[control] outer FAIL` with its own diagnostic, which the real pattern ignores. A loosened pattern (any indent, or the anchor dropped)
  # loses alpha's line or adds an `outer` line. Mutant: _va_scan's row pattern loosened to an unindented row.
  _vz_scan() {  # <lib 0|1> <ka_on 0|1> <capture> : _va_scan then _va_print in a subshell under that gate state, no row noted before
    ( _va_lib=$1; _ka_on=$2; _VA_ROWS=""; _va_scan "$3"; _va_print )
  }
  {
    line "[control]" alpha FAIL; emit_diag alpha "$(printf '  [control] inner FAIL\nFAIL: cause alpha one')"
    printf '%s\n' '[control] outer FAIL'; emit_diag outer "decoy cause"
    line "[control]" beta PASS
    line "[doc]" gamma UNVERIFIED; emit_diag gamma "$(printf '\n  FAIL cause gamma two\r')"
    line "[control]" omega PASS
  } > "$_vz_d/cap1"
  _vz_want=$(printf '%s\n' 'FAIL: verify row alpha (FAIL): [control] inner FAIL' 'FAIL: verify row gamma (UNVERIFIED): cause gamma two')
  _vz_got=$(_vz_scan 1 1 "$_vz_d/cap1")
  [ "$_vz_got" = "$_vz_want" ] || _vz_die "VA-1: the summary of a two-failure capture is not exactly the two expected lines" "want:" "$_vz_want" "got:" "$_vz_got"
  _vz_long=$(awk 'BEGIN { for (i = 0; i < 400; i++) printf "x" }')
  {
    line "[control]" delta FAIL; emit_diag delta "$_vz_long"
    line "[control]" eps MISCONFIGURED; emit_diag eps ""
  } > "$_vz_d/cap2"
  _vz_got=$(_vz_scan 1 1 "$_vz_d/cap2")
  _vz_l1=$(printf '%s\n' "$_vz_got" | sed -n 1p); _vz_l2=$(printf '%s\n' "$_vz_got" | sed -n 2p); _vz_pfx='FAIL: verify row delta (FAIL): '
  [ "${#_vz_l1}" = $((${#_vz_pfx} + 300)) ] || _vz_die "VA-1: a 400-byte reason was not cut to exactly 300 characters" "got: $_vz_l1"
  [ "$_vz_l2" = 'FAIL: verify row eps (MISCONFIGURED): (no output)' ] || _vz_die "VA-1: an empty diagnostic did not read '(no output)'" "got: $_vz_l2"

  # VA-2: flag 0, and the library absent with the flag at 1: the same capture, and check() on a failing stub row, note and print nothing. The flag-1 run of the
  # same check() call is the anchor (it prints the row). Mutants: the gate removed from _va_print; the _va_lib test dropped; the gate removed from _va_note
  # (the noted-rows state below is then non-empty).
  printf '#!/bin/sh\necho "FAIL: stub cause"\nexit 1\n' > "$_vz_d/stubfail.sh"
  _vz_chk() {  # <lib> <ka_on> : check() on a failing stub row under that gate state; the summary, then what was noted
    ( _va_lib=$1; _ka_on=$2; _VA_ROWS=""; controls=0; docs=0; failed=0; unverified=0; ctrl_fail=0; nas=0; misconfigured=0; REQUIRE=0
      check control vachk sh "$_vz_d/stubfail.sh" > /dev/null 2>&1
      _va_print
      printf 'noted:%s' "${_VA_ROWS:-}" )
  }
  [ -z "$(_vz_scan 1 0 "$_vz_d/cap1")" ] || _vz_die "VA-2: the summary printed with the flag at 0"
  [ -z "$(_vz_scan 0 1 "$_vz_d/cap1")" ] || _vz_die "VA-2: the summary printed with the library absent and _ka_on at 1 (an inherited flag was read)"
  # VA-2 seeded: a queue already holding a row, printed directly with the gate off (lib 1 / ka 0, and lib 0 / ka 1): silent. Mutant: the gate removed from _va_print.
  _vz_seed=$(printf 'seed\tFAIL\tseeded cause\n')
  [ -z "$( _va_lib=1; _ka_on=0; _VA_ROWS=$_vz_seed; _va_print )" ] || _vz_die "VA-2: _va_print printed a seeded row with the flag at 0"
  [ -z "$( _va_lib=0; _ka_on=1; _VA_ROWS=$_vz_seed; _va_print )" ] || _vz_die "VA-2: _va_print printed a seeded row with the library absent and _ka_on at 1"
  [ "$(_vz_chk 1 0)" = 'noted:' ] || _vz_die "VA-2: check() noted or printed a failed row with the flag at 0" "got: $(_vz_chk 1 0)"
  [ "$(_vz_chk 0 1)" = 'noted:' ] || _vz_die "VA-2: check() noted or printed a failed row with the library absent and _ka_on at 1" "got: $(_vz_chk 0 1)"
  _vz_got=$(_vz_chk 1 1 | sed -n 1p)
  [ "$_vz_got" = 'FAIL: verify row vachk (FAIL): stub cause' ] || _vz_die "VA-2 anchor: check() on a failing stub row with the flag at 1 did not print its row (the cell above would be vacuous)" "got: $_vz_got"

  # VA-6: 11 failed rows print 8 row lines then `FAIL: +3 more ...`. Mutants: no cap; a cap of 10.
  _vz_cap=$( _va_lib=1; _ka_on=1; _VA_ROWS=""; _vz_i=1
             while [ "$_vz_i" -le 11 ]; do _va_note "row$_vz_i" FAIL "cause $_vz_i"; _vz_i=$((_vz_i+1)); done
             _va_print )
  [ "$(printf '%s\n' "$_vz_cap" | grep -c '')" = 9 ] || _vz_die "VA-6: 11 failed rows did not print exactly 9 lines (8 rows and the overflow line)" "got:" "$_vz_cap"
  [ "$(printf '%s\n' "$_vz_cap" | sed -n 8p)" = 'FAIL: verify row row8 (FAIL): cause 8' ] || _vz_die "VA-6: the eighth line is not the eighth row" "got:" "$_vz_cap"
  [ "$(printf '%s\n' "$_vz_cap" | sed -n 9p)" = 'FAIL: +3 more failed verify rows (see the log above)' ] || _vz_die "VA-6: the ninth line is not the +3 overflow line" "got:" "$_vz_cap"

  # VA-7: every summary line this file can print matches the problem matcher's own regexp, read from scripts/fail-annotate.json. Mutant: the summary indented by two spaces.
  _vz_rx=$(sed -n 's/^ *"regexp": "\(.*\)",*$/\1/p' "$_vz_json_f" | head -n 1)
  [ -n "$_vz_rx" ] || _vz_die "VA-7: no regexp could be read from scripts/fail-annotate.json"
  printf '%s\n%s\n%s\n' "$_vz_want" "$_vz_cap" "$_vz_got" > "$_vz_d/lines"
  _vz_n=$(grep -c '' "$_vz_d/lines"); _vz_m=$(grep -Ec -e "$_vz_rx" "$_vz_d/lines") || _vz_m=0
  [ "$_vz_n" = "$_vz_m" ] && [ "$_vz_n" -gt 0 ] || _vz_die "VA-7: $_vz_m of $_vz_n summary lines match the matcher's regexp ($_vz_rx)"

  # VA-4 / VA-10 / the wrapper half of VA-8: _vs_write_record over a fixture child that prints rows (the real line() and emit_diag()) and exits non-zero. Flag 1
  # then 0: the same rc (1) both ways, stdout identical apart from the summary lines, the record file identical and free of them, no capture left behind, and the
  # summary printed BEFORE the capture is removed. A green child (rc 0) prints no summary (VA-8). Mutants: VA-4 the summary written into the capture, _va_print's rc
  # returned; VA-10 _va_scan moved after `rm -f "$_wr_cap"` (the summary goes missing); VA-8 the rc gate dropped.
  mkdir -p "$_vz_d/w/conformance" "$_vz_d/r1" "$_vz_d/r0" "$_vz_d/r2"
  {
    line "[control]" alpha FAIL; emit_diag alpha "FAIL: wrapper cause alpha"
    line "[doc]" gamma FAIL; emit_diag gamma "gamma cause"
  } > "$_vz_d/w/cap.txt"
  printf '%s\n' '#!/bin/sh' 'cat "$(dirname "$0")/../cap.txt"' 'exit "${VA_RC:-1}"' > "$_vz_d/w/conformance/child.sh"
  _vz_wr() {  # <lib> <ka_on> <child-rc> <record> : _vs_write_record over the fixture child (a subshell: it exits); stdout is its stdout, the status its status
    ( _va_lib=$1; _ka_on=$2; _VA_ROWS=""; VA_RC=$3; export VA_RC; GIT_CEILING_DIRECTORIES=$_vz_d; export GIT_CEILING_DIRECTORIES
      _SELF="$_vz_d/w/conformance/child.sh"; _KS_ORIG_PWD=$_vz_d
      _vs_write_record "$4" --require )
  }
  if _vz_o1=$(_vz_wr 1 1 1 "$_vz_d/r1/rec"); then _vz_rc1=0; else _vz_rc1=$?; fi
  if _vz_o0=$(_vz_wr 1 0 1 "$_vz_d/r0/rec"); then _vz_rc0=0; else _vz_rc0=$?; fi
  [ "$_vz_rc1" = 1 ] && [ "$_vz_rc0" = 1 ] || _vz_die "VA-4: the recorded run's status was not the child's (1) with the flag on ($_vz_rc1) and off ($_vz_rc0)"
  _vz_want=$(printf '%s\n' 'FAIL: verify row alpha (FAIL): wrapper cause alpha' 'FAIL: verify row gamma (FAIL): gamma cause')
  _vz_got=$(printf '%s\n' "$_vz_o1" | grep '^FAIL: verify row ') || _vz_got=""
  [ "$_vz_got" = "$_vz_want" ] || _vz_die "VA-10: the wrapper did not print the two-row summary from the capture before removing it" "want:" "$_vz_want" "got:" "$_vz_got"
  _vz_strip=$(printf '%s\n' "$_vz_o1" | grep -v '^FAIL: verify row ') || _vz_strip=""
  [ "$_vz_strip" = "$_vz_o0" ] || _vz_die "VA-4: with the flag on, stdout is not the flag-off stdout plus the summary lines"
  cmp -s "$_vz_d/r1/rec" "$_vz_d/r0/rec" || _vz_die "VA-4: the record differs between the flag on and off"
  if grep -q 'verify row' "$_vz_d/r1/rec"; then _vz_die "VA-4: the summary was written into the record"; fi
  [ -z "$(find "$_vz_d/r1" "$_vz_d/r0" -name '.verify-rec.*')" ] || _vz_die "VA-10: a .verify-rec.* capture or staging file was left behind"
  _vz_o2=$(_vz_wr 1 1 0 "$_vz_d/r2/rec") || _vz_die "VA-8: a green recorded run exited non-zero"
  if printf '%s\n' "$_vz_o2" | grep -q '^FAIL: verify row '; then _vz_die "VA-8: a GREEN recorded run (child rc 0, advisory doc FAIL rows) printed a summary"; fi

  # VA-5: nested runs are silent. An outer fixture entry point (opt-in set) inits the real library and runs a child that sources it, inits and calls the shipped
  # _va_note / _va_print: the child prints nothing, while the same child run directly under the opt-in prints its row (the anchor). Mutant: the library's `unset`
  # replaced by `export` (E3 FA-N1's mutant), which hands the opt-in to the child.
  mkdir -p "$_vz_d/n/conformance" "$_vz_d/n/scripts"
  cp "$_vz_lib_f" "$_vz_d/n/scripts/fail-annotate.sh"; cp "$_vz_json_f" "$_vz_d/n/scripts/fail-annotate.json"
  # shellcheck disable=SC2016  # the fixture scripts are literal text
  {
    printf '%s\n' '#!/bin/sh' 'set -eu' 'kit_annot_init() { return 0; }' '_FA_LIB="$(dirname "$0")/../scripts/fail-annotate.sh"' \
      'if [ -f "$_FA_LIB" ]; then . "$_FA_LIB"; fi' 'kit_annot_init' '_va_lib=0; _VA_ROWS=""; if [ -f "$_FA_LIB" ] && [ -r "$_FA_LIB" ]; then _va_lib=1; fi'
    sed -n '/^_va_note() {$/,/^}$/p' "$_SELF"
    sed -n '/^_va_print() {$/,/^}$/p' "$_SELF"
    printf '%s\n' '_va_note childrow FAIL "child cause"' '_va_print'
  } > "$_vz_d/n/conformance/child.sh"
  # shellcheck disable=SC2016  # the fixture scripts are literal text
  printf '%s\n' '#!/bin/sh' 'set -eu' 'kit_annot_init() { return 0; }' '_FA_LIB="$(dirname "$0")/../scripts/fail-annotate.sh"' \
    'if [ -f "$_FA_LIB" ]; then . "$_FA_LIB"; fi' 'kit_annot_init' 'sh "$(dirname "$0")/child.sh"' > "$_vz_d/n/conformance/outer.sh"
  _vz_nested=$(env -u CI -u GITHUB_ACTIONS -u SW_ANNOTATE GITHUB_ACTIONS=true SW_ANNOTATE=1 sh "$_vz_d/n/conformance/outer.sh" 2>&1) || _vz_die "VA-5: the nested fixture failed" "$_vz_nested"
  _vz_direct=$(env -u CI -u GITHUB_ACTIONS -u SW_ANNOTATE GITHUB_ACTIONS=true SW_ANNOTATE=1 sh "$_vz_d/n/conformance/child.sh" 2>&1) || _vz_die "VA-5: the child fixture failed when run directly" "$_vz_direct"
  printf '%s\n' "$_vz_direct" | grep -qx 'FAIL: verify row childrow (FAIL): child cause' || _vz_die "VA-5 anchor: the child run directly under the opt-in did not print its row (the nested cell would be vacuous)" "$_vz_direct"
  if printf '%s\n' "$_vz_nested" | grep -q '^FAIL: verify row '; then _vz_die "VA-5: a child of an opted-in entry point printed a summary (the opt-in leaked past the outer init)" "$_vz_nested"; fi

  # VA-11: a capture in --merge's own row shape. `--merge` rebuilds its rows with `cat` (no check() call), from the shard records' lines: so a merge rendering is the
  # shard record's own line() and emit_diag text. The cell builds a shard record, runs the SHIPPED _mg_parse over it and takes the rebuilt body lines (what `--merge`
  # prints for those rows): the rows are FOUND, so a `--merge --output-file` step's wrapper summarises its failed rows; a PLAIN --merge notes only the battery row
  # that check() grades itself. Mutant: the scan pattern changed to a shape merge does not print.
  mkdir -p "$_vz_d/m"
  {
    printf '%s\n' 'verify-output-file: v1 head=h self=s dirty=d require=1 changed=0 shard=1/2 tree=t' 'Conformance verification (honest aggregate)' '-------------------------------------------'
    line "[control]" alpha FAIL; emit_diag alpha "FAIL: merge cause alpha"
    line "[doc]" gamma FAIL; emit_diag gamma "merge cause gamma"
    printf '%s\n' 'Shard-rows: 1/2 1:alpha 3:gamma' 'Shard-counts: controls=1 docs=1 unverified=0 nas=0 failed=2 misconfigured=0 ctrl_fail=1' '' 'Summary: stub' 'RESULT: FAIL (a control check failed)' 'verify-output-end: v1 rc=1 lines=99'
  } > "$_vz_d/m.rec"
  _vz_mp=$(_mg_parse "$_vz_d/m.rec" 1 "$_vz_d/m" m.rec) || _vz_die "VA-11: the shipped _mg_parse refused the fixture shard record, so the merge row shape cannot be taken from it" "$_vz_mp"
  cut -f3- "$_vz_d/m/rows.1" > "$_vz_d/m.merged"
  _vz_want=$(printf '%s\n' 'FAIL: verify row alpha (FAIL): merge cause alpha' 'FAIL: verify row gamma (FAIL): merge cause gamma')
  _vz_got=$(_vz_scan 1 1 "$_vz_d/m.merged")
  [ "$_vz_got" = "$_vz_want" ] || _vz_die "VA-11: the rows of a --merge's rebuilt body were not found by the scan" "want:" "$_vz_want" "got:" "$_vz_got"

  # The end-to-end cells (VA-1 on a real run, VA-2, VA-3, VA-8 plain, VA-9): a stripped copy of this file on a kit-marked fixture root, its rows in verify-kitself.rows.
  _vz_fix() {  # <name> <verify-source> <withlib|nolib> <row-line>... : the fixture root; rows ok / fail / unverified-or-misconfigured scripts beside it
    _vzf=$_vz_d/$1; _vzs=$2; _vzl=$3; shift 3
    mkdir -p "$_vzf/conformance" "$_vzf/docs" "$_vzf/scripts"
    : > "$_vzf/docs/ROADMAP-KIT.md"
    grep -v '^check ' "$_vzs" > "$_vzf/conformance/verify.sh"
    if [ "$_vzl" = withlib ]; then cp "$_vz_lib_f" "$_vzf/scripts/fail-annotate.sh"; cp "$_vz_json_f" "$_vzf/scripts/fail-annotate.json"; fi
    printf '%s\n' "$@" > "$_vzf/conformance/verify-kitself.rows"
    printf '#!/bin/sh\necho "OK: ran"\n' > "$_vzf/conformance/ok.sh"
    printf '#!/bin/sh\necho "FAIL: planted red cause"\nexit 1\n' > "$_vzf/conformance/fail.sh"
    printf '#!/bin/sh\necho "cannot verify: nothing here"\nexit 2\n' > "$_vzf/conformance/unv.sh"
    printf '#!/bin/sh\necho "usage: mc.sh [x]" >&2\nexit 2\n' > "$_vzf/conformance/mc.sh"
  }
  _vz_go() {  # <fixture> [VAR=value ...] : the fixture's copy under a scrubbed environment; sets _vz_o and _vz_rc
    _vzg=$1; shift
    _vz_o=$( cd "$_vz_d/$_vzg" && env -u CI -u GITHUB_ACTIONS -u SW_ANNOTATE -u _ka_on VERIFY_SKIP_PREFLIGHT=1 "$@" sh "$_vz_d/$_vzg/conformance/verify.sh" 2>&1 ) && _vz_rc=0 || _vz_rc=$?
  }
  _vz_red='check control vaok --kitself sh conformance/ok.sh'
  _vz_fix f1 "$_SELF" withlib "$_vz_red" 'check control vared --kitself sh conformance/fail.sh' 'check control vamc --kitself sh conformance/mc.sh' 'check control vaunv --kitself sh conformance/unv.sh'
  # The plain path, red (CI=1, so an UNVERIFIED row blocks): with the opt-in the three failing arms (FAIL, MISCONFIGURED, UNVERIFIED under --require) print one line each,
  # in run order, AFTER the RESULT line, and the exit status is result_sentence's own (1). Without the opt-in, and with only half of it (GITHUB_ACTIONS or SW_ANNOTATE alone),
  # nothing is printed, and the opted-in stdout is the opted-out stdout plus the matcher lines and the summary.
  _vz_go f1 CI=1 GITHUB_ACTIONS=true SW_ANNOTATE=1; _vz_on=$_vz_o; _vz_onrc=$_vz_rc
  _vz_go f1 CI=1; _vz_off=$_vz_o; _vz_offrc=$_vz_rc
  _vz_go f1 CI=1 GITHUB_ACTIONS=true; _vz_half1=$_vz_o
  _vz_go f1 CI=1 SW_ANNOTATE=1; _vz_half2=$_vz_o
  [ "$_vz_onrc" = 1 ] && [ "$_vz_offrc" = 1 ] || _vz_die "VA-1: the red fixture run exited $_vz_onrc opted in and $_vz_offrc opted out, not 1 both ways" "$_vz_on"
  printf '%s\n' "$_vz_off" | grep -q '^RESULT: FAIL' || _vz_die "VA-1: the red fixture run did not end in a RESULT: FAIL line (the fixture is vacuous)" "$_vz_off"
  _vz_want=$(printf '%s\n' 'FAIL: verify row vared (FAIL): planted red cause' 'FAIL: verify row vamc (MISCONFIGURED): usage: mc.sh [x]' 'FAIL: verify row vaunv (UNVERIFIED): cannot verify: nothing here')
  _vz_got=$(printf '%s\n' "$_vz_on" | sed -n '/^RESULT:/,$p' | grep '^FAIL: ') || _vz_got=""
  [ "$_vz_got" = "$_vz_want" ] || _vz_die "VA-1: the opted-in red run did not print exactly the three failed rows after its RESULT line" "want:" "$_vz_want" "got:" "$_vz_got" "full output:" "$_vz_on"
  _vz_want3=$_vz_want
  if printf '%s\n' "$_vz_off" | grep -q '^FAIL: verify row '; then _vz_die "VA-2: a red run printed a summary WITHOUT the opt-in"; fi
  # VA-12: opted in, a red run, with _VA_ROWS exported in the environment holding a planted row whose reason ends in a CR then `::x::`: the summary is exactly the
  # three real rows (the top of this file resets the queue). Mutant: the `_VA_ROWS=""` reset removed.
  _vz_go f1 CI=1 GITHUB_ACTIONS=true SW_ANNOTATE=1 "_VA_ROWS=$(printf 'plant\tFAIL\tbad cause\r::x::\n')"
  _vz_got=$(printf '%s\n' "$_vz_o" | sed -n '/^RESULT:/,$p' | grep '^FAIL: ') || _vz_got=""
  [ "$_vz_got" = "$_vz_want3" ] || _vz_die "VA-12: an inherited _VA_ROWS reached the summary (or a real row went missing)" "want:" "$_vz_want3" "got:" "$_vz_got"
  if printf '%s\n' "$_vz_half1$_vz_half2" | grep -q '^FAIL: verify row '; then _vz_die "VA-2: a red run printed a summary with only half of the opt-in (GITHUB_ACTIONS or SW_ANNOTATE alone)"; fi
  _vz_strip=$(printf '%s\n' "$_vz_on" | grep -v -e '^::' -e '^FAIL: verify row ') || _vz_strip=""
  [ "$_vz_strip" = "$_vz_off" ] || _vz_die "VA-3: the opted-in stdout is not the opted-out stdout plus the matcher lines and the summary (a counter, verdict, Summary or RESULT line moved)"
  # VA-3: flag 0, the same four stub rows (PASS, FAIL, UNVERIFIED under --require, MISCONFIGURED): byte-identical, rc included, to a copy of this file with E4's
  # _va_note calls deleted (main's form). Mutant: _va_note printing when the flag is 0.
  sed 's/ *_va_note "\$name" [A-Z][A-Z]* "\$out";\{0,1\}//' "$_SELF" > "$_vz_d/main-form.sh"
  if cmp -s "$_SELF" "$_vz_d/main-form.sh"; then _vz_die "VA-3: the main's-form copy is identical to this file — the sed no longer finds the _va_note calls in check(); retarget it"; fi
  _vz_fix f3 "$_vz_d/main-form.sh" withlib "$_vz_red" 'check control vared --kitself sh conformance/fail.sh' 'check control vamc --kitself sh conformance/mc.sh' 'check control vaunv --kitself sh conformance/unv.sh'
  _vz_go f3 CI=1; _vz_main=$_vz_o; _vz_mainrc=$_vz_rc
  [ "$_vz_main" = "$_vz_off" ] && [ "$_vz_mainrc" = "$_vz_offrc" ] || _vz_die "VA-3: with the flag at 0 the run is not byte-identical (stdout and rc) to main's form" "main's form:" "$_vz_main" "this file:" "$_vz_off"
  # VA-9: an inherited _ka_on=1 exported, the library file ABSENT, the opt-in set, a red run: no summary. Mutant: the gate on _ka_on alone.
  _vz_fix f4 "$_SELF" nolib "$_vz_red" 'check control vared --kitself sh conformance/fail.sh'
  _vz_go f4 CI=1 GITHUB_ACTIONS=true SW_ANNOTATE=1 _ka_on=1
  printf '%s\n' "$_vz_o" | grep -q '^RESULT: FAIL' || _vz_die "VA-9: the library-absent red fixture did not end in RESULT: FAIL (the cell is vacuous)" "$_vz_o"
  if printf '%s\n' "$_vz_o" | grep -q '^FAIL: verify row '; then _vz_die "VA-9: an inherited _ka_on=1 with the library absent turned the summary on"; fi
  # VA-13: scripts/fail-annotate.sh is a DIRECTORY (readable, not a regular file), _ka_on=1 inherited, the opt-in set, a red run: no summary. Mutant: `-f` dropped from the _va_lib test.
  _vz_fix f5 "$_SELF" nolib "$_vz_red" 'check control vared --kitself sh conformance/fail.sh'
  mkdir -p "$_vz_d/f5/scripts/fail-annotate.sh"
  _vz_go f5 CI=1 GITHUB_ACTIONS=true SW_ANNOTATE=1 _ka_on=1
  printf '%s\n' "$_vz_o" | grep -q '^RESULT: FAIL' || _vz_die "VA-13: the directory-library red fixture did not end in RESULT: FAIL (the cell is vacuous)" "$_vz_o"
  if printf '%s\n' "$_vz_o" | grep -q '^FAIL: verify row '; then _vz_die "VA-13: a directory at the library path turned the summary on"; fi
  # VA-8, plain path: opted in, a GREEN run (rc 0) that holds an advisory doc FAIL and a non-required UNVERIFIED: no summary. Mutant: the rc gate dropped.
  _vz_fix f2 "$_SELF" withlib "$_vz_red" 'check doc vadoc --kitself sh conformance/fail.sh' 'check control vaunv --kitself sh conformance/unv.sh'
  _vz_go f2 GITHUB_ACTIONS=true SW_ANNOTATE=1
  [ "$_vz_rc" = 0 ] || _vz_die "VA-8: the advisory fixture run exited $_vz_rc, not 0 (the cell is vacuous)" "$_vz_o"
  printf '%s\n' "$_vz_o" | grep -Eq '^  \[doc\] +vadoc +FAIL$' || _vz_die "VA-8: the advisory fixture did not render the doc FAIL row (the cell is vacuous)" "$_vz_o"
  printf '%s\n' "$_vz_o" | grep -Eq '^  \[control\] +vaunv +UNVERIFIED$' || _vz_die "VA-8: the advisory fixture did not render the non-required UNVERIFIED row (the cell is vacuous)" "$_vz_o"
  if printf '%s\n' "$_vz_o" | grep -q '^FAIL: verify row '; then _vz_die "VA-8: a GREEN opted-in run printed a summary for its advisory rows"; fi
  rm -rf "$_vz_d"

  # ── PRE-FLIGHT leg (B3) — a HEAD-less tree must fail FAST and name the TRUE cause ─────────────────
  # Behavioural: a real no-commit repo + this very script; asserts exit status, wording AND the clock.
  # The fixture is a whole git repo, so it is trap-cleaned (review R1): the earlier inline `rmdir` left
  # a .git behind on every run, and on an early `exit 1` it never ran at all.
  #
  # _vs_preflight_fired <text> : 0 when <text> contains the PRE-FLIGHT'S OWN refusal, ANCHORED to the
  # start of a line (SANITIZER-UNSET-RESTORES-EXPORTED, defect 2). The old probes grepped the bare
  # phrase `no commits yet`, which a FAILING CHILD'S SURFACED DIAGNOSTIC can carry — inception-done.sh
  # prints a leg header `--- (b9) tracked mode, unborn HEAD (no commits yet) ---` — so an unrelated
  # child failure was reported as "the pre-flight fired on a tree WITH history", a false attribution
  # that sends the reader to the wrong file. Both probes below go through this one matcher so the
  # negative and the positive can never drift apart.
  _vs_preflight_fired() {
    printf '%s\n' "$1" | grep -q '^verify: this repository has no commits yet'
  }

  # selftest_preflight_anchor: the anchor is load-bearing in BOTH directions — a child's prose that
  # merely MENTIONS the phrase must not match, and the pre-flight's real sentence must.
  selftest_preflight_anchor() {
    _pa_child='--- (b9) tracked mode, unborn HEAD (no commits yet) ---'
    _pa_real='verify: this repository has no commits yet — commit the incepted baseline first (git add -A && git commit -m "chore: incept baseline"), then re-run. Nothing below can be evaluated against an empty history.'
    if _vs_preflight_fired "$_pa_child"; then
      echo "verify --selftest: FAIL (the pre-flight probe matched a CHILD'S prose — '(no commits yet)' in a surfaced diagnostic would again be read as the pre-flight firing)"; exit 1
    fi
    if ! _vs_preflight_fired "$_pa_real"; then
      echo "verify --selftest: FAIL (the pre-flight probe no longer matches the pre-flight's OWN sentence — the leg below would be vacuous)"; exit 1
    fi
  }
  selftest_preflight_anchor

  _b3=$(mktemp -d) || { echo "verify --selftest: FAIL (no tmpdir for the pre-flight leg)"; exit 1; }
  trap 'rm -rf "$_b3"' EXIT
  mkdir -p "$_b3/conformance"; cp "$_SELF" "$_b3/conformance/verify.sh"
  ( cd "$_b3" && git init -q . 2>/dev/null ) || true; _b3st=$(date +%s)
  if _b3out=$(sh "$_b3/conformance/verify.sh" --require 2>&1); then _b3rc=0; else _b3rc=$?; fi
  _b3el=$(( $(date +%s) - _b3st ))
  [ "$_b3rc" = 0 ] && { echo "verify --selftest: FAIL (a repo with NO COMMITS exited 0 — an empty history cannot be evaluated, so that green is green-while-dark)"; exit 1; }
  _vs_preflight_fired "$_b3out" || { echo "verify --selftest: FAIL (a HEAD-less tree did not name the true cause — the adopter is sent to 'recopy the kit tree' when all that is missing is the first commit)"; exit 1; }
  [ "$_b3el" -gt 10 ] && { echo "verify --selftest: FAIL (a HEAD-less tree took ${_b3el}s to fail — the pre-flight must precede the battery)"; exit 1; }
  # Load-bearing the other way: it must NOT fire on a tree that HAS a commit (the aggregate above).
  _vs_preflight_fired "$out" && { echo "verify --selftest: FAIL (the pre-flight fired on a tree WITH history — it would block every real run)"; exit 1; } || true

  echo "verify --selftest: OK (renderer + honesty footer + non-vacuous control-PASS + INCOMPLETE-on-interrupt"
  echo "                       + K3: a FAILING check surfaces its diagnostic, a PASSING one stays one line"
  echo "                       + --kitself N-A/RUNS/mixed + VERIFY-SUMMARY: no 'docs present' over a doc-fail"
  echo "                       + C6: a self-declared skip renders N-A not PASS, an executed proof keeps PASS,"
  echo "                         a mid-line N/A mention and a PARTIAL skip beside a real verdict both stay"
  echo "                         PASS, and the Summary n/a count equals the N-A rows rendered)"
  echo "                       + ZERO-COUNT: a verdict reporting 0 checked items renders N-A, while a real"
  echo "                         verdict merely containing '(0 ' stays PASS; the three shipped skip idioms"
  echo "                         are pinned as canaries and the INDENTED-skip miss is pinned as a ceiling"
  echo "                       + MISCONFIGURED: a child answering with its OWN basename's usage text is a"
  echo "                         registry wiring bug and FAILS without --require, while a genuine"
  echo "                         cannot-verify rc 2 stays UNVERIFIED and blocks only under --require"
  echo "                       + KSOC K1-K4/K6/K7: --kitselftest rows skip (N-A + notice + --summary-file) only on a"
  echo "                         readable non-empty non-control-plane --changed listing; the guard, a renamed-away"
  echo "                         control-plane path, no/empty/unreadable listing and a failing classifier all run full"
  echo "                         (WITHOUT --kit-selftests-on-change; with it only an ABSENT --changed skips, SWAS-720)"
  echo "                       + E-C1..E-C5, R-C4, F9: --kit-selftests-on-change skips on no --changed, runs full on a floor/control-plane"
  echo "                         or given-but-unusable listing, is overridden by --kit-selftests, is refused on a kit tree and with"
  echo "                         --output-file; each has a mutant that goes red"
  echo "                       + R-C1/R-C5: the shipped profiles' listing step writes the floor-hitting refusal listing for a newline path,"
  echo "                         an empty diff and a bad sha; the all-zero first-push before writes none"
  echo "                       + VP: the renderer probe prints ONE 'renderer probe: agent-autonomy <verdict>' line, read from the"
  echo "                         whole-name rendered row (a longer or [doc] row never counts), kept in variables everywhere else"
  echo "                       + VA-1..VA-13, VA-G (SWAS-945 E4): under the opt-in only, a red run ends with column-0 'FAIL: verify row <name> (<VERDICT>): <reason>'"
  echo "                         lines (at most 8 and an overflow line); off, half-on, library-absent, nested, green and merge shapes are pinned; each cell has a mutant"
  echo "                       + SM (SWAS-1008 slice 4): --kit-selftests-by-manifest skips a row only when its @hermetic line, the manifest, .kit-source and every mapped"
  echo "                         file agree, and runs it on every unknown (newline name, no self line, symlink, extra, missing, bad event or listing); the kit tree and"
  echo "                         --output-file refuse it; the sourced-file census and the incept marker cell hold; each cell has a mutant that goes red
                         + SM-HY1 to SM-HY8, SM-HY4b (SWAS-1050 E11, E18): an ordinary listing that names no map, manifest, .kit-source or floor path skips every row by the on-change rule; a map the guard cannot read cleanly, and every other run, goes to the manifest; SM-M1e, SM-M1b (E19): an empty or odd-byte listing runs every row"
  echo "                         + SM RA1-RA4, BODY (SWAS-1050 S2): a '?<path>' line runs its row when the path exists in any form, a '?' glob or '?' on @all runs every row,"
  echo "                         a regular-file docs/ROADMAP-KIT.md meets the kit-tree refusal, and the notice prints the manifest body sha256"
  echo "                       + ROW-SHARDS SB1-SB5 (SWAS-1371): _vs_shard_of, the one function the shard runner and --merge share, deals the VS_HEAVY rows by name first (SB1: every row"
  echo "                         maps into 1..N for N = 1..4, mutant: an off-by-one snake leg; SB2: promotion-verify and prepush-lane never share a shard at N = 3 or 4, mutant on fixed"
  echo "                         ordinals 1 and 13), refuses a stale VS_HEAVY name (SB3), and --merge refuses a heavy row on its ordinal shard (SB4); SB5 drives both callers end to"
  echo "                         end on a kit-marked fixture (--shard and --merge exit 2 naming VS_HEAVY; each caller line has a mutant that goes red)"
  echo "                       + PRE-FLIGHT: NO COMMITS fails in seconds naming the missing first"
  echo "                         commit, and stays silent on a tree that has history — both probes"
  echo "                         ANCHORED to the pre-flight's OWN sentence, so a failing child's prose"
  echo "                         mentioning '(no commits yet)' is never read as the pre-flight firing)"
  echo "verify --selftest: graded: $_vs_src"; exit 0
fi

# ── PRE-FLIGHT: an EMPTY HISTORY is not a conformance failure, it is a missing first commit ─────────
# MEASURED (B3, KIT-EVAL-2): an adopter's first act after `incept` is `verify.sh --require`; on a
# not-yet-committed tree it ran the whole battery (384s) then said `guard-wired FAIL: tracked
# hooks/pre-push missing from HEAD — recopy the kit tree`: both halves wrong (nothing is missing; there
# is no HEAD). Sits immediately before the battery, AFTER the --selftest exit (review R1), so the
# selftest stays runnable from a HEAD-less checkout. VERIFY_SKIP_PREFLIGHT is set ONLY by the
# selftest's own renderer probe, which needs a full aggregate rather than this refusal; the dedicated
# pre-flight leg deliberately does NOT set it, so the lane below is still proven end-to-end.
if [ -z "${VERIFY_SKIP_PREFLIGHT:-}" ] && git rev-parse --git-dir >/dev/null 2>&1 && ! git rev-parse --verify HEAD >/dev/null 2>&1; then
  echo "verify: this repository has no commits yet — commit the incepted baseline first (git add -A && git commit -m \"chore: incept baseline\"), then re-run. Nothing below can be evaluated against an empty history."
  exit 1
fi

# ── --kit-selftests-on-change (SWAS-720, errata E2) is an ADOPTER's CI flag: a kit tree (the same marker test the registry uses below)
# refuses it and runs nothing, so the kit's own artifact-gate run (which passes no flag) keeps running everything.
_ks_kitmark=""
if [ -f docs/ROADMAP-KIT.md ] || [ -f .github/workflows/golden-path.yml ]; then _ks_kitmark=1; fi
if [ "$KS_ON_CHANGE" = 1 ] && [ -n "$_ks_kitmark" ]; then echo "verify: --kit-selftests-on-change is refused on a kit tree (it is an adopter's CI flag; the kit runs every row)" >&2; exit 2; fi   # E2:kit
if [ "$KS_BYMAN" = 1 ] && [ -n "$_ks_kitmark" ]; then echo "verify: --kit-selftests-by-manifest is refused on a kit tree (it is an adopter's CI flag; the kit runs every row)" >&2; exit 2; fi   # SM:kit

# ── TEST SEAMS NEVER PRODUCE A VERDICT (ADOPTER-KIT-SELFTESTS-ON-CHANGE, security). The two env seams the
# selftest drives (a replacement registry; a stub classifier) would, in a real CI run, let whoever sets an
# environment variable forge a green (empty registry) or a skip (stub class). So a run that uses either
# says so loudly on stderr and ends UNVERIFIED (exit 2) whatever the rows did — see the footer.
SEAM_ACTIVE=""
for _ks_seam in VERIFY_SELFTEST_REGISTRY VERIFY_CLASSIFIER; do
  eval "_ks_sv=\${$_ks_seam:-}"
  [ -n "$_ks_sv" ] || continue
  echo "verify: TEST SEAM ACTIVE ($_ks_seam) — this run is NOT a verdict" >&2
  SEAM_ACTIVE="$SEAM_ACTIVE${SEAM_ACTIVE:+, }$_ks_seam"
done
readonly SEAM_ACTIVE   # a sourced seam registry cannot clear the taint (an assignment to it aborts the run)

# ── --kitselftest skip decision: classify ONCE, before any row runs, failing toward the FULL battery ───
# Skip mode needs ALL of: a --changed listing that is a readable NON-EMPTY file; a classifier that exits 0;
# and an answer of `ordinary` or `sensitive` (the last stdout line). Anything else — including `control-plane`,
# an empty answer, or a token this file does not know — leaves SKIP_KS=0 and every row runs.
# THE LITERAL FORCED-FULL FLOOR (security S1 / reviewer R2, R5, R7). The classifier below runs the PR's OWN checked-out
# guard-core (promotion-readiness.sh sources .claude/hooks/guard-core.sh), so a PR that breaks `_cpp_match` would
# declassify ITSELF and earn its own skip. This floor therefore must NEVER depend on the classifier, the guard, or any
# other file a PR can edit: it is a literal path test over the listing, run BEFORE the classifier is even invoked. Each
# path is case-folded (a case-insensitive checkout resolves `.GITHUB/` to `.github/`) and stripped of a leading `./`, and
# ANY of these forces the full battery: `.claude/` (anywhere), `conformance/`, `scripts/`, `hooks/`, `adapters/`,
# `profiles/`, `.github/`, `.kit/` (agent-autonomy's on-disk leg enumerates `git ls-files '.kit/*.conf'`), a basename of
# `.gitattributes` / `.shellcheckrc` / `shellcheckrc` (shellcheck honours a repo rc), `docs/roadmap-kit.md` (a kit-marker
# latch), or ANY byte outside printable ASCII (S7: a CR, a tab, or a non-ASCII byte — a CR would defeat every match above, and
# a Unicode fold such as the Kelvin sign in `.Kit` or the long-s in `ſcripts` can alias a control-plane directory on a
# case-insensitive runner).
# FAIL-CLOSED (S6): _ks_floor_hit returns 3 ONLY when it positively examined the whole listing and found no floor path. EVERY
# other status — a hit (0), a failed mktemp/tr/awk, a missing tool, a signal — is a FULL run. The stages write temp files and
# are checked one by one, because a pipeline's status under `set -e` without pipefail is only its LAST stage.
_ks_floor_hit() {  # <listing> -> 3 = examined, no floor path (skip allowed); anything else = FULL battery
  _kf_t=$(mktemp) || return 0
  if _kf_odd=$(LC_ALL=C tr -d ' -~\n' < "$1"); then :; else rm -f "$_kf_t"; return 0; fi
  [ -z "$_kf_odd" ] || { rm -f "$_kf_t"; return 0; }
  if LC_ALL=C tr 'A-Z' 'a-z' < "$1" > "$_kf_t"; then :; else rm -f "$_kf_t"; return 0; fi
  if LC_ALL=C awk '
    { p = $0; sub(/^\.\//, "", p); n = p; sub(/.*\//, "", n) }
    p ~ /^\.claude\// || p ~ /\/\.claude\// { f = 1 }
    p ~ /^(conformance|scripts|hooks|adapters|profiles|\.github|\.kit)\// { f = 1 }
    n == ".gitattributes" || n == ".shellcheckrc" || n == "shellcheckrc" || p == "docs/roadmap-kit.md" { f = 1 }
    END { exit(f ? 0 : 3) }' "$_kf_t"; then _kf_rc=0; else _kf_rc=$?; fi
  rm -f "$_kf_t"
  return "$_kf_rc"
}
# ── SWAS-1008 slice 4: --kit-selftests-by-manifest (design 3.3 and 5; errata E5 E6 E7 E19 E27 E35 E37 E43) ───────────────────────────────────
# In an adopter's CI a `--kitselftest` row is shown N-A by the manifest branch ONLY when ALL of these hold, decided ONCE here, before any row runs: the row has map lines
# and exactly one `@hermetic` line (SWAS-1152: or exactly one `@scheduled` line, which only DEFERS the row: it shows N-A but is never counted proven, and only on an accepted pull_request or push with a listing; on any other run it runs) in conformance/selftest-inputs.tsv (E5: a row skips only through an `@hermetic` line (from SWAS-1050 S4b fifteen rows have one, listed in the map) and defers only through an `@scheduled` line on a row the census's closed list names; a row with no map lines is on the census ledger and the manifest branch never skips or defers it; the hybrid's on-change branch, below, is the one other skip, and it skips every --kitselftest row, ledger rows included); the release manifest
# conformance/kit-release.sha256 is a readable regular file whose header parses and agrees with .kit-source (a half-applied kit update fails this); the
# event and listing rules below accept the tree's manifest; and every TRACKED file the row's globs resolve to is a regular file, never a symlink (E19),
# listed in the manifest with an equal sha256, every manifest path those globs match is present, and no `?` path of the row is present (any type, tracked or not). EVERYTHING ELSE RUNS THE ROW: an unknown costs
# CI time, never coverage (D-240903-3 item 3). `@all` paths (this file, the map, scripts/fail-annotate.sh and the shared libraries: E7, E37) are
# digest-checked the same way, and a difference runs EVERY row. THE HYBRID (E11 (a)): a pull_request or push with a readable non-empty listing that names no map path, no .kit-source, no manifest and
# no floor path, and that the classifier calls ordinary or sensitive, skips every --kitselftest row by on-change's own rule (_sm_hybrid; its own notice); every other run is decided by the manifest, and there the
# listing only feeds the manifest-change rule.
# THE EVENT TABLE (E6, E27, E35): a pull_request or push WITH a usable listing applies the manifest-change rule (the manifest named without .kit-source
# runs every row; both named accepts it; neither accepts it); a pull_request with no listing, the refused-diff sentinel, a push with no listing and no
# --first-push, a schedule with a listing, an unusable listing, a missing or unknown --event: every row runs. Accepted with no listing: a schedule, and a
# push with --first-push. HONEST CEILING (E23, E36, E42): the job runs the PR's own verify.sh, map, manifest and workflow, so no check in it binds a hostile
# PR; the binding controls are server-side. Threat model: docs/architecture/2026-11-25-adopter-ci-manifest-1008-threat-model.md.
# SOURCED FILES (E37, E43): this decision sources nothing and runs no helper beyond git, awk, tr, tail, grep, wc, mktemp, rm and the hasher (the notice also runs cut); the census in `verify.sh --selftest`
# holds every file this script sources to an `@all` map line.
_sm_msg() {  # <text> : the text with every byte outside a safe set replaced (a hostile path name cannot forge a log line or a workflow command)
  printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._/+() ,:=-' '?'
}
_sm_rule() {  # the event and listing rules (E6, E27, E35): sets SM_REASON when every row must run, SM_ACCEPT when both records changed
  case "$KS_EVENT" in
    pull_request|push|schedule) ;;
    *) SM_REASON="the event is not pull_request, push or schedule (--event was '$(_sm_msg "$KS_EVENT")')"; return 0 ;;
  esac
  if [ "$KS_GIVEN" = 0 ]; then
    case "$KS_EVENT" in
      schedule) return 0 ;;
      push) if [ "$KS_FIRSTPUSH" = 1 ]; then return 0; fi; SM_REASON="a push with no changed-path listing and no --first-push"; return 0 ;;   # SM:push
      *) SM_REASON="a pull request with no changed-path listing (a non-default base, or the listing step did not run)"; return 0 ;;   # SM:nolist
    esac
  fi
  if [ "$KS_EVENT" = schedule ]; then SM_REASON="a scheduled run carries a changed-path listing, which is not expected"; return 0; fi
  if [ -z "$KS_CHANGED" ] || [ ! -f "$KS_CHANGED" ] || [ ! -r "$KS_CHANGED" ] || [ ! -s "$KS_CHANGED" ]; then SM_REASON="the changed-path listing is missing, empty or unreadable"; return 0; fi   # SM:empty
  if _sr_odd=$(LC_ALL=C tr -d ' -~\n' < "$KS_CHANGED"); then :; else _sr_odd=x; fi
  if [ -n "$_sr_odd" ]; then SM_REASON="the changed-path listing holds a byte outside printable ASCII"; return 0; fi   # SM:odd
  if _sr_fl=$(LC_ALL=C awk '
    BEGIN { f = 0; m = 0; s = 0 }
    { p = $0; sub(/^\.\//, "", p); q = tolower(p); if (q == ".github/kit-listing-refused") f = 1; if (q == "conformance/kit-release.sha256") m = 1; if (p == ".kit-source") s = 1 }   # SM:lst
    END { print f " " m " " s }' "$KS_CHANGED"); then :; else SM_REASON="the changed-path listing could not be read"; return 0; fi
  _sr_f=${_sr_fl%% *}; _sr_rest=${_sr_fl#* }; _sr_m=${_sr_rest%% *}; _sr_s=${_sr_rest#* }
  if [ "$_sr_f" = 1 ]; then SM_REASON="the changed-path listing is the refused-diff sentinel"; return 0; fi   # SM:refused
  if [ "$_sr_m" = 1 ] && [ "$_sr_s" = 0 ]; then SM_REASON="manifest changed without a kit update (.kit-source unchanged)"; return 0; fi   # SM:mrule
  if [ "$_sr_m" = 1 ]; then SM_ACCEPT="the manifest and .kit-source both changed in this change (a kit update or an adoption); compare the version and the manifest sha256 below with the release"; fi
  return 0
}
# one awk program, two modes. need: the tracked paths to hash (every eligible row's resolved inputs, and the @all paths). decide: one line each:
# `ALL<TAB>paths` (the @all paths that differ), `SKIP<TAB>row`, `DEFER<TAB>row` (an `@scheduled` row, N-A but never proven), `RUN<TAB>row`, `INELIGIBLE<TAB>row`, `PRES<TAB>row (paths)` (a `?<path>` required-absent line whose path exists
# on disk as any type, or is a manifest line: the row runs), `EDIT<TAB>paths` (every file that differs, once). A third mode, qpaths, lists the `?` paths of eligible rows. `*` is
# any run of characters, `/` included; the map grammar check below admits only letters, digits and `. _ / * + -` in a path, so the conversion is exact.
_sm_awk='
  function rx(g,  i, c, o) {
    o = "^"
    for (i = 1; i <= length(g); i++) {
      c = substr(g, i, 1)
      if (c == "*") o = o ".*"
      else if (c == ".") o = o "\\."
      else if (c == "+") o = o "\\+"
      else o = o c
    }
    return o "$"
  }
  function hit(r, t,  k) {
    for (k = 1; k <= ng[r]; k++) if (t ~ g[r, k]) return 1
    return 0
  }
  function note(p) { if (!(p in ed)) { ed[p] = 1; edl = edl (edl == "" ? "" : ", ") p } }
  BEGIN { FS = "\t" }
  FILENAME == f_map {
    if ($0 ~ /^#/ || $0 == "") next
    if ($1 == "@all") { na++; allp[na] = $2; next }
    if ($2 == "@hermetic") { herm[$1]++; next }
    if ($2 == "@scheduled") { sched[$1]++; next }
    if (!($1 in seen)) { seen[$1] = 1; nrows++; rows[nrows] = $1 }
    if (substr($2, 1, 1) == "?") { nq[$1]++; q[$1, nq[$1]] = substr($2, 2); next }   # a required-absent path (exact: the grammar check admits no glob)
    if (substr($2, 1, 1) == "!") { ex[$1, substr($2, 2)] = 1; next }   # SM:ex
    ng[$1]++; g[$1, ng[$1]] = rx($2); next
  }
  FILENAME == f_man { nm++; mp[nm] = $1; man[$1] = $2; next }
  FILENAME == f_trk { nt++; tl[nt] = $0; trk[$0] = 1; next }
  FILENAME == f_st { if ($2 == "OK") st[$1] = $3; next }
  FILENAME == f_pr { pr[$1] = 1; next }
  END {
    for (i = 1; i <= nrows; i++) { r = rows[i]; if (ng[r] > 0 && ((herm[r] == 1 && sched[r] == 0) || (sched[r] == 1 && herm[r] == 0 && schedok == 1))) elig[r] = 1 }   # SM:herm
    if (mode == "qpaths") {
      for (i = 1; i <= nrows; i++) { r = rows[i]; if (r in elig) for (k = 1; k <= nq[r]; k++) print q[r, k] }
      exit 0
    }
    if (mode == "need") {
      for (i = 1; i <= na; i++) if (!(allp[i] in done)) { done[allp[i]] = 1; print allp[i] }
      for (i = 1; i <= nrows; i++) {
        r = rows[i]
        if (!(r in elig)) continue
        for (j = 1; j <= nt; j++) { t = tl[j]; if (hit(r, t) && !((r, t) in ex) && !(t in done)) { done[t] = 1; print t } }
      }
      exit 0
    }
    bad = ""
    for (i = 1; i <= na; i++) { p = allp[i]; if (!(p in trk) || !(p in man) || !(p in st) || st[p] != man[p]) { bad = bad (bad == "" ? "" : ", ") p; note(p) } }   # SM:all
    print "ALL\t" bad
    for (i = 1; i <= nrows; i++) {
      r = rows[i]
      if (!(r in elig)) { print "INELIGIBLE\t" r; continue }
      b = 0; seenany = 0; pq = ""
      for (j = 1; j <= nt; j++) {
        t = tl[j]
        if (!hit(r, t) || ((r, t) in ex)) continue
        seenany = 1
        if (!(t in man) || !(t in st) || st[t] != man[t]) { b = 1; note(t) }   # SM:cmp
      }
      for (j = 1; j <= nm; j++) {
        p = mp[j]
        if (!hit(r, p) || ((r, p) in ex)) continue
        seenany = 1
        if (!(p in trk)) { b = 1; note(p) }
      }
      if (!seenany) b = 1
      for (k = 1; k <= nq[r]; k++) { p = q[r, k]; if ((p in pr) || (p in man)) pq = pq (pq == "" ? "" : ", ") p }   # SM:rqd
      if (pq != "") { b = 1; print "PRES\t" r " (" pq ")" }
      tag = (sched[r] > 0) ? "DEFER" : "SKIP"
      if (b == 0) print tag "\t" r; else print "RUN\t" r
    }
    print "EDIT\t" edl
  }'
_sm_core() {  # <scratch dir> : sets SM_REASON when a global unknown makes every row run; else SM_SKIP, SM_RUNROWS, SM_EDITED
  _sc_d=$1
  _sc_h=""
  if command -v shasum >/dev/null 2>&1; then _sc_h=shasum; elif command -v sha256sum >/dev/null 2>&1; then _sc_h=sha256sum; fi
  if [ -z "$_sc_h" ]; then SM_REASON="no shasum or sha256sum on this machine"; return 0; fi
  for _sc_f in conformance/kit-release.sha256 conformance/selftest-inputs.tsv .kit-source; do
    if [ ! -f "$_sc_f" ] || [ -L "$_sc_f" ] || [ ! -r "$_sc_f" ]; then SM_REASON="$_sc_f is missing, or is not a regular readable file"; return 0; fi
  done
  _sc_src=$(LC_ALL=C awk '
    NR == 1 && $0 ~ /^commit [0-9a-f]+$/ && length($2) == 40 { c = $2; next }
    NR == 2 && $0 ~ /^version [0-9A-Za-z][0-9A-Za-z._+-]*$/ { v = $2; next }
    { bad = 1 }
    END { if (!bad && NR == 2 && c != "" && v != "") print v " " c }' .kit-source) || _sc_src=""
  if [ -z "$_sc_src" ]; then SM_REASON=".kit-source is not the two lines 'commit <40-hex>' and 'version <version>'"; return 0; fi
  _sc_hd=$(LC_ALL=C awk -v out="$_sc_d/man.tsv" '
    BEGIN { printf "" > out }
    NR == 1 {
      n = split($0, h, " ")
      if ($0 ~ /\t/ || n != 4 || h[1] != "#" || h[2] != "kit-release" || h[3] !~ /^v[0-9A-Za-z][0-9A-Za-z._+-]*$/ || length(h[4]) != 40 || h[4] !~ /^[0-9a-f]+$/) bad = 1
      v = substr(h[3], 2); c = h[4]; next
    }
    {
      p = substr($0, 67)
      if (length($0) < 67 || substr($0, 1, 64) !~ /^[0-9a-f]+$/ || substr($0, 65, 2) != "  " || p !~ /^[A-Za-z0-9._\/+-]+$/ || (p in seen)) { bad = 1; next }
      seen[p] = 1; nb++; print p "\t" substr($0, 1, 64) > out
    }
    END { close(out); if (bad || nb == 0) print "BAD"; else print v " " c }' conformance/kit-release.sha256) || _sc_hd="BAD"
  if [ "$_sc_hd" = BAD ] || [ -z "$_sc_hd" ]; then SM_REASON="the manifest conformance/kit-release.sha256 is empty or malformed (a header '# kit-release v<version> <40-hex commit>' and '<64-hex>  <path>' lines)"; return 0; fi
  [ "$_sc_hd" = "$_sc_src" ] || { SM_REASON="the manifest header disagrees with .kit-source (a half-applied kit update?)"; return 0; }   # SM:hdr
  SM_VER=${_sc_hd% *}
  if [ "$_sc_h" = shasum ]; then _sc_o=$(shasum -a 256 -- conformance/kit-release.sha256 2>/dev/null) || _sc_o=""; else _sc_o=$(sha256sum -- conformance/kit-release.sha256 2>/dev/null) || _sc_o=""; fi
  SM_SHA=${_sc_o%% *}
  case "$SM_SHA" in *[!0-9a-f]*|'') SM_REASON="the manifest could not be hashed"; return 0 ;; esac
  # the body sha256 (the manifest from line 2 on, the same bytes in a mirror's re-export that rewrites line 1: design 1, Δ3), by the same hasher
  if tail -n +2 conformance/kit-release.sha256 > "$_sc_d/body" 2>/dev/null; then :; else SM_REASON="the manifest body could not be hashed"; return 0; fi   # a file, not a pipe: a failed tail must not leave a well-formed hash of a partial body
  if [ "$_sc_h" = shasum ]; then _sc_o=$(shasum -a 256 -- "$_sc_d/body" 2>/dev/null) || _sc_o=""; else _sc_o=$(sha256sum -- "$_sc_d/body" 2>/dev/null) || _sc_o=""; fi
  SM_BODY=${_sc_o%% *}   # SM:body
  case "$SM_BODY" in *[!0-9a-f]*|'') SM_REASON="the manifest body could not be hashed"; return 0 ;; esac
  _sm_rule
  [ -z "$SM_REASON" ] || return 0
  _sc_t=$(printf '\t')
  _sc_bad=$(LC_ALL=C awk -F'\t' '
    /^#/ || $0 == "" { next }
    NF == 2 && $1 ~ "^(@all|[A-Za-z0-9_.()-]+)$" && $2 ~ "^!?[A-Za-z0-9._/*+-]+$" && !($1 == "@all" && $2 ~ "[!*]") { next }
    NF == 3 && ($2 == "@hermetic" || $2 == "@scheduled") && $1 ~ "^[A-Za-z0-9_.()-]+$" && $3 ~ "^[A-Za-z0-9._/-]+$" { next }   # SM:schedg
    NF == 2 && $1 ~ "^[A-Za-z0-9_.()-]+$" && $2 ~ "^[?][A-Za-z0-9._/+-]+$" { next }   # SM:rqg
    { print NR; exit }' conformance/selftest-inputs.tsv) || _sc_bad=1
  if [ -n "$_sc_bad" ]; then SM_REASON="conformance/selftest-inputs.tsv holds a line this mode does not read (the first is line $_sc_bad)"; return 0; fi
  # SWAS-1152: a row with two marker lines (both kinds, or two of either) is refused, so every row runs
  _sc_two=$(LC_ALL=C awk -F'\t' '$2 == "@hermetic" || $2 == "@scheduled" { m[$1]++ } END { for (r in m) if (m[r] > 1) { print r; exit } }' conformance/selftest-inputs.tsv) || _sc_two="?"   # SM:two
  if [ -n "$_sc_two" ]; then SM_REASON="the map gives row $(_sm_msg "$_sc_two") more than one marker line"; return 0; fi
  # SWAS-1152: a scheduled row is eligible only on a pull request or push whose listing was given, with no --first-push (_sm_rule set no SM_REASON above); every other run is 0
  _sc_sok=0
  case "$KS_EVENT" in pull_request|push) if [ "$KS_GIVEN" = 1 ] && [ "$KS_FIRSTPUSH" = 0 ]; then _sc_sok=1; fi ;; esac   # SM:schedok
  if git ls-files -z > "$_sc_d/trk.z" 2>/dev/null && LC_ALL=C tr '\0' '\n' < "$_sc_d/trk.z" > "$_sc_d/trk.txt"; then :; else SM_REASON="git ls-files failed (this is not a git work tree)"; return 0; fi
  # a tracked name holding a newline is two lines in the list below, so an extra input under a glob could go unseen: the count of NUL-ended names must equal the count of lines (as adopter-export.sh counts)
  _sc_nul=$(LC_ALL=C tr -cd '\0' < "$_sc_d/trk.z" | wc -c | tr -d ' ') || _sc_nul=x
  _sc_ln=$(wc -l < "$_sc_d/trk.txt" | tr -d ' ') || _sc_ln=y
  if [ "$_sc_nul" != "$_sc_ln" ]; then SM_REASON="a tracked file name holds a newline, so the list of tracked files cannot be read line by line"; return 0; fi   # SM:nl
  if ! grep -Fqx "@all${_sc_t}conformance/selftest-inputs.tsv" conformance/selftest-inputs.tsv || ! grep -Fqx "@all${_sc_t}conformance/verify.sh" conformance/selftest-inputs.tsv; then SM_REASON="the map has no '@all' line for itself or for conformance/verify.sh, so an edit to them would go unseen"; return 0; fi   # SM:self
  if LC_ALL=C awk -v mode=need -v schedok="$_sc_sok" -v f_map=conformance/selftest-inputs.tsv -v f_man="$_sc_d/man.tsv" -v f_trk="$_sc_d/trk.txt" "$_sm_awk" conformance/selftest-inputs.tsv "$_sc_d/man.tsv" "$_sc_d/trk.txt" > "$_sc_d/need.txt"; then :; else SM_REASON="the map could not be resolved"; return 0; fi
  # a required-absent (`?`) path of an eligible row that exists on disk as ANY type, tracked or not, makes that row run (it only adds ways to run)
  if LC_ALL=C awk -v mode=qpaths -v schedok="$_sc_sok" -v f_map=conformance/selftest-inputs.tsv "$_sm_awk" conformance/selftest-inputs.tsv > "$_sc_d/qp.txt"; then :; else SM_REASON="the map could not be resolved"; return 0; fi
  : > "$_sc_d/pr.txt"
  while IFS= read -r _sc_p; do
    [ -n "$_sc_p" ] || continue
    if [ -e "$_sc_p" ] || [ -L "$_sc_p" ]; then printf '%s\n' "$_sc_p" >> "$_sc_d/pr.txt"; fi   # SM:rqt
  done < "$_sc_d/qp.txt"
  : > "$_sc_d/st.tsv"
  while IFS= read -r _sc_p; do
    [ -n "$_sc_p" ] || continue
    case "$_sc_p" in *[!A-Za-z0-9._/+-]*|-*) continue ;; esac   # a name outside the manifest's alphabet can never match a line of it: it stays out of the state file, so it differs
    if [ -L "$_sc_p" ] || [ ! -f "$_sc_p" ]; then continue; fi   # SM:lnk
    if [ "$_sc_h" = shasum ]; then _sc_o=$(shasum -a 256 -- "$_sc_p" 2>/dev/null) || continue; else _sc_o=$(sha256sum -- "$_sc_p" 2>/dev/null) || continue; fi
    _sc_x=${_sc_o%% *}
    case "$_sc_x" in *[!0-9a-f]*|'') continue ;; esac
    [ "${#_sc_x}" -eq 64 ] || continue
    printf '%s\tOK\t%s\n' "$_sc_p" "$_sc_x" >> "$_sc_d/st.tsv"
  done < "$_sc_d/need.txt"
  if LC_ALL=C awk -v mode=decide -v schedok="$_sc_sok" -v f_map=conformance/selftest-inputs.tsv -v f_man="$_sc_d/man.tsv" -v f_trk="$_sc_d/trk.txt" -v f_st="$_sc_d/st.tsv" -v f_pr="$_sc_d/pr.txt" "$_sm_awk" conformance/selftest-inputs.tsv "$_sc_d/man.tsv" "$_sc_d/trk.txt" "$_sc_d/st.tsv" "$_sc_d/pr.txt" > "$_sc_d/dec.tsv"; then :; else SM_REASON="the decision could not be made"; return 0; fi
  while IFS="$_sc_t" read -r _sc_k _sc_r; do
    case "$_sc_k" in
      ALL) if [ -n "$_sc_r" ]; then SM_REASON="a file that every row depends on differs from the manifest"; fi ;;
      SKIP) SM_SKIP="$SM_SKIP$_sc_r " ;;
      DEFER) SM_DEFER="$SM_DEFER$_sc_r " ;;   # SM:defer
      RUN) SM_RUNROWS="$SM_RUNROWS${SM_RUNROWS:+, }$_sc_r" ;;
      PRES) SM_PRESENT="$SM_PRESENT${SM_PRESENT:+, }present: required absent for $_sc_r" ;;
      EDIT) SM_EDITED=$_sc_r ;;
    esac
  done < "$_sc_d/dec.tsv"
  if [ -n "$SM_REASON" ]; then SM_SKIP=" "; SM_DEFER=" "; fi   # an @all path differs: every eligible row runs, a deferred one too   # SM:allreset
  return 0
}
_sm_decide() {
  SM_ON=1
  if _sm_dir=$(mktemp -d); then _sm_core "$_sm_dir" || true; rm -rf "$_sm_dir"; else SM_REASON="no temporary directory"; fi
}
_sm_notice() {  # one block before the Summary (never says "passed"); the same text goes to --summary-file
  _sn_n=0; for _sn_w in $SM_SKIPPED; do _sn_n=$((_sn_n+1)); done
  _sn_ed=$(_sm_msg "$SM_EDITED")
  if [ "${#_sn_ed}" -gt 600 ]; then _sn_ed="$(printf '%s' "$_sn_ed" | cut -c1-600) ... (more)"; fi
  if [ -n "$SM_REASON" ]; then
    _sn_t="kit selftests by manifest: every eligible row runs — $SM_REASON"
    [ -z "$_sn_ed" ] || _sn_t="$_sn_t
edited kit files: $_sn_ed"
  else
    # "proven by release" is said only when a row was really skipped; with none, the notice says so and still carries the accept line and the edited files
    if [ "$_sn_n" -gt 0 ]; then   # SM:n0
      _sn_t="kit selftests proven by release v$(_sm_msg "$SM_VER") (manifest sha256 $SM_SHA): $_sn_n rows proven, not re-run."
    elif [ -n "$SM_DEFERRED" ]; then   # SM:zdef
      _sn_t="kit selftests by manifest: 0 rows proven by release — no row is both marked @hermetic in conformance/selftest-inputs.tsv and unchanged"
    else
      _sn_t="kit selftests by manifest: 0 rows not re-run — no row is both marked @hermetic in conformance/selftest-inputs.tsv and unchanged, so every kit selftest runs"
    fi
    # SWAS-1152: a literal; only the row list passes through _sm_msg (the sanitizer has no apostrophe or semicolon)
    [ -z "$SM_DEFERRED" ] || _sn_t="$_sn_t
kit selftests deferred to the scheduled run:$(_sm_msg "$SM_DEFERRED") — they read this repository's own files. Their mapped kit files match this tree's release manifest, but a kit update changes both together, so new kit code for them first runs here on the scheduled run. To run them now (the full battery, about 70 minutes on GitHub's hosted runners, measured 2026-11): sh conformance/verify.sh --require"
    [ -z "$SM_ACCEPT" ] || _sn_t="$_sn_t
kit selftests by manifest: $SM_ACCEPT (release v$(_sm_msg "$SM_VER"), manifest sha256 $SM_SHA)"
    # the body sha256 (the manifest from line 2 on) is the value that is the same in the published tree and in a mirror's re-export: compare this one with the release
    _sn_t="$_sn_t
kit selftests by manifest: manifest body sha256 $SM_BODY"
    [ -z "$SM_PRESENT" ] || _sn_t="$_sn_t
kit selftests by manifest: $(_sm_msg "$SM_PRESENT") — each of these rows runs"
    [ -z "$_sn_ed" ] || _sn_t="$_sn_t
edited kit files: $_sn_ed — these rows run: $(_sm_msg "$SM_RUNROWS")"
  fi
  printf '%s\n' "$_sn_t"
  if [ -n "$KS_SUMMARY" ]; then ( printf '%s\n' "$_sn_t" >> "$KS_SUMMARY" ) 2>/dev/null || true; fi
}
# SWAS-1050 E11 (a): the HYBRID. Under --kit-selftests-by-manifest an ordinary listing earns on-change's full skip (the map guard, the literal floor and the classifier, in that order), and every other run
# goes to the manifest. The guard reads the LIVE map, so a line any slice adds is covered with no second list. KS_ALL still overrides all of it.
# _sm_gawk: the guard's reader. It reads the map, then the listing, and exits 0 when any listing path matches a path-bearing map line (field 2 of a <row> or @all line, a `!` or `?` stripped; `#` and
# @hermetic and @scheduled lines are no path), or is .kit-source or the manifest; 1 when none does. Each map path and each listing path is lower-cased, the listing's leading `./` stripped, as the floor does. Its rx() is
# _sm_awk's, copied (the glob conversion the mode itself uses). It also exits 0 when a map path holds an unexpected byte (a CR from CRLF line ends, a space, a quote) or the map names no path at all (SWAS-1050 E18).
_sm_gawk='
  function rx(g,  i, c, o) {
    o = "^"
    for (i = 1; i <= length(g); i++) {
      c = substr(g, i, 1)
      if (c == "*") o = o ".*"
      else if (c == ".") o = o "\\."
      else if (c == "+") o = o "\\+"
      else o = o c
    }
    return o "$"
  }
  BEGIN { FS = "\t" }
  FNR == NR {
    if ($0 ~ /^#/ || NF < 2 || $2 == "@hermetic" || $2 == "@scheduled") next   # SM:hysched, before the byte test below
    p = $2; sub(/^[!?]/, "", p)
    if (p !~ /^[A-Za-z0-9._\/*+_-]+$/) bad = 1   # SM:hybad
    n++; re[n] = rx(tolower(p)); next
  }
  {
    q = $0; sub(/^\.\//, "", q); q = tolower(q)   # SM:hynorm
    if (q == ".kit-source" || q == "conformance/kit-release.sha256") { hit = 1; exit }
    for (i = 1; i <= n; i++) if (q ~ re[i]) { hit = 1; exit }
  }
  END { exit((hit || bad || n == 0) ? 0 : 1) }   # SM:hyend
'
_sm_guard() {  # <listing> : 0 when the run must go to the manifest branch (a hit, or ANY failure to read: fail closed), 1 only when the guard examined the whole listing and found nothing; the map must be a regular, readable, non-empty file that is not a symlink
  [ -f conformance/selftest-inputs.tsv ] && [ ! -L conformance/selftest-inputs.tsv ] && [ -r conformance/selftest-inputs.tsv ] && [ -s conformance/selftest-inputs.tsv ] || return 0   # SM:hymap
  if LC_ALL=C awk "$_sm_gawk" conformance/selftest-inputs.tsv "$1" 2>/dev/null; then return 0; else _gd_rc=$?; fi
  [ "$_gd_rc" = 1 ] || return 0
  return 1
}
_sm_hybrid() {  # sets SKIP_KS=1, KS_HYB=1 and KS_HYBCLS only when the on-change branch applies; every other path leaves them alone, so the manifest decides
  case "$KS_EVENT" in pull_request|push) ;; *) return 0 ;; esac   # SM:hyev
  if [ -z "$KS_CHANGED" ] || [ ! -f "$KS_CHANGED" ] || [ ! -r "$KS_CHANGED" ] || [ ! -s "$KS_CHANGED" ]; then return 0; fi
  if _sm_guard "$KS_CHANGED"; then return 0; fi   # SM:hyguard
  if _ks_floor_hit "$KS_CHANGED"; then _hy_fr=0; else _hy_fr=$?; fi
  [ "$_hy_fr" = 3 ] || return 0   # SM:hyfloor
  if _hy_cls=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "${VERIFY_CLASSIFIER:-conformance/promotion-readiness.sh}" --class --changed "$KS_CHANGED" 2>/dev/null); then :; else return 0; fi   # SM:hyfail
  _hy_cls=$(printf '%s\n' "$_hy_cls" | tail -n 1)
  case "$_hy_cls" in ordinary) KS_HYBCLS=ordinary ;; sensitive) KS_HYBCLS=sensitive ;; *) return 0 ;; esac   # SM:hycls
  SKIP_KS=1; KS_HYB=1   # SM:hyset
  return 0
}
if [ "$KS_BYMAN" = 0 ] && [ -n "$KS_CHANGED" ] && [ -f "$KS_CHANGED" ] && [ -r "$KS_CHANGED" ] && [ -s "$KS_CHANGED" ]; then
  if _ks_floor_hit "$KS_CHANGED"; then _ks_fr=0; else _ks_fr=$?; fi
  if [ "$_ks_fr" != 3 ]; then
    :   # forced full (a floor hit OR a floor error): the classifier is not even consulted
  elif _ks_cls=$(env -u KIT_ADAPTERS_DIR -u KIT_UNION_LIB sh "${VERIFY_CLASSIFIER:-conformance/promotion-readiness.sh}" --class --changed "$KS_CHANGED" 2>/dev/null); then
    # (the two KIT_* env seams of the classifier are scrubbed, as loop-state.sh does: an env var cannot move a path out of the set)
    _ks_cls=$(printf '%s\n' "$_ks_cls" | tail -n 1)
    case "$_ks_cls" in ordinary|sensitive) SKIP_KS=1 ;; esac
  fi
fi
# SWAS-720 (errata E2, errata 2): under --kit-selftests-on-change a run with NO --changed at all (a first push, the weekly run, another
# branch: the CI step wrote no listing by design) skips the rows too. A --changed that is GIVEN decides above (floor / classifier) and, when
# it is empty, missing or unreadable, runs everything: the CI step writes a floor-hitting listing for a refused diff, and this is the same
# fail-closed rule in depth. --kit-selftests overrides every skip. Without the flag nothing here fires.
if [ "$KS_ON_CHANGE" = 1 ] && [ "$SKIP_KS" = 0 ] && [ "$KS_GIVEN" = 0 ]; then SKIP_KS=1; KS_NOLIST=1; fi   # E2:nolist
if [ "$KS_ALL" = 1 ]; then SKIP_KS=0; KS_NOLIST=0; fi   # E2:all
# SWAS-1008 slice 4: the manifest mode REPLACES --kit-selftests-on-change's decision (that flag's no-listing skip is dropped when both are given), and --kit-selftests overrides it.
# SWAS-1050 E11 (a): the classifier may skip a row in this mode only through _sm_hybrid's on-change branch (an ordinary listing that passes the map guard and the floor); every other run is
# decided by the manifest alone (_sm_decide). The no-listing skip stays dropped, so a first push and the weekly run go to the manifest.
if [ "$KS_BYMAN" = 1 ]; then SKIP_KS=0; KS_NOLIST=0; fi   # SM:wins
KS_HYB=0; KS_HYBCLS=""
if [ "$KS_BYMAN" = 1 ] && [ "$KS_ALL" = 0 ]; then   # SM:hyall
  _sm_hybrid   # SM:hybrid
  if [ "$KS_HYB" = 1 ]; then :; else _sm_decide; fi
fi

# SWAS-393: a --merge validates its records and grades the battery row BEFORE it prints anything (a refused merge prints no rows).
if [ "$MERGE" = 1 ]; then
  _mg_rc=0; _mg_main || _mg_rc=$?
  if [ "$_mg_rc" != 0 ]; then exit "$_mg_rc"; fi
fi
# SWAS-1371 (E1): a row shard refuses a stale VS_HEAVY name before its first row, on a kit tree only (see _vs_heavy_check).
if [ "$SHARD_N" -gt 0 ] && [ -f conformance/verify-kitself.rows ]; then
  _vh_reg=$(mktemp "${TMPDIR:-/tmp}/verify-heavy.XXXXXX") || { echo "verify --shard: REFUSED (no scratch file)"; exit 2; }
  _mg_registry "$_vh_reg"
  if ! _vh_why=$(_vs_heavy_check "$_vh_reg"); then rm -f "$_vh_reg"; echo "verify --shard: REFUSED ($_vh_why)"; exit 2; fi   # MG:heavy-shard
  rm -f "$_vh_reg"
fi

echo "Conformance verification (honest aggregate)"
echo "-------------------------------------------"
# branch-protection's OFFLINE leg only (B4) — declaration-integrity, no gh, no network; see the
# SCOPE note above for why the LIVE leg stays out of this aggregate.
# --adopter (ADOPTER-GATES-INERT A3): the subject is the ADOPTER'S OWN declared required-checks file —
# it correctly N/As on a pre-inception export (nothing declared yet) and ARMS once the adopter authors
# their own declaration; --kitself would silence a real adopter gate forever.
# TEST SEAM (selftest only; the run is forced UNVERIFIED in the footer): a replacement registry is sourced
# INSTEAD of the built-in rows below. The wrapper is deliberately UNINDENTED so every `check` row below still
# begins in column 0 (the census awk, the `Scripts:` reconciliation and the K6 leg all read them as text).
if [ -n "${VERIFY_SELFTEST_REGISTRY:-}" ]; then
  # shellcheck source=/dev/null  # a test-only seam resolved at runtime
  . "$VERIFY_SELFTEST_REGISTRY"
elif [ "$MERGE" = 1 ]; then
  # SWAS-393: the rows of the shard records, rebuilt in registry order (the battery row graded by the join), in place of the registry.
  cat "$MERGE_FINAL"; rm -rf "$(dirname "$MERGE_FINAL")"
else
# SWAS-607 — the kit-self rows are DATA in conformance/verify-kitself.rows (export-ignored), never sourced or evaluated. The file is judged
# BEFORE any row runs: an adopter tree that carries one is refused unread (a planted file must never run); a kit tree without it is refused
# (the kit-self rows must not vanish silently); on a kit tree every line must match ONE pinned form, and only then are the lines run, as
# `check` calls at the foot of this branch. Never reached in seam or --merge mode. A kit tree is the same marker test check() uses.
_kr_f=conformance/verify-kitself.rows
_kr_form='^check (control|doc) +[a-z0-9-]+ +--kitself +sh +(conformance/[a-z0-9-]+[.]sh( +[A-Za-z0-9._/=-]+)*|hooks/pre-push +--selftest)$'
_kr_rows=""
_kr_mark=""
if [ -f docs/ROADMAP-KIT.md ]; then _kr_mark=docs/ROADMAP-KIT.md; elif [ -f .github/workflows/golden-path.yml ]; then _kr_mark=.github/workflows/golden-path.yml; fi
if [ -n "$_kr_mark" ]; then
  [ -f "$_kr_f" ] || { echo "verify.sh: registry error — $_kr_f is missing on a kit tree (marker found: $_kr_mark); the kit-self rows would silently stop running. Restore the file; an adopter whose own workflow is named golden-path.yml renames that workflow" >&2; exit 2; }
  if _kr_bad=$(LC_ALL=C awk -v re="$_kr_form" '/^#/ || /^$/ { next } $0 !~ re { print NR; exit }' "$_kr_f"); then :; else
    echo "verify.sh: registry error — $_kr_f could not be read" >&2; exit 2
  fi
  [ -z "$_kr_bad" ] || { echo "verify.sh: registry error — $_kr_f line $_kr_bad is not the one allowed row form (check control|doc NAME --kitself sh conformance/X.sh [args], or sh hooks/pre-push --selftest)" >&2; exit 2; }
  _kr_rows=$(LC_ALL=C awk '/^#/ || /^$/ { next } { print }' "$_kr_f") || _kr_rows=""
  [ -n "$_kr_rows" ] || { echo "verify.sh: registry error — $_kr_f holds no row" >&2; exit 2; }
elif [ -e "$_kr_f" ] || [ -L "$_kr_f" ]; then
  echo "verify.sh: registry error — $_kr_f exists on an adopter tree; it is kit-only and was not read" >&2; exit 2
fi
check control branch-protection-declared    --adopter sh conformance/branch-protection.sh --declared-only
check control branch-protection-selftest    sh conformance/branch-protection.sh --selftest
# --kitselftest (design §3 (a)+(b)): inputs are the guard (.claude/hooks/*), the named .kit/*.conf and conformance/ scripts it
# drives, plus its own temp fixtures. Residual (record in review): its `git ls-files '.kit/*.conf'` leg also sees an UNNAMED
# .kit/<x>.conf an adopter could add (not a control-plane path): closed by the .kit/ rule (any listed .kit/ path forces a full run).
check control agent-autonomy   --kitselftest sh conformance/agent-autonomy.sh
check control agent-boundary   sh conformance/agent-boundary.sh --selftest
check control hardlink-integrity          sh conformance/hardlink-integrity.sh
check control hardlink-integrity-selftest sh conformance/hardlink-integrity.sh --selftest
check control harness-adapter  sh conformance/harness-adapter.sh adapters/claude-code
check control harness-generic  sh conformance/harness-adapter.sh adapters/generic
# --kitselftest (SWAS-420B; SWAS-1008 slice 2b): the --selftest builds mktemp manifests and runs them in a temp fixture tree seeded with its own stub kit files; its inputs are
# conformance/harness-adapter.sh alone (the live AGENTS.md, model map, agents/ and git index are no longer read, and nothing is written under the repo root).
# The live floor checks are still graded by the every-push rows harness-adapter, harness-generic, agents-brief and model-tiering-lock-run.
check control harness-adapter-selftest --kitselftest sh conformance/harness-adapter.sh --selftest
# agents-brief carries the ENTRY-CONTRACT lock (§1 byte-identical in every adapter's declared
# contextFile). It ran only in CI and via harness-adapter's floor_holds, so `non-vacuity.sh --only
# agents-brief.sh` matched NO targeted check — the sweep selects from `^check control` rows here, and
# the lock that makes the whole entry-contract slice real therefore had ZERO mutation coverage.
# Registering it is what gives it teeth locally AND in the CI sweep.
check control agents-brief             sh conformance/agents-brief.sh
check control agents-brief-selftest     sh conformance/agents-brief.sh --selftest
# The 43 --kitself rows (the kit's own self-checks) live in conformance/verify-kitself.rows, read at the end of this branch (SWAS-607).
# TOMBSTONE (2026-08-19, CUT-PHASE-GATE-PARK, `D-240819-3` amending `D-240804-1`): two `check control`
# rows for the edit-time phase gate stood here. The gate was PARKED to the history branch
# `history/phase-gate-s1a-i` — it had no wired caller, so it denied nothing, and its registration here
# was buying one composite mutant per sweep run over the single largest file in the corpus. Do not
# re-add a row without re-adding the script; the rows and the file move together (see
# `docs/kit-internals/retiring-conventions.md`, the tombstone there, for the history ref and what
# re-wiring would take).
# CONFORMANCE-DOC-FAMILIES-MERGE (D-240828-4): these four rows used to name two single-purpose
# scripts. Both folded into the table-driven conformance/doc-markers.sh (subject:
# conformance/doc-markers.tsv) with their marker labels preserved verbatim — the mutants those
# selftests killed are now GENERATED per table row, one per marker, and still die by label. The rows
# stay FOUR AND DISTINCT on purpose: `^check control ` is both the census the mass budget ratchets
# and the target set non-vacuity.sh sweeps, so collapsing them would silently drop two rows of
# mutation coverage while the budget read it as a saving.
check control validation-terminal-state           sh conformance/doc-markers.sh validation-terminal-state
check control validation-terminal-state-selftest   sh conformance/doc-markers.sh validation-terminal-state --selftest
check control feedback-link-lifecycle              sh conformance/doc-markers.sh feedback-link-lifecycle
check control feedback-link-lifecycle-selftest      sh conformance/doc-markers.sh feedback-link-lifecycle --selftest
check control named-adapters-selftest  sh conformance/named-adapters.sh --selftest
# B7 (D-240805-2 executed) — the NON-kitself leg: THIS tree's OWN installed pipeline(s) judged
# against the 8 gate ids minus the tree's validated na dispositions
# (conformance/gate-dispositions.txt; absent = all 8 — the adopter default, the kit's file being
# export-ignored). Deliberately NOT --kitself: this is the row adopters run — an adopter deleting
# gate-sbom from their emitted pipeline goes RED on their own tree (the Phase-B spine AC). Raw
# pre-incept export disposes N/A; an unmarked FOREIGN (brownfield) pipeline disposes
# ADOPTER-OWNED N/A-with-remedy, never FAIL (the verify-enforced-wired provenance axis, copied).
# On the kit tree it binds the kit's own meta-CI to the D-240805-2 3-apply set.
# --adopter, NOT --kitself (ADOPTER-GATES-INERT A3 STOP-AND-FLAG): the census-reconciliation input to
# this build listed ci-gates-own under the --kitself group, but the paragraph immediately above and the
# script's own "raw pre-incept export: no pipeline and no incepted/kit marker" N/A message (ci-gates.sh)
# say the opposite — the subject is THE TREE'S OWN INSTALLED PIPELINE, it correctly N/As pre-inception
# (no pipeline exists yet) and ARMS the moment incept emits one, exactly the pattern the other 8
# --adopter rows share. `--kitself` here would have PERMANENTLY SILENCED the exact adopter-facing
# enforcement the paragraph above says this row exists for. Re-classified during T4's mandatory re-triage
# pass; flagged in the build's self-verify report for reviewer attention.
check control ci-gates-own     --adopter sh conformance/ci-gates.sh --own-tree
# --kitselftest (SWAS-420B): the --selftest runs conformance/ci-gates.sh's own lock functions on fixtures and mutants of itself; the script is a conformance/ file.
check control ci-gates-selftest --kitselftest sh conformance/ci-gates.sh --selftest
check control secret-scan-wired-selftest  sh conformance/secret-scan-wired.sh --selftest
check control dep-scan-visibility           sh conformance/dep-scan-visibility.sh
# --kitselftest (design §3 (b), SWAS-605): the --selftest builds temp-fixture workflows only; the script is a conformance/ file.
check control dep-scan-visibility-selftest --kitselftest sh conformance/dep-scan-visibility.sh --selftest
check control image-supply     sh conformance/container-supply-chain.sh
# --kitselftest (design §3 (a)): lints only scripts/*.sh, conformance/*.sh, profiles/*/scaffold/scripts/*.sh, scripts/kit-guard and
# hooks/pre-push - every one a control-plane path (its --selftest uses temp fixtures only).
check control shellcheck       --kitselftest sh conformance/shellcheck.sh
# --kitselftest (design §3 (a)+(b), SWAS-605): the --selftest reads the committed scripts/fixtures/sbom/ sample (a scripts/ file) plus temp fixtures; the script is a scripts/ file.
check control "license-check(selftest)" --kitselftest sh scripts/license-check.sh --selftest
check control guard-wired      sh conformance/guard-wired.sh
check control check-links      sh conformance/check-links.sh
# roadmap-current (C10 ROADMAP-STALE-RECONCILE) — the SIBLING of citation-live (a kit-self row, in conformance/verify-kitself.rows) and placed
# here for the same reason: both grade whether a LIVING document still tells the truth about the tree it describes.
# citation-live asks "does the line this doc cites still exist"; this row asks "does the roadmap still
# call SHIPPED work pending". Measured at the C10 probe, seven ROADMAP.md items carried a pending glyph
# while BACKLOG.md's `## Done` carried a row for each. The reconciliation was done by hand in that
# slice; THIS ROW IS THE RATCHET that keeps the count at zero. STILL NO --kitself, for citation-live's
# exact reason: the check ARMS ITSELF in-script on the same un-spoofable kit-marker pair, so on an armed
# tree a dead ROADMAP.md, an absent `## Done` section or a zero-marker stub is a FAIL rather than an N/A.
# --adopter (ADOPTER-GATES-INERT A3, correcting an earlier --kitself estimate): the check's own header
# says "An adopter who KEEPS a ROADMAP.md and a BACKLOG.md with a Done section is graded normally" — the
# subject is the ADOPTER'S OWN roadmap<->board coherence, self-arming and borderline, but adopter-subject
# nonetheless. `--kitself` would have permanently silenced a real gate the moment an adopter authors
# either file; `--adopter` keeps it census-visible without that lie. Registering it here also enrols the
# file in non-vacuity.sh's sweep (which selects from these `^check control` rows); its own --selftest
# runs as a dedicated ci.yml step (conformance-selftests, "roadmap-current self-test") and the LIVE check
# runs in `docs-links` — the same required, no-`if:` job, chosen because a roadmap-honesty check governs
# exactly the `.md`-only PRs that disarm cf-verify-enforced.
check control roadmap-current  --adopter sh conformance/roadmap-current.sh
check control whitespace-clean  sh conformance/whitespace-clean.sh
check control build-output-ignored  sh conformance/build-output-ignored.sh
check control assurance-tiers   sh conformance/assurance-tiers.sh
check control promotion-contract  sh conformance/promotion-contract-documented.sh
check control inception-bootstrap  sh conformance/inception-bootstrap-documented.sh
check control backlog-adapters sh conformance/backlog-adapters.sh
check control runtime-floor   sh conformance/runtime-floor-coherent.sh
# Registered here (unlike non-vacuity-wired below) BECAUSE IT IS PORTABLE: a pure classifier over a file
# listing, with no dependency on the kit's own ci.yml, so it behaves identically on an adopter artifact.
# It lives in conformance/ (not scripts/) DELIBERATELY: the non-vacuity sweep's target_set only greps
# `conformance/*.sh`, so a classifier in scripts/ would never be mutation-tested. A classifier that could be
# neutered into "everything is docs-only" would silently skip the conformance gates — it MUST be swept.
# --kitselftest (design §3 (b), SWAS-605): the --selftest classifies canned listings and JSON fixtures; the script is a conformance/ file.
check control ci-classify      --kitselftest sh conformance/ci-classify-changes.sh --selftest
# NOT REGISTERED HERE (deliberate): conformance/non-vacuity-wired.sh. It locks THE KIT'S OWN ci.yml
# (that the shard matrix launches every leg the sweep declares). This battery is PORTABLE — adopters run
# it too — and after incept an adopter's .github/workflows/ci.yml is THEIR pipeline, which has no sharded
# sweep to lock, so the check would correctly FAIL on every adopter. It is enforced as a ci.yml STEP (in
# conformance-core, a shard of the required `conformance` aggregate) — a failure there still reddens the
# required check. Caught by artifact-gate on PR #309: the kit's own gate, run on the INCEPTED artifact.
# Every exclusion from this battery is named with its reason in conformance/aggregate-exclusions.txt,
# and conformance/aggregate-coverage.sh FAILs on any check that is neither registered nor excluded.
#
# ★ verify-enforced-wired.sh USED TO SHARE THAT EXCLUSION — and no longer does (CP7R5-GATE-AUTHORITY).
# The old reasoning was "an adopter's ci.yml is THEIR pipeline, so the check would fail on every
# adopter". That was TRUE while no emitted pipeline ran the aggregate. Now that all 11 emitted
# pipelines carry a real `verify.sh --require` step, an incepted tree PASSES it — measured on a real
# export→incept before this line was written, not reasoned. So it is registered below, and an adopter
# who deletes the step goes RED: that is the enforcement, not a regression. Its --fleet mode stays
# kit-only (an adopter's tree is pruned to one profile) and is enforced as a ci.yml step instead.
# --adopter (ADOPTER-GATES-INERT A3): the subject is the ADOPTER'S OWN ci.yml running `verify --require`
# — it correctly N/As pre-inception (no emitted pipeline yet) and ARMS the moment incept emits one;
# --kitself would silence exactly the enforcement this row exists for.
check control verify-enforced  --adopter sh conformance/verify-enforced-wired.sh
check control onboarding       sh conformance/onboarding-complete.sh
check control discovery        sh conformance/discovery-complete.sh
# adopter-export-claims (NON-VACUITY-SHARD2-FLOOR) — the exported tree's OWN claims-registry proof,
# un-nested out of the adopter-export row (a kit-self row, in conformance/verify-kitself.rows). THE ROW FORM IS `--selftest`, DELIBERATELY, and the reason is the
# whole point of the slice: the LIVE check runs two full exports and two claims-registry runs (~316s
# measured), and this aggregate is run by cf-verify-enforced AND by every local `verify.sh --require`.
# A live-form row here would charge both of them the cost the un-nesting just removed — reversing the
# cure's sign. Registering the CHEAP selftest is what enrols the file in non-vacuity.sh's sweep (which
# selects from these `^check control` rows), exactly as the loop-state and brownfield-walk rows (in conformance/verify-kitself.rows) do.
# The LIVE both-faces proof runs in ci.yml's `cf-export-claims` job (adjudicated by the `conformance`
# aggregator) and weekly in drift-watch.yml. NOT --kitself: the selftest is hermetic (fixture trees with
# canned registries, no kit file read), so it is portable and must stay green inside the export too.
# WHAT THIS LANE GIVES UP (the coverage delta, stated): `verify.sh --require` no longer proves the
# exported tree's own claims-registry — an orphaned maintainer-only claim now surfaces only in
# cf-export-claims (non-docs PRs) and the weekly drift-watch, no longer in this local/enforced lane.
# --kitselftest (design §3 (b), SWAS-605): the --selftest drives canned registries (no kit file read); the script is a conformance/ file.
check control adopter-export-claims-selftest --kitselftest sh conformance/adopter-export-claims.sh --selftest
check control mode-blind       sh conformance/mode-enforcement-blind.sh
check control proportional-gate sh conformance/proportional-gate-wired.sh --selftest
# HITL obligation engine (HITL-1/2/4/5 — HITL-5's regulated-data surface rides threat-obligation.sh's own
# selftest, so the scope label names it too). ONLY the fixture-driven, base-INDEPENDENT selftests are registered
# in this offline aggregate. The REAL diff-relative gates (sh conformance/threat-obligation.sh,
# conformance/uat-obligation.sh and conformance/a11y-obligation.sh, no args) are DELIBERATELY NOT here:
# each derives its change-set from
# `merge-base HEAD origin/main`, and by design a non-derivable base fails CLOSED (routes to 'uncertain' ->
# requires the record). In a base-less context — a shallow CI checkout with origin/main unfetched, or a
# fresh `git clone` on an adopter tree with no resolvable base — that correct fail-closed behavior would
# redden `verify.sh --require` for every caller, which is a false positive at the aggregate level (the
# aggregate must be green on any well-formed tree regardless of git-fetch depth). So each real gate runs as
# a dedicated PR-context CI step with a resolvable base (fetch-depth: 0 -> origin/main resolves) — the kit's
# own `threat-obligation`/`uat-obligation`/`a11y-obligation` jobs in ci.yml, and the reference adopter steps in
# profiles/typescript-node/ci.yml. This mirrors how promotion-readiness.sh (the same merge-base diff-relative
# pattern) runs only in the PR-context ratification.yml, never in this aggregate. The engine
# (obligation-lib.sh) still carries its own mutation-tested selftest so non-vacuity.sh mutates + kills its
# FAIL paths directly; threat-obligation.sh, uat-obligation.sh and a11y-obligation.sh each expose their
# selftest as behavioral proof. All selftests are base-independent (they build their own fixtures), so they
# belong here.
check control obligation-lib-selftest    sh conformance/obligation-lib.sh --selftest
check control threat-obligation-selftest sh conformance/threat-obligation.sh --selftest
check control uat-obligation-selftest    sh conformance/uat-obligation.sh --selftest
# --kitselftest (design §3 (a)+(b), SWAS-605): the --selftest probes its own globs against canned path corpora and temp fixtures; it reads conformance/a11y-obligation.sh, conformance/obligation-lib.sh and templates/A11Y-SIGNOFF-TEMPLATE.md (listed in conformance/selftest-inputs.tsv).
check control a11y-obligation-selftest   --kitselftest sh conformance/a11y-obligation.sh --selftest
# ceremony-binding follows the SAME split as the three obligations above: the selftest is
# base-independent (every leg builds its own git fixture repos, each hermetic w.r.t. the surrounding
# repository and its notes ref; SWAS-741: a leg that runs the production entry as a subprocess runs the
# authority copy inside its own fixture, so the class is derived from the fixture, never from the host
# checkout) and belongs here; the diff-relative REAL gate lives in ci.yml's PR-context job, where
# `origin/main` and refs/notes/promotions both resolve.
check control ceremony-binding-selftest  sh conformance/ceremony-binding.sh --selftest
# selftest-hermetic (PHASE-B-HYGIENE H2) — the fixture-hermeticity lane. ONLY the --selftest is
# registered: it is base-independent and hermetic by construction (every fixture repo is built by
# the selftest itself, identity inline), so it belongs in this offline aggregate on ANY tree — and
# registering it is what enrols the lane in non-vacuity.sh's sweep. The REAL gate is diff-relative
# (--touched needs a resolvable merge-base) and runs as a PR-context ci.yml step in conformance-core
# — the same split the HITL obligations and ceremony-binding rows above use. No --kitself: nothing
# here reads the kit's roster or budgets; an adopter tree answers identically.
check control selftest-hermetic  sh conformance/selftest-hermetic.sh --selftest
# --kitselftest (design §3 (a)+(b), SWAS-605): the --selftest mutates temp-fixture checks and reads only conformance/ files (nv-coverage.tsv included).
check control non-vacuity      --kitselftest sh conformance/non-vacuity.sh --selftest
check control eval-harness-runs sh conformance/eval-harness-runs.sh --selftest
check control roster-guard      sh conformance/roster-guard-wired.sh --selftest
# GATE-SUBJECT-IS-THE-ADOPTERS-SYSTEM (K13): the regression-lock for the two arms added to
# has_deploy_surface (conformance/surface-lib.sh) — surface-lib.sh itself has no --selftest of its own
# by design (aggregate-exclusions.txt); this is its wired companion. Portable (mktemp fixtures only,
# not kit-self), so registered plainly like roster-guard above.
check control surface-lib-wired sh conformance/surface-lib-wired.sh --selftest
# TRIPLE COLLAPSED (PR 10): `conflict-safe-integration` and `skill-spine` sat here as two MORE rows
# invoking orchestrator-loop-wired.sh with IDENTICAL arguments — one script run three times per aggregate
# for zero extra evidence. Both CLAIM IDS ARE UNTOUCHED (claims.tsv, REQUIRED_IDS, the S3b carve;
# DECISIONS:179 — dropping a verify row and dropping a claim are separate acts). HONEST NOTE: the claims
# job still runs each id's verifier, so the three identical runs remain THERE.
# NOT REGISTERED HERE (deliberate): conformance/incept-containment.sh. It is KIT-ONLY — its fixtures build an
# UN-INCEPTED export via `git archive HEAD`, which needs a committed kit SOURCE. The incepted adopter artifact
# (artifact-gate) has no such HEAD, and a real adopter never re-incepts (incept refuses an already-incepted
# tree), so the check cannot and should not run there. Same class as kit-base.sh / kit-manifest.sh. Its teeth
# run as a dedicated ci.yml step on the kit source (which satisfies ci-selftest-coverage) plus the standing
# self-negative inside --selftest; non-vacuity sweeps conformance/*.sh directly, so it is covered regardless.
check control release-tag       sh conformance/release-tag-wired.sh
# --kitselftest (SWAS-420B): split out of release-tag-wired.sh; the selftest reads scripts/release-tag.sh, scripts/gh-tls.sh, conformance/ci-gates.sh, conformance/version-tag-coherent.sh and conformance/meta-control-fresh.sh + temp fixtures (the inputs are listed in conformance/selftest-inputs.tsv).
check control release-tag-selftest --kitselftest sh scripts/release-tag.sh --selftest
check control token-scope         sh conformance/token-scope.sh
check control author-not-approver sh conformance/author-not-approver-wired.sh
# --kitselftest (design §3 (a)+(b)): reads scripts/runaway-guard.sh (it sources nothing), scripts/orchestrator-run.sh (scanned; missing is a FAIL) and the real .kit/budget.conf (all control-plane) + temp git fixtures (the same three, listed in conformance/selftest-inputs.tsv; errata E49).
check control runaway-killswitch --kitselftest sh conformance/runaway-killswitch-wired.sh --selftest
# --adopter (ADOPTER-GATES-INERT A3): the subject is the ADOPTER'S OWN VERSION file vs THEIR OWN git
# tags — it correctly N/As pre-inception (no tags cut yet) and ARMS once the adopter releases; --kitself
# would silence a real adopter gate forever.
check control version-tag-coherent --adopter sh conformance/version-tag-coherent.sh
# --kitselftest (design §3 (a)+(b)): reads scripts/promotion-verify.sh, conformance/backlog-lib.sh, conformance/ceremony-binding.sh,
# conformance/ci-classify-changes.sh, hooks/pre-push, .claude/hooks/guard-core.sh, .kit/budget.conf, scripts/runaway-guard.sh and
# .github/workflows/ci.yml (all control-plane) + temp git fixtures; the map in conformance/selftest-inputs.tsv lists the same inputs (errata E49;
# ci.yml is an adopter file the manifest cannot hold). Residual: the ci.yml trace-lock latches on the kit marker docs/ROADMAP-KIT.md (existence only;
# an adopter tree never carries it), and the presence files conformance/ci-gate-state.sh and conformance/adopter-census.sh set the kit kind; the
# three are the map's `?` lines (required absent, E48).
check control promotion-verify  --kitselftest sh conformance/promotion-verify-wired.sh --selftest
check control control-plane-revert-drill  sh conformance/control-plane-revert-drill.sh --selftest
# --kitselftest on both rows (design §3 (a)+(b)): the selftest reads scripts/promotion-verify.sh, conformance/verify.sh, .claude/hooks/guard-core.sh and
# the real .kit/budget.conf (all control-plane) + temp git fixtures; the bare run only greps those same three control-plane files.
check control promotion-actuate  --kitselftest sh conformance/promotion-actuate-wired.sh --selftest
check control promotion-actuate-run  --kitselftest sh conformance/promotion-actuate-wired.sh
# --kitselftest (SWAS-420B): the --selftest grades conformance/inception-done.sh on fixtures cloned from HEAD; the script is a conformance/ file.
check control inception-done-surface  --kitselftest sh conformance/inception-done.sh --selftest
# SWAS-202 (GO-PROFILE-BASELINE-CI-RED) — the Go profile's toolchain pins (go.mod, setup-go, Dockerfile tag, linter,
# docs) move as ONE set. The bare run is --adopter: it grades the kit's profile in the kit and the adopter's OWN root
# go.mod / Dockerfile / emitted ci.yml after incept (advisory there: a WARN, never a red --require). The --eol face is
# drift-watch's, not this aggregate's (it is time-dependent). The selftest builds its own fixtures: --kitselftest.
check control go-toolchain-coherent  --adopter sh conformance/go-toolchain-coherent.sh
check control go-toolchain-coherent-selftest  --kitselftest sh conformance/go-toolchain-coherent.sh --selftest
check control stack-decision-integrity  sh conformance/stack-decision-integrity.sh --selftest
# --adopter (ADOPTER-GATES-INERT A3): the LIVE leg's subject is the ADOPTER'S OWN stack-choice ADR
# rationale — it correctly N/As pre-inception (no ADR authored yet) and ARMS once the adopter writes
# one; --kitself would silence a real adopter gate forever. The --selftest sibling above is hermetic
# (fixture-driven) and stays unflagged.
check control stack-decision-integrity-adr  --adopter sh conformance/stack-decision-integrity.sh
check control deploy-decision-integrity  sh conformance/deploy-decision-integrity.sh --selftest
# --adopter, same reason as stack-decision-integrity-adr above: the subject is the adopter's OWN
# deploy-target rationale.
check control deploy-decision-integrity-run  --adopter sh conformance/deploy-decision-integrity.sh
check control harness-decision-integrity  sh conformance/harness-decision-integrity.sh --selftest
# --adopter, same reason again: the subject is the adopter's OWN harness-fit rationale.
check control harness-decision-integrity-run  --adopter sh conformance/harness-decision-integrity.sh
# SWAS-303a: the model axis (#4) is a config row in the engine, not a shim. N/A while the map is all-`unset`.
check control model-decision-integrity  sh conformance/decision-integrity.sh model --selftest
# --adopter, same reason again: the subject is the adopter's OWN model-fit rationale (read only once their map binds a model).
check control model-decision-integrity-run  --adopter sh conformance/decision-integrity.sh model
# SWAS-303a: the vendor lock + the map's decision= record. --adopter: it grades the adopter's OWN map and their kit-shipped
# seat-binding surfaces; it never skips (a single-model adopter reads PASS), and its fixtures run in the --selftest sibling.
check control model-tiering  sh conformance/model-tiering.sh --selftest
check control model-tiering-lock-run  --adopter sh conformance/model-tiering.sh
# --kitselftest (design §3 (a)+(b), SWAS-605): the --selftest reads the committed conformance/fixtures/script-disclosure/ files plus temp fixtures; the script is a conformance/ file.
check control script-disclosure  --kitselftest sh conformance/script-disclosure.sh --selftest
check control script-disclosure-scan  sh conformance/script-disclosure.sh
# shell-parse-lint (SEMGREP-BASH-PARSE-KIT-WIDE T1): the shared SAST-parse structural lint —
# its own fixtures, then a live run over the default list (conformance/sast-parse-files.txt).
# --kitselftest (design §3 (a)+(b), SWAS-605): the --selftest lints temp fixtures and its own source (a conformance/ file).
check control shell-parse-lint  --kitselftest sh conformance/shell-parse-lint.sh --selftest
check control shell-parse-lint-run  sh conformance/shell-parse-lint.sh
# board-parser-drift (BOARD-PIPE-ESCAPE CI fix round, collected-not-gated): the mutation-proof
# selftest AND the live corpus/enum run both register — the real run is base-independent (reads the
# repo's own board-claim.sh/backlog-lib.sh/meta-control-fresh.sh/backlog-current.sh, no live creds).
check control board-parser-drift  sh conformance/board-parser-drift.sh --selftest
check control board-parser-drift-run  sh conformance/board-parser-drift.sh
check control backlog-current  sh conformance/backlog-current.sh --selftest
# --adopter (ADOPTER-GATES-INERT A3): the subject is the ADOPTER'S OWN BACKLOG.md board hygiene — it
# correctly N/As pre-inception (no board authored yet) and ARMS once the adopter starts one; --kitself
# would silence a real adopter gate forever.
check control backlog-current-run  --adopter sh conformance/backlog-current.sh .
# owner-step-markers (PHASE-B-HYGIENE R1) — stale `OWNER STEP OPEN` / "not yet bound live" markers
# must not outlive their steps. Both rows are base-independent (git ls-files + grep; the selftest
# builds its own fixture repos), so live + selftest register here and enter the mutation sweep.
check control owner-step-markers          sh conformance/owner-step-markers.sh
# --kitselftest (design §3 (b), SWAS-605): the --selftest builds its own fixture repos; the script is a conformance/ file.
check control owner-step-markers-selftest  --kitselftest sh conformance/owner-step-markers.sh --selftest
# KW6-A2 presence gate: selftest ONLY — no `-run` companion. Unlike backlog-current, the real run
# needs a live PR number (--pr), which exists only in PR context, so it cannot run as an offline
# verify.sh control-check; the ci.yml `backlog-presence` job calls check_pr live. check_pr is NOT dead
# code: selftest() drives it by argument (assert_msg), and the CI job invokes it on every gated PR.
check control backlog-presence  sh conformance/backlog-presence.sh --selftest
# T0-09 — pairs with the `check doc security-policy` row below: that row proves the disclosure
# policy is RECORDED; security-channel-live.sh probes the FORGE SETTING it advertises (PVR enabled
# on the declared `Channel repo:`). Selftest ONLY — same shape as backlog-presence above: the live
# probe needs gh+network+auth, and adopters run `verify.sh --require` offline with no GH_TOKEN
# (all ten profiles/*/ci.yml), so registering the live row would red every adopter's documented
# first CI push. The LIVE probe runs as a dedicated step in the kit's own ci.yml (step-scoped
# GH_TOKEN, beside the security-policy real-path step); adopters MAY wire the live run into their
# own pipeline the same way (no profile ships the step yet). check_channel is NOT dead code:
# selftest() drives it by argument, and the
# CI step invokes it live. The load-bearing negative lives in --selftest (stubbed
# {"enabled":false}); the live repo must never serve as the negative.
# --kitselftest (design §3 (b), SWAS-605): the --selftest stubs the forge probe and builds temp fixtures; the script is a conformance/ file.
check control security-channel-live-selftest --kitselftest sh conformance/security-channel-live.sh --selftest
# TIER0-LOCKS-OWED (c): review-lane.sh was wired ONLY in ci.yml, so `non-vacuity.sh --only
# review-lane.sh` matched no targeted check and the mutation sweep never covered the kit's newest
# control-plane gate (the review-record grammar). Selftest-only, same shape as backlog-presence and
# security-channel-live above: the live `review-lane.sh --pre-push` / `--pr` runs need a real git
# history / forge context that a hermetic offline sweep does not carry; those live paths run in
# ci.yml and at the pre-push speed bump, not here. review-lane.sh is NOT dead code registered only
# for the sweep's sake: its --selftest oracle drives the same functions the live callers invoke.
check control review-lane      sh conformance/review-lane.sh --selftest
# --kitselftest (design §3 (a)+(b)): reads conformance/* (incl. prepush-twins.tsv, shellcheck.sh, ci-classify-changes.sh), the CI workflow and
# profiles/typescript-node/ci.yml (all control-plane) + temp fixtures; BACKLOG.md/CHANGELOG.md appear only as strings in its cache-key code.
check control prepush-lane    --kitselftest sh conformance/prepush-lane.sh --selftest   # selftest only (why + ceiling: conformance/README.md index row; the live faces run the KIT's battery and --census grades the KIT's ci.yml, so neither is portable — the census is its own conformance-core step). Not dead code: --selftest drives what `sparkwright prepush` invokes live.
# CONFORMANCE-DOC-FAMILIES-MERGE (D-240828-4): the nine conditional readiness rows now dispatch into
# conformance/readiness.sh (subject: conformance/readiness.tsv) and the two kit-doc marker rows into
# conformance/doc-markers.sh (subject: conformance/doc-markers.tsv). SAME ROW NAMES, same three-state
# contract, same per-case wording — the row name is what a reader and the summary see, and it did not
# move. deployable-ready / test-layers-ready / feature-flags-ready / roster-authority / security-policy
# are NOT part of the fold (structural detectors and mixed checks); they still name their own scripts.
check doc     deployable-ready sh conformance/deployable-ready.sh
check doc     dr-ready         sh conformance/readiness.sh dr-ready
check doc     resilience-ready sh conformance/readiness.sh resilience-ready
check doc     eval-ready       sh conformance/readiness.sh eval-ready
check doc     observability-ready sh conformance/readiness.sh observability-ready
check doc     responsible-ai-ready sh conformance/readiness.sh responsible-ai-ready
check doc     test-data-ready  sh conformance/readiness.sh test-data-ready
check doc     test-layers-ready sh conformance/test-layers-ready.sh
check doc     preview-env-ready sh conformance/readiness.sh preview-env-ready
check doc     agentops-ready  sh conformance/readiness.sh agentops-ready
check doc     security-policy sh conformance/security-policy.sh
check doc     builder-tools   sh conformance/builder-tools.sh
check doc     privacy-ready   sh conformance/readiness.sh privacy-ready
check doc     feature-flags-ready sh conformance/feature-flags-ready.sh
check doc     gate-eval-secrets sh conformance/doc-markers.sh gate-eval-secrets
check doc     artifact-lineage sh conformance/doc-markers.sh artifact-lineage
check doc     dod-precedence  sh conformance/doc-markers.sh dod-precedence
check doc     collected-not-gated sh conformance/doc-markers.sh collected-not-gated
check doc     roster-authority sh conformance/roster-authority-ready.sh
# The kit-self rows, now that every line passed the form above: split on newlines only, then on spaces; the form admits no quote, glob,
# redirect or substitution character, so word-splitting is the whole parse. They print last; shard ordinals follow (see _mg_registry).
_kr_run() { shift; check "$@"; }
_kr_nl='
'
_kr_rest=$_kr_rows
set -f
while [ -n "$_kr_rest" ]; do
  _kr_line=${_kr_rest%%"$_kr_nl"*}
  case "$_kr_rest" in *"$_kr_nl"*) _kr_rest=${_kr_rest#*"$_kr_nl"} ;; *) _kr_rest="" ;; esac
  _kr_run $_kr_line
done
set +f
fi

# SWAS-393: a row shard names the rows it owns and its counters, for --merge (a plain run prints neither line).
if [ "$SHARD_N" -gt 0 ]; then
  printf 'Shard-rows: %s/%s%s\n' "$SHARD_I" "$SHARD_N" "$_rs_rows"
  printf 'Shard-counts: controls=%d docs=%d unverified=%d nas=%d failed=%d misconfigured=%d ctrl_fail=%d\n' "$controls" "$docs" "$unverified" "$nas" "$failed" "$misconfigured" "$ctrl_fail"
fi
echo ""
# ADOPTER-KIT-SELFTESTS-ON-CHANGE — ONE notice line when any --kitselftest row was skipped. Never says the
# skipped checks "passed" (design F1: the skip INHERITS the base's verdict, it does not check it). Nothing
# is printed or written when nothing was skipped.
if [ -n "$SKIPPED_KS" ]; then
  _ks_ver=""
  for _ks_src in "origin/kit-base:VERSION" "kit-base:VERSION"; do
    [ -z "$_ks_ver" ] || break
    _ks_ver=$(git show "$_ks_src" 2>/dev/null | head -n 1 | tr -d ' \t\r') || _ks_ver=""
  done
  [ -n "$_ks_ver" ] || _ks_ver=$(head -n 1 VERSION 2>/dev/null | tr -d ' \t\r') || _ks_ver=""
  [ -n "$_ks_ver" ] || _ks_ver=unknown
  _ks_names=${SKIPPED_KS# }
  _ks_note="kit selftests not re-run: $_ks_names — this change names no control-plane path, so their subject is byte-identical to the base; they run in full on the scheduled run and whenever a control-plane path changes (kit v$_ks_ver)"
  if [ "$KS_NOLIST" = 1 ]; then
    _ks_n=0; for _ks_w in $SKIPPED_KS; do _ks_n=$((_ks_n+1)); done
    _ks_note="kit selftests not re-run: $_ks_n rows — this CI run has no changed-path listing (first push, schedule, or a non-default branch); the kit's own CI ran them on the released kit bytes; run with --kit-selftests to run them"
  fi
  # SWAS-1050 E11 (a): the manifest mode's on-change branch has its own line. It never says "proven by release" or "passed"; the class word is a literal from the match, never the classifier's raw output.
  if [ "$KS_HYB" = 1 ]; then _ks_note="kit selftests skipped: the change touches no kit path and the classifier reads it $KS_HYBCLS (the on-change rule)"; fi
  printf '%s\n' "$_ks_note"
  if [ -n "$KS_SUMMARY" ]; then ( printf '%s\n' "$_ks_note" >> "$KS_SUMMARY" ) 2>/dev/null || true; fi
fi
if [ "$SM_ON" = 1 ]; then _sm_notice; fi   # SWAS-1008 slice 4: the manifest mode's notice (never says "passed"), also in --summary-file
# `misconfigured` is APPENDED AFTER `failed`, never inserted: three ci.yml walk steps parse this line
# with `sed -n 's/.*· \([0-9]*\) n\/a ·.*/\1/p'`, which needs the `· ` that follows `n/a` to survive.
printf 'Summary: %d control-checks · %d doc-checks · %d unverified · %d n/a · %d failed · %d misconfigured\n' "$controls" "$docs" "$unverified" "$nas" "$failed" "$misconfigured"
# ── THE CENSUS RECONCILIATION-OF-RECORD (PR 10, VERIFY-HEADLINE-TRUTH). A SIBLING line, never an edit to
# the format string above, and it deliberately does NOT begin with the token `Summary` — that scalar is
# read as ONE line by this file's own C6 leg, three ci.yml walk steps and promotion-readiness.sh:407, so
# a second `^Summary:` match would make every one of those seds parse a multi-line string.
# THREE REAL POPULATIONS, NOT ONE NUMBER: registered ROWS, the unique SCRIPTS they invoke, and the FILES
# on disk. All three are true, none is the others, and the fourth field (files no row invokes: libs,
# ci-only, kit-self) is the gap that made the mismatch look like an error. Computed at RUNTIME — every
# hard-coded count in this file had gone stale by C6.
_sc_kf=conformance/verify-kitself.rows; [ -f "$_sc_kf" ] || _sc_kf=""   # the kit-self rows file (SWAS-607), read after this file
_sc_reg=$(cat "$_SELF" ${_sc_kf:+"$_sc_kf"} 2>/dev/null | grep -E '^check ' | grep -oE 'conformance/[a-z0-9-]+\.sh' | sort -u) || _sc_reg=""
_sc_uniq=$(printf '%s\n' "$_sc_reg" | grep -c 'conformance/') || _sc_uniq=0
_sc_rows=$(cat "$_SELF" ${_sc_kf:+"$_sc_kf"} 2>/dev/null | grep -c '^check ') || _sc_rows=0
_sc_disk=0; _sc_norow=0
for _scf in conformance/*.sh; do
  [ -f "$_scf" ] || continue
  _sc_disk=$((_sc_disk + 1))
  printf '%s\n' "$_sc_reg" | grep -Fxq "$_scf" || _sc_norow=$((_sc_norow + 1))
done
printf 'Scripts: %d unique conformance scripts across %d rows (%d conformance/*.sh on disk; %d registered by no row: libs, ci-only, kit-self)\n' "$_sc_uniq" "$_sc_rows" "$_sc_disk" "$_sc_norow"
echo "A green run proves controls hold AND release/DR/resilience safety is DOCUMENTED —"
echo "it does NOT prove those procedures were tested. doc-checks verify records exist."
echo "UNVERIFIED is NOT a pass. See conformance/README.md \"What a green run means\"."

if [ -n "$SEAM_ACTIVE" ]; then
  # A seam run is a TEST of this file, never a verdict: the rows above may be a stub registry, and the
  # Scripts: line above counts the BUILT-IN registry's rows, not necessarily the ones this run executed.
  echo "RESULT: UNVERIFIED (TEST SEAM ACTIVE: $SEAM_ACTIVE — this run is NOT a verdict, whatever the rows above say)"
  exit 2
fi
# SWAS-945 E4: the failed-row summary follows the RESULT line, only on a red run and only under the opt-in (_va_print is silent otherwise); the exit status is result_sentence's own.
if result_sentence; then _va_rc=0; else _va_rc=$?; fi
[ "$_va_rc" = 0 ] || _va_print || :
exit "$_va_rc"
