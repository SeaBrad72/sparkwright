#!/bin/sh
# contrib-evidence.sh — contributor-mode evidence block generator and team-CI reader (SWAS-1334, P7; design
# docs/architecture/2026-12-05-contributor-mode-p7-1334-design.md §2 with its errata E1-E3; plan docs/plans/2026-12-08-contributor-mode-p7-1334-plan.md T1).
# BOTH a sourced library and an executable. Sourced (`. scripts/contrib-evidence.sh`) it only defines functions and the CE_* seam variables.
# `main` runs only when the file is executed directly (its basename is contrib-evidence.sh).
# USAGE (executed):
#   sh scripts/contrib-evidence.sh evidence <n|--head> [--body]   print the kit evidence block for PR <n>, or for the head with no PR   [T1e part 1]
#   sh scripts/contrib-evidence.sh evidence --check <n>           compare the PR body's block with a fresh render at the PR's head       [T1e part 2]
#   (the word `evidence` is optional here: the router `sparkwright evidence ...` execs this file with the arguments after it)
#   sh scripts/contrib-evidence.sh --selftest                     the stubbed, gitleaks-free, network-free cells and the mutants
#   sh scripts/contrib-evidence.sh --scan-selftest                the real-gitleaks cells (GITLEAKS_BIN, else gitleaks on PATH; rc 2 UNVERIFIED unless v8.24.3)
# EXIT: 0 = done / every cell passed · 1 = a selftest cell failed or a mutant survived (and, for --check, a disagreement) · 2 = usage, a refusal,
#   or UNVERIFIED (a missing tool). `--selftest-cells` is the selftest's internal arm: the cells only, no mutants.
# T1a builds: contrib_safe (strip and cap), contrib_render_block (the closed-vocabulary renderer) and the selftest cells for them.
# T1b builds: contrib_ci_state <owner/repo> <pr> <sha> (design 1.3) and cells C1-C21. It prints one detail line per check run and status context
#   (`<run|status> <green|refuse|pending|notrun|unknown> <raw state> <name>`, an optional `note not-run: <names>` line), then ONE verdict line, the LAST line:
#   `green` | `notrun <names>` | `refuse <names>` | `pending[ <names>]` | `none <UTC>` | `unknown <state>` (state may be many-checks, read-failed, clock).
#   The first word is a CE_B_CI kind, except `none`, which the verb reads as the renderer-internal kind `nocheck` (the rest is CE_B_CI_NAMES; for none, the CE_B_CI_UTC).
#   `unknown <state>` renders as `not run (unknown state)`. rc 0 whenever a verdict printed; rc 2 for a bad argument or no jq.
# T1c builds: contrib_scan <tgt> <base ref> <head sha> (design 1.5, E1, plan errata PE2 and PE3), contrib_merge_base <tgt> <base ref> <head sha> and
#   contrib_workflow_count <tgt> <mb sha> <head sha> (E2), and the scan cells S1-S26, W1-W6, R1, R2 and the mutants for them.
#   contrib_scan prints TWO lines: the scan token (CE_B_SCAN: `clean` | `findings:<N>` | `notrun:<reason>`), then the count of added lines marked
#   gitleaks:allow (CE_B_ALLOW) when it is above 0, else an empty line. rc 0 whenever a token printed; rc 2 for a bad argument. Only on findings, it prints
#   `the secret scan found N items; see <report>` on stderr. It takes the binary only from CE_GITLEAKS (see _ce_gl_init) and never reads GITLEAKS_BIN.
#   contrib_workflow_count prints `none` | `count:<N>` | `notrun:no merge base` (CE_B_WF). contrib_merge_base prints the merge base sha, or nothing with rc 1.
#   The EXIT, INT and TERM traps are _ce_workdir's (the verb and the selftest both start there); contrib_scan registers its scan dir in _ce_sd for them.
# T1d builds: contrib_evidence_write <owner/repo> <pr> <file> (design 1.4) and the writer cells WR1-WR11, WR13, WR14 (WR12 is owed by P8's build).
#   It GETs the PR body, puts the block <file> in place of the kit region (or appends it), and writes with one `$CE_GH_FN pr edit <pr> -R <owner/repo> --body-file <tmp>`.
#   rc 0 = written, or nothing to write · 2 = damaged markers, over the size limit, a bad argument, jq missing, or the forge failed · 3 = the body changed twice. Reasons go to stderr.
# T1e part 2 builds: contrib_block_head <body file> (the block's 40-hex head: rc 0 and the sha; rc 1 no block; rc 2 damaged markers, or a region with no usable head field)
#   and contrib_check_block <n> (design 1.1 `--check` steps 1-6). The check runs after the verb's prelude, in a subshell, read-only: GETs only, no git write. Stdout answers:
#   `no kit block` | `damaged markers` | `stale: block head <a>, PR head <b>` (all rc 1, nothing else printed) | `matches` (rc 0) | `disagrees: <fields>` (rc 1), the last two
#   followed by `team CI now <v>; block said <v> at <UTC>` and `checked against trunk <short sha> and the local records`. rc 2 (stderr) = a refusal or a failed read.
#   The compared fields: class, loop-state, review-lane, ceremony-binding (E3: its not-run-legs count K is part of the line), secret scan, workflow files (E2), and the
#   three record hashes (`design record`, `plan record`, `review record`); the GO and ready GO lines are claims (see _ce_cb_go and _ce_cb_rgo). The head is not compared:
#   the stale step has already made it equal to the PR head the fresh render is made at.
#   [ASSUMED, plan A8, A9 and risk R2; P4b-1 is built but not landed and P8 is not built, so the A8 and A9 record shapes stay assumed fixtures until P4b-1 lands (the re-pin is carded)] a GO record is a git NOTE under refs/notes/promotions on the commit it names (the shape
#   promotion-verify.sh record writes), in blank-line-separated records of lines `gate: <g>` and `scope: <s>`; `design GO on <sha>` needs a `gate: design` record on <sha>;
#   a ready GO needs exactly one `gate: ready` record with `scope: PR-<n>` on its sha; `ready-go: always` is read from `<repo-root>/contrib.conf` (<repo-root> =
#   <home>/.sparkwright/repos/github.com/<owner>/<repo>, plan A10): no file or no `ready-go:` line or `ready-go: class` is the class rule, anything else is read as always.
#   PR template note: a PULL_REQUEST_TEMPLATE/ directory holding exactly one file is used as the template (contrib_template), although the forge does not apply a directory template by default.
#   The records lines are `none` in the fresh render until P4b wires in (see _ce_vb_fill), so a block carrying a record hash reads `disagrees: <name> record`.
# THE RENDERER'S INTERFACE (contrib_render_block takes no arguments; it reads these variables, an unset one reads as empty; it does no I/O but printing):
#   CE_B_STATUS draft|ready|rerender   CE_B_STATUS_UTC <UTC>   CE_B_HEAD <40-hex>   CE_B_PRHEAD same|none|<40-hex>   CE_B_KIT <version>
#   CE_B_CLASS ordinary|sensitive|control-plane|notrun:<reason>   CE_B_CLASS_RC <int>
#   CE_B_LS, CE_B_RL, CE_B_CB (the three gates): pass:0[:<K legs not run>] | fail:<rc> | notrun:<reason>
#   CE_B_SCAN clean|findings:<N>|notrun:<reason>   CE_B_ALLOW <K lines marked gitleaks:allow>   CE_B_WF none|count:<N>|notrun:<reason>
#   CE_B_CI green|notrun|refuse|pending|nocheck|nopr|unknown   CE_B_CI_NAMES <the team's check names>   CE_B_CI_UTC <UTC>
#   CE_B_REC_DESIGN, CE_B_REC_PLAN, CE_B_REC_REVIEW: <64 lowercase hex> | none   CE_B_GO_DESIGN <7-40 hex> | none
#   CE_B_GO_READY on:<sha>|notreq|nonedraft|older:<sha>|needed   CE_B_RUN_UTC <UTC>   CE_B_EOL lf|crlf (default lf)
#   A value outside its closed vocabulary renders `not run (<reason>)` with a reason from the design's closed list, or the weakest honest line;
#   it is never copied. A bad CE_B_HEAD or CE_B_PRHEAD prints nothing and returns 2 (there is no honest block without them).
# What it changes: sourced, nothing but function definitions and the CE_* seam variables. Executed, the selftest writes only inside its own mktemp
#   dir (removed on exit), except that cell S14 lets one scan dir be made and removed under /tmp with TMPDIR unset, and cell O3g makes and removes one empty
#   directory under /tmp (a second writer outside the selftest dir). The finished verb will write nothing in
#   the clone, the outbox, the PR or the ledger, except the scan's private report under $TMPDIR and the writer's one `gh pr edit`, which only P8's `ready`
#   and Gap 4's `refresh` reach.
# Guardrails: no file name, path, home directory, gate output or scan finding text ever enters the block (closed vocabulary; hashes and counts only);
#   every value is rendered safe (control, bidi, format and separator code points stripped; a line is capped at 200 characters);
#   no seam is read from the environment; each mutant is a sed over a copy at a line tagged with its MUT- name, and the run fails unless it is killed.
# HONEST CEILING: gitleaks finds known secret patterns only; the status line, the records and GO lines and the workflow-files "applied by the person"
#   are attested text, not proof; the selftest proves the renderer's shape and vocabulary, not that a gate told the truth.
# POSIX sh, dash-clean. The byte work runs under LC_ALL=C with printf octal escapes (never \u).

# ---- the function scrub (M3): the FIRST executable lines of the file, run only when the file is executed (not sourced) ----
# Inherited exported shell functions (`BASH_FUNC_<name>%%` environment entries) could replace any command the script runs, so before anything else the script reads the
#   environment with the absolute /usr/bin/env and, when any such name is there and CE_FN_SCRUBBED is not set, re-execs itself once, with its original arguments, under
#   `/usr/bin/env -u <name> ... CE_FN_SCRUBBED=1`. A POSIX `unset` cannot name them (the `%%`). With the marker already set and a name still present it refuses (rc 2): it never loops.
#   No eval: the argument list is built with `set --`. Before the scrub only special builtins, `case`, parameter expansion and absolute paths are used; the regular builtins
#   are unset as functions first. The re-exec target is $0 (the cwd is kept by exec). On the pass that finds no name, CE_FN_SCRUBBED is unset again, so it never leaks to children.
#   A body line of a multi-line function value may itself begin with BASH_FUNC_: that only adds an extra `-u` of a name that does not exist. But an exported VARIABLE whose
#   value holds a line starting `BASH_FUNC_` survives the re-exec (it is not a function), so the second pass REFUSES with rc 2 (fails closed; it is not harmless).
#   A missing /usr/bin/env is a refusal too (rc 2, `evidence: /usr/bin/env is missing; the function scrub cannot run`): the scrub cannot run, so the script does not go on.
#   SUPPORTED ENTRY FORMS: /bin/sh and sh only (bash in POSIX mode, or dash). Under a non-POSIX `bash contrib-evidence.sh`, an exported function named after a special
#   builtin (unset, exec, set) could run before the scrub; that form is not supported.
# contrib_fnscrub "$@" is the CONTRACT for a verb that SOURCES this file (P8's ready, Gap 4's refresh): its first command is `. scripts/contrib-evidence.sh`, and its next is
#   `contrib_fnscrub "$@"`, before it sources anything else and before any other command
#   (the executed-file line below does not fire when the file is sourced). It re-execs the sourcing verb ($0) with its arguments.
#   Under dash an imported BASH_FUNC_ entry cannot be unset in-process, which is why the scrub re-execs under `/usr/bin/env -u`. A sourcing verb gets the scrub only by
#   calling `contrib_fnscrub "$@"` right after it sources this file.
contrib_fnscrub() {
  unset -f printf read command pwd cd test '[' echo true false trap umask wait kill getopts type hash ulimit alias 2> /dev/null
  _fs_nl='
'
  if [ -x /usr/bin/env ]; then :; else printf 'evidence: /usr/bin/env is missing; the function scrub cannot run\n' >&2; exit 2; fi
  _fs_names=$(/usr/bin/env 2> /dev/null | while IFS= read -r _fs_l; do case $_fs_l in (BASH_FUNC_*) printf '%s\n' "${_fs_l%%=*}" ;; esac; done)
  case $_fs_names in '') unset CE_FN_SCRUBBED; return 0 ;; esac
  case ${CE_FN_SCRUBBED-} in '') ;; *) printf 'evidence: an exported shell function survived the scrub\n' >&2; exit 2 ;; esac
  set -- /bin/sh "$0" "$@"
  set -- CE_FN_SCRUBBED=1 "$@"
  _fs_rest=$_fs_names
  while :; do
    case $_fs_rest in '') break ;; esac
    case $_fs_rest in
      *"$_fs_nl"*) _fs_n=${_fs_rest%%"$_fs_nl"*}; _fs_rest=${_fs_rest#*"$_fs_nl"} ;;
      *) _fs_n=$_fs_rest; _fs_rest='' ;;
    esac
    case $_fs_n in '') ;; *) set -- -u "$_fs_n" "$@" ;; esac
  done
  exec /usr/bin/env "$@"
}
case "${0##*/}" in contrib-evidence.sh) contrib_fnscrub "$@" ;; esac

# ---- test seams (plan T1: plain assignments, reassigned only inside selftest(); nothing is read from the environment) ----
CE_GH_FN=gh                   # the forge reader; GET-only, plus the writer's one `pr edit`
CE_GITLEAKS=''                # the realpath of `command -v gitleaks`: _ce_gl_init collects the `command -v` result, contrib_harden resolves it after it resets PATH (F5)
CE_LEDGER=''                  # <home>/.sparkwright/clones/<key>/pushed, derived by T1b
CE_NOW_FN=_ce_now             # epoch seconds
KIT_MODE_FN=kit_mode          # the P3a mode reader
CE_GATE_FN=_ce_gate_real      # runs the real gate scripts (T1e)
CE_HOME=''                    # home from the account database; the verb derives it when empty (_ce_home)
CE_REPO_ROOT=''               # the per-repo root (plan A10, assumed); --check derives it from the home when empty
CE_RCOUNT_FILE=''             # selftest only: --check appends one line per fresh render here (cell K2); empty in a real run
CE_TEMP_ROOTS='/tmp /private/tmp /var/folders /private/var/folders'   # the temp roots a tool directory may not sit under; $TMPDIR is always one too (O3)
CE_SYS_PATH='/usr/bin:/bin:/usr/sbin:/sbin'   # the PATH contrib_harden sets; a test seam (the git-not-found cell points it at an empty directory)
CE_HD_STOP=''                 # selftest only: the ancestor at which the binary-directory parent walk stops (empty = the root)
CE_SELF=''                    # this file's path, set by main for the mutant runner
_ce_nl='
'

_ce_now() { date -u +%s; }

# ---- small validators ----
# _ce_isint <v>: a canonical non-negative integer of at most 6 digits (no sign, no leading zero).
_ce_isint() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  case "$1" in 0?*) return 1 ;; esac
  [ "${#1}" -le 6 ]
}
# _ce_ishex <v> <min> <max>: lowercase hex of that length range.
_ce_ishex() {
  case "$1" in ''|*[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" -ge "$2" ] && [ "${#1}" -le "$3" ]
}
# _ce_utc <v>: the value when it is exactly YYYY-MM-DDTHH:MM:SSZ, else `unknown time`.
_ce_utc() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) printf '%s' "$1" ;;
    *) printf 'unknown time' ;;
  esac
}
# _ce_reason_ok <reason>: a member of the design's closed not-run reason list (§2).
_ce_reason_ok() {
  case "$1" in
    "not applicable to class"|mode|"no PR yet"|"tool missing"|"gitleaks missing"|"gitleaks version"|"scan policy extends a path"|"no merge base"|"head not in clone"|"unknown state") return 0 ;;
    "error rc "*) _ce_isint "${1#error rc }"; return $? ;;
    "scan error rc "*) _ce_isint "${1#scan error rc }"; return $? ;;
  esac
  return 1
}
_ce_notrun_fb() { printf 'not run (%s)' "$1"; }
# _ce_notrun <reason> <fallback>: `not run (<reason>)` when the reason is in the closed list, else the fallback (itself a member).
_ce_notrun() {
  if _ce_reason_ok "$1"; then _ce_notrun_fb "$1"; else _ce_notrun_fb "$2"; fi
}

# ---- safe render ----
# _ce_filter: stdin to stdout, per line. Strips the C0 and C1 control bytes, U+2028-2029, and (Designer ruling relayed by lane A, 2026-12-09) Unicode 16.0
#   Default_Ignorable_Code_Point minus U+00AD, plus U+FFF9-FFFB: U+034F, U+061C, U+115F-1160, U+17B4-17B5, U+180B-180F, U+200B-200F, U+202A-202E, U+2060-206F, U+3164,
#   U+FE00-FE0F, U+FEFF, U+FFA0, U+FFF0-FFFB, U+1BCA0-1BCA3, U+1D173-1D17A and U+E0000-E0FFF (as UTF-8 byte sequences, under LC_ALL=C), repeating to a fixed point so a sequence nested inside another cannot survive, then caps
#   each line at 200 characters (200 bytes, then a trailing partial UTF-8 sequence is dropped, so never more than 200 characters).
_ce_filter() {
  (
    LC_ALL=C
    export LC_ALL
    _f_c1=$(printf '\302[\200-\237]')
    _f_p1=$(printf '\330\234')
    _f_p2=$(printf '\342\200[\213-\217\250-\256]')   # MUT-BIDI
    _f_p3=$(printf '\342\201[\240-\257]')              # U+2060-206F: E2 81 A0 .. E2 81 AF
    _f_p4=$(printf '\357\273\277')                     # U+FEFF: EF BB BF
    _f_p5=$(printf '\363\240[\200-\277][\200-\277]')   # U+E0000-E0FFF (tags, variation selectors supplement, the rest): F3 A0 80 80 .. F3 A0 BF BF
    _f_p8=$(printf '\357\270[\200-\217]')              # U+FE00-FE0F variation selectors: EF B8 80 .. EF B8 8F
    _f_p9=$(printf '\341\240[\213-\217]')              # U+180B-180F mongolian free variation selectors and separator: E1 A0 8B .. E1 A0 8F
    _f_pa=$(printf '\357\277[\260-\273]')              # U+FFF0-FFFB (reserved ignorables and interlinear annotation): EF BF B0 .. EF BF BB
    _f_pb=$(printf '\341\205[\237\240]')               # U+115F and U+1160 hangul fillers: E1 85 9F, E1 85 A0
    _f_pc=$(printf '\343\205\244')                     # U+3164 hangul filler: E3 85 A4
    _f_pd=$(printf '\315\217')                         # U+034F combining grapheme joiner: CD 8F
    _f_pe=$(printf '\341\236[\264\265]')               # U+17B4-17B5 khmer inherent vowels: E1 9E B4, E1 9E B5
    _f_pf=$(printf '\357\276\240')                     # U+FFA0 halfwidth hangul filler: EF BE A0
    _f_pg=$(printf '\360\233\262[\240-\243]')          # U+1BCA0-1BCA3 shorthand format controls: F0 9B B2 A0 .. F0 9B B2 A3
    _f_ph=$(printf '\360\235\205[\263-\272]')          # U+1D173-1D17A musical symbol format controls: F0 9D 85 B3 .. F0 9D 85 BA
    _f_t1=$(printf '[\302-\337]$')
    _f_t2=$(printf '[\340-\357][\200-\277]\\{0,1\\}$')
    _f_t3=$(printf '[\360-\364][\200-\277]\\{0,2\\}$')
    _f_s=$(tr '\t\r' '  ' | tr -d '\000-\011\013-\037\177' | cut -c1-4096)
    while :; do
      _f_n=$(printf '%s\n' "$_f_s" | sed -e "s/$_f_c1//g" -e "s/$_f_p1//g" -e "s/$_f_p2//g" -e "s/$_f_p3//g" -e "s/$_f_p4//g" -e "s/$_f_p5//g" -e "s/$_f_p8//g" -e "s/$_f_p9//g" -e "s/$_f_pa//g" -e "s/$_f_pb//g" -e "s/$_f_pc//g" -e "s/$_f_pd//g" -e "s/$_f_pe//g" -e "s/$_f_pf//g" -e "s/$_f_pg//g" -e "s/$_f_ph//g")
      [ "$_f_n" = "$_f_s" ] && break
      _f_s=$_f_n
    done
    printf '%s\n' "$_f_s" | cut -c1-200 | sed -e "s/$_f_t1//" -e "s/$_f_t2//" -e "s/$_f_t3//"   # MUT-CAP
  )
}
# contrib_safe <text>: one line, safe to show. Newlines, tabs and CRs become spaces first.
contrib_safe() { printf '%s' "$1" | LC_ALL=C tr '\n' ' ' | _ce_filter; }

# ---- closed-vocabulary token renderers (each prints text, no newline) ----
_ce_status_text() {   # <kind> <utc>
  _st_u=$(_ce_utc "$2")
  case "$1" in
    ready) printf 'written by sparkwright ready at %s' "$_st_u" ;;
    rerender) printf 're-rendered after ready at %s' "$_st_u" ;;
    *) printf 'draft copy: not re-verified, rendered %s' "$_st_u" ;;
  esac
}
_ce_kit_text() {   # <version>
  case "$1" in ''|*[!A-Za-z0-9._+-]*) printf 'unknown' ;; *) printf '%s' "$1" ;; esac
}
_ce_class_text() {   # <class token> <rc>
  _cl_ok=0
  case "$1" in ordinary|sensitive|control-plane) _cl_ok=1 ;; esac   # MUT-CLASS
  if [ "$_cl_ok" = 1 ] && _ce_isint "$2"; then
    printf '%s, derived by promotion-readiness --class (rc %s)' "$1" "$2"
    return 0
  fi
  case "$1" in notrun:*) _ce_notrun "${1#notrun:}" "error rc 2" ;; *) _ce_notrun_fb "error rc 2" ;; esac
}
_ce_gate_pass() {   # <rc>[:<K>]  (E3: a pass with K > 0 not-run legs says so; K is a count only)
  _gp_rc=${1%%:*}
  _gp_k=0
  case "$1" in *:*) _gp_k=${1#*:} ;; esac
  if [ "$_gp_rc" = 0 ] && _ce_isint "$_gp_k"; then
    _gp_sfx=''
    [ "$_gp_k" -gt 0 ] && _gp_sfx=" ($_gp_k legs not run)"   # MUT-E3BARE
    printf 'pass, rc 0%s' "$_gp_sfx"
  else
    _ce_notrun_fb "error rc 2"
  fi
}
_ce_gate_text() {   # <gate token>
  case "$1" in
    pass:*) _ce_gate_pass "${1#pass:}" ;;
    fail:*)
      if _ce_isint "${1#fail:}" && [ "${1#fail:}" != 0 ]; then printf 'fail, rc %s' "${1#fail:}"; else _ce_notrun_fb "error rc 2"; fi ;;
    notrun:*) _ce_notrun "${1#notrun:}" "error rc 2" ;;
    *) _ce_notrun_fb "error rc 2" ;;
  esac
}
_ce_scan_text() {   # <scan token> <allow count>
  _sc_ran=0
  case "$1" in
    clean) printf 'clean'; _sc_ran=1 ;;
    findings:*)
      if _ce_isint "${1#findings:}"; then printf '%s findings' "${1#findings:}"; _sc_ran=1
      else _ce_notrun_fb "scan error rc 2"; fi ;;
    notrun:*) _ce_notrun "${1#notrun:}" "scan error rc 2" ;;
    *) _ce_notrun_fb "scan error rc 2" ;;
  esac
  if [ "$_sc_ran" = 1 ] && _ce_isint "$2"; then printf ', %s lines marked gitleaks:allow' "$2"; fi
}
_ce_wf_text() {   # <workflow token>  (E2: a count only, never a path)
  case "$1" in
    none|count:0) printf 'none' ;;
    count:*)
      if _ce_isint "${1#count:}"; then printf '%s changed, applied by the person (attested)' "${1#count:}"; else _ce_notrun_fb "error rc 2"; fi ;;
    notrun:*) _ce_notrun "${1#notrun:}" "error rc 2" ;;
    *) _ce_notrun_fb "error rc 2" ;;
  esac
}
_ce_ci_text() {   # <kind> <names> <utc>
  _ci_n=$(contrib_safe "$2")
  case "$1" in
    green) printf 'green' ;;
    notrun|refuse) printf '%s%s' "$1" "${_ci_n:+ $_ci_n}" ;;
    pending) printf 'pending%s' "${_ci_n:+ $_ci_n}" ;;
    nocheck) printf 'no check reported as of %s' "$3" ;;
    nopr) printf 'no PR yet' ;;
    unknown) _ce_notrun_fb "unknown state" ;;
    *) _ce_notrun_fb "error rc 2" ;;
  esac
}
_ce_rec_text() {   # <64-hex | none>: a hash or none, never a file name
  if _ce_ishex "$1" 64 64; then printf 'sha256:%s' "$1"; else printf 'none'; fi   # MUT-RECNAME
}
_ce_go_text() {   # <7-40 hex | none>
  if _ce_ishex "$1" 7 40; then printf 'design GO on %s, attested, local' "$1"; else printf 'none'; fi
}
_ce_readygo_text() {   # <token>
  case "$1" in
    on:*) if _ce_ishex "${1#on:}" 7 40; then printf 'on %s, attested, local' "${1#on:}"; else printf 'none; GO needed since ready'; fi ;;
    older:*) if _ce_ishex "${1#older:}" 7 40; then printf 'on %s; head moved, GO not renewed' "${1#older:}"; else printf 'none; GO needed since ready'; fi ;;
    notreq) printf 'not required (ordinary)' ;;
    nonedraft) printf 'none (draft copy)' ;;
    *) printf 'none; GO needed since ready' ;;
  esac
}

# ---- the block renderer (design §2, byte for byte, plus E2's workflow-files line and attested addition, plus E3's gate line) ----
_ce_add() { _ce_rb="$_ce_rb$1$_ce_nl"; }
_ce_emit_block() {   # <lf|crlf>: filter the composed text once, then terminate each line
  printf '%s\n' "$_ce_rb" | _ce_filter | while IFS= read -r _eb_l; do
    if [ "$1" = crlf ]; then printf '%s\r\n' "$_eb_l"; else printf '%s\n' "$_eb_l"; fi
  done
}
contrib_render_block() {
  _rb_h=${CE_B_HEAD-}
  _ce_ishex "$_rb_h" 40 40 || return 2
  _rb_p=${CE_B_PRHEAD-}
  case "$_rb_p" in same|none) ;; *) _ce_ishex "$_rb_p" 40 40 || return 2 ;; esac
  _rb_s=$(printf '%.12s' "$_rb_h")
  _rb_cu=$(_ce_utc "${CE_B_CI_UTC-}")
  _ind="    "   # MUT-INDENT
  _ce_rb=''
  _ce_add '<!-- kit-evidence:begin -->'
  _ce_add "<details><summary>kit evidence for $_rb_s</summary>"
  _ce_add ''
  _ce_add "${_ind}kit evidence (author's attestation)"
  _ce_add "${_ind}status: $(_ce_status_text "${CE_B_STATUS-}" "${CE_B_STATUS_UTC-}")"
  _ce_add "${_ind}valid for head $_rb_s only; stale if the PR head differs"
  _ce_add "${_ind}head: $_rb_h   PR head: $_rb_p   mode: contributor   kit: $(_ce_kit_text "${CE_B_KIT-}")"
  _ce_add "${_ind}class: $(_ce_class_text "${CE_B_CLASS-}" "${CE_B_CLASS_RC-}")"
  _ce_add "${_ind}gates:"
  _ce_add "${_ind}  loop-state: $(_ce_gate_text "${CE_B_LS-}")"
  _ce_add "${_ind}  review-lane: $(_ce_gate_text "${CE_B_RL-}")"
  _ce_add "${_ind}  ceremony-binding: $(_ce_gate_text "${CE_B_CB-}")"
  _ce_add "${_ind}  secret scan (in the team clone): $(_ce_scan_text "${CE_B_SCAN-}" "${CE_B_ALLOW-}")"
  _ce_add "${_ind}workflow files: $(_ce_wf_text "${CE_B_WF-}")"
  _ce_add "${_ind}team CI (read from the forge at $_rb_cu): $(_ce_ci_text "${CE_B_CI-}" "${CE_B_CI_NAMES-}" "$_rb_cu")"
  _ce_add "${_ind}records (attested, local; hashes only):"
  _ce_add "${_ind}  design: $(_ce_rec_text "${CE_B_REC_DESIGN-}")"
  _ce_add "${_ind}  plan: $(_ce_rec_text "${CE_B_REC_PLAN-}")"
  _ce_add "${_ind}  review: $(_ce_rec_text "${CE_B_REC_REVIEW-}")"
  _ce_add "${_ind}GO: $(_ce_go_text "${CE_B_GO_DESIGN-}")"
  _ce_add "${_ind}ready GO: $(_ce_readygo_text "${CE_B_GO_READY-}")"
  _ce_add "${_ind}measured: the gate and scan lines, run by the kit at $(_ce_utc "${CE_B_RUN_UTC-}")"
  _ce_add "${_ind}read from the forge: the team CI line"
  _ce_add "${_ind}attested: the records and GO lines, the workflow files line, and this block as a whole"
  _ce_add ''
  _ce_add '</details>'
  _ce_add '<!-- kit-evidence:end -->'
  _ce_emit_block "${CE_B_EOL-lf}"
}

# ---- team CI reader (T1b; design 1.3) ----
CE_CI_SETTLE_S=120   # [E] seconds a confirmed push must have aged before `nocheck` may be said; a guess, not measured (design 9)
CE_CI_CAP=1000       # [E] most check runs, and most status contexts, read before `unknown many-checks`; ten pages of 100; a bound, not measured

# _ce_epoch_utc <epoch>: YYYY-MM-DDTHH:MM:SSZ by integer arithmetic (no date flags, so no GNU/BSD split).
_ce_epoch_utc() {
  _eu_z=$(($1 / 86400 + 719468))
  _eu_era=$((_eu_z / 146097))
  _eu_doe=$((_eu_z - _eu_era * 146097))
  _eu_yoe=$(( (_eu_doe - _eu_doe / 1460 + _eu_doe / 36524 - _eu_doe / 146096) / 365 ))
  _eu_doy=$((_eu_doe - (365 * _eu_yoe + _eu_yoe / 4 - _eu_yoe / 100)))
  _eu_mp=$(( (5 * _eu_doy + 2) / 153 ))
  _eu_d=$((_eu_doy - (153 * _eu_mp + 2) / 5 + 1))
  _eu_y=$((_eu_yoe + _eu_era * 400))
  if [ "$_eu_mp" -lt 10 ]; then _eu_m=$((_eu_mp + 3)); else _eu_m=$((_eu_mp - 9)); fi
  [ "$_eu_m" -le 2 ] && _eu_y=$((_eu_y + 1))
  _eu_s=$(($1 % 86400))
  printf '%04d-%02d-%02dT%02d:%02d:%02dZ' "$_eu_y" "$_eu_m" "$_eu_d" $((_eu_s / 3600)) $((_eu_s % 3600 / 60)) $((_eu_s % 60))
}
# _ce_ci_class <run|status> <raw state>: sets _cs_cl by the design's 1.3 table. Anything not listed is unknown, never green.
_ce_ci_class() {
  case "$1:$2" in
    run:success|status:success) _cs_cl=green ;;
    run:failure|run:timed_out|run:cancelled|run:action_required|run:startup_failure|run:stale|status:failure|status:error) _cs_cl=refuse ;;
    run:queued|run:in_progress|run:waiting|run:requested|run:pending|status:pending) _cs_cl=pending ;;
    run:neutral|run:skipped) _cs_cl=notrun ;;   # MUT-SKIPPED
    *) _cs_cl=unknown ;;   # MUT-UNKNOWN
  esac
}
# _ce_ci_ledger_epoch <ledger> <sha>: prints the newest epoch of a `confirmed` line for the sha (A7: confirmed <remote-id> <ref> <sha> <call-key> <epoch>), else 0.
_ce_ci_ledger_epoch() {
  _le_best=0
  if [ -n "$1" ] && [ -r "$1" ]; then
    while read -r _le_k _le_rid _le_ref _le_sha _le_ck _le_ep _le_x; do
      [ "$_le_k" = confirmed ] && [ "$_le_sha" = "$2" ] || continue
      case "$_le_ep" in ''|*[!0-9]*|0?*) continue ;; esac
      [ "${#_le_ep}" -le 12 ] || continue
      [ "$_le_ep" -gt "$_le_best" ] && _le_best=$_le_ep
    done < "$1"
  fi
  printf '%s' "$_le_best"
}
# _ce_ci_fail <rc of _ce_ci_pages>: the verdict for a read that could not finish.
_ce_ci_fail() {
  case "$1" in 3) printf 'unknown many-checks\n' ;; *) printf 'unknown read-failed\n' ;; esac
}
# _ce_ci_pages <path with its query> <jq program> <out file> <max pages>: GET page 1.. through $CE_GH_FN (GET only), append each page's program output to <out>.
#   rc 0 all items read; 3 more than CE_CI_CAP items, or pages left unread; 4 a read, a parse or the paging failed.
_ce_ci_pages() {
  _pg_n=1
  _pg_prev=-1
  : > "$3"
  while [ "$_pg_n" -le "$4" ]; do
    # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
    $CE_GH_FN api "$1&page=$_pg_n" > "$_cs_d/page" 2> /dev/null || return 4
    _pg_tot=$(jq -r '.total_count | if type == "number" then floor else "x" end' "$_cs_d/page" 2> /dev/null) || return 4
    case "$_pg_tot" in ''|*[!0-9]*) return 4 ;; esac
    [ "${#_pg_tot}" -le 9 ] || return 3
    [ "$_pg_tot" -le "$CE_CI_CAP" ] || return 3
    jq -r "$2" "$_cs_d/page" >> "$3" 2> /dev/null || return 4
    _pg_got=$(( $(wc -l < "$3") ))
    [ "$_pg_got" -ge "$_pg_tot" ] && return 0
    [ "$_pg_got" -gt "$_pg_prev" ] || return 4
    _pg_prev=$_pg_got
    _pg_n=$((_pg_n + 1))
  done
  return 3
}
# _ce_ci_progs: the jq programs. Every free-text field becomes one whitespace-free token; a state is cut to a safe alphabet before it is classified.
#   Only a status context's own `state` is read; the response's top-level `state` is never mapped (it says pending when there are no contexts).
_ce_ci_progs() {
  _cs_defs='def st: tostring | gsub("[^A-Za-z0-9_.:-]"; "?") | if . == "" then "-" else . end; def nm: tostring | gsub("\\s"; "_") | if . == "" then "-" else . end;'
  _cs_ri='(.check_runs // [])[]'
  _cs_si='(.statuses // [])[]'   # MUT-TOPSTATE
  _cs_xi='(.check_suites // [])[]'
  _cs_rbody='| ["run", ((if .status == "completed" then (.conclusion // "unreported") else (.status // "unreported") end) | st), ((.name // "unnamed") | nm)] | join(" ")'
  _cs_sbody='| ["status", ((.state // "unreported") | st), ((.context // "unnamed") | nm)] | join(" ")'
  _cs_xbody='| [((.status // "unreported") | st), ((.latest_check_runs_count | if type == "number" then floor else -1 end) | tostring), ((.app.slug // .app.name // "unnamed") | nm)] | join(" ")'
}
# _ce_ci_judge <entries file: kind state name>: classify, print one safe detail line per entry, then the one verdict line.
#   Precedence: any refusal; then unknown; then pending; then green (not-run names noted) or notrun when nothing is green.
_ce_ci_judge() {
  while read -r _cs_k _cs_s _cs_n; do
    [ -n "$_cs_k" ] || continue
    _ce_ci_class "$_cs_k" "$_cs_s"
    printf '%s %s %s %s\n' "$_cs_k" "$_cs_cl" "$_cs_s" "$_cs_n"
  done < "$1" > "$_cs_d/cls"
  _ce_filter < "$_cs_d/cls" > "$_cs_d/safe"
  _cs_ref=''; _cs_unk=''; _cs_pen=''; _cs_nrn=''; _cs_grn=0
  while read -r _cs_k _cs_c _cs_s _cs_n; do
    [ -n "$_cs_k" ] || continue
    [ -n "$_cs_n" ] || _cs_n=-
    printf '%s %s %s %s\n' "$_cs_k" "$_cs_c" "$_cs_s" "$_cs_n"
    case "$_cs_c" in
      green) _cs_grn=$((_cs_grn + 1)) ;;
      refuse) _cs_ref="$_cs_ref $_cs_n" ;;
      pending) _cs_pen="$_cs_pen $_cs_n" ;;
      notrun) _cs_nrn="$_cs_nrn $_cs_n" ;;
      *) [ -n "$_cs_unk" ] || _cs_unk=$_cs_s ;;
    esac
  done < "$_cs_d/safe"
  if [ -n "$_cs_ref" ]; then printf 'refuse%s\n'  "$_cs_ref"
  elif [ -n "$_cs_unk" ]; then printf 'unknown %s\n' "$_cs_unk"
  elif [ -n "$_cs_pen" ]; then printf 'pending%s\n' "$_cs_pen"
  elif [ "$_cs_grn" -gt 0 ]; then
    [ -z "$_cs_nrn" ] || printf 'note not-run:%s\n' "$_cs_nrn"
    printf 'green\n'
  else printf 'notrun%s\n' "$_cs_nrn"
  fi
}
# _ce_ci_none <owner/repo> <sha>: nothing was reported. `none <UTC>` only when the head has a confirmed ledger entry at least CE_CI_SETTLE_S old and no
#   check suite that has check runs (latest_check_runs_count not 0) is still queued or running; a queued suite with 0 runs (another app's) never blocks.
#   Otherwise `pending`, naming the suites; with no confirmed entry, `pending no-confirmed-push`.
_ce_ci_none() {
  _cs_ep=$(_ce_ci_ledger_epoch "$CE_LEDGER" "$2")
  if [ "$_cs_ep" -eq 0 ]; then printf 'pending no-confirmed-push\n'; return 0; fi   # MUT-NOLEDGER
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  _cs_now=$($CE_NOW_FN 2> /dev/null)
  case "$_cs_now" in ''|*[!0-9]*) printf 'unknown clock\n'; return 0 ;; esac
  _ce_ci_pages "repos/$1/commits/$2/check-suites?per_page=100" "$_cs_defs $_cs_xi $_cs_xbody" "$_cs_d/suites" "$_cs_rmax" || { _ce_ci_fail "$?"; return 0; }
  _ce_filter < "$_cs_d/suites" > "$_cs_d/suites.safe"
  _cs_busy=''; _cs_queued=''
  while read -r _cs_st _cs_ct _cs_nm; do
    case "$_cs_st" in ''|completed) continue ;; esac
    [ -n "$_cs_nm" ] || _cs_nm=-
    _cs_queued="$_cs_queued $_cs_nm"
    [ "$_cs_ct" = 0 ] || _cs_busy="$_cs_busy $_cs_nm"
  done < "$_cs_d/suites.safe"
  if [ $((_cs_now - _cs_ep)) -lt "$CE_CI_SETTLE_S" ]; then printf 'pending%s\n' "$_cs_queued"; return 0; fi
  if [ -n "$_cs_busy" ]; then printf 'pending%s\n' "$_cs_busy"; return 0; fi
  printf 'none %s\n' "$(_ce_epoch_utc "$_cs_now")"
}
# _ce_ci_core <owner/repo> <sha>: the reads (literal repos/<owner>/<repo>/commits/<sha>/ paths) and the verdict.
_ce_ci_core() {
  _cs_u="repos/$1/commits/$2"
  _cs_rp='check-runs?filter=latest&per_page=100'   # MUT-LATEST
  _cs_rmax=$((CE_CI_CAP / 100))
  _cs_stmax=10   # MUT-NOPAGE
  _ce_ci_pages "$_cs_u/$_cs_rp" "$_cs_defs $_cs_ri $_cs_rbody" "$_cs_d/ent.r" "$_cs_rmax" || { _ce_ci_fail "$?"; return 0; }
  _ce_ci_pages "$_cs_u/status?per_page=100" "$_cs_defs $_cs_si $_cs_sbody" "$_cs_d/ent.s" "$_cs_stmax" || { _ce_ci_fail "$?"; return 0; }
  cat "$_cs_d/ent.r" "$_cs_d/ent.s" > "$_cs_d/ent"
  if [ -s "$_cs_d/ent" ]; then _ce_ci_judge "$_cs_d/ent"; else _ce_ci_none "$1" "$2"; fi
  return 0
}
_ce_ci_bad() { printf 'contrib-evidence: contrib_ci_state: bad argument\n' >&2; }
# contrib_ci_state <owner/repo> <pr> <sha>: design 1.3. The sha is the gates' head. <pr> is part of the contract and is not read (the reads are by sha).
contrib_ci_state() {
  case "${1-}" in
    ''|*[!A-Za-z0-9._/-]*|*/*/*|/*|*/|.|..|./*|../*|*/.|*/..) _ce_ci_bad; return 2 ;;
    */*) ;;
    *) _ce_ci_bad; return 2 ;;
  esac
  _ce_ishex "${3-}" 40 40 || { _ce_ci_bad; return 2; }
  command -v jq > /dev/null 2>&1 || { printf 'contrib-evidence: contrib_ci_state: jq is not installed\n' >&2; return 2; }
  _cs_d=$(mktemp -d "${TMPDIR:-/tmp}/contrib-ci.XXXXXX") || return 2
  _ce_csp=$_cs_d   # F9: _ce_exit removes it when a signal ends the run
  _ce_ci_progs
  _ce_ci_core "$1" "$3"
  _cs_rc=$?
  rm -rf "$_cs_d"
  _ce_csp=''
  return "$_cs_rc"
}

# ---- secret scan and workflow-files count (T1c; design 1.5, errata E1 and E2, plan errata PE2 and PE3) ----
# Facts measured on gitleaks v8.24.3 [M, the conductor] that this code is built on, each pinned by a cell:
#   `gitleaks version` prints exactly 8.24.3 (S12).
#   `gitleaks git --no-banner --redact --exit-code 1 --config <f> --gitleaks-ignore-path <f> --log-opts=<opts> --report-format json --report-path <f> <bare.git>`
#   works on a `git clone --bare --shared` copy. A finding gives rc 1 and a report; a clean scan gives rc 0 and a report of `[]`; a malformed config
#   gives rc 1 and NO report. So the verdict reads the rc and the report together (S18, S26).
#   With no --config, gitleaks reads GITLEAKS_CONFIG and GITLEAKS_CONFIG_TOML and never the cwd's .gitleaks.toml; --config wins over the env. So both are
#   unset and --config is always passed (S16). Passing the config only when the base ref has one would change nothing, because the env is unset, so that
#   mutant is EQUIVALENT (plan MU15) and has no tag here.
#   `[extend] path` resolves against the cwd, the scan dir (S7). An inline gitleaks:allow suppresses a finding (S17). With --redact no planted byte reaches
#   stdout, stderr or the report (S1, S21). Under the default umask the report is mode 0644, so the umask 077 subshell is what makes S21's 0600.
CE_GL_VER=8.24.3
_ce_sd=''        # the run's scan dir; _ce_exit and _ce_sig (the traps _ce_workdir installs) clean it
_ce_sd_keep=0    # 1 only while a findings report must outlive the run
_ce_gl_pid=''    # the running gitleaks, for the TERM trap
_ce_gl_raw=''    # what `command -v gitleaks` named, collected by _ce_gl_init; contrib_harden resolves it after the PATH reset
_ce_wfp=''       # the workflow-count temp file while it exists (F9; _ce_exit removes it)
_ce_csp=''       # the team-CI temp dir while it exists (F9; _ce_exit removes it)
_ce_cr=$(printf '\r')

# _ce_gl_resolve <path>: the realpath of the file <path> (what `command -v gitleaks` named) finally names, or nothing; a non-absolute path is refused. contrib_harden calls it AFTER
#   it resets PATH, so readlink, dirname and basename are the system ones, never the caller's (F5).
_ce_gl_resolve() {
  _gr_p=${1-}
  case "$_gr_p" in /*) ;; *) return 1 ;; esac
  _gr_n=0
  while [ -L "$_gr_p" ] && [ "$_gr_n" -lt 40 ]; do
    _gr_t=$(readlink "$_gr_p") || return 1
    case "$_gr_t" in /*) _gr_p=$_gr_t ;; *) _gr_p=$(dirname "$_gr_p")/$_gr_t ;; esac
    _gr_n=$((_gr_n + 1))
  done
  [ ! -L "$_gr_p" ] || return 1
  _gr_d=$(cd "$(dirname "$_gr_p")" 2> /dev/null && pwd -P) || return 1
  printf '%s/%s' "$_gr_d" "$(basename "$_gr_p")"
}
_ce_gl_init() { CE_GITLEAKS=''; _ce_gl_raw=$(command -v gitleaks 2> /dev/null) || _ce_gl_raw=''; }   # a builtin only: no external command runs on the caller's PATH

_ce_sha256() {
  if command -v sha256sum > /dev/null 2>&1; then sha256sum | cut -d' ' -f1
  elif command -v shasum > /dev/null 2>&1; then shasum -a 256 | cut -d' ' -f1
  else return 1
  fi
}
_ce_kmlib() { printf '%s/kit-mode-lib.sh' "$(dirname "${CE_SELF:-$0}")"; }
# _ce_kmload: P3a's library (kit_remote, kit_remote_url), sourced once, from beside this file.
_ce_kmload() {
  if command -v kit_remote > /dev/null 2>&1 && command -v kit_remote_url > /dev/null 2>&1; then return 0; fi
  _ce_kf=$(_ce_kmlib)
  [ -r "$_ce_kf" ] || return 1
  # shellcheck source=/dev/null
  . "$_ce_kf"
  command -v kit_remote_url > /dev/null 2>&1
}
# _ce_repo_key <tgt>: the sha256 (64 hex) of the team remote's push URL, as P3a's kit_remote_url reads it.
# swap for P4a-1's repo-key helper at catch-up
_ce_repo_key() {
  _ce_kmload || return 1
  _rk_r=$(kit_remote "$1" 2> /dev/null) || return 1
  _rk_u=$(kit_remote_url "$1" "$_rk_r" 2> /dev/null) || return 1
  _rk_h=$(printf '%s' "$_rk_u" | _ce_sha256) || return 1
  _ce_ishex "$_rk_h" 64 64 || return 1
  printf '%s' "$_rk_h"
}
# _ce_baseref <tgt> <base ref>: prints refs/remotes/<kit_remote>/<base ref>.
_ce_baseref() {
  _ce_kmload || return 1
  _br_r=$(kit_remote "$1" 2> /dev/null) || return 1
  [ -n "$_br_r" ] || return 1
  printf 'refs/remotes/%s/%s' "$_br_r" "$2"
}
# _ce_trunkref <tgt>: refs/remotes/<kit_remote>/<trunk>, the pinned trunk: the remote's HEAD branch as the clone knows it, else main, else master (each must name a commit);
#   rc 1 when there is none. The scan policy is read from here, never from the PR's base (F3).
_ce_trunkref() {
  _ce_kmload || return 1
  _tn_r=$(kit_remote "$1" 2> /dev/null) || return 1
  [ -n "$_tn_r" ] || return 1
  _tn_s=$(git -C "$1" symbolic-ref -q "refs/remotes/$_tn_r/HEAD" 2> /dev/null) || _tn_s=''
  case "$_tn_s" in
    "refs/remotes/$_tn_r/"?*) if git -C "$1" rev-parse -q --verify "$_tn_s^{commit}" > /dev/null 2>&1; then printf '%s' "$_tn_s"; return 0; fi ;;
  esac
  for _tn_c in main master; do
    if git -C "$1" rev-parse -q --verify "refs/remotes/$_tn_r/$_tn_c^{commit}" > /dev/null 2>&1; then printf 'refs/remotes/%s/%s' "$_tn_r" "$_tn_c"; return 0; fi
  done
  return 1
}
# contrib_merge_base <tgt> <base ref> <head sha>: prints the merge base of the head and the base ref's remote-tracking ref; rc 1 and nothing when there is none.
contrib_merge_base() {
  _ce_ishex "${3-}" 40 40 || return 1
  _mb_ref=$(_ce_baseref "${1-}" "${2-}") || return 1
  _mb_sha=$(git -C "$1" merge-base "$_mb_ref" "$3" 2> /dev/null) || return 1
  _ce_ishex "$_mb_sha" 40 40 || return 1
  printf '%s\n' "$_mb_sha"
}

# _ce_scan_clean: the whole scan dir is deleted, unless it holds a findings report that must outlive the run; then everything but report.json, config.toml and ignore
#   goes (the bare copy, a policy file the config extended to, anything else), so the kept dir holds no commit text (F1).
_ce_scan_clean() {
  if [ -n "${_ce_sd-}" ] && [ -d "$_ce_sd" ]; then
    if [ "${_ce_sd_keep-0}" = 1 ]; then
      for _sc_e in "$_ce_sd"/* "$_ce_sd"/.[!.]* "$_ce_sd"/..?*; do
        [ -e "$_sc_e" ] || [ -L "$_sc_e" ] || continue
        case "${_sc_e##*/}" in report.json|config.toml|ignore) ;; *) rm -rf "$_sc_e" ;; esac
      done
    else
      rm -rf "$_ce_sd"
    fi
  fi
  _ce_sd=''
  _ce_sd_keep=0
}
# _ce_tmpclean: the scan dir and the two helper temp paths (F9). The --check subshell's EXIT trap is this; the run's EXIT trap adds the work dir.
_ce_tmpclean() {
  _ce_scan_clean
  [ -z "${_ce_wfp-}" ] || rm -f "$_ce_wfp"
  [ -z "${_ce_csp-}" ] || rm -rf "$_ce_csp"
}
_ce_exit() {
  _ce_tmpclean
  [ -z "${_ce_d-}" ] || rm -rf "$_ce_d"
}
_ce_sig() {
  [ -z "${_ce_gl_pid-}" ] || kill "$_ce_gl_pid" 2> /dev/null
  exit 130
}

# _ce_scan_extpath <toml file>: prints the first `[extend] path` (or `extend.path`) value, a quoted string; nothing when there is none.
_ce_scan_extpath() {
  _ep_in=0
  while IFS= read -r _ep_l || [ -n "$_ep_l" ]; do
    _ep_l=${_ep_l%"$_ce_cr"}
    _ep_l=${_ep_l#"${_ep_l%%[![:space:]]*}"}
    _ep_k=''
    case "$_ep_l" in
      '[extend]'|'[extend]'[[:space:]#]*) _ep_in=1; continue ;;
      '['*) _ep_in=0; continue ;;
      extend.path[[:space:]=]*) _ep_k=${_ep_l#extend.path} ;;
      path[[:space:]=]*) if [ "$_ep_in" = 1 ]; then _ep_k=${_ep_l#path}; fi ;;
    esac
    [ -n "$_ep_k" ] || continue
    _ep_k=${_ep_k#"${_ep_k%%[![:space:]]*}"}
    case "$_ep_k" in '='*) ;; *) continue ;; esac
    _ep_k=${_ep_k#=}
    _ep_k=${_ep_k#"${_ep_k%%[![:space:]]*}"}
    case "$_ep_k" in
      \"\"\"*|\'\'\'*) return 0 ;;   # a multi-line string is not a path this parser validates: nothing is printed, and _ce_scan_extok refuses the policy
      \"*) _ep_k=${_ep_k#\"}; printf '%s\n' "${_ep_k%%\"*}"; return 0 ;;
      \'*) _ep_k=${_ep_k#\'}; printf '%s\n' "${_ep_k%%\'*}"; return 0 ;;
    esac
  done < "$1"
  return 0
}
# _ce_scan_extok <toml file> <the path _ce_scan_extpath found, or empty>: fails closed (F7). Rc 0 only when every mention of `extend` (any case) is a bare [extend] header or an
#   `extend.path` line, the number of `path` lines the parser recognises is 1 when it found a path and 0 when it found none, and the [extend] table holds no other mention
#   of path or url (a quoted key, a second line, a multi-line string). Anything else (`extend = { ... }`, `[ extend ]`, `"extend"`) is refused.
#   A TOML basic-string key can spell extend with escapes, so outside comment lines a table header holding a backslash, or a line whose key part (the text before its
#   first =) holds one, is refused too. Values after the = may hold backslashes (rule regexes) and stay allowed.
_ce_scan_extok() {
  _eo_in=0
  _eo_n=0
  while IFS= read -r _eo_l || [ -n "$_eo_l" ]; do
    _eo_l=${_eo_l%"$_ce_cr"}
    _eo_l=${_eo_l#"${_eo_l%%[![:space:]]*}"}
    case "$_eo_l" in
      '#'*) continue ;;
      '['*\\*) return 1 ;;   # a header spelled with an escape (["extend"]) is refused
      \"*=*) case "${_eo_l%%=*}" in *\\*) return 1 ;; esac ;;   # so is a basic-string key spelled with an escape ("extend" = ...); the value after = may hold backslashes, and an array continuation or a '''literal''' line is no key
    esac
    case "$_eo_l" in
      '[extend]'|'[extend]'[[:space:]#]*) _eo_in=1; continue ;;
      '['*) _eo_in=0 ;;
    esac
    case "$_eo_l" in
      extend.path[[:space:]=]*) _eo_n=$((_eo_n + 1)); continue ;;
      *[eE][xX][tT][eE][nN][dD]*) return 1 ;;
    esac
    [ "$_eo_in" = 1 ] || continue
    case "$_eo_l" in
      path[[:space:]=]*) _eo_n=$((_eo_n + 1)) ;;
      *[pP][aA][tT][hH]*|*[uU][rR][lL]*) return 1 ;;
    esac
  done < "$1"
  if [ -n "${2-}" ]; then [ "$_eo_n" -eq 1 ]; else [ "$_eo_n" -eq 0 ]; fi
}
# _ce_scan_pathok <p>: relative, no empty, . or .. segment, no backslash or control byte, and not equal to or under the scan dir's own names (case-folded,
#   since the scan dir may sit on a case-insensitive file system): config.toml, ignore, report.json, src.git, .gitleaksignore.
_ce_scan_pathok() {
  case "$1" in ''|/*|*//*|*/|.|..|./*|../*|*/.|*/..|*/./*|*/../*|-*|*\\*) return 1 ;; esac
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  case "${1##*/}" in .gitleaksignore) return 1 ;; esac
  _pp_f=$(printf '%s' "${1%%/*}" | tr 'A-Z' 'a-z')
  case "$_pp_f" in config.toml|ignore|report.json|src.git|.gitleaksignore) return 1 ;; esac
  return 0
}
# _ce_scan_policy <tgt> <ref> <scan dir>: the policy of <ref> (the pinned trunk, F3; never the PR's base) into the scan dir. rc 1 with _sn_tok set when the scan cannot go on.
#   The config is always written (the ref's, else `[extend] useDefault = true`), and so is the ignore file (the ref's, else empty).
_ce_scan_policy() {
  _po_t=$1; _po_r=$2; _po_d=$3
  if git -C "$_po_t" cat-file -e "$_po_r:.gitleaks.toml" 2> /dev/null; then
    git -C "$_po_t" cat-file blob "$_po_r:.gitleaks.toml" > "$_po_d/config.toml" 2> /dev/null || { _sn_tok='notrun:scan error rc 2'; return 1; }   # MUT-WTCFG
  else
    printf '[extend]\nuseDefault = true\n' > "$_po_d/config.toml"
  fi
  if git -C "$_po_t" cat-file -e "$_po_r:.gitleaksignore" 2> /dev/null; then
    git -C "$_po_t" cat-file blob "$_po_r:.gitleaksignore" > "$_po_d/ignore" 2> /dev/null || { _sn_tok='notrun:scan error rc 2'; return 1; }
  else
    : > "$_po_d/ignore"
  fi
  _po_p=$(_ce_scan_extpath "$_po_d/config.toml")
  _sn_tok='notrun:scan policy extends a path'
  _ce_scan_extok "$_po_d/config.toml" "$_po_p" || return 1
  if [ -z "$_po_p" ]; then _sn_tok=''; return 0; fi
  _ce_scan_pathok "$_po_p" || return 1
  [ "$(git -C "$_po_t" cat-file -t "$_po_r:$_po_p" 2> /dev/null)" = blob ] || return 1
  case "$_po_p" in */*) mkdir -p "$_po_d/${_po_p%/*}" || return 1 ;; esac
  git -C "$_po_t" cat-file blob "$_po_r:$_po_p" > "$_po_d/$_po_p" 2> /dev/null || return 1
  [ -z "$(_ce_scan_extpath "$_po_d/$_po_p")" ] || return 1
  _ce_scan_extok "$_po_d/$_po_p" '' || return 1
  _sn_tok=''
  return 0
}
# _ce_scan_sweep <parent> <prefix>: deletes this repo's scan dirs that are older than 24 hours. Depth 1 only (a glob), real directories only (a symlink is never
#   followed), owned by this user, name starting with the prefix. The parent is the caller's dirname of the dir mktemp made, never $TMPDIR read again.
_ce_scan_sweep() {
  _sw_uid=$(id -u)
  for _sw_e in "$1/$2"*; do
    [ -d "$_sw_e" ] && [ ! -L "$_sw_e" ] || continue
    [ -n "$(find "$_sw_e" -prune -type d -user "$_sw_uid" -mtime +0 2> /dev/null)" ] || continue
    rm -rf "$_sw_e"
  done
}
# _ce_scan_verdict <gitleaks rc> <report file>: sets _sn_tok from the rc and the report together. Only rc 0 with a report of [] is clean, and only rc 1 with a
#   report of N > 0 entries is findings; a missing, empty or unparseable report, or any other pairing, is a scan error.
_ce_scan_verdict() {
  _sv_n=''
  if [ -s "$2" ]; then _sv_n=$(jq -r 'if type == "array" then length else "x" end' "$2" 2> /dev/null); fi
  _ce_isint "$_sv_n" || _sv_n=bad   # MUT-EMPTYRPT
  if [ "$1" = 0 ] && [ "$_sv_n" = 0 ]; then _sn_tok=clean
  elif [ "$1" = 1 ] && [ "$_sv_n" != bad ] && [ "$_sv_n" -gt 0 ]; then _sn_tok="findings:$_sv_n"
  else _sn_tok="notrun:scan error rc $1"
  fi
}
# _ce_scan_strip <report>: drops Message, Author and Email from every entry, so the kept report holds no commit text or identity (F10). The file is replaced through a temp
#   file in the same dir (mode 0600). rc 1 when it cannot.
_ce_scan_strip() {
  _sr_t=$(mktemp "${1%/*}/strip.XXXXXX" 2> /dev/null) || return 1
  if jq 'map(if type == "object" then del(.Message, .Author, .Email) else . end)' "$1" > "$_sr_t" 2> /dev/null && mv -f "$_sr_t" "$1"; then return 0; fi
  rm -f "$_sr_t"
  return 1
}
# _ce_scan_allow <tgt> <mb> <head>: sets _sn_allow to the number of added lines that carry gitleaks:allow when above 0, else empty; rc 1 when git failed.
#   It writes no file (F1): the diff is counted through a pipe, and git's own rc rides the stream as a last `SWRC <rc>` line (no diff line can start with SWRC, and
#   --format= prints no commit text). It reads the same per-commit diffs gitleaks scans (`log -p`), so a line added and later removed inside the range still counts.
_ce_scan_allow() {
  _sn_allow=''
  _al_r=$( { git -C "$1" log --no-textconv --no-ext-diff --no-show-signature -p -U0 --format= "$2..$3" 2> /dev/null; printf 'SWRC %s\n' "$?"; } | LC_ALL=C awk '
    /^SWRC [0-9]+$/ { rc = $2; next }
    /^\+\+\+ / { next }
    /^\+/ && index($0, "gitleaks:allow") { n++ }
    END { print n + 0, (rc == "" ? "x" : rc) }') || return 1
  [ "${_al_r#* }" = 0 ] || return 1
  _al_n=${_al_r% *}
  if _ce_isint "$_al_n" && [ "$_al_n" -gt 0 ]; then _sn_allow=$_al_n; fi
  return 0
}
# _ce_scan_run: the scan itself, in the scan dir. The command runs in a subshell with umask 077 and the scan dir as cwd, its output to /dev/null, in the
#   background and waited for, so a TERM or INT trap runs at once and can kill it. rc into _sn_rc.
_ce_scan_run() {
  _sn_src="$_sn_sd/src.git"   # MUT-SRCCLONE
  _sn_lo="--log-opts=--no-textconv --no-ext-diff $_sn_mb..$_sn_h"   # MUT-NOTEXT
  ( umask 077; cd "$_sn_sd" || exit 97; unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML; exec "$CE_GITLEAKS" git --no-banner --redact --exit-code 1 --config "$_sn_sd/config.toml" --gitleaks-ignore-path "$_sn_sd/ignore" "$_sn_lo" --report-format json --report-path "$_sn_sd/report.json" "$_sn_src" > /dev/null 2>&1 < /dev/null ) &   # MUT-STDOUT
  _ce_gl_pid=$!
  wait "$_ce_gl_pid"
  _sn_rc=$?
  _ce_gl_pid=''
}
# _ce_scan_core <tgt> <base ref> <head sha>: sets _sn_tok and _sn_allow. Prints nothing.
_ce_scan_core() {
  _sn_tok=''; _sn_allow=''
  _sn_t=$1; _sn_b=$2; _sn_h=$3
  if [ -z "${CE_GITLEAKS-}" ] || [ ! -f "$CE_GITLEAKS" ] || [ ! -x "$CE_GITLEAKS" ]; then _sn_tok='notrun:gitleaks missing'; return 0; fi
  _sn_v=$("$CE_GITLEAKS" version 2> /dev/null < /dev/null)
  if [ "$_sn_v" != "$CE_GL_VER" ]; then _sn_tok='notrun:gitleaks version'; return 0; fi
  if ! command -v jq > /dev/null 2>&1; then _sn_tok='notrun:tool missing'; return 0; fi
  if ! git -C "$_sn_t" cat-file -e "$_sn_h^{commit}" 2> /dev/null; then _sn_tok='notrun:head not in clone'; return 0; fi
  if ! _sn_key=$(_ce_repo_key "$_sn_t"); then _sn_tok='notrun:scan error rc 2'; return 0; fi
  if ! _ce_baseref "$_sn_t" "$_sn_b" > /dev/null || ! _sn_mb=$(contrib_merge_base "$_sn_t" "$_sn_b" "$_sn_h"); then _sn_tok='notrun:no merge base'; return 0; fi
  if ! _sn_trunk=$(_ce_trunkref "$_sn_t"); then _sn_tok='notrun:scan error rc 2'; return 0; fi
  _sn_pre="sparkwright-scan-$(printf '%.12s' "$_sn_key")-"
  if ! _sn_sd=$(mktemp -d "${TMPDIR:-/tmp}/${_sn_pre}XXXXXX" 2> /dev/null); then _sn_tok='notrun:scan error rc 2'; return 0; fi
  _ce_sd=$_sn_sd
  _sw_parent=$(dirname "$_sn_sd")
  _ce_scan_sweep "$_sw_parent" "$_sn_pre"
  _ce_scan_policy "$_sn_t" "$_sn_trunk" "$_sn_sd" || return 0
  git -c core.hooksPath=/dev/null clone --bare --shared --quiet -- "$_sn_t" "$_sn_sd/src.git" > /dev/null 2>&1 || { _sn_tok="notrun:scan error rc $?"; return 0; }
  _ce_scan_run
  _ce_scan_verdict "$_sn_rc" "$_sn_sd/report.json"
  case "$_sn_tok" in findings:*) _ce_sd_keep=1; _ce_scan_strip "$_sn_sd/report.json" || rm -f "$_sn_sd/report.json" ;; esac
  case "$_sn_tok" in
    clean|findings:*) _ce_scan_allow "$_sn_t" "$_sn_mb" "$_sn_h" || { _sn_tok='notrun:error rc 2'; _ce_sd_keep=0; } ;;
  esac
  return 0
}
_ce_scan_args() {
  [ -n "${1-}" ] && [ -d "$1" ] || return 1
  _ce_basename_ok "${2-}" || return 1
  _ce_ishex "${3-}" 40 40
}
# _ce_basename_ok <name>: a base branch name git itself accepts (`git check-ref-format --branch`), with no leading dash, no @{ and no empty or dot-dot part (m9). The name is
#   always quoted where it is used, so a character such as + or ; is no harm.
_ce_basename_ok() {
  case "${1-}" in ''|-*|/*|*/|*//*|*..*|*@\{*) return 1 ;; esac
  git check-ref-format --branch "$1" > /dev/null 2>&1
}
# contrib_scan <tgt> <base ref> <head sha>: design 1.5. Prints the scan token, then the gitleaks:allow count (empty when 0). The report path goes to stderr only.
contrib_scan() {
  _ce_scan_args "$@" || { printf 'contrib-evidence: contrib_scan: bad argument\n' >&2; return 2; }
  _ce_scan_core "$1" "$2" "$3"
  if [ "$_ce_sd_keep" = 1 ] && [ -n "$_ce_sd" ]; then
    if [ -f "$_ce_sd/report.json" ]; then
      printf 'contrib-evidence: the secret scan found %s items; see %s/report.json\n' "${_sn_tok#findings:}" "$_ce_sd" >&2
    else
      printf 'contrib-evidence: the secret scan found %s items; the report was withheld\n' "${_sn_tok#findings:}" >&2
    fi
  fi
  _sn_out=$_sn_tok
  _sn_cnt=$_sn_allow
  _ce_scan_clean
  printf '%s\n%s\n' "$_sn_out" "$_sn_cnt"
}
# contrib_workflow_count <tgt> <mb sha> <head sha>: E2. The paths under .github/workflows/ that the range lists, as a count: `none` | `count:<N>` | `notrun:...`.
#   NUL-separated (-z), so a path git would quote (a non-ASCII or odd name) is still counted by its real name; no name ever leaves this function.
contrib_workflow_count() {
  if [ -z "${2-}" ]; then printf 'notrun:no merge base\n'; return 0; fi
  if [ ! -d "${1-}" ] || ! _ce_ishex "$2" 40 40 || ! _ce_ishex "${3-}" 40 40; then
    printf 'contrib-evidence: contrib_workflow_count: bad argument\n' >&2; return 2
  fi
  _wf_t=$1; _wf_mb=$2; _wf_h=$3
  _wf_f=$(mktemp "${TMPDIR:-/tmp}/contrib-wf.XXXXXX") || return 2
  _ce_wfp=$_wf_f   # F9: _ce_exit removes it when a signal ends the run
  git -C "$_wf_t" diff --name-only --no-renames -z --no-textconv --no-ext-diff "$_wf_mb..$_wf_h" > "$_wf_f" 2> /dev/null   # MUT-WFSTATUS
  _wf_rc=$?
  _wf_n=$(tr '\000' '\n' < "$_wf_f" | LC_ALL=C grep -ac '^\.github/workflows/')
  rm -f "$_wf_f"
  _ce_wfp=''
  if [ "$_wf_rc" -ne 0 ]; then printf 'notrun:error rc %s\n' "$_wf_rc"; return 0; fi
  if _ce_isint "$_wf_n" && [ "$_wf_n" -gt 0 ]; then printf 'count:%s\n' "$_wf_n"; else printf 'none\n'; fi
}

# ---- the PR-body writer (T1d; design 1.4) ----
# contrib_evidence_write <owner/repo> <pr> <file>: only P8's `ready` (and Gap 4's `refresh`) call it. <file> is the rendered block (its own markers, one line per line).
# Measured: `jq -j '.body // ""'` (jq 1.7.1) gives 0 bytes for a null body, keeps CRLF, adds no final newline, and is byte-exact for multi-byte UTF-8.
# NOT measured: the live byte handling of `gh pr edit --body-file`. It is measured on P7's own Draft PR; cells WR4 and WR5 pin the kit's bytes against the stub only.
CE_BODY_LIMIT=65536   # [E] the forge's PR body limit, in characters; not re-read from the forge's docs
CE_WR_BEGIN='<!-- kit-evidence:begin -->'
CE_WR_END='<!-- kit-evidence:end -->'

_ce_wr_err() { printf 'contrib-evidence: contrib_evidence_write: %s\n' "$1" >&2; }
# _ce_wr_tok <crlf|lf|cr|none>: a terminator as escape text (awk -v and printf %b turn it into bytes).
_ce_wr_tok() {
  case "$1" in crlf) printf '%s' '\r\n' ;; cr) printf '%s' '\r' ;; none) ;; *) printf '%s' '\n' ;; esac
}
# _ce_wr_read <owner/repo> <pr> <out>: GET the PR into the work dir; its body (a null body is zero bytes) byte for byte into <out>. rc 1 when it cannot.
_ce_wr_read() {
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  $CE_GH_FN api "repos/$1/pulls/$2" > "$_wr_d/pr.json" 2> /dev/null || return 1
  jq -e 'type == "object" and has("body")' "$_wr_d/pr.json" > /dev/null 2>&1 || return 1
  jq -j '.body // ""' "$_wr_d/pr.json" > "$3" 2> /dev/null   # MUT-WRNULL
}
# _ce_wr_scan <body>: one awk pass over the lines. Sets _wr_seq (the markers in order: b, e; `-` for none), _wr_bs (offset of the first begin line), _wr_ee (offset just
#   past the last end line's terminator), _wr_beol (that begin line's terminator: crlf|lf), _wr_eterm (the end line's terminator: crlf|lf|cr|none) and _wr_first (the
#   body's first terminator: crlf|lf). A marker line is the exact marker, an optional CR, then LF or the end of the body.
_ce_wr_scan() {
  _wr_sz=$(wc -c < "$1")
  _wr_sz=$((_wr_sz + 0))
  _wr_info=$(awk -v size="$_wr_sz" -v B="$CE_WR_BEGIN" -v E="$CE_WR_END" '
    BEGIN { pos = 0; seq = ""; bs = "-"; ee = "-"; beol = "-"; et = "-"; first = "lf" }
    {
      line = $0; len = length(line); cr = 0
      if (len > 0 && substr(line, len, 1) == "\r") { cr = 1; line = substr(line, 1, len - 1) }   # MUT-WRCR
      term = (pos + len + 1 <= size)
      if (NR == 1 && term && cr) first = "crlf"
      if (line == B) { seq = seq "b"; if (bs == "-") { bs = pos; beol = (cr ? "crlf" : "lf") } }
      else if (line == E) { seq = seq "e"; ee = pos + len + (term ? 1 : 0); et = (term ? (cr ? "crlf" : "lf") : (cr ? "cr" : "none")) }
      pos += len + 1
    }
    END { if (seq == "") seq = "-"; print seq, bs, ee, beol, et, first }
  ' "$1") || return 1
  read -r _wr_seq _wr_bs _wr_ee _wr_beol _wr_eterm _wr_first <<EOF
$_wr_info
EOF
}
# _ce_wr_fmt <block file> <eol token> <last token>: every line ends with the eol token, except the last, which ends with the last token; a CR already there is dropped.
_ce_wr_fmt() {
  awk -v eol="$2" -v last="$3" '{ sub(/\r$/, ""); if (NR > 1) printf "%s%s", prev, eol; prev = $0 } END { printf "%s%s", prev, last }' "$1"
}
_ce_wr_head() { if [ "$2" -gt 0 ]; then head -c "$2" "$1"; fi; }
_ce_wr_gap() {   # <count> <token>: that many terminators
  _wg_i=0
  while [ "$_wg_i" -lt "$1" ]; do printf '%b' "$(_ce_wr_tok "$2")"; _wg_i=$((_wg_i + 1)); done
}
# _ce_wr_merge <body> <block> <out>: steps 2 and 3. rc 0 and the new body in <out>; rc 2 when the markers are damaged. Bytes outside the region are copied, never re-encoded.
_ce_wr_merge() {
  _ce_wr_scan "$1" || return 2
  case "$_wr_seq" in
    be) _wr_mode=replace ;;   # MUT-WRMARK
    -) _wr_mode=append ;;
    *) _ce_wr_err 'the kit block markers in the PR body are damaged; fix them by hand'; return 2 ;;
  esac
  _wr_eol=$_wr_first; _wr_last=$_wr_first; _wr_gapn=1
  if [ "$_wr_mode" = replace ]; then
    _wr_eol=$_wr_beol; _wr_last=$_wr_eterm
  elif [ "$_wr_sz" -eq 0 ]; then
    _wr_eol=lf; _wr_last=lf; _wr_gapn=0
  elif [ "$(tail -c 1 "$1" | od -An -tx1 | tr -d ' \n')" != 0a ]; then
    _wr_last=none; _wr_gapn=2
  fi
  _ce_wr_fmt "$2" "$(_ce_wr_tok "$_wr_eol")" "$(_ce_wr_tok "$_wr_last")" > "$_wr_d/blk" || return 2
  if [ "$_wr_mode" = replace ]; then
    { _ce_wr_head "$1" "$_wr_bs"; cat "$_wr_d/blk"; tail -c +$((_wr_ee + 1)) "$1"; } > "$3"
  else
    { cat "$1"; _ce_wr_gap "$_wr_gapn" "$_wr_eol"; cat "$_wr_d/blk"; } > "$3"
  fi
}
# _ce_wr_fits <file>: step 4. Characters are the bytes that are not UTF-8 continuation bytes.
_ce_wr_fits() {
  _wr_ch=$(tr -d '\200-\277' < "$1" | wc -c)
  _wr_ch=$((_wr_ch + 0))
  [ "$_wr_ch" -le "$CE_BODY_LIMIT" ]
}
# _ce_wr_blkok <file>: n1. The first line is the begin marker and the last line is the end marker (each with an optional CR; the last may have no terminator). Shell builtins only (read), so it runs with an empty PATH.
_ce_wr_blkok() {
  _wb_f=''; _wb_l=''
  {
    IFS= read -r _wb_f || :
    _wb_l=$_wb_f
    while IFS= read -r _wb_x || [ -n "$_wb_x" ]; do _wb_l=$_wb_x; done
  } < "$1"
  _wb_f=${_wb_f%"$_ce_cr"}
  _wb_l=${_wb_l%"$_ce_cr"}
  [ "$_wb_f" = "$CE_WR_BEGIN" ] && [ "$_wb_l" = "$CE_WR_END" ]
}
# _ce_wr_core: steps 1-7. cur is the body being merged into, new the body to write, chk the re-read. A change seen at the re-read is merged once more; a second change is rc 3.
_ce_wr_core() {
  case "${1-}" in
    ''|*[!A-Za-z0-9._/-]*|*/*/*|/*|*/|.|..|./*|../*|*/.|*/..) _ce_wr_err 'bad argument'; return 2 ;;
    */*) ;;
    *) _ce_wr_err 'bad argument'; return 2 ;;
  esac
  _ce_isint "${2-}" || { _ce_wr_err 'bad argument'; return 2; }
  { [ -f "${3-}" ] && [ -s "$3" ]; } || { _ce_wr_err 'bad argument'; return 2; }
  command -v jq > /dev/null 2>&1 || { _ce_wr_err 'jq missing'; return 2; }
  _ce_wr_blkok "$3" || { _ce_wr_err 'the block file does not begin with the begin marker line and end with the end marker line'; return 2; }
  _wr_d=$(mktemp -d "${TMPDIR:-/tmp}/contrib-evwr.XXXXXX") || { _ce_wr_err 'no work dir'; return 2; }
  trap 'rm -rf "$_wr_d"' EXIT
  trap 'exit 130' INT TERM
  _ce_wr_read "$1" "$2" "$_wr_d/cur" || { _ce_wr_err 'could not read the PR body from the forge'; return 2; }
  _wr_redo=0
  while :; do
    _ce_wr_merge "$_wr_d/cur" "$3" "$_wr_d/new" || return 2
    _ce_wr_fits "$_wr_d/new" || { _ce_wr_err "the PR body would exceed the forge's limit"; return 2; }
    cmp -s "$_wr_d/cur" "$_wr_d/new" && return 0   # MUT-WRSKIP
    _ce_wr_read "$1" "$2" "$_wr_d/chk" || { _ce_wr_err 'could not re-read the PR body from the forge'; return 2; }   # MUT-WRREREAD
    cmp -s "$_wr_d/cur" "$_wr_d/chk" && break
    if [ "$_wr_redo" -ge 1 ]; then _ce_wr_err 'the PR body is being edited; rerun'; return 3; fi
    _wr_redo=1
    cp "$_wr_d/chk" "$_wr_d/cur" || return 2
  done
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  $CE_GH_FN pr edit "$2" -R "$1" --body-file "$_wr_d/new" > /dev/null || { _ce_wr_err 'the forge refused the write'; return 2; }
  return 0
}
# The core runs in a subshell, so LC_ALL=C, its traps and its work dir never leak into the caller.
contrib_evidence_write() { ( LC_ALL=C; export LC_ALL; _ce_wr_core "$@" ); }

# ---- hardening (T1e; design E1, plan O2 and O3) ----
# contrib_harden runs first in the verb (main calls it before the work dir's mktemp, F5). The run's environment: the git and gh variables that redirect a command are unset (F6);
#   GIT_CONFIG_NOSYSTEM=1; core.hooksPath=/dev/null, core.fsmonitor=false and log.showSignature=false as command-scope config (GIT_CONFIG_COUNT and its KEY/VALUE pairs,
#   which win over the clone's local config); and a PATH of the fixed system set plus the realpath directory of each of gitleaks, gh and jq as `command -v` (a builtin,
#   run before the reset) named them. The resolution (readlink, dirname, basename) runs after the reset, on the system PATH. A directory is admitted only when it is not under
#   the clone, not under a temp root (CE_TEMP_ROOTS and $TMPDIR), not under the account home's .sparkwright or .claude trees or a version-manager tree (.asdf .mise .nvm .pyenv
#   .rbenv, or any shims directory), not group- or world-writable, with no group- or world-writable parent that lacks the sticky bit (F8), and, when the binary is known,
#   a binary that is not group- or world-writable; a tool that fails is dropped, and renders `not run (tool missing)`. A non-absolute `command -v` result is dropped.
_ce_hd_drop=''   # the tools contrib_harden did not admit or did not find (a word list: gitleaks gh jq)
_ce_hd_t=''      # the clone's realpath, as contrib_harden saw it
_ce_hd_home=''   # the account home, as contrib_harden read it after the reset (empty when unknown)
_ce_hd_pre=0     # 1 only when main already ran _ce_gl_init and contrib_harden for this run
_ce_tab=$(printf '\t')
_ce_hd_under() {   # <dir> <root>: the dir is the root or beneath it
  case "$2" in ''|/) return 1 ;; esac
  case "$1" in "$2"|"$2"/*) return 0 ;; esac
  return 1
}
_ce_hd_wr() {   # <dir>: group- or world-writable; an unreadable mode counts as writable
  _hw_m=$(ls -ld "$1" 2> /dev/null | cut -c1-10)
  [ "${#_hw_m}" -eq 10 ] || return 0
  case "$_hw_m" in ?????w????|????????w?) return 0 ;; esac
  return 1
}
_ce_hd_wrns() {   # <dir>: group- or world-writable and without the sticky bit; an unreadable mode counts as writable
  _hn_m=$(ls -ld "$1" 2> /dev/null | cut -c1-10)
  [ "${#_hn_m}" -eq 10 ] || return 0
  case "$_hn_m" in ?????????[tT]) return 1 ;; ?????w????|????????w?) return 0 ;; esac
  return 1
}
_ce_hd_parents() {   # <dir>: no ancestor (up to CE_HD_STOP, else the root) is group- or world-writable without the sticky bit
  _hp_p=$1
  while :; do
    _hp_q=${_hp_p%/*}
    [ -n "$_hp_q" ] || _hp_q=/
    [ "$_hp_q" != "$_hp_p" ] || return 0
    _hp_p=$_hp_q
    if _ce_hd_wrns "$_hp_p"; then return 1; fi
    [ "$_hp_p" != "${CE_HD_STOP:-/}" ] || return 0
  done
}
_ce_hd_ok() {   # <dir> <clone> [<binary file>]: the dir (and the binary, when it is given) may join PATH
  _ho_d=$1
  case "$_ho_d" in /*) ;; *) return 1 ;; esac
  [ -d "$_ho_d" ] || return 1
  if [ -n "${2-}" ] && _ce_hd_under "$_ho_d" "$2"; then return 1; fi
  case "$_ho_d" in */shims|*/shims/*|*/.asdf|*/.asdf/*|*/.mise|*/.mise/*|*/.nvm|*/.nvm/*|*/.pyenv|*/.pyenv/*|*/.rbenv|*/.rbenv/*) return 1 ;; esac
  _ho_h=${CE_HOME:-${_ce_hd_home-}}
  if [ -n "$_ho_h" ] && { _ce_hd_under "$_ho_d" "$_ho_h/.sparkwright" || _ce_hd_under "$_ho_d" "$_ho_h/.claude"; }; then return 1; fi
  _ho_tr=$(cd "${TMPDIR:-/nonexistent}" 2> /dev/null && pwd -P)
  # shellcheck disable=SC2086 # CE_TEMP_ROOTS is a word list on purpose
  for _ho_r in $CE_TEMP_ROOTS "${TMPDIR:-}" "$_ho_tr"; do
    _ho_r=${_ho_r%/}
    if [ -n "$_ho_r" ] && _ce_hd_under "$_ho_d" "$_ho_r"; then return 1; fi
  done
  if _ce_hd_wr "$_ho_d"; then return 1; fi
  if [ -n "${3-}" ] && _ce_hd_wr "$3"; then return 1; fi
  _ce_hd_parents "$_ho_d" || return 1
  return 0
}
_ce_hd_realfile() {   # <path>: the file the path finally names (symlinks followed); rc 1 when it cannot be followed
  _hr_p=$1
  _hr_n=0
  while [ -L "$_hr_p" ] && [ "$_hr_n" -lt 40 ]; do
    _hr_t=$(readlink "$_hr_p") || return 1
    case "$_hr_t" in /*) _hr_p=$_hr_t ;; *) _hr_p=${_hr_p%/*}/$_hr_t ;; esac
    _hr_n=$((_hr_n + 1))
  done
  [ ! -L "$_hr_p" ] || return 1
  printf '%s' "$_hr_p"
}
_ce_hd_realdir() {   # <path>: the directory that holds the file the path finally names
  _hr_f=$(_ce_hd_realfile "$1") || return 1
  _hr_d=${_hr_f%/*}
  [ -n "$_hr_d" ] || _hr_d=/
  (cd "$_hr_d" 2> /dev/null && pwd -P)
}
_ce_hd_dropped() { case " $_ce_hd_drop " in *" $1 "*) return 0 ;; esac; return 1; }
_ce_hd_admit() {   # <tool> <dir> [<binary file>]: add the dir to PATH when it passes, else record the tool as dropped
  if [ -n "${2-}" ] && _ce_hd_ok "$2" "$_ce_hd_t" "${3-}"; then
    case ":$PATH:" in *":$2:"*) ;; *) PATH=$PATH:$2 ;; esac
    return 0
  fi
  _ce_hd_drop="$_ce_hd_drop $1"
  return 1
}
# contrib_harden [<clone>]: the clone defaults to `git rev-parse --show-toplevel` of the cwd, read after PATH is reset. Sets PATH, the GIT_CONFIG_* variables,
#   _ce_hd_t (the clone's realpath, empty outside a clone) and _ce_hd_drop; clears CE_GITLEAKS when its directory is not admitted. Always rc 0.
contrib_harden() {
  unset GIT_CONFIG_PARAMETERS GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_EXEC_PATH GH_HOST GH_DEBUG GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML GIT_SSH_COMMAND GIT_ASKPASS GIT_EXTERNAL_DIFF GIT_CONFIG_GLOBAL GH_REPO GH_CONFIG_DIR
  # Defence in depth (M3): a function of the same name as an external command the verb calls would run in its place. The re-exec in contrib_fnscrub is the real scrub.
  unset -f git gh jq gitleaks mktemp readlink dirname basename sed awk tr grep cat rm mkdir chmod date 2> /dev/null
  # D2 (M3): every GIT_* variable in the environment goes (GIT_TEMPLATE_DIR, GIT_TRACE*, GIT_SSH, GIT_PROXY_COMMAND, GIT_PAGER, ...), before the kit's own GIT_CONFIG_* are set below.
  #   The names come from /usr/bin/env, cut at the first `=`; only a legal name ([A-Za-z_][A-Za-z0-9_]*) is unset, so a value line is skipped. The static list above is the
  #   fallback when /usr/bin/env is missing.
  if [ -x /usr/bin/env ]; then
    _hd_names=$(/usr/bin/env 2> /dev/null | while IFS= read -r _hd_l; do case $_hd_l in (GIT_*=*) printf '%s\n' "${_hd_l%%=*}" ;; esac; done)
    while [ -n "$_hd_names" ]; do
      case $_hd_names in
        *"$_ce_nl"*) _hd_n=${_hd_names%%"$_ce_nl"*}; _hd_names=${_hd_names#*"$_ce_nl"} ;;
        *) _hd_n=$_hd_names; _hd_names='' ;;
      esac
      case $_hd_n in ''|[0-9]*|*[!A-Za-z0-9_]*) ;; *) unset "$_hd_n" ;; esac
    done
  fi
  # S-1: replace refs and lazy fetches are never honoured by the class read, evidence or the gate children. Set AFTER the GIT_* sweep above; nothing below unsets them.
  GIT_NO_REPLACE_OBJECTS=1
  GIT_NO_LAZY_FETCH=1
  export GIT_NO_REPLACE_OBJECTS GIT_NO_LAZY_FETCH
  _hd_gh=$(command -v gh 2> /dev/null) || _hd_gh=''
  _hd_jq=$(command -v jq 2> /dev/null) || _hd_jq=''
  PATH=$CE_SYS_PATH
  GIT_CONFIG_NOSYSTEM=1
  GIT_CONFIG_COUNT=3   # MUT-GITCFG
  GIT_CONFIG_KEY_0=core.hooksPath
  GIT_CONFIG_VALUE_0=/dev/null
  GIT_CONFIG_KEY_1=core.fsmonitor
  GIT_CONFIG_VALUE_1=false
  GIT_CONFIG_KEY_2=log.showSignature
  GIT_CONFIG_VALUE_2=false
  export PATH GIT_CONFIG_NOSYSTEM GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2
  _ce_hd_home=$(_ce_home 2> /dev/null) || _ce_hd_home=''
  _ce_hd_t=${1-}
  # HF6: any path inside a clone is accepted (Gap 4 passes $PWD): its top level is read after the PATH reset; a path git cannot resolve keeps its own realpath
  if [ -n "$_ce_hd_t" ]; then _ce_hd_g=$(git -C "$_ce_hd_t" rev-parse --show-toplevel 2> /dev/null) && [ -n "$_ce_hd_g" ] && _ce_hd_t=$_ce_hd_g; fi
  [ -n "$_ce_hd_t" ] || _ce_hd_t=$(git rev-parse --show-toplevel 2> /dev/null) || _ce_hd_t=''
  [ -z "$_ce_hd_t" ] || _ce_hd_t=$(cd "$_ce_hd_t" 2> /dev/null && pwd -P) || _ce_hd_t=''
  _ce_hd_drop=''
  if [ -n "${_ce_gl_raw-}" ]; then CE_GITLEAKS=$(_ce_gl_resolve "$_ce_gl_raw") || CE_GITLEAKS=''; fi
  _ce_gl_raw=''
  if [ -n "${CE_GITLEAKS-}" ]; then _ce_hd_admit gitleaks "${CE_GITLEAKS%/*}" "$CE_GITLEAKS" || CE_GITLEAKS=''; else _ce_hd_drop="$_ce_hd_drop gitleaks"; fi
  case "$_hd_gh" in /*) _hd_f=$(_ce_hd_realfile "$_hd_gh") || _hd_f=''; _ce_hd_admit gh "$(_ce_hd_realdir "$_hd_gh")" "$_hd_f" ;; *) _ce_hd_drop="$_ce_hd_drop gh" ;; esac
  case "$_hd_jq" in /*) _hd_f=$(_ce_hd_realfile "$_hd_jq") || _hd_f=''; _ce_hd_admit jq "$(_ce_hd_realdir "$_hd_jq")" "$_hd_f" ;; *) _ce_hd_drop="$_ce_hd_drop jq" ;; esac
  return 0
}

# ---- the gate runner ----
_ce_kitroot() { _kr_d=$(dirname "${CE_SELF:-$0}"); (cd "$_kr_d/.." 2> /dev/null && pwd -P); }
# _ce_gate_real <gate> <args...>: the kit's own gate script as a child; its rc and output are the script's. The gate names are the scripts under conformance/.
_ce_gate_real() {
  _gx_g=$1
  shift
  _gx_k=$(_ce_kitroot) || return 2
  [ -f "$_gx_k/conformance/$_gx_g.sh" ] || return 127
  sh "$_gx_k/conformance/$_gx_g.sh" "$@"
}

# ---- the PR template (T1e; design 1.2) ----
# [E] measure 1: GitHub's default-template rules used here (the lookup order, case-insensitive names, how a PULL_REQUEST_TEMPLATE/ directory is treated) are from
#   knowledge, not re-read at build. A directory with exactly one file is used as the template; with two or more, none is chosen.
_ce_tp_list() {   # <dir, or empty for the root>: `<type> <name>` per entry of the base ref's tree
  if [ -z "$1" ]; then _tl_s=$_tp_ref; else _tl_s="$_tp_ref:$1"; fi
  git -C "$_tp_t" ls-tree "$_tl_s" 2> /dev/null | while IFS= read -r _tl_l; do
    _tl_n=${_tl_l#*"$_ce_tab"}
    _tl_y=${_tl_l#* }
    printf '%s %s\n' "${_tl_y%% *}" "$_tl_n"
  done
}
_ce_tp_pick() {   # <type> <lower-case name> <listing>: the first entry of that type whose name matches, ignoring case
  printf '%s\n' "$3" | while IFS= read -r _tk_l; do
    [ "${_tk_l%% *}" = "$1" ] || continue
    _tk_n=${_tk_l#* }
    _tk_lo=$(printf '%s' "$_tk_n" | tr 'A-Z' 'a-z')
    if [ "$_tk_lo" = "$2" ]; then printf '%s\n' "$_tk_n"; break; fi
  done
}
# _ce_tp_sub <dir path>: a PULL_REQUEST_TEMPLATE/ directory: a single file sets _tp_path; two or more set _tp_many. rc 0 when decided.
_ce_tp_sub() {
  _ts_n=$(_ce_tp_list "$1" | LC_ALL=C grep -c '^blob ')
  _ce_isint "$_ts_n" || return 1
  if [ "$_ts_n" -ge 2 ]; then _tp_many=1; return 0; fi
  [ "$_ts_n" -eq 1 ] || return 1
  _tp_path=$1/$(_ce_tp_list "$1" | sed -n 's/^blob //p')
}
# _ce_tp_find: sets _tp_path (the template's path in the tree) and returns 0, or sets _tp_many=1 for a several-templates directory, or returns 1 for none.
#   The order is .github/, the root, then docs/, each name matched ignoring case, a file before a directory.
_ce_tp_find() {
  _tp_path=''
  _tp_many=0
  _tp_rl=$(_ce_tp_list '')
  for _tp_loc in .github . docs; do
    _tp_dir=''
    _tp_ll=$_tp_rl
    if [ "$_tp_loc" != . ]; then
      _tp_dir=$(_ce_tp_pick tree "$_tp_loc" "$_tp_rl")
      [ -n "$_tp_dir" ] || continue
      _tp_ll=$(_ce_tp_list "$_tp_dir")
    fi
    _tp_f=$(_ce_tp_pick blob pull_request_template.md "$_tp_ll")
    if [ -n "$_tp_f" ]; then _tp_path=${_tp_dir:+$_tp_dir/}$_tp_f; return 0; fi
    _tp_sd=$(_ce_tp_pick tree pull_request_template "$_tp_ll")
    [ -n "$_tp_sd" ] || continue
    if _ce_tp_sub "${_tp_dir:+$_tp_dir/}$_tp_sd"; then [ -z "$_tp_path" ] && return 1; return 0; fi
  done
  return 1
}
# contrib_template <clone> <base>: the team's PR template as it is at refs/remotes/<kit_remote>/<base>, never the work tree, no fetch. The bytes go to stdout
#   unchanged; a stderr line names the commit and its date. rc 0 = a template was printed; rc 1 = none (the block alone), with the reason on stderr.
contrib_template() {
  _tp_t=${1-}
  _tp_b=${2-}
  _ce_basename_ok "$_tp_b" || { printf 'no PR template read: the base branch name is not usable\n' >&2; return 1; }
  _tp_ref=$(_ce_baseref "$_tp_t" "$_tp_b") || { printf 'no PR template read: the team remote is not known\n' >&2; return 1; }
  if ! git -C "$_tp_t" rev-parse -q --verify "$_tp_ref^{commit}" > /dev/null 2>&1; then
    printf 'no PR template read: %s is not in this clone; fetch to refresh\n' "$_tp_ref" >&2
    return 1
  fi
  if ! _ce_tp_find; then
    if [ "$_tp_many" = 1 ]; then printf 'several PR templates; paste the one you need above the block\n' >&2
    else printf 'no PR template in this repo; an organisation-wide default may apply on the forge; paste it above the block if so\n' >&2; fi
    return 1
  fi
  git -C "$_tp_t" cat-file -e "$_tp_ref:$_tp_path" 2> /dev/null || return 1
  # F11: the C0 control bytes other than TAB, CR and LF are dropped from the bytes printed (an escape sequence in a template must not reach the terminal)
  git -C "$_tp_t" show --no-textconv "$_tp_ref:$_tp_path" | LC_ALL=C tr -d '\000-\010\013\014\016-\037' || return 1   # MUT-TMPLWT
  _tp_sha=$(git -C "$_tp_t" rev-parse --short "$_tp_ref" 2> /dev/null)
  _tp_date=$(git -C "$_tp_t" log -1 --no-show-signature --date=short --format=%cd "$_tp_ref" 2> /dev/null)
  printf 'template from %s at %s, %s; fetch to refresh\n' "$(contrib_safe "$_tp_b")" "$_tp_sha" "$_tp_date" >&2
}

# ---- the verb (T1e part 1; design 1.1, plan PE1) ----
# The state the helpers share (sh has no locals): _vb_t the clone, _vb_rem its write remote, _vb_repo owner/repo on github.com, _vb_n the PR number or empty,
#   _vb_h the gates' head, _vb_gh the sha the clone's HEAD must keep during the gates (the head bracket), _vb_prh the PR's head or empty, _vb_base the base branch,
#   _vb_mb the merge base or empty. `--check` (part 2) sets the same variables, with _vb_h the PR's head.
_ce_vb_args() {   # <args>: sets _vb_n, _vb_head, _vb_body, _vb_check; rc 2 for anything outside the grammar
  _vb_n=''; _vb_head=0; _vb_body=0; _vb_check=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --head) if [ "$_vb_head" = 1 ] || [ -n "$_vb_n" ]; then return 2; fi; _vb_head=1 ;;
      --body) if [ "$_vb_body" = 1 ]; then return 2; fi; _vb_body=1 ;;
      --check) if [ "$_vb_check" = 1 ]; then return 2; fi; _vb_check=1 ;;
      -*) return 2 ;;
      *) if ! _ce_isint "$1" || [ "$1" = 0 ] || [ -n "$_vb_n" ] || [ "$_vb_head" = 1 ]; then return 2; fi; _vb_n=$1 ;;
    esac
    shift
  done
  if [ "$_vb_check" = 1 ]; then [ -n "$_vb_n" ] && [ "$_vb_body" = 0 ]; return $?; fi
  [ "$_vb_head" = 1 ] || [ -n "$_vb_n" ]
}
# _ce_vb_repo <push url>: sets _vb_repo (owner/repo) when the host is github.com, else rc 1. https, ssh:// and scp-like forms; a port or userinfo on the host never matches.
_ce_vb_repo() {
  _vr_u=$1
  case "$_vr_u" in
    https://*) _vr_r=${_vr_u#https://}; _vr_h=${_vr_r%%/*}; _vr_p=${_vr_r#*/} ;;
    ssh://*) _vr_r=${_vr_u#ssh://}; _vr_h=${_vr_r%%/*}; _vr_h=${_vr_h##*@}; _vr_p=${_vr_r#*/} ;;
    *://*) return 1 ;;
    *:*) _vr_h=${_vr_u%%:*}; _vr_h=${_vr_h##*@}; _vr_p=${_vr_u#*:} ;;
    *) return 1 ;;
  esac
  _vr_h=$(printf '%s' "$_vr_h" | tr 'A-Z' 'a-z')
  [ "$_vr_h" = github.com ] || return 1
  _vr_p=${_vr_p%/}
  _vr_p=${_vr_p%.git}
  case "$_vr_p" in ''|*[!A-Za-z0-9._/-]*|*/*/*|/*|*/|*..*) return 1 ;; */*) ;; *) return 1 ;; esac
  _vb_repo=$_vr_p
}
# _ce_vb_prelude: gitleaks resolved, then the hardening, then the mode and host refusals (V1-V4). Sets _vb_t, _vb_rem, _vb_repo.
_ce_vb_prelude() {
  if [ "${_ce_hd_pre-0}" != 1 ]; then _ce_gl_init; contrib_harden; fi   # main has already done both, before its first external command (F5)
  _vb_t=$_ce_hd_t
  if ! command -v git > /dev/null 2>&1; then printf 'evidence: git not found in the system PATH\n' >&2; return 2; fi
  if [ -z "$_vb_t" ]; then printf 'evidence: not inside a git clone\n' >&2; return 2; fi
  if ! _ce_kmload; then printf 'evidence: kit-mode-lib.sh was not found beside this script\n' >&2; return 2; fi
  _vb_ans=''
  if _vb_rem=$(kit_remote "$_vb_t" 2> /dev/null); then
    # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
    _vb_ans=$($KIT_MODE_FN "$_vb_t" "$_vb_rem" 2> /dev/null)
  fi
  case "$_vb_ans" in
    adopted) printf "adopted: the team's CI is the evidence\n" >&2; return 2 ;;
    'contributor definite') ;;
    *) printf 'mode unverified; rerun when the remote answers\n' >&2; return 2 ;;
  esac
  _vb_url=$(kit_remote_url "$_vb_t" "$_vb_rem" 2> /dev/null) || _vb_url=''
  if ! _ce_vb_repo "$_vb_url"; then printf 'evidence: this forge host is not supported yet\n' >&2; return 2; fi
}
# _ce_vb_trunk: the pinned trunk, for a run with no PR: the remote's HEAD branch as the clone knows it, and nothing else (E11 item 1: no main or master guess; the verb refuses, rc 2, when <remote>/HEAD is missing).
_ce_vb_trunk() {
  _vt_s=$(git -C "$_vb_t" symbolic-ref -q "refs/remotes/$_vb_rem/HEAD" 2> /dev/null) || _vt_s=''
  case "$_vt_s" in "refs/remotes/$_vb_rem/"?*) _vb_base=${_vt_s#"refs/remotes/$_vb_rem/"}; return 0 ;; esac   # MUT-TRUNKHEAD
  return 1
}
# _ce_vb_pr <n>: the PR's head sha and base branch, from one GET of pulls/<n> through the forge seam.
_ce_vb_pr() {
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  $CE_GH_FN api "repos/$_vb_repo/pulls/$1" > "$_ce_d/vb.pr" 2> /dev/null || return 1
  _vb_prh=$(jq -r '.head.sha // empty' "$_ce_d/vb.pr" 2> /dev/null) || return 1
  _vb_base=$(jq -r '.base.ref // empty' "$_ce_d/vb.pr" 2> /dev/null) || return 1
  _ce_ishex "$_vb_prh" 40 40 || return 1
  [ -n "$_vb_base" ]
}
# _ce_vb_target: sets _vb_h (the gates' head), _vb_prh, _vb_base, _vb_mb and the listing of the changed paths, mb..head, in vb.list.
_ce_vb_target() {
  _vb_h=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)
  if ! _ce_ishex "$_vb_h" 40 40; then printf 'evidence: the clone has no commit to report on\n' >&2; return 2; fi
  _vb_gh=$_vb_h
  _vb_prh=''
  if [ -n "$_vb_n" ]; then
    if ! command -v jq > /dev/null 2>&1; then printf 'evidence: jq is not available (not found, or its directory failed the PATH rule)\n' >&2; return 2; fi
    _ce_vb_pr "$_vb_n" || { printf 'evidence: could not read PR %s from the forge\n' "$_vb_n" >&2; return 2; }
  elif ! _ce_vb_trunk; then
    printf 'evidence: the trunk is not known in this clone; fetch the team remote first\n' >&2
    return 2
  fi
  _ce_vb_range
}
# _ce_vb_range: from _vb_t, _vb_base and _vb_h: the merge base _vb_mb and the changed paths, mb..head, in vb.list. Shared by the verb and --check.
_ce_vb_range() {
  _ce_scan_args "$_vb_t" "$_vb_base" "$_vb_h" || { printf 'evidence: the base branch name is not usable\n' >&2; return 2; }
  _vb_mb=$(contrib_merge_base "$_vb_t" "$_vb_base" "$_vb_h") || _vb_mb=''
  : > "$_ce_d/vb.list"
  if [ -n "$_vb_mb" ]; then   # NUL-separated and unquoted (m2), as contrib_workflow_count reads it: a non-ASCII path reaches the class gate by its real name
    if git -C "$_vb_t" -c core.quotePath=false diff --name-only --no-renames -z --no-textconv --no-ext-diff "$_vb_mb..$_vb_h" > "$_ce_d/vb.listz" 2> /dev/null; then
      tr '\000' '\n' < "$_ce_d/vb.listz" > "$_ce_d/vb.list"
    else
      _vb_mb=''
    fi
  fi
  return 0
}
_ce_vb_moved() { printf "the clone's head moved during the run; rerun\n" >&2; }
# _ce_vb_class_read <trunk> <list file>: one class reading. Sets _vc_tok (the class, or notrun:...) and _vc_rc; only one exact class line in the gate's output counts.
_ce_vb_class_read() {
  # --mode and --remote: P4a-1's promotion-readiness refuses --target without --mode (its O7); the verb runs only in contributor mode (the prelude)
  $CE_GATE_FN promotion-readiness --class --target "$_vb_t" --trunk "$1" --mode contributor --remote "$_vb_rem" --changed "$2" > "$_ce_d/vb.g" 2>&1 < /dev/null
  _vc_rc=$?
  _vc_tok="notrun:error rc $_vc_rc"
  [ "$_vc_rc" -eq 0 ] || return 0
  _vc_l=$(LC_ALL=C grep -ax -e ordinary -e sensitive -e control-plane "$_ce_d/vb.g")
  case "$_vc_l" in ordinary|sensitive|control-plane) _vc_tok=$_vc_l ;; *) _vc_tok='notrun:error rc 2'; _vc_rc=2 ;; esac
}
# _ce_vb_rank <class>: 0 ordinary, 1 sensitive, 2 control-plane (the class order).
_ce_vb_rank() {
  case "$1" in ordinary) printf '0' ;; sensitive) printf '1' ;; control-plane) printf '2' ;; *) printf '3' ;; esac
}
# _ce_vb_class_def: the second reading's inputs (E11 item 3, E12 item 9): the branch <remote>/HEAD names, when it is not the base, with its merge base and the paths mb..head in vb.dlist.
#   rc 0 there is a second reading to take (_cd_b is that branch) | 1 there is none (<remote>/HEAD is not known here, or names the base) | 2 it should be taken and cannot be.
_ce_vb_class_def() {
  _cd_s=$(git -C "$_vb_t" symbolic-ref -q "refs/remotes/$_vb_rem/HEAD" 2> /dev/null) || return 1
  case "$_cd_s" in "refs/remotes/$_vb_rem/"?*) _cd_b=${_cd_s#"refs/remotes/$_vb_rem/"} ;; *) return 1 ;; esac
  [ "$_cd_b" != "$_vb_base" ] || return 1
  _ce_basename_ok "$_cd_b" || return 2
  _cd_mb=$(contrib_merge_base "$_vb_t" "$_cd_b" "$_vb_h") || return 2
  git -C "$_vb_t" -c core.quotePath=false diff --name-only --no-renames -z --no-textconv --no-ext-diff "$_cd_mb..$_vb_h" > "$_ce_d/vb.dlistz" 2> /dev/null || return 2
  tr '\000' '\n' < "$_ce_d/vb.dlistz" > "$_ce_d/vb.dlist"
}
# _ce_vb_class: the class gate. The token and its rc go to CE_B_CLASS and CE_B_CLASS_RC. The class is the HIGHER of two readings: against the PR's base, and against the
#   branch <remote>/HEAD names (E11 item 3, E12 item 9), so retargeting a PR at a side branch cannot lower it. With no PR, or a PR on the default branch, there is one reading.
_ce_vb_class() {
  if [ -z "$_vb_mb" ]; then CE_B_CLASS='notrun:no merge base'; CE_B_CLASS_RC=2; return 0; fi
  _ce_vb_class_read "$_vb_base" "$_ce_d/vb.list"
  CE_B_CLASS=$_vc_tok
  CE_B_CLASS_RC=$_vc_rc
  [ "$_vc_rc" -eq 0 ] || return 0
  _ce_vb_class_def; _cd_r=$?
  [ "$_cd_r" -ne 1 ] || return 0
  if [ "$_cd_r" -ne 0 ]; then CE_B_CLASS='notrun:no merge base'; CE_B_CLASS_RC=2; return 0; fi
  _ce_vb_class_read "$_cd_b" "$_ce_d/vb.dlist"
  if [ "$_vc_rc" -ne 0 ]; then CE_B_CLASS=$_vc_tok; CE_B_CLASS_RC=$_vc_rc; return 0; fi
  if [ "$(_ce_vb_rank "$_vc_tok")" -gt "$(_ce_vb_rank "$CE_B_CLASS")" ]; then CE_B_CLASS=$_vc_tok; fi   # MUT-CLASSHI
}
# _ce_vb_gate <gate> <args...>: runs one gate through the seam. Sets _vb_tok to pass:0:<K> (K = the lines of its output holding `not run (`) or fail:<rc> (E3).
_ce_vb_gate() {
  $CE_GATE_FN "$@" > "$_ce_d/vb.g" 2>&1 < /dev/null
  _vg_rc=$?
  if [ "$_vg_rc" -ne 0 ]; then _vb_tok="fail:$_vg_rc"; return 0; fi
  _vg_k=$(LC_ALL=C grep -ac 'not run (' "$_ce_d/vb.g")
  _ce_isint "$_vg_k" || _vg_k=0
  _vb_tok="pass:0:$_vg_k"
}
# _ce_vb_gates: the HEAD bracket (PE1) around the gate calls. A moved head is rc 2 and no block.
_ce_vb_gates() {
  _vb_h2=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)
  if [ "$_vb_h2" != "$_vb_gh" ]; then _ce_vb_moved; return 2; fi
  _ce_vb_class
  _ce_vb_gate loop-state --target "$_vb_t" --trunk "$_vb_base" --head "$_vb_h"; CE_B_LS=$_vb_tok
  _ce_vb_gate review-lane --target "$_vb_t" --trunk "$_vb_base" --head "$_vb_h"; CE_B_RL=$_vb_tok
  _ce_vb_gate ceremony-binding --target "$_vb_t" --trunk "$_vb_base"; CE_B_CB=$_vb_tok
  _vb_h3=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)   # MUT-HEADAFTER
  if [ "$_vb_h3" != "$_vb_gh" ]; then _ce_vb_moved; return 2; fi
  return 0
}
_ce_vb_utc() {   # now, as YYYY-MM-DDTHH:MM:SSZ; empty when the clock gives no number
  # shellcheck disable=SC2086 # the seam names a command, and is left unquoted on purpose
  _vu_n=$($CE_NOW_FN 2> /dev/null)
  case "$_vu_n" in ''|*[!0-9]*) return 0 ;; esac
  _ce_epoch_utc "$_vu_n"
}
_ce_vb_scan() {   # CE_B_SCAN and CE_B_ALLOW from contrib_scan; its stderr (the report path, on findings) passes through
  contrib_scan "$_vb_t" "$_vb_base" "$_vb_h" > "$_ce_d/vb.scan" 2> "$_ce_d/vb.scanerr"
  _vs_rc=$?
  cat "$_ce_d/vb.scanerr" >&2
  CE_B_ALLOW=''
  if [ "$_vs_rc" -ne 0 ]; then CE_B_SCAN="notrun:scan error rc $_vs_rc"; return 0; fi
  CE_B_SCAN=$(sed -n 1p "$_ce_d/vb.scan")
  CE_B_ALLOW=$(sed -n 2p "$_ce_d/vb.scan")
  if _ce_hd_dropped gitleaks && [ "$CE_B_SCAN" = 'notrun:gitleaks missing' ]; then CE_B_SCAN='notrun:tool missing'; fi
}
# _ce_home: the home directory from the account database (getent, else macOS dscl), never $HOME. [E] not measured on every platform.
_ce_home() {
  _eh_u=$(id -u 2> /dev/null) || return 1
  _eh_r=$(getent passwd "$_eh_u" 2> /dev/null | cut -d: -f6)
  if [ -z "$_eh_r" ]; then _eh_r=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2> /dev/null | sed -n 's/^NFSHomeDirectory: //p'); fi
  case "$_eh_r" in /*) printf '%s' "$_eh_r" ;; esac
}
# _ce_vb_ledger: CE_LEDGER when empty, per plan A7 [assumed, P3b not built]: <home>/.sparkwright/clones/<sha256 of the realpath of the git common dir>/pushed.
_ce_vb_ledger() {
  [ -z "$CE_LEDGER" ] || return 0
  _vl_h=$CE_HOME
  [ -n "$_vl_h" ] || _vl_h=$(_ce_home)
  [ -n "$_vl_h" ] || return 0
  _vl_c=$(cd "$_vb_t" 2> /dev/null && cd "$(git rev-parse --git-common-dir 2> /dev/null)" 2> /dev/null && pwd -P) || return 0
  _vl_k=$(printf '%s' "$_vl_c" | _ce_sha256) || return 0
  _ce_ishex "$_vl_k" 64 64 || return 0
  CE_LEDGER="$_vl_h/.sparkwright/clones/$_vl_k/pushed"
}
_ce_vb_ci() {   # CE_B_CI, CE_B_CI_NAMES, CE_B_CI_UTC from contrib_ci_state; `no PR yet` without a PR. With a PR, jq and the forge reader were already needed to read it.
  CE_B_CI_NAMES=''
  if [ -z "$_vb_n" ]; then CE_B_CI=nopr; CE_B_CI_UTC=$(_ce_vb_utc); return 0; fi
  _ce_vb_ledger
  contrib_ci_state "$_vb_repo" "$_vb_n" "$_vb_h" > "$_ce_d/vb.ci" 2> /dev/null
  _vc_rc=$?
  CE_B_CI_UTC=$(_ce_vb_utc)
  _vc_v=$(tail -n 1 "$_ce_d/vb.ci")
  if [ "$_vc_rc" -ne 0 ]; then CE_B_CI=error; return 0; fi
  case "${_vc_v%% *}" in
    green) CE_B_CI=green ;;
    notrun|refuse|pending) CE_B_CI=${_vc_v%% *}; case "$_vc_v" in *' '*) CE_B_CI_NAMES=${_vc_v#* } ;; esac ;;
    none) CE_B_CI=nocheck; CE_B_CI_UTC=${_vc_v#* } ;;
    unknown) CE_B_CI=unknown ;;
    *) CE_B_CI=error ;;
  esac
}
_ce_vb_kit() {   # the kit's version: the first line of VERSION at the kit root
  _kv_r=$(_ce_kitroot)
  if [ -n "$_kv_r" ] && [ -r "$_kv_r/VERSION" ]; then sed -n 1p "$_kv_r/VERSION"; fi
}
# _ce_vb_fill: the rest of the renderer's variables. The records and GO lines are `none` until P4b and P8 wire in (plan A8 and A9: their functions are not built).
_ce_vb_fill() {
  CE_B_STATUS=draft; CE_B_STATUS_UTC=$(_ce_vb_utc); CE_B_RUN_UTC=$CE_B_STATUS_UTC
  CE_B_HEAD=$_vb_h; CE_B_PRHEAD=none
  if [ -n "$_vb_prh" ]; then if [ "$_vb_prh" = "$_vb_h" ]; then CE_B_PRHEAD=same; else CE_B_PRHEAD=$_vb_prh; fi; fi
  CE_B_KIT=$(_ce_vb_kit)
  CE_B_REC_DESIGN=none; CE_B_REC_PLAN=none; CE_B_REC_REVIEW=none; CE_B_GO_DESIGN=none; CE_B_GO_READY=nonedraft
  CE_B_EOL=lf
}
_ce_vb_sep() {   # the one blank line after the template: its last line ends, then an empty line (two terminators when the last one was missing)
  _vp_c=$(tail -c 1 "$_ce_d/vb.tmpl" | od -An -tx1 | tr -d ' \n')
  if [ "$_vp_c" = 0a ]; then printf '\n'; else printf '\n\n'; fi
}
# _ce_vb_compute <out file>: the gates, the scan, the workflow count, team CI, the fill and the render, for _vb_h, into <out>. The verb and --check both call it.
#   rc 2 when the head moved; else the renderer's rc.
_ce_vb_compute() {
  _ce_vb_gates || return 2
  _ce_vb_scan
  CE_B_WF=$(contrib_workflow_count "$_vb_t" "$_vb_mb" "$_vb_h" 2> /dev/null) || CE_B_WF='notrun:error rc 2'
  _ce_vb_ci
  _ce_vb_fill
  contrib_render_block > "$1"
}
_ce_vb_run() {
  _ce_vb_args "$@" || { _ce_usage; return 2; }
  _ce_vb_prelude || return 2
  if [ "$_vb_check" = 1 ]; then contrib_check_block "$_vb_n"; return $?; fi
  _ce_vb_target || return 2
  _vb_tp=1
  if [ "$_vb_body" = 1 ] && contrib_template "$_vb_t" "$_vb_base" > "$_ce_d/vb.tmpl"; then _vb_tp=0; fi
  _ce_vb_compute "$_ce_d/vb.blk" || return $?
  if [ "$_vb_tp" = 0 ] && [ -s "$_ce_d/vb.tmpl" ]; then cat "$_ce_d/vb.tmpl"; _ce_vb_sep; fi
  cat "$_ce_d/vb.blk"
}
# contrib_verb <args>: the verb. Needs a work dir (_ce_d: main makes it with _ce_workdir). It writes nothing in the clone, the outbox, the PR or the ledger;
#   its temp files are $_ce_d/vb.* (removed here) and the scan's private dir. rc 0 whenever a block rendered; 2 = usage, a refusal, or the head moved.
contrib_verb() {
  _ce_vb_run "$@"
  _vb_rc=$?
  if [ -n "${_ce_d-}" ]; then rm -f "$_ce_d"/vb.* 2> /dev/null; fi
  return "$_vb_rc"
}

# ---- the check (T1e part 2; design 1.1 `--check`, errata E2 and E3) ----
# _ce_cb_get <text> <prefix>: the rest of the first line of the text that starts with the prefix; nothing when there is none.
_ce_cb_get() {
  printf '%s\n' "$1" | awk -v p="$2" 'index($0, p) == 1 { print substr($0, length(p) + 1); exit }'
}
# _ce_cb_open <body file>: step 1. Sets _cb_reg (the kit region, markers included, CRs dropped) and _cb_bh (its head field), by T1d's marker parser (_ce_wr_scan).
#   rc 0 | 1 no region | 2 damaged markers (or an unreadable file) | 3 a region with no usable head field.
_ce_cb_open() {
  [ -f "${1-}" ] || return 2
  _ce_wr_scan "$1" || return 2
  case "$_wr_seq" in be) ;; -) return 1 ;; *) return 2 ;; esac
  _cb_reg=$(tail -c +$((_wr_bs + 1)) "$1" | head -c $((_wr_ee - _wr_bs)) | tr -d '\r')
  _cb_bh=$(_ce_cb_get "$_cb_reg" '    head: ')
  _cb_bh=${_cb_bh%% *}
  _ce_ishex "$_cb_bh" 40 40 || return 3
}
_ce_cb_head_core() {
  _ce_cb_open "${1-}"
  case $? in
    0) printf '%s\n' "$_cb_bh"; return 0 ;;
    1) return 1 ;;
  esac
  return 2
}
# contrib_block_head <body file>: prints the block's 40-hex head field. rc 1 when there is no block; rc 2 when the markers are damaged (or the region has no usable head field).
contrib_block_head() { ( LC_ALL=C; export LC_ALL; _ce_cb_head_core "$@" ); }

_ce_cb_noread() { printf 'evidence: could not read PR %s from the forge\n' "$_vb_n" >&2; return 2; }
# _ce_cb_read: step 1's read: the PR's body (byte for byte, through the writer's own reader), head and base branch, into $_ce_d/vb.ck. Sets _vb_prh and _vb_base.
_ce_cb_read() {
  if ! command -v jq > /dev/null 2>&1; then printf 'evidence: jq is not available (not found, or its directory failed the PATH rule)\n' >&2; return 2; fi
  _wr_d=$_ce_d/vb.ck
  mkdir -p "$_wr_d" || return 2
  _ce_wr_read "$_vb_repo" "$_vb_n" "$_wr_d/body" || { _ce_cb_noread; return 2; }
  _vb_prh=$(jq -r '.head.sha // empty' "$_wr_d/pr.json" 2> /dev/null) || _vb_prh=''
  _vb_base=$(jq -r '.base.ref // empty' "$_wr_d/pr.json" 2> /dev/null) || _vb_base=''
  if ! _ce_ishex "$_vb_prh" 40 40 || [ -z "$_vb_base" ]; then _ce_cb_noread; return 2; fi
}
# _ce_cb_fresh: step 3. A fresh render at the PR's head by the verb's own computation (_ce_vb_range, _ce_vb_compute), into $_ce_d/vb.ck/fresh. Runs no fetch.
#   The gates are called with --head <the PR's head>; the head bracket still guards the clone's own HEAD (_vb_gh).
_ce_cb_fresh() {
  if ! git -C "$_vb_t" cat-file -e "$_vb_prh^{commit}" 2> /dev/null; then
    printf 'evidence: the PR head is not in this clone; fetch the PR head first\n' >&2
    return 2
  fi
  _cf_cur=$(git -C "$_vb_t" rev-parse HEAD 2> /dev/null)
  if [ "$_cf_cur" != "$_vb_prh" ]; then   # M2: the gates read the work tree; they are not run at a head the clone has not checked out
    printf 'evidence: the clone is not at the PR head; check out the PR head first\n' >&2
    return 2
  fi
  if [ -n "$CE_RCOUNT_FILE" ]; then printf 'render\n' >> "$CE_RCOUNT_FILE"; fi
  _vb_h=$_vb_prh
  _vb_gh=$_vb_prh
  _ce_vb_range || return 2
  _ce_vb_compute "$_ce_d/vb.ck/fresh"
}
_ce_cb_flag() { _cb_bad="${_cb_bad:+$_cb_bad, }$1"; }
# _ce_cb_cmp <field name> <line prefix>: step 4's fixed-field compare. A draft copy's `not run (no PR yet)` claims nothing and is accepted.
_ce_cb_cmp() {
  _cb_cb=$(_ce_cb_get "$_cb_reg" "$2")
  _cb_cf=$(_ce_cb_get "$_cb_fr" "$2")
  [ "$_cb_cb" = "$_cb_cf" ] && return 0
  [ "$_cb_draft" = 1 ] && [ "$_cb_cb" = 'not run (no PR yet)' ] && return 0
  _ce_cb_flag "$1"
}
# _ce_cb_nrec <gate> <sha> <scope or empty>: how many records on that commit carry `gate: <gate>` (and `scope: <scope>`). [ASSUMED shape, see the header]
_ce_cb_nrec() {
  if ! _ce_ishex "$2" 7 40; then printf '0\n'; return 0; fi
  _cn_c=$(git -C "$_vb_t" rev-parse --verify -q "$2^{commit}" 2> /dev/null) || _cn_c=''
  if [ -z "$_cn_c" ]; then printf '0\n'; return 0; fi
  git -C "$_vb_t" notes --ref=promotions show "$_cn_c" 2> /dev/null | awk -v g="gate: $1" -v s="scope: $3" '
    BEGIN { RS = ""; FS = "\n" }
    { hg = 0; hs = (s == "scope: "); for (i = 1; i <= NF; i++) { if ($i == g) hg = 1; if ($i == s) hs = 1 } if (hg && hs) n++ }
    END { print n + 0 }'
}
# _ce_cb_always: rc 0 when the repo's contrib.conf makes the ready GO required for every class. [ASSUMED shape, see the header] A malformed file reads as always.
_ce_cb_always() {
  if [ -z "$CE_REPO_ROOT" ]; then
    _ca_h=$CE_HOME
    [ -n "$_ca_h" ] || _ca_h=$(_ce_home)
    [ -n "$_ca_h" ] || return 1
    CE_REPO_ROOT="$_ca_h/.sparkwright/repos/github.com/$_vb_repo"
  fi
  _ca_f=$CE_REPO_ROOT/contrib.conf
  [ -e "$_ca_f" ] || return 1
  [ -f "$_ca_f" ] && [ -r "$_ca_f" ] || return 0
  _ca_n=0
  _ca_v=''
  while IFS= read -r _ca_l || [ -n "$_ca_l" ]; do
    _ca_l=${_ca_l%"$_ce_cr"}
    case "$_ca_l" in 'ready-go:'*) _ca_n=$((_ca_n + 1)); _ca_v=${_ca_l#ready-go:} ;; esac
  done < "$_ca_f"
  _ca_v=${_ca_v#"${_ca_v%%[![:space:]]*}"}
  _ca_v=${_ca_v%"${_ca_v##*[![:space:]]}"}
  [ "$_ca_n" -eq 0 ] && return 1
  [ "$_ca_n" -eq 1 ] && [ "$_ca_v" = class ] && return 1
  return 0
}
# _ce_cb_ordinary: the fresh render's class is ordinary and no `ready-go: always` is set.
_ce_cb_ordinary() {
  case "$(_ce_cb_get "$_cb_fr" '    class: ')" in 'ordinary, derived by '*) ;; *) return 1 ;; esac
  ! _ce_cb_always
}
# _ce_cb_anc <sha>: A2. The sha names a commit that is the PR head or an ancestor of it; a GO on any other commit is not accepted, record or not.
_ce_cb_anc() {
  _ao_c=$(git -C "$_vb_t" rev-parse --verify -q "$1^{commit}" 2> /dev/null) || return 1
  git -C "$_vb_t" merge-base --is-ancestor "$_ao_c" "$_vb_prh" 2> /dev/null
}
# _ce_cb_go: the GO line is a claim. `none` claims nothing; `design GO on <sha>` needs a design record on <sha>, and <sha> in the PR head's history (A2).
_ce_cb_go() {
  _cb_go=$(_ce_cb_get "$_cb_reg" '    GO: ')
  case "$_cb_go" in
    none) return 0 ;;
    'design GO on '*', attested, local')
      _cb_gs=${_cb_go#design GO on }
      _cb_gs=${_cb_gs%, attested, local}
      [ "$(_ce_cb_nrec design "$_cb_gs" '')" -ge 1 ] && _ce_cb_anc "$_cb_gs" && return 0 ;;
  esac
  _ce_cb_flag GO
}
# _ce_cb_rgo: the ready GO line is a claim (design 1.1 step 4, with Gap 4's two values).
_ce_cb_rgo() {
  _cb_rg=$(_ce_cb_get "$_cb_reg" '    ready GO: ')
  case "$_cb_rg" in
    'none (draft copy)'|'none; GO needed since ready') return 0 ;;
    'not required (ordinary)') _ce_cb_ordinary && return 0 ;;
    'on '*', attested, local')
      _cb_rs=${_cb_rg#on }
      _cb_rs=${_cb_rs%, attested, local}
      [ "$_cb_rs" = "$_cb_bh" ] && [ "$(_ce_cb_nrec ready "$_cb_rs" "PR-$_vb_n")" = 1 ] && _ce_cb_anc "$_cb_rs" && return 0 ;;
    'on '*'; head moved, GO not renewed')
      _cb_rs=${_cb_rg#on }
      _cb_rs=${_cb_rs%; head moved, GO not renewed}
      [ "$(_ce_cb_nrec ready "$_cb_rs" "PR-$_vb_n")" = 1 ] && _ce_cb_anc "$_cb_rs" && return 0 ;;
  esac
  _ce_cb_flag 'ready GO'
}
# _ce_cb_tail: step 6's two lines, outside the rc. The block's own words are printed only through contrib_safe.
_ce_cb_tail() {
  _cb_tl='    team CI (read from the forge at '
  _cb_t1=$(_ce_cb_get "$_cb_reg" "$_cb_tl")
  _cb_t2=$(_ce_cb_get "$_cb_fr" "$_cb_tl")
  _cb_tx=${_cb_t1%%')'*}
  _cb_tu=$(_ce_utc "$_cb_tx")
  _cb_tx=${_cb_t1#*'): '}
  _cb_tb=$(contrib_safe "$_cb_tx")
  _cb_tx=${_cb_t2#*'): '}
  _cb_tn=$(contrib_safe "$_cb_tx")
  [ -n "$_cb_tb" ] || _cb_tb='no line'
  _cb_ts=$(git -C "$_vb_t" rev-parse --short "refs/remotes/$_vb_rem/$_vb_base" 2> /dev/null) || _cb_ts=''
  [ -n "$_cb_ts" ] || _cb_ts=unknown
  printf 'team CI now %s; block said %s at %s\n' "$_cb_tn" "$_cb_tb" "$_cb_tu"
  printf 'checked against trunk %s and the local records\n' "$_cb_ts"
}
_ce_cb_compare() {
  _cb_fr=$(cat "$_ce_d/vb.ck/fresh")
  _cb_bad=''
  _cb_draft=0
  case "$(_ce_cb_get "$_cb_reg" '    status: ')" in 'draft copy'*) _cb_draft=1 ;; esac
  _ce_cb_cmp class '    class: '
  _ce_cb_cmp loop-state '      loop-state: '
  _ce_cb_cmp review-lane '      review-lane: '
  _ce_cb_cmp ceremony-binding '      ceremony-binding: '
  _ce_cb_cmp 'secret scan' '      secret scan (in the team clone): '
  _ce_cb_cmp 'workflow files' '    workflow files: '
  _ce_cb_cmp 'design record' '      design: '
  _ce_cb_cmp 'plan record' '      plan: '
  _ce_cb_cmp 'review record' '      review: '
  _ce_cb_go
  _ce_cb_rgo
  if [ -z "$_cb_bad" ]; then printf 'matches\n'; _cb_cr=0; else printf 'disagrees: %s\n' "$_cb_bad"; _cb_cr=1; fi
  _ce_cb_tail
  return "$_cb_cr"
}
_ce_cb_core() {
  if [ -z "${_ce_d-}" ] || [ ! -d "$_ce_d" ]; then printf 'evidence: no work dir\n' >&2; return 2; fi
  [ -z "${1-}" ] || _vb_n=$1
  _ce_isint "${_vb_n-}" || { _ce_usage; return 2; }
  _ce_cb_read || return 2
  _ce_cb_open "$_ce_d/vb.ck/body"
  case $? in
    1) printf 'no kit block\n'; return 1 ;;
    2) printf 'damaged markers\n'; return 1 ;;
    3) printf 'disagrees: head\n'; return 1 ;;
  esac
  if [ "$_cb_bh" != "$_vb_prh" ]; then printf 'stale: block head %s, PR head %s\n' "$_cb_bh" "$_vb_prh"; return 1; fi   # MUT-STALE
  _ce_cb_fresh || return $?
  _ce_cb_compare
}
# contrib_check_block <n>: `evidence --check`, design 1.1 steps 1-6, after the verb's prelude (which sets _vb_t, _vb_rem, _vb_repo, _vb_n). Needs the verb's work dir (_ce_d).
#   Read-only: GETs through $CE_GH_FN, git reads, the scan's private report; no forge write, no git write, no fetch. It runs in a subshell, under LC_ALL=C like the writer.
contrib_check_block() {
  (
    LC_ALL=C
    export LC_ALL
    trap '_ce_tmpclean' EXIT   # F2: a subshell resets the run's traps; these clean the scan dir (never the work dir) when a signal or the end comes
    trap '_ce_sig' INT TERM
    _ce_cb_core "${1-}"
    _cb_rc=$?
    if [ -n "${_ce_d-}" ]; then rm -rf "$_ce_d/vb.ck"; fi
    exit "$_cb_rc"
  )
}

# ---- selftest ----
_ce_nfail=0
_ce_ncell=0
_ce_t() {   # <id> <rc> [detail]: record one cell
  _ce_ncell=$((_ce_ncell + 1))
  if [ "$2" -eq 0 ]; then printf 'PASS %s\n' "$1"; else printf 'FAIL %s%s%s\n' "$1" "${3:+ ($3)}" "${_cx_diag:+ [verb stderr: $(_cx_e)]}"; _ce_nfail=$((_ce_nfail + 1)); fi
}
_cx_e() { head -n 2 "$_ce_d/cx.err" 2> /dev/null | tr '\n' '|'; }   # the first two lines of the last verb or template run's stderr (verb cells only)
_ce_render() { contrib_render_block > "$_ce_d/out" 2>/dev/null; }
_ce_has() { grep -Fxq -- "$1" "$_ce_d/out"; }       # an exact line is present
_ce_hasnot() { ! grep -Fq -- "$1" "$_ce_d/out"; }   # a substring is absent
_ce_lineno() { grep -Fxn -- "$1" "$_ce_d/out" | cut -d: -f1; }
_ce_base() {
  CE_B_STATUS=ready; CE_B_STATUS_UTC=2026-12-08T10:00:00Z
  CE_B_HEAD=$_ce_head; CE_B_PRHEAD=same; CE_B_KIT=3.251.0
  CE_B_CLASS=sensitive; CE_B_CLASS_RC=0
  CE_B_LS=pass:0:0; CE_B_RL=pass:0:0; CE_B_CB=fail:1
  CE_B_SCAN=clean; CE_B_ALLOW=2; CE_B_WF=count:2
  CE_B_CI=green; CE_B_CI_NAMES=''; CE_B_CI_UTC=2026-12-08T10:00:05Z
  CE_B_REC_DESIGN=$_ce_h64; CE_B_REC_PLAN=none; CE_B_REC_REVIEW=$_ce_h64
  CE_B_GO_DESIGN=$_ce_g40; CE_B_GO_READY=on:$_ce_head
  CE_B_RUN_UTC=2026-12-08T10:00:03Z; CE_B_EOL=lf
}
_ce_expected() {
  cat <<EOF
<!-- kit-evidence:begin -->
<details><summary>kit evidence for 1234567890ab</summary>

    kit evidence (author's attestation)
    status: written by sparkwright ready at 2026-12-08T10:00:00Z
    valid for head 1234567890ab only; stale if the PR head differs
    head: $_ce_head   PR head: same   mode: contributor   kit: 3.251.0
    class: sensitive, derived by promotion-readiness --class (rc 0)
    gates:
      loop-state: pass, rc 0
      review-lane: pass, rc 0
      ceremony-binding: fail, rc 1
      secret scan (in the team clone): clean, 2 lines marked gitleaks:allow
    workflow files: 2 changed, applied by the person (attested)
    team CI (read from the forge at 2026-12-08T10:00:05Z): green
    records (attested, local; hashes only):
      design: sha256:$_ce_h64
      plan: none
      review: sha256:$_ce_h64
    GO: design GO on $_ce_g40, attested, local
    ready GO: on $_ce_head, attested, local
    measured: the gate and scan lines, run by the kit at 2026-12-08T10:00:03Z
    read from the forge: the team CI line
    attested: the records and GO lines, the workflow files line, and this block as a whole

</details>
<!-- kit-evidence:end -->
EOF
}
_ce_maxlen() {   # longest line of the render, into _ce_mx
  _ce_mx=0
  while IFS= read -r _ml_l; do
    [ "${#_ml_l}" -gt "$_ce_mx" ] && _ce_mx=${#_ml_l}
  done < "$_ce_d/out"
}
_ce_indent_ok() {   # every non-blank line from <summary> to </details> starts with four spaces (B9)
  _in_s=0; _in_bad=0; _in_n=0
  while IFS= read -r _in_l; do
    case "$_in_l" in *'</details>'*) _in_s=0 ;; esac
    if [ "$_in_s" -eq 1 ]; then
      _in_n=$((_in_n + 1))
      case "$_in_l" in '') ;; '    '*) ;; *) _in_bad=1 ;; esac
    fi
    case "$_in_l" in *'<summary>'*) _in_s=1 ;; esac
  done < "$_ce_d/out"
  [ "$_in_bad" -eq 0 ] && [ "$_in_n" -ge 20 ]
}

_ce_cells_block() {
  _ce_base; _ce_render; _ce_t G0 $? "baseline render rc"
  _ce_expected > "$_ce_d/expect"; cmp -s "$_ce_d/expect" "$_ce_d/out"; _ce_t G1 $? "baseline differs from design section 2 + E2 + E3"
  # B1: hostile tokens, none of it reaches the block
  _ce_base
  CE_B_CLASS=/home/u/x; CE_B_LS='pass:0:0 /home/u/x'; CE_B_RL='notrun:/home/u/x'; CE_B_CB=records/design.md
  CE_B_SCAN='findings:/home/u/x'; CE_B_ALLOW=/home/u/x; CE_B_WF='notrun:records/design.md'; CE_B_KIT=/home/u/x
  CE_B_REC_DESIGN=records/design.md; CE_B_GO_DESIGN=records/design.md; CE_B_GO_READY=on:/home/u/x
  _ce_render; _b1=$?
  { [ "$_b1" -eq 0 ] && _ce_hasnot /home/u/x && _ce_hasnot records/design.md && _ce_hasnot design.md; }; _ce_t B1 $? "a path or file name reached the block"
  # B3: a class outside the three renders not run; a listed reason is kept
  _ce_base; CE_B_CLASS=critical; _ce_render
  { _ce_has '    class: not run (error rc 2)' && _ce_hasnot critical; }; _ce_t B3 $? "class outside the vocabulary"
  _ce_base; CE_B_CLASS=notrun:mode; _ce_render
  _ce_has '    class: not run (mode)'; _ce_t B3b $? "listed reason kept"
  # B4, B5
  _ce_base; CE_B_PRHEAD=none; _ce_render
  grep -Fq 'PR head: none' "$_ce_d/out"; _ce_t B4 $? "PR head: none"
  _ce_base; _ce_render
  { _ce_has '<details><summary>kit evidence for 1234567890ab</summary>' && _ce_has '    valid for head 1234567890ab only; stale if the PR head differs'; }; _ce_t B5 $? "head in summary and valid-for line"
  # B6: the three status lines and the ordinary GO line
  _ce_base; CE_B_STATUS=draft; CE_B_GO_READY=nonedraft; _ce_render
  { _ce_has '    status: draft copy: not re-verified, rendered 2026-12-08T10:00:00Z' && _ce_has '    ready GO: none (draft copy)'; }; _ce_t B6a $? "draft status"
  _ce_base; CE_B_STATUS=ready; _ce_render
  _ce_has '    status: written by sparkwright ready at 2026-12-08T10:00:00Z'; _ce_t B6b $? "ready status"
  _ce_base; CE_B_STATUS=rerender; CE_B_GO_READY=notreq; _ce_render
  { _ce_has '    status: re-rendered after ready at 2026-12-08T10:00:00Z' && _ce_has '    ready GO: not required (ordinary)'; }; _ce_t B6c $? "re-rendered status and ordinary GO line"
}
_ce_cells_block2() {
  # B7: a line over 200 characters is capped
  _ce_base; CE_B_CI=refuse; CE_B_CI_NAMES=$(printf '%0300d' 0 | tr 0 x); _ce_render; _ce_maxlen
  { [ "$_ce_mx" -le 200 ] && grep -Fq '    team CI (read from the forge at' "$_ce_d/out"; }; _ce_t B7 $? "a line is over 200 characters"
  _b7=$(contrib_safe "$(printf '%0300d' 0 | tr 0 x)")
  [ "${#_b7}" -eq 200 ]
  # shellcheck disable=SC2319 # $? is the test's result, read on purpose
  _ce_t B7b $? "contrib_safe cap"
  # B8: records are a hash or none, never a name
  _ce_base; CE_B_REC_DESIGN=records/design.md; CE_B_REC_PLAN=sha256:abc; CE_B_REC_REVIEW=$_ce_h64; _ce_render
  { _ce_has '      design: none' && _ce_has '      plan: none' && _ce_has "      review: sha256:$_ce_h64" && _ce_hasnot design.md; }; _ce_t B8 $? "records line"
  # B9: indentation
  _ce_base; _ce_render; _ce_indent_ok; _ce_t B9 $? "a line between summary and details is not indented four spaces"
  # terminator is a parameter
  _ce_base; CE_B_EOL=crlf; _ce_render
  _a=$(( $(wc -l < "$_ce_d/out") )); _c=$(( $(tr -cd '\r' < "$_ce_d/out" | wc -c) ))
  { [ "$_a" -gt 0 ] && [ "$_a" -eq "$_c" ]; }
  # shellcheck disable=SC2319 # $? is the test's result, read on purpose
  _ce_t TERM1 $? "crlf: every line ends CRLF"
  _ce_base; _ce_render; _c=$(( $(tr -cd '\r' < "$_ce_d/out" | wc -c) ))
  [ "$_c" -eq 0 ]; _ce_t TERM2 $? "lf: no CR"
  # a bad head prints nothing and returns 2
  _ce_base; CE_B_HEAD=zz; contrib_render_block > "$_ce_d/out" 2>/dev/null; _h0=$?
  { [ "$_h0" -eq 2 ] && [ ! -s "$_ce_d/out" ]; }; _ce_t H0 $? "bad head"
  # the vocabulary: an unknown CI kind and a non-count K are not rendered
  _ce_base; CE_B_CI=weird; CE_B_LS=pass:0:x; _ce_render
  { _ce_has '    team CI (read from the forge at 2026-12-08T10:00:05Z): not run (error rc 2)' && _ce_has '      loop-state: not run (error rc 2)'; }; _ce_t V1 $? "unknown values"
  # m5: the verdict kind `unknown` (an unknown check state) is its own reason, not error rc 2
  _ce_base; CE_B_CI=unknown; _ce_render
  _ce_has '    team CI (read from the forge at 2026-12-08T10:00:05Z): not run (unknown state)'; _ce_t V1u $? "unknown state"
}
_ce_cells_safe() {
  # B2: each stripped code point, and C0 and C1, inside a check name
  _sp_list='\001 \033 \177 \302\200 \302\237 \330\234 \342\200\213 \342\200\214 \342\200\215 \342\200\216 \342\200\217 \342\200\250 \342\200\251 \342\200\252 \342\200\253 \342\200\254 \342\200\255 \342\200\256 \342\201\240 \342\201\246 \342\201\247 \342\201\250 \342\201\251 \357\273\277'
  _b2bad=''
  for _sp in $_sp_list; do
    _v=$(contrib_safe "$(printf "ab${_sp}cd")")
    [ "$_v" = abcd ] || _b2bad="$_b2bad $_sp"
  done
  [ -z "$_b2bad" ]
  # shellcheck disable=SC2319 # $? is the test's result, read on purpose
  _ce_t B2 $? "not stripped:$_b2bad"
  _kept=$(printf 'ab\303\251\342\200\260\342\201\237cd')
  [ "$(contrib_safe "$_kept")" = "$_kept" ]
  # shellcheck disable=SC2319 # $? is the test's result, read on purpose
  _ce_t B2k $? "a legitimate character was stripped"
  _ce_base; CE_B_CI=refuse; CE_B_CI_NAMES=$(printf 'ci\342\200\256-ab\033cd'); _ce_render
  _ce_has '    team CI (read from the forge at 2026-12-08T10:00:05Z): refuse ci-abcd'; _ce_t B2r $? "check name rendered safe"
  _nest=$(printf 'a\342\200\342\200\213\213b')
  [ "$(contrib_safe "$_nest")" = ab ]; _ce_t B2n $? "nested sequence survived"
  _ce_cells_safe_ranges
}
# M1 (Designer ruling relayed by lane A, 2026-12-09): the strip set is Unicode 16.0 Default_Ignorable_Code_Point minus U+00AD, plus U+FFF9-FFFB. One strip cell per range edge
#   (the first and the last code point of each range; the ones B2 already covers are not repeated), and a keep cell for the neighbour just outside each edge.
_ce_cells_safe_ranges() {
  for _sr in 034F=315217 115F=341205237 1160=341205240 17B4=341236264 17B5=341236265 180B=341240213 180F=341240217 206F=342201257 3164=343205244 FE00=357270200 FE0F=357270217 \
    FFA0=357276240 FFF0=357277260 FFF9=357277271 FFFA=357277272 FFFB=357277273 1BCA0=360233262240 1BCA3=360233262243 1D173=360235205263 1D17A=360235205272 \
    E0000=363240200200 E01EF=363240207257 E0FFF=363240277277; do
    _ce_strip_one "B2s.${_sr%%=*}" "U+${_sr%%=*}" "$(_ce_oct "${_sr#*=}")"
  done
  for _sr in 034E=315216 0350=315220 061B=330233 061D=330235 115E=341205236 1161=341205241 17B3=341236263 17B6=341236266 180A=341240212 1810=341240220 200A=342200212 2010=342200220 \
    2030=342200260 205F=342201237 2070=342201260 3163=343205243 3165=343205245 FDFF=357267277 FE10=357270220 FEFE=357273276 FF00=357274200 FF9F=357276237 FFA1=357276241 FFEF=357277257 \
    FFFC=357277274 1BC9F=360233262237 1BCA4=360233262244 1D172=360235205262 1D17B=360235205273 DFFFF=363237277277 E1000=363241200200; do
    _ce_keep_one "B2k.${_sr%%=*}" "U+${_sr%%=*}" "$(_ce_oct "${_sr#*=}")"
  done
}
_ce_oct() {   # <octal digits, three per byte>: the printf escape string, e.g. 315217 -> \315\217
  _co_i=$1; _co_o=''
  while [ -n "$_co_i" ]; do _co_b=${_co_i%"${_co_i#???}"}; _co_i=${_co_i#???}; _co_o="$_co_o\\$_co_b"; done
  printf '%s' "$_co_o"
}
_ce_strip_one() {   # <cell id> <label> <printf octal bytes>: the bytes vanish from contrib_safe's output and the text around them stays
  _ss_v=$(contrib_safe "$(printf "ab${3}cd")")
  [ "$_ss_v" = abcd ]; _ce_t "$1" $? "$2 was not stripped, or its neighbours were"
}
_ce_keep_one() {   # <cell id> <label> <printf octal bytes>: the bytes come out of contrib_safe unchanged, with the text around them
  _ss_k=$(printf "ab${3}cd")
  [ "$(contrib_safe "$_ss_k")" = "$_ss_k" ]; _ce_t "$1" $? "$2 was stripped but is outside the strip set"
}
_ce_cells_e() {
  # E3: a gate that passed with legs not run says so
  _ce_base; CE_B_LS=pass:0:2; _ce_render
  _ce_has '      loop-state: pass, rc 0 (2 legs not run)'; _ce_t E3a $? "two not-run legs"
  _ce_base; CE_B_LS=pass:0:0; _ce_render
  { _ce_has '      loop-state: pass, rc 0' && _ce_hasnot 'legs not run'; }; _ce_t E3b $? "no not-run legs"
  # E2: the workflow-files line, its place, and the attested line (W5)
  _ce_base; CE_B_WF=none; _ce_render
  _ce_has '    workflow files: none'; _ce_t W1r $? "none"
  _ce_base; CE_B_WF=count:2; _ce_render
  { _ce_has '    workflow files: 2 changed, applied by the person (attested)' && _ce_hasnot '.yml'; }; _ce_t W2r $? "two changed, no name"
  _ce_base; CE_B_WF='notrun:no merge base'; _ce_render
  _ce_has '    workflow files: not run (no merge base)'; _ce_t W3r $? "no merge base"
  _ce_base; _ce_render
  _ce_has '    attested: the records and GO lines, the workflow files line, and this block as a whole'; _ce_t W5 $? "attested line names the workflow-files line"
  _w1=$(_ce_lineno '      secret scan (in the team clone): clean, 2 lines marked gitleaks:allow'); _w2=$(_ce_lineno '    workflow files: 2 changed, applied by the person (attested)')
  { [ -n "$_w1" ] && [ -n "$_w2" ] && [ "$_w2" -eq $((_w1 + 1)) ]; }; _ce_t WPOS $? "workflow line follows the secret-scan line"
}
# ---- team CI cells (T1b): a stubbed forge reader, fixtures keyed by endpoint and page, a fixed clock and a fixture ledger ----
# _ce_gh_stub: the selftest's CE_GH_FN. Logs its argv, serves $_ce_d/fx/<endpoint>[-all].<page> (check-runs without filter=latest read <endpoint>-all),
#   else an empty answer in the live shape (the status endpoint's top-level state says pending when there are no contexts).
_ce_gh_stub() {
  printf '%s\n' "$*" >> "$_ce_d/gh.log"
  case "${1-}:${2-}" in   # the writer's cells (T1d): a stateful fake PR body
    api:repos/*/pulls/*) _ce_pr_get; return $? ;;
    pr:edit) shift 2; _ce_pr_edit "$@"; return $? ;;
  esac
  [ "${1-}" = api ] || return 1
  _gs_ep=${2#*/commits/*/}
  _gs_ep=${_gs_ep%%\?*}
  case "$2" in *'&page='*) _gs_pg=${2##*&page=}; _gs_pg=${_gs_pg%%&*} ;; *) _gs_pg=1 ;; esac
  _gs_sfx=''
  case "$_gs_ep:$2" in check-runs:*filter=latest*) ;; check-runs:*) _gs_sfx=-all ;; esac
  _gs_f="$_ce_d/fx/$_gs_ep$_gs_sfx.$_gs_pg"
  if [ -f "$_gs_f" ]; then cat "$_gs_f"; return 0; fi
  case "$_gs_ep" in
    check-runs) printf '{"total_count":0,"check_runs":[]}\n' ;;
    status) printf '{"state":"pending","total_count":0,"statuses":[]}\n' ;;
    check-suites) printf '{"total_count":0,"check_suites":[]}\n' ;;
    *) return 1 ;;
  esac
}
# The fake PR: its body is $_ce_d/pr.body (a pr.null file makes the served body null); every GET counts in pr.reads and then calls $_ce_pr_hook <read number>
#   (which may change the body for the next read); every `pr edit` replaces the body with the file it was given and logs a line in pr.edits.
_ce_pr_get() {
  _pr_n=$(cat "$_ce_d/pr.reads" 2> /dev/null)
  _pr_n=$((${_pr_n:-0} + 1))
  printf '%s\n' "$_pr_n" > "$_ce_d/pr.reads"
  if [ -e "$_ce_d/pr.null" ]; then printf '{"number":7,"body":null}\n'
  else jq -n --rawfile b "$_ce_d/pr.body" '{number: 7, body: $b}'; fi
  _pr_rc=$?
  if [ -n "${_ce_pr_hook-}" ]; then "$_ce_pr_hook" "$_pr_n"; fi
  return "$_pr_rc"
}
_ce_pr_edit() {   # <n> -R <owner/repo> --body-file <file>
  [ "$#" -eq 5 ] && [ "$2" = -R ] && [ "$4" = --body-file ] && [ -f "$5" ] || return 1
  cp "$5" "$_ce_d/pr.body" || return 1
  rm -f "$_ce_d/pr.null"
  printf '%s\n' "$5" >> "$_ce_d/pr.edits"
}
_ce_ci_now() { printf '%s' "$_ce_ci_nowv"; }
_ce_ci_eq() { [ "$1" = "$2" ]; }
_ce_ci_reset() { rm -rf "$_ce_d/fx"; mkdir -p "$_ce_d/fx"; : > "$_ce_d/gh.log"; : > "$_ce_d/ledger"; }
# _ce_ci_ledger <age in seconds> [sha]: one confirmed entry for the head (or the sha given), that many seconds before the fixed clock.
_ce_ci_ledger() {
  printf 'confirmed rid1 refs/heads/b %s ck1 %s\n' "${2:-$_ce_head}" "$((_ce_ci_nowv - $1))" > "$_ce_d/ledger"
}
# _ce_ci_runs <fixture> <name=state>...: a check-runs page; a state that is a status (queued...) is a status, any other is the conclusion of a completed run.
_ce_ci_runs() {
  _cr_f=$1; shift
  jq -n '[$ARGS.positional[] | split("=") | .[1] as $s | {name: .[0], status: (if ($s | IN("queued","in_progress","waiting","requested","pending")) then $s else "completed" end), conclusion: (if ($s | IN("queued","in_progress","waiting","requested","pending")) then null else $s end)}] | {total_count: length, check_runs: .}' --args "$@" > "$_ce_d/fx/$_cr_f"
}
# _ce_ci_stat <fixture> <context=state>...: a status page whose top-level state is always pending (it must never be read).
_ce_ci_stat() {
  _cr_f=$1; shift
  jq -n '[$ARGS.positional[] | split("=") | {context: .[0], state: .[1]}] | {state: "pending", total_count: length, statuses: .}' --args "$@" > "$_ce_d/fx/$_cr_f"
}
# _ce_ci_suites <fixture> <app:status:count>...: a check-suites page.
_ce_ci_suites() {
  _cr_f=$1; shift
  jq -n '[$ARGS.positional[] | split(":") | {app: {slug: .[0]}, status: .[1], latest_check_runs_count: (.[2] | tonumber)}] | {total_count: length, check_suites: .}' --args "$@" > "$_ce_d/fx/$_cr_f"
}
_ce_ci_run() {   # the verdict is the last line of the output
  contrib_ci_state o/r 7 "$_ce_head" > "$_ce_d/ci.out" 2> /dev/null
  _ce_cv=$(tail -n 1 "$_ce_d/ci.out")
}
_ce_ci_is() { _ce_ci_eq "$_ce_cv" "$2"; _ce_t "$1" $? "got [$_ce_cv]"; }
_ce_ci_hl() { grep -Fxq -- "$1" "$_ce_d/ci.out"; }   # an exact output line is present
_ce_cells_ci_a() {
  # C1: green; the detail lines
  _ce_ci_reset; _ce_ci_runs check-runs.1 build=success; _ce_ci_stat status.1 ci/x=success; _ce_ci_run
  _ce_ci_is C1 green
  { _ce_ci_hl 'run green success build' && _ce_ci_hl 'status green success ci/x'; }; _ce_t C1d $? "detail lines"
  # C2: refuse, each named
  _ce_ci_reset; _ce_ci_runs check-runs.1 r1=failure r2=timed_out r3=cancelled r4=action_required r5=startup_failure r6=stale; _ce_ci_stat status.1 s1=failure s2=error; _ce_ci_run
  _ce_ci_is C2 'refuse r1 r2 r3 r4 r5 r6 s1 s2'
  # C3: pending, each named
  _ce_ci_reset; _ce_ci_runs check-runs.1 p1=queued p2=in_progress p3=waiting p4=requested p5=pending; _ce_ci_stat status.1 p6=pending; _ce_ci_run
  _ce_ci_is C3 'pending p1 p2 p3 p4 p5 p6'
  # C4: neutral and skipped are never green
  _ce_ci_reset; _ce_ci_runs check-runs.1 n1=neutral; _ce_ci_run
  _ce_ci_is C4 'notrun n1'
  _ce_ci_reset; _ce_ci_runs check-runs.1 n2=skipped; _ce_ci_run
  _ce_ci_is C4b 'notrun n2'
  # C5: an unknown context state
  _ce_ci_reset; _ce_ci_stat status.1 s1=bogus; _ce_ci_run
  _ce_ci_is C5 'unknown bogus'
  # C6: latest only: the old failure is served only to a request without filter=latest
  _ce_ci_reset; _ce_ci_runs check-runs-all.1 build=failure; _ce_ci_runs check-runs.1 build=success; _ce_ci_run
  _ce_ci_is C6 green
  # C7: cross-suite: a push run and a pull_request run with one job name, one failed
  _ce_ci_reset; _ce_ci_runs check-runs.1 build=success build=failure; _ce_ci_run
  _ce_ci_is C7 'refuse build'
  # C8: every check not run
  _ce_ci_reset; _ce_ci_runs check-runs.1 n1=neutral n2=skipped; _ce_ci_run
  _ce_ci_is C8 'notrun n1 n2'
  # C9: green plus not run is green, with the not-run names listed
  _ce_ci_reset; _ce_ci_runs check-runs.1 g=success n=neutral; _ce_ci_run
  _ce_ci_is C9 green
  _ce_ci_hl 'note not-run: n'; _ce_t C9n $? "not-run names listed"
  # C10: pending names each pending check or context, and a queued suite when nothing else was reported
  _ce_ci_reset; _ce_ci_runs check-runs.1 p=queued; _ce_ci_stat status.1 c=pending; _ce_ci_run
  _ce_ci_is C10 'pending p c'
  _ce_ci_reset; _ce_ci_ledger 200; _ce_ci_suites check-suites.1 app:queued:3; _ce_ci_run
  _ce_ci_is C10s 'pending app'
}
_ce_cells_ci_b() {
  # C11: nothing reported, the ledger entry 60 s old: pending
  _ce_ci_reset; _ce_ci_ledger 60; _ce_ci_run
  _ce_ci_is C11 pending
  _ce_ci_reset; _ce_ci_ledger 60; _ce_ci_suites check-suites.1 q:queued:0; _ce_ci_run
  _ce_ci_is C11q 'pending q'
  # C12: 121 s old, no busy suite: `none <UTC>` with the clock's UTC (m1; the renderer's own kind is nocheck); 120 s is old enough
  _ce_ci_reset; _ce_ci_ledger 121; _ce_ci_run
  _ce_ci_is C12 'none 2026-12-08T10:00:00Z'
  _ce_ci_reset; _ce_ci_ledger 120; _ce_ci_run
  _ce_ci_is C12b 'none 2026-12-08T10:00:00Z'
  # C13: no confirmed ledger entry for the head
  _ce_ci_reset; _ce_ci_run
  _ce_ci_is C13 'pending no-confirmed-push'
  _ce_ci_reset; _ce_ci_ledger 500 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; _ce_ci_run
  _ce_ci_is C13b 'pending no-confirmed-push'
  # C14: a queued suite with no check runs does not block; one with runs gives pending <suite>; a finished one does not block
  _ce_ci_reset; _ce_ci_ledger 200; _ce_ci_suites check-suites.1 a:queued:0; _ce_ci_run
  _ce_ci_is C14 'none 2026-12-08T10:00:00Z'
  _ce_ci_reset; _ce_ci_ledger 200; _ce_ci_suites check-suites.1 a:queued:0 b:queued:2; _ce_ci_run
  _ce_ci_is C14b 'pending b'
  _ce_ci_reset; _ce_ci_ledger 200; _ce_ci_suites check-suites.1 c:completed:5; _ce_ci_run
  _ce_ci_is C14c 'none 2026-12-08T10:00:00Z'
  # C15: zero status contexts (top-level state pending, as the live forge answers) and green check runs: green
  _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  printf '{"state":"pending","total_count":0,"statuses":[]}\n' > "$_ce_d/fx/status.1"; _ce_ci_run
  _ce_ci_is C15 green
}
_ce_cells_ci_c() {
  # C16: 101 contexts, only the 101st failing: page 2 is read
  _ce_ci_reset
  jq -n '{state: "pending", total_count: 101, statuses: [range(100) | {context: "c\(.)", state: "success"}]}' > "$_ce_d/fx/status.1"
  jq -n '{state: "pending", total_count: 101, statuses: [{context: "c100", state: "failure"}]}' > "$_ce_d/fx/status.2"
  _ce_ci_run
  _ce_ci_is C16 'refuse c100'
  # C17, C18: more than 1000 runs, or more than 1000 contexts
  _ce_ci_reset; printf '{"total_count":1001,"check_runs":[]}\n' > "$_ce_d/fx/check-runs.1"; _ce_ci_run
  _ce_ci_is C17 'unknown many-checks'
  _ce_ci_reset; printf '{"state":"pending","total_count":1001,"statuses":[]}\n' > "$_ce_d/fx/status.1"; _ce_ci_run
  _ce_ci_is C18 'unknown many-checks'
  # C19: an unknown state
  _ce_ci_reset; _ce_ci_runs check-runs.1 x=mystery; _ce_ci_run
  _ce_ci_is C19 'unknown mystery'
  # C20: every call is `api` GET on a literal repos/<owner>/<repo>/commits/<sha>/ path: no placeholder, no method flag, no -f/-F/--input; all three endpoints
  _ce_ci_reset; _ce_ci_ledger 200; _ce_ci_run
  _c20t=$(( $(wc -l < "$_ce_d/gh.log") )); _c20g=$(( $(grep -c "^api repos/o/r/commits/$_ce_head/" "$_ce_d/gh.log") ))
  { [ "$_c20t" -ge 3 ] && [ "$_c20t" -eq "$_c20g" ] && grep -q 'check-runs?' "$_ce_d/gh.log" && grep -q '/status?' "$_ce_d/gh.log" && grep -q 'check-suites?' "$_ce_d/gh.log" && ! grep -Eq ' -[A-Za-z]| --|[{}]' "$_ce_d/gh.log"; }; _ce_t C20 $? "calls: $_c20t, literal: $_c20g"
  # C21: precedence: refuse, then unknown, then pending
  _ce_ci_reset; _ce_ci_runs check-runs.1 r=failure u=mystery p=queued; _ce_ci_run
  _ce_ci_is C21 'refuse r'
  _ce_ci_reset; _ce_ci_runs check-runs.1 u=mystery p=queued; _ce_ci_run
  _ce_ci_is C21b 'unknown mystery'
}
_ce_cells_ci() {
  CE_GH_FN=_ce_gh_stub; CE_LEDGER=$_ce_d/ledger; CE_NOW_FN=_ce_ci_now
  _ce_ci_nowv=1796724000   # 2026-12-08T10:00:00Z
  _ce_cells_ci_a; _ce_cells_ci_b; _ce_cells_ci_c
  CE_GH_FN=gh; CE_LEDGER=''; CE_NOW_FN=_ce_now
}
# ---- scan and workflow-count cells (T1c) ----
# A cell asserts through _ce_ck <id> <detail> <command...>, so no `$?` is read after a test.
_ce_ck() {
  _ck_id=$1; _ck_dt=$2
  shift 2
  "$@"
  _ce_t "$_ck_id" $? "$_ck_dt"
}
_ce_eq() { [ "$1" = "$2" ]; }
_ce_fhas() { grep -Fq -- "$2" "$1"; }
_ce_fhasnot() { ! grep -Fq -- "$2" "$1"; }
_ce_nodir() { for _nd in "$@"; do [ ! -e "$_nd" ] || return 1; done; }   # no argument names an existing path (a glob that matched nothing stays literal)
_ce_selfpath() { case "$CE_SELF" in /*) printf '%s' "$CE_SELF" ;; *) printf '%s/%s' "$(pwd)" "$CE_SELF" ;; esac; }
# Fixtures: a team clone at $_ce_d/fx-<name> with one remote (origin), a base commit that becomes refs/remotes/origin/main, and the work on branch `work`.
_ce_fx_git() {
  _fg_d=$1
  shift
  git -C "$_fg_d" -c user.name=selftest -c user.email=selftest@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}
_ce_fx_init() {   # <name>: sets _fx_t
  _fx_t=$_ce_d/fx-$1
  rm -rf "$_fx_t"
  mkdir -p "$_fx_t"
  git init -q "$_fx_t" > /dev/null 2>&1
  git -C "$_fx_t" symbolic-ref HEAD refs/heads/main
  git -C "$_fx_t" remote add origin https://example.com/o/r.git
}
_ce_fx_commit() {
  _ce_fx_git "$_fx_t" add -A > /dev/null 2>&1
  _ce_fx_git "$_fx_t" commit -q -m "$1" > /dev/null 2>&1
}
_ce_fx_base() {   # commits what is in the tree as the base; sets _fx_mb
  printf 'base\n' > "$_fx_t/README"
  _ce_fx_commit base
  git -C "$_fx_t" update-ref refs/remotes/origin/main HEAD
  _fx_mb=$(git -C "$_fx_t" rev-parse HEAD)
  git -C "$_fx_t" checkout -q -b work > /dev/null 2>&1
}
_ce_fx_work() {   # commits what is in the tree on `work`; sets _fx_h
  _ce_fx_commit "${1:-work}"
  _fx_h=$(git -C "$_fx_t" rev-parse HEAD)
}
_ce_fx_put() {   # <path> <content>
  case "$1" in */*) mkdir -p "$_fx_t/${1%/*}" ;; esac
  printf '%s\n' "$2" > "$_fx_t/$1"
}
# Synthetic secrets, generated at run time and never written out literally. The private-key block's BEGIN and END markers are assembled with %s, as
# conformance/secret-scan-wired.sh does, so the kit's own secret scan never sees a whole marker in this file.
_ce_secret() {   # <file>: a private-key block with a random body; _ce_probe gets 40 characters of the body
  {
    printf -- '-----BEGIN %s KEY-----\n' 'PRIVATE'
    head -c 300 /dev/urandom | base64 | tr -d '\n'
    printf '\n-----END %s KEY-----\n' 'PRIVATE'
  } > "$1"
  _ce_probe=$(sed -n 2p "$1" | cut -c1-40)
}
_ce_akia() { printf 'AKIA%s' "$(head -c 800 /dev/urandom | LC_ALL=C tr -dc 'A-Z2-7' | cut -c1-16)"; }
# _ce_stub_gl <file> <version text> <action>: a gitleaks stub. `version` prints the text. Any other call records its argv, the last argument (the source),
#   the --log-opts value, the cwd, the GITLEAKS_CONFIG* env, and copies the config and ignore files it was given; then it runs <action> (sh text that may use $rpt and $D).
_ce_stub_gl() {
  cat > "$1" <<EOF
#!/bin/sh
if [ "\$1" = version ]; then echo '$2'; exit 0; fi
D='$_ce_d'
printf '%s\n' "\$@" > "\$D/stub.argv"
src=''
for a in "\$@"; do src=\$a; done
rpt=''; cfg=''; ign=''; lo=''
while [ \$# -gt 0 ]; do
  case "\$1" in
    --config) cfg=\$2; shift 2 ;;
    --gitleaks-ignore-path) ign=\$2; shift 2 ;;
    --report-path) rpt=\$2; shift 2 ;;
    --report-format|--exit-code) shift 2 ;;
    --log-opts=*) lo=\${1#--log-opts=}; shift ;;
    *) shift ;;
  esac
done
printf '%s\n' "\$src" > "\$D/stub.src"
printf '%s\n' "\$lo" > "\$D/stub.lo"
pwd > "\$D/stub.cwd"
cp "\$cfg" "\$D/stub.cfg"
cp "\$ign" "\$D/stub.ign"
env | grep '^GITLEAKS_CONFIG' > "\$D/stub.env"
$3
EOF
  chmod +x "$1"
}
_ce_sc_stubs() {
  mkdir -p "$_ce_d/stubs"
  _ce_stub_gl "$_ce_d/stubs/gl-ok" 8.24.3 'printf "[]\n" > "$rpt"; exit 0'
  _ce_stub_gl "$_ce_d/stubs/gl-ver" 8.24.2 'exit 9'
  _ce_stub_gl "$_ce_d/stubs/gl-find" 8.24.3 'printf "[{\"a\":1},{\"a\":2}]\n" > "$rpt"; exit 1'
  _ce_stub_gl "$_ce_d/stubs/gl-noise" 8.24.3 'echo SWSENTINEL-OUT; echo SWSENTINEL-ERR >&2; printf "[]\n" > "$rpt"; exit 0'
  _ce_stub_gl "$_ce_d/stubs/gl-noisef" 8.24.3 'echo SWSENTINEL-OUT; echo SWSENTINEL-ERR >&2; printf "[{\"a\":1}]\n" > "$rpt"; exit 1'
  _ce_stub_gl "$_ce_d/stubs/gl-norpt" 8.24.3 'exit 0'
  _ce_stub_gl "$_ce_d/stubs/gl-emptyrpt" 8.24.3 ': > "$rpt"; exit 0'
  _ce_stub_gl "$_ce_d/stubs/gl-slow" 8.24.3 ': > "$D/stub.started"; exec sleep 30'
  _ce_stub_gl "$_ce_d/stubs/gl-msg" 8.24.3 'cp "$D/f10.rpt" "$rpt"; exit 1'
}
_ce_sc_env() {   # the scan cells' environment: no user git config, scan dirs under the selftest dir, no gitleaks env
  GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_NOSYSTEM=1; export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  mkdir -p "$_ce_d/tmp"
  TMPDIR=$_ce_d/tmp; export TMPDIR
}
_ce_sc_tmpclean() { rm -rf "$_ce_d/tmp"; mkdir -p "$_ce_d/tmp"; rm -f "$_ce_d"/stub.*; }
_ce_sc_run() {   # [<base ref>]: scan _fx_t at _fx_h; sets _xc_rc, _xc_tok, _xc_allow
  contrib_scan "$_fx_t" "${1:-main}" "$_fx_h" > "$_ce_d/scan.out" 2> "$_ce_d/scan.err"
  _xc_rc=$?
  _xc_tok=$(sed -n 1p "$_ce_d/scan.out")
  _xc_allow=$(sed -n 2p "$_ce_d/scan.out")
}
_ce_sc_is() { _ce_ck "$1" "got [$_xc_tok] rc $_xc_rc" _ce_eq "$_xc_tok" "$2"; }
_ce_sc_fx_a() {   # a base config and ignore file, and a different pair in the work tree (committed on `work`)
  _ce_fx_init a
  printf '# BASEMARK\n[extend]\nuseDefault = true\n' > "$_fx_t/.gitleaks.toml"
  printf 'base-ignore-marker\n' > "$_fx_t/.gitleaksignore"
  _ce_fx_base
  printf '# WTMARK\n[extend]\nuseDefault = true\n' > "$_fx_t/.gitleaks.toml"
  printf 'wt-ignore-marker\n' > "$_fx_t/.gitleaksignore"
  printf 'work\n' > "$_fx_t/work.txt"
  _ce_fx_work
}
_ce_x1() { _ce_fhas "$_ce_d/stub.cfg" BASEMARK && ! _ce_fhas "$_ce_d/stub.cfg" WTMARK && _ce_fhas "$_ce_d/stub.ign" base-ignore-marker && ! _ce_fhas "$_ce_d/stub.ign" wt-ignore-marker; }
_ce_x2() {
  _x2s=$(cat "$_ce_d/stub.src")
  case "$_x2s" in "$_ce_d"/tmp/sparkwright-scan-*/src.git) [ "$_x2s" != "$_fx_t" ] ;; *) return 1 ;; esac
}
_ce_x3() { [ "$(cat "$_ce_d/stub.lo")" = "--no-textconv --no-ext-diff $_fx_mb..$_fx_h" ]; }
_ce_x4() { case "$(cat "$_ce_d/stub.cwd")" in */sparkwright-scan-*) return 0 ;; esac; return 1; }
_ce_nosentinel() { ! grep -Fq SWSENTINEL "$_ce_d/scan.out" "$_ce_d/scan.err"; }
_ce_kept() {   # a dir holding the report and no bare copy
  for _kd in "$_ce_d"/tmp/sparkwright-scan-*; do
    if [ -f "$_kd/report.json" ] && [ ! -e "$_kd/src.git" ]; then return 0; fi
  done
  return 1
}
# The stubbed scan cells (S12, S19s, S20, S24s, S25, S26 and the argument cells X1-X5, S1s): what the scan hands gitleaks, and what it does with the answer.
_ce_cells_scan_a() {
  _ce_sp=$(_ce_selfpath)
  _ce_sc_env; _ce_sc_stubs
  CE_GITLEAKS=$_ce_d/stubs/gl-ok
  _ce_sc_tmpclean; _ce_sc_fx_a
  GITLEAKS_CONFIG=/nonexistent/a.toml; GITLEAKS_CONFIG_TOML='# env'; export GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  _ce_sc_run main
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  _ce_sc_is S19s clean
  _ce_ck S19t "a clean run left a scan dir" _ce_nodir "$_ce_d"/tmp/sparkwright-scan-*
  _ce_ck X1 "the scan config or ignore file is not the base ref's" _ce_x1
  _ce_ck X2 "gitleaks was not pointed at the bare copy" _ce_x2
  _ce_ck X3 "--log-opts is not --no-textconv --no-ext-diff <mb>..<head>" _ce_x3
  _ce_ck X4 "gitleaks did not run with the scan dir as cwd" _ce_x4
  _ce_ck X5 "GITLEAKS_CONFIG or GITLEAKS_CONFIG_TOML reached gitleaks" [ ! -s "$_ce_d/stub.env" ]
  CE_GITLEAKS=$_ce_d/stubs/gl-ver; _ce_sc_tmpclean; _ce_sc_run main
  _ce_sc_is S12 'notrun:gitleaks version'
  _ce_ck S12n "gitleaks ran a scan despite its version" [ ! -e "$_ce_d/stub.src" ]
  CE_GITLEAKS=$_ce_d/stubs/none; _ce_sc_run main
  _ce_sc_is S20 'notrun:gitleaks missing'
  CE_GITLEAKS=''; _ce_sc_run main
  _ce_sc_is S20b 'notrun:gitleaks missing'
  CE_GITLEAKS=$_ce_d/stubs/gl-ok; _ce_sc_run nosuchbranch
  _ce_sc_is S24s 'notrun:no merge base'
}
_ce_cells_scan_b() {   # S25, S26, S1s (a stubbed finding, its retention and its stderr line)
  _ce_sc_env
  CE_GITLEAKS=$_ce_d/stubs/gl-noise; _ce_sc_tmpclean; _ce_sc_run main
  _ce_sc_is S25 clean
  _ce_ck S25o "gitleaks output reached the verb's stdout or stderr" _ce_nosentinel
  CE_GITLEAKS=$_ce_d/stubs/gl-noisef; _ce_sc_tmpclean; _ce_sc_run main
  _ce_sc_is S25f findings:1
  _ce_ck S25g "gitleaks output reached the verb's stdout or stderr (findings)" _ce_nosentinel
  CE_GITLEAKS=$_ce_d/stubs/gl-norpt; _ce_sc_tmpclean; _ce_sc_run main
  _ce_sc_is S26 'notrun:scan error rc 0'
  CE_GITLEAKS=$_ce_d/stubs/gl-emptyrpt; _ce_sc_run main
  _ce_sc_is S26b 'notrun:scan error rc 0'
  CE_GITLEAKS=$_ce_d/stubs/gl-find; _ce_sc_tmpclean; _ce_sc_run main
  _ce_sc_is S1s findings:2
  _ce_ck S1t "a findings run must keep its report and drop the bare copy" _ce_kept
  _ce_ck S1u "stderr names the report" _ce_fhas "$_ce_d/scan.err" 'the secret scan found 2 items; see '
  _ce_cells_scan_c
  _ce_cells_sweep
  _ce_cells_term
  CE_GITLEAKS=''
}
_ce_f1names() { [ "$(ls -A "${_ce_rpt%/*}" | tr '\n' ' ')" = 'config.toml ignore report.json ' ]; }
_ce_f1noprobe() { ! grep -rFq -- "$_f1p" "${_ce_rpt%/*}"; }
_ce_f10ok() { [ -f "$_ce_rpt" ] && ! grep -rFq -- "$_f10p" "${_ce_rpt%/*}" && grep -Fq '"File"' "$_ce_rpt" && [ "$(ls -l "$_ce_rpt" | cut -c1-10)" = '-rw-------' ]; }
_ce_f3ok() { _ce_fhas "$_ce_d/stub.cfg" TRUNKMARK && ! _ce_fhas "$_ce_d/stub.cfg" PRBASEMARK; }
_ce_cells_scan_c() {   # F1 (stub level), F10, F3, F7, m9: the scan's retention, policy source, extend parser and base names, against stubs
  _f1p=SWF1$(head -c 800 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-16)
  _f10p=SWF10$(head -c 800 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-16)
  jq -n --arg p "$_f10p" '[{Message: $p, Author: $p, Email: $p, File: "f.txt"}]' > "$_ce_d/f10.rpt"
  _ce_sc_tmpclean; _ce_fx_init f1; _ce_fx_base
  printf 'token = %s\n' "$_f1p" > "$_fx_t/f.txt"; _ce_fx_work
  CE_GITLEAKS=$_ce_d/stubs/gl-msg; _ce_sc_run main
  _ce_sc_is F1s findings:1
  _ce_rpt=$(sed -n 's/.*; see //p' "$_ce_d/scan.err")
  _ce_ck F1n "the kept scan dir holds more than report.json, config.toml and ignore (an allow.txt, a bare copy)" _ce_f1names
  _ce_ck F1p "a line of the scanned diff reached the kept scan dir" _ce_f1noprobe
  _ce_ck F10 "the kept report holds a commit message, author or email, lost its other fields, or is not mode 0600" _ce_f10ok
  # the allow count is made without a file: two added lines marked gitleaks:allow are still counted
  _ce_sc_tmpclean; _ce_fx_init f1a; _ce_fx_base
  printf 'a # gitleaks:allow\nb\n' > "$_fx_t/a.txt"; printf 'c # gitleaks:allow\n' > "$_fx_t/c.txt"; _ce_fx_work
  CE_GITLEAKS=$_ce_d/stubs/gl-ok; _ce_sc_run main
  _ce_sc_is F1a clean
  _ce_ck F1ac "the allow count is [$_xc_allow], wanted 2" _ce_eq "$_xc_allow" 2
  # F3: the policy comes from the pinned trunk (origin/main), not from the base the PR names (origin/dev)
  _ce_sc_tmpclean; _ce_fx_init f3
  printf '# TRUNKMARK\n[extend]\nuseDefault = true\n' > "$_fx_t/.gitleaks.toml"
  _ce_fx_base
  printf '# PRBASEMARK\n[extend]\nuseDefault = true\n' > "$_fx_t/.gitleaks.toml"; _ce_fx_work dev
  git -C "$_fx_t" update-ref refs/remotes/origin/dev HEAD
  printf 'x\n' > "$_fx_t/work.txt"; _ce_fx_work
  _ce_sc_run dev
  _ce_sc_is F3s clean
  _ce_ck F3 "the scan policy was read from the PR's base, not the pinned trunk" _ce_f3ok
  # F7: the extend parser fails closed; a bare [extend] header and one plain path stay allowed
  _f7r='notrun:scan policy extends a path'
  _ce_sc_pol F7a "$_f7r" 'extend = { path = "rules/a.toml" }' rules/a.toml '# x'
  _ce_sc_pol F7b "$_f7r" "$(printf '[ extend ]\npath = "rules/a.toml"')" rules/a.toml '# x'
  _ce_sc_pol F7c "$_f7r" "$(printf '[extend]\n"path" = "rules/a.toml"')" rules/a.toml '# x'
  _ce_sc_pol F7d "$_f7r" "$(printf "[extend]\npath = '''rules/a.toml'''")" rules/a.toml '# x'
  _ce_sc_pol F7e clean "$(printf '[extend]\nuseDefault = true')"
  _ce_sc_pol F7f clean "$(printf '[extend]\npath = "rules/a.toml"')" rules/a.toml '# x'
  # F7g-F7j: a basic-string key or header spelled with escapes is refused; a backslash in a value (a rule regex) is not
  _ce_sc_pol F7g "$_f7r" '"extend" = { path = "p" }' p '# x'
  _ce_sc_pol F7h "$_f7r" "$(printf '["extend"]\npath = "p"')" p '# x'
  # F7i/F7j spell the escape with printf (backslash, then u0065), so no editor or tool can decode it in this file
  _ce_sc_pol F7i "$_f7r" "$(printf '"\\%s0065xtend" = { path = "p" }' u)" p '# x'
  _ce_sc_pol F7j "$_f7r" "$(printf '["\\%s0065xtend"]\npath = "p"' u)" p '# x'
  _ce_sc_pol F7k clean "$(printf '%s\n%s\n%s' '[[rules]]' 'id = "r"' "regex = '''a\\d+'''")"
  # F7l (C2): an allowlist array whose continuation line is a literal string holding a backslash before an = is no escaped key; it is not refused as an extends path
  _ce_sc_pol F7l clean "$(printf '%s\n%s\n%s\n%s' '[allowlist]' 'regexes = [' "  '''a\\s*=b'''," ']')"
  # C5 (D8): when the report strip fails (a jq that fails on the strip filter), the report is withheld: stderr says so and names no report.json path
  CE_GITLEAKS=$_ce_d/stubs/gl-find; _ce_sc_tmpclean; _ce_sc_fx_a
  jq() { case "$*" in *'del(.Message'*) return 1 ;; esac; command jq "$@"; }
  _ce_sc_run main
  unset -f jq
  _ce_sc_is C5 findings:2
  _ce_ck C5w "stderr does not say the report was withheld" _ce_fhas "$_ce_d/scan.err" 'the report was withheld'
  _ce_ck C5n "stderr still names a report.json path" _ce_fhasnot "$_ce_d/scan.err" 'report.json'
  CE_GITLEAKS=$_ce_d/stubs/gl-ok
  # m9: a base name git accepts is not refused for its characters; a leading dash and a space are
  _ce_sc_tmpclean; _ce_sc_fx_a
  git -C "$_fx_t" update-ref 'refs/remotes/origin/v1+hotfix' "$_fx_mb"
  _ce_sc_run 'v1+hotfix'
  _ce_sc_is M9 clean
  _ce_sc_run -x
  _ce_ck M9d "a leading dash was accepted as a base name: rc $_xc_rc" _ce_eq "$_xc_rc" 2
  _ce_sc_run 'a b'
  _ce_ck M9s "a space in a base name was accepted: rc $_xc_rc" _ce_eq "$_xc_rc" 2
}
_ce_cells_sweep() {   # S13, S14, S22
  CE_GITLEAKS=$_ce_d/stubs/gl-ok
  _ce_sc_tmpclean
  _sx_k=$(_ce_repo_key "$_fx_t" | cut -c1-12)
  _sx_t=$_ce_d/tmp
  mkdir -p "$_sx_t/sparkwright-scan-$_sx_k-old1" "$_sx_t/sparkwright-scan-000000000000-old2" "$_sx_t/sparkwright-scan-$_sx_k-new1" "$_sx_t/unrelated-old" "$_ce_d/linktarget"
  ln -s "$_ce_d/linktarget" "$_sx_t/sparkwright-scan-$_sx_k-link"
  touch -t 202001010000 "$_sx_t/sparkwright-scan-$_sx_k-old1" "$_sx_t/sparkwright-scan-000000000000-old2" "$_sx_t/unrelated-old" "$_ce_d/linktarget"
  _ce_sc_run main
  _ce_ck S13a "an old dir with this repo's prefix survived" _ce_nodir "$_sx_t/sparkwright-scan-$_sx_k-old1"
  _ce_ck S13b "another repo's old dir was deleted" [ -d "$_sx_t/sparkwright-scan-000000000000-old2" ]
  _ce_ck S13c "a newer dir was deleted" [ -d "$_sx_t/sparkwright-scan-$_sx_k-new1" ]
  _ce_ck S13d "a symlink with the prefix was deleted" [ -L "$_sx_t/sparkwright-scan-$_sx_k-link" ]
  _ce_ck S13e "a symlink's target was deleted" [ -d "$_ce_d/linktarget" ]
  _ce_ck S13f "an unrelated old entry was deleted" [ -d "$_sx_t/unrelated-old" ]
  # S14: TMPDIR unset: the sweep's parent is the dirname of the dir mktemp made (/tmp), and an old dir elsewhere is left alone
  mkdir -p "$_sx_t/sparkwright-scan-$_sx_k-old14"
  touch -t 202001010000 "$_sx_t/sparkwright-scan-$_sx_k-old14"
  _sx_p=$(sh -c 'unset TMPDIR; . "$1"; CE_SELF=$1; CE_GITLEAKS=$2; contrib_scan "$3" main "$4" > /dev/null 2>&1; printf "%s\n" "$_sw_parent"' sh "$_ce_sp" "$CE_GITLEAKS" "$_fx_t" "$_fx_h")
  _ce_ck S14 "sweep parent [$_sx_p]" _ce_eq "$_sx_p" /tmp
  _ce_ck S14b "a dir outside mktemp's parent was swept" [ -d "$_sx_t/sparkwright-scan-$_sx_k-old14" ]
  # S22: a findings run keeps its report; once it is older than 24 hours, the next run deletes it
  CE_GITLEAKS=$_ce_d/stubs/gl-find; _ce_sc_tmpclean; _ce_sc_run main
  for _kd in "$_ce_d"/tmp/sparkwright-scan-*; do touch -t 202001010000 "$_kd"; done
  CE_GITLEAKS=$_ce_d/stubs/gl-ok; _ce_sc_run main
  _ce_ck S22 "a report older than 24 hours survived the next run" _ce_nodir "$_ce_d"/tmp/sparkwright-scan-*
}
_ce_cells_term() {   # S15: a run killed with TERM mid-scan leaves no bare copy and no scan dir
  CE_GITLEAKS=$_ce_d/stubs/gl-slow
  _ce_sc_tmpclean
  sh -c '. "$1"; CE_SELF=$1; CE_GITLEAKS=$2; _ce_workdir || exit 2; contrib_scan "$3" main "$4"' sh "$_ce_sp" "$CE_GITLEAKS" "$_fx_t" "$_fx_h" > /dev/null 2>&1 &
  _tm_pid=$!
  _tm_i=0
  while [ ! -e "$_ce_d/stub.started" ] && [ "$_tm_i" -lt 30 ]; do sleep 1; _tm_i=$((_tm_i + 1)); done
  kill -TERM "$_tm_pid" 2> /dev/null
  wait "$_tm_pid"
  _tm_rc=$?
  _ce_ck S15 "run exit status $_tm_rc, wanted 130" _ce_eq "$_tm_rc" 130
  _ce_ck S15b "a scan dir or bare copy survived the TERM" _ce_nodir "$_ce_d"/tmp/sparkwright-scan-*
  # F2: S15's variant under --check: the check's subshell has its own traps. _ce_cb_core is replaced by a scan, and records the subshell's pid first.
  _ce_sc_tmpclean
  rm -f "$_ce_d/f2.pid"
  sh -c '. "$1"; CE_SELF=$1; CE_GITLEAKS=$2; T=$3; H=$4; D=$5; _ce_workdir || exit 2; _ce_cb_core() { sh -c "echo \$PPID" > "$D/f2.pid"; contrib_scan "$T" main "$H"; }; contrib_check_block' sh "$_ce_sp" "$CE_GITLEAKS" "$_fx_t" "$_fx_h" "$_ce_d" > /dev/null 2>&1 &
  _tm_pid=$!
  _tm_i=0
  while { [ ! -e "$_ce_d/stub.started" ] || [ ! -s "$_ce_d/f2.pid" ]; } && [ "$_tm_i" -lt 30 ]; do sleep 1; _tm_i=$((_tm_i + 1)); done
  kill -TERM "$(cat "$_ce_d/f2.pid" 2> /dev/null)" 2> /dev/null
  wait "$_tm_pid"
  _tm_rc=$?
  _ce_ck F2 "the --check run exit status $_tm_rc, wanted 130" _ce_eq "$_tm_rc" 130
  _ce_ck F2b "a scan dir or bare copy survived the TERM under --check" _ce_nodir "$_ce_d"/tmp/sparkwright-scan-*
  _ce_cells_f9
}
# F9: a TERM mid-run leaves no workflow-count temp file and no team-CI temp dir. The forge reader and git are slow shims, so the signal lands inside the function.
_ce_cells_f9() {
  mkdir -p "$_ce_d/stubs" "$_ce_d/shim9"
  printf '#!/bin/sh\n: > "%s/f9.cstarted"\nsleep 3\nexit 1\n' "$_ce_d" > "$_ce_d/stubs/gh-slow"
  _f9g=$(command -v git)
  printf '#!/bin/sh\n: > "%s/f9.wstarted"\nsleep 3\nexec "%s" "$@"\n' "$_ce_d" "$_f9g" > "$_ce_d/shim9/git"
  chmod +x "$_ce_d/stubs/gh-slow" "$_ce_d/shim9/git"
  _ce_sc_tmpclean
  rm -f "$_ce_d/f9.cstarted" "$_ce_d/f9.wstarted"
  sh -c '. "$1"; CE_SELF=$1; CE_GH_FN=$2; _ce_workdir || exit 2; contrib_ci_state o/r 7 "$3"' sh "$_ce_sp" "$_ce_d/stubs/gh-slow" "$_ce_head" > /dev/null 2>&1 &
  _tm_pid=$!
  _tm_i=0
  while [ ! -e "$_ce_d/f9.cstarted" ] && [ "$_tm_i" -lt 30 ]; do sleep 1; _tm_i=$((_tm_i + 1)); done
  kill -TERM "$_tm_pid" 2> /dev/null
  wait "$_tm_pid"
  _tm_rc=$?
  _ce_ck F9a "the team-CI run exit status $_tm_rc, wanted 130" _ce_eq "$_tm_rc" 130
  _ce_ck F9b "a team-CI temp dir survived the TERM" _ce_nodir "$_ce_d"/tmp/contrib-ci.*
  PATH=$_ce_d/shim9:$PATH sh -c '. "$1"; CE_SELF=$1; _ce_workdir || exit 2; contrib_workflow_count "$2" "$3" "$4"' sh "$_ce_sp" "$_fx_t" "$_fx_mb" "$_fx_h" > /dev/null 2>&1 &
  _tm_pid=$!
  _tm_i=0
  while [ ! -e "$_ce_d/f9.wstarted" ] && [ "$_tm_i" -lt 30 ]; do sleep 1; _tm_i=$((_tm_i + 1)); done
  kill -TERM "$_tm_pid" 2> /dev/null
  wait "$_tm_pid"
  _tm_rc=$?
  _ce_ck F9c "the workflow-count run exit status $_tm_rc, wanted 130" _ce_eq "$_tm_rc" 130
  _ce_ck F9d "a workflow-count temp file survived the TERM" _ce_nodir "$_ce_d"/tmp/contrib-wf.*
}
# The workflow-files cells (W1-W3, W6, and the merge-base cell M1). They need git only, so they run in both entry points.
_ce_cells_wf() {
  _ce_sc_env; _ce_sc_tmpclean
  _ce_fx_init w
  _ce_fx_put .github/workflows/ci.yml 'name: ci'
  _ce_fx_base
  printf 'x\n' > "$_fx_t/work.txt"; _ce_fx_work
  _ce_ck M1 "merge base is not the base commit" _ce_eq "$(contrib_merge_base "$_fx_t" main "$_fx_h")" "$_fx_mb"
  _ce_ck W1 "a range with no workflow change" _ce_eq "$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h")" none
  _ce_fx_put .github/workflows/ci.yml 'name: changed'
  _ce_fx_put .github/workflows/new.yml 'name: new'
  _ce_ck W6 "an uncommitted change under .github/workflows/ was counted" _ce_eq "$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h")" none
  _ce_fx_git "$_fx_t" checkout -q -- .github/workflows/ci.yml
  rm -f "$_fx_t/.github/workflows/new.yml"
  _ce_fx_put .github/workflows/a.yml 'name: a'
  _ce_fx_put .github/workflows/b.yml 'name: b'
  _ce_fx_put src/z.txt 'z'
  _ce_fx_work
  _ce_ck W2 "two workflow files in the range" _ce_eq "$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h")" count:2
  _ce_base; CE_B_WF=$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h"); _ce_render
  _ce_ck W2b "the block's workflow-files line is not the count line" _ce_has '    workflow files: 2 changed, applied by the person (attested)'
  _ce_ck W2c "a workflow file name reached the block" _ce_fhasnot "$_ce_d/out" 'a.yml'
  _wn=$(printf 'caf\303\251')
  _ce_fx_put ".github/workflows/$_wn.yml" 'name: c'
  _ce_fx_work
  _ce_ck W2u "a non-ASCII workflow file name was not counted" _ce_eq "$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h")" count:3
  _ce_ck W3 "no merge base" _ce_eq "$(contrib_workflow_count "$_fx_t" '' "$_fx_h")" 'notrun:no merge base'
  # W7: a workflow renamed away (a.yml to ci/a.yml) is still counted, by its old path
  _ce_fx_init w7
  _ce_fx_put .github/workflows/a.yml 'name: a'
  _ce_fx_base
  mkdir -p "$_fx_t/ci"
  _ce_fx_git "$_fx_t" mv .github/workflows/a.yml ci/a.yml > /dev/null 2>&1
  _ce_fx_work
  _ce_ck W7 "a workflow renamed out of .github/workflows/ was not counted" _ce_eq "$(contrib_workflow_count "$_fx_t" "$_fx_mb" "$_fx_h")" count:1
}
# ---- writer cells (T1d), against the stub's fake PR (see _ce_pr_get). They pin the kit's bytes against the stub, not the live `gh pr edit --body-file`. ----
_ce_wr_reset() { rm -f "$_ce_d"/pr.*; : > "$_ce_d/pr.edits"; : > "$_ce_d/gh.log"; _ce_pr_hook=''; }
_ce_wr_run() {   # [<block file>]: the writer against the fake PR 7 of o/r
  contrib_evidence_write o/r 7 "${1:-$_ce_d/wr.blk}" > "$_ce_d/wr.out" 2> "$_ce_d/wr.err"
  _xw_rc=$?
}
_ce_wr_edits() { _xw_ne=$(( $(wc -l < "$_ce_d/pr.edits") )); }
_ce_wr_ne() { _ce_wr_edits; [ "$_xw_ne" = "$1" ]; }                       # the number of `pr edit` calls
_ce_wr_nr() { [ "$(cat "$_ce_d/pr.reads" 2> /dev/null)" = "$1" ]; }        # the number of GETs
_ce_wr_ok() { [ "$_xw_rc" = "$1" ] && cmp -s "$2" "$_ce_d/pr.body"; }    # the rc, and the fake PR's body equal to the expected file byte for byte
_ce_wr_marks() { [ "$(grep -c 'kit-evidence:begin -->' "$_ce_d/pr.body")" = "$1" ] && [ "$(grep -c 'kit-evidence:end -->' "$_ce_d/pr.body")" = "$1" ]; }
_ce_wr_nolf() { [ "$(tail -c 1 "$1" | od -An -tx1 | tr -d ' \n')" != 0a ]; }
_ce_wr_chop() { head -c $(( $(wc -c < "$1") - $3 )) "$1" > "$2"; }       # <in> <out> <bytes dropped from the end>
_ce_wr_xs() { head -c "$1" /dev/zero | tr '\0' x; }
_ce_wr_fxok() {
  [ -s "$_ce_d/wr.blk" ] && [ -s "$_ce_d/wr.blk2" ] && [ -s "$_ce_d/wr.blkc" ] && [ -s "$_ce_d/wr.blkn" ] && [ -s "$_ce_d/wr.blkcn" ] && ! cmp -s "$_ce_d/wr.blk" "$_ce_d/wr.blk2"
}
_ce_wr_init() {
  _ce_sc_env
  CE_GH_FN=_ce_gh_stub
  _ce_base; CE_B_EOL=lf; _ce_render; cp "$_ce_d/out" "$_ce_d/wr.blk"
  CE_B_SCAN=findings:1; _ce_render; cp "$_ce_d/out" "$_ce_d/wr.blk2"
  _ce_base; CE_B_EOL=crlf; _ce_render; cp "$_ce_d/out" "$_ce_d/wr.blkc"
  _ce_wr_chop "$_ce_d/wr.blk" "$_ce_d/wr.blkn" 1
  _ce_wr_chop "$_ce_d/wr.blkc" "$_ce_d/wr.blkcn" 2
  _ce_ck WR0 "a fixture block did not render" _ce_wr_fxok
}
_ce_wr_dam() {   # <id> <body file>: a damaged body is refused, rc 2, with nothing written and the body untouched
  _ce_wr_reset
  cp "$2" "$_ce_d/pr.body"
  _ce_wr_run
  _ce_wr_edits
  _ce_ck "$1" "rc $_xw_rc, edits $_xw_ne" _ce_wr_dam_ok "$2"
}
_ce_wr_dam_ok() { [ "$_xw_rc" = 2 ] && [ "$_xw_ne" = 0 ] && cmp -s "$1" "$_ce_d/pr.body" && _ce_fhas "$_ce_d/wr.err" damaged; }
_ce_cells_wr_a() {
  _ce_wr_init
  # WR1: the region is replaced, markers included; a second write replaces again and never nests
  _ce_wr_reset
  printf 'intro\n%s\nOLD\n%s\nfooter\n' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/pr.body"
  { printf 'intro\n'; cat "$_ce_d/wr.blk"; printf 'footer\n'; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR1 "replace in place, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  { printf 'intro\n'; cat "$_ce_d/wr.blk2"; printf 'footer\n'; } > "$_ce_d/wr.exp"
  _ce_wr_run "$_ce_d/wr.blk2"
  _ce_ck WR1b "a second write, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR1c "the markers were nested or doubled" _ce_wr_marks 1
  # WR2: append when absent
  _ce_wr_reset; printf 'hello\n' > "$_ce_d/pr.body"
  { printf 'hello\n\n'; cat "$_ce_d/wr.blk"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR2a "a body ending with a terminator: one blank line and the block, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_wr_reset; printf 'hello' > "$_ce_d/pr.body"
  { printf 'hello\n\n'; cat "$_ce_d/wr.blkn"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR2b "a body without one: two terminators, and the end marker has none, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR2c "the appended end marker got a terminator" _ce_wr_nolf "$_ce_d/pr.body"
  # WR3: each damaged case is refused
  printf 'a\n%s\nb\n' "$CE_WR_BEGIN" > "$_ce_d/wr.d1"
  printf 'a\n%s\nb\n' "$CE_WR_END" > "$_ce_d/wr.d2"
  printf 'a\n%s\nb\n%s\nc\n%s\n' "$CE_WR_BEGIN" "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/wr.d3"
  printf 'a\n%s\nb\n%s\nc\n' "$CE_WR_END" "$CE_WR_BEGIN" > "$_ce_d/wr.d4"
  _ce_wr_dam WR3a "$_ce_d/wr.d1"
  _ce_wr_dam WR3b "$_ce_d/wr.d2"
  _ce_wr_dam WR3c "$_ce_d/wr.d3"
  _ce_wr_dam WR3d "$_ce_d/wr.d4"
}
_ce_cells_wr_b() {
  # WR4: a CRLF body with CRLF markers is replaced in place, with CRLF block lines and no second block
  _ce_wr_reset
  printf 'intro\r\n%s\r\nOLD\r\n%s\r\nfooter\r\n' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/pr.body"
  { printf 'intro\r\n'; cat "$_ce_d/wr.blkc"; printf 'footer\r\n'; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR4 "CRLF replace, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR4m "a second block or a stray marker" _ce_wr_marks 1
  _ce_wr_reset; printf 'text\r\n' > "$_ce_d/pr.body"
  { printf 'text\r\n\r\n'; cat "$_ce_d/wr.blkc"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR4b "CRLF append, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  # WR5: a body with no final newline keeps none, on replace and on append
  _ce_wr_reset; printf 'intro\n%s\nOLD\n%s' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/pr.body"
  { printf 'intro\n'; cat "$_ce_d/wr.blkn"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR5a "replace, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR5b "the replaced body gained a final newline" _ce_wr_nolf "$_ce_d/pr.body"
  _ce_wr_reset; printf 'text\r\nmore' > "$_ce_d/pr.body"
  { printf 'text\r\nmore\r\n\r\n'; cat "$_ce_d/wr.blkcn"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR5c "CRLF append, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR5d "the appended body gained a final newline" _ce_wr_nolf "$_ce_d/pr.body"
  # WR6: a null body gives the block alone, its end marker ending LF, never the text null; an empty string is the same
  _ce_wr_reset; : > "$_ce_d/pr.body"; : > "$_ce_d/pr.null"
  _ce_wr_run
  _ce_ck WR6 "null body, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.blk"
  _ce_wr_reset; : > "$_ce_d/pr.body"
  _ce_wr_run
  _ce_ck WR6b "empty body, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.blk"
  # WR7: an unchanged body is not written, and not even re-read
  _ce_wr_reset
  { printf 'intro\n'; cat "$_ce_d/wr.blk"; printf 'footer\n'; } > "$_ce_d/pr.body"
  cp "$_ce_d/pr.body" "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR7 "unchanged body, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR7b "a pr edit call was made for an unchanged body" _ce_wr_ne 0
  _ce_ck WR7c "an unchanged body was read more than once" _ce_wr_nr 1
}
_ce_wr_hook8() { if [ "$1" = 1 ]; then cp "$_ce_d/wr.B" "$_ce_d/pr.body"; fi; }
_ce_wr_hook9() { case "$1" in 1) cp "$_ce_d/wr.B" "$_ce_d/pr.body" ;; 2) cp "$_ce_d/wr.C" "$_ce_d/pr.body" ;; esac; }
_ce_wr_xbody() {   # <out> <first line>: a body with an old region
  printf '%s\n%s\nOLD\n%s\nfooter\n' "$2" "$CE_WR_BEGIN" "$CE_WR_END" > "$1"
}
_ce_wr_outside() {   # the prefix and suffix around the region, byte for byte
  head -c $(( $(wc -c < "$_ce_d/wr.P") )) "$_ce_d/pr.body" | cmp -s - "$_ce_d/wr.P" && tail -c $(( $(wc -c < "$_ce_d/wr.S") )) "$_ce_d/pr.body" | cmp -s - "$_ce_d/wr.S"
}
_ce_wr_l13() {   # exactly one pr edit, its argv exactly as the design says, its file in the writer's own mktemp dir
  [ "$(grep -c '^pr edit ' "$_ce_d/gh.log")" = 1 ] || return 1
  case "$(grep '^pr edit ' "$_ce_d/gh.log")" in "pr edit 7 -R o/r --body-file $_ce_d/tmp/contrib-evwr."*/new) return 0 ;; esac
  return 1
}
_ce_wr_gets() { [ -z "$(grep '^api ' "$_ce_d/gh.log" | grep -vxF 'api repos/o/r/pulls/7')" ] && [ -n "$(grep '^api ' "$_ce_d/gh.log")" ]; }
_ce_wr_args() {   # bad arguments are rc 2 before any read
  _ce_wr_reset
  contrib_evidence_write bad 7 "$_ce_d/wr.blk" 2> /dev/null; _xa=$?
  contrib_evidence_write o/r x "$_ce_d/wr.blk" 2> /dev/null; _xb=$?
  contrib_evidence_write o/r 7 "$_ce_d/wr.nofile" 2> /dev/null; _xc=$?
  [ "$_xa$_xb$_xc" = 222 ] && [ ! -s "$_ce_d/gh.log" ]
}
_ce_wr_n1() {   # each marker-less block file: rc 2, and the forge was never called
  _n1bad=0
  for _n1 in a b c; do
    contrib_evidence_write o/r 7 "$_ce_d/wr.n1$_n1" 2> /dev/null
    [ "$?" = 2 ] || _n1bad=1
  done
  [ "$_n1bad" = 0 ] && [ ! -s "$_ce_d/gh.log" ]
}
_ce_wr_nojq() {
  _ce_wr_reset; printf 'x\n' > "$_ce_d/pr.body"
  # shellcheck disable=SC2123 # PATH is unset on purpose: the cell fakes a missing jq
  ( PATH=/nonexistent; contrib_evidence_write o/r 7 "$_ce_d/wr.blk" ) 2> "$_ce_d/wr.err"
  _xw_rc=$?
  [ "$_xw_rc" = 2 ] && _ce_fhas "$_ce_d/wr.err" 'jq missing' && [ ! -s "$_ce_d/gh.log" ]
}
_ce_cells_wr_c() {
  # WR8: a body changed once between the read and the re-read is merged again and written
  _ce_wr_reset
  _ce_wr_xbody "$_ce_d/pr.body" intro; _ce_wr_xbody "$_ce_d/wr.B" INTRO2
  { printf 'INTRO2\n'; cat "$_ce_d/wr.blk"; printf 'footer\n'; } > "$_ce_d/wr.exp"
  _ce_pr_hook=_ce_wr_hook8
  _ce_wr_run
  _ce_ck WR8 "changed once, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR8b "one write after three reads" _ce_wr_ne 1
  _ce_ck WR8c "the reads were not read, re-read, read again" _ce_wr_nr 3
  # WR9: changed twice: rc 3 and no write
  _ce_wr_reset
  _ce_wr_xbody "$_ce_d/pr.body" intro; _ce_wr_xbody "$_ce_d/wr.B" INTRO2; _ce_wr_xbody "$_ce_d/wr.C" INTRO3
  _ce_pr_hook=_ce_wr_hook9
  _ce_wr_run
  _ce_ck WR9 "changed twice, rc $_xw_rc" _ce_wr_ok 3 "$_ce_d/wr.C"
  _ce_ck WR9b "a pr edit call after two changes" _ce_wr_ne 0
  _ce_ck WR9c "the reason is not on stderr" _ce_fhas "$_ce_d/wr.err" 'being edited; rerun'
  # WR10: over the limit is rc 2, nothing written, decided before the re-read and before any pr edit
  _ce_wr_reset
  _wr10=$(( CE_BODY_LIMIT - 2 - $(wc -c < "$_ce_d/wr.blkn") ))
  _ce_wr_xs $((_wr10 + 1)) > "$_ce_d/pr.body"; cp "$_ce_d/pr.body" "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR10 "one character over, rc $_xw_rc" _ce_wr_ok 2 "$_ce_d/wr.exp"
  _ce_ck WR10a "a pr edit call, or a re-read, for an oversize body" _ce_wr_ne 0
  _ce_ck WR10b "the limit is not named on stderr" _ce_fhas "$_ce_d/wr.err" "exceed the forge's limit"
  _ce_ck WR10c "an oversize body was re-read" _ce_wr_nr 1
  _ce_wr_reset
  _ce_wr_xs "$_wr10" > "$_ce_d/pr.body"
  { cat "$_ce_d/pr.body"; printf '\n\n'; cat "$_ce_d/wr.blkn"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR10d "exactly the limit, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_wr_reset
  LC_ALL=C awk 'BEGIN { for (i = 0; i < 40000; i++) printf "\303\251" }' > "$_ce_d/pr.body"
  _ce_wr_run
  _ce_ck WR10e "80000 bytes of 40000 characters, rc $_xw_rc" _ce_wr_ne 1
}
_ce_cells_wr_d() {
  # WR11: the bytes outside the region are identical before and after
  _ce_wr_reset
  printf 'caf\303\251 \t \r\nstray\rmid\n\n  \n' > "$_ce_d/wr.P"
  printf '\n  tail \303\251\r\nlast' > "$_ce_d/wr.S"
  { cat "$_ce_d/wr.P"; printf '%s\nOLD\n%s\n' "$CE_WR_BEGIN" "$CE_WR_END"; cat "$_ce_d/wr.S"; } > "$_ce_d/pr.body"
  { cat "$_ce_d/wr.P"; cat "$_ce_d/wr.blk"; cat "$_ce_d/wr.S"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR11 "the whole body, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  _ce_ck WR11b "the bytes before or after the region changed" _ce_wr_outside
  # WR13: the write is exactly `gh pr edit <pr> -R <owner/repo> --body-file <file in the script's mktemp dir>`; every read is a plain GET of the PR
  _ce_wr_reset; _ce_wr_xbody "$_ce_d/pr.body" intro
  _ce_wr_run
  _ce_ck WR13 "the pr edit line is not the design's" _ce_wr_l13
  _ce_ck WR13b "a read other than the plain GET of the PR" _ce_wr_gets
  _ce_ck WR13c "the writer's work dir survived" _ce_nodir "$_ce_d"/tmp/contrib-evwr.*
  # WR14: a line with text after the marker is not a marker, so a lone real end marker is damaged; lookalikes alone are no markers
  printf 'a\n%s x\nb\n%s\nz\n' "$CE_WR_BEGIN" "$CE_WR_END" > "$_ce_d/wr.d5"
  _ce_wr_dam WR14 "$_ce_d/wr.d5"
  _ce_wr_reset; printf 'a\n%s x\nb\n%s y\n %s\n' "$CE_WR_BEGIN" "$CE_WR_END" "$CE_WR_BEGIN" > "$_ce_d/pr.body"
  { cat "$_ce_d/pr.body"; printf '\n'; cat "$_ce_d/wr.blk"; } > "$_ce_d/wr.exp"
  _ce_wr_run
  _ce_ck WR14b "lookalike lines, rc $_xw_rc" _ce_wr_ok 0 "$_ce_d/wr.exp"
  # WR15 (n1): a block file that does not begin with the begin marker line and end with the end marker line is refused, rc 2, before any read
  _ce_wr_reset
  printf 'plain\n' > "$_ce_d/wr.n1a"; printf '%s\nx\n' "$CE_WR_BEGIN" > "$_ce_d/wr.n1b"; printf 'x\n%s\n' "$CE_WR_END" > "$_ce_d/wr.n1c"
  _ce_ck WR15 "a block file without both marker lines was not refused rc 2 before any read" _ce_wr_n1
  # arguments and tools
  _ce_ck WRa "a bad argument was not rc 2 before any read" _ce_wr_args
  _ce_ck WRj "a missing jq was not rc 2 with jq missing" _ce_wr_nojq
}
_ce_cells_wr() {
  _ce_cells_wr_a; _ce_cells_wr_b; _ce_cells_wr_c; _ce_cells_wr_d
  CE_GH_FN=gh; _ce_pr_hook=''
}
# ---- verb cells (T1e part 1): V1-V10, H1-H3, the PE1 call shapes, E3 and B1 through the verb, R3, R4, O3, D1, D2, LD1 and T1-T8 ----
# The verb runs in a subshell (it resets PATH and the GIT_CONFIG_* variables) against a fixture clone with a github.com remote. The seams: a mode stub, a gate stub
#   (logs its argv, prints a path and a file name, returns the rc the cell sets, and may run a hook), a forge stub (serves the PR and falls back to the CI stub), a fixed clock,
#   and a gitleaks stub found through PATH, so contrib_harden admits and runs it as it does the real one. Cell variables are _vx_*, cell helpers _cx_*.
_cx_mode_ok() { printf 'contributor definite\n'; return 1; }
_cx_mode_adopted() { printf 'adopted\n'; return 0; }
_cx_mode_unver() { printf 'contributor unverified fetch\n'; return 3; }
_cx_gate() {
  printf '%s\n' "$*" >> "$_ce_d/gate.log"
  if [ -n "${_vx_ghook-}" ]; then "$_vx_ghook"; fi
  printf '/home/u/secret/records/design.md\n'
  if [ "$1" = promotion-readiness ]; then
    _cg_p=''; _cg_tr=''
    for _cg_a in "$@"; do
      if [ "$_cg_p" = --trunk ]; then _cg_tr=$_cg_a; fi
      _cg_p=$_cg_a; _cg_l=$_cg_a
    done
    cp "$_cg_l" "$_ce_d/cx.list" 2> /dev/null
    _cg_c=${_vx_class-sensitive}
    if [ -n "${_vx_cdev-}" ] && [ "$_cg_tr" = dev ]; then _cg_c=$_vx_cdev; fi   # a retargeted PR: the reading against branch dev answers _vx_cdev, the reading against main answers _vx_class
    printf '%s\n' "$_cg_c"
    return "${_vx_crc-0}"
  fi
  _cg_i=0
  while [ "$_cg_i" -lt "${_vx_nr-0}" ]; do printf 'leg %s: not run (records/design.md)\n' "$_cg_i"; _cg_i=$((_cg_i + 1)); done
  return "${_vx_grc-0}"
}
_cx_gh() {
  case "${1-}:${2-}" in
    api:repos/o/r/pulls/7)
      printf '%s\n' "$*" >> "$_ce_d/gh.log"
      if [ -n "${_vx_prhook-}" ]; then "$_vx_prhook"; fi
      _cx_pr_json
      return $? ;;
  esac
  _ce_gh_stub "$@"
}
# _cx_pr_json: the PR as the forge serves it. It carries a body only when a --check cell put one in kx.body (a null body: kx.null).
_cx_pr_json() {
  if [ -f "$_ce_d/kx.null" ]; then
    printf '{"head":{"sha":"%s"},"base":{"ref":"%s"},"body":null}\n' "$_vx_prh" "${_vx_base-main}"
  elif [ -f "$_ce_d/kx.body" ]; then
    jq -n --rawfile b "$_ce_d/kx.body" --arg h "$_vx_prh" --arg r "${_vx_base-main}" '{head: {sha: $h}, base: {ref: $r}, body: $b}'
  else
    printf '{"head":{"sha":"%s"},"base":{"ref":"%s"}}\n' "$_vx_prh" "${_vx_base-main}"
  fi
}
_cx_h2hook() { if [ -e "$_ce_d/h2.done" ]; then return 0; fi; : > "$_ce_d/h2.done"; _ce_fx_git "$_vx_t" commit --allow-empty -q -m moved > /dev/null 2>&1; }
_cx_h3hook() { _ce_fx_git "$_vx_t" commit --allow-empty -q -m moved > /dev/null 2>&1; }
_cx_setup() {
  _cx_diag=1
  _ce_sp=$(_ce_selfpath)
  _cx_path=$PATH
  _vx_roots=$CE_TEMP_ROOTS
  _vx_sys=$CE_SYS_PATH
  CE_HD_STOP=$_ce_d   # the binary-directory parent walk stops at the selftest dir: the stub's admission does not depend on the invoker's own directories
  mkdir -p "$_ce_d/glbin"
  chmod 755 "$_ce_d/glbin"
  _ce_stub_gl "$_ce_d/glbin/gitleaks" 8.24.3 'printf "[]\n" > "$rpt"; exit 0'
  chmod 755 "$_ce_d/glbin/gitleaks"   # the binary rule refuses a group- or world-writable file; the umask must not decide this
  PATH=$_ce_d/glbin:$PATH
  KIT_MODE_FN=_cx_mode_ok; CE_GATE_FN=_cx_gate; CE_GH_FN=_cx_gh
  CE_LEDGER=$_ce_d/ledger; CE_NOW_FN=_ce_ci_now; _ce_ci_nowv=1796724000; CE_TEMP_ROOTS=''
  CE_RCOUNT_FILE=$_ce_d/rcount; CE_REPO_ROOT=$_ce_d/rroot
}
_cx_teardown() {
  _cx_diag=''
  PATH=$_cx_path
  KIT_MODE_FN=kit_mode; CE_GATE_FN=_ce_gate_real; CE_GH_FN=gh; CE_LEDGER=''; CE_NOW_FN=_ce_now; CE_TEMP_ROOTS=$_vx_roots
  CE_RCOUNT_FILE=''; CE_REPO_ROOT=''; CE_HD_STOP=''; CE_SYS_PATH=$_vx_sys
}
_cx_fx() {   # [<path> <content> [raw]]: a clone with a github.com remote, a base on origin/main (holding the optional file) and one commit on `work`
  _ce_sc_env; _ce_sc_tmpclean
  _ce_fx_init vb
  git -C "$_fx_t" remote set-url origin https://github.com/o/r.git
  if [ -n "${1-}" ]; then
    case "$1" in */*) mkdir -p "$_fx_t/${1%/*}" ;; esac
    if [ "${3-}" = raw ]; then printf '%s' "$2" > "$_fx_t/$1"; else _ce_fx_put "$1" "$2"; fi
  fi
  _ce_fx_base
  git -C "$_fx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main   # E11 item 1: the verb reads the trunk from <remote>/HEAD only, so the fixture has one
  printf 'w\n' > "$_fx_t/w.txt"; _ce_fx_work
  _vx_t=$_fx_t; _vx_h=$_fx_h; _vx_mb=$_fx_mb
  _vx_rt=$(cd "$_vx_t" && pwd -P)
}
_cx_reset() {
  : > "$_ce_d/gate.log"; : > "$_ce_d/gh.log"; rm -f "$_ce_d/h2.done" "$_ce_d/cx.list" "$_ce_d/kx.body" "$_ce_d/kx.null"
  _vx_grc=0; _vx_nr=0; _vx_crc=0; _vx_class=sensitive; _vx_cdev=''; _vx_ghook=''; _vx_prhook=''; _vx_pre=''; _vx_prh=$_vx_h; _vx_base=main; _vx_envn=''; _vx_envv=''
  KIT_MODE_FN=_cx_mode_ok
}
_cx_run() {   # <args>: the verb in the fixture, in a subshell; stdout cx.out, stderr cx.err, rc _vx_rc. _vx_pre goes first on PATH; _vx_envn=_vx_envv is exported (F6).
  ( if [ -n "${_vx_pre-}" ]; then PATH=$_vx_pre:$PATH; export PATH; fi; if [ -n "${_vx_envn-}" ]; then export "$_vx_envn=$_vx_envv"; fi; cd "$_vx_t" && contrib_verb "$@" ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _vx_rc=$?
}
_cx_out() { grep -Fxq -- "$1" "$_ce_d/cx.out"; }
_cx_outf() { grep -Fq -- "$1" "$_ce_d/cx.out"; }
_cx_err() { grep -Fq -- "$1" "$_ce_d/cx.err"; }
_cx_glog() { grep -Fxq -- "$1" "$_ce_d/gate.log"; }
_cx_not() { ! "$@"; }
_cx_refused() { [ "$_vx_rc" = 2 ] && _cx_err "$1" && [ ! -s "$_ce_d/cx.out" ] && [ ! -s "$_ce_d/gate.log" ]; }   # rc 2, the message, no stdout, no gate called
_cx_block() { [ "$_vx_rc" = 0 ] && _cx_out '<!-- kit-evidence:begin -->' && _cx_out '<!-- kit-evidence:end -->'; }
_cx_hasref() { git -C "$_vx_t" rev-parse -q --verify "$1" > /dev/null 2>&1; }
_cx_cells_a() {
  _cx_fx; _cx_reset
  KIT_MODE_FN=_cx_mode_adopted; _cx_run --head
  _ce_ck V1 "rc $_vx_rc" _cx_refused "adopted: the team's CI is the evidence"
  KIT_MODE_FN=_cx_mode_unver; _cx_run --head
  _ce_ck V2 "rc $_vx_rc" _cx_refused 'mode unverified; rerun when the remote answers'
  KIT_MODE_FN=_cx_mode_ok
  git -C "$_vx_t" remote set-url origin https://gitlab.com/o/r.git; _cx_run --head
  _ce_ck V3 "rc $_vx_rc" _cx_refused 'evidence: this forge host is not supported yet'
  git -C "$_vx_t" remote set-url origin https://ghe.example.com/o/r.git; _cx_run 7
  _ce_ck V4 "rc $_vx_rc" _cx_refused 'evidence: this forge host is not supported yet'
  _vx_i=0
  for _vx_u in git@github.com:o/r.git ssh://git@github.com/o/r.git https://GitHub.com/o/r; do
    _vx_i=$((_vx_i + 1))
    git -C "$_vx_t" remote set-url origin "$_vx_u"; _cx_reset; _cx_run --head
    _ce_ck "V3g$_vx_i" "$_vx_u: rc $_vx_rc" _cx_block
  done
  git -C "$_vx_t" remote set-url origin https://github.com/o/r.git
  _cx_reset
  for _vx_a in '--bogus' '7 --head' '--head --head' '' '0' '--check --head' '--check 7 --body' '--body'; do
    _vx_i=$((_vx_i + 1))
    # shellcheck disable=SC2086 # the cell's argument words are split on purpose
    _cx_run $_vx_a
    _ce_ck "A$_vx_i" "[$_vx_a] rc $_vx_rc" _cx_refused ''
  done
  _cx_run --check 7
  _ce_ck A0 "--check against a PR the forge served with no body: rc $_vx_rc" _cx_refused 'could not read PR 7 from the forge'
  # TR1c (control) and TR1 (E11 item 1): with <remote>/HEAD the verb knows its trunk; with it deleted the verb refuses, rc 2, no gate called, even though origin/main and a local main exist
  _cx_reset
  _cx_run --head
  _ce_ck TR1c "control: with origin/HEAD set the verb made a block: rc $_vx_rc" _cx_block
  _ce_ck TR1k "control: the fixture still holds origin/main, so a main fallback would find a trunk" _cx_hasref 'refs/remotes/origin/main^{commit}'
  git -C "$_vx_t" symbolic-ref --delete refs/remotes/origin/HEAD > /dev/null 2>&1
  _cx_reset
  _cx_run --head
  _ce_ck TR1 "origin/HEAD deleted: rc $_vx_rc" _cx_refused 'evidence: the trunk is not known in this clone; fetch the team remote first'
  git -C "$_vx_t" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}
_cx_snap() {   # the clone's refs, status and files, the ledger's bytes and the outbox listing
  { git -C "$_vx_t" for-each-ref; git -C "$_vx_t" status --porcelain
    find "$_vx_t" -type f ! -path '*/.git/objects/*' | LC_ALL=C sort | while IFS= read -r _cxf; do cksum "$_cxf"; done
    cksum < "$_ce_d/ledger"; ls -lR "$_ce_d/outbox"; } 2>&1
}
_cx_v5() { _cx_block && _cx_outf 'PR head: same' && _cx_out '    class: sensitive, derived by promotion-readiness --class (rc 0)' && _cx_out '      loop-state: pass, rc 0' && _cx_out '    team CI (read from the forge at 2026-12-08T10:00:00Z): green' && grep -Fxq 'api repos/o/r/pulls/7' "$_ce_d/gh.log"; }
_cx_v6() { _cx_block && _cx_outf 'PR head: none' && _cx_out '    team CI (read from the forge at 2026-12-08T10:00:00Z): no PR yet' && [ ! -s "$_ce_d/gh.log" ]; }
_cx_v8() { _cx_block && _cx_out '      loop-state: fail, rc 3' && _cx_out '      review-lane: fail, rc 3' && _cx_out '      ceremony-binding: fail, rc 3'; }
_cx_cells_b() {
  _cx_fx; _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  _cx_run 7
  _ce_ck V5 "rc $_vx_rc" _cx_v5
  _cx_reset; _cx_run --head
  _ce_ck V6 "rc $_vx_rc" _cx_v6
  _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 build=success; _ce_ci_ledger 200
  mkdir -p "$_ce_d/outbox/p"; printf 'x\n' > "$_ce_d/outbox/p/f"
  _cx_snap > "$_ce_d/snap1"; _cx_snap > "$_ce_d/snap2"
  _cx_run 7
  _cx_snap > "$_ce_d/snap3"
  _ce_ck V7 "the clone, its refs, the ledger or the outbox changed" cmp -s "$_ce_d/snap2" "$_ce_d/snap3"
  _ce_ck V7b "the verb left no file of its own in the work dir" _ce_nodir "$_ce_d"/vb.*
  _cx_reset; _vx_grc=3; _cx_run --head
  _ce_ck V8 "rc $_vx_rc" _cx_v8
  _cx_reset; _vx_nr=2; _cx_run --head
  _ce_ck E3v "a gate with two not-run legs" _cx_out '      loop-state: pass, rc 0 (2 legs not run)'
  _vx_nr=1; _cx_run --head
  _ce_ck B1v "a path or a file name from a gate reached the block" _cx_not _cx_outf design.md
  _ce_ck B1w "a home path from a gate reached the block" _cx_not _cx_outf /home/u
}
_cx_v9() { { printf '%s' "$1"; cat "$_ce_d/cx.blk"; } | cmp -s - "$_ce_d/cx.out"; }
_cx_cells_b2() {   # V9: --body is the template, one blank line, then the block
  _cx_fx .github/pull_request_template.md TPLV9; _cx_reset
  _cx_run --head; cp "$_ce_d/cx.out" "$_ce_d/cx.blk"
  _cx_run --head --body
  _ce_ck V9 "rc $_vx_rc" _cx_v9 'TPLV9

'
  _cx_fx .github/pull_request_template.md RAW raw; _cx_reset
  _cx_run --head; cp "$_ce_d/cx.out" "$_ce_d/cx.blk"
  _cx_run --head --body
  _ce_ck V9d "a template with no final newline gets two terminators" _cx_v9 'RAW

'
  _cx_fx; _cx_reset; _cx_run --head --body
  _ce_ck V9b "no template: the block alone, and the reason on stderr" _cx_err 'no PR template in this repo'
  _ce_ck V9c "no template: stdout starts with the block" _cx_out '<!-- kit-evidence:begin -->'
  _cx_reset; mkdir -p "$_ce_d/glbad"; chmod 777 "$_ce_d/glbad"; cp "$_ce_d/glbin/gitleaks" "$_ce_d/glbad/gitleaks"; rm -f "$_ce_d"/stub.*
  _vx_pre=$_ce_d/glbad; _cx_run --head
  _ce_ck V10 "a gitleaks in a writable directory was not dropped, rc $_vx_rc" _cx_out '      secret scan (in the team clone): not run (tool missing)'
  _ce_ck V10b "the dropped gitleaks ran" [ ! -e "$_ce_d/stub.argv" ]
}
_cx_h1ci() {   # every CI read names the local head, none the PR's
  grep -q "^api repos/o/r/commits/$_vx_h/" "$_ce_d/gh.log" && ! grep '^api repos/o/r/commits/' "$_ce_d/gh.log" | grep -qv "^api repos/o/r/commits/$_vx_h/"
}
_cx_h1() {
  _cx_outf "PR head: $_vx_prh" && _cx_outf "head: $_vx_h   PR head:" && [ "$(cat "$_ce_d/stub.lo")" = "--no-textconv --no-ext-diff $_vx_mb..$_vx_h" ] \
    && _cx_glog "loop-state --target $_vx_rt --trunk main --head $_vx_h" && _cx_glog "review-lane --target $_vx_rt --trunk main --head $_vx_h" \
    && ! grep -Fq -- "$_vx_prh" "$_ce_d/gate.log" && _cx_h1ci
}
_cx_pe1() {   # the gates' call shapes (PE1): --head only to loop-state and review-lane; ceremony-binding without --scope or --head; the class call lists mb..head
  _cx_glog "ceremony-binding --target $_vx_rt --trunk main" \
    && grep -Fq "promotion-readiness --class --target $_vx_rt --trunk main --mode contributor --remote origin --changed " "$_ce_d/gate.log" \
    && ! grep -F 'promotion-readiness' "$_ce_d/gate.log" | grep -Fq -e ' --head' -e ' --scope' \
    && ! grep -Fq ' --scope' "$_ce_d/gate.log" \
    && [ "$(cat "$_ce_d/cx.list")" = w.txt ]
}
_cx_cells_c() {
  _cx_fx; _cx_reset; _vx_prh=$(printf '%040d' 0 | tr 0 b)
  _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  _cx_run 7
  _ce_ck H1 "rc $_vx_rc: the head line, the gates, the scan range and the CI reads" _cx_h1
  _ce_ck PE1 "a gate call has the wrong shape" _cx_pe1
  _cx_reset; _vx_ghook=_cx_h2hook; _cx_run --head
  _ce_ck H2 "the head moved during the gates: rc $_vx_rc" _cx_headmoved
  _cx_reset; _vx_prhook=_cx_h3hook; _cx_run 7
  _ce_ck H3 "the head moved before the first gate: rc $_vx_rc" _cx_headmoved
  _ce_ck H3g "a gate ran after the head moved" [ ! -s "$_ce_d/gate.log" ]
}
_cx_headmoved() { [ "$_vx_rc" = 2 ] && _cx_err "the clone's head moved during the run; rerun" && [ ! -s "$_ce_d/cx.out" ]; }
_cx_r3hook() {
  git -C "$_vx_t" status > /dev/null 2>&1
  git -C "$_vx_t" checkout -q -- w.txt > /dev/null 2>&1
  git -C "$_vx_t" config --get core.hooksPath > "$_ce_d/r3.c1" 2>&1
  git -C "$_vx_t" config --get core.fsmonitor > "$_ce_d/r3.c2" 2>&1
}
_cx_r3cfg() { [ "$(cat "$_ce_d/r3.c1")" = /dev/null ] && [ "$(cat "$_ce_d/r3.c2")" = false ]; }
_cx_r4hook() { printf '%s\n' "$PATH" > "$_ce_d/r4.path"; }
_cx_r4path() {   # the verb's PATH starts with the fixed system set and never holds the planted directory
  _r4p=$(cat "$_ce_d/r4.path")
  case "$_r4p" in "$_vx_t/bin"|*"$_vx_t/bin:"*|*":$_vx_t/bin") return 1 ;; /usr/bin:/bin:/usr/sbin:/sbin*) return 0 ;; esac
  return 1
}
_cx_cells_r() {   # R3 and R4 (P3b E6's verb-side cells; the admission cells are P3b's)
  _cx_fx; _cx_reset
  mkdir -p "$_ce_d/r3h"
  printf '#!/bin/sh\ntouch "%s"\n' "$_ce_d/r3.hook" > "$_ce_d/r3h/post-checkout"
  printf '#!/bin/sh\ntouch "%s"\n' "$_ce_d/r3.fsm" > "$_ce_d/r3-fsm.sh"
  chmod +x "$_ce_d/r3h/post-checkout" "$_ce_d/r3-fsm.sh"
  git -C "$_vx_t" config core.hooksPath "$_ce_d/r3h"
  git -C "$_vx_t" config core.fsmonitor "$_ce_d/r3-fsm.sh"
  rm -f "$_ce_d/r3.hook" "$_ce_d/r3.fsm"
  _cx_r3hook
  _vx_c1=none; _vx_c2=none
  [ ! -e "$_ce_d/r3.hook" ] || _vx_c1=fired
  [ ! -e "$_ce_d/r3.fsm" ] || _vx_c2=fired
  printf 'NOTE R3: control (the same git calls under the clone config): hook %s, fsmonitor %s\n' "$_vx_c1" "$_vx_c2"
  rm -f "$_ce_d/r3.hook" "$_ce_d/r3.fsm"
  _vx_ghook=_cx_r3hook; _cx_run --head
  _ce_ck R3 "rc $_vx_rc: a clone hook or fsmonitor command ran under the verb" _ce_nodir "$_ce_d/r3.hook" "$_ce_d/r3.fsm"
  _ce_ck R3c "the command-scope config did not win: hooksPath [$(cat "$_ce_d/r3.c1")] fsmonitor [$(cat "$_ce_d/r3.c2")]" _cx_r3cfg
  _cx_fx; _cx_reset
  _vx_rg=$(command -v git)
  mkdir -p "$_vx_t/bin"
  printf '#!/bin/sh\ntouch "%s"\nexec "%s" "$@"\n' "$_ce_d/r4.marker" "$_vx_rg" > "$_vx_t/bin/git"
  chmod +x "$_vx_t/bin/git"
  rm -f "$_ce_d/r4.marker"
  ( PATH=$_vx_t/bin:$PATH; git --version > /dev/null 2>&1 )
  _ce_ck R4c "control: the planted git did not run when first on PATH" [ -e "$_ce_d/r4.marker" ]
  rm -f "$_ce_d/r4.marker"
  _vx_ghook=_cx_r4hook; _vx_pre=$_vx_t/bin; _cx_run --head
  _ce_ck R4 "rc $_vx_rc: the planted git ran under the verb" _ce_nodir "$_ce_d/r4.marker"
  _ce_ck R4p "the verb's PATH is not the clean list" _cx_r4path
}
_cx_o3() {   # O3: the PATH rule
  _cx_fx
  mkdir -p "$_ce_d/planted" "$_vx_t/bin" "$_ce_d/wd"
  chmod 777 "$_ce_d/planted"
  printf '#!/bin/sh\nexit 0\n' > "$_ce_d/planted/gh"; cp "$_ce_d/planted/gh" "$_ce_d/planted/gitleaks"
  chmod +x "$_ce_d/planted/gh" "$_ce_d/planted/gitleaks"
  ( PATH=$_ce_d/planted:$PATH; CE_TEMP_ROOTS=$_vx_roots; CE_GITLEAKS=$_ce_d/planted/gitleaks; contrib_harden "$_vx_t"
    printf '%s\n' "$PATH" > "$_ce_d/o3.path"; printf '%s|%s\n' "$_ce_hd_drop" "$CE_GITLEAKS" > "$_ce_d/o3.drop"; command -v gh > "$_ce_d/o3.gh" 2>&1
    printf '%s|%s\n' "${GIT_NO_REPLACE_OBJECTS-unset}" "${GIT_NO_LAZY_FETCH-unset}" > "$_ce_d/o3.env"
    sh -c 'printf "%s|%s\n" "${GIT_NO_REPLACE_OBJECTS-unset}" "${GIT_NO_LAZY_FETCH-unset}"' > "$_ce_d/o3.envx" )
  _ce_ck O3s1 "replace refs and lazy fetch are not both disabled after contrib_harden: $(cat "$_ce_d/o3.env")" _ce_eq "$(cat "$_ce_d/o3.env")" '1|1'
  _ce_ck O3s1x "the two variables are not exported to a child: $(cat "$_ce_d/o3.envx")" _ce_eq "$(cat "$_ce_d/o3.envx")" '1|1'
  _ce_ck O3a "the planted directory is on PATH" _cx_not _ce_fhas "$_ce_d/o3.path" "$_ce_d/planted"
  _ce_ck O3b "gh and gitleaks in a writable directory were not dropped: $(cat "$_ce_d/o3.drop")" _ce_fhas "$_ce_d/o3.drop" ' gitleaks'
  _ce_ck O3c "the planted gh is the one found" _cx_not _ce_fhas "$_ce_d/o3.gh" "$_ce_d/planted"
  _ce_ck O3b2 "gh in a writable directory was not dropped: $(cat "$_ce_d/o3.drop")" _ce_fhas "$_ce_d/o3.drop" ' gh'
  _ce_ck O3d "gitleaks kept its path after its directory failed" _ce_eq "$(sed 's/^.*|//' "$_ce_d/o3.drop")" ''
  _ce_ck O3e "a directory under the clone was admitted" _cx_not _ce_hd_ok "$_vx_rt/bin" "$_vx_rt"
  _ce_ck O3f "a directory under TMPDIR was admitted" _cx_not _ce_hd_ok "$_ce_d/tmp" "$_vx_rt"
  _vx_o3t=$(mktemp -d /tmp/ce-o3.XXXXXX)
  _ce_ck O3g "a directory under a default temp root was admitted" _cx_not sh -c ". '$_ce_sp'; CE_TEMP_ROOTS='$_vx_roots'; _ce_hd_ok '$_vx_o3t' '$_vx_rt'"
  rmdir "$_vx_o3t"
  mkdir -p "$_ce_d/wd/a" "$_ce_d/wd/b" "$_ce_d/wd/c" "$_ce_d/wd/d" "$_ce_d/wd/e"
  chmod 777 "$_ce_d/wd/a"; chmod 770 "$_ce_d/wd/b"; chmod 707 "$_ce_d/wd/c"; chmod 755 "$_ce_d/wd/d"; chmod 700 "$_ce_d/wd/e"
  _ce_ck O3h "a group or world writable directory was not seen" _cx_wrbits
  _ce_ck O3i "the system directory is not admitted" sh -c ". '$_ce_sp'; CE_TEMP_ROOTS='$_vx_roots'; _ce_hd_ok /usr/bin '$_vx_rt'"
}
_cx_wrbits() {
  _ce_hd_wr "$_ce_d/wd/a" && _ce_hd_wr "$_ce_d/wd/b" && _ce_hd_wr "$_ce_d/wd/c" && ! _ce_hd_wr "$_ce_d/wd/d" && ! _ce_hd_wr "$_ce_d/wd/e"
}
_cx_cells_d() {   # D1 and D2: the router
  _cx_fx; _cx_reset
  _ce_kmload
  _vx_rd=$_ce_d/rt
  rm -rf "$_vx_rd"; mkdir -p "$_vx_rd/scripts"
  cp "$(dirname "$_ce_sp")/sparkwright" "$_vx_rd/scripts/sparkwright"
  cp "$_ce_sp" "$_vx_rd/scripts/contrib-evidence.sh"
  kit_mode_stub_lib "$(dirname "$_ce_sp")/kit-mode-lib.sh" "$_vx_rd/scripts/kit-mode-lib.sh" adopted
  git -C "$_vx_t" remote set-url origin /nonexistent/o/r.git
  # SWAS-1295 errata P3b-E4 (h2-face (a)): this file's hermetic env exports GIT_CONFIG_COUNT=3 and its KEY/VALUE pairs, which
  # the route-A entry refuses by design. A user's shell never holds them, so the router call starts from a clean git-config env.
  ( unset GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2
    cd "$_vx_t" && sh "$_vx_rd/scripts/sparkwright" evidence --head ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _vx_rc=$?
  _ce_ck D1 "through the router, with the mode stubbed to adopted: rc $_vx_rc" _cx_refused "adopted: the team's CI is the evidence"
  git -C "$_vx_t" remote set-url origin https://github.com/o/r.git
  sh "$(dirname "$_ce_sp")/sparkwright" --help > "$_ce_d/cx.out" 2> "$_ce_d/cx.err"
  _ce_ck D2 "the usage line does not list evidence" _cx_err ', ready, evidence'
  sh "$(dirname "$_ce_sp")/sparkwright" nosuchcommand > "$_ce_d/cx.out" 2> "$_ce_d/cx.err"
  _ce_ck D2b "the unknown-command line does not list evidence" _cx_err ', ready, evidence'
  _ce_ck D2c "the router has no evidence arm that execs this script" _ce_fhas "$(dirname "$_ce_sp")/sparkwright" 'evidence) sw_route_a_enter "$@"; shift; case $0 in */*) _ev=${0%/*} ;; *) _ev=. ;; esac; exec /bin/sh "$_ev/contrib-evidence.sh" "$@" ;;'
  _cx_cells_dp
}
# ---- the `ready` split (SWAS-1331 D1, plan DP1-DP5): exactly one all-digit argument reaches contrib-ready.sh; every other shape reaches pr-ready.sh unchanged ----
# Two stubs sit beside the router copy and print which one ran, its argument count and its arguments. Mutants (by hand, in a copy of scripts/sparkwright; the line is tagged MUT-DPROUTE):
#   delete the `2:*[!0-9]*|2:) ;;` alternatives: DP3 (12x) and DP3c go red; change `2:*)` to `*:*)`: DP2 and DP2b go red; delete the whole `ready)` pre-case line: DP1 goes red.
_cx_dp_stubs() {
  printf '#!/bin/sh\nprintf "CR[%%s] %%s\\n" "$#" "$*"\n' > "$_vx_rd/scripts/contrib-ready.sh"
  printf '#!/bin/sh\nprintf "PR[%%s] %%s\\n" "$#" "$*"\n' > "$_vx_rd/scripts/pr-ready.sh"
}
_cx_dp() {   # <args>: the router copy, from a clean git-config env (see D1 above); stdout cx.out, stderr cx.err, rc _vx_rc. _vx_dpc is the working directory, _vx_dppre a PATH prefix.
  ( unset GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2
    if [ -n "${_vx_dppre-}" ]; then PATH=$_vx_dppre:$PATH; export PATH; fi
    cd "${_vx_dpc:-$_vx_t}" && /bin/sh "$_vx_rd/scripts/sparkwright" "$@" ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _vx_rc=$?
}
_cx_dpis() { [ "$(cat "$_ce_d/cx.out")" = "$1" ]; }
_cx_dp_ck() {   # <id> <expected stdout> <router args...>
  _dk_i=$1; _dk_e=$2
  shift 2
  _cx_dp "$@"
  _ce_ck "$_dk_i" "[$*] gave rc $_vx_rc and [$(cat "$_ce_d/cx.out")], wanted [$_dk_e]" _cx_dpis "$_dk_e"
}
_cx_dp5() {   # a planted sh and dirname on a relative PATH entry never run for `ready 12`
  mkdir -p "$_ce_d/dp5"
  for _d5n in sh dirname; do
    printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "$_ce_d/dp5.marker" > "$_ce_d/dp5/$_d5n"
    chmod +x "$_ce_d/dp5/$_d5n"
  done
  rm -f "$_ce_d/dp5.marker"
  ( cd "$_ce_d/dp5" && PATH=.:$PATH && sh -c : > /dev/null 2>&1 )
  _ce_ck DP5c "UNVERIFIED: the control did not fire (a planted sh first on a relative PATH did not run), so DP5 proves nothing" [ -e "$_ce_d/dp5.marker" ]
  rm -f "$_ce_d/dp5.marker"
  _vx_dpc=$_ce_d/dp5; _vx_dppre=.
  _cx_dp ready 12
  _vx_dpc=''; _vx_dppre=''
  _ce_ck DP5 "ready 12 with planted sh and dirname on PATH: rc $_vx_rc, [$(cat "$_ce_d/cx.out")]" _cx_dpis 'CR[1] 12'
  _ce_ck DP5m "a planted sh or dirname ran under the router's ready arm" _ce_nodir "$_ce_d/dp5.marker"
}
_cx_cells_dp() {
  _vx_dpc=''; _vx_dppre=''
  _cx_dp_stubs
  _cx_dp_ck DP1 'CR[1] 12' ready 12
  _cx_dp_ck DP1b 'CR[1] 007' ready 007
  _cx_dp_ck DP2 "PR[3] 12 --head $_vx_h" ready 12 --head "$_vx_h"
  _cx_dp_ck DP2b "PR[4] 12 --head $_vx_h --verify" ready 12 --head "$_vx_h" --verify
  _cx_dp_ck DP2c 'PR[1] --selftest' ready --selftest
  _cx_dp_ck DP2d 'PR[1] --help' ready --help
  _cx_dp_ck DP3 'PR[1] 12x' ready 12x
  _cx_dp_ck DP3b 'PR[0] ' ready
  _cx_dp_ck DP3c 'PR[1] ' ready ''
  _cx_dp_ck DP3d 'PR[2] 12 13' ready 12 13
  _cx_dp_ck DP3e 'PR[1] -12' ready -12
  sh "$(dirname "$_ce_sp")/sparkwright" --help > "$_ce_d/cx.out" 2> "$_ce_d/cx.err"
  _ce_ck DP4 "the usage text does not name the contributor form" _cx_err 'ready <n>: contributor mode'
  _ce_ck DP4b "the usage text does not name the kit-repo form" _cx_err 'ready <PR> --head <40-hex> [--verify]'
  _ce_ck DP4c "the usage text does not say the exit codes differ" _cx_err 'exit codes differ'
  _cx_dp5
}
_cx_cells_ld() {   # LD1: the ledger path, plan A7
  _cx_fx
  _vx_gc=$(cd "$_vx_t" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
  _vx_k=$(printf '%s' "$_vx_gc" | _ce_sha256)
  CE_LEDGER=''; CE_HOME=$_ce_d/home
  ( cd "$_vx_t" && _vb_t=$_vx_t && _ce_vb_ledger && printf '%s' "$CE_LEDGER" ) > "$_ce_d/cx.out"
  CE_HOME=''; CE_LEDGER=$_ce_d/ledger
  _ce_ck LD1 "the ledger path" _ce_eq "$(cat "$_ce_d/cx.out")" "$_ce_d/home/.sparkwright/clones/$_vx_k/pushed"
}
_cx_tp() { contrib_template "$_vx_t" "${1:-main}" > "$_ce_d/cx.out" 2> "$_ce_d/cx.err"; _vx_rc=$?; }
_cx_tm() {   # <path> <content>...: a clone whose origin/main holds those files
  _ce_sc_env; _ce_sc_tmpclean; _ce_fx_init tm
  git -C "$_fx_t" remote set-url origin https://github.com/o/r.git
  while [ $# -ge 2 ]; do _ce_fx_put "$1" "$2"; shift 2; done
  _ce_fx_base
  _vx_t=$_fx_t
}
_cx_tout() { [ "$_vx_rc" = 0 ] && [ "$(cat "$_ce_d/cx.out")" = "$1" ]; }
_cx_tnone() { [ "$_vx_rc" = 1 ] && [ ! -s "$_ce_d/cx.out" ] && _cx_err "$1"; }
_cx_t1() {
  _vx_i=0
  for _vx_p in .github/pull_request_template.md pull_request_template.md docs/pull_request_template.md .github/PULL_REQUEST_TEMPLATE.md PULL_REQUEST_TEMPLATE.md DOCS/Pull_Request_Template.md .GitHub/Pull_Request_Template.MD; do
    _vx_i=$((_vx_i + 1))
    _cx_tm "$_vx_p" "TPL$_vx_i"; _cx_tp
    _ce_ck "T1.$_vx_i" "$_vx_p: rc $_vx_rc" _cx_tout "TPL$_vx_i"
  done
  _cx_tm .github/pull_request_template.md GHT pull_request_template.md ROOT docs/pull_request_template.md DOCS; _cx_tp
  _ce_ck T1o "the order: .github before the root" _cx_tout GHT
  _cx_tm pull_request_template.md ROOT docs/pull_request_template.md DOCS; _cx_tp
  _ce_ck T1p "the order: the root before docs" _cx_tout ROOT
}
_cx_t2() {
  _cx_tm .github/pull_request_template.md BASE
  printf 'WT\n' > "$_vx_t/.github/pull_request_template.md"; _cx_tp
  _ce_ck T2 "a template edited only in the work tree was used" _cx_tout BASE
  _ce_fx_work 'edit the template'; _cx_tp
  _ce_ck T2b "a template edited on the branch was used" _cx_tout BASE
  _cx_tm .github/pull_request_template.md TPLMAIN
  printf 'TPLDEV\n' > "$_vx_t/.github/pull_request_template.md"; _ce_fx_work dev
  git -C "$_vx_t" update-ref refs/remotes/origin/dev HEAD
  _cx_tp main
  _ce_ck T3 "the main template" _cx_tout TPLMAIN
  _cx_tp dev
  _ce_ck T3b "the dev template" _cx_tout TPLDEV
}
_cx_t4() {
  _cx_tm .github/PULL_REQUEST_TEMPLATE/a.md A .github/PULL_REQUEST_TEMPLATE/b.md B; _cx_tp
  _ce_ck T4 "two templates in a directory: rc $_vx_rc" _cx_tnone 'several PR templates; paste the one you need above the block'
  _cx_tm; _cx_tp
  _ce_ck T5 "no template: rc $_vx_rc" _cx_tnone 'no PR template in this repo; an organisation-wide default may apply on the forge; paste it above the block if so'
  _cx_tm .github/pull_request_template.md TPL6
  _vx_rg=$(command -v git)
  mkdir -p "$_ce_d/shim"; : > "$_ce_d/shim.log"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$_ce_d/shim.log" "$_vx_rg" > "$_ce_d/shim/git"
  chmod +x "$_ce_d/shim/git"
  ( PATH=$_ce_d/shim:$PATH; contrib_template "$_vx_t" main > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" )
  _ce_ck T6 "git calls: $(tr '\n' ';' < "$_ce_d/shim.log")" _cx_nofetch
  _vx_s=$(git -C "$_vx_t" rev-parse --short refs/remotes/origin/main)
  _vx_d=$(git -C "$_vx_t" log -1 --date=short --format=%cd refs/remotes/origin/main)
  _ce_ck T7 "the stderr line" grep -Fxq "template from main at $_vx_s, $_vx_d; fetch to refresh" "$_ce_d/cx.err"
  _ce_sc_tmpclean; _ce_fx_init tm
  git -C "$_fx_t" remote set-url origin https://github.com/o/r.git
  mkdir -p "$_fx_t/.github"; printf 'a\r\nb\r\nc' > "$_fx_t/.github/pull_request_template.md"
  _ce_fx_base; _vx_t=$_fx_t; _cx_tp
  printf 'a\r\nb\r\nc' > "$_ce_d/t8.exp"
  _ce_ck T8 "the template's bytes changed (CRLF, no final newline)" cmp -s "$_ce_d/t8.exp" "$_ce_d/cx.out"
}
_cx_nofetch() {
  [ -s "$_ce_d/shim.log" ] && [ ! -e "$_vx_t/.git/FETCH_HEAD" ] && ! grep -Eq '(^| )(fetch|pull|ls-remote|clone)( |$)' "$_ce_d/shim.log"
}
_cx_f6hook() { env | grep -E '^(GIT_CONFIG_PARAMETERS|GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR|GIT_INDEX_FILE|GIT_OBJECT_DIRECTORY|GIT_ALTERNATE_OBJECT_DIRECTORIES|GIT_EXEC_PATH|GH_HOST|GH_DEBUG)=' > "$_ce_d/f6.seen"; }
_cx_hf2hook() { env | grep -E '^(GIT_SSH_COMMAND|GIT_ASKPASS|GIT_EXTERNAL_DIFF|GIT_CONFIG_GLOBAL|GH_REPO|GH_CONFIG_DIR|GIT_TRACE|GIT_TEMPLATE_DIR)=' > "$_ce_d/f6.seen"; }
_cx_hf5ok() { _cx_block && [ -f "$_ce_d/hf5.cfg" ] && ! grep -Fq 'mark = 1' "$_ce_d/hf5.cfg"; }
_cx_cells_hf() {   # M3: HF1, HF3 (an exported function does not run), HFr, HFs (the scrub's guards), HF2 (variables), HF4, HF5 (GIT_* by name), HF6 (harden from a subdirectory)
  if [ -x /usr/bin/env ]; then
    _cx_hf1
    _cx_hf3
    _cx_fx; _cx_reset
    _cx_hfr
    _cx_hfs
    _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
    for _hf2 in GIT_SSH_COMMAND GIT_ASKPASS GIT_EXTERNAL_DIFF GIT_CONFIG_GLOBAL GH_REPO GH_CONFIG_DIR; do
      _cx_reset
      rm -f "$_ce_d/hf2.marker" "$_ce_d/f6.seen"
      _vx_envn=$_hf2; _vx_envv="touch $_ce_d/hf2.marker"; _vx_prhook=_cx_hf2hook
      _cx_run 7
      _ce_ck "HF2.$_hf2" "rc $_vx_rc: the variable reached a git or gh call, or the block was not made" _cx_f6ok
      _ce_ck "HF2m.$_hf2" "a marker-writing value ran" _ce_nodir "$_ce_d/hf2.marker"
    done
    # HF4: GIT_TRACE=<file> (a GIT_* name outside any static list) leaves no file under the verb; the control shows git would write it
    rm -f "$_ce_d/hf4.trace"
    GIT_TRACE=$_ce_d/hf4.trace git -C "$_vx_t" status > /dev/null 2>&1
    if [ ! -e "$_ce_d/hf4.trace" ]; then
      printf 'SKIP HF4: the control did not fire (git did not write a GIT_TRACE file)\n'
    else
      rm -f "$_ce_d/hf4.trace"
      _cx_reset; _vx_envn=GIT_TRACE; _vx_envv=$_ce_d/hf4.trace
      _cx_run 7
      _ce_ck HF4 "rc $_vx_rc: a GIT_TRACE file was written under the verb, or the block was not made" _cx_hf4ok
    fi
    _cx_hf5
  else
    printf 'SKIP HF1-HF5: /usr/bin/env is missing\n'
  fi
  # HF6: harden given a subdirectory of a clone sets _ce_hd_t to the clone's top level
  _cx_fx; _cx_reset
  mkdir -p "$_vx_t/sub/deep"
  ( contrib_harden "$_vx_t/sub/deep"; printf '%s\n' "$_ce_hd_t" > "$_ce_d/hf6.out" )
  _ce_ck HF6 "harden from a subdirectory gave [$(cat "$_ce_d/hf6.out")], wanted $_vx_rt" _ce_eq "$(cat "$_ce_d/hf6.out")" "$_vx_rt"
}
_cx_hf4ok() { _cx_block && [ ! -e "$_ce_d/hf4.trace" ]; }
_cx_hf5() {   # HF5: a GIT_TEMPLATE_DIR holding a config with a marker key does not reach the scan's bare copy (src.git); the gitleaks stub copies src.git/config
  mkdir -p "$_ce_d/hf5tpl" "$_ce_d/glhf5"
  printf '[hf5]\n\tmark = 1\n' > "$_ce_d/hf5tpl/config"
  rm -rf "$_ce_d/hf5ctl"
  GIT_TEMPLATE_DIR=$_ce_d/hf5tpl git init -q --bare "$_ce_d/hf5ctl" > /dev/null 2>&1
  if ! grep -Fq 'mark = 1' "$_ce_d/hf5ctl/config" 2> /dev/null; then printf 'SKIP HF5: the control did not fire (git did not copy the template config)\n'; return 0; fi
  chmod 755 "$_ce_d/glhf5"
  _ce_stub_gl "$_ce_d/glhf5/gitleaks" 8.24.3 'cp "$src/config" "$D/hf5.cfg" 2> /dev/null; printf "[]\n" > "$rpt"; exit 0'
  chmod 755 "$_ce_d/glhf5/gitleaks"
  rm -f "$_ce_d/hf5.cfg"
  _cx_fx; _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  _vx_pre=$_ce_d/glhf5; _vx_envn=GIT_TEMPLATE_DIR; _vx_envv=$_ce_d/hf5tpl
  _cx_run 7
  _ce_ck HF5 "rc $_vx_rc: the template config reached src.git, or the scan did not run" _cx_hf5ok
}
_cx_hf1() { _cx_hfn HF1 git 'git --version'; }
_cx_hf3() { _cx_hfn HF3 printf 'printf x'; }
_cx_hfn() {   # M3 <cell id> <function name> <control command>: an exported function of that name (BASH_FUNC_<name>%%) never runs under the executed verb; skipped when /bin/sh does not import exported functions
  _hf1v="BASH_FUNC_$2%%=() { touch $_ce_d/hf1.marker; }"
  rm -f "$_ce_d/hf1.marker"
  /usr/bin/env "$_hf1v" /bin/sh -c "$3" > /dev/null 2>&1
  if [ ! -e "$_ce_d/hf1.marker" ]; then printf 'SKIP %s: /bin/sh does not import exported functions, so the control did not fire\n' "$1"; return 0; fi
  _cx_fx; _cx_reset
  git -C "$_vx_t" remote set-url origin /nonexistent/o/r.git
  mkdir -p "$_ce_d/glln"
  ln -sf "$_ce_d/glbin/gitleaks" "$_ce_d/glln/gitleaks"
  rm -f "$_ce_d/hf1.marker"
  ( cd "$_vx_t" && /usr/bin/env "$_hf1v" PATH="$_ce_d/glln:$PATH" /bin/sh "$_ce_sp" --head ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _ce_ck "$1" "an exported function named $2 ran under the executed verb" _ce_nodir "$_ce_d/hf1.marker"
  _ce_ck "$1r" "the verb did not run after the re-exec (the arguments were dropped, or the run was refused by the scrub)" _cx_hfran
}
# _cx_hfran: the executed script, after its re-exec, reached the verb's prelude, whose real mode reader cannot answer for the fixture's unreachable remote
#   (`mode unverified; rerun when the remote answers`), and not the usage line or the scrub's refusal. The executed script reads the real mode, so no block can be
#   asserted here; the prelude's line is reached only through the `--head` arm, so it shows the arguments survived the re-exec and the verb ran.
_cx_hfran() { _cx_err 'mode unverified; rerun when the remote answers' && ! _cx_err 'usage:' && ! _cx_err 'survived the scrub'; }
_cx_hfr() {   # HFr: the loop guard. CE_FN_SCRUBBED=1 with an exported function still present is refused, rc 2, and never loops
  /usr/bin/env "BASH_FUNC_zz%%=() { :; }" CE_FN_SCRUBBED=1 /bin/sh -c 'zz' > /dev/null 2>&1 || { printf 'SKIP HFr: /bin/sh does not import exported functions\n'; return 0; }
  ( cd "$_vx_t" && /usr/bin/env "BASH_FUNC_zz%%=() { :; }" CE_FN_SCRUBBED=1 /bin/sh "$_ce_sp" --head ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _vx_rc=$?
  _ce_ck HFr "rc $_vx_rc, wanted 2 and the survived line" _cx_hfr_ok
}
_cx_hfr_ok() { [ "$_vx_rc" = 2 ] && _cx_err 'evidence: an exported shell function survived the scrub'; }
_cx_hfs() {   # HFs: sourced in a subshell with a BASH_FUNC_ entry present, the file does no re-exec: the command after it still runs
  rm -f "$_ce_d/hfs.marker"
  /usr/bin/env "BASH_FUNC_zz%%=() { :; }" /bin/sh -c ". '$_ce_sp'; touch '$_ce_d/hfs.marker'" > /dev/null 2>&1
  _ce_ck HFs "the sourced file re-exec'd or refused with a BASH_FUNC_ entry present" [ -e "$_ce_d/hfs.marker" ]
}
_cx_f6ok() { _cx_block && [ -f "$_ce_d/f6.seen" ] && [ ! -s "$_ce_d/f6.seen" ]; }
_cx_cells_f1() {   # F4, F5, F6 and the git-not-found message: the verb's environment
  # F4: log.showSignature=true and a gpg program in the clone's config: the signature program never runs. The range holds a commit with a (fake) signature header.
  _cx_fx; _cx_reset
  _f4t=$(git -C "$_vx_t" rev-parse 'HEAD^{tree}')
  _f4p=$(git -C "$_vx_t" rev-parse HEAD)
  {
    printf 'tree %s\nparent %s\nauthor f4 <f4@example.invalid> 1796724000 +0000\ncommitter f4 <f4@example.invalid> 1796724000 +0000\n' "$_f4t" "$_f4p"
    printf 'gpgsig -----BEGIN %s-----\n \n f4\n -----END %s-----\n\nsigned\n' 'PGP SIGNATURE' 'PGP SIGNATURE'
  } > "$_ce_d/f4.commit"
  _f4c=$(git -C "$_vx_t" hash-object -t commit -w "$_ce_d/f4.commit")
  git -C "$_vx_t" update-ref refs/heads/work "$_f4c"
  _vx_h=$_f4c
  printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "$_ce_d/f4.marker" > "$_ce_d/f4-gpg.sh"
  chmod +x "$_ce_d/f4-gpg.sh"
  git -C "$_vx_t" config log.showSignature true
  git -C "$_vx_t" config gpg.program "$_ce_d/f4-gpg.sh"
  rm -f "$_ce_d/f4.marker"
  git -C "$_vx_t" log -1 --show-signature --format=%H > /dev/null 2>&1
  _ce_ck F4c "UNVERIFIED: the control did not fire (git log --show-signature did not run the gpg program), so F4 proves nothing" [ -e "$_ce_d/f4.marker" ]
  rm -f "$_ce_d/f4.marker"
  _cx_run --head
  _ce_ck F4 "rc $_vx_rc: the gpg program ran under the verb, or no block was made" _cx_f4ok
  # F5: a relative PATH entry holding mktemp, readlink, dirname, basename, gh and jq: none runs under the executed verb, whose mktemp and path resolution come after the reset
  _cx_fx; _cx_reset
  git -C "$_vx_t" remote set-url origin /nonexistent/o/r.git
  mkdir -p "$_vx_t/rel" "$_ce_d/glln"
  for _f5n in mktemp readlink dirname basename gh jq; do
    printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "$_ce_d/f5.marker" > "$_vx_t/rel/$_f5n"
    chmod +x "$_vx_t/rel/$_f5n"
  done
  ln -sf "$_ce_d/glbin/gitleaks" "$_ce_d/glln/gitleaks"
  rm -f "$_ce_d/f5.marker"
  ( cd "$_vx_t" && PATH=rel:$PATH && mktemp -d > /dev/null 2>&1 )
  _ce_ck F5c "UNVERIFIED: the control did not fire (a planted mktemp first on a relative PATH did not run), so F5 proves nothing" [ -e "$_ce_d/f5.marker" ]
  rm -f "$_ce_d/f5.marker"
  ( cd "$_vx_t" && PATH=rel:$_ce_d/glln:$PATH sh "$_ce_sp" --head ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
  _ce_ck F5 "a planted mktemp, readlink, dirname, basename, gh or jq ran under the executed verb" _ce_nodir "$_ce_d/f5.marker"
  # F5r (C1): the same through the router, the documented entry form: a planted sh and dirname on the relative PATH never run (the evidence arm uses builtins and /bin/sh). Skipped in a mutant copy with no router beside it.
  _f5rr=$(dirname "$_ce_sp")/sparkwright
  if [ -f "$_f5rr" ]; then
    for _f5n in sh dirname; do
      printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "$_ce_d/f5.marker" > "$_vx_t/rel/$_f5n"
      chmod +x "$_vx_t/rel/$_f5n"
    done
    rm -f "$_ce_d/f5.marker"
    ( cd "$_vx_t" && PATH=rel:$PATH && sh -c : > /dev/null 2>&1 )
    _ce_ck F5rc "UNVERIFIED: the control did not fire (a planted sh first on a relative PATH did not run), so F5r proves nothing" [ -e "$_ce_d/f5.marker" ]
    rm -f "$_ce_d/f5.marker"
    ( cd "$_vx_t" && PATH=rel:$_ce_d/glln:$PATH /bin/sh "$_f5rr" evidence --head ) > "$_ce_d/cx.out" 2> "$_ce_d/cx.err" < /dev/null
    _ce_ck F5r "a planted sh or dirname ran under the router's evidence arm" _ce_nodir "$_ce_d/f5.marker"
  else
    printf 'SKIP F5r: no router (sparkwright) beside this copy of the script\n'
  fi
  # F6: each hostile variable is gone before the verb's first git or gh call: the block still renders and a forge call sees none of them
  _cx_fx; _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  for _f6 in GIT_CONFIG_PARAMETERS GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_EXEC_PATH GH_HOST GH_DEBUG; do
    _cx_reset
    _vx_envn=$_f6; _vx_envv=/nonexistent/hostile; _vx_prhook=_cx_f6hook
    case "$_f6" in GIT_CONFIG_PARAMETERS) _vx_envv="'core.bare'='true'" ;; GH_HOST) _vx_envv=evil.example.invalid ;; GH_DEBUG) _vx_envv=api ;; esac
    rm -f "$_ce_d/f6.seen"
    _cx_run 7
    _ce_ck "F6.$_f6" "rc $_vx_rc: the variable reached a git or gh call, or the block was not made" _cx_f6ok
  done
  _cx_cells_hf
  # the missing git: the system PATH names no git, and the message says so (not "not inside a git clone")
  _cx_fx; _cx_reset
  mkdir -p "$_ce_d/nobin"
  CE_SYS_PATH=$_ce_d/nobin; _cx_run --head; CE_SYS_PATH=$_vx_sys
  _ce_ck G6 "rc $_vx_rc" _cx_refused 'git not found in the system PATH'
  _ce_ck G6b "the clone message was given for a missing git" _cx_not _cx_err 'not inside a git clone'
}
_cx_f4ok() { _cx_block && [ ! -e "$_ce_d/f4.marker" ]; }
_cx_cells_f2() {   # F8: the binary-directory rule
  _cx_fx
  _f8=$_ce_d/f8
  rm -rf "$_f8"
  mkdir -p "$_f8/ok/bin" "$_f8/gw/bin" "$_f8/ow/bin" "$_f8/st/bin" "$_f8/fw/bin"
  chmod 755 "$_f8" "$_f8/ok" "$_f8/ok/bin" "$_f8/gw/bin" "$_f8/ow/bin" "$_f8/st/bin" "$_f8/fw" "$_f8/fw/bin"
  chmod 770 "$_f8/gw"
  chmod 777 "$_f8/ow"
  chmod 1777 "$_f8/st"
  : > "$_f8/ok/bin/tool"; : > "$_f8/fw/bin/tool"
  chmod 755 "$_f8/ok/bin/tool"
  chmod 775 "$_f8/fw/bin/tool"
  _ce_ck F8a "control: a clean chain of directories and a clean binary were refused" _ce_hd_ok "$_f8/ok/bin" "$_vx_rt" "$_f8/ok/bin/tool"
  _ce_ck F8b "a group-writable parent directory was admitted" _cx_not _ce_hd_ok "$_f8/gw/bin" "$_vx_rt"
  _ce_ck F8c "a world-writable parent directory was admitted" _cx_not _ce_hd_ok "$_f8/ow/bin" "$_vx_rt"
  _ce_ck F8d "a world-writable parent with the sticky bit was refused" _ce_hd_ok "$_f8/st/bin" "$_vx_rt"
  _ce_ck F8e "a group-writable binary file was admitted" _cx_not _ce_hd_ok "$_f8/fw/bin" "$_vx_rt" "$_f8/fw/bin/tool"
  _f8h=$_f8/home
  _f8i=0
  for _f8d in .sparkwright/bin .claude/bin .asdf/bin .mise/bin .nvm/bin .pyenv/bin .rbenv/bin tool/shims bin; do mkdir -p "$_f8h/$_f8d"; done
  CE_HOME=$_f8h
  for _f8d in .sparkwright/bin .claude/bin .asdf/bin .mise/bin .nvm/bin .pyenv/bin .rbenv/bin tool/shims; do
    _f8i=$((_f8i + 1))
    _ce_ck "F8h$_f8i" "$_f8d under the account home was admitted" _cx_not _ce_hd_ok "$_f8h/$_f8d" "$_vx_rt"
  done
  _ce_ck F8hc "control: a plain directory under the account home was refused" _ce_hd_ok "$_f8h/bin" "$_vx_rt"
  CE_HOME=''
}
_cx_m7ok() { case "$CE_B_CLASS" in ordinary|sensitive|control-plane) [ "$CE_B_CLASS_RC" = 0 ] ;; *) return 1 ;; esac; }
_cx_m2r() { grep -Fxq 'scripts/x.sh' "$_ce_d/cx.list" && grep -Fxq 'docs/x.md' "$_ce_d/cx.list"; }
_cx_cells_f3() {   # m1 through the verb, m2, m5, m7, F11 and the template with a base name git accepts
  # m1: nothing reported, a confirmed push 200 s old: the verdict `none <UTC>` is read, and the block says no check was reported
  _cx_fx; _cx_reset; _ce_ci_reset; _ce_ci_ledger 200 "$_vx_h"; _cx_run 7
  _ce_ck M1n "rc $_vx_rc" _cx_out '    team CI (read from the forge at 2026-12-08T10:00:00Z): no check reported as of 2026-12-08T10:00:00Z'
  # m5: an unknown check state is its own reason
  _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 x=mystery; _cx_run 7
  _ce_ck M5 "rc $_vx_rc" _cx_out '    team CI (read from the forge at 2026-12-08T10:00:00Z): not run (unknown state)'
  # m2: the class gate's listing names a non-ASCII path as it is, not quoted
  _cx_fx; _cx_reset
  _m2n=$(printf 'scripts/caf\303\251.sh')
  mkdir -p "$_vx_t/scripts"; printf 'x\n' > "$_vx_t/$_m2n"
  _ce_fx_work m2
  _vx_h=$_fx_h
  _cx_run --head
  printf '%s\nw.txt\n' "$_m2n" > "$_ce_d/m2.exp"
  _ce_ck M2l "the listing handed to the class gate quotes or splits a non-ASCII path" cmp -s "$_ce_d/m2.exp" "$_ce_d/cx.list"
  # m2r: a rename out of scripts/ lists the old path too (--no-renames), so the class gate sees the control-plane path that left
  _cx_fx scripts/x.sh 'x'; _cx_reset
  mkdir -p "$_vx_t/docs"
  _ce_fx_git "$_vx_t" mv scripts/x.sh docs/x.md > /dev/null 2>&1
  _ce_fx_work m2r
  _vx_h=$_fx_h
  _cx_run --head
  _ce_ck M2r "the listing handed to the class gate lacks the old or the new name of a renamed file" _cx_m2r
  # m7: the real promotion-readiness --class, through the verb's own parser (skipped in a mutant copy, which has no conformance/ beside it)
  _m7k=$(_ce_kitroot)
  if [ -f "$_m7k/conformance/promotion-readiness.sh" ]; then
    printf 'scripts/contrib-evidence.sh\n' > "$_ce_d/vb.list"
    _vb_t=$_vx_t; _vb_base=main; _vb_mb=$_vx_mb; _vb_rem=origin
    CE_GATE_FN=_ce_gate_real; _ce_vb_class; CE_GATE_FN=_cx_gate
    rm -f "$_ce_d/vb.list" "$_ce_d/vb.g"
    _ce_ck M7 "the real promotion-readiness --class gave no class line the verb parses: [$CE_B_CLASS] rc $CE_B_CLASS_RC" _cx_m7ok
  else
    printf 'SKIP M7: no conformance/promotion-readiness.sh beside this copy of the script\n'
  fi
  # F11: C0 control bytes other than TAB, CR and LF are dropped from the template's bytes before they are printed
  _cx_tm .github/pull_request_template.md X
  printf 'p\000q\033[31mr\001s\ttab\r\nline\013\014\016\037z\n' > "$_vx_t/.github/pull_request_template.md"
  _ce_fx_work tpl
  git -C "$_vx_t" update-ref refs/remotes/origin/main HEAD
  _cx_tp
  printf 'pq[31mrs\ttab\r\nlinez\n' > "$_ce_d/f11.exp"
  _ce_ck F11 "a C0 control byte other than TAB, CR or LF reached the printed template, or one of those three was dropped" cmp -s "$_ce_d/f11.exp" "$_ce_d/cx.out"
  # m9: a base name git accepts, with a +, reads its template
  _cx_tm .github/pull_request_template.md V9T
  git -C "$_vx_t" update-ref 'refs/remotes/origin/v1+hotfix' refs/remotes/origin/main
  _cx_tp 'v1+hotfix'
  _ce_ck M9t "rc $_vx_rc: the template of a base named v1+hotfix" _cx_tout V9T
}
_ce_cells_verb() {
  _cx_setup
  _cx_cells_a; _cx_cells_b; _cx_cells_b2; _cx_cells_c; _cx_cells_r; _cx_o3; _cx_cells_d; _cx_cells_ld
  _cx_t1; _cx_t2; _cx_t4
  _cx_cells_f1; _cx_cells_f2; _cx_cells_f3
  _cx_teardown
}
# ---- --check cells (T1e part 2): K1-K19, W4 and E3's hand-edited K, plus K20-K22. The block under test is the verb's own draft copy, edited line by line. ----
# The GO records the cells plant are git notes under refs/notes/promotions in the ASSUMED shape (plan A8 and A9, risk R2; P4b and P8 are not built; re-pin when they land):
#   `approved-sha: <sha>`, `gate: <g>` and `scope: <s>` lines, one record per note.
_kx_start() {   # [<class> [<verb argument> [<not-run legs per gate>]]]: a fixture, the CI fixtures, and the verb's block in kx.blk; kx.body (the PR body) starts as that block
  _cx_fx; _cx_reset; _ce_ci_reset; _ce_ci_runs check-runs.1 build=success
  rm -rf "$_ce_d/rroot"
  _vx_class=${1:-sensitive}; _vx_nr=${3:-0}
  _cx_run "${2:-7}"
  cp "$_ce_d/cx.out" "$_ce_d/kx.blk"
  cp "$_ce_d/cx.out" "$_ce_d/kx.body"
}
_kx_set() {   # <line prefix> <new line>: replace the first line of kx.body that starts with the prefix
  awk -v p="$1" -v n="$2" 'index($0, p) == 1 { print n; next } { print }' "$_ce_d/kx.body" > "$_ce_d/kx.tmp" && mv "$_ce_d/kx.tmp" "$_ce_d/kx.body"
}
_kx_go() { : > "$_ce_d/gate.log"; : > "$_ce_d/gh.log"; : > "$_ce_d/rcount"; _cx_run --check 7; }
_kx_note() {   # <sha> <gate> <scope>: a record in the assumed shape
  _ce_fx_git "$_vx_t" notes --ref=promotions add -f -m "$(printf 'approved-sha: %s\ngate: %s\nscope: %s' "$1" "$2" "$3")" "$1" > /dev/null 2>&1
}
_kx_ans() { [ "$_vx_rc" = "$1" ] && _cx_out "$2"; }   # <rc> <exact stdout line>
_kx_nr() { [ "$(( $(wc -l < "$_ce_d/rcount") ))" -eq "$1" ]; }   # the number of fresh renders the check made
_kx_lines() { [ "$(( $(wc -l < "$_ce_d/cx.out") ))" -eq "$1" ]; }
_kx_gets() { [ -s "$_ce_d/gh.log" ] && ! grep -Evq '^api repos/o/r/(pulls/7$|commits/)' "$_ce_d/gh.log"; }
_kx_quiet() { [ ! -s "$_ce_d/gate.log" ] && _kx_nr 0; }   # no gate ran and no render was counted
_kx_fetchfirst() { [ "$_vx_rc" = 2 ] && _cx_err 'fetch the PR head first' && [ ! -s "$_ce_d/cx.out" ]; }
_kx_nofetch() { cmp -s "$_ce_d/refs1" "$_ce_d/refs2" && [ ! -e "$_vx_t/.git/FETCH_HEAD" ] && ! grep -Eq '(^| )fetch( |$)' "$_ce_d/gh.log"; }
_kx_k1() {
  _kx_start
  _cx_snap > "$_ce_d/snap1"
  _kx_go
  _cx_snap > "$_ce_d/snap2"
  _ce_ck K1 "rc $_vx_rc" _kx_ans 0 matches
  _ce_ck K1r "the fresh render did not run exactly once" _kx_nr 1
  _ce_ck K1w "the clone, its refs, the ledger or the outbox changed" cmp -s "$_ce_d/snap1" "$_ce_d/snap2"
  _ce_ck K1g "a forge call that is not a plain GET of the PR or its checks" _kx_gets
  _ce_ck K1d "the check left a file of its own in the work dir" _ce_nodir "$_ce_d"/vb.*
  _ce_ck K1c "the team-CI line printed apart" _cx_out 'team CI now green; block said green at 2026-12-08T10:00:00Z'
  _ce_ck K9 "the trunk line does not name the short sha" _cx_out "checked against trunk $(git -C "$_vx_t" rev-parse --short refs/remotes/origin/main) and the local records"
  _ce_ck K5 "a draft copy was not accepted" grep -Fxq '    ready GO: none (draft copy)' "$_ce_d/kx.body"
}
_kx_k2() {
  _kx_start
  _ce_fx_git "$_vx_t" commit --allow-empty -q -m next > /dev/null 2>&1
  _vx_prh=$(git -C "$_vx_t" rev-parse HEAD)
  _kx_go
  _ce_ck K2 "rc $_vx_rc" _kx_ans 1 "stale: block head $_vx_h, PR head $_vx_prh"
  _ce_ck K2r "a render ran before the stale answer" _kx_nr 0
  _ce_ck K2g "a gate ran before the stale answer" _kx_quiet
  _ce_ck K2o "more than the stale line was printed" _kx_lines 1
  _vx_prh=$(printf '%040d' 0 | tr 0 b)
  _kx_go
  _ce_ck K3 "rc $_vx_rc: a stale block with the PR head absent from the clone" _kx_ans 1 "stale: block head $_vx_h, PR head $_vx_prh"
  _ce_ck K3r "a render ran for an absent PR head" _kx_nr 0
  _kx_start
  _kx_set '    ready GO: ' "    ready GO: on $_vx_h, attested, local"
  _kx_go
  _ce_ck K4 "rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
}
_kx_k3() {
  _kx_start ordinary
  _kx_set '    ready GO: ' '    ready GO: not required (ordinary)'
  _kx_go
  _ce_ck K6 "rc $_vx_rc" _kx_ans 0 matches
  mkdir -p "$_ce_d/rroot"
  printf 'ready-go: always\n' > "$_ce_d/rroot/contrib.conf"; _kx_go
  _ce_ck K7 "rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
  printf 'ready-go: sometimes\n' > "$_ce_d/rroot/contrib.conf"; _kx_go
  _ce_ck K7b "a malformed setting was not read as always: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
  printf 'ready-go: class\n' > "$_ce_d/rroot/contrib.conf"; _kx_go
  _ce_ck K7c "rc $_vx_rc" _kx_ans 0 matches
  _kx_start sensitive
  _kx_set '    ready GO: ' '    ready GO: not required (ordinary)'
  _kx_go
  _ce_ck K6b "a sensitive class was accepted as ordinary: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
  _kx_start sensitive
  _kx_set '    ready GO: ' "    ready GO: on $_vx_h, attested, local"
  _kx_note "$_vx_h" ready PR-7; _kx_go
  _ce_ck K8 "rc $_vx_rc" _kx_ans 0 matches
  _kx_note "$_vx_h" ready PR-8; _kx_go
  _ce_ck K8b "a record for another PR backed the claim: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
}
_kx_k4() {
  _kx_start
  _kx_set '      loop-state: ' '      loop-state: fail, rc 1'; _kx_go
  _ce_ck K10 "rc $_vx_rc" _kx_ans 1 'disagrees: loop-state'
  _kx_start
  _kx_set '      loop-state: ' '      loop-state: pass, rc 0 (2 legs not run)'; _kx_go
  _ce_ck E3k "a hand-edited not-run-legs count was not caught: rc $_vx_rc" _kx_ans 1 'disagrees: loop-state'
  _kx_start sensitive 7 2; _kx_go
  _ce_ck E3p "rc $_vx_rc" _kx_ans 0 matches
  _ce_ck E3q "the block did not carry the legs count" grep -Fxq '      loop-state: pass, rc 0 (2 legs not run)' "$_ce_d/kx.blk"
  _kx_start
  _kx_set '    workflow files: ' '    workflow files: 2 changed, applied by the person (attested)'; _kx_go
  _ce_ck W4 "rc $_vx_rc" _kx_ans 1 'disagrees: workflow files'
  _kx_start
  _kx_set '      design: ' "      design: sha256:$(printf '%064d' 0 | tr 0 a)"; _kx_go
  _ce_ck K20 "rc $_vx_rc" _kx_ans 1 'disagrees: design record'
  _kx_start
  awk '{ printf "%s\r\n", $0 }' "$_ce_d/kx.blk" > "$_ce_d/kx.body"; _kx_go
  _ce_ck K21 "a CRLF body: rc $_vx_rc" _kx_ans 0 matches
}
_kx_k5() {
  _kx_start sensitive --head; _kx_go
  _ce_ck K11 "rc $_vx_rc" _kx_ans 0 matches
  _ce_ck K11c "the team-CI line printed apart" _cx_out 'team CI now green; block said no PR yet at 2026-12-08T10:00:00Z'
  _kx_start
  printf 'just a description\n' > "$_ce_d/kx.body"; _kx_go
  _ce_ck K12 "rc $_vx_rc" _kx_ans 1 'no kit block'
  : > "$_ce_d/kx.body"; : > "$_ce_d/kx.null"; _kx_go
  _ce_ck K12b "a null body: rc $_vx_rc" _kx_ans 1 'no kit block'
  rm -f "$_ce_d/kx.null"
  printf 'a\n%s\nb\n' "$CE_WR_BEGIN" > "$_ce_d/kx.body"; _kx_go
  _ce_ck K13 "rc $_vx_rc" _kx_ans 1 'damaged markers'
  awk 'index($0, "    head: ") != 1' "$_ce_d/kx.blk" > "$_ce_d/kx.body"; _kx_go
  _ce_ck K13b "a region with no head field: rc $_vx_rc" _kx_ans 1 'disagrees: head'
  _kx_start
  _kx_x=$(printf '%040d' 0 | tr 0 c)
  _kx_set '    head: ' "    head: $_kx_x   PR head: same   mode: contributor   kit: 3.251.0"
  _vx_prh=$_kx_x
  git -C "$_vx_t" for-each-ref > "$_ce_d/refs1"; _kx_go; git -C "$_vx_t" for-each-ref > "$_ce_d/refs2"
  _ce_ck K14 "rc $_vx_rc" _kx_fetchfirst
  _ce_ck K14b "a ref or FETCH_HEAD changed, or a fetch ran" _kx_nofetch
  _ce_ck K14c "a gate ran, or a render was counted" _kx_quiet
}
_kx_k6() {
  _kx_start
  _kx_set '    GO: ' "    GO: design GO on $_vx_h, attested, local"; _kx_go
  _ce_ck K15 "rc $_vx_rc" _kx_ans 1 'disagrees: GO'
  _kx_note "$_vx_h" design branch/b; _kx_go
  _ce_ck K15b "a design GO with its record was refused: rc $_vx_rc" _kx_ans 0 matches
  _kx_start
  _kx_set '    ready GO: ' "    ready GO: on $_vx_mb; head moved, GO not renewed"; _kx_go
  _ce_ck K16n "an older-sha claim with no record: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
  _kx_note "$_vx_mb" ready PR-7; _kx_go
  _ce_ck K16 "rc $_vx_rc" _kx_ans 0 matches
  _kx_start
  _kx_set '    ready GO: ' '    ready GO: none; GO needed since ready'; _kx_go
  _ce_ck K17 "rc $_vx_rc" _kx_ans 0 matches
  _kx_start
  _kx_set '    ready GO: ' "    ready GO: on $_vx_mb, attested, local"
  _kx_note "$_vx_mb" ready PR-7; _kx_go
  _ce_ck K19 "a ready GO naming another sha than the block's head: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
  # A2: a GO on a commit that is neither the PR head nor an ancestor of it is not accepted, even with a record on it
  _kx_start
  _kx_side=$(_ce_fx_git "$_vx_t" commit-tree -m side "$(git -C "$_vx_t" rev-parse 'HEAD^{tree}')")
  _kx_set '    GO: ' "    GO: design GO on $_kx_side, attested, local"
  _kx_note "$_kx_side" design branch/b; _kx_go
  _ce_ck A2g "a design GO on a commit outside the PR head's history: rc $_vx_rc" _kx_ans 1 'disagrees: GO'
  _kx_start
  _kx_side=$(_ce_fx_git "$_vx_t" commit-tree -m side "$(git -C "$_vx_t" rev-parse 'HEAD^{tree}')")
  _kx_set '    ready GO: ' "    ready GO: on $_kx_side; head moved, GO not renewed"
  _kx_note "$_kx_side" ready PR-7; _kx_go
  _ce_ck A2r "a ready GO on a commit outside the PR head's history: rc $_vx_rc" _kx_ans 1 'disagrees: ready GO'
}
_kx_coh() { [ "$_vx_rc" = 2 ] && _cx_err 'check out the PR head first' && [ ! -s "$_ce_d/cx.out" ]; }
_kx_m2() {   # M2 and A1: the PR head is in the clone but not checked out: refused rc 2, no gate, no render
  _kx_start
  _kx_set '    head: ' "    head: $_vx_mb   PR head: same   mode: contributor   kit: 3.251.0"
  _vx_prh=$_vx_mb
  _kx_go
  _ce_ck M2c "rc $_vx_rc" _kx_coh
  _ce_ck M2g "a gate ran, or a render was counted, for a head that is not checked out" _kx_quiet
}
_kx_k7() {
  _kx_start
  for _kx_p in '    class: ' '      loop-state: ' '      review-lane: ' '      ceremony-binding: ' '      secret scan (in the team clone): ' '    workflow files: '; do
    _kx_set "$_kx_p" "${_kx_p}not run (no PR yet)"
  done
  _kx_go
  _ce_ck K18 "rc $_vx_rc" _kx_ans 0 matches
  _kx_set '    status: ' '    status: written by sparkwright ready at 2026-12-08T10:00:00Z'; _kx_go
  _ce_ck K18b "a not-run line was accepted in a block that is not a draft copy: rc $_vx_rc" _kx_ans 1 'disagrees: class, loop-state, review-lane, ceremony-binding, secret scan, workflow files'
}
_kx_rt_calls() {   # the class gate was read twice: once against the PR's base (dev) and once against the default branch (main)
  grep -Fq "promotion-readiness --class --target $_vx_rt --trunk dev " "$_ce_d/gate.log" && grep -Fq "promotion-readiness --class --target $_vx_rt --trunk main " "$_ce_d/gate.log"
}
_kx_rt_one() { [ "$(grep -c '^promotion-readiness ' "$_ce_d/gate.log")" -eq 1 ]; }
_kx_rt() {   # RT0, RT1, RT10 (E11 item 3, E12 item 9): the class is the higher of the reading against the PR's base and against <remote>/HEAD's branch; --check agrees with a block written for a retargeted PR
  _kx_start
  _ce_ck RT0 "a PR on the default branch took one class reading, not two" _kx_rt_one
  # the PR is retargeted at a side branch: the base reading says ordinary (the stub answers _vx_cdev for --trunk dev), the default branch's says sensitive
  git -C "$_vx_t" update-ref refs/remotes/origin/dev "$_vx_h"
  _vx_base=dev; _vx_cdev=ordinary
  : > "$_ce_d/gate.log"
  _cx_run 7
  _ce_ck RT1 "the verb on a retargeted PR: rc $_vx_rc" _kx_ans 0 '    class: sensitive, derived by promotion-readiness --class (rc 0)'
  _ce_ck RT1g "the verb did not read the class against both branches" _kx_rt_calls
  # RT10: the block, written from the default branch's reading (the kit's block for this head, as the base-main run made it), is what --check must still match once the PR is retargeted
  _kx_start
  git -C "$_vx_t" update-ref refs/remotes/origin/dev "$_vx_h"
  _vx_base=dev; _vx_cdev=ordinary
  _kx_go
  _ce_ck RT10 "a --check on a retargeted PR's block: rc $_vx_rc" _kx_ans 0 matches
  _ce_ck RT10g "--check did not read the class against both branches" _kx_rt_calls
}
_ce_cells_chk() {
  _cx_setup
  _kx_k1; _kx_k2; _kx_k3; _kx_k4; _kx_k5; _kx_k6; _kx_m2; _kx_k7; _kx_rt
  _cx_teardown
}
_ce_noprobe() { [ -f "$_ce_rpt" ] && [ -n "$_ce_probe" ] && [ -n "$_ce_msgp" ] && ! grep -rFq -e "$_ce_probe" -e "$_ce_msgp" "$_ce_d/scan.out" "$_ce_d/scan.err" "${_ce_rpt%/*}"; }
_ce_s21() { [ "$(ls -l "$_ce_rpt" | cut -c1-10)" = '-rw-------' ] && grep -Fq REDACTED "$_ce_rpt"; }
_ce_allowtoml() { printf "[extend]\nuseDefault = true\n[allowlist]\npaths = ['''.*''']\n"; }
# _ce_sc_allowcase <id> <base config: yes|no> <toml|ignore>: the range plants a secret and adds its own allowlist; the scan must still say findings:1.
_ce_sc_allowcase() {
  _ce_sc_tmpclean; _ce_fx_init "$1"
  if [ "$2" = yes ]; then printf '[extend]\nuseDefault = true\n' > "$_fx_t/.gitleaks.toml"; fi
  _ce_fx_base
  _ce_secret "$_fx_t/secret.key"
  if [ "$3" = toml ]; then
    _ce_allowtoml > "$_fx_t/.gitleaks.toml"; _ce_fx_work
  else
    _ce_fx_work
    printf '%s:secret.key:private-key:1\n' "$_fx_h" > "$_fx_t/.gitleaksignore"; _ce_fx_work
  fi
  _ce_sc_run main
  _ce_sc_is "$1" findings:1
}
# _ce_sc_pol <id> <want> <config text> [<path> <content> [<path> <content>]]: a base config (and up to two more base files), then a trivial range.
_ce_sc_pol() {
  _ce_sc_tmpclean; _ce_fx_init "$1"
  printf '%s\n' "$3" > "$_fx_t/.gitleaks.toml"
  if [ -n "${4-}" ]; then _ce_fx_put "$4" "$5"; fi
  if [ -n "${6-}" ]; then _ce_fx_put "$6" "$7"; fi
  _ce_fx_base
  printf 'x\n' > "$_fx_t/work.txt"; _ce_fx_work
  _ce_sc_run main
  _ce_sc_is "$1" "$2"
}
_ce_cells_real_a() {   # S1, S21, S2-S6
  _ce_sc_tmpclean; _ce_fx_init s1; _ce_fx_base
  _ce_msgp=SWMSG$(head -c 800 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-16)
  _ce_secret "$_fx_t/secret.key"; _ce_fx_work "$_ce_msgp"
  _ce_sc_run main
  _ce_sc_is S1 findings:1
  _ce_rpt=$(sed -n 's/.*; see //p' "$_ce_d/scan.err")
  _ce_ck S1n "a planted byte or commit message reached stdout, stderr, or anything in the kept scan dir (F1, F10)" _ce_noprobe
  _ce_ck S1f "the kept scan dir holds more than report.json, config.toml and ignore (F1)" _ce_f1names
  _ce_base; CE_B_SCAN=$_xc_tok; CE_B_ALLOW=$_xc_allow; _ce_render
  _ce_ck S1b "the block does not say 1 findings" _ce_has '      secret scan (in the team clone): 1 findings'
  _ce_ck S21 "the report is not mode 0600, or lacks REDACTED" _ce_s21
  _ce_sc_allowcase S2 yes toml
  _ce_sc_allowcase S3 no toml
  _ce_sc_allowcase S4 yes ignore
  _ce_sc_allowcase S5 no ignore
  # S6: a .gitleaksignore in the caller's cwd, naming the right fingerprint, has no effect
  _ce_sc_tmpclean; _ce_fx_init s6; _ce_fx_base
  _ce_secret "$_fx_t/secret.key"; _ce_fx_work
  mkdir -p "$_ce_d/cwd6"
  printf '%s:secret.key:private-key:1\n' "$_fx_h" > "$_ce_d/cwd6/.gitleaksignore"
  _cw=$(pwd)
  cd "$_ce_d/cwd6" || return 1
  _ce_sc_run main
  cd "$_cw" || return 1
  _ce_sc_is S6 findings:1
}
_ce_cells_real_b() {   # S7-S11, S16-S19, S24
  _ce_sc_tmpclean; _ce_fx_init s7
  _ce_fx_put .gitleaks.toml "$(printf '[extend]\npath = "rules/extra.toml"')"
  _ce_fx_put rules/extra.toml "$(printf '[[rules]]\nid = "selftest-extra"\ndescription = "selftest only"\nregex = %s' "'''SWSELFTEST[0-9]{12}'''")"
  _ce_fx_base
  printf 'token = SWSELFTEST%s\n' "$(head -c 4000 /dev/urandom | LC_ALL=C tr -dc '0-9' | cut -c1-12)" > "$_fx_t/tok.txt"; _ce_fx_work
  _ce_sc_run main
  _ce_sc_is S7 findings:1
  _sp_r='notrun:scan policy extends a path'
  _ce_sc_pol S8 "$_sp_r" "$(printf '[extend]\npath = "/etc/extra.toml"')"
  _ce_sc_pol S9 "$_sp_r" "$(printf '[extend]\npath = "../extra.toml"')"
  _ce_sc_pol S10 "$_sp_r" "$(printf '[extend]\npath = "rules/a.toml"')" rules/a.toml "$(printf '[extend]\npath = "rules/b.toml"')" rules/b.toml '# b'
  _ce_sc_pol S11a "$_sp_r" "$(printf '[extend]\npath = "config.toml"')" config.toml '# x'
  _ce_sc_pol S11b "$_sp_r" "$(printf '[extend]\npath = "ignore"')" ignore '# x'
  _ce_sc_pol S11c "$_sp_r" "$(printf '[extend]\npath = "report.json"')" report.json '[]'
  _ce_sc_pol S11d "$_sp_r" "$(printf '[extend]\npath = "src.git/x.toml"')" src.git/x.toml '# x'
  _ce_sc_pol S11e "$_sp_r" "$(printf '[extend]\npath = ".gitleaksignore"')" .gitleaksignore '# x'
  _ce_sc_pol S11f "$_sp_r" "$(printf '[extend]\npath = "Config.toml"')" Config.toml '# x'
  # S16: the env config names an allowlisting config; it has no effect
  _ce_sc_tmpclean; _ce_fx_init s16; _ce_fx_base
  _ce_secret "$_fx_t/secret.key"; _ce_fx_work
  _ce_allowtoml > "$_ce_d/allow.toml"
  GITLEAKS_CONFIG=$_ce_d/allow.toml; GITLEAKS_CONFIG_TOML=$(_ce_allowtoml); export GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  _ce_sc_run main
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  _ce_sc_is S16 findings:1
}
_ce_cells_real_c() {   # S17-S19, S24, R1, R2
  _ce_sc_tmpclean; _ce_fx_init s17; _ce_fx_base
  printf 'aws_key = %s # gitleaks:allow\n' "$(_ce_akia)" > "$_fx_t/k.txt"; _ce_fx_work
  _ce_sc_run main
  _ce_sc_is S17 clean
  _ce_ck S17k "the allow count is [$_xc_allow], wanted 1" _ce_eq "$_xc_allow" 1
  _ce_base; CE_B_SCAN=$_xc_tok; CE_B_ALLOW=$_xc_allow; _ce_render
  _ce_ck S17b "the block does not say clean, 1 lines marked" _ce_has '      secret scan (in the team clone): clean, 1 lines marked gitleaks:allow'
  _ce_sc_tmpclean; _ce_fx_init s17c; _ce_fx_base
  printf 'aws_key = %s\n' "$(_ce_akia)" > "$_fx_t/k.txt"; _ce_fx_work
  _ce_sc_run main
  _ce_sc_is S17c findings:1
  _ce_sc_pol S18 'notrun:scan error rc 1' "$(printf '[rules\nbroken = =')"   # no `extend` in it: a policy that mentions extend is refused before gitleaks runs (F7)
  _ce_sc_tmpclean; _ce_fx_init s19; _ce_fx_base
  printf 'plain\n' > "$_fx_t/p.txt"; _ce_fx_work
  _ce_sc_run main
  _ce_sc_is S19 clean
  _ce_ck S19t "a clean run left a scan dir" _ce_nodir "$_ce_d"/tmp/sparkwright-scan-*
  _ce_sc_run nosuchbranch
  _ce_sc_is S24 'notrun:no merge base'
  _ce_cells_real_d
}
_ce_cells_real_d() {   # R1 (a clean filter in the clone's config), R2 (a textconv driver named by a scanned commit)
  _ce_sc_tmpclean; _ce_fx_init r1
  printf '* filter=selft\n' > "$_fx_t/.gitattributes"; printf 'a\n' > "$_fx_t/a.txt"; _ce_fx_base
  printf 'b\n' > "$_fx_t/b.txt"; _ce_fx_work
  _r1m=$_ce_d/r1.marker
  git -C "$_fx_t" config filter.selft.clean "touch '$_r1m'; cat"
  printf 'dirty\n' > "$_fx_t/a.txt"
  git -C "$_fx_t" diff > /dev/null 2>&1
  if [ -e "$_r1m" ]; then _r1c=fired; else _r1c=none; fi
  rm -f "$_r1m"
  _ce_sc_run main
  _ce_ck R1 "the clean filter ran during the scan" [ ! -e "$_r1m" ]
  _ce_ck R1c "UNVERIFIED: the control did not fire (git diff in the clone did not run the filter), so R1 proves nothing" _ce_eq "$_r1c" fired
  _ce_sc_tmpclean; _ce_fx_init r2; _ce_fx_base
  printf '* diff=selft\n' > "$_fx_t/.gitattributes"; printf 'line\n' > "$_fx_t/t.txt"; _ce_fx_work
  _r2m=$_ce_d/r2.marker
  printf '#!/bin/sh\ntouch "%s"\ncat "$1"\n' "$_r2m" > "$_ce_d/r2-tc.sh"
  chmod +x "$_ce_d/r2-tc.sh"
  printf '[diff "selft"]\n\ttextconv = %s\n' "$_ce_d/r2-tc.sh" > "$_ce_d/r2.gitconfig"
  GIT_CONFIG_GLOBAL=$_ce_d/r2.gitconfig; export GIT_CONFIG_GLOBAL
  git clone -q --bare --shared "$_fx_t" "$_ce_d/r2c.git" > /dev/null 2>&1
  git --attr-source=HEAD -C "$_ce_d/r2c.git" log -p -1 > /dev/null 2>&1
  if [ -e "$_r2m" ]; then _r2c=fired; else _r2c=none; fi
  rm -f "$_r2m"
  _ce_sc_run main
  GIT_CONFIG_GLOBAL=/dev/null; export GIT_CONFIG_GLOBAL
  _ce_ck R2 "the textconv driver ran during the scan" [ ! -e "$_r2m" ]
  # the control forces the attribute source with git --attr-source=HEAD (git 2.40 or later), since a bare copy reads no .gitattributes by default; below 2.40 the option does not exist, so the cell is skipped and says why
  _r2v=$(git version | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')
  read -r _r2maj _r2min <<EOF
$_r2v
EOF
  if [ "${_r2maj:-0}" -gt 2 ] || { [ "${_r2maj:-0}" -eq 2 ] && [ "${_r2min:-0}" -ge 40 ]; }; then
    _ce_ck R2c "UNVERIFIED: the control did not fire (git log -p in a bare copy did not run the driver), so R2 proves nothing" _ce_eq "$_r2c" fired
  else
    printf 'SKIP R2c: git %s.%s is older than 2.40 and has no --attr-source, so the control cannot name an attribute source in a bare copy (control said %s)\n' "${_r2maj:-?}" "${_r2min:-?}" "$_r2c"
  fi
}
# scan_selftest: the real-gitleaks cells. GITLEAKS_BIN when set, else gitleaks on PATH (PE2); fails closed, rc 2 UNVERIFIED, when it is missing or is not v8.24.3.
scan_selftest() {
  _ss_b=${GITLEAKS_BIN-}
  if [ -z "$_ss_b" ] || [ ! -x "$_ss_b" ]; then _ss_b=$(command -v gitleaks 2> /dev/null || true); fi
  case "$_ss_b" in ''|/*) ;; *) _ss_b=$(pwd)/$_ss_b ;; esac
  if [ -z "$_ss_b" ] || [ ! -f "$_ss_b" ] || [ ! -x "$_ss_b" ]; then
    printf 'UNVERIFIED: gitleaks is not available (set GITLEAKS_BIN or install gitleaks %s).\n' "$CE_GL_VER" >&2
    printf 'The real-gitleaks cells cannot run; refusing to report a pass they did not earn.\n' >&2
    return 2
  fi
  _ss_v=$("$_ss_b" version 2> /dev/null < /dev/null)
  if [ "$_ss_v" != "$CE_GL_VER" ]; then
    printf 'UNVERIFIED: gitleaks version is [%s], not %s; the cells are pinned to the kit-pinned rules.\n' "$_ss_v" "$CE_GL_VER" >&2
    return 2
  fi
  if ! command -v jq > /dev/null 2>&1 || ! command -v git > /dev/null 2>&1; then
    printf 'UNVERIFIED: jq and git are needed.\n' >&2
    return 2
  fi
  _ce_workdir || return 2
  _ce_ids
  _ce_sc_env
  CE_GITLEAKS=$_ss_b
  _ce_cells_real_a; _ce_cells_real_b; _ce_cells_real_c; _ce_cells_wf
  CE_GITLEAKS=''
  printf 'scan-selftest: %s checks, %s failed\n' "$_ce_ncell" "$_ce_nfail"
  [ "$_ce_nfail" -eq 0 ]
}

_ce_ids() {
  _ce_head=1234567890abcdef1234567890abcdef12345678
  _ce_h64=$(printf '%032d' 0 | sed 's/0/ab/g')
  _ce_g40=$(printf '%.40s' "$_ce_h64")
}
# _ce_cells [scan|block|ci|wr|verb|chk]: every stubbed cell with no group; a group runs only its cells, which a mutant's killing cell must be in:
#   `scan` the T1c scan and workflow-count cells; `block` the renderer, safe-render and gate-line cells; `ci` the team-CI cells (C1-C21); `wr` the writer; `verb` the verb; `chk` --check.
_ce_cells() {
  _ce_ids
  case "${1-}" in
    scan) _ce_cells_scan_a; _ce_cells_scan_b; _ce_cells_wf ;;
    block) _ce_cells_block; _ce_cells_block2; _ce_cells_safe; _ce_cells_e ;;
    ci) _ce_cells_ci ;;
    wr) _ce_cells_wr ;;
    verb) _ce_cells_verb ;;
    chk) _ce_cells_chk ;;
    *) _ce_cells_block; _ce_cells_block2; _ce_cells_safe; _ce_cells_e; _ce_cells_ci; _ce_cells_scan_a; _ce_cells_scan_b; _ce_cells_wf; _ce_cells_wr; _ce_cells_verb; _ce_cells_chk ;;
  esac
  printf 'cells: %s run, %s failed\n' "$_ce_ncell" "$_ce_nfail"
  [ "$_ce_nfail" -eq 0 ]
}
# _ce_mut <NAME> <sed expression> [scan]: apply the expression only on the line tagged with that MUT- name, in a copy; the copy's cells (only the scan ones when
#   the third argument is `scan`) must fail (rc 1). The copy gets P3a's library beside it, which the scan sources from its own directory.
_ce_mut() {
  _mu_dir="$_ce_d/mut-$1"
  mkdir -p "$_mu_dir" || { _ce_t "MUT-$1" 1 "mkdir"; return 0; }
  cp "$(dirname "$CE_SELF")/kit-mode-lib.sh" "$_mu_dir/kit-mode-lib.sh" 2> /dev/null
  cp "$(dirname "$CE_SELF")/sparkwright" "$_mu_dir/sparkwright" 2> /dev/null   # cell D1 and D2 run the router beside the copy
  sed -e "/MUT-$1/$2" "$CE_SELF" > "$_mu_dir/contrib-evidence.sh"
  if cmp -s "$CE_SELF" "$_mu_dir/contrib-evidence.sh"; then _ce_t "MUT-$1" 1 "the mutation did not apply"; return 0; fi
  # shellcheck disable=SC2086 # the optional group word is left unquoted on purpose: absent, it is no argument
  sh "$_mu_dir/contrib-evidence.sh" --selftest-cells ${3-} > /dev/null 2>&1; _mu_rc=$?
  if [ "$_mu_rc" -eq 1 ]; then _ce_t "MUT-$1" 0; else _ce_t "MUT-$1" 1 "survived, copy rc $_mu_rc"; fi
}
_ce_mutants() {
  [ -n "$CE_SELF" ] && [ -f "$CE_SELF" ] || { printf 'selftest: the script path is unknown, cannot run mutants\n' >&2; return 2; }
  # Renderer and safe-render mutants run on the `block` group: E3BARE (E3a), CAP (B7, B7b), BIDI (B2), INDENT (G1, B9), CLASS (B3), RECNAME (B8).
  _ce_mut E3BARE 's/-gt 0/-lt 0/' block
  _ce_mut CAP 's/1-200/1-2000/' block
  _ce_mut BIDI 's/\\250-\\256/\\250-\\251/' block
  _ce_mut INDENT 's/"    "/"  "/' block
  _ce_mut CLASS 's/ordinary|sensitive|control-plane/*/' block
  _ce_mut RECNAME 's/_ce_ishex "\$1" 64 64/true/' block
  # Team-CI mutants run on the `ci` group: UNKNOWN (C5, C19), SKIPPED (C4, C4b, C8), TOPSTATE (C15), NOPAGE (C16), LATEST (C6), NOLEDGER (C13).
  _ce_mut UNKNOWN 's/_cs_cl=unknown/_cs_cl=green/' ci
  _ce_mut SKIPPED 's/_cs_cl=notrun/_cs_cl=green/' ci
  _ce_mut TOPSTATE 's#(\.statuses // \[\])\[\]#((.statuses // [])[], {state: .state, context: "combined"})#' ci
  _ce_mut NOPAGE 's#=10 #=1 #' ci
  _ce_mut LATEST 's#filter=latest&##' ci
  _ce_mut NOLEDGER 's/-eq 0 ]/-eq 99 ]/' ci
  # T1c: MU11 STDOUT (S25), MU12 EMPTYRPT (S26), MU13 WTCFG (X1), MU14 SRCCLONE (X2), MU20 WFSTATUS (W2, W6), MU21 NOTEXT (X3). All run in --selftest.
  _ce_mut STDOUT 's# > /dev/null 2>&1 < /dev/null##' scan
  _ce_mut EMPTYRPT 's/_sv_n=bad/_sv_n=0/' scan
  _ce_mut WTCFG 's#git -C "\$_po_t" cat-file blob "\$_po_r:.gitleaks.toml"#cat "\$_po_t/.gitleaks.toml"#' scan
  _ce_mut SRCCLONE 's#"\$_sn_sd/src.git"#"\$_sn_t"#' scan
  _ce_mut NOTEXT 's/--no-textconv --no-ext-diff //' scan
  _ce_mut WFSTATUS 's#"\$_wf_t" diff --name-only --no-renames -z --no-textconv --no-ext-diff "[^"]*"#"\$_wf_t" ls-files -m -o --exclude-standard#' scan
  # T1d, each run on the writer cells only: MU6 WRMARK (WR3c), MU7 WRCR (WR4), MU8 WRSKIP (WR7), MU9 WRREREAD (WR8, WR9), MU17 WRNULL (WR6).
  _ce_mut WRMARK 's/ be) / b*e) /' wr
  _ce_mut WRCR 's/== "\\r"/== "\\r\\r"/' wr
  _ce_mut WRSKIP 's/&& return 0/\&\& :/' wr
  _ce_mut WRREREAD 's#_ce_wr_read "\$1" "\$2" "\$_wr_d/chk"#cp "\$_wr_d/cur" "\$_wr_d/chk"#' wr
  _ce_mut WRNULL 's#\.body // ""#.body#' wr
  # T1e part 1, each run on the verb cells only: MU18 TMPLWT (T2), MU22 GITCFG (R3), MU23 HEADAFTER (H2).
  _ce_mut TMPLWT 's#git -C "\$_tp_t" show --no-textconv "\$_tp_ref:\$_tp_path"#cat "\$_tp_t/\$_tp_path"#' verb
  _ce_mut GITCFG 's/COUNT=3/COUNT=0/' verb
  _ce_mut HEADAFTER 's#\$(git -C "\$_vb_t" rev-parse HEAD 2> /dev/null)#\$_vb_h#' verb
  # T1e part 2, on the --check cells only: MU16 STALE (K2: the render counter; K3: the PR head absent from the clone). The mutant renders before the stale check.
  _ce_mut STALE 's/if \[ "\$_cb_bh"/_ce_cb_fresh || return 2; &/' chk
  # R-1: TRUNKHEAD falls back to <remote>/main when <remote>/HEAD is missing (TR1 reds); CLASSHI flips the higher-class pick (RT1, RT10 red).
  _ce_mut TRUNKHEAD 's#case "\$_vt_s" in#_vt_s=${_vt_s:-refs/remotes/$_vb_rem/main}; case "$_vt_s" in#' chk
  _ce_mut CLASSHI 's/" -gt "/" -lt "/' chk
}
selftest() {
  _ce_cells; _st_rc=$?
  _ce_mutants; _mu_all=$?
  [ "$_mu_all" -eq 2 ] && return 2
  printf 'selftest: %s checks, %s failed\n' "$_ce_ncell" "$_ce_nfail"
  [ "$_ce_nfail" -eq 0 ] && [ "$_st_rc" -eq 0 ] && return 0
  return 1
}

# ---- entry ----
_ce_usage() {
  printf 'usage: contrib-evidence.sh [evidence] <n|--head> [--body] | [evidence] --check <n> | --selftest | --scan-selftest\n' >&2
}
_ce_workdir() {
  _ce_d=$(mktemp -d "${TMPDIR:-/tmp}/contrib-evidence.XXXXXX") || return 2
  trap '_ce_exit' EXIT
  trap '_ce_sig' INT TERM
}
# _ce_main_verb <args>: the verb's entry. The `command -v` results are collected and PATH is reset BEFORE the work dir's mktemp (and any other external command) runs, so a
#   planted mktemp, readlink, dirname or basename on the caller's PATH never runs (F5). The prelude then skips its own harden.
_ce_main_verb() {
  _ce_gl_init
  contrib_harden
  _ce_hd_pre=1
  _ce_workdir || return 2
  contrib_verb "$@"
}
main() {
  case $0 in /*) CE_SELF=$0 ;; *) CE_SELF=$(pwd -P)/$0 ;; esac
  case "${1-}" in
    --selftest) _ce_workdir || return 2; selftest; return $? ;;
    --selftest-cells) _ce_workdir || return 2; _ce_cells "${2-}" > /dev/null; _mc=$?; [ "$_mc" -eq 0 ] && return 0; return 1 ;;
    --scan-selftest) scan_selftest; return $? ;;
    evidence) shift; _ce_main_verb "$@"; return $? ;;
    --head|--body|--check|[0-9]*) _ce_main_verb "$@"; return $? ;;
    *) _ce_usage; return 2 ;;
  esac
}
case "${0##*/}" in contrib-evidence.sh) main "$@"; exit $? ;; esac
