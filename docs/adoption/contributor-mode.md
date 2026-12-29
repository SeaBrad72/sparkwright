# Contributor Mode: Using the Kit Alone Inside a Team Repo

This guide is for one person who adopts the kit **only for themselves**, inside a repo whose team does not use the kit. "The person" below means any contributing adopter. Teams that adopt the kit for the whole repo follow `brownfield.md` instead.

Contributor mode is a guard mode, not a copy of the kit into the team's repo. The kit stays in its own checkout. The agent works in a clone of the team's repo, and the guard holds it to the rules below.

This guide describes what the contributor-mode guard (SWAS-1295, P3b) does and what you must do. Claims about the sandbox overlay are marked [E] (estimate or design intent). The sandbox cells that prove them are person-run steps in the guard-verification recipe. They must pass before the first live use.

## 1. What contributor mode is

- The agent pushes **only branches its own clone created**. It never pushes a teammate's branch, a deploy branch or the trunk.
- It opens pull requests as **Drafts**. It marks its own Draft ready with `sparkwright ready <n>`, which refuses unless the checks in `scripts/contrib-ready.sh` pass (the PR is its own, same-repo, and its head is in the push ledger). It never merges.
- It does not merge, review, approve or comment through raw `gh` calls.
- The guard decides all of this from facts the agent cannot write: a pin you create, the guard's own checkout, and a list of adopted remotes you keep. It never decides from the clone's files or tracking refs.
- The guard makes no network call. The forge's server-side lease is the last check on every push.
- Adopted mode (a repo that has adopted the kit) is unchanged, except that every push now has its effective destination judged in every mode.

## 2. Credentials: the guidance

A contributor session holds **no long-lived personal credentials**. This is the control that holds the one route the guard cannot close: sandboxed code can read a non-forge credential, and the agent can relay what it reads.

- **The agent has its own agent account.** Its forge rights are pushing branches and opening PRs, and nothing more.
- **It has its own narrow cloud role.** Its credentials renew themselves. When the work needs no cloud access, it has none.
- **Granting that account access to a team repo is the team's or the organization's decision.** It is not the kit's, and not yours alone. Ask the team before you start.
- Do not keep a personal cloud key, a standing token or a long-lived SSO session in the environment or the home directory of a contributor session.

The guard adds belts, not holders:

- In contributor mode, no tool may read or pass a credential file. The default list covers `~/.ssh`, `~/.config/gh`, `~/.netrc`, `~/.git-credentials`, `~/.config/git/credentials`, `~/.aws`, `~/.npmrc`, `~/.docker/config.json`, `~/.kube`, `~/.pypirc` and `~/.config/gcloud`. You can extend it in `~/.sparkwright/credential-locations`.
- A scan denies full token shapes in text the agent sends out (PR text, branch names, file writes, fetches, MCP inputs).
- Where the team's repo has push protection (secret scanning on push), it is a further layer. The kit does not verify that it is on.

## 3. What it costs you

Each cost below falls on you, the kit user, not on your teammates. The design owner accepted them as understood risks of working in someone else's code.

**Pushes and PRs**

- An unpinned clone gets no agent push. You run `contribute init` first (section 6).
- A push to any remote other than the pinned one is yours to make. So is a push of a branch you made by hand, or one a teammate or "Update branch" moved.
- Pushes and `gh` calls are whole, literal Bash calls from the clone's top level. No pipes, no redirections, no `jq`.
- A repo with a `pre-push` hook gets no agent push unless you opt in at `contribute init`. With the opt-in, the team's hook (a secret scan, for example) runs only in CI.
- A repo that uses Git LFS gets no agent push at all. You push.
- PR body files must sit in the clone's outbox, not in the work tree or temp.
- A fork-to-upstream PR is yours to open.

**Environment and config**

- A forge token in the environment (`GH_TOKEN`, `GITHUB_TOKEN` and the two enterprise names), in the pinned URL, or in any git config denies every call. Fix it once before agent work.
- An empty, relative or work-tree `PATH` entry (a relative `node_modules/.bin`, a direnv `PATH_add`) denies every call.
- A clone whose git config includes a tracked file (a team's `include.path ../.gitconfig`), or whose settings point `HOME`, `XDG_CONFIG_HOME` or a similar variable into the clone, gets no agent work until you remove it for contributor use.
- A `git` or `jq` that is a version-manager shim: put a non-shim one first on `PATH` for contributor sessions.
- A test fixture key or token the agent would add: you write it.
- An `https` remote with a plain username (Bitbucket Cloud and Azure DevOps defaults) needs the username dropped before `contribute init`. A long, token-shaped username denies every call.

**Sandbox side effects [E]**

- The agent edits nothing outside the clone, except temp, records, the outbox and its memory directory.
- No background shell tasks, `&`, `nohup`, `setsid` or `disown`. Long test runs go in the foreground.
- No launcher of the team's or your own runs in a contributor session: hooks, `statusLine`, plugins, LSP servers, load-time skill commands, helper keys. Exceptions are the guard, MCP servers you allow-list and a sign-in helper you confirm. Run a formatter or linter by hand. The agent works without the harness's language-server tool.
- Sandboxed `git init` or `git clone` inside the work tree fails, so tests that build fixture repos in-tree are yours to run. So are `terraform init` with git module sources, in-tree Bundler git gems and `pip install -e git+...` into an in-tree virtualenv.
- Edits to `.claude/` and `.mcp.json` in a team repo that tracks them are yours.
- The harness's worktree-creating tools are denied. Use the launch clone, or a linked worktree you make yourself.
- A sandboxed `merge`, `checkout`, `rebase` or `pull` that changes `.claude/` or `.mcp.json` fails. You run it. Recover an interrupted one with `git status` and a re-run in your own terminal.
- The agent may only use MCP tools you allow-list in `~/.sparkwright/mcp-allow`, and only through the outbox.

**Harness**

- Contributor mode runs only on a harness that has an adapter-matrix row.
- After `contribute init`, quit and relaunch the harness before agent work.

### GitHub Packages

The guard denies the four forge token names in the environment. A `.npmrc` that reads `${GITHUB_TOKEN}` for GitHub Packages therefore breaks. Pass a packages-only token under another name, such as `NODE_AUTH_TOKEN`, in contributor sessions. That token should be packages-only, not a personal token with repo scope. `NODE_AUTH_TOKEN` and `NPM_TOKEN` are not denied. They go to the token-shape scan. Package-registry hosts stay reachable from the sandbox [E], so a private package still installs.

A Codespace or devcontainer that sets `GITHUB_TOKEN` itself is out of scope. Contributor mode is local-only.

## 4. Keep your own tools out of the agent's clone (C12)

Programs you run beside the session are your environment. The kit neither starts nor sees them, so no guard rule can hold them. They can run work-tree code outside the sandbox: an IDE's language servers (rust-analyzer running `build.rs`, an ESLint or TypeScript server), IDE tasks and git integration, a prompt that activates mise, asdf or direnv, and file watchers.

While an agent works in a clone:

- Do not open that clone in an IDE with language servers or tasks on.
- Do not `cd` into it in a shell whose prompt activates mise, asdf or direnv.
- Open a fresh clone for your own editing.

`contribute init` prints this notice.

## 5. The agent edits with Edit and Write, not shell redirections (8c)

A relative shell write, such as `echo x > file`, is refused in contributor mode. The guard cannot tell which directory the call runs in, so it fails closed. The agent writes files with the Edit and Write tools, and the refusal message says so. Nothing else about shell work changes.

## 6. `contribute init`: your step, in your own terminal

`contribute init` creates the **pin**. It is the only thing that writes a pin, and **only a person runs it**. The guard denies `contribute init` from an agent in every mode, in both the dispatcher spelling and the `scripts/contribute.sh` spelling. Run it in your own terminal, outside the sandbox, naming the team clone. `<kit>` is your kit checkout.

```sh
sh <kit>/scripts/sparkwright contribute init <team-clone>
```

It works as follows.

1. It chooses the push remote with the same rule the kit uses elsewhere. If `remote.pushDefault` is set, it must be exactly the name of an existing remote. Otherwise it takes the only remote, else `origin`. If none applies, it refuses and names the recovery `git config remote.pushDefault <team remote>`.
2. It prints the chosen remote's name and URL and asks you to confirm.
3. It asks for the agent account's login and the brief source, then about each condition it detects (a `pre-push` hook, the sign-in helpers it finds). Answer each; it never picks an answer for you.
4. Only after every answer, it writes the clone's `info/exclude` lines, the outbox directory and, last, the pin.

**It refuses, and writes nothing, when:**

- the target's top level carries the kit's principles marker;
- the target is the guard's protected root, or inside it;
- the clone's `HEAD` tree, or any local remote-tracking `HEAD` tree, carries both adoption markers;
- the remote choice refuses, you decline it, or the kit's mode check does not answer "contributor, definite" for it;
- the remote is a path, `file://` or `.` URL, or an `https` URL with any userinfo (`https://token@host/...` included);
- the remote has no single agreed URL (its URL, push URL and any rewrite disagree), or the default branch cannot be read from the forge;
- a question goes unanswered or gets an answer it cannot record (a bad login or branch name, a hooks path with whitespace or a byte outside printable ASCII, two agent-writable hooks directories);
- the hooks folder is one the guard does not check: it holds a link, a pipe, a name with a line break, more than 100 entries, a file over 256 KiB or a part that cannot be read, or its path goes through a link that leads nowhere. When the path leads into a place an agent can write, it is refused too if it contains `..`, or if it goes through a link to a folder that does not exist yet. The message says which.

An `ssh://` or scp-like URL with a `git@` user is admitted.

**What the pin records** (under `~/.sparkwright/clones/<key>/pin`, where the key is the hash of the clone's real common git dir, so linked worktrees share it):

| Field | What it holds |
|---|---|
| `remote:` | the chosen remote's name and agreed URL; the guard acts only on a remote whose URL is byte-equal |
| `default-branch:` | the team's default branch, read from the forge in your terminal; the guard uses it for `--base` and the trunk check. If the team renames it, run `contribute init` again |
| `agent-login:` | the agent account's login, from your answer (section 2) |
| `brief-source:` | the repo-brief source URL and branch |
| `pre-push:` | `none`, `present-opted-in` or `present-not-opted-in` |
| `lfs:` | `yes` when any `.gitattributes`, `info/attributes`, local LFS config or `.git/lfs/` shows LFS (or a read fails), else `no` |
| `hooks-dir:` | `none`, or the real path of a hooks folder in a place an agent can write (husky's `.husky/_`, for example) with a hash of its file names and contents, subfolders included. File modes are not covered. A change denies every call until the folder is as it was, or you run `contribute init` again (see "If the team uses husky or another hooks folder" below) |
| `sign-in-helper:` | `none`, or one line per sign-in helper you confirmed: its settings key and command |
| `written-at:` | when the pin was written; a harness process that started before it is denied until relaunched |

The sign-in helpers in your user settings (a helper the session needs to sign in) are listed for you to confirm, one at a time. A confirmed helper stays on only while no word of its command names a program in an agent-writable place. While one is on, no version-manager shim directory may be on `PATH`.

The pin records no `launchers:` field. Contributor mode never loads the team's harness config, so no per-repo launcher opt-in is offered, and a session the guard cannot confirm is denied.

Run `contribute init` again after any of these: the default branch changes, the hooks directory changes, you answer a sticky question differently, or the guard names it in a message.

### If the team uses husky or another hooks folder

This applies when the repository sets `core.hooksPath` to a folder an agent can write, as husky does. Install the project's packages first, then run `contribute init`. "Run init again" always includes relaunching the harness.

| Event | What happens |
|---|---|
| `contribute init` before the first `npm install` | The pin says `none`. Husky then sets the path, and every call is refused. Run init again. |
| `npm install` with the same husky version | The files come back with the same bytes, so calls stay allowed. |
| `npm install` after a husky version change | The files can differ. If they do, every call is refused until you run init again. |
| A branch switch that changes a tracked hooks folder, such as `.githooks` | Every call is refused until you run init again, or switch back. |
| The agent edits a file in a tracked hooks folder | Its next call is refused. Do such a task yourself. |
| A clean deletes the untracked `.husky/_` | Every call is refused. `npm install` with the same husky version brings it back, with no init. |
| A session in a linked worktree, with a relative path such as husky's | Refused, unless that worktree is where you last ran init. |

**What the check does not cover:**

- Husky runs your team's scripts from `.husky/` itself, for example `.husky/pre-commit`. They are not in the recorded folder `.husky/_`, and an agent can edit or create them.
- Husky puts `node_modules/.bin` first on `PATH`. A program changed there does not show in `git status`.
- The guard does not block a file-tool write into the recorded folder. It refuses the next call, but if the write was the session's last call, nobody is told. No sandbox rule protects the folder yet.
- A program that an agent left running can change a hook and put it back between two calls. Nothing then shows.
- The record does not cover whether a file is executable. A hook can be switched off, for example a secret scan, and no call is refused.
- All worktrees share one record. A session in one worktree does not notice a change to another worktree's hooks folder. The same holds for submodules when the hooks path comes from your global git config.
- A hooks path outside the places an agent can write is not checked. Known limit (SWAS-1613): that includes a path with `..` that reads as outside those places, although git can end up in another folder when a part of the path is a link. If your team shares a hooks folder beside the clone, set its full path, without `..`.
- Hooks that newer git versions read from git config (`hook.<name>.command`) are not judged.

**After an agent session,** before you run a git command that runs hooks (commit, switch, merge, pull, push):

1. Look at `git status` and at the files in `.husky/`, new ones included.
2. To check `.husky/_`, start a new agent session. If a file's name or contents changed, its first call is refused. That does not show a changed executable bit; `ls -l .husky/_` does.
3. Do not run `contribute init` as a check. It records what is there now, so run it only after you have looked at a change and accepted it.
4. If you doubt `node_modules/.bin`, delete `node_modules` and install again.

### The repo brief

**Route-A verb: the repo brief.** The agent runs these as whole, literal calls, with no other argument. The steps are in [`contributor-mode-workflow.md`](contributor-mode-workflow.md), section 5A.

- `sparkwright contrib brief [--check]`: with no argument, rebuilds the repo brief from the team's trunk, in the clone the session was launched in. With `--check`, reads only, makes no network call, and prints one line saying whether the brief is fresh, stale (then the changed paths the brief read), unknown or absent (advisory). It exits 0 whenever it completes, so the exit code does not say whether the brief is fresh; it exits 2 only on a refusal. You can also run `sparkwright contrib brief <clone>` in your own terminal.

## 7. What the guard does not prove

The battery proves the guard's decisions on fixtures. It does not prove the sandbox layers (network and read boundary, file boundary, git-dir write deny, harness-config write deny, launcher switch-off), the credential `link()` and keychain cells, or the late-symlink race. Those are person-run steps in the guard-verification recipe. Any item that comes back open stops the first live rollout until it is ruled on.

The design states these ceiling items, each with a hardening card:

- an own branch you push can run the team's push-triggered CI, with its secrets, on agent-written code;
- a registry token that tests can read can be sent to the registry host;
- a non-forge credential that sandboxed code reads can be relayed by the agent (section 2 is the control);
- memory writes persist across sessions;
- WebFetch is left to the harness's per-domain permission.

Read the recipe's results before you run an agent in a real team repo. The recipe steps are in [`contributor-mode-recipe.md`](contributor-mode-recipe.md); the MCP allow-list template is [`../../templates/mcp-allow.example`](../../templates/mcp-allow.example).

## 8. The review loop until merge (SWAS-1335, Gap 4)

Until an agent PR is merged or closed, the agent reads the team's feedback through one verb and answers in a few narrow ways. Teammate text reaches the agent only through that verb, as fenced data, never as instructions.

**Run `sparkwright contrib inbox` at session start.** A wrapper, `scripts/contrib-inbox-wake.sh`, exists to do this for you. Nothing registers it at session start today, so you run the verb. The agent may run it too. `contrib inbox --all` is the form the agent uses; it prints what is new since the last run, then one standing line per open PR. Run `sparkwright contrib refresh <n>` after the agent's own push to re-render the PR's kit block.

### Replying to feedback

| Feedback | The agent may | The agent may not |
|---|---|---|
| Changes requested, a review body, a line comment | fix on its own branch, run the gates, push once per round; post one short `contrib reply --in-reply-to` per thread saying what changed | resolve, hide or edit a thread; post a review |
| A question | draft the answer in the outbox, post it with `contrib reply` | post through raw `gh`; answer a withheld author; mention anyone |
| Red team CI | read `--log-failed`, fix, push | re-run the team's workflows; edit workflow files |
| `catch-up: required` | `git merge --no-ff -F <file>`, the file ending in the `Kit-Row` and `Kit-Class` trailer block; only once no trusted `CHANGES_REQUESTED` stands | rebase; force-push |
| Conflict | the same merge; it joins the open round's push | rebase |
| Head moved by another pusher | stop pushing; tell you | push (the guard refuses it) |
| Stale block after its own push | `contrib refresh <n>` | edit the PR body |
| Merged or closed | stop watching; tell you | delete the branch |

- **One push per review round** is conduct, not enforced. Nothing in the kit counts pushes.
- **The catch-up form** is `git merge --no-ff -F <file>`. The message ends in one contiguous trailer paragraph (`Kit-Row`, `Kit-Class`), because `loop-state` reads the trailers on the PR's last commit. A blank line inside the block drops the fields above it.

### Replies

- **The form** is `sparkwright contrib reply <n> <name> [--in-reply-to <id>]`. `<name>` is a bare file name, not a path. The verb finds it in the clone's outbox, under `~/.sparkwright/repos/<host>/<path>/outbox/<clone key>/`. A name with `/`, `..`, a leading `-` or `.`, a byte outside `A-Za-z0-9._-`, or more than 128 bytes is refused. The agent writes the file there with the Write tool.
- **What a reply must be:** UTF-8, 4096 bytes or fewer, with no control or format character (a CR included, so a CRLF file is refused), no `@` or `[~`, no link, no cross-reference (`#<n>`, `GH-<n>` in any case, or a forge URL) and no secret-scan finding. The verb adds a fixed footer. It posts once, never retries, and reads the comment back.
- **The secret scan uses the kit's default rules only (ruling S3).** The kit's default rules always apply. The team's `.gitleaks.toml` allowlist does not lift a finding; the team's own rules can only add findings, never remove one. A finding means the person rewords the reply.
- **Limits:** 5 replies per PR per rolling hour and 20 per repo root per day. The limits are per machine [E: design intent, not measured across machines].
- **The off switch:** a line `replies: off` in `~/.sparkwright/repos/<host>/<path>/contrib.conf` turns replies off. The file's grammar is closed: blank lines, `#` lines, `ready-go: always` and `replies: off`. Any other line (`replies: on` included), a symlink or an unreadable file also reads as off, and as `ready-go: always` for `ready`. To turn replies back on, remove the line. Ask your team first if they want no agent comments.
- **Known limit, until slice G lands.** Before slice G the agent has no working reply form. The guard's reply form today admits only an absolute file path, and the verb refuses any name with a `/`, so the agent cannot post a reply at all. The bare-name form is not admitted until slice G lands. Until then you can run `sparkwright contrib reply <n> <name>` in your own terminal, from the clone, with the reply file in the clone's outbox and `gh` signed in as the agent account (the verb refuses any other login: replies post from the agent account only); the agent's part is to write the file there. Plain `gh pr view` and `gh issue view` without `--json` stay refused for the same reason. [R plan errata E1]
- **After a teammate pushes to the branch,** `reply` refuses, because the PR no longer passes the ownership test (the head is no longer the agent's last push). The inbox still shows the PR and prints `head moved by another pusher`. You decide what happens next: integrate and push yourself, or hand the branch back to the agent after you have integrated. The agent does not push to it.

### What it does not do

- **No session, no watch.** Nothing notices feedback while no session runs. The next session start catches up when you run `sparkwright contrib inbox`.
- **Reply volume** is limited per machine, not per team. Two machines can post twice the limit.
- **Injection residuals.** A trusted teammate's text is still text the agent reads, fenced and stripped but not judged. The PR body and `--log-failed` output reach the agent unfenced (T1). A reply the agent writes from fenced text can carry a teammate's wording back (T10). The screens catch mentions, links, cross-references and secrets, not meaning.
- **A body is shown only for trusted authors:** `OWNER`, `MEMBER` or `COLLABORATOR`; a bot follows the same association rule as a person. For every other author the inbox prints no body at all. The item's line ends `(body withheld from agents; for the person: https://github.com/<owner>/<repo>/pull/<n>#<anchor>)`. The anchor is `#pullrequestreview-<id>` for a review, `#discussion_r<id>` for a line comment and `#issuecomment-<id>` for a conversation comment. The link is for the person: you open it in your browser. An agent never opens it, and never fetches the body another way (a web fetch, `gh api`, a browser tool). This is conduct, not enforced: no guard rule stops it. `inbox --show-all` is retired: it refuses with exit code 2 for one release, then is removed. The inbox no longer checks for a terminal, because a pty wrapper defeats that check. Whether a private-org teammate reads as `MEMBER` depends on the agent token's `read:org` scope [E: not measured]; the trial recipe records it.

### What it costs your team

- **T5, CI strain.** Each agent push re-runs the team's CI. A catch-up merge may dismiss approvals once. A `refresh` write edits the PR body and fires `pull_request: edited`. A team that rebase-merges may meet a merge commit.
- **T6, a stale block.** After a teammate's push, `refresh` refuses for good (it keeps the full ownership test). The PR's kit block then stays as it was until you integrate and re-render it yourself.
- **Notifications.** A reply notifies only people already subscribed to the PR [E]. The kit posts nothing else: no review, label, status, resolve or dismiss.
