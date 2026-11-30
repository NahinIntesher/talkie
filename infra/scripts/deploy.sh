#!/usr/bin/env bash
# Builds and (re)starts Talkie on the VPS. Run from anywhere inside the repository:
#   infra/scripts/deploy.sh                 first run: creates secrets and .env, then stops so you can edit .env
#   LETSENCRYPT_EMAIL=you@example.com infra/scripts/deploy.sh    issues the TLS certificate (first time) and deploys
#   infra/scripts/deploy.sh                 later runs: rebuild, migrate, rolling restart
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
COMPOSE=(docker compose --env-file .env -f infra/docker-compose.yml)
get() { awk -v key="$1" 'index($0, key "=") == 1 { value = substr($0, length(key) + 2) } END { print value }' .env; }

domain_from_file=
if [[ -f .env ]]; then domain_from_file="$(get TALKIE_DOMAIN)"; fi
TALKIE_DOMAIN="${TALKIE_DOMAIN:-${DOMAIN:-${domain_from_file:-talkie.kodofact.com}}}"
if [[ ! "$TALKIE_DOMAIN" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$ || "$TALKIE_DOMAIN" != *.* || "$TALKIE_DOMAIN" == *..* ]]; then
  echo "TALKIE_DOMAIN must be a hostname, for example talkie.kodofact.com." >&2
  exit 1
fi
export TALKIE_DOMAIN

say() { printf '\n\033[1;35m==> %s\033[0m\n' "$*"; }
random() { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c 43; }

# ───────── Secrets (created once, never overwritten) ─────────
say "Secrets"
mkdir -p secrets && chmod 700 secrets
if [[ ! -f secrets/jwt-private.pem ]]; then
  openssl genpkey -algorithm ed25519 -out secrets/jwt-private.pem
  openssl pkey -in secrets/jwt-private.pem -pubout -out secrets/jwt-public.pem
  echo "    created the access-token signing key"
fi
for name in mysql-root mysql-password; do
  if [[ ! -f "secrets/${name}.txt" ]]; then random > "secrets/${name}.txt"; echo "    created secrets/${name}.txt"; fi
done
# Containers run as their own users and read these through bind mounts; the folder itself stays private.
chmod 644 secrets/*.pem secrets/*.txt

# ───────── Environment ─────────
if [[ ! -f .env ]]; then
  cp infra/env.production.example .env
  sed -i "s|^INTERNAL_TOKEN=.*|INTERNAL_TOKEN=$(random)|; s|^OTP_PEPPER=.*|OTP_PEPPER=$(random)|; s|^TALKIE_DOMAIN=.*|TALKIE_DOMAIN=$TALKIE_DOMAIN|; s|^PUBLIC_ORIGIN=.*|PUBLIC_ORIGIN=https://$TALKIE_DOMAIN|" .env
  chmod 600 .env
  say "Created .env, fill in OWNER_EMAILS, SMTP_* and LIVEKIT_*, then run this script again."
  exit 0
fi
[[ "$(get NODE_ENV)" == "production" ]] || { echo ".env must have NODE_ENV=production" >&2; exit 1; }
[[ "$(get PUBLIC_ORIGIN)" == "https://$TALKIE_DOMAIN" ]] || { echo ".env: set PUBLIC_ORIGIN to https://$TALKIE_DOMAIN" >&2; exit 1; }
[[ -n "$(get SMTP_HOST)" ]] || { echo ".env: SMTP_HOST is required (sign-in codes are sent by email)" >&2; exit 1; }
[[ -n "$(get OWNER_EMAILS)" ]] || echo "    warning: OWNER_EMAILS is empty, nobody will be able to open the admin panel"
[[ -n "$(get LIVEKIT_URL)" ]] || echo "    warning: LIVEKIT_URL is empty, calls and meetings are turned off"
grep -qE '^DEV_FIXED_OTP=.+' .env && { echo ".env: remove DEV_FIXED_OTP in production" >&2; exit 1; }

# DB_HOST set → a hosted database (cPanel); empty → the bundled MySQL container.
if [[ -n "$(get DB_HOST)" ]]; then
  if [[ -n "$(get DB_SHARED_NAME)" ]]; then
    echo "    database: $(get DB_SHARED_NAME) on $(get DB_HOST) (hosted, one database for every service)"
  elif [[ -n "$(get DB_NAME_PREFIX)" ]]; then
    echo "    databases: $(get DB_NAME_PREFIX)auth, $(get DB_NAME_PREFIX)users, … on $(get DB_HOST) (hosted)"
  else
    echo "    warning: set DB_SHARED_NAME (one database) or DB_NAME_PREFIX, otherwise databases must be named talkie_auth, talkie_users, …"
  fi
  grep -qE '^DB_PASSWORD=.*\$' .env && { echo ".env: DB_PASSWORD contains \$, which Docker Compose would expand; change the password" >&2; exit 1; }
else
  COMPOSE+=(--profile localdb)
fi

# ───────── TLS certificate (first deploy only) ─────────
# Check inside the container because the deploying user may not be able to read Certbot's host directory.
if ! "${COMPOSE[@]}" run --rm -T --no-deps --entrypoint sh certbot -c 'test -s "$1"' sh "/etc/letsencrypt/live/${TALKIE_DOMAIN}/fullchain.pem"; then
  : "${LETSENCRYPT_EMAIL:?Set LETSENCRYPT_EMAIL=you@example.com for the first certificate}"
  say "TLS certificate for ${TALKIE_DOMAIN} (port 80 must reach this server)"
  "${COMPOSE[@]}" stop nginx 2>/dev/null || true
  "${COMPOSE[@]}" run --rm -p 80:80 certbot certonly --standalone -d "${TALKIE_DOMAIN}" \
    --email "${LETSENCRYPT_EMAIL}" --agree-tos --no-eff-email --non-interactive
fi

# ───────── Build, migrate, start ─────────
say "Building images"
"${COMPOSE[@]}" --profile tools build --pull

say "Starting the database and Redis"
if [[ -z "$(get DB_HOST)" ]]; then "${COMPOSE[@]}" up -d mysql redis; else "${COMPOSE[@]}" up -d redis; fi

say "Applying database migrations"
"${COMPOSE[@]}" run --rm migrate

say "Starting Talkie"
"${COMPOSE[@]}" up -d --wait --wait-timeout 120 --remove-orphans
"${COMPOSE[@]}" exec -T nginx nginx -s reload 2>/dev/null || true
docker image prune -f >/dev/null

say "Checking https://${TALKIE_DOMAIN}"
for attempt in $(seq 1 30); do
  if bash infra/scripts/check-ingress.sh "https://${TALKIE_DOMAIN}"; then
    "${COMPOSE[@]}" ps --format 'table {{.Service}}\t{{.Status}}'
    say "Talkie ingress is ready at https://${TALKIE_DOMAIN}"
    exit 0
  fi
  sleep 3
done
echo "Talkie ingress is not ready. Look at: docker compose -f infra/docker-compose.yml logs --tail=100" >&2
exit 1
