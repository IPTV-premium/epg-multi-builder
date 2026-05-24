#!/bin/bash
# Deploy a new branded Cloudflare Worker for the master EPG.
# Usage: ./add_brand.sh <brand_name>
# Example: ./add_brand.sh newbrand
# Result: https://newbrand.xcube.workers.dev/epg.gz

set -e

BRAND="${1:-}"
if [ -z "$BRAND" ]; then
  echo "Usage: $0 <brand_name>"
  echo "Brand must be lowercase, alphanumeric (and hyphens), 1-63 chars."
  exit 1
fi

# Validate name
if ! [[ "$BRAND" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]; then
  echo "ERROR: brand name must be lowercase letters, digits, hyphens (not starting with hyphen)"
  exit 1
fi

CF_TOKEN="${CF_TOKEN:-}"
CF_ACCOUNT="${CF_ACCOUNT:-12c8be880940717567fb4b4d4a76a825}"

if [ -z "$CF_TOKEN" ]; then
  echo "ERROR: set CF_TOKEN env var with a valid Cloudflare API token"
  echo "Token must have 'Workers Scripts:Edit' permission"
  exit 1
fi

# Paths to project files (adjust if running from elsewhere)
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
META="$SCRIPT_DIR/metadata.json"
WORKER="$SCRIPT_DIR/worker_master.js"

# Create metadata.json if missing
if [ ! -f "$META" ]; then
  echo '{"main_module":"worker.js","compatibility_date":"2025-01-01"}' > "$META"
fi

if [ ! -f "$WORKER" ]; then
  echo "ERROR: worker_master.js not found at $WORKER"
  exit 1
fi

echo "=== Deploying worker '$BRAND'..."
RESP=$(curl -sS -X PUT \
  -H "Authorization: Bearer $CF_TOKEN" \
  -F "metadata=@$META;type=application/json" \
  -F "worker.js=@$WORKER;filename=worker.js;type=application/javascript+module" \
  "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT/workers/scripts/$BRAND")
SUCCESS=$(echo "$RESP" | python -c "import json,sys;print(json.load(sys.stdin).get('success'))" 2>/dev/null)
if [ "$SUCCESS" != "True" ]; then
  echo "Deploy FAILED:"
  echo "$RESP" | python -m json.tool
  exit 2
fi

echo "=== Enabling workers.dev subdomain..."
curl -sS -X POST \
  -H "Authorization: Bearer $CF_TOKEN" -H "Content-Type: application/json" \
  -d '{"enabled":true,"previews_enabled":true}' \
  "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT/workers/scripts/$BRAND/subdomain" > /dev/null

sleep 2
echo "=== Testing URL..."
URL="https://$BRAND.xcube.workers.dev/epg.gz"
STATUS=$(curl -sI "$URL" --max-time 15 | head -1 | tr -d '\r')
echo "  $URL"
echo "  -> $STATUS"

echo ""
echo "Done. Use:  $URL"
