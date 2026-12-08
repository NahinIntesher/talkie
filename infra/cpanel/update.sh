#!/bin/bash
# Updates Talkie on cPanel from the `cpanel` branch (built on Linux by GitHub Actions) and restarts it.
# Run inside the app folder:  bash update.sh            (update to the newest build)
#                             bash update.sh rollback   (go back to the build that ran before the last update)
# .env, secrets/, node_modules/ and data/ are not in git, so an update never touches them.

# The pull below replaces this very file; run from a copy so bash never reads a file that changed under it.
if [ -z "${TALKIE_UPDATE_COPY:-}" ]; then
  copy="$(mktemp)"
  cp "$0" "$copy"
  TALKIE_UPDATE_COPY="$copy" TALKIE_APP_DIR="$(cd "$(dirname "$0")" && pwd)" exec bash "$copy" "$@"
fi
trap 'rm -f "$TALKIE_UPDATE_COPY"' EXIT

set -eo pipefail
cd "$TALKIE_APP_DIR"

if [ "${1:-}" = "rollback" ]; then
  if ! git rev-parse --verify --quiet refs/talkie/previous >/dev/null; then
    echo "There is no earlier build to go back to." >&2
    exit 1
  fi
  target=$(git rev-parse refs/talkie/previous)
  git update-ref refs/talkie/previous HEAD
  git reset --quiet --hard "$target"
  echo "Rolled back to $(git rev-parse --short HEAD)."
else
  # The branch holds a single commit that is replaced on every build: fetch only that, keep the current one
  # as the rollback point, then drop everything older so this folder does not grow with every update.
  git fetch --quiet --depth 1 origin cpanel
  if [ "$(git rev-parse HEAD)" != "$(git rev-parse FETCH_HEAD)" ]; then
    git update-ref refs/talkie/previous HEAD
  fi
  git reset --quiet --hard FETCH_HEAD   # the branch is build output only: always take it as it is
  git reflog expire --expire=now --all
  git gc --quiet --prune=now 2>/dev/null || true
fi
after=$(git rev-parse --short HEAD)
echo "Code: $after"
if [ -f revision.txt ]; then
  echo "Source: $(cat revision.txt)"
fi

# The app's Node.js environment (cPanel "Setup Node.js App" creates it as ~/nodevenv/<app folder>/<version>).
# CloudLinux's activate script reads variables that may be unset, so it is loaded without strict checks.
for activate in "$HOME/nodevenv/${PWD#"$HOME"/}"/*/bin/activate; do
  # shellcheck disable=SC1090
  [ -f "$activate" ] && source "$activate"
done

mkdir -p tmp
# Exact versions from the lock file when the build has one; the installed set is reused until it changes.
lock=package-lock.json
[ -f "$lock" ] || lock=package.json
manifest=$(git rev-parse "HEAD:$lock")
installed=$(cat tmp/talkie-installed-manifest 2>/dev/null || true)
if [ "$manifest" != "$installed" ] || [ ! -d node_modules ]; then
  echo "Installing packages…"
  if [ "$lock" = package-lock.json ]; then
    npm ci --omit=dev --no-audit --no-fund
  else
    npm install --omit=dev --no-audit --no-fund
  fi
  printf '%s\n' "$manifest" > tmp/talkie-installed-manifest
fi

touch tmp/restart.txt

# Start it now and wait until every part answers, so a broken update is noticed right away.
origin=$(grep -E '^PUBLIC_ORIGIN=' .env 2>/dev/null | tail -n 1 | cut -d= -f2- | tr -d '"'"'"' \r')
if [ -n "$origin" ] && command -v curl >/dev/null; then
  echo "Starting Talkie and checking $origin/api/health …"
  for _ in $(seq 1 24); do
    if body=$(curl -fsS --max-time 10 "$origin/api/health" 2>/dev/null) && printf '%s' "$body" | grep -q "$(cat revision.txt 2>/dev/null | head -c 12)"; then
      echo "Talkie updated to $after and every part is up."
      exit 0
    fi
    sleep 5
  done
  echo "Talkie updated to $after, but $origin/api/health is not healthy yet." >&2
  echo "Look at talkie.log, or go back to the previous build with:  bash update.sh rollback" >&2
  exit 1
fi
echo "Talkie updated to $after. It restarts with the next visit (or press Restart in Setup Node.js App)."
