# [Finding Title] — Remediation Note

> **How to use this note.** No kit gate reads it. One note per scanner finding remediated in a team repo in contributor mode (`docs/adoption/contributor-mode-workflow.md`, "Remediating scanner findings"). Four fields, in plain language. Paste it in the team tracker ticket and in the PR description. Label each claim measured or attested. Label an estimate [E].

> **Warning. Read before you paste.**
> - Never paste a secret value. Cite its location or fingerprint, and rotate it.
> - No working exploit payload and no PII in the note.
> - If the repo or the tracker is visible beyond the team, follow the team's security or private-disclosure process before any public PR.
> - Keep the reproducing test minimal.

**Finding ID:** [the scanner's id] · **Severity:** [Critical / High] · **Tracker ticket:** [the team tracker's key] · **PR:** [link]

## 1. Finding

> What the scanner reported: the rule or id, the file and line, and the affected behaviour.

[...]

## 2. Root cause

> Why the defect exists in the code. Name the cause, not the symptom.

[...]

## 3. Fix

> What changed and why it closes the cause. Name the files touched. If the fix edits `.github/workflows/`, say the person applied it from the agent's patch ("workflow change applied by the person").

[...]

## 4. Reproducing test

> A test that fails before the fix and passes after it. Give its path and the command that runs it, with the result before and after.

[...]
