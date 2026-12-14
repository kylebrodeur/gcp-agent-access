# Changelog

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
