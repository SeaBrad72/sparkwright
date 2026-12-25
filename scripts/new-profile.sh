#!/bin/sh
# new-profile.sh — scaffold a new stack profile so an unsupported stack is a guided,
# validated workflow (START-HERE.md §2B; the kit is never limited to pre-written stacks).
# Usage: sh scripts/new-profile.sh <stack-name>
#        sh scripts/new-profile.sh --selftest
# Creates profiles/<stack>.md (from _TEMPLATE.md) + profiles/<stack>/{ci.yml,CODEOWNERS,BRANCH-PROTECTION.md}.
# The stub ci.yml is CONFORMANT on creation: SHA-pinned actions, a checksum-verified gitleaks binary,
# and a separate visibility-gated provenance job (passes action-pinning.sh + provenance-precondition.sh
# + ci-gates.sh). Companions are emitted INLINE (no cross-profile dependency), so generation works in
# any --profile export. Fill the 11 sections + the TODO run commands, then run
# `sh conformance/profile-completeness.sh` to validate.
# What it changes: Creates profiles/<stack>.md + profiles/<stack>/{ci.yml,CODEOWNERS,BRANCH-PROTECTION.md} from the templates.
# Guardrails: Rejects a non-slug name and refuses an existing profile (no clobber); run from the repo root; cleans up a partial scaffold on failure; the stub ci.yml conforms on creation.
set -eu

# --selftest (SWAS-1008 slice 5): scaffold a stub into a temp root, put the shipped GitLab shape beside it, and run the K5 lock
# (verify-enforced-wired.sh --fleet, incl. the step-order lock) on it. A stub that lacks the standard kit-owned block (the
# unmarked block this script emitted before) must red. Run from the kit root.
if [ "${1:-}" = "--selftest" ]; then
  _np_self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
  _np_root=$(pwd)
  if [ ! -f "$_np_root/conformance/verify-enforced-wired.sh" ] || [ ! -f "$_np_root/profiles/_TEMPLATE.md" ]; then
    echo "new-profile --selftest: FAIL (run from the kit repo root)"; exit 1
  fi
  _np_t=$(mktemp -d) || { echo "new-profile --selftest: FAIL (no tmpdir)"; exit 1; }
  trap 'rm -rf "$_np_t"' EXIT
  [ -f profiles/go/ci.yml ] || { echo "new-profile --selftest: FAIL (profiles/go/ci.yml, the shipped block the stub is held to, is absent)"; exit 1; }
  mkdir -p "$_np_t/good/profiles/b" "$_np_t/good/profiles/ref" "$_np_t/mut/profiles/b" "$_np_t/mut/profiles/ref" "$_np_t/mut2/profiles/b" "$_np_t/mut2/profiles/ref" "$_np_t/mut2/profiles/zz-stub"
  cp profiles/go/ci.yml "$_np_t/good/profiles/ref/ci.yml"
  cp profiles/_TEMPLATE.md "$_np_t/good/profiles/_TEMPLATE.md"
  ( cd "$_np_t/good" && sh "$_np_self" zz-stub > "$_np_t/scaffold.out" 2>&1 ) || { cat "$_np_t/scaffold.out"; echo "new-profile --selftest: FAIL (the scaffold itself failed)"; exit 1; }
  printf 'conformance-aggregate:\n  stage: verify\n  script:\n    - unset KIT_GUARD_BATTERY_REF\n    - sh conformance/verify.sh --require\n' > "$_np_t/good/profiles/b/ci.gitlab-ci.yml"
  printf '3.232.0\n' > "$_np_t/good/VERSION"; printf '## [3.232.0] - fixture\n' > "$_np_t/good/CHANGELOG.md"
  sh "$_np_root/conformance/verify-enforced-wired.sh" --fleet --root="$_np_t/good" --expect-github=2 --expect-gitlab=1 > "$_np_t/good.out" 2>&1 \
    || { cat "$_np_t/good.out"; echo "new-profile --selftest: FAIL (the K5 lock rejects a freshly scaffolded stub)"; exit 1; }
  # the mutant: the stub without the kit:owned markers (the block this script emitted before); the lock must red, and name the block
  cp "$_np_t/good/profiles/b/ci.gitlab-ci.yml" "$_np_t/mut/profiles/b/ci.gitlab-ci.yml"; cp "$_np_t/good/VERSION" "$_np_t/good/CHANGELOG.md" "$_np_t/mut/"
  cp "$_np_t/good/profiles/ref/ci.yml" "$_np_t/mut/profiles/ref/ci.yml"
  mkdir -p "$_np_t/mut/profiles/zz-stub"
  sed '/kit:owned changed-listing/d' "$_np_t/good/profiles/zz-stub/ci.yml" > "$_np_t/mut/profiles/zz-stub/ci.yml"
  if cmp -s "$_np_t/good/profiles/zz-stub/ci.yml" "$_np_t/mut/profiles/zz-stub/ci.yml"; then echo "new-profile --selftest: FAIL (the unmarked-block mutant changed nothing)"; exit 1; fi
  if sh "$_np_root/conformance/verify-enforced-wired.sh" --fleet --root="$_np_t/mut" --expect-github=2 --expect-gitlab=1 > "$_np_t/mut.out" 2>&1; then
    echo "new-profile --selftest: FAIL (the lock accepted a stub with no kit-owned block)"; exit 1
  fi
  grep -q 'kit:owned' "$_np_t/mut.out" || { cat "$_np_t/mut.out"; echo "new-profile --selftest: FAIL (the mutant went red but not for the missing kit-owned block)"; exit 1; }
  # the second mutant: one word of a comment inside the stub's block changed; the identity lock (the block is byte-identical to the shipped profile's) must red and name itself
  cp "$_np_t/good/profiles/b/ci.gitlab-ci.yml" "$_np_t/mut2/profiles/b/ci.gitlab-ci.yml"; cp "$_np_t/good/VERSION" "$_np_t/good/CHANGELOG.md" "$_np_t/mut2/"
  cp "$_np_t/good/profiles/ref/ci.yml" "$_np_t/mut2/profiles/ref/ci.yml"
  sed 's/Default branch only (security S2)/Default branch only (security S3)/' "$_np_t/good/profiles/zz-stub/ci.yml" > "$_np_t/mut2/profiles/zz-stub/ci.yml"
  if cmp -s "$_np_t/good/profiles/zz-stub/ci.yml" "$_np_t/mut2/profiles/zz-stub/ci.yml"; then echo "new-profile --selftest: FAIL (the one-byte mutant changed nothing)"; exit 1; fi
  if sh "$_np_root/conformance/verify-enforced-wired.sh" --fleet --root="$_np_t/mut2" --expect-github=2 --expect-gitlab=1 > "$_np_t/mut2.out" 2>&1; then
    echo "new-profile --selftest: FAIL (the lock accepted a stub whose block differs from the shipped block)"; exit 1
  fi
  grep -q 'not byte-identical' "$_np_t/mut2.out" || { cat "$_np_t/mut2.out"; echo "new-profile --selftest: FAIL (the one-byte mutant went red but not for the identity lock)"; exit 1; }
  echo "OK: new-profile selftest — a freshly scaffolded stub passes the K5, step-order and identity locks against a shipped profile; a stub with no kit-owned block reds it, and so does one differing by a word"
  exit 0
fi

STACK="${1:-}"
[ -n "$STACK" ] || { echo "usage: new-profile.sh <stack-name>" >&2; exit 2; }
case "$STACK" in
  *[!a-z0-9._-]*|.*|-*) echo "error: stack name must be a simple slug — lowercase a-z, 0-9, '.', '_', '-', not starting with '.' or '-' (e.g. go, dotnet, java-spring)" >&2; exit 2 ;;
esac
[ -f profiles/_TEMPLATE.md ] || { echo "error: run from the kit repo root (profiles/_TEMPLATE.md not found)" >&2; exit 1; }
if [ -e "profiles/${STACK}.md" ] || [ -e "profiles/${STACK}" ]; then
  echo "error: profiles/${STACK}.md or profiles/${STACK}/ already exists — choose another name" >&2; exit 1
fi

# Clean up a partial scaffold if any step below fails (so a failed run never strands a
# half-built profile that then blocks retries via the existence guard above).
cleanup() { [ "${OK:-0}" = 1 ] || rm -rf "profiles/${STACK}.md" "profiles/${STACK}"; }
trap cleanup EXIT

esc() { printf '%s' "$1" | sed 's/[&/\\]/\\&/g'; }

# 1. profile.md from the template (title stamped; sections remain [...] to fill)
cp profiles/_TEMPLATE.md "profiles/${STACK}.md"
sed -i.bak "s/\[Stack Name\]/$(esc "$STACK")/" "profiles/${STACK}.md" && rm -f "profiles/${STACK}.md.bak"

# 2. companion dir + CONFORMANT stub ci.yml (pinned actions, gated provenance job)
mkdir -p "profiles/${STACK}"
cat > "profiles/${STACK}/ci.yml" <<'YAML'
# Reference CI pipeline — STUB generated by scripts/new-profile.sh.
# CONFORMANT on creation: SHA-pinned actions, a checksum-verified gitleaks binary, and a separate
# visibility-gated provenance job. Replace each `run:` TODO with your stack's command; do NOT rename
# the gate-* ids (conformance/ci-gates.sh + DEVELOPMENT-STANDARDS.md §14 assert them), keep every
# `uses:` SHA-pinned (action-pinning.sh scopes to the typescript-node reference only — keep pins yourself; generator-golden-path mirrors the inline check), and keep the provenance job visibility-gated
# (conformance/provenance-precondition.sh).
name: CI
on:
  pull_request:
  push:
    branches: [main]
  # The weekly run does NOT re-run the kit's own selftests (the aggregate passes --kit-selftests-on-change, so a run
  # with no changed-path listing skips them; a control-plane change runs them in full; see the "Changed-path
  # listing" step). It also carries this profile's ONLY all-branches secret sweep (the
  # secret-scan step scans a PR's own commits and main's history, and every ref on a schedule): removing
  # the schedule removes that sweep. Its cadence is yours to tune.
  schedule:
    - cron: '23 5 * * 1'
permissions:
  contents: read
# SWAS-274 / SWAS-1081: a newer push to the same pull request cancels its superseded run of this workflow.
# A push, schedule or manual run gets its own run-unique group and is never cancelled. Never re-run a superseded run; re-run the head's.
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' && github.event.action == 'synchronize' }}
jobs:
  ci:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
        with:
          fetch-depth: 0   # full history so the secret scan sees all commits

      # >>> kit:owned changed-listing
      - name: Install pinned shellcheck v0.11.0 (sha256-verified; the runner image's 0.9.0 can run out of memory on the aggregate's lint)
        run: sh scripts/install-shellcheck.sh "$RUNNER_TEMP/sc" && echo "$RUNNER_TEMP/sc" >> "$GITHUB_PATH"
      - name: Shellcheck is the pinned v0.11.0 (fail loudly if not)
        run: sh scripts/install-shellcheck.sh --check
      - name: Clear the changed-path listing (nothing an earlier step wrote may survive to the verify step)
        run: echo "KIT_CHANGED=" >> "$GITHUB_ENV"

      - name: Changed-path listing (default-branch pull request or push)
        # ADOPTER-KIT-SELFTESTS-ON-CHANGE: write the run's changed paths so verify.sh can skip the kit's own
        # selftests when none of them is a control-plane path. A pull request into the default branch lists
        # BASE...HEAD; a push to the default branch lists the TWO-dot BEFORE..SHA (two trees, so a force-push
        # over-lists, the safe direction). Both shas are ENV-BOUND, never interpolated into the script, and
        # must be 40 or 64 hex. The all-zero before of a first push writes no listing and exits here, so that run skips
        # the kit's own selftests (--kit-selftests-on-change). Past that check, a bad sha, a failed diff, an empty diff or a
        # path containing a newline writes the one-line listing `.github/kit-listing-refused`, which verify's literal floor
        # reads as a control-plane path: that run is FULL. A schedule run or any other event gets no listing and skips them.
        # Default branch only (security S2): a PR into another base branch, or a push to another branch, gets no listing,
        # so it skips them too. The clear step above empties KIT_CHANGED, so nothing an earlier step wrote can survive.
        if: (github.event_name == 'pull_request' && github.base_ref == github.event.repository.default_branch) || (github.event_name == 'push' && github.ref == format('refs/heads/{0}', github.event.repository.default_branch))
        env:
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
          BEFORE_SHA: ${{ github.event_name == 'push' && github.event.before || '' }}
        run: |
          z="$RUNNER_TEMP/kit-changed.z"
          refuse() { printf '%s\n' '.github/kit-listing-refused' > "$RUNNER_TEMP/kit-changed.txt" && echo "KIT_CHANGED=$RUNNER_TEMP/kit-changed.txt" >> "$GITHUB_ENV" && exit 0; exit 1; }
          case "$GITHUB_EVENT_NAME" in
            pull_request) base="$BASE_SHA"; range="$BASE_SHA...HEAD" ;;
            push) base="$BEFORE_SHA"; range="$BEFORE_SHA..$GITHUB_SHA" ;;
            *) exit 0 ;;
          esac
          case "$base" in *[!0]*|'') : ;; *) exit 0 ;; esac
          case "$base" in *[!0-9a-f]*|'') refuse ;; esac
          [ "${#base}" -eq 40 ] || [ "${#base}" -eq 64 ] || refuse
          if git diff -z --name-only --no-renames "$range" > "$z" \
            && [ -s "$z" ] && [ "$(tr -cd '\n' < "$z" | wc -c)" -eq 0 ]; then
            tr '\0' '\n' < "$z" > "$RUNNER_TEMP/kit-changed.txt"
            echo "KIT_CHANGED=$RUNNER_TEMP/kit-changed.txt" >> "$GITHUB_ENV"
          else
            refuse
          fi

      - name: Conformance aggregate (required — DEVELOPMENT-STANDARDS.md §14)
        # No `gate-*` id: this is the aggregate, not one of the eight §14 gate ids
        # that conformance/ci-gates.sh REQUIREs. Blocks on the CONTROL battery — `[doc]` failures
        # exit 0 by design (verify.sh's RESULT lines), so a day-one adopter is not blocked by an
        # unwritten RPO/RTO. Placed before toolchain setup because the aggregate is POSIX sh with
        # no toolchain dependency; identical placement across every emitted pipeline is what makes
        # `conformance/verify-enforced-wired.sh --fleet` cheap to lock.
        # KIT_CHANGED is set only by the listing step above (a default-branch pull request or push); empty on
        # a schedule or any unknown. --kit-selftests-on-change makes a run with no listing skip the kit's own
        # selftests (rows N-A, one notice); a listing that names a control-plane path still runs them all.
        # Keep this ONE line (verify-enforced-wired reads it).
        env:
          SW_ANNOTATE: '1'
        run: sh conformance/verify.sh --require --kit-selftests-on-change ${KIT_CHANGED:+--changed "$KIT_CHANGED" --summary-file "$GITHUB_STEP_SUMMARY"}
      # <<< kit:owned changed-listing

      # TODO: add your language/runtime setup action (SHA-pin it, e.g. actions/setup-go@<sha>  # vX)
      - name: Lint
        id: gate-lint
        run: |
          echo "TODO: lint command"
      - name: Type-check
        id: gate-type-check
        run: |
          echo "TODO: type-check / compile command"
      - name: Test + coverage (>=80%)
        id: gate-test
        run: |
          echo "TODO: test + coverage command"
      - name: Build
        id: gate-build
        run: |
          echo "TODO: build command"
      - name: Secret scan
        id: gate-secret-scan
        # History scan via the pinned, checksum-verified gitleaks binary (H4b supply-chain pattern;
        # language-agnostic). Avoids gitleaks-action's PR merge-ref failure mode and needs only
        # contents:read.
        # SCOPE: a pull request scans its own commits (base..head); a push to main scans main's own
        # history; any other event (the weekly schedule, workflow_dispatch) scans every ref. The
        # schedule is therefore your only all-branches sweep: removing it removes that sweep. Without
        # --log-opts gitleaks runs `git log --all`, so one branch's finding would red every PR.
        # Never put --all inside a PR range (it cancels the range). Event fields enter only via env:.
        # OTHER FORGES: scan <target-tip>..<source-head> on change requests, the default branch's HEAD
        # on default-branch pushes, and all refs on a schedule, from a full-depth clone. GitLab:
        # GIT_DEPTH 0 and $CI_MERGE_REQUEST_DIFF_BASE_SHA..$CI_COMMIT_SHA (the shipped GitLab variant, profiles/typescript-node/ci.gitlab-ci.yml, still scans every branch; tracked separately). Elsewhere:
        # `git merge-base origin/<target> HEAD` gives the left side of the range.
        env:
          GL_EVENT: ${{ github.event_name }}
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
        run: |
          GL_VER=8.24.3
          curl -sSfL "https://github.com/gitleaks/gitleaks/releases/download/v${GL_VER}/gitleaks_${GL_VER}_linux_x64.tar.gz" -o /tmp/gitleaks.tgz
          echo "9991e0b2903da4c8f6122b5c3186448b927a5da4deef1fe45271c3793f4ee29c  /tmp/gitleaks.tgz" | sha256sum -c -
          tar -xzf /tmp/gitleaks.tgz -C /tmp gitleaks
          case "$GL_EVENT" in
            pull_request) GL_SCOPE="$BASE_SHA..HEAD" ;;
            push)         GL_SCOPE="HEAD" ;;
            *)            GL_SCOPE="--full-history --all" ;;
          esac
          if [ "$GL_EVENT" = pull_request ]; then
            { echo "$BASE_SHA" | grep -Eqx '[0-9a-f]{40}([0-9a-f]{24})?' \
              && git rev-parse -q --verify "$BASE_SHA^{commit}" >/dev/null; } \
              || { echo "secret-scan: PR range not resolvable in this checkout; refusing to guess a range"; exit 1; }
            [ -n "$(git rev-list -n 1 "$BASE_SHA..HEAD")" ] \
              || { echo "secret-scan: PR range is empty; refusing to report a scan of nothing"; exit 1; }
          fi
          # shellcheck disable=SC2086  # deliberate: the all-refs scope is TWO words and must split for rev-list.
          echo "secret-scan scope ($GL_EVENT): $GL_SCOPE ($(git rev-list --count $GL_SCOPE 2>/dev/null || echo '?') commits)"
          /tmp/gitleaks git . --no-banner --redact --log-opts="$GL_SCOPE"
      - name: Dependency vulnerability scan
        id: gate-dep-scan
        run: |
          echo "TODO: dependency vulnerability scan (TS reference uses 'npm audit --omit=dev --audit-level=high'; python: 'pip-audit')"
      - name: Generate SBOM (CycloneDX)
        id: gate-sbom
        # TODO: SBOM generation. See profiles/typescript-node/ci.yml for a worked example
        # ('npx @cyclonedx/cyclonedx-npm …'). Python footgun: cyclonedx-py ships in 'cyclonedx-bom',
        # so use 'uvx --from cyclonedx-bom cyclonedx-py … --output-file sbom.json'.
        run: |
          echo "TODO: SBOM generation command"
      - name: Upload build artifact (for provenance)
        if: github.event_name == 'push' && github.ref == 'refs/heads/main'
        uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02  # v4
        with:
          name: build-artifact
          path: dist/**          # TODO: your built artifact path
          if-no-files-found: error

      # Attestation needs a public repository or GitHub Enterprise Cloud: say so when the provenance job below skips.
      - name: Build provenance skipped (notice)
        if: github.event_name == 'push' && github.ref == 'refs/heads/main' && github.event.repository.private != false && vars.KIT_ATTEST_PRIVATE != 'true'
        run: |
          echo "::notice::Build provenance skipped: attestations on a private repository need GitHub Enterprise Cloud; set KIT_ATTEST_PRIVATE once you have it"

  # NOTE (provenance precondition): GitHub offers artifact attestations on PUBLIC repositories, and on
  # private or internal ones only with GitHub Enterprise Cloud, so this job is gated to run only where it
  # can pass — otherwise `main` would go red on first merge with no in-repo explanation. To enable it:
  # make the repo public, or, if you have Enterprise Cloud, set the KIT_ATTEST_PRIVATE variable to true
  # (a repository or organization variable). A notice names the cause wherever it is skipped. Where the
  # gate does not apply to you, record a dated `na` for gate-provenance in conformance/gate-dispositions.txt.
  provenance:
    needs: ci
    if: github.event_name == 'push' && github.ref == 'refs/heads/main' && (github.event.repository.private == false || vars.KIT_ATTEST_PRIVATE == 'true')
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      id-token: write       # scoped to this push-only job (build-provenance attestation)
      attestations: write
    steps:
      - uses: actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093  # v4
        with:
          name: build-artifact
          path: build-artifact
      - name: Attest build provenance
        id: gate-provenance
        uses: actions/attest-build-provenance@ef244123eb79f2f7a7e75d99086184180e6d0018  # v1
        with:
          subject-path: build-artifact/**
YAML

# 3. governance companions — emitted INLINE (no cross-profile dependency, so generation works in any
#    --profile export, e.g. one that pruned profiles/typescript-node/). COPY & ADAPT placeholders.
cat > "profiles/${STACK}/CODEOWNERS" <<'EOF'
# Reference CODEOWNERS — copy & adapt for this stack profile.
# COPY & ADAPT: copy to .github/CODEOWNERS (or repo root). Routes review so the
# builder is never the sole reviewer/merger (DEVELOPMENT-PROCESS.md §2, §12).
# Replace @your-org/* with real teams.

*            @your-org/engineering
/.github/    @your-org/platform
/profiles/   @your-org/platform
EOF

cat > "profiles/${STACK}/BRANCH-PROTECTION.md" <<'EOF'
# Branch Protection — reference setup (copy & adapt for this stack profile)

Enforces the §14 contract at the repo boundary: `main` protected, green CI to merge, builder ≠ sole merger. COPY & ADAPT — replace `OWNER/REPO` and team handles. `REQUIRED-CHECKS.md` (stamped from `templates/REQUIRED-CHECKS-TEMPLATE.md` at incept), not this file, is the source of truth `conformance/branch-protection.sh` and `scripts/branch-protection-apply.sh` read — declare your required contexts there.

## What to require
- The status-check contexts declared in `REQUIRED-CHECKS.md`. **Inception declares the six it installs** — `ci`, `control-plane-ratification`, `backlog-presence`, `ceremony-binding`, `loop-state`, `identity-owner` — so the gates the kit installs become the gates your protection requires **once you bind them** (`--apply`); `inception-done` names any still unbound until then. The block below is paste-ready; opt-ins you add by hand:
  ```
  ci
  control-plane-ratification
  backlog-presence
  ceremony-binding
  loop-state
  identity-owner
  # ^ the six above are what incept declares: ci = every profile's CI job key; ratification.yml; adopter-gates.yml x3; identity-owner = adopter-identity-owner.yml
  # provenance             <- uncomment once this profile's ci.yml gates on SLSA provenance
  # image-provenance       <- uncomment once this profile builds + attests a container image
  # <add-your-check-here>
  ```
  ⚠️ `loop-state` is bound because it **enforces**: `.github/workflows/adopter-gates.yml` ships `LOOP_STATE_MODE: enforce` (since 2026-08-30). If you opt out to `observe`, **unbind this context in the same edit** — in observe mode the job always exits 0 and GitHub treats that as satisfying a required check, so you would be left requiring a gate that enforces nothing.
- Optional, continuous detection (fork-neutral): a cron + `workflow_dispatch`-only workflow running `sh conformance/branch-protection.sh --require` under a fine-grained `Administration: read` PAT secret reds when a declared context is unbound. **No `pull_request` trigger** — fork PRs get no secret and would red forever, and a PR head could print the token. Detection, not prevention; rulesets are the preventing shape.
- At least 1 approving review from someone other than the author.
- Stale approvals dismissed on new commits.
- Branch up to date before merge.
- (Org/plan-dependent) CODEOWNERS review required; self-merge disallowed.

## Apply it
`sh scripts/branch-protection-apply.sh` reads `REQUIRED-CHECKS.md` and shows the diff by default (no mutation). Run it **after** the CI workflow has run at least once (so its check names are registered):
- **`--apply`** POSTs only the missing contexts via GitHub's ADDITIVE `.../protection/required_status_checks/contexts` endpoint — every other protection setting is left untouched.
- **`--replace`** performs the one-time full-object PUT that ESTABLISHES protection on a brand-new repo (reviews + `enforce_admins` + the declared contexts together) — it OVERWRITES every existing setting, resetting the non-context settings to the solo-owner defaults `enforce_admins:false` · `required_approving_review_count:1` · `require_code_owner_reviews:false` (see the note below), so it sits behind its own typed, tty-gated confirmation (piped input, e.g. `yes REPLACE |`, can never drive it). Use it once at setup; prefer `--apply` afterwards.

A single manual additive call (no script) looks like:
```bash
gh api --method POST repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=ci'
```

Once `profiles/adopter-gates.yml` is installed (Inception) and you want to require its checks, the same additive call per context:
```bash
gh api --method POST repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=backlog-presence'
gh api --method POST repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=ceremony-binding'
# loop-state enforces as shipped; unbind it if you ever set LOOP_STATE_MODE back to observe.
gh api --method POST repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=loop-state'
```

> "Builder ≠ sole merger" is enforced by required reviews + CODEOWNERS. GitHub cannot strictly forbid every user from merging their own PR on all plans; on GitHub Enterprise use rulesets / required reviewers. Document the policy in the project `CLAUDE.md` regardless.

> **Solo + agent-authored track:** the apply script's `--replace` payload already sets `"enforce_admins": false` so the owner can admin-merge their own PR (`gh pr merge --admin`) — the audit-trailed self-ratification of `START-HERE.md`'s solo/lite track — and `"require_code_owner_reviews": false`, because **GitHub forbids self-approval**: while the sole owner is also the sole code owner, a required code-owner review is structurally unsatisfiable (the PR stays BLOCKED with green CI; only `--admin` clears it). Flip to the team profile (`sh scripts/branch-protection-apply.sh --replace --team`: `enforce_admins:true` + code-owner review together) only once a second reviewer exists. See [`docs/operations/review-lane.md`](../../docs/operations/review-lane.md) "Solo + agent-authored PRs".
EOF

OK=1   # all files created; the EXIT trap will keep them

cat <<EOF
Scaffolded:
  profiles/${STACK}.md
  profiles/${STACK}/ci.yml          (conformant stub — pinned actions, gated provenance, passes ci-gates)
  profiles/${STACK}/CODEOWNERS
  profiles/${STACK}/BRANCH-PROTECTION.md

Next:
  1. Fill all 11 sections in profiles/${STACK}.md (replace every [...]).
  2. Replace each TODO 'run:' in profiles/${STACK}/ci.yml with your stack's real command
     (keep the gate-* ids, keep every uses: SHA-pinned, keep the provenance job visibility-gated).
  3. Validate:  sh conformance/profile-completeness.sh
  4. Record the choice as ADR-000 and select this profile at Inception.
EOF
