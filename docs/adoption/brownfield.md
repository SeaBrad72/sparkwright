# Brownfield Adoption — Bringing the Kit into an Existing Repo

Greenfield adoption (starting a new repo *from* the kit) is covered by `../../START-HERE.md`. This guide is for **brownfield**: layering the kit onto an existing repo that already has code, history, and possibly its own `.claude/`.

**Not your repo?** Adoption is for repos whose team consents. For a team repo you do not own, use contributor mode instead: no kit file is committed to the repo, and nothing is pushed but your own branches. The workflow for one ticket is in `contributor-mode-workflow.md`; the guard guide is `contributor-mode.md` once it is present.

## ⚠️ Read this first — the risk

The kit's runtime **guard floor** — enforced on **every** harness — is the **`pre-push` hook + the `kit-guard` CLI + the `agent-boundary` gate** (the `command-guard` *floor* in `../operations/harness-adapters.md`). On **Claude Code** (the reference harness) that floor is augmented by an inline **`PreToolUse` guard** (`.claude/hooks/guard.sh`, registered in `.claude/settings.json`) that intercepts destructive/irreversible actions *before* they run (`../../DEVELOPMENT-PROCESS.md` §13). **The inline `PreToolUse` interception is a Claude-native *bonus*, not the floor** — other `AGENTS.md`-aware harnesses get the floor (pre-push + `kit-guard` CLI + `agent-boundary`), not the inline guard (`../operations/harness-enforcement-evidence.md`).

Brownfield **inverts the kit's risk gradient.** A greenfield repo starts empty and safe; a legacy repo already has `.env` files, cloud credentials, and kube contexts wired up. If you adopt the kit's *process* but skip wiring your harness's guard floor — the `pre-push` hook on any harness, plus the `.claude/` **merge** that registers the `PreToolUse` guard on Claude Code — you get **agents operating on a live system with real production reach and no runtime protection**, while believing you have the kit's safety. That is worse than not adopting the kit.

**Before any agent runs in this repo, verify your harness's guard floor is live.** On **Claude Code**, certify the `PreToolUse` guard (and the `pre-push` rung):

```sh
sh conformance/guard-wired.sh
```

It must print `guard-wired: OK`. If it FAILs, look at the wording: `guard-wired: FAIL — the runtime guard is NOT active; agents would run unprotected` means the merge below is genuinely broken — fix it. `guard-wired: FAIL — a guard rung is not wired` means only the SECOND rung (the installed `.git/hooks/pre-push` git hook, §2 step 5 below) is missing or stale — **expected at this point, before you've done §5**, not evidence the merge itself failed. (The Inception gate, `conformance/inception-done.sh`, also enforces this.)

**On any other `AGENTS.md`-aware harness** the inline `PreToolUse` bonus does not exist — wire and verify the **floor** instead: the `.git/hooks/pre-push` hook (§2 step 5), the shipped `kit-guard` CLI, and the caller-agnostic `agent-boundary` gate (server-side at merge). See `../operations/harness-adapters.md` (the `command-guard` dimension) for the per-harness floor and its verifiers, and `../operations/harness-enforcement-evidence.md` for what has been exercised end-to-end (e.g. the floor-verified `codex` adapter, whose emitted `pre-push` hook refused a real push-to-main with no Claude assistance).

## When to use this guide

- **Greenfield** (new/empty repo): start from the kit, run `sh scripts/incept.sh --agent-login <the agent's login>`. Use `../../START-HERE.md`. Do not re-run `incept` over a directory that already held another trial or stack: it refuses on a different `kit-base` (see `../operations/kit-base.md`, "foreign base"). Use a fresh directory, or `kit-update --from` to move to a newer kit.
- **Brownfield** (existing repo with code): follow this guide. You **copy the kit in** and **merge** `.claude/` rather than starting from the kit.
- **A team repo you do not own** (the team has not agreed to adopt the kit): do not follow this guide. Use `contributor-mode-workflow.md`.

## 1. Copy the kit in

**Copy the entire `adopter-export.sh` output tree into your repo root, then rename the shipped `CLAUDE.md` → `ENGINEERING-PRINCIPLES.md`.** That one instruction is the durable form. The export tree is what a greenfield adopter starts *from*, less the starter app `incept` would copy in (`--brownfield` leaves it out); copying it whole cannot fall behind as the kit grows new top-level trees. An enumerated "copy these directories" list is what silently drifted out of date and dead-ended real adopters partway through Inception (missing `adapters/`, `hooks/`, `agents/`, `.kit/`, `AGENTS.md`, and the `.claude/` guard-core), so this guide names no such manifest to maintain.

Obtain the tree with `sh scripts/adopter-export.sh <dest> --profile <stack> --brownfield <your-repo>` (it honors `export-ignore`, so it already excludes maintainer-only scratch). `--brownfield` leaves out the starter app and tests that `incept` copies into a new project, so your own linter and test runner do not pick them up. `--profile` leaves out the other stacks. `--brownfield` needs `--profile`. `--brownfield` also leaves out the kit's README, contributing guide and code of conduct where your repository has its own, and it leaves out the kit's security policy where yours is `SECURITY.md` in any letter case (a name in another case, such as `security.md`, must be renamed to `SECURITY.md` for the disclosure check to find it). Where your repository has its own licence, the kit's is kept as `LICENSE-SPARKWRIGHT`. On macOS a plain copy would otherwise overwrite your `readme.md` with the kit's `README.md`, because that filesystem ignores letter case. `.gitignore` and `.gitattributes` are still merged by hand. `<dest>` must be a directory outside your repo (the export refuses a destination inside the repository you name), so build the tree beside your project and copy it in from there. Then copy `<dest>/.` into your repo root — **adapt, don't blindly overwrite** your own files. What the tree contains, for orientation only (**examples, not an exhaustive manifest**): the governing docs (`DEVELOPMENT-PROCESS.md`, `DEVELOPMENT-STANDARDS.md`, `MAINTAINING.md`, and the principles doc shipped as `CLAUDE.md`); `profiles/`, `conformance/`, `templates/`, `docs/`, `scripts/`; the runtime + orchestration trees `adapters/`, `agents/`, `hooks/`, `.kit/`, `AGENTS.md`; and `.claude/` (guard + settings + role files).

- **Rename the principles doc.** The export ships it as `CLAUDE.md`; **copy it in and rename it to `ENGINEERING-PRINCIPLES.md` yourself** (the rename only happens automatically in greenfield `incept`, which you don't run here) so it doesn't collide with your project's own root `CLAUDE.md`.
- **`.claude/` is a MERGE, never a blind overwrite** if your repo already has one — see the next section. (A repo with no `.claude/` simply receives the tree's copy, guard-core and all.)
- **CI pipeline.** The export intentionally does **not** carry a `ci.yml` (it is maintainer-only, `export-ignore`d), so add `.github/workflows/ci.yml` from your chosen `profiles/<stack>/ci.yml` and **merge** it with any existing CI; don't drop your pipeline. *(If you run `incept` in a populated repo, it **preserves** an existing `ci.yml`/CODEOWNERS — it warns and skips rather than overwriting — but you must still merge the profile's gate-ids into your pipeline by hand.)*

  **Merge the conformance aggregate step into your preserved pipeline.** Because `incept` never wrote its own pipeline over yours, your CI carries no origin marker, so `conformance/verify-enforced-wired.sh` classifies it **ADOPTER-OWNED** and returns **N/A-with-remedy** (a disclosed, unmet merge obligation — never a false failure). To actually enforce the battery, paste the profile's aggregate step — the exact YAML the N/A verdict prints — as the **first** blocking step of your CI job (it is POSIX `sh`, no toolchain, so it fails fast; `[doc]` failures exit 0 by design). On **GitHub Actions**:

  ```yaml
        - name: Conformance aggregate (required — DEVELOPMENT-STANDARDS.md §14)
          run: sh conformance/verify.sh --require
  ```

  On **GitLab CI**, add it as an early job (`profiles/<stack>/ci.gitlab-ci.yml` is the reference):

  ```yaml
        conformance-aggregate:
          stage: verify
          needs: []
          script: [sh conformance/verify.sh --require]
  ```

  **Once the step is in, `verify-enforced-wired.sh` may also print a `CI-DRIFT:` notice.** It means your pipeline lacks a kit-owned CI capability the stack profile carries (today: `changed-listing`, the changed-path listing that lets an app-only pull request skip the kit's own selftests; without it every PR runs the full battery, which is safe but slow). The notice is about a GitHub pipeline (the GitLab profile carries no listing, so a GitLab pipeline gets no notice). For an adopter-owned pipeline the notice is **disclosure only (exit 0, never a failure)**: it prints the profile lines to adopt (between `# >>> kit:owned changed-listing` and `# <<< kit:owned changed-listing` in `profiles/<stack>/ci.yml`). The check is line-based: it accepts a `verify.sh --require --changed <arg>` line whose variable is assigned elsewhere (or is a runner path such as `$RUNNER_TEMP/list`), but a wrapper script or a `\`-continued invocation reads as lacking. To keep the full battery on every PR instead (or to silence a wrapper's false notice), add the line `# kit-ci-decline: changed-listing` to your pipeline; the decline silences only this notice, never the aggregate check above.

  **If you choose the manifest block instead (an opt-in; the shipped profiles do not use it).** The block is a different version of that same aggregate step. It still lists the changed files, but it also passes `--kit-selftests-by-manifest`, so the kit checks your tree against the digests in `conformance/kit-release.sha256` and skips the kit selftests that the release proved and whose input files are unchanged. An app-only pull request skips them all; a pull request that changes a kit file runs the selftests that read that file, and every row the release did not prove. **Only three texts change, and the rest of your pipeline, the whole listing step included, stays as it is.** Start from the profile's changed-listing block (the one the paragraph above describes; the plain aggregate step has nothing to replace). Replace each "old" line below with its "new" line, byte for byte after the line's leading spaces, keeping your file's own indentation (a new line inside the listing step's `run: |` block stays at that block's indentation) (the same lines are the constant `_KST_MAN_BLOCK` in `conformance/verify-enforced-wired.sh`; the old lines are those of a shipped profile, for example `profiles/typescript-node/ci.yml`).

  1. The clear step's `run:` (the step named "Clear the changed-path listing ..."). Old:

     ```yaml
           run: echo "KIT_CHANGED=" >> "$GITHUB_ENV"
     ```

     New:

     ```yaml
           run: |
             echo "KIT_CHANGED=" >> "$GITHUB_ENV"
             echo "KIT_FIRST_PUSH=" >> "$GITHUB_ENV"
     ```

  2. One line in the listing step's script, the line that ends a run on the all-zero "before" of a first push. Old:

     ```sh
     case "$base" in *[!0]*|'') : ;; *) exit 0 ;; esac
     ```

     New:

     ```sh
     case "$base" in *[!0]*|'') : ;; *) [ "$GITHUB_EVENT_NAME" != push ] || echo "KIT_FIRST_PUSH=1" >> "$GITHUB_ENV"; exit 0 ;; esac
     ```

  3. The aggregate step's verify line (keep its `env:` as it is). Old:

     ```yaml
           run: sh conformance/verify.sh --require --kit-selftests-on-change ${KIT_CHANGED:+--changed "$KIT_CHANGED" --summary-file "$GITHUB_STEP_SUMMARY"}
     ```

     New:

     ```yaml
           run: sh conformance/verify.sh --require --kit-selftests-by-manifest --event "$GITHUB_EVENT_NAME" ${KIT_FIRST_PUSH:+--first-push} ${KIT_CHANGED:+--changed "$KIT_CHANGED" --summary-file "$GITHUB_STEP_SUMMARY"}
     ```

  Your live run accepts either block through the aggregate and drift checks. The kit's own CI pins the block's text, and nothing checks that your copy matches it, so compare your three lines with the ones above. Two things to know before you choose it. First, its speed was measured and it missed two of its four targets on GitHub's hosted runner: an adoption pull request's verify step took 1120 s against a 15-minute target, and the first push's did not finish within its 1800 s bound (the figures are in `START-HERE.md`), which is why the profiles still use the changed-path rule. Second, every run the manifest decides prints a notice naming the kit version and the manifest's sha256; a reviewer uses that notice as set out next. (An app-only pull request prints the on-change notice instead, which names no version.)

  **How a reviewer checks a skip.** The mode trusts the pull request's own files, `verify.sh` included. So a pull request can skip any kit selftest and print any notice. Before approving any pull request whose diff touches the manifest, `.kit-source`, or a file the manifest lists (a kit update included), check three things at the pull request's head, in this order:

  1. The version is the release you independently expect (the kit update you asked for), not a value read from the notice, and not older than your tree's base.
  2. The head's own manifest body equals that release's. Run `tail -n +2 conformance/kit-release.sha256 | shasum -a 256` on the head's copy; run the same command on `conformance/kit-release.sha256` at the release tag in the public repository (not only the text on the release page); the two results must be equal. Do this before step 3, because until it passes the manifest's paths are the pull request's own choice.
  3. Every listed file matches the manifest. Run `tail -n +2 conformance/kit-release.sha256 | shasum -a 256 -c` at the head and see every line OK.

  If the file that does not match is `verify.sh`, the map or another file every row depends on, nothing the notice says about that run can be trusted, and no skip in it counts. This binds only if your default branch requires a review.

If your repo has its own root `CLAUDE.md`, keep it as your *project* `CLAUDE.md` and bring the kit's principles in as `ENGINEERING-PRINCIPLES.md` (the name the kit uses post-Inception).

## 2. The `.claude/` MERGE policy (do-no-harm core)

If your repo already has a `.claude/`, **do not overwrite it.** Keep your hooks and settings; **add** the kit's guard.

**First option: let the kit compose the merge as a patch you read and apply.** Commit the kit copy-in from section 1 first: the verb refuses a file it would patch that has uncommitted changes. Then, from a kit export or checkout, run this against your repository (the target is only read):

```sh
sh scripts/sparkwright adopt <target-repo> --out <patch-file> --team team
```

`adopt` takes `--team team` with `--agent-login` and `--approver`; `--team solo` and `--one-account` are refused, and you declare the fallback afterwards with `sh scripts/sparkwright one-account --agent-login <your login>` at a terminal. **Team** is the first-class shape: one human approver or several, with the agent on its own forge account. **Solo** is the one-account fallback, below the minimum: one forge account works the repository, branch protection can run at zero required approvals, and the kit's solo GO check stands in for the reviewer (a GO that is self-asserted). Pick `team` for one human approver or several, or the repository would get weaker governance than you meant. The flags `--agent-login` and `--approver` ship; a `doctor --as agent` step in the PR body is (not yet shipped: SWAS-1084 PR 6). The other flags are `--backlog md|github|jira|ado|linear|gitlab` (default `md`), `--existing` (Jira only), `--ci github|gitlab`, `--stack`, `--owner @handle`, `--name`, `--db`, `--tracker-url` and `--tracker-project`; each value is checked before any work. **`--guard-only` gives the guard-and-entry-contract patch alone, exactly what `adopt <repo> --out <p>` gave before; that call now asks for `--team`.**

It writes one file, `<patch-file>`, outside your repository (mode 600, never overwriting), and changes nothing in your repo. The patch opens with a summary of every area it proposes, then the diffs. Besides the guard files and entry contract below, it proposes the files `incept` stamps in a greenfield repository, each **only when your repository does not already have it** (your own files are listed as kept and never touched): `REQUIRED-CHECKS.md`; an empty `WAIVER-REGISTER.md`; under a Jira backend `.kit/tracker.conf` and `JIRA-SETUP.md`; the five kit workflows; a `ci.yml` fitted to your repository (the secret scan first, `npm install` when you have no lockfile, and only the scripts your `package.json` has, with a disposition line in a new `conformance/gate-dispositions.txt` for each check that does not apply); an inert `CODEOWNERS`; and, with `--agent-login`, a team `.kit/dials.conf` (and one APPROVER line per `--approver`). The waiver rows the kit proposes are in the summary notes, never in the register: a person writes them. When your `package.json` has a lint or test command that reads the whole tree, the summary notes (and the terminal report) name it, list the folders that hold only the kit's files, and give an example of how to keep the kit's folders out for that tool; `adopt` never changes `package.json`, so adding the line is yours. **Applying the patch is how you accept every proposal.** Under `--backlog jira` the branch-protection self-check is skipped, and the summary lists it as owed: you fill the `Backlog backend` line in `CLAUDE.md`, and `conformance/branch-protection.sh --declared-only` judges it at your first pull request. The patch carries the two guard scripts, your `.claude/settings.json` with the guard hook and the three `Edit` denies added (every other key and hook of yours is kept; a guard entry shared with your own hook is moved to its own element, so your hook's matcher never widens), and the two `.gitignore` lines of step 3. Before it writes the patch it applies it to a temp copy and checks the result with `guard-wired.sh --rung1-only`. It needs jq 1.7 or later, and the target must be the repository root. It refuses, writing nothing, on a symlinked path, a tracked path with uncommitted changes, a `settings.json` that is not strict JSON, or a guard script that differs from the kit's (add `--replace-guard` to put the kit's copy in the patch). Run again on an adopted repository, it writes no file and says so. Then you:

1. Read the patch.
2. At your repository root, `git apply <patch-file>`.
3. `sh conformance/guard-wired.sh`.
4. Install the pre-push hook (step 5 below), which stays a human act.

If the patch carries your `settings.json`, it holds your settings values: read it yourself, and do not have an agent read it.

**The hand steps below are the fallback** when you cannot run the verb, and the reference for what the patch does:

1. Copy **both** `.claude/hooks/guard.sh` **and** `.claude/hooks/guard-core.sh` into your `.claude/hooks/` (keep your existing hooks), then `chmod +x .claude/hooks/guard.sh .claude/hooks/guard-core.sh`. **Both are required:** the runtime guard and the pre-push hook (§3) both *source* `guard-core.sh`, and the hook is **fail-closed** — an installed hook whose core is missing **refuses every push** rather than fail open. Copying `guard.sh` alone leaves the core dependency unmet. *(A whole-tree §1 copy into a repo with no prior `.claude/` already brought both; this step is the merge path for a repo that already has its own `.claude/` you must not overwrite.)*
2. In your `.claude/settings.json`, **add** the kit's PreToolUse guard hook. **JSON has no duplicate keys** — how you add it depends on what's already there:

   **If your `settings.json` has no `hooks` key:** add the whole block.

   ```json
   "hooks": {
     "PreToolUse": [
       {
         "matcher": "Bash|Write|Edit|NotebookEdit|mcp__.*",
         "hooks": [
           { "type": "command", "command": "[ -r \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\" ] && sh \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\" || { rc=$?; [ \"$rc\" = 2 ] || printf '%s\\n' \"agent-guard: the guard hook did not return a decision (rc $rc) - blocked; stop and tell the human (usual cause: the session was not started in the repository root; see docs/operations/runtime-guards.md, Is the guard loaded?)\" >&2; exit 2; }" }
         ]
       }
     ]
   }
   ```

   **If `hooks.PreToolUse` already exists:** do **not** paste a second `hooks` block (that makes invalid duplicate-key JSON and your guard or your existing hooks may silently vanish). Add only this **array element** as a new entry inside your existing `PreToolUse` list (it is a fragment, not a whole file — don't paste the surrounding `//` line):

   ```jsonc
   // ↓ add this object as an element of your existing "PreToolUse": [ ... ] array
   {
     "matcher": "Bash|Write|Edit|NotebookEdit|mcp__.*",
     "hooks": [
       { "type": "command", "command": "[ -r \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\" ] && sh \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\" || { rc=$?; [ \"$rc\" = 2 ] || printf '%s\\n' \"agent-guard: the guard hook did not return a decision (rc $rc) - blocked; stop and tell the human (usual cause: the session was not started in the repository root; see docs/operations/runtime-guards.md, Is the guard loaded?)\" >&2; exit 2; }" }
     ]
   }
   ```

   After editing, confirm the file is valid JSON (e.g. `python3 -m json.tool .claude/settings.json >/dev/null && echo valid`).

3. Leave `.claude/settings.local.json` alone — it is **gitignored** (personal, per-developer). Do not copy the kit's over yours. **Add `.claude/settings.local.json` to your repo's `.gitignore`** if it isn't already — the kit's own `.gitignore` has the line, but your existing repo's won't, and the personal overrides must never be committed.

   **Add `.kit-run/` to your `.gitignore` in the same edit.** Same reason, different file: the kit's own `.gitignore` has the line and your existing repo's won't, and `incept` — which would have added it for you — is exactly the step a brownfield adoption skips. `.kit-run/` is the local run directory holding the guard's **deny log** (`guard-denials.ndjson`). The deny log records the offending *segment* of each refused command, redacted for common secret shapes but **not guaranteed clean**, so committing it would publish command residue from every session. It is also append-only and unbounded — see `docs/operations/runtime-guards.md` §Over-deny, "Reading the deny log".
4. **Gate — do not start a Claude Code session in this repo until this prints `guard-wired: OK`:**

   ```sh
   sh conformance/guard-wired.sh
   ```

   **Expected at this point in the walk:** if you have not yet done step 5 below, this will RED on
   the SECOND rung (`guard-wired: FAIL — a guard rung is not wired`) even when the `PreToolUse`
   merge you just did is correct — the installed `.git/hooks/pre-push` git hook doesn't exist yet.
   That is not the merge failing; it is step 5's own gate. If instead you see `guard-wired: FAIL —
   the runtime guard is NOT active`, the `.claude/` merge itself needs fixing before you continue.

> The kit composes this merge as a patch (`sparkwright adopt`, above); it never applies it. A merge bug could clobber exactly the hooks we're protecting, so the verb edits only the named entries, checks its own patch on a temp copy, and the person reads and applies the patch; `guard-wired.sh` verifies the result.

5. **Make the pre-push git hook live — a HUMAN step.** `guard-wired.sh` certifies **both** rungs — the `PreToolUse` `guard.sh` rung **and** the live pre-push git hook (present, executable, core-resolvable, and FRESH — byte-identical to `hooks/pre-push` as committed at HEAD; a foreign/chained hook without the kit marker is preserved unjudged); a stale, dirty or absent kit hook turns `guard-wired: OK` RED. The rung leg only runs on an incepted/kit-source tree, outside CI — on a fresh export or a CI runner it N/As, disclosed, never silently. Git's default hooks directory is **not** version-controlled, so the whole-tree §1 copy brought `hooks/pre-push` (the source) but nothing yet runs it. Make it live yourself:

   There are **two** ways to install it, and both satisfy every gate. Pick one.

   **(a) Recommended where it applies — point git at the tracked `hooks/` directory. One keystroke, forever:**

   ```sh
   git config core.hooksPath hooks
   ```

   `hooks/pre-push` then **is** the live hook: no copy exists, so nothing can go stale and no future kit release makes you re-copy anything. **Only do this if BOTH are true** — check before you type it:

   ```sh
   git config --get core.hooksPath          # must print NOTHING (unset)
   ls -d .husky .lefthook .githooks .pre-commit-config.yaml 2>/dev/null   # must find NOTHING (no hook manager owns your hooks)
   ls "$(git rev-parse --git-path hooks)" | grep -v '\.sample$'   # must show no EXECUTABLE hook other than pre-push (works in a linked worktree too)
   ```

   If either check finds something, **use (b)** — this setting is single-valued and repointing it would silently take your hook manager's hooks out of service.

   Four things to know before you choose it:
   - **`hooks/` is your live hooks directory now.** Any future file landing there with a git-hook name (`pre-commit`, `commit-msg`, …) goes live on the matching git operation. Treat `hooks/` as control-plane and review it like one — the kit's guard denies agent writes there **at the front door, with one measured residual** (a write naming only the basename after a `cd` into the directory is not recognised; not covered, and asserted as a disclosed ALLOW in `conformance/agent-autonomy.sh`).
   - **A dirty `hooks/pre-push` is live code.** In this mode `guard-wired.sh` REDs when your working-tree hook differs from `HEAD:hooks/pre-push` — **before** it looks for the kit's marker, so deleting the marker line does not buy a "foreign hook, not ours to judge" pass — because what git runs on push would then be code no PR diff shows. The remedy is `git restore -- hooks/pre-push` or a commit — never a copy. That check runs at ceremony time (adoption, `kit-update`, the gates), not on every push: it is detection, not a continuous alarm.
   - **The live hook follows your checkout.** An old branch runs that branch's hook. That is self-consistent (the hook matches the tree it guards) but it differs from the copy model, where the installed version is pinned until you refresh it.
   - **Checking out someone else's branch runs that branch's `hooks/*`.** `post-checkout` runs at checkout time; `pre-commit` and `pre-push` run on your next commit or push. Linked worktrees share the setting. So review an untrusted PR in a separate clone that does not carry the setting.

   **(b) Otherwise — copy the hook into place (the original install; unchanged):**

   ```sh
   cp hooks/pre-push .git/hooks/pre-push && chmod +x .git/hooks/pre-push
   ```

   In this mode the copy is yours to keep fresh: whenever `hooks/pre-push` moves upstream, re-run the `cp` (`kit-update.sh` prints a HOOK REFRESH reminder when the file changed). `kit-update.sh` leads with (a) when its two checks hold, and reports a stale copy on every run, even when the release did not touch the hook.

   **Either way this is human-only, by design.** An agent seat **cannot** perform it: `git config core.hooksPath` in any spelling is guard-denied, shell copy/`chmod`/move on hook paths are guard-denied, and the agent's file-write tool cannot set mode `755`, so a hook an agent installs is non-executable and **silently ignored by git**.

   **Both modes satisfy the Inception gate.** `inception-done.sh` asks git which hook is *live* rather than assuming a path, so an installed copy and tracked-hooks mode both pass. A `core.hooksPath` pointing at some **other** directory is neither mode: the gate falls back to the default path and still fails there.

6. **The hook's four enforcement dials — you ship OBSERVE, and opt in when you're ready.** The installed hook has four legs that can refuse a push: the **entry declaration** (`KIT_PUSH_DECL` — the pushed head must carry a valid `Kit-*` trailer block), the **design GO** (`KIT_PUSH_GO` — a Sensitive/Control-plane change-set must have a branch-scoped GO record), **citation liveness** (`KIT_PUSH_CITE` — once per push it runs `conformance/citation-live.sh` over your whole tracked tree and names any living-document `file:line` citation whose target line has vanished or gone blank), and **board presence** (`KIT_PUSH_PRESENCE` — a Sensitive/Control-plane push whose board, *at the pushed commit*, has no row bearing the branch name in a `PR` cell; it names the rows sitting In Progress and the exact edit, and never writes the board itself). All four **observe** on your tree: they print and allow. That is deliberate — your first push is never red, except for a missing decision heading that CI would also red. The hook has one more leg, with no dial: when a push touches `CLAUDE.md`, `RUNBOOK.md`, `docs/architecture/ADR-000*.md`, the model map or `docs/inception-draft/`, it runs `conformance/inception-done.sh --quick --hook` on the pushed commit and refuses only a missing `## Fit rationale` (ADR-000), `#### Deploy-target fit rationale` (`RUNBOOK.md`), `#### Harness fit rationale` or `#### Model fit rationale` (`CLAUDE.md`, once you record that decision), or a pushed tree or engine it cannot read (a push that cannot be checked is not let through). CI's decision-integrity checks red the same headings, so the refusal costs you nothing you would not meet at the PR; a measured trial lost over an hour of CI to exactly that. The header, harness and backlog fields it finds unfilled print as `OWED (inception)` lines and never refuse, because you fill them after `adopt`. And the kit's own dial state is `export-ignore`d so it can never arrive with the copy. ⚠️ **These hook dials are separate from `LOOP_STATE_MODE`,** the merge-time dial in `.github/workflows/adopter-gates.yml`, which ships `enforce`. The hook defaults stay at observe deliberately: flipping a *shipped hook default* would leak enforce at every hook re-copy. So your first *push* is still never blocked locally, while your first *merge* is gated — and what that gate asks for is proportional to the change class (ordinary: `Kit-Row` + `Kit-Class`).

   To turn one on, create `.kit/dials.conf` at your repo root with the dial(s) you want:

   ```sh
   printf 'KIT_PUSH_DECL=enforce\n' > .kit/dials.conf
   ```

   Only the exact string `enforce` enforces; an absent file, a missing key, or any other value observes. Read it before you flip it: the value is **repo-carried**, so it applies to everyone who has installed the hook the moment it merges — no re-copy, because the hook reads the file live on every push. Precedence is **asymmetric**: an environment variable of the same name may *escalate* `observe` → `enforce` for one session, but it can never de-escalate an `enforce` set in the file (it loses, loudly) — otherwise one `export` would silently undo the decision. Roll a flip back the same way you made it: edit the file. And keep `.kit/dials.conf` under review like any other control-plane file — the kit's guard classifies it as control-plane, so an agent seat cannot flip your dials for you.

   **Honest ceiling, unchanged by any dial:** the hook is a speed bump, not a boundary — `git push --no-verify`, a never-installed hook and a stale copy all bypass it. CI is the backstop.

## 3. Inception (adapted)

`scripts/incept.sh` is the **greenfield** bootstrap — it renames the kit's root `CLAUDE.md` to `ENGINEERING-PRINCIPLES.md` and stamps fresh project artifacts, which assumes you started *from* the kit. In a brownfield repo you do not run it: the artifacts it stamps (the required checks, the empty waiver register, the tracker files, the kit workflows, the CI pipeline and its dispositions, the CODEOWNERS file) arrive in the one `adopt` patch of section 2, each only if you do not already have it. You do the Inception **judgment** steps by hand (`../../START-HERE.md` steps 1–7): write the charter, record the stack as **ADR-000**, instantiate the project `CLAUDE.md` from `../../templates/PROJECT-CLAUDE-TEMPLATE.md`, start `RUNBOOK.md`, add a `.env.example` (the gate requires one), pick a backlog backend (`work-tracking/adapters.md`), assign roles. ⚠️ **`../../START-HERE.md` steps 1–7 are the source of truth** — this inline list is orientation, not the manifest (an enumerated list is exactly what drifts, which is why §1 says copy the whole tree).

**First option: let an agent draft it from the code.** The kit's `../../skills/inception-from-code/SKILL.md` has the agent read your repository (README, manifests, CI, Makefile, `.env.example`) and write five **drafts**, only under `docs/inception-draft/`: `CHARTER.md`, `ADR-000-stack.md`, `RUNBOOK.md`, `BACKLOG-GAPS.md` and `GUARD-PROPOSALS.md`. Each starts with one fixed draft banner (`../../templates/INCEPTION-DRAFT-TEMPLATE.md`) and tags every fact `[verified]`, `[read]`, `[inferred]` or `[asserted]`. **You** review the drafts and move what is right into place in a PR you read; the agent never ratifies. `sh conformance/inception-done.sh` (strict) fails while `docs/inception-draft/` exists or a ratified file (`CLAUDE.md`, `docs/architecture/ADR-000-stack.md`, `RUNBOOK.md`, `BACKLOG.md`) still carries the banner line, so unreviewed drafts cannot pass Inception. The draft is a reading of your repository, not your intent: check the `[asserted]` facts first. The hand steps in the rest of this section remain the fallback, and the steps that are judgment (roles, autonomy tiers, the backlog choice) stay yours either way.

⚠️ **The backlog-backend choice has a governance cost today, and you should know it before you make it.** Which gates bind, per backend, and the cure for each non-binding outcome, is stated in one place, not restated here: `../work-tracking/adapters.md` §Which gates bind.

**Stamp the entry contract — greenfield `incept` does this for you; here `sh scripts/sparkwright adopt` does (section 2: the same reviewed patch adds the §1 region to `CLAUDE.md` and `AGENTS.md`).** The hand copy is the fallback: copy the first `## ` section of `../../templates/PROJECT-CLAUDE-TEMPLATE.md` plus the `## ` heading after it **byte-identical** into the top of your project `CLAUDE.md` (the harness contextFile) and into `AGENTS.md`. Either way, add and fill the project header fields the template carries — `**Project:**`, `**Intent owner:**`, the backlog backend, and `- **Target harness(es)** (§harness-neutrality): …`. The context-binding checks compare these byte-for-byte, so a paraphrase does not satisfy them.

**Commit the baseline BEFORE running the gate.** The contextFile and the copied-in artifacts must be *tracked* for the gate to see them:

```sh
git add -A && git commit -m "adopt the kit (brownfield baseline)"
```

Then run the gate. Run the **surface** check now — it treats an as-yet-unprotected remote as an OUTSTANDING item rather than a hard failure, so you can pass Inception locally and protect `main` next:

```sh
sh conformance/inception-done.sh --surface
```

Once you have pushed to a remote and **protected `main`** (or, on a non-GitHub host, recorded the attestation — `vc-hosts.md`), run the strict gate (the default), which additionally requires verified branch protection:

```sh
sh conformance/inception-done.sh
```

The gate checks that the **runtime guard is wired** — the `PreToolUse` guard **and** the installed `.git/hooks/pre-push` rung from §2 (not just that `.claude/` exists) — so you cannot pass Inception with a dead guard.

## Your first PR

The pull request that adds the kit to your repository is special: the branch it targets has no kit yet, so the checks that judge a PR from that branch have nothing to judge from. Four of them say so in words instead of showing a red you cannot fix.

**Open the adoption PR against your default branch.** The test that recognises it requires that (a PR into an integration branch such as `develop` keeps today's reds, which is the safe direction).

**What each check shows on this PR.**

| Check | What you will see | Why |
|---|---|---|
| `control-plane-ratification` | green, with a notice `SKIPPED (adoption PR)` | the base commit carries no `ratification.yml`, `conformance/verify.sh`, `conformance/agent-boundary.sh` or `.kit/`, so there is no trusted gate to judge from. Your own review and merge of this PR is the approval |
| `backlog-presence` | green, with a notice `SKIPPED (adoption PR)` | the same, for `adopter-gates.yml` and `conformance/backlog-presence.sh` |
| `loop-state` | green, with a notice `PASS (Inception exemption)`; the gate still runs and its verdict is printed for information | the entry contract binds "from the first feature branch onward", and this PR is the Inception PR |
| `ceremony-binding` | green, with a notice `PASS (Inception exemption)`; the gate still runs and its verdict is printed for information | the same |
| `tracker-board-gates`, `solo-go-bound` | **never post** on this PR | they run from the base branch, and the base branch has no such file. This is expected, not a failure |

Every other check gives its real verdict, including `ci`. The notices apply only while the base commit carries none of those files: once the adoption PR is merged, the next PR is judged as usual.

**The PR body.** `sparkwright adopt` writes `<patch-file>.pr.md` beside the patch whenever it writes a patch, with the same rules as `--out`: mode 600, outside your repository, never overwriting. If either file already exists it refuses and writes nothing. Paste it as the adoption PR's description. It lists the checks above with what each will show, the three hand-merge steps and the dispositions rule below, and the "Next, you:" report names it. It lists only the checks whose workflow file the applied tree holds, so a run with `--ci gitlab` or `--guard-only` names none, unless the target already holds the kit's GitHub workflows. The list comes from a table in `scripts/adopt.sh`, because the release manifest names files and digests, not check names. `adopt` never calls the forge, so opening the PR is yours.

**The hand merge.** On a repository that cannot enforce branch protection, the adoption PR is merged once, by hand, after you have read the diff. The steps are in `vc-hosts.md` under "Declaring the one-account fallback, in order": see [vc-hosts.md](vc-hosts.md). A human owner merges the adoption PR by hand. The `identity-owner` check (a tripwire until measured) reads `na` on the adoption PR, with the notice "not installed on the default branch yet", because the default branch has no judge until that PR merges. From the next PR on, an owner-authored PR reds until a second human with write access approves it. Under a declared one-account fallback it reads `na`.

**If you drop a step from the stamped `ci.yml`, add a disposition line.** `conformance/gate-dispositions.txt` needs an `na` line, with a reason, for each `gate-*` id whose step you remove, or `ci-gates-own` reds. A line is the id, a tab, `na`, a tab and the reason. `adopt` writes the lines for the steps it drops itself; a step you drop afterwards is yours to record. Writing that file is your act, in your own editor: in a measured trial an agent's write of it was refused by the harness's auto-mode classifier.

**Your own lint or test commands may now read the kit's files.** The copy-in adds folders such as `conformance/`, `profiles/` and `scripts/`. A lint or test command with no path (for example `xo`, `eslint` or `node --test`), or a whole-tree glob, reads them too, and the failure is your tool reading kit files, not a kit gate [M: a cold adoption trial]. `adopt` prints the commands it finds and the folders to ignore, under its NOTES; it never edits `package.json`. Add those folders to the tool's ignore list.

**After adoption lands.** Push to, or rebase, any PR opened before adoption, so its checks re-run as normal PRs. A green computed against the adoption base can go stale, and a re-run does not clear it: a re-run replays the same event, with the same base. Strict branch protection ("require branches to be up to date") clears it by making you update the branch. On a private repository on GitHub Free, where protection is stored but not enforced, update the PR's branch yourself (a new push) after the adoption lands. Push, never re-run. On a repo with no kit yet, branch protection may not be set up; set it up before relying on these gates.

**The honest ceiling.** The workflow files come from the PR itself, so a PR that edits them can already make any of these checks green. That edit is a control-plane change that your review requirement holds; the adoption-PR test gives a PR that leaves the workflow files alone no new power.

## 4. Residual gaps (be honest about these)

The guard is necessary, not sufficient:

- **superpowers spec-path collision.** If you drive development with the superpowers harness, its brainstorming/writing-plans skills write specs to `docs/superpowers/specs/`, which this kit `.gitignore`s (pre-anonymization scratch). A `git add` there silently no-ops. Put tracked design docs under `docs/architecture/` (referenced by ADR-000), or un-ignore the path for your project.
- **Pattern coverage.** `guard.sh` matches *common* destructive verbs. Your legacy repo may have **bespoke destructive tooling** (`make nuke-db`, a homegrown deploy/migration script) the patterns don't recognize. To find those targets, run `sh scripts/inception-scan.sh <your-repo>`: it reads the root Makefile and `package.json` scripts as text (it runs no `make` or `npm`), asks your installed guard which recipe lines it would deny, and prints a `GUARD-PROPOSALS.md` to stdout. When it finds a `.kit-digests`, it leaves out a script matching the `.kit-digests` of a separate kit tree it runs from (judged outside your repository by its path); a match against your repository's own file, or a file in a tree that holds your repository by its physical path or sits inside it, is listed, marked unverified, and past 20 of your own scripts it prints how many more it did not list. It proposes and applies nothing, and it sees only the unexpanded text of those two files, so read what it lists as "not scanned" and "not resolved" yourself. Extend `.claude/hooks/guard.sh` with your repo's destructive commands. Then **add a deny case for each new pattern to `conformance/agent-autonomy.sh`** and re-run it: that suite is a **regression guard, not a coverage oracle** — running it as-is only confirms the *existing* cases still pass; it does not validate your new patterns unless you add cases for them.
- **Runtime scope.** The guard covers only the **Claude Code runtime**. Humans at a shell and other agent runtimes are **not** covered — and a legacy system is more likely to have other automation/people holding prod access. The **platform backstop is Org-owned** and matters *more* here because the blast radius pre-exists: production IAM, separate prod accounts/credentials, and deploy approvals (`../enterprise/README.md` — the human-coverage boundary). The kit's guard reduces agent risk; it does not replace platform controls.

## 5. Adopting when you already fail the gates

A real legacy repo arrives **below 80% coverage, with vulnerable deps, no SBOM, and an unprotected `main`**. The DoD's seven gates are blocking on every PR (`../../DEVELOPMENT-STANDARDS.md` §14), so your *first* PR after adoption can't merge. The wrong fix is to disable a gate — that fakes green and discards the kit's whole point. The right fix is a **governed exception**: a tracked, time-boxed, owned, ratified waiver with a remediation plan. *Don't hide the gap — declare it, own it, and put it on a clock.*

### Day-one non-negotiables vs. deferrable gates

| Tier | Gates | Posture |
|------|-------|---------|
| **Non-negotiable (never waivable)** | `secret-scan`, `branch-protection` | Must pass on day one. A repo never ships secrets, and segregation-of-duties is not optional. If secret-scan can't run, that is a blocker to fix, not a waiver. |
| **Day-one quick wins** | lint · type-check · build | Usually green or near-green; fix these first (hours, not sprints). |
| **Deferrable (time-boxed waiver)** | coverage · SBOM · provenance · dependency-vuln · a11y · container-image · board-governance | Open a waiver with an owner, expiry (≤ 90 days), and remediation plan; tighten on a schedule. |

### The ramp

1. **Wire the non-negotiables first.** Protect `main` (`conformance/branch-protection.sh` must pass) and make secret-scan green. These have no waiver path.
2. **Record a coverage baseline and ratchet up.** Don't gate on absolute 80% on day one — gate on *no regression below your current floor*:
   ```sh
   sh scripts/coverage-ratchet.sh <your-current-coverage-%>   # seeds .coverage-baseline on first run
   ```
   Commit `.coverage-baseline`. Each sprint, raise it as you add tests; the absolute-80% DoD is the target your coverage waiver's remediation plan drives toward.
3. **Open waivers for the rest.** Copy `templates/WAIVER-REGISTER.md` to your repo root as `WAIVER-REGISTER.md`. Add one ratified row per gap (gate · reason · owner · opened · expires ≤ 90d · remediation plan · ratified-by). Validate it:
   ```sh
   sh conformance/waivers-valid.sh        # FAILs on expired / non-negotiable / over-90d / missing-field
   ```
4. **Tighten on a schedule, close waivers as you go.** A suggested cadence:

   | When | Close out |
   |------|-----------|
   | Day one | secret-scan + branch-protection green (non-negotiable) |
   | Week one | lint · type-check · build green |
   | Each sprint | coverage ratchet +N points toward 80% |
   | Within 90 days | SBOM + provenance wired; high/critical deps patched or pinned; a11y audited |

5. **The register is the honest dashboard.** An expired waiver fails `waivers-valid.sh` — it forces a renew-or-fix decision instead of letting the gap rot silently. When every gap is closed, delete `WAIVER-REGISTER.md`; the check goes back to N/A and the full gate set is blocking unwaived.

> **What the check does and doesn't prove.** `waivers-valid.sh` attests **register hygiene** — every active waiver is on a waivable gate (default-deny: `secret-scan`/`branch-protection` and any unknown name are rejected), owned, in-date, within 90 days, and complete. It validates the `Ratified-by` field is *filled*, not *who* filled it — true security-owner ratification is enforced where it actually lives: a **branch-protected review of the register change** (`../enterprise/ratification-rbac.md`), not by this script. And a green register does **not** prove the waived gate is still running in CI — keep the gate wired and observed; the waiver records that you accept its current failure, not that you removed it. This operationalizes the governed-exception process for adoption; it does not replace the human ratification it records.
