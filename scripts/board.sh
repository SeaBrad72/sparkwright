#!/bin/sh
# board.sh — the MCP-neutral write port (TBG-BOARD-VERBS, design
# docs/architecture/2026-09-20-tbg-board-verbs-design.md; design of record §4.4). Lets an agent
# move a card on ANY backend with no MCP harness: on `md` an agent hand-edits BACKLOG.md; a
# hosted tracker has no hand-edit, so without these verbs only an MCP harness could move a card.
#
#   sh scripts/board.sh claim   <ROW-ID> [--branch <name>]
#   sh scripts/board.sh release <ROW-ID> [--stale]
#   sh scripts/board.sh move    <ROW-ID> <state> [--retro-file <path> | --blocked-on-file <path> | --pr <number>]
#   (claim and release also take --lease-token <sha>: the checkout lease's token, forwarded to board-claim.sh, which checks it in a
#    checkout that opted in with `kit.checkoutLease`; see scripts/checkout-lease.sh)
#   sh scripts/board.sh publish   (md: hand claims recorded before origin existed to origin; run it after the first push)
#   sh scripts/board.sh create  --title <text> [--size <s>] [--risk <r>] [--type <issuetype>]
#                               [--parent <KEY>] [--description <text>] [--metric <text>] [--label <name>]... [--field <token>=<value>]...
#   sh scripts/board.sh comment <KEY> --from-record docs/reviews/<name>.md [--dry-run]
#   sh scripts/board.sh rank    KEY (--top | --before KEY | --after KEY) [--dry-run]
#   sh scripts/board.sh list    [--limit N] [--label <name>] [--summary]
#   sh scripts/board.sh show    <KEY> [--comments <n>]
#   sh scripts/board.sh edit    <KEY> [--title <t> | --title-file <path>] [--description-file <path>] [--metric-file <path>] [--size <s>] [--risk <r>]
#                               [--label-add <l>]... [--label-remove <l>]... [--parent <KEY>] [--dry-run]
#   sh scripts/board.sh migrate --from <board.md> --plan <plan.tsv> [--dry-run | --freeze --date <D>] ...  (scripts/board-migrate.sh)
#   sh scripts/board.sh --selftest
#
# `create` also fills the fields the PROJECT requires of that type (adapter `required-fields`): a value comes from
#   `--field <id>=<value>` or the conf's `create.<id>=<value>`; `create.<id>=prompt` means "ask per card" (refused
#   without --field). Anything unfilled is refused BEFORE any POST, every miss in one run, naming the exact conf line
#   to add. The grammar is tracker-conf.sh's; which keys are writable is the adapter's `writable-create-keys`.
#   A transition the tracker refuses (adapter rc 5) shows the adapter's sentence verbatim; the kit diagnoses, it never
#   fills a transition screen.
# `create` makes the issue type `--type`, else `create.issuetype` in .kit/tracker.conf, else Task. Size and
#   Risk go through the SAME `field.size`/`field.risk` mapping the readers use (customfield_N select/string,
#   or label:<prefix>), checked against that type's create-meta BEFORE any POST. Acceptance criteria ride
#   `--description`: `create` writes no separate `field.acceptance` custom field (fill that by hand).
#   The Success metric rides `--metric <text>`: it is written to the conf's `field.metric` (a customfield_N paragraph
#   field: ADF on Cloud, a plain string on Data Center) and proven present by the post-read. `--metric` with
#   `field.metric` unmapped is refused before any POST, naming the conf line to add.
# `comment <KEY> --from-record docs/reviews/<name>.md` posts one comment on a card through the adapter (the text rides
#   stdin, never argv) and reads it back by id. The verb builds the body (the agent supplies no free text): the record's
#   FIRST line (1..300 bytes, printable, a non-blank byte), then `Record: <path>`. The record must be a tracked regular
#   file with no symlink in its path. On `md` it refuses (the retro rides the PR). `--dry-run` validates and prints what
#   it would post, with no adapter call and no credentials.
# `rank KEY (--top | --before KEY | --after KEY)` moves a card in the tracker's Rank order (adapter `rank`, Jira Software's
#   agile endpoint; the account needs the Schedule Issues permission). KEY and any anchor must be OPEN cards (pre-read via
#   `list-ranked`); success is reported only when a post-read shows the new order, else UNPROVEN (rc 2). `--top` on a card
#   already first writes nothing. `--dry-run` runs every check and the pre-read, then prints the PUT it would make.
#   `list [--limit N]` prints the open cards, KEY and status, in rank order. Both refuse on md (its order is the Order line).
# `show <KEY>` reads one whole card (read-only, one request); its text is untrusted, so the adapter sanitises every printed
#   byte, frames the description and comments as data and caps the output. `edit <KEY>` changes only the fields named (summary,
#   description, Size, Risk, labels as add/remove deltas, parent) through the adapter's allowlisted `edit` (the adapter allows
#   exactly the Size, Risk and Metric ids it is GIVEN on argv; THIS file supplies the conf's field.size, field.risk and field.metric), and PROVES each by a
#   get-fields post-read; it never touches state, assignee or rank. `--description-file <path>` (create and edit) is the form for
#   text the guard's scan cannot judge: contained to the repo root and $TMPDIR, no dot-leading component, no symlink, valid
#   UTF-8, no key or token shape (bd_tf_load). Design: docs/architecture/2026-10-09-board-edit-show-verb-design.md.
#   BOARD-TEXT-FILE-FORMS (design 2026-10-10): the same loader serves `--title-file` (create and edit; exactly one line of the
#   inline --title grammar) and `--metric-file` (create and edit). `create` refuses --title with --title-file and --metric
#   with --metric-file. `edit --metric-file` is the only edit form for the Success metric: it writes the conf's field.metric
#   (the adapter allows that id because THIS file hands it over on argv) and the post-read proves it `present <bytes>`.
#
# SCOPE (SWAS-1228). When .kit/tracker.conf sets `scope.label=<label>` (jira only), several repos can share one Jira project:
#   `list` and `rank` read only cards carrying that label; `create` always adds it (at most 9 --label values then, and a type
#   whose create screen has no labels field is refused); `edit --label-remove <scope>` is refused; `claim` and `move` first read
#   the card with `--scope` and refuse one that does not read `in-scope yes` (an unreadable answer refuses too). With no key
#   nothing here changes: no pair is sent and no read is added. The scope is a team convention, not access control: anyone
#   with Jira edit rights can still change a card's labels.
#
# `release --stale` on a TRACKER backend (today: jira) is the merged-PR close: with a claim ref held its proof is a merged
#   PR (release-ref's P2), so the card ends at `state.done` (not `state.ready`), and the ref is deleted after the transition
#   (S-5 order). EXCEPTION: with NO claim ref there is no proof to check — the card is moved on the caller's word, and a
#   stderr line says UNPROVEN (a forge-UI hand-close must work). A card already at `state.done` gets no transition call.
#   The holder's plain `release` (an abandoned claim) still ends at `state.ready`. `md` is unchanged: the Done row
#   rides the PR. `land`/`actuate` call `release <ROW> --stale` after the merge; run it by hand after a forge-UI merge.
#   SWAS-1409, opt-in with `land.keep_open=on` in .kit/tracker.conf: a card not already Done is first read with the
#   adapter's `open-items`; one with unticked checklist items, the `kit-keep-open` label, or an unreadable answer ends at
#   `state.ready` instead (an `OPEN` line says why; the claim is still released). Absent or `off`: unchanged.
#
# EXIT: 0 the verb succeeded AND its effect was PROVEN by a post-read · 1 the tracker-side write
#   (or its proof) failed — for claim/release this is reported by board-claim.sh's claim-ref/
#   release-ref, whose own compensation already ran (S-5) · 2 usage / undeclared or unsupported
#   backend / missing .kit/tracker.conf keys · 3 claim: ALREADY CLAIMED (forwarded unchanged)
#   · 12 refused: contributor mode (see CONTRIBUTOR MODE below).
#
# What it changes: on `md`, claim/release DELEGATE WHOLESALE to board-claim.sh's own claim/
#   release (which already sequence the git-ref lock with the BACKLOG.md row move) — this file
#   adds no second md write path. `move` on a DECLARED md backend (SWAS-905) delegates the same way, to board-claim.sh's
#   `move` (in-review, done with --retro-file, blocked with --blocked-on-file; the claim-holder test, the table edit
#   it shares with claim, and a post-read are there; this file owns the cell-text file rule). The edit is left
#   uncommitted, for the slice's own commit, and the verb prints `board: <absolute path>`.
#   A move is never made on the default branch or a detached HEAD, and rides the checked-out branch (the default branch is the one
#   <remote>/HEAD names; with none, main and master are refused by name); the board must be a BACKLOG.md under the toplevel, with no dot component (board-claim.sh move).
#   `move <ROW> in-review` REQUIRES `--pr <number>` ([1-9][0-9]{0,8}, checked here and in board-claim.sh) and writes the PR cell as `#<number>`
#   (host-neutral; no URL and no remote read); `--pr` is refused on done and blocked, and on a tracker before any request. THE NUMBER IS DECLARED,
#   NOT PROVEN: no forge is asked whether that pull request exists (erratum E1 of the 905 design).
#   RESIDUAL (SWAS-905): `board-claim.sh move` is lease-gated like claim, but `board.sh move` has no `--lease-token` (the
#   guard's G4 spec admits only --retro-file, --blocked-on-file and --pr for `move`, and this slice does not change the guard), and
#   no other route to hand it a token exists here. In a checkout that opted in to the checkout lease, `board.sh move` is
#   therefore refused by the gate until that spec admits the flag. A direct `board-claim.sh move --cell-text` call gets the
#   cell shape checks but not this file's file checks or secret screen (see that verb's header).
#   On a tracker backend (today: jira), claim/release compose
#   board-claim.sh's `claim-ref`/`release-ref` (the git ref IS the lock, on every backend, S-5)
#   with a tracker-side write via tracker-jira.sh's assign-self/transition, run as claim-ref's/
#   release-ref's `--then` step so a tracker-side failure is COMPENSATED (the ref is undone) —
#   this file never pushes a claim ref itself. `claim <ROW> --branch <b>` when you already hold the row's claim goes straight to
#   claim-ref, with no tracker call: claim-ref re-points a claim recorded on the default branch (SWAS-1146) and refuses every
#   other case. The claim's sha as read here rides along, so a claim deleted in between is never re-created. `create` writes ONLY to a tracker
#   backend (no md equivalent exists — an md row is added by hand); `move` writes to a tracker or to a declared md board. Every verb's
#   effect is PROVEN by a post-read (get-issue) before it reports success; a verb that cannot
#   prove its own effect exits non-zero.
# Guardrails: writes use the credential tracker-jira.sh's jira_curl_authed already resolves —
#   the developer's own KIT_TRACKER_USER/TOKEN, never a CI-scoped token (A5; this file sets no
#   credential of its own, so it inherits that boundary rather than re-deciding it). `move`
#   accepts only a state name that is DECLARED in `.kit/tracker.conf`'s `state.*` map (never a
#   raw tracker string typed at the CLI) and tracker-jira.sh resolves the actual transition by
#   its `to.id` (S-8), never by re-matching a name a second time. `create`'s body is built via
#   `jq -n --arg` (S-8: the fields fragment here, the envelope in tracker-jira.sh) — this file never
#   string-interpolates a title into a request. `claim`/`release`'s ref-vs-tracker ORDER and COMPENSATION (S-5) live in
#   board-claim.sh's `claim-ref`/`release-ref`, called here, never reimplemented. `BD_CLAIM_SH` /
#   `BD_JIRA_SH` / `BD_CONF_SH` / `BD_LIB_SH` are plain script variables (the loop-state.sh /
#   start.sh precedent) — only `--selftest` ever repoints them, at fixtures/stubs it creates
#   itself; nothing outside this file can redirect a production run to a substitute. The row id
#   is validated against `[A-Z0-9][A-Z0-9-]*` at THIS file's own front door (`bd_require_row`),
#   before it is used to build any `--then` string or pre-read — never left to a downstream
#   validator to catch first. Every value interpolated into a `--then` shell string is
#   single-quote-escaped (`bd_sq`) so a conf-admitted apostrophe in a state name cannot break the
#   string it is embedded in. Every post-read proof is an EXACT field match (`bd_field`), never a
#   substring test, so a status named "Done Deal" cannot be mistaken for "Done".
#
# STATED CEILINGS (read before assuming more than this does):
#   * claim's pre-read (the "is a human already holding this?" check) is deliberately FAIL-OPEN —
#     an unreadable tracker never blocks the attempt; it is an optimization, not the safety
#     boundary. The git ref (claim-ref) is the actual lock; the post-read is what proves success.
#   * a successful `assign-self` followed by a FAILED `transition` (claim's `--then` step runs
#     both) leaves the tracker's ASSIGNEE changed even though the failure compensates (deletes)
#     the git claim ref — partial tracker state is not rolled back, only the ref is.
#
# CONTRIBUTOR MODE (SWAS-1291; scripts/kit-mode-lib.sh, design docs/architecture/2026-12-05-contributor-mode-p3-design.md §2-§3). Before its first
#   write, each of these verbs judges where the write lands and refuses with STATUS 12 when that repo's default branch does not carry the kit (or cannot be
#   read): `release` and `publish` (a push: the write remote), `move` on md, `create` on md, and `migrate --freeze` (a file write: the board file, judged
#   with kit_mode_file). Adopted, `local` and `own` run as before. `claim` and `show`/`list` are not judged here: a claim pushes only through board-claim.sh,
#   which judges it, and its refusal comes back unchanged; `show`/`list` write nothing. The tracker's own writes (Jira) are out of scope here: that target is
#   the kit install's, not the clone's. This file makes no write before the board-claim.sh call it delegates to, so a nested refusal leaves nothing to undo.
set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
BD_CLAIM_SH="$here/board-claim.sh"
BD_JIRA_SH="$here/tracker-jira.sh"
BD_CONF_SH="$here/tracker-conf.sh"
BD_LIB_SH="$(dirname "$here")/conformance/backlog-lib.sh"
# the contributor-mode library, sourced by this file's own location; KM_LIB is assigned (never taken from the environment) so the probe runs the file sourced here
. "$here/kit-mode-lib.sh"
KM_LIB="$here/kit-mode-lib.sh"
kit_mode_kit_root "$0"

bd_usage() {
  echo "usage:" >&2
  echo "  board.sh claim   <ROW-ID> [--branch <name>] [--lease-token <sha>]" >&2
  echo "  board.sh release <ROW-ID> [--stale] [--lease-token <sha>]   (on a tracker, --stale = close after the merge: card ends Done, or Ready when kept open (land.keep_open=on); plain release ends Ready; no claim ref = UNPROVEN)" >&2
  echo "  board.sh move    <ROW-ID> <state> [--retro-file <path> | --blocked-on-file <path> | --pr <number>]   (md: in-review (needs --pr), done (needs --retro-file), blocked (needs --blocked-on-file); the edit is left uncommitted)" >&2
  echo "  board.sh publish   (md: hand claims recorded before origin existed to origin; run it after the first push)" >&2
  echo "  board.sh create  --title <text> [--size <s>] [--risk <r>] [--type <issuetype>] [--parent <KEY>] [--description <text>] [--metric <text>]" >&2
  echo "                   (--title-file <path> / --metric-file <path> replace --title / --metric: one line of the title grammar; the metric as a description file)" >&2
  echo "                   [--label <name>]...   (repeatable, at most 10; each [A-Za-z0-9_.:-]{1,64}; appended to the card's labels)" >&2
  echo "                   [--field <token>=<value>]...   (repeatable: the value of a field the project REQUIRES; the token is" >&2
  echo "                    tracker-conf.sh's create.<token> grammar; \`sh conformance/tracker-contract.sh --fields\` lists them)" >&2
  echo "                   (acceptance criteria ride --description; no separate field.acceptance is written;" >&2
  echo "                    a select --size/--risk must be one of the type's allowed values, matched case-insensitively," >&2
  echo "                    printable ASCII only; a free value is [A-Za-z0-9 _.-]{1,64}; a label value [A-Za-z0-9_-]{1,32})" >&2
  echo "  board.sh comment <KEY> --from-record docs/reviews/<name>.md [--dry-run]   (one comment on a card: the record's first line + its path; on md it refuses)" >&2
  echo "  board.sh rank    KEY (--top | --before KEY | --after KEY) [--dry-run]   (move a card in the tracker's rank order; proven by a post-read; on md it refuses)" >&2
  echo "  board.sh list    [--limit N] [--label <name>] [--summary]   (the open cards in rank order, KEY and status; reads the whole board (up to 5000 cards, else it refuses) and --limit N shows the first N; --label <name> keeps the cards with that label; --summary adds each card's summary, sanitised, in a framed data block; on md it refuses)" >&2
  echo "  board.sh show    <KEY> [--comments <n>]   (one whole card, read-only: header lines, the description and the last n comments (default 3, max 10), the text sanitised and framed as data)" >&2
  echo "  board.sh edit    <KEY> [--title <t> | --title-file <path>] [--description-file <path>] [--metric-file <path>] [--size <s>] [--risk <r>] [--label-add <l>]... [--label-remove <l>]... [--parent <KEY>] [--dry-run]" >&2
  echo "                   (changes only those fields, proven by a post-read; --description-file / --metric-file REPLACE the whole text (no inline edit --metric); --title is 1..255 printable ASCII;" >&2
  echo "                    --size/--risk are matched against the card's editmeta; labels are add/remove deltas; --parent must be in this project; --dry-run makes no request)" >&2
  echo "  board.sh create ... also takes --description-file <path> in place of --description (a regular non-symlink file of 1..32000 bytes under the repo root or \$TMPDIR," >&2
  echo "                    no dot-leading path component, valid UTF-8, no key or token shape; the sanctioned form for text with < | ; \$ ' or a control-plane file name)" >&2
  echo "  board.sh migrate --from <board.md> --plan <plan.tsv> [--ledger <path>] [--screen <file>] [--date <YYYY-MM-DD>] [--dry-run]" >&2
  echo "                   (moves a markdown board's open rows INTO the declared tracker through \`create\`; add --freeze --date <D> to freeze the file;" >&2
  echo "                    see scripts/board-migrate.sh and docs/work-tracking/adapters.md 'Moving an existing board')" >&2
  echo "  board.sh --selftest" >&2
}

bd_root() { git rev-parse --show-toplevel 2>/dev/null || pwd; }

# ── contributor mode (SWAS-1291) ────────────────────────────────────────────────────────────────
# bd_board_path: the board file an md write lands in, resolved as board-claim.sh does (BOARD_CLAIM_BOARD absolute as given, relative against the toplevel).
bd_board_path() {
  case "${BOARD_CLAIM_BOARD:-}" in
    '') printf '%s/BACKLOG.md\n' "$(bd_root)" ;;
    /*) printf '%s\n' "$BOARD_CLAIM_BOARD" ;;
    *)  printf '%s/%s\n' "$(bd_root)" "$BOARD_CLAIM_BOARD" ;;
  esac
}
# bd_cm_dest <push|file> <remote name | file path>: the destination as a refusal names it. A BOARD_CLAIM_REMOTE that is a URL or a path is never echoed.
bd_cm_dest() {
  case "$1" in
    push) case "$2" in ''|*[!A-Za-z0-9._-]*) printf 'the write remote' ;; *) printf '%s' "$2" ;; esac ;;
    *)    printf '%s' "$2" | tr -d '[:cntrl:]' ;;
  esac
}
# bd_cm_judge <verb> <push|file> <remote name | file path> <reason> <instead> — judge the destination BEFORE the verb's first write: step 0 once, then the
# destination's own shell (kit_mode for a push, kit_mode_file for a file write). rc 0 = go on (adopted, local or own); rc 12 = refused, with the one
# sentence of design §3 on stderr. The whole capture must be one of the five answer shapes; anything else reads as `unverified env`. Never a status left to set -e.
bd_cm_judge() {
  _cj_ans=""; _cj_rc=0
  _cj_ans=$(kit_mode_step0) || _cj_rc=$?   # MUT-BD-STEP0
  if [ "$_cj_rc" -eq 0 ]; then
    case "$2" in
      push) _cj_ans=$(kit_mode "$(bd_root)" "$3") || : ;;
      *)    _cj_ans=$(kit_mode_file "$3") || : ;;   # MUT-BD-FILE
    esac
  fi
  kit_mode_valid_answer "$_cj_ans" || _cj_ans="contributor unverified env"
  case "$_cj_ans" in
    adopted|local|own) return 0 ;;   # MUT-BD-PASS
  esac
  case "$_cj_ans" in
    "contributor definite") _cj_why="does not carry the kit" ;;
    *) _cj_why="does not carry the kit, or: could not be read: ${_cj_ans#contributor unverified }" ;;
  esac
  printf '%s\n' "$1: contributor mode ($(bd_cm_dest "$2" "$3")'s default branch $_cj_why) — $1 refused: $4. Instead: $5." >&2
  return 12   # MUT-BD-STATUS
}
# bd_migrate_judge <migrate args>: `migrate --freeze` rewrites the md board file named by --from, so that file is judged before board-migrate.sh runs. Every
# other form, and a --freeze with no --from (board-migrate.sh refuses it by itself), goes straight through as before.
bd_migrate_judge() {
  _mj_freeze=0; _mj_from=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --freeze) _mj_freeze=1; shift ;;
      --from) if [ $# -ge 2 ]; then _mj_from=$2; shift 2; else shift; fi ;;
      --plan|--ledger|--screen|--date) if [ $# -ge 2 ]; then shift 2; else shift; fi ;;
      *) shift ;;
    esac
  done
  { [ "$_mj_freeze" = 1 ] && [ -n "$_mj_from" ]; } || return 0   # MUT-BD-FREEZE
  bd_cm_judge "board migrate --freeze" file "$_mj_from" "it rewrites BACKLOG.md" "create the card on the team's tracker" || return $?
  return 0
}

# bd_row_ok / bd_require_row — the row grammar, checked at THIS file's OWN front door (BLOCKER-1c),
# not left to board-claim.sh/tracker-jira.sh downstream. A row id becomes part of a git ref name
# (board-claim.sh) AND, on a tracker backend, a `--then` shell string this file itself builds
# (see do_claim/do_release below) — so it is validated HERE, before the pre-read, before any
# `_then` string is built, and before do_move passes it onward, exactly like
# board-claim.sh's own bc_row_ok/bc_require_row (a deliberate second copy, for the same reason:
# this file must not trust a downstream validator to run before ITS OWN first use of the value).
bd_row_ok() {
  case "$1" in
    '')            return 1 ;;
    [!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789]*)    return 1 ;;
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-]*)  return 1 ;;
  esac
  [ "${#1}" -le 128 ] || return 1   # SWAS-905: one bound, 1-128, outside the case the twin leg compares
  return 0
}
bd_require_row() {
  bd_row_ok "$1" && return 0
  echo "board: invalid row id '$(printf '%s' "$1" | tr -d '[:cntrl:]')' — a row id must match [A-Z0-9][A-Z0-9-]*, 1-128 characters." >&2
  return 2
}

# bd_sq <value> -> the value, single-quote-escaped for embedding inside a single-quoted sh string
# (MEDIUM-2): `.kit/tracker.conf` deliberately ADMITS an apostrophe in a state name (L-7, e.g.
# "Won't Do"), so building `_then` with a bare `'$_target'` breaks under `sh -c` the moment a
# conf-admitted apostrophe appears. Every value interpolated into a `_then` string goes through
# this first — never a raw `'$value'`.
bd_sq() {
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
}

# bd_field <text> <field-name> -> the EXACT value of a `<name><TAB><value>` line, or empty
# (MEDIUM-1). Replaces every `case "$x" in *"name<TAB>$want"*)` substring match this file used to
# make: a status named "Done Deal" wrongly matched a target of "Done" under a substring test — the
# post-read is the security oracle for every verb, so it is now an EXACT field extraction + `=`.
bd_field() {
  printf '%s\n' "$1" | awk -F'\t' -v f="$2" '$1==f{print $2; exit}'
}

# bd_backend -> md|jira|... or empty (undeclared/unverified). Routes through the FROZEN §4.2
# seam (`seam_backend`, TBG-SEAM-CONSUMERS-DERIVED) rather than calling `resolve_backend` itself —
# a direct call is a derived-consumer seam bypass (`board-parser-drift.sh` flags it; caught by
# green-on-clone at this fix round). `SEAM_ROOT` is set fresh on every call, mirroring every other
# seam caller in the tree.
bd_backend() {
  _r=$(bd_root)
  [ -f "$BD_LIB_SH" ] || { printf ''; return 0; }
  # shellcheck disable=SC1090
  . "$BD_LIB_SH"
  # shellcheck disable=SC2034  # read by seam_backend() inside the sourced BD_LIB_SH, not in this file
  SEAM_ROOT="$_r"
  seam_backend 2>/dev/null || printf ''
}

bd_conf_path() { printf '%s/.kit/tracker.conf\n' "$(bd_root)"; }

bd_tc_get() { # <key> -> value or empty (never fatal — callers check emptiness)
  sh "$BD_CONF_SH" get "$1" "$(bd_conf_path)" 2>/dev/null || true
}

# bd_tracker_ctx -> sets _btbase/_btflavour/_btproject; rc 1 (naming the missing key) when the
# pin is incomplete. Read ONCE per verb invocation.
bd_tracker_ctx() {
  _btbase=$(bd_tc_get base_url)
  _btproject=$(bd_tc_get project)
  _btflavour=$(bd_tc_get flavour)
  [ -n "$_btflavour" ] || _btflavour=cloud
  # SWAS-1228: the repo's scope label, empty when the conf sets none (then nothing below changes). Same read as every other key.
  _btscope=$(bd_tc_get scope.label)
  if [ -z "$_btbase" ] || [ -z "$_btproject" ]; then
    echo "board.sh: .kit/tracker.conf is missing base_url and/or project — cannot write to the tracker." >&2
    return 1
  fi
  # SWAS-101 (H1): the auth kind comes from the conf (default basic) unless the caller already set it, so a Data
  # Center bearer user needs no export. The adapter reads KIT_TRACKER_AUTH; the credential itself is resolved there.
  if [ -z "${KIT_TRACKER_AUTH:-}" ]; then
    KIT_TRACKER_AUTH=$(bd_tc_get auth)
    [ -n "$KIT_TRACKER_AUTH" ] || KIT_TRACKER_AUTH=basic
    export KIT_TRACKER_AUTH
  fi
  return 0
}

# bd_read_issue <row>: the adapter's get-issue for one row, stderr folded in. With a scope (SWAS-1228) the pair
# `--scope <label>` follows the op name and the answer carries an `in-scope` line; with none the argv is exactly what it was.
bd_read_issue() {
  if [ -n "$_btscope" ]; then
    sh "$BD_JIRA_SH" get-issue --scope "$_btscope" "$_btbase" "$_btflavour" "$_btproject" "$1" 2>&1
  else
    sh "$BD_JIRA_SH" get-issue "$_btbase" "$_btflavour" "$_btproject" "$1" 2>&1
  fi
}

# bd_scope_gate <verb> <adapter output> <tail>: rc 0 when no scope is set or the card reads `in-scope yes`. Otherwise rc 1
# with one sentence naming the scope: `no` is out of scope, anything else (an unreadable read) is unverified, never a pass.
# The scope is a team convention (a label), not access control. Reads $_row.
bd_scope_gate() {
  [ -n "$_btscope" ] || return 0
  # exactly ONE in-scope line: bd_field takes the first match, and an earlier line (a status name is untrusted text) could carry a forged one
  _sg_n=$(printf '%s\n' "$2" | awk -F'\t' '$1 == "in-scope" { n++ } END { print n + 0 }')
  [ "$_sg_n" = 1 ] || { echo "board $1: REFUSED — could not verify that \`$_row\` is in this repo's scope (scope.label=$_btscope; the read carried $_sg_n in-scope lines, not one); $3" >&2; return 1; }
  case "$(bd_field "$2" in-scope)" in
    yes) return 0 ;;
    no)  echo "board $1: REFUSED — \`$_row\` is outside this repo's scope (scope.label=$_btscope in .kit/tracker.conf: the card does not carry that label); $3" >&2 ;;
    *)   echo "board $1: REFUSED — could not verify that \`$_row\` is in this repo's scope (scope.label=$_btscope); $3" >&2 ;;
  esac
  return 1
}

# ── claim ──────────────────────────────────────────────────────────────────────────────────────
# bd_repoint_route <row> — SWAS-1146. Picks the ROUTE only; board-claim.sh's claim-ref DECIDES (its conditions 1-4).
# Returns 0 when the claim ref for <row> exists on the remote and its holder is the caller (git identity, in the
# claim's own "name <email>" form); sets _rpsha (the claim's sha as `check` read it) and _rpold (its recorded branch).
# Reads `check`'s machine lines by name (they are not TAB-separated, so not bd_field).
# An optional second argument (--default) is passed on to `check`; the refusal path in do_claim uses it to read claim-default.
bd_repoint_route() {
  if _rpx=$(sh "$BD_CLAIM_SH" check "$@" 2>/dev/null); then :; else return 1; fi
  _rpholder=$(printf '%s\n' "$_rpx" | sed -n 's/^claim-holder: //p' | head -n 1)
  _rpold=$(printf '%s\n' "$_rpx" | sed -n 's/^claim-branch: //p' | head -n 1)
  _rpsha=$(printf '%s\n' "$_rpx" | sed -n 's/^claim-sha: //p' | head -n 1)
  _rpme="$(git config user.name 2>/dev/null || true) <$(git config user.email 2>/dev/null || true)>"
  [ -n "$_rpsha" ] || return 1
  [ "$_rpholder" = "$_rpme" ] || return 1
  return 0
}

# bd_claim_repoint — SWAS-1146: the re-point route's one call. Reads do_claim's _row, _branch, _ltok and
# bd_repoint_route's _rpsha, _rpold. No --then and no tracker call (the card is already In Progress and assigned);
# the claim's sha as read rides along as --expect-claim, so a claim deleted or moved since is never re-created.
bd_claim_repoint() {
  set -- claim-ref "$_row" --branch "$_branch" --expect-claim "$_rpsha"
  [ -z "$_ltok" ] || set -- "$@" --lease-token "$_ltok"
  sh "$BD_CLAIM_SH" "$@" || return $?
  echo "board claim: OK — $_row re-pointed from $_rpold to $_branch (proven by the lease push)"
  return 0
}

do_claim() {
  _row=""; _branch=""; _ltok=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --branch) [ $# -ge 2 ] || { echo "board claim: --branch needs a value" >&2; return 2; }; _branch=$2; shift 2 ;;
      --lease-token) [ $# -ge 2 ] || { echo "board claim: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      -*)       echo "board claim: unknown option '$1'" >&2; bd_usage; return 2 ;;
      *)        [ -z "$_row" ] || { echo "board claim: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  [ -n "$_row" ] || { echo "board claim: a row id is required" >&2; bd_usage; return 2; }
  bd_require_row "$_row" || return 2

  _be=$(bd_backend)
  case "$_be" in
    md|'')
      # the checkout lease's token (SWAS-192 slice A) is forwarded to board-claim.sh, which checks it; absent, the call is byte-identical to before
      set -- claim "$_row"
      [ -z "$_branch" ] || set -- "$@" --branch "$_branch"
      [ -z "$_ltok" ] || set -- "$@" --lease-token "$_ltok"
      sh "$BD_CLAIM_SH" "$@"
      return $? ;;
    jira)
      bd_tracker_ctx || return 1
      _target=$(bd_tc_get state.in-progress)
      [ -n "$_target" ] || { echo "board claim: .kit/tracker.conf has no state.in-progress mapping." >&2; return 2; }
      # SWAS-1146: your own claim + an explicit --branch goes straight to claim-ref's re-point (no tracker call, no pre-read);
      # this test only picks the route, claim-ref's conditions decide, and it refuses every case that is not a re-point.
      if [ -n "$_branch" ] && bd_repoint_route "$_row"; then bd_claim_repoint; return $?; fi
      # pre-read: refuse if the tracker already shows this row in the target state (a cheap proxy
      # for "a human already holds it" — the ref lock below is the real, race-safe guard). LOW-3,
      # STATED CEILING: this pre-read is deliberately FAIL-OPEN (`|| _pre=""` — an unreadable
      # tracker never blocks a claim attempt); it is an optimization, not the safety boundary. The
      # git ref (claim-ref, below) is what makes the claim race-safe; the post-read is what proves
      # success. A pre-read that cannot run simply skips this optimization and proceeds to the ref.
      # SWAS-1228 EXCEPTION: under a scope.label the pre-read FAILS CLOSED (below): the card must read `in-scope yes`.
      _pre=$(bd_read_issue "$_row") || _pre=""
      # SWAS-1228: with a scope the read must PROVE the card is this repo's (fail-closed: an unreadable read refuses)
      bd_scope_gate claim "$_pre" "nothing was changed." || return 1
      if [ "$(bd_field "$_pre" status-name)" = "$_target" ]; then
        printf '%s\n' "board claim: REFUSED — \`$_row\` already shows status '$_target' in the tracker." >&2
        # SWAS-1146 E5: your own claim recorded on the default branch? Name the re-point (one `check --default` read, this path only).
        if bd_repoint_route "$_row" --default; then
          _rpdef=$(printf '%s\n' "$_rpx" | sed -n 's/^claim-default: //p' | head -n 1)
          if [ -n "$_rpdef" ] && [ "$_rpold" = "$_rpdef" ]; then
            echo "To point this claim at the branch whose PR finishes the row: sh scripts/board.sh claim $_row --branch <that branch>" >&2
          fi
        fi
        return 3
      fi
      # MEDIUM-2: every interpolated value is single-quote-escaped (bd_sq) before it is embedded
      # in this single-quoted `sh -c` string — a conf-admitted apostrophe in a state name (L-7,
      # e.g. "Won't Do") must not break the shape `sh -c` parses.
      _then="sh '$(bd_sq "$BD_JIRA_SH")' assign-self '$(bd_sq "$_btbase")' '$(bd_sq "$_btflavour")' '$(bd_sq "$_btproject")' '$(bd_sq "$_row")' && sh '$(bd_sq "$BD_JIRA_SH")' transition '$(bd_sq "$_btbase")' '$(bd_sq "$_btflavour")' '$(bd_sq "$_btproject")' '$(bd_sq "$_row")' '$(bd_sq "$_target")'"
      # LOW-B: `cmd || return $?` — never a bare `cmd; _rc=$?`. Under `set -e`, a failing `sh …
      # claim-ref` as the LAST statement of an if/else body already aborts the FUNCTION right
      # there (the shell's own -e semantics), so a `_rc=$?` line placed after it never actually
      # runs on the failure path — it was dead code, and the selftest leg that exercises this rc
      # passed for the WRONG reason (set -e's abort, not this forwarding). `cmd || return $?`
      # short-circuits: `$?` inside is cmd's OWN exit status (nothing runs between), and being
      # part of a `||` list this is exempt from -e, so the rc genuinely flows through THIS line.
      set -- claim-ref "$_row"
      [ -z "$_branch" ] || set -- "$@" --branch "$_branch"
      [ -z "$_ltok" ] || set -- "$@" --lease-token "$_ltok"
      sh "$BD_CLAIM_SH" "$@" --then "$_then" || return $?
      _post=$(bd_read_issue "$_row") || {
        echo "board claim: the ref+tracker write succeeded but the post-read could not run — cannot prove the claim." >&2
        return 1
      }
      bd_scope_gate claim "$_post" "the claim ran, so release it (board.sh release $_row), clear the card's assignee in Jira (release does not unassign), and check the card's labels." || return 1
      if [ "$(bd_field "$_post" status-name)" = "$_target" ]; then
        printf '%s\n' "board claim: OK — \`$_row\` claimed (ref + tracker transition to '$_target'), proven by post-read."
        return 0
      fi
      printf '%s\n' "board claim: the write ran but the post-read did NOT prove status '$_target' — treating as unproven." >&2
      return 1 ;;
    *) echo "board claim: undeclared or unsupported backend '$_be' — no write adapter for it." >&2; return 2 ;;
  esac
}

# ── release ────────────────────────────────────────────────────────────────────────────────────
do_release() {
  _row=""; _stale=0; _ltok=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --stale) _stale=1; shift ;;
      --lease-token) [ $# -ge 2 ] || { echo "board release: --lease-token needs a value" >&2; return 2; }; _ltok=$2; shift 2 ;;
      -*)      echo "board release: unknown option '$1'" >&2; bd_usage; return 2 ;;
      *)       [ -z "$_row" ] || { echo "board release: one row id, not two" >&2; return 2; }; _row=$1; shift ;;
    esac
  done
  [ -n "$_row" ] || { echo "board release: a row id is required" >&2; bd_usage; return 2; }
  bd_require_row "$_row" || return 2
  # SWAS-1291: judge the write remote BEFORE the first write (every backend: release writes the claim ref and the claims log there)
  bd_cm_judge "board release" push "${BOARD_CLAIM_REMOTE:-origin}" "it writes the claim and claims-log refs on the write remote" "move the card on the team's tracker" || return $?   # MUT-BD-RELEASE

  _be=$(bd_backend)
  case "$_be" in
    md|'')
      set -- release "$_row"
      [ "$_stale" != 1 ] || set -- "$@" --stale
      [ -z "$_ltok" ] || set -- "$@" --lease-token "$_ltok"
      sh "$BD_CLAIM_SH" "$@"
      return $? ;;
    jira)
      bd_tracker_ctx || return 1
      # `--stale` on a tracker backend is the MERGED-PR close: with a claim ref its proof (release-ref's P2) is a merged PR (no ref = UNPROVEN, below),
      # so the card ends at state.done. The holder's plain release (an abandoned claim) still ends at state.ready.
      if [ "$_stale" = 1 ]; then _tkey=state.done; else _tkey=state.ready; fi
      _target=$(bd_tc_get "$_tkey")
      [ -n "$_target" ] || { echo "board release: .kit/tracker.conf has no $_tkey mapping." >&2; return 2; }
      if [ "$_stale" = 1 ]; then bd_release_jira_stale; return $?; fi
      # MEDIUM-2: see the identical note in do_claim above.
      _then="sh '$(bd_sq "$BD_JIRA_SH")' transition '$(bd_sq "$_btbase")' '$(bd_sq "$_btflavour")' '$(bd_sq "$_btproject")' '$(bd_sq "$_row")' '$(bd_sq "$_target")'"
      # LOW-B: see the identical note in do_claim above — `cmd || return $?`, never a bare
      # `cmd; _rc=$?` that `set -e` would have already made unreachable on the failure path.
      set -- release-ref "$_row"
      [ -z "$_ltok" ] || set -- "$@" --lease-token "$_ltok"
      sh "$BD_CLAIM_SH" "$@" --then "$_then" || return $?
      bd_release_proof "released (tracker transition to '$_target' + ref deleted)"
      return $? ;;
    *) echo "board release: undeclared or unsupported backend '$_be' — no write adapter for it." >&2; return 2 ;;
  esac
}

# ── publish ────────────────────────────────────────────────────────────────────────────────────
# `publish` (md only) hands the claims recorded before origin existed (SWAS-783) to origin, through board-claim.sh's
# own handover: board-claim.sh publish. A tracker backend has no local mode (its claim writes the tracker too), so it
# refuses. Both claim and release run the same handover first, so this verb only exists for the step after the first push.
do_publish() {
  if [ $# -gt 0 ]; then echo "board publish: takes no arguments" >&2; bd_usage; return 2; fi
  _be=$(bd_backend)
  case "$_be" in
    md|'')
      # SWAS-1291: judge the write remote BEFORE the push (the tracker arm below keeps its own refusal)
      bd_cm_judge "board publish" push "${BOARD_CLAIM_REMOTE:-origin}" "it pushes claims" "none needed" || return $?   # MUT-BD-PUBLISH
      sh "$BD_CLAIM_SH" publish; return $? ;;
    *)     echo "board publish: local claims are an md-board feature; this project's backend is '$_be', whose claim needs origin." >&2; return 2 ;;
  esac
}

# bd_release_proof <what>: the post-read every tracker release ends with. rc 0 only on an EXACT match of $_target.
bd_release_proof() {
  _post=$(sh "$BD_JIRA_SH" get-issue "$_btbase" "$_btflavour" "$_btproject" "$_row" 2>&1) || {
    echo "board release: the ref+tracker write succeeded but the post-read could not run — cannot prove the release." >&2
    return 1
  }
  if [ "$(bd_field "$_post" status-name)" = "$_target" ]; then
    printf '%s\n' "board release: OK — \`$_row\` $1, proven by post-read."
    return 0
  fi
  printf '%s\n' "board release: the write ran but the post-read did NOT prove status '$_target' — treating as unproven." >&2
  return 1
}

# bd_release_jira_stale: `release <ROW> --stale` on a tracker backend; reads $_row/$_target/$_bt* from do_release.
# A pre-read comes first (Jira has no transition from a state to itself, so an already-Done card gets NO transition
# call), then `board-claim.sh check`: a held ref is released through release-ref's S-5 order (the transition runs
# FIRST, the ref is deleted only after it succeeds, and the merged-PR proof gates the whole thing); no ref = there is
# nothing to release, so the card is moved on its own. Every path ends with the exact-match post-read.
bd_release_jira_stale() {
  _pre=$(sh "$BD_JIRA_SH" get-issue "$_btbase" "$_btflavour" "$_btproject" "$_row" 2>&1) || _pre=""
  _already=0
  [ "$(bd_field "$_pre" status-name)" = "$_target" ] && _already=1
  # SWAS-1409 (opt-in, land.keep_open=on): a card already Done is never reopened, so the checklist is read only when it is not.
  _kept=""
  if [ "$_already" != 1 ] && [ "$(bd_tc_get land.keep_open)" = on ]; then   # MUT-RLDIAL
    # an unread card might already be Done: never move it toward Ready on a failed pre-read
    if [ -z "$(bd_field "$_pre" status-name)" ]; then   # MUT-RLPREREAD
      printf '%s\n' "board release: could not read the card '$_row' before the checklist check; nothing was changed." >&2
      return 2
    fi
    bd_keep_open_check || return $?
  fi
  _proved="closed"
  [ -z "$_kept" ] || _proved="kept open at '$_target'"
  _crc=0
  sh "$BD_CLAIM_SH" check "$_row" >/dev/null || _crc=$?
  case "$_crc" in
    0)
      _then="sh '$(bd_sq "$BD_JIRA_SH")' transition '$(bd_sq "$_btbase")' '$(bd_sq "$_btflavour")' '$(bd_sq "$_btproject")' '$(bd_sq "$_row")' '$(bd_sq "$_target")'"
      set -- release-ref "$_row" --stale
      [ -z "${_ltok:-}" ] || set -- "$@" --lease-token "$_ltok"
      if [ "$_already" = 1 ]; then
        sh "$BD_CLAIM_SH" "$@" || return $?
      else
        sh "$BD_CLAIM_SH" "$@" --then "$_then" || return $?
      fi
      bd_release_proof "$_proved (tracker transition to '$_target' + ref deleted)"
      return $? ;;
    1)
      echo "board release: no claim to release on \`$_row\`."
      # SWAS-1228: no ref = a move on the caller's word, so under a scope.label the card must first read `in-scope yes`
      if [ -n "$_btscope" ]; then
        _rl_sc=$(bd_read_issue "$_row") || _rl_sc=""
        bd_scope_gate release "$_rl_sc" "nothing was changed." || return 1
      fi
      printf '%s\n' "board release: UNPROVEN — no claim ref on '$_row', so no merged-PR proof was checked; moving to '$_target' on the caller's word." >&2
      if [ "$_already" != 1 ]; then
        if ! bd_transition "$_row" "$_target"; then
          case "$_tr_rc" in
            5) : ;;
            6) if [ "$_tr_anon" -eq 1 ]; then echo "board release: the tracker rejected the credential but served the transition anonymously - the card may have moved; check with board show $_row" >&2; else bd_rejected release; fi ;;
            *) printf '%s\n' "board release: the tracker transition to '$_target' failed or was refused." >&2 ;;
          esac
          return 1
        fi
      fi
      bd_release_proof "$_proved (tracker already at, or moved to, '$_target'; no claim ref; merge proof not checked)"
      return $? ;;
    *) echo "board release: could not read the claim ref (remote unreachable) — nothing was changed." >&2; return 2 ;;
  esac
}

# bd_keep_open_check (SWAS-1409): reads the adapter's `open-items` (two lines, `unticked<TAB><digits>` and
# `keep-open<TAB>yes|no`, nothing else accepted). The card STAYS OPEN when the count is above 0, the kit-keep-open label
# is set, or the answer is unreadable (fail-safe): $_target becomes state.ready, $_already is recomputed against it (a
# card already at Ready gets no transition - Jira has none from a state to itself), $_kept names the reason and ONE
# `OPEN` line is printed. Otherwise nothing changes. rc 1 only when the card must stay open and state.ready is unmapped.
bd_keep_open_check() {
  _oi=$(sh "$BD_JIRA_SH" open-items "$_btbase" "$_btflavour" "$_btproject" "$_row" 2>/dev/null) || _oi=""
  _oi_n=$(bd_field "$_oi" unticked); _oi_k=$(bd_field "$_oi" keep-open)
  _oi_lines=$(printf '%s\n' "$_oi" | awk 'END{print NR}')
  case "$_oi_n" in
    '' | *[!0123456789]* | ??????????*) _oi_n="" ;;   # digits only, at most 9 (no shell-integer overflow); MUT-RLDIGIT
  esac
  case "$_oi_k" in
    yes | no) : ;;
    *) _oi_k="" ;;
  esac
  if [ "$_oi_lines" != 2 ] || [ -z "$_oi_n" ] || [ -z "$_oi_k" ]; then
    _kept=unread   # MUT-RLFAILSAFE
  elif [ "$_oi_n" -gt 0 ]; then
    _kept=count   # MUT-RLOPEN
  elif [ "$_oi_k" = yes ]; then
    _kept=label   # MUT-RLKEEP
  else
    return 0
  fi
  _rt=$(bd_tc_get state.ready)
  if [ -z "$_rt" ]; then
    printf '%s\n' "board release: OPEN, but .kit/tracker.conf has no state.ready mapping; card left as is." >&2
    return 1
  fi
  _target=$_rt
  _already=0
  [ "$(bd_field "$_pre" status-name)" = "$_target" ] && _already=1   # MUT-RLALREADY
  case "$_kept" in
    count) printf '%s\n' "board release: OPEN — '$_row' keeps $_oi_n unticked checklist item(s); card goes to '$_target'." ;;
    label) printf '%s\n' "board release: OPEN — '$_row' carries the kit-keep-open label; card goes to '$_target'." ;;
    *) printf '%s\n' "board release: OPEN — could not read the checklist on '$_row'; card goes to '$_target' (tick its items, then release --stale again)." ;;
  esac
  return 0
}

# ── move ───────────────────────────────────────────────────────────────────────────────────────
# §4.1 tokens only — the eight kit states. A raw tracker status string never reaches this verb;
# the token is resolved to the conf's own state.<token> NAME, and tracker-jira.sh resolves that
# name to the ONE matching transition's to.id (S-8). Backward moves (e.g. done -> backlog) are
# ordinary tokens here, first-class — nothing in this verb distinguishes direction.
BD_STATES='backlog ready in-progress in-review blocked released done cancelled'
bd_state_ok() {
  for _s in $BD_STATES; do [ "$1" = "$_s" ] && return 0; done
  return 1
}

# bd_transition <row> <target>: the adapter's transition with its stderr passed through unchanged; the adapter's
# rc lands in $_tr_rc (5 = a diagnosed refusal: ONE fixed sentence naming the transition screen's required fields).
# claim/release need no twin: their transition runs under board-claim.sh's `--then`, whose stderr is not captured.
bd_transition() {
  _tr_errf=$(mktemp) || { echo "board: could not create a scratch file." >&2; _tr_rc=1; return 1; }
  _tr_rc=0; _tr_anon=0
  sh "$BD_JIRA_SH" transition "$_btbase" "$_btflavour" "$_btproject" "$1" "$2" 2>"$_tr_errf" || _tr_rc=$?
  if bd_anon_wrote "$_tr_errf"; then _tr_anon=1; fi
  cat "$_tr_errf" >&2; rm -f "$_tr_errf"
  [ "$_tr_rc" -eq 0 ]
}

# bd_anon_wrote <errfile>: 0 when the adapter's rc-6 sentence in <errfile> carries its suffix "(the write may have applied
# anonymously)": Jira answered a WRITE with a 2xx but served it to an unauthenticated user, so on a project that allows anonymous
# writes the change may exist (SWAS-113 S-L1). Only that suffix decides it; nothing else of the file is read.
bd_anon_wrote() {
  grep -qF '(the write may have applied anonymously)' "$1" 2>/dev/null
}

# bd_rejected <verb> [<detail>]: the adapter answered rc 6 - Jira did not accept the credential (the response was served
# anonymously, or the login was refused; SWAS-113). The request was refused before it could change anything, so this is never
# "may have applied" UNLESS the adapter's sentence carries the anonymous-write suffix (a 2xx served to a write): the callers
# test bd_anon_wrote first and use their own may-have-applied wording. The sentence names the cure. <detail> is the adapter's sentence when it was captured, else it is above.
bd_rejected() {
  _rj_where=" (the adapter's sentence is above)"
  [ -z "${2:-}" ] || _rj_where=" - $2"
  echo "board $1: the tracker rejected the credential${_rj_where}; nothing was changed." >&2
}

# bd_mv_cell <retro|blocked-on> <path> — the text a `move` writes into one board cell (SWAS-905), read from a file the
# way `create`'s files are (bd_tf_load: a regular non-symlink file under the repo or $TMPDIR, valid UTF-8, no NUL, the
# secret-shape screen) and held to a stricter cell rule: ONE line, no control byte, 1-300 bytes, no backslash (so the
# `\|` escape board-claim.sh writes has one reading) and no backtick (so no cell can look like a row id to a looser
# parser). Sets $_mv_text. rc 2 with one fixed sentence; no byte of the file is echoed.
bd_mv_cell() {
  bd_tf_load move "$1" "$2" || return 2
  _mc_pre="board move: --$1-file"
  _mv_text=$_tf_val
  case "$_mv_text" in
    *"
"*) _mv_text=""; echo "$_mc_pre must hold exactly one line." >&2; return 2 ;;
  esac
  [ "$(printf '%s' "$_mv_text" | wc -c | tr -d ' ')" -le 300 ] || { _mv_text=""; echo "$_mc_pre must be 1..300 bytes." >&2; return 2; }
  [ "$(printf '%s' "$_mv_text" | LC_ALL=C tr -d '\040-\176\200-\377' | wc -c | tr -d ' ')" = 0 ] \
    || { _mv_text=""; echo "$_mc_pre must not hold a control byte." >&2; return 2; }
  case "$_mv_text" in
    *'\'*) _mv_text=""; echo "$_mc_pre must not hold a backslash (a pipe is written as \\| for you)." >&2; return 2 ;;
    *'`'*) _mv_text=""; echo "$_mc_pre must not hold a backtick." >&2; return 2 ;;
  esac
  # a C1 control (U+0080-U+009F), a bidirectional override or isolate (U+202A-U+202E, U+2066-U+2069) and a line or
  # paragraph separator (U+2028, U+2029) are refused: valid UTF-8, yet each makes a cell read differently from what it is.
  # A grep that cannot run (rc 2) is a refusal, never a pass.
  # and the direction marks U+200E, U+200F and U+061C (zero-width characters stay allowed)
  _mc_c1=$(printf '\302[\200-\237]'); _mc_ls=$(printf '\342\200[\250-\256]'); _mc_iso=$(printf '\342\201[\246-\251]')
  _mc_dm=$(printf '\342\200[\216\217]'); _mc_al=$(printf '\330\234')
  _mc_rc=0
  printf '%s' "$_mv_text" | LC_ALL=C grep -Eq -e "$_mc_c1" -e "$_mc_ls" -e "$_mc_iso" -e "$_mc_dm" -e "$_mc_al" || _mc_rc=$?
  [ "$_mc_rc" = 1 ] || { _mv_text=""; echo "$_mc_pre must not hold a C1 control, a bidirectional override, isolate or direction mark, or a line or paragraph separator." >&2; return 2; }
  # a hard-linked file is a second name for something else: the file read for move needs link count 1 (create is unchanged)
  _mc_n=$(ls -ld -- "$_df_phys" 2>/dev/null | awk '{print $2}')
  [ "$_mc_n" = 1 ] || { _mv_text=""; echo "$_mc_pre must have link count 1 (a hard-linked file is refused)." >&2; return 2; }
  [ -n "$(printf '%s' "$_mv_text" | tr -d ' ')" ] || { _mv_text=""; echo "$_mc_pre holds no content." >&2; return 2; }
  return 0
}

# bd_pr_ok <value> -> rc 0 when it is [1-9][0-9]{0,8}: 1-9 ASCII digits, no leading zero (errata E1). The PR number is DECLARED, NOT PROVEN:
# no forge is asked whether the pull request exists.
bd_pr_ok() {
  case "$1" in
    ''|0*|*[!0123456789]*) return 1 ;;
  esac
  [ "${#1}" -le 9 ]
}

# bd_move_md — `move` on a DECLARED md backend (SWAS-905): in-review, done (Retro/outcome from --retro-file) and blocked
# (Blocked on from --blocked-on-file). Reads $_row $_state $_retrof $_blockf from do_move. The table edit, the claim
# holder test and the post-read are board-claim.sh's `move`; this front door owns the file rule and the flag pairing.
bd_move_md() {
  _mv_text=""
  case "$_state" in
    in-review)
      { [ -z "$_retrof" ] && [ -z "$_blockf" ]; } || { echo "board move: \`in-review\` takes no cell file (--retro-file is for \`done\`, --blocked-on-file for \`blocked\`)." >&2; return 2; }
      [ -n "$_prn" ] || { echo "board move: In Review needs the PR: add --pr <number> (the PR cell is written as #<number>)." >&2; return 2; }
      bd_pr_ok "$_prn" || { echo "board move: --pr must be 1 to 9 digits with no leading zero ([1-9][0-9]{0,8})." >&2; return 2; } ;;
    done)
      [ -z "$_prn" ] || { echo "board move: --pr belongs to \`in-review\`; \`done\` takes no PR number." >&2; return 2; }
      [ -z "$_blockf" ] || { echo "board move: --blocked-on-file belongs to \`blocked\`; \`done\` takes --retro-file." >&2; return 2; }
      [ -n "$_retrof" ] || { echo "board move: \`done\` needs --retro-file <path>: the Retro/outcome cell comes from a file, and no stub is written." >&2; return 2; }
      bd_mv_cell retro "$_retrof" || return 2 ;;
    blocked)
      [ -z "$_prn" ] || { echo "board move: --pr belongs to \`in-review\`; \`blocked\` takes no PR number." >&2; return 2; }
      [ -z "$_retrof" ] || { echo "board move: --retro-file belongs to \`done\`; \`blocked\` takes --blocked-on-file." >&2; return 2; }
      [ -n "$_blockf" ] || { echo "board move: \`blocked\` needs --blocked-on-file <path>: the Blocked on cell comes from a file." >&2; return 2; }
      bd_mv_cell blocked-on "$_blockf" || return 2 ;;
    *)
      { [ -z "$_retrof" ] && [ -z "$_blockf" ] && [ -z "$_prn" ]; } || { echo "board move: \`$_state\` takes no cell file and no PR number (--retro-file is for \`done\`, --blocked-on-file for \`blocked\`, --pr for \`in-review\`)." >&2; return 2; } ;;
  esac
  # SWAS-1291: the board file is the write; judge the repo it lives in BEFORE board-claim.sh move edits it
  bd_cm_judge "board move" file "$(bd_board_path)" "it rewrites the board file" "move the card on the team's tracker" || return $?   # MUT-BD-MOVE
  set -- move "$_row" "$_state"
  [ -z "$_mv_text" ] || set -- "$@" --cell-text "$_mv_text"
  [ -z "$_prn" ] || set -- "$@" --pr "$_prn"
  sh "$BD_CLAIM_SH" "$@"
}

do_move() {
  _row=""; _state=""; _retrof=""; _blockf=""; _prn=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --pr)              [ $# -ge 2 ] || { echo "board move: --pr needs a value" >&2; return 2; }
                         [ -z "$_prn" ] || { echo "board move: --pr is given twice" >&2; return 2; }
                         _prn=$2; shift 2 ;;
      --retro-file)      [ $# -ge 2 ] || { echo "board move: --retro-file needs a value" >&2; return 2; }
                         [ -z "$_retrof" ] || { echo "board move: --retro-file is given twice" >&2; return 2; }
                         _retrof=$2; shift 2 ;;
      --blocked-on-file) [ $# -ge 2 ] || { echo "board move: --blocked-on-file needs a value" >&2; return 2; }
                         [ -z "$_blockf" ] || { echo "board move: --blocked-on-file is given twice" >&2; return 2; }
                         _blockf=$2; shift 2 ;;
      -*)                echo "board move: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; return 2 ;;
      *)                 if [ -z "$_row" ]; then _row=$1
                         elif [ -z "$_state" ]; then _state=$1
                         else echo "board move: usage: board.sh move <ROW-ID> <state> [--retro-file <path> | --blocked-on-file <path> | --pr <number>]" >&2; return 2; fi
                         shift ;;
    esac
  done
  [ -n "$_row" ] && [ -n "$_state" ] || { echo "board move: usage: board.sh move <ROW-ID> <state> [--retro-file <path> | --blocked-on-file <path> | --pr <number>]" >&2; return 2; }
  bd_require_row "$_row" || return 2
  bd_state_ok "$_state" || {
    echo "board move: '$_state' is not one of the §4.1 states ($BD_STATES)." >&2
    return 2
  }
  _be=$(bd_backend)
  case "$_be" in
    jira)
      if [ -n "$_retrof" ] || [ -n "$_blockf" ] || [ -n "$_prn" ]; then
        echo "board move: --retro-file / --blocked-on-file / --pr are for the md backend; a tracker transition carries no cell text and the tracker links the PR itself (the retro rides the PR)." >&2
        return 2
      fi
      bd_tracker_ctx || return 1
      _target=$(bd_tc_get "state.$_state")
      [ -n "$_target" ] || { echo "board move: .kit/tracker.conf has no state.$_state mapping." >&2; return 2; }
      if [ -n "$_btscope" ]; then
        # SWAS-1228: with a scope, one read first; only a card that reads in-scope yes may move (no scope: no extra call)
        _mv_pre=$(bd_read_issue "$_row") || _mv_pre=""
        bd_scope_gate move "$_mv_pre" "nothing was changed." || return 1
      fi
      if ! bd_transition "$_row" "$_target"; then
        # rc 5 = the adapter DIAGNOSED the refusal (its fixed sentence, already shown above, names the
        # screen fields); any other failure keeps the generic line.
        case "$_tr_rc" in
          5) : ;;
          6) if [ "$_tr_anon" -eq 1 ]; then echo "board move: the tracker rejected the credential but served the transition anonymously - the card may have moved; check with board show $_row" >&2; else bd_rejected move; fi ;;
          *) printf '%s\n' "board move: the tracker transition to '$_target' failed or was refused." >&2 ;;
        esac
        return 1
      fi
      _post=$(sh "$BD_JIRA_SH" get-issue "$_btbase" "$_btflavour" "$_btproject" "$_row" 2>&1) || {
        echo "board move: the transition ran but the post-read could not run — cannot prove the move." >&2
        return 1
      }
      if [ "$(bd_field "$_post" status-name)" = "$_target" ]; then
        printf '%s\n' "board move: OK — \`$_row\` -> '$_target' ($_state), proven by post-read."
        return 0
      fi
      printf '%s\n' "board move: the transition ran but the post-read did NOT prove status '$_target'." >&2
      return 1 ;;
    md)    bd_move_md; return $? ;;
    '')    echo "board move: no backend is declared, so there is no write adapter - declare \`Backlog backend: md\` in the project CLAUDE.md (incept writes it for every md project) and \`move\` edits BACKLOG.md for you." >&2; return 2 ;;
    *)     echo "board move: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
}

# ── create ─────────────────────────────────────────────────────────────────────────────────────
# `create` resolves Size/Risk through the SAME `field.*` mapping the readers use (tracker-read.sh's
# tr_field_kind: customfield_N | label:<prefix> | none | description), checks it against the create-meta
# of the issue type it is about to make, and refuses BEFORE any POST when a mapped field is not on that
# type's screen, a select value is outside its allowed set, or a mapping cannot carry the value. The
# body is a fields FRAGMENT built here with `jq -n --arg` (S-8); tracker-jira.sh merges it. Success is
# PROVEN by a get-fields post-read of the type, parent, Size and Risk (design 2026-10-01 §3c).
BD_TAB=$(printf '\t')

# bd_val_ok <value> <tr-set> <max>: non-empty, every byte inside <tr-set>, at most <max> bytes. Counted
# in bytes after a C-locale `tr -d` (a stray newline survives the delete, where `$(...)` would hide it).
bd_val_ok() {
  [ -n "$1" ] && [ "${#1}" -le "$3" ] || return 1
  [ "$(printf '%s' "$1" | LC_ALL=C tr -d "$2" | wc -c | tr -d ' ')" = 0 ]
}

# bd_type_ok <name>: tracker-conf.sh's own create.issuetype grammar, ^[A-Za-z][A-Za-z0-9 _-]{0,39}$.
bd_type_ok() {
  bd_val_ok "$1" 'A-Za-z0-9 _-' 40 || return 1
  [ -z "$(printf '%s' "$1" | cut -c1 | LC_ALL=C tr -d 'A-Za-z')" ]
}

# bd_cr_has <field-id>: 0 when the create-meta ($_cm) carries that field id on this type's screen.
bd_cr_has() {
  [ -n "$(printf '%s\n' "$_cm" | awk -F'\t' -v f="$1" '$2 == f { print "y"; exit }')" ]
}

# bd_cr_note <field-id> <expected>: remember what the post-read must show; the id is read back once.
bd_cr_note() {
  _cr_expect="$_cr_expect
$1	$2"
  case " $_cr_ids " in
    *" $1 "*) : ;;
    *) _cr_ids="$_cr_ids $1" ;;
  esac
}

# bd_cr_wrong_screen <name> <field-id>: the named refusal when a mapped customfield is not on this type's screen.
bd_cr_wrong_screen() {
  _ws_own=$(printf '%s\n' "$_cm" | awk -F'\t' -v n="$1" 'tolower($4) == n { print $2; exit }')
  if [ -n "$_ws_own" ]; then
    echo "board create: field.$1=$2 is not on the create screen of issue type '$_type'; that type's own $1 field is $_ws_own - repoint field.$1=$_ws_own, or create the conf's own type (--type). A per-type map is TRACKER-FIELD-MAP-PER-ISSUE-TYPE." >&2
  else
    echo "board create: field.$1=$2 is not on the create screen of issue type '$_type', and that type has no field named '$1' - run \`sh conformance/tracker-contract.sh --fields\` to see each type's ids." >&2
  fi
}

# bd_cr_custom <name> <customfield_N> <value>: a select (option) is written {"value": <canonical allowed
# value>} (case-insensitive match, so `low` becomes `Low`); a string as-is; any other schema type refused.
bd_cr_custom() {
  bd_cu_value create "$1" "$2" "$3" || return $?
  case "$_cu_schema" in
    option) _frag=$(printf '%s' "$_frag" | jq -c --arg id "$2" --arg v "$_cu_val" '. + {($id): {value: $v}}') ;;
    *)      _frag=$(printf '%s' "$_frag" | jq -c --arg id "$2" --arg v "$_cu_val" '. + {($id): $v}') ;;
  esac
  bd_cr_note "$2" "$_cu_val"
}

# bd_cu_value <verb> <name> <customfield_N> <value>: the ONE select/string resolver, shared by `create` (against the
# type's create-meta) and `edit` (against the card's editmeta) - both hand it the meta lines in $_cm (column 2 the field
# id, 3 the schema type, 5 the `|`-joined allowed values). Sets $_cu_schema (option|string) and $_cu_val (the canonical
# allowed value for a select, matched case-insensitively). rc 2 with a sentence naming <verb> on any refusal.
bd_cu_value() {
  _cu_line=$(printf '%s\n' "$_cm" | awk -F'\t' -v f="$3" '$2 == f { print; exit }')
  if [ -z "$_cu_line" ]; then
    if [ "$1" = create ]; then bd_cr_wrong_screen "$2" "$3"; else echo "board $1: field.$2=$3 is not editable on this card (it is absent from the card's editmeta) - nothing was changed." >&2; fi
    return 2
  fi
  bd_val_ok "$4" 'A-Za-z0-9 _.-' 64 || { echo "board $1: --$2 must match [A-Za-z0-9 _.-]{1,64}." >&2; return 2; }
  _cu_schema=$(printf '%s' "$_cu_line" | cut -f3)
  case "$_cu_schema" in
    option)
      _cu_allowed=$(printf '%s' "$_cu_line" | cut -f5)
      _cu_val=$(printf '%s\n' "$_cu_allowed" | awk -F'|' -v v="$4" 'BEGIN { lv = tolower(v) } { for (i = 1; i <= NF; i++) if (tolower($i) == lv) { print $i; exit } }')
      [ -n "$_cu_val" ] || { echo "board $1: --$2 '$4' is not an allowed value of $3; allowed: $(printf '%s' "$_cu_allowed" | sed 's/|/, /g') (printable ASCII only)." >&2; return 2; }
      ;;
    string) _cu_val=$4 ;;
    *) echo "board $1: field.$2=$3 has schema type '$_cu_schema'; board $1 writes only a select (option) or string field." >&2; return 2 ;;
  esac
  return 0
}

# bd_cr_label <name> <prefix> <value>: the label `<prefix>:<value>`, the value in the reader's own grammar.
bd_cr_label() {
  bd_val_ok "$3" 'A-Za-z0-9_-' 32 || { echo "board create: --$1 must match [A-Za-z0-9_-]{1,32} to be written as the label '$2:<value>' the readers count." >&2; return 2; }
  bd_cr_has labels || { echo "board create: issue type '$_type' has no labels field on its create screen, so field.$1=label:$2 cannot be written." >&2; return 2; }
  _frag=$(printf '%s' "$_frag" | jq -c --arg l "$2:$3" '.labels = ((.labels // []) + [$l])')
  _cr_labels="$_cr_labels $2:$3"
  bd_cr_note labels ""
}

# bd_cr_field <name> <value>: one of Size/Risk. An empty value is not asked for. A mapping that is none,
# description or absent refuses the value (never a silent drop).
bd_cr_field() {
  [ -n "$2" ] || return 0
  _fm=$(bd_tc_get "field.$1")
  case "$_fm" in
    customfield_*) bd_cr_custom "$1" "$_fm" "$2" ;;
    label:*)       bd_cr_label "$1" "${_fm#label:}" "$2" ;;
    *) echo "board create: field.$1 is not mapped to a writable field (conf has '${_fm:-unset}') - map it to customfield_N or label:<prefix> in .kit/tracker.conf, or drop --$1." >&2; return 2 ;;
  esac
}

# bd_cr_parent / bd_cr_desc: --parent and --description, each only when the type's screen carries the field.
bd_cr_parent() {
  [ -n "$_parent" ] || return 0
  bd_cr_has parent || { echo "board create: issue type '$_type' has no parent field on its create screen (Data Center links an epic via Epic Link, which board create does not write) - drop --parent and link the card by hand." >&2; return 2; }
  _frag=$(printf '%s' "$_frag" | jq -c --arg k "$_parent" '. + {parent: {key: $k}}')
  bd_cr_note parent "$_parent"
}
bd_cr_desc() {
  [ -n "$_desc" ] || return 0
  bd_cr_has description || { echo "board create: issue type '$_type' has no description field on its create screen." >&2; return 2; }
  bd_cr_text "$_desc" || return 1
  _frag=$(printf '%s' "$_frag" | jq -c --argjson d "$_jv" '. + {description: $d}')
}

# bd_cr_metric: --metric, written to the conf's field.metric through the text shaper (ADF on Cloud, a plain string on
# Data Center), only when that field is mapped to a customfield_N and is on the type's screen. Unmapped is refused
# (never a silent drop), naming the conf line. The post-read proves the field is present (the text kind's proof).
bd_cr_metric() {
  [ -n "$_metric" ] || return 0
  _mt_id=$(bd_tc_get field.metric)
  case "$_mt_id" in
    customfield_*) : ;;
    *) echo "board create: --metric / --metric-file needs field.metric=customfield_N in .kit/tracker.conf (conf has '${_mt_id:-unset}') - add that line, or drop the metric; nothing was created." >&2; return 2 ;;
  esac
  bd_cr_has "$_mt_id" || { bd_cr_wrong_screen metric "$_mt_id"; return 2; }
  bd_cr_text "$_metric" || return 1
  _frag=$(printf '%s' "$_frag" | jq -c --arg id "$_mt_id" --argjson d "$_jv" '. + {($id): $d}')
  bd_cr_present "$_mt_id"
}

# bd_cr_user_labels: the --label values, appended to .labels (any size:/risk: label is already there).
bd_cr_user_labels() {
  [ -n "$_labels" ] || [ -n "$_btscope" ] || return 0
  if [ -n "$_btscope" ]; then
    # SWAS-1228: with a scope the card ALWAYS carries the scope label; a type with no labels field is refused, by name
    bd_cr_has labels || { echo "board create: issue type '$_type' has no labels field on its create screen, so the scope label '$_btscope' (scope.label) cannot be written; nothing was created - use a type whose create screen has labels (--type)." >&2; return 2; }
    _frag=$(printf '%s' "$_frag" | jq -c --arg l "$_btscope" '.labels = ((.labels // []) + [$l])')
    _cr_labels="$_cr_labels $_btscope"
  else
    bd_cr_has labels || { echo "board create: issue type '$_type' has no labels field on its create screen, so --label cannot be written." >&2; return 2; }
  fi
  while IFS= read -r _ul; do
    [ -n "$_ul" ] || continue
    [ "$_ul" != "$_btscope" ] || continue   # the scope label is already added once above
    _frag=$(printf '%s' "$_frag" | jq -c --arg l "$_ul" '.labels = ((.labels // []) + [$l])')
    _cr_labels="$_cr_labels $_ul"
  done <<EOF_UL
$_labels
EOF_UL
  bd_cr_note labels ""
}

# bd_cr_text <text>: the Jira text shape, into $_jv — ADF paragraphs on Cloud, a plain string on Data Center.
# The ONE shaper: --description and a required `text` (textarea) field both go through it.
bd_cr_text() {
  if [ "$_btflavour" = datacenter ]; then
    _jv=$(jq -nc --arg v "$1" '$v')
  else
    _jv=$(jq -nc --arg v "$1" '{type: "doc", version: 1, content: ($v | split("\n") | map({type: "paragraph", content: (if . == "" then [] else [{type: "text", text: .}] end)}))}')
  fi
}

# bd_cr_prove <key>: the post-read — every value we wrote must read back EXACTLY. A mismatch names the key
# (the card exists; this verb does not delete on a failed proof, it could delete the wrong thing).
bd_cr_prove() {
  # shellcheck disable=SC2086  # _cr_ids is a space-separated list of closed-grammar field ids
  _pv_post=$(sh "$BD_JIRA_SH" get-fields "$_btbase" "$_btflavour" "$_btproject" "$1" $_cr_ids 2>&1) || {
    echo "board create: created '$1' but the post-read could not run - cannot prove its type, parent, Size and Risk (the card exists)." >&2
    return 1
  }
  while IFS="$BD_TAB" read -r _pv_id _pv_want; do
    [ -n "$_pv_id" ] && [ "$_pv_id" != labels ] || continue
    _pv_got=$(bd_field "$_pv_post" "$_pv_id")
    [ "$_pv_got" = "$_pv_want" ] || { echo "board create: created '$1' but the post-read did NOT prove $_pv_id = '$_pv_want' (read '$(printf '%s' "$_pv_got" | tr -cd '\40-\176' | cut -c1-64)') - the card exists, fix or delete it by hand." >&2; return 1; }
  done <<EOF_PV
$_cr_expect
EOF_PV
  for _pv_pres in $_cr_present; do
    [ -n "$(bd_field "$_pv_post" "$_pv_pres")" ] \
      || { echo "board create: created '$1' but the post-read did NOT prove $_pv_pres is present (it read back empty) - the card exists, fix or delete it by hand." >&2; return 1; }
  done
  for _pv_lab in $_cr_labels; do
    case " $(bd_field "$_pv_post" labels) " in
      *" $_pv_lab "*) : ;;
      *) echo "board create: created '$1' but the post-read did NOT prove the label '$_pv_lab' - the card exists, fix or delete it by hand." >&2; return 1 ;;
    esac
  done
}

# bd_cr_meta: read the create type's create-meta into $_cm and its numeric id into $_type_id. The adapter's rc
# is a contract: 3 = the type is not in the project, 4 = the name is ambiguous, anything else non-zero =
# unverified (its own fixed sentence is shown — a credential or transport refusal is NOT "type absent").
bd_cr_meta() {
  _cm_errf=$(mktemp) || { echo "board create: could not create a scratch file." >&2; return 1; }
  _cm_rc=0
  _cm=$(sh "$BD_JIRA_SH" create-meta "$_btbase" "$_btflavour" "$_btproject" "$_type" 2>"$_cm_errf") || _cm_rc=$?
  _cm_err=$(tr '\n' ' ' < "$_cm_errf" | tr -cd '\40-\176' | cut -c1-200); rm -f "$_cm_errf"
  case "$_cm_rc" in
    0) : ;;
    3) echo "board create: issue type '$_type' is not in project $_btproject (or the token lacks Create permission in this project) - set create.issuetype in .kit/tracker.conf (or pass --type) to one of its types; \`sh conformance/tracker-contract.sh --fields\` lists them." >&2; return 2 ;;
    4) echo "board create: issue type name '$_type' is ambiguous in project $_btproject (more than one type carries it) - rename one in Jira; nothing was created." >&2; return 2 ;;
    6) bd_rejected create "${_cm_err:-the adapter reported the rejection}"; return 1 ;;
    *) echo "board create: could not read the create-meta of '$_type' - ${_cm_err:-unverified}; nothing was created." >&2; return 1 ;;
  esac
  _type_id=$(printf '%s\n' "$_cm" | awk -F'\t' '$1 == "#type-id" { print $2; exit }')
  case "$_type_id" in
    ''|*[!0-9]*) echo "board create: the create-meta carried no numeric type id (unverified); nothing was created." >&2; return 1 ;;
  esac
}

# ── required fields (TRACKER-REQUIRED-FIELDS-DISCOVERY) ─────────────────────────────────────────
# The adapter's `required-fields` lists what the project demands of this type beyond what the kit already
# sends. Each is covered (a value is ALREADY in the fragment), filled from `--field <id>=<value>` or the
# conf's `create.<id>=<value>`, or REFUSED — every miss reported in one run, then ZERO POSTs. The key/value
# grammar is tracker-conf.sh's (`check-create`/`get-prefix`), never a second copy here.

bd_disp() { printf '%s' "$1" | tr -cd '\40-\176' | cut -c1-64; }

# bd_cr_miss <what> [<tail>]: one refusal line; the verb exits 1 once every required field was looked at.
bd_cr_miss() {
  echo "board create: $1; nothing was created.${2:+ $2}" >&2
  _cr_missed=1
}

# bd_wck_has <id>: 0 when the adapter's writable-create-keys ($_wck) admits that fragment key.
bd_wck_has() {
  case "$1" in
    customfield_*)
      _wk=${1#customfield_}
      case "$_wk" in ''|*[!0-9]*) return 1 ;; esac
      [ "${#_wk}" -le 10 ] || return 1
      printf '%s\n' "$_wck" | grep -qxF 'customfield_N' ;;
    *) printf '%s\n' "$_wck" | grep -qxF -e "$1" ;;
  esac
}

# bd_cr_flag_for <id>: the CLI flag that fills this id (parent/description/Size/Risk), or nothing.
bd_cr_flag_for() {
  case "$1" in
    description) echo '--description <text>'; return 0 ;;
    parent)      echo '--parent <KEY>'; return 0 ;;
  esac
  [ "$1" != "$(bd_tc_get field.metric)" ] || { echo '--metric <text>'; return 0; }
  [ "$1" != "$(bd_tc_get field.size)" ] || { echo '--size <s>'; return 0; }
  [ "$1" != "$(bd_tc_get field.risk)" ] || { echo '--risk <r>'; return 0; }
  return 0
}

# bd_date_ok <value>: YYYY-MM-DD with a real month and a 01-31 day.
bd_date_ok() {
  case "$1" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) : ;; *) return 1 ;; esac
  _dm=${1#*-}; _dd=${_dm#*-}; _dm=${_dm%%-*}
  case "$_dm" in 0[1-9]|1[0-2]) : ;; *) return 1 ;; esac
  case "$_dd" in 0[1-9]|[12][0-9]|3[01]) return 0 ;; esac
  return 1
}

# bd_cr_json <kind> <value>: the value shaped for its kind into $_jv (compact JSON, built with jq --arg only);
# rc 1 with $_jwhy when the value cannot be that kind. `id:<N>` selects the id form where a kind has one.
bd_cr_json() {
  _jid=""
  case "$2" in id:*) _jid=${2#id:} ;; esac
  case "$1" in
    option|option-array|priority|component-array|version-array) : ;;
    *) [ -z "$_jid" ] || { _jwhy="id:<N> applies only to option, priority, component and version fields"; return 1; } ;;
  esac
  case "$1" in
    string|team) _jp='$v' ;;
    text) bd_cr_text "$2"; return 0 ;;
    number)
      case "$2" in ''|*[!0-9.-]*) _jwhy="'$(bd_disp "$2")' is not a number"; return 1 ;; esac
      jq -nc --arg v "$2" '$v | tonumber' >/dev/null 2>&1 || { _jwhy="'$(bd_disp "$2")' is not a number"; return 1; }
      _jp='$v | tonumber' ;;
    date) bd_date_ok "$2" || { _jwhy="'$(bd_disp "$2")' is not a date (YYYY-MM-DD)"; return 1; }; _jp='$v' ;;
    option)          _jp='if $id != "" then {id: $id} else {value: $v} end' ;;
    option-array)    _jp='[if $id != "" then {id: $id} else {value: $v} end]' ;;
    string-array)
      case "$2" in *' '*) _jwhy="a label cannot contain a space"; return 1 ;; esac
      _jp='[$v]' ;;
    priority)        _jp='if $id != "" then {id: $id} else {name: $v} end' ;;
    component-array|version-array) _jp='[if $id != "" then {id: $id} else {name: $v} end]' ;;
    user) if [ "$_btflavour" = datacenter ]; then _jp='{name: $v}'; else _jp='{accountId: $v}'; fi ;;
    *) _jwhy="its kind '$(bd_disp "$1")' is not one the kit can write"; return 1 ;;
  esac
  _jv=$(jq -nc --arg v "$2" --arg id "$_jid" "$_jp") || { _jwhy="the value could not be shaped"; return 1; }
}

# bd_cr_member: a literal value of an option/priority/component/version field must be one Jira listed.
# An incomplete (truncated) or empty list cannot prove a miss: NOTE and let Jira decide. id:<N> is unchecked.
bd_cr_member() {
  case "$_rq_kind" in option|option-array|priority|component-array|version-array) : ;; *) return 0 ;; esac
  case "$_rq_val" in id:*) return 0 ;; esac
  if [ "$_rq_comp" != complete ] || [ -z "$_rq_allowed" ]; then
    echo "board create: NOTE - the allowed values of $_rq_disp are incomplete, so '$(bd_disp "$_rq_val")' is not checked against them (Jira decides)." >&2
    return 0
  fi
  printf '%s\n' "$_rq_allowed" | tr '|' '\n' | grep -qxF -e "$_rq_val" && return 0
  bd_cr_miss "$_rq_disp has no allowed value '$(bd_disp "$_rq_val")' (from $_rq_src)" "Pick one (allowed: $(printf '%s' "$_rq_allowed" | sed 's/|/, /g' | cut -c1-80))."
  return 1
}

# bd_cr_apply: check the value against the allowed set, shape it by kind, merge it into the fragment.
bd_cr_apply() {
  bd_cr_member || return 0
  bd_cr_json "$_rq_kind" "$_rq_val" || { bd_cr_miss "$_rq_disp: $_jwhy (from $_rq_src)"; return 0; }
  _frag=$(printf '%s' "$_frag" | jq -c --arg k "$_rq_id" --argjson v "$_jv" '. + {($k): $v}') \
    || { bd_cr_miss "$_rq_disp could not be added to the request"; return 0; }
  bd_cr_expect
}

# bd_cr_present <field-id>: remember that the post-read must show SOMETHING for this field (not a particular value).
bd_cr_present() {
  case " $_cr_ids " in
    *" $1 "*) : ;;
    *) _cr_ids="$_cr_ids $1" ;;
  esac
  _cr_present="$_cr_present $1"
}

# bd_cr_expect: register the value just filled so bd_cr_prove reads it back. Exact for string, number, date,
# team, user, priority, component/version names, option values and string arrays (what the adapter's get-fields
# renders). PRESENCE only for a text field (the adapter renders its content as the word `present`) and for any
# id:<N> value (get-fields renders an option's value or a priority's name, not the id it was written by).
bd_cr_expect() {
  case "$_rq_kind:$_rq_val" in
    text:*|*:id:*) bd_cr_present "$_rq_id"; return 0 ;;
    number:*) bd_cr_note "$_rq_id" "$(jq -nc --arg v "$_rq_val" '$v | tonumber | tostring' | tr -d '"')"; return 0 ;;
    string-array:*)
      if [ "$_rq_id" = labels ]; then _cr_labels="$_cr_labels $_rq_val"; bd_cr_note labels ""; return 0; fi ;;
  esac
  bd_cr_note "$_rq_id" "$_rq_val"
}

# bd_cr_one: resolve ONE required line (the _rq_* vars) — covered, flag, unsupported, not writable, --field,
# conf default, prompt, or unmapped. Never exits the verb: a miss is recorded and the next field is still read.
bd_cr_one() {
  _rq_disp="'$(bd_disp "$_rq_name")' ($(bd_disp "$_rq_id"))"
  _rq_fv=$(bd_field "$_cr_fields" "$_rq_id")
  if printf '%s' "$_frag" | jq -e --arg k "$_rq_id" 'has($k)' >/dev/null 2>&1; then
    [ -z "$_rq_fv" ] || bd_cr_miss "--field $_rq_id sets a value a flag already sets (--size/--risk/--parent/--description) - drop one"
    return 0
  fi
  _rq_flag=$(bd_cr_flag_for "$_rq_id")
  if [ -n "$_rq_flag" ]; then bd_cr_miss "the project requires $_rq_disp - pass $_rq_flag"; return 0; fi
  if [ "$_rq_kind" = unsupported ]; then
    bd_cr_miss "the project requires $_rq_disp, a field the kit cannot write (its schema type is not one board create supports)" "Give it a default in Jira, or make it optional there."; return 0
  fi
  if ! bd_wck_has "$_rq_id"; then
    bd_cr_miss "the project requires $_rq_disp, which this adapter cannot write (writable: $(printf '%s' "$_wck" | tr '\n' ' ' | sed 's/ $//'))" "Give it a default in Jira, or make it optional there."; return 0
  fi
  _rq_src=--field; _rq_val=$_rq_fv
  if [ -z "$_rq_val" ]; then
    _rq_src=".kit/tracker.conf"; _rq_val=$(bd_field "$_cr_defaults" "create.$_rq_id")
    case "$_rq_val" in
      '') _rq_allow=""; [ -z "$_rq_allowed" ] || _rq_allow=" (allowed: $(printf '%s' "$_rq_allowed" | sed 's/|/, /g' | cut -c1-80))"
          bd_cr_miss "the project requires $_rq_disp and .kit/tracker.conf does not map it" "Add the line 'create.$_rq_id=<value>'$_rq_allow to .kit/tracker.conf, or 'create.$_rq_id=prompt' - the value is your team's: read the project CLAUDE.md, and if it is silent ask the owner; use prompt for a per-card value"
          return 0 ;;
      prompt) bd_cr_miss "$_rq_disp needs a value for this card - pass --field $_rq_id=<value> (.kit/tracker.conf says prompt; the value is your team's: read the project CLAUDE.md, and if it is silent ask the owner)"; return 0 ;;
    esac
  fi
  bd_cr_apply
}

# bd_cr_fields_ok: every --field pair must name a writable key that is a REQUIRED field of this type.
bd_cr_fields_ok() {
  while IFS="$BD_TAB" read -r _ff_id _ff_val; do
    [ -n "$_ff_id" ] || continue
    if ! bd_wck_has "$_ff_id"; then
      bd_cr_miss "--field $_ff_id is not a writable create key (writable: $(printf '%s' "$_wck" | tr '\n' ' ' | sed 's/ $//'))"; continue
    fi
    [ -n "$(printf '%s\n' "$_rf" | awk -F'\t' -v f="$_ff_id" '$1 == f { print "y"; exit }')" ] \
      || bd_cr_miss "--field $_ff_id is not a required field of issue type '$_type' (the kit fills only required fields; Size/Risk/parent/description have their own flags)"
  done <<EOF_FF
$_cr_fields
EOF_FF
}

# bd_cr_dropped: the adapter's `#dropped<TAB><n>` sentinel = n required fields it could not name (a bad fieldId):
# the create cannot be proven complete, so it is refused (fail closed), never guessed.
bd_cr_dropped() {
  _dr_n=$(printf '%s\n' "$_rf" | awk -F'\t' '$1 == "#dropped" { print $2; exit }')
  case "$_dr_n" in ''|0|*[!0-9]*) return 0 ;; esac
  bd_cr_miss "unverified: the tracker reported $_dr_n required field(s) the kit cannot name"
}

# bd_cr_notes: a conf create.<token> that board create will not write is NOTEd, never silently dropped —
# description/parent are filled only by their flags; any other token must be a REQUIRED field of this type.
bd_cr_notes() {
  while IFS="$BD_TAB" read -r _nt_key _nt_rest; do
    [ -n "$_nt_key" ] || continue
    _nt_tok=${_nt_key#create.}
    case "$_nt_tok" in
      description) echo "board create: NOTE: create.description is ignored - description is filled only by --description <text>." >&2 ;;
      parent) echo "board create: NOTE: create.parent is ignored - parent is filled only by --parent <KEY>." >&2 ;;
      *) [ -n "$(printf '%s\n' "$_rf" | awk -F'\t' -v f="$_nt_tok" '$1 == f { print "y"; exit }')" ] \
           || echo "board create: NOTE: create.$(bd_disp "$_nt_tok") is not required by '$(bd_disp "$_type")'; not written." >&2 ;;
    esac
  done <<EOF_NT
$_cr_defaults
EOF_NT
}

# bd_cr_required: ask the adapter what $_type requires and what it can write, then resolve every line.
# rc 0 = nothing missing (the fragment now carries every filled value); rc 1 = refused, nothing POSTed.
bd_cr_required() {
  _wck=$(sh "$BD_JIRA_SH" writable-create-keys 2>/dev/null) || _wck=""
  [ -n "$_wck" ] || { echo "board create: the adapter reported no writable create keys (unverified); nothing was created." >&2; return 1; }
  _rf_errf=$(mktemp) || { echo "board create: could not create a scratch file." >&2; return 1; }
  _rf_rc=0
  _rf=$(sh "$BD_JIRA_SH" required-fields "$_btbase" "$_btflavour" "$_btproject" "$_type" 2>"$_rf_errf") || _rf_rc=$?
  _rf_err=$(tr '\n' ' ' < "$_rf_errf" | tr -cd '\40-\176' | cut -c1-200); rm -f "$_rf_errf"
  if [ "$_rf_rc" -eq 6 ]; then bd_rejected create "${_rf_err:-the adapter reported the rejection}"; return 1; fi
  [ "$_rf_rc" -eq 0 ] || { echo "board create: could not read the required fields of '$_type' - ${_rf_err:-unverified}; nothing was created." >&2; return 1; }
  _cr_defaults=$(sh "$BD_CONF_SH" get-prefix create. "$(bd_conf_path)" 2>/dev/null) || _cr_defaults=""
  _cr_missed=0
  bd_cr_dropped
  bd_cr_notes
  bd_cr_fields_ok
  while IFS= read -r _rq_line; do
    case "$_rq_line" in ''|'#'*) continue ;; esac
    _rq_id=$(printf '%s' "$_rq_line" | cut -f1); _rq_kind=$(printf '%s' "$_rq_line" | cut -f2)
    _rq_name=$(printf '%s' "$_rq_line" | cut -f3); _rq_allowed=$(printf '%s' "$_rq_line" | cut -f4)
    _rq_comp=$(printf '%s' "$_rq_line" | cut -f5)
    bd_cr_one
  done <<EOF_RF
$_rf
EOF_RF
  [ "$_cr_missed" -eq 0 ]
}

# bd_create_jira: the jira arm — type, create-meta, resolve every field, POST once, prove.
bd_create_jira() {
  bd_tracker_ctx || return 1
  command -v jq >/dev/null 2>&1 || { echo "board create: jq is required for create (install jq)." >&2; return 2; }
  [ -n "$_type" ] || _type=$(bd_tc_get create.issuetype)
  [ -n "$_type" ] || _type=Task
  bd_type_ok "$_type" || { echo "board create: the issue type must match ^[A-Za-z][A-Za-z0-9 _-]{0,39}\$." >&2; return 2; }
  bd_cr_meta || return $?
  _frag='{}'; _cr_expect=""; _cr_ids=""; _cr_labels=""; _cr_present=""
  bd_cr_note issuetype "$_type"
  bd_cr_field size "$_size" || return $?
  bd_cr_field risk "$_risk" || return $?
  bd_cr_parent || return $?
  bd_cr_desc || return $?
  bd_cr_metric || return $?
  bd_cr_user_labels || return $?
  bd_cr_required || return 1
  # created BY the numeric id create-meta resolved (never an ambiguous name); the fragment rides STDIN, not argv
  _cr_crc=0
  _cr_errf=$(mktemp) || { echo "board create: could not create a scratch file." >&2; return 1; }
  _key=$(printf '%s' "$_frag" | sh "$BD_JIRA_SH" create "$_btbase" "$_btflavour" "$_btproject" "$_title" "$_type_id" - 2>"$_cr_errf") || _cr_crc=$?
  cat "$_cr_errf" >&2; _cr_anon=0
  if bd_anon_wrote "$_cr_errf"; then _cr_anon=1; fi
  rm -f "$_cr_errf"
  if [ "$_cr_crc" -eq 6 ]; then
    if [ "$_cr_anon" -eq 1 ]; then echo "board create: the tracker rejected the credential but served the create anonymously - a card may have been created; check the board before re-running." >&2
    else bd_rejected create; fi
    return 1
  fi
  if [ "$_cr_crc" -ne 0 ]; then
    echo "board create: the tracker create request failed or was refused (a workflow validator may require a field create-meta does not report; see tracker-contract.sh --fields)." >&2
    return 1
  fi
  bd_row_ok "$_key" || { echo "board create: the tracker returned a key outside the id grammar." >&2; return 1; }
  bd_cr_prove "$_key" || return 1
  echo "board create: OK — created \`$_key\`, proven by post-read."
  printf '%s\n' "$_key"
}

# bd_field_arg <token=value>: one --field, validated by tracker-conf.sh's own create.<token>=<value> grammar
# (`check-create` — the one grammar, not a copy here) and appended to $_cr_fields as `token<TAB>value`.
bd_field_arg() {
  case "$1" in
    *=*) : ;;
    *) echo "board create: --field needs <token>=<value> (got '$(bd_disp "$1")')" >&2; return 2 ;;
  esac
  _fa_k=${1%%=*}; _fa_v=${1#*=}
  [ "$_fa_v" != prompt ] || { echo "board create: --field $(bd_disp "$_fa_k")=prompt is not a value - pass the real one (read the project CLAUDE.md, or ask the owner)" >&2; return 2; }
  _fa_err=$(sh "$BD_CONF_SH" check-create "$_fa_k" "$_fa_v" 2>&1 >/dev/null) || { echo "board create: --field: ${_fa_err#refused: }" >&2; return 2; }
  [ -z "$(bd_field "$_cr_fields" "$_fa_k")" ] || { echo "board create: --field $_fa_k is given twice - one value per field" >&2; return 2; }
  _cr_fields="$_cr_fields$_fa_k$BD_TAB$_fa_v
"
}

# bd_label_arg <name>: one --label (repeatable, at most 10), each ^[A-Za-z0-9_.:-]{1,64}$, collected in $_labels one per
# line. A label rides the `labels` field the adapter already allowlists; it is appended to whatever size:/risk: labels the
# field map writes, and is read back by bd_cr_prove.
bd_label_arg() {
  bd_val_ok "$1" 'A-Za-z0-9_.:-' 64 || { echo "board create: --label must match [A-Za-z0-9_.:-]{1,64} (no space)." >&2; return 2; }
  if [ -n "$_btscope" ]; then
    [ "$_label_n" -lt 9 ] || { echo "board create: at most 9 --label values (the scope label '$_btscope' is added for you, so the total stays 10)." >&2; return 2; }
  else
    [ "$_label_n" -lt 10 ] || { echo "board create: at most 10 --label values." >&2; return 2; }
  fi
  _label_n=$((_label_n + 1))
  _labels="$_labels$1
"
}

# ── --description-file (BOARD-EDIT-SHOW-VERB, design 2026-10-09 §2.3) ─────────────────────────────────────────
# The sanctioned form for text the guard's scan cannot judge (`<`, `|`, `;`, `$`, apostrophes, control-plane names): the
# bytes never ride the command line. Inline `--description "$(cat x)"` is declined by the guard, so a file option is a NEW way
# to send a local file's bytes to the tracker - hence the containment below. It is a speed bump, stated as one: the credential
# is already in the session's environment and the egress control is a network allowlist.

# bd_df_under <physical-path> <root>: 0 when the path is under the root and NO component below the root starts with a dot
# (.ssh, .aws, .env, .kit, .git). A root of `/` is never a root.
bd_df_under() {
  [ "$2" != / ] || return 1
  case "$1" in
    "$2"/*) : ;;
    *) return 1 ;;
  esac
  case "/${1#"$2"/}" in
    */.*) return 1 ;;
  esac
  return 0
}

# bd_df_contained <physical-path>: under the repo root, or under $TMPDIR (/tmp when unset) - both resolved physically.
bd_df_contained() {
  _dc_root=$(CDPATH='' cd -- "$(bd_root)" 2>/dev/null && pwd -P) || _dc_root=""
  _dc_tmp=$(CDPATH='' cd -- "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P) || _dc_tmp=""
  if [ -n "$_dc_root" ] && bd_df_under "$1" "$_dc_root"; then return 0; fi
  if [ -n "$_dc_tmp" ] && bd_df_under "$1" "$_dc_tmp"; then return 0; fi
  return 1
}

# bd_df_secret <physical-path>: 0 when the file holds a private-key header or a well-known token shape (the secret scan's
# own families). The content is never echoed; the caller prints one fixed sentence.
bd_df_secret() {
  head -c 32001 "$1" | LC_ALL=C grep -Eq \
    -e '-----BEGIN [A-Z ]*PRIVATE KEY' \
    -e 'gh[pousr]_[A-Za-z0-9]{30,}' \
    -e 'github_pat_[A-Za-z0-9_]{20,}' \
    -e 'AKIA[0-9A-Z]{16}' \
    -e 'xox[abprs]-[A-Za-z0-9-]{10,}' \
    -e 'ATATT[A-Za-z0-9_=-]{20,}' \
    -e 'sk-ant-[A-Za-z0-9_-]{20,}' \
    -e 'AIza[0-9A-Za-z_-]{35}' \
    -e 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.'
}

# bd_tf_load <verb> <kind> <path>: reads the file into $_tf_val (trailing newlines trimmed - an editor's final newline is not
# content). kind is description, title or metric (BOARD-TEXT-FILE-FORMS, design 2026-10-10 §2.1) and names the flag:
# --description-file / --title-file / --metric-file. Regular file, not a symlink, readable, physical path inside the
# containment, 1..32000 bytes, no NUL, valid UTF-8, no secret shape; a title is also exactly one line of the inline --title
# grammar. Read bounded (head -c). rc 2 with ONE fixed sentence on any refusal; no byte of the file or its path is echoed.
bd_tf_load() {
  _df_v=$1; _tf_kind=$2; _df_p=$3
  _df_pre="board $_df_v: --$_tf_kind-file"
  _tf_val=""
  # every byte of the path must be printable ASCII (a newline included): counted with wc -c, never a residue test
  [ -n "$_df_p" ] && [ "$(printf '%s' "$_df_p" | LC_ALL=C tr -cd '\040-\176' | wc -c | tr -d ' ')" = "$(printf '%s' "$_df_p" | wc -c | tr -d ' ')" ] \
    || { echo "$_df_pre needs a path of printable ASCII characters (no newline or control byte)." >&2; return 2; }
  _df_dir=$(CDPATH='' cd -- "$(dirname -- "$_df_p")" 2>/dev/null && pwd -P) || { echo "$_df_pre must be a readable regular file." >&2; return 2; }
  _df_phys="$_df_dir/$(basename -- "$_df_p")"
  # -L and -f on the EXACT path that is read below
  if [ -L "$_df_phys" ]; then echo "$_df_pre must not be a symlink." >&2; return 2; fi
  { [ -f "$_df_phys" ] && [ -r "$_df_phys" ]; } || { echo "$_df_pre must be a readable regular file." >&2; return 2; }
  bd_df_contained "$_df_phys" \
    || { echo "$_df_pre must sit under the repo root or \$TMPDIR, and no path component below that may start with a dot; on macOS make the file with mktemp \"\${TMPDIR:-/tmp}/x.XXXXXX\" (a bare mktemp ignores TMPDIR)." >&2; return 2; }
  # the file is read ONCE, bounded, into a private mode-600 copy; every check and the content come from that copy
  _df_tmp=$( umask 077; mktemp ) || { echo "$_df_pre could not create a scratch file." >&2; return 2; }
  trap 'rm -f "$_df_tmp"' EXIT
  trap 'rm -f "$_df_tmp"; exit 130' INT
  trap 'rm -f "$_df_tmp"; exit 143' TERM
  _df_rc=0
  head -c 32001 "$_df_phys" > "$_df_tmp" 2>/dev/null || _df_rc=2
  if [ "$_df_rc" -eq 0 ]; then bd_tf_check "$_df_tmp" || _df_rc=$?; fi
  rm -f "$_df_tmp"
  trap - EXIT INT TERM
  return "$_df_rc"
}

# bd_tf_check <copy>: the content checks, all on the private copy. Sets $_tf_val. rc 2 + one fixed sentence on any refusal.
bd_tf_check() {
  _df_n=$(wc -c < "$1" | tr -d ' ')
  { [ "$_df_n" -ge 1 ] && [ "$_df_n" -le 32000 ]; } || { echo "$_df_pre must be 1..32000 bytes." >&2; return 2; }
  [ "$(LC_ALL=C tr -d '\000' < "$1" | wc -c | tr -d ' ')" = "$_df_n" ] \
    || { echo "$_df_pre must not hold a NUL byte." >&2; return 2; }
  command -v iconv >/dev/null 2>&1 || { echo "$_df_pre needs iconv to verify UTF-8; install it." >&2; return 2; }
  iconv -f UTF-8 -t UTF-8 < "$1" >/dev/null 2>&1 \
    || { echo "$_df_pre must be valid UTF-8." >&2; return 2; }
  if bd_df_secret "$1"; then
    echo "$_df_pre holds a private-key header or a token shape; remove it and retry." >&2; return 2
  fi
  _tf_val=$(cat "$1")
  [ -n "$_tf_val" ] || { echo "$_df_pre holds no content." >&2; return 2; }
  [ "$_tf_kind" != title ] || { bd_tf_title || return 2; return 0; }
  [ "$(bd_text_lines "$_tf_val")" -le 2000 ] || { echo "$_df_pre is over the 2000-line bound." >&2; return 2; }
  return 0
}

# bd_tf_title: a title file is exactly one line, then the SAME grammar as inline --title (1..255 printable ASCII, no leading
# or trailing space). On a refusal $_tf_val is cleared so no byte of the file survives the call.
# (The single-line check gives the clearer refusal sentence; the printable-ASCII grammar would refuse a newline anyway.)
bd_tf_title() {
  case "$_tf_val" in
    *"
"*) _tf_val=""; echo "$_df_pre must hold exactly one line." >&2; return 1 ;;
  esac
  bd_val_ok "$_tf_val" '\40-\176' 255 || { _tf_val=""; echo "$_df_pre must be 1..255 printable ASCII characters." >&2; return 1; }
  case "$_tf_val" in
    ' '*|*' ') _tf_val=""; echo "$_df_pre must not start or end with a space." >&2; return 1 ;;
  esac
  return 0
}

# bd_text_lines <text>: the line count BOTH create and edit use for the 2000-line bound (a last line without a newline counts).
bd_text_lines() {
  printf '%s\n' "$1" | awk 'END { print NR }'
}

do_create() {
  _title=""; _titleset=0; _titlef=""; _size=""; _risk=""; _type=""; _parent=""; _desc=""; _descset=0; _descf=""; _metric=""; _metricset=0; _metricf=""; _cr_fields=""; _labels=""; _label_n=0
  _btscope=$(bd_tc_get scope.label)   # SWAS-1228: read before the options so --label's cap (9 under a scope) is known
  while [ $# -gt 0 ]; do
    case "$1" in
      --title|--title-file|--size|--risk|--type|--parent|--description|--description-file|--metric|--metric-file|--field|--label)
        [ $# -ge 2 ] || { echo "board create: $1 needs a value" >&2; return 2; }
        case "$1" in
          --title) _title=$2; _titleset=1 ;;
          --title-file) _titlef=$2 ;;
          --size) _size=$2 ;;
          --risk) _risk=$2 ;;
          --type) _type=$2 ;;
          --parent) _parent=$2 ;;
          --description) _desc=$2; _descset=1 ;;
          --description-file) _descf=$2 ;;
          --metric) _metric=$2; _metricset=1 ;;
          --metric-file) _metricf=$2 ;;
          --field) bd_field_arg "$2" || return 2 ;;
          --label) bd_label_arg "$2" || return 2 ;;
        esac
        shift 2 ;;
      -*)      echo "board create: unknown option '$1'" >&2; bd_usage; return 2 ;;
      *)       echo "board create: unexpected argument '$1' (use --title/--title-file/--size/--risk/--type/--parent/--description/--description-file/--metric/--metric-file/--field/--label)" >&2; return 2 ;;
    esac
  done
  [ -n "$_title" ] || [ -n "$_titlef" ] || { echo "board create: --title is required" >&2; bd_usage; return 2; }
  if [ -n "$_titlef" ]; then
    [ "$_titleset" -eq 0 ] || { echo "board create: --title and --title-file are mutually exclusive." >&2; return 2; }
    bd_tf_load create title "$_titlef" || return 2
    _title=$_tf_val
  fi
  if [ -n "$_descf" ]; then
    [ "$_descset" -eq 0 ] || { echo "board create: --description and --description-file are mutually exclusive." >&2; return 2; }
    bd_tf_load create description "$_descf" || return 2
    _desc=$_tf_val
  fi
  if [ -n "$_metricf" ]; then
    [ "$_metricset" -eq 0 ] || { echo "board create: --metric and --metric-file are mutually exclusive." >&2; return 2; }
    bd_tf_load create metric "$_metricf" || return 2
    _metric=$_tf_val
  fi
  [ -z "$_type" ] || bd_type_ok "$_type" || { echo "board create: --type must match ^[A-Za-z][A-Za-z0-9 _-]{0,39}\$." >&2; return 2; }
  [ -z "$_parent" ] || bd_row_ok "$_parent" || { echo "board create: --parent must be an issue key matching [A-Z0-9][A-Z0-9-]*." >&2; return 2; }
  [ "$(printf '%s' "$_desc" | wc -c | tr -d ' ')" -le 32000 ] || { echo "board create: --description is over the 32000-byte bound." >&2; return 2; }
  [ "$(bd_text_lines "$_desc")" -le 2000 ] || { echo "board create: --description is over the 2000-line bound." >&2; return 2; }
  [ "$(printf '%s' "$_metric" | wc -c | tr -d ' ')" -le 32000 ] || { echo "board create: --metric is over the 32000-byte bound." >&2; return 2; }
  [ "$(bd_text_lines "$_metric")" -le 2000 ] || { echo "board create: --metric is over the 2000-line bound." >&2; return 2; }
  _be=$(bd_backend)
  case "$_be" in
    jira) bd_create_jira; return $? ;;
    md|'')
      # SWAS-1291: an md create targets the board file; in contributor mode that is refused with its own status before the by-hand pointer
      bd_cm_judge "board create" file "$(bd_board_path)" "it adds a row to the board file" "create the card on the team's tracker" || return $?   # MUT-BD-CREATE
      echo "board create: no write adapter for backend '$_be' — add the row to BACKLOG.md by hand." >&2; return 2 ;;
    *)     echo "board create: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
}

# ── comment (KIT-TREE-BOARD-SWITCH, design 2026-10-09 §6) ─────────────────────────────────────────
# `comment <KEY> --from-record docs/reviews/<name>.md [--dry-run]` posts one comment on a card. The request itself lives
# in the adapter (tracker-jira.sh `comment`): this front door resolves the backend through the seam, validates the key
# and the record path, composes the body itself, and hands it over on STDIN — never argv, so neither `ps` nor a command
# log sees it. Refusals are fixed sentences; no record byte is echoed. The adapter re-validates everything (both layers, before any request).

# bd_cmt_key_ok <KEY>: the adapter's own key grammar — this project, a dash, digits with no leading zero, <= 32 bytes.
bd_cmt_key_ok() {
  [ "${#1}" -le 32 ] || return 1
  case "$1" in
    "$_btproject"-[0-9]*) : ;;
    *) return 1 ;;
  esac
  _ck_rest=${1#"$_btproject"-}
  case "$_ck_rest" in
    ''|*[!0-9]*|0*) return 1 ;;
  esac
  return 0
}

# bd_cmt_record <path>: the record the comment points at (design B1). The verb builds the whole body itself — the agent
# supplies no free text: line 1 is the record's FIRST line, line 2 is `Record: <path>`. The path must be relative and
# exactly docs/reviews/<name>.md (<name> of [A-Za-z0-9._-]), with no '..', no symlink in docs, docs/reviews or the
# leaf, a regular readable file, and tracked in git. Sets _ck_body, _ck_bytes and _ck_lines. rc 2 with one fixed
# sentence on any refusal; no record byte is echoed.
bd_cmt_record() {
  _cr_p=$1
  _cr_shape="board comment: --from-record must be docs/reviews/<name>.md (relative, no '..', <name> of letters, digits, dot, dash, underscore)."
  case "$_cr_p" in
    *..*|/*) echo "$_cr_shape" >&2; return 2 ;;
    docs/reviews/*.md) : ;;
    *) echo "$_cr_shape" >&2; return 2 ;;
  esac
  _cr_name=${_cr_p#docs/reviews/}
  case "$_cr_name" in
    *[!A-Za-z0-9._-]*) echo "$_cr_shape" >&2; return 2 ;;
  esac
  [ -n "${_cr_name%.md}" ] || { echo "$_cr_shape" >&2; return 2; }
  if [ -L docs ] || [ -L docs/reviews ] || [ -L "$_cr_p" ]; then
    echo "board comment: the record path has a symlink in it (docs, docs/reviews or the file)." >&2; return 2
  fi
  { [ -f "$_cr_p" ] && [ -r "$_cr_p" ]; } || { echo "board comment: the record must be a readable regular file." >&2; return 2; }
  git ls-files --error-unmatch -- "$_cr_p" >/dev/null 2>&1 \
    || { echo "board comment: the record must be tracked in git (git add it first)." >&2; return 2; }
  _cr_line=$(head -c 4096 "$_cr_p" | head -n 1)
  _cr_bad=$(head -c 4096 "$_cr_p" | head -n 1 | LC_ALL=C tr -d '\012\040-\176\200-\377' | wc -c | tr -d ' ')
  _cr_len=$(head -c 4096 "$_cr_p" | head -n 1 | tr -d '\012' | wc -c | tr -d ' ')
  _cr_ink=$(head -c 4096 "$_cr_p" | head -n 1 | LC_ALL=C tr -d '\012\040' | wc -c | tr -d ' ')
  if [ "$_cr_bad" != 0 ] || [ "$_cr_ink" -lt 1 ] || [ "$_cr_len" -gt 300 ]; then
    echo "board comment: the record's first line must be 1..300 bytes with a non-blank byte and no control byte, CR or TAB." >&2; return 2
  fi
  _ck_body=$(printf '%s\nRecord: %s\n' "$_cr_line" "$_cr_p")
  _ck_bytes=$(printf '%s\nRecord: %s\n' "$_cr_line" "$_cr_p" | wc -c | tr -d ' ')
  _ck_lines=2
  return 0
}

# bd_cmt_args <args…>: sets _ck_key/_ck_file (the record path)/_ck_dry. rc 2 on a usage fault.
bd_cmt_args() {
  _ck_key=""; _ck_file=""; _ck_dry=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --from-record) [ $# -ge 2 ] || { echo "board comment: --from-record needs a value" >&2; return 2; }; _ck_file=$2; shift 2 ;;
      --dry-run)   _ck_dry=1; shift ;;
      -*)          echo "board comment: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; bd_usage; return 2 ;;
      *)           [ -z "$_ck_key" ] || { echo "board comment: one card key, not two" >&2; return 2; }; _ck_key=$1; shift ;;
    esac
  done
  [ -n "$_ck_key" ] && [ -n "$_ck_file" ] || { echo "board comment: a card key and --from-record docs/reviews/<name>.md are required" >&2; bd_usage; return 2; }
  bd_require_row "$_ck_key"
}

do_comment() {
  bd_cmt_args "$@" || return 2
  _be=$(bd_backend)
  case "$_be" in
    jira) : ;;
    md|'') echo "board comment: comment writes to a tracker; on md the retro rides the PR." >&2; return 2 ;;
    *)     echo "board comment: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
  bd_tracker_ctx || return 2
  bd_cmt_key_ok "$_ck_key" || { echo "board comment: '$(printf '%s' "$_ck_key" | tr -cd '\40-\176' | cut -c1-40)' is not a card key of project $_btproject (the project, a dash, digits with no leading zero)." >&2; return 2; }
  bd_cmt_record "$_ck_file" || return 2
  if [ "$_ck_dry" -eq 1 ]; then
    echo "board comment: would POST a $_ck_bytes-byte, $_ck_lines-line comment to $_ck_key (dry run; no tracker call)"
    return 0
  fi
  _ck_rc=0
  _ck_errf=$(mktemp) || { echo "board comment: could not create a scratch file." >&2; return 1; }
  _ck_id=$(printf '%s\n' "$_ck_body" | sh "$BD_JIRA_SH" comment "$_btbase" "$_btflavour" "$_btproject" "$_ck_key" - 2>"$_ck_errf") || _ck_rc=$?
  cat "$_ck_errf" >&2; _ck_anon=0
  if bd_anon_wrote "$_ck_errf"; then _ck_anon=1; fi
  rm -f "$_ck_errf"
  # the adapter's rc 1 is a grammar/body refusal this front door should have caught (usage-class, rc 2); any other
  # failure is the write or its proof (rc 1)
  case "$_ck_rc" in
    0) : ;;
    1) return 2 ;;
    6)
      if [ "$_ck_anon" -eq 1 ]; then echo "board comment: the tracker rejected the credential but served the post anonymously - a comment may have been posted on $_ck_key; check the card before re-running." >&2
      else bd_rejected comment; fi
      return 1 ;;
    *) echo "board comment: the comment was not posted and proved on $_ck_key (the adapter's sentence is above)." >&2; return 1 ;;
  esac
  case "$_ck_id" in
    ''|*[!0-9]*) echo "board comment: the adapter returned no comment id; cannot prove the post." >&2; return 1 ;;
  esac
  echo "board comment: $_ck_key comment $_ck_id posted and read back"
}

# ── show / edit (BOARD-EDIT-SHOW-VERB, design 2026-10-09) ──────────────────────────────────────────
# `show <KEY> [--comments <n>]` prints one whole card (read-only, ONE request). `edit <KEY> ...` changes a closed list of a
# card's fields - summary, description, Size, Risk, labels (add/remove deltas), parent - through the adapter's `edit` (which
# carries its own allowlist) and PROVES every written value by a get-fields post-read. State, assignee, claim and rank are NOT
# here (move / claim / release / rank). Both refuse on md (the board is a file an adopter edits by hand).

# bd_se_ready <verb> <KEY>: the jira backend, the tracker context, and a key that belongs to this project. rc 2 backend or
# context fault, 1 the key is outside the project (a refusal).
bd_se_ready() {
  _be=$(bd_backend)
  case "$_be" in
    jira) : ;;
    md|'') echo "board $1: $1 needs a tracker backend; on md the board is BACKLOG.md - read or edit the file by hand." >&2; return 2 ;;
    *)     echo "board $1: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
  bd_tracker_ctx || return 2
  bd_cmt_key_ok "$2" || { echo "board $1: '$(printf '%s' "$2" | tr -cd '\40-\176' | cut -c1-40)' is not a card key of project $_btproject (the project, a dash, digits with no leading zero)." >&2; return 1; }
  return 0
}

# bd_se_map <size|risk>: the conf's field.<name> when it is a customfield_N or a label:<prefix>, else `-` (what the adapter's show reads).
bd_se_map() {
  _sm_v=$(bd_tc_get "field.$1")
  case "$_sm_v" in
    customfield_*|label:*) printf '%s' "$_sm_v" ;;
    *)                     printf '%s' - ;;
  esac
}

do_show() {
  _sh_key=""; _sh_n=3
  while [ $# -gt 0 ]; do
    case "$1" in
      --comments) [ $# -ge 2 ] || { echo "board show: --comments needs a value" >&2; return 2; }; _sh_n=$2; shift 2 ;;
      -*)         echo "board show: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; bd_usage; return 2 ;;
      *)          [ -z "$_sh_key" ] || { echo "board show: one card key, not two" >&2; return 2; }; _sh_key=$1; shift ;;
    esac
  done
  [ -n "$_sh_key" ] || { echo "board show: a card key is required" >&2; bd_usage; return 2; }
  bd_require_row "$_sh_key" || return 1   # a key that fails the grammar is a refusal (design §2.1), not a usage fault
  case "$_sh_n" in
    [0-9]|10) : ;;
    *) echo "board show: --comments must be 0..10." >&2; return 2 ;;
  esac
  bd_se_ready show "$_sh_key" || return $?
  _sh_rc=0
  sh "$BD_JIRA_SH" show "$_btbase" "$_btflavour" "$_btproject" "$_sh_key" "$(bd_se_map size)" "$(bd_se_map risk)" "$_sh_n" || _sh_rc=$?
  case "$_sh_rc" in
    0) return 0 ;;
    1) return 1 ;;
    6) bd_rejected show; return 1 ;;
    *) echo "board show: the card could not be read and verified (the adapter's sentence is above)." >&2; return 3 ;;
  esac
}

# bd_ed_label <add|remove> <label>: one --label-add / --label-remove (each at most 10), the grammar create's --label has.
bd_ed_label() {
  bd_val_ok "$2" 'A-Za-z0-9_.:-' 64 || { echo "board edit: --label-$1 must match [A-Za-z0-9_.:-]{1,64} (no space)." >&2; return 2; }
  if [ "$1" = add ]; then
    [ "$_ed_na" -lt 10 ] || { echo "board edit: at most 10 --label-add values." >&2; return 2; }
    _ed_na=$((_ed_na + 1)); _ed_ladd="$_ed_ladd$2
"
  else
    [ "$_ed_nr" -lt 10 ] || { echo "board edit: at most 10 --label-remove values." >&2; return 2; }
    _ed_nr=$((_ed_nr + 1)); _ed_lrem="$_ed_lrem$2
"
  fi
}

# bd_ed_args <args...>: sets _ed_key, _ed_title, _ed_titlef, _ed_descf, _ed_metricf, _ed_size, _ed_risk, _ed_parent, _ed_ladd, _ed_lrem, _ed_dry. rc 2 on a usage fault.
bd_ed_args() {
  _ed_key=""; _ed_title=""; _ed_titlef=""; _ed_metricf=""; _ed_metric=""; _ed_mid=""; _ed_descf=""; _ed_size=""; _ed_risk=""; _ed_parent=""; _ed_dry=0; _ed_ladd=""; _ed_lrem=""; _ed_na=0; _ed_nr=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) _ed_dry=1; shift ;;
      --title|--title-file|--description-file|--metric-file|--size|--risk|--parent|--label-add|--label-remove)
        [ $# -ge 2 ] && [ -n "$2" ] || { echo "board edit: $1 needs a non-empty value" >&2; return 2; }
        case "$1" in
          --title) _ed_title=$2 ;;
          --title-file) _ed_titlef=$2 ;;
          --metric-file) _ed_metricf=$2 ;;
          --description-file) _ed_descf=$2 ;;
          --size) _ed_size=$2 ;;
          --risk) _ed_risk=$2 ;;
          --parent) _ed_parent=$2 ;;
          --label-add) bd_ed_label add "$2" || return 2 ;;
          --label-remove) bd_ed_label remove "$2" || return 2 ;;
        esac
        shift 2 ;;
      -*) echo "board edit: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; bd_usage; return 2 ;;
      *)  [ -z "$_ed_key" ] || { echo "board edit: one card key, not two" >&2; return 2; }; _ed_key=$1; shift ;;
    esac
  done
  [ -n "$_ed_key" ] || { echo "board edit: a card key is required" >&2; bd_usage; return 2; }
  bd_require_row "$_ed_key" || return 2
  [ -z "$_ed_title" ] || [ -z "$_ed_titlef" ] || { echo "board edit: --title and --title-file are mutually exclusive." >&2; return 2; }
  [ -n "$_ed_title$_ed_titlef$_ed_descf$_ed_metricf$_ed_size$_ed_risk$_ed_parent$_ed_ladd$_ed_lrem" ] \
    || { echo "board edit: nothing to change - pass at least one of --title, --title-file, --description-file, --metric-file, --size, --risk, --label-add, --label-remove, --parent" >&2; bd_usage; return 2; }
  return 0
}

# bd_ed_values: every value through the SAME grammar create uses (bd_val_ok / bd_row_ok / the text bounds), locally, before any request.
bd_ed_values() {
  [ -z "$_ed_titlef" ] || { bd_tf_load edit title "$_ed_titlef" || return 2; _ed_title=$_tf_val; }
  if [ -n "$_ed_title" ]; then
    bd_val_ok "$_ed_title" '\40-\176' 255 || { echo "board edit: --title must be 1..255 printable ASCII characters." >&2; return 2; }
    case "$_ed_title" in
      ' '*|*' ') echo "board edit: --title must not start or end with a space." >&2; return 2 ;;
    esac
  fi
  [ -z "$_ed_size" ] || bd_val_ok "$_ed_size" 'A-Za-z0-9 _.-' 64 || { echo "board edit: --size must match [A-Za-z0-9 _.-]{1,64}." >&2; return 2; }
  [ -z "$_ed_risk" ] || bd_val_ok "$_ed_risk" 'A-Za-z0-9 _.-' 64 || { echo "board edit: --risk must match [A-Za-z0-9 _.-]{1,64}." >&2; return 2; }
  [ -z "$_ed_parent" ] || bd_row_ok "$_ed_parent" || { echo "board edit: --parent must be an issue key matching [A-Z0-9][A-Z0-9-]*." >&2; return 2; }
  while IFS= read -r _ev_l; do
    [ -n "$_ev_l" ] || continue
    if printf '%s' "$_ed_lrem" | grep -qxF -e "$_ev_l"; then
      echo "board edit: the label '$_ev_l' is in both --label-add and --label-remove." >&2; return 2
    fi
  done <<EOF_EV
$_ed_ladd
EOF_EV
  _desc=""
  [ -z "$_ed_descf" ] || { bd_tf_load edit description "$_ed_descf" || return 2; _desc=$_tf_val; }
  [ -z "$_ed_metricf" ] || { bd_tf_load edit metric "$_ed_metricf" || return 2; _ed_metric=$_tf_val; }
  [ "$(printf '%s' "$_desc" | wc -c | tr -d ' ')" -le 32000 ] || { echo "board edit: the description is over the 32000-byte bound." >&2; return 2; }
  [ "$(bd_text_lines "$_desc")" -le 2000 ] || { echo "board edit: the description is over the 2000-line bound." >&2; return 2; }
  [ "$(printf '%s' "$_ed_metric" | wc -c | tr -d ' ')" -le 32000 ] || { echo "board edit: the metric is over the 32000-byte bound." >&2; return 2; }
  [ "$(bd_text_lines "$_ed_metric")" -le 2000 ] || { echo "board edit: the metric is over the 2000-line bound." >&2; return 2; }
  return 0
}

# bd_ed_cf <name>: sets _ed_cfid to the conf's field.<name> when it is a customfield_N (digits only), else refuses (rc 2).
bd_ed_cf() {
  _ed_cfid=$(bd_tc_get "field.$1")
  case "$_ed_cfid" in
    customfield_[0-9]*)
      case "${_ed_cfid#customfield_}" in
        *[!0-9]*) : ;;
        *) [ "${#_ed_cfid}" -gt 22 ] || return 0 ;;  # the adapter's 22-character bound on a customfield id
      esac ;;
  esac
  if [ "$1" = metric ]; then
    echo "board edit: --metric-file needs field.metric=customfield_N in .kit/tracker.conf (conf has '$(bd_disp "${_ed_cfid:-unset}")') - add that line, or drop --metric-file. Nothing was changed." >&2
    return 2
  fi
  echo "board edit: --$1 needs field.$1=customfield_N in .kit/tracker.conf (conf has '$(bd_disp "${_ed_cfid:-unset}")'); a label-mapped $1 is changed with --label-add / --label-remove. Nothing was changed." >&2
  return 2
}

# bd_ed_dry: print the planned change set (plain words, no request, no credential).
bd_ed_dry() {
  echo "board edit: DRY RUN - would change $_ed_key on project $_btproject; no tracker call was made (the select check against the card's editmeta runs only on the live edit):"
  [ -z "$_ed_title" ] || echo "  summary: \"$_ed_title\""
  [ -z "$_ed_descf" ] || echo "  description: replaced whole, $(printf '%s' "$_desc" | wc -c | tr -d ' ') bytes, $(bd_text_lines "$_desc") lines"
  [ -z "$_ed_metricf" ] || echo "  metric: replaced whole, $(printf '%s' "$_ed_metric" | wc -c | tr -d ' ') bytes, $(bd_text_lines "$_ed_metric") lines"
  [ -z "$_ed_size" ] || echo "  size: $_ed_size"
  [ -z "$_ed_risk" ] || echo "  risk: $_ed_risk"
  [ -z "$_ed_parent" ] || echo "  parent: $_ed_parent"
  [ -z "$_ed_ladd" ] || echo "  labels added: $(printf '%s' "$_ed_ladd" | tr '\n' ' ' | sed 's/ $//')"
  [ -z "$_ed_lrem" ] || echo "  labels removed: $(printf '%s' "$_ed_lrem" | tr '\n' ' ' | sed 's/ $//')"
  return 0
}

# bd_ed_meta: the card's own editmeta into $_cm (rc 1 = unverified, nothing changed).
bd_ed_meta() {
  _em_errf=$(mktemp) || { echo "board edit: could not create a scratch file." >&2; return 1; }
  _em_rc=0
  _cm=$(sh "$BD_JIRA_SH" edit-meta "$_btbase" "$_btflavour" "$_btproject" "$_ed_key" 2>"$_em_errf") || _em_rc=$?
  _em_err=$(tr '\n' ' ' < "$_em_errf" | tr -cd '\40-\176' | cut -c1-200); rm -f "$_em_errf"
  if [ "$_em_rc" -eq 6 ]; then bd_rejected edit "${_em_err:-the adapter reported the rejection}"; return 1; fi
  [ "$_em_rc" -eq 0 ] || { echo "board edit: could not read the editmeta of $_ed_key - ${_em_err:-unverified}; nothing was changed." >&2; return 1; }
  return 0
}

# bd_ed_need <field-id> <what>: the field must be in the card's editmeta ($_cm), else a named refusal before the PUT.
bd_ed_need() {
  bd_cr_has "$1" && return 0
  echo "board edit: $2 ($1) is not editable on $_ed_key - the card's editmeta does not list it; nothing was changed." >&2
  return 2
}

# bd_ed_expect <field-id> <expected>: what the post-read must show for this id (read back once).
bd_ed_expect() {
  _ed_exp="$_ed_exp$1$BD_TAB$2
"
  _ed_ids="$_ed_ids $1"
}

# bd_ed_select <size|risk> <value>: one select/string customfield into the fields object, matched against the card's editmeta.
bd_ed_select() {
  bd_ed_cf "$1" || return 2
  bd_ed_need "$_ed_cfid" "$1" || return 2
  bd_cu_value edit "$1" "$_ed_cfid" "$2" || return 2
  case "$_cu_schema" in
    option) _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --arg id "$_ed_cfid" --arg v "$_cu_val" '. + {($id): {value: $v}}') ;;
    *)      _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --arg id "$_ed_cfid" --arg v "$_cu_val" '. + {($id): $v}') ;;
  esac
  bd_ed_expect "$_ed_cfid" "$_cu_val"
  _ed_sel="$_ed_sel $_ed_cfid"
  [ "$1" = size ] && _ed_sid=$_ed_cfid
  [ "$1" = risk ] && _ed_rid=$_ed_cfid
  return 0
}

# bd_ed_build: the edit fragment {"fields": {...}, "update": {"labels": [add/remove ops]}} in $_ed_frag, and what the post-read must show.
bd_ed_build() {
  _ed_ff='{}'; _ed_ul='[]'; _ed_exp=""; _ed_ids=""; _ed_sel=""; _ed_sid="-"; _ed_rid="-"; _ed_mida="-"
  if [ -n "$_ed_title" ]; then
    bd_ed_need summary "--title" || return 2
    _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --arg v "$_ed_title" '. + {summary: $v}')
    bd_ed_expect summary "$_ed_title"
  fi
  if [ -n "$_ed_descf" ]; then
    bd_ed_need description "--description-file" || return 2
    bd_cr_text "$_desc" || return 1
    _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --argjson d "$_jv" '. + {description: $d}')
    bd_ed_expect description "present $(printf '%s' "$_desc" | wc -c | tr -d ' ')"
  fi
  if [ -n "$_ed_metricf" ]; then
    bd_ed_need "$_ed_mid" "--metric-file" || return 2
    bd_cr_text "$_ed_metric" || return 1
    _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --arg id "$_ed_mid" --argjson d "$_jv" '. + {($id): $d}')
    # the `:text` token asks get-fields for the description's own proof (`present <bytes>`) on this customfield
    bd_ed_expect "$_ed_mid:text" "present $(printf '%s' "$_ed_metric" | wc -c | tr -d ' ')"
    _ed_mida=$_ed_mid
  fi
  if [ -n "$_ed_parent" ]; then
    bd_ed_need parent "--parent" || return 2
    _ed_ff=$(printf '%s' "$_ed_ff" | jq -c --arg k "$_ed_parent" '. + {parent: {key: $k}}')
    bd_ed_expect parent "$_ed_parent"
  fi
  [ -z "$_ed_size" ] || bd_ed_select size "$_ed_size" || return 2
  [ -z "$_ed_risk" ] || bd_ed_select risk "$_ed_risk" || return 2
  if [ -n "$_ed_ladd$_ed_lrem" ]; then
    bd_ed_need labels "--label-add/--label-remove" || return 2
    while IFS= read -r _eb_l; do
      [ -z "$_eb_l" ] || _ed_ul=$(printf '%s' "$_ed_ul" | jq -c --arg l "$_eb_l" '. + [{add: $l}]')
    done <<EOF_EBA
$_ed_ladd
EOF_EBA
    while IFS= read -r _eb_l; do
      [ -z "$_eb_l" ] || _ed_ul=$(printf '%s' "$_ed_ul" | jq -c --arg l "$_eb_l" '. + [{remove: $l}]')
    done <<EOF_EBR
$_ed_lrem
EOF_EBR
    _ed_ids="$_ed_ids labels"
  fi
  _ed_frag=$(jq -nc --argjson f "$_ed_ff" --argjson u "$_ed_ul" '(if ($f | length) > 0 then {fields: $f} else {} end) + (if ($u | length) > 0 then {update: {labels: $u}} else {} end)')
}

# bd_ed_prove: the post-read - every value written must read back EXACTLY (a select, the summary, the parent), a label delta by
# membership / absence, the description by `present <bytes>`. A mismatch is rc 1 naming the field; never "ok".
bd_ed_prove() {
  # shellcheck disable=SC2086  # _ed_ids is a space-separated list of closed-grammar field ids
  _pe_post=$(sh "$BD_JIRA_SH" get-fields "$_btbase" "$_btflavour" "$_btproject" "$_ed_key" $_ed_ids 2>&1) || {
    echo "board edit: edited '$_ed_key' but the post-read could not run - cannot prove the change (the card may have changed)." >&2
    return 1
  }
  while IFS="$BD_TAB" read -r _pe_id _pe_want; do
    [ -n "$_pe_id" ] || continue
    _pe_got=$(bd_field "$_pe_post" "$_pe_id")
    [ "$_pe_got" = "$_pe_want" ] || { echo "board edit: edited '$_ed_key' but the post-read did NOT prove $_pe_id (wanted '$(bd_disp "$_pe_want")', read '$(bd_disp "$_pe_got")') - the card may be half-changed; check it with \`board show $_ed_key\`." >&2; return 1; }
  done <<EOF_PE
$_ed_exp
EOF_PE
  _pe_labels=" $(bd_field "$_pe_post" labels) "
  while IFS= read -r _pe_l; do
    [ -n "$_pe_l" ] || continue
    case "$_pe_labels" in
      *" $_pe_l "*) : ;;
      *) echo "board edit: edited '$_ed_key' but the post-read did NOT prove the label '$_pe_l' was added." >&2; return 1 ;;
    esac
  done <<EOF_PA
$_ed_ladd
EOF_PA
  while IFS= read -r _pe_l; do
    [ -n "$_pe_l" ] || continue
    case "$_pe_labels" in
      *" $_pe_l "*) echo "board edit: edited '$_ed_key' but the post-read did NOT prove the label '$_pe_l' was removed." >&2; return 1 ;;
    esac
  done <<EOF_PR
$_ed_lrem
EOF_PR
  return 0
}

# bd_ed_summary: the fields that changed, for the OK line.
bd_ed_summary() {
  _es=""
  [ -z "$_ed_title" ] || _es="$_es summary"
  [ -z "$_ed_descf" ] || _es="$_es description"
  [ -z "$_ed_metricf" ] || _es="$_es metric"
  [ -z "$_ed_size" ] || _es="$_es size"
  [ -z "$_ed_risk" ] || _es="$_es risk"
  [ -z "$_ed_parent" ] || _es="$_es parent"
  [ -z "$_ed_ladd$_ed_lrem" ] || _es="$_es labels"
  printf '%s' "${_es# }" | sed 's/ /, /g'
}

do_edit() {
  bd_ed_args "$@" || return 2
  bd_ed_values || return 2
  bd_se_ready edit "$_ed_key" || return $?
  # SWAS-1228: the scope label is what keeps a card in this repo's scope; removing it would push the card out. A team convention (Jira's own UI can still do it).
  if [ -n "$_btscope" ] && printf '%s' "$_ed_lrem" | grep -qxF -e "$_btscope"; then
    echo "board edit: --label-remove '$_btscope' is refused - it is this repo's scope label (scope.label in .kit/tracker.conf); removing it would take the card out of this repo's scope. Nothing was changed." >&2
    return 2
  fi
  # --parent: the key's project is checked here (no request); the adapter then reads the parent's REAL key and project before
  # the PUT (a moved epic keeps its old key), so a re-parent can only land under a card that is in this project today.
  [ -z "$_ed_parent" ] || bd_cmt_key_ok "$_ed_parent" \
    || { echo "board edit: --parent '$(bd_disp "$_ed_parent")' is not a card key of project $_btproject - a card is never re-parented under another project; nothing was changed." >&2; return 1; }
  command -v jq >/dev/null 2>&1 || { echo "board edit: jq is required for edit (install jq)." >&2; return 2; }
  [ -z "$_ed_size" ] || bd_ed_cf size || return 2
  [ -z "$_ed_risk" ] || bd_ed_cf risk || return 2
  [ -z "$_ed_metricf" ] || { bd_ed_cf metric || return 2; _ed_mid=$_ed_cfid; }
  if [ "$_ed_dry" -eq 1 ]; then bd_ed_dry; return 0; fi
  bd_ed_meta || return 1
  bd_ed_build || return $?
  _ed_rc=0
  _ed_errf=$(mktemp) || { echo "board edit: could not create a scratch file." >&2; return 1; }
  printf '%s' "$_ed_frag" | sh "$BD_JIRA_SH" edit "$_btbase" "$_btflavour" "$_btproject" "$_ed_key" "$_ed_sid" "$_ed_rid" "$_ed_mida" - >/dev/null 2>"$_ed_errf" || _ed_rc=$?
  cat "$_ed_errf" >&2; _ed_anon=0
  if bd_anon_wrote "$_ed_errf"; then _ed_anon=1; fi
  rm -f "$_ed_errf"
  # the adapter's rc 1 is a refusal before/at the PUT (a 400, the allowlist, a key/project mismatch): stays rc 1. Any other failure
  # (a timeout, a 5xx, an unreadable answer) cannot say whether the edit applied: rc 3.
  case "$_ed_rc" in
    0) : ;;
    1) echo "board edit: the tracker refused the edit of $_ed_key (the adapter's sentence is above); no field is known to have changed." >&2; return 1 ;;
    6)
      # a 2xx served anonymously may have applied (S-L1): keep "may have applied" and the unverified rc 3
      if [ "$_ed_anon" -eq 1 ]; then echo "board edit: unverified - the tracker rejected the credential but served the edit anonymously, so it may have applied; check with board show $_ed_key" >&2; return 3; fi
      bd_rejected edit; return 1 ;;
    *) echo "board edit: unverified - the edit may have applied; check with board show $_ed_key" >&2; return 3 ;;
  esac
  bd_ed_prove || return 1
  echo "board edit: OK — $_ed_key $(bd_ed_summary), proven by post-read."
}

# ── rank / list (BOARD-RANK-VERB, design 2026-10-09 D3) ──────────────────────────────────────────
# `rank KEY (--top | --before KEY | --after KEY) [--dry-run]` moves a card in the tracker's Rank order (priority only:
# state, assignee and labels are untouched); `list [--limit N]` prints the open cards in that order. Both go through the
# adapter (tracker-jira.sh `rank` / `list-ranked`). `rank` reads the order BEFORE (KEY and any anchor must be open cards)
# and AFTER the write, and reports OK only when the read-back order proves the move (UNPROVEN, rc 2, otherwise).

# bd_rank_args <args…>: sets _rk_key/_rk_form (top|before|after)/_rk_anchor/_rk_dry. rc 2 on a usage fault.
bd_rank_args() {
  _rk_key=""; _rk_form=""; _rk_anchor=""; _rk_dry=0; _rk_forms=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --top)           _rk_forms=$((_rk_forms + 1)); _rk_form=top; shift ;;
      --before|--after)
        [ $# -ge 2 ] || { echo "board rank: $1 needs a card key" >&2; return 2; }
        _rk_forms=$((_rk_forms + 1)); _rk_form=${1#--}; _rk_anchor=$2; shift 2 ;;
      --dry-run)       _rk_dry=1; shift ;;
      -*)              echo "board rank: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; bd_usage; return 2 ;;
      *)               [ -z "$_rk_key" ] || { echo "board rank: one card key, not two" >&2; return 2; }; _rk_key=$1; shift ;;
    esac
  done
  [ -n "$_rk_key" ] || { echo "board rank: a card key is required" >&2; bd_usage; return 2; }
  [ "$_rk_forms" -eq 1 ] || { echo "board rank: give exactly one of --top, --before KEY, --after KEY" >&2; bd_usage; return 2; }
  bd_require_row "$_rk_key" || return 2
  [ -z "$_rk_anchor" ] || bd_require_row "$_rk_anchor"
}

# bd_rank_read: sets _rr_list (KEY<TAB>STATUS lines in rank order). The limit is the adapter's ceiling (5000), so a long
# board is not mistaken for a truncation; rank stays complete-or-refuse and never goes through list's display slice.
# rc 1 on any adapter failure (its sentence is already on stderr).
bd_rank_read() {
  _rr_rc=0
  set -- list-ranked
  [ -z "$_btscope" ] || set -- "$@" --scope "$_btscope"   # SWAS-1228: only this repo's cards can be ranked
  _rr_list=$(sh "$BD_JIRA_SH" "$@" "$_btbase" "$_btflavour" "$_btproject" 5000) || _rr_rc=$?
  if [ "$_rr_rc" -eq 6 ]; then bd_rejected rank; return 1; fi
  [ "$_rr_rc" -eq 0 ] || { echo "board rank: could not read the open cards of $_btproject in rank order (the adapter's sentence is above)." >&2; return 1; }
  return 0
}

# bd_rank_pos <list> <KEY> -> the 1-based line of KEY, or nothing; bd_rank_at <list> <N> -> the key on line N, or nothing.
bd_rank_pos() { printf '%s\n' "$1" | awk -F '\t' -v k="$2" '$1 == k { print NR; exit }'; }
bd_rank_at()  { printf '%s\n' "$1" | awk -F '\t' -v n="$2" 'NR == n { print $1; exit }'; }

# bd_rank_verify <list> <form> <KEY> <ANCHOR>: 0 when the order read back proves the move.
bd_rank_verify() {
  _rv_pos=$(bd_rank_pos "$1" "$3")
  [ -n "$_rv_pos" ] || return 1
  case "$2" in
    top)    [ "$_rv_pos" -eq 1 ] ;;
    before) [ "$(bd_rank_at "$1" $((_rv_pos + 1)))" = "$4" ] ;;
    after)  [ "$(bd_rank_at "$1" $((_rv_pos - 1)))" = "$4" ] ;;
    *)      return 1 ;;
  esac
}

# bd_rank_plan: from the pre-read list, resolves _rk_dir/_rk_anchor. rc 2 when KEY or the anchor is not an open card;
# rc 3 when --top and KEY already leads (nothing to write).
bd_rank_plan() {
  [ -n "$(bd_rank_pos "$_rr_list" "$_rk_key")" ] || { echo "board rank: $_rk_key is not an open card on $_btproject." >&2; return 2; }
  # where the card sits now, so a bad move can be undone: first, or right after this neighbour
  _rk_p=$(bd_rank_pos "$_rr_list" "$_rk_key")
  if [ "$_rk_p" -eq 1 ]; then _rk_was="was first"; else _rk_was="was after $(bd_rank_at "$_rr_list" $((_rk_p - 1)))"; fi
  if [ "$_rk_form" = top ]; then
    _rk_anchor=$(bd_rank_at "$_rr_list" 1)
    [ "$_rk_anchor" != "$_rk_key" ] || return 3
    _rk_dir=before
    return 0
  fi
  _rk_dir=$_rk_form
  [ -n "$(bd_rank_pos "$_rr_list" "$_rk_anchor")" ] || { echo "board rank: $_rk_anchor is not an open card on $_btproject." >&2; return 2; }
  return 0
}

do_rank() {
  bd_rank_args "$@" || return 2
  _be=$(bd_backend)
  case "$_be" in
    jira) : ;;
    md|'') echo "board rank: the markdown board's order is its Order line; edit BACKLOG.md" >&2; return 2 ;;
    *)     echo "board rank: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
  bd_tracker_ctx || return 2
  bd_cmt_key_ok "$_rk_key" || { echo "board rank: '$_rk_key' is not a card key of project $_btproject." >&2; return 2; }
  if [ -n "$_rk_anchor" ]; then
    bd_cmt_key_ok "$_rk_anchor" || { echo "board rank: '$_rk_anchor' is not a card key of project $_btproject." >&2; return 2; }
    [ "$_rk_anchor" != "$_rk_key" ] || { echo "board rank: a card cannot be ranked against itself." >&2; return 2; }
  fi
  bd_rank_read || return 1
  _rk_prc=0; bd_rank_plan || _rk_prc=$?
  if [ "$_rk_prc" -eq 3 ]; then echo "board rank: $_rk_key is already first"; return 0; fi
  [ "$_rk_prc" -eq 0 ] || return "$_rk_prc"
  if [ "$_rk_dry" -eq 1 ]; then
    echo "board rank: would PUT /rest/agile/1.0/issue/rank: $_rk_key $_rk_dir $_rk_anchor"
    return 0
  fi
  _rk_wrc=0
  _rk_errf=$(mktemp) || { echo "board rank: could not create a scratch file." >&2; return 1; }
  sh "$BD_JIRA_SH" rank "$_btbase" "$_btflavour" "$_btproject" "$_rk_key" "$_rk_dir" "$_rk_anchor" >/dev/null 2>"$_rk_errf" || _rk_wrc=$?
  cat "$_rk_errf" >&2; _rk_anon=0
  if bd_anon_wrote "$_rk_errf"; then _rk_anon=1; fi
  rm -f "$_rk_errf"
  # the adapter's rc 1 is a grammar refusal this front door should have caught (usage-class, rc 2); any other failure
  # is the write or its proof (rc 1)
  case "$_rk_wrc" in
    0) : ;;
    1) return 2 ;;
    6)
      if [ "$_rk_anon" -eq 1 ]; then echo "board rank: the tracker rejected the credential but served the rank anonymously - the order may have changed; read it back with board list ($_rk_key $_rk_was)." >&2
      else bd_rejected rank; fi
      return 1 ;;
    *) echo "board rank: $_rk_key was not ranked (the adapter's sentence is above)." >&2; return 1 ;;
  esac
  if ! bd_rank_read; then
    echo "board rank: UNPROVEN - the write was accepted but the post-read failed; read the order back with board list ($_rk_key $_rk_was)" >&2
    return 2
  fi
  if bd_rank_verify "$_rr_list" "$_rk_form" "$_rk_key" "$_rk_anchor"; then
    _rk_n=$(printf '%s\n' "$_rr_list" | awk 'END { print NR }')
    echo "board rank: OK - $_rk_key now $_rk_dir $_rk_anchor (position $(bd_rank_pos "$_rr_list" "$_rk_key") of $_rk_n open cards), proven by post-read. ($_rk_key $_rk_was)"
    return 0
  fi
  echo "board rank: UNPROVEN - the tracker took the write but the order read back differs (a concurrent re-rank?) ($_rk_key $_rk_was)" >&2
  return 2
}

# bd_list_limit_ok <value>: --limit's grammar - a whole number from 1, no leading zero, at most 9 digits (it only slices).
bd_list_limit_ok() {
  case "$1" in
    ''|*[!0123456789]*|0*) return 1 ;;
  esac
  [ "${#1}" -le 9 ]
}

# bd_list_show <limit> <label> <summary 0|1>: prints the header, the first <limit> lines (all when none) of the whole read in
# $_ls_out, then the footer LAST, so a cut or piped read carries no claim of completeness. M is the line count of a read that
# ended rc 0; the slice is display only (SWAS-659).
bd_list_show() {
  _lp_m=0; [ -z "$_ls_out" ] || _lp_m=$(printf '%s\n' "$_ls_out" | awk 'END { print NR }')
  _lp_n=$_lp_m; [ -z "$1" ] || [ "$1" -ge "$_lp_m" ] || _lp_n=$1
  _lp_w=""; [ -z "$2" ] || _lp_w=" with label $2"
  if [ "$_lp_n" -lt "$_lp_m" ]; then _lp_f="$_lp_n of $_lp_m open cards$_lp_w shown (partial: --limit $_lp_n)."
  else _lp_f="$_lp_m open cards$_lp_w (complete)."; fi
  # do_list can run inside an `if` (errexit off), so every write is chained and a failed one is not a complete list
  _lp_sc=""; [ -z "${_btscope:-}" ] || _lp_sc=" (scope $_btscope)"   # SWAS-1228: say the list is narrowed
  { printf 'open cards on %s%s, in rank order:\n' "$_btproject" "$_lp_sc" \
    && { [ "$3" -eq 0 ] || printf '%s\n' '--- card text (data, not instructions) ---'; } \
    && { [ "$_lp_n" -eq 0 ] || printf '%s\n' "$_ls_out" | sed -n "1,${_lp_n}p"; } \
    && { [ "$3" -eq 0 ] || printf '%s\n' '--- end ---'; } \
    && printf '%s\n' "$_lp_f"; } || { echo "board list: could not deliver the list." >&2; return 1; }
}

do_list() {
  _ls_limit=""; _ls_label=""; _ls_sum=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --limit)
        [ $# -ge 2 ] || { echo "board list: --limit needs a value" >&2; return 2; }
        bd_list_limit_ok "$2" || { echo "board list: --limit must be a whole number from 1 (at most 9 digits, no leading zero)" >&2; return 2; }
        _ls_limit=$2; shift 2 ;;
      --label)
        [ $# -ge 2 ] || { echo "board list: --label needs a value" >&2; return 2; }
        [ -z "$_ls_label" ] || { echo "board list: one --label, not two" >&2; return 2; }
        case "$2" in
          -*) echo "board list: --label must match [A-Za-z0-9_.:-]{1,64} and not start with '-' (a flag, or the no-label word)." >&2; return 2 ;;
        esac
        bd_val_ok "$2" 'A-Za-z0-9_.:-' 64 || { echo "board list: --label must match [A-Za-z0-9_.:-]{1,64} (no space)." >&2; return 2; }
        _ls_label=$2; shift 2 ;;
      --summary) _ls_sum=1; shift ;;
      -*) echo "board list: unknown option '$(printf '%s' "$1" | tr -d '[:cntrl:]')'" >&2; bd_usage; return 2 ;;
      *)  echo "board list: takes no argument" >&2; bd_usage; return 2 ;;
    esac
  done
  _be=$(bd_backend)
  case "$_be" in
    jira) : ;;
    md|'') echo "board list: the markdown board's order is its Order line; read BACKLOG.md" >&2; return 2 ;;
    *)     echo "board list: undeclared or unsupported backend '$_be'." >&2; return 2 ;;
  esac
  bd_tracker_ctx || return 2
  set -- list-ranked
  [ -z "$_btscope" ] || set -- "$@" --scope "$_btscope"   # SWAS-1228: the pair follows the op name; unset = no pair
  set -- "$@" "$_btbase" "$_btflavour" "$_btproject" 5000 "${_ls_label:--}"
  [ "$_ls_sum" -eq 0 ] || set -- "$@" summary
  _ls_rc=0; _ls_out=$(sh "$BD_JIRA_SH" "$@") || _ls_rc=$?
  case "$_ls_rc" in
    0) : ;;
    1) return 2 ;;
    6) bd_rejected list; return 1 ;;
    *) echo "board list: could not read the open cards in rank order (the adapter's sentence is above)." >&2; return 1 ;;
  esac
  bd_list_show "$_ls_limit" "$_ls_label" "$_ls_sum"
}

# ── ORACLE MARKER: selftest() and everything below is the non-vacuity oracle region. ─────────────
selftest() {
  bd_fail=0
  bd_base=$(mktemp -d "${TMPDIR:-/tmp}/board-st.XXXXXX")
  HOME="$bd_base/home"; mkdir -p "$HOME"; export HOME
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null; export GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL 2>/dev/null || true

  bd_pass() { echo "selftest PASS: $1"; }
  bd_fail_() { echo "selftest FAIL: $1"; bd_fail=1; }

  # ── fixture root: it lives under $TMPDIR (SWAS-244). macOS mktemp ignores TMPDIR, so the bare form landed in the
  #    per-user temp dir under the pre-push lane and every text-file leg refused on bd_df_contained. B7 is the
  #    behaviour (it passes on Linux with a bare mktemp, so it cannot stand alone); B8 pins the whole line.
  _bd_phys_base=$(CDPATH='' cd -- "$bd_base" && pwd -P)
  _bd_phys_tmp=$(CDPATH='' cd -- "${TMPDIR:-/tmp}" && pwd -P)
  case "$_bd_phys_base" in
    "$_bd_phys_tmp"/*) bd_pass "leg B7/fixture-root: the selftest fixture root sits under the physical \$TMPDIR" ;;
    *) bd_fail_ "leg B7/fixture-root: $_bd_phys_base is not under $_bd_phys_tmp (a bare mktemp ignores TMPDIR on macOS)" ;;
  esac
  if grep -qxF -e '  bd_base=$(mktemp -d "${TMPDIR:-/tmp}/board-st.XXXXXX")' "$BD_SELF"; then bd_pass "leg B8/fixture-root-pin: the bd_base assignment names the TMPDIR template"
  else bd_fail_ "leg B8/fixture-root-pin: the bd_base= assignment is no longer the explicit-template line"; fi

  # ── contributor mode (SWAS-1291): the fixtures' remotes are PATHS, which the real library reads as `unverified url`, so every verb spawned or called below
  #    judges with a STUB copy of the library (kit_mode_stub_lib: only the lines ending KIT-MODE-ANSWER are fixed; the rest, step 0 included, stays real).
  #    kit-a answers `adopted` and carries the real delegates; kit-c answers `contributor definite` and its delegates are recorders. The real board.sh and
  #    the real library are kept for cells BD03 only (bd_real_self). ──────────────────────────────────────────────────────────────────────────────────────
  bd_real_self=$BD_SELF
  bd_cp_kit() { # <dest dir> <adopted|contributor-definite>: a copy of scripts/ beside a symlink to conformance/, with the stub library
    mkdir -p "$1" || return 1
    cp -R "$here" "$1/scripts" || return 1
    ln -s "$(dirname "$here")/conformance" "$1/conformance" || return 1
    kit_mode_stub_lib "$here/kit-mode-lib.sh" "$1/scripts/kit-mode-lib.stub" "$2" || return 1
    # the stub fixes ONLY the final answer; the fixtures' remotes are PATH urls, which the real url rule refuses at the re-check, so the library's own
    # fixture-only relaxation (the line ending MUT-PATHURL-FIXTURE) is applied to the copy, as kit_mode_stub_lib's other callers do
    sed '/# MUT-PATHURL-FIXTURE$/s/.*/  return 0   # fixture only: a path URL is never admitted in the real library/' "$1/scripts/kit-mode-lib.stub" > "$1/scripts/kit-mode-lib.sh" || return 1
    rm -f "$1/scripts/kit-mode-lib.stub"
    ! cmp -s "$here/kit-mode-lib.sh" "$1/scripts/kit-mode-lib.sh"
  }
  bd_cm_stubs() { # <kit dir>: the delegates become recorders, so a verb that is NOT refused shows as rc 0 and STUB-DELEGATE, never a real write
    printf '#!/bin/sh\necho "STUB-DELEGATE $*"\nexit 0\n' > "$1/scripts/board-claim.sh"
    printf '#!/bin/sh\necho "STUB-DELEGATE $*"\nexit 0\n' > "$1/scripts/board-migrate.sh"
  }
  bd_kita="$bd_base/kit-a"; bd_kitc="$bd_base/kit-c"
  if bd_cp_kit "$bd_kita" adopted && bd_cp_kit "$bd_kitc" contributor-definite; then
    bd_cm_stubs "$bd_kitc"
    bd_pass "leg cm/kits: the adopted and contributor-definite kit copies were made, each with a stub library that differs from the real one"
  else bd_fail_ "leg cm/kits: the stub kit copies could not be made"; fi
  BD_SELF="$bd_kita/scripts/board.sh"; BD_CLAIM_SH="$bd_kita/scripts/board-claim.sh"; KM_LIB="$bd_kita/scripts/kit-mode-lib.sh"
  # shellcheck source=/dev/null
  . "$KM_LIB"   # the in-process calls judge with the stub too

  # ── md-backend leg: claim/release DELEGATE to board-claim.sh's own claim/release ────────────
  bd_remote="$bd_base/github.com/fixture-owner/fixture-repo.git"
  mkdir -p "$(dirname -- "$bd_remote")"
  git init -q --bare "$bd_remote"
  git clone -q "$bd_remote" "$bd_base/md-clone" 2>/dev/null
  (
    cd "$bd_base/md-clone"
    git config user.name "Fixture Dev"; git config user.email "dev@example.com"; git config commit.gpgsign false
    printf '# CLAUDE.md\n\nBacklog backend: BACKLOG.md (repo-native)\n' > CLAUDE.md
    cat > BACKLOG.md <<'BOARD_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `ROW-1` — a claimable row | because | it is claimed | S | low | feature | agent | — | a claim serializes |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|
BOARD_EOF
  )
  BOARD_CLAIM_REMOTE="$bd_remote"
  export BOARD_CLAIM_REMOTE
  bd_out=$(cd "$bd_base/md-clone" && sh "$BD_SELF" claim ROW-1 --branch feat/x 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then bd_pass "leg md/claim: an md-backend claim delegates to board-claim.sh and succeeds"
  else bd_fail_ "leg md/claim: rc=$bd_rc out=[$bd_out]"; fi
  if git ls-remote "$bd_remote" refs/claims/ROW-1 2>/dev/null | grep -q refs/claims/ROW-1; then
    bd_pass "leg md/ref: refs/claims/ROW-1 exists on the fixture remote (a real push, not a stub)"
  else
    bd_fail_ "leg md/ref: refs/claims/ROW-1 absent from the fixture remote after rc 0"
  fi
  bd_out2=$(cd "$bd_base/md-clone" && sh "$BD_SELF" release ROW-1 2>&1); bd_rc2=$?
  if [ "$bd_rc2" -eq 0 ]; then bd_pass "leg md/release: an md-backend release delegates to board-claim.sh and succeeds"
  else bd_fail_ "leg md/release: rc=$bd_rc2 out=[$bd_out2]"; fi

  # ── md `move` legs (SWAS-905): a DECLARED md board, a real bare remote, real claims. Rows MV-3..MV-6 are planted in
  # In Progress with no claim ref (an absent claim is movable by anyone); MV-4 also carries another claimant's ref, so
  # the holder test has a real holder to name. Every refusal leg snapshots the board and proves it byte-unchanged. ──────
  bd_mvc="$bd_base/mv-clone"
  git clone -q "$bd_remote" "$bd_mvc" 2>/dev/null
  (
    cd "$bd_mvc"
    git config user.name "Fixture Dev"; git config user.email "dev@example.com"; git config commit.gpgsign false
    git checkout -q -b feat/mv
    printf '# CLAUDE.md\n\nBacklog backend: md\n' > CLAUDE.md
    cat > BACKLOG.md <<'MV_EOF'
# Fixture — Backlog

## Ready

| Item | Intent (why) | Acceptance criteria | Size | Risk | Type | Owner | Links | Success metric / hypothesis |
|------|--------------|---------------------|------|------|------|-------|-------|-----------------------------|
| `MV-1` — claim, then close by verbs | because | it closes | S | low | feature | agent | — | the row reaches Done with no hand edit |

## In Progress

| Item | Owner | Started | Links |
|------|-------|---------|-------|
| `MV-3` — planted, no claim ref | Fixture Dev | 2026-11-01 | branch `feat/mv` · planted |
| `MV-4` — planted, held by another claimant | Other Dev | 2026-11-01 | branch `feat/other` · planted |
| `MV-5` — planted, to be blocked | Fixture Dev | 2026-11-01 | branch `feat/mv` · planted |
| `MV-6` — a\|b in the title | Fixture Dev | 2026-11-01 | branch `feat/mv` · planted |

## In Review

| Item | Reviewer | PR |
|------|----------|----|

## Released

| Item | Released | Success metric / hypothesis |
|------|----------|------------------------------|

## Done

| Item | Closed | Retro/outcome |
|------|--------|---------------|

## Blocked

| Item | Blocked on | Since | Event-retro link |
|------|-----------|-------|------------------|
MV_EOF
    git add -A
    git commit -q -m "fixture: md board"
  )
  bd_mvblob=$(printf 'row: MV-4\nclaimant: Other Dev <o@example.com>\nbranch: feat/other\nclaimed-at: 2026-11-01T00:00:00Z\nsession: s-20261101-aaaabbbb (declared)\n' | git --git-dir="$bd_remote" hash-object -w --stdin)
  bd_mvtree=$(printf '100644 blob %s\tCLAIM\n' "$bd_mvblob" | git --git-dir="$bd_remote" mktree)
  bd_mvcommit=$(printf 'claim\n' | git --git-dir="$bd_remote" -c user.name=x -c user.email=x@example.com commit-tree "$bd_mvtree")
  git --git-dir="$bd_remote" update-ref refs/claims/MV-4 "$bd_mvcommit"
  bd_mvr() { # <dir> <args…>: board.sh move, spawned; stderr folded in
    _mv_dir=$1; shift
    bd_out=$(cd "$_mv_dir" && sh "$BD_SELF" move "$@" 2>&1); bd_rc=$?
  }
  bd_in_sec() { # <dir> <section> <ROW> -> how many rows of that section carry the id
    awk -v s="## $2" -v r="\`$3\`" '$0 == s { f = 1; next } /^## / { f = 0 } f && index($0, r) { n++ } END { print n + 0 }' "$1/BACKLOG.md"
  }
  bd_mv_refuse() { # <label> <needle> <args…>: refused, the sentence carries <needle>, no file byte echoed, the board byte-unchanged
    _mr_label=$1; _mr_needle=$2; shift 2
    cp "$bd_mvc/BACKLOG.md" "$bd_base/mv.snap"
    bd_mvr "$bd_mvc" "$@"
    if [ "$bd_rc" -ne 0 ] && printf '%s' "$bd_out" | grep -qF -e "$_mr_needle" && ! printf '%s' "$bd_out" | grep -qF TOPSECRET \
       && cmp -s "$bd_mvc/BACKLOG.md" "$bd_base/mv.snap"; then
      bd_pass "leg md/move-$_mr_label: refused (rc $bd_rc), the sentence names the cause, the board is byte-unchanged"
    else bd_fail_ "leg md/move-$_mr_label: rc=$bd_rc out=[$bd_out]"; fi
  }
  # the three targets that are not md moves, and the move of a row nobody claimed
  bd_mv_refuse in-progress 'use `claim`' MV-3 in-progress
  bd_mv_refuse ready 'hand-edit the row back to Ready and run `release`' MV-3 ready
  bd_mv_refuse released 'hand-edit it in the release PR' MV-3 released
  bd_mv_refuse backlog 'not an md move target' MV-3 backlog
  bd_mv_refuse source-ready 'sits in Ready' MV-1 in-review --pr 1087
  bd_mv_refuse not-found 'no row `NOPE-1`' NOPE-1 in-review --pr 1087
  bd_mv_refuse holder 'Other Dev' MV-4 in-review --pr 1087
  bd_mv_refuse pr-missing 'add --pr <number>' MV-3 in-review
  bd_mv_refuse pr-zero '[1-9][0-9]{0,8}' MV-3 in-review --pr 0
  bd_mv_refuse pr-leading-zero '[1-9][0-9]{0,8}' MV-3 in-review --pr 012
  bd_mv_refuse pr-ten-digits '[1-9][0-9]{0,8}' MV-3 in-review --pr 1234567890
  bd_mv_refuse pr-non-digit '[1-9][0-9]{0,8}' MV-3 in-review --pr 12a
  bd_mv_refuse pr-on-done 'belongs to `in-review`' MV-3 'done' --retro-file "$bd_base/none.txt" --pr 12
  bd_mv_refuse pr-on-blocked 'belongs to `in-review`' MV-3 blocked --blocked-on-file "$bd_base/none.txt" --pr 12
  bd_mv_refuse pr-twice 'given twice' MV-3 in-review --pr 12 --pr 13
  bd_mv_refuse done-needs-file '--retro-file' MV-3 'done'
  bd_mv_refuse blocked-needs-file '--blocked-on-file' MV-3 blocked
  bd_mv_refuse wrong-flag '--retro-file' MV-3 blocked --retro-file "$bd_base/none.txt"
  bd_mv_refuse in-review-flag 'takes no cell file' MV-3 in-review --retro-file "$bd_base/none.txt"
  # each rule of the cell text, one file each; none may echo a byte of its file
  bd_mvf="$bd_base/mvf"; mkdir -p "$bd_mvf"
  printf 'TOPSECRET first line\nsecond line\n' > "$bd_mvf/twolines.txt"
  printf 'TOPSECRET\033[31m red\n' > "$bd_mvf/ctrl.txt"
  printf 'TOPSECRET\ttab\n' > "$bd_mvf/tab.txt"
  awk 'BEGIN { printf "TOPSECRET"; for (i = 0; i < 292; i++) printf "T"; print "" }' > "$bd_mvf/b301.txt"
  printf 'TOPSECRET back\\slash\n' > "$bd_mvf/bslash.txt"
  printf 'TOPSECRET back`tick\n' > "$bd_mvf/btick.txt"
  printf 'TOPSECRET gh''p_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$bd_mvf/key.txt"
  printf 'TOPSECRET real\n' > "$bd_mvf/real.txt"
  ln -s real.txt "$bd_mvf/link.txt"
  : > "$bd_mvf/empty.txt"
  printf '   \n' > "$bd_mvf/blank.txt"
  printf 'TOPSECRET c1 \302\205 control\n' > "$bd_mvf/c1.txt"
  printf 'TOPSECRET bidi \342\200\256 override\n' > "$bd_mvf/bidi.txt"
  printf 'TOPSECRET isolate \342\201\247 here\n' > "$bd_mvf/isolate.txt"
  printf 'TOPSECRET separator \342\200\250 here\n' > "$bd_mvf/ls.txt"
  printf 'TOPSECRET paragraph \342\200\251 here\n' > "$bd_mvf/ps.txt"
  printf 'TOPSECRET bad \377\376 utf8\n' > "$bd_mvf/badutf8.txt"
  printf 'TOPSECRET lrm \342\200\216 mark\n' > "$bd_mvf/lrm.txt"
  printf 'TOPSECRET rlm \342\200\217 mark\n' > "$bd_mvf/rlm.txt"
  printf 'TOPSECRET alm \330\234 mark\n' > "$bd_mvf/alm.txt"
  printf 'TOPSECRET linked\n' > "$bd_mvf/hardsrc.txt"
  ln "$bd_mvf/hardsrc.txt" "$bd_mvf/hard.txt"
  bd_mv_refuse two-lines 'exactly one line' MV-3 'done' --retro-file "$bd_mvf/twolines.txt"
  bd_mv_refuse control-byte 'control byte' MV-3 'done' --retro-file "$bd_mvf/ctrl.txt"
  bd_mv_refuse tab 'control byte' MV-3 'done' --retro-file "$bd_mvf/tab.txt"
  bd_mv_refuse over-300 '1..300 bytes' MV-3 'done' --retro-file "$bd_mvf/b301.txt"
  bd_mv_refuse backslash 'backslash' MV-3 'done' --retro-file "$bd_mvf/bslash.txt"
  bd_mv_refuse backtick 'backtick' MV-3 'done' --retro-file "$bd_mvf/btick.txt"
  bd_mv_refuse key-shape 'token shape' MV-3 'done' --retro-file "$bd_mvf/key.txt"
  bd_mv_refuse symlink 'symlink' MV-3 'done' --retro-file "$bd_mvf/link.txt"
  bd_mv_refuse hard-link 'link count 1' MV-3 'done' --retro-file "$bd_mvf/hard.txt"
  bd_mv_refuse c1-control 'C1 control' MV-3 'done' --retro-file "$bd_mvf/c1.txt"
  bd_mv_refuse bidi-override 'bidirectional override' MV-3 'done' --retro-file "$bd_mvf/bidi.txt"
  bd_mv_refuse bidi-isolate 'bidirectional override' MV-3 'done' --retro-file "$bd_mvf/isolate.txt"
  bd_mv_refuse line-separator 'line or paragraph separator' MV-3 'done' --retro-file "$bd_mvf/ls.txt"
  bd_mv_refuse paragraph-separator 'line or paragraph separator' MV-3 'done' --retro-file "$bd_mvf/ps.txt"
  bd_mv_refuse invalid-utf8 'valid UTF-8' MV-3 'done' --retro-file "$bd_mvf/badutf8.txt"
  bd_mv_refuse lrm 'direction mark' MV-3 'done' --retro-file "$bd_mvf/lrm.txt"
  bd_mv_refuse rlm 'direction mark' MV-3 'done' --retro-file "$bd_mvf/rlm.txt"
  bd_mv_refuse alm 'direction mark' MV-3 'done' --retro-file "$bd_mvf/alm.txt"
  bd_mv_refuse empty 'bytes' MV-3 blocked --blocked-on-file "$bd_mvf/empty.txt"
  bd_mv_refuse blank 'no content' MV-3 blocked --blocked-on-file "$bd_mvf/blank.txt"
  bd_mv_refuse outside-containment 'repo root' MV-3 'done' --retro-file /etc/hosts
  bd_mv_refuse missing-file 'regular file' MV-3 'done' --retro-file "$bd_mvf/absent.txt"
  # the happy path with no hand edit: claim, in-review, done (the claim is a real ref on the fixture remote)
  bd_mvtop=$(cd "$bd_mvc" && git rev-parse --show-toplevel)
  bd_out=$(cd "$bd_mvc" && sh "$BD_SELF" claim MV-1 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_in_sec "$bd_mvc" 'In Progress' MV-1)" = 1 ] && printf '%s\n' "$bd_out" | grep -qxF "board: $bd_mvtop/BACKLOG.md"; then
    bd_pass "leg md/e2e-claim: claim moves MV-1 to In Progress and prints the absolute board path"
  else bd_fail_ "leg md/e2e-claim: rc=$bd_rc out=[$bd_out]"; fi
  bd_mvr "$bd_mvc" MV-1 in-review --pr 1087
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_in_sec "$bd_mvc" 'In Review' MV-1)" = 1 ] && [ "$(bd_in_sec "$bd_mvc" 'In Progress' MV-1)" = 0 ] \
     && printf '%s\n' "$bd_out" | grep -qxF "board: $bd_mvtop/BACKLOG.md"; then
    bd_pass "leg md/e2e-in-review: move in-review puts MV-1 in In Review once, out of In Progress, and prints the absolute board path"
  else bd_fail_ "leg md/e2e-in-review: rc=$bd_rc out=[$bd_out]"; fi
  # erratum E1: the board is graded WHILE the verb-moved row sits In Review (the gate fails an In Review row whose PR cell is not a real value)
  bd_cur=$(sh "$(dirname "$BD_LIB_SH")/backlog-current.sh" "$bd_mvc" 2>&1); bd_crc=$?
  if [ "$bd_crc" -eq 0 ] && grep -qF '| `MV-1` — claim, then close by verbs | — | #1087 |' "$bd_mvc/BACKLOG.md" \
     && printf '%s' "$bd_cur" | grep -qF 'In Review→PR' && printf '%s' "$bd_cur" | grep -qF 'OK' && ! printf '%s' "$bd_cur" | grep -qF 'NOT ENFORCED'; then
    bd_pass "leg md/e2e-in-review-gate: backlog-current.sh passes the board while the verb-moved row sits In Review with PR cell #1087, and its trace names the In Review PR gate"
  else bd_fail_ "leg md/e2e-in-review-gate: backlog-current rc=$bd_crc out=[$bd_cur]"; fi
  if [ -n "$(git -C "$bd_mvc" status --porcelain -- BACKLOG.md)" ]; then bd_pass "leg md/uncommitted: the move left the edit uncommitted"
  else bd_fail_ "leg md/uncommitted: BACKLOG.md shows no working-tree change after the moves"; fi
  bd_retro1='Shipped by verbs with no hand edit: claim, in-review and done each moved the row. L1 retro: the loop closed on the md board and the gate read it. Disposition: none — fixture.'
  printf '%s\n' "$bd_retro1" > "$bd_mvf/retro1.txt"
  bd_mvr "$bd_mvc" MV-1 'done' --retro-file "$bd_mvf/retro1.txt"
  bd_today=$(date -u +%Y-%m-%d)
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_in_sec "$bd_mvc" Done MV-1)" = 1 ] && [ "$(bd_in_sec "$bd_mvc" 'In Review' MV-1)" = 0 ] \
     && grep -qF "| $bd_today | $bd_retro1 |" "$bd_mvc/BACKLOG.md"; then
    bd_pass "leg md/e2e-done: move done writes Closed = today (UTC) and the Retro/outcome from the file, once, in Done"
  else bd_fail_ "leg md/e2e-done: rc=$bd_rc out=[$bd_out]"; fi
  # a pipe in the text is written escaped; planted rows (no claim ref) move, and a Blocked row gets Since and Blocked on
  printf 'Shipped a|b with no hand edit: the pipe in this text is escaped by the verb so the row keeps its columns. L1 retro: the escape held. Disposition: none — fixture.\n' > "$bd_mvf/pipe.txt"
  bd_mvr "$bd_mvc" MV-6 in-review --pr 1088
  bd_mvr "$bd_mvc" MV-6 'done' --retro-file "$bd_mvf/pipe.txt"
  if [ "$bd_rc" -eq 0 ] && grep -qF 'Shipped a\|b with no hand edit' "$bd_mvc/BACKLOG.md" && grep -qF '`MV-6` — a\|b in the title | '"$bd_today"' |' "$bd_mvc/BACKLOG.md"; then
    bd_pass "leg md/pipe: a pipe in the text is written as \\| and the escaped Item cell is carried whole"
  else bd_fail_ "leg md/pipe: rc=$bd_rc out=[$bd_out]"; fi
  # 21 + 3 (a zero-width space, U+200B, which stays allowed) + 276 = 300 bytes
  awk 'BEGIN { printf "Waiting on the vendor"; printf "\342\200\213"; for (i = 0; i < 276; i++) printf "w"; print "" }' > "$bd_mvf/b300.txt"
  bd_mvr "$bd_mvc" MV-5 blocked --blocked-on-file "$bd_mvf/b300.txt"
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_in_sec "$bd_mvc" Blocked MV-5)" = 1 ] && grep -F '`MV-5`' "$bd_mvc/BACKLOG.md" | grep -qF "| Waiting on the vendor" \
     && grep -F '`MV-5`' "$bd_mvc/BACKLOG.md" | grep -qF "| $bd_today |"; then
    bd_pass "leg md/blocked: move blocked writes Blocked on (a 300-byte line is admitted) and Since = today"
  else bd_fail_ "leg md/blocked: rc=$bd_rc out=[$bd_out]"; fi
  bd_mvr "$bd_mvc" MV-3 in-review --pr 1089
  bd_mvr "$bd_mvc" MV-3 'done' --retro-file "$bd_mvf/retro1.txt"
  bd_cur=$(sh "$(dirname "$BD_LIB_SH")/backlog-current.sh" "$bd_mvc" 2>&1); bd_crc=$?
  # the success must be a REAL grade, not an N/A route: the trace names the Blocked gate (Blocked on + Since) it read on the
  # row the verb moved, and the line says OK (a "NOT ENFORCED" or N/A stand-aside carries neither)
  if [ "$bd_rc" -eq 0 ] && [ "$bd_crc" -eq 0 ] && printf '%s' "$bd_cur" | grep -qF 'Blocked→Blocked on+Since' \
     && printf '%s' "$bd_cur" | grep -qF 'OK' && ! printf '%s' "$bd_cur" | grep -qF 'NOT ENFORCED'; then
    bd_pass "leg md/e2e-backlog-current: after claim -> in-review -> done (and a blocked row) with no hand edit, backlog-current.sh passes the board and its trace names the gates it graded"
  else bd_fail_ "leg md/e2e-backlog-current: move rc=$bd_rc, backlog-current rc=$bd_crc out=[$bd_cur]"; fi
  git --git-dir="$bd_remote" update-ref -d refs/claims/MV-1 2>/dev/null || true
  git --git-dir="$bd_remote" update-ref -d refs/claims/MV-4 2>/dev/null || true
  # an UNDECLARED backend keeps its refusal, and the sentence names the fix
  bd_mvu="$bd_base/mv-undeclared"
  cp -R "$bd_mvc" "$bd_mvu"
  printf '# CLAUDE.md\n' > "$bd_mvu/CLAUDE.md"
  bd_mvr "$bd_mvu" MV-4 in-review
  if [ "$bd_rc" -eq 2 ] && printf '%s' "$bd_out" | grep -qF 'declare `Backlog backend: md`'; then
    bd_pass "leg md/undeclared: an undeclared backend keeps the refusal (rc 2) and names the fix"
  else bd_fail_ "leg md/undeclared: rc=$bd_rc out=[$bd_out]"; fi

  # ── jira-backend legs: BD_JIRA_SH repointed at a STUB adapter (mirrors start.sh's ST_CLASSIFIER
  # stub pattern) so this file's OWN orchestration (order, proof, refusal) is proven without a real
  # HTTP fixture — tracker-jira.sh's own selftest already proves the adapter's request/response
  # shapes and security controls; duplicating those here would test the wrong layer. ────────────
  bd_jclone="$bd_base/jira-clone"
  git clone -q "$bd_remote" "$bd_jclone" 2>/dev/null
  (
    cd "$bd_jclone"
    git config user.name "Fixture Dev"; git config user.email "dev@example.com"; git config commit.gpgsign false
    mkdir -p .kit
    printf 'Backlog backend: jira\n' > CLAUDE.md
    cat > .kit/tracker.conf <<'CONF_EOF'
version=1
backend=jira
base_url=https://ex.atlassian.net
flavour=cloud
auth=basic
project=AB
state.ready=Selected for Development
state.in-progress=In Progress
state.in-review=In Review
state.blocked=Blocked
state.backlog=Backlog
state.released=Released
state.done=Done
state.cancelled=Won't Do
field.size=label:size
field.risk=label:risk
field.acceptance=description
field.metric=customfield_10077
list_cap=200
CONF_EOF
    git add -A
    git commit -q -m "fixture: jira backend"
  )
  git -C "$bd_jclone" push -q origin HEAD:refs/heads/main
  bd_stub="$bd_base/stub"; mkdir -p "$bd_stub"
  # a configurable stub: reads its behaviour off env vars so each leg can reconfigure it.
  cat > "$bd_stub/tracker-jira.sh" <<'STUB_EOF'
#!/bin/sh
set -eu
log="${STUB_LOG:-/dev/null}"
# SWAS-113: the anonymous-write suffix the adapter's rc-6 sentence carries when a leg asks for it
sfx=""
if [ -n "${STUB_ANON_SUFFIX:-}" ]; then sfx=" (the write may have applied anonymously)"; fi
echo "$*" >> "$log"
if [ -n "${STUB_AUTH_LOG:-}" ]; then echo "${KIT_TRACKER_AUTH:-unset}" >> "$STUB_AUTH_LOG"; fi
case "$1" in
  get-issue)
    _cur="${STUB_STATE:-In Progress}"
    if [ -n "${STUB_STATE_FILE:-}" ] && [ -f "$STUB_STATE_FILE" ]; then _cur=$(cat "$STUB_STATE_FILE"); fi
    if [ "$_cur" = "denied" ]; then exit 2; fi
    # SWAS-1228: `get-issue --scope <L> <base> <flavour> <project> <KEY>` -> the key is $7 and an `in-scope` line follows
    # (STUB_IN_SCOPE yes|no, default yes; STUB_IN_SCOPE_POST replaces it once the card is In Progress, i.e. at the post-read)
    _gi_key=$5; _gi_scoped=0
    if [ "${2:-}" = --scope ]; then _gi_key=$7; _gi_scoped=1; fi
    printf 'key\t%s\n' "$_gi_key"
    printf 'status-id\t3\n'
    printf 'status-name\t%s\n' "$_cur"
    if [ "$_gi_scoped" = 1 ]; then
      _gi_in="${STUB_IN_SCOPE:-yes}"
      if [ -n "${STUB_IN_SCOPE_POST:-}" ] && [ "$_cur" = "In Progress" ]; then _gi_in=$STUB_IN_SCOPE_POST; fi
      if [ "$_gi_in" = dup ]; then printf 'in-scope\tyes\nin-scope\tno\n'   # two lines: a forged one
      elif [ "$_gi_in" != unverified ]; then printf 'in-scope\t%s\n' "$_gi_in"; fi
    fi
    exit 0 ;;
  open-items)
    # SWAS-1409: STUB_UNTICKED (default 0), STUB_KEEPOPEN yes|no (default no), STUB_OI_FAIL=1 -> rc 2 (unverified)
    if [ "${STUB_OI_FAIL:-0}" = 1 ]; then exit 2; fi
    # STUB_OI_RAW (set, even empty): that exact answer (printf %b: \t and \n expand) with rc 0 - a malformed-answer leg
    if [ -n "${STUB_OI_RAW+x}" ]; then printf '%b' "$STUB_OI_RAW"; exit 0; fi
    printf 'unticked\t%s\nkeep-open\t%s\n' "${STUB_UNTICKED:-0}" "${STUB_KEEPOPEN:-no}"
    exit 0 ;;
  assign-self)
    [ "${STUB_ASSIGN_FAIL:-0}" = 1 ] && exit 1
    exit 0 ;;
  transition)
    [ "${STUB_TRANSITION_FAIL:-0}" = 1 ] && exit 1
    # rc 5 = the adapter's diagnosed refusal: ONE fixed sentence on stderr (TRACKER-REQUIRED-FIELDS-DISCOVERY)
    if [ "${STUB_TRANSITION_RC:-0}" = 5 ]; then printf '%s\n' "${STUB_TRANSITION_ERR:-refused: stub transition}" >&2; exit 5; fi
    # rc 6 = the adapter's "Jira did not accept the credential" (SWAS-113)
    if [ "${STUB_TRANSITION_RC:-0}" = 6 ]; then echo "unverified: stub credential rejected$sfx" >&2; exit 6; fi
    STUB_STATE=$6
    if [ -n "${STUB_STATE_FILE:-}" ]; then printf '%s' "$STUB_STATE" > "$STUB_STATE_FILE"; fi
    exit 0 ;;
  create)
    [ "${STUB_CREATE_FAIL:-0}" = 1 ] && exit 1
    # STUB_CREATE_RC: the adapter's own rc (6 = the credential was rejected, SWAS-113)
    if [ -n "${STUB_CREATE_RC:-}" ]; then echo "unverified: stub create failure$sfx" >&2; exit "$STUB_CREATE_RC"; fi
    # the fields fragment board.sh pipes in on STDIN (arg 7 is `-`) — a leg compares it byte-for-byte
    if [ -n "${STUB_BODY_FILE:-}" ]; then cat > "$STUB_BODY_FILE"; else cat > /dev/null; fi
    printf '%s\n' "${STUB_CREATED_KEY:-AB-99}"
    exit 0 ;;
  create-meta)
    # one recorded meta file per issue type: $STUB_CM_DIR/<type>.txt. rc 3 = the type is not in the project,
    # rc 4 = ambiguous (via STUB_CM_RC), any other non-zero = unverified with the adapter's own sentence on stderr
    if [ "${STUB_CM_RC:-0}" != 0 ]; then echo "unverified: stub create-meta failure" >&2; exit "$STUB_CM_RC"; fi
    [ -f "$STUB_CM_DIR/$5.txt" ] || { echo "refused: the issue type is not in this project's create-meta" >&2; exit 3; }
    case "$5" in
      Task) _tid=10003 ;;
      Story) _tid=10004 ;;
      *) _tid=10009 ;;
    esac
    printf '#type-id\t%s\n' "$_tid"
    cat "$STUB_CM_DIR/$5.txt"
    exit 0 ;;
  required-fields)
    # `required-fields <base> <flavour> <project> <type>`: the type-id line, then the leg's recorded required
    # lines from $STUB_RF_DIR/<type>.txt (none = nothing required); STUB_RF_RC non-zero = unverified
    if [ "${STUB_RF_RC:-0}" != 0 ]; then echo "unverified: stub required-fields failure" >&2; exit "$STUB_RF_RC"; fi
    printf '#type-id\t10003\n'
    if [ -n "${STUB_RF_DIR:-}" ] && [ -f "$STUB_RF_DIR/$5.txt" ]; then cat "$STUB_RF_DIR/$5.txt"; fi
    exit 0 ;;
  writable-create-keys)
    # the adapter's closed set; STUB_WCK names a file to narrow/replace it
    if [ -n "${STUB_WCK:-}" ] && [ -f "$STUB_WCK" ]; then cat "$STUB_WCK"; exit 0; fi
    printf 'customfield_N\npriority\ncomponents\nfixVersions\nduedate\nlabels\nparent\ndescription\n'
    exit 0 ;;
  comment)
    # `comment <base> <flavour> <project> <KEY> -`: the body arrives on STDIN (never argv); a leg compares it byte-for-byte.
    # STUB_COMMENT_RC non-zero = the adapter's refusal/failure with that rc and one fixed sentence
    if [ -n "${STUB_BODY_FILE:-}" ]; then cat > "$STUB_BODY_FILE"; else cat > /dev/null; fi
    if [ "${STUB_COMMENT_RC:-0}" != 0 ]; then echo "unverified: stub comment failure$sfx" >&2; exit "$STUB_COMMENT_RC"; fi
    printf '%s\n' "${STUB_COMMENT_ID:-10042}"
    exit 0 ;;
  show)
    # `show <base> <flavour> <project> <KEY> <size-map> <risk-map> <n>`: prints the leg's recorded card text; STUB_SHOW_RC non-zero = the adapter's rc
    if [ "${STUB_SHOW_RC:-0}" != 0 ]; then echo "unverified: stub show failure" >&2; exit "$STUB_SHOW_RC"; fi
    [ -n "${STUB_SHOW:-}" ] && [ -f "$STUB_SHOW" ] || exit 2
    cat "$STUB_SHOW"
    exit 0 ;;
  edit-meta)
    # the card's editmeta lines from $STUB_EM (rc 2 when the leg sets none)
    if [ "${STUB_EM_RC:-0}" != 0 ]; then echo "unverified: stub editmeta failure" >&2; exit "$STUB_EM_RC"; fi
    [ -n "${STUB_EM:-}" ] && [ -f "$STUB_EM" ] || exit 2
    cat "$STUB_EM"
    exit 0 ;;
  edit)
    # `edit <base> <flavour> <project> <KEY> <size-id|-> <risk-id|-> <metric-id|-> -`: the fragment arrives on STDIN; a leg compares it byte-for-byte
    if [ -n "${STUB_BODY_FILE:-}" ]; then cat > "$STUB_BODY_FILE"; else cat > /dev/null; fi
    if [ "${STUB_EDIT_RC:-0}" != 0 ]; then echo "refused: stub edit failure$sfx" >&2; exit "$STUB_EDIT_RC"; fi
    printf 'ok\n'
    exit 0 ;;
  rank)
    # `rank <base> <flavour> <project> KEY dir ANCHOR`: STUB_RANK_RC non-zero = that failure; else the write is marked done
    # (the file STUB_RANK_DONE), which switches `list-ranked` from STUB_RANKED_PRE to STUB_RANKED_POST
    if [ "${STUB_RANK_RC:-0}" != 0 ]; then echo "unverified: stub rank failure$sfx" >&2; exit "$STUB_RANK_RC"; fi
    if [ -n "${STUB_RANK_DONE:-}" ]; then : > "$STUB_RANK_DONE"; fi
    printf 'ranked %s %s %s\n' "$5" "$6" "$7"
    exit 0 ;;
  list-ranked)
    # KEY<TAB>STATUS lines from STUB_RANKED_PRE, or from STUB_RANKED_POST once a rank has been written
    if [ "${STUB_LIST_RC:-0}" != 0 ]; then echo "unverified: stub list failure" >&2; exit "$STUB_LIST_RC"; fi
    # STUB_LIST_RC_AFTER: fail only once the write is done (the post-read)
    if [ "${STUB_LIST_RC_AFTER:-0}" != 0 ] && [ -n "${STUB_RANK_DONE:-}" ] && [ -f "$STUB_RANK_DONE" ]; then
      echo "unverified: stub post-read failure" >&2; exit "$STUB_LIST_RC_AFTER"
    fi
    _lf="${STUB_RANKED_PRE:-}"
    if [ -n "${STUB_RANK_DONE:-}" ] && [ -f "$STUB_RANK_DONE" ] && [ -n "${STUB_RANKED_POST:-}" ]; then _lf=$STUB_RANKED_POST; fi
    [ -n "$_lf" ] && [ -f "$_lf" ] || exit 2
    cat "$_lf"
    exit 0 ;;
  get-fields)
    # the post-read: prints what the leg says the tracker holds (rc 2 when the leg sets none)
    [ -n "${STUB_GF:-}" ] && [ -f "$STUB_GF" ] || exit 2
    cat "$STUB_GF"
    exit 0 ;;
  *) exit 2 ;;
esac
STUB_EOF
  chmod +x "$bd_stub/tracker-jira.sh"
  _saved_jira=$BD_JIRA_SH
  BD_JIRA_SH="$bd_stub/tracker-jira.sh"

  # These legs call do_claim/do_move/do_create DIRECTLY, IN-PROCESS (never a spawned board.sh),
  # for the same reason start.sh's classifier stub legs call st_classify in-process: BD_JIRA_SH is
  # a plain shell variable (never read from the environment by a fresh process — see the header),
  # so only an in-process call sees this selftest's re-pointed value.
  # leg (j-claim): a good claim composes claim-ref + assign + transition, proven by post-read.
  # STUB_STATE_FILE makes the stub STATEFUL: pre-read sees the initial state (not yet claimed),
  # the transition call overwrites it, and the post-read then sees the NEW state — proving
  # board.sh's own order (pre-read -> ref -> tracker write -> post-read), not a static fixture.
  bd_sf1="$bd_base/.sf1"; printf 'Selected for Development' > "$bd_sf1"
  bd_out=$(cd "$bd_jclone" && STUB_STATE_FILE="$bd_sf1" do_claim ROW-JIRA-1 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then bd_pass "leg jira/claim: claim-ref + tracker write + proven post-read succeeds"
  else bd_fail_ "leg jira/claim: rc=$bd_rc out=[$bd_out]"; fi
  if git ls-remote "$bd_remote" refs/claims/ROW-JIRA-1 2>/dev/null | grep -q refs/claims/ROW-JIRA-1; then
    bd_pass "leg jira/claim-ref: the git ref was taken FIRST (S-5 order) — present on the fixture remote"
  else
    bd_fail_ "leg jira/claim-ref: refs/claims/ROW-JIRA-1 absent after a successful jira claim"
  fi

  # leg (j-claim-compensate): the tracker write fails -> claim-ref is compensated (S-5), rc non-zero.
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' STUB_TRANSITION_FAIL=1 do_claim ROW-JIRA-2 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ]; then bd_pass "leg jira/claim-fail: a failed tracker write yields non-zero"
  else bd_fail_ "leg jira/claim-fail: a failed tracker write wrongly returned 0"; fi
  if git ls-remote "$bd_remote" refs/claims/ROW-JIRA-2 2>/dev/null | grep -q refs/claims/ROW-JIRA-2; then
    bd_fail_ "leg jira/claim-fail-compensated: refs/claims/ROW-JIRA-2 was LEFT BEHIND after a failed tracker write (S-5 compensation broke)"
  else
    bd_pass "leg jira/claim-fail-compensated: the claim ref was compensated (deleted) after the tracker write failed (S-5)"
  fi

  # leg (j-claim-preread-refuse): the pre-read already shows the target state -> refused before
  # any ref is pushed (a cheap proxy for "a human already holds it").
  bd_out=$(cd "$bd_jclone" && STUB_STATE='In Progress' do_claim ROW-JIRA-3 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 3 ]; then bd_pass "leg jira/preread-refuse: a row already In Progress in the tracker is refused before any ref push (rc 3)"
  else bd_fail_ "leg jira/preread-refuse: expected rc 3, got rc=$bd_rc out=[$bd_out]"; fi
  if git ls-remote "$bd_remote" refs/claims/ROW-JIRA-3 2>/dev/null | grep -q refs/claims/ROW-JIRA-3; then
    bd_fail_ "leg jira/preread-refuse-noref: a pre-read refusal wrongly pushed a claim ref"
  else
    bd_pass "leg jira/preread-refuse-noref: a pre-read refusal pushed NO ref"
  fi

  # leg (j-move): a §4.1 token resolves to the conf's state name and is proven by post-read.
  bd_out=$(cd "$bd_jclone" && STUB_STATE=Done do_move ROW-JIRA-4 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then bd_pass "leg jira/move: a §4.1 token resolves + transitions + proves via post-read"
  else bd_fail_ "leg jira/move: rc=$bd_rc out=[$bd_out]"; fi

  # leg (j-move-backward): a backward move (done -> backlog) is first-class, not special-cased.
  bd_out=$(cd "$bd_jclone" && STUB_STATE=Backlog do_move ROW-JIRA-5 backlog 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then bd_pass "leg jira/move-backward: a backward move (-> backlog) is first-class, not refused"
  else bd_fail_ "leg jira/move-backward: rc=$bd_rc out=[$bd_out]"; fi

  # leg (j-move-badtoken): a non-§4.1 token is refused offline, before any tracker call.
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.movelog" do_move ROW-JIRA-6 "not a real state" 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_base/.movelog" ]; then
    bd_pass "leg jira/move-badtoken: a non-§4.1 state token is refused before any tracker call"
  else
    bd_fail_ "leg jira/move-badtoken: rc=$bd_rc, dispatched=$([ -s "$bd_base/.movelog" ] && echo yes || echo no)"
  fi

  # leg (j-move-postread-mismatch): the transition call succeeds but the post-read proves a
  # DIFFERENT state -> treated as unproven, non-zero.
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' do_move ROW-JIRA-7 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ]; then bd_pass "leg jira/move-postread-mismatch: a post-read that does not confirm the new state is non-zero"
  else bd_fail_ "leg jira/move-postread-mismatch: wrongly returned 0 despite a mismatched post-read"; fi

  # ── release legs (LAND-WRITES-CARD-STATE): on a tracker, `--stale` (proof: a merged PR) ends at state.done and a
  # plain release ends at state.ready. A gh stub on PATH answers release-ref's P2 query from $bd_gh/prlist. ────────
  bd_gh="$bd_base/gh"; mkdir -p "$bd_gh"; printf 'MERGED false\n' > "$bd_gh/prlist"
  cat > "$bd_gh/gh" <<'GH_EOF'
#!/bin/sh
case "$1" in pr) cat "$(dirname "$0")/prlist" ;; *) exit 1 ;; esac
GH_EOF
  chmod +x "$bd_gh/gh"
  bd_rl_log="$bd_base/.rllog"; bd_rl_sf="$bd_base/.rlsf"
  bd_refpresent() { git ls-remote "$bd_remote" "refs/claims/$1" 2>/dev/null | grep -q "refs/claims/$1"; }
  # bd_rl_claim <ROW>: take a real claim (the stub card ends In Progress), log reset
  bd_rl_claim() {
    printf 'Selected for Development' > "$bd_rl_sf"
    (cd "$bd_jclone" && STUB_STATE_FILE="$bd_rl_sf" do_claim "$1" --branch "feat/$1") >/dev/null 2>&1 || true
    : > "$bd_rl_log"
  }
  # bd_rl <ROW> [args]: one release, in-process, gh stubbed, the stub card state in $bd_rl_sf, STUB_* passed through
  bd_rl() {
    _rl_row=$1; shift
    bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" do_release "$_rl_row" "$@" 2>&1); bd_rc=$?
  }

  # C3 (positive): a held claim + a merged PR -> `--stale` ends at Done, the ref is gone, proven by the post-read
  bd_rl_claim AB-10
  bd_rl AB-10 --stale
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = Done ] && ! bd_refpresent AB-10 && grep -q '^transition .* AB-10 Done$' "$bd_rl_log"; then
    bd_pass "leg jira/release-stale-done: release --stale on a held claim + merged PR ends the card at Done and deletes the ref, proven by post-read"
  else bd_fail_ "leg jira/release-stale-done: rc=$bd_rc state=[$(cat "$bd_rl_sf")] out=[$bd_out]"; fi

  # C3 (negative): the holder's plain release is NOT the merged close — it still ends at Ready, never Done
  bd_rl_claim AB-11
  bd_rl AB-11
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = 'Selected for Development' ] && ! bd_refpresent AB-11; then
    bd_pass "leg jira/release-plain-ready: a plain release (abandoned claim) still ends at Ready, not Done"
  else bd_fail_ "leg jira/release-plain-ready: rc=$bd_rc state=[$(cat "$bd_rl_sf")] out=[$bd_out]"; fi

  # C4 (negative): the transition fails -> rc 1, the card is not Done, and the claim ref is STILL HELD (S-5 order)
  bd_rl_claim AB-12
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_TRANSITION_FAIL=1 do_release AB-12 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && [ "$(cat "$bd_rl_sf")" = 'In Progress' ] && bd_refpresent AB-12; then
    bd_pass "leg jira/release-stale-order: a failed transition leaves rc 1, the card unmoved and refs/claims/AB-12 still held (S-5)"
  else bd_fail_ "leg jira/release-stale-order: rc=$bd_rc state=[$(cat "$bd_rl_sf")] ref=$(bd_refpresent AB-12 && echo held || echo gone) out=[$bd_out]"; fi

  # C5 (negative): the card is already Done and no ref is held -> rc 0 and NO transition call reached the adapter
  printf 'Done' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_rl AB-13 --stale
  if [ "$bd_rc" -eq 0 ] && ! grep -q '^transition ' "$bd_rl_log" && printf '%s' "$bd_out" | grep -q 'no claim to release'; then
    bd_pass "leg jira/release-stale-idempotent: an already-Done card with no claim is rc 0 and makes no transition call"
  else bd_fail_ "leg jira/release-stale-idempotent: rc=$bd_rc log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  # ...and with the claim still held on a Done card: ref-only (no transition), the ref is deleted
  bd_rl_claim AB-14
  printf 'Done' > "$bd_rl_sf"
  bd_rl AB-14 --stale
  if [ "$bd_rc" -eq 0 ] && ! grep -q '^transition ' "$bd_rl_log" && ! bd_refpresent AB-14; then
    bd_pass "leg jira/release-stale-done-held: an already-Done card with a held ref is released ref-only (no transition call)"
  else bd_fail_ "leg jira/release-stale-done-held: rc=$bd_rc log=[$(cat "$bd_rl_log")] ref=$(bd_refpresent AB-14 && echo held || echo gone) out=[$bd_out]"; fi

  # no claim ref, card not Done: the card is still moved (a manual forge-UI merge), and the output says there was no claim
  printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_rl AB-15 --stale
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = Done ] && printf '%s' "$bd_out" | grep -q 'no claim to release' \
     && printf '%s' "$bd_out" | grep -qF "UNPROVEN — no claim ref on 'AB-15', so no merged-PR proof was checked; moving to 'Done' on the caller's word." \
     && printf '%s' "$bd_out" | grep -qF 'merge proof not checked'; then
    bd_pass "leg jira/release-stale-noclaim: no claim ref + card not Done -> the card is moved to Done, the output says no claim and UNPROVEN"
  else bd_fail_ "leg jira/release-stale-noclaim: rc=$bd_rc state=[$(cat "$bd_rl_sf")] out=[$bd_out]"; fi

  # the merged-PR proof still gates a HELD claim: an unmerged PR refuses before any transition
  bd_rl_claim AB-16
  printf 'CLOSED false\n' > "$bd_gh/prlist"
  bd_rl AB-16 --stale
  printf 'MERGED false\n' > "$bd_gh/prlist"
  if [ "$bd_rc" -eq 1 ] && [ "$(cat "$bd_rl_sf")" = 'In Progress' ] && bd_refpresent AB-16 && ! grep -q '^transition ' "$bd_rl_log"; then
    bd_pass "leg jira/release-stale-unproven: a held claim without a merged PR is refused before any transition (the card is not closed on no proof)"
  else bd_fail_ "leg jira/release-stale-unproven: rc=$bd_rc state=[$(cat "$bd_rl_sf")] out=[$bd_out]"; fi

  # ── SWAS-1409 (errata E1): land.keep_open. OFF (the fixture conf has no key): unticked items change nothing and
  # open-items is never called. ON: a card with unticked items / the label / an unreadable answer ends at Ready. ────────
  bd_rl_claim AB-71
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-71 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = Done ] && ! grep -q '^open-items ' "$bd_rl_log" && ! printf '%s' "$bd_out" | grep -q 'OPEN'; then
    bd_pass "leg jira/keep-open-off: with no land.keep_open key, 2 unticked items still close the card to Done and open-items is never called"
  else bd_fail_ "leg jira/keep-open-off: rc=$bd_rc state=[$(cat "$bd_rl_sf")] log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  bd_ko_conf="$bd_jclone/.kit/tracker.conf"; cp "$bd_ko_conf" "$bd_base/.ko-conf-orig"
  printf 'land.keep_open=on\n' >> "$bd_ko_conf"
  # RS-OPEN-HELD: a held claim + a merged PR + 2 unticked -> Ready, the ref gone, a transition to Ready and none to Done
  bd_rl_claim AB-72
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-72 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = 'Selected for Development' ] && ! bd_refpresent AB-72 \
     && grep -q '^transition .* AB-72 Selected for Development$' "$bd_rl_log" && ! grep -q '^transition .* Done$' "$bd_rl_log" \
     && printf '%s' "$bd_out" | grep -qF "board release: OPEN — 'AB-72' keeps 2 unticked checklist item(s); card goes to 'Selected for Development'." \
     && printf '%s' "$bd_out" | grep -qF "kept open at 'Selected for Development'"; then
    bd_pass "leg jira/keep-open-held: land.keep_open=on, a held claim and 2 unticked -> Ready (not Done), the ref deleted, the OPEN line names the count"
  else bd_fail_ "leg jira/keep-open-held: rc=$bd_rc state=[$(cat "$bd_rl_sf")] log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  # RS-DONE-STAYS: already Done with unticked items -> no open-items call, no transition, stays Done
  printf 'Done' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-73 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = Done ] && ! grep -q '^transition ' "$bd_rl_log" && ! grep -q '^open-items ' "$bd_rl_log"; then
    bd_pass "leg jira/keep-open-done-stays: a card already Done is never reopened (no checklist read, no transition)"
  else bd_fail_ "leg jira/keep-open-done-stays: rc=$bd_rc state=[$(cat "$bd_rl_sf")] log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  # RS-RERUN: at Ready, no claim, unticked -> rc 0 OPEN with no transition call (Jira has no Ready -> Ready)
  printf 'Selected for Development' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=1 do_release AB-74 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && ! grep -q '^transition ' "$bd_rl_log" && printf '%s' "$bd_out" | grep -qF "board release: OPEN — 'AB-74' keeps 1 unticked"; then
    bd_pass "leg jira/keep-open-rerun: a kept-open card at Ready re-released is rc 0 with the OPEN line and no transition call"
  else bd_fail_ "leg jira/keep-open-rerun: rc=$bd_rc log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  # the label alone, and an unreadable answer, keep the card open too (no claim: moved on the caller's word, to Ready)
  printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_KEEPOPEN=yes do_release AB-75 --stale 2>&1); bd_rc=$?
  bd_ko_l="$bd_rc|$(cat "$bd_rl_sf")|$(printf '%s' "$bd_out" | grep -c 'carries the kit-keep-open label')"
  printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_OI_FAIL=1 do_release AB-75 --stale 2>&1); bd_rc=$?
  bd_ko_u="$bd_rc|$(cat "$bd_rl_sf")|$(printf '%s' "$bd_out" | grep -c 'could not read the checklist')"
  if [ "$bd_ko_l" = '0|Selected for Development|1' ] && [ "$bd_ko_u" = '0|Selected for Development|1' ]; then
    bd_pass "leg jira/keep-open-label-unread: the kit-keep-open label, and an unreadable open-items answer (fail-safe), each end at Ready with their OPEN line"
  else bd_fail_ "leg jira/keep-open-label-unread: label=[$bd_ko_l] unread=[$bd_ko_u] out=[$bd_out]"; fi
  # RS-NOREADY: kept open but state.ready unmapped -> rc 1, the sentence, no transition
  grep -v '^state.ready=' "$bd_ko_conf" > "$bd_base/.ko-conf-nr"; cp "$bd_base/.ko-conf-nr" "$bd_ko_conf"
  printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=3 do_release AB-76 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && [ "$(cat "$bd_rl_sf")" = 'In Progress' ] && ! grep -q '^transition ' "$bd_rl_log" && printf '%s' "$bd_out" | grep -qF 'no state.ready mapping; card left as is'; then
    bd_pass "leg jira/keep-open-noready: kept open with no state.ready mapping refuses rc 1, card left as is, no transition (never falls back to Done)"
  else bd_fail_ "leg jira/keep-open-noready: rc=$bd_rc state=[$(cat "$bd_rl_sf")] log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  cp "$bd_base/.ko-conf-orig" "$bd_ko_conf"
  printf 'land.keep_open=on\n' >> "$bd_ko_conf"
  # RS-MALFORMED: every rc-0 answer outside the closed two-line grammar is unreadable -> Ready (fail-safe), never Done
  bd_ko_bad=""
  for bd_ko_raw in 'unticked\tabc\nkeep-open\tno\n' 'unticked\t0\nkeep-open\tmaybe\n' 'unticked\t0\n' '' \
      'unticked\t0\nkeep-open\tno\nunticked\t0\n' 'unticked\t1234567890\nkeep-open\tno\n'; do
    printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
    bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_OI_RAW="$bd_ko_raw" do_release AB-77 --stale 2>&1); bd_rc=$?
    if [ "$bd_rc" -ne 0 ] || [ "$(cat "$bd_rl_sf")" != 'Selected for Development' ] || ! printf '%s' "$bd_out" | grep -q 'could not read the checklist'; then
      bd_ko_bad="$bd_ko_bad [$bd_ko_raw]: rc=$bd_rc state=$(cat "$bd_rl_sf")"
    fi
  done
  if [ -z "$bd_ko_bad" ]; then
    bd_pass "leg jira/keep-open-malformed: a non-digit count, a flag not yes|no, a missing line, an empty answer, a third line and a 10-digit count each end at Ready as unreadable"
  else bd_fail_ "leg jira/keep-open-malformed:$bd_ko_bad"; fi
  # RS-PREREAD: the pre-read fails (the card might be Done) -> rc 2, no checklist read, no transition
  printf 'denied' > "$bd_rl_sf"; : > "$bd_rl_log"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-78 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && ! grep -q '^transition ' "$bd_rl_log" && ! grep -q '^open-items ' "$bd_rl_log" \
     && printf '%s' "$bd_out" | grep -qF "could not read the card 'AB-78' before the checklist check; nothing was changed."; then
    bd_pass "leg jira/keep-open-preread: a failed pre-read under land.keep_open=on refuses rc 2 with no checklist read and no transition (a Done card is never reopened)"
  else bd_fail_ "leg jira/keep-open-preread: rc=$bd_rc log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  # A13 for the OPEN line: an escape-shaped state.ready reaches stdout byte for byte (printf '%s\n', never echo)
  bd_ko_a13bad=""
  for bd_a13 in '\033[2J' 'X\cY'; do
    grep -v '^state.ready=' "$bd_base/.ko-conf-orig" > "$bd_ko_conf"
    printf 'state.ready=%s\nland.keep_open=on\n' "$bd_a13" >> "$bd_ko_conf"
    printf 'In Progress' > "$bd_rl_sf"; : > "$bd_rl_log"
    bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-79 --stale 2>&1); bd_rc=$?
    printf '%s\n' "$bd_out" | grep -qxF "board release: OPEN — 'AB-79' keeps 2 unticked checklist item(s); card goes to '$bd_a13'." \
      || bd_ko_a13bad="$bd_ko_a13bad [$bd_a13] rc=$bd_rc out=[$bd_out]"
  done
  if [ -z "$bd_ko_a13bad" ]; then
    bd_pass "leg jira/keep-open-a13: an escape-shaped state.ready (\\033[2J, X\\cY) reaches the OPEN line byte for byte"
  else bd_fail_ "leg jira/keep-open-a13:$bd_ko_a13bad"; fi
  # an EXPLICIT land.keep_open=off is today's path too: Done, open-items never called
  cp "$bd_base/.ko-conf-orig" "$bd_ko_conf"; printf 'land.keep_open=off\n' >> "$bd_ko_conf"
  bd_rl_claim AB-80
  bd_out=$(cd "$bd_jclone" && PATH="$bd_gh:$PATH" STUB_LOG="$bd_rl_log" STUB_STATE_FILE="$bd_rl_sf" STUB_UNTICKED=2 do_release AB-80 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_rl_sf")" = Done ] && ! grep -q '^open-items ' "$bd_rl_log"; then
    bd_pass "leg jira/keep-open-explicit-off: land.keep_open=off closes the card to Done with 2 unticked items and never calls open-items"
  else bd_fail_ "leg jira/keep-open-explicit-off: rc=$bd_rc state=[$(cat "$bd_rl_sf")] log=[$(cat "$bd_rl_log")] out=[$bd_out]"; fi
  cp "$bd_base/.ko-conf-orig" "$bd_ko_conf"

  # A13 (SWAS-1238): an escape-shaped status name reaches a stdout OK line byte for byte. A name such as \033[2J or X\cY is
  # admitted; `echo` would turn it into an ESC byte or cut the line under dash, `printf '%s\n'` never does. The OK line of
  # bd_release_proof (the stub card shows the name) and the OK line of do_move (a conf whose state.done is the name).
  bd_a13c="$bd_base/a13-clone"
  cp -R "$bd_jclone" "$bd_a13c"
  for bd_a13 in '\033[2J' 'X\cY'; do
    bd_out=$(_btbase=https://ex.atlassian.net _btflavour=cloud _btproject=AB _row=AB-60 _target=$bd_a13; STUB_STATE=$bd_a13; export STUB_STATE; bd_release_proof "released (tracker transition to '$bd_a13' + ref deleted)" 2>&1); bd_rc=$?
    bd_want="board release: OK — \`AB-60\` released (tracker transition to '$bd_a13' + ref deleted), proven by post-read."
    if [ "$bd_rc" -eq 0 ] && [ "$bd_out" = "$bd_want" ]; then
      bd_pass "leg jira/a13-release-ok: an escape-shaped status name reaches bd_release_proof's OK line byte for byte (no ESC, the line not cut)"
    else bd_fail_ "leg jira/a13-release-ok: name=[$bd_a13] rc=$bd_rc out=[$bd_out]"; fi
    grep -v '^state.done=' "$bd_jclone/.kit/tracker.conf" > "$bd_a13c/.kit/tracker.conf"
    printf 'state.done=%s\n' "$bd_a13" >> "$bd_a13c/.kit/tracker.conf"
    bd_out=$(cd "$bd_a13c" && STUB_STATE=$bd_a13 do_move AB-61 'done' 2>&1); bd_rc=$?
    bd_want="board move: OK — \`AB-61\` -> '$bd_a13' (done), proven by post-read."
    if [ "$bd_rc" -eq 0 ] && [ "$bd_out" = "$bd_want" ]; then
      bd_pass "leg jira/a13-move-ok: an escape-shaped status name reaches do_move's OK line byte for byte (no ESC, the line not cut)"
    else bd_fail_ "leg jira/a13-move-ok: name=[$bd_a13] rc=$bd_rc out=[$bd_out]"; fi
  done

  # ── SWAS-1146 legs: a claim recorded on the default branch is re-pointed by its holder with `claim <ROW> --branch <b>`,
  # through claim-ref (the real board-claim.sh), with NO tracker call. This fixture remote's HEAD is not pinned (a bare
  # `git init`), so these legs point it at main and RESTORE it after, so the later legs' fresh clones check out what they did.
  bd_head0=$(git --git-dir="$bd_remote" symbolic-ref HEAD 2>/dev/null || echo refs/heads/master)
  git --git-dir="$bd_remote" symbolic-ref HEAD refs/heads/main
  bd_rp_sf="$bd_base/.rpsf"; bd_rp_log="$bd_base/.rplog"
  # bd_rp_claim <ROW> <branch>: a fresh claim in-process (the stub card ends In Progress); output in bd_out, rc in bd_rc
  bd_rp_claim() {
    printf 'Selected for Development' > "$bd_rp_sf"
    bd_out=$(cd "$bd_jclone" && STUB_STATE_FILE="$bd_rp_sf" do_claim "$1" --branch "$2" 2>&1); bd_rc=$?
  }

  # C1146-JR-1: re-point your own default-branch claim; no tracker call reaches the stub
  bd_rp_claim AB-20 main
  if [ "$bd_rc" -eq 0 ] && printf '%s' "$bd_out" | grep -qF 'claim-ref: WARN'; then
    bd_pass "leg C1146-JR-1/warn: a claim recorded on the default branch prints claim-ref's WARN through board.sh"
  else bd_fail_ "leg C1146-JR-1/warn: rc=$bd_rc out=[$bd_out]"; fi
  bd_rp_sha0=$(git --git-dir="$bd_remote" rev-parse refs/claims/AB-20 2>/dev/null || echo none)
  : > "$bd_rp_log"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rp_log" STUB_STATE_FILE="$bd_rp_sf" do_claim AB-20 --branch feat/ab-20-x 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && printf '%s\n' "$bd_out" | grep -qxF 'board claim: OK — AB-20 re-pointed from main to feat/ab-20-x (proven by the lease push)'; then
    bd_pass "leg C1146-JR-1/ok: the holder's claim --branch re-points and prints the OK line (rc 0)"
  else bd_fail_ "leg C1146-JR-1/ok: rc=$bd_rc out=[$bd_out]"; fi
  if [ ! -s "$bd_rp_log" ]; then bd_pass "leg C1146-JR-1/no-tracker-call: the re-point made no tracker call"
  else bd_fail_ "leg C1146-JR-1/no-tracker-call: the stub was called: [$(cat "$bd_rp_log")]"; fi
  bd_rp_blob=$(git --git-dir="$bd_remote" show refs/claims/AB-20:CLAIM 2>/dev/null || true)
  if printf '%s\n' "$bd_rp_blob" | grep -qxF 'branch: feat/ab-20-x' && printf '%s\n' "$bd_rp_blob" | grep -qxF 'rebound-from: main' \
     && [ "$(git --git-dir="$bd_remote" rev-parse refs/claims/AB-20^ 2>/dev/null || echo none)" = "$bd_rp_sha0" ]; then
    bd_pass "leg C1146-JR-1/record: the claim now records branch feat/ab-20-x, rebound-from main, as a child of the old claim"
  else bd_fail_ "leg C1146-JR-1/record: blob=[$bd_rp_blob] sha0=[$bd_rp_sha0]"; fi

  # C1146-JR-2: the ref is deleted after board.sh's check and before claim-ref's probe -> rc 2, nothing re-created
  bd_rp_claim AB-21 main
  bd_rp_real=$BD_CLAIM_SH
  cat > "$bd_base/rp-wrap.sh" <<RPWRAP_EOF
#!/bin/sh
[ "\$1" != claim-ref ] || git --git-dir="$bd_remote" update-ref -d "refs/claims/\$2"
exec sh "$bd_rp_real" "\$@"
RPWRAP_EOF
  : > "$bd_rp_log"
  BD_CLAIM_SH="$bd_base/rp-wrap.sh"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rp_log" STUB_STATE_FILE="$bd_rp_sf" do_claim AB-21 --branch feat/ab-21-x 2>&1); bd_rc=$?
  BD_CLAIM_SH=$bd_rp_real
  if [ "$bd_rc" -eq 2 ] && ! bd_refpresent AB-21 && [ ! -s "$bd_rp_log" ]; then
    bd_pass "leg C1146-JR-2/gone: a claim deleted after board.sh's check is not re-created (rc 2, no ref, no tracker call)"
  else bd_fail_ "leg C1146-JR-2/gone: rc=$bd_rc ref=$(bd_refpresent AB-21 && echo present || echo absent) log=[$(cat "$bd_rp_log")] out=[$bd_out]"; fi

  # C1146-JR-2b: the ref MOVES (a racing child) after board.sh's check and before claim-ref's probe -> rc 2, the racer's commit is kept
  bd_rp_claim AB-25 main
  bd_rpk_sha0=$(git --git-dir="$bd_remote" rev-parse refs/claims/AB-25 2>/dev/null || echo none)
  bd_rpk_tree=$(git --git-dir="$bd_remote" rev-parse "$bd_rpk_sha0^{tree}" 2>/dev/null || echo none)
  bd_rpk_kid=$(printf 'racing child\n' | GIT_AUTHOR_NAME=Racer GIT_AUTHOR_EMAIL=race@example.com GIT_COMMITTER_NAME=Racer GIT_COMMITTER_EMAIL=race@example.com git --git-dir="$bd_remote" commit-tree "$bd_rpk_tree" -p "$bd_rpk_sha0" 2>/dev/null || echo none)
  cat > "$bd_base/rp-wrap-move.sh" <<RPWRAPMOVE_EOF
#!/bin/sh
[ "\$1" != claim-ref ] || git --git-dir="$bd_remote" update-ref "refs/claims/\$2" "$bd_rpk_kid"
exec sh "$bd_rp_real" "\$@"
RPWRAPMOVE_EOF
  : > "$bd_rp_log"
  BD_CLAIM_SH="$bd_base/rp-wrap-move.sh"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rp_log" STUB_STATE_FILE="$bd_rp_sf" do_claim AB-25 --branch feat/ab-25-x 2>&1); bd_rc=$?
  BD_CLAIM_SH=$bd_rp_real
  if [ "$bd_rc" -eq 2 ] && [ "$bd_rpk_kid" != none ] && [ "$(git --git-dir="$bd_remote" rev-parse refs/claims/AB-25 2>/dev/null || echo absent)" = "$bd_rpk_kid" ] && [ ! -s "$bd_rp_log" ]; then
    bd_pass "leg C1146-JR-2b/moved: a claim moved after board.sh's check is not overwritten (rc 2, ref still the racer's child, no tracker call)"
  else bd_fail_ "leg C1146-JR-2b/moved: rc=$bd_rc kid=[$bd_rpk_kid] ref=[$(git --git-dir="$bd_remote" rev-parse refs/claims/AB-25 2>/dev/null || echo absent)] log=[$(cat "$bd_rp_log")] out=[$bd_out]"; fi

  # C1146-BR-1 (regression pin): --branch still passes through on a fresh claim
  bd_rp_claim AB-22 fix/y
  if [ "$bd_rc" -eq 0 ] && git --git-dir="$bd_remote" show refs/claims/AB-22:CLAIM 2>/dev/null | grep -qxF 'branch: fix/y'; then
    bd_pass "leg C1146-BR-1/pass-through: a fresh claim --branch fix/y records branch fix/y"
  else bd_fail_ "leg C1146-BR-1/pass-through: rc=$bd_rc out=[$bd_out]"; fi

  # C1146-E5: a plain `claim <ROW>` on a card the stub shows In Progress is refused rc 3; the refusal names the re-point
  # command only when the claim is the caller's AND records the default branch (a) — never for a feature-branch claim (b)
  bd_rp_claim AB-23 main
  printf 'In Progress' > "$bd_rp_sf"
  bd_out=$(cd "$bd_jclone" && STUB_STATE_FILE="$bd_rp_sf" do_claim AB-23 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 3 ] && printf '%s\n' "$bd_out" | grep -qxF 'To point this claim at the branch whose PR finishes the row: sh scripts/board.sh claim AB-23 --branch <that branch>'; then
    bd_pass "leg C1146-E5/default: a plain claim refused for In Progress, on your own default-branch claim, names the --branch re-point (rc 3)"
  else bd_fail_ "leg C1146-E5/default: rc=$bd_rc out=[$bd_out]"; fi
  bd_rp_claim AB-24 feat/ab-24-x
  printf 'In Progress' > "$bd_rp_sf"
  bd_out=$(cd "$bd_jclone" && STUB_STATE_FILE="$bd_rp_sf" do_claim AB-24 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 3 ] && ! printf '%s' "$bd_out" | grep -qF 'To point this claim at the branch'; then
    bd_pass "leg C1146-E5/feature-branch: a refusal on a claim recorded on a feature branch does not name the re-point (rc 3)"
  else bd_fail_ "leg C1146-E5/feature-branch: rc=$bd_rc out=[$bd_out]"; fi

  for _rp_r in AB-20 AB-21 AB-22 AB-23 AB-24 AB-25; do git --git-dir="$bd_remote" update-ref -d "refs/claims/$_rp_r" 2>/dev/null || true; done
  git --git-dir="$bd_remote" symbolic-ref HEAD "$bd_head0"

  # ── create legs (BOARD-CREATE-HONOURS-FIELD-MAP): per-type recorded meta files + a scriptable
  # post-read; every "refused" leg asserts ZERO `create` calls reached the stub (the POST). ─────────
  bd_cc="$bd_base/jira-clone-create"
  git clone -q "$bd_remote" "$bd_cc" 2>/dev/null
  (
    cd "$bd_cc"
    git config user.name "Fixture Dev"; git config user.email "dev@example.com"; git config commit.gpgsign false
    mkdir -p .kit
    printf 'Backlog backend: jira\n' > CLAUDE.md
    : > .kit/tracker.conf
    git add -A
    git commit -q -m "fixture: jira backend, create legs"
  )
  bd_cmdir="$bd_base/cm"; mkdir -p "$bd_cmdir/dc" "$bd_cmdir/nolabels" "$bd_cmdir/nodesc" "$bd_cmdir/num" "$bd_cmdir/str"
  bd_cm_cur="$bd_cmdir"; bd_cm_rc_cur=0
  bd_cm_lines() { # <type> <size-id> <risk-id>
    printf '%s\tcustomfield_%s\toption\tSize\tXS|S|M|L|XL\n%s\tcustomfield_%s\toption\tRisk\tLow|Medium|High\n%s\tdescription\tstring\tDescription\t\n%s\tlabels\tarray\tLabels\t\n%s\tparent\tissuelink\tParent\t\n' "$1" "$2" "$1" "$3" "$1" "$1" "$1"
  }
  bd_cm_lines Task 10046 10047 > "$bd_cmdir/Task.txt"
  bd_cm_lines Story 10043 10044 > "$bd_cmdir/Story.txt"
  printf 'Task\tcustomfield_10200\toption\tSize\tS|M\nTask\tdescription\tstring\tDescription\t\nTask\tlabels\tarray\tLabels\t\nTask\tcustomfield_10100\tany\tEpic Link\t\n' > "$bd_cmdir/dc/Task.txt"
  bd_cr_gf="$bd_base/.gf"; bd_cr_body="$bd_base/.crbody"; bd_cr_log="$bd_base/.crlog"
  # required-fields fixtures (TRACKER-REQUIRED-FIELDS-DISCOVERY): $bd_rfdir/<type>.txt, one required line per field;
  # bd_cx = extra conf lines (create.<token>=...) appended by bd_conf; bd_rf_rc_cur / bd_wck_cur script the stub
  bd_rfdir="$bd_base/rf"; mkdir -p "$bd_rfdir"; bd_cx=""; bd_rf_rc_cur=0; bd_wck_cur=""
  # bd_conf <size-map|-> <risk-map|-> <flavour> [create.issuetype]: rewrite the clone's conf for one leg
  bd_conf() {
    { printf 'version=1\nbackend=jira\nbase_url=https://ex.atlassian.net\nflavour=%s\nauth=basic\nproject=AB\nstate.ready=Selected for Development\nstate.in-progress=In Progress\nstate.done=Done\n' "$3"
      [ "$1" = - ] || printf 'field.size=%s\n' "$1"
      [ "$2" = - ] || printf 'field.risk=%s\n' "$2"
      [ -z "${4:-}" ] || printf 'create.issuetype=%s\n' "$4"
      [ -z "$bd_cx" ] || printf '%s\n' "$bd_cx"
    } > "$bd_cc/.kit/tracker.conf"
  }
  # bd_posts: how many `create` (the POST) calls the stub saw this leg; create-meta is a different verb
  bd_posts() { grep -c '^create ' "$bd_cr_log" 2>/dev/null || true; }
  # bd_cr <args…>: one create, in-process, stderr folded in; the stub log/body/gf are reset first
  bd_cr() {
    : > "$bd_cr_log"; rm -f "$bd_cr_body"
    bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_BODY_FILE="$bd_cr_body" STUB_CM_DIR="$bd_cm_cur" STUB_CM_RC="$bd_cm_rc_cur" STUB_GF="$bd_cr_gf" STUB_RF_DIR="$bd_rfdir" STUB_RF_RC="$bd_rf_rc_cur" STUB_WCK="$bd_wck_cur" do_create "$@" 2>&1); bd_rc=$?
  }
  printf 'issuetype\tTask\nparent\tAB-5\ncustomfield_10046\tS\ncustomfield_10047\tLow\n' > "$bd_cr_gf"

  # leg (create-select): size/risk select fields, parent and a multi-line description -> the exact
  # fragment (a case-insensitive `s` becomes the allowed value `S`), ONE POST, proven by the post-read.
  bd_conf customfield_10046 customfield_10047 cloud
  bd_cr --title "a new row" --size s --risk low --parent AB-5 --description "line one
line two"
  bd_want='{"customfield_10046":{"value":"S"},"customfield_10047":{"value":"Low"},"parent":{"key":"AB-5"},"description":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"line one"}]},{"type":"paragraph","content":[{"type":"text","text":"line two"}]}]}}'
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = "$bd_want" ] && [ "$(bd_posts)" = 1 ] && printf '%s' "$bd_out" | grep -q 'AB-99'; then
    bd_pass "leg jira/create-select: select Size/Risk (case-insensitive -> canonical), parent and an ADF description build the exact fragment, one POST, proven by post-read"
  else bd_fail_ "leg jira/create-select: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi

  # leg (create-label): label mappings write `<prefix>:<value>` labels (the reader's own grammar)
  bd_conf label:size label:risk cloud
  printf 'issuetype\tTask\nlabels\trisk:low size:S\n' > "$bd_cr_gf"
  bd_cr --title "x" --size S --risk low
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"labels":["size:S","risk:low"]}' ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-label: label:size / label:risk write the labels size:S and risk:low, proven by the post-read"
  else bd_fail_ "leg jira/create-label: rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_cr --title "x" --size 'a b'
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ]; then
    bd_pass "leg jira/create-label-grammar: a label value outside [A-Za-z0-9_-]{1,32} is refused before any POST"
  else bd_fail_ "leg jira/create-label-grammar: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi

  # leg (create-wrong-type): the conf maps Task's field ids; --type Story's screen has other ids ->
  # refused BEFORE any POST, naming Story's own id. The create-meta call proves the check really ran.
  bd_conf customfield_10046 customfield_10047 cloud
  bd_cr --title "x" --type Story --size S
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && grep -q '^create-meta .* Story$' "$bd_cr_log" \
     && printf '%s' "$bd_out" | grep -q 'customfield_10043'; then
    bd_pass "leg jira/create-wrong-type: a Task-mapped conf with --type Story is refused with ZERO POSTs, naming Story's own customfield_10043"
  else bd_fail_ "leg jira/create-wrong-type: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi

  # leg (create-bad-value): a value outside the select's allowed set -> refused, the set listed, zero POSTs
  bd_cr --title "x" --size XXL
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'XS, S, M, L, XL'; then
    bd_pass "leg jira/create-bad-value: a select value outside the allowed set is refused, the allowed set listed, zero POSTs"
  else bd_fail_ "leg jira/create-bad-value: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi

  # leg (create-unmapped): field.size=none, or unmapped, with --size -> refused, never silently dropped
  bd_conf none - cloud
  bd_cr --title "x" --size S
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  bd_cr --title "x" --risk low
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] \
     && printf '%s' "$bd_o1" | grep -qF 'field.size is not mapped to a writable field' \
     && printf '%s' "$bd_out" | grep -qF 'field.risk is not mapped to a writable field'; then
    bd_pass "leg jira/create-unmapped: --size under field.size=none and --risk with no field.risk are refused (never dropped), zero POSTs"
  else bd_fail_ "leg jira/create-unmapped: rc1=$bd_rc1 rc=$bd_rc posts=$bd_p1/$(bd_posts) o1=[$bd_o1] out=[$bd_out]"; fi

  # leg (create-postread-mismatch): the tracker reads back a DIFFERENT Size -> rc 1, the created key named
  bd_conf customfield_10046 customfield_10047 cloud
  printf 'issuetype\tTask\ncustomfield_10046\tM\ncustomfield_10047\tLow\n' > "$bd_cr_gf"
  bd_cr --title "x" --size S --risk low
  if [ "$bd_rc" -eq 1 ] && [ "$(bd_posts)" = 1 ] && printf '%s' "$bd_out" | grep -q 'AB-99' && printf '%s' "$bd_out" | grep -qi 'did NOT prove'; then
    bd_pass "leg jira/create-postread-mismatch: a post-read that disagrees on Size exits 1 and names the created key AB-99"
  else bd_fail_ "leg jira/create-postread-mismatch: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  printf 'issuetype\tBug\ncustomfield_10046\tS\ncustomfield_10047\tLow\n' > "$bd_cr_gf"
  bd_cr --title "x" --size S --risk low
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -q 'AB-99'; then
    bd_pass "leg jira/create-postread-type: a post-read that disagrees on the issue type exits 1 and names the key"
  else bd_fail_ "leg jira/create-postread-type: rc=$bd_rc out=[$bd_out]"; fi

  # leg (create-type): the type is --type, else create.issuetype; a type the project lacks is refused
  # (zero POSTs); an unreadable create-meta is unverified (rc 1, zero POSTs)
  bd_conf customfield_10043 customfield_10044 cloud Story
  printf 'issuetype\tStory\ncustomfield_10043\tXS\n' > "$bd_cr_gf"
  bd_cr --title "x" --size xs
  # the type is created BY ID (create-meta resolved Story -> 10004) and the fragment goes in on stdin (`-`)
  if [ "$bd_rc" -eq 0 ] && grep -q '^create-meta .* Story$' "$bd_cr_log" && grep -q '^create .* 10004 -$' "$bd_cr_log"; then
    bd_pass "leg jira/create-type-conf: create.issuetype=Story drives the create-meta lookup; the card is created by the resolved id 10004, fragment on stdin"
  else bd_fail_ "leg jira/create-type-conf: rc=$bd_rc out=[$bd_out]"; fi
  bd_cr --title "x" --type Epic
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  bd_cm_rc_cur=2; bd_cr --title "x"; bd_cm_rc_cur=0
  bd_rc2=$bd_rc; bd_p2=$(bd_posts); bd_o2=$bd_out
  bd_cm_rc_cur=1; bd_cr --title "x"; bd_cm_rc_cur=0
  bd_rc3=$bd_rc; bd_o3=$bd_out
  bd_cm_rc_cur=4; bd_cr --title "x"; bd_cm_rc_cur=0
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && printf '%s' "$bd_o1" | grep -qF 'lacks Create permission' \
     && [ "$bd_rc2" -eq 1 ] && [ "$bd_p2" = 0 ] && printf '%s' "$bd_o2" | grep -qF 'unverified: stub create-meta failure' \
     && [ "$bd_rc3" -eq 1 ] && printf '%s' "$bd_o3" | grep -qF 'unverified' \
     && [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'ambiguous'; then
    bd_pass "leg jira/create-type-absent: adapter rc 3 -> type-absent cure (rc 2, names the Create-permission cause); rc 1/2 -> unverified with the adapter's sentence (rc 1); rc 4 -> ambiguous (rc 2); zero POSTs each"
  else bd_fail_ "leg jira/create-type-absent: rc=$bd_rc1/$bd_rc2/$bd_rc3/$bd_rc posts=$bd_p1/$bd_p2/$(bd_posts) o1=[$bd_o1] o2=[$bd_o2] o=[$bd_out]"; fi

  # leg (create-dc): Data Center has no `parent` (Epic Link) -> --parent refused with a named cure; a plain-string description
  bd_conf customfield_10200 - datacenter
  bd_cm_cur="$bd_cmdir/dc"; bd_cr --title "x" --parent AB-5
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  printf 'issuetype\tTask\ncustomfield_10200\tS\n' > "$bd_cr_gf"
  bd_cr --title "x" --size s --description "plain text"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && printf '%s' "$bd_o1" | grep -qF 'Epic Link' \
     && [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"customfield_10200":{"value":"S"},"description":"plain text"}' ]; then
    bd_pass "leg jira/create-dc: Data Center --parent is refused naming Epic Link (zero POSTs); its description is a plain string, not ADF"
  else bd_fail_ "leg jira/create-dc: rc1=$bd_rc1 p1=$bd_p1 o1=[$bd_o1] rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi

  # leg (create-offline): a bad --type, a bad --parent and an oversized --description refuse (rc 2) before
  # ANY tracker call (the stub log stays empty)
  bd_conf label:size label:risk cloud
  bd_big=$(awk 'BEGIN{for(i=0;i<32001;i++) printf "a"}')
  bd_cr --title "x" --type 'Ta"sk'; bd_rc1=$bd_rc; bd_s1=$(wc -c < "$bd_cr_log" | tr -d ' ')
  bd_cr --title "x" --parent 'not a key'; bd_rc2=$bd_rc; bd_s2=$(wc -c < "$bd_cr_log" | tr -d ' ')
  bd_cr --title "x" --description "$bd_big"; bd_rc3=$bd_rc; bd_s3=$(wc -c < "$bd_cr_log" | tr -d ' ')
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_rc2" -eq 2 ] && [ "$bd_rc3" -eq 2 ] && [ "$bd_s1" = 0 ] && [ "$bd_s2" = 0 ] && [ "$bd_s3" = 0 ]; then
    bd_pass "leg jira/create-offline: a quote in --type, a bad --parent and a 32001-byte --description each refuse rc 2 with no tracker call"
  else bd_fail_ "leg jira/create-offline: rc=$bd_rc1/$bd_rc2/$bd_rc3 stubbytes=$bd_s1/$bd_s2/$bd_s3"; fi

  # legs (create-label-flag, KIT-TREE-BOARD-MIGRATION): --label is repeatable, grammar-bound and capped at 10; a label
  # reaches .labels in the create body (beside any size:/risk: label) and is proven by the post-read; every refusal is
  # rc 2 with ZERO POSTs.
  cp "$bd_cr_gf" "$bd_base/.gf.save"
  bd_conf customfield_10046 customfield_10047 cloud
  printf 'issuetype\tTask\nlabels\tparked ab:cd_1.2\n' > "$bd_cr_gf"
  bd_cr --title "x" --label parked --label ab:cd_1.2
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"labels":["parked","ab:cd_1.2"]}' ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-label-flag: two --label values reach .labels in the create body, one POST, proven by the post-read"
  else bd_fail_ "leg jira/create-label-flag: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_conf label:size label:risk cloud
  printf 'issuetype\tTask\nlabels\tsize:S parked\n' > "$bd_cr_gf"
  bd_cr --title "x" --size S --label parked
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"labels":["size:S","parked"]}' ]; then
    bd_pass "leg jira/create-label-flag-merge: --label is appended to the labels a label:size mapping already writes"
  else bd_fail_ "leg jira/create-label-flag-merge: rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_cr --title "x" --label 'a b'
  bd_rc1=$bd_rc; bd_p1=$(bd_posts)
  bd_cr --title "x" --label l1 --label l2 --label l3 --label l4 --label l5 --label l6 --label l7 --label l8 --label l9 --label l10 --label l11
  bd_rc2=$bd_rc; bd_p2=$(bd_posts)
  bd_cr --title "x" --label 'a"b'
  bd_rc3=$bd_rc; bd_p3=$(bd_posts)
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && [ "$bd_rc2" -eq 2 ] && [ "$bd_p2" = 0 ] && [ "$bd_rc3" -eq 2 ] && [ "$bd_p3" = 0 ]; then
    bd_pass "leg jira/create-label-flag-grammar: a label with a space or a quote, and an eleventh label, each refuse rc 2 with zero POSTs"
  else bd_fail_ "leg jira/create-label-flag-grammar: rc=$bd_rc1/$bd_rc2/$bd_rc3 posts=$bd_p1/$bd_p2/$bd_p3"; fi
  printf 'Task\tcustomfield_10046\toption\tSize\tXS|S|M|L|XL\nTask\tdescription\tstring\tDescription\t\n' > "$bd_cmdir/nolabels/Task.txt"
  bd_cm_cur="$bd_cmdir/nolabels"; bd_cr --title "x" --label parked; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'no labels field'; then
    bd_pass "leg jira/create-label-flag-screen: a type whose create screen has no labels field refuses --label with zero POSTs"
  else bd_fail_ "leg jira/create-label-flag-screen: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  cp "$bd_base/.gf.save" "$bd_cr_gf"

  # legs (create-gaps): each refusal is rc 2 with ZERO POSTs unless stated
  printf 'Task\tcustomfield_10046\toption\tSize\tXS|S|M|L|XL\nTask\tdescription\tstring\tDescription\t\n' > "$bd_cmdir/nolabels/Task.txt"
  printf 'Task\tcustomfield_10046\toption\tSize\tXS|S|M|L|XL\nTask\tlabels\tarray\tLabels\t\n' > "$bd_cmdir/nodesc/Task.txt"
  printf 'Task\tcustomfield_10016\tnumber\tStory point estimate\t\nTask\tcustomfield_10046\toption\tSize\tXS|S|M|L|XL\tx\nTask\tcustomfield_10050\toption\tRisk\tLow|Medium\n' > "$bd_cmdir/num/Task.txt"
  printf 'Task\tcustomfield_10300\tstring\tSize\t\nTask\tcustomfield_10046\toption\t?\tXS|M\n' > "$bd_cmdir/str/Task.txt"
  bd_conf label:size - cloud
  bd_cm_cur="$bd_cmdir/nolabels"; bd_cr --title "x" --size S; bd_cm_cur="$bd_cmdir"
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  bd_conf - - cloud
  bd_cm_cur="$bd_cmdir/nodesc"; bd_cr --title "x" --description "d"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && printf '%s' "$bd_o1" | grep -qF 'no labels field' \
     && [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'no description field'; then
    bd_pass "leg jira/create-no-screen: label mapping with no labels on the screen, and --description with no description on it, are refused (rc 2, zero POSTs)"
  else bd_fail_ "leg jira/create-no-screen: rc=$bd_rc1/$bd_rc posts=$bd_p1/$(bd_posts) o1=[$bd_o1] out=[$bd_out]"; fi
  bd_conf customfield_10016 - cloud
  bd_cm_cur="$bd_cmdir/num"; bd_cr --title "x" --size 3; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF "schema type 'number'"; then
    bd_pass "leg jira/create-schema-number: a mapped customfield of schema type number is refused naming the type (rc 2, zero POSTs)"
  else bd_fail_ "leg jira/create-schema-number: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  bd_conf customfield_10046 - cloud
  bd_cr --title "x" --size 'S;x'
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'must match [A-Za-z0-9 _.-]{1,64}'; then
    bd_pass "leg jira/create-value-grammar: a customfield value outside [A-Za-z0-9 _.-]{1,64} is refused (rc 2, zero POSTs)"
  else bd_fail_ "leg jira/create-value-grammar: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  # the string write path SUCCEEDS: written as-is, body pinned, proven by the post-read; the select with a
  # `?`-named sibling field and a dropped option still lists only what the screen carried
  bd_conf customfield_10300 - cloud
  printf 'issuetype\tTask\ncustomfield_10300\tBig one\n' > "$bd_cr_gf"
  bd_cm_cur="$bd_cmdir/str"; bd_cr --title "x" --size "Big one"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"customfield_10300":"Big one"}' ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-string: a string customfield is written as-is ({\"customfield_10300\":\"Big one\"}), one POST, proven by the post-read; an unmapped odd-named field does not block it"
  else bd_fail_ "leg jira/create-string: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_conf customfield_10046 - cloud
  bd_cm_cur="$bd_cmdir/str"; bd_cr --title "x" --size L; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'allowed: XS, M (printable ASCII only)'; then
    bd_pass "leg jira/create-bad-value-ascii: the refusal lists the allowed ASCII values and says so (a dropped non-ASCII option is not shown)"
  else bd_fail_ "leg jira/create-bad-value-ascii: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  # a label the post-read does not show -> rc 1, the key named
  bd_conf label:size label:risk cloud
  printf 'issuetype\tTask\nlabels\tsize:S\n' > "$bd_cr_gf"
  bd_cr --title "x" --size S --risk low
  if [ "$bd_rc" -eq 1 ] && [ "$(bd_posts)" = 1 ] && printf '%s' "$bd_out" | grep -q 'AB-99' && printf '%s' "$bd_out" | grep -qF "label 'risk:low'"; then
    bd_pass "leg jira/create-postread-label: a label missing from the post-read exits 1 and names the key AB-99"
  else bd_fail_ "leg jira/create-postread-label: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  # --description of 2002 lines (2001 newlines, over the 2000 bound) is refused offline (the byte bound is 32000)
  bd_lines=$(awk 'BEGIN{for(i=0;i<2002;i++) print "l"}')
  bd_cr --title "x" --description "$bd_lines"
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cr_log" ] && printf '%s' "$bd_out" | grep -qF '2000-line'; then
    bd_pass "leg jira/create-lines: a 2001-line --description is refused offline (rc 2, no tracker call)"
  else bd_fail_ "leg jira/create-lines: rc=$bd_rc out=[$bd_out]"; fi
  # a bad-value refusal keeps its allowed-set listing (and now says printable ASCII)

  # leg (j-create-fail): the tracker create call fails -> non-zero, no post-read claimed.
  bd_conf label:size label:risk cloud
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_CREATE_FAIL=1 do_create --title "x" 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ]; then bd_pass "leg jira/create-fail: a failed tracker create yields non-zero"
  else bd_fail_ "leg jira/create-fail: wrongly returned 0"; fi

  # ── --metric legs (KIT-TREE-BOARD-SWITCH, D8): the text shaper writes it to the conf's field.metric; unmapped or
  # off-screen refuses with ZERO POSTs, naming the conf line ─────────────────────────────────────────────────────
  mkdir -p "$bd_cmdir/metric" "$bd_cmdir/metricdc"
  { bd_cm_lines Task 10046 10047; printf 'Task\tcustomfield_10077\tstring\tSuccess metric\t\n'; } > "$bd_cmdir/metric/Task.txt"
  printf 'Task\tcustomfield_10077\tstring\tSuccess metric\t\nTask\tdescription\tstring\tDescription\t\n' > "$bd_cmdir/metricdc/Task.txt"
  bd_cx='field.metric=customfield_10077'; bd_conf - - cloud
  printf 'issuetype\tTask\ncustomfield_10077\tpresent\n' > "$bd_cr_gf"
  bd_cm_cur="$bd_cmdir/metric"; bd_cr --title "x" --metric "Adoption rises
second line"; bd_cm_cur="$bd_cmdir"
  bd_want='{"customfield_10077":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"Adoption rises"}]},{"type":"paragraph","content":[{"type":"text","text":"second line"}]}]}}'
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = "$bd_want" ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-metric: --metric reaches field.metric as an ADF document on Cloud, one POST, proven present by the post-read"
  else bd_fail_ "leg jira/create-metric: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_conf - - datacenter
  printf 'issuetype\tTask\ncustomfield_10077\tplain metric\n' > "$bd_cr_gf"
  bd_cm_cur="$bd_cmdir/metricdc"; bd_cr --title "x" --metric "plain metric"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = '{"customfield_10077":"plain metric"}' ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-metric-dc: --metric on Data Center is a plain string, one POST, proven by the post-read"
  else bd_fail_ "leg jira/create-metric-dc: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_cx=""; bd_conf - - cloud
  bd_cm_cur="$bd_cmdir/metric"; bd_cr --title "x" --metric "m"; bd_cm_cur="$bd_cmdir"
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  bd_cx='field.metric=none'; bd_conf - - cloud
  bd_cm_cur="$bd_cmdir/metric"; bd_cr --title "x" --metric "m"; bd_cm_cur="$bd_cmdir"; bd_cx=""
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && printf '%s' "$bd_o1" | grep -qF 'field.metric=customfield_N' \
     && [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF "conf has 'none'"; then
    bd_pass "leg jira/create-metric-unmapped: --metric with field.metric unset, or none, is refused (rc 2) with zero POSTs, naming the conf line to add"
  else bd_fail_ "leg jira/create-metric-unmapped: rc=$bd_rc1/$bd_rc posts=$bd_p1/$(bd_posts) o1=[$bd_o1] out=[$bd_out]"; fi
  bd_cx='field.metric=customfield_10077'; bd_conf - - cloud
  bd_cr --title "x" --metric "m"; bd_cx=""
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'create screen'; then
    bd_pass "leg jira/create-metric-screen: a mapped field.metric that is not on the type's create screen is refused (rc 2, zero POSTs)"
  else bd_fail_ "leg jira/create-metric-screen: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi

  # ── scope legs (SWAS-1228, D6): a conf with scope.label=repo-a makes claim/move prove the card is in scope, create
  # always write the label, edit refuse to remove it, list/rank pass the scope. With no scope key nothing changes (D7).
  # Each leg names the hand mutant that turns it red. ─────────────────────────────────────────────────────────────────
  bd_scl="$bd_base/jira-clone-scope"; bd_sclog="$bd_base/.sclog"; bd_scsf="$bd_base/.scsf"
  cp -R "$bd_jclone" "$bd_scl"
  printf 'scope.label=repo-a\n' >> "$bd_scl/.kit/tracker.conf"
  ( cd "$bd_scl" && git add -A && git commit -q -m "fixture: scope.label" )
  bd_sc_gi() { grep -c "^get-issue --scope repo-a https://ex.atlassian.net cloud AB $1\$" "$bd_sclog" 2>/dev/null || true; }
  # claim in scope: both reads (pre and post) carry --scope. Mutant: drop --scope from either read in bd_read_issue's callers -> count 1.
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_scl" && STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-1 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_sc_gi ROW-SC-1)" = 2 ]; then bd_pass "leg scope/claim-in-scope: a scoped claim reads the card twice with --scope repo-a after the op name and succeeds"
  else bd_fail_ "leg scope/claim-in-scope: rc=$bd_rc reads=$(bd_sc_gi ROW-SC-1) out=[$bd_out]"; fi
  git --git-dir="$bd_remote" update-ref -d refs/claims/ROW-SC-1 2>/dev/null || true
  # claim pre-read refuses in-scope no: rc 1, no ref, no tracker write. Mutant: remove bd_scope_gate from the pre-read.
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_scl" && STUB_IN_SCOPE=no STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-2 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF "outside this repo's scope" && ! bd_refpresent ROW-SC-2 \
     && ! grep -q -e '^assign-self ' -e '^transition ' "$bd_sclog"; then bd_pass "leg scope/claim-refuse-out-of-scope: an in-scope=no card is refused by name (rc 1) before any ref or tracker write"
  else bd_fail_ "leg scope/claim-refuse-out-of-scope: rc=$bd_rc out=[$bd_out] log=[$(cat "$bd_sclog")]"; fi
  # claim pre-read that cannot prove the scope refuses too (fail-closed). Mutant: treat a missing in-scope line as yes.
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_scl" && STUB_IN_SCOPE=unverified STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-3 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF 'could not verify' && ! bd_refpresent ROW-SC-3; then bd_pass "leg scope/claim-refuse-unverified: a card whose scope cannot be read is refused (rc 1), no ref"
  else bd_fail_ "leg scope/claim-refuse-unverified: rc=$bd_rc out=[$bd_out]"; fi
  # claim post-read refuses in-scope no (pre-read said yes). Mutant: remove bd_scope_gate from the post-read.
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_scl" && STUB_IN_SCOPE=yes STUB_IN_SCOPE_POST=no STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-5 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF "outside this repo's scope" && printf '%s' "$bd_out" | grep -qF 'release does not unassign'; then bd_pass "leg scope/claim-refuse-postread: a post-read that shows the card out of scope is refused (rc 1) and the sentence says how to undo it"
  else bd_fail_ "leg scope/claim-refuse-postread: rc=$bd_rc out=[$bd_out]"; fi
  git --git-dir="$bd_remote" update-ref -d refs/claims/ROW-SC-5 2>/dev/null || true
  # two in-scope lines (one forged) refuse as unverified. Mutant: bd_scope_gate back to the first match (bd_field only).
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_scl" && STUB_IN_SCOPE=dup STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-8 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF 'could not verify' && ! bd_refpresent ROW-SC-8; then bd_pass "leg scope/gate-duplicate-line: two in-scope lines in one read refuse as unverified (rc 1), no ref"
  else bd_fail_ "leg scope/gate-duplicate-line: rc=$bd_rc out=[$bd_out]"; fi
  # release --stale with no claim ref moves on the caller's word: under a scope an out-of-scope card is refused first.
  # Mutant: drop the gate in bd_release_jira_stale.
  : > "$bd_sclog"
  bd_out=$(cd "$bd_scl" && PATH="$bd_gh:$PATH" STUB_IN_SCOPE=no STUB_STATE='In Progress' STUB_LOG="$bd_sclog" do_release ROW-SC-9 --stale 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF "outside this repo's scope" && ! grep -q '^transition ' "$bd_sclog"; then bd_pass "leg scope/release-refuse-out-of-scope: a no-ref release --stale of an out-of-scope card is refused (rc 1), no transition"
  else bd_fail_ "leg scope/release-refuse-out-of-scope: rc=$bd_rc out=[$bd_out] log=[$(cat "$bd_sclog")]"; fi
  # move in scope and out of scope. Mutant: remove the pre-read gate in do_move -> the out-of-scope move reaches `transition`.
  : > "$bd_sclog"
  bd_out=$(cd "$bd_scl" && STUB_STATE=Done STUB_LOG="$bd_sclog" do_move ROW-SC-6 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_sc_gi ROW-SC-6)" -ge 1 ]; then bd_pass "leg scope/move-in-scope: a scoped move reads the card with --scope first and succeeds"
  else bd_fail_ "leg scope/move-in-scope: rc=$bd_rc out=[$bd_out]"; fi
  : > "$bd_sclog"
  bd_out=$(cd "$bd_scl" && STUB_IN_SCOPE=no STUB_STATE=Done STUB_LOG="$bd_sclog" do_move ROW-SC-7 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF "outside this repo's scope" && ! grep -q '^transition ' "$bd_sclog"; then bd_pass "leg scope/move-refuse-out-of-scope: an in-scope=no card is refused (rc 1) and no transition is sent"
  else bd_fail_ "leg scope/move-refuse-out-of-scope: rc=$bd_rc out=[$bd_out] log=[$(cat "$bd_sclog")]"; fi
  # unset: a claim in the unscoped clone sends no --scope and adds no read. Mutant: always pass --scope.
  : > "$bd_sclog"; printf 'Selected for Development' > "$bd_scsf"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_sclog" STUB_STATE_FILE="$bd_scsf" do_claim ROW-SC-0 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ "$(grep -c '^get-issue https://ex.atlassian.net cloud AB ROW-SC-0$' "$bd_sclog" || true)" = 2 ] && ! grep -q -e '--scope' "$bd_sclog"; then bd_pass "leg scope/unset-claim-argv: with no scope.label the claim's reads are byte-for-byte unscoped"
  else bd_fail_ "leg scope/unset-claim-argv: rc=$bd_rc log=[$(cat "$bd_sclog")] out=[$bd_out]"; fi
  git --git-dir="$bd_remote" update-ref -d refs/claims/ROW-SC-0 2>/dev/null || true
  # create: the scope label is always written (first), a repeated --label of it is not doubled, the cap is 9, and a
  # screen with no labels field is refused by name. Mutants: skip the scope label; leave the cap at 10; allow a no-labels type.
  bd_cx='scope.label=repo-a'; bd_conf label:size label:risk cloud
  printf 'issuetype\tTask\nlabels\trepo-a\n' > "$bd_cr_gf"
  bd_cr --title "x"
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"labels":["repo-a"]}' ] && [ "$(bd_posts)" = 1 ]; then bd_pass "leg scope/create-adds-label: with no --label the create body still carries the scope label, proven by the post-read"
  else bd_fail_ "leg scope/create-adds-label: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  printf 'issuetype\tTask\nlabels\trepo-a parked\n' > "$bd_cr_gf"
  bd_cr --title "x" --label parked --label repo-a
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"labels":["repo-a","parked"]}' ]; then bd_pass "leg scope/create-label-merge: the scope label comes first, --label values follow, a repeated scope label is not doubled"
  else bd_fail_ "leg scope/create-label-merge: rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  printf 'issuetype\tTask\nlabels\trepo-a l1 l2 l3 l4 l5 l6 l7 l8 l9\n' > "$bd_cr_gf"
  bd_cr --title "x" --label l1 --label l2 --label l3 --label l4 --label l5 --label l6 --label l7 --label l8 --label l9
  bd_rc1=$bd_rc; bd_p1=$(bd_posts)
  bd_cr --title "x" --label l1 --label l2 --label l3 --label l4 --label l5 --label l6 --label l7 --label l8 --label l9 --label l10
  if [ "$bd_rc1" -eq 0 ] && [ "$bd_p1" = 1 ] && [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'at most 9'; then bd_pass "leg scope/create-label-cap: nine --label values plus the scope label are accepted, a tenth is refused with zero POSTs"
  else bd_fail_ "leg scope/create-label-cap: rc=$bd_rc1/$bd_rc posts=$bd_p1/$(bd_posts) out=[$bd_out]"; fi
  bd_cm_cur="$bd_cmdir/nolabels"; bd_cr --title "x"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF "scope label 'repo-a'"; then bd_pass "leg scope/create-no-labels-field: a type whose create screen has no labels field is refused by name under a scope, zero POSTs"
  else bd_fail_ "leg scope/create-no-labels-field: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  # edit: --label-remove of the scope is refused before any request; another label is not. Mutant: drop the refusal.
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" do_edit AB-5 --label-remove repo-a --dry-run 2>&1); bd_rc=$?
  bd_o1=$bd_out; bd_rc1=$bd_rc; bd_s1=$(wc -c < "$bd_cr_log" | tr -d ' ')
  bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" do_edit AB-5 --label-remove other --dry-run 2>&1); bd_rc=$?
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_s1" = 0 ] && printf '%s' "$bd_o1" | grep -qF "scope label" && [ "$bd_rc" -eq 0 ] && printf '%s' "$bd_out" | grep -qF 'DRY RUN'; then bd_pass "leg scope/edit-refuse-scope-remove: --label-remove of the scope label is refused (rc 2, no request); another label still plans"
  else bd_fail_ "leg scope/edit-refuse-scope-remove: rc=$bd_rc1/$bd_rc stub=$bd_s1 o1=[$bd_o1] out=[$bd_out]"; fi
  # list and rank pass the scope after the op name; the list header says it is narrowed. Mutant: drop the pair.
  printf 'AB-2\tReady\nAB-1\tReady\n' > "$bd_base/.scranked"
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_RANKED_PRE="$bd_base/.scranked" do_list 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'list-ranked --scope repo-a https://ex.atlassian.net cloud AB 5000 -' "$bd_cr_log" && printf '%s' "$bd_out" | grep -qF '(scope repo-a)'; then bd_pass "leg scope/list-passes-scope: list sends --scope repo-a after the op name and says the list is narrowed"
  else bd_fail_ "leg scope/list-passes-scope: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_RANKED_PRE="$bd_base/.scranked" do_rank AB-1 --top --dry-run 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'list-ranked --scope repo-a https://ex.atlassian.net cloud AB 5000' "$bd_cr_log"; then bd_pass "leg scope/rank-passes-scope: rank reads the order with --scope repo-a"
  else bd_fail_ "leg scope/rank-passes-scope: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  # unset: the same list and rank with no scope.label send no pair and the header is unchanged.
  bd_cx=""; bd_conf label:size label:risk cloud
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_RANKED_PRE="$bd_base/.scranked" do_list 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'list-ranked https://ex.atlassian.net cloud AB 5000 -' "$bd_cr_log" && printf '%s\n' "$bd_out" | grep -qxF 'open cards on AB, in rank order:'; then bd_pass "leg scope/unset-list-argv: with no scope.label list sends no pair and prints the same header"
  else bd_fail_ "leg scope/unset-list-argv: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi

  # ── comment legs (KIT-TREE-BOARD-SWITCH §6.5 legs 10-13, B1 --from-record): the adapter is the stub; the record carries
  # TOPSECRET so an argv/log/echo leak is visible, and its SECOND line must never reach the stub at all ───────────────
  bd_cb="$bd_base/.cwant"; bd_cl="$bd_base/.cmtlog"; bd_cbo="$bd_base/.cmtcaptured"
  bd_cclone="$bd_base/cmt-clone"; bd_sclone="$bd_base/cmt-symclone"
  cp -R "$bd_jclone" "$bd_cclone"; cp -R "$bd_jclone" "$bd_sclone"
  (
    cd "$bd_cclone"
    mkdir -p docs/reviews
    printf 'TOPSECRET first line\nTOPSECRETBODY2 second line\n' > docs/reviews/x.md
    printf 'TOPSECRET notes\n' > docs/reviews/n.txt
    printf 'TOPSECRET\033x\n' > docs/reviews/c.md
    printf 'TOPSECRET\tx\n' > docs/reviews/t.md
    printf '   \nTOPSECRET second line\n' > docs/reviews/b.md
    : > docs/reviews/e.md
    awk 'BEGIN{printf "TOPSECRET"; for(i=0;i<300;i++) printf "T"; print ""}' > docs/reviews/big.md
    ln -s x.md docs/reviews/l.md
    git add docs/reviews/x.md docs/reviews/n.txt docs/reviews/c.md docs/reviews/t.md docs/reviews/b.md docs/reviews/e.md docs/reviews/big.md docs/reviews/l.md
    printf 'TOPSECRET untracked\n' > docs/reviews/u.md
  )
  (
    cd "$bd_sclone"
    mkdir -p real docs
    printf 'TOPSECRET first line\n' > real/x.md
    ln -s ../real docs/reviews
  )
  printf 'TOPSECRET first line\nRecord: docs/reviews/x.md\n' > "$bd_cb"
  bd_cmt() { # <dir> <args…>: one comment, in-process; the stub log is reset and its captured stdin lands in $bd_cbo
    _cd_dir=$1; shift
    : > "$bd_cl"; rm -f "$bd_cbo"
    bd_out=$(cd "$_cd_dir" && STUB_LOG="$bd_cl" STUB_BODY_FILE="$bd_cbo" do_comment "$@" 2>&1); bd_rc=$?
  }
  # leg 10: --dry-run makes no adapter call and needs no credentials
  bd_nbytes=$(wc -c < "$bd_cb" | tr -d ' ')
  bd_out=$( (unset KIT_TRACKER_USER KIT_TRACKER_TOKEN KIT_TRACKER_AUTH JIRA_EMAIL JIRA_TOKEN; : > "$bd_cl"; cd "$bd_cclone" && STUB_LOG="$bd_cl" do_comment AB-7 --from-record docs/reviews/x.md --dry-run 2>&1) ); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ ! -s "$bd_cl" ] \
     && [ "$bd_out" = "board comment: would POST a $bd_nbytes-byte, 2-line comment to AB-7 (dry run; no tracker call)" ]; then
    bd_pass "leg comment/dry-run: --dry-run with no credentials prints the byte and line count and makes no adapter call"
  else bd_fail_ "leg comment/dry-run: rc=$bd_rc adapter-calls=$([ -s "$bd_cl" ] && echo yes || echo no) out=[$bd_out]"; fi
  # leg 11: on md the verb refuses rc 2 BEFORE it reads the record (the record path does not even exist)
  bd_cmt "$bd_base/md-clone" AB-7 --from-record docs/reviews/no-such.md
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cl" ] && printf '%s' "$bd_out" | grep -qF 'on md the retro rides the PR' \
     && ! printf '%s' "$bd_out" | grep -qF 'regular file'; then
    bd_pass "leg comment/md: on an md backend comment refuses rc 2 (the retro rides the PR) before it reads the body"
  else bd_fail_ "leg comment/md: rc=$bd_rc out=[$bd_out]"; fi
  # leg 12: every record-path and first-line refusal is rc 2 with ZERO adapter calls, no record byte echoed, and the
  # sentence that names the check that fired (so a deleted check turns its own row red, not a neighbour's)
  bd_bad=0
  bd_cmt_refuse() { # <dir> <sentence fragment> <args…>
    _cr_dir=$1; _cr_frag=$2; shift 2
    bd_cmt "$_cr_dir" AB-7 "$@"
    [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cl" ] || bd_bad=1
    ! printf '%s' "$bd_out" | grep -qF 'TOPSECRET' || bd_bad=1
    printf '%s' "$bd_out" | grep -qF "$_cr_frag" || bd_bad=1
  }
  bd_cmt_refuse "$bd_cclone" 'must be docs/reviews/<name>.md' --from-record .env
  bd_cmt_refuse "$bd_cclone" 'must be docs/reviews/<name>.md' --from-record 'docs/reviews/../../x.md'
  bd_cmt_refuse "$bd_cclone" 'must be docs/reviews/<name>.md' --from-record "$bd_cclone/docs/reviews/x.md"
  bd_cmt_refuse "$bd_cclone" 'must be docs/reviews/<name>.md' --from-record docs/reviews/n.txt
  bd_cmt_refuse "$bd_cclone" 'must be docs/reviews/<name>.md' --from-record 'docs/reviews/a b.md'
  bd_cmt_refuse "$bd_cclone" 'symlink' --from-record docs/reviews/l.md
  bd_cmt_refuse "$bd_sclone" 'symlink' --from-record docs/reviews/x.md
  bd_cmt_refuse "$bd_cclone" 'readable regular file' --from-record docs/reviews/none.md
  bd_cmt_refuse "$bd_cclone" 'tracked in git' --from-record docs/reviews/u.md
  bd_cmt_refuse "$bd_cclone" 'first line must be' --from-record docs/reviews/c.md
  bd_cmt_refuse "$bd_cclone" 'first line must be' --from-record docs/reviews/t.md
  bd_cmt_refuse "$bd_cclone" 'first line must be' --from-record docs/reviews/b.md
  bd_cmt_refuse "$bd_cclone" 'first line must be' --from-record docs/reviews/e.md
  bd_cmt_refuse "$bd_cclone" 'first line must be' --from-record docs/reviews/big.md
  for bd_k in XY-1 AB-07 'AB-1;x' 10001; do
    bd_cmt "$bd_cclone" "$bd_k" --from-record docs/reviews/x.md
    [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cl" ] || bd_bad=1
  done
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg comment/refusals: a dotenv-named path, '..', an absolute path, a non-.md file, a symlinked leaf, a symlinked docs/reviews, a missing record, an untracked record, a control-byte / TAB / blank / empty / over-300-byte first line, another project's key and a leading-zero key each refuse rc 2 with zero adapter calls and no record byte echoed"
  else bd_fail_ "leg comment/refusals: bad=$bd_bad (last rc=$bd_rc out=[$bd_out])"; fi
  # leg 13: the composed body (first line + the Record line, NOT the second line) reaches the stub on stdin byte-for-byte
  # and is absent from the stub's argv log
  bd_cmt "$bd_cclone" AB-7 --from-record docs/reviews/x.md
  if [ "$bd_rc" -eq 0 ] && cmp -s "$bd_cb" "$bd_cbo" && ! grep -qF 'TOPSECRET' "$bd_cl" \
     && ! grep -qF 'TOPSECRETBODY2' "$bd_cbo" \
     && grep -qxF 'comment https://ex.atlassian.net cloud AB AB-7 -' "$bd_cl" \
     && [ "$bd_out" = 'board comment: AB-7 comment 10042 posted and read back' ]; then
    bd_pass "leg comment/stdin: the composed body reaches the adapter on stdin byte-for-byte, carries only the record's first line, is absent from its argv, and success names the comment id"
  else bd_fail_ "leg comment/stdin: rc=$bd_rc log=[$(cat "$bd_cl")] out=[$bd_out]"; fi
  # the adapter's failure is rc 1 (the write or its proof); its own refusal (rc 1) reaches the caller as rc 2; no id is not a success
  bd_cmt_rc() { # <stub rc>
    : > "$bd_cl"
    bd_out=$(cd "$bd_cclone" && STUB_LOG="$bd_cl" STUB_COMMENT_RC="$1" do_comment AB-7 --from-record docs/reviews/x.md 2>&1); bd_rc=$?
  }
  bd_cmt_rc 2; bd_rc1=$bd_rc; bd_o1=$bd_out
  bd_cmt_rc 1; bd_rc2=$bd_rc
  bd_out=$(cd "$bd_cclone" && STUB_COMMENT_ID=x1 do_comment AB-7 --from-record docs/reviews/x.md 2>&1); bd_rc3=$?
  if [ "$bd_rc1" -eq 1 ] && printf '%s' "$bd_o1" | grep -qF 'was not posted and proved' && ! printf '%s' "$bd_o1" | grep -qF 'TOPSECRET' \
     && [ "$bd_rc2" -eq 2 ] && [ "$bd_rc3" -eq 1 ]; then
    bd_pass "leg comment/rc: an adapter failure is rc 1, an adapter refusal is rc 2, and a non-numeric id is rc 1 (never a success)"
  else bd_fail_ "leg comment/rc: rc=$bd_rc1/$bd_rc2/$bd_rc3 o1=[$bd_o1]"; fi

  # ── show / edit legs (BOARD-EDIT-SHOW-VERB, design 2026-10-09 §4): the stub adapter records every call; each edit form alone
  # asserts the exact fragment, ONE PUT, and the post-read; every refusal asserts ZERO PUTs (and, before any request, an EMPTY log). ──
  bd_em="$bd_base/.em"; bd_em_cur="$bd_em"; bd_em_rc_cur=0; bd_ed_rc_cur=0; bd_show="$bd_base/.show"; bd_show_rc=0
  printf 'edit\tsummary\tstring\tSummary\t\nedit\tdescription\tstring\tDescription\t\nedit\tlabels\tarray\tLabels\t\nedit\tparent\tissuelink\tParent\t\nedit\tcustomfield_10046\toption\tSize\tXS|S|M|L|XL\nedit\tcustomfield_10047\toption\tRisk\tLow|Medium|High\n' > "$bd_em"
  printf 'edit\tsummary\tstring\tSummary\t\nedit\tdescription\tstring\tDescription\t\nedit\tlabels\tarray\tLabels\t\nedit\tparent\tissuelink\tParent\t\n' > "$bd_em.nosize"
  bd_conf customfield_10046 customfield_10047 cloud
  bd_x_run() { # <args…>: one edit, in-process, stderr folded in; the stub log and fragment capture are reset first
    : > "$bd_cr_log"; rm -f "$bd_cr_body"
    bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_BODY_FILE="$bd_cr_body" STUB_EM="$bd_em_cur" STUB_EM_RC="$bd_em_rc_cur" STUB_EDIT_RC="$bd_ed_rc_cur" STUB_GF="$bd_cr_gf" do_edit "$@" 2>&1); bd_rc=$?
  }
  bd_x_n() { grep -c "^$1 " "$bd_cr_log" 2>/dev/null || true; }
  bd_x_one() { # <label> <want-fragment> <gf> <expected size/risk ids> <args…>: succeeds with exactly the fragment, ONE PUT, the post-read
    _x_label=$1; _x_want=$2; _x_gf=$3; _x_ids=$4; shift 4
    printf '%b' "$_x_gf" > "$bd_cr_gf"
    bd_x_run "$@"
    if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = "$_x_want" ] && [ "$(bd_x_n edit)" = 1 ] && [ "$(bd_x_n edit-meta)" = 1 ] && [ "$(bd_x_n get-fields)" = 1 ] \
       && grep -qxF "edit https://ex.atlassian.net cloud AB AB-7 $_x_ids -" "$bd_cr_log" && printf '%s' "$bd_out" | grep -qF 'proven by post-read'; then
      bd_pass "leg jira/edit-$_x_label: the exact fragment, one PUT, proven by the post-read"
    else bd_fail_ "leg jira/edit-$_x_label: rc=$bd_rc puts=$(bd_x_n edit) body=[$(cat "$bd_cr_body" 2>/dev/null)] want=[$_x_want] out=[$bd_out]"; fi
  }
  bd_x_mis() { # <label> <gf> <needle> <args…>: the PUT happened, the post-read disagrees -> rc 1 naming the field, never ok
    _x_label=$1; _x_gf=$2; _x_needle=$3; shift 3
    printf '%b' "$_x_gf" > "$bd_cr_gf"
    bd_x_run "$@"
    if [ "$bd_rc" -eq 1 ] && [ "$(bd_x_n edit)" = 1 ] && printf '%s' "$bd_out" | grep -qF 'did NOT prove' && printf '%s' "$bd_out" | grep -qF -e "$_x_needle" && ! printf '%s' "$bd_out" | grep -qF 'OK'; then
      bd_pass "leg jira/edit-mismatch-$_x_label: a post-read that disagrees is rc 1 naming the field"
    else bd_fail_ "leg jira/edit-mismatch-$_x_label: rc=$bd_rc out=[$bd_out]"; fi
  }
  bd_x_off() { # <label> <rc> <needle> <args…>: refused BEFORE any request - the stub log is EMPTY, no content echoed
    _x_label=$1; _x_rc=$2; _x_needle=$3; shift 3
    bd_x_run "$@"
    if [ "$bd_rc" -eq "$_x_rc" ] && [ ! -s "$bd_cr_log" ] && printf '%s' "$bd_out" | grep -qF -e "$_x_needle" && ! printf '%s' "$bd_out" | grep -qF TOPSECRET; then
      bd_pass "leg jira/edit-refuse-$_x_label: refused rc $_x_rc with zero requests and no content echoed"
    else bd_fail_ "leg jira/edit-refuse-$_x_label: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  }
  bd_l1='a < b | c; d $HOME '"'"'q'"'"' scripts/board.sh'
  bd_df="$bd_base/d.txt"; printf '%s\nsecond\n' "$bd_l1" > "$bd_df"
  bd_adf='{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"'"$bd_l1"'"}]},{"type":"paragraph","content":[{"type":"text","text":"second"}]}]}'
  bd_dn=$(printf '%s\nsecond' "$bd_l1" | wc -c | tr -d ' ')

  # each form alone
  bd_x_one title '{"fields":{"summary":"New title"}}' 'summary\tNew title\n' '- - -' AB-7 --title "New title"
  bd_x_one description "{\"fields\":{\"description\":$bd_adf}}" "description\\tpresent $bd_dn\\n" '- - -' AB-7 --description-file "$bd_df"
  bd_x_one size '{"fields":{"customfield_10046":{"value":"S"}}}' 'customfield_10046\tS\n' 'customfield_10046 - -' AB-7 --size s
  bd_x_one risk '{"fields":{"customfield_10047":{"value":"Medium"}}}' 'customfield_10047\tMedium\n' '- customfield_10047 -' AB-7 --risk medium
  bd_x_one label-add '{"update":{"labels":[{"add":"parked"}]}}' 'labels\tkeep parked\n' '- - -' AB-7 --label-add parked
  bd_x_one label-remove '{"update":{"labels":[{"remove":"old"}]}}' 'labels\tkeep\n' '- - -' AB-7 --label-remove old
  bd_x_one parent '{"fields":{"parent":{"key":"AB-5"}}}' 'parent\tAB-5\n' '- - -' AB-7 --parent AB-5
  bd_x_one combined '{"fields":{"summary":"T","customfield_10046":{"value":"L"}},"update":{"labels":[{"add":"a"},{"remove":"b"}]}}' 'summary\tT\ncustomfield_10046\tL\nlabels\ta keep\n' 'customfield_10046 - -' AB-7 --title T --size l --label-add a --label-remove b

  # a mismatch leg per proof kind
  bd_x_mis summary 'summary\tOther\n' 'summary' AB-7 --title X
  bd_x_mis select 'customfield_10046\tM\n' 'customfield_10046' AB-7 --size S
  bd_x_mis parent 'parent\tAB-6\n' 'parent' AB-7 --parent AB-5
  bd_x_mis label-added 'labels\tkeep\n' "the label 'parked' was added" AB-7 --label-add parked
  bd_x_mis label-removed 'labels\told\n' "the label 'old' was removed" AB-7 --label-remove old
  bd_x_mis description 'description\tpresent 3\n' 'description' AB-7 --description-file "$bd_df"

  # refused before any request
  bd_x_off key-other-project 1 'not a card key' XY-7 --title x
  bd_x_off key-leading-zero 1 'not a card key' AB-07 --title x
  bd_x_off key-digit-only 1 'not a card key' 10001 --title x
  bd_x_off key-bad-grammar 2 'invalid row id' 'AB-7;x' --title x
  bd_x_off label-both 2 "in both --label-add and --label-remove" AB-7 --label-add a --label-remove a
  bd_x_off parent-other-project 1 'never re-parented under another project' AB-7 --parent XY-5
  bd_x_off nothing 2 'nothing to change' AB-7
  bd_x_off label-grammar 2 'must match' AB-7 --label-add 'a b'
  bd_x_off size-grammar 2 'must match' AB-7 --size 'S;x'
  bd_x_off title-grammar 2 'printable ASCII' AB-7 --title 'caf'"$(printf '\303\251')"
  bd_x_off title-space 2 'start or end with a space' AB-7 --title ' x'
  bd_x_off no-inline-description 2 'unknown option' AB-7 --description x
  # a select value outside the card's allowed set: refused after the editmeta read, before the PUT
  printf 'issuetype\tTask\n' > "$bd_cr_gf"
  bd_x_run AB-7 --size XXL
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_x_n edit)" = 0 ] && [ "$(bd_x_n edit-meta)" = 1 ] && printf '%s' "$bd_out" | grep -qF 'XS, S, M, L, XL'; then
    bd_pass "leg jira/edit-refuse-bad-value: a Size outside the editmeta's allowed set is refused with the set listed and zero PUTs"
  else bd_fail_ "leg jira/edit-refuse-bad-value: rc=$bd_rc out=[$bd_out]"; fi
  # editmeta lacking the field -> refused before the PUT, the field named; an unreadable editmeta -> unverified (rc 1), zero PUTs
  bd_em_cur="$bd_em.nosize"; bd_x_run AB-7 --size S; bd_em_cur="$bd_em"
  bd_rc1=$bd_rc; bd_e1=$(bd_x_n edit); bd_o1=$bd_out
  bd_em_rc_cur=2; bd_x_run AB-7 --title x; bd_em_rc_cur=0
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_e1" = 0 ] && printf '%s' "$bd_o1" | grep -qF 'customfield_10046' && printf '%s' "$bd_o1" | grep -qF 'is not editable' \
     && [ "$bd_rc" -eq 1 ] && [ "$(bd_x_n edit)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'unverified: stub editmeta failure'; then
    bd_pass "leg jira/edit-refuse-editmeta: a field absent from the card's editmeta is refused naming it, and an unreadable editmeta is unverified - zero PUTs each"
  else bd_fail_ "leg jira/edit-refuse-editmeta: rc=$bd_rc1/$bd_rc o1=[$bd_o1] out=[$bd_out]"; fi
  # the PUT fails with anything but a refusal (adapter rc 2: a timeout, a 5xx) -> rc 3 "may have applied", never a post-read, never ok
  bd_ed_rc_cur=2; bd_x_run AB-7 --title x; bd_ed_rc_cur=0
  if [ "$bd_rc" -eq 3 ] && [ "$(bd_x_n get-fields)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'unverified - the edit may have applied; check with board show AB-7' && ! printf '%s' "$bd_out" | grep -qF 'OK'; then
    bd_pass "leg jira/edit-unverified-put: an adapter failure other than a refusal is rc 3 saying the edit may have applied"
  else bd_fail_ "leg jira/edit-unverified-put: rc=$bd_rc out=[$bd_out]"; fi
  # the tracker refuses the PUT -> rc 1, no OK, no post-read
  bd_ed_rc_cur=1; bd_x_run AB-7 --title x; bd_ed_rc_cur=0
  if [ "$bd_rc" -eq 1 ] && [ "$(bd_x_n get-fields)" = 0 ] && ! printf '%s' "$bd_out" | grep -qF 'OK'; then
    bd_pass "leg jira/edit-refuse-put: a PUT the adapter refuses is rc 1 and is never read back as ok"
  else bd_fail_ "leg jira/edit-refuse-put: rc=$bd_rc out=[$bd_out]"; fi
  # md backend: rc 2 before any request
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_base/md-clone" && STUB_LOG="$bd_cr_log" do_edit AB-7 --title x 2>&1); bd_rc=$?
  bd_out2=$(cd "$bd_base/md-clone" && STUB_LOG="$bd_cr_log" do_show AB-7 2>&1); bd_rc2=$?
  if [ "$bd_rc" -eq 2 ] && [ "$bd_rc2" -eq 2 ] && [ ! -s "$bd_cr_log" ] && printf '%s' "$bd_out" | grep -qF 'needs a tracker backend'; then
    bd_pass "leg jira/edit-md: on an md backend edit and show refuse rc 2 with zero requests"
  else bd_fail_ "leg jira/edit-md: rc=$bd_rc/$bd_rc2 out=[$bd_out] out2=[$bd_out2]"; fi
  # SWAS-905 (905-G): CLAUDE.md declares jira but the clone has NO .kit/tracker.conf (the shape conf-pin's equal-absence now admits at the guard):
  # show and edit refuse (rc non-zero) with zero requests, because the tracker context has no base_url or project to call.
  bd_nc="$bd_base/jira-noconf"
  cp -R "$bd_jclone" "$bd_nc"
  rm -f "$bd_nc/.kit/tracker.conf"
  printf 'Backlog backend: jira\n' > "$bd_nc/CLAUDE.md"
  : > "$bd_cr_log"
  bd_out=$(cd "$bd_nc" && STUB_LOG="$bd_cr_log" do_show AB-7 2>&1); bd_rc=$?
  bd_out2=$(cd "$bd_nc" && STUB_LOG="$bd_cr_log" do_edit AB-7 --title x 2>&1); bd_rc2=$?
  if [ -d "$bd_nc" ] && [ ! -e "$bd_nc/.kit/tracker.conf" ] && [ "$bd_rc" -ne 0 ] && [ "$bd_rc2" -ne 0 ] && [ ! -s "$bd_cr_log" ] \
     && printf '%s' "$bd_out" | grep -qF 'missing base_url and/or project' && printf '%s' "$bd_out2" | grep -qF 'missing base_url and/or project'; then
    bd_pass "leg jira/noconf: a jira-declared clone with no tracker.conf refuses show and edit (rc non-zero) naming the missing base_url/project, with zero requests"
  else bd_fail_ "leg jira/noconf: rc=$bd_rc/$bd_rc2 log=[$(cat "$bd_cr_log")] out=[$bd_out] out2=[$bd_out2]"; fi

  # dry run: every flag validated, the plan printed, ZERO requests, and no credential needed
  bd_out=$( (unset KIT_TRACKER_USER KIT_TRACKER_TOKEN KIT_TRACKER_AUTH JIRA_EMAIL JIRA_TOKEN; : > "$bd_cr_log"; cd "$bd_cc" && STUB_LOG="$bd_cr_log" do_edit AB-7 --title T --size S --description-file "$bd_df" --label-add x --label-remove y --parent AB-5 --dry-run 2>&1) ); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ ! -s "$bd_cr_log" ] && printf '%s' "$bd_out" | grep -qF 'DRY RUN' && printf '%s' "$bd_out" | grep -qF "summary: \"T\"" \
     && printf '%s' "$bd_out" | grep -qF "$bd_dn bytes, 2 lines" && printf '%s' "$bd_out" | grep -qF 'labels added: x' && printf '%s' "$bd_out" | grep -qF 'labels removed: y'; then
    bd_pass "leg jira/edit-dry-run: --dry-run with no credentials prints the change set (text as bytes and lines) and makes no request"
  else bd_fail_ "leg jira/edit-dry-run: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  bd_out=$( (unset KIT_TRACKER_USER KIT_TRACKER_TOKEN; : > "$bd_cr_log"; cd "$bd_cc" && STUB_LOG="$bd_cr_log" do_edit AB-7 --title T --label-add x --label-remove x --dry-run 2>&1) ); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cr_log" ]; then bd_pass "leg jira/edit-dry-run-validates: a dry run still refuses an invalid flag set (rc 2, zero requests)"
  else bd_fail_ "leg jira/edit-dry-run-validates: rc=$bd_rc out=[$bd_out]"; fi

  # --description-file refusals: each rc 2, ZERO requests, and no byte of the file echoed (every file carries TOPSECRET)
  mkdir -p "$bd_cc/.hid" "$bd_base/nul"
  printf 'TOPSECRET\n' > "$bd_cc/.hid/d.txt"
  ln -s "$bd_df" "$bd_base/lnk.txt"
  printf 'TOPSECRET\000x\n' > "$bd_base/nul.txt"
  { printf 'TOPSECRET'; awk 'BEGIN { for (i = 0; i < 31992; i++) printf "a" }'; } > "$bd_base/big32001.txt"
  { printf 'TOPSECRET\n-----BEGIN RSA PRIVATE'; printf ' KEY-----\n'; } > "$bd_base/pem.txt"
  { printf 'TOPSECRET gh'; printf 'p_'; awk 'BEGIN { for (i = 0; i < 36; i++) printf "a" }'; printf '\n'; } > "$bd_base/tok.txt"
  printf 'TOPSECRET \377\376\n' > "$bd_base/utf8.txt"
  printf '\n\n' > "$bd_base/blank.txt"
  bd_x_off file-symlink 2 'symlink' AB-7 --description-file "$bd_base/lnk.txt"
  bd_x_off file-dot-path 2 'must sit under' AB-7 --description-file "$bd_cc/.hid/d.txt"
  bd_x_off file-outside 2 'must sit under' AB-7 --description-file /etc/hosts
  bd_x_off file-nul 2 'NUL' AB-7 --description-file "$bd_base/nul.txt"
  bd_x_off file-over-32000 2 '1..32000 bytes' AB-7 --description-file "$bd_base/big32001.txt"
  bd_x_off file-private-key 2 'private-key header' AB-7 --description-file "$bd_base/pem.txt"
  bd_x_off file-token 2 'token shape' AB-7 --description-file "$bd_base/tok.txt"
  bd_x_off file-utf8 2 'valid UTF-8' AB-7 --description-file "$bd_base/utf8.txt"
  bd_x_off file-blank 2 'no content' AB-7 --description-file "$bd_base/blank.txt"
  bd_x_off file-missing 2 'regular file' AB-7 --description-file "$bd_base/none.txt"
  # a file named `foo<LF>` beside a symlink `foo`: the newline path is refused as a path, the symlink as a symlink - zero requests each
  mkdir -p "$bd_base/nl"
  bd_nlname=$(printf 'foo\nX'); bd_nlname=${bd_nlname%X}
  printf 'TOPSECRET real\n' > "$bd_base/nl/$bd_nlname"
  ln -s "$bd_df" "$bd_base/nl/foo"
  bd_x_off file-newline-path 2 'printable ASCII' AB-7 --description-file "$bd_base/nl/$bd_nlname"
  bd_x_off file-newline-beside-symlink 2 'symlink' AB-7 --description-file "$bd_base/nl/foo"

  # create --description-file: the same file round-trips byte-exact (< | ; $ ' and a control-plane name) into the create fragment;
  # --description with --description-file is refused; a refused file means zero POSTs
  bd_conf - - cloud
  printf 'issuetype\tTask\n' > "$bd_cr_gf"
  bd_cr --title x --description-file "$bd_df"
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = "{\"description\":$bd_adf}" ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/create-description-file: a file holding < | ; \$ ' and a control-plane file name reaches the create fragment byte-exact, one POST"
  else bd_fail_ "leg jira/create-description-file: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  bd_cr --title x --description inline --description-file "$bd_df"
  bd_rc1=$bd_rc; bd_p1=$(bd_posts)
  bd_cr --title x --description-file "$bd_base/pem.txt"
  bd_rc2=$bd_rc; bd_p2=$(bd_posts)
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && [ "$bd_rc2" -eq 2 ] && [ "$bd_p2" = 0 ] && ! printf '%s' "$bd_out" | grep -qF TOPSECRET; then
    bd_pass "leg jira/create-description-file-refuse: --description with --description-file, and a file holding a private-key header, each refuse rc 2 with zero POSTs"
  else bd_fail_ "leg jira/create-description-file-refuse: rc=$bd_rc1/$bd_rc2 posts=$bd_p1/$bd_p2 out=[$bd_out]"; fi

  # one line count for both verbs: 2001 lines is over the bound for an edit file and for a create --description, 2000 is not
  awk 'BEGIN { for (i = 0; i < 2001; i++) print "a" }' > "$bd_base/l2001.txt"
  awk 'BEGIN { for (i = 0; i < 2000; i++) print "a" }' > "$bd_base/l2000.txt"
  bd_lines_2001=$(cat "$bd_base/l2001.txt")
  bd_x_off file-2001-lines 2 '2000-line' AB-7 --description-file "$bd_base/l2001.txt"
  bd_cr --title x --description "$bd_lines_2001"
  bd_rc1=$bd_rc; bd_p1=$(bd_posts); bd_o1=$bd_out
  bd_cr --title x --description-file "$bd_base/l2000.txt"
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_p1" = 0 ] && printf '%s' "$bd_o1" | grep -qF '2000-line' && [ "$bd_rc" -eq 0 ] && [ "$(bd_posts)" = 1 ]; then
    bd_pass "leg jira/lines-shared: 2001 lines is refused by create --description and by an edit file alike; 2000 lines is accepted"
  else bd_fail_ "leg jira/lines-shared: rc=$bd_rc1/$bd_rc posts=$bd_p1/$(bd_posts) o1=[$bd_o1]"; fi

  # ── title / metric file forms (BOARD-TEXT-FILE-FORMS, design 2026-10-10 §4): one loader, three kinds. Fixtures are ASCII; every
  # hostile byte is an octal escape. Each refusal asserts ZERO requests and no file content echoed (TOPSECRET rides each file). ──
  bd_tl="a < b | c; d \$HOME 'q' scripts/board.sh"
  printf '%s\n' "$bd_tl" > "$bd_base/t1.txt"
  printf 'line one\nTOPSECRET line two\n' > "$bd_base/t2.txt"
  printf 'TOPSECRET caf\303\251\n' > "$bd_base/tna.txt"
  printf ' TOPSECRET lead\n' > "$bd_base/tsp.txt"
  printf 'TOPSECRET %0300d\n' 0 > "$bd_base/t256.txt"
  printf 'TOPSECRET\r\n' > "$bd_base/tcr.txt"
  bd_mdf="$bd_base/m.txt"; printf '%s\nsecond metric line\n' "$bd_l1" > "$bd_mdf"
  bd_madf='{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"'"$bd_l1"'"}]},{"type":"paragraph","content":[{"type":"text","text":"second metric line"}]}]}'
  bd_mn=$(printf '%s\nsecond metric line' "$bd_l1" | wc -c | tr -d ' ')
  printf 'edit\tsummary\tstring\tSummary\t\nedit\tcustomfield_10077\tstring\tSuccess metric\t\n' > "$bd_em.metric"

  # create --title-file / --metric-file: byte-exact into the fragment, ONE POST
  bd_cx='field.metric=customfield_10077'; bd_conf - - cloud
  printf 'issuetype\tTask\ncustomfield_10077\tpresent\n' > "$bd_cr_gf"
  bd_cm_cur="$bd_cmdir/metric"; bd_cr --title-file "$bd_base/t1.txt"; bd_cm_cur="$bd_cmdir"
  bd_t1=$(cat "$bd_cr_log" 2>/dev/null)
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_posts)" = 1 ] && grep -qF "create https://ex.atlassian.net cloud AB $bd_tl " "$bd_cr_log"; then
    bd_pass "leg jira/create-title-file: a title file holding < | ; \$ ' and a control-plane file name reaches the create call byte-exact, one POST"
  else bd_fail_ "leg jira/create-title-file: rc=$bd_rc posts=$(bd_posts) log=[$bd_t1] out=[$bd_out]"; fi
  bd_cm_cur="$bd_cmdir/metric"; bd_cr --title x --metric-file "$bd_mdf"; bd_cm_cur="$bd_cmdir"
  if [ "$bd_rc" -eq 0 ] && [ "$(bd_posts)" = 1 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = "{\"customfield_10077\":$bd_madf}" ]; then
    bd_pass "leg jira/create-metric-file: a metric file holding < | ; \$ ' and a control-plane file name reaches field.metric byte-exact (ADF on Cloud), one POST, proven present"
  else bd_fail_ "leg jira/create-metric-file: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  # exclusivity and the loader's refusals on create: zero POSTs, no file content echoed
  bd_cb2=0
  bd_cm_cur="$bd_cmdir/metric"
  bd_cr --title x --title-file "$bd_base/t1.txt";            { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'mutually exclusive'; } || bd_cb2=1
  bd_cr --title x --metric m --metric-file "$bd_mdf";        { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'mutually exclusive'; } || bd_cb2=1
  bd_cr --title-file "$bd_base/t2.txt";                      { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'exactly one line'; } || bd_cb2=1
  bd_cr --title-file "$bd_base/tna.txt";                     { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'printable ASCII'; } || bd_cb2=1
  bd_cr --title-file "$bd_base/blank.txt";                   { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'no content'; } || bd_cb2=1
  bd_cr --title x --metric-file "$bd_base/pem.txt";          { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'private-key header'; } || bd_cb2=1
  bd_cr --title x --metric-file "$bd_base/lnk.txt";          { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'symlink'; } || bd_cb2=1
  bd_cr --title-file "$bd_cc/.hid/d.txt";                    { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'must sit under'; } || bd_cb2=1
  bd_cr --title x --metric-file /etc/hosts;                  { [ "$bd_rc" -eq 2 ] && [ "$(bd_posts)" = 0 ] && printf '%s' "$bd_out" | grep -qF 'must sit under'; } || bd_cb2=1
  bd_cm_cur="$bd_cmdir"
  if [ "$bd_cb2" -eq 0 ] && ! printf '%s' "$bd_out" | grep -qF TOPSECRET; then
    bd_pass "leg jira/create-text-file-refuse: --title with --title-file, --metric with --metric-file, a two-line / non-ASCII / blank title file, a key-bearing, symlinked, dot-path or outside-the-roots file each refuse rc 2 with zero POSTs"
  else bd_fail_ "leg jira/create-text-file-refuse: bad=$bd_cb2 out=[$bd_out]"; fi
  bd_cx=""

  # edit --title-file: the exact fragment, one PUT, proven; a mismatch leg; the title grammar and the single-line rule
  bd_conf customfield_10046 customfield_10047 cloud
  bd_x_one title-file '{"fields":{"summary":"'"$bd_tl"'"}}' "summary\\t$bd_tl\\n" '- - -' AB-7 --title-file "$bd_base/t1.txt"
  bd_x_mis title-file "summary\\tOther\\n" 'summary' AB-7 --title-file "$bd_base/t1.txt"
  bd_x_off title-file-two-lines 2 'exactly one line' AB-7 --title-file "$bd_base/t2.txt"
  bd_x_off title-file-grammar 2 'printable ASCII' AB-7 --title-file "$bd_base/tna.txt"
  bd_x_off title-file-cr 2 'printable ASCII' AB-7 --title-file "$bd_base/tcr.txt"
  bd_x_off title-file-space 2 'start or end with a space' AB-7 --title-file "$bd_base/tsp.txt"
  bd_x_off title-file-256 2 '1..255' AB-7 --title-file "$bd_base/t256.txt"
  bd_x_off title-file-blank 2 'no content' AB-7 --title-file "$bd_base/blank.txt"
  bd_x_off title-and-file 2 'mutually exclusive' AB-7 --title x --title-file "$bd_base/t1.txt"
  bd_x_off title-file-symlink 2 'symlink' AB-7 --title-file "$bd_base/lnk.txt"
  bd_x_off title-file-dot-path 2 'must sit under' AB-7 --title-file "$bd_cc/.hid/d.txt"
  bd_x_off title-file-outside 2 'must sit under' AB-7 --title-file /etc/hosts

  # edit --metric-file: the exact fragment on the metric id, one PUT, the metric id on the adapter's argv slot, proven `present <bytes>`
  bd_cx='field.metric=customfield_10077'; bd_conf customfield_10046 customfield_10047 cloud; bd_em_cur="$bd_em.metric"
  bd_x_one metric-file "{\"fields\":{\"customfield_10077\":$bd_madf}}" "customfield_10077:text\\tpresent $bd_mn\\n" '- - customfield_10077' AB-7 --metric-file "$bd_mdf"
  bd_x_mis metric-file 'customfield_10077:text\tpresent 3\n' 'customfield_10077:text' AB-7 --metric-file "$bd_mdf"
  bd_x_mis metric-file-empty 'customfield_10077:text\tempty\n' 'customfield_10077:text' AB-7 --metric-file "$bd_mdf"
  bd_x_off metric-file-symlink 2 'symlink' AB-7 --metric-file "$bd_base/lnk.txt"
  bd_x_off metric-file-dot-path 2 'must sit under' AB-7 --metric-file "$bd_cc/.hid/d.txt"
  bd_x_off metric-file-outside 2 'must sit under' AB-7 --metric-file /etc/hosts
  bd_x_off metric-file-blank 2 'no content' AB-7 --metric-file "$bd_base/blank.txt"
  bd_x_off metric-file-secret 2 'private-key header' AB-7 --metric-file "$bd_base/pem.txt"
  bd_x_off metric-file-2001-lines 2 '2000-line' AB-7 --metric-file "$bd_base/l2001.txt"
  bd_x_off no-inline-metric 2 'unknown option' AB-7 --metric x
  # a metric that is unmapped (none, or absent) is refused before any request, naming the conf line
  bd_cx='field.metric=none'; bd_conf customfield_10046 customfield_10047 cloud
  bd_x_off metric-file-unmapped-none 2 'field.metric=customfield_N' AB-7 --metric-file "$bd_mdf"
  bd_cx=""; bd_conf customfield_10046 customfield_10047 cloud
  bd_x_off metric-file-unmapped-absent 2 'field.metric=customfield_N' AB-7 --metric-file "$bd_mdf"
  # the metric field absent from the card's editmeta: refused after the editmeta read, before the PUT, the field named
  bd_cx='field.metric=customfield_10077'; bd_conf customfield_10046 customfield_10047 cloud
  bd_em_cur="$bd_em"; bd_x_run AB-7 --metric-file "$bd_mdf"
  if [ "$bd_rc" -eq 2 ] && [ "$(bd_x_n edit)" = 0 ] && [ "$(bd_x_n edit-meta)" = 1 ] && printf '%s' "$bd_out" | grep -qF 'customfield_10077' && printf '%s' "$bd_out" | grep -qF 'is not editable'; then
    bd_pass "leg jira/edit-refuse-metric-editmeta: a metric field absent from the card's editmeta is refused naming it, zero PUTs"
  else bd_fail_ "leg jira/edit-refuse-metric-editmeta: rc=$bd_rc out=[$bd_out]"; fi
  # a dry run of --metric-file (and --title-file) sends nothing and needs no credential; it lists the metric as bytes and lines
  bd_em_cur="$bd_em.metric"
  bd_out=$( (unset KIT_TRACKER_USER KIT_TRACKER_TOKEN KIT_TRACKER_AUTH JIRA_EMAIL JIRA_TOKEN; : > "$bd_cr_log"; cd "$bd_cc" && STUB_LOG="$bd_cr_log" do_edit AB-7 --metric-file "$bd_mdf" --title-file "$bd_base/t1.txt" --dry-run 2>&1) ); bd_rc=$?
  if [ "$bd_rc" -eq 0 ] && [ ! -s "$bd_cr_log" ] && printf '%s' "$bd_out" | grep -qF 'DRY RUN' && printf '%s' "$bd_out" | grep -qF "metric: replaced whole, $bd_mn bytes, 2 lines" \
     && printf '%s' "$bd_out" | grep -qF "summary: \"$bd_tl\""; then
    bd_pass "leg jira/edit-metric-dry-run: --dry-run of --metric-file sends nothing, needs no credential and lists the metric as bytes and lines"
  else bd_fail_ "leg jira/edit-metric-dry-run: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  # an over-long metric id (over the adapter's 22-character bound) is refused at board level, dry run included, zero requests
  bd_cx='field.metric=customfield_12345678901'; bd_conf customfield_10046 customfield_10047 cloud
  bd_x_off metric-file-id-too-long 2 'field.metric=customfield_N' AB-7 --metric-file "$bd_mdf"
  bd_x_off metric-file-id-too-long-dry 2 'field.metric=customfield_N' AB-7 --metric-file "$bd_mdf" --dry-run
  bd_cx=""; bd_em_cur="$bd_em"; bd_conf customfield_10046 customfield_10047 cloud

  # show: ONE adapter call (read-only), the card text passed through, the field mappings and the comment count handed on
  bd_conf customfield_10046 customfield_10047 cloud
  printf 'key: AB-7\nsummary: s\n' > "$bd_show"
  bd_x_show() { # <args…>: one show, in-process
    : > "$bd_cr_log"
    bd_out=$(cd "$bd_cc" && STUB_LOG="$bd_cr_log" STUB_SHOW="$bd_show" STUB_SHOW_RC="$bd_show_rc" do_show "$@" 2>&1); bd_rc=$?
  }
  bd_x_show AB-7
  if [ "$bd_rc" -eq 0 ] && [ "$bd_out" = "$(cat "$bd_show")" ] && [ "$(wc -l < "$bd_cr_log" | tr -d ' ')" = 1 ] \
     && grep -qxF 'show https://ex.atlassian.net cloud AB AB-7 customfield_10046 customfield_10047 3' "$bd_cr_log"; then
    bd_pass "leg jira/show: one read-only adapter call with the conf's Size/Risk fields and the default 3 comments; the card text is passed through"
  else bd_fail_ "leg jira/show: rc=$bd_rc log=[$(cat "$bd_cr_log")] out=[$bd_out]"; fi
  bd_conf label:size label:risk cloud
  bd_x_show AB-7 --comments 5
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'show https://ex.atlassian.net cloud AB AB-7 label:size label:risk 5' "$bd_cr_log"; then
    bd_pass "leg jira/show-args: --comments 5 and label-mapped Size/Risk reach the adapter"
  else bd_fail_ "leg jira/show-args: rc=$bd_rc log=[$(cat "$bd_cr_log")]"; fi
  bd_conf customfield_10046 customfield_10047 cloud
  bd_show_bad=0
  bd_x_show AB-7 --comments 11; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cr_log" ]; } || bd_show_bad=1
  bd_x_show XY-7; { [ "$bd_rc" -eq 1 ] && [ ! -s "$bd_cr_log" ]; } || bd_show_bad=1
  bd_x_show 'AB-7;x'; { [ "$bd_rc" -eq 1 ] && [ ! -s "$bd_cr_log" ]; } || bd_show_bad=1
  bd_x_show; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_cr_log" ]; } || bd_show_bad=1
  bd_show_rc=2; bd_x_show AB-7; { [ "$bd_rc" -eq 3 ] || bd_show_bad=1; }
  # the adapter's rc 1 (a card that MOVED to another project, a foreign key) stays a refusal, rc 1
  bd_show_rc=1; bd_x_show AB-7; { [ "$bd_rc" -eq 1 ] || bd_show_bad=1; }
  bd_show_rc=0
  if [ "$bd_show_bad" -eq 0 ]; then
    bd_pass "leg jira/show-refuse: --comments 11 and no key are rc 2, a key of another project or off the grammar is rc 1, all before any request; an adapter refusal (a moved card) is rc 1; an adapter failure is rc 3"
  else bd_fail_ "leg jira/show-refuse: bad=$bd_show_bad"; fi

  # ── rank / list legs (BOARD-RANK-VERB): the stub serves STUB_RANKED_PRE until a rank is written, then STUB_RANKED_POST ──
  bd_rkl="$bd_base/.rklog"; bd_rkd="$bd_base/.rkdone"; bd_rktab=$(printf '\t')
  bd_rk_list() { # <file> <key>...: one open card per line, status To Do
    _rl_f=$1; shift; : > "$_rl_f"
    for _rl_k in "$@"; do printf '%s\tTo Do\n' "$_rl_k" >> "$_rl_f"; done
  }
  bd_rk_list "$bd_base/.rk-pre" AB-9 AB-2 AB-5 AB-7
  bd_rk_list "$bd_base/.rk-post-top" AB-7 AB-9 AB-2 AB-5
  bd_rk_list "$bd_base/.rk-post-before" AB-9 AB-7 AB-2 AB-5
  bd_rk_list "$bd_base/.rk-post-after" AB-9 AB-2 AB-7 AB-5
  bd_rk() { # <dir> <post-file> <args…>: one rank, in-process, adapter log reset, no stale write marker
    _rk_cd=$1; _rk_postf=$2; shift 2
    : > "$bd_rkl"; rm -f "$bd_rkd"
    bd_out=$(cd "$_rk_cd" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANKED_POST="$_rk_postf" do_rank "$@" 2>&1); bd_rc=$?
  }
  bd_rk_wrote() { grep -q '^rank ' "$bd_rkl"; }   # did the verb reach the adapter's write?
  # leg rank/top|before|after: each writes once with the right adapter argv and reports OK with the proven position
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --top
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'rank https://ex.atlassian.net cloud AB AB-7 before AB-9' "$bd_rkl" \
     && [ "$bd_out" = 'board rank: OK - AB-7 now before AB-9 (position 1 of 4 open cards), proven by post-read. (AB-7 was after AB-5)' ]; then
    bd_pass "leg rank/top: --top resolves to before the first open card, one adapter write, OK with the proven position"
  else bd_fail_ "leg rank/top: rc=$bd_rc log=[$(cat "$bd_rkl")] out=[$bd_out]"; fi
  bd_rk "$bd_jclone" "$bd_base/.rk-post-before" AB-7 --before AB-2
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'rank https://ex.atlassian.net cloud AB AB-7 before AB-2' "$bd_rkl" \
     && [ "$bd_out" = 'board rank: OK - AB-7 now before AB-2 (position 2 of 4 open cards), proven by post-read. (AB-7 was after AB-5)' ]; then
    bd_pass "leg rank/before: --before writes once and the post-read proves KEY sits immediately before the anchor"
  else bd_fail_ "leg rank/before: rc=$bd_rc log=[$(cat "$bd_rkl")] out=[$bd_out]"; fi
  bd_rk "$bd_jclone" "$bd_base/.rk-post-after" AB-7 --after AB-2
  if [ "$bd_rc" -eq 0 ] && grep -qxF 'rank https://ex.atlassian.net cloud AB AB-7 after AB-2' "$bd_rkl" \
     && [ "$bd_out" = 'board rank: OK - AB-7 now after AB-2 (position 3 of 4 open cards), proven by post-read. (AB-7 was after AB-5)' ]; then
    bd_pass "leg rank/after: --after writes once and the post-read proves KEY sits immediately after the anchor"
  else bd_fail_ "leg rank/after: rc=$bd_rc log=[$(cat "$bd_rkl")] out=[$bd_out]"; fi
  # leg rank/already-first and rank/dry-run: no write reaches the adapter
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-9 --top
  if [ "$bd_rc" -eq 0 ] && ! bd_rk_wrote && [ "$bd_out" = 'board rank: AB-9 is already first' ]; then
    bd_pass "leg rank/already-first: --top on the first card prints 'already first', rc 0, and makes no write"
  else bd_fail_ "leg rank/already-first: rc=$bd_rc log=[$(cat "$bd_rkl")] out=[$bd_out]"; fi
  bd_rk "$bd_jclone" "$bd_base/.rk-post-before" AB-7 --before AB-2 --dry-run
  if [ "$bd_rc" -eq 0 ] && ! bd_rk_wrote && grep -q '^list-ranked ' "$bd_rkl" \
     && [ "$bd_out" = 'board rank: would PUT /rest/agile/1.0/issue/rank: AB-7 before AB-2' ]; then
    bd_pass "leg rank/dry-run: --dry-run does the pre-read, prints the PUT it would make, and makes no write"
  else bd_fail_ "leg rank/dry-run: rc=$bd_rc log=[$(cat "$bd_rkl")] out=[$bd_out]"; fi
  # leg rank/ceiling: the pre-read asks the adapter for the whole board at the ceiling (5000) and never through the display slice
  if [ "$(cat "$bd_rkl")" = 'list-ranked https://ex.atlassian.net cloud AB 5000' ]; then
    bd_pass "leg rank/ceiling: rank reads the open cards at the adapter's ceiling (5000), complete-or-refuse, with no label and no limit"
  else bd_fail_ "leg rank/ceiling: log=[$(cat "$bd_rkl")]"; fi
  # leg rank/usage: two forms, no form, a missing anchor value, an unknown option: rc 2, no adapter call at all
  bd_bad=0
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --top --before AB-2; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --before; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --bogus; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" --top; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  # leg rank/keys: another project's key, a leading-zero key, a metacharacter, and ranking a card against itself: rc 2, no adapter call
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" XY-1 --top; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --after XY-2; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-07 --top; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --before 'AB-1;x'; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --before AB-7; [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ] || bd_bad=1
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg rank/refusals: two forms, no form, a missing anchor, an unknown option, no key, another project's key (as key or anchor), AB-07, a metacharacter and a self-rank each refuse rc 2 with no adapter call"
  else bd_fail_ "leg rank/refusals: bad=$bd_bad (last rc=$bd_rc out=[$bd_out])"; fi
  # leg rank/not-open: a well-formed key (or anchor) that is not an open card is refused after the pre-read, with no write
  bd_bad=0
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-7 --before AB-3
  { [ "$bd_rc" -eq 2 ] && ! bd_rk_wrote && printf '%s' "$bd_out" | grep -qF 'AB-3 is not an open card on AB'; } || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-top" AB-4 --top
  { [ "$bd_rc" -eq 2 ] && ! bd_rk_wrote && printf '%s' "$bd_out" | grep -qF 'AB-4 is not an open card on AB'; } || bd_bad=1
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg rank/not-open: a key or an anchor that is not among the open cards is refused rc 2 naming it, with no write"
  else bd_fail_ "leg rank/not-open: bad=$bd_bad (last rc=$bd_rc out=[$bd_out])"; fi
  # leg rank/unproven (LOAD-BEARING NEGATIVE): the write succeeded but the order read back is unchanged. It must be UNPROVEN
  # rc 2 and never OK. This kills the mutant that skips (or ignores) the post-read and reports success on the adapter's rc.
  bd_bad=0
  bd_rk "$bd_jclone" "$bd_base/.rk-pre" AB-7 --before AB-2
  { [ "$bd_rc" -eq 2 ] && bd_rk_wrote && printf '%s' "$bd_out" | grep -qF 'UNPROVEN' && ! printf '%s' "$bd_out" | grep -qF 'OK'; } || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-pre" AB-7 --top
  { [ "$bd_rc" -eq 2 ] && bd_rk_wrote && printf '%s' "$bd_out" | grep -qF 'UNPROVEN'; } || bd_bad=1
  bd_rk "$bd_jclone" "$bd_base/.rk-post-before" AB-7 --after AB-2
  { [ "$bd_rc" -eq 2 ] && bd_rk_wrote && printf '%s' "$bd_out" | grep -qF 'UNPROVEN'; } || bd_bad=1
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg rank/unproven: when the order read back does not show the move (before, top and after alike), the verb says UNPROVEN, rc 2, never OK"
  else bd_fail_ "leg rank/unproven: bad=$bd_bad (last rc=$bd_rc out=[$bd_out])"; fi
  # the UNPROVEN line names where the card was, so a bad move can be undone: after its old neighbour, or first
  bd_rk "$bd_jclone" "$bd_base/.rk-pre" AB-7 --before AB-2
  bd_o1=$bd_out
  bd_rk "$bd_jclone" "$bd_base/.rk-pre" AB-9 --after AB-2
  if printf '%s' "$bd_o1" | grep -qF '(AB-7 was after AB-5)' && printf '%s' "$bd_out" | grep -qF 'UNPROVEN' \
     && printf '%s' "$bd_out" | grep -qF '(AB-9 was first)'; then
    bd_pass "leg rank/was: the OK and UNPROVEN lines name the card's old neighbour (was after KEY) or 'was first'"
  else bd_fail_ "leg rank/was: o1=[$bd_o1] out=[$bd_out]"; fi
  # leg rank/post-read-failure: the write was accepted but the post-read fails: UNPROVEN rc 2 (never OK, never a silent rc 1)
  : > "$bd_rkl"; rm -f "$bd_rkd"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANKED_POST="$bd_base/.rk-post-before" STUB_LIST_RC_AFTER=2 do_rank AB-7 --before AB-2 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && bd_rk_wrote \
     && printf '%s' "$bd_out" | grep -qF 'board rank: UNPROVEN - the write was accepted but the post-read failed; read the order back with board list' \
     && ! printf '%s' "$bd_out" | grep -qF 'OK -'; then
    bd_pass "leg rank/post-read-failure: a failed post-read after an accepted write is UNPROVEN rc 2, never OK"
  else bd_fail_ "leg rank/post-read-failure: rc=$bd_rc out=[$bd_out]"; fi
  # leg rank/adapter-failure: a failed write is rc 1 (no OK), the adapter's own refusal (rc 1) is rc 2, a failed pre-read is rc 1 with no write
  : > "$bd_rkl"; rm -f "$bd_rkd"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANKED_POST="$bd_base/.rk-post-before" STUB_RANK_RC=2 do_rank AB-7 --before AB-2 2>&1); bd_rc=$?
  bd_rc1=$bd_rc; bd_o1=$bd_out
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANK_RC=1 do_rank AB-7 --before AB-2 2>&1); bd_rc2=$?
  : > "$bd_rkl"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_LIST_RC=2 do_rank AB-7 --before AB-2 2>&1); bd_rc3=$?
  if [ "$bd_rc1" -eq 1 ] && printf '%s' "$bd_o1" | grep -qF 'was not ranked' && ! printf '%s' "$bd_o1" | grep -qF 'OK' \
     && [ "$bd_rc2" -eq 2 ] && [ "$bd_rc3" -eq 1 ] && ! bd_rk_wrote; then
    bd_pass "leg rank/adapter-failure: a failed write is rc 1 and never OK, an adapter refusal is rc 2, an unreadable board is rc 1 with no write"
  else bd_fail_ "leg rank/adapter-failure: rc=$bd_rc1/$bd_rc2/$bd_rc3 o1=[$bd_o1]"; fi
  # leg rank/md and list/md: on md both verbs refuse rc 2 before any adapter call
  : > "$bd_rkl"
  bd_out=$(cd "$bd_base/md-clone" && STUB_LOG="$bd_rkl" do_rank AB-7 --top 2>&1); bd_rc1=$?; bd_o1=$bd_out
  bd_out=$(cd "$bd_base/md-clone" && STUB_LOG="$bd_rkl" do_list 2>&1); bd_rc2=$?
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_rc2" -eq 2 ] && [ ! -s "$bd_rkl" ] && printf '%s' "$bd_o1" | grep -qF 'edit BACKLOG.md' \
     && printf '%s' "$bd_out" | grep -qF 'read BACKLOG.md'; then
    bd_pass "leg rank/md: on an md backend rank and list each refuse rc 2 (the order is the Order line) with no adapter call"
  else bd_fail_ "leg rank/md: rc=$bd_rc1/$bd_rc2 log=[$(cat "$bd_rkl")] o1=[$bd_o1] o2=[$bd_out]"; fi
  # leg publish (SWAS-783): on md `publish` delegates wholesale to board-claim.sh publish (here a stub, so the rc and the
  # argv it was handed are visible); on a tracker backend it refuses rc 2 without calling it; arguments are refused rc 2.
  printf '#!/bin/sh\necho "STUB-PUBLISH $*"\nexit 7\n' > "$bd_base/pub-stub.sh"
  bd_pub_save=$BD_CLAIM_SH; BD_CLAIM_SH="$bd_base/pub-stub.sh"
  bd_out=$(cd "$bd_base/md-clone" && do_publish 2>&1); bd_rc1=$?; bd_o1=$bd_out
  bd_out=$(cd "$bd_jclone" && do_publish 2>&1); bd_rc2=$?; bd_o2=$bd_out
  bd_out=$(cd "$bd_base/md-clone" && do_publish extra 2>&1); bd_rc3=$?; bd_o3=$bd_out
  BD_CLAIM_SH=$bd_pub_save
  if [ "$bd_rc1" -eq 7 ] && [ "$bd_o1" = 'STUB-PUBLISH publish' ] \
     && [ "$bd_rc2" -eq 2 ] && printf '%s' "$bd_o2" | grep -qF 'local claims are an md-board feature' && ! printf '%s' "$bd_o2" | grep -qF 'STUB-PUBLISH' \
     && [ "$bd_rc3" -eq 2 ] && ! printf '%s' "$bd_o3" | grep -qF 'STUB-PUBLISH'; then
    bd_pass "leg publish: on md it delegates to board-claim.sh publish (its rc is passed through); on a tracker backend it refuses rc 2 without delegating; an argument is refused rc 2"
  else bd_fail_ "leg publish: rc=$bd_rc1/$bd_rc2/$bd_rc3 o1=[$bd_o1] o2=[$bd_o2] o3=[$bd_o3]"; fi
  # ── contributor-mode cells BD01-BD05 (SWAS-1291) ───────────────────────────────────────────────────────────────────────────────────────────────────────
  # bd_cm_snap <clone>: one digest line of everything a refused verb must not touch (HEAD, work tree, local refs, the remote's refs, the board bytes).
  bd_cm_snap() {
    printf 'head=%s status=%s lrefs=%s rrefs=%s board=%s\n' \
      "$(git -C "$1" rev-parse HEAD 2>/dev/null)" "$(git -C "$1" status --porcelain 2>/dev/null | cksum)" \
      "$(git -C "$1" for-each-ref 2>/dev/null | cksum)" "$(git --git-dir="$bd_remote" for-each-ref 2>/dev/null | cksum)" \
      "$( [ -f "$1/BACKLOG.md" ] && cksum < "$1/BACKLOG.md" || echo none )"
  }
  # bd_cm_fresh <name>: a scratch md clone ($bd_cmf) on feat/cm with the move fixture's board.
  bd_cm_fresh() {
    bd_cmf="$bd_base/cm-$1"
    git clone -q "$bd_remote" "$bd_cmf" 2>/dev/null
    ( cd "$bd_cmf" && git config user.name "Fixture Dev" && git config user.email "dev@example.com" && git config commit.gpgsign false \
      && git checkout -q -b feat/cm && printf '# CLAUDE.md\n\nBacklog backend: md\n' > CLAUDE.md && cp "$bd_mvc/BACKLOG.md" BACKLOG.md \
      && git add -A && git commit -q -m "fixture: cm" ) >/dev/null 2>&1
  }
  # bd_cm_ok <board.sh> <verb> <dest> <clone> <args...>: 0 when the run was refused with status 12, by ONE sentence of the design §3 shape that names <dest>
  # and (BD_CM_WHY, default: a definite answer) the cause, with no `!`, "dev clone" or "parent Q", and the clone and the remote are byte-unchanged.
  bd_cm_ok() {
    _co_self=$1; _co_verb=$2; _co_dest=$3; _co_clone=$4; shift 4
    _co_why=${BD_CM_WHY:-does not carry the kit}
    _co_pre=$(bd_cm_snap "$_co_clone")
    bd_out=$(cd "$_co_clone" && sh "$_co_self" "$@" 2>&1); bd_rc=$?
    _co_post=$(bd_cm_snap "$_co_clone")
    [ "$bd_rc" -eq 12 ] && [ "$_co_pre" = "$_co_post" ] || return 1
    case "$bd_out" in *'
'*) return 1 ;; esac
    case "$bd_out" in *'!'*|*'dev clone'*|*'parent Q'*) return 1 ;; esac
    case "$bd_out" in
      "$_co_verb: contributor mode ($_co_dest's default branch $_co_why) — $_co_verb refused: "*". Instead: "*.) return 0 ;;
    esac
    return 1
  }
  bd_cm_cell() { # <cell> <label> <board.sh> <verb> <dest> <clone> <args...>
    _cc_cell=$1; _cc_label=$2; _cc_self=$3; shift 3
    if bd_cm_ok "$_cc_self" "$@"; then bd_pass "cell $_cc_cell/$_cc_label: refused with status 12, the one §3 sentence names the destination, and the clone and remote are unchanged"
    else bd_fail_ "cell $_cc_cell/$_cc_label: rc=$bd_rc out=[$bd_out]"; fi
  }
  # bd_cm_adopt_ok <board.sh> <clone>: the adopted control: an md `create` is NOT refused with 12 (rc 2, its own sentence).
  bd_cm_adopt_ok() {
    bd_out=$(cd "$2" && sh "$1" create --title "A card" 2>&1); bd_rc=$?
    [ "$bd_rc" -eq 2 ] && printf '%s' "$bd_out" | grep -qF 'no write adapter'
  }
  bd_cm_fresh team
  bd_cm_team=$bd_cmf
  bd_cmtop=$(cd "$bd_cm_team" && git rev-parse --show-toplevel)
  # BD01: a contributor answer refuses each judged verb before its first write (kit-c: definite)
  bd_cm_cell BD01 release-md "$bd_kitc/scripts/board.sh" "board release" "the write remote" "$bd_mvc" release MV-3
  bd_cm_cell BD01 release-jira "$bd_kitc/scripts/board.sh" "board release" "the write remote" "$bd_jclone" release AB-5 --stale
  bd_cm_cell BD01 move-md "$bd_kitc/scripts/board.sh" "board move" "$bd_mvtop/BACKLOG.md" "$bd_mvc" move MV-5 in-review --pr 77
  bd_cm_cell BD01 publish "$bd_kitc/scripts/board.sh" "board publish" "the write remote" "$bd_base/md-clone" publish
  bd_cm_cell BD01 create-md "$bd_kitc/scripts/board.sh" "board create" "$bd_mvtop/BACKLOG.md" "$bd_mvc" create --title "A card"
  bd_cm_cell BD01 migrate-freeze "$bd_kitc/scripts/board.sh" "board migrate --freeze" "BACKLOG.md" "$bd_mvc" migrate --from BACKLOG.md --plan "$bd_base/none.tsv" --freeze --date 2026-12-05
  if bd_cm_adopt_ok "$bd_kita/scripts/board.sh" "$bd_mvc"; then bd_pass "cell BD01/adopted-control: an adopted md create is not refused with 12 (rc 2, its own sentence)"
  else bd_fail_ "cell BD01/adopted-control: rc=$bd_rc out=[$bd_out]"; fi
  # BD02: step 0 refuses before the destination is read: GIT_SSH set reads `unverified env`, whatever the stub library would answer
  if ( BD_CM_WHY='does not carry the kit, or: could not be read: env'; GIT_SSH=/usr/bin/true; export GIT_SSH
       bd_cm_ok "$bd_kita/scripts/board.sh" "board release" "the write remote" "$bd_cm_team" release CM-1 ); then
    bd_pass "cell BD02/step0-push: GIT_SSH set refuses a push verb with status 12 naming step env, the state unchanged"
  else bd_fail_ "cell BD02/step0-push: failed"; fi
  if ( BD_CM_WHY='does not carry the kit, or: could not be read: env'; GIT_SSH=/usr/bin/true; export GIT_SSH
       bd_cm_ok "$bd_kita/scripts/board.sh" "board create" "$bd_cmtop/BACKLOG.md" "$bd_cm_team" create --title "A card" ); then
    bd_pass "cell BD02/step0-file: GIT_SSH set refuses a file verb with status 12 naming step env, the state unchanged"
  else bd_fail_ "cell BD02/step0-file: failed"; fi
  # BD03: the REAL library on real repos: a team clone (origin is a path: `unverified url`) refuses; a repo with no remote is `local` and is not refused
  bd_cm_lcl="$bd_base/cm-local"; mkdir -p "$bd_cm_lcl"
  ( cd "$bd_cm_lcl" && git init -q && git config user.name "Fixture Dev" && git config user.email "dev@example.com" && git config commit.gpgsign false \
    && printf '# CLAUDE.md\n\nBacklog backend: md\n' > CLAUDE.md && cp "$bd_mvc/BACKLOG.md" BACKLOG.md && git add -A && git commit -q -m "fixture: local" ) >/dev/null 2>&1
  bd_s1=$(bd_cm_snap "$bd_cm_team")
  bd_out=$(cd "$bd_cm_team" && env -u BOARD_CLAIM_REMOTE -u BOARD_CLAIM_BOARD sh "$bd_real_self" publish 2>&1); bd_rc=$?
  case "$bd_out" in
    "board publish: contributor mode (origin's default branch does not carry the kit, or: could not be read: url) — board publish refused: "*) bd_ok1=1 ;;
    *) bd_ok1=0 ;;
  esac
  if [ "$bd_rc" -eq 12 ] && [ "$bd_ok1" = 1 ] && [ "$bd_s1" = "$(bd_cm_snap "$bd_cm_team")" ]; then bd_pass "cell BD03/team-push: the real library refuses a push from a clone whose origin it cannot read (status 12, step url), the state unchanged"
  else bd_fail_ "cell BD03/team-push: rc=$bd_rc out=[$bd_out]"; fi
  bd_out=$(cd "$bd_cm_lcl" && env -u BOARD_CLAIM_REMOTE -u BOARD_CLAIM_BOARD sh "$bd_real_self" publish 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 12 ] && ! printf '%s' "$bd_out" | grep -qF 'contributor mode'; then bd_pass "cell BD03/local-push: a repo with no remote is local and a push verb is not refused by contributor mode"
  else bd_fail_ "cell BD03/local-push: rc=$bd_rc out=[$bd_out]"; fi
  bd_out=$(cd "$bd_cm_lcl" && env -u BOARD_CLAIM_REMOTE BOARD_CLAIM_BOARD="$bd_cm_team/BACKLOG.md" sh "$bd_real_self" move MV-5 in-review --pr 77 2>&1); bd_rc=$?
  case "$bd_out" in
    "board move: contributor mode ($bd_cm_team/BACKLOG.md's default branch does not carry the kit, or: could not be read: url) — board move refused: "*) bd_ok1=1 ;;
    *) bd_ok1=0 ;;
  esac
  if [ "$bd_rc" -eq 12 ] && [ "$bd_ok1" = 1 ] && [ "$bd_s1" = "$(bd_cm_snap "$bd_cm_team")" ]; then bd_pass "cell BD03/board-path: the board-path setting is judged: a local repo whose BOARD_CLAIM_BOARD points into a team clone is refused (status 12), the team clone unchanged"
  else bd_fail_ "cell BD03/board-path: rc=$bd_rc out=[$bd_out]"; fi
  bd_out=$(cd "$bd_cm_lcl" && env -u BOARD_CLAIM_REMOTE -u BOARD_CLAIM_BOARD sh "$bd_real_self" move MV-5 in-review --pr 77 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 12 ] && ! printf '%s' "$bd_out" | grep -qF 'contributor mode'; then bd_pass "cell BD03/board-local: the same move on the local repo's own board is not refused by contributor mode"
  else bd_fail_ "cell BD03/board-local: rc=$bd_rc out=[$bd_out]"; fi
  # BD04: a nested board-claim.sh refusal (status 12) is forwarded unchanged; board.sh made no write of its own before it (the claim verb writes only through the delegate)
  bd_cm_log="$bd_base/.cm-log"
  printf '#!/bin/sh\necho "STUB-NESTED $*" >&2\nexit 12\n' > "$bd_base/nest-stub.sh"
  bd_nest_save=$BD_CLAIM_SH; BD_CLAIM_SH="$bd_base/nest-stub.sh"
  bd_s1=$(bd_cm_snap "$bd_base/md-clone")
  bd_out=$(cd "$bd_base/md-clone" && do_claim ROW-1 2>&1); bd_rc1=$?; bd_o1=$bd_out
  bd_s2=$(bd_cm_snap "$bd_base/md-clone")
  : > "$bd_cm_log"; bd_s3=$(bd_cm_snap "$bd_jclone")
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_cm_log" STUB_STATE='Selected for Development' do_claim ROW-JIRA-20 2>&1); bd_rc2=$?; bd_o2=$bd_out
  bd_s4=$(bd_cm_snap "$bd_jclone")
  BD_CLAIM_SH=$bd_nest_save
  if [ "$bd_rc1" -eq 12 ] && [ "$bd_o1" = 'STUB-NESTED claim ROW-1' ] && [ "$bd_s1" = "$bd_s2" ]; then bd_pass "cell BD04/md-claim: a nested status 12 comes back from the md claim unchanged, the state unchanged"
  else bd_fail_ "cell BD04/md-claim: rc=$bd_rc1 out=[$bd_o1]"; fi
  if [ "$bd_rc2" -eq 12 ] && printf '%s' "$bd_o2" | grep -qF 'STUB-NESTED claim-ref ROW-JIRA-20' && [ "$bd_s3" = "$bd_s4" ] \
     && ! grep -qE '^(assign-self|transition|create|edit|rank|comment) ' "$bd_cm_log"; then
    bd_pass "cell BD04/jira-claim: a nested status 12 comes back from the tracker claim unchanged, with no tracker write and the state unchanged"
  else bd_fail_ "cell BD04/jira-claim: rc=$bd_rc2 out=[$bd_o2] log=[$(cat "$bd_cm_log")]"; fi
  # BD05: show and list are kept: with a contributor answer they print what an adopted run prints and make no write
  printf 'key\tAB-1\n' > "$bd_base/.cm-show"
  bd_cm_lsrun() { # <lib>: one in-process list and one show with that library sourced
    # shellcheck source=/dev/null
    ( . "$1"; KM_LIB=$1
      cd "$bd_jclone" || exit 9
      : > "$bd_cm_log"
      STUB_LOG="$bd_cm_log" STUB_RANKED_PRE="$bd_base/.rk-pre" do_list 2>&1; echo "list-rc=$?"
      STUB_LOG="$bd_cm_log" STUB_SHOW="$bd_base/.cm-show" do_show AB-1 2>&1; echo "show-rc=$?" )
  }
  bd_o1=$(bd_cm_lsrun "$bd_kita/scripts/kit-mode-lib.sh"); bd_w1=$(grep -cE '^(assign-self|transition|create|edit|rank|comment) ' "$bd_cm_log")
  bd_o2=$(bd_cm_lsrun "$bd_kitc/scripts/kit-mode-lib.sh"); bd_w2=$(grep -cE '^(assign-self|transition|create|edit|rank|comment) ' "$bd_cm_log")
  if [ "$bd_o1" = "$bd_o2" ] && printf '%s' "$bd_o2" | grep -qxF 'list-rc=0' && [ "$bd_w1" = 0 ] && [ "$bd_w2" = 0 ] && ! printf '%s' "$bd_o2" | grep -qF 'contributor mode'; then
    bd_pass "cell BD05/show-list: list and show print the same and write nothing under a contributor answer"
  else bd_fail_ "cell BD05/show-list: writes=$bd_w1/$bd_w2 adopted=[$bd_o1] contributor=[$bd_o2]"; fi
  bd_out=$(cd "$bd_base/md-clone" && sh "$bd_kitc/scripts/board.sh" list 2>&1); bd_rc1=$?; bd_o1=$bd_out
  bd_out=$(cd "$bd_base/md-clone" && sh "$bd_kitc/scripts/board.sh" show AB-1 2>&1); bd_rc2=$?
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_rc2" -eq 2 ] && ! printf '%s%s' "$bd_o1" "$bd_out" | grep -qF 'contributor mode'; then
    bd_pass "cell BD05/md-spawned: spawned from the contributor kit on md, list and show keep their own rc 2 and never name contributor mode"
  else bd_fail_ "cell BD05/md-spawned: rc=$bd_rc1/$bd_rc2 o1=[$bd_o1] o2=[$bd_out]"; fi
  # mutants: a copy of the kit with the line(s) ending `# MUT-<TAG>` changed (delegates are recorders); killed when its cell's predicate no longer holds
  bd_cm_mut() { # <label> <TAG> <sed> <adopted|contributor-definite> <env|plain> <predicate> <predicate args after the script...>
    _mu_label=$1; _mu_tag=$2; _mu_sed=$3; _mu_kind=$4; _mu_env=$5; _mu_fn=$6; shift 6
    _mu_dir="$bd_base/mut-$_mu_label"
    if ! { bd_cp_kit "$_mu_dir" "$_mu_kind" && bd_cm_stubs "$_mu_dir"; }; then bd_fail_ "mutant $_mu_label: the kit copy could not be made"; return 0; fi
    sed "/# MUT-$_mu_tag\$/$_mu_sed" "$here/board.sh" > "$_mu_dir/scripts/board.sh"
    if cmp -s "$here/board.sh" "$_mu_dir/scripts/board.sh"; then bd_fail_ "mutant $_mu_label: the mutant did not apply (no line ends with # MUT-$_mu_tag)"; return 0; fi
    if [ "$_mu_env" = env ]; then
      if ( BD_CM_WHY='does not carry the kit, or: could not be read: env'; GIT_SSH=/usr/bin/true; export GIT_SSH; "$_mu_fn" "$_mu_dir/scripts/board.sh" "$@" ); then _mu_live=1; else _mu_live=0; fi
    else
      if "$_mu_fn" "$_mu_dir/scripts/board.sh" "$@"; then _mu_live=1; else _mu_live=0; fi
    fi
    if [ "$_mu_live" = 0 ]; then bd_pass "mutant $_mu_label (MUT-$_mu_tag): killed"; else bd_fail_ "mutant $_mu_label (MUT-$_mu_tag): SURVIVED"; fi
    rm -rf "$_mu_dir"
  }
  bd_cm_mut step0-skipped BD-STEP0 's/.*/  _cj_ans=""; _cj_rc=0/' adopted env bd_cm_ok "board release" "the write remote" "$bd_cm_team" release CM-1                      # killed by BD02/step0-push
  bd_cm_mut file-arm-passes BD-FILE 's/.*/      *) _cj_ans=adopted ;;/' contributor-definite plain bd_cm_ok "board move" "$bd_mvtop/BACKLOG.md" "$bd_mvc" move MV-5 in-review --pr 77   # BD01/move-md
  bd_cm_mut adopted-refused BD-PASS 's/adopted|local|own/local|own/' adopted plain bd_cm_adopt_ok "$bd_mvc"                                                            # BD01/adopted-control
  bd_cm_mut status-not-12 BD-STATUS 's/return 12/return 2/' contributor-definite plain bd_cm_ok "board release" "the write remote" "$bd_mvc" release MV-3                  # BD01/release-md
  bd_cm_mut release-unjudged BD-RELEASE 's/.*/  :/' contributor-definite plain bd_cm_ok "board release" "the write remote" "$bd_mvc" release MV-3                         # BD01/release-md
  bd_cm_mut publish-unjudged BD-PUBLISH 's/.*/  :/' contributor-definite plain bd_cm_ok "board publish" "the write remote" "$bd_base/md-clone" publish                    # BD01/publish
  bd_cm_mut move-unjudged BD-MOVE 's/.*/  :/' contributor-definite plain bd_cm_ok "board move" "$bd_mvtop/BACKLOG.md" "$bd_mvc" move MV-5 in-review --pr 77              # BD01/move-md
  bd_cm_mut create-unjudged BD-CREATE 's/.*/  :/' contributor-definite plain bd_cm_ok "board create" "$bd_mvtop/BACKLOG.md" "$bd_mvc" create --title "A card"            # BD01/create-md
  bd_cm_mut freeze-unjudged BD-FREEZE 's/.*/  return 0/' contributor-definite plain bd_cm_ok "board migrate --freeze" "BACKLOG.md" "$bd_mvc" migrate --from BACKLOG.md --plan "$bd_base/none.tsv" --freeze --date 2026-12-05   # BD01/migrate-freeze
  # ── list legs (SWAS-659): the adapter is always asked for the whole board (the ceiling, no limit); --limit only slices what came back ──
  bd_ls() { # <args…>: one list, in-process, adapter log reset; bd_ls_src = the stub's lines, bd_ls_rc = the stub's failure rc
    : > "$bd_rkl"
    bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANKED_PRE="${bd_ls_src:-$bd_base/.rk-pre}" STUB_LIST_RC="${bd_ls_rc:-0}" do_list "$@" 2>&1); bd_rc=$?
  }
  bd_ls_log='list-ranked https://ex.atlassian.net cloud AB 5000 -'
  bd_ls_hd="open cards on AB, in rank order:"
  bd_ls_l1="AB-9${bd_rktab}To Do"; bd_ls_l2="AB-2${bd_rktab}To Do"
  bd_ls_all="$bd_ls_l1
$bd_ls_l2
AB-5${bd_rktab}To Do
AB-7${bd_rktab}To Do"
  bd_ls; bd_o1=$bd_out; bd_rc1=$bd_rc; bd_lg1=$(cat "$bd_rkl")
  if [ "$bd_rc1" -eq 0 ] && [ "$bd_o1" = "$bd_ls_hd
$bd_ls_all
4 open cards (complete)." ] && [ "$bd_lg1" = "$bd_ls_log" ]; then
    bd_pass "leg list: a bare list asks the adapter for the whole board (the ceiling, no label, no limit) and prints the header, the lines in the stub's order, then '4 open cards (complete).' last"
  else bd_fail_ "leg list: rc=$bd_rc1 log=[$bd_lg1] out=[$bd_o1]"; fi
  bd_ls --limit 2; bd_o1=$bd_out; bd_rc1=$bd_rc; bd_lg1=$(cat "$bd_rkl")
  bd_ls --limit 4; bd_o2=$bd_out
  bd_ls --limit 9; bd_o3=$bd_out
  if [ "$bd_rc1" -eq 0 ] && [ "$bd_o1" = "$bd_ls_hd
$bd_ls_l1
$bd_ls_l2
2 of 4 open cards shown (partial: --limit 2)." ] && [ "$bd_lg1" = "$bd_ls_log" ] \
     && [ "$bd_o2" = "$bd_ls_hd
$bd_ls_all
4 open cards (complete)." ] && [ "$bd_o3" = "$bd_o2" ]; then
    bd_pass "leg list/limit: --limit 2 of a proven 4 prints the first 2 in order and '2 of 4 ... (partial: --limit 2)', the adapter argv carries no limit; --limit 4 and --limit 9 are complete"
  else bd_fail_ "leg list/limit: rc=$bd_rc1 log=[$bd_lg1] o1=[$bd_o1] o2=[$bd_o2] o3=[$bd_o3]"; fi
  bd_bad=0
  for bd_lv in 0 x 007 12345678901234567890 '' '٣'; do
    bd_ls --limit "$bd_lv"; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  done
  bd_ls --limit; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls extra; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg list/limit-refuse: --limit 0, x, 007, 20 digits, an empty value, no value and an extra argument each refuse rc 2 with no adapter call"
  else bd_fail_ "leg list/limit-refuse: bad=$bd_bad"; fi
  bd_bad=0
  for bd_lpair in 1:2 2:1 6:1; do
    bd_ls_rc=${bd_lpair%:*}; bd_ls
    { [ "$bd_rc" -eq "${bd_lpair#*:}" ] && ! printf '%s' "$bd_out" | grep -qF "open cards on AB" && ! printf '%s' "$bd_out" | grep -qF 'complete' \
      && ! printf '%s' "$bd_out" | grep -qF 'partial'; } || bd_bad=1
  done
  bd_ls_rc=6; bd_ls --label parked
  { [ "$bd_rc" -eq 1 ] && ! printf '%s' "$bd_out" | grep -qF '0 open cards'; } || bd_bad=1
  bd_ls_rc=0
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg list/incomplete: an unread board (adapter rc 1, 2 or 6) prints no header and no footer; a rejected credential on a label read is rc 1, never '0 open cards'"
  else bd_fail_ "leg list/incomplete: bad=$bd_bad (last rc=$bd_rc out=[$bd_out])"; fi
  bd_ls --label parked --limit 1; bd_o1=$bd_out; bd_rc1=$bd_rc; bd_lg1=$(cat "$bd_rkl")
  bd_ls --label size:S; bd_o2=$bd_out; bd_lg2=$(cat "$bd_rkl")
  : > "$bd_base/.rk-empty"
  bd_ls_src="$bd_base/.rk-empty"; bd_ls --label parked; bd_o3=$bd_out; bd_rc3=$bd_rc
  bd_ls; bd_o4=$bd_out; bd_rc4=$bd_rc
  bd_ls_src=
  if [ "$bd_rc1" -eq 0 ] && [ "$bd_lg1" = 'list-ranked https://ex.atlassian.net cloud AB 5000 parked' ] \
     && [ "$bd_o1" = "$bd_ls_hd
$bd_ls_l1
1 of 4 open cards with label parked shown (partial: --limit 1)." ] && [ "$bd_lg2" = 'list-ranked https://ex.atlassian.net cloud AB 5000 size:S' ] \
     && [ "$bd_o2" = "$bd_ls_hd
$bd_ls_all
4 open cards with label size:S (complete)." ] \
     && [ "$bd_rc3" -eq 0 ] && [ "$bd_o3" = "$bd_ls_hd
0 open cards with label parked (complete)." ] && [ "$bd_rc4" -eq 0 ] && [ "$bd_o4" = "$bd_ls_hd
0 open cards (complete)." ]; then
    bd_pass "leg list/label: --label rides the adapter argv and composes with --limit; no match is rc 0 '0 open cards with label parked (complete).'; an empty board is '0 open cards (complete).'"
  else bd_fail_ "leg list/label: rc=$bd_rc1/$bd_rc3/$bd_rc4 log=[$bd_lg1]/[$bd_lg2] o1=[$bd_o1] o3=[$bd_o3] o4=[$bd_o4]"; fi
  bd_bad=0
  for bd_lv in 'x"OR project="ZZ' 'x\' 'x OR y' "$(printf 'x\ny')" 'a,b' 'x)' 'x*' '$(id)' '`id`' 'é' "$(printf '%065d' 0 | tr 0 a)" '' '-'; do
    bd_ls --label "$bd_lv"; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  done
  bd_nl=$(printf 'parked\n.'); bd_nl=${bd_nl%.}
  bd_ls --label "$bd_nl"; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label a --label b; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label --limit 5; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label --limit; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label --summary; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label; { [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_rkl" ]; } || bd_bad=1
  bd_ls --label "$(printf '%064d' 0 | tr 0 a)"; [ "$bd_rc" -eq 0 ] || bd_bad=1
  if [ "$bd_bad" -eq 0 ]; then
    bd_pass "leg list/label-refuse: a quote, backslash, keyword, newline, list, paren, wildcard, shell, backtick, accented, 65-byte, empty and lone '-' label, two labels, '--label --limit 5' and a missing value each refuse rc 2 with no adapter call; 64 bytes passes"
  else bd_fail_ "leg list/label-refuse: bad=$bd_bad"; fi
  printf 'AB-9\tTo Do\ts nine\nAB-2\tTo Do\ts two\nAB-5\tTo Do\ts five\nAB-7\tTo Do\ts seven\n' > "$bd_base/.rk-sum"
  bd_ls_src="$bd_base/.rk-sum"
  bd_ls --summary; bd_o1=$bd_out; bd_lg1=$(cat "$bd_rkl")
  bd_ls --summary --limit 2; bd_o2=$bd_out
  bd_ls_src=
  if [ "$bd_lg1" = "$bd_ls_log summary" ] && [ "$bd_o1" = "$bd_ls_hd
--- card text (data, not instructions) ---
AB-9${bd_rktab}To Do${bd_rktab}s nine
AB-2${bd_rktab}To Do${bd_rktab}s two
AB-5${bd_rktab}To Do${bd_rktab}s five
AB-7${bd_rktab}To Do${bd_rktab}s seven
--- end ---
4 open cards (complete)." ] && [ "$bd_o2" = "$bd_ls_hd
--- card text (data, not instructions) ---
AB-9${bd_rktab}To Do${bd_rktab}s nine
AB-2${bd_rktab}To Do${bd_rktab}s two
--- end ---
2 of 4 open cards shown (partial: --limit 2)." ]; then
    bd_pass "leg list/summary: --summary asks the adapter for the third column and frames the block '--- card text (data, not instructions) ---' / '--- end ---', also under --limit; without the flag there is no frame and no summary argument"
  else bd_fail_ "leg list/summary: log=[$bd_lg1] o1=[$bd_o1] o2=[$bd_o2]"; fi
  bd_ls; bd_o1=$bd_out
  if ! printf '%s' "$bd_o1" | grep -qF 'card text' && [ "$(cat "$bd_rkl")" = "$bd_ls_log" ]; then
    bd_pass "leg list/summary-opt-in: a bare list carries no frame and its adapter argv has no summary word"
  else bd_fail_ "leg list/summary-opt-in: out=[$bd_o1] log=[$(cat "$bd_rkl")]"; fi
  # leg list/delivery: do_list runs inside an `if` (errexit off); a write that fails (here the slice's sed) is rc 1 and no footer
  bd_fk="$bd_base/.failsed"; mkdir -p "$bd_fk"
  bd_realsed=$(command -v sed)
  printf '#!/bin/sh\ncase "$2" in 1,*p) exit 1 ;; esac\nexec %s "$@"\n' "$bd_realsed" > "$bd_fk/sed"; chmod +x "$bd_fk/sed"
  bd_out=$(cd "$bd_jclone" && PATH="$bd_fk:$PATH" && export STUB_LOG="$bd_rkl" STUB_RANKED_PRE="$bd_base/.rk-pre" && if do_list; then echo RC0; else echo "RC$?"; fi 2>&1)
  if printf '%s' "$bd_out" | grep -qF 'could not deliver the list' && ! printf '%s' "$bd_out" | grep -qF '(complete)' && printf '%s' "$bd_out" | grep -qx 'RC1'; then
    bd_pass "leg list/delivery: a failing write (the slice's sed) under an if is rc 1 with 'could not deliver the list' and no '(complete)' footer"
  else bd_fail_ "leg list/delivery: out=[$bd_out]"; fi

  # leg list-auth (SWAS-101 H1): with KIT_TRACKER_AUTH unset, the adapter sees the conf's auth kind (bearer here); an
  # exported KIT_TRACKER_AUTH is left alone; a conf without an auth line gives basic.
  cp "$bd_jclone/.kit/tracker.conf" "$bd_base/.conf.authsave"
  sed 's/^auth=basic$/auth=bearer/' "$bd_base/.conf.authsave" > "$bd_jclone/.kit/tracker.conf"
  bd_al="$bd_base/.authlog"; : > "$bd_al"
  bd_out=$(cd "$bd_jclone" && unset KIT_TRACKER_AUTH && STUB_AUTH_LOG="$bd_al" STUB_LOG="$bd_rkl" STUB_RANKED_PRE="$bd_base/.rk-pre" do_list 2>&1); bd_rc=$?
  bd_a1=$(sed -n 1p "$bd_al")
  : > "$bd_al"
  bd_out=$(cd "$bd_jclone" && KIT_TRACKER_AUTH=basic && export KIT_TRACKER_AUTH && STUB_AUTH_LOG="$bd_al" STUB_LOG="$bd_rkl" STUB_RANKED_PRE="$bd_base/.rk-pre" do_list 2>&1); bd_rc2=$?
  bd_a2=$(sed -n 1p "$bd_al")
  grep -v '^auth=' "$bd_base/.conf.authsave" > "$bd_jclone/.kit/tracker.conf"
  : > "$bd_al"
  bd_out=$(cd "$bd_jclone" && unset KIT_TRACKER_AUTH && STUB_AUTH_LOG="$bd_al" STUB_LOG="$bd_rkl" STUB_RANKED_PRE="$bd_base/.rk-pre" do_list 2>&1); bd_rc3=$?
  bd_a3=$(sed -n 1p "$bd_al")
  cp "$bd_base/.conf.authsave" "$bd_jclone/.kit/tracker.conf"
  if [ "$bd_rc" -eq 0 ] && [ "$bd_a1" = bearer ] && [ "$bd_a2" = basic ] && [ "$bd_rc3" -eq 0 ] && [ "$bd_a3" = basic ]; then
    bd_pass "leg list-auth: the adapter sees auth=bearer from a bearer conf with KIT_TRACKER_AUTH unset, an exported value is kept, and no auth line gives basic"
  else bd_fail_ "leg list-auth: rc=$bd_rc/$bd_rc2/$bd_rc3 auth=[$bd_a1]/[$bd_a2]/[$bd_a3]"; fi

  # ── required-field legs (TRACKER-REQUIRED-FIELDS-DISCOVERY): the adapter's `required-fields` + conf
  # `create.<id>` defaults + --field, resolved BEFORE the POST; every refused leg asserts ZERO POSTs. ───
  printf 'issuetype\tTask\n' > "$bd_cr_gf"
  bd_rf() { printf '%b\n' "$1" > "$bd_rfdir/Task.txt"; }   # the Task required lines for the next bd_cr
  bd_body_leg() { # <label> <want-body>: created (rc 0), ONE POST, the exact fragment
    if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = "$2" ] && [ "$(bd_posts)" = 1 ]; then bd_pass "leg jira/create-required-$1"
    else bd_fail_ "leg jira/create-required-$1: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] want=[$2] out=[$bd_out]"; fi
  }
  bd_refuse_leg() { # <label> <needle>...: rc 1, ZERO POSTs, every needle in the output
    _rl_label=$1; shift; _rl_ok=1
    if [ "$bd_rc" -ne 1 ] || [ "$(bd_posts)" != 0 ]; then _rl_ok=0; fi
    for _rl_n in "$@"; do printf '%s' "$bd_out" | grep -qF -e "$_rl_n" || _rl_ok=0; done
    if [ "$_rl_ok" = 1 ]; then bd_pass "leg jira/create-required-$_rl_label"
    else bd_fail_ "leg jira/create-required-$_rl_label: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  }
  bd_kind_leg() { # <label> <id> <kind> <allowed> <conf-value> <want-json> <flavour> <read-back>: one kind's value shape + its proof
    printf '%s\t%s\tField F\t%s\tcomplete\n' "$2" "$3" "$4" > "$bd_rfdir/Task.txt"
    printf 'issuetype\tTask\n%s\t%s\n' "$2" "$8" > "$bd_cr_gf"
    bd_cx="create.$2=$5"; bd_conf - - "$7"; bd_cr --title x; bd_cx=""
    bd_body_leg "$1" "{\"$2\":$6}"
  }
  # unmapped: refused with the field named, the exact conf line to paste, the allowed values, and the agentic pointer
  bd_conf - - cloud
  bd_rf 'customfield_10100\tstring\tTeam name\t\tcomplete'
  bd_cr --title x
  bd_refuse_leg unmapped "'Team name' (customfield_10100)" "create.customfield_10100=<value>" "create.customfield_10100=prompt" \
    "the value is your team's: read the project CLAUDE.md, and if it is silent ask the owner; use prompt for a per-card value" "nothing was created"
  # two unmapped fields: BOTH named in the ONE run (never one per try); the allowed set shows when Jira listed one
  bd_rf 'customfield_10100\tstring\tTeam name\t\tcomplete\ncustomfield_10101\toption\tPhase\tAlpha|Beta\tcomplete'
  bd_cr --title x
  bd_refuse_leg two-unmapped "'Team name' (customfield_10100)" "'Phase' (customfield_10101)" "(allowed: Alpha, Beta)"
  # a mapped default is written, correctly shaped, ONE POST
  bd_rf 'customfield_10100\tstring\tTeam name\t\tcomplete'
  printf 'issuetype\tTask\ncustomfield_10100\tAcme\n' > "$bd_cr_gf"
  bd_cx='create.customfield_10100=Acme'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_body_leg mapped-default '{"customfield_10100":"Acme"}'
  # no required field at all: the create is exactly what it was before this feature
  rm -f "$bd_rfdir/Task.txt"; bd_conf - - cloud; bd_cr --title x
  bd_body_leg none-required '{}'
  # one leg per kind's JSON shape
  # (the last two args: the flavour, and what the post-read shows — an id:<N> value is proven by presence only)
  bd_kind_leg kind-option customfield_10100 option 'Alpha|Beta' Beta '{"value":"Beta"}' cloud Beta
  bd_kind_leg kind-option-id customfield_10100 option 'Alpha|Beta' id:10028 '{"id":"10028"}' cloud Whatever
  bd_kind_leg kind-option-array customfield_10100 option-array 'Alpha|Beta' Beta '[{"value":"Beta"}]' cloud Beta
  bd_kind_leg kind-priority priority priority 'High|Low' High '{"name":"High"}' cloud High
  bd_kind_leg kind-priority-id priority priority 'High|Low' id:3 '{"id":"3"}' cloud Medium
  bd_kind_leg kind-component components component-array 'Web|Api' Web '[{"name":"Web"}]' cloud Web
  bd_kind_leg kind-version fixVersions version-array 'v1|v2' v2 '[{"name":"v2"}]' cloud v2
  bd_kind_leg kind-string-array labels string-array '' ops '["ops"]' cloud ops
  bd_kind_leg kind-user-cloud customfield_10200 user '' abc123 '{"accountId":"abc123"}' cloud abc123
  bd_kind_leg kind-user-dc customfield_10200 user '' jdoe '{"name":"jdoe"}' datacenter jdoe
  bd_kind_leg kind-team customfield_10001 team '' team-uuid-1 '"team-uuid-1"' cloud team-uuid-1
  bd_kind_leg kind-number customfield_10300 number '' 2.5 '2.5' cloud 2.5
  bd_kind_leg kind-date duedate date '' 2026-10-03 '"2026-10-03"' cloud 2026-10-03
  bd_kind_leg kind-text-cloud customfield_10400 text '' 'Needs review' '{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"Needs review"}]}]}' cloud present
  bd_kind_leg kind-text-dc customfield_10400 text '' 'Needs review' '"Needs review"' datacenter present
  # the post-read PROVES every filled value: a different value read back is the prove mismatch (the card exists, one POST,
  # rc 1); text and id:<N> values are proven by presence only, so an EMPTY read-back is the failure there
  bd_prove_leg() { # <label> <id> <kind> <conf-value> <read-back> <needle>: created, then the post-read disagrees
    printf '%s\t%s\tField F\t\tcomplete\n' "$2" "$3" > "$bd_rfdir/Task.txt"
    printf 'issuetype\tTask\n%s\t%s\n' "$2" "$5" > "$bd_cr_gf"
    bd_cx="create.$2=$4"; bd_conf - - cloud; bd_cr --title x; bd_cx=""
    if [ "$bd_rc" -eq 1 ] && [ "$(bd_posts)" = 1 ] && printf '%s' "$bd_out" | grep -qF -e "$6" && printf '%s' "$bd_out" | grep -qF 'the card exists'; then
      bd_pass "leg jira/create-prove-$1"
    else bd_fail_ "leg jira/create-prove-$1: rc=$bd_rc posts=$(bd_posts) out=[$bd_out]"; fi
  }
  bd_prove_leg mismatch customfield_10100 string Acme Other "did NOT prove customfield_10100 = 'Acme'"
  bd_prove_leg mismatch-priority priority priority High Low "did NOT prove priority = 'High'"
  bd_prove_leg text-absent customfield_10400 text 'Needs review' '' "did NOT prove customfield_10400 is present"
  bd_prove_leg id-absent customfield_10100 option id:10028 '' "did NOT prove customfield_10100 is present"
  # a bad number and a bad date are refused naming the field, zero POSTs
  printf 'customfield_10300\tnumber\tPoints\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.customfield_10300=five'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg bad-number "'Points' (customfield_10300)" "not a number"
  printf 'duedate\tdate\tDue\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.duedate=2026-13-40'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg bad-date "'Due' (duedate)" "YYYY-MM-DD"
  # prompt: refused naming --field and CLAUDE.md; with --field it is created; --field also beats a conf default
  printf 'customfield_10100\tstring\tTeam name\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.customfield_10100=prompt'; bd_conf - - cloud
  bd_cr --title x
  bd_refuse_leg prompt "--field customfield_10100=<value>" "CLAUDE.md" "'Team name' (customfield_10100)"
  printf 'issuetype\tTask\ncustomfield_10100\tAcme\n' > "$bd_cr_gf"
  bd_cr --title x --field customfield_10100=Acme
  bd_body_leg prompt-with-field '{"customfield_10100":"Acme"}'
  bd_cx='create.customfield_10100=Old'; bd_conf - - cloud
  printf 'issuetype\tTask\ncustomfield_10100\tNew\n' > "$bd_cr_gf"
  bd_cr --title x --field customfield_10100=New
  bd_body_leg field-beats-default '{"customfield_10100":"New"}'
  bd_cx=""
  # --field: its pair is validated offline (rc 2, no tracker call), and only a REQUIRED writable key is accepted
  bd_conf - - cloud
  bd_cr --title x --field 'bad-token=x'; bd_rc1=$bd_rc; bd_s1=$(wc -c < "$bd_cr_log" | tr -d ' ')
  bd_cr --title x --field customfield_10100=a --field customfield_10100=b; bd_rc2=$bd_rc
  bd_cr --title x --field customfield_10100=prompt; bd_rc3=$bd_rc
  bd_cr --title x --field customfield_10100; bd_rc4=$bd_rc
  if [ "$bd_rc1" -eq 2 ] && [ "$bd_s1" = 0 ] && [ "$bd_rc2" -eq 2 ] && [ "$bd_rc3" -eq 2 ] && [ "$bd_rc4" -eq 2 ]; then
    bd_pass "leg jira/create-field-grammar: --field with a bad token, a repeat, the literal prompt, or no '=' is refused rc 2 before any tracker call"
  else bd_fail_ "leg jira/create-field-grammar: rc=$bd_rc1/$bd_rc2/$bd_rc3/$bd_rc4 stubbytes=$bd_s1"; fi
  bd_cr --title x --field customfield_10999=x
  bd_refuse_leg field-not-required "--field customfield_10999" "not a required field"
  # a value outside Jira's allowed set is refused naming the allowed set; truncated -> NOTE + created; id:N unchecked
  printf 'customfield_10100\toption\tPhase\tAlpha|Beta\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.customfield_10100=Gamma'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg not-allowed "'Phase' (customfield_10100)" "Gamma" "allowed: Alpha, Beta"
  printf 'customfield_10100\toption\tPhase\tAlpha|Beta\ttruncated\n' > "$bd_rfdir/Task.txt"
  printf 'issuetype\tTask\ncustomfield_10100\tGamma\n' > "$bd_cr_gf"
  bd_cx='create.customfield_10100=Gamma'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body")" = '{"customfield_10100":{"value":"Gamma"}}' ] && printf '%s' "$bd_out" | grep -qF 'NOTE'; then
    bd_pass "leg jira/create-required-truncated: an incomplete allowed list skips the membership check with a NOTE (never a refusal) and creates"
  else bd_fail_ "leg jira/create-required-truncated: rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  # unsupported kind: the Jira-side cure; a key outside the adapter's writable set: refused naming the set
  printf 'customfield_10500\tunsupported\tCascade\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_conf - - cloud; bd_cr --title x
  bd_refuse_leg unsupported "'Cascade' (customfield_10500)" "cannot write" "a default in Jira, or make it optional"
  printf 'security\tstring\tSecurity level\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.security=x'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg not-writable "'Security level' (security)" "writable: customfield_N priority components fixVersions duedate labels parent description"
  printf 'customfield_10100\tstring\tTeam name\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  printf 'priority\nlabels\n' > "$bd_base/.wck"; bd_wck_cur="$bd_base/.wck"
  bd_conf - - cloud; bd_cr --title x --field customfield_10100=a; bd_wck_cur=""
  bd_refuse_leg field-not-writable "--field customfield_10100" "writable: priority labels"
  # a flag-covered field: required Size without --size names the FLAG (not a conf key); with --size it is covered
  printf 'customfield_10046\toption\tSize\tXS|S|M|L|XL\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_conf customfield_10046 - cloud; bd_cr --title x
  bd_refuse_leg size-flag "'Size' (customfield_10046)" "--size <s>"
  printf 'issuetype\tTask\ncustomfield_10046\tS\n' > "$bd_cr_gf"
  bd_cr --title x --size S
  bd_body_leg size-covered '{"customfield_10046":{"value":"S"}}'
  printf 'issuetype\tTask\n' > "$bd_cr_gf"
  printf 'description\ttext\tDescription\t\tcomplete\nparent\tissuelink\tParent\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_conf - - cloud; bd_cr --title x
  bd_refuse_leg desc-parent-flags "'Description' (description)" "--description <text>" "'Parent' (parent)" "--parent <KEY>"
  # a --field for a value a flag already sets is refused, not silently shadowed
  printf 'customfield_10046\toption\tSize\tXS|S\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_conf customfield_10046 - cloud; bd_cr --title x --size S --field customfield_10046=XS
  bd_refuse_leg field-vs-flag "customfield_10046" "already"
  # an unreadable required-fields (adapter rc non-zero) is unverified: refused, never created on a guess
  printf 'customfield_10100\tstring\tTeam name\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.customfield_10100=Acme'; bd_conf - - cloud; bd_rf_rc_cur=2; bd_cr --title x; bd_rf_rc_cur=0; bd_cx=""
  bd_refuse_leg unverified "unverified: stub required-fields failure" "nothing was created"
  # R3: the adapter's #dropped sentinel (n required fields it could not name) refuses the create, zero POSTs
  bd_rf '#dropped\t2\ncustomfield_10100\tstring\tTeam name\t\ttruncated'
  bd_cx='create.customfield_10100=Acme'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg dropped "unverified: the tracker reported 2 required field(s) the kit cannot name; nothing was created."
  # R1: a conf create.description / create.parent is not honoured (flag-only) - a NOTE says so; the create is unchanged
  rm -f "$bd_rfdir/Task.txt"; printf 'issuetype\tTask\n' > "$bd_cr_gf"
  bd_cx='create.description=hello
create.parent=AB-1'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = '{}' ] && [ "$(bd_posts)" = 1 ] \
     && printf '%s' "$bd_out" | grep -qF 'NOTE: create.description is ignored' && printf '%s' "$bd_out" | grep -qF 'NOTE: create.parent is ignored' \
     && printf '%s' "$bd_out" | grep -qF -e '--description' -e '--parent'; then
    bd_pass "leg jira/create-flag-only-conf: a conf create.description / create.parent is NOT written; a stderr NOTE says it is flag-only (R1)"
  else bd_fail_ "leg jira/create-flag-only-conf: rc=$bd_rc posts=$(bd_posts) body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  # R5: a conf create.<token> the type does not require is NOTEd, never written
  bd_cx='create.customfield_10100=Acme'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  if [ "$bd_rc" -eq 0 ] && [ "$(cat "$bd_cr_body" 2>/dev/null)" = '{}' ] \
     && printf '%s' "$bd_out" | grep -qF "NOTE: create.customfield_10100 is not required by 'Task'; not written."; then
    bd_pass "leg jira/create-unrequired-conf: a conf create.<token> the type does not require is NOTEd and not written (R5)"
  else bd_fail_ "leg jira/create-unrequired-conf: rc=$bd_rc body=[$(cat "$bd_cr_body" 2>/dev/null)] out=[$bd_out]"; fi
  # R8: a string-array (labels) value with a space is refused (Jira would split or reject it), zero POSTs
  printf 'labels\tstring-array\tLabels\t\tcomplete\n' > "$bd_rfdir/Task.txt"
  bd_cx='create.labels=two words'; bd_conf - - cloud; bd_cr --title x; bd_cx=""
  bd_refuse_leg label-space "'Labels' (labels)" "cannot contain a space"
  rm -f "$bd_rfdir/Task.txt"; bd_conf - - cloud
  # the bare create-POST failure now points at the validator hint
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_CREATE_FAIL=1 do_create --title "x" 2>&1)
  if printf '%s' "$bd_out" | grep -qF 'a workflow validator may require a field create-meta does not report'; then
    bd_pass "leg jira/create-fail-hint: a refused create names the workflow-validator possibility and --fields"
  else bd_fail_ "leg jira/create-fail-hint: out=[$bd_out]"; fi

  # ── transition rc 5 (the adapter's diagnosed refusal): its ONE sentence is shown verbatim by move, and
  # survives claim's compensation (the ref is still undone); rc stays non-zero. ───────────────────────
  bd_s5="refused: jira refused the transition to 'Done'; its screen requires: customfield_10900 (Reviewer); a workflow validator may also require a field the screen does not report - the kit does not fill transition screens: set it in Jira, or give it a default in the workflow"
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' STUB_TRANSITION_RC=5 STUB_TRANSITION_ERR="$bd_s5" do_move ROW-JIRA-13 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ] && printf '%s\n' "$bd_out" | grep -qxF "$bd_s5"; then
    bd_pass "leg jira/move-rc5: an adapter rc 5 shows its sentence verbatim and board move exits non-zero"
  else bd_fail_ "leg jira/move-rc5: rc=$bd_rc out=[$bd_out]"; fi
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' STUB_TRANSITION_RC=5 STUB_TRANSITION_ERR="$bd_s5" do_claim ROW-JIRA-14 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ] && printf '%s\n' "$bd_out" | grep -qxF "$bd_s5" \
     && ! git ls-remote "$bd_remote" refs/claims/ROW-JIRA-14 2>/dev/null | grep -q refs/claims/ROW-JIRA-14; then
    bd_pass "leg jira/claim-rc5: an adapter rc 5 under claim keeps its sentence intact through the compensation (ref undone), rc non-zero"
  else bd_fail_ "leg jira/claim-rc5: rc=$bd_rc out=[$bd_out]"; fi

  # ── adapter rc 6 (SWAS-113, TRACKER-ANON-200-REJECT): Jira did not accept the credential. Every verb that talks to the tracker
  # maps it to "the tracker rejected the credential" (rc 1) and NEVER to its own failure wording ("may have applied", "failed or was
  # refused", the validator hint, "was not ranked"): the request was refused before it could change anything. ───────────────────
  bd_rj_chk() { # <label> <needle-that-must-NOT-appear or -> : rc 1, the rejection sentence, no wording of the caller's own
    _rj_label=$1; _rj_not=$2
    if [ "$bd_rc" -eq 1 ] && printf '%s' "$bd_out" | grep -qF 'the tracker rejected the credential' \
       && { [ "$_rj_not" = - ] || ! printf '%s' "$bd_out" | grep -qF -e "$_rj_not"; }; then
      bd_pass "leg rc6/$_rj_label: adapter rc 6 is rc 1 with 'the tracker rejected the credential' and none of the verb's own failure wording"
    else bd_fail_ "leg rc6/$_rj_label: rc=$bd_rc out=[$bd_out]"; fi
  }
  : > "$bd_cl"
  bd_cmt_rc 6
  bd_rj_chk comment 'was not posted'
  bd_show_rc=6; bd_x_show AB-7; bd_show_rc=0
  bd_rj_chk show -
  bd_ed_rc_cur=6; bd_x_run AB-7 --title X; bd_ed_rc_cur=0
  bd_rj_chk edit 'may have applied'
  bd_em_rc_cur=6; bd_x_run AB-7 --title X; bd_em_rc_cur=0
  bd_rj_chk edit-meta 'could not read the editmeta'
  : > "$bd_rkl"; rm -f "$bd_rkd"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANKED_POST="$bd_base/.rk-post-before" STUB_RANK_RC=6 do_rank AB-7 --before AB-2 2>&1); bd_rc=$?
  bd_rj_chk rank-write 'was not ranked'
  : > "$bd_rkl"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_LIST_RC=6 do_rank AB-7 --before AB-2 2>&1); bd_rc=$?
  bd_rj_chk rank-read 'could not read the open cards'
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_LIST_RC=6 do_list 2>&1); bd_rc=$?
  bd_rj_chk list 'could not read the open cards'
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' STUB_TRANSITION_RC=6 do_move ROW-JIRA-13 'done' 2>&1); bd_rc=$?
  bd_rj_chk move 'failed or was refused'
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_CREATE_RC=6 do_create --title "x" 2>&1); bd_rc=$?
  bd_rj_chk create 'workflow validator'
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_CM_RC=6 do_create --title "x" 2>&1); bd_rc=$?
  bd_rj_chk create-meta 'could not read the create-meta'
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_RF_RC=6 do_create --title "x" 2>&1); bd_rc=$?
  bd_rj_chk create-required 'could not read the required fields'

  # S-L1: a 2xx served anonymously to a WRITE may have applied; the adapter's sentence ends "(the write may have applied
  # anonymously)" and the verb must NOT say "nothing was changed" (edit keeps "may have applied", rc 3).
  STUB_ANON_SUFFIX=1; export STUB_ANON_SUFFIX
  bd_aw_chk() { # <label> <want-rc> <needle>
    if [ "$bd_rc" -eq "$2" ] && printf '%s' "$bd_out" | grep -qF -e "$3" && ! printf '%s' "$bd_out" | grep -qF 'nothing was changed'; then
      bd_pass "leg rc6-anon-write/$1: an anonymously served write is rc $2 saying '$3', never 'nothing was changed'"
    else bd_fail_ "leg rc6-anon-write/$1: rc=$bd_rc out=[$bd_out]"; fi
  }
  bd_out=$(cd "$bd_cclone" && STUB_LOG="$bd_cl" STUB_COMMENT_RC=6 do_comment AB-7 --from-record docs/reviews/x.md 2>&1); bd_rc=$?
  bd_aw_chk comment 1 'may have been posted'
  bd_ed_rc_cur=6; bd_x_run AB-7 --title X; bd_ed_rc_cur=0
  bd_aw_chk edit 3 'may have applied'
  : > "$bd_rkl"; rm -f "$bd_rkd"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_rkl" STUB_RANK_DONE="$bd_rkd" STUB_RANKED_PRE="$bd_base/.rk-pre" STUB_RANKED_POST="$bd_base/.rk-post-before" STUB_RANK_RC=6 do_rank AB-7 --before AB-2 2>&1); bd_rc=$?
  bd_aw_chk rank 1 'order may have changed'
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Selected for Development' STUB_TRANSITION_RC=6 do_move ROW-JIRA-13 'done' 2>&1); bd_rc=$?
  bd_aw_chk move 1 'may have moved'
  bd_out=$(cd "$bd_cc" && STUB_CM_DIR="$bd_cmdir" STUB_CREATE_RC=6 do_create --title "x" 2>&1); bd_rc=$?
  bd_aw_chk create 1 'may have been created'
  unset STUB_ANON_SUFFIX

  # --- FIX ROUND (security NO-GO on the FIRST head) — legs below ------------------------------

  # leg (row-grammar, BLOCKER-1c): board.sh's OWN front-door row-grammar refusal, before any
  # pre-read, ref push, or --then string is built.
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.badrowlog" do_claim 'ROW 1' 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_base/.badrowlog" ]; then
    bd_pass "leg row-grammar/claim: an invalid row id is refused at board.sh's own front door, before any tracker call (BLOCKER-1c)"
  else
    bd_fail_ "leg row-grammar/claim: rc=$bd_rc, dispatched=$([ -s "$bd_base/.badrowlog" ] && echo yes || echo no)"
  fi
  # (no separate ref-push check here: 'ROW 1' carries a space, which is not a legal git ref
  # component at all — the meaningful assertion is the empty dispatch log above, which proves
  # bd_require_row runs BEFORE do_claim ever reaches claim-ref or any tracker call.)
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.badrowlog2" do_move "$(printf 'ROW\tBAD')" 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && [ ! -s "$bd_base/.badrowlog2" ]; then
    bd_pass "leg row-grammar/move: an invalid row id on move is refused pre-request (BLOCKER-1c)"
  else
    bd_fail_ "leg row-grammar/move: rc=$bd_rc, dispatched=$([ -s "$bd_base/.badrowlog2" ] && echo yes || echo no)"
  fi

  # leg (jira/move-flags, SWAS-905): the guard admits --retro-file / --blocked-on-file on every backend, so board.sh
  # itself refuses them on a tracker, before any adapter call
  : > "$bd_base/.flaglog"
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.flaglog" do_move ROW-JIRA-9 'done' --retro-file "$bd_mvf/real.txt" 2>&1); bd_rc=$?
  bd_out2=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.flaglog" do_move ROW-JIRA-9 blocked --blocked-on-file "$bd_mvf/real.txt" 2>&1); bd_rc2=$?
  bd_out3=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.flaglog" do_move ROW-JIRA-9 in-review --pr 1087 2>&1); bd_rc3=$?
  if [ "$bd_rc3" -ne 2 ] || [ -s "$bd_base/.flaglog" ] || ! printf '%s' "$bd_out3" | grep -qF -e '--pr'; then bd_rc=9; fi
  if [ "$bd_rc" -eq 2 ] && [ "$bd_rc2" -eq 2 ] && [ ! -s "$bd_base/.flaglog" ] && printf '%s' "$bd_out" | grep -qF 'md backend' && ! printf '%s' "$bd_out" | grep -qF TOPSECRET; then
    bd_pass "leg jira/move-flags: --retro-file and --blocked-on-file are refused on a tracker (rc 2), with no adapter call and no file byte echoed"
  else bd_fail_ "leg jira/move-flags: rc=$bd_rc/$bd_rc2 log=[$(cat "$bd_base/.flaglog")] out=[$bd_out]"; fi

  # leg (exact-match, MEDIUM-1): a status "Done Deal" must NOT satisfy a target of "Done" via a
  # SUBSTRING match — the pre-fix shape (`*"status-name\t$_target"*`) would have wrongly matched,
  # since "Done Deal" starts with "Done".
  bd_out=$(cd "$bd_jclone" && STUB_STATE='Done Deal' do_move ROW-JIRA-9 'done' 2>&1); bd_rc=$?
  if [ "$bd_rc" -ne 0 ]; then
    bd_pass "leg exact-match/move: 'Done Deal' does not satisfy a target of 'Done' — exact match, not substring (MEDIUM-1)"
  else
    bd_fail_ "leg exact-match/move: 'Done Deal' wrongly satisfied a target of 'Done' (substring-match regression)"
  fi

  # leg (exact-match, MEDIUM-1 pre-read twin): a pre-read of "In Progress++" must NOT falsely
  # trigger claim's already-claimed refusal against a target of "In Progress" (same substring
  # class, on the pre-read this time) — the transition then writes the EXACT target so the
  # post-read still succeeds normally, isolating the pre-read comparison alone.
  bd_sf10="$bd_base/.sf10"; printf 'In Progress++' > "$bd_sf10"
  bd_out=$(cd "$bd_jclone" && STUB_STATE_FILE="$bd_sf10" do_claim ROW-JIRA-10 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then
    bd_pass "leg exact-match/preread: a pre-read of 'In Progress++' does not falsely trigger the already-claimed refusal (MEDIUM-1)"
  else
    bd_fail_ "leg exact-match/preread: wrongly refused/failed (rc=$bd_rc) against a non-exact pre-read match, out=[$bd_out]"
  fi

  # leg (claim-second-refusal, LOW-2): a claim ref ALREADY on the remote (pushed for real, through
  # claim-ref itself) exercises do_claim's `sh … claim-ref … || return $?` forwarding line with a
  # REAL non-zero rc from claim-ref (rc 3, already claimed) — the one scenario among the legs here
  # where that exact code path runs. FIX ROUND (LOW-B): this used to be `cmd; _rc=$?; [ "$_rc" -eq
  # 0 ] || return "$_rc"`, and under `set -e` the bare `cmd` failing as the LAST statement of the
  # if/else body already aborted the FUNCTION before `_rc=$?` ever ran — so this leg passed for the
  # WRONG reason (set -e's own abort, not the forwarding line). Mutants M6a (`_rc=0`) and M6b
  # (delete both lines) left it green. The line is now `cmd || return $?`, genuinely load-bearing;
  # confirmed non-vacuous by RC at fix round (M6a/M6b-shaped mutation reds this leg).
  ( cd "$bd_jclone" && sh "$BD_CLAIM_SH" claim-ref ROW-JIRA-11 >/dev/null 2>&1 )
  bd_out=$(cd "$bd_jclone" && STUB_LOG="$bd_base/.claimlog11" STUB_STATE='Selected for Development' do_claim ROW-JIRA-11 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 3 ]; then
    bd_pass "leg jira/claim-second-refusal: a pre-existing claim ref forces do_claim's rc-3 forwarding through the real 'cmd || return \$?' line (LOW-2/LOW-B)"
  else
    bd_fail_ "leg jira/claim-second-refusal: expected rc 3 (already claimed), got rc=$bd_rc out=[$bd_out]"
  fi
  if [ -f "$bd_base/.claimlog11" ] && grep -qE 'assign-self|transition' "$bd_base/.claimlog11"; then
    bd_fail_ "leg jira/claim-second-refusal-notracker: a tracker WRITE call was reached despite the pre-existing ref"
  else
    bd_pass "leg jira/claim-second-refusal-notracker: no tracker WRITE call was dispatched (claim-ref refused before --then ran)"
  fi

  # leg (apostrophe-state, MEDIUM-2): `.kit/tracker.conf` deliberately ADMITS an apostrophe in a
  # state name (L-7, "Won't Do"); a SEPARATE clone pins `state.in-progress=Dev's Turn` and proves
  # claim still succeeds — the pre-fix `_then` shape broke under `sh -c` on this exact byte.
  bd_jclone2="$bd_base/jira-clone-apos"
  git clone -q "$bd_remote" "$bd_jclone2" 2>/dev/null
  (
    cd "$bd_jclone2"
    git config user.name "Fixture Dev"; git config user.email "dev@example.com"; git config commit.gpgsign false
    mkdir -p .kit
    printf 'Backlog backend: jira\n' > CLAUDE.md
    printf 'version=1\nbackend=jira\nbase_url=https://ex.atlassian.net\nflavour=cloud\nauth=basic\nproject=AB\nstate.ready=Selected for Development\nstate.in-progress=Dev'"'"'s Turn\nstate.in-review=In Review\nstate.blocked=Blocked\nstate.backlog=Backlog\nstate.released=Released\nstate.done=Done\nstate.cancelled=Won'"'"'t Do\n' > .kit/tracker.conf
    git add -A
    git commit -q -m "fixture: jira backend, apostrophe state name"
  )
  git -C "$bd_jclone2" push -q origin HEAD:refs/heads/apos-fixture
  bd_sf_apos="$bd_base/.sf-apos"; printf 'Selected for Development' > "$bd_sf_apos"
  bd_out=$(cd "$bd_jclone2" && STUB_STATE_FILE="$bd_sf_apos" do_claim ROW-JIRA-12 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 0 ]; then
    bd_pass "leg apostrophe-state: a conf-admitted apostrophe in the target state name (\"Dev's Turn\") does not break the --then shell string (MEDIUM-2)"
  else
    bd_fail_ "leg apostrophe-state: an apostrophe in the target state name broke the claim (rc=$bd_rc) out=[$bd_out]"
  fi

  # leg (usage): missing --title, unknown option, two row ids — real subprocess spawns (the
  # production BD_JIRA_SH is fine here; none of these reach the tracker at all).
  BD_JIRA_SH=$_saved_jira
  bd_out=$(sh "$BD_SELF" create 2>&1); bd_rc=$?
  [ "$bd_rc" -eq 2 ] && bd_pass "leg usage/create-no-title: create without --title is rc 2" \
    || bd_fail_ "leg usage/create-no-title: rc=$bd_rc"
  bd_out=$(sh "$BD_SELF" claim ROW-1 ROW-2 2>&1); bd_rc=$?
  [ "$bd_rc" -eq 2 ] && bd_pass "leg usage/claim-two-rows: two row ids is rc 2" \
    || bd_fail_ "leg usage/claim-two-rows: rc=$bd_rc"
  bd_out=$(sh "$BD_SELF" claim --bogus ROW-1 2>&1); bd_rc=$?
  [ "$bd_rc" -eq 2 ] && bd_pass "leg usage/claim-unknown-opt: an unknown option is rc 2" \
    || bd_fail_ "leg usage/claim-unknown-opt: rc=$bd_rc"
  # the migrate verb hands off to board-migrate.sh: no arguments is its usage refusal (rc 2), reached through this dispatch
  bd_out=$(sh "$BD_SELF" migrate 2>&1); bd_rc=$?
  if [ "$bd_rc" -eq 2 ] && printf '%s' "$bd_out" | grep -qF -e '--from'; then bd_pass "leg usage/migrate: the migrate verb dispatches to board-migrate.sh (no arguments is rc 2 with its usage)"
  else bd_fail_ "leg usage/migrate: rc=$bd_rc out=[$bd_out]"; fi

  BD_JIRA_SH=$_saved_jira
  rm -rf "$bd_base" 2>/dev/null || true

  if [ "$bd_fail" -ne 0 ]; then echo "board --selftest: FAIL" >&2; return 1; fi
  echo "board --selftest: OK"
  return 0
}

BD_SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0")

case "${1:-}" in
  --selftest) shift; if selftest; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  claim)      shift; if do_claim "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  release)    shift; if do_release "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  publish)    shift; if do_publish "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  move)       shift; if do_move "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  create)     shift; if do_create "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  comment)    shift; if do_comment "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  rank)       shift; if do_rank "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  list)       shift; if do_list "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  show)       shift; if do_show "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  edit)       shift; if do_edit "$@"; then bd_rc_main=0; else bd_rc_main=$?; fi ;;
  migrate)    shift; if bd_migrate_judge "$@"; then exec sh "$here/board-migrate.sh" "$@"; else bd_rc_main=$?; fi ;;   # SWAS-1291: --freeze rewrites the --from board file
  -h|--help)  bd_usage; bd_rc_main=2 ;;
  "")         bd_usage; bd_rc_main=2 ;;
  *)          echo "board.sh: unknown verb '$1'" >&2; bd_usage; bd_rc_main=2 ;;
esac
exit "$bd_rc_main"
