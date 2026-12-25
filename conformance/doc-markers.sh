#!/bin/sh
# doc-markers.sh — the TABLE-DRIVEN doc-marker checker (CONFORMANCE-DOC-FAMILIES-MERGE, D-240828-4).
#
# WHAT IT REPLACES. Four single-purpose checks (artifact-lineage-ready, gate-eval-secrets-ready,
# feedback-link-lifecycle-documented, validation-terminal-state-documented) each grepped a tracked
# document for marker phrases and, in --selftest, stripped each marker from a fixture copy and
# required RED with that marker's label. One shape, four copies. The shape lives here; the SUBJECT
# lives in conformance/doc-markers.tsv, so a new marker is a table row and the mutation discipline is
# generated rather than re-typed.
#
# HONEST CEILING (unchanged by the fold): a green run proves the document is PRESENT and still
# carries its marker phrases — not that the marked fields are FILLED, that the surrounding prose is
# true, or that anyone obeys the doctrine documented. Per-case ceilings are in the table.
#
# Usage:
#   sh conformance/doc-markers.sh <case>              real run: assert every row of <case>
#   sh conformance/doc-markers.sh --selftest [case]   liveness + one labelled mutant per row
#   sh conformance/doc-markers.sh <case> --selftest   the same (either argument order)
# Exit: 0 = markers present, or N/A (a `kit`-scope case off the kit tree) · 1 = a marker missing, a
#       mutant survived, or the table is malformed · 2 = usage. POSIX sh; dash-clean.
set -eu

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
cd "$HERE/.." 2>/dev/null || true
TSV="$HERE/doc-markers.tsv"
TAB=$(printf '\t')

# EXPECTED ROW COUNT PER CASE. A row silently lost (malformed, mis-cased case name, a stray edit)
# used to change only how many mutants the sweep reported — a number nobody reads. Pinned here, it
# changes the VERDICT instead. A case absent from this list is itself a FAIL, so a new case cannot
# land without its count.
DM_EXPECT='artifact-lineage:6 gate-eval-secrets:5 feedback-link-lifecycle:3 validation-terminal-state:8 dod-precedence:1 collected-not-gated:1 adopter-claims-honest:3 doctor-advice:24 ci-local-map:1'

# dm_lint: the table is well-formed, or the check FAILS LOUDLY. A parser that skips what it cannot
# understand turns a malformed row into an unchecked marker and reports nothing — the one place this
# fold could have traded a real property for tidiness. Exactly 5 fields per row; every `file` cell
# repo-relative with no `..` (a table cell must not reach outside the tree); every `label` unique
# WITHIN its case, since the label is the kill identity the selftest asserts on and a duplicate makes
# two mutants indistinguishable. A row may carry an optional SIXTH field, exactly `absent` (a retired
# phrase that must NOT appear: a fixed string, not a regex); any other sixth value is malformed. No
# field may be empty (an empty pattern would match every line, a vacuous pass; an empty label or scope
# would let `read` shift the kind into the scope), and no pattern may start with `-` (it would be read
# by grep as an option).
dm_lint() {
  awk -F'\t' -v t="$TSV" -v x="$DM_EXPECT" '
    /^#/ || /^[[:space:]]*$/ { next }
    NF!=5 && !(NF==6 && $6=="absent") { printf "FAIL: doc-markers — malformed row %s:%d (%d fields, expected 5)\n", t, NR, NF; e=1; next }
    { for (k=1; k<=NF; k++) if ($k=="") {
        if (k==3) printf "FAIL: doc-markers — empty pattern %s:%d\n", t, NR
        else printf "FAIL: doc-markers — empty field %d %s:%d\n", k, t, NR
        e=1 } }
    $3 ~ /^-/ { printf "FAIL: doc-markers — pattern starts with - %s:%d\n", t, NR; e=1 }
    $2 ~ /\.\./ || $2 ~ /^\// { printf "FAIL: doc-markers — unsafe file cell %s:%d (%s)\n", t, NR, $2; e=1 }
    seen[$1 "\t" $4]++ { printf "FAIL: doc-markers — duplicate label %s:%d (case %s, label %s)\n", t, NR, $1, $4; e=1 }
    { n[$1]++ }
    END { for (c in n) { if (index(x, c ":" n[c] " ") == 0 && x !~ c ":" n[c] "$")
            { printf "FAIL: doc-markers — case %s has %d row(s); DM_EXPECT does not declare that count\n", c, n[c]; e=1 } }
          exit e }' "$TSV"
}

# dm_rows <case>: emit this case's rows as `file<TAB>regex<TAB>label<TAB>scope`, then `<TAB>absent` when
# the row carries its sixth field (the kind stays the LAST column, so scope stays `cut -f4`).
dm_rows() { awk -F'\t' -v c="$1" 'BEGIN{OFS="\t"} /^#/{next} NF!=5 && NF!=6{next} $1==c { if (NF==6) print $2,$3,$4,$5,$6; else print $2,$3,$4,$5 }' "$TSV"; }

# dm_cases: emit each case name once, in table order.
dm_cases() { awk -F'\t' '/^#/{next} NF!=5 && NF!=6{next} !seen[$1]++ {print $1}' "$TSV"; }

want() {  # want <file> <regex> <label>
  if grep -Eq "$2" "$1" 2>/dev/null; then echo "PASS: $3"; return 0; fi
  echo "FAIL: $3 (missing in $1)"; return 1
}

want_absent() {  # want_absent <file> <string> <label> — the retired phrase must NOT be in <file>; fail-closed on every status
  if [ ! -f "$1" ]; then echo "FAIL: $3 (missing in $1)"; return 1; fi
  _ar=0; grep -Fq -e "$2" "$1" 2>/dev/null || _ar=$?
  case $_ar in
    0) echo "FAIL: $3 (present in $1)"; return 1 ;;
    1) echo "PASS: $3"; return 0 ;;
    *) echo "FAIL: $3 (unreadable $1)"; return 1 ;;
  esac
}

run() {  # run <case> <root> — assert every row of <case> against the tree at <root>
  _c=$1; _r=${2:-.}
  dm_lint >&2 || return 1
  _rows=$(dm_rows "$_c")
  if [ -z "$_rows" ]; then
    echo "FAIL: doc-markers — no table rows for case '$_c' (conformance/doc-markers.tsv)"; return 1
  fi

  # KIT-SCOPE N/A LATCH — keyed on the KIT MARKER ALONE, deliberately. A `kit`-scope case marks a
  # document the kit owns and export-prunes, so on an adopter tree (no docs/ROADMAP-KIT.md) there is
  # nothing to check and the case declines and says so. ON A KIT TREE IT BINDS: an ABSENT document
  # is a FAIL, which is what the retired checks did and what an "and the doc is missing too" clause
  # would have silently given away — a deleted template would have rendered N/A instead of RED.
  if printf '%s\n' "$_rows" | cut -f4 | grep -qx kit && [ ! -f "$_r/docs/ROADMAP-KIT.md" ]; then
    echo "$_c: N/A -- kit-self check (the marked document is the kit's own; not applicable outside the kit repo)"
    return 0
  fi

  _f=0; _n=0; _a=0
  while IFS="$TAB" read -r _file _rx _lab _scope _kind; do
    [ -n "$_file" ] || continue
    if [ "$_kind" = absent ]; then
      _a=$((_a+1))
      want_absent "$_r/$_file" "$_rx" "$_lab" || _f=1
    else
      _n=$((_n+1))
      want "$_r/$_file" "$_rx" "$_lab" || _f=1
    fi
  done <<DM_RUN_EOF
$_rows
DM_RUN_EOF
  if [ "$_f" = 0 ]; then
    if [ "$_a" -gt 0 ]; then
      echo "$_c: OK -- $_n load-bearing marker(s) present, $_a retired phrase(s) absent. NOTE: markers being PRESENT is not the marked fields being FILLED, nor the documented doctrine being obeyed."
    else
      echo "$_c: OK -- $_n load-bearing marker(s) present. NOTE: markers being PRESENT is not the marked fields being FILLED, nor the documented doctrine being obeyed."
    fi
    return 0
  fi
  echo "FAIL: $_c -- a load-bearing marker is missing (see above)."
  return 1
}

# ── --selftest — the NON-VACUITY heart, GENERATED from the table. Per case: the row count matches
#    DM_EXPECT (a lost row changes the verdict); a liveness anchor on an unmutated fixture; one
#    mutant per row, stripping that row's regex and requiring RED WITH THAT ROW'S LABEL (Slice-3
#    scar: assert the message, not the exit code); and for a `kit`-scope case, both halves of the
#    N/A latch — off-kit declines, on-kit binds.
#
#    ORACLE-REGION DISCIPLINE (non-vacuity.sh / MARK): the meta-sweep mutates only lines BEFORE the
#    `selftest()` marker (the check-logic region: dm_lint/dm_rows/want/run) and emits everything
#    at/after it VERBATIM. The kill assertions therefore MUST live at/after this marker — so `_stage`
#    and `_mutate` are defined BELOW selftest() (POSIX resolves their calls at dispatch time).
#    Placing them above let the sweep neuter their own `return 1`, making the selftest vacuous. ──
selftest() {
  st=0
  if ! dm_lint >&2; then echo "SELFTEST FAIL: doc-markers — the table is malformed (see above)"; return 1; fi
  SELFBASE=$(mktemp -d) || { echo "SELFTEST FAIL: mktemp -d failed"; return 1; }
  # shellcheck disable=SC2064 # expand SELFBASE now — fixed for the life of the process (no disk leak)
  trap "rm -rf '$SELFBASE'" EXIT INT TERM

  _cases=${1:-}
  [ -n "$_cases" ] || _cases=$(dm_cases)
  _total=0
  for _case in $_cases; do
    _rows=$(dm_rows "$_case")
    if [ -z "$_rows" ]; then
      echo "SELFTEST FAIL: unknown case '$_case' (no rows in $TSV)"; st=1; continue
    fi

    # (0) row-count lock — the table still carries every row this case is supposed to have.
    _have=$(printf '%s\n' "$_rows" | grep -c '')
    _want=$(printf '%s' " $DM_EXPECT " | tr ' ' '\n' | awk -F: -v c="$_case" '$1==c {print $2}')
    if [ "$_have" = "$_want" ]; then
      echo "SELFTEST PASS: $_case row count $_have == DM_EXPECT"
    else
      echo "SELFTEST FAIL: $_case has $_have row(s), DM_EXPECT declares '${_want:-none}'"; st=1
    fi

    if _stage "$_case" "$SELFBASE/$_case/live"; then
      if _out=$(run "$_case" "$SELFBASE/$_case/live" 2>&1); then
        echo "SELFTEST PASS: $_case liveness — unmutated fixture GREEN"
      else
        echo "SELFTEST FAIL: $_case liveness — unmutated fixture RED: $_out"; st=1
      fi
    else
      echo "SELFTEST FAIL: $_case liveness — could not stage fixture"; st=1
    fi

    _i=0
    while IFS="$TAB" read -r _file _rx _lab _scope _kind; do
      [ -n "$_file" ] || continue
      _i=$((_i+1)); _total=$((_total+1))
      _mutate "$_case" "$_i" "$_file" "$_rx" "$_lab" "$_kind" || st=1
    done <<DM_SELF_EOF
$_rows
DM_SELF_EOF

    # (2) the N/A latch, BOTH halves — the arm the staged fixtures cannot reach, because they always
    #     carry the kit marker. Off-kit must DECLINE; on-kit-with-the-doc-gone must BIND.
    if printf '%s\n' "$_rows" | cut -f4 | grep -qx kit; then
      _lat="$SELFBASE/$_case/latch"; mkdir -p "$_lat/adopter" "$_lat/kit/docs"
      : > "$_lat/kit/docs/ROADMAP-KIT.md"
      if _out=$(run "$_case" "$_lat/adopter" 2>&1) && printf '%s\n' "$_out" | grep -q "^$_case: N/A -- kit-self"; then
        echo "SELFTEST PASS: $_case latch — no kit marker, doc absent -> N/A"
      else
        echo "SELFTEST FAIL: $_case latch — off-kit tree did not render the N/A line: $_out"; st=1
      fi
      if _out=$(run "$_case" "$_lat/kit" 2>&1); then
        echo "SELFTEST FAIL: $_case latch — kit marker present + doc ABSENT still PASSED (the latch fails open): $_out"; st=1
      else
        echo "SELFTEST PASS: $_case latch — kit marker present, doc absent -> RED (binds on the kit tree)"
      fi
      _total=$((_total+2))
    fi
  done

  if printf '%s\n' "$_cases" | grep -qx -e dod-precedence; then
    _dod_arm || st=1
    _total=$((_total+3))
  fi

  if printf '%s\n' "$_cases" | grep -qx -e doctor-advice; then
    _adv_arm || st=1
  fi

  if [ "$st" = 0 ]; then
    echo "SELFTEST OK: doc-markers — $_total table-row mutant(s)/latch arm(s) killed, row counts pinned, liveness green on every case"
    return 0
  fi
  echo "SELFTEST FAIL: doc-markers — a mutant survived, a row count moved, or a liveness anchor broke"
  return 1
}

_stage() {  # <case> <destdir> — copy every distinct file of <case> into <destdir> at its rel path
  _sc=$1; _sd=$2
  mkdir -p "$_sd/docs" || return 1
  # The fixture carries the KIT MARKER, so a `kit`-scope case BINDS inside it rather than latching to
  # N/A — without this every mutant below would pass vacuously through the latch.
  : > "$_sd/docs/ROADMAP-KIT.md" || return 1
  dm_rows "$_sc" | cut -f1 | sort -u | while IFS= read -r _sf; do
    [ -n "$_sf" ] || continue
    mkdir -p "$_sd/$(dirname "$_sf")" || exit 1
    cp "$_sf" "$_sd/$_sf" || exit 1
  done
}

_mutate() {  # <case> <n> <file-rel> <regex> <expected-FAIL-label> [kind]
  _mc=$1; _mn=$2; _mf=$3; _mrx=$4; _mlab=$5; _mkind=${6:-}
  _fx="$SELFBASE/$_mc/mut$_mn"
  _stage "$_mc" "$_fx" || { echo "SELFTEST FAIL: $_mc mutant $_mn — could not stage fixture"; return 1; }
  if [ "$_mkind" = absent ]; then
    # An `absent` row dies the other way round: APPEND the retired string as a new line (printf, never
    # echo, which reads backslashes in dash) and require RED with `FAIL: <label> (present in `.
    printf '%s\n' "$_mrx" >> "$_fx/$_mf"
    if ! grep -Fq -e "$_mrx" "$_fx/$_mf"; then
      echo "SELFTEST FAIL: $_mc mutant $_mn setup — retired phrase '$_mrx' not found after append"; return 1
    fi
    if _out=$(run "$_mc" "$_fx" 2>&1); then
      echo "SELFTEST FAIL: $_mc mutant $_mn — check still PASSED after appending '$_mrx' (VACUOUS): $_out"; return 1
    fi
    if printf '%s\n' "$_out" | grep -qF "FAIL: $_mlab (present in "; then
      echo "SELFTEST PASS: $_mc mutant $_mn — appending '$_mrx' -> RED via '$_mlab'"; return 0
    fi
    echo "SELFTEST FAIL: $_mc mutant $_mn — went RED but WITHOUT the '$_mlab (present in ' FAIL label: $_out"; return 1
  fi
  grep -Ev "$_mrx" "$_fx/$_mf" > "$_fx/$_mf.tmp" && mv "$_fx/$_mf.tmp" "$_fx/$_mf"
  if grep -Eq "$_mrx" "$_fx/$_mf"; then
    echo "SELFTEST FAIL: $_mc mutant $_mn setup — marker '$_mrx' still present after strip"; return 1
  fi
  if _out=$(run "$_mc" "$_fx" 2>&1); then
    echo "SELFTEST FAIL: $_mc mutant $_mn — check still PASSED after stripping '$_mrx' (VACUOUS): $_out"; return 1
  fi
  if printf '%s\n' "$_out" | grep -qF "FAIL: $_mlab"; then
    echo "SELFTEST PASS: $_mc mutant $_mn — stripping '$_mrx' -> RED via '$_mlab'"; return 0
  fi
  echo "SELFTEST FAIL: $_mc mutant $_mn — went RED but WITHOUT the '$_mlab' FAIL label: $_out"; return 1
}

# _dod_arm — dod-precedence on an INCEPTED tree (SWAS-213). incept renames the principles doc and
# rewrites the very sentence the row pins, so the marker must hold on both trees. D1's line is
# GENERATED: incept.sh's own sed expression applied to the real DEVELOPMENT-STANDARDS.md, so a change
# to incept's rewrite cannot drift from the marker. D2 = the kit-tree line as it ships. D3 = the
# incepted line bold-stripped, which must go RED with the row's label.
_dod_arm() {
  _dlab=$(dm_rows dod-precedence | cut -f3)
  _dex=$(grep -F -e 'The authoritative checklist is in' scripts/incept.sh | head -1 | sed "s/^[[:space:]]*-e '//; s/'[[:space:]]*\\\\$//")
  [ -n "$_dex" ] || { echo "SELFTEST FAIL: dod-precedence arm — incept.sh no longer carries the §12 rewrite expression"; return 1; }
  _dkit=$(grep -F -e 'The authoritative checklist is in' DEVELOPMENT-STANDARDS.md | head -1)
  _dinc=$(printf '%s\n' "$_dkit" | sed "$_dex")
  if ! printf '%s\n' "$_dinc" | grep -Fq -e ENGINEERING-PRINCIPLES; then
    echo "SELFTEST FAIL: dod-precedence arm — incept's rewrite no longer yields ENGINEERING-PRINCIPLES (D1 would collapse into D2)"
    return 1
  fi
  _drc=0
  for _dn in D1 D2 D3; do
    _dd="$SELFBASE/dod-arm/$_dn"; mkdir -p "$_dd/docs" || return 1
    : > "$_dd/docs/ROADMAP-KIT.md"
    case $_dn in
      D1) printf '%s\n' "$_dinc" > "$_dd/DEVELOPMENT-STANDARDS.md" ;;
      D2) printf '%s\n' "$_dkit" > "$_dd/DEVELOPMENT-STANDARDS.md" ;;
      D3) printf '%s\n' "$_dinc" | sed 's/\*\*//g; s/`//g' > "$_dd/DEVELOPMENT-STANDARDS.md" ;;
    esac
    _dout=$(run dod-precedence "$_dd" 2>&1) && _dok=1 || _dok=0
    if [ "$_dn" = D3 ]; then
      if [ "$_dok" = 0 ] && printf '%s\n' "$_dout" | grep -qF "FAIL: $_dlab"; then
        echo "SELFTEST PASS: dod-precedence $_dn — incepted line bold-stripped -> RED via '$_dlab'"
      else
        echo "SELFTEST FAIL: dod-precedence $_dn — bold-stripped incepted line did not go RED with the row label: $_dout"; _drc=1
      fi
    elif [ "$_dok" = 1 ] && printf '%s\n' "$_dout" | grep -q 'dod-precedence: OK'; then
      echo "SELFTEST PASS: dod-precedence $_dn — GREEN on the $( [ "$_dn" = D1 ] && echo incepted || echo kit ) line"
    else
      echo "SELFTEST FAIL: dod-precedence $_dn — expected GREEN: $_dout"; _drc=1
    fi
  done
  return $_drc
}

# _adv_arm — the four hand legs for the `absent` row kind (doctor-advice), for what the generated
# mutants cannot reach. Each asserts its MESSAGE, not the exit code alone. Each leg that kills adds 1 to
# _total; a skipped leg adds 0.
_adv_arm() {
  _arc=0
  _adir="$SELFBASE/adv"; mkdir -p "$_adir" || return 1
  _arow=$(dm_rows doctor-advice | awk -F'\t' '$5=="absent" {print; exit}')
  IFS="$TAB" read -r _af _arx _alab _asc _akind <<ADV_ROW_EOF
$_arow
ADV_ROW_EOF
  if [ -z "$_af" ] || [ "$_akind" != absent ]; then
    echo "SELFTEST FAIL: absent legs — doctor-advice carries no absent row to aim at"; return 1
  fi

  # (1) absent-missing-file: the absent row's file is removed from a staged copy.
  _stage doctor-advice "$_adir/missing" || { echo "SELFTEST FAIL: absent-missing-file — could not stage fixture"; return 1; }
  rm -f "$_adir/missing/$_af"
  if _out=$(run doctor-advice "$_adir/missing" 2>&1); then
    echo "SELFTEST FAIL: absent-missing-file — check still PASSED with '$_af' removed: $_out"; _arc=1
  elif printf '%s\n' "$_out" | grep -qF "FAIL: $_alab (missing in "; then
    echo "SELFTEST PASS: absent-missing-file — '$_af' removed -> RED via '$_alab (missing in '"; _total=$((_total+1))
  else
    echo "SELFTEST FAIL: absent-missing-file — went RED but WITHOUT the '$_alab (missing in ' FAIL label: $_out"; _arc=1
  fi

  # (2) absent-unreadable-file: the staged copy is made chmod 000; skip by name where it stays readable (root).
  _stage doctor-advice "$_adir/unread" || { echo "SELFTEST FAIL: absent-unreadable-file — could not stage fixture"; return 1; }
  chmod 000 "$_adir/unread/$_af"
  if [ -r "$_adir/unread/$_af" ]; then
    chmod 644 "$_adir/unread/$_af"
    echo "SELFTEST SKIP: absent-unreadable-file (the copy stays readable to this user)"
  else
    if _out=$(run doctor-advice "$_adir/unread" 2>&1); then
      echo "SELFTEST FAIL: absent-unreadable-file — check still PASSED with '$_af' unreadable: $_out"; _arc=1
    elif printf '%s\n' "$_out" | grep -qF "FAIL: $_alab (unreadable "; then
      echo "SELFTEST PASS: absent-unreadable-file — '$_af' chmod 000 -> RED via '$_alab (unreadable '"; _total=$((_total+1))
    else
      echo "SELFTEST FAIL: absent-unreadable-file — went RED but WITHOUT the '$_alab (unreadable ' FAIL label: $_out"; _arc=1
    fi
    chmod 644 "$_adir/unread/$_af"
  fi

  # (3) absent-kind-lint: a table copy whose sixth field is `absnt` must fail dm_lint with `malformed row`.
  _kcp="$_adir/kind.tsv"
  sed "s/${TAB}absent\$/${TAB}absnt/" "$TSV" > "$_kcp"
  if cmp -s "$TSV" "$_kcp"; then
    echo "SELFTEST FAIL: absent-kind-lint — the sed did not apply (no row ends in a tab and absent)"; _arc=1
  elif _out=$( ( TSV=$_kcp; dm_lint ) 2>&1 ); then
    echo "SELFTEST FAIL: absent-kind-lint — dm_lint PASSED a sixth field 'absnt': $_out"; _arc=1
  elif printf '%s\n' "$_out" | grep -qF "malformed row"; then
    echo "SELFTEST PASS: absent-kind-lint — sixth field 'absnt' -> dm_lint RED via 'malformed row'"; _total=$((_total+1))
  else
    echo "SELFTEST FAIL: absent-kind-lint — dm_lint went RED but WITHOUT 'malformed row': $_out"; _arc=1
  fi

  # (4) pattern-lint: three table copies, each must fail dm_lint with its own message.
  _plk=0
  for _pl in empty-pattern dash-pattern empty-field4; do
    _pcp="$_adir/$_pl.tsv"; cp "$TSV" "$_pcp" || return 1
    case $_pl in
      empty-pattern) printf 'doctor-advice\tdocs/operations/doctor.md\t\tpl-a\tkit\n' >> "$_pcp"; _pmsg="empty pattern" ;;
      dash-pattern)  printf 'doctor-advice\tdocs/operations/doctor.md\t-x\tpl-b\tkit\n' >> "$_pcp"; _pmsg="pattern starts with -" ;;
      empty-field4)  printf 'doctor-advice\tdocs/operations/doctor.md\tzz\t\tkit\tabsent\n' >> "$_pcp"; _pmsg="empty field 4" ;;
    esac
    if _out=$( ( TSV=$_pcp; dm_lint ) 2>&1 ); then
      echo "SELFTEST FAIL: pattern-lint $_pl — dm_lint PASSED the bad row: $_out"; _arc=1
    elif printf '%s\n' "$_out" | grep -qF "$_pmsg"; then
      echo "SELFTEST PASS: pattern-lint $_pl — dm_lint RED via '$_pmsg'"; _plk=$((_plk+1))
    else
      echo "SELFTEST FAIL: pattern-lint $_pl — dm_lint went RED but WITHOUT '$_pmsg': $_out"; _arc=1
    fi
  done
  [ "$_plk" = 3 ] && _total=$((_total+1))
  return $_arc
}

_usage() { echo "usage: doc-markers.sh <case> [--selftest] | --selftest [case]   (takes no project-dir)" >&2; exit 2; }

[ -f "$TSV" ] || { echo "FAIL: doc-markers — the marker table is missing ($TSV)" >&2; exit 1; }

case "${1:-}" in
  --selftest) selftest "${2:-}"; exit $? ;;
  ""|-*)      _usage ;;
  *)          case "${2:-}" in
                --selftest) selftest "$1"; exit $? ;;
                "")         run "$1" "."; exit $? ;;
                *)          _usage ;;
              esac ;;
esac
