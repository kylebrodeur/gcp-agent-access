# gcp-agent-access

The GCP lane of the secure-agent-access family: one engine, many
scopes. A scope pairs a folder tree with a Google Cloud service
account, so shells started inside that tree run `gcloud` and the
Google client libraries as the agent's service account, while your own
login stays untouched everywhere else.

- Engine: `bin/gcp-agent-auth` (activate, check, list, per-account
  configs), `bin/gcp-agent-as` (owner-tier actions).
- Scope template: `scopes/_template.env`. No scopes ship here: scopes
  are install state and live in your overlay dir.
- Key source: a 1Password document named by the scope, in a vault the
  scope names. The engine never prints key material or tokens.

Multi-account: `default` is the agent SA and stays the active
configuration. Extra logins live in their own named configurations
(`gcp-agent-auth <scope> --config <name> [--account <email>]`) and are
reached per process only (`--use <name> -- <cmd>`,
`gcloud --configuration <name>`, or `CLOUDSDK_ACTIVE_CONFIG_NAME`);
nothing in the engine activates them.

Install and usage: see the README, or use the family CLI
(`agsec doctor <scope>`) from the secure-agent-access release.

Part of the secure-agent-access family: the family directory holds the
map, the `agsec` CLI and the release machinery; each lane is its own
repo with its own history and tags.

MIT
