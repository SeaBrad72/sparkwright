# Inception bootstrap sequence (incept-first)

**Where this sits:** `DEVELOPMENT-PROCESS.md` §3 (Project Inception) is the conceptual gate — *what* Inception
is and *when* a project enters the loop. This doc is the operational *how*: the exact order in which a new
project bootstraps, and the two ordering traps to avoid (K1/K9, K15). It is the detail START-HERE and §3
point to.

Inception is a genuine **bootstrap exception**: you cannot dev-clone a repo that does not exist yet, and
`incept` **is** the act that creates the repo and its control plane. So `incept` `git init`s *first* — the
order is not arbitrary. The loop's design/build **mechanics** (commit-the-spec-first, author-in-a-dev-clone)
do not govern Phase 0; the design **principle** (architecture-first) still does, satisfied by Inception's own
gate — the charter + ADR-000. See the "Inception exception" notes in `skills/design` + `skills/build`.

## One command: `sparkwright new`

From a kit checkout, `sh scripts/sparkwright new <dest-dir>` runs the whole front half of the order below for you. It asks five questions (stack, how many forge accounts the work runs under, board `md` or `jira`, harness, project name), then runs `adopter-export`, a toolchain `preflight` in the export, `incept --noninteractive` and a final `preflight`, in that order, showing each step's output in full. If a step fails it prints one stop line and stops; nothing later runs. It never passes `--allow-nested`, never writes a dial, and never asks for a tracker token. It ends with the list of what is still owed, which it also appends to the project's `CLAUDE.md` under `## Owed from Inception`; the intent owner is stamped `[owed]` until a person names one. For CI and tests, `--noninteractive` takes all five answers as flags (`--stack`, `--team solo|team`, `--board md|jira`, `--harness`, `--name`). The commit, protection and first-slice steps below are still yours. The hand route (the order below, step by step) still works, and other boards (github, ado, linear, gitlab) stay on `incept`.

## The canonical order

```
clone the kit
  → run incept            (git init + in-place transform + guard install + ADR-000 stamp)
  → person: relaunch the agent session in the project root (incept's printed line); the agent writes nothing in the project before it
  → person: create the empty repository, add it as origin
  → agent:  write docs/inception-draft/PROJECT-CLAUDE.md from the owner's words
  → person: paste what is right into CLAUDE.md, delete docs/inception-draft/
  → agent:  commit the incepted baseline   ← THE FIRST COMMIT (carries charter + ADR-000)
  → agent:  git push origin main, read it back with git ls-remote --heads origin main
  → person: protect main (--replace solo, --replace --team team; real terminal, admin credential) · green CI on the empty project
  → person: where branch protection cannot be set, fill the waiver row (see the owed list)
  → enter the loop: the first feature branches from the committed incepted baseline
                    and runs the full design → plan → build gates
```

The agent cannot write `CLAUDE.md` before the first push (control-plane; the guard refuses it by any route), which is why the charter, config and roles reach it through the one draft and a person's paste. The first push is the guard's own admission for a push that creates `main` on an empty remote; no documented bypass is involved. The admission takes exactly `git push origin main` (or `git -C <absolute project root> push origin main`; each with or without `-u`): an environment prefix, a `cd … &&`, a pipe, a redirect or a second command is a different command and is refused. If the session carries `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_NOSYSTEM`, `GIT_CONFIG_COUNT`, `GIT_CONFIG_PARAMETERS` or `GIT_SSH_COMMAND` (incept's redirected relaunch line can carry the first two), the guard declines the agent's push, and a person makes that one push from their own terminal, in the project root, from a shell without these variables; the kit's pre-push hook still runs and admits only the creation of an absent `main` (START-HERE.md §3). The agent may commit a baseline that is mostly control-plane because the baseline commit is part of Inception (the exception above).

## The three traps

- **K1 / K9 — do not commit before `incept`.** There is no repo yet (`incept` is what `git init`s), and a
  pre-incept commit breaks `inception-done`'s fixture build: its selftest keys the throwaway fixture on an
  incepted HEAD, so a spec-only HEAD would seed an incomplete tree. The inception design artifacts (charter,
  ADR-000) are committed **as** the incepted baseline — never before it.

- **Obtain the kit tree the way an adopter does — never by copying a working directory.** "Clone the kit"
  above means a **git clone**, a public-mirror clone at the release tag, or `sh scripts/adopter-export.sh
  <dest>`. All three carry only **committed** content. A `cp -R` of someone's working tree also carries
  their **untracked** files — build output, `node_modules`, local scratch — none of which any adopter
  receives, and none of which inception's manifest-driven pruning knows about (it reconciles
  `.kit-manifest`, which lists tracked files). A CP-7 cold field test was staged by directory copy and
  reported two "kit defects" that were purely artifacts of the copy. If you are standing up a *test*
  vehicle, record how you obtained the tree alongside the result — an unstated provenance makes a failure
  unattributable.

- **K15 — branch the first feature from the incepted baseline.** The **first feature branches from the committed incepted baseline** (which carries the inception evidence / ADR-000 / ledger), **never from a restored `origin/main`** that would drop it. If the bootstrap produced reviewed evidence on a branch, the first feature branch descends from it so one coherent history carries both the bootstrap evidence and the first feature.

## Why this is not "Inception skips rigor"

Exempting the loop mechanics is not exempting the discipline. Inception is the *most* architectural act in the
project — choosing the stack is ADR-000, a spike with a fit-vs-maturity disclosure enforced by
`stack-decision-integrity.sh`. And `incept` keeps its ownership/guard refusals in force: it refuses to run
over a foreign-owned tree (`scripts/incept.sh` asserts ownership before any mutation). The bootstrap is
exempt from the loop's repo-presupposing *machinery*, not from the kit's ethos.

## Branch protection at Inception-Done

`inception-done` verifies branch protection as part of the exit gate (K5):

- **GitHub remote** — verified **live** (`conformance/branch-protection.sh`); an unprotected `main` FAILs.
- **Other hosts** (the kit can't yet query them) — require a recorded **attestation** in the project
  `CLAUDE.md` (`- **Branch protection** (§branch-protection): attested: <host + mechanism>`); see
  `docs/adoption/vc-hosts.md`.
- **Modes** — the default gate is **strict** (unverifiable ⇒ FAIL: not loop-ready). `--surface` is the
  local/post-incept check where the obligation is surfaced (OUTSTANDING) but non-fatal; the CI `bootstrap`
  job uses `--surface` because a freshly incepted temp has no remote yet.

## Inception vocabulary — derive, don't block

A cold operator's routine inception values are usually **derivable from the charter and repo context** — the
agent should explain or derive them, not surface them as unexplained required inputs (K2). The agent **drafts**
these values in `docs/inception-draft/PROJECT-CLAUDE.md`; a person reviews the draft and ratifies it by pasting
it into `CLAUDE.md` (the agent never writes the ratified file). Two that recur:

- **Intent owner** (`--intent-owner`) — *the human who accepts the outcome and signs off on the project's
  "why."* For a certification/field test it is whoever accepts the result; for a product it is the sponsor.
  Derive it from the charter's owner. A VCS `@handle` (e.g. `@owner-login`) additionally seeds an active
  CODEOWNERS rule; a plain name (`Owner Fixture`) does not (it is free text — see the CODEOWNERS handling in
  `scripts/incept.sh`). When it is genuinely unknown, ask **once** — don't turn a lookup into a blocker.
- **Representative real change** — *a small, real, tested change that exercises the full loop* (branch → PR →
  gates → merge), used to prove the emitted gates actually enforce (the "adopter operates" evidence, AC5).
  Pick the smallest genuine change in scope — e.g. a status/health endpoint with a test — never a throwaway
  edit whose gates wouldn't meaningfully run.

The rule: **derive safe values from the charter; surface a genuine decision, not a vocabulary lookup.**
