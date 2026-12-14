# AGENTS.md (gcp-agent-access)

## What this tool is

Folder-scoped GCP identities for coding agents. One engine
(`bin/gcp-agent-auth`), many scopes: each scope pairs a folder tree with
a service account, a gcloud config dir and a 1Password document holding
that account's key. Bash only; dependencies beyond coreutils are
`gcloud` (per machine) and `op` (provided by the sibling tool
`op-agent-access` or any 1Password CLI install).

This is the **GCP lane** of the secure-agent-access family. The family
directory holds the family map, the `agsec` CLI and the release
machinery; this repo holds the engine, so the lane has its own
history, tags and release.

**This tree ships with no scopes.** Scope files are install state: they
name real folder trees, service accounts and 1Password documents, so
they belong outside this directory. Set `GCP_AGENT_SCOPES_EXTRA` to a
colon-separated list of overlay scope dirs, or copy the template into a
consumer project. Nothing in this tree may hardcode a person's home
directory, account email, project id or item name.

## Layout

- `bin/gcp-agent-auth` - the engine. `--list` | `<scope> --check` |
  `<scope>` (pull key from 1Password, activate the SA) |
  `<scope> --config <name>` (create + interactively log in an extra
  named configuration) | `<scope> --use <name> -- <cmd>` (one command
  as that other account).
- `bin/gcp-agent-as` - run one command as the scope's OWNER login, for
  owner-tier actions (IAM changes, key minting). The owner login comes
  from the scope file (`OWNER_ACCOUNT`) or the environment
  (`GCP_AGENT_OWNER_ACCOUNT`); the tool refuses to guess.
- `scopes/_template.env` - what a scope defines. The only shipped file.
- `tests/` - the offline suite.

## Multi-account rules

- The engine owns configuration `default` in a scope's config dir; the
  agent SA always activates there.
- Any other named configuration (a personal login alongside the SA, an
  admin account) is created once with `--config` and is NEVER
  overwritten, re-authenticated, or activated by engine activation.
- `--use` runs one command as another configuration; it never mutates
  credentials.

## The overlay boundary (family convention)

The engine and scope registry here are SOURCE. Site decisions never
edit this tree; they live in overlays:

```
<site>/overlays/gcp-agent/scopes/    real scopes live here
```

Point the engine at them: `export GCP_AGENT_SCOPES_EXTRA="dir1:dir2"`
(absolute or `~`-relative; shared-dir scopes win a name collision).
- **Hooks:** a scope in an overlay may set `POST_ACTIVATE` (absolute
  path; sourced after a successful activation with the scope's vars
  exported; its failure fails the activation). Do not edit the engine
  to add site behavior.
- Upgrades replace this tree; overlay contents survive them. Nothing in
  an overlay may edit or wrap anything under `bin/`.

## Hard rules

1. **No key material anywhere.** Keys move 1Password -> per-scope config
   dir (mode 600, dir 700) -> gcloud credential store. Never into logs,
   argv, or the overlay tree.
2. **Check never changes state.** `<scope> --check` is read-only and
   must stay so; the only writing path is activation without `--check`.
3. **One scope file per identity.** A scope file pins its own tree, SA,
   project, config dir, 1Password item and guard string. No implicit
   inheritance between scopes.
4. **Guard strings match what is installed.** A scope's GUARD must be
   the literal first line of its installed `~/.zshenv` block. A check
   that greps a string nobody installed lies.

## Verification (run before declaring done)

```bash
bash tests/run-tests.sh                        # the offline suite
bin/gcp-agent-auth --list                      # with no scopes installed: empty
GCP_AGENT_SCOPES_EXTRA=/path/to/scopes bin/gcp-agent-auth --list   # sees overlay scopes
bin/gcp-agent-auth <scope> --check             # read-only verification
```

A consumer site normally calls the engine through the family CLI
(`agsec doctor <scope>`) or wraps it in a one-line site shim that
preselects the scope.

## Out of scope

- Anything beyond auth: IAM grants run through `gcp-agent-as`, never
  through this engine.
- 1Password installation and vault sharing: `op-agent-access`.
- The family map, the `agsec` CLI and the release machinery: the
  secure-agent-access family repo.
