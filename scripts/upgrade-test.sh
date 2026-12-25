#!/usr/bin/env bash
# Upgrade test: starts the previous release from its own compose file, stores
# an event, then runs `scripts/iforevents update <version>` with this
# commit's files and checks that the new images run and the event survived.
#
#   FROM_VERSION=1.3.0 IFOREVENTS_VERSION=1.4.0 IFOREVENTS_REF=<commit> scripts/upgrade-test.sh
#
# Runs in a scratch directory under an isolated project name.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
: "${FROM_VERSION:?FROM_VERSION (the release to upgrade from) is required}"
: "${IFOREVENTS_VERSION:?IFOREVENTS_VERSION (the release to upgrade to) is required}"
: "${IFOREVENTS_REF:?IFOREVENTS_REF (branch or commit holding the new files) is required}"

for tool in docker curl jq; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done

work="$(mktemp -d)"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-iforevents-upgrade}"
API_PORT="${API_PORT:-18100}"
API="http://127.0.0.1:${API_PORT}"
cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then (cd "$work" && docker compose logs --no-color --tail=80 api) || true; fi
  (cd "$work" && docker compose down -v --remove-orphans >/dev/null 2>&1) || true
  rm -rf "$work"
  exit "$status"
}
trap cleanup EXIT

step() { printf '\n==> %s\n' "$*"; }
raw="https://raw.githubusercontent.com/innovafour/iforevents-selfhosted"

step "install ${FROM_VERSION}"
cd "$work"
curl -fsSLO "${raw}/v${FROM_VERSION}/docker-compose.yml"
curl -fsSL --create-dirs "${raw}/v${FROM_VERSION}/clickhouse/iforevents.xml" -o clickhouse/iforevents.xml
cat > .env <<ENV
IFOREVENTS_VERSION=${FROM_VERSION}
BIND_ADDRESS=127.0.0.1
API_PORT=${API_PORT}
DASHBOARD_PORT=${DASHBOARD_PORT:-18110}
DOCKER_SUBNET=${DOCKER_SUBNET:-172.31.0.0/16}
ENV
# Optional extra compose settings for the test host (e.g. lower ulimits).
[ -n "${UPGRADE_TEST_OVERRIDE:-}" ] && cp "$UPGRADE_TEST_OVERRIDE" docker-compose.override.yml
IFOREVENTS_VERSION="$FROM_VERSION" docker compose up -d --wait --wait-timeout 300

step "store data on ${FROM_VERSION}"
running=$(docker inspect -f '{{.Config.Image}}' "$(docker compose ps -q api)")
[ "${running##*:}" = "$FROM_VERSION" ] || { echo "expected ${FROM_VERSION}, running $running" >&2; exit 1; }
REG=$(curl -fsS -X POST "${API}/v1/auth/register" -H 'Content-Type: application/json' \
  -d '{"full_name":"Upgrade","email":"admin@upgrade.test","password":"Upgrade-Test-Passw0rd!","organization_name":"Upgrade Org"}')
TOKEN=$(echo "$REG" | jq -r .token.token)
PROJECT=$(curl -fsS -X POST "${API}/v1/projects" -H "Authorization: Bearer ${TOKEN}" -H 'Content-Type: application/json' -d '{"name":"Upgrade App"}')
KEY=$(echo "$PROJECT" | jq -r .project.key)
PROJECT_UUID=$(echo "$PROJECT" | jq -r .project.uuid)
curl -fsS -X POST "${API}/v1/events/track" -H "X-Project-Key: ${KEY}" -H "X-User-Id: upgrade-user" \
  -H 'Content-Type: application/json' -d '{"event_name":"before_upgrade"}' >/dev/null

step "iforevents update ${IFOREVENTS_VERSION}"
IFOREVENTS_DIR="$work" IFOREVENTS_REF="$IFOREVENTS_REF" "$here/iforevents" update "$IFOREVENTS_VERSION"

step "running ${IFOREVENTS_VERSION}"
for svc in api dashboard; do
  image=$(docker inspect -f '{{.Config.Image}}' "$(docker compose ps -q "$svc")")
  echo "$svc: $image"
  [ "${image##*:}" = "$IFOREVENTS_VERSION" ] || { echo "$svc still runs $image" >&2; exit 1; }
done
grep -qx "IFOREVENTS_VERSION=${IFOREVENTS_VERSION}" .env || { echo ".env not pinned to ${IFOREVENTS_VERSION}" >&2; exit 1; }

step "the session and the data survived"
TOTAL=0
for _ in $(seq 1 30); do
  TOTAL=$(curl -fsS "${API}/v1/analytics/metrics?project_uuid=${PROJECT_UUID}" -H "Authorization: Bearer ${TOKEN}" | jq -r '.metrics.total_events // 0' || echo 0)
  [ "$TOTAL" -ge 1 ] && break
  sleep 1
done
[ "$TOTAL" -ge 1 ] || { echo "the event stored before the upgrade is gone" >&2; exit 1; }

printf '\nUPGRADE OK (%s -> %s)\n' "$FROM_VERSION" "$IFOREVENTS_VERSION"
