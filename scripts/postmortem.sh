#!/bin/sh
# postmortem.sh — postmortem stub generator + action-item backlog parser.
#
# Two modes:
#   new        — scaffold a postmortem stub from incident metadata
#   to-backlog — parse the action-items table and emit backlog-row stubs to stdout
#
# Usage:
#   sh scripts/postmortem.sh new --id <ID> --severity <P0|P1|P2|P3> --title <title> \
#       [--commander <name>] [--date <YYYY-MM-DD>] [--out <dir>]
#   sh scripts/postmortem.sh to-backlog <postmortem.md>
#   sh scripts/postmortem.sh --selftest
#
# Notes:
#   new:        reads templates/POSTMORTEM-TEMPLATE.md, substitutes header placeholders,
#               writes to <out>/<ID>.md (default out: postmortems/). No-clobber.
#   to-backlog: parses "## 7. Action items" table; skips header, separator, blank, and
#               placeholder rows ([action] etc.). Emits Ready-row stubs to stdout.
# POSIX sh; dash-clean.
# What it changes: `new` writes a postmortem stub to <out>/<ID>.md (default postmortems/); `to-backlog` is read-only (emits row stubs to stdout).
# Guardrails: No-clobber on the output file; reads templates/POSTMORTEM-TEMPLATE.md; to-backlog only reads the file it is given; `new` refuses an --id holding / or equal to . or .. (usage, 2) and refuses (12, before it creates anything) a resolved <out>/<ID>.md inside a team's clone (contributor mode).
set -eu
PM_SCRIPTS=$(CDPATH='' cd "$(dirname "$0")" && pwd)
PM_SELF="$PM_SCRIPTS/$(basename "$0")"
KM_LIB="$PM_SCRIPTS/kit-mode-lib.sh"
# shellcheck source=/dev/null
. "$KM_LIB"
kit_mode_kit_root "$0"   # before the cd: the kit root is where this copy lives
cd "$(dirname "$0")/.."

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
usage() {
  cat >&2 <<'EOF'
usage:
  sh scripts/postmortem.sh new --id <ID> --severity <P0|P1|P2|P3> --title <title> \
      [--commander <name>] [--date <YYYY-MM-DD>] [--out <dir>]
  sh scripts/postmortem.sh to-backlog <postmortem.md>
  sh scripts/postmortem.sh --selftest
EOF
  exit 2
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Contributor mode (SWAS-1291, design 3): a write into a team's clone is refused, status 12, before anything is created.
km_refuse() {  # <verb> <destination> <answer> <reason> <instead>
  _kr_dst=$(printf '%s' "$2" | tr -d '[:cntrl:]'); _kr_why=
  case "$3" in "contributor unverified "*) _kr_why=", or: could not be read: ${3#contributor unverified }" ;; esac
  printf "%s: contributor mode (%s's default branch does not carry the kit%s) — %s refused: %s. Instead: %s.\n" "$1" "$_kr_dst" "$_kr_why" "$1" "$4" "$5" >&2
  exit 12
}
km_gate() {  # <verb> <path judged> <destination shown> <reason> <instead>: step 0, then the path's own answer; only adopted, local and own go on
  _kg_rc=0; _kg_ans=$(kit_mode_step0) || _kg_rc=$?
  if [ "$_kg_rc" -eq 0 ]; then _kg_ans=$(kit_mode_file "$2") || _kg_rc=$?; fi
  case "$_kg_rc" in 0|4|5) return 0 ;; esac
  kit_mode_valid_answer "$_kg_ans" || _kg_ans="contributor unverified file"
  km_refuse "$1" "$3" "$_kg_ans" "$4" "$5"
}

# ---------------------------------------------------------------------------
# mode: new
# ---------------------------------------------------------------------------
cmd_new() {
  # parse args
  _id=""
  _severity=""
  _title=""
  _commander="[name / role]"
  _date="$(date -u +%Y-%m-%d 2>/dev/null || date +%Y-%m-%d)"
  _out="postmortems"

  while [ $# -gt 0 ]; do
    case "$1" in
      --id|--severity|--title|--commander|--date|--out)
        # Guard: a value-taking flag must be followed by a value
        if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
          printf 'error: %s requires a value\n' "$1" >&2; usage
        fi
        case "$1" in
          --id)        _id="$2"        ;;
          --severity)  _severity="$2"  ;;
          --title)     _title="$2"     ;;
          --commander) _commander="$2" ;;
          --date)      _date="$2"      ;;
          --out)       _out="$2"       ;;
        esac
        shift 2
        ;;
      *) printf 'error: unknown option: %s\n' "$1" >&2; usage ;;
    esac
  done

  # validate required
  if [ -z "$_id" ] || [ -z "$_title" ]; then
    printf 'error: --id and --title are required\n' >&2; usage
  fi
  case "$_severity" in
    P0|P1|P2|P3) ;;
    *) printf 'error: --severity must be one of P0 P1 P2 P3 (got: %s)\n' "$_severity" >&2; usage ;;
  esac

  case "$_id" in */*|.|..) printf 'error: --id must be a file name: no /, and not . or ..\n' >&2; usage ;; esac   # MUT-PMID

  _template="templates/POSTMORTEM-TEMPLATE.md"
  [ -f "$_template" ] || die "template not found: $_template"

  _dest="${_out}/${_id}.md"
  [ -f "$_dest" ] && die "target already exists (no-clobber): $_dest"

  # the judged path is the resolved <out>/<id>.md (never --out alone), judged before the mkdir so a refusal creates nothing
  km_gate postmortem "$_dest" "$_out" "it would write the postmortem into that clone" "write it in your records dir, outside the team's clone"   # MUT-PMJUDGE
  mkdir -p "$_out"

  # FIX 2: values are passed via ENVIRON[] (export then read ENVIRON["key"] in awk BEGIN)
  # rather than via awk -v flags. awk -v interpreted C-style escape sequences before the
  # program ran: a literal backslash in --title was dropped, and \t/\n became tab/newline,
  # which could split the single-line header row. ENVIRON[] values are plain data —
  # no escape interpretation at any stage.
  #
  # Substitution uses replace_all() (index + substr concatenation) instead of gsub().
  # gsub() treats & and \ specially in the replacement string; replace_all() treats the
  # replacement as opaque data and concatenates it directly, so & / \ / / all pass
  # through to the output unchanged without any per-character escaping.
  export pm_title="$_title"
  export pm_id="$_id"
  export pm_severity="$_severity"
  export pm_commander="$_commander"
  export pm_dateval="$_date"

  awk \
    'BEGIN {
       title     = ENVIRON["pm_title"]
       id        = ENVIRON["pm_id"]
       severity  = ENVIRON["pm_severity"]
       commander = ENVIRON["pm_commander"]
       dateval   = ENVIRON["pm_dateval"]
     }
     function replace_all(str, pat, rep,    result, pos, patlen) {
       result = ""
       patlen = length(pat)
       while ((pos = index(str, pat)) > 0) {
         result = result substr(str, 1, pos - 1) rep
         str = substr(str, pos + patlen)
       }
       return result str
     }
     {
       $0 = replace_all($0, "[Incident Title]", title)
       $0 = replace_all($0, "[id]", id)
       $0 = replace_all($0, "[P0 / P1 / P2 / P3]", severity)
       $0 = replace_all($0, "[name / role]", commander)
       $0 = replace_all($0, "[date]", dateval)
       $0 = replace_all($0, "[open / closed]", "open")
       print
     }' \
    "$_template" > "$_dest"

  printf 'created: %s\n' "$_dest"
}

# ---------------------------------------------------------------------------
# mode: to-backlog
# ---------------------------------------------------------------------------
cmd_to_backlog() {
  _pmfile="${1:-}"
  [ -z "$_pmfile" ] && { printf 'error: to-backlog requires a postmortem file path\n' >&2; usage; }
  [ -f "$_pmfile" ] || die "file not found: $_pmfile"

  # Derive incident ID from the basename (strip .md extension)
  _id="$(basename "$_pmfile" .md)"

  # FIX 1: _id and _pmfile are passed into awk via ENVIRON[] (export then read
  # ENVIRON["pm_id"] / ENVIRON["pm_file"] in awk BEGIN). Previously they were
  # interpolated into a sed command that used | as its delimiter:
  #   sed -e "s|INCIDENT_ID|${_id}|g" -e "s|PMFILE|${_pmfile}|g"
  # A | in _pmfile produced "sed: bad flag in substitute command" (hard crash);
  # an & in _pmfile was expanded by sed as "matched text" (silent corruption).
  # ENVIRON[] values are plain data — no escape interpretation, no delimiter clash.
  # The awk emits the row by string concatenation, so no special character in
  # _id or _pmfile can affect program text.
  export pm_id="$_id"
  export pm_file="$_pmfile"

  # Use awk to:
  #   1. Detect "## 7. Action items" → start collecting
  #   2. Stop at the next "## " heading
  #   3. Skip header row (contains "Action" and "Owner"), separator (|---), blank lines,
  #      and placeholder rows (first cell trimmed matches ^\[.*\]$)
  #   4. Emit one backlog Ready row per real action
  _rows="$(awk '
    BEGIN {
      in_section  = 0
      incident_id = ENVIRON["pm_id"]
      pmfile      = ENVIRON["pm_file"]
    }

    # Enter the action-items section
    /^## 7[.] Action items/ { in_section = 1; next }

    # Leave the section when we hit the next ## heading
    in_section && /^## / { in_section = 0; next }

    !in_section { next }

    # Skip blank lines
    /^[[:space:]]*$/ { next }

    # Only process lines starting with |
    !/^\|/ { next }

    {
      # Split on |; field [2] = Action, [3] = Owner, [6] = Type
      # (fields: "" | Action | Owner | Due | Backlog link | Type | "")
      # KNOWN LIMITATION: a literal | inside an action cell will be treated as a
      # column separator and truncate the action text. This is accepted; workaround
      # is to avoid | in action cell text (use "or", "and", or a similar alternative).
      n = split($0, f, "|")

      action = f[2]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", action)
      owner  = f[3]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", owner)
      type   = f[6]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", type)
      if (n < 6) { type = "prevent" }

      # Skip header row
      if (action == "Action" && owner == "Owner") { next }

      # Skip separator row (contains ---)
      if (action ~ /^-/) { next }

      # Skip placeholder row: action cell is a bracketed placeholder [...]
      if (action ~ /^\[.*\]$/) { next }

      # Skip blank action cells
      if (action == "") { next }

      # Emit backlog Ready row — incident_id and pmfile come from ENVIRON[] and
      # are concatenated by awk as plain string data, never interpreted as sed/awk
      # program text. No special character in either value can crash or corrupt.
      print "| " action " | incident " incident_id " follow-up — " type " | " action " completed | S | [set] | tech-debt | " owner " | " pmfile " | [set: how we will know this prevents a recurrence] |"
    }
  ' "$_pmfile")"

  if [ -z "$_rows" ]; then
    printf 'no action items found in %s\n' "$_pmfile"
    return 0
  fi

  # Emit stubs with header comment
  echo "# Backlog stubs (review before pasting into BACKLOG.md or creating in your tracker)"
  echo "| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |"
  echo "|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|"
  printf '%s\n' "$_rows"
}

# ---------------------------------------------------------------------------
# selftest
# ---------------------------------------------------------------------------
pm_fail() { echo "postmortem --selftest: FAIL ($1)" >&2; _fail=1; }
pm_mkkit() {  # <dir> <real|rec>: a kit copy (this script, the lib, the template); rec is a stub lib that records each judged path and answers $KM_ANS
  mkdir -p "$1/scripts" "$1/templates"
  cp "$PM_SELF" "$1/scripts/postmortem.sh"
  cp templates/POSTMORTEM-TEMPLATE.md "$1/templates/POSTMORTEM-TEMPLATE.md"
  if [ "$2" = real ]; then cp "$KM_LIB" "$1/scripts/kit-mode-lib.sh"; return 0; fi
  kit_mode_stub_lib "$KM_LIB" "$1/scripts/kit-mode-lib.sh" adopted
  cat >> "$1/scripts/kit-mode-lib.sh" <<'RECEOF'

kit_mode_step0() { return 0; }
kit_mode_file() { printf '%s %s\n' "$(pwd -P)" "$1" >> "$KM_REC"; printf '%s\n' "$KM_ANS"; kit_mode_status "$KM_ANS"; }
RECEOF
}
pm_run() {  # <kit> <answer> <args...>: new --id INC-1, run from <cell>/cwd, output in <cell>/out
  _pk=$1; _pa=$2; shift 2
  (cd "$_cw/cwd" && KM_REC="$_cw/rec" KM_ANS="$_pa" sh "$_pk/scripts/postmortem.sh" new --id INC-1 --severity P1 --title t "$@") > "$_cw/out" 2>&1
}
pm_cell() {  # <kit dir (rec lib unless the cell says real)> <PM01..PM05>: one cell; each asserts the status and that the state is unchanged after a refusal
  _cw="$_tmpdir/cell-$2"; rm -rf "$_cw"; mkdir -p "$_cw/cwd" "$_cw/team"; _rc=0
  case "$2" in
    PM01)  # --out in a contributor tree that does not exist yet: refused 12, the resolved <out>/<id>.md judged, nothing created
      pm_run "$1" "contributor definite" --out "$_cw/team/newdir" || _rc=$?
      [ "$_rc" = 12 ] || pm_fail "PM01 contributor: expected 12, got $_rc"
      [ ! -e "$_cw/team/newdir" ] && [ -z "$(ls -A "$_cw/team")" ] || pm_fail "PM01 the refusal created something"
      _pr=$(cat "$_cw/rec" 2>/dev/null) || _pr=
      [ "${_pr#* }" = "$_cw/team/newdir/INC-1.md" ] || pm_fail "PM01 the judged path is not the resolved <out>/<id>.md (got: ${_pr#* })"
      grep -qF "Instead: write it in your records dir, outside the team's clone." "$_cw/out" || pm_fail "PM01 the Instead text is missing"
      if grep -q '!' "$_cw/out" || grep -qiE 'dev clone|parent Q|P[0-9]+[ab]?[ .,)]' "$_cw/out"; then pm_fail "PM01 the message holds a kit-only escape, a bang or a P-number"; fi
      _rc=0; pm_run "$1" "contributor unverified file" --out "$_cw/team/newdir" || _rc=$?
      [ "$_rc" = 12 ] || pm_fail "PM01 unverified: expected 12, got $_rc"
      grep -qF "could not be read: file" "$_cw/out" || pm_fail "PM01 the unverified step is not named"
      [ ! -e "$_cw/team/newdir" ] || pm_fail "PM01 the unverified refusal created the dir" ;;
    PM02)  # a relative --out is judged after the cd, against the kit root, not the caller's directory
      pm_run "$1" "contributor definite" --out rel/sub || _rc=$?
      [ "$_rc" = 12 ] || pm_fail "PM02 expected 12, got $_rc"
      _pr=$(cat "$_cw/rec" 2>/dev/null) || _pr=
      [ "${_pr%% *}" = "$(cd "$1" && pwd -P)" ] || pm_fail "PM02 the path was judged outside the kit root (cwd: ${_pr%% *})"
      [ "${_pr#* }" = "rel/sub/INC-1.md" ] || pm_fail "PM02 the judged path is not <out>/<id>.md (got: ${_pr#* })"
      [ ! -e "$1/rel" ] && [ ! -e "$_cw/cwd/rel" ] || pm_fail "PM02 the refusal created a dir" ;;
    PM03)  # an --id that could leave --out is a usage refusal (2): never judged, nothing written
      for _pi in "../../team/newdir/INC-1" . .. a/b; do
        _rc=0; rm -f "$_cw/rec"; pm_run "$1" "contributor definite" --out "$_cw/team/newdir" --id "$_pi" || _rc=$?
        [ "$_rc" = 2 ] || pm_fail "PM03 --id $_pi: expected usage 2, got $_rc"
        [ ! -e "$_cw/rec" ] || pm_fail "PM03 --id $_pi was judged instead of refused as usage"
        [ ! -e "$_cw/team/newdir" ] && [ ! -e "$1/team" ] || pm_fail "PM03 --id $_pi created something"
      done ;;
    PM04)  # an export-shaped copy (no .git, the principles marker): own, so it writes
      printf '# Engineering Principles & Definition of Done\n' > "$1/CLAUDE.md"
      (cd "$_cw/cwd" && sh "$1/scripts/postmortem.sh" new --id INC-1 --severity P1 --title t) > "$_cw/out" 2>&1 || _rc=$?
      [ "$_rc" = 0 ] || pm_fail "PM04 own: expected 0, got $_rc"
      [ -f "$1/postmortems/INC-1.md" ] || pm_fail "PM04 the stub was not written under the kit root" ;;
    PM05)  # a local repo (a git dir with no remote at all) still writes
      git init -q "$_cw/loc" > /dev/null 2>&1 || { pm_fail "PM05 no git for the fixture"; return 0; }
      (cd "$_cw/cwd" && sh "$1/scripts/postmortem.sh" new --id INC-1 --severity P1 --title t --out "$_cw/loc/pm") > "$_cw/out" 2>&1 || _rc=$?
      [ "$_rc" = 0 ] || pm_fail "PM05 local: expected 0, got $_rc"
      [ -f "$_cw/loc/pm/INC-1.md" ] || pm_fail "PM05 the stub was not written in a local repo" ;;
  esac
}
pm_mut() {  # <tag> <sed expr> <cell>: a one-line mutant of a copy of this script, which the named cell must red
  _pmm="$_tmpdir/mut-$1"; rm -rf "$_pmm"; pm_mkkit "$_pmm" rec
  sed "$2" "$PM_SELF" > "$_pmm/scripts/postmortem.sh"
  if cmp -s "$PM_SELF" "$_pmm/scripts/postmortem.sh"; then pm_fail "mutant $1 changed nothing"; return 0; fi
  _sv=$_fail; _fail=0; pm_cell "$_pmm" "$3" 2> /dev/null; _red=$_fail; _fail=$_sv
  [ "$_red" -ne 0 ] || pm_fail "mutant $1 survived $3"
}

selftest() {
  _fail=0
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_EXEC_PATH GIT_SSH
  _tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX")"
  trap 'rm -rf "$_tmpdir"' EXIT

  # --- fixture: postmortem with 2 real rows + 1 placeholder + 1 empty-action ---
  _pm_fixture="${_tmpdir}/INC-001.md"
  cat > "$_pm_fixture" <<'PMEOF'
# Test Incident — Postmortem

**Incident ID:** INC-001 · **Severity:** P1 · **Date:** 2026-01-01 · **Incident commander:** alice · **Status:** open

## 7. Action items

| Action | Owner | Due | Backlog link | Type |
|--------|-------|-----|--------------|------|
| [action] | [owner] | [date] | [#id] | [prevent / detect-faster / mitigate-faster] |
| Add rate-limit to login endpoint | alice | 2026-01-15 | #42 | prevent |
| Set up alert for error-rate spike | bob | 2026-01-20 | #43 | detect-faster |

## 8. Blameless statement

This postmortem examines systems and processes, not people.
PMEOF

  # --- fixture: postmortem with no real action rows ---
  _pm_empty="${_tmpdir}/INC-002.md"
  cat > "$_pm_empty" <<'PMEOF2'
# Empty — Postmortem

## 7. Action items

| Action | Owner | Due | Backlog link | Type |
|--------|-------|-----|--------------|------|
| [action] | [owner] | [date] | [#id] | [prevent / detect-faster / mitigate-faster] |
PMEOF2

  # ---- T1: to-backlog with 2 real rows ----------------------------------------
  _out="$(sh "$0" to-backlog "$_pm_fixture" 2>&1)"

  printf '%s\n' "$_out" | grep -q "Add rate-limit to login endpoint" || {
    echo "postmortem --selftest: FAIL (T1: real action row 1 missing)" >&2; _fail=1
  }
  printf '%s\n' "$_out" | grep -q "Set up alert for error-rate spike" || {
    echo "postmortem --selftest: FAIL (T1: real action row 2 missing)" >&2; _fail=1
  }
  printf '%s\n' "$_out" | grep -q "INC-001" || {
    echo "postmortem --selftest: FAIL (T1: incident ID not in output)" >&2; _fail=1
  }
  printf '%s\n' "$_out" | grep -q '\[action\]' && {
    echo "postmortem --selftest: FAIL (T1: placeholder row was emitted)" >&2; _fail=1
  }
  # Exactly 2 data rows (lines starting with | that contain "completed")
  _row_count="$(printf '%s\n' "$_out" | grep -c '| tech-debt |' || true)"
  [ "$_row_count" = "2" ] || {
    echo "postmortem --selftest: FAIL (T1: expected 2 backlog rows, got $_row_count)" >&2; _fail=1
  }

  # ---- T2: new mode — stub is created with correct tokens ---------------------
  _outdir="${_tmpdir}/postmortems"
  sh "$0" new --id INC-001 --severity P1 --title "Test Incident" \
      --commander alice --date 2026-01-01 --out "$_outdir" >/dev/null 2>&1 || {
    echo "postmortem --selftest: FAIL (T2: new command exited non-zero)" >&2; _fail=1
  }
  _stub="${_outdir}/INC-001.md"
  [ -f "$_stub" ] || {
    echo "postmortem --selftest: FAIL (T2: stub file not created)" >&2; _fail=1
  }
  grep -q "INC-001" "$_stub" || {
    echo "postmortem --selftest: FAIL (T2: ID not in stub)" >&2; _fail=1
  }
  grep -q "Test Incident" "$_stub" || {
    echo "postmortem --selftest: FAIL (T2: title not in stub)" >&2; _fail=1
  }

  # ---- T3: no-clobber — second new to same target must fail -------------------
  _clobber_rc=0
  sh "$0" new --id INC-001 --severity P1 --title "Test Incident" \
      --out "$_outdir" >/dev/null 2>&1 || _clobber_rc=$?
  [ "$_clobber_rc" != "0" ] || {
    echo "postmortem --selftest: FAIL (T3: no-clobber did not reject duplicate)" >&2; _fail=1
  }

  # ---- T4: empty action table → "no action items found" notice ----------------
  _empty_out="$(sh "$0" to-backlog "$_pm_empty" 2>&1)"
  printf '%s\n' "$_empty_out" | grep -q "no action items found" || {
    echo "postmortem --selftest: FAIL (T4: expected 'no action items found' notice)" >&2; _fail=1
  }

  # ---- T5: missing file → exit 1 (error, not usage exit 2) -------------------
  _missing_rc=0
  sh "$0" to-backlog /nonexistent/path.md >/dev/null 2>&1 || _missing_rc=$?
  [ "$_missing_rc" != "0" ] || {
    echo "postmortem --selftest: FAIL (T5: missing file did not exit non-zero)" >&2; _fail=1
  }

  # ---- T6: & in title is preserved literally in the stub (existing pin) -------
  _outdir_amp="${_tmpdir}/postmortems-amp"
  sh "$0" new --id INC-AMP --severity P1 --title "A & B" \
      --commander "alice / SRE" --date 2026-01-01 --out "$_outdir_amp" >/dev/null 2>&1 || {
    echo "postmortem --selftest: FAIL (T6: new with & in title exited non-zero)" >&2; _fail=1
  }
  _stub_amp="${_outdir_amp}/INC-AMP.md"
  grep -q 'A & B' "$_stub_amp" 2>/dev/null || {
    echo "postmortem --selftest: FAIL (T6: literal 'A & B' not found in stub)" >&2; _fail=1
  }
  grep -q '\[Incident Title\]' "$_stub_amp" 2>/dev/null && {
    echo "postmortem --selftest: FAIL (T6: placeholder [Incident Title] still present in stub)" >&2; _fail=1
  }
  # / in commander should also survive intact
  grep -q 'alice / SRE' "$_stub_amp" 2>/dev/null || {
    echo "postmortem --selftest: FAIL (T6: 'alice / SRE' not found in stub)" >&2; _fail=1
  }

  # ---- T7 (NEW — Fix 1 pin): to-backlog with | and & in the FILE PATH --------
  # Verify that a postmortem file whose path contains | and & does not crash sed
  # and that the Links column in the emitted row contains the path intact.
  _special_dir="${_tmpdir}/inc|dir&test"
  mkdir -p "$_special_dir"
  _pm_special="${_special_dir}/INC-SPECIAL.md"
  cat > "$_pm_special" <<'PMEOF3'
# Special — Postmortem

## 7. Action items

| Action | Owner | Due | Backlog link | Type |
|--------|-------|-----|--------------|------|
| Fix the pipe issue | carol | 2026-02-01 | #99 | prevent |
PMEOF3

  _special_rc=0
  _special_out="$(sh "$0" to-backlog "$_pm_special" 2>&1)" || _special_rc=$?
  [ "$_special_rc" = "0" ] || {
    echo "postmortem --selftest: FAIL (T7: to-backlog crashed on | and & in path, rc=$_special_rc)" >&2
    _fail=1
  }
  # The Links column must contain the path intact (including | and &)
  printf '%s\n' "$_special_out" | grep -qF "$_pm_special" || {
    echo "postmortem --selftest: FAIL (T7: Links column does not contain intact path with | and &)" >&2
    _fail=1
  }

  # ---- T8 (NEW — Fix 2 pin): new with backslash + & in --title ---------------
  # A literal backslash and & in the title must survive in the stub on a single
  # header line (no missing backslash, no line split from \n interpretation).
  _outdir_bs="${_tmpdir}/postmortems-bs"
  sh "$0" new --id INC-BS --severity P2 --title 'A & B \ C' \
      --date 2026-01-01 --out "$_outdir_bs" >/dev/null 2>&1 || {
    echo "postmortem --selftest: FAIL (T8: new with backslash in title exited non-zero)" >&2; _fail=1
  }
  _stub_bs="${_outdir_bs}/INC-BS.md"
  # The header line in the template is: # [Incident Title] — Postmortem
  # After substitution it should be:   # A & B \ C — Postmortem  (all on one line)
  grep -qF 'A & B \ C' "$_stub_bs" 2>/dev/null || {
    echo "postmortem --selftest: FAIL (T8: 'A & B \\ C' not found literally in stub)" >&2; _fail=1
  }
  # Must be on a SINGLE line (the header), not split by a newline from \n interpretation
  _header_line="$(grep -F 'A & B \ C' "$_stub_bs" 2>/dev/null | head -1)"
  # The header line should end with "— Postmortem" (confirming it was not split)
  printf '%s\n' "$_header_line" | grep -q 'Postmortem' || {
    echo "postmortem --selftest: FAIL (T8: header line was split or truncated — backslash-n became newline)" >&2; _fail=1
  }

  # ---- PM01-PM05 (SWAS-1291 S12b): contributor mode, by copy: a recording stub lib answers contributor; the real lib answers own and local ----
  pm_mkkit "$_tmpdir/kit-rec" rec
  pm_mkkit "$_tmpdir/kit-real" real
  for _pc in PM01 PM02 PM03; do pm_cell "$_tmpdir/kit-rec" "$_pc"; done
  pm_cell "$_tmpdir/kit-real" PM04
  pm_cell "$_tmpdir/kit-real" PM05
  pm_mut "out-alone-judged" '/# MUT-PMJUDGE$/s/"\$_dest"/"$_out"/' PM01
  pm_mut "slash-admitted-in-id" '/# MUT-PMID$/s,\*/\*|,,' PM03
  pm_mut "write-not-judged" '/# MUT-PMJUDGE$/s/.*/  :/' PM01

  [ "$_fail" -eq 0 ] && { echo "postmortem --selftest: OK"; exit 0; } || exit 1
}

# ---------------------------------------------------------------------------
# dispatch
# ---------------------------------------------------------------------------
case "${1:-}" in
  --selftest)  selftest ;;
  new)         shift; cmd_new "$@" ;;
  to-backlog)  shift; cmd_to_backlog "${1:-}" ;;
  *)           usage ;;
esac
