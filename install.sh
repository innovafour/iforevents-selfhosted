#!/usr/bin/env bash
# Installs IForevents self-hosted, or adds the `iforevents` command to an
# install you already have, then starts the newest release.
#
#   curl -fsSL https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/install.sh | bash
#
# Where it installs:
#   - the current directory, when it already holds an IForevents
#     docker-compose.yml (an existing install: nothing is reset, the data
#     volumes stay, it just moves to the newest release);
#   - otherwise $IFOREVENTS_DIR, by default /opt/iforevents as root and
#     ~/iforevents for other users.
#
# Afterwards `iforevents update` moves to each new release with prebuilt
# images: no build, no reinstall.
set -euo pipefail

REPO="innovafour/iforevents-selfhosted"
RAW="https://raw.githubusercontent.com/${REPO}"
REF="${IFOREVENTS_REF:-main}"   # a branch or commit, for testing

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

for tool in docker curl; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is required (Docker Engine 24+ with Compose v2: https://docs.docker.com/engine/install/)"
done
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is required (the docker compose plugin)"
docker info >/dev/null 2>&1 || die "cannot talk to Docker. Is the daemon running, and is this user allowed to use it (root or the docker group)?"

is_install_dir() { [ -f "$1/docker-compose.yml" ] && grep -q 'iforevents-api' "$1/docker-compose.yml"; }

if [ -n "${IFOREVENTS_DIR:-}" ]; then
  dir="$IFOREVENTS_DIR"
elif is_install_dir "$PWD"; then
  dir="$PWD"
elif [ "$(id -u)" = 0 ]; then
  dir=/opt/iforevents
else
  dir="$HOME/iforevents"
fi

if is_install_dir "$dir"; then
  say "Existing install found in $dir: keeping its data and settings"
else
  say "Installing into $dir"
fi
mkdir -p "$dir/scripts"
cd "$dir"

# The command itself, from main, then linked onto the PATH.
curl -fsSL --retry 3 "${RAW}/${REF}/scripts/iforevents" -o scripts/.iforevents.new
chmod 0755 scripts/.iforevents.new
mv -f scripts/.iforevents.new scripts/iforevents

link=/usr/local/bin/iforevents
if [ -w "$(dirname "$link")" ]; then
  ln -sfn "$dir/scripts/iforevents" "$link"
elif command -v sudo >/dev/null 2>&1; then
  sudo ln -sfn "$dir/scripts/iforevents" "$link"
else
  link="$dir/scripts/iforevents"
fi

# A new install needs a compose file before `update` recognizes it.
if ! is_install_dir "$dir"; then
  curl -fsSL --retry 3 "${RAW}/${REF}/docker-compose.yml" -o docker-compose.yml
  mkdir -p clickhouse
  curl -fsSL --retry 3 "${RAW}/${REF}/clickhouse/iforevents.xml" -o clickhouse/iforevents.xml
  chmod 0644 clickhouse/iforevents.xml
fi

IFOREVENTS_DIR="$dir" "$dir/scripts/iforevents" update "${IFOREVENTS_VERSION:-}"

port="$(sed -n 's/^DASHBOARD_PORT=//p' .env 2>/dev/null | tail -1)"
public="$(sed -n 's/^PUBLIC_URL=//p' .env 2>/dev/null | tail -1)"
echo
say "Done. Dashboard: ${public:-http://<this-server>:${port:-8010}}"
if [ "$link" = /usr/local/bin/iforevents ]; then
  echo "    Update later with:   iforevents update"
else
  echo "    Update later with:   $link update"
fi
