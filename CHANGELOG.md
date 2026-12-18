# Changelog

## v0.2.0 (2026-12-18)

The multi-account path can no longer leave a non-default gcloud
configuration active (on a real install `--config` activated the extra
configuration and left it active, so every later agent call ran as the
owner account).

- `--use <name> -- <cmd>` scopes the switch to the one process
  (`CLOUDSDK_ACTIVE_CONFIG_NAME`) instead of `configurations activate`.
- `--config <name> [--account <email>]` now creates the configuration
  with `--no-activate`, logs in with `auth login [<account>] --force
  --configuration <name>` (the `--force` browser flow; without it a
  stored but expired credential falls back to a terminal password
  prompt), sets the scope's project on that configuration, and never
  activates it. The account defaults to `OWNER_ACCOUNT` when the name
  is "owner". This changes what `--config` does.
- `--check` FAILs when the active configuration is not `default` or
  `default`'s account is not the scope's SA, and prints the repair
  command (`CLOUDSDK_CONFIG=<config dir> gcloud config configurations
  activate default`). Still read-only.
- `gcp-agent-as` finds overlay scopes with the same colon-split,
  quoted lookup `gcp-agent-auth` uses (`GCP_AGENT_SCOPES_EXTRA` may
  hold several dirs and paths with spaces), and prefers the `owner`
  configuration (`CLOUDSDK_ACTIVE_CONFIG_NAME`) over only setting
  `CLOUDSDK_CORE_ACCOUNT`, so the owner's account and project come
  from one place.

## v0.1.0 (2026-12-14)

First release of the GCP lane as its own repo.

- `bin/gcp-agent-auth`: the engine. `--list`, `<scope> --check`
  (read-only), `<scope>` (pull the key from 1Password and activate the
  service account), `<scope> --config <name>` (create + log in an
  extra named configuration), `<scope> --use <name> -- <cmd>`.
- `bin/gcp-agent-as`: run one command as the scope's owner login, for
  owner-tier actions (IAM changes, key minting).
- `scopes/_template.env`: what a scope defines. No scopes ship here:
  scopes are install state and live in an overlay dir.
- `tests/run-tests.sh`: the offline suite (12 checks, no network, no
  1Password, no gcloud).

The engine moved here from the secure-agent-access family repo, where
it lived as family-owned content. Each lane is now its own repo with
its own history, tags and release.
