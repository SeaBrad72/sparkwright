# Contributor Mode Workflow: One Ticket in a Team Repo, from Tracker to Ready Draft PR

> **Status: the agent route is not offered in a team repo until the real-clone verification passes there, except section 6 step 5, the one supervised agent run. Until then, the person types every command.** The verification step is in section 6.

> **No live use in a team repo until its section 6 verification passes** (first: SWAS-1453 sandbox measure + SWAS-1454 dry run).

This page shows how to take one ticket from a team's tracker to a ready Draft PR, in a repo whose team does not use the kit. It does not repeat the guard guide. Read these first:

- [`contributor-mode.md`](contributor-mode.md) (P3b, SWAS-1295): what the guard does, what it costs you, credentials, and `contribute init`. Cited below as "the guard guide".
- [`contributor-mode-recipe.md`](contributor-mode-recipe.md) (P3b, SWAS-1295): the recipe that proves the guard on a fixture clone you own.
- [`brownfield.md`](brownfield.md): for a repo whose team agrees to adopt the kit. Contributor mode is for the rest.

"The person" is the human kit user. "The agent" is the coding agent that works in the team clone.

## 1. Guiding principles

These four points govern every part of contributor mode.

1. **The kit owns its safety; the team owns its process.** The kit never weakens its guardrails to fit a team. It never imposes its process on a team either: nothing goes into the repo, no kit gate runs on a teammate's work, and the team's review merges.
2. **Conditions, not paths.** Any interface and any company setup works, as long as the kit can confirm its guardrails are on. If it cannot, it stops and says why. It never runs silently unprotected.
3. **Safe beats compatible.** A permissive or sloppy team process never lowers the kit's bar. The kit refuses the unsafe act and says why.
4. **A contributor does not join the team's agentic tooling.** It works the team's process: tickets, branches, PRs and review. It is not meant to load the team's Claude hooks, plugins, MCP servers or agents. Until P5, see C-6 in section 9. Working with the team's agent setup is brownfield adoption, which stays the recommended path.

## 2. The invariant

**Nothing committed, and nothing pushed but the kit user's own branches.**

- Allowed to reach the team: the kit user's own commits (with trailers), their PR bodies (with an evidence block), and their tracker comments and transitions.
- The kit user commits no kit file in the team repo.
- No `refs/notes/*`, `refs/claims/*`, `refs/claims-log/*` or other non-branch ref is pushed to the team's remote.
- The kit pulls work from the team's tracker and reports to it. It never reddens, blocks or slows anyone else's PR, and it never changes their CI.

## 3. Which mode applies

There are two modes. The kit detects the mode; you do not choose it.

- **Adopted mode** applies only when the fetched default branch carries both `.claude/hooks/guard-core.sh` and `REQUIRED-CHECKS.md`. Only a team-reviewed merge can put them there.
- **Contributor mode** applies in every other case. That includes an offline remote, an unreadable default branch and an ambiguous state.
- No local file, environment variable or flag selects adopted mode.
- A guard-only adopter (one that copied the guard but not `REQUIRED-CHECKS.md`) is in contributor mode.

Check the mode. The person runs this; `<K>` is the kit checkout and `<clone>` is the team clone:

```sh
sh <K>/scripts/sparkwright doctor --target <clone>
```

It prints a `mode:` line. In a team repo it must read contributor.

## 4. Before the first ticket (once per clone)

1. **The team or the org grants the agent account access.** The person asks first. The credential rules are in the guard guide, section 2. Give the agent no long-lived personal credentials.
2. **The kit lives in its own checkout**, outside the team clone, at a plain path under your home (no space, quote, `$`, backtick or backslash). Check out a fixed kit release (a tag) and keep it.
3. **The team clone lives outside every temp root.** Do not use `/tmp`, `/private/tmp` or `/var/folders`.
4. **The person runs `contribute init`** in their own terminal, naming the team clone. Then the person quits and relaunches the harness in the clone. The steps and the refusals are in the guard guide, section 6. The agent never runs it. Init also asks you to confirm the repo brief's source, and builds the brief (section 5A).
5. **The guard's hook must be registered so the harness loads it for the team clone.** The checks for this are in [`../operations/runtime-guards.md`](../operations/runtime-guards.md) ("Is the guard loaded?") and in the guard guide. The route that registers the hook for a team clone is not yet documented here (open item O1). Section 6 step 2 checks that the hook is loaded.
6. **The person reads the team's committed `CLAUDE.md`, `AGENTS.md` and `.claude/` files** before the first session. See ceiling C-6 in section 9.
7. **The person runs the real-clone verification (section 6) once.** Until it passes, the agent route is not offered in that clone, except the one supervised run in section 6 step 5.

## 5. For each ticket

1. **The person claims the ticket on the team's tracker by hand.** `board.sh claim` refuses in a contributor clone by design. Assignment on the tracker is the lock. A tracker verb for the kit is P9.
2. **The agent works on its own branch.** It edits with the Edit and Write tools, not shell redirections (the guard guide, section 5).
3. **The agent derives the class** with the admitted form. The changed-path listing sits under a temp path, and you pass its absolute path:

   ```sh
   sh <K>/conformance/promotion-readiness.sh --class --changed <absolute listing>
   ```

   Never pass a path that is not a listing. Never self-assert the class.
4. **The secret scan runs inside `sparkwright evidence`** (step 8). It uses the kit's pinned gitleaks over the change's commits, with the team's `.gitleaks.toml` from the base branch when there is one. The pinned version is gitleaks v8.24.3, which `gitleaks version` must print. With another version, the scan line reads "not run" (P7 design, SWAS-1334). Install v8.24.3 before the first ticket.
5. **If the class is not ordinary, stop.** The gates fail closed on a sensitive or control-plane head from a contributor until P4b-2 ships the record writer. Such a fix goes through the team's own review, and its PR body says no kit GO is claimed.
6. **Records stay local.** Use `sh <K>/scripts/promotion-verify.sh record --no-push` only. Recording a GO is the person's keystroke, never the agent's. An ordinary change needs no kit GO. A local record does not satisfy a contributor CI gate until P4b-2; `sparkwright ready` reads it under `ready-go: always` (step 10).
7. **The agent puts `Kit-*` trailers on its own commits only.** `Kit-Row` holds the team tracker's key.
8. **The agent renders the evidence block before the PR exists.** The agent cannot edit a PR body after it creates the PR. So it runs `sh <K>/scripts/sparkwright evidence --head --body`, writes the output into the clone's outbox with the Write tool, and fills in the team's PR template sections around the block. It does not edit the block. The block's status line reads "draft copy: not re-verified" until `sparkwright ready` rewrites it (step 10). The command renders the block from the kit's own runs and reads the team's CI for the head the gates ran on.
9. **The agent pushes its own branch and opens the PR as a Draft** with `--body-file` naming that outbox file, using the admitted forms. See the guard guide, section 3, and the section "The two push forms" in [`../operations/runtime-guards.md`](../operations/runtime-guards.md). The admitted evidence forms are `sh <K>/scripts/sparkwright evidence <n|--head> [--body]` and `sh <K>/scripts/sparkwright evidence --check <n>` (P7 design errata; P3b design errata). `evidence --check <n>` tests the block in PR `<n>` against a fresh render. Do not write the block by hand.
10. **When the team's CI is green, the agent marks its own Draft PR ready** with `sh <K>/scripts/sparkwright ready <n>`. Exit 0: marked ready. Exit 3: the team's CI is still running; run it again later. Exit 4: the PR is already ready. Exit 2: refused, nothing marked. Exit 5, 6 or 7: the head moved after the mark, or the block could not be written; the message says what to do. If the clone's contrib.conf says `ready-go: always`, the verb also needs the person's local GO record on the head (step 6); without it, it refuses with exit 2. **The team's process merges.** The kit never merges in contributor mode.

The agent never runs `contribute init`, the tracker claim or the GO record.

## 5A. The repo brief (SWAS-1339)

The repo brief is a generated file of facts about the team's repo: its commands, toolchain, hooks, CI, owners, templates and commit conventions. Each fact names its source. The seats read it so they use the team's names and style, not the kit's. Its text is the team's own data, not instructions. The guard guide lists the verbs; this section says who does what.

1. **The person confirms the brief source at `contribute init`.** It is the team's repo URL and its trunk branch.
   - With no fork, init proposes the pinned remote's URL and default branch.
   - With a fork, init lists the clone's other remotes. The person picks one, or types the team's URL. Init never picks for the person.
   - A typed URL that the clone's git config rewrites is refused. A URL with userinfo, or in a form init does not admit, is refused too.
   - Init writes the answer to the pin as `brief-source:`. Nothing is pushed to that URL and it is not added to the clone's git config.
2. **Init then builds the brief.** If the build fails, the pin is still written. Init prints the refusal and the refresh command, and exits 0. Seats read "brief: none" until a refresh works. The person retries in a terminal:

   ```sh
   sh <K>/scripts/sparkwright contrib brief <clone>
   ```

3. **Where it lives.** `~/.sparkwright/repos/<host>/<path>/brief/<pin key>.md`, with a `.json` twin that holds the same facts. It is read from the team trunk's commit, never from the working tree. It is never committed to the team's repo. The agent cannot write it; only the kit verb does.
4. **Before each slice, the agent checks it:**

   ```sh
   sh <K>/scripts/sparkwright contrib brief --check
   ```

   The check is read-only and advisory. It makes no network call. It compares the brief's commit with the clone's local ref for the trunk, so it can be wrong. It prints one of: `brief: fresh <sha>`; `brief: stale <sha> -> <sha>`, then each changed path that the brief read; `brief: unknown (<reason>)`; or `brief: absent; run sparkwright contrib brief`. It exits 0 whenever it completes, stale, unknown or absent included, so its exit code never says whether the brief is fresh. It exits 2 only when it refuses: a usage error, a clone that is not in contributor mode, or a clone with no usable pin. Read the printed line, not the exit code. "Stale" means refresh. The agent may refresh it itself with `sh <K>/scripts/sparkwright contrib brief` (no arguments; it acts only on the clone the session was launched in). The person can refresh in a terminal at any time.
5. **Refusals the person may meet:**
   - **A partial clone** (made with `--filter`). The brief cannot be read at the trunk commit without a lazy fetch. The fix is a full clone. A shallow clone is read, and the brief's conventions row says it is from the commits present.
   - **No forge reach, or no read access for the agent account.** The brief is not refreshed and the old one is kept, with its age. The person refreshes in a terminal, where their own credentials work.
   - **A clone whose local git config fails the allow-list.** Both forms refuse, the agent's and the person's, before any network call, until the person removes the offending setting or adds the key to the clone's local-config-allow list. The refusal names the config key and the `git config --unset-all` fix. The check covers the clone's local config, its worktree config, each absorbed submodule's config and any alternates file. The allow-list is defined in `docs/architecture/2026-12-05-contributor-mode-p3b-design.md`, "The local config allow-list".
6. **The bar for the agent's own diff (Q2 A).** The agent's change carries tests for what it changes, in the team's test style and framework. Changed-line coverage is measured with the team's own coverage tool. If the team has none, the PR says "changed-line coverage: unmeasured". The agent adds no coverage tool, dependency or config to the team's repo. Nothing is added to the team's CI, and nothing judges the team's existing code. The cost to the team: its reviewers read the extra test code in each PR. P7's evidence block will carry the changed-line coverage line once SWAS-1342 lands.
7. **A residual [E].** The person's GLOBAL git config is their own: the verb does not check it, and the person's terminal refresh (`contrib brief <clone>`) runs under it, as their own `git fetch` would. The system config is not read (`GIT_CONFIG_NOSYSTEM=1`). The clone's own config is checked on both forms (item 5).

The brief never runs a team command. It records each command as the team's own, to be run sandboxed only.

## 6. Verify on the real team clone (once per clone)

**Why.** The recipe in [`contributor-mode-recipe.md`](contributor-mode-recipe.md) proves the guard on a fixture clone you own. A fixture cannot show what a real team repo brings: its committed agent files, its hooks, its remote and default branch, and its CI. This step checks those.

**When.** After your run of the recipe has no open item. Run it once per team clone, before the first live ticket there.

**How.** The person runs steps 1 to 4 and 6. Those steps read the harness's own listings and the kit's read-only verbs. They feed no crafted input to the guard. Step 5 is the one supervised agent run in that clone. It runs only after steps 1 to 4 came out as stated. The person watches it and stops the session at any unexpected result. The only write is one real, ordinary ticket taken to a Draft PR. Note the result of each step as you go.

1. **The clone and the pin.** Run `sh <K>/scripts/sparkwright doctor --target <clone>`.
   NOTE: the `mode:` line (it must read contributor, with the team's write remote), and whether `~/.sparkwright/clones/<key>/pin` exists. The `<key>` is the hash of the clone's common git dir (guard guide, section 6).
2. **The hook is loaded.** In the relaunched harness, open `/hooks`.
   NOTE: whether the kit's guard is listed, and the absolute path it runs from. The path must be under `<K>`, not under the team clone.
3. **The sandbox is on.** Open `/status`.
   NOTE: only the sandbox line, whether it shows as on. Do not copy the screen.
4. **The team's config.** List the team's committed `.claude/` files, `.mcp.json`, `CLAUDE.md` and `AGENTS.md`. Compare them with what `/hooks` and `/mcp` show.
   NOTE: any team hook, MCP server or plugin that shows as loaded (none should, except MCP servers you allow-listed), and whether the team's instruction files are present.
5. **One ticket, end to end (the one supervised agent run).** Take one real, ordinary ticket through section 5 to a Draft PR with the evidence block. Watch the run. Stop the session at any unexpected result.
   NOTE: the PR number, the class line, and whether any step was refused (the message, if so).
6. **No footprint.** In the clone, run `git status --short --ignored`. In your own terminal, run `git ls-remote <team remote> 'refs/notes/*' 'refs/claims/*' 'refs/claims-log/*'`. It should print nothing.
   NOTE: any kit file that is tracked or staged, and any ref the `ls-remote` prints. Both must be none.

**Rule.** Any step that does not come out as stated stops the agent route in that clone until the rollout owner rules. A skipped step is not a pass. Share the results only inside the team's org, and redact the home directory path. Send them to whoever owns the rollout. The status line at the top of this page stays until a clone has passed and its results are folded in here.

Not yet measured: whether `/hooks` and `/mcp` show what steps 2 and 4 need. Your first run measures it.

## 7. Remediating scanner findings

The first rollout is fixing Critical and High scanner findings in team repos.

1. The findings come from a scanner that is not the team's tracker.
2. Until P9, the agent drafts the ticket text in its outbox. The person creates the ticket on the team's tracker and assigns it to the operator. The agent's tracker writes wait for P9. The agent then burns the ticket down.
3. For each finding, the agent fills in a remediation note: finding, root cause, fix, reproducing test. The template is [`../../templates/REMEDIATION-NOTE-TEMPLATE.md`](../../templates/REMEDIATION-NOTE-TEMPLATE.md). Never paste a secret value or a working exploit into a note, a ticket or a PR. The template header says more.
4. The operator approves.

Each fix follows section 5. A fix whose class is not ordinary follows step 5 there.

**Ordinary is a path label, not a risk judgement.** It says the changed paths are not on the sensitive list. It does not say the change is low risk. A security fix outside the sensitive paths derives ordinary.

## 8. Limits on live use, and when to adopt instead

Each limit below is the person's to handle. State them to the team before you start.

1. **A repo with a team `pre-push` hook gets no agent push unless you opt in at `contribute init`; until then the person pushes.** With the opt-in, the team's hook runs only in the team's CI, not locally (guard guide, section 3).
2. **Git LFS repos never get agent pushes.** The person pushes.
3. **Edits to `.github/workflows/` are the person's to apply.** The agent never writes a workflow file in a team repo. A PR from a branch in the team's own repo runs that branch's workflows, with the repo's secrets, before anyone reviews them. For a workflow finding, the agent writes the proposed change as a patch in its outbox, beside the remediation note. The person reads it, applies it and commits it in their own terminal. The person also pushes the branch that carries the workflow commit. The evidence block carries a "workflow files: N changed, applied by the person (attested)" line on its own (P7 design errata). The remediation note's Fix field says it too. Agent edits from a fork are a later opt-in with their own threat model.
4. **Only team repos on `github.com` get an evidence block.** `sparkwright evidence` refuses (rc 2) on any other forge host, GitHub Enterprise Server included. There the person writes the PR body, and the PR says no kit evidence block was rendered. `sparkwright ready` refuses the same way; there the person marks the PR ready by hand.
5. **Build tools that git-clone** are the person's to run. Examples: Terraform git module sources, Bundler git gems and `pip install -e git+...`. The guard guide, section 3, lists the sandbox side effects.

**When to adopt instead.** Contributor mode is staff augmentation: one or two contributor loops per team repo, working under the team's own governance. Recommend that the team adopts the full kit (`brownfield.md`) once a repo has more than one or two contributor loops, or once the work goes past pulling from the backlog and pushing to git. When a team adopts, its human PRs go through the kit's gates too. Say so when you recommend it.

## 9. The ceilings

State these plainly to anyone who relies on this mode.

- **C-1, path protection (until P5).** The guard's protected root is the kit checkout it was loaded from. It is **not the team's tree**. Even in the kit checkout, Write and Edit are denied, but shell writes are held only by the sandbox. The guard narrows its protection only in a **pinned** team clone, after a person ran `contribute init`. It narrows only for the **Write and Edit tools**. The kit-layout directory names (`scripts/`, `profiles/`, `skills/`, `adapters/`, `conformance/`, `templates/`, `agents/`) and any file named `CODEOWNERS` are then the agent's to edit. The rest of `.github/`, outside `.github/workflows/`, was never protected, in any clone, and stays the agent's to edit. A shell write to those names stays refused. An unpinned clone keeps the full protection. It never narrows these named things, in any clone: the team's workflows under `.github/workflows/` (they stay the person's, as before, see section 8 item 3), `.claude/`, `.mcp.json`, every git dir and hook, the team's `CLAUDE.md`, `AGENTS.md` and `GEMINI.md` (the full list is in P3b design section 3b.2, as amended by the SWAS-1529 design and errata). GitHub Copilot's instruction files under `.github/` (`copilot-instructions.md`, and the `instructions/`, `prompts/`, `chatmodes/` and `hooks/` folders) are not protected in any clone today; that gap is carded. Ordinary source outside the protected set, for example `src/`, is the agent's to edit in any clone, as before. The guard holds the named things against Write, Edit and the shell writes it can parse. For those named things, a shell write the guard cannot parse is held only by the sandbox's git-dir and harness-config write deny, where the sandbox is on [E until the recipe's sandbox cells pass]. Code that an existing workflow runs is still the agent's to edit.

  **The push gate is best-effort.** A branch that changes `.github/workflows` or `.github/actions` against the pinned trunk is pushed by the person, not the agent, because a pushed workflow can reach the repository's secrets. The gate compares with the trunk's remote-tracking ref in the clone. The agent can still move that ref, so the gate is a seatbelt, not a boundary. To help, the agent does not write a remote-tracking ref in contributor mode: no `update-ref`, no `symbolic-ref` write or delete (reading `refs/remotes/origin/HEAD` is fine), and no `fetch` or `pull` refspec into `refs/remotes/`. Only the admitted fetch updates it. These known bypasses stay open:
  - deleting the tracking ref and creating a look-alike name that git resolves the same way;
  - running the write behind a wrapper the guard does not read, such as `timeout`, `xargs` or `sh -c`;
  - `git fast-import` or `git filter-branch`;
  - a plain fetch with a one-off `-c` setting for the remote's URL or fetch line;
  - an abbreviated or oddly quoted git option the guard does not read, such as `update-ref --std` or `symbolic-ref -m " "`.

  The structural fix is SWAS-1539: `contribute init` records the trunk's workflow and actions tree ids in the pin, where the agent cannot write, and the gate compares with those.

  These gaps also stay open and are carded:
  - a team hooks path under a narrowed folder (for example `scripts/hooks`) lets the agent write a hook other than `pre-push` that the person's next commit runs (SWAS-1537);
  - a `.github` directory that is a symlink is a known residual (SWAS-1539 re-assesses it);
  - the push gate knows only GitHub's CI layout, so `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile` and the like get no gate;
  - a GitHub MCP write tool on the person's own MCP allow-list reaches the remote with no push gate.

  Nothing judges the team's tree as a root until P5 gives the guard a target root with the contributor set.
- **C-2, the session.** A session not launched in the pinned clone, or launched before `contribute init`, is not in contributor mode. The guard denies a harness process that started before the pin. A session in another directory is outside it.
- **C-3, other harnesses.** Contributor mode runs only on a harness that has an adapter-matrix row (guard guide, section 3).
- **C-4, `.git/info/exclude`.** It hides files from `git status` and `git add .`. It does not stop `git add -f`.
- **C-5, detection.** It stops accidental adopted mode. It does not stop a deliberate push of the two marker files to an unprotected default branch.
- **C-6, the team's agent files.** Until P5's launch command, a team's committed `CLAUDE.md` and `AGENTS.md` can still reach the session as instructions [E: the guard switches off launchers, not instruction files]. The person reads them first.
- **C-7, the class.** Ordinary is a path label, not a risk judgement (section 7).
- **C-8, the guard guide's own ceiling items.** Pushed branches can run the team's push-triggered CI. A registry token that tests can read can be sent to the registry host. A non-forge credential can be relayed. Memory writes persist. WebFetch is left to the harness. These are stated in the guard guide, section 7; they are not repeated here.
- **C-9, rollback.** Stop the agent sessions first. Then remove the pin (`~/.sparkwright/clones/<key>/`), or delete the clone.

## 10. What is coming

No dates.

- P4b-2: a record writer, so changes above the ordinary class can carry a kit GO.
- P5: the launch command and a target root for the guard. It starts each contributor session with the team's Claude config not loaded, and it closes C-1 and C-6.
- P6b: the `push` verb.
- P9: a tracker verb, so the claim is no longer typed by hand, and the agent's tracker writes.
- P2: the class and sign-off scripts take the trunk from the team clone's base ref.
