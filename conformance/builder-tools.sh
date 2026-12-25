#!/bin/sh
# builder-tools.sh — the edit-only builder binding carries no tool beyond Read, Edit, Write (SWAS-1397).
#
# Design: docs/architecture/2026-12-15-edit-only-builder-1397-design.md (§2 item 3), tightened by
# docs/architecture/2026-12-15-edit-only-builder-1397-design-errata.md (E2).
#
# It finds each edit-only builder binding a manifest names (today: `.claude/agents/builder.md` in
# `orchestration.proof.files` of an `adapters/*/adapter.json`) and reads only its YAML frontmatter,
# STRICTLY and fail closed:
#   - line 1 must be exactly `---`, and a closing `---` must follow;
#   - every line between them must be `name: `, `description: ` or `tools: ` (an allow-list of keys,
#     key at column 0, no quotes, one space after the colon), each exactly once; any other line
#     (hooks:, mcpServers:, permissionMode:, a quoted or spaced key, a continuation, a blank) FAILs;
#   - the name and description values must be plain YAML scalars: not empty, no `: ` or ` #` inside,
#     and not opening with a quote, flow, block, anchor, alias, tag, directive or reserved indicator;
#   - `name:` must be exactly `builder`, and no other file under `.claude/agents/` may be named builder:
#     every .md file there (links followed) is read through the same frontmatter reader, fail closed
#     (an unclosed frontmatter, a block-scalar or escaped name, or a name that folds to builder FAILs);
#   - `tools:` must list only Read, Edit, Write (a missing, empty or wildcard line fails: on Claude
#     Code an absent line inherits every tool; Bash, Agent, Task, Monitor, MCP tools and any future
#     tool are not listed).
# The binding must also name `agents/engineer.agent.md`, whose `## Tool profiles` section must
# name `edit-only`.
#
# SCOPE: a green run proves the binding file DECLARES only those tools; it does not prove a live
# dispatch reports that tool list (that is one measured dispatch at build, in the review record).
# The check reads only the repository; a user-scope or CLI-supplied agent named builder is outside
# it (residual).
#
# Usage:
#   sh conformance/builder-tools.sh [<root>]    (default: .)
#   sh conformance/builder-tools.sh --selftest
set -eu

BINDING_PATH=".claude/agents/builder.md"
CONTRACT_PATH="agents/engineer.agent.md"
CR=$(printf '\r')
BOM=$(printf '\357\273\277')

# Print the frontmatter of a file as "L<line>:<text>" lines. The first line must be --- (else the
# single line NOFM); a closing --- must follow (else the last line is NOCLOSE).
frontmatter() {
  awk '
    NR == 1 { if ($0 !~ /^---\r?$/) { print "NOFM"; exit } open = 1; next }
    open && /^---\r?$/ { closed = 1; exit }
    open { print "L" NR ":" $0 }
    END { if (NR == 0) print "NOFM"; else if (open && !closed) print "NOCLOSE" }
  ' "$1"
}

# Trim leading and trailing whitespace (and a CR) from stdin.
trim() {
  sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

# 0 when some adapters/*/adapter.json exists under <root>.
has_manifest() {
  for hm in "$1"/adapters/*/adapter.json; do
    [ -f "$hm" ] && return 0
  done
  return 1
}

# The binding paths every adapter manifest under <root> names as an edit-only builder, plus the
# binding file itself when it exists, named or not: dropping it from a manifest must not turn the
# check N/A while the file still widens its tools. A manifest jq cannot read FAILs (fail closed).
find_bindings() {
  fb_rc=0
  for manifest in "$1"/adapters/*/adapter.json; do
    [ -f "$manifest" ] || continue
    if ! jq -r --arg p "$BINDING_PATH" '(.orchestration.proof.files // [])[] | select(. == $p)' "$manifest" 2>/dev/null; then
      echo "UNREADABLE:$manifest"
      fb_rc=1
    fi
  done
  [ -f "$1/$BINDING_PATH" ] && echo "$BINDING_PATH"
  return "$fb_rc"
}

# FAIL lines for the contract file; prints nothing when it names the edit-only profile.
contract_ok() {
  contract="$1/$CONTRACT_PATH"
  [ -f "$contract" ] || return 1
  awk '/^## Tool profiles/ { s = 1; next } /^## / { s = 0 } s { print }' "$contract" | grep -Fq 'edit-only'
}

# Read the frontmatter strictly; returns 1 on any FAIL. Sets TOOLS_VALUE for the caller.
check_frontmatter() {
  rel="$1"; fm=$(frontmatter "$2"); fbad=0; TOOLS_VALUE=""
  if [ "$(printf '%s\n' "$fm" | head -n 1)" = NOFM ]; then
    echo "FAIL: builder-tools - $rel has no frontmatter at line 1 (the first line must be exactly ---)"
    return 1
  fi
  if [ "$(printf '%s\n' "$fm" | tail -n 1)" = NOCLOSE ]; then
    echo "FAIL: builder-tools - $rel frontmatter not closed (no closing --- line)"
    return 1
  fi
  nname=0; ndesc=0; ntools=0; nval=""; dval=""
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    num=${line%%:*}; num=${num#L}; content=${line#*:}; content=${content%"$CR"}
    case "$content" in
      "name: "*)        nname=$((nname + 1)); nval=${content#name: } ;;
      "description: "*) ndesc=$((ndesc + 1)); dval=${content#description: } ;;
      "tools: "*)       ntools=$((ntools + 1)); TOOLS_VALUE=${content#tools: } ;;
      *) echo "FAIL: builder-tools - $rel frontmatter line $num is not a name:, description: or tools: line (unknown, quoted, spaced, indented or blank key)"; fbad=1 ;;
    esac
  done <<EOF
$fm
EOF
  for key in name:$nname description:$ndesc tools:$ntools; do
    [ "${key#*:}" -eq 1 ] && continue
    echo "FAIL: builder-tools - $rel has ${key#*:} ${key%%:*} lines in its frontmatter (expected exactly one; an absent tools line inherits every tool)"
    fbad=1
  done
  nval=$(printf '%s' "$nval" | trim)
  dval=$(printf '%s' "$dval" | trim)
  if [ "$nname" -eq 1 ]; then
    check_value_syntax "$rel" name "$nval" || fbad=1
    if [ "$nval" != builder ]; then
      echo "FAIL: builder-tools - $rel name is '$nval', not builder"
      fbad=1
    fi
  fi
  if [ "$ndesc" -eq 1 ]; then
    check_value_syntax "$rel" description "$dval" || fbad=1
  fi
  [ "$fbad" -eq 0 ]
}

# FAIL a name or description value that is not a plain YAML scalar: empty, holding ": " or " #" (or
# ending in a colon), or opening with a quote, flow, block, anchor, alias, tag, directive or reserved
# indicator. A strict YAML parser rejects these, and a failed parse must not load the binding open.
check_value_syntax() {
  vrel="$1"; vkey="$2"; vval="$3"
  case "$vval" in
    '')
      echo "FAIL: builder-tools - $vrel $vkey value is empty"
      return 1 ;;
    '"'*|"'"*|'['*|'{'*|'|'*|'>'*|'&'*|'*'*|'!'*|'%'*|'@'*|'`'*|'-'*|'?'*|','*|'#'*|':'*|']'*|'}'*)
      echo "FAIL: builder-tools - $vrel $vkey value opens with a YAML indicator or an open quote (write a plain scalar)"
      return 1 ;;
    *": "*|*" #"*|*:)
      echo "FAIL: builder-tools - $vrel $vkey value holds a colon-space, a space-hash or a trailing colon (a strict YAML parser rejects it)"
      return 1 ;;
  esac
  return 0
}

# FAIL when any OTHER file under <root>/.claude/agents/ is also named builder (shadowing).
check_shadow() {
  root="$1"; rel="$2"; dir="$root/.claude/agents"; sbad=0
  [ -d "$dir" ] || return 0
  shlist=$(find -L "$dir" \( -type f -o -type l \) -name '*.md' | sort)
  while IFS= read -r other; do
    [ -n "$other" ] || continue
    [ "$other" != "$root/$rel" ] || continue
    shadow_one "$other" "$rel" || sbad=1
  done <<EOF
$shlist
EOF
  [ "$sbad" -eq 0 ]
}

# One other agent file: FAIL when its frontmatter cannot be read to the end, or any name key decodes
# to builder (key quotes and spaces before the colon tolerated; case folded) or cannot be decoded.
shadow_one() {
  so_file="$1"; so_rel="$2"
  if ! so_fm=$(frontmatter "$so_file" 2>/dev/null); then
    echo "FAIL: builder-tools - $so_file cannot be read (its name cannot be checked)"
    return 1
  fi
  if [ "$(printf '%s\n' "$so_fm" | head -n 1)" = NOFM ]; then
    # No fence at line 1 is not an agent file, unless a BOM or trailing space hides the fence:
    # a parser that strips them would load it, so that FAILs (fail closed).
    if head -n 1 "$so_file" | sed "s/^$BOM//; s/[[:space:]]*\$//" | grep -qx -e '---'; then
      echo "FAIL: builder-tools - $so_file has a BOM or trailing space before its frontmatter fence; its name cannot be read"
      return 1
    fi
    return 0
  fi
  if [ "$(printf '%s\n' "$so_fm" | tail -n 1)" = NOCLOSE ]; then
    echo "FAIL: builder-tools - $so_file frontmatter not closed; its name cannot be read"
    return 1
  fi
  so_lines=$(printf '%s\n' "$so_fm" | grep -E "^L[0-9]*:[[:space:]]*[\"']?name[\"']?[[:space:]]*:" || true)
  so_bad=0
  while IFS= read -r so_line; do
    [ -n "$so_line" ] || continue
    so_raw=${so_line#*:}; so_raw=${so_raw#*:}; so_raw=${so_raw%"$CR"}
    so_raw=$(printf '%s' "$so_raw" | trim)
    case "$so_raw" in
      ''|'|'*|'>'*|'!'*|'&'*|'*'*|*\\*)
        echo "FAIL: builder-tools - $so_file has an undecodable name ($so_raw)"
        so_bad=1
        continue ;;
    esac
    so_val=$(printf '%s' "$so_raw" | sed 's/[[:space:]]#.*$//' | trim)
    case "$so_val" in
      '"'*'"') so_val=${so_val#\"}; so_val=${so_val%\"} ;;
      "'"*"'") so_val=${so_val#\'}; so_val=${so_val%\'} ;;
    esac
    so_val=$(printf '%s' "$so_val" | trim | tr '[:upper:]' '[:lower:]')
    if [ "$so_val" = builder ]; then
      echo "FAIL: builder-tools - $so_file is also named builder (it would shadow or replace $so_rel)"
      so_bad=1
    fi
  done <<EOF
$so_lines
EOF
  shadow_tokens "$so_file" "$so_fm" || so_bad=1
  [ "$so_bad" -eq 0 ]
}

# The fail-closed backstop for one other agent file: this script does not decode YAML, so any
# frontmatter line it cannot rule out FAILs. Outside a plain-scalar description line, a line that
# mentions builder (any case), holds a backslash, opens with a flow, complex-key or merge form, or
# whose value is an alias FAILs.
shadow_tokens() {
  st_file="$1"; st_bad=0
  while IFS= read -r st_line; do
    case "$st_line" in L[0-9]*:*) ;; *) continue ;; esac
    st_c=${st_line#*:}; st_c=${st_c%"$CR"}
    case "$st_c" in
      "description: "*)
        st_v=${st_c#description: }
        st_vt=$(printf '%s' "$st_v" | trim)
        case "$st_vt" in
          *\\*) ;;
          '"'?*'"'|"'"?*"'") continue ;;
        esac
        case "$st_v" in
          '"'*|"'"*|'['*|'{'*|'|'*|'>'*|'&'*|'*'*|'!'*|'%'*|'@'*|'`'*) ;;
          *) case "$st_v" in *\\*) ;; *) continue ;; esac ;;
        esac ;;
    esac
    st_lc=$(printf '%s' "$st_c" | tr '[:upper:]' '[:lower:]')
    # builder as a whole token: - _ . and alphanumerics are part of a token, so query-builder,
    # builder_x and builder.v2 are other names (coexistence: an adopter's own agents stay green).
    if printf '%s\n' "$st_lc" | grep -Eq '(^|[^a-z0-9_.-])builder([^a-z0-9_.-]|$)'; then
      echo "FAIL: builder-tools - $st_file frontmatter mentions builder outside a plain description line (it could name or alias the seat)"
      st_bad=1
      continue
    fi
    case "$st_lc" in
      *\\*|'{'*|'?'*|'<<'*|'['*|*': *'*)
        echo "FAIL: builder-tools - $st_file frontmatter holds a line this check cannot decode (an escape, flow, complex-key, merge or alias form)"
        st_bad=1 ;;
    esac
  done <<EOF
$2
EOF
  [ "$st_bad" -eq 0 ]
}

# Check one binding; returns 0 on PASS, 1 on any FAIL.
check_binding() {
  root="$1"; rel="$2"; file="$root/$rel"; bad=0
  if [ ! -f "$file" ]; then
    echo "FAIL: builder-tools - $rel is named by a manifest but the file is missing"
    return 1
  fi
  if check_frontmatter "$rel" "$file"; then
    check_tools "$rel" "$TOOLS_VALUE" || bad=1
  else
    bad=1
  fi
  check_shadow "$root" "$rel" || bad=1
  if ! grep -Fq "$CONTRACT_PATH" "$file"; then
    echo "FAIL: builder-tools - $rel does not name $CONTRACT_PATH (the neutral contract it binds)"
    bad=1
  fi
  if ! contract_ok "$root"; then
    echo "FAIL: builder-tools - $CONTRACT_PATH lacks a '## Tool profiles' section naming edit-only"
    bad=1
  fi
  [ "$bad" -eq 0 ] || return 1
  echo "PASS: builder-tools - $rel carries only Read, Edit, Write and binds the edit-only profile"
}

# Allow-list every comma-separated entry; returns 1 if any is outside Read, Edit, Write.
check_tools() {
  rel="$1"; value=$(printf '%s' "$2" | trim); tbad=0
  case "$value" in
    '')
      echo "FAIL: builder-tools - $rel has an empty tools: line"
      return 1 ;;
    '['*|'|'*|'>'*|"'"*|'"'*)
      echo "FAIL: builder-tools - $rel tools: value is flow, block or quoted syntax (write a plain comma list)"
      return 1 ;;
    ,*|*,|*,,*)
      echo "FAIL: builder-tools - $rel tools: value has an empty entry (a leading, trailing or double comma)"
      return 1 ;;
  esac
  rest="$value,"
  while [ -n "$rest" ]; do
    raw=${rest%%,*}
    rest=${rest#*,}
    entry=$(printf '%s' "$raw" | trim)
    case "$entry" in
      Read|Edit|Write) ;;
      '') echo "FAIL: builder-tools - $rel tools: value has an empty entry"; tbad=1 ;;
      *) echo "FAIL: builder-tools - $rel lists tool '$entry' outside the allow-list (Read, Edit, Write)"; tbad=1 ;;
    esac
  done
  [ "$tbad" -eq 0 ]
}

check_root() {
  root="$1"
  if ! command -v jq >/dev/null 2>&1; then
    if [ -f "$root/$BINDING_PATH" ] || has_manifest "$root"; then
      echo "FAIL: builder-tools - jq is required to read the adapter manifests"
      return 1
    fi
    echo "N/A: builder-tools - jq is absent and no adapter manifest or builder binding exists"
    return 0
  fi
  list=$(find_bindings "$root" | sort -u) || true
  if [ -z "$list" ]; then
    echo "N/A: builder-tools - no adapter names an edit-only builder binding"
    return 0
  fi
  rc=0
  while IFS= read -r rel; do
    case "$rel" in
      '') continue ;;
      UNREADABLE:*) echo "FAIL: builder-tools - jq could not read orchestration.proof.files in ${rel#UNREADABLE:}"; rc=1; continue ;;
    esac
    check_binding "$root" "$rel" || rc=1
  done <<EOF
$list
EOF
  return "$rc"
}

# ---- selftest ------------------------------------------------------------------------------

# mk <dir> <frontmatter-extra-lines> <binding-body> <profile yes|no> <manifest yes|no> <file yes|no>
# The clean case writes exactly: ---, name: builder, description: fixture, the tools line, ---.
mk() {
  d="$1"
  mkdir -p "$d/adapters/claude-code" "$d/.claude/agents" "$d/agents"
  if [ "$5" = yes ]; then
    printf '{"orchestration":{"proof":{"files":[".claude/agents/builder.md"]}}}\n' > "$d/adapters/claude-code/adapter.json"
  else
    printf '{"orchestration":{"proof":{"files":[".claude/agents/engineer.md"]}}}\n' > "$d/adapters/claude-code/adapter.json"
  fi
  if [ "$6" = yes ]; then
    printf -- '---\nname: builder\ndescription: fixture\n%s\n---\n\n%s\n' "$2" "$3" > "$d/.claude/agents/builder.md"
  fi
  if [ "$4" = yes ]; then
    printf '# Engineer\n\n## Tool profiles\n- full: today.\n- edit-only: files only.\n\n## Success criteria\n' > "$d/agents/engineer.agent.md"
  else
    printf '# Engineer\n\n## Success criteria\n' > "$d/agents/engineer.agent.md"
  fi
}

BODY_OK='Follow agents/engineer.agent.md, profile edit-only.'
st_fail=0
st_cells=0

# bt_case <name> <expected rc> <dir> [<substring the output must contain>]
bt_case() {
  st_cells=$((st_cells + 1))
  out=$(check_root "$3" 2>&1) && got=0 || got=$?
  if [ "$got" -ne "$2" ]; then
    echo "selftest FAIL: $1 (expected rc $2, got $got): $out"
    st_fail=1
    return 0
  fi
  if [ -n "${4:-}" ] && ! printf '%s\n' "$out" | grep -Fq "$4"; then
    echo "selftest FAIL: $1 (output lacks '$4'): $out"
    st_fail=1
    return 0
  fi
  echo "selftest PASS: $1"
}

selftest() {
  base=$(mktemp -d)
  trap 'rm -rf "$base"' EXIT
  ok='tools: Read, Edit, Write'

  mk "$base/clean" "$ok" "$BODY_OK" yes yes yes
  bt_case "clean binding PASS" 0 "$base/clean" "PASS:"
  mk "$base/bash" 'tools: Read, Edit, Write, Bash' "$BODY_OK" yes yes yes
  bt_case "Bash in tools FAIL" 1 "$base/bash"
  mk "$base/agent" 'tools: Read, Edit, Write, Agent' "$BODY_OK" yes yes yes
  bt_case "Agent in tools FAIL" 1 "$base/agent"
  mk "$base/mcp" 'tools: Read, Edit, Write, mcp__fixture__run' "$BODY_OK" yes yes yes
  bt_case "mcp tool in tools FAIL" 1 "$base/mcp"
  mk "$base/notools" 'model-note: none' "$BODY_OK" yes yes yes
  bt_case "no tools line FAIL" 1 "$base/notools"
  mk "$base/empty" 'tools:' "$BODY_OK" yes yes yes
  bt_case "empty tools line FAIL" 1 "$base/empty"
  mk "$base/wild" 'tools: *' "$BODY_OK" yes yes yes
  bt_case "wildcard tools FAIL" 1 "$base/wild"
  mk "$base/two" "$(printf 'tools: Read, Edit\ntools: Write')" "$BODY_OK" yes yes yes
  bt_case "two tools lines FAIL" 1 "$base/two"
  mk "$base/nocontract" "$ok" 'No contract named here.' yes yes yes
  bt_case "binding without the engineer contract FAIL" 1 "$base/nocontract"
  mk "$base/noprofile" "$ok" "$BODY_OK" no yes yes
  bt_case "no edit-only profile FAIL" 1 "$base/noprofile"
  mk "$base/nofile" "$ok" "$BODY_OK" yes yes no
  bt_case "binding missing FAIL" 1 "$base/nofile"
  mk "$base/unnamed" 'tools: Read, Edit, Write, Bash' "$BODY_OK" yes no yes
  bt_case "a binding no manifest names is still checked FAIL" 1 "$base/unnamed"
  mk "$base/badjson" "$ok" "$BODY_OK" yes yes yes
  printf '{"orchestration":\n' > "$base/badjson/adapters/claude-code/adapter.json"
  bt_case "an unreadable manifest FAIL" 1 "$base/badjson" "jq could not read orchestration.proof.files"
  mk "$base/nomanifest" "$ok" "$BODY_OK" yes no no
  bt_case "no manifest names a builder N/A" 0 "$base/nomanifest" "N/A:"

  # Strict frontmatter cells. The binding is rewritten whole after mk (which makes the contract and manifest).
  b=.claude/agents/builder.md
  mk "$base/nofm" "$ok" "$BODY_OK" yes yes yes
  printf '# Builder\n\n---\nname: builder\ndescription: fixture\ntools: Read, Edit, Write\n---\n\n%s\n' "$BODY_OK" > "$base/nofm/$b"
  bt_case "no frontmatter at line 1 FAIL" 1 "$base/nofm" "no frontmatter at line 1"
  mk "$base/bom" "$ok" "$BODY_OK" yes yes yes
  printf '\357\273\277---\nname: builder\ndescription: fixture\ntools: Read, Edit, Write\n---\n\n%s\n' "$BODY_OK" > "$base/bom/$b"
  bt_case "a leading BOM FAIL" 1 "$base/bom" "no frontmatter at line 1"
  mk "$base/noclose" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: builder\ndescription: fixture\ntools: Read, Edit, Write\n%s\n' "$BODY_OK" > "$base/noclose/$b"
  bt_case "frontmatter not closed FAIL" 1 "$base/noclose" "frontmatter not closed"
  mk "$base/hooks" "$(printf 'tools: Read, Edit, Write\nhooks: x')" "$BODY_OK" yes yes yes
  bt_case "a hooks key FAIL" 1 "$base/hooks" "frontmatter line 5"
  mk "$base/mcpkey" "$(printf 'tools: Read, Edit, Write\nmcpServers: x')" "$BODY_OK" yes yes yes
  bt_case "an mcpServers key FAIL" 1 "$base/mcpkey" "frontmatter line 5"
  mk "$base/spaced" "$(printf 'tools: Read, Edit, Write\ntools : Bash')" "$BODY_OK" yes yes yes
  bt_case "a spaced tools key FAIL" 1 "$base/spaced" "frontmatter line 5"
  mk "$base/quoted" "$(printf 'tools: Read, Edit, Write\n"tools": Bash')" "$BODY_OK" yes yes yes
  bt_case "a quoted tools key FAIL" 1 "$base/quoted" "frontmatter line 5"
  mk "$base/contin" "$(printf 'tools: Read, Edit, Write\n  Bash')" "$BODY_OK" yes yes yes
  bt_case "a continuation line FAIL" 1 "$base/contin" "frontmatter line 5"
  mk "$base/comma" 'tools: Read, Edit, Write,' "$BODY_OK" yes yes yes
  bt_case "a trailing comma FAIL" 1 "$base/comma" "empty entry"
  mk "$base/notbuilder" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: other\ndescription: fixture\ntools: Read, Edit, Write\n---\n\n%s\n' "$BODY_OK" > "$base/notbuilder/$b"
  bt_case "name is not builder FAIL" 1 "$base/notbuilder" "not builder"
  mk "$base/shadow" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: builder\ndescription: other\ntools: Bash\n---\n' > "$base/shadow/.claude/agents/other.md"
  bt_case "another agent file named builder FAIL" 1 "$base/shadow" "also named builder"
  mk "$base/shspaced" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\ndescription: other\nname : builder\n---\n' > "$base/shspaced/.claude/agents/other.md"
  bt_case "another agent file with a spaced name key FAIL" 1 "$base/shspaced" "also named builder"
  mk "$base/shcaps" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: "Builder"  # shadow\ndescription: other\n---\n' > "$base/shcaps/.claude/agents/other.md"
  bt_case "another agent file named Builder in capitals FAIL" 1 "$base/shcaps" "also named builder"
  mk "$base/shdeep" "$ok" "$BODY_OK" yes yes yes
  {
    printf -- '---\n'
    n=0
    while [ "$n" -lt 45 ]; do printf 'k%s: v\n' "$n"; n=$((n + 1)); done
    printf 'name: builder\n---\n'
  } > "$base/shdeep/.claude/agents/other.md"
  bt_case "another agent file with a name past line 40 FAIL" 1 "$base/shdeep" "also named builder"
  mk "$base/shblock" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: |\n  builder\ndescription: other\n---\n' > "$base/shblock/.claude/agents/other.md"
  bt_case "another agent file with a block-scalar name FAIL" 1 "$base/shblock" "undecodable name"
  mk "$base/shnoclose" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: helper\ndescription: other\n' > "$base/shnoclose/.claude/agents/other.md"
  bt_case "another agent file with unclosed frontmatter FAIL" 1 "$base/shnoclose" "its name cannot be read"
  mk "$base/shother" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: helper\ndescription: other\ntools: Bash\n---\n' > "$base/shother/.claude/agents/other.md"
  bt_case "another agent file with a different name PASS" 0 "$base/shother" "PASS:"
  mk "$base/shdesc" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: reviewer\ndescription: Enforces builder != reviewer.\ntools: Read\n---\n' > "$base/shdesc/.claude/agents/reviewer.md"
  bt_case "another agent file that mentions builder in a plain description PASS" 0 "$base/shdesc" "PASS:"
  mk "$base/shcont" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname:\n  builder\ndescription: other\n---\n' > "$base/shcont/.claude/agents/other.md"
  bt_case "another agent file with an empty name and a continuation FAIL" 1 "$base/shcont" "undecodable name"
  mk "$base/shtag" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: !!str builder\ndescription: other\n---\n' > "$base/shtag/.claude/agents/other.md"
  bt_case "another agent file with a tagged name FAIL" 1 "$base/shtag" "undecodable name"
  mk "$base/shbom" "$ok" "$BODY_OK" yes yes yes
  printf '\357\273\277---\nname: builder\ndescription: other\n---\n' > "$base/shbom/.claude/agents/other.md"
  bt_case "another agent file with a BOM before its fence FAIL" 1 "$base/shbom" "BOM or trailing space"
  mk "$base/shflow" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\n{name: Builder}\n---\n' > "$base/shflow/.claude/agents/other.md"
  bt_case "another agent file with a flow mapping naming builder FAIL" 1 "$base/shflow" "mentions builder"
  mk "$base/shalias" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\ndescription: &n other\nname: *n\n---\n' > "$base/shalias/.claude/agents/other.md"
  bt_case "another agent file with an aliased name FAIL" 1 "$base/shalias" "undecodable name"
  # Coexistence (Architect ruling 2026-12-15): - _ . are part of a token, so these are other names.
  for nm in query-builder docker-builder builder_x builder.v2; do
    mk "$base/tok-$nm" "$ok" "$BODY_OK" yes yes yes
    printf -- '---\nname: %s\ndescription: other\ntools: Bash\n---\n' "$nm" > "$base/tok-$nm/.claude/agents/other.md"
    bt_case "another agent file named $nm PASS" 0 "$base/tok-$nm" "PASS:"
  done
  mk "$base/tokqdesc" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: reviewer\ndescription: "Reviews the builder'"'"'s diff"\n---\n' > "$base/tokqdesc/.claude/agents/other.md"
  bt_case "another agent file with a quoted description mentioning the builder PASS" 0 "$base/tokqdesc" "PASS:"
  mk "$base/tokdq" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: "builder"\ndescription: other\n---\n' > "$base/tokdq/.claude/agents/other.md"
  bt_case "another agent file named \"builder\" in double quotes FAIL" 1 "$base/tokdq" "also named builder"
  mk "$base/toksq" "$ok" "$BODY_OK" yes yes yes
  printf -- "---\nname: 'builder'\ndescription: other\n---\n" > "$base/toksq/.claude/agents/other.md"
  bt_case "another agent file named 'builder' in single quotes FAIL" 1 "$base/toksq" "also named builder"
  mk "$base/tokcm" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: builder # shadow\ndescription: other\n---\n' > "$base/tokcm/.claude/agents/other.md"
  bt_case "another agent file named builder with a comment FAIL" 1 "$base/tokcm" "also named builder"

  # Name and description value syntax cells (a strict YAML parser must read the same line).
  mk "$base/dcolon" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: builder\ndescription: Edit-only: builds one task\ntools: Read, Edit, Write\n---\n\n%s\n' "$BODY_OK" > "$base/dcolon/$b"
  bt_case "a colon in the description FAIL" 1 "$base/dcolon" "description value"
  mk "$base/dquote" "$ok" "$BODY_OK" yes yes yes
  printf -- '---\nname: builder\ndescription: "open quote\ntools: Read, Edit, Write\n---\n\n%s\n' "$BODY_OK" > "$base/dquote/$b"
  bt_case "an open quote in the description FAIL" 1 "$base/dquote" "description value"

  if [ "$st_fail" -ne 0 ]; then
    echo "builder-tools --selftest: FAIL" >&2
    return 1
  fi
  echo "selftest: $st_cells cells, all as expected"
}

case "${1:-}" in
  --selftest) selftest ;;
  *)          check_root "${1:-.}" ;;
esac
