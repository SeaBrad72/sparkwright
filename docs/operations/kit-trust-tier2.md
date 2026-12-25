# Tier 2 (managed) protection for the kit trust store

For an administrator. Status: **documented only; the kit's tests do not install or run a managed setup.** The kit checks only that this recipe names the key setting (`conformance/kit-trust-tier2.sh`); it does not test a managed install or prove that any install obeys it.

The setting names below belong to one harness's managed settings. The kit itself is harness-neutral. Other harnesses need their own equivalent.

## What tier 2 adds over tier 1

- **Tier 1 (default).** The user owns the trust store at `~/.sparkwright/trust/`. The guard refuses agent commands that write it. A program the agent runs, such as `python3 x.py`, can still write it. Tier 1 is a speed bump against honest mistakes, not a lock.
- **Tier 2 (managed).** Root owns the trust store, and a privileged refresh job updates it. The launcher is installed through managed settings, and the harness runs no hook from a project's own settings. Root's ownership is also the lock on `trust init` and `trust off`.

## The recipe

1. **Trust directory.** Make the trust directory root-owned, and neither group- nor world-writable. Run the refresh job as root.
2. **Launcher as the managed hook.** Install `~/.sparkwright/bin/kit-launch` as the managed hook for `PreToolUse` and `PostToolUse`. It runs the accepted guard and the accepted guard-post for every event.
3. **`allowManagedHooksOnly`.** Set it in the managed settings, so no hook from project settings runs. This also closes residual R11: a project-level `disableAllHooks` can otherwise turn off a user-level launcher.
4. **Optional: `allowManagedPermissionRulesOnly`.** It restricts permission rules to the managed ones. Its exact scope is as the harness settings reference states it; read that reference before relying on it.
5. **Optional: the managed MCP allow-list.** Use `allowedMcpServers`, `deniedMcpServers` and `allowManagedMcpServersOnly`, with a `managed-mcp.json`, to lock which MCP servers load.

Put these settings in your platform's managed settings file (see the harness settings reference for its path and format).

## What tier 2 does NOT lock

- A project `settings.json` `env` entry, `statusLine` or `apiKeyHelper`.
- An agent-run program that rewrites `.git/hooks/pre-push`.
- A person who runs a kit script in their own terminal.
