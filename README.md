# IForevents, self-hosted

Free product analytics on your own servers. Events from your apps, a
dashboard to query them, and the data never leaves your infrastructure.

This repository is the install: one `docker-compose.yml`, public images, no
account with us, no license key. Free for personal use and for your own
organization's analytics; hosting or reselling it for others needs a
commercial license (see [License](#license)).

## Install

Requirements: Docker Engine 24+ with Docker Compose v2, on Linux, macOS or
Windows with Docker Desktop. Minimum 1 CPU, 2 GB RAM, 5 GB disk: the stack
idles around 350 MB of RAM and the images take about 1 GB. Recommended for
steady traffic: 2 CPUs, 4 GB RAM, 20 GB disk, more as events pile up
(ClickHouse is capped at 60% of RAM by `clickhouse/iforevents.xml`, so it
shares a small host politely).

One command, on a server with Docker:

```bash
curl -fsSL https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/install.sh | bash
```

It installs into `/opt/iforevents` (`~/iforevents` when not root), starts
the newest release and adds the `iforevents` command, which later updates
the install in one step (see [Upgrade](#upgrade)). Run inside an existing
install directory, the same line keeps your data and `.env` and only moves
it to the newest release.

Or by hand:

```bash
mkdir iforevents && cd iforevents
curl -fsSLO https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/docker-compose.yml
curl -fsSLO --create-dirs --output-dir clickhouse https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/clickhouse/iforevents.xml
docker compose up -d
```

Then open http://localhost:8010. The first visit asks for the admin account
(name, e-mail, password, organization). That form appears once: afterwards
new users come from team invitations in Settings, and signup is closed.

The API listens on http://localhost:8000. Point your SDKs at it: the dashboard
shows a ready-made snippet for each project under Projects, with the right
URL and key filled in. The browser SDK is served by the api itself
(`/sdk/v1/iforevents.min.js`), so pages you track never load anything from
iforevents.com.

```bash
curl -X POST http://localhost:8000/v1/events/track \
  -H "X-Project-Key: $PROJECT_KEY" \
  -H "X-User-Id: user-42" \
  -H "Content-Type: application/json" \
  -d '{"event_name":"signup"}'
```

`X-User-Id` is your own id for the person, or an anonymous id you keep per
visitor; the SDKs send one automatically. Without it events from one server,
proxy or NAT all land on a single address-derived user, so server-side
integrations must always send it (see
https://iforevents.com/docs/tracking).

## What runs

| Service | Image | Role | Published port |
|---|---|---|---|
| `dashboard` | `ghcr.io/innovafour/iforevents-dashboard` | Web UI | 8010 |
| `api` | `ghcr.io/innovafour/iforevents-api` | Ingest, analytics, auth | 8000 |
| `clickhouse` | `clickhouse/clickhouse-server` | Events, users, projects | none |
| `redis` | `redis` | Project cache, rate limits | none |

Data lives in named volumes: `clickhouse_data`, `redis_data` and
`api_data` (the generated session secret). Removing the
containers keeps them; `docker compose down -v` deletes everything.

Migrations run automatically when the api starts, on first boot and after
every upgrade.

## Configure

Nothing is required. To change a default, create a `.env` file next to the
compose file with the lines you need. [`.env.example`](.env.example) lists
every variable with its default; the ones people set most:

| Variable | Why |
|---|---|
| `PUBLIC_URL`, `API_PUBLIC_URL` | You reach the install through a domain or a LAN address instead of localhost |
| `BOOTSTRAP_ADMIN_EMAIL`, `BOOTSTRAP_ADMIN_PASSWORD` | Create the admin at boot, for unattended installs |
| `RESEND_API_KEY` + `RESEND_FROM`, or `SMTP_*` | Send invitations and password resets by e-mail |
| `DB_PASSWORD`, `TOKEN_SECRET` | Your own secrets instead of the internal defaults |
| `IFOREVENTS_VERSION` | Pin a release |
| `EVENTS_RETENTION_DAYS` | Drop raw events after N days |

Apply with `docker compose up -d` again.

## A domain and HTTPS

The overlay [`docker-compose.caddy.yml`](docker-compose.caddy.yml) puts Caddy
in front of both services on one domain with an automatic Let's Encrypt
certificate. Point the DNS record at the host, open ports 80 and 443, then:

```bash
curl -fsSLO https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/docker-compose.caddy.yml
curl -fsSLO https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/Caddyfile
cat >> .env <<'ENV'
DOMAIN=analytics.example.com
ACME_EMAIL=you@example.com
PUBLIC_URL=https://analytics.example.com
API_PUBLIC_URL=https://analytics.example.com
BIND_ADDRESS=127.0.0.1
TRUSTED_PROXY_CIDRS=172.28.0.0/16
ENV
docker compose -f docker-compose.yml -f docker-compose.caddy.yml up -d
```

`/v1/*`, `/sdk/*`, `/mcp` and `/.well-known/*` go to the api, everything else
to the dashboard, so SDKs and the browser use the same origin.

Already have nginx or Traefik? Keep the base compose, set `BIND_ADDRESS=127.0.0.1`,
proxy `PUBLIC_URL` to `127.0.0.1:8010` and `API_PUBLIC_URL` to
`127.0.0.1:8000` (or route `/v1`, `/sdk`, `/mcp` and `/.well-known` of one
host to `8000`), and put the proxy's address in `TRUSTED_PROXY_CIDRS`.

## Upgrade

```bash
iforevents update
```

That is the whole upgrade. It looks up the newest release, downloads its
compose files, pulls the prebuilt images (nothing is built on your server),
recreates only the containers whose image changed and waits until the api
and the dashboard are healthy. The api runs its database migrations on
start; your volumes and `.env` are kept. Other forms:

| Command | Does |
|---|---|
| `iforevents update 1.4.0` | Move to a given release (also to go back to a previous one) |
| `iforevents version` | Running version and newest release |
| `iforevents status` | Containers and their health |
| `iforevents logs api` | Follow one service's logs |

`update` pins the version as `IFOREVENTS_VERSION` in `.env`, keeps the
replaced compose files in `.backup/`, and includes the Caddy overlay when
you use it. Changes of your own belong in `.env` or in a
`docker-compose.override.yml`, which survive every update.

Installed by hand, without the command? Run the install line above inside
the install directory once: it adds `iforevents` and updates. Or upgrade
with Compose alone:

```bash
curl -fsSLO https://raw.githubusercontent.com/innovafour/iforevents-selfhosted/main/docker-compose.yml
docker compose pull
docker compose up -d
```

Releases and their notes: https://github.com/innovafour/iforevents-selfhosted/releases.
Image tags follow the release (`1.4.2`, `1.4`, `1`, `latest`); both images
of one release are tested together, so upgrade them together.

## Back up

The state worth keeping is the ClickHouse database and `api_data`:

```bash
docker compose exec clickhouse clickhouse-client --query "BACKUP DATABASE iforevents TO Disk('backups', 'iforevents-$(date +%F).zip')"
docker run --rm -v iforevents_api_data:/data -v "$PWD/backups":/out alpine tar czf /out/api_data.tgz -C /data .
```

Both land in `./backups`. Restore with
`RESTORE DATABASE iforevents FROM Disk('backups', 'iforevents-<date>.zip')`
on an empty database, and untar `api_data.tgz` into the `api_data` volume.

Redis holds caches only; it rebuilds itself.

## Uninstall

```bash
docker compose down -v
```

## Security notes

- Only ports 8010 and 8000 are published. ClickHouse and Redis are
  internal to the Docker network; that is why their default passwords are
  acceptable on a host you control. Change them on a shared host.
- Session cookies are `Secure` when `PUBLIC_URL` is https. Over plain http on
  a LAN they are not, which is the trade-off of not having a certificate.
- The api refuses wildcard CORS and never ships a default session secret:
  it generates one per install.
- Report vulnerabilities privately to security@iforevents.com. Do not open a
  public issue.

## Help

- Documentation: https://iforevents.com/docs
- Issues and questions: https://github.com/innovafour/iforevents-selfhosted/issues

## License

IForevents is free to use under the
[IForevents Self-Hosted License](LICENSE), not an open-source license. The
application source is not published; the images are.

- Allowed, at no cost: personal use, and running it for your own company's
  products, websites and operations, including for-profit businesses. A
  contractor may set it up and run it for you, as long as the instance only
  serves you.
- Not allowed without a commercial license: offering IForevents to others as
  a hosted or managed service (SaaS), renting or selling access to instances,
  projects or organizations, hosting analytics for clients, reselling or
  white-labeling it.

For a commercial license write to legal@iforevents.com. Versions published
before 2026-10-03 were MIT licensed and those copies keep that license; every
version from 2026-10-03 on is under the IForevents Self-Hosted License. The
SDKs are separate packages that keep their own open-source licenses.
