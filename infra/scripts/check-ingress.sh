#!/usr/bin/env bash
# Unauthenticated smoke check for the Talkie API and Socket.IO on an HTTPS deployment.
set -euo pipefail

origin="${1:-}"
origin="${origin%/}"
if [[ "$origin" != https://* ]]; then
  echo "Usage: bash infra/scripts/check-ingress.sh https://talkie.example.com" >&2
  exit 2
fi
body="$(mktemp)"
trap 'rm -f "$body"' EXIT

for path in /api/auth/account /api/meet/calls; do
  status="$(curl -sS --max-time 8 -o "$body" -w '%{http_code}' -H 'Accept: application/json' -- "$origin$path")"
  if [[ "$status" != 401 ]] || ! grep -Eq '"code"[[:space:]]*:[[:space:]]*"unauthorized"' "$body"; then
    printf 'Expected a Talkie authentication response at %s (HTTP %s).\n' "$path" "$status" >&2
    exit 1
  fi
done

status="$(curl -sS --max-time 8 -o "$body" -w '%{http_code}' -- "$origin/ws/?EIO=4&transport=polling")"
if [[ "$status" != 200 ]] || ! grep -Eq '^0\{[[:space:]]*"sid"[[:space:]]*:' "$body"; then
  printf 'Socket.IO handshake failed (HTTP %s).\n' "$status" >&2
  exit 1
fi

# A successful upgraded socket stays open; curl can time out after receiving HTTP 101.
status="$(curl -s --http1.1 --max-time 4 -o "$body" -w '%{http_code}' \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
  -- "$origin/ws/?EIO=4&transport=websocket" || true)"
if [[ "$status" != 101 ]]; then
  printf 'WebSocket upgrade failed (HTTP %s).\n' "$status" >&2
  exit 1
fi
