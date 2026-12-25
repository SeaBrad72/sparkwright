# The Developer Inner Loop — Fast Local Feedback

Rapid iteration depends on a **tight inner loop**: the smaller the gap between writing a line and learning it's wrong, the faster (and safer) you move. The kit defines **three feedback tiers**, fastest first. Stack-neutral; the per-stack tool is a profile choice.

## Three tiers (fastest → slowest)
| Tier | Fires on | Runs (seconds-fast) | Purpose | Bypassable? |
|------|----------|---------------------|---------|-------------|
| **Pre-commit** | every `git commit` | format · lint · type-check (changed files) · the **affected/fast test subset** | catch the trivial stuff *before* it's even committed | yes (`--no-verify`) — it's a convenience, not a control |
| **Pre-push** | before every `git push` | the **agent guard** (`hooks/pre-push`) · plus `sh scripts/sparkwright prepush` — CI's cheap face, run by hand | safety speed-bump (force-push/push-to-main/destructive) · and: find the red here, not on a runner | yes (`--no-verify` for the hook; the lane is a command you choose to run) |
| **CI** | every PR | the full §14 gate set (lint · types · **full** tests+coverage · build · secret-scan · SBOM · provenance) | the authoritative gate — **not** bypassable | no |

**Keep them layered, not redundant.** Pre-commit runs *fast* checks on *changed* files only (sub-10s is the target) — if it gets slow, people disable it. The *full* suite, coverage gate, and supply-chain gates live in CI where slowness is acceptable. The pre-push *hook* is the guard, not a test runner — the parity lane below is a separate, deliberate command (minutes, not seconds), run once before the branch's one push rather than on every commit.

## The before-push tier — `sparkwright prepush`

One command, no arguments, before the branch's one push:

```sh
sh scripts/sparkwright prepush            # = sh conformance/prepush-lane.sh
```

What it runs is derived from `ci.yml` at run time, not hand-curated: the lane runs what it derived serially, under `dash` (CI's `/bin/sh`), in a scrubbed environment (`GH_*`/`GIT_*`/`KIT_*` unset, an empty `HOME`, `LC_ALL=C`), and writes nothing in the repo. A tokenizer-independent census (`sh scripts/sparkwright prepush --census`) reds when a `conformance/` mention in `ci.yml` is neither derived nor explained by a row in `conformance/prepush-twins.tsv`.

**What the default runs.** The default proves the change's *own surface*, not CI parity:
- scoped lint: `shellcheck.sh --listed` on the listing's shell files (the full shellcheck lock stays in CI and `--warranted`);
- the secret scan of the branch's range (`core-secretscan`, the scan CI runs); a missing `gitleaks` is UNVERIFIED and blocks, never a skip;
- the touched selftests (`selftest-hermetic.sh --touched`);
- the board gates, when `BACKLOG.md` is touched;
- the scoped parse-lint arm (`core-parselint`);
- the twins, among them `review-lane --pre-push` and `loop-state --head`;
- the touched-readers arm: it fills a time budget with the CI-derived checks, red-history checks first and then by measured time (they are not selected by your change), and prints the rest as a `CI-ONLY (paste into the PR):` block with each line's red cost.

The rest of the ~81-86 CI-derived `core-live` checks no longer run by default; one note line says how many, and that `--warranted` and CI run them.

**The recipe is one command: run `sh scripts/sparkwright prepush` (the default) once on the final head, push once, and CI is the net**. Do not re-run by hand what the default already covers. It runs under `dash` on your machine; BSD-versus-GNU divergence (macOS vs Linux) is CI's to catch. If CI goes red and the cause is understood, fix and push again.

**`--warranted` is optional.** Recommended only when a CI red is expensive to redo: CI takes longer than ~30 min, or the change edits a shared library many checks read (for example `conformance/backlog-lib.sh`, `conformance/version-helpers.sh`, `.claude/hooks/guard-core.sh`). When in doubt, don't, but a change to the guard or secret-scan is never a case for doubt: run `--warranted`. The measurement behind this (2026-10-03, every `--warranted` line in the preceding week's review records): about 15 slices at 45-75 min per run; 2 real catches (a mass-budget overrun; a green-on-clone red plus mass budget and backlog presence), both also red in CI; one run wasted 78 min with no verdict; a CI round is about 25-40 min, plus re-binding review and GO records to the new SHA. On that evidence `--warranted` breaks even at best.

**What it recommends.** The expensive arms (`--green-on-clone`, `--exports`, `--non-vacuity <check>`, `--slow`) never run without a flag. The default ends with a recommendation block that names the arms this delta warrants and never runs one; a docs-only delta warrants nothing.

**Heavy work is serialised.** A second run on the same machine waits for the heavy-arm lock; if it cannot take the lock, its heavy units are UNVERIFIED, never OK, and the memory floor is re-read after a wait. The holder note beside the lock is display only. The `--warranted` pass cache is a local convenience, never evidence, and CI never reads it. The board-gate arm closes the board-gate gap only, not general `verify.sh` parity.

**The verdict is the last line**, always, and never imitates `verify.sh`'s `RESULT:`:
`PARITY-CORE: OK` · `PARITY-CORE: FAIL` · `PARITY-CORE: UNVERIFIED (<reason>)`. A bare `OK` means `--warranted` with everything executed; the default run prints `PARITY-CORE: OK (own surface — N CI-derived core-live check(s) not run; --warranted and CI run them)`; `--warranted` with cache skips prints `PARITY-CORE: OK (K arm(s) from cache, not executed this run)`; on a hosted-tracker tree each `loop-state` / `backlog-presence` twin whose only failure is NOT ENFORCED reads `N/A` and the OK gains the clause `TN board-bound twin(s) NOT ENFORCED locally — CI binds them`. A crashed unit that passed its one serial re-run (below) adds the clause `N unit(s) crashed and passed on one serial re-run: <names>`; the UNVERIFIED lines take `; N crash re-run(s): <name> (<outcome>)` inside their parentheses, and the FAIL line becomes `PARITY-CORE: FAIL (N crash re-run(s): <name> (<outcome>)…)` only when a re-run fired (otherwise it is bare, as above). Strict is the default (`--require` is the explicit spelling of it); `--best-effort` moves the exit code to 0 and leaves the verdict line reading what it reads.

**A crashed check gets one named re-run (macOS, the kit's own tree).** Apple's `/bin/dash` sometimes crashes at launch, so a check can crash for no reason of its own, and a crash is never a pass. For a `core-selftest`, `core-live`, touched-reader or twin unit whose first run crashed (a crash signal, a whole crash line, or, for a selftest, the harness's own face-crash line), the core runs the same check once more, straight away and alone. The first run's whole output is printed first. Only a clean re-run reads OK, and its row ends `(crash re-run: the first run crashed: <evidence>; first run <s> s)`; a re-run that is not clean reads the row the site prints for that outcome, with a re-run clause, and a reader killed on its re-run reads UNVERIFIED crashed. At most 3 re-runs per run and one per check; none is cached or timed. Heavy arms, board gates, the secret scan, the lint arms, `adopter-told` and `secret-scan-wired` are never re-run, and an adopter's tree does not re-run yet. The run log (`--log-report`) records the first run as `CRT`, a clean re-run as `CRR`, and each end record carries `crt=` and `crr=`. CI grades these checks on Linux (for a twin, its CI-equivalent job).

**When CI is red.** CI must be green to merge. A failure does not by itself stop the run; once its root cause is understood, stopping the run, fixing, and re-running is the operator's judgment — until CI succeeds.

**The honest ceiling, in one sentence:** a `--warranted` green with no cache skips proves that *what the lane derived from `ci.yml` ran green under `dash`, scrubbed, on this machine*; the default run's green (`PARITY-CORE: OK (own surface — …)`) covers the change's own surface only; an arm served from cache was not executed this run — not parity with the runner's kernel, CPU count or timing, not the untouched selftests, not the heavy arms you skipped, and never a skipped reviewer.

The mechanics (the lock, the cache keys, the board arm, the touched-readers budget) are in the header of `conformance/prepush-lane.sh` and its `--help`.

## Reproduce a CI red — `prepush --job <ci-job-id>`

When one CI job is red, run just that job's steps instead of the whole lane:

```sh
sh scripts/sparkwright prepush --job conformance-docs-1      # the job id is its key in the workflow file
```

- **What it runs.** Exactly what the lane derives from that one job of `ci.yml` (the same derivation as above), plain and in file order. It is not the touched subset: every `--selftest` line of the job runs, touched or not, as CI runs it. A heavy line runs behind the heavy-arm lock and the memory floor, under its row's `budget-s`. A twin row that accounts a step of the job runs too.
- **What it names, never skips.** A step the lane cannot run prints `CI-ONLY: <what> — <reason>`. The last line is `PARITY-JOB <id>: PASS` (rc 0; it reads `PASS (K step(s) name no conformance script: not run here)` when the job has such steps), `PARTIAL (N run green; M CI-only: <reasons>)`, `RED (…)` or `UNVERIFIED (…)` (rc 1). **PARTIAL is not green**: it says part of the job ran. A job that ran nothing is `UNVERIFIED`, never `PASS`. `--best-effort` moves the rc to 0 and changes no word.
- **Shards and joins.** A matrix (shard) job runs its unsharded arm once, with no `--shard` operand: the arm `SHARD_ARMS` in `conformance/prepush-lane.sh` names for it (the touched selftests, the green-on-clone arm or the agent-autonomy heavy row). A shard with no arm (`cf-verify-enforced-shard`, `non-vacuity`, the `artifact-gate` shards) is `CI-ONLY`, and the line names the command to run by hand (a person, or CI; refused for agents in a dev clone). A shard job's map label still applies: a `partial` or `ci-only` row reads `PARTIAL` even when its arm is green, and the `selftests` arm adds a CI-only item for the untouched selftests. A join whose label below is `aggregator` runs each of its legs (the needs named `<id>-<n>`) as a job of its own, and names every other need `CI-ONLY`.
- **The ceiling.** A step that never names `conformance/` (an action, a `gh` call, a `scripts/` call) is invisible to the lane, so a `PASS` does not cover it. The run prints how many such steps the job has (`not a conformance step (not run, not graded here): K`). Only a job of `ci.yml` is derived; a job of any other workflow is `CI-ONLY` today.
- **Who can type it.** `--job` is an argument of the lane. In a dev clone the guard admits `prepush` only bare, with `--warranted` or with `--slow` (G1, `docs/operations/runtime-guards.md`), so **an agent in a dev clone cannot type `--job` until SWAS-1455 widens G1**. A person at a terminal can.
- **The table.** One row per job of every PR-triggered workflow: how far `--job` reaches it, and why not all the way. The commands are never written here; the lane derives them. The table below is rendered from `conformance/ci-local-map.tsv`, and `sh scripts/sparkwright prepush --census` reds when it differs, byte for byte, or when a row is missing, stale or mislabelled. Edit the TSV, never this block.

<!-- ci-local-map:begin -->
| workflow | job | local | reason |
|---|---|---|---|
| ci.yml | `gate` | ci-only | forge-api: gh api reads the PR and its events; the base commit ci-gate-state decides |
| ci.yml | `changes` | ci-only | forge-api: gh api PR files and run and jobs JSON; writes the job outputs |
| ci.yml | `conformance-core` | partial | base-commit: union-ratchet needs the PR base; the rest runs under --job |
| ci.yml | `h2-face` | partial | cross-job-artifact: matrix face leg, uploads records for h2-hermetic; unsharded = touched selftests |
| ci.yml | `h2-hermetic` | ci-only | cross-job-artifact: joins the face records |
| ci.yml | `conformance-docs-1` | job | - |
| ci.yml | `conformance-docs-2` | partial | forge-api: security-channel-live needs a token; the incept loop is a block |
| ci.yml | `conformance-docs` | partial | aggregator: shard-join of the two legs; --job runs conformance-docs-1 and -2 |
| ci.yml | `records-checks` | job | - |
| ci.yml | `conformance-selftests-1` | partial | linux-sandbox: guard-wired --sandbox-enforce needs bwrap and sysctl |
| ci.yml | `conformance-selftests-2` | partial | not-derived: scripts/ selftest steps are outside what the lane derives |
| ci.yml | `conformance-selftests-3` | partial | not-derived: the gh-tls selftest is a scripts/ step outside what the lane derives |
| ci.yml | `conformance-selftests-4` | partial | vendor-tool:semgrep: the SAST parse-coverage step; scripts/ steps are not derived |
| ci.yml | `conformance-selftests` | partial | aggregator: shard-join; --job runs legs 1-4; the --legs check is a twin |
| ci.yml | `cf-doctor` | job | - |
| ci.yml | `cf-export` | ci-only | not-derived: the steps carry a step-level if on a changes output |
| ci.yml | `cf-verify-enforced-shard` | ci-only | cross-job-artifact: matrix shard; unsharded = verify.sh --require |
| ci.yml | `cf-verify-enforced` | ci-only | cross-job-artifact: merges the shard records |
| ci.yml | `cf-goc-rows` | partial | cross-job-artifact: matrix shard; unsharded = the green-on-clone arm |
| ci.yml | `cf-goc-battery` | partial | cross-job-artifact: as cf-goc-rows |
| ci.yml | `cf-green-on-clone` | ci-only | cross-job-artifact: joins the rows and battery records |
| ci.yml | `cf-export-claims` | ci-only | not-derived: a step-level if on a changes output; the --exports arm runs it |
| ci.yml | `cf-claims` | partial | forge-api: the drift-green input comes from the drift-watch runs API |
| ci.yml | `guard-battery-shard` | partial | cross-job-artifact: matrix shard; unsharded = the agent-autonomy heavy row |
| ci.yml | `guard-battery` | ci-only | cross-job-artifact: joins the shard records and grades the cells |
| ci.yml | `guard-delta` | ci-only | base-commit: the pristine guard core comes from HEAD^1 |
| ci.yml | `boundary-redteam` | ci-only | linux-sandbox: pinned sandbox runtime, bwrap, sysctl |
| ci.yml | `conformance` | ci-only | aggregator: the required aggregator over needs |
| ci.yml | `ci-time-report` | ci-only | forge-api: gh api run jobs |
| ci.yml | `nightly-report` | ci-only | schedule-only: gh issue create and comment |
| ci.yml | `non-vacuity` | ci-only | cross-job-artifact: matrix shard; unsharded = non-vacuity.sh |
| ci.yml | `bootstrap` | ci-only | not-derived: git archive, incept and inception-done run in one block |
| ci.yml | `secret-scan` | partial | vendor-tool:gitleaks: binary download; the range scan runs locally |
| ci.yml | `sast` | partial | vendor-tool:semgrep: the network ruleset step; the sites check runs locally |
| ci.yml | `sbom` | ci-only | vendor-tool:uv: setup-uv, export, incept |
| ci.yml | `artifact-gate-shard` | ci-only | cross-job-artifact: matrix shard inside an incepted artifact |
| ci.yml | `artifact-gate` | ci-only | cross-job-artifact: verify --merge join |
| ci.yml | `artifact-gate-gitlab-shard` | ci-only | cross-job-artifact: as artifact-gate-shard |
| ci.yml | `artifact-gate-gitlab` | ci-only | cross-job-artifact: join |
| ci.yml | `artifact-gate-brownfield-shard` | ci-only | cross-job-artifact: as artifact-gate-shard |
| ci.yml | `artifact-gate-brownfield` | ci-only | cross-job-artifact: join, PP-NEG, upload |
| ci.yml | `a1-premise` | ci-only | not-derived: scripts/a1-premise.sh steps, runnable by hand |
| ci.yml | `a1-premise-full` | ci-only | not-derived: as a1-premise, over every other profile |
| ci.yml | `plant-proof` | ci-only | cross-job-artifact: planted-tree proof over merged records |
| ci.yml | `shape-c-proof` | ci-only | cross-job-artifact: as plant-proof |
| ci.yml | `aa-undef-proof` | ci-only | cross-job-artifact: unset-defer agent-autonomy |
| ci.yml | `repo-ownership` | partial | not-derived: the second step runs on an export in a block |
| ci.yml | `docs-links` | partial | not-derived: the changelog fragment check is a scripts/ step in a block |
| ci.yml | `backlog-presence` | partial | forge-api: PR number and live contexts; the twin runs locally |
| ci.yml | `threat-obligation` | job | - |
| ci.yml | `uat-obligation` | job | - |
| ci.yml | `a11y-obligation` | job | - |
| ci.yml | `ceremony-binding` | partial | forge-api: PR scope and ls-remote; the twin runs locally |
| ci.yml | `review-lane` | partial | forge-api: fetch of refs/pull/N/head; the twin runs locally |
| ci.yml | `loop-state` | partial | forge-api: gh api contexts; the twin runs locally |
| ratification.yml | `control-plane-ratification` | ci-only | forge-api: gh api PR files and reviews |
| branch-protection-live.yml | `branch-protection-live` | ci-only | hosted-secret: the KIT_PROTECTION_READ secret |
| golden-path.yml | `golden-path` | ci-only | vendor-tool:docker: incept, npm, docker build and boot |
| golden-path.yml | `golden-path-profiles` | ci-only | vendor-tool:docker: 6-stack matrix boot |
| golden-path.yml | `go-paths` | ci-only | base-commit: diff from the PR base sha |
| golden-path.yml | `go-first-push` | ci-only | vendor-tool:golangci-lint-action |
| golden-path.yml | `generator-golden-path` | ci-only | not-derived: new-profile runs in an export under a working directory |
| golden-path.yml | `containment-audit` | ci-only | vendor-tool:docker |
| golden-path.yml | `orchestrator-loop` | ci-only | not-derived: a block with scripts/ lines, runnable by hand |
| golden-path.yml | `image-vuln` | ci-only | vendor-tool:trivy-action |
| golden-path.yml | `otlp-backend` | ci-only | vendor-tool:docker: a real OTel collector |
| golden-path.yml | `trace-query` | ci-only | vendor-tool:docker: Jaeger |
| golden-path.yml | `live-flip` | ci-only | vendor-tool:docker |
| adopter-tracker-gates.yml | `tracker-board-gates` | ci-only | hosted-secret: the tracker-live environment and Jira |
| adopter-tracker-gates.yml | `tracker-board-drift` | ci-only | schedule-only: daily cron and dispatch |
<!-- ci-local-map:end -->

## Why it matters for agentic work
An agent's inner loop is the same loop. A fast pre-commit means an agent (or human) gets format/lint/type errors back in seconds instead of waiting on a CI round-trip — **more iterations per minute, fewer broken commits, less wasted CI**. It also keeps the commit history clean (no "fix lint" follow-up commits).

## Per-stack tools → your profile
- **Hook manager:** `pre-commit` (the framework, language-agnostic) · or `husky` + `lint-staged` (JS/TS) · or native `.git/hooks` / `core.hooksPath`.
- **Fast test subset:** run only affected tests — e.g. `vitest related` / `jest --onlyChanged` (JS/TS), `pytest-testmon` (Python), `go test ./<changed-pkg>` (Go), Nx/Turborepo `affected` (monorepos).
- **Format/lint:** the stack's formatter + linter on staged files only (`ruff` / `prettier`+`eslint` / `gofmt`+`golangci-lint` / `rustfmt`+`clippy`).

## What this is — and isn't
Pre-commit is a **recommended accelerator, not a gate** (it's `--no-verify`-able by design — gating on it would just train people to bypass it). The authoritative enforcement stays in CI (§14) and the guard (pre-push). `sh scripts/sparkwright prepush` is the same kind of thing — a command you choose to run, whose rc no gate consumes today; it buys iterations, not authority. This tier exists purely to make the fast path *fast*.
