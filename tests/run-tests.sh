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
case "$1 $2" in
  "config get-value") echo "fake@example.com" ;;
  "auth print-access-token") echo "fake-token" ;;
  "config configurations") echo "default" ;;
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
echo "$out" | grep -q "demo" ; check $? "--list shows the scope"
echo "$out" | grep -qiE "private_key|token" ; [ $? -ne 0 ] ; check $? "--list prints no key material"

# 2. an unknown scope fails loudly
run_engine nosuchscope --check >/dev/null 2>&1 ; [ $? -ne 0 ] ; check $? "unknown scope exits non-zero"

# 3. --check is read-only: no key file, no config dir afterwards
run_engine demo --check >/dev/null 2>&1
[ ! -e "$FAKE_HOME/.config/gcloud-demo/demo-sa.json" ] ; check $? "--check writes no key file"
[ ! -d "$FAKE_HOME/.config/gcloud-demo" ] ; check $? "--check creates no config dir"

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
echo "$out" | grep -q "demo" ; check $? "--check reports the scope"
echo "$out" | grep -q "summary: all checks passed" ; check $? "--check summary passes"

# 5. activation pulls the key from 1Password and writes it mode 600
run_engine demo >/dev/null 2>&1
KEY="$FAKE_HOME/.config/gcloud-demo/demo-sa.json"
[ -f "$KEY" ] ; check $? "activation wrote the key file"
[ "$(stat -f %OLp "$KEY" 2>/dev/null || stat -c %a "$KEY" 2>/dev/null)" = "600" ] ; check $? "key file mode 600"
[ "$(stat -f %OLp "$FAKE_HOME/.config/gcloud-demo" 2>/dev/null || stat -c %a "$FAKE_HOME/.config/gcloud-demo" 2>/dev/null)" = "700" ] ; check $? "config dir mode 700"

# 6. gcp-agent-as runs as the owner when one is configured, and
#    refuses to guess when none is
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$SCOPES" "$AS" demo echo ran-as-owner 2>&1)"
echo "$out" | grep -q "ran-as-owner" ; check $? "gcp-agent-as runs the command as the owner"

# a scope with no owner at all: the tool must refuse, not guess
NOOWNER="$TMP/scopes-noowner"
mkdir -p "$NOOWNER"
sed 's/^OWNER_ACCOUNT=.*/OWNER_ACCOUNT=""/' "$SCOPES/demo.env" > "$NOOWNER/demo.env"
out="$(HOME="$FAKE_HOME" PATH="$TMP/bin:$PATH" GCP_AGENT_SCOPES_EXTRA="$NOOWNER" "$AS" demo echo nope 2>&1)"
echo "$out" | grep -qi "no owner login configured" ; check $? "gcp-agent-as refuses without an owner"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
