#!/bin/sh
# contrib-brief-extract.sh — the facts of the repo brief (SWAS-1339 Gap 2, task B; plan I4, rules X-1..X-11, B5-f/h/i, B6, C-1;
#   design docs/architecture/2026-12-06-contributor-repo-brief-1339-design.md §2.2; errata beside it). A LIBRARY, pure over its inputs.
#   A verb sources it:  . "$(dirname "$0")/contrib-brief-extract.sh"      and the file is run only as:  sh scripts/contrib-brief-extract.sh --selftest
# Inputs (the caller defines them; the library never reads git, the network, the working tree or the environment):
#   <listfile>      a file of NUL-separated tree path names (git ls-tree -r -z --name-only T).
#   _cb_blob <path> prints the blob at that RAW path (git cat-file blob T:<path>); the selftest reads a fixture directory.
#   _cb_log         prints the last 200 trunk commits, one record each, RS-led: RS (0x1e), the subject, US (0x1f), the body. A record may carry
#                   further US-separated fields; the library ignores them. The git form is:  git log -n 200 --no-textconv --no-ext-diff
#                   --format='%x1e%s%x1f%b' T   and never %an or %ae (C-1).
#   _cb_work        a writable directory the caller sets; cb_extract empties and fills its cut and inputs lists there.
# Outputs: cb_<row> <listfile> prints one fact {"value":...,"source":"T:<path>[:<line>]"}; heuristic facts add "heuristic":true. The rows:
#   cb_stack cb_toolchain cb_commands cb_coverage cb_hooks cb_format_lint cb_ci cb_owners cb_pr_template cb_conventions cb_security
#   cb_extract <listfile> prints {"facts":{<the eleven rows>},"cut":[{"list":...,"count":N,"kept":K}...],"inputs":[every path read, cleaned]}.
#   A whole-tree fact has source "T:."; a log fact has source "T:log"; a list entry may carry its own source with a line number.
# Shapes (the selftest pins each): stack {languages,package_managers,evidence,monorepo}; toolchain [{name,value,source}]; commands [{runner,name,
#   value,source,note}]; coverage [{kind,value,source}] or "none declared"; hooks {pre-commit,husky,lefthook}; format_lint [paths]; ci {systems,
#   workflows:[{path,name,triggers,jobs,source}]} with fact-level heuristic and note; owners {path,rules:[{pattern,owners,source}]}; pr_template
#   [{path,headings,source}]; conventions {docs:[{path,headings,source}],commits:{basis,sampled,conventional,ticket_key,signed_off}} (counts and shares
#   only); security {dependabot,renovate,codeql,security_md}.
# Every team string (values and path names alike) passes tt_clean (team-text-lib.sh) before it enters the JSON. README and CONTRIBUTING: the path
#   and the headings only. Lists are capped (200 CODEOWNERS rules, 200 entries elsewhere) and each cut is named in "cut". No team command is ever run.
# POSIX sh, dash-clean, no `local`. Needs jq and awk.
# What it changes: sourced, it defines cb_*, _cb_* and tt_* functions and writes only inside the caller's _cb_work. The selftest writes only inside its own mktemp -d.
# Guardrails: never evals, sources, executes or runs a team file or value (B6); never reads an author name or email (C-1); never copies a prose body (B5-f);
#   no network, no git, no environment seam; the selftest removes its fixture with a trap on exit; each mutant is a sed over a copy at a line tagged
#   MUT-<name>, and the run fails unless every mutant is killed. The tagged lines (each a whole statement, the contract the code must keep):
#     MUT-RUNTEST  in cb_commands' loop over package.json scripts, where _cb_v holds the team's script value; the mutant runs it with sh -c (B6-M).
#     MUT-README   the statement that sets _cb_h, the headings kept for the doc _cb_p; the mutant sets it to the whole blob (B5-f-M).
#     MUT-AUTHOR   the statement that sets _cb_basis, the commits "basis" text; the mutant sets it to the raw log (C-1-M).
#     MUT-DIGITS   in _cb_rows, the case that drops a tab row whose line field is not all digits; the mutant replaces it with ":" (S1-M).
#     MUT-RULECAP  in cb_owners' awk, the statement that caps one rule's owners at 50; the mutant keeps them all (S2-M).

. "$(dirname "$0")/team-text-lib.sh"

_cb_tab=$(printf '\t')
_cb_us=$(printf '\037')
_cb_sq="'"
# every awk that prints tab rows runs team names and values through san() (the variable ends with a newline)
_cb_awk_san='function san(s) { gsub(/[[:cntrl:]]/, " ", s); return s }
'
_cb_note="the team's command: run it sandboxed only"
_cb_ci_note="required checks are not read; see the PR's checks"

# ---- helpers: a work directory holds the tree, the cut list, the inputs list and per-fact scratch files -------------------------------------
_cb_init() { # empty the cut and inputs lists; _cb_work is the caller's writable directory
  [ -n "${_cb_work:-}" ] && mkdir -p "$_cb_work" && : > "$_cb_work/cut" && : > "$_cb_work/inputs" && : > "$_cb_work/tree" && : > "$_cb_work/capped"
}
_cb_enc() { tr '\000\n' '\n\001' < "$1" > "$_cb_work/tree"; } # the NUL listing as lines; a newline inside a name becomes \001
_cb_raw() { printf '%s' "$1" | tr '\001' '\n'; }              # an encoded line back to the raw path
_cb_has() { grep -qxF -- "$1" "$_cb_work/tree"; }             # a constant path is in the tree
_cb_b() { for _cb_x in "$@"; do _cb_has "$_cb_x" && { printf 'true'; return 0; }; done; printf 'false'; }
_cb_blobcut() { # <raw path>: a cut entry for a blob read past the 1 MiB cap, once per path
  _cb_bp=$(tt_clean "$1")
  if grep -qxF -- "$_cb_bp" "$_cb_work/capped" 2>/dev/null; then return 0; fi
  printf '%s\n' "$_cb_bp" >> "$_cb_work/capped"
  jq -nc --arg l "blob:$_cb_bp" --argjson c "$(_cb_blob "$1" | wc -c | tr -d ' ')" '{list:$l,count:$c,kept:1048576}' >> "$_cb_work/cut"
}
_cb_read() { # every blob read is listed in inputs, and only its first 1 MiB is read; the cut names the blob and its size
  tt_clean "$1" >> "$_cb_work/inputs"; printf '\n' >> "$_cb_work/inputs"
  _cb_blob "$1" | head -c 1048577 > "$_cb_work/blob"
  if [ "$(wc -c < "$_cb_work/blob" | tr -d ' ')" -gt 1048576 ]; then _cb_blobcut "$1"; fi
  head -c 1048576 "$_cb_work/blob"
}
_cb_rowcut() { # <raw path> <rows seen>: a cut entry when a rows loop saw more than the 200-row cap
  [ "$2" -gt 200 ] || return 0
  jq -nc --arg l "rows:$(tt_clean "$1")" --argjson c "$2" '{list:$l,count:$c,kept:200}' >> "$_cb_work/cut"
}
_cb_src() { printf 'T:%s' "$(tt_clean "$1")"; }               # source of a whole file, from a raw path
_cb_sx() { case "$2" in ''|0) printf '%s' "$1" ;; *) printf '%s:%s' "$1" "$2" ;; esac; } # <source> <line>
_cb_capfile() { # <list name> <file of lines>: keep 200 lines and name the cut
  _cb_tot=$(wc -l < "$2" | tr -d ' ')
  [ "$_cb_tot" -gt 200 ] || return 0
  head -n 200 "$2" > "$2.cap" && mv "$2.cap" "$2"
  jq -nc --arg l "$1" --argjson c "$_cb_tot" '{list:$l,count:$c,kept:200}' >> "$_cb_work/cut"
}
_cb_listfact() { # <list name> <entries file> [fallback source]: the capped array as a fact; its source is the first entry's
  _cb_capfile "$1" "$2"
  jq -nc --argjson v "$(jq -sc . "$2")" --arg f "${3:-T:.}" '{value:$v,source:(($v[0]|objects|.source) // $f)}'
}
_cb_ent() { # <file> <key> <name> <value> <source>: one entry {key:name,value,source}, name and value cleaned
  jq -nc --arg k "$2" --arg n "$(tt_clean "$3")" --arg v "$(tt_clean "$4")" --arg s "$(tt_clean "$5")" '{($k):$n,value:$v,source:$s}' >> "$1"
}
_cb_cmd() { # <runner> <name> <value> <source> <heuristic 0|1>
  jq -nc --arg r "$1" --arg n "$(tt_clean "$2")" --arg v "$(tt_clean "$3")" --arg s "$(tt_clean "$4")" --arg h "$5" --arg t "$_cb_note" \
    '{runner:$r,name:$n,value:$v,source:$s,note:$t} | if $h == "1" then . + {heuristic:true} else . end' >> "$_cb_work/e.cmd"
}
_cb_rows() { # <runner> <raw path> <heuristic>; stdin rows: name TAB line TAB value
  _cb_rp=$(_cb_src "$2"); _cb_rn=0
  while IFS=$_cb_tab read -r _cb_n _cb_l _cb_v2; do
    case $_cb_l in ''|*[!0-9]*) continue ;; esac # MUT-DIGITS
    _cb_rn=$((_cb_rn + 1)); [ "$_cb_rn" -le 200 ] || continue
    _cb_cmd "$1" "$_cb_n" "$_cb_v2" "$(_cb_sx "$_cb_rp" "$_cb_l")" "$3"
  done
  _cb_rowcut "$2" "$_cb_rn"
}
_cb_trows() { # <file> <raw path>; stdin rows: name TAB line TAB value -> toolchain entries
  _cb_rp=$(_cb_src "$2"); _cb_rn=0
  while IFS=$_cb_tab read -r _cb_n _cb_l _cb_v2; do
    case $_cb_l in ''|*[!0-9]*) continue ;; esac
    _cb_rn=$((_cb_rn + 1)); [ "$_cb_rn" -le 200 ] || continue
    _cb_ent "$1" name "$_cb_n" "$_cb_v2" "$(_cb_sx "$_cb_rp" "$_cb_l")"
  done
  _cb_rowcut "$2" "$_cb_rn"
}
_cb_doc() { # <raw path>: {path,headings,source}; the path and the headings only, never the body
  _cb_p=$1
  _cb_h=$(_cb_read "$_cb_p" | awk '/^```/ { if (f == "") f = "b"; else if (f == "b") f = ""; next } /^~~~/ { if (f == "") f = "t"; else if (f == "t") f = ""; next } f == "" && match($0, /^#+ /) && RLENGTH <= 7 { print }') # MUT-README
  : > "$_cb_work/h"
  _cb_hn=$(printf '%s\n' "$_cb_h" | grep -c .)
  printf '%s\n' "$_cb_h" | head -n 200 | while IFS= read -r _cb_hl; do
    [ -n "$_cb_hl" ] || continue
    jq -nc --arg v "$(tt_clean "$_cb_hl")" '$v' >> "$_cb_work/h"
  done
  if [ "$_cb_hn" -gt 200 ]; then jq -nc --arg l "headings:$(tt_clean "$_cb_p")" --argjson c "$_cb_hn" '{list:$l,count:$c,kept:200}' >> "$_cb_work/cut"; fi
  jq -nc --arg p "$(tt_clean "$_cb_p")" --arg s "$(_cb_src "$_cb_p")" --argjson h "$(jq -sc . "$_cb_work/h")" '{path:$p,headings:$h,source:$s}'
}

# ---- the eleven rows -----------------------------------------------------------------------------------------------------------------------
cb_stack() {
  _cb_enc "$1"; : > "$_cb_work/ev"; : > "$_cb_work/lg"; : > "$_cb_work/pm"; : > "$_cb_work/mono"
  for _cb_t in package.json:JavaScript: package-lock.json::npm yarn.lock::yarn pnpm-lock.yaml::pnpm bun.lockb::bun go.mod:Go: \
    pyproject.toml:Python: requirements.txt:Python: setup.py:Python: Pipfile:Python: poetry.lock::poetry Pipfile.lock::pipenv uv.lock::uv \
    Cargo.toml:Rust:cargo Gemfile:Ruby:bundler pom.xml:Java:maven build.gradle:Java:gradle build.gradle.kts:Java:gradle composer.json:PHP:composer; do
    _cb_f=${_cb_t%%:*}; _cb_r=${_cb_t#*:}; _cb_lang=${_cb_r%%:*}; _cb_pmn=${_cb_r#*:}
    _cb_has "$_cb_f" || continue
    printf '%s\n' "$_cb_f" >> "$_cb_work/ev"
    [ -n "$_cb_lang" ] && printf '%s\n' "$_cb_lang" >> "$_cb_work/lg"
    [ -n "$_cb_pmn" ] && printf '%s\n' "$_cb_pmn" >> "$_cb_work/pm"
  done
  for _cb_f in pnpm-workspace.yaml nx.json turbo.json lerna.json; do _cb_has "$_cb_f" && printf '%s\n' "$_cb_f" >> "$_cb_work/mono"; done
  if _cb_has package.json && _cb_read package.json | jq -e 'has("workspaces")' >/dev/null 2>&1; then printf 'workspaces\n' >> "$_cb_work/mono"; fi
  _cb_first=$(head -n 1 "$_cb_work/ev")
  _cb_ss=T:.; [ -n "$_cb_first" ] && _cb_ss=$(_cb_src "$_cb_first")
  jq -nc --argjson l "$(jq -Rsc 'split("\n")|map(select(length>0))|unique' "$_cb_work/lg")" \
    --argjson p "$(jq -Rsc 'split("\n")|map(select(length>0))|unique' "$_cb_work/pm")" \
    --argjson e "$(jq -Rsc 'split("\n")|map(select(length>0))|unique' "$_cb_work/ev")" \
    --argjson m "$(jq -Rsc 'split("\n")|map(select(length>0))|unique' "$_cb_work/mono")" --arg s "$_cb_ss" \
    '{value:{languages:$l,package_managers:$p,evidence:$e,monorepo:$m},source:$s}'
}

cb_toolchain() {
  _cb_enc "$1"; : > "$_cb_work/e.tc"
  for _cb_t in .nvmrc:nvmrc .node-version:node-version .python-version:python-version; do
    _cb_f=${_cb_t%%:*}; _cb_has "$_cb_f" || continue
    _cb_v1=$(_cb_read "$_cb_f" | awk 'NR == 1 { sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, ""); print; exit }')
    _cb_ent "$_cb_work/e.tc" name "${_cb_t#*:}" "$_cb_v1" "$(_cb_src "$_cb_f")"
  done
  if _cb_has .tool-versions; then
    _cb_read .tool-versions | awk "$_cb_awk_san"'/^[ \t]*($|#)/ { next } { v = $0; sub(/^[ \t]*[^ \t]+[ \t]+/, "", v); printf "%s\t%d\t%s\n", san($1), NR, san(v) }' | _cb_trows "$_cb_work/e.tc" .tool-versions
  fi
  for _cb_f in rust-toolchain rust-toolchain.toml; do
    _cb_has "$_cb_f" || continue
    _cb_v1=$(_cb_read "$_cb_f" | awk '/^[ \t]*channel[ \t]*=/ && v == "" { x = $0; sub(/^[^=]*=[ \t]*/, "", x); gsub(/"/, "", x); v = x } /^[A-Za-z0-9]/ && v == "" && $0 !~ /=/ { v = $0 } END { print v }')
    _cb_ent "$_cb_work/e.tc" name "$_cb_f" "$_cb_v1" "$(_cb_src "$_cb_f")"
  done
  if _cb_has go.mod; then
    _cb_read go.mod | awk "$_cb_awk_san"'/^go[ \t]+[0-9]/ { printf "go\t%d\t%s\n", NR, san($2); exit }' | _cb_trows "$_cb_work/e.tc" go.mod
  fi
  if _cb_has package.json; then
    _cb_read package.json | jq -r '(.engines // {}) | to_entries[] | ["engines." + .key, "0", (.value | tostring)] | @tsv' 2>/dev/null | _cb_trows "$_cb_work/e.tc" package.json
  fi
  _cb_listfact toolchain "$_cb_work/e.tc"
}

cb_commands() {
  _cb_enc "$1"; : > "$_cb_work/e.cmd"
  if _cb_has package.json; then
    _cb_psrc=$(_cb_src package.json)
    _cb_read package.json | jq -r '(.scripts // {}) | to_entries[] | [.key, "0", (.value | tostring)] | @tsv' 2>/dev/null |
    { _cb_rn=0
      while IFS=$_cb_tab read -r _cb_n _cb_l _cb_v; do
        : # MUT-RUNTEST
        _cb_rn=$((_cb_rn + 1)); [ "$_cb_rn" -le 200 ] || continue
        _cb_cmd npm "$_cb_n" "$_cb_v" "$_cb_psrc" 0
      done
      _cb_rowcut package.json "$_cb_rn"
    }
  fi
  _cb_mkawk="$_cb_awk_san"'function emit() { if (name != "") printf "%s\t%d\t%s\n", san(name), ln, san(rec); name = ""; rec = "" }
    $0 ~ re { emit(); name = $0; sub(/[ \t:].*/, "", name); ln = NR; have = 0; next }
    name != "" && !have && $0 ~ rrec { rec = $0; sub(/^[ \t]+/, "", rec); have = 1 }
    END { emit() }'
  if _cb_has Makefile; then
    _cb_read Makefile | awk -v 're=^[A-Za-z0-9_][A-Za-z0-9_./-]*[ \t]*:([^=]|$)' -v 'rrec=^\t' "$_cb_mkawk" | _cb_rows make Makefile 0
  fi
  for _cb_f in justfile Justfile; do
    _cb_has "$_cb_f" || continue
    _cb_read "$_cb_f" | awk -v 're=^[A-Za-z_][A-Za-z0-9_-]*([ \t][^:=]*)?:([^=]|$)' -v 'rrec=^[ \t]+[^ \t#]' "$_cb_mkawk" | _cb_rows just "$_cb_f" 0
  done
  for _cb_f in Taskfile.yml Taskfile.yaml; do
    _cb_has "$_cb_f" || continue
    _cb_read "$_cb_f" | awk "$_cb_awk_san"'function emit() { if (name != "") printf "%s\t%d\t%s\n", san(name), ln, san(val); name = ""; val = "" }
      /^tasks:[ \t]*$/ { sec = 1; next }
      sec && /^[^ \t#]/ { emit(); sec = 0 }
      sec && /^  [A-Za-z0-9_.:-]+:[ \t]*$/ { emit(); name = $0; sub(/^  /, "", name); sub(/:.*/, "", name); ln = NR; have = 0; next }
      sec && name != "" && !have && /^[ \t]+-[ \t]+/ { val = $0; sub(/^[ \t]+-[ \t]+/, "", val); have = 1 }
      END { emit() }' | _cb_rows task "$_cb_f" 1
  done
  if _cb_has pyproject.toml; then
    for _cb_t in 'project.scripts:pyproject' 'tool.poetry.scripts:poetry'; do
      _cb_read pyproject.toml | awk -v "hdr=[${_cb_t%%:*}]" "$_cb_awk_san"'/^\[/ { sec = $0; sub(/[ \t]+$/, "", sec); next }
        sec == hdr && /^[A-Za-z0-9_.-]+[ \t]*=/ { n = $0; sub(/[ \t]*=.*/, "", n); v = $0; sub(/^[^=]*=[ \t]*/, "", v); gsub(/^"|"$/, "", v); printf "%s\t%d\t%s\n", san(n), NR, san(v) }' | _cb_rows "${_cb_t#*:}" pyproject.toml 0
    done
  fi
  if _cb_has tox.ini; then
    _cb_read tox.ini | awk "$_cb_awk_san"'function emit() { if (env != "") printf "%s\t%d\t%s\n", san(env), el, san(cv); env = ""; cv = "" }
      /^\[/ { emit(); if ($0 ~ /^\[testenv:[^]]+\]/) { env = $0; sub(/^\[testenv:/, "", env); sub(/\].*/, "", env); el = NR; got = 0 } next }
      env != "" && !got && /^commands[ \t]*=/ { v = $0; sub(/^commands[ \t]*=[ \t]*/, "", v); cv = v; got = 1; next }
      env != "" && got && cv == "" && /^[ \t]+[^ \t#]/ { v = $0; sub(/^[ \t]+/, "", v); cv = v }
      END { emit() }' | _cb_rows tox tox.ini 0
  fi
  if _cb_has noxfile.py; then
    _cb_read noxfile.py | awk "$_cb_awk_san"'/^@nox\.session/ { dec = NR; next }
      dec && /^def[ \t]+[A-Za-z_]/ { n = $0; sub(/^def[ \t]+/, "", n); sub(/\(.*/, "", n); n = san(n); printf "%s\t%d\tnox -s %s\n", n, dec, n; dec = 0 }' | _cb_rows nox noxfile.py 1
  fi
  _cb_listfact commands "$_cb_work/e.cmd"
}

cb_coverage() {
  _cb_enc "$1"; : > "$_cb_work/e.cov"
  if _cb_has package.json; then
    _cb_cv=$(_cb_read package.json | jq -c '(.jest.coverageThreshold // .coverageThreshold) // empty' 2>/dev/null)
    [ -n "$_cb_cv" ] && _cb_ent "$_cb_work/e.cov" kind coverageThreshold "$_cb_cv" "$(_cb_src package.json)"
  fi
  for _cb_f in pyproject.toml .coveragerc; do
    _cb_has "$_cb_f" || continue
    _cb_read "$_cb_f" | awk '/^[ \t]*fail_under[ \t]*=/ { v = $0; sub(/^[^=]*=[ \t]*/, "", v); gsub(/[ \t\r"]/, "", v); printf "%d\t%s\n", NR, v; exit }' |
      while IFS=$_cb_tab read -r _cb_l _cb_v2; do _cb_ent "$_cb_work/e.cov" kind fail_under "$_cb_v2" "$(_cb_sx "$(_cb_src "$_cb_f")" "$_cb_l")"; done
  done
  for _cb_f in codecov.yml .codecov.yml codecov.yaml .codecov.yaml; do
    _cb_has "$_cb_f" || continue
    _cb_read "$_cb_f" | awk '/^[ \t]*target:[ \t]*/ { v = $0; sub(/^[^:]*:[ \t]*/, "", v); gsub(/[ \t\r"]/, "", v); printf "%d\t%s\n", NR, v; exit }' |
      while IFS=$_cb_tab read -r _cb_l _cb_v2; do _cb_ent "$_cb_work/e.cov" kind codecov_target "$_cb_v2" "$(_cb_sx "$(_cb_src "$_cb_f")" "$_cb_l")"; done
  done
  if [ -s "$_cb_work/e.cov" ]; then _cb_listfact coverage "$_cb_work/e.cov"; else printf '{"value":"none declared","source":"T:."}\n'; fi
}

cb_hooks() {
  _cb_enc "$1"
  _cb_hk1=$(_cb_b .pre-commit-config.yaml .pre-commit-config.yml)
  _cb_hk2=false; grep -q '^\.husky/' "$_cb_work/tree" && _cb_hk2=true
  _cb_hk3=$(_cb_b lefthook.yml lefthook.yaml .lefthook.yml .lefthook.yaml lefthook.json)
  jq -nc --argjson a "$_cb_hk1" --argjson b "$_cb_hk2" --argjson c "$_cb_hk3" '{value:{"pre-commit":$a,husky:$b,lefthook:$c},source:"T:."}'
}

cb_format_lint() {
  _cb_enc "$1"; : > "$_cb_work/e.fl"
  while IFS= read -r _cb_l; do
    case $_cb_l in
      */*) ;;
      .editorconfig|.prettierrc*|prettier.config.*|.eslintrc*|eslint.config.*|ruff.toml|.ruff.toml|.flake8|.pylintrc|.golangci.*|rustfmt.toml|.rustfmt.toml|.clang-format|.stylelintrc*|stylelint.config.*|biome.json|biome.jsonc|.rubocop.yml)
        jq -nc --arg v "$(tt_clean "$_cb_l")" '$v' >> "$_cb_work/e.fl" ;;
    esac
  done < "$_cb_work/tree"
  _cb_f1=$(head -n 1 "$_cb_work/e.fl" | jq -r . 2>/dev/null)
  _cb_ss=T:.; [ -n "$_cb_f1" ] && _cb_ss="T:$_cb_f1"
  _cb_listfact format_lint "$_cb_work/e.fl" "$_cb_ss"
}

_cb_wf() { # <raw path>: {path,name,triggers,jobs,source} by line pattern, no YAML parser (heuristic)
  : > "$_cb_work/trig"; : > "$_cb_work/jobs"; _cb_nm=; _cb_nl=
  _cb_read "$1" | awk -v q="$_cb_sq" '/^[^ \t#]/ { sec = "" }
    /^name:/ && !nm { n = $0; sub(/^name:[ \t]*/, "", n); gsub(/^"|"$/, "", n); gsub("^" q "|" q "$", "", n); nm = 1; printf "N\t%d\t%s\n", NR, n; next }
    /^on:/ { r = $0; sub(/^on:[ \t]*/, "", r); gsub(/\[|\]|,/, " ", r); k = split(r, a, /[ \t]+/); for (i = 1; i <= k; i++) if (a[i] != "") printf "T\t%s\n", a[i]; if (r ~ /^[ \t]*$/) sec = "on"; next }
    /^jobs:/ { sec = "jobs"; next }
    sec == "on" && /^  [A-Za-z_-]+:/ { t = $0; sub(/^  /, "", t); sub(/:.*/, "", t); printf "T\t%s\n", t; next }
    sec == "on" && /^  -/ { t = $0; sub(/^  -[ \t]*/, "", t); printf "T\t%s\n", t; next }
    sec == "jobs" && /^  [A-Za-z0-9_-]+:[ \t]*(#.*)?$/ { j = $0; sub(/^  /, "", j); sub(/:.*/, "", j); printf "J\t%s\n", j }' > "$_cb_work/wf.rows"
  awk -F '\t' '{ n[$1]++; if ($1 == "N" || n[$1] <= 200) print } END { if (n["T"] > 200) printf "X\tci.triggers\t%d\n", n["T"]; if (n["J"] > 200) printf "X\tci.jobs\t%d\n", n["J"] }' "$_cb_work/wf.rows" > "$_cb_work/wf.rows2" && mv "$_cb_work/wf.rows2" "$_cb_work/wf.rows"
  while IFS=$_cb_tab read -r _cb_k _cb_a _cb_bb; do
    case $_cb_k in
      X) jq -nc --arg l "$_cb_a" --argjson c "$_cb_bb" '{list:$l,count:$c,kept:200}' >> "$_cb_work/cut" ;;
      N) _cb_nm=$(tt_clean "$_cb_bb"); _cb_nl=$_cb_a ;;
      T) jq -nc --arg v "$(tt_clean "$_cb_a")" '$v' >> "$_cb_work/trig" ;;
      J) jq -nc --arg v "$(tt_clean "$_cb_a")" '$v' >> "$_cb_work/jobs" ;;
    esac
  done < "$_cb_work/wf.rows"
  _cb_capfile ci.triggers "$_cb_work/trig"; _cb_capfile ci.jobs "$_cb_work/jobs"
  jq -nc --arg p "$(tt_clean "$1")" --arg n "$_cb_nm" --arg s "$(_cb_sx "$(_cb_src "$1")" "$_cb_nl")" \
    --argjson t "$(jq -sc . "$_cb_work/trig")" --argjson j "$(jq -sc . "$_cb_work/jobs")" '{path:$p,name:$n,triggers:$t,jobs:$j,source:$s}'
}

cb_ci() {
  _cb_enc "$1"; : > "$_cb_work/e.wf"; : > "$_cb_work/sys"
  awk 'tolower($0) ~ "^\\.github/workflows/[^/]+\\.ya?ml$"' "$_cb_work/tree" > "$_cb_work/m.wf"
  [ -s "$_cb_work/m.wf" ] && printf 'github-actions\n' >> "$_cb_work/sys"
  _cb_has .gitlab-ci.yml && printf 'gitlab-ci\n' >> "$_cb_work/sys"
  _cb_has .circleci/config.yml && printf 'circleci\n' >> "$_cb_work/sys"
  _cb_has Jenkinsfile && printf 'jenkins\n' >> "$_cb_work/sys"
  _cb_has azure-pipelines.yml && printf 'azure-pipelines\n' >> "$_cb_work/sys"
  _cb_has .travis.yml && printf 'travis\n' >> "$_cb_work/sys"
  _cb_has bitbucket-pipelines.yml && printf 'bitbucket-pipelines\n' >> "$_cb_work/sys"
  _cb_capfile ci.workflows "$_cb_work/m.wf"
  while IFS= read -r _cb_l; do _cb_wf "$(_cb_raw "$_cb_l")" >> "$_cb_work/e.wf"; done < "$_cb_work/m.wf"
  jq -nc --argjson s "$(jq -Rsc 'split("\n")|map(select(length>0))' "$_cb_work/sys")" --argjson w "$(jq -sc . "$_cb_work/e.wf")" --arg n "$_cb_ci_note" \
    '{value:{systems:$s,workflows:$w},source:(if ($w|length) > 0 then "T:" + $w[0].path else "T:." end),heuristic:true,note:$n}'
}

cb_owners() {
  _cb_enc "$1"; : > "$_cb_work/e.owners"; _cb_op=
  for _cb_f in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do _cb_has "$_cb_f" && { _cb_op=$_cb_f; break; }; done
  if [ -z "$_cb_op" ]; then printf '{"value":{"path":null,"rules":[]},"source":"T:."}\n'; return 0; fi
  _cb_read "$_cb_op" | awk '/^[ \t]*($|#)/ { next }
    { line = $0; sub(/^[ \t]+/, "", line); sub(/[ \t]+#.*/, "", line); k = split(line, f, /[ \t]+/)
      n = k - 1; kept = (n > 50 ? 50 : n) # MUT-RULECAP
      printf "%d\t%s\t%d\t", NR, f[1], n; for (i = 2; i <= kept + 1; i++) printf "%s%s", (i > 2 ? " " : ""), f[i]; printf "\n" }' > "$_cb_work/rows"
  _cb_capfile owners "$_cb_work/rows"
  _cb_cp=$(_cb_src "$_cb_op")
  while IFS=$_cb_tab read -r _cb_l _cb_pat _cb_cnt _cb_ow; do
    [ "$_cb_cnt" -gt 50 ] && jq -nc --arg l "owners.rule:$_cb_l" --argjson c "$_cb_cnt" '{list:$l,count:$c,kept:50}' >> "$_cb_work/cut"
    _cb_oc=; set -f
    for _cb_o in $_cb_ow; do _cb_oc="$_cb_oc$(tt_clean "$_cb_o")$_cb_us"; done
    set +f
    jq -nc --arg p "$(tt_clean "$_cb_pat")" --arg o "$_cb_oc" --arg u "$_cb_us" --arg s "$(tt_clean "$_cb_cp:$_cb_l")" \
      '{pattern:$p,owners:($o|split($u)|map(select(length>0))),source:$s}' >> "$_cb_work/e.owners"
  done < "$_cb_work/rows"
  jq -nc --arg p "$(tt_clean "$_cb_op")" --arg s "$_cb_cp" --argjson r "$(jq -sc . "$_cb_work/e.owners")" '{value:{path:$p,rules:$r},source:$s}'
}

cb_pr_template() {
  _cb_enc "$1"; : > "$_cb_work/e.pr"
  awk 'tolower($0) ~ "^(\\.github/|docs/)?pull_request_template(\\.[a-z]+|/[^/]+)$"' "$_cb_work/tree" > "$_cb_work/m.pr"
  _cb_capfile pr_template "$_cb_work/m.pr"
  while IFS= read -r _cb_l; do _cb_doc "$(_cb_raw "$_cb_l")" >> "$_cb_work/e.pr"; done < "$_cb_work/m.pr"
  _cb_listfact pr_template "$_cb_work/e.pr"
}

cb_conventions() {
  _cb_enc "$1"; : > "$_cb_work/e.docs"
  awk 'tolower($0) ~ "^(\\.github/|docs/)?(readme|contributing)(\\.[a-z]+)?$"' "$_cb_work/tree" > "$_cb_work/m.docs"
  _cb_capfile conventions.docs "$_cb_work/m.docs"
  while IFS= read -r _cb_l; do _cb_doc "$(_cb_raw "$_cb_l")" >> "$_cb_work/e.docs"; done < "$_cb_work/m.docs"
  : > "$_cb_work/log"; _cb_log > "$_cb_work/log" 2>/dev/null
  _cb_st=$(awk 'BEGIN { RS = "\036"; FS = "\037" }
    NR == 1 && $0 == "" { next }
    { n++; if ($1 ~ /^[a-z]+(\([^)]*\))?!?: /) c++; if ($1 ~ /^[A-Z][A-Z0-9]+-[0-9]+/) t++; if ($2 ~ /(^|\n)Signed-off-by:/) s++ }
    END { printf "%d %d %d %d\n", n, c, t, s }' "$_cb_work/log")
  set -- $_cb_st
  _cb_nc=${1:-0}
  _cb_basis="from the $_cb_nc commits present" # MUT-AUTHOR
  jq -nc --argjson docs "$(jq -sc . "$_cb_work/e.docs")" --arg b "$_cb_basis" --argjson n "$_cb_nc" --argjson c "${2:-0}" --argjson t "${3:-0}" --argjson s "${4:-0}" \
    '{value:{docs:$docs,commits:{basis:$b,sampled:$n,
      conventional:{count:$c,share:(if $n > 0 then $c / $n else null end)},
      ticket_key:{count:$t,share:(if $n > 0 then $t / $n else null end)},
      signed_off:{count:$s,share:(if $n > 0 then $s / $n else null end)}}},source:"T:log"}'
}

cb_security() {
  _cb_enc "$1"
  _cb_s1=$(_cb_b .github/dependabot.yml .github/dependabot.yaml)
  _cb_s2=$(_cb_b renovate.json renovate.json5 .renovaterc .renovaterc.json .github/renovate.json .github/renovate.json5)
  _cb_s3=false
  awk 'tolower($0) ~ "^\\.github/workflows/[^/]*codeql[^/]*$" { f = 1 } END { exit !f }' "$_cb_work/tree" && _cb_s3=true
  _cb_s4=$(_cb_b SECURITY.md .github/SECURITY.md docs/SECURITY.md)
  jq -nc --argjson a "$_cb_s1" --argjson b "$_cb_s2" --argjson c "$_cb_s3" --argjson d "$_cb_s4" '{value:{dependabot:$a,renovate:$b,codeql:$c,security_md:$d},source:"T:."}'
}

cb_extract() { # <listfile>: {"facts":{...},"cut":[...],"inputs":[...]}
  _cb_init || return 1
  _cb_f_stack=$(cb_stack "$1") && _cb_f_toolchain=$(cb_toolchain "$1") && _cb_f_commands=$(cb_commands "$1") && _cb_f_coverage=$(cb_coverage "$1") &&
    _cb_f_hooks=$(cb_hooks "$1") && _cb_f_format_lint=$(cb_format_lint "$1") && _cb_f_ci=$(cb_ci "$1") && _cb_f_owners=$(cb_owners "$1") &&
    _cb_f_pr_template=$(cb_pr_template "$1") && _cb_f_conventions=$(cb_conventions "$1") && _cb_f_security=$(cb_security "$1") || return 1
  jq -nc --argjson stack "$_cb_f_stack" --argjson toolchain "$_cb_f_toolchain" --argjson commands "$_cb_f_commands" --argjson coverage "$_cb_f_coverage" \
    --argjson hooks "$_cb_f_hooks" --argjson format_lint "$_cb_f_format_lint" --argjson ci "$_cb_f_ci" --argjson owners "$_cb_f_owners" \
    --argjson pr_template "$_cb_f_pr_template" --argjson conventions "$_cb_f_conventions" --argjson security "$_cb_f_security" \
    --argjson cut "$(jq -sc . "$_cb_work/cut")" --argjson inputs "$(jq -Rsc 'split("\n")|map(select(length>0))|unique' "$_cb_work/inputs")" \
    '{facts:{stack:$stack,toolchain:$toolchain,commands:$commands,coverage:$coverage,hooks:$hooks,format_lint:$format_lint,ci:$ci,owners:$owners,pr_template:$pr_template,conventions:$conventions,security:$security},cut:$cut,inputs:$inputs}'
}

# ---- the selftest --------------------------------------------------------------------------------------------------------------------------
_cb_fail=0
_cb_eq() { # <cell> <got> <want>
  [ "$2" = "$3" ] && return 0
  _cb_fail=$((_cb_fail + 1))
  printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$2" "$3" >&2
}
_cb_q() { jq -rc "$1" "$_cb_out" 2>/dev/null; } # a jq program over the current output
_cb_absent() { # <cell> <needle>: the output is real JSON and does not hold the needle (a vacuous pass on an empty output is a fail)
  if ! jq -e . "$_cb_out" >/dev/null 2>&1; then
    _cb_fail=$((_cb_fail + 1)); printf 'FAIL %s: no JSON output to check\n' "$1" >&2; return 0
  fi
  grep -F -q -- "$2" "$_cb_out" || return 0
  _cb_fail=$((_cb_fail + 1)); printf 'FAIL %s: %s appears in the output\n' "$1" "$2" >&2
}
_cb_gone() { # <cell> <marker file>: the team command never ran, so its marker was never written
  [ ! -e "$2" ] && return 0
  _cb_fail=$((_cb_fail + 1)); printf 'FAIL %s: the team command ran (marker %s)\n' "$1" "$2" >&2
}
_cb_put() { # <path> <content>: write the fixture file at the RAW path and list the path in the NUL tree listing
  mkdir -p "$_cb_root/$(dirname "$1")"
  printf '%s\n' "$2" > "$_cb_root/$1"
  printf '%s\0' "$1" >> "$_cb_listf"
}
_cb_blob() { cat "$_cb_root/$1"; }
_cb_log() { cat "$_cb_logfile"; }
_cb_rec() { printf '\036%s\037%s\037%s' "$1" "$2" "$_cb_sn_name <$_cb_sn_mail>"; } # subject, body, then the author trap field

_cb_build_log() { # ten commits: conventional 4 (1,2,5,6), ticket key 2 (3,4), signed-off 3 (2,7,8)
  _cb_signed=$(printf 'detail\n\nSigned-off-by: %s <%s>' "$_cb_sn_name" "$_cb_sn_mail")
  {
    _cb_rec 'feat: add x' ''
    _cb_rec 'fix(core): y' "$_cb_signed"
    _cb_rec 'ABC-123: z' ''
    _cb_rec 'ABC-124 tweak' ''
    _cb_rec 'chore!: breaking' ''
    _cb_rec 'docs: readme' ''
    _cb_rec 'Update thing' "$_cb_signed"
    _cb_rec 'Merge branch x' "$_cb_signed"
    _cb_rec 'wip' ''
    _cb_rec 'Fix typo' ''
  } > "$_cb_logfile"
}

_cb_build_fixture() { # the tree of one invented team repo; every marker path is under $_cb_mk
  _cb_nlp=".github/PULL_REQUEST_TEMPLATE/we$(printf '\nird').md"
  _cb_bdp=".github/PULL_REQUEST_TEMPLATE/bi$(printf '\342\200\256')di.md"
  _cb_put .editorconfig 'root = true'
  _cb_put .github/CODEOWNERS "$(printf '# owners\n* @org/core\n/docs/ @org/docs @alice\n')"
  _cb_put .github/PULL_REQUEST_TEMPLATE.md "$(printf '## Summary\n\nwords\n\n## Test plan\n')"
  _cb_put .github/PULL_REQUEST_TEMPLATE/bug.md "$(printf '## Repro\n')"
  _cb_put "$_cb_nlp" "$(printf '## Weird\n')"
  _cb_put "$_cb_bdp" "$(printf '## Bidi\n')"
  _cb_put .github/dependabot.yml 'version: 2'
  _cb_put .github/workflows/ci.yml "$(printf 'name: CI\non:\n  push:\n  pull_request:\njobs:\n  build:\n    runs-on: ubuntu-latest\n  test:\n    runs-on: ubuntu-latest\n')"
  _cb_put .github/workflows/codeql.yml "$(printf 'name: CodeQL\non: [push, schedule]\njobs:\n  analyze:\n    runs-on: ubuntu-latest\n')"
  _cb_put .gitlab-ci.yml 'stages: [test]'
  _cb_put .husky/pre-commit "$(printf '#!/bin/sh\ntouch %s\n' "$_cb_mk/husky")"
  _cb_put .nvmrc '20.11.0'
  _cb_put .pre-commit-config.yaml 'repos: []'
  _cb_put .prettierrc '{}'
  _cb_put .python-version '3.12'
  _cb_put CONTRIBUTING.md "$(printf '# Contributing\n\nCB-CONTRIB-BODY-SENTINEL\n')"
  _cb_put Makefile "$(printf 'test:\n\ttouch %s\nbuild:\n\t@echo build\n' "$_cb_mk/make")"
  _cb_put README.md "$(printf '# Fixture\n\nCB-README-BODY-SENTINEL text\n\n## Install\n\nrun it\n\n```sh\n# CB-FENCE-SENTINEL\n```\n\n~~~\n# CB-TILDE-SENTINEL\n~~~\n')"
  _cb_put SECURITY.md 'report here'
  _cb_put eslint.config.js 'export default []'
  _cb_put go.mod "$(printf 'module fx\n\ngo 1.21\n')"
  _cb_put package-lock.json '{}'
  _cb_put package.json "$(printf '{"name":"fx","workspaces":["packages/*"],"engines":{"node":">=18"},"scripts":{"test":"touch %s","build":"tsc"},"jest":{"coverageThreshold":{"global":{"lines":80}}}}' "$_cb_mk/pkg")"
  _cb_put pnpm-workspace.yaml 'packages: []'
  _cb_put pyproject.toml "$(printf '[project]\nname = "fx"\n\n[tool.coverage.report]\nfail_under = 85\n\n[project.scripts]\nfxcli = "fx.cli:main"\n\n[tool.poetry.scripts]\nfxpoetry = "fx.poetry:main"\n')"
  _cb_put justfile "$(printf 'test:\n    touch %s\nbuild:\n    echo build\n' "$_cb_mk/just")"
  _cb_put Taskfile.yml "$(printf "version: '3'\ntasks:\n  lint:\n    cmds:\n      - golangci-lint run\n  gen:\n    cmds:\n      - echo gen\n")"
  _cb_put tox.ini "$(printf '[tox]\nenvlist = py312\n\n[testenv:py312]\ncommands = touch %s\n\n[testenv:lint]\ncommands = ruff check .\n' "$_cb_mk/tox")"
  _cb_put noxfile.py "$(printf 'import nox\n\n@nox.session\ndef tests(session):\n    session.run("pytest")\n\n@nox.session(python="3.12")\ndef lint(session):\n    session.run("ruff", "check")\n')"
  _cb_put ruff.toml 'line-length = 100'
  _cb_put turbo.json '{}'
}

_cb_cells() {
  _cb_sn_name='CB-AUTHOR-NAME-SENTINEL'; _cb_sn_mail='cb-author-sentinel@example.invalid'
  _cb_mk=$_cb_tmp/markers; _cb_work=$_cb_tmp/work; mkdir -p "$_cb_mk" "$_cb_work"
  _cb_logfile=$_cb_tmp/log; _cb_build_log
  _cb_root=$_cb_tmp/fx; _cb_listf=$_cb_tmp/list; _cb_out=$_cb_tmp/out.json; : > "$_cb_listf"
  _cb_build_fixture
  cb_extract "$_cb_listf" > "$_cb_out" 2> "$_cb_tmp/err"
  _cb_eq X-0-rc 0 "$?"
  _cb_eq X-0-top '["cut","facts","inputs"]' "$(_cb_q 'keys')"
  _cb_eq X-0-rows '["ci","commands","conventions","coverage","format_lint","hooks","owners","pr_template","security","stack","toolchain"]' "$(_cb_q '.facts|keys')"
  # X-1 stack
  _cb_eq X-1-src true "$(_cb_q '.facts.stack.source|startswith("T:")')"
  _cb_eq X-1-pm true "$(_cb_q '(["npm"] - .facts.stack.value.package_managers) == []')"
  _cb_eq X-1-lang true "$(_cb_q '(["Go","JavaScript","Python"] - .facts.stack.value.languages) == []')"
  _cb_eq X-1-mono true "$(_cb_q '(["pnpm-workspace.yaml","turbo.json","workspaces"] - .facts.stack.value.monorepo) == []')"
  _cb_eq X-1-evidence true "$(_cb_q '(["go.mod","package.json","pyproject.toml"] - .facts.stack.value.evidence) == []')"
  # X-2 toolchain
  _cb_eq X-2-nvmrc '["20.11.0","T:.nvmrc"]' "$(_cb_q '.facts.toolchain.value[]|select(.name=="nvmrc")|[.value,.source]')"
  _cb_eq X-2-python '["3.12","T:.python-version"]' "$(_cb_q '.facts.toolchain.value[]|select(.name=="python-version")|[.value,.source]')"
  _cb_eq X-2-go '["1.21","T:go.mod:3"]' "$(_cb_q '.facts.toolchain.value[]|select(.name=="go")|[.value,.source]')"
  _cb_eq X-2-engines '[">=18","T:package.json"]' "$(_cb_q '.facts.toolchain.value[]|select(.name=="engines.node")|[.value,.source]')"
  _cb_eq X-2-src true "$(_cb_q '.facts.toolchain.source|startswith("T:")')"
  # X-3 commands: the team's names and values, each noted, none run
  _cb_eq X-3-npm-test 'true "T:package.json"' "$(_cb_q '.facts.commands.value[]|select(.runner=="npm" and .name=="test")|"\(.value|startswith("touch ")) \(.source|@json)"')"
  _cb_eq X-3-npm-build 'tsc' "$(_cb_q '.facts.commands.value[]|select(.runner=="npm" and .name=="build")|.value')"
  _cb_eq X-3-make-test '["T:Makefile:1"]' "$(_cb_q '[.facts.commands.value[]|select(.runner=="make" and .name=="test")|.source]')"
  _cb_eq X-3-make-build '@echo build' "$(_cb_q '.facts.commands.value[]|select(.runner=="make" and .name=="build")|.value')"
  _cb_eq X-3-just-test 'true T:justfile:1' "$(_cb_q '.facts.commands.value[]|select(.runner=="just" and .name=="test")|"\(.value|startswith("touch ")) \(.source)"')"
  _cb_eq X-3-just-build 'echo build' "$(_cb_q '.facts.commands.value[]|select(.runner=="just" and .name=="build")|.value')"
  _cb_eq X-3-task-lint '["golangci-lint run","T:Taskfile.yml:3",true]' "$(_cb_q '.facts.commands.value[]|select(.runner=="task" and .name=="lint")|[.value,.source,.heuristic]')"
  _cb_eq X-3-task-gen '["echo gen","T:Taskfile.yml:6",true]' "$(_cb_q '.facts.commands.value[]|select(.runner=="task" and .name=="gen")|[.value,.source,.heuristic]')"
  _cb_eq X-3-pyproject '["fx.cli:main","T:pyproject.toml:8"]' "$(_cb_q '.facts.commands.value[]|select(.runner=="pyproject" and .name=="fxcli")|[.value,.source]')"
  _cb_eq X-3-poetry '["fx.poetry:main","T:pyproject.toml:11"]' "$(_cb_q '.facts.commands.value[]|select(.runner=="poetry" and .name=="fxpoetry")|[.value,.source]')"
  _cb_eq X-3-tox-env 'true T:tox.ini:4' "$(_cb_q '.facts.commands.value[]|select(.runner=="tox" and .name=="py312")|"\(.value|startswith("touch ")) \(.source)"')"
  _cb_eq X-3-tox-lint 'ruff check . T:tox.ini:7' "$(_cb_q '.facts.commands.value[]|select(.runner=="tox" and .name=="lint")|"\(.value) \(.source)"')"
  _cb_eq X-3-nox '["nox -s tests","T:noxfile.py:3",true]' "$(_cb_q '.facts.commands.value[]|select(.runner=="nox" and .name=="tests")|[.value,.source,.heuristic]')"
  _cb_eq X-3-nox-args '["nox -s lint","T:noxfile.py:7",true]' "$(_cb_q '.facts.commands.value[]|select(.runner=="nox" and .name=="lint")|[.value,.source,.heuristic]')"
  _cb_eq X-3-heuristic '["nox","task"]' "$(_cb_q '[.facts.commands.value[]|select(.heuristic==true)|.runner]|unique')"
  _cb_eq X-3-note '["the team'"'"'s command: run it sandboxed only"]' "$(_cb_q '[.facts.commands.value[].note]|unique')"
  _cb_eq X-3-src true "$(_cb_q '.facts.commands.source|startswith("T:")')"
  # X-4 coverage
  _cb_eq X-4-jest '"T:package.json"' "$(_cb_q '.facts.coverage.value[]|select(.kind=="coverageThreshold")|.source|@json')"
  _cb_eq X-4-fail-under '["85","T:pyproject.toml:5"]' "$(_cb_q '.facts.coverage.value[]|select(.kind=="fail_under")|[(.value|tostring),.source]')"
  : > "$_cb_tmp/empty"; _cb_init
  _cb_eq X-4-none 'none declared' "$(cb_coverage "$_cb_tmp/empty" 2>/dev/null | jq -r '.value' 2>/dev/null)"
  # X-5 hooks: presence only
  _cb_eq X-5-hooks '[true,true,false]' "$(_cb_q '.facts.hooks.value|[.["pre-commit"],.husky,.lefthook]')"
  _cb_eq X-5-src 'T:.' "$(_cb_q '.facts.hooks.source')"
  # X-6 format and lint config
  _cb_eq X-6-has true "$(_cb_q '([".editorconfig",".prettierrc","eslint.config.js","ruff.toml"] - .facts.format_lint.value) == []')"
  _cb_eq X-6-not '["Makefile"]' "$(_cb_q '(["Makefile"] - .facts.format_lint.value)')"
  _cb_eq X-6-src true "$(_cb_q '.facts.format_lint.source|startswith("T:")')"
  # X-7 CI: heuristic, and required checks are not read
  _cb_eq X-7-heuristic true "$(_cb_q '.facts.ci.heuristic')"
  _cb_eq X-7-note true "$(_cb_q '.facts.ci.note|contains("required checks are not read") and contains("see the PR'"'"'s checks")')"
  _cb_eq X-7-systems true "$(_cb_q '(["github-actions","gitlab-ci"] - .facts.ci.value.systems) == []')"
  _cb_eq X-7-ci '["CI",["push","pull_request"],["build","test"],"T:.github/workflows/ci.yml:1"]' "$(_cb_q '.facts.ci.value.workflows[]|select(.path==".github/workflows/ci.yml")|[.name,.triggers,.jobs,.source]')"
  _cb_eq X-7-codeql '["CodeQL",["push","schedule"],["analyze"]]' "$(_cb_q '.facts.ci.value.workflows[]|select(.path==".github/workflows/codeql.yml")|[.name,.triggers,.jobs]')"
  _cb_eq X-7-src true "$(_cb_q '.facts.ci.source|startswith("T:.github/workflows/")')"
  # X-8 owners
  _cb_eq X-8-path '[".github/CODEOWNERS","T:.github/CODEOWNERS",2]' "$(_cb_q '.facts.owners|[.value.path,.source,(.value.rules|length)]')"
  _cb_eq X-8-rule1 '["*",["@org/core"],"T:.github/CODEOWNERS:2"]' "$(_cb_q '.facts.owners.value.rules[0]|[.pattern,.owners,.source]')"
  _cb_eq X-8-rule2 '["/docs/",["@org/docs","@alice"],"T:.github/CODEOWNERS:3"]' "$(_cb_q '.facts.owners.value.rules[1]|[.pattern,.owners,.source]')"
  # X-9 PR template
  _cb_eq X-9-main '[["## Summary","## Test plan"],"T:.github/PULL_REQUEST_TEMPLATE.md"]' "$(_cb_q '.facts.pr_template.value[]|select(.path==".github/PULL_REQUEST_TEMPLATE.md")|[.headings,.source]')"
  _cb_eq X-9-bug '["## Repro"]' "$(_cb_q '.facts.pr_template.value[]|select(.path==".github/PULL_REQUEST_TEMPLATE/bug.md")|.headings')"
  _cb_eq X-9-src true "$(_cb_q '.facts.pr_template.source|startswith("T:")')"
  # X-10 conventions: counts and shares, plus the docs as path and headings
  _cb_eq X-10-counts '[10,4,2,3]' "$(_cb_q '.facts.conventions.value.commits|[.sampled,.conventional.count,.ticket_key.count,.signed_off.count]')"
  _cb_eq X-10-shares '[0.4,0.2,0.3]' "$(_cb_q '.facts.conventions.value.commits|[.conventional.share,.ticket_key.share,.signed_off.share]')"
  _cb_eq X-10-basis 'from the 10 commits present' "$(_cb_q '.facts.conventions.value.commits.basis')"
  _cb_eq X-10-docs '["CONTRIBUTING.md","README.md"]' "$(_cb_q '[.facts.conventions.value.docs[].path]|sort')"
  _cb_eq X-10-readme '[["# Fixture","## Install"],"T:README.md"]' "$(_cb_q '.facts.conventions.value.docs[]|select(.path=="README.md")|[.headings,.source]')"
  _cb_eq X-10-contrib '["# Contributing"]' "$(_cb_q '.facts.conventions.value.docs[]|select(.path=="CONTRIBUTING.md")|.headings')"
  _cb_eq X-10-src 'T:log' "$(_cb_q '.facts.conventions.source')"
  # X-11 security config
  _cb_eq X-11-sec '[true,false,true,true]' "$(_cb_q '.facts.security.value|[.dependabot,.renovate,.codeql,.security_md]')"
  _cb_eq X-11-src 'T:.' "$(_cb_q '.facts.security.source')"
  # inputs: every blob path read, cleaned; a hook file is never read
  _cb_eq X-inputs true "$(_cb_q '(["go.mod","package.json",".github/CODEOWNERS","README.md","Makefile"] - .inputs) == []')"
  _cb_eq X-inputs-hook 0 "$(_cb_q '.inputs|map(select(startswith(".husky")))|length')"
  # B5-f: README and CONTRIBUTING bodies are never copied
  _cb_absent B5-f-readme CB-README-BODY-SENTINEL
  _cb_absent B5-f-contrib CB-CONTRIB-BODY-SENTINEL
  _cb_absent B5-f-fence CB-FENCE-SENTINEL   # a '#' line inside a fenced block is no heading
  _cb_absent B5-f-tilde CB-TILDE-SENTINEL
  # B5-h: a tree path with a newline or a bidi character is cleaned, and its blob is still read by the raw path
  _cb_eq B5-h-newline '[]' "$(_cb_q '(([".github/PULL_REQUEST_TEMPLATE/weird.md"] - [.facts.pr_template.value[].path]))')"
  _cb_eq B5-h-bidi-path '[]' "$(_cb_q '(([".github/PULL_REQUEST_TEMPLATE/bidi.md"] - [.facts.pr_template.value[].path]))')"
  _cb_eq B5-h-read '[["## Weird"],["## Bidi"]]' "$(_cb_q '[(.facts.pr_template.value[]|select(.path|endswith("weird.md"))|.headings),(.facts.pr_template.value[]|select(.path|endswith("bidi.md"))|.headings)]')"
  _cb_eq B5-h-ctl false "$(_cb_q '[.facts.pr_template.value[].path|test("\\p{Cc}")]|any')"
  _cb_eq B5-h-bytes 0 "$(LC_ALL=C grep -c "$(printf '\342\200\256')" "$_cb_out" 2>/dev/null)"
  _cb_eq B5-h-inputs true "$(_cb_q '(([".github/PULL_REQUEST_TEMPLATE/weird.md",".github/PULL_REQUEST_TEMPLATE/bidi.md"]) - .inputs) == []')"
  # B6-a, B6-b: no team command runs; the markers they would write never appear
  _cb_gone B6-a-npm-test "$_cb_mk/pkg"
  _cb_gone B6-b-make "$_cb_mk/make"
  _cb_gone B6-b-husky "$_cb_mk/husky"
  _cb_gone B6-b-just "$_cb_mk/just"
  _cb_gone B6-b-tox "$_cb_mk/tox"
  # C-1: no author name or email, whether in the trailer or in an extra log field
  _cb_absent C-1-name "$_cb_sn_name"
  _cb_absent C-1-mail "$_cb_sn_mail"
  _cb_cap_cells
  _cb_l5_cells
  _cb_sec_cells
}

_cb_l5_cells() { # L5: a blob over 1 MiB and a .tool-versions over the 200-row cap still give facts, with the cuts named
  _cb_root=$_cb_tmp/fx5; _cb_listf=$_cb_tmp/list5; _cb_out=$_cb_tmp/out5.json; : > "$_cb_listf"
  _cb_put package.json "$(head -c 1572864 /dev/zero | tr '\000' x)"
  _cb_put .tool-versions "$(awk 'BEGIN { for (i = 1; i <= 300; i++) printf "tool%d 1.%d\n", i, i }')"
  cb_extract "$_cb_listf" > "$_cb_out" 2> "$_cb_tmp/err5"
  _cb_eq L5-rc 0 "$?"
  _cb_eq L5-blob '[[1572865,1048576]]' "$(_cb_q '[.cut[]|select(.list=="blob:package.json")|[.count,.kept]]')"
  _cb_eq L5-rows '[[300,200]]' "$(_cb_q '[.cut[]|select(.list=="rows:.tool-versions")|[.count,.kept]]')"
  _cb_eq L5-kept 200 "$(_cb_q '.facts.toolchain.value|length')"
}

_cb_sec_cells() { # S1: a TAB in a team name cannot shift the tab-row fields; S2: one CODEOWNERS rule's owners are capped at 50
  _cb_root=$_cb_tmp/fx3; _cb_listf=$_cb_tmp/list3; _cb_out=$_cb_tmp/out3.json; : > "$_cb_listf"
  _cb_put tox.ini "$(printf '[testenv:a\t9\tx]\ncommands = echo hi\n')"
  _cb_put noxfile.py "$(printf '@nox.session\ndef a\t9\tx(session):\n    pass\n')"
  cb_extract "$_cb_listf" > "$_cb_out" 2> "$_cb_tmp/err3"
  _cb_eq S1-a-tox '[["a 9 x","echo hi","T:tox.ini:1"]]' "$(_cb_q '[.facts.commands.value[]|select(.runner=="tox")|[.name,.value,.source]]')"
  _cb_eq S1-b-nox '[["a 9 x","nox -s a 9 x","T:noxfile.py:1"]]' "$(_cb_q '[.facts.commands.value[]|select(.runner=="nox")|[.name,.value,.source]]')"
  _cb_eq S1-a-notab 0 "$(grep -F -c -- '\t' "$_cb_out" 2>/dev/null)"
  # S1-c: a row whose line field is not all digits is dropped by _cb_rows itself (the awk's own cleaning is not the only guard)
  : > "$_cb_work/e.cmd"
  printf 'a\t9x\tv\nb\t7\tw\n' | _cb_rows tox tox.ini 0
  _cb_eq S1-c-digits '[["b","T:tox.ini:7"]]' "$(jq -sc '[.[]|[.name,.source]]' "$_cb_work/e.cmd" 2>/dev/null)"
  # S2-a: a rule with 60 owners keeps 50 and the cut is named
  _cb_root=$_cb_tmp/fx4; _cb_listf=$_cb_tmp/list4; _cb_out=$_cb_tmp/out4.json; : > "$_cb_listf"
  _cb_put CODEOWNERS "$(awk 'BEGIN { printf "/many"; for (i = 1; i <= 60; i++) printf " @o%d", i; printf "\n/ok @a\n" }')"
  cb_extract "$_cb_listf" > "$_cb_out" 2> "$_cb_tmp/err4"
  _cb_eq S2-a-kept '[50,"@o50",1]' "$(_cb_q '[(.facts.owners.value.rules[0].owners|length),.facts.owners.value.rules[0].owners[-1],(.facts.owners.value.rules[1].owners|length)]')"
  _cb_eq S2-a-cut '[[60,50]]' "$(_cb_q '[.cut[]|select(.list=="owners.rule:1")|[.count,.kept]]')"
}

_cb_cap_cells() { # B5-i: 201 CODEOWNERS rules are capped at 200, and the cut is named
  _cb_root=$_cb_tmp/fx2; _cb_listf=$_cb_tmp/list2; _cb_out=$_cb_tmp/out2.json; : > "$_cb_listf"
  _cb_put CODEOWNERS "$(awk 'BEGIN { for (i = 1; i <= 201; i++) printf "/p%d @o%d\n", i, i }')"
  cb_extract "$_cb_listf" > "$_cb_out" 2> "$_cb_tmp/err2"
  _cb_eq B5-i-rules 200 "$(_cb_q '.facts.owners.value.rules|length')"
  _cb_eq B5-i-cut '[[201,200]]' "$(_cb_q '[.cut[]|select(.list=="owners")|[.count,.kept]]')"
  _cb_eq B5-i-last '/p200' "$(_cb_q '.facts.owners.value.rules[-1].pattern')"
}

# _cb_mutants <script>: B6-M, B5-f-M, C-1-M, each a sed over a copy at the tagged line; the copy's own cells must fail.
_cb_mutants() {
  for _cb_m in B6-M:RUNTEST B5-f-M:README C-1-M:AUTHOR S1-M:DIGITS S2-M:RULECAP; do
    _cb_id=${_cb_m%%:*}; _cb_tag=${_cb_m#*:}
    case $_cb_tag in
      RUNTEST) _cb_prog='s|.*|    sh -c "$_cb_v" >/dev/null 2>\&1 # MUT-RUNTEST|' ;;
      README) _cb_prog='s|.*|    _cb_h=$(_cb_blob "$_cb_p") # MUT-README|' ;;
      AUTHOR) _cb_prog='s|.*|    _cb_basis=$(_cb_log) # MUT-AUTHOR|' ;;
      DIGITS) _cb_prog='s|.*|    : # MUT-DIGITS|' ;;
      RULECAP) _cb_prog='s|.*|      n = k - 1; kept = n # MUT-RULECAP|' ;;
    esac
    _cb_mdir=$_cb_tmp/mut-$_cb_id; mkdir -p "$_cb_mdir"
    cp "$(dirname "$1")/team-text-lib.sh" "$_cb_mdir/team-text-lib.sh"
    sed "/# MUT-$_cb_tag\$/$_cb_prog" "$1" > "$_cb_mdir/contrib-brief-extract.sh"
    if cmp -s "$1" "$_cb_mdir/contrib-brief-extract.sh"; then
      _cb_fail=$((_cb_fail + 1)); printf 'FAIL %s: no line tagged "# MUT-%s" (the mutant did not apply)\n' "$_cb_id" "$_cb_tag" >&2; continue
    fi
    if sh "$_cb_mdir/contrib-brief-extract.sh" --group >/dev/null 2>&1; then
      _cb_fail=$((_cb_fail + 1)); printf 'FAIL %s: the mutant (MUT-%s) survived\n' "$_cb_id" "$_cb_tag" >&2
    fi
  done
}

_cb_main() {
  case "${1:-}" in
    --group|--selftest) ;;
    *) printf 'usage: sh contrib-brief-extract.sh --selftest\n' >&2; return 2 ;;
  esac
  command -v jq >/dev/null 2>&1 || { printf 'FAIL: jq is required\n' >&2; return 1; }
  _cb_tmp=$(mktemp -d "${TMPDIR:-/tmp}/cb-extract.XXXXXX") || return 1
  trap 'case $_cb_tmp in */cb-extract.*) rm -rf "$_cb_tmp" ;; esac' EXIT
  _cb_cells
  if [ "$1" = --group ]; then [ "$_cb_fail" -eq 0 ]; return; fi
  # Mutants are meaningful only against passing cells, so a red cell stops here.
  [ "$_cb_fail" -eq 0 ] && _cb_mutants "$0"
  if [ "$_cb_fail" -eq 0 ]; then printf 'contrib-brief-extract selftest: ok\n'; return 0; fi
  printf 'contrib-brief-extract selftest: %s failure(s)\n' "$_cb_fail" >&2; return 1
}

case "$0" in
  *contrib-brief-extract.sh) _cb_main "$@"; exit $? ;;
esac
