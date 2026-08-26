#!/usr/bin/env bash
# Standalone watchdog for the recurring incident where the `api` container
# ends up recreated/restarted against an env that resolves DATABASE_URL to
# the local SQLite fallback instead of Postgres (root cause never pinned
# down -- see database.py's startup guard and repair_servers.py's deploy-time
# self-heal for the same fix applied at deploy time). That guard makes the
# container crash-loop instead of silently serving wrong data, which is
# strictly safer, but a crash loop between deploys was going unnoticed for
# hours until someone hit a 502 by chance. Run this from cron every few
# minutes so it gets caught and fixed automatically instead.
set -uo pipefail
DEPLOY_PATH="${DEPLOY_PATH:-/opt/tidal-dl-ru}"
cd "$DEPLOY_PATH"

COMPOSE="docker compose -f docker-compose.yml -f docker-compose.prod.yml -f docker-compose.postgres.yml -f docker-compose.observability.yml"

STATUS="$(docker inspect -f '{{.State.Status}}' tidal-dl-ru-api-1 2>/dev/null || echo missing)"
DBURL="$($COMPOSE exec -T api printenv DATABASE_URL 2>/dev/null || true)"

if [[ "$STATUS" == "running" && "$DBURL" == postgresql* ]]; then
  exit 0
fi

echo "$(date -u +%FT%TZ) db_url_guard: unhealthy (status=$STATUS dburl=${DBURL:-<empty>}) -- force-recreating api"
$COMPOSE up -d --force-recreate --no-deps api
sleep 10
DBURL2="$($COMPOSE exec -T api printenv DATABASE_URL 2>/dev/null || true)"
echo "$(date -u +%FT%TZ) db_url_guard: after self-heal dburl=${DBURL2:-<empty>}"
if [[ "$DBURL2" != postgresql* ]]; then
  echo "$(date -u +%FT%TZ) db_url_guard: STILL wrong after self-heal -- needs manual investigation"
  exit 1
fi
