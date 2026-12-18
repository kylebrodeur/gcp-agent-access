#!/usr/bin/env bash
# The offline suite for gcp-agent-access.
#
# No network, no 1Password, no gcloud: the engine's own logic is
# checked with a throwaway HOME, a fake scope dir and stub binaries on
# PATH. Every check below is a behaviour a consumer can observe.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="$ROOT/bin/gcp-agent-auth"
AS="$ROOT/bin/gcp-agent-as"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
check() { if [ "$1" = "0" ]; then ok "$2"; else bad "$2"; fi; }

# A throwaway HOME with a fake scope dir and stub gcloud/op.
FAKE_HOME="$TMP/home"
SCOPES="$TMP/scopes"
mkdir -p "$FAKE_HOME" "$SCOPES" "$TMP/bin"
cat > "$TMP/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
# Stub gcloud: logs every invocation to $GCLOUD_LOG (the suite asserts
# exact argv) and answers the engine's read-only calls. GCLOUD_ACCOUNT
# overrides `config get-value account`; GCLOUD_HAVE_CONFIGS lists the
# configuration names that "exist" (default: default other owner).
printf '%s\n' "gcloud $*" >> "${GCLOUD_LOG:-/dev/null}"
case "$1 $2" in
  "config get-value") echo "${GCLOUD_ACCOUNT:-demo-agent@demo-project.iam.gserviceaccount.com}" ;;
  "auth print-access-token") echo "fake-token" ;;
  "config configurations")
    if [ "$3" = "describe" ]; then
      case " ${GCLOUD_HAVE_CONFIGS:-default other owner} " in
        *" ${4:-} "*) exit 0 ;;
        *) exit 1 ;;
      esac
    fi
    echo "default" ;;
  *) echo "fake gcloud: $*" ;;
esac
exit 0
EOF
cat > "$TMP/bin/op" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "document" ] && [ "$2" = "get" ]; then
  for a in "$@"; do
    case "$a" in --out-file) NEXT=1 ;; *) [ "$NEXT" = "1" ] && { printf '{"private_key_id":"fake"}' > "$a"; NEXT=0; } ;; esac
  done
  exit 0
fi
echo "fake op: $*"
exit 0
EOF
chmod +x "$TMP/bin/gcloud" "$TMP/bin/op"
export GCLOUD_LOG="$TMP/gcloud.log"

cat > "$SCOPES/demo.env" <<EOF
SCOPE_NAME="demo"
SCOPE_DIR="workspace/demo"
SCOPE_HOME="$SCOPES"
CLOUDSDK_CONFIG_DIR=".config/gcloud-demo"
KEY_FILE="demo-sa.json"
SA="demo-agent@demo-project.iam.gserviceaccount.com"
PROJECT="demo-project"
OP_VAULT="demo-vault"
OP_ITEM="demo-agent-key"
GUARD="# demo scope"
OWNER_ACCOUNT="owner@example.com"
EOF

run_engine() {
  HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$SCOPES" \
    "$ENGINE" "$@" 2>&1
}

# 1. --list shows the scope and never leaks secrets
out="$(run_engine --list)"
echo "$out" | grep -q "demo" ; st=$?; check "$st" "--list shows the scope"
if echo "$out" | grep -qiE "private_key|token"; then st=1; else st=0; fi
check "$st" "--list prints no key material"

# 2. an unknown scope fails loudly
if run_engine nosuchscope --check >/dev/null 2>&1; then st=1; else st=0; fi
check "$st" "unknown scope exits non-zero"

# 3. --check is read-only: no key file, no config dir afterwards
run_engine demo --check >/dev/null 2>&1
if [ ! -e "$FAKE_HOME/.config/gcloud-demo/demo-sa.json" ]; then st=0; else st=1; fi
check "$st" "--check writes no key file"
if [ ! -d "$FAKE_HOME/.config/gcloud-demo" ]; then st=0; else st=1; fi
check "$st" "--check creates no config dir"

# 4. --check reports the scope's own environment. The harness part needs
#    an installed ~/.zshenv guard block, so the fake HOME gets one; the
#    scope tree exists so the guard can be exercised.
mkdir -p "$FAKE_HOME/workspace/demo"
cat > "$FAKE_HOME/.zshenv" <<EOF
# demo scope
case "\$PWD/" in
  "\$HOME/workspace/demo/"*)
    export CLOUDSDK_CONFIG="\${HOME}/.config/gcloud-demo"
    ;;
esac
EOF
out="$(run_engine demo --check)"
echo "$out" | grep -q "demo" ; st=$?; check "$st" "--check reports the scope"
echo "$out" | grep -q "summary: all checks passed" ; st=$?; check "$st" "--check summary passes"

# 5. activation pulls the key from 1Password and writes it mode 600
run_engine demo >/dev/null 2>&1
KEY="$FAKE_HOME/.config/gcloud-demo/demo-sa.json"
if [ -f "$KEY" ]; then st=0; else st=1; fi
check "$st" "activation wrote the key file"
if [ "$(stat -f %OLp "$KEY" 2>/dev/null || stat -c %a "$KEY" 2>/dev/null)" = "600" ]; then st=0; else st=1; fi
check "$st" "key file mode 600"
if [ "$(stat -f %OLp "$FAKE_HOME/.config/gcloud-demo" 2>/dev/null || stat -c %a "$FAKE_HOME/.config/gcloud-demo" 2>/dev/null)" = "700" ]; then st=0; else st=1; fi
check "$st" "config dir mode 700"

# 6. gcp-agent-as runs as the owner when one is configured, and
#    refuses to guess when none is
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$SCOPES" "$AS" demo echo ran-as-owner 2>&1)"
echo "$out" | grep -q "ran-as-owner" ; st=$?; check "$st" "gcp-agent-as runs the command as the owner"

# a scope with no owner at all: the tool must refuse, not guess
NOOWNER="$TMP/scopes-noowner"
mkdir -p "$NOOWNER"
sed 's/^OWNER_ACCOUNT=.*/OWNER_ACCOUNT=""/' "$SCOPES/demo.env" > "$NOOWNER/demo.env"
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$NOOWNER" "$AS" demo echo nope 2>&1)"
echo "$out" | grep -qi "no owner login configured" ; st=$?; check "$st" "gcp-agent-as refuses without an owner"

# 7. --use scopes the configuration switch to the one process: the
#    command sees it, the active_config marker is untouched, and no
#    `configurations activate` runs (that would persist).
CFGDIR="$FAKE_HOME/.config/gcloud-demo"
echo "default" > "$CFGDIR/active_config"
: > "$GCLOUD_LOG"
# The single quotes are deliberate: only the child shell may expand
# CLOUDSDK_ACTIVE_CONFIG_NAME (an outer-shell expansion would test the
# harness's own environment, the probe-quoting trap).
# shellcheck disable=SC2016
out="$(run_engine demo --use other -- sh -c 'echo "active=$CLOUDSDK_ACTIVE_CONFIG_NAME"')"
echo "$out" | grep -q "active=other" ; st=$?; check "$st" "--use exports CLOUDSDK_ACTIVE_CONFIG_NAME to the command"
if [ "$(cat "$CFGDIR/active_config")" = "default" ]; then st=0; else st=1; fi
check "$st" "--use leaves the active config file unchanged"
if grep -q "configurations activate other" "$GCLOUD_LOG"; then st=1; else st=0; fi
check "$st" "--use never calls configurations activate"

# 8. --config creates with --no-activate, logs in per configuration and
#    sets the scope's project there. It never activates: afterwards the
#    active configuration is still default.
: > "$GCLOUD_LOG"
run_engine demo --config personal --account person@example.com >/dev/null 2>&1
grep -q "config configurations create personal --no-activate" "$GCLOUD_LOG" ; st=$?; check "$st" "--config creates with --no-activate"
grep -q "auth login person@example.com --force --configuration personal" "$GCLOUD_LOG" ; st=$?; check "$st" "--config logs in with --force --configuration"
grep -q "config set project demo-project --configuration personal" "$GCLOUD_LOG" ; st=$?; check "$st" "--config sets the scope's project on the configuration"
if grep -q "configurations activate personal" "$GCLOUD_LOG"; then st=1; else st=0; fi
check "$st" "--config never activates the configuration"
run_engine demo --config owner >/dev/null 2>&1
grep -q "auth login owner@example.com --force --configuration owner" "$GCLOUD_LOG" ; st=$?; check "$st" "--config owner defaults the account to OWNER_ACCOUNT"
if [ "$(cat "$CFGDIR/active_config")" = "default" ]; then st=0; else st=1; fi
check "$st" "--config leaves the active config file unchanged"

# 9. --check FAILs (and stays read-only) when the active configuration
#    is not default, or default's account is not the scope's SA. The
#    repair command is printed.
echo "owner" > "$CFGDIR/active_config"
out="$(run_engine demo --check)"; rc=$?
if [ "$rc" -ne 0 ]; then st=0; else st=1; fi
check "$st" "--check exits non-zero with a non-default configuration active"
echo "$out" | grep -q "gcloud config configurations activate default" ; st=$?; check "$st" "--check prints the repair command"
echo "default" > "$CFGDIR/active_config"
export GCLOUD_ACCOUNT="wrong@example.com"
out="$(run_engine demo --check)"; rc=$?
unset GCLOUD_ACCOUNT
if [ "$rc" -ne 0 ]; then st=0; else st=1; fi
check "$st" "--check exits non-zero when default's account is not the SA"
echo "$out" | grep -q "want 'default' = demo-agent@demo-project.iam.gserviceaccount.com" ; st=$?; check "$st" "--check names the expected account"

# 10. gcp-agent-as finds overlay scopes with the same colon-split,
#     quoted lookup as gcp-agent-auth: several dirs and a path with
#     spaces in it. With an "owner" configuration present it prefers
#     CLOUDSDK_ACTIVE_CONFIG_NAME; without one it falls back to
#     CLOUDSDK_CORE_ACCOUNT.
DIRA="$TMP/extra a"; DIRB="$TMP/extra b"
mkdir -p "$DIRA" "$DIRB"
sed 's/^OWNER_ACCOUNT=.*/OWNER_ACCOUNT="owner2@example.com"/' "$SCOPES/demo.env" > "$DIRB/demo2.env"
# Single quotes deliberate: the CHILD shell must expand these (the
# probe-quoting trap: an outer expansion tests the harness, not the tool).
# shellcheck disable=SC2016
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$DIRA:$DIRB" "$AS" demo2 sh -c 'echo "found active=${CLOUDSDK_ACTIVE_CONFIG_NAME:-none} account=${CLOUDSDK_CORE_ACCOUNT:-none}"' 2>&1)"
echo "$out" | grep -q "found active=owner account=none" ; st=$?; check "$st" "gcp-agent-as finds a scope in a second colon dir with spaces, prefers the owner config"
# shellcheck disable=SC2016
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCLOUD_HAVE_CONFIGS="default" GCP_AGENT_SCOPES_EXTRA="$SCOPES" "$AS" demo sh -c 'echo "fallback active=${CLOUDSDK_ACTIVE_CONFIG_NAME:-none} account=${CLOUDSDK_CORE_ACCOUNT:-none}"' 2>&1)"
echo "$out" | grep -q "fallback active=none account=owner@example.com" ; st=$?; check "$st" "gcp-agent-as falls back to CLOUDSDK_CORE_ACCOUNT without an owner config"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
