#!/usr/bin/env bash
# Builds and publishes the latest main on the OVH VPS. Run by GitHub Actions over SSH
# (.github/workflows/deploy-vps.yml) or by hand: /www/wwwroot/guelichweb.online/repo/deploy/vps/deploy.sh
# The live site keeps running until the new build is ready; a failed build changes nothing.
set -euo pipefail

# git checkout below may rewrite this file while it runs: run from a private copy.
if [ -z "${GW_DEPLOY_COPY:-}" ]; then
  tmp=$(mktemp /tmp/gw-deploy.XXXXXX.sh); cp "$0" "$tmp"
  GW_DEPLOY_COPY=1 exec bash "$tmp" "$@"
fi
trap 'rm -f "$0"' EXIT

# Over SSH (forced command) the branch comes from the client: "deploy <branch>".
if [ -n "${SSH_ORIGINAL_COMMAND:-}" ]; then
  set -- $SSH_ORIGINAL_COMMAND
  [ "${1:-}" = deploy ] || { echo "usage: deploy [branch]"; exit 2; }
  [ -n "${2:-}" ] && DEPLOY_BRANCH=$2
fi
[[ "${DEPLOY_BRANCH:-main}" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "bad branch"; exit 2; }
exec 9>/tmp/guelichweb-deploy.lock
flock -w 600 9

BASE=/www/wwwroot/guelichweb.online
REPO=$BASE/repo
BRANCH=${DEPLOY_BRANCH:-main}
export PATH=/opt/node22/bin:$PATH

cd "$REPO"
git fetch -q origin "$BRANCH"
git checkout -q -f -B "$BRANCH" "origin/$BRANCH"
SHA=$(git rev-parse --short HEAD)
echo "==> Building $SHA"

npm ci --include=optional --no-audit --no-fund --loglevel=error
# Next.js reads the NEXT_PUBLIC_* values from this file at build time (gitignored).
ln -sfn "$BASE/shared/.env" "$REPO/.env.production.local"
DEPLOY_TARGET=vps npm run build

REL=$BASE/releases/$(date +%Y%m%d%H%M%S)-$SHA
mkdir -p "$BASE/releases"
cp -a .next/standalone "$REL"
cp -a .next/static "$REL/.next/static"
cp -a public "$REL/public"
rm -f "$REL/.env.production.local"
PREV=$(readlink -f "$BASE/current" 2>/dev/null || true)
ln -sfn "$REL" "$BASE/current.tmp" && mv -Tf "$BASE/current.tmp" "$BASE/current"

ECO="$REPO/deploy/vps/ecosystem.config.cjs"
healthy() { # port
  for _ in $(seq 1 30); do
    curl -fsS -o /dev/null --max-time 5 "http://127.0.0.1:$1/" && return 0
    sleep 1
  done
  return 1
}
rollback() {
  echo "!! Health check failed on $1, rolling back to ${PREV:-nothing}"
  if [ -n "$PREV" ] && [ -d "$PREV" ]; then
    ln -sfn "$PREV" "$BASE/current.tmp" && mv -Tf "$BASE/current.tmp" "$BASE/current"
    pm2 startOrRestart "$ECO" --update-env >/dev/null
  fi
  rm -rf "$REL"
  exit 1
}
# One process at a time: nginx keeps sending visitors to the other one meanwhile.
pm2 startOrRestart "$ECO" --only guelichweb-a --update-env >/dev/null
healthy 3030 || rollback guelichweb-a
pm2 startOrRestart "$ECO" --only guelichweb-b --update-env >/dev/null
healthy 3032 || rollback guelichweb-b
pm2 save >/dev/null

# Keep the last 5 releases.
ls -1dt "$BASE"/releases/*/ | tail -n +6 | xargs -r rm -rf
echo "==> Live: $SHA"
