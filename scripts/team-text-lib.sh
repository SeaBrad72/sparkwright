#!/bin/sh
# team-text-lib.sh — how a team's own text is made safe before it enters the repo brief (SWAS-1339 Gap 2, task A; plan I7, rule B5;
#   design docs/architecture/2026-12-06-contributor-repo-brief-1339-design.md §2.2; errata beside it). A LIBRARY. A verb sources it:
#   . "$(dirname "$0")/team-text-lib.sh"       and the file is run only as:  sh scripts/team-text-lib.sh --selftest
# "Team text" is every value read from the team's files and every tree path name. Two functions, each prints one value:
#   tt_clean <string>   prints the value with C0 and C1 controls, every Unicode Cf character (the bidi controls U+202A-202E and
#                       U+2066-2069 included) and the tag block U+E0000-E007F removed, then capped at 200 bytes on a whole-character
#                       boundary, the cut marked with the suffix "…[cut]". Built on jq: explode, a fixed Cf codepoint table (the Unicode
#                       version is pinned in a comment beside it), implode and utf8bytelength. Invalid UTF-8 becomes U+FFFD before stripping.
#   tt_fence <cleaned>  prints a code span one backtick longer than the longest backtick run in the value, padded with a space on both
#                       sides when the value starts or ends with a backtick. For the .md only; the .json holds the cleaned value as a JSON string.
# POSIX sh, dash-clean, no `local`. Needs jq.
# What it changes: sourced, it defines tt_clean and tt_fence (and the _tt_ helpers), nothing else. The selftest writes only inside its own mktemp -d.
# Guardrails: pure text in, one value out; no git, no network, no environment seam; the selftest reads no config of yours; each mutant is a sed over
#   a copy at a line tagged MUT-<name>, and the run fails unless every mutant is killed. The tagged lines are whole jq pipeline stages that end in
#   the comment "# MUT-<name>": MUT-CTRL (C0 and C1), MUT-CF (the Cf table), MUT-TAG (the tag block), MUT-CAP (the 200-byte cap). A mutant swaps its line for a pass-through stage.

# The Cf (format) characters as [first, last] codepoint ranges. PINNED to Unicode 15.1 (general category Cf). The tag block's own Cf
# characters (U+E0001, U+E0020-E007F) are left out on purpose: the MUT-TAG range rule removes the whole block U+E0000-E007F.
_TT_CF='[[173,173],[1536,1541],[1564,1564],[1757,1757],[1807,1807],[2192,2193],[2274,2274],[6158,6158],[8203,8207],[8234,8238],[8288,8292],[8294,8303],[65279,65279],[65529,65531],[69821,69821],[69837,69837],[78896,78911],[113824,113827],[119155,119162]]'

# tt_clean <string>: strip, then cap the WHOLE output (marker included) at 200 bytes on a character boundary. An invalid byte is U+FFFD (jq's reading).
# Every tagged line is one whole pipeline stage; a mutant swaps it for a pass-through.
tt_clean() {
  printf '%s' "$1" | jq -Rsj --argjson cf "$_TT_CF" '
    def w: if . < 128 then 1 elif . < 2048 then 2 elif . < 65536 then 3 else 4 end;
    def cap: if ((map(w) | add) // 0) <= 200 then .
      else (reduce .[] as $c ({n: 0, s: true, o: []};
            if .s and (.n + ($c | w)) <= 192 then .n += ($c | w) | .o += [$c] else .s = false end)
            | .o + [8230, 91, 99, 117, 116, 93]) end;
    explode
    | map(select(. >= 32 and (. < 127 or . > 159)))  # MUT-CTRL
    | map(select(. as $c | any($cf[]; $c >= .[0] and $c <= .[1]) | not))  # MUT-CF
    | map(select(. < 917504 or . > 917631))  # MUT-TAG
    | cap  # MUT-CAP
    | implode
  '
}

# tt_fence <cleaned>: a code span one backtick longer than the longest run; a space on both sides when the value starts or ends with a backtick.
tt_fence() {
  _tf_bt=$(printf '\140')
  _tf_n=$(printf '%s' "$1" | awk '{ r = 0; for (i = 1; i <= length($0); i++) { if (substr($0, i, 1) == "\140") { r++; if (r > m) m = r } else r = 0 } } END { print m + 1 }')
  _tf_f=''; _tf_i=0
  while [ "$_tf_i" -lt "$_tf_n" ]; do _tf_f=$_tf_f$_tf_bt; _tf_i=$((_tf_i + 1)); done
  case "$1" in
    "$_tf_bt"*|*"$_tf_bt") printf '%s %s %s' "$_tf_f" "$1" "$_tf_f" ;;
    *) printf '%s%s%s' "$_tf_f" "$1" "$_tf_f" ;;
  esac
}

# ---- the selftest --------------------------------------------------------------------------------------------------------------------------
_tt_fail=0
_tt_eq() { # <cell> <want> <got>
  [ "$2" = "$3" ] && return 0
  _tt_fail=$((_tt_fail + 1))
  printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$3" "$2" >&2
}
_tt_bytes() { printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' '; }
_tt_ok() { # <cell> <test-string words...>: passes when `[ words ]` succeeds
  _tt_n=$1; shift
  [ "$@" ] && return 0
  _tt_fail=$((_tt_fail + 1))
  printf 'FAIL %s: [ %s ]\n' "$_tt_n" "$*" >&2
}

_tt_cells() {
  _cut='…[cut]'
  # B5-a: an oversize value is cut on a whole-character boundary and marked.
  _in=$(awk 'BEGIN { for (i = 0; i < 300; i++) printf "a" }')
  _out=$(tt_clean "$_in")
  _tt_eq B5-a-marked '[cut]' "${_out#"${_out%?????}"}"
  _tt_ok B5-a-suffix "${_out%"$_cut"}" != "$_out"
  _tt_ok B5-a-cap "$(_tt_bytes "$_out")" -le 200
  _tt_ok B5-a-kept "$(_tt_bytes "${_out%"$_cut"}")" -ge 190
  _tt_eq B5-a-exact 200 "$(_tt_bytes "$_out")"
  _in=$(awk 'BEGIN { for (i = 0; i < 100; i++) printf "\342\202\254" }')
  _out=$(tt_clean "$_in")
  _body=${_out%"$_cut"}
  _tt_ok B5-a-wide-marked "$_body" != "$_out"
  _tt_ok B5-a-wide-whole "$(printf '%s' "$_body" | jq -Rr 'explode | all(. == 8364)')" = true
  _tt_ok B5-a-wide-total "$(_tt_bytes "$_out")" -le 200
  _tt_eq B5-a-wide-kept 64 "$(printf '%s' "$_body" | jq -Rr 'explode | length')"
  _tt_eq B5-a-short 'short value' "$(tt_clean 'short value')"
  # B5-b: C0 and C1 controls go (NUL excluded: a shell string cannot hold it).
  _tt_eq B5-b-c0 'ab' "$(tt_clean "$(printf 'a\001\011\033\037\177b')")"
  _tt_eq B5-b-c1 'ab' "$(tt_clean "$(printf 'a\302\200\302\205\302\237b')")"
  # B5-c: the bidi controls U+202A-202E and U+2066-2069.
  _tt_eq B5-c-embed 'ab' "$(tt_clean "$(printf 'a\342\200\252\342\200\256b')")"
  _tt_eq B5-c-isolate 'ab' "$(tt_clean "$(printf 'a\342\201\246\342\201\251b')")"
  # B5-d: the tag block U+E0000-E007F (U+E0041 is Cf; U+E0002 is unassigned, so only the range rule removes it).
  _tt_eq B5-d-tag 'ab' "$(tt_clean "$(printf 'a\363\240\201\201b')")"
  _tt_eq B5-d-range 'ab' "$(tt_clean "$(printf 'a\363\240\200\202b')")"
  # B5-g: other Cf characters (U+200B, U+FEFF, U+2060) go; visible text stays.
  _tt_eq B5-g-cf 'abc' "$(tt_clean "$(printf 'a\342\200\213b\357\273\277\342\201\240c')")"
  _tt_eq B5-g-keeps 'caf'"$(printf '\303\251')"' €' "$(tt_clean "$(printf 'caf\303\251 \342\202\254')")"
  # B5-k: an invalid UTF-8 byte becomes U+FFFD before stripping.
  _tt_eq B5-k-invalid "$(printf 'a\357\277\275b')" "$(tt_clean "$(printf 'a\377b')")"
  # B5-e: the fence is one backtick longer than the longest run; a space pads a value that starts or ends with a backtick.
  _bt='`'
  _tt_eq B5-e-none "$_bt"'abc'"$_bt" "$(tt_fence abc)"
  _tt_eq B5-e-one "$_bt$_bt"'a'"$_bt"'b'"$_bt$_bt" "$(tt_fence 'a`b')"
  _tt_eq B5-e-two "$_bt$_bt$_bt"'a'"$_bt$_bt"'b'"$_bt$_bt$_bt" "$(tt_fence 'a``b')"
  _tt_eq B5-e-longest "$_bt$_bt$_bt$_bt"'a`b```c'"$_bt$_bt$_bt$_bt" "$(tt_fence 'a`b```c')"
  _tt_eq B5-e-lead "$_bt$_bt"' '"$_bt"'a '"$_bt$_bt" "$(tt_fence '`a')"
  _tt_eq B5-e-trail "$_bt$_bt"' a'"$_bt"' '"$_bt$_bt" "$(tt_fence 'a`')"
}

# _tt_mutants <script>: B5-M1..M4, each a sed over a copy at the tagged line; the copy's own cells must fail.
_tt_mutants() {
  _tt_dir=$(mktemp -d "${TMPDIR:-/tmp}/tt-selftest.XXXXXX") || return 1
  trap 'rm -rf "$_tt_dir"' EXIT
  for _tt_m in M1:CTRL M2:CF M3:TAG M4:CAP; do
    _tt_id=B5-${_tt_m%%:*}; _tt_tag=MUT-${_tt_m#*:}
    sed "/# $_tt_tag\$/s/.*/    | . # $_tt_tag/" "$1" > "$_tt_dir/team-text-lib.sh"
    if cmp -s "$1" "$_tt_dir/team-text-lib.sh"; then
      _tt_fail=$((_tt_fail + 1)); printf 'FAIL %s: no line tagged "# %s" (the mutant did not apply)\n' "$_tt_id" "$_tt_tag" >&2; continue
    fi
    if sh "$_tt_dir/team-text-lib.sh" --group >/dev/null 2>&1; then
      _tt_fail=$((_tt_fail + 1)); printf 'FAIL %s: the mutant (%s dropped) survived\n' "$_tt_id" "$_tt_tag" >&2
    fi
  done
}

_tt_main() {
  case "${1:-}" in
    --group) _tt_cells; [ "$_tt_fail" -eq 0 ]; return ;;
    --selftest) ;;
    *) printf 'usage: sh team-text-lib.sh --selftest\n' >&2; return 2 ;;
  esac
  command -v jq >/dev/null 2>&1 || { printf 'FAIL: jq is required\n' >&2; return 1; }
  _tt_cells
  # Mutants are meaningful only against passing cells, so a red cell stops here.
  [ "$_tt_fail" -eq 0 ] && _tt_mutants "$0"
  if [ "$_tt_fail" -eq 0 ]; then printf 'team-text-lib selftest: ok\n'; return 0; fi
  printf 'team-text-lib selftest: %s failure(s)\n' "$_tt_fail" >&2; return 1
}

case "$0" in
  *team-text-lib.sh) _tt_main "$@"; exit $? ;;
esac
